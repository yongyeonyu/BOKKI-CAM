import CameraCore
import Foundation
import Testing

@MainActor
private final class ScreenMovieBackendFixture: AppScreenRecordingBackend {
    var isAvailable = true
    var isRecording = false
    var interruptionFailure: String?
    var starts = 0
    var stops: [URL] = []
    var startCallback: (@Sendable (String?) -> Void)?
    var stopCallback: (@Sendable (String?) -> Void)?
    func start(completion: @escaping @Sendable (String?) -> Void) {
        starts += 1; startCallback = completion
    }
    func stop(to url: URL, completion: @escaping @Sendable (String?) -> Void) {
        stops.append(url); stopCallback = completion
    }
    func acceptStart() { isRecording = true; startCallback?(nil) }
    func completeStop() { isRecording = false; stopCallback?(interruptionFailure) }
}

@MainActor
struct AppScreenRecordingCoordinatorTests {
    @Test func interruptionDuringExportKeepsOneStopAndCannotReturnASuccessfulMovie() async throws {
        let backend = ScreenMovieBackendFixture()
        let owner = AppScreenRecordingCoordinator(backend: backend)
        let start = Task { try await owner.start(outputURL: output) }
        try await wait { backend.starts == 1 }
        backend.acceptStart()
        try await start.value
        let finish = Task { try await owner.finish() }
        try await wait { backend.stops.count == 1 }
        backend.interruptionFailure = "Interrupted while exporting"
        backend.completeStop()
        await #expect(throws: AppScreenRecordingCoordinator.Failure.backend("Interrupted while exporting")) {
            try await finish.value
        }
        #expect(backend.stops == [output])
        #expect(!owner.ownsRecording)
    }
    @Test func aStoppedSystemInterruptionNeverIssuesASecondStopAndReleasesOwnership() async throws {
        let backend = ScreenMovieBackendFixture()
        let owner = AppScreenRecordingCoordinator(backend: backend)
        let start = Task { try await owner.start(outputURL: output) }
        try await wait { backend.starts == 1 }
        backend.acceptStart()
        try await start.value
        backend.isRecording = false
        backend.interruptionFailure = "System interrupted the owned take"
        await #expect(throws: AppScreenRecordingCoordinator.Failure.backend("System interrupted the owned take")) {
            try await owner.finish()
        }
        #expect(backend.stops.isEmpty)
        #expect(!owner.ownsRecording)
        backend.interruptionFailure = nil
        let next = Task { try await owner.start(outputURL: output) }
        try await wait { backend.starts == 2 }
        backend.acceptStart()
        try await next.value
        #expect(owner.ownsRecording)
    }
    private let output = URL(fileURLWithPath: "/tmp/pip-screen-fixture.mp4")
    private func wait(_ predicate: () -> Bool) async throws {
        let end = ContinuousClock.now.advanced(by: .seconds(2))
        while !predicate() {
            guard ContinuousClock.now < end else { throw FixtureFailure.timeout }
            try await Task.sleep(for: .milliseconds(1))
        }
    }
    private enum FixtureFailure: Error { case timeout }

    @Test func allCameraAndLayoutCombinationsKeepTheirNativePathByDefault() {
        for multi in [false, true] {
            for pip in [false, true] {
                for hud in [false, true] {
                    let actual = AppScreenRecordingPolicy.usesSystemRecording(
                        isMultiCameraVideo: multi, pictureInPicture: pip, hudEnabled: hud)
                    #expect(actual == false)
                }
            }
        }
    }

    @Test func systemRecordingIsOnlyUsedWhenExplicitlyPreferredForPipWithHud() {
        for multi in [false, true] {
            for pip in [false, true] {
                for hud in [false, true] {
                    let actual = AppScreenRecordingPolicy.usesSystemRecording(
                        isMultiCameraVideo: multi, pictureInPicture: pip, hudEnabled: hud,
                        prefersSystemRecording: true)
                    #expect(actual == (multi && pip && hud))
                }
            }
        }
    }

    @Test func duplicateStopSharesOneSystemExportAndAllowsTheNextTake() async throws {
        let backend = ScreenMovieBackendFixture()
        let owner = AppScreenRecordingCoordinator(backend: backend)
        let start = Task { try await owner.start(outputURL: output) }
        try await wait { backend.starts == 1 }; backend.acceptStart(); try await start.value
        let stopA = Task { try await owner.finish() }
        try await wait { backend.stops.count == 1 }
        var secondEntered = false
        let stopB = Task { secondEntered = true; return try await owner.finish() }
        try await wait { secondEntered }; backend.completeStop()
        #expect(try await stopA.value == output)
        #expect(try await stopB.value == output)
        #expect(backend.stops == [output]); #expect(!owner.ownsRecording)
        let next = Task { try await owner.start(outputURL: output) }
        try await wait { backend.starts == 2 }; backend.acceptStart(); try await next.value
        #expect(owner.ownsRecording)
    }

    @Test func anotherRecorderIsNeverStoppedOrReconfigured() async throws {
        let backend = ScreenMovieBackendFixture(); backend.isRecording = true
        let owner = AppScreenRecordingCoordinator(backend: backend)
        await #expect(throws: AppScreenRecordingCoordinator.Failure.occupied) {
            try await owner.start(outputURL: output)
        }
        #expect(backend.starts == 0); #expect(backend.stops.isEmpty)
    }

    @Test func cancellingDuringPermissionFinalizesTheLateOwnedMovieOnce() async throws {
        let backend = ScreenMovieBackendFixture()
        let owner = AppScreenRecordingCoordinator(backend: backend)
        let start = Task { try await owner.start(outputURL: output) }
        try await wait { backend.starts == 1 }; start.cancel(); backend.acceptStart()
        try await wait { backend.stops.count == 1 }; backend.completeStop()
        await #expect(throws: CancellationError.self) { try await start.value }
        #expect(!owner.ownsRecording); #expect(backend.stops == [output])
    }

    @Test func aStartTimeoutRetainsReservationAndCleansUpALatePermissionResult() async throws {
        let backend = ScreenMovieBackendFixture()
        let owner = AppScreenRecordingCoordinator(backend: backend, startTimeout: 0.02)
        let start = Task { try await owner.start(outputURL: output) }
        try await wait { backend.starts == 1 }
        await #expect(throws: AppScreenRecordingCoordinator.Failure.self) { try await start.value }
        #expect(owner.ownsRecording)
        await #expect(throws: AppScreenRecordingCoordinator.Failure.occupied) {
            try await owner.start(outputURL: output)
        }
        backend.acceptStart(); try await wait { backend.stops.count == 1 }; backend.completeStop()
        try await wait { !owner.ownsRecording }
        #expect(backend.starts == 1); #expect(backend.stops == [output])
    }

    @Test func exportTimeoutCannotBeMistakenForAnIdleRecorder() async throws {
        let backend = ScreenMovieBackendFixture()
        let owner = AppScreenRecordingCoordinator(backend: backend, stopTimeout: 0.02)
        let start = Task { try await owner.start(outputURL: output) }
        try await wait { backend.starts == 1 }; backend.acceptStart(); try await start.value
        let stop = Task { try await owner.finish() }
        try await wait { backend.stops.count == 1 }
        await #expect(throws: AppScreenRecordingCoordinator.Failure.self) { try await stop.value }
        #expect(owner.ownsRecording)
        await #expect(throws: AppScreenRecordingCoordinator.Failure.occupied) {
            try await owner.start(outputURL: output)
        }
        backend.completeStop(); try await wait { !owner.ownsRecording }
        #expect(backend.stops.count == 1)
    }

    @Test func failedPermissionReleasesTheTakeWithoutAnExport() async throws {
        let backend = ScreenMovieBackendFixture()
        let owner = AppScreenRecordingCoordinator(backend: backend)
        let start = Task { try await owner.start(outputURL: output) }
        try await wait { backend.starts == 1 }; backend.startCallback?("Permission denied")
        await #expect(throws: AppScreenRecordingCoordinator.Failure.backend("Permission denied")) {
            try await start.value
        }
        #expect(!owner.ownsRecording); #expect(backend.stops.isEmpty)
    }
}
