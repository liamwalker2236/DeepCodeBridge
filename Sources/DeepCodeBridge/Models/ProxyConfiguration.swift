import Foundation

public enum AppInfo {
    public static let name = "DeepCodeBridge"
    public static let version = "1.0.0"
    public static let build = "1"
    public static let upstreamClientVersion = "0.3.55"
    public static let upstreamLane = "8"
    public static let hardPayloadLimit = 196_608
}

public struct RetryPolicy: Sendable, Equatable {
    public var maximumAttempts: Int
    public var baseDelay: TimeInterval
    public var maximumDelay: TimeInterval
    public var jitter: Double

    public init(maximumAttempts: Int = 5, baseDelay: TimeInterval = 0.5, maximumDelay: TimeInterval = 12, jitter: Double = 0.25) {
        self.maximumAttempts = maximumAttempts
        self.baseDelay = baseDelay
        self.maximumDelay = maximumDelay
        self.jitter = jitter
    }

    public func delay(forAttempt attempt: Int) -> TimeInterval {
        guard attempt > 0 else { return 0 }
        let exponential = baseDelay * pow(2, Double(attempt - 1))
        let capped = min(maximumDelay, exponential)
        let random = Double.random(in: 0...(max(0, jitter) * capped))
        return capped + random
    }
}

/// Immutable snapshot handed to the local server. Rebuilding this is what makes
/// settings changes take effect without any shared mutable state.
public struct ProxyConfiguration: Sendable {
    public var port: Int
    public var upstreamBaseURL: URL
    public var apiKey: String
    public var machineID: String
    public var machineSource: String
    public var instanceID: String
    public var lane: String
    public var clientVersion: String
    public var globalOverrideEnabled: Bool
    public var globalOverrideModel: String
    public var cliOverrides: [String: String]
    public var injectReasoningHints: Bool
    public var payloadBudgetBytes: Int
    public var maximumPayloadBytes: Int
    public var retryPolicy: RetryPolicy
    public var smartCompactionEnabled: Bool
    public var smartCompactionThresholdBytes: Int
    public var failoverEnabled: Bool
    public var failoverModels: [String]
    public var summaryModel: String
    public var smartToolCatalog: Bool
    public var toolTokenBudget: Int
    public var gitCheckpointsEnabled: Bool
    public var checkpointProjectPath: String?

    public init(
        port: Int,
        upstreamBaseURL: URL,
        apiKey: String,
        machineID: String,
        machineSource: String,
        instanceID: String = ProxyConfiguration.makeInstanceID(),
        lane: String = AppInfo.upstreamLane,
        clientVersion: String = AppInfo.upstreamClientVersion,
        globalOverrideEnabled: Bool = false,
        globalOverrideModel: String = ModelCatalog.defaultModel.id,
        cliOverrides: [String: String] = [:],
        injectReasoningHints: Bool = true,
        payloadBudgetBytes: Int = 185 * 1024,
        maximumPayloadBytes: Int = AppInfo.hardPayloadLimit,
        retryPolicy: RetryPolicy = RetryPolicy(),
        smartCompactionEnabled: Bool = true,
        smartCompactionThresholdBytes: Int = 175 * 1024,
        failoverEnabled: Bool = true,
        failoverModels: [String] = ["deepseek/deepseek-v4.1-flash-1017", "zai/glm-5.3-flash", "openai/gpt-6-luna"],
        summaryModel: String = "zai/glm-5.3-flash",
        smartToolCatalog: Bool = true,
        toolTokenBudget: Int = 32_000,
        gitCheckpointsEnabled: Bool = true,
        checkpointProjectPath: String? = nil
    ) {
        self.port = port
        self.upstreamBaseURL = upstreamBaseURL
        self.apiKey = apiKey
        self.machineID = machineID
        self.machineSource = machineSource
        self.instanceID = instanceID
        self.lane = lane
        self.clientVersion = clientVersion
        self.globalOverrideEnabled = globalOverrideEnabled
        self.globalOverrideModel = globalOverrideModel
        self.cliOverrides = cliOverrides
        self.injectReasoningHints = injectReasoningHints
        self.payloadBudgetBytes = payloadBudgetBytes
        self.maximumPayloadBytes = maximumPayloadBytes
        self.retryPolicy = retryPolicy
        self.smartCompactionEnabled = smartCompactionEnabled
        self.smartCompactionThresholdBytes = smartCompactionThresholdBytes
        self.failoverEnabled = failoverEnabled
        self.failoverModels = failoverModels
        self.summaryModel = summaryModel
        self.smartToolCatalog = smartToolCatalog
        self.toolTokenBudget = toolTokenBudget
        self.gitCheckpointsEnabled = gitCheckpointsEnabled
        self.checkpointProjectPath = checkpointProjectPath
    }

    public var localBaseURL: String { "http://127.0.0.1:\(port)" }
    public var hasAPIKey: Bool { !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    public func override(for source: CLISource) -> String? {
        guard let raw = cliOverrides[source.rawValue]?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else { return nil }
        return raw
    }

    public static func makeInstanceID() -> String {
        var bytes = [UInt8](repeating: 0, count: 16)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        if status != errSecSuccess {
            return UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        }
        return bytes.map { String(format: "%02x", $0) }.joined()
    }
}
