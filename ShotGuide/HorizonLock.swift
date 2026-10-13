@preconcurrency import AVFoundation
import CoreGraphics
import SensorEngine
import CoreMedia
import CoreVideo
import Foundation
import simd
import CameraCore
import VideoModes

extension HorizonLockResponsiveness {
    var displayName: String {
        switch self {
        case .fast: "Fast"
        case .medium: "Medium"
        case .slow: "Slow"
        }
    }
}

/// Crop values retained for the inactive software translation-stabilizer path.
extension ShakeStabilizationStrength {
    /// Crop-in as a fraction (0.05 = crop 5% in on each axis). 0 when off.
    var cropInFraction: Double {
        switch self {
        case .off: 0
        case .low: 0.05
        case .medium: 0.10
        case .high: 0.15
        }
    }

    /// Multiplicative crop scale (>= 1) the stabilizer requires. 1 / (1 - crop)
    /// so a 10% crop maps to ~1.111x zoom, leaving that margin for the shift.
    var cropScale: Double {
        let f = cropInFraction
        return f > 0 ? 1.0 / (1.0 - f) : 1.0
    }

}

extension HorizonLockMode {
    var displayName: String {
        switch self {
        case .off: "Off"
        case .lock360: "On"
        }
    }
}

/// The transformed sample buffer and its exact timestamped transform. Both
/// preview and recording consume this same object in CameraVideoDataMultiplexer.
struct HorizonLockFrame {
    let sampleBuffer: CMSampleBuffer
    let transform: HorizonLockTransform
}

protocol HorizonLockMediaSink: AnyObject, Sendable {
    func appendVideo(_ sampleBuffer: CMSampleBuffer)
    func appendAudio(_ sampleBuffer: CMSampleBuffer, routeID: String)
    func setPaused(_ paused: Bool)
    func finish() async throws -> URL
    func cancel()
    /// True only when the writer emitted the requested final framing crop.
    /// Other sinks keep the legacy post-recording crop path.
    var didApplyFinalAspectCrop: Bool { get }
    /// OISAU1014A: source-clock zero must survive buffering for external audio alignment.
    var videoTimelineOriginSeconds: Double? { get }
}

extension HorizonLockMediaSink {
    var didApplyFinalAspectCrop: Bool { false }
    var videoTimelineOriginSeconds: Double? { nil }
}
