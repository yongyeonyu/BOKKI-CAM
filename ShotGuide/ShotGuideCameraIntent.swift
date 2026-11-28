import AppIntents
import Foundation

struct ShotGuideCameraContext: Codable, Equatable, Sendable {
    var cameraPosition: String
    var mode: String

    static let `default` = ShotGuideCameraContext(cameraPosition: "back", mode: "photo")
}

/// RELREVIEW1124: the one writer of the camera intent's app context. Two callers used to read the context, change their
/// own field and write all of it back from separate Tasks, so the later write could restore the other's old field. The publisher keeps each caller's latest value in memory, writes the
/// whole context from one serial chain, and never reads the stored context after the first load.
@MainActor
final class ShotGuideCameraContextPublisher {
    struct Store: Sendable {
        var read: @Sendable () async -> ShotGuideCameraContext?
        var write: @Sendable (ShotGuideCameraContext) async throws -> Void

        static let live = Store(
            read: { try? await ShotGuideCameraCaptureIntent.appContext },
            write: { try await ShotGuideCameraCaptureIntent.updateAppContext($0) }
        )
    }

    static let shared = ShotGuideCameraContextPublisher(store: .live)

    private let store: Store
    private var base: ShotGuideCameraContext?
    private var cameraOverride: (position: String, mode: String)?
    private var revision = 0
    private var writtenRevision = 0
    private var tail: Task<Bool, Never>?

    init(store: Store) { self.store = store }

    @discardableResult
    func setCamera(position: String, mode: String) -> Task<Bool, Never> {
        cameraOverride = (position, mode)
        return flush()
    }

    /// Writes queue behind each other; a write that finds nothing newer than what is already stored does nothing, so a
    /// burst of changes ends in one more write of the latest values.
    private func flush() -> Task<Bool, Never> {
        revision += 1
        let mine = revision
        let previous = tail
        let task = Task { [weak self] () -> Bool in
            _ = await previous?.value
            return await self?.write(upTo: mine) ?? false
        }
        tail = task
        return task
    }

    private func write(upTo requested: Int) async -> Bool {
        if writtenRevision >= requested { return true }
        let target = revision
        if base == nil { base = await store.read() ?? .default }
        var context = base ?? .default
        if let cameraOverride {
            context.cameraPosition = cameraOverride.position
            context.mode = cameraOverride.mode
        }
        do {
            try await store.write(context)
            base = context
            writtenRevision = target
            return true
        } catch {
            return false   // the next change writes everything again
        }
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
