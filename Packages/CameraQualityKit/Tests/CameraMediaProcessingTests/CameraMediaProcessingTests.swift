import CameraContracts
import CameraLUTCore
import CameraQualityCore
import CoreImage
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import CameraMediaProcessing

final class CameraMediaProcessingTests: XCTestCase {
    func testEncodedPhotoUsesSharedColorContractAndPreservesMetadata() throws {
        let original = try makeOrientedJPEG()
        let result = try CameraEncodedImageProcessor().process(
            originalData: original,
            lut: LUTCatalog.identity3D(),
            intensity: 0.5,
            outputFormat: .jpeg,
            colorContract: .displayP3SDR
        )

        XCTAssertEqual(result.lutIdentifier, "identity")
        XCTAssertEqual(result.lutIntensity, 0.5)
        XCTAssertEqual(result.colorContract, .displayP3SDR)
        XCTAssertTrue(result.sourceMetadataPreserved)

        let source = try XCTUnwrap(CGImageSourceCreateWithData(result.data as CFData, nil))
        let properties = try XCTUnwrap(
            CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        )
        XCTAssertEqual(properties[kCGImagePropertyOrientation] as? Int, 1)
        let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any]
        XCTAssertEqual(exif?[kCGImagePropertyExifUserComment] as? String, "CAM30LIBR1-stage4")
        let decoded = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertEqual(decoded.width, 1)
        XCTAssertEqual(decoded.height, 2)
        XCTAssertEqual(decoded.colorSpace?.name, CGColorSpace.displayP3)
    }

    func testMultiPhotoUsesGlobalLUTAndDisplayP3Contract() throws {
        let lut = LUTCatalog.identity3D(identifier: "global", name: "Global")
        let selection = MultiPhotoLUTSelection(
            role: .backWide,
            identifier: "global",
            intensity: 1
        )
        let result = try MultiPhotoImageProcessor().process(
            originalData: makePlainJPEG(),
            selection: selection,
            library: LUTLibrary([lut]),
            outputFormat: .jpeg
        )

        XCTAssertEqual(result.lutIdentifier, "global")
        XCTAssertEqual(result.lutIntensity, 1)
        XCTAssertEqual(result.colorContract, .displayP3SDR)
        XCTAssertFalse(result.data.isEmpty)
        let source = try XCTUnwrap(CGImageSourceCreateWithData(result.data as CFData, nil))
        let decoded = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertEqual(decoded.colorSpace?.name, CGColorSpace.displayP3)
    }

    func testHEIFEncodingUsesDisplayP3Contract() throws {
        let result = try CameraEncodedImageProcessor().process(
            originalData: makePlainJPEG(),
            lut: LUTCatalog.identity3D(),
            intensity: 0,
            outputFormat: .heif,
            colorContract: .displayP3SDR
        )

        let source = try XCTUnwrap(CGImageSourceCreateWithData(result.data as CFData, nil))
        XCTAssertEqual(CGImageSourceGetType(source) as String?, UTType.heic.identifier)
        let decoded = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertEqual(decoded.colorSpace?.name, CGColorSpace.displayP3)
    }

    func testEncodedPhotoCarriesCaptureQualityDecisionReadback() throws {
        let profile = NoiseProfileSnapshot.captureStart(
            captureID: "DENOI82801-photo",
            mediaKind: .photo,
            inputKind: .photo,
            inputSource: .nativeISP,
            estimatedVariance: 0.2,
            strength: .standard,
            maximumFrameWindow: 5
        )
        let qualityPlan = QualityPlanBuilder().makePlan(
            settings: CaptureSettings(hdrEnabled: false),
            snapshot: profile,
            lowLight: true
        )
        let result = try CameraEncodedImageProcessor().process(
            originalData: makePlainJPEG(),
            lut: LUTCatalog.identity3D(),
            intensity: 0,
            outputFormat: .jpeg,
            colorContract: .displayP3SDR,
            noiseProfile: profile,
            qualityPlan: qualityPlan,
            ghostConfidence: 0.95,
            occlusionConfidence: 0.95
        )

        XCTAssertFalse(result.data.isEmpty)
        XCTAssertEqual(result.qualityDecision.requestedLevel, .q2)
        XCTAssertEqual(result.qualityDecision.appliedLevel, .q2)
        XCTAssertEqual(result.qualityDecision.algorithmGeneration, NoiseProfileSnapshot.algorithmGeneration)
        XCTAssertTrue(result.qualityDecision.preservesOriginalInput)
        XCTAssertTrue(result.qualityDecision.appliedStages.contains(.spatialDenoise))
        XCTAssertEqual(result.qualityDecision.outputColor, CameraImageColorContract.displayP3SDR.output)
    }

    func testMultiPhotoRejectsMissingUnknownAndTenBitLUTRequests() throws {
        let original = makePlainJPEG()
        let processor = MultiPhotoImageProcessor()
        XCTAssertThrowsError(try processor.process(
            originalData: original,
            selection: MultiPhotoLUTSelection(role: .front, identifier: nil, intensity: 1),
            library: LUTLibrary()
        )) { error in
            XCTAssertEqual(error as? MultiPhotoImageProcessingError, .missingLUTIdentifier)
        }
        XCTAssertThrowsError(try processor.process(
            originalData: original,
            selection: MultiPhotoLUTSelection(role: .front, identifier: "missing", intensity: 1),
            library: LUTLibrary()
        )) { error in
            XCTAssertEqual(error as? MultiPhotoImageProcessingError, .unknownLUT("missing"))
        }
        XCTAssertThrowsError(try processor.process(
            originalData: original,
            selection: MultiPhotoLUTSelection(role: .front, identifier: "identity", intensity: 1),
            library: LUTLibrary([LUTCatalog.identity3D()]),
            colorContract: CameraImageColorContract(
                input: .rec2020HDR10Video,
                working: .rec2020HDR10Video,
                output: .rec2020HDR10Video
            )
        )) { error in
            XCTAssertEqual(error as? MultiPhotoImageProcessingError, .unsupportedColorContract)
        }
    }

    func testMultiPhotoCompositionProducesAllTargetFOVsAndTracksSources() throws {
        let original = makePlainJPEG()
        let dataByRole = Dictionary(uniqueKeysWithValues: [
            (MultiCameraRole.backUltraWide, original),
            (MultiCameraRole.backWide, original),
            (MultiCameraRole.backTelephoto, original)
        ])
        let assetIDsByRole = Dictionary(uniqueKeysWithValues: [
            (MultiCameraRole.backUltraWide, "ultra-original"),
            (MultiCameraRole.backWide, "wide-original"),
            (MultiCameraRole.backTelephoto, "tele-original")
        ])
        let calibration = MultiPhotoCalibrationProfile(
            version: "fixture-v2",
            lenses: [
                .backUltraWide: MultiPhotoLensCalibration(
                    zoomFactor: 0.5,
                    intrinsic: MultiPhotoIntrinsicCalibration(
                        distortionCoefficients: [0.02, 0.001, 0]
                    )
                ),
                .backWide: MultiPhotoLensCalibration(zoomFactor: 1),
                .backTelephoto: MultiPhotoLensCalibration(zoomFactor: 3)
            ]
        )
        let processor = MultiPhotoCompositionProcessor.shared

        for fov in MultiPhotoCompositionFOV.allCases {
            let result = try processor.process(
                originalDataByRole: dataByRole,
                assetIDsByRole: assetIDsByRole,
                request: MultiPhotoCompositionRequest(
                    targetFOV: fov,
                    outputDimensions: MultiPhotoDimensions(width: 8, height: 6),
                    calibration: calibration
                ),
                outputFormat: .jpeg
            )
            XCTAssertEqual(result.asset.targetFOV, fov)
            XCTAssertEqual(result.asset.referenceRole, fov.referenceRole)
            XCTAssertEqual(result.asset.calibrationVersion, "fixture-v2")
            XCTAssertEqual(result.asset.sourceAssetIDs.count, 3)
            XCTAssertEqual(result.asset.dimensions, MultiPhotoDimensions(width: 8, height: 6))
            XCTAssertEqual(result.asset.byteCount, result.data.count)
            XCTAssertFalse(result.data.isEmpty)
        }
    }

    func testMultiPhotoCompositionRejectsIncompleteSourceSet() throws {
        XCTAssertThrowsError(try MultiPhotoCompositionProcessor().process(
            originalDataByRole: [
                .backUltraWide: makePlainJPEG(),
                .backWide: makePlainJPEG()
            ],
            assetIDsByRole: [
                .backUltraWide: "ultra-original",
                .backWide: "wide-original"
            ],
            request: MultiPhotoCompositionRequest(),
            outputFormat: .jpeg
        )) { error in
            XCTAssertEqual(error as? MultiPhotoCompositionError, .missingRole(.backTelephoto))
        }
    }

    func testSharedMultiPhotoCompositionKeepsConcurrentRequestsIndependent() async throws {
        let roles: [MultiCameraRole] = [.backUltraWide, .backWide, .backTelephoto]
        let original = makePlainJPEG()
        let sources = Dictionary(uniqueKeysWithValues: roles.map { ($0, original) })
        let identifiers = Dictionary(uniqueKeysWithValues: roles.map { ($0, $0.rawValue) })
        try await withThrowingTaskGroup(of: MultiPhotoCompositionResult.self) { group in
            for fov in MultiPhotoCompositionFOV.allCases {
                group.addTask {
                    try MultiPhotoCompositionProcessor.shared.process(
                        originalDataByRole: sources,
                        assetIDsByRole: identifiers,
                        request: MultiPhotoCompositionRequest(
                            targetFOV: fov,
                            outputDimensions: MultiPhotoDimensions(width: 8, height: 6)
                        ),
                        outputFormat: .jpeg
                    )
                }
            }
            var completed = Set<MultiPhotoCompositionFOV>()
            for try await result in group {
                completed.insert(result.asset.targetFOV)
                let source = try XCTUnwrap(CGImageSourceCreateWithData(result.data as CFData, nil))
                let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
                XCTAssertEqual(image.width, 8)
                XCTAssertEqual(image.height, 6)
                XCTAssertEqual(result.asset.referenceRole, result.asset.targetFOV.referenceRole)
                XCTAssertEqual(Set(result.asset.sourceAssetIDs), Set(identifiers.values))
            }
            XCTAssertEqual(completed, Set(MultiPhotoCompositionFOV.allCases))
        }
    }

    private func makeOrientedJPEG() throws -> Data {
        let source = CIImage(color: CIColor(red: 0.8, green: 0.2, blue: 0.1))
            .cropped(to: CGRect(x: 0, y: 0, width: 2, height: 1))
        let context = CIContext(options: [.cacheIntermediates: false])
        let cgImage = try XCTUnwrap(context.createCGImage(source, from: source.extent))
        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(
            data,
            UTType.jpeg.identifier as CFString,
            1,
            nil
        ))
        let properties: [CFString: Any] = [
            kCGImagePropertyOrientation: 6,
            kCGImagePropertyExifDictionary: [
                kCGImagePropertyExifUserComment: "CAM30LIBR1-stage4"
            ]
        ]
        CGImageDestinationAddImage(destination, cgImage, properties as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return data as Data
    }

    private func makePlainJPEG() -> Data {
        let source = CIImage(color: CIColor(red: 0.1, green: 0.4, blue: 0.8))
            .cropped(to: CGRect(x: 0, y: 0, width: 4, height: 3))
        return CIContext(options: [.cacheIntermediates: false]).jpegRepresentation(
            of: source,
            colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
            options: [:]
        )!
    }
}
