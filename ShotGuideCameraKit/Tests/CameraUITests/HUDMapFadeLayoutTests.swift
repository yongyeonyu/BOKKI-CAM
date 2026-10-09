import CameraUI
import Foundation
import XCTest

final class HUDMapFadeLayoutTests: XCTestCase {
    func testHUDVPT1009DockProjectsToActualVideoEdgesForSavedPositionsAndScale() {
        for (canvas, video) in [
            (CGSize(width: 440, height: 956), CGRect(x: 0, y: 87, width: 440, height: 782)),
            (CGSize(width: 375, height: 812), CGRect(x: 0, y: 72.666, width: 375, height: 666.667)),
            (CGSize(width: 956, height: 440), CGRect(x: 87, y: 0, width: 782, height: 440))
        ] {
            for scale in [0.55, 1.0, 1.6] {
                let layoutHeight = canvas.height * 0.18 * scale
                let height = video.height * 0.18 * scale
                let limits = HUDMapFadeLayout.verticalCenterLimits(cardHeight: layoutHeight, canvasSize: canvas)
                for y in [0, limits.lowerBound] {
                    let center = HUDMapFadeLayout.previewCenterY(normalizedCenterY: y,
                        cardHeight: height, canvasSize: canvas, videoBounds: video, layoutCardHeight: layoutHeight)
                    XCTAssertEqual(center - height / 2, video.minY, accuracy: 1e-8)
                }
                for y in [1, limits.upperBound] {
                    let center = HUDMapFadeLayout.previewCenterY(normalizedCenterY: y,
                        cardHeight: height, canvasSize: canvas, videoBounds: video, layoutCardHeight: layoutHeight)
                    XCTAssertEqual(center + height / 2, video.maxY, accuracy: 1e-8)
                }
            }
        }
        // Original screenshot positions must dock without rewriting preferences.
        let canvas = CGSize(width: 440, height: 956)
        let video = CGRect(x: 0, y: 87, width: 440, height: 782)
        for (y, top) in [(0.0970807853, true), (0.799377749, false)] {
            let layoutHeight = canvas.height * 0.18
            let height = video.height * 0.18
            let center = HUDMapFadeLayout.previewCenterY(normalizedCenterY: y,
                cardHeight: height, canvasSize: canvas, videoBounds: video, layoutCardHeight: layoutHeight)
            XCTAssertEqual(center + (top ? -height / 2 : height / 2),
                           top ? video.minY : video.maxY, accuracy: 1e-8)
        }
    }

    func testHUDVPT1009DragUsesDisplayedIntervalAndCannotPassVideoEdges() {
        let canvas = CGSize(width: 440, height: 956)
        let video = CGRect(x: 0, y: 87, width: 440, height: 782)
        let layoutHeight = canvas.height * 0.18
            let height = video.height * 0.18
        let limits = HUDMapFadeLayout.verticalCenterLimits(cardHeight: layoutHeight, canvasSize: canvas)
        let origin = (limits.lowerBound + limits.upperBound) / 2
        let start = HUDMapFadeLayout.previewCenterY(normalizedCenterY: origin,
            cardHeight: height, canvasSize: canvas, videoBounds: video, layoutCardHeight: layoutHeight)
        for translation: CGFloat in [-2000, -30, 30, 2000] {
            let y = origin + HUDMapFadeLayout.previewDragDeltaY(translation: translation,
                cardHeight: height, canvasSize: canvas, videoBounds: video, layoutCardHeight: layoutHeight)
            let center = HUDMapFadeLayout.previewCenterY(normalizedCenterY: y,
                cardHeight: height, canvasSize: canvas, videoBounds: video, layoutCardHeight: layoutHeight)
            XCTAssertGreaterThanOrEqual(center - height / 2, video.minY - 1e-8)
            XCTAssertLessThanOrEqual(center + height / 2, video.maxY + 1e-8)
            if abs(translation) == 30 { XCTAssertEqual(center - start, translation, accuracy: 1e-8) }
        }
    }

    func testHUDPOS1004DockedBackgroundFadesOnlyTowardCamera() {
        let bottom = HUDMapFadeLayout.backgroundStops(for: .bottom)
        let top = HUDMapFadeLayout.backgroundStops(for: .top)
        XCTAssertEqual(bottom.first?.alpha, 0)
        XCTAssertEqual(alpha(bottom, at: 7.0 / 12), 1, accuracy: 1e-8)
        XCTAssertEqual(alpha(top, at: 5.0 / 12), 1, accuracy: 1e-8)
        XCTAssertEqual(top.last?.alpha, 0)
        XCTAssertFalse(HUDMapFadeLayout.Placement.floating.hasBackground)
        XCTAssertTrue(HUDMapFadeLayout.backgroundStops(for: .floating).allSatisfy { $0.alpha == 0 })
        for placement in [HUDMapFadeLayout.Placement.bottom, .top, .floating] {
            let stops = HUDMapFadeLayout.featureStops(for: placement)
            for location: CGFloat in [0.3, 0.5, 0.7] {
                XCTAssertEqual(alpha(stops, at: location), 1, accuracy: 1e-8)
            }
            XCTAssertEqual(stops.first?.location, 0)
            XCTAssertEqual(stops.last?.location, 1)
            XCTAssertTrue(zip(stops, stops.dropFirst()).allSatisfy { $0.location < $1.location })
        }
    }

    func testHUDDIM1009NarrowMapHasWideSymmetricSurroundAndClearOuterEdges() {
        let card = CGSize(width: 220, height: 100)
        XCTAssertEqual(HUDMapFadeLayout.renderSize(for: card), CGSize(width: 550, height: 600))
        XCTAssertEqual(HUDMapFadeLayout.cardFrame(in: card), CGRect(x: 165, y: 250, width: 220, height: 100))
        XCTAssertEqual(HUDMapFadeLayout.featureRenderSize(for: card), CGSize(width: 330, height: 250))
        XCTAssertEqual(HUDMapFadeLayout.featureFrame(in: card), CGRect(x: 110, y: 175, width: 330, height: 250))
        XCTAssertEqual(HUDMapFadeLayout.renderFrame(for: CGRect(x: 110, y: 400, width: 220, height: 100)),
                       CGRect(x: -55, y: 150, width: 550, height: 600))
        let horizontal = HUDMapFadeLayout.horizontalStops
        XCTAssertEqual(alpha(horizontal, at: 0), 0)
        XCTAssertEqual(alpha(horizontal, at: 1), 0)
        XCTAssertEqual(alpha(horizontal, at: 1.0 / 12), 0.5, accuracy: 1e-8)
        XCTAssertEqual(alpha(horizontal, at: 11.0 / 12), 0.5, accuracy: 1e-8)
        for x: CGFloat in [1.0 / 6, 0.4, 0.5, 5.0 / 6] {
            XCTAssertEqual(alpha(horizontal, at: x), 1, accuracy: 1e-8)
        }
        let bottom = HUDMapFadeLayout.backgroundStops(for: .bottom)
        let top = HUDMapFadeLayout.backgroundStops(for: .top)
        // Both dock directions retain a faint tail outside the feature viewport.
        XCTAssertGreaterThan(alpha(bottom, at: 0.06), 0)
        XCTAssertGreaterThan(alpha(top, at: 0.94), 0)
        for t: CGFloat in [0, 0.06, 0.15, 0.3, 0.5, 0.7, 0.85, 1] {
            XCTAssertEqual(alpha(bottom, at: t), alpha(top, at: 1 - t), accuracy: 1e-8)
        }
        let floating = HUDMapFadeLayout.featureStops(for: .floating)
        XCTAssertEqual(alpha(floating, at: 0), 0)
        XCTAssertEqual(alpha(floating, at: 1), 0)
        XCTAssertEqual(alpha(floating, at: 0.15), 0.5, accuracy: 1e-8)
        XCTAssertEqual(alpha(floating, at: 0.85), 0.5, accuracy: 1e-8)
    }

    func testHUDSOF1009DimmingHasGentleEndpointsAndWiderSpreadThanMapFeatures() {
        let background = HUDMapFadeLayout.horizontalBackgroundStops
        XCTAssertEqual(alpha(background, at: 0), 0)
        XCTAssertEqual(alpha(background, at: 1), 0)
        // Half-opacity remains outside the core, with a visible faint surround farther out.
        XCTAssertEqual(alpha(background, at: 0.18), 0.48, accuracy: 0.02)
        XCTAssertEqual(alpha(background, at: 0.82), 0.48, accuracy: 0.02)
        XCTAssertEqual(alpha(background, at: 0.06), 0.045, accuracy: 0.01)
        XCTAssertEqual(alpha(background, at: 0.3), 1, accuracy: 1e-8)
        XCTAssertGreaterThan(alpha(background, at: 0.299), 0.999)
        let leadingSlope = background[1].alpha / background[1].location
        XCTAssertLessThan(leadingSlope, 0.04, "The camera-side edge must begin gently")
        XCTAssertTrue(zip(background, background.dropFirst()).allSatisfy { $0.location < $1.location })
        for size in [CGSize(width: 220, height: 100), CGSize(width: 540, height: 54)] {
            let composite = HUDMapFadeLayout.renderSize(for: size)
            let features = HUDMapFadeLayout.featureFrame(in: size)
            let core = HUDMapFadeLayout.cardFrame(in: size)
            XCTAssertEqual(features.midX, core.midX, accuracy: 1e-8)
            XCTAssertEqual(features.midY, core.midY, accuracy: 1e-8)
            XCTAssertEqual(features.size, HUDMapFadeLayout.featureRenderSize(for: size))
            XCTAssertGreaterThan(features.minX, 0)
            XCTAssertGreaterThan(features.minY, 0)
            XCTAssertLessThan(features.maxX, composite.width)
            XCTAssertLessThan(features.maxY, composite.height)
        }
    }

    func testHUDTAL1009FaintTailReachesRedLineWithoutExtendingOpaqueBody() {
        let bottom = HUDMapFadeLayout.backgroundStops(for: .bottom)
        let top = HUDMapFadeLayout.backgroundStops(for: .top)
        // The user's red line is about 1.3 card heights beyond the core's top.
        let redLine: CGFloat = (2.5 - 1.3) / 6
        XCTAssertTrue((0.04...0.08).contains(alpha(bottom, at: redLine)))
        XCTAssertEqual(alpha(bottom, at: redLine), alpha(top, at: 1 - redLine), accuracy: 1e-8)
        let faintDistances = (0...2_500).compactMap { step -> CGFloat? in
            let distance = CGFloat(step) / 1_000
            return (0.01...0.10).contains(alpha(bottom, at: (2.5 - distance) / 6)) ? distance : nil
        }
        XCTAssertGreaterThan((faintDistances.last ?? 0) - (faintDistances.first ?? 0), 0.7,
            "The 1–10% tail must span a substantial distance rather than vanish at the outer edge")
        XCTAssertLessThan(alpha(bottom, at: 2.5 / 6), 0.75, "The core's start stays translucent")
        XCTAssertEqual(alpha(bottom, at: (2.5 + 0.8) / 6), 1, accuracy: 1e-8,
            "Full opacity starts at its existing location inside the core")
        XCTAssertEqual(alpha(bottom, at: 0), 0)
    }

    private func alpha(_ stops: [HUDMapFadeLayout.Stop], at location: CGFloat) -> CGFloat {
        for (a, b) in zip(stops, stops.dropFirst()) where location >= a.location && location <= b.location {
            return a.alpha + (b.alpha - a.alpha) * (location - a.location) / (b.location - a.location)
        }
        return location < (stops.first?.location ?? 0) ? (stops.first?.alpha ?? 0) : (stops.last?.alpha ?? 0)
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
            XCTAssertEqual(media.lowerBound * canvas.height - height / 2, 0, accuracy: 1e-10)
            XCTAssertEqual(media.upperBound * canvas.height + height / 2, canvas.height, accuracy: 1e-10)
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
