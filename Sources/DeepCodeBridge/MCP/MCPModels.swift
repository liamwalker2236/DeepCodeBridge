import Foundation

public enum MCPTransport: String, Codable, Hashable, Sendable {
    case stdio
    case http

    public var label: String {
        switch self {
        case .stdio: "Local process"
        case .http: "Remote HTTP"
        }
    }
}

public struct MCPEnvField: Identifiable, Codable, Hashable, Sendable {
    public let key: String
    public let label: String
    public let placeholder: String
    public let isSecret: Bool
    public let required: Bool

    public var id: String { key }

    public init(key: String, label: String, placeholder: String, isSecret: Bool = true, required: Bool = true) {
        self.key = key
        self.label = label
        self.placeholder = placeholder
        self.isSecret = isSecret
        self.required = required
    }
}

public struct MCPServerDefinition: Identifiable, Codable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var summary: String
    public var symbol: String
    public var category: String
    public var transport: MCPTransport
    public var command: String
    public var args: [String]
    public var url: String?
    public var envFields: [MCPEnvField]
    public var docsURL: String?
    public var isCurated: Bool
    public var note: String?

    public init(
        id: String,
        name: String,
        summary: String,
        symbol: String = "puzzlepiece.extension",
        category: String = "Tools",
        transport: MCPTransport = .stdio,
        command: String = "",
        args: [String] = [],
        url: String? = nil,
        envFields: [MCPEnvField] = [],
        docsURL: String? = nil,
        isCurated: Bool = true,
        note: String? = nil
    ) {
        self.id = id
        self.name = name
        self.summary = summary
        self.symbol = symbol
        self.category = category
        self.transport = transport
        self.command = command
        self.args = args
        self.url = url
        self.envFields = envFields
        self.docsURL = docsURL
        self.isCurated = isCurated
        self.note = note
    }

    public var invocation: String {
        if transport == .http { return url ?? "" }
        return ([command] + args).joined(separator: " ")
    }
}

public enum MCPCatalog {
    public static var servers: [MCPServerDefinition] {
        [
            MCPServerDefinition(
                id: "filesystem",
                name: "Filesystem",
                summary: "Read, write and search files inside a permitted project folder.",
                symbol: "folder.badge.gearshape",
                category: "Core",
                command: "npx",
                args: ["-y", "@modelcontextprotocol/server-filesystem", defaultRoot],
                docsURL: "https://github.com/modelcontextprotocol/servers",
                note: "Permitted root: \(defaultRoot)"
            ),
            MCPServerDefinition(
                id: "github",
                name: "GitHub",
                summary: "Browse repositories, issues and pull requests from your GitHub account.",
                symbol: "cat",
                category: "Developer",
                command: "npx",
                args: ["-y", "@modelcontextprotocol/server-github"],
                envFields: [
                    MCPEnvField(key: "GITHUB_PERSONAL_ACCESS_TOKEN", label: "Personal access token", placeholder: "ghp_…")
                ],
                docsURL: "https://github.com/modelcontextprotocol/servers",
                note: "Create a fine-grained token with repository read access."
            ),
            MCPServerDefinition(
                id: "brave-search",
                name: "Brave Search",
                summary: "Private web, news and local search results inside your agent.",
                symbol: "magnifyingglass.circle",
                category: "Web",
                command: "npx",
                args: ["-y", "@modelcontextprotocol/server-brave-search"],
                envFields: [
                    MCPEnvField(key: "BRAVE_API_KEY", label: "Brave Search API key", placeholder: "BSA…")
                ],
                docsURL: "https://api.search.brave.com/app/keys"
            ),
            MCPServerDefinition(
                id: "fetch",
                name: "Fetch",
                summary: "Download pages and convert them to clean Markdown for the model.",
                symbol: "arrow.down.doc",
                category: "Web",
                command: "uvx",
                args: ["mcp-server-fetch"],
                docsURL: "https://github.com/modelcontextprotocol/servers",
                note: "Uses uv. Install it with: brew install uv"
            ),
            MCPServerDefinition(
                id: "context7",
                name: "Context7",
                summary: "Up-to-date, version-specific documentation and code examples.",
                symbol: "book.pages",
                category: "Knowledge",
                command: "npx",
                args: ["-y", "@upstash/context7-mcp"],
                envFields: [
                    MCPEnvField(key: "CONTEXT7_API_KEY", label: "Context7 API key (optional)", placeholder: "ctx7…", required: false)
                ],
                docsURL: "https://context7.com"
            ),
            MCPServerDefinition(
                id: "sequential-thinking",
                name: "Sequential Thinking",
                summary: "Scratchpad reasoning with branching, revision and verification.",
                symbol: "point.3.connected.trianglepath.dotted",
                category: "Reasoning",
                command: "npx",
                args: ["-y", "@modelcontextprotocol/server-sequential-thinking"],
                docsURL: "https://github.com/modelcontextprotocol/servers"
            ),
            MCPServerDefinition(
                id: "macos-automation",
                name: "macOS Automation",
                summary: "Notes, reminders, contacts, messages and other Apple apps.",
                symbol: "apple.logo",
                category: "macOS",
                command: "npx",
                args: ["-y", "@dhravya/apple-mcp"],
                docsURL: "https://github.com/Dhravya/apple-mcp",
                note: "macOS will ask for Automation permissions on first use."
            )
        ]
    }

    public static func server(id: String) -> MCPServerDefinition? {
        servers.first { $0.id == id }
    }

    private static var defaultRoot: String {
        let home = FileManager.default.homeDirectoryForCurrentUser
        for candidate in ["Projects", "Developer", "Code"] {
            let url = home.appendingPathComponent(candidate, isDirectory: true)
            if FileManager.default.fileExists(atPath: url.path) { return url.path }
        }
        return home.path
    }
}

public struct MCPResolvedServer: Sendable {
    public let definition: MCPServerDefinition
    public let environment: [String: String]

    public init(definition: MCPServerDefinition, environment: [String: String]) {
        self.definition = definition
        self.environment = environment
    }
}

public enum MCPClient: String, CaseIterable, Identifiable, Sendable {
    case claude
    case openCode
    case codex

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .claude: "Claude Code"
        case .openCode: "OpenCode"
        case .codex: "Codex CLI"
        }
    }

    public var configPath: String {
        switch self {
        case .claude: "~/.claude.json"
        case .openCode: "~/.config/opencode/opencode.jsonc"
        case .codex: "~/.codex/config.toml"
        }
    }
}

public struct MCPClientSyncResult: Identifiable, Sendable {
    public let client: MCPClient
    public let success: Bool
    public let message: String
    public let path: String

    public var id: String { client.id }
}

public enum MCPError: Error, LocalizedError {
    case missingCredential(String, String)
    case invalidEnvironment(String)
    case invalidName(String)

    public var errorDescription: String? {
        switch self {
        case .missingCredential(let server, let key):
            "Add \(key) for \(server) before installing it."
        case .invalidEnvironment(let message):
            message
        case .invalidName(let message):
            message
        }
    }
}

public enum CommandLineParser {
    public static func split(_ source: String) -> [String] {
        var result: [String] = []
        var current = ""
        var inSingle = false
        var inDouble = false
        var escaping = false
        var hasToken = false

        for character in source {
            if escaping {
                current.append(character)
                escaping = false
                hasToken = true
                continue
            }
            if character == "\\", !inSingle {
                escaping = true
                hasToken = true
                continue
            }
            if character == "'", !inDouble {
                inSingle.toggle()
                hasToken = true
                continue
            }
            if character == "\"", !inSingle {
                inDouble.toggle()
                hasToken = true
                continue
            }
            if character.isWhitespace, !inSingle, !inDouble {
                if hasToken {
                    result.append(current)
                    current = ""
                    hasToken = false
                }
                continue
            }
            current.append(character)
            hasToken = true
        }
        if hasToken { result.append(current) }
        return result
    }

    public static func parseEnvironment(_ source: String) throws -> [String: String] {
        var environment: [String: String] = [:]
        for rawLine in source.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            guard let equals = line.firstIndex(of: "=") else {
                throw MCPError.invalidEnvironment("Use KEY=value on each line.")
            }
            let key = line[..<equals].trimmingCharacters(in: .whitespaces)
            var value = line[line.index(after: equals)...].trimmingCharacters(in: .whitespaces)
            if value.count >= 2, value.hasPrefix("\""), value.hasSuffix("\"") {
                value.removeFirst()
                value.removeLast()
            }
            guard isValidEnvironmentKey(key) else {
                throw MCPError.invalidEnvironment("'\(key)' is not a valid environment variable name.")
            }
            environment[key] = value
        }
        return environment
    }

    public static func isValidEnvironmentKey(_ key: String) -> Bool {
        guard let first = key.first, first.isLetter || first == "_" else { return false }
        return key.dropFirst().allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" }
    }
}
