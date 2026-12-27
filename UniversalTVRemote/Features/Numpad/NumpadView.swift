#if canImport(SwiftUI)
import SwiftUI

/// Tactile 3x4 numeric keypad styled to match the dark sculpted Mi-Remote hardware aesthetic.
public struct NumpadView: View {
    public let onCommand: (TVRemoteCommand) -> Void
    public let accentColor: Color

    @State private var enteredDigits: String = ""
    @State private var clearReadoutTask: Task<Void, Never>?

    private struct DigitKey: Identifiable {
        let number: Int
        let letters: String
        var id: Int { number }
    }

    private let digitRows: [[DigitKey]] = [
        [
            DigitKey(number: 1, letters: ""),
            DigitKey(number: 2, letters: "ABC"),
            DigitKey(number: 3, letters: "DEF")
        ],
        [
            DigitKey(number: 4, letters: "GHI"),
            DigitKey(number: 5, letters: "JKL"),
            DigitKey(number: 6, letters: "MNO")
        ],
        [
            DigitKey(number: 7, letters: "PQRS"),
            DigitKey(number: 8, letters: "TUV"),
            DigitKey(number: 9, letters: "WXYZ")
        ]
    ]

    public init(onCommand: @escaping (TVRemoteCommand) -> Void, accentColor: Color) {
        self.onCommand = onCommand
        self.accentColor = accentColor
    }

    public var body: some View {
        VStack(spacing: 14) {
            channelReadout

            VStack(spacing: 14) {
                ForEach(0..<digitRows.count, id: \.self) { rowIndex in
                    HStack(spacing: 20) {
                        ForEach(digitRows[rowIndex]) { key in
                            digitButton(number: key.number, subtitle: key.letters)
                        }
                    }
                }

                // Bottom row of 3x4 grid: CH LIST | 0 | PRE-CH
                HStack(spacing: 20) {
                    utilityCircleButton(
                        title: "CH LIST",
                        systemImage: "list.bullet",
                        command: .channelList
                    )
                    digitButton(number: 0, subtitle: "+")
                    utilityCircleButton(
                        title: "PRE-CH",
                        systemImage: "arrow.counterclockwise",
                        command: .previousChannel
                    )
                }
            }
            .padding(.horizontal, 8)

            // Secondary compact TV info/exit strip
            HStack(spacing: 10) {
                compactPillButton(title: "Guide", systemImage: "tv.inset.filled", command: .guide)
                compactPillButton(title: "Info", systemImage: "info.circle", command: .info)
                compactPillButton(title: "Exit", systemImage: "xmark.circle", command: .exit)
            }
            .padding(.top, 4)
        }
        .padding(.horizontal, RemoteTheme.screenPadding)
        .padding(.vertical, 12)
        .onDisappear {
            clearReadoutTask?.cancel()
        }
    }

    // MARK: - Subviews

    private var channelReadout: some View {
        HStack(spacing: 8) {
            Image(systemName: "number.circle.fill")
                .font(.caption.weight(.semibold))
                .foregroundColor(enteredDigits.isEmpty ? RemoteTheme.textTertiary : accentColor)
            Text(enteredDigits.isEmpty ? "CHANNEL KEYPAD" : "CH \(enteredDigits)")
                .font(.system(size: 12, weight: .bold, design: .monospaced))
                .foregroundColor(enteredDigits.isEmpty ? RemoteTheme.textTertiary : RemoteTheme.textPrimary)
                .tracking(enteredDigits.isEmpty ? 1.2 : 1.6)
                .animation(.easeOut(duration: 0.15), value: enteredDigits)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(
            Capsule()
                .fill(RemoteTheme.surfacePrimary)
                .overlay(
                    Capsule()
                        .stroke(
                            enteredDigits.isEmpty ? RemoteTheme.surfaceStroke : accentColor.opacity(0.45),
                            lineWidth: 1
                        )
                )
        )
    }

    private func digitButton(number: Int, subtitle: String) -> some View {
        Button {
            if let cmd = TVRemoteCommand.digit(number) {
                recordDigit(number)
                onCommand(cmd)
            }
        } label: {
            VStack(spacing: 1) {
                Text("\(number)")
                    .font(.system(size: 26, weight: .medium, design: .rounded))
                    .foregroundColor(RemoteTheme.textPrimary)

                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 9, weight: .semibold, design: .rounded))
                        .foregroundColor(RemoteTheme.textTertiary)
                        .tracking(0.8)
                } else {
                    Text(" ")
                        .font(.system(size: 9, weight: .semibold, design: .rounded))
                        .hidden()
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 68)
            .background(sculptedCircle)
        }
        .buttonStyle(TactileButtonStyle(pressedScale: 0.91, glowColor: accentColor))
        .accessibilityLabel("Number \(number)")
    }

    private func utilityCircleButton(
        title: String,
        systemImage: String,
        command: TVRemoteCommand
    ) -> some View {
        Button {
            onCommand(command)
        } label: {
            VStack(spacing: 4) {
                Image(systemName: systemImage)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(RemoteTheme.textPrimary)
                Text(title)
                    .font(.system(size: 9, weight: .bold, design: .rounded))
                    .foregroundColor(RemoteTheme.textSecondary)
                    .tracking(0.4)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 68)
            .background(
                Circle()
                    .fill(RemoteTheme.surfacePrimary)
                    .overlay(
                        Circle()
                            .stroke(RemoteTheme.surfaceStroke, lineWidth: 1)
                    )
            )
        }
        .buttonStyle(TactileButtonStyle(pressedScale: 0.91, glowColor: accentColor))
        .accessibilityLabel(title)
    }

    private func compactPillButton(
        title: String,
        systemImage: String,
        command: TVRemoteCommand
    ) -> some View {
        Button {
            onCommand(command)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: systemImage)
                    .font(.caption.weight(.semibold))
                Text(title)
                    .font(.caption.weight(.semibold))
            }
            .foregroundColor(RemoteTheme.textSecondary)
            .frame(maxWidth: .infinity, minHeight: 40)
            .background(
                Capsule()
                    .fill(RemoteTheme.surfacePrimary)
                    .overlay(Capsule().stroke(RemoteTheme.surfaceStroke, lineWidth: 1))
            )
        }
        .buttonStyle(TactileButtonStyle(pressedScale: 0.93, glowColor: accentColor))
        .accessibilityLabel(title)
    }

    private var sculptedCircle: some View {
        Circle()
            .fill(RemoteTheme.surfaceGradient)
            .overlay(
                Circle()
                    .stroke(
                        LinearGradient(
                            colors: [
                                RemoteTheme.surfaceHighlight,
                                RemoteTheme.surfaceStroke,
                                Color.black.opacity(0.25)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1
                    )
            )
            .shadow(color: Color.black.opacity(0.32), radius: 6, x: 0, y: 3)
    }

    // MARK: - Helpers

    private func recordDigit(_ digit: Int) {
        if enteredDigits.count >= 4 {
            enteredDigits = "\(digit)"
        } else {
            enteredDigits.append("\(digit)")
        }

        clearReadoutTask?.cancel()
        clearReadoutTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            guard !Task.isCancelled else { return }
            enteredDigits = ""
        }
    }
}

struct NumpadView_Previews: PreviewProvider {
    static var previews: some View {
        ZStack {
            RemoteTheme.backgroundGradient.ignoresSafeArea()
            NumpadView(onCommand: { _ in }, accentColor: RemoteTheme.miOrange)
        }
        .preferredColorScheme(.dark)
    }
}
#endif
