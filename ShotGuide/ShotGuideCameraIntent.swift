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

/// RELREVIEW1124: the one writer of the camera intent's app context. Two callers used to read the context, change their
/// own field and write all of it back from separate Tasks, so the later write could restore the other's old field (a
/// purchase's access date lost to a mode change). The publisher keeps each caller's latest value in memory, writes the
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
    private var accessOverride: Date??
    private var cameraOverride: (position: String, mode: String)?
    private var revision = 0
    private var writtenRevision = 0
    private var tail: Task<Bool, Never>?

    init(store: Store) { self.store = store }

    /// The access date (the trial's end, `distantFuture` once unlocked, nil for none). The task's value is whether the
    /// stored context now carries it.
    @discardableResult
    func setAccess(until date: Date?) -> Task<Bool, Never> {
        accessOverride = .some(date)
        return flush()
    }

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
        if let accessOverride { context.accessAllowedUntil = accessOverride }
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
