/// Accounts for buffers retained outside the driver's recent-frame history.
public enum CameraPreviewBufferPoolPolicy {
    public static func maximumBufferCount(
        minimumBufferCount: Int,
        requestedMaximumBufferCount: Int,
        retainedHistoryBufferCount: Int,
        retainedConsumerBufferCount: Int = 0
    ) -> Int {
        let minimum = max(1, min(minimumBufferCount, 4))
        let requested = max(minimum, min(requestedMaximumBufferCount, 8))
        let history = max(0, min(retainedHistoryBufferCount, 12))
        let consumers = max(0, min(retainedConsumerBufferCount, 16))
        // LOG11O1005: warm allocations + history + consumer leases + next copy.
        // Consumer allowances increase the bounded threshold, not preallocation.
        return max(requested, minimum + history + consumers + 1)
    }
}
