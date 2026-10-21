import AppIntents
import Combine
import Foundation

/// Runs in the foreground app; the lock-screen camera intent remains viewfinder-only.
struct ShotGuideOpenAndCaptureIntent: AppIntent {
    static let title: LocalizedStringResource = "Open and Capture"
    static let description = IntentDescription("Open BOKKI CAM and take a photo or start recording in the last used mode.")
    static let openAppWhenRun = true
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @MainActor
    func perform() async throws -> some IntentResult {
        ActionCaptureRequest.shared.enqueue()
        return .result()
    }
}

struct ShotGuideCaptureShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: ShotGuideOpenAndCaptureIntent(),
            phrases: ["Start capture in \(.applicationName)"],
            shortTitle: "Open and Capture",
            systemImageName: "camera.shutter.button"
        )
    }
}

@MainActor
final class ActionCaptureRequest: ObservableObject {
    static let shared = ActionCaptureRequest()
    @Published private(set) var id: UUID?
    private var deadline: ContinuousClock.Instant?
    private var suppressCameraEventUntil: ContinuousClock.Instant?

    func enqueue() {
        // Repeated presses while opening the camera represent one capture.
        // An expired request that was never finished must not block a new press.
        guard id == nil || deadline.map({ .now >= $0 }) == true else { return }
        deadline = .now.advanced(by: .seconds(30))
        id = UUID()
    }

    func isPending(_ request: UUID) -> Bool {
        id == request && deadline.map { .now < $0 } == true
    }

    func finish(_ request: UUID) {
        guard id == request else { return }
        deadline = nil
        id = nil
        // Do not let the release event of the invoking hardware press stop the take.
        suppressCameraEventUntil = .now.advanced(by: .seconds(1))
    }

    func cancel() {
        if let id { finish(id) }
    }

    var suppressesCameraEvent: Bool {
        id != nil || suppressCameraEventUntil.map { .now < $0 } == true
    }
}
