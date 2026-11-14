import CoreGraphics
import XCTest
@testable import CameraUI

/// AUDIT1113 (C2): the save-format and status/settings capsules must be on screen for every top inset.
final class CameraTopChromePlacementTests: XCTestCase {
    func testInsetTable() {
        // 0: home-button phone, status bar hidden (SE 2/3) or iPad compatibility window.
        // 20: old status bar height. 44: iPhone 11 Pro (notch). 47: notch phones (12-14, 16e).
        // 59: Dynamic Island (14 Pro-16). 62: Dynamic Island (16 Pro / Pro Max and later Pro Max).
        let table: [(CGFloat, CameraTopChromePlacement)] = [
            (0, .ownRow(height: 52)),
            (20, .ownRow(height: 52)),
            (44, .liftedAboveActionRow(lift: 46)),
            (47, .liftedAboveActionRow(lift: 46)),
            (59, .liftedAboveActionRow(lift: 46)),
            (62, .liftedAboveActionRow(lift: 46)),
        ]
        for (inset, expected) in table {
            XCTAssertEqual(CameraTopChromePlacement.resolve(topInset: inset), expected, "inset \(inset)")
        }
    }

    func testLiftedPlacementIsTodaysLayout() {
        // FMTTAP1101 lifted both capsules 46 pt and added nothing to the chrome: notch and Island phones keep it.
        XCTAssertEqual(CameraTopChromePlacement.standardLift, .liftedAboveActionRow(lift: 46))
        XCTAssertEqual(CameraTopChromePlacement.standardLift.addedChromeHeight, 0)
        for inset: CGFloat in [44, 47, 50, 59, 62] {
            XCTAssertEqual(CameraTopChromePlacement.resolve(topInset: inset).addedChromeHeight, 0, "inset \(inset)")
        }
    }

    func testThresholdIsCapsulePlusGapMinusOverhang() {
        XCTAssertEqual(CameraTopChromePlacement.minimumLiftInset(), 44)
        XCTAssertEqual(CameraTopChromePlacement.resolve(topInset: 43.5), .ownRow(height: 52))
        XCTAssertEqual(CameraTopChromePlacement.resolve(topInset: 44), .liftedAboveActionRow(lift: 46))
        // The rule follows its inputs: a 28 pt capsule with a 6 pt gap fits from 32 pt.
        XCTAssertEqual(CameraTopChromePlacement.resolve(topInset: 31, capsuleHeight: 28, gapAboveActionRow: 6),
                       .ownRow(height: 52))
        XCTAssertEqual(CameraTopChromePlacement.resolve(topInset: 32, capsuleHeight: 28, gapAboveActionRow: 6),
                       .liftedAboveActionRow(lift: 34))
    }

    func testOwnRowMeetsMinimumTouchTargetAndIsOnScreen() {
        guard case .ownRow(let height) = CameraTopChromePlacement.resolve(topInset: 0) else {
            return XCTFail("inset 0 must use its own row")
        }
        XCTAssertGreaterThanOrEqual(CameraTopChromePlacement.ownRowControlHeight, BokkiHitTarget.minimum)
        XCTAssertEqual(height, BokkiHitTarget.minimum + BokkiHitTarget.spacing)
        XCTAssertEqual(CameraTopChromePlacement.resolve(topInset: 0).addedChromeHeight, height)
    }

    func testInvalidInsetsUseTheRow() {
        XCTAssertEqual(CameraTopChromePlacement.resolve(topInset: -1), .ownRow(height: 52))
        XCTAssertEqual(CameraTopChromePlacement.resolve(topInset: .nan), .ownRow(height: 52))
        XCTAssertEqual(CameraTopChromePlacement.resolve(topInset: .infinity), .ownRow(height: 52))
    }
}

/// AUDIT1113 (C2 follow-up): the shutter must end on screen when there is no home indicator.
final class CameraBottomControlsLiftTests: XCTestCase {
    func testInsetTable() {
        // 0: iPhone SE / iPad compatibility window. 20, 21: just under the 22 pt that keeps today's geometry.
        // 34: home-indicator phones (iPhone 11 Pro, 18 Pro Max), which must not move.
        let table: [(CGFloat, CGFloat)] = [(0, 22), (20, 2), (21, 1), (22, 0), (34, 0)]
        for (inset, expected) in table {
            XCTAssertEqual(CameraBottomControlsLift.lift(bottomInset: inset), expected, "inset \(inset)")
        }
    }

    func testThresholdIsShutterOverhangPlusClearance() {
        XCTAssertEqual(CameraBottomControlsLift.shutterHeight, 82)
        XCTAssertEqual(CameraBottomControlsLift.minimumClearance, BokkiSpacing.md)
        XCTAssertEqual(CameraBottomControlsLift.minimumUnliftedInset(), 22)
        // The shutter's bottom edge sits `minimumClearance` above the screen edge after the lift.
        for inset: CGFloat in [0, 10, 20] {
            let lift = CameraBottomControlsLift.lift(bottomInset: inset)
            let shutterBottomBelowCanvas = 82 / 2 - 27 - lift
            XCTAssertEqual(inset - shutterBottomBelowCanvas, 8, "inset \(inset)")
        }
        // A smaller shutter needs less: a 54 pt shutter never overhangs, so only the clearance can lift it.
        XCTAssertEqual(CameraBottomControlsLift.lift(bottomInset: 0, shutterHeight: 54), 8)
    }

    func testInvalidInsetsLiftFully() {
        XCTAssertEqual(CameraBottomControlsLift.lift(bottomInset: -5), 22)
        XCTAssertEqual(CameraBottomControlsLift.lift(bottomInset: .nan), 22)
        XCTAssertEqual(CameraBottomControlsLift.lift(bottomInset: .infinity), 22)
    }
}
