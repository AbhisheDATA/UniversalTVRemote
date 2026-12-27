import SwiftUI

@main
struct UniversalTVRemoteApp: App {
    @StateObject private var container = AppContainer()

    var body: some Scene {
        WindowGroup {
            RootTabView(container: container)
                .preferredColorScheme(.dark)
                .tint(RemoteTheme.miOrange)
        }
    }
}
