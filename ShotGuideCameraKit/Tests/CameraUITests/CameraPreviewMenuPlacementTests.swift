import CameraUI
import CameraContracts
import CameraOverlayCore
import Foundation
import XCTest

final class CameraPreviewMenuPlacementTests: XCTestCase {
    func testOrdinaryPreviewRetainsBothCornerInsets() {
        let frame = CGRect(x: 17, y: 120, width: 360, height: 620)
        for atTop in [false, true] {
            let center = CameraPreviewMenuPlacement.center(in: frame, atTop: atTop)
            let control = CGRect(x: center.x - 22, y: center.y - 22, width: 44, height: 44)
            XCTAssertTrue(frame.contains(control))
            XCTAssertEqual(frame.maxX - control.maxX, 4)
            XCTAssertEqual(atTop ? control.minY - frame.minY : frame.maxY - control.maxY, 4)
        }
    }

    func testCreatorFullScreenMenuAvoidsPromptAndCaptureRailAcrossLayoutsAndRotations() {
        for size in [CGSize(width: 375, height: 724), CGSize(width: 440, height: 881),
                     CGSize(width: 724, height: 375), CGSize(width: 881, height: 440)] {
            let chrome = CameraUILayoutSnapshot(size: size, safeTop: 0, safeBottom: 0,
                bottomControlsHeight: 182)
            let available = NormalizedRect(x: 0, y: Double(chrome.previewTop / size.height), width: 1,
                height: Double((chrome.bottomControlsTop - chrome.previewTop) / size.height))
            func pixels(_ rect: NormalizedRect) -> CGRect {
                CGRect(x: rect.x * size.width, y: rect.y * size.height,
                       width: rect.width * size.width, height: rect.height * size.height)
            }
            for layout in CreatorPromptLayout.allCases {
                for pose in [CameraPhysicalOrientation.portrait, .landscapeLeft, .landscapeRight] {
                    let rotation: Double = pose == .landscapeLeft ? 90 : (pose == .landscapeRight ? 270 : 0)
                    let geometry = CreatorPromptLayoutEngine().geometry(for: layout, in: available,
                        physicalOrientation: pose, contentRotationDegrees: rotation, promptFraction: 0.55)
                    let camera = pixels(geometry.camera)
                    let prompt = pixels(geometry.prompt)
                    let center = CameraPreviewMenuPlacement.center(in: CGRect(origin: .zero, size: size),
                        availableFrame: camera)
                    let control = CGRect(x: center.x - 22, y: center.y - 22, width: 44, height: 44)
                    XCTAssertTrue(camera.contains(control), "\(size), \(layout), \(pose): \(control) in \(camera)")
                    XCTAssertFalse(control.intersects(prompt))
                    XCTAssertLessThan(control.maxY, chrome.bottomControlsTop)
                }
            }
        }
    }

    func testVisibleIntersectionAndSmallPaneKeepFullTouchTargetCentered() {
        let center = CameraPreviewMenuPlacement.center(
            in: CGRect(x: -15, y: -40, width: 440, height: 900),
            availableFrame: CGRect(x: 10, y: 140, width: 350, height: 280))
        XCTAssertEqual(center, CGPoint(x: 334, y: 394))
        XCTAssertEqual(CameraPreviewMenuPlacement.center(in: CGRect(x: 10, y: 20, width: 48, height: 48)),
                       CGPoint(x: 34, y: 44))
    }

    /// NIGHT1123: iPhone 18 Pro Max sweep — the reader began at 551.6 pt, inside the camera pane, and covered
    /// the button at 546...590.
    func testButtonMovesAboveAReaderThatOverlapsThePaneBottom() {
        let pane = CGRect(x: 0, y: 160, width: 440, height: 434)
        let reader = CGRect(x: 0, y: 551.6, width: 440, height: 232.4)
        let area = CameraPreviewMenuPlacement.area(pane, clearOf: reader)
        XCTAssertEqual(area.maxY, 551.6, accuracy: 0.001)
        let center = CameraPreviewMenuPlacement.center(in: CGRect(x: 0, y: 0, width: 440, height: 956), availableFrame: area)
        let control = CGRect(x: center.x - 22, y: center.y - 22, width: 44, height: 44)
        XCTAssertFalse(control.intersects(reader))
        XCTAssertTrue(pane.contains(control))
    }

    func testButtonMovesAboveAReaderThatEndsJustAboveThePaneBottom() {
        // RELREVIEW1123: a user-placed reader ending 10 pt above the pane bottom still covers the button.
        let pane = CGRect(x: 0, y: 160, width: 440, height: 434)
        let reader = CGRect(x: 0, y: 500, width: 440, height: 84)
        let area = CameraPreviewMenuPlacement.area(pane, clearOf: reader)
        XCTAssertEqual(area.maxY, 500, accuracy: 0.001)
        let center = CameraPreviewMenuPlacement.center(in: CGRect(x: 0, y: 0, width: 440, height: 956), availableFrame: area)
        XCTAssertFalse(CGRect(x: center.x - 22, y: center.y - 22, width: 44, height: 44).intersects(reader))
    }

    func testPaneIsKeptWhenTheReaderIsElsewhereOrLeavesNoRoom() {
        let pane = CGRect(x: 0, y: 160, width: 440, height: 434)
        XCTAssertEqual(CameraPreviewMenuPlacement.area(pane, clearOf: CGRect(x: 0, y: 600, width: 440, height: 200)), pane)
        XCTAssertEqual(CameraPreviewMenuPlacement.area(pane, clearOf: .zero), pane)
        // A reader covering nearly the whole pane leaves no room for a 44 pt button: keep the pane.
        XCTAssertEqual(CameraPreviewMenuPlacement.area(pane, clearOf: CGRect(x: 0, y: 180, width: 440, height: 500)), pane)
        // A reader at the top (not reaching the pane bottom) is not trimmed here.
        XCTAssertEqual(CameraPreviewMenuPlacement.area(pane, clearOf: CGRect(x: 0, y: 200, width: 440, height: 100)), pane)
    }
}
