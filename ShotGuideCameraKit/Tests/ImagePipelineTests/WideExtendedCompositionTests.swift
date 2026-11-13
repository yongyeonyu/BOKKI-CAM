import XCTest
import CameraCore
import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers
@testable import ImagePipeline

// WIDEBIG1112: a synthetic scene rendered at two fields of view. World units are
// pixels of the expected canvas: the wide shows the middle at 1 unit per pixel,
// the ultra-wide shows everything at `ratio` units per pixel.
final class WideExtendedCompositionTests: XCTestCase {
    private let context = CIContext(options: [.cacheIntermediates: false])
    private let wideWidth = 240
    private let wideHeight = 180
    private let worldWidth = 480.0
    private let worldHeight = 360.0

    func testCompositeHasCanvasSizeKeepsWidePixelsAndFillsSurroundFromUltraWide() throws {
        let wide = try makeWide()
        let ultraWide = try makeUltraWide()
        let composite = try WideExtendedCompositionCore(context: context).compose(
            wide: CIImage(cgImage: wide), ultraWide: CIImage(cgImage: ultraWide), zoomRatio: 2
        )
        let diagnostics = composite.diagnostics
        XCTAssertEqual(diagnostics.canvasWidth, 480)
        XCTAssertEqual(diagnostics.canvasHeight, 360)
        XCTAssertEqual(diagnostics.wideOriginX, 120)
        XCTAssertEqual(diagnostics.wideOriginY, 90)
        XCTAssertEqual(diagnostics.wideWidth, wideWidth)
        XCTAssertEqual(diagnostics.wideHeight, wideHeight)
        XCTAssertEqual(diagnostics.appliedScale, 1)
        XCTAssertTrue(diagnostics.usedRegistration, "confidence \(diagnostics.confidence)")
        XCTAssertEqual(diagnostics.shiftX, 0, accuracy: 1)
        XCTAssertEqual(diagnostics.shiftY, 0, accuracy: 1)
        XCTAssertEqual(diagnostics.registrationScale, 1, accuracy: 0.006)
        XCTAssertEqual(diagnostics.featherPixels, 9, accuracy: 0.01)
        XCTAssertEqual(diagnostics.gainGreen, 1, accuracy: 0.03)

        let output = try pixels(composite)
        XCTAssertEqual(output.width, 480)
        XCTAssertEqual(output.height, 360)
        let widePixels = try pixels(wide)
        // Inside the feather the output is the wide shot itself.
        let inset = Int(diagnostics.featherPixels.rounded(.up)) + 1
        var centreDifference = 0
        for y in inset..<(wideHeight - inset) {
            for x in inset..<(wideWidth - inset) {
                centreDifference = max(centreDifference, difference(output, x + 120, y + 90, widePixels, x, y))
            }
        }
        XCTAssertLessThanOrEqual(centreDifference, 1)

        // Outside the wide the output is the stretched ultra-wide.
        let stretched = try pixels(CIImage(cgImage: ultraWide)
            .clampedToExtent()
            .applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: 2.0, kCIInputAspectRatioKey: 1.0])
            .cropped(to: CGRect(x: 0, y: 0, width: 480, height: 360)))
        var surroundDifference = 0
        var surroundCount = 0
        for y in 0..<360 {
            for x in 0..<480 where x < 118 || x >= 362 || y < 88 || y >= 272 {
                surroundDifference = max(surroundDifference, difference(output, x, y, stretched, x, y))
                surroundCount += 1
            }
        }
        XCTAssertGreaterThan(surroundCount, 100_000)
        XCTAssertLessThanOrEqual(surroundDifference, 6)
        // And the whole picture is the scene, with no step where the two meet.
        XCTAssertLessThan(try meanDifferenceFromScene(output, diagnostics: diagnostics, shiftX: 0, shiftY: 0), 2.5)
    }

    func testKnownShiftIsRecovered() throws {
        // The wide looks 10 px right and 6 px down of the ultra-wide's centre.
        let wide = try makeWide(shiftX: 10, shiftY: 6)
        let ultraWide = try makeUltraWide()
        let composite = try WideExtendedCompositionCore(context: context).compose(
            wide: CIImage(cgImage: wide), ultraWide: CIImage(cgImage: ultraWide), zoomRatio: 2
        )
        let diagnostics = composite.diagnostics
        XCTAssertTrue(diagnostics.usedRegistration, "confidence \(diagnostics.confidence)")
        XCTAssertEqual(diagnostics.shiftX, -10, accuracy: 1.01)
        XCTAssertEqual(diagnostics.shiftY, -6, accuracy: 1.01)
        // Only real ultra-wide pixels are kept, so the canvas loses the strips the moved
        // ultra-wide no longer covers (right and bottom here); the wide stays where it was.
        XCTAssertEqual(Double(diagnostics.canvasWidth), 470, accuracy: 1.01)
        XCTAssertEqual(Double(diagnostics.canvasHeight), 354, accuracy: 1.01)
        XCTAssertEqual(diagnostics.wideOriginX, 120)
        XCTAssertEqual(diagnostics.wideOriginY, 90)
        let output = try pixels(composite)
        XCTAssertLessThan(
            try meanDifferenceFromScene(output, diagnostics: diagnostics, shiftX: 10, shiftY: 6),
            3
        )
    }

    func testScaleDifferenceFromCalibrationIsRecovered() throws {
        // The ultra-wide really sees 3% more than the calibrated ratio says.
        let wide = try makeWide()
        let ultraWide = try makeUltraWide(ratio: 2.06)
        let composite = try WideExtendedCompositionCore(context: context).compose(
            wide: CIImage(cgImage: wide), ultraWide: CIImage(cgImage: ultraWide), zoomRatio: 2
        )
        XCTAssertTrue(composite.diagnostics.usedRegistration)
        XCTAssertEqual(composite.diagnostics.registrationScale, 2 / 2.06, accuracy: 0.006)
        // The stretched ultra-wide is larger than the calibrated canvas, so the canvas stays whole.
        XCTAssertEqual(composite.diagnostics.canvasWidth, 480)
        XCTAssertEqual(composite.diagnostics.canvasHeight, 360)
    }

    func testUltraWideExposureIsMatchedToWide() throws {
        let wide = try makeWide()
        let darker = try image(CIImage(cgImage: try makeUltraWide()).applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: 0.8, y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0, y: 0.8, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: 0.8, w: 0)
        ]), width: 240, height: 180)
        let composite = try WideExtendedCompositionCore(context: context).compose(
            wide: CIImage(cgImage: wide), ultraWide: CIImage(cgImage: darker), zoomRatio: 2
        )
        let diagnostics = composite.diagnostics
        XCTAssertTrue(diagnostics.usedRegistration, "confidence \(diagnostics.confidence)")
        XCTAssertEqual(diagnostics.gainRed, 1.25, accuracy: 0.04)
        XCTAssertEqual(diagnostics.gainGreen, 1.25, accuracy: 0.04)
        XCTAssertEqual(diagnostics.gainBlue, 1.25, accuracy: 0.04)
        XCTAssertLessThan(
            try meanDifferenceFromScene(try pixels(composite), diagnostics: diagnostics, shiftX: 0, shiftY: 0),
            4
        )
    }

    func testSeamHasNoStepWhenRegistrationAndExposureCannotHelp() throws {
        // Two flat frames: nothing to register, and the gain clamp leaves a real difference.
        let wide = try flat(0.8, width: wideWidth, height: wideHeight)
        let ultraWide = try flat(0.3, width: wideWidth, height: wideHeight)
        let composite = try WideExtendedCompositionCore(context: context).compose(
            wide: CIImage(cgImage: wide), ultraWide: CIImage(cgImage: ultraWide), zoomRatio: 2
        )
        let diagnostics = composite.diagnostics
        XCTAssertFalse(diagnostics.usedRegistration)
        XCTAssertLessThan(diagnostics.confidence, 0.25)
        XCTAssertEqual(diagnostics.shiftX, 0)
        XCTAssertEqual(diagnostics.shiftY, 0)
        XCTAssertEqual(diagnostics.featherPixels, 180 * 0.12, accuracy: 0.01)
        XCTAssertEqual(diagnostics.gainGreen, 1.55, accuracy: 0.001)
        XCTAssertEqual(diagnostics.canvasWidth, 480)
        XCTAssertEqual(diagnostics.canvasHeight, 360)

        let output = try pixels(composite)
        for (name, line) in [
            ("row", (0..<480).map { output.value($0, 180) }),
            ("column", (0..<360).map { output.value(240, $0) })
        ] {
            let largestStep = zip(line, line.dropFirst()).map { abs($0 - $1) }.max() ?? 0
            XCTAssertGreaterThan(line[line.count / 2] - line[2], 40, name)
            XCTAssertLessThanOrEqual(largestStep, 8, name)
        }
    }

    func testPixelCapScalesEverythingAndIsReported() throws {
        let wide = try makeWide()
        let ultraWide = try makeUltraWide()
        let composite = try WideExtendedCompositionCore(context: context).compose(
            wide: CIImage(cgImage: wide), ultraWide: CIImage(cgImage: ultraWide), zoomRatio: 2,
            options: WideExtendedCompositionOptions(maximumOutputPixels: 100_000)
        )
        let diagnostics = composite.diagnostics
        XCTAssertLessThanOrEqual(diagnostics.canvasWidth * diagnostics.canvasHeight, 100_000)
        XCTAssertGreaterThan(diagnostics.canvasWidth * diagnostics.canvasHeight, 95_000)
        XCTAssertLessThan(diagnostics.appliedScale, 1)
        XCTAssertEqual(diagnostics.appliedScale, Double(diagnostics.wideWidth) / Double(wideWidth), accuracy: 0.0001)
        XCTAssertEqual(
            Double(diagnostics.canvasWidth) / Double(diagnostics.wideWidth), 2, accuracy: 0.02
        )
        XCTAssertEqual(
            Double(diagnostics.canvasWidth) / Double(diagnostics.canvasHeight), 4.0 / 3.0, accuracy: 0.02
        )
        let output = try pixels(composite)
        XCTAssertEqual(output.width, diagnostics.canvasWidth)
        XCTAssertEqual(output.height, diagnostics.canvasHeight)
        // Still the same picture, only smaller.
        let scale = Double(diagnostics.canvasWidth) / worldWidth
        var total = 0.0
        var count = 0.0
        for y in stride(from: 4, to: output.height - 4, by: 3) {
            for x in stride(from: 4, to: output.width - 4, by: 3) {
                let expected = scene((Double(x) + 0.5) / scale, (Double(y) + 0.5) / scale)
                total += abs(Double(output.value(x, y)) - (expected.0 + expected.1 + expected.2) / 3 * 255)
                count += 1
            }
        }
        XCTAssertLessThan(total / count, 4)
    }

    func testProcessEncodesTheTakeAndRecordsSkew() throws {
        let take = makeTake(skewMilliseconds: 120)
        let data = [
            "take-wide": try jpeg(try makeWide()),
            "take-ultra": try jpeg(try makeUltraWide()),
            "take-tele": try jpeg(try makeWide())
        ]
        let result = try WideExtendedCompositionCore(context: context).process(
            take: take, dataByAssetID: data, calibration: nil, outputFormat: .jpeg
        )
        XCTAssertEqual(result.asset.id, "rear2-wide-extended-take")
        XCTAssertEqual(result.asset.targetFOV, .wideExtended)
        XCTAssertEqual(result.asset.referenceRole, .backWide)
        XCTAssertEqual(result.asset.sourceAssetIDs, ["take-wide", "take-ultra"])
        XCTAssertEqual(result.asset.calibrationVersion, "baseline-v1")
        XCTAssertEqual(result.asset.dimensions, MultiPhotoDimensions(width: 480, height: 360))
        XCTAssertEqual(result.asset.byteCount, result.data.count)
        XCTAssertEqual(result.diagnostics.captureSkewMilliseconds ?? 0, 120, accuracy: 0.001)
        XCTAssertEqual(result.diagnostics.fields["skew_ms"], "120.0")
        XCTAssertEqual(result.diagnostics.fields["canvas"], "480x360")
        XCTAssertEqual(result.diagnostics.fields["applied_scale"], "1.0000")
        let source = try XCTUnwrap(CGImageSourceCreateWithData(result.data as CFData, nil))
        let decoded = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertEqual(decoded.width, 480)
        XCTAssertEqual(decoded.height, 360)
    }

    func testProcessRefusesLargeSkewAndMissingLens() throws {
        let core = WideExtendedCompositionCore(context: context)
        let data = [
            "take-wide": try jpeg(try makeWide()),
            "take-ultra": try jpeg(try makeUltraWide())
        ]
        XCTAssertThrowsError(try core.process(
            take: makeTake(skewMilliseconds: 1501), dataByAssetID: data, calibration: nil, outputFormat: .jpeg
        )) { error in
            XCTAssertEqual(
                error as? WideExtendedCompositionError,
                .blocked("wide_extended_capture_skew_ms=1501")
            )
        }
        XCTAssertThrowsError(try core.process(
            take: makeTake(skewMilliseconds: 0, includesUltraWide: false),
            dataByAssetID: data, calibration: nil, outputFormat: .jpeg
        )) { error in
            XCTAssertEqual(
                error as? WideExtendedCompositionError,
                .blocked("wide_extended_role_missing_or_duplicated=backUltraWide")
            )
        }
        XCTAssertThrowsError(try core.process(
            take: makeTake(skewMilliseconds: 0), dataByAssetID: ["take-wide": data["take-wide"]!],
            calibration: nil, outputFormat: .jpeg
        )) { error in
            XCTAssertEqual(error as? WideExtendedCompositionError, .missingData(.backUltraWide))
        }
    }

    // MARK: DISTTABLE1112 lens distortion

    private func ultraWideDistortion(_ coefficients: [Double]) -> ResolvedLensDistortion {
        ResolvedLensDistortion(
            role: .backUltraWide, source: .device, coefficients: coefficients,
            referenceWidth: wideWidth, referenceHeight: wideHeight, fitResidualPixels: 0.125
        )
    }

    func testBarrelDistortedUltraWideMeetsTheWideBetterWithItsTableEntry() throws {
        let coefficients = [-0.15, 0.02, 0.0]
        let wide = CIImage(cgImage: try makeWide())
        let ultraWide = CIImage(cgImage: try makeUltraWide(distortion: coefficients))
        let core = WideExtendedCompositionCore(context: context)
        let plain = try core.compose(wide: wide, ultraWide: ultraWide, zoomRatio: 2)
        let corrected = try core.compose(
            wide: wide, ultraWide: ultraWide, zoomRatio: 2,
            distortion: WideExtendedDistortionInput(ultraWide: ultraWideDistortion(coefficients))
        )
        XCTAssertNil(plain.diagnostics.distortionSource)
        XCTAssertEqual(plain.diagnostics.fields["distortion_source"], "none")
        XCTAssertNil(plain.diagnostics.fields["distortion_ultra_wide"])
        XCTAssertEqual(corrected.diagnostics.distortionSource, "device")
        XCTAssertEqual(corrected.diagnostics.fields["distortion_source"], "device")
        XCTAssertEqual(corrected.diagnostics.fields["distortion_ultra_wide"], "-0.150000,0.020000,0.000000")
        XCTAssertEqual(corrected.diagnostics.fields["distortion_fit_residual_px"], "0.125")
        XCTAssertNil(corrected.diagnostics.fields["distortion_wide"])
        // A barrel lens keeps every corrected pixel inside the shot, so the canvas stays whole.
        XCTAssertEqual(corrected.diagnostics.canvasWidth, 480)
        XCTAssertEqual(corrected.diagnostics.canvasHeight, 360)
        XCTAssertTrue(corrected.diagnostics.usedRegistration, "confidence \(corrected.diagnostics.confidence)")
        XCTAssertEqual(corrected.diagnostics.registrationScale, 1, accuracy: 0.006)
        XCTAssertGreaterThanOrEqual(corrected.diagnostics.confidence, plain.diagnostics.confidence)

        let plainPixels = try pixels(plain), correctedPixels = try pixels(corrected)
        // The band just outside the wide is where the two lenses meet.
        let plainSeam = try seamDifferenceFromScene(plainPixels, diagnostics: plain.diagnostics)
        let correctedSeam = try seamDifferenceFromScene(correctedPixels, diagnostics: corrected.diagnostics)
        XCTAssertLessThan(correctedSeam, plainSeam * 0.6, "seam \(correctedSeam) vs \(plainSeam)")
        let plainWhole = try meanDifferenceFromScene(plainPixels, diagnostics: plain.diagnostics, shiftX: 0, shiftY: 0)
        let correctedWhole = try meanDifferenceFromScene(
            correctedPixels, diagnostics: corrected.diagnostics, shiftX: 0, shiftY: 0
        )
        XCTAssertLessThan(correctedWhole, plainWhole * 0.6, "whole \(correctedWhole) vs \(plainWhole)")
        XCTAssertLessThan(correctedWhole, 3.5)
    }

    func testNoTableEntryLeavesTheMergeUnchanged() throws {
        let wide = CIImage(cgImage: try makeWide(shiftX: 6, shiftY: -4))
        let ultraWide = CIImage(cgImage: try makeUltraWide(distortion: [-0.1, 0, 0]))
        let core = WideExtendedCompositionCore(context: context)
        let before = try core.compose(wide: wide, ultraWide: ultraWide, zoomRatio: 2)
        for input in [
            nil,
            WideExtendedDistortionInput(),
            // All-zero coefficients are no correction either.
            WideExtendedDistortionInput(ultraWide: ultraWideDistortion([0, 0, 0]))
        ] {
            let after = try core.compose(wide: wide, ultraWide: ultraWide, zoomRatio: 2, distortion: input)
            XCTAssertEqual(after.diagnostics, before.diagnostics)
            XCTAssertEqual(try pixels(after).bytes, try pixels(before).bytes)
        }
        // The encoded path: a profile without entries gives the same bytes as no profile at all.
        let take = makeTake(skewMilliseconds: 0)
        let data = [
            "take-wide": try jpeg(try makeWide()),
            "take-ultra": try jpeg(try makeUltraWide(distortion: [-0.1, 0, 0]))
        ]
        let withoutProfile = try core.process(take: take, dataByAssetID: data, calibration: nil, outputFormat: .jpeg)
        let withEmptyProfile = try core.process(
            take: take, dataByAssetID: data, calibration: .baseline, outputFormat: .jpeg
        )
        XCTAssertEqual(withEmptyProfile.data, withoutProfile.data)
        XCTAssertEqual(withEmptyProfile.diagnostics.fields, withoutProfile.diagnostics.fields)
        XCTAssertEqual(withoutProfile.diagnostics.fields["distortion_source"], "none")
    }

    func testProcessTakesTheEntryFromTheProfileAndRecordsIt() throws {
        let coefficients = [-0.15, 0.02, 0.0]
        let take = makeTake(skewMilliseconds: 0)
        let data = [
            "take-wide": try jpeg(try makeWide()),
            "take-ultra": try jpeg(try makeUltraWide(distortion: coefficients))
        ]
        let profile = MultiPhotoCalibrationProfile.baseline.withLensDistortion(
            [ultraWideDistortion(coefficients)],
            status: ["backUltraWide": "applied", "backWide": "no_entry"]
        )
        let core = WideExtendedCompositionCore(context: context)
        let plain = try core.process(take: take, dataByAssetID: data, calibration: .baseline, outputFormat: .jpeg)
        let corrected = try core.process(take: take, dataByAssetID: data, calibration: profile, outputFormat: .jpeg)
        XCTAssertEqual(corrected.diagnostics.fields["distortion_source"], "device")
        XCTAssertEqual(corrected.diagnostics.fields["distortion_ultra_wide"], "-0.150000,0.020000,0.000000")
        XCTAssertEqual(corrected.diagnostics.fields["distortion_status"], "backUltraWide:applied,backWide:no_entry")
        XCTAssertEqual(corrected.asset.dimensions, MultiPhotoDimensions(width: 480, height: 360))
        func decoded(_ data: Data) throws -> Pixels {
            let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
            return try pixels(try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil)))
        }
        XCTAssertLessThan(
            try meanDifferenceFromScene(try decoded(corrected.data), diagnostics: corrected.diagnostics, shiftX: 0, shiftY: 0),
            try meanDifferenceFromScene(try decoded(plain.data), diagnostics: plain.diagnostics, shiftX: 0, shiftY: 0) * 0.7
        )
    }

    func testPincushionCorrectionCutsTheEdgeThatHoldsNoRealPixels() throws {
        // Corners pushed out: straightening reads past the shot's edge, so that band is cropped away.
        let coefficients = [0.12, 0.0, 0.0]
        let wide = CIImage(cgImage: try makeWide())
        let ultraWide = CIImage(cgImage: try makeUltraWide(distortion: coefficients))
        let composite = try WideExtendedCompositionCore(context: context).compose(
            wide: wide, ultraWide: ultraWide, zoomRatio: 2,
            distortion: WideExtendedDistortionInput(ultraWide: ultraWideDistortion(coefficients))
        )
        let diagnostics = composite.diagnostics
        XCTAssertLessThan(diagnostics.canvasWidth, 480)
        XCTAssertLessThan(diagnostics.canvasHeight, 360)
        XCTAssertGreaterThan(diagnostics.canvasWidth, 440)
        XCTAssertGreaterThan(diagnostics.canvasHeight, 330)
        XCTAssertEqual(diagnostics.wideWidth, wideWidth)
        let output = try pixels(composite)
        XCTAssertEqual(output.width, diagnostics.canvasWidth)
        // Every kept pixel, the outermost included, is the scene.
        XCTAssertLessThan(try meanDifferenceFromScene(output, diagnostics: diagnostics, shiftX: 0, shiftY: 0), 3.5)
        XCTAssertLessThan(try seamDifferenceFromScene(output, diagnostics: diagnostics, inner: -1, outer: 1_000), 4)
    }

    func testWideEntryIsAppliedAndRecorded() throws {
        let coefficients = [-0.06, 0.0, 0.0]
        let wideImage = try render(
            width: wideWidth, height: wideHeight,
            originX: (worldWidth - Double(wideWidth)) / 2, originY: (worldHeight - Double(wideHeight)) / 2,
            unitsPerPixel: 1, distortion: coefficients
        )
        let ultraWide = CIImage(cgImage: try makeUltraWide())
        let entry = ResolvedLensDistortion(
            role: .backWide, source: .chart, coefficients: coefficients,
            referenceWidth: wideWidth, referenceHeight: wideHeight
        )
        let core = WideExtendedCompositionCore(context: context)
        let plain = try core.compose(wide: CIImage(cgImage: wideImage), ultraWide: ultraWide, zoomRatio: 2)
        let corrected = try core.compose(
            wide: CIImage(cgImage: wideImage), ultraWide: ultraWide, zoomRatio: 2,
            distortion: WideExtendedDistortionInput(wide: entry)
        )
        XCTAssertEqual(corrected.diagnostics.fields["distortion_source"], "chart")
        XCTAssertEqual(corrected.diagnostics.fields["distortion_wide"], "-0.060000,0.000000,0.000000")
        XCTAssertNil(corrected.diagnostics.fields["distortion_ultra_wide"])
        XCTAssertLessThan(
            try meanDifferenceFromScene(try pixels(corrected), diagnostics: corrected.diagnostics, shiftX: 0, shiftY: 0),
            try meanDifferenceFromScene(try pixels(plain), diagnostics: plain.diagnostics, shiftX: 0, shiftY: 0)
        )
    }

    // MARK: MERGEADJ1113 user adjustment

    func testAdjustmentOffsetLinesUpTheCompositeWhenRegistrationIsNotTrusted() throws {
        // The wide looks 10 px right and 6 px down of the ultra-wide's centre: 5 and 3 ultra-wide pixels,
        // as a fraction of the ultra-wide's long side (240). The photos carry no EXIF turn (orientation 1).
        let wide = CIImage(cgImage: try makeWide(shiftX: 10, shiftY: 6))
        let ultraWide = CIImage(cgImage: try makeUltraWide())
        let adjustment = MultiPhotoMergeAdjustment(offsetX: 5.0 / 240, offsetY: 3.0 / 240)
        let offset = adjustment.registrationOffset(ultraWideWidth: 240, ultraWideHeight: 180, exifOrientation: 1)
        // Screen y is down, the merge's own offset is y up.
        XCTAssertEqual(offset.x, 5.0 / 240, accuracy: 1e-12)
        XCTAssertEqual(offset.y, -3.0 / 180, accuracy: 1e-12)
        // No measured match is ever trusted here, so only the adjustment can place the wide.
        let untrusting = WideExtendedCompositionOptions(minimumConfidence: 1)
        let core = WideExtendedCompositionCore(context: context)
        let plain = try core.compose(wide: wide, ultraWide: ultraWide, zoomRatio: 2, options: untrusting)
        let adjusted = try core.compose(
            wide: wide, ultraWide: ultraWide, zoomRatio: 2, options: untrusting,
            nominalOffset: WideExtendedNominalOffset(x: offset.x, y: offset.y)
        )
        for composite in [plain, adjusted] {
            XCTAssertFalse(composite.diagnostics.usedRegistration)
            XCTAssertEqual(composite.diagnostics.shiftX, 0)
            XCTAssertEqual(composite.diagnostics.shiftY, 0)
        }
        // The moved ultra-wide no longer covers the right and bottom strips, exactly as a measured shift.
        XCTAssertEqual(Double(adjusted.diagnostics.canvasWidth), 470, accuracy: 1.01)
        XCTAssertEqual(Double(adjusted.diagnostics.canvasHeight), 354, accuracy: 1.01)
        let adjustedError = try meanDifferenceFromScene(
            try pixels(adjusted), diagnostics: adjusted.diagnostics, shiftX: 10, shiftY: 6
        )
        let plainError = try meanDifferenceFromScene(
            try pixels(plain), diagnostics: plain.diagnostics, shiftX: 10, shiftY: 6
        )
        XCTAssertLessThan(adjustedError, 3)
        XCTAssertLessThan(adjustedError, plainError * 0.7)
        // The opposite sign must be worse than doing nothing: the direction is not a coincidence.
        let opposite = try core.compose(
            wide: wide, ultraWide: ultraWide, zoomRatio: 2, options: untrusting,
            nominalOffset: WideExtendedNominalOffset(x: -offset.x, y: -offset.y)
        )
        XCTAssertGreaterThan(
            try meanDifferenceFromScene(try pixels(opposite), diagnostics: opposite.diagnostics, shiftX: 10, shiftY: 6),
            plainError
        )
    }

    func testRegistrationSearchIsCentredOnTheAdjustment() throws {
        let wide = CIImage(cgImage: try makeWide(shiftX: 10, shiftY: 6))
        let ultraWide = CIImage(cgImage: try makeUltraWide())
        let composite = try WideExtendedCompositionCore(context: context).compose(
            wide: wide, ultraWide: ultraWide, zoomRatio: 2,
            nominalOffset: WideExtendedNominalOffset(x: 5.0 / 240, y: -3.0 / 180)
        )
        // The match agrees with the adjustment, so nothing is left to move.
        XCTAssertTrue(composite.diagnostics.usedRegistration, "confidence \(composite.diagnostics.confidence)")
        XCTAssertEqual(composite.diagnostics.shiftX, 0, accuracy: 1.01)
        XCTAssertEqual(composite.diagnostics.shiftY, 0, accuracy: 1.01)
        XCTAssertLessThan(
            try meanDifferenceFromScene(try pixels(composite), diagnostics: composite.diagnostics, shiftX: 10, shiftY: 6),
            3
        )
    }

    func testIdentityAdjustmentLeavesTheMergeUnchanged() throws {
        let wide = CIImage(cgImage: try makeWide(shiftX: 6, shiftY: -4))
        let ultraWide = CIImage(cgImage: try makeUltraWide())
        let core = WideExtendedCompositionCore(context: context)
        let before = try core.compose(wide: wide, ultraWide: ultraWide, zoomRatio: 2)
        let after = try core.compose(wide: wide, ultraWide: ultraWide, zoomRatio: 2, nominalOffset: .zero)
        XCTAssertEqual(after.diagnostics, before.diagnostics)
        XCTAssertEqual(try pixels(after).bytes, try pixels(before).bytes)

        let take = makeTake(skewMilliseconds: 0)
        let data = ["take-wide": try jpeg(try makeWide()), "take-ultra": try jpeg(try makeUltraWide())]
        let plain = try core.process(take: take, dataByAssetID: data, calibration: .baseline, outputFormat: .jpeg)
        let identity = try core.process(
            take: take, dataByAssetID: data,
            calibration: MultiPhotoCalibrationProfile.baseline.withMergeAdjustment(.identity), outputFormat: .jpeg
        )
        XCTAssertEqual(identity.data, plain.data)
        XCTAssertEqual(identity.diagnostics.fields, plain.diagnostics.fields)
        XCTAssertEqual(plain.diagnostics.fields["adjust_offset_x"], "0.0000")
        XCTAssertEqual(plain.diagnostics.fields["adjust_offset_y"], "0.0000")
        XCTAssertEqual(plain.diagnostics.fields["adjust_scale"], "1.000")
        XCTAssertEqual(plain.diagnostics.fields["adjust_k1_delta"], "0.000")
        XCTAssertEqual(plain.diagnostics.fields["distortion_source"], "none")
    }

    func testK1DeltaStraightensALensWithoutATableEntryAndIsReported() throws {
        let take = makeTake(skewMilliseconds: 0)
        let data = [
            "take-wide": try jpeg(try makeWide()),
            "take-ultra": try jpeg(try makeUltraWide(distortion: [-0.1, 0, 0]))
        ]
        let core = WideExtendedCompositionCore(context: context)
        let plain = try core.process(take: take, dataByAssetID: data, calibration: .baseline, outputFormat: .jpeg)
        let adjusted = try core.process(
            take: take, dataByAssetID: data,
            calibration: MultiPhotoCalibrationProfile.baseline.withMergeAdjustment(
                MultiPhotoMergeAdjustment(ultraWideK1Delta: -0.1)
            ),
            outputFormat: .jpeg
        )
        XCTAssertEqual(adjusted.diagnostics.fields["distortion_source"], "user")
        XCTAssertEqual(adjusted.diagnostics.fields["distortion_ultra_wide"], "-0.100000,0.000000,0.000000")
        XCTAssertEqual(adjusted.diagnostics.fields["adjust_k1_delta"], "-0.100")
        func decoded(_ data: Data) throws -> Pixels {
            let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
            return try pixels(try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil)))
        }
        XCTAssertLessThan(
            try meanDifferenceFromScene(try decoded(adjusted.data), diagnostics: adjusted.diagnostics, shiftX: 0, shiftY: 0),
            try meanDifferenceFromScene(try decoded(plain.data), diagnostics: plain.diagnostics, shiftX: 0, shiftY: 0) * 0.7
        )
    }

    func testK1DeltaIsAddedToTheTableEntry() throws {
        let take = makeTake(skewMilliseconds: 0)
        let data = [
            "take-wide": try jpeg(try makeWide()),
            "take-ultra": try jpeg(try makeUltraWide(distortion: [-0.1, 0.02, 0]))
        ]
        let profile = MultiPhotoCalibrationProfile.baseline
            .withMergeAdjustment(MultiPhotoMergeAdjustment(ultraWideK1Delta: 0.05))
            .withLensDistortion([ultraWideDistortion([-0.15, 0.02, 0])], status: ["backUltraWide": "applied"])
        let result = try WideExtendedCompositionCore(context: context).process(
            take: take, dataByAssetID: data, calibration: profile, outputFormat: .jpeg
        )
        XCTAssertEqual(result.diagnostics.fields["distortion_source"], "user")
        XCTAssertEqual(result.diagnostics.fields["distortion_ultra_wide"], "-0.100000,0.020000,0.000000")
        XCTAssertEqual(result.diagnostics.fields["adjust_k1_delta"], "0.050")
        XCTAssertEqual(result.diagnostics.fields["distortion_status"], "backUltraWide:applied")
    }

    func testScaleAndOffsetReachTheEncodedMergeAndAreReported() throws {
        // The ultra-wide really sees 3% more than the calibrated ratio, and the wide is aimed off-centre.
        let take = makeTake(skewMilliseconds: 0)
        let data = [
            "take-wide": try jpeg(try makeWide(shiftX: 10, shiftY: 6)),
            "take-ultra": try jpeg(try makeUltraWide(ratio: 2.06))
        ]
        let adjustment = MultiPhotoMergeAdjustment(offsetX: 5.0 / 240 / 1.03, offsetY: 3.0 / 240 / 1.03, scale: 1.03)
        let result = try WideExtendedCompositionCore(context: context).process(
            take: take, dataByAssetID: data,
            calibration: MultiPhotoCalibrationProfile.baseline.withMergeAdjustment(adjustment),
            options: WideExtendedCompositionOptions(minimumConfidence: 1),
            outputFormat: .jpeg
        )
        XCTAssertEqual(result.diagnostics.fields["zoom_ratio"], "2.0600")
        XCTAssertEqual(result.diagnostics.fields["adjust_scale"], "1.030")
        XCTAssertEqual(result.diagnostics.fields["adjust_offset_x"], "0.0202")
        XCTAssertEqual(result.diagnostics.fields["adjust_offset_y"], "0.0121")
        XCTAssertEqual(result.diagnostics.fields["used_registration"], "false")
        XCTAssertEqual(result.diagnostics.fields["shift_x"], "0.0")
        // Without the adjustment the same untrusted merge sits at the centre with the baseline ratio.
        let plain = try WideExtendedCompositionCore(context: context).process(
            take: take, dataByAssetID: data, calibration: .baseline,
            options: WideExtendedCompositionOptions(minimumConfidence: 1), outputFormat: .jpeg
        )
        XCTAssertEqual(plain.diagnostics.fields["zoom_ratio"], "2.0000")
        XCTAssertNotEqual(plain.data, result.data)
    }

    /// Mean absolute error against the scene in the band `inner`...`outer` pixels outside the wide.
    private func seamDifferenceFromScene(
        _ output: Pixels,
        diagnostics: WideExtendedCompositionDiagnostics,
        inner: Int = 1,
        outer: Int = 24
    ) throws -> Double {
        let originX = (worldWidth - Double(wideWidth)) / 2 - Double(diagnostics.wideOriginX)
        let originY = (worldHeight - Double(wideHeight)) / 2 - Double(diagnostics.wideOriginY)
        let minX = diagnostics.wideOriginX, maxX = minX + diagnostics.wideWidth
        let minY = diagnostics.wideOriginY, maxY = minY + diagnostics.wideHeight
        var total = 0.0
        var count = 0.0
        for y in 0..<output.height {
            for x in 0..<output.width {
                let distance = max(minX - x, x - (maxX - 1), minY - y, y - (maxY - 1))
                guard distance >= inner, distance <= outer else { continue }
                let expected = scene(originX + Double(x) + 0.5, originY + Double(y) + 0.5)
                let index = (y * output.width + x) * 4
                total += abs(Double(output.bytes[index]) - expected.0 * 255)
                total += abs(Double(output.bytes[index + 1]) - expected.1 * 255)
                total += abs(Double(output.bytes[index + 2]) - expected.2 * 255)
                count += 3
            }
        }
        let samples = try XCTUnwrap(count > 0 ? count : nil)
        return total / samples
    }

    // MARK: Fixtures

    private struct Pixels {
        let width: Int
        let height: Int
        let bytes: [UInt8]

        /// Mean of the three channels, 0...255, top-left origin.
        func value(_ x: Int, _ y: Int) -> Int {
            let index = (y * width + x) * 4
            return (Int(bytes[index]) + Int(bytes[index + 1]) + Int(bytes[index + 2])) / 3
        }
    }

    private func difference(_ lhs: Pixels, _ lx: Int, _ ly: Int, _ rhs: Pixels, _ rx: Int, _ ry: Int) -> Int {
        let left = (ly * lhs.width + lx) * 4
        let right = (ry * rhs.width + rx) * 4
        return (0..<3).map { abs(Int(lhs.bytes[left + $0]) - Int(rhs.bytes[right + $0])) }.max() ?? 0
    }

    /// Mean absolute error against the scene; `shift` is where the wide was aimed.
    private func meanDifferenceFromScene(
        _ output: Pixels,
        diagnostics: WideExtendedCompositionDiagnostics,
        shiftX: Double,
        shiftY: Double
    ) throws -> Double {
        let originX = (worldWidth - Double(wideWidth)) / 2 + shiftX - Double(diagnostics.wideOriginX)
        let originY = (worldHeight - Double(wideHeight)) / 2 + shiftY - Double(diagnostics.wideOriginY)
        var total = 0.0
        var count = 0.0
        for y in stride(from: 3, to: output.height - 3, by: 2) {
            for x in stride(from: 3, to: output.width - 3, by: 2) {
                let expected = scene(originX + Double(x) + 0.5, originY + Double(y) + 0.5)
                let index = (y * output.width + x) * 4
                total += abs(Double(output.bytes[index]) - expected.0 * 255)
                total += abs(Double(output.bytes[index + 1]) - expected.1 * 255)
                total += abs(Double(output.bytes[index + 2]) - expected.2 * 255)
                count += 3
            }
        }
        return total / count
    }

    /// Smooth, non-repeating picture in world units (top-left origin), sRGB-encoded 0...1.
    private func scene(_ x: Double, _ y: Double) -> (Double, Double, Double) {
        func blob(_ centreX: Double, _ centreY: Double, _ radius: Double) -> Double {
            let dx = x - centreX, dy = y - centreY
            return exp(-(dx * dx + dy * dy) / (2 * radius * radius))
        }
        let base = 0.5
            + 0.14 * sin(x / 37 + 0.3) * cos(y / 29)
            + 0.10 * sin((x + 2 * y) / 53)
            + 0.07 * cos((x - y) / 23 + 1)
        let blobs = 0.22 * blob(205, 150, 22) - 0.2 * blob(290, 215, 18)
            + 0.18 * blob(70, 300, 30) - 0.16 * blob(410, 60, 26) + 0.15 * blob(250, 170, 9)
        let red = base + blobs + 0.06 * sin(y / 41)
        let green = base + blobs * 0.8
        let blue = base - blobs * 0.5 + 0.06 * cos(x / 47)
        return (min(max(red, 0), 1), min(max(green, 0), 1), min(max(blue, 0), 1))
    }

    private func render(
        width: Int,
        height: Int,
        originX: Double,
        originY: Double,
        unitsPerPixel: Double,
        distortion: [Double]? = nil
    ) throws -> CGImage {
        // DISTTABLE1112: what a lens with these kernel coefficients would capture. The corrected picture's
        // point `u` reads the captured picture at `c + (u - c) f(|u - c|^2 / R^2)`, so the captured pixel
        // shows the scene at the `u` that lands on it.
        let centreX = Double(width) / 2, centreY = Double(height) / 2
        let kernelRadius = Double(max(width, height))
        func undistorted(_ x: Double, _ y: Double) -> (Double, Double) {
            guard let distortion else { return (x, y) }
            let dx = x - centreX, dy = y - centreY
            let captured = (dx * dx + dy * dy).squareRoot()
            guard captured > 0 else { return (x, y) }
            var radius = captured
            for _ in 0..<40 {
                let s = radius * radius / (kernelRadius * kernelRadius)
                radius = captured / LensDistortionGeometry.factor(distortion, s: s)
            }
            return (centreX + dx * radius / captured, centreY + dy * radius / captured)
        }
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                // 2x2 supersampling stands in for the sensor's pixel area.
                var sum = (0.0, 0.0, 0.0)
                for (subX, subY) in [(0.25, 0.25), (0.75, 0.25), (0.25, 0.75), (0.75, 0.75)] {
                    let point = undistorted(Double(x) + subX, Double(y) + subY)
                    let value = scene(
                        originX + point.0 * unitsPerPixel,
                        originY + point.1 * unitsPerPixel
                    )
                    sum = (sum.0 + value.0, sum.1 + value.1, sum.2 + value.2)
                }
                let index = (y * width + x) * 4
                bytes[index] = UInt8((sum.0 / 4 * 255).rounded())
                bytes[index + 1] = UInt8((sum.1 / 4 * 255).rounded())
                bytes[index + 2] = UInt8((sum.2 / 4 * 255).rounded())
            }
        }
        return try image(bytes: bytes, width: width, height: height)
    }

    private func makeWide(shiftX: Double = 0, shiftY: Double = 0) throws -> CGImage {
        try render(
            width: wideWidth, height: wideHeight,
            originX: (worldWidth - Double(wideWidth)) / 2 + shiftX,
            originY: (worldHeight - Double(wideHeight)) / 2 + shiftY,
            unitsPerPixel: 1
        )
    }

    private func makeUltraWide(ratio: Double = 2, distortion: [Double]? = nil) throws -> CGImage {
        try render(
            width: wideWidth, height: wideHeight,
            originX: worldWidth / 2 - Double(wideWidth) * ratio / 2,
            originY: worldHeight / 2 - Double(wideHeight) * ratio / 2,
            unitsPerPixel: ratio,
            distortion: distortion
        )
    }

    private func flat(_ level: Double, width: Int, height: Int) throws -> CGImage {
        var bytes = [UInt8](repeating: UInt8((level * 255).rounded()), count: width * height * 4)
        for index in stride(from: 3, to: bytes.count, by: 4) { bytes[index] = 255 }
        return try image(bytes: bytes, width: width, height: height)
    }

    private func image(bytes: [UInt8], width: Int, height: Int) throws -> CGImage {
        let provider = try XCTUnwrap(CGDataProvider(data: Data(bytes) as CFData))
        return try XCTUnwrap(CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
        ))
    }

    private func image(_ image: CIImage, width: Int, height: Int) throws -> CGImage {
        try XCTUnwrap(context.createCGImage(
            image, from: CGRect(x: 0, y: 0, width: width, height: height),
            format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!
        ))
    }

    private func pixels(_ composite: WideExtendedComposite) throws -> Pixels {
        try pixels(composite.image)
    }

    private func pixels(_ image: CIImage) throws -> Pixels {
        try pixels(self.image(image, width: Int(image.extent.width), height: Int(image.extent.height)))
    }

    private func pixels(_ image: CGImage) throws -> Pixels {
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        try bytes.withUnsafeMutableBytes { buffer in
            let bitmap = try XCTUnwrap(CGContext(
                data: buffer.baseAddress, width: image.width, height: image.height,
                bitsPerComponent: 8, bytesPerRow: image.width * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            ))
            bitmap.interpolationQuality = .none
            bitmap.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        return Pixels(width: image.width, height: image.height, bytes: bytes)
    }

    private func jpeg(_ image: CGImage) throws -> Data {
        let output = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(
            output, UTType.jpeg.identifier as CFString, 1, nil
        ))
        CGImageDestinationAddImage(destination, image, [
            kCGImageDestinationLossyCompressionQuality: 0.98
        ] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return output as Data
    }

    private func makeTake(skewMilliseconds: Int64, includesUltraWide: Bool = true) -> MultiPhotoTake {
        let start = CaptureClock(nanoseconds: 5_000_000_000)
        func asset(_ id: String, _ role: MultiCameraRole, delayMilliseconds: Int64) -> MultiPhotoAsset {
            let timestamp = CaptureClock(nanoseconds: start.nanoseconds + delayMilliseconds * 1_000_000)
            return MultiPhotoAsset(
                id: id, role: role, deviceID: id, url: URL(string: "memory://\(id)")!,
                captureTimestamp: timestamp, hostTimestamp: timestamp,
                timestampDeltaNanoseconds: delayMilliseconds * 1_000_000
            )
        }
        var assets = [
            asset("take-wide", .backWide, delayMilliseconds: 0),
            asset("take-tele", .backTelephoto, delayMilliseconds: 40)
        ]
        if includesUltraWide {
            assets.append(asset("take-ultra", .backUltraWide, delayMilliseconds: skewMilliseconds))
        }
        // A sequential plan: this merge does not need the exact-simultaneous rule.
        return MultiPhotoTake(
            takeID: "take",
            plan: MultiPhotoCapturePlan(kind: .sequential, isExactSimultaneous: false),
            commonStart: start,
            assets: assets
        )
    }
}
