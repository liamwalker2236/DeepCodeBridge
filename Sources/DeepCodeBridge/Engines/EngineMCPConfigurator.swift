import Foundation

/// Writes the project-local half of the engine bridge. Kept separate from the
/// async orchestrator so parsing, idempotence, and backups can be unit tested.
public enum EngineProjectFiles {
    public static let unityPackageURL = "https://github.com/CoplayDev/unity-mcp.git?path=/MCPForUnity#main"

    @discardableResult
    public static func ensureUnrealPlugin(projectRoot: URL) throws -> Bool {
        guard let uproject = EngineDetector.firstUProject(in: projectRoot) else {
            throw EngineError.missingFile(projectRoot.appendingPathComponent("*.uproject").path)
        }
        try ConfigBackup.backup(uproject, label: "engine-unreal-\(projectRoot.lastPathComponent)")
        var root = try ConfigFile.readJSONObject(uproject)
        var plugins = root["Plugins"]?.arrayValue ?? []
        let existingIndex = plugins.firstIndex { plugin in
            plugin["Name"]?.stringValue?.caseInsensitiveCompare("ModelContextProtocol") == .orderedSame
        }
        if let existingIndex {
            var plugin = plugins[existingIndex].objectValue ?? [:]
            if plugin["Enabled"]?.boolValue == true { return false }
            plugin["Enabled"] = .bool(true)
            plugins[existingIndex] = .object(plugin)
        } else {
            plugins.append(.object([
                "Name": .string("ModelContextProtocol"),
                "Enabled": .bool(true)
            ]))
        }
        root["Plugins"] = .array(plugins)
        try ConfigFile.writeJSON(root, to: uproject)
        return true
    }

    @discardableResult
    public static func ensureUnityPackage(projectRoot: URL) throws -> Bool {
        let manifest = projectRoot.appendingPathComponent("Packages/manifest.json")
        guard FileManager.default.fileExists(atPath: manifest.path) else {
            throw EngineError.missingFile(manifest.path)
        }
        try ConfigBackup.backup(manifest, label: "engine-unity-\(projectRoot.lastPathComponent)")
        var root = try ConfigFile.readJSONObject(manifest)
        var dependencies = root["dependencies"]?.objectValue ?? [:]
        if dependencies["com.coplaydev.unity-mcp"]?.stringValue == unityPackageURL {
            return false
        }
        dependencies["com.coplaydev.unity-mcp"] = .string(unityPackageURL)
        root["dependencies"] = .object(dependencies)
        try ConfigFile.writeJSON(root, to: manifest)
        return true
    }

    public static func writeProjectMCP(
        projectRoot: URL,
        serverID: String,
        command: String,
        args: [String],
        environment: [String: String] = [:]
    ) throws -> URL {
        let url = projectRoot.appendingPathComponent(".mcp.json")
        try ConfigBackup.backup(url, label: "engine-\(serverID)-\(projectRoot.lastPathComponent)")
        var root = try ConfigFile.readJSONObject(url)
        var servers = root["mcpServers"]?.objectValue ?? [:]
        var entry: [String: JSONValue] = [
            "command": .string(command),
            "args": .array(args.map { .string($0) })
        ]
        if !environment.isEmpty {
            entry["env"] = .object(environment.mapValues { .string($0) })
        }
        servers[serverID] = .object(entry)
        root["mcpServers"] = .object(servers)
        try ConfigFile.writeJSON(root, to: url)
        return url
    }

    public static func containsProjectMCP(projectRoot: URL, serverID: String) -> Bool {
        let url = projectRoot.appendingPathComponent(".mcp.json")
        guard let root = try? ConfigFile.readJSONObject(url) else { return false }
        return root["mcpServers"]?[serverID] != nil
    }

    @discardableResult
    public static func ensureInstructionFile(projectRoot: URL, session: EngineSession) throws -> URL? {
        let created = try ProjectContextGenerator.ensure(projectRoot: projectRoot, session: session)
        return created.first
    }

    public static func isUnityPackageInstalled(projectRoot: URL) -> Bool {
        let manifest = projectRoot.appendingPathComponent("Packages/manifest.json")
        guard let root = try? ConfigFile.readJSONObject(manifest) else { return false }
        return !(root["dependencies"]?["com.coplaydev.unity-mcp"]?.stringValue ?? "").isEmpty
    }

    public static func isUnrealPluginInstalled(projectRoot: URL) -> Bool {
        let fileManager = FileManager.default
        let bridgeDirectories = ["UEMCP", "UE_MCP_Bridge"]
        let directoryPresent = bridgeDirectories.contains {
            fileManager.fileExists(atPath: projectRoot.appendingPathComponent("Plugins/\($0)").path)
        }
        guard let uproject = EngineDetector.firstUProject(in: projectRoot),
              let root = try? ConfigFile.readJSONObject(uproject),
              let plugins = root["Plugins"]?.arrayValue else { return false }
        let enabled = plugins.contains { plugin in
            plugin["Name"]?.stringValue?.caseInsensitiveCompare("ModelContextProtocol") == .orderedSame
                && plugin["Enabled"]?.boolValue == true
        }
        return directoryPresent && enabled
    }
}

/// Runs the editor-side setup and patches every client. The MCP server is added
/// with upsert semantics so catalog servers and user-added servers survive.
public enum EngineMCPConfigurator {
    public static func server(
        for session: EngineSession,
        godotBinary: String?,
        officialUnityCLI: Bool
    ) -> MCPServerDefinition {
        switch session.engine {
        case .unity:
            if officialUnityCLI {
                return MCPServerDefinition(
                    id: session.engine.mcpID,
                    name: "Unity MCP",
                    summary: "Unity CLI MCP server.",
                    symbol: "square.stack.3d.up.fill",
                    category: "Engine",
                    command: "unity",
                    args: ["mcp"]
                )
            }
            return MCPServerDefinition(
                id: session.engine.mcpID,
                name: "MCP for Unity",
                summary: "Scene, asset, console, and editor tools for this Unity project.",
                symbol: "square.stack.3d.up.fill",
                category: "Engine",
                command: "uvx",
                args: ["--from", "mcpforunityserver", "mcp-for-unity"]
            )
        case .unreal:
            return MCPServerDefinition(
                id: session.engine.mcpID,
                name: "Unreal MCP",
                summary: "Actor, blueprint, asset, and editor tools for this Unreal project.",
                symbol: "cube.transparent.fill",
                category: "Engine",
                command: "npx",
                args: ["-y", "ue-mcp"]
            )
        case .godot:
            let binary = godotBinary ?? "/Applications/Godot.app/Contents/MacOS/Godot"
            return MCPServerDefinition(
                id: session.engine.mcpID,
                name: "Godot MCP",
                summary: "Scene tree, scripts, project settings, and debugger tools.",
                symbol: "gamecontroller.fill",
                category: "Engine",
                command: "npx",
                args: ["-y", "@coding-solo/godot-mcp"],
                envFields: [
                    MCPEnvField(key: "GODOT_PATH", label: "Godot binary", placeholder: binary, isSecret: false)
                ]
            )
        }
    }

    public static func environment(for session: EngineSession, godotBinary: String?) -> [String: String] {
        guard session.engine == .godot else { return [:] }
        return ["GODOT_PATH": godotBinary ?? "/Applications/Godot.app/Contents/MacOS/Godot"]
    }

    public static func configure(
        session: EngineSession,
        options: EngineSetupOptions,
        onProgress: @escaping @Sendable (String) -> Void = { _ in }
    ) async -> EngineSetupResult {
        let log = SetupLog(onProgress: onProgress)
        log.append("Engine detected: \(session.engine.displayName) \(session.rawVersion) · \(session.projectPath)")
        var warnings: [String] = []
        var changed: [String] = []
        var pluginReady = false
        var officialUnity = false
        var godotBinary = session.editorBinary

        if session.engine == .unity, !isUnityVersionSupported(session.rawVersion) {
            warnings.append("Unity \(session.rawVersion) is outside the tested 2021.3 LTS–6.x range.")
        }
        if session.engine == .unreal, !isUnrealVersionSupported(session.rawVersion) {
            warnings.append("Unreal \(session.rawVersion) is outside the ue-mcp support range (5.4–5.9+).")
        }

        switch session.engine {
        case .unreal:
            let uproject = EngineDetector.firstUProject(in: session.projectURL)
            let pluginDirectory = ["UEMCP", "UE_MCP_Bridge"].contains {
                FileManager.default.fileExists(atPath: session.projectURL.appendingPathComponent("Plugins/\($0)").path)
            }
            if !pluginDirectory, options.installMissingEditorBridges {
                if let uproject {
                    do {
                        try ConfigBackup.backup(uproject, label: "engine-unreal-\(session.projectURL.lastPathComponent)-preinit")
                    } catch {
                        warnings.append("Could not back up the .uproject before ue-mcp init: \(error.localizedDescription)")
                    }
                }
                log.append("Installing the Unreal editor plugin with ue-mcp…")
                let project = uproject?.path ?? session.projectPath
                let command = "cd \(ShellQuote.single(projectPath: session.projectPath)) && npx -y ue-mcp init --yes --json --project=\(ShellQuote.single(projectPath: project)) --clients=claude-code --no-feedback --no-hook --no-skills --no-agent-guides"
                let result = await ProcessRunner().run(
                    .shell(command),
                    timeout: 420,
                    onOutput: { chunk in
                        log.append(chunk.trimmingCharacters(in: .whitespacesAndNewlines))
                    }
                )
                if !result.succeeded {
                    warnings.append("ue-mcp init did not complete: \(result.summary)")
                    log.append("Plugin installer warning: \(result.summary)")
                }
            }
            do {
                if try EngineProjectFiles.ensureUnrealPlugin(projectRoot: session.projectURL) {
                    log.append("Enabled ModelContextProtocol in the .uproject.")
                }
            } catch {
                warnings.append(error.localizedDescription)
            }
            pluginReady = EngineProjectFiles.isUnrealPluginInstalled(projectRoot: session.projectURL)
        case .unity:
            officialUnity = options.useUnityOfficialCLI && unityMajorVersion(session.rawVersion) >= 6000
            if options.useUnityOfficialCLI && !officialUnity {
                warnings.append("Unity \(session.rawVersion) predates Unity 6; using the MCP for Unity package.")
            }
            if officialUnity {
                if let unity = await findExecutable("unity") {
                    log.append("Installing the Unity Pipeline package through the Unity CLI…")
                    let install = await ProcessRunner().run(
                        .shell("cd \(ShellQuote.single(projectPath: session.projectPath)) && \(ShellQuote.single(projectPath: unity)) pipeline install"),
                        timeout: 300,
                        onOutput: { chunk in log.append(chunk.trimmingCharacters(in: .whitespacesAndNewlines)) }
                    )
                    if !install.succeeded {
                        warnings.append("unity pipeline install failed: \(install.summary). Using MCP for Unity.")
                        officialUnity = false
                    }
                } else {
                    warnings.append("The unity CLI was not found; falling back to MCP for Unity.")
                    officialUnity = false
                }
            }
            if officialUnity {
                pluginReady = true
                log.append("Using official Unity CLI MCP mode.")
            } else {
                do {
                    if try EngineProjectFiles.ensureUnityPackage(projectRoot: session.projectURL) {
                        log.append("Added MCP for Unity to Packages/manifest.json.")
                        changed.append(session.projectURL.appendingPathComponent("Packages/manifest.json").path)
                    }
                } catch {
                    warnings.append(error.localizedDescription)
                }
                pluginReady = EngineProjectFiles.isUnityPackageInstalled(projectRoot: session.projectURL)
                if pluginReady {
                    log.append("MCP for Unity package is present. Unity will compile it on the next focus.")
                }
            }
        case .godot:
            pluginReady = true
            if let binary = godotBinary {
                log.append("Godot binary: \(binary)")
            } else {
                warnings.append("Godot's executable path was not detected; using /Applications/Godot.app/Contents/MacOS/Godot.")
                godotBinary = "/Applications/Godot.app/Contents/MacOS/Godot"
            }
        }

        let server = server(for: session, godotBinary: godotBinary, officialUnityCLI: officialUnity)
        let environment = environment(for: session, godotBinary: godotBinary)
        var mcpConfigured = false
        do {
            let projectFile = try EngineProjectFiles.writeProjectMCP(
                projectRoot: session.projectURL,
                serverID: server.id,
                command: server.command,
                args: server.args,
                environment: environment
            )
            changed.append(projectFile.path)
            log.append("Wrote \(server.id) to \(projectFile.path).")
            mcpConfigured = EngineProjectFiles.containsProjectMCP(projectRoot: session.projectURL, serverID: server.id)
        } catch {
            warnings.append("Project .mcp.json: \(error.localizedDescription)")
        }

        let resolved = MCPResolvedServer(definition: server, environment: environment)
        let clientResults = MCPConfigWriter.upsert(servers: [resolved])
        for result in clientResults {
            if result.success {
                log.append("Updated \(result.client.label) MCP config.")
                changed.append(result.path.components(separatedBy: " · backup ").first ?? result.path)
            } else {
                warnings.append("\(result.client.label): \(result.message)")
            }
        }
        mcpConfigured = mcpConfigured && clientResults.allSatisfy(\.success)

        var instructionPath: String?
        do {
            if let instruction = try EngineProjectFiles.ensureInstructionFile(
                projectRoot: session.projectURL,
                session: session
            ) {
                instructionPath = instruction.path
                changed.append(instruction.path)
                log.append("Generated CLAUDE.md and AGENTS.md with engine-specific verification guidance.")
            }
        } catch {
            warnings.append("Instruction file: \(error.localizedDescription)")
        }

        if !pluginReady {
            warnings.append("The editor-side plugin is not ready yet. Restart the editor after the package or plugin installs.")
        }
        log.append(mcpConfigured ? "Engine bridge configured." : "Engine bridge configuration is incomplete.")
        return EngineSetupResult(
            pluginReady: pluginReady,
            mcpConfigured: mcpConfigured,
            instructionPath: instructionPath,
            changedFiles: Array(Set(changed)).sorted(),
            warnings: Array(Set(warnings)),
            log: log.value
        )
    }

    public static func unityMajorVersion(_ version: String) -> Int {
        guard let first = version.split(separator: ".").first else { return 0 }
        return Int(first) ?? 0
    }

    public static func isUnrealVersionSupported(_ version: String) -> Bool {
        let parts = version.split(separator: ".")
        guard let first = parts.first, let major = Int(first) else { return true }
        guard major == 5 else { return major > 5 }
        guard parts.count > 1, let minor = Int(parts[1]) else { return false }
        return minor >= 4
    }

    public static func isUnityVersionSupported(_ version: String) -> Bool {
        let parts = version.split(separator: ".")
        guard let first = parts.first, let major = Int(first) else { return true }
        if major == 2021 {
            guard parts.count > 1, let minor = Int(parts[1]) else { return false }
            return minor >= 3
        }
        return major >= 2022
    }

    private static func findExecutable(_ name: String) async -> String? {
        let result = await ProcessRunner().runShell("command -v \(ShellQuote.single(projectPath: name))", timeout: 10)
        guard result.succeeded else { return nil }
        let path = result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        return path.isEmpty ? nil : path
    }
}

/// Safe POSIX single-quote escaping for paths passed to a login shell.
public enum ShellQuote {
    public static func single(projectPath: String) -> String {
        "'" + projectPath.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

private final class SetupLog: @unchecked Sendable {
    private let lock = NSLock()
    private let onProgress: @Sendable (String) -> Void
    private var storage = ""

    init(onProgress: @escaping @Sendable (String) -> Void) {
        self.onProgress = onProgress
    }

    var value: String {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }

    func append(_ line: String) {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        lock.lock()
        storage += (storage.isEmpty ? "" : "\n") + trimmed
        if storage.utf8.count > 80_000 {
            storage = String(storage.suffix(60_000))
        }
        lock.unlock()
        onProgress(trimmed)
    }
}
