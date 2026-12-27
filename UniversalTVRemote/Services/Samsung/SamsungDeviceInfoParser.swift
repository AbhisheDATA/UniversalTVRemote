import Foundation

/// Parsed metadata from a Samsung Smart TV's `/api/v2/` HTTP info endpoint.
public struct SamsungDeviceInfo: Codable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let modelName: String?
    public let model: String?
    public let wifiMac: String?
    public let os: String?
    public let powerState: String?
    public let tokenAuthSupport: Bool
    public let frameTVSupport: Bool
    public let networkType: String?

    public init(
        id: String,
        name: String,
        modelName: String? = nil,
        model: String? = nil,
        wifiMac: String? = nil,
        os: String? = nil,
        powerState: String? = nil,
        tokenAuthSupport: Bool = false,
        frameTVSupport: Bool = false,
        networkType: String? = nil
    ) {
        self.id = id
        self.name = name
        self.modelName = modelName
        self.model = model
        self.wifiMac = wifiMac
        self.os = os
        self.powerState = powerState
        self.tokenAuthSupport = tokenAuthSupport
        self.frameTVSupport = frameTVSupport
        self.networkType = networkType
    }
}

/// Typed representation of JSON events pushed by a Samsung Tizen TV over WebSocket.
public enum SamsungServerEvent: Equatable, Sendable {
    case connected(token: String?, clientsCount: Int?)
    case unauthorized(message: String?)
    case timedOut(message: String?)
    case error(message: String)
    case channelEvent(event: String, rawData: String?)
    case unknown(raw: String)
}

/// Pure-Foundation parser for Samsung Smart TV REST info payloads and WebSocket events.
public enum SamsungDeviceInfoParser {
    /// Decodes a Samsung `/api/v2/` JSON response safely, accepting string or boolean flags.
    public static func parseInfo(from data: Data) throws -> SamsungDeviceInfo {
        let object: Any
        do {
            object = try JSONSerialization.jsonObject(with: data, options: [])
        } catch {
            throw TVDeviceError.protocolError("Invalid Samsung device info JSON: \(error.localizedDescription)")
        }

        guard let root = object as? [String: Any] else {
            throw TVDeviceError.protocolError("Samsung device info response must be a JSON object.")
        }

        let deviceDict = root["device"] as? [String: Any] ?? [:]

        // Ensure the response actually resembles a Samsung `/api/v2/` info payload.
        guard root["device"] != nil || root["id"] != nil || root["name"] != nil else {
            throw TVDeviceError.protocolError("JSON object does not contain Samsung TV device fields.")
        }

        let rawWifiMac = nonEmptyString(deviceDict["wifiMac"])
        let normalizedMac = rawWifiMac.flatMap { TVInputValidator.normalizeMacAddress($0) }

        let id = nonEmptyString(root["id"])
            ?? nonEmptyString(deviceDict["id"])
            ?? nonEmptyString(deviceDict["duid"])
            ?? nonEmptyString(deviceDict["udn"])
            ?? normalizedMac.map { "samsung-\($0)" }
            ?? ""

        let modelName = nonEmptyString(deviceDict["modelName"])
        let model = nonEmptyString(deviceDict["model"])
        let name = nonEmptyString(root["name"])
            ?? nonEmptyString(deviceDict["name"])
            ?? modelName
            ?? model
            ?? "Samsung TV"

        let os = nonEmptyString(deviceDict["OS"])
            ?? nonEmptyString(deviceDict["os"])
            ?? nonEmptyString(root["version"])

        let powerState = nonEmptyString(deviceDict["PowerState"])
            ?? nonEmptyString(deviceDict["powerState"])

        let tokenAuthSupport = parseBool(deviceDict["TokenAuthSupport"])
            ?? parseBool(deviceDict["tokenAuthSupport"])
            ?? parseBool(root["TokenAuthSupport"])
            ?? parseBool(root["tokenAuthSupport"])
            ?? false

        let frameTVSupport = parseBool(deviceDict["FrameTVSupport"])
            ?? parseBool(deviceDict["frameTVSupport"])
            ?? parseBool(root["FrameTVSupport"])
            ?? false

        let networkType = nonEmptyString(deviceDict["networkType"])

        return SamsungDeviceInfo(
            id: id,
            name: name,
            modelName: modelName,
            model: model,
            wifiMac: rawWifiMac,
            os: os,
            powerState: powerState,
            tokenAuthSupport: tokenAuthSupport,
            frameTVSupport: frameTVSupport,
            networkType: networkType
        )
    }

    /// Parses a Samsung `/api/v2/` JSON response and converts it directly into a `TVDevice`.
    public static func toTVDevice(data: Data, host: String) throws -> TVDevice {
        let trimmedHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard TVInputValidator.isValidHost(trimmedHost) else {
            throw TVDeviceError.invalidHost(host)
        }

        let info = try parseInfo(from: data)
        let resolvedId = info.id.isEmpty ? "samsung-\(trimmedHost)" : info.id
        let useSecure = info.tokenAuthSupport
        let port = useSecure ? 8002 : 8001

        let macAddress: String? = info.wifiMac
            .flatMap { TVInputValidator.normalizeMacAddress($0) }
            .flatMap { $0 == "00:00:00:00:00:00" ? nil : $0 }

        return TVDevice(
            id: resolvedId,
            name: info.name.isEmpty ? "Samsung TV" : info.name,
            host: trimmedHost,
            port: port,
            platform: .samsungTizen,
            modelName: info.modelName ?? info.model,
            manufacturer: "Samsung",
            macAddress: macAddress,
            osVersion: info.os,
            useSecureTransport: useSecure,
            isPaired: false,
            isFavorite: false,
            lastConnectedAt: nil,
            capabilities: .samsungDefault
        )
    }

    /// Parses a JSON text frame sent by the Samsung Tizen WebSocket endpoint.
    public static func parseServerEvent(jsonString: String) -> SamsungServerEvent {
        let trimmed = jsonString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let data = trimmed.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data, options: []),
              let root = object as? [String: Any],
              let eventName = nonEmptyString(root["event"]) else {
            return .unknown(raw: jsonString)
        }

        let dataObject = root["data"]
        let dataDict = dataObject as? [String: Any]

        switch eventName {
        case "ms.channel.connect":
            let token = extractToken(from: dataDict)
            let clientsCount = (dataDict?["clients"] as? [Any])?.count
            return .connected(token: token, clientsCount: clientsCount)

        case "ms.channel.unauthorized":
            let message = extractMessage(from: root, dataObject: dataObject, dataDict: dataDict)
            return .unauthorized(message: message)

        case "ms.channel.timeOut", "ms.channel.timeout":
            let message = extractMessage(from: root, dataObject: dataObject, dataDict: dataDict)
            return .timedOut(message: message)

        case "ms.error":
            let message = extractMessage(from: root, dataObject: dataObject, dataDict: dataDict)
                ?? "Unknown Samsung TV error."
            return .error(message: message)

        default:
            let rawData = stringifyDataField(dataObject)
            return .channelEvent(event: eventName, rawData: rawData)
        }
    }

    // MARK: - Private Helpers

    private static func nonEmptyString(_ value: Any?) -> String? {
        guard let str = value as? String else { return nil }
        let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func parseBool(_ value: Any?) -> Bool? {
        if let boolValue = value as? Bool {
            return boolValue
        }
        if let stringValue = value as? String {
            switch stringValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "true", "1", "yes": return true
            case "false", "0", "no": return false
            default: return nil
            }
        }
        if let intValue = value as? Int {
            if intValue == 1 { return true }
            if intValue == 0 { return false }
        }
        return nil
    }

    private static func extractToken(from dataDict: [String: Any]?) -> String? {
        guard let dataDict else { return nil }
        if let strToken = nonEmptyString(dataDict["token"]) {
            return strToken
        }
        if let intToken = dataDict["token"] as? Int {
            return String(intToken)
        }
        return nil
    }

    private static func extractMessage(
        from root: [String: Any],
        dataObject: Any?,
        dataDict: [String: Any]?
    ) -> String? {
        if let message = nonEmptyString(dataDict?["message"]) {
            return message
        }
        if let dataString = nonEmptyString(dataObject) {
            return dataString
        }
        return nonEmptyString(root["message"])
    }

    private static func stringifyDataField(_ dataObject: Any?) -> String? {
        guard let dataObject else { return nil }
        if let str = dataObject as? String {
            return str
        }
        guard JSONSerialization.isValidJSONObject(dataObject),
              let encoded = try? JSONSerialization.data(withJSONObject: dataObject, options: [.sortedKeys]),
              let string = String(data: encoded, encoding: .utf8) else {
            return nil
        }
        return string
    }
}
