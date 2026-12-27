#if canImport(SwiftUI)
import SwiftUI

/// Mi-Remote-inspired dark hardware palette and tactile styling tokens.
public enum RemoteTheme {
    // MARK: - Core Surfaces
    public static let canvasBackground = Color(hex: "#0B0C10")
    public static let elevatedBackground = Color(hex: "#13151B")
    public static let surfacePrimary = Color(hex: "#1C1F28")
    public static let surfaceSecondary = Color(hex: "#252936")
    public static let surfacePressed = Color(hex: "#303647")
    public static let surfaceStroke = Color.white.opacity(0.08)
    public static let surfaceHighlight = Color.white.opacity(0.14)

    // MARK: - Brand / Status Accents
    public static let miOrange = Color(hex: "#FF6900")
    public static let samsungBlue = Color(hex: "#1E88FF")
    public static let androidGreen = Color(hex: "#2CD37A")
    public static let powerRed = Color(hex: "#FF3B30")
    public static let connectedGreen = Color(hex: "#32D74B")
    public static let warningAmber = Color(hex: "#FFB300")
    public static let textPrimary = Color(hex: "#F5F7FA")
    public static let textSecondary = Color(hex: "#98A0B3")
    public static let textTertiary = Color(hex: "#60687A")

    // MARK: - TV Color Buttons
    public static let keyRed = Color(hex: "#FF453A")
    public static let keyGreen = Color(hex: "#30D158")
    public static let keyYellow = Color(hex: "#FFD60A")
    public static let keyBlue = Color(hex: "#0A84FF")

    // MARK: - Layout Tokens
    public static let cornerRadiusLarge: CGFloat = 28
    public static let cornerRadiusMedium: CGFloat = 18
    public static let cornerRadiusSmall: CGFloat = 12
    public static let buttonMinTapSize: CGFloat = 48
    public static let screenPadding: CGFloat = 16
    public static let sectionSpacing: CGFloat = 18

    public static func accent(useOrange: Bool, platform: TVPlatform?) -> Color {
        if useOrange { return miOrange }
        switch platform {
        case .samsungTizen: return samsungBlue
        case .androidTV: return androidGreen
        case .demo, .none: return miOrange
        }
    }

    public static func platformColor(for platform: TVPlatform) -> Color {
        switch platform {
        case .samsungTizen: return samsungBlue
        case .androidTV: return androidGreen
        case .demo: return miOrange
        }
    }

    public static let surfaceGradient = LinearGradient(
        colors: [Color(hex: "#232734"), Color(hex: "#181B24")],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    public static let backgroundGradient = LinearGradient(
        colors: [Color(hex: "#11131A"), Color(hex: "#08090C")],
        startPoint: .top,
        endPoint: .bottom
    )
}

public extension Color {
    /// Creates a SwiftUI Color from a 6-digit hex string (with or without `#`).
    init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&int)
        let r, g, b, a: UInt64
        switch cleaned.count {
        case 6:
            (a, r, g, b) = (255, (int >> 16) & 0xFF, (int >> 8) & 0xFF, int & 0xFF)
        case 8:
            (a, r, g, b) = ((int >> 24) & 0xFF, (int >> 16) & 0xFF, (int >> 8) & 0xFF, int & 0xFF)
        default:
            (a, r, g, b) = (255, 128, 128, 128)
        }
        self.init(
            .sRGB,
            red: Double(r) / 255.0,
            green: Double(g) / 255.0,
            blue: Double(b) / 255.0,
            opacity: Double(a) / 255.0
        )
    }
}

/// Tactile physical-remote button press animation used across all remote keys.
public struct TactileButtonStyle: ButtonStyle {
    public var pressedScale: CGFloat = 0.93
    public var glowColor: Color? = nil

    public init(pressedScale: CGFloat = 0.93, glowColor: Color? = nil) {
        self.pressedScale = pressedScale
        self.glowColor = glowColor
    }

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? pressedScale : 1.0)
            .brightness(configuration.isPressed ? 0.08 : 0.0)
            .shadow(
                color: (glowColor ?? .black).opacity(configuration.isPressed ? 0.35 : 0.25),
                radius: configuration.isPressed ? 6 : 10,
                x: 0,
                y: configuration.isPressed ? 2 : 5
            )
            .animation(.spring(response: 0.18, dampingFraction: 0.72), value: configuration.isPressed)
    }
}

/// Reusable dark glassmorphic surface modifier.
public struct RemoteCardModifier: ViewModifier {
    public var cornerRadius: CGFloat

    public init(cornerRadius: CGFloat = RemoteTheme.cornerRadiusMedium) {
        self.cornerRadius = cornerRadius
    }

    public func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(RemoteTheme.surfaceGradient)
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(RemoteTheme.surfaceStroke, lineWidth: 1)
            )
    }
}

public extension View {
    func remoteCard(cornerRadius: CGFloat = RemoteTheme.cornerRadiusMedium) -> some View {
        modifier(RemoteCardModifier(cornerRadius: cornerRadius))
    }
}
#endif
