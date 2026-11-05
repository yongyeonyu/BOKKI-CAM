import Foundation

/// MCBP1029: whether a native video frame the writer rejected fails the whole take.
///
/// RVWAP1015A fails a take on any rejected frame so a movie never carries a frozen or absent
/// video interval next to running audio. On iPhone 11 Pro with both sensors at 4K30 plus the
/// realtime PiP, the encoder briefly reports `input_not_ready` a few frames into every take
/// (one frame, 33 ms), and that rule threw away every Multi Camera recording. A rejection
/// that only costs one frame-gap is a dropped frame, not a frozen interval: it is tolerated
/// when the gap since the last accepted frame on that side stays within
/// `backPressureGapLimitSeconds` (0.5 s), or while the segment is still inside `startupGraceSeconds`
/// (iPhone 11 Pro at dual 4K30 rejects a burst of about 15 frames, with gaps up to 267 ms,
/// during the first second of every take). Anything longer after that still fails the take.
public enum DualCaptureVideoAppendRejectionPolicy {
    /// MCBP1029C: 0.25 s failed one iPhone 11 Pro 4K+4K take in ten on a 267 ms mid-take
    /// stall; the user chose to keep such takes (a half-second hitch over a lost recording).
    public static let backPressureGapLimitSeconds = 0.5
    public static let startupGraceSeconds = 1.5

    /// LITE1103: any encoder back-pressure keeps the take. A writer or conversion failure still ends it.
    public static func keepsTake(reason: String) -> Bool { reason == "input_not_ready" }

    public static func tolerates(
        reason: String,
        gapSinceLastAcceptedSeconds: Double?,
        secondsSinceSegmentStart: Double?
    ) -> Bool {
        guard reason == "input_not_ready" else { return false }
        if let gap = gapSinceLastAcceptedSeconds, gap.isFinite, gap >= 0, gap <= backPressureGapLimitSeconds {
            return true
        }
        if let sinceStart = secondsSinceSegmentStart, sinceStart.isFinite, sinceStart >= 0,
           sinceStart <= startupGraceSeconds {
            return true
        }
        return false
    }
}
