import Foundation
import Observation

/// User-facing, persisted proxy and integration settings.
///
/// The manual API key is deliberately *not* stored here: it lives in the Keychain
/// and is held by AppState. Everything else is safe to keep in UserDefaults.
@MainActor
@Observable
public final class AppSettings {
    public static let storageKey = "DeepCodeBridge.settings.v1"

    public var port: Int { didSet { persist() } }
    public var autoStartServer: Bool { didSet { persist() } }
    public var globalOverrideEnabled: Bool { didSet { persist() } }
    public var globalOverrideModel: String { didSet { persist() } }
    public var cliOverrides: [String: String] { didSet { persist() } }
    public var autoSyncConfig: Bool { didSet { persist() } }
    public var injectReasoningHints: Bool { didSet { persist() } }
    public var payloadBudgetKB: Int { didSet { persist() } }
    public var upstreamBaseURL: String { didSet { persist() } }
    public var useManualAPIKey: Bool { didSet { persist() } }
    public var autoDetectCredentials: Bool { didSet { persist() } }
    public var autoHealthChecks: Bool { didSet { persist() } }
    public var hardwareIdentifierOverride: String { didSet { persist() } }
    public var retainTrafficCount: Int { didSet { persist() } }
    public var codexWireAPI: String { didSet { persist() } }
    public var engineAutoSetup: Bool { didSet { persist() } }
    public var engineAutoLaunch: Bool { didSet { persist() } }
    public var engineTerminal: String { didSet { persist() } }
    public var engineCLI: String { didSet { persist() } }
    public var engineUnityOfficialCLI: Bool { didSet { persist() } }
    public var smartCompactionEnabled: Bool { didSet { persist() } }
    public var smartCompactionThresholdKB: Int { didSet { persist() } }
    public var failoverEnabled: Bool { didSet { persist() } }
    public var routingPreset: String { didSet { persist() } }
    public var mcpSmartCatalog: Bool { didSet { persist() } }
    public var mcpToolBudget: Int { didSet { persist() } }
    public var gitCheckpoints: Bool { didSet { persist() } }
    public var notificationsEnabled: Bool { didSet { persist() } }
    public var launchAtLogin: Bool { didSet { persist() } }
    public var studioProjectPath: String { didSet { persist() } }
    public var claudeCommandFirewall: Bool { didSet { persist() } }
    public var opencodeCommandFirewall: Bool { didSet { persist() } }

    /// Set by AppState after initialization so every persisted settings change can
    /// refresh the router and optionally re-sync CLI configurations.
    public var onChange: (@MainActor () -> Void)?

    private let defaults: UserDefaults

    private struct Snapshot: Codable {
        var port: Int
        var autoStartServer: Bool
        var globalOverrideEnabled: Bool
        var globalOverrideModel: String
        var cliOverrides: [String: String]
        var autoSyncConfig: Bool
        var injectReasoningHints: Bool
        var payloadBudgetKB: Int
        var upstreamBaseURL: String
        var useManualAPIKey: Bool
        var autoDetectCredentials: Bool
        var autoHealthChecks: Bool
        var hardwareIdentifierOverride: String
        var retainTrafficCount: Int
        var codexWireAPI: String?
        var engineAutoSetup: Bool?
        var engineAutoLaunch: Bool?
        var engineTerminal: String?
        var engineCLI: String?
        var engineUnityOfficialCLI: Bool?
        var smartCompactionEnabled: Bool?
        var smartCompactionThresholdKB: Int?
        var failoverEnabled: Bool?
        var routingPreset: String?
        var mcpSmartCatalog: Bool?
        var mcpToolBudget: Int?
        var gitCheckpoints: Bool?
        var notificationsEnabled: Bool?
        var launchAtLogin: Bool?
        var studioProjectPath: String?
        var claudeCommandFirewall: Bool?
        var opencodeCommandFirewall: Bool?
    }

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let snapshot: Snapshot?
        if let data = defaults.data(forKey: Self.storageKey),
           let decoded = try? JSONDecoder().decode(Snapshot.self, from: data) {
            snapshot = decoded
        } else {
            snapshot = nil
        }
        port = snapshot?.port ?? 8787
        autoStartServer = snapshot?.autoStartServer ?? true
        globalOverrideEnabled = snapshot?.globalOverrideEnabled ?? false
        globalOverrideModel = snapshot?.globalOverrideModel ?? ModelCatalog.defaultModel.id
        cliOverrides = snapshot?.cliOverrides ?? [:]
        autoSyncConfig = snapshot?.autoSyncConfig ?? false
        injectReasoningHints = snapshot?.injectReasoningHints ?? true
        payloadBudgetKB = snapshot?.payloadBudgetKB ?? 185
        upstreamBaseURL = snapshot?.upstreamBaseURL ?? "https://api.deepai.org/deepai_code"
        useManualAPIKey = snapshot?.useManualAPIKey ?? false
        autoDetectCredentials = snapshot?.autoDetectCredentials ?? true
        autoHealthChecks = snapshot?.autoHealthChecks ?? true
        hardwareIdentifierOverride = snapshot?.hardwareIdentifierOverride ?? ""
        retainTrafficCount = snapshot?.retainTrafficCount ?? 250
        codexWireAPI = snapshot?.codexWireAPI ?? "chat"
        engineAutoSetup = snapshot?.engineAutoSetup ?? true
        engineAutoLaunch = snapshot?.engineAutoLaunch ?? false
        engineTerminal = snapshot?.engineTerminal ?? EngineTerminal.terminal.rawValue
        engineCLI = snapshot?.engineCLI ?? EngineCLI.claude.rawValue
        engineUnityOfficialCLI = snapshot?.engineUnityOfficialCLI ?? false
        smartCompactionEnabled = snapshot?.smartCompactionEnabled ?? true
        smartCompactionThresholdKB = snapshot?.smartCompactionThresholdKB ?? 175
        failoverEnabled = snapshot?.failoverEnabled ?? true
        routingPreset = snapshot?.routingPreset ?? RoutingPreset.unmetered.rawValue
        mcpSmartCatalog = snapshot?.mcpSmartCatalog ?? true
        mcpToolBudget = snapshot?.mcpToolBudget ?? 32_000
        gitCheckpoints = snapshot?.gitCheckpoints ?? true
        notificationsEnabled = snapshot?.notificationsEnabled ?? true
        launchAtLogin = snapshot?.launchAtLogin ?? false
        studioProjectPath = snapshot?.studioProjectPath ?? ""
        claudeCommandFirewall = snapshot?.claudeCommandFirewall ?? false
        opencodeCommandFirewall = snapshot?.opencodeCommandFirewall ?? false
    }

    public var baseURL: URL {
        if let url = URL(string: upstreamBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)),
           url.scheme != nil, url.host != nil {
            return url
        }
        return URL(string: "https://api.deepai.org/deepai_code")!
    }

    public var payloadBudgetBytes: Int {
        max(32_000, min(196_000, payloadBudgetKB * 1024))
    }

    /// Trigger smart summarization before the hard ceiling is reached. The
    /// default 175 KB leaves room for a summary and the newest tool result.
    public var smartCompactionThresholdBytes: Int {
        min(max(48_000, smartCompactionThresholdKB * 1024), AppInfo.hardPayloadLimit - 4_096)
    }

    public var currentRoutingPreset: RoutingPreset {
        let stored = RoutingPreset(rawValue: routingPreset) ?? .custom
        switch stored {
        case .custom:
            return .custom
        case .unmetered:
            // A preset is only shown as active when its mapping is still intact,
            // so the selected recipe never contradicts the visible routing.
            guard globalOverrideEnabled,
                  globalOverrideModel == RoutingPreset.planningModel,
                  cliOverrides.isEmpty else { return .custom }
        case .hybrid:
            guard !globalOverrideEnabled, let mapping = stored.mapping else { return .custom }
            var expected: [String: String] = [:]
            for (source, model) in mapping.overrides { expected[source.rawValue] = model }
            guard cliOverrides == expected else { return .custom }
        }
        return stored
    }

    public func applyRoutingPreset(_ preset: RoutingPreset) {
        routingPreset = preset.rawValue
        guard let mapping = preset.mapping else { return }
        if let global = mapping.global {
            globalOverrideEnabled = true
            globalOverrideModel = global
            cliOverrides = [:]
        } else {
            globalOverrideEnabled = false
            var overrides: [String: String] = [:]
            for (source, model) in mapping.overrides { overrides[source.rawValue] = model }
            cliOverrides = overrides
        }
    }

    public var localBaseURL: String {
        "http://127.0.0.1:\(port)"
    }

    public func override(for source: CLISource) -> String? {
        guard let value = cliOverrides[source.rawValue]?.trimmingCharacters(in: .whitespacesAndNewlines),
              !value.isEmpty else {
            return nil
        }
        return value
    }

    public func setOverride(_ model: String, for source: CLISource) {
        var copy = cliOverrides
        if model.isEmpty {
            copy.removeValue(forKey: source.rawValue)
        } else {
            copy[source.rawValue] = model
        }
        cliOverrides = copy
    }

    public func resetOverrides() {
        cliOverrides = [:]
    }

    private func persist() {
        let snapshot = Snapshot(
            port: port,
            autoStartServer: autoStartServer,
            globalOverrideEnabled: globalOverrideEnabled,
            globalOverrideModel: globalOverrideModel,
            cliOverrides: cliOverrides,
            autoSyncConfig: autoSyncConfig,
            injectReasoningHints: injectReasoningHints,
            payloadBudgetKB: payloadBudgetKB,
            upstreamBaseURL: upstreamBaseURL,
            useManualAPIKey: useManualAPIKey,
            autoDetectCredentials: autoDetectCredentials,
            autoHealthChecks: autoHealthChecks,
            hardwareIdentifierOverride: hardwareIdentifierOverride,
            retainTrafficCount: retainTrafficCount,
            codexWireAPI: codexWireAPI,
            engineAutoSetup: engineAutoSetup,
            engineAutoLaunch: engineAutoLaunch,
            engineTerminal: engineTerminal,
            engineCLI: engineCLI,
            engineUnityOfficialCLI: engineUnityOfficialCLI,
            smartCompactionEnabled: smartCompactionEnabled,
            smartCompactionThresholdKB: smartCompactionThresholdKB,
            failoverEnabled: failoverEnabled,
            routingPreset: routingPreset,
            mcpSmartCatalog: mcpSmartCatalog,
            mcpToolBudget: mcpToolBudget,
            gitCheckpoints: gitCheckpoints,
            notificationsEnabled: notificationsEnabled,
            launchAtLogin: launchAtLogin,
            studioProjectPath: studioProjectPath,
            claudeCommandFirewall: claudeCommandFirewall,
            opencodeCommandFirewall: opencodeCommandFirewall
        )
        if let data = try? JSONEncoder().encode(snapshot) {
            defaults.set(data, forKey: Self.storageKey)
        }
        onChange?()
    }
}
