import CameraContracts
import Foundation

public struct DeviceResourceProfile: Codable, Equatable, Sendable {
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
        estimatedPhysicalMemoryBytes: UInt64? = nil
    ) {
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
    case emptyProfiles
    case duplicateMachineIdentifier(String)
    case invalidProfile(String)
}

public struct DeviceCapabilityCatalog: Codable, Equatable, Sendable {
    public let schemaVersion: Int
    public let profiles: [DeviceResourceProfile]

    public static let currentSchemaVersion = 2

    public init(schemaVersion: Int, profiles: [DeviceResourceProfile]) {
        self.schemaVersion = schemaVersion
        self.profiles = profiles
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
            appliedCacheMemoryLimitBytes: plan.cacheMemoryLimitBytes
        )
    }

    public func validate() throws {
        guard schemaVersion == Self.currentSchemaVersion else {
            throw DeviceCapabilityCatalogError.unsupportedSchemaVersion(schemaVersion)
        }
        guard !profiles.isEmpty else {
            throw DeviceCapabilityCatalogError.emptyProfiles
        }

        var identifiers = Set<String>()
        for profile in profiles {
            guard !profile.machineIdentifiers.isEmpty,
                  profile.machineIdentifiers.allSatisfy({ !$0.isEmpty }) else {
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
                  !profile.hardwareVideoCodecs.isEmpty else {
                throw DeviceCapabilityCatalogError.invalidProfile(
                    profile.machineIdentifiers.joined(separator: ",")
                )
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

    public init(
        profile: DeviceResourceProfile,
        isKnownDevice: Bool,
        runtimeProbeRequired: Bool,
        appliedBufferedFrames: Int,
        appliedCacheMemoryLimitBytes: UInt64
    ) {
        self.profile = profile
        self.isKnownDevice = isKnownDevice
        self.runtimeProbeRequired = runtimeProbeRequired
        self.appliedBufferedFrames = appliedBufferedFrames
        self.appliedCacheMemoryLimitBytes = appliedCacheMemoryLimitBytes
    }
}
