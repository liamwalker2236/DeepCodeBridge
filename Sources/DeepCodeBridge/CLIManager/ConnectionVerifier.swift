import Foundation

public enum BridgeProtocol: String, Sendable {
    case anthropic
    case chat
    case responses

    public var label: String {
        switch self {
        case .anthropic: "Anthropic Messages"
        case .chat: "OpenAI Chat Completions"
        case .responses: "OpenAI Responses"
        }
    }
}

public struct VerificationResult: Sendable {
    public let success: Bool
    public let message: String
    public let detail: String
    public let latencyMilliseconds: Int
    public let httpStatus: Int?

    public init(
        success: Bool,
        message: String,
        detail: String = "",
        latencyMilliseconds: Int = 0,
        httpStatus: Int? = nil
    ) {
        self.success = success
        self.message = message
        self.detail = detail
        self.latencyMilliseconds = latencyMilliseconds
        self.httpStatus = httpStatus
    }
}

/// Sends a small forced tool call through the local proxy, exercising routing,
/// protocol translation, the upstream request and the response translation. It
/// never shells out to the CLI, so it is safe to run while a CLI is open.
public struct ConnectionVerifier: Sendable {
    public let baseURL: URL
    public let model: DeepAIModel

    public init(host: String = "127.0.0.1", port: Int, model: DeepAIModel) {
        self.baseURL = URL(string: "http://\(host):\(port)")!
        self.model = model
    }

    public func verify(_ bridgeProtocol: BridgeProtocol) async -> VerificationResult {
        let started = Date()
        let request: URLRequest
        do {
            request = try makeRequest(bridgeProtocol)
        } catch {
            return VerificationResult(success: false, message: error.localizedDescription)
        }

        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 120
        configuration.timeoutIntervalForResource = 120
        configuration.waitsForConnectivity = false
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }

        do {
            let (data, response) = try await session.data(for: request)
            let elapsed = Int(Date().timeIntervalSince(started) * 1000)
            let status = (response as? HTTPURLResponse)?.statusCode
            let body = String(decoding: data, as: UTF8.self)
            guard let status, (200...299).contains(status) else {
                return VerificationResult(
                    success: false,
                    message: "Proxy returned HTTP \(status ?? 0).",
                    detail: Self.detail(from: body),
                    latencyMilliseconds: elapsed,
                    httpStatus: status
                )
            }
            let root = (try? JSONValue.decode(data)) ?? .null
            let called = calledBridgePing(root, protocol: bridgeProtocol)
            if called {
                return VerificationResult(
                    success: true,
                    message: "Forced tool call completed through the proxy.",
                    detail: "Round trip \(elapsed) ms · \(bridgeProtocol.label)",
                    latencyMilliseconds: elapsed,
                    httpStatus: status
                )
            }
            return VerificationResult(
                success: false,
                message: "Route works, but the model did not invoke bridge_ping.",
                detail: "The upstream answered HTTP 200 without a tool call. Try another model or run Verify again.\n\n" + Self.detail(from: body),
                latencyMilliseconds: elapsed,
                httpStatus: status
            )
        } catch {
            let elapsed = Int(Date().timeIntervalSince(started) * 1000)
            return VerificationResult(
                success: false,
                message: "Could not reach the proxy.",
                detail: error.localizedDescription,
                latencyMilliseconds: elapsed
            )
        }
    }

    private func makeRequest(_ bridgeProtocol: BridgeProtocol) throws -> URLRequest {
        let url: URL
        let body: JSONValue
        switch bridgeProtocol {
        case .anthropic:
            url = baseURL.appendingPathComponent("v1/messages")
            body = .object([
                "model": .string(model.id),
                "max_tokens": .int(192),
                "stream": .bool(false),
                "messages": .array([
                    .object([
                        "role": .string("user"),
                        "content": .string("Call the bridge_ping tool now with status set to ok. Do not reply with prose.")
                    ])
                ]),
                "tools": .array([
                    .object([
                        "name": .string("bridge_ping"),
                        "description": .string("DeepCodeBridge diagnostic. Call with status ok."),
                        "input_schema": .object([
                            "type": .string("object"),
                            "properties": .object([
                                "status": .object(["type": .string("string")])
                            ]),
                            "required": .array([.string("status")])
                        ])
                    ])
                ]),
                "tool_choice": .object([
                    "type": .string("tool"),
                    "name": .string("bridge_ping")
                ])
            ])
        case .chat:
            url = baseURL.appendingPathComponent("v1/chat/completions")
            body = .object([
                "model": .string(model.id),
                "max_tokens": .int(192),
                "stream": .bool(false),
                "messages": .array([
                    .object([
                        "role": .string("user"),
                        "content": .string("Call the bridge_ping tool now with status set to ok. Do not reply with prose.")
                    ])
                ]),
                "tools": .array([
                    .object([
                        "type": .string("function"),
                        "function": .object([
                            "name": .string("bridge_ping"),
                            "description": .string("DeepCodeBridge diagnostic. Call with status ok."),
                            "parameters": .object([
                                "type": .string("object"),
                                "properties": .object([
                                    "status": .object(["type": .string("string")])
                                ]),
                                "required": .array([.string("status")])
                            ])
                        ])
                    ])
                ]),
                "tool_choice": .object([
                    "type": .string("function"),
                    "function": .object(["name": .string("bridge_ping")])
                ])
            ])
        case .responses:
            url = baseURL.appendingPathComponent("v1/responses")
            body = .object([
                "model": .string(model.id),
                "max_output_tokens": .int(192),
                "stream": .bool(false),
                "input": .string("Call the bridge_ping tool now with status set to ok. Do not reply with prose."),
                "tools": .array([
                    .object([
                        "type": .string("function"),
                        "name": .string("bridge_ping"),
                        "description": .string("DeepCodeBridge diagnostic. Call with status ok."),
                        "parameters": .object([
                            "type": .string("object"),
                            "properties": .object([
                                "status": .object(["type": .string("string")])
                            ]),
                            "required": .array([.string("status")])
                        ])
                    ])
                ]),
                "tool_choice": .object([
                    "type": .string("function"),
                    "name": .string("bridge_ping")
                ])
            ])
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 120
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("deepcode-bridge", forHTTPHeaderField: "Authorization")
        request.setValue("deepcode-bridge", forHTTPHeaderField: "x-api-key")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        request.setValue("DeepCodeBridge-Verifier/1.0", forHTTPHeaderField: "User-Agent")
        request.httpBody = try body.encodedData()
        return request
    }

    private func calledBridgePing(_ root: JSONValue, protocol bridgeProtocol: BridgeProtocol) -> Bool {
        switch bridgeProtocol {
        case .anthropic:
            guard case .array(let content)? = root["content"] else { return false }
            return content.contains { item in
                item["type"]?.stringValue == "tool_use" && item["name"]?.stringValue == "bridge_ping"
            }
        case .chat:
            guard let choice = root["choices"]?.arrayValue?.first else { return false }
            if let calls = choice["message"]?["tool_calls"]?.arrayValue {
                return calls.contains { $0["function"]?["name"]?.stringValue == "bridge_ping" }
            }
            return choice["message"]?["function_call"]?["name"]?.stringValue == "bridge_ping"
        case .responses:
            guard let output = root["output"]?.arrayValue else { return false }
            return output.contains { item in
                item["type"]?.stringValue == "function_call" && item["name"]?.stringValue == "bridge_ping"
            }
        }
    }

    private static func detail(from body: String) -> String {
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return "(empty response body)" }
        return trimmed.count > 2_400 ? String(trimmed.prefix(2_400)) + "…" : trimmed
    }
}
