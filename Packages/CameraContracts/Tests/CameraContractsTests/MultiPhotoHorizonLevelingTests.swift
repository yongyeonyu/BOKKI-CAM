import XCTest
@testable import CameraContracts

// MERGEHZ1113: geometry of a picture Horizon levelled before the wide + ultra-wide merge.
final class MultiPhotoHorizonLevelingTests: XCTestCase {
    private let quarter = Double.pi / 2

    func testLevellingTurnsASensorVectorTheWayTheRasterWasTurned() {
        // `HorizonLeveling.level` turns the raster counter-clockwise (as seen) for a positive angle:
        // what was to the right of the centre ends up above it, and y is down here.
        let right = MultiPhotoHorizonLeveling.levelledSensorVector(x: 1, y: 0, rollRadians: quarter)
        XCTAssertEqual(right.x, 0, accuracy: 1e-12)
        XCTAssertEqual(right.y, -1, accuracy: 1e-12)
        let down = MultiPhotoHorizonLeveling.levelledSensorVector(x: 0, y: 1, rollRadians: quarter)
        XCTAssertEqual(down.x, 1, accuracy: 1e-12)
        XCTAssertEqual(down.y, 0, accuracy: 1e-12)
        // A negative angle is the other way, the length is kept, and zero is exact.
        let other = MultiPhotoHorizonLeveling.levelledSensorVector(x: 1, y: 0, rollRadians: -quarter)
        XCTAssertEqual(other.y, 1, accuracy: 1e-12)
        let small = MultiPhotoHorizonLeveling.levelledSensorVector(x: 3, y: 4, rollRadians: 0.2)
        XCTAssertEqual((small.x * small.x + small.y * small.y).squareRoot(), 5, accuracy: 1e-12)
        XCTAssertTrue(MultiPhotoHorizonLeveling.levelledSensorVector(x: 3, y: 4, rollRadians: 0) == (3, 4))
        let back = MultiPhotoHorizonLeveling.unlevelledSensorVector(x: small.x, y: small.y, rollRadians: 0.2)
        XCTAssertEqual(back.x, 3, accuracy: 1e-12)
        XCTAssertEqual(back.y, 4, accuracy: 1e-12)
    }

    func testTurningUprightAndLevellingAgreeInEveryOrientation() {
        // Levelling happens on the stored raster; the picture is turned upright afterwards. The upright
        // form of the rule must give the same vector for every EXIF orientation, mirrored ones included.
        for orientation in 1...8 {
            for roll in [0.14, -0.21] {
                let levelled = MultiPhotoHorizonLeveling.levelledSensorVector(x: 0.03, y: -0.01, rollRadians: roll)
                let expected = MultiPhotoMergeAdjustment.uprightVector(
                    fromSensorX: levelled.x, y: levelled.y, exifOrientation: orientation
                )
                let upright = MultiPhotoMergeAdjustment.uprightVector(
                    fromSensorX: 0.03, y: -0.01, exifOrientation: orientation
                )
                let actual = MultiPhotoHorizonLeveling.levelledUprightVector(
                    x: upright.x, y: upright.y, rollRadians: roll, exifOrientation: orientation
                )
                XCTAssertEqual(actual.x, expected.x, accuracy: 1e-12, "orientation \(orientation)")
                XCTAssertEqual(actual.y, expected.y, accuracy: 1e-12, "orientation \(orientation)")
            }
        }
    }

    func testRegistrationOffsetOfALevelledPictureTurnsAndCountsInTheOriginalPixels() {
        let adjustment = MultiPhotoMergeAdjustment(offsetX: 0.02, offsetY: 0.01)
        // 4032 x 3024 before; cut to 3600 x 2700 (landscape) after a turn of a quarter, to make it plain.
        let leveling = MultiPhotoHorizonLeveling(rollRadians: quarter, sourceWidth: 4032, sourceHeight: 3024)
        // Orientation 1: sensor (0.02, 0.01) * 4032 = (80.64, 40.32) px turns into (40.32, -80.64) px.
        let landscape = adjustment.registrationOffset(
            ultraWideWidth: 3600, ultraWideHeight: 2700, exifOrientation: 1, leveling: leveling
        )
        XCTAssertEqual(landscape.x * 3600, 40.32, accuracy: 1e-9)
        // The merge's y is up: 80.64 px above the centre.
        XCTAssertEqual(landscape.y * 2700, 80.64, accuracy: 1e-9)
        // The four ways a phone is held. Upright pixels (x right, y down) of the levelled vector.
        let expected: [Int: (Double, Double)] = [
            1: (40.32, -80.64), 3: (-40.32, 80.64), 6: (80.64, 40.32), 8: (-80.64, -40.32)
        ]
        for (orientation, pixels) in expected {
            let portrait = orientation == 6 || orientation == 8
            let width = portrait ? 2700.0 : 3600.0, height = portrait ? 3600.0 : 2700.0
            let offset = adjustment.registrationOffset(
                ultraWideWidth: width, ultraWideHeight: height, exifOrientation: orientation, leveling: leveling
            )
            XCTAssertEqual(offset.x * width, pixels.0, accuracy: 1e-9, "orientation \(orientation)")
            XCTAssertEqual(-offset.y * height, pixels.1, accuracy: 1e-9, "orientation \(orientation)")
            // And back: the same offset in the sensor frame of the picture before levelling.
            let sensor = MultiPhotoMergeAdjustment.sensorOffset(
                fromRegistrationX: offset.x, y: offset.y, ultraWideWidth: width, ultraWideHeight: height,
                exifOrientation: orientation, leveling: leveling
            )
            XCTAssertEqual(sensor.x, 0.02, accuracy: 1e-12, "orientation \(orientation)")
            XCTAssertEqual(sensor.y, 0.01, accuracy: 1e-12, "orientation \(orientation)")
        }
    }

    func testOnlyCutIsStillCountedInTheOriginalPixels() {
        // A fixed crop with the phone level: nothing turns, but the picture is smaller.
        let adjustment = MultiPhotoMergeAdjustment(offsetX: 0.02, offsetY: -0.01)
        let leveling = MultiPhotoHorizonLeveling(rollRadians: 0, sourceWidth: 4032, sourceHeight: 3024)
        let offset = adjustment.registrationOffset(
            ultraWideWidth: 3300, ultraWideHeight: 2475, exifOrientation: 1, leveling: leveling
        )
        XCTAssertEqual(offset.x * 3300, 0.02 * 4032, accuracy: 1e-9)
        XCTAssertEqual(-offset.y * 2475, -0.01 * 4032, accuracy: 1e-9)
        // Without the information the same call is the old one, bit for bit.
        let plain = adjustment.registrationOffset(ultraWideWidth: 3300, ultraWideHeight: 2475, exifOrientation: 1)
        let absent = adjustment.registrationOffset(
            ultraWideWidth: 3300, ultraWideHeight: 2475, exifOrientation: 1, leveling: nil
        )
        XCTAssertTrue(plain == absent)
        // A picture that was not cut and not turned gives the old numbers too.
        let untouched = adjustment.registrationOffset(
            ultraWideWidth: 4032, ultraWideHeight: 3024, exifOrientation: 1,
            leveling: MultiPhotoHorizonLeveling(rollRadians: 0, sourceWidth: 4032, sourceHeight: 3024)
        )
        let whole = adjustment.registrationOffset(ultraWideWidth: 4032, ultraWideHeight: 3024, exifOrientation: 1)
        XCTAssertTrue(untouched == whole)
        let unlevelled = MultiPhotoMergeAdjustment.sensorOffset(
            fromRegistrationX: whole.x, y: whole.y, ultraWideWidth: 4032, ultraWideHeight: 3024, exifOrientation: 1
        )
        XCTAssertEqual(unlevelled.x, 0.02, accuracy: 1e-12)
        XCTAssertEqual(unlevelled.y, -0.01, accuracy: 1e-12)
    }

    func testLensModelKeepsItsRadiusOnALevelledPictureAndItsCentreTurns() throws {
        let centred = ResolvedLensDistortion(
            role: .backUltraWide, source: .device, coefficients: [0.1], referenceWidth: 4032, referenceHeight: 3024
        )
        let leveling = MultiPhotoHorizonLeveling(rollRadians: 0.14, sourceWidth: 4032, sourceHeight: 3024)
        // Before: the cut picture was taken for a smaller copy of the whole one.
        let naive = try XCTUnwrap(LensDistortionGeometry.placement(centred, imageWidth: 3400, imageHeight: 2550))
        XCTAssertEqual(naive.radius, 3400, accuracy: 1e-9)
        let levelled = try XCTUnwrap(LensDistortionGeometry.placement(
            centred, imageWidth: 3400, imageHeight: 2550, leveling: leveling
        ))
        XCTAssertEqual(levelled.radius, 4032, accuracy: 1e-9)
        XCTAssertEqual(levelled.centerX, 1700, accuracy: 1e-9)
        XCTAssertEqual(levelled.centerY, 1275, accuracy: 1e-9)
        // Held upright (EXIF 6) the stored raster is still 4032 wide.
        let portrait = try XCTUnwrap(LensDistortionGeometry.placement(
            centred, imageWidth: 2550, imageHeight: 3400, exifOrientation: 6, leveling: leveling
        ))
        XCTAssertEqual(portrait.radius, 4032, accuracy: 1e-9)
        // A photo saved at half size and then levelled: half the radius.
        let half = try XCTUnwrap(LensDistortionGeometry.placement(
            centred, imageWidth: 1700, imageHeight: 1275,
            leveling: MultiPhotoHorizonLeveling(rollRadians: 0.14, sourceWidth: 2016, sourceHeight: 1512)
        ))
        XCTAssertEqual(half.radius, 2016, accuracy: 1e-9)
        // A distortion centre 100 px right of the middle turns with the picture.
        let offCentre = ResolvedLensDistortion(
            role: .backUltraWide, source: .device, coefficients: [0.1],
            centerX: 0.5 + 100.0 / 4032, centerY: 0.5, referenceWidth: 4032, referenceHeight: 3024
        )
        let turned = try XCTUnwrap(LensDistortionGeometry.placement(
            offCentre, imageWidth: 3400, imageHeight: 2550,
            leveling: MultiPhotoHorizonLeveling(rollRadians: quarter, sourceWidth: 4032, sourceHeight: 3024)
        ))
        XCTAssertEqual(turned.centerX, 1700, accuracy: 1e-9)
        XCTAssertEqual(turned.centerY, 1275 - 100, accuracy: 1e-9)
        // No information: as before.
        XCTAssertEqual(
            LensDistortionGeometry.placement(offCentre, imageWidth: 3400, imageHeight: 2550, leveling: nil),
            LensDistortionGeometry.placement(offCentre, imageWidth: 3400, imageHeight: 2550)
        )
    }

    func testAssetCarriesTheLevellingAndOldTakesStillDecode() throws {
        let clock = CaptureClock(nanoseconds: 1_000)
        let plain = MultiPhotoAsset(
            id: "a", role: .backUltraWide, deviceID: "d", url: URL(string: "memory://a")!,
            captureTimestamp: clock, timestampDeltaNanoseconds: 0
        )
        let plainData = try JSONEncoder().encode(plain)
        XCTAssertFalse(String(decoding: plainData, as: UTF8.self).contains("horizonLeveling"))
        XCTAssertNil(try JSONDecoder().decode(MultiPhotoAsset.self, from: plainData).horizonLeveling)
        let leveling = MultiPhotoHorizonLeveling(rollRadians: -0.2, sourceWidth: 4032, sourceHeight: 3024)
        let levelled = plain.withHorizonLeveling(leveling)
        XCTAssertEqual(levelled.id, plain.id)
        XCTAssertEqual(levelled.captureTimestamp, plain.captureTimestamp)
        let decoded = try JSONDecoder().decode(MultiPhotoAsset.self, from: try JSONEncoder().encode(levelled))
        XCTAssertEqual(decoded, levelled)
        XCTAssertEqual(decoded.horizonLeveling, leveling)
        XCTAssertEqual(leveling.sourceLongSide, 4032)
        XCTAssertEqual(leveling.rollDegrees, -0.2 * 180 / .pi, accuracy: 1e-12)
        XCTAssertFalse(MultiPhotoHorizonLeveling(rollRadians: .nan, sourceWidth: 0, sourceHeight: 0).isUsable)
    }
}
