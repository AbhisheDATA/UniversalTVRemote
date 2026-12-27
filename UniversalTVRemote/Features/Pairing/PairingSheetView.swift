import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// 6-slot hexadecimal PIN code entry sheet used for Android TV Remote Protocol v2 pairing.
public struct PairingSheetView: View {
    public let device: TVDevice
    public let errorMessage: String?
    public let isSubmitting: Bool
    private let onSubmit: (String) -> Void
    private let onCancel: () -> Void

    @State private var rawCode: String = ""
    @FocusState private var isCodeFieldFocused: Bool

    private let codeLength: Int = 6

    public init(
        device: TVDevice,
        errorMessage: String?,
        isSubmitting: Bool,
        onSubmit: @escaping (String) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.device = device
        self.errorMessage = errorMessage
        self.isSubmitting = isSubmitting
        self.onSubmit = onSubmit
        self.onCancel = onCancel
    }

    private var accentColor: Color {
        RemoteTheme.platformColor(for: device.platform)
    }

    private var normalizedCode: String {
        TVInputValidator.normalizePairingCode(rawCode)
    }

    private var isCodeComplete: Bool {
        TVInputValidator.isValidPairingCode(normalizedCode)
    }

    private var digits: [String] {
        normalizedCode.map { String($0) }
    }

    public var body: some View {
        ZStack {
            RemoteTheme.backgroundGradient
                .ignoresSafeArea()

            Circle()
                .fill(accentColor.opacity(0.16))
                .frame(width: 280, height: 280)
                .blur(radius: 85)
                .offset(y: -180)

            VStack(spacing: 22) {
                Capsule(style: .continuous)
                    .fill(RemoteTheme.surfaceHighlight)
                    .frame(width: 38, height: 5)
                    .padding(.top, 10)

                Spacer(minLength: 4)

                ZStack {
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .fill(accentColor.opacity(0.14))
                        .overlay(
                            RoundedRectangle(cornerRadius: 22, style: .continuous)
                                .stroke(accentColor.opacity(0.45), lineWidth: 1.5)
                        )
                    Image(systemName: "lock.shield.fill")
                        .font(.system(size: 32, weight: .semibold))
                        .foregroundColor(accentColor)
                }
                .frame(width: 72, height: 72)

                VStack(spacing: 8) {
                    Text("Pair with TV")
                        .font(.title2.weight(.bold))
                        .foregroundColor(RemoteTheme.textPrimary)

                    Text("Enter the 6-character code shown on \(device.name)")
                        .font(.subheadline)
                        .foregroundColor(RemoteTheme.textSecondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 18)

                    HStack(spacing: 6) {
                        Text(device.platform.shortBadge)
                            .font(.caption2.weight(.bold))
                            .foregroundColor(accentColor)
                        Text("•")
                            .font(.caption2)
                            .foregroundColor(RemoteTheme.textTertiary)
                        Text(device.host)
                            .font(.caption2.weight(.medium))
                            .foregroundColor(RemoteTheme.textSecondary)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(
                        Capsule(style: .continuous)
                            .fill(RemoteTheme.surfacePrimary)
                            .overlay(
                                Capsule(style: .continuous)
                                    .stroke(RemoteTheme.surfaceStroke, lineWidth: 1)
                            )
                    )
                    .padding(.top, 2)
                }

                codeInputSlots
                    .padding(.top, 6)

                HStack(spacing: 14) {
                    Text("Hex characters only: 0–9 and A–F")
                        .font(.caption)
                        .foregroundColor(RemoteTheme.textTertiary)

                    #if canImport(UIKit)
                    Button {
                        pasteCodeFromClipboard()
                    } label: {
                        Label("Paste", systemImage: "doc.on.clipboard")
                            .font(.caption.weight(.semibold))
                            .foregroundColor(accentColor)
                    }
                    .disabled(isSubmitting)
                    #endif
                }

                if let errorMessage, !errorMessage.isEmpty {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundColor(RemoteTheme.powerRed)
                        Text(errorMessage)
                            .font(.footnote.weight(.medium))
                            .foregroundColor(RemoteTheme.textPrimary)
                            .multilineTextAlignment(.leading)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: RemoteTheme.cornerRadiusSmall, style: .continuous)
                            .fill(RemoteTheme.powerRed.opacity(0.14))
                            .overlay(
                                RoundedRectangle(cornerRadius: RemoteTheme.cornerRadiusSmall, style: .continuous)
                                    .stroke(RemoteTheme.powerRed.opacity(0.4), lineWidth: 1)
                            )
                    )
                    .padding(.horizontal, 22)
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
                }

                Spacer(minLength: 8)

                HStack(spacing: 12) {
                    Button {
                        onCancel()
                    } label: {
                        Text("Cancel")
                            .font(.headline)
                            .foregroundColor(RemoteTheme.textPrimary)
                            .frame(maxWidth: .infinity)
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

                    Button {
                        submitCode()
                    } label: {
                        HStack(spacing: 8) {
                            if isSubmitting {
                                ProgressView()
                                    .tint(.white)
                                Text("Pairing...")
                                    .font(.headline)
                            } else {
                                Text("Pair")
                                    .font(.headline)
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.subheadline.weight(.bold))
                            }
                        }
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 52)
                        .background(
                            RoundedRectangle(cornerRadius: RemoteTheme.cornerRadiusMedium, style: .continuous)
                                .fill(isCodeComplete && !isSubmitting ? accentColor : RemoteTheme.surfaceSecondary)
                        )
                    }
                    .buttonStyle(TactileButtonStyle(pressedScale: 0.96, glowColor: accentColor))
                    .disabled(!isCodeComplete || isSubmitting)
                }
                .padding(.horizontal, 22)
                .padding(.bottom, 22)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: errorMessage)
        .animation(.spring(response: 0.22, dampingFraction: 0.78), value: normalizedCode)
        .onAppear {
            Task {
                try? await Task.sleep(nanoseconds: 350_000_000)
                isCodeFieldFocused = true
            }
        }
    }

    private var codeInputSlots: some View {
        ZStack {
            TextField("", text: $rawCode)
                .keyboardType(.asciiCapable)
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
                .textContentType(.oneTimeCode)
                .focused($isCodeFieldFocused)
                .foregroundColor(.clear)
                .tint(.clear)
                .frame(width: 1, height: 1)
                .opacity(0.01)
                .disabled(isSubmitting)
                .onChange(of: rawCode) { newValue in
                    let normalized = TVInputValidator.normalizePairingCode(newValue)
                    if normalized != newValue {
                        rawCode = normalized
                    }
                }
                .onSubmit {
                    submitCode()
                }
                .accessibilityLabel("6-character hexadecimal pairing code")

            HStack(spacing: 10) {
                ForEach(0..<codeLength, id: \.self) { index in
                    let character = index < digits.count ? digits[index] : nil
                    let isActiveSlot = isCodeFieldFocused && (
                        index == digits.count || (index == codeLength - 1 && digits.count == codeLength)
                    )

                    ZStack {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(
                                character != nil
                                ? RemoteTheme.surfaceSecondary
                                : RemoteTheme.surfacePrimary
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .stroke(
                                        isActiveSlot
                                        ? accentColor
                                        : (character != nil ? accentColor.opacity(0.55) : RemoteTheme.surfaceStroke),
                                        lineWidth: isActiveSlot ? 2 : 1
                                    )
                            )
                            .shadow(
                                color: isActiveSlot ? accentColor.opacity(0.35) : Color.clear,
                                radius: isActiveSlot ? 10 : 0,
                                x: 0,
                                y: 2
                            )

                        if let character {
                            Text(character)
                                .font(.system(size: 28, weight: .bold, design: .monospaced))
                                .foregroundColor(RemoteTheme.textPrimary)
                        } else {
                            RoundedRectangle(cornerRadius: 2, style: .continuous)
                                .fill(isActiveSlot ? accentColor.opacity(0.85) : RemoteTheme.surfaceHighlight)
                                .frame(width: isActiveSlot ? 16 : 10, height: 3)
                        }
                    }
                    .frame(maxWidth: 52)
                    .frame(height: 64)
                }
            }
            .padding(.horizontal, 18)
            .contentShape(Rectangle())
            .onTapGesture {
                if !isSubmitting {
                    isCodeFieldFocused = true
                }
            }
        }
    }

    private func submitCode() {
        guard isCodeComplete, !isSubmitting else { return }
        isCodeFieldFocused = false
        onSubmit(normalizedCode)
    }

    #if canImport(UIKit)
    private func pasteCodeFromClipboard() {
        guard let pasted = UIPasteboard.general.string else { return }
        let normalized = TVInputValidator.normalizePairingCode(pasted)
        if !normalized.isEmpty {
            rawCode = normalized
        }
    }
    #endif
}

struct PairingSheetView_Previews: PreviewProvider {
    static var previews: some View {
        PairingSheetView(
            device: TVDevice(
                id: "preview-android-tv",
                name: "Living Room Mi TV",
                host: "192.168.1.42",
                platform: .androidTV,
                modelName: "Mi TV P1 55\""
            ),
            errorMessage: nil,
            isSubmitting: false,
            onSubmit: { _ in },
            onCancel: {}
        )
        .preferredColorScheme(.dark)
    }
}
