import Foundation

public struct UpstreamHealth: Sendable, Equatable {
    public enum State: String, Sendable {
        case unknown
        case checking
        case healthy
        case degraded
        case unauthorized
        case unreachable

        public var label: String {
            switch self {
            case .unknown: "Not checked"
            case .checking: "Checking"
            case .healthy: "Authenticated"
            case .degraded: "Degraded"
            case .unauthorized: "Auth failed"
            case .unreachable: "Unreachable"
            }
        }
    }

    public var state: State
    public var message: String
    public var latencyMilliseconds: Int?
    public var lastChecked: Date?
    public var modelCount: Int?
    public var availableModels: [String]

    public init(
        state: State = .unknown,
        message: String = "No session check has run yet.",
        latencyMilliseconds: Int? = nil,
        lastChecked: Date? = nil,
        modelCount: Int? = nil,
        availableModels: [String] = []
    ) {
        self.state = state
        self.message = message
        self.latencyMilliseconds = latencyMilliseconds
        self.lastChecked = lastChecked
        self.modelCount = modelCount
        self.availableModels = availableModels
    }

    public static let initial = UpstreamHealth()

    public var latencyDescription: String {
        guard let latencyMilliseconds else { return "—" }
        return "\(latencyMilliseconds) ms"
    }

    public var lastCheckedDescription: String {
        guard let lastChecked else { return "Never" }
        return lastChecked.formatted(date: .omitted, time: .standard)
    }
}

public struct TheosStatus: Sendable, Equatable {
    public var balance: String?
    public var granted: String?
    public var laneVersion: Int?
    public var checkInNonce: String?
    public var rawMessage: String?
}
