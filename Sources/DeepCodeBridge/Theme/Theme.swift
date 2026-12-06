import SwiftUI

public enum Theme {
    public static let background = Color(hex: 0x0D0D0F)
    public static let sidebar = Color(hex: 0x101013)
    public static let elevated = Color(hex: 0x16161A)
    public static let elevatedHover = Color(hex: 0x1C1C22)
    public static let inset = Color(hex: 0x0A0A0C)
    public static let border = Color(hex: 0x2A2A32)
    public static let borderSoft = Color(hex: 0x202027)
    public static let textPrimary = Color(hex: 0xF2F2F5)
    public static let textSecondary = Color(hex: 0x9A9AA3)
    public static let textTertiary = Color(hex: 0x66666E)
    public static let accent = Color(hex: 0xE7E7EC)
    public static let actionSurface = Color(hex: 0x27272A)
    public static let actionSurfacePressed = Color(hex: 0x32323A)
    public static let actionBorder = Color(hex: 0x3F3F46)
    public static let positive = Color(hex: 0x6EE7A8)
    public static let warning = Color(hex: 0xF2C66D)
    public static let danger = Color(hex: 0xFF7A7A)
    public static let info = Color(hex: 0x8FB8FF)

    public static let mono = Font.system(size: 11.5, weight: .regular, design: .monospaced)
    public static let monoSmall = Font.system(size: 10.5, weight: .regular, design: .monospaced)
    public static let monoMedium = Font.system(size: 11.5, weight: .medium, design: .monospaced)

    public static let pagePadding: CGFloat = 28
    public static let cardRadius: CGFloat = 12
}

public extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        let red = Double((hex >> 16) & 0xFF) / 255.0
        let green = Double((hex >> 8) & 0xFF) / 255.0
        let blue = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: red, green: green, blue: blue, opacity: alpha)
    }
}

public struct CardModifier: ViewModifier {
    var padding: CGFloat = 18
    var radius: CGFloat = Theme.cardRadius

    public func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(Theme.elevated, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(Theme.border, lineWidth: 1)
            )
    }
}

public extension View {
    func matteCard(padding: CGFloat = 18, radius: CGFloat = Theme.cardRadius) -> some View {
        modifier(CardModifier(padding: padding, radius: radius))
    }

    func pageBackground() -> some View {
        background(Theme.background.ignoresSafeArea())
    }

    func monoText(_ size: CGFloat = 11.5, weight: Font.Weight = .regular) -> some View {
        font(.system(size: size, weight: weight, design: .monospaced))
    }
}

/// The primary call to action. A dark raised surface and explicit white text
/// keep labels readable regardless of the surrounding tint or window state.
public struct PrimaryActionButtonStyle: ButtonStyle {
    public var compact: Bool
    @Environment(\.isEnabled) private var isEnabled

    public init(compact: Bool = false) {
        self.compact = compact
    }

    public func makeBody(configuration: Configuration) -> some View {
        let radius: CGFloat = compact ? 6 : 8
        configuration.label
            .font(.system(size: compact ? 10.5 : 12.5, weight: .semibold))
            .foregroundStyle(Color.white)
            .tint(Color.white)
            .padding(.horizontal, compact ? 9 : 14)
            .padding(.vertical, compact ? 5 : 8)
            .background(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(configuration.isPressed ? Theme.actionSurfacePressed : Theme.actionSurface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(Theme.actionBorder, lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .opacity(isEnabled ? 1 : 0.5)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// A quieter action that still owns an explicit high-contrast label and border.
public struct SecondaryActionButtonStyle: ButtonStyle {
    public var compact: Bool
    @Environment(\.isEnabled) private var isEnabled

    public init(compact: Bool = false) {
        self.compact = compact
    }

    public func makeBody(configuration: Configuration) -> some View {
        let radius: CGFloat = compact ? 6 : 8
        configuration.label
            .font(.system(size: compact ? 10.5 : 12.5, weight: .medium))
            .foregroundStyle(Theme.textPrimary)
            .tint(Theme.textPrimary)
            .padding(.horizontal, compact ? 9 : 13)
            .padding(.vertical, compact ? 5 : 7)
            .background(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(configuration.isPressed ? Theme.actionSurface : Theme.elevated)
            )
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(Theme.actionBorder, lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .opacity(isEnabled ? 1 : 0.5)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// Crisp inverted pill for a selected profile or a high-emphasis action that
/// must stand apart from the matte surface. Dark labels on a white fill are
/// intentionally explicit so macOS never substitutes an unreadable tint.
public struct InvertedActionButtonStyle: ButtonStyle {
    public var compact: Bool
    @Environment(\.isEnabled) private var isEnabled

    public init(compact: Bool = false) {
        self.compact = compact
    }

    public func makeBody(configuration: Configuration) -> some View {
        let radius: CGFloat = compact ? 6 : 8
        configuration.label
            .font(.system(size: compact ? 10.5 : 12.5, weight: .semibold))
            .foregroundStyle(Color(hex: 0x09090B))
            .tint(Color(hex: 0x09090B))
            .padding(.horizontal, compact ? 9 : 14)
            .padding(.vertical, compact ? 5 : 8)
            .background(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(configuration.isPressed ? Color(hex: 0xD4D4D8) : Color.white)
            )
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(Color.white, lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .opacity(isEnabled ? 1 : 0.5)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

public struct IconButtonStyle: ButtonStyle {
    public init() {}
    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(Theme.textSecondary)
            .frame(width: 28, height: 28)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(configuration.isPressed ? Theme.elevatedHover : Color.clear)
            )
            .contentShape(Rectangle())
    }
}
