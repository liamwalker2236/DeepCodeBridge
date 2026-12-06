import Foundation
import XCTest
@testable import DeepCodeBridge

final class JSONAndSSETests: XCTestCase {
    func testJSONRoundTripPreservesIntegerAndUnicode() throws {
        let value = try JSONValue.parse(#"{"count":3,"ratio":0.25,"text":"café","ok":true,"none":null}"#)
        XCTAssertEqual(value["count"]?.intValue, 3)
        XCTAssertEqual(value["ratio"]?.doubleValue, 0.25)
        XCTAssertEqual(value["text"]?.stringValue, "café")
        XCTAssertEqual(value["ok"]?.boolValue, true)
        XCTAssertEqual(value["none"], .null)
        let roundTrip = try JSONValue.parse(value.encodedString())
        XCTAssertEqual(roundTrip, value)
    }

    func testJSONCStripsCommentsButNotURLs() throws {
        let source = #"""
        {
          // leading comment
          "url": "https://example.com/*keep*/",
          /* block comment */
          "nested": { "value": 2 } // trailing
        }
        """#
        let value = try JSONValue.parse(JSONC.stripComments(source))
        XCTAssertEqual(value["url"]?.stringValue, "https://example.com/*keep*/")
        XCTAssertEqual(value["nested"]?["value"]?.intValue, 2)
    }

    func testSSEDecoderHandlesBlankDelimitersAndMultiLineData() {
        var decoder = SSELineDecoder()
        XCTAssertNil(decoder.consume(line: "event: message_start"))
        XCTAssertNil(decoder.consume(line: "id: 7"))
        XCTAssertNil(decoder.consume(line: "data: first"))
        XCTAssertNil(decoder.consume(line: "data: second"))
        let event = decoder.consume(line: "")
        XCTAssertEqual(event, SSEEvent(event: "message_start", data: "first\nsecond", id: "7"))
        XCTAssertNil(decoder.consume(line: ": heartbeat"))
        XCTAssertNil(decoder.consume(line: ""))
    }

    func testSSEWriterEncodesEventAndDone() {
        let encoded = String(decoding: SSEWriter.encode(data: "a\nb", event: "delta"), as: UTF8.self)
        XCTAssertEqual(encoded, "event: delta\ndata: a\ndata: b\n\n")
        XCTAssertEqual(String(decoding: SSEWriter.done(), as: UTF8.self), "data: [DONE]\n\n")
    }
}

final class TranslationCoreTests: XCTestCase {
    private func configuration(
        globalOverride: Bool = false,
        globalModel: String = ModelCatalog.defaultModel.id,
        cliOverrides: [String: String] = [:]
    ) -> ProxyConfiguration {
        ProxyConfiguration(
            port: 8787,
            upstreamBaseURL: URL(string: "https://api.deepai.org/deepai_code")!,
            apiKey: "test-key",
            machineID: "machine",
            machineSource: "unit test",
            globalOverrideEnabled: globalOverride,
            globalOverrideModel: globalModel,
            cliOverrides: cliOverrides
        )
    }

    func testRouterResolvesAliasAndKeepsUpstreamID() {
        let route = ModelRouter.route(
            requestedModel: "deepseek/deepseek-v4.1-flash-1017",
            source: .claudeCode,
            configuration: configuration()
        )
        XCTAssertEqual(route.selectedModel, "deepseek-v4.1-flash")
        XCTAssertEqual(route.upstreamModel, "deepseek-v4.1-flash")
        XCTAssertEqual(route.reason, .alias)
        XCTAssertTrue(route.isUnmetered)
    }

    func testRouterPrecedencePerCLIThenGlobal() {
        let perCLI = ModelRouter.route(
            requestedModel: "gpt-6-luna",
            source: .codex,
            configuration: configuration(globalOverride: true, globalModel: "kimi-k3", cliOverrides: ["codex": "claude-sonnet-5-5"])
        )
        XCTAssertEqual(perCLI.selectedModel, "claude-sonnet-5-5")
        XCTAssertEqual(perCLI.reason, .perCLIOverride)

        let global = ModelRouter.route(
            requestedModel: "gpt-6-luna",
            source: .openCode,
            configuration: configuration(globalOverride: true, globalModel: "kimi-k3")
        )
        XCTAssertEqual(global.selectedModel, "kimi-k3")
        XCTAssertEqual(global.reason, .globalOverride)
    }

    func testRouterFallsBackForUnknownModel() {
        let route = ModelRouter.route(
            requestedModel: "not-a-real-model",
            source: .generic,
            configuration: configuration()
        )
        XCTAssertEqual(route.selectedModel, ModelCatalog.defaultModel.id)
        XCTAssertEqual(route.reason, .fallback)
        XCTAssertNotNil(route.note)
    }

    func testReasoningBudgetMappingAndSanitizerInjection() throws {
        XCTAssertEqual(ReasoningEffort.fromBudget(512), .low)
        XCTAssertEqual(ReasoningEffort.fromBudget(2_000), .medium)
        XCTAssertEqual(ReasoningEffort.fromBudget(10_000), .high)
        XCTAssertEqual(ReasoningEffort.fromBudget(32_000), .xhigh)

        let payload = try JSONValue.parse("""
        {"model":"mystery","thinking":{"budget_tokens":10000},"top_k":20,
         "messages":[{"role":"system","content":"You are helpful."},{"role":"user","content":"Hi"}]}
        """)
        let route = ModelRoute(
            requestedModel: "mystery",
            selectedModel: "mystery",
            upstreamModel: "mystery",
            resolution: nil,
            reason: .perCLIOverride
        )
        let result = ParameterSanitizer.sanitize(payload: payload, route: route, injectHints: true)
        XCTAssertNil(result.payload["thinking"])
        XCTAssertNil(result.payload["top_k"])
        XCTAssertNil(result.payload["reasoning_effort"])
        XCTAssertTrue(result.injectedHint)
        let system = result.payload["messages"]?.arrayValue?.first?["content"]?.stringValue ?? ""
        XCTAssertTrue(system.contains("<deepcodebridge_reasoning_directive"))
        XCTAssertTrue(system.contains("depth=\"high\""))
        XCTAssertTrue(system.contains("You are helpful."))
    }

    func testPayloadGuardPreservesSystemAndNewestTurn() {
        let system = String(repeating: "S", count: 4_000)
        var messages: [JSONValue] = [
            .object(["role": .string("system"), "content": .string(system)])
        ]
        for index in 0..<50 {
            messages.append(.object([
                "role": .string(index.isMultiple(of: 2) ? "user" : "assistant"),
                "content": .string("message-\(index)-" + String(repeating: "x", count: 3_500))
            ]))
        }
        let payload = JSONValue.object([
            "model": .string("deepseek-v4.1-flash"),
            "messages": .array(messages),
            "tools": .array([])
        ])
        let result = PayloadGuard.apply(to: payload, budgetBytes: 50_000)
        XCTAssertLessThanOrEqual(result.finalBytes, 50_000)
        XCTAssertGreaterThan(result.removedMessages, 0)
        XCTAssertGreaterThan(result.originalBytes, result.finalBytes)
        let compacted = result.payload["messages"]?.arrayValue ?? []
        XCTAssertEqual(compacted.first?["role"]?.stringValue, "system")
        XCTAssertEqual(compacted.first?["content"]?.stringValue, system)
        XCTAssertEqual(compacted.last?["content"]?.stringValue, messages.last?["content"]?.stringValue)
    }

    func testPayloadGuardRepairsDanglingToolHistory() {
        var messages: [JSONValue] = [
            .object(["role": .string("system"), "content": .string("Stay consistent.")]),
            .object([
                "role": .string("assistant"),
                "content": .null,
                "tool_calls": .array([
                    .object(["id": .string("answered"), "type": .string("function"), "function": .object(["name": .string("read"), "arguments": .string("{}")])]),
                    .object(["id": .string("dangling"), "type": .string("function"), "function": .object(["name": .string("read"), "arguments": .string("{}")])])
                ])
            ]),
            .object(["role": .string("tool"), "tool_call_id": .string("answered"), "content": .string("ok")]),
            .object(["role": .string("assistant"), "content": .null, "tool_calls": .array([
                .object(["id": .string("missing"), "type": .string("function"), "function": .object(["name": .string("read"), "arguments": .string("{}")])])
            ])])
        ]
        PayloadGuard.repairToolMessages(&messages)
        XCTAssertEqual(messages.count, 3)
        let calls = messages[1]["tool_calls"]?.arrayValue ?? []
        XCTAssertEqual(calls.count, 1)
        XCTAssertEqual(calls.first?["id"]?.stringValue, "answered")
        XCTAssertEqual(messages.last?["role"]?.stringValue, "tool")
    }
}

final class ConfigPatchTests: XCTestCase {
    func testTOMLPatchPreservesUnrelatedSectionsAndRemovesOldManagedSection() {
        let original = #"""
        model = "old-model"
        approval_policy = "never"

        [model_providers.other]
        name = "Other"
        base_url = "https://example.com/v1"

        [model_providers.deepaicode]
        name = "Stale"
        base_url = "http://127.0.0.1:1/v1"

        [projects."/tmp/example"]
        trust_level = "trusted"
        """#
        let updated = TOMLPatch.apply(
            existing: original,
            rootValues: [("model", "new-model"), ("model_provider", "deepaicode"), ("model_reasoning_effort", nil)],
            sectionName: "model_providers.deepaicode",
            sectionLines: [
                "[model_providers.deepaicode]",
                "name = \"DeepCodeBridge\"",
                "base_url = \"http://127.0.0.1:8787/v1\"",
                "wire_api = \"chat\""
            ]
        )
        XCTAssertTrue(updated.contains("model = \"new-model\""))
        XCTAssertTrue(updated.contains("model_provider = \"deepaicode\""))
        XCTAssertEqual(updated.components(separatedBy: "[model_providers.deepaicode]").count - 1, 1)
        XCTAssertFalse(updated.contains("name = \"Stale\""))
        XCTAssertTrue(updated.contains("[model_providers.other]"))
        XCTAssertTrue(updated.contains("[projects.\"/tmp/example\"]"))
        XCTAssertFalse(updated.contains("model_reasoning_effort"))
    }

    func testYAMLPatchUpdatesRootKeysAndPreservesNestedContent() {
        let original = #"""
        # keep this comment
        model: old
        nested:
          model: child
        """#
        let updated = YAMLPatch.apply(existing: original, values: [
            ("model", "openai/new"),
            ("openai-api-base", "http://127.0.0.1:8787/v1")
        ])
        XCTAssertTrue(updated.contains("# keep this comment"))
        XCTAssertTrue(updated.contains("model: openai/new"))
        XCTAssertTrue(updated.contains("openai-api-base: http://127.0.0.1:8787/v1"))
        XCTAssertTrue(updated.contains("  model: child"))
    }

    func testTOMLMCPPatchKeepsUnmanagedAndReplacesManaged() {
        let original = #"""
        model = "m"

        [mcp_servers.keep]
        command = "keep"

        [mcp_servers.old]
        command = "old"

        [mcp_servers.old.env]
        TOKEN = "stale"
        """#
        let updated = TOMLMCPPatch.apply(
            existing: original,
            managedIDs: ["old"],
            sections: [("new", ["[mcp_servers.new]", "command = \"new\""])]
        )
        XCTAssertTrue(updated.contains("[mcp_servers.keep]"))
        XCTAssertFalse(updated.contains("[mcp_servers.old]"))
        XCTAssertFalse(updated.contains("[mcp_servers.old.env]"))
        XCTAssertTrue(updated.contains("[mcp_servers.new]"))
    }
}

final class CLIConfiguratorTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("DeepCodeBridgeTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let directory { try? FileManager.default.removeItem(at: directory) }
    }

    private func tool(source: CLISource, at path: String) -> CLITool {
        CLITool(
            id: source.rawValue,
            source: source,
            displayName: source.displayName,
            command: source.shortName,
            tagline: "",
            symbol: "terminal",
            accent: "#FFFFFF",
            configPath: path,
            docsURL: URL(string: "https://example.com")!,
            installCommand: "",
            updateCommand: "",
            versionCommand: ""
        )
    }

    private var input: ConfiguratorInput {
        ConfiguratorInput(
            baseURL: "http://127.0.0.1:8787",
            selectedModel: ModelCatalog.defaultModel,
            codexWireAPI: "chat"
        )
    }

    func testConfigurationBacksUpExistingFileBeforeWriting() throws {
        let path = directory.appendingPathComponent("claude/settings.json")
        let claude = tool(source: .claudeCode, at: path.path)
        try ConfigFile.writeJSON(["env": .object(["FOREIGN": .string("keep-me")])], to: path)
        let change = try CLIConfigurator.configure(tool: claude, input: input)
        let backupPath = try XCTUnwrap(change.backupPath)
        XCTAssertTrue(FileManager.default.fileExists(atPath: backupPath))
        let backup = try String(contentsOfFile: backupPath, encoding: .utf8)
        XCTAssertTrue(backup.contains("keep-me"))
        let backupMode = try FileManager.default.attributesOfItem(atPath: backupPath)[.posixPermissions] as? Int
        XCTAssertEqual(backupMode.map { $0 & 0o777 }, 0o600)
        let configMode = try FileManager.default.attributesOfItem(atPath: path.path)[.posixPermissions] as? Int
        XCTAssertEqual(configMode.map { $0 & 0o777 }, 0o600)
        try? FileManager.default.removeItem(atPath: backupPath)
    }

    func testClaudeWriterUsesBaseWithoutV1AndInspectorRecognizesIt() throws {
        let path = directory.appendingPathComponent("claude/settings.json")
        let claude = tool(source: .claudeCode, at: path.path)
        _ = try CLIConfigurator.configure(tool: claude, input: input)
        let root = try ConfigFile.readJSONObject(path)
        XCTAssertEqual(root["env"]?["ANTHROPIC_BASE_URL"]?.stringValue, "http://127.0.0.1:8787")
        XCTAssertEqual(root["env"]?["ANTHROPIC_API_KEY"]?.stringValue, "deepcode-bridge")
        XCTAssertEqual(root["env"]?["ANTHROPIC_MODEL"]?.stringValue, ModelCatalog.defaultModel.id)
        XCTAssertEqual(CLIConfigInspector.state(for: claude), .configured)
    }

    func testClaudeInspectorRejectsOtherLocalProxies() throws {
        let path = directory.appendingPathComponent("claude/foreign.json")
        let claude = tool(source: .claudeCode, at: path.path)
        try ConfigFile.writeJSON([
            "env": .object([
                "ANTHROPIC_BASE_URL": .string("http://127.0.0.1:10087"),
                "ANTHROPIC_API_KEY": .string("any"),
                "ANTHROPIC_MODEL": .string("gpt-6-luna")
            ])
        ], to: path)
        XCTAssertEqual(CLIConfigInspector.state(for: claude), .notConfigured)
    }

    func testOpenCodeWriterUsesModernProvidersSchema() throws {
        let path = directory.appendingPathComponent("opencode/opencode.jsonc")
        let openCode = tool(source: .openCode, at: path.path)
        _ = try CLIConfigurator.configure(tool: openCode, input: input)
        let root = try ConfigFile.readJSONObject(path)
        XCTAssertNil(root["provider"])
        let provider = try XCTUnwrap(root["providers"]?["deepaicode"]?.objectValue)
        XCTAssertEqual(provider["package"]?.stringValue, "aisdk:@ai-sdk/openai-compatible")
        XCTAssertEqual(provider["settings"]?["baseURL"]?.stringValue, "http://127.0.0.1:8787/v1")
        XCTAssertEqual(provider["settings"]?["apiKey"]?.stringValue, "deepcode-bridge")
        XCTAssertEqual(provider["models"]?.objectValue?.count, ModelCatalog.models.count)
        let selected = provider["models"]?[ModelCatalog.defaultModel.id]?.objectValue
        XCTAssertEqual(selected?["limit"]?["output"]?.intValue, ModelCatalog.defaultModel.maxOutputTokens)
        XCTAssertEqual(root["model"]?.stringValue, "deepaicode/\(ModelCatalog.defaultModel.id)")
        XCTAssertEqual(CLIConfigInspector.state(for: openCode), .configured)
    }

    func testOpenCodeInspectorRejectsForeignProvider() throws {
        let path = directory.appendingPathComponent("opencode/foreign.jsonc")
        let openCode = tool(source: .openCode, at: path.path)
        try ConfigFile.writeJSON([
            "providers": .object([
                "deepai": .object([
                    "name": .string("DeepAI Code"),
                    "package": .string("aisdk:@ai-sdk/openai-compatible"),
                    "settings": .object(["baseURL": .string("http://127.0.0.1:49270")])
                ])
            ])
        ], to: path)
        XCTAssertEqual(CLIConfigInspector.state(for: openCode), .notConfigured)
    }

    func testCodexWriterAndInspector() throws {
        let path = directory.appendingPathComponent("codex/config.toml")
        let codex = tool(source: .codex, at: path.path)
        let original = #"""
        model = "old"

        [features]
        memories = true
        """#
        try ConfigFile.writeText(original, to: path)
        _ = try CLIConfigurator.configure(tool: codex, input: input)
        let text = try ConfigFile.readText(path)
        XCTAssertTrue(text.contains("model_provider = \"deepaicode\""))
        XCTAssertTrue(text.contains("[model_providers.deepaicode]"))
        XCTAssertTrue(text.contains("base_url = \"http://127.0.0.1:8787/v1\""))
        XCTAssertTrue(text.contains("wire_api = \"chat\""))
        XCTAssertTrue(text.contains("[features]"))
        XCTAssertEqual(CLIConfigInspector.state(for: codex), .configured)
    }

    func testAiderWriterAndInspector() throws {
        let path = directory.appendingPathComponent("aider/config.yml")
        let aider = tool(source: .aider, at: path.path)
        _ = try CLIConfigurator.configure(tool: aider, input: input)
        let text = try ConfigFile.readText(path)
        XCTAssertTrue(text.contains("openai-api-base: http://127.0.0.1:8787/v1"))
        XCTAssertTrue(text.contains("openai-api-key: deepcode-bridge"))
        XCTAssertTrue(text.contains("model: openai/\(ModelCatalog.defaultModel.id)"))
        XCTAssertEqual(CLIConfigInspector.state(for: aider), .configured)
    }
}
