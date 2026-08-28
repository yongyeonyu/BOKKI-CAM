import Foundation

/// Immutable launch-time facts about the physical camera devices observed by
/// AVFoundation. Device IDs remain opaque; the app must still use the current
/// AVFoundation objects as the final source of truth for capture.
public struct SensorRegistryDescriptor: Codable, Equatable, Hashable, Sendable {
    public let id: String
    public let position: String
    public let sensorKind: String
    public let deviceType: String
    public let isVirtualDevice: Bool
    public let minimumFrameRate: Double
    public let maximumFrameRate: Double
    public let maximumWidth: Int
    public let maximumHeight: Int
    public let maximumPhotoWidth: Int
    public let maximumPhotoHeight: Int
    public let supportsHDR: Bool
    public let supportsDepth: Bool
    public let supportsMultiCam: Bool

    public init(
        id: String,
        position: String,
        sensorKind: String,
        deviceType: String,
        isVirtualDevice: Bool,
        minimumFrameRate: Double,
        maximumFrameRate: Double,
        maximumWidth: Int,
        maximumHeight: Int,
        maximumPhotoWidth: Int,
        maximumPhotoHeight: Int,
        supportsHDR: Bool,
        supportsDepth: Bool,
        supportsMultiCam: Bool
    ) {
        self.id = id
        self.position = position
        self.sensorKind = sensorKind
        self.deviceType = deviceType
        self.isVirtualDevice = isVirtualDevice
        self.minimumFrameRate = max(0, minimumFrameRate)
        self.maximumFrameRate = max(self.minimumFrameRate, maximumFrameRate)
        self.maximumWidth = max(0, maximumWidth)
        self.maximumHeight = max(0, maximumHeight)
        self.maximumPhotoWidth = max(0, maximumPhotoWidth)
        self.maximumPhotoHeight = max(0, maximumPhotoHeight)
        self.supportsHDR = supportsHDR
        self.supportsDepth = supportsDepth
        self.supportsMultiCam = supportsMultiCam
    }
}

public struct SensorRegistrySnapshot: Codable, Equatable, Sendable {
    public let generation: UInt64
    public let descriptors: [SensorRegistryDescriptor]
    public let supportedMultiCameraSets: [[String]]

    public init(
        generation: UInt64,
        descriptors: [SensorRegistryDescriptor],
        supportedMultiCameraSets: [[String]] = []
    ) {
        self.generation = generation
        self.descriptors = descriptors.sorted { $0.id < $1.id }
        self.supportedMultiCameraSets = supportedMultiCameraSets
            .map { $0.sorted() }
            .sorted { lhs, rhs in
                lhs.joined(separator: "|") < rhs.joined(separator: "|")
            }
    }

    public var physicalDescriptors: [SensorRegistryDescriptor] {
        descriptors.filter { !$0.isVirtualDevice }
    }

    public var physicalSensorIDs: [String] {
        physicalDescriptors.map(\.id)
    }

    public func descriptor(for id: String) -> SensorRegistryDescriptor? {
        descriptors.first { $0.id == id }
    }

    public var readbackValue: String {
        [
            "generation=\(generation)",
            "sensors=\(descriptors.count)",
            "physical=\(physicalDescriptors.count)",
            "virtual=\(descriptors.count - physicalDescriptors.count)",
            "multicam_sets=\(supportedMultiCameraSets.count)",
            "physical_ids=\(physicalSensorIDs.joined(separator: ","))"
        ].joined(separator: ";")
    }
}
