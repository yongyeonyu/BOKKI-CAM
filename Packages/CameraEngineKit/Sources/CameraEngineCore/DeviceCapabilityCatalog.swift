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
}

public struct DeviceCapabilityCatalog: Codable, Equatable, Sendable {
    public let schemaVersion: Int
    public let profiles: [DeviceResourceProfile]

    public func profile(machineIdentifier: String) -> DeviceResourceProfile? {
        profiles.first { $0.machineIdentifiers.contains(machineIdentifier) }
    }

    public static func bundled() throws -> Self {
        guard let url = Bundle.module.url(forResource: "device_capabilities", withExtension: "json") else {
            throw CocoaError(.fileNoSuchFile)
        }
        return try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
    }
}
