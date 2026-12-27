import Foundation
#if canImport(Security)
import Security
#endif

/// Errors thrown by ``KeychainStore``.
public enum KeychainStoreError: LocalizedError, Equatable, Sendable {
    case encodingFailed
    case unhandledStatus(Int32)

    public var errorDescription: String? {
        switch self {
        case .encodingFailed:
            return "Failed to encode value for Keychain storage."
        case .unhandledStatus(let status):
            return "Keychain operation failed with status \(status)."
        }
    }
}

/// Thread-safe Keychain wrapper for storing `Codable` credentials and tokens.
/// Falls back to an in-memory dictionary when the `Security` framework is unavailable (e.g., Linux unit tests).
public final class KeychainStore: @unchecked Sendable {
    public let service: String

    private let lock = NSLock()
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    #if !canImport(Security)
    private var memoryStore: [String: Data] = [:]
    #endif

    public init(service: String = "com.universaltv.remote.credentials") {
        self.service = service

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        self.encoder = encoder

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        self.decoder = decoder
    }

    public func save<T: Encodable>(_ value: T, forKey key: String) throws {
        let data: Data
        do {
            data = try encoder.encode(value)
        } catch {
            throw KeychainStoreError.encodingFailed
        }

        lock.lock()
        defer { lock.unlock() }

        #if canImport(Security)
        let query = baseQuery(forKey: key)
        let attributesToUpdate: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]

        let updateStatus = SecItemUpdate(query as CFDictionary, attributesToUpdate as CFDictionary)
        if updateStatus == errSecSuccess {
            return
        }

        if updateStatus == errSecItemNotFound {
            var addQuery = query
            addQuery[kSecValueData as String] = data
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly

            let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
            guard addStatus == errSecSuccess else {
                throw KeychainStoreError.unhandledStatus(addStatus)
            }
            return
        }

        throw KeychainStoreError.unhandledStatus(updateStatus)
        #else
        memoryStore[key] = data
        #endif
    }

    public func load<T: Decodable>(_ type: T.Type, forKey key: String) -> T? {
        lock.lock()
        let storedData: Data?
        #if canImport(Security)
        var query = baseQuery(forKey: key)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecSuccess, let data = result as? Data {
            storedData = data
        } else {
            storedData = nil
        }
        #else
        storedData = memoryStore[key]
        #endif
        lock.unlock()

        guard let data = storedData else { return nil }
        return try? decoder.decode(type, from: data)
    }

    public func delete(forKey key: String) {
        lock.lock()
        defer { lock.unlock() }

        #if canImport(Security)
        let query = baseQuery(forKey: key)
        _ = SecItemDelete(query as CFDictionary)
        #else
        memoryStore.removeValue(forKey: key)
        #endif
    }

    #if canImport(Security)
    private func baseQuery(forKey key: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key
        ]
    }
    #endif
}
