import Foundation

public enum TranslationError: Error, Sendable, CustomStringConvertible {
    case invalidJSON(String)
    case missingField(String)
    case unsupported(String)

    public var description: String {
        switch self {
        case .invalidJSON(let detail): "Invalid JSON body: \(detail)"
        case .missingField(let field): "Missing required field '\(field)'."
        case .unsupported(let detail): detail
        }
    }
}

public struct PreparedUpstreamRequest: Sendable {
    public var body: Data
    public var payload: JSONValue
    public var route: ModelRoute
    public var isStreaming: Bool
    public var notes: [String]
    public var guardResult: PayloadGuard.Result
    public var estimatedInputTokens: Int

    public init(
        body: Data,
        payload: JSONValue,
        route: ModelRoute,
        isStreaming: Bool,
        notes: [String],
        guardResult: PayloadGuard.Result,
        estimatedInputTokens: Int
    ) {
        self.body = body
        self.payload = payload
        self.route = route
        self.isStreaming = isStreaming
        self.notes = notes
        self.guardResult = guardResult
        self.estimatedInputTokens = estimatedInputTokens
    }

    public var payloadKB: Double { Double(body.count) / 1024.0 }
    public var upstreamModel: String { route.upstreamModel }
}

public enum TranslationCore {
    public static func finalize(
        payload: JSONValue,
        route: ModelRoute,
        configuration: ProxyConfiguration,
        isStreaming: Bool,
        initialNotes: [String] = [],
        tools: JSONValue? = nil
    ) -> PreparedUpstreamRequest {
        let sanitized = ParameterSanitizer.sanitize(
            payload: payload,
            route: route,
            injectHints: configuration.injectReasoningHints,
            extraNotes: initialNotes
        )
        let catalog = SmartToolCatalog.compact(
            payload: sanitized.payload,
            budgetTokens: configuration.toolTokenBudget,
            enabled: configuration.smartToolCatalog
        )
        var notes = sanitized.notes + catalog.notes

        // Smart compaction runs asynchronously in ProxyRouter. Avoid destroying
        // intelligence here when the request can still be summarized into the
        // hard ceiling. PayloadGuard remains the last-resort hard-limit protector.
        let originalBytes = catalog.payload.byteCount
        let guarded: PayloadGuard.Result
        if configuration.smartCompactionEnabled, originalBytes <= configuration.maximumPayloadBytes {
            guarded = PayloadGuard.Result(
                payload: catalog.payload,
                originalBytes: originalBytes,
                finalBytes: originalBytes,
                budgetBytes: configuration.payloadBudgetBytes,
                removedMessages: 0,
                truncatedItems: 0,
                notes: []
            )
        } else {
            guarded = PayloadGuard.apply(
                to: catalog.payload,
                budgetBytes: configuration.payloadBudgetBytes,
                hardLimitBytes: configuration.maximumPayloadBytes
            )
        }
        notes.append(contentsOf: guarded.notes)
        if guarded.wasCompacted {
            notes.append("Payload guard applied the hard-limit fallback at \(guarded.finalBytes / 1024) KB.")
        }
        let data = (try? guarded.payload.encodedData()) ?? Data("{}".utf8)
        let tokens = TokenEstimator.estimateChatPayload(guarded.payload, tools: tools ?? guarded.payload["tools"])
        return PreparedUpstreamRequest(
            body: data,
            payload: guarded.payload,
            route: route,
            isStreaming: isStreaming,
            notes: notes,
            guardResult: guarded,
            estimatedInputTokens: tokens
        )
    }

    public static func openAIError(message: String, type: String = "invalid_request_error", code: String? = nil, status: Int = 400) -> HTTPResponse {
        var error: [String: JSONValue] = [
            "message": .string(message),
            "type": .string(type)
        ]
        if let code { error["code"] = .string(code) }
        return .json(.object(["error": .object(error)]), status: status)
    }

    public static func anthropicError(message: String, type: String = "invalid_request_error", status: Int = 400) -> HTTPResponse {
        .json(
            .object([
                "type": .string("error"),
                "error": .object([
                    "type": .string(type),
                    "message": .string(message)
                ])
            ]),
            status: status,
            headers: ["anthropic-version": "2023-06-01"]
        )
    }

    public static func responseFailed(message: String, status: Int = 400) -> HTTPResponse {
        .json(
            .object([
                "error": .object([
                    "message": .string(message),
                    "type": .string("invalid_request_error")
                ])
            ]),
            status: status
        )
    }

    public static func modelSourceNote(_ route: ModelRoute) -> String? {
        guard route.requestedModel != route.selectedModel || route.requestedModel != route.upstreamModel else { return nil }
        return "\(route.requestedModel) → \(route.upstreamModel) (\(route.reason.label))"
    }
}

public enum TokenEstimator {
    public static func estimate(_ text: String) -> Int {
        guard !text.isEmpty else { return 0 }
        var count = 0
        for scalar in text.unicodeScalars {
            if scalar.value < 128 { count += 1 } else { count += 2 }
        }
        return max(1, count / 4)
    }

    public static func estimateChatPayload(_ payload: JSONValue, tools: JSONValue?) -> Int {
        var total = 3
        if let messages = payload["messages"]?.arrayValue {
            for message in messages {
                total += 4
                total += estimateContent(message["content"])
                if let calls = message["tool_calls"]?.arrayValue {
                    for call in calls {
                        total += estimate(call["function"]?["name"]?.stringValue ?? "")
                        total += estimate(call["function"]?["arguments"]?.stringValue ?? "")
                    }
                }
            }
        }
        if let system = payload["system"]?.stringValue {
            total += estimate(system)
        }
        if let tools {
            total += estimate(tools.encodedString())
        }
        return max(total, 1)
    }

    private static func estimateContent(_ content: JSONValue?) -> Int {
        guard let content else { return 0 }
        switch content {
        case .string(let text):
            return estimate(text)
        case .array(let parts):
            var total = 0
            for part in parts {
                total += estimate(part["text"]?.stringValue ?? "")
                if let nested = part["content"] {
                    total += estimateContent(nested)
                }
                if part["type"]?.stringValue == "image_url" { total += 256 }
            }
            return total
        case .object(let dictionary):
            var total = 0
            for value in dictionary.values { total += estimateContent(value) }
            return total
        default:
            return 0
        }
    }
}
