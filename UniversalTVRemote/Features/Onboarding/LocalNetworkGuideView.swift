import SwiftUI

/// 3-step visual onboarding sheet explaining Wi-Fi discovery, TV pairing, and Demo Mode.
public struct LocalNetworkGuideView: View {
    private let onContinue: () -> Void

    @State private var currentStep: Int = 0
    private let totalSteps: Int = 3

    public init(onContinue: @escaping () -> Void) {
        self.onContinue = onContinue
    }

    private var stepAccent: Color {
        switch currentStep {
        case 0: return RemoteTheme.samsungBlue
        case 1: return RemoteTheme.androidGreen
        default: return RemoteTheme.miOrange
        }
    }

    public var body: some View {
        ZStack {
            RemoteTheme.backgroundGradient
                .ignoresSafeArea()

            Circle()
                .fill(stepAccent.opacity(0.16))
                .frame(width: 320, height: 320)
                .blur(radius: 90)
                .offset(y: -170)
                .animation(.easeInOut(duration: 0.45), value: currentStep)

            VStack(spacing: 0) {
                headerBar

                TabView(selection: $currentStep) {
                    wifiStep
                        .tag(0)
                    pairingStep
                        .tag(1)
                    demoStep
                        .tag(2)
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .animation(.easeInOut(duration: 0.28), value: currentStep)

                footerControls
            }
        }
        .preferredColorScheme(.dark)
    }

    private var headerBar: some View {
        HStack {
            HStack(spacing: 8) {
                Image(systemName: "av.remote.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(RemoteTheme.miOrange)
                Text("Quick Setup")
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(RemoteTheme.textSecondary)
            }

            Spacer()

            Button("Skip") {
                onContinue()
            }
            .font(.subheadline.weight(.medium))
            .foregroundColor(RemoteTheme.textSecondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
        }
        .padding(.horizontal, 20)
        .padding(.top, 18)
        .padding(.bottom, 8)
    }

    private var wifiStep: some View {
        VStack(spacing: 24) {
            Spacer(minLength: 12)

            ZStack {
                Circle()
                    .stroke(RemoteTheme.samsungBlue.opacity(0.22), lineWidth: 1.5)
                    .frame(width: 190, height: 190)
                Circle()
                    .stroke(RemoteTheme.samsungBlue.opacity(0.35), lineWidth: 1.5)
                    .frame(width: 136, height: 136)

                HStack(spacing: 26) {
                    iconBadge(systemName: "iphone", color: RemoteTheme.textPrimary, size: 54)
                    Image(systemName: "wifi")
                        .font(.system(size: 32, weight: .bold))
                        .foregroundColor(RemoteTheme.samsungBlue)
                    iconBadge(systemName: "tv.fill", color: RemoteTheme.samsungBlue, size: 54)
                }
            }
            .padding(.bottom, 6)

            VStack(spacing: 12) {
                Text("Same Wi-Fi & Local Network")
                    .font(.title2.weight(.bold))
                    .foregroundColor(RemoteTheme.textPrimary)
                    .multilineTextAlignment(.center)

                Text("Connect your iPhone and TV to the same Wi-Fi network. When iOS asks for Local Network permission, tap Allow so nearby Smart TVs can be found.")
                    .font(.body)
                    .foregroundColor(RemoteTheme.textSecondary)
                    .multilineTextAlignment(.center)
                    .lineSpacing(4)
            }
            .padding(.horizontal, 28)

            VStack(alignment: .leading, spacing: 12) {
                checklistRow(
                    icon: "checkmark.shield.fill",
                    color: RemoteTheme.connectedGreen,
                    text: "No cloud account required — control stays on your LAN."
                )
                checklistRow(
                    icon: "wifi.exclamationmark",
                    color: RemoteTheme.warningAmber,
                    text: "Pause VPNs and avoid isolated guest Wi-Fi networks."
                )
            }
            .padding(18)
            .remoteCard(cornerRadius: RemoteTheme.cornerRadiusMedium)
            .padding(.horizontal, 24)

            Spacer(minLength: 16)
        }
    }

    private var pairingStep: some View {
        VStack(spacing: 22) {
            Spacer(minLength: 12)

            VStack(spacing: 12) {
                Text("One-Time TV Pairing")
                    .font(.title2.weight(.bold))
                    .foregroundColor(RemoteTheme.textPrimary)
                    .multilineTextAlignment(.center)

                Text("First-time setup takes seconds and stays securely saved in your iOS Keychain.")
                    .font(.body)
                    .foregroundColor(RemoteTheme.textSecondary)
                    .multilineTextAlignment(.center)
                    .lineSpacing(3)
            }
            .padding(.horizontal, 28)

            VStack(spacing: 14) {
                platformPairCard(
                    badge: "Tizen",
                    title: "Samsung Smart TV",
                    description: "When connecting for the first time, grab your TV remote and select \"Allow\" on the popup message shown on screen.",
                    detail: "2016+ models • Encrypted WebSocket + Wake-on-LAN",
                    icon: "tv",
                    color: RemoteTheme.samsungBlue
                )

                platformPairCard(
                    badge: "Android/Google",
                    title: "Android TV / Mi TV / Google TV",
                    description: "A 6-character hex code appears on your TV. Enter it in the pairing sheet to link this iPhone securely.",
                    detail: "Mi TV, Sony, TCL, Hisense, Philips, Shield, Chromecast",
                    icon: "tv.and.mediabox",
                    color: RemoteTheme.androidGreen
                )
            }
            .padding(.horizontal, 22)

            Spacer(minLength: 16)
        }
    }

    private var demoStep: some View {
        VStack(spacing: 24) {
            Spacer(minLength: 12)

            ZStack {
                Circle()
                    .fill(RemoteTheme.miOrange.opacity(0.16))
                    .frame(width: 158, height: 158)
                Circle()
                    .stroke(RemoteTheme.miOrange.opacity(0.45), lineWidth: 1.5)
                    .frame(width: 124, height: 124)
                Image(systemName: "sparkles.tv")
                    .font(.system(size: 52, weight: .semibold))
                    .foregroundColor(RemoteTheme.miOrange)
            }

            VStack(spacing: 12) {
                Text("Try Demo TV Anytime")
                    .font(.title2.weight(.bold))
                    .foregroundColor(RemoteTheme.textPrimary)
                    .multilineTextAlignment(.center)

                Text("Away from your living room? Pick Demo TV in Devices to test every control, haptic feedback, live volume bar, keyboard input, and app launcher instantly.")
                    .font(.body)
                    .foregroundColor(RemoteTheme.textSecondary)
                    .multilineTextAlignment(.center)
                    .lineSpacing(4)
            }
            .padding(.horizontal, 28)

            HStack(spacing: 12) {
                featureChip(icon: "dpad.fill", label: "D-Pad & Trackpad")
                featureChip(icon: "keyboard", label: "TV Keyboard")
                featureChip(icon: "square.grid.2x2.fill", label: "Apps")
            }
            .padding(.horizontal, 20)

            Text("You can also add any Samsung or Android TV manually by IP address from the Devices tab.")
                .font(.footnote)
                .foregroundColor(RemoteTheme.textTertiary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)

            Spacer(minLength: 16)
        }
    }

    private var footerControls: some View {
        VStack(spacing: 20) {
            HStack(spacing: 8) {
                ForEach(0..<totalSteps, id: \.self) { index in
                    Capsule(style: .continuous)
                        .fill(index == currentStep ? stepAccent : RemoteTheme.surfaceHighlight)
                        .frame(width: index == currentStep ? 26 : 8, height: 8)
                        .animation(.spring(response: 0.3, dampingFraction: 0.78), value: currentStep)
                }
            }

            HStack(spacing: 12) {
                if currentStep > 0 {
                    Button {
                        withAnimation(.easeInOut(duration: 0.25)) {
                            currentStep -= 1
                        }
                    } label: {
                        Text("Back")
                            .font(.headline)
                            .foregroundColor(RemoteTheme.textPrimary)
                            .frame(maxWidth: 100)
                            .frame(height: 52)
                            .background(
                                RoundedRectangle(cornerRadius: RemoteTheme.cornerRadiusMedium, style: .continuous)
                                    .fill(RemoteTheme.surfacePrimary)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: RemoteTheme.cornerRadiusMedium, style: .continuous)
                                            .stroke(RemoteTheme.surfaceStroke, lineWidth: 1)
                                    )
                            )
                    }
                    .buttonStyle(TactileButtonStyle(pressedScale: 0.96))
                }

                Button {
                    if currentStep < totalSteps - 1 {
                        withAnimation(.easeInOut(duration: 0.25)) {
                            currentStep += 1
                        }
                    } else {
                        onContinue()
                    }
                } label: {
                    HStack(spacing: 8) {
                        Text(currentStep == totalSteps - 1 ? "Get Started" : "Next")
                            .font(.headline)
                        Image(systemName: currentStep == totalSteps - 1 ? "arrow.right.circle.fill" : "chevron.right")
                            .font(.subheadline.weight(.bold))
                    }
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 52)
                    .background(
                        RoundedRectangle(cornerRadius: RemoteTheme.cornerRadiusMedium, style: .continuous)
                            .fill(stepAccent)
                    )
                }
                .buttonStyle(TactileButtonStyle(pressedScale: 0.96, glowColor: stepAccent))
            }
            .padding(.horizontal, 22)
        }
        .padding(.bottom, 26)
        .padding(.top, 10)
    }

    private func iconBadge(systemName: String, color: Color, size: CGFloat) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(RemoteTheme.surfacePrimary)
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(RemoteTheme.surfaceHighlight, lineWidth: 1)
                )
            Image(systemName: systemName)
                .font(.system(size: size * 0.44, weight: .semibold))
                .foregroundColor(color)
        }
        .frame(width: size, height: size)
    }

    private func checklistRow(icon: String, color: Color, text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.body)
                .foregroundColor(color)
                .padding(.top, 1)
            Text(text)
                .font(.subheadline)
                .foregroundColor(RemoteTheme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }

    private func platformPairCard(
        badge: String,
        title: String,
        description: String,
        detail: String,
        icon: String,
        color: Color
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(color.opacity(0.18))
                    Image(systemName: icon)
                        .font(.title3.weight(.semibold))
                        .foregroundColor(color)
                }
                .frame(width: 44, height: 44)

                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.headline)
                        .foregroundColor(RemoteTheme.textPrimary)
                    Text(badge)
                        .font(.caption2.weight(.bold))
                        .foregroundColor(color)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(
                            Capsule(style: .continuous)
                                .fill(color.opacity(0.16))
                        )
                }
                Spacer(minLength: 0)
            }

            Text(description)
                .font(.subheadline)
                .foregroundColor(RemoteTheme.textSecondary)
                .lineSpacing(2)

            Text(detail)
                .font(.caption)
                .foregroundColor(RemoteTheme.textTertiary)
        }
        .padding(16)
        .remoteCard(cornerRadius: RemoteTheme.cornerRadiusMedium)
    }

    private func featureChip(icon: String, label: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: icon)
                .font(.subheadline.weight(.semibold))
                .foregroundColor(RemoteTheme.miOrange)
            Text(label)
                .font(.caption2.weight(.medium))
                .foregroundColor(RemoteTheme.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .padding(.horizontal, 6)
        .remoteCard(cornerRadius: RemoteTheme.cornerRadiusSmall)
    }
}

struct LocalNetworkGuideView_Previews: PreviewProvider {
    static var previews: some View {
        LocalNetworkGuideView(onContinue: {})
            .preferredColorScheme(.dark)
    }
}
