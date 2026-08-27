import Foundation

public struct MultiPhotoSupportedDeviceSet: Codable, Equatable, Sendable {
    public let deviceIDs: [String]
    public let hardwareCost: Double
    public let systemPressureCost: Double

    public init(deviceIDs: [String], hardwareCost: Double = 0, systemPressureCost: Double = 0) {
        self.deviceIDs = Array(Set(deviceIDs)).sorted()
        self.hardwareCost = hardwareCost
        self.systemPressureCost = systemPressureCost
    }

    public var isSustainable: Bool {
        hardwareCost <= 1 && systemPressureCost <= 1
    }
}

public struct MultiPhotoCaptureCapability: Codable, Equatable, Sendable {
    public let devices: [MultiCameraDevice]
    public let supportedSets: [MultiPhotoSupportedDeviceSet]

    public init(
        devices: [MultiCameraDevice],
        supportedSets: [MultiPhotoSupportedDeviceSet]
    ) {
        self.devices = devices
        self.supportedSets = supportedSets
    }

    public var physicalDevices: [MultiCameraDevice] {
        devices.filter { !$0.isVirtualDevice }
    }

    public func deviceID(for role: MultiCameraRole) -> String? {
        physicalDevices.first(where: { $0.role == role })?.id
    }

    public func supportedSet(for roles: [MultiCameraRole]) -> MultiPhotoSupportedDeviceSet? {
        let requested = Set(roles)
        guard requested.count == roles.count, !requested.isEmpty else { return nil }
        return supportedSets.first { candidate in
            guard candidate.isSustainable else { return false }
            let candidateRoles = Set(candidate.deviceIDs.compactMap { id in
                physicalDevices.first(where: { $0.id == id })?.role
            })
            return candidateRoles == requested && candidateRoles.count == candidate.deviceIDs.count
        }
    }
}

public enum MultiPhotoCaptureStrategy: String, Codable, CaseIterable, Sendable {
    case fourSimultaneous
    case threePlusOne
    case twoPlusTwo
    case twoPlusOnePlusOne
    case sequential
    case unavailable

    fileprivate var priority: Int {
        switch self {
        case .fourSimultaneous: 0
        case .threePlusOne: 1
        case .twoPlusTwo: 2
        case .twoPlusOnePlusOne: 3
        case .sequential: 4
        case .unavailable: 5
        }
    }
}

public struct MultiPhotoPhaseTiming: Codable, Equatable, Sendable {
    public let phaseIndex: Int
    public let firstCaptureTimestamp: CaptureClock
    public let lastCaptureTimestamp: CaptureClock
    public let actualDurationNanoseconds: Int64

    public init(
        phaseIndex: Int,
        firstCaptureTimestamp: CaptureClock,
        lastCaptureTimestamp: CaptureClock,
        actualDurationNanoseconds: Int64
    ) {
        self.phaseIndex = phaseIndex
        self.firstCaptureTimestamp = firstCaptureTimestamp
        self.lastCaptureTimestamp = lastCaptureTimestamp
        self.actualDurationNanoseconds = max(0, actualDurationNanoseconds)
    }
}

public struct MultiPhotoLUTSelection: Codable, Equatable, Sendable {
    public let role: MultiCameraRole
    public let identifier: String?
    public let intensity: Double

    public init(role: MultiCameraRole, identifier: String? = nil, intensity: Double = 1) {
        self.role = role
        self.identifier = identifier
        self.intensity = min(max(intensity, 0), 1)
    }
}

public struct MultiPhotoLUTConfiguration: Codable, Equatable, Sendable {
    public let selections: [MultiPhotoLUTSelection]

    public init(selections: [MultiPhotoLUTSelection] = []) {
        var seen = Set<MultiCameraRole>()
        self.selections = selections.filter { seen.insert($0.role).inserted }
    }

    public func selection(for role: MultiCameraRole) -> MultiPhotoLUTSelection? {
        selections.first(where: { $0.role == role })
    }

    public func identifier(for role: MultiCameraRole) -> String? {
        selection(for: role)?.identifier
    }
}

/// A non-destructive output derived from one captured original.  The original
/// asset remains the source of truth and is never replaced by this record.
public struct MultiPhotoDerivedAsset: Codable, Equatable, Sendable {
    public let id: String
    public let originalAssetID: String
    public let role: MultiCameraRole
    public let url: URL
    public let lutIdentifier: String?
    public let lutIntensity: Double
    public let byteCount: Int

    public init(
        id: String,
        originalAssetID: String,
        role: MultiCameraRole,
        url: URL,
        lutIdentifier: String?,
        lutIntensity: Double,
        byteCount: Int
    ) {
        self.id = id
        self.originalAssetID = originalAssetID
        self.role = role
        self.url = url
        self.lutIdentifier = lutIdentifier
        self.lutIntensity = min(max(lutIntensity, 0), 1)
        self.byteCount = max(0, byteCount)
    }
}

public struct MultiPhotoManifestError: Codable, Equatable, Sendable {
    public let assetID: String
    public let role: MultiCameraRole
    public let stage: String
    public let message: String

    public init(assetID: String, role: MultiCameraRole, stage: String, message: String) {
        self.assetID = assetID
        self.role = role
        self.stage = stage
        self.message = message
    }
}

/// A manifest that preserves one take ID while exposing actual phase and
/// per-sensor timestamps.  It never claims four-sensor simultaneity when the
/// selected plan is a sequential fallback.
public struct MultiPhotoCaptureManifest: Codable, Equatable, Sendable {
    public let takeID: String
    public let plan: MultiPhotoCapturePlan
    public let commonStart: CaptureClock
    public let phaseTimings: [MultiPhotoPhaseTiming]
    public let assets: [MultiPhotoAsset]
    public let lutConfiguration: MultiPhotoLUTConfiguration
    public let derivedAssets: [MultiPhotoDerivedAsset]
    public let errors: [MultiPhotoManifestError]

    private enum CodingKeys: String, CodingKey {
        case takeID, plan, commonStart, phaseTimings, assets, lutConfiguration
        case derivedAssets, errors
    }

    public init(
        takeID: String,
        plan: MultiPhotoCapturePlan,
        commonStart: CaptureClock,
        phaseTimings: [MultiPhotoPhaseTiming] = [],
        assets: [MultiPhotoAsset] = [],
        lutConfiguration: MultiPhotoLUTConfiguration = .init(),
        derivedAssets: [MultiPhotoDerivedAsset] = [],
        errors: [MultiPhotoManifestError] = []
    ) {
        self.takeID = takeID
        self.plan = plan
        self.commonStart = commonStart
        self.phaseTimings = phaseTimings
        self.assets = assets
        self.lutConfiguration = lutConfiguration
        self.derivedAssets = derivedAssets
        self.errors = errors
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        takeID = try values.decode(String.self, forKey: .takeID)
        plan = try values.decode(MultiPhotoCapturePlan.self, forKey: .plan)
        commonStart = try values.decode(CaptureClock.self, forKey: .commonStart)
        phaseTimings = try values.decodeIfPresent([MultiPhotoPhaseTiming].self, forKey: .phaseTimings) ?? []
        assets = try values.decodeIfPresent([MultiPhotoAsset].self, forKey: .assets) ?? []
        lutConfiguration = try values.decodeIfPresent(MultiPhotoLUTConfiguration.self, forKey: .lutConfiguration) ?? .init()
        derivedAssets = try values.decodeIfPresent([MultiPhotoDerivedAsset].self, forKey: .derivedAssets) ?? []
        errors = try values.decodeIfPresent([MultiPhotoManifestError].self, forKey: .errors) ?? []
    }

    public var isExactSimultaneous: Bool { plan.isExactSimultaneous }

    public func actualTimestamp(for role: MultiCameraRole) -> CaptureClock? {
        assets.first(where: { $0.role == role })?.captureTimestamp
    }
}

public struct MultiPhotoNormalizedRect: Codable, Equatable, Sendable {
    public let x: Double
    public let y: Double
    public let width: Double
    public let height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = min(max(x, 0), 1)
        self.y = min(max(y, 0), 1)
        self.width = min(max(width, 0), 1 - self.x)
        self.height = min(max(height, 0), 1 - self.y)
    }
}

public enum MultiPhotoFrameMask: String, Codable, CaseIterable, Sendable {
    case rectangle
    case rounded
    case circle
}

public struct MultiPhotoFrameTile: Codable, Equatable, Sendable {
    public let role: MultiCameraRole
    public let rect: MultiPhotoNormalizedRect
    public let mask: MultiPhotoFrameMask

    public init(
        role: MultiCameraRole,
        rect: MultiPhotoNormalizedRect,
        mask: MultiPhotoFrameMask = .rectangle
    ) {
        self.role = role
        self.rect = rect
        self.mask = mask
    }
}

public enum MultiPhotoViewLayout: String, Codable, CaseIterable, Sendable {
    case grid2x2
    case hero
    case verticalFilmstrip
    case horizontalFilmstrip
    case carousel
}

public struct MultiPhotoFrameDescriptor: Codable, Equatable, Sendable {
    public let layout: MultiPhotoViewLayout
    public let tiles: [MultiPhotoFrameTile]
    public let selectedRole: MultiCameraRole?

    public init(
        layout: MultiPhotoViewLayout,
        tiles: [MultiPhotoFrameTile],
        selectedRole: MultiCameraRole? = nil
    ) {
        self.layout = layout
        self.tiles = tiles
        self.selectedRole = selectedRole
    }
}

public struct MultiPhotoFrameDescriptorFactory: Sendable {
    public init() {}

    public func make(
        layout: MultiPhotoViewLayout,
        roles: [MultiCameraRole],
        selectedRole: MultiCameraRole? = nil
    ) -> MultiPhotoFrameDescriptor {
        let ordered = Array(MultiCameraRole.allCases.filter { roles.contains($0) }.prefix(4))
        let tiles: [MultiPhotoFrameTile]
        switch layout {
        case .grid2x2:
            tiles = ordered.enumerated().map { index, role in
                let column = Double(index % 2) * 0.5
                let row = Double(index / 2) * 0.5
                return MultiPhotoFrameTile(
                    role: role,
                    rect: .init(x: column, y: row, width: 0.5, height: 0.5)
                )
            }
        case .hero:
            tiles = ordered.enumerated().map { index, role in
                if index == 0 {
                    return MultiPhotoFrameTile(role: role, rect: .init(x: 0, y: 0, width: 0.7, height: 1))
                }
                let row = Double(index - 1) * 0.3333333333
                return MultiPhotoFrameTile(role: role, rect: .init(x: 0.7, y: row, width: 0.3, height: 0.3333333333))
            }
        case .verticalFilmstrip:
            let height = ordered.isEmpty ? 0 : 1 / Double(ordered.count)
            tiles = ordered.enumerated().map { index, role in
                MultiPhotoFrameTile(role: role, rect: .init(x: 0, y: Double(index) * height, width: 1, height: height))
            }
        case .horizontalFilmstrip:
            let width = ordered.isEmpty ? 0 : 1 / Double(ordered.count)
            tiles = ordered.enumerated().map { index, role in
                MultiPhotoFrameTile(role: role, rect: .init(x: Double(index) * width, y: 0, width: width, height: 1))
            }
        case .carousel:
            tiles = ordered.map { role in
                return MultiPhotoFrameTile(role: role, rect: .init(x: 0, y: 0, width: 1, height: 1))
            }
        }
        return MultiPhotoFrameDescriptor(layout: layout, tiles: tiles, selectedRole: selectedRole)
    }
}

/// Chooses the highest concurrency partition that is both supported and
/// sustainable.  Supported sets are supplied by AVFoundation discovery; no
/// hardware assumptions are made here.
public struct AdaptiveMultiPhotoCapturePlanner: Sendable {
    private let capability: MultiPhotoCaptureCapability

    public init(capability: MultiPhotoCaptureCapability) {
        self.capability = capability
    }

    public func plan(
        for roles: [MultiCameraRole],
        reasonIfUnavailable: String = "requested_roles_not_supported"
    ) -> MultiPhotoCapturePlan {
        let requested = MultiCameraRole.allCases.filter { roles.contains($0) }
        guard requested.count == roles.count, !requested.isEmpty else {
            return MultiPhotoCapturePlan(
                kind: .unavailable,
                isExactSimultaneous: false,
                reason: "invalid_requested_roles",
                strategy: .unavailable
            )
        }

        let partitions = makePartitions(for: requested)
        guard let best = partitions.sorted(by: isBetter).first else {
            return MultiPhotoCapturePlan(
                kind: .unavailable,
                isExactSimultaneous: false,
                reason: reasonIfUnavailable,
                strategy: .unavailable
            )
        }
        let strategy = strategy(for: best)
        return MultiPhotoCapturePlan(
            kind: best.count == 1 && best[0].roles.count == requested.count ? .simultaneous : .sequential,
            phases: best.map {
                MultiPhotoCapturePhase(
                    roles: $0.roles,
                    deviceIDs: $0.deviceIDs,
                    hardwareCost: $0.hardwareCost,
                    systemPressureCost: $0.systemPressureCost
                )
            },
            isExactSimultaneous: best.count == 1,
            reason: best.count == 1 ? nil : strategy.rawValue,
            strategy: strategy
        )
    }

    private struct CandidatePhase: Sendable {
        let roles: [MultiCameraRole]
        let deviceIDs: [String]
        let hardwareCost: Double
        let systemPressureCost: Double
    }

    private func makePartitions(for roles: [MultiCameraRole]) -> [[CandidatePhase]] {
        var phases: [CandidatePhase] = []
        for set in capability.supportedSets where set.isSustainable {
            let resolved = set.deviceIDs.compactMap { id in capability.physicalDevices.first(where: { $0.id == id }) }
            let setRoles = resolved.map(\.role)
            guard resolved.count == set.deviceIDs.count,
                  !setRoles.isEmpty,
                  Set(setRoles).count == setRoles.count,
                  Set(setRoles).isSubset(of: Set(roles)) else { continue }
            let deviceIDByRole = Dictionary(uniqueKeysWithValues: resolved.map { ($0.role, $0.id) })
            let orderedRoles = MultiCameraRole.allCases.filter { setRoles.contains($0) }
            let orderedDeviceIDs = orderedRoles.compactMap { deviceIDByRole[$0] }
            guard orderedDeviceIDs.count == orderedRoles.count else { continue }
            phases.append(CandidatePhase(
                roles: orderedRoles,
                deviceIDs: orderedDeviceIDs,
                hardwareCost: set.hardwareCost,
                systemPressureCost: set.systemPressureCost
            ))
        }
        for role in roles {
            guard let id = capability.deviceID(for: role) else { continue }
            phases.append(CandidatePhase(roles: [role], deviceIDs: [id], hardwareCost: 0, systemPressureCost: 0))
        }

        var results: [[CandidatePhase]] = []
        func search(remaining: Set<MultiCameraRole>, selected: [CandidatePhase]) {
            if remaining.isEmpty {
                results.append(selected)
                return
            }
            guard let nextRole = roles.first(where: { remaining.contains($0) }) else { return }
            for phase in phases where phase.roles.contains(nextRole) && Set(phase.roles).isSubset(of: remaining) {
                search(
                    remaining: remaining.subtracting(phase.roles),
                    selected: selected + [phase]
                )
            }
        }
        search(remaining: Set(roles), selected: [])
        return results
    }

    private func strategy(for phases: [CandidatePhase]) -> MultiPhotoCaptureStrategy {
        let counts = phases.map { $0.roles.count }.sorted(by: >)
        switch counts {
        case [4]: return .fourSimultaneous
        case [3, 1]: return .threePlusOne
        case [2, 2]: return .twoPlusTwo
        case [2, 1, 1]: return .twoPlusOnePlusOne
        case [1, 1, 1, 1]: return .sequential
        default: return .unavailable
        }
    }

    private func isBetter(_ lhs: [CandidatePhase], _ rhs: [CandidatePhase]) -> Bool {
        let left = strategy(for: lhs)
        let right = strategy(for: rhs)
        if left.priority != right.priority { return left.priority < right.priority }
        let leftMixed = lhs.filter(Self.isMixedFrontAndBack).count
        let rightMixed = rhs.filter(Self.isMixedFrontAndBack).count
        if leftMixed != rightMixed { return leftMixed < rightMixed }
        let leftCost = lhs.reduce(0) { $0 + $1.hardwareCost + $1.systemPressureCost }
        let rightCost = rhs.reduce(0) { $0 + $1.hardwareCost + $1.systemPressureCost }
        if leftCost != rightCost { return leftCost < rightCost }
        return lhs.flatMap(\.deviceIDs).joined(separator: ",")
            < rhs.flatMap(\.deviceIDs).joined(separator: ",")
    }

    private static func isMixedFrontAndBack(_ phase: CandidatePhase) -> Bool {
        phase.roles.contains(.front) && phase.roles.contains { $0 != .front }
    }
}
