import SwiftUI

/// Primary 4-tab dark shell hosting Remote, Apps, Devices, and Settings plus global pairing and onboarding sheets.
public struct RootTabView: View {
    public enum Tab: Hashable {
        case remote
        case apps
        case devices
        case settings
    }

    @ObservedObject private var session: TVSessionManager
    private let discovery: TVDiscoveryProviding
    private let haptics: HapticProviding
    private let wakeOnLAN: WakeOnLANProviding

    @Environment(\.scenePhase) private var scenePhase
    @State private var selectedTab: Tab = .remote
    @State private var isGuidePresented: Bool = false
    @State private var hasCheckedOnboarding: Bool = false
    @State private var appLaunchBanner: String?
    @State private var bannerDismissTask: Task<Void, Never>?

    @MainActor
    public init(container: AppContainer) {
        self.init(
            session: container.sessionManager,
            discovery: container.discovery,
            haptics: container.haptics,
            wakeOnLAN: container.wakeOnLAN
        )
    }

    public init(
        session: TVSessionManager,
        discovery: TVDiscoveryProviding,
        haptics: HapticProviding,
        wakeOnLAN: WakeOnLANProviding
    ) {
        self.session = session
        self.discovery = discovery
        self.haptics = haptics
        self.wakeOnLAN = wakeOnLAN
    }

    private var accentColor: Color {
        RemoteTheme.accent(
            useOrange: session.preferences.useAccentOrange,
            platform: session.activeDevice?.platform
        )
    }

    private var pairingSheetBinding: Binding<Bool> {
        Binding(
            get: {
                session.isPairingSheetPresented && session.pairingDevice != nil
            },
            set: { isPresented in
                if !isPresented && session.isPairingSheetPresented {
                    session.cancelPairing()
                }
            }
        )
    }

    public var body: some View {
        ZStack {
            TabView(selection: $selectedTab) {
                remoteTab
                    .tabItem {
                        Label("Remote", systemImage: "av.remote.fill")
                    }
                    .tag(Tab.remote)
                    .modifier(DarkTabBarModifier())

                appsTab
                    .tabItem {
                        Label("Apps", systemImage: "square.grid.2x2.fill")
                    }
                    .tag(Tab.apps)
                    .modifier(DarkTabBarModifier())

                devicesTab
                    .tabItem {
                        Label("Devices", systemImage: "tv.fill")
                    }
                    .tag(Tab.devices)
                    .modifier(DarkTabBarModifier())

                settingsTab
                    .tabItem {
                        Label("Settings", systemImage: "gearshape.fill")
                    }
                    .tag(Tab.settings)
                    .modifier(DarkTabBarModifier())
            }
            .tint(accentColor)
            .sheet(isPresented: pairingSheetBinding) {
                if let pairingDevice = session.pairingDevice {
                    PairingSheetView(
                        device: pairingDevice,
                        errorMessage: session.pairingError,
                        isSubmitting: session.isSubmittingPairingCode,
                        onSubmit: { code in
                            session.submitPairingCode(code)
                        },
                        onCancel: {
                            session.cancelPairing()
                        }
                    )
                    .interactiveDismissDisabled(session.isSubmittingPairingCode)
                    .preferredColorScheme(.dark)
                }
            }
        }
        .background(RemoteTheme.canvasBackground.ignoresSafeArea())
        .sheet(isPresented: $isGuidePresented, onDismiss: {
            if !session.preferences.hasCompletedOnboarding {
                session.completeOnboarding()
            }
        }) {
            LocalNetworkGuideView {
                session.completeOnboarding()
                isGuidePresented = false
            }
            .preferredColorScheme(.dark)
        }
        .onAppear {
            guard !hasCheckedOnboarding else { return }
            hasCheckedOnboarding = true
            if !session.preferences.hasCompletedOnboarding && !session.isPairingSheetPresented {
                isGuidePresented = true
            }
        }
        .onDisappear {
            bannerDismissTask?.cancel()
            bannerDismissTask = nil
        }
        .onChange(of: session.isPairingSheetPresented) { isPresented in
            if isPresented && isGuidePresented {
                isGuidePresented = false
            }
        }
        .task {
            session.reconnectIfNeeded()
        }
        .onChange(of: scenePhase) { newPhase in
            if newPhase == .active {
                session.reconnectIfNeeded()
            }
        }
        .preferredColorScheme(.dark)
    }

    private var remoteTab: some View {
        RemoteMainView(
            session: session,
            onOpenDevices: {
                haptics.navigationTick()
                selectedTab = .devices
            }
        )
        .background(RemoteTheme.backgroundGradient.ignoresSafeArea())
    }

    private var appsTab: some View {
        NavigationStack {
            ZStack(alignment: .bottom) {
                RemoteTheme.backgroundGradient
                    .ignoresSafeArea()

                AppsLauncherView(
                    platform: session.activeDevice?.platform,
                    onLaunch: { app in
                        handleAppLaunch(app)
                    },
                    accentColor: accentColor
                )

                if let banner = appLaunchBanner {
                    HStack(spacing: 10) {
                        Image(systemName: session.connectionState.isConnected ? "paperplane.fill" : "exclamationmark.circle.fill")
                            .foregroundColor(session.connectionState.isConnected ? accentColor : RemoteTheme.warningAmber)
                        Text(banner)
                            .font(.subheadline.weight(.medium))
                            .foregroundColor(RemoteTheme.textPrimary)
                            .lineLimit(2)
                        Spacer(minLength: 0)
                        if !session.connectionState.isConnected {
                            Button("Devices") {
                                appLaunchBanner = nil
                                selectedTab = .devices
                            }
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(accentColor)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .background(
                        RoundedRectangle(cornerRadius: RemoteTheme.cornerRadiusMedium, style: .continuous)
                            .fill(RemoteTheme.elevatedBackground)
                            .overlay(
                                RoundedRectangle(cornerRadius: RemoteTheme.cornerRadiusMedium, style: .continuous)
                                    .stroke(RemoteTheme.surfaceHighlight, lineWidth: 1)
                            )
                    )
                    .shadow(color: Color.black.opacity(0.45), radius: 14, x: 0, y: 6)
                    .padding(.horizontal, RemoteTheme.screenPadding)
                    .padding(.bottom, 16)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.spring(response: 0.3, dampingFraction: 0.8), value: appLaunchBanner)
            .navigationTitle("Apps")
            .navigationBarTitleDisplayMode(.large)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbarBackground(RemoteTheme.elevatedBackground, for: .navigationBar)
        }
    }

    private var devicesTab: some View {
        NavigationStack {
            DeviceListView(
                session: session,
                discovery: discovery,
                onDeviceConnected: {
                    haptics.confirmTap()
                    selectedTab = .remote
                }
            )
        }
    }

    private var settingsTab: some View {
        NavigationStack {
            SettingsView(
                session: session,
                onShowGuide: {
                    isGuidePresented = true
                }
            )
        }
    }

    private func handleAppLaunch(_ app: TVAppShortcut) {
        guard session.activeDevice != nil, session.connectionState.isConnected else {
            haptics.warningNotification()
            showBanner("Connect a TV in Devices to launch \(app.name).")
            return
        }

        appLaunchBanner = nil
        session.launchApp(app)
    }

    private func showBanner(_ message: String) {
        bannerDismissTask?.cancel()
        appLaunchBanner = message
        bannerDismissTask = Task {
            try? await Task.sleep(nanoseconds: 2_600_000_000)
            guard !Task.isCancelled else { return }
            appLaunchBanner = nil
        }
    }
}

private struct DarkTabBarModifier: ViewModifier {
    func body(content: Content) -> some View {
        content
            .toolbarBackground(RemoteTheme.elevatedBackground, for: .tabBar)
            .toolbarBackground(.visible, for: .tabBar)
            .toolbarColorScheme(.dark, for: .tabBar)
    }
}
