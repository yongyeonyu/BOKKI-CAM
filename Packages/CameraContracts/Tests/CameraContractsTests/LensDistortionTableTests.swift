import XCTest
@testable import CameraContracts

// DISTTABLE1112
final class LensDistortionTableTests: XCTestCase {
    private let width = 4032
    private let height = 3024

    /// The lookup table a lens with kernel coefficients `k` would report: `m(rho) = f(s) - 1`.
    private func lookupTable(_ k: [Double], centerX: Double, centerY: Double, count: Int = 42) -> [Double] {
        let farthestX = max(centerX, Double(width) - centerX), farthestY = max(centerY, Double(height) - centerY)
        let maximumRadius = (farthestX * farthestX + farthestY * farthestY).squareRoot()
        let kernelRadius = Double(max(width, height))
        return (0..<count).map { index in
            let radius = maximumRadius * Double(index) / Double(count - 1)
            return LensDistortionGeometry.factor(k, s: radius * radius / (kernelRadius * kernelRadius)) - 1
        }
    }

    // MARK: Fitter

    func testIdentityTableFitsZeroCoefficients() throws {
        let fit = try LensDistortionFitter.fit(
            lookupTable: [Double](repeating: 0, count: 42),
            centerX: 2016, centerY: 1512, referenceWidth: width, referenceHeight: height
        )
        XCTAssertEqual(fit.coefficients, [0, 0, 0])
        XCTAssertEqual(fit.rmsResidualPixels, 0)
        XCTAssertEqual(fit.maximumResidualPixels, 0)
    }

    func testKnownCoefficientsAreRecoveredWithAnOffCentreDistortionCentre() throws {
        let known = [-0.21, 0.07, -0.012]
        let fit = try LensDistortionFitter.fit(
            lookupTable: lookupTable(known, centerX: 2040, centerY: 1490),
            centerX: 2040, centerY: 1490, referenceWidth: width, referenceHeight: height
        )
        XCTAssertEqual(fit.order, 3)
        for (value, expected) in zip(fit.coefficients, known) {
            XCTAssertEqual(value, expected, accuracy: 1e-6)
        }
        XCTAssertLessThan(fit.maximumResidualPixels, 0.001)
    }

    func testFloatTableIsRecoveredWithinTolerance() throws {
        // AVFoundation delivers 32-bit floats.
        let known = [-0.18, 0.05, 0.0]
        let table = lookupTable(known, centerX: 2016, centerY: 1512).map { Double(Float($0)) }
        let fit = try LensDistortionFitter.fit(
            lookupTable: table, centerX: 2016, centerY: 1512, referenceWidth: width, referenceHeight: height
        )
        XCTAssertEqual(fit.coefficients[0], -0.18, accuracy: 0.001)
        XCTAssertEqual(fit.coefficients[1], 0.05, accuracy: 0.002)
        XCTAssertLessThan(fit.rmsResidualPixels, 0.01)
    }

    func testResidualReportsACurveThePolynomialCannotFollow() throws {
        // A constant magnification is a zoom, not a radial polynomial.
        let table = (0..<42).map { $0 == 0 ? 0.0 : 0.01 }
        let fit = try LensDistortionFitter.fit(
            lookupTable: table, centerX: 2016, centerY: 1512, referenceWidth: width, referenceHeight: height
        )
        XCTAssertGreaterThan(fit.maximumResidualPixels, 1)
        XCTAssertGreaterThan(fit.rmsResidualPixels, 0.5)
    }

    func testMonotonicityGuards() {
        // A table that folds back on itself is refused.
        var folding = [Double](repeating: 0, count: 42)
        for index in 21..<42 { folding[index] = -0.03 * Double(index - 20) }
        XCTAssertThrowsError(try LensDistortionFitter.fit(
            lookupTable: folding, centerX: 2016, centerY: 1512, referenceWidth: width, referenceHeight: height
        )) { XCTAssertEqual($0 as? LensDistortionFitError, .tableNotMonotonic) }
        XCTAssertThrowsError(try LensDistortionFitter.fit(
            lookupTable: [0, 0, 0], centerX: 1, centerY: 1, referenceWidth: width, referenceHeight: height
        )) { XCTAssertEqual($0 as? LensDistortionFitError, .tooFewSamples) }
        XCTAssertThrowsError(try LensDistortionFitter.fit(
            lookupTable: [0, .nan, 0, 0], centerX: 1, centerY: 1, referenceWidth: width, referenceHeight: height
        )) { XCTAssertEqual($0 as? LensDistortionFitError, .nonFiniteValues) }
        XCTAssertThrowsError(try LensDistortionFitter.fit(
            lookupTable: [0, 0, 0, 0], centerX: 0, centerY: 0, referenceWidth: 0, referenceHeight: 0
        )) { XCTAssertEqual($0 as? LensDistortionFitError, .invalidGeometry) }

        XCTAssertTrue(LensDistortionGeometry.isMonotonic(coefficients: [-0.2, 0.05, 0], maximumRadius: 0.63))
        XCTAssertTrue(LensDistortionGeometry.isMonotonic(coefficients: [], maximumRadius: 0.63))
        // r (1 - 2 r^2) turns back at r = 0.41.
        XCTAssertFalse(LensDistortionGeometry.isMonotonic(coefficients: [-2, 0, 0], maximumRadius: 0.63))
        XCTAssertFalse(LensDistortionGeometry.isMonotonic(coefficients: [.nan], maximumRadius: 0.63))
    }

    func testEntryFromDeviceSampleDescribesTheRawLens() throws {
        let sample = LensCalibrationSample(
            intrinsicMatrix: [1450, 0, 2040, 0, 1450, 1490, 0, 0, 1],
            referenceWidth: width, referenceHeight: height,
            distortionCenterX: 2040, distortionCenterY: 1490,
            lookupTable: lookupTable([-0.2, 0.04, 0], centerX: 2040, centerY: 1490),
            pixelSize: 0.001
        )
        let entry = try LensDistortionFitter.entry(deviceModel: "iPhone12,3", role: .backUltraWide, sample: sample)
        XCTAssertEqual(entry.source, .device)
        XCTAssertEqual(entry.imageState, .uncorrected)
        XCTAssertEqual(entry.coefficients[0], -0.2, accuracy: 1e-6)
        XCTAssertEqual(entry.centerX, 2040.0 / 4032, accuracy: 1e-12)
        XCTAssertEqual(entry.centerY, 1490.0 / 3024, accuracy: 1e-12)
        XCTAssertEqual(entry.focalLengthPixels, 1450)
        XCTAssertEqual(entry.referenceWidth, width)
        XCTAssertNil(entry.refinement)
    }

    // MARK: Table and resolver

    private func entry(
        _ source: LensDistortionSource,
        _ coefficients: [Double],
        state: LensDistortionImageState = .uncorrected,
        refinement: LensDistortionRefinement? = nil
    ) -> LensDistortionEntry {
        LensDistortionEntry(
            deviceModel: "iPhone12,3", role: .backUltraWide, source: source, imageState: state,
            coefficients: coefficients, referenceWidth: width, referenceHeight: height,
            fitResidualPixels: 0.2, refinement: refinement
        )
    }

    /// 11/13: the table got its first entry (iPhone 11 Pro ultra-wide, measured from photo pairs).
    func testBundledTableHoldsOnlyMeasuredLensesAndUnknownDeviceResolvesToNothing() {
        XCTAssertEqual(LensDistortionTable.bundled.entries.map(\.deviceModel), ["iPhone12,3"])
        let measured = LensDistortionResolver.resolve(
            deviceModel: "iPhone12,3", role: .backUltraWide, imageState: .deviceCorrected
        )
        XCTAssertEqual(measured.reason, .applied)
        XCTAssertEqual(measured.distortion?.source, .measured)
        XCTAssertEqual(measured.distortion?.coefficients.first ?? 0, 0.10, accuracy: 1e-9)
        // The values describe the photo as iOS delivers it; a raw photo must not get them.
        XCTAssertNil(LensDistortionResolver.resolve(
            deviceModel: "iPhone12,3", role: .backUltraWide, imageState: .uncorrected
        ).distortion)
        XCTAssertNil(LensDistortionResolver.resolve(
            deviceModel: "iPhone12,3", role: .backWide, imageState: .deviceCorrected
        ).distortion)
        XCTAssertEqual(LensDistortionTable.bundled.version, "disttable-v1")
        let resolution = LensDistortionResolver.resolve(
            deviceModel: "iPhone99,9", role: .backUltraWide, imageState: .uncorrected
        )
        XCTAssertNil(resolution.distortion)
        XCTAssertEqual(resolution.reason, .noEntry)
    }

    func testTableRoundTripsAndOldJSONWithoutOptionalFieldsDecodes() throws {
        let refinement = LensDistortionRefinement(
            source: .chart, version: "chart-v1", imageState: .deviceCorrected,
            coefficientDeltas: [0.004], centerDeltaX: 0.001, residualPixels: 0.3
        )
        let table = LensDistortionTable(entries: [entry(.device, [-0.2, 0.04, 0], refinement: refinement)])
        let copy = try JSONDecoder().decode(LensDistortionTable.self, from: JSONEncoder().encode(table))
        XCTAssertEqual(copy, table)
        // A stage 1 entry: no refinement, no focal length, no residuals.
        let stage1 = """
        {"version":"disttable-v1","entries":[{"deviceModel":"iPhone12,3","role":"backUltraWide","source":"device",
        "version":"disttable-v1","imageState":"uncorrected","coefficients":[-0.2],"centerX":0.5,"centerY":0.5,
        "referenceWidth":4032,"referenceHeight":3024}]}
        """
        let decoded = try JSONDecoder().decode(LensDistortionTable.self, from: Data(stage1.utf8))
        XCTAssertEqual(decoded.entry(deviceModel: "iPhone12,3", role: .backUltraWide)?.coefficients, [-0.2])
        XCTAssertNil(decoded.entry(deviceModel: "iPhone12,3", role: .backWide))
        // A profile stored before this field existed still decodes, and one without entries encodes without it.
        let profile = MultiPhotoCalibrationProfile.baseline
        let encoded = try JSONEncoder().encode(profile)
        XCTAssertFalse(String(decoding: encoded, as: UTF8.self).contains("lensDistortion"))
        XCTAssertEqual(try JSONDecoder().decode(MultiPhotoCalibrationProfile.self, from: encoded), profile)
    }

    func testLiveDeviceValuesBeatTheBundledDeviceEntry() {
        let table = LensDistortionTable(entries: [entry(.device, [-0.2, 0, 0])])
        let stored = LensDistortionResolver.resolve(
            table: table, deviceModel: "iPhone12,3", role: .backUltraWide, imageState: .uncorrected
        )
        XCTAssertEqual(stored.reason, .applied)
        XCTAssertEqual(stored.distortion?.coefficients, [-0.2, 0, 0])
        XCTAssertEqual(stored.distortion?.source, .device)
        XCTAssertEqual(stored.distortion?.fitResidualPixels, 0.2)

        let live = LensDistortionResolver.resolve(
            table: table, deviceModel: "iPhone12,3", role: .backUltraWide,
            live: entry(.device, [-0.25, 0.03, 0]), imageState: .uncorrected
        )
        XCTAssertEqual(live.distortion?.coefficients, [-0.25, 0.03, 0])
        // Live values for another lens are not used.
        let otherLens = LensDistortionResolver.resolve(
            table: table, deviceModel: "iPhone12,3", role: .backWide,
            live: entry(.device, [-0.25, 0.03, 0]), imageState: .uncorrected
        )
        XCTAssertEqual(otherLens.reason, .noEntry)
    }

    func testChartEntryAndRefinementBeatLiveDeviceValues() {
        let chartTable = LensDistortionTable(entries: [entry(.chart, [-0.19, 0, 0])])
        let chart = LensDistortionResolver.resolve(
            table: chartTable, deviceModel: "iPhone12,3", role: .backUltraWide,
            live: entry(.device, [-0.25, 0, 0]), imageState: .uncorrected
        )
        XCTAssertEqual(chart.distortion?.coefficients, [-0.19, 0, 0])
        XCTAssertEqual(chart.distortion?.source, .chart)

        let refinement = LensDistortionRefinement(
            source: .user, version: "user-v1", imageState: .uncorrected,
            coefficientDeltas: [0.01, -0.002], centerDeltaX: 0.002, centerDeltaY: -0.001, residualPixels: 0.4
        )
        let refinedTable = LensDistortionTable(entries: [entry(.device, [-0.2, 0, 0], refinement: refinement)])
        let refined = LensDistortionResolver.resolve(
            table: refinedTable, deviceModel: "iPhone12,3", role: .backUltraWide,
            live: entry(.device, [-0.13, 0, 0]), imageState: .uncorrected
        )
        XCTAssertEqual(refined.reason, .applied)
        XCTAssertEqual(refined.distortion?.source, .user)
        XCTAssertEqual(refined.distortion?.coefficients[0] ?? 0, -0.12, accuracy: 1e-12)
        XCTAssertEqual(refined.distortion?.coefficients[1] ?? 0, -0.002, accuracy: 1e-12)
        XCTAssertEqual(refined.distortion?.centerX ?? 0, 0.502, accuracy: 1e-12)
        XCTAssertEqual(refined.distortion?.centerY ?? 0, 0.499, accuracy: 1e-12)
        XCTAssertEqual(refined.distortion?.fitResidualPixels, 0.4)
    }

    func testRawLensValuesAreNotAppliedToPicturesTheDeviceAlreadyCorrected() {
        let table = LensDistortionTable(entries: [entry(.device, [-0.2, 0, 0])])
        let corrected = LensDistortionResolver.resolve(
            table: table, deviceModel: "iPhone12,3", role: .backUltraWide, imageState: .deviceCorrected
        )
        XCTAssertNil(corrected.distortion)
        XCTAssertEqual(corrected.reason, .imageStateMismatch)
        // A refinement measured on corrected pictures is the only part that applies to them.
        let refinement = LensDistortionRefinement(
            source: .chart, version: "chart-v1", imageState: .deviceCorrected, coefficientDeltas: [0.006]
        )
        let refined = LensDistortionResolver.resolve(
            table: LensDistortionTable(entries: [entry(.device, [-0.2, 0, 0], refinement: refinement)]),
            deviceModel: "iPhone12,3", role: .backUltraWide, imageState: .deviceCorrected
        )
        XCTAssertEqual(refined.distortion?.coefficients, [0.006, 0, 0])
        XCTAssertEqual(refined.distortion?.source, .chart)
    }

    func testIdentityAndFoldingEntriesAreNotApplied() {
        let identity = LensDistortionResolver.resolve(
            table: LensDistortionTable(entries: [entry(.device, [0, 0, 0])]),
            deviceModel: "iPhone12,3", role: .backUltraWide, imageState: .uncorrected
        )
        XCTAssertEqual(identity.reason, .identity)
        let folding = LensDistortionResolver.resolve(
            table: LensDistortionTable(entries: [entry(.device, [-2, 0, 0])]),
            deviceModel: "iPhone12,3", role: .backUltraWide, imageState: .uncorrected
        )
        XCTAssertEqual(folding.reason, .invalid)
        XCTAssertNil(folding.distortion)
    }

    // MARK: Geometry

    func testPlacementFollowsOrientationResizeAndAspectCrop() throws {
        let distortion = ResolvedLensDistortion(
            role: .backUltraWide, source: .device, coefficients: [-0.2],
            centerX: 0.55, centerY: 0.4, referenceWidth: 4000, referenceHeight: 3000
        )
        let native = try XCTUnwrap(LensDistortionGeometry.placement(distortion, imageWidth: 4000, imageHeight: 3000))
        XCTAssertEqual(native, LensDistortionPlacement(centerX: 2200, centerY: 1200, radius: 4000))
        let half = try XCTUnwrap(LensDistortionGeometry.placement(distortion, imageWidth: 2000, imageHeight: 1500))
        XCTAssertEqual(half, LensDistortionPlacement(centerX: 1100, centerY: 600, radius: 2000))
        // Held upright (EXIF 6): the sensor's left edge is the picture's top.
        let portrait = try XCTUnwrap(LensDistortionGeometry.placement(
            distortion, imageWidth: 3000, imageHeight: 4000, exifOrientation: 6
        ))
        XCTAssertEqual(portrait.centerX, 1800, accuracy: 1e-9)
        XCTAssertEqual(portrait.centerY, 2200, accuracy: 1e-9)
        XCTAssertEqual(portrait.radius, 4000)
        // 16:9 cut from the middle of the 4:3 frame keeps the lens scale.
        let cropped = try XCTUnwrap(LensDistortionGeometry.placement(distortion, imageWidth: 4000, imageHeight: 2250))
        XCTAssertEqual(cropped, LensDistortionPlacement(centerX: 2200, centerY: 825, radius: 4000))
        XCTAssertNil(LensDistortionGeometry.placement(distortion, imageWidth: 0, imageHeight: 10))

        XCTAssertEqual(LensDistortionGeometry.orientedPoint(x: 0.1, y: 0.2, exifOrientation: 3).x, 0.9, accuracy: 1e-12)
        XCTAssertEqual(LensDistortionGeometry.orientedPoint(x: 0.1, y: 0.2, exifOrientation: 8).x, 0.2, accuracy: 1e-12)
        XCTAssertEqual(LensDistortionGeometry.orientedPoint(x: 0.1, y: 0.2, exifOrientation: 8).y, 0.9, accuracy: 1e-12)
    }

    func testValidRectKeepsBarrelWholeAndCropsPincushion() {
        let placement = LensDistortionPlacement(centerX: 200, centerY: 150, radius: 400)
        // Corners pulled in: every corrected pixel reads inside the picture.
        let barrel = LensDistortionGeometry.validRect(
            imageWidth: 400, imageHeight: 300, placement: placement, coefficients: [-0.2, 0, 0]
        )
        XCTAssertEqual(barrel, LensDistortionRect(minX: 0, minY: 0, maxX: 400, maxY: 300))
        // Corners pushed out: the edge reads outside, so it is cut.
        let coefficients = [0.2, 0.0, 0.0]
        let pincushion = LensDistortionGeometry.validRect(
            imageWidth: 400, imageHeight: 300, placement: placement, coefficients: coefficients
        )
        XCTAssertGreaterThan(pincushion.minX, 5)
        XCTAssertLessThan(pincushion.maxX, 395)
        XCTAssertGreaterThan(pincushion.width, 340)
        for (x, y) in [(pincushion.minX + 0.5, pincushion.minY + 0.5), (pincushion.maxX - 0.5, pincushion.maxY - 0.5)] {
            let dx = x - 200, dy = y - 150
            let f = LensDistortionGeometry.factor(coefficients, s: (dx * dx + dy * dy) / 160_000)
            XCTAssertTrue((0...400).contains(200 + dx * f) && (0...300).contains(150 + dy * f))
        }
        // One pixel further out would read outside.
        let dx = pincushion.maxX + 1.5 - 200, dy = pincushion.maxY + 1.5 - 150
        let f = LensDistortionGeometry.factor(coefficients, s: (dx * dx + dy * dy) / 160_000)
        XCTAssertFalse((0...400).contains(200 + dx * f) && (0...300).contains(150 + dy * f))
    }

    // MARK: Delivery and probe report

    func testCalibrationDeliveryIsOnlyRequestedWhereAVFoundationAllowsIt() {
        XCTAssertEqual(
            LensCalibrationDeliveryPolicy.decision(outputSupportsDelivery: false, constituentDeviceCount: 3),
            .init(isEnabled: false, reason: "output_unsupported")
        )
        XCTAssertEqual(
            LensCalibrationDeliveryPolicy.decision(outputSupportsDelivery: true, constituentDeviceCount: 0),
            .init(isEnabled: false, reason: "needs_two_constituent_devices")
        )
        XCTAssertTrue(
            LensCalibrationDeliveryPolicy.decision(outputSupportsDelivery: true, constituentDeviceCount: 2).isEnabled
        )
    }

    func testProbeReportMapsToTableEntries() throws {
        var measured = LensDistortionProbeLens(deviceModel: "iPhone12,3", role: "backUltraWide")
        measured.delivered = true
        measured.sample = LensCalibrationSample(
            intrinsicMatrix: [1450, 0, 2016, 0, 1450, 1512, 0, 0, 1],
            referenceWidth: width, referenceHeight: height,
            distortionCenterX: 2016, distortionCenterY: 1512,
            lookupTable: lookupTable([-0.2, 0.04, 0], centerX: 2016, centerY: 1512)
        )
        var missing = LensDistortionProbeLens(deviceModel: "iPhone12,3", role: "backTelephoto")
        missing.missing = ["calibration_not_delivered"]
        var report = LensDistortionProbeReport(state: "done", deviceModel: "iPhone12,3")
        report.lenses = [measured, missing]
        let copy = try JSONDecoder().decode(LensDistortionProbeReport.self, from: JSONEncoder().encode(report))
        XCTAssertEqual(copy, report)
        let entries = copy.tableEntries
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries[0].role, .backUltraWide)
        XCTAssertEqual(entries[0].coefficients[0], -0.2, accuracy: 1e-6)
        let resolved = LensDistortionResolver.resolve(
            table: LensDistortionTable(entries: entries), deviceModel: "iPhone12,3", role: .backUltraWide,
            imageState: .uncorrected
        )
        XCTAssertEqual(resolved.reason, .applied)
    }
}
