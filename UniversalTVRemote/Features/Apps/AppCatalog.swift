import Foundation

/// Curated catalog of popular global and regional streaming app shortcuts
/// using SF Symbols and brand accent hex colors (no bundled trademarked assets).
public enum AppCatalog {
    /// Ordered IDs surfaced in the horizontal Popular strip when no favorites are pinned.
    public static let popularAppIDs: [String] = [
        "netflix",
        "youtube",
        "prime-video",
        "disney-plus",
        "jiohotstar",
        "spotify"
    ]

    /// 14 popular TV apps mapped to real Samsung Tizen App IDs and Android TV deep links/packages.
    public static let curatedApps: [TVAppShortcut] = [
        TVAppShortcut(
            id: "netflix",
            name: "Netflix",
            symbolName: "film.fill",
            accentHex: "#E50914",
            samsungAppId: "3201907018807",
            androidAppLink: "https://www.netflix.com/title",
            androidPackage: "com.netflix.ninja"
        ),
        TVAppShortcut(
            id: "youtube",
            name: "YouTube",
            symbolName: "play.rectangle.fill",
            accentHex: "#FF0033",
            samsungAppId: "111299001912",
            androidAppLink: "https://www.youtube.com",
            androidPackage: "com.google.android.youtube.tv"
        ),
        TVAppShortcut(
            id: "prime-video",
            name: "Prime Video",
            symbolName: "video.fill",
            accentHex: "#00A8E1",
            samsungAppId: "3201910019365",
            androidAppLink: "https://app.primevideo.com",
            androidPackage: "com.amazon.amazonvideo.livingroom"
        ),
        TVAppShortcut(
            id: "disney-plus",
            name: "Disney+",
            symbolName: "sparkles.tv.fill",
            accentHex: "#113CCF",
            samsungAppId: "3201901017640",
            androidAppLink: "https://www.disneyplus.com",
            androidPackage: "com.disney.disneyplus"
        ),
        TVAppShortcut(
            id: "jiohotstar",
            name: "JioHotstar",
            symbolName: "star.circle.fill",
            accentHex: "#1A56DB",
            samsungAppId: nil,
            androidAppLink: "https://www.hotstar.com",
            androidPackage: "in.startv.hotstar"
        ),
        TVAppShortcut(
            id: "jiocinema",
            name: "JioCinema",
            symbolName: "play.tv.fill",
            accentHex: "#D9008D",
            samsungAppId: nil,
            androidAppLink: "https://www.jiocinema.com",
            androidPackage: "com.jio.media.stb.ondemand"
        ),
        TVAppShortcut(
            id: "sonyliv",
            name: "SonyLIV",
            symbolName: "tv.circle.fill",
            accentHex: "#FF7A00",
            samsungAppId: nil,
            androidAppLink: "https://www.sonyliv.com",
            androidPackage: "com.sonyliv"
        ),
        TVAppShortcut(
            id: "zee5",
            name: "ZEE5",
            symbolName: "5.circle.fill",
            accentHex: "#8230C6",
            samsungAppId: nil,
            androidAppLink: "https://www.zee5.com",
            androidPackage: "com.graymatrix.did"
        ),
        TVAppShortcut(
            id: "apple-tv",
            name: "Apple TV",
            symbolName: "appletv.fill",
            accentHex: "#A8B0BE",
            samsungAppId: "3201807016597",
            androidAppLink: "https://tv.apple.com",
            androidPackage: "com.apple.atve.androidtv.appletv"
        ),
        TVAppShortcut(
            id: "spotify",
            name: "Spotify",
            symbolName: "music.note",
            accentHex: "#1DB954",
            samsungAppId: "3201606009684",
            androidAppLink: "https://open.spotify.com",
            androidPackage: "com.spotify.tv.android"
        ),
        TVAppShortcut(
            id: "plex",
            name: "Plex",
            symbolName: "play.square.stack.fill",
            accentHex: "#E5A00D",
            samsungAppId: "3201512006963",
            androidAppLink: "plex://",
            androidPackage: "com.plexapp.android"
        ),
        TVAppShortcut(
            id: "twitch",
            name: "Twitch",
            symbolName: "antenna.radiowaves.left.and.right",
            accentHex: "#9146FF",
            samsungAppId: "3202203026841",
            androidAppLink: "https://www.twitch.tv",
            androidPackage: "tv.twitch.android.app"
        ),
        TVAppShortcut(
            id: "browser",
            name: "Browser",
            symbolName: "globe",
            accentHex: "#38BDF8",
            samsungAppId: "org.tizen.browser",
            androidAppLink: "https://www.google.com",
            androidPackage: nil
        ),
        TVAppShortcut(
            id: "youtube-music",
            name: "YT Music",
            symbolName: "headphones.circle.fill",
            accentHex: "#FF2D55",
            samsungAppId: nil,
            androidAppLink: "https://music.youtube.com",
            androidPackage: "com.google.android.youtube.tvmusic"
        )
    ]

    /// Returns whether the shortcut defines a launch identifier for the specified TV platform.
    public static func isSupported(_ app: TVAppShortcut, on platform: TVPlatform?) -> Bool {
        guard let platform else { return true }
        switch platform {
        case .demo:
            return true
        case .samsungTizen:
            guard let appId = app.samsungAppId else { return false }
            return !appId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .androidTV:
            let hasLink = !(app.androidAppLink?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
            let hasPackage = !(app.androidPackage?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
            return hasLink || hasPackage
        }
    }

    public static func app(withID id: String) -> TVAppShortcut? {
        curatedApps.first { $0.id == id }
    }
}
