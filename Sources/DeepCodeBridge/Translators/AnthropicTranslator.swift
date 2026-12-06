import Foundation

/// Translates Anthropic Messages API requests/responses to and from the
/// OpenAI-compatible Chat Completions shape that DeepAI Code speaks natively.
public enum AnthropicTranslator {
    // MARK: - Request

    public static func prepare(
        request: HTTPRequest,
        route: ModelRoute,
        configuration: ProxyConfiguration
    ) throws -> PreparedUpstreamRequest {
        guard let body = request.jsonBody, let object = body.objectValue else {
            throw TranslationError.invalidJSON("Expected an Anthropic Messages JSON object.")
        }
        guard let inputMessages = object["messages"]?.arrayValue else {
            throw TranslationError.missingField("messages")
        }

        var systemParts: [String] = []
        if let system = object["system"] {
            systemParts.append(contentsOf: textParts(from: system))
        }

        var messages: [JSONValue] = []
        for message in inputMessages {
            let role = message["role"]?.stringValue?.lowercased() ?? "user"
            let content = message["content"]
            if role == "system" || role == "developer" {
                systemParts.append(contentsOf: textParts(from: content ?? .string("")))
                continue
            }
            if role == "assistant" {
                if let converted = convertAssistantMessage(content) {
                    messages.append(converted)
                }
                continue
            }
            // User messages may contain tool_result blocks that must precede the
            // user's text for OpenAI-compatible tool calling.
            let converted = convertUserMessage(content)
            messages.append(contentsOf: converted)
        }

        if messages.isEmpty {
            messages.append(.object(["role": .string("user"), "content": .string("")]))
        }

        var payloadObject: [String: JSONValue] = [
            "model": .string(route.upstreamModel),
            "messages": .array(messages),
            "stream": .bool(object["stream"]?.boolValue ?? false)
        ]
        if !systemParts.isEmpty {
            payloadObject["messages"] = .array(
                [.object(["role": .string("system"), "content": .string(systemParts.joined(separator: "\n\n"))])] + messages
            )
        }
        if let maxTokens = object["max_tokens"]?.intValue {
            payloadObject["max_tokens"] = .int(max(1, maxTokens))
        } else {
            payloadObject["max_tokens"] = .int(4096)
        }
        if let temperature = object["temperature"] { payloadObject["temperature"] = temperature }
        if let topP = object["top_p"] { payloadObject["top_p"] = topP }
        if let stops = object["stop_sequences"]?.arrayValue, !stops.isEmpty {
            payloadObject["stop"] = .array(stops)
        }
        if let tools = object["tools"]?.arrayValue, !tools.isEmpty {
            payloadObject["tools"] = .array(tools.compactMap(convertTool))
        }
        if let choice = object["tool_choice"] {
            payloadObject["tool_choice"] = convertToolChoice(choice)
            if choice["disable_parallel_tool_use"]?.boolValue == true {
                payloadObject["parallel_tool_calls"] = .bool(false)
            }
        }
        if let metadata = object["metadata"], metadata["user_id"]?.stringValue != nil {
            payloadObject["user"] = metadata["user_id"]
        }

        let reasoning = ReasoningNormalizer.extract(from: body)
        if let effort = reasoning.effort, effort != .none {
            payloadObject["reasoning_effort"] = .string(effort.upstreamValue)
        }

        let isStreaming = object["stream"]?.boolValue ?? false
        var notes = ["Anthropic Messages request translated to Chat Completions."]
        if let sourceNote = TranslationCore.modelSourceNote(route) { notes.append(sourceNote) }
        if let source = reasoning.source { notes.append("Detected \(source).") }

        return TranslationCore.finalize(
            payload: .object(payloadObject),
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
            return TranslationCore.anthropicError(
                message: "DeepAI Code returned a non-JSON response (HTTP \(upstream.statusCode)).",
                type: "api_error",
                status: 502
            )
        }
        if let error = object["error"] {
            return .json(.object([
                "type": .string("error"),
                "error": normalizeAnthropicError(error)
            ]), status: 502, headers: ["anthropic-version": "2023-06-01"])
        }
        guard let choice = object["choices"]?.arrayValue?.first else {
            return TranslationCore.anthropicError(message: "Upstream response had no choices.", type: "api_error", status: 502)
        }
        let message = choice["message"] ?? .object([:])
        var content: [JSONValue] = []
        if let text = message["content"]?.stringValue, !text.isEmpty {
            content.append(.object(["type": .string("text"), "text": .string(text)]))
        } else if let parts = message["content"]?.arrayValue {
            for part in parts {
                if let text = part["text"]?.stringValue, !text.isEmpty {
                    content.append(.object(["type": .string("text"), "text": .string(text)]))
                }
            }
        }
        if let calls = message["tool_calls"]?.arrayValue {
            for call in calls {
                let input = parseArguments(call["function"]?["arguments"])
                content.append(.object([
                    "type": .string("tool_use"),
                    "id": call["id"] ?? .string("toolu_" + randomHex()),
                    "name": call["function"]?["name"] ?? .string("tool"),
                    "input": input
                ]))
            }
        }
        if content.isEmpty {
            content.append(.object(["type": .string("text"), "text": .string("")]))
        }

        let usage = object["usage"]
        var usageObject: [String: JSONValue] = [
            "input_tokens": usage?["prompt_tokens"] ?? .int(0),
            "output_tokens": usage?["completion_tokens"] ?? .int(0)
        ]
        if let cached = usage?["prompt_tokens_details"]?["cached_tokens"] {
            usageObject["cache_read_input_tokens"] = cached
        }

        let result: [String: JSONValue] = [
            "id": .string("msg_" + randomHex()),
            "type": .string("message"),
            "role": .string("assistant"),
            "model": .string(route.requestedModel),
            "content": .array(content),
            "stop_reason": .string(mapStopReason(choice["finish_reason"]?.stringValue, hasToolCalls: !content.filter { $0["type"]?.stringValue == "tool_use" }.isEmpty)),
            "stop_sequence": .null,
            "usage": .object(usageObject)
        ]
        return .json(.object(result), headers: ["anthropic-version": "2023-06-01"])
    }

    // MARK: - Streaming response

    public static func streamingResponse(
        upstream: UpstreamLineStream,
        route: ModelRoute,
        estimateInputTokens: Int
    ) -> AsyncThrowingStream<Data, any Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                let messageID = "msg_" + randomHex()
                var decoder = SSELineDecoder()
                var inputTokens = estimateInputTokens
                var outputTokens = 0
                var outputText = ""
                var toolArguments = ""
                var nextIndex = 0
                var openKind: OpenBlockKind?
                var anyBlock = false
                var textBlockActive = false
                var finishReason: String?
                let errorFlag = StreamErrorFlag()
                var createdToolBlocks = 0

                struct ToolState {
                    var anthroIndex: Int?
                    var id: String = ""
                    var name: String = ""
                    var arguments: String = ""
                    var pending: String = ""
                }
                var toolStates: [Int: ToolState] = [:]

                func emit(_ object: [String: JSONValue], event: String? = nil) {
                    continuation.yield(SSEWriter.json(.object(object), event: event))
                }

                func startMessage() {
                    emit([
                        "type": .string("message_start"),
                        "message": .object([
                            "id": .string(messageID),
                            "type": .string("message"),
                            "role": .string("assistant"),
                            "model": .string(route.requestedModel),
                            "content": .array([]),
                            "stop_reason": .null,
                            "stop_sequence": .null,
                            "usage": .object([
                                "input_tokens": .int(inputTokens),
                                "output_tokens": .int(0)
                            ])
                        ])
                    ], event: "message_start")
                }

                func closeOpenBlock() {
                    guard let kind = openKind else { return }
                    emit(["type": .string("content_block_stop"), "index": .int(kind.index)], event: "content_block_stop")
                    openKind = nil
                    if kind.isText { textBlockActive = false }
                }

                func startTextBlock() {
                    guard !textBlockActive else { return }
                    closeOpenBlock()
                    let index = nextIndex
                    nextIndex += 1
                    textBlockActive = true
                    anyBlock = true
                    openKind = .text(index)
                    emit([
                        "type": .string("content_block_start"),
                        "index": .int(index),
                        "content_block": .object(["type": .string("text"), "text": .string("")])
                    ], event: "content_block_start")
                }

                func startToolBlock(index: Int, state: inout ToolState) {
                    closeOpenBlock()
                    let anthroIndex = nextIndex
                    nextIndex += 1
                    state.anthroIndex = anthroIndex
                    anyBlock = true
                    createdToolBlocks += 1
                    openKind = .tool(anthroIndex)
                    emit([
                        "type": .string("content_block_start"),
                        "index": .int(anthroIndex),
                        "content_block": .object([
                            "type": .string("tool_use"),
                            "id": .string(state.id.isEmpty ? "toolu_" + randomHex() : state.id),
                            "name": .string(state.name.isEmpty ? "tool" : state.name),
                            "input": .object([:])
                        ])
                    ], event: "content_block_start")
                    if !state.pending.isEmpty {
                        let pending = state.pending
                        state.pending = ""
                        state.arguments += pending
                        outputTokens += max(1, pending.count / 4)
                        emit([
                            "type": .string("content_block_delta"),
                            "index": .int(anthroIndex),
                            "delta": .object(["type": .string("input_json_delta"), "partial_json": .string(pending)])
                        ], event: "content_block_delta")
                    }
                }

                func handleToolCalls(_ calls: [JSONValue]) {
                    for call in calls {
                        let key = call["index"]?.intValue ?? 0
                        var state = toolStates[key] ?? ToolState()
                        if let id = call["id"]?.stringValue, !id.isEmpty { state.id = id }
                        if let name = call["function"]?["name"]?.stringValue, !name.isEmpty { state.name = name }
                        if let fragment = call["function"]?["arguments"]?.stringValue, !fragment.isEmpty {
                            if state.anthroIndex == nil {
                                state.pending += fragment
                            } else if let anthroIndex = state.anthroIndex, case .tool(let openIndex) = openKind, openIndex == anthroIndex {
                                state.arguments += fragment
                                toolArguments += fragment
                                outputTokens += max(1, fragment.count / 4)
                                emit([
                                    "type": .string("content_block_delta"),
                                    "index": .int(anthroIndex),
                                    "delta": .object(["type": .string("input_json_delta"), "partial_json": .string(fragment)])
                                ], event: "content_block_delta")
                            } else {
                                state.arguments += fragment
                                toolArguments += fragment
                            }
                        }
                        if state.anthroIndex == nil, !state.id.isEmpty || !state.name.isEmpty {
                            startToolBlock(index: key, state: &state)
                        }
                        toolStates[key] = state
                    }
                }

                func handleEvent(_ event: SSEEvent) {
                    if event.data == "[DONE]" {
                        return
                    }
                    guard let json = try? JSONValue.parse(event.data), let object = json.objectValue else { return }
                    if let error = object["error"] {
                        let message = error["message"]?.stringValue ?? error.stringValue ?? "Upstream stream failed."
                        emit([
                            "type": .string("error"),
                            "error": .object(["type": .string("api_error"), "message": .string(message)])
                        ], event: "error")
                        errorFlag.value = true
                        return
                    }
                    if let usage = object["usage"] {
                        if let prompt = usage["prompt_tokens"]?.intValue, prompt > 0 { inputTokens = prompt }
                        if let completion = usage["completion_tokens"]?.intValue, completion > 0 { outputTokens = completion }
                    }
                    guard let choices = object["choices"]?.arrayValue else { return }
                    for choice in choices {
                        if let reason = choice["finish_reason"]?.stringValue {
                            finishReason = reason
                        }
                        guard let delta = choice["delta"] else { continue }
                        if let text = delta["content"]?.stringValue, !text.isEmpty {
                            startTextBlock()
                            outputText += text
                            outputTokens += max(1, TokenEstimator.estimate(text))
                            if case .text(let index) = openKind {
                                emit([
                                    "type": .string("content_block_delta"),
                                    "index": .int(index),
                                    "delta": .object(["type": .string("text_delta"), "text": .string(text)])
                                ], event: "content_block_delta")
                            }
                        }
                        if let reasoning = delta["reasoning_content"]?.stringValue ?? delta["reasoning"]?.stringValue, !reasoning.isEmpty {
                            // Anthropic thinking deltas require a signed block. Keep
                            // reasoning private and do not leak it as text.
                            outputTokens += max(1, TokenEstimator.estimate(reasoning))
                        }
                        if let calls = delta["tool_calls"]?.arrayValue, !calls.isEmpty {
                            if textBlockActive { closeOpenBlock() }
                            handleToolCalls(calls)
                        }
                    }
                }

                startMessage()

                do {
                    for try await lineData in upstream.lines {
                        if Task.isCancelled { break }
                        let line = String(decoding: lineData, as: UTF8.self)
                        if let event = decoder.consume(line: line) {
                            handleEvent(event)
                        }
                        if errorFlag.value { break }
                    }
                    if !errorFlag.value, let finalEvent = decoder.finish() {
                        handleEvent(finalEvent)
                    }
                    if errorFlag.value {
                        continuation.finish()
                    } else {
                        if !anyBlock {
                            startTextBlock()
                        }
                        closeOpenBlock()
                        let stop = mapStopReason(finishReason, hasToolCalls: createdToolBlocks > 0)
                        let estimatedOutput = max(outputTokens, TokenEstimator.estimate(outputText + toolArguments))
                        emit([
                            "type": .string("message_delta"),
                            "delta": .object([
                                "stop_reason": .string(stop),
                                "stop_sequence": .null
                            ]),
                            "usage": .object(["output_tokens": .int(estimatedOutput)])
                        ], event: "message_delta")
                        emit(["type": .string("message_stop")], event: "message_stop")
                        continuation.finish()
                    }
                } catch {
                    let message = String(describing: error)
                    emit([
                        "type": .string("error"),
                        "error": .object(["type": .string("api_error"), "message": .string(message)])
                    ], event: "error")
                    continuation.finish()
                }
            }
            continuation.onTermination = { termination in
                if case .cancelled = termination { task.cancel() }
            }
        }
    }

    // MARK: - Content conversion helpers

    private enum OpenBlockKind {
        case text(Int)
        case tool(Int)

        var index: Int {
            switch self {
            case .text(let index), .tool(let index): index
            }
        }

        var isText: Bool {
            if case .text = self { return true }
            return false
        }
    }

    private static func convertAssistantMessage(_ content: JSONValue?) -> JSONValue? {
        guard let content else { return nil }
        var text = ""
        var toolCalls: [JSONValue] = []
        if let string = content.stringValue {
            text = string
        } else if let blocks = content.arrayValue {
            for block in blocks {
                switch block["type"]?.stringValue {
                case "text":
                    text += block["text"]?.stringValue ?? ""
                case "tool_use":
                    let arguments = block["input"]?.encodedString() ?? "{}"
                    toolCalls.append(.object([
                        "id": block["id"] ?? .string("toolu_" + randomHex()),
                        "type": .string("function"),
                        "function": .object([
                            "name": block["name"] ?? .string("tool"),
                            "arguments": .string(arguments)
                        ])
                    ]))
                default:
                    break
                }
            }
        }
        if text.isEmpty && toolCalls.isEmpty { return nil }
        var message: [String: JSONValue] = [
            "role": .string("assistant"),
            "content": text.isEmpty ? .null : .string(text)
        ]
        if !toolCalls.isEmpty { message["tool_calls"] = .array(toolCalls) }
        return .object(message)
    }

    private static func convertUserMessage(_ content: JSONValue?) -> [JSONValue] {
        guard let content else { return [] }
        if let string = content.stringValue {
            return [.object(["role": .string("user"), "content": .string(string)])]
        }
        guard let blocks = content.arrayValue else { return [] }
        var toolMessages: [JSONValue] = []
        var userParts: [JSONValue] = []
        var textAccumulator: [String] = []

        func flushText() {
            guard !textAccumulator.isEmpty else { return }
            userParts.append(.object(["type": .string("text"), "text": .string(textAccumulator.joined(separator: "\n"))]))
            textAccumulator.removeAll()
        }

        for block in blocks {
            switch block["type"]?.stringValue {
            case "text":
                textAccumulator.append(block["text"]?.stringValue ?? "")
            case "tool_result":
                flushText()
                let resultContent = flattenToolResult(block["content"])
                toolMessages.append(.object([
                    "role": .string("tool"),
                    "tool_call_id": block["tool_use_id"] ?? .string(""),
                    "content": .string(resultContent)
                ]))
            case "image":
                flushText()
                if let url = imageURL(from: block) {
                    userParts.append(.object([
                        "type": .string("image_url"),
                        "image_url": .object(["url": .string(url)])
                    ]))
                }
            case "document":
                flushText()
                let title = block["title"]?.stringValue ?? block["source"]?["media_type"]?.stringValue ?? "document"
                userParts.append(.object(["type": .string("text"), "text": .string("[Document attached: \(title)]")]))
            default:
                break
            }
        }
        flushText()

        var result = toolMessages
        if !userParts.isEmpty {
            if userParts.allSatisfy({ $0["type"]?.stringValue == "text" }) {
                let text = userParts.compactMap { $0["text"]?.stringValue }.joined(separator: "\n")
                result.append(.object(["role": .string("user"), "content": .string(text)]))
            } else {
                result.append(.object(["role": .string("user"), "content": .array(userParts)]))
            }
        }
        return result
    }

    private static func convertTool(_ tool: JSONValue) -> JSONValue? {
        guard let name = tool["name"]?.stringValue else { return nil }
        var function: [String: JSONValue] = ["name": .string(name)]
        if let description = tool["description"] { function["description"] = description }
        function["parameters"] = tool["input_schema"] ?? .object(["type": .string("object"), "properties": .object([:])])
        return .object(["type": .string("function"), "function": .object(function)])
    }

    private static func convertToolChoice(_ choice: JSONValue) -> JSONValue {
        guard let type = choice["type"]?.stringValue else { return .string("auto") }
        switch type {
        case "any": return .string("required")
        case "none": return .string("none")
        case "tool":
            let name = choice["name"]?.stringValue ?? "tool"
            return .object(["type": .string("function"), "function": .object(["name": .string(name)])])
        default: return .string("auto")
        }
    }

    private static func textParts(from value: JSONValue) -> [String] {
        if let string = value.stringValue { return [string] }
        guard let array = value.arrayValue else { return [] }
        return array.compactMap { block in
            if let text = block.stringValue { return text }
            if block["type"]?.stringValue == "text" { return block["text"]?.stringValue }
            return nil
        }
    }

    private static func flattenToolResult(_ value: JSONValue?) -> String {
        guard let value else { return "" }
        if let string = value.stringValue { return string }
        guard let blocks = value.arrayValue else { return value.encodedString() }
        var pieces: [String] = []
        for block in blocks {
            if let text = block.stringValue {
                pieces.append(text)
            } else if block["type"]?.stringValue == "text" {
                pieces.append(block["text"]?.stringValue ?? "")
            } else if block["type"]?.stringValue == "image" {
                pieces.append("[image returned by tool]")
            } else if let nested = block["content"] {
                pieces.append(flattenToolResult(nested))
            }
        }
        return pieces.joined(separator: "\n")
    }

    private static func imageURL(from block: JSONValue) -> String? {
        guard let source = block["source"] else { return nil }
        if source["type"]?.stringValue == "base64",
           let mediaType = source["media_type"]?.stringValue,
           let data = source["data"]?.stringValue {
            return "data:\(mediaType);base64,\(data)"
        }
        if source["type"]?.stringValue == "url", let url = source["url"]?.stringValue {
            return url
        }
        return nil
    }

    public static func parseArguments(_ value: JSONValue?) -> JSONValue {
        guard let value else { return .object([:]) }
        if let dict = value.objectValue { return .object(dict) }
        guard let string = value.stringValue else { return .object([:]) }
        if string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return .object([:]) }
        if let parsed = try? JSONValue.parse(string), parsed.objectValue != nil { return parsed }
        return .object(["raw": .string(string)])
    }

    private static func normalizeAnthropicError(_ error: JSONValue) -> JSONValue {
        if error.objectValue != nil {
            var object = error.objectValue ?? [:]
            if object["type"] == nil { object["type"] = .string("api_error") }
            return .object(object)
        }
        return .object(["type": .string("api_error"), "message": error])
    }

    public static func mapStopReason(_ reason: String?, hasToolCalls: Bool) -> String {
        switch reason {
        case "tool_calls", "function_call": return "tool_use"
        case "length": return "max_tokens"
        case "stop": return "end_turn"
        case "content_filter": return "end_turn"
        default: return hasToolCalls ? "tool_use" : "end_turn"
        }
    }

    private static func randomHex() -> String {
        UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(24).lowercased()
    }
}

private final class StreamErrorFlag: @unchecked Sendable {
    var value = false
}
