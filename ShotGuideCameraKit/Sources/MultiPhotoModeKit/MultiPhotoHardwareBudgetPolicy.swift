import CameraContracts

// RELPKG1005: value-only budget decisions are shared with native capture
// adapters and host tests without loading AVFoundation camera sessions.

public struct MultiPhotoFrameRateRange: Hashable, Sendable {
    public let minimumFPS: Double
    public let maximumFPS: Double

    public init(minimumFPS: Double, maximumFPS: Double) {
        self.minimumFPS = minimumFPS
        self.maximumFPS = maximumFPS
    }
}

public struct MultiPhotoHardwareBudgetRoleConfiguration: Hashable, Sendable {
    public let role: MultiCameraRole
    public let deviceID: String
    public let requestedDimensionsOverride: MultiPhotoDimensions?
    public let effectiveRequestedDimensions: MultiPhotoDimensions?
    public let maximumPixelCountOverride: Int?
    public let effectiveMaximumPixelCount: Int?
    public let selectedVideoWidth: Int
    public let selectedVideoHeight: Int
    public let selectedVideoMediaSubtype: UInt32
    public let selectedVideoFormatIndex: Int
    public let supportedFrameRateRanges: [MultiPhotoFrameRateRange]
    public let configuredFrameRate: Double
    public let captureRotationDegrees: Double
    public let supportedPhotoDimensions: [MultiPhotoDimensions]
    public let selectedPhotoDimensions: MultiPhotoDimensions?

    public init(
        role: MultiCameraRole,
        deviceID: String,
        requestedDimensionsOverride: MultiPhotoDimensions?,
        effectiveRequestedDimensions: MultiPhotoDimensions?,
        maximumPixelCountOverride: Int?,
        effectiveMaximumPixelCount: Int?,
        selectedVideoWidth: Int,
        selectedVideoHeight: Int,
        selectedVideoMediaSubtype: UInt32,
        selectedVideoFormatIndex: Int,
        supportedFrameRateRanges: [MultiPhotoFrameRateRange],
        configuredFrameRate: Double,
        captureRotationDegrees: Double,
        supportedPhotoDimensions: [MultiPhotoDimensions],
        selectedPhotoDimensions: MultiPhotoDimensions?
    ) {
        self.role = role
        self.deviceID = deviceID
        self.requestedDimensionsOverride = requestedDimensionsOverride
        self.effectiveRequestedDimensions = effectiveRequestedDimensions
        self.maximumPixelCountOverride = maximumPixelCountOverride
        self.effectiveMaximumPixelCount = effectiveMaximumPixelCount
        self.selectedVideoWidth = selectedVideoWidth
        self.selectedVideoHeight = selectedVideoHeight
        self.selectedVideoMediaSubtype = selectedVideoMediaSubtype
        self.selectedVideoFormatIndex = selectedVideoFormatIndex
        self.supportedFrameRateRanges = supportedFrameRateRanges
        self.configuredFrameRate = configuredFrameRate
        self.captureRotationDegrees = captureRotationDegrees
        self.supportedPhotoDimensions = supportedPhotoDimensions
        self.selectedPhotoDimensions = selectedPhotoDimensions
    }
}

public struct MultiPhotoHardwareBudgetKey: Hashable, Sendable {
    public let roles: [MultiCameraRole]
    public let deviceIDs: [String]
    public let requestedPhotoDimensions: MultiPhotoDimensions?
    public let maximumPhotoPixelCount: Int?
    public let roleConfigurations: [MultiPhotoHardwareBudgetRoleConfiguration]

    public init(
        roles: [MultiCameraRole],
        deviceIDs: [String],
        requestedPhotoDimensions: MultiPhotoDimensions?,
        maximumPhotoPixelCount: Int?,
        roleConfigurations: [MultiPhotoHardwareBudgetRoleConfiguration]
    ) {
        self.roles = roles
        self.deviceIDs = deviceIDs
        self.requestedPhotoDimensions = requestedPhotoDimensions
        self.maximumPhotoPixelCount = maximumPhotoPixelCount
        self.roleConfigurations = roleConfigurations
    }
}

/// LOG11O1005: keep exact rejected configurations without growing across
/// repeated format/geometry changes during a long camera session.
public struct MultiPhotoHardwareBudgetRejectionCache: Sendable {
    private let capacity: Int
    private var entries: [MultiPhotoHardwareBudgetKey: Float] = [:]
    private var insertionOrder: [MultiPhotoHardwareBudgetKey] = []

    public init(capacity: Int = 16) {
        self.capacity = max(1, min(capacity, 16))
    }

    public var count: Int { entries.count }

    public subscript(key: MultiPhotoHardwareBudgetKey) -> Float? { entries[key] }

    public mutating func remember(_ key: MultiPhotoHardwareBudgetKey, cost: Float) {
        if entries[key] != nil {
            entries[key] = cost
            return
        }
        if insertionOrder.count >= capacity {
            entries.removeValue(forKey: insertionOrder.removeFirst())
        }
        entries[key] = cost
        insertionOrder.append(key)
    }
}

public enum MultiPhotoHardwareBudgetPolicy {
    /// MPFAST1005: preserve the largest smaller group before falling back to
    /// individual shutters. Every subset retains its native role/device pair;
    /// the adapter must still validate its committed hardware cost.
    public static func reducedConcurrencyPhases(for phase: MultiPhotoCapturePhase) -> [MultiPhotoCapturePhase]? {
        guard phase.roles.count > 1, phase.roles.count == phase.deviceIDs.count,
              Set(phase.roles).count == phase.roles.count,
              Set(phase.deviceIDs).count == phase.deviceIDs.count else { return nil }
        let split = phase.roles.count - 1
        return [
            MultiPhotoCapturePhase(roles: Array(phase.roles.prefix(split)),
                                   deviceIDs: Array(phase.deviceIDs.prefix(split))),
            MultiPhotoCapturePhase(roles: Array(phase.roles.suffix(1)),
                                   deviceIDs: Array(phase.deviceIDs.suffix(1)))
        ]
    }

    public static func shouldRemember(cost: Float, phase: MultiPhotoCapturePhase) -> Bool {
        cost.isFinite && cost > 1 && phase.roles.count > 1 && phase.roles.count == phase.deviceIDs.count
    }

    public static func sequentialPhases(for phase: MultiPhotoCapturePhase) -> [MultiPhotoCapturePhase]? {
        guard !phase.roles.isEmpty, phase.roles.count == phase.deviceIDs.count else { return nil }
        return zip(phase.roles, phase.deviceIDs).map { role, deviceID in
            MultiPhotoCapturePhase(roles: [role], deviceIDs: [deviceID])
        }
    }
}
