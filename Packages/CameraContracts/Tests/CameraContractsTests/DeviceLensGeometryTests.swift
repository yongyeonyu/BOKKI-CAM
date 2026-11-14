import XCTest
@testable import CameraContracts

// DEVCAL1113: the phone's own lens values and the merge defaults worked out from them.
final class DeviceLensGeometryTests: XCTestCase {
    private func reading(
        fx: Double, fy: Double? = nil, cx: Double = 960, cy: Double = 540,
        width: Int = 1920, height: Int = 1080, lensPosition: Double? = nil, uptime: Double = 100
    ) -> LensIntrinsicsReading {
        LensIntrinsicsReading(
            focalLengthX: fx, focalLengthY: fy ?? fx, principalPointX: cx, principalPointY: cy,
            frameWidth: width, frameHeight: height, lensPosition: lensPosition, uptimeSeconds: uptime
        )
    }

    private let identity = LensExtrinsics(rotation: [1, 0, 0, 0, 1, 0, 0, 0, 1], translation: [0, 0, 0])

    /// X_wide = R * X_ultraWide with the wide's optical axis turned by `angle` towards the ultra-wide's
    /// +x (picture right): R^T * e_z = (sin, 0, cos).
    private func yaw(_ angle: Double) -> LensExtrinsics {
        LensExtrinsics(
            rotation: [cos(angle), 0, sin(angle), 0, 1, 0, -sin(angle), 0, cos(angle)],
            translation: [0, 0, 0]
        )
    }

    /// The same about the x axis: the wide's optical axis turned towards the ultra-wide's +y (picture down).
    private func pitchDown(_ angle: Double) -> LensExtrinsics {
        LensExtrinsics(
            rotation: [1, 0, 0, 0, cos(angle), sin(angle), 0, -sin(angle), cos(angle)],
            translation: [0, 0, 0]
        )
    }

    // The iPhone 11 Pro measured on 11/13 (1920x1080 preview feeds).
    private var phoneUltraWide: LensIntrinsicsReading {
        reading(fx: 718.717, fy: 718.631, cx: 960.513, cy: 539.487)
    }
    private var phoneExtrinsics: LensExtrinsics {
        LensExtrinsics(columnMajor: [
            1.00000, 0.00032, -0.00274,
            -0.00033, 1.00000, -0.00172,
            0.00273, 0.00172, 0.99999,
            7.607, 12.953, -0.258
        ])!
    }

    // MARK: Ratio

    func testZoomRatioIsTheRatioOfTheFocalLengthsPerFrameWidth() throws {
        let ratio = try XCTUnwrap(DeviceLensGeometry.zoomRatio(
            wide: reading(fx: 1384.536, cx: 960.340, cy: 531.415), ultraWide: phoneUltraWide
        ))
        XCTAssertEqual(ratio, 1.9264, accuracy: 0.0001)
        let refocused = try XCTUnwrap(DeviceLensGeometry.zoomRatio(
            wide: reading(fx: 1364.409, cx: 960.127, cy: 539.470), ultraWide: phoneUltraWide
        ))
        XCTAssertEqual(refocused, 1.8984, accuracy: 0.0001)
        // Feeds of different sizes compare through their own widths.
        let halfSize = try XCTUnwrap(DeviceLensGeometry.zoomRatio(
            wide: reading(fx: 1384.536), ultraWide: reading(fx: 718.717 / 2, cx: 480, cy: 270, width: 960, height: 540)
        ))
        XCTAssertEqual(halfSize, 1.9264, accuracy: 0.0001)
    }

    func testZoomRatioIsRefusedWhenAReadingCannotBeTrusted() {
        let wide = reading(fx: 1400), ultraWide = reading(fx: 700)
        XCTAssertEqual(DeviceLensGeometry.zoomRatio(wide: wide, ultraWide: ultraWide), 2)
        XCTAssertNil(DeviceLensGeometry.zoomRatio(wide: nil, ultraWide: ultraWide))
        XCTAssertNil(DeviceLensGeometry.zoomRatio(wide: wide, ultraWide: nil))
        // Fresh within two seconds of the moment asked about.
        XCTAssertEqual(DeviceLensGeometry.zoomRatio(wide: wide, ultraWide: ultraWide, uptime: 101.5), 2)
        XCTAssertNil(DeviceLensGeometry.zoomRatio(wide: wide, ultraWide: ultraWide, uptime: 103))
        XCTAssertNil(DeviceLensGeometry.zoomRatio(
            wide: wide, ultraWide: reading(fx: 700, uptime: 90), uptime: 100.5
        ))
        // Outside what the merge accepts (1.2…4).
        XCTAssertNil(DeviceLensGeometry.zoomRatio(wide: reading(fx: 700), ultraWide: ultraWide))
        XCTAssertNil(DeviceLensGeometry.zoomRatio(wide: reading(fx: 3500), ultraWide: ultraWide))
        // Not numbers a lens has.
        XCTAssertNil(DeviceLensGeometry.zoomRatio(wide: reading(fx: 0), ultraWide: ultraWide))
        XCTAssertNil(DeviceLensGeometry.zoomRatio(wide: reading(fx: -1400), ultraWide: ultraWide))
        XCTAssertNil(DeviceLensGeometry.zoomRatio(wide: reading(fx: .nan), ultraWide: ultraWide))
        XCTAssertNil(DeviceLensGeometry.zoomRatio(wide: reading(fx: 1400, cx: 2500), ultraWide: ultraWide))
        // 16:9 against 4:3: the focal lengths are not per the same picture.
        XCTAssertNil(DeviceLensGeometry.zoomRatio(
            wide: wide, ultraWide: reading(fx: 700, cx: 960, cy: 720, width: 1920, height: 1440)
        ))
    }

    // MARK: Centre offset

    func testCentredLensesWithParallelAxesGiveNoOffset() throws {
        let offset = try XCTUnwrap(DeviceLensGeometry.wideCentreOffset(
            wide: reading(fx: 1400), ultraWide: reading(fx: 700), ultraWideToWide: identity
        ))
        XCTAssertEqual(offset.x, 0, accuracy: 1e-12)
        XCTAssertEqual(offset.y, 0, accuracy: 1e-12)
    }

    func testWideOpticalCentreRightOfItsPictureCentrePutsTheWidePictureLeft() throws {
        // The wide's axis lands 19.2 px right of its picture's centre, so the picture's centre looks
        // 19.2 wide pixels = 9.6 ultra-wide pixels LEFT of where the axes meet.
        let offset = try XCTUnwrap(DeviceLensGeometry.wideCentreOffset(
            wide: reading(fx: 1400, cx: 960 + 19.2, cy: 540 + 9.6), ultraWide: reading(fx: 700),
            ultraWideToWide: identity
        ))
        XCTAssertEqual(offset.x, -9.6 / 1920, accuracy: 1e-9)
        XCTAssertEqual(offset.y, -4.8 / 1920, accuracy: 1e-9)
    }

    func testUltraWideOpticalCentreRightOfItsPictureCentrePutsTheWidePictureRight() throws {
        let offset = try XCTUnwrap(DeviceLensGeometry.wideCentreOffset(
            wide: reading(fx: 1400), ultraWide: reading(fx: 700, cx: 960 + 9.6, cy: 540 - 4.8),
            ultraWideToWide: identity
        ))
        XCTAssertEqual(offset.x, 9.6 / 1920, accuracy: 1e-9)
        // y is a fraction of the LONG side as well.
        XCTAssertEqual(offset.y, -4.8 / 1920, accuracy: 1e-9)
    }

    func testWideAxisTurnedTowardsPictureRightPutsTheWidePictureRight() throws {
        let right = try XCTUnwrap(DeviceLensGeometry.wideCentreOffset(
            wide: reading(fx: 1400), ultraWide: reading(fx: 700), ultraWideToWide: yaw(0.01)
        ))
        XCTAssertEqual(right.x, 700 * tan(0.01) / 1920, accuracy: 1e-9)
        XCTAssertEqual(right.y, 0, accuracy: 1e-9)
        let down = try XCTUnwrap(DeviceLensGeometry.wideCentreOffset(
            wide: reading(fx: 1400), ultraWide: reading(fx: 700, fy: 690), ultraWideToWide: pitchDown(0.01)
        ))
        XCTAssertEqual(down.x, 0, accuracy: 1e-9)
        XCTAssertEqual(down.y, 690 * tan(0.01) / 1920, accuracy: 1e-9)
        // The opposite turn is the opposite offset: the direction is not a coincidence.
        let left = try XCTUnwrap(DeviceLensGeometry.wideCentreOffset(
            wide: reading(fx: 1400), ultraWide: reading(fx: 700), ultraWideToWide: yaw(-0.01)
        ))
        XCTAssertEqual(left.x, -right.x, accuracy: 1e-9)
    }

    func testTheDistanceBetweenTheLensesDoesNotMoveTheOffset() throws {
        let apart = LensExtrinsics(rotation: identity.rotation, translation: [7.6, 12.9, -0.3])
        let offset = try XCTUnwrap(DeviceLensGeometry.wideCentreOffset(
            wide: reading(fx: 1400), ultraWide: reading(fx: 700), ultraWideToWide: apart
        ))
        XCTAssertEqual(offset.x, 0, accuracy: 1e-12)
        XCTAssertEqual(offset.y, 0, accuracy: 1e-12)
    }

    func testOffsetIsUnknownWithoutTheAngleBetweenTheLensesOrWithNumbersThatAreNotARotation() throws {
        let wide = reading(fx: 1400, cx: 979.2), ultraWide = reading(fx: 700)
        XCTAssertNil(DeviceLensGeometry.wideCentreOffset(wide: wide, ultraWide: ultraWide, ultraWideToWide: nil))
        let scaled = LensExtrinsics(rotation: [2, 0, 0, 0, 2, 0, 0, 0, 2], translation: [0, 0, 0])
        XCTAssertFalse(scaled.isSane)
        XCTAssertNil(DeviceLensGeometry.wideCentreOffset(wide: wide, ultraWide: ultraWide, ultraWideToWide: scaled))
        let mirrored = LensExtrinsics(rotation: [-1, 0, 0, 0, 1, 0, 0, 0, 1], translation: [0, 0, 0])
        XCTAssertFalse(mirrored.isSane)
        // The optical centres alone can still be asked for.
        let partial = try XCTUnwrap(DeviceLensGeometry.wideCentreOffset(
            wide: wide, ultraWide: ultraWide, ultraWideToWide: nil, requiresRotation: false
        ))
        XCTAssertEqual(partial.x, -9.6 / 1920, accuracy: 1e-9)
        // Stale readings and an offset beyond what the adjustment itself may reach are refused.
        XCTAssertNil(DeviceLensGeometry.wideCentreOffset(
            wide: wide, ultraWide: ultraWide, ultraWideToWide: identity, uptime: 110
        ))
        XCTAssertNil(DeviceLensGeometry.wideCentreOffset(
            wide: reading(fx: 1400), ultraWide: ultraWide, ultraWideToWide: yaw(0.2)
        ))
    }

    func testMeasuredPhoneGivesTheseValues() throws {
        // What the model predicts for the iPhone 11 Pro read on 11/13; pixels are on a 4032 px photo.
        let first = try XCTUnwrap(DeviceLensGeometry.wideCentreOffset(
            wide: reading(fx: 1384.536, cx: 960.340, cy: 531.415), ultraWide: phoneUltraWide,
            ultraWideToWide: phoneExtrinsics
        ))
        XCTAssertEqual(first.x * 4032, -3.43, accuracy: 0.05)
        XCTAssertEqual(first.y * 4032, 5.69, accuracy: 0.05)
        let second = try XCTUnwrap(DeviceLensGeometry.wideCentreOffset(
            wide: reading(fx: 1364.409, cx: 960.127, cy: 539.470), ultraWide: phoneUltraWide,
            ultraWideToWide: phoneExtrinsics
        ))
        XCTAssertEqual(second.x * 4032, -3.20, accuracy: 0.05)
        XCTAssertEqual(second.y * 4032, -3.09, accuracy: 0.05)
        // A subject one metre away pulls the wide's place by this much more.
        let parallax = try XCTUnwrap(DeviceLensGeometry.parallaxPerInverseMetre(
            ultraWide: phoneUltraWide, ultraWideToWide: phoneExtrinsics
        ))
        XCTAssertEqual(parallax.x * 4032, -11.5, accuracy: 0.1)
        XCTAssertEqual(parallax.y * 4032, -19.5, accuracy: 0.1)
    }

    // MARK: Baseline

    func testBaselinePointsToWhereTheWideLensSits() throws {
        // X_wide = X_ultraWide + (10, 0, 0): the wide lens is at (-10, 0, 0) for the ultra-wide.
        let apart = LensExtrinsics(rotation: identity.rotation, translation: [10, 0, 0])
        let baseline = try XCTUnwrap(DeviceLensGeometry.baselineDirection(ultraWideToWide: apart))
        XCTAssertEqual(baseline.x, -1, accuracy: 1e-12)
        XCTAssertEqual(baseline.y, 0, accuracy: 1e-12)
        XCTAssertEqual(baseline.millimetres, 10, accuracy: 1e-12)
        let parallax = try XCTUnwrap(DeviceLensGeometry.parallaxPerInverseMetre(
            ultraWide: reading(fx: 700), ultraWideToWide: apart
        ))
        XCTAssertEqual(parallax.x, 700 * -10 / 1000 / 1920, accuracy: 1e-12)
        XCTAssertEqual(parallax.y, 0, accuracy: 1e-12)
        XCTAssertNil(DeviceLensGeometry.baselineDirection(ultraWideToWide: identity))
        XCTAssertNil(DeviceLensGeometry.baselineDirection(ultraWideToWide: nil))
        let phone = try XCTUnwrap(DeviceLensGeometry.baselineDirection(ultraWideToWide: phoneExtrinsics))
        XCTAssertEqual(phone.millimetres, 15.02, accuracy: 0.02)
    }

    // MARK: Stored defaults

    private func snapshot(model: String = "iPhone12,3") -> DeviceLensGeometrySnapshot {
        DeviceLensGeometrySnapshot(
            deviceModel: model,
            wide: reading(fx: 1384.536, cx: 960.340, cy: 531.415, lensPosition: 0.7725),
            ultraWide: phoneUltraWide,
            ultraWideToWide: phoneExtrinsics
        )
    }

    func testDefaultsAreBuiltFromAFreshSnapshotAndSurviveJSON() throws {
        let defaults = try XCTUnwrap(DeviceLensDefaults(snapshot: snapshot(), uptime: 100.2, readAt: 1_800_000_000))
        XCTAssertEqual(defaults.zoomRatio, 1.9264, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(defaults.offsetX) * 4032, -3.43, accuracy: 0.05)
        XCTAssertEqual(defaults.source, "device")
        XCTAssertEqual(defaults.deviceModel, "iPhone12,3")
        XCTAssertEqual(defaults.raw?.wide?.lensPosition, 0.7725)
        let decoded = try XCTUnwrap(DeviceLensDefaults(jsonString: defaults.jsonString))
        XCTAssertEqual(decoded, defaults)
        XCTAssertNil(DeviceLensDefaults(jsonString: nil))
        XCTAssertNil(DeviceLensDefaults(jsonString: "{\"zoomRatio\":"))
        // Nothing fresh, nothing built.
        XCTAssertNil(DeviceLensDefaults(snapshot: snapshot(), uptime: 200, readAt: 0))
        XCTAssertNil(DeviceLensDefaults(snapshot: DeviceLensGeometrySnapshot(deviceModel: "x"), uptime: 100, readAt: 0))
        // Without the angle between the lenses the ratio stands and the offset is unknown.
        var noExtrinsics = snapshot()
        noExtrinsics.ultraWideToWide = nil
        let ratioOnly = try XCTUnwrap(DeviceLensDefaults(snapshot: noExtrinsics, uptime: 100, readAt: 0))
        XCTAssertNil(ratioOnly.offsetX)
        XCTAssertNil(ratioOnly.offsetY)
        XCTAssertEqual(try XCTUnwrap(DeviceLensDefaults(jsonString: ratioOnly.jsonString)), ratioOnly)
    }

    func testAStoredValueIsRewrittenOnlyWhenTheRatioMoved() {
        let stored = DeviceLensDefaults(zoomRatio: 1.926, deviceModel: "iPhone12,3", readAt: 0)
        XCTAssertTrue(stored.shouldStore(replacing: nil))
        XCTAssertFalse(DeviceLensDefaults(zoomRatio: 1.928, deviceModel: "iPhone12,3", readAt: 9)
            .shouldStore(replacing: stored))
        XCTAssertTrue(DeviceLensDefaults(zoomRatio: 1.898, deviceModel: "iPhone12,3", readAt: 9)
            .shouldStore(replacing: stored))
        XCTAssertTrue(DeviceLensDefaults(zoomRatio: 1.926, deviceModel: "iPhone19,1", readAt: 9)
            .shouldStore(replacing: stored))
    }

    func testLiveReadingComesBeforeTheStoredOneAndAnotherModelsValueIsIgnored() {
        let live = DeviceLensDefaults(zoomRatio: 1.90, offsetX: 0.001, offsetY: -0.002, deviceModel: "iPhone12,3", readAt: 9)
        let stored = DeviceLensDefaults(zoomRatio: 1.92, deviceModel: "iPhone12,3", readAt: 1)
        let both = MultiPhotoDeviceLensBase.resolved(
            live: live, stored: stored, deviceModel: "iPhone12,3", usesCentreOffset: false
        )
        XCTAssertEqual(both?.origin, .live)
        XCTAssertEqual(both?.zoomRatio, 1.90)
        let storedOnly = MultiPhotoDeviceLensBase.resolved(
            live: nil, stored: stored, deviceModel: "iPhone12,3", usesCentreOffset: false
        )
        XCTAssertEqual(storedOnly?.origin, .stored)
        XCTAssertEqual(storedOnly?.zoomRatio, 1.92)
        XCTAssertNil(MultiPhotoDeviceLensBase.resolved(
            live: nil, stored: stored, deviceModel: "iPhone19,1", usesCentreOffset: false
        ))
        XCTAssertNil(MultiPhotoDeviceLensBase.resolved(
            live: nil, stored: nil, deviceModel: "iPhone12,3", usesCentreOffset: true
        ))
        // A ratio the merge would not take, or a value that did not come from the device, is not a default.
        let implausible = DeviceLensDefaults(zoomRatio: 9, deviceModel: "iPhone12,3", readAt: 1)
        XCTAssertEqual(MultiPhotoDeviceLensBase.resolved(
            live: implausible, stored: stored, deviceModel: "iPhone12,3", usesCentreOffset: false
        )?.origin, .stored)
        let foreign = DeviceLensDefaults(zoomRatio: 1.9, source: "manual", deviceModel: "iPhone12,3", readAt: 1)
        XCTAssertNil(MultiPhotoDeviceLensBase.resolved(
            live: nil, stored: foreign, deviceModel: "iPhone12,3", usesCentreOffset: false
        ))
    }

    // MARK: Use as defaults

    private func base(
        ratio: Double = 1.90, offsetX: Double? = 0.001, offsetY: Double? = -0.002,
        origin: MultiPhotoDeviceLensBase.Origin = .live, usesCentreOffset: Bool = false
    ) -> MultiPhotoDeviceLensBase {
        MultiPhotoDeviceLensBase(
            defaults: DeviceLensDefaults(
                zoomRatio: ratio, offsetX: offsetX, offsetY: offsetY, deviceModel: "iPhone12,3", readAt: 9
            ),
            origin: origin, usesCentreOffset: usesCentreOffset
        )
    }

    func testDeviceRatioComesBeforeTheModelTableAndTheFieldOfView() {
        let device = MultiPhotoCalibrationProfile.baseline.withDeviceLens(base())
        // Device → model table → field of view → 2.0.
        XCTAssertEqual(WideExtendedCompositionPolicy.zoomRatio(calibration: device, deviceModel: "iPhone12,3"), 1.90)
        XCTAssertEqual(WideExtendedCompositionPolicy.zoomRatio(calibration: device, deviceModel: "iPhone99,9"), 1.90)
        XCTAssertEqual(WideExtendedCompositionPolicy.zoomRatio(calibration: .baseline, deviceModel: "iPhone12,3"), 1.93)
        let fieldOfView = MultiPhotoCalibrationProfile(version: "avfoundation-fov-v1", lenses: [
            .backUltraWide: MultiPhotoLensCalibration(zoomFactor: 0.48),
            .backWide: MultiPhotoLensCalibration(zoomFactor: 1)
        ])
        XCTAssertEqual(
            WideExtendedCompositionPolicy.zoomRatio(calibration: fieldOfView, deviceModel: "iPhone99,9"),
            1 / 0.48, accuracy: 0.0001
        )
        XCTAssertEqual(
            WideExtendedCompositionPolicy.zoomRatio(calibration: fieldOfView.withDeviceLens(base()), deviceModel: "iPhone99,9"),
            1.90
        )
        XCTAssertEqual(WideExtendedCompositionPolicy.zoomRatio(calibration: nil, deviceModel: "iPhone99,9"), 2)
        // A device ratio the merge would not take falls through to the next source.
        let implausible = MultiPhotoCalibrationProfile.baseline.withDeviceLens(base(ratio: 5))
        XCTAssertEqual(WideExtendedCompositionPolicy.zoomRatio(calibration: implausible, deviceModel: "iPhone12,3"), 1.93)
        XCTAssertEqual(WideExtendedCompositionPolicy.zoomRatio(calibration: implausible, deviceModel: "iPhone99,9"), 2)
        // The user's size correction multiplies whichever base was chosen.
        let adjusted = device.withMergeAdjustment(MultiPhotoMergeAdjustment(scale: 1.02))
        XCTAssertEqual(adjusted.deviceLens, base())
        XCTAssertEqual(
            WideExtendedCompositionPolicy.zoomRatio(calibration: adjusted, deviceModel: "iPhone12,3"),
            1.90 * 1.02, accuracy: 1e-9
        )
        // The merge request carries the same number.
        let request = WideExtendedCompositionPolicy.request(
            mode: .wideExtended, selectedRoles: [.backWide, .backUltraWide],
            wideDimensions: MultiPhotoDimensions(width: 4032, height: 3024), calibration: adjusted
        )
        XCTAssertEqual(request?.calibration.deviceLens?.zoomRatio, 1.90)
        XCTAssertEqual(
            Double(request?.outputDimensions?.width ?? 0) / 4032, 1.90 * 1.02, accuracy: 0.001
        )
    }

    func testCentreOffsetMovesThePlacementOnlyWithItsSwitchOn() {
        let user = MultiPhotoMergeAdjustment(offsetX: 0.0005, offsetY: 0.001, scale: 1.01, ultraWideK1Delta: 0.02)
        let off = MultiPhotoCalibrationProfile.baseline.withDeviceLens(base()).withMergeAdjustment(user)
        XCTAssertEqual(off.mergePlacementAdjustment, user)
        let on = MultiPhotoCalibrationProfile.baseline
            .withDeviceLens(base(usesCentreOffset: true)).withMergeAdjustment(user)
        XCTAssertEqual(on.mergePlacementAdjustment.offsetX, 0.0015, accuracy: 1e-12)
        XCTAssertEqual(on.mergePlacementAdjustment.offsetY, -0.001, accuracy: 1e-12)
        XCTAssertEqual(on.mergePlacementAdjustment.scale, 1.01)
        XCTAssertEqual(on.mergePlacementAdjustment.ultraWideK1Delta, 0.02)
        // The user's own adjustment is stored untouched, so Reset returns to the device's values.
        XCTAssertEqual(on.mergeAdjustment, user)
        XCTAssertEqual(
            on.withMergeAdjustment(.identity).mergePlacementAdjustment,
            MultiPhotoMergeAdjustment(offsetX: 0.001, offsetY: -0.002)
        )
        // No offset reported: nothing to apply even with the switch on.
        let unknown = MultiPhotoCalibrationProfile.baseline
            .withDeviceLens(base(offsetX: nil, offsetY: nil, usesCentreOffset: true)).withMergeAdjustment(user)
        XCTAssertEqual(unknown.mergePlacementAdjustment, user)
        XCTAssertEqual(MultiPhotoCalibrationProfile.baseline.mergePlacementAdjustment, .identity)
        // The preview box follows the same placement.
        let content = CGRect(x: 0, y: 0, width: 400, height: 300)
        let plain = MultiPhotoMergePreviewPolicy.wideRect(ultraWideContent: content, zoomRatio: 2)
        let moved = MultiPhotoMergePreviewPolicy.wideRect(
            ultraWideContent: content, zoomRatio: 2,
            adjustment: base(usesCentreOffset: true).placement(adding: .identity)
        )
        XCTAssertEqual(moved.midX - plain.midX, 0.001 * 400, accuracy: 1e-9)
        XCTAssertEqual(moved.midY - plain.midY, -0.002 * 400, accuracy: 1e-9)
    }

    func testSmallMovementsAreNotPublishedToThePreview() {
        XCTAssertTrue(base().isNoticeablyDifferent(from: nil))
        XCTAssertFalse(base().isNoticeablyDifferent(from: base(ratio: 1.9005)))
        XCTAssertTrue(base().isNoticeablyDifferent(from: base(ratio: 1.905)))
        // The offset counts only while it is applied.
        XCTAssertFalse(base().isNoticeablyDifferent(from: base(offsetX: 0.01)))
        XCTAssertTrue(base(usesCentreOffset: true).isNoticeablyDifferent(from: base(offsetX: 0.01, usesCentreOffset: true)))
        XCTAssertFalse(base(usesCentreOffset: true).isNoticeablyDifferent(from: base(offsetX: 0.0011, usesCentreOffset: true)))
        XCTAssertTrue(base(usesCentreOffset: true).isNoticeablyDifferent(from: base()))
        XCTAssertFalse(base(origin: .stored).isNoticeablyDifferent(from: base()))
    }

    func testProfileWithoutADeviceReadingEncodesAsBeforeAndOldRequestsDecode() throws {
        let plain = try JSONEncoder().encode(MultiPhotoCalibrationProfile.baseline)
        XCTAssertFalse(String(decoding: plain, as: UTF8.self).contains("deviceLens"))
        XCTAssertEqual(MultiPhotoCalibrationProfile.baseline.withDeviceLens(nil), .baseline)
        XCTAssertNil(try JSONDecoder().decode(MultiPhotoCalibrationProfile.self, from: plain).deviceLens)
        let device = MultiPhotoCalibrationProfile.baseline
            .withDeviceLens(base(usesCentreOffset: true))
            .withMergeAdjustment(MultiPhotoMergeAdjustment(offsetX: 0.002))
            .withLensDistortion([], status: [:])
        XCTAssertEqual(device.deviceLens, base(usesCentreOffset: true))
        let request = MultiPhotoCompositionRequest(targetFOV: .wideExtended, calibration: device)
        let decoded = try JSONDecoder().decode(
            MultiPhotoCompositionRequest.self, from: try JSONEncoder().encode(request)
        )
        XCTAssertEqual(decoded, request)
        XCTAssertEqual(decoded.calibration.deviceLens?.origin, .live)
    }

    func testDiagnosticFieldsNameTheSource() {
        XCTAssertEqual(MultiPhotoDeviceLensBase.diagnosticFields(for: nil)["device_source"], "none")
        let fields = base(origin: .stored).diagnosticFields
        XCTAssertEqual(fields["device_source"], "stored")
        XCTAssertEqual(fields["device_zoom_ratio"], "1.9000")
        XCTAssertEqual(fields["device_offset_x"], "0.00100")
        XCTAssertEqual(fields["device_offset_y"], "-0.00200")
        XCTAssertEqual(fields["device_offset_applied"], "false")
        XCTAssertEqual(fields["wide_lens_position"], "none")
        XCTAssertEqual(base(usesCentreOffset: true).diagnosticFields["device_offset_applied"], "true")
    }
}
