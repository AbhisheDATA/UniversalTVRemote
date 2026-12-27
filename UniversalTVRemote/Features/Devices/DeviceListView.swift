import SwiftUI

/// Dark device hub for live SSDP/mDNS discovery, Saved TVs management, Wake-on-LAN, and Manual IP entry.
public struct DeviceListView: View {
    @ObservedObject private var session: TVSessionManager
    @StateObject private var viewModel: DeviceListViewModel
    private let discovery: TVDiscoveryProviding
    private let onDeviceConnected: () -> Void

    @State private var isManualAddPresented: Bool = false
    @State private var pendingNavigationDeviceId: String?
    @State private var radarPulse: Bool = false

    public init(
        session: TVSessionManager,
        discovery: TVDiscoveryProviding,
        onDeviceConnected: @escaping () -> Void
    ) {
        self.session = session
        self.discovery = discovery
        self.onDeviceConnected = onDeviceConnected
        self._viewModel = StateObject(
            wrappedValue: DeviceListViewModel(session: session, discovery: discovery)
        )
    }

    private var accentColor: Color {
        RemoteTheme.accent(
            useOrange: session.preferences.useAccentOrange,
            platform: session.activeDevice?.platform
        )
    }

    private var savedDevices: [TVDevice] {
        viewModel.sortedSavedDevices(
            from: session.savedDevices,
            showDemo: session.preferences.showDemoDevice
        )
    }

    private var nearbyDevices: [TVDevice] {
        viewModel.nearbyUnsavedDevices(
            savedDevices: session.savedDevices,
            showDemo: session.preferences.showDemoDevice
        )
    }

    private var hasAnyRealTV: Bool {
        savedDevices.contains(where: { $0.platform != .demo }) ||
        nearbyDevices.contains(where: { $0.platform != .demo })
    }

    private var wakeErrorBinding: Binding<Bool> {
        Binding(
            get: { viewModel.wakeError != nil },
            set: { isPresented in
                if !isPresented {
                    viewModel.wakeError = nil
                }
            }
        )
    }

    public var body: some View {
        List {
            scanningHeaderSection

            if let status = viewModel.statusMessage {
                Section {
                    HStack(spacing: 10) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundColor(RemoteTheme.connectedGreen)
                        Text(status)
                            .font(.subheadline.weight(.medium))
                            .foregroundColor(RemoteTheme.textPrimary)
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 2)
                }
                .listRowBackground(RemoteTheme.surfaceSecondary)
            }

            if !savedDevices.isEmpty {
                Section {
                    ForEach(savedDevices) { device in
                        savedDeviceRow(device)
                            .listRowBackground(RemoteTheme.surfacePrimary)
                            .listRowSeparatorTint(RemoteTheme.surfaceStroke)
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                Button(role: .destructive) {
                                    session.removeDevice(id: device.id)
                                } label: {
                                    Label("Delete", systemImage: "trash")
                                }
                            }
                            .swipeActions(edge: .leading, allowsFullSwipe: false) {
                                Button {
                                    session.toggleFavorite(id: device.id)
                                } label: {
                                    Label(
                                        device.isFavorite ? "Unfavorite" : "Favorite",
                                        systemImage: device.isFavorite ? "star.slash" : "star.fill"
                                    )
                                }
                                .tint(RemoteTheme.warningAmber)
                            }
                            .contextMenu {
                                deviceContextMenu(for: device)
                            }
                    }
                } header: {
                    sectionHeader("Saved TVs", count: savedDevices.count)
                }
            }

            Section {
                if !nearbyDevices.isEmpty {
                    ForEach(nearbyDevices) { device in
                        nearbyDeviceRow(device)
                            .listRowBackground(RemoteTheme.surfacePrimary)
                            .listRowSeparatorTint(RemoteTheme.surfaceStroke)
                    }
                } else {
                    emptyDiscoveryCard
                        .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }
            } header: {
                sectionHeader("Nearby TVs", count: nearbyDevices.count)
            }

            if !nearbyDevices.isEmpty && !hasAnyRealTV {
                Section {
                    emptyDiscoveryCard
                        .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(RemoteTheme.backgroundGradient.ignoresSafeArea())
        .refreshable {
            await viewModel.restartScan()
        }
        .navigationTitle("Devices")
        .navigationBarTitleDisplayMode(.large)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .toolbarBackground(RemoteTheme.elevatedBackground, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .navigationBarLeading) {
                Button {
                    Task { await viewModel.restartScan() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.body.weight(.semibold))
                        .foregroundColor(RemoteTheme.textPrimary)
                }
                .accessibilityLabel("Rescan Wi-Fi")
            }

            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    isManualAddPresented = true
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "plus.circle.fill")
                        Text("Add TV by IP")
                            .font(.subheadline.weight(.semibold))
                    }
                    .foregroundColor(accentColor)
                }
            }
        }
        .sheet(isPresented: $isManualAddPresented) {
            ManualAddTVSheet(viewModel: viewModel) { addedDevice in
                connectAndMaybeNavigate(to: addedDevice)
            }
            .preferredColorScheme(.dark)
        }
        .alert("Wake-on-LAN", isPresented: wakeErrorBinding) {
            Button("OK", role: .cancel) {
                viewModel.wakeError = nil
            }
        } message: {
            Text(viewModel.wakeError ?? "Unable to send Wake-on-LAN packet.")
        }
        .onAppear {
            viewModel.startScan()
            updateRadarAnimation(scanning: true)
        }
        .onDisappear {
            viewModel.stopScan()
            radarPulse = false
        }
        .onChange(of: viewModel.isScanning) { scanning in
            updateRadarAnimation(scanning: scanning)
        }
        .onChange(of: session.connectionState) { newState in
            if newState.isConnected, let pendingId = pendingNavigationDeviceId, session.activeDevice?.id == pendingId {
                pendingNavigationDeviceId = nil
                onDeviceConnected()
            }
        }
    }

    // MARK: - Sections

    private var scanningHeaderSection: some View {
        Section {
            HStack(spacing: 16) {
                radarOrb

                VStack(alignment: .leading, spacing: 5) {
                    Text(viewModel.isScanning ? "Scanning your Wi-Fi..." : "Scan paused")
                        .font(.headline)
                        .foregroundColor(RemoteTheme.textPrimary)

                    Text(
                        viewModel.isScanning
                        ? "Listening for Samsung Tizen (SSDP) & Android TV (mDNS)"
                        : "\(nearbyDevices.count) nearby TV\(nearbyDevices.count == 1 ? "" : "s") discovered"
                    )
                    .font(.caption)
                    .foregroundColor(RemoteTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 8)

                Button {
                    if viewModel.isScanning {
                        viewModel.stopScan()
                    } else {
                        viewModel.startScan()
                    }
                } label: {
                    Text(viewModel.isScanning ? "Stop" : "Scan")
                        .font(.caption.weight(.bold))
                        .foregroundColor(viewModel.isScanning ? RemoteTheme.textPrimary : .white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(
                            Capsule(style: .continuous)
                                .fill(viewModel.isScanning ? RemoteTheme.surfaceSecondary : accentColor)
                        )
                }
                .buttonStyle(TactileButtonStyle(pressedScale: 0.94))
            }
            .padding(16)
            .remoteCard(cornerRadius: RemoteTheme.cornerRadiusMedium)
            .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 4, trailing: 0))
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
        }
    }

    private var radarOrb: some View {
        ZStack {
            Circle()
                .stroke(accentColor.opacity(viewModel.isScanning ? 0.38 : 0.14), lineWidth: 1.5)
                .frame(width: 52, height: 52)
                .scaleEffect(radarPulse && viewModel.isScanning ? 1.28 : 0.85)
                .opacity(radarPulse && viewModel.isScanning ? 0.0 : 0.85)

            Circle()
                .stroke(accentColor.opacity(viewModel.isScanning ? 0.55 : 0.2), lineWidth: 1.5)
                .frame(width: 44, height: 44)
                .scaleEffect(radarPulse && viewModel.isScanning ? 1.1 : 0.92)
                .opacity(radarPulse && viewModel.isScanning ? 0.15 : 0.9)

            Circle()
                .fill(accentColor.opacity(0.18))
                .frame(width: 44, height: 44)

            Image(systemName: viewModel.isScanning ? "dot.radiowaves.left.and.right" : "wifi")
                .font(.system(size: 19, weight: .semibold))
                .foregroundColor(viewModel.isScanning ? accentColor : RemoteTheme.textSecondary)
        }
        .frame(width: 56, height: 56)
    }

    private func savedDeviceRow(_ device: TVDevice) -> some View {
        let isActive = session.activeDevice?.id == device.id
        let isConnected = isActive && session.connectionState.isConnected
        let platformColor = RemoteTheme.platformColor(for: device.platform)

        return HStack(spacing: 12) {
            Button {
                connectAndMaybeNavigate(to: device)
            } label: {
                HStack(spacing: 12) {
                    platformIconBadge(platform: device.platform, isActive: isConnected)

                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 6) {
                            Text(device.name)
                                .font(.body.weight(.semibold))
                                .foregroundColor(RemoteTheme.textPrimary)
                                .lineLimit(1)

                            if isConnected {
                                statusBadge(label: "Active", color: RemoteTheme.connectedGreen)
                            } else if isActive && session.connectionState != .disconnected {
                                statusBadge(
                                    label: session.connectionState.statusLabel,
                                    color: activeStateColor(session.connectionState)
                                )
                            }
                        }

                        Text(device.subtitle)
                            .font(.caption)
                            .foregroundColor(RemoteTheme.textSecondary)
                            .lineLimit(1)

                        HStack(spacing: 6) {
                            platformPill(device.platform)

                            if device.macAddress != nil && device.platform != .demo {
                                Label("WOL", systemImage: "bolt.fill")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundColor(RemoteTheme.textTertiary)
                            }

                            if device.isPaired && device.platform != .demo {
                                Text("Paired")
                                    .font(.caption2.weight(.medium))
                                    .foregroundColor(platformColor.opacity(0.9))
                            }
                        }
                    }
                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            HStack(spacing: 4) {
                if device.platform != .demo && device.capabilities.supportsPowerOnViaWOL {
                    Button {
                        viewModel.wakeDevice(device)
                    } label: {
                        if viewModel.wakingDeviceId == device.id {
                            ProgressView()
                                .scaleEffect(0.8)
                                .tint(RemoteTheme.warningAmber)
                                .frame(width: 34, height: 34)
                        } else {
                            Image(systemName: "bolt.fill")
                                .font(.subheadline.weight(.semibold))
                                .foregroundColor(
                                    device.macAddress != nil ? RemoteTheme.warningAmber : RemoteTheme.textTertiary
                                )
                                .frame(width: 34, height: 34)
                                .background(
                                    Circle()
                                        .fill(RemoteTheme.surfaceSecondary)
                                )
                        }
                    }
                    .buttonStyle(TactileButtonStyle(pressedScale: 0.9))
                    .accessibilityLabel("Wake \(device.name)")
                }

                Button {
                    session.toggleFavorite(id: device.id)
                } label: {
                    Image(systemName: device.isFavorite ? "star.fill" : "star")
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(device.isFavorite ? RemoteTheme.warningAmber : RemoteTheme.textTertiary)
                        .frame(width: 34, height: 34)
                        .background(
                            Circle()
                                .fill(RemoteTheme.surfaceSecondary)
                        )
                }
                .buttonStyle(TactileButtonStyle(pressedScale: 0.9))
                .accessibilityLabel(device.isFavorite ? "Unfavorite \(device.name)" : "Favorite \(device.name)")
            }
        }
        .padding(.vertical, 6)
    }

    private func nearbyDeviceRow(_ device: TVDevice) -> some View {
        Button {
            connectAndMaybeNavigate(to: device)
        } label: {
            HStack(spacing: 12) {
                platformIconBadge(platform: device.platform, isActive: false)

                VStack(alignment: .leading, spacing: 5) {
                    Text(device.name)
                        .font(.body.weight(.semibold))
                        .foregroundColor(RemoteTheme.textPrimary)
                        .lineLimit(1)

                    Text(device.subtitle)
                        .font(.caption)
                        .foregroundColor(RemoteTheme.textSecondary)
                        .lineLimit(1)

                    platformPill(device.platform)
                }

                Spacer(minLength: 8)

                Text(device.platform == .demo ? "Try" : "Connect")
                    .font(.caption.weight(.bold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(
                        Capsule(style: .continuous)
                            .fill(RemoteTheme.platformColor(for: device.platform))
                    )
            }
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var emptyDiscoveryCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(RemoteTheme.surfaceSecondary)
                    Image(systemName: viewModel.isScanning ? "antenna.radiowaves.left.and.right" : "tv")
                        .font(.title3.weight(.semibold))
                        .foregroundColor(accentColor)
                }
                .frame(width: 44, height: 44)

                VStack(alignment: .leading, spacing: 3) {
                    Text(viewModel.isScanning ? "Looking for Smart TVs..." : "No nearby TVs found yet")
                        .font(.headline)
                        .foregroundColor(RemoteTheme.textPrimary)
                    Text("Check these quick tips to find your TV")
                        .font(.caption)
                        .foregroundColor(RemoteTheme.textSecondary)
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                tipRow(
                    icon: "wifi",
                    color: RemoteTheme.samsungBlue,
                    title: "Same Wi-Fi network",
                    detail: "Make sure your iPhone and TV share the same LAN (disable VPN or guest Wi-Fi)."
                )
                tipRow(
                    icon: "tv.and.mediabox",
                    color: RemoteTheme.androidGreen,
                    title: "Samsung & Android TV",
                    detail: "Supports Samsung Tizen (2016+) and Android/Google TV (Mi TV, Sony, TCL, Hisense, Chromecast)."
                )
                tipRow(
                    icon: "network",
                    color: RemoteTheme.miOrange,
                    title: "Add manually by IP",
                    detail: "If multicast discovery is blocked by your router, add the TV's IP address directly."
                )
            }

            HStack(spacing: 10) {
                Button {
                    isManualAddPresented = true
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "plus.circle.fill")
                        Text("Add TV by IP")
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 44)
                    .background(
                        RoundedRectangle(cornerRadius: RemoteTheme.cornerRadiusSmall, style: .continuous)
                            .fill(accentColor)
                    )
                }
                .buttonStyle(TactileButtonStyle(pressedScale: 0.96, glowColor: accentColor))

                if session.preferences.showDemoDevice && !savedDevices.contains(where: { $0.platform == .demo }) {
                    Button {
                        connectAndMaybeNavigate(to: TVDevice.demoDevice)
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "sparkles.tv")
                            Text("Try Demo")
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(RemoteTheme.textPrimary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .background(
                            RoundedRectangle(cornerRadius: RemoteTheme.cornerRadiusSmall, style: .continuous)
                                .fill(RemoteTheme.surfaceSecondary)
                                .overlay(
                                    RoundedRectangle(cornerRadius: RemoteTheme.cornerRadiusSmall, style: .continuous)
                                        .stroke(RemoteTheme.surfaceHighlight, lineWidth: 1)
                                )
                        )
                    }
                    .buttonStyle(TactileButtonStyle(pressedScale: 0.96))
                }
            }
        }
        .padding(18)
        .remoteCard(cornerRadius: RemoteTheme.cornerRadiusMedium)
    }

    @ViewBuilder
    private func deviceContextMenu(for device: TVDevice) -> some View {
        let isActiveConnected = session.activeDevice?.id == device.id && session.connectionState.isConnected

        if isActiveConnected {
            Button {
                onDeviceConnected()
            } label: {
                Label("Open Remote", systemImage: "av.remote.fill")
            }

            Button {
                session.disconnect()
            } label: {
                Label("Disconnect", systemImage: "xmark.circle")
            }
        } else {
            Button {
                connectAndMaybeNavigate(to: device)
            } label: {
                Label("Connect", systemImage: "play.circle.fill")
            }
        }

        if device.platform != .demo && device.capabilities.supportsPowerOnViaWOL {
            Button {
                viewModel.wakeDevice(device)
            } label: {
                Label("Wake TV (WOL)", systemImage: "bolt.fill")
            }
        }

        Button {
            session.toggleFavorite(id: device.id)
        } label: {
            Label(
                device.isFavorite ? "Remove Favorite" : "Add to Favorites",
                systemImage: device.isFavorite ? "star.slash" : "star.fill"
            )
        }

        if device.platform != .demo {
            Button {
                viewModel.resetPairing(for: device)
            } label: {
                Label("Reset Pairing", systemImage: "arrow.triangle.2.circlepath")
            }
        }

        Divider()

        Button(role: .destructive) {
            session.removeDevice(id: device.id)
        } label: {
            Label("Delete TV", systemImage: "trash")
        }
    }

    // MARK: - Helpers

    private func connectAndMaybeNavigate(to device: TVDevice) {
        if session.activeDevice?.id == device.id && session.connectionState.isConnected {
            onDeviceConnected()
            return
        }
        pendingNavigationDeviceId = device.id
        viewModel.connect(to: device)
    }

    private func updateRadarAnimation(scanning: Bool) {
        if scanning {
            radarPulse = false
            withAnimation(.easeOut(duration: 1.8).repeatForever(autoreverses: false)) {
                radarPulse = true
            }
        } else {
            withAnimation(.easeOut(duration: 0.25)) {
                radarPulse = false
            }
        }
    }

    private func sectionHeader(_ title: String, count: Int) -> some View {
        HStack {
            Text(title.uppercased())
                .font(.caption.weight(.bold))
                .foregroundColor(RemoteTheme.textSecondary)
            Spacer()
            if count > 0 {
                Text("\(count)")
                    .font(.caption2.weight(.bold))
                    .foregroundColor(RemoteTheme.textTertiary)
            }
        }
    }

    private func platformIconBadge(platform: TVPlatform, isActive: Bool) -> some View {
        let color = RemoteTheme.platformColor(for: platform)
        return ZStack {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(color.opacity(isActive ? 0.24 : 0.14))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(isActive ? RemoteTheme.connectedGreen.opacity(0.65) : color.opacity(0.28), lineWidth: 1)
                )
            Image(systemName: platform.systemImage)
                .font(.title3.weight(.semibold))
                .foregroundColor(isActive ? RemoteTheme.connectedGreen : color)
        }
        .frame(width: 44, height: 44)
    }

    private func platformPill(_ platform: TVPlatform) -> some View {
        let color = RemoteTheme.platformColor(for: platform)
        return Text(platform.shortBadge)
            .font(.caption2.weight(.bold))
            .foregroundColor(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(
                Capsule(style: .continuous)
                    .fill(color.opacity(0.16))
            )
    }

    private func statusBadge(label: String, color: Color) -> some View {
        HStack(spacing: 4) {
            Circle()
                .fill(color)
                .frame(width: 6, height: 6)
            Text(label)
                .font(.caption2.weight(.bold))
                .foregroundColor(color)
                .lineLimit(1)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 2)
        .background(
            Capsule(style: .continuous)
                .fill(color.opacity(0.15))
        )
    }

    private func activeStateColor(_ state: TVConnectionState) -> Color {
        switch state {
        case .connected: return RemoteTheme.connectedGreen
        case .awaitingPinCode, .awaitingTVApproval: return RemoteTheme.warningAmber
        case .failed: return RemoteTheme.powerRed
        default: return accentColor
        }
    }

    private func tipRow(icon: String, color: Color, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .font(.subheadline.weight(.semibold))
                .foregroundColor(color)
                .frame(width: 22)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(RemoteTheme.textPrimary)
                Text(detail)
                    .font(.caption)
                    .foregroundColor(RemoteTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
