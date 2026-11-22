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

    /// LOGFILM1122: the most frames a take's grading pool may have alive at once. A pool without a limit grows by one
    /// 25 to 33 MB buffer (4K, 10-bit) for every frame the writer is behind; this holds the total near 384 MB.
    /// `warmBufferCount` is the pool's minimum; the limit is never under two more than that, nor over 16.
    public static func liveGradeAllocationThreshold(
        width: Int, height: Int, bitsPerPixel: Int, warmBufferCount: Int
    ) -> Int {
        let floor = max(1, min(warmBufferCount, 8)) + 2
        let frameBytes = max(1, width) * max(1, height) * max(8, min(bitsPerPixel, 64)) / 8
        let budget = 384 * 1_024 * 1_024
        return min(16, max(floor, budget / frameBytes))
    }

    /// Bits one pixel takes in a bi-planar video buffer: 8-bit or 10-bit (stored in 16), 4:2:0, 4:2:2 or 4:4:4.
    public static func bitsPerPixel(tenBit: Bool, chromaSamplesPerFourPixels: Int) -> Int {
        let component = tenBit ? 16 : 8
        // Four luma samples and two components at each chroma position, per four pixels.
        return component * (4 + 2 * max(1, min(chromaSamplesPerFourPixels, 4))) / 4
    }
}
