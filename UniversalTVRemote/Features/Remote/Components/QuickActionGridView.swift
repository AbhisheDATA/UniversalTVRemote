#if canImport(SwiftUI)
import SwiftUI

/// Horizontal dock of ergonomic Mi-Remote utility pills for quick secondary TV actions.
public struct QuickActionGridView: View {
    public let accentColor: Color
    public let showColorKeys: Bool
    public let supportsColorKeys: Bool
    public let supportsTextInput: Bool
    public let supportsVoiceSearch: Bool
    public let activeCommand: TVRemoteCommand?
    public let onCommand: (TVRemoteCommand) -> Void
    public let onOpenKeyboard: () -> Void
    public let onToggleColorKeys: () -> Void

    public init(
        accentColor: Color,
        showColorKeys: Bool,
        supportsColorKeys: Bool = true,
        supportsTextInput: Bool = true,
        supportsVoiceSearch: Bool = true,
        activeCommand: TVRemoteCommand? = nil,
        onCommand: @escaping (TVRemoteCommand) -> Void,
        onOpenKeyboard: @escaping () -> Void,
        onToggleColorKeys: @escaping () -> Void
    ) {
        self.accentColor = accentColor
        self.showColorKeys = showColorKeys
        self.supportsColorKeys = supportsColorKeys
        self.supportsTextInput = supportsTextInput
        self.supportsVoiceSearch = supportsVoiceSearch
        self.activeCommand = activeCommand
        self.onCommand = onCommand
        self.onOpenKeyboard = onOpenKeyboard
        self.onToggleColorKeys = onToggleColorKeys
    }

    public var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                utilityPill(
                    title: "Back",
                    systemImage: "arrow.uturn.backward",
                    isActive: activeCommand == .back
                ) {
                    onCommand(.back)
                }

                utilityPill(
                    title: "Home",
                    systemImage: "house.fill",
                    isActive: activeCommand == .home
                ) {
                    onCommand(.home)
                }

                utilityPill(
                    title: "Menu",
                    systemImage: "line.3.horizontal",
                    isActive: activeCommand == .menu
                ) {
                    onCommand(.menu)
                }

                if supportsTextInput {
                    utilityPill(
                        title: "Keys",
                        systemImage: "keyboard",
                        isActive: false,
                        action: onOpenKeyboard
                    )
                }

                if supportsVoiceSearch {
                    utilityPill(
                        title: "Voice",
                        systemImage: "mic.fill",
                        isActive: activeCommand == .voiceSearch
                    ) {
                        onCommand(.voiceSearch)
                    }
                }

                if supportsColorKeys {
                    colorTogglePill
                }

                utilityPill(
                    title: "Guide",
                    systemImage: "list.bullet.rectangle",
                    isActive: activeCommand == .guide
                ) {
                    onCommand(.guide)
                }

                utilityPill(
                    title: "Info",
                    systemImage: "info.circle",
                    isActive: activeCommand == .info
                ) {
                    onCommand(.info)
                }
            }
            .padding(.horizontal, 2)
        }
    }

    // MARK: - Pill Builders

    private func utilityPill(
        title: String,
        systemImage: String,
        isActive: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: systemImage)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(isActive ? accentColor : RemoteTheme.textPrimary)

                Text(title)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(isActive ? accentColor : RemoteTheme.textSecondary)
                    .lineLimit(1)
            }
            .frame(minWidth: 50, minHeight: 48)
            .padding(.horizontal, 4)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(
                        isActive
                            ? LinearGradient(
                                colors: [accentColor.opacity(0.24), accentColor.opacity(0.10)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                            : RemoteTheme.surfaceGradient
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(
                        isActive ? accentColor.opacity(0.6) : RemoteTheme.surfaceStroke,
                        lineWidth: 1
                    )
            )
        }
        .buttonStyle(TactileButtonStyle(pressedScale: 0.92, glowColor: accentColor))
        .accessibilityLabel(title)
    }

    private var colorTogglePill: some View {
        Button(action: onToggleColorKeys) {
            VStack(spacing: 5) {
                HStack(spacing: 2.5) {
                    Circle().fill(RemoteTheme.keyRed).frame(width: 5.5, height: 5.5)
                    Circle().fill(RemoteTheme.keyGreen).frame(width: 5.5, height: 5.5)
                    Circle().fill(RemoteTheme.keyYellow).frame(width: 5.5, height: 5.5)
                    Circle().fill(RemoteTheme.keyBlue).frame(width: 5.5, height: 5.5)
                }
                .frame(height: 14)

                Text("Colors")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(showColorKeys ? accentColor : RemoteTheme.textSecondary)
                    .lineLimit(1)
            }
            .frame(minWidth: 50, minHeight: 48)
            .padding(.horizontal, 4)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(
                        showColorKeys
                            ? LinearGradient(
                                colors: [accentColor.opacity(0.24), accentColor.opacity(0.10)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                            : RemoteTheme.surfaceGradient
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(
                        showColorKeys ? accentColor.opacity(0.65) : RemoteTheme.surfaceStroke,
                        lineWidth: 1
                    )
            )
        }
        .buttonStyle(TactileButtonStyle(pressedScale: 0.92, glowColor: accentColor))
        .accessibilityLabel(showColorKeys ? "Hide Color Keys" : "Show Color Keys")
    }
}

struct QuickActionGridView_Previews: PreviewProvider {
    static var previews: some View {
        ZStack {
            RemoteTheme.backgroundGradient.ignoresSafeArea()
            QuickActionGridView(
                accentColor: RemoteTheme.miOrange,
                showColorKeys: true,
                onCommand: { _ in },
                onOpenKeyboard: {},
                onToggleColorKeys: {}
            )
            .padding()
        }
        .preferredColorScheme(.dark)
    }
}
#endif
