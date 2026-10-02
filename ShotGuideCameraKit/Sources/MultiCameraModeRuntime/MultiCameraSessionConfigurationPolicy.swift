import CameraContracts
import Foundation

// MODBEN1002: layout/global defaults do not change concrete per-sensor streams.
// Automatic negotiation, resource constraints, and encoding changes must still
// use the normal configuration path.
public enum MultiCameraSessionConfigurationPolicy {
    public static func canRetain(
        applied: MultiCameraCaptureConfiguration,
        requested: MultiCameraCaptureConfiguration,
        constrained: MultiCameraCaptureConfiguration,
        previousRequested: MultiCameraCaptureConfiguration? = nil,
        allowAutomaticReuse: Bool = false
    ) -> Bool {
        let concreteMatch = matchesStreams(requested, applied, allowsAutomatic: false)
            && matchesStreams(requested, constrained, allowsAutomatic: false)
        if concreteMatch { return true }
        guard allowAutomaticReuse, let previousRequested else { return false }
        // A negotiated automatic stream is reusable only while its original
        // intent and resource policy are unchanged. Live formats are checked
        // by the service; an automatic request alone is never evidence.
        return matchesStreams(requested, previousRequested, allowsAutomatic: true)
            && matchesStreams(requested, constrained, allowsAutomatic: true)
    }

    private static func matchesStreams(
        _ requested: MultiCameraCaptureConfiguration,
        _ actual: MultiCameraCaptureConfiguration,
        allowsAutomatic: Bool
    ) -> Bool {
        guard requested.codec == actual.codec,
              requested.hdrEnabled == actual.hdrEnabled,
              requested.performancePolicy == actual.performancePolicy,
              requested.encodingQuality == actual.encodingQuality,
              requested.encoderTopology == actual.encoderTopology,
              requested.processingMode == actual.processingMode else { return false }
        for side in [DualCaptureCameraSide.front, .back] {
            let resolution = requested.resolution(for: side)
            let fps = requested.frameRate(for: side)
            guard (allowsAutomatic && resolution == .automatic)
                    || (resolution.width > 0 && resolution.height > 0) else { return false }
            guard resolution == actual.resolution(for: side),
                  fps.isFinite, allowsAutomatic ? fps >= 0 : fps > 0,
                  abs(fps - actual.frameRate(for: side)) < 0.1 else { return false }
        }
        return true
    }
}
