import XCTest
@testable import CameraContracts

// WIDEBIG1112
final class WideExtendedCompositionPolicyTests: XCTestCase {
    func testExistingFOVRawValuesAreUnchangedAndNewCaseRoundTrips() throws {
        XCTAssertEqual(MultiPhotoCompositionFOV.ultraWide.rawValue, "ultraWide")
        XCTAssertEqual(MultiPhotoCompositionFOV.wide.rawValue, "wide")
        XCTAssertEqual(MultiPhotoCompositionFOV.telephoto.rawValue, "telephoto")
        XCTAssertEqual(MultiPhotoCompositionFOV.wideExtended.rawValue, "wideExtended")
        XCTAssertEqual(MultiPhotoCompositionFOV.allCases, [.ultraWide, .wide, .telephoto, .wideExtended])
        XCTAssertEqual(MultiPhotoCompositionFOV.wideExtended.referenceRole, .backWide)
        XCTAssertEqual(MultiPhotoCompositionFOV.wideExtended.zoomFactor, 0.5)
        let request = MultiPhotoCompositionRequest(
            targetFOV: .wideExtended,
            outputDimensions: MultiPhotoDimensions(width: 8064, height: 6048)
        )
        let copy = try JSONDecoder().decode(
            MultiPhotoCompositionRequest.self, from: JSONEncoder().encode(request)
        )
        XCTAssertEqual(copy, request)
        XCTAssertEqual(MultiPhotoMergeMode.allCases.map(\.rawValue), ["off", "wideExtended"])
    }

    func testCanvasIsWideTimesZoomRatioAtNativeDensity() throws {
        let canvas = try XCTUnwrap(WideExtendedCompositionPolicy.canvas(
            wide: MultiPhotoDimensions(width: 4032, height: 3024), zoomRatio: 2
        ))
        XCTAssertEqual(canvas.dimensions, MultiPhotoDimensions(width: 8064, height: 6048))
        XCTAssertEqual(canvas.wideDimensions, MultiPhotoDimensions(width: 4032, height: 3024))
        XCTAssertEqual(canvas.appliedScale, 1)

        // The margin on each side stays a whole number of pixels.
        let odd = try XCTUnwrap(WideExtendedCompositionPolicy.canvas(
            wide: MultiPhotoDimensions(width: 4031, height: 3024), zoomRatio: 2.07
        ))
        XCTAssertEqual((odd.dimensions.width - 4031) % 2, 0)
        XCTAssertEqual((odd.dimensions.height - 3024) % 2, 0)
        XCTAssertEqual(Double(odd.dimensions.width), 4031 * 2.07, accuracy: 1.5)
    }

    func testCanvasIsCappedAt64MegapixelsWithProportionalScale() throws {
        let canvas = try XCTUnwrap(WideExtendedCompositionPolicy.canvas(
            wide: MultiPhotoDimensions(width: 8064, height: 6048), zoomRatio: 2
        ))
        XCTAssertLessThanOrEqual(canvas.dimensions.pixelCount, 64_000_000)
        XCTAssertGreaterThan(canvas.dimensions.pixelCount, 63_000_000)
        XCTAssertEqual(canvas.appliedScale, (64.0 / (48.771072 * 4)).squareRoot(), accuracy: 0.002)
        XCTAssertEqual(
            Double(canvas.dimensions.width) / Double(canvas.wideDimensions.width), 2, accuracy: 0.001
        )
        XCTAssertEqual(
            Double(canvas.dimensions.width) / Double(canvas.dimensions.height), 4.0 / 3.0, accuracy: 0.001
        )
        XCTAssertNil(WideExtendedCompositionPolicy.canvas(
            wide: MultiPhotoDimensions(width: 0, height: 3024), zoomRatio: 2
        ))
    }

    func testZoomRatioComesFromCalibrationAndFallsBackToBaseline() {
        XCTAssertEqual(WideExtendedCompositionPolicy.zoomRatio(calibration: nil), 2)
        XCTAssertEqual(WideExtendedCompositionPolicy.zoomRatio(calibration: .baseline), 2)
        let measured = MultiPhotoCalibrationProfile(version: "avfoundation-fov-v1", lenses: [
            .backUltraWide: MultiPhotoLensCalibration(zoomFactor: 0.48),
            .backWide: MultiPhotoLensCalibration(zoomFactor: 1)
        ])
        XCTAssertEqual(WideExtendedCompositionPolicy.zoomRatio(calibration: measured), 1 / 0.48, accuracy: 0.0001)
        let implausible = MultiPhotoCalibrationProfile(version: "x", lenses: [
            .backUltraWide: MultiPhotoLensCalibration(zoomFactor: 0.9),
            .backWide: MultiPhotoLensCalibration(zoomFactor: 1)
        ])
        XCTAssertEqual(WideExtendedCompositionPolicy.zoomRatio(calibration: implausible), 2)
    }

    func testMeasuredRatioOfADeviceModelBeatsTheCalculatedOne() {
        XCTAssertEqual(WideExtendedCompositionPolicy.zoomRatio(calibration: nil, deviceModel: "iPhone12,3"), 1.93)
        XCTAssertEqual(WideExtendedCompositionPolicy.zoomRatio(calibration: .baseline, deviceModel: "iPhone12,3"), 1.93)
        XCTAssertEqual(WideExtendedCompositionPolicy.zoomRatio(calibration: nil, deviceModel: "iPhone99,9"), 2)
    }

    func testRequestNeedsTheChoiceAndBothLensesButNoCalibration() throws {
        let wide = MultiPhotoDimensions(width: 4032, height: 3024)
        XCTAssertNil(WideExtendedCompositionPolicy.request(
            mode: .off, selectedRoles: [.backUltraWide, .backWide], wideDimensions: wide, calibration: nil
        ))
        XCTAssertNil(WideExtendedCompositionPolicy.request(
            mode: .wideExtended, selectedRoles: [.backWide, .backTelephoto], wideDimensions: wide, calibration: nil
        ))
        let request = try XCTUnwrap(WideExtendedCompositionPolicy.request(
            mode: .wideExtended, selectedRoles: [.backUltraWide, .backWide, .front],
            wideDimensions: wide, calibration: nil
        ))
        XCTAssertEqual(request.targetFOV, .wideExtended)
        XCTAssertEqual(request.outputDimensions, MultiPhotoDimensions(width: 8064, height: 6048))
        XCTAssertEqual(request.calibrationVersion, "baseline-v1")
    }

    func testTimingLimitIsRelaxedTo1500MillisecondsAndSkewIsMeasured() {
        func take(skewMilliseconds: Int64, roles: [MultiCameraRole] = [.backWide, .backUltraWide]) -> MultiPhotoTake {
            let start = CaptureClock(nanoseconds: 9_000_000_000)
            return MultiPhotoTake(
                takeID: "take",
                plan: MultiPhotoCapturePlan(kind: .sequential, isExactSimultaneous: false),
                commonStart: start,
                assets: roles.enumerated().map { index, role in
                    let timestamp = CaptureClock(
                        nanoseconds: start.nanoseconds + Int64(index) * skewMilliseconds * 1_000_000
                    )
                    return MultiPhotoAsset(
                        id: role.rawValue, role: role, deviceID: role.rawValue,
                        url: URL(string: "memory://\(role.rawValue)")!,
                        captureTimestamp: timestamp, hostTimestamp: timestamp,
                        timestampDeltaNanoseconds: 0
                    )
                }
            )
        }
        XCTAssertEqual(WideExtendedCompositionPolicy.captureSkewNanoseconds(in: take(skewMilliseconds: 180)), 180_000_000)
        XCTAssertNil(WideExtendedCompositionPolicy.blockReason(for: take(skewMilliseconds: 180)))
        XCTAssertNil(WideExtendedCompositionPolicy.blockReason(for: take(skewMilliseconds: 895)), "iPhone 11 Pro, measured")
        XCTAssertNil(WideExtendedCompositionPolicy.blockReason(for: take(skewMilliseconds: 1500)))
        XCTAssertEqual(
            WideExtendedCompositionPolicy.blockReason(for: take(skewMilliseconds: 1501)),
            "wide_extended_capture_skew_ms=1501"
        )
        XCTAssertEqual(
            WideExtendedCompositionPolicy.blockReason(for: take(skewMilliseconds: 0, roles: [.backWide, .backTelephoto])),
            "wide_extended_role_missing_or_duplicated=backUltraWide"
        )
        XCTAssertNil(WideExtendedCompositionPolicy.captureSkewNanoseconds(
            in: take(skewMilliseconds: 0, roles: [.backWide])
        ))
    }
}
