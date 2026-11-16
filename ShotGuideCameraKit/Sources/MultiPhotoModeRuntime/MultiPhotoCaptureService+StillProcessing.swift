#if os(iOS) || os(tvOS) || os(visionOS) || targetEnvironment(macCatalyst)

@preconcurrency import AVFoundation
import CameraCore
import CameraHardwareKit
import CameraMediaProcessing
import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import ImagePipeline
import LUTKit
import MultiPhotoModeKit
import simd

// REFACTOR1116: still-photo processing (resize, horizon levelling, LUT derivatives, Wide Extended merge)
// moved out of MultiPhotoCaptureService.swift unchanged. These are static and touch no session state.
extension MultiPhotoCaptureService {
    static func photoOutputDimensions(native dimensions: [MultiPhotoDimensions]) -> [MultiPhotoDimensions] {
        var options = Set(dimensions)
        for source in dimensions {
            let longest = max(source.width, source.height)
            for edge in [1280, 1920, 2560] where edge < longest {
                let scale = Double(edge) / Double(longest)
                options.insert(MultiPhotoDimensions(width: Int((Double(source.width) * scale).rounded()),
                    height: Int((Double(source.height) * scale).rounded())))
            }
        }
        return options.sorted {
            if $0.pixelCount != $1.pixelCount { return $0.pixelCount < $1.pixelCount }
            if $0.width != $1.width { return $0.width < $1.width }
            return $0.height < $1.height
        }
    }

    /// Apply roll leveling to one sensor's encoded image when a shutter roll was
    /// captured. Falls back to the original bytes if no roll or leveling fails.
    ///
    /// MERGEHZ1113: the levelled bytes and what was done to them (`nil` = left as captured, also when
    /// levelling failed), which the wide + ultra-wide merge needs to place and straighten the pair.
    static func horizonLevelledPhoto(
        _ data: Data, rollRadians: Double?, fixedCropRadians: Double? = nil, isHEIF: Bool
    ) -> (data: Data, leveling: MultiPhotoHorizonLeveling?) {
        // LEVELFIX1030: one fixed size for every shot; the corrected tilt stops at the fixed angle.
        guard let roll = HorizonLeveling.appliedRoll(
            rollRadians: rollRadians, fixedCropRadians: fixedCropRadians
        ), let levelled = HorizonLeveling.level(
            data, rollRadians: roll, fixedCropRadians: fixedCropRadians, outputFormat: isHEIF ? .heic : .jpeg
        ) else { return (data, nil) }
        // The stored raster's own size, as `HorizonLeveling.level` read it.
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int else { return (levelled, nil) }
        return (levelled, MultiPhotoHorizonLeveling(rollRadians: roll, sourceWidth: width, sourceHeight: height))
    }

    static func resizedPhotoData(_ data: Data, requested: MultiPhotoDimensions?) throws
        -> (data: Data, dimensions: MultiPhotoDimensions) {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              var metadata = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any],
              let width = metadata[kCGImagePropertyPixelWidth as String] as? Int,
              let height = metadata[kCGImagePropertyPixelHeight as String] as? Int else {
            throw MultiPhotoCaptureError.captureFailed("Invalid photo data")
        }
        let actual = MultiPhotoDimensions(width: width, height: height)
        let targetSize = PhotoRasterGeometry.resizedSize(
            source: CGSize(width: width, height: height),
            requested: requested.map { CGSize(width: $0.width, height: $0.height) }
        )
        guard targetSize != CGSize(width: width, height: height),
              let type = CGImageSourceGetType(source),
              ["public.jpeg", "public.heic", "public.heif"].contains(type as String) else {
            return (data, actual)
        }
        let targetWidth = Int(targetSize.width)
        let targetHeight = Int(targetSize.height)
        let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: false,
            kCGImageSourceThumbnailMaxPixelSize: max(targetWidth, targetHeight)
        ] as CFDictionary)
        guard let sourceImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw MultiPhotoCaptureError.captureFailed("Photo resize failed")
        }
        let drawable = thumbnail.flatMap {
            $0.width >= targetWidth && $0.height >= targetHeight ? $0 : nil
        } ?? sourceImage
        guard let colorSpace = CGColorSpaceCreateDeviceRGB() as CGColorSpace?,
              let context = CGContext(
                data: nil,
                width: targetWidth,
                height: targetHeight,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else { throw MultiPhotoCaptureError.captureFailed("Photo resize failed") }
        context.interpolationQuality = .high
        context.draw(drawable, in: CGRect(x: 0, y: 0, width: targetWidth, height: targetHeight))
        guard let image = context.makeImage() else {
            throw MultiPhotoCaptureError.captureFailed("Photo resize failed")
        }
        metadata[kCGImagePropertyPixelWidth as String] = targetWidth
        metadata[kCGImagePropertyPixelHeight as String] = targetHeight
        if var exif = metadata[kCGImagePropertyExifDictionary as String] as? [String: Any] {
            exif[kCGImagePropertyExifPixelXDimension as String] = targetWidth
            exif[kCGImagePropertyExifPixelYDimension as String] = targetHeight
            metadata[kCGImagePropertyExifDictionary as String] = exif
        }
        let encoded = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(encoded, type, 1, nil) else {
            throw MultiPhotoCaptureError.captureFailed("Photo encoder unavailable")
        }
        metadata[kCGImageDestinationLossyCompressionQuality as String] = 1.0  // PHOTOQ1101 (user: no compression)
        CGImageDestinationAddImage(destination, image, metadata as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw MultiPhotoCaptureError.captureFailed("Photo encoding failed")
        }
        return (encoded as Data, MultiPhotoDimensions(width: targetWidth, height: targetHeight))
    }

    static func compositionInputDataByAssetID(
        originals: [String: Data],
        derivedAssets: [MultiPhotoDerivedAsset],
        derivatives: [String: Data]
    ) -> [String: Data] {
        var result = originals
        for asset in derivedAssets {
            guard let data = derivatives[asset.id] else { continue }
            result[asset.originalAssetID] = data
        }
        return result
    }

    static func hasCompleteCompositionLUTInputs(
        assets: [MultiPhotoAsset],
        derivedAssets: [MultiPhotoDerivedAsset],
        derivatives: [String: Data],
        requiredRoles: Set<MultiCameraRole>
    ) -> Bool {
        let requiredAssetIDs = Set(
            assets.filter { requiredRoles.contains($0.role) }.map(\.id)
        )
        let derivedOriginalIDs = Set(
            derivedAssets.compactMap { asset in
                derivatives[asset.id] == nil ? nil : asset.originalAssetID
            }
        )
        return requiredAssetIDs.count == requiredRoles.count
            && requiredAssetIDs.isSubset(of: derivedOriginalIDs)
    }

    struct DerivativeResult {
        let derivedAssets: [MultiPhotoDerivedAsset]
        let errors: [MultiPhotoManifestError]
        let dataByDerivedAssetID: [String: Data]
    }

    struct WideExtendedOutcome {
        var asset: MultiPhotoCompositionAsset?
        var data: Data?
        var error: MultiPhotoManifestError?
        var provenance: MultiPhotoFusionProvenance?
        var event = "wide_extended_composition_failed"
        var fields: [String: String] = [:]
        var deviceCheckFields: [String: String]?
    }

    /// WIDEBIG1112: the same merge the deferred queue runs, for takes processed in memory.
    static func processWideExtendedComposition(
        staged: MultiPhotoStagedResult,
        request: MultiPhotoCompositionRequest,
        requiresLUTInputs: Bool,
        derivativeResult: DerivativeResult,
        inputDataByAssetID: [String: Data],
        outputFormat: MultiPhotoOutputFormat,
        maximumBytes: Int
    ) -> WideExtendedOutcome {
        var outcome = WideExtendedOutcome(fields: ["take_id": staged.take.takeID])
        func fail(_ message: String) -> WideExtendedOutcome {
            outcome.error = MultiPhotoManifestError(
                assetID: staged.take.takeID, role: .backWide, stage: "composition", message: message
            )
            outcome.fields["reason"] = message
            return outcome
        }
        // AUDIT1113 (A4): a Merge take that lost one of its two lenses keeps the lens it has and
        // skips only the merge, with a reason that names the missing lens.
        let missingMergeRoles = WideExtendedCompositionPolicy.requiredRoles.filter { role in
            !staged.take.assets.contains { $0.role == role }
        }
        if !missingMergeRoles.isEmpty {
            outcome.event = "wide_extended_composition_blocked"
            outcome.fields["missing_roles"] = missingMergeRoles.map(\.rawValue).joined(separator: ",")
            return fail("Merge skipped: the \(missingMergeRoles.map(\.rawValue).joined(separator: ", ")) photo was not captured. The other photo was saved.")
        }
        if let reason = WideExtendedCompositionPolicy.blockReason(for: staged.take) {
            outcome.event = "wide_extended_composition_blocked"
            return fail(reason)
        }
        if requiresLUTInputs, !hasCompleteCompositionLUTInputs(
            assets: staged.take.assets,
            derivedAssets: derivativeResult.derivedAssets,
            derivatives: derivativeResult.dataByDerivedAssetID,
            requiredRoles: Set(WideExtendedCompositionPolicy.requiredRoles)
        ) {
            return fail("The LUT-processed version was missing, so compositing was skipped instead of mixing with the original.")
        }
        do {
            let result = try WideExtendedCompositionCore().process(
                take: staged.take,
                dataByAssetID: inputDataByAssetID,
                calibration: request.calibration,
                outputFormat: outputFormat
            )
            let retainedBytes = staged.dataByAssetID.values.reduce(0) { $0 + $1.count }
                + derivativeResult.dataByDerivedAssetID.values.reduce(0) { $0 + $1.count }
            guard retainedBytes <= maximumBytes, result.data.count <= maximumBytes - retainedBytes else {
                throw MultiPhotoCompositionError.memoryLimitExceeded
            }
            let diagnostics = result.diagnostics
            outcome.asset = result.asset
            outcome.data = result.data
            outcome.event = "wide_extended_composition_completed"
            outcome.fields.merge(diagnostics.fields) { current, _ in current }
            outcome.fields["bytes"] = String(result.data.count)
            outcome.deviceCheckFields = diagnostics.deviceCheckFields?
                .merging(["take_id": staged.take.takeID]) { current, _ in current }
            outcome.provenance = MultiPhotoFusionProvenance(
                algorithmVersion: WideExtendedCompositionCore.algorithmVersion,
                appliedOutcome: diagnostics.usedRegistration ? "merged" : "merged_unregistered",
                targetFOV: .wideExtended,
                referenceRole: .backWide,
                sourceAssetIDs: result.asset.sourceAssetIDs,
                transferredRoles: [.backUltraWide],
                rejectedRoles: [],
                transfers: [MultiPhotoFusionTransferProvenance(
                    role: .backUltraWide,
                    sourceAssetID: result.asset.sourceAssetIDs.last,
                    disposition: "transferred",
                    confidence: diagnostics.confidence,
                    transferWeight: 0.78,
                    sourceRegion: "surround",
                    registrationOffsetX: diagnostics.shiftX / Double(max(diagnostics.canvasWidth, 1)),
                    registrationOffsetY: diagnostics.shiftY / Double(max(diagnostics.canvasHeight, 1))
                )],
                calibrationVersion: result.asset.calibrationVersion,
                referenceDimensions: MultiPhotoDimensions(
                    width: diagnostics.wideWidth, height: diagnostics.wideHeight
                ),
                outputDimensions: result.asset.dimensions,
                outputScale: diagnostics.appliedScale,
                originalAssetsPreserved: true,
                sourceMaskPolicy: "wide:native-centre;ultraWide:stretched-surround;feather=\(Int(diagnostics.featherPixels))px"
            )
            return outcome
        } catch {
            return fail(error.localizedDescription)
        }
    }

    /// Processes one original at a time. Originals remain in
    /// `dataByAssetID`, while derivative bytes are admitted only if the same
    /// bounded in-memory budget still has room.
    static func processDerivatives(
        assets: [MultiPhotoAsset],
        dataByAssetID: [String: Data],
        lutConfiguration: MultiPhotoLUTConfiguration,
        lutLibrary: LUTLibrary,
        outputFormat: MultiPhotoOutputFormat,
        takeID: String,
        retainedBytes: Int,
        maximumBytes: Int,
        progress: (@Sendable (MultiPhotoProcessingProgress) -> Void)?
    ) -> DerivativeResult {
        let processor = MultiPhotoImageProcessor()
        var derivedAssets: [MultiPhotoDerivedAsset] = []
        var errors: [MultiPhotoManifestError] = []
        var dataByDerivedAssetID: [String: Data] = [:]
        var totalBytes = retainedBytes
        progress?(MultiPhotoProcessingProgress(completed: 0, total: assets.count, role: nil))
        for (index, asset) in assets.enumerated() {
            defer {
                progress?(MultiPhotoProcessingProgress(
                    completed: index + 1,
                    total: assets.count,
                    role: asset.role
                ))
            }
            guard let selection = lutConfiguration.selection(for: asset.role) else { continue }
            guard let identifier = selection.identifier, !identifier.isEmpty else {
                errors.append(MultiPhotoManifestError(
                    assetID: asset.id,
                    role: asset.role,
                    stage: "lut_derivative",
                    message: MultiPhotoImageProcessingError.missingLUTIdentifier.localizedDescription
                ))
                continue
            }
            guard let original = dataByAssetID[asset.id] else {
                errors.append(MultiPhotoManifestError(
                    assetID: asset.id,
                    role: asset.role,
                    stage: "lut_derivative",
                    message: "There is no original data."
                ))
                continue
            }
            do {
                let result = try autoreleasepool {
                    try processor.process(
                        originalData: original,
                        selection: selection,
                        library: lutLibrary,
                        outputFormat: outputFormat
                    )
                }
                guard totalBytes <= maximumBytes,
                      result.data.count <= maximumBytes - totalBytes else {
                    throw MultiPhotoCaptureError.memoryLimitExceeded
                }
                let derivativeID = takeID + "-" + asset.role.rawValue + "-lut"
                dataByDerivedAssetID[derivativeID] = result.data
                totalBytes += result.data.count
                derivedAssets.append(MultiPhotoDerivedAsset(
                    id: derivativeID,
                    originalAssetID: asset.id,
                    role: asset.role,
                    url: memoryDerivativeURL(takeID: takeID, role: asset.role),
                    lutIdentifier: identifier,
                    lutIntensity: selection.intensity,
                    byteCount: result.data.count
                ))
            } catch {
                // A derivative failure never removes or replaces its original.
                errors.append(MultiPhotoManifestError(
                    assetID: asset.id,
                    role: asset.role,
                    stage: "lut_derivative",
                    message: (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                ))
            }
        }
        return DerivativeResult(
            derivedAssets: derivedAssets,
            errors: errors,
            dataByDerivedAssetID: dataByDerivedAssetID
        )
    }

    private static func memoryDerivativeURL(takeID: String, role: MultiCameraRole) -> URL {
        URL(string: "memory://\(takeID)/derived/\(role.rawValue)")!
    }
}

#endif
