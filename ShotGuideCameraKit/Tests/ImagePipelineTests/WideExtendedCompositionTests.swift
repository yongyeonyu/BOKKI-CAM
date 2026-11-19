import XCTest
import CameraCore
import CameraQualityRender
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

    // MERGEAUTO1119: an ultra-wide turned a little against the wide (lenses that are not parallel) is
    // something shift and scale cannot take out; the automatic step finds the turn and lowers the seam error.
    // MERGEAUTO1119 (local warp): the warp kernel moves each pixel's sample by the displacement picture.
    func testDisplacementWarpSamplesAtThePositionPlusTheDisplacement() throws {
        let width = 64, height = 48
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height { for x in 0..<width {
            bytes[(y * width + x) * 4] = UInt8(x * 3)          // red ramps with x
            bytes[(y * width + x) * 4 + 1] = UInt8(y * 4)      // green ramps with y
            bytes[(y * width + x) * 4 + 2] = 0
        } }
        let source = CIImage(cgImage: try image(bytes: bytes, width: width, height: height))
        // +5 pixels in x, +2 in y (working space, y up): red reads 5 columns to the right, green 2 rows up.
        // A colour cannot hold 5; a float bitmap made without colour management can (as in `localWarp`).
        let floats = (0..<(width * height)).flatMap { _ in [Float(5), Float(2), Float(0), Float(1)] }
        let move = CIImage(
            bitmapData: floats.withUnsafeBytes { Data($0) }, bytesPerRow: width * 16,
            size: CGSize(width: width, height: height), format: .RGBAf, colorSpace: nil
        )
        let warped = try XCTUnwrap(CameraMetalImageKernels.displacementWarp(source, displacement: move, maximumDisplacement: 6))
        let out = try pixels(warped)
        func red(_ x: Int, _ y: Int) -> Int { Int(out.bytes[(y * width + x) * 4]) }
        func green(_ x: Int, _ y: Int) -> Int { Int(out.bytes[(y * width + x) * 4 + 1]) }
        XCTAssertEqual(red(20, 20), (20 + 5) * 3, accuracy: 2)
        XCTAssertEqual(red(60, 20), 63 * 3, accuracy: 2)     // past the edge: the edge pixel repeats
        // Image rows run top-down, working y runs up: +2 in y reads two rows UP in the bytes.
        XCTAssertEqual(green(20, 20), (20 - 2) * 4, accuracy: 2)
    }

    func testTurnedUltraWideIsStraightenedByTheAutomaticStep() throws {
        // Twice the size of the other tests' pair: the automatic step needs a footprint of 96 pixels or more.
        let wide = CIImage(cgImage: try render(
            width: 480, height: 360, originX: (worldWidth - 240) / 2, originY: (worldHeight - 180) / 2,
            unitsPerPixel: 0.5
        ))
        let straight = CIImage(cgImage: try render(
            width: 480, height: 360, originX: 0, originY: 0, unitsPerPixel: 1
        ))
        let centre = CGPoint(x: straight.extent.midX, y: straight.extent.midY)
        let turn = CGAffineTransform(translationX: centre.x, y: centre.y)
            .rotated(by: 1.2 * .pi / 180)
            .translatedBy(x: -centre.x, y: -centre.y)
        let turned = straight.clampedToExtent().transformed(by: turn).cropped(to: straight.extent)
        let core = WideExtendedCompositionCore(context: context)
        let off = try core.compose(
            wide: wide, ultraWide: turned, zoomRatio: 2,
            options: WideExtendedCompositionOptions(automaticAlignment: false)
        )
        XCTAssertNil(off.diagnostics.automaticAlignment)
        let on = try core.compose(wide: wide, ultraWide: turned, zoomRatio: 2)
        let fit = try XCTUnwrap(on.diagnostics.automaticAlignment)
        XCTAssertEqual(on.diagnostics.automaticAlignmentApplied, true, fit.reason ?? "")
        XCTAssertEqual(abs(fit.rotationDegrees), 1.2, accuracy: 0.25)
        let before = try XCTUnwrap(on.diagnostics.seamErrorBefore)
        let after = try XCTUnwrap(on.diagnostics.seamError)
        XCTAssertLessThan(after, before * 0.7)
        XCTAssertEqual(on.diagnostics.fields["auto_model"], fit.model.rawValue)
        // A pair that already lines up is left exactly as it was.
        let aligned = try core.compose(wide: wide, ultraWide: straight, zoomRatio: 2)
        XCTAssertEqual(aligned.diagnostics.automaticAlignmentApplied, false)
        XCTAssertEqual(aligned.diagnostics.seamError, aligned.diagnostics.seamErrorBefore)
    }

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
        // AUDIT1113: the ultra-wide was 0.3 against 0.8 (about 8.3 times darker in linear light) when the
        // brightness map could lift three times (07310f9). SEAMGAIN1112 (c2b455d) raised the lift to eight
        // times, which closes almost all of that gap (centre minus edge 4 levels), so the "> 40" check below
        // no longer had a difference to test the feather on. 0.15 is about 52 times darker, beyond the lift.
        let wide = try flat(0.8, width: wideWidth, height: wideHeight)
        let ultraWide = try flat(0.15, width: wideWidth, height: wideHeight)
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
        // AUDIT1113: time and memory differ from run to run.
        XCTAssertEqual(stable(withEmptyProfile.diagnostics.fields), stable(withoutProfile.diagnostics.fields))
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
        XCTAssertEqual(stable(identity.diagnostics.fields), stable(plain.diagnostics.fields))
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

    // MARK: DEVCAL1113 the phone's own lens values

    private func deviceLens(usesCentreOffset: Bool) -> MultiPhotoDeviceLensBase {
        // The wide looks 10 px right and 6 px down of the ultra-wide's centre: 5 and 3 ultra-wide pixels,
        // as a fraction of the ultra-wide's long side (240).
        MultiPhotoDeviceLensBase(
            defaults: DeviceLensDefaults(
                zoomRatio: 2, offsetX: 5.0 / 240, offsetY: 3.0 / 240, deviceModel: "test", readAt: 0
            ),
            origin: .live, usesCentreOffset: usesCentreOffset
        )
    }

    func testDeviceCheckPutsThePredictionNextToTheMeasurement() throws {
        let take = makeTake(skewMilliseconds: 0)
        let data = [
            "take-wide": try jpeg(try makeWide(shiftX: 10, shiftY: 6)),
            "take-ultra": try jpeg(try makeUltraWide())
        ]
        // Switch off: the device values are logged and compared, and the merge is placed as before.
        let logged = try WideExtendedCompositionCore(context: context).process(
            take: take, dataByAssetID: data,
            calibration: MultiPhotoCalibrationProfile.baseline.withDeviceLens(deviceLens(usesCentreOffset: false)),
            outputFormat: .jpeg
        )
        let plain = try WideExtendedCompositionCore(context: context).process(
            take: take, dataByAssetID: data, calibration: .baseline, outputFormat: .jpeg
        )
        XCTAssertEqual(logged.data, plain.data)
        XCTAssertEqual(logged.diagnostics.fields["device_source"], "live")
        XCTAssertEqual(logged.diagnostics.fields["device_zoom_ratio"], "2.0000")
        XCTAssertEqual(logged.diagnostics.fields["device_offset_x"], "0.02083")
        XCTAssertEqual(logged.diagnostics.fields["device_offset_applied"], "false")
        XCTAssertEqual(plain.diagnostics.fields["device_source"], "none")
        let check = try XCTUnwrap(logged.diagnostics.deviceCheckFields)
        XCTAssertEqual(check["used_registration"], "true")
        // What `shift_x / shift_y` would be if the registration agreed with the device.
        XCTAssertEqual(check["predicted_shift_x"], "-10.0")
        XCTAssertEqual(check["predicted_shift_y"], "-6.0")
        XCTAssertEqual(try XCTUnwrap(Double(check["measured_shift_x"] ?? "")), -10, accuracy: 1.01)
        XCTAssertEqual(try XCTUnwrap(Double(check["measured_shift_y"] ?? "")), -6, accuracy: 1.01)
        XCTAssertEqual(try XCTUnwrap(Double(check["shift_x"] ?? "")), logged.diagnostics.shiftX, accuracy: 0.051)
        XCTAssertEqual(logged.diagnostics.shiftX, -10, accuracy: 1.01)
        // The same in the Adjust panel's own unit and frame.
        XCTAssertEqual(try XCTUnwrap(Double(check["measured_offset_x"] ?? "")), 5.0 / 240, accuracy: 0.003)
        XCTAssertEqual(try XCTUnwrap(Double(check["measured_offset_y"] ?? "")), 3.0 / 240, accuracy: 0.003)
        XCTAssertEqual(try XCTUnwrap(Double(check["difference_offset_x"] ?? "")), 0, accuracy: 0.003)
        XCTAssertEqual(try XCTUnwrap(Double(check["difference_offset_y"] ?? "")), 0, accuracy: 0.003)
        // Without a device reading the measurement is still reported.
        let plainCheck = try XCTUnwrap(plain.diagnostics.deviceCheckFields)
        XCTAssertEqual(plainCheck["device_source"], "none")
        XCTAssertNil(plainCheck["predicted_shift_x"])
        XCTAssertEqual(plainCheck["measured_shift_x"], check["measured_shift_x"])
    }

    func testDeviceCentreOffsetIsTheBaseOnlyWithItsSwitchOnAndTheUsersOffsetIsAddedToIt() throws {
        let take = makeTake(skewMilliseconds: 0)
        let data = [
            "take-wide": try jpeg(try makeWide(shiftX: 10, shiftY: 6)),
            "take-ultra": try jpeg(try makeUltraWide())
        ]
        // No measured match is trusted, so only the stated position can place the wide.
        let untrusting = WideExtendedCompositionOptions(minimumConfidence: 1)
        let core = WideExtendedCompositionCore(context: context)
        let applied = try core.process(
            take: take, dataByAssetID: data,
            calibration: MultiPhotoCalibrationProfile.baseline.withDeviceLens(deviceLens(usesCentreOffset: true)),
            options: untrusting, outputFormat: .jpeg
        )
        // The same position given by hand.
        let byHand = try core.process(
            take: take, dataByAssetID: data,
            calibration: MultiPhotoCalibrationProfile.baseline.withMergeAdjustment(
                MultiPhotoMergeAdjustment(offsetX: 5.0 / 240, offsetY: 3.0 / 240)
            ),
            options: untrusting, outputFormat: .jpeg
        )
        XCTAssertEqual(applied.data, byHand.data)
        XCTAssertEqual(applied.diagnostics.fields["device_offset_applied"], "true")
        XCTAssertEqual(applied.diagnostics.fields["adjust_offset_x"], "0.0000")
        XCTAssertEqual(Double(applied.diagnostics.canvasWidth), 470, accuracy: 1.01)
        // Half from the device, half from the user: the same picture again.
        let half = MultiPhotoDeviceLensBase(
            defaults: DeviceLensDefaults(
                zoomRatio: 2, offsetX: 2.5 / 240, offsetY: 1.5 / 240, deviceModel: "test", readAt: 0
            ),
            origin: .stored, usesCentreOffset: true
        )
        let shared = try core.process(
            take: take, dataByAssetID: data,
            calibration: MultiPhotoCalibrationProfile.baseline.withDeviceLens(half).withMergeAdjustment(
                MultiPhotoMergeAdjustment(offsetX: 2.5 / 240, offsetY: 1.5 / 240)
            ),
            options: untrusting, outputFormat: .jpeg
        )
        XCTAssertEqual(shared.data, byHand.data)
        XCTAssertEqual(shared.diagnostics.fields["device_source"], "stored")
        // Switch off: the centre, as before.
        let off = try core.process(
            take: take, dataByAssetID: data,
            calibration: MultiPhotoCalibrationProfile.baseline.withDeviceLens(deviceLens(usesCentreOffset: false)),
            options: untrusting, outputFormat: .jpeg
        )
        XCTAssertEqual(off.diagnostics.canvasWidth, 480)
        // The check's measurement is against the plain centre whatever the base was.
        XCTAssertEqual(
            applied.diagnostics.deviceCheckFields?["predicted_shift_x"],
            off.diagnostics.deviceCheckFields?["predicted_shift_x"]
        )
    }

    func testDeviceCheckTurnsWithThePhoto() {
        // A photo held upright (EXIF 6: sensor x is the picture's down, sensor y its left).
        var diagnostics = WideExtendedCompositionDiagnostics(
            canvasWidth: 360, canvasHeight: 480, wideOriginX: 90, wideOriginY: 120, wideWidth: 180, wideHeight: 240,
            zoomRatio: 2, appliedScale: 1, shiftX: 0, shiftY: 0, registrationScale: 1, confidence: 0.9,
            usedRegistration: true, featherPixels: 8, gainRed: 1, gainGreen: 1, gainBlue: 1
        )
        diagnostics.deviceLens = MultiPhotoDeviceLensBase(
            defaults: DeviceLensDefaults(zoomRatio: 2, offsetX: 0.01, offsetY: 0, deviceModel: "test", readAt: 0),
            origin: .live
        )
        // Measured: the wide's centre 2.4 px below the ultra-wide's centre in the upright 180 x 240 picture.
        diagnostics.measuredOffsetX = 0
        diagnostics.measuredOffsetY = -2.4 / 240
        let check = WideExtendedCompositionCore.deviceCheckFields(
            diagnostics: diagnostics, ultraWideWidth: 180, ultraWideHeight: 240, ultraWideOrientation: 6
        )
        // Sensor +x 0.01 of the long side (240) is 2.4 px down in the upright picture: the ultra-wide
        // moves up by 2.4 * (480 / 240) output pixels.
        XCTAssertEqual(check["predicted_shift_x"], "0.0")
        XCTAssertEqual(check["predicted_shift_y"], "-4.8")
        XCTAssertEqual(check["measured_shift_y"], "-4.8")
        XCTAssertEqual(check["measured_offset_x"], "0.01000")
        XCTAssertEqual(check["difference_offset_x"], "0.00000")
        XCTAssertEqual(check["ultra_wide_orientation"], "6")
    }

    // MARK: MERGEHZ1113 pictures Horizon levelled before the merge

    private func degrees(_ value: Double) -> Double { value * .pi / 180 }

    func testAppliedRollIsWhatLevellingUses() throws {
        // Free size: half a degree or less is left alone, anything more is turned in full.
        XCTAssertNil(HorizonLeveling.appliedRoll(rollRadians: nil, fixedCropRadians: nil))
        XCTAssertNil(HorizonLeveling.appliedRoll(rollRadians: .nan, fixedCropRadians: nil))
        XCTAssertNil(HorizonLeveling.appliedRoll(rollRadians: degrees(0.5), fixedCropRadians: nil))
        XCTAssertNil(HorizonLeveling.appliedRoll(rollRadians: degrees(-0.4), fixedCropRadians: nil))
        XCTAssertEqual(HorizonLeveling.appliedRoll(rollRadians: degrees(0.6), fixedCropRadians: nil), degrees(0.6))
        XCTAssertEqual(HorizonLeveling.appliedRoll(rollRadians: degrees(-40), fixedCropRadians: nil), degrees(-40))
        // Fixed size: always cut, and the turn stops at the fixed angle.
        let fixed = degrees(10)
        XCTAssertEqual(HorizonLeveling.appliedRoll(rollRadians: nil, fixedCropRadians: fixed), 0)
        XCTAssertEqual(HorizonLeveling.appliedRoll(rollRadians: .infinity, fixedCropRadians: fixed), 0)
        XCTAssertEqual(HorizonLeveling.appliedRoll(rollRadians: degrees(0.2), fixedCropRadians: fixed), degrees(0.2))
        XCTAssertEqual(HorizonLeveling.appliedRoll(rollRadians: degrees(25), fixedCropRadians: fixed), fixed)
        XCTAssertEqual(HorizonLeveling.appliedRoll(rollRadians: degrees(-25), fixedCropRadians: fixed), -fixed)
        // The levelled size is the one `level` cuts for that angle.
        let levelled = try XCTUnwrap(HorizonLeveling.level(
            try jpeg(try makeWide()), rollRadians: fixed, fixedCropRadians: fixed, outputFormat: .jpeg
        ))
        let size = HorizonLeveling.outputDimensions(
            width: wideWidth, height: wideHeight, rollRadians: fixed, fixedCropRadians: fixed
        )
        let image = try XCTUnwrap(CIImage(data: levelled))
        XCTAssertEqual(image.extent.size, size)
        XCTAssertLessThan(size.width, CGFloat(wideWidth))
    }

    /// Where the wide looks in these tests: 20 px right and 14 px up of the ultra-wide's centre, which is
    /// 10 and 7 ultra-wide pixels, as a fraction of the ultra-wide's long side before levelling (240).
    private let levelShift = (x: 20.0, y: -14.0)
    private var levelAdjustment: MultiPhotoMergeAdjustment {
        MultiPhotoMergeAdjustment(offsetX: 10.0 / 240, offsetY: -7.0 / 240)
    }

    /// The pair as Multi Photo stores it with Horizon on: each picture levelled by the real
    /// `HorizonLeveling.level`, and (unless `informed` is false) its asset saying so.
    private func levelledPair(
        rollDegrees: Double?, fixedCropDegrees: Double? = nil, informed: Bool = true,
        ultraWideDistortion: [Double]? = nil
    ) throws -> (take: MultiPhotoTake, data: [String: Data], leveling: MultiPhotoHorizonLeveling?) {
        var data = [
            "take-wide": try jpeg(try makeWide(shiftX: levelShift.x, shiftY: levelShift.y)),
            "take-ultra": try jpeg(try makeUltraWide(distortion: ultraWideDistortion))
        ]
        let take = makeTake(skewMilliseconds: 0)
        guard let roll = HorizonLeveling.appliedRoll(
            rollRadians: rollDegrees.map(degrees), fixedCropRadians: fixedCropDegrees.map(degrees)
        ) else { return (take, data, nil) }
        for key in Array(data.keys) {
            data[key] = try XCTUnwrap(HorizonLeveling.level(
                try XCTUnwrap(data[key]), rollRadians: roll,
                fixedCropRadians: fixedCropDegrees.map(degrees), outputFormat: .jpeg
            ))
        }
        let leveling = MultiPhotoHorizonLeveling(rollRadians: roll, sourceWidth: wideWidth, sourceHeight: wideHeight)
        guard informed else { return (take, data, leveling) }
        return (
            MultiPhotoTake(
                takeID: take.takeID, plan: take.plan, commonStart: take.commonStart,
                assets: take.assets.map { $0.withHorizonLeveling(leveling) }
            ),
            data, leveling
        )
    }

    /// Mean absolute error against the scene for a merge of levelled pictures: the output is the scene
    /// turned about the wide's centre. `band` limits it to that many pixels outside the wide.
    private func differenceFromLevelledScene(
        _ output: Pixels,
        diagnostics: WideExtendedCompositionDiagnostics,
        rollRadians: Double,
        band: ClosedRange<Int>? = nil
    ) throws -> Double {
        let minX = diagnostics.wideOriginX, maxX = minX + diagnostics.wideWidth
        let minY = diagnostics.wideOriginY, maxY = minY + diagnostics.wideHeight
        let centreX = Double(minX) + Double(diagnostics.wideWidth) / 2
        let centreY = Double(minY) + Double(diagnostics.wideHeight) / 2
        var total = 0.0
        var count = 0.0
        for y in stride(from: 3, to: output.height - 3, by: band == nil ? 2 : 1) {
            for x in stride(from: 3, to: output.width - 3, by: band == nil ? 2 : 1) {
                if let band {
                    let distance = max(minX - x, x - (maxX - 1), minY - y, y - (maxY - 1))
                    guard band.contains(distance) else { continue }
                }
                let source = MultiPhotoHorizonLeveling.unlevelledSensorVector(
                    x: Double(x) + 0.5 - centreX, y: Double(y) + 0.5 - centreY, rollRadians: rollRadians
                )
                let expected = scene(
                    worldWidth / 2 + levelShift.x + source.x, worldHeight / 2 + levelShift.y + source.y
                )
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

    private func decoded(_ result: WideExtendedCompositionResult) throws -> Pixels {
        try pixels(CIImage(data: result.data).map { $0 } ?? CIImage())
    }

    func testLevelledPairIsPlacedByTheAdjustmentAsWellAsAnUnlevelledOne() throws {
        // No measured match is trusted, so only the stated position places the wide.
        let untrusting = WideExtendedCompositionOptions(minimumConfidence: 1)
        let core = WideExtendedCompositionCore(context: context)
        let calibration = MultiPhotoCalibrationProfile.baseline.withMergeAdjustment(levelAdjustment)
        let plainPair = try levelledPair(rollDegrees: nil)
        let plain = try core.process(
            take: plainPair.take, dataByAssetID: plainPair.data, calibration: calibration,
            options: untrusting, outputFormat: .jpeg
        )
        XCTAssertEqual(plain.diagnostics.fields["horizon_roll_degrees"], "none")
        XCTAssertEqual(plain.diagnostics.fields["horizon_source_long_side"], "none")
        let plainError = try differenceFromLevelledScene(try decoded(plain), diagnostics: plain.diagnostics, rollRadians: 0)
        XCTAssertLessThan(plainError, 3)

        // +8 and -12 degrees free size; 25 degrees held to a fixed 10; a fixed crop with the phone level.
        let cases: [(roll: Double?, fixed: Double?, applied: Double)] = [
            (8, nil, 8), (-12, nil, -12), (25, 10, 10), (0, 10, 0)
        ]
        for item in cases {
            let label = "roll \(item.roll ?? 0) fixed \(item.fixed ?? 0)"
            let pair = try levelledPair(rollDegrees: item.roll, fixedCropDegrees: item.fixed)
            let leveling = try XCTUnwrap(pair.leveling)
            XCTAssertEqual(leveling.rollDegrees, item.applied, accuracy: 1e-9, label)
            let levelled = try core.process(
                take: pair.take, dataByAssetID: pair.data, calibration: calibration,
                options: untrusting, outputFormat: .jpeg
            )
            XCTAssertFalse(levelled.diagnostics.usedRegistration, label)
            XCTAssertEqual(
                levelled.diagnostics.fields["horizon_roll_degrees"], String(format: "%.3f", item.applied), label
            )
            XCTAssertEqual(levelled.diagnostics.fields["horizon_source_long_side"], "240", label)
            XCTAssertNil(levelled.diagnostics.fields["horizon_mismatch"], label)
            // The pictures are smaller, not rescaled: the same ratio, a smaller canvas.
            XCTAssertEqual(levelled.diagnostics.fields["zoom_ratio"], "2.0000", label)
            XCTAssertLessThan(levelled.diagnostics.wideWidth, wideWidth, label)
            let error = try differenceFromLevelledScene(
                try decoded(levelled), diagnostics: levelled.diagnostics, rollRadians: leveling.rollRadians
            )
            // As good as the pair that was never levelled (resampling by the levelling itself aside).
            XCTAssertLessThan(error, plainError + 0.7, "\(label): \(error) vs \(plainError)")
            // The same levelled bytes without the information: the wide is put in the wrong place.
            let naive = try core.process(
                take: plainPair.take, dataByAssetID: pair.data, calibration: calibration,
                options: untrusting, outputFormat: .jpeg
            )
            let naiveError = try differenceFromLevelledScene(
                try decoded(naive), diagnostics: naive.diagnostics, rollRadians: leveling.rollRadians
            )
            XCTAssertGreaterThan(naiveError, error * 2, "\(label): naive \(naiveError) vs \(error)")
            // Turning the offset the other way is worse still than the right way.
            if item.applied != 0 {
                let opposite = MultiPhotoHorizonLeveling(
                    rollRadians: -leveling.rollRadians, sourceWidth: wideWidth, sourceHeight: wideHeight
                )
                let wrong = try core.process(
                    take: MultiPhotoTake(
                        takeID: pair.take.takeID, plan: pair.take.plan, commonStart: pair.take.commonStart,
                        assets: pair.take.assets.map { $0.withHorizonLeveling(opposite) }
                    ),
                    dataByAssetID: pair.data, calibration: calibration, options: untrusting, outputFormat: .jpeg
                )
                let wrongError = try differenceFromLevelledScene(
                    try decoded(wrong), diagnostics: wrong.diagnostics, rollRadians: leveling.rollRadians
                )
                XCTAssertGreaterThan(wrongError, error * 1.25, "\(label): opposite \(wrongError) vs \(error)")
            }
        }
    }

    func testLevellingChangesNeitherTheRatioNorWhatTheCheckReports() throws {
        // Registration is trusted here: it finds the wide whatever it was told, so what it reports
        // shows whether the stated position and the ratio were right.
        let core = WideExtendedCompositionCore(context: context)
        let device = MultiPhotoDeviceLensBase(
            defaults: DeviceLensDefaults(
                zoomRatio: 2, offsetX: 10.0 / 240, offsetY: -7.0 / 240, deviceModel: "test", readAt: 0
            ),
            origin: .live, usesCentreOffset: true
        )
        let calibration = MultiPhotoCalibrationProfile.baseline.withDeviceLens(device)
        for (roll, fixed) in [(8.0, nil), (-12.0, nil), (25.0, 10.0)] as [(Double, Double?)] {
            let label = "roll \(roll) fixed \(fixed ?? 0)"
            let pair = try levelledPair(rollDegrees: roll, fixedCropDegrees: fixed)
            let result = try core.process(
                take: pair.take, dataByAssetID: pair.data, calibration: calibration, outputFormat: .jpeg
            )
            let diagnostics = result.diagnostics
            XCTAssertTrue(diagnostics.usedRegistration, "\(label) confidence \(diagnostics.confidence)")
            // Both pictures kept their pixel scale, so the measured size agrees with the ratio.
            XCTAssertEqual(diagnostics.registrationScale, 1, accuracy: 0.011, label)
            // The stated position was already where the pictures match.
            XCTAssertEqual(diagnostics.shiftX, 0, accuracy: 1.6, label)
            XCTAssertEqual(diagnostics.shiftY, 0, accuracy: 1.6, label)
            // The check reports in the frame of the picture before levelling, so it reads the same
            // as on a take that was not levelled.
            let check = try XCTUnwrap(diagnostics.deviceCheckFields)
            XCTAssertEqual(check["horizon_source_long_side"], "240", label)
            XCTAssertEqual(check["horizon_roll_degrees"], diagnostics.fields["horizon_roll_degrees"], label)
            XCTAssertEqual(try XCTUnwrap(Double(check["measured_offset_x"] ?? "")), 10.0 / 240, accuracy: 0.004, label)
            XCTAssertEqual(try XCTUnwrap(Double(check["measured_offset_y"] ?? "")), -7.0 / 240, accuracy: 0.004, label)
            XCTAssertEqual(try XCTUnwrap(Double(check["difference_offset_x"] ?? "")), 0, accuracy: 0.004, label)
            XCTAssertEqual(try XCTUnwrap(Double(check["difference_offset_y"] ?? "")), 0, accuracy: 0.004, label)
            // Uninformed, the same bytes need a correction the registration has to find.
            let naive = try core.process(
                take: makeTake(skewMilliseconds: 0), dataByAssetID: pair.data, calibration: calibration,
                outputFormat: .jpeg
            )
            let moved = (naive.diagnostics.shiftX * naive.diagnostics.shiftX
                + naive.diagnostics.shiftY * naive.diagnostics.shiftY).squareRoot()
            XCTAssertGreaterThan(moved, 2.5, label)
        }
    }

    func testLensModelIsLaidOverTheSizeBeforeLevelling() throws {
        // The ultra-wide bends (k1 -0.15) and its table entry is for the 240 x 180 picture. Levelled, the
        // picture is smaller but the lens is the same, so the radius must stay 240.
        let coefficients = [-0.15, 0.02, 0.0]
        let untrusting = WideExtendedCompositionOptions(minimumConfidence: 1)
        let core = WideExtendedCompositionCore(context: context)
        let calibration = MultiPhotoCalibrationProfile.baseline
            .withLensDistortion([ultraWideDistortion(coefficients)], status: [:])
            .withMergeAdjustment(levelAdjustment)
        for roll in [8.0, -12.0] {
            let pair = try levelledPair(rollDegrees: roll, ultraWideDistortion: coefficients)
            let leveling = try XCTUnwrap(pair.leveling)
            let informed = try core.process(
                take: pair.take, dataByAssetID: pair.data, calibration: calibration,
                options: untrusting, outputFormat: .jpeg
            )
            XCTAssertEqual(informed.diagnostics.fields["distortion_source"], "device")
            // Same bytes, levelled offset given by hand, but the lens model laid over the cut picture.
            let turned = MultiPhotoHorizonLeveling.levelledSensorVector(
                x: levelAdjustment.offsetX, y: levelAdjustment.offsetY, rollRadians: leveling.rollRadians
            )
            let cutLongSide = Double(informed.diagnostics.wideWidth)
            let byHand = MultiPhotoMergeAdjustment(
                offsetX: turned.x * 240 / cutLongSide, offsetY: turned.y * 240 / cutLongSide
            )
            let wrongRadius = try core.process(
                take: makeTake(skewMilliseconds: 0), dataByAssetID: pair.data,
                calibration: calibration.withMergeAdjustment(byHand), options: untrusting, outputFormat: .jpeg
            )
            let band = 1...20
            let informedSeam = try differenceFromLevelledScene(
                try decoded(informed), diagnostics: informed.diagnostics, rollRadians: leveling.rollRadians, band: band
            )
            let wrongSeam = try differenceFromLevelledScene(
                try decoded(wrongRadius), diagnostics: wrongRadius.diagnostics, rollRadians: leveling.rollRadians, band: band
            )
            XCTAssertLessThan(informedSeam, wrongSeam * 0.85, "roll \(roll): \(informedSeam) vs \(wrongSeam)")
            // And as good as the same bent lens without Horizon.
            let plainPair = try levelledPair(rollDegrees: nil, ultraWideDistortion: coefficients)
            let plain = try core.process(
                take: plainPair.take, dataByAssetID: plainPair.data, calibration: calibration,
                options: untrusting, outputFormat: .jpeg
            )
            let plainSeam = try differenceFromLevelledScene(
                try decoded(plain), diagnostics: plain.diagnostics, rollRadians: 0, band: band
            )
            XCTAssertLessThan(informedSeam, plainSeam + 1.5, "roll \(roll): \(informedSeam) vs \(plainSeam)")
        }
    }

    func testPairThatWasNotLevelledIsMergedExactlyAsBefore() throws {
        let core = WideExtendedCompositionCore(context: context)
        let pair = try levelledPair(rollDegrees: nil)
        XCTAssertNil(pair.leveling)
        let calibration = MultiPhotoCalibrationProfile.baseline
        let before = try core.process(
            take: pair.take, dataByAssetID: pair.data, calibration: calibration, outputFormat: .jpeg
        )
        // A tilt under half a degree is not levelled either.
        let small = try levelledPair(rollDegrees: 0.3)
        XCTAssertNil(small.leveling)
        XCTAssertEqual(small.data, pair.data)
        // "Not turned, not cut" said out loud gives the same bytes as saying nothing.
        let stated = MultiPhotoHorizonLeveling(rollRadians: 0, sourceWidth: wideWidth, sourceHeight: wideHeight)
        for profile in [calibration, calibration.withMergeAdjustment(levelAdjustment)] {
            let silent = try core.process(
                take: pair.take, dataByAssetID: pair.data, calibration: profile, outputFormat: .jpeg
            )
            let spoken = try core.process(
                take: MultiPhotoTake(
                    takeID: pair.take.takeID, plan: pair.take.plan, commonStart: pair.take.commonStart,
                    assets: pair.take.assets.map { $0.withHorizonLeveling(stated) }
                ),
                dataByAssetID: pair.data, calibration: profile, outputFormat: .jpeg
            )
            XCTAssertEqual(silent.data, spoken.data)
        }
        XCTAssertEqual(before.diagnostics.canvasWidth, 480 - 20, accuracy: 2)
        // One picture levelled and the other not is reported; the merge cannot make up for it.
        let levelled = try levelledPair(rollDegrees: 8)
        let mixed = MultiPhotoTake(
            takeID: pair.take.takeID, plan: pair.take.plan, commonStart: pair.take.commonStart,
            assets: levelled.take.assets.map { $0.role == .backWide ? $0.withHorizonLeveling(nil) : $0 }
        )
        let mismatch = try core.process(
            take: mixed, dataByAssetID: levelled.data, calibration: calibration, outputFormat: .jpeg
        )
        XCTAssertEqual(mismatch.diagnostics.fields["horizon_mismatch"], "true")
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

    /// AUDIT1113: the fields without the ones that change from run to run (time, memory).
    private func stable(_ fields: [String: String]) -> [String: String] {
        fields.filter { !WideExtendedCompositionDiagnostics.performanceFieldKeys.contains($0.key) }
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
