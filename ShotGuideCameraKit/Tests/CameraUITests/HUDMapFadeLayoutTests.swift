import CameraUI
import Foundation
import XCTest

final class HUDMapFadeLayoutTests: XCTestCase {
    func testHUDPOS1004DockedBackgroundFadesOnlyTowardCamera() {
        let bottom = HUDMapFadeLayout.backgroundStops(for: .bottom)
        let top = HUDMapFadeLayout.backgroundStops(for: .top)
        XCTAssertEqual(bottom.first?.alpha, 0)
        XCTAssertEqual(bottom.last?.alpha, 1)
        XCTAssertTrue(zip(bottom, bottom.dropFirst()).allSatisfy { $0.alpha <= $1.alpha })
        XCTAssertEqual(top.first?.alpha, 1)
        XCTAssertEqual(top.last?.alpha, 0)
        XCTAssertTrue(zip(top, top.dropFirst()).allSatisfy { $0.alpha >= $1.alpha })
        XCTAssertFalse(HUDMapFadeLayout.Placement.floating.hasBackground)
        XCTAssertTrue(HUDMapFadeLayout.backgroundStops(for: .floating).allSatisfy { $0.alpha == 0 })
        XCTAssertTrue(HUDMapFadeLayout.featureStops(for: .floating).allSatisfy { $0.alpha == 1 })
        for placement in [HUDMapFadeLayout.Placement.bottom, .top, .floating] {
            let stops = HUDMapFadeLayout.featureStops(for: placement)
            XCTAssertEqual(stops.first?.location, 0)
            XCTAssertEqual(stops.last?.location, 1)
            XCTAssertTrue(zip(stops, stops.dropFirst()).allSatisfy { $0.location < $1.location })
        }
    }

    func testHUDPOS1004PlacementMatchesScaledPortraitLandscapeAndResizedBounds() {
        for canvas in [CGSize(width: 390, height: 844), CGSize(width: 844, height: 390)] {
            for scale in [0.55, 1.0, 1.6] {
                let height = canvas.height * 0.18 * scale
                let limits = HUDMapFadeLayout.verticalCenterLimits(cardHeight: height, canvasSize: canvas)
                let enlarged = HUDMapFadeLayout.verticalCenterLimits(cardHeight: height * 4,
                    canvasSize: CGSize(width: canvas.width * 4, height: canvas.height * 4))
                XCTAssertEqual(limits.lowerBound, enlarged.lowerBound, accuracy: 0.000001)
                XCTAssertEqual(limits.upperBound, enlarged.upperBound, accuracy: 0.000001)
                XCTAssertEqual(HUDMapFadeLayout.placement(normalizedCenterY: 1, verticalLimits: limits), .bottom)
                XCTAssertEqual(HUDMapFadeLayout.placement(normalizedCenterY: 0, verticalLimits: limits), .top)
                XCTAssertEqual(HUDMapFadeLayout.placement(normalizedCenterY: limits.lowerBound, verticalLimits: limits), .top)
                XCTAssertEqual(HUDMapFadeLayout.placement(normalizedCenterY: limits.upperBound, verticalLimits: limits), .bottom)
                XCTAssertEqual(HUDMapFadeLayout.placement(normalizedCenterY: (limits.lowerBound + limits.upperBound) / 2, verticalLimits: limits), .floating)
            }
        }
    }

    func testHUDPOS1004InvalidCanvasHasSafeLimits() {
        for canvas in [CGSize.zero, CGSize(width: 0, height: 100), CGSize(width: 100, height: CGFloat.infinity)] {
            XCTAssertEqual(HUDMapFadeLayout.verticalCenterLimits(cardHeight: 100, canvasSize: canvas), 0.5...0.5)
        }
    }

    func testMAPEXP1004MediaDockUsesVideoEdgesWithoutChangingPreviewClearances() {
        for canvas in [CGSize(width: 1080, height: 1920), CGSize(width: 1920, height: 1080)] {
            let height = canvas.height * 0.18
            let preview = HUDMapFadeLayout.verticalCenterLimits(cardHeight: height, canvasSize: canvas)
            let media = HUDMapFadeLayout.verticalCenterLimits(cardHeight: height, canvasSize: canvas, canvas: .media)
            let unit = min(canvas.width, canvas.height) / 390
            XCTAssertEqual(preview.upperBound, (canvas.height - max(170 * unit, height / 2 + 6 * unit)) / canvas.height, accuracy: 1e-10)
            XCTAssertEqual(media.upperBound, (canvas.height - height / 2 - 6 * unit) / canvas.height, accuracy: 1e-10)
            for (input, expected) in [(0.0, media.lowerBound), (1.0, media.upperBound),
                (preview.lowerBound, media.lowerBound), (preview.upperBound, media.upperBound),
                ((preview.lowerBound + preview.upperBound) / 2, (preview.lowerBound + preview.upperBound) / 2),
                (0.45, 0.45)] {
                XCTAssertEqual(HUDMapFadeLayout.mediaCenterY(normalizedCenterY: input,
                    cardHeight: height, canvasSize: canvas), expected, accuracy: 1e-10)
            }
            // The observed user18 map at0.822 was pulled onto Acceleration/Distance.
            let center = HUDMapFadeLayout.mediaCenterY(normalizedCenterY: 0.8221757,
                cardHeight: height, canvasSize: canvas) * canvas.height
            XCTAssertGreaterThan(center - height / 2, canvas.height * 0.70)
        }
        XCTAssertEqual(HUDMapFadeLayout.mediaCenterY(normalizedCenterY: 1,
            cardHeight: 10, canvasSize: .zero), 0.5)
    }

    func testMAPEXP1004LandscapeFooterAndMarkerRespectBothCanvasAxes() {
        let portrait = CGSize(width: 540, height: 960 * 0.18)
        let landscape = CGSize(width: 540, height: (540 * 1080 / 1920) * 0.18)
        let p = HUDMapFadeLayout.decorationScale(cardSize: portrait)
        let l = HUDMapFadeLayout.decorationScale(cardSize: landscape)
        XCTAssertEqual(p, 540 / 390, accuracy: 1e-10)
        XCTAssertLessThan(l, p * 0.4)
        XCTAssertLessThan(31 * l, landscape.height / 2)
        XCTAssertEqual(HUDMapFadeLayout.decorationScale(cardSize:
            CGSize(width: landscape.width * 4, height: landscape.height * 4)), l * 4, accuracy: 1e-10)
        XCTAssertEqual(HUDMapFadeLayout.decorationScale(cardSize: .zero), 0.01)
    }
}
