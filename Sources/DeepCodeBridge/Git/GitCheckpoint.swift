import Foundation
import Observation

public struct GitCheckpoint: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    public let repositoryPath: String
    public let projectName: String
    public let commit: String
    public let parent: String?
    public let ref: String
    public let createdAt: Date
    public let reason: String
    public let fileCount: Int
    public let automatic: Bool

    public init(
        id: UUID = UUID(),
        repositoryPath: String,
        projectName: String,
        commit: String,
        parent: String?,
        ref: String,
        createdAt: Date = Date(),
        reason: String,
        fileCount: Int,
        automatic: Bool
    ) {
        self.id = id
        self.repositoryPath = repositoryPath
        self.projectName = projectName
        self.commit = commit
        self.parent = parent
        self.ref = ref
        self.createdAt = createdAt
        self.reason = reason
        self.fileCount = fileCount
        self.automatic = automatic
    }

    public var shortCommit: String { String(commit.prefix(8)) }
}

public struct GitRollbackReport: Sendable {
    public let checkpoint: GitCheckpoint
    public let safetyCheckpoint: GitCheckpoint?
    public let untrackedFiles: [String]

    public var message: String {
        if untrackedFiles.isEmpty {
            return "Restored \(checkpoint.fileCount) files from \(checkpoint.shortCommit)."
        }
        return "Restored tracked files from \(checkpoint.shortCommit). \(untrackedFiles.count) newer untracked file(s) were preserved."
    }
}

public enum GitCheckpointError: Error, LocalizedError, Sendable {
    case notRepository(String)
    case commandFailed(String)
    case noSnapshot

    public var errorDescription: String? {
        switch self {
        case .notRepository(let path):
            return "\(path) is not inside a Git repository. Initialize Git to enable AI checkpoints."
        case .commandFailed(let message):
            return message
        case .noSnapshot:
            return "The checkpoint could not be created."
        }
    }
}

/// Snapshots the whole worktree through a temporary index, leaving the user's
/// real staging area untouched. Checkpoints are ordinary Git commits pinned by
/// refs/deepcodebridge, so Git reaches them and they survive normal GC.
public actor GitCheckpointService {
    public static let shared = GitCheckpointService()
    private let runner = ProcessRunner()

    public init() {}

    public func repositoryRoot(for path: String) async -> String? {
        let expanded = (path as NSString).expandingTildeInPath
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: expanded, isDirectory: &isDirectory), isDirectory.boolValue else {
            return nil
        }
        let result = await git(["rev-parse", "--show-toplevel"], at: expanded)
        guard result.succeeded else { return nil }
        let root = result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        return root.isEmpty ? nil : root
    }

    public func create(
        repositoryPath: String,
        reason: String,
        automatic: Bool = true
    ) async throws -> GitCheckpoint {
        guard let root = await repositoryRoot(for: repositoryPath) else {
            throw GitCheckpointError.notRepository(repositoryPath)
        }
        let id = UUID()
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let tempIndex = NSTemporaryDirectory() + "deepcodebridge-index-\(id.uuidString)"
        defer {
            try? FileManager.default.removeItem(atPath: tempIndex)
            try? FileManager.default.removeItem(atPath: tempIndex + ".lock")
        }
        let identity = [
            "GIT_INDEX_FILE": tempIndex,
            "GIT_AUTHOR_NAME": "DeepCodeBridge",
            "GIT_AUTHOR_EMAIL": "checkpoints@deepcodebridge.local",
            "GIT_COMMITTER_NAME": "DeepCodeBridge",
            "GIT_COMMITTER_EMAIL": "checkpoints@deepcodebridge.local",
            "GIT_TERMINAL_PROMPT": "0"
        ]

        let add = await git(["add", "-A", "--", "."], at: root, environment: identity)
        guard add.succeeded else {
            throw GitCheckpointError.commandFailed("Git could not index the worktree: \(add.combinedOutput.trimmingCharacters(in: .whitespacesAndNewlines))")
        }
        let writeTree = await git(["write-tree"], at: root, environment: identity)
        guard writeTree.succeeded else {
            throw GitCheckpointError.commandFailed("Git could not write the snapshot tree: \(writeTree.combinedOutput)")
        }
        let tree = writeTree.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !tree.isEmpty else { throw GitCheckpointError.noSnapshot }

        let head = await git(["rev-parse", "HEAD"], at: root)
        let parent = head.succeeded ? head.stdout.trimmingCharacters(in: .whitespacesAndNewlines) : nil
        var arguments = ["commit-tree", tree]
        if let parent, !parent.isEmpty { arguments += ["-p", parent] }
        arguments += ["-m", "DeepCodeBridge checkpoint: \(reason)"]
        let commitResult = await git(arguments, at: root, environment: identity)
        guard commitResult.succeeded else {
            throw GitCheckpointError.commandFailed("Git could not create the checkpoint: \(commitResult.combinedOutput)")
        }
        let commit = commitResult.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !commit.isEmpty else { throw GitCheckpointError.noSnapshot }

        let ref = "refs/deepcodebridge/checkpoints/\(stamp)-\(id.uuidString.prefix(8))"
        let updateRef = await git(["update-ref", ref, commit], at: root)
        guard updateRef.succeeded else {
            throw GitCheckpointError.commandFailed("Git could not pin the checkpoint: \(updateRef.combinedOutput)")
        }

        let listing = await git(["ls-tree", "-r", "--name-only", commit], at: root)
        let fileCount = listing.stdout.split(separator: "\n", omittingEmptySubsequences: true).count
        return GitCheckpoint(
            id: id,
            repositoryPath: root,
            projectName: URL(fileURLWithPath: root).lastPathComponent,
            commit: commit,
            parent: parent,
            ref: ref,
            reason: reason,
            fileCount: fileCount,
            automatic: automatic
        )
    }

    public func rollback(_ checkpoint: GitCheckpoint) async throws -> GitRollbackReport {
        guard let root = await repositoryRoot(for: checkpoint.repositoryPath) else {
            throw GitCheckpointError.notRepository(checkpoint.repositoryPath)
        }
        // Capture the current state first so Rollback itself is reversible.
        let safety = try? await create(
            repositoryPath: root,
            reason: "Safety snapshot before rollback to \(checkpoint.shortCommit)",
            automatic: false
        )
        let verify = await git(["cat-file", "-e", checkpoint.commit + "^{commit}"], at: root)
        guard verify.succeeded else {
            throw GitCheckpointError.commandFailed("Checkpoint \(checkpoint.shortCommit) is no longer in this repository.")
        }
        let restore = await git(
            ["restore", "--source", checkpoint.commit, "--worktree", "--", "."],
            at: root
        )
        guard restore.succeeded else {
            throw GitCheckpointError.commandFailed(
                "Git could not restore the checkpoint: \(restore.combinedOutput.trimmingCharacters(in: .whitespacesAndNewlines))"
            )
        }
        let untracked = await git(["ls-files", "--others", "--exclude-standard"], at: root)
        let files = untracked.stdout
            .split(separator: "\n", omittingEmptySubsequences: true)
            .map(String.init)
        return GitRollbackReport(checkpoint: checkpoint, safetyCheckpoint: safety, untrackedFiles: files)
    }

    private func git(
        _ arguments: [String],
        at directory: String,
        environment: [String: String] = [:]
    ) async -> ProcessResult {
        var merged = ProcessInfo.processInfo.environment
        for (key, value) in environment { merged[key] = value }
        merged["NO_COLOR"] = "1"
        merged["TERM"] = "dumb"
        let launch = ProcessLaunch(
            executable: "/usr/bin/git",
            arguments: arguments,
            environment: merged,
            currentDirectory: directory
        )
        return await runner.run(launch, timeout: 60)
    }
}

@MainActor
@Observable
public final class GitCheckpointStore {
    public private(set) var checkpoints: [GitCheckpoint] = []
    public private(set) var isCreating = false
    public private(set) var isRollingBack = false
    public var lastError: String?

    private let defaultsKey = "DeepCodeBridge.git.checkpoints.v1"
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        load()
    }

    public func latest(for projectPath: String) -> GitCheckpoint? {
        let root = (projectPath as NSString).expandingTildeInPath
        return checkpoints.first { root.hasPrefix($0.repositoryPath) || $0.repositoryPath == root }
    }

    @discardableResult
    public func checkpoint(
        projectPath: String,
        reason: String,
        automatic: Bool = false
    ) async -> GitCheckpoint? {
        guard !isCreating else { return nil }
        isCreating = true
        defer { isCreating = false }
        do {
            let checkpoint = try await GitCheckpointService.shared.create(
                repositoryPath: projectPath,
                reason: reason,
                automatic: automatic
            )
            checkpoints.insert(checkpoint, at: 0)
            checkpoints = Array(checkpoints.prefix(12))
            persist()
            lastError = nil
            return checkpoint
        } catch {
            lastError = error.localizedDescription
            return nil
        }
    }

    public func rollback(_ checkpoint: GitCheckpoint) async -> GitRollbackReport? {
        guard !isRollingBack else { return nil }
        isRollingBack = true
        defer { isRollingBack = false }
        do {
            let report = try await GitCheckpointService.shared.rollback(checkpoint)
            if let safety = report.safetyCheckpoint {
                checkpoints.insert(safety, at: 0)
                checkpoints = Array(checkpoints.prefix(12))
                persist()
            }
            lastError = nil
            return report
        } catch {
            lastError = error.localizedDescription
            return nil
        }
    }

    public func reload() {
        load()
    }

    private func load() {
        guard let data = defaults.data(forKey: defaultsKey),
              let decoded = try? JSONDecoder().decode([GitCheckpoint].self, from: data) else {
            return
        }
        checkpoints = decoded
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(checkpoints) {
            defaults.set(data, forKey: defaultsKey)
        }
    }
}
