#if canImport(SwiftUI)
import SwiftUI

/// Compact media transport bar with Rewind, elevated Play/Pause pill, Stop, Fast Forward, and Captions/Audio.
public struct PlaybackStripView: View {
    public let accentColor: Color
    public let activeCommand: TVRemoteCommand?
    public let onBeginHold: (TVRemoteCommand) -> Void
    public let onEndHold: () -> Void
    public let onTap: (TVRemoteCommand) -> Void

    public init(
        accentColor: Color,
        activeCommand: TVRemoteCommand? = nil,
        onBeginHold: @escaping (TVRemoteCommand) -> Void,
        onEndHold: @escaping () -> Void,
        onTap: @escaping (TVRemoteCommand) -> Void
    ) {
        self.accentColor = accentColor
        self.activeCommand = activeCommand
        self.onBeginHold = onBeginHold
        self.onEndHold = onEndHold
        self.onTap = onTap
    }

    public var body: some View {
        HStack(spacing: 8) {
            repeatableMediaButton(
                command: .rewind,
                systemImage: "backward.fill",
                accessibilityLabel: "Rewind"
            )

            playPauseHeroButton

            simpleMediaButton(
                command: .stop,
                systemImage: "stop.fill",
                accessibilityLabel: "Stop"
            )

            repeatableMediaButton(
                command: .fastForward,
                systemImage: "forward.fill",
                accessibilityLabel: "Fast Forward"
            )

            captionsAndAudioButton
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            Capsule(style: .continuous)
                .fill(RemoteTheme.surfaceGradient)
        )
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(RemoteTheme.surfaceStroke, lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.35), radius: 12, x: 0, y: 6)
    }

    // MARK: - Controls

    private var playPauseHeroButton: some View {
        let isActive = activeCommand == .playPause || activeCommand == .play || activeCommand == .pause

        return Button {
            onTap(.playPause)
        } label: {
            ZStack {
                Capsule(style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                accentColor.opacity(isActive ? 0.95 : 0.30),
                                accentColor.opacity(isActive ? 0.72 : 0.16)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )

                Capsule(style: .continuous)
                    .strokeBorder(accentColor.opacity(isActive ? 1.0 : 0.58), lineWidth: 1.2)

                Image(systemName: "playpause.fill")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(isActive ? .white : accentColor)
            }
            .frame(maxWidth: .infinity, minHeight: 40, maxHeight: 40)
            .shadow(color: accentColor.opacity(0.28), radius: 8, x: 0, y: 2)
        }
        .buttonStyle(TactileButtonStyle(pressedScale: 0.93, glowColor: accentColor))
        .accessibilityLabel("Play or Pause")
    }

    private func repeatableMediaButton(
        command: TVRemoteCommand,
        systemImage: String,
        accessibilityLabel: String
    ) -> some View {
        HoldRepeatButton(
            command: command,
            accessibilityLabel: accessibilityLabel,
            hitShape: Capsule(),
            pressedScale: 0.90,
            glowColor: accentColor,
            onBeginHold: onBeginHold,
            onEndHold: onEndHold,
            onAccessibilityTap: onTap
        ) { isPressed in
            let highlighted = isPressed || activeCommand == command

            ZStack {
                Capsule(style: .continuous)
                    .fill(highlighted ? accentColor.opacity(0.18) : Color.clear)

                Image(systemName: systemImage)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(highlighted ? accentColor : RemoteTheme.textPrimary.opacity(0.92))
            }
            .frame(maxWidth: .infinity, minHeight: 38, maxHeight: 38)
        }
    }

    private func simpleMediaButton(
        command: TVRemoteCommand,
        systemImage: String,
        accessibilityLabel: String
    ) -> some View {
        let isActive = activeCommand == command

        return Button {
            onTap(command)
        } label: {
            ZStack {
                Capsule(style: .continuous)
                    .fill(isActive ? accentColor.opacity(0.18) : Color.clear)

                Image(systemName: systemImage)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(isActive ? accentColor : RemoteTheme.textPrimary.opacity(0.92))
            }
            .frame(maxWidth: .infinity, minHeight: 38, maxHeight: 38)
        }
        .buttonStyle(TactileButtonStyle(pressedScale: 0.90, glowColor: accentColor))
        .accessibilityLabel(accessibilityLabel)
    }

    private var captionsAndAudioButton: some View {
        let isActive = activeCommand == .captions || activeCommand == .audioTrack

        return Button {
            onTap(.captions)
        } label: {
            ZStack {
                Capsule(style: .continuous)
                    .fill(isActive ? accentColor.opacity(0.18) : Color.clear)

                Image(systemName: "captions.bubble")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(isActive ? accentColor : RemoteTheme.textSecondary)
            }
            .frame(maxWidth: .infinity, minHeight: 38, maxHeight: 38)
        }
        .buttonStyle(TactileButtonStyle(pressedScale: 0.90, glowColor: accentColor))
        .contextMenu {
            Button {
                onTap(.captions)
            } label: {
                Label("Captions / Subtitles", systemImage: "captions.bubble")
            }

            Button {
                onTap(.audioTrack)
            } label: {
                Label("Audio Track", systemImage: "waveform")
            }

            Divider()

            Button {
                onTap(.previousTrack)
            } label: {
                Label("Previous Track", systemImage: "backward.end.fill")
            }

            Button {
                onTap(.nextTrack)
            } label: {
                Label("Next Track", systemImage: "forward.end.fill")
            }
        }
        .accessibilityLabel("Captions and Audio")
        .accessibilityHint("Tap for captions, or press and hold for audio and track options.")
    }
}

struct PlaybackStripView_Previews: PreviewProvider {
    static var previews: some View {
        ZStack {
            RemoteTheme.backgroundGradient.ignoresSafeArea()
            PlaybackStripView(
                accentColor: RemoteTheme.miOrange,
                onBeginHold: { _ in },
                onEndHold: {},
                onTap: { _ in }
            )
            .padding()
        }
        .preferredColorScheme(.dark)
    }
}
#endif
