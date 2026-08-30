import CoreGraphics
import XCTest
@testable import CameraUI

final class CameraUIContractTests: XCTestCase {
    func testCameraUILayoutMetricsKeepCaptureRailGeometry() {
        XCTAssertEqual(CameraUIControlMetrics.modeItemWidth, 68)
        XCTAssertEqual(CameraUIControlMetrics.modeItemSpacing, 2)
        XCTAssertEqual(CameraUIControlMetrics.modePickerContentWidth(itemCount: 13), 908)
        XCTAssertEqual(CameraUIControlMetrics.photoShutterOuterDiameter, 82)
        XCTAssertEqual(CameraUIControlMetrics.photoShutterInnerDiameter, 68)
        XCTAssertEqual(CameraUIControlMetrics.videoShutterDiameter, 78)
    }

    func testCameraUIAccessibilityContractKeepsStableIdentifiers() {
        XCTAssertEqual(CameraUIAccessibilityID.controls, "shotguide.camera.controls")
        XCTAssertEqual(CameraUIAccessibilityID.modePicker, "shotguide.camera.modePicker")
        XCTAssertEqual(CameraUIAccessibilityID.capture, "shotguide.capture")
        XCTAssertEqual(
            CameraUIAccessibilityID.modeButton(modeID: "photo"),
            "shotguide.camera.mode.photo"
        )
        XCTAssertEqual(
            CameraUIAccessibilityID.overlayGridPreview,
            "shotguide.camera.overlayGrid.preview"
        )
    }

    func testGridPresetProjectsIntoVisibleBounds() {
        let thirds = CameraGridPreset.thirds.segments(in: CGSize(width: 300, height: 600))
        XCTAssertEqual(thirds.count, 4)
        XCTAssertEqual(thirds[0].0, CGPoint(x: 100, y: 0))
        XCTAssertEqual(thirds[0].1, CGPoint(x: 100, y: 600))

        let square = CameraGridPreset.square.segments(in: CGSize(width: 300, height: 600))
        XCTAssertEqual(square.first?.0, CGPoint(x: 0, y: 150))
        XCTAssertEqual(square.first?.1, CGPoint(x: 300, y: 150))
    }

    func testGridSelectionMigrationPreservesPrecedence() {
        XCTAssertEqual(
            CameraGridSelectionMigration.resolve(
                overlaySlotRawValue: 3,
                presetRawValue: CameraGridPreset.fourByFour.rawValue,
                legacyEnabled: true
            ),
            CameraGridSelectionState(preset: .off, overlaySlot: .three)
        )
        XCTAssertEqual(
            CameraGridSelectionMigration.resolve(
                overlaySlotRawValue: nil,
                presetRawValue: CameraGridPreset.fourByFour.rawValue,
                legacyEnabled: false
            ),
            CameraGridSelectionState(preset: .fourByFour, overlaySlot: nil)
        )
    }
}
