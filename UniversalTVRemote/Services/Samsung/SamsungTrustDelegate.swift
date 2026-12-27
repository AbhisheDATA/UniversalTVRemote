import Foundation
#if canImport(Security) && canImport(CryptoKit)
import Security
import CryptoKit

/// `URLSessionDelegate` enforcing Trust-On-First-Use (TOFU) SHA-256 certificate pinning
/// for Samsung Smart TV self-signed TLS certificates (`wss://<ip>:8002`, `CN=SmartViewSDK`).
public final class SamsungTrustDelegate: NSObject, URLSessionDelegate, @unchecked Sendable {
    public typealias NewFingerprintHandler = @Sendable (String) -> Void
    public typealias MismatchHandler = @Sendable (_ expected: String, _ actual: String) -> Void

    private let lock = NSLock()
    private let expectedHost: String?
    private var _pinnedFingerprint: String?
    private let onNewFingerprint: NewFingerprintHandler?
    private let onFingerprintMismatch: MismatchHandler?

    /// The currently pinned lowercase hex SHA-256 fingerprint, if one has been trusted.
    public var pinnedFingerprint: String? {
        lock.lock()
        defer { lock.unlock() }
        return _pinnedFingerprint
    }

    /// Creates a TOFU trust delegate.
    /// - Parameters:
    ///   - pinnedFingerprint: Previously persisted SHA-256 hex digest for this TV, or `nil` on first connect.
    ///   - expectedHost: Optional hostname/IP guard; challenges for other hosts are cancelled.
    ///   - onNewFingerprint: Called once on first connect when a leaf certificate fingerprint is accepted and pinned.
    ///   - onFingerprintMismatch: Called when a previously pinned TV presents a different certificate.
    public init(
        pinnedFingerprint: String? = nil,
        expectedHost: String? = nil,
        onNewFingerprint: NewFingerprintHandler? = nil,
        onFingerprintMismatch: MismatchHandler? = nil
    ) {
        self._pinnedFingerprint = pinnedFingerprint.flatMap {
            let normalized = Self.normalizeFingerprint($0)
            return normalized.isEmpty ? nil : normalized
        }
        self.expectedHost = expectedHost.map(Self.normalizeHost)
        self.onNewFingerprint = onNewFingerprint
        self.onFingerprintMismatch = onFingerprintMismatch
        super.init()
    }

    /// Updates the pinned fingerprint (e.g., after the user explicitly re-trusts a reset TV).
    public func updatePinnedFingerprint(_ fingerprint: String?) {
        lock.lock()
        defer { lock.unlock() }
        _pinnedFingerprint = fingerprint.flatMap {
            let normalized = Self.normalizeFingerprint($0)
            return normalized.isEmpty ? nil : normalized
        }
    }

    /// Computes the lowercase hex SHA-256 digest of DER-encoded certificate bytes.
    public static func sha256Fingerprint(from derData: Data) -> String {
        SHA256.hash(data: derData).map { String(format: "%02x", $0) }.joined()
    }

    /// Strips separators and lowercases a hex fingerprint string for safe comparison.
    public static func normalizeFingerprint(_ raw: String) -> String {
        raw.lowercased().filter { $0.isNumber || ("a"..."f").contains($0) }
    }

    /// Extracts the leaf certificate's SHA-256 DER fingerprint from a `SecTrust` instance.
    public static func extractLeafFingerprint(from serverTrust: SecTrust) -> String? {
        guard let chain = SecTrustCopyCertificateChain(serverTrust) as? [SecCertificate],
              let leafCertificate = chain.first else {
            return nil
        }
        let derData = SecCertificateCopyData(leafCertificate) as Data
        return sha256Fingerprint(from: derData)
    }

    // MARK: - URLSessionDelegate

    public func urlSession(
        _ session: URLSession,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        let space = challenge.protectionSpace
        guard space.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let serverTrust = space.serverTrust else {
            completionHandler(.performDefaultHandling, nil)
            return
        }

        if let expectedHost {
            let challengeHost = Self.normalizeHost(space.host)
            guard challengeHost == expectedHost else {
                completionHandler(.cancelAuthenticationChallenge, nil)
                return
            }
        }

        guard let actualFingerprint = Self.extractLeafFingerprint(from: serverTrust) else {
            completionHandler(.cancelAuthenticationChallenge, nil)
            return
        }

        let decision: (allow: Bool, notifyNew: Bool, expectedForMismatch: String?) = {
            lock.lock()
            defer { lock.unlock() }
            if let pinned = _pinnedFingerprint {
                if pinned == actualFingerprint {
                    return (true, false, nil)
                }
                return (false, false, pinned)
            }
            _pinnedFingerprint = actualFingerprint
            return (true, true, nil)
        }()

        if decision.allow {
            if decision.notifyNew {
                onNewFingerprint?(actualFingerprint)
            }
            completionHandler(.useCredential, URLCredential(trust: serverTrust))
        } else {
            if let expected = decision.expectedForMismatch {
                onFingerprintMismatch?(expected, actualFingerprint)
            }
            completionHandler(.cancelAuthenticationChallenge, nil)
        }
    }

    private static func normalizeHost(_ raw: String) -> String {
        var normalized = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if normalized.hasPrefix("[") && normalized.hasSuffix("]") {
            normalized = String(normalized.dropFirst().dropLast())
        }
        return normalized
    }
}
#endif
