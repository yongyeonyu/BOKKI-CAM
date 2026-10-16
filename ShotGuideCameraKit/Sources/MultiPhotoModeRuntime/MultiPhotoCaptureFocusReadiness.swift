#if os(iOS) || os(tvOS) || os(visionOS) || targetEnvironment(macCatalyst)
@preconcurrency import AVFoundation
import CameraCore
import Foundation
import MultiPhotoModeKit

// MP4FOC1009: read live capture devices on the service queue, not the preview
// focus monitor (its inputs are detached when the still graph is configured).
enum MultiPhotoCaptureFocusReadiness {
    static func diagnosticFields(for device: AVCaptureDevice) -> [String: String] {
        [
            "focus_mode": String(device.focusMode.rawValue),
            "adjusting_focus": String(device.isAdjustingFocus),
            "adjusting_exposure": String(device.isAdjustingExposure),
            "lens_position": String(device.lensPosition),
            "focus_point_x": String(Double(device.focusPointOfInterest.x)),
            "focus_point_y": String(Double(device.focusPointOfInterest.y)),
            "exposure_point_x": String(Double(device.exposurePointOfInterest.x)),
            "exposure_point_y": String(Double(device.exposurePointOfInterest.y)),
            "minimum_focus_distance_mm": String(device.minimumFocusDistance),
            "exposure_mode": String(device.exposureMode.rawValue),
            "exposure_duration_seconds": String(CMTimeGetSeconds(device.exposureDuration)),
            "iso": String(device.iso)
        ]
    }

    static func waitUntilSettled(
        on queue: DispatchQueue,
        operationID: UUID,
        isPreparedGraph: Bool,
        userFocusedRoles: Set<MultiCameraRole> = [],
        automaticRoleCapSeconds: Double? = nil,
        outputs: @escaping @Sendable () throws -> [MultiPhotoConfiguredPhotoOutput],
        record: @escaping @Sendable (String, [String: String]) -> Void
    ) async throws {
        let started = DispatchTime.now().uptimeNanoseconds
        var policy = MultiPhotoCaptureSettlingPolicy(
            isPreparedGraph: isPreparedGraph,
            automaticRoleCapSeconds: automaticRoleCapSeconds,
            userFocusedRoles: userFocusedRoles
        )
        while true {
            try Task.checkCancellation()
            let readings = try await withCheckedThrowingContinuation {
                (continuation: CheckedContinuation<[MultiPhotoCaptureSettlingSample], Error>) in
                queue.async {
                    do {
                        let readings = try outputs().map { configured in
                            let device = configured.device
                            return MultiPhotoCaptureSettlingSample(
                                role: configured.role,
                                isAdjustingFocus: device.isAdjustingFocus,
                                isAdjustingExposure: device.isAdjustingExposure,
                                isAutoFocusScanPending: device.focusMode == .autoFocus,
                                lensPosition: device.isFocusModeSupported(.autoFocus)
                                    || device.isFocusModeSupported(.continuousAutoFocus)
                                    ? Double(device.lensPosition) : nil
                            )
                        }
                        continuation.resume(returning: readings)
                    } catch { continuation.resume(throwing: error) }
                }
            }
            let elapsed = Double(DispatchTime.now().uptimeNanoseconds - started) / 1_000_000_000
            switch policy.observe(readings, elapsedSeconds: elapsed) {
            case .ready:
                try Task.checkCancellation()
                record("capture_focus_settled", [
                    "operation_id": operationID.uuidString,
                    "roles": readings.map { $0.role.rawValue }.joined(separator: ","),
                    "elapsed_ms": String(elapsed * 1_000),
                    "stable_window_ms": "150",
                    "timeout_seconds": String(policy.timeoutSeconds),
                    "automatic_cap_ms": automaticRoleCapSeconds.map { String($0 * 1_000) } ?? "none",
                    "user_focused_roles": userFocusedRoles.map(\.rawValue).sorted().joined(separator: ","),
                    "unsettled_at_capture": policy.unsettledRoles.map(\.rawValue).sorted().joined(separator: ",")
                ])
                return
            case .waiting:
                try await Task.sleep(for: .milliseconds(40))
            case .timedOut:
                // Diagnostics are allocated only for this terminal event;
                // regular AF/AE polls use small value samples.
                let details = try await withCheckedThrowingContinuation {
                    (continuation: CheckedContinuation<[[String: String]], Error>) in
                    queue.async {
                        do {
                            continuation.resume(returning: try outputs().map {
                                diagnosticFields(for: $0.device).merging([
                                    "role": $0.role.rawValue, "device": $0.deviceID
                                ]) { _, value in value }
                            })
                        } catch { continuation.resume(throwing: error) }
                    }
                }
                for fields in details {
                    record("capture_focus_timeout", fields.merging([
                        "operation_id": operationID.uuidString,
                        "elapsed_ms": String(elapsed * 1_000),
                        "timeout_seconds": String(policy.timeoutSeconds)
                    ]) { _, value in value })
                }
                throw MultiPhotoCaptureError.captureFocusNotReady(
                    policy.unsettledRoles.map(\.rawValue).joined(separator: ",")
                )
            }
        }
    }
}
#endif
