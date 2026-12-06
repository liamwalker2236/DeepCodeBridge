import Foundation

public final class CLIDetector: @unchecked Sendable {
    private let runner = ProcessRunner()

    public init() {}

    public func detectAll() async -> [CLIStatus] {
        await withTaskGroup(of: CLIStatus.self) { group in
            for tool in CLIToolCatalog.tools {
                group.addTask { await self.detect(tool) }
            }
            var results: [CLIStatus] = []
            for await result in group { results.append(result) }
            return results.sorted { lhs, rhs in
                let l = CLIToolCatalog.tools.firstIndex(of: lhs.tool) ?? 0
                let r = CLIToolCatalog.tools.firstIndex(of: rhs.tool) ?? 0
                return l < r
            }
        }
    }

    public func detect(_ tool: CLITool) async -> CLIStatus {
        let configState = CLIConfigInspector.state(for: tool)
        if let path = await locate(tool.command) {
            let version = await version(at: path)
            return CLIStatus(
                tool: tool,
                installed: true,
                path: path,
                version: version,
                configState: configState
            )
        }
        return CLIStatus(
            tool: tool,
            installed: false,
            path: nil,
            version: nil,
            configState: configState
        )
    }

    private func locate(_ command: String) async -> String? {
        let safe = command.replacingOccurrences(of: "'", with: "'\\''")
        let result = await runner.runShell("command -v -- '\(safe)' 2>/dev/null", timeout: 15)
        if result.succeeded {
            let path = result.stdout
                .components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .first { !$0.isEmpty }
            if let path, FileManager.default.isExecutableFile(atPath: path) {
                return path
            }
        }
        for directory in CLIToolPaths.candidateDirectories {
            let candidate = URL(fileURLWithPath: directory).appendingPathComponent(command).path
            if FileManager.default.isExecutableFile(atPath: candidate) {
                return candidate
            }
        }
        return nil
    }

    private func version(at path: String) async -> String? {
        let escaped = path.replacingOccurrences(of: "'", with: "'\\''")
        let result = await runner.runShell("'\(escaped)' --version 2>&1", timeout: 20)
        guard result.succeeded || !result.combinedOutput.isEmpty else { return nil }
        let text = result.combinedOutput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        let firstLine = text.components(separatedBy: .newlines).first ?? text
        return firstLine.count > 120 ? String(firstLine.prefix(120)) : firstLine
    }
}

public enum CLIInstaller {
    private static let runner = ProcessRunner()

    public static func install(tool: CLITool, update: Bool, onOutput: @escaping @Sendable (String) -> Void) async -> ProcessResult {
        let command = update ? tool.updateCommand : tool.installCommand
        return await runner.runShell(command, timeout: 1_800, onOutput: onOutput)
    }
}
