import Foundation
import Observation

@MainActor
@Observable
public final class MCPStore {
    public static let enabledKey = "DeepCodeBridge.mcp.enabled.v1"
    public static let customKey = "DeepCodeBridge.mcp.custom.v1"
    public static let keychainService = "com.deepcodebridge.mcp"

    public private(set) var enabledIDs: Set<String>
    public private(set) var customServers: [MCPServerDefinition]
    public private(set) var lastSyncResults: [MCPClientSyncResult] = []
    public var lastError: String?

    private let defaults: UserDefaults
    private var secretCache: [String: String] = [:]

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.enabledIDs = Set(defaults.stringArray(forKey: Self.enabledKey) ?? [])
        if let data = defaults.data(forKey: Self.customKey),
           let decoded = try? JSONDecoder().decode([MCPServerDefinition].self, from: data) {
            self.customServers = decoded
        } else {
            self.customServers = []
        }
    }

    public var allServers: [MCPServerDefinition] {
        MCPCatalog.servers + customServers
    }

    public var enabledServers: [MCPServerDefinition] {
        allServers.filter { enabledIDs.contains($0.id) }
    }

    public func definition(id: String) -> MCPServerDefinition? {
        allServers.first { $0.id == id }
    }

    public func isEnabled(_ id: String) -> Bool {
        enabledIDs.contains(id)
    }

    public func setEnabled(_ enabled: Bool, serverID: String) {
        if enabled { enabledIDs.insert(serverID) } else { enabledIDs.remove(serverID) }
        defaults.set(Array(enabledIDs).sorted(), forKey: Self.enabledKey)
    }

    public func toggle(_ id: String) {
        setEnabled(!enabledIDs.contains(id), serverID: id)
    }

    // MARK: - Secrets

    public func secret(serverID: String, key: String) -> String {
        let account = Self.account(serverID: serverID, key: key)
        if let cached = secretCache[account] { return cached }
        let value = KeychainStore.load(service: Self.keychainService, account: account) ?? ""
        if !value.isEmpty { secretCache[account] = value }
        return value
    }

    public func hasSecret(serverID: String, key: String) -> Bool {
        let account = Self.account(serverID: serverID, key: key)
        if let cached = secretCache[account] { return !cached.isEmpty }
        return KeychainStore.exists(service: Self.keychainService, account: account)
    }

    public func setSecret(_ value: String, serverID: String, key: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let account = Self.account(serverID: serverID, key: key)
        if trimmed.isEmpty {
            secretCache.removeValue(forKey: account)
            KeychainStore.delete(service: Self.keychainService, account: account)
        } else {
            secretCache[account] = trimmed
            KeychainStore.save(trimmed, service: Self.keychainService, account: account)
        }
    }

    private static func account(serverID: String, key: String) -> String {
        "\(serverID)::\(key)"
    }

    // MARK: - Custom servers

    @discardableResult
    public func addCustomServer(
        name: String,
        command: String,
        argsText: String,
        environmentText: String,
        transport: MCPTransport = .stdio,
        url: String = "",
        summary: String = "Custom MCP server."
    ) throws -> MCPServerDefinition {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else { throw MCPError.invalidName("Give the server a name.") }
        let slug = Self.slug(trimmedName)
        var identifier = "custom-\(slug)"
        var suffix = 2
        let existingIDs = Set(allServers.map(\.id))
        while existingIDs.contains(identifier) {
            identifier = "custom-\(slug)-\(suffix)"
            suffix += 1
        }

        let environment = try CommandLineParser.parseEnvironment(environmentText)
        let fields = environment.keys.sorted().map { key in
            MCPEnvField(key: key, label: key, placeholder: "", isSecret: true, required: false)
        }

        let definition: MCPServerDefinition
        if transport == .http {
            let trimmedURL = url.trimmingCharacters(in: .whitespacesAndNewlines)
            guard URL(string: trimmedURL) != nil, !trimmedURL.isEmpty else {
                throw MCPError.invalidName("Enter a valid HTTP URL.")
            }
            definition = MCPServerDefinition(
                id: identifier,
                name: trimmedName,
                summary: summary,
                symbol: "network",
                category: "Custom",
                transport: .http,
                url: trimmedURL,
                envFields: fields,
                isCurated: false
            )
        } else {
            let trimmedCommand = command.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedCommand.isEmpty else { throw MCPError.invalidName("Enter an executable command.") }
            definition = MCPServerDefinition(
                id: identifier,
                name: trimmedName,
                summary: summary,
                symbol: "hammer",
                category: "Custom",
                transport: .stdio,
                command: trimmedCommand,
                args: CommandLineParser.split(argsText),
                envFields: fields,
                isCurated: false
            )
        }

        customServers.append(definition)
        for (key, value) in environment {
            setSecret(value, serverID: identifier, key: key)
        }
        setEnabled(true, serverID: identifier)
        persistCustom()
        return definition
    }

    /// Installs a server discovered in the Official Registry. The id is stable so
    /// re-installing updates the same entry instead of creating duplicates.
    @discardableResult
    public func addDiscoveredServer(
        _ definition: MCPServerDefinition,
        environment: [String: String]
    ) -> MCPServerDefinition {
        var definition = definition
        definition.isCurated = false
        if let index = customServers.firstIndex(where: { $0.id == definition.id }) {
            customServers[index] = definition
        } else {
            var id = definition.id
            var suffix = 2
            let existing = Set(allServers.map(\.id))
            while existing.contains(id) {
                id = definition.id + "-\(suffix)"
                suffix += 1
            }
            definition.id = id
            customServers.append(definition)
        }
        for (key, value) in environment where !value.isEmpty {
            setSecret(value, serverID: definition.id, key: key)
        }
        setEnabled(true, serverID: definition.id)
        persistCustom()
        return definition
    }

    public func removeCustomServer(id: String) {
        guard let definition = customServers.first(where: { $0.id == id }) else { return }
        for field in definition.envFields {
            setSecret("", serverID: id, key: field.key)
        }
        customServers.removeAll { $0.id == id }
        setEnabled(false, serverID: id)
        persistCustom()
    }

    private func persistCustom() {
        if let data = try? JSONEncoder().encode(customServers) {
            defaults.set(data, forKey: Self.customKey)
        }
    }

    // MARK: - Resolution & sync

    public func resolvedServers() throws -> [MCPResolvedServer] {
        try allServers.filter { enabledIDs.contains($0.id) }.map { definition in
            MCPResolvedServer(definition: definition, environment: try environment(for: definition))
        }
    }

    /// Resolves Keychain-backed fields without requiring the server to be enabled.
    /// Used by Test & Verify and by the registry dry run.
    public func environment(for definition: MCPServerDefinition) throws -> [String: String] {
        var environment: [String: String] = [:]
        for field in definition.envFields {
            let value = secret(serverID: definition.id, key: field.key)
            if value.isEmpty, field.required {
                throw MCPError.missingCredential(definition.name, field.key)
            }
            if !value.isEmpty { environment[field.key] = value }
        }
        return environment
    }

    public var managedIDs: Set<String> {
        Set(allServers.map(\.id))
    }

    public func recordSync(_ results: [MCPClientSyncResult]) {
        lastSyncResults = results
        lastError = results.first(where: { !$0.success })?.message
    }

    public func recordError(_ message: String) {
        lastError = message
    }

    private static func slug(_ value: String) -> String {
        let lowered = value.lowercased()
        let mapped = lowered.map { character -> Character in
            if character.isLetter || character.isNumber { return character }
            return "-"
        }
        let collapsed = String(mapped)
            .replacingOccurrences(of: "-+", with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return collapsed.isEmpty ? "server" : String(collapsed.prefix(48))
    }
}
