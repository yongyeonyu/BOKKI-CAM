// MPFAST1005: the processing callback is not shutter time. Missing native
// timestamps cannot establish simultaneous exposure using a shared fallback.
public enum MultiPhotoCaptureTimingPolicy {
    public static func unavailableReason(
        plannedSimultaneous: Bool,
        nativeCaptureTimestamps: [Int64?]
    ) -> String? {
        guard plannedSimultaneous else { return nil }
        let timestamps = nativeCaptureTimestamps.compactMap { $0 }
        guard !timestamps.isEmpty,
              timestamps.count == nativeCaptureTimestamps.count,
              timestamps.allSatisfy({ $0 >= 0 }) else {
            return "native_capture_timestamp_unavailable"
        }
        let spread = timestamps.max()!.subtractingReportingOverflow(timestamps.min()!)
        return spread.overflow || spread.partialValue > 50_000_000
            ? "measured_pts_delta_exceeded_50ms" : nil
    }
}

