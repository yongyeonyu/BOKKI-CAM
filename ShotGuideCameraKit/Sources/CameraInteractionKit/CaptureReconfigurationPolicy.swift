import CameraContracts

// MODBEN1002: presentation and physical session family are different for a
// shared-sensor Dual Aspect. Reuse only the session proven by its signature.
public enum CaptureReconfigurationPolicy {
    public static func canReconfigure(
        from source: CaptureGraphSignature,
        to target: CaptureGraphSignature,
        activePresentation: CaptureGraphFamily?,
        isLifecycleActive: Bool,
        hasActiveSession: Bool,
        isStarting: Bool
    ) -> Bool {
        guard isLifecycleActive, hasActiveSession, !isStarting,
              source.canReconfigureInPlace(to: target) else { return false }
        switch source.family {
        case .single:
            return activePresentation == .single || activePresentation == .dualAspect
        case .multiCam:
            return activePresentation == .multiCam
        case .dualAspect, .multiPhoto:
            return false
        }
    }
}
