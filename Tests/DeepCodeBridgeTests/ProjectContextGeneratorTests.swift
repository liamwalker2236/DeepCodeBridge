import XCTest
@testable import DeepCodeBridge

final class ProjectContextGeneratorTests: XCTestCase {
    private func project(engine: EngineType, name: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("dcb-context-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        if engine == .godot {
            try "config_version=5\n".write(to: url.appendingPathComponent("project.godot"), atomically: true, encoding: .utf8)
            try FileManager.default.createDirectory(at: url.appendingPathComponent("addons/gut"), withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: url.appendingPathComponent("tests"), withIntermediateDirectories: true)
        } else {
            try FileManager.default.createDirectory(at: url.appendingPathComponent("Assets"), withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: url.appendingPathComponent("Packages"), withIntermediateDirectories: true)
        }
        return url
    }

    func testGodotContextIncludesStackTestsAndVersion() throws {
        let root = try project(engine: .godot, name: "Pixel Farm")
        defer { try? FileManager.default.removeItem(at: root) }
        let session = EngineSession(
            engine: .godot,
            projectPath: root.path,
            projectName: "Pixel Farm",
            rawVersion: "4.4.stable",
            editorBinary: nil,
            processID: 99
        )

        let created = try ProjectContextGenerator.ensure(projectRoot: root, session: session)

        XCTAssertEqual(Set(created.map(\.lastPathComponent)), ["CLAUDE.md", "AGENTS.md"])
        let content = try String(contentsOf: root.appendingPathComponent("AGENTS.md"), encoding: .utf8)
        XCTAssertTrue(content.contains("Pixel Farm"))
        XCTAssertTrue(content.contains("4.4.stable"))
        XCTAssertTrue(content.contains("GUT"))
        XCTAssertTrue(content.contains("addons/gut"))
        XCTAssertTrue(content.contains("Project root"))
    }

    func testExistingInstructionFileIsPreservedAndMissingSiblingIsCreated() throws {
        let root = try project(engine: .unity, name: "Claude Project")
        defer { try? FileManager.default.removeItem(at: root) }
        let existing = root.appendingPathComponent("CLAUDE.md")
        try "Custom project rules".write(to: existing, atomically: true, encoding: .utf8)
        let session = EngineSession(
            engine: .unity,
            projectPath: root.path,
            projectName: "Claude Project",
            rawVersion: "6000.0.30f1",
            editorBinary: nil,
            processID: 100
        )

        let created = try ProjectContextGenerator.ensure(projectRoot: root, session: session)

        XCTAssertEqual(created.map(\.lastPathComponent), ["AGENTS.md"])
        XCTAssertEqual(try String(contentsOf: existing, encoding: .utf8), "Custom project rules")
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("AGENTS.md").path))
    }
}
