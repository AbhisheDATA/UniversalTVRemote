import Foundation

/// Status codes returned in Android TV Remote v2 `PairingMessage.status` (field 2).
public enum PairingStatus: Int32, Equatable, Sendable {
    case unknown = 0
    case ok = 200
    case error = 400
    case badConfiguration = 401
    case badSecret = 402
}

/// Decoded Android TV Remote v2 `PairingMessage`.
public struct PairingMessageDecoded: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case pairingRequestAck(serverName: String)
        case pairingOption
        case pairingConfigurationAck
        case pairingSecretAck(secret: Data?)
        case unknown
    }

    public let protocolVersion: Int32
    public let status: PairingStatus
    public let rawStatus: Int32
    public let kind: Kind

    public init(
        protocolVersion: Int32,
        status: PairingStatus,
        rawStatus: Int32? = nil,
        kind: Kind
    ) {
        self.protocolVersion = protocolVersion
        self.status = status
        self.rawStatus = rawStatus ?? status.rawValue
        self.kind = kind
    }
}

/// Decoded `RemoteDeviceInfo` inside `remote_configure` (field 1.2).
public struct RemoteDeviceInfo: Equatable, Sendable {
    public let model: String
    public let vendor: String
    public let packageName: String
    public let appVersion: String

    public init(model: String, vendor: String, packageName: String, appVersion: String) {
        self.model = model
        self.vendor = vendor
        self.packageName = packageName
        self.appVersion = appVersion
    }
}

/// Decoded `RemoteSetVolumeLevel` payload (field 50).
public struct RemoteVolumeInfo: Equatable, Sendable {
    public let playerModel: String?
    public let volumeMax: Int32
    public let volumeLevel: Int32
    public let volumeMuted: Bool

    public init(playerModel: String?, volumeMax: Int32, volumeLevel: Int32, volumeMuted: Bool) {
        self.playerModel = playerModel
        self.volumeMax = volumeMax
        self.volumeLevel = volumeLevel
        self.volumeMuted = volumeMuted
    }
}

/// Decoded `RemoteTextFieldStatus` payload used by IME messages.
public struct RemoteTextFieldInfo: Equatable, Sendable {
    public let counterField: Int32
    public let value: String
    public let start: Int32
    public let end: Int32
    public let label: String?

    public init(counterField: Int32, value: String, start: Int32, end: Int32, label: String?) {
        self.counterField = counterField
        self.value = value
        self.start = start
        self.end = end
        self.label = label
    }
}

/// Decoded `RemoteImeKeyInject` payload (field 20).
public struct RemoteImeKeyInjectInfo: Equatable, Sendable {
    public let appLabel: String?
    public let appPackage: String?
    public let textField: RemoteTextFieldInfo?

    public init(appLabel: String?, appPackage: String?, textField: RemoteTextFieldInfo?) {
        self.appLabel = appLabel
        self.appPackage = appPackage
        self.textField = textField
    }
}

/// Decoded Android TV Remote v2 `RemoteMessage`.
public enum RemoteMessageDecoded: Equatable, Sendable {
    case configure(code1: Int32, deviceInfo: RemoteDeviceInfo?)
    case setActive(active: Int32)
    case error(value: Bool, message: String?)
    case pingRequest(val1: Int32, val2: Int32)
    case start(started: Bool)
    case volume(RemoteVolumeInfo)
    case imeKeyInject(RemoteImeKeyInjectInfo)
    case imeBatchEdit(imeCounter: Int32, fieldCounter: Int32)
    case imeShowRequest(RemoteTextFieldInfo?)
    case unknown(fieldNumbers: [Int])
}

/// Pure-Foundation builders and parsers for Android TV Remote v2 (`tronikos/androidtvremote2`)
/// Pairing (port 6467) and Remote (port 6466) protobuf messages.
/// All builders return varint-length-delimited frames ready to send over TLS TCP.
public enum AndroidTVMessages {
    // Pairing constants
    public static let protocolVersion: Int32 = 2
    public static let roleTypeInput: Int32 = 1
    public static let encodingTypeHexadecimal: Int32 = 3
    public static let codeLength: Int32 = 6

    // Remote constants
    public static let remoteActiveCode: Int32 = 622

    // MARK: - Pairing Builders (delimited)

    public static func pairingRequest(
        serviceName: String = "androidtvremote2",
        clientName: String
    ) -> Data {
        var body = ProtobufWriter()
        body.writeString(1, serviceName)
        body.writeString(2, clientName)

        var msg = ProtobufWriter()
        msg.writeInt32(1, protocolVersion)
        msg.writeInt32(2, PairingStatus.ok.rawValue)
        msg.writeMessage(10, body.build())
        return msg.buildDelimited()
    }

    public static func pairingOption() -> Data {
        var encoding = ProtobufWriter()
        encoding.writeInt32(1, encodingTypeHexadecimal)
        encoding.writeInt32(2, codeLength)

        var body = ProtobufWriter()
        body.writeMessage(1, encoding.build())
        body.writeInt32(3, roleTypeInput)

        var msg = ProtobufWriter()
        msg.writeInt32(1, protocolVersion)
        msg.writeInt32(2, PairingStatus.ok.rawValue)
        msg.writeMessage(20, body.build())
        return msg.buildDelimited()
    }

    public static func pairingConfiguration() -> Data {
        var encoding = ProtobufWriter()
        encoding.writeInt32(1, encodingTypeHexadecimal)
        encoding.writeInt32(2, codeLength)

        var body = ProtobufWriter()
        body.writeMessage(1, encoding.build())
        body.writeInt32(2, roleTypeInput)

        var msg = ProtobufWriter()
        msg.writeInt32(1, protocolVersion)
        msg.writeInt32(2, PairingStatus.ok.rawValue)
        msg.writeMessage(30, body.build())
        return msg.buildDelimited()
    }

    public static func pairingSecret(_ hash: Data) -> Data {
        var body = ProtobufWriter()
        body.writeBytes(1, hash)

        var msg = ProtobufWriter()
        msg.writeInt32(1, protocolVersion)
        msg.writeInt32(2, PairingStatus.ok.rawValue)
        msg.writeMessage(40, body.build())
        return msg.buildDelimited()
    }

    // MARK: - Remote Builders (delimited)

    public static func remoteConfigure(
        model: String = "iPhone",
        vendor: String = "Apple",
        packageName: String = "com.universaltv.remote",
        appVersion: String = "1.0.0"
    ) -> Data {
        var deviceInfo = ProtobufWriter()
        deviceInfo.writeString(1, model)
        deviceInfo.writeString(2, vendor)
        deviceInfo.writeInt32(3, 1)
        deviceInfo.writeString(4, "1")
        deviceInfo.writeString(5, packageName)
        deviceInfo.writeString(6, appVersion)

        var body = ProtobufWriter()
        body.writeInt32(1, remoteActiveCode)
        body.writeMessage(2, deviceInfo.build())

        var msg = ProtobufWriter()
        msg.writeMessage(1, body.build())
        return msg.buildDelimited()
    }

    public static func remoteSetActive(active: Int32 = remoteActiveCode) -> Data {
        var body = ProtobufWriter()
        body.writeInt32(1, active)

        var msg = ProtobufWriter()
        msg.writeMessage(2, body.build())
        return msg.buildDelimited()
    }

    public static func remotePingResponse(val1: Int32) -> Data {
        var body = ProtobufWriter()
        body.writeInt32(1, val1)

        var msg = ProtobufWriter()
        msg.writeMessage(9, body.build())
        return msg.buildDelimited()
    }

    public static func remoteKeyInject(keyCode: Int32, direction: Int32 = 3) -> Data {
        var body = ProtobufWriter()
        body.writeInt32(1, keyCode)
        body.writeInt32(2, direction)

        var msg = ProtobufWriter()
        msg.writeMessage(10, body.build())
        return msg.buildDelimited()
    }

    public static func remoteAppLinkLaunch(appLink: String) -> Data {
        var body = ProtobufWriter()
        body.writeString(1, appLink)

        var msg = ProtobufWriter()
        msg.writeMessage(90, body.build())
        return msg.buildDelimited()
    }

    public static func remoteImeBatchEdit(
        imeCounter: Int32,
        fieldCounter: Int32,
        text: String,
        start: Int32 = 0,
        end: Int32 = 0
    ) -> Data {
        var textFieldStatus = ProtobufWriter()
        textFieldStatus.writeInt32(1, start)
        textFieldStatus.writeInt32(2, end)
        textFieldStatus.writeString(3, text)

        var editInfo = ProtobufWriter()
        editInfo.writeInt32(1, 1) // insert = 1
        editInfo.writeMessage(2, textFieldStatus.build())

        var body = ProtobufWriter()
        body.writeInt32(1, imeCounter)
        body.writeInt32(2, fieldCounter)
        body.writeMessage(3, editInfo.build())

        var msg = ProtobufWriter()
        msg.writeMessage(21, body.build())
        return msg.buildDelimited()
    }

    // MARK: - Parsers (undelimited single frame payload)

    public static func parsePairingMessage(_ raw: Data) throws -> PairingMessageDecoded {
        let reader = try ProtobufReader(data: raw)
        let version = reader.int32(field: 1) ?? 0
        let rawStatus = reader.int32(field: 2) ?? PairingStatus.unknown.rawValue
        let status = PairingStatus(rawValue: rawStatus) ?? .unknown

        let kind: PairingMessageDecoded.Kind
        if let ack = try reader.decodedMessage(field: 11) {
            kind = .pairingRequestAck(serverName: ack.string(field: 1) ?? "")
        } else if reader.has(field: 20) {
            kind = .pairingOption
        } else if reader.has(field: 31) {
            kind = .pairingConfigurationAck
        } else if let secretAck = try reader.decodedMessage(field: 41) {
            kind = .pairingSecretAck(secret: secretAck.bytes(field: 1))
        } else if reader.has(field: 41) {
            kind = .pairingSecretAck(secret: nil)
        } else {
            kind = .unknown
        }

        return PairingMessageDecoded(
            protocolVersion: version,
            status: status,
            rawStatus: rawStatus,
            kind: kind
        )
    }

    public static func parseRemoteMessage(_ raw: Data) throws -> RemoteMessageDecoded {
        let reader = try ProtobufReader(data: raw)

        if let sub = try reader.decodedMessage(field: 1) {
            let code1 = sub.int32(field: 1) ?? 0
            let info = try sub.decodedMessage(field: 2).map { dev in
                RemoteDeviceInfo(
                    model: dev.string(field: 1) ?? "",
                    vendor: dev.string(field: 2) ?? "",
                    packageName: dev.string(field: 5) ?? "",
                    appVersion: dev.string(field: 6) ?? ""
                )
            }
            return .configure(code1: code1, deviceInfo: info)
        }

        if let sub = try reader.decodedMessage(field: 2) {
            return .setActive(active: sub.int32(field: 1) ?? 0)
        }

        if let sub = try reader.decodedMessage(field: 3) {
            let value = sub.bool(field: 1) ?? false
            let message = extractReadableErrorMessage(from: sub.bytes(field: 2))
            return .error(value: value, message: message)
        }

        if let sub = try reader.decodedMessage(field: 8) {
            return .pingRequest(val1: sub.int32(field: 1) ?? 0, val2: sub.int32(field: 2) ?? 0)
        }

        if let sub = try reader.decodedMessage(field: 20) {
            let appInfo = try sub.decodedMessage(field: 1)
            let fieldStatus = try sub.decodedMessage(field: 2).map(parseTextFieldStatus)
            return .imeKeyInject(
                RemoteImeKeyInjectInfo(
                    appLabel: appInfo?.string(field: 10),
                    appPackage: appInfo?.string(field: 12),
                    textField: fieldStatus
                )
            )
        }

        if let sub = try reader.decodedMessage(field: 21) {
            return .imeBatchEdit(
                imeCounter: sub.int32(field: 1) ?? 0,
                fieldCounter: sub.int32(field: 2) ?? 0
            )
        }

        if let sub = try reader.decodedMessage(field: 22) {
            let fieldStatus = try sub.decodedMessage(field: 2).map(parseTextFieldStatus)
            return .imeShowRequest(fieldStatus)
        }

        if let sub = try reader.decodedMessage(field: 40) {
            return .start(started: sub.bool(field: 1) ?? false)
        }

        if let sub = try reader.decodedMessage(field: 50) {
            return .volume(
                RemoteVolumeInfo(
                    playerModel: sub.string(field: 3),
                    volumeMax: sub.int32(field: 6) ?? 0,
                    volumeLevel: sub.int32(field: 7) ?? 0,
                    volumeMuted: sub.bool(field: 8) ?? false
                )
            )
        }

        return .unknown(fieldNumbers: reader.fields.keys.sorted())
    }

    // MARK: - Pairing Hash Helpers (pure Foundation)

    /// Strips leading `0x00` sign bytes from an unsigned big-endian integer while keeping
    /// at least one byte (`0x00`) if the integer is zero.
    public static func stripLeadingZeros(_ data: Data) -> Data {
        let trimmed = data.drop(while: { $0 == 0 })
        return trimmed.isEmpty ? Data([0x00]) : Data(trimmed)
    }

    /// Concatenates the exact byte sequence hashed with SHA-256 during Android TV v2 pairing:
    /// `clientModulus || clientExponent || serverModulus || serverExponent || secretSuffix`.
    /// Leading `0x00` sign bytes are stripped from RSA integer components, while `secretSuffix`
    /// (the last 2 bytes of the 6-hex-char pairing code) is appended verbatim.
    public static func pairingHashInput(
        clientModulus: Data,
        clientExponent: Data,
        serverModulus: Data,
        serverExponent: Data,
        secretSuffix: Data
    ) -> Data {
        let cMod = stripLeadingZeros(clientModulus)
        let cExp = stripLeadingZeros(clientExponent)
        let sMod = stripLeadingZeros(serverModulus)
        let sExp = stripLeadingZeros(serverExponent)

        var output = Data()
        output.reserveCapacity(cMod.count + cExp.count + sMod.count + sExp.count + secretSuffix.count)
        output.append(cMod)
        output.append(cExp)
        output.append(sMod)
        output.append(sExp)
        output.append(secretSuffix)
        return output
    }

    /// Parses a strict 6-character hexadecimal pairing code (ignoring spaces/hyphens) into 3 bytes.
    public static func parsePairingCodeBytes(_ code: String) throws -> Data {
        let cleaned = code
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "-", with: "")
            .uppercased()

        guard cleaned.count == Int(codeLength) else {
            throw TVDeviceError.invalidPairingCode("Enter all 6 hex characters shown on the TV.")
        }

        var bytes = Data()
        bytes.reserveCapacity(3)
        var cursor = cleaned.startIndex
        for _ in 0..<3 {
            let next = cleaned.index(cursor, offsetBy: 2)
            guard let value = UInt8(cleaned[cursor..<next], radix: 16) else {
                throw TVDeviceError.invalidPairingCode("Pairing code must contain only hex characters (0–9, A–F).")
            }
            bytes.append(value)
            cursor = next
        }
        return bytes
    }

    /// Computes and verifies the pairing secret digest using a caller-supplied SHA-256 function
    /// (so this file remains pure Foundation and testable on Linux).
    public static func computePairingHashBytes(
        code: String,
        clientModulus: Data,
        clientExponent: Data,
        serverModulus: Data,
        serverExponent: Data,
        sha256: (Data) -> Data
    ) throws -> Data {
        let codeBytes = try parsePairingCodeBytes(code)
        let input = pairingHashInput(
            clientModulus: clientModulus,
            clientExponent: clientExponent,
            serverModulus: serverModulus,
            serverExponent: serverExponent,
            secretSuffix: Data(codeBytes.dropFirst(1))
        )

        let digest = sha256(input)
        guard digest.count == 32, let firstByte = digest.first else {
            throw TVDeviceError.protocolError("SHA-256 digest must be 32 bytes.")
        }
        guard firstByte == codeBytes[0] else {
            throw TVDeviceError.invalidPairingCode("Code mismatch — check the TV screen.")
        }
        return digest
    }

    // MARK: - Private Parsing Helpers

    private static func parseTextFieldStatus(_ reader: ProtobufReader) -> RemoteTextFieldInfo {
        RemoteTextFieldInfo(
            counterField: reader.int32(field: 1) ?? 0,
            value: reader.string(field: 2) ?? "",
            start: reader.int32(field: 3) ?? 0,
            end: reader.int32(field: 4) ?? 0,
            label: reader.string(field: 6)
        )
    }

    private static func extractReadableErrorMessage(from raw: Data?) -> String? {
        guard let raw, !raw.isEmpty else { return nil }
        if let text = String(data: raw, encoding: .utf8),
           text.unicodeScalars.allSatisfy({ scalar in
               scalar.value >= 0x20 || scalar == "\n" || scalar == "\r" || scalar == "\t"
           }) {
            return text
        }
        if let nested = try? ProtobufReader(data: raw) {
            let fields = nested.fields.keys.sorted().map(String.init).joined(separator: ",")
            return fields.isEmpty ? nil : "Remote error (fields: \(fields))"
        }
        return nil
    }
}
