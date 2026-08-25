import SwiftUI

@main
struct ShotGuideApp: App {
    private let lockedCaptureImporter = LockedCaptureImporter()

    var body: some Scene {
        WindowGroup {
            GuideEditorView()
                .task {
                    await lockedCaptureImporter.start()
                }
        }
    }
}
