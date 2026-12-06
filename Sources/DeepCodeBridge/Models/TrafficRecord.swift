import Foundation

/// A single inspectable proxy exchange shown in the live traffic inspector.
public struct TrafficRecord: Identifiable, Sendable, Hashable {
    public enum Outcome: String, Sendable {
        case inFlight
        case success
        case upstreamError
        case clientError
        case cancelled

        public var label: String {
            switch self {
            case .inFlight: "Streaming"
            case .success: "OK"
            case .upstreamError: "Upstream"
            case .clientError: "Client"
            case .cancelled: "Cancelled"
            }
        }
    }

    public let id: UUID
    public let timestamp: Date
    public var source: CLISource
    public var method: String
    public var path: String
    public var upstreamPath: String
    public var requestedModel: String
    public var routedModel: String
    public var payloadBytes: Int
    public var responseBytes: Int
    public var statusCode: Int?
    public var latencyMilliseconds: Int?
    public var streaming: Bool
    public var outcome: Outcome
    public var errorMessage: String?
    public var sanitizerNotes: [String]
    public var requestJSON: String
    public var responseJSON: String
    public var finishedAt: Date?

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        source: CLISource,
        method: String,
        path: String,
        upstreamPath: String = "",
        requestedModel: String = "",
        routedModel: String = "",
        payloadBytes: Int = 0,
        responseBytes: Int = 0,
        statusCode: Int? = nil,
        latencyMilliseconds: Int? = nil,
        streaming: Bool = false,
        outcome: Outcome = .inFlight,
        errorMessage: String? = nil,
        sanitizerNotes: [String] = [],
        requestJSON: String = "",
        responseJSON: String = "",
        finishedAt: Date? = nil
    ) {
        self.id = id
        self.timestamp = timestamp
        self.source = source
        self.method = method
        self.path = path
        self.upstreamPath = upstreamPath
        self.requestedModel = requestedModel
        self.routedModel = routedModel
        self.payloadBytes = payloadBytes
        self.responseBytes = responseBytes
        self.statusCode = statusCode
        self.latencyMilliseconds = latencyMilliseconds
        self.streaming = streaming
        self.outcome = outcome
        self.errorMessage = errorMessage
        self.sanitizerNotes = sanitizerNotes
        self.requestJSON = requestJSON
        self.responseJSON = responseJSON
        self.finishedAt = finishedAt
    }

    public var payloadKB: Double {
        Double(payloadBytes) / 1024.0
    }

    public var responseKB: Double {
        Double(responseBytes) / 1024.0
    }

    public var payloadDescription: String {
        String(format: "%.1f KB", payloadKB)
    }

    public var latencyDescription: String {
        guard let latencyMilliseconds else { return "—" }
        if latencyMilliseconds < 1_000 { return "\(latencyMilliseconds) ms" }
        return String(format: "%.1f s", Double(latencyMilliseconds) / 1_000.0)
    }

    public var modelDescription: String {
        guard !requestedModel.isEmpty else { return routedModel }
        if requestedModel == routedModel { return routedModel }
        return "\(requestedModel) → \(routedModel)"
    }
}
