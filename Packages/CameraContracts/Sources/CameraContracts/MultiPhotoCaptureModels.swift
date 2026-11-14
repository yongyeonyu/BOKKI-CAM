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
    case threeSimultaneous
    case twoPlusOne
    case threePlusOne
    case twoPlusTwo
    case twoPlusOnePlusOne
    case sequential
    case unavailable

    fileprivate var priority: Int {
        switch self {
        case .fourSimultaneous, .threeSimultaneous: 0
        case .threePlusOne: 1
        case .twoPlusTwo: 2
        case .twoPlusOnePlusOne, .twoPlusOne: 3
        case .sequential: 4
        case .unavailable: 5
        }
    }
}

/// Describes the policy used to keep a multi-camera preview truthful when the
/// requested sensors cannot all be live at the same time.
public enum MultiPhotoPreviewPolicy: String, Codable, CaseIterable, Sendable {
    case balanced
    case rearPinned
    case rollingOverlap
}

/// Describes how a role is represented by the multi-camera preview.
public enum MultiPhotoPreviewFeedMode: String, Codable, CaseIterable, Sendable {
    case live
    case cached
    case rotating
    case refreshing
}

/// A capability-qualified preview feed.  The device ID is kept alongside the
/// role so a UI or capture layer cannot silently bind a role to another lens.
public struct MultiPhotoPreviewFeed: Codable, Equatable, Sendable {
    public let role: MultiCameraRole
    public let deviceID: String
    public let mode: MultiPhotoPreviewFeedMode
    public let rotationPhaseIndex: Int?

    public init(
        role: MultiCameraRole,
        deviceID: String,
        mode: MultiPhotoPreviewFeedMode,
        rotationPhaseIndex: Int? = nil
    ) {
        self.role = role
        self.deviceID = deviceID
        self.mode = mode
        self.rotationPhaseIndex = rotationPhaseIndex
    }
}

/// One capability-qualified three-camera preview window. Adjacent windows
/// retain two roles and replace only the exiting role with the entering role.
public struct MultiPhotoPreviewWindow: Codable, Equatable, Sendable {
    public let index: Int
    public let roles: [MultiCameraRole]
    public let deviceIDs: [String]
    public let preservedRoles: [MultiCameraRole]
    public let exitingRoles: [MultiCameraRole]
    public let enteringRoles: [MultiCameraRole]

    public init(
        index: Int,
        roles: [MultiCameraRole],
        deviceIDs: [String],
        preservedRoles: [MultiCameraRole] = [],
        exitingRoles: [MultiCameraRole] = [],
        enteringRoles: [MultiCameraRole] = []
    ) {
        self.index = max(0, index)
        self.roles = roles
        self.deviceIDs = deviceIDs
        self.preservedRoles = preservedRoles
        self.exitingRoles = exitingRoles
        self.enteringRoles = enteringRoles
    }
}

public enum MultiPhotoPreviewCadenceTier: String, Codable, CaseIterable, Sendable {
    case milliseconds250
    case milliseconds500
    case milliseconds1000
    case rearPinnedFrontRefresh

    public var dwellMilliseconds: Int {
        switch self {
        case .milliseconds250: 250
        case .milliseconds500: 500
        case .milliseconds1000, .rearPinnedFrontRefresh: 1_000
        }
    }

    fileprivate var slower: Self {
        switch self {
        case .milliseconds250: .milliseconds500
        case .milliseconds500: .milliseconds1000
        case .milliseconds1000, .rearPinnedFrontRefresh: .rearPinnedFrontRefresh
        }
    }

    fileprivate var faster: Self {
        switch self {
        case .milliseconds250, .milliseconds500: .milliseconds250
        case .milliseconds1000: .milliseconds500
        case .rearPinnedFrontRefresh: .milliseconds1000
        }
    }
}

/// Pure cadence hysteresis used by the AVFoundation coordinator. Repeated
/// failures degrade quickly while recovery requires a longer stable window.
public struct MultiPhotoPreviewCadenceController: Equatable, Sendable {
    public private(set) var tier: MultiPhotoPreviewCadenceTier
    public private(set) var consecutiveFailures: Int
    public private(set) var consecutiveStableTransitions: Int
    public let failuresBeforeDegrading: Int
    public let stableTransitionsBeforeRecovering: Int

    public init(
        tier: MultiPhotoPreviewCadenceTier = .milliseconds250,
        consecutiveFailures: Int = 0,
        consecutiveStableTransitions: Int = 0,
        failuresBeforeDegrading: Int = 2,
        stableTransitionsBeforeRecovering: Int = 8
    ) {
        self.tier = tier
        self.consecutiveFailures = max(0, consecutiveFailures)
        self.consecutiveStableTransitions = max(0, consecutiveStableTransitions)
        self.failuresBeforeDegrading = max(1, failuresBeforeDegrading)
        self.stableTransitionsBeforeRecovering = max(1, stableTransitionsBeforeRecovering)
    }

    @discardableResult
    public mutating func recordFailure() -> MultiPhotoPreviewCadenceTier {
        consecutiveStableTransitions = 0
        consecutiveFailures += 1
        if consecutiveFailures >= failuresBeforeDegrading {
            tier = tier.slower
            consecutiveFailures = 0
        }
        return tier
    }

    @discardableResult
    public mutating func recordStableTransition() -> MultiPhotoPreviewCadenceTier {
        consecutiveFailures = 0
        consecutiveStableTransitions += 1
        if consecutiveStableTransitions >= stableTransitionsBeforeRecovering {
            tier = tier.faster
            consecutiveStableTransitions = 0
        }
        return tier
    }
}

/// Bounded commit-to-first-PTS history used to begin a graph delta before the
/// next monotonic phase deadline. The scheduler never treats the requested
/// cadence as time to sleep after a transition has already completed.
public struct MultiPhotoPreviewLatencyEstimator: Equatable, Sendable {
    public let capacity: Int
    public let ewmaWeight: Double
    public private(set) var samplesMilliseconds: [Double]
    public private(set) var ewmaMilliseconds: Double

    public init(
        capacity: Int = 128,
        ewmaWeight: Double = 0.2,
        samplesMilliseconds: [Double] = [],
        ewmaMilliseconds: Double = 0
    ) {
        self.capacity = max(4, capacity)
        self.ewmaWeight = min(max(ewmaWeight, 0.01), 1)
        self.samplesMilliseconds = Array(
            samplesMilliseconds.filter { $0.isFinite && $0 >= 0 }.suffix(max(4, capacity))
        )
        self.ewmaMilliseconds = max(0, ewmaMilliseconds.isFinite ? ewmaMilliseconds : 0)
    }

    public var sampleCount: Int { samplesMilliseconds.count }
    public var p50Milliseconds: Double { percentile(0.50) }
    public var p95Milliseconds: Double { percentile(0.95) }
    public var maximumMilliseconds: Double { samplesMilliseconds.max() ?? 0 }

    public mutating func record(milliseconds: Double) {
        guard milliseconds.isFinite, milliseconds >= 0 else { return }
        ewmaMilliseconds = samplesMilliseconds.isEmpty
            ? milliseconds
            : ewmaMilliseconds * (1 - ewmaWeight) + milliseconds * ewmaWeight
        samplesMilliseconds.append(milliseconds)
        if samplesMilliseconds.count > capacity {
            samplesMilliseconds.removeFirst(samplesMilliseconds.count - capacity)
        }
    }

    /// Returns the monotonic uptime at which configuration should begin so the
    /// first advancing PTS is expected no later than `phaseDeadlineUptime`.
    public func transitionStartUptime(
        phaseDeadlineUptime: UInt64,
        dwellMilliseconds: Int
    ) -> UInt64 {
        let boundedLead = min(
            max(ewmaMilliseconds, p95Milliseconds),
            Double(max(1, dwellMilliseconds)) * 0.8
        )
        let leadNanoseconds = UInt64((boundedLead * 1_000_000).rounded())
        return phaseDeadlineUptime > leadNanoseconds
            ? phaseDeadlineUptime - leadNanoseconds
            : 0
    }

    /// Advances from the previous phase deadline, skipping elapsed slots
    /// without accumulating drift from configure or first-frame latency.
    public func nextPhaseDeadlineUptime(
        previousDeadlineUptime: UInt64?,
        nowUptime: UInt64,
        dwellMilliseconds: Int
    ) -> UInt64 {
        let interval = UInt64(max(1, dwellMilliseconds)) * 1_000_000
        guard var candidate = previousDeadlineUptime else {
            return nowUptime + interval
        }
        candidate += interval
        if candidate <= nowUptime {
            let missedIntervals = (nowUptime - candidate) / interval + 1
            candidate += missedIntervals * interval
        }
        return candidate
    }

    private func percentile(_ value: Double) -> Double {
        guard !samplesMilliseconds.isEmpty else { return 0 }
        let sorted = samplesMilliseconds.sorted()
        let rank = Int(ceil(Double(sorted.count) * min(max(value, 0), 1))) - 1
        return sorted[min(max(rank, 0), sorted.count - 1)]
    }
}

public struct MultiPhotoPreviewFrameIdentity: Equatable, Sendable {
    public let generation: UInt64
    public let presentationTimestampNanoseconds: Int64

    public init(generation: UInt64, presentationTimestampNanoseconds: Int64) {
        self.generation = generation
        self.presentationTimestampNanoseconds = presentationTimestampNanoseconds
    }
}

public enum MultiPhotoPreviewFrameDecision: Equatable, Sendable {
    case accept
    case repeatedFrame
    case presentationTimestampRegressed
    case previousGeneration
}

/// Pure atomic-swap gate shared by tests and the Metal preview coordinator.
/// A new generation is still required to advance the role's PTS.
public struct MultiPhotoPreviewFrameSwapGate: Equatable, Sendable {
    public private(set) var displayed: MultiPhotoPreviewFrameIdentity?

    public init(displayed: MultiPhotoPreviewFrameIdentity? = nil) {
        self.displayed = displayed
    }

    public func decision(for candidate: MultiPhotoPreviewFrameIdentity) -> MultiPhotoPreviewFrameDecision {
        guard let displayed else { return .accept }
        guard candidate.generation >= displayed.generation else { return .previousGeneration }
        if candidate.presentationTimestampNanoseconds == displayed.presentationTimestampNanoseconds {
            return .repeatedFrame
        }
        guard candidate.presentationTimestampNanoseconds > displayed.presentationTimestampNanoseconds else {
            return .presentationTimestampRegressed
        }
        return .accept
    }

    @discardableResult
    public mutating func commit(_ candidate: MultiPhotoPreviewFrameIdentity) -> MultiPhotoPreviewFrameDecision {
        let result = decision(for: candidate)
        if result == .accept { displayed = candidate }
        return result
    }
}

/// Measures the largest consecutive PTS gap observed while an input is
/// preserved across a rolling graph delta. The applied frame duration is kept
/// with the sample so diagnostics can state the gap in frames instead of using
/// a hard-coded 30 fps assumption.
public struct MultiPhotoPTSContinuityTracker: Equatable, Sendable {
    public let appliedFrameDurationNanoseconds: Int64
    public private(set) var lastPresentationTimestampNanoseconds: Int64
    public private(set) var maximumGapNanoseconds: Int64 = 0
    public private(set) var advancingFrameCount: Int = 0

    public init(
        baselinePresentationTimestampNanoseconds: Int64,
        appliedFrameDurationNanoseconds: Int64
    ) {
        lastPresentationTimestampNanoseconds = baselinePresentationTimestampNanoseconds
        self.appliedFrameDurationNanoseconds = max(1, appliedFrameDurationNanoseconds)
    }

    public mutating func record(presentationTimestampNanoseconds: Int64) {
        guard presentationTimestampNanoseconds > lastPresentationTimestampNanoseconds else {
            return
        }
        maximumGapNanoseconds = max(
            maximumGapNanoseconds,
            presentationTimestampNanoseconds - lastPresentationTimestampNanoseconds
        )
        lastPresentationTimestampNanoseconds = presentationTimestampNanoseconds
        advancingFrameCount += 1
    }

    public var maximumGapFrames: Double {
        Double(maximumGapNanoseconds) / Double(appliedFrameDurationNanoseconds)
    }

    public var isWithinTwoFrameLimit: Bool {
        advancingFrameCount > 0 && maximumGapFrames <= 2.0001
    }
}

/// Converts a normalized, already-cropped preview coordinate back to the
/// capture device's landscape-right point-of-interest coordinate system.
public enum MultiPhotoFocusPointMapper {
    public static func devicePoint(
        fromDisplayPoint point: CGPoint,
        videoRotationDegrees: Double,
        isMirrored: Bool
    ) -> CGPoint {
        CameraSourceToDisplayTransform(
            rotationDegrees: videoRotationDegrees,
            mirrorsHorizontally: isMirrored
        ).sourcePoint(fromDisplayPoint: point)
    }
}

/// The honest preview contract for a requested set of physical cameras.
/// `liveFeeds` are shown concurrently; `cachedFeeds` keep the last frame in a
/// stable pane; `rotationPhases` are the remaining capability-qualified groups
/// that may be refreshed into those preview panes.
public struct MultiPhotoPreviewPlan: Codable, Equatable, Sendable {
    public let requestedRoles: [MultiCameraRole]
    public let feeds: [MultiPhotoPreviewFeed]
    public let liveFeeds: [MultiPhotoPreviewFeed]
    public let cachedFeeds: [MultiPhotoPreviewFeed]
    public let rotatingFeeds: [MultiPhotoPreviewFeed]
    public let rotationPhases: [[MultiCameraRole]]
    public let rollingWindows: [MultiPhotoPreviewWindow]?
    public let unavailableRoles: [MultiCameraRole]
    public let isExactAllLive: Bool
    public let reason: String?
    public let policy: MultiPhotoPreviewPolicy
    public let pinnedRoles: [MultiCameraRole]

    public init(
        requestedRoles: [MultiCameraRole],
        feeds: [MultiPhotoPreviewFeed] = [],
        rotationPhases: [[MultiCameraRole]] = [],
        rollingWindows: [MultiPhotoPreviewWindow]? = nil,
        unavailableRoles: [MultiCameraRole] = [],
        isExactAllLive: Bool,
        reason: String? = nil,
        policy: MultiPhotoPreviewPolicy = .balanced,
        pinnedRoles: [MultiCameraRole] = []
    ) {
        self.requestedRoles = requestedRoles
        self.feeds = feeds
        self.liveFeeds = feeds.filter { $0.mode == .live }
        self.cachedFeeds = feeds.filter { $0.mode == .cached }
        self.rotatingFeeds = feeds.filter { $0.mode == .rotating }
        self.rotationPhases = rotationPhases
        self.rollingWindows = rollingWindows
        self.unavailableRoles = unavailableRoles
        self.isExactAllLive = isExactAllLive
        self.reason = reason
        self.policy = policy
        self.pinnedRoles = pinnedRoles
    }

    public var liveRoles: [MultiCameraRole] { liveFeeds.map(\.role) }
    public var cachedRoles: [MultiCameraRole] { cachedFeeds.map(\.role) }
    public var rotatingRoles: [MultiCameraRole] { rotatingFeeds.map(\.role) }
    public var refreshingFeeds: [MultiPhotoPreviewFeed] {
        feeds.filter { $0.mode == .refreshing }
    }
    public var refreshingRoles: [MultiCameraRole] { refreshingFeeds.map(\.role) }
    public var isRearPinned: Bool { policy == .rearPinned }
    public var isRollingOverlap: Bool { policy == .rollingOverlap && !(rollingWindows ?? []).isEmpty }
    public var canRefreshFrontPreview: Bool {
        isRearPinned
            && rotatingRoles.contains(.front)
            && rotationPhases.contains([.front])
    }
    public var maximumConcurrentLiveRoles: Int { liveFeeds.count }
    public func rollingWindows(pinning role: MultiCameraRole?) -> [MultiPhotoPreviewWindow] {
        guard let role else { return rollingWindows ?? [] }
        return (rollingWindows ?? []).filter { $0.roles.contains(role) }
    }
    public var isAvailable: Bool {
        guard !requestedRoles.isEmpty, unavailableRoles.isEmpty else { return false }
        let requested = Set(requestedRoles)
        let feedRoles = feeds.map(\.role)
        let feedDeviceIDs = feeds.map(\.deviceID)
        return Set(feedRoles) == requested
            && feedRoles.count == requestedRoles.count
            && Set(feedDeviceIDs).count == feedDeviceIDs.count
    }
    public var isExactFourWayLive: Bool {
        requestedRoles.count == 4 && isExactAllLive && liveFeeds.count == 4
    }

    public func runtimePlan(
        activeRoles: [MultiCameraRole],
        refreshingRole: MultiCameraRole? = nil,
        refreshingRoles: [MultiCameraRole] = [],
        reason runtimeReason: String? = nil
    ) -> MultiPhotoPreviewPlan {
        let active = Set(activeRoles)
        let refreshing = Set(refreshingRoles).union(
            refreshingRole.map { [$0] } ?? []
        )
        let runtimeFeeds = feeds.map { feed in
            let mode: MultiPhotoPreviewFeedMode
            if refreshing.contains(feed.role) {
                mode = .refreshing
            } else if active.contains(feed.role) {
                mode = .live
            } else {
                mode = .cached
            }
            return MultiPhotoPreviewFeed(
                role: feed.role,
                deviceID: feed.deviceID,
                mode: mode,
                rotationPhaseIndex: feed.rotationPhaseIndex
            )
        }
        return MultiPhotoPreviewPlan(
            requestedRoles: requestedRoles,
            feeds: runtimeFeeds,
            rotationPhases: rotationPhases,
            rollingWindows: rollingWindows,
            unavailableRoles: unavailableRoles,
            isExactAllLive: isExactAllLive
                && active.count == requestedRoles.count
                && refreshing.isEmpty,
            reason: runtimeReason ?? reason,
            policy: policy,
            pinnedRoles: pinnedRoles
        )
    }
}

/// Produces a deterministic preview plan from the same MultiCam capability
/// snapshot used by photo capture.  Exact all-live support wins; otherwise
/// the largest supported capture phase stays live and the remaining phases
/// are explicitly marked rotating.
public struct MultiPhotoPreviewPlanner: Sendable {
    private let capability: MultiPhotoCaptureCapability

    public init(capability: MultiPhotoCaptureCapability) {
        self.capability = capability
    }

    public func plan(
        for roles: [MultiCameraRole],
        policy: MultiPhotoPreviewPolicy = .balanced
    ) -> MultiPhotoPreviewPlan {
        guard !roles.isEmpty else {
            return MultiPhotoPreviewPlan(
                requestedRoles: roles,
                isExactAllLive: false,
                reason: "empty_requested_roles"
            )
        }

        guard Set(roles).count == roles.count else {
            return MultiPhotoPreviewPlan(
                requestedRoles: roles,
                isExactAllLive: false,
                reason: "duplicate_requested_roles"
            )
        }

        let unavailable = roles.filter { capability.deviceID(for: $0) == nil }
        guard unavailable.isEmpty else {
            return MultiPhotoPreviewPlan(
                requestedRoles: roles,
                unavailableRoles: unavailable,
                isExactAllLive: false,
                reason: "requested_role_device_unavailable"
            )
        }

        if let supportedSet = capability.supportedSet(for: roles) {
            let devicesByID = Dictionary(uniqueKeysWithValues: capability.physicalDevices.map { ($0.id, $0) })
            let roleDeviceIDs = roles.compactMap { role in
                supportedSet.deviceIDs.first { devicesByID[$0]?.role == role }
            }
            let feeds = roles.enumerated().compactMap { index, role -> MultiPhotoPreviewFeed? in
                guard index < roleDeviceIDs.count else { return nil }
                return MultiPhotoPreviewFeed(role: role, deviceID: roleDeviceIDs[index], mode: .live)
            }
            return MultiPhotoPreviewPlan(
                requestedRoles: roles,
                feeds: feeds,
                isExactAllLive: feeds.count == roles.count,
                reason: feeds.count == roles.count ? nil : "role_device_binding_incomplete",
                policy: policy,
                pinnedRoles: policy == .rearPinned ? rearRoles(in: roles) : []
            )
        }

        if policy == .rollingOverlap {
            return rollingOverlapPlan(for: roles) ?? rearPinnedPlan(for: roles)
        }

        if policy == .rearPinned {
            return rearPinnedPlan(for: roles)
        }

        let phases = previewPhases(for: roles)
        guard !phases.isEmpty else {
            return MultiPhotoPreviewPlan(
                requestedRoles: roles,
                isExactAllLive: false,
                reason: "no_supported_preview_phase"
            )
        }

        let livePhaseIndex = phases.indices.max { lhs, rhs in
            if phases[lhs].roles.count != phases[rhs].roles.count {
                return phases[lhs].roles.count < phases[rhs].roles.count
            }
            return firstRoleIndex(in: phases[lhs].roles, roles: roles) > firstRoleIndex(in: phases[rhs].roles, roles: roles)
        } ?? 0
        let livePhase = phases[livePhaseIndex]
        let liveRoles = livePhase.roles
        var rotatingPhases = phases.enumerated().compactMap { index, phase in
            index == livePhaseIndex ? nil : phase
        }
        var coveredRoles = Set(liveRoles)
        coveredRoles.formUnion(rotatingPhases.flatMap(\.roles))
        for role in roles where !coveredRoles.contains(role) {
            guard let deviceID = capability.deviceID(for: role) else { continue }
            rotatingPhases.append(PreviewPhase(roles: [role], deviceIDs: [deviceID]))
            coveredRoles.insert(role)
        }
        let feeds = roles.compactMap { role -> MultiPhotoPreviewFeed? in
            let liveDeviceID = zip(livePhase.roles, livePhase.deviceIDs)
                .first(where: { $0.0 == role })?.1
            let rotatingDeviceID = rotatingPhases.lazy.compactMap { phase in
                zip(phase.roles, phase.deviceIDs).first(where: { $0.0 == role })?.1
            }.first
            guard let deviceID = liveDeviceID ?? rotatingDeviceID else { return nil }
            if liveRoles.contains(role) {
                return MultiPhotoPreviewFeed(role: role, deviceID: deviceID, mode: .live)
            }
            let phaseIndex = rotatingPhases.firstIndex(where: { $0.roles.contains(role) })
            return MultiPhotoPreviewFeed(
                role: role,
                deviceID: deviceID,
                mode: .rotating,
                rotationPhaseIndex: phaseIndex
            )
        }

        return MultiPhotoPreviewPlan(
            requestedRoles: roles,
            feeds: feeds,
            rotationPhases: rotatingPhases.map(\.roles),
            isExactAllLive: false,
            reason: "exact_all_live_unavailable"
        )
    }

    private func rearPinnedPlan(for roles: [MultiCameraRole]) -> MultiPhotoPreviewPlan {
        let rearRoles = rearRoles(in: roles)
        guard !rearRoles.isEmpty else {
            return plan(for: roles, policy: .balanced)
        }

        let rearPhases = previewPhases(for: rearRoles)
        let base = rearPhases.max { lhs, rhs in
            if lhs.roles.count != rhs.roles.count {
                return lhs.roles.count < rhs.roles.count
            }
            return firstRoleIndex(in: lhs.roles, roles: rearRoles)
                > firstRoleIndex(in: rhs.roles, roles: rearRoles)
        } ?? PreviewPhase(
            roles: [rearRoles[0]],
            deviceIDs: [capability.deviceID(for: rearRoles[0])!]
        )
        let baseDeviceIDByRole = Dictionary(uniqueKeysWithValues: zip(base.roles, base.deviceIDs))
        let hasFront = roles.contains(.front)
        var rearRotationPhases: [PreviewPhase] = []
        if !hasFront {
            var uncovered = Set(rearRoles).subtracting(base.roles)
            var remaining = rearPhases.filter { phase in
                phase.roles != base.roles
                    && phase.roles.contains { !base.roles.contains($0) }
            }
            while !uncovered.isEmpty,
                  let bestIndex = remaining.indices.max(by: { lhs, rhs in
                      let leftNewRoles = uncovered.intersection(remaining[lhs].roles).count
                      let rightNewRoles = uncovered.intersection(remaining[rhs].roles).count
                      if leftNewRoles != rightNewRoles {
                          return leftNewRoles < rightNewRoles
                      }
                      return firstRoleIndex(in: remaining[lhs].roles, roles: rearRoles)
                          > firstRoleIndex(in: remaining[rhs].roles, roles: rearRoles)
                  }) {
                let phase = remaining.remove(at: bestIndex)
                let newlyCovered = uncovered.intersection(phase.roles)
                guard !newlyCovered.isEmpty else { break }
                rearRotationPhases.append(phase)
                uncovered.subtract(newlyCovered)
            }
            for role in rearRoles where uncovered.contains(role) {
                guard let deviceID = capability.deviceID(for: role) else { continue }
                rearRotationPhases.append(
                    PreviewPhase(roles: [role], deviceIDs: [deviceID])
                )
                uncovered.remove(role)
            }
        }
        let feeds = roles.compactMap { role -> MultiPhotoPreviewFeed? in
            guard let deviceID = capability.deviceID(for: role) else { return nil }
            if let baseDeviceID = baseDeviceIDByRole[role] {
                return MultiPhotoPreviewFeed(role: role, deviceID: baseDeviceID, mode: .live)
            }
            if role != .front {
                if !hasFront,
                   let phaseIndex = rearRotationPhases.firstIndex(where: {
                       $0.roles.contains(role)
                   }) {
                    return MultiPhotoPreviewFeed(
                        role: role,
                        deviceID: deviceID,
                        mode: .rotating,
                        rotationPhaseIndex: phaseIndex
                    )
                }
                return MultiPhotoPreviewFeed(role: role, deviceID: deviceID, mode: .cached)
            }
            return MultiPhotoPreviewFeed(
                role: role,
                deviceID: deviceID,
                mode: .rotating,
                rotationPhaseIndex: hasFront ? 0 : nil
            )
        }
        let rotationPhases = rearRotationPhases.map(\.roles)
            + (hasFront ? [[MultiCameraRole.front]] : [])
        let reason: String
        if hasFront {
            reason = "rear_pinned_front_refresh"
        } else if rearRotationPhases.isEmpty {
            reason = "rear_pinned_rear_live"
        } else {
            reason = "rear_pinned_rear_refresh"
        }
        return MultiPhotoPreviewPlan(
            requestedRoles: roles,
            feeds: feeds,
            rotationPhases: rotationPhases,
            isExactAllLive: false,
            reason: reason,
            policy: .rearPinned,
            pinnedRoles: rearRoles
        )
    }

    private func rollingOverlapPlan(for roles: [MultiCameraRole]) -> MultiPhotoPreviewPlan? {
        let canonicalRoles = MultiCameraRole.allCases.filter { roles.contains($0) }
        guard canonicalRoles.count == 4, Set(canonicalRoles) == Set(roles) else { return nil }

        let requestedWindows = canonicalRoles.indices.map { start in
            (0..<3).map { canonicalRoles[(start + $0) % canonicalRoles.count] }
        }
        let devicesByID = Dictionary(
            uniqueKeysWithValues: capability.physicalDevices.map { ($0.id, $0) }
        )
        let phases = requestedWindows.compactMap { windowRoles -> PreviewPhase? in
            guard let supported = capability.supportedSet(for: windowRoles) else { return nil }
            let deviceIDs = windowRoles.compactMap { role in
                supported.deviceIDs.first { devicesByID[$0]?.role == role }
            }
            guard deviceIDs.count == windowRoles.count else { return nil }
            return PreviewPhase(roles: windowRoles, deviceIDs: deviceIDs)
        }
        guard phases.count == requestedWindows.count,
              Set(phases.flatMap(\.roles)) == Set(canonicalRoles) else { return nil }

        var deviceIDByRole: [MultiCameraRole: String] = [:]
        for phase in phases {
            for (role, deviceID) in zip(phase.roles, phase.deviceIDs) {
                if let existing = deviceIDByRole[role], existing != deviceID { return nil }
                deviceIDByRole[role] = deviceID
            }
        }
        guard deviceIDByRole.count == canonicalRoles.count else { return nil }

        let windows = phases.indices.compactMap { index -> MultiPhotoPreviewWindow? in
            let current = phases[index]
            let previous = phases[(index + phases.count - 1) % phases.count]
            let preserved = current.roles.filter { previous.roles.contains($0) }
            let exiting = previous.roles.filter { !current.roles.contains($0) }
            let entering = current.roles.filter { !previous.roles.contains($0) }
            guard preserved.count == 2, exiting.count == 1, entering.count == 1 else {
                return nil
            }
            return MultiPhotoPreviewWindow(
                index: index,
                roles: current.roles,
                deviceIDs: current.deviceIDs,
                preservedRoles: preserved,
                exitingRoles: exiting,
                enteringRoles: entering
            )
        }
        guard windows.count == phases.count, let first = phases.first else { return nil }

        let rotationPhases = Array(phases.dropFirst()).map(\.roles)
        let feeds = canonicalRoles.compactMap { role -> MultiPhotoPreviewFeed? in
            guard let deviceID = deviceIDByRole[role] else { return nil }
            if first.roles.contains(role) {
                return MultiPhotoPreviewFeed(role: role, deviceID: deviceID, mode: .live)
            }
            let phaseIndex = rotationPhases.firstIndex(where: { $0.contains(role) })
            return MultiPhotoPreviewFeed(
                role: role,
                deviceID: deviceID,
                mode: .rotating,
                rotationPhaseIndex: phaseIndex
            )
        }
        guard feeds.count == canonicalRoles.count else { return nil }
        return MultiPhotoPreviewPlan(
            requestedRoles: canonicalRoles,
            feeds: feeds,
            rotationPhases: rotationPhases,
            rollingWindows: windows,
            isExactAllLive: false,
            reason: "rolling_overlap_3_role_windows",
            policy: .rollingOverlap
        )
    }

    private func rearRoles(in roles: [MultiCameraRole]) -> [MultiCameraRole] {
        roles.filter { $0 != .front }
    }

    private struct PreviewPhase: Sendable {
        let roles: [MultiCameraRole]
        let deviceIDs: [String]
    }

    /// Builds a preview cover rather than reusing the still-capture partition.
    /// Overlapping supported sets keep as many panes moving as possible while
    /// the unsupported sensor is rotated into the graph.
    private func previewPhases(for roles: [MultiCameraRole]) -> [PreviewPhase] {
        let requested = Set(roles)
        let candidates = capability.supportedSets.compactMap { supported -> PreviewPhase? in
            guard supported.isSustainable else { return nil }
            let devicesByID = Dictionary(
                uniqueKeysWithValues: capability.physicalDevices.map { ($0.id, $0) }
            )
            let candidateRoles = supported.deviceIDs.compactMap { devicesByID[$0]?.role }
            guard candidateRoles.count == supported.deviceIDs.count,
                  !candidateRoles.isEmpty,
                  Set(candidateRoles).isSubset(of: requested) else { return nil }
            let orderedRoles = roles.filter { candidateRoles.contains($0) }
            let orderedDeviceIDs = orderedRoles.compactMap { role in
                supported.deviceIDs.first { devicesByID[$0]?.role == role }
            }
            guard orderedRoles.count == orderedDeviceIDs.count else { return nil }
            return PreviewPhase(
                roles: orderedRoles,
                deviceIDs: orderedDeviceIDs
            )
        }
        let orderedCandidates = orderedPhases(candidates, relativeTo: roles)
        guard let primary = orderedCandidates.max(by: { lhs, rhs in
            if lhs.roles.count != rhs.roles.count { return lhs.roles.count < rhs.roles.count }
            return firstRoleIndex(in: lhs.roles, roles: roles) > firstRoleIndex(in: rhs.roles, roles: roles)
        }) else {
            let capturePlan = AdaptiveMultiPhotoCapturePlanner(capability: capability).plan(for: roles)
            return orderedPhases(capturePlan.phases.map {
                PreviewPhase(roles: $0.roles, deviceIDs: $0.deviceIDs)
            }, relativeTo: roles)
        }

        var phases = [primary]
        var uncovered = requested.subtracting(primary.roles)
        var remaining = orderedCandidates.filter { $0.roles != primary.roles }
        while !uncovered.isEmpty {
            guard let bestIndex = remaining.indices.max(by: { lhs, rhs in
                previewCoverageScore(remaining[lhs], uncovered: uncovered, primary: primary)
                    < previewCoverageScore(remaining[rhs], uncovered: uncovered, primary: primary)
            }) else { break }
            let best = remaining.remove(at: bestIndex)
            let newlyCovered = uncovered.intersection(best.roles)
            guard !newlyCovered.isEmpty else { break }
            phases.append(best)
            uncovered.subtract(best.roles)
        }
        return phases
    }

    private func previewCoverageScore(
        _ phase: PreviewPhase,
        uncovered: Set<MultiCameraRole>,
        primary: PreviewPhase
    ) -> Int {
        let newlyCovered = uncovered.intersection(phase.roles).count
        let retainedLive = Set(primary.roles).intersection(phase.roles).count
        return newlyCovered * 10_000 + retainedLive * 100 + phase.roles.count
    }

    private func orderedPhases(
        _ phases: [PreviewPhase],
        relativeTo roles: [MultiCameraRole]
    ) -> [PreviewPhase] {
        phases
            .map { phase in
                let orderedRoles = roles.filter { phase.roles.contains($0) }
                let deviceIDByRole = Dictionary(uniqueKeysWithValues: zip(phase.roles, phase.deviceIDs).map { ($0.0, $0.1) })
                return PreviewPhase(
                    roles: orderedRoles,
                    deviceIDs: orderedRoles.compactMap { deviceIDByRole[$0] }
                )
            }
            .filter { !$0.roles.isEmpty && $0.roles.count == $0.deviceIDs.count }
            .sorted { lhs, rhs in
                firstRoleIndex(in: lhs.roles, roles: roles) < firstRoleIndex(in: rhs.roles, roles: roles)
            }
    }

    private func firstRoleIndex(in phase: [MultiCameraRole], roles: [MultiCameraRole]) -> Int {
        roles.firstIndex(where: { phase.contains($0) }) ?? roles.count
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
    public let identifier: String?
    public let intensity: Double
    public let version: String?
    public let workingSpace: String?

    private enum CodingKeys: String, CodingKey {
        case identifier, intensity, version, workingSpace, selections
    }

    public init(
        identifier: String? = nil,
        intensity: Double = 0,
        version: String? = nil,
        workingSpace: String? = nil
    ) {
        self.identifier = identifier
        self.intensity = min(max(intensity, 0), 1)
        self.version = version
        self.workingSpace = workingSpace
    }

    /// Compatibility initializer for manifests written before the global
    /// LUT contract. The first canonical selection becomes the take snapshot;
    /// role-specific overrides are not retained.
    public init(selections: [MultiPhotoLUTSelection]) {
        let canonical = MultiCameraRole.allCases
            .compactMap { role in selections.first(where: { $0.role == role }) }
            .first(where: { $0.identifier != nil && !$0.identifier!.isEmpty })
        self.init(
            identifier: canonical?.identifier,
            intensity: canonical?.intensity ?? 0
        )
    }

    /// Kept as a source-compatible view for older callers. Every role sees
    /// the same immutable take snapshot.
    public var selections: [MultiPhotoLUTSelection] {
        guard let identifier, !identifier.isEmpty else { return [] }
        return MultiCameraRole.allCases.map {
            MultiPhotoLUTSelection(role: $0, identifier: identifier, intensity: intensity)
        }
    }

    public func selection(for role: MultiCameraRole) -> MultiPhotoLUTSelection? {
        guard let identifier, !identifier.isEmpty else { return nil }
        return MultiPhotoLUTSelection(role: role, identifier: identifier, intensity: intensity)
    }

    public func identifier(for role: MultiCameraRole) -> String? {
        identifier
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let explicitIdentifier = try values.decodeIfPresent(String.self, forKey: .identifier)
        let explicitIntensity = try values.decodeIfPresent(Double.self, forKey: .intensity)
        let legacySelections = try values.decodeIfPresent(
            [MultiPhotoLUTSelection].self,
            forKey: .selections
        ) ?? []
        let legacySelection = MultiCameraRole.allCases
            .compactMap { role in legacySelections.first(where: { $0.role == role }) }
            .first(where: { $0.identifier != nil && !$0.identifier!.isEmpty })
        identifier = explicitIdentifier ?? legacySelection?.identifier
        intensity = min(max(explicitIntensity ?? legacySelection?.intensity ?? 0, 0), 1)
        version = try values.decodeIfPresent(String.self, forKey: .version)
        workingSpace = try values.decodeIfPresent(String.self, forKey: .workingSpace)
    }

    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encodeIfPresent(identifier, forKey: .identifier)
        try values.encode(intensity, forKey: .intensity)
        try values.encodeIfPresent(version, forKey: .version)
        try values.encodeIfPresent(workingSpace, forKey: .workingSpace)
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

public enum MultiPhotoCompositionFOV: String, Codable, CaseIterable, Hashable, Sendable {
    case ultraWide
    case wide
    case telephoto
    /// WIDEBIG1112: wide at native density in the middle, ultra-wide stretched around it.
    case wideExtended

    public var referenceRole: MultiCameraRole {
        switch self {
        case .ultraWide: .backUltraWide
        case .wide, .wideExtended: .backWide
        case .telephoto: .backTelephoto
        }
    }

    public var zoomFactor: Double {
        switch self {
        case .ultraWide, .wideExtended: 0.5
        case .wide: 1
        case .telephoto: 3
        }
    }
}

public struct MultiPhotoIntrinsicCalibration: Codable, Equatable, Sendable {
    public let focalLengthX: Double
    public let focalLengthY: Double
    public let principalPointX: Double
    public let principalPointY: Double
    public let distortionCoefficients: [Double]
    public let fieldOfViewDegrees: Double

    public init(
        focalLengthX: Double = 1,
        focalLengthY: Double = 1,
        principalPointX: Double = 0.5,
        principalPointY: Double = 0.5,
        distortionCoefficients: [Double] = [],
        fieldOfViewDegrees: Double = 0
    ) {
        self.focalLengthX = focalLengthX.isFinite && focalLengthX > 0 ? focalLengthX : 1
        self.focalLengthY = focalLengthY.isFinite && focalLengthY > 0 ? focalLengthY : 1
        self.principalPointX = principalPointX.isFinite ? principalPointX : 0.5
        self.principalPointY = principalPointY.isFinite ? principalPointY : 0.5
        self.distortionCoefficients = distortionCoefficients.filter(\.isFinite)
        self.fieldOfViewDegrees = fieldOfViewDegrees.isFinite && fieldOfViewDegrees >= 0
            ? fieldOfViewDegrees
            : 0
    }
}

public struct MultiPhotoExtrinsicTransform: Codable, Equatable, Sendable {
    public let matrix: [Double]

    public init(matrix: [Double] = [
        1, 0, 0, 0,
        0, 1, 0, 0,
        0, 0, 1, 0,
        0, 0, 0, 1
    ]) {
        self.matrix = matrix.count == 16 && matrix.allSatisfy(\.isFinite)
            ? matrix
            : [
                1, 0, 0, 0,
                0, 1, 0, 0,
                0, 0, 1, 0,
                0, 0, 0, 1
            ]
    }
}

public struct MultiPhotoLensCalibration: Codable, Equatable, Sendable {
    public let zoomFactor: Double
    public let scale: Double
    public let offsetX: Double
    public let offsetY: Double
    public let rotationDegrees: Double
    public let intrinsic: MultiPhotoIntrinsicCalibration
    public let extrinsicTransform: MultiPhotoExtrinsicTransform
    public let orientationDegrees: Double
    public let isMirrored: Bool

    private enum CodingKeys: String, CodingKey {
        case zoomFactor, scale, offsetX, offsetY, rotationDegrees
        case intrinsic, extrinsicTransform, orientationDegrees, isMirrored
    }

    public init(
        zoomFactor: Double,
        scale: Double = 1,
        offsetX: Double = 0,
        offsetY: Double = 0,
        rotationDegrees: Double = 0,
        intrinsic: MultiPhotoIntrinsicCalibration = .init(),
        extrinsicTransform: MultiPhotoExtrinsicTransform = .init(),
        orientationDegrees: Double = 0,
        isMirrored: Bool = false
    ) {
        self.zoomFactor = zoomFactor.isFinite && zoomFactor > 0 ? zoomFactor : 1
        self.scale = scale.isFinite && scale > 0 ? scale : 1
        self.offsetX = offsetX.isFinite ? offsetX : 0
        self.offsetY = offsetY.isFinite ? offsetY : 0
        self.rotationDegrees = rotationDegrees.isFinite ? rotationDegrees : 0
        self.intrinsic = intrinsic
        self.extrinsicTransform = extrinsicTransform
        self.orientationDegrees = orientationDegrees.isFinite ? orientationDegrees : 0
        self.isMirrored = isMirrored
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            zoomFactor: try values.decodeIfPresent(Double.self, forKey: .zoomFactor) ?? 1,
            scale: try values.decodeIfPresent(Double.self, forKey: .scale) ?? 1,
            offsetX: try values.decodeIfPresent(Double.self, forKey: .offsetX) ?? 0,
            offsetY: try values.decodeIfPresent(Double.self, forKey: .offsetY) ?? 0,
            rotationDegrees: try values.decodeIfPresent(Double.self, forKey: .rotationDegrees) ?? 0,
            intrinsic: try values.decodeIfPresent(
                MultiPhotoIntrinsicCalibration.self,
                forKey: .intrinsic
            ) ?? .init(),
            extrinsicTransform: try values.decodeIfPresent(
                MultiPhotoExtrinsicTransform.self,
                forKey: .extrinsicTransform
            ) ?? .init(),
            orientationDegrees: try values.decodeIfPresent(
                Double.self,
                forKey: .orientationDegrees
            ) ?? 0,
            isMirrored: try values.decodeIfPresent(Bool.self, forKey: .isMirrored) ?? false
        )
    }
}

public struct MultiPhotoCalibrationProfile: Codable, Equatable, Sendable {
    public let version: String
    public let modelIdentifier: String?
    public let lenses: [MultiCameraRole: MultiPhotoLensCalibration]
    /// DISTTABLE1112: lens distortion to remove before the wide + ultra-wide merge. `nil` (and absent
    /// from stored requests) when no lens has a table entry; kept apart from `lenses` so the
    /// three-lens renderers, which read `intrinsic.distortionCoefficients`, are not affected.
    public let lensDistortion: [ResolvedLensDistortion]?
    /// Why each lens did or did not get an entry, keyed by role.
    public let lensDistortionStatus: [String: String]?
    /// MERGEADJ1113: the user's own correction for the wide + ultra-wide merge. `nil` (and absent from
    /// stored requests) when nothing was adjusted.
    public let mergeAdjustment: MultiPhotoMergeAdjustment?
    /// DEVCAL1113: what this phone itself reported about its lenses (size ratio, centre offset) when the
    /// shot was taken. `nil` (and absent from stored requests) = the per-model table / field of view.
    public let deviceLens: MultiPhotoDeviceLensBase?

    public init(
        version: String,
        modelIdentifier: String? = nil,
        lenses: [MultiCameraRole: MultiPhotoLensCalibration],
        lensDistortion: [ResolvedLensDistortion]? = nil,
        lensDistortionStatus: [String: String]? = nil,
        mergeAdjustment: MultiPhotoMergeAdjustment? = nil,
        deviceLens: MultiPhotoDeviceLensBase? = nil
    ) {
        self.version = version
        self.modelIdentifier = modelIdentifier
        self.lenses = lenses
        self.lensDistortion = lensDistortion
        self.lensDistortionStatus = lensDistortionStatus
        self.mergeAdjustment = mergeAdjustment
        self.deviceLens = deviceLens
    }

    /// DEVCAL1113: `nil` leaves the profile as it was.
    public func withDeviceLens(_ deviceLens: MultiPhotoDeviceLensBase?) -> MultiPhotoCalibrationProfile {
        MultiPhotoCalibrationProfile(
            version: version, modelIdentifier: modelIdentifier, lenses: lenses,
            lensDistortion: lensDistortion, lensDistortionStatus: lensDistortionStatus,
            mergeAdjustment: mergeAdjustment, deviceLens: deviceLens
        )
    }

    /// DEVCAL1113: where the merge places the wide: the device's centre offset (only when its switch is
    /// on) plus the user's own. Without a device reading this is the user's adjustment.
    public var mergePlacementAdjustment: MultiPhotoMergeAdjustment {
        let adjustment = mergeAdjustment ?? .identity
        return deviceLens?.placement(adding: adjustment) ?? adjustment
    }

    /// MERGEADJ1113: an untouched adjustment is stored as `nil`, so such a profile encodes as before.
    public func withMergeAdjustment(_ adjustment: MultiPhotoMergeAdjustment?) -> MultiPhotoCalibrationProfile {
        MultiPhotoCalibrationProfile(
            version: version, modelIdentifier: modelIdentifier, lenses: lenses,
            lensDistortion: lensDistortion, lensDistortionStatus: lensDistortionStatus,
            mergeAdjustment: adjustment.flatMap { $0.isIdentity ? nil : $0 },
            deviceLens: deviceLens
        )
    }

    public func lensDistortion(for role: MultiCameraRole) -> ResolvedLensDistortion? {
        lensDistortion?.first { $0.role == role }
    }

    public func withLensDistortion(
        _ distortion: [ResolvedLensDistortion],
        status: [String: String]
    ) -> MultiPhotoCalibrationProfile {
        MultiPhotoCalibrationProfile(
            version: version, modelIdentifier: modelIdentifier, lenses: lenses,
            lensDistortion: distortion.isEmpty ? nil : distortion,
            lensDistortionStatus: status.isEmpty ? nil : status,
            mergeAdjustment: mergeAdjustment,
            deviceLens: deviceLens
        )
    }

    public func calibration(for role: MultiCameraRole) -> MultiPhotoLensCalibration? {
        lenses[role]
    }

    public static let baseline = MultiPhotoCalibrationProfile(
        version: "baseline-v1",
        lenses: [
            .backUltraWide: MultiPhotoLensCalibration(zoomFactor: 0.5),
            .backWide: MultiPhotoLensCalibration(zoomFactor: 1),
            .backTelephoto: MultiPhotoLensCalibration(zoomFactor: 3)
        ]
    )
}

public struct MultiPhotoCompositionRequest: Codable, Equatable, Sendable {
    public let targetFOV: MultiPhotoCompositionFOV
    public let outputDimensions: MultiPhotoDimensions?
    public let calibration: MultiPhotoCalibrationProfile

    public init(
        targetFOV: MultiPhotoCompositionFOV = .ultraWide,
        outputDimensions: MultiPhotoDimensions? = nil,
        calibration: MultiPhotoCalibrationProfile = .baseline
    ) {
        self.targetFOV = targetFOV
        self.outputDimensions = outputDimensions
        self.calibration = calibration
    }

    public var calibrationVersion: String { calibration.version }
}

public struct MultiPhotoCompositionAsset: Codable, Equatable, Sendable {
    public let id: String
    public let sourceAssetIDs: [String]
    public let targetFOV: MultiPhotoCompositionFOV
    public let referenceRole: MultiCameraRole
    public let calibrationVersion: String
    public let dimensions: MultiPhotoDimensions
    public let cropRect: MultiPhotoNormalizedRect
    public let registrationResidualPixels: Double
    public let confidence: Double
    public let byteCount: Int

    public init(
        id: String,
        sourceAssetIDs: [String],
        targetFOV: MultiPhotoCompositionFOV,
        referenceRole: MultiCameraRole,
        calibrationVersion: String,
        dimensions: MultiPhotoDimensions,
        cropRect: MultiPhotoNormalizedRect = .init(x: 0, y: 0, width: 1, height: 1),
        registrationResidualPixels: Double,
        confidence: Double,
        byteCount: Int
    ) {
        self.id = id
        self.sourceAssetIDs = sourceAssetIDs
        self.targetFOV = targetFOV
        self.referenceRole = referenceRole
        self.calibrationVersion = calibrationVersion
        self.dimensions = dimensions
        self.cropRect = cropRect
        self.registrationResidualPixels = registrationResidualPixels.isFinite
            ? max(0, registrationResidualPixels)
            : 0
        self.confidence = confidence.isFinite ? min(max(confidence, 0), 1) : 0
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

/// Serializable provenance for a multi-photo fusion derivative. This contract
/// intentionally contains no implementation-module types so manifests remain
/// independent of ImagePipeline.
public struct MultiPhotoFusionTransferProvenance: Codable, Equatable, Sendable {
    public let role: MultiCameraRole
    public let sourceAssetID: String?
    public let disposition: String
    public let confidence: Double
    public let transferWeight: Double
    public let sourceRegion: String
    public let rejectionReason: String?
    public let registrationOffsetX: Double
    public let registrationOffsetY: Double

    private enum CodingKeys: String, CodingKey {
        case role, sourceAssetID, disposition, confidence, transferWeight
        case sourceRegion, rejectionReason, registrationOffsetX, registrationOffsetY
    }

    public init(
        role: MultiCameraRole,
        sourceAssetID: String? = nil,
        disposition: String,
        confidence: Double,
        transferWeight: Double,
        sourceRegion: String,
        rejectionReason: String? = nil,
        registrationOffsetX: Double = 0,
        registrationOffsetY: Double = 0
    ) {
        self.role = role
        self.sourceAssetID = sourceAssetID
        self.disposition = disposition
        self.confidence = confidence.isFinite ? min(max(confidence, 0), 1) : 0
        self.transferWeight = transferWeight.isFinite ? min(max(transferWeight, 0), 0.78) : 0
        self.sourceRegion = sourceRegion
        self.rejectionReason = rejectionReason
        self.registrationOffsetX = registrationOffsetX.isFinite
            ? min(max(registrationOffsetX, -1), 1)
            : 0
        self.registrationOffsetY = registrationOffsetY.isFinite
            ? min(max(registrationOffsetY, -1), 1)
            : 0
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            role: try values.decode(MultiCameraRole.self, forKey: .role),
            sourceAssetID: try values.decodeIfPresent(String.self, forKey: .sourceAssetID),
            disposition: try values.decode(String.self, forKey: .disposition),
            confidence: try values.decodeIfPresent(Double.self, forKey: .confidence) ?? 0,
            transferWeight: try values.decodeIfPresent(Double.self, forKey: .transferWeight) ?? 0,
            sourceRegion: try values.decodeIfPresent(String.self, forKey: .sourceRegion) ?? "unknown",
            rejectionReason: try values.decodeIfPresent(String.self, forKey: .rejectionReason),
            registrationOffsetX: try values.decodeIfPresent(Double.self, forKey: .registrationOffsetX) ?? 0,
            registrationOffsetY: try values.decodeIfPresent(Double.self, forKey: .registrationOffsetY) ?? 0
        )
    }
}

/// Optional, legacy-compatible manifest record for a non-destructive rear
/// ultra-wide detail fusion. `nil` means the take predates this contract or no
/// fusion attempt was made.
public struct MultiPhotoFusionProvenance: Codable, Equatable, Sendable {
    public let algorithmVersion: String
    public let appliedOutcome: String
    public let fallbackReason: String?
    public let targetFOV: MultiPhotoCompositionFOV
    public let referenceRole: MultiCameraRole
    public let sourceAssetIDs: [String]
    public let transferredRoles: [MultiCameraRole]
    public let rejectedRoles: [MultiCameraRole]
    public let unsupportedRoles: [MultiCameraRole]
    public let transfers: [MultiPhotoFusionTransferProvenance]
    public let calibrationVersion: String?
    public let referenceDimensions: MultiPhotoDimensions?
    public let outputDimensions: MultiPhotoDimensions?
    public let outputScale: Double
    public let originalAssetsPreserved: Bool
    public let generatedPixelRatio: Double
    public let sourceMaskPolicy: String

    public init(
        algorithmVersion: String,
        appliedOutcome: String,
        fallbackReason: String? = nil,
        targetFOV: MultiPhotoCompositionFOV,
        referenceRole: MultiCameraRole,
        sourceAssetIDs: [String],
        transferredRoles: [MultiCameraRole],
        rejectedRoles: [MultiCameraRole],
        unsupportedRoles: [MultiCameraRole] = [],
        transfers: [MultiPhotoFusionTransferProvenance],
        calibrationVersion: String? = nil,
        referenceDimensions: MultiPhotoDimensions? = nil,
        outputDimensions: MultiPhotoDimensions? = nil,
        outputScale: Double = 1,
        originalAssetsPreserved: Bool,
        generatedPixelRatio: Double = 0,
        sourceMaskPolicy: String
    ) {
        self.algorithmVersion = algorithmVersion
        self.appliedOutcome = appliedOutcome
        self.fallbackReason = fallbackReason
        self.targetFOV = targetFOV
        self.referenceRole = referenceRole
        self.sourceAssetIDs = sourceAssetIDs
        self.transferredRoles = transferredRoles
        self.rejectedRoles = rejectedRoles
        self.unsupportedRoles = unsupportedRoles
        self.transfers = transfers
        self.calibrationVersion = calibrationVersion
        self.referenceDimensions = referenceDimensions
        self.outputDimensions = outputDimensions
        self.outputScale = outputScale.isFinite ? min(max(outputScale, 0.1), 1) : 1
        self.originalAssetsPreserved = originalAssetsPreserved
        self.generatedPixelRatio = generatedPixelRatio.isFinite
            ? min(max(generatedPixelRatio, 0), 1)
            : 0
        self.sourceMaskPolicy = sourceMaskPolicy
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
    public let compositionAssets: [MultiPhotoCompositionAsset]?
    public let errors: [MultiPhotoManifestError]
    public let fusionProvenance: MultiPhotoFusionProvenance?

    private enum CodingKeys: String, CodingKey {
        case takeID, plan, commonStart, phaseTimings, assets, lutConfiguration
        case derivedAssets, compositionAssets, errors, fusionProvenance
    }

    public init(
        takeID: String,
        plan: MultiPhotoCapturePlan,
        commonStart: CaptureClock,
        phaseTimings: [MultiPhotoPhaseTiming] = [],
        assets: [MultiPhotoAsset] = [],
        lutConfiguration: MultiPhotoLUTConfiguration = .init(),
        derivedAssets: [MultiPhotoDerivedAsset] = [],
        compositionAssets: [MultiPhotoCompositionAsset]? = nil,
        errors: [MultiPhotoManifestError] = [],
        fusionProvenance: MultiPhotoFusionProvenance? = nil
    ) {
        self.takeID = takeID
        self.plan = plan
        self.commonStart = commonStart
        self.phaseTimings = phaseTimings
        self.assets = assets
        self.lutConfiguration = lutConfiguration
        self.derivedAssets = derivedAssets
        self.compositionAssets = compositionAssets
        self.errors = errors
        self.fusionProvenance = fusionProvenance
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
        compositionAssets = try values.decodeIfPresent([MultiPhotoCompositionAsset].self, forKey: .compositionAssets)
        errors = try values.decodeIfPresent([MultiPhotoManifestError].self, forKey: .errors) ?? []
        fusionProvenance = try values.decodeIfPresent(
            MultiPhotoFusionProvenance.self,
            forKey: .fusionProvenance
        )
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
        case [3]: return .threeSimultaneous
        case [2, 1]: return .twoPlusOne
        case [3, 1]: return .threePlusOne
        case [2, 2]: return .twoPlusTwo
        case [2, 1, 1]: return .twoPlusOnePlusOne
        case [1, 1, 1], [1, 1, 1, 1]: return .sequential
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
