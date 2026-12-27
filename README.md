# UniversalTVRemote

A native **iOS 16+ Swift 5.9 / SwiftUI** universal TV remote app inspired by Mi Remote, built with **zero third-party dependencies** (Apple system frameworks only: `SwiftUI`, `Foundation`, `Network`, `Security`, `CryptoKit`, `Combine`, `UIKit`).

---

## Supported TV Protocols

### 1. Samsung Smart TV (Tizen OS, 2016+)
- **Discovery**: SSDP multicast (`239.255.255.250:1900`) searching `RemoteControlReceiver`, `DIAL`, and `MediaRenderer` targets, followed by a REST probe at `GET http://<ip>:8001/api/v2/`.
- **Control**: Smart View WebSocket API over TLS on `wss://<ip>:8002/api/v2/channels/samsung.remote.control` (2018+ models), with automatic fallback to `ws://<ip>:8001/...` (2016–2017 models).
- **Certificate Trust**: Self-signed `SmartViewSDK` certificates use Trust-On-First-Use (TOFU) SHA-256 fingerprint pinning stored in Keychain.
- **Power On**: Wake-on-LAN UDP magic packet (port 9) using the TV's `wifiMac` address.

### 2. Android TV / Google TV
Works with Xiaomi Mi TV, Sony Bravia, TCL, Hisense, Philips, Chromecast with Google TV, NVIDIA Shield, and other Android TV OS devices.
- **Discovery**: Bonjour / mDNS browsing for `_androidtvremote2._tcp` (`NWBrowser`) plus optional TLS probe on port `6467` for certificate metadata.
- **Pairing**: Android TV Remote Protocol v2 ("Polo") over TLS TCP port `6467` using a persistent self-signed RSA-2048 client certificate stored in Keychain and varint-prefixed protobuf messages.
- **Control**: TLS TCP port `6466` with varint-prefixed protobuf (`RemoteKeyInject`, IME text input, live volume state, app link launches, and keep-alive pings).

### 3. Demo TV Mode (`TVPlatform.demo`)
A built-in virtual OLED TV (`Living Room TV (Demo)`) lets you test every control, haptic cue, volume bar, trackpad gesture, keyboard sheet, and streaming app shortcut right in the iOS Simulator with no physical TV required.

---

## Requirements & Build Environment

> **Important:** Full iOS builds, code signing, Simulator runs, and device installation **must be run on macOS with Xcode 15+** (or via the included GitHub Actions macOS runner workflow in `.github/workflows/ios-build.yml`). Xcode / `swiftc` for iOS cannot run natively on Linux.

- **macOS** 13.5+ with **Xcode 15.0+** (Swift 5.9, iOS 16.0+ SDK)
- **[XcodeGen](https://github.com/yonaskolb/XcodeGen)** (`brew install xcodegen`)
- iOS 16.0+ device or Simulator (physical device on the same Wi-Fi network required to control real TVs)

---

## Setup on macOS (XcodeGen + Xcode)

```bash
# 1. Install XcodeGen if not already installed
brew install xcodegen

# 2. Generate UniversalTVRemote.xcodeproj from project.yml
cd UniversalTVRemote
xcodegen generate

# 3. Open in Xcode
open UniversalTVRemote.xcodeproj
```

To run on a physical iPhone or iPad:
1. Select the **UniversalTVRemote** target in Xcode → **Signing & Capabilities**.
2. Choose your Apple Developer Team (or personal team) and optionally adjust the bundle identifier (`com.universaltv.remote`).
3. Select your connected iPhone/iPad and click **Run** (`⌘R`).
4. Accept the **Local Network** permission prompt on first launch so SSDP and Bonjour discovery can reach your TVs.

### Command-line Build & Test (unsigned, Simulator)

```bash
xcodebuild test \
  -project UniversalTVRemote.xcodeproj \
  -scheme UniversalTVRemote \
  -destination 'platform=iOS Simulator,name=iPhone 15' \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO
```

### Optional Pure-Foundation Core Package

`Package.swift` exposes `UniversalTVRemoteCore` (models, key maps, Samsung device info parser, Android TV protobuf codec/messages, and Wake-on-LAN packet builder) with zero UIKit/SwiftUI/Network dependencies so core logic can be compiled or tested headlessly on macOS or Linux via `swift test`. App-level session/storage tests (`SessionAndRepositoryTests.swift`) run inside the Xcode `UniversalTVRemoteTests` target.

---

## First-Time TV Pairing

Make sure your iPhone/iPad and TV are connected to the **same local Wi-Fi network** (no client isolation / guest VLAN).

### Samsung Smart TV (Tizen)
1. Turn the TV on and open **TV Remote** → **Devices**.
2. Select your discovered Samsung TV (or add it manually via **Add TV by IP**).
3. On the TV screen, choose **Allow** when the connection prompt appears for **iPhone TV Remote** (or your configured client name in Settings).
4. Once approved, the session token is saved securely in Keychain so subsequent connections reconnect automatically without prompting again.
   - *Tip:* If you previously selected **Deny**, go to **Settings → General → External Device Manager → Device Connection Manager → Device List** on the Samsung TV and remove the blocked entry.

### Android TV / Google TV / Xiaomi Mi TV
1. Turn the TV on and ensure **Android TV Remote Service** is enabled (default on modern Android TV / Google TV devices).
2. Open **TV Remote** → **Devices** and select your TV (or enter its IP via **Add TV by IP**).
3. A **6-character hexadecimal pairing code** (e.g. `A1B2C3`) will appear on your TV screen.
4. Enter the 6-character code in the app's pairing sheet and tap **Pair**.
5. After SHA-256 verification succeeds, the client identity certificate and trust state persist in Keychain for instant future reconnects.

---

## Wake-on-LAN (Power On from Standby)

- Sending **Power On** transmits a Wake-on-LAN UDP magic packet (port `9`) constructed from the TV's saved MAC address (`wifiMac` is captured automatically from Samsung's REST info endpoint when available, or can be entered manually when adding a TV).
- Ensure **Power On with Mobile / Wake on Wireless LAN / Networked Standby** is enabled in your TV's power or network settings.
- Some TVs disable Wi-Fi radios in deep standby and only respond to Wake-on-LAN over Ethernet.

---

## Architecture Overview

```text
UniversalTVRemote/
├── project.yml                         # XcodeGen spec (iOS 16.0, Swift 5.9, zero external deps)
├── Package.swift                       # Optional pure-Foundation SwiftPM core library
├── .github/workflows/ios-build.yml     # macOS CI workflow (XcodeGen + unsigned xcodebuild build & test)
├── UniversalTVRemote/
│   ├── App/                            # App entry point, DI container, root tab navigation
│   ├── DesignSystem/                   # Theme tokens (#FF6900 Mi-inspired dark palette, tactile button styles)
│   ├── Models/                         # Sendable domain models, TVProtocolClient & validator contracts
│   ├── Resources/                      # Info.plist (local network & Bonjour), Assets.xcassets
│   ├── Services/
│   │   ├── Discovery/                  # SSDP (Samsung), Bonjour mDNS (Android TV), discovery coordinator
│   │   ├── Network/                    # Wake-on-LAN UDP service & manual IP prober
│   │   ├── Samsung/                    # Tizen key map, device info parser, TOFU trust delegate, WebSocket client
│   │   ├── AndroidTV/                  # Protobuf codec, Polo/Remote v2 messages, RSA-2048 cert & TLS clients
│   │   ├── Storage/                    # Keychain store & device/preferences repository
│   │   ├── Haptics/                    # UIKit tactile feedback manager
│   │   └── Session/                    # Virtual DemoTVClient & active TVSessionManager
│   └── Features/
│       ├── Remote/                     # Mi-Remote layout (top bar, D-pad, volume/channel rockers, playback, grid)
│       ├── Trackpad/                   # Swipe/tap touchpad surface
│       ├── Numpad/                     # Channel digit pad
│       ├── Apps/                       # Streaming app launcher catalog & view
│       ├── Keyboard/                   # Text input sheet (IME / remote typing)
│       ├── Devices/                    # Discovered/saved TVs & manual IP entry
│       ├── Pairing/                    # 6-char hex PIN pairing sheet & TV approval guidance
│       ├── Settings/                   # Haptics, auto-reconnect, client name, accent color, demo toggle
│       └── Onboarding/                 # Local Network permission guide
└── Tests/UniversalTVRemoteTests/       # Unit tests for codec, messages, parsers, key maps, WoL, and sessions
```

### Design & Compatibility Standards
- **iOS 16.0+ / Swift 5.9**: Uses `ObservableObject` / `@Published` / `@StateObject` / `@EnvironmentObject` and `NavigationStack` (no iOS 17-only APIs).
- **Zero External Dependencies**: Pure Apple frameworks throughout.
- **Privacy & ATS**: `NSAllowsLocalNetworking` is enabled strictly for local LAN discovery and control, with `NSAllowsArbitraryLoadsInWebContent` set to `false`. Bonjour services declared: `_androidtvremote2._tcp`, `_googlecast._tcp`, `_http._tcp`.
