/// Value-only predicates used by the camera adapter to decide whether a
/// preview video-data binding can be reused or needs to be repaired.
///
/// The adapter owns AVFoundation reads and writes. This policy only combines
/// those readback facts, so it can be shared by single-camera and other
/// preview sinks without importing a platform framework.
public enum VideoFrameBindingPolicy {
    /// Returns whether the current video-data output binding matches the
    /// binding required by the active preview consumer.
    ///
    /// An unconfigured graph is treated as current because there is no native
    /// output binding to repair until configuration has completed. Once the
    /// graph is configured, all three facts must agree: output attachment
    /// must match consumer demand, and both delegate and callback queue must
    /// match the adapter's expected values.
    public static func isCurrent(
        isConfigured: Bool,
        consumerRequired: Bool,
        outputAttached: Bool,
        delegateMatches: Bool,
        callbackQueueMatches: Bool
    ) -> Bool {
        !isConfigured || (
            outputAttached == consumerRequired
                && delegateMatches
                && callbackQueueMatches
        )
    }

    /// Returns whether the depth output graph should be inspected/rebound.
    ///
    /// A clean detached output has no work to do. Any active depth demand or
    /// leftover native binding state requires the adapter to reconcile it.
    public static func needsDepthRefresh(
        wantsDepth: Bool,
        outputAttached: Bool,
        delegatePresent: Bool,
        callbackQueuePresent: Bool
    ) -> Bool {
        wantsDepth || outputAttached || delegatePresent || callbackQueuePresent
    }
}
