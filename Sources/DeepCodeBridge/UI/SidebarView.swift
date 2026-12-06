import SwiftUI

public struct SidebarView: View {
    @Environment(AppState.self) private var app
    @Binding var selection: SidebarItem

    public init(selection: Binding<SidebarItem>) {
        _selection = selection
    }

    public var body: some View {
        VStack(spacing: 0) {
            brand
            DividerLine()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(sections, id: \.self) { section in
                        VStack(alignment: .leading, spacing: 5) {
                            Text(section)
                                .monoText(9, weight: .semibold)
                                .tracking(0.9)
                                .foregroundStyle(Theme.textTertiary)
                                .padding(.horizontal, 12)
                            ForEach(SidebarItem.allCases.filter { $0.section == section }) { item in
                                sidebarButton(item)
                            }
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.top, 16)
                .padding(.bottom, 20)
            }
            .scrollIndicators(.hidden)
            Spacer(minLength: 0)
            DividerLine()
            footer
        }
        .background(Theme.sidebar)
    }

    private var sections: [String] {
        var ordered: [String] = []
        for item in SidebarItem.allCases where !ordered.contains(item.section) {
            ordered.append(item.section)
        }
        return ordered
    }

    private var brand: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color(hex: 0x2A2A32), Color(hex: 0x17171C)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Theme.border, lineWidth: 1)
                    )
                Image(systemName: "point.3.connected.trianglepath.dotted")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
            }
            .frame(width: 30, height: 30)

            VStack(alignment: .leading, spacing: 1) {
                Text("DeepCodeBridge")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                Text("LOCAL API BRIDGE")
                    .monoText(8.5, weight: .medium)
                    .tracking(0.8)
                    .foregroundStyle(Theme.textTertiary)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 16)
    }

    private func sidebarButton(_ item: SidebarItem) -> some View {
        Button {
            withAnimation(.easeOut(duration: 0.16)) { selection = item }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: item.symbol)
                    .font(.system(size: 11.5, weight: .medium))
                    .frame(width: 17)
                    .foregroundStyle(selection == item ? Theme.textPrimary : Theme.textTertiary)
                Text(item.title)
                    .font(.system(size: 12, weight: selection == item ? .medium : .regular))
                    .foregroundStyle(selection == item ? Theme.textPrimary : Theme.textSecondary)
                Spacer(minLength: 4)
                if item == .inspector, !app.traffic.isEmpty {
                    Text("\(app.traffic.count)")
                        .monoText(9, weight: .medium)
                        .foregroundStyle(selection == item ? Theme.textPrimary : Theme.textTertiary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(Theme.inset, in: Capsule())
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(selection == item ? Theme.elevated : Color.clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(selection == item ? Theme.border : Color.clear, lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                ServerStateDot(app.serverState)
                Text(app.serverState.isRunning ? "Proxy running" : app.serverState.label)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Theme.textSecondary)
                Spacer(minLength: 0)
                if let port = app.runningPort {
                    Text(":" + String(port))
                        .monoText(9.5)
                        .foregroundStyle(Theme.textTertiary)
                }
            }
            HStack(spacing: 6) {
                Circle()
                    .fill(healthColor)
                    .frame(width: 5, height: 5)
                Text(app.health.state.label)
                    .font(.system(size: 9.5))
                    .foregroundStyle(Theme.textTertiary)
                Spacer()
                Text("v\(AppInfo.version)")
                    .monoText(9)
                    .foregroundStyle(Theme.textTertiary)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
    }

    private var healthColor: Color {
        switch app.health.state {
        case .healthy: Theme.positive
        case .degraded, .checking: Theme.warning
        case .unauthorized, .unreachable: Theme.danger
        case .unknown: Theme.textTertiary
        }
    }
}
