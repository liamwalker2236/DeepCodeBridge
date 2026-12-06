import Foundation
import XCTest
@testable import DeepCodeBridge

final class EngineDetectionTests: XCTestCase {
    private var root: URL!
    private var backupLabels: [String] = []

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("dcb-engine-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let root { try? FileManager.default.removeItem(at: root) }
        for label in backupLabels {
            try? FileManager.default.removeItem(at: ConfigBackup.rootDirectory.appendingPathComponent(label))
        }
    }

    private func unityProject(_ name: String = "Space Game", version: String = "6000.0.30f1") throws -> URL {
        let project = root.appendingPathComponent(name, isDirectory: true)
        let settings = project.appendingPathComponent("ProjectSettings", isDirectory: true)
        try FileManager.default.createDirectory(at: settings, withIntermediateDirectories: true)
        try "m_EditorVersion: \(version)\nm_EditorVersionWithRevision: \(version) (abc123)\n"
            .write(to: settings.appendingPathComponent("ProjectVersion.txt"), atomically: true, encoding: .utf8)
        return project
    }

    private func unrealProject(_ name: String = "CoolGame", association: String = "5.5") throws -> URL {
        let project = root.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        let file = project.appendingPathComponent("\(name).uproject")
        let data = try JSONSerialization.data(withJSONObject: [
            "FileVersion": 3,
            "EngineAssociation": association,
            "Plugins": [["Name": "OtherPlugin", "Enabled": true]]
        ], options: [.prettyPrinted])
        try data.write(to: file)
        return project
    }

    private func godotProject(_ name: String = "Pixel Quest") throws -> URL {
        let project = root.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        let contents = """
        ; Engine configuration file.
        config_version=5

        [application]

        config/name="Pixel Quest"
        config/features=PackedStringArray("4.4", "Forward Plus")
        """
        try contents.write(to: project.appendingPathComponent("project.godot"), atomically: true, encoding: .utf8)
        return project
    }

    func testProcessListParsingAndEngineDetection() throws {
        let parsed = EngineDetector.parseProcessList("""
         101 /Applications/Unity/Hub/Editor/6000.0.30f1/Unity.app/Contents/MacOS/Unity -projectPath /tmp/Game
         202 /Applications/UnrealEditor.app/Contents/MacOS/UnrealEditor /Users/me/Cool/Cool.uproject
         303 /Applications/Godot.app/Contents/MacOS/Godot --path /Users/me/Pixel
         404 /usr/bin/true
        """)
        XCTAssertEqual(parsed.count, 4)
        XCTAssertEqual(parsed[0].engine, .unity)
        XCTAssertEqual(parsed[1].engine, .unreal)
        XCTAssertEqual(parsed[2].engine, .godot)
        XCTAssertNil(parsed[3].engine)
    }

    func testFlagValuesHandleQuotedAndSpacedPaths() {
        let quoted = #"/Applications/Unity.app/Contents/MacOS/Unity -projectPath "/Users/me/My Game" -logFile -"#
        XCTAssertEqual(EngineDetector.flagValue("-projectPath", in: quoted), "/Users/me/My Game")
        let unquoted = #"/Applications/Unity.app/Contents/MacOS/Unity -projectPath /Users/me/My Game -logFile -"#
        XCTAssertEqual(EngineDetector.flagValue("-projectPath", in: unquoted), "/Users/me/My Game")
        XCTAssertNil(EngineDetector.flagValue("-missing", in: unquoted))
        XCTAssertEqual(EngineDetector.flagValue("--path", in: "godot --path=/tmp/Project"), "/tmp/Project")
    }

    func testUnityProjectAndVersionParsing() throws {
        let project = try unityProject(version: "6000.0.30f1")
        let command = "Unity -projectPath \(project.path) -logFile -"
        let argument = EngineDetector.flagValue("-projectPath", in: command)
        XCTAssertEqual(EngineDetector.unityProjectRoot(argumentPath: argument)?.path, project.path)
        let version = try String(contentsOf: project.appendingPathComponent("ProjectSettings/ProjectVersion.txt"), encoding: .utf8)
        XCTAssertEqual(EngineDetector.unityVersion(contents: version), "6000.0.30f1")
        XCTAssertTrue(EngineMCPConfigurator.isUnityVersionSupported("6000.0.30f1"))
        XCTAssertTrue(EngineMCPConfigurator.isUnityVersionSupported("2021.3.44f1"))
        XCTAssertFalse(EngineMCPConfigurator.isUnityVersionSupported("2021.2.1f1"))
    }

    func testUnrealProjectAndEngineAssociation() throws {
        let project = try unrealProject(association: "5.5")
        let uproject = project.appendingPathComponent("CoolGame.uproject")
        let command = "/Applications/UnrealEditor.app/Contents/MacOS/UnrealEditor \(uproject.path)"
        let resolved = EngineDetector.unrealProject(fromArguments: command)
        XCTAssertEqual(resolved?.path, project.path)
        let object = try JSONValue.parse(String(contentsOf: uproject, encoding: .utf8))
        XCTAssertEqual(object["EngineAssociation"]?.stringValue, "5.5")
        XCTAssertTrue(EngineMCPConfigurator.isUnrealVersionSupported("5.4"))
        XCTAssertFalse(EngineMCPConfigurator.isUnrealVersionSupported("5.3"))
    }

    func testGodotProjectVersionAndName() throws {
        let project = try godotProject()
        let command = "Godot --path \(project.path) --editor"
        XCTAssertEqual(EngineDetector.godotProjectFromArguments(command)?.path, project.path)
        let contents = try String(contentsOf: project.appendingPathComponent("project.godot"), encoding: .utf8)
        XCTAssertEqual(EngineDetector.godotVersion(contents: contents), "4.4")
        XCTAssertEqual(EngineDetector.godotProjectName(contents: contents, fallback: "fallback"), "Pixel Quest")
    }

    func testInstructionGenerationOnlyWritesWhenNoInstructionExists() throws {
        let project = try unityProject()
        let session = EngineSession(
            engine: .unity,
            projectPath: project.path,
            projectName: project.lastPathComponent,
            rawVersion: "6000.0.30f1",
            editorBinary: nil,
            processID: 1
        )
        let agents = project.appendingPathComponent("AGENTS.md")
        let claude = project.appendingPathComponent("CLAUDE.md")
        let generated = try EngineProjectFiles.ensureInstructionFile(projectRoot: project, session: session)
        XCTAssertEqual(generated?.path, claude.path)
        for instruction in [agents, claude] {
            let content = try String(contentsOf: instruction, encoding: .utf8)
            XCTAssertTrue(content.contains("6000.0.30f1"))
            XCTAssertTrue(content.contains("MCP"))
            XCTAssertTrue(content.contains("console"))
        }
        XCTAssertNil(try EngineProjectFiles.ensureInstructionFile(projectRoot: project, session: session))

        let claudeProject = try unityProject("Claude Project")
        try "Existing guidance".write(to: claudeProject.appendingPathComponent("CLAUDE.md"), atomically: true, encoding: .utf8)
        let claudeSession = EngineSession(
            engine: .unity,
            projectPath: claudeProject.path,
            projectName: "Claude Project",
            rawVersion: "2022.3.10f1",
            editorBinary: nil,
            processID: 2
        )
        let generatedAgents = try EngineProjectFiles.ensureInstructionFile(projectRoot: claudeProject, session: claudeSession)
        XCTAssertEqual(generatedAgents?.lastPathComponent, "AGENTS.md")
        XCTAssertEqual(
            try String(contentsOf: claudeProject.appendingPathComponent("CLAUDE.md"), encoding: .utf8),
            "Existing guidance"
        )
        XCTAssertTrue(FileManager.default.fileExists(atPath: claudeProject.appendingPathComponent("AGENTS.md").path))
    }

    func testUnityManifestPatchPreservesDependenciesAndBacksUp() throws {
        let project = try unityProject()
        try FileManager.default.createDirectory(at: project.appendingPathComponent("Packages"), withIntermediateDirectories: true)
        let manifest = project.appendingPathComponent("Packages/manifest.json")
        try #"{"dependencies":{"com.unity.physics":"1.0.0"}}"#.write(to: manifest, atomically: true, encoding: .utf8)
        backupLabels.append("engine-unity-\(project.lastPathComponent)")

        XCTAssertTrue(try EngineProjectFiles.ensureUnityPackage(projectRoot: project))
        XCTAssertFalse(try EngineProjectFiles.ensureUnityPackage(projectRoot: project))
        let object = try ConfigFile.readJSONObject(manifest)
        XCTAssertEqual(object["dependencies"]?["com.unity.physics"]?.stringValue, "1.0.0")
        XCTAssertEqual(
            object["dependencies"]?["com.coplaydev.unity-mcp"]?.stringValue,
            EngineProjectFiles.unityPackageURL
        )
        let backups = try FileManager.default.contentsOfDirectory(
            at: ConfigBackup.rootDirectory.appendingPathComponent("engine-unity-\(project.lastPathComponent)"),
            includingPropertiesForKeys: nil
        )
        XCTAssertFalse(backups.isEmpty)
    }

    func testUnrealPluginPatchPreservesPlugins() throws {
        let project = try unrealProject()
        let uproject = project.appendingPathComponent("CoolGame.uproject")
        backupLabels.append("engine-unreal-\(project.lastPathComponent)")

        XCTAssertTrue(try EngineProjectFiles.ensureUnrealPlugin(projectRoot: project))
        XCTAssertFalse(try EngineProjectFiles.ensureUnrealPlugin(projectRoot: project))
        let object = try ConfigFile.readJSONObject(uproject)
        let plugins = object["Plugins"]?.arrayValue ?? []
        XCTAssertTrue(plugins.contains { $0["Name"]?.stringValue == "OtherPlugin" })
        XCTAssertTrue(plugins.contains {
            $0["Name"]?.stringValue == "ModelContextProtocol" && $0["Enabled"]?.boolValue == true
        })
    }

    func testProjectMCPPatchPreservesUnrelatedServers() throws {
        let project = try godotProject()
        let serverID = "godot"
        backupLabels.append("engine-\(serverID)-\(project.lastPathComponent)")
        let file = project.appendingPathComponent(".mcp.json")
        try #"{"mcpServers":{"github":{"command":"npx","args":["server-github"]}},"theme":"dark"}"#
            .write(to: file, atomically: true, encoding: .utf8)

        let url = try EngineProjectFiles.writeProjectMCP(
            projectRoot: project,
            serverID: serverID,
            command: "npx",
            args: ["-y", "@coding-solo/godot-mcp"],
            environment: ["GODOT_PATH": "/Applications/Godot.app/Contents/MacOS/Godot"]
        )
        XCTAssertEqual(url.path, file.path)
        let object = try ConfigFile.readJSONObject(file)
        XCTAssertEqual(object["theme"]?.stringValue, "dark")
        XCTAssertNotNil(object["mcpServers"]?["github"])
        XCTAssertEqual(object["mcpServers"]?["godot"]?["env"]?["GODOT_PATH"]?.stringValue,
                       "/Applications/Godot.app/Contents/MacOS/Godot")
        XCTAssertTrue(EngineProjectFiles.containsProjectMCP(projectRoot: project, serverID: serverID))
        XCTAssertFalse(EngineProjectFiles.containsProjectMCP(projectRoot: project, serverID: "ue-mcp"))
    }

    func testEngineServerDefinitions() throws {
        let unity = try unityProject()
        let unitySession = EngineSession(engine: .unity, projectPath: unity.path, projectName: "Unity", rawVersion: "6000", editorBinary: nil, processID: 1)
        let unityServer = EngineMCPConfigurator.server(for: unitySession, godotBinary: nil, officialUnityCLI: false)
        XCTAssertEqual(unityServer.command, "uvx")
        XCTAssertEqual(unityServer.args, ["--from", "mcpforunityserver", "mcp-for-unity"])
        let official = EngineMCPConfigurator.server(for: unitySession, godotBinary: nil, officialUnityCLI: true)
        XCTAssertEqual(official.command, "unity")
        XCTAssertEqual(official.args, ["mcp"])

        let godot = try godotProject()
        let godotSession = EngineSession(engine: .godot, projectPath: godot.path, projectName: "Godot", rawVersion: "4.4", editorBinary: "/Applications/Godot.app/Contents/MacOS/Godot", processID: 2)
        let godotServer = EngineMCPConfigurator.server(for: godotSession, godotBinary: godotSession.editorBinary, officialUnityCLI: false)
        XCTAssertEqual(godotServer.command, "npx")
        XCTAssertEqual(godotServer.args, ["-y", "@coding-solo/godot-mcp"])
    }

    func testTerminalScriptQuotesPathsAndSetsEnvironment() throws {
        let project = try unityProject("My Game's \"Project\"")
        let session = EngineSession(
            engine: .unity,
            projectPath: project.path,
            projectName: "My Game",
            rawVersion: "6000.0.30f1",
            editorBinary: nil,
            processID: 1
        )
        let request = EngineLaunchRequest(session: session, cli: .claude, terminal: .builtIn, model: "deepseek-v4.1-flash", port: 8787)
        let script = TerminalLauncher.scriptContent(for: request)
        XCTAssertTrue(script.contains("cd -- \(ShellQuote.single(projectPath: project.path)) || exit 1"))
        XCTAssertTrue(script.contains("export ANTHROPIC_BASE_URL='http://127.0.0.1:8787'"))
        XCTAssertTrue(script.contains("export ANTHROPIC_API_KEY='deepcode-bridge'"))
        XCTAssertTrue(script.contains("export OPENAI_BASE_URL='http://127.0.0.1:8787/v1'"))
        XCTAssertTrue(script.hasSuffix("exec claude\n"))
        XCTAssertFalse(script.contains("sk-"))
    }

    func testSanitizerRemovesAnsiAndCarriageReturns() {
        let raw = "\u{001B}[31mred\u{001B}[0m\rprogress\nline\r\n"
        XCTAssertEqual(TerminalOutputSanitizer.sanitize(raw), "progress\nline\n")
    }

    func testTOMLUpsertReplacesExistingEngineSectionWithoutTouchingOthers() {
        let existing = """
        model = "x"

        [mcp_servers.unity-mcp]
        command = "old"

        [mcp_servers.github]
        command = "npx"
        args = ["server-github"]
        """
        let updated = TOMLMCPPatch.apply(
            existing: existing,
            managedIDs: [],
            sections: [("unity-mcp", ["[mcp_servers.unity-mcp]", "command = \"uvx\""])]
        )
        XCTAssertEqual(updated.components(separatedBy: "[mcp_servers.unity-mcp]").count - 1, 1)
        XCTAssertFalse(updated.contains("command = \"old\""))
        XCTAssertTrue(updated.contains("command = \"uvx\""))
        XCTAssertTrue(updated.contains("[mcp_servers.github]"))
        XCTAssertTrue(updated.contains("server-github"))
    }

    func testProcessListRejectsMalformedRows() {
        XCTAssertTrue(EngineDetector.parseProcessList("nonsense\n-1 bad\n").isEmpty)
    }
}
