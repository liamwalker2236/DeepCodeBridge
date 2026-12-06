import XCTest
@testable import DeepCodeBridge

final class FirewallTests: XCTestCase {
    private func writeScript(named name: String = "firewall.sh", contents: String = HooksConfigurator.claudeScript) throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("dcb-firewall-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent(name)
        try Data(contents.utf8).write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        return file
    }

    private func run(
        script: URL,
        command: String,
        environment: [String: String] = [:]
    ) throws -> Int32 {
        let payload = "{\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"\(command)\"}}"
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [script.path]
        var merged = ProcessInfo.processInfo.environment
        for (key, value) in environment { merged[key] = value }
        process.environment = merged
        let input = Pipe()
        process.standardInput = input
        process.standardError = Pipe()
        process.standardOutput = Pipe()
        try process.run()
        input.fileHandleForWriting.write(Data(payload.utf8))
        try input.fileHandleForWriting.close()
        process.waitUntilExit()
        return process.terminationStatus
    }

    func testGeneratedHookIsValidShell() throws {
        let script = try writeScript()
        defer { try? FileManager.default.removeItem(at: script.deletingLastPathComponent()) }
        let check = Process()
        check.executableURL = URL(fileURLWithPath: "/bin/sh")
        check.arguments = ["-n", script.path]
        try check.run()
        check.waitUntilExit()
        XCTAssertEqual(check.terminationStatus, 0)
    }

    func testFirewallAllowsBenignAndBlocksDestructiveCommands() throws {
        let script = try writeScript()
        defer { try? FileManager.default.removeItem(at: script.deletingLastPathComponent()) }
        XCTAssertEqual(try run(script: script, command: "git status --short"), 0)
        XCTAssertEqual(try run(script: script, command: "rm -rf / --no-preserve-root"), 2)
        XCTAssertEqual(try run(script: script, command: "git reset --hard HEAD~3"), 2)
        XCTAssertEqual(try run(script: script, command: "rm -rf ./build"), 0)
    }

    func testGeneratedAuditHookRecordsCommandsAndNeverBlocks() throws {
        let script = try writeScript(named: "audit.sh", contents: HooksConfigurator.claudeAuditScript)
        defer { try? FileManager.default.removeItem(at: script.deletingLastPathComponent()) }
        let audit = script.deletingLastPathComponent().appendingPathComponent("audit.log")

        XCTAssertEqual(
            try run(script: script, command: "git status --short", environment: ["DEEPCODEBRIDGE_AUDIT_FILE": audit.path]),
            0
        )
        let log = try String(contentsOf: audit, encoding: .utf8)
        XCTAssertTrue(log.contains("git status --short"))
        XCTAssertFalse(log.contains("tool_response"))
    }

    func testOpenCodePluginExportsBeforeAndAfterHooks() {
        XCTAssertTrue(HooksConfigurator.opencodePlugin.contains("export const DeepCodeBridgeFirewall"))
        XCTAssertTrue(HooksConfigurator.opencodePlugin.contains("tool.execute.before"))
        XCTAssertTrue(HooksConfigurator.opencodePlugin.contains("tool.execute.after"))
        XCTAssertTrue(HooksConfigurator.opencodePlugin.contains("node:fs/promises"))
    }
}
