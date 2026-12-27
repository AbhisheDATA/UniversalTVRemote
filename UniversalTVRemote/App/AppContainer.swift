import Combine
import Foundation

/// Central dependency container wiring storage, discovery, haptics, Wake-on-LAN, and TV sessions.
@MainActor
public final class AppContainer: ObservableObject {
    public let sessionManager: TVSessionManager
    public let discovery: TVDiscoveryProviding
    public let repository: TVStorageProviding
    public let haptics: HapticProviding
    public let wakeOnLAN: WakeOnLANProviding

    public init() {
        let keychain = KeychainStore()
        let repository = DeviceRepository(defaults: .standard, keychain: keychain)
        let haptics = HapticManager.shared
        let wakeOnLAN = WakeOnLANService()
        let discovery = TVDiscoveryCoordinator()
        let clientFactory = DefaultTVClientFactory(wakeOnLAN: wakeOnLAN)

        self.repository = repository
        self.haptics = haptics
        self.wakeOnLAN = wakeOnLAN
        self.discovery = discovery
        self.sessionManager = TVSessionManager(
            repository: repository,
            clientFactory: clientFactory,
            haptics: haptics,
            wakeOnLAN: wakeOnLAN
        )
    }
}
