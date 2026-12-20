import AVFoundation
import CameraContracts
import CameraCore
import CameraLUTRender
import CameraMediaProcessing
import CameraQualityRender
import CoreLocation
import CoreImage
import struct MultiPhotoModeRuntime.MultiPhotoStagedResult
import enum CameraCore.CaptureOutputStoragePolicy
import Foundation
import ImageIO
import ImagePipeline
import LUTKit
import Photos
import UniformTypeIdentifiers
import UIKit

// REFSPLIT2-1112: members of DeferredPhotoProcessing, moved out of DeferredPhotoProcessing.swift unchanged.

extension DeferredPhotoProcessing {
    static func makeImageProcessor(context: CIContext) -> CameraEncodedImageProcessor {
        let lutRenderer = CameraLUTRender.CameraLUTRenderer(context: context)
        return CameraEncodedImageProcessor(
            qualityRenderer: CameraQualityRenderer(lutRenderer: lutRenderer),
            lutRenderer: lutRenderer
        )
    }

    func enqueue(
        staged: MultiPhotoStagedResult,
        lutConfiguration: MultiPhotoLUTConfiguration,
        lutLibrary: LUTLibrary,
        outputFormat: MultiPhotoOutputFormat,
        compositionRequest: MultiPhotoCompositionRequest?,
        metadataSnapshot: CaptureMetadataSnapshot?,
        storagePolicy: CaptureOutputStoragePolicy = .processedOnly,
        publishOriginalToPhotos: Bool? = nil,
        lightEffect: CameraLightEffect? = nil
    ) async throws -> String {
        let takeID = try validatedTakeID(staged.take.takeID)
        await acquireTakeLock(takeID)
        defer { releaseTakeLock(takeID) }
        // A delivered capture must reach durable storage even if its UI task was cancelled.
        let directory = try jobDirectory(for: takeID, create: true)
        // A job directory without a manifest is an unreadable orphan that counts as pending forever.
        var enqueueCommitted = false
        defer { if !enqueueCommitted { try? FileManager.default.removeItem(at: directory) } }
        let originalsDirectory = directory.appendingPathComponent("originals", isDirectory: true)
        try FileManager.default.createDirectory(at: originalsDirectory, withIntermediateDirectories: true)

        var originalFiles: [String: String] = [:]
        for asset in staged.take.assets {
            guard let data = staged.dataByAssetID[asset.id], !data.isEmpty else {
                throw DeferredPhotoProcessingError.missingOriginalData
            }
            let filename = Self.multiPhotoResourceFilename(assetID: asset.id, data: data)
            let relativePath = "originals/\(filename)"
            try Self.write(data, to: directory.appendingPathComponent(relativePath))
            originalFiles[asset.id] = relativePath
        }

        var lutFile: String?
        var missingLUTIdentifier: String?
        if Self.requestsLUT(lutConfiguration) {
            guard let identifier = lutConfiguration.identifier else {
                throw DeferredPhotoProcessingError.invalidJob("LUT identifier")
            }
            if let cube = lutLibrary.lut(for: identifier) {
                lutFile = try Self.persistLUT(cube, in: directory)
            } else {
                // Keep the requested identifier. Never replace a removed LUT with identity.
                missingLUTIdentifier = identifier
            }
        }

        let job = DeferredPhotoJob(
            kind: .multiPhoto,
            takeID: takeID,
            multiPhotoTake: staged.take,
            phaseTimings: staged.phaseTimings,
            lutConfiguration: lutConfiguration,
            outputFormat: outputFormat,
            compositionRequest: compositionRequest,
            lutIdentifier: lutConfiguration.identifier,
            metadataSnapshot: metadataSnapshot,
            originalFiles: originalFiles,
            lutFile: lutFile,
            saveToPhotos: true,
            createdAt: metadataSnapshot?.capturedAt ?? Date(),
            storagePolicy: storagePolicy,
            publishOriginalToPhotos: publishOriginalToPhotos,
            lightEffect: lightEffect,   // GLOW1114
            missingLUTIdentifier: missingLUTIdentifier
        )
        try Self.persist(job, at: directory)
        enqueueCommitted = true
        return takeID
    }

    func enqueueSinglePhoto(
        nativeResult: CaptureResult,
        lutCube: CubeLUT,
        intensity: Double,
        codec: CapturePhotoCodec,
        backgroundOnly: Bool,
        metadataSnapshot: CaptureMetadataSnapshot?,
        regionalLUT: RegionLUTSnapshot? = nil,
        storagePolicy: CaptureOutputStoragePolicy = .processedOnly,
        publishOriginalToPhotos: Bool? = nil,
        saveToPhotos: Bool = true,
        softwareApertureFNumber: Double? = nil,
        portraitEffects: PortraitEffectsConfiguration? = nil,
        portraitLightingEffect: PortraitLightingEffect? = nil,
        portraitLightingIntensity: Double? = nil,
        lightEffect: CameraLightEffect? = nil
    ) async throws -> String {
        guard nativeResult.kind == .photo else {
            throw DeferredPhotoProcessingError.invalidJob("photo result required")
        }
        let data = nativeResult.photoPayload?.imageData ?? nativeResult.data
        guard let data, !data.isEmpty else {
            throw DeferredPhotoProcessingError.missingOriginalData
        }
        let takeID = try validatedTakeID(UUID().uuidString)
        await acquireTakeLock(takeID)
        defer { releaseTakeLock(takeID) }
        let directory = try jobDirectory(for: takeID, create: true)
        // PHOTOJOB1019: this call just created the directory under a fresh take ID, and it has no
        // manifest until persist succeeds. If anything throws before then, remove it; otherwise it
        // is an unreadable orphan that counts as pending work forever and is never reclaimed.
        var enqueueCommitted = false
        defer { if !enqueueCommitted { try? FileManager.default.removeItem(at: directory) } }
        let originalsDirectory = directory.appendingPathComponent("originals", isDirectory: true)
        try FileManager.default.createDirectory(at: originalsDirectory, withIntermediateDirectories: true)
        let filename = "ShotGuide-\(safeFilename(takeID))-original.\(Self.fileExtension(for: data))"
        let originalPath = "originals/\(filename)"
        try Self.write(data, to: directory.appendingPathComponent(originalPath))

        var auxiliaryFiles: [String: String] = [:]
        // A missing nativeInput already means “use the original”. Keep a second file only
        // when it carries a different crop, orientation, metadata or pixel payload.
        if let nativeData = nativeResult.data, !nativeData.isEmpty, nativeData != data {
            let path = "auxiliary/native-input.\(Self.fileExtension(for: nativeData))"
            try Self.write(nativeData, to: directory.appendingPathComponent(path))
            auxiliaryFiles["nativeInput"] = path
        }
        if let depthData = nativeResult.photoPayload?.depthData, !depthData.isEmpty {
            let path = "auxiliary/depth.png"
            try Self.write(depthData, to: directory.appendingPathComponent(path))
            auxiliaryFiles["depth"] = path
        }
        if let matte = nativeResult.photoPayload?.portraitEffectsMatte, !matte.isEmpty {
            let path = "auxiliary/portrait-effects-matte.png"
            try Self.write(matte, to: directory.appendingPathComponent(path))
            auxiliaryFiles["matte"] = path
        }
        if let calibrationData = nativeResult.photoPayload?.calibrationData, !calibrationData.isEmpty {
            let path = "auxiliary/calibration.data"
            try Self.write(calibrationData, to: directory.appendingPathComponent(path))
            auxiliaryFiles["calibration"] = path
        }
        if let pairedVideoURL = nativeResult.pairedVideoURL {
            guard pairedVideoURL.isFileURL,
                  FileManager.default.fileExists(atPath: pairedVideoURL.path) else {
                throw DeferredPhotoProcessingError.invalidJob("paired video")
            }
            let extensionName = pairedVideoURL.pathExtension.isEmpty
                ? "mov"
                : safeFilename(pairedVideoURL.pathExtension.lowercased())
            let path = "auxiliary/paired-video.\(extensionName)"
            let pairedData = try Data(contentsOf: pairedVideoURL, options: .mappedIfSafe)
            guard !pairedData.isEmpty else {
                throw DeferredPhotoProcessingError.invalidJob("paired video")
            }
            try Self.write(pairedData, to: directory.appendingPathComponent(path))
            auxiliaryFiles["pairedVideo"] = path
        }

        let journalCodec = PhotoCodec(rawValue: codec.rawValue) ?? .heif
        let unsupportedRawLUT = journalCodec == .raw
            && (
                Self.requestsLUT(intensity: intensity, identifier: lutCube.descriptor.identifier)
                    || regionalLUT?.hasEffect == true
            )
        let job = DeferredPhotoJob(
            kind: .singlePhoto,
            takeID: takeID,
            photoCodec: journalCodec,
            lutIdentifier: lutCube.descriptor.identifier,
            backgroundOnly: backgroundOnly,
            standardIntensity: intensity,
            metadataSnapshot: metadataSnapshot,
            nativeMetadata: nativeResult.metadata,
            originalFiles: ["original": originalPath],
            auxiliaryFiles: auxiliaryFiles,
            lutFile: try Self.persistLUT(lutCube, in: directory),
            saveToPhotos: saveToPhotos,
            createdAt: metadataSnapshot?.capturedAt ?? nativeResult.capturedAt,
            storagePolicy: storagePolicy,
            publishOriginalToPhotos: publishOriginalToPhotos,
            regionalLUT: regionalLUT,
            softwareApertureFNumber: softwareApertureFNumber,
            portraitEffects: nativeResult.pairedVideoURL == nil ? portraitEffects : nil,
            portraitLightingEffect: nativeResult.pairedVideoURL == nil
                ? portraitLightingEffect : nil,
            portraitLightingIntensity: nativeResult.pairedVideoURL == nil
                ? portraitLightingIntensity : nil,
            // GLOW1114: a RAW original gets no processed still, so it carries no effect.
            lightEffect: journalCodec == .raw ? nil : lightEffect,
            stage: unsupportedRawLUT ? .blocked : .originalsPersisted,
            missingLUTIdentifier: nil
        )
        try Self.persist(job, at: directory)
        enqueueCommitted = true
        return takeID
    }

    func saveOriginals(takeID: String) async throws -> [String] {
        migrateLegacyJobsIfNeeded()
        let validatedID = try validatedTakeID(takeID)
        await acquireTakeLock(validatedID)
        defer { releaseTakeLock(validatedID) }
        try Task.checkCancellation()
        let directory = try jobDirectory(for: validatedID, create: false)
        var job = try Self.loadJob(at: directory)
        do {
            let identifiers = try await saveOriginals(&job, at: directory)
            job.failures.removeValue(forKey: "originalSave")
            try Self.persist(job, at: directory)
            try Task.checkCancellation()
            return job.originalKeys.compactMap { identifiers[$0] }
        } catch {
            if !(error is CancellationError) {
                job.failures["originalSave"] = String(describing: error)
            }
            try? Self.persist(job, at: directory)
            throw error
        }
    }

    @discardableResult
    func savePendingOriginals() async -> Bool {
        migrateLegacyJobsIfNeeded()
        guard let directories = jobDirectories() else { return true }
        var complete = true
        for directory in directories {
            let job: DeferredPhotoJob
            do {
                job = try Self.loadJob(at: directory)
            } catch DeferredPhotoProcessingError.unsupportedSchemaVersion(_) {
                complete = false
                continue
            } catch {
                continue
            }
            guard job.stage != .completed else { continue }
            if !(await savePendingOriginals(for: job.takeID, at: directory)) {
                complete = false
            }
            if Task.isCancelled { return false }
        }
        return complete
    }

    func hasPendingJobs() -> Bool {
        migrateLegacyJobsIfNeeded()
        return jobDirectories()?.contains { directory in
            guard let job = try? Self.loadJob(at: directory) else { return true }
            if job.stage == .completed {
                return !pendingOutputsAreComplete(
                    for: job,
                    at: directory,
                    includeComposition: true,
                    deletedCounts: true  // PHOTODEL1116
                )
            }
            return job.isRunnable
        } ?? false
    }

    func processPending() async -> Bool {
        await processPendingJobs(includeComposition: true)
    }

    /// Processes photo derivatives at caller priority. Composition remains
    /// gated by the device-idle check inside `processMultiPhoto`.
    @discardableResult
    func processPendingPriority() async -> Bool {
        _ = await savePendingOriginals()
        return await processPendingJobs(includeComposition: false)
    }

    /// REVTOP1027: the one job loop behind `processPending` and `processPendingPriority`;
    /// the two differ only in whether composition outputs count toward completion.
    private func processPendingJobs(includeComposition: Bool) async -> Bool {
        migrateLegacyJobsIfNeeded()
        guard let directories = jobDirectories() else { return true }

        var allComplete = true
        for directory in directories {
            guard var job = try? Self.loadJob(at: directory) else {
                allComplete = false
                continue
            }
            if job.stage == .completed {
                guard !pendingOutputsAreComplete(
                    for: job,
                    at: directory,
                    includeComposition: includeComposition,
                    deletedCounts: true  // PHOTODEL1116
                ) else { continue }
                // CODEREV1107 G8-7: this stage write takes no take lock. A take that another pass holds is left to
                // that pass (otherwise the two write over each other's stage); the next pass looks at it again.
                guard !activeTakeIDs.contains(job.takeID) else {
                    allComplete = false
                    continue
                }
                job.stage = .outputsPersisted
                try? Self.persist(job, at: directory)
            }
            guard job.isRunnable else {
                allComplete = false
                continue
            }
            let finished = await processPendingJob(
                jobID: job.takeID,
                at: directory,
                includeComposition: includeComposition
            )
            if Task.isCancelled { return false }
            if !finished { allComplete = false }
        }
        return allComplete
    }

    /// Overlap only the pixel work of a newly journaled, plain full-frame look.
    /// The take lock covers both operations. Only the parent writes the journal and Photos.
    func processNewLookIfEligible(
        takeID: String,
        originalSaved: @MainActor @Sendable ([String]) -> Void
    ) async throws -> (originals: [String], outputs: [String])? {
        let id = try validatedTakeID(takeID)
        await acquireTakeLock(id)
        defer { releaseTakeLock(id) }
        let directory = try jobDirectory(for: id, create: false)
        var job = try Self.loadJob(at: directory)
        guard job.kind == .singlePhoto, job.stage == .originalsPersisted,
              job.saveToPhotos, job.publishesOriginalsToPhotos, job.originalKeys == ["original"],
              job.originalPhotoLibraryIdentifiers.isEmpty, job.derivativeFiles.isEmpty, job.failures.isEmpty,
              job.auxiliaryFiles["pairedVideo"] == nil, job.nativeMetadata["resourceType"] != "photoProxy",
              !job.backgroundOnly, job.regionalLUT == nil, job.lightEffect == nil,
              !job.hasPortraitEffectsConfiguration, job.softwareApertureFNumber == nil,
              let codec = job.photoCodec, codec != .raw, let intensity = job.standardIntensity,
              let lutFile = job.lutFile, let cube = try? Self.loadLUT(at: lutFile, directory: directory),
              Self.requestsLUT(intensity: intensity, identifier: cube.descriptor.identifier),
              let path = job.auxiliaryFiles["nativeInput"] ?? job.originalFiles["original"],
              let relative = try? Self.validatedRelativePath(path),
              let input = try? Data(contentsOf: directory.appendingPathComponent(relative), options: .mappedIfSafe),
              !input.isEmpty, !CameraProcessingActivity.shared.isCaptureActive,
              ProcessInfo.processInfo.thermalState == .nominal,
              !(await Self.usesSoftwareRendererForPriority()),
              !FileManager.default.fileExists(atPath: CaptureProcessingAttemptStore.url(in: directory).path) else { return nil }
        try Task.checkCancellation()
        guard await admitPhotoProcessingAttempt(&job, at: directory) else { return nil }
        defer { finishPhotoProcessingAttempt(at: directory) }
        let stamp = job.metadataSnapshot?.mediaFields ?? [:]
        let adaptive = job.metadataSnapshot?.adaptiveLookID == cube.descriptor.identifier
        async let rendered = renderFreshLook(input, cube: cube, intensity: intensity, codec: codec, stamp: stamp, adaptive: adaptive)
        do {
            let ids = try await saveOriginals(&job, at: directory)
            guard let original = ids["original"], job.stage == .originalsSaved else {
                throw DeferredPhotoProcessingError.photoLibraryReadbackFailed(id)
            }
            await originalSaved([original])
            try Task.checkCancellation()
            let output = await rendered
            try await CameraProcessingActivity.shared.waitUntilCaptureIdle()
            let software = await Self.usesSoftwareRendererForPriority()
            try await processSinglePhoto(&job, at: directory, usesSoftwareRenderer: software,
                                         readyLook: software ? nil : output)
            try Task.checkCancellation()
            guard job.stage == .completed, priorityOutputsAreComplete(for: job, at: directory) else {
                throw DeferredPhotoProcessingError.photoLibraryReadbackFailed(id)
            }
            reportProgress(id, 1)
            return ([original], Self.finalPhotoLibraryIdentifiers(for: job))
        } catch {
            if !(error is CancellationError), job.stage != .completed {
                let saving = job.stage == .originalsPersisted
                if job.stage == .processing { job.stage = .blocked }
                job.failures[saving ? "originalSave" : "processing"] = String(describing: error)
                try? Self.persist(job, at: directory)
            }
            throw error
        }
    }

    private func renderFreshLook(_ input: Data, cube: CubeLUT, intensity: Double, codec: PhotoCodec,
                                 stamp: [String: String], adaptive: Bool) async -> Data? {
        guard !Task.isCancelled, !CameraProcessingActivity.shared.isCaptureActive else { return nil }
        return try? await renderer.processSinglePhoto(
            original: input, cube: cube, intensity: intensity, codec: codec, backgroundOnly: false,
            regionalLUT: nil, depthData: nil, depthIsDisparity: false, matteData: nil,
            stampFields: stamp, usesSoftwareRenderer: false, adaptiveLook: adaptive
        ).data
    }

    /// Runs one persisted photo job immediately and returns the identifiers of
    /// the final Photos resources produced by the photo stage. A pending
    /// composition is intentionally excluded from the completion contract and
    /// remains for the idle-only pass.
    func processPriority(takeID: String) async throws -> [String] {
        migrateLegacyJobsIfNeeded()
        let validatedID = try validatedTakeID(takeID)
        await acquireTakeLock(validatedID)
        defer { releaseTakeLock(validatedID) }
        try Task.checkCancellation()
        let directory = try jobDirectory(for: validatedID, create: false)
        var job = try Self.loadJob(at: directory)
        guard job.stage != .completed else {
            guard priorityOutputsAreComplete(for: job, at: directory) else {
                throw DeferredPhotoProcessingError.photoLibraryReadbackFailed(
                    job.takeID
                )
            }
            return Self.finalPhotoLibraryIdentifiers(for: job)
        }
        guard job.isRunnable else {
            throw DeferredPhotoProcessingError.invalidJob(
                job.failures.values.first ?? "photo job is blocked"
            )
        }
        do {
            if job.saveToPhotos {
                _ = try await saveOriginals(&job, at: directory)
                try Task.checkCancellation()
            }
            reportProgress(job.takeID, 0.1)
            try await CameraProcessingActivity.shared.waitUntilCaptureIdle()
            let usesSoftwareRenderer = await Self.usesSoftwareRendererForPriority()
            try Task.checkCancellation()
            // AUDIT1113 B1: the marker brackets only the render; a job that killed the process twice is parked.
            guard await admitPhotoProcessingAttempt(&job, at: directory) else {
                throw PhotoProcessingParkedError()
            }
            defer { finishPhotoProcessingAttempt(at: directory) }
            try await process(
                job: &job,
                at: directory,
                includeComposition: false,
                usesSoftwareRenderer: usesSoftwareRenderer
            )
            try Task.checkCancellation()
            try Self.persist(job, at: directory)
            reportProgress(job.takeID, 1)
        } catch {
            if !(error is CancellationError), job.stage != .completed {
                if job.stage == .processing {
                    job.stage = .blocked
                }
                job.failures["processing"] = String(describing: error)
                await publishOriginalIfRetriesExhausted(&job, at: directory)
            }
            try? Self.persist(job, at: directory)
            throw error
        }
        if job.stage == .blocked {
            throw DeferredPhotoProcessingError.invalidJob(
                job.failures.values.first ?? "photo job is blocked"
            )
        }
        let identifiers = Self.finalPhotoLibraryIdentifiers(for: job)
        guard priorityOutputsAreComplete(for: job, at: directory) else {
            if !photosAuthorizationIsGranted() {
                throw DeferredPhotoProcessingError.photosAuthorizationRequired
            }
            throw DeferredPhotoProcessingError.photoLibraryReadbackFailed(
                job.takeID
            )
        }
        return identifiers
    }

    func process(
        job: inout DeferredPhotoJob,
        at directory: URL,
        includeComposition: Bool,
        usesSoftwareRenderer: Bool
    ) async throws {
        if !job.publishesOriginalsToPhotos,
           job.expectedDerivativeKeys.isEmpty,
           job.expectedCompositionKeys.isEmpty {
            job.stage = .blocked
            job.failures["publication"] = "Final-only capture has no expected processed Photos output."
            try Self.persist(job, at: directory)
            return
        }
        // QLUTFIX1031: a persisted LUT copy that disappeared is re-resolved from the library, like a missing LUT.
        if let lutFile = job.lutFile, !Self.fileExists(lutFile, in: directory),
           job.missingLUTIdentifier == nil,
           let identifier = job.lutIdentifier ?? job.lutConfiguration?.identifier, identifier != "identity" {
            job.lutFile = nil
            job.missingLUTIdentifier = identifier
        }
        if job.lutFile == nil, job.missingLUTIdentifier != nil {
            guard await resolveMissingLUT(&job, at: directory) else { return }
        }
        switch job.kind {
        case .multiPhoto:
            try await processMultiPhoto(
                &job,
                at: directory,
                includeComposition: includeComposition,
                usesSoftwareRenderer: usesSoftwareRenderer
            )
        case .singlePhoto:
            try await processSinglePhoto(
                &job,
                at: directory,
                usesSoftwareRenderer: usesSoftwareRenderer
            )
        }
    }

    private func resolveMissingLUT(
        _ job: inout DeferredPhotoJob,
        at directory: URL
    ) async -> Bool {
        guard let identifier = job.missingLUTIdentifier else { return true }
        do {
            let items = try await CameraLUTLibrary().load()
            // LUTMERGE1103 / RELLUT1123: a merged or renamed look is found under the identifier it has today.
            let current = CameraLUTPresets.currentIdentifier(identifier)
            guard let found = items.first(where: { $0.id == current }) else {
                job.stage = .blocked
                job.failures["lut"] = DeferredPhotoProcessingError.missingLUT(
                    identifier
                ).localizedDescription
                try? Self.persist(job, at: directory)
                return false
            }
            // The job's settings still name the identifier it was queued with, and `loadLUT` checks the stored
            // cube against them, so the stored copy keeps that name; the metadata written later uses today's.
            var cube = found.cube
            if current != identifier {
                let d = cube.descriptor
                cube = try CubeLUT(descriptor: LUTDescriptor(identifier: identifier, name: d.name, source: d.source,
                                                             dimension: d.dimension, size: d.size),
                                   title: cube.title, domainMinimum: cube.domainMinimum,
                                   domainMaximum: cube.domainMaximum, values: cube.values)
            }
            job.lutFile = try Self.persistLUT(cube, in: directory)
            job.missingLUTIdentifier = nil
            job.failures.removeValue(forKey: "lut")
            try Self.persist(job, at: directory)
            return true
        } catch is CancellationError {
            return false
        } catch {
            job.stage = .blocked
            job.failures["lut"] = DeferredPhotoProcessingError.missingLUT(
                identifier
            ).localizedDescription
            try? Self.persist(job, at: directory)
            return false
        }
    }

    func processMultiPhoto(
        _ job: inout DeferredPhotoJob,
        at directory: URL,
        includeComposition: Bool,
        usesSoftwareRenderer: Bool
    ) async throws {
        guard let take = job.multiPhotoTake,
              let configuration = job.lutConfiguration,
              let outputFormat = job.outputFormat else {
            throw DeferredPhotoProcessingError.invalidJob("multi-photo settings")
        }
        if includeComposition, job.compositionRequest?.targetFOV == .wideExtended {
            // WIDEBIG1112: two rear lenses, so neither the three-role rule nor the 50 ms rule applies.
            if let reason = WideExtendedCompositionPolicy.blockReason(for: take) {
                job.stage = .blocked
                job.failures["composition"] = "composition_blocked: \(reason)"
                CameraDiagnostics.shared.record("wide_extended_composition_blocked", fields: [
                    "take_id": job.takeID,
                    "reason": reason
                ])
                try Self.persist(job, at: directory)
                await publishOriginalForBlockedComposition(&job, at: directory)
                return
            }
        } else if includeComposition, job.compositionRequest != nil,
           (!Self.supportsExactComposition(take.plan)
                || Set(take.assets.map(\.role)) != Self.requiredCompositionRoles) {
            job.stage = .blocked
            job.failures["composition"] = Self.compositionBlockReason(for: take.plan)
            try Self.persist(job, at: directory)
            await publishOriginalForBlockedComposition(&job, at: directory)
            return
        }
        let wantsLUT = Self.requestsLUT(configuration)
        let cube = wantsLUT ? try loadLUT(for: job, at: directory) : nil
        let originalData = try Self.loadFiles(job.originalFiles, from: directory)
        // GLOW1114: the light effect makes every lens a processed still. With a look and a Merge, each lens
        // also keeps its looked still without the effect: the composite is built from those and gets the
        // effect once, so trails do not change length at the seam between lenses.
        let lightEffect = job.lightEffect
        let keepsLightBase = lightEffect != nil && wantsLUT && job.compositionRequest != nil
        let requiresDerivatives = job.storagePolicy == .processedOnly || wantsLUT || lightEffect != nil

        let renderSteps = Double((requiresDerivatives ? take.assets.count : 0)
            + (includeComposition && job.compositionRequest != nil ? 1 : 0) + 1)
        var completedSteps = 0.0
        func advance() {
            completedSteps += 1
            reportProgress(job.takeID, 0.1 + 0.8 * completedSteps / renderSteps)
        }
        if requiresDerivatives {
            let library = cube.map { LUTLibrary([$0]) }
            for asset in take.assets.sorted(by: { $0.id < $1.id }) {
                try Task.checkCancellation()
                if let existing = job.derivativeFiles[asset.id],
                   Self.fileExists(existing, in: directory),
                   !keepsLightBase || job.lightEffectBaseFiles[asset.id].map({ Self.fileExists($0, in: directory) }) == true {
                    advance()
                    continue
                }
                try await CameraProcessingActivity.shared.waitUntilCaptureIdle()
                guard let original = originalData[asset.id] else {
                    throw DeferredPhotoProcessingError.missingOriginalData
                }
                job.stage = .processing
                try Self.persist(job, at: directory)
                var outputData: Data
                var metadataFields: [String: String]
                let lightStartedAt = ProcessInfo.processInfo.systemUptime
                var lightApplied = false
                var cinemaDrawn = false
                if wantsLUT, let library {
                    let selection = MultiPhotoLUTSelection(
                        role: asset.role,
                        identifier: configuration.identifier,
                        intensity: configuration.intensity
                    )
                    let result = try await renderer.processMultiPhoto(
                        originalData: original, selection: selection, library: library,
                        outputFormat: outputFormat, lightEffect: keepsLightBase ? nil : lightEffect,
                        usesSoftwareRenderer: usesSoftwareRenderer
                    )
                    outputData = result.data
                    lightApplied = lightEffect != nil && !keepsLightBase
                    cinemaDrawn = result.cinemaDrawn
                    if keepsLightBase, let lightEffect {
                        // GLOW1114: the Merge input first, then the lens's own still with the effect.
                        let basePath = "intermediate/ShotGuide-\(safeFilename(asset.id))-light-base.\(Self.fileExtension(for: result.data))"
                        try Self.write(result.data, to: directory.appendingPathComponent(basePath))
                        job.lightEffectBaseFiles[asset.id] = basePath
                        try Self.persist(job, at: directory)
                        if let lit = await renderer.applyLightEffect(lightEffect, to: result.data, stampFields: [:],
                                                                     usesSoftwareRenderer: usesSoftwareRenderer) {
                            outputData = lit.data
                            lightApplied = true
                            cinemaDrawn = lit.cinemaDrawn
                        }
                    }
                    metadataFields = [
                        "outputRole": "processed",
                        "lutIdentifier": CameraLUTPresets.currentIdentifier(result.lutIdentifier),   // RELLUT1123
                        "lutIntensity": String(result.lutIntensity),
                        "pipeline": "shotguide_deferred_multiphoto_lut"
                    ]
                } else {
                    outputData = original
                    if let lightEffect,
                       let lit = await renderer.applyLightEffect(lightEffect, to: original, stampFields: [:],
                                                                 usesSoftwareRenderer: usesSoftwareRenderer) {
                        outputData = lit.data
                        lightApplied = true
                        cinemaDrawn = lit.cinemaDrawn
                    }
                    metadataFields = [
                        "outputRole": "processed",
                        "lutIdentifier": "identity",
                        "lutIntensity": "0",
                        "pipeline": "shotguide_deferred_multiphoto_identity"
                    ]
                }
                if let lightEffect {
                    Self.recordLightEffect(lightEffect, applied: lightApplied, takeID: job.takeID,
                                           output: "lens_\(asset.role.rawValue)", withLook: wantsLUT, data: outputData,
                                           milliseconds: (ProcessInfo.processInfo.systemUptime - lightStartedAt) * 1_000)
                    if lightApplied {
                        metadataFields.merge(lightEffect.metadataFields(cinemaDrawn: cinemaDrawn)) { _, new in new }
                    }
                }
                try Task.checkCancellation()
                // COLORREF1118: the capture's reference is the calibration of the camera that was active;
                // another lens's still gets none (a reader must not correct it with that camera's matrix).
                let lensReferenceAllowed = Self.colorReference(job.metadataSnapshot?.colorReference, belongsTo: asset.role)
                let processed = Self.embedMetadata(
                    outputData,
                    snapshot: lensReferenceAllowed ? job.metadataSnapshot
                        : job.metadataSnapshot?.settingColorReference(nil),
                    codec: outputFormat == .jpeg ? .jpeg : .heif,
                    fields: metadataFields,
                    keepsColorReference: lensReferenceAllowed
                )
                let suffix = wantsLUT ? "lut" : "processed"
                let relativePath = "derivatives/ShotGuide-\(safeFilename(asset.id))-\(suffix).\(Self.fileExtension(for: processed))"
                try Self.write(processed, to: directory.appendingPathComponent(relativePath))
                job.derivativeFiles[asset.id] = relativePath
                job.stage = .processing
                try Self.persist(job, at: directory)
                try Task.checkCancellation()
                advance()
            }
        }

        if includeComposition, let request = job.compositionRequest {
            try Task.checkCancellation()
            guard !Self.heavyWorkIsDeferred() else {
                try await saveOutputs(&job, at: directory)
                return
            }
            let compositionKey = request.targetFOV.rawValue
            if job.compositionFiles[compositionKey] == nil
                || !Self.fileExists(job.compositionFiles[compositionKey] ?? "", in: directory) {
                try await CameraProcessingActivity.shared.waitUntilCaptureIdle()
                job.stage = .processing
                try Self.persist(job, at: directory)
                // GLOW1114: with the effect on, the Merge reads stills without it (looked base files, or the
                // originals when there is no look) and the effect is drawn on the composite below.
                let compositionDataByAssetID = try Self.compositionDataByAssetID(
                    take: take,
                    originalData: originalData,
                    derivativeFiles: lightEffect != nil ? job.lightEffectBaseFiles : job.derivativeFiles,
                    directory: directory,
                    requiresDerivatives: lightEffect != nil ? wantsLUT : requiresDerivatives,
                    requiredRoles: request.targetFOV == .wideExtended
                        ? Set(WideExtendedCompositionPolicy.requiredRoles)   // WIDEBIG1112
                        : Self.requiredCompositionRoles
                )
                let result: (data: Data, asset: MultiPhotoCompositionAsset, fields: [String: String])
                do {
                    result = try await renderer.processComposition(
                        take: take,
                        dataByAssetID: compositionDataByAssetID,
                        request: request,
                        outputFormat: outputFormat,
                        usesSoftwareRenderer: usesSoftwareRenderer
                    )
                } catch let error as DeferredPhotoProcessingError {
                    if case .compositionUnavailable = error {
                        job.stage = .blocked
                        job.failures["composition"] = error.localizedDescription
                        try Self.persist(job, at: directory)
                        // RELREVIEW1124: the two other blocked-composition exits above publish the original; this one
                        // returned before `saveOutputs` and left nothing in Photos on every retry.
                        await publishOriginalForBlockedComposition(&job, at: directory)
                        return
                    }
                    throw error
                }
                try Task.checkCancellation()
                var compositionData = result.data
                var compositionFields = result.fields
                if let lightEffect {
                    try await CameraProcessingActivity.shared.waitUntilCaptureIdle()
                    let lightStartedAt = ProcessInfo.processInfo.systemUptime
                    let lit = await renderer.applyLightEffect(lightEffect, to: compositionData, stampFields: [:],
                                                              usesSoftwareRenderer: usesSoftwareRenderer)
                    if let lit {
                        compositionData = lit.data
                        compositionFields.merge(lightEffect.metadataFields(cinemaDrawn: lit.cinemaDrawn)) { current, _ in current }
                    }
                    Self.recordLightEffect(lightEffect, applied: lit != nil, takeID: job.takeID,
                                           output: "merge_\(result.asset.targetFOV.rawValue)", withLook: false,
                                           data: compositionData,
                                           milliseconds: (ProcessInfo.processInfo.systemUptime - lightStartedAt) * 1_000)
                }
                // COLORREF1118: the Merge is built from the looked lens stills, so it carries the correction
                // its reference lens's still recorded when it was rendered (maybe in an earlier session),
                // not what the calibration store says now. A reference of another camera is dropped.
                let referenceRole = request.targetFOV.referenceRole
                let compositionReference: CameraColorReference?
                if !Self.colorReference(job.metadataSnapshot?.colorReference, belongsTo: referenceRole) {
                    compositionReference = nil
                } else if wantsLUT,
                          let lensData = take.assets.first(where: { $0.role == referenceRole })
                            .flatMap({ compositionDataByAssetID[$0.id] }),
                          let rendered = CameraColorReference.reference(inImageData: lensData),
                          rendered.appliedToPixels {
                    compositionReference = rendered
                } else {
                    compositionReference = job.metadataSnapshot?.colorReference
                }
                let outputData = Self.embedMetadata(
                    compositionData,
                    snapshot: job.metadataSnapshot?.settingColorReference(compositionReference),
                    codec: outputFormat == .jpeg ? .jpeg : .heif,
                    fields: [
                        "outputRole": "composition",
                        "compositionFOV": result.asset.targetFOV.rawValue,
                        "compositionAssetID": result.asset.id,
                        "pipeline": "shotguide_deferred_multiphoto_composition"
                    ].merging(compositionFields) { current, _ in current }
                )
                let relativePath = "composition/ShotGuide-\(safeFilename(job.takeID))-\(safeFilename(result.asset.id)).\(Self.fileExtension(for: outputData))"
                try Self.write(outputData, to: directory.appendingPathComponent(relativePath))
                job.compositionFiles[compositionKey] = relativePath
                job.stage = .processing
                try Self.persist(job, at: directory)
                try Task.checkCancellation()
            }
            advance()
        }

        try await saveOutputs(&job, at: directory)
    }

    func processSinglePhoto(
        _ job: inout DeferredPhotoJob,
        at directory: URL,
        usesSoftwareRenderer: Bool,
        readyLook: Data? = nil
    ) async throws {
        guard let codec = job.photoCodec,
              let intensity = job.standardIntensity,
              let lutURL = job.lutFile else {
            throw DeferredPhotoProcessingError.invalidJob("single-photo settings")
        }
        let cube = try Self.loadLUT(at: lutURL, directory: directory)
        let wantsLUT = Self.requestsLUT(intensity: intensity, identifier: cube.descriptor.identifier)
            || job.regionalLUT?.hasEffect == true
        // APRALL2801: software depth-of-field also needs a processed derivative.
        let wantsSoftwareAperture = codec != .raw
            && !job.hasPortraitEffectsConfiguration
            && (job.softwareApertureFNumber.map { SoftwareApertureRenderer.hasEffect(fNumber: $0) } ?? false)
        // GLOW1114: the light effect needs a processed still too, with or without a look.
        let lightEffect = codec == .raw ? nil : job.lightEffect
        let requiresDerivative = job.storagePolicy == .processedOnly || wantsLUT
            || wantsSoftwareAperture || job.requiresPortraitRender || lightEffect != nil
        if codec == .raw && wantsLUT {
            job.stage = .blocked
            job.failures["lut"] = DeferredPhotoProcessingError.unsupportedRawLUT.localizedDescription
            try Self.persist(job, at: directory)
            return
        }
        let originalURL = try Self.fileURL(for: "original", files: job.originalFiles, directory: directory)
        let original = try Data(contentsOf: originalURL, options: .mappedIfSafe)
        guard !original.isEmpty else {
            throw DeferredPhotoProcessingError.missingOriginalData
        }
        let processingInput = if let nativeInputPath = job.auxiliaryFiles["nativeInput"] {
            try Data(
                contentsOf: directory.appendingPathComponent(
                    try Self.validatedRelativePath(nativeInputPath)
                ),
                options: .mappedIfSafe
            )
        } else {
            original
        }
        let pairedVideoURL: URL?
        if let pairedVideoPath = job.auxiliaryFiles["pairedVideo"] {
            pairedVideoURL = directory.appendingPathComponent(
                try Self.validatedRelativePath(pairedVideoPath)
            )
            guard Self.fileExists(pairedVideoPath, in: directory) else {
                throw DeferredPhotoProcessingError.livePhotoPairUnavailable(
                    "paired video data"
                )
            }
        } else {
            pairedVideoURL = nil
        }
        let hasPairedDerivative = pairedVideoURL == nil || (
            job.derivativePairedVideoFiles["processed"].map {
                Self.fileExists($0, in: directory)
            } == true
        )
        let hasDerivative = job.derivativeFiles["processed"].map {
            Self.fileExists($0, in: directory)
        } == true && hasPairedDerivative
        if requiresDerivative && !hasDerivative {
            // Only mask consumers need the auxiliary files or the two image header reads.
            let needsMask = job.backgroundOnly || job.regionalLUT?.hasEffect == true
                || wantsSoftwareAperture || job.hasPortraitEffectsConfiguration
            let depthData = (needsMask ? job.auxiliaryFiles["depth"] : nil).flatMap {
                Self.optionalData(at: $0, in: directory)
            }
            let matteData = (needsMask ? job.auxiliaryFiles["matte"] : nil).flatMap {
                Self.optionalData(at: $0, in: directory)
            }
            job.stage = .processing
            try Self.persist(job, at: directory)
            try await CameraProcessingActivity.shared.waitUntilCaptureIdle()
            reportProgress(job.takeID, 0.2)
            let depthPixelFormat = job.nativeMetadata["depthDataPixelFormat"].flatMap(UInt32.init)
            let disparityFormats: Set<OSType> = [
                kCVPixelFormatType_DisparityFloat16,
                kCVPixelFormatType_DisparityFloat32
            ]
            let depthIsDisparity = depthPixelFormat.map(disparityFormats.contains) ?? false
            // PORTRA1003 / CODEREV1107 G2-23: both mask-based LUT and Portrait effects need maps
            // matching the transformed image (neither horizon-leveled nor aspect-cropped to 1:1/16:9),
            // otherwise re-segment the transformed image instead of stretching a 4:3 map.
            let auxiliaryGeometryMatches = (depthData != nil || matteData != nil)
                && job.nativeMetadata["shotguideHorizonLevelledDegrees"] == nil
                && (job.auxiliaryFiles["nativeInput"] == nil
                    || Self.imageAspectRatioMatches(processingInput, original))
            // STAMPBG1101: the date-back stamp recorded at the shutter is drawn here, off the shutter
            // path, over the look (STAMPWHITE1101). It keeps the pixel grid, so the depth and matte
            // below still line up.
            let stampFields = job.metadataSnapshot?.mediaFields ?? [:]
            func withStamp(_ data: Data) -> Data {
                guard CameraFilmStampEncoder.hasStamp(stampFields) else { return data }
                return CameraFilmStampEncoder.stamped(data, fields: stampFields,
                                                      context: CameraGPUResources.context(.background)) ?? data
            }
            let output: Data
            // GLOW1114: the light effect is drawn in the same render as the look, or on its own when there is no
            // look; either way after the look and before the stamp.
            let lightStartedAt = ProcessInfo.processInfo.systemUptime
            var lightApplied = false
            var cinemaDrawn = false
            if !wantsLUT {
                // PORTRA1003: keep horizon leveling and other native transforms
                // while leaving the journal's original bytes/checkpoint intact.
                // RELREVIEW1122: every shot, not only Portrait: a Light effect or the software aperture alone
                // otherwise drew on the untouched still and lost the aspect crop and the leveling (the look
                // path below already starts from `processingInput`).
                let base = processingInput
                if let lightEffect,
                   let lit = await renderer.applyLightEffect(lightEffect, to: base, stampFields: stampFields,
                                                             usesSoftwareRenderer: usesSoftwareRenderer) {
                    output = lit.data
                    lightApplied = true
                    cinemaDrawn = lit.cinemaDrawn
                } else {
                    output = withStamp(base)
                }
            } else if let readyLook {
                output = readyLook
            } else {

                let processed = try await renderer.processSinglePhoto(
                    original: processingInput, cube: cube, intensity: intensity, codec: codec,
                    backgroundOnly: job.backgroundOnly, regionalLUT: job.regionalLUT,
                    depthData: auxiliaryGeometryMatches ? depthData : nil, depthIsDisparity: depthIsDisparity,
                    matteData: auxiliaryGeometryMatches ? matteData : nil, stampFields: stampFields,
                    lightEffect: lightEffect, usesSoftwareRenderer: usesSoftwareRenderer,
                    adaptiveLook: job.metadataSnapshot?.adaptiveLookID == cube.descriptor.identifier
                )

                output = processed.data
                cinemaDrawn = processed.cinemaDrawn
                lightApplied = lightEffect != nil
            }
            if let lightEffect {
                Self.recordLightEffect(lightEffect, applied: lightApplied, takeID: job.takeID, output: "single",
                                       withLook: wantsLUT, data: output,
                                       milliseconds: (ProcessInfo.processInfo.systemUptime - lightStartedAt) * 1_000)
            }
            try Task.checkCancellation()
            reportProgress(job.takeID, 0.45)
            try await CameraProcessingActivity.shared.waitUntilCaptureIdle()
            // APRALL2801: apply the software depth-of-field blur after LUT so the
            // saved still matches the preview. No-op when the aperture is off.
            var blurMaskSource: String?
            var apertureOutput = output
            var portraitMetadata: [String: String] = [:]
            if job.hasPortraitEffectsConfiguration {
                // Depth/matte were captured in the original sensor geometry.
                // Horizon leveling can crop/rotate `processingInput`, so avoid
                // applying a misregistered auxiliary map in that case.
                let rendered = PortraitLightingRenderer.renderPortraitPhoto(
                    imageData: output,
                    apertureFNumber: job.portraitEffects?.effectiveApertureFNumber,
                    effect: job.portraitLightingEffect ?? .natural,
                    intensity: job.portraitLightingIntensity ?? 1,
                    depthData: auxiliaryGeometryMatches ? depthData : nil,
                    depthIsDisparity: depthIsDisparity,
                    portraitEffectsMatteData: auxiliaryGeometryMatches ? matteData : nil,
                    codec: Self.captureCodec(for: codec)
                )
                apertureOutput = rendered.data
                blurMaskSource = rendered.maskSource
                portraitMetadata = [
                    "portraitEffectsApertureFNumber": job.portraitEffects?.effectiveApertureFNumber
                        .map { String(format: "%.1f", $0) } ?? "off",
                    "portraitEffectsBackgroundBlurApplied": String(rendered.backgroundBlurApplied),
                    "portraitEffectsMaskSource": rendered.maskSource,
                    "portraitLightingEffect": (job.portraitLightingEffect ?? .natural).rawValue,
                    "portraitLightingIntensity": String(job.portraitLightingIntensity ?? 1),
                    "portraitLightingApplied": String(rendered.status.applied),
                    "portraitLightingMaskSource": rendered.status.maskSource.rawValue,
                    "portraitLightingFallbackReason": rendered.status.fallbackReason?.rawValue ?? "none",
                    "portraitLightingUnavailableReason": rendered.status.unavailableReason?.rawValue ?? "none",
                    "portraitLightingStatus": rendered.status.readbackValue
                ]
            } else if wantsSoftwareAperture, let fNumber = job.softwareApertureFNumber {
                let blurred = try await renderer.applySoftwareAperture(
                    imageData: output, fNumber: fNumber, codec: codec,
                    depthData: auxiliaryGeometryMatches ? depthData : nil, depthIsDisparity: depthIsDisparity,
                    matteData: auxiliaryGeometryMatches ? matteData : nil, usesSoftwareRenderer: usesSoftwareRenderer
                )
                apertureOutput = blurred.data
                blurMaskSource = blurred.maskSource
            }
            try Task.checkCancellation()
            reportProgress(job.takeID, 0.65)
            var derivativeMetadata = [
                "outputRole": "processed",
                "lutIdentifier": job.regionalLUT?.metadataIdentifier
                    ?? CameraLUTPresets.currentIdentifier(cube.descriptor.identifier),   // RELLUT1123
                "lutIntensity": String(
                    job.regionalLUT?.maximumIntensity ?? intensity
                ),
                "lutScope": job.regionalLUT?.hasEffect == true
                    ? "regional"
                    : (job.backgroundOnly ? "depth_background" : "full_frame"),
                "softwareAperture": job.softwareApertureFNumber.map {
                    String(format: "f/%.1f", $0)
                } ?? "off",
                "softwareApertureMaskSource": blurMaskSource ?? "none",
                // PHAPQ01010: no subject is reported explicitly; never label a sharp fallback as applied.
                "softwareApertureApplied": String(wantsSoftwareAperture && blurMaskSource != nil
                    && blurMaskSource != "subject_unavailable"),
                "pipeline": job.backgroundOnly
                    ? "shotguide_deferred_cinematic_background_lut"
                    : (wantsLUT ? "shotguide_deferred_lut"
                        : (job.hasPortraitEffectsConfiguration ? "shotguide_deferred_portrait"
                            : (wantsSoftwareAperture ? "shotguide_deferred_software_aperture"
                                : "shotguide_deferred_identity")))
            ]
            derivativeMetadata.merge(portraitMetadata) { _, new in new }
            if wantsLUT, !job.backgroundOnly, job.regionalLUT == nil, pairedVideoURL == nil,
               job.nativeMetadata["resourceType"] != "photoProxy" {
                derivativeMetadata.merge(CaptureMetadataSnapshot.lookRecipeFields(
                    identifier: cube.descriptor.identifier, intensity: intensity, applied: true
                )) { _, new in new }
            }
            // GLOW1114: only a still that has the effect says so; a still without it keeps today's fields.
            if lightApplied, let lightEffect {
                derivativeMetadata.merge(lightEffect.metadataFields(cinemaDrawn: cinemaDrawn)) { _, new in new }
            }
            // COLORREF1118: the aperture and Portrait passes re-encode without the XMP reference the look
            // render wrote (applied, at render time); carry it so the embed below sees what the pixels hold.
            if apertureOutput != output,
               CameraColorReference.reference(inImageData: apertureOutput) == nil,
               let rendered = CameraColorReference.reference(inImageData: output) {
                apertureOutput = rendered.embedding(inImageData: apertureOutput) ?? apertureOutput
            }
            var processed = Self.embedMetadata(
                apertureOutput,
                snapshot: job.metadataSnapshot?.carryingNaturalRecipe(from: job.nativeMetadata),
                codec: codec,
                fields: derivativeMetadata
            )
            if pairedVideoURL != nil {
                try await CameraProcessingActivity.shared.waitUntilCaptureIdle()
                let pairPath = "derivatives/ShotGuide-\(safeFilename(job.takeID))-processed-paired.mov"
                let pairContract = try await processPairedVideo(
                    sourceURL: pairedVideoURL!,
                    destinationPath: pairPath,
                    directory: directory,
                    cube: cube,
                    intensity: intensity,
                    backgroundOnly: job.backgroundOnly,
                    wantsLUT: wantsLUT,
                    photoData: original,
                    metadataSnapshot: job.metadataSnapshot,
                    regionalLUT: job.regionalLUT,
                    usesSoftwareRenderer: usesSoftwareRenderer
                )
                processed = try Self.preserveLivePhotoImageMetadata(
                    sourceData: original,
                    processedData: processed,
                    assetIdentifier: pairContract.assetIdentifier
                )
                job.derivativePairedVideoFiles["processed"] = pairPath
            }
            let relativePath = "derivatives/ShotGuide-\(safeFilename(job.takeID))-processed.\(Self.fileExtension(for: processed))"

            try Self.write(processed, to: directory.appendingPathComponent(relativePath))
            job.derivativeFiles["processed"] = relativePath
            job.stage = .processing
            try Self.persist(job, at: directory)
            try Task.checkCancellation()
        }
        reportProgress(job.takeID, 0.9)
        try await saveOutputs(&job, at: directory)
    }

    private func processPairedVideo(
        sourceURL: URL,
        destinationPath: String,
        directory: URL,
        cube: CubeLUT,
        intensity: Double,
        backgroundOnly: Bool,
        wantsLUT: Bool,
        photoData: Data,
        metadataSnapshot: CaptureMetadataSnapshot?,
        regionalLUT: RegionLUTSnapshot?,
        usesSoftwareRenderer: Bool
    ) async throws -> LivePhotoPairContract {
        let contract = try await Self.livePhotoPairMetadata(
            photoData: photoData,
            videoURL: sourceURL
        )
        let outputURL: URL
        if wantsLUT {
            let processor = usesSoftwareRenderer
                ? backgroundLUTVideoProcessor
                : lutVideoProcessor
            let result = try await processor.process(
                sourceURL: sourceURL,
                item: CameraLUTItem(cube: cube),
                intensity: intensity,
                metadataSnapshot: metadataSnapshot,
                backgroundOnly: backgroundOnly,
                regionalLUT: regionalLUT
            )
            outputURL = result.derivativeURL
        } else {
            outputURL = sourceURL
        }

        let destinationURL = directory.appendingPathComponent(
            try Self.validatedRelativePath(destinationPath)
        )
        let candidateURL: URL
        if try await Self.livePhotoVideoMetadata(
            in: outputURL,
            matches: contract
        ) {
            candidateURL = outputURL
        } else {
            guard outputURL != sourceURL else {
                throw DeferredPhotoProcessingError.livePhotoPairUnavailable(
                    "paired video assetIdentifier/still-image-time"
                )
            }
            let remuxPath = "derivatives/ShotGuide-\(safeFilename(directory.lastPathComponent))-live-photo-remux.mov"
            let remuxURL = directory.appendingPathComponent(
                try Self.validatedRelativePath(remuxPath)
            )
            try await Self.remuxLivePhotoMetadata(
                from: sourceURL,
                onto: outputURL,
                destinationURL: remuxURL
            )
            guard try await Self.livePhotoVideoMetadata(
                in: remuxURL,
                matches: contract
            ) else {
                throw DeferredPhotoProcessingError.livePhotoPairUnavailable(
                    "processed paired video lost assetIdentifier/still-image-time"
                )
            }
            candidateURL = remuxURL
        }
        let pairedData = try Data(contentsOf: candidateURL, options: .mappedIfSafe)
        guard !pairedData.isEmpty else {
            throw DeferredPhotoProcessingError.livePhotoPairUnavailable(
                "processed paired video is empty"
            )
        }
        try Self.write(pairedData, to: destinationURL)
        if candidateURL != sourceURL {
            try? FileManager.default.removeItem(at: candidateURL)
        }
        return contract
    }

    func saveOriginals(
        _ job: inout DeferredPhotoJob,
        at directory: URL
    ) async throws -> [String: String] {
        guard job.stage != .completed else {
            return job.originalPhotoLibraryIdentifiers
        }
        guard job.publishesOriginalsToPhotos else {
            return job.originalPhotoLibraryIdentifiers
        }
        job.storagePolicy = .originalAndProcessed
        try Self.persist(job, at: directory)
        guard job.saveToPhotos else {
            return job.originalPhotoLibraryIdentifiers
        }
        var identifiers = job.originalPhotoLibraryIdentifiers
        let unresolved = job.originalKeys.filter { key in
            guard let identifier = identifiers[key],
                  let relativePath = job.originalFiles[key],
                  let safePath = try? Self.validatedRelativePath(relativePath) else { return true }
            let diskName = URL(fileURLWithPath: safePath).lastPathComponent
            return !validPhotoIdentifier(
                identifier,
                filenames: [Self.libraryFilename(diskName: diskName, job: job, key: key, original: true),
                           Self.libraryFilename(diskName: diskName, job: job, key: key, original: true, legacy: true), diskName],
                pairedFilename: Self.pairedVideoFilename(for: job)
            )
        }
        // REVIEW1117-SAVE S1: an identifier Photos cannot read back is not a save. Left in place, a failed
        // re-save below kept it, the count check advanced the stage, and the storage sweep deleted the take.
        for key in unresolved { identifiers[key] = nil }
        if unresolved.isEmpty {
            if job.stage == .originalsPersisted {
                job.stage = .originalsSaved
            }
            return identifiers
        }
        guard photosAuthorizationIsGranted() else {
            throw DeferredPhotoProcessingError.photosAuthorizationRequired
        }
        var firstError: Error?
        var pending: [PhotoSaveItem] = []
        for key in unresolved {
            try Task.checkCancellation()
            guard let relativePath = job.originalFiles[key] else {
                firstError = DeferredPhotoProcessingError.missingOriginalData
                continue
            }
            let safePath = try Self.validatedRelativePath(relativePath)
            let data = try Data(
                contentsOf: directory.appendingPathComponent(safePath),
                options: .mappedIfSafe
            )
            guard !data.isEmpty else {
                throw DeferredPhotoProcessingError.missingOriginalData
            }
            let diskName = URL(fileURLWithPath: safePath).lastPathComponent
            let filename = Self.libraryFilename(diskName: diskName, job: job, key: key, original: true)
            let pairedVideoData: Data?
            let pairedVideoFilename: String?
            if key == "original", let pairedPath = job.auxiliaryFiles["pairedVideo"] {
                let safePairedPath = try Self.validatedRelativePath(pairedPath)
                pairedVideoData = try Data(
                    contentsOf: directory.appendingPathComponent(safePairedPath),
                    options: .mappedIfSafe
                )
                guard let pairedVideoData, !pairedVideoData.isEmpty else {
                    throw DeferredPhotoProcessingError.livePhotoPairUnavailable(
                        "empty original paired video"
                    )
                }
                pairedVideoFilename = URL(fileURLWithPath: safePairedPath).lastPathComponent
            } else {
                pairedVideoData = nil
                pairedVideoFilename = nil
            }
            if let existing = existingPhotoIdentifier(
                filename: filename,
                capturedAt: job.createdAt,
                pairedFilename: pairedVideoFilename
            ) ?? existingPhotoIdentifier(
                filename: diskName,
                capturedAt: job.createdAt,
                pairedFilename: pairedVideoFilename
            ), validPhotoIdentifier(
                existing,
                filenames: [filename, diskName],
                pairedFilename: pairedVideoFilename
            ) {
                identifiers[key] = existing
                await DeferredPhotoLibraryWriter.registerProjectPhoto(existing, key: key, capturedAt: job.creatorCapturedAt)
                continue
            }
            var publishedData = data
            if job.kind == .singlePhoto, key == "original", pairedVideoData == nil,
               let codec = job.photoCodec, codec != .raw, !job.backgroundOnly, job.regionalLUT == nil,
               job.nativeMetadata["resourceType"] != "photoProxy",
               let id = job.lutIdentifier, let intensity = job.standardIntensity {
                publishedData = CaptureMetadataSnapshot.taggingLookOriginal(data, identifier: id, intensity: intensity)
            }
            pending.append(PhotoSaveItem(
                key: key,
                data: publishedData,
                filename: filename,
                capturedAt: job.creatorCapturedAt,
                location: job.metadataSnapshot?.photoLibraryLocation,
                pairedVideoData: pairedVideoData,
                pairedVideoFilename: pairedVideoFilename,
                isDeferredProxy: job.nativeMetadata["resourceType"] == "photoProxy",
                saveFormat: job.metadataSnapshot?.saveFormat
            ))
        }

        if !pending.isEmpty {
            let batchIdentifiers: [String: String]
            var createdUnverified: [String: String] = [:]
            do {
                let batch = try await savePhotosBatchResult(pending)
                batchIdentifiers = batch.saved
                createdUnverified = batch.createdUnverified
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                batchIdentifiers = [:]
            }
            identifiers.merge(batchIdentifiers) { _, new in new }
            job.originalPhotoLibraryIdentifiers = identifiers
            for item in pending where batchIdentifiers[item.key] != nil {
                job.failures.removeValue(forKey: "original:\(item.key)")
            }
            if !batchIdentifiers.isEmpty {
                try Self.persist(job, at: directory)
                try Task.checkCancellation()
            }
            for item in pending where batchIdentifiers[item.key] == nil {
                do {
                    try Task.checkCancellation()
                    // RELREVIEW1124: adopt the asset the batch made but could not read back; never create it twice.
                    let identifier: String
                    if let unverified = createdUnverified[item.key], photoAssetExists(unverified) {
                        identifier = unverified
                        await DeferredPhotoLibraryWriter.registerProjectPhoto(unverified, key: item.key, capturedAt: item.capturedAt)
                    } else {
                        identifier = try await savePhoto(item)
                    }
                    identifiers[item.key] = identifier
                    job.originalPhotoLibraryIdentifiers = identifiers
                    job.failures.removeValue(forKey: "original:\(item.key)")
                    try Self.persist(job, at: directory)
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    job.failures["original:\(item.key)"] = String(describing: error)
                    firstError = firstError ?? error
                    try? Self.persist(job, at: directory)
                }
            }
        }
        job.originalPhotoLibraryIdentifiers = identifiers
        if identifiers.count == job.originalFiles.count,
           job.stage == .originalsPersisted {
            job.stage = .originalsSaved
        }
        try Self.persist(job, at: directory)
        if let firstError { throw firstError }
        return identifiers
    }

    func savePendingOriginals(for takeID: String, at directory: URL) async -> Bool {
        guard let validatedID = try? validatedTakeID(takeID) else { return false }
        await acquireTakeLock(validatedID)
        defer { releaseTakeLock(validatedID) }
        guard var job = try? Self.loadJob(at: directory) else { return false }
        do {
            _ = try await saveOriginals(&job, at: directory)
            job.failures.removeValue(forKey: "originalSave")
            try Self.persist(job, at: directory)
            return true
        } catch is CancellationError {
            try? Self.persist(job, at: directory)
            return false
        } catch {
            job.failures["originalSave"] = String(describing: error)
            try? Self.persist(job, at: directory)
            return false
        }
    }

    private func processPendingJob(
        jobID: String,
        at directory: URL,
        includeComposition: Bool,
        retryFailures: Bool = false,
        usesSoftwareRenderer: Bool = true
    ) async -> Bool {
        guard let validatedID = try? validatedTakeID(jobID) else { return false }
        await acquireTakeLock(validatedID)
        defer { releaseTakeLock(validatedID) }
        guard var job = try? Self.loadJob(at: directory) else { return false }
        guard !job.requiresNewCapture else { return false }
        if retryFailures, job.stage != .completed {
            job.stage = .originalsPersisted
            job.failures.removeAll()
            try? Self.persist(job, at: directory)
        }
        guard job.isRunnable else { return true }
        do {
            try Task.checkCancellation()
            if job.saveToPhotos {
                _ = try await saveOriginals(&job, at: directory)
                try Task.checkCancellation()
            }
            try Self.persist(job, at: directory)
            reportProgress(job.takeID, 0.1)
            try await CameraProcessingActivity.shared.waitUntilCaptureIdle()
            // AUDIT1113 B1: parked jobs stay failed (kept, retry by hand); others carry the marker while rendering.
            guard await admitPhotoProcessingAttempt(&job, at: directory) else { return false }
            defer { finishPhotoProcessingAttempt(at: directory) }
            try await process(
                job: &job,
                at: directory,
                includeComposition: includeComposition,
                usesSoftwareRenderer: usesSoftwareRenderer
            )
            try Task.checkCancellation()
            try Self.persist(job, at: directory)
            reportProgress(job.takeID, 1)
        } catch is CancellationError {
            try? Self.persist(job, at: directory)
            return false
        } catch {
            if job.stage == .processing {
                job.stage = .blocked
            }
            job.failures["processing"] = String(describing: error)
            await publishOriginalIfRetriesExhausted(&job, at: directory)
            try? Self.persist(job, at: directory)
        }
        if includeComposition {
            return job.stage == .completed
        }
        return job.stage != .blocked
            && priorityOutputsAreComplete(for: job, at: directory)
    }

    func queueItem(for job: DeferredPhotoJob) -> CaptureProcessingQueueItem {
        let saved = !job.originalKeys.isEmpty && job.originalKeys.allSatisfy { job.originalPhotoLibraryIdentifiers[$0] != nil }
        let active = activeTakeIDs.contains(job.takeID)
        let needsNewCapture = job.requiresNewCapture
        let reason = active ? nil : needsNewCapture
            ? String(localized: "Photos were captured more than 50 ms apart. Originals are preserved. Capture again to compose.")
            : job.failures.values.sorted().first
        let savingOriginals = !saved && job.saveToPhotos && job.storagePolicy == .originalAndProcessed
        let stage = job.stage == .completed ? "Completed" : active ? (savingOriginals ? "Saving Original" : "Processing Photo")
            : needsNewCapture ? "Capture Again"
            : job.stage == .blocked || reason != nil
                ? CaptureProcessingRetryState<String>.failureStage(after: Self.isParkedForInterruptions(job)
                    ? CaptureProcessingRetryState<String>.maximumAttempts   // AUDIT1113 B1: no automatic retry follows
                    : autoRetryAttempts.count(for: job.takeID)) : "Queued"
        return CaptureProcessingQueueItem(id: "photo:" + job.takeID, kind: "Photo", capturedAt: job.createdAt,
            originalsSaved: saved, stage: stage, reason: reason,
            canRetry: !active && !needsNewCapture && job.stage != .completed && (job.stage == .blocked || reason != nil), completed: job.stage == .completed,
            progressFraction: active ? takeProgress[job.takeID] : nil,
            isProcessing: active, canStart: !active && !needsNewCapture && job.stage != .completed, canDelete: !active,
            sourceCount: job.originalKeys.count,
            outputFormat: (job.photoCodec?.rawValue ?? job.outputFormat?.rawValue)?.uppercased(),
            operations: queueOperations(for: job), storagePolicy: job.storagePolicy, savesToPhotos: job.saveToPhotos,
            publishesOriginalsToPhotos: job.publishesOriginalsToPhotos,
            processingStartedAt: active ? activeTakeStartedAt[job.takeID] : nil)
    }

    func queueOperations(for job: DeferredPhotoJob) -> [CaptureProcessingOperation] {
        var result: [CaptureProcessingOperation] = [.init(kind: .encodePhoto)]
        if let request = job.compositionRequest {
            let dimensions = request.outputDimensions.map { "\($0.width) × \($0.height)" }
            result.append(.init(kind: .photoComposition, value: dimensions))
        }
        if job.lutIdentifier != "identity" && (job.standardIntensity ?? 0) > 0
            || job.lutConfiguration.map(Self.requestsLUT) == true || job.regionalLUT?.hasEffect == true {
            result.append(.init(kind: .colorGrading))
        }
        if job.hasPortraitEffectsConfiguration {
            let fNumber = job.portraitEffects?.effectiveApertureFNumber
            let effect = job.portraitLightingEffect ?? .natural
            let intensity = job.portraitLightingIntensity ?? 1
            if let fNumber {
                result.append(.init(
                    kind: .aperture,
                    value: "Portrait f/\(String(format: "%.1f", fNumber))"
                ))
            }
            if effect != .natural && intensity > 0 {
                result.append(.init(
                    kind: .portraitLighting,
                    value: "\(effect.rawValue) \(Int((intensity * 100).rounded()))%"
                ))
            }
        } else if let fNumber = job.softwareApertureFNumber {
            result.append(.init(kind: .aperture, value: String(format: "f/%.1f", fNumber)))
        }
        if job.auxiliaryFiles["pairedVideo"] != nil { result.append(.init(kind: .livePhoto)) }
        return result
    }

    // QUECTL1003: queued and failed photos share the existing per-take lock and checkpoints.
    func runQueueJob(_ takeID: String, mode: CaptureProcessingQueue.RunMode) async throws -> Bool {
        let id = try validatedTakeID(takeID)
        guard !activeTakeIDs.contains(id) else { return false }
        let directory = try jobDirectory(for: id, create: false)
        let job = try Self.loadJob(at: directory)
        if job.stage == .completed { return true }
        guard !job.requiresNewCapture else { return false }
        // AUDIT1113 B1: the user's Retry/Start is the one way out of parking; an automatic retry never unparks.
        if mode == .manual { resetPhotoProcessingAttempts(at: directory, takeID: id) }
        if mode == .automaticRetry, photoJobIsParked(at: directory) {
            // RELREVIEW1124: a parked job never renders on its own, but its original may still be missing from
            // Photos (the save at parking failed, e.g. no access then). Try only that, once per automatic retry.
            if job.saveToPhotos, job.publishesOriginalsToPhotos { _ = await savePendingOriginals(for: id, at: directory) }
            return false
        }
        if mode == .automaticRetry {
            guard queueItem(for: job).canRetry,
                  let attempt = autoRetryAttempts.reserveAttempt(for: id) else { return false }
            try await Task.sleep(for: .seconds(attempt.delaySeconds))
            try Task.checkCancellation()
        }
        // PHAPQ01010: foreground instance masks may use the hardware; background remains CPU-only.
        if mode == .automaticRetry {
            guard await MainActor.run(body: { UIApplication.shared.applicationState == .active }) else { return false }
            try Task.checkCancellation()
        }
        let software = await Self.usesSoftwareRendererForPriority()
        return await processPendingJob(jobID: id, at: directory, includeComposition: mode != .priorityRecovery,
                                       retryFailures: mode == .manual || mode == .automaticRetry,
                                       usesSoftwareRenderer: software)
    }

    #if SHOTGUIDE_RECORDING_ACCEPTANCE   // the type exists only in acceptance builds; Release failed to build without this
    // SOAK301005: a hardware fallback that captured sensors at different times
    // is a failed exact-composition case, not a lost-original case. Read its
    // owned, validated originals without changing or retrying the durable job.
    func longRunPhotoReadback(takeID: String) throws -> LongRunPhotoReadback? {
        let id = try validatedTakeID(takeID)
        let directory = try jobDirectory(for: id, create: false)
        let job = try Self.loadJob(at: directory)
        guard originalsAreComplete(for: job),
              priorityOutputsAreComplete(for: job, at: directory) else { return nil }
        let complete = job.stage == .completed
            && pendingOutputsAreComplete(for: job, at: directory, includeComposition: true)
        let unsupportedReason: String?
        if complete {
            unsupportedReason = nil
        } else if job.kind == .multiPhoto, job.stage == .blocked,
                  job.compositionRequest != nil, let take = job.multiPhotoTake,
                  Set(take.assets.map(\.role)) == Self.requiredCompositionRoles,
                  !Self.supportsExactComposition(take.plan),
                  let reason = job.failures["composition"], reason.hasPrefix("composition_blocked:") {
            unsupportedReason = reason
        } else {
            return nil
        }
        let originals = Array(job.originalPhotoLibraryIdentifiers.values).sorted()
        let derivatives = Array(job.derivativePhotoLibraryIdentifiers.values)
            + Array(job.compositionPhotoLibraryIdentifiers.values)
        return LongRunPhotoReadback(
            identifiers: Array(Set(originals + derivatives)).sorted(), originals: originals,
            derivatives: derivatives.sorted(), capturedAt: job.createdAt,
            fullContractCompleted: complete, unavailableCompositionReason: unsupportedReason
        )
    }
    #endif
}

extension DeferredPhotoProcessing {
    /// GLOW1114: one line per still that asked for the light effect. `milliseconds` is the step that drew it
    /// (with the look when `withLook`, since the two share one render); the size is read from the file header.
    static func recordLightEffect(_ effect: CameraLightEffect, applied: Bool, takeID: String, output: String,
                                  withLook: Bool, data: Data, milliseconds: Double) {
        var fields = effect.diagnosticFields
        fields["take_id"] = takeID
        fields["output"] = output
        fields["with_look"] = String(withLook)
        fields["render_ms"] = String(Int(milliseconds.rounded()))
        if let source = CGImageSourceCreateWithData(data as CFData, nil),
           let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let width = properties[kCGImagePropertyPixelWidth] as? Int,
           let height = properties[kCGImagePropertyPixelHeight] as? Int {
            fields["pixel_width"] = String(width)
            fields["pixel_height"] = String(height)
            fields["orientation"] = String((properties[kCGImagePropertyOrientation] as? Int) ?? 1)
        }
        CameraDiagnostics.shared.record(applied ? "light_effect_applied" : "light_effect_failed", fields: fields)
    }
}

extension DeferredPhotoProcessing {
    /// PHOTOLOSS1118: a render that keeps throwing leaves a final-only job `.blocked` with its original only in
    /// app storage. Once the automatic retries (`CaptureProcessingRetryState.maximumAttempts`) are used up, the
    /// original goes to Photos, as a job parked for crashing does (`admitPhotoProcessingAttempt`). A manual
    /// Retry still renders the processed still afterwards.
    func publishOriginalIfRetriesExhausted(_ job: inout DeferredPhotoJob, at directory: URL) async {
        guard job.stage == .blocked, job.saveToPhotos, !job.publishesOriginalsToPhotos,
              !autoRetryAttempts.canRetry(job.takeID) else { return }
        await publishOriginalNow(&job, at: directory)
    }

    /// REVIEW1117-SAVE Q2 (user): a Merge that can never be made (not exact, over 50 ms) blocks the job before any lens
    /// still is rendered. A final-only take with nothing in Photos yet has no other way to reach it, so its originals
    /// are published. A take whose lens stills already went to Photos in the priority pass keeps them as its result.
    func publishOriginalForBlockedComposition(_ job: inout DeferredPhotoJob, at directory: URL) async {
        guard job.stage == .blocked, job.saveToPhotos, !job.publishesOriginalsToPhotos,
              job.derivativePhotoLibraryIdentifiers.isEmpty, job.compositionPhotoLibraryIdentifiers.isEmpty else { return }
        await publishOriginalNow(&job, at: directory)
    }

    private func publishOriginalNow(_ job: inout DeferredPhotoJob, at directory: URL) async {
        job.publishOriginalToPhotos = true
        do {
            _ = try await saveOriginals(&job, at: directory)
            job.failures.removeValue(forKey: "originalSave")
        } catch {
            if !(error is CancellationError) { job.failures["originalSave"] = String(describing: error) }
        }
        CameraDiagnostics.shared.record("photo_job_failed_original_published", fields: [
            "job": job.takeID,
            "originals_saved": String(!job.originalKeys.isEmpty
                && job.originalKeys.allSatisfy { job.originalPhotoLibraryIdentifiers[$0] != nil })
        ])
    }

    /// CODEREV1107 G2-23: header-only aspect check so 4:3 depth/matte maps are not stretched
    /// onto aspect-cropped (1:1, 16:9) portrait/aperture photos.
    nonisolated static func imageAspectRatioMatches(_ first: Data, _ second: Data) -> Bool {
        func aspectRatio(of data: Data) -> Double? {
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let width = (props[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue,
                  let height = (props[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue,
                  width > 0, height > 0 else { return nil }
            let longEdge = max(width, height)
            let shortEdge = min(width, height)
            return longEdge / shortEdge
        }
        guard let a = aspectRatio(of: first), let b = aspectRatio(of: second) else { return true }
        return abs(a - b) <= 0.03
    }
}
