import CameraContracts
import MultiCameraRecordingPolicy

public typealias DualCaptureCameraSide = CameraContracts.DualCaptureCameraSide
public typealias DualCaptureAudioRole = CameraContracts.DualCaptureAudioRole
public typealias DualCaptureAudioRouteDescriptor = CameraContracts.DualCaptureAudioRouteDescriptor
public typealias DualCaptureStorageBudget = MultiCameraRecordingPolicy.DualCaptureStorageBudget
public typealias DualCaptureStoragePressureState = MultiCameraRecordingPolicy.DualCaptureStoragePressureState
public typealias DualCaptureStorageAdaptationAction = MultiCameraRecordingPolicy.DualCaptureStorageAdaptationAction
public typealias DualCaptureStoragePressureTransition = MultiCameraRecordingPolicy.DualCaptureStoragePressureTransition
public typealias DualCaptureStoragePressureController = MultiCameraRecordingPolicy.DualCaptureStoragePressureController
public typealias DualCaptureVideoDimensions = MultiCameraRecordingPolicy.DualCaptureVideoDimensions
public typealias DualCaptureCodecFamily = MultiCameraRecordingPolicy.DualCaptureCodecFamily
public typealias DualCaptureBitratePlan = MultiCameraRecordingPolicy.DualCaptureBitratePlan
public typealias DualCaptureSegmentProfile = MultiCameraRecordingPolicy.DualCaptureSegmentProfile
public typealias DualCaptureSegmentProfilePlanner = MultiCameraRecordingPolicy.DualCaptureSegmentProfilePlanner
public typealias DualCaptureBitratePlanner = MultiCameraRecordingPolicy.DualCaptureBitratePlanner

public struct DualCaptureAudioStoragePlan: Equatable, Sendable {
    public let routeIDs: [String]
    public let assignedRouteIDs: [String]
    public let unusedRouteIDs: [String]
    public let finalMixRouteIDs: [String]
    public let stagingWAVRouteIDs: [String]
    public let exportedWAVRouteIDs: [String]

    public static func make(
        routeIDs: [String],
        assignedRouteIDs: [String],
        savePerRouteWAV: Bool
    ) -> DualCaptureAudioStoragePlan {
        let routes = unique(routeIDs)
        let routeSet = Set(routes)
        let assigned = unique(assignedRouteIDs).filter(routeSet.contains)
        let assignedSet = Set(assigned)
        let unused = routes.filter { !assignedSet.contains($0) }
        return DualCaptureAudioStoragePlan(
            routeIDs: routes,
            assignedRouteIDs: assigned,
            unusedRouteIDs: unused,
            finalMixRouteIDs: routes,
            stagingWAVRouteIDs: savePerRouteWAV ? routes : unused,
            exportedWAVRouteIDs: savePerRouteWAV ? routes : []
        )
    }

    private init(
        routeIDs: [String],
        assignedRouteIDs: [String],
        unusedRouteIDs: [String],
        finalMixRouteIDs: [String],
        stagingWAVRouteIDs: [String],
        exportedWAVRouteIDs: [String]
    ) {
        self.routeIDs = routeIDs
        self.assignedRouteIDs = assignedRouteIDs
        self.unusedRouteIDs = unusedRouteIDs
        self.finalMixRouteIDs = finalMixRouteIDs
        self.stagingWAVRouteIDs = stagingWAVRouteIDs
        self.exportedWAVRouteIDs = exportedWAVRouteIDs
    }

    private static func unique(_ values: [String]) -> [String] {
        var seen = Set<String>()
        return values.filter { !$0.isEmpty && seen.insert($0).inserted }
    }
}
