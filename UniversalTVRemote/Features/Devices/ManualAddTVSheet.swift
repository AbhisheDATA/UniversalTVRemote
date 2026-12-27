import SwiftUI

/// Sheet form for manually probing and adding a Samsung Tizen or Android TV by IP address or hostname.
public struct ManualAddTVSheet: View {
    public enum PlatformOption: String, CaseIterable, Identifiable {
        case autoDetect
        case samsungTizen
        case androidTV

        public var id: String { rawValue }

        public var label: String {
            switch self {
            case .autoDetect: return "Auto-Detect"
            case .samsungTizen: return "Samsung"
            case .androidTV: return "Android TV"
            }
        }

        public var platform: TVPlatform? {
            switch self {
            case .autoDetect: return nil
            case .samsungTizen: return .samsungTizen
            case .androidTV: return .androidTV
            }
        }
    }

    @ObservedObject private var viewModel: DeviceListViewModel
    private let onDeviceAdded: (TVDevice) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var host: String = ""
    @State private var customName: String = ""
    @State private var macAddress: String = ""
    @State private var selectedPlatform: PlatformOption = .autoDetect
    @State private var probeAttemptFailed: Bool = false

    public init(
        viewModel: DeviceListViewModel,
        onDeviceAdded: @escaping (TVDevice) -> Void
    ) {
        self.viewModel = viewModel
        self.onDeviceAdded = onDeviceAdded
    }

    private var trimmedHost: String {
        host.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var trimmedMac: String {
        macAddress.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var isHostValid: Bool {
        TVInputValidator.isValidHost(trimmedHost)
    }

    private var normalizedMac: String? {
        TVInputValidator.normalizeMacAddress(trimmedMac)
    }

    private var isMacValidOrEmpty: Bool {
        trimmedMac.isEmpty || normalizedMac != nil
    }

    private var canProbe: Bool {
        isHostValid && isMacValidOrEmpty && !viewModel.isProbing
    }

    public var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 10) {
                        Image(systemName: "network")
                            .foregroundColor(RemoteTheme.miOrange)
                        TextField("192.168.1.50 or livingroom.local", text: $host)
                            .keyboardType(.numbersAndPunctuation)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .foregroundColor(RemoteTheme.textPrimary)

                        if !trimmedHost.isEmpty {
                            Image(systemName: isHostValid ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                                .foregroundColor(isHostValid ? RemoteTheme.connectedGreen : RemoteTheme.powerRed)
                        }
                    }

                    if !trimmedHost.isEmpty && !isHostValid {
                        Text("Enter a valid IPv4/IPv6 address or LAN hostname without spaces or slashes.")
                            .font(.caption)
                            .foregroundColor(RemoteTheme.powerRed)
                    }
                } header: {
                    Text("TV IP Address or Hostname")
                        .foregroundColor(RemoteTheme.textSecondary)
                } footer: {
                    Text("Find your TV's IP address under its Network / Wi-Fi settings menu.")
                        .foregroundColor(RemoteTheme.textTertiary)
                }
                .listRowBackground(RemoteTheme.surfacePrimary)

                Section {
                    Picker("TV Platform", selection: $selectedPlatform) {
                        ForEach(PlatformOption.allCases) { option in
                            Text(option.label).tag(option)
                        }
                    }
                    .pickerStyle(.segmented)
                } header: {
                    Text("Platform")
                        .foregroundColor(RemoteTheme.textSecondary)
                } footer: {
                    Text("Auto-Detect probes Samsung Tizen (ports 8001/8002) and Android/Google TV (port 6467) to read the TV's model and MAC address.")
                        .foregroundColor(RemoteTheme.textTertiary)
                }
                .listRowBackground(RemoteTheme.surfacePrimary)

                Section {
                    HStack(spacing: 10) {
                        Image(systemName: "tv")
                            .foregroundColor(RemoteTheme.textSecondary)
                        TextField("Custom name (optional)", text: $customName)
                            .foregroundColor(RemoteTheme.textPrimary)
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 10) {
                            Image(systemName: "bolt.fill")
                                .foregroundColor(RemoteTheme.warningAmber)
                            TextField("MAC address e.g. AA:BB:CC:DD:EE:FF", text: $macAddress)
                                .keyboardType(.asciiCapable)
                                .textInputAutocapitalization(.characters)
                                .autocorrectionDisabled()
                                .foregroundColor(RemoteTheme.textPrimary)

                            if !trimmedMac.isEmpty {
                                Image(systemName: normalizedMac != nil ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                                    .foregroundColor(normalizedMac != nil ? RemoteTheme.connectedGreen : RemoteTheme.powerRed)
                            }
                        }

                        if let validMac = normalizedMac {
                            Text("Formatted for Wake-on-LAN: \(validMac)")
                                .font(.caption)
                                .foregroundColor(RemoteTheme.connectedGreen)
                        } else if !trimmedMac.isEmpty {
                            Text("Enter 12 hex characters (0–9, A–F), with or without colons.")
                                .font(.caption)
                                .foregroundColor(RemoteTheme.powerRed)
                        }
                    }
                } header: {
                    Text("Optional Details")
                        .foregroundColor(RemoteTheme.textSecondary)
                } footer: {
                    Text("Adding a MAC address lets you wake the TV from standby over Wi-Fi or Ethernet.")
                        .foregroundColor(RemoteTheme.textTertiary)
                }
                .listRowBackground(RemoteTheme.surfacePrimary)

                if let error = viewModel.manualAddError {
                    Section {
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundColor(RemoteTheme.powerRed)
                                .padding(.top, 2)
                            Text(error)
                                .font(.subheadline)
                                .foregroundColor(RemoteTheme.textPrimary)
                        }
                        .padding(.vertical, 4)
                    }
                    .listRowBackground(RemoteTheme.powerRed.opacity(0.14))
                }

                Section {
                    Button {
                        runProbeAndAdd()
                    } label: {
                        HStack(spacing: 10) {
                            Spacer()
                            if viewModel.isProbing {
                                ProgressView()
                                    .tint(.white)
                                Text("Probing TV...")
                                    .font(.headline)
                                    .foregroundColor(.white)
                            } else {
                                Image(systemName: "magnifyingglass")
                                    .font(.headline)
                                    .foregroundColor(.white)
                                Text("Detect & Add TV")
                                    .font(.headline)
                                    .foregroundColor(.white)
                            }
                            Spacer()
                        }
                        .padding(.vertical, 6)
                    }
                    .disabled(!canProbe)
                    .listRowBackground(
                        canProbe ? RemoteTheme.miOrange : RemoteTheme.surfaceSecondary
                    )

                    if probeAttemptFailed, let explicitPlatform = selectedPlatform.platform {
                        Button {
                            saveOfflineFallback(platform: explicitPlatform)
                        } label: {
                            HStack {
                                Spacer()
                                Label("Save Anyway (TV Off / Standby)", systemImage: "square.and.arrow.down")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundColor(RemoteTheme.textPrimary)
                                Spacer()
                            }
                            .padding(.vertical, 4)
                        }
                        .disabled(!isHostValid || !isMacValidOrEmpty || viewModel.isProbing)
                        .listRowBackground(RemoteTheme.surfacePrimary)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(RemoteTheme.backgroundGradient.ignoresSafeArea())
            .navigationTitle("Add TV by IP")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbarBackground(RemoteTheme.elevatedBackground, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Cancel") {
                        dismiss()
                    }
                    .foregroundColor(RemoteTheme.textSecondary)
                }
            }
            .onAppear {
                viewModel.manualAddError = nil
            }
            .onChange(of: host) { _ in
                if viewModel.manualAddError != nil {
                    viewModel.manualAddError = nil
                }
                probeAttemptFailed = false
            }
            .onChange(of: macAddress) { _ in
                if viewModel.manualAddError != nil {
                    viewModel.manualAddError = nil
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func runProbeAndAdd() {
        guard canProbe else { return }
        probeAttemptFailed = false
        Task {
            let added = await viewModel.probeAndAdd(
                host: trimmedHost,
                name: customName.isEmpty ? nil : customName,
                platform: selectedPlatform.platform,
                mac: trimmedMac.isEmpty ? nil : trimmedMac
            )
            if let added {
                onDeviceAdded(added)
                dismiss()
            } else {
                probeAttemptFailed = true
            }
        }
    }

    private func saveOfflineFallback(platform: TVPlatform) {
        if let saved = viewModel.addManuallyWithoutProbe(
            host: trimmedHost,
            name: customName.isEmpty ? nil : customName,
            platform: platform,
            mac: trimmedMac.isEmpty ? nil : trimmedMac
        ) {
            onDeviceAdded(saved)
            dismiss()
        }
    }
}
