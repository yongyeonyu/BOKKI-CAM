import CameraContracts
import Foundation
import XCTest
@testable import CameraInteractionKit

final class CameraInteractionReducerTests: XCTestCase {
    func testLatestDragGestureIsTheOnlyOneAllowedToCommit() {
        var reducer = ModePickerInteractionReducer()
        let staleGesture = UUID()
        let latestGesture = UUID()

        reducer.reduce(.beginDrag(gestureID: staleGesture), currentMode: .photo)
        reducer.reduce(
            .updateDrag(gestureID: staleGesture, pendingMode: .video),
            currentMode: .photo
        )
        reducer.reduce(.beginDrag(gestureID: latestGesture), currentMode: .photo)

        XCTAssertNil(
            reducer.reduce(
                .snap(gestureID: staleGesture, finalMode: .video),
                currentMode: .photo
            )
        )
        XCTAssertEqual(reducer.phase, .dragging)
        XCTAssertEqual(reducer.gestureID, latestGesture)

        reducer.reduce(
            .updateDrag(gestureID: latestGesture, pendingMode: .multiPhoto),
            currentMode: .photo
        )
        XCTAssertEqual(
            reducer.reduce(
                .snap(gestureID: latestGesture, finalMode: .multiPhoto),
                currentMode: .photo
            ),
            .selectMode(.multiPhoto)
        )
        XCTAssertEqual(reducer.phase, .idle)
        XCTAssertEqual(reducer.commitCount, 1)
        XCTAssertNil(
            reducer.reduce(
                .snap(gestureID: latestGesture, finalMode: .video),
                currentMode: .photo
            )
        )
    }

    func testDragOwnsInteractionUntilItIsCancelled() {
        var reducer = ModePickerInteractionReducer()
        let gestureID = UUID()
        reducer.reduce(.beginDrag(gestureID: gestureID), currentMode: .photo)

        XCTAssertNil(reducer.reduce(.tap(.portrait), currentMode: .photo))
        XCTAssertNil(
            reducer.reduce(
                .cancelDrag(gestureID: UUID()),
                currentMode: .photo
            )
        )
        XCTAssertEqual(reducer.phase, .dragging)

        reducer.reduce(.cancelDrag(gestureID: gestureID), currentMode: .photo)
        XCTAssertEqual(reducer.phase, .idle)
        XCTAssertEqual(
            reducer.reduce(.tap(.portrait), currentMode: .photo),
            .selectMode(.portrait)
        )
    }

    func testReducerCanUseCameraViewStateAsItsSourceOfTruth() {
        let generation = CaptureGeneration(rawValue: 4)
        let settings = CaptureSettings(mode: .photo)
        let readiness = CaptureReadiness(
            generation: generation,
            mode: .photo,
            camera: .ready,
            preview: .ready,
            microphone: .ready
        )
        let viewState = CameraViewState(
            generation: generation,
            settings: settings,
            lifecycle: .ready,
            readiness: readiness
        )
        var reducer = ModePickerInteractionReducer()

        XCTAssertEqual(
            reducer.reduce(.tap(.video), viewState: viewState),
            .selectMode(.video)
        )
    }

    func testSnapResolverHandlesBoundariesAndInvalidInputs() {
        XCTAssertEqual(
            ModePickerSwipeResolver.targetIndex(
                currentIndex: 1,
                count: 4,
                translation: -40
            ),
            2
        )
        XCTAssertEqual(
            ModePickerSwipeResolver.targetIndex(
                currentIndex: 0,
                count: 4,
                translation: 70
            ),
            0
        )
        XCTAssertNil(
            ModePickerSwipeResolver.targetIndex(
                currentIndex: 0,
                count: 0,
                translation: 0
            )
        )
        XCTAssertNil(
            ModePickerSwipeResolver.targetIndex(
                currentIndex: 0,
                count: 1,
                translation: 0,
                itemStride: 0
            )
        )
    }

    func testSnapResolverUsesPredictedEndForFastFling() {
        XCTAssertEqual(
            ModePickerSwipeResolver.targetIndex(
                currentIndex: 1,
                count: 6,
                translation: -24,
                predictedEndTranslation: -220
            ),
            2
        )
        XCTAssertEqual(
            ModePickerSwipeResolver.targetIndex(
                currentIndex: 3,
                count: 6,
                translation: 18,
                predictedEndTranslation: 104
            ),
            2
        )
        XCTAssertEqual(
            ModePickerSwipeResolver.targetIndex(
                currentIndex: 1,
                count: 6,
                translation: -40,
                predictedEndTranslation: 220
            ),
            2
        )
    }

    func testStrongSnapThresholdJitterAndLongDrag() {
        for direction in [-1.0, 1.0] {
            let adjacent = 3 - Int(direction)
            XCTAssertEqual(ModePickerSwipeResolver.targetIndex(currentIndex: 3, count: 7,
                translation: direction * 20), adjacent)
            XCTAssertEqual(ModePickerSwipeResolver.targetIndex(currentIndex: 3, count: 7,
                translation: direction * 19), 3)
            XCTAssertEqual(ModePickerSwipeResolver.targetIndex(currentIndex: 3, count: 7,
                translation: direction * 6, predictedEndTranslation: direction * 300), 3)
            XCTAssertEqual(ModePickerSwipeResolver.targetIndex(currentIndex: 3, count: 7,
                translation: direction * 10, predictedEndTranslation: direction * 300), adjacent)
            XCTAssertEqual(ModePickerSwipeResolver.targetIndex(currentIndex: 3, count: 7,
                translation: direction * 140, predictedEndTranslation: direction * 400),
                3 - Int(direction) * 2)
        }
        XCTAssertEqual(ModePickerSwipeResolver.targetIndex(currentIndex: 6, count: 7,
            translation: -20), 6)
        XCTAssertEqual(ModePickerSwipeResolver.targetIndex(currentIndex: 3, count: 7,
            translation: -10, predictedEndTranslation: 300), 3)
        XCTAssertEqual(ModePickerSwipeResolver.targetIndex(currentIndex: 3, count: 7,
            translation: -30, itemStride: 100), 4)
        XCTAssertEqual(ModePickerSwipeResolver.targetIndex(currentIndex: 3, count: 7,
            translation: -25, itemStride: 88), 4)
        XCTAssertEqual(ModePickerSwipeResolver.targetIndex(currentIndex: 3, count: 7,
            translation: -24, itemStride: 88), 3)
        XCTAssertEqual(ModePickerSwipeResolver.targetIndex(currentIndex: 0, count: 7,
            translation: -176, itemStride: 88), 2)
    }

    func testCenterResolverUsesDragDirectionForTies() {
        let centers = ["left": 71.0, "right": 139.0]
        XCTAssertEqual(
            ModePickerCenterResolver.nearestID(
                centers: centers,
                viewportCenter: 105,
                horizontalDrag: -20
            ),
            "right"
        )
        XCTAssertEqual(
            ModePickerCenterResolver.nearestID(
                centers: centers,
                viewportCenter: 105,
                horizontalDrag: 20
            ),
            "left"
        )
    }

    func testModePickerVisualStateKeepsStableIdentitiesAcrossForwardDrag() throws {
        let modes: [CameraMode] = [.creator, .photo, .portrait, .pano]

        let start = try XCTUnwrap(
            ModePickerTransitionVisualState.resolve(
                modes: modes,
                currentMode: .photo,
                horizontalTranslation: 0
            )
        )
        XCTAssertEqual(start.sourceMode, .photo)
        XCTAssertEqual(start.targetMode, .photo)
        XCTAssertEqual(start.progress, 0)
        XCTAssertEqual(start.selectionProgress(at: 1), 1)
        XCTAssertEqual(start.selectionProgress(at: 2), 0)

        let halfway = try XCTUnwrap(
            ModePickerTransitionVisualState.resolve(
                modes: modes,
                currentMode: .photo,
                horizontalTranslation: -35
            )
        )
        XCTAssertEqual(halfway.sourceMode, .photo)
        XCTAssertEqual(halfway.targetMode, .portrait)
        XCTAssertEqual(halfway.progress, 0.5, accuracy: 0.0001)
        XCTAssertEqual(halfway.selectionProgress(at: 1), 0.5, accuracy: 0.0001)
        XCTAssertEqual(halfway.selectionProgress(at: 2), 0.5, accuracy: 0.0001)

        let end = try XCTUnwrap(
            ModePickerTransitionVisualState.resolve(
                modes: modes,
                currentMode: .photo,
                horizontalTranslation: -70
            )
        )
        XCTAssertEqual(end.sourceMode, .portrait)
        XCTAssertEqual(end.targetMode, .portrait)
        XCTAssertEqual(end.progress, 1)
        XCTAssertEqual(end.selectionProgress(at: 1), 0)
        XCTAssertEqual(end.selectionProgress(at: 2), 1)
    }

    func testModePickerVisualStateHandlesReverseDragAndBoundaryResistance() throws {
        let modes: [CameraMode] = [.creator, .photo, .portrait]
        let reverse = try XCTUnwrap(
            ModePickerTransitionVisualState.resolve(
                modes: modes,
                currentMode: .photo,
                horizontalTranslation: 35
            )
        )
        XCTAssertEqual(reverse.sourceMode, .photo)
        XCTAssertEqual(reverse.targetMode, .creator)
        XCTAssertEqual(reverse.progress, 0.5, accuracy: 0.0001)
        XCTAssertEqual(reverse.selectionProgress(at: 0), 0.5, accuracy: 0.0001)
        XCTAssertEqual(reverse.selectionProgress(at: 1), 0.5, accuracy: 0.0001)

        let overscroll = try XCTUnwrap(
            ModePickerTransitionVisualState.resolve(
                modes: modes,
                currentMode: .creator,
                horizontalTranslation: 14
            )
        )
        XCTAssertEqual(overscroll.sourceMode, .creator)
        XCTAssertEqual(overscroll.targetMode, .creator)
        XCTAssertEqual(overscroll.progress, 0)
        XCTAssertEqual(overscroll.selectionProgress(at: 0), 0.8, accuracy: 0.0001)
    }

    func testCaptureTransitionCoordinatorAcceptsOnlyLatestOperation() {
        let source = CaptureGraphSignature(
            family: .single,
            primaryPosition: .back,
            primaryLensID: "wide",
            secondaryLensID: nil
        )
        let target = CaptureGraphSignature(
            family: .multiCam,
            primaryPosition: .back,
            primaryLensID: "wide",
            secondaryLensID: "front"
        )
        var coordinator = CaptureTransitionCoordinator()
        var operations: [CaptureTransitionOperation] = []
        var generation = 40

        for _ in 0..<100 {
            let operation = coordinator.begin(
                source: source,
                target: target,
                currentLifecycleGeneration: generation
            )
            operations.append(operation)
            generation = operation.expectedStartupGeneration
        }

        XCTAssertEqual(operations.filter(coordinator.isCurrent).count, 1)
        XCTAssertTrue(operations.last.map(coordinator.isCurrent) == true)
        XCTAssertEqual(operations.first?.expectedStartupGeneration, 41)
        XCTAssertEqual(operations.last?.expectedStartupGeneration, 140)
    }

    func testModeChangeDecisionDefersBeforeSameModeNoOp() {
        XCTAssertEqual(
            resolveModeChange(requested: .photo, busy: true),
            .deferUntilIdle
        )
        XCTAssertEqual(
            resolveModeChange(requested: .video, transitioning: true),
            .deferUntilIdle
        )
    }

    func testModeChangeDecisionRejectsRecordingPanoramaAndUnavailableRequests() {
        XCTAssertEqual(
            resolveModeChange(requested: .video, busy: true, recording: true),
            .reject
        )
        XCTAssertEqual(
            resolveModeChange(requested: .video, busy: true, panoramaCapturing: true),
            .reject
        )
        XCTAssertEqual(
            resolveModeChange(requested: .photo, available: false, busy: true),
            .reject
        )
        XCTAssertEqual(
            resolveModeChange(requested: .photo, available: false),
            .reject
        )
    }

    func testModeChangeDecisionOnlyChangesAnAvailableIdleDifferentMode() {
        XCTAssertEqual(resolveModeChange(requested: .video), .change)
        XCTAssertEqual(resolveModeChange(requested: .photo), .unchanged)
    }

    private func resolveModeChange(
        requested: CameraMode,
        current: CameraMode = .photo,
        available: Bool = true,
        busy: Bool = false,
        transitioning: Bool = false,
        recording: Bool = false,
        panoramaCapturing: Bool = false
    ) -> CameraModeChangeDecision {
        CameraModeChangePolicy.decision(
            requestedMode: requested,
            currentMode: current,
            isRequestedModeAvailable: available,
            isBusy: busy,
            isModeTransitioning: transitioning,
            isRecording: recording,
            isPanoramaCapturing: panoramaCapturing
        )
    }
}
