import CameraContracts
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
    public let formats: [VideoFormat]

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
        supportsMultiCam: Bool,
        formats: [VideoFormat] = []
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
        self.formats = formats.sorted(by: Self.formatComesBefore)
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case position
        case sensorKind
        case deviceType
        case isVirtualDevice
        case minimumFrameRate
        case maximumFrameRate
        case maximumWidth
        case maximumHeight
        case maximumPhotoWidth
        case maximumPhotoHeight
        case supportsHDR
        case supportsDepth
        case supportsMultiCam
        case formats
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try values.decode(String.self, forKey: .id),
            position: try values.decode(String.self, forKey: .position),
            sensorKind: try values.decode(String.self, forKey: .sensorKind),
            deviceType: try values.decode(String.self, forKey: .deviceType),
            isVirtualDevice: try values.decode(Bool.self, forKey: .isVirtualDevice),
            minimumFrameRate: try values.decode(Double.self, forKey: .minimumFrameRate),
            maximumFrameRate: try values.decode(Double.self, forKey: .maximumFrameRate),
            maximumWidth: try values.decode(Int.self, forKey: .maximumWidth),
            maximumHeight: try values.decode(Int.self, forKey: .maximumHeight),
            maximumPhotoWidth: try values.decode(Int.self, forKey: .maximumPhotoWidth),
            maximumPhotoHeight: try values.decode(Int.self, forKey: .maximumPhotoHeight),
            supportsHDR: try values.decode(Bool.self, forKey: .supportsHDR),
            supportsDepth: try values.decode(Bool.self, forKey: .supportsDepth),
            supportsMultiCam: try values.decode(Bool.self, forKey: .supportsMultiCam),
            formats: try values.decodeIfPresent([VideoFormat].self, forKey: .formats) ?? []
        )
    }

    /// A role inferred only from the current physical AVFoundation descriptor.
    /// Static catalog roles never create or relabel a runtime sensor.
    public var runtimeRole: MultiCameraRole? {
        guard !isVirtualDevice else { return nil }

        let normalizedPosition = position.lowercased()
        let normalizedKind = sensorKind.lowercased()
        if normalizedPosition == "front" {
            let isTrueDepth = normalizedKind == "truedepth"
                || deviceType == "builtInTrueDepthCamera"
            let isFrontWide = normalizedKind == "front"
                || normalizedKind == "wide"
                || normalizedKind == "ultrawide"
            return isTrueDepth || isFrontWide ? .front : nil
        }
        guard normalizedPosition == "back" else { return nil }

        switch normalizedKind {
        case "ultrawide": return .backUltraWide
        case "wide": return .backWide
        case "telephoto": return .backTelephoto
        default: return nil
        }
    }

    public var hasObservedVideoCapability: Bool {
        !formats.isEmpty || (maximumWidth > 0 && maximumHeight > 0)
    }

    public var videoFormats: [VideoFormat] { formats }

    private static func formatComesBefore(_ lhs: VideoFormat, _ rhs: VideoFormat) -> Bool {
        if lhs.id != rhs.id { return lhs.id < rhs.id }
        if lhs.width != rhs.width { return lhs.width < rhs.width }
        if lhs.height != rhs.height { return lhs.height < rhs.height }
        if lhs.minimumFrameRate != rhs.minimumFrameRate {
            return lhs.minimumFrameRate < rhs.minimumFrameRate
        }
        if lhs.maximumFrameRate != rhs.maximumFrameRate {
            return lhs.maximumFrameRate < rhs.maximumFrameRate
        }
        return !lhs.supportsHDR && rhs.supportsHDR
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
        var seenSets = Set<[String]>()
        self.supportedMultiCameraSets = supportedMultiCameraSets
            .map { $0.sorted() }
            .filter { !$0.isEmpty && seenSets.insert($0).inserted }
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

    public func descriptors(for role: MultiCameraRole) -> [SensorRegistryDescriptor] {
        physicalDescriptors.filter { $0.runtimeRole == role }
    }

    public func descriptor(for role: MultiCameraRole) -> SensorRegistryDescriptor? {
        descriptors(for: role).first
    }

    /// Sets are accepted only when every member is a physical, MultiCam-capable
    /// runtime device. Virtual aggregate devices and stale/unknown IDs are
    /// diagnostic input, never capture constituents.
    public var physicalSupportedMultiCameraSets: [[String]] {
        var byID: [String: SensorRegistryDescriptor] = [:]
        for descriptor in physicalDescriptors where byID[descriptor.id] == nil {
            byID[descriptor.id] = descriptor
        }
        var seen = Set<[String]>()
        return supportedMultiCameraSets
            .map { $0.sorted() }
            .filter { ids in
                guard ids.count == Set(ids).count, !ids.isEmpty else { return false }
                let devices = ids.compactMap { byID[$0] }
                guard devices.count == ids.count else { return false }
                let roles = devices.compactMap(\.runtimeRole)
                return devices.allSatisfy { $0.supportsMultiCam }
                    && roles.count == devices.count
                    && Set(roles).count == roles.count
                    && seen.insert(ids).inserted
            }
    }

    public func supportedMultiCameraSets(for roles: [MultiCameraRole]) -> [[String]] {
        guard !roles.isEmpty, Set(roles).count == roles.count else { return [] }
        let requestedRoles = Set(roles)
        return physicalSupportedMultiCameraSets.filter { ids in
            let devices = ids.compactMap { descriptor(for: $0) }
            guard devices.count == ids.count else { return false }
            let resolvedRoles = devices.compactMap(\.runtimeRole)
            return resolvedRoles.count == ids.count
                && Set(resolvedRoles).count == ids.count
                && Set(resolvedRoles) == requestedRoles
        }
    }

    public func deviceIDs(for roles: [MultiCameraRole]) -> [String]? {
        guard let ids = supportedMultiCameraSets(for: roles).first else { return nil }
        let devices = ids.compactMap { descriptor(for: $0) }
        let resolved = roles.compactMap { role in
            devices.first(where: { $0.runtimeRole == role })?.id
        }
        return resolved.count == roles.count ? resolved : nil
    }

    public func supportsMultiCamera(roles: [MultiCameraRole]) -> Bool {
        deviceIDs(for: roles) != nil
    }

    public var readbackValue: String {
        [
            "generation=\(generation)",
            "sensors=\(descriptors.count)",
            "physical=\(physicalDescriptors.count)",
            "virtual=\(descriptors.count - physicalDescriptors.count)",
            "multicam_sets=\(physicalSupportedMultiCameraSets.count)",
            "physical_ids=\(physicalSensorIDs.joined(separator: ","))"
        ].joined(separator: ";")
    }
}
