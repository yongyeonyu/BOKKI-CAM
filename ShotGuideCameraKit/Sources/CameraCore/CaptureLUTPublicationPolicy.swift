import CameraContracts
import Foundation

/// LUTFST1011: additive new-capture intent; nil keeps legacy publication semantics.
public enum CaptureLUTPublicationPolicy {
    public static func originalPublicationIntent(
        hasNonIdentityLUT: Bool, intensity: Double, regionalHasEffect: Bool, storagePolicy: CaptureOutputStoragePolicy
    ) -> Bool? {
        let appliesFullFrameEffect = hasNonIdentityLUT && intensity.isFinite && intensity > 0
        guard appliesFullFrameEffect || regionalHasEffect else { return nil }
        // OUTDEF1102 (user, every mode): the original has no LUT and no leveling (hardware stabilization
        // such as Action is part of it). Original + Processed saves both; Processed saves the processed files.
        return storagePolicy == .originalAndProcessed
    }
}
