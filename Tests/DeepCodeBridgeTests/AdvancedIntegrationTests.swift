import Foundation
import XCTest
@testable import DeepCodeBridge

final class CatalogAndRoutingTests: XCTestCase {
    func testSmartToolCatalogKeepsEveryCallableDetail() throws {
        let longDescription = String(repeating: "Use this tool to inspect a repository and explain every architectural decision in detail. ", count: 24)
        let tools: [JSONValue] = [
            .object([
                "type": .string("function"),
                "function": .object([
                    "name": .string("repository_map"),
                    "description": .string(longDescription),
                    "parameters": .object([
                        "type": .string("object"),
                        "required": .array([.string("path")]),
                        "properties": .object([
                            "path": .object([
                                "type": .string("string"),
                                "description": .string(longDescription)
                            ]),
                            "mode": .object([
                                "type": .string("string"),
                                "enum": .array([.string("fast"), .string("deep")]),
                                "default": .string("deep"),
                                "description": .string(longDescription)
                            ]),
                            "depth": .object([
                                "type": .string("integer"),
                                "default": .int(3)
                            ])
                        ])
                    ])
                ])
            ]),
            .object([
                "type": .string("function"),
                "function": .object([
                    "name": .string("game_engine_status"),
                    "description": .string(longDescription),
                    "parameters": .object([
                        "type": .string("object"),
                        "properties": .object([
                            "engine": .object([
                                "type": .string("string"),
                                "enum": .array([.string("unity"), .string("unreal"), .string("godot")])
                            ])
                        ])
                    ])
                ])
            ])
        ]
        let payload = JSONValue.object([
            "model": .string("deepseek-v4.1-flash"),
            "messages": .array([.object(["role": .string("user"), "content": .string("Map this repo")])]),
            "tools": .array(tools)
        ])
        let originalTokens = TokenEstimator.estimate(JSONValue.array(tools).encodedString())
        let result = SmartToolCatalog.compact(payload: payload, budgetTokens: 100, enabled: true)
        let compacted = try XCTUnwrap(result.payload["tools"]?.arrayValue)
        XCTAssertEqual(compacted.count, 2)
        XCTAssertEqual(compacted[0]["function"]?["name"]?.stringValue, "repository_map")
        XCTAssertEqual(compacted[1]["function"]?["name"]?.stringValue, "game_engine_status")
        let schema = try XCTUnwrap(compacted[0]["function"]?["parameters"])
        XCTAssertEqual(schema["required"]?.arrayValue?.first?.stringValue, "path")
        XCTAssertEqual(schema["properties"]?["mode"]?["enum"]?.arrayValue?.count, 2)
        XCTAssertEqual(schema["properties"]?["mode"]?["default"]?.stringValue, "deep")
        XCTAssertEqual(schema["properties"]?["depth"]?["default"]?.intValue, 3)
        XCTAssertTrue(result.stats.compacted)
        XCTAssertLessThan(result.stats.estimatedTokens, originalTokens)
        XCTAssertTrue(result.notes.first?.contains("every tool remains callable") == true)
    }

    @MainActor
    func testRoutingPresetReflectsActualMapping() {
        let suite = "DeepCodeBridgeTests.routing.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)

        XCTAssertEqual(settings.currentRoutingPreset, .custom)
        settings.applyRoutingPreset(.unmetered)
        XCTAssertEqual(settings.currentRoutingPreset, .unmetered)
        XCTAssertTrue(settings.globalOverrideEnabled)
        XCTAssertTrue(settings.cliOverrides.isEmpty)

        settings.globalOverrideEnabled = false
        XCTAssertEqual(settings.currentRoutingPreset, .custom)

        settings.applyRoutingPreset(.hybrid)
        XCTAssertEqual(settings.currentRoutingPreset, .hybrid)
        XCTAssertEqual(settings.cliOverrides["openCode"], RoutingPreset.fastModel)

        settings.cliOverrides["codex"] = "claude-sonnet-5-5"
        XCTAssertEqual(settings.currentRoutingPreset, .custom)
    }

    func testRoutingFailoverDefaultsPreserveReasoningTier() {
        let configuration = ProxyConfiguration(
            port: 8787,
            upstreamBaseURL: URL(string: "https://api.deepai.org/deepai_code")!,
            apiKey: "test",
            machineID: "machine",
            machineSource: "unit"
        )
        XCTAssertEqual(configuration.smartCompactionThresholdBytes, 175 * 1024)
        XCTAssertTrue(configuration.smartCompactionEnabled)
        XCTAssertTrue(configuration.failoverEnabled)
        XCTAssertEqual(configuration.failoverModels, [
            "deepseek/deepseek-v4.1-flash-1017",
            "zai/glm-5.3-flash",
            "openai/gpt-6-luna"
        ])
        XCTAssertEqual(configuration.retryPolicy.maximumAttempts, 5)
        XCTAssertEqual(RoutingPreset.hybrid.mapping?.overrides[.openCode], RoutingPreset.fastModel)
        XCTAssertEqual(RoutingPreset.unmetered.mapping?.global, RoutingPreset.planningModel)
    }
}

final class RegistryMappingTests: XCTestCase {
    private func entry(
        registryName: String = "io.modelcontextprotocol/github",
        repositoryURL: String? = "https://github.com/modelcontextprotocol/servers"
    ) -> MCPRegistryEntry {
        let environment = [
            MCPRegistryEnvField(key: "GITHUB_TOKEN", summary: "Repository access token", required: true, secret: true)
        ]
        let package = MCPRegistryPackage(
            registryType: "npm",
            identifier: "@modelcontextprotocol/server-github",
            version: "2026.7.1",
            runtimeHint: "npx",
            runtimeArguments: ["--read-only"],
            environment: environment
        )
        return MCPRegistryEntry(
            registryName: registryName,
            title: "GitHub MCP",
            summary: "Repository, issue, and pull-request tools.",
            version: "2026.7.1",
            repositoryURL: repositoryURL,
            websiteURL: nil,
            publishedAt: Date(),
            updatedAt: Date(),
            packages: [package],
            remotes: [],
            categories: ["Developer"],
            capabilities: ["Tools", "Read"],
            github: nil,
            trust: .community,
            trustScore: 0
        )
    }

    func testNpmEntryProducesExactCommandAndDefinition() throws {
        let entry = entry()
        XCTAssertEqual(entry.commandPreview, "npx -y @modelcontextprotocol/server-github --read-only")
        XCTAssertTrue(entry.canInstall)
        let definition = try XCTUnwrap(entry.definition)
        XCTAssertEqual(definition.transport, .stdio)
        XCTAssertEqual(definition.command, "npx")
        XCTAssertEqual(definition.args, ["-y", "@modelcontextprotocol/server-github", "--read-only"])
        XCTAssertEqual(definition.envFields.first?.key, "GITHUB_TOKEN")
        XCTAssertTrue(definition.envFields.first?.isSecret == true)
        XCTAssertTrue(definition.envFields.first?.required == true)
    }

    func testOfficialPublisherAndGitHubTrustScoring() async {
        let suite = "DeepCodeBridgeTests.registry.\(UUID().uuidString)"
        let client = MCPRegistryClient(defaults: UserDefaults(suiteName: suite)!)
        let official = await client.trust(entry: entry(), github: nil)
        XCTAssertEqual(official.0, .official)

        let community = entry(
            registryName: "com.example/community",
            repositoryURL: "https://github.com/example/community-mcp"
        )
        let github = MCPGitHubTrust(
            stars: 620,
            pushedAt: Date(),
            license: "MIT",
            ownerType: "Organization",
            archived: false
        )
        let trusted = await client.trust(entry: community, github: github)
        XCTAssertEqual(trusted.0, .highTrust)
        XCTAssertGreaterThan(trusted.1, official.1)
    }
}

final class GitCheckpointTests: XCTestCase {
    private struct GitFailure: Error {}

    func testCheckpointAndRollbackRestoreWorktree() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("DeepCodeBridgeGit-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        try runGit(["init", "-q"], at: root)
        try runGit(["config", "user.email", "tests@example.com"], at: root)
        try runGit(["config", "user.name", "Tests"], at: root)
        try "initial".write(to: root.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        try runGit(["add", "a.txt"], at: root)
        try runGit(["commit", "-qm", "initial"], at: root)

        try "snapshot-a".write(to: root.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        try "snapshot-b".write(to: root.appendingPathComponent("b.txt"), atomically: true, encoding: .utf8)

        let resolved = root.resolvingSymlinksInPath()
        let checkpoint = try await GitCheckpointService.shared.create(
            repositoryPath: resolved.path,
            reason: "Unit test snapshot",
            automatic: true
        )
        XCTAssertGreaterThanOrEqual(checkpoint.fileCount, 2)
        XCTAssertTrue(checkpoint.automatic)

        try "later-a".write(to: root.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        try "later-c".write(to: root.appendingPathComponent("c.txt"), atomically: true, encoding: .utf8)

        let report = try await GitCheckpointService.shared.rollback(checkpoint)
        XCTAssertNotNil(report.safetyCheckpoint)
        let restoredA = try String(contentsOf: root.appendingPathComponent("a.txt"), encoding: .utf8)
        let restoredB = try String(contentsOf: root.appendingPathComponent("b.txt"), encoding: .utf8)
        XCTAssertEqual(restoredA, "snapshot-a")
        XCTAssertEqual(restoredB, "snapshot-b")
        XCTAssertTrue(report.untrackedFiles.contains("c.txt"))
    }

    private func runGit(_ arguments: [String], at directory: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = arguments
        process.currentDirectoryURL = directory
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            XCTFail("git \(arguments.joined(separator: " ")) failed: \(output)")
            throw GitFailure()
        }
    }
}
