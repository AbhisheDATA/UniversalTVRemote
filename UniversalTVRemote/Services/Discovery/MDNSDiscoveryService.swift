import Foundation
#if canImport(Network)
import Network
#endif

/// Discovers Android TV / Google TV devices over Bonjour/mDNS (`_androidtvremote2._tcp`)
/// and enriches friendly names and model info from `_googlecast._tcp` TXT records.
public final class MDNSDiscoveryService: @unchecked Sendable {
    public static let androidTVServiceType = "_androidtvremote2._tcp"
    public static let googleCastServiceType = "_googlecast._tcp"

    public let discoveredDevices: AsyncStream<TVDevice>

    public var onPermissionDenied: (@Sendable () -> Void)? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _onPermissionDenied
        }
        set {
            lock.lock()
            _onPermissionDenied = newValue
            lock.unlock()
        }
    }

    public var isLocalNetworkDenied: Bool {
        lock.lock()
        defer { lock.unlock() }
        return _isLocalNetworkDenied
    }

    private let continuation: AsyncStream<TVDevice>.Continuation?
    private let queue = DispatchQueue(label: "com.universaltvremote.mdns", qos: .userInitiated)
    private let lock = NSLock()

    private var isScanning = false
    private var scanGeneration: UInt64 = 0
    private var _isLocalNetworkDenied = false
    private var _onPermissionDenied: (@Sendable () -> Void)?

    private var androidEntriesByKey: [String: AndroidServiceEntry] = [:]
    private var castInfoByHost: [String: CastMetadata] = [:]
    private var castInfoByNormalizedName: [String: CastMetadata] = [:]
    private var resolvingKeys: Set<String> = []

    #if canImport(Network)
    private var androidBrowser: NWBrowser?
    private var castBrowser: NWBrowser?
    private var activeConnections: [UUID: NWConnection] = [:]
    #endif

    private struct AndroidServiceEntry: Sendable {
        let key: String
        let serviceName: String
        var friendlyName: String?
        var modelName: String?
        var macAddress: String?
        var resolvedHost: String?
    }

    private struct CastMetadata: Sendable {
        let friendlyName: String?
        let modelName: String?
        let identifier: String?
    }

    public init() {
        var captured: AsyncStream<TVDevice>.Continuation?
        self.discoveredDevices = AsyncStream<TVDevice> { continuation in
            captured = continuation
        }
        self.continuation = captured
    }

    deinit {
        stopScanning()
        continuation?.finish()
    }

    /// Starts browsing `_androidtvremote2._tcp` and `_googlecast._tcp` via `NWBrowser`.
    public func startScanning() {
        stopScanning()

        #if canImport(Network)
        let generation: UInt64
        lock.lock()
        scanGeneration &+= 1
        generation = scanGeneration
        isScanning = true
        _isLocalNetworkDenied = false
        androidEntriesByKey.removeAll()
        castInfoByHost.removeAll()
        castInfoByNormalizedName.removeAll()
        resolvingKeys.removeAll()
        lock.unlock()

        let androidParams = NWParameters.tcp
        androidParams.includePeerToPeer = true
        let remoteBrowser = NWBrowser(
            for: .bonjourWithTXTRecord(type: Self.androidTVServiceType, domain: nil),
            using: androidParams
        )

        let castParams = NWParameters.tcp
        castParams.includePeerToPeer = true
        let secondaryBrowser = NWBrowser(
            for: .bonjourWithTXTRecord(type: Self.googleCastServiceType, domain: nil),
            using: castParams
        )

        remoteBrowser.stateUpdateHandler = { [weak self] state in
            self?.handleBrowserState(state, generation: generation)
        }
        secondaryBrowser.stateUpdateHandler = { [weak self] state in
            self?.handleBrowserState(state, generation: generation)
        }

        remoteBrowser.browseResultsChangedHandler = { [weak self] _, changes in
            self?.handleAndroidBrowserChanges(changes, generation: generation)
        }
        secondaryBrowser.browseResultsChangedHandler = { [weak self] _, changes in
            self?.handleCastBrowserChanges(changes, generation: generation)
        }

        lock.lock()
        guard scanGeneration == generation && isScanning else {
            lock.unlock()
            return
        }
        androidBrowser = remoteBrowser
        castBrowser = secondaryBrowser
        lock.unlock()

        remoteBrowser.start(queue: queue)
        secondaryBrowser.start(queue: queue)
        #endif
    }

    /// Stops active Bonjour browsers and cancels any in-flight endpoint resolutions.
    public func stopScanning() {
        #if canImport(Network)
        let browsersToCancel: [NWBrowser]
        let connectionsToCancel: [NWConnection]

        lock.lock()
        isScanning = false
        scanGeneration &+= 1
        browsersToCancel = [androidBrowser, castBrowser].compactMap { $0 }
        androidBrowser = nil
        castBrowser = nil
        connectionsToCancel = Array(activeConnections.values)
        activeConnections.removeAll()
        resolvingKeys.removeAll()
        lock.unlock()

        for browser in browsersToCancel {
            browser.cancel()
        }
        for connection in connectionsToCancel {
            connection.cancel()
        }
        #else
        lock.lock()
        isScanning = false
        scanGeneration &+= 1
        lock.unlock()
        #endif
    }

    // MARK: - Pure Helpers

    /// Strips brackets and interface scope suffixes (such as `%en0`) from a resolved host string.
    public static func cleanHostString(_ raw: String) -> String {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("[") && cleaned.hasSuffix("]") && cleaned.count >= 2 {
            cleaned.removeFirst()
            cleaned.removeLast()
        }
        if let scopeIndex = cleaned.firstIndex(of: "%") {
            cleaned = String(cleaned[..<scopeIndex])
        }
        return cleaned
    }

    /// Infers a likely Android TV / Google TV brand name from the service name or model string.
    public static func inferManufacturer(name: String, model: String?) -> String {
        let combined = "\(name) \(model ?? "")".lowercased()
        if combined.contains("sony") || combined.contains("bravia") {
            return "Sony"
        }
        if combined.contains("xiaomi") || combined.contains("mi box") || combined.contains("mibox")
            || combined.contains("mi tv") || combined.contains("mitv") || combined.contains("redmi") {
            return "Xiaomi"
        }
        if combined.contains("tcl") {
            return "TCL"
        }
        if combined.contains("hisense") {
            return "Hisense"
        }
        if combined.contains("philips") {
            return "Philips"
        }
        if combined.contains("shield") || combined.contains("nvidia") {
            return "NVIDIA"
        }
        if combined.contains("chromecast") || combined.contains("google") {
            return "Google"
        }
        if combined.contains("onn") {
            return "onn."
        }
        if combined.contains("toshiba") {
            return "Toshiba"
        }
        if combined.contains("panasonic") {
            return "Panasonic"
        }
        if combined.contains("sharp") {
            return "Sharp"
        }
        if combined.contains("oneplus") {
            return "OnePlus"
        }
        if combined.contains("realme") {
            return "Realme"
        }
        return "Android TV"
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    // MARK: - Network.framework Handlers

    #if canImport(Network)
    private func handleBrowserState(_ state: NWBrowser.State, generation: UInt64) {
        switch state {
        case .waiting(let error), .failed(let error):
            if Self.isLocalNetworkDenied(error) {
                handlePermissionDenied(generation: generation)
            }
        default:
            break
        }
    }

    private func handleAndroidBrowserChanges(_ changes: Set<NWBrowser.Result.Change>, generation: UInt64) {
        guard isGenerationActive(generation) else { return }

        for change in changes {
            let result: NWBrowser.Result
            switch change {
            case .added(let added):
                result = added
            case .changed(old: _, new: let updated, flags: _):
                result = updated
            case .removed, .identical:
                continue
            @unknown default:
                continue
            }

            guard case .service(let serviceName, let type, let domain, _) = result.endpoint else {
                continue
            }

            let txtDict: [String: String]
            if case .bonjour(let txtRecord) = result.metadata {
                txtDict = txtRecord.dictionary
            } else {
                txtDict = [:]
            }

            let key = "\(type)|\(domain)|\(serviceName)"
            let mac = Self.nonEmpty(txtDict["bt"]).flatMap { TVInputValidator.normalizeMacAddress($0) }
            let friendlyName = Self.nonEmpty(txtDict["fn"])
            let modelName = Self.nonEmpty(txtDict["md"])

            var resolvedToEmit: AndroidServiceEntry?
            var needsResolve = false

            lock.lock()
            guard scanGeneration == generation && isScanning else {
                lock.unlock()
                return
            }
            var entry = androidEntriesByKey[key] ?? AndroidServiceEntry(
                key: key,
                serviceName: serviceName.trimmingCharacters(in: .whitespacesAndNewlines),
                friendlyName: nil,
                modelName: nil,
                macAddress: nil,
                resolvedHost: nil
            )
            if let friendlyName { entry.friendlyName = friendlyName }
            if let modelName { entry.modelName = modelName }
            if let mac { entry.macAddress = mac }
            androidEntriesByKey[key] = entry

            if entry.resolvedHost != nil {
                resolvedToEmit = entry
            } else if !resolvingKeys.contains(key) {
                resolvingKeys.insert(key)
                needsResolve = true
            }
            lock.unlock()

            if let resolvedToEmit {
                emitAndroidDevice(from: resolvedToEmit, generation: generation)
            } else if needsResolve {
                resolveEndpoint(result.endpoint, preferIPv4: true, allowFallback: true, generation: generation) { [weak self] host in
                    self?.finishAndroidResolution(key: key, host: host, generation: generation)
                }
            }
        }
    }

    private func handleCastBrowserChanges(_ changes: Set<NWBrowser.Result.Change>, generation: UInt64) {
        guard isGenerationActive(generation) else { return }

        for change in changes {
            let result: NWBrowser.Result
            switch change {
            case .added(let added):
                result = added
            case .changed(old: _, new: let updated, flags: _):
                result = updated
            case .removed, .identical:
                continue
            @unknown default:
                continue
            }

            guard case .service(let serviceName, let type, let domain, _) = result.endpoint else {
                continue
            }

            let txtDict: [String: String]
            if case .bonjour(let txtRecord) = result.metadata {
                txtDict = txtRecord.dictionary
            } else {
                txtDict = [:]
            }

            let friendlyName = Self.nonEmpty(txtDict["fn"])
            let modelName = Self.nonEmpty(txtDict["md"])
            let identifier = Self.nonEmpty(txtDict["id"])
            guard friendlyName != nil || modelName != nil else { continue }

            let metadata = CastMetadata(friendlyName: friendlyName, modelName: modelName, identifier: identifier)
            let castKey = "cast|\(type)|\(domain)|\(serviceName)"
            var matchingEntriesToReemit: [AndroidServiceEntry] = []
            var needsResolve = false

            lock.lock()
            guard scanGeneration == generation && isScanning else {
                lock.unlock()
                return
            }

            let normalizedServiceKey = serviceName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !normalizedServiceKey.isEmpty {
                castInfoByNormalizedName[normalizedServiceKey] = metadata
            }
            if let fnKey = friendlyName?.lowercased(), !fnKey.isEmpty {
                castInfoByNormalizedName[fnKey] = metadata
            }

            // Immediately re-emit any already-resolved Android TV matching by name.
            for entry in androidEntriesByKey.values where entry.resolvedHost != nil {
                let entryName = (entry.friendlyName ?? entry.serviceName).lowercased()
                if entryName == normalizedServiceKey || entryName == friendlyName?.lowercased() {
                    matchingEntriesToReemit.append(entry)
                }
            }

            if !resolvingKeys.contains(castKey) {
                resolvingKeys.insert(castKey)
                needsResolve = true
            }
            lock.unlock()

            for entry in matchingEntriesToReemit {
                emitAndroidDevice(from: entry, generation: generation)
            }

            if needsResolve {
                resolveEndpoint(result.endpoint, preferIPv4: true, allowFallback: false, generation: generation) { [weak self] host in
                    self?.finishCastResolution(castKey: castKey, host: host, metadata: metadata, generation: generation)
                }
            }
        }
    }

    private func finishAndroidResolution(key: String, host: String?, generation: UInt64) {
        var entryToEmit: AndroidServiceEntry?

        lock.lock()
        resolvingKeys.remove(key)
        guard scanGeneration == generation && isScanning else {
            lock.unlock()
            return
        }
        if let host, var entry = androidEntriesByKey[key] {
            entry.resolvedHost = host
            androidEntriesByKey[key] = entry
            entryToEmit = entry
        }
        lock.unlock()

        if let entryToEmit {
            emitAndroidDevice(from: entryToEmit, generation: generation)
        }
    }

    private func finishCastResolution(castKey: String, host: String?, metadata: CastMetadata, generation: UInt64) {
        var matchingEntriesToReemit: [AndroidServiceEntry] = []

        lock.lock()
        resolvingKeys.remove(castKey)
        guard scanGeneration == generation && isScanning else {
            lock.unlock()
            return
        }
        if let host {
            castInfoByHost[host.lowercased()] = metadata
            matchingEntriesToReemit = androidEntriesByKey.values.filter {
                $0.resolvedHost?.lowercased() == host.lowercased()
            }
        }
        lock.unlock()

        for entry in matchingEntriesToReemit {
            emitAndroidDevice(from: entry, generation: generation)
        }
    }

    private func emitAndroidDevice(from entry: AndroidServiceEntry, generation: UInt64) {
        guard let host = entry.resolvedHost else { return }

        let castInfo: CastMetadata?
        lock.lock()
        guard scanGeneration == generation && isScanning else {
            lock.unlock()
            return
        }
        let lookupName = (entry.friendlyName ?? entry.serviceName).lowercased()
        castInfo = castInfoByHost[host.lowercased()] ?? castInfoByNormalizedName[lookupName]
        lock.unlock()

        let displayName = castInfo?.friendlyName
            ?? entry.friendlyName
            ?? Self.nonEmpty(entry.serviceName)
            ?? "Android TV (\(host))"
        let modelName = castInfo?.modelName ?? entry.modelName
        let manufacturer = Self.inferManufacturer(name: displayName, model: modelName)
        let idSuffix = entry.macAddress ?? host

        let device = TVDevice(
            id: "androidtv-\(idSuffix)",
            name: displayName,
            host: host,
            port: TVPlatform.androidTV.defaultPort,
            platform: .androidTV,
            modelName: modelName,
            manufacturer: manufacturer,
            macAddress: entry.macAddress,
            useSecureTransport: true,
            isPaired: false,
            capabilities: .androidTVDefault
        )
        continuation?.yield(device)
    }

    private func resolveEndpoint(
        _ endpoint: NWEndpoint,
        preferIPv4: Bool,
        allowFallback: Bool,
        generation: UInt64,
        completion: @escaping @Sendable (String?) -> Void
    ) {
        guard isGenerationActive(generation) else {
            completion(nil)
            return
        }

        let parameters = NWParameters.tcp
        if preferIPv4, let ipOptions = parameters.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options {
            ipOptions.version = .v4
        }

        let connection = NWConnection(to: endpoint, using: parameters)
        let connectionId = UUID()
        let finishBox = ResolutionBox()

        lock.lock()
        guard scanGeneration == generation && isScanning else {
            lock.unlock()
            completion(nil)
            return
        }
        activeConnections[connectionId] = connection
        lock.unlock()

        let finalize: @Sendable (String?, Bool) -> Void = { [weak self] resolvedHost, shouldRetryDefault in
            guard finishBox.tryFinish() else { return }
            finishBox.cancelTimeout()
            self?.removeConnection(id: connectionId)
            connection.cancel()

            if let resolvedHost {
                completion(resolvedHost)
            } else if shouldRetryDefault && allowFallback && self?.isGenerationActive(generation) == true {
                self?.resolveEndpoint(
                    endpoint,
                    preferIPv4: false,
                    allowFallback: false,
                    generation: generation,
                    completion: completion
                )
            } else {
                completion(nil)
            }
        }

        let timeoutItem = DispatchWorkItem {
            finalize(nil, false)
        }
        finishBox.setTimeout(timeoutItem)
        queue.asyncAfter(deadline: .now() + 3.0, execute: timeoutItem)

        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .ready:
                let host = Self.extractHost(from: connection.currentPath?.remoteEndpoint)
                finalize(host, host == nil && preferIPv4)
            case .waiting(let error):
                if Self.isLocalNetworkDenied(error) {
                    self?.handlePermissionDenied(generation: generation)
                    finalize(nil, false)
                }
            case .failed(let error):
                if Self.isLocalNetworkDenied(error) {
                    self?.handlePermissionDenied(generation: generation)
                    finalize(nil, false)
                } else {
                    finalize(nil, preferIPv4)
                }
            case .cancelled:
                finalize(nil, false)
            default:
                break
            }
        }

        connection.start(queue: queue)
    }

    private func removeConnection(id: UUID) {
        lock.lock()
        activeConnections.removeValue(forKey: id)
        lock.unlock()
    }

    private func handlePermissionDenied(generation: UInt64) {
        let callback: (@Sendable () -> Void)?
        let browsersToCancel: [NWBrowser]
        let connectionsToCancel: [NWConnection]

        lock.lock()
        guard scanGeneration == generation else {
            lock.unlock()
            return
        }
        _isLocalNetworkDenied = true
        isScanning = false
        scanGeneration &+= 1
        browsersToCancel = [androidBrowser, castBrowser].compactMap { $0 }
        androidBrowser = nil
        castBrowser = nil
        connectionsToCancel = Array(activeConnections.values)
        activeConnections.removeAll()
        resolvingKeys.removeAll()
        callback = _onPermissionDenied
        lock.unlock()

        for browser in browsersToCancel {
            browser.cancel()
        }
        for connection in connectionsToCancel {
            connection.cancel()
        }
        callback?()
    }

    private static func extractHost(from endpoint: NWEndpoint?) -> String? {
        guard case .hostPort(let nwHost, _) = endpoint else {
            return nil
        }

        let raw: String
        switch nwHost {
        case .ipv4(let ipv4):
            raw = "\(ipv4)"
        case .ipv6(let ipv6):
            raw = "\(ipv6)"
        case .name(let name, _):
            raw = name
        @unknown default:
            return nil
        }

        let cleaned = cleanHostString(raw)
        return TVInputValidator.isValidHost(cleaned) ? cleaned : nil
    }

    private static func isLocalNetworkDenied(_ error: NWError) -> Bool {
        switch error {
        case .posix(let code):
            return code == .EPERM || code == .EACCES
        case .dns(let code):
            return code == -65570
        default:
            return false
        }
    }

    private final class ResolutionBox: @unchecked Sendable {
        private let lock = NSLock()
        private var finished = false
        private var timeoutItem: DispatchWorkItem?

        func setTimeout(_ item: DispatchWorkItem) {
            lock.lock()
            if finished {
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
    }
    #endif

    private func isGenerationActive(_ generation: UInt64) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return isScanning && scanGeneration == generation
    }
}
