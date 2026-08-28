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
}

@Test func rollingMultiPhotoPreviewNeverInventsUnsupportedThreeRoleWindow() {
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

    #expect(plan.isRollingOverlap)
    #expect((plan.rollingWindows ?? []).map(\.roles) == supported)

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
