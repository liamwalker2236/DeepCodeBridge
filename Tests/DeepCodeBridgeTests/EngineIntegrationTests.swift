import Foundation
import XCTest
@testable import DeepCodeBridge

@MainActor
final class EngineSettingsTests: XCTestCase {
    func testEnginePreferencesPersistAcrossLaunches() {
        let suiteName = "DeepCodeBridgeTests.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            return XCTFail("Could not create an isolated defaults suite")
        }
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults)
        XCTAssertTrue(settings.engineAutoSetup)
        XCTAssertFalse(settings.engineAutoLaunch)
        settings.engineAutoSetup = false
        settings.engineAutoLaunch = true
        settings.engineTerminal = EngineTerminal.builtIn.rawValue
        settings.engineCLI = EngineCLI.codex.rawValue
        settings.engineUnityOfficialCLI = true

        let restored = AppSettings(defaults: defaults)
        XCTAssertFalse(restored.engineAutoSetup)
        XCTAssertTrue(restored.engineAutoLaunch)
        XCTAssertEqual(restored.engineTerminal, EngineTerminal.builtIn.rawValue)
        XCTAssertEqual(restored.engineCLI, EngineCLI.codex.rawValue)
        XCTAssertTrue(restored.engineUnityOfficialCLI)
    }
}

final class EngineScanIntegrationTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("dcb-engine-scan-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let root { try? FileManager.default.removeItem(at: root) }
    }

    func testScanDetectsFakeUnityEditorProcess() async throws {
        let project = root.appendingPathComponent("Scan Game", isDirectory: true)
        try FileManager.default.createDirectory(
            at: project.appendingPathComponent("ProjectSettings"),
            withIntermediateDirectories: true
        )
        try "m_EditorVersion: 6000.0.30f1\n".write(
            to: project.appendingPathComponent("ProjectSettings/ProjectVersion.txt"),
            atomically: true,
            encoding: .utf8
        )

        let binaryDirectory = root.appendingPathComponent("Unity.app/Contents/MacOS", isDirectory: true)
        try FileManager.default.createDirectory(at: binaryDirectory, withIntermediateDirectories: true)
        let executable = binaryDirectory.appendingPathComponent("Unity")
        try "#!/bin/zsh\nsleep 20\n".write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)

        let process = Process()
        process.executableURL = executable
        process.arguments = ["-projectPath", project.path]
        try process.run()
        defer { if process.isRunning { process.terminate() } }

        var detected: EngineSession?
        for _ in 0..<20 {
            let scan = await EngineDetector.scan()
            detected = scan.sessions.first {
                $0.engine == .unity && $0.projectPath == project.path
            }
            if detected != nil { break }
            try? await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertEqual(detected?.engine, .unity)
        XCTAssertEqual(detected?.projectName, "Scan Game")
        XCTAssertEqual(detected?.rawVersion, "6000.0.30f1")
    }
}
