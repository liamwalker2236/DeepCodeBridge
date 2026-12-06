import Foundation
import Observation

public enum SkillTarget: String, CaseIterable, Identifiable, Sendable {
    case claude
    case opencode

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .claude: "Claude Code"
        case .opencode: "OpenCode"
        }
    }

    public var root: URL {
        let home = FileManager.default.homeDirectoryForCurrentUser
        switch self {
        case .claude:
            return home.appendingPathComponent(".claude/skills", isDirectory: true)
        case .opencode:
            let base = ProcessInfo.processInfo.environment["XDG_CONFIG_HOME"]
                .map { URL(fileURLWithPath: $0, isDirectory: true) }
                ?? home.appendingPathComponent(".config", isDirectory: true)
            return base.appendingPathComponent("opencode/skills", isDirectory: true)
        }
    }

    /// Home-relative path for display; the filesystem still receives the full URL.
    public var displayPath: String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let path = root.path
        if path == home { return "~" }
        if path.hasPrefix(home + "/") { return "~" + path.dropFirst(home.count) }
        return path
    }
}

public struct SkillDefinition: Identifiable, Sendable, Equatable {
    public let slug: String
    public let name: String
    public let summary: String
    public let triggers: String
    public let instructions: String

    public var id: String { slug }

    public init(slug: String, name: String, summary: String, triggers: String, instructions: String) {
        self.slug = slug
        self.name = name
        self.summary = summary
        self.triggers = triggers
        self.instructions = instructions
    }

    public var markdown: String {
        """
        ---
        name: \(slug)
        description: \(summary)
        ---

        # \(name)

        ## When to use this skill

        \(triggers)

        ## Workflow

        \(instructions)

        ## Guardrails

        - Read the relevant files before editing; never infer signatures or paths.
        - Keep the user's architecture and naming conventions intact.
        - Run the narrowest real verification after each change, then the full suite when practical.
        - Report exact commands, results, and unresolved risks. Never claim a test or build passed without evidence.
        """
    }
}

public enum SkillsCatalog {
    public static let curated: [SkillDefinition] = [
        SkillDefinition(
            slug: "safe-refactor",
            name: "Safe Refactor",
            summary: "Refactor production code in small, verified steps without changing behaviour.",
            triggers: "Use for renaming, extracting types, moving modules, replacing deprecated APIs, or reducing duplication in an existing codebase.",
            instructions: """
            1. Map every caller and public surface touched by the refactor using search, then read those files.
            2. Write down the behaviour contract and the tests that prove it. Add a failing test first when coverage is missing.
            3. Make one mechanical change at a time. Keep unrelated formatting and cleanup out of the diff.
            4. Compile after each step. If a build fails, fix the cause before continuing; never stack unverified edits.
            5. Run focused tests, then the full suite. Re-read the final diff and confirm it contains no accidental API or data changes.
            6. Summarise what moved, why, and any follow-up that was deliberately left out.
            """
        ),
        SkillDefinition(
            slug: "ship-feature",
            name: "Ship Feature",
            summary: "Take a product requirement from repository reconnaissance to a tested, release-ready change.",
            triggers: "Use when the user asks for a new capability, screen, endpoint, integration, or user-visible behaviour change.",
            instructions: """
            1. Restate the acceptance criteria in concrete, checkable terms. Identify the existing entry point and data flow.
            2. Inspect adjacent implementations and reuse their patterns instead of inventing a parallel architecture.
            3. Implement the smallest coherent slice that satisfies the requirement, including error and empty states.
            4. Add tests for the behaviour, not the implementation. Cover one success path and the important failure path.
            5. Build and test locally. Exercise the real UI or CLI path when the change is user-visible.
            6. Review the diff for secrets, debug logging, dead code, and unintended files. Summarise verification evidence.
            """
        ),
        SkillDefinition(
            slug: "debug-production",
            name: "Debug Production",
            summary: "Reproduce, isolate, and fix a real failure without guessing or masking the symptom.",
            triggers: "Use for crashes, regressions, flaky tests, incorrect output, performance cliffs, or failures that only appear in a deployed environment.",
            instructions: """
            1. Capture the exact symptom, environment, version, and reproduction steps. Preserve the original error text.
            2. Reproduce with the narrowest command or scenario possible. If it cannot be reproduced, state what evidence is missing.
            3. Trace the failure to a specific assumption using logs, tests, and reads of the relevant code. Do not patch a downstream symptom.
            4. Add a regression test that fails for the demonstrated cause before applying the fix.
            5. Fix the cause, then rerun the regression and the surrounding suite. Check for the same assumption elsewhere.
            6. Report the root cause, the fix, and any monitoring or follow-up needed to catch recurrence.
            """
        ),
        SkillDefinition(
            slug: "code-review",
            name: "Code Review",
            summary: "Find correctness, security, and maintainability problems before a change ships.",
            triggers: "Use when reviewing a diff, pull request, generated patch, or release candidate.",
            instructions: """
            1. Read the change in context, including callers and tests. Identify the intended behaviour before judging the implementation.
            2. Prioritise findings by severity: data loss, security, correctness, concurrency, performance, then maintainability.
            3. Verify each suspected bug against the actual code path. Do not report style preferences as defects.
            4. Check secrets, unsafe logging, path handling, error propagation, resource cleanup, and test quality.
            5. Report findings with file, line, failure scenario, and a concrete fix. Put the highest-severity item first.
            6. If no blocking issue exists, say so explicitly and list residual risks or missing coverage.
            """
        )
    ]
}

public struct InstalledSkill: Identifiable, Sendable, Equatable {
    public let slug: String
    public let name: String
    public let summary: String
    public let targets: Set<SkillTarget>
    public let modifiedAt: Date?

    public var id: String { slug }
    public var isCurated: Bool { SkillsCatalog.curated.contains { $0.slug == slug } }
}

@MainActor
@Observable
public final class SkillsManager {
    public private(set) var installed: [InstalledSkill] = []
    public private(set) var lastError: String?
    public private(set) var lastMessage: String?
    public private(set) var isWorking = false

    private let fileManager: FileManager

    public init(fileManager: FileManager = .default) {
        self.fileManager = fileManager
        refresh()
    }

    public var curated: [SkillDefinition] { SkillsCatalog.curated }

    public func targets(for slug: String) -> Set<SkillTarget> {
        installed.first(where: { $0.slug == slug })?.targets ?? []
    }

    public func isInstalled(_ skill: SkillDefinition, in target: SkillTarget) -> Bool {
        fileManager.fileExists(atPath: path(slug: skill.slug, target: target).path)
    }

    public func refresh() {
        var merged: [String: InstalledSkill] = [:]
        for target in SkillTarget.allCases {
            let root = target.root
            guard let children = try? fileManager.contentsOfDirectory(
                at: root,
                includingPropertiesForKeys: [.contentModificationDateKey, .isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) else { continue }
            for directory in children {
                let file = directory.appendingPathComponent("SKILL.md")
                guard fileManager.fileExists(atPath: file.path),
                      let text = try? String(contentsOf: file, encoding: .utf8) else { continue }
                let parsed = Self.parse(text, fallbackSlug: directory.lastPathComponent)
                let modified = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
                if var existing = merged[parsed.slug] {
                    existing = InstalledSkill(
                        slug: existing.slug,
                        name: existing.name,
                        summary: existing.summary,
                        targets: existing.targets.union([target]),
                        modifiedAt: [existing.modifiedAt, modified].compactMap { $0 }.max()
                    )
                    merged[parsed.slug] = existing
                } else {
                    merged[parsed.slug] = InstalledSkill(
                        slug: parsed.slug,
                        name: parsed.name,
                        summary: parsed.summary,
                        targets: [target],
                        modifiedAt: modified
                    )
                }
            }
        }
        installed = merged.values.sorted {
            if $0.isCurated != $1.isCurated { return $0.isCurated }
            return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    @discardableResult
    public func installCurated() -> Int {
        var count = 0
        for skill in curated {
            for target in SkillTarget.allCases {
                do {
                    try write(skill, to: target)
                    count += 1
                } catch {
                    lastError = "Could not install (skill.name) for (target.title): (error.localizedDescription)"
                }
            }
        }
        refresh()
        if count > 0, lastError == nil {
            lastMessage = "Installed \(curated.count) curated workflows for Claude Code and OpenCode."
        }
        return count
    }

    public func install(_ skill: SkillDefinition, to target: SkillTarget) {
        do {
            try write(skill, to: target)
            refresh()
            lastMessage = "\(skill.name) installed for \(target.title)."
        } catch {
            lastError = error.localizedDescription
        }
    }

    @discardableResult
    public func createCustom(
        name: String,
        summary: String,
        instructions: String,
        triggers: String,
        targets: Set<SkillTarget>,
        overwrite: Bool = false
    ) throws -> SkillDefinition {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedSummary = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedInstructions = instructions.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty, !trimmedSummary.isEmpty, !trimmedInstructions.isEmpty else {
            throw SkillError.invalid("Name, summary, and workflow instructions are required.")
        }
        guard !targets.isEmpty else { throw SkillError.invalid("Choose at least one install target.") }
        let slug = Self.slug(from: trimmedName)
        guard !slug.isEmpty else { throw SkillError.invalid("Use at least one letter or number in the skill name.") }
        let skill = SkillDefinition(
            slug: slug,
            name: trimmedName,
            summary: trimmedSummary,
            triggers: triggers.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? "Use when the task matches \(trimmedSummary)"
                : triggers.trimmingCharacters(in: .whitespacesAndNewlines),
            instructions: trimmedInstructions
        )
        for target in targets {
            let destination = path(slug: slug, target: target)
            if fileManager.fileExists(atPath: destination.path), !overwrite {
                throw SkillError.invalid("A skill named “\(slug)” already exists for \(target.title). Choose another name or enable overwrite.")
            }
        }
        for target in targets {
            try write(skill, to: target)
        }
        refresh()
        lastMessage = "Created \(trimmedName) for \(targets.map(\.title).sorted().joined(separator: " and "))."
        return skill
    }

    public func remove(slug: String) {
        for target in SkillTarget.allCases {
            let directory = target.root.appendingPathComponent(slug, isDirectory: true)
            guard fileManager.fileExists(atPath: directory.path) else { continue }
            do {
                try fileManager.removeItem(at: directory)
            } catch {
                lastError = "Could not remove \(slug) from \(target.title): \(error.localizedDescription)"
            }
        }
        refresh()
        lastMessage = "Removed \(slug)."
    }

    public func clearMessages() {
        lastError = nil
        lastMessage = nil
    }

    private func write(_ skill: SkillDefinition, to target: SkillTarget) throws {
        let directory = target.root.appendingPathComponent(skill.slug, isDirectory: true)
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = Data(skill.markdown.utf8)
        try data.write(to: directory.appendingPathComponent("SKILL.md"), options: [.atomic])
    }

    private func path(slug: String, target: SkillTarget) -> URL {
        target.root.appendingPathComponent(slug, isDirectory: true).appendingPathComponent("SKILL.md")
    }

    public static func slug(from name: String) -> String {
        let lowered = name.lowercased().folding(options: [.diacriticInsensitive, .widthInsensitive], locale: .current)
        let allowed = lowered.map { character -> Character in
            if character.isLetter || character.isNumber { return character }
            return "-"
        }
        let collapsed = String(allowed)
            .split(separator: "-", omittingEmptySubsequences: true)
            .joined(separator: "-")
        return String(collapsed.prefix(64))
    }

    private static func parse(_ text: String, fallbackSlug: String) -> (slug: String, name: String, summary: String) {
        var slug = fallbackSlug
        var name = fallbackSlug.replacingOccurrences(of: "-", with: " ").capitalized
        var summary = "Custom workflow."
        var inFrontmatter = false
        var closedFrontmatter = false
        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line == "---" {
                if inFrontmatter { closedFrontmatter = true; break }
                inFrontmatter = true
                continue
            }
            if !inFrontmatter || closedFrontmatter { continue }
            if line.hasPrefix("name:") {
                let value = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                if !value.isEmpty { slug = value }
            } else if line.hasPrefix("description:") {
                let value = line.dropFirst(12).trimmingCharacters(in: .whitespaces)
                if !value.isEmpty { summary = value }
            }
        }
        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("# ") {
                name = String(line.dropFirst(2))
                break
            }
        }
        return (slug, name, summary)
    }
}

public enum SkillError: LocalizedError {
    case invalid(String)

    public var errorDescription: String? {
        switch self {
        case .invalid(let message): message
        }
    }
}
