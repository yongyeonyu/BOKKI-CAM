import enum CameraCore.RecordingPhotoLibraryPolicy
import enum CameraCore.RecordingControlPhase
import enum CameraCore.RecordingCaptureActionPolicy
import enum CameraCore.AppScreenRecordingPolicy
import enum CameraCore.CaptureLUTPublicationPolicy
import enum CameraCore.RideHUDMapCameraPolicy
import enum CameraCore.RideHUDMapOrientation
@preconcurrency import AVFoundation
import struct CameraCore.PhotoQRCodePayload
import struct CameraCore.RecordingElapsedClock
import Observation
import AVKit
import os
import CoreVideo
import CameraHardwareKit
import CameraInteractionKit
import CameraMediaProcessing
import CameraPreviewKit
import CameraSessionRuntime
import SingleCameraModeRuntime
import StillModes
import enum CameraCore.CameraMode
import enum CameraCore.HorizonLockMode
import enum CameraCore.CameraPhysicalOrientation
import struct CameraCore.CaptureGeneration
import struct CameraCore.CaptureGraphPlan
import enum CameraCore.CaptureOutputStoragePolicy
import struct CameraCore.CaptureGraphSignature
import struct CameraCore.CaptureReadiness
import enum CameraCore.CaptureResourceReadiness
import enum CameraCore.MultiCameraRole
import struct CameraCore.CaptureClock
import struct CameraCore.MultiPhotoLUTConfiguration
import struct CameraCore.MultiPhotoCapturePlan
import struct CameraCore.MultiPhotoPreviewPlan
import struct CameraCore.MultiPhotoCaptureManifest
import struct CameraCore.MultiPhotoTake
import struct CameraCore.MultiPhotoPhaseTiming
import struct CameraCore.MultiPhotoDimensions
import struct CameraCore.MultiPhotoCalibrationProfile
import enum CameraCore.MultiPhotoCompositionFOV
import struct CameraCore.MultiPhotoCompositionRequest
import CameraModesKit
import CameraUI
import CameraContracts
import DeviceHealthKit
import MultiCameraModes
import Combine
import LUTKit
import VideoModes
@preconcurrency import CoreLocation
import CoreMotion
import CryptoKit
import class MultiPhotoModeRuntime.MultiPhotoCaptureService
import struct MultiPhotoModeRuntime.MultiPhotoFocusState
import struct MultiPhotoModeRuntime.MultiPhotoMemoryResult
import struct MultiPhotoModeRuntime.MultiPhotoProcessingProgress
import struct MultiPhotoModeRuntime.MultiPhotoStagedResult
import enum MultiPhotoModeRuntime.MultiPhotoProductionResultPolicy
import enum DualCameraEngine.DualEncoderTopology
import enum DualCameraEngine.VideoEncodingQualityFloor
import enum DualCameraEngine.VideoPerformancePolicy
import enum ImagePipeline.MultiPhotoOutputFormat
import ImageIO
import struct LUTKit.LUTLibrary
import Photos
import SensorEngine
import SwiftUI
import UIKit

// REFCTRL1112: methods of CameraCaptureController, moved out of CameraCaptureController.swift unchanged.

extension CameraCaptureController {
    func restoreMultiPhotoPreviewIfNeeded(generation: Int) async {
        guard isLifecycleActive,
              lifecycleGeneration == generation,
              settings.mode == .multiPhoto,
              !Task.isCancelled else { return }
        multiPhotoPreviewRestoresInFlight += 1
        defer { multiPhotoPreviewRestoresInFlight -= 1 }
        do {
            let plan = try await prepareCaptureGraph(
                for: settings,
                generation: generation
            )
            let service = multiPhotoCaptureService
            // MERGEPV1113: Merge runs wide + ultra-wide only.
            let roles = multiPhotoEffectiveRoles.previewRoles
            let requestedDimensions = multiPhotoRequestedPhotoDimensions
            let maximumPixelCount = multiPhotoMaximumPhotoPixelCount
            await applyMultiPhotoResolutionOverrides()
            service.depthMonitorEnabled = settings.depthMonitorEnabled
            let preparation = try await captureSessionCoordinator.start(
                generation: plan.generation
            ) { _ in
                try await service.preparePreview(
                    roles: roles,
                    previewCyclingEnabled: true,
                    requestedPhotoDimensions: requestedDimensions,
                    maximumPhotoPixelCount: maximumPixelCount
                )
            }
            try validateMultiPhotoCapture(generation: generation)
            multiPhotoPlan = preparation.capturePlan
            multiPhotoPreviewPlan = preparation.previewPlan
            multiPhotoPreviewGeneration &+= 1
            try await finishStartup(graph: .multiPhoto, plan: plan)
            CameraDiagnostics.shared.record("multi_photo_preview_restored")
        } catch is CancellationError {
            return
        } catch {
            hasActiveCaptureSession = false
            CameraDiagnostics.shared.record(error: error, event: "multi_photo_preview_restore_failed")
            publishError(error)
        }
    }

    func finishMultiPhotoProcessing(
        _ staged: MultiPhotoStagedResult,
        lutConfiguration: MultiPhotoLUTConfiguration,
        lutLibrary: LUTLibrary,
        outputFormat: MultiPhotoOutputFormat,
        compositionRequest: MultiPhotoCompositionRequest? = nil,
        saveToPhotos: Bool,
        outputStoragePolicy: CaptureOutputStoragePolicy,
        metadataSnapshot: CaptureMetadataSnapshot? = nil,
        requestedRoles: [MultiCameraRole]? = nil,
        existingStagingDirectory: URL? = nil,
        existingPhotoLibraryIdentifiers: [String: String] = [:],
        existingPhotoLibraryFailures: [String: String] = [:],
        processingIdentity: MultiPhotoProcessingIdentity
    ) async {
        // EDGE1101: the expiry handler must end the task itself, so it reads the identifier from a box.
        let backgroundTaskBox = MultiPhotoBackgroundTaskBox()
        let backgroundTask = UIApplication.shared.beginBackgroundTask(
            withName: "ShotGuide Multi Photo"
        ) {
            CameraDiagnostics.shared.record("multi_photo_background_time_expired", fields: [
                "take_id": staged.take.takeID
            ])
            backgroundTaskBox.end()
        }
        backgroundTaskBox.identifier = backgroundTask
        var stagingDirectory = existingStagingDirectory
        defer {
            if ownsMultiPhotoProcessing(processingIdentity) {
                countdown = nil
                multiPhotoProgress = nil
                isBusy = false
                activeMultiPhotoProcessingIdentity = nil
            }
            if multiPhotoProcessingTaskIdentity == processingIdentity {
                multiPhotoProcessingTask = nil
                multiPhotoProcessingTaskIdentity = nil
            }
            backgroundTaskBox.end()
        }

        do {
            if stagingDirectory == nil {
                stagingDirectory = try await persistMultiPhotoStaging(
                    staged,
                    lutConfiguration: lutConfiguration,
                    lutLibrary: lutLibrary,
                    outputFormat: outputFormat,
                    saveToPhotos: saveToPhotos,
                    outputStoragePolicy: outputStoragePolicy,
                    compositionRequest: compositionRequest,
                    metadataSnapshot: metadataSnapshot
                )
            }
            if ownsMultiPhotoProcessing(processingIdentity) {
                multiPhotoProgress = MultiPhotoWorkProgress(
                    stage: .processing,
                    completed: 0,
                    total: staged.take.assets.count
                )
            }
            let memoryResult = await multiPhotoCaptureService.processStagedOriginals(
                staged,
                lutConfiguration: lutConfiguration,
                lutLibrary: lutLibrary,
                outputFormat: outputFormat,
                compositionRequest: compositionRequest
            ) { [weak self] progress in
                Task { @MainActor [weak self] in
                    guard let self,
                          self.ownsMultiPhotoProcessing(processingIdentity) else { return }
                    self.multiPhotoProgress = MultiPhotoWorkProgress(
                        stage: .processing,
                        completed: progress.completed,
                        total: progress.total
                    )
                }
            }
            let assetCount = memoryResult.take.assets.count
            let compositionCount = memoryResult.manifest.compositionAssets?.count ?? 0
            if ownsMultiPhotoProcessing(processingIdentity) {
                multiPhotoProgress = MultiPhotoWorkProgress(
                    stage: .saving,
                    completed: 0,
                    total: assetCount + compositionCount
                )
            }
            let saveSummary = saveToPhotos
                ? await saveMultiPhotoToPhotoLibrary(
                    memoryResult,
                    existingIdentifiers: existingPhotoLibraryIdentifiers,
                    existingFailures: existingPhotoLibraryFailures,
                    checkpointDirectory: stagingDirectory,
                    outputStoragePolicy: .processedOnly,
                    compositionRequested: compositionRequest != nil,
                    metadataSnapshot: metadataSnapshot
                ) { [weak self] completed, total in
                    guard let self,
                          self.ownsMultiPhotoProcessing(processingIdentity) else { return }
                    self.multiPhotoProgress = MultiPhotoWorkProgress(
                        stage: .saving,
                        completed: completed,
                        total: total
                    )
                }
                : .empty
            var photoAssetRoleByID: [String: String] = [:]
            for asset in memoryResult.take.assets {
                photoAssetRoleByID[asset.id] = asset.role.rawValue
                if let derivedAsset = memoryResult.manifest.derivedAssets.first(
                    where: { $0.originalAssetID == asset.id }
                ) {
                    photoAssetRoleByID[derivedAsset.id] = asset.role.rawValue
                }
            }
            if let compositionAsset = memoryResult.manifest.compositionAssets?.first {
                photoAssetRoleByID[compositionAsset.id] = compositionAsset.referenceRole.rawValue
            }
            let photoAssetReadback = await readMultiPhotoPhotoLibraryAssets(
                identifiers: saveSummary.identifiers,
                rolesByAssetID: photoAssetRoleByID
            )
            let manifestURL = try persistMultiPhotoManifest(
                memoryResult,
                photoLibraryIdentifiers: saveSummary.identifiers,
                photoLibraryFailures: saveSummary.failures,
                outputStoragePolicy: outputStoragePolicy,
                metadataSnapshot: metadataSnapshot
            )
            if let stagingDirectory,
               !saveToPhotos || (saveSummary.failures.isEmpty
                    && saveSummary.identifiers.count == saveSummary.expectedCount) {
                try? FileManager.default.removeItem(at: stagingDirectory)
            }
            guard ownsMultiPhotoProcessing(processingIdentity) else { return }
            let thumbnails = makeMultiPhotoThumbnails(memoryResult)
            multiPhotoThumbnails = thumbnails
            multiPhotoPlan = memoryResult.take.plan
            multiPhotoAppliedPhotoDimensions = memoryResult.take.plan.resolution?.appliedByRole ?? [:]

            let compositionAsset = memoryResult.manifest.compositionAssets?.first
            let compositionData = compositionAsset.flatMap {
                memoryResult.dataByCompositionAssetID[$0.id]
            }
            let heroAsset = memoryResult.take.assets.first { $0.role == .backWide }
                ?? memoryResult.take.assets.first
            let heroDerivative = heroAsset.flatMap { asset in
                memoryResult.manifest.derivedAssets.first { $0.originalAssetID == asset.id }
            }
            let heroData = compositionData ?? heroDerivative.flatMap {
                memoryResult.dataByDerivedAssetID[$0.id]
            } ?? heroAsset.flatMap { memoryResult.dataByAssetID[$0.id] }
            let maximumHostDelta = memoryResult.take.assets
                .map { abs($0.hostTimestampDeltaNanoseconds) }
                .max() ?? 0
            let maximumPresentationDelta = memoryResult.take.assets
                .map { abs($0.presentationTimestampDeltaNanoseconds) }
                .max() ?? 0
            recentResult = CaptureResult(
                kind: .photo,
                data: heroData,
                fileURL: manifestURL,
                mode: .multiPhoto,
                capturedAt: metadataSnapshot?.capturedAt ?? Date(),
                metadata: [
                    "takeID": memoryResult.take.takeID,
                    "capturePlan": memoryResult.take.plan.kind.rawValue,
                    "captureStrategy": memoryResult.take.plan.strategy?.rawValue ?? "unspecified",
                    "capturePhaseCount": String(memoryResult.manifest.phaseTimings.count),
                    "isExactSimultaneous": String(memoryResult.take.plan.isExactSimultaneous),
                    "assetCount": String(memoryResult.take.assets.count),
                    "derivedAssetCount": String(memoryResult.manifest.derivedAssets.count),
                    "compositionAssetCount": String(memoryResult.manifest.compositionAssets?.count ?? 0),
                    "compositionFOV": compositionAsset?.targetFOV.rawValue ?? "none",
                    "compositionAssetID": compositionAsset?.id ?? "none",
                    "derivativeErrorCount": String(memoryResult.manifest.errors.count),
                    "outputStoragePolicy": outputStoragePolicy.rawValue,
                    "maximumHostDeltaNanoseconds": String(maximumHostDelta),
                    "maximumPresentationDeltaNanoseconds": String(maximumPresentationDelta),
                    "photoLibraryFailureCount": String(saveSummary.failures.count),
                    "manifestURL": manifestURL.path,
                    "guideComposited": "false"
                ],
                savedToPhotos: saveSummary.failures.isEmpty
                    && saveSummary.identifiers.count == saveSummary.expectedCount
            )
            recentThumbnail = compositionData.flatMap { makeCaptureThumbnail($0) }
                ?? thumbnails[.backWide]
                ?? thumbnails.values.first
            photoLibrarySync.refresh()
            let stagedRoles = staged.take.assets.map(\.role)
            let selectedRoles = requestedRoles ?? staged.take.plan.phases
                .flatMap(\.roles)
                .reduce(into: [MultiCameraRole]()) { roles, role in
                    if !roles.contains(role) { roles.append(role) }
                }
            let orientationReadback = memoryResult.take.assets.map { asset in
                guard let orientation = asset.orientationResolution else {
                    return "\(asset.role.rawValue):missing"
                }
                return [
                    asset.role.rawValue,
                    String(Int(orientation.previewRotationDegrees.rounded())),
                    String(Int(orientation.captureRotationDegrees.rounded())),
                    orientation.mirror ? "1" : "0",
                    orientation.physicalOrientation.rawValue,
                    String(orientation.orientationEpoch)
                ].joined(separator: ":")
            }.joined(separator: ",")
            multiPhotoCaptureReadbackValue = [
                "state=completed",
                "selected=\(selectedRoles.map(\.rawValue).joined(separator: ","))",
                "staged=\(stagedRoles.map(\.rawValue).joined(separator: ","))",
                "saved=\(memoryResult.take.assets.map(\.role.rawValue).joined(separator: ","))",
                "savedCount=\(memoryResult.take.assets.count)",
                "orientations=\(orientationReadback)",
                "composition=\(compositionAsset?.id ?? "none")",
                "photos=\(saveSummary.identifiers.count)",
                "expectedPhotos=\(saveSummary.expectedCount)",
                "photoAssets=\(photoAssetReadback)",
                "failures=\(saveSummary.failures.count)"
            ].joined(separator: ";")
            CameraDiagnostics.shared.record("multi_photo_capture_completed", fields: [
                "take_id": memoryResult.take.takeID,
                "plan": memoryResult.take.plan.kind.rawValue,
                "strategy": memoryResult.take.plan.strategy?.rawValue ?? "unspecified",
                "phase_count": String(memoryResult.manifest.phaseTimings.count),
                "exact_simultaneous": String(memoryResult.take.plan.isExactSimultaneous),
                "asset_count": String(memoryResult.take.assets.count),
                "selected_roles": selectedRoles.map(\.rawValue).joined(separator: ","),
                "saved_roles": memoryResult.take.assets.map(\.role.rawValue).joined(separator: ","),
                "saved_count": String(memoryResult.take.assets.count),
                "orientations": orientationReadback,
                "composition_asset_id": compositionAsset?.id ?? "none",
                "composition_fov": compositionAsset?.targetFOV.rawValue ?? "none",
                "photo_library_saved_count": String(saveSummary.identifiers.count),
                "photo_library_expected_count": String(saveSummary.expectedCount),
                "output_storage_policy": outputStoragePolicy.rawValue,
                "derived_asset_count": String(memoryResult.manifest.derivedAssets.count),
                "derivative_error_count": String(memoryResult.manifest.errors.count),
                "maximum_host_delta_nanoseconds": String(maximumHostDelta),
                "maximum_presentation_delta_nanoseconds": String(maximumPresentationDelta),
                "photo_library_failure_count": String(saveSummary.failures.count)
            ])
        } catch is CancellationError {
            if ownsMultiPhotoProcessing(processingIdentity) {
                multiPhotoCaptureReadbackValue = "state=cancelled"
                CameraDiagnostics.shared.record("multi_photo_processing_cancelled", fields: [
                    "take_id": staged.take.takeID
                ])
            }
        } catch {
            if ownsMultiPhotoProcessing(processingIdentity) {
                multiPhotoCaptureReadbackValue = "state=failed"
                CameraDiagnostics.shared.record(error: error, event: "multi_photo_processing_failed")
                publishError(error)
            }
        }
    }

    func persistMultiPhotoStaging(
        _ staged: MultiPhotoStagedResult,
        lutConfiguration: MultiPhotoLUTConfiguration,
        lutLibrary: LUTLibrary,
        outputFormat: MultiPhotoOutputFormat,
        saveToPhotos: Bool,
        outputStoragePolicy: CaptureOutputStoragePolicy,
        compositionRequest: MultiPhotoCompositionRequest?,
        metadataSnapshot: CaptureMetadataSnapshot?
    ) async throws -> URL {
        try await Task.detached(priority: .utility) {
            let root = try FileManager.default.url(
                for: .applicationSupportDirectory,
                in: .userDomainMask,
                appropriateFor: nil,
                create: true
            )
            let directory = root
                .appendingPathComponent("ShotGuide", isDirectory: true)
                .appendingPathComponent("MultiPhoto", isDirectory: true)
                .appendingPathComponent("Pending", isDirectory: true)
                .appendingPathComponent(staged.take.takeID, isDirectory: true)
            try FileManager.default.createDirectory(
                at: directory,
                withIntermediateDirectories: true
            )
            var assetFiles: [String: String] = [:]
            for asset in staged.take.assets {
                guard let data = staged.dataByAssetID[asset.id] else {
                    throw CaptureError.saveFailed("There is no multi-photo original data.")
                }
                let filename = asset.role.rawValue + ".photo"
                try data.write(
                    to: directory.appendingPathComponent(filename),
                    options: .atomic
                )
                assetFiles[asset.id] = filename
            }
            if let identifier = lutConfiguration.identifier,
               lutConfiguration.intensity > 0,
               let cube = lutLibrary.lut(for: identifier) {
                try JSONEncoder().encode(cube).write(
                    to: directory.appendingPathComponent("lut-snapshot.json"),
                    options: .atomic
                )
            }
            let journal = StoredMultiPhotoStagingManifest(
                take: staged.take,
                phaseTimings: staged.phaseTimings,
                assetFiles: assetFiles,
                lutConfiguration: lutConfiguration,
                outputFormat: outputFormat,
                saveToPhotos: saveToPhotos,
                outputStoragePolicy: outputStoragePolicy,
                compositionRequest: compositionRequest,
                photoLibraryIdentifiers: [:],
                photoLibraryFailures: [:],
                capturedAt: metadataSnapshot?.capturedAt ?? Date(),
                metadataSnapshot: metadataSnapshot
            )
            try CameraPrivacySanitizer.sanitizedJSONData(
                journal,
                dateEncodingStrategy: .iso8601
            ).write(
                to: directory.appendingPathComponent("staging.json"),
                options: .atomic
            )
            return directory
        }.value
    }

    func checkpointMultiPhotoStaging(
        at directory: URL,
        photoLibraryIdentifiers: [String: String],
        photoLibraryFailures: [String: String]
    ) async throws {
        try await Task.detached(priority: .utility) {
            let journalURL = directory.appendingPathComponent("staging.json")
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let current = try decoder.decode(
                StoredMultiPhotoStagingManifest.self,
                from: Data(contentsOf: journalURL)
            )
            let updated = current.updatingPhotoLibraryState(
                identifiers: photoLibraryIdentifiers,
                failures: photoLibraryFailures
            )
            try CameraPrivacySanitizer.sanitizedJSONData(
                updated,
                dateEncodingStrategy: .iso8601
            ).write(to: journalURL, options: .atomic)
        }.value
    }

    func resumePendingMultiPhotoProcessingIfNeeded() async {
        guard multiPhotoProcessingTask == nil else { return }
        _ = await CaptureProcessingQueue.shared.runPending(mode: .priorityRecovery)
        CaptureIdleScheduler.schedule()
    }

    /// MPMEM1123: returns the task so a 4 GB phone's Multi Photo shutter can wait for it.
    @discardableResult
    func schedulePriorityPhotoProcessing(takeID: String) -> Task<Void, Never> {
        let pending = recentResult?.metadata["processingJobID"] == takeID ? recentResult : nil
        let taskID = UUID()
        let task = Task(priority: .userInitiated) { [weak self] in
            defer {
                self?.priorityProcessingTasks.removeValue(forKey: taskID)
                CaptureIdleScheduler.schedule()
            }
            do {
                try await Self.requestPhotoLibrarySaveAuthorization()
                let originalSaved: @MainActor @Sendable ([String]) -> Void = { [weak self] originalIDs in

                    if let self, let pending, !originalIDs.isEmpty,
                       self.recentResult?.metadata["processingJobID"] == takeID {
                        let original = CaptureResult(kind: .photo, data: pending.data, mode: pending.mode,
                            capturedAt: pending.capturedAt, metadata: pending.metadata.merging([
                                "processingState": "originals_saved", "originalSavedToPhotos": "true",
                                "originalPhotoLibraryIdentifiers": originalIDs.joined(separator: ";")
                            ]) { _, new in new }, savedToPhotos: true)
                        self.recentResult = original
                        self.photoLibrarySync.refresh()
                        self.updateCaptureReliabilityReadback(for: original)
                    }
                }
                let processing = DeferredPhotoProcessing.shared
                let originalIDs: [String], identifiers: [String]
                if let result = try await processing.processNewLookIfEligible(takeID: takeID, originalSaved: originalSaved) {
                    originalIDs = result.originals
                    identifiers = result.outputs
                } else {
                    originalIDs = try await processing.saveOriginals(takeID: takeID)
                    originalSaved(originalIDs)
                    identifiers = try await processing.processPriority(takeID: takeID)
                }

                guard let self else { return }
                photoLibrarySync.refresh()
                guard let pending, recentResult?.metadata["processingJobID"] == takeID else { return }
                // RVWAP1015A: priority processing can finish local composition
                // inputs before there is a final Photos asset. Do not report saved.
                if identifiers.isEmpty {
                    recentResult = CaptureResult(
                        kind: .photo, data: pending.data, mode: pending.mode,
                        capturedAt: pending.capturedAt,
                        metadata: pending.metadata.merging([
                            "processingState": "waiting_for_composition",
                            "photoLibraryIdentifiers": ""
                        ]) { _, new in new }, savedToPhotos: false
                    )
                    if pending.mode == .multiPhoto {
                        multiPhotoCaptureReadbackValue = "state=waiting_for_composition;take_id=\(takeID)"
                    }
                    return
                }
                if pending.mode == .multiPhoto {
                    let reliabilityProbe = LaunchArguments.has(.uiTestMultiPhotoReliability)
                    let exportPhotosProbe = LaunchArguments.has(.uiTestMultiPhotoHorizonPhotosExport)
                    guard recentResult?.metadata["processingJobID"] == takeID,
                          multiPhotoCaptureReadbackValue.contains("take_id=" + takeID) else { return }
                    if !reliabilityProbe {
                        multiPhotoCaptureReadbackValue = "state=saved;take_id=\(takeID)"
                    } else {
                        guard let roles = pending.metadata["photoRoleOrder"]?.split(separator: ",").map({ String($0) }) else {
                            multiPhotoCaptureReadbackValue = Self.multiPhotoReadbackFailure(
                                takeID: takeID,
                                roles: [],
                                photoCount: identifiers.count,
                                originalCount: originalIDs.count,
                                horizonRoll: pending.metadata["horizonRollRadians"] ?? "unavailable"
                            )
                            return
                        }
                    guard roles.count == identifiers.count else {
                        guard recentResult?.metadata["processingJobID"] == takeID,
                              multiPhotoCaptureReadbackValue.contains("take_id=" + takeID) else { return }
                        multiPhotoCaptureReadbackValue = [
                            "state=failed",
                            "take_id=\(takeID)",
                            "selected=\(roles.joined(separator: ","))",
                            "staged=\(roles.joined(separator: ","))",
                            "saved=",
                            "savedCount=0",
                            "photos=\(identifiers.count)",
                            "expectedPhotos=\(roles.count)",
                            "photoAssets=",
                            "horizonRollRadians=\(pending.metadata["horizonRollRadians"] ?? "unavailable")",
                            "failures=1"
                        ].joined(separator: ";")
                        return
                    }
                    let expectedRoles = pending.metadata["photoRoleOrder"] ?? ""
                    guard recentResult?.metadata["processingJobID"] == takeID,
                          multiPhotoCaptureReadbackValue.contains("take_id=" + takeID) else { return }
                    let actualRoles = roles.joined(separator: ",")
                        guard !exportPhotosProbe || roles.count == originalIDs.count else {
                            multiPhotoCaptureReadbackValue = Self.multiPhotoReadbackFailure(
                                takeID: takeID,
                                roles: roles,
                                photoCount: identifiers.count,
                                originalCount: originalIDs.count,
                                horizonRoll: pending.metadata["horizonRollRadians"] ?? "unavailable"
                            )
                            return
                        }
                        let originalRoleIdentifiers = Dictionary(uniqueKeysWithValues: zip(roles, originalIDs))
                        let correctedRoleIdentifiers = Dictionary(uniqueKeysWithValues: zip(roles, identifiers))
                        let rolesByAssetID = Dictionary(uniqueKeysWithValues: roles.map { ($0, $0) })
                        do {
                            let photoAssetReadback = await readMultiPhotoPhotoLibraryAssets(
                                identifiers: correctedRoleIdentifiers,
                                rolesByAssetID: rolesByAssetID
                            )
                            try Self.validateMultiPhotoAssetReadback(
                                photoAssetReadback,
                                expectedRoles: roles
                            )
                            let artifactRelativePath: String?
                            if exportPhotosProbe {
                                artifactRelativePath = try await exportMultiPhotoPhotoResources(
                                    takeID: takeID,
                                    originalIdentifiers: originalRoleIdentifiers,
                                    correctedIdentifiers: correctedRoleIdentifiers
                                )
                            } else {
                                artifactRelativePath = nil
                            }
                            guard recentResult?.metadata["processingJobID"] == takeID,
                                  multiPhotoCaptureReadbackValue.contains("take_id=" + takeID) else { return }
                            var readbackFields = [
                                "state=saved",
                                "take_id=\(takeID)",
                                "selected=\(expectedRoles)",
                                "staged=\(expectedRoles)",
                                "saved=\(actualRoles)",
                                "savedCount=\(identifiers.count)",
                                "photos=\(identifiers.count)",
                                "expectedPhotos=\(roles.count)",
                                "photoAssets=\(photoAssetReadback)",
                                "horizonRollRadians=\(pending.metadata["horizonRollRadians"] ?? "unavailable")",
                                "failures=0"
                            ]
                            if let artifactRelativePath {
                                readbackFields.append("artifactPath=\(artifactRelativePath)")
                                readbackFields.append("artifactManifest=\(artifactRelativePath)/manifest.json")
                            }
                            multiPhotoCaptureReadbackValue = readbackFields.joined(separator: ";")
                        } catch {
                            CameraDiagnostics.shared.record(error: error, event: "multi_photo_probe_readback_failed", fields: [
                                "take_id": takeID,
                                "roles": expectedRoles
                            ])
                            multiPhotoCaptureReadbackValue = Self.multiPhotoReadbackFailure(
                                takeID: takeID,
                                roles: roles,
                                photoCount: identifiers.count,
                                originalCount: originalIDs.count,
                                horizonRoll: pending.metadata["horizonRollRadians"] ?? "unavailable"
                            )
                        }
                    }
                }
                // SPEED11130 S4: the album button gets a thumbnail-sized image (the 320 px of `makeCaptureThumbnail`)
                // instead of the whole 12-48 MP file. The file itself is read only for a reliability readback,
                // which reports its size; the album reads the saved asset on its own (RELFIX1126).
                var data: Data?
                var thumbnail: UIImage?
                if let identifier = identifiers.first,
                   let asset = PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil).firstObject {
                    let options = PHImageRequestOptions()
                    options.version = .current
                    options.deliveryMode = .highQualityFormat
                    options.resizeMode = .exact
                    thumbnail = await withCheckedContinuation { continuation in
                        // REVIEW1130: resume once. `.highQualityFormat` calls back once, but a degraded image
                        // followed by the final one would otherwise resume the continuation twice (a crash).
                        let resumed = OSAllocatedUnfairLock(initialState: false)
                        PHImageManager.default().requestImage(
                            for: asset, targetSize: CGSize(width: 320, height: 320),
                            contentMode: .aspectFit, options: options
                        ) { image, info in
                            if (info?[PHImageResultIsDegradedKey] as? Bool) == true, image != nil { return }
                            let first = resumed.withLock { done -> Bool in
                                defer { done = true }
                                return !done
                            }
                            if first { continuation.resume(returning: image) }
                        }
                    }
                    if captureReliabilityReadbackRequested {
                        data = await withCheckedContinuation { continuation in
                            PHImageManager.default().requestImageDataAndOrientation(for: asset, options: options) {
                                data, _, _, _ in continuation.resume(returning: data)
                            }
                        }
                    }
                }
                guard recentResult?.metadata["processingJobID"] == takeID else { return }
                let result = CaptureResult(
                    kind: .photo, data: data, mode: pending.mode, capturedAt: pending.capturedAt,
                    metadata: (recentResult?.metadata ?? pending.metadata).merging([
                        "processingState": "complete",
                        "photoLibraryIdentifiers": identifiers.joined(separator: ";")
                    ]) { _, new in new }, savedToPhotos: true
                )
                recentResult = result
                if let thumbnail { recentThumbnail = thumbnail }

                updateCaptureReliabilityReadback(for: result)
            } catch {
                guard !Task.isCancelled else { return }
                CameraDiagnostics.shared.record(error: error, event: "priority_photo_processing_failed")
                if let self, let pending,
                   pending.mode == .multiPhoto,
                   self.recentResult?.metadata["processingJobID"] == takeID,
                   self.multiPhotoCaptureReadbackValue.contains("take_id=" + takeID) {
                    if LaunchArguments.has(.uiTestMultiPhotoReliability) {
                        let roles = pending.metadata["photoRoleOrder"] ?? ""
                        self.multiPhotoCaptureReadbackValue = Self.multiPhotoReadbackFailure(
                            takeID: takeID,
                            roles: roles.split(separator: ",").map { String($0) },
                            photoCount: 0,
                            originalCount: 0,
                            horizonRoll: pending.metadata["horizonRollRadians"] ?? "unavailable"
                        )
                    } else {
                        self.multiPhotoCaptureReadbackValue = "state=failed;take_id=\(takeID)"
                    }
                }
                self?.publishError(error)
            }
        }
        priorityProcessingTasks[taskID] = task
        return task
    }

    // RECSP1015A: decoding an album cover must not hold the capture graph lease.
    func scheduleRecentVideoThumbnail(for result: CaptureResult) {
        recentVideoThumbnailTask?.cancel()
        recentVideoThumbnailTask = nil
        guard let url = result.fileURL else { return }
        let capturedAt = result.capturedAt
        recentVideoThumbnailTask = Task(priority: .utility) { [weak self] in
            // Let an immediately queued next take win before starting a decoder.
            do { try await Task.sleep(for: .milliseconds(150)) }
            catch { return }
            guard !Task.isCancelled, self?.isLifecycleActive == true,
                  self?.isBusy == false, self?.isRecording == false,
                  self?.recentResult?.capturedAt == capturedAt,
                  self?.recentResult?.fileURL == url else { return }
            let image = await Self.videoThumbnail(at: url)
            guard !Task.isCancelled, let self,
                  isLifecycleActive,
                  recentResult?.capturedAt == capturedAt,
                  recentResult?.fileURL == url, let image else { return }
            recentThumbnail = image
        }
    }

    /// FINISH1105 (user): ask about a saved take's finish. A measurement never sees the question.
    func askToFinishPendingTake() {
        guard !isRecording, takeFinishPrompt == nil, !isFinishingTake else { return }
        Task { [weak self] in
            guard let id = await DeferredCaptureProcessing.shared.nextTakeAwaitingFinish(),
                  let self, !isRecording, takeFinishPrompt == nil, !isFinishingTake else { return }
            takeFinishPrompt = id
            if LaunchArguments.hasAnyUITestArgument {
                if LaunchArguments.value(after: .uiTestFinishChoice) == "finish" { finishTakeNow() } else { keepOriginalsOnly() }
            }
        }
    }

    func keepOriginalsOnly() {
        guard let id = takeFinishPrompt else { return }
        takeFinishPrompt = nil
        Task { [weak self] in
            await DeferredCaptureProcessing.shared.declineFinish(jobID: id)
            self?.askToFinishPendingTake()
        }
    }

    func finishTakeNow() {
        guard let id = takeFinishPrompt else { return }
        takeFinishPrompt = nil
        isFinishingTake = true
        takeFinishProgress = nil
        // The user chose full resources for the encode. A measurement run that answered for the user keeps running.
        let probe = performanceTask
        performanceTask = nil
        stop()
        performanceTask = probe
        let queueID = "video:" + id.uuidString
        let progress = Task { [weak self] in
            while !Task.isCancelled {
                let item = await DeferredCaptureProcessing.shared.queueSnapshot().first { $0.id == queueID }
                self?.takeFinishProgress = item?.progressFraction
                try? await Task.sleep(for: .seconds(1))
            }
        }
        Task { [weak self] in
            var failure: Error?
            do {
                await DeferredCaptureProcessing.shared.approveFinish(jobID: id)
                try await CaptureProcessingQueue.shared.start(queueID)
            } catch { failure = error }
            progress.cancel()
            guard let self else { return }
            CameraDiagnostics.shared.record("take_finish_ended", fields: [
                "job_id": id.uuidString, "failure": failure?.localizedDescription ?? "none"])
            isFinishingTake = false
            takeFinishProgress = nil
            if failure != nil { lastError = "The video could not be finished. Its originals are in Photos." }
            start()
        }
    }

    func schedulePriorityVideoProcessing(jobID: UUID) {
        let pending = recentResult
        let taskID = UUID()
        priorityProcessingTasks[taskID] = Task(priority: .userInitiated) { [weak self] in
            defer {
                self?.priorityProcessingTasks.removeValue(forKey: taskID)
                CaptureIdleScheduler.schedule()
            }
            do {
                try await Self.requestPhotoLibrarySaveAuthorization()
                let processed = try await DeferredCaptureProcessing.shared.processPriority(jobID: jobID) {
                    @MainActor [weak self] identifiers in
                    guard let self, let pending, !identifiers.isEmpty,
                          recentResult?.metadata["processingJobID"] == jobID.uuidString else { return }
                    let result = CaptureResult(
                        kind: .video, fileURL: pending.fileURL, pairedVideoURL: pending.pairedVideoURL,
                        mode: pending.mode, capturedAt: pending.capturedAt,
                        metadata: pending.metadata.merging([
                            "processingState": "originals_saved",
                            "originalSavedToPhotos": "true",
                            "originalPhotoLibraryIdentifiers": identifiers.joined(separator: ";")
                        ]) { _, new in new }, savedToPhotos: true
                    )
                    recentResult = result
                    photoLibrarySync.refresh()
                    updateCaptureReliabilityReadback(for: result)
                    CameraPerformanceProbe.shared.videoOriginalsCompleted(jobID, identifiers: identifiers)
                }
                let urls = processed.urls
                guard let self else { return }
                photoLibrarySync.refresh()
                askToFinishPendingTake()
                guard let pending, let url = urls.first,
                      recentResult?.metadata["processingJobID"] == jobID.uuidString else { return }
                let thumbnail = await Self.videoThumbnail(at: url)
                guard recentResult?.metadata["processingJobID"] == jobID.uuidString else { return }
                let result = CaptureResult(
                    kind: .video, fileURL: url, pairedVideoURL: urls.dropFirst().first,
                    mode: pending.mode, capturedAt: pending.capturedAt,
                    metadata: (recentResult?.metadata ?? pending.metadata).merging([
                        "processingState": processed.photoLibraryIdentifiers.isEmpty ? "waiting_for_composition"
                            : (pending.mode == .creator || pending.metadata["compositionRequested"] == "true" ? "completed" : "sensors_saved"),
                        "photoLibraryVideoIdentifiers": processed.photoLibraryIdentifiers.joined(separator: ";"),
                        "backVideoURL": pending.mode == .creator || pending.metadata["compositionRequested"] == "true" ? (pending.metadata["backVideoURL"] ?? "") : url.path,
                        "frontVideoURL": pending.mode == .creator || pending.metadata["compositionRequested"] == "true" ? (pending.metadata["frontVideoURL"] ?? "") : (urls.dropFirst().first?.path ?? "")
                    ]) { _, new in new }, savedToPhotos: !processed.photoLibraryIdentifiers.isEmpty
                )
                recentResult = result
                recentThumbnail = thumbnail
                updateCaptureReliabilityReadback(for: result)
            } catch DeferredCaptureProcessing.ProcessingError.resourceConstrained {
                guard !Task.isCancelled, let self else { return }
                CameraDiagnostics.shared.record(
                    error: DeferredCaptureProcessing.ProcessingError.resourceConstrained,
                    event: "priority_video_processing_deferred"
                )
                guard let current = recentResult,
                      current.metadata["processingJobID"] == jobID.uuidString else { return }
                let result = CaptureResult(
                    kind: .video, fileURL: current.fileURL, pairedVideoURL: current.pairedVideoURL,
                    mode: current.mode, capturedAt: current.capturedAt,
                    metadata: current.metadata.merging([
                        "processingState": "waiting_for_resources"
                    ]) { _, new in new }, savedToPhotos: current.savedToPhotos
                )
                recentResult = result
                updateCaptureReliabilityReadback(for: result)
            } catch {
                guard !Task.isCancelled, let self else { return }
                CameraDiagnostics.shared.record(error: error, event: "priority_video_processing_failed")
                if let current = recentResult,
                   current.metadata["processingJobID"] == jobID.uuidString {
                    let nsError = error as NSError
                    let result = CaptureResult(
                        kind: .video,
                        fileURL: current.fileURL,
                        pairedVideoURL: current.pairedVideoURL,
                        mode: current.mode,
                        capturedAt: current.capturedAt,
                        metadata: current.metadata.merging([
                            "processingState": "failed",
                            "processingErrorDomain": nsError.domain,
                            "processingErrorCode": String(nsError.code)
                        ]) { _, new in new },
                        savedToPhotos: current.savedToPhotos
                    )
                    recentResult = result
                    updateCaptureReliabilityReadback(for: result)
                }
                publishError(error)
            }
        }
    }

    func cancelPriorityProcessing() {
        for task in priorityProcessingTasks.values { task.cancel() }
    }

    static func requestPhotoLibrarySaveAuthorization() async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        guard status == .authorized || status == .limited else {
            throw CaptureError.saveFailed("Photos permission is required. The captured originals are kept safely in the app.")
        }
    }

    func validateMultiPhotoCapture(generation: Int) throws {
        try Task.checkCancellation()
        guard isLifecycleActive,
              lifecycleGeneration == generation,
              settings.mode == .multiPhoto else {
            throw CancellationError()
        }
    }

    func toggleRecordingPause() {
        // RELQA1121: an independent-lens Dual Aspect take records outside `captureService`; pausing it threw
        // "not recording" and showed an error for every tap (also from the Watch remote).
        guard isRecording, !isBusy, !settings.usesMultiCamSession, settings.mode != .timeLapse,
              !dualAspectIndependentGraphActive, !recordingPauseChangeInFlight else { return }
        recordingPauseChangeInFlight = true
        Task { [weak self] in
            guard let self else { return }
            defer { recordingPauseChangeInFlight = false }
            do {
                if isRecordingPaused {
                    try await captureService.resumeRecording()
                    isRecordingPaused = false
                    // UXOPT03: 재개는 누적을 이어간다(00:00으로 돌아가지 않는다).
                    recordingElapsedClock.resume(at: ProcessInfo.processInfo.systemUptime)
                    startRecordingTimer()
                    // RELREVIEW1123: off the main thread, like the start (AIRSTALL1108: Bluetooth route changes stall these calls).
                    if AirPodsTrackRecorder.shared.isActive {
                        try await Task.detached(priority: .userInitiated) { try AirPodsTrackRecorder.shared.resume() }.value
                    }
                } else {
                    try await captureService.pauseRecording()
                    isRecordingPaused = true
                    // UXOPT03: 정지 구간은 누적에서 제외한다.
                    recordingElapsedClock.pause(at: ProcessInfo.processInfo.systemUptime)
                    stopRecordingTimer()
                    if AirPodsTrackRecorder.shared.isActive {
                        try await Task.detached(priority: .userInitiated) { try AirPodsTrackRecorder.shared.pause() }.value
                    }
                }
            } catch {
                publishError(error)
            }
        }
    }

    func capturePhotoDuringRecording() {
        guard settings.mode.supportsPhotoDuringRecording else {
            publishError(CaptureError.unsupported("Photos during recording are not supported in the current mode."))
            return
        }
        guard isRecording, !isBusy, !photoDuringRecordingInFlight else { return }
        photoDuringRecordingInFlight = true
        let colorEffect = currentLUTSelectionSnapshot(allowsCreativeEffect: settings.photoCodec != .raw)
        let regionalLUT = activeRegionalLUT
        let mode = settings.mode
        let codec = settings.photoCodec
        let saveToPhotos = settings.saveToPhotos
        let originalPublicationIntent = colorEffect.originalPublicationIntent(
            hasProcessing: regionalLUT?.hasEffect == true, storagePolicy: settings.outputStoragePolicy)
        let storagePolicy: CaptureOutputStoragePolicy = originalPublicationIntent == false ? .processedOnly : settings.outputStoragePolicy
        Task { [weak self] in
            guard let self else { return }
            defer { photoDuringRecordingInFlight = false }
            do {
                let metadataSnapshot = captureMetadataSnapshot(
                    mediaFields: ["captureType": "photoDuringRecording"]
                )
                // TFIX1026A: a still taken mid-recording is a still. The recording
                // session was configured with this same answer when the take
                // started, so a LUT selected before the take is already safe; this
                // keeps the state honest if the effect set changed mid-take, which
                // cannot rebuild the session without interrupting the video.
                let bakesEffects = photoBakesEffects(
                    lut: colorEffect.item,
                    hasProcessing: regionalLUT?.hasEffect == true,
                    softwareApertureFNumber: activeSoftwareApertureFNumber,
                    portraitRenderingRequired: false,
                    settings: settings
                )
                let native = try await captureService.capturePhotoWhileRecording(
                    // PAIDQA1120: the take runs with the service's saveToPhotos off (the video is saved
                    // by the queue), so nil here left a still without a look out of Photos.
                    saveToPhotos: colorEffect.item == nil ? saveToPhotos : false,
                    metadataSnapshot: metadataSnapshot,
                    bakesEffects: bakesEffects
                )
                if bakesEffects, native.metadata["resourceType"] == "photoProxy" {
                    // The session could not be rebuilt mid-take, so the switch may
                    // not have taken. Leave a trail: this still is a proxy and the
                    // LUT below would be discarded by Photos.
                    CameraDiagnostics.shared.record("photo_proxy_during_recording_with_baked_effects", fields: [
                        "mode": mode.rawValue,
                        "codec": codec.rawValue,
                        "has_lut": String(colorEffect.item != nil),
                        "regional_lut": String(regionalLUT?.hasEffect == true)
                    ])
                }
                guard let item = colorEffect.item else {
                    recentResult = native
                    if let data = native.data { recentThumbnail = makeCaptureThumbnail(data) }
                    photoLibrarySync.refresh()
                    return
                }
                if saveToPhotos {
                    let takeID: String
                    do {
                        takeID = try await DeferredPhotoProcessing.shared.enqueueSinglePhoto(
                            nativeResult: native, lutCube: item.cube,
                            intensity: colorEffect.intensity, codec: codec,
                            backgroundOnly: regionalLUT != nil,
                            metadataSnapshot: metadataSnapshot,
                            regionalLUT: regionalLUT, storagePolicy: storagePolicy,
                            publishOriginalToPhotos: originalPublicationIntent
                        )
                    } catch {
                        // PHOTOLOSS1118: captured unsaved for the job; with no job, Photos gets the native still.
                        recentResult = await rescueUnqueuedPhoto(native, metadataSnapshot: metadataSnapshot,
                                                                 saveToPhotos: true)
                        throw error
                    }
                    recentResult = CaptureResult(
                        kind: .photo, mode: mode, capturedAt: native.capturedAt,
                        metadata: native.metadata.merging([
                            "processingState": "processing_lut",
                            "processingJobID": takeID
                        ]) { _, new in new }, savedToPhotos: false
                    )
                    schedulePriorityPhotoProcessing(takeID: takeID)
                } else if let data = native.photoPayload?.imageData ?? native.data {
                    let output = try await Task.detached(priority: .userInitiated) {
                        if regionalLUT != nil {
                            let pixelFormat = native.metadata["depthDataPixelFormat"].flatMap(UInt32.init)
                            let disparityFormats: Set<OSType> = [
                                kCVPixelFormatType_DisparityFloat16, kCVPixelFormatType_DisparityFloat32
                            ]
                            return try CinematicBackgroundLUTRenderer.apply(
                                item, intensity: colorEffect.intensity, to: data,
                                depthData: native.photoPayload?.depthData,
                                depthIsDisparity: pixelFormat.map(disparityFormats.contains) ?? false,
                                portraitEffectsMatte: native.photoPayload?.portraitEffectsMatte,
                                codec: codec, regionalLUT: regionalLUT
                            ).data
                        }
                        return try CameraLUTRenderer.apply(
                            item, intensity: colorEffect.intensity, to: data, codec: codec
                        )
                    }.value
                    recentResult = try await captureService.saveProcessedPhoto(
                        output, mode: mode,
                        metadata: native.metadata.merging([
                            "lutIdentifier": regionalLUT?.metadataIdentifier ?? item.id,
                            "lutIntensity": String(colorEffect.intensity),
                            "lutScope": regionalLUT != nil ? "regions" : "full_frame"
                        ]) { _, new in new },
                        saveToPhotos: false, codec: codec, metadataSnapshot: metadataSnapshot
                    )
                    recentThumbnail = makeCaptureThumbnail(output)
                } else {
                    throw CaptureError.captureFailed("There is no photo original from the recording.")
                }
            } catch {
                publishError(error)
            }
        }
    }

    func captureBurst(count: Int = 10) {
        guard accessState == .ready,
              settings.mode.isPhotoMode,
              settings.mode != .multiPhoto,
              !isBusy else { return }
        invalidateCaptureTask()
        let captureGeneration = captureTaskCoordinator.generation
        captureTaskCoordinator.install(Task { [weak self] in
            guard let self else { return }
            guard captureTaskCoordinator.generation == captureGeneration else { return }
            isBusy = true
            defer {
                if captureTaskCoordinator.finish(if: captureGeneration) {
                    isBusy = false
                    // PHOTO48FIRST1126: a burst answers for its own frames; put the shutter's answer back.
                    syncPhotoBakesEffects()
                }
            }
            do {
                let captureSettings = settings
                // TFIX1026B: a burst frame is a still, so it owes the same grading
                // as the shutter. Burst used to save the native frames untouched,
                // so a selected LUT silently did nothing here — the same "the LUT
                // was skipped" report as the 24MP path, with a different cause.
                let colorEffectSnapshot = currentLUTSelectionSnapshot(
                    allowsCreativeEffect: captureSettings.photoCodec != .raw
                )
                let regionalLUTSnapshot = activeRegionalLUT
                // GLOW1114: a burst frame is a still, so it gets the Light effect like the shutter's.
                let lightEffectSnapshot = activePhotoLightEffect(codec: captureSettings.photoCodec)
                let softwareApertureFNumber = activeSoftwareApertureFNumber
                var portraitEffects = captureSettings.mode == .portrait
                    && captureSettings.photoCodec != .raw && !captureSettings.livePhotoEnabled
                    ? captureSettings.portraitEffects : nil
                // APRPOR1017C: with a physical variable aperture the saved photo
                // keeps the lens bokeh; only Portrait Lighting is rendered.
                if capability.hardwareApertureStatus.isSupported {
                    portraitEffects?.backgroundBlurEnabled = false
                }
                let portraitRenderingRequired = portraitEffects?.requiresRendering(
                    lighting: captureSettings.portraitLightingEffect,
                    intensity: Double(captureSettings.portraitLightingIntensity)
                ) == true
                let originalPublicationIntent = colorEffectSnapshot.originalPublicationIntent(
                    hasProcessing: regionalLUTSnapshot?.hasEffect == true || lightEffectSnapshot != nil,
                    storagePolicy: captureSettings.outputStoragePolicy
                )
                let gradesBurstFrames = captureSettings.photoCodec != .raw
                    && (colorEffectSnapshot.item != nil
                        || lightEffectSnapshot != nil
                        || regionalLUTSnapshot?.hasEffect == true
                        || softwareApertureFNumber != nil
                        || portraitRenderingRequired)
                var burstSettings = captureSettings
                // LUTFST1011: the graded frame is the published one, so the native
                // frames are not published here — the job decides with the same
                // publication intent the single path uses.
                if gradesBurstFrames, captureSettings.saveToPhotos {
                    burstSettings.saveToPhotos = false
                }
                let metadataSnapshot = captureMetadataSnapshot(
                    mediaFields: ["captureType": "burst"]
                )
                let results = try await captureService.captureBurst(
                    settings: burstSettings,
                    count: count,
                    metadataSnapshot: metadataSnapshot,
                    // TFIX1026A: a burst whose frames will be graded in the queue
                    // must not take Apple's deferred proxy either — the job would
                    // render placeholder pixels. A plain burst keeps its native
                    // frames, so it stays outside the switch.
                    bakesEffects: gradesBurstFrames
                )
                var selectedResult = results.last
                let rawBurstMerge: FocusStackMergeResult?
                if captureSettings.photoCodec == .raw {
                    do {
                        rawBurstMerge = try await rawBurstMerger.merge(
                            imageData: results.compactMap(\.data),
                            outputFormat: .heif
                        )
                    } catch let error as FocusStackMergeError {
                        let description = error == .heifEncodingFailed
                            ? "The RAW burst composite HEIF could not be encoded."
                            : error.localizedDescription
                        throw CaptureError.captureFailed(description)
                    }
                } else {
                    rawBurstMerge = nil
                }
                if let merged = rawBurstMerge {
                    selectedResult = try await captureService.saveProcessedPhoto(
                        merged.data,
                        mode: captureSettings.mode,
                        metadata: [
                            "burstPipeline": "raw_registered_focus_fusion_v1",
                            "burstOriginalCount": String(results.count),
                            "burstReferenceFrameIndex": String(merged.referenceFrameIndex),
                            "burstAlignedFrameCount": String(merged.alignedFrameCount),
                            "burstRejectedFrameIndices": merged.rejectedFrameIndices
                                .map(String.init).joined(separator: ","),
                            "nativeOriginalPreserved": String(
                                results.allSatisfy(\.savedToPhotos)
                            )
                        ],
                        saveToPhotos: captureSettings.saveToPhotos,
                        codec: .heif,
                        metadataSnapshot: metadataSnapshot
                    )
                }
                if gradesBurstFrames, !results.isEmpty {
                    // TFIX1026B: hand every frame to the same queue the shutter
                    // uses, so a burst is graded, cropped and lit exactly like a
                    // single shot instead of being published untouched.
                    let lutCube = colorEffectSnapshot.item?.cube ?? LUTCatalog.identity3D(size: 17)
                    var lastTakeID: String?
                    var firstEnqueueError: Error?
                    // PHOTOLOSS1118: each frame its own time (and so its own Photos name and EXIF date); one
                    // shared snapshot gave every job the same name and the duplicate lookup dropped frames 2…N.
                    let frameSnapshots = CaptureMetadataSnapshot.burstFrameSnapshots(
                        metadataSnapshot, frameTimes: results.map(\.capturedAt))
                    for (frame, frameSnapshot) in zip(results, frameSnapshots) {
                        let takeID: String
                        do {
                        takeID = try await DeferredPhotoProcessing.shared.enqueueSinglePhoto(
                            nativeResult: frame,
                            lutCube: lutCube,
                            intensity: colorEffectSnapshot.intensity,
                            codec: captureSettings.photoCodec,
                            backgroundOnly: regionalLUTSnapshot != nil,
                            metadataSnapshot: frameSnapshot,
                            regionalLUT: regionalLUTSnapshot,
                            storagePolicy: originalPublicationIntent == false
                                ? .processedOnly : captureSettings.outputStoragePolicy,
                            publishOriginalToPhotos: originalPublicationIntent,
                            saveToPhotos: captureSettings.saveToPhotos,
                            softwareApertureFNumber: softwareApertureFNumber,
                            portraitEffects: portraitEffects,
                            portraitLightingEffect: portraitEffects != nil
                                ? captureSettings.portraitLightingEffect : nil,
                            portraitLightingIntensity: portraitEffects != nil
                                ? Double(captureSettings.portraitLightingIntensity) : nil,
                            lightEffect: lightEffectSnapshot
                        )
                        } catch is CancellationError {
                            throw CancellationError()
                        } catch {
                            // PHOTOLOSS1118: this frame has no job; save its native still and go on.
                            CameraDiagnostics.shared.record(error: error, event: "photo_enqueue_failed")
                            _ = await rescueUnqueuedPhoto(frame, metadataSnapshot: frameSnapshot,
                                                          saveToPhotos: captureSettings.saveToPhotos)
                            firstEnqueueError = firstEnqueueError ?? error
                            continue
                        }
                        lastTakeID = takeID
                        schedulePriorityPhotoProcessing(takeID: takeID)
                    }
                    if lastTakeID == nil, let firstEnqueueError { throw firstEnqueueError }
                    if let lastTakeID, let native = results.last {
                        selectedResult = CaptureResult(
                            kind: native.kind,
                            mode: native.mode,
                            capturedAt: native.capturedAt,
                            metadata: native.metadata.merging([
                                "processingState": "processing_lut",
                                "processingJobID": lastTakeID,
                                "burstFrameCount": String(results.count),
                                // nil means "no LUT at all", i.e. the natives are
                                // the only output — same reading as the single path.
                                "nativeOriginalPreserved": String(originalPublicationIntent ?? true)
                            ]) { _, new in new }
                        )
                        // The queued result carries no pixels; keep the last
                        // captured frame on screen so the burst does not blank the
                        // thumbnail while it processes.
                        if let data = native.data { recentThumbnail = makeCaptureThumbnail(data) }
                    }
                }
                guard captureTaskCoordinator.generation == captureGeneration else { return }
                if let result = selectedResult {
                    recentResult = result
                    if let data = result.data { recentThumbnail = makeCaptureThumbnail(data) }
                    photoLibrarySync.refresh()
                }
            } catch is CancellationError {
                return
            } catch {
                guard captureTaskCoordinator.generation == captureGeneration else { return }
                publishError(error)
            }
        })
    }

    func startQuickTake() {
        guard accessState == .ready,
              settings.mode.isPhotoMode,
              settings.mode != .multiPhoto,
              !isRecording,
              // RELQA1121: the interval loop's next shot stopped a Quick Take started while it ran.
              !isPhotoIntervalRunning,
              !isBusy else { return }
        var quickSettings = settings
        quickSettings.mode = .video
        quickSettings.livePhotoEnabled = false
        quickSettings.frameRate = 30
        quickSettings.videoResolution = .hd1080
        isQuickTake = true
        startRecording(settings: quickSettings, source: "quick_take")
    }

    func selectLUT(_ identifier: String) {
        guard availableLUTs.contains(where: { $0.id == identifier }) else { return }
        turnOffActionForLUT(identifier)
        let previous = selectedLUTIdentifier
        selectedLUTIdentifier = identifier
        if settings.photoCodec == .raw {
            var updated = settings
            updated.photoCodec = capability.photoQuality.supportsHEIF ? .heif : .jpeg
            applySettings(updated)
        }
        CameraDiagnostics.shared.record("lut_selection_changed", fields: [
            "from": previous,
            "to": identifier,
            "mode": settings.mode.rawValue,
            "orientation_epoch": String(cameraOrientationState.epoch),
            "rotation_angle": String(cameraOrientationState.videoRotationAngle)
        ])
    }

    func selectSensorRAW() {
        guard sensorRAWCaptureAvailable else {
            publishError(CaptureError.unsupported("Apple ProRAW is available in Photo mode on supported iPhone Pro models."))
            return
        }
        selectedLUTIdentifier = "identity"
        var updated = settings
        updated.photoCodec = .raw
        updated.livePhotoEnabled = false
        // UIMIN1017A: stills read `photoAspectRatio` now, and every still crop path
        // already skips RAW, so RAW is aspect-agnostic — a 16:9 choice stays in
        // place and simply is not applied until the user leaves RAW. This line is
        // left as it was so the video aspect keeps its previous behaviour here.
        updated.aspectRatio = .fourByThree
        applySettings(updated)
        CameraDiagnostics.shared.record("sensor_raw_selected", fields: [
            "mode": settings.mode.rawValue,
            "capture_format": "apple_proraw_dng",
            "creative_lut": "identity"
        ])
    }

    func importLUT(from url: URL) {
        Task { [weak self] in
            guard let self else { return }
            do {
                let result = try await lutLibrary.importCube(from: url)
                availableLUTs = result.items
                if supportsRegionalLUT {
                    selectEditingLUT(result.importedIdentifier)
                } else {
                    selectedLUTIdentifier = result.importedIdentifier
                }
                reconcileGlobalLUTSelection()
            } catch {
                publishError(error)
            }
        }
    }

    func reconcileGlobalLUTSelection() {
        guard availableLUTs.contains(where: { $0.id == selectedLUTIdentifier }) else {
            selectedLUTIdentifier = "identity"
            return
        }
        for role in MultiCameraRole.allCases {
            UserDefaults.standard.removeObject(forKey: "camera.multiPhoto.lut.\(role.rawValue)")
        }
    }

    // MODBEN1002: cold and warm paths must configure the same physical input.
    func singleCaptureSettings(for requested: ShotGuideCaptureSettings) -> ShotGuideCaptureSettings {
        var applied = requested
        let configuration = dualAspectPreviewConfiguration
        if requested.mode == .dualAspect,
           !configuration.lensConfiguration.usesIndependentLenses,
           let sharedLensID = configuration.lensConfiguration.verticalLensID {
            applied.position = capability.lenses.first(where: { $0.id == sharedLensID })
                .map { $0.position == .front ? .front : .back } ?? .back
            applied.mirrorFrontCamera = false
            applied.lensID = sharedLensID
            applied.videoResolution = sharedDualAspectSourceResolution(configuration)
            applied.frameRate = max(configuration.verticalFrameRate, configuration.horizontalFrameRate)
        }
        return applied
    }

    func captureGraphSignature(for settings: ShotGuideCaptureSettings) -> CaptureGraphSignature {
        CaptureGraphSignature.forSettings(
            singleCaptureSettings(for: settings),
            dualAspectUsesIndependentLenses: settings.mode == .dualAspect
                && dualAspectPreviewConfiguration.lensConfiguration.usesIndependentLenses
        )
    }

    func captureGraphPlan(
        for settings: ShotGuideCaptureSettings,
        generation: Int
    ) -> CaptureGraphPlan {
        CaptureGraphPlan(
            generation: CaptureGeneration(rawValue: UInt64(max(0, generation))),
            signature: captureGraphSignature(for: settings),
            settings: settings.contractSettings
        )
    }

    func prepareCaptureGraph(
        for settings: ShotGuideCaptureSettings,
        generation: Int
    ) async throws -> CaptureGraphPlan {
        let plan = captureGraphPlan(for: settings, generation: generation)
        let stop: CaptureSessionStopOperation
        switch plan.signature.family {
        case .single:
            let service = captureService
            stop = { await service.reset() }
        case .multiCam:
            let service = multiCamService
            stop = { try? await service.reset() }
        case .dualAspect:
            let service = dualAspectLensService
            stop = { try? await service.stop() }
        case .multiPhoto:
            let service = multiPhotoCaptureService
            stop = { try? await service.stop() }
        }
        try await captureSessionCoordinator.prepare(plan, stop: stop)
        return plan
    }

    func microphoneCaptureReadiness(
        for settings: ShotGuideCaptureSettings
    ) -> CaptureResourceReadiness {
        guard settings.mode.requiresVideoRecording, settings.mode != .timeLapse else {
            return .ready
        }
        switch microphoneReadiness.overallReadiness {
        case .ready: return CaptureResourceReadiness.ready
        case .degraded: return CaptureResourceReadiness.degraded
        case .unavailable: return CaptureResourceReadiness.unavailable
        }
    }

    func recordCreatorAudioRoutePrepared(for settings: ShotGuideCaptureSettings) {
        guard settings.mode == .creator else { return }
        CameraDiagnostics.shared.record("creator_audio_route_prepared", fields: [
            "readiness": microphoneReadiness.readbackValue,
            "first_sample_pending": String(audioWaveforms.isEmpty)
        ])
    }

    func activeGraph(for signature: CaptureGraphSignature) -> ActiveCaptureGraph {
        switch signature.family {
        case .single: .single
        case .multiCam: .multiCam
        case .dualAspect: .dualAspect
        case .multiPhoto: .multiPhoto
        }
    }

    /// Shared-lens Dual Aspect runs on the single-session graph family.
    func signature(_ signature: CaptureGraphSignature, backs graph: ActiveCaptureGraph) -> Bool {
        let family = activeGraph(for: signature)
        return family == graph || (graph == .dualAspect && family == .single)
    }
}

extension CameraCaptureController {
    /// PHOTOLOSS1118: a still captured without saving because a processing job was to publish it, whose
    /// job could not be written (the queue's `defer` then deleted its folder). Its pixels live only in
    /// `native`, so they go to Photos through the durable pending importer. Returns the result to show.
    func rescueUnqueuedPhoto(
        _ native: CaptureResult,
        metadataSnapshot: CaptureMetadataSnapshot?,
        saveToPhotos: Bool
    ) async -> CaptureResult {
        guard saveToPhotos, !native.savedToPhotos, let data = native.data else { return native }
        var rescued = native
        do {
            rescued.savedToPhotos = try await captureService.savePhotoToLibrary(
                data,
                pairedVideoURL: native.pairedVideoURL,
                isDeferredProxy: native.metadata["resourceType"] == "photoProxy",
                metadataSnapshot: metadataSnapshot
            )
            CameraDiagnostics.shared.record("photo_enqueue_failed_native_saved", fields: [
                "saved": String(rescued.savedToPhotos)
            ])
        } catch {
            CameraDiagnostics.shared.record(error: error, event: "photo_enqueue_failed_native_save_failed")
        }
        return rescued
    }
}
