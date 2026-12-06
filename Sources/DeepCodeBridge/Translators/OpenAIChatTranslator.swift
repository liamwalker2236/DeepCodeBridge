import Foundation

public enum OpenAIChatTranslator {
    public static func prepare(
        request: HTTPRequest,
        route: ModelRoute,
        configuration: ProxyConfiguration
    ) throws -> PreparedUpstreamRequest {
        guard var payload = request.jsonBody, var object = payload.objectValue else {
            throw TranslationError.invalidJSON("Expected a JSON object.")
        }
        guard object["messages"]?.arrayValue != nil else {
            throw TranslationError.missingField("messages")
        }

        object["model"] = .string(route.upstreamModel)
        let isStreaming = object["stream"]?.boolValue ?? false
        object["stream"] = .bool(isStreaming)
        payload = .object(object)

        payload.set("tools", normalizeTools(payload["tools"]))
        if payload["tools"] == nil {
            payload.remove("tool_choice")
        }
        payload.set("tool_choice", normalizeToolChoice(payload["tool_choice"]))

        var notes: [String] = []
        if let sourceNote = TranslationCore.modelSourceNote(route) {
            notes.append(sourceNote)
        }
        return TranslationCore.finalize(
            payload: payload,
            route: route,
            configuration: configuration,
            isStreaming: isStreaming,
            initialNotes: notes
        )
    }

    public static func normalizeTools(_ tools: JSONValue?) -> JSONValue? {
        guard var array = tools?.arrayValue else { return nil }
        for index in array.indices {
            guard case .object(var tool) = array[index] else { continue }
            if tool["function"] != nil {
                if case .object(var function) = tool["function"] {
                    function.removeValue(forKey: "cache_control")
                    tool["function"] = .object(function)
                }
                array[index] = .object(tool)
                continue
            }
            if let schema = tool["input_schema"] {
                var function: [String: JSONValue] = ["name": tool["name"] ?? .string("tool")]
                if let description = tool["description"] { function["description"] = description }
                function["parameters"] = schema
                tool = ["type": .string("function"), "function": .object(function)]
            }
            array[index] = .object(tool)
        }
        return .array(array)
    }

    public static func normalizeToolChoice(_ choice: JSONValue?) -> JSONValue? {
        guard let choice else { return nil }
        if let string = choice.stringValue {
            switch string {
            case "any", "required": return .string("required")
            case "auto", "none": return .string(string)
            default: return .string("auto")
            }
        }
        if var object = choice.objectValue {
            if let type = object["type"]?.stringValue, type == "function", object["function"] == nil, let name = object["name"]?.stringValue {
                object = ["type": .string("function"), "function": .object(["name": .string(name)])]
            }
            return .object(object)
        }
        return nil
    }

    // MARK: - Non-streaming responses

    public static func transformBufferedResponse(_ upstream: UpstreamBufferedResponse, route: ModelRoute) -> HTTPResponse {
        guard let json = try? JSONValue.decode(upstream.body) else {
            return TranslationCore.openAIError(
                message: "DeepAI Code returned a non-JSON response (HTTP \(upstream.statusCode)).",
                type: "upstream_error",
                status: 502
            )
        }
        guard var object = json.objectValue else {
            return TranslationCore.openAIError(message: "DeepAI Code returned an unexpected JSON shape.", type: "upstream_error", status: 502)
        }
        if let error = object["error"] {
            return .json(.object(["error": error]), status: 502)
        }
        object["model"] = .string(route.requestedModel)
        if object["object"] == nil { object["object"] = .string("chat.completion") }
        if object["id"] == nil { object["id"] = .string("chatcmpl-" + UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(24)) }
        if object["created"] == nil { object["created"] = .int(Int(Date().timeIntervalSince1970)) }
        return .json(.object(object))
    }

    // MARK: - Streaming responses

    public static func streamingResponse(
        upstream: UpstreamLineStream,
        route: ModelRoute
    ) -> AsyncThrowingStream<Data, any Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                var decoder = SSELineDecoder()
                var sentDone = false
                var sentAny = false
                do {
                    for try await lineData in upstream.lines {
                        if Task.isCancelled { break }
                        let line = String(decoding: lineData, as: UTF8.self)
                        guard let event = decoder.consume(line: line) else { continue }
                        if event.data == "[DONE]" {
                            continuation.yield(SSEWriter.done())
                            sentDone = true
                            break
                        }
                        guard let json = try? JSONValue.parse(event.data), var object = json.objectValue else {
                            continuation.yield(SSEWriter.encode(data: event.data, event: event.event))
                            sentAny = true
                            continue
                        }
                        if let error = object["error"] {
                            object = ["error": error]
                            continuation.yield(SSEWriter.json(.object(object)))
                            sentAny = true
                            continue
                        }
                        object["model"] = .string(route.requestedModel)
                        if object["object"] == nil { object["object"] = .string("chat.completion.chunk") }
                        if object["id"] == nil { object["id"] = .string("chatcmpl-" + UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(24)) }
                        if object["created"] == nil { object["created"] = .int(Int(Date().timeIntervalSince1970)) }
                        continuation.yield(SSEWriter.json(.object(object)))
                        sentAny = true
                    }
                    if let finalEvent = decoder.finish(), finalEvent.data != "[DONE]" {
                        continuation.yield(SSEWriter.encode(data: finalEvent.data, event: finalEvent.event))
                        sentAny = true
                    }
                    if !sentDone {
                        continuation.yield(SSEWriter.done())
                    }
                    continuation.finish()
                } catch {
                    if !sentAny {
                        let errorValue = JSONValue.object([
                            "error": .object([
                                "message": .string(String(describing: error)),
                                "type": .string("upstream_error")
                            ])
                        ])
                        continuation.yield(SSEWriter.json(errorValue))
                    }
                    continuation.yield(SSEWriter.done())
                    continuation.finish()
                }
            }
            continuation.onTermination = { termination in
                if case .cancelled = termination { task.cancel() }
            }
        }
    }
}
