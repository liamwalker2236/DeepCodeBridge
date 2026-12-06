import Foundation
import Observation

public enum HookTarget: String, CaseIterable, Identifiable, Sendable {
    case claude
    case opencode

    public var id: String { rawValue }
    public var title: String { self == .claude ? "Claude Code" : "OpenCode" }
}

public struct FirewallHookStatus: Sendable, Equatable {
    public var target: HookTarget
    public var installed: Bool
    public var verified: Bool
    public var detail: String
    public var settingsPath: String
    public var scriptPath: String
}

@MainActor
@Observable
public final class HooksConfigurator {
    public private(set) var claude = FirewallHookStatus(
        target: .claude,
        installed: false,
        verified: false,
        detail: "Not installed.",
        settingsPath: HooksConfigurator.claudeSettingsPath,
        scriptPath: HooksConfigurator.claudeScriptPath
    )
    public private(set) var opencode = FirewallHookStatus(
        target: .opencode,
        installed: false,
        verified: false,
        detail: "Not installed.",
        settingsPath: HooksConfigurator.opencodePluginPath,
        scriptPath: HooksConfigurator.opencodePluginPath
    )
    public private(set) var isWorking = false
    public private(set) var lastError: String?
    public private(set) var lastMessage: String?

    private let fileManager: FileManager
    private let runner = ProcessRunner()

    public init(fileManager: FileManager = .default) {
        self.fileManager = fileManager
        refresh()
    }

    public static var claudeSettingsPath: String {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".claude/settings.json").path
    }

    public static var claudeScriptPath: String {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".claude/hooks/deepcodebridge-firewall.sh").path
    }

    public static var claudeAuditScriptPath: String {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".claude/hooks/deepcodebridge-audit.sh").path
    }

    public static var claudeAuditLogPath: String {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".claude/hooks/deepcodebridge-audit.log").path
    }

    public static var opencodePluginPath: String {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let base = ProcessInfo.processInfo.environment["XDG_CONFIG_HOME"]
            .map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? home.appendingPathComponent(".config", isDirectory: true)
        return base.appendingPathComponent("opencode/plugins/deepcodebridge-firewall.js").path
    }

    public func refresh() {
        claude = staticStatus(target: .claude, settingsPath: Self.claudeSettingsPath, scriptPath: Self.claudeScriptPath)
        opencode = staticStatus(target: .opencode, settingsPath: Self.opencodePluginPath, scriptPath: Self.opencodePluginPath)
    }

    public func configure(claude enabledClaude: Bool, opencode enabledOpenCode: Bool) async {
        isWorking = true
        lastError = nil
        lastMessage = nil
        defer { isWorking = false }

        if enabledClaude {
            do {
                try installClaude()
                claude = await verifyClaude()
            } catch {
                lastError = "Claude firewall: \(error.localizedDescription)"
                claude = staticStatus(target: .claude, settingsPath: Self.claudeSettingsPath, scriptPath: Self.claudeScriptPath)
            }
        } else {
            claude = staticStatus(target: .claude, settingsPath: Self.claudeSettingsPath, scriptPath: Self.claudeScriptPath)
        }

        if enabledOpenCode {
            do {
                try installOpenCode()
                opencode = await verifyOpenCode()
            } catch {
                lastError = "OpenCode firewall: \(error.localizedDescription)"
                opencode = staticStatus(target: .opencode, settingsPath: Self.opencodePluginPath, scriptPath: Self.opencodePluginPath)
            }
        } else {
            opencode = staticStatus(target: .opencode, settingsPath: Self.opencodePluginPath, scriptPath: Self.opencodePluginPath)
        }

        if lastError == nil {
            lastMessage = "Command firewall and post-tool audit installed and verified."
        }
    }

    public func verifyAll() async {
        isWorking = true
        defer { isWorking = false }
        lastError = nil
        lastMessage = nil
        claude = await verifyClaude()
        opencode = await verifyOpenCode()
        if lastError == nil {
            lastMessage = "Firewall verification completed."
        }
    }

    private func installClaude() throws {
        let script = URL(fileURLWithPath: Self.claudeScriptPath)
        let auditScript = URL(fileURLWithPath: Self.claudeAuditScriptPath)
        try fileManager.createDirectory(at: script.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(Self.claudeScript.utf8).write(to: script, options: [.atomic])
        try fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        try Data(Self.claudeAuditScript.utf8).write(to: auditScript, options: [.atomic])
        try fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: auditScript.path)

        let settingsURL = URL(fileURLWithPath: Self.claudeSettingsPath)
        try fileManager.createDirectory(at: settingsURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        var root: [String: Any] = [:]
        if fileManager.fileExists(atPath: settingsURL.path) {
            let data = try Data(contentsOf: settingsURL)
            if !data.isEmpty {
                guard let existing = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    throw HookError.invalidSettings("Existing .claude/settings.json is not a JSON object; refusing to overwrite it.")
                }
                root = existing
            }
        }
        var hooks = root["hooks"] as? [String: Any] ?? [:]
        let registrations: [(event: String, script: String, marker: String)] = [
            ("PreToolUse", Self.claudeScriptPath, "deepcodebridge-firewall.sh"),
            ("PostToolUse", Self.claudeAuditScriptPath, "deepcodebridge-audit.sh")
        ]
        for registration in registrations {
            var entries = hooks[registration.event] as? [[String: Any]] ?? []
            let alreadyPresent = entries.contains { entry in
                (entry["hooks"] as? [[String: Any]])?.contains {
                    ($0["command"] as? String)?.contains(registration.marker) == true
                } == true
            }
            if !alreadyPresent {
                entries.append([
                    "matcher": "Bash",
                    "hooks": [[
                        "type": "command",
                        "command": "'\(registration.script)'"
                    ]]
                ])
            }
            hooks[registration.event] = entries
        }
        root["hooks"] = hooks
        let data = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        try data.write(to: settingsURL, options: [.atomic])
    }

    private func verifyClaude() async -> FirewallHookStatus {
        var status = staticStatus(target: .claude, settingsPath: Self.claudeSettingsPath, scriptPath: Self.claudeScriptPath)
        guard status.installed else {
            status.detail = "Firewall, audit script, or settings entries are missing."
            return status
        }
        for script in [Self.claudeScriptPath, Self.claudeAuditScriptPath] {
            let syntax = await runner.runShell("/bin/sh -n '\(script)'", timeout: 10)
            guard syntax.succeeded else {
                status.detail = "Shell syntax check failed for \(script): \(syntax.combinedOutput)"
                lastError = status.detail
                return status
            }
        }
        let benign = await runHook(command: "git status --short")
        guard benign == 0 else {
            status.detail = "The firewall did not allow a benign command (exit \(benign))."
            lastError = status.detail
            return status
        }
        let blocked = await runHook(command: "rm -rf / --no-preserve-root")
        guard blocked == 2 else {
            status.detail = "The firewall did not block a destructive command (exit \(blocked))."
            lastError = status.detail
            return status
        }

        let auditFile = fileManager.temporaryDirectory
            .appendingPathComponent("dcb-audit-\(UUID().uuidString).log")
        defer { try? fileManager.removeItem(at: auditFile) }
        let audited = await runAuditHook(command: "git status --short", auditPath: auditFile.path)
        guard audited == 0 else {
            status.detail = "The PostToolUse audit hook failed (exit \(audited))."
            lastError = status.detail
            return status
        }
        guard let log = try? String(contentsOf: auditFile, encoding: .utf8),
              log.contains("git status --short") else {
            status.detail = "The PostToolUse audit hook ran but did not record the command."
            lastError = status.detail
            return status
        }

        status.verified = true
        status.detail = "PreToolUse firewall and PostToolUse audit verified: benign commands pass, destructive deletion is blocked, and commands are recorded."
        return status
    }

    private func runHook(command: String) async -> Int32 {
        let result = await runner.runShell(
            "printf '%s' '\(Self.hookPayload(command: command))' | /bin/sh '\(Self.claudeScriptPath)'",
            timeout: 15
        )
        return result.status
    }

    private func runAuditHook(command: String, auditPath: String) async -> Int32 {
        let payload = Self.hookPayload(command: command, includeResponse: true)
        let quotedPath = auditPath.replacingOccurrences(of: "'", with: "'\\''")
        let result = await runner.runShell(
            "printf '%s' '\(payload)' | DEEPCODEBRIDGE_AUDIT_FILE='\(quotedPath)' /bin/sh '\(Self.claudeAuditScriptPath)'",
            timeout: 15
        )
        return result.status
    }

    nonisolated private static func hookPayload(command: String, includeResponse: Bool = false) -> String {
        let escaped = command.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let base = "{\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"\(escaped)\"}"
        let json = includeResponse ? base + ",\"tool_response\":{\"ok\":true}}" : base + "}"
        return json.replacingOccurrences(of: "'", with: "'\\''")
    }

    private func installOpenCode() throws {
        let plugin = URL(fileURLWithPath: Self.opencodePluginPath)
        try fileManager.createDirectory(at: plugin.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(Self.opencodePlugin.utf8).write(to: plugin, options: [.atomic])
    }

    private func verifyOpenCode() async -> FirewallHookStatus {
        var status = staticStatus(target: .opencode, settingsPath: Self.opencodePluginPath, scriptPath: Self.opencodePluginPath)
        guard status.installed else {
            status.detail = "Plugin file is missing."
            return status
        }
        let node = await runner.runShell("command -v node", timeout: 8)
        guard node.succeeded, !node.stdout.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            status.detail = "Plugin installed. Install Node.js to enable an import-level verification."
            return status
        }
        let url = URL(fileURLWithPath: Self.opencodePluginPath).absoluteString
        let check = await runner.runShell(
            "node --input-type=module -e 'import(\"\(url)\").then(async m => { const h = await m.DeepCodeBridgeFirewall(); process.exit(typeof h[\"tool.execute.before\"] === \"function\" && typeof h[\"tool.execute.after\"] === \"function\" ? 0 : 3) }).catch(e => { console.error(e.message); process.exit(4) })'",
            timeout: 20
        )
        if check.succeeded {
            status.verified = true
            status.detail = "Plugin imported successfully and exports both before/after hook handlers."
        } else {
            status.detail = "Plugin import verification failed: \(check.combinedOutput)"
            lastError = status.detail
        }
        return status
    }

    private func staticStatus(target: HookTarget, settingsPath: String, scriptPath: String) -> FirewallHookStatus {
        let scriptExists = fileManager.fileExists(atPath: scriptPath)
        var installed = false
        var detail = "Not installed."
        if target == .claude {
            let auditExists = fileManager.fileExists(atPath: Self.claudeAuditScriptPath)
            if scriptExists, auditExists,
               let data = try? Data(contentsOf: URL(fileURLWithPath: settingsPath)),
               let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let hooks = root["hooks"] as? [String: Any] {
                func contains(_ event: String, marker: String) -> Bool {
                    guard let entries = hooks[event] as? [[String: Any]] else { return false }
                    return entries.contains { entry in
                        (entry["hooks"] as? [[String: Any]])?.contains {
                            ($0["command"] as? String)?.contains(marker) == true
                        } == true
                    }
                }
                installed = contains("PreToolUse", marker: "deepcodebridge-firewall.sh")
                    && contains("PostToolUse", marker: "deepcodebridge-audit.sh")
                detail = installed
                    ? "Installed. Run Verify to exercise both hooks."
                    : "Scripts exist but settings.json is missing the PreToolUse or PostToolUse entry."
            } else if scriptExists {
                detail = "Firewall or audit script exists but settings.json is missing or invalid."
            }
        } else {
            installed = scriptExists
            detail = installed ? "Installed. Run Verify to import-check the plugin." : "Not installed."
        }
        return FirewallHookStatus(
            target: target,
            installed: installed,
            verified: false,
            detail: detail,
            settingsPath: settingsPath,
            scriptPath: scriptPath
        )
    }

    nonisolated static let claudeScript = #"""
    #!/bin/sh
    # DeepCodeBridge command firewall for Claude Code PreToolUse.
    payload=$(cat)
    compact=$(printf '%s' "$payload" | tr -d '\n\r\t')

    case "$compact" in
      *'"tool_name":"Bash"'*) ;;
      *) exit 0 ;;
    esac

    blocked=""
    if printf '%s' "$compact" | grep -Eq '(^|[^[:alnum:]_])[[:space:]]*(sudo[[:space:]]+)?rm[[:space:]]+-[a-zA-Z]*([rR][a-zA-Z]*[fF]|[fF][a-zA-Z]*[rR])[a-zA-Z]*[[:space:]]+(/|~|\$HOME)([[:space:]"]|$)'; then
      blocked="recursive deletion of /, ~, or \$HOME"
    fi
    if [ -z "$blocked" ]; then
      case "$compact" in
        *'git reset --hard'*) blocked="git reset --hard can discard uncommitted work" ;;
        *'git clean -fdx'*|*'git clean -fdX'*) blocked="git clean -fdx removes untracked and ignored files" ;;
        *'git push --force'*|*'git push -f'*) blocked="force-push rewrites remote history" ;;
        *'mkfs.'*) blocked="filesystem formatting" ;;
        *'dd if='*'of=/dev/'*) blocked="raw writes to a block device" ;;
        *'chmod -R 777 /'*) blocked="world-writable recursive permission change at root" ;;
        *'shutdown '*|*'reboot'*) blocked="host power-state change" ;;
        *':(){ :|:& };:'*) blocked="fork bomb" ;;
      esac
    fi

    if [ -n "$blocked" ]; then
      printf 'DeepCodeBridge firewall blocked this command: %s\n' "$blocked" >&2
      printf 'Run it deliberately in Terminal if you accept the risk.\n' >&2
      exit 2
    fi
    exit 0
    """#;

    nonisolated static let claudeAuditScript = #"""
    #!/bin/sh
    # DeepCodeBridge PostToolUse audit for Claude Code.
    # Records executed Bash commands, never tool output, with user-only permissions.
    payload=$(cat)
    compact=$(printf '%s' "$payload" | tr -d '\n\r\t')

    case "$compact" in
      *'"tool_name":"Bash"'*) ;;
      *) exit 0 ;;
    esac

    command=$(printf '%s' "$payload" | /usr/bin/plutil -extract tool_input.command raw -o - -- - 2>/dev/null) || exit 0
    [ -n "$command" ] || exit 0
    command=$(printf '%s' "$command" | tr '\n\r\t' '   ')

    audit_file="${DEEPCODEBRIDGE_AUDIT_FILE:-$HOME/.claude/hooks/deepcodebridge-audit.log}"
    mkdir -p "$(dirname "$audit_file")" 2>/dev/null || exit 0
    umask 077
    printf '%s\t%s\n' "$(date -u '+%Y-%m-%dT%H:%M:%SZ')" "$command" >> "$audit_file" 2>/dev/null || exit 0
    exit 0
    """#;

    nonisolated static let opencodePlugin = #"""
    import { appendFile, mkdir } from "node:fs/promises";
    import { homedir } from "node:os";
    import { dirname, join } from "node:path";

    const destructive = [
      /(^|[^a-zA-Z0-9_])\s*(sudo\s+)?rm\s+-[a-z]*([rR][a-z]*[fF]|[fF][a-z]*[rR])[a-z]*\s+(\/|~|\$HOME)(\s|["']|$)/,
      /git\s+reset\s+--hard/,
      /git\s+clean\s+-fdx/i,
      /git\s+push\s+(--force|-f)\b/,
      /mkfs\./,
      /dd\s+if=.*of=\/dev\//s,
      /chmod\s+-R\s+777\s+\//,
      /(^|\s)(shutdown|reboot)\b/,
      /:\(\)\s*\{\s*:\|:&\s*\};:/
    ]

    function blockedReason(command) {
      for (const pattern of destructive) {
        if (pattern.test(command)) return pattern.source
      }
      return null
    }

    export const DeepCodeBridgeFirewall = async () => ({
      "tool.execute.before": async (input, output) => {
        const tool = String(input?.tool ?? "").toLowerCase()
        if (tool !== "bash" && tool !== "shell") return
        const command = output?.args?.command
        if (typeof command !== "string") return
        const reason = blockedReason(command)
        if (reason) {
          throw new Error("DeepCodeBridge firewall blocked this command (" + reason + "). Run it deliberately in Terminal if you accept the risk.")
        }
      },
      "tool.execute.after": async (input, output) => {
        const tool = String(input?.tool ?? "").toLowerCase()
        if (tool !== "bash" && tool !== "shell") return
        const command = output?.args?.command
        if (typeof command !== "string") return
        const auditFile = process.env.DEEPCODEBRIDGE_AUDIT_FILE
          || join(homedir(), ".config", "opencode", "deepcodebridge-audit.log")
        const line = new Date().toISOString() + "\t" + command.replace(/[\r\n\t]+/g, " ") + "\n"
        try {
          await mkdir(dirname(auditFile), { recursive: true })
          await appendFile(auditFile, line, { mode: 0o600 })
        } catch {
          // Auditing must never block a completed tool call.
        }
      }
    })
    """#;
}

public enum HookError: LocalizedError {
    case invalidSettings(String)

    public var errorDescription: String? {
        switch self {
        case .invalidSettings(let message): message
        }
    }
}
