import Foundation
import Observation

/// OpenCode 2 has two independent config surfaces: the provider/model document
/// (opencode.jsonc), which the existing configurator patches, and CLI behavior
/// (cli.json). This manager owns the latter plus the background daemon. Code
/// Mode is the native `execute` tool in OpenCode 2, so it never needs a separate
/// activation file and is never disabled by this app.
@MainActor
@Observable
public final class OpenCodeManager {
    public private(set) var cliConfigExists = false
    public private(set) var cliConfigValid = false
    public private(set) var cliSchema: String?
    public private(set) var daemonRunning = false
    public private(set) var daemonURL: String?
    public private(set) var version: String?
    public private(set) var isWorking = false
    public private(set) var lastError: String?
    public private(set) var lastMessage: String?

    public let cliConfigPath: String
    private let runner = ProcessRunner()

    /// - Parameter configDirectory: Overrides the OpenCode config directory.
    ///   Production callers pass nil and get XDG_CONFIG_HOME or ~/.config/opencode.
    public init(configDirectory: URL? = nil) {
        let base: URL
        if let configDirectory {
            base = configDirectory
        } else {
            let home = FileManager.default.homeDirectoryForCurrentUser
            let configRoot = ProcessInfo.processInfo.environment["XDG_CONFIG_HOME"]
                .map { URL(fileURLWithPath: $0, isDirectory: true) }
                ?? home.appendingPathComponent(".config", isDirectory: true)
            base = configRoot.appendingPathComponent("opencode", isDirectory: true)
        }
        cliConfigPath = base.appendingPathComponent("cli.json").path
        refreshLocal()
    }

    public var codeModeAvailable: Bool {
        guard let version else { return false }
        return Self.majorVersion(in: version) >= 2
    }

    /// Extracts the first numeric component from strings like "opencode v2.4.5"
    /// or "OpenCode 2.4.5", ignoring product prefixes.
    nonisolated static func majorVersion(in version: String) -> Int {
        let digits = version.drop(while: { !$0.isNumber }).prefix(while: \.isNumber)
        return Int(digits) ?? 0
    }

    public var codeModeDetail: String {
        if codeModeAvailable {
            return "Native execute is available. OpenCode 2 exposes MCP tools through Code Mode; no separate activation file is required."
        }
        if let version {
            return "Detected OpenCode \(version). Code Mode requires OpenCode 2."
        }
        return "OpenCode was not found on PATH. Install OpenCode 2 to use native Code Mode."
    }

    public func refresh() async {
        isWorking = true
        lastError = nil
        defer { isWorking = false }
        refreshLocal()
        let versionResult = await runner.runShell("opencode --version", timeout: 12)
        if versionResult.succeeded {
            version = versionResult.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            version = nil
        }
        await refreshDaemon()
    }

    public func refreshDaemon() async {
        let status = await runner.runShell("opencode service status", timeout: 15)
        let output = status.combinedOutput.trimmingCharacters(in: .whitespacesAndNewlines)
        if let urlLine = output.split(separator: "\n").map(String.init).first(where: { $0.hasPrefix("http://") || $0.hasPrefix("https://") }) {
            daemonRunning = true
            daemonURL = urlLine
        } else {
            daemonRunning = false
            daemonURL = nil
        }
    }

    public func ensureCLIConfig() {
        lastError = nil
        lastMessage = nil
        do {
            let url = URL(fileURLWithPath: cliConfigPath)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            var root: [String: Any] = [:]
            if FileManager.default.fileExists(atPath: url.path) {
                let data = try Data(contentsOf: url)
                if !data.isEmpty {
                    guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                        throw OpenCodeError.invalidCLIConfig("cli.json is not a JSON object. DeepCodeBridge will not overwrite it.")
                    }
                    root = object
                }
            }
            if root["$schema"] == nil {
                root["$schema"] = "https://opencode.ai/v2/cli.json"
            } else if let schema = root["$schema"] as? String, !schema.contains("/v2/") {
                lastMessage = "cli.json uses an older schema (\(schema)); existing settings were preserved."
            }
            let data = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            try data.write(to: url, options: [.atomic])
            refreshLocal()
            if lastMessage == nil {
                lastMessage = "OpenCode 2 cli.json is present and valid."
            }
        } catch {
            lastError = error.localizedDescription
        }
    }

    public func startDaemon() async {
        await daemonAction(command: "opencode service start", success: "OpenCode daemon started.")
    }

    public func restartDaemon() async {
        await daemonAction(command: "opencode service restart", success: "OpenCode daemon restarted.")
    }

    public func stopDaemon() async {
        await daemonAction(command: "opencode service stop", success: "OpenCode daemon stopped.")
    }

    private func daemonAction(command: String, success: String) async {
        isWorking = true
        lastError = nil
        lastMessage = nil
        defer { isWorking = false }
        let result = await runner.runShell(command, timeout: 45)
        guard result.succeeded else {
            lastError = result.combinedOutput.isEmpty ? "OpenCode service command failed." : result.combinedOutput
            await refreshDaemon()
            return
        }
        for _ in 0..<6 {
            await refreshDaemon()
            if daemonRunning { break }
            try? await Task.sleep(for: .milliseconds(450))
        }
        if daemonRunning {
            lastMessage = success
        } else {
            lastError = "The service command succeeded but no daemon URL was reported."
        }
    }

    private func refreshLocal() {
        let url = URL(fileURLWithPath: cliConfigPath)
        cliConfigExists = FileManager.default.fileExists(atPath: url.path)
        cliConfigValid = false
        cliSchema = nil
        guard cliConfigExists,
              let data = try? Data(contentsOf: url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        cliConfigValid = true
        cliSchema = root["$schema"] as? String
    }
}

public enum OpenCodeError: LocalizedError {
    case invalidCLIConfig(String)

    public var errorDescription: String? {
        switch self {
        case .invalidCLIConfig(let message): message
        }
    }
}
