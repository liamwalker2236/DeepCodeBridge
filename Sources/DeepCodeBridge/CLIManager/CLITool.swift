import Foundation

public struct CLITool: Identifiable, Hashable, Sendable {
    public let id: String
    public let source: CLISource
    public let displayName: String
    public let command: String
    public let tagline: String
    public let symbol: String
    public let accent: String
    public let configPath: String
    public let docsURL: URL
    public let installCommand: String
    public let updateCommand: String
    public let versionCommand: String

    public init(
        id: String,
        source: CLISource,
        displayName: String,
        command: String,
        tagline: String,
        symbol: String,
        accent: String,
        configPath: String,
        docsURL: URL,
        installCommand: String,
        updateCommand: String,
        versionCommand: String
    ) {
        self.id = id
        self.source = source
        self.displayName = displayName
        self.command = command
        self.tagline = tagline
        self.symbol = symbol
        self.accent = accent
        self.configPath = configPath
        self.docsURL = docsURL
        self.installCommand = installCommand
        self.updateCommand = updateCommand
        self.versionCommand = versionCommand
    }

    public var homeRelativeConfigPath: String {
        configPath.replacingOccurrences(of: FileManager.default.homeDirectoryForCurrentUser.path, with: "~")
    }
}

public enum CLIToolCatalog {
    public static let tools: [CLITool] = [
        CLITool(
            id: "claude",
            source: .claudeCode,
            displayName: "Claude Code",
            command: "claude",
            tagline: "Anthropic's terminal agent, routed through DeepAI Code.",
            symbol: "c.circle",
            accent: "#D97757",
            configPath: "~/.claude/settings.json",
            docsURL: URL(string: "https://docs.anthropic.com/en/docs/claude-code")!,
            installCommand: "npm install -g @anthropic-ai/claude-code@latest",
            updateCommand: "npm install -g @anthropic-ai/claude-code@latest",
            versionCommand: "claude --version"
        ),
        CLITool(
            id: "opencode",
            source: .openCode,
            displayName: "OpenCode",
            command: "opencode",
            tagline: "Open-source terminal coding agent with custom providers.",
            symbol: "chevron.left.forwardslash.chevron.right",
            accent: "#F5A524",
            configPath: "~/.config/opencode/opencode.jsonc",
            docsURL: URL(string: "https://opencode.ai/docs/providers/")!,
            installCommand: "npm install -g opencode-ai@latest",
            updateCommand: "npm install -g opencode-ai@latest",
            versionCommand: "opencode --version"
        ),
        CLITool(
            id: "codex",
            source: .codex,
            displayName: "Codex CLI",
            command: "codex",
            tagline: "OpenAI's local coding agent with configurable model providers.",
            symbol: "terminal",
            accent: "#7C8798",
            configPath: "~/.codex/config.toml",
            docsURL: URL(string: "https://developers.openai.com/codex/config-reference")!,
            installCommand: "npm install -g @openai/codex@latest",
            updateCommand: "npm install -g @openai/codex@latest",
            versionCommand: "codex --version"
        ),
        CLITool(
            id: "aider",
            source: .aider,
            displayName: "Aider",
            command: "aider",
            tagline: "Git-native pair programming in the terminal.",
            symbol: "point.topleft.down.to.point.bottomright.curvepath",
            accent: "#4CAF88",
            configPath: "~/.aider.conf.yml",
            docsURL: URL(string: "https://aider.chat/docs/llms/openai-compat.html")!,
            installCommand: "if command -v brew >/dev/null 2>&1; then brew install aider; else python3 -m pip install --user --upgrade aider-chat; fi",
            updateCommand: "if command -v brew >/dev/null 2>&1; then brew upgrade aider; else python3 -m pip install --user --upgrade aider-chat; fi",
            versionCommand: "aider --version"
        )
    ]

    public static func tool(for source: CLISource) -> CLITool? {
        tools.first { $0.source == source }
    }
}

public enum CLIConfigState: String, Sendable {
    case configured
    case notConfigured
    case unknown

    public var label: String {
        switch self {
        case .configured: "Configured"
        case .notConfigured: "Not configured"
        case .unknown: "Unknown"
        }
    }
}

public struct CLIStatus: Identifiable, Sendable {
    public let tool: CLITool
    public var installed: Bool
    public var path: String?
    public var version: String?
    public var configState: CLIConfigState
    public var error: String?

    public var id: String { tool.id }

    public init(
        tool: CLITool,
        installed: Bool = false,
        path: String? = nil,
        version: String? = nil,
        configState: CLIConfigState = .unknown,
        error: String? = nil
    ) {
        self.tool = tool
        self.installed = installed
        self.path = path
        self.version = version
        self.configState = configState
        self.error = error
    }
}

public enum CLIToolPaths {
    public static let home = FileManager.default.homeDirectoryForCurrentUser

    public static func expand(_ path: String) -> URL {
        if path.hasPrefix("~/") {
            return home.appendingPathComponent(String(path.dropFirst(2)))
        }
        return URL(fileURLWithPath: path)
    }

    public static let candidateDirectories: [String] = [
        "/opt/homebrew/bin",
        "/usr/local/bin",
        "/usr/bin",
        home.appendingPathComponent(".local/bin").path,
        home.appendingPathComponent(".bun/bin").path,
        home.appendingPathComponent(".npm-global/bin").path,
        home.appendingPathComponent(".cargo/bin").path
    ]
}
