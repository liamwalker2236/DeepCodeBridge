import AppKit
import SwiftUI

public struct SettingsView: View {
    @Environment(AppState.self) private var app
    @State private var portText = ""
    @State private var manualKeyDraft = ""
    @State private var hardwareOverride = ""
    @State private var automationMessage: String?
    @State private var hooks = HooksConfigurator()

    public init() {}

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                PageHeader("Settings", subtitle: "Proxy, credentials, routing behavior, and local state.")

                proxySection()
                credentialsSection()
                behaviorSection()
                intelligenceSection()
                engineSection()
                automationSection()
                firewallSection()
                aboutSection
            }
            .padding(Theme.pagePadding)
        }
        .background(Theme.background)
        .task {
            portText = String(app.settings.port)
            hardwareOverride = app.settings.hardwareIdentifierOverride
            hooks.refresh()
            if app.settings.claudeCommandFirewall || app.settings.opencodeCommandFirewall {
                await hooks.configure(
                    claude: app.settings.claudeCommandFirewall,
                    opencode: app.settings.opencodeCommandFirewall
                )
            }
        }
        .onChange(of: app.settings.port) { _, newValue in
            portText = String(newValue)
        }
        .onChange(of: app.settings.engineAutoSetup) { _, enabled in
            if enabled { app.startEngineWatcherIfNeeded() }
        }
    }

    // MARK: - Proxy

    private func proxySection() -> some View {
        @Bindable var settings = app.settings
        return settingsCard("Proxy server", subtitle: "The loopback HTTP listener used by every client.") {
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Port")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Theme.textPrimary)
                    HStack(spacing: 6) {
                        TextField("8787", text: $portText)
                            .textFieldStyle(.plain)
                            .monoText(11.5)
                            .frame(width: 68)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 7)
                            .background(Theme.inset, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .strokeBorder(Theme.border, lineWidth: 1)
                            )
                            .onSubmit { commitPort() }
                        Stepper("", value: Binding(
                            get: { app.settings.port },
                            set: { app.settings.port = max(1_024, min(65_535, $0)) }
                        ), in: 1_024...65_535)
                        .labelsHidden()
                        Button("Apply") { commitPort() }
                            .buttonStyle(SecondaryActionButtonStyle())
                    }
                    Text("Changing the port restarts the bridge. Claude, OpenCode, Codex, and Aider configs update automatically when auto-sync is on.")
                        .font(.system(size: 9.5))
                        .foregroundStyle(Theme.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: 360, alignment: .leading)

                Spacer(minLength: 14)

                VStack(alignment: .leading, spacing: 5) {
                    Text("Upstream base URL")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Theme.textPrimary)
                    TextField("https://api.deepai.org/deepai_code", text: $settings.upstreamBaseURL)
                        .textFieldStyle(.plain)
                        .monoText(9.5)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 7)
                        .background(Theme.inset, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(Theme.border, lineWidth: 1)
                        )
                    Text("Only change this if you use a compatible gateway.")
                        .font(.system(size: 9.5))
                        .foregroundStyle(Theme.textTertiary)
                }
                .frame(maxWidth: 380, alignment: .leading)
            }

            DividerLine()

            settingToggle("Start the bridge when DeepCodeBridge opens", subtitle: "Binds immediately to 127.0.0.1.", isOn: $settings.autoStartServer)
            DividerLine()
            settingToggle("Check the DeepAI session at launch", subtitle: "Validates credentials and lists available models.", isOn: $settings.autoHealthChecks)
            DividerLine()

            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Payload trim budget")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Theme.textPrimary)
                    Text("Large contexts are compacted around this threshold. The hard cap is 196 KB.")
                        .font(.system(size: 9.5))
                        .foregroundStyle(Theme.textTertiary)
                }
                Spacer(minLength: 16)
                Slider(value: Binding(
                    get: { Double(app.settings.payloadBudgetKB) },
                    set: { app.settings.payloadBudgetKB = Int($0) }
                ), in: 64...192, step: 1)
                .frame(width: 180)
                Text("\(app.settings.payloadBudgetKB) KB")
                    .monoText(10, weight: .medium)
                    .foregroundStyle(Theme.textPrimary)
                    .frame(width: 52, alignment: .trailing)
            }

            DividerLine()

            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Traffic history")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Theme.textPrimary)
                    Text("Request records kept in memory for the inspector.")
                        .font(.system(size: 9.5))
                        .foregroundStyle(Theme.textTertiary)
                }
                Spacer()
                Stepper("\(app.settings.retainTrafficCount)", value: Binding(
                    get: { app.settings.retainTrafficCount },
                    set: { app.settings.retainTrafficCount = max(25, min(1_000, $0)) }
                ), in: 25...1_000, step: 25)
                .monoText(10.5)
            }
        }
    }

    // MARK: - Credentials

    private func credentialsSection() -> some View {
        @Bindable var settings = app.settings
        return settingsCard("DeepAI session", subtitle: "The bridge authenticates with your local DeepAI Code account.") {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Theme.inset)
                        Image(systemName: app.credentialScan.isAutoDetected ? "checkmark.shield.fill" : "exclamationmark.shield")
                            .font(.system(size: 15))
                            .foregroundStyle(app.credentialScan.isAutoDetected ? Theme.positive : Theme.warning)
                    }
                    .frame(width: 38, height: 38)

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 7) {
                            Text(app.credentialScan.title)
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(Theme.textPrimary)
                            Badge(
                                app.credentialScan.isAutoDetected ? "Zero-config" : (app.credentialScan.usesManualFallback ? "Fallback" : "Setup needed"),
                                tint: app.credentialScan.isAutoDetected ? Theme.positive : Theme.warning
                            )
                        }
                        Text(app.credentialScan.detail)
                            .monoText(9.5)
                            .foregroundStyle(Theme.textSecondary)
                            .lineLimit(2)
                        Text(app.credentialScan.scanSummary)
                            .font(.system(size: 9))
                            .foregroundStyle(Theme.textTertiary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 12)
                    if let username = app.credentialScan.username {
                        Badge(username, tint: Theme.textSecondary)
                    }
                    Button {
                        Task { await app.rescanLocalMachine() }
                    } label: {
                        if app.isScanningCredentials {
                            HStack(spacing: 6) {
                                ProgressView().controlSize(.small)
                                Text("Scanning…")
                            }
                        } else {
                            Label("Rescan Local Machine", systemImage: "arrow.clockwise")
                        }
                    }
                    .buttonStyle(SecondaryActionButtonStyle())
                    .disabled(app.isScanningCredentials)
                }

                if !app.credentialScan.warnings.isEmpty {
                    ForEach(app.credentialScan.warnings, id: \.self) { warning in
                        Text(warning)
                            .font(.system(size: 9))
                            .foregroundStyle(Theme.warning.opacity(0.9))
                    }
                }
            }
            .padding(11)
            .background(Theme.elevated, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(Theme.border, lineWidth: 1)
            )

            DividerLine()

            settingToggle(
                "Auto-detect the DeepAI Code desktop session",
                subtitle: "Reads ~/.deepai-code, Application Support, environment variables, and Keychain.",
                isOn: $settings.autoDetectCredentials
            )

            DividerLine()

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Manual API key")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Theme.textPrimary)
                    Text("Keychain")
                        .monoText(8.5)
                        .foregroundStyle(Theme.textTertiary)
                    Spacer()
                    if app.settings.useManualAPIKey {
                        Badge("In use", tint: Theme.positive)
                    }
                }
                HStack(spacing: 8) {
                    SecureField(app.manualKey.isEmpty ? "Paste a DeepAI Code API key" : "••••••••  saved key — enter to replace", text: $manualKeyDraft)
                        .textFieldStyle(.plain)
                        .monoText(10.5)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 7)
                        .background(Theme.inset, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(Theme.border, lineWidth: 1)
                        )
                    Button("Save key") {
                        app.saveManualKey(manualKeyDraft)
                        manualKeyDraft = ""
                    }
                    .buttonStyle(PrimaryActionButtonStyle())
                    .disabled(manualKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    if !app.manualKey.isEmpty {
                        Button("Forget") {
                            app.clearManualKey()
                            manualKeyDraft = ""
                        }
                        .buttonStyle(SecondaryActionButtonStyle())
                    }
                }
                Text("A manual key takes precedence over auto-detection. It is stored in the macOS Keychain and never written to disk in plain text.")
                    .font(.system(size: 9.5))
                    .foregroundStyle(Theme.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            DividerLine()

            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Text("Hardware identity")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Theme.textPrimary)
                    Spacer()
                    Text(app.hardware.source)
                        .monoText(9)
                        .foregroundStyle(Theme.textTertiary)
                }
                HStack(spacing: 8) {
                    Text(app.machineFingerprint)
                        .monoText(9.5)
                        .foregroundStyle(Theme.textSecondary)
                        .textSelection(.enabled)
                        .lineLimit(1)
                    CopyButton(app.machineFingerprint)
                    Spacer()
                }
                HStack(spacing: 8) {
                    TextField("Override raw IOPlatformUUID", text: $hardwareOverride)
                        .textFieldStyle(.plain)
                        .monoText(9.5)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                        .background(Theme.inset, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(Theme.border, lineWidth: 1)
                        )
                        .onSubmit { applyHardwareOverride() }
                    Button("Apply") { applyHardwareOverride() }
                        .buttonStyle(SecondaryActionButtonStyle())
                }
                Text("The machine header is a SHA-256 fingerprint of the lowercased IOPlatformUUID. Leave the override blank to use IOKit.")
                    .font(.system(size: 9.5))
                    .foregroundStyle(Theme.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - Behavior

    private func behaviorSection() -> some View {
        @Bindable var settings = app.settings
        return settingsCard("Routing behavior", subtitle: "How requests are rewritten before they reach DeepAI.") {
            settingToggle(
                "Inject reasoning guidance when a target lacks effort support",
                subtitle: "Adds a compact system hint instead of forwarding unsupported reasoning_effort values.",
                isOn: $settings.injectReasoningHints
            )
            DividerLine()
            settingToggle(
                "Auto-sync client configs when proxy settings change",
                subtitle: "Rewrites Claude, OpenCode, Codex, and Aider configuration after port or model changes.",
                isOn: $settings.autoSyncConfig
            )
            DividerLine()

            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Codex wire API")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Theme.textPrimary)
                    Text("Chat is broadly compatible. Responses enables native response events.")
                        .font(.system(size: 9.5))
                        .foregroundStyle(Theme.textTertiary)
                }
                Spacer()
                MatteSegmented(
                    selection: $settings.codexWireAPI,
                    options: [("chat", "Chat"), ("responses", "Responses")]
                )
                .frame(width: 180)
            }

            DividerLine()

            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Codex config target")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Theme.textPrimary)
                    Text("~/.codex/config.toml · wire_api = \(app.settings.codexWireAPI)")
                        .monoText(9.5)
                        .foregroundStyle(Theme.textTertiary)
                }
                Spacer()
                Button("Reconfigure") {
                    if let tool = CLIToolCatalog.tools.first(where: { $0.source == .codex }) {
                        _ = app.configure(tool: tool)
                    }
                }
                .buttonStyle(SecondaryActionButtonStyle())
            }
        }
    }

    // MARK: - Intelligence

    private func intelligenceSection() -> some View {
        @Bindable var settings = app.settings
        let presetBinding = Binding<String>(
            get: { settings.currentRoutingPreset.rawValue },
            set: { raw in
                guard let preset = RoutingPreset(rawValue: raw) else { return }
                app.applyRoutingPreset(preset)
            }
        )
        return settingsCard(
            "Intelligence & continuity",
            subtitle: "Preserve repository context and native reasoning while fitting the 196 KB transport ceiling."
        ) {
            settingToggle(
                "Smart compaction instead of blind truncation",
                subtitle: "Summarizes older tool output and file reads while preserving paths, signatures, compiler errors, and decisions.",
                isOn: $settings.smartCompactionEnabled
            )

            HStack(alignment: .center, spacing: 18) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Compaction threshold")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Theme.textPrimary)
                    Text("Older turns are summarized as the payload approaches this size. The recent eight turns stay verbatim.")
                        .font(.system(size: 9.5))
                        .foregroundStyle(Theme.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 12)
                Slider(value: Binding(
                    get: { Double(settings.smartCompactionThresholdKB) },
                    set: { settings.smartCompactionThresholdKB = Int($0) }
                ), in: 96...190, step: 1)
                .frame(width: 160)
                .disabled(!settings.smartCompactionEnabled)
                Text("\(settings.smartCompactionThresholdKB) KB")
                    .monoText(10, weight: .medium)
                    .foregroundStyle(Theme.textPrimary)
                    .frame(width: 52, alignment: .trailing)
            }

            DividerLine()

            HStack(alignment: .center, spacing: 16) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Routing preset")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Theme.textPrimary)
                    Text(RoutingPreset(rawValue: settings.routingPreset)?.subtitle ?? RoutingPreset.custom.subtitle)
                        .font(.system(size: 9.5))
                        .foregroundStyle(Theme.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 12)
                MatteSelect(
                    selection: presetBinding,
                    options: RoutingPreset.allCases.map { (value: $0.rawValue, label: $0.title) },
                    width: 240
                )
            }

            DividerLine()

            settingToggle(
                "Seamless failover for retryable upstream failures",
                subtitle: "429/502/503 responses and stalled streams retry with exponential backoff, then fail over for this turn.",
                isOn: $settings.failoverEnabled
            )

            HStack(spacing: 7) {
                Text("CHAIN")
                    .monoText(8.5, weight: .medium)
                    .tracking(0.6)
                    .foregroundStyle(Theme.textTertiary)
                ForEach(["deepseek/deepseek-v4.1-flash-1017", "zai/glm-5.3-flash", "openai/gpt-6-luna"], id: \.self) { model in
                    Text(model)
                        .monoText(8.5)
                        .foregroundStyle(Theme.textSecondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(Theme.inset, in: Capsule())
                }
                Spacer(minLength: 0)
            }

            DividerLine()

            settingToggle(
                "Smart MCP tool catalog",
                subtitle: "Groups unused schemas by domain and compacts descriptions before sending tools upstream.",
                isOn: $settings.mcpSmartCatalog
            )

            HStack(alignment: .center, spacing: 16) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("MCP tool schema budget")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Theme.textPrimary)
                    Text("Target ceiling for the combined tool catalog, measured in estimated tokens.")
                        .font(.system(size: 9.5))
                        .foregroundStyle(Theme.textTertiary)
                }
                Spacer()
                Slider(value: Binding(
                    get: { Double(settings.mcpToolBudget) },
                    set: { settings.mcpToolBudget = Int($0) }
                ), in: 4_000...64_000, step: 1_000)
                .frame(width: 160)
                Text("\(settings.mcpToolBudget.formatted())")
                    .monoText(10, weight: .medium)
                    .foregroundStyle(Theme.textPrimary)
                    .frame(width: 54, alignment: .trailing)
            }
        }
    }

    // MARK: - Automation

    private func automationSection() -> some View {
        @Bindable var settings = app.settings
        let latest = app.gitCheckpoints.latest(for: settings.studioProjectPath)
        return settingsCard(
            "Automation & recovery",
            subtitle: "Checkpoints before expensive AI batches, completion alerts, and local startup."
        ) {
            settingToggle(
                "Git checkpoints before large AI batches",
                subtitle: "Snapshots the worktree without touching your index or staging area. Restore any checkpoint from Studio.",
                isOn: $settings.gitCheckpoints
            )

            HStack(alignment: .center, spacing: 10) {
                TextField("Studio project folder", text: $settings.studioProjectPath)
                    .textFieldStyle(.plain)
                    .monoText(9.5)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 7)
                    .background(Theme.inset, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(Theme.border, lineWidth: 1)
                    )
                Button("Choose…") { chooseStudioFolder() }
                    .buttonStyle(SecondaryActionButtonStyle())
            }

            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(latest == nil ? "No checkpoint for this project" : "Latest checkpoint \(latest?.shortCommit ?? "")")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(Theme.textPrimary)
                    Text(latest.map { "\($0.fileCount) files · \($0.createdAt.formatted(date: .abbreviated, time: .shortened))" }
                         ?? "A snapshot is created before a request above 96 KB.")
                        .font(.system(size: 9))
                        .foregroundStyle(Theme.textTertiary)
                }
                Spacer()
                Button {
                    Task {
                        if let latest,
                           let report = await app.gitCheckpoints.rollback(latest) {
                            automationMessage = report.message
                        }
                    }
                } label: {
                    Label("Rollback Last AI Batch", systemImage: "arrow.uturn.backward")
                }
                .buttonStyle(SecondaryActionButtonStyle())
                .disabled(latest == nil || app.gitCheckpoints.isRollingBack)
            }

            if let automationMessage {
                Text(automationMessage)
                    .font(.system(size: 9.5))
                    .foregroundStyle(Theme.positive)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let error = app.gitCheckpoints.lastError {
                Text(error)
                    .font(.system(size: 9.5))
                    .foregroundStyle(Theme.danger)
                    .fixedSize(horizontal: false, vertical: true)
            }

            DividerLine()

            settingToggle(
                "Native completion and approval alerts",
                subtitle: "Notifies when a long AI turn finishes, fails, or an editor bridge needs attention.",
                isOn: $settings.notificationsEnabled
            )

            DividerLine()

            settingToggle(
                "Launch DeepCodeBridge at login",
                subtitle: "Registers the app with macOS ServiceManagement. Available in the packaged app.",
                isOn: $settings.launchAtLogin
            )

            if let error = app.launchAtLogin.lastError {
                Text(error)
                    .font(.system(size: 9.5))
                    .foregroundStyle(Theme.danger)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Text("Checkpoints live on refs/deepcodebridge/checkpoints. Untracked files created after a snapshot are preserved during rollback.")
                .font(.system(size: 9))
                .foregroundStyle(Theme.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func chooseStudioFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Use Project"
        panel.directoryURL = URL(fileURLWithPath: app.settings.studioProjectPath.isEmpty
                                  ? NSHomeDirectory()
                                  : app.settings.studioProjectPath)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        app.settings.studioProjectPath = url.path
        app.gitCheckpoints.reload()
    }

    // MARK: - Engine Auto-Bridge

    private func engineSection() -> some View {
        @Bindable var settings = app.settings
        return settingsCard(
            "Engine Auto-Bridge",
            subtitle: "Detects running Unity, Unreal, and Godot projects and prepares editor MCP tools."
        ) {
            settingToggle(
                "Auto-configure newly opened projects",
                subtitle: "Runs once per project per launch. Patches project and global MCP configs with backups.",
                isOn: $settings.engineAutoSetup
            )
            DividerLine()
            settingToggle(
                "Auto-launch an AI session on project open",
                subtitle: "Opens the selected CLI in the project directory after the bridge is ready.",
                isOn: $settings.engineAutoLaunch
            )
            DividerLine()

            HStack(alignment: .center, spacing: 16) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Preferred terminal")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Theme.textPrimary)
                    Text(app.engineTerminalInstalled(EngineTerminal.parse(settings.engineTerminal))
                         ? "Installed and ready for one-click sessions."
                         : "Not installed; the launcher falls back to Terminal.app.")
                        .font(.system(size: 9.5))
                        .foregroundStyle(Theme.textTertiary)
                }
                Spacer()
                MatteSelect(
                    selection: $settings.engineTerminal,
                    options: EngineTerminal.allCases.map { (value: $0.rawValue, label: $0.displayName) },
                    width: 220
                )
            }

            DividerLine()

            HStack(alignment: .center, spacing: 16) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Preferred coding CLI")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Theme.textPrimary)
                    Text("Uses the \(app.effectiveModel(for: EngineCLI.parse(settings.engineCLI).source).displayName) mapping and the bridge environment.")
                        .font(.system(size: 9.5))
                        .foregroundStyle(Theme.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                MatteSelect(
                    selection: $settings.engineCLI,
                    options: EngineCLI.allCases.map { cli in
                        (value: cli.rawValue,
                         label: app.engineCLIInstalled(cli) ? cli.displayName : cli.displayName + " · not installed")
                    },
                    width: 220
                )
            }

            DividerLine()

            settingToggle(
                "Use the official Unity CLI MCP on Unity 6+",
                subtitle: "Runs unity mcp when available. Older Unity versions always use the MCP for Unity package.",
                isOn: $settings.engineUnityOfficialCLI
            )

            DividerLine()

            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(app.engineWatcher.isRunning ? "Watching for editors" : "Watcher paused")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Theme.textPrimary)
                    Text(app.engineWatcher.isRunning
                         ? "Polling every 3s while an editor is active · \(app.activeEngineStatuses.count) active project\(app.activeEngineStatuses.count == 1 ? "" : "s")"
                         : "Start the watcher to detect editor projects.")
                        .font(.system(size: 9.5))
                        .foregroundStyle(Theme.textTertiary)
                }
                Spacer()
                Button {
                    app.startEngineWatcherIfNeeded()
                    Task { await app.engineWatcher.refresh() }
                } label: {
                    Label("Re-scan now", systemImage: "arrow.clockwise")
                }
                .buttonStyle(SecondaryActionButtonStyle())

                if !app.engineWatcher.sessions.isEmpty {
                    Button {
                        app.resyncAllEngines()
                    } label: {
                        Label("Re-Sync All", systemImage: "arrow.triangle.2.circlepath")
                    }
                    .buttonStyle(SecondaryActionButtonStyle())
                    .disabled(app.engineSetupRunning)
                }
            }

            Text("Project edits are backed up under ~/Library/Application Support/DeepCodeBridge/Backups. MCP upserts preserve unrelated servers.")
                .font(.system(size: 9))
                .foregroundStyle(Theme.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - About

    // MARK: - Command firewall

    private func firewallSection() -> some View {
        @Bindable var settings = app.settings
        let statuses = [hooks.claude, hooks.opencode]
        return settingsCard(
            "Command firewall",
            subtitle: "Blocks destructive shell commands before Claude Code or OpenCode can run them, then audits completed Bash commands. Configs are merged, never replaced."
        ) {
            settingToggle(
                "Claude Code firewall + audit",
                subtitle: "Adds verified PreToolUse and PostToolUse hooks to ~/.claude/settings.json.",
                isOn: $settings.claudeCommandFirewall
            )
            .onChange(of: app.settings.claudeCommandFirewall) { _, _ in
                Task {
                    await hooks.configure(
                        claude: app.settings.claudeCommandFirewall,
                        opencode: app.settings.opencodeCommandFirewall
                    )
                }
            }
            DividerLine()
            settingToggle(
                "OpenCode before/after hooks",
                subtitle: "Adds a global plugin under ~/.config/opencode/plugins/ for blocking and auditing.",
                isOn: $settings.opencodeCommandFirewall
            )
            .onChange(of: app.settings.opencodeCommandFirewall) { _, _ in
                Task {
                    await hooks.configure(
                        claude: app.settings.claudeCommandFirewall,
                        opencode: app.settings.opencodeCommandFirewall
                    )
                }
            }
            DividerLine()

            ForEach(statuses, id: \.target) { status in
                HStack(alignment: .top, spacing: 9) {
                    Image(systemName: status.verified
                          ? "checkmark.shield.fill"
                          : (status.installed ? "shield.lefthalf.filled" : "shield.slash"))
                        .font(.system(size: 11))
                        .foregroundStyle(status.verified ? Theme.positive : (status.installed ? Theme.warning : Theme.textTertiary))
                        .frame(width: 16)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(status.target.title)
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(Theme.textPrimary)
                            Badge(status.verified ? "Verified" : (status.installed ? "Installed" : "Off"), tint: status.verified ? Theme.positive : (status.installed ? Theme.warning : Theme.textTertiary))
                        }
                        Text(status.detail)
                            .font(.system(size: 9.5))
                            .foregroundStyle(Theme.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(status.scriptPath)
                            .monoText(8.5)
                            .foregroundStyle(Theme.textTertiary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                        if status.target == .claude {
                            Text("Audit log: \(HooksConfigurator.claudeAuditLogPath)")
                                .monoText(8.5)
                                .foregroundStyle(Theme.textTertiary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .textSelection(.enabled)
                        }
                    }
                    Spacer(minLength: 4)
                }
            }

            if let error = hooks.lastError {
                Text(error)
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.danger)
                    .fixedSize(horizontal: false, vertical: true)
            } else if let message = hooks.lastMessage {
                Text(message)
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.positive)
            }

            HStack {
                Text("Firewall blocks root deletion, hard resets, force-push, disk formatting, and raw device writes. PostToolUse records Bash commands, never tool output. It is a guardrail, not a sandbox.")
                    .font(.system(size: 9.5))
                    .foregroundStyle(Theme.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 12)
                Button {
                    Task {
                        await hooks.configure(
                            claude: app.settings.claudeCommandFirewall,
                            opencode: app.settings.opencodeCommandFirewall
                        )
                    }
                } label: {
                    if hooks.isWorking {
                        ProgressView().controlSize(.small)
                    } else {
                        Label("Install & verify", systemImage: "checkmark.shield")
                    }
                }
                .buttonStyle(PrimaryActionButtonStyle(compact: true))
                .disabled(hooks.isWorking || (!app.settings.claudeCommandFirewall && !app.settings.opencodeCommandFirewall))
            }
        }
    }

    private var aboutSection: some View {
        settingsCard("About", subtitle: "DeepCodeBridge runs entirely on this Mac.") {
            HStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Theme.inset)
                    Image(systemName: "point.3.connected.trianglepath.dotted")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(Theme.textPrimary)
                }
                .frame(width: 46, height: 46)
                VStack(alignment: .leading, spacing: 3) {
                    Text("DeepCodeBridge \(AppInfo.version)")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.textPrimary)
                    Text("Native Swift bridge · protocol lane \(AppInfo.upstreamLane) · \(ModelCatalog.models.count) models")
                        .font(.system(size: 9.5))
                        .foregroundStyle(Theme.textTertiary)
                }
                Spacer()
                Text("127.0.0.1")
                    .monoText(10)
                    .foregroundStyle(Theme.textSecondary)
            }

            DividerLine()

            VStack(spacing: 7) {
                aboutRow("Local endpoint", app.localBaseURL)
                aboutRow("Upstream", app.settings.upstreamBaseURL)
                aboutRow("Machine header", app.machineFingerprint)
                aboutRow("Instance", app.proxyConfiguration?.instanceID ?? "—")
                aboutRow("Backups", "~/Library/Application Support/DeepCodeBridge/Backups")
            }
        }
    }

    private func aboutRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label)
                .font(.system(size: 9.5))
                .foregroundStyle(Theme.textTertiary)
                .frame(width: 100, alignment: .leading)
            Text(value)
                .monoText(9)
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
            Spacer(minLength: 0)
        }
    }

    // MARK: - Building blocks

    private func settingsCard<Content: View>(
        _ title: String,
        subtitle: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 13) {
            SectionHeading(title, subtitle: subtitle)
            DividerLine()
            content()
        }
        .matteCard(padding: 18)
    }

    private func settingToggle(_ title: String, subtitle: String, isOn: Binding<Bool>) -> some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.textPrimary)
                Text(subtitle)
                    .font(.system(size: 9.5))
                    .foregroundStyle(Theme.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(MatteSwitchStyle())
        }
    }

    private func commitPort() {
        guard let value = Int(portText.trimmingCharacters(in: .whitespacesAndNewlines)),
              (1_024...65_535).contains(value) else {
            portText = String(app.settings.port)
            app.lastError = "Choose a port between 1024 and 65535."
            return
        }
        app.settings.port = value
    }

    private func applyHardwareOverride() {
        let trimmed = hardwareOverride.trimmingCharacters(in: .whitespacesAndNewlines)
        app.settings.hardwareIdentifierOverride = trimmed
        app.redetectCredentials()
    }
}
