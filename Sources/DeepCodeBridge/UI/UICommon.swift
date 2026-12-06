import AppKit
import SwiftUI

public enum SidebarItem: String, CaseIterable, Identifiable, Hashable {
    case dashboard
    case studio
    case models
    case clis
    case plugins
    case skills
    case inspector
    case settings

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .dashboard: "Dashboard"
        case .studio: "Studio"
        case .models: "Models"
        case .clis: "CLIs"
        case .plugins: "Plugins & MCP"
        case .skills: "Skills"
        case .inspector: "Inspector"
        case .settings: "Settings"
        }
    }

    public var symbol: String {
        switch self {
        case .dashboard: "square.grid.2x2"
        case .studio: "macwindow.and.cursorarrow"
        case .models: "cpu"
        case .clis: "terminal"
        case .plugins: "puzzlepiece.extension"
        case .skills: "book.closed"
        case .inspector: "waveform.path.ecg"
        case .settings: "slider.horizontal.3"
        }
    }

    public var section: String {
        switch self {
        case .dashboard: "BRIDGE"
        case .studio: "WORKSPACE"
        case .models: "BRIDGE"
        case .clis, .plugins, .skills: "INTEGRATIONS"
        case .inspector: "OBSERVE"
        case .settings: "SYSTEM"
        }
    }
}

public enum UIFormat {
    public static func color(hex: String) -> Color {
        Color(hex: UInt32(hex.trimmingCharacters(in: CharacterSet(charactersIn: "#")), radix: 16) ?? 0x8A8A93)
    }

    public static func sourceColor(_ source: CLISource) -> Color {
        color(hex: source.accent)
    }

    public static func bytes(_ value: Int) -> String {
        if value < 1_024 { return "\(value) B" }
        if value < 1_048_576 { return String(format: "%.1f KB", Double(value) / 1_024) }
        return String(format: "%.2f MB", Double(value) / 1_048_576)
    }

    public static func relative(_ date: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter.localizedString(for: date, relativeTo: Date())
    }

    public static func time(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .standard)
    }

    public static func shortPath(_ path: String) -> String {
        path.replacingOccurrences(of: NSHomeDirectory(), with: "~")
    }
}

public func copyToPasteboard(_ text: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
}

public struct CopyButton: View {
    public let text: String
    public var label: String = "Copy"

    public init(_ text: String, label: String = "Copy") {
        self.text = text
        self.label = label
    }

    public var body: some View {
        Button {
            copyToPasteboard(text)
        } label: {
            Label(label, systemImage: "doc.on.doc")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(Theme.textSecondary)
        }
        .buttonStyle(.plain)
        .help("Copy to clipboard")
    }
}

public struct PageHeader: View {
    public let title: String
    public let subtitle: String
    public var trailing: AnyView?

    public init(_ title: String, subtitle: String) {
        self.title = title
        self.subtitle = subtitle
        self.trailing = nil
    }

    public init<T: View>(_ title: String, subtitle: String, @ViewBuilder trailing: () -> T) {
        self.title = title
        self.subtitle = subtitle
        self.trailing = AnyView(trailing())
    }

    public var body: some View {
        HStack(alignment: .center, spacing: 20) {
            VStack(alignment: .leading, spacing: 5) {
                Text(title)
                    .font(.system(size: 24, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.textPrimary)
                Text(subtitle)
                    .font(.system(size: 12.5))
                    .foregroundStyle(Theme.textSecondary)
            }
            Spacer(minLength: 16)
            trailing
        }
    }
}

public struct SourcePill: View {
    public let source: CLISource

    public init(_ source: CLISource) {
        self.source = source
    }

    public var body: some View {
        HStack(spacing: 5) {
            Image(systemName: source.symbolName)
                .font(.system(size: 9, weight: .semibold))
            Text(source.shortName)
                .monoText(9.5, weight: .medium)
        }
        .foregroundStyle(UIFormat.sourceColor(source))
        .padding(.horizontal, 7)
        .padding(.vertical, 3.5)
        .background(UIFormat.sourceColor(source).opacity(0.10), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .strokeBorder(UIFormat.sourceColor(source).opacity(0.18), lineWidth: 1)
        )
    }
}

public struct ServerStateDot: View {
    public let state: LocalServerState

    public init(_ state: LocalServerState) {
        self.state = state
    }

    private var dotState: StatusDot.State {
        switch state {
        case .running: .running
        case .starting: .starting
        case .stopped: .stopped
        case .failed: .error
        }
    }

    public var body: some View {
        StatusDot(state: dotState, size: 7)
    }
}

public struct DividerLine: View {
    public init() {}
    public var body: some View {
        Rectangle().fill(Theme.borderSoft).frame(height: 1)
    }
}
