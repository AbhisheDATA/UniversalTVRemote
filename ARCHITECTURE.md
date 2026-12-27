# UniversalTVRemote — Architecture & Shared Contract

A native **iOS 16+ Swift / SwiftUI** universal TV remote app inspired by Mi Remote, with **zero third-party dependencies** (Apple system frameworks only: `SwiftUI`, `Foundation`, `Network`, `Security`, `CryptoKit`, `Combine`, `UIKit`).

## Supported TV Platforms
1. **Samsung Smart TV (Tizen OS, 2016+)**
   - Discovery: SSDP multicast (`239.255.255.250:1900`, `urn:samsung.com:device:RemoteControlReceiver:1`, `urn:dial-multiscreen-org:service:dial:1`, `urn:schemas-upnp-org:device:MediaRenderer:1`) + REST probe `GET http://<ip>:8001/api/v2/`.
   - Control: WebSocket `wss://<ip>:8002/api/v2/channels/samsung.remote.control?name=<base64>&token=<token>` (2018+) with automatic fallback to `ws://<ip>:8001/...` (2016–2017). Self-signed cert (`CN=SmartViewSDK`) handled with TOFU fingerprint pinning.
   - Power On: Wake-on-LAN UDP magic packet (port 9) using `wifiMac`.
2. **Android TV / Google TV** (Xiaomi Mi TV, Sony Bravia, TCL, Hisense, Philips, Chromecast with Google TV, Shield, etc.)
   - Discovery: Bonjour/mDNS `_androidtvremote2._tcp` (`NWBrowser`) + optional TLS probe on port `6467` to read CN/model/MAC.
   - Pairing: Android TV Remote Protocol v2 ("Polo") over TLS TCP port `6467` using a persistent self-signed RSA-2048 client certificate stored in Keychain. Length-varint-prefixed protobuf messages (`PairingRequest` -> `PairingOption` -> `PairingConfiguration` -> 6-hex-char code -> `PairingSecret` SHA-256 hash verification).
   - Control: TLS TCP port `6466`, varint-prefixed protobuf (`RemoteConfigure`, `RemoteSetActive`, `RemotePingRequest`/`RemotePingResponse`, `RemoteKeyInject`, `RemoteImeKeyInject`, `RemoteImeBatchEdit`, `RemoteImeShowRequest`, `RemoteSetVolumeLevel`, `RemoteStart`, `RemoteAppLinkLaunchRequest`).
3. **Demo Mode (`TVPlatform.demo`)**
   - Built-in virtual TV so Simulator users can explore every control, haptic, volume bar, keyboard sheet, and app launch without a physical TV on Wi-Fi.

## Folder Structure & Strict File Ownership (10 Subagents)
Root: `/home/antigravity/UniversalTVRemote/`

### Coordinator-owned (locked foundation)
- `ARCHITECTURE.md`
- `UniversalTVRemote/Models/TVModels.swift`
- `UniversalTVRemote/Models/TVProtocolClient.swift`
- `UniversalTVRemote/DesignSystem/Theme.swift`

### Agent 1 — Project Config, Resources, CI & Docs
- `project.yml` (XcodeGen spec targeting iOS 16.0, Swift 5.9)
- `Package.swift` (pure Foundation core library for optional headless unit testing on Linux/macOS)
- `UniversalTVRemote/Resources/Info.plist` (includes `NSLocalNetworkUsageDescription`, `NSBonjourServices` for `_androidtvremote2._tcp` and `_googlecast._tcp`, `NSAppTransportSecurity` local networking)
- `UniversalTVRemote/Resources/Assets.xcassets/Contents.json`
- `UniversalTVRemote/Resources/Assets.xcassets/AppIcon.appiconset/Contents.json`
- `UniversalTVRemote/Resources/Assets.xcassets/AccentColor.colorset/Contents.json`
- `.github/workflows/ios-build.yml`
- `README.md`

### Agent 2 — Discovery & Wake-on-LAN
- `UniversalTVRemote/Services/Discovery/SSDPDiscoveryService.swift`
- `UniversalTVRemote/Services/Discovery/MDNSDiscoveryService.swift`
- `UniversalTVRemote/Services/Discovery/TVDiscoveryCoordinator.swift`
- `UniversalTVRemote/Services/Network/WakeOnLANService.swift`
- `UniversalTVRemote/Services/Network/ManualIPProbeService.swift`

### Agent 3 — Samsung Tizen Smart View Client
- `UniversalTVRemote/Services/Samsung/SamsungKeyMap.swift`
- `UniversalTVRemote/Services/Samsung/SamsungDeviceInfoParser.swift`
- `UniversalTVRemote/Services/Samsung/SamsungTrustDelegate.swift`
- `UniversalTVRemote/Services/Samsung/SamsungWebSocketClient.swift`

### Agent 4 — Android TV v2 Crypto, Cert & Protobuf Codec
- `UniversalTVRemote/Services/AndroidTV/ProtobufCodec.swift`
- `UniversalTVRemote/Services/AndroidTV/AndroidTVMessages.swift`
- `UniversalTVRemote/Services/AndroidTV/AndroidTVKeyMap.swift`
- `UniversalTVRemote/Services/AndroidTV/ASN1DERBuilder.swift`
- `UniversalTVRemote/Services/AndroidTV/ClientIdentityManager.swift`

### Agent 5 — Android TV v2 Pairing & Remote Client
- `UniversalTVRemote/Services/AndroidTV/AndroidTVCertParser.swift`
- `UniversalTVRemote/Services/AndroidTV/AndroidTVTLSConnection.swift`
- `UniversalTVRemote/Services/AndroidTV/AndroidTVPairingClient.swift`
- `UniversalTVRemote/Services/AndroidTV/AndroidTVRemoteClient.swift`

### Agent 6 — Storage, Keychain, Haptics & Session Manager
- `UniversalTVRemote/Services/Storage/KeychainStore.swift`
- `UniversalTVRemote/Services/Storage/DeviceRepository.swift`
- `UniversalTVRemote/Services/Haptics/HapticManager.swift`
- `UniversalTVRemote/Services/Session/DemoTVClient.swift`
- `UniversalTVRemote/Services/Session/TVSessionManager.swift`

### Agent 7 — Main Remote UI (Mi-Remote Ergonomic Layout)
- `UniversalTVRemote/Features/Remote/RemoteViewModel.swift`
- `UniversalTVRemote/Features/Remote/RemoteMainView.swift`
- `UniversalTVRemote/Features/Remote/Components/TopControlBarView.swift`
- `UniversalTVRemote/Features/Remote/Components/DPadView.swift`
- `UniversalTVRemote/Features/Remote/Components/VolumeChannelRockersView.swift`
- `UniversalTVRemote/Features/Remote/Components/PlaybackStripView.swift`
- `UniversalTVRemote/Features/Remote/Components/QuickActionGridView.swift`

### Agent 8 — Trackpad, Numpad, Apps & Keyboard UI
- `UniversalTVRemote/Features/Trackpad/TrackpadView.swift`
- `UniversalTVRemote/Features/Numpad/NumpadView.swift`
- `UniversalTVRemote/Features/Apps/AppCatalog.swift`
- `UniversalTVRemote/Features/Apps/AppsLauncherView.swift`
- `UniversalTVRemote/Features/Keyboard/TVKeyboardSheet.swift`
- `UniversalTVRemote/Features/Remote/Components/ColorKeysBar.swift`

### Agent 9 — App Entry, Navigation, Devices, Pairing & Settings UI
- `UniversalTVRemote/App/AppContainer.swift`
- `UniversalTVRemote/App/RootTabView.swift`
- `UniversalTVRemote/App/UniversalTVRemoteApp.swift`
- `UniversalTVRemote/Features/Devices/DeviceListViewModel.swift`
- `UniversalTVRemote/Features/Devices/DeviceListView.swift`
- `UniversalTVRemote/Features/Devices/ManualAddTVSheet.swift`
- `UniversalTVRemote/Features/Pairing/PairingSheetView.swift`
- `UniversalTVRemote/Features/Settings/SettingsView.swift`
- `UniversalTVRemote/Features/Onboarding/LocalNetworkGuideView.swift`

### Agent 10 — Unit Tests & Static Verification
- `Tests/UniversalTVRemoteTests/ProtobufCodecTests.swift`
- `Tests/UniversalTVRemoteTests/AndroidTVMessagesTests.swift`
- `Tests/UniversalTVRemoteTests/SamsungProtocolTests.swift`
- `Tests/UniversalTVRemoteTests/DeviceInfoParserTests.swift`
- `Tests/UniversalTVRemoteTests/KeyMapTests.swift`
- `Tests/UniversalTVRemoteTests/WakeOnLANTests.swift`
- `Tests/UniversalTVRemoteTests/SessionAndRepositoryTests.swift`
- `scripts/verify_project.py`

## Coding Standards
- Target **iOS 16.0+**, **Swift 5.9** (do NOT use iOS 17+ `@Observable`; use `ObservableObject`, `@Published`, `@StateObject`, `@ObservedObject`, `@EnvironmentObject` so iOS 16 builds cleanly!).
- Use `NavigationStack` (iOS 16+), never deprecated `NavigationView`.
- Never force-unwrap (`!`) in networking, parsing, crypto, or UI code.
- Make all model types `Sendable`, `Equatable`, and `Codable` where appropriate.
- Pure-Foundation files (Models, ProtobufCodec, AndroidTVMessages, SamsungKeyMap, SamsungDeviceInfoParser, AndroidTVKeyMap, WakeOnLAN packet builder, etc.) should guard UIKit/SwiftUI/Network imports properly if needed or only import `Foundation` so unit tests stay super clean.
- Always conform exactly to the type names and signatures in `Models/TVModels.swift`, `Models/TVProtocolClient.swift`, and `DesignSystem/Theme.swift`.
