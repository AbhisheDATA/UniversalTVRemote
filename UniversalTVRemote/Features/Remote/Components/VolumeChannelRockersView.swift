#if canImport(SwiftUI)
import SwiftUI

/// Classic vertical Mi-Remote dual rockers (Volume & Channel) flanking a center utility column.
public struct VolumeChannelRockersView: View {
    public let volumeState: TVVolumeState?
    public let supportsChannelKeys: Bool
    public let supportsTextInput: Bool
    public let accentColor: Color
    public let activeCommand: TVRemoteCommand?
    public let rockerHeight: CGFloat
    public let onBeginHold: (TVRemoteCommand) -> Void
    public let onEndHold: () -> Void
    public let onTap: (TVRemoteCommand) -> Void
    public let onOpenKeyboard: () -> Void

    public init(
        volumeState: TVVolumeState?,
        supportsChannelKeys: Bool = true,
        supportsTextInput: Bool = true,
        accentColor: Color,
        activeCommand: TVRemoteCommand? = nil,
        rockerHeight: CGFloat = 186,
        onBeginHold: @escaping (TVRemoteCommand) -> Void,
        onEndHold: @escaping () -> Void,
        onTap: @escaping (TVRemoteCommand) -> Void,
        onOpenKeyboard: @escaping () -> Void
    ) {
        self.volumeState = volumeState
        self.supportsChannelKeys = supportsChannelKeys
        self.supportsTextInput = supportsTextInput
        self.accentColor = accentColor
        self.activeCommand = activeCommand
        self.rockerHeight = rockerHeight
        self.onBeginHold = onBeginHold
        self.onEndHold = onEndHold
        self.onTap = onTap
        self.onOpenKeyboard = onOpenKeyboard
    }

    public var body: some View {
        HStack(spacing: 18) {
            volumeRocker

            centerUtilityColumn

            channelRocker
                .opacity(supportsChannelKeys ? 1.0 : 0.45)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Left Volume Rocker

    private var volumeRocker: some View {
        VStack(spacing: 0) {
            rockerHalf(
                command: .volumeUp,
                systemImage: "plus",
                accessibilityLabel: "Volume Up",
                isTop: true
            )

            VStack(spacing: 3) {
                if let volumeState {
                    if volumeState.isMuted {
                        Image(systemName: "speaker.slash.fill")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundColor(RemoteTheme.powerRed)
                    } else {
                        Text("\(volumePercent(volumeState))%")
                            .font(.system(size: 13, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundColor(accentColor)
                    }

                    // Mini horizontal live volume bar inside rocker spine
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(Color.white.opacity(0.10))
                            Capsule()
                                .fill(volumeState.isMuted ? RemoteTheme.powerRed : accentColor)
                                .frame(width: geo.size.width * CGFloat(volumeState.isMuted ? 0 : volumeState.fraction))
                        }
                    }
                    .frame(width: 40, height: 3)
                } else {
                    Text("VOL")
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                        .tracking(1.2)
                        .foregroundColor(RemoteTheme.textSecondary)
                }
            }
            .frame(height: 30)

            rockerHalf(
                command: .volumeDown,
                systemImage: "minus",
                accessibilityLabel: "Volume Down",
                isTop: false
            )
        }
        .frame(width: 82, height: rockerHeight)
        .background(rockerBackground)
        .overlay(rockerBorder)
        .clipShape(Capsule(style: .continuous))
        .shadow(color: .black.opacity(0.42), radius: 14, x: 0, y: 8)
    }

    // MARK: - Right Channel Rocker

    private var channelRocker: some View {
        VStack(spacing: 0) {
            rockerHalf(
                command: .channelUp,
                systemImage: "chevron.up",
                accessibilityLabel: "Channel Up",
                isTop: true
            )

            Text("CH")
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .tracking(1.2)
                .foregroundColor(RemoteTheme.textSecondary)
                .frame(height: 30)

            rockerHalf(
                command: .channelDown,
                systemImage: "chevron.down",
                accessibilityLabel: "Channel Down",
                isTop: false
            )
        }
        .frame(width: 82, height: rockerHeight)
        .background(rockerBackground)
        .overlay(rockerBorder)
        .clipShape(Capsule(style: .continuous))
        .shadow(color: .black.opacity(0.42), radius: 14, x: 0, y: 8)
    }

    private func rockerHalf(
        command: TVRemoteCommand,
        systemImage: String,
        accessibilityLabel: String,
        isTop: Bool
    ) -> some View {
        HoldRepeatButton(
            command: command,
            accessibilityLabel: accessibilityLabel,
            pressedScale: 0.96,
            glowColor: nil,
            onBeginHold: onBeginHold,
            onEndHold: onEndHold,
            onAccessibilityTap: onTap
        ) { isPressed in
            let highlighted = isPressed || activeCommand == command

            ZStack {
                Rectangle()
                    .fill(
                        LinearGradient(
                            colors: highlighted
                                ? [accentColor.opacity(0.24), accentColor.opacity(0.06)]
                                : [Color.clear, Color.clear],
                            startPoint: isTop ? .top : .bottom,
                            endPoint: isTop ? .bottom : .top
                        )
                    )

                Image(systemName: systemImage)
                    .font(.system(size: 21, weight: .semibold))
                    .foregroundColor(highlighted ? accentColor : RemoteTheme.textPrimary)
                    .shadow(color: highlighted ? accentColor.opacity(0.7) : .clear, radius: 6, x: 0, y: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .animation(.easeOut(duration: 0.14), value: highlighted)
        }
    }

    // MARK: - Center Column (Mute, Back, Home, Keyboard)

    private var centerUtilityColumn: some View {
        let buttonSize = min(44, max(36, (rockerHeight - 24) / 4))

        return VStack(spacing: 8) {
            centerCircleButton(
                size: buttonSize,
                systemImage: (volumeState?.isMuted == true) ? "speaker.slash.fill" : "speaker.slash",
                accessibilityLabel: (volumeState?.isMuted == true) ? "Unmute" : "Mute",
                isActive: (volumeState?.isMuted == true) || activeCommand == .mute,
                activeColor: RemoteTheme.powerRed
            ) {
                onTap(.mute)
            }

            centerCircleButton(
                size: buttonSize,
                systemImage: "arrow.uturn.backward",
                accessibilityLabel: "Back",
                isActive: activeCommand == .back,
                activeColor: accentColor
            ) {
                onTap(.back)
            }

            centerCircleButton(
                size: buttonSize,
                systemImage: "house.fill",
                accessibilityLabel: "Home",
                isActive: activeCommand == .home,
                activeColor: accentColor
            ) {
                onTap(.home)
            }

            centerCircleButton(
                size: buttonSize,
                systemImage: supportsTextInput ? "keyboard" : "line.3.horizontal",
                accessibilityLabel: supportsTextInput ? "Keyboard" : "Menu",
                isActive: false,
                activeColor: accentColor
            ) {
                if supportsTextInput {
                    onOpenKeyboard()
                } else {
                    onTap(.menu)
                }
            }
        }
        .frame(height: rockerHeight)
    }

    private func centerCircleButton(
        size: CGFloat,
        systemImage: String,
        accessibilityLabel: String,
        isActive: Bool,
        activeColor: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .fill(
                        isActive
                            ? LinearGradient(
                                colors: [activeColor.opacity(0.28), activeColor.opacity(0.14)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                            : RemoteTheme.surfaceGradient
                    )

                Circle()
                    .strokeBorder(
                        isActive ? activeColor.opacity(0.65) : RemoteTheme.surfaceStroke,
                        lineWidth: isActive ? 1.4 : 1.0
                    )

                Image(systemName: systemImage)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(isActive ? activeColor : RemoteTheme.textPrimary)
            }
            .frame(width: size, height: size)
        }
        .buttonStyle(TactileButtonStyle(pressedScale: 0.90, glowColor: activeColor))
        .accessibilityLabel(accessibilityLabel)
    }

    // MARK: - Rocker Styling

    private var rockerBackground: some View {
        LinearGradient(
            colors: [
                Color(hex: "#262B38"),
                Color(hex: "#191C26"),
                Color(hex: "#212531")
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    private var rockerBorder: some View {
        Capsule(style: .continuous)
            .strokeBorder(
                LinearGradient(
                    colors: [
                        Color.white.opacity(0.17),
                        Color.white.opacity(0.05),
                        Color.white.opacity(0.10)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                ),
                lineWidth: 1.2
            )
    }

    private func volumePercent(_ state: TVVolumeState) -> Int {
        Int((state.fraction * 100.0).rounded())
    }
}

struct VolumeChannelRockersView_Previews: PreviewProvider {
    static var previews: some View {
        ZStack {
            RemoteTheme.backgroundGradient.ignoresSafeArea()
            VolumeChannelRockersView(
                volumeState: TVVolumeState(level: 14, maxLevel: 30, isMuted: false),
                accentColor: RemoteTheme.miOrange,
                onBeginHold: { _ in },
                onEndHold: {},
                onTap: { _ in },
                onOpenKeyboard: {}
            )
            .padding()
        }
        .preferredColorScheme(.dark)
    }
}
#endif
