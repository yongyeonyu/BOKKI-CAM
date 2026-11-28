import AVFoundation
import CameraContracts
import CameraCore
import CameraLUTRender
import CameraMediaProcessing
import CameraQualityRender
import CoreLocation
import CoreImage
import enum MultiPhotoModeRuntime.MultiPhotoProductionResultPolicy
import struct MultiPhotoModeRuntime.MultiPhotoStagedResult
import enum CameraCore.CaptureOutputStoragePolicy
import Foundation
import ImageIO
import ImagePipeline
import LUTKit
import Photos
import UniformTypeIdentifiers
import UIKit

actor DeferredPhotoProcessing {
    static let shared: DeferredPhotoProcessing = {
        let context = CIContext(options: [
            .cacheIntermediates: false,
            .useSoftwareRenderer: false,
            .priorityRequestLow: true
        ])
        let lutRenderer = CameraLUTRender.CameraLUTRenderer(context: context)
        let qualityRenderer = CameraQualityRenderer(lutRenderer: lutRenderer)
        let backgroundContext = CIContext(options: [
            .cacheIntermediates: false,
            .useSoftwareRenderer: true,
            .priorityRequestLow: true
        ])
        let backgroundLUTRenderer = CameraLUTRender.CameraLUTRenderer(context: backgroundContext)
        let backgroundQualityRenderer = CameraQualityRenderer(lutRenderer: backgroundLUTRenderer)
        return DeferredPhotoProcessing(
            imageProcessor: CameraEncodedImageProcessor(
                qualityRenderer: qualityRenderer,
                lutRenderer: lutRenderer
            ),
            compositionProcessor: MultiPhotoCompositionProcessor(context: context),
            processingContext: context,
            lutVideoProcessor: CameraLUTVideoProcessor(usesSoftwareRenderer: false),
            backgroundImageProcessor: CameraEncodedImageProcessor(
                qualityRenderer: backgroundQualityRenderer,
                lutRenderer: backgroundLUTRenderer
            ),
            backgroundCompositionProcessor: MultiPhotoCompositionProcessor(context: backgroundContext),
            backgroundProcessingContext: backgroundContext,
            backgroundLUTVideoProcessor: CameraLUTVideoProcessor(usesSoftwareRenderer: true)
        )
    }()

    let renderer: PhotoRenderer
    let jobStore: DeferredPhotoJobStore
    let photoLibraryWriter: DeferredPhotoLibraryWriter
    let lutVideoProcessor: CameraLUTVideoProcessor
    let backgroundLUTVideoProcessor: CameraLUTVideoProcessor
    var activeTakeIDs: Set<String> = []
    var activeTakeStartedAt: [String: Date] = [:]
    /// QPAUSE1031: monotonic step fraction for the queue progress bar while a take is locked.
    var takeProgress: [String: Double] = [:]
    var autoRetryAttempts = CaptureProcessingRetryState<String>()
    var waitingTakeIDs: [String: [CheckedContinuation<Void, Never>]] = [:]

    typealias DeferredPhotoJob = DeferredPhotoJobManifest

    struct PhotoLibraryItem: Sendable {
        let key: String
        let relativePath: String
        let identifier: String?
        let pairedVideoRelativePath: String?
    }

    struct LivePhotoStillImageTime: Equatable, Sendable {
        let seconds: Double
        let value: String
    }

    struct LivePhotoPairContract: Equatable, Sendable {
        let assetIdentifier: String
        let stillImageTime: LivePhotoStillImageTime
    }

    typealias PhotoSaveItem = DeferredPhotoSaveItem

    init(
        imageProcessor: CameraEncodedImageProcessor = CameraEncodedImageProcessor(),
        compositionProcessor: MultiPhotoCompositionProcessor = MultiPhotoCompositionProcessor(),
        processingContext: CIContext? = nil,
        lutVideoProcessor: CameraLUTVideoProcessor = CameraLUTVideoProcessor(),
        backgroundImageProcessor: CameraEncodedImageProcessor? = nil,
        backgroundCompositionProcessor: MultiPhotoCompositionProcessor? = nil,
        backgroundProcessingContext: CIContext? = nil,
        backgroundLUTVideoProcessor: CameraLUTVideoProcessor? = nil,
        jobStore: DeferredPhotoJobStore = DeferredPhotoJobStore(),
        photoLibraryWriter: DeferredPhotoLibraryWriter = .live
    ) {
        // NEXT1128: process-wide, as `stills` is; every cinema still this app draws takes the same size.
        CameraCinemaProcessor.stills.spatialLongEdge = MultiPhotoProductionResultPolicy.cinemaStillLayerLongEdge(
            physicalMemory: ProcessInfo.processInfo.physicalMemory)
        let foregroundContext = processingContext ?? CIContext(options: [.cacheIntermediates: false])
        let softwareContext = backgroundProcessingContext ?? CIContext(options: [
            .cacheIntermediates: false,
            .useSoftwareRenderer: true
        ])
        self.renderer = PhotoRenderer(
            imageProcessor: imageProcessor,
            backgroundImageProcessor: backgroundImageProcessor ?? Self.makeImageProcessor(context: softwareContext),
            compositionProcessor: compositionProcessor,
            backgroundCompositionProcessor: backgroundCompositionProcessor ?? MultiPhotoCompositionProcessor(context: softwareContext),
            processingContext: foregroundContext, backgroundProcessingContext: softwareContext
        )
        self.jobStore = jobStore
        self.photoLibraryWriter = photoLibraryWriter
        self.lutVideoProcessor = lutVideoProcessor
        self.backgroundLUTVideoProcessor = backgroundLUTVideoProcessor
            ?? CameraLUTVideoProcessor(usesSoftwareRenderer: true)
    }

    // QUEUE27001: synchronous image rendering must not occupy the actor
    // that journals and saves originals from the next capture.
    actor PhotoRenderer {
        let imageProcessor: CameraEncodedImageProcessor
        let backgroundImageProcessor: CameraEncodedImageProcessor
        let compositionProcessor: MultiPhotoCompositionProcessor
        let backgroundCompositionProcessor: MultiPhotoCompositionProcessor
        let processingContext: CIContext
        let backgroundProcessingContext: CIContext

        init(imageProcessor: CameraEncodedImageProcessor,
             backgroundImageProcessor: CameraEncodedImageProcessor,
             compositionProcessor: MultiPhotoCompositionProcessor,
             backgroundCompositionProcessor: MultiPhotoCompositionProcessor,
             processingContext: CIContext, backgroundProcessingContext: CIContext) {
            self.imageProcessor = imageProcessor
            self.backgroundImageProcessor = backgroundImageProcessor
            self.compositionProcessor = compositionProcessor
            self.backgroundCompositionProcessor = backgroundCompositionProcessor
            self.processingContext = processingContext
            self.backgroundProcessingContext = backgroundProcessingContext
        }

        func processSinglePhoto(original: Data, cube: CubeLUT, intensity: Double, codec: PhotoCodec,
                                backgroundOnly: Bool, regionalLUT: RegionLUTSnapshot?,
                                depthData: Data?, depthIsDisparity: Bool, matteData: Data?,
                                stampFields: [String: String],
                                lightEffect: CameraLightEffect? = nil,
                                usesSoftwareRenderer: Bool) throws -> (data: Data, cinemaDrawn: Bool) {
            try Task.checkCancellation()
            if backgroundOnly || regionalLUT?.hasEffect == true {
                // Jobs from before the regional look was removed still finish, with their own stamp pass.
                let stamped = CameraFilmStampEncoder.stamped(original, fields: stampFields,
                                                             context: CameraGPUResources.context(.background)) ?? original
                let looked = try CinematicBackgroundLUTRenderer.apply(
                    CameraLUTItem(cube: cube), intensity: intensity, to: stamped,
                    depthData: depthData, depthIsDisparity: depthIsDisparity,
                    portraitEffectsMatte: matteData,
                    codec: DeferredPhotoProcessing.captureCodec(for: codec),
                    usesSoftwareRenderer: usesSoftwareRenderer, regionalLUT: regionalLUT
                ).data
                // GLOW1114: this legacy path has its stamp already; the effect goes over the look.
                return lightEffect.flatMap {
                    applyLightEffect($0, to: looked, stampFields: [:], usesSoftwareRenderer: usesSoftwareRenderer)
                } ?? (looked, false)
            }
            let processor = usesSoftwareRenderer ? backgroundImageProcessor : imageProcessor
            // RELREVIEW1124: the report comes from this call's own frames, not from `lastReport` (the shared stills
            // processor's last drawer, which another photo may have been by the time it is read).
            let (output, reports) = try CameraCinemaReportCapture.capture {
                try processor.process(originalData: original, lut: cube, intensity: intensity,
                    outputFormat: DeferredPhotoProcessing.imageOutputFormat(for: codec),
                    stampFields: stampFields, lightEffect: lightEffect)
            }
            let result = output.data
            // CINEMACOLOR1123: what the cinema stack did to this still (steps, load, skipped, layer size).
            if lightEffect?.cinemaStack?.isEmpty == false {
                let report = reports.last ?? CameraCinemaReport(skipped: "not_drawn")
                CameraDiagnostics.shared.record("cinema_still_report", fields: [
                    "steps": report.steps.joined(separator: ","), "load": String(describing: report.load),
                    "skipped": report.skipped ?? "none",
                    "layer_long_edge": report.layerLongEdge.map(String.init) ?? "full"
                ].merging(lightEffect?.cinemaStack?.diagnosticFields ?? [:]) { current, _ in current })
            }
            return (result, CameraLightEffect.cinemaDrawn(reports))
        }

        /// GLOW1114: the light effect (and a pending stamp, drawn after it) on a still that has no look,
        /// with this renderer's context. nil when the still cannot take it; the caller keeps its bytes.
        func applyLightEffect(_ effect: CameraLightEffect, to data: Data, stampFields: [String: String],
                              usesSoftwareRenderer: Bool) -> (data: Data, cinemaDrawn: Bool)? {
            // RELREVIEW1124: this call's own cinema frames (see `processSinglePhoto`).
            // NEXT1128: each lens's decoded and rendered pictures go before the next one starts.
            let (result, reports) = autoreleasepool {
                CameraCinemaReportCapture.capture {
                    CameraLightEffectEncoder.apply(effect, to: data, stampFields: stampFields,
                                                   context: usesSoftwareRenderer ? backgroundProcessingContext : processingContext)
                }
            }
            // CINEMACOLOR1123: the still without a look goes through here.
            if effect.cinemaStack?.isEmpty == false {
                let report = reports.last ?? CameraCinemaReport(skipped: "not_drawn")
                CameraDiagnostics.shared.record("cinema_still_report", fields: [
                    "path": "no_look", "steps": report.steps.joined(separator: ","),
                    "load": String(describing: report.load), "skipped": report.skipped ?? "none",
                    "layer_long_edge": report.layerLongEdge.map(String.init) ?? "full",
                    "rendered": String(result != nil)
                ].merging(effect.cinemaStack?.diagnosticFields ?? [:]) { current, _ in current })
            }
            return result.map { ($0, CameraLightEffect.cinemaDrawn(reports)) }
        }

        /// APRALL2801: apply the software depth-of-field blur to processed still
        /// data via the shared renderer. Reuses the LUT paths' mask selection.
        func applySoftwareAperture(imageData: Data, fNumber: Double, codec: PhotoCodec,
                                   depthData: Data?, depthIsDisparity: Bool, matteData: Data?,
                                   usesSoftwareRenderer: Bool) throws -> (data: Data, maskSource: String) {
            try Task.checkCancellation()
            return try CinematicBackgroundLUTRenderer.applySoftwareAperture(
                to: imageData, fNumber: fNumber,
                depthData: depthData, depthIsDisparity: depthIsDisparity,
                portraitEffectsMatte: matteData,
                codec: DeferredPhotoProcessing.captureCodec(for: codec),
                usesSoftwareRenderer: usesSoftwareRenderer
            )
        }

        func processMultiPhoto(originalData: Data, selection: MultiPhotoLUTSelection,
                               library: LUTLibrary, outputFormat: MultiPhotoOutputFormat,
                               lightEffect: CameraLightEffect? = nil,
                               usesSoftwareRenderer: Bool) throws
            -> (data: Data, lutIdentifier: String, lutIntensity: Double, cinemaDrawn: Bool) {
            try Task.checkCancellation()
            let processor = MultiPhotoImageProcessor(
                processor: usesSoftwareRenderer ? backgroundImageProcessor : imageProcessor)
            let (result, reports) = try autoreleasepool {
                try CameraCinemaReportCapture.capture {
                    try processor.process(originalData: originalData, selection: selection,
                                          library: library, outputFormat: outputFormat,
                                          lightEffect: lightEffect)
                }
            }
            return (result.data, result.lutIdentifier, result.lutIntensity, CameraLightEffect.cinemaDrawn(reports))
        }

        func processComposition(
            take: MultiPhotoTake,
            dataByAssetID: [String: Data],
            request: MultiPhotoCompositionRequest,
            outputFormat: MultiPhotoOutputFormat,
            usesSoftwareRenderer: Bool
        ) throws -> (data: Data, asset: MultiPhotoCompositionAsset, fields: [String: String]) {
            if request.targetFOV == .wideExtended {
                // WIDEBIG1112: wide + ultra-wide only; works on the baseline ratio too.
                do {
                    // AUDIT1113 B3: a context of the merge's own, with a memory budget and no intermediate
                    // cache, released when the merge ends; the app's shared contexts have neither
                    // (Mac, 45 MP: 1.97 GB peak with the shared context, 1.30 GB with its own).
                    let result = try WideExtendedCompositionCore(
                        usesSoftwareRenderer: usesSoftwareRenderer
                    ).process(
                        take: take,
                        dataByAssetID: dataByAssetID,
                        calibration: request.calibration,
                        outputFormat: outputFormat
                    )
                    var fields = result.diagnostics.fields
                    fields["take_id"] = take.takeID
                    fields["bytes"] = String(result.data.count)
                    CameraDiagnostics.shared.record("wide_extended_composition_completed", fields: fields)
                    // DEVCAL1113: the phone's own prediction next to the measurement.
                    if var check = result.diagnostics.deviceCheckFields {
                        check["take_id"] = take.takeID
                        CameraDiagnostics.shared.record("wide_extended_device_check", fields: check)
                    }
                    return (result.data, result.asset, [
                        "wideExtendedScale": fields["applied_scale"] ?? "",
                        "wideExtendedZoomRatio": fields["zoom_ratio"] ?? "",
                        "wideExtendedConfidence": fields["confidence"] ?? "",
                        "wideExtendedSkewMilliseconds": fields["skew_ms"] ?? ""
                    ])
                } catch let error as WideExtendedCompositionError {
                    CameraDiagnostics.shared.record("wide_extended_composition_failed", fields: [
                        "take_id": take.takeID,
                        "reason": error.localizedDescription
                    ])
                    throw DeferredPhotoProcessingError.compositionUnavailable(error.localizedDescription)
                }
            }
            guard Set(take.assets.map(\.role)) == DeferredPhotoProcessing.requiredCompositionRoles else {
                throw DeferredPhotoProcessingError.invalidJob("composition requires rear three roles")
            }
            let dataByRole = Dictionary(uniqueKeysWithValues: take.assets.compactMap { asset in
                dataByAssetID[asset.id].map { data in (asset.role, data) }
            })
            let assetIDsByRole = Dictionary(uniqueKeysWithValues: take.assets.map { ($0.role, $0.id) })

            if request.targetFOV == .telephoto,
               request.calibration.version != "baseline-v1" {
                let result = try TelephotoPanoramaExpansionCore(
                    context: usesSoftwareRenderer ? backgroundProcessingContext : processingContext
                ).process(
                    take: take,
                    dataByAssetID: dataByAssetID,
                    calibration: request.calibration,
                    outputFormat: outputFormat
                )
                guard result.isDerived, let asset = result.asset else {
                    throw DeferredPhotoProcessingError.compositionUnavailable(
                        result.fallbackReason ?? "telephoto_reference_only"
                    )
                }
                return (result.data, asset, [:])
            }

            if request.targetFOV == .ultraWide,
               request.calibration.version != "baseline-v1" {
                let result = try RearUltraWideDetailFusionCore(
                    context: usesSoftwareRenderer ? backgroundProcessingContext : processingContext
                ).process(
                    take: take,
                    dataByAssetID: dataByAssetID,
                    calibration: request.calibration,
                    outputFormat: outputFormat
                )
                guard result.isDerived, let asset = result.asset else {
                    throw DeferredPhotoProcessingError.compositionUnavailable(
                        result.fallbackReason ?? "ultrawide_reference_only"
                    )
                }
                return (result.data, asset, [:])
            }

            let processor = usesSoftwareRenderer
                ? backgroundCompositionProcessor
                : compositionProcessor
            let result = try processor.process(
                originalDataByRole: dataByRole,
                assetIDsByRole: assetIDsByRole,
                request: request,
                outputFormat: outputFormat
            )
            return (result.data, result.asset, [:])
        }
    }

#if SHOTGUIDE_RECORDING_ACCEPTANCE
    struct LongRunPhotoReadback: Sendable {
        let identifiers: [String]
        let originals: [String]
        let derivatives: [String]
        let capturedAt: Date
        let fullContractCompleted: Bool
        let unavailableCompositionReason: String?
    }

#endif

    static let requiredCompositionRoles: Set<MultiCameraRole> = [
        .backUltraWide,
        .backWide,
        .backTelephoto
    ]

    static let libraryStampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd_HHmmss_SSS"
        return formatter
    }()

}
