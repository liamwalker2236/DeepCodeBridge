import SwiftUI

/// Active Engine Bridge card, shared by the dashboard and the menu bar
/// popover. The compact variant keeps the same status language without the
/// setup console or model picker.
public struct EngineBridgeCard: View {
    @Environment(AppState.self) private var app
    public var compact: Bool
    @State private var logSessionID: String?
    @State private var showLog = false

    public init(compact: Bool = false) {
        self.compact = compact
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: compact ? 9 : 12) {
            header
            if app.activeEngineStatuses.isEmpty {
                emptyState
            } else {
                ForEach(compact ? Array(app.activeEngineStatuses.prefix(2)) : app.activeEngineStatuses) { status in
                    row(status)
                }
                if compact, app.activeEngineStatuses.count > 2 {
                    Text("+\(app.activeEngineStatuses.count - 2) more in Dashboard")
                        .font(.system(size: 8.5))
                        .foregroundStyle(Theme.textTertiary)
                }
            }
        }
        .padding(compact ? 11 : 16)
        .background(Theme.elevated, in: RoundedRectangle(cornerRadius: compact ? 9 : Theme.cardRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: compact ? 9 : Theme.cardRadius, style: .continuous)
                .strokeBorder(Theme.border, lineWidth: 1)
        )
        .animation(.easeInOut(duration: 0.2), value: app.activeEngineStatuses.map(\.id))
        .sheet(isPresented: $showLog) {
            EngineSetupSheet(sessionID: logSessionID ?? "")
                .environment(app)
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Theme.inset)
                Image(systemName: "gamecontroller.fill")
                    .font(.system(size: compact ? 9 : 10.5, weight: .medium))
                    .foregroundStyle(Theme.textPrimary)
            }
            .frame(width: compact ? 22 : 28, height: compact ? 22 : 28)

            VStack(alignment: .leading, spacing: 1) {
                Text("Active Engine Bridge")
                    .font(.system(size: compact ? 10 : 11.5, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                Text(compact ? "Unity · Unreal · Godot" : "Detects open editors and prepares each project for AI.")
                    .font(.system(size: compact ? 8 : 9.5))
                    .foregroundStyle(Theme.textTertiary)
            }
            Spacer(minLength: 6)
            if app.engineSetupRunning {
                ProgressView()
                    .controlSize(.mini)
                    .tint(Theme.textSecondary)
            } else {
                Circle()
                    .fill(app.activeEngineStatuses.isEmpty ? Theme.textTertiary : Theme.positive)
                    .frame(width: 5, height: 5)
                Text(app.activeEngineStatuses.isEmpty ? "Watching" : "Live")
                    .monoText(8)
                    .foregroundStyle(Theme.textTertiary)
            }
        }
    }

    private var emptyState: some View {
        HStack(spacing: 10) {
            HStack(spacing: 5) {
                ForEach(EngineType.allCases) { engine in
                    Image(systemName: engine.symbolName)
                        .font(.system(size: 9))
                        .foregroundStyle(Theme.textTertiary)
                }
            }
            Text(compact ? "No editor running" : "Open a Unity, Unreal, or Godot project. The bridge appears here automatically.")
                .font(.system(size: compact ? 8.5 : 10))
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.top, 1)
    }

    private func row(_ status: EngineBridgeStatus) -> some View {
        VStack(alignment: .leading, spacing: compact ? 7 : 9) {
            HStack(spacing: 8) {
                EngineGlyph(engine: status.session.engine)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text(status.session.projectName)
                            .font(.system(size: compact ? 10 : 11.5, weight: .semibold))
                            .foregroundStyle(Theme.textPrimary)
                            .lineLimit(1)
                        Text(status.session.engine.shortName)
                            .monoText(7.5, weight: .medium)
                            .foregroundStyle(Theme.textTertiary)
                    }
                    Text(status.session.versionLabel)
                        .monoText(8)
                        .foregroundStyle(Theme.textTertiary)
                        .lineLimit(1)
                }
                Spacer(minLength: 6)
                statusBadge(status)
            }

            HStack(spacing: 6) {
                bridgeChip("Editor Plugin Ready", ready: status.pluginReady, compact: compact)
                bridgeChip("MCP Configured", ready: status.mcpConfigured, compact: compact)
                Spacer(minLength: 0)
            }

            if status.state == .configuring {
                Text(status.log.components(separatedBy: "\n").last ?? "Configuring…")
                    .monoText(8)
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
            } else if status.state != .ready, let error = status.error, !error.isEmpty {
                Text(error)
                    .font(.system(size: 8.5))
                    .foregroundStyle(Theme.warning)
                    .lineLimit(2)
            }

            HStack(spacing: 7) {
                Button {
                    app.launchEngine(status.session)
                } label: {
                    Label("Open AI Terminal", systemImage: "terminal")
                        .font(.system(size: compact ? 9 : 9.5, weight: .medium))
                }
                .buttonStyle(PrimaryActionButtonStyle())
                .disabled(app.serverState.isRunning == false || status.state == .configuring)
                .help(app.serverState.isRunning ? "Open a configured CLI in this project" : "Start the bridge first")

                Button {
                    logSessionID = status.id
                    showLog = true
                } label: {
                    Image(systemName: "text.alignleft")
                        .font(.system(size: 9, weight: .medium))
                }
                .buttonStyle(IconButtonStyle())
                .help("Setup console")

                Button {
                    app.resyncEngine(status.session)
                } label: {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .font(.system(size: 9, weight: .medium))
                }
                .buttonStyle(IconButtonStyle())
                .disabled(status.state == .configuring)
                .help("Re-Sync Project")

                if !compact {
                    Text(status.session.projectPathDisplay)
                        .monoText(8)
                        .foregroundStyle(Theme.textTertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .padding(.leading, 3)
                }
                Spacer(minLength: 0)
            }
        }
        .padding(compact ? 9 : 11)
        .background(Theme.inset.opacity(0.55), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Theme.border.opacity(0.8), lineWidth: 1)
        )
    }

    private func statusBadge(_ status: EngineBridgeStatus) -> some View {
        let tint: Color = switch status.state {
        case .ready: Theme.positive
        case .configuring: Theme.warning
        case .failed: Theme.danger
        case .detected: Theme.textSecondary
        }
        return HStack(spacing: 4) {
            if status.state == .configuring {
                ProgressView().controlSize(.mini).tint(tint)
            } else {
                Circle().fill(tint).frame(width: 4, height: 4)
            }
            Text(status.state.label)
                .monoText(7.5, weight: .medium)
                .foregroundStyle(tint)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(tint.opacity(0.09), in: Capsule())
    }

    private func bridgeChip(_ label: String, ready: Bool, compact: Bool) -> some View {
        HStack(spacing: 4) {
            Image(systemName: ready ? "checkmark.circle.fill" : "circle.dashed")
                .font(.system(size: compact ? 7.5 : 8))
            Text(label)
                .font(.system(size: compact ? 7.5 : 8.5, weight: .medium))
        }
        .foregroundStyle(ready ? Theme.positive : Theme.textTertiary)
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background((ready ? Theme.positive : Theme.textTertiary).opacity(0.06), in: Capsule())
    }
}

private struct EngineGlyph: View {
    let engine: EngineType
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(Theme.background)
            Image(systemName: engine.symbolName)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(Theme.textSecondary)
        }
        .frame(width: 24, height: 24)
        .overlay(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .strokeBorder(Theme.border, lineWidth: 1)
        )
    }
}

public struct EngineSetupSheet: View {
    @Environment(AppState.self) private var app
    @Environment(\.dismiss) private var dismiss
    public let sessionID: String

    public init(sessionID: String) {
        self.sessionID = sessionID
    }

    private var status: EngineBridgeStatus? {
        app.engineStatuses[sessionID]
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                if let status {
                    EngineGlyph(engine: status.session.engine)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Engine setup console")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Theme.textPrimary)
                        Text("\(status.session.projectName) · \(status.session.versionLabel)")
                            .monoText(9)
                            .foregroundStyle(Theme.textTertiary)
                    }
                    Spacer()
                    if status.state == .configuring {
                        ProgressView().controlSize(.small)
                    }
                    Badge(status.state.label.uppercased(), tint: status.state == .ready ? Theme.positive : Theme.textSecondary)
                } else {
                    Text("Engine setup console").font(.system(size: 13, weight: .semibold))
                    Spacer()
                }
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .semibold))
                }
                .buttonStyle(IconButtonStyle())
            }
            .padding(16)
            DividerLine()

            ScrollViewReader { proxy in
                ScrollView {
                    Text(status?.log.isEmpty == false ? (status?.log ?? "") : "Waiting for detection…")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(Theme.textSecondary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                        .id("engine-log-bottom")
                }
                .background(Theme.background)
                .onChange(of: status?.log) { _, _ in
                    proxy.scrollTo("engine-log-bottom", anchor: .bottom)
                }
            }

            DividerLine()
            HStack(spacing: 8) {
                if let status {
                    Text(status.session.projectPathDisplay)
                        .monoText(8)
                        .foregroundStyle(Theme.textTertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    Button("Re-Sync Project") {
                        app.resyncEngine(status.session)
                    }
                    .buttonStyle(SecondaryActionButtonStyle())
                    .disabled(status.state == .configuring)
                    Button("Open AI Terminal") {
                        app.launchEngine(status.session)
                    }
                    .buttonStyle(PrimaryActionButtonStyle())
                    .disabled(status.state == .configuring || !app.serverState.isRunning)
                } else {
                    Spacer()
                }
                Button("Close") { dismiss() }
                    .buttonStyle(SecondaryActionButtonStyle())
            }
            .padding(13)
        }
        .frame(width: 760, height: 540)
        .background(Theme.background)
    }
}
