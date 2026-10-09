import AppIntents
import Foundation

struct ShotGuideCameraContext: Codable, Equatable, Sendable {
    var cameraPosition: String
    var mode: String

    static let `default` = ShotGuideCameraContext(cameraPosition: "back", mode: "photo")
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
