import Foundation

#if canImport(Security) && canImport(CryptoKit)
import Security
import CryptoKit

/// Persistent client TLS identity and RSA public-key parameters used by Android TV Remote v2.
public struct ClientIdentity: @unchecked Sendable {
    public let identity: SecIdentity
    public let certificate: SecCertificate
    public let certificateDER: Data
    public let rsaModulus: Data
    public let rsaExponent: Data

    public init(
        identity: SecIdentity,
        certificate: SecCertificate,
        certificateDER: Data,
        rsaModulus: Data,
        rsaExponent: Data
    ) {
        self.identity = identity
        self.certificate = certificate
        self.certificateDER = certificateDER
        self.rsaModulus = rsaModulus
        self.rsaExponent = rsaExponent
    }
}

/// Generates, persists in Keychain, and loads the app's self-signed RSA-2048 X.509 v3
/// client identity for Android TV Remote Protocol v2 pairing and control.
public final class ClientIdentityManager: @unchecked Sendable {
    public static let shared = ClientIdentityManager()
    public static let defaultCommonName = "atvremote/iPhoneTVRemote"

    // ASN.1 Object Identifiers
    private static let oidRSAEncryption: [UInt64] = [1, 2, 840, 113549, 1, 1, 1]
    private static let oidSHA256WithRSAEncryption: [UInt64] = [1, 2, 840, 113549, 1, 1, 11]
    private static let oidCommonName: [UInt64] = [2, 5, 4, 3]
    private static let oidBasicConstraints: [UInt64] = [2, 5, 29, 19]
    private static let oidKeyUsage: [UInt64] = [2, 5, 29, 15]
    private static let oidExtKeyUsage: [UInt64] = [2, 5, 29, 37]
    private static let oidClientAuth: [UInt64] = [1, 3, 6, 1, 5, 5, 7, 3, 2]

    private let keychainTag: String
    private let commonName: String
    private let lock = NSLock()
    private var cachedIdentity: ClientIdentity?

    private var privateKeyTagData: Data { Data("\(keychainTag).rsakey".utf8) }
    private var privateKeyLabel: String { "\(keychainTag).privateKey" }
    private var certificateLabel: String { "\(keychainTag).cert" }

    public init(
        keychainTag: String = "com.universaltv.remote.atv2.client",
        commonName: String = ClientIdentityManager.defaultCommonName
    ) {
        self.keychainTag = keychainTag
        self.commonName = commonName
    }

    /// Loads the existing Keychain client identity, or creates and stores a new RSA-2048
    /// key pair and self-signed X.509 v3 certificate if none exists.
    public func loadOrCreateIdentity() throws -> ClientIdentity {
        lock.lock()
        defer { lock.unlock() }

        if let cachedIdentity {
            return cachedIdentity
        }

        if let maybeExisting = try? loadExistingIdentity(), let existing = maybeExisting {
            cachedIdentity = existing
            return existing
        }

        let privateKey = try loadOrCreatePrivateKey()
        guard let publicKey = SecKeyCopyPublicKey(privateKey) else {
            throw TVDeviceError.certificateError("Unable to derive public key from stored RSA private key.")
        }

        let components = try Self.extractRSAComponents(from: publicKey)
        let certDER = try buildSelfSignedCertificateDER(
            privateKey: privateKey,
            modulus: components.modulus,
            exponent: components.exponent
        )

        guard let certificate = SecCertificateCreateWithData(nil, certDER as CFData) else {
            throw TVDeviceError.certificateError("Generated X.509 certificate failed Security framework validation.")
        }

        try storeCertificate(certificate)

        guard let identity = findIdentity(matchingDER: certDER) else {
            throw TVDeviceError.certificateError(
                "Certificate and private key were saved, but Keychain could not assemble a SecIdentity."
            )
        }

        let result = ClientIdentity(
            identity: identity,
            certificate: certificate,
            certificateDER: certDER,
            rsaModulus: components.modulus,
            rsaExponent: components.exponent
        )
        cachedIdentity = result
        return result
    }

    /// Removes the cached identity and deletes its key pair and certificate from Keychain.
    public func resetIdentity() {
        lock.lock()
        defer { lock.unlock() }

        cachedIdentity = nil
        deleteCertificate()
        deletePrivateKey()
    }

    /// Parses PKCS#1 `RSAPublicKey ::= SEQUENCE { modulus INTEGER, publicExponent INTEGER }`
    /// from `SecKeyCopyExternalRepresentation` and returns positive minimal big-endian bytes.
    public static func extractRSAComponents(from publicKey: SecKey) throws -> (modulus: Data, exponent: Data) {
        var error: Unmanaged<CFError>?
        guard let externalData = SecKeyCopyExternalRepresentation(publicKey, &error) else {
            throw TVDeviceError.certificateError("Failed to export RSA public key: \(describeCFError(error))")
        }

        let pkcs1DER = externalData as Data
        let fields = try ASN1DERBuilder.parseDERSequence(pkcs1DER, at: 0)
        guard fields.count >= 2 else {
            throw TVDeviceError.certificateError("Invalid PKCS#1 RSAPublicKey (expected 2 integers, found \(fields.count)).")
        }

        let modulus = try ASN1DERBuilder.parseDERIntegerMagnitude(fields[0])
        let exponent = try ASN1DERBuilder.parseDERIntegerMagnitude(fields[1])
        guard !modulus.isEmpty, !exponent.isEmpty else {
            throw TVDeviceError.certificateError("RSA public key contains empty modulus or exponent.")
        }
        return (modulus: modulus, exponent: exponent)
    }

    /// Verifies the 6-hex-char pairing code displayed on the TV using the Android TV Remote v2
    /// Polo SHA-256 check (`clientModulus || clientExponent || serverModulus || serverExponent || codeBytes[1...2]`).
    /// Returns the 32-byte SHA-256 secret hash on success, or throws `TVDeviceError.invalidPairingCode`.
    public static func verifyPairingCode(
        _ code: String,
        clientModulus: Data,
        clientExponent: Data,
        serverModulus: Data,
        serverExponent: Data
    ) throws -> Data {
        try AndroidTVMessages.computePairingHashBytes(
            code: code,
            clientModulus: clientModulus,
            clientExponent: clientExponent,
            serverModulus: serverModulus,
            serverExponent: serverExponent,
            sha256: { input in
                Data(SHA256.hash(data: input))
            }
        )
    }

    // MARK: - Keychain Lookup & Storage

    private func loadExistingIdentity() throws -> ClientIdentity? {
        guard let certificate = loadStoredCertificate() else {
            return nil
        }
        let certDER = SecCertificateCopyData(certificate) as Data
        guard let identity = findIdentity(matchingDER: certDER) else {
            // Stale certificate without matching private key — clear it so regeneration succeeds cleanly.
            deleteCertificate()
            return nil
        }
        guard let publicKey = SecCertificateCopyKey(certificate) else {
            deleteCertificate()
            return nil
        }

        let components = try Self.extractRSAComponents(from: publicKey)
        return ClientIdentity(
            identity: identity,
            certificate: certificate,
            certificateDER: certDER,
            rsaModulus: components.modulus,
            rsaExponent: components.exponent
        )
    }

    private func loadOrCreatePrivateKey() throws -> SecKey {
        if let existing = loadStoredPrivateKey() {
            return existing
        }

        let privateKeyAttrs: [CFString: Any] = [
            kSecAttrIsPermanent: true,
            kSecAttrApplicationTag: privateKeyTagData,
            kSecAttrLabel: privateKeyLabel,
            kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]

        let attributes: [CFString: Any] = [
            kSecAttrKeyType: kSecAttrKeyTypeRSA,
            kSecAttrKeySizeInBits: 2048,
            kSecPrivateKeyAttrs: privateKeyAttrs
        ]

        var error: Unmanaged<CFError>?
        guard let privateKey = SecKeyCreateRandomKey(attributes as CFDictionary, &error) else {
            throw TVDeviceError.certificateError("Failed to generate RSA-2048 key pair: \(Self.describeCFError(error))")
        }
        return privateKey
    }

    private func loadStoredPrivateKey() -> SecKey? {
        let query: [CFString: Any] = [
            kSecClass: kSecClassKey,
            kSecAttrKeyType: kSecAttrKeyTypeRSA,
            kSecAttrKeyClass: kSecAttrKeyClassPrivate,
            kSecAttrApplicationTag: privateKeyTagData,
            kSecReturnRef: true
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess else { return nil }
        return Self.safeCFCast(item, expectedTypeID: SecKeyGetTypeID())
    }

    private func loadStoredCertificate() -> SecCertificate? {
        let query: [CFString: Any] = [
            kSecClass: kSecClassCertificate,
            kSecAttrLabel: certificateLabel,
            kSecReturnRef: true
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess else { return nil }
        return Self.safeCFCast(item, expectedTypeID: SecCertificateGetTypeID())
    }

    private func storeCertificate(_ certificate: SecCertificate) throws {
        deleteCertificate()

        let addQuery: [CFString: Any] = [
            kSecClass: kSecClassCertificate,
            kSecValueRef: certificate,
            kSecAttrLabel: certificateLabel,
            kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        let status = SecItemAdd(addQuery as CFDictionary, nil)
        guard status == errSecSuccess || status == errSecDuplicateItem else {
            throw TVDeviceError.certificateError("Failed to save client certificate to Keychain (OSStatus \(status)).")
        }
    }

    private func findIdentity(matchingDER expectedDER: Data) -> SecIdentity? {
        // Primary lookup by certificate label.
        let labeledQuery: [CFString: Any] = [
            kSecClass: kSecClassIdentity,
            kSecAttrLabel: certificateLabel,
            kSecReturnRef: true
        ]
        var labeledItem: CFTypeRef?
        if SecItemCopyMatching(labeledQuery as CFDictionary, &labeledItem) == errSecSuccess,
           let identity: SecIdentity = Self.safeCFCast(labeledItem, expectedTypeID: SecIdentityGetTypeID()) {
            var certRef: SecCertificate?
            if SecIdentityCopyCertificate(identity, &certRef) == errSecSuccess,
               let matchedCert = certRef,
               (SecCertificateCopyData(matchedCert) as Data) == expectedDER {
                return identity
            }
        }

        // Fallback scan matching exact certificate DER bytes in case Keychain keyed the identity differently
        // or returned errSecDuplicateItem during insertion.
        let allQuery: [CFString: Any] = [
            kSecClass: kSecClassIdentity,
            kSecMatchLimit: kSecMatchLimitAll,
            kSecReturnRef: true
        ]
        var allItems: CFTypeRef?
        guard SecItemCopyMatching(allQuery as CFDictionary, &allItems) == errSecSuccess,
              let array = allItems as? [AnyObject] else {
            return nil
        }

        for candidate in array {
            guard let identity: SecIdentity = Self.safeCFCast(candidate, expectedTypeID: SecIdentityGetTypeID()) else {
                continue
            }
            var certRef: SecCertificate?
            guard SecIdentityCopyCertificate(identity, &certRef) == errSecSuccess,
                  let matchedCert = certRef else {
                continue
            }
            if (SecCertificateCopyData(matchedCert) as Data) == expectedDER {
                return identity
            }
        }

        return nil
    }

    private func deleteCertificate() {
        let query: [CFString: Any] = [
            kSecClass: kSecClassCertificate,
            kSecAttrLabel: certificateLabel
        ]
        SecItemDelete(query as CFDictionary)
    }

    private func deletePrivateKey() {
        let query: [CFString: Any] = [
            kSecClass: kSecClassKey,
            kSecAttrKeyType: kSecAttrKeyTypeRSA,
            kSecAttrKeyClass: kSecAttrKeyClassPrivate,
            kSecAttrApplicationTag: privateKeyTagData
        ]
        SecItemDelete(query as CFDictionary)
    }

    private static func safeCFCast<T>(_ value: CFTypeRef?, expectedTypeID: CFTypeID) -> T? {
        guard let value, CFGetTypeID(value) == expectedTypeID else { return nil }
        return value as? T
    }

    private static func describeCFError(_ error: Unmanaged<CFError>?) -> String {
        guard let cfError = error?.takeRetainedValue() else {
            return "Unknown Security error"
        }
        if let description = CFErrorCopyDescription(cfError) as String? {
            return description
        }
        return (cfError as Error).localizedDescription
    }

    // MARK: - X.509 v3 Certificate Construction

    private func buildSelfSignedCertificateDER(
        privateKey: SecKey,
        modulus: Data,
        exponent: Data
    ) throws -> Data {
        let version = ASN1DERBuilder.contextSpecific(
            tag: 0,
            constructed: true,
            content: ASN1DERBuilder.smallInteger(2) // X.509 v3
        )

        let serialNumber = try generateSerialNumber()
        let signatureAlgorithm = ASN1DERBuilder.sequence([
            ASN1DERBuilder.objectIdentifier(Self.oidSHA256WithRSAEncryption),
            ASN1DERBuilder.null()
        ])

        let name = ASN1DERBuilder.sequence([
            ASN1DERBuilder.set([
                ASN1DERBuilder.sequence([
                    ASN1DERBuilder.objectIdentifier(Self.oidCommonName),
                    ASN1DERBuilder.utf8String(commonName)
                ])
            ])
        ])

        let now = Date()
        let notBefore = now.addingTimeInterval(-86_400)
        let notAfter = Calendar(identifier: .gregorian).date(byAdding: .year, value: 10, to: now)
            ?? now.addingTimeInterval(10 * 365 * 86_400)
        let validity = ASN1DERBuilder.sequence([
            ASN1DERBuilder.x509Time(notBefore),
            ASN1DERBuilder.x509Time(notAfter)
        ])

        let rsaAlgorithm = ASN1DERBuilder.sequence([
            ASN1DERBuilder.objectIdentifier(Self.oidRSAEncryption),
            ASN1DERBuilder.null()
        ])
        let rsaPublicKeyDER = ASN1DERBuilder.sequence([
            ASN1DERBuilder.integer(modulus),
            ASN1DERBuilder.integer(exponent)
        ])
        let subjectPublicKeyInfo = ASN1DERBuilder.sequence([
            rsaAlgorithm,
            ASN1DERBuilder.bitString(rsaPublicKeyDER)
        ])

        // Extensions: basicConstraints (CA:FALSE), keyUsage (digitalSignature | keyEncipherment),
        // extendedKeyUsage (id-kp-clientAuth).
        let basicConstraintsExt = ASN1DERBuilder.sequence([
            ASN1DERBuilder.objectIdentifier(Self.oidBasicConstraints),
            ASN1DERBuilder.boolean(true),
            ASN1DERBuilder.octetString(ASN1DERBuilder.sequence([]))
        ])

        // Bit 0 (digitalSignature = 0x80) | Bit 2 (keyEncipherment = 0x20) = 0xA0, 5 trailing zero bits.
        let keyUsageExt = ASN1DERBuilder.sequence([
            ASN1DERBuilder.objectIdentifier(Self.oidKeyUsage),
            ASN1DERBuilder.boolean(true),
            ASN1DERBuilder.octetString(ASN1DERBuilder.bitString(Data([0xA0]), unusedBits: 5))
        ])

        let extKeyUsageExt = ASN1DERBuilder.sequence([
            ASN1DERBuilder.objectIdentifier(Self.oidExtKeyUsage),
            ASN1DERBuilder.octetString(
                ASN1DERBuilder.sequence([
                    ASN1DERBuilder.objectIdentifier(Self.oidClientAuth)
                ])
            )
        ])

        let extensions = ASN1DERBuilder.contextSpecific(
            tag: 3,
            constructed: true,
            content: ASN1DERBuilder.sequence([
                basicConstraintsExt,
                keyUsageExt,
                extKeyUsageExt
            ])
        )

        let tbsCertificate = ASN1DERBuilder.sequence([
            version,
            serialNumber,
            signatureAlgorithm,
            name,     // issuer
            validity,
            name,     // subject (self-signed)
            subjectPublicKeyInfo,
            extensions
        ])

        var signError: Unmanaged<CFError>?
        guard let signatureCF = SecKeyCreateSignature(
            privateKey,
            .rsaSignatureMessagePKCS1v15SHA256,
            tbsCertificate as CFData,
            &signError
        ) else {
            throw TVDeviceError.certificateError("Failed to sign X.509 certificate: \(Self.describeCFError(signError))")
        }

        let signature = signatureCF as Data
        return ASN1DERBuilder.sequence([
            tbsCertificate,
            signatureAlgorithm,
            ASN1DERBuilder.bitString(signature)
        ])
    }

    private func generateSerialNumber() throws -> Data {
        var bytes = [UInt8](repeating: 0, count: 16)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        guard status == errSecSuccess else {
            throw TVDeviceError.certificateError("Failed to generate certificate serial number (OSStatus \(status)).")
        }
        // Keep serial strictly positive and non-zero (<= 20 octets per RFC 5280 §4.1.2.2).
        bytes[0] &= 0x7F
        if bytes.allSatisfy({ $0 == 0 }) {
            bytes[bytes.count - 1] = 0x01
        }
        return ASN1DERBuilder.integer(Data(bytes))
    }
}
#endif
