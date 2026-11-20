import AppIntents
import Foundation

struct ShotGuideCameraContext: Codable, Equatable, Sendable {
    var cameraPosition: String
    var mode: String
    /// PAY1120: capture from the Lock Screen is allowed until this date (the trial's end; `distantFuture` once unlocked;
    /// nil when there is no trial or unlock, or the app never said). The capture extension cannot read the app's keychain or
    /// StoreKit state, so the app publishes this and the extension only compares it with the clock.
    var accessAllowedUntil: Date?

    static let `default` = ShotGuideCameraContext(cameraPosition: "back", mode: "photo", accessAllowedUntil: nil)

    func allowsCapture(at now: Date) -> Bool {
        guard let until = accessAllowedUntil else { return false }
        return now < until
    }
}

extension ShotGuideCameraCaptureIntent {
    /// Updates only the access date, keeping the camera position and mode the app last published.
    static func publishAccess(allowedUntil: Date?) async {
        var context = (try? await appContext) ?? .default
        context.accessAllowedUntil = allowedUntil
        try? await updateAppContext(context)
    }
}

struct ShotGuideCameraCaptureIntent: CameraCaptureIntent {
    typealias AppContext = ShotGuideCameraContext

    static let title: LocalizedStringResource = "BOKKI CAM Camera"
    static let description = IntentDescription("Open BOKKI CAM directly in its camera capture experience.")

    @MainActor
    func perform() async throws -> some IntentResult {
        .result()
    }
}
