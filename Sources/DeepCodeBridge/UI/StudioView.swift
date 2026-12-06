import AppKit
import SwiftUI

public struct StudioView: View {
    @Environment(AppState.self) private var app

    @State private var projectPath = ""
    @State private var launch: StudioLaunch = .shell
    @State private var restartToken = UUID()
    @State private var isRunning = false
    @State private var didInitialize = false
    @State private var repositoryRoot: String?
    @State private var showRollbackConfirm = false
    @State private var rollbackMessage: String?
    @State private var actionError: String?
    @State private var showModelPicker = false

    public init() {}

    public var body: some View {
        VStack(spacing: 0) {
            PageHeader("Studio", subtitle: "A native agent terminal, live token budget, and reversible AI edits.") {
                Badge("LOCAL WORKSPACE", tint: Theme.positive)
            }
            .padding(.horizontal, Theme.pagePadding)
            .padding(.top, 20)
            .padding(.bottom, 14)

            projectToolbar
                .padding(.horizontal, Theme.pagePadding)
                .padding(.bottom, 14)

            DividerLine()

            HStack(spacing: 0) {
                terminalPane
                Rectangle()
                    .fill(Theme.borderSoft)
                    .frame(width: 1)
                sidePanel
                    .frame(width: 322)
            }
        }
        .background(Theme.background)
        .task {
            await initialize()
        }
        .task(id: projectPath) {
            guard !projectPath.isEmpty else {
                repositoryRoot = nil
                return
            }
            repositoryRoot = await GitCheckpointService.shared.repositoryRoot(for: projectPath)
            app.gitCheckpoints.reload()
        }
        .alert("Roll back the last AI batch?", isPresented: $showRollbackConfirm) {
            Button("Cancel", role: .cancel) {}
            Button("Roll Back", role: .destructive) {
                Task { await rollbackLatest() }
            }
        } message: {
            Text("Files changed since the most recent checkpoint are restored from Git. A safety checkpoint is created first, and newer untracked files are preserved. This does not undo changes outside the selected project.")
        }
    }

    // MARK: - Toolbar

    private var projectToolbar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "folder")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.textTertiary)
                TextField("Project folder", text: $projectPath)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(Theme.textPrimary)
                    .onSubmit(commitProjectPath)
                Button("Choose…") { chooseProjectFolder() }
                    .buttonStyle(SecondaryActionButtonStyle())
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Theme.inset, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(Theme.border, lineWidth: 1)
            )

            Menu {
                ForEach(StudioLaunch.allCases) { option in
                    let available = option == .shell || optionIsInstalled(option)
                    Button {
                        launch = option
                        restart()
                    } label: {
                        Text(available ? option.title : option.title + "  (not installed)")
                    }
                    .disabled(!available)
                }
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: launch.symbol)
                        .font(.system(size: 10.5, weight: .semibold))
                    Text(launch.title)
                        .font(.system(size: 11, weight: .medium))
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8, weight: .bold))
                }
                .foregroundStyle(Theme.textPrimary)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(Theme.actionSurface, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(Theme.actionBorder, lineWidth: 1)
                )
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()

            Button {
                restart()
            } label: {
                Label(isRunning ? "Restart session" : "Start session", systemImage: "arrow.clockwise")
            }
            .buttonStyle(SecondaryActionButtonStyle())
            .disabled(projectPath.isEmpty)

            Spacer(minLength: 8)

            HStack(spacing: 6) {
                Circle()
                    .fill(isRunning ? Theme.positive : Theme.textTertiary)
                    .frame(width: 6, height: 6)
                Text(isRunning ? "Session live" : "Session idle")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Theme.textSecondary)
            }
        }
    }

    // MARK: - Terminal

    private var terminalPane: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "terminal")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Theme.textTertiary)
                Text(URL(fileURLWithPath: projectPath.isEmpty ? NSHomeDirectory() : projectPath).lastPathComponent)
                    .monoText(10.5, weight: .medium)
                    .foregroundStyle(Theme.textSecondary)
                if repositoryRoot != nil {
                    Badge("GIT", tint: Theme.positive)
                }
                if !app.serverState.isRunning {
                    Badge("PROXY OFFLINE", tint: Theme.warning)
                }
                Spacer()
                Text(proxyBaseURL)
                    .monoText(9.5)
                    .foregroundStyle(Theme.textTertiary)
                CopyButton(proxyBaseURL)
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 8)
            .background(Theme.elevated)

            DividerLine()

            if didInitialize {
                StudioTerminalView(
                    configuration: terminalConfiguration,
                    restartToken: restartToken
                ) { exitCode in
                    isRunning = false
                    if let exitCode, exitCode != 0 {
                        actionError = "Session exited with code \(exitCode). Restart to open a fresh session."
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Theme.background)
            } else {
                VStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("Preparing workspace…")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Theme.background)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Side panel

    private var sidePanel: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                proxyCard
                sessionCard
                engineCard
                checkpointCard
            }
            .padding(14)
        }
        .scrollIndicators(.hidden)
        .background(Theme.sidebar)
    }

    private var proxyCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("PROXY BUDGET")
                    .monoText(9.5, weight: .semibold)
                    .tracking(0.8)
                    .foregroundStyle(Theme.textTertiary)
                Spacer()
                Badge(app.serverState.isRunning ? "LIVE" : "OFFLINE", tint: app.serverState.isRunning ? Theme.positive : Theme.warning)
            }

            Button {
                Task { await app.checkHealth() }
            } label: {
                HStack(spacing: 7) {
                    ServerStateDot(app.serverState)
                    Text(proxyBaseURL)
                        .monoText(10.5, weight: .medium)
                        .foregroundStyle(Theme.textPrimary)
                    Spacer()
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(Theme.textTertiary)
                }
            }
            .buttonStyle(.plain)

            modelSwitcher

            DividerLine()

            HStack(alignment: .firstTextBaseline) {
                Text(estimatedTokenLabel)
                    .font(.system(size: 23, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.textPrimary)
                Text("estimated tokens")
                    .font(.system(size: 9.5))
                    .foregroundStyle(Theme.textTertiary)
                Spacer()
            }

            payloadMeter

            HStack {
                Text("Last payload \(lastRecord.map { UIFormat.bytes($0.payloadBytes) } ?? "—")")
                    .font(.system(size: 9.5))
                    .foregroundStyle(Theme.textSecondary)
                Spacer()
                Text("Limit \(UIFormat.bytes(AppInfo.hardPayloadLimit))")
                    .monoText(9)
                    .foregroundStyle(Theme.textTertiary)
            }

            Text("Smart compaction at \(app.settings.smartCompactionThresholdKB) KB · tools budget \(app.settings.mcpToolBudget.formatted()) tokens")
                .font(.system(size: 9.5))
                .foregroundStyle(Theme.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .studioCard()
    }

    private var modelSwitcher: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("ROUTED MODEL")
                .monoText(8, weight: .medium)
                .tracking(0.6)
                .foregroundStyle(Theme.textTertiary)

            Button {
                showModelPicker.toggle()
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: app.selectedGlobalModel.providerSymbol)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
                    Text(app.selectedGlobalModel.displayName)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if app.settings.globalOverrideEnabled {
                        Badge("OVERRIDE", tint: Theme.info)
                    }
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8, weight: .semibold))
                        .foregroundStyle(Theme.textTertiary)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.inset, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(Theme.border, lineWidth: 1)
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .popover(isPresented: $showModelPicker, arrowEdge: .bottom) {
                modelPicker
            }
        }
    }

    private var modelPicker: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Route every client to")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                Text("This applies the Custom routing preset.")
                    .font(.system(size: 9.5))
                    .foregroundStyle(Theme.textTertiary)
            }
            .padding(12)

            DividerLine()

            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(ModelCatalog.models) { model in
                        let selected = app.settings.globalOverrideModel == model.id
                            && app.settings.globalOverrideEnabled
                        Button {
                            app.switchGlobalModel(model.id)
                            showModelPicker = false
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: model.providerSymbol)
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundStyle(UIFormat.providerColor(model.provider))
                                    .frame(width: 15)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(model.displayName)
                                        .font(.system(size: 11, weight: selected ? .semibold : .regular))
                                        .foregroundStyle(Theme.textPrimary)
                                    Text(model.id)
                                        .monoText(8.5)
                                        .foregroundStyle(Theme.textTertiary)
                                }
                                Spacer(minLength: 8)
                                if selected {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 9, weight: .bold))
                                        .foregroundStyle(Theme.positive)
                                }
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                selected ? Theme.actionSurface : Color.clear,
                                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                            )
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(6)
            }
            .frame(height: 300)
        }
        .frame(width: 310)
        .background(Theme.elevated)
    }

    private var payloadMeter: some View {
        let fraction = min(1, Double(lastRecord?.payloadBytes ?? 0) / Double(AppInfo.hardPayloadLimit))
        return GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.inset)
                Capsule()
                    .fill(fraction > 0.92 ? Theme.danger : (fraction > 0.72 ? Theme.warning : Theme.positive))
                    .frame(width: max(3, geometry.size.width * fraction))
            }
        }
        .frame(height: 5)
    }

    private var sessionCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("SESSION")
                .monoText(9.5, weight: .semibold)
                .tracking(0.8)
                .foregroundStyle(Theme.textTertiary)

            HStack(spacing: 18) {
                sessionMetric("REQUESTS", value: "\(app.traffic.count)")
                sessionMetric("STREAMING", value: "\(streamingCount)")
                sessionMetric("ERRORS", value: "\(errorCount)")
            }

            HStack {
                Text("Response volume")
                    .font(.system(size: 9.5))
                    .foregroundStyle(Theme.textTertiary)
                Spacer()
                Text(UIFormat.bytes(app.traffic.reduce(0) { $0 + $1.responseBytes }))
                    .monoText(9.5)
                    .foregroundStyle(Theme.textSecondary)
            }
        }
        .studioCard()
    }

    private var engineCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("ACTIVE ENGINE")
                    .monoText(9.5, weight: .semibold)
                    .tracking(0.8)
                    .foregroundStyle(Theme.textTertiary)
                Spacer()
                if !engineStatuses.isEmpty {
                    Badge("\(engineStatuses.count) DETECTED", tint: Theme.positive)
                }
            }

            if engineStatuses.isEmpty {
                Text("No Unity, Unreal, or Godot editor detected. Open a project and connect it from the Dashboard.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(engineStatuses.prefix(3)) { status in
                    HStack(spacing: 9) {
                        Image(systemName: status.session.engine.symbolName)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(UIFormat.color(hex: status.session.engine.accent))
                            .frame(width: 16)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(status.session.projectName)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(Theme.textPrimary)
                                .lineLimit(1)
                            Text(status.session.versionLabel)
                                .font(.system(size: 9))
                                .foregroundStyle(Theme.textTertiary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 5)
                        Badge(status.state.label, tint: engineTint(status.state))
                    }
                }
            }
        }
        .studioCard()
    }

    private var checkpointCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("AI CHECKPOINTS")
                    .monoText(9.5, weight: .semibold)
                    .tracking(0.8)
                    .foregroundStyle(Theme.textTertiary)
                Spacer()
                if repositoryRoot != nil {
                    Badge("GIT", tint: Theme.positive)
                }
            }

            if repositoryRoot == nil {
                Text("Choose a folder inside a Git repository to enable automatic snapshots and rollback.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                HStack(spacing: 8) {
                    Button {
                        Task { await createCheckpoint() }
                    } label: {
                        Label("Checkpoint", systemImage: "camera")
                    }
                    .buttonStyle(SecondaryActionButtonStyle())
                    .disabled(app.gitCheckpoints.isCreating)

                    Button {
                        showRollbackConfirm = true
                    } label: {
                        Label("Rollback", systemImage: "arrow.uturn.backward")
                    }
                    .buttonStyle(SecondaryActionButtonStyle())
                    .disabled(latestCheckpoint == nil || app.gitCheckpoints.isRollingBack)
                }

                if app.gitCheckpoints.isCreating || app.gitCheckpoints.isRollingBack {
                    HStack(spacing: 7) {
                        ProgressView().controlSize(.mini)
                        Text(app.gitCheckpoints.isCreating ? "Snapshotting worktree…" : "Restoring checkpoint…")
                            .font(.system(size: 9.5))
                            .foregroundStyle(Theme.textSecondary)
                    }
                }

                let checkpoints = projectCheckpoints
                if checkpoints.isEmpty {
                    Text("No snapshot yet. A checkpoint is created before a large AI batch.")
                        .font(.system(size: 10))
                        .foregroundStyle(Theme.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    ForEach(checkpoints.prefix(3)) { checkpoint in
                        HStack(spacing: 7) {
                            Image(systemName: checkpoint.automatic ? "bolt.fill" : "camera.fill")
                                .font(.system(size: 8.5))
                                .foregroundStyle(checkpoint.automatic ? Theme.info : Theme.textTertiary)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(checkpoint.reason)
                                    .font(.system(size: 9.5))
                                    .foregroundStyle(Theme.textSecondary)
                                    .lineLimit(1)
                                Text("\(checkpoint.shortCommit) · \(checkpoint.fileCount) files")
                                    .monoText(8.5)
                                    .foregroundStyle(Theme.textTertiary)
                            }
                            Spacer(minLength: 4)
                            Text(checkpoint.createdAt, format: .dateTime.hour().minute())
                                .monoText(8.5)
                                .foregroundStyle(Theme.textTertiary)
                        }
                    }
                }

                if let error = app.gitCheckpoints.lastError ?? actionError {
                    Text(error)
                        .font(.system(size: 9.5))
                        .foregroundStyle(Theme.danger)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if let rollbackMessage {
                    Text(rollbackMessage)
                        .font(.system(size: 9.5))
                        .foregroundStyle(Theme.positive)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .studioCard()
    }

    // MARK: - Actions

    private func initialize() async {
        guard !didInitialize else { return }
        await app.detectCLIs()
        let configured = app.settings.studioProjectPath.trimmingCharacters(in: .whitespacesAndNewlines)
        if !configured.isEmpty {
            projectPath = configured
        } else if let engine = app.engineStatuses.values.first?.session.projectPath {
            projectPath = engine
        } else {
            projectPath = NSHomeDirectory()
        }
        launch = firstInstalledLaunch()
        didInitialize = true
        restart()
        repositoryRoot = await GitCheckpointService.shared.repositoryRoot(for: projectPath)
    }

    private func commitProjectPath() {
        let expanded = (projectPath as NSString).expandingTildeInPath
        projectPath = expanded
        app.settings.studioProjectPath = expanded
        restart()
    }

    private func chooseProjectFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.prompt = "Use Project"
        panel.directoryURL = URL(fileURLWithPath: projectPath.isEmpty ? NSHomeDirectory() : projectPath)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        projectPath = url.path
        app.settings.studioProjectPath = url.path
        restart()
    }

    private func restart() {
        guard !projectPath.isEmpty else { return }
        rollbackMessage = nil
        actionError = nil
        restartToken = UUID()
        isRunning = true
    }

    private func createCheckpoint() async {
        _ = await app.gitCheckpoints.checkpoint(
            projectPath: projectPath,
            reason: "Manual Studio checkpoint",
            automatic: false
        )
    }

    private func rollbackLatest() async {
        guard let latestCheckpoint else { return }
        if let report = await app.gitCheckpoints.rollback(latestCheckpoint) {
            rollbackMessage = report.message
        }
    }

    // MARK: - Helpers

    private var proxyBaseURL: String {
        "http://127.0.0.1:\(app.runningPort ?? UInt16(clamping: app.settings.port))"
    }

    private var lastRecord: TrafficRecord? {
        app.traffic.first
    }

    private var estimatedTokenLabel: String {
        let bytes = lastRecord?.payloadBytes ?? 0
        return (bytes / 4).formatted()
    }

    private var streamingCount: Int {
        app.traffic.filter { $0.outcome == .inFlight }.count
    }

    private var errorCount: Int {
        app.traffic.filter { $0.outcome == .upstreamError || $0.outcome == .clientError }.count
    }

    private var engineStatuses: [EngineBridgeStatus] {
        app.engineStatuses.values.sorted {
            if $0.state.sortRank == $1.state.sortRank {
                return $0.updatedAt > $1.updatedAt
            }
            return $0.state.sortRank < $1.state.sortRank
        }
    }

    private var projectCheckpoints: [GitCheckpoint] {
        guard let repositoryRoot else { return [] }
        return app.gitCheckpoints.checkpoints.filter { $0.repositoryPath == repositoryRoot }
    }

    private var latestCheckpoint: GitCheckpoint? {
        projectCheckpoints.first
    }

    private var terminalConfiguration: StudioTerminalConfiguration {
        let expanded = (projectPath as NSString).expandingTildeInPath
        var environment = ProcessInfo.processInfo.environment
        let base = proxyBaseURL
        environment["ANTHROPIC_BASE_URL"] = base
        environment["ANTHROPIC_API_KEY"] = "deepcode-bridge"
        environment["ANTHROPIC_AUTH_TOKEN"] = "deepcode-bridge"
        environment["ANTHROPIC_MODEL"] = app.settings.globalOverrideModel
        environment["OPENAI_BASE_URL"] = base + "/v1"
        environment["OPENAI_API_KEY"] = "deepcode-bridge"
        environment["OPENAI_MODEL"] = app.settings.globalOverrideModel
        environment["DEEPCODEBRIDGE_BASE_URL"] = base
        environment["DEEPCODEBRIDGE_MODEL"] = app.settings.globalOverrideModel
        environment["TERM"] = "xterm-256color"
        environment["COLORTERM"] = "truecolor"
        environment["TERM_PROGRAM"] = "DeepCodeBridge"
        let path = environment["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        if !path.contains("/opt/homebrew/bin") {
            environment["PATH"] = "/opt/homebrew/bin:/usr/local/bin:" + path
        }
        let flattened = environment
            .map { "\($0.key)=\($0.value)" }
            .sorted()

        if launch == .shell {
            return StudioTerminalConfiguration(
                projectPath: expanded,
                executable: "/bin/zsh",
                arguments: ["-l"],
                environment: flattened,
                title: "DeepCodeBridge Studio"
            )
        }

        let tool = launch.tool
        let status = tool.map { app.status(for: $0) }
        if let status, status.installed, let executable = status.path, !executable.isEmpty {
            return StudioTerminalConfiguration(
                projectPath: expanded,
                executable: executable,
                arguments: [],
                environment: flattened,
                title: launch.title
            )
        }
        return StudioTerminalConfiguration(
            projectPath: expanded,
            executable: "/bin/zsh",
            arguments: ["-lc", "printf '\033[31m\(launch.title) is not installed.\033[0m Install it from the CLIs tab.\n'; exec /bin/zsh -l"],
            environment: flattened,
            title: "DeepCodeBridge Studio"
        )
    }

    private func optionIsInstalled(_ option: StudioLaunch) -> Bool {
        guard let tool = option.tool else { return false }
        return app.status(for: tool).installed
    }

    private func firstInstalledLaunch() -> StudioLaunch {
        for option in [StudioLaunch.claude, .opencode, .codex] where optionIsInstalled(option) {
            return option
        }
        return .shell
    }

    private func sessionMetric(_ title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .monoText(15, weight: .medium)
                .foregroundStyle(Theme.textPrimary)
            Text(title)
                .monoText(8, weight: .medium)
                .tracking(0.5)
                .foregroundStyle(Theme.textTertiary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func engineTint(_ state: EngineBridgeState) -> Color {
        switch state {
        case .ready: Theme.positive
        case .configuring: Theme.info
        case .detected: Theme.textSecondary
        case .failed: Theme.danger
        }
    }
}

enum StudioLaunch: String, CaseIterable, Identifiable {
    case shell
    case claude
    case opencode
    case codex

    var id: String { rawValue }

    var title: String {
        switch self {
        case .shell: "Shell"
        case .claude: "Claude Code"
        case .opencode: "OpenCode"
        case .codex: "Codex CLI"
        }
    }

    var symbol: String {
        switch self {
        case .shell: "terminal"
        case .claude: "c.circle"
        case .opencode: "chevron.left.forwardslash.chevron.right"
        case .codex: "terminal.fill"
        }
    }

    var tool: CLITool? {
        guard self != .shell else { return nil }
        return CLIToolCatalog.tools.first { $0.id == rawValue }
    }
}

private extension View {
    func studioCard() -> some View {
        padding(12)
            .background(Theme.elevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Theme.border, lineWidth: 1)
            )
    }
}
