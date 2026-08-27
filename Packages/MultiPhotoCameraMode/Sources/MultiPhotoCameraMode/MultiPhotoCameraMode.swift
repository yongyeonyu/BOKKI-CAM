import CameraContracts

public enum MultiPhotoTakeState: Equatable, Sendable {
    case idle
    case capturing(takeID: String)
    case processing(takeID: String, completed: Int, total: Int)
}

public enum MultiPhotoTakeError: Error, Equatable { case busy; case invalidProgress }

public actor MultiPhotoTakeCoordinator {
    public private(set) var state: MultiPhotoTakeState = .idle
    public init() {}
    public func begin(takeID: String) throws {
        guard state == .idle else { throw MultiPhotoTakeError.busy }
        state = .capturing(takeID: takeID)
    }
    public func startProcessing(takeID: String, total: Int) throws {
        guard case .capturing(let current) = state, current == takeID, total > 0 else { throw MultiPhotoTakeError.invalidProgress }
        state = .processing(takeID: takeID, completed: 0, total: total)
    }
    public func markSaved(takeID: String) throws {
        guard case .processing(let current, let completed, let total) = state, current == takeID, completed < total else { throw MultiPhotoTakeError.invalidProgress }
        let next = completed + 1
        state = next == total ? .idle : .processing(takeID: takeID, completed: next, total: total)
    }
    public func cancel() { state = .idle }
}

public struct MultiPhotoModePolicy: Sendable {
    public init() {}
    public func plan(capability: MultiPhotoCaptureCapability, roles: [MultiCameraRole]) -> MultiPhotoCapturePlan {
        AdaptiveMultiPhotoCapturePlanner(capability: capability).plan(for: roles)
    }
}
