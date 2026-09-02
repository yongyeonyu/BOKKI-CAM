import CameraContracts
import Foundation

public enum DeviceCapabilityVerificationStatus: String, Codable, Equatable, Sendable {
    case verified
    case unverified
}

/// Static camera metadata is a role/type hint only.  Runtime AVFoundation
/// discovery remains authoritative for the physical device and its formats.
public struct DeviceCameraDescriptor: Codable, Equatable, Sendable {
    public let id: String
    public let role: MultiCameraRole
    public let position: CameraPosition
    public let sensorKind: String
    public let deviceType: String
    public let isVirtualDevice: Bool

    public init(
        id: String,
        role: MultiCameraRole,
        position: CameraPosition,
        sensorKind: String,
        deviceType: String,
        isVirtualDevice: Bool = false
    ) {
        self.id = id
        self.role = role
        self.position = position
        self.sensorKind = sensorKind
        self.deviceType = deviceType
        self.isVirtualDevice = isVirtualDevice
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case role
        case position
        case sensorKind
        case deviceType
        case isVirtualDevice
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try values.decode(String.self, forKey: .id),
            role: try values.decode(MultiCameraRole.self, forKey: .role),
            position: try values.decode(CameraPosition.self, forKey: .position),
            sensorKind: try values.decode(String.self, forKey: .sensorKind),
            deviceType: try values.decode(String.self, forKey: .deviceType),
            isVirtualDevice: try values.decodeIfPresent(Bool.self, forKey: .isVirtualDevice)
                ?? false
        )
    }
}

public struct DeviceResourceProfile: Codable, Equatable, Sendable {
    public let profileID: String
    public let marketingName: String
    public let productFamily: String
    public let minimumOS: String
    public let verificationStatus: DeviceCapabilityVerificationStatus
    public let verificationEvidence: [String]
    public let machineIdentifiers: [String]
    public let processor: String
    public let performanceCoreCount: Int
    public let efficiencyCoreCount: Int
    public let gpuCoreCount: Int
    public let neuralEngineCoreCount: Int
    public let storageClass: String
    public let hardwareVideoCodecs: [String]
    public let cameraRoles: [MultiCameraRole]
    public let preferredBufferedFrames: Int
    public let cacheMemoryFraction: Double
    public let runtimeProbeRequired: Bool
    public let resourceClass: String
    public let estimatedPhysicalMemoryBytes: UInt64?
    public let cameras: [DeviceCameraDescriptor]
    public let auxiliarySensorKinds: [String]
    public let recommendedCaptureProfiles: [String]

    public init(
        machineIdentifiers: [String],
        processor: String,
        performanceCoreCount: Int,
        efficiencyCoreCount: Int,
        gpuCoreCount: Int,
        neuralEngineCoreCount: Int,
        storageClass: String,
        hardwareVideoCodecs: [String],
        cameraRoles: [MultiCameraRole],
        preferredBufferedFrames: Int,
        cacheMemoryFraction: Double,
        runtimeProbeRequired: Bool,
        resourceClass: String = "unknown",
        estimatedPhysicalMemoryBytes: UInt64? = nil,
        profileID: String? = nil,
        marketingName: String = "",
        productFamily: String = "",
        minimumOS: String = "iOS/iPadOS 26",
        verificationStatus: DeviceCapabilityVerificationStatus = .unverified,
        verificationEvidence: [String] = [],
        cameras: [DeviceCameraDescriptor] = [],
        auxiliarySensorKinds: [String] = [],
        recommendedCaptureProfiles: [String] = ["photo", "video"]
    ) {
        let fallbackProfileID = machineIdentifiers.joined(separator: "_")
        if let profileID, !profileID.isEmpty {
            self.profileID = profileID
        } else {
            self.profileID = fallbackProfileID
        }
        self.marketingName = marketingName
        self.productFamily = productFamily
        self.minimumOS = minimumOS
        self.verificationStatus = verificationStatus
        self.verificationEvidence = verificationEvidence
        self.machineIdentifiers = machineIdentifiers
        self.processor = processor
        self.performanceCoreCount = performanceCoreCount
        self.efficiencyCoreCount = efficiencyCoreCount
        self.gpuCoreCount = gpuCoreCount
        self.neuralEngineCoreCount = neuralEngineCoreCount
        self.storageClass = storageClass
        self.hardwareVideoCodecs = hardwareVideoCodecs
        self.cameraRoles = cameraRoles
        self.preferredBufferedFrames = preferredBufferedFrames
        self.cacheMemoryFraction = cacheMemoryFraction
        self.runtimeProbeRequired = runtimeProbeRequired
        self.resourceClass = resourceClass
        self.estimatedPhysicalMemoryBytes = estimatedPhysicalMemoryBytes
        self.cameras = cameras
        self.auxiliarySensorKinds = auxiliarySensorKinds
        self.recommendedCaptureProfiles = recommendedCaptureProfiles
    }

    private enum CodingKeys: String, CodingKey {
        case profileID
        case marketingName
        case productFamily
        case minimumOS
        case verificationStatus
        case verificationEvidence
        case machineIdentifiers
        case processor
        case performanceCoreCount
        case efficiencyCoreCount
        case gpuCoreCount
        case neuralEngineCoreCount
        case storageClass
        case hardwareVideoCodecs
        case cameraRoles
        case preferredBufferedFrames
        case cacheMemoryFraction
        case runtimeProbeRequired
        case resourceClass
        case estimatedPhysicalMemoryBytes
        case cameras
        case auxiliarySensorKinds
        case recommendedCaptureProfiles
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let machineIdentifiers = try values.decode([String].self, forKey: .machineIdentifiers)
        self.init(
            machineIdentifiers: machineIdentifiers,
            processor: try values.decode(String.self, forKey: .processor),
            performanceCoreCount: try values.decode(Int.self, forKey: .performanceCoreCount),
            efficiencyCoreCount: try values.decode(Int.self, forKey: .efficiencyCoreCount),
            gpuCoreCount: try values.decode(Int.self, forKey: .gpuCoreCount),
            neuralEngineCoreCount: try values.decode(Int.self, forKey: .neuralEngineCoreCount),
            storageClass: try values.decode(String.self, forKey: .storageClass),
            hardwareVideoCodecs: try values.decode([String].self, forKey: .hardwareVideoCodecs),
            cameraRoles: try values.decode([MultiCameraRole].self, forKey: .cameraRoles),
            preferredBufferedFrames: try values.decode(Int.self, forKey: .preferredBufferedFrames),
            cacheMemoryFraction: try values.decode(Double.self, forKey: .cacheMemoryFraction),
            runtimeProbeRequired: try values.decode(Bool.self, forKey: .runtimeProbeRequired),
            resourceClass: try values.decode(String.self, forKey: .resourceClass),
            estimatedPhysicalMemoryBytes: try values.decodeIfPresent(UInt64.self, forKey: .estimatedPhysicalMemoryBytes),
            profileID: try values.decodeIfPresent(String.self, forKey: .profileID),
            marketingName: try values.decodeIfPresent(String.self, forKey: .marketingName) ?? "",
            productFamily: try values.decodeIfPresent(String.self, forKey: .productFamily) ?? "",
            minimumOS: try values.decodeIfPresent(String.self, forKey: .minimumOS) ?? "iOS/iPadOS 26",
            verificationStatus: try values.decodeIfPresent(DeviceCapabilityVerificationStatus.self, forKey: .verificationStatus) ?? .unverified,
            verificationEvidence: try values.decodeIfPresent([String].self, forKey: .verificationEvidence) ?? [],
            cameras: try values.decodeIfPresent([DeviceCameraDescriptor].self, forKey: .cameras) ?? [],
            auxiliarySensorKinds: try values.decodeIfPresent([String].self, forKey: .auxiliarySensorKinds) ?? [],
            recommendedCaptureProfiles: try values.decodeIfPresent([String].self, forKey: .recommendedCaptureProfiles) ?? ["photo", "video"]
        )
    }

    public static let unknown = DeviceResourceProfile(
        machineIdentifiers: [],
        processor: "runtime_probe_only",
        performanceCoreCount: 0,
        efficiencyCoreCount: 0,
        gpuCoreCount: 0,
        neuralEngineCoreCount: 0,
        storageClass: "runtime_probe_only",
        hardwareVideoCodecs: [],
        cameraRoles: [],
        preferredBufferedFrames: 4,
        cacheMemoryFraction: 0.08,
        runtimeProbeRequired: true,
        resourceClass: "unknown"
    )
}

public enum DeviceCapabilityCatalogError: Error, Equatable, Sendable {
    case unsupportedSchemaVersion(Int)
    case invalidCatalogMetadata(String)
    case emptyProfiles
    case duplicateMachineIdentifier(String)
    case duplicateProfileIdentifier(String)
    case invalidCamera(String)
    case invalidCaptureProfileReference(String)
    case verifiedProfileMissingEvidence(String)
    case invalidProfile(String)
}

public struct DeviceCapabilityCatalog: Codable, Equatable, Sendable {
    public let schemaVersion: Int
    public let catalogVersion: String
    public let verifiedOS: String
    public let profiles: [DeviceResourceProfile]

    public static let currentSchemaVersion = 2

    public init(
        schemaVersion: Int,
        profiles: [DeviceResourceProfile],
        catalogVersion: String = "2.1.0",
        verifiedOS: String = "iOS/iPadOS 26"
    ) {
        self.schemaVersion = schemaVersion
        self.catalogVersion = catalogVersion
        self.verifiedOS = verifiedOS
        self.profiles = profiles
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion
        case catalogVersion
        case verifiedOS
        case profiles
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            schemaVersion: try values.decode(Int.self, forKey: .schemaVersion),
            profiles: try values.decode([DeviceResourceProfile].self, forKey: .profiles),
            catalogVersion: try values.decodeIfPresent(String.self, forKey: .catalogVersion) ?? "2.0.0",
            verifiedOS: try values.decodeIfPresent(String.self, forKey: .verifiedOS) ?? "iOS/iPadOS 26"
        )
    }

    public func profile(machineIdentifier: String) -> DeviceResourceProfile? {
        profiles.first { $0.machineIdentifiers.contains(machineIdentifier) }
    }

    public func profileOrFallback(machineIdentifier: String) -> DeviceResourceProfile {
        profile(machineIdentifier: machineIdentifier) ?? .unknown
    }

    public func resolve(
        machineIdentifier: String,
        snapshot: RuntimeResourceSnapshot
    ) -> DeviceCapabilityResolution {
        let knownProfile = profile(machineIdentifier: machineIdentifier)
        let profile = knownProfile ?? .unknown
        let plan = ResourceFeatureGate.plan(snapshot: snapshot, profile: profile)
        return DeviceCapabilityResolution(
            profile: profile,
            isKnownDevice: knownProfile != nil,
            runtimeProbeRequired: profile.runtimeProbeRequired || knownProfile == nil,
            appliedBufferedFrames: plan.preferredBufferedFrames,
            appliedCacheMemoryLimitBytes: plan.cacheMemoryLimitBytes,
            resolvedCapability: nil
        )
    }

    /// Resolves camera facts from the current physical sensor registry. The
    /// catalog contributes only verified metadata hints; it cannot create a
    /// camera ID, format, role, or capture profile absent from the registry.
    public func resolvedCapability(
        machineIdentifier: String,
        sensorRegistry: SensorRegistrySnapshot
    ) -> ResolvedDeviceCapability {
        let profile = profile(machineIdentifier: machineIdentifier)
        let hasVerifiedEvidence = profile?.verificationStatus == .verified
            && profile?.verificationEvidence.contains(where: {
                !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }) == true
        return ResolvedDeviceCapability(
            machineIdentifier: machineIdentifier,
            profile: profile,
            isKnownDevice: profile != nil,
            verifiedJSONMetadataAvailable: hasVerifiedEvidence,
            sensorRegistry: sensorRegistry
        )
    }

    public func resolve(
        machineIdentifier: String,
        snapshot: RuntimeResourceSnapshot,
        sensorRegistry: SensorRegistrySnapshot
    ) -> DeviceCapabilityResolution {
        let knownProfile = profile(machineIdentifier: machineIdentifier)
        let profile = knownProfile ?? .unknown
        let plan = ResourceFeatureGate.plan(snapshot: snapshot, profile: profile)
        return DeviceCapabilityResolution(
            profile: profile,
            isKnownDevice: knownProfile != nil,
            runtimeProbeRequired: profile.runtimeProbeRequired || knownProfile == nil,
            appliedBufferedFrames: plan.preferredBufferedFrames,
            appliedCacheMemoryLimitBytes: plan.cacheMemoryLimitBytes,
            resolvedCapability: resolvedCapability(
                machineIdentifier: machineIdentifier,
                sensorRegistry: sensorRegistry
            )
        )
    }

    public func validate() throws {
        guard schemaVersion == Self.currentSchemaVersion else {
            throw DeviceCapabilityCatalogError.unsupportedSchemaVersion(schemaVersion)
        }
        guard !catalogVersion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !verifiedOS.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw DeviceCapabilityCatalogError.invalidCatalogMetadata("catalogVersion/verifiedOS")
        }
        guard !profiles.isEmpty else {
            throw DeviceCapabilityCatalogError.emptyProfiles
        }

        var identifiers = Set<String>()
        var profileIdentifiers = Set<String>()
        let allowedCodecs = Set(["h264", "hevc", "prores", "av1"])
        let allowedCaptureProfiles = Set(["photo", "video", "dual", "multiPhoto"])
        let allowedAuxiliarySensorKinds = Set(["LiDAR"])
        let allowedDeviceTypes = Set([
            "builtInWideAngleCamera",
            "builtInUltraWideCamera",
            "builtInTelephotoCamera",
            "builtInTrueDepthCamera",
            "builtInDualCamera",
            "builtInDualWideCamera",
            "builtInTripleCamera",
            "builtInLiDARDepthCamera"
        ])
        let allowedSensorKinds = Set(["wide", "ultraWide", "telephoto", "front", "TrueDepth", "LiDAR"])

        for profile in profiles {
            guard !profile.profileID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw DeviceCapabilityCatalogError.invalidProfile("profileID")
            }
            guard profileIdentifiers.insert(profile.profileID).inserted else {
                throw DeviceCapabilityCatalogError.duplicateProfileIdentifier(profile.profileID)
            }
            guard !profile.machineIdentifiers.isEmpty,
                  profile.machineIdentifiers.allSatisfy({
                      !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                          && $0.range(of: #"^(iPhone|iPad)\d+,\d+$"#, options: .regularExpression) != nil
                  }) else {
                throw DeviceCapabilityCatalogError.invalidProfile("machineIdentifiers")
            }
            for identifier in profile.machineIdentifiers {
                guard identifiers.insert(identifier).inserted else {
                    throw DeviceCapabilityCatalogError.duplicateMachineIdentifier(identifier)
                }
            }
            guard !profile.processor.isEmpty,
                  !profile.resourceClass.isEmpty,
                  profile.preferredBufferedFrames >= 2,
                  (0...1).contains(profile.cacheMemoryFraction),
                  !profile.hardwareVideoCodecs.isEmpty,
                  profile.hardwareVideoCodecs.allSatisfy({ allowedCodecs.contains($0) }),
                  Set(profile.hardwareVideoCodecs).count == profile.hardwareVideoCodecs.count,
                  profile.runtimeProbeRequired,
                  !profile.marketingName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !profile.productFamily.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !profile.minimumOS.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw DeviceCapabilityCatalogError.invalidProfile(
                    profile.machineIdentifiers.joined(separator: ",")
                )
            }

            guard !profile.recommendedCaptureProfiles.isEmpty,
                  profile.recommendedCaptureProfiles.allSatisfy({ allowedCaptureProfiles.contains($0) }),
                  Set(profile.recommendedCaptureProfiles).count == profile.recommendedCaptureProfiles.count else {
                throw DeviceCapabilityCatalogError.invalidCaptureProfileReference(profile.profileID)
            }
            guard Set(profile.auxiliarySensorKinds).count == profile.auxiliarySensorKinds.count,
                  profile.auxiliarySensorKinds.allSatisfy({ allowedAuxiliarySensorKinds.contains($0) }) else {
                throw DeviceCapabilityCatalogError.invalidProfile("\(profile.profileID):auxiliarySensorKinds")
            }
            if profile.verificationStatus == .verified && profile.verificationEvidence.allSatisfy({
                $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }) {
                throw DeviceCapabilityCatalogError.verifiedProfileMissingEvidence(profile.profileID)
            }

            guard !profile.cameras.isEmpty,
                  Set(profile.cameraRoles).count == profile.cameraRoles.count,
                  Set(profile.cameras.map(\.id)).count == profile.cameras.count,
                  Set(profile.cameras.map(\.role)) == Set(profile.cameraRoles) else {
                throw DeviceCapabilityCatalogError.invalidCamera(profile.profileID)
            }
            for camera in profile.cameras {
                guard !camera.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      !camera.sensorKind.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      allowedDeviceTypes.contains(camera.deviceType),
                      allowedSensorKinds.contains(camera.sensorKind),
                      !camera.isVirtualDevice else {
                    throw DeviceCapabilityCatalogError.invalidCamera("\(profile.profileID):\(camera.id)")
                }

                switch camera.role {
                case .backUltraWide:
                    guard camera.position == .back,
                          camera.sensorKind == "ultraWide",
                          camera.deviceType == "builtInUltraWideCamera" else {
                        throw DeviceCapabilityCatalogError.invalidCamera("\(profile.profileID):\(camera.id)")
                    }
                case .backWide:
                    guard camera.position == .back,
                          camera.sensorKind == "wide",
                          camera.deviceType == "builtInWideAngleCamera" else {
                        throw DeviceCapabilityCatalogError.invalidCamera("\(profile.profileID):\(camera.id)")
                    }
                case .backTelephoto:
                    guard camera.position == .back,
                          camera.sensorKind == "telephoto",
                          camera.deviceType == "builtInTelephotoCamera" else {
                        throw DeviceCapabilityCatalogError.invalidCamera("\(profile.profileID):\(camera.id)")
                    }
                case .front:
                    guard camera.position == .front,
                          (camera.sensorKind == "TrueDepth" && camera.deviceType == "builtInTrueDepthCamera")
                              || (camera.sensorKind == "front" && ["builtInWideAngleCamera", "builtInUltraWideCamera"].contains(camera.deviceType)) else {
                        throw DeviceCapabilityCatalogError.invalidCamera("\(profile.profileID):\(camera.id)")
                    }
                }
            }
        }
    }

    public static func bundled() throws -> Self {
        guard let url = Bundle.module.url(forResource: "device_capabilities", withExtension: "json") else {
            throw CocoaError(.fileNoSuchFile)
        }
        let catalog = try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
        try catalog.validate()
        return catalog
    }
}

public struct DeviceCapabilityResolution: Codable, Equatable, Sendable {
    public let profile: DeviceResourceProfile
    public let isKnownDevice: Bool
    public let runtimeProbeRequired: Bool
    public let appliedBufferedFrames: Int
    public let appliedCacheMemoryLimitBytes: UInt64
    public let resolvedCapability: ResolvedDeviceCapability?

    public init(
        profile: DeviceResourceProfile,
        isKnownDevice: Bool,
        runtimeProbeRequired: Bool,
        appliedBufferedFrames: Int,
        appliedCacheMemoryLimitBytes: UInt64,
        resolvedCapability: ResolvedDeviceCapability? = nil
    ) {
        self.profile = profile
        self.isKnownDevice = isKnownDevice
        self.runtimeProbeRequired = runtimeProbeRequired
        self.appliedBufferedFrames = appliedBufferedFrames
        self.appliedCacheMemoryLimitBytes = appliedCacheMemoryLimitBytes
        self.resolvedCapability = resolvedCapability
    }
}

public struct ResolvedCameraCapability: Codable, Equatable, Sendable {
    public let role: MultiCameraRole
    public let deviceID: String
    public let position: CameraPosition
    public let sensorKind: String
    public let deviceType: String
    public let formats: [VideoFormat]
    public let minimumFrameRate: Double
    public let maximumFrameRate: Double
    public let maximumWidth: Int
    public let maximumHeight: Int
    public let maximumPhotoWidth: Int
    public let maximumPhotoHeight: Int
    public let supportsHDR: Bool
    public let supportsDepth: Bool
    public let supportsMultiCam: Bool

    public init(role: MultiCameraRole, descriptor: SensorRegistryDescriptor) {
        self.role = role
        self.deviceID = descriptor.id
        self.position = CameraPosition(rawValue: descriptor.position.lowercased()) ?? .back
        self.sensorKind = descriptor.sensorKind
        self.deviceType = descriptor.deviceType
        self.formats = descriptor.formats
        self.minimumFrameRate = descriptor.minimumFrameRate
        let maximumFormat = descriptor.formats.max { lhs, rhs in
            let lhsArea = lhs.width * lhs.height
            let rhsArea = rhs.width * rhs.height
            if lhsArea != rhsArea { return lhsArea < rhsArea }
            if lhs.width != rhs.width { return lhs.width < rhs.width }
            if lhs.height != rhs.height { return lhs.height < rhs.height }
            if lhs.maximumFrameRate != rhs.maximumFrameRate {
                return lhs.maximumFrameRate < rhs.maximumFrameRate
            }
            return lhs.id < rhs.id
        }
        self.maximumFrameRate = descriptor.formats.isEmpty
            ? descriptor.maximumFrameRate
            : (maximumFormat?.maximumFrameRate ?? 0)
        self.maximumWidth = maximumFormat?.width ?? descriptor.maximumWidth
        self.maximumHeight = maximumFormat?.height ?? descriptor.maximumHeight
        self.maximumPhotoWidth = descriptor.maximumPhotoWidth
        self.maximumPhotoHeight = descriptor.maximumPhotoHeight
        self.supportsHDR = descriptor.supportsHDR
        self.supportsDepth = descriptor.supportsDepth
        self.supportsMultiCam = descriptor.supportsMultiCam
    }

    public var maximumVideoFormat: VideoFormat? {
        formats.max { lhs, rhs in
            let lhsArea = lhs.width * lhs.height
            let rhsArea = rhs.width * rhs.height
            if lhsArea != rhsArea { return lhsArea < rhsArea }
            if lhs.width != rhs.width { return lhs.width < rhs.width }
            if lhs.height != rhs.height { return lhs.height < rhs.height }
            if lhs.maximumFrameRate != rhs.maximumFrameRate {
                return lhs.maximumFrameRate < rhs.maximumFrameRate
            }
            return lhs.id < rhs.id
        }
    }

    public var hdrFormats: [VideoFormat] {
        supportsHDR ? formats.filter(\.supportsHDR) : []
    }

    public var hasObservedVideoCapability: Bool {
        !formats.isEmpty || (maximumWidth > 0 && maximumHeight > 0)
    }

    public var resolutionReadbackValue: String {
        let formatReadback = formats.map {
            "\($0.id)=\($0.width)x\($0.height)@\($0.minimumFrameRate)-\($0.maximumFrameRate);hdr=\($0.supportsHDR)"
        }.joined(separator: ",")
        return [
            "role=\(role.rawValue)",
            "device=\(deviceID)",
            "video=\(formatReadback.isEmpty ? "none" : formatReadback)",
            "maximum=\(maximumWidth)x\(maximumHeight)@\(maximumFrameRate)",
            "photo=\(maximumPhotoWidth)x\(maximumPhotoHeight)"
        ].joined(separator: ";")
    }

    public var readbackValue: String {
        [
            resolutionReadbackValue,
            "position=\(position.rawValue)",
            "kind=\(sensorKind)",
            "type=\(deviceType)",
            "hdr=\(supportsHDR)",
            "depth=\(supportsDepth)",
            "multicam=\(supportsMultiCam)"
        ].joined(separator: ";")
    }
}

public struct ResolvedDeviceCapability: Codable, Equatable, Sendable {
    public let machineIdentifier: String
    public let profileID: String?
    public let profileVerificationStatus: DeviceCapabilityVerificationStatus?
    public let isKnownDevice: Bool
    public let isRuntimeOnly: Bool
    public let verifiedJSONMetadataAvailable: Bool
    public let cameras: [ResolvedCameraCapability]
    public let supportedMultiCameraSets: [[String]]
    public let supportedCaptureProfiles: [String]
    public let supportsHDR: Bool
    public let supportsDepth: Bool
    public let supportsMultiCam: Bool
    public let sensorGeneration: UInt64

    public init(
        machineIdentifier: String,
        profile: DeviceResourceProfile?,
        isKnownDevice: Bool,
        verifiedJSONMetadataAvailable: Bool,
        sensorRegistry: SensorRegistrySnapshot
    ) {
        let resolvedCameras = MultiCameraRole.allCases.compactMap { role in
            sensorRegistry.descriptor(for: role).map {
                ResolvedCameraCapability(role: role, descriptor: $0)
            }
        }
        self.machineIdentifier = machineIdentifier
        self.profileID = profile?.profileID
        self.profileVerificationStatus = profile?.verificationStatus
        self.isKnownDevice = isKnownDevice
        self.isRuntimeOnly = !isKnownDevice || profile?.verificationStatus != .verified
        self.verifiedJSONMetadataAvailable = verifiedJSONMetadataAvailable
        self.cameras = resolvedCameras
        self.supportedMultiCameraSets = sensorRegistry.physicalSupportedMultiCameraSets
        self.supportedCaptureProfiles = Self.captureProfiles(
            cameras: resolvedCameras,
            multiCameraSets: sensorRegistry.physicalSupportedMultiCameraSets
        )
        self.supportsHDR = resolvedCameras.contains(where: \.supportsHDR)
        self.supportsDepth = resolvedCameras.contains(where: \.supportsDepth)
        self.supportsMultiCam = sensorRegistry.physicalSupportedMultiCameraSets.contains {
            $0.count > 1
        }
        self.sensorGeneration = sensorRegistry.generation
    }

    public var roles: [MultiCameraRole] {
        cameras.map(\.role)
    }

    public var physicalSensorIDs: [String] {
        cameras.map(\.deviceID)
    }

    public var roleCapabilities: [MultiCameraRole: ResolvedCameraCapability] {
        Dictionary(uniqueKeysWithValues: cameras.map { ($0.role, $0) })
    }

    public func camera(for role: MultiCameraRole) -> ResolvedCameraCapability? {
        cameras.first { $0.role == role }
    }

    public func formats(for role: MultiCameraRole) -> [VideoFormat] {
        camera(for: role)?.formats ?? []
    }

    public func resolutionReadback(for role: MultiCameraRole) -> String {
        camera(for: role)?.resolutionReadbackValue
            ?? "role=\(role.rawValue);available=false;reason=missing_runtime_physical_sensor"
    }

    public var readbackValue: String {
        let roleReadback = cameras.map(\.readbackValue).joined(separator: "|")
        let profiles = supportedCaptureProfiles.joined(separator: ",")
        let sets = supportedMultiCameraSets.map { $0.joined(separator: "+") }.joined(separator: "|")
        return [
            "machine=\(machineIdentifier)",
            "known=\(isKnownDevice)",
            "runtime_only=\(isRuntimeOnly)",
            "profile=\(profileID ?? "none")",
            "verification=\(profileVerificationStatus?.rawValue ?? "none")",
            "verified_metadata=\(verifiedJSONMetadataAvailable)",
            "generation=\(sensorGeneration)",
            "roles=\(roles.map(\.rawValue).joined(separator: ","))",
            "profiles=\(profiles)",
            "hdr=\(supportsHDR)",
            "depth=\(supportsDepth)",
            "multicam=\(supportsMultiCam)",
            "sets=\(sets)",
            "sensors=\(roleReadback)"
        ].joined(separator: ";")
    }

    private static func captureProfiles(
        cameras: [ResolvedCameraCapability],
        multiCameraSets: [[String]]
    ) -> [String] {
        var profiles = Set<String>()
        if cameras.contains(where: { $0.maximumPhotoWidth > 0 && $0.maximumPhotoHeight > 0 }) {
            profiles.insert("photo")
        }
        if cameras.contains(where: { $0.hasObservedVideoCapability }) {
            profiles.insert("video")
        }
        if multiCameraSets.contains(where: { $0.count > 1 }) {
            profiles.insert("dual")
        }
        if multiCameraSets.contains(where: { $0.count >= 3 }) {
            profiles.insert("multiPhoto")
        }
        return ["photo", "video", "dual", "multiPhoto"].filter { profiles.contains($0) }
    }
}
