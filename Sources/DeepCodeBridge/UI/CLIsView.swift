import AppKit
import SwiftUI

public struct CLIsView: View {
    @Environment(AppState.self) private var app
    @State private var showConsole = false
    @State private var openCode = OpenCodeManager()

    public init() {}

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                PageHeader("CLIs", subtitle: "Detect, install, and point each coding agent at the bridge.") {
                    HStack(spacing: 9) {
                        Button {
                            Task { await app.detectCLIs() }
                        } label: {
                            if app.isDetectingCLIs {
                                ProgressView().controlSize(.small)
                            } else {
                                Label("Scan", systemImage: "arrow.clockwise")
                            }
                        }
                        .buttonStyle(SecondaryActionButtonStyle())
                        .disabled(app.isDetectingCLIs)

                        Button {
                            _ = app.syncAllConfigs()
                        } label: {
                            Label("Configure all", systemImage: "wand.and.stars")
                        }
                        .buttonStyle(PrimaryActionButtonStyle())
                    }
                }

                notice

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 430), spacing: 14)], spacing: 14) {
                    ForEach(app.cliStatuses) { status in
                        cliCard(status)
                    }
                }

                openCodeSection
            }
            .padding(Theme.pagePadding)
        }
        .background(Theme.background)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if showConsole || app.isInstalling || !app.installLog.isEmpty {
                consoleDrawer
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.2), value: showConsole)
        .onChange(of: app.isInstalling) { _, installing in
            if installing { showConsole = true }
        }
        .task { await openCode.refresh() }
    }

    private var openCodeSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeading(
                "OpenCode 2 runtime",
                subtitle: "CLI settings, the background daemon, and native Code Mode."
            ) {
                HStack(spacing: 8) {
                    if openCode.isWorking { ProgressView().controlSize(.small) }
                    Button {
                        Task { await openCode.refresh() }
                    } label: {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(SecondaryActionButtonStyle(compact: true))
                    .disabled(openCode.isWorking)
                }
            }

            HStack(alignment: .top, spacing: 10) {
                runtimeCard(
                    title: "CLI settings",
                    subtitle: "cli.json",
                    symbol: "doc.badge.gearshape",
                    tint: openCode.cliConfigValid ? Theme.positive : Theme.warning,
                    badge: openCode.cliConfigValid ? "Valid" : (openCode.cliConfigExists ? "Invalid" : "Missing")
                ) {
                    Text(openCode.cliConfigPath)
                        .monoText(8.5)
                        .foregroundStyle(Theme.textTertiary)
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                    if let schema = openCode.cliSchema {
                        Text(schema)
                            .monoText(8.5)
                            .foregroundStyle(Theme.textTertiary)
                            .lineLimit(1)
                    }
                    Button("Ensure v2 schema") { openCode.ensureCLIConfig() }
                        .buttonStyle(SecondaryActionButtonStyle(compact: true))
                }

                runtimeCard(
                    title: "Daemon",
                    subtitle: openCode.daemonURL ?? "Background service",
                    symbol: "bolt.horizontal.circle",
                    tint: openCode.daemonRunning ? Theme.positive : Theme.textTertiary,
                    badge: openCode.daemonRunning ? "Running" : "Stopped"
                ) {
                    Text("opencode service")
                        .monoText(8.5)
                        .foregroundStyle(Theme.textTertiary)
                    HStack(spacing: 6) {
                        if openCode.daemonRunning {
                            Button("Restart") { Task { await openCode.restartDaemon() } }
                                .buttonStyle(SecondaryActionButtonStyle(compact: true))
                            Button("Stop") { Task { await openCode.stopDaemon() } }
                                .buttonStyle(SecondaryActionButtonStyle(compact: true))
                        } else {
                            Button("Start daemon") { Task { await openCode.startDaemon() } }
                                .buttonStyle(PrimaryActionButtonStyle(compact: true))
                        }
                    }
                    .disabled(openCode.isWorking)
                }

                runtimeCard(
                    title: "Code Mode",
                    subtitle: openCode.version ?? "OpenCode 2",
                    symbol: "chevron.left.forwardslash.chevron.right",
                    tint: openCode.codeModeAvailable ? Theme.info : Theme.warning,
                    badge: openCode.codeModeAvailable ? "Native execute" : "Unavailable"
                ) {
                    Text(openCode.codeModeDetail)
                        .font(.system(size: 9.5))
                        .foregroundStyle(Theme.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if let error = openCode.lastError {
                Text(error)
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.danger)
                    .fixedSize(horizontal: false, vertical: true)
            } else if let message = openCode.lastMessage {
                Text(message)
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.positive)
            }
        }
        .padding(14)
        .background(Theme.elevated, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                .strokeBorder(Theme.border, lineWidth: 1)
        )
    }

    @ViewBuilder
    private func runtimeCard<Content: View>(
        title: String,
        subtitle: String,
        symbol: String,
        tint: Color,
        badge: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(tint)
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                Spacer(minLength: 3)
                Badge(badge, tint: tint)
            }
            Text(subtitle)
                .font(.system(size: 9.5))
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1)
                .truncationMode(.middle)
            content()
            Spacer(minLength: 0)
        }
        .padding(11)
        .frame(maxWidth: .infinity, minHeight: 132, alignment: .topLeading)
        .background(Theme.inset.opacity(0.8), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(Theme.borderSoft, lineWidth: 1)
        )
    }

    private var notice: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "info.circle")
                .font(.system(size: 11))
                .foregroundStyle(Theme.info)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 3) {
                Text("Configurations are written with automatic backups")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.textPrimary)
                Text("DeepCodeBridge patches only its own keys. Existing settings, providers, and MCP servers stay intact. Backups live in Application Support/DeepCodeBridge/Backups.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(Theme.elevated.opacity(0.65), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(Theme.borderSoft, lineWidth: 1)
        )
    }

    private func cliCard(_ status: CLIStatus) -> some View {
        let tool = status.tool
        let effective = app.effectiveModel(for: tool.source)
        let isActive = app.activeInstallID == tool.id && app.isInstalling
        let verification = app.verificationResults[tool.id]
        let isVerifying = app.verifyingIDs.contains(tool.id)
        let change = app.lastConfigChange?.toolID == tool.id ? app.lastConfigChange : nil

        return VStack(alignment: .leading, spacing: 13) {
            HStack(alignment: .top, spacing: 11) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(UIFormat.color(hex: tool.accent).opacity(0.12))
                    Image(systemName: tool.symbol)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(UIFormat.color(hex: tool.accent))
                }
                .frame(width: 36, height: 36)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 7) {
                        Text(tool.displayName)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Theme.textPrimary)
                        if status.installed {
                            Badge("Installed", tint: Theme.positive)
                        } else {
                            Badge("Missing", tint: Theme.textTertiary)
                        }
                    }
                    Text(tool.tagline)
                        .font(.system(size: 10.5))
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                Button {
                    NSWorkspace.shared.open(tool.docsURL)
                } label: {
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(Theme.textTertiary)
                }
                .buttonStyle(.plain)
                .help("Open documentation")
            }

            VStack(alignment: .leading, spacing: 5) {
                infoRow("Binary", status.path.map(UIFormat.shortPath) ?? "Not found in PATH")
                infoRow("Version", status.version ?? "—")
                infoRow("Config", tool.homeRelativeConfigPath)
                infoRow("Routes to", effective.displayName)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.inset, in: RoundedRectangle(cornerRadius: 7, style: .continuous))

            HStack(spacing: 7) {
                configBadge(status.configState)
                if app.settings.cliOverrides[tool.source.rawValue] != nil {
                    Badge("Pinned", tint: Theme.info)
                }
                Spacer()
                if isActive {
                    HStack(spacing: 5) {
                        ProgressView().controlSize(.mini)
                        Text("Installing…")
                            .monoText(9)
                            .foregroundStyle(Theme.warning)
                    }
                }
            }

            if let verification {
                verificationBanner(verification)
            }
            if let change {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle")
                        .font(.system(size: 9))
                    Text(change.summary)
                        .font(.system(size: 10))
                        .lineLimit(2)
                    Spacer(minLength: 0)
                }
                .foregroundStyle(Theme.positive)
            }

            HStack(spacing: 7) {
                Button {
                    app.install(tool: tool, update: status.installed)
                    showConsole = true
                } label: {
                    Label(status.installed ? "Update" : "Install", systemImage: "arrow.down.circle")
                }
                .buttonStyle(SecondaryActionButtonStyle())
                .disabled(app.isInstalling)

                Button {
                    _ = app.configure(tool: tool)
                } label: {
                    Label("Configure", systemImage: "slider.horizontal.3")
                }
                .buttonStyle(PrimaryActionButtonStyle())

                Spacer(minLength: 0)

                Button {
                    app.verify(tool: tool)
                } label: {
                    if isVerifying {
                        ProgressView().controlSize(.small)
                    } else {
                        Label("Verify", systemImage: "bolt.horizontal")
                    }
                }
                .buttonStyle(SecondaryActionButtonStyle())
                .disabled(!app.serverState.isRunning || isVerifying)
                .help(app.serverState.isRunning ? "Send a real forced tool call through the bridge" : "Start the bridge first")
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.elevated, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                .strokeBorder(isActive ? Theme.warning.opacity(0.4) : Theme.border, lineWidth: 1)
        )
    }

    private func infoRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label)
                .monoText(8.5, weight: .medium)
                .textCase(.uppercase)
                .tracking(0.4)
                .foregroundStyle(Theme.textTertiary)
                .frame(width: 52, alignment: .leading)
            Text(value)
                .monoText(9.5)
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
            Spacer(minLength: 0)
        }
    }

    private func configBadge(_ state: CLIConfigState) -> some View {
        let color: Color = switch state {
        case .configured: Theme.positive
        case .notConfigured: Theme.warning
        case .unknown: Theme.textTertiary
        }
        return Badge(state.label, tint: color)
    }

    private func verificationBanner(_ result: VerificationResult) -> some View {
        HStack(alignment: .top, spacing: 7) {
            Image(systemName: result.success ? "checkmark.seal.fill" : "xmark.octagon.fill")
                .font(.system(size: 10))
                .foregroundStyle(result.success ? Theme.positive : Theme.danger)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 2) {
                Text(result.message)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(result.success ? Theme.positive : Theme.danger)
                    .fixedSize(horizontal: false, vertical: true)
                Text(result.detail.isEmpty ? "HTTP \(result.httpStatus ?? 0) · \(result.latencyMilliseconds) ms" : result.detail)
                    .monoText(8.5)
                    .foregroundStyle(Theme.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                    .lineLimit(3)
            }
            Spacer(minLength: 0)
        }
        .padding(8)
        .background(
            (result.success ? Theme.positive : Theme.danger).opacity(0.07),
            in: RoundedRectangle(cornerRadius: 6, style: .continuous)
        )
    }

    // MARK: - Console

    private var consoleDrawer: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "terminal")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Theme.textTertiary)
                Text("Installer console")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                if let id = app.activeInstallID,
                   let tool = CLIToolCatalog.tools.first(where: { $0.id == id }) {
                    Text(tool.displayName)
                        .monoText(9)
                        .foregroundStyle(Theme.textTertiary)
                }
                if app.isInstalling {
                    ProgressView().controlSize(.mini)
                } else if let result = app.lastInstallResult {
                    Badge(result.succeeded ? "Success" : "Failed", tint: result.succeeded ? Theme.positive : Theme.danger)
                }
                Spacer()
                Button("Clear") { app.clearInstallLog() }
                    .font(.system(size: 10))
                    .buttonStyle(.plain)
                    .foregroundStyle(Theme.textSecondary)
                Button {
                    showConsole = false
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                }
                .buttonStyle(IconButtonStyle())
                .help("Collapse console")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)

            DividerLine()

            ScrollViewReader { proxy in
                ScrollView {
                    Text(app.installLog.isEmpty ? "Run Install or Update to stream output here." : app.installLog)
                        .monoText(9.5)
                        .foregroundStyle(app.installLog.isEmpty ? Theme.textTertiary : Theme.textPrimary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                        .id("console-bottom")
                }
                .frame(height: 150)
                .background(Theme.inset)
                .onChange(of: app.installLog.count) { _, _ in
                    withAnimation(.linear(duration: 0.08)) {
                        proxy.scrollTo("console-bottom", anchor: .bottom)
                    }
                }
            }
        }
        .background(Theme.elevated)
        .overlay(alignment: .top) { DividerLine() }
    }
}
