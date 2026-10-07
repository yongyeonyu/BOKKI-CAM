// RFC0051006: Decide stage requirements without queue, renderer or Photos state.
public enum DeferredCaptureStagePlan {
    public static func priorityRetimeRequired(slowMotion: Bool, timeLapse: Bool) -> Bool {
        slowMotion && !timeLapse
    }

    public static func independentPriorityOutputsAreComplete(vertical: Bool, horizontal: Bool) -> Bool {
        vertical && horizontal
    }

    public static func idleCompositionRequired(
        hasPiP: Bool,
        hasHUD: Bool,
        hasAudioPlan: Bool,
        hasDualAspectPlan: Bool,
        hasIndependentDualAspect: Bool,
        independentPriorityOutputsAreComplete: Bool
    ) -> Bool {
        hasPiP
            || hasHUD
            || hasAudioPlan
            || hasDualAspectPlan
            || (hasIndependentDualAspect && !independentPriorityOutputsAreComplete)
    }
}
