import Foundation

/// A game engine that DeepCodeBridge can bridge into a coding agent.
public enum EngineType: String, CaseIterable, Codable, Identifiable, Sendable {
    case unity
    case unreal
    case godot

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .unity: "Unity"
        case .unreal: "Unreal Engine"
        case .godot: "Godot"
        }
    }

    public var shortName: String {
        switch self {
        case .unity: "Unity"
        case .unreal: "Unreal"
        case .godot: "Godot"
        }
    }

    public var symbolName: String {
        switch self {
        case .unity: "square.stack.3d.up.fill"
        case .unreal: "cube.transparent.fill"
        case .godot: "gamecontroller.fill"
        }
    }

    public var accent: String {
        switch self {
        case .unity: "D7D7DE"
        case .unreal: "4EA6FF"
        case .godot: "64B5F6"
        }
    }

    public var mcpID: String {
        switch self {
        case .unity: "unity-mcp"
        case .unreal: "ue-mcp"
        case .godot: "godot"
        }
    }
}

/// A live editor process with a resolved, validated project root.
public struct EngineSession: Identifiable, Hashable, Sendable {
    public let engine: EngineType
    public let projectPath: String
    public let projectName: String
    public let rawVersion: String
    public let editorBinary: String?
    public let processID: Int32
    public let detectedAt: Date

    public init(
        engine: EngineType,
        projectPath: String,
        projectName: String,
        rawVersion: String,
        editorBinary: String?,
        processID: Int32,
        detectedAt: Date = Date()
    ) {
        self.engine = engine
        self.projectPath = projectPath
        self.projectName = projectName
        self.rawVersion = rawVersion
        self.editorBinary = editorBinary
        self.processID = processID
        self.detectedAt = detectedAt
    }

    public var id: String { "\(engine.rawValue)::\(projectPath)" }

    public var versionLabel: String {
        guard !rawVersion.isEmpty else { return engine.displayName }
        if engine == .godot, !rawVersion.lowercased().hasPrefix("godot") {
            return "Godot \(rawVersion)"
        }
        if engine == .unreal, !rawVersion.lowercased().hasPrefix("unreal") {
            return "Unreal \(rawVersion)"
        }
        if engine == .unity, !rawVersion.lowercased().hasPrefix("unity") {
            return "Unity \(rawVersion)"
        }
        return rawVersion
    }

    public var projectURL: URL {
        URL(fileURLWithPath: projectPath, isDirectory: true)
    }

    public var projectPathDisplay: String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if projectPath == home { return "~" }
        if projectPath.hasPrefix(home + "/") {
            return "~" + projectPath.dropFirst(home.count)
        }
        return projectPath
    }

    public var mcpServerID: String { engine.mcpID }

    public var instructionsFileName: String { "AGENTS.md" }
}

public enum EngineTerminal: String, CaseIterable, Codable, Identifiable, Sendable {
    case terminal
    case iterm
    case ghostty
    case builtIn

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .terminal: "Terminal.app"
        case .iterm: "iTerm2"
        case .ghostty: "Ghostty"
        case .builtIn: "Built-in App Console"
        }
    }

    public var symbolName: String {
        switch self {
        case .terminal: "apple.terminal"
        case .iterm: "terminal.fill"
        case .ghostty: "rectangle.inset.filled.and.person.filled"
        case .builtIn: "macwindow"
        }
    }

    public var bundlePath: String? {
        switch self {
        case .terminal: "/System/Applications/Utilities/Terminal.app"
        case .iterm: "/Applications/iTerm.app"
        case .ghostty: "/Applications/Ghostty.app"
        case .builtIn: nil
        }
    }

    public var isInstalled: Bool {
        guard let bundlePath else { return true }
        return FileManager.default.fileExists(atPath: bundlePath)
    }

    public static func parse(_ raw: String) -> EngineTerminal {
        EngineTerminal(rawValue: raw) ?? .terminal
    }
}

public enum EngineCLI: String, CaseIterable, Codable, Identifiable, Sendable {
    case claude
    case opencode
    case codex

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .claude: "Claude Code"
        case .opencode: "OpenCode"
        case .codex: "Codex CLI"
        }
    }

    public var executable: String {
        switch self {
        case .claude: "claude"
        case .opencode: "opencode"
        case .codex: "codex"
        }
    }

    public var source: CLISource {
        switch self {
        case .claude: .claudeCode
        case .opencode: .openCode
        case .codex: .codex
        }
    }

    public var tool: CLITool? {
        CLIToolCatalog.tools.first { $0.source == source }
    }

    public static func parse(_ raw: String) -> EngineCLI {
        EngineCLI(rawValue: raw) ?? .claude
    }
}

public enum EngineBridgeState: String, Sendable {
    case detected
    case configuring
    case ready
    case failed

    public var label: String {
        switch self {
        case .detected: "Detected"
        case .configuring: "Configuring"
        case .ready: "Ready"
        case .failed: "Needs attention"
        }
    }

    public var sortRank: Int {
        switch self {
        case .configuring: 0
        case .ready: 1
        case .detected: 2
        case .failed: 3
        }
    }
}

/// Observable setup state for an engine session. This is deliberately a value
/// type: AppState updates a copy in its dictionary so SwiftUI can diff cleanly.
public struct EngineBridgeStatus: Identifiable, Sendable {
    public var session: EngineSession
    public var state: EngineBridgeState
    public var pluginReady: Bool
    public var mcpConfigured: Bool
    public var instructionPath: String?
    public var log: String
    public var error: String?
    public var updatedAt: Date

    public init(
        session: EngineSession,
        state: EngineBridgeState = .detected,
        pluginReady: Bool = false,
        mcpConfigured: Bool = false,
        instructionPath: String? = nil,
        log: String = "",
        error: String? = nil,
        updatedAt: Date = Date()
    ) {
        self.session = session
        self.state = state
        self.pluginReady = pluginReady
        self.mcpConfigured = mcpConfigured
        self.instructionPath = instructionPath
        self.log = log
        self.error = error
        self.updatedAt = updatedAt
    }

    public var id: String { session.id }

    public var statusLine: String {
        if state == .configuring { return "Installing editor bridge and MCP configuration…" }
        if state == .failed { return error ?? "Setup needs attention." }
        if pluginReady && mcpConfigured { return "Editor plugin ready · MCP configured" }
        if !pluginReady && !mcpConfigured { return "Not configured yet" }
        if !pluginReady { return "MCP written · editor plugin needs a restart" }
        return "Editor plugin ready · MCP not configured"
    }
}

public struct EngineSetupOptions: Sendable {
    public var useUnityOfficialCLI: Bool
    public var installMissingEditorBridges: Bool

    public init(useUnityOfficialCLI: Bool = false, installMissingEditorBridges: Bool = true) {
        self.useUnityOfficialCLI = useUnityOfficialCLI
        self.installMissingEditorBridges = installMissingEditorBridges
    }
}

public struct EngineSetupResult: Sendable {
    public var pluginReady: Bool
    public var mcpConfigured: Bool
    public var instructionPath: String?
    public var changedFiles: [String]
    public var warnings: [String]
    public var log: String

    public init(
        pluginReady: Bool,
        mcpConfigured: Bool,
        instructionPath: String?,
        changedFiles: [String],
        warnings: [String],
        log: String
    ) {
        self.pluginReady = pluginReady
        self.mcpConfigured = mcpConfigured
        self.instructionPath = instructionPath
        self.changedFiles = changedFiles
        self.warnings = warnings
        self.log = log
    }

    public var succeeded: Bool { mcpConfigured }
    public var summary: String {
        if warnings.isEmpty {
            return mcpConfigured ? "MCP bridge configured." : "MCP configuration was not written."
        }
        return warnings.joined(separator: " ")
    }
}

public struct EngineLaunchRequest: Sendable {
    public var session: EngineSession
    public var cli: EngineCLI
    public var terminal: EngineTerminal
    public var model: String
    public var port: Int

    public init(session: EngineSession, cli: EngineCLI, terminal: EngineTerminal, model: String, port: Int) {
        self.session = session
        self.cli = cli
        self.terminal = terminal
        self.model = model
        self.port = port
    }
}

public struct EngineLaunchResult: Sendable {
    public var terminal: EngineTerminal
    public var usedFallbackTerminal: Bool
    public var scriptPath: String
    public var warning: String?

    public init(terminal: EngineTerminal, usedFallbackTerminal: Bool, scriptPath: String, warning: String? = nil) {
        self.terminal = terminal
        self.usedFallbackTerminal = usedFallbackTerminal
        self.scriptPath = scriptPath
        self.warning = warning
    }
}

public enum EngineError: Error, LocalizedError {
    case noProject(String)
    case missingFile(String)
    case invalidConfig(String)
    case processFailed(String)
    case terminalUnavailable(EngineTerminal)
    case proxyOffline

    public var errorDescription: String? {
        switch self {
        case .noProject(let path): "No supported engine project was found at \(path)."
        case .missingFile(let path): "Required project file is missing: \(path)"
        case .invalidConfig(let message): message
        case .processFailed(let message): message
        case .terminalUnavailable(let terminal): "\(terminal.displayName) is not installed."
        case .proxyOffline: "Start the local bridge before opening an AI terminal."
        }
    }
}
