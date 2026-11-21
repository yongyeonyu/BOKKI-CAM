import CoreGraphics
import XCTest
@testable import CameraUI

final class UISweepOcclusionTests: XCTestCase {
    private let screen = CGRect(x: 0, y: 0, width: 375, height: 812)
    private let promptBand = CGRect(x: 0, y: 500, width: 375, height: 200)
    private let cameraBox = CGRect(x: 0, y: 100, width: 375, height: 400)
    private let gear = UISweepTarget(id: "shotguide.creator.reader.settings",
                                     frame: CGRect(x: 280, y: 650, width: 44, height: 44), layerID: "creatorPrompt")

    /// The 11/21 bug: the free-PiP preview (6.5) took touches over the camera box and the prompt band.
    func testPreviewOverThePromptBandBlocksThePromptControls() {
        let layers = [
            UISweepLayer(id: "preview", zIndex: 6.5, hitRects: [cameraBox.union(promptBand)]),
            UISweepLayer(id: "creatorPrompt", zIndex: 6, hitRects: [promptBand])
        ]
        XCTAssertEqual(UISweepOcclusion.blockers(for: gear, layers: layers), ["preview"])
    }

    /// The fix: the preview takes touches on the camera box and the PiP only.
    func testPreviewLimitedToTheCameraBoxAndPiPLeavesThePromptFree() {
        let pip = CGRect(x: 20, y: 520, width: 90, height: 120)
        let layers = [
            UISweepLayer(id: "preview", zIndex: 6.5, hitRects: [cameraBox, pip]),
            UISweepLayer(id: "creatorPrompt", zIndex: 6, hitRects: [promptBand])
        ]
        XCTAssertEqual(UISweepOcclusion.blockers(for: gear, layers: layers), [])
        // A PiP dragged onto the gear does cover it.
        let onGear = UISweepLayer(id: "preview", zIndex: 6.5, hitRects: [cameraBox, gear.frame.insetBy(dx: -10, dy: -10)])
        XCTAssertEqual(UISweepOcclusion.blockers(for: gear, layers: [onGear, layers[1]]), ["preview"])
    }

    func testLayersBelowOrTheControlsOwnLayerNeverBlock() {
        let layers = [
            UISweepLayer(id: "preview", zIndex: 0, hitRects: [screen]),
            UISweepLayer(id: "creatorPrompt", zIndex: 6, hitRects: [screen])
        ]
        XCTAssertEqual(UISweepOcclusion.blockers(for: gear, layers: layers), [])
    }

    func testBlockersComeTopmostFirstAndAnUnknownLayerIsBelowEverything() {
        let shutter = UISweepTarget(id: "shotguide.capture", frame: CGRect(x: 150, y: 700, width: 74, height: 74),
                                    layerID: "unregistered")
        let layers = [
            UISweepLayer(id: "depthMonitor", zIndex: 6, hitRects: [CGRect(x: 140, y: 690, width: 120, height: 120)]),
            UISweepLayer(id: "settingsOverlay", zIndex: 30, hitRects: [screen])
        ]
        XCTAssertEqual(UISweepOcclusion.blockers(for: shutter, layers: layers), ["settingsOverlay", "depthMonitor"])
    }

    func testAnEmptyFrameIsNotJudged() {
        let hidden = UISweepTarget(id: "x", frame: .zero, layerID: "controls")
        XCTAssertEqual(UISweepOcclusion.blockers(for: hidden, layers: [UISweepLayer(id: "a", zIndex: 9, hitRects: [screen])]), [])
    }

    func testControlsMapToTheirLayers() {
        XCTAssertEqual(UISweepOcclusion.layerID(forControl: "shotguide.creator.reader.editMenu"), "creatorPrompt")
        XCTAssertEqual(UISweepOcclusion.layerID(forControl: "shotguide.camera.sensorMenu.back"), "sensorMenu")
        XCTAssertEqual(UISweepOcclusion.layerID(forControl: "shotguide.camera.dual.layout"), "subWidget")
        XCTAssertEqual(UISweepOcclusion.layerID(forControl: "shotguide.camera.lut"), "controls")
    }
}
