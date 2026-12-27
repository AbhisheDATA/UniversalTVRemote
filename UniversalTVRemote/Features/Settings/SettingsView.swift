import SwiftUI

/// Grouped dark settings view covering remote feel, connection preferences, pairing security info, guide, and app version.
public struct SettingsView: View {
    @ObservedObject private var session: TVSessionManager
    private let onShowGuide: () -> Void

    @State private var clientNameDraft: String = ""
    @FocusState private var isClientNameFocused: Bool

    public init(
        session: TVSessionManager,
        onShowGuide: @escaping () -> Void
    ) {
        self.session = session
        self.onShowGuide = onShowGuide
    }

    private var accentColor: Color {
        RemoteTheme.accent(
            useOrange: session.preferences.useAccentOrange,
            platform: session.activeDevice?.platform
        )
    }

    private var appVersionText: String {
        let info = Bundle.main.infoDictionary
        let shortVersion = info?["CFBundleShortVersionString"] as? String ?? "1.0.0"
        let buildNumber = info?["CFBundleVersion"] as? String ?? "1"
        return "\(shortVersion) (\(buildNumber))"
    }

    public var body: some View {
        Form {
            Section {
                Toggle(isOn: preferenceBinding(\.hapticsEnabled)) {
                    settingsRowLabel(
                        icon: "waveform",
                        color: accentColor,
                        title: "Haptics",
                        subtitle: "Tactile feedback on D-pad and button presses"
                    )
                }
                .tint(accentColor)

                Toggle(isOn: preferenceBinding(\.confirmPowerOff)) {
                    settingsRowLabel(
                        icon: "power",
                        color: RemoteTheme.powerRed,
                        title: "Confirm Power Off",
                        subtitle: "Ask for confirmation before turning off the TV"
                    )
                }
                .tint(accentColor)

                Toggle(isOn: preferenceBinding(\.useAccentOrange)) {
                    settingsRowLabel(
                        icon: "paintpalette.fill",
                        color: session.preferences.useAccentOrange
                            ? RemoteTheme.miOrange
                            : RemoteTheme.platformColor(for: session.activeDevice?.platform ?? .samsungTizen),
                        title: "Mi-Orange Accent",
                        subtitle: session.preferences.useAccentOrange
                            ? "Using signature Mi-Orange hardware highlight"
                            : "Using TV brand accent (Samsung Blue / Android Green)"
                    )
                }
                .tint(accentColor)
            } header: {
                sectionTitle("Remote Feel")
            }
            .listRowBackground(RemoteTheme.surfacePrimary)
            .listRowSeparatorTint(RemoteTheme.surfaceStroke)

            Section {
                Toggle(isOn: preferenceBinding(\.autoReconnect)) {
                    settingsRowLabel(
                        icon: "arrow.triangle.2.circlepath",
                        color: RemoteTheme.connectedGreen,
                        title: "Auto-Reconnect",
                        subtitle: "Reconnect to your last active TV on launch"
                    )
                }
                .tint(accentColor)

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 10) {
                        iconBadge("person.text.rectangle", color: RemoteTheme.samsungBlue)
                        Text("Client Device Name")
                            .font(.body)
                            .foregroundColor(RemoteTheme.textPrimary)
                    }

                    TextField("iPhone TV Remote", text: $clientNameDraft)
                        .focused($isClientNameFocused)
                        .textInputAutocapitalization(.words)
                        .autocorrectionDisabled()
                        .submitLabel(.done)
                        .foregroundColor(RemoteTheme.textPrimary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(RemoteTheme.surfaceSecondary)
                        )
                        .onSubmit {
                            commitClientDeviceName()
                        }

                    Text("Shown on your TV when approving a new remote connection.")
                        .font(.caption)
                        .foregroundColor(RemoteTheme.textTertiary)
                }
                .padding(.vertical, 4)

                Toggle(isOn: preferenceBinding(\.showDemoDevice)) {
                    settingsRowLabel(
                        icon: "sparkles.tv",
                        color: RemoteTheme.miOrange,
                        title: "Show Demo TV",
                        subtitle: "Keep the built-in virtual TV available in Devices"
                    )
                }
                .tint(accentColor)
            } header: {
                sectionTitle("Connection")
            }
            .listRowBackground(RemoteTheme.surfacePrimary)
            .listRowSeparatorTint(RemoteTheme.surfaceStroke)

            Section {
                infoCardRow(
                    icon: "tv",
                    color: RemoteTheme.samsungBlue,
                    title: "Samsung Device Connection Manager",
                    body: "For Tizen Smart TVs (2016+), manage approved phones under TV Settings → General → External Device Manager → Device Connection Manager → Device List. First-time TLS certificates are pinned locally (TOFU)."
                )

                infoCardRow(
                    icon: "key.fill",
                    color: RemoteTheme.androidGreen,
                    title: "Android TV Remote Service",
                    body: "Uses the official Android TV Remote v2 TLS protocol with a persistent RSA-2048 client identity stored in your iOS Keychain and verified by a 6-character hex code."
                )

                HStack {
                    settingsRowLabel(
                        icon: "shield.lefthalf.filled",
                        color: RemoteTheme.textSecondary,
                        title: "Saved TVs",
                        subtitle: "Tokens and certificates stay on this iPhone"
                    )
                    Spacer()
                    Text("\(session.savedDevices.count)")
                        .font(.subheadline.weight(.bold))
                        .foregroundColor(RemoteTheme.textPrimary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(
                            Capsule(style: .continuous)
                                .fill(RemoteTheme.surfaceSecondary)
                        )
                }
            } header: {
                sectionTitle("Pairing & Security")
            }
            .listRowBackground(RemoteTheme.surfacePrimary)
            .listRowSeparatorTint(RemoteTheme.surfaceStroke)

            Section {
                Button {
                    onShowGuide()
                } label: {
                    HStack(spacing: 12) {
                        iconBadge("questionmark.circle.fill", color: accentColor)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Help & Pairing Guide")
                                .font(.body.weight(.medium))
                                .foregroundColor(RemoteTheme.textPrimary)
                            Text("Local Network permissions, Samsung & Android TV tips")
                                .font(.caption)
                                .foregroundColor(RemoteTheme.textSecondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.bold))
                            .foregroundColor(RemoteTheme.textTertiary)
                    }
                }
                .padding(.vertical, 2)
            } header: {
                sectionTitle("Help & Guide")
            }
            .listRowBackground(RemoteTheme.surfacePrimary)
            .listRowSeparatorTint(RemoteTheme.surfaceStroke)

            Section {
                HStack {
                    Text("Version")
                        .foregroundColor(RemoteTheme.textPrimary)
                    Spacer()
                    Text(appVersionText)
                        .foregroundColor(RemoteTheme.textSecondary)
                }

                HStack {
                    Text("Supported Platforms")
                        .foregroundColor(RemoteTheme.textPrimary)
                    Spacer()
                    Text("Tizen • Android/Google")
                        .font(.subheadline)
                        .foregroundColor(RemoteTheme.textSecondary)
                }

                HStack(spacing: 8) {
                    Image(systemName: "info.circle.fill")
                        .foregroundColor(RemoteTheme.textTertiary)
                    Text("Zero third-party dependencies. All communication stays directly on your local Wi-Fi network.")
                        .font(.caption)
                        .foregroundColor(RemoteTheme.textTertiary)
                }
                .padding(.vertical, 2)
            } header: {
                sectionTitle("About")
            }
            .listRowBackground(RemoteTheme.surfacePrimary)
            .listRowSeparatorTint(RemoteTheme.surfaceStroke)
        }
        .scrollContentBackground(.hidden)
        .background(RemoteTheme.backgroundGradient.ignoresSafeArea())
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.large)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .toolbarBackground(RemoteTheme.elevatedBackground, for: .navigationBar)
        .onAppear {
            clientNameDraft = session.preferences.clientDeviceName
        }
        .onDisappear {
            commitClientDeviceName()
        }
        .onChange(of: isClientNameFocused) { focused in
            if !focused {
                commitClientDeviceName()
            }
        }
        .onChange(of: session.preferences.clientDeviceName) { updatedName in
            if !isClientNameFocused && clientNameDraft != updatedName {
                clientNameDraft = updatedName
            }
        }
    }

    private func preferenceBinding<T>(_ keyPath: WritableKeyPath<RemotePreferences, T>) -> Binding<T> {
        Binding(
            get: { session.preferences[keyPath: keyPath] },
            set: { newValue in
                var updated = session.preferences
                updated[keyPath: keyPath] = newValue
                session.updatePreferences(updated)
            }
        )
    }

    private func commitClientDeviceName() {
        let trimmed = clientNameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolved = trimmed.isEmpty ? "iPhone TV Remote" : String(trimmed.prefix(40))
        clientNameDraft = resolved
        if session.preferences.clientDeviceName != resolved {
            var updated = session.preferences
            updated.clientDeviceName = resolved
            session.updatePreferences(updated)
        }
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title.uppercased())
            .font(.caption.weight(.bold))
            .foregroundColor(RemoteTheme.textSecondary)
    }

    private func iconBadge(_ systemName: String, color: Color) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(color.opacity(0.18))
            Image(systemName: systemName)
                .font(.subheadline.weight(.semibold))
                .foregroundColor(color)
        }
        .frame(width: 30, height: 30)
    }

    private func settingsRowLabel(icon: String, color: Color, title: String, subtitle: String) -> some View {
        HStack(spacing: 12) {
            iconBadge(icon, color: color)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.body)
                    .foregroundColor(RemoteTheme.textPrimary)
                Text(subtitle)
                    .font(.caption)
                    .foregroundColor(RemoteTheme.textSecondary)
            }
        }
        .padding(.vertical, 2)
    }

    private func infoCardRow(icon: String, color: Color, title: String, body: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                iconBadge(icon, color: color)
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(RemoteTheme.textPrimary)
            }
            Text(body)
                .font(.caption)
                .foregroundColor(RemoteTheme.textSecondary)
                .lineSpacing(2)
        }
        .padding(.vertical, 4)
    }
}
