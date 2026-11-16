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
    /// AUDIT1113: after `finish`, true when audio was requested but none arrived, so the saved
    /// movie is silent by circumstance (readback must not demand an audio track).
    var finishedWithoutAudio: Bool { get }
    /// RECFAIL1116: called at most once, from a media queue, when the sink stops accepting media while the
    /// take is still running, so the take can be stopped there and the part already written kept.
    func setFailureHandler(_ handler: (@Sendable (Error) -> Void)?)
    /// RECFAIL1116: after `finish`, why the movie ends before the stop (the mid-take failure), or nil.
    var endedEarlyFailureDescription: String? { get }
}

extension HorizonLockMediaSink {
    var didApplyFinalAspectCrop: Bool { false }
    var videoTimelineOriginSeconds: Double? { nil }
    var finishedWithoutAudio: Bool { false }
    func setFailureHandler(_ handler: (@Sendable (Error) -> Void)?) { _ = handler }
    var endedEarlyFailureDescription: String? { nil }
}


/// HZORIG1031: a single-camera Horizon take also keeps the untouched sensor movie. The leveled writer stays the
/// primary sink (its URL, crop and timeline drive the take); the companion receives the raw frames (fed by the
/// video multiplexer) and the same audio, and is finished separately.
final class HorizonCompanionMediaSink: HorizonLockMediaSink, @unchecked Sendable {
    let primary: HorizonLockMediaSink
    let companion: HorizonLockMediaSink

    init(primary: HorizonLockMediaSink, companion: HorizonLockMediaSink) {
        self.primary = primary
        self.companion = companion
    }

    func appendVideo(_ sampleBuffer: CMSampleBuffer) { primary.appendVideo(sampleBuffer) }
    func appendRawVideo(_ sampleBuffer: CMSampleBuffer) { companion.appendVideo(sampleBuffer) }
    func appendAudio(_ sampleBuffer: CMSampleBuffer, routeID: String) {
        primary.appendAudio(sampleBuffer, routeID: routeID)
        companion.appendAudio(sampleBuffer, routeID: routeID)
    }
    func setPaused(_ paused: Bool) {
        primary.setPaused(paused)
        companion.setPaused(paused)
    }
    func finish() async throws -> URL { try await primary.finish() }
    func cancel() {
        primary.cancel()
        companion.cancel()
    }
    var didApplyFinalAspectCrop: Bool { primary.didApplyFinalAspectCrop }
    var videoTimelineOriginSeconds: Double? { primary.videoTimelineOriginSeconds }
    var finishedWithoutAudio: Bool { primary.finishedWithoutAudio }
    /// RECFAIL1116: only the leveled primary ends the take; a failed companion is reported at stop.
    func setFailureHandler(_ handler: (@Sendable (Error) -> Void)?) { primary.setFailureHandler(handler) }
    var endedEarlyFailureDescription: String? { primary.endedEarlyFailureDescription }
}
