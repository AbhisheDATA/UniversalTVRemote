#if canImport(SwiftUI)
import SwiftUI

/// Dark vector grid launcher for streaming TV apps with search, pinned favorites,
/// platform compatibility indicators, and tap launch feedback.
public struct AppsLauncherView: View {
    public let platform: TVPlatform?
    public let onLaunch: (TVAppShortcut) -> Void
    public let accentColor: Color

    @AppStorage("utv.favoriteAppIDs") private var favoriteIDsStorage: String = ""
    @State private var searchQuery: String = ""
    @State private var recentlyLaunchedID: String?
    @State private var statusBanner: String?
    @State private var bannerDismissTask: Task<Void, Never>?
    @State private var launchPulseTask: Task<Void, Never>?

    private let gridColumns = [
        GridItem(.adaptive(minimum: 102, maximum: 156), spacing: 12)
    ]

    public init(
        platform: TVPlatform?,
        onLaunch: @escaping (TVAppShortcut) -> Void,
        accentColor: Color
    ) {
        self.platform = platform
        self.onLaunch = onLaunch
        self.accentColor = accentColor
    }

    public var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 18) {
                searchBar

                if let banner = statusBanner {
                    bannerView(banner)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }

                if trimmedQuery.isEmpty {
                    featuredStrip
                }

                appsGridSection
            }
            .padding(.horizontal, RemoteTheme.screenPadding)
            .padding(.top, 12)
            .padding(.bottom, 28)
        }
        .onDisappear {
            bannerDismissTask?.cancel()
            launchPulseTask?.cancel()
        }
    }

    // MARK: - Computed Data

    private var trimmedQuery: String {
        searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var favoriteIDs: [String] {
        favoriteIDsStorage
            .split(separator: ",")
            .map { String($0) }
            .filter { !$0.isEmpty }
    }

    private var featuredApps: [TVAppShortcut] {
        let pinned = favoriteIDs.compactMap { AppCatalog.app(withID: $0) }
        if !pinned.isEmpty {
            return pinned
        }
        return AppCatalog.popularAppIDs.compactMap { AppCatalog.app(withID: $0) }
    }

    private var isShowingFavorites: Bool {
        !favoriteIDs.isEmpty
    }

    private var filteredApps: [TVAppShortcut] {
        let source = AppCatalog.curatedApps
        guard !trimmedQuery.isEmpty else { return source }
        return source.filter { app in
            app.name.localizedCaseInsensitiveContains(trimmedQuery)
                || app.id.localizedCaseInsensitiveContains(trimmedQuery)
        }
    }

    private var supportedCount: Int {
        AppCatalog.curatedApps.filter { AppCatalog.isSupported($0, on: platform) }.count
    }

    // MARK: - Subviews

    private var searchBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.subheadline.weight(.medium))
                .foregroundColor(RemoteTheme.textTertiary)

            TextField("Search streaming apps...", text: $searchQuery)
                .font(.subheadline)
                .foregroundColor(RemoteTheme.textPrimary)
                .autocorrectionDisabled(true)
                .textInputAutocapitalization(.never)
                .submitLabel(.search)

            if !searchQuery.isEmpty {
                Button {
                    searchQuery = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.subheadline)
                        .foregroundColor(RemoteTheme.textTertiary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 44)
        .background(
            RoundedRectangle(cornerRadius: RemoteTheme.cornerRadiusSmall + 2, style: .continuous)
                .fill(RemoteTheme.surfacePrimary)
                .overlay(
                    RoundedRectangle(cornerRadius: RemoteTheme.cornerRadiusSmall + 2, style: .continuous)
                        .stroke(RemoteTheme.surfaceStroke, lineWidth: 1)
                )
        )
    }

    private func bannerView(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "info.circle.fill")
                .font(.caption.weight(.semibold))
                .foregroundColor(RemoteTheme.warningAmber)
            Text(message)
                .font(.caption.weight(.medium))
                .foregroundColor(RemoteTheme.textPrimary)
                .lineLimit(2)
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: RemoteTheme.cornerRadiusSmall, style: .continuous)
                .fill(RemoteTheme.surfaceSecondary)
                .overlay(
                    RoundedRectangle(cornerRadius: RemoteTheme.cornerRadiusSmall, style: .continuous)
                        .stroke(RemoteTheme.warningAmber.opacity(0.35), lineWidth: 1)
                )
        )
    }

    private var featuredStrip: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(
                    isShowingFavorites ? "Favorites" : "Popular",
                    systemImage: isShowingFavorites ? "star.fill" : "flame.fill"
                )
                .font(.caption.weight(.bold))
                .foregroundColor(isShowingFavorites ? RemoteTheme.warningAmber : accentColor)
                .textCase(.uppercase)
                .tracking(0.8)

                Spacer()

                Text("Hold card to pin")
                    .font(.caption2)
                    .foregroundColor(RemoteTheme.textTertiary)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(featuredApps) { app in
                        featuredChip(app)
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    private func featuredChip(_ app: TVAppShortcut) -> some View {
        let supported = AppCatalog.isSupported(app, on: platform)
        let brandColor = Color(hex: app.accentHex)
        let isLaunched = recentlyLaunchedID == app.id

        return Button {
            handleTap(app, isSupported: supported)
        } label: {
            HStack(spacing: 9) {
                ZStack {
                    Circle()
                        .fill(brandColor.opacity(supported ? 0.24 : 0.12))
                        .frame(width: 30, height: 30)
                    Image(systemName: app.symbolName)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(supported ? brandColor : RemoteTheme.textTertiary)
                }

                Text(app.name)
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(supported ? RemoteTheme.textPrimary : RemoteTheme.textTertiary)
                    .lineLimit(1)
            }
            .padding(.leading, 8)
            .padding(.trailing, 14)
            .frame(height: 44)
            .background(
                Capsule()
                    .fill(RemoteTheme.surfaceGradient)
                    .overlay(
                        Capsule()
                            .stroke(
                                isLaunched ? brandColor.opacity(0.8) : RemoteTheme.surfaceStroke,
                                lineWidth: isLaunched ? 1.5 : 1
                            )
                    )
            )
            .opacity(supported ? 1.0 : 0.6)
        }
        .buttonStyle(TactileButtonStyle(pressedScale: 0.93, glowColor: brandColor))
        .contextMenu {
            favoriteContextMenuButton(for: app)
        }
        .accessibilityLabel(accessibilityLabel(for: app, isSupported: supported))
    }

    private var appsGridSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(trimmedQuery.isEmpty ? "All Apps" : "Search Results")
                    .font(.subheadline.weight(.bold))
                    .foregroundColor(RemoteTheme.textPrimary)

                Spacer()

                if let platform {
                    Text("\(platform.shortBadge) • \(supportedCount)/\(AppCatalog.curatedApps.count)")
                        .font(.caption2.weight(.semibold))
                        .foregroundColor(RemoteTheme.textSecondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            Capsule()
                                .fill(RemoteTheme.surfacePrimary)
                                .overlay(Capsule().stroke(RemoteTheme.surfaceStroke, lineWidth: 1))
                        )
                }
            }

            if filteredApps.isEmpty {
                emptySearchState
            } else {
                LazyVGrid(columns: gridColumns, spacing: 12) {
                    ForEach(filteredApps) { app in
                        appCard(app)
                    }
                }
            }
        }
    }

    private func appCard(_ app: TVAppShortcut) -> some View {
        let supported = AppCatalog.isSupported(app, on: platform)
        let brandColor = Color(hex: app.accentHex)
        let isFav = favoriteIDs.contains(app.id)
        let isLaunched = recentlyLaunchedID == app.id

        return Button {
            handleTap(app, isSupported: supported)
        } label: {
            VStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(
                            RadialGradient(
                                colors: [
                                    brandColor.opacity(supported ? 0.34 : 0.12),
                                    brandColor.opacity(supported ? 0.12 : 0.04)
                                ],
                                center: .center,
                                startRadius: 2,
                                endRadius: 34
                            )
                        )
                        .frame(width: 52, height: 52)
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .stroke(brandColor.opacity(supported ? 0.45 : 0.16), lineWidth: 1)
                        )
                        .shadow(color: supported ? brandColor.opacity(0.32) : .clear, radius: 10, x: 0, y: 4)

                    Image(systemName: app.symbolName)
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundColor(supported ? .white : RemoteTheme.textTertiary)
                }

                VStack(spacing: 3) {
                    Text(app.name)
                        .font(.caption.weight(.semibold))
                        .foregroundColor(supported ? RemoteTheme.textPrimary : RemoteTheme.textTertiary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)

                    if isLaunched {
                        Text("Launching…")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(brandColor)
                    } else if !supported {
                        HStack(spacing: 3) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 8))
                            Text("Unsupported")
                                .font(.system(size: 9, weight: .medium))
                        }
                        .foregroundColor(RemoteTheme.warningAmber.opacity(0.85))
                        .lineLimit(1)
                    } else {
                        Text("Tap to open")
                            .font(.system(size: 9, weight: .medium))
                            .foregroundColor(RemoteTheme.textTertiary)
                    }
                }
            }
            .padding(.vertical, 14)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: 120)
            .background(
                RoundedRectangle(cornerRadius: RemoteTheme.cornerRadiusMedium, style: .continuous)
                    .fill(RemoteTheme.surfaceGradient)
            )
            .overlay(
                RoundedRectangle(cornerRadius: RemoteTheme.cornerRadiusMedium, style: .continuous)
                    .stroke(
                        isLaunched ? brandColor.opacity(0.85) : RemoteTheme.surfaceStroke,
                        lineWidth: isLaunched ? 1.6 : 1
                    )
            )
            .overlay(alignment: .topTrailing) {
                if isFav {
                    Image(systemName: "star.fill")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(RemoteTheme.warningAmber)
                        .padding(9)
                }
            }
            .opacity(supported ? 1.0 : 0.54)
        }
        .buttonStyle(TactileButtonStyle(pressedScale: 0.92, glowColor: supported ? brandColor : .black))
        .contextMenu {
            favoriteContextMenuButton(for: app)
        }
        .accessibilityLabel(accessibilityLabel(for: app, isSupported: supported))
    }

    private var emptySearchState: some View {
        VStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.title2)
                .foregroundColor(RemoteTheme.textTertiary)
            Text("No apps match \"\(trimmedQuery)\"")
                .font(.subheadline.weight(.medium))
                .foregroundColor(RemoteTheme.textSecondary)
            Button("Clear Search") {
                searchQuery = ""
            }
            .font(.caption.weight(.semibold))
            .foregroundColor(accentColor)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(
                Capsule()
                    .fill(accentColor.opacity(0.16))
                    .overlay(Capsule().stroke(accentColor.opacity(0.4), lineWidth: 1))
            )
            .buttonStyle(TactileButtonStyle())
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 36)
        .remoteCard(cornerRadius: RemoteTheme.cornerRadiusMedium)
    }

    @ViewBuilder
    private func favoriteContextMenuButton(for app: TVAppShortcut) -> some View {
        let isFav = favoriteIDs.contains(app.id)
        Button {
            toggleFavorite(app.id)
        } label: {
            Label(
                isFav ? "Remove from Favorites" : "Pin to Favorites",
                systemImage: isFav ? "star.slash" : "star.fill"
            )
        }
    }

    // MARK: - Actions

    private func handleTap(_ app: TVAppShortcut, isSupported: Bool) {
        guard isSupported else {
            let platformName = platform?.displayName ?? "this TV"
            showBanner("\(app.name) is unsupported on this TV (\(platformName)).")
            return
        }

        launchPulseTask?.cancel()
        withAnimation(.spring(response: 0.2, dampingFraction: 0.72)) {
            recentlyLaunchedID = app.id
        }
        onLaunch(app)

        launchPulseTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_100_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.25)) {
                recentlyLaunchedID = nil
            }
        }
    }

    private func toggleFavorite(_ id: String) {
        var ids = favoriteIDs
        if let idx = ids.firstIndex(of: id) {
            ids.remove(at: idx)
        } else {
            ids.append(id)
        }
        withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) {
            favoriteIDsStorage = ids.joined(separator: ",")
        }
    }

    private func showBanner(_ message: String) {
        bannerDismissTask?.cancel()
        withAnimation(.easeOut(duration: 0.2)) {
            statusBanner = message
        }
        bannerDismissTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_600_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.25)) {
                statusBanner = nil
            }
        }
    }

    private func accessibilityLabel(for app: TVAppShortcut, isSupported: Bool) -> String {
        if isSupported {
            return favoriteIDs.contains(app.id) ? "\(app.name), pinned favorite" : app.name
        }
        return "\(app.name), unsupported on this TV"
    }
}

struct AppsLauncherView_Previews: PreviewProvider {
    static var previews: some View {
        ZStack {
            RemoteTheme.backgroundGradient.ignoresSafeArea()
            AppsLauncherView(
                platform: .samsungTizen,
                onLaunch: { _ in },
                accentColor: RemoteTheme.miOrange
            )
        }
        .preferredColorScheme(.dark)
    }
}
#endif
