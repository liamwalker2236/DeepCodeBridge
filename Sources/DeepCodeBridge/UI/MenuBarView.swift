import AppKit
import SwiftUI

public struct MenuBarView: View {
    @Environment(AppState.self) private var app
    @Environment(\.openWindow) private var openWindow

    public init() {}

    public var body: some View {
        VStack(spacing: 0) {
            header
            DividerLine()
            content
            DividerLine()
            footer
        }
        .frame(width: 320)
        .background(Theme.background)
        .preferredColorScheme(.dark)
    }

    private var header: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Theme.elevated)
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(Theme.border, lineWidth: 1)
                    )
                Image(systemName: "point.3.connected.trianglepath.dotted")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.textPrimary)
            }
            .frame(width: 28, height: 28)

            VStack(alignment: .leading, spacing: 1) {
                Text("DeepCodeBridge")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                HStack(spacing: 5) {
                    ServerStateDot(app.serverState)
                    Text(app.serverState.isRunning ? "Running on :" + String(app.runningPort ?? 0) : app.serverState.label)
                        .font(.system(size: 9))
                        .foregroundStyle(Theme.textTertiary)
                }
            }
            Spacer()
            Button {
                openDashboard()
            } label: {
                Image(systemName: "macwindow")
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.textSecondary)
            }
            .buttonStyle(IconButtonStyle())
            .help("Open Dashboard")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 13) {
            EngineBridgeCard(compact: true)

            VStack(alignment: .leading, spacing: 6) {
                Text("Routing preset")
                    .monoText(8.5, weight: .medium)
                    .textCase(.uppercase)
                    .tracking(0.5)
                    .foregroundStyle(Theme.textTertiary)
                HStack(spacing: 6) {
                    ForEach(RoutingPreset.allCases) { preset in
                        let selected = app.settings.currentRoutingPreset == preset
                        Button {
                            app.applyRoutingPreset(preset)
                        } label: {
                            Text(preset.shortTitle)
                                .lineLimit(1)
                        }
                        .buttonStyle(
                            selected
                                ? AnyButtonStyle(InvertedActionButtonStyle(compact: true))
                                : AnyButtonStyle(SecondaryActionButtonStyle(compact: true))
                        )
                        .help(preset.title)
                    }
                }
            }

            HStack(spacing: 8) {
                Text(app.localBaseURL)
                    .monoText(10.5, weight: .medium)
                    .foregroundStyle(Theme.textPrimary)
                    .textSelection(.enabled)
                CopyButton(app.localBaseURL, label: "")
                Spacer()
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Model")
                        .monoText(8.5, weight: .medium)
                        .textCase(.uppercase)
                        .tracking(0.5)
                        .foregroundStyle(Theme.textTertiary)
                    Spacer()
                    Text(app.settings.globalOverrideEnabled ? "Override" : "Automatic")
                        .monoText(8.5)
                        .foregroundStyle(app.settings.globalOverrideEnabled ? Theme.positive : Theme.textTertiary)
                }

                MatteSelect(
                    selection: Binding(
                        get: { app.settings.globalOverrideEnabled ? app.settings.globalOverrideModel : "" },
                        set: { value in
                            if value.isEmpty {
                                app.setGlobalOverrideEnabled(false)
                            } else {
                                app.switchGlobalModel(value)
                            }
                        }
                    ),
                    options: [(value: "", label: "Automatic (catalog default)")]
                        + ModelCatalog.models.map { (value: $0.id, label: $0.displayName) },
                    width: nil
                )
            }

            HStack(spacing: 8) {
                Button {
                    Task {
                        if app.serverState.isRunning {
                            app.stopServer()
                        } else {
                            await app.startServer()
                        }
                    }
                } label: {
                    Label(app.serverState.isRunning ? "Stop bridge" : "Start bridge",
                          systemImage: app.serverState.isRunning ? "stop.fill" : "play.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(app.serverState.isRunning ? AnyButtonStyle(SecondaryActionButtonStyle()) : AnyButtonStyle(PrimaryActionButtonStyle()))

                Button {
                    Task { await app.checkHealth() }
                } label: {
                    if app.isCheckingHealth {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                .buttonStyle(SecondaryActionButtonStyle())
                .help("Check DeepAI session")
            }

            HStack(spacing: 6) {
                Circle()
                    .fill(healthColor)
                    .frame(width: 5, height: 5)
                Text(app.health.state.label)
                    .font(.system(size: 9.5))
                    .foregroundStyle(Theme.textSecondary)
                Text("·")
                    .foregroundStyle(Theme.textTertiary)
                Text(app.hasAPIKey ? app.maskedAPIKey : "No API key")
                    .monoText(8.5)
                    .foregroundStyle(Theme.textTertiary)
                    .lineLimit(1)
                Spacer()
            }

            Button {
                openDashboard()
            } label: {
                Label("Launch Dashboard", systemImage: "rectangle.grid.1x2")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(SecondaryActionButtonStyle())
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 13)
    }

    private var footer: some View {
        HStack {
            Text("v\(AppInfo.version)")
                .monoText(8.5)
                .foregroundStyle(Theme.textTertiary)
            Text("·")
                .foregroundStyle(Theme.textTertiary)
            Text("\(app.traffic.count) requests")
                .monoText(8.5)
                .foregroundStyle(Theme.textTertiary)
            Spacer()
            Button("Quit") {
                app.shutdown()
                NSApp.terminate(nil)
            }
            .buttonStyle(.plain)
            .font(.system(size: 9.5))
            .foregroundStyle(Theme.textSecondary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
    }

    private var healthColor: Color {
        switch app.health.state {
        case .healthy: Theme.positive
        case .degraded, .checking: Theme.warning
        case .unauthorized, .unreachable: Theme.danger
        case .unknown: Theme.textTertiary
        }
    }

    private func openDashboard() {
        NSApp.activate(ignoringOtherApps: true)
        openWindow(id: "main")
        NSApp.activate(ignoringOtherApps: true)
    }
}

/// Type-erased button style so the menu bar action can switch prominence.
struct AnyButtonStyle: ButtonStyle {
    private let makeBodyClosure: (Configuration) -> AnyView

    init<S: ButtonStyle>(_ style: S) {
        makeBodyClosure = { configuration in
            AnyView(style.makeBody(configuration: configuration))
        }
    }

    func makeBody(configuration: Configuration) -> some View {
        makeBodyClosure(configuration)
    }
}
