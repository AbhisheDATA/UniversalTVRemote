#if canImport(SwiftUI)
import SwiftUI

/// Primary Mi-Remote-inspired universal TV remote screen.
public struct RemoteMainView: View {
    @ObservedObject private var session: TVSessionManager
    @StateObject private var viewModel: RemoteViewModel
    private let onOpenDevices: () -> Void

    @Namespace private var modeSwitcherNamespace
    @State private var volumeToastState: TVVolumeState?
    @State private var isVolumeToastVisible: Bool = false
    @State private var volumeToastTask: Task<Void, Never>?

    @MainActor
    public init(
        session: TVSessionManager,
        onOpenDevices: @escaping () -> Void
    ) {
        self._session = ObservedObject(wrappedValue: session)
        self._viewModel = StateObject(wrappedValue: RemoteViewModel(session: session))
        self.onOpenDevices = onOpenDevices
    }

    public var body: some View {
        GeometryReader { geometry in
            let isCompactHeight = geometry.size.height < 670
            let dpadDiameter = clampedDPadDiameter(for: geometry.size)
            let rockerHeight: CGFloat = isCompactHeight ? 164 : min(192, max(172, geometry.size.height * 0.24))
            let spacing: CGFloat = isCompactHeight ? 12 : 15

            ZStack(alignment: .top) {
                RemoteTheme.backgroundGradient
                    .ignoresSafeArea()

                // Subtle atmospheric glow beneath the D-pad surface
                Circle()
                    .fill(viewModel.accentColor.opacity(viewModel.isConnected ? 0.08 : 0.03))
                    .frame(width: 300, height: 300)
                    .blur(radius: 68)
                    .offset(y: isCompactHeight ? 110 : 140)
                    .allowsHitTesting(false)

                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: spacing) {
                        TopControlBarView(
                            activeDevice: session.activeDevice,
                            connectionState: session.connectionState,
                            isPowerOn: viewModel.isTVOn,
                            canWake: viewModel.canWakeActiveDevice,
                            supportsInputSelection: viewModel.supportsInputSelection,
                            accentColor: viewModel.accentColor,
                            onPowerTap: { viewModel.tap(.power) },
                            onSelectDevice: onOpenDevices,
                            onSourceTap: { viewModel.tap(.source) },
                            onSettingsTap: { viewModel.tap(.settings) }
                        )

                        if let errorMessage = session.lastError, !errorMessage.isEmpty {
                            errorBanner(message: errorMessage)
                                .transition(.move(edge: .top).combined(with: .opacity))
                        }

                        if session.activeDevice == nil {
                            emptyDeviceCard
                                .transition(.opacity.combined(with: .scale(scale: 0.97)))
                        }

                        modeSwitcher

                        padSurface(diameter: dpadDiameter)
                            .frame(minHeight: dpadDiameter)

                        QuickActionGridView(
                            accentColor: viewModel.accentColor,
                            showColorKeys: viewModel.showColorKeys,
                            supportsColorKeys: viewModel.supportsColorKeys,
                            supportsTextInput: viewModel.supportsTextInput,
                            supportsVoiceSearch: viewModel.supportsVoiceSearch,
                            activeCommand: viewModel.lastPressedCommand,
                            onCommand: { command in viewModel.tap(command) },
                            onOpenKeyboard: { viewModel.openKeyboard() },
                            onToggleColorKeys: { viewModel.toggleColorKeys() }
                        )

                        if viewModel.showColorKeys && viewModel.supportsColorKeys {
                            ColorKeysBar { command in
                                viewModel.tap(command)
                            }
                            .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .top)))
                        }

                        VolumeChannelRockersView(
                            volumeState: session.volumeState,
                            supportsChannelKeys: viewModel.supportsChannelKeys,
                            supportsTextInput: viewModel.supportsTextInput,
                            accentColor: viewModel.accentColor,
                            activeCommand: viewModel.lastPressedCommand,
                            rockerHeight: rockerHeight,
                            onBeginHold: { command in viewModel.beginHold(command: command) },
                            onEndHold: { viewModel.endHold() },
                            onTap: { command in viewModel.tap(command) },
                            onOpenKeyboard: { viewModel.openKeyboard() }
                        )

                        PlaybackStripView(
                            accentColor: viewModel.accentColor,
                            activeCommand: viewModel.lastPressedCommand,
                            onBeginHold: { command in viewModel.beginHold(command: command) },
                            onEndHold: { viewModel.endHold() },
                            onTap: { command in viewModel.tap(command) }
                        )
                    }
                    .padding(.horizontal, RemoteTheme.screenPadding)
                    .padding(.top, 8)
                    .padding(.bottom, 16)
                    .frame(minHeight: geometry.size.height, alignment: .top)
                }

                // Floating live volume HUD toast (zero layout shift)
                if isVolumeToastVisible, let volume = volumeToastState {
                    volumeHUDToast(volume)
                        .padding(.top, 64)
                        .padding(.horizontal, 28)
                        .transition(.move(edge: .top).combined(with: .opacity))
                        .zIndex(10)
                        .allowsHitTesting(false)
                }
            }
        }
        .animation(.spring(response: 0.28, dampingFraction: 0.84), value: viewModel.padMode)
        .animation(.easeOut(duration: 0.22), value: session.lastError)
        .animation(.spring(response: 0.28, dampingFraction: 0.84), value: session.activeDevice == nil)
        .onChange(of: session.volumeState) { newVolume in
            guard let newVolume else { return }
            showVolumeToast(newVolume)
        }
        .onChange(of: session.textFieldState.isFocused) { isFocused in
            if isFocused && viewModel.isConnected {
                viewModel.isKeyboardPresented = true
            }
        }
        .onDisappear {
            volumeToastTask?.cancel()
            volumeToastTask = nil
            viewModel.cleanup()
        }
        .sheet(isPresented: $viewModel.isKeyboardPresented) {
            TVKeyboardSheet(
                textFieldState: session.textFieldState,
                accentColor: viewModel.accentColor,
                onSendText: { text in session.sendText(text) },
                onBackspace: { session.deleteBackward() },
                onConfirm: { viewModel.tap(.enterTextConfirm) },
                onDismiss: { viewModel.isKeyboardPresented = false }
            )
        }
        .alert("Turn Off TV?", isPresented: $viewModel.isPowerConfirmPresented) {
            Button("Turn Off", role: .destructive) {
                viewModel.confirmPowerOff()
            }
            Button("Cancel", role: .cancel) {
                viewModel.cancelPowerOff()
            }
        } message: {
            Text("Send power off command to \(session.activeDevice?.name ?? "your TV")?")
        }
    }

    // MARK: - Segmented Mode Switcher

    private var modeSwitcher: some View {
        HStack(spacing: 4) {
            ForEach(RemotePadMode.allCases) { mode in
                let isSelected = viewModel.padMode == mode

                Button {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.78)) {
                        viewModel.padMode = mode
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: mode.systemImage)
                            .font(.system(size: 12, weight: .semibold))
                        Text(mode.title)
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                    }
                    .foregroundColor(isSelected ? RemoteTheme.textPrimary : RemoteTheme.textSecondary)
                    .frame(maxWidth: .infinity, minHeight: 32)
                    .background {
                        if isSelected {
                            Capsule(style: .continuous)
                                .fill(RemoteTheme.surfaceSecondary)
                                .overlay(
                                    Capsule(style: .continuous)
                                        .strokeBorder(viewModel.accentColor.opacity(0.45), lineWidth: 1)
                                )
                                .matchedGeometryEffect(id: "ActivePadModePill", in: modeSwitcherNamespace)
                        }
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(mode.title) mode")
                .accessibilityAddTraits(isSelected ? [.isSelected] : [])
            }
        }
        .padding(3)
        .background(
            Capsule(style: .continuous)
                .fill(RemoteTheme.elevatedBackground)
        )
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(RemoteTheme.surfaceStroke, lineWidth: 1)
        )
        .frame(maxWidth: 276)
    }

    // MARK: - Center Pad Surface (D-Pad / Trackpad / Numpad)

    @ViewBuilder
    private func padSurface(diameter: CGFloat) -> some View {
        switch viewModel.padMode {
        case .dpad:
            DPadView(
                diameter: diameter,
                accentColor: viewModel.accentColor,
                activeCommand: viewModel.lastPressedCommand,
                onBeginHold: { command in viewModel.beginHold(command: command) },
                onEndHold: { viewModel.endHold() },
                onTap: { command in viewModel.tap(command) }
            )
            .transition(.opacity.combined(with: .scale(scale: 0.94)))

        case .trackpad:
            TrackpadView(
                onMove: { dx, dy in session.movePointer(dx: dx, dy: dy) },
                onTap: { session.clickPointer() },
                onSwipeDirection: { command in viewModel.tap(command) },
                onBack: { viewModel.tap(.back) },
                onHome: { viewModel.tap(.home) }
            )
            .padding(.horizontal, -RemoteTheme.screenPadding)
            .frame(maxWidth: .infinity)
            .transition(.opacity.combined(with: .scale(scale: 0.96)))

        case .numpad:
            NumpadView(
                onCommand: { command in viewModel.tap(command) },
                accentColor: viewModel.accentColor
            )
            .padding(.horizontal, -RemoteTheme.screenPadding)
            .frame(maxWidth: .infinity)
            .transition(.opacity.combined(with: .scale(scale: 0.96)))
        }
    }

    // MARK: - Banners, Empty State & Live Volume HUD

    private var emptyDeviceCard: some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(viewModel.accentColor.opacity(0.16))
                        .frame(width: 44, height: 44)
                    Image(systemName: "sparkles.tv")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundColor(viewModel.accentColor)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text("No TV Selected")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(RemoteTheme.textPrimary)
                    Text("Pair a Samsung or Android TV on Wi-Fi, or explore with Demo TV.")
                        .font(.system(size: 12))
                        .foregroundColor(RemoteTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 0)
            }

            HStack(spacing: 10) {
                Button(action: onOpenDevices) {
                    Label("Select TV", systemImage: "tv")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity, minHeight: 38)
                        .background(
                            Capsule(style: .continuous)
                                .fill(viewModel.accentColor)
                        )
                }
                .buttonStyle(TactileButtonStyle(pressedScale: 0.95, glowColor: viewModel.accentColor))

                if session.preferences.showDemoDevice {
                    Button {
                        viewModel.activateDemoTV()
                    } label: {
                        Label("Try Demo", systemImage: "play.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(RemoteTheme.textPrimary)
                            .frame(maxWidth: .infinity, minHeight: 38)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(RemoteTheme.surfaceSecondary)
                            )
                            .overlay(
                                Capsule(style: .continuous)
                                    .strokeBorder(RemoteTheme.surfaceHighlight, lineWidth: 1)
                            )
                    }
                    .buttonStyle(TactileButtonStyle(pressedScale: 0.95))
                }
            }
        }
        .padding(14)
        .remoteCard(cornerRadius: RemoteTheme.cornerRadiusMedium)
    }

    private func errorBanner(message: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(RemoteTheme.powerRed)

            Text(message)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(RemoteTheme.textPrimary)
                .lineLimit(2)
                .multilineTextAlignment(.leading)

            Spacer(minLength: 4)

            Button {
                session.clearError()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(RemoteTheme.textSecondary)
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(Color.white.opacity(0.08)))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss error")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: RemoteTheme.cornerRadiusSmall, style: .continuous)
                .fill(RemoteTheme.powerRed.opacity(0.14))
        )
        .overlay(
            RoundedRectangle(cornerRadius: RemoteTheme.cornerRadiusSmall, style: .continuous)
                .strokeBorder(RemoteTheme.powerRed.opacity(0.4), lineWidth: 1)
        )
    }

    private func volumeHUDToast(_ volume: TVVolumeState) -> some View {
        HStack(spacing: 10) {
            Image(systemName: volumeSymbolName(for: volume))
                .font(.system(size: 14, weight: .bold))
                .foregroundColor(volume.isMuted ? RemoteTheme.powerRed : viewModel.accentColor)
                .frame(width: 20)

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.white.opacity(0.12))
                    Capsule()
                        .fill(volume.isMuted ? RemoteTheme.powerRed : viewModel.accentColor)
                        .frame(width: geo.size.width * CGFloat(volume.isMuted ? 0 : volume.fraction))
                }
            }
            .frame(height: 6)

            Text(volume.isMuted ? "Muted" : "\(volume.level)")
                .font(.system(size: 12, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundColor(volume.isMuted ? RemoteTheme.powerRed : RemoteTheme.textPrimary)
                .frame(minWidth: volume.isMuted ? 38 : 26, alignment: .trailing)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            Capsule(style: .continuous)
                .fill(RemoteTheme.elevatedBackground.opacity(0.95))
        )
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(RemoteTheme.surfaceHighlight, lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.5), radius: 14, x: 0, y: 6)
    }

    // MARK: - Helpers

    private func clampedDPadDiameter(for size: CGSize) -> CGFloat {
        let widthBound = size.width - 96
        let heightBound = size.height < 670 ? 214.0 : 250.0
        return max(204, min(250, min(widthBound, heightBound)))
    }

    private func volumeSymbolName(for volume: TVVolumeState) -> String {
        if volume.isMuted || volume.level == 0 {
            return "speaker.slash.fill"
        }
        switch volume.fraction {
        case ..<0.34: return "speaker.wave.1.fill"
        case ..<0.67: return "speaker.wave.2.fill"
        default: return "speaker.wave.3.fill"
        }
    }

    private func showVolumeToast(_ volume: TVVolumeState) {
        volumeToastState = volume
        withAnimation(.spring(response: 0.24, dampingFraction: 0.82)) {
            isVolumeToastVisible = true
        }

        volumeToastTask?.cancel()
        volumeToastTask = Task { @MainActor in
            do {
                try await Task.sleep(nanoseconds: 1_800_000_000)
                withAnimation(.easeOut(duration: 0.22)) {
                    isVolumeToastVisible = false
                }
            } catch {
                // Reset by a subsequent volume update or view disappearance.
            }
        }
    }
}
#endif
