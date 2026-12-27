import Foundation

/// Persists saved TVs, last active selection, and user preferences in `UserDefaults`,
/// while storing per-device pairing tokens and pinned certificate fingerprints in `KeychainStore`.
public final class DeviceRepository: TVStorageProviding, @unchecked Sendable {
    private enum StorageKey {
        static let savedDevices = "com.universaltv.remote.savedDevices"
        static let lastActiveDeviceId = "com.universaltv.remote.lastActiveDeviceId"
        static let preferences = "com.universaltv.remote.preferences"
        static let credentialsPrefix = "tv_credentials_"
    }

    private let defaults: UserDefaults
    private let keychain: KeychainStore
    private let lock = NSLock()
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    public init(defaults: UserDefaults = .standard, keychain: KeychainStore = KeychainStore()) {
        self.defaults = defaults
        self.keychain = keychain

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        self.encoder = encoder

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        self.decoder = decoder
    }

    public func loadSavedDevices() -> [TVDevice] {
        lock.lock()
        defer { lock.unlock() }
        return loadDevicesLocked()
    }

    public func saveDevices(_ devices: [TVDevice]) {
        lock.lock()
        defer { lock.unlock() }
        saveDevicesLocked(devices)
    }

    public func upsertDevice(_ device: TVDevice) {
        lock.lock()
        defer { lock.unlock() }

        var devices = loadDevicesLocked()
        if let index = devices.firstIndex(where: { $0.id == device.id }) {
            devices[index] = device
        } else {
            devices.append(device)
        }
        saveDevicesLocked(devices)
    }

    public func removeDevice(id: String) {
        lock.lock()
        let devices = loadDevicesLocked().filter { $0.id != id }
        saveDevicesLocked(devices)
        if defaults.string(forKey: StorageKey.lastActiveDeviceId) == id {
            defaults.removeObject(forKey: StorageKey.lastActiveDeviceId)
        }
        lock.unlock()

        keychain.delete(forKey: credentialKey(for: id))
    }

    public func loadLastActiveDeviceId() -> String? {
        lock.lock()
        defer { lock.unlock() }
        return defaults.string(forKey: StorageKey.lastActiveDeviceId)
    }

    public func saveLastActiveDeviceId(_ id: String?) {
        lock.lock()
        defer { lock.unlock() }
        if let id {
            defaults.set(id, forKey: StorageKey.lastActiveDeviceId)
        } else {
            defaults.removeObject(forKey: StorageKey.lastActiveDeviceId)
        }
    }

    public func loadPreferences() -> RemotePreferences {
        lock.lock()
        let data = defaults.data(forKey: StorageKey.preferences)
        lock.unlock()

        guard let data, let preferences = try? decoder.decode(RemotePreferences.self, from: data) else {
            return RemotePreferences()
        }
        return preferences
    }

    public func savePreferences(_ preferences: RemotePreferences) {
        guard let data = try? encoder.encode(preferences) else { return }
        lock.lock()
        defaults.set(data, forKey: StorageKey.preferences)
        lock.unlock()
    }

    public func loadCredentials(for deviceId: String) -> TVCredentials? {
        keychain.load(TVCredentials.self, forKey: credentialKey(for: deviceId))
    }

    public func saveCredentials(_ credentials: TVCredentials, for deviceId: String) {
        do {
            try keychain.save(credentials, forKey: credentialKey(for: deviceId))
        } catch {
            // Storage protocol is non-throwing; leave prior state intact on Keychain write failure.
        }
    }

    public func deleteCredentials(for deviceId: String) {
        keychain.delete(forKey: credentialKey(for: deviceId))
    }

    // MARK: - Helpers

    private func loadDevicesLocked() -> [TVDevice] {
        guard let data = defaults.data(forKey: StorageKey.savedDevices),
              let decoded = try? decoder.decode([TVDevice].self, from: data) else {
            return []
        }
        return Self.deduplicatedAndSorted(decoded)
    }

    private func saveDevicesLocked(_ devices: [TVDevice]) {
        let sorted = Self.deduplicatedAndSorted(devices)
        guard let data = try? encoder.encode(sorted) else { return }
        defaults.set(data, forKey: StorageKey.savedDevices)
    }

    private func credentialKey(for deviceId: String) -> String {
        StorageKey.credentialsPrefix + deviceId
    }

    /// Deduplicates by device ID and sorts favorites first, then most recently connected.
    public static func deduplicatedAndSorted(_ devices: [TVDevice]) -> [TVDevice] {
        var uniqueById: [String: TVDevice] = [:]
        for device in devices {
            uniqueById[device.id] = device
        }
        return uniqueById.values.sorted { lhs, rhs in
            if lhs.isFavorite != rhs.isFavorite {
                return lhs.isFavorite && !rhs.isFavorite
            }
            switch (lhs.lastConnectedAt, rhs.lastConnectedAt) {
            case let (lDate?, rDate?):
                if lDate != rDate {
                    return lDate > rDate
                }
            case (.some, .none):
                return true
            case (.none, .some):
                return false
            case (.none, .none):
                break
            }
            let lIsDemo = lhs.platform == .demo
            let rIsDemo = rhs.platform == .demo
            if lIsDemo != rIsDemo {
                return !lIsDemo
            }
            let nameOrder = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
            if nameOrder != .orderedSame {
                return nameOrder == .orderedAscending
            }
            return lhs.id < rhs.id
        }
    }
}
