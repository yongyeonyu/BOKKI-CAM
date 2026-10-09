/// PHAPQ01010: coalesce queue wakeups without losing an enqueue during a running pass.
public struct CaptureProcessingWakeState: Sendable {
    public private(set) var hasPendingRequest = false

    public init() {}

    public mutating func request() { hasPendingRequest = true }

    public mutating func takeRequest(isActive: Bool, isRecording: Bool, isCritical: Bool) -> Bool {
        guard hasPendingRequest, isActive, !isRecording, !isCritical else { return false }
        hasPendingRequest = false
        return true
    }
}
