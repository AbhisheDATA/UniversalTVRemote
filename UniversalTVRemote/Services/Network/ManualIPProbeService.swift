import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(Network)
import Network
#endif

/// Probes a manually supplied IP address or hostname to detect Samsung Tizen and Android TV devices.
public final class ManualIPProbeService: Sendable {
    public static let samsungRestPort: Int = 8001
    public static let samsungSecurePort: Int = 8002
    public static let androidTVPairingPort: UInt16 = 6467
    public static let androidTVControlPort: UInt16 = 6466

    private static let samsungRequestTimeout: TimeInterval = 3.0
    private static let tcpProbeTimeoutSeconds: TimeInterval = 2.5

    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    /// Probes the given host for a reachable Samsung Tizen TV or Android TV.
    public func probe(host: String, preferredPlatform: TVPlatform? = nil) async throws -> TVDevice {
        let cleanHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard TVInputValidator.isValidHost(cleanHost) else {
            throw TVDeviceError.invalidHost(cleanHost)
        }

        if let preferredPlatform {
            switch preferredPlatform {
            case .samsungTizen:
                return try await probeSamsungWithFallback(host: cleanHost)
            case .androidTV:
                return try await probeAndroidTV(host: cleanHost)
            case .demo:
                throw TVDeviceError.unsupportedPlatform(.demo)
            }
        }

        async let samsungOutcome = captureResult { try await self.probeSamsung(host: cleanHost) }
        async let androidOutcome = captureResult { try await self.probeAndroidTV(host: cleanHost) }

        let (samsungResult, androidResult) = await (samsungOutcome, androidOutcome)

        if case .success(let samsungDevice) = samsungResult {
            return samsungDevice
        }
        if case .success(let androidDevice) = androidResult {
            return androidDevice
        }

        if isLocalNetworkDeniedError(samsungResult) || isLocalNetworkDeniedError(androidResult) {
            throw TVDeviceError.localNetworkDenied
        }
        if isCancelledError(samsungResult) && isCancelledError(androidResult) {
            throw TVDeviceError.cancelled
        }

        // Last-resort check for Samsung WSS port 8002 if HTTP 8001 REST is restricted.
        if let fallbackSamsung = try? await probeSamsungSecurePortOnly(host: cleanHost) {
            return fallbackSamsung
        }

        if isTimeoutError(samsungResult) && isTimeoutError(androidResult) {
            throw TVDeviceError.timeout
        }

        throw TVDeviceError.connectionFailed("No Samsung TV or Android TV responded at \(cleanHost).")
    }

    /// Queries Samsung Tizen's REST metadata endpoint `http://<host>:8001/api/v2/`.
    /// Returns a populated `TVDevice` only if the payload looks like a Samsung Smart TV.
    public func probeSamsung(host: String) async throws -> TVDevice {
        let cleanHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard TVInputValidator.isValidHost(cleanHost) else {
            throw TVDeviceError.invalidHost(cleanHost)
        }

        let urlHost = Self.formatHostForURL(cleanHost)
        guard let url = URL(string: "http://\(urlHost):\(Self.samsungRestPort)/api/v2/") else {
            throw TVDeviceError.invalidHost(cleanHost)
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = Self.samsungRequestTimeout
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let (data, response) = try await performRequest(request)

        guard let httpResponse = response as? HTTPURLResponse else {
            throw TVDeviceError.connectionFailed("Invalid response from \(cleanHost):\(Self.samsungRestPort).")
        }
        guard (200..<300).contains(httpResponse.statusCode) else {
            throw TVDeviceError.connectionFailed("Samsung info endpoint returned HTTP \(httpResponse.statusCode).")
        }

        return try Self.parseSamsungDeviceInfo(data: data, fallbackHost: cleanHost)
    }

    /// Probes Android TV Remote Protocol v2 pairing port (6467), falling back to control port (6466).
    public func probeAndroidTV(host: String) async throws -> TVDevice {
        let cleanHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard TVInputValidator.isValidHost(cleanHost) else {
            throw TVDeviceError.invalidHost(cleanHost)
        }

        #if canImport(Network)
        var lastError: Error?

        do {
            try await Self.probeTCPPort(host: cleanHost, port: Self.androidTVPairingPort, timeout: Self.tcpProbeTimeoutSeconds)
            return Self.makeFallbackAndroidTV(host: cleanHost)
        } catch TVDeviceError.localNetworkDenied {
            throw TVDeviceError.localNetworkDenied
        } catch TVDeviceError.cancelled {
            throw TVDeviceError.cancelled
        } catch {
            lastError = error
        }

        do {
            try await Self.probeTCPPort(host: cleanHost, port: Self.androidTVControlPort, timeout: Self.tcpProbeTimeoutSeconds)
            return Self.makeFallbackAndroidTV(host: cleanHost)
        } catch TVDeviceError.localNetworkDenied {
            throw TVDeviceError.localNetworkDenied
        } catch TVDeviceError.cancelled {
            throw TVDeviceError.cancelled
        } catch {
            if lastError == nil {
                lastError = error
            }
        }

        if let tvError = lastError as? TVDeviceError, tvError == .timeout {
            throw TVDeviceError.timeout
        }
        throw TVDeviceError.connectionFailed("Android TV ports 6467/6466 are unreachable at \(cleanHost).")
        #else
        throw TVDeviceError.connectionFailed("TCP probing requires Network.framework on Apple platforms.")
        #endif
    }

    /// Parses a Samsung `/api/v2/` JSON payload into a `TVDevice`.
    static func parseSamsungDeviceInfo(data: Data, fallbackHost: String) throws -> TVDevice {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw TVDeviceError.protocolError("Samsung device info is not a JSON object.")
        }

        let deviceDict = root["device"] as? [String: Any]
        let typeString = (nonEmptyString(deviceDict?["type"]) ?? nonEmptyString(root["type"]) ?? "").lowercased()
        let modelName = nonEmptyString(deviceDict?["modelName"]) ?? nonEmptyString(deviceDict?["model"]) ?? nonEmptyString(root["modelName"])
        let osVersion = nonEmptyString(deviceDict?["OS"]) ?? nonEmptyString(root["OS"]) ?? nonEmptyString(root["version"])
        let rawMac = nonEmptyString(deviceDict?["wifiMac"])
            ?? nonEmptyString(deviceDict?["networkMac"])
            ?? nonEmptyString(deviceDict?["mac"])
        let macAddress = rawMac.flatMap { TVInputValidator.normalizeMacAddress($0) }
        let tokenAuthRaw = deviceDict?["TokenAuthSupport"] ?? root["TokenAuthSupport"]

        let looksLikeSamsungTV =
            typeString.contains("samsung")
            || typeString.contains("smarttv")
            || (osVersion?.lowercased().contains("tizen") == true)
            || tokenAuthRaw != nil
            || (deviceDict != nil && (modelName != nil || macAddress != nil))

        guard looksLikeSamsungTV else {
            throw TVDeviceError.protocolError("Host \(fallbackHost) did not identify as a Samsung Smart TV.")
        }

        let name = nonEmptyString(deviceDict?["name"])
            ?? nonEmptyString(root["name"])
            ?? "Samsung TV (\(fallbackHost))"

        let rawId = nonEmptyString(deviceDict?["id"]) ?? nonEmptyString(root["id"])
        let deviceId: String
        if let rawId {
            let cleanedId = rawId.hasPrefix("uuid:") ? String(rawId.dropFirst(5)) : rawId
            deviceId = cleanedId.isEmpty ? "samsung-\(fallbackHost)" : "samsung-\(cleanedId)"
        } else {
            deviceId = "samsung-\(fallbackHost)"
        }

        let usesTokenAuth = parseOptionalBool(tokenAuthRaw) ?? true
        let port = usesTokenAuth ? samsungSecurePort : samsungRestPort
        let resolvedHost: String
        if TVInputValidator.isValidIPv4(fallbackHost) {
            resolvedHost = fallbackHost
        } else if let reportedIP = nonEmptyString(deviceDict?["ip"]),
                  TVInputValidator.isValidHost(reportedIP),
                  reportedIP != "0.0.0.0",
                  reportedIP != "127.0.0.1" {
            resolvedHost = reportedIP
        } else {
            resolvedHost = fallbackHost
        }

        return TVDevice(
            id: deviceId,
            name: name,
            host: resolvedHost,
            port: port,
            platform: .samsungTizen,
            modelName: modelName,
            manufacturer: "Samsung",
            macAddress: macAddress,
            osVersion: osVersion,
            useSecureTransport: usesTokenAuth,
            isPaired: false,
            capabilities: .samsungDefault
        )
    }

    // MARK: - Private Helpers

    private func probeSamsungWithFallback(host: String) async throws -> TVDevice {
        do {
            return try await probeSamsung(host: host)
        } catch TVDeviceError.localNetworkDenied {
            throw TVDeviceError.localNetworkDenied
        } catch TVDeviceError.cancelled {
            throw TVDeviceError.cancelled
        } catch {
            if let secureFallback = try? await probeSamsungSecurePortOnly(host: host) {
                return secureFallback
            }
            if let tvError = error as? TVDeviceError {
                throw tvError
            }
            throw TVDeviceError.connectionFailed("No Samsung TV responded at \(host) (ports 8001/8002 unreachable).")
        }
    }

    private func probeSamsungSecurePortOnly(host: String) async throws -> TVDevice {
        #if canImport(Network)
        guard let port = UInt16(exactly: Self.samsungSecurePort) else {
            throw TVDeviceError.connectionFailed("Invalid Samsung port.")
        }
        try await Self.probeTCPPort(host: host, port: port, timeout: Self.tcpProbeTimeoutSeconds)
        return TVDevice(
            id: "samsung-\(host)",
            name: "Samsung TV (\(host))",
            host: host,
            port: Self.samsungSecurePort,
            platform: .samsungTizen,
            manufacturer: "Samsung",
            useSecureTransport: true,
            isPaired: false,
            capabilities: .samsungDefault
        )
        #else
        throw TVDeviceError.connectionFailed("TCP probing requires Network.framework on Apple platforms.")
        #endif
    }

    private func performRequest(_ request: URLRequest) async throws -> (Data, URLResponse) {
        do {
            #if canImport(FoundationNetworking)
            return try await performDataTask(request)
            #else
            return try await session.data(for: request)
            #endif
        } catch is CancellationError {
            throw TVDeviceError.cancelled
        } catch let urlError as URLError {
            switch urlError.code {
            case .timedOut:
                throw TVDeviceError.timeout
            case .cancelled:
                throw TVDeviceError.cancelled
            default:
                throw TVDeviceError.connectionFailed(urlError.localizedDescription)
            }
        } catch let tvError as TVDeviceError {
            throw tvError
        } catch {
            throw TVDeviceError.connectionFailed(error.localizedDescription)
        }
    }

    #if canImport(FoundationNetworking)
    private func performDataTask(_ request: URLRequest) async throws -> (Data, URLResponse) {
        let taskBox = DataTaskBox()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let task = session.dataTask(with: request) { data, response, error in
                    if let error {
                        continuation.resume(throwing: error)
                        return
                    }
                    guard let data, let response else {
                        continuation.resume(throwing: TVDeviceError.connectionFailed("Empty HTTP response."))
                        return
                    }
                    continuation.resume(returning: (data, response))
                }
                taskBox.setTask(task)
                task.resume()
            }
        } onCancel: {
            taskBox.cancel()
        }
    }

    private final class DataTaskBox: @unchecked Sendable {
        private let lock = NSLock()
        private var task: URLSessionDataTask?
        private var cancelled = false

        func setTask(_ task: URLSessionDataTask) {
            lock.lock()
            let shouldCancel = cancelled
            self.task = task
            lock.unlock()
            if shouldCancel {
                task.cancel()
            }
        }

        func cancel() {
            lock.lock()
            cancelled = true
            let current = task
            lock.unlock()
            current?.cancel()
        }
    }
    #endif

    private static func makeFallbackAndroidTV(host: String) -> TVDevice {
        TVDevice(
            id: "androidtv-\(host)",
            name: "Android TV (\(host))",
            host: host,
            port: Int(androidTVControlPort),
            platform: .androidTV,
            manufacturer: "Android TV",
            useSecureTransport: true,
            isPaired: false,
            capabilities: .androidTVDefault
        )
    }

    private static func formatHostForURL(_ host: String) -> String {
        if host.contains(":") && !host.hasPrefix("[") {
            return "[\(host)]"
        }
        return host
    }

    private static func nonEmptyString(_ value: Any?) -> String? {
        guard let string = value as? String else { return nil }
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func parseOptionalBool(_ value: Any?) -> Bool? {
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
            return intValue != 0
        }
        return nil
    }

    private func captureResult<T: Sendable>(_ operation: @Sendable () async throws -> T) async -> Result<T, Error> {
        do {
            return .success(try await operation())
        } catch {
            return .failure(error)
        }
    }

    private func isLocalNetworkDeniedError(_ result: Result<TVDevice, Error>) -> Bool {
        if case .failure(let error) = result, let tvError = error as? TVDeviceError {
            return tvError == .localNetworkDenied
        }
        return false
    }

    private func isCancelledError(_ result: Result<TVDevice, Error>) -> Bool {
        if case .failure(let error) = result {
            if let tvError = error as? TVDeviceError, tvError == .cancelled {
                return true
            }
            return error is CancellationError
        }
        return false
    }

    private func isTimeoutError(_ result: Result<TVDevice, Error>) -> Bool {
        if case .failure(let error) = result, let tvError = error as? TVDeviceError {
            return tvError == .timeout
        }
        return false
    }

    #if canImport(Network)
    private static func probeTCPPort(host: String, port: UInt16, timeout: TimeInterval) async throws {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            throw TVDeviceError.connectionFailed("Invalid TCP port \(port).")
        }

        let connection = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: .tcp)
        let queue = DispatchQueue(label: "com.universaltvremote.probe.\(host).\(port)")
        let stateBox = ProbeStateBox(connection: connection)

        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                let finish: @Sendable (Result<Void, Error>) -> Void = { result in
                    guard stateBox.tryFinish() else { return }
                    stateBox.cancelTimeout()
                    connection.cancel()
                    switch result {
                    case .success:
                        continuation.resume()
                    case .failure(let error):
                        continuation.resume(throwing: error)
                    }
                }

                let timeoutItem = DispatchWorkItem {
                    finish(.failure(TVDeviceError.timeout))
                }
                stateBox.setTimeout(timeoutItem)
                queue.asyncAfter(deadline: .now() + timeout, execute: timeoutItem)

                connection.stateUpdateHandler = { state in
                    switch state {
                    case .ready:
                        finish(.success(()))
                    case .waiting(let error):
                        if isNetworkPermissionDenied(error) {
                            finish(.failure(TVDeviceError.localNetworkDenied))
                        }
                    case .failed(let error):
                        if isNetworkPermissionDenied(error) {
                            finish(.failure(TVDeviceError.localNetworkDenied))
                        } else {
                            finish(.failure(TVDeviceError.connectionFailed(error.localizedDescription)))
                        }
                    case .cancelled:
                        finish(.failure(TVDeviceError.cancelled))
                    default:
                        break
                    }
                }

                if stateBox.isCancelled {
                    finish(.failure(TVDeviceError.cancelled))
                    return
                }

                connection.start(queue: queue)
            }
        } onCancel: {
            stateBox.markCancelled()
        }
    }

    private static func isNetworkPermissionDenied(_ error: NWError) -> Bool {
        switch error {
        case .posix(let code):
            return code == .EPERM || code == .EACCES
        case .dns(let code):
            return code == -65570
        default:
            return false
        }
    }

    private final class ProbeStateBox: @unchecked Sendable {
        private let lock = NSLock()
        private let connection: NWConnection
        private var finished = false
        private var cancelled = false
        private var timeoutItem: DispatchWorkItem?

        init(connection: NWConnection) {
            self.connection = connection
        }

        var isCancelled: Bool {
            lock.lock()
            defer { lock.unlock() }
            return cancelled
        }

        func setTimeout(_ item: DispatchWorkItem) {
            lock.lock()
            if finished || cancelled {
                lock.unlock()
                item.cancel()
                return
            }
            timeoutItem = item
            lock.unlock()
        }

        func cancelTimeout() {
            lock.lock()
            let item = timeoutItem
            timeoutItem = nil
            lock.unlock()
            item?.cancel()
        }

        func tryFinish() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            if finished { return false }
            finished = true
            return true
        }

        func markCancelled() {
            lock.lock()
            cancelled = true
            let item = timeoutItem
            timeoutItem = nil
            lock.unlock()
            item?.cancel()
            connection.cancel()
        }
    }
    #endif
}
