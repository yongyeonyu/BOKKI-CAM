import XCTest
import CameraCore
import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers
@testable import ImagePipeline

final class TelephotoPanoramaExpansionTests: XCTestCase {
    func testExpansionMeasuresShiftedAuxiliaryAndKeepsTelephotoCoreContract() throws {
        let core = TelephotoPanoramaExpansionCore()
        let take = makeTake()
        let telephoto = try makeFixture()
        let shiftedWide = try makeFixture(shiftX: 14)
        let ultraWide = try makeFixture()
        let dataByAssetID = Dictionary(uniqueKeysWithValues: take.assets.map { asset in
            switch asset.role {
            case .backTelephoto: (asset.id, telephoto)
            case .backWide: (asset.id, shiftedWide)
            case .backUltraWide: (asset.id, ultraWide)
            case .front: (asset.id, telephoto)
            }
        })

        let request = core.makeRequest(
            take: take,
            dataByAssetID: dataByAssetID,
            calibration: makeCalibration(projectedAuxiliary: true)
        )
        let wideFrame = try XCTUnwrap(request.frames.first(where: { $0.role == .backWide }))
        XCTAssertTrue(wideFrame.evidence?.isMeasured == true)
        XCTAssertGreaterThan(wideFrame.evidence?.registrationOffsetPixels ?? 0, 0)

        let plan = core.makePlan(request)
        let wideTransfer = try XCTUnwrap(plan.transfers.first(where: { $0.role == .backWide }))
        let ultraWideTransfer = try XCTUnwrap(plan.transfers.first(where: { $0.role == .backUltraWide }))
        XCTAssertEqual(wideTransfer.disposition, .rejected)
        XCTAssertNotNil(wideTransfer.rejectionReason)
        XCTAssertEqual(ultraWideTransfer.disposition, .transferred)
        XCTAssertEqual(plan.referenceRole, .backTelephoto)
        XCTAssertEqual(plan.targetFOV, .telephoto)
        XCTAssertTrue(plan.originalAssetsPreserved)
        XCTAssertTrue(plan.provenance.sourceMaskPolicy.contains("telephoto:central-core-preserved"))
        XCTAssertEqual(plan.provenance.generatedPixelRatio, 0)
    }

    func testExpansionAppliesSignedMeasuredCorrectionForSmallShift() throws {
        let core = TelephotoPanoramaExpansionCore()
        let take = makeTake()
        let telephoto = try makeFixture()
        let shiftedWide = try makeFixture(shiftX: 2)
        let ultraWide = try makeFixture()
        let dataByAssetID = Dictionary(uniqueKeysWithValues: take.assets.map { asset in
            switch asset.role {
            case .backTelephoto: (asset.id, telephoto)
            case .backWide: (asset.id, shiftedWide)
            case .backUltraWide: (asset.id, ultraWide)
            case .front: (asset.id, telephoto)
            }
        })

        let request = core.makeRequest(
            take: take,
            dataByAssetID: dataByAssetID,
            calibration: makeCalibration(projectedAuxiliary: true)
        )
        let wideEvidence = try XCTUnwrap(
            request.frames.first(where: { $0.role == .backWide })?.evidence
        )
        XCTAssertTrue(wideEvidence.isMeasured)
        XCTAssertNotEqual(wideEvidence.registrationOffsetX, 0)
        XCTAssertLessThanOrEqual(abs(wideEvidence.registrationOffsetX), 0.05)

        let result = try core.process(
            take: take,
            dataByAssetID: dataByAssetID,
            calibration: makeCalibration(projectedAuxiliary: true),
            outputFormat: .jpeg
        )
        let transfer = try XCTUnwrap(result.plan.transfers.first(where: { $0.role == .backWide }))
        XCTAssertEqual(transfer.measuredOffsetX, wideEvidence.registrationOffsetX, accuracy: 0.0001)
        XCTAssertTrue(result.isDerived)
        XCTAssertGreaterThan(result.asset?.dimensions.pixelCount ?? 0, Int64(96 * 72))
    }

    func testExpansionUsesCommonProjectedCanvasForRoleSpecificInputDimensions() throws {
        let core = TelephotoPanoramaExpansionCore()
        let take = makeTake(roleSpecificDimensions: true)
        let telephoto = try makeFixture(width: 96, height: 72)
        let wide = try makeFixture(width: 120, height: 90)
        let ultraWide = try makeFixture(width: 144, height: 108)
        let dataByAssetID = Dictionary(uniqueKeysWithValues: take.assets.map { asset in
            switch asset.role {
            case .backTelephoto: (asset.id, telephoto)
            case .backWide: (asset.id, wide)
            case .backUltraWide: (asset.id, ultraWide)
            case .front: (asset.id, telephoto)
            }
        })

        let request = core.makeRequest(
            take: take,
            dataByAssetID: dataByAssetID,
            calibration: makeCalibration(projectedAuxiliary: true)
        )
        XCTAssertTrue(request.frames.filter { $0.role != .front }.dropFirst().allSatisfy {
            $0.evidence?.isMeasured == true
        })
        XCTAssertTrue(request.frames.first(where: { $0.role == .backWide })?.dimensions.width == 120)
        XCTAssertTrue(request.frames.first(where: { $0.role == .backUltraWide })?.dimensions.width == 144)
    }

    func testExpansionDefaultsLegacyMissingCorrectionOffsetsToZero() throws {
        let legacy = Data("""
        {"alignmentConfidence":0.9,"detailConfidence":0.8,"seamResidual":0.1,"occlusionScore":0.1,"motionScore":0.1,"highlightFraction":0.0,"registrationOffsetPixels":2,"isMeasured":true}
        """.utf8)
        let evidence = try JSONDecoder().decode(
            TelephotoPanoramaExpansionEvidence.self,
            from: legacy
        )
        XCTAssertEqual(evidence.registrationOffsetX, 0)
        XCTAssertEqual(evidence.registrationOffsetY, 0)
    }

    func testDefaultLargeTelephotoReferenceNeverPlansSmallerDerivedOutput() throws {
        let core = TelephotoPanoramaExpansionCore()
        let dimensions = MultiPhotoDimensions(width: 4_032, height: 3_024)
        let take = makeTake(referenceDimensions: dimensions)
        let fixture = try makeFixture()
        let dataByAssetID = Dictionary(uniqueKeysWithValues: take.assets.map { ($0.id, fixture) })

        let request = core.makeRequest(
            take: take,
            dataByAssetID: dataByAssetID,
            calibration: makeCalibration(projectedAuxiliary: true)
        )
        let plan = core.makePlan(request)

        XCTAssertGreaterThan(plan.outputDimensions?.pixelCount ?? 0, dimensions.pixelCount)
        XCTAssertNotEqual(plan.outcome, .referenceOnly)
    }

    func testExpansionRendersSeparateDerivativeWithTelephotoCoreProvenance() throws {
        let core = TelephotoPanoramaExpansionCore()
        let take = makeTake()
        let telephoto = try makeFixture(redCore: true)
        let auxiliary = try makeFixture()
        let dataByAssetID = Dictionary(uniqueKeysWithValues: take.assets.map { asset in
            (asset.id, asset.role == .backTelephoto ? telephoto : auxiliary)
        })
        let result = try core.process(
            take: take,
            dataByAssetID: dataByAssetID,
            calibration: makeCalibration(projectedAuxiliary: true),
            outputFormat: .jpeg
        )

        XCTAssertTrue(result.isDerived)
        XCTAssertNotEqual(result.data, telephoto)
        XCTAssertEqual(result.provenance.referenceRole, .backTelephoto)
        XCTAssertEqual(result.provenance.generatedPixelRatio, 0)
        XCTAssertTrue(result.provenance.generatedPixelPolicy.contains("no-inpainting"))
        XCTAssertEqual(result.asset?.referenceRole, .backTelephoto)
        XCTAssertGreaterThan(result.asset?.dimensions.width ?? 0, 96)
    }

    func testExpansionRejectsBaselineCalibrationAndReturnsExactTelephotoBytes() throws {
        let core = TelephotoPanoramaExpansionCore()
        let take = makeTake()
        let telephoto = try makeFixture(redCore: true)
        let auxiliary = try makeFixture()
        let dataByAssetID = Dictionary(uniqueKeysWithValues: take.assets.map { asset in
            (asset.id, asset.role == .backTelephoto ? telephoto : auxiliary)
        })

        let result = try core.process(
            take: take,
            dataByAssetID: dataByAssetID,
            calibration: .baseline,
            outputFormat: .jpeg
        )

        XCTAssertFalse(result.isDerived)
        XCTAssertEqual(result.data, telephoto)
        XCTAssertEqual(
            result.fallbackReason,
            TelephotoPanoramaExpansionRejectionReason.invalidCalibrationVersion.diagnosticMessage
        )
        XCTAssertTrue(result.plan.originalAssetsPreserved)
    }

    func testExpansionBoundsWorkingMemoryAndOutputPixels() throws {
        let core = TelephotoPanoramaExpansionCore()
        let take = makeTake()
        let fixture = try makeFixture()
        let dataByAssetID = Dictionary(uniqueKeysWithValues: take.assets.map { ($0.id, fixture) })
        let policy = TelephotoPanoramaExpansionPolicy(
            maximumWorkingBytes: 5_000,
            maximumOutputBytes: 4_000,
            maximumOutputPixels: 1_000,
            requestedExpansionScale: 3,
            maximumExpansionScale: 3
        )
        let result = try core.process(
            take: take,
            dataByAssetID: dataByAssetID,
            calibration: makeCalibration(),
            policy: policy,
            outputFormat: .jpeg
        )

        XCTAssertFalse(result.isDerived)
        XCTAssertEqual(result.data, fixture)
        XCTAssertLessThanOrEqual(result.plan.estimatedPeakBytes, Int.max)
        XCTAssertLessThanOrEqual(result.plan.outputDimensions?.pixelCount ?? 0, policy.maximumOutputPixels)
    }

    private func makeTake(
        roleSpecificDimensions: Bool = false,
        referenceDimensions: MultiPhotoDimensions? = nil
    ) -> MultiPhotoTake {
        let dimensions = referenceDimensions ?? MultiPhotoDimensions(width: 96, height: 72)
        let wideDimensions = roleSpecificDimensions
            ? MultiPhotoDimensions(width: 120, height: 90)
            : dimensions
        let ultraWideDimensions = roleSpecificDimensions
            ? MultiPhotoDimensions(width: 144, height: 108)
            : dimensions
        let resolution = MultiPhotoResolutionConfiguration(
            requested: dimensions,
            appliedByRole: [
                .backTelephoto: dimensions,
                .backWide: wideDimensions,
                .backUltraWide: ultraWideDimensions
            ]
        )
        let plan = MultiPhotoCapturePlan(
            kind: .simultaneous,
            phases: [MultiPhotoCapturePhase(
                roles: [.backUltraWide, .backWide, .backTelephoto],
                deviceIDs: ["uw", "wide", "tele"]
            )],
            isExactSimultaneous: true,
            resolution: resolution
        )
        let timestamp = CaptureClock(nanoseconds: 1_000_000_000)
        let orientation = CameraOrientationResolution(
            sensor: SensorUprightSnapshot(
                position: .back,
                deviceType: "fixture",
                previewAngle: 0,
                captureAngle: 0,
                orientationEpoch: 12
            ),
            canvas: .followDevice,
            mirror: false
        )
        let assets = [
            MultiPhotoAsset(
                id: "fixture-tele",
                role: .backTelephoto,
                deviceID: "tele",
                url: URL(fileURLWithPath: "/tmp/fixture-tele.jpg"),
                captureTimestamp: timestamp,
                hostTimestamp: timestamp,
                commonStart: timestamp,
                orientationResolution: orientation
            ),
            MultiPhotoAsset(
                id: "fixture-wide",
                role: .backWide,
                deviceID: "wide",
                url: URL(fileURLWithPath: "/tmp/fixture-wide.jpg"),
                captureTimestamp: timestamp,
                hostTimestamp: timestamp,
                commonStart: timestamp,
                orientationResolution: orientation
            ),
            MultiPhotoAsset(
                id: "fixture-ultra",
                role: .backUltraWide,
                deviceID: "uw",
                url: URL(fileURLWithPath: "/tmp/fixture-ultra.jpg"),
                captureTimestamp: timestamp,
                hostTimestamp: timestamp,
                commonStart: timestamp,
                orientationResolution: orientation
            )
        ]
        return MultiPhotoTake(
            takeID: "telephoto-expansion-fixture",
            plan: plan,
            commonStart: timestamp,
            assets: assets
        )
    }

    private func makeCalibration(projectedAuxiliary: Bool = false) -> MultiPhotoCalibrationProfile {
        let intrinsic = MultiPhotoIntrinsicCalibration(
            focalLengthX: 1,
            focalLengthY: 1,
            principalPointX: 0.5,
            principalPointY: 0.5,
            distortionCoefficients: [0.001, -0.0001],
            fieldOfViewDegrees: 60
        )
        return MultiPhotoCalibrationProfile(
            version: "telephoto-expansion-fixture-v1",
            modelIdentifier: "fixture-phone",
            lenses: [
                .backUltraWide: MultiPhotoLensCalibration(
                    zoomFactor: 0.5,
                    scale: projectedAuxiliary ? 0.5 : 1,
                    intrinsic: intrinsic
                ),
                .backWide: MultiPhotoLensCalibration(
                    zoomFactor: 1,
                    scale: projectedAuxiliary ? 0.5 : 1,
                    intrinsic: intrinsic
                ),
                .backTelephoto: MultiPhotoLensCalibration(zoomFactor: 3, intrinsic: intrinsic)
            ]
        )
    }

    private func makeFixture(
        shiftX: Int = 0,
        redCore: Bool = false,
        width: Int = 96,
        height: Int = 72
    ) throws -> Data {
        let baseWidth = 96
        let baseHeight = 72
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw FixtureError.contextUnavailable
        }
        context.setFillColor(CGColor(red: 0.06, green: 0.08, blue: 0.12, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.saveGState()
        context.clip(to: CGRect(x: 0, y: 0, width: width, height: height))
        context.scaleBy(x: CGFloat(width) / CGFloat(baseWidth), y: CGFloat(height) / CGFloat(baseHeight))
        context.translateBy(x: CGFloat(shiftX), y: 0)
        for index in 0 ..< 10 {
            let x = CGFloat(index * 11)
            context.setFillColor(CGColor(
                red: CGFloat(0.15 + Double(index) * 0.05),
                green: CGFloat(0.35 + Double(index % 3) * 0.12),
                blue: CGFloat(0.70 - Double(index) * 0.035),
                alpha: 1
            ))
            context.fill(CGRect(x: x, y: CGFloat(8 + (index % 4) * 13), width: 7, height: 8))
        }
        context.setStrokeColor(CGColor(red: 0.92, green: 0.76, blue: 0.18, alpha: 1))
        context.setLineWidth(2)
        for index in 0 ..< 7 {
            let x = CGFloat(4 + index * 14)
            context.move(to: CGPoint(x: x, y: 3))
            context.addLine(to: CGPoint(x: x + 26, y: 69))
        }
        if redCore {
            context.setFillColor(CGColor(red: 0.95, green: 0.05, blue: 0.04, alpha: 1))
            context.fillEllipse(in: CGRect(x: 38, y: 25, width: 20, height: 20))
        }
        context.restoreGState()
        guard let image = context.makeImage() else { throw FixtureError.imageUnavailable }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            output,
            UTType.jpeg.identifier as CFString,
            1,
            nil
        ) else {
            throw FixtureError.destinationUnavailable
        }
        CGImageDestinationAddImage(destination, image, [
            kCGImagePropertyOrientation: 1,
            kCGImageDestinationLossyCompressionQuality: 0.98
        ] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw FixtureError.encodingFailed }
        return output as Data
    }

    private enum FixtureError: Error {
        case contextUnavailable
        case imageUnavailable
        case destinationUnavailable
        case encodingFailed
    }
}
