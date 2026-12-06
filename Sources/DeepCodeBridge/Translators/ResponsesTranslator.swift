import Foundation

/// Translates OpenAI Responses API requests into Chat Completions and rebuilds
/// the Responses event stream (response.output_text.delta and friends).
public enum ResponsesTranslator {
    // MARK: - Request

    public static func prepare(
        request: HTTPRequest,
        route: ModelRoute,
        configuration: ProxyConfiguration
    ) throws -> PreparedUpstreamRequest {
        guard let body = request.jsonBody, let object = body.objectValue else {
            throw TranslationError.invalidJSON("Expected a Responses API JSON object.")
        }

        var systemParts: [String] = []
        if let instructions = object["instructions"]?.stringValue, !instructions.isEmpty {
            systemParts.append(instructions)
        }

        var messages: [JSONValue] = []
        let input = object["input"]
        if let string = input?.stringValue {
            messages.append(.object(["role": .string("user"), "content": .string(string)]))
        } else if let items = input?.arrayValue {
            for item in items {
                appendInputItem(item, to: &messages, systemParts: &systemParts)
            }
        } else if input != nil {
            throw TranslationError.invalidJSON("'input' must be a string or an array of items.")
        }

        if messages.isEmpty {
            messages.append(.object(["role": .string("user"), "content": .string("")]))
        }
        if !systemParts.isEmpty {
            messages.insert(.object([
                "role": .string("system"),
                "content": .string(systemParts.joined(separator: "\n\n"))
            ]), at: 0)
        }

        var payload: [String: JSONValue] = [
            "model": .string(route.upstreamModel),
            "messages": .array(messages),
            "stream": .bool(object["stream"]?.boolValue ?? false)
        ]
        if let maxTokens = object["max_output_tokens"]?.intValue {
            payload["max_tokens"] = .int(max(1, maxTokens))
        }
        if let temperature = object["temperature"] { payload["temperature"] = temperature }
        if let topP = object["top_p"] { payload["top_p"] = topP }
        if let parallel = object["parallel_tool_calls"] { payload["parallel_tool_calls"] = parallel }
        if let user = object["user"] { payload["user"] = user }
        if let tools = object["tools"]?.arrayValue, !tools.isEmpty {
            let converted = tools.compactMap(convertTool)
            if !converted.isEmpty {
                payload["tools"] = .array(converted)
                if let choice = object["tool_choice"] {
                    payload["tool_choice"] = convertToolChoice(choice)
                }
            }
        }
        if let effort = object["reasoning"]?["effort"]?.stringValue {
            payload["reasoning_effort"] = .string(effort)
        }
        if let format = object["text"]?["format"], let responseFormat = convertTextFormat(format) {
            payload["response_format"] = responseFormat
        }

        let isStreaming = object["stream"]?.boolValue ?? false
        var notes = ["Responses API request translated to Chat Completions."]
        if object["previous_response_id"]?.stringValue != nil {
            notes.append("previous_response_id is not replayed; the proxy forwards the full input supplied by the client.")
        }
        if let sourceNote = TranslationCore.modelSourceNote(route) { notes.append(sourceNote) }

        return TranslationCore.finalize(
            payload: .object(payload),
            route: route,
            configuration: configuration,
            isStreaming: isStreaming,
            initialNotes: notes
        )
    }

    // MARK: - Buffered response

    public static func transformBufferedResponse(
        _ upstream: UpstreamBufferedResponse,
        route: ModelRoute,
        request: HTTPRequest
    ) -> HTTPResponse {
        guard let json = try? JSONValue.decode(upstream.body), let object = json.objectValue else {
            return TranslationCore.openAIError(
                message: "DeepAI Code returned a non-JSON response (HTTP \(upstream.statusCode)).",
                type: "upstream_error",
                status: 502
            )
        }
        if let error = object["error"] {
            return .json(.object(["error": error]), status: 502)
        }
        guard let choice = object["choices"]?.arrayValue?.first else {
            return TranslationCore.openAIError(message: "Upstream response had no choices.", type: "upstream_error", status: 502)
        }
        let message = choice["message"] ?? .object([:])
        var output: [JSONValue] = []
        if let text = message["content"]?.stringValue, !text.isEmpty {
            output.append(messageItem(text: text, status: "completed"))
        } else if let parts = message["content"]?.arrayValue {
            let text = parts.compactMap { $0["text"]?.stringValue }.joined()
            if !text.isEmpty { output.append(messageItem(text: text, status: "completed")) }
        }
        if let calls = message["tool_calls"]?.arrayValue {
            for call in calls {
                output.append(functionCallItem(call: call, status: "completed"))
            }
        }

        let finishReason = choice["finish_reason"]?.stringValue
        let incomplete = finishReason == "length"
        let usage = usageObject(from: object["usage"])
        var response = baseResponse(
            id: "resp_" + randomHex(),
            route: route,
            status: incomplete ? "incomplete" : "completed",
            output: output,
            usage: usage,
            request: request
        )
        if incomplete {
            response["incomplete_details"] = .object(["reason": .string("max_output_tokens")])
        }
        return .json(.object(response))
    }

    // MARK: - Streaming response

    public static func streamingResponse(
        upstream: UpstreamLineStream,
        route: ModelRoute,
        request: HTTPRequest,
        estimateInputTokens: Int
    ) -> AsyncThrowingStream<Data, any Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                let state = ResponsesStreamState(
                    responseID: "resp_" + randomHex(),
                    route: route,
                    request: request,
                    inputTokens: estimateInputTokens
                )
                var decoder = SSELineDecoder()
                let failure = ResponsesFailureFlag()

                func emit(_ type: String, _ object: [String: JSONValue]) {
                    var payload = object
                    payload["type"] = .string(type)
                    payload["sequence_number"] = .int(state.nextSequence())
                    continuation.yield(SSEWriter.json(.object(payload), event: type))
                }

                func emitCreated() {
                    let created = state.baseResponseObject(status: "in_progress", output: [])
                    emit("response.created", ["response": .object(created)])
                    emit("response.in_progress", ["response": .object(created)])
                }

                func ensureTextItem() {
                    guard !state.textOpen else { return }
                    state.finalizeTools(emit: emit)
                    let itemID = "msg_" + randomHex()
                    let outputIndex = state.nextOutputIndex()
                    state.textItemID = itemID
                    state.textOutputIndex = outputIndex
                    state.textOpen = true
                    let item: [String: JSONValue] = [
                        "id": .string(itemID),
                        "type": .string("message"),
                        "status": .string("in_progress"),
                        "role": .string("assistant"),
                        "content": .array([])
                    ]
                    emit("response.output_item.added", [
                        "output_index": .int(outputIndex),
                        "item": .object(item)
                    ])
                    emit("response.content_part.added", [
                        "item_id": .string(itemID),
                        "output_index": .int(outputIndex),
                        "content_index": .int(0),
                        "part": .object([
                            "type": .string("output_text"),
                            "text": .string(""),
                            "annotations": .array([])
                        ])
                    ])
                }

                func handleToolCalls(_ calls: [JSONValue]) {
                    for call in calls {
                        let key = call["index"]?.intValue ?? 0
                        let tool = state.tools[key] ?? ResponsesToolState()
                        if let id = call["id"]?.stringValue, !id.isEmpty { tool.callID = id }
                        if let name = call["function"]?["name"]?.stringValue, !name.isEmpty { tool.name = name }

                        if !tool.started, !tool.name.isEmpty {
                            state.finalizeText(emit: emit)
                            state.finalizeTools(emit: emit)
                            let itemID = "fc_" + randomHex()
                            let outputIndex = state.nextOutputIndex()
                            tool.itemID = itemID
                            tool.outputIndex = outputIndex
                            tool.started = true
                            let item: [String: JSONValue] = [
                                "id": .string(itemID),
                                "type": .string("function_call"),
                                "status": .string("in_progress"),
                                "call_id": .string(tool.callID.isEmpty ? "call_" + randomHex() : tool.callID),
                                "name": .string(tool.name),
                                "arguments": .string("")
                            ]
                            emit("response.output_item.added", [
                                "output_index": .int(outputIndex),
                                "item": .object(item)
                            ])
                        }
                        if let fragment = call["function"]?["arguments"]?.stringValue, !fragment.isEmpty {
                            if tool.started {
                                tool.arguments += fragment
                                emit("response.function_call_arguments.delta", [
                                    "item_id": .string(tool.itemID),
                                    "output_index": .int(tool.outputIndex),
                                    "delta": .string(fragment)
                                ])
                            } else {
                                tool.pending += fragment
                            }
                        }
                        if tool.started, !tool.pending.isEmpty {
                            let pending = tool.pending
                            tool.pending = ""
                            tool.arguments += pending
                            emit("response.function_call_arguments.delta", [
                                "item_id": .string(tool.itemID),
                                "output_index": .int(tool.outputIndex),
                                "delta": .string(pending)
                            ])
                        }
                        state.tools[key] = tool
                    }
                }

                func handleEvent(_ event: SSEEvent) {
                    if event.data == "[DONE]" { return }
                    guard let json = try? JSONValue.parse(event.data), let object = json.objectValue else { return }
                    if let error = object["error"] {
                        failure.value = true
                        failure.message = error["message"]?.stringValue ?? "Upstream stream failed."
                        return
                    }
                    if let usage = object["usage"] {
                        if let prompt = usage["prompt_tokens"]?.intValue, prompt > 0 { state.inputTokens = prompt }
                        if let completion = usage["completion_tokens"]?.intValue, completion > 0 {
                            state.outputTokens = completion
                            state.reasoningTokens = usage["completion_tokens_details"]?["reasoning_tokens"]?.intValue ?? 0
                        }
                    }
                    guard let choices = object["choices"]?.arrayValue else { return }
                    for choice in choices {
                        if let reason = choice["finish_reason"]?.stringValue, !reason.isEmpty {
                            state.finishReason = reason
                        }
                        guard let delta = choice["delta"] else { continue }
                        if let text = delta["content"]?.stringValue, !text.isEmpty {
                            ensureTextItem()
                            state.text += text
                            state.outputTokens += max(1, TokenEstimator.estimate(text))
                            emit("response.output_text.delta", [
                                "item_id": .string(state.textItemID),
                                "output_index": .int(state.textOutputIndex),
                                "content_index": .int(0),
                                "delta": .string(text)
                            ])
                        }
                        if let reasoning = delta["reasoning_content"]?.stringValue ?? delta["reasoning"]?.stringValue, !reasoning.isEmpty {
                            state.reasoningTokens += max(1, TokenEstimator.estimate(reasoning))
                        }
                        if let calls = delta["tool_calls"]?.arrayValue, !calls.isEmpty {
                            handleToolCalls(calls)
                        }
                    }
                }

                emitCreated()

                do {
                    for try await lineData in upstream.lines {
                        if Task.isCancelled { break }
                        let line = String(decoding: lineData, as: UTF8.self)
                        if let event = decoder.consume(line: line) {
                            handleEvent(event)
                        }
                        if failure.value { break }
                    }
                    if !failure.value, let finalEvent = decoder.finish() {
                        handleEvent(finalEvent)
                    }
                    if failure.value {
                        var responseObject = state.baseResponseObject(status: "failed", output: state.outputItems)
                        responseObject["error"] = .object([
                            "code": .string("server_error"),
                            "message": .string(failure.message)
                        ])
                        emit("response.failed", ["response": .object(responseObject)])
                        continuation.finish()
                    } else {
                        state.finalizeText(emit: emit)
                        state.finalizeTools(emit: emit)
                        var completed = state.baseResponseObject(status: "completed", output: state.outputItems)
                        completed["usage"] = state.usageJSON
                        if state.finishReason == "length" {
                            completed["status"] = .string("incomplete")
                            completed["incomplete_details"] = .object(["reason": .string("max_output_tokens")])
                        }
                        emit("response.completed", ["response": .object(completed)])
                        continuation.finish()
                    }
                } catch {
                    let failedResponse = state.baseResponseObject(status: "failed", output: state.outputItems)
                    var responseObject = failedResponse
                    responseObject["error"] = .object([
                        "code": .string("server_error"),
                        "message": .string(String(describing: error))
                    ])
                    emit("response.failed", ["response": .object(responseObject)])
                    continuation.finish()
                }
            }
            continuation.onTermination = { termination in
                if case .cancelled = termination { task.cancel() }
            }
        }
    }

    // MARK: - Input conversion

    private static func appendInputItem(_ item: JSONValue, to messages: inout [JSONValue], systemParts: inout [String]) {
        let type = item["type"]?.stringValue
        if type == "function_call" {
            var call: [String: JSONValue] = [
                "id": item["call_id"] ?? item["id"] ?? .string("call_" + randomHex()),
                "type": .string("function"),
                "function": .object([
                    "name": item["name"] ?? .string("tool"),
                    "arguments": item["arguments"] ?? .string("{}")
                ])
            ]
            if let callID = item["call_id"]?.stringValue { call["id"] = .string(callID) }
            if var last = messages.last?.objectValue, last["role"]?.stringValue == "assistant" {
                var calls = last["tool_calls"]?.arrayValue ?? []
                calls.append(.object(call))
                last["tool_calls"] = .array(calls)
                if last["content"] == nil { last["content"] = .null }
                messages[messages.count - 1] = .object(last)
            } else {
                messages.append(.object([
                    "role": .string("assistant"),
                    "content": .null,
                    "tool_calls": .array([.object(call)])
                ]))
            }
            return
        }
        if type == "function_call_output" {
            let output = flatten(item["output"])
            messages.append(.object([
                "role": .string("tool"),
                "tool_call_id": item["call_id"] ?? .string(""),
                "content": .string(output)
            ]))
            return
        }
        if type == "reasoning" || type == "item_reference" {
            return
        }

        let role = item["role"]?.stringValue?.lowercased() ?? (type == "message" ? "user" : "")
        guard !role.isEmpty else { return }
        if role == "system" || role == "developer" {
            systemParts.append(contentsOf: textOnly(item["content"]))
            return
        }
        if role == "assistant" {
            let text = textOnly(item["content"]).joined(separator: "\n")
            let calls = item["tool_calls"]?.arrayValue ?? []
            var message: [String: JSONValue] = [
                "role": .string("assistant"),
                "content": text.isEmpty ? .null : .string(text)
            ]
            if !calls.isEmpty { message["tool_calls"] = .array(calls) }
            messages.append(.object(message))
            return
        }

        let (text, parts) = contentParts(item["content"])
        if parts.contains(where: { $0["type"]?.stringValue == "image_url" }) {
            var combined: [JSONValue] = []
            if !text.isEmpty { combined.append(.object(["type": .string("text"), "text": .string(text)])) }
            combined.append(contentsOf: parts)
            messages.append(.object(["role": .string("user"), "content": .array(combined)]))
        } else {
            messages.append(.object(["role": .string("user"), "content": .string(text)]))
        }
    }

    private static func contentParts(_ content: JSONValue?) -> (String, [JSONValue]) {
        guard let content else { return ("", []) }
        if let string = content.stringValue { return (string, []) }
        guard let parts = content.arrayValue else { return ("", []) }
        var texts: [String] = []
        var images: [JSONValue] = []
        for part in parts {
            switch part["type"]?.stringValue {
            case "input_text", "output_text", "text":
                if let text = part["text"]?.stringValue { texts.append(text) }
            case "input_image":
                if let url = imageURL(part) {
                    images.append(.object([
                        "type": .string("image_url"),
                        "image_url": .object(["url": .string(url)])
                    ]))
                }
            case "input_file":
                let name = part["filename"]?.stringValue ?? part["file_id"]?.stringValue ?? "file"
                texts.append("[Attached file: \(name)]")
            case "refusal":
                if let refusal = part["refusal"]?.stringValue { texts.append(refusal) }
            default:
                if let text = part["text"]?.stringValue { texts.append(text) }
            }
        }
        return (texts.joined(separator: "\n"), images)
    }

    private static func textOnly(_ content: JSONValue?) -> [String] {
        let text = contentParts(content).0
        return text.isEmpty ? [] : [text]
    }

    private static func imageURL(_ part: JSONValue) -> String? {
        if let string = part["image_url"]?.stringValue { return string }
        if let url = part["image_url"]?["url"]?.stringValue { return url }
        if let url = part["url"]?.stringValue { return url }
        return nil
    }

    private static func flatten(_ value: JSONValue?) -> String {
        guard let value else { return "" }
        if let string = value.stringValue { return string }
        if let array = value.arrayValue {
            return array.compactMap { part in
                part["text"]?.stringValue ?? part.stringValue
            }.joined(separator: "\n")
        }
        return value.encodedString()
    }

    private static func convertTool(_ tool: JSONValue) -> JSONValue? {
        if let function = tool["function"], function["name"] != nil {
            return .object(["type": .string("function"), "function": function])
        }
        guard tool["type"]?.stringValue != "web_search", let name = tool["name"]?.stringValue else { return nil }
        var function: [String: JSONValue] = ["name": .string(name)]
        if let description = tool["description"] { function["description"] = description }
        function["parameters"] = tool["parameters"] ?? .object(["type": .string("object"), "properties": .object([:])])
        return .object(["type": .string("function"), "function": .object(function)])
    }

    private static func convertToolChoice(_ choice: JSONValue) -> JSONValue {
        if let string = choice.stringValue { return .string(string) }
        if let name = choice["name"]?.stringValue {
            return .object(["type": .string("function"), "function": .object(["name": .string(name)])])
        }
        return .string("auto")
    }

    private static func convertTextFormat(_ format: JSONValue) -> JSONValue? {
        guard let type = format["type"]?.stringValue else { return nil }
        switch type {
        case "json_schema":
            var schema: [String: JSONValue] = [:]
            for key in ["name", "schema", "strict", "description"] {
                if let value = format[key] { schema[key] = value }
            }
            return .object(["type": .string("json_schema"), "json_schema": .object(schema)])
        case "json_object":
            return .object(["type": .string("json_object")])
        default:
            return nil
        }
    }

    // MARK: - Response shapes

    private static func messageItem(id: String = "msg_" + randomHex(), text: String, status: String) -> JSONValue {
        .object([
            "id": .string(id),
            "type": .string("message"),
            "status": .string(status),
            "role": .string("assistant"),
            "content": .array([
                .object([
                    "type": .string("output_text"),
                    "text": .string(text),
                    "annotations": .array([])
                ])
            ])
        ])
    }

    private static func functionCallItem(call: JSONValue, status: String) -> JSONValue {
        .object([
            "id": .string("fc_" + randomHex()),
            "type": .string("function_call"),
            "status": .string(status),
            "call_id": call["id"] ?? .string("call_" + randomHex()),
            "name": call["function"]?["name"] ?? .string("tool"),
            "arguments": call["function"]?["arguments"] ?? .string("{}")
        ])
    }

    private static func usageObject(from usage: JSONValue?) -> JSONValue {
        let input = usage?["prompt_tokens"]?.intValue ?? 0
        let output = usage?["completion_tokens"]?.intValue ?? 0
        return .object([
            "input_tokens": .int(input),
            "input_tokens_details": .object([
                "cached_tokens": usage?["prompt_tokens_details"]?["cached_tokens"] ?? .int(0)
            ]),
            "output_tokens": .int(output),
            "output_tokens_details": .object([
                "reasoning_tokens": usage?["completion_tokens_details"]?["reasoning_tokens"] ?? .int(0)
            ]),
            "total_tokens": .int(usage?["total_tokens"]?.intValue ?? (input + output))
        ])
    }

    private static func baseResponse(
        id: String,
        route: ModelRoute,
        status: String,
        output: [JSONValue],
        usage: JSONValue,
        request: HTTPRequest
    ) -> [String: JSONValue] {
        [
            "id": .string(id),
            "object": .string("response"),
            "created_at": .int(Int(Date().timeIntervalSince1970)),
            "status": .string(status),
            "error": .null,
            "incomplete_details": .null,
            "instructions": request.jsonBody?["instructions"] ?? .null,
            "max_output_tokens": request.jsonBody?["max_output_tokens"] ?? .null,
            "model": .string(route.requestedModel),
            "output": .array(output),
            "parallel_tool_calls": request.jsonBody?["parallel_tool_calls"] ?? .bool(true),
            "previous_response_id": .null,
            "reasoning": request.jsonBody?["reasoning"] ?? .object(["effort": .null, "summary": .null]),
            "store": .bool(false),
            "temperature": request.jsonBody?["temperature"] ?? .null,
            "text": .object(["format": .object(["type": .string("text")])]),
            "tool_choice": .string("auto"),
            "tools": .array([]),
            "top_p": request.jsonBody?["top_p"] ?? .null,
            "truncation": .string("disabled"),
            "usage": usage,
            "user": .null,
            "metadata": .object([:])
        ]
    }

    private static func randomHex() -> String {
        UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(24).lowercased()
    }
}

private final class ResponsesToolState: @unchecked Sendable {
    var callID = ""
    var name = ""
    var arguments = ""
    var pending = ""
    var itemID = ""
    var outputIndex = Int.max
    var started = false
}

private final class ResponsesFailureFlag: @unchecked Sendable {
    var value = false
    var message = ""
}

private final class ResponsesStreamState: @unchecked Sendable {
    let responseID: String
    let route: ModelRoute
    let request: HTTPRequest
    var inputTokens: Int
    var outputTokens = 0
    var reasoningTokens = 0
    var finishReason: String?
    var sequence = 0
    var nextOutput = 0
    var text = ""
    var textItemID = ""
    var textOutputIndex = 0
    var textOpen = false
    var outputItems: [JSONValue] = []
    var tools: [Int: ResponsesToolState] = [:]

    init(responseID: String, route: ModelRoute, request: HTTPRequest, inputTokens: Int) {
        self.responseID = responseID
        self.route = route
        self.request = request
        self.inputTokens = inputTokens
    }

    func nextSequence() -> Int {
        defer { sequence += 1 }
        return sequence
    }

    func nextOutputIndex() -> Int {
        defer { nextOutput += 1 }
        return nextOutput
    }

    var usageJSON: JSONValue {
        .object([
            "input_tokens": .int(inputTokens),
            "input_tokens_details": .object(["cached_tokens": .int(0)]),
            "output_tokens": .int(outputTokens),
            "output_tokens_details": .object(["reasoning_tokens": .int(reasoningTokens)]),
            "total_tokens": .int(inputTokens + outputTokens)
        ])
    }

    func baseResponseObject(status: String, output: [JSONValue]) -> [String: JSONValue] {
        [
            "id": .string(responseID),
            "object": .string("response"),
            "created_at": .int(Int(Date().timeIntervalSince1970)),
            "status": .string(status),
            "error": .null,
            "incomplete_details": .null,
            "instructions": request.jsonBody?["instructions"] ?? .null,
            "max_output_tokens": request.jsonBody?["max_output_tokens"] ?? .null,
            "model": .string(route.requestedModel),
            "output": .array(output),
            "parallel_tool_calls": request.jsonBody?["parallel_tool_calls"] ?? .bool(true),
            "previous_response_id": .null,
            "reasoning": request.jsonBody?["reasoning"] ?? .object(["effort": .null, "summary": .null]),
            "store": .bool(false),
            "temperature": request.jsonBody?["temperature"] ?? .null,
            "text": .object(["format": .object(["type": .string("text")])]),
            "tool_choice": .string("auto"),
            "tools": .array([]),
            "top_p": request.jsonBody?["top_p"] ?? .null,
            "truncation": .string("disabled"),
            "usage": usageJSON,
            "user": .null,
            "metadata": .object([:])
        ]
    }

    func finalizeTools(emit: (String, [String: JSONValue]) -> Void) {
        for key in tools.keys.sorted() {
            guard let tool = tools[key], tool.started else { continue }
            if !tool.pending.isEmpty {
                let pending = tool.pending
                tool.pending = ""
                tool.arguments += pending
                emit("response.function_call_arguments.delta", [
                    "item_id": .string(tool.itemID),
                    "output_index": .int(tool.outputIndex),
                    "delta": .string(pending)
                ])
            }
            emit("response.function_call_arguments.done", [
                "item_id": .string(tool.itemID),
                "output_index": .int(tool.outputIndex),
                "arguments": .string(tool.arguments)
            ])
            let item: JSONValue = .object([
                "id": .string(tool.itemID),
                "type": .string("function_call"),
                "status": .string("completed"),
                "call_id": .string(tool.callID.isEmpty ? "call_" + UUID().uuidString : tool.callID),
                "name": .string(tool.name),
                "arguments": .string(tool.arguments)
            ])
            emit("response.output_item.done", [
                "output_index": .int(tool.outputIndex),
                "item": item
            ])
            outputItems.append(item)
            tool.started = false
            tools[key] = tool
        }
    }

    func finalizeText(emit: (String, [String: JSONValue]) -> Void) {
        guard textOpen else { return }
        emit("response.output_text.done", [
            "item_id": .string(textItemID),
            "output_index": .int(textOutputIndex),
            "content_index": .int(0),
            "text": .string(text)
        ])
        let part: [String: JSONValue] = [
            "type": .string("output_text"),
            "text": .string(text),
            "annotations": .array([])
        ]
        emit("response.content_part.done", [
            "item_id": .string(textItemID),
            "output_index": .int(textOutputIndex),
            "content_index": .int(0),
            "part": .object(part)
        ])
        let item: JSONValue = .object([
            "id": .string(textItemID),
            "type": .string("message"),
            "status": .string("completed"),
            "role": .string("assistant"),
            "content": .array([
                .object([
                    "type": .string("output_text"),
                    "text": .string(text),
                    "annotations": .array([])
                ])
            ])
        ])
        emit("response.output_item.done", [
            "output_index": .int(textOutputIndex),
            "item": item
        ])
        outputItems.append(item)
        textOpen = false
    }
}
