import CameraContracts
import Foundation

public struct FocusStackPlan: Codable, Equatable, Sendable {
    public let frameCount: Int
    public let focusOffsets: [Float]
    public let maximumDuration: TimeInterval
    public let requiresStableScene: Bool
    public let usesNativeSingleFrame: Bool

    public static let nativeSingleFrame = FocusStackPlan(
        frameCount: 1,
        focusOffsets: [0],
        maximumDuration: 0,
        requiresStableScene: false,
        usesNativeSingleFrame: true
    )

    public init(
        frameCount: Int,
        focusOffsets: [Float],
        maximumDuration: TimeInterval,
        requiresStableScene: Bool,
        usesNativeSingleFrame: Bool = false
    ) {
        let allowedCount: Int
        switch frameCount {
        case 3, 5, 7: allowedCount = frameCount
        default: allowedCount = 1
        }
        self.frameCount = allowedCount
        self.focusOffsets = allowedCount == 1 ? [0] : Array(focusOffsets.prefix(allowedCount))
        self.maximumDuration = max(0, maximumDuration)
        self.requiresStableScene = requiresStableScene
        self.usesNativeSingleFrame = usesNativeSingleFrame || allowedCount == 1
    }
}

public enum AdaptiveFocusStackPlanner {
    public static func plan(
        nearSubject: Bool,
        stackingRequested: Bool = false,
        lowLight: Bool = false,
        motionScore: Double = 0,
        focusConfidence: Double = 1,
        thermalState: ProcessInfo.ThermalState = .nominal
    ) -> FocusStackPlan {
        let motion = min(max(motionScore, 0), 1)
        let confidence = min(max(focusConfidence, 0), 1)
        // PHAPQ01010: automatic macro focus does not authorize a focus bracket.
        // Ordinary Photo must issue one shutter request, even on Ultra Wide.
        guard stackingRequested, nearSubject, motion < 0.35, thermalState != .critical else {
            return .nativeSingleFrame
        }

        let count: Int
        if lowLight && confidence < 0.35 {
            count = 7
        } else if confidence < 0.65 {
            count = 5
        } else {
            count = 3
        }
        let span: Float = count == 7 ? 0.12 : count == 5 ? 0.10 : 0.08
        let step = span / Float(max(count - 1, 1))
        let offsets = (0..<count).map { Float($0) * step - span / 2 }
        return FocusStackPlan(
            frameCount: count,
            focusOffsets: offsets,
            maximumDuration: count == 7 ? 0.35 : count == 5 ? 0.29 : 0.24,
            requiresStableScene: true
        )
    }
}

public enum FocusStackCapturePolicy {
    public struct CameraCapabilities: Equatable, Sendable {
        public let supportsLockedFocus: Bool
        public let supportsCustomLensPosition: Bool

        public init(supportsLockedFocus: Bool, supportsCustomLensPosition: Bool) {
            self.supportsLockedFocus = supportsLockedFocus
            self.supportsCustomLensPosition = supportsCustomLensPosition
        }
    }

    public static func shouldExecute(
        mode: CameraMode,
        usesRawPhotoCodec: Bool,
        livePhotoEnabled: Bool,
        flashModeIsOff: Bool,
        plan: FocusStackPlan,
        readCameraCapabilities: () -> CameraCapabilities?
    ) -> Bool {
        guard mode == .photo,
              !usesRawPhotoCodec,
              !livePhotoEnabled,
              flashModeIsOff,
              plan.frameCount > 1,
              !plan.usesNativeSingleFrame,
              let capabilities = readCameraCapabilities() else { return false }
        return capabilities.supportsLockedFocus && capabilities.supportsCustomLensPosition
    }
}
