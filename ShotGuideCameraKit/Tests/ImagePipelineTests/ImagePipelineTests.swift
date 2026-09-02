import XCTest
import CameraCore
import CoreImage
import Foundation
@testable import ImagePipeline

final class ImagePipelineTests: XCTestCase {
    func testNativeMaxUsesMultiFramePlanForLowLight() {
        let settings = CaptureSettings(hdrEnabled: true)
        let plan = QualityPlanBuilder().makePlan(settings: settings, lowLight: true)
        XCTAssertEqual(plan.tier, .enhanced)
        XCTAssertTrue(plan.stages.contains(.frameAlignment))
        XCTAssertEqual(plan.maximumFrameCount, 3)
        XCTAssertTrue(plan.preservesNativeISPResult)
    }

    func testThermalCriticalDisablesExpensiveStages() {
        let plan = QualityPlanBuilder().makePlan(settings: .default, thermal: .critical, lowLight: true, macro: true, hasDepth: true)
        XCTAssertEqual(plan.tier, .realtimeSafe)
        XCTAssertEqual(plan.maximumFrameCount, 1)
        XCTAssertFalse(plan.stages.contains(.focusStack))
    }

    func testRearUltraWideFusionKeepsReferenceCanvasAndRecordsProvenance() throws {
        let core = RearUltraWideDetailFusionCore()
        let dimensions = MultiPhotoDimensions(width: 96, height: 72)
        let take = makeTake(dimensions: dimensions)
        let fixture = makeTexturedJPEG()
        let dataByAssetID = Dictionary(uniqueKeysWithValues: take.assets.map { ($0.id, fixture) })
        let request = core.makeRequest(
            take: take,
            dataByAssetID: dataByAssetID,
            calibration: makeMeasurementCalibration()
        )
        let plan = core.makePlan(request)
        let result = try core.process(
            take: take,
            dataByAssetID: dataByAssetID,
            calibration: makeMeasurementCalibration(),
            outputFormat: .jpeg
        )

        XCTAssertEqual(plan.outcome, .fused)
        XCTAssertEqual(plan.targetFOV, .ultraWide)
        XCTAssertEqual(plan.referenceRole, .backUltraWide)
        XCTAssertEqual(plan.referenceDimensions, dimensions)
        XCTAssertEqual(plan.outputDimensions, dimensions)
        XCTAssertEqual(plan.outputScale, 1)
        XCTAssertTrue(plan.originalAssetsPreserved)
        XCTAssertTrue(result.isDerived)
        XCTAssertEqual(result.asset?.dimensions, dimensions)
        XCTAssertEqual(
            plan.transfers.filter { $0.disposition == .transferred }.map(\.role),
            [.backWide, .backTelephoto]
        )

        let provenance = plan.provenance
        XCTAssertEqual(provenance.generatedPixelRatio, 0)
        XCTAssertEqual(provenance.calibrationVersion, "fixture-registration-v2")
        XCTAssertTrue(provenance.sourceMaskPolicy.contains("ultraWide:full-canvas"))
        XCTAssertTrue(request.frames.filter { $0.role != .backUltraWide }.allSatisfy { $0.evidence != nil })
    }

    func testRearUltraWideFusionRequiresMeasuredEvidenceBeforeDetailTransfer() {
        let core = RearUltraWideDetailFusionCore()
        let take = makeTake(dimensions: MultiPhotoDimensions(width: 96, height: 72))
        let fixture = makeTexturedJPEG()
        let referenceID = take.assets.first(where: { $0.role == .backUltraWide })!.id
        let dataByAssetID = Dictionary(uniqueKeysWithValues: take.assets.map { asset in
            (asset.id, asset.id == referenceID ? fixture : Data([0, 1, 2, 3]))
        })
        let request = core.makeRequest(
            take: take,
            dataByAssetID: dataByAssetID,
            calibration: makeMeasurementCalibration()
        )
        let plan = core.makePlan(request)

        XCTAssertEqual(plan.outcome, .referenceOnly)
        XCTAssertFalse(plan.canProduceDerivedImage)
        XCTAssertEqual(
            plan.transfers.compactMap { $0.rejectionReason },
            [.missingEvidence, .missingEvidence]
        )
        XCTAssertTrue(plan.transfers.allSatisfy { $0.disposition == .rejected })
    }

    func testRearUltraWideFusionRejectsShiftedAuxiliaryFromMeasuredRegistration() {
        let core = RearUltraWideDetailFusionCore()
        let take = makeTake(dimensions: MultiPhotoDimensions(width: 96, height: 72))
        let reference = makeTexturedJPEG()
        let shifted = makeTexturedJPEG(shiftX: 12)
        let dataByAssetID = Dictionary(uniqueKeysWithValues: take.assets.map { asset in
            (asset.id, asset.role == .backWide ? shifted : reference)
        })
        let request = core.makeRequest(
            take: take,
            dataByAssetID: dataByAssetID,
            calibration: makeMeasurementCalibration()
        )
        let plan = core.makePlan(request)
        let wideTransfer = plan.transfers.first(where: { $0.role == .backWide })
        let teleTransfer = plan.transfers.first(where: { $0.role == .backTelephoto })

        XCTAssertNotNil(request.frames.first(where: { $0.role == .backWide })?.evidence)
        XCTAssertEqual(wideTransfer?.disposition, .rejected)
        XCTAssertNotNil(wideTransfer?.rejectionReason)
        XCTAssertEqual(teleTransfer?.disposition, .transferred)
        XCTAssertEqual(plan.outcome, .fused)
    }

    func testRearUltraWideFusionAppliesMeasuredSmallOffsetBeforeFullResolutionBlend() throws {
        let core = RearUltraWideDetailFusionCore()
        let dimensions = MultiPhotoDimensions(width: 96, height: 72)
        let take = makeTake(dimensions: dimensions)
        let reference = makeTexturedJPEG()
        let shifted = makeTexturedJPEG(shiftX: 2)
        let dataByAssetID = Dictionary(uniqueKeysWithValues: take.assets.map { asset in
            (asset.id, asset.role == .backWide ? shifted : reference)
        })
        let calibration = makeMeasurementCalibration()
        let request = core.makeRequest(
            take: take,
            dataByAssetID: dataByAssetID,
            calibration: calibration
        )
        let wideEvidence = try XCTUnwrap(
            request.frames.first(where: { $0.role == .backWide })?.evidence
        )
        let result = try core.process(
            take: take,
            dataByAssetID: dataByAssetID,
            calibration: calibration,
            outputFormat: .jpeg
        )
        let wideTransfer = try XCTUnwrap(
            result.plan.transfers.first(where: { $0.role == .backWide })
        )
        let manifestWideOffset = try XCTUnwrap(
            result.provenance.manifestRecord.transfers.first(where: { $0.role == .backWide })?.registrationOffsetX
        )

        XCTAssertGreaterThan(wideEvidence.registrationOffsetX, 0.005)
        XCTAssertLessThan(wideEvidence.registrationOffsetX, 0.04)
        XCTAssertEqual(wideEvidence.registrationOffsetY, 0, accuracy: 0.01)
        XCTAssertEqual(wideTransfer.registrationOffsetX, wideEvidence.registrationOffsetX, accuracy: 0.0001)
        XCTAssertEqual(manifestWideOffset, wideEvidence.registrationOffsetX, accuracy: 0.0001)
        XCTAssertTrue(result.isDerived)
        XCTAssertLessThan(
            meanAbsoluteLuminanceDifference(result.data, reference, dimensions: dimensions),
            0.12
        )
    }

    func testRearUltraWideFusionRejectsStagingOverflowAndUsesBoundedOutputScale() {
        let core = RearUltraWideDetailFusionCore()
        let timestamp = CaptureClock(nanoseconds: 1_000_000_000)
        let orientation = makeOrientation(epoch: 7)
        let dimensions = MultiPhotoDimensions(width: 4_032, height: 3_024)
        let frames = [
            makeFrame(role: .backUltraWide, timestamp: timestamp, orientation: orientation, dimensions: dimensions),
            makeFrame(role: .backWide, timestamp: timestamp, orientation: orientation, dimensions: dimensions),
            makeFrame(role: .backTelephoto, timestamp: timestamp, orientation: orientation, dimensions: dimensions),
            makeFrame(role: .front, timestamp: timestamp, orientation: orientation, dimensions: dimensions)
        ]
        let plan = core.makePlan(RearUltraWideFusionRequest(
            frames: frames,
            calibration: makeCalibration(),
            policy: RearUltraWideFusionPolicy(outputScale: 0.5)
        ))

        XCTAssertEqual(plan.outcome, .unavailable)
        XCTAssertEqual(
            plan.fallbackReason,
            RearUltraWideFusionRejectionReason.stagingLimitExceeded.diagnosticMessage
        )
        XCTAssertEqual(plan.sourceAssetIDs.count, frames.count)
        XCTAssertEqual(plan.outputDimensions, MultiPhotoDimensions(width: 2_016, height: 1_512))
        XCTAssertEqual(RearUltraWideFusionPolicy(outputScale: 2).outputScale, 1)
    }

    func testRearUltraWideFusionRejectsMotionParallaxAndOcclusionPerAuxiliaryLens() {
        let core = RearUltraWideDetailFusionCore()
        let timestamp = CaptureClock(nanoseconds: 1_000_000_000)
        let orientation = makeOrientation(epoch: 7)
        let measuredFrames = measuredFrames(core: core)
        let common = [
            measuredFrames.first(where: { $0.role == .backUltraWide })!,
            measuredFrames.first(where: { $0.role == .backWide })!
        ]
        let cases: [(RearUltraWideDetailEvidence, RearUltraWideFusionRejectionReason)] = [
            (.init(motionScore: 0.9), .excessiveMotion),
            (.init(parallaxScore: 0.9), .excessiveParallax),
            (.init(occlusionScore: 0.9), .excessiveOcclusion)
        ]

        for (evidence, expectedReason) in cases {
            let tele = makeFrame(
                role: .backTelephoto,
                timestamp: timestamp,
                orientation: orientation,
                evidence: evidence
            )
            let plan = core.makePlan(RearUltraWideFusionRequest(
                frames: common + [tele],
                calibration: makeCalibration()
            ))
            let teleTransfer = plan.transfers.first(where: { $0.role == .backTelephoto })
            XCTAssertEqual(plan.outcome, .fused)
            XCTAssertEqual(teleTransfer?.disposition, .rejected)
            XCTAssertEqual(teleTransfer?.rejectionReason, expectedReason)
            XCTAssertTrue(plan.transfers.contains {
                $0.role == .backWide && $0.disposition == .transferred
            })
        }
    }

    func testRearUltraWideFusionFallsBackAtomicallyForMetadataAndCalibrationFailures() {
        let core = RearUltraWideDetailFusionCore()
        let timestamp = CaptureClock(nanoseconds: 1_000_000_000)
        let orientation = makeOrientation(epoch: 7)
        let measured = measuredFrames(core: core)
        let reference = measured.first(where: { $0.role == .backUltraWide })!
        let wide = makeFrame(role: .backWide, timestamp: timestamp, orientation: nil)
        let tele = measured.first(where: { $0.role == .backTelephoto })!

        let missingOrientation = core.makePlan(RearUltraWideFusionRequest(
            frames: [reference, wide, tele],
            calibration: makeCalibration()
        ))
        XCTAssertEqual(
            missingOrientation.transfers.first(where: { $0.role == .backWide })?.rejectionReason,
            .missingOrientation
        )
        XCTAssertEqual(missingOrientation.outcome, .fused)

        let missingCalibration = core.makePlan(RearUltraWideFusionRequest(
            frames: [reference, measured.first(where: { $0.role == .backWide })!, tele],
            calibration: MultiPhotoCalibrationProfile(
                version: "fixture-calibration-v1",
                lenses: [
                    .backUltraWide: MultiPhotoLensCalibration(zoomFactor: 0.5),
                    .backWide: MultiPhotoLensCalibration(zoomFactor: 1)
                ]
            )
        ))
        XCTAssertEqual(
            missingCalibration.transfers.first(where: { $0.role == .backTelephoto })?.rejectionReason,
            .missingCalibration
        )
        XCTAssertEqual(missingCalibration.outcome, .fused)

        let skewed = core.makePlan(RearUltraWideFusionRequest(
            frames: [
                reference,
                measured.first(where: { $0.role == .backWide })!,
                makeFrame(
                    role: .backTelephoto,
                    timestamp: CaptureClock(nanoseconds: 1_200_000_000),
                    orientation: orientation
                )
            ],
            calibration: makeCalibration()
        ))
        XCTAssertEqual(
            skewed.transfers.first(where: { $0.role == .backTelephoto })?.rejectionReason,
            .presentationSkew
        )

        let mismatchedOrientation = core.makePlan(RearUltraWideFusionRequest(
            frames: [
                reference,
                measured.first(where: { $0.role == .backWide })!,
                makeFrame(
                    role: .backTelephoto,
                    timestamp: timestamp,
                    orientation: makeOrientation(epoch: 8)
                )
            ],
            calibration: makeCalibration()
        ))
        XCTAssertEqual(
            mismatchedOrientation.transfers.first(where: { $0.role == .backTelephoto })?.rejectionReason,
            .orientationMismatch
        )

        let referenceOnly = core.makePlan(RearUltraWideFusionRequest(
            frames: [reference, wide],
            calibration: makeCalibration()
        ))
        XCTAssertEqual(referenceOnly.outcome, .referenceOnly)
        XCTAssertEqual(
            referenceOnly.transfers.first(where: { $0.role == .backTelephoto })?.rejectionReason,
            .missingRole
        )
    }

    private func makeFrame(
        role: MultiCameraRole,
        timestamp: CaptureClock,
        orientation: CameraOrientationResolution?,
        dimensions: MultiPhotoDimensions = MultiPhotoDimensions(width: 4_032, height: 3_024),
        evidence: RearUltraWideDetailEvidence? = nil
    ) -> RearUltraWideFusionFrame {
        RearUltraWideFusionFrame(
            assetID: "fixture-\(role.rawValue)",
            role: role,
            presentationTimestamp: timestamp,
            hostTimestamp: timestamp,
            dimensions: dimensions,
            orientationResolution: orientation,
            hasOriginalData: true,
            evidence: evidence
        )
    }

    private func measuredFrames(core: RearUltraWideDetailFusionCore) -> [RearUltraWideFusionFrame] {
        let take = makeTake(dimensions: MultiPhotoDimensions(width: 96, height: 72))
        let fixture = makeTexturedJPEG()
        let dataByAssetID = Dictionary(uniqueKeysWithValues: take.assets.map { ($0.id, fixture) })
        return core.makeRequest(
            take: take,
            dataByAssetID: dataByAssetID,
            calibration: makeMeasurementCalibration()
        ).frames
    }

    private func makeTake(dimensions: MultiPhotoDimensions) -> MultiPhotoTake {
        let roles: [MultiCameraRole] = [.backUltraWide, .backWide, .backTelephoto]
        let timestamp = CaptureClock(nanoseconds: 1_000_000_000)
        let orientation = makeOrientation(epoch: 7)
        let deviceIDs = roles.map { "fixture-device-\($0.rawValue)" }
        let plan = MultiPhotoCapturePlan(
            kind: .simultaneous,
            phases: [MultiPhotoCapturePhase(roles: roles, deviceIDs: deviceIDs)],
            isExactSimultaneous: true,
            resolution: MultiPhotoResolutionConfiguration(
                requested: dimensions,
                appliedByRole: Dictionary(uniqueKeysWithValues: roles.map { ($0, dimensions) })
            )
        )
        let assets = roles.map { role in
            let assetID = "fixture-\(role.rawValue)"
            return MultiPhotoAsset(
                id: assetID,
                role: role,
                deviceID: "fixture-device-\(role.rawValue)",
                url: URL(string: "memory://\(assetID)")!,
                captureTimestamp: timestamp,
                commonStart: timestamp,
                orientationResolution: orientation
            )
        }
        return MultiPhotoTake(
            takeID: "fixture-take",
            plan: plan,
            commonStart: timestamp,
            assets: assets
        )
    }

    private func makeTexturedJPEG(shiftX: CGFloat = 0) -> Data {
        let width = 96.0
        let height = 72.0
        let extent = CGRect(x: 0, y: 0, width: width, height: height)
        var image = CIImage(color: CIColor(red: 0.08, green: 0.12, blue: 0.18))
            .cropped(to: extent)
        for y in stride(from: 0.0, to: height, by: 6.0) {
            let row = Int(y / 6)
            let color = row.isMultiple(of: 2)
                ? CIColor(red: 0.88, green: 0.32, blue: 0.12)
                : CIColor(red: 0.12, green: 0.72, blue: 0.86)
            let stripe = CIImage(color: color).cropped(to: CGRect(
                x: CGFloat((row * 5) % 12),
                y: y,
                width: width,
                height: 2
            ))
            image = stripe.composited(over: image)
        }
        for x in stride(from: 3.0, to: width, by: 11.0) {
            let stripe = CIImage(color: CIColor(red: 0.96, green: 0.88, blue: 0.24)).cropped(to: CGRect(
                x: x,
                y: 0,
                width: 2,
                height: height
            ))
            image = stripe.composited(over: image)
        }
        if shiftX != 0 {
            image = image.transformed(by: CGAffineTransform(translationX: shiftX, y: 0))
        }
        return CIContext(options: [.cacheIntermediates: false]).jpegRepresentation(
            of: image.cropped(to: extent),
            colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
            options: [:]
        )!
    }

    private func makeMeasurementCalibration() -> MultiPhotoCalibrationProfile {
        let lens = MultiPhotoLensCalibration(zoomFactor: 0.5)
        return MultiPhotoCalibrationProfile(
            version: "fixture-registration-v2",
            lenses: [
                .backUltraWide: lens,
                .backWide: lens,
                .backTelephoto: lens
            ]
        )
    }

    private func meanAbsoluteLuminanceDifference(
        _ lhs: Data,
        _ rhs: Data,
        dimensions: MultiPhotoDimensions
    ) -> Double {
        guard let left = luminanceRaster(lhs, dimensions: dimensions),
              let right = luminanceRaster(rhs, dimensions: dimensions),
              left.count == right.count,
              !left.isEmpty else {
            return 1
        }
        let total = zip(left, right).reduce(0.0) { partial, pair in
            partial + abs(pair.0 - pair.1)
        }
        return total / Double(left.count)
    }

    private func luminanceRaster(
        _ data: Data,
        dimensions: MultiPhotoDimensions
    ) -> [Double]? {
        guard let image = CIImage(data: data, options: [.applyOrientationProperty: true]) else {
            return nil
        }
        let width = dimensions.width
        let height = dimensions.height
        guard width > 0, height > 0 else { return nil }
        var bitmap = [UInt8](repeating: 0, count: width * height * 4)
        let canvas = CGRect(x: 0, y: 0, width: width, height: height)
        CIContext(options: [.cacheIntermediates: false]).render(
            image,
            toBitmap: &bitmap,
            rowBytes: width * 4,
            bounds: canvas,
            format: .RGBA8,
            colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!
        )
        var luminance: [Double] = []
        luminance.reserveCapacity(width * height)
        for index in stride(from: 0, to: bitmap.count, by: 4) {
            let red = Double(bitmap[index]) / 255
            let green = Double(bitmap[index + 1]) / 255
            let blue = Double(bitmap[index + 2]) / 255
            luminance.append(0.2126 * red + 0.7152 * green + 0.0722 * blue)
        }
        return luminance
    }

    private func makeOrientation(epoch: UInt64) -> CameraOrientationResolution {
        let sensor = SensorUprightSnapshot(
            position: .back,
            deviceType: "fixture",
            previewAngle: 0,
            captureAngle: 0,
            orientationEpoch: epoch
        )
        return CameraOrientationResolution(
            sensor: sensor,
            canvas: .followDevice,
            mirror: false
        )
    }

    private func makeCalibration() -> MultiPhotoCalibrationProfile {
        MultiPhotoCalibrationProfile(
            version: "fixture-calibration-v1",
            lenses: [
                .backUltraWide: MultiPhotoLensCalibration(zoomFactor: 0.5),
                .backWide: MultiPhotoLensCalibration(zoomFactor: 1),
                .backTelephoto: MultiPhotoLensCalibration(zoomFactor: 3)
            ]
        )
    }
}
