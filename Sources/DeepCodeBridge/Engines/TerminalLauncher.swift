import AppKit
import Foundation
import Observation
import SwiftUI

/// Launches an interactive coding-agent session in the user's preferred
/// terminal. Terminal.app is opened through LaunchServices, iTerm2 through
/// AppleScript, and Ghostty through its application bundle. The built-in console
/// is a real PTY session rendered in an AppKit window so it works without
/// installing another terminal, although full-screen TUI rendering is
/// intentionally minimal.
@MainActor
public final class TerminalLauncher {
    private var consoleWindows: [ConsoleWindowController] = []
    private var consoles: [BuiltInConsoleSession] = []

    public init() {}

    public func launch(_ request: EngineLaunchRequest) async throws -> EngineLaunchResult {
        let script = try writeLaunchScript(for: request)
        var terminal = request.terminal
        var warning: String?
        var usedFallback = false
        if terminal != .builtIn, !terminal.isInstalled {
            warning = "\(terminal.displayName) is not installed. Opened Terminal.app instead."
            terminal = .terminal
            usedFallback = true
        }
        switch terminal {
        case .terminal:
            try await openTerminal(scriptPath: script.path)
        case .iterm:
            do {
                try await runAppleScript(iTermScript(scriptPath: script.path))
            } catch {
                warning = "iTerm2 could not open the session (\(error.localizedDescription)). Opened Terminal.app instead."
                terminal = .terminal
                usedFallback = true
                try await openTerminal(scriptPath: script.path)
            }
        case .ghostty:
            do {
                try openGhostty(scriptPath: script.path, projectPath: request.session.projectPath)
            } catch {
                warning = "Ghostty could not open the session (\(error.localizedDescription)). Opened Terminal.app instead."
                terminal = .terminal
                usedFallback = true
                try await openTerminal(scriptPath: script.path)
            }
        case .builtIn:
            openBuiltInConsole(request: request, script: script)
        }
        return EngineLaunchResult(
            terminal: terminal,
            usedFallbackTerminal: usedFallback,
            scriptPath: script.path,
            warning: warning
        )
    }

    public func stopAll() {
        for console in consoles { console.stop() }
        consoles.removeAll()
        consoleWindows.removeAll()
    }

    public nonisolated static func scriptContent(for request: EngineLaunchRequest) -> String {
        let env = [
            ("ANTHROPIC_BASE_URL", "http://127.0.0.1:\(request.port)"),
            ("ANTHROPIC_API_KEY", "deepcode-bridge"),
            ("ANTHROPIC_AUTH_TOKEN", "deepcode-bridge"),
            ("ANTHROPIC_MODEL", request.model),
            ("OPENAI_BASE_URL", "http://127.0.0.1:\(request.port)/v1"),
            ("OPENAI_API_KEY", "deepcode-bridge")
        ]
        var lines = [
            "#!/bin/zsh",
            "setopt NO_BEEP",
            "cd -- \(ShellQuote.single(projectPath: request.session.projectPath)) || exit 1"
        ]
        for (key, value) in env {
            lines.append("export \(key)=\(ShellQuote.single(projectPath: value))")
        }
        lines.append("printf '\\033[2J\\033[H'")
        lines.append("printf '\\033[1mDeepCodeBridge\\033[0m · %s · %s\\n' \(ShellQuote.single(projectPath: request.session.engine.displayName)) \(ShellQuote.single(projectPath: request.session.projectName))")
        lines.append("printf 'Model: %s · API: %s\\n\\n' \(ShellQuote.single(projectPath: request.model)) \(ShellQuote.single(projectPath: "http://127.0.0.1:\(request.port)"))")
        lines.append("exec \(request.cli.executable)")
        return lines.joined(separator: "\n") + "\n"
    }

    private func writeLaunchScript(for request: EngineLaunchRequest) throws -> URL {
        let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("DeepCodeBridge/Engine/Launch", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let name = "deepcode-\(request.session.engine.rawValue)-\(Int(Date().timeIntervalSince1970))-\(UUID().uuidString.prefix(6)).command"
        let url = directory.appendingPathComponent(name)
        try Self.scriptContent(for: request).write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
        pruneLaunchScripts(in: directory, keeping: 30)
        return url
    }

    private func pruneLaunchScripts(in directory: URL, keeping: Int) {
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return }
        let sorted = files.sorted {
            let a = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let b = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return a > b
        }
        for old in sorted.dropFirst(keeping) { try? FileManager.default.removeItem(at: old) }
    }

    private func runAppleScript(_ source: String) async throws {
        let result = await ProcessRunner().run(
            ProcessLaunch(
                executable: "/usr/bin/osascript",
                arguments: ["-e", source],
                environment: ProcessInfo.processInfo.environment
            ),
            timeout: 20
        )
        guard result.succeeded else {
            throw EngineError.processFailed(result.stderr.isEmpty ? "Terminal automation failed." : result.stderr)
        }
    }

    /// LaunchServices opens the executable .command file in Terminal without
    /// requiring Automation consent. The script itself changes directory and
    /// exports the bridge environment before exec'ing the selected CLI.
    private func openTerminal(scriptPath: String) async throws {
        let result = await ProcessRunner().run(
            ProcessLaunch(
                executable: "/usr/bin/open",
                arguments: ["-a", "Terminal", scriptPath],
                environment: ProcessInfo.processInfo.environment
            ),
            timeout: 20
        )
        guard result.succeeded else {
            throw EngineError.processFailed(result.stderr.isEmpty ? "Terminal could not open the session." : result.stderr)
        }
    }

    private func iTermScript(scriptPath: String) -> String {
        let command = "/bin/zsh -l \(ShellQuote.single(projectPath: scriptPath))"
        return """
        tell application "iTerm"
            activate
            create window with default profile command "\(appleScriptEscape(command))"
        end tell
        """
    }

    private func openGhostty(scriptPath: String, projectPath: String) throws {
        let executable = "/Applications/Ghostty.app/Contents/MacOS/ghostty"
        guard FileManager.default.isExecutableFile(atPath: executable) else {
            throw EngineError.terminalUnavailable(.ghostty)
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = [
            "--working-directory=\(projectPath)",
            "-e", "/bin/zsh", "-l", scriptPath
        ]
        process.environment = ProcessInfo.processInfo.environment
        try process.run()
    }

    private func appleScriptEscape(_ value: String) -> String {
        value.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }

    private func openBuiltInConsole(request: EngineLaunchRequest, script: URL) {
        let console = BuiltInConsoleSession(request: request, scriptURL: script)
        consoles.append(console)
        let controller = ConsoleWindowController(console: console) { [weak self] in
            self?.discardConsole(console)
        }
        consoleWindows.append(controller)
        controller.showWindow(nil)
    }

    private func discardConsole(_ console: BuiltInConsoleSession) {
        console.stop()
        consoles.removeAll { $0 === console }
        consoleWindows.removeAll { $0.console === console }
    }
}

@MainActor
@Observable
public final class BuiltInConsoleSession: Identifiable {
    public let id = UUID()
    public let request: EngineLaunchRequest
    public private(set) var output = ""
    public private(set) var isRunning = false

    private let scriptURL: URL
    private let process = Process()
    private let inputPipe = Pipe()
    private let outputPipe = Pipe()
    private let errorPipe = Pipe()
    private var rawOutput = ""

    public init(request: EngineLaunchRequest, scriptURL: URL) {
        self.request = request
        self.scriptURL = scriptURL
        start()
    }

    public var title: String {
        "\(request.session.projectName) · \(request.cli.displayName)"
    }

    private func start() {
        process.executableURL = URL(fileURLWithPath: "/usr/bin/script")
        process.arguments = ["-q", "/dev/null", "/bin/zsh", "-l", scriptURL.path]
        process.currentDirectoryURL = request.session.projectURL
        var environment = ProcessInfo.processInfo.environment
        environment["TERM"] = "xterm-256color"
        environment["NO_COLOR"] = "1"
        process.environment = environment
        process.standardInput = inputPipe
        process.standardOutput = outputPipe
        process.standardError = errorPipe
        outputPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else { return }
            Task { @MainActor [weak self] in
                self?.append(data)
            }
        }
        errorPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else { return }
            Task { @MainActor [weak self] in
                self?.append(data)
            }
        }
        process.terminationHandler = { [weak self] process in
            Task { @MainActor [weak self] in
                self?.finish(status: process.terminationStatus)
            }
        }
        do {
            try process.run()
            isRunning = true
            append(Data("[DeepCodeBridge] Starting \(request.cli.displayName) in \(request.session.projectName)\n\n".utf8))
        } catch {
            append(Data("[DeepCodeBridge] Could not start console: \(error.localizedDescription)\n".utf8))
        }
    }

    public func send(_ command: String) {
        guard isRunning else { return }
        let text = command + "\n"
        inputPipe.fileHandleForWriting.write(Data(text.utf8))
    }

    public func sendInterrupt() {
        guard isRunning else { return }
        inputPipe.fileHandleForWriting.write(Data([0x03]))
    }

    public func stop() {
        outputPipe.fileHandleForReading.readabilityHandler = nil
        errorPipe.fileHandleForReading.readabilityHandler = nil
        if process.isRunning { process.terminate() }
        isRunning = false
    }

    private func append(_ data: Data) {
        rawOutput += String(decoding: data, as: UTF8.self)
        if rawOutput.utf8.count > 300_000 {
            rawOutput = String(rawOutput.suffix(220_000))
        }
        output = TerminalOutputSanitizer.sanitize(rawOutput)
    }

    private func finish(status: Int32) {
        isRunning = false
        append(Data("\n[DeepCodeBridge] Session ended with status \(status).\n".utf8))
    }
}

public enum TerminalOutputSanitizer {
    private static let csi = try? NSRegularExpression(pattern: #"\x{001B}\[[0-9;?]*[ -/]*[@-~]"#)
    private static let osc = try? NSRegularExpression(pattern: #"\x{001B}\][^\x{0007}]*(?:\x{0007}|\x{001B}\\)"#)

    public static func sanitize(_ input: String) -> String {
        var value = input
        if let csi {
            let full = NSRange(value.startIndex..., in: value)
            value = csi.stringByReplacingMatches(in: value, range: full, withTemplate: "")
        }
        if let osc {
            let full = NSRange(value.startIndex..., in: value)
            value = osc.stringByReplacingMatches(in: value, range: full, withTemplate: "")
        }
        value = value.replacingOccurrences(of: "\u{0008}", with: "")
        value = value.replacingOccurrences(of: "\r\n", with: "\n")
        if value.contains("\r") {
            value = value.components(separatedBy: "\n").map { line in
                line.components(separatedBy: "\r").last ?? line
            }.joined(separator: "\n")
        }
        return value
    }
}

private final class ConsoleWindowController: NSWindowController, NSWindowDelegate {
    let console: BuiltInConsoleSession
    private let onClose: @MainActor () -> Void

    @MainActor
    init(console: BuiltInConsoleSession, onClose: @escaping @MainActor () -> Void) {
        self.console = console
        self.onClose = onClose
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 920, height: 620),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = console.title
        window.titlebarAppearsTransparent = true
        window.backgroundColor = NSColor(red: 0.05, green: 0.05, blue: 0.06, alpha: 1)
        window.minSize = NSSize(width: 620, height: 380)
        window.contentView = NSHostingView(rootView: EngineConsoleView(console: console))
        window.center()
        super.init(window: window)
        window.delegate = self
    }

    required init?(coder: NSCoder) { nil }

    @MainActor
    override func showWindow(_ sender: Any?) {
        super.showWindow(sender)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillClose(_ notification: Notification) {
        onClose()
    }
}

public struct EngineConsoleView: View {
    @Bindable var console: BuiltInConsoleSession
    @State private var command = ""

    public init(console: BuiltInConsoleSession) {
        self.console = console
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: console.request.session.engine.symbolName)
                    .foregroundStyle(Theme.textSecondary)
                Text(console.title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                Badge(console.isRunning ? "LIVE" : "ENDED", tint: console.isRunning ? Theme.positive : Theme.textTertiary)
                Spacer()
                Text(console.request.terminal.displayName)
                    .monoText(8.5)
                    .foregroundStyle(Theme.textTertiary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            DividerLine()
            ScrollViewReader { proxy in
                ScrollView {
                    Text(console.output.isEmpty ? "Starting session…" : console.output)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(Theme.textPrimary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                        .id("console-bottom")
                }
                .onChange(of: console.output) { _, _ in
                    proxy.scrollTo("console-bottom", anchor: .bottom)
                }
            }
            .background(Theme.background)
            DividerLine()
            HStack(spacing: 8) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(Theme.textTertiary)
                TextField("Type input for the agent…", text: $command)
                    .textFieldStyle(.plain)
                    .monoText(10.5)
                    .onSubmit(send)
                Button("Ctrl-C", action: console.sendInterrupt)
                    .buttonStyle(SecondaryActionButtonStyle())
                    .help("Send an interrupt to the process")
                Button("Send", action: send)
                    .buttonStyle(SecondaryActionButtonStyle())
                    .disabled(!console.isRunning)
            }
            .padding(10)
        }
        .background(Theme.background)
        .preferredColorScheme(.dark)
    }

    private func send() {
        let trimmed = command
        guard !trimmed.isEmpty else { return }
        console.send(trimmed)
        command = ""
    }
}
