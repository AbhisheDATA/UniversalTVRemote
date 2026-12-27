// swift-tools-version: 5.9
//
// UniversalTVRemoteCore exposes the pure-Foundation protocol layer (models,
// key maps, Samsung device info parser, Android TV protobuf codec/messages, and
// Wake-on-LAN packet builder) for optional headless unit testing via SwiftPM.
//
// Platform Notes:
// - Linux / headless macOS (`swift build` / `swift test`):
//   Builds only `UniversalTVRemoteCore` using Apple Foundation / swift-corelibs-foundation.
//   Apple-only frameworks (SwiftUI, UIKit, Combine, Network, Security, CryptoKit) are
//   intentionally excluded from this package.
// - iOS 16+ full app build (`UniversalTVRemote` + `UniversalTVRemoteTests`):
//   Generate `UniversalTVRemote.xcodeproj` with XcodeGen (`xcodegen generate`) using
//   `project.yml` on macOS with Xcode 15+.
//   Note: `Tests/UniversalTVRemoteTests/SessionAndRepositoryTests.swift` exercises app-level
//   session/storage types and runs inside the full Xcode `UniversalTVRemoteTests` target.

import PackageDescription

let package = Package(
    name: "UniversalTVRemoteCore",
    platforms: [
        .iOS(.v16),
        .macOS(.v13)
    ],
    products: [
        .library(
            name: "UniversalTVRemoteCore",
            targets: ["UniversalTVRemoteCore"]
        )
    ],
    targets: [
        .target(
            name: "UniversalTVRemoteCore",
            path: "UniversalTVRemote",
            exclude: [
                "App",
                "DesignSystem",
                "Features",
                "Resources",
                "Services/Discovery",
                "Services/Haptics",
                "Services/Session",
                "Services/Storage",
                "Services/Network/ManualIPProbeService.swift",
                "Services/Samsung/SamsungTrustDelegate.swift",
                "Services/Samsung/SamsungWebSocketClient.swift",
                "Services/AndroidTV/ASN1DERBuilder.swift",
                "Services/AndroidTV/ClientIdentityManager.swift",
                "Services/AndroidTV/AndroidTVCertParser.swift",
                "Services/AndroidTV/AndroidTVTLSConnection.swift",
                "Services/AndroidTV/AndroidTVPairingClient.swift",
                "Services/AndroidTV/AndroidTVRemoteClient.swift"
            ],
            sources: [
                "Models/TVModels.swift",
                "Models/TVProtocolClient.swift",
                "Services/Samsung/SamsungKeyMap.swift",
                "Services/Samsung/SamsungDeviceInfoParser.swift",
                "Services/AndroidTV/ProtobufCodec.swift",
                "Services/AndroidTV/AndroidTVMessages.swift",
                "Services/AndroidTV/AndroidTVKeyMap.swift",
                "Services/Network/WakeOnLANService.swift"
            ]
        ),
        .testTarget(
            name: "UniversalTVRemoteCoreTests",
            dependencies: ["UniversalTVRemoteCore"],
            path: "Tests/UniversalTVRemoteTests",
            exclude: [
                "SessionAndRepositoryTests.swift"
            ],
            sources: [
                "ProtobufCodecTests.swift",
                "AndroidTVMessagesTests.swift",
                "SamsungProtocolTests.swift",
                "DeviceInfoParserTests.swift",
                "KeyMapTests.swift",
                "WakeOnLANTests.swift"
            ]
        )
    ],
    swiftLanguageVersions: [.v5]
)
