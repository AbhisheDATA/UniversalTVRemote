#if canImport(SwiftUI)
import SwiftUI

/// Mi-Remote-inspired top bar with Power ring, active TV selector pill, Source input, and TV Settings buttons.
public struct TopControlBarView: View {
    public let activeDevice: TVDevice?
    public let connectionState: TVConnectionState
    public let isPowerOn: Bool
    public let canWake: Bool
    public let supportsInputSelection: Bool
    public let accentColor: Color
    public let onPowerTap: () -> Void
    public let onSelectDevice: () -> Void
    public let onSourceTap: () -> Void
    public let onSettingsTap: () -> Void

    @State private var isPulsing: Bool = false

    public init(
        activeDevice: TVDevice?,
        connectionState: TVConnectionState,
        isPowerOn: Bool,
        canWake: Bool = false,
        supportsInputSelection: Bool = true,
        accentColor: Color,
        onPowerTap: @escaping () -> Void,
        onSelectDevice: @escaping () -> Void,
        onSourceTap: @escaping () -> Void,
        onSettingsTap: @escaping () -> Void
    ) {
        self.activeDevice = activeDevice
        self.connectionState = connectionState
        self.isPowerOn = isPowerOn
        self.canWake = canWake
        self.supportsInputSelection = supportsInputSelection
        self.accentColor = accentColor
        self.onPowerTap = onPowerTap
        self.onSelectDevice = onSelectDevice
        self.onSourceTap = onSourceTap
        self.onSettingsTap = onSettingsTap
    }

    public var body: some View {
        HStack(spacing: 10) {
            powerButton

            deviceSelectorPill

            HStack(spacing: 8) {
                if supportsInputSelection {
                    topIconButton(
                        systemImage: "rectangle.on.rectangle",
                        accessibilityLabel: "Input Source",
                        action: onSourceTap
                    )
                }

                topIconButton(
                    systemImage: "slider.horizontal.3",
                    accessibilityLabel: "TV Settings",
                    action: onSettingsTap
                )
            }
        }
        .onAppear {
            updatePulseAnimation()
        }
        .onChange(of: connectionState) { _ in
            updatePulseAnimation()
        }
    }

    // MARK: - Power Button

    private var powerIsLit: Bool {
        connectionState.isConnected && isPowerOn
    }

    private var powerButton: some View {
        Button(action: onPowerTap) {
            ZStack {
                Circle()
                    .fill(
                        RadialGradient(
                            colors: powerIsLit
                                ? [RemoteTheme.powerRed.opacity(0.28), Color(hex: "#1E1418")]
                                : [Color(hex: "#232632"), Color(hex: "#15171F")],
                            center: .center,
                            startRadius: 2,
                            endRadius: 24
                        )
                    )

                Circle()
                    .strokeBorder(
                        powerIsLit
                            ? RemoteTheme.powerRed.opacity(0.85)
                            : RemoteTheme.surfaceHighlight.opacity(0.7),
                        lineWidth: powerIsLit ? 1.8 : 1.0
                    )

                Image(systemName: "power")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundColor(
                        powerIsLit
                            ? RemoteTheme.powerRed
                            : (canWake ? RemoteTheme.warningAmber.opacity(0.9) : RemoteTheme.textSecondary)
                    )
            }
            .frame(width: RemoteTheme.buttonMinTapSize, height: RemoteTheme.buttonMinTapSize)
            .shadow(
                color: powerIsLit ? RemoteTheme.powerRed.opacity(0.45) : .black.opacity(0.35),
                radius: powerIsLit ? 10 : 5,
                x: 0,
                y: powerIsLit ? 0 : 3
            )
            .overlay(alignment: .topTrailing) {
                if !powerIsLit && canWake && activeDevice != nil {
                    Circle()
                        .fill(RemoteTheme.warningAmber)
                        .frame(width: 8, height: 8)
                        .overlay(Circle().stroke(RemoteTheme.canvasBackground, lineWidth: 1.5))
                        .offset(x: -2, y: 2)
                }
            }
        }
        .buttonStyle(TactileButtonStyle(pressedScale: 0.90, glowColor: RemoteTheme.powerRed))
        .accessibilityLabel(powerIsLit ? "Turn TV Off" : (canWake ? "Wake TV" : "Power"))
    }

    // MARK: - Active TV Selector Pill

    private var deviceSelectorPill: some View {
        Button(action: onSelectDevice) {
            HStack(spacing: 8) {
                statusIndicator

                VStack(alignment: .leading, spacing: 1) {
                    Text(activeDevice?.name ?? "Select TV")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(RemoteTheme.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    HStack(spacing: 5) {
                        if let device = activeDevice {
                            Text(device.platform.shortBadge)
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundColor(RemoteTheme.platformColor(for: device.platform))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(
                                    Capsule()
                                        .fill(RemoteTheme.platformColor(for: device.platform).opacity(0.14))
                                )

                            Text(compactStatusText)
                                .font(.system(size: 10, weight: .medium))
                                .foregroundColor(statusTextColor)
                                .lineLimit(1)
                        } else {
                            Text("Tap to connect or demo")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundColor(RemoteTheme.textSecondary)
                                .lineLimit(1)
                        }
                    }
                }

                Spacer(minLength: 2)

                Image(systemName: "chevron.down")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(RemoteTheme.textSecondary)
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: RemoteTheme.buttonMinTapSize)
            .background(
                Capsule(style: .continuous)
                    .fill(RemoteTheme.surfaceGradient)
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [
                                RemoteTheme.surfaceHighlight,
                                RemoteTheme.surfaceStroke
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 1
                    )
            )
        }
        .buttonStyle(TactileButtonStyle(pressedScale: 0.96, glowColor: accentColor))
        .accessibilityLabel(
            activeDevice.map { "\($0.name), \(compactStatusText). Switch TV." } ?? "Select TV"
        )
    }

    private var statusIndicator: some View {
        ZStack {
            if shouldPulse {
                Circle()
                    .fill(statusDotColor.opacity(0.35))
                    .frame(width: 14, height: 14)
                    .scaleEffect(isPulsing ? 1.25 : 0.75)
                    .opacity(isPulsing ? 0.25 : 0.75)
            }

            Circle()
                .fill(statusDotColor)
                .frame(width: 8, height: 8)
                .shadow(color: statusDotColor.opacity(0.75), radius: 4, x: 0, y: 0)
        }
        .frame(width: 14, height: 14)
    }

    private var shouldPulse: Bool {
        switch connectionState {
        case .discovering, .connecting, .reconnecting, .awaitingTVApproval, .awaitingPinCode:
            return true
        default:
            return false
        }
    }

    private var statusDotColor: Color {
        guard activeDevice != nil else { return RemoteTheme.textTertiary }
        switch connectionState {
        case .connected:
            return isPowerOn ? RemoteTheme.connectedGreen : RemoteTheme.warningAmber
        case .discovering, .connecting, .reconnecting:
            return RemoteTheme.warningAmber
        case .awaitingTVApproval, .awaitingPinCode:
            return RemoteTheme.miOrange
        case .failed:
            return RemoteTheme.powerRed
        case .disconnected:
            return RemoteTheme.textTertiary
        }
    }

    private var statusTextColor: Color {
        switch connectionState {
        case .connected:
            return isPowerOn ? RemoteTheme.connectedGreen : RemoteTheme.warningAmber
        case .failed:
            return RemoteTheme.powerRed
        case .awaitingTVApproval, .awaitingPinCode:
            return RemoteTheme.miOrange
        default:
            return RemoteTheme.textSecondary
        }
    }

    private var compactStatusText: String {
        if case .connected = connectionState, !isPowerOn {
            return "Standby"
        }
        return connectionState.statusLabel
    }

    // MARK: - Trailing Action Buttons

    private func topIconButton(
        systemImage: String,
        accessibilityLabel: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .fill(RemoteTheme.surfaceGradient)

                Circle()
                    .strokeBorder(RemoteTheme.surfaceStroke, lineWidth: 1)

                Image(systemName: systemImage)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundColor(RemoteTheme.textPrimary)
            }
            .frame(width: 42, height: 42)
        }
        .buttonStyle(TactileButtonStyle(pressedScale: 0.91, glowColor: accentColor))
        .accessibilityLabel(accessibilityLabel)
    }

    private func updatePulseAnimation() {
        if shouldPulse {
            withAnimation(.easeInOut(duration: 0.85).repeatForever(autoreverses: true)) {
                isPulsing = true
            }
        } else {
            withAnimation(.easeOut(duration: 0.2)) {
                isPulsing = false
            }
        }
    }
}

struct TopControlBarView_Previews: PreviewProvider {
    static var previews: some View {
        ZStack {
            RemoteTheme.backgroundGradient.ignoresSafeArea()
            TopControlBarView(
                activeDevice: .demoDevice,
                connectionState: .connected,
                isPowerOn: true,
                canWake: true,
                accentColor: RemoteTheme.miOrange,
                onPowerTap: {},
                onSelectDevice: {},
                onSourceTap: {},
                onSettingsTap: {}
            )
            .padding()
        }
        .preferredColorScheme(.dark)
    }
}
#endif
