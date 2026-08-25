import SwiftUI

@main
struct ShotGuideWatchApp: App {
    @StateObject private var remote = WatchCameraRemoteSession()

    var body: some Scene {
        WindowGroup {
            WatchCameraRemoteView(remote: remote)
        }
    }
}
