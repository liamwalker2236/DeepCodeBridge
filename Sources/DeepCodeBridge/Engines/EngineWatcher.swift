import AppKit
import Foundation

public struct EngineProcess: Identifiable, Hashable, Sendable {
    public let pid: Int32
    public let commandLine: String

    public var id: Int32 { pid }

    public init(pid: Int32, commandLine: String) {
        self.pid = pid
        self.commandLine = commandLine
    }

    public var engine: EngineType? {
        EngineDetector.engineType(for: commandLine)
    }
}

/// Pure process/project parsing lives in EngineDetector so it can be tested
/// without spawning editors. EngineWatcher owns the AppKit notifications and
/// the adaptive polling loop.
public enum EngineDetector {
    public static func parseProcessList(_ output: String) -> [EngineProcess] {
        output.split(separator: "\n", omittingEmptySubsequences: true).compactMap { rawLine in
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { return nil }
            let parts = line.split(maxSplits: 1, whereSeparator: { $0 == " " || $0 == "\t" })
            guard parts.count == 2, let pid = Int32(parts[0]), pid > 0 else { return nil }
            let command = String(parts[1]).trimmingCharacters(in: .whitespaces)
            guard !command.isEmpty else { return nil }
            return EngineProcess(pid: pid, commandLine: command)
        }
    }

    public static func engineType(for commandLine: String) -> EngineType? {
        let lower = commandLine.lowercased()
        if lower.contains("/unity.app/contents/macos/unity") || firstToken(lower) == "unity" {
            return .unity
        }
        if lower.contains("/unrealeditor.app/contents/macos/unrealeditor") ||
            lower.contains("/binaries/mac/unrealeditor") ||
            firstToken(lower) == "unrealeditor" {
            if lower.contains("unrealeditor-cmd") { return nil }
            return .unreal
        }
        if lower.contains("/godot.app/contents/macos/godot") ||
            lower.contains("/macos/godot") ||
            firstToken(lower) == "godot" {
            return .godot
        }
        return nil
    }

    private static func firstToken(_ commandLine: String) -> String {
        guard let first = commandLine.split(whereSeparator: { $0 == " " || $0 == "\t" }).first else {
            return ""
        }
        return first
            .split(separator: "/").last.map(String.init)?
            .lowercased() ?? ""
    }

    /// Reads a command-line flag. Values with spaces are supported both when
    /// quoted and when they are the final unquoted argument.
    public static func flagValue(_ flag: String, in commandLine: String) -> String? {
        let patterns = [
            "(?:^|\\s)" + NSRegularExpression.escapedPattern(for: flag) + "\\s+(?:\"([^\"]*)\"|'([^']*)'|(.+?)(?=\\s+--?[A-Za-z]|$))",
            "(?:^|\\s)" + NSRegularExpression.escapedPattern(for: flag) + "=(?:\"([^\"]*)\"|'([^']*)'|(\\S+))"
        ]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            let range = NSRange(commandLine.startIndex..., in: commandLine)
            guard let match = regex.firstMatch(in: commandLine, range: range) else { continue }
            for index in 1...3 where match.range(at: index).location != NSNotFound {
                if let valueRange = Range(match.range(at: index), in: commandLine) {
                    let value = String(commandLine[valueRange]).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !value.isEmpty { return value }
                }
            }
        }
        return nil
    }

    public static func unityProjectRoot(argumentPath: String?) -> URL? {
        guard let argumentPath else { return nil }
        let candidate = expand(argumentPath)
        guard isUnityProject(candidate) else { return nil }
        return candidate
    }

    public static func unrealProject(fromArguments commandLine: String) -> URL? {
        if let project = flagValue("-project", in: commandLine) ??
            flagValue("--project", in: commandLine),
           let root = unrealProjectRoot(path: project) {
            return root
        }
        let quoted = #""([^"]+?\.uproject)""#
        if let regex = try? NSRegularExpression(pattern: quoted),
           let match = regex.firstMatch(in: commandLine, range: NSRange(commandLine.startIndex..., in: commandLine)),
           match.numberOfRanges > 1,
           let range = Range(match.range(at: 1), in: commandLine) {
            let path = String(commandLine[range])
            if let root = unrealProjectRoot(path: path) { return root }
        }
        let unquoted = #"(?<!["'])(/[^\s"']+?\.uproject)"#
        if let regex = try? NSRegularExpression(pattern: unquoted),
           let match = regex.firstMatch(in: commandLine, range: NSRange(commandLine.startIndex..., in: commandLine)),
           let range = Range(match.range(at: 1), in: commandLine) {
            let path = String(commandLine[range])
            if let root = unrealProjectRoot(path: path) { return root }
        }
        return nil
    }

    public static func unrealProjectRoot(path: String) -> URL? {
        let url = expand(path)
        if url.pathExtension.lowercased() == "uproject" {
            guard FileManager.default.fileExists(atPath: url.path) else { return nil }
            return url.deletingLastPathComponent()
        }
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        if url.hasDirectoryPath || (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
            guard let uproject = firstUProject(in: url) else { return nil }
            return uproject.deletingLastPathComponent()
        }
        if firstUProject(in: url) != nil {
            return url
        }
        return nil
    }

    public static func godotProjectRoot(argumentPath: String?) -> URL? {
        guard let argumentPath else { return nil }
        let url = expand(argumentPath)
        var root: URL
        if url.lastPathComponent == "project.godot" {
            root = url.deletingLastPathComponent()
        } else {
            root = url
        }
        guard FileManager.default.fileExists(atPath: root.appendingPathComponent("project.godot").path) else {
            return nil
        }
        return root
    }

    public static func godotProjectFromArguments(_ commandLine: String) -> URL? {
        if let path = flagValue("--path", in: commandLine) ?? flagValue("-path", in: commandLine),
           let root = godotProjectRoot(argumentPath: path) {
            return root
        }
        if let regex = try? NSRegularExpression(pattern: #"((?:/[^\s"']+|~[^\s"']+)/project\.godot)"#),
           let match = regex.firstMatch(in: commandLine, range: NSRange(commandLine.startIndex..., in: commandLine)),
           let range = Range(match.range(at: 1), in: commandLine) {
            return godotProjectRoot(argumentPath: String(commandLine[range]))
        }
        return nil
    }

    public static func unityVersion(contents: String) -> String? {
        for key in ["m_EditorVersion:", "m_EditorVersionWithRevision:"] {
            if let value = lineValue(key: key, in: contents) {
                return value.split(whereSeparator: { $0 == " " || $0 == "(" }).first.map(String.init)
            }
        }
        return nil
    }

    public static func godotVersion(contents: String) -> String? {
        guard let features = lineValue(key: "config/features=", in: contents) else { return nil }
        guard let regex = try? NSRegularExpression(pattern: #"\"([0-9]+\.[0-9]+(?:\.[0-9]+)?)\""#),
              let match = regex.firstMatch(in: features, range: NSRange(features.startIndex..., in: features)),
              let range = Range(match.range(at: 1), in: features) else { return nil }
        return String(features[range])
    }

    public static func godotProjectName(contents: String, fallback: String) -> String {
        if let name = lineValue(key: "config/name=", in: contents) {
            var cleaned = name.trimmingCharacters(in: .whitespacesAndNewlines)
            if cleaned.hasPrefix("\""), cleaned.hasSuffix("\""), cleaned.count >= 2 {
                cleaned.removeFirst()
                cleaned.removeLast()
            }
            if !cleaned.isEmpty { return cleaned }
        }
        return fallback
    }

    public static func instructionContent(for session: EngineSession) -> String {
        let version = session.rawVersion.isEmpty ? session.engine.displayName : session.rawVersion
        let shared = """
        # \(session.projectName)

        This project is a \(session.engine.displayName) project (version \(version)) rooted here.
        DeepCodeBridge configured the \(session.engine.displayName) MCP bridge for this workspace.

        ## Agent workflow
        - Use the connected \(session.engine.displayName) MCP tools for editor state, scene hierarchy, assets, and console errors. Do not guess editor state.
        - After changing scenes, nodes, actors, blueprints, or assets, verify the change through MCP and check the editor console for errors.
        - Keep tool payloads compact. Request only the objects or hierarchy needed for the current task.
        - Prefer small, reversible edits and re-read the affected object before making a second change.
        """
        let engineSpecific: String
        switch session.engine {
        case .unity:
            engineSpecific = """
            - Tool groups are dynamic in MCP for Unity: only core tools are visible initially. Use manage_tools to activate animation, UI, VFX, or other groups only when required.
            - Inspect Unity Console errors through MCP after every script or scene edit.
            """
        case .unreal:
            engineSpecific = """
            - Use Unreal MCP tools to inspect actors, blueprints, and assets before editing. Check the editor Output Log for compile or runtime errors after changes.
            - Keep Blueprint and actor queries narrowly scoped to the current level.
            """
        case .godot:
            engineSpecific = """
            - Use Godot MCP tools to inspect the scene tree, scripts, and project settings. Check the editor debugger/output panel for parse or runtime errors.
            - After editing a .tscn or .gd file, reopen the scene through MCP to verify it loads without errors.
            """
        }
        return shared + "\n" + engineSpecific + "\n"
    }

    // MARK: - Scan

    public static func scan() async -> (sessions: [EngineSession], error: String?) {
        let runner = ProcessRunner()
        let environment = ProcessInfo.processInfo.environment
        let ps = await runner.run(
            ProcessLaunch(executable: "/bin/ps", arguments: ["-axo", "pid=,args="], environment: environment),
            timeout: 8
        )
        guard ps.succeeded else {
            return ([], ps.stderr.isEmpty ? "Could not inspect running processes." : ps.stderr)
        }
        let processes = parseProcessList(ps.stdout).filter { $0.engine != nil }
        var sessions: [EngineSession] = []
        var errors: [String] = []
        for process in processes {
            guard let engine = process.engine else { continue }
            do {
                if let session = try await resolve(engine: engine, process: process) {
                    sessions.append(session)
                }
            } catch {
                errors.append(error.localizedDescription)
            }
        }
        var unique: [String: EngineSession] = [:]
        for session in sessions {
            let key = session.engine.rawValue + "::" + session.projectPath
            if unique[key] == nil { unique[key] = session }
        }
        return (
            unique.values.sorted {
                if $0.engine != $1.engine { return $0.engine.rawValue < $1.engine.rawValue }
                return $0.projectName.localizedCaseInsensitiveCompare($1.projectName) == .orderedAscending
            },
            errors.first
        )
    }

    private static func resolve(engine: EngineType, process: EngineProcess) async throws -> EngineSession? {
        let runner = ProcessRunner()
        switch engine {
        case .unity:
            var root = unityProjectRoot(argumentPath: flagValue("-projectPath", in: process.commandLine) ??
                flagValue("-projectpath", in: process.commandLine))
            if root == nil {
                let lsofPaths = await openFilePaths(pid: process.pid, runner: runner)
                root = await unityProjectFromOpenFiles(pid: process.pid, paths: lsofPaths, runner: runner)
            }
            guard let root else { return nil }
            let versionFile = root.appendingPathComponent("ProjectSettings/ProjectVersion.txt")
            let version = (try? String(contentsOf: versionFile, encoding: .utf8)).flatMap(unityVersion) ?? ""
            let binary = editorBinary(from: process.commandLine)
            return EngineSession(
                engine: .unity,
                projectPath: root.path,
                projectName: root.lastPathComponent,
                rawVersion: version,
                editorBinary: binary,
                processID: process.pid
            )
        case .unreal:
            var root = unrealProject(fromArguments: process.commandLine)
            if root == nil {
                let lsofPaths = await openFilePaths(pid: process.pid, runner: runner)
                root = await unrealProjectFromOpenFiles(paths: lsofPaths)
            }
            guard let root else { return nil }
            let uproject = firstUProject(in: root) ?? root.appendingPathComponent(root.lastPathComponent + ".uproject")
            let json = (try? String(contentsOf: uproject, encoding: .utf8)).flatMap { try? JSONValue.parse($0) }
            let version = json?["EngineAssociation"]?.stringValue ?? ""
            return EngineSession(
                engine: .unreal,
                projectPath: root.path,
                projectName: root.lastPathComponent,
                rawVersion: version.isEmpty ? "Engine association not set" : version,
                editorBinary: editorBinary(from: process.commandLine),
                processID: process.pid
            )
        case .godot:
            var root = godotProjectFromArguments(process.commandLine)
            if root == nil {
                let lsofPaths = await openFilePaths(pid: process.pid, runner: runner)
                root = await godotProjectFromOpenFiles(paths: lsofPaths)
            }
            guard let root else { return nil }
            let projectFile = root.appendingPathComponent("project.godot")
            let contents = (try? String(contentsOf: projectFile, encoding: .utf8)) ?? ""
            let version = godotVersion(contents: contents) ?? ""
            let name = godotProjectName(contents: contents, fallback: root.lastPathComponent)
            var binary = editorBinary(from: process.commandLine)
            if binary == nil {
                binary = await godotBinary(runner: runner)
            }
            return EngineSession(
                engine: .godot,
                projectPath: root.path,
                projectName: name,
                rawVersion: version,
                editorBinary: binary,
                processID: process.pid
            )
        }
    }

    private static func openFilePaths(pid: Int32, runner: ProcessRunner) async -> [String] {
        let result = await runner.run(
            ProcessLaunch(
                executable: "/usr/sbin/lsof",
                arguments: ["-p", String(pid), "-Fn"],
                environment: ProcessInfo.processInfo.environment
            ),
            timeout: 6
        )
        guard result.succeeded else { return [] }
        return result.stdout.split(separator: "\n").compactMap { line in
            let value = String(line)
            guard value.hasPrefix("n"), value.count > 1 else { return nil }
            return String(value.dropFirst())
        }
    }

    private static func unityProjectFromOpenFiles(pid: Int32, paths: [String], runner: ProcessRunner) async -> URL? {
        for path in paths where path.hasSuffix("EditorInstance.json") {
            if let root = unityEditorInstanceProject(path: path, pid: pid) { return root }
        }
        for path in paths {
            if let root = ancestor(withMarker: "ProjectSettings/ProjectVersion.txt", from: path) {
                return root
            }
        }
        let homes = [
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Unity/EditorInstance.json"),
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Unity/EditorInstance.json")
        ]
        for file in homes {
            if let root = unityEditorInstanceProject(path: file.path, pid: pid) { return root }
        }
        return nil
    }

    private static func unityEditorInstanceProject(path: String, pid: Int32) -> URL? {
        guard let data = FileManager.default.contents(atPath: path),
              let object = try? JSONValue.decode(data),
              object.objectValue != nil else { return nil }
        if let processID = object["process_id"]?.intValue, processID != Int(pid) { return nil }
        if let processID = object["processId"]?.intValue, processID != Int(pid) { return nil }
        let candidates = [
            object["project_path"]?.stringValue,
            object["projectPath"]?.stringValue,
            object["ProjectPath"]?.stringValue
        ]
        for candidate in candidates.compactMap({ $0 }) {
            if let root = unityProjectRoot(argumentPath: candidate) { return root }
        }
        return nil
    }

    private static func unrealProjectFromOpenFiles(paths: [String]) async -> URL? {
        for path in paths where path.lowercased().hasSuffix(".uproject") {
            if let root = unrealProjectRoot(path: path) { return root }
        }
        return nil
    }

    private static func godotProjectFromOpenFiles(paths: [String]) async -> URL? {
        for path in paths where path.hasSuffix("project.godot") {
            if let root = godotProjectRoot(argumentPath: path) { return root }
        }
        return nil
    }

    private static func godotBinary(runner: ProcessRunner) async -> String? {
        let app = "/Applications/Godot.app/Contents/MacOS/Godot"
        if FileManager.default.isExecutableFile(atPath: app) { return app }
        let result = await runner.run(
            ProcessLaunch(
                executable: "/usr/bin/mdfind",
                arguments: ["kMDItemCFBundleIdentifier == 'org.godotengine.godot'"],
                environment: ProcessInfo.processInfo.environment
            ),
            timeout: 6
        )
        guard result.succeeded else { return nil }
        for line in result.stdout.split(separator: "\n") {
            let path = String(line).trimmingCharacters(in: .whitespaces)
            guard path.hasSuffix(".app") else { continue }
            let binary = path + "/Contents/MacOS/Godot"
            if FileManager.default.isExecutableFile(atPath: binary) { return binary }
        }
        return nil
    }

    private static func editorBinary(from commandLine: String) -> String? {
        let quoted = #"^"([^"]+)""#
        if let regex = try? NSRegularExpression(pattern: quoted),
           let match = regex.firstMatch(in: commandLine, range: NSRange(commandLine.startIndex..., in: commandLine)),
           let range = Range(match.range(at: 1), in: commandLine) {
            return String(commandLine[range])
        }
        guard let first = commandLine.split(whereSeparator: { $0 == " " || $0 == "\t" }).first else {
            return nil
        }
        let path = String(first)
        if path.hasPrefix("/") || path.hasPrefix("~") {
            return NSString(string: path).expandingTildeInPath
        }
        return nil
    }

    private static func ancestor(withMarker marker: String, from filePath: String) -> URL? {
        var url = URL(fileURLWithPath: filePath).deletingLastPathComponent()
        for _ in 0..<6 {
            if FileManager.default.fileExists(atPath: url.appendingPathComponent(marker).path) {
                return url
            }
            let parent = url.deletingLastPathComponent()
            if parent.path == url.path { break }
            url = parent
        }
        return nil
    }

    public static func firstUProject(in directory: URL) -> URL? {
        let contents = (try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        )) ?? []
        return contents
            .filter { $0.pathExtension.lowercased() == "uproject" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .first
    }

    private static func isUnityProject(_ url: URL) -> Bool {
        FileManager.default.fileExists(
            atPath: url.appendingPathComponent("ProjectSettings/ProjectVersion.txt").path
        )
    }

    private static func lineValue(key: String, in contents: String) -> String? {
        for line in contents.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix(key) else { continue }
            let value = trimmed.dropFirst(key.count).trimmingCharacters(in: .whitespaces)
            if !value.isEmpty { return value }
        }
        return nil
    }

    private static func expand(_ path: String) -> URL {
        URL(fileURLWithPath: NSString(string: path).expandingTildeInPath).standardizedFileURL
    }
}

@MainActor
@Observable
public final class EngineWatcher {
    public private(set) var sessions: [EngineSession] = []
    public private(set) var isScanning = false
    public private(set) var isRunning = false
    public private(set) var lastError: String?

    /// Called whenever the active session list changes. AppState uses this to
    /// run one-time setup for newly opened projects.
    public var onChange: (@MainActor ([EngineSession]) -> Void)?

    private var observers: [any NSObjectProtocol] = []
    private var pollTask: Task<Void, Never>?
    private var refreshQueued = false

    public init() {}

    public func start() {
        guard !isRunning else { return }
        isRunning = true
        registerWorkspaceObservers()
        Task { await self.refresh() }
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                // Launch/terminate notifications catch most transitions. Poll
                // quickly only while a project is active, and fall back to a
                // slower safety net when the app is idle.
                let interval: Duration = (self?.sessions.isEmpty == false)
                    ? .seconds(3)
                    : .seconds(12)
                try? await Task.sleep(for: interval)
                guard !Task.isCancelled else { break }
                await self?.refresh()
            }
        }
    }

    public func stop() {
        isRunning = false
        pollTask?.cancel()
        pollTask = nil
        for observer in observers {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
        observers.removeAll()
    }

    public func refresh() async {
        if isScanning {
            refreshQueued = true
            return
        }
        isScanning = true
        let result = await Task.detached(priority: .utility) {
            await EngineDetector.scan()
        }.value
        isScanning = false
        let old = sessions
        sessions = result.sessions
        lastError = result.error
        if old != sessions {
            onChange?(sessions)
        }
        if refreshQueued {
            refreshQueued = false
            await refresh()
        }
    }

    private func registerWorkspaceObservers() {
        let names: [Notification.Name] = [
            NSWorkspace.didLaunchApplicationNotification,
            NSWorkspace.didActivateApplicationNotification,
            NSWorkspace.didTerminateApplicationNotification
        ]
        for name in names {
            let token = NSWorkspace.shared.notificationCenter.addObserver(
                forName: name,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    await self?.refresh()
                }
            }
            observers.append(token)
        }
    }
}
