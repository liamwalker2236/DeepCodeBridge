import XCTest
@testable import DeepCodeBridge

final class FirewallTests: XCTestCase {
    private func writeScript() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("dcb-firewall-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent("firewall.sh")
        try Data(HooksConfigurator.claudeScript.utf8).write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        return file
    }

    private func run(script: URL, command: String) throws -> Int32 {
        let payload = "{\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"\(command)\"}}"
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [script.path]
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

    func testOpenCodePluginExportsHookFactory() {
        XCTAssertTrue(HooksConfigurator.opencodePlugin.contains("export const DeepCodeBridgeFirewall"))
        XCTAssertTrue(HooksConfigurator.opencodePlugin.contains("tool.execute.before"))
    }
}
