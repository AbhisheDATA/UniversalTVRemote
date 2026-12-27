#if canImport(SwiftUI)
import SwiftUI

/// Compact pill bar featuring the classic TV A/B/C/D Red, Green, Yellow, and Blue keys.
public struct ColorKeysBar: View {
    public let onCommand: (TVRemoteCommand) -> Void

    private struct ColorKeyItem: Identifiable {
        let letter: String
        let colorName: String
        let color: Color
        let command: TVRemoteCommand
        var id: String { letter }
    }

    private let keys: [ColorKeyItem] = [
        ColorKeyItem(letter: "A", colorName: "Red", color: RemoteTheme.keyRed, command: .red),
        ColorKeyItem(letter: "B", colorName: "Green", color: RemoteTheme.keyGreen, command: .green),
        ColorKeyItem(letter: "C", colorName: "Yellow", color: RemoteTheme.keyYellow, command: .yellow),
        ColorKeyItem(letter: "D", colorName: "Blue", color: RemoteTheme.keyBlue, command: .blue)
    ]

    public init(onCommand: @escaping (TVRemoteCommand) -> Void) {
        self.onCommand = onCommand
    }

    public var body: some View {
        HStack(spacing: 10) {
            ForEach(keys) { key in
                Button {
                    onCommand(key.command)
                } label: {
                    VStack(spacing: 4) {
                        Capsule()
                            .fill(key.color)
                            .frame(width: 24, height: 6)
                            .shadow(color: key.color.opacity(0.6), radius: 4, x: 0, y: 0)

                        Text(key.letter)
                            .font(.system(size: 10, weight: .bold, design: .rounded))
                            .foregroundColor(RemoteTheme.textPrimary.opacity(0.9))
                    }
                    .frame(maxWidth: .infinity, minHeight: 38)
                    .background(
                        Capsule()
                            .fill(key.color.opacity(0.16))
                            .overlay(
                                Capsule()
                                    .stroke(key.color.opacity(0.45), lineWidth: 1)
                            )
                    )
                }
                .buttonStyle(TactileButtonStyle(pressedScale: 0.90, glowColor: key.color))
                .accessibilityLabel("\(key.colorName) \(key.letter) button")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            Capsule()
                .fill(RemoteTheme.surfaceGradient)
                .overlay(Capsule().stroke(RemoteTheme.surfaceStroke, lineWidth: 1))
        )
        .shadow(color: Color.black.opacity(0.28), radius: 8, x: 0, y: 4)
    }
}

struct ColorKeysBar_Previews: PreviewProvider {
    static var previews: some View {
        ZStack {
            RemoteTheme.backgroundGradient.ignoresSafeArea()
            ColorKeysBar(onCommand: { _ in })
                .padding()
        }
        .preferredColorScheme(.dark)
    }
}
#endif
