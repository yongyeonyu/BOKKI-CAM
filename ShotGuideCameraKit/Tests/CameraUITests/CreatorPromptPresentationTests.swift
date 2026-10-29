import CameraUI
import CameraContracts
import CameraOverlayCore
import XCTest

final class CreatorPromptPresentationTests: XCTestCase {
    func testOlderPreferencesPreserveBothLayoutsAndExplicitChoicesSurviveSensorChanges() {
        for stored in ["", "older-unknown-value"] {
            XCTAssertEqual(CreatorPromptPresentation.resolve(storedValue: stored, isSingleSensor: true), .overlay)
            XCTAssertEqual(CreatorPromptPresentation.resolve(storedValue: stored, isSingleSensor: false), .independent)
        }
        for selected in CreatorPromptPresentation.allCases {
            for single in [true, false] {
                XCTAssertEqual(CreatorPromptPresentation.resolve(storedValue: selected.rawValue, isSingleSensor: single), selected)
            }
            XCTAssertEqual(selected.toggled.toggled, selected)
        }
    }

    func testIndependentReaderCannotDimOrExpandIntoThePreview() {
        for selected in [0.0, 0.5, 1, -1, 2, .nan, .infinity] {
            XCTAssertEqual(CreatorPromptPresentation.independent.dimmingOpacity(selected), 0)
            XCTAssertEqual(CreatorPromptPresentation.independent.tintOpacity(selected, editorFocused: true), 1)
        }
        XCTAssertEqual(CreatorPromptPresentation.overlay.dimmingOpacity(0), 0)
        XCTAssertEqual(CreatorPromptPresentation.overlay.dimmingOpacity(0.5), 0.5)
        XCTAssertEqual(CreatorPromptPresentation.overlay.dimmingOpacity(1), 1)
        XCTAssertEqual(CreatorPromptPresentation.overlay.dimmingOpacity(.nan), 0.5)
        for single in [true, false] {
            for editing in [true, false] {
                // PRMEDT1029: editing always takes the whole area, whatever the presentation.
                XCTAssertEqual(CreatorPromptPresentation.independent.expandsEditor(isEditing: editing, isSingleSensor: single), editing)
                XCTAssertEqual(CreatorPromptPresentation.overlay.expandsEditor(isEditing: editing, isSingleSensor: single), editing)
            }
        }
    }

    func testIndependentPartitionAndOverlayCoverageAcrossKeyboardAndOrientationChanges() {
        for height in [0.68, 0.3] {
            let available = NormalizedRect(x: 0.02, y: 0.16, width: 0.96, height: height)
            for layout in CreatorPromptLayout.allCases {
                for pose in [CameraPhysicalOrientation.portrait, .landscapeLeft, .landscapeRight] {
                    let angle: Double = pose == .landscapeLeft ? 90 : (pose == .landscapeRight ? 270 : 0)
                    let separated = CreatorPromptLayoutEngine().geometry(
                        for: layout, in: available, physicalOrientation: pose,
                        contentRotationDegrees: angle, promptFraction: 0.55
                    )
                    let independent = CreatorPromptPresentation.independent.cameraRect(available: available, separated: separated)
                    let overlay = CreatorPromptPresentation.overlay.cameraRect(available: available, separated: separated)
                    XCTAssertEqual(overlay, available)
                    XCTAssertEqual(independent, separated.camera)
                    let intersectionWidth = max(0, min(independent.x + independent.width, separated.prompt.x + separated.prompt.width) - max(independent.x, separated.prompt.x))
                    let intersectionHeight = max(0, min(independent.y + independent.height, separated.prompt.y + separated.prompt.height) - max(independent.y, separated.prompt.y))
                    XCTAssertEqual(intersectionWidth * intersectionHeight, 0, accuracy: 0.000001)
                    XCTAssertEqual(independent.width * independent.height + separated.prompt.width * separated.prompt.height,
                                   available.width * available.height, accuracy: 0.000001)
                }
            }
        }
    }
}
