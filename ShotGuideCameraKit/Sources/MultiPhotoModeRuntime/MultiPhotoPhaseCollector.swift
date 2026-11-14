import CameraCore
import Foundation

// AUDIT1113 (A4/D4): a Multi Photo phase keeps every photo it received. A lens that fails, does not
// answer within the phase deadline, or would exceed the in-memory byte cap is reported for that lens
// only; the photos of the other lenses are returned with it.

public protocol MultiPhotoPhaseItem: Sendable {
    var role: MultiCameraRole { get }
    var byteCount: Int { get }
}

public struct MultiPhotoRoleFailure: Sendable {
    public let role: MultiCameraRole
    public let error: MultiPhotoCaptureError

    public init(role: MultiCameraRole, error: MultiPhotoCaptureError) {
        self.role = role
        self.error = error
    }
}

public struct MultiPhotoPhaseOutcome<Photo: Sendable>: Sendable {
    public let photos: [Photo]
    public let failures: [MultiPhotoRoleFailure]
}

/// Completes exactly once: when every expected lens has answered (photo or failure), at the phase
/// deadline (`timeOut`, missing lenses fail with `captureTimedOut`), or on `cancel(with:)`, which fails
/// the whole phase (the take was cancelled; nothing of it is kept).
final class MultiPhotoPhaseCollector<Photo: MultiPhotoPhaseItem>: @unchecked Sendable {
    private let lock = NSLock()
    private let expectedRoles: [MultiCameraRole]
    private let maxBytes: Int
    private let completion: (Result<MultiPhotoPhaseOutcome<Photo>, Error>) -> Void
    private var photos: [Photo] = []
    private var failures: [MultiPhotoRoleFailure] = []
    private var answeredRoles = Set<MultiCameraRole>()
    private var totalBytes = 0
    private var isComplete = false

    init(
        expectedRoles: [MultiCameraRole],
        maxBytes: Int,
        completion: @escaping (Result<MultiPhotoPhaseOutcome<Photo>, Error>) -> Void
    ) {
        self.expectedRoles = expectedRoles
        self.maxBytes = maxBytes
        self.completion = completion
    }

    func receive(role: MultiCameraRole, _ result: Result<Photo, Error>) {
        lock.lock()
        guard !isComplete, answeredRoles.insert(role).inserted else {
            lock.unlock()
            return
        }
        switch result {
        case .failure(let error):
            failures.append(MultiPhotoRoleFailure(role: role, error: .lensFailure(role: role, error: error)))
        case .success(let photo):
            if totalBytes + photo.byteCount <= maxBytes {
                totalBytes += photo.byteCount
                photos.append(photo)
            } else {
                failures.append(MultiPhotoRoleFailure(role: role, error: .memoryLimitExceeded))
            }
        }
        guard answeredRoles.count >= Set(expectedRoles).count else {
            lock.unlock()
            return
        }
        isComplete = true
        let outcome = MultiPhotoPhaseOutcome(photos: photos, failures: failures)
        lock.unlock()
        completion(.success(outcome))
    }

    /// The phase deadline: keep what arrived, report the lenses that never answered.
    func timeOut() {
        lock.lock()
        guard !isComplete else {
            lock.unlock()
            return
        }
        isComplete = true
        var seen = answeredRoles
        let missing = expectedRoles.filter { seen.insert($0).inserted }
        let outcome = MultiPhotoPhaseOutcome(
            photos: photos,
            failures: failures + missing.map { MultiPhotoRoleFailure(role: $0, error: .captureTimedOut) }
        )
        lock.unlock()
        completion(.success(outcome))
    }

    func cancel(with error: Error) {
        lock.lock()
        guard !isComplete else {
            lock.unlock()
            return
        }
        isComplete = true
        lock.unlock()
        completion(.failure(error))
    }
}
