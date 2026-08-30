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
}
