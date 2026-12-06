import SwiftUI

public struct StatusDot: View {
    public enum State: Sendable {
        case running
        case stopped
        case starting
        case error

        var color: Color {
            switch self {
            case .running: Theme.positive
            case .stopped: Theme.textTertiary
            case .starting: Theme.warning
            case .error: Theme.danger
            }
        }
    }

    public let state: State
    public var size: CGFloat = 7

    public init(state: State, size: CGFloat = 7) {
        self.state = state
        self.size = size
    }

    public var body: some View {
        Circle()
            .fill(state.color)
            .frame(width: size, height: size)
            .shadow(color: state.color.opacity(state == .running ? 0.8 : 0), radius: 4)
            .overlay {
                if state == .running {
                    Circle()
                        .stroke(state.color.opacity(0.35), lineWidth: 1)
                        .scaleEffect(2.1)
                }
            }
            .animation(.easeInOut(duration: 0.4), value: state)
    }
}

public struct Badge: View {
    public let text: String
    public var tint: Color = Theme.textSecondary
    public var filled: Bool = false

    public init(_ text: String, tint: Color = Theme.textSecondary, filled: Bool = false) {
        self.text = text
        self.tint = tint
        self.filled = filled
    }

    public var body: some View {
        Text(text)
            .monoText(9.5, weight: .medium)
            .textCase(.uppercase)
            .tracking(0.5)
            .foregroundStyle(filled ? Theme.background : tint)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(filled ? tint : tint.opacity(0.10))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(tint.opacity(filled ? 0 : 0.22), lineWidth: 1)
            )
    }
}

public struct SectionHeading: View {
    public let title: String
    public var subtitle: String?
    public var trailing: AnyView?

    public init(_ title: String, subtitle: String? = nil) {
        self.title = title
        self.subtitle = subtitle
        self.trailing = nil
    }

    public init<T: View>(_ title: String, subtitle: String? = nil, @ViewBuilder trailing: () -> T) {
        self.title = title
        self.subtitle = subtitle
        self.trailing = AnyView(trailing())
    }

    public var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.textSecondary)
                }
            }
            Spacer(minLength: 12)
            trailing
        }
    }
}

public struct MetricTile: View {
    public let label: String
    public let value: String
    public var detail: String?
    public var tint: Color = Theme.textPrimary
    public var icon: String?

    public init(label: String, value: String, detail: String? = nil, tint: Color = Theme.textPrimary, icon: String? = nil) {
        self.label = label
        self.value = value
        self.detail = detail
        self.tint = tint
        self.icon = icon
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(Theme.textTertiary)
                }
                Text(label)
                    .monoText(9.5, weight: .medium)
                    .textCase(.uppercase)
                    .tracking(0.6)
                    .foregroundStyle(Theme.textTertiary)
            }
            Text(value)
                .font(.system(size: 21, weight: .semibold, design: .rounded))
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            if let detail {
                Text(detail)
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .matteCard(padding: 15)
    }
}

public struct FieldLabel: View {
    public let text: String
    public init(_ text: String) { self.text = text }
    public var body: some View {
        Text(text)
            .monoText(9.5, weight: .medium)
            .textCase(.uppercase)
            .tracking(0.6)
            .foregroundStyle(Theme.textTertiary)
    }
}

/// A matte popover picker. A native Menu strips the custom label's background
/// and border on macOS, leaving a disabled select looking like loose text. This
/// keeps a fully themed trigger and renders the options as a matching popover.
public struct MatteSelect<Value: Hashable>: View {
    @Binding private var selection: Value
    private let options: [(value: Value, label: String)]
    private let width: CGFloat?
    private let enabled: Bool
    @State private var presenting = false

    public init(
        selection: Binding<Value>,
        options: [(value: Value, label: String)],
        width: CGFloat? = 220,
        enabled: Bool = true
    ) {
        self._selection = selection
        self.options = options
        self.width = width
        self.enabled = enabled
    }

    private var selectedLabel: String {
        options.first(where: { $0.value == selection })?.label ?? "Select"
    }

    public var body: some View {
        Button {
            presenting.toggle()
        } label: {
            HStack(spacing: 8) {
                Text(selectedLabel)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(enabled ? Theme.textPrimary : Theme.textTertiary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 4)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 7.5, weight: .bold))
                    .foregroundStyle(Theme.textTertiary)
            }
            .padding(.horizontal, 10)
            .frame(width: width, height: 27, alignment: .leading)
            .background(Theme.inset, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(Theme.border, lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .frame(maxWidth: width == nil ? .infinity : nil, alignment: .leading)
        .disabled(!enabled)
        .popover(isPresented: $presenting, arrowEdge: .bottom) {
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(options, id: \.value) { option in
                        let selected = option.value == selection
                        Button {
                            selection = option.value
                            presenting = false
                        } label: {
                            HStack(spacing: 8) {
                                Text(option.label)
                                    .font(.system(size: 11, weight: selected ? .semibold : .regular))
                                    .foregroundStyle(Theme.textPrimary)
                                    .lineLimit(1)
                                Spacer(minLength: 8)
                                if selected {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 9, weight: .bold))
                                        .foregroundStyle(Theme.positive)
                                }
                            }
                            .padding(.horizontal, 9)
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
            .frame(width: max(220, width ?? 260))
            .frame(height: min(max(CGFloat(options.count) * 30 + 12, 44), 340))
            .background(Theme.elevated)
        }
    }
}

/// A compact matte segmented control. Native segmented pickers paint a bright
/// system track in dark mode; this keeps the track, border and selection inside
/// the app's palette.
/// A hand-drawn switch that stays matte in every window state. AppKit's switch
/// loses its accent while the window is inactive, which made enabled settings
/// read as off in screenshots and on secondary displays.
public struct MatteSwitchStyle: ToggleStyle {
    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 8) {
            configuration.label
            Button {
                withAnimation(.easeOut(duration: 0.16)) {
                    configuration.isOn.toggle()
                }
            } label: {
                ZStack(alignment: .leading) {
                    Capsule(style: .continuous)
                        .fill(configuration.isOn ? Theme.positive.opacity(0.92) : Theme.inset)
                    Capsule(style: .continuous)
                        .strokeBorder(configuration.isOn ? Theme.positive.opacity(0.55) : Theme.border, lineWidth: 1)
                    Circle()
                        .fill(configuration.isOn ? Theme.background : Theme.textTertiary)
                        .padding(2.5)
                        .shadow(color: Color.black.opacity(0.35), radius: 1.5, y: 1)
                        .offset(x: configuration.isOn ? 15 : 0)
                }
                .frame(width: 34, height: 19)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(configuration.isOn ? "On" : "Off")
            .accessibilityAddTraits(.isButton)
        }
    }
}

public struct MatteSegmented<Value: Hashable>: View {
    @Binding private var selection: Value
    private let options: [(value: Value, label: String)]
    @Namespace private var namespace

    public init(selection: Binding<Value>, options: [(value: Value, label: String)]) {
        self._selection = selection
        self.options = options
    }

    public var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.value) { option in
                Button {
                    selection = option.value
                } label: {
                    Text(option.label)
                        .font(.system(size: 10.5, weight: selection == option.value ? .semibold : .medium))
                        .foregroundStyle(selection == option.value ? Color(hex: 0x09090B) : Theme.textTertiary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 23)
                        .contentShape(Rectangle())
                        .background {
                            if selection == option.value {
                                RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                                    .fill(Color.white)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                                            .strokeBorder(Color.white, lineWidth: 1)
                                    )
                                    .matchedGeometryEffect(id: "selection", in: namespace)
                            }
                        }
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selection == option.value ? .isSelected : [])
            }
        }
        .padding(2)
        .background(Theme.inset, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(Theme.border, lineWidth: 1)
        )
        .animation(.easeOut(duration: 0.16), value: selection)
    }
}

public struct PayloadGauge: View {
    public let currentBytes: Int
    public let budgetBytes: Int
    public let limitBytes: Int

    public init(currentBytes: Int, budgetBytes: Int, limitBytes: Int = 196_608) {
        self.currentBytes = currentBytes
        self.budgetBytes = budgetBytes
        self.limitBytes = limitBytes
    }

    private var fraction: Double {
        guard limitBytes > 0 else { return 0 }
        return min(1.0, Double(currentBytes) / Double(limitBytes))
    }

    private var budgetFraction: Double {
        guard limitBytes > 0 else { return 0 }
        return min(1.0, Double(budgetBytes) / Double(limitBytes))
    }

    private var tint: Color {
        if fraction >= 0.94 { return Theme.danger }
        if fraction >= 0.8 { return Theme.warning }
        return Theme.positive
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline) {
                Text("Payload")
                    .monoText(9.5, weight: .medium)
                    .textCase(.uppercase)
                    .tracking(0.6)
                    .foregroundStyle(Theme.textTertiary)
                Spacer()
                Text(String(format: "%.1f", Double(currentBytes) / 1024) + " / \(limitBytes / 1_000) KB")
                    .monoText(10, weight: .medium)
                    .foregroundStyle(tint)
            }
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.inset)
                    Capsule()
                        .fill(LinearGradient(colors: [tint.opacity(0.55), tint], startPoint: .leading, endPoint: .trailing))
                        .frame(width: max(4, proxy.size.width * fraction))
                    Rectangle()
                        .fill(Theme.textSecondary.opacity(0.45))
                        .frame(width: 1)
                        .offset(x: proxy.size.width * budgetFraction)
                }
            }
            .frame(height: 5)
            Text("Trim budget \(budgetBytes / 1_024) KB · hard cap \(limitBytes / 1_000) KB")
                .monoText(9)
                .foregroundStyle(Theme.textTertiary)
        }
    }
}

public struct KeyValueRow: View {
    public let key: String
    public let value: String
    public var valueColor: Color = Theme.textPrimary

    public init(_ key: String, _ value: String, valueColor: Color = Theme.textPrimary) {
        self.key = key
        self.value = value
        self.valueColor = valueColor
    }

    public var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text(key)
                .font(.system(size: 11))
                .foregroundStyle(Theme.textSecondary)
                .frame(width: 116, alignment: .leading)
            Text(value)
                .monoText(10.5)
                .foregroundStyle(valueColor)
                .textSelection(.enabled)
            Spacer(minLength: 0)
        }
    }
}

public struct EmptyState: View {
    public let icon: String
    public let title: String
    public let message: String

    public init(icon: String, title: String, message: String) {
        self.icon = icon
        self.title = title
        self.message = message
    }

    public var body: some View {
        VStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 24, weight: .light))
                .foregroundStyle(Theme.textTertiary)
            Text(title)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Theme.textSecondary)
            Text(message)
                .font(.system(size: 11.5))
                .foregroundStyle(Theme.textTertiary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 340)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
    }
}
