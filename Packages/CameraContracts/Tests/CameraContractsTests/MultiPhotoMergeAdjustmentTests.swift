import CoreGraphics
import XCTest
@testable import CameraContracts

// MERGEADJ1113
final class MultiPhotoMergeAdjustmentTests: XCTestCase {
    func testIdentityIsTheSensorCentreAtTheTableValues() {
        let identity = MultiPhotoMergeAdjustment.identity
        XCTAssertEqual(identity.offsetX, 0)
        XCTAssertEqual(identity.offsetY, 0)
        XCTAssertEqual(identity.scale, 1)
        XCTAssertEqual(identity.ultraWideK1Delta, 0)
        XCTAssertTrue(identity.isIdentity)
        XCTAssertFalse(MultiPhotoMergeAdjustment(offsetX: 0.0005).isIdentity)
    }

    func testValuesAreClampedAndNonFiniteOnesFallBack() {
        let wild = MultiPhotoMergeAdjustment(offsetX: 1, offsetY: -1, scale: 3, ultraWideK1Delta: -9)
        XCTAssertEqual(wild.offsetX, 0.05)
        XCTAssertEqual(wild.offsetY, -0.05)
        XCTAssertEqual(wild.scale, 1.05)
        XCTAssertEqual(wild.ultraWideK1Delta, -0.30)
        XCTAssertEqual(MultiPhotoMergeAdjustment(scale: 0.1).scale, 0.95)
        XCTAssertTrue(MultiPhotoMergeAdjustment(
            offsetX: .nan, offsetY: .infinity, scale: .nan, ultraWideK1Delta: -.infinity
        ).isIdentity)
    }

    func testOneStepIsTheSmallestStepOfEachValue() {
        let identity = MultiPhotoMergeAdjustment.identity
        XCTAssertEqual(identity.stepped(.offsetX, by: 1).offsetX, 0.0005)
        XCTAssertEqual(identity.stepped(.offsetY, by: -1).offsetY, -0.0005)
        XCTAssertEqual(identity.stepped(.scale, by: 1).scale, 1.001)
        XCTAssertEqual(identity.stepped(.ultraWideK1Delta, by: -1).ultraWideK1Delta, -0.005)
        // About 2 px on a 4032 px photo.
        XCTAssertEqual(MultiPhotoMergeAdjustment.offsetStep * 4032, 2.016, accuracy: 1e-9)
    }

    func testRepeatedPressesNeverDrift() {
        for field in MultiPhotoMergeAdjustment.Field.allCases {
            var value = MultiPhotoMergeAdjustment.identity
            for _ in 0..<37 { value = value.stepped(field, by: 1) }
            XCTAssertEqual(value, MultiPhotoMergeAdjustment.identity.stepped(field, by: 37), field.rawValue)
            for _ in 0..<37 { value = value.stepped(field, by: -1) }
            XCTAssertTrue(value.isIdentity, field.rawValue)
            // Far past both limits and back to the middle.
            for _ in 0..<500 { value = value.stepped(field, by: 1) }
            for _ in 0..<1000 { value = value.stepped(field, by: -1) }
            XCTAssertEqual(value, MultiPhotoMergeAdjustment.identity.stepped(field, by: -1000), field.rawValue)
        }
    }

    func testStepsStopAtTheLimits() {
        let high = MultiPhotoMergeAdjustment.identity
            .stepped(.offsetX, by: 1000).stepped(.offsetY, by: -1000)
            .stepped(.scale, by: 1000).stepped(.ultraWideK1Delta, by: 1000)
        XCTAssertEqual(high.offsetX, 0.05, accuracy: 1e-12)
        XCTAssertEqual(high.offsetY, -0.05, accuracy: 1e-12)
        XCTAssertEqual(high.scale, 1.05, accuracy: 1e-12)
        XCTAssertEqual(high.ultraWideK1Delta, 0.30, accuracy: 1e-12)
        XCTAssertEqual(MultiPhotoMergeAdjustment.identity.stepped(.scale, by: -1000).scale, 0.95, accuracy: 1e-12)
        // One step back from a limit is one step, not a jump.
        XCTAssertEqual(high.stepped(.offsetX, by: -1).offsetX, 0.0495, accuracy: 1e-12)
    }

    func testAValueOffTheGridSnapsToItOnTheFirstPress() {
        let loose = MultiPhotoMergeAdjustment(offsetX: 0.00123, scale: 1.0004)
        XCTAssertEqual(loose.stepped(.offsetX, by: 1).offsetX, 0.0015, accuracy: 1e-12)
        XCTAssertEqual(loose.stepped(.scale, by: 1).scale, 1.001, accuracy: 1e-12)
    }

    func testEveryOrientationRoundTripsAndFollowsThePointConvention() {
        for orientation in 1...8 {
            let upright = MultiPhotoMergeAdjustment.uprightVector(fromSensorX: 0.03, y: -0.01, exifOrientation: orientation)
            let back = MultiPhotoMergeAdjustment.sensorVector(
                fromUprightX: upright.x, y: upright.y, exifOrientation: orientation
            )
            XCTAssertEqual(back.x, 0.03, accuracy: 1e-15, "orientation \(orientation)")
            XCTAssertEqual(back.y, -0.01, accuracy: 1e-15, "orientation \(orientation)")
            // The same turn `LensDistortionGeometry.orientedPoint` gives a point: the difference of two
            // turned points of a square picture is the turned difference.
            let from = LensDistortionGeometry.orientedPoint(x: 0.4, y: 0.6, exifOrientation: orientation)
            let to = LensDistortionGeometry.orientedPoint(x: 0.43, y: 0.59, exifOrientation: orientation)
            XCTAssertEqual(to.x - from.x, upright.x, accuracy: 1e-12, "orientation \(orientation)")
            XCTAssertEqual(to.y - from.y, upright.y, accuracy: 1e-12, "orientation \(orientation)")
        }
    }

    func testTheFourCameraOrientations() {
        // Sensor +x (towards the right edge of the landscape sensor picture).
        let adjustment = MultiPhotoMergeAdjustment(offsetX: 0.01)
        // Landscape as the sensor delivers it: still to the right.
        XCTAssertEqual(adjustment.uprightOffset(exifOrientation: 1).x, 0.01)
        XCTAssertEqual(adjustment.uprightOffset(exifOrientation: 1).y, 0)
        // Portrait (picture turned a quarter clockwise): the sensor's right is the bottom.
        XCTAssertEqual(adjustment.uprightOffset(exifOrientation: 6).x, 0)
        XCTAssertEqual(adjustment.uprightOffset(exifOrientation: 6).y, 0.01)
        // Upside-down landscape: to the left.
        XCTAssertEqual(adjustment.uprightOffset(exifOrientation: 3).x, -0.01)
        XCTAssertEqual(adjustment.uprightOffset(exifOrientation: 3).y, 0)
        // Upside-down portrait: the top.
        XCTAssertEqual(adjustment.uprightOffset(exifOrientation: 8).x, 0)
        XCTAssertEqual(adjustment.uprightOffset(exifOrientation: 8).y, -0.01)
    }

    func testClockwiseTurnsMapToExifOrientations() {
        XCTAssertEqual(MultiPhotoMergeAdjustment.exifOrientation(clockwiseDegrees: 0), 1)
        XCTAssertEqual(MultiPhotoMergeAdjustment.exifOrientation(clockwiseDegrees: 90), 6)
        XCTAssertEqual(MultiPhotoMergeAdjustment.exifOrientation(clockwiseDegrees: 180), 3)
        XCTAssertEqual(MultiPhotoMergeAdjustment.exifOrientation(clockwiseDegrees: 270), 8)
        XCTAssertEqual(MultiPhotoMergeAdjustment.exifOrientation(clockwiseDegrees: -90), 8)
        XCTAssertEqual(MultiPhotoMergeAdjustment.exifOrientation(clockwiseDegrees: 450), 6)
        XCTAssertEqual(MultiPhotoMergeAdjustment.exifOrientation(clockwiseDegrees: .nan), 1)
        // The same turn the preview's own focus mapping uses: a quarter turn clockwise takes the sensor
        // picture's top-left corner to the top-right.
        let transform = CameraSourceToDisplayTransform(rotationDegrees: 90, mirrorsHorizontally: false)
        let source = transform.sourcePoint(fromDisplayPoint: CGPoint(x: 1, y: 0))
        XCTAssertEqual(source.x, 0, accuracy: 1e-9)
        XCTAssertEqual(source.y, 0, accuracy: 1e-9)
        let display = LensDistortionGeometry.orientedPoint(x: 0, y: 0, exifOrientation: 6)
        XCTAssertEqual(display.x, 1)
        XCTAssertEqual(display.y, 0)
    }

    func testScreenStepsMoveTheBoxOnScreenInEveryOrientation() {
        for orientation in [1, 3, 6, 8] {
            let right = MultiPhotoMergeAdjustment.identity.steppedUpright(right: 3, down: 0, exifOrientation: orientation)
            XCTAssertEqual(right.uprightOffset(exifOrientation: orientation).x, 0.0015, accuracy: 1e-12)
            XCTAssertEqual(right.uprightOffset(exifOrientation: orientation).y, 0, accuracy: 1e-12)
            let up = MultiPhotoMergeAdjustment.identity.steppedUpright(right: 0, down: -2, exifOrientation: orientation)
            XCTAssertEqual(up.uprightOffset(exifOrientation: orientation).x, 0, accuracy: 1e-12)
            XCTAssertEqual(up.uprightOffset(exifOrientation: orientation).y, -0.001, accuracy: 1e-12)
            XCTAssertTrue(right.steppedUpright(right: -3, down: 0, exifOrientation: orientation).isIdentity)
        }
        // Portrait: "right" on screen is the sensor picture's top (-y).
        let portrait = MultiPhotoMergeAdjustment.identity.steppedUpright(right: 1, down: 0, exifOrientation: 6)
        XCTAssertEqual(portrait.offsetX, 0)
        XCTAssertEqual(portrait.offsetY, -0.0005)
    }

    func testRegistrationOffsetIsAFractionOfEachSideWithYUp() {
        // Portrait photo, 3024 x 4032, box moved right by one step on screen.
        let adjustment = MultiPhotoMergeAdjustment.identity.steppedUpright(right: 1, down: 0, exifOrientation: 6)
        let portrait = adjustment.registrationOffset(ultraWideWidth: 3024, ultraWideHeight: 4032, exifOrientation: 6)
        XCTAssertEqual(portrait.x * 3024, 2.016, accuracy: 1e-9)
        XCTAssertEqual(portrait.y, 0, accuracy: 1e-15)
        // The same adjustment in a landscape photo: sensor -y is the top of the picture.
        let landscape = adjustment.registrationOffset(ultraWideWidth: 4032, ultraWideHeight: 3024, exifOrientation: 1)
        XCTAssertEqual(landscape.x, 0, accuracy: 1e-15)
        XCTAssertEqual(landscape.y * 3024, 2.016, accuracy: 1e-9)   // y up: 2 px towards the top
        let identity = MultiPhotoMergeAdjustment.identity
            .registrationOffset(ultraWideWidth: 4032, ultraWideHeight: 3024, exifOrientation: 6)
        XCTAssertEqual(identity.x, 0)
        XCTAssertEqual(identity.y, 0)
    }

    func testK1DeltaIsAddedToTheTableValuesAndMarkedAsTheUsers() throws {
        let table = ResolvedLensDistortion(
            role: .backUltraWide, source: .measured, coefficients: [0.10],
            referenceWidth: 4032, referenceHeight: 3024, fitResidualPixels: 2.5
        )
        let untouched = MultiPhotoMergeAdjustment.identity.ultraWideDistortion(base: table, photoWidth: 4032, photoHeight: 3024)
        XCTAssertEqual(untouched, table)
        XCTAssertNil(MultiPhotoMergeAdjustment.identity.ultraWideDistortion(base: nil, photoWidth: 4032, photoHeight: 3024))

        let adjusted = try XCTUnwrap(MultiPhotoMergeAdjustment(ultraWideK1Delta: 0.005)
            .ultraWideDistortion(base: table, photoWidth: 3024, photoHeight: 4032))
        XCTAssertEqual(adjusted.source, .user)
        XCTAssertEqual(adjusted.kernelCoefficients.0, 0.105, accuracy: 1e-12)
        XCTAssertEqual(adjusted.kernelCoefficients.1, 0)
        XCTAssertEqual(adjusted.referenceWidth, 4032)
        XCTAssertEqual(adjusted.referenceHeight, 3024)
        XCTAssertEqual(adjusted.fitResidualPixels, 2.5)
    }

    func testK1DeltaAloneMakesAnEntryForALensWithoutOne() throws {
        // A portrait photo: the reference is still the sensor's landscape frame.
        let made = try XCTUnwrap(MultiPhotoMergeAdjustment(ultraWideK1Delta: 0.02)
            .ultraWideDistortion(base: nil, photoWidth: 3024, photoHeight: 4032))
        XCTAssertEqual(made.role, .backUltraWide)
        XCTAssertEqual(made.source, .user)
        XCTAssertEqual(made.coefficients, [0.02, 0, 0])
        XCTAssertEqual(made.centerX, 0.5)
        XCTAssertEqual(made.centerY, 0.5)
        XCTAssertEqual(made.referenceWidth, 4032)
        XCTAssertEqual(made.referenceHeight, 3024)
        XCTAssertFalse(made.isIdentity)
        XCTAssertNil(MultiPhotoMergeAdjustment(ultraWideK1Delta: 0.02)
            .ultraWideDistortion(base: nil, photoWidth: 0, photoHeight: 0))
    }

    func testAK1ThatWouldFoldThePictureIsNotApplied() {
        // -0.30 alone folds a 4:3 picture's corners (1 + 3 k1 s < 0 at s = 1.5625).
        XCTAssertNil(MultiPhotoMergeAdjustment(ultraWideK1Delta: -0.30)
            .ultraWideDistortion(base: nil, photoWidth: 4032, photoHeight: 3024))
        let table = ResolvedLensDistortion(
            role: .backUltraWide, source: .measured, coefficients: [0.10], referenceWidth: 4032, referenceHeight: 3024
        )
        // On top of +0.10 the same change still works.
        XCTAssertEqual(
            MultiPhotoMergeAdjustment(ultraWideK1Delta: -0.20)
                .ultraWideDistortion(base: table, photoWidth: 4032, photoHeight: 3024)?.kernelCoefficients.0 ?? 0,
            -0.10, accuracy: 1e-12
        )
    }

    func testJSONRoundTripsAndMissingValuesAreDefaults() throws {
        let adjustment = MultiPhotoMergeAdjustment(offsetX: 0.0015, offsetY: -0.002, scale: 1.004, ultraWideK1Delta: 0.015)
        XCTAssertEqual(MultiPhotoMergeAdjustment(jsonString: adjustment.jsonString), adjustment)
        // A probe may pass only the values it wants to change.
        let partial = try XCTUnwrap(MultiPhotoMergeAdjustment(jsonString: #"{"offsetX":0.001}"#))
        XCTAssertEqual(partial, MultiPhotoMergeAdjustment(offsetX: 0.001))
        XCTAssertEqual(MultiPhotoMergeAdjustment(jsonString: #"{"scale":9}"#)?.scale, 1.05)
        XCTAssertNil(MultiPhotoMergeAdjustment(jsonString: nil))
        XCTAssertNil(MultiPhotoMergeAdjustment(jsonString: "not json"))
        XCTAssertEqual(MultiPhotoMergeAdjustment.defaultsKey, "camera.multiPhoto.mergeAdjustment")
    }

    func testReadouts() {
        XCTAssertEqual(MultiPhotoMergeAdjustment.pixelLabel(forOffset: 0), "0 px")
        XCTAssertEqual(MultiPhotoMergeAdjustment.pixelLabel(forOffset: 0.0015), "+6 px")
        XCTAssertEqual(MultiPhotoMergeAdjustment.pixelLabel(forOffset: -0.0005), "-2 px")
        XCTAssertEqual(
            MultiPhotoMergeAdjustment(offsetX: 0.0015, offsetY: -0.002, scale: 1.004, ultraWideK1Delta: 0.015).diagnosticFields,
            ["adjust_offset_x": "0.0015", "adjust_offset_y": "-0.0020", "adjust_scale": "1.004", "adjust_k1_delta": "0.015"]
        )
    }

    // MARK: Preview, ratio, profile

    func testWideRectWithoutAnAdjustmentIsUnchanged() {
        let content = CGRect(x: 10, y: 40, width: 390, height: 520)
        XCTAssertEqual(
            MultiPhotoMergePreviewPolicy.wideRect(ultraWideContent: content, zoomRatio: 1.93, wideAspectRatio: 0.75),
            MultiPhotoMergePreviewPolicy.wideRect(
                ultraWideContent: content, zoomRatio: 1.93, wideAspectRatio: 0.75,
                adjustment: .identity, exifOrientation: 6
            )
        )
    }

    func testWideRectMovesWithTheOffsetOnScreenAndShrinksWithTheScale() {
        let content = CGRect(x: 0, y: 0, width: 390, height: 520)
        let plain = MultiPhotoMergePreviewPolicy.wideRect(ultraWideContent: content, zoomRatio: 2)
        // Portrait preview (drawn a quarter turn clockwise): 20 steps right, 10 steps up on screen.
        let adjustment = MultiPhotoMergeAdjustment.identity.steppedUpright(right: 20, down: -10, exifOrientation: 6)
        let moved = MultiPhotoMergePreviewPolicy.wideRect(
            ultraWideContent: content, zoomRatio: 2, adjustment: adjustment, exifOrientation: 6
        )
        // A fraction of the content's long side (520).
        XCTAssertEqual(moved.midX - plain.midX, 0.01 * 520, accuracy: 1e-9)
        XCTAssertEqual(moved.midY - plain.midY, -0.005 * 520, accuracy: 1e-9)
        XCTAssertEqual(moved.size.width, plain.size.width, accuracy: 1e-9)

        let larger = MultiPhotoMergePreviewPolicy.wideRect(
            ultraWideContent: content, zoomRatio: 2, adjustment: MultiPhotoMergeAdjustment(scale: 1.05)
        )
        XCTAssertEqual(larger.width, 390 / 2.1, accuracy: 1e-9)
        XCTAssertEqual(larger.height, 520 / 2.1, accuracy: 1e-9)
        XCTAssertEqual(larger.midX, plain.midX, accuracy: 1e-9)
        XCTAssertEqual(larger.midY, plain.midY, accuracy: 1e-9)
    }

    func testZoomRatioIsMultipliedByTheScaleInsideItsRange() {
        let adjusted = MultiPhotoCalibrationProfile.baseline.withMergeAdjustment(MultiPhotoMergeAdjustment(scale: 1.03))
        XCTAssertEqual(WideExtendedCompositionPolicy.zoomRatio(calibration: adjusted, deviceModel: "iPhone99,9"), 2.06, accuracy: 1e-12)
        XCTAssertEqual(WideExtendedCompositionPolicy.zoomRatio(calibration: adjusted, deviceModel: "iPhone12,3"), 1.93 * 1.03, accuracy: 1e-12)
        XCTAssertEqual(
            WideExtendedCompositionPolicy.zoomRatio(
                calibration: MultiPhotoCalibrationProfile.baseline.withMergeAdjustment(.identity), deviceModel: "iPhone12,3"
            ),
            1.93
        )
        // 3.9 x 1.05 would leave the range the merge accepts.
        let long = MultiPhotoCalibrationProfile(
            version: "test",
            lenses: [.backUltraWide: MultiPhotoLensCalibration(zoomFactor: 1), .backWide: MultiPhotoLensCalibration(zoomFactor: 3.9)],
            mergeAdjustment: MultiPhotoMergeAdjustment(scale: 1.05)
        )
        XCTAssertEqual(WideExtendedCompositionPolicy.zoomRatio(calibration: long, deviceModel: "iPhone99,9"), 4)
        // The canvas and the request follow the same ratio.
        let request = WideExtendedCompositionPolicy.request(
            mode: .wideExtended, selectedRoles: [.backWide, .backUltraWide],
            wideDimensions: MultiPhotoDimensions(width: 4032, height: 3024), calibration: adjusted
        )
        XCTAssertEqual(request?.calibration.mergeAdjustment?.scale, 1.03)
        XCTAssertEqual(
            request?.outputDimensions,
            WideExtendedCompositionPolicy.canvas(
                wide: MultiPhotoDimensions(width: 4032, height: 3024),
                zoomRatio: WideExtendedCompositionPolicy.zoomRatio(calibration: adjusted)
            )?.dimensions
        )
    }

    func testProfileWithoutAnAdjustmentEncodesAndDecodesAsBefore() throws {
        let plain = try JSONEncoder().encode(MultiPhotoCalibrationProfile.baseline)
        XCTAssertFalse(String(decoding: plain, as: UTF8.self).contains("mergeAdjustment"))
        let identity = try JSONEncoder().encode(MultiPhotoCalibrationProfile.baseline.withMergeAdjustment(.identity))
        XCTAssertFalse(String(decoding: identity, as: UTF8.self).contains("mergeAdjustment"))
        // A request stored before the field existed.
        let decoded = try JSONDecoder().decode(MultiPhotoCalibrationProfile.self, from: plain)
        XCTAssertNil(decoded.mergeAdjustment)
        XCTAssertEqual(decoded, .baseline)

        let adjustment = MultiPhotoMergeAdjustment(offsetX: 0.001, scale: 0.998, ultraWideK1Delta: 0.01)
        let adjusted = MultiPhotoCalibrationProfile.baseline.withMergeAdjustment(adjustment)
        let request = MultiPhotoCompositionRequest(targetFOV: .wideExtended, calibration: adjusted)
        let roundTrip = try JSONDecoder().decode(
            MultiPhotoCompositionRequest.self, from: try JSONEncoder().encode(request)
        )
        XCTAssertEqual(roundTrip.calibration.mergeAdjustment, adjustment)
        // Lens values added later keep the adjustment.
        XCTAssertEqual(adjusted.withLensDistortion([], status: [:]).mergeAdjustment, adjustment)
    }
}
