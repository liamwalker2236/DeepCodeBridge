import AppKit
import SwiftUI

public struct MainWindow: View {
    @Environment(AppState.self) private var app
    @State private var selection: SidebarItem

    public init() {
        let initial = ProcessInfo.processInfo.environment["DCB_INITIAL_TAB"]
        _selection = State(initialValue: initial.flatMap(SidebarItem.init(rawValue:)) ?? .dashboard)
    }

    public var body: some View {
        NavigationSplitView {
            SidebarView(selection: $selection)
                .navigationSplitViewColumnWidth(min: 212, ideal: 232, max: 270)
        } detail: {
            ZStack {
                Theme.background.ignoresSafeArea()
                detailContent
                    .id(selection)
                    .transition(.opacity)
            }
        }
        .navigationSplitViewStyle(.balanced)
        .background(Theme.background)
        .toolbarBackground(Theme.background, for: .windowToolbar)
        .toolbarBackground(.visible, for: .windowToolbar)
        .frame(minWidth: 1_100, minHeight: 720)
        .overlay(alignment: .bottom) {
            if let error = app.lastError {
                ErrorToast(message: error) {
                    app.lastError = nil
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 18)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.18), value: app.lastError)
        .preferredColorScheme(.dark)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
            app.shutdown()
        }
    }

    @ViewBuilder
    private var detailContent: some View {
        switch selection {
        case .dashboard:
            DashboardView(selection: $selection)
        case .studio:
            StudioView()
        case .models:
            ModelsView()
        case .clis:
            CLIsView()
        case .plugins:
            PluginsView()
        case .skills:
            SkillsView()
        case .inspector:
            InspectorView()
        case .settings:
            SettingsView()
        }
    }
}

private struct ErrorToast: View {
    let message: String
    let dismiss: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(Theme.warning)
                .font(.system(size: 12))
            Text(message)
                .font(.system(size: 11.5))
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(3)
            Spacer(minLength: 12)
            Button(action: dismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Theme.textSecondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(Theme.elevated.opacity(0.97), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Theme.warning.opacity(0.35), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.35), radius: 18, y: 8)
        .frame(maxWidth: 760)
    }
}
