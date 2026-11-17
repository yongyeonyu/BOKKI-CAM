import Foundation

/// HZSYNC1117 (user, 11/17: "the horizon must be exact for the moment each frame was taken, even when the
/// phone is swung hard"): a video frame's presentation time is when its exposure starts. The picture in
/// the middle of the frame is taken half an exposure later, and with a rolling shutter the middle row is
/// read half a readout later still. At 200°/s a 20 ms mistake is a 4° tilt, so the roll is read at that
/// moment rather than at the presentation time.
public enum HorizonLockCaptureTiming {
    /// Rolling-shutter readout is not reported per frame. It is estimated as half the frame interval and
    /// never more than this, which brackets the readout of the iPhone sensors this app supports.
    public static let maximumReadoutSeconds = 0.012
    public static let readoutFractionOfFrameInterval = 0.5
    /// Used when the frame interval is not known yet (the first frame of a stream).
    public static let fallbackFrameIntervalSeconds = 1.0 / 30.0
    /// How far past the newest motion sample the roll may be continued. Two 120 Hz sample intervals.
    public static let forwardExtrapolationSeconds = 0.02

    /// Seconds from the presentation time to the middle row's mid-exposure. With a `measuredBaseOffsetSeconds`
    /// (from `HorizonLockSyncEstimator`) the constant part is the measurement instead of the readout estimate.
    public static func centerCaptureOffsetSeconds(
        exposureSeconds: Double?,
        frameIntervalSeconds: Double?,
        measuredBaseOffsetSeconds: Double? = nil
    ) -> Double {
        let interval = frameIntervalSeconds.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
            ?? fallbackFrameIntervalSeconds
        // An exposure can never outlast the frame interval; a missing or broken value counts as zero.
        let exposure = exposureSeconds.flatMap { $0.isFinite && $0 > 0 ? min($0, interval) : nil } ?? 0
        if let measured = measuredBaseOffsetSeconds, measured.isFinite,
           HorizonLockSyncEstimator.searchRangeSeconds.contains(measured) {
            return measured + exposure / 2
        }
        return estimatedBaseOffsetSeconds(frameIntervalSeconds: interval) + exposure / 2
    }

    /// The constant part before anything is measured: half the estimated rolling-shutter readout.
    public static func estimatedBaseOffsetSeconds(frameIntervalSeconds: Double?) -> Double {
        let interval = frameIntervalSeconds.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
            ?? fallbackFrameIntervalSeconds
        return min(maximumReadoutSeconds, interval * readoutFractionOfFrameInterval) / 2
    }
}
