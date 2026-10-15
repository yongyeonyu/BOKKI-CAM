import Foundation

/// LUTFST1011: additive new-capture intent; nil keeps legacy publication semantics.
public enum CaptureLUTPublicationPolicy {
    // RVWAP1015A: graded sensor images are local composition inputs when the
    // capture explicitly requests only the final composition in Photos.
    public static func publishesDerivativesAsFinalOutputs(
        publishesOriginalsToPhotos: Bool, hasComposition: Bool
    ) -> Bool {
        publishesOriginalsToPhotos || !hasComposition
    }

    public static func originalPublicationIntent(
        hasNonIdentityLUT: Bool, intensity: Double, regionalHasEffect: Bool
    ) -> Bool? {
        let appliesFullFrameEffect = hasNonIdentityLUT && intensity.isFinite && intensity > 0
        return appliesFullFrameEffect || regionalHasEffect ? false : nil
    }
}
