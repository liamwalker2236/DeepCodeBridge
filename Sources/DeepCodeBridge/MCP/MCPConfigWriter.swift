import Foundation

public enum MCPConfigWriter {
    /// Engine Auto-Bridge setup runs concurrently for every open project.
    /// Serialize the read/patch/backup/write cycle so one editor cannot clobber
    /// a server entry written by another.
    private static let writeLock = NSLock()

    public static func write(servers: [MCPResolvedServer], managedIDs: Set<String>) -> [MCPClientSyncResult] {
        synchronize(servers: servers, managedIDs: managedIDs)
    }

    /// Add or replace engine-owned servers without removing any other MCP
    /// entries. Used by the Engine Auto-Bridge so catalog servers and custom
    /// servers survive an editor setup pass.
    public static func upsert(servers: [MCPResolvedServer]) -> [MCPClientSyncResult] {
        synchronize(servers: servers, managedIDs: [])
    }

    private static func synchronize(servers: [MCPResolvedServer], managedIDs: Set<String>) -> [MCPClientSyncResult] {
        writeLock.lock()
        defer { writeLock.unlock() }
        return MCPClient.allCases.map { client in
            do {
                let path = try write(client: client, servers: servers, managedIDs: managedIDs)
                return MCPClientSyncResult(
                    client: client,
                    success: true,
                    message: "Wrote \(servers.count) server\(servers.count == 1 ? "" : "s").",
                    path: path
                )
            } catch {
                return MCPClientSyncResult(
                    client: client,
                    success: false,
                    message: error.localizedDescription,
                    path: client.configPath
                )
            }
        }
    }

    private static func write(
        client: MCPClient,
        servers: [MCPResolvedServer],
        managedIDs: Set<String>
    ) throws -> String {
        let url = CLIToolPaths.expand(client.configPath)
        let backup = try ConfigBackup.backup(url, label: "mcp-\(client.rawValue)")
        switch client {
        case .claude:
            try writeClaude(url: url, servers: servers, managedIDs: managedIDs)
        case .openCode:
            try writeOpenCode(url: url, servers: servers, managedIDs: managedIDs)
        case .codex:
            try writeCodex(url: url, servers: servers, managedIDs: managedIDs)
        }
        let suffix = backup.map { " · backup \($0.lastPathComponent)" } ?? ""
        return url.path + suffix
    }

    // MARK: - Claude

    private static func writeClaude(url: URL, servers: [MCPResolvedServer], managedIDs: Set<String>) throws {
        var root = try ConfigFile.readJSONObject(url)
        var existing = root["mcpServers"]?.objectValue ?? [:]
        for id in managedIDs where !servers.contains(where: { $0.definition.id == id }) {
            existing.removeValue(forKey: id)
        }
        for server in servers {
            existing[server.definition.id] = .object(claudeEntry(server))
        }
        root["mcpServers"] = .object(existing)
        try ConfigFile.writeJSON(root, to: url, userOnly: true)
    }

    private static func claudeEntry(_ server: MCPResolvedServer) -> [String: JSONValue] {
        let definition = server.definition
        if definition.transport == .http {
            var entry: [String: JSONValue] = [
                "type": .string("http"),
                "url": .string(definition.url ?? "")
            ]
            if !server.environment.isEmpty {
                entry["headers"] = .object(server.environment.mapValues { .string($0) })
            }
            return entry
        }
        var entry: [String: JSONValue] = [
            "command": .string(definition.command),
            "args": .array(definition.args.map { .string($0) })
        ]
        if !server.environment.isEmpty {
            entry["env"] = .object(server.environment.mapValues { .string($0) })
        }
        return entry
    }

    // MARK: - OpenCode

    private static func writeOpenCode(url: URL, servers: [MCPResolvedServer], managedIDs: Set<String>) throws {
        var root = try ConfigFile.readJSONObject(url)
        var existing = root["mcp"]?.objectValue ?? [:]
        for id in managedIDs where !servers.contains(where: { $0.definition.id == id }) {
            existing.removeValue(forKey: id)
        }
        for server in servers {
            existing[server.definition.id] = .object(openCodeEntry(server))
        }
        root["mcp"] = .object(existing)
        try ConfigFile.writeJSON(root, to: url, userOnly: true)
    }

    private static func openCodeEntry(_ server: MCPResolvedServer) -> [String: JSONValue] {
        let definition = server.definition
        if definition.transport == .http {
            var entry: [String: JSONValue] = [
                "type": .string("remote"),
                "url": .string(definition.url ?? ""),
                "enabled": .bool(true)
            ]
            if !server.environment.isEmpty {
                entry["headers"] = .object(server.environment.mapValues { .string($0) })
            }
            return entry
        }
        var entry: [String: JSONValue] = [
            "type": .string("local"),
            "command": .array(([definition.command] + definition.args).map { .string($0) }),
            "enabled": .bool(true)
        ]
        if !server.environment.isEmpty {
            entry["environment"] = .object(server.environment.mapValues { .string($0) })
        }
        return entry
    }

    // MARK: - Codex

    private static func writeCodex(url: URL, servers: [MCPResolvedServer], managedIDs: Set<String>) throws {
        let existing = try ConfigFile.readText(url)
        var sections: [(String, [String])] = []
        for server in servers {
            let definition = server.definition
            var lines: [String] = ["[mcp_servers.\(definition.id)]"]
            if definition.transport == .http {
                lines.append("url = \"\(TOML.escape(definition.url ?? ""))\"")
            } else {
                lines.append("command = \"\(TOML.escape(definition.command))\"")
                lines.append("args = [\(definition.args.map { "\"\(TOML.escape($0))\"" }.joined(separator: ", "))]")
                if !server.environment.isEmpty {
                    let pairs = server.environment.keys.sorted().map { key in
                        "\(key) = \"\(TOML.escape(server.environment[key] ?? ""))\""
                    }
                    lines.append("env = { \(pairs.joined(separator: ", ")) }")
                }
            }
            sections.append((definition.id, lines))
        }
        let updated = TOMLMCPPatch.apply(existing: existing, managedIDs: managedIDs, sections: sections)
        try ConfigFile.writeText(updated, to: url, userOnly: true)
    }
}

public enum TOMLMCPPatch {
    private struct Section {
        var name: String
        var lines: [String]
    }

    public static func apply(
        existing: String,
        managedIDs: Set<String>,
        sections: [(String, [String])]
    ) -> String {
        var lines = existing.components(separatedBy: "\n")
        if lines.last == "" { lines.removeLast() }
        if lines.count == 1 && lines[0].isEmpty { lines = [] }

        var preamble: [String] = []
        var parsed: [Section] = []
        var current: Section?
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("["), trimmed.hasSuffix("]"), !trimmed.hasPrefix("[[") {
                if let current { parsed.append(current) }
                let name = String(trimmed.dropFirst().dropLast())
                current = Section(name: name, lines: [line])
            } else if current != nil {
                current?.lines.append(line)
            } else {
                preamble.append(line)
            }
        }
        if let current { parsed.append(current) }

        var kept: [Section] = []
        for section in parsed {
            if section.name.hasPrefix("mcp_servers.") {
                let suffix = String(section.name.dropFirst("mcp_servers.".count))
                let id = String(suffix.split(separator: ".").first ?? Substring(suffix))
                let replacing = sections.contains { $0.0 == id }
                if managedIDs.contains(id) || replacing { continue }
            }
            kept.append(section)
        }

        var output = preamble
        while output.last?.trimmingCharacters(in: .whitespaces).isEmpty == true { output.removeLast() }
        for section in kept {
            if !output.isEmpty, output.last?.trimmingCharacters(in: .whitespaces).isEmpty == false {
                output.append("")
            }
            var sectionLines = section.lines
            while sectionLines.last?.trimmingCharacters(in: .whitespaces).isEmpty == true { sectionLines.removeLast() }
            output.append(contentsOf: sectionLines)
        }
        for (_, sectionLines) in sections {
            if !output.isEmpty, output.last?.trimmingCharacters(in: .whitespaces).isEmpty == false {
                output.append("")
            }
            output.append(contentsOf: sectionLines)
        }
        return output.joined(separator: "\n") + "\n"
    }
}
