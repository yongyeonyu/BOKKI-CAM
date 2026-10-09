import Foundation

// PHAPQ01010: retrying persisted photographs cannot change their capture timestamps.
public enum DeferredPhotoFailurePolicy {
    public static func requiresNewCapture(_ failures: [String: String]) -> Bool {
        guard failures.count == 1, let reason = failures["composition"],
              reason.hasPrefix("composition_blocked:") else { return false }
        return reason.split(separator: ",").contains {
            $0.trimmingCharacters(in: .whitespaces) == "reason=measured_pts_delta_exceeded_50ms"
        }
    }
}
