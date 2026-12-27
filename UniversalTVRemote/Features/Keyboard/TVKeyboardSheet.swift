#if canImport(SwiftUI)
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// Dark modal keyboard sheet for sending text, backspaces, clipboard pastes, and search confirms to the TV.
public struct TVKeyboardSheet: View {
    public let textFieldState: TVTextFieldState
    public let accentColor: Color
    public let onSendText: (String) -> Void
    public let onBackspace: () -> Void
    public let onConfirm: () -> Void
    public let onDismiss: () -> Void

    @FocusState private var isInputFocused: Bool
    @State private var draftText: String = ""
    @State private var lastSyncedText: String = ""
    @State private var sendImmediately: Bool = false
    @State private var feedbackText: String?
    @State private var focusTask: Task<Void, Never>?
    @State private var feedbackTask: Task<Void, Never>?

    public init(
        textFieldState: TVTextFieldState,
        accentColor: Color,
        onSendText: @escaping (String) -> Void,
        onBackspace: @escaping () -> Void,
        onConfirm: @escaping () -> Void,
        onDismiss: @escaping () -> Void
    ) {
        self.textFieldState = textFieldState
        self.accentColor = accentColor
        self.onSendText = onSendText
        self.onBackspace = onBackspace
        self.onConfirm = onConfirm
        self.onDismiss = onDismiss
    }

    public var body: some View {
        ZStack {
            RemoteTheme.backgroundGradient.ignoresSafeArea()

            VStack(spacing: 14) {
                headerBar
                tvFieldInfoBanner
                inputFieldCard
                quickActionChips
                sendModeToggle
                primaryActionButtons
                Spacer(minLength: 0)
            }
            .padding(.horizontal, RemoteTheme.screenPadding)
            .padding(.top, 18)
            .padding(.bottom, 16)
        }
        .preferredColorScheme(.dark)
        .onAppear {
            if !textFieldState.currentValue.isEmpty && draftText.isEmpty {
                draftText = textFieldState.currentValue
                lastSyncedText = textFieldState.currentValue
            }
            focusTask?.cancel()
            focusTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 160_000_000)
                guard !Task.isCancelled else { return }
                isInputFocused = true
            }
        }
        .onDisappear {
            focusTask?.cancel()
            feedbackTask?.cancel()
        }
    }

    // MARK: - Subviews

    private var headerBar: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Image(systemName: "keyboard.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(accentColor)
                    Text("TV Keyboard")
                        .font(.headline.weight(.bold))
                        .foregroundColor(RemoteTheme.textPrimary)
                }

                if let feedback = feedbackText {
                    Text(feedback)
                        .font(.caption2.weight(.semibold))
                        .foregroundColor(RemoteTheme.connectedGreen)
                        .transition(.opacity)
                } else if textFieldState.isFocused {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(RemoteTheme.connectedGreen)
                            .frame(width: 6, height: 6)
                        Text("Text field active on TV")
                            .font(.caption2.weight(.medium))
                            .foregroundColor(RemoteTheme.textSecondary)
                    }
                }
            }

            Spacer()

            Button("Done") {
                isInputFocused = false
                onDismiss()
            }
            .font(.subheadline.weight(.semibold))
            .foregroundColor(RemoteTheme.textPrimary)
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(
                Capsule()
                    .fill(RemoteTheme.surfaceSecondary)
                    .overlay(Capsule().stroke(RemoteTheme.surfaceStroke, lineWidth: 1))
            )
            .buttonStyle(TactileButtonStyle())
        }
    }

    @ViewBuilder
    private var tvFieldInfoBanner: some View {
        let label = textFieldState.label?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !label.isEmpty {
            HStack(spacing: 8) {
                Image(systemName: "tv")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(accentColor)
                Text("TV Field: \(label)")
                    .font(.caption.weight(.medium))
                    .foregroundColor(RemoteTheme.textSecondary)
                    .lineLimit(1)
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: RemoteTheme.cornerRadiusSmall, style: .continuous)
                    .fill(RemoteTheme.surfacePrimary)
                    .overlay(
                        RoundedRectangle(cornerRadius: RemoteTheme.cornerRadiusSmall, style: .continuous)
                            .stroke(RemoteTheme.surfaceStroke, lineWidth: 1)
                    )
            )
        }
    }

    private var inputFieldCard: some View {
        VStack(alignment: .trailing, spacing: 8) {
            HStack(spacing: 10) {
                TextField(
                    textFieldState.label?.isEmpty == false ? (textFieldState.label ?? "Type for your TV…") : "Type for your TV…",
                    text: $draftText
                )
                .font(.body)
                .foregroundColor(RemoteTheme.textPrimary)
                .focused($isInputFocused)
                .submitLabel(.search)
                .autocorrectionDisabled(false)
                .textInputAutocapitalization(.never)
                .onSubmit {
                    handleConfirm()
                }
                .onChange(of: draftText) { newValue in
                    guard sendImmediately else { return }
                    syncLiveDiff(from: lastSyncedText, to: newValue)
                }

                if !draftText.isEmpty {
                    Button {
                        clearDraft()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.subheadline)
                            .foregroundColor(RemoteTheme.textTertiary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear text")
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(
                RoundedRectangle(cornerRadius: RemoteTheme.cornerRadiusSmall + 2, style: .continuous)
                    .fill(RemoteTheme.surfacePrimary)
                    .overlay(
                        RoundedRectangle(cornerRadius: RemoteTheme.cornerRadiusSmall + 2, style: .continuous)
                            .stroke(isInputFocused ? accentColor.opacity(0.75) : RemoteTheme.surfaceStroke, lineWidth: 1.3)
                    )
            )

            Text("\(draftText.count) \(draftText.count == 1 ? "char" : "chars")")
                .font(.caption2.monospacedDigit())
                .foregroundColor(RemoteTheme.textTertiary)
                .padding(.trailing, 4)
        }
    }

    private var quickActionChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chipButton(title: "Paste", systemImage: "doc.on.clipboard") {
                    pasteFromClipboard()
                }

                chipButton(title: "Backspace", systemImage: "delete.left") {
                    handleBackspace()
                }

                chipButton(title: "Clear", systemImage: "trash", isDisabled: draftText.isEmpty) {
                    clearDraft()
                }

                chipButton(title: "Enter", systemImage: "return") {
                    handleConfirm()
                }
            }
        }
    }

    private func chipButton(
        title: String,
        systemImage: String,
        isDisabled: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: systemImage)
                    .font(.caption.weight(.semibold))
                Text(title)
                    .font(.caption.weight(.semibold))
            }
            .foregroundColor(isDisabled ? RemoteTheme.textTertiary : RemoteTheme.textPrimary)
            .padding(.horizontal, 12)
            .frame(height: 36)
            .background(
                Capsule()
                    .fill(RemoteTheme.surfacePrimary)
                    .overlay(Capsule().stroke(RemoteTheme.surfaceStroke, lineWidth: 1))
            )
            .opacity(isDisabled ? 0.55 : 1.0)
        }
        .disabled(isDisabled)
        .buttonStyle(TactileButtonStyle(pressedScale: 0.93, glowColor: accentColor))
    }

    private var sendModeToggle: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("Send immediately while typing")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(RemoteTheme.textPrimary)
                Text(sendImmediately ? "Keystrokes stream live to TV" : "Edit locally, then tap Send")
                    .font(.caption2)
                    .foregroundColor(RemoteTheme.textSecondary)
            }

            Spacer()

            Toggle("Send immediately", isOn: $sendImmediately)
                .labelsHidden()
                .tint(accentColor)
                .onChange(of: sendImmediately) { enabled in
                    if enabled {
                        lastSyncedText = draftText
                    }
                }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .remoteCard(cornerRadius: RemoteTheme.cornerRadiusSmall + 2)
    }

    private var primaryActionButtons: some View {
        HStack(spacing: 12) {
            Button {
                sendCurrentText()
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "paperplane.fill")
                        .font(.subheadline.weight(.semibold))
                    Text("Send")
                        .font(.subheadline.weight(.bold))
                }
                .foregroundColor(draftText.isEmpty ? RemoteTheme.textTertiary : RemoteTheme.textPrimary)
                .frame(maxWidth: .infinity, minHeight: RemoteTheme.buttonMinTapSize)
                .background(
                    RoundedRectangle(cornerRadius: RemoteTheme.cornerRadiusMedium, style: .continuous)
                        .fill(RemoteTheme.surfaceSecondary)
                        .overlay(
                            RoundedRectangle(cornerRadius: RemoteTheme.cornerRadiusMedium, style: .continuous)
                                .stroke(RemoteTheme.surfaceStroke, lineWidth: 1)
                        )
                )
            }
            .disabled(draftText.isEmpty)
            .buttonStyle(TactileButtonStyle(glowColor: accentColor))

            Button {
                handleConfirm()
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "magnifyingglass")
                        .font(.subheadline.weight(.bold))
                    Text("Enter / Search")
                        .font(.subheadline.weight(.bold))
                }
                .foregroundColor(.white)
                .frame(maxWidth: .infinity, minHeight: RemoteTheme.buttonMinTapSize)
                .background(
                    RoundedRectangle(cornerRadius: RemoteTheme.cornerRadiusMedium, style: .continuous)
                        .fill(accentColor)
                )
            }
            .buttonStyle(TactileButtonStyle(glowColor: accentColor))
        }
    }

    // MARK: - Actions

    private func sendCurrentText() {
        guard !draftText.isEmpty else { return }
        if sendImmediately {
            syncLiveDiff(from: lastSyncedText, to: draftText)
        } else {
            onSendText(draftText)
        }
        lastSyncedText = ""
        draftText = ""
        showFeedback("Sent to TV")
    }

    private func handleConfirm() {
        if !sendImmediately && !draftText.isEmpty {
            let textToSend = draftText
            lastSyncedText = ""
            draftText = ""
            onSendText(textToSend)
        } else if sendImmediately {
            syncLiveDiff(from: lastSyncedText, to: draftText)
        }
        onConfirm()
        showFeedback("Submitted on TV")
    }

    private func handleBackspace() {
        if !draftText.isEmpty {
            let updated = String(draftText.dropLast())
            lastSyncedText = updated
            draftText = updated
        }
        onBackspace()
    }

    private func clearDraft() {
        let previousCount = draftText.count
        lastSyncedText = ""
        draftText = ""
        if sendImmediately && previousCount > 0 {
            let deleteCount = min(previousCount, 32)
            for _ in 0..<deleteCount {
                onBackspace()
            }
        }
    }

    private func pasteFromClipboard() {
        #if canImport(UIKit)
        guard let pasted = UIPasteboard.general.string, !pasted.isEmpty else {
            showFeedback("Clipboard is empty")
            return
        }
        draftText.append(pasted)
        showFeedback(sendImmediately ? "Pasted & sent" : "Pasted from clipboard")
        #else
        showFeedback("Clipboard unavailable")
        #endif
    }

    private func syncLiveDiff(from oldText: String, to newText: String) {
        guard oldText != newText else { return }

        let oldChars = Array(oldText)
        let newChars = Array(newText)
        var commonPrefixCount = 0
        let minCount = min(oldChars.count, newChars.count)

        while commonPrefixCount < minCount && oldChars[commonPrefixCount] == newChars[commonPrefixCount] {
            commonPrefixCount += 1
        }

        let deletions = min(oldChars.count - commonPrefixCount, 24)
        for _ in 0..<deletions {
            onBackspace()
        }

        if commonPrefixCount < newChars.count {
            let appended = String(newChars[commonPrefixCount..<newChars.count])
            if !appended.isEmpty {
                onSendText(appended)
            }
        }

        lastSyncedText = newText
    }

    private func showFeedback(_ message: String) {
        feedbackTask?.cancel()
        withAnimation(.easeOut(duration: 0.16)) {
            feedbackText = message
        }
        feedbackTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.2)) {
                feedbackText = nil
            }
        }
    }
}

struct TVKeyboardSheet_Previews: PreviewProvider {
    static var previews: some View {
        TVKeyboardSheet(
            textFieldState: TVTextFieldState(
                isFocused: true,
                currentValue: "",
                label: "Search movies & shows"
            ),
            accentColor: RemoteTheme.miOrange,
            onSendText: { _ in },
            onBackspace: {},
            onConfirm: {},
            onDismiss: {}
        )
    }
}
#endif
