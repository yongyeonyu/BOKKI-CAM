import Foundation

/// LUTFST1011: keeps routine, foreground final-only rendering out of the retry inventory briefly.
/// The durable inventory and every dispatcher continue to see these jobs.
public enum FinalOnlyQueueVisibilityPolicy {
    public static let foregroundGracePeriod: TimeInterval = 12

    public static func shouldDeferFromRetryInventory(
        publishesOriginalsToPhotos: Bool,
        isForeground: Bool,
        isProcessing: Bool,
        hasFailure: Bool,
        isWaiting: Bool,
        processingStartedAt: Date?,
        now: Date = Date(),
        gracePeriod: TimeInterval = foregroundGracePeriod
    ) -> Bool {
        guard !publishesOriginalsToPhotos,
              isForeground,
              isProcessing,
              !hasFailure,
              !isWaiting,
              let processingStartedAt,
              gracePeriod > 0 else { return false }

        let elapsed = now.timeIntervalSince(processingStartedAt)
        return elapsed >= 0 && elapsed < gracePeriod
    }
}
