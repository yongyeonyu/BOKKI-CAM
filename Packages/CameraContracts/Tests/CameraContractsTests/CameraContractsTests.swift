import Foundation
import Testing
@testable import CameraContracts

@Test func cameraModeContractsRoundTrip() throws {
    let value = CameraMode.dualCapture
    let data = try JSONEncoder().encode(value)
    #expect(try JSONDecoder().decode(CameraMode.self, from: data) == value)
}

@Test func rollingMultiPhotoPreviewUsesCapabilityQualifiedWindowsInCanonicalOrder() {
    let roles = MultiCameraRole.allCases
    let devices = roles.map { MultiCameraDevice(id: $0.rawValue, role: $0) }
    let windows: [[MultiCameraRole]] = [
        [.backUltraWide, .backWide, .backTelephoto],
        [.backWide, .backTelephoto, .front],
        [.backTelephoto, .front, .backUltraWide],
        [.front, .backUltraWide, .backWide]
    ]
    let capability = MultiPhotoCaptureCapability(
        devices: devices,
        supportedSets: windows.map {
            MultiPhotoSupportedDeviceSet(deviceIDs: $0.map(\.rawValue))
        }
    )

    let plan = MultiPhotoPreviewPlanner(capability: capability)
        .plan(for: roles, policy: .rollingOverlap)
    let rollingWindows = plan.rollingWindows ?? []

    #expect(plan.isRollingOverlap)
    #expect(plan.liveRoles == windows[0])
    #expect(rollingWindows.map(\.roles) == windows)
    #expect(rollingWindows.map(\.preservedRoles) == [
        [.backUltraWide, .backWide],
        [.backWide, .backTelephoto],
        [.backTelephoto, .front],
        [.front, .backUltraWide]
    ])
    #expect(rollingWindows.allSatisfy { $0.exitingRoles.count == 1 })
    #expect(rollingWindows.allSatisfy { $0.enteringRoles.count == 1 })

    for index in 0..<1_000 {
        let current = rollingWindows[index % rollingWindows.count]
        let next = rollingWindows[(index + 1) % rollingWindows.count]
        #expect(Set(current.roles).intersection(next.roles).count == 2)
        #expect(next.preservedRoles.count == 2)
        #expect(next.exitingRoles.count == 1)
        #expect(next.enteringRoles.count == 1)
    }
}

@Test func rollingMultiPhotoPreviewRequiresEveryCanonicalWindow() {
    let roles = MultiCameraRole.allCases
    let devices = roles.map { MultiCameraDevice(id: $0.rawValue, role: $0) }
    let supported: [[MultiCameraRole]] = [
        [.backUltraWide, .backWide, .backTelephoto],
        [.backWide, .backTelephoto, .front]
    ]
    let capability = MultiPhotoCaptureCapability(
        devices: devices,
        supportedSets: supported.map {
            MultiPhotoSupportedDeviceSet(deviceIDs: $0.map(\.rawValue))
        }
    )

    let plan = MultiPhotoPreviewPlanner(capability: capability)
        .plan(for: roles, policy: .rollingOverlap)

    #expect(plan.isRearPinned)
    #expect(!plan.isRollingOverlap)
    #expect(plan.rollingWindows == nil)

    let rearOnlyCapability = MultiPhotoCaptureCapability(
        devices: devices,
        supportedSets: [
            MultiPhotoSupportedDeviceSet(
                deviceIDs: [
                    MultiCameraRole.backUltraWide.rawValue,
                    MultiCameraRole.backWide.rawValue,
                    MultiCameraRole.backTelephoto.rawValue
                ]
            ),
            MultiPhotoSupportedDeviceSet(deviceIDs: [MultiCameraRole.front.rawValue])
        ]
    )
    let fallback = MultiPhotoPreviewPlanner(capability: rearOnlyCapability)
        .plan(for: roles, policy: .rollingOverlap)
    #expect(fallback.isRearPinned)
    #expect(!fallback.isRollingOverlap)
}

@Test func rollingMultiPhotoCadenceDegradesQuicklyAndRecoversWithHysteresis() {
    var cadence = MultiPhotoPreviewCadenceController(
        failuresBeforeDegrading: 2,
        stableTransitionsBeforeRecovering: 3
    )

    cadence.recordFailure()
    #expect(cadence.tier == .milliseconds250)
    cadence.recordFailure()
    #expect(cadence.tier == .milliseconds500)
    cadence.recordFailure()
    cadence.recordFailure()
    #expect(cadence.tier == .milliseconds1000)
    cadence.recordFailure()
    cadence.recordFailure()
    #expect(cadence.tier == .rearPinnedFrontRefresh)

    for _ in 0..<3 { cadence.recordStableTransition() }
    #expect(cadence.tier == .milliseconds1000)
    for _ in 0..<3 { cadence.recordStableTransition() }
    #expect(cadence.tier == .milliseconds500)
    for _ in 0..<3 { cadence.recordStableTransition() }
    #expect(cadence.tier == .milliseconds250)
}

@Test func rollingLatencyEstimatorKeepsMonotonicDeadlinesAndUsesEWMAAndP95Lead() {
    var estimator = MultiPhotoPreviewLatencyEstimator(capacity: 8, ewmaWeight: 0.5)
    for latency in [40.0, 50, 60, 70, 80, 90, 100, 180] {
        estimator.record(milliseconds: latency)
    }

    #expect(estimator.sampleCount == 8)
    #expect(estimator.p50Milliseconds == 70)
    #expect(estimator.p95Milliseconds == 180)
    let firstDeadline = estimator.nextPhaseDeadlineUptime(
        previousDeadlineUptime: nil,
        nowUptime: 1_000_000_000,
        dwellMilliseconds: 250
    )
    #expect(firstDeadline == 1_250_000_000)
    #expect(estimator.transitionStartUptime(
        phaseDeadlineUptime: firstDeadline,
        dwellMilliseconds: 250
    ) == 1_070_000_000)

    let recoveredDeadline = estimator.nextPhaseDeadlineUptime(
        previousDeadlineUptime: firstDeadline,
        nowUptime: 1_810_000_000,
        dwellMilliseconds: 250
    )
    #expect(recoveredDeadline == 2_000_000_000)
}

@Test func persistentSurfaceSwapRejectsRepeatedRegressedAndPreviousGenerationFrames() {
    var gates = Dictionary(
        uniqueKeysWithValues: MultiCameraRole.allCases.map {
            ($0, MultiPhotoPreviewFrameSwapGate())
        }
    )
    var pts: Int64 = 1_000_000_000
    for index in 0..<1_000 {
        let role = MultiCameraRole.allCases[index % MultiCameraRole.allCases.count]
        pts += 33_333_333
        let generation = UInt64(index / MultiCameraRole.allCases.count + 1)
        #expect(gates[role]?.commit(MultiPhotoPreviewFrameIdentity(
            generation: generation,
            presentationTimestampNanoseconds: pts
        )) == .accept)
    }

    let role = MultiCameraRole.backWide
    let displayed = gates[role]!.displayed!
    #expect(gates[role]?.commit(displayed) == .repeatedFrame)
    #expect(gates[role]?.commit(MultiPhotoPreviewFrameIdentity(
        generation: displayed.generation,
        presentationTimestampNanoseconds: displayed.presentationTimestampNanoseconds - 1
    )) == .presentationTimestampRegressed)
    #expect(gates[role]?.commit(MultiPhotoPreviewFrameIdentity(
        generation: displayed.generation - 1,
        presentationTimestampNanoseconds: displayed.presentationTimestampNanoseconds + 1
    )) == .previousGeneration)
}

@Test func preservedRolePTSContinuityUsesAppliedFrameDurationForTwoFrameLimit() {
    let frameDuration = 33_333_333
    var tracker = MultiPhotoPTSContinuityTracker(
        baselinePresentationTimestampNanoseconds: 1_000_000_000,
        appliedFrameDurationNanoseconds: Int64(frameDuration)
    )
    for index in 1...1_000 {
        tracker.record(
            presentationTimestampNanoseconds: 1_000_000_000 + Int64(index * frameDuration)
        )
    }
    #expect(tracker.advancingFrameCount == 1_000)
    #expect(abs(tracker.maximumGapFrames - 1) < 0.0001)
    #expect(tracker.isWithinTwoFrameLimit)

    tracker.record(
        presentationTimestampNanoseconds: tracker.lastPresentationTimestampNanoseconds
            + Int64(frameDuration * 3)
    )
    #expect(tracker.maximumGapFrames > 2)
    #expect(!tracker.isWithinTwoFrameLimit)
}

@Test func focusPointMapperHandlesRotationAndFrontMirroring() {
    let point = CGPoint(x: 0.2, y: 0.7)
    let unrotated = MultiPhotoFocusPointMapper.devicePoint(
        fromDisplayPoint: point,
        videoRotationDegrees: 0,
        isMirrored: false
    )
    #expect(abs(unrotated.x - 0.2) < 0.0001)
    #expect(abs(unrotated.y - 0.7) < 0.0001)
    let portrait = MultiPhotoFocusPointMapper.devicePoint(
        fromDisplayPoint: point,
        videoRotationDegrees: 90,
        isMirrored: false
    )
    #expect(abs(portrait.x - 0.7) < 0.0001)
    #expect(abs(portrait.y - 0.8) < 0.0001)
    let mirrored = MultiPhotoFocusPointMapper.devicePoint(
        fromDisplayPoint: point,
        videoRotationDegrees: 90,
        isMirrored: true
    )
    #expect(abs(mirrored.x - 0.7) < 0.0001)
    #expect(abs(mirrored.y - 0.2) < 0.0001)
    let landscape = MultiPhotoFocusPointMapper.devicePoint(
        fromDisplayPoint: point,
        videoRotationDegrees: 270,
        isMirrored: false
    )
    #expect(abs(landscape.x - 0.3) < 0.0001)
    #expect(abs(landscape.y - 0.2) < 0.0001)
}

@Test func focusPointMapperKeepsFiftyPointsPerRoleInBoundsAcrossEveryRotation() {
    let rotations = [0.0, 90, 180, 270]
    for role in MultiCameraRole.allCases {
        for index in 0..<50 {
            let point = CGPoint(
                x: (Double(index % 10) + 0.5) / 10,
                y: (Double(index / 10) + 0.5) / 5
            )
            for rotation in rotations {
                let mapped = MultiPhotoFocusPointMapper.devicePoint(
                    fromDisplayPoint: point,
                    videoRotationDegrees: rotation,
                    isMirrored: role == .front
                )
                #expect((0...1).contains(mapped.x))
                #expect((0...1).contains(mapped.y))

                let x = role == .front ? 1 - point.x : point.x
                let expected: CGPoint = switch Int(rotation) {
                case 90: CGPoint(x: point.y, y: 1 - x)
                case 180: CGPoint(x: 1 - x, y: 1 - point.y)
                case 270: CGPoint(x: 1 - point.y, y: x)
                default: CGPoint(x: x, y: point.y)
                }
                #expect(abs(mapped.x - expected.x) < 0.0001)
                #expect(abs(mapped.y - expected.y) < 0.0001)
            }
        }
    }
}

@Test func lockedRoleRemainsInEveryEligibleRollingWindow() {
    let roles = MultiCameraRole.allCases
    let devices = roles.map { MultiCameraDevice(id: $0.rawValue, role: $0) }
    let windows: [[MultiCameraRole]] = [
        [.backUltraWide, .backWide, .backTelephoto],
        [.backWide, .backTelephoto, .front],
        [.backTelephoto, .front, .backUltraWide],
        [.front, .backUltraWide, .backWide]
    ]
    let plan = MultiPhotoPreviewPlanner(capability: MultiPhotoCaptureCapability(
        devices: devices,
        supportedSets: windows.map {
            MultiPhotoSupportedDeviceSet(deviceIDs: $0.map(\.rawValue))
        }
    )).plan(for: roles, policy: .rollingOverlap)

    let pinned = plan.rollingWindows(pinning: .backWide)
    #expect(pinned.count == 3)
    #expect(pinned.allSatisfy { $0.roles.contains(.backWide) })
    for index in pinned.indices {
        let current = Set(pinned[index].roles)
        let next = Set(pinned[(index + 1) % pinned.count].roles)
        #expect(current.intersection(next).count == 2)
    }
}

@Test func capturePlannerNeverAddsAnUnselectedRoleForAnyOneToFourRoleCombination() {
    let roles = MultiCameraRole.allCases
    let devices = roles.map { MultiCameraDevice(id: $0.rawValue, role: $0) }
    let sustainableSets = (1..<(1 << roles.count)).compactMap { mask -> MultiPhotoSupportedDeviceSet? in
        let selected = roles.enumerated().compactMap { index, role in
            mask & (1 << index) == 0 ? nil : role
        }
        guard selected.count <= 3 else { return nil }
        return MultiPhotoSupportedDeviceSet(deviceIDs: selected.map(\.rawValue))
    }
    let planner = AdaptiveMultiPhotoCapturePlanner(capability: MultiPhotoCaptureCapability(
        devices: devices,
        supportedSets: sustainableSets
    ))

    for mask in 1..<(1 << roles.count) {
        let requested = roles.enumerated().compactMap { index, role in
            mask & (1 << index) == 0 ? nil : role
        }
        let plan = planner.plan(for: requested)
        let plannedRoles = plan.phases.flatMap(\.roles)

        #expect(Set(plannedRoles) == Set(requested))
        #expect(plannedRoles.count == requested.count)
        #expect(plannedRoles.allSatisfy { requested.contains($0) })
        if requested.count == 4 {
            #expect(plan.strategy == .threePlusOne)
        }
    }
}

@Test func rollingRuntimePlanSeparatesLiveCachedAndRefreshingFeeds() {
    let roles = MultiCameraRole.allCases
    let feeds = roles.map {
        MultiPhotoPreviewFeed(role: $0, deviceID: $0.rawValue, mode: .rotating)
    }
    let plan = MultiPhotoPreviewPlan(
        requestedRoles: roles,
        feeds: feeds,
        isExactAllLive: true,
        policy: .rollingOverlap
    )

    let runtime = plan.runtimePlan(
        activeRoles: [.backWide, .backTelephoto, .front],
        refreshingRole: .front
    )

    #expect(runtime.liveRoles == [.backWide, .backTelephoto])
    #expect(runtime.refreshingRoles == [.front])
    #expect(runtime.cachedRoles == [.backUltraWide])
    #expect(!runtime.isExactAllLive)
}
