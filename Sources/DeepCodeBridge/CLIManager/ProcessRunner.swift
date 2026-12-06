import Foundation

public struct ProcessLaunch: Sendable {
    public var executable: String
    public var arguments: [String]
    public var environment: [String: String]
    public var currentDirectory: String?

    public init(
        executable: String,
        arguments: [String],
        environment: [String: String] = [:],
        currentDirectory: String? = nil
    ) {
        self.executable = executable
        self.arguments = arguments
        self.environment = environment
        self.currentDirectory = currentDirectory
    }

    /// Runs a command through the user's login shell so Homebrew, npm, Bun and
    /// pyenv paths match what they see in Terminal.
    public static func shell(_ command: String) -> ProcessLaunch {
        var environment = ProcessInfo.processInfo.environment
        environment["NO_COLOR"] = "1"
        environment["TERM"] = "dumb"
        environment["CI"] = "1"
        environment["npm_config_yes"] = "true"
        environment["HOMEBREW_NO_AUTO_UPDATE"] = "1"
        return ProcessLaunch(executable: "/bin/zsh", arguments: ["-lc", command], environment: environment)
    }
}

public struct ProcessResult: Sendable {
    public let status: Int32
    public let stdout: String
    public let stderr: String
    public let timedOut: Bool
    public let launchError: String?
    public let durationSeconds: Double

    public init(
        status: Int32,
        stdout: String,
        stderr: String,
        timedOut: Bool = false,
        launchError: String? = nil,
        durationSeconds: Double = 0
    ) {
        self.status = status
        self.stdout = stdout
        self.stderr = stderr
        self.timedOut = timedOut
        self.launchError = launchError
        self.durationSeconds = durationSeconds
    }

    public var succeeded: Bool { launchError == nil && !timedOut && status == 0 }
    public var combinedOutput: String {
        [stdout, stderr].filter { !$0.isEmpty }.joined(separator: "\n")
    }

    public var summary: String {
        if let launchError { return launchError }
        if timedOut { return "Timed out after \(Int(durationSeconds))s." }
        return succeeded ? "Completed successfully." : "Exited with code \(status)."
    }
}

/// Spawns processes with live output. Installs can produce megabytes of output,
/// so output is streamed as it arrives instead of buffered until exit.
public final class ProcessRunner: @unchecked Sendable {
    public init() {}

    public func run(
        _ launch: ProcessLaunch,
        timeout: TimeInterval = 90,
        onOutput: (@Sendable (String) -> Void)? = nil
    ) async -> ProcessResult {
        let started = Date()
        let box = ProcessBox(launch: launch, onOutput: onOutput, started: started)
        return await withCheckedContinuation { continuation in
            box.continuation = continuation
            box.launch(timeout: timeout)
        }
    }

    public func runShell(
        _ command: String,
        timeout: TimeInterval = 90,
        onOutput: (@Sendable (String) -> Void)? = nil
    ) async -> ProcessResult {
        await run(.shell(command), timeout: timeout, onOutput: onOutput)
    }
}

private final class ProcessBox: @unchecked Sendable {
    private let launch: ProcessLaunch
    private let onOutput: (@Sendable (String) -> Void)?
    private let started: Date
    private let lock = NSLock()
    private let process = Process()
    private let stdoutPipe = Pipe()
    private let stderrPipe = Pipe()
    private var stdoutData = Data()
    private var stderrData = Data()
    private var timedOut = false
    private var finished = false
    var continuation: CheckedContinuation<ProcessResult, Never>?

    init(launch: ProcessLaunch, onOutput: (@Sendable (String) -> Void)?, started: Date) {
        self.launch = launch
        self.onOutput = onOutput
        self.started = started
    }

    func launch(timeout: TimeInterval) {
        process.executableURL = URL(fileURLWithPath: launch.executable)
        process.arguments = launch.arguments
        var environment = ProcessInfo.processInfo.environment
        for (key, value) in launch.environment { environment[key] = value }
        process.environment = environment
        if let directory = launch.currentDirectory {
            process.currentDirectoryURL = URL(fileURLWithPath: directory)
        }
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe
        process.standardInput = FileHandle.nullDevice

        installReader(stdoutPipe.fileHandleForReading, isStdout: true)
        installReader(stderrPipe.fileHandleForReading, isStdout: false)

        process.terminationHandler = { [weak self] process in
            self?.finish(status: process.terminationStatus)
        }

        do {
            try process.run()
        } catch {
            finishLaunchError(error.localizedDescription)
            return
        }

        if timeout > 0 {
            let deadline = DispatchTime.now() + timeout
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: deadline) { [weak self] in
                guard let self else { return }
                self.lock.lock()
                let alreadyDone = self.finished
                if !alreadyDone { self.timedOut = true }
                self.lock.unlock()
                guard !alreadyDone else { return }
                self.process.terminate()
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 2) { [weak self] in
                    guard let self else { return }
                    self.lock.lock()
                    let done = self.finished
                    self.lock.unlock()
                    if !done, self.process.isRunning {
                        kill(self.process.processIdentifier, SIGKILL)
                    }
                }
            }
        }
    }

    private func installReader(_ handle: FileHandle, isStdout: Bool) {
        handle.readabilityHandler = { [weak self] handle in
            guard let self else { return }
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                return
            }
            self.append(data, isStdout: isStdout)
            self.onOutput?(Self.clean(String(decoding: data, as: UTF8.self)))
        }
    }

    private func append(_ data: Data, isStdout: Bool) {
        lock.lock()
        if isStdout { stdoutData.append(data) } else { stderrData.append(data) }
        lock.unlock()
    }

    private func drain(_ handle: FileHandle, isStdout: Bool) {
        handle.readabilityHandler = nil
        let remainder = handle.readDataToEndOfFile()
        if !remainder.isEmpty {
            append(remainder, isStdout: isStdout)
            onOutput?(Self.clean(String(decoding: remainder, as: UTF8.self)))
        }
    }

    private func finish(status: Int32) {
        lock.lock()
        if finished {
            lock.unlock()
            return
        }
        finished = true
        let wasTimedOut = timedOut
        lock.unlock()

        drain(stdoutPipe.fileHandleForReading, isStdout: true)
        drain(stderrPipe.fileHandleForReading, isStdout: false)

        lock.lock()
        let stdout = String(decoding: stdoutData, as: UTF8.self)
        let stderr = String(decoding: stderrData, as: UTF8.self)
        let continuation = self.continuation
        self.continuation = nil
        lock.unlock()

        let result = ProcessResult(
            status: status,
            stdout: Self.clean(stdout),
            stderr: Self.clean(stderr),
            timedOut: wasTimedOut,
            durationSeconds: Date().timeIntervalSince(started)
        )
        continuation?.resume(returning: result)
    }

    private func finishLaunchError(_ message: String) {
        lock.lock()
        if finished {
            lock.unlock()
            return
        }
        finished = true
        let continuation = self.continuation
        self.continuation = nil
        lock.unlock()
        let result = ProcessResult(
            status: -1,
            stdout: "",
            stderr: message,
            launchError: message,
            durationSeconds: Date().timeIntervalSince(started)
        )
        continuation?.resume(returning: result)
    }

    private static func clean(_ text: String) -> String {
        // Strip ANSI escape sequences and collapse carriage-return progress bars.
        var result = text.replacingOccurrences(
            of: "\u{001B}\\[[0-9;?]*[ -/]*[@-~]",
            with: "",
            options: .regularExpression
        )
        result = result.replacingOccurrences(of: "\r\n", with: "\n")
        if result.contains("\r") {
            result = result.components(separatedBy: "\n").map { line in
                line.components(separatedBy: "\r").last ?? line
            }.joined(separator: "\n")
        }
        return result
    }
}
