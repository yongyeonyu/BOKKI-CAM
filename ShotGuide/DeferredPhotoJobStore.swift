import CameraContracts
import CameraCore
import CameraMediaProcessing
import Foundation
import LUTKit

/// SPEED11130: a look's cube as it is written into a queued job. The plain `CubeLUT` coding writes every lattice
/// value as a JSON object (33³ look: 1.8 MB, about 0.5 s each way on a Mac, once per photo and once per video
/// journal checkpoint). This keeps the same keys but stores the values as packed little-endian Float32 triples
/// (base64), which round-trips the same floats bit for bit. A journal written before this change, with a
/// `values` array, still decodes.
struct CompactCubeLUT: Codable, Sendable {
    let cube: CubeLUT

    init(_ cube: CubeLUT) { self.cube = cube }

    private enum CodingKeys: String, CodingKey { case descriptor, title, domainMinimum, domainMaximum, packedValues }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        guard values.contains(.packedValues) else {
            cube = try CubeLUT(from: decoder)
            return
        }
        // REVIEW1130: the descriptor first, so the packed bytes are checked against the size it states before any
        // lattice is allocated (a damaged journal cannot ask for a huge reserve).
        let descriptor = try values.decode(LUTDescriptor.self, forKey: .descriptor)
        let packed = try values.decode(Data.self, forKey: .packedValues)
        let byteCount = Self.expectedValueCount(for: descriptor)?.multipliedReportingOverflow(by: 12)
        guard let byteCount, !byteCount.overflow, byteCount.partialValue == packed.count else {
            throw DecodingError.dataCorruptedError(forKey: .packedValues, in: values,
                                                   debugDescription: "packed cube values do not match the cube size")
        }
        var lattice: [LUTRGBFloat] = []
        lattice.reserveCapacity(packed.count / 12)
        try packed.withUnsafeBytes { raw in
            for base in stride(from: 0, to: raw.count, by: 12) {
                func component(_ offset: Int) -> Float {
                    Float(bitPattern: UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: base + offset, as: UInt32.self)))
                }
                lattice.append(try LUTRGBFloat(red: component(0), green: component(4), blue: component(8)))
            }
        }
        cube = try CubeLUT(descriptor: descriptor,
                           title: try values.decodeIfPresent(String.self, forKey: .title),
                           domainMinimum: try values.decode(LUTRGB.self, forKey: .domainMinimum),
                           domainMaximum: try values.decode(LUTRGB.self, forKey: .domainMaximum),
                           values: lattice)
    }

    /// The value count `CubeLUT.init` requires for this descriptor; nil for a size it would reject.
    static func expectedValueCount(for descriptor: LUTDescriptor) -> Int? {
        guard descriptor.size >= 2 else { return nil }
        switch descriptor.dimension {
        case .oneD:
            return descriptor.size
        case .threeD:
            let square = descriptor.size.multipliedReportingOverflow(by: descriptor.size)
            let cube = square.partialValue.multipliedReportingOverflow(by: descriptor.size)
            return square.overflow || cube.overflow ? nil : cube.partialValue
        }
    }

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(cube.descriptor, forKey: .descriptor)
        try values.encodeIfPresent(cube.title, forKey: .title)
        try values.encode(cube.domainMinimum, forKey: .domainMinimum)
        try values.encode(cube.domainMaximum, forKey: .domainMaximum)
        var packed = Data(count: cube.values.count * 12)
        packed.withUnsafeMutableBytes { (bytes: UnsafeMutableRawBufferPointer) in
            for (i, value) in cube.values.enumerated() {
                let base = i * 12
                bytes.storeBytes(of: value.red.bitPattern.littleEndian, toByteOffset: base, as: UInt32.self)
                bytes.storeBytes(of: value.green.bitPattern.littleEndian, toByteOffset: base + 4, as: UInt32.self)
                bytes.storeBytes(of: value.blue.bitPattern.littleEndian, toByteOffset: base + 8, as: UInt32.self)
            }
        }
        try values.encode(packed, forKey: .packedValues)
    }
}

// RFC0061006: Keep the existing manifest codec and defaults with its durable file boundary.
enum DeferredPhotoJobKind: String, Codable, Sendable {
    case multiPhoto
    case singlePhoto
}

enum DeferredPhotoJobStage: String, Codable, Sendable {
    case originalsPersisted
    case originalsSaved
    case processing
    case outputsPersisted
    case completed
    case blocked
}

struct DeferredPhotoJobManifest: Codable, Sendable {
    static let currentSchemaVersion = 3

    let schemaVersion: Int
    let kind: DeferredPhotoJobKind
    let takeID: String
    let multiPhotoTake: MultiPhotoTake?
    let phaseTimings: [MultiPhotoPhaseTiming]
    let lutConfiguration: MultiPhotoLUTConfiguration?
    let outputFormat: MultiPhotoOutputFormat?
    let compositionRequest: MultiPhotoCompositionRequest?
    let photoCodec: PhotoCodec?
    let lutIdentifier: String?
    let backgroundOnly: Bool
    let standardIntensity: Double?
    let metadataSnapshot: CaptureMetadataSnapshot?
    let nativeMetadata: [String: String]
    let originalFiles: [String: String]
    let auxiliaryFiles: [String: String]
    var lutFile: String?
    let saveToPhotos: Bool
    let createdAt: Date
    // ISO 8601 in legacy checkpoints drops fractional seconds. Preserve the capture
    // order for Creator without changing legacy filename or lookup semantics.
    private let creatorTime: Double?
    var creatorCapturedAt: Date {
        guard let creatorTime, abs(creatorTime - createdAt.timeIntervalSince1970) < 1 else { return createdAt }
        return Date(timeIntervalSince1970: creatorTime)
    }
    var storagePolicy: CaptureOutputStoragePolicy
    /// nil preserves the pre-intent original-first Photos behavior.
    var publishOriginalToPhotos: Bool?
    let regionalLUT: RegionLUTSnapshot?
    /// APRALL2801: requested software depth-of-field f-number, nil when the
    /// effect is off. Applied as a masked background blur during processing.
    let softwareApertureFNumber: Double?
    /// PORTRA1003: portrait-only controls, independent from the generic
    /// photo software-aperture path.
    let portraitEffects: PortraitEffectsConfiguration?
    let portraitLightingEffect: PortraitLightingEffect?
    let portraitLightingIntensity: Double?
    let legacyOutputStoragePolicy: String?
    /// GLOW1114: the Light effect (Glow or Starlight) chosen at the shutter; nil when off. Drawn right
    /// after the look on every processed still of the job.
    let lightEffect: CameraLightEffect?

    var derivativeFiles: [String: String]
    /// GLOW1114: per-lens looked stills without the light effect, the Merge composite's inputs (the effect
    /// is drawn once on the composite instead of on each lens).
    var lightEffectBaseFiles: [String: String]
    var derivativePairedVideoFiles: [String: String]
    var compositionFiles: [String: String]
    var originalPhotoLibraryIdentifiers: [String: String]
    var derivativePhotoLibraryIdentifiers: [String: String]
    var compositionPhotoLibraryIdentifiers: [String: String]
    var failures: [String: String]
    var stage: DeferredPhotoJobStage
    var missingLUTIdentifier: String?

    var isRunnable: Bool {
        stage != .completed && (stage != .blocked || missingLUTIdentifier != nil)
    }

    // PHAPQ01010: retain failed journals and originals, without repeating an immutable failure.
    var requiresNewCapture: Bool {
        kind == .multiPhoto && stage == .blocked
            && DeferredPhotoFailurePolicy.requiresNewCapture(failures)
    }

    var originalKeys: [String] {
        originalFiles.keys.sorted()
    }

    var publishesOriginalsToPhotos: Bool {
        publishOriginalToPhotos ?? true
    }

    init(
        kind: DeferredPhotoJobKind,
        takeID: String,
        multiPhotoTake: MultiPhotoTake? = nil,
        phaseTimings: [MultiPhotoPhaseTiming] = [],
        lutConfiguration: MultiPhotoLUTConfiguration? = nil,
        outputFormat: MultiPhotoOutputFormat? = nil,
        compositionRequest: MultiPhotoCompositionRequest? = nil,
        photoCodec: PhotoCodec? = nil,
        lutIdentifier: String? = nil,
        backgroundOnly: Bool = false,
        standardIntensity: Double? = nil,
        metadataSnapshot: CaptureMetadataSnapshot?,
        nativeMetadata: [String: String] = [:],
        originalFiles: [String: String],
        auxiliaryFiles: [String: String] = [:],
        lutFile: String?,
        saveToPhotos: Bool,
        createdAt: Date,
        storagePolicy: CaptureOutputStoragePolicy = .processedOnly,
        publishOriginalToPhotos: Bool? = nil,
        regionalLUT: RegionLUTSnapshot? = nil,
        softwareApertureFNumber: Double? = nil,
        portraitEffects: PortraitEffectsConfiguration? = nil,
        portraitLightingEffect: PortraitLightingEffect? = nil,
        portraitLightingIntensity: Double? = nil,
        legacyOutputStoragePolicy: String? = nil,
        lightEffect: CameraLightEffect? = nil,
        lightEffectBaseFiles: [String: String] = [:],
        derivativeFiles: [String: String] = [:],
        derivativePairedVideoFiles: [String: String] = [:],
        compositionFiles: [String: String] = [:],
        originalPhotoLibraryIdentifiers: [String: String] = [:],
        derivativePhotoLibraryIdentifiers: [String: String] = [:],
        compositionPhotoLibraryIdentifiers: [String: String] = [:],
        failures: [String: String] = [:],
        stage: DeferredPhotoJobStage = .originalsPersisted,
        missingLUTIdentifier: String? = nil
    ) {
        self.schemaVersion = Self.currentSchemaVersion
        self.kind = kind
        self.takeID = takeID
        self.multiPhotoTake = multiPhotoTake
        self.phaseTimings = phaseTimings
        self.lutConfiguration = lutConfiguration
        self.outputFormat = outputFormat
        self.compositionRequest = compositionRequest
        self.photoCodec = photoCodec
        self.lutIdentifier = lutIdentifier
        self.backgroundOnly = backgroundOnly
        self.standardIntensity = standardIntensity.map { min(max($0.isFinite ? $0 : 0, 0), 1) }
        self.metadataSnapshot = metadataSnapshot
        self.nativeMetadata = nativeMetadata
        self.originalFiles = originalFiles
        self.auxiliaryFiles = auxiliaryFiles
        self.lutFile = lutFile
        self.saveToPhotos = saveToPhotos
        self.createdAt = createdAt
        self.creatorTime = createdAt.timeIntervalSince1970
        self.storagePolicy = storagePolicy
        self.publishOriginalToPhotos = publishOriginalToPhotos
        self.regionalLUT = regionalLUT
        self.softwareApertureFNumber = softwareApertureFNumber
        self.portraitEffects = portraitEffects
        self.portraitLightingEffect = portraitLightingEffect
        self.portraitLightingIntensity = portraitLightingIntensity.map {
            min(max($0.isFinite ? $0 : 0, 0), 1)
        }
        self.legacyOutputStoragePolicy = legacyOutputStoragePolicy
        self.lightEffect = lightEffect.flatMap { $0.isEmpty ? nil : $0 }
        self.lightEffectBaseFiles = lightEffectBaseFiles
        self.derivativeFiles = derivativeFiles
        self.derivativePairedVideoFiles = derivativePairedVideoFiles
        self.compositionFiles = compositionFiles
        self.originalPhotoLibraryIdentifiers = originalPhotoLibraryIdentifiers
        self.derivativePhotoLibraryIdentifiers = derivativePhotoLibraryIdentifiers
        self.compositionPhotoLibraryIdentifiers = compositionPhotoLibraryIdentifiers
        self.failures = failures
        self.stage = stage
        self.missingLUTIdentifier = missingLUTIdentifier
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, kind, takeID, multiPhotoTake, phaseTimings
        case lutConfiguration, outputFormat, compositionRequest, photoCodec
        case lutIdentifier, backgroundOnly, standardIntensity, metadataSnapshot, nativeMetadata
        case originalFiles, auxiliaryFiles, lutFile, saveToPhotos, createdAt, creatorTime
        case storagePolicy, publishOriginalToPhotos, regionalLUT, legacyOutputStoragePolicy
        case softwareApertureFNumber, portraitEffects, portraitLightingEffect
        case portraitLightingIntensity
        case lightEffect, lightEffectBaseFiles
        case derivativeFiles, derivativePairedVideoFiles, compositionFiles
        case originalPhotoLibraryIdentifiers, derivativePhotoLibraryIdentifiers
        case compositionPhotoLibraryIdentifiers, failures, stage, missingLUTIdentifier
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try values.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        guard schemaVersion <= Self.currentSchemaVersion else {
            throw DeferredPhotoProcessingError.unsupportedSchemaVersion(schemaVersion)
        }
        kind = try values.decode(DeferredPhotoJobKind.self, forKey: .kind)
        takeID = try values.decode(String.self, forKey: .takeID)
        multiPhotoTake = try values.decodeIfPresent(MultiPhotoTake.self, forKey: .multiPhotoTake)
        phaseTimings = try values.decodeIfPresent([MultiPhotoPhaseTiming].self, forKey: .phaseTimings) ?? []
        lutConfiguration = try values.decodeIfPresent(MultiPhotoLUTConfiguration.self, forKey: .lutConfiguration)
        outputFormat = try values.decodeIfPresent(MultiPhotoOutputFormat.self, forKey: .outputFormat)
        compositionRequest = try values.decodeIfPresent(MultiPhotoCompositionRequest.self, forKey: .compositionRequest)
        photoCodec = try values.decodeIfPresent(PhotoCodec.self, forKey: .photoCodec)
        lutIdentifier = try values.decodeIfPresent(String.self, forKey: .lutIdentifier)
        backgroundOnly = try values.decodeIfPresent(Bool.self, forKey: .backgroundOnly) ?? false
        standardIntensity = try values.decodeIfPresent(Double.self, forKey: .standardIntensity)
        metadataSnapshot = try values.decodeIfPresent(CaptureMetadataSnapshot.self, forKey: .metadataSnapshot)
        nativeMetadata = try values.decodeIfPresent([String: String].self, forKey: .nativeMetadata) ?? [:]
        originalFiles = try values.decodeIfPresent([String: String].self, forKey: .originalFiles) ?? [:]
        auxiliaryFiles = try values.decodeIfPresent([String: String].self, forKey: .auxiliaryFiles) ?? [:]
        lutFile = try values.decodeIfPresent(String.self, forKey: .lutFile)
        saveToPhotos = try values.decodeIfPresent(Bool.self, forKey: .saveToPhotos) ?? true
        createdAt = try values.decodeIfPresent(Date.self, forKey: .createdAt) ?? .distantPast
        creatorTime = try values.decodeIfPresent(Double.self, forKey: .creatorTime)
        let decodedSchema = schemaVersion
        storagePolicy = try values.decodeIfPresent(
            CaptureOutputStoragePolicy.self,
            forKey: .storagePolicy
        ) ?? Self.legacyDefaultStoragePolicy(for: decodedSchema)
        publishOriginalToPhotos = try values.decodeIfPresent(Bool.self, forKey: .publishOriginalToPhotos)
        regionalLUT = try values.decodeIfPresent(RegionLUTSnapshot.self, forKey: .regionalLUT)
        softwareApertureFNumber = try values.decodeIfPresent(Double.self, forKey: .softwareApertureFNumber)
        portraitEffects = try values.decodeIfPresent(
            PortraitEffectsConfiguration.self,
            forKey: .portraitEffects
        )
        portraitLightingEffect = try values.decodeIfPresent(
            PortraitLightingEffect.self,
            forKey: .portraitLightingEffect
        )
        portraitLightingIntensity = try values.decodeIfPresent(
            Double.self,
            forKey: .portraitLightingIntensity
        ).map { min(max($0.isFinite ? $0 : 0, 0), 1) }
        legacyOutputStoragePolicy = try values.decodeIfPresent(
            String.self,
            forKey: .legacyOutputStoragePolicy
        )
        // GLOW1114: absent in jobs written before the effect; a value this build cannot read is treated as off.
        lightEffect = ((try? values.decodeIfPresent(CameraLightEffect.self, forKey: .lightEffect)) ?? nil)
            .flatMap { $0.isEmpty ? nil : $0 }
        lightEffectBaseFiles = try values.decodeIfPresent([String: String].self, forKey: .lightEffectBaseFiles) ?? [:]
        derivativeFiles = try values.decodeIfPresent([String: String].self, forKey: .derivativeFiles) ?? [:]
        derivativePairedVideoFiles = try values.decodeIfPresent(
            [String: String].self,
            forKey: .derivativePairedVideoFiles
        ) ?? [:]
        compositionFiles = try values.decodeIfPresent([String: String].self, forKey: .compositionFiles) ?? [:]
        originalPhotoLibraryIdentifiers = try values.decodeIfPresent(
            [String: String].self,
            forKey: .originalPhotoLibraryIdentifiers
        ) ?? [:]
        derivativePhotoLibraryIdentifiers = try values.decodeIfPresent(
            [String: String].self,
            forKey: .derivativePhotoLibraryIdentifiers
        ) ?? [:]
        compositionPhotoLibraryIdentifiers = try values.decodeIfPresent(
            [String: String].self,
            forKey: .compositionPhotoLibraryIdentifiers
        ) ?? [:]
        failures = try values.decodeIfPresent([String: String].self, forKey: .failures) ?? [:]
        stage = try values.decodeIfPresent(DeferredPhotoJobStage.self, forKey: .stage) ?? .originalsPersisted
        missingLUTIdentifier = try values.decodeIfPresent(String.self, forKey: .missingLUTIdentifier)
    }

    static func legacyDefaultStoragePolicy(for schemaVersion: Int) -> CaptureOutputStoragePolicy {
        schemaVersion >= currentSchemaVersion ? .processedOnly : .originalAndProcessed
    }

    var expectedDerivativeKeys: [String] {
        switch kind {
        case .multiPhoto:
            guard let configuration = lutConfiguration else { return [] }
            return storagePolicy == .processedOnly || DeferredPhotoFilePolicy.requestsLUT(configuration)
                || lightEffect != nil   // GLOW1114
                ? originalKeys
                : []
        case .singlePhoto:
            guard let intensity = standardIntensity else {
                return storagePolicy == .processedOnly ? ["processed"] : []
            }
            let requestsLUT = (lutIdentifier.map {
                DeferredPhotoFilePolicy.requestsLUT(
                    intensity: intensity,
                    identifier: $0
                )
            } ?? (intensity.isFinite && intensity > 0))
                || regionalLUT?.hasEffect == true
            let requestsAperture = softwareApertureFNumber.map {
                SoftwareApertureRenderer.hasEffect(fNumber: $0)
            } ?? false
            return storagePolicy == .processedOnly || requestsLUT || requiresPortraitRender || requestsAperture
                || lightEffect != nil   // GLOW1114
                ? ["processed"] : []
        }
    }

    var expectedCompositionKeys: [String] {
        compositionRequest.map { [$0.targetFOV.rawValue] } ?? []
    }

    var publishedDerivativeKeys: [String] {
        expectedDerivativeKeys   // OUTDEF1102: saved alongside any composition, in every setting
    }

    var hasPortraitEffectsConfiguration: Bool {
        portraitEffects != nil || portraitLightingEffect != nil
    }

    var requiresPortraitRender: Bool {
        if let portraitEffects {
            return portraitEffects.requiresRendering(
                lighting: portraitLightingEffect ?? .natural,
                intensity: portraitLightingIntensity ?? 1
            )
        }
        guard let portraitLightingEffect else { return false }
        let intensity = portraitLightingIntensity ?? 1
        return portraitLightingEffect != .natural && intensity.isFinite && intensity > 0
    }
}

// All production calls remain synchronous inside the existing processing actor.
struct DeferredPhotoJobStore {
    typealias DeferredPhotoJob = DeferredPhotoJobManifest
    private let applicationSupportDirectory: URL?

    init(applicationSupportDirectory: URL? = nil) {
        self.applicationSupportDirectory = applicationSupportDirectory
    }

    func jobDirectories() -> [URL]? {
        guard let root = try? jobRoot(create: false),
              let directories = try? FileManager.default.contentsOfDirectory(
                  at: root,
                  includingPropertiesForKeys: [.isDirectoryKey],
                  options: [.skipsHiddenFiles]
              ) else { return nil }
        return directories.filter {
            (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
        }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    func jobDirectory(for takeID: String, create: Bool) throws -> URL {
        let root = try jobRoot(create: create)
        let directory = root.appendingPathComponent(try validatedTakeID(takeID), isDirectory: true)
        if create {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try Self.protect(directory)
        }
        guard create || FileManager.default.fileExists(atPath: directory.path) else {
            throw DeferredPhotoProcessingError.missingJob(takeID)
        }
        return directory
    }

    func jobRoot(create: Bool) throws -> URL {
        let applicationSupport: URL
        if let applicationSupportDirectory {
            applicationSupport = applicationSupportDirectory
        } else {
            applicationSupport = try FileManager.default.url(
                for: .applicationSupportDirectory,
                in: .userDomainMask,
                appropriateFor: nil,
                create: create
            )
        }
        let root = applicationSupport
            .appendingPathComponent("ShotGuide", isDirectory: true)
            .appendingPathComponent("DeferredPhotos", isDirectory: true)
        if create {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try Self.protect(root)
        }
        return root
    }

    func legacyPendingRoot() throws -> URL {
        let applicationSupport: URL
        if let applicationSupportDirectory {
            applicationSupport = applicationSupportDirectory
        } else {
            applicationSupport = try FileManager.default.url(
                for: .applicationSupportDirectory,
                in: .userDomainMask,
                appropriateFor: nil,
                create: false
            )
        }
        return applicationSupport
            .appendingPathComponent("ShotGuide", isDirectory: true)
            .appendingPathComponent("MultiPhoto", isDirectory: true)
            .appendingPathComponent("Pending", isDirectory: true)
    }

    func validatedTakeID(_ takeID: String) throws -> String {
        guard DeferredPhotoFilePolicy.isValidTakeID(takeID) else {
            throw DeferredPhotoProcessingError.invalidTakeID
        }
        return takeID
    }

    func safeFilename(_ value: String) -> String {
        DeferredPhotoFilePolicy.safeFilename(value)
    }

    static func isSafeFilenameScalar(_ scalar: Unicode.Scalar) -> Bool {
        DeferredPhotoFilePolicy.isSafeFilenameScalar(scalar)
    }

    static func validatedRelativePath(_ path: String) throws -> String {
        guard DeferredPhotoFilePolicy.isValidRelativePath(path) else {
            throw DeferredPhotoProcessingError.invalidJob("path")
        }
        return path
    }

    static func persist(_ job: DeferredPhotoJob, at directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(job)
        let manifest = directory.appendingPathComponent("manifest.json")
        // IP11V1013A: an unchanged checkpoint must not rewrite completed takes.
        // Keep protection updates while avoiding atomic IO and timestamp churn.
        if (try? Data(contentsOf: manifest, options: .mappedIfSafe)) != data {
            try write(data, to: manifest)
        } else {
            try protect(manifest)
        }
        try protect(directory)
    }

    static func loadJob(at directory: URL) throws -> DeferredPhotoJob {
        let url = directory.appendingPathComponent("manifest.json")
        guard let data = try? Data(contentsOf: url) else {
            throw DeferredPhotoProcessingError.invalidJob(directory.lastPathComponent)
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(DeferredPhotoJob.self, from: data)
    }

    static func persistLUT(_ cube: CubeLUT, in directory: URL) throws -> String {
        let relativePath = "lut/\(safeStaticFilename(cube.descriptor.identifier)).cube.json"
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try write(
            encoder.encode(CompactCubeLUT(cube)),   // SPEED11130
            to: directory.appendingPathComponent(relativePath)
        )
        return relativePath
    }

    static func loadLUT(at relativePath: String, directory: URL) throws -> CubeLUT {
        let safePath = try validatedRelativePath(relativePath)
        let data = try Data(contentsOf: directory.appendingPathComponent(safePath), options: .mappedIfSafe)
        return try JSONDecoder().decode(CompactCubeLUT.self, from: data).cube   // SPEED11130: reads both layouts
    }

    static func write(_ data: Data, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
        try protect(url.deletingLastPathComponent())
        try protect(url)
    }

    static func protect(_ url: URL) throws {
        #if os(iOS)
        try FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
            ofItemAtPath: url.path
        )
        #endif
    }

    static func loadFiles(_ files: [String: String], from directory: URL) throws -> [String: Data] {
        var result: [String: Data] = [:]
        for (key, relativePath) in files {
            let safePath = try validatedRelativePath(relativePath)
            let data = try Data(
                contentsOf: directory.appendingPathComponent(safePath),
                options: .mappedIfSafe
            )
            guard !data.isEmpty else {
                throw DeferredPhotoProcessingError.missingOriginalData
            }
            result[key] = data
        }
        return result
    }

    static func optionalData(at relativePath: String, in directory: URL) -> Data? {
        guard let safePath = try? validatedRelativePath(relativePath) else { return nil }
        guard let data = try? Data(
            contentsOf: directory.appendingPathComponent(safePath),
            options: .mappedIfSafe
        ), !data.isEmpty else { return nil }
        return data
    }

    static func fileExists(_ relativePath: String, in directory: URL) -> Bool {
        guard let safePath = try? validatedRelativePath(relativePath) else { return false }
        let url = directory.appendingPathComponent(safePath)
        guard FileManager.default.fileExists(atPath: url.path),
              let values = try? url.resourceValues(forKeys: [.fileSizeKey]),
              let size = values.fileSize else { return false }
        return size > 0
    }

    static func persistLegacyLUTSnapshot(
        requestedIdentifier: String?,
        from legacyDirectory: URL,
        to destination: URL
    ) throws -> String? {
        guard let requestedIdentifier else { return nil }
        let snapshotURL = legacyDirectory.appendingPathComponent("lut-snapshot.json")
        guard FileManager.default.fileExists(atPath: snapshotURL.path) else { return nil }
        let snapshotData = try Data(contentsOf: snapshotURL, options: .mappedIfSafe)
        let cube = try JSONDecoder().decode(CubeLUT.self, from: snapshotData)
        guard cube.descriptor.identifier == requestedIdentifier else {
            throw DeferredPhotoProcessingError.missingLUT(requestedIdentifier)
        }
        return try persistLUT(cube, in: destination)
    }

    func moveLegacyDirectoryAside(_ directory: URL, takeID: String) {
        let destination = directory.deletingLastPathComponent()
            .appendingPathComponent(".migrated-\(safeFilename(takeID))", isDirectory: true)
        guard !FileManager.default.fileExists(atPath: destination.path) else { return }
        try? FileManager.default.moveItem(at: directory, to: destination)
    }

    static func safeStaticFilename(_ value: String) -> String {
        DeferredPhotoFilePolicy.safeFilename(value)
    }

}
