import XCTest
@testable import CameraCore

final class HorizonLockAlgorithmTests: XCTestCase {
    func testLandscapeCaptureBoxKeepsUncroppedPortraitContext() {
        let source = CGSize(width: 3024, height: 4032)
        let crop = VideoFramingGeometry.cropRect(source: source, ratio: 4.0 / 3)
        XCTAssertEqual(crop, CGRect(x: 0, y: 882, width: 3024, height: 2268))
        let preview = CGRect(x: 10, y: 20, width: 378, height: 504)
        let box = VideoFramingGeometry.previewCropRect(source: source, ratio: 4.0 / 3, preview: preview)
        XCTAssertEqual(box, CGRect(x: 10, y: 130.25, width: 378, height: 283.5))
        XCTAssertEqual(box.width / crop.width, box.height / crop.height, accuracy: 1e-10)
    }

    func testLandscapeCaptureBoxRotatesFractionsWithThePreviewCanvas() {
        let source = CGSize(width: 4032, height: 3024)
        let portraitCanvas = CGRect(x: 0, y: 0, width: 378, height: 504)
        let box = VideoFramingGeometry.previewCropRect(
            source: source, ratio: 16.0 / 9, preview: portraitCanvas, quarterTurn: true)
        XCTAssertEqual(box, CGRect(x: 47.25, y: 0, width: 283.5, height: 504))
    }

    func testCaptureBoxAndReadoutUseEvenCropPixelsWithoutUpscaling() {
        for source in [CGSize(width: 3025, height: 4033), CGSize(width: 1814, height: 2418),
                       CGSize(width: 1920, height: 1080)] {
            for ratio in [4.0 / 3, 16.0 / 9, 1.0] {
                let crop = VideoFramingGeometry.cropRect(source: source, ratio: ratio)
                XCTAssertEqual(crop.size, VideoFramingGeometry.croppedSize(source: source, ratio: ratio))
                XCTAssertTrue(CGRect(origin: .zero, size: source).contains(crop))
                XCTAssertEqual(crop.width.truncatingRemainder(dividingBy: 2), 0)
                XCTAssertEqual(crop.height.truncatingRemainder(dividingBy: 2), 0)
                XCTAssertEqual(crop.midX, source.width / 2)
                XCTAssertEqual(crop.midY, source.height / 2)
            }
        }
        XCTAssertEqual(VideoFramingGeometry.previewCropRect(
            source: .zero, ratio: 4.0 / 3, preview: CGRect(x: 0, y: 0, width: 300, height: 400)), .zero)
    }

    func testVideoCropGeometryStaysInsideSourceAndUsesEvenDimensions() {
        let portrait = VideoFramingGeometry.croppedSize(
            source: CGSize(width: 1080, height: 1920), ratio: 4.0 / 3.0)
        XCTAssertEqual(portrait, CGSize(width: 1080, height: 810))
        let landscape = VideoFramingGeometry.croppedSize(
            source: CGSize(width: 3024, height: 4032), ratio: 16.0 / 9.0)
        XCTAssertEqual(landscape, CGSize(width: 3024, height: 1700))
        XCTAssertEqual(VideoFramingGeometry.croppedSize(source: .zero, ratio: 4.0 / 3.0), .zero)
        XCTAssertEqual(VideoFramingGeometry.croppedSize(
            source: CGSize(width: CGFloat.infinity, height: 100), ratio: 1), .zero)
    }

    func testPhotoAspectCropUsesSameIntegralPixelWindowAsSaver() {
        let source = CGSize(width: 4032, height: 3024)
        let crop = VideoFramingGeometry.photoAspectCropRect(source: source, ratio: 1)
        XCTAssertEqual(crop, CGRect(x: 504, y: 0, width: 3024, height: 3024))
        XCTAssertEqual(VideoFramingGeometry.previewCropRect(
            source: source, crop: crop,
            preview: CGRect(x: 10, y: 20, width: 400, height: 300)),
            CGRect(x: 60, y: 20, width: 300, height: 300))

        let fractional = VideoFramingGeometry.photoAspectCropRect(
            source: CGSize(width: 4033, height: 3024), ratio: 4.0 / 3)
        XCTAssertEqual(fractional, CGRect(x: 0, y: 0, width: 4033, height: 3024))
    }

    func testPhotoRasterResizeUsesRequestedDimensionsWithoutUpscaling() {
        XCTAssertEqual(PhotoRasterGeometry.resizedSize(
            source: CGSize(width: 4032, height: 3024),
            requested: CGSize(width: 1920, height: 1440)
        ), CGSize(width: 1920, height: 1440))
        XCTAssertEqual(PhotoRasterGeometry.resizedSize(
            source: CGSize(width: 1800, height: 1350),
            requested: CGSize(width: 1920, height: 1440)
        ), CGSize(width: 1800, height: 1350))
        XCTAssertEqual(PhotoRasterGeometry.resizedSize(
            source: CGSize(width: 4032, height: 3024), requested: nil
        ), CGSize(width: 4032, height: 3024))
    }

    func testPhotoOutputReadoutUsesPerRoleCaptureRotationAfterRawRasterGeometry() throws {
        let roles: [(String, Double)] = [
            ("backWide", 90), ("backUltraWide", 0),
            ("backTelephoto", 180), ("front", 270)
        ]
        let fixtures: [(String, CGSize, CGSize)] = [
            ("4:3", CGSize(width: 4032, height: 3024), CGSize(width: 2016, height: 1512)),
            ("9:16", CGSize(width: 2160, height: 3840), CGSize(width: 1080, height: 1920))
        ]

        for (aspect, source, requested) in fixtures {
            XCTAssertEqual(source.width / source.height,
                           aspect == "4:3" ? 4.0 / 3.0 : 9.0 / 16.0, accuracy: 0.0001)
            for roll in [Double?.none, 12 * Double.pi / 180] {
                let rawSize = PhotoRasterGeometry.resizedSize(source: source, requested: requested)
                let rasterSize = if let roll, abs(roll) > 0.5 * .pi / 180 {
                    HorizonLeveling.outputDimensions(
                        width: Int(rawSize.width), height: Int(rawSize.height), rollRadians: roll
                    )
                } else {
                    rawSize
                }
                for (role, rotation) in roles {
                    let output = try XCTUnwrap(PhotoRasterGeometry.uprightEstimatedOutputSize(
                        source: source,
                        requested: requested,
                        horizonRollRadians: roll,
                        captureRotationDegrees: rotation
                    ), "\(role), \(aspect), roll=\(String(describing: roll))")
                    let swapsAxes = rotation == 90 || rotation == 270
                    XCTAssertEqual(output, swapsAxes
                        ? CGSize(width: rasterSize.height, height: rasterSize.width)
                        : rasterSize,
                        "\(role), \(aspect), roll=\(String(describing: roll))")
                }
            }
        }

        XCTAssertEqual(
            PhotoRasterGeometry.uprightEstimatedOutputSize(
                source: CGSize(width: 4224, height: 2376), requested: nil,
                horizonRollRadians: nil, captureRotationDegrees: 90
            ),
            CGSize(width: 2376, height: 4224),
            "The observed landscape raw raster must be reported in Photos' upright axis order."
        )
        XCTAssertNil(PhotoRasterGeometry.uprightEstimatedOutputSize(
            source: CGSize(width: 4032, height: 3024), requested: nil,
            horizonRollRadians: nil, captureRotationDegrees: 45
        ), "Unsupported/non-cardinal capture rotation must remain pending rather than guess.")
    }

    func testHorizonPhotoGeometryMatchesIntegralSaveCrop() {
        let source = CGSize(width: 4032, height: 3024)
        // FIX26-1028 (#14): a 1° roll is cropped too (no uncovered corner), and by less than 12°.
        let smallCrop = HorizonLeveling.outputCropRect(width: 4032, height: 3024, rollRadians: .pi / 180)
        XCTAssertEqual(smallCrop, smallCrop.integral)
        XCTAssertTrue(CGRect(origin: .zero, size: source).contains(smallCrop))
        XCTAssertLessThan(smallCrop.width, source.width)
        XCTAssertEqual(HorizonLeveling.outputCropRect(width: 4032, height: 3024, rollRadians: 0),
                       CGRect(origin: .zero, size: source))
        let crop = HorizonLeveling.outputCropRect(
            width: 4032, height: 3024, rollRadians: 12 * .pi / 180)
        XCTAssertEqual(crop, crop.integral)
        XCTAssertTrue(CGRect(origin: .zero, size: source).contains(crop))
        XCTAssertEqual(HorizonLeveling.outputDimensions(
            width: 4032, height: 3024, rollRadians: 12 * .pi / 180), crop.size)
        XCTAssertLessThan(crop.width * crop.height, smallCrop.width * smallCrop.height)
    }

    func testHorizonVideoCropRectMatchesEvenOutputRaster() {
        let crop = HorizonLockGeometry.outputCropRect(
            width: 4032, height: 3024, maximumCorrectionDegrees: 30
        )
        let dimensions = HorizonLockGeometry.outputDimensions(
            width: 4032, height: 3024, maximumCorrectionDegrees: 30
        )
        XCTAssertEqual(crop, CGRect(
            x: (4032 - dimensions.width) / 2,
            y: (3024 - dimensions.height) / 2,
            width: dimensions.width,
            height: dimensions.height
        ))
        XCTAssertEqual(crop.width.truncatingRemainder(dividingBy: 2), 0)
        XCTAssertEqual(crop.height.truncatingRemainder(dividingBy: 2), 0)
    }

    func testPreviewScaleInterpolationIsIndependentOfSampleCadence() {
        let single = PhotoHorizonPreviewPolicy.nextScale(current: 1, target: 1.6, elapsed: 1.0 / 30)
        var half = PhotoHorizonPreviewPolicy.nextScale(current: 1, target: 1.6, elapsed: 1.0 / 60)
        half = PhotoHorizonPreviewPolicy.nextScale(current: half, target: 1.6, elapsed: 1.0 / 60)
        XCTAssertEqual(half, single, accuracy: 1e-10)
        XCTAssertEqual(PhotoHorizonPreviewPolicy.nextScale(current: 1, target: 2, elapsed: .nan), 1)
        XCTAssertEqual(PhotoHorizonPreviewPolicy.correctionRadians(residual: .nan), 0)
        XCTAssertEqual(PhotoHorizonPreviewPolicy.correctionRadians(residual: .pi / 6), .pi / 6,
                       accuracy: 1e-10)
    }

    func testPhotoTransitionUsesHalfWidthAroundEveryDiagonal() {
        func correction(_ degrees: Double) -> Double {
            PhotoHorizonPreviewPolicy.correctionRadians(residual: degrees * .pi / 180) * 180 / .pi
        }
        for base in [-180.0, -90, 0, 90, 180] {
            XCTAssertEqual(correction(base + 37.5), 37.5, accuracy: 1e-9)
            XCTAssertEqual(correction(base + 41.25), 20.625, accuracy: 1e-9)
            XCTAssertEqual(correction(base + 45), 0, accuracy: 1e-9)
            XCTAssertEqual(correction(base + 48.75), -20.625, accuracy: 1e-9)
            XCTAssertEqual(correction(base + 52.5), -37.5, accuracy: 1e-9)
            XCTAssertEqual(correction(base + 60), -30, accuracy: 1e-9)
            XCTAssertLessThan(abs(correction(base + 45 - 0.001)
                - correction(base + 45 + 0.001)), 0.00001)
        }
        for angle in stride(from: 0.0, through: 90, by: 0.25) {
            XCTAssertEqual(correction(-angle), -correction(angle), accuracy: 1e-9)
            XCTAssertTrue(correction(angle).isFinite)
        }
    }

    func testCropTracksFormatChangesAndModeReset() {
        var filter = HorizonLockAngleFilter(mode: .lock360)
        for mode in [HorizonLockMode.lock360, .off, .lock360] {
            filter.reset(mode: mode)
            for (width, height) in [(4032, 3024), (3024, 4032), (1920, 1080), (0, 0)] {
                for roll in [-Double.pi, 0, Double.pi] {
                    let transform = filter.transform(rollRadians: roll, timestamp: 1,
                                                     width: width, height: height)
                    XCTAssertEqual(transform.cropScale, HorizonLockGeometry.fixedCropScale(
                        width: width, height: height,
                        maximumCorrectionDegrees: mode.fixedCropMaximumDegrees))
                }
            }
        }
    }

    func testRollRemainsContinuousAcrossWrappedBoundary() {
        var filter = HorizonLockAngleFilter(mode: .lock360)
        let before = filter.transform(rollRadians: 179 * .pi / 180, timestamp: 1,
                                      width: 4032, height: 3024)
        let after = filter.transform(rollRadians: -179 * .pi / 180, timestamp: 2,
                                     width: 4032, height: 3024)
        XCTAssertEqual(after.rotationDegrees - before.rotationDegrees, -2, accuracy: 1e-10)
        XCTAssertEqual(after.cropScale, before.cropScale)
        XCTAssertEqual(after.presentationTimestamp, 2)
        XCTAssertEqual(after.hostTimestamp, 2)
    }
}
