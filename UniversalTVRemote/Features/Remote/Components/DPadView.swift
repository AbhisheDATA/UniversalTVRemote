#if canImport(SwiftUI)
import SwiftUI

/// Sculpted metallic circular Mi-Remote D-pad ring with directional quadrants and center OK dome.
public struct DPadView: View {
    public let diameter: CGFloat
    public let accentColor: Color
    public let activeCommand: TVRemoteCommand?
    public let onBeginHold: (TVRemoteCommand) -> Void
    public let onEndHold: () -> Void
    public let onTap: (TVRemoteCommand) -> Void

    public init(
        diameter: CGFloat = 248,
        accentColor: Color,
        activeCommand: TVRemoteCommand? = nil,
        onBeginHold: @escaping (TVRemoteCommand) -> Void,
        onEndHold: @escaping () -> Void,
        onTap: @escaping (TVRemoteCommand) -> Void
    ) {
        self.diameter = diameter
        self.accentColor = accentColor
        self.activeCommand = activeCommand
        self.onBeginHold = onBeginHold
        self.onEndHold = onEndHold
        self.onTap = onTap
    }

    private var okDiameter: CGFloat { diameter * 0.39 }
    private var innerRatio: CGFloat { 0.42 }
    private var chevronOffset: CGFloat { diameter * 0.34 }

    public var body: some View {
        ZStack {
            // Outer obsidian bezel and ambient depth shadow
            Circle()
                .fill(
                    RadialGradient(
                        colors: [
                            Color(hex: "#272C3A"),
                            Color(hex: "#181B24"),
                            Color(hex: "#12141B")
                        ],
                        center: .top,
                        startRadius: diameter * 0.08,
                        endRadius: diameter * 0.62
                    )
                )
                .overlay(
                    Circle()
                        .strokeBorder(
                            LinearGradient(
                                colors: [
                                    Color.white.opacity(0.18),
                                    Color.white.opacity(0.04),
                                    Color.black.opacity(0.45)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 1.5
                        )
                )
                .shadow(color: Color.black.opacity(0.65), radius: 22, x: 0, y: 12)
                .shadow(color: accentColor.opacity(activeCommand != nil ? 0.14 : 0.0), radius: 26, x: 0, y: 0)

            // Subtle machined groove near the rim
            Circle()
                .strokeBorder(Color.white.opacity(0.04), lineWidth: 1)
                .padding(diameter * 0.04)

            // 45° radial separator grooves for hardware realism
            separatorLines

            // Interactive 90° annular quadrants with zero hit overlap
            directionButton(
                command: .up,
                accessibilityLabel: "Up",
                chevron: "chevron.up",
                startAngle: .degrees(225),
                endAngle: .degrees(315),
                offset: CGSize(width: 0, height: -chevronOffset)
            )

            directionButton(
                command: .right,
                accessibilityLabel: "Right",
                chevron: "chevron.right",
                startAngle: .degrees(-45),
                endAngle: .degrees(45),
                offset: CGSize(width: chevronOffset, height: 0)
            )

            directionButton(
                command: .down,
                accessibilityLabel: "Down",
                chevron: "chevron.down",
                startAngle: .degrees(45),
                endAngle: .degrees(135),
                offset: CGSize(width: 0, height: chevronOffset)
            )

            directionButton(
                command: .left,
                accessibilityLabel: "Left",
                chevron: "chevron.left",
                startAngle: .degrees(135),
                endAngle: .degrees(225),
                offset: CGSize(width: -chevronOffset, height: 0)
            )

            // Recessed collar around the OK dome
            Circle()
                .fill(Color(hex: "#0D0F14"))
                .frame(width: okDiameter + 12, height: okDiameter + 12)
                .overlay(
                    Circle()
                        .strokeBorder(Color.white.opacity(0.06), lineWidth: 1)
                )

            // Tactile center OK dome
            okButton
        }
        .frame(width: diameter, height: diameter)
    }

    // MARK: - Subviews

    private var separatorLines: some View {
        ZStack {
            ForEach([45.0, 135.0, 225.0, 315.0], id: \.self) { angle in
                Rectangle()
                    .fill(Color.black.opacity(0.28))
                    .frame(width: 1, height: diameter * 0.25)
                    .offset(y: -diameter * 0.36)
                    .rotationEffect(.degrees(angle))
            }
        }
        .allowsHitTesting(false)
    }

    private func directionButton(
        command: TVRemoteCommand,
        accessibilityLabel: String,
        chevron: String,
        startAngle: Angle,
        endAngle: Angle,
        offset: CGSize
    ) -> some View {
        let sectorShape = DPadQuadrantShape(
            startAngle: startAngle,
            endAngle: endAngle,
            innerRadiusRatio: innerRatio
        )

        return HoldRepeatButton(
            command: command,
            accessibilityLabel: accessibilityLabel,
            hitShape: sectorShape,
            pressedScale: 0.99,
            glowColor: nil,
            onBeginHold: onBeginHold,
            onEndHold: onEndHold,
            onAccessibilityTap: onTap
        ) { isPressed in
            let highlighted = isPressed || activeCommand == command

            ZStack {
                sectorShape
                    .fill(
                        LinearGradient(
                            colors: highlighted
                                ? [accentColor.opacity(0.32), accentColor.opacity(0.06)]
                                : [Color.clear, Color.clear],
                            startPoint: startPoint(for: command),
                            endPoint: .center
                        )
                    )

                sectorShape
                    .stroke(
                        highlighted ? accentColor.opacity(0.55) : Color.clear,
                        lineWidth: 1.5
                    )

                Image(systemName: chevron)
                    .font(.system(size: diameter * 0.085, weight: .bold))
                    .foregroundColor(highlighted ? accentColor : RemoteTheme.textPrimary.opacity(0.88))
                    .shadow(color: highlighted ? accentColor.opacity(0.8) : .clear, radius: 8, x: 0, y: 0)
                    .offset(offset)
            }
            .frame(width: diameter, height: diameter)
            .animation(.easeOut(duration: 0.14), value: highlighted)
        }
    }

    private var okButton: some View {
        Button {
            onTap(.ok)
        } label: {
            let isActive = activeCommand == .ok

            ZStack {
                Circle()
                    .fill(
                        RadialGradient(
                            colors: isActive
                                ? [accentColor.opacity(0.38), Color(hex: "#262B3A")]
                                : [Color(hex: "#32384A"), Color(hex: "#1C202B")],
                            center: UnitPoint(x: 0.35, y: 0.30),
                            startRadius: 4,
                            endRadius: okDiameter * 0.65
                        )
                    )

                Circle()
                    .strokeBorder(
                        LinearGradient(
                            colors: isActive
                                ? [accentColor.opacity(0.9), accentColor.opacity(0.45)]
                                : [Color.white.opacity(0.22), Color.white.opacity(0.04)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: isActive ? 2.0 : 1.2
                    )

                Text("OK")
                    .font(.system(size: diameter * 0.088, weight: .bold, design: .rounded))
                    .tracking(0.8)
                    .foregroundColor(isActive ? .white : RemoteTheme.textPrimary)
            }
            .frame(width: okDiameter, height: okDiameter)
            .shadow(
                color: isActive ? accentColor.opacity(0.55) : Color.black.opacity(0.55),
                radius: isActive ? 14 : 10,
                x: 0,
                y: isActive ? 0 : 6
            )
        }
        .buttonStyle(TactileButtonStyle(pressedScale: 0.91, glowColor: accentColor))
        .accessibilityLabel("OK")
    }

    private func startPoint(for command: TVRemoteCommand) -> UnitPoint {
        switch command {
        case .up: return .top
        case .down: return .bottom
        case .left: return .leading
        case .right: return .trailing
        default: return .center
        }
    }
}

/// Exact circular ring sector shape used both for directional highlights and non-overlapping hit testing.
private struct DPadQuadrantShape: Shape {
    let startAngle: Angle
    let endAngle: Angle
    let innerRadiusRatio: CGFloat

    func path(in rect: CGRect) -> Path {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let outerRadius = min(rect.width, rect.height) / 2
        let innerRadius = outerRadius * innerRadiusRatio

        var path = Path()
        path.addArc(
            center: center,
            radius: outerRadius,
            startAngle: startAngle,
            endAngle: endAngle,
            clockwise: false
        )
        path.addArc(
            center: center,
            radius: innerRadius,
            startAngle: endAngle,
            endAngle: startAngle,
            clockwise: true
        )
        path.closeSubpath()
        return path
    }
}

struct DPadView_Previews: PreviewProvider {
    static var previews: some View {
        ZStack {
            RemoteTheme.backgroundGradient.ignoresSafeArea()
            DPadView(
                diameter: 248,
                accentColor: RemoteTheme.miOrange,
                activeCommand: .up,
                onBeginHold: { _ in },
                onEndHold: {},
                onTap: { _ in }
            )
        }
        .preferredColorScheme(.dark)
    }
}
#endif
