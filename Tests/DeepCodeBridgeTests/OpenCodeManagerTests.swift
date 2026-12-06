import XCTest
@testable import DeepCodeBridge

@MainActor
final class OpenCodeManagerTests: XCTestCase {
    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("dcb-opencode-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    func testCodeModeVersionParsingIgnoresProductPrefix() {
        XCTAssertEqual(OpenCodeManager.majorVersion(in: "opencode v2.4.5"), 2)
        XCTAssertEqual(OpenCodeManager.majorVersion(in: "OpenCode 2.0.1"), 2)
        XCTAssertEqual(OpenCodeManager.majorVersion(in: "1.9.7"), 1)
        XCTAssertEqual(OpenCodeManager.majorVersion(in: "opencode dev"), 0)
    }

    func testEnsureCLIConfigAddsSchemaAndPreservesSettings() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("cli.json")
        try #"{"prompt":{"paste":"full"}}"#.write(to: file, atomically: true, encoding: .utf8)

        let manager = OpenCodeManager(configDirectory: directory)
        XCTAssertTrue(manager.cliConfigExists)
        XCTAssertTrue(manager.cliConfigValid)
        XCTAssertNil(manager.cliSchema)

        manager.ensureCLIConfig()

        XCTAssertNil(manager.lastError)
        XCTAssertEqual(manager.cliSchema, "https://opencode.ai/v2/cli.json")
        let root = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any]
        XCTAssertEqual(root?["$schema"] as? String, "https://opencode.ai/v2/cli.json")
        XCTAssertEqual((root?["prompt"] as? [String: Any])?["paste"] as? String, "full")
    }

    func testEnsureCLIConfigNeverOverwritesMalformedJSON() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("cli.json")
        let malformed = "{\"prompt\": "
        try malformed.write(to: file, atomically: true, encoding: .utf8)

        let manager = OpenCodeManager(configDirectory: directory)
        XCTAssertTrue(manager.cliConfigExists)
        XCTAssertFalse(manager.cliConfigValid)
        manager.ensureCLIConfig()

        XCTAssertNotNil(manager.lastError)
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), malformed)
    }

    func testMissingCLIConfigIsCreatedWithV2Schema() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let manager = OpenCodeManager(configDirectory: directory)
        XCTAssertFalse(manager.cliConfigExists)

        manager.ensureCLIConfig()

        XCTAssertNil(manager.lastError)
        XCTAssertTrue(manager.cliConfigExists)
        XCTAssertEqual(manager.cliSchema, "https://opencode.ai/v2/cli.json")
    }
}
