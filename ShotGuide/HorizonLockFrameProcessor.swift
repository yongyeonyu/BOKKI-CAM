@preconcurrency import AVFoundation
import CoreImage
import CoreMedia
import CoreVideo
import Foundation
import ImageIO
import Metal
import CameraCore
import SensorEngine
import CameraQualityRender
import CameraContracts
import CameraMediaProcessing
import LUTKit

enum HorizonLockProcessingError: LocalizedError {
    case motionUnavailable
    case motionStartFailed
    case motionNotReady
    case invalidVideoFrame
    case pixelBufferAllocationFailed
    case renderFailed

    var errorDescription: String? {
        switch self {
        case .motionUnavailable:
            "Horizon Lock requires Core Motion device-motion support."
        case .motionStartFailed:
            "Horizon Lock could not start Core Motion device-motion updates."
        case .motionNotReady:
            "Horizon Lock is waiting for a timestamped motion sample."
        case .invalidVideoFrame:
            "Horizon Lock received an invalid video frame."
        case .pixelBufferAllocationFailed:
            "Horizon Lock could not allocate a rendering buffer."
        case .renderFailed:
            "Horizon Lock could not render a compensated video frame."
        }
    }
}

/// Produces one physically compensated pixel buffer per capture frame. The
/// returned frame is passed unchanged to both the preview sink and recorder,
/// which makes their transform and timestamp identical.
final class HorizonLockFrameProcessor: @unchecked Sendable {
    /// Marks a delivered sample buffer whose pixel buffer is already owned by
    /// this app (allocated from the horizon render pool) instead of coming from
    /// AVFoundation's recyclable pool. Downstream preview consumers can then
    /// retain it directly and skip a full-resolution defensive copy.
    static let appOwnedBufferAttachmentKey =
        "com.taption.shotguide.horizonlock.appOwnedBuffer"

    /// One GPU context per process. The horizon render is a single affine
    /// sample per frame, so rebuilding the context per capture session only
    /// throws away compiled GPU state.
    /// HWPATH-H3: the app's shared realtime context (CameraGPUResources).
    static let sharedRenderContext: CIContext = CameraGPUResources.context(.realtime)

    /// Rolling one-second window of frame-path counters and render phase
    /// timings. Emitted as diagnostics only when the window closes, so the
    /// capture path never performs per-frame file I/O.
    private struct PipelineWindow {
        var rendered = 0
        var passthrough = 0
        var nilNotStarted = 0
        var nilSourceFailed = 0
        var nilInvalidFrame = 0
        var nilMotionStale = 0
        var orientationHeldFrames = 0
        var nilRenderFailed = 0
        var renderSeconds: [Double] = []
        var allocationSeconds = 0.0
        var ciRenderSeconds = 0.0
        var metalRenderSeconds = 0.0
        var metalFrames = 0
        var metalFallbacks = 0
        var formatSeconds = 0.0
        var sampleBufferSeconds = 0.0
    }

    private let lock = NSLock()
    private let mode: HorizonLockMode
    /// LUTLIVE1101 (user: LUT first, right after the sensor): while a take records, its full-frame
    /// LUT is applied to the sensor image inside this render, ahead of the leveling crop/rotation,
    /// so the deferred job does not re-encode the take only to grade it. nil outside a take.
    private var liveLUT: HorizonLiveLUT?
    /// SAVEHW1101: the GPU grade; Core Image remains for a frame it cannot serve.
    private var liveGrader: LiveLUTMetalGrader?
    private var liveLUTGraded = 0
    private var liveLUTMissed = 0
    // VIDBLK926C: on a low-end device (A13) the Metal leveling render feeds the
    // recorder an empty/black buffer. When this is set the processor passes the
    // raw camera frame straight through (no leveling) so preview and recording
    // are valid un-leveled video instead of black. Lock-protected.
    private var forcePassthrough = false
    /// Whether the gyro translation (shake) stabilizer contributes an offset.
    /// Independent of `mode` (roll): roll and translation are separate features,
    /// so the frame can carry roll-only, translation-only, both, or neither.
    private let translationEnabled: Bool
    /// Whether roll levelling is baked into the frame. Independent of
    /// translation, and can be false while `mode` is a lock mode (translation
    /// uses the mode's crop margin without applying roll).
    private let rollEnabled: Bool
    /// Crop scale (>= 1) the translation stabilizer needs for shift headroom,
    /// derived from the selected shake strength (5% / 10% / 15%). Composed with
    /// the roll crop (whichever is larger wins) so shake-only recording still
    /// gets its own crop instead of borrowing the roll mode's wide margin.
    private let shakeCropScale: Double
    private let motionSource: HorizonLockMotionSource
    private let timeline = HorizonLockMotionTimeline()
    /// HZSYNC1117: measures the frame-to-motion delay from the picture itself (single camera only).
    private let syncMonitor: HorizonLockSyncMonitor?
    private let context: CIContext
    /// Direct Metal replacement for the Core Image render. Opt-in, and nil on
    /// devices or formats it cannot serve, in which case Core Image is used.
    private let metalRenderer: HorizonLockMetalRenderer?
    private let captureClock: CMClock?
    private var filter: HorizonLockAngleFilter
    /// Gyro-based translation stabilizer, composed with the roll correction.
    private var stabilizer = HorizonLockStabilizer()
    private var stabilizationFieldOfView = 0.0
    private var stabilizationZoom = 1.0
    /// Diagnostics: last stabilization offset (source px) and whether a gyro
    /// rate was available, surfaced in horizon_lock_frame_metrics.
    private var lastStabOffsetX = 0.0
    private var lastStabOffsetY = 0.0
    private var lastRotationRateAvailable = false
    private var pixelBufferPool: CVPixelBufferPool?
    private var poolSignature: String?
    private var poolFailureGate = PixelBufferPoolFailureGate()
    private var formatDescription: CMVideoFormatDescription?
    private var formatDescriptionSignature: String?
    private var started = false
    private var motionReadiness: HorizonLockMotionReadiness = .stopped
    private var readinessObserver: (@Sendable (HorizonLockMotionReadiness) -> Void)?
    private var lastTransform: HorizonLockTransform?
    private var orientation = HorizonLockFrameOrientation()
    /// The mapping that was in effect before the most recent cardinal change.
    /// Frames captured before the boundary keep using it instead of being
    /// dropped, so a portrait/landscape transition never freezes the preview
    /// or withholds a frame from the writer.
    private var previousOrientation: HorizonLockFrameOrientation?
    private var latestSensorCardinalDegrees: Double?
    private var latestMotionSample: HorizonLockMotionSample?
    private var latestMotionSampleDeliveryUptime: Double?
    /// The image-plane roll actually fed to the angle filter for the most recent
    /// rendered frame, in degrees. Recorded next to the filter's accumulated
    /// turn so a divergence between the two is visible in the diagnostics.
    private var lastMeasuredRollDegrees: Double?
    private var lastMotionAlignment = "unavailable"
    /// HZSYNC1117: the previous frame's host time (for the frame interval) and the last capture-time
    /// offset and forward extrapolation used, recorded in the frame metrics.
    private var previousFrameHostTimestamp: Double?
    private var loggedAttachmentKeys = false
    private var lastCaptureOffsetSeconds = 0.0
    private var lastExposureSeconds: Double?
    private var lastRollExtrapolatedSeconds = 0.0
    private var orientationEffectiveHostTimestamp: Double?
    private var motionReferenceEffectiveHostTimestamp: Double?
    private var staleMotionStartHostTimestamp: Double?
    private var pipeline = PipelineWindow()
    private var pipelineWindowStart: Double?
    private var lastOutputPixelFormat: OSType = 0
    private var propagatedAttachments: [String: Any]?
    private var propagatedAttachmentsSignature: String?
    private static let maximumMotionExtrapolationSeconds = 0.25
    private static let maximumMotionSampleSilenceSeconds = 0.25
    private static let motionInterruptionGraceSeconds = 0.5
    private static let renderTimingRingCapacity = 256
    private static let levelRotationToleranceDegrees = 0.05

    init(
        mode: HorizonLockMode,
        fixedCropMaximumDegrees: Double? = nil,
        motionSource: HorizonLockMotionSource? = nil,
        context: CIContext = HorizonLockFrameProcessor.sharedRenderContext,
        captureClock: CMClock? = nil,
        metalRendererEnabled: Bool? = nil,
        responsiveness: HorizonLockResponsiveness = .medium,
        translationEnabled: Bool = true,
        rollEnabled: Bool? = nil,
        shakeCropScale: Double = 1.0,
        measuresSync: Bool = false
    ) {
        self.mode = mode
        self.fixedCropMaximumDegrees = fixedCropMaximumDegrees
        // HZSEIS1024: hardware EIS stays off while the gravity roll renderer runs
        // (it would warp roll too). Shake reduction comes from this gyro
        // translation path instead, gated by the user's stabilization intent.
        self.translationEnabled = translationEnabled
        self.shakeCropScale = max(1.0, shakeCropScale.isFinite ? shakeCropScale : 1.0)
        // Roll correction defaults to whether the mode enables it, but callers
        // can force it off (roll-disabled, translation-only) while still using
        // a lock360 mode to obtain the crop margin the translation needs.
        self.rollEnabled = rollEnabled ?? mode.isEnabled
        let timeline = self.timeline
        self.syncMonitor = measuresSync && (rollEnabled ?? mode.isEnabled)
            && ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil
            ? HorizonLockSyncMonitor { timeline.rollRadians(at: $0, maximumExtrapolationSeconds: 0) }
            : nil
        // Use prefetched source if available, otherwise create a new one
        if let source = motionSource {
            self.motionSource = source
        } else if let prefetched = CoreMotionHorizonLockSource.consumePrefetched() {
            self.motionSource = prefetched
        } else {
            self.motionSource = CoreMotionHorizonLockSource()
        }
        self.context = context
        self.captureClock = captureClock
        let metalEnabled = metalRendererEnabled ?? Self.metalRendererPreference
        metalRenderer = metalEnabled ? HorizonLockMetalRenderer() : nil
        filter = HorizonLockAngleFilter(mode: mode, fixedCropMaximumDegrees: fixedCropMaximumDegrees)
    }

    /// Opt-in switch for the direct Metal render path.
    ///
    /// Off by default until the Metal output has been verified on device
    /// against the Core Image frame. Enable it by setting this preference to
    /// true, which UI tests and TestFlight builds can do with the launch
    /// argument `-com.taption.shotguide.horizonlock.metalRenderer YES`.
    static let metalRendererPreferenceKey =
        "com.taption.shotguide.horizonlock.metalRenderer"

    static var metalRendererPreference: Bool {
        // Metal renderer is 2-4x faster than Core Image for horizon rotation.
        // Default to true; opt-out via UserDefaults if needed.
        if UserDefaults.standard.object(forKey: metalRendererPreferenceKey) != nil {
            return UserDefaults.standard.bool(forKey: metalRendererPreferenceKey)
        }
        return true
    }

    var isAvailable: Bool { motionSource.isAvailable }

    var modeValue: HorizonLockMode { mode }
    /// HZANGLE1031: the angle the filter was built with; a processor built for another angle is not reusable.
    private let fixedCropMaximumDegrees: Double?
    var fixedCropMaximumDegreesValue: Double? { fixedCropMaximumDegrees }
    var rollEnabledValue: Bool { rollEnabled }
    var translationEnabledValue: Bool { translationEnabled }
    // STBAUT1011: supplied by the active sensor, never a guessed lens constant.
    func setStabilizationProjection(fieldOfView: Double, zoom: Double) {
        lock.withLock {
            if stabilizationFieldOfView != fieldOfView || stabilizationZoom != zoom {
                stabilizer.reset()
            }
            stabilizationFieldOfView = fieldOfView
            stabilizationZoom = zoom
        }
    }

    /// HZSYNC1117: the camera the frames come from, so the measured sync offset is kept per sensor.
    func setSyncCamera(_ identity: String) {
        syncMonitor?.setCamera(identity)
    }

    var shakeCropScaleValue: Double { shakeCropScale }
    /// The pipeline must run whenever roll levelling OR translation
    /// stabilization is active. `mode != .off` alone is wrong: a shake-only
    /// configuration uses `mode == .off` (no roll crop) but still needs every
    /// frame processed so the translation stabilizer can shift it.
    private var pipelineActive: Bool { mode != .off || translationEnabled }

    private var renderedFramesSinceStart = 0
    private var nativeFramesSinceStart = 0
    var nativePassthroughFrameCount: Int {
        lock.withLock { started && forcePassthrough ? nativeFramesSinceStart : 0 }
    }
    var renderedFrameCount: Int { lock.withLock { renderedFramesSinceStart } }

    var isRunning: Bool {
        lock.withLock { started }
    }

    var readiness: HorizonLockMotionReadiness {
        lock.withLock { motionReadiness }
    }

    /// Delivers the asynchronous Core Motion readiness transition. A source
    /// can be `.starting` immediately after start and become `.ready` only
    /// after its first valid timestamped sample. A later source error is
    /// delivered as `.failed` without being mistaken for unsupported hardware.
    func setReadinessObserver(
        _ observer: (@Sendable (HorizonLockMotionReadiness) -> Void)?
    ) {
        let current = lock.withLock {
            readinessObserver = observer
            return motionReadiness
        }
        observer?(current)
    }

    /// A sensor-derived cardinal direction, or nil until gravity can resolve it.
    var sensorCardinalDegrees: Double? {
        lock.withLock { latestSensorCardinalDegrees }
    }

    /// VIDBLK926C: force raw-frame passthrough (no leveling render) on low-end
    /// hardware where the Metal render feeds the recorder a black buffer.
    func setForcePassthrough(_ enabled: Bool) {
        lock.withLock { forcePassthrough = enabled }
    }

    /// LUTLIVE1101: whether Multi Camera sides grade live inside their Horizon render. Off: in the
    /// Core Image form it cost frames — iPhone 11 Pro 4K30: 28.5 ms p95 per frame, a 0.27 s stall and
    /// 10–13 frames lost even after warm-up; iPhone 18 Pro Max: a 1 s stall, 40 frames lost and the
    /// take stopped at ~30 s, while the same take without the live LUT ran 60 s with none lost.
    /// Multi Camera keeps the deferred grade (CRITFL1005); single-camera takes use `LiveLUTMetalGrader`.
    static let liveLUTSupported = false

    /// LUTLIVE1101: set before the take's sink is attached and cleared after it is detached, so
    /// every recorded frame is graded exactly once. Resets the frame counters.
    func setLiveLUT(_ item: CameraLUTItem?, intensity: Double, metalGrader: LiveLUTMetalGrader? = nil) {
        let lut = item.map {
            HorizonLiveLUT(item: $0, intensity: min(max(intensity, 0), 1),
                           prepared: CameraLUTRenderer.prepareCubeData(for: $0))
        }
        // First use of a cube compiles its Core Image kernel; on iPhone 11 Pro that stalled the first
        // graded 4K frame by ~0.27 s (13 frames lost). Compile it here, before the take's sink exists.
        if let lut, metalGrader == nil { warmUp(lut) }
        lock.withLock {
            liveLUT = lut
            liveGrader = metalGrader
            liveLUTGraded = 0
            liveLUTMissed = 0
        }
    }

    /// LUTLIVE1101: renders a small frame through the same graph (cube, crop, rotation) in each
    /// capture format, so the take's first frame does not pay for kernel compilation.
    private func warmUp(_ lut: HorizonLiveLUT) {
        let formats = [kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange]
        for format in formats {
            var source: CVPixelBuffer?
            var destination: CVPixelBuffer?
            let attributes = [kCVPixelBufferIOSurfacePropertiesKey as String: [:]] as CFDictionary
            guard CVPixelBufferCreate(kCFAllocatorDefault, 64, 48, format, attributes, &source) == kCVReturnSuccess,
                  CVPixelBufferCreate(kCFAllocatorDefault, 64, 48, format, attributes, &destination) == kCVReturnSuccess,
                  let source, let destination,
                  let graded = Self.graded(CIImage(cvPixelBuffer: source), source: source, lut: lut) else { continue }
            let image = graded.transformed(by: CGAffineTransform(translationX: 32, y: 24)
                .rotated(by: 0.01).translatedBy(x: -32, y: -24))
                .cropped(to: CGRect(x: 0, y: 0, width: 64, height: 48))
            context.render(image, to: destination, bounds: CGRect(x: 0, y: 0, width: 64, height: 48), colorSpace: nil)
        }
    }

    /// LUTLIVE1101: frames graded live, and frames that had to leave ungraded (render failure).
    var liveLUTCounts: (graded: Int, missed: Int) {
        lock.withLock { (liveLUTGraded, liveLUTMissed) }
    }

    func setOrientation(
        baseRotationDegrees: Double,
        mirrored: Bool,
        effectiveHostTimestamp: Double? = nil
    ) {
        let usesReference = mode.usesOrientationReference
        // lock360 establishes one physical reference when it starts. A
        // landscape activation therefore keeps its +/-90-degree base instead
        // of being interpreted as portrait. Once running, it stays on that
        // reference so later cardinal changes remain one continuous roll and
        // cannot jump the preview or restart the angle accumulator.
        let reference = lock.withLock { () -> (degrees: Double, canRebase: Bool) in
            let degrees = HorizonLockFrameOrientation.latchedBaseRotationDegrees(
                requested: baseRotationDegrees,
                current: orientation.baseRotationDegrees,
                isRunning: started,
                usesOrientationReference: usesReference
            )
            return (degrees, usesReference || !started)
        }
        let effectiveBaseDegrees = reference.degrees
        let rebased = reference.canRebase
            ? motionSource.setFallbackRollRadians(effectiveBaseDegrees * .pi / 180)
            : false
        let updated = HorizonLockFrameOrientation(
            baseRotationDegrees: effectiveBaseDegrees,
            isMirrored: mirrored
        )
        let change: (old: Double, delta: Double)? = lock.withLock {
            if rebased {
                // The motion reference itself moved, so history recorded before
                // the boundary belongs to the old reference frame. Trim that
                // range instead of clearing everything, which used to stall the
                // correction while waiting for fresh samples.
                let boundary = effectiveHostTimestamp ?? ProcessInfo.processInfo.systemUptime
                timeline.trim(before: boundary)
                motionReferenceEffectiveHostTimestamp = boundary
            }
            let previous = orientation
            guard orientation != updated else { return nil }
            // Do not restart the angle filter. `HorizonLockAngleFilter` adds
            // the shortest delta of the mapped roll, so a base change is
            // already one continuous step and the emitted correction shifts by
            // exactly the amount the capture connection rotated the buffer.
            // Restarting re-seeded the accumulator from the wrapped roll and
            // jumped the image by up to a whole turn on every portrait to
            // landscape transition.
            previousOrientation = previous
            orientation = updated
            orientationEffectiveHostTimestamp = effectiveHostTimestamp
            let deltaDegrees = Self.shortestDegrees(
                updated.baseRotationDegrees - previous.baseRotationDegrees
            )
            return (previous.baseRotationDegrees, deltaDegrees)
        }
        guard let change else { return }
        CameraDiagnostics.shared.record("horizon_lock_orientation_change", fields: [
            "old_base_degrees": String(change.old),
            "new_base_degrees": String(updated.baseRotationDegrees),
            "base_delta_degrees": String(change.delta),
            "mirrored": String(updated.isMirrored),
            "uses_orientation_reference": String(usesReference),
            "activation_reference_latched": String(!usesReference),
            "filter_restarted": "false",
            "motion_rebased": String(rebased),
            "effective_host_timestamp": effectiveHostTimestamp.map { String($0) } ?? "none"
        ])
    }

    @discardableResult
    func start() throws -> HorizonLockMotionReadiness {
        guard pipelineActive else {
            stop()
            return .stopped
        }
        guard motionSource.isAvailable else {
            publishReadiness(.unavailable)
            throw HorizonLockProcessingError.motionUnavailable
        }
        // RELREVIEW1124: a prefetched Core Motion stream is adopted by `motionSource.start` below; stopping it here made
        // that branch unreachable and every Horizon start began Core Motion from cold.
        stop(stoppingMotionSource: !((motionSource as? CoreMotionHorizonLockSource)?.isAdoptable ?? false))
        timeline.reset()
        lock.withLock {
            filter.reset(mode: mode)
            stabilizer.reset()
            lastTransform = nil
            latestSensorCardinalDegrees = nil
            latestMotionSample = nil
            latestMotionSampleDeliveryUptime = nil
            lastMeasuredRollDegrees = nil
            motionReferenceEffectiveHostTimestamp = nil
            staleMotionStartHostTimestamp = nil
            previousFrameHostTimestamp = nil
            loggedAttachmentKeys = false
            syncMonitor?.reset()
            previousOrientation = nil
            orientationEffectiveHostTimestamp = nil
            formatDescription = nil
            formatDescriptionSignature = nil
            propagatedAttachments = nil
            propagatedAttachmentsSignature = nil
            pipeline = PipelineWindow()
            renderedFramesSinceStart = 0
            nativeFramesSinceStart = 0
            pipelineWindowStart = nil
            started = true
        }
        publishReadiness(.starting)
        // 360 lock is orientation-agnostic and must keep tracking a spin made
        // while the phone is flat (gravity `tooFlat`), so it drives the roll
        // straight from the gyroscope with no free-run time limit.
        motionSource.setUnboundedGyroFreeRun(!mode.usesOrientationReference && mode != .off)
        let sourceReadiness = motionSource.start(
            { [weak self] sample in
                self?.appendMotionSample(sample)
            },
            readinessHandler: { [weak self] state in
                self?.handleMotionReadiness(state)
            }
        )
        switch sourceReadiness {
        case .starting:
            return readiness
        case .ready:
            publishReadiness(.ready)
            return readiness
        case .unavailable:
            publishReadiness(.unavailable)
            throw HorizonLockProcessingError.motionUnavailable
        case .failed, .stopped:
            publishReadiness(.failed)
            throw HorizonLockProcessingError.motionStartFailed
        }
    }

    func stop(stoppingMotionSource: Bool = true) {
        if let report = syncMonitor?.report(final: true), report["measurements"] != "0" {
            CameraDiagnostics.shared.record("horizon_sync_report", fields: report)
        }
        if stoppingMotionSource { motionSource.stop() }
        publishReadiness(.stopped)
    }

    /// Test and platform adapters can feed an already host-aligned sample.
    /// Production callers use CoreMotionHorizonLockSource automatically.
    func appendMotionSample(_ sample: HorizonLockMotionSample) {
        guard sample.hostTimestamp.isFinite, sample.rollRadians.isFinite else { return }
        let accepted = lock.withLock {
            if let boundary = motionReferenceEffectiveHostTimestamp,
               sample.hostTimestamp < boundary { return false }
            latestMotionSample = sample
            latestMotionSampleDeliveryUptime = ProcessInfo.processInfo.systemUptime
            if let cardinal = sample.sensorCardinalDegrees {
                latestSensorCardinalDegrees = cardinal
            }
            timeline.append(sample)
            return true
        }
        // Keep history in device coordinates. Mapping on insertion mixes two
        // coordinate frames when the preview changes portrait/landscape.
        guard accepted else { return }
        if CameraDiagnostics.shared.shouldSample("horizon_motion", interval: 1.0) {
            CameraDiagnostics.shared.record("horizon_lock_motion_trace", fields: [
                "motion_host_seconds": String(sample.hostTimestamp),
                "roll_radians": String(sample.rollRadians),
                "quaternion_xyzw": sample.quaternion.map { String(describing: $0.vector) } ?? "unavailable",
                "gravity_device_xyz": sample.gravity.map { String(describing: $0) } ?? "unavailable",
                "rotation_rate_radians_xyz": sample.rotationRate.map { String(describing: $0) } ?? "unavailable",
                "acceleration_g_xyz": sample.userAcceleration.map { String(describing: $0) } ?? "unavailable",
                "sensor_cardinal_degrees": sample.sensorCardinalDegrees.map { String($0) } ?? "unresolved",
                "axes": "device coordinates; absolute compass heading unavailable",
                "sample_interval_seconds": "1.0"
            ])
        }

        lock.withLock { staleMotionStartHostTimestamp = nil }
        let shouldPublishReady = lock.withLock {
            started && motionReadiness == .starting
        }
        if shouldPublishReady {
            publishReadiness(.ready)
        }
    }

    func process(_ sampleBuffer: CMSampleBuffer) -> HorizonLockFrame? {
        if lock.withLock({ forcePassthrough }) {
            guard CMSampleBufferDataIsReady(sampleBuffer),
                  CMSampleBufferGetNumSamples(sampleBuffer) > 0,
                  CMSampleBufferGetImageBuffer(sampleBuffer) != nil,
                  CMSampleBufferGetPresentationTimeStamp(sampleBuffer).isNumeric else {
                lock.withLock { pipeline.nilInvalidFrame += 1 }
                return nil
            }
            let frame = Self.passthroughFrame(sampleBuffer)
            let countForReadiness = lock.withLock {
                pipeline.passthrough += 1
                guard started, forcePassthrough else { return false }
                nativeFramesSinceStart += 1
                return true
            }
            if countForReadiness {
                recordProcessingMetrics(frame.transform, renderSeconds: 0, correctionDeltaDegrees: 0)
            }
            return frame
        }
        guard pipelineActive else {
            let timestamp = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sampleBuffer))
            let transform = HorizonLockTransform(
                presentationTimestamp: timestamp,
                hostTimestamp: timestamp,
                rotationDegrees: 0,
                cropScale: 1,
                sourceWidth: 0,
                sourceHeight: 0
            )
            return HorizonLockFrame(sampleBuffer: sampleBuffer, transform: transform)
        }
        guard lock.withLock({ started }) else {
            lock.withLock { pipeline.nilNotStarted += 1 }
            // Never withhold a frame from preview: an unstarted processor passes
            // the original through uncorrected instead of freezing the preview.
            return fallbackFrame(sampleBuffer)
        }
        if motionSource.readiness == .failed {
            publishReadiness(.failed)
            recordFailure(HorizonLockProcessingError.motionStartFailed)
            lock.withLock { pipeline.nilSourceFailed += 1 }
            // Motion failed — keep the live preview running with the raw frame
            // rather than stalling it (this was the "화면 멈춤": process() kept
            // returning nil so CameraVideoDataMultiplexer never forwarded a
            // frame to the preview sink, and it froze for 20+ seconds).
            return fallbackFrame(sampleBuffer)
        }
        guard let source = CMSampleBufferGetImageBuffer(sampleBuffer),
              CMSampleBufferGetNumSamples(sampleBuffer) > 0 else {
            recordFailure(HorizonLockProcessingError.invalidVideoFrame)
            lock.withLock { pipeline.nilInvalidFrame += 1 }
            return nil
        }
        let presentationTimestamp = CMTimeGetSeconds(
            CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        )
        guard presentationTimestamp.isFinite else {
            recordFailure(HorizonLockProcessingError.invalidVideoFrame)
            lock.withLock { pipeline.nilInvalidFrame += 1 }
            return nil
        }
        let width = CVPixelBufferGetWidth(source)
        let height = CVPixelBufferGetHeight(source)
        guard width > 0, height > 0 else {
            recordFailure(HorizonLockProcessingError.invalidVideoFrame)
            lock.withLock { pipeline.nilInvalidFrame += 1 }
            return nil
        }
        guard let frameHostTimestamp = hostTimestamp(
            for: CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        ) else {
            recordFailure(HorizonLockProcessingError.invalidVideoFrame)
            lock.withLock { pipeline.nilInvalidFrame += 1 }
            return nil
        }

        // HZFAST2701: compensate the pixels at their capture time. The newest
        // motion can lead those pixels by ~55 ms on 11 Pro; using it directly
        // over-corrects during rotation. Interpolate history without waiting for
        // another sample, retaining the latest-sample fallback for clock offsets.
        let latest = timeline.latestUnwrappedRoll
        let latestSampleIsFresh = lock.withLock {
            latestMotionSampleDeliveryUptime.map {
                ProcessInfo.processInfo.systemUptime - $0
                    <= Self.maximumMotionSampleSilenceSeconds
            } ?? false
        }
        // The newest sample keeps preview correction responsive, but it must
        // not make a stopped Core Motion stream look live forever. Callback
        // delivery uptime is independent of the camera PTS/Core Motion clock
        // offset, so it is the freshness source for this fast path.
        // HZSYNC1117: read the roll at the moment the middle of the picture was exposed, not at the
        // presentation time (exposure start), and continue the newest samples' slope when that moment is
        // a little past the newest sample.
        let exposureSeconds = Self.exposureSeconds(of: sampleBuffer)
        if lock.withLock({ () -> Bool in defer { loggedAttachmentKeys = true }; return !loggedAttachmentKeys }) {
            CameraDiagnostics.shared.record("horizon_sync_frame_attachments", fields: [
                "keys": Self.attachmentKeys(of: sampleBuffer),
                "exposure_ms": exposureSeconds.map { String($0 * 1000) } ?? "none",
                "pixel_format": String(CVPixelBufferGetPixelFormatType(source)),
                "sync_monitor": String(syncMonitor != nil)
            ])
        }
        let captureOffset = lock.withLock { () -> Double in
            let interval = previousFrameHostTimestamp.map { frameHostTimestamp - $0 }
            previousFrameHostTimestamp = frameHostTimestamp
            let offset = HorizonLockCaptureTiming.centerCaptureOffsetSeconds(
                exposureSeconds: exposureSeconds,
                frameIntervalSeconds: interval,
                measuredBaseOffsetSeconds: syncMonitor?.baseOffsetSeconds
            )
            lastCaptureOffsetSeconds = offset
            lastExposureSeconds = exposureSeconds
            return offset
        }
        let captureHostTimestamp = frameHostTimestamp + captureOffset
        let measuredRoll: Double?
        if latestSampleIsFresh {
            let captured: (roll: Double, extrapolatedSeconds: Double)?
            if let latest, abs(latest.timestamp - captureHostTimestamp) <= Self.maximumMotionExtrapolationSeconds {
                captured = timeline.capturedRoll(
                    at: captureHostTimestamp,
                    forwardExtrapolationSeconds: HorizonLockCaptureTiming.forwardExtrapolationSeconds
                )
            } else {
                captured = nil
            }
            measuredRoll = captured?.roll ?? latest?.roll
            lock.withLock {
                lastRollExtrapolatedSeconds = captured?.extrapolatedSeconds ?? 0
                switch captured?.extrapolatedSeconds {
                case nil: lastMotionAlignment = "latest_clock_fallback"
                case let ahead? where ahead > 0: lastMotionAlignment = "capture_time_extrapolated"
                default: lastMotionAlignment = "capture_time"
                }
            }
        } else if latest == nil {
            measuredRoll = timeline.rollRadians(
                at: frameHostTimestamp,
                maximumExtrapolationSeconds: Self.maximumMotionExtrapolationSeconds
            )
        } else {
            measuredRoll = nil
        }
        // A motion gap shorter than the interruption grace holds the last
        // correction instead of dropping the frame. Dropping used to freeze the
        // preview and then jump, and it also withheld frames from the writer.
        // A longer gap still reports failure so a dead sensor is never silent.
        var heldRotationDegrees: Double?
        var heldCropScale: Double?
        var heldZoom = 1.0
        if measuredRoll != nil {
            lock.withLock { staleMotionStartHostTimestamp = nil }
        } else {
            let staleState = lock.withLock { () -> (first: Bool, failed: Bool) in
                guard motionReadiness == .ready else { return (false, false) }
                if let start = staleMotionStartHostTimestamp {
                    return (false, frameHostTimestamp - start >= Self.motionInterruptionGraceSeconds)
                }
                staleMotionStartHostTimestamp = frameHostTimestamp
                return (true, false)
            }
            if staleState.first || staleState.failed {
                recordFailure(HorizonLockProcessingError.motionNotReady)
            }
            if staleState.failed {
                lock.withLock { pipeline.nilMotionStale += 1 }
                publishReadiness(.failed)
                // Motion went stale past the grace window. Keep the preview
                // alive with the uncorrected frame instead of returning nil,
                // which froze the preview until motion recovered (often never
                // while the phone stayed still).
                return fallbackFrame(sampleBuffer)
            }
            let held = lock.withLock { lastTransform }
            heldRotationDegrees = held?.heldRotationDegrees(rollEnabled: rollEnabled) ?? 0
            // HZHELD1031: a held rotation without its zoom exposed the frame corners (clamped edge
            // pixels, i.e. stretched borders) for as long as the motion sample was missing.
            heldZoom = held?.zoom ?? 1
            heldCropScale = held?.cropScale ?? HorizonLockGeometry.fixedCropScale(
                width: width,
                height: height,
                maximumCorrectionDegrees: filter.cropMaximumDegrees
            )
        }

        lock.lock()
        // Frames captured before a cardinal boundary were already re-oriented
        // by the capture connection with the previous mapping, so they keep
        // using it. Dropping them froze the preview and starved the writer.
        let mapping: HorizonLockFrameOrientation
        if let boundary = orientationEffectiveHostTimestamp,
           frameHostTimestamp < boundary,
           let previousOrientation {
            mapping = previousOrientation
            pipeline.orientationHeldFrames += 1
        } else {
            mapping = orientation
        }
        var rawTransform: HorizonLockTransform
        if let heldRotationDegrees, let heldCropScale {
            pipeline.passthrough += 1
            rawTransform = HorizonLockTransform(
                presentationTimestamp: presentationTimestamp,
                hostTimestamp: frameHostTimestamp,
                rotationDegrees: heldRotationDegrees,
                cropScale: heldCropScale,
                zoom: heldZoom,
                sourceWidth: width,
                sourceHeight: height
            )
        } else {
            // `measuredRoll` is non-nil whenever no held correction was built.
            let mappedRollRadians = mapping.opticalRollRadians(from: measuredRoll ?? 0)
            lastMeasuredRollDegrees = mappedRollRadians * 180 / .pi
            rawTransform = filter.transform(
                rollRadians: mappedRollRadians,
                timestamp: frameHostTimestamp,
                width: width,
                height: height
            )
        }
        lock.unlock()
        syncMonitor?.submit(
            source, hostTime: frameHostTimestamp,
            exposureSeconds: exposureSeconds ?? 0, appliedRoll: measuredRoll
        )
        // When translation stabilization is on, ensure the crop is at least the
        // shake strength's crop (5% / 10% / 15%). If roll is also on and needs a
        // larger crop, the larger one wins — one composed crop serves both.
        if translationEnabled, shakeCropScale > rawTransform.cropScale {
            rawTransform = rawTransform.applyingShakeCrop(shakeCropScale)
        }
        // HZSEIS1024: restored from STBOF1015A behind the translation flag.
        let stabOffset: (x: Double, y: Double)
        if translationEnabled {
            stabOffset = lock.withLock { () -> (x: Double, y: Double) in
                let rate = timeline.rotationRate(at: frameHostTimestamp,
                    maximumExtrapolationSeconds: Self.maximumMotionExtrapolationSeconds)
                lastRotationRateAvailable = rate != nil
                let off = stabilizer.offset(
                    timestamp: frameHostTimestamp, rotationRate: rate,
                    sourceWidth: rawTransform.sourceWidth, sourceHeight: rawTransform.sourceHeight,
                    cropScale: rawTransform.cropScale, rotationDegrees: rawTransform.rotationDegrees,
                    fieldOfViewDegrees: stabilizationFieldOfView, zoomFactor: stabilizationZoom,
                    baseRotationDegrees: mapping.baseRotationDegrees, mirrored: mapping.isMirrored
                )
                lastStabOffsetX = off.x
                lastStabOffsetY = off.y
                return off
            }
        } else {
            lock.withLock {
                lastRotationRateAvailable = false
                lastStabOffsetX = 0
                lastStabOffsetY = 0
            }
            stabOffset = (0, 0)
        }
        // The render path (Metal shader and Core Image) applies a positive
        // angle in the opposite screen direction from what the angle filter
        // intends: the Metal shader flips the destination row into y-up space
        // and then samples with R(-angle), while the filter's target is
        // expressed for a y-down screen. Negating here makes the baked rotation
        // oppose the device roll (verified on device: the horizon now holds
        // level instead of rotating with the phone).
        let transform = rawTransform.forRenderer(
            presentationTimestamp: presentationTimestamp,
            rollEnabled: rollEnabled,
            translationX: stabOffset.x,
            translationY: stabOffset.y
        )
        let renderStart = ProcessInfo.processInfo.systemUptime
        guard let rendered = render(source, transform: transform),
              let output = makeSampleBuffer(rendered, matching: sampleBuffer) else {
            recordFailure(HorizonLockProcessingError.renderFailed)
            lock.withLock { pipeline.nilRenderFailed += 1 }
            // Never drop the frame on a render failure: returning nil starves
            // the preview sink and freezes the viewfinder permanently. Hand the
            // original (uncorrected) frame through so the preview keeps moving
            // while the transient render error clears.
            return fallbackFrame(sampleBuffer)
        }
        let previousRotationDegrees = lock.withLock { () -> Double? in
            let previous = lastTransform?.rotationDegrees
            lastTransform = transform
            pipeline.rendered += 1
            renderedFramesSinceStart += 1
            return previous
        }
        recordProcessingMetrics(
            transform,
            renderSeconds: ProcessInfo.processInfo.systemUptime - renderStart,
            // Wrapped so a legitimate full-turn restart is not reported as a
            // 360-degree correction jump.
            correctionDeltaDegrees: Self.shortestDegrees(
                transform.rotationDegrees - (previousRotationDegrees ?? transform.rotationDegrees)
            )
        )
        return HorizonLockFrame(sampleBuffer: output, transform: transform)
    }

    private func recordProcessingMetrics(
        _ transform: HorizonLockTransform,
        renderSeconds: Double,
        correctionDeltaDegrees: Double
    ) {
        let emission: (metrics: [String: String], path: [String: String])? = lock.withLock {
            pipeline.renderSeconds.append(renderSeconds)
            if pipeline.renderSeconds.count > Self.renderTimingRingCapacity {
                pipeline.renderSeconds.removeFirst(
                    pipeline.renderSeconds.count - Self.renderTimingRingCapacity
                )
            }
            guard let start = pipelineWindowStart else {
                pipelineWindowStart = transform.hostTimestamp
                pipeline = PipelineWindow()
                return nil
            }
            let elapsed = transform.hostTimestamp - start
            guard elapsed >= 1 else { return nil }
            let window = pipeline
            let deliveredFrames = window.rendered + window.passthrough
            let renderedFrames = max(1, window.rendered)
            let gravity: SIMD3<Double>? = latestMotionSample?.gravity
            let gravityText = gravity.map { "\($0.x),\($0.y),\($0.z)" } ?? "none"
            let dimensions = transform.outputDimensions
            let sortedRenderSeconds = window.renderSeconds.sorted()
            let metrics: [String: String] = [
                "mode": mode.rawValue,
                "host_timestamp": String(transform.hostTimestamp),
                "motion_timestamp": latestMotionSample.map { String($0.hostTimestamp) } ?? "none",
                "motion_alignment": lastMotionAlignment,
                "capture_offset_ms": String(lastCaptureOffsetSeconds * 1000),
                "exposure_ms": lastExposureSeconds.map { String($0 * 1000) } ?? "none",
                "roll_extrapolated_ms": String(lastRollExtrapolatedSeconds * 1000),
                "sync_base_ms": syncMonitor?.baseOffsetSeconds.map { String($0 * 1000) } ?? "estimated",
                "motion_roll": latestMotionSample.map { String($0.rollRadians) } ?? "none",
                "gravity": gravityText,
                "rotation_degrees": String(transform.rotationDegrees),
                "correction_delta_degrees": String(correctionDeltaDegrees),
                "measured_roll_degrees": lastMeasuredRollDegrees.map { String($0) } ?? "none",
                "accumulated_roll_degrees": String(filter.accumulatedRollDegrees),
                "gravity_gate": motionSource.gravityGateDiagnostics,
                "base_degrees": String(orientation.baseRotationDegrees),
                "sensor_cardinal": latestSensorCardinalDegrees.map { String($0) } ?? "unresolved",
                "output": "\(dimensions.width)x\(dimensions.height)",
                // IP18ALL1107: the input raster, to tell a small source from a large crop.
                "source": "\(transform.sourceWidth)x\(transform.sourceHeight)",
                "crop_scale": String(transform.cropScale),
                "stab_offset": "\(lastStabOffsetX),\(lastStabOffsetY)",
                "rate_available": String(lastRotationRateAvailable),
                "rotation_rate": latestMotionSample?.rotationRate.map { "\($0.x),\($0.y),\($0.z)" } ?? "none",
                "output_pixel_format": String(lastOutputPixelFormat),
                "fps": String(Double(deliveredFrames) / elapsed),
                "render_ms": String(
                    window.renderSeconds.reduce(0, +) * 1000 / Double(renderedFrames)
                )
            ]
            let path: [String: String] = [
                "mode": mode.rawValue,
                "frames_total": String(deliveredFrames),
                "frames_rendered": String(window.rendered),
                "frames_passthrough": String(window.passthrough),
                "nil_not_started": String(window.nilNotStarted),
                "nil_source_failed": String(window.nilSourceFailed),
                "nil_invalid_frame": String(window.nilInvalidFrame),
                "nil_motion_stale": String(window.nilMotionStale),
                "orientation_held_frames": String(window.orientationHeldFrames),
                "nil_render_failed": String(window.nilRenderFailed),
                "p50_render_ms": String(Self.percentile(sortedRenderSeconds, 0.5) * 1000),
                "p95_render_ms": String(Self.percentile(sortedRenderSeconds, 0.95) * 1000),
                "alloc_ms": String(window.allocationSeconds * 1000 / Double(renderedFrames)),
                "ci_render_ms": String(window.ciRenderSeconds * 1000 / Double(renderedFrames)),
                "metal_render_ms": String(window.metalRenderSeconds * 1000 / Double(max(1, window.metalFrames))),
                "metal_frames": String(window.metalFrames),
                "metal_fallbacks": String(window.metalFallbacks),
                "format_desc_ms": String(window.formatSeconds * 1000 / Double(renderedFrames)),
                "sample_buffer_ms": String(window.sampleBufferSeconds * 1000 / Double(renderedFrames)),
                "last_rotation_degrees": String(transform.rotationDegrees),
                "last_base_degrees": String(orientation.baseRotationDegrees)
            ]
            pipelineWindowStart = transform.hostTimestamp
            pipeline = PipelineWindow()
            return (metrics, path)
        }
        guard let emission else { return }
        CameraDiagnostics.shared.record("horizon_lock_frame_metrics", fields: emission.metrics)
        CameraDiagnostics.shared.record("horizon_lock_frame_path", fields: emission.path)
    }

    private static func percentile(_ sortedSeconds: [Double], _ fraction: Double) -> Double {
        guard !sortedSeconds.isEmpty else { return 0 }
        let index = Int((Double(sortedSeconds.count - 1) * fraction).rounded())
        return sortedSeconds[min(max(0, index), sortedSeconds.count - 1)]
    }

    private func render(
        _ source: CVPixelBuffer,
        transform: HorizonLockTransform
    ) -> CVPixelBuffer? {
        let dimensions = transform.outputDimensions
        // Match the destination to the delivered capture format. Live SDR video
        // arrives as 420f, so a fixed 32BGRA destination forced a YUV -> BGRA
        // conversion here and a BGRA -> YUV conversion again inside the writer.
        let pixelFormat = CVPixelBufferGetPixelFormatType(source)
        let allocationStart = ProcessInfo.processInfo.systemUptime
        guard dimensions.isValid,
              let destination = makePixelBuffer(
                width: dimensions.width,
                height: dimensions.height,
                pixelFormat: pixelFormat
              ) else {
            recordFailure(HorizonLockProcessingError.pixelBufferAllocationFailed)
            return nil
        }
        let allocationSeconds = ProcessInfo.processInfo.systemUptime - allocationStart
        // LUTLIVE1101: the Metal leveling shader has no colour cube, so a graded take renders in
        // Core Image, where the cube and the leveling fuse into one pass.
        let (lut, liveGrader) = lock.withLock { (liveLUT, self.liveGrader) }
        if lut != nil, let liveGrader {
            let metalStart = ProcessInfo.processInfo.systemUptime
            let placement = LiveLUTMetalGrader.Placement(
                rotationDegrees: transform.rotationDegrees, zoom: transform.zoom,
                translationX: transform.translationX, translationY: transform.translationY)
            if liveGrader.render(source: source, destination: destination, placement: placement,
                                 faces: liveGrader.liveFaces(in: source), faceColors: liveGrader.liveFaceColors) {
                let metalSeconds = ProcessInfo.processInfo.systemUptime - metalStart
                copyPropagatedAttachments(
                    from: source,
                    to: destination,
                    signature: "\(CVPixelBufferGetWidth(source))x\(CVPixelBufferGetHeight(source)):\(pixelFormat)"
                )
                lock.withLock {
                    pipeline.allocationSeconds += allocationSeconds
                    pipeline.metalRenderSeconds += metalSeconds
                    pipeline.metalFrames += 1
                    lastOutputPixelFormat = pixelFormat
                    liveLUTGraded += 1
                }
                return destination
            }
            lock.withLock { pipeline.metalFallbacks += 1 }
        }
        if lut == nil, let metalRenderer {
            let metalStart = ProcessInfo.processInfo.systemUptime
            if metalRenderer.render(
                source: source,
                destination: destination,
                rotationDegrees: transform.rotationDegrees,
                zoom: transform.zoom,
                translationX: transform.translationX,
                translationY: transform.translationY
            ) {
                let metalSeconds = ProcessInfo.processInfo.systemUptime - metalStart
                copyPropagatedAttachments(
                    from: source,
                    to: destination,
                    signature: "\(CVPixelBufferGetWidth(source))x\(CVPixelBufferGetHeight(source)):\(pixelFormat)"
                )
                lock.withLock {
                    pipeline.allocationSeconds += allocationSeconds
                    pipeline.metalRenderSeconds += metalSeconds
                    pipeline.metalFrames += 1
                    lastOutputPixelFormat = pixelFormat
                }
                return destination
            }
            // Anything the Metal path cannot serve keeps the Core Image frame
            // rather than a wrong one.
            lock.withLock { pipeline.metalFallbacks += 1 }
        }
        let extent = CGRect(
            x: 0,
            y: 0,
            width: dimensions.width,
            height: dimensions.height
        )
        guard let image = transformedImage(source, transform: transform, lut: lut) else {
            return nil
        }
        // A bi-planar destination carries its own YCbCr matrix, so Core Image
        // must derive the conversion from the buffer instead of an RGB space.
        let colorSpace: CGColorSpace? = Self.isBiPlanarYUV(pixelFormat)
            ? nil
            : CVImageBufferGetColorSpace(source)?.takeUnretainedValue()
                ?? CGColorSpace(name: CGColorSpace.sRGB)
        let renderStart = ProcessInfo.processInfo.systemUptime
        context.render(image, to: destination, bounds: extent, colorSpace: colorSpace)
        let ciRenderSeconds = ProcessInfo.processInfo.systemUptime - renderStart
        copyPropagatedAttachments(
            from: source,
            to: destination,
            signature: "\(CVPixelBufferGetWidth(source))x\(CVPixelBufferGetHeight(source)):\(pixelFormat)"
        )
        lock.withLock {
            pipeline.allocationSeconds += allocationSeconds
            pipeline.ciRenderSeconds += ciRenderSeconds
            lastOutputPixelFormat = pixelFormat
            if lut != nil { liveLUTGraded += 1 }
        }
        return destination
    }

    /// The uncorrected frame handed on when leveling cannot run. While a live LUT is set the frame
    /// is still graded (LUTLIVE1101), so a take never mixes graded and ungraded frames; only a
    /// failed render leaves it ungraded, and that is counted.
    private func fallbackFrame(_ sampleBuffer: CMSampleBuffer) -> HorizonLockFrame {
        let passthrough = Self.passthroughFrame(sampleBuffer)
        guard let lut = lock.withLock({ liveLUT }) else { return passthrough }
        guard let source = CMSampleBufferGetImageBuffer(sampleBuffer),
              let image = Self.graded(CIImage(cvPixelBuffer: source), source: source, lut: lut) else {
            lock.withLock { liveLUTMissed += 1 }
            return passthrough
        }
        let pixelFormat = CVPixelBufferGetPixelFormatType(source)
        guard let destination = makePixelBuffer(
            width: CVPixelBufferGetWidth(source),
            height: CVPixelBufferGetHeight(source),
            pixelFormat: pixelFormat
        ) else {
            lock.withLock { liveLUTMissed += 1 }
            return passthrough
        }
        let colorSpace: CGColorSpace? = Self.isBiPlanarYUV(pixelFormat)
            ? nil
            : CVImageBufferGetColorSpace(source)?.takeUnretainedValue()
                ?? CGColorSpace(name: CGColorSpace.sRGB)
        context.render(image, to: destination, bounds: image.extent, colorSpace: colorSpace)
        copyPropagatedAttachments(
            from: source,
            to: destination,
            signature: "\(CVPixelBufferGetWidth(source))x\(CVPixelBufferGetHeight(source)):\(pixelFormat)"
        )
        guard let output = makeSampleBuffer(destination, matching: sampleBuffer) else {
            lock.withLock { liveLUTMissed += 1 }
            return passthrough
        }
        lock.withLock { liveLUTGraded += 1 }
        return HorizonLockFrame(sampleBuffer: output, transform: passthrough.transform)
    }

    /// LUTLIVE1101: the same full-frame grade the deferred LUT export applies
    /// (CameraLUTVideoProcessor), evaluated in the source's colour contract.
    private static func graded(_ image: CIImage, source: CVPixelBuffer, lut: HorizonLiveLUT) -> CIImage? {
        CameraLUTRenderer.filteredImage(
            image,
            item: lut.item,
            intensity: lut.intensity,
            colorContract: CameraVideoColorProfile.read(from: source).colorContract,
            preparedCubeData: lut.prepared,
            division: .off   // LUTSOKCHO1130: frames are not divided
        )
    }

    /// Applies the fixed crop and the per-frame rotation. The source is reduced
    /// to the region that can map into the output first, so Core Image samples
    /// only the pixels it needs, and a level frame skips the rotation entirely.
    private func transformedImage(
        _ source: CVPixelBuffer,
        transform: HorizonLockTransform,
        lut: HorizonLiveLUT? = nil
    ) -> CIImage? {
        var sourceImage = CIImage(cvPixelBuffer: source)
        // LUTLIVE1101: grade the sensor image first; the crop and rotation below only move pixels.
        if let lut {
            guard let graded = Self.graded(sourceImage, source: source, lut: lut) else { return nil }
            sourceImage = graded
        }
        let dimensions = transform.outputDimensions
        guard dimensions.isValid else { return sourceImage }
        if abs(transform.rotationDegrees) < Self.levelRotationToleranceDegrees,
           abs(transform.zoom - 1) < 0.000_001,
           abs(transform.translationX) < 0.000_001, abs(transform.translationY) < 0.000_001 {
            let crop = CGRect(
                x: (CGFloat(transform.sourceWidth) - CGFloat(dimensions.width)) / 2,
                y: (CGFloat(transform.sourceHeight) - CGFloat(dimensions.height)) / 2,
                width: CGFloat(dimensions.width),
                height: CGFloat(dimensions.height)
            )
            return sourceImage
                .cropped(to: crop)
                .transformed(by: CGAffineTransform(
                    translationX: -crop.minX,
                    y: -crop.minY
                ))
        }
        let radians = transform.rotationDegrees * .pi / 180
        let samplingRegion = Self.samplingRegion(
            sourceWidth: transform.sourceWidth,
            sourceHeight: transform.sourceHeight,
            outputWidth: dimensions.width,
            outputHeight: dimensions.height,
            radians: radians,
            zoom: transform.zoom
        )
        return sourceImage
            .cropped(to: samplingRegion.offsetBy(dx: transform.translationX, dy: transform.translationY)
                .intersection(sourceImage.extent))
            .transformed(by: transform.affineTransform)
    }

    /// The source region that can land inside the output raster, with a small
    /// margin for bilinear sampling at the edges.
    private static func samplingRegion(
        sourceWidth: Int,
        sourceHeight: Int,
        outputWidth: Int,
        outputHeight: Int,
        radians: Double,
        zoom: Double = 1
    ) -> CGRect {
        let sourceBounds = CGRect(
            x: 0,
            y: 0,
            width: CGFloat(sourceWidth),
            height: CGFloat(sourceHeight)
        )
        let affine = CGAffineTransform(
            translationX: CGFloat(outputWidth) / 2,
            y: CGFloat(outputHeight) / 2
        )
        .scaledBy(x: CGFloat(zoom), y: CGFloat(zoom))
        .rotated(by: CGFloat(radians))
        .translatedBy(x: -CGFloat(sourceWidth) / 2, y: -CGFloat(sourceHeight) / 2)
        let outputBounds = CGRect(
            x: 0,
            y: 0,
            width: CGFloat(outputWidth),
            height: CGFloat(outputHeight)
        )
        let margin: CGFloat = 2
        let needed = outputBounds.applying(affine.inverted())
            .insetBy(dx: -margin, dy: -margin)
        let clipped = needed.intersection(sourceBounds)
        return clipped.isNull || clipped.isEmpty ? sourceBounds : clipped
    }

    private static func isBiPlanarYUV(_ pixelFormat: OSType) -> Bool {
        pixelFormat == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
            || pixelFormat == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
            || pixelFormat == kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
    }

    private func makePixelBuffer(
        width: Int,
        height: Int,
        pixelFormat: OSType
    ) -> CVPixelBuffer? {
        let signature = "\(width)x\(height):\(pixelFormat)"
        if poolSignature != signature {
            // D5: a source format whose pool could not be made goes straight to BGRA after a few tries.
            if poolFailureGate.isBlocked(signature) {
                return pixelFormat != kCVPixelFormatType_32BGRA
                    ? makePixelBuffer(width: width, height: height, pixelFormat: kCVPixelFormatType_32BGRA)
                    : nil
            }
            // Four buffers keep the capture queue fed while the previous frame
            // is still in flight through Core Image and the writer.
            let minimumCount = 4
            var pool: CVPixelBufferPool?
            let status = CVPixelBufferPoolCreate(
                kCFAllocatorDefault,
                [kCVPixelBufferPoolMinimumBufferCountKey as String: minimumCount] as CFDictionary,
                [
                    kCVPixelBufferPixelFormatTypeKey as String: pixelFormat,
                    kCVPixelBufferWidthKey as String: width,
                    kCVPixelBufferHeightKey as String: height,
                    kCVPixelBufferIOSurfacePropertiesKey as String: [:]
                ] as CFDictionary,
                &pool
            )
            if status != kCVReturnSuccess || pool == nil {
                if poolFailureGate.recordFailure(signature) {
                    CameraDiagnostics.shared.record("horizon_pool_creation_gave_up", fields: ["signature": signature])
                }
            } else {
                poolFailureGate.recordSuccess()
            }
            if (status != kCVReturnSuccess || pool == nil),
               pixelFormat != kCVPixelFormatType_32BGRA {
                // Keep the frame rather than losing it when a device cannot
                // allocate the source format as a render destination.
                return makePixelBuffer(
                    width: width,
                    height: height,
                    pixelFormat: kCVPixelFormatType_32BGRA
                )
            }
            guard status == kCVReturnSuccess, let pool else { return nil }
            pixelBufferPool = pool
            poolSignature = signature
        }
        var pixelBuffer: CVPixelBuffer?
        guard let pixelBufferPool,
              CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pixelBufferPool, &pixelBuffer)
                == kCVReturnSuccess else { return nil }
        return pixelBuffer
    }

    private func makeSampleBuffer(
        _ pixelBuffer: CVPixelBuffer,
        matching source: CMSampleBuffer
    ) -> CMSampleBuffer? {
        let formatStart = ProcessInfo.processInfo.systemUptime
        // The output raster and format are fixed for the whole session, so the
        // format description is created once instead of on every frame.
        let signature = "\(CVPixelBufferGetWidth(pixelBuffer))"
            + "x\(CVPixelBufferGetHeight(pixelBuffer))"
            + ":\(CVPixelBufferGetPixelFormatType(pixelBuffer))"
        var format = lock.withLock { () -> CMVideoFormatDescription? in
            formatDescriptionSignature == signature ? formatDescription : nil
        }
        if format == nil {
            var created: CMVideoFormatDescription?
            guard CMVideoFormatDescriptionCreateForImageBuffer(
                allocator: kCFAllocatorDefault,
                imageBuffer: pixelBuffer,
                formatDescriptionOut: &created
            ) == noErr,
            let created else { return nil }
            lock.withLock {
                formatDescription = created
                formatDescriptionSignature = signature
            }
            format = created
        }
        guard let format else { return nil }
        let formatSeconds = ProcessInfo.processInfo.systemUptime - formatStart
        var timing = CMSampleTimingInfo(
            duration: CMSampleBufferGetDuration(source),
            presentationTimeStamp: CMSampleBufferGetPresentationTimeStamp(source),
            decodeTimeStamp: CMSampleBufferGetDecodeTimeStamp(source)
        )
        var sampleBuffer: CMSampleBuffer?
        let sampleBufferStart = ProcessInfo.processInfo.systemUptime
        guard CMSampleBufferCreateReadyWithImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: pixelBuffer,
            formatDescription: format,
            sampleTiming: &timing,
            sampleBufferOut: &sampleBuffer
        ) == noErr, let sampleBuffer else { return nil }
        // The pixel buffer came from this processor's own pool, so preview
        // consumers may retain it instead of copying it.
        CMSetAttachment(
            sampleBuffer,
            key: Self.appOwnedBufferAttachmentKey as CFString,
            value: kCFBooleanTrue,
            attachmentMode: kCMAttachmentMode_ShouldPropagate
        )
        lock.withLock {
            pipeline.formatSeconds += formatSeconds
            pipeline.sampleBufferSeconds += ProcessInfo.processInfo.systemUptime - sampleBufferStart
        }
        return sampleBuffer
    }

    private static func shortestAngle(_ radians: Double) -> Double {
        var value = radians.truncatingRemainder(dividingBy: 2 * .pi)
        if value > .pi { value -= 2 * .pi }
        if value < -.pi { value += 2 * .pi }
        return value
    }

    /// Wraps the original capture buffer as an identity Horizon Lock frame so
    /// the preview/writer path keeps receiving frames when the processor cannot
    /// produce a corrected one (motion unavailable/stale/starting). Returning
    /// nil in those cases froze the live preview, because
    /// CameraVideoDataMultiplexer forwards nothing downstream on nil.
    private static func passthroughFrame(_ sampleBuffer: CMSampleBuffer) -> HorizonLockFrame {
        let timestamp = CMTimeGetSeconds(
            CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        )
        let transform = HorizonLockTransform(
            presentationTimestamp: timestamp,
            hostTimestamp: timestamp,
            rotationDegrees: 0,
            cropScale: 1,
            sourceWidth: 0,
            sourceHeight: 0
        )
        return HorizonLockFrame(sampleBuffer: sampleBuffer, transform: transform)
    }

    private static func shortestDegrees(_ degrees: Double) -> Double {
        shortestAngle(degrees * .pi / 180) * 180 / .pi
    }

    /// Colour and geometry attachments are constant for a whole capture format,
    /// so the propagatable set is read once per format instead of allocating a
    /// fresh dictionary on every frame. Geometry keys stay excluded because the
    /// rendered raster is a different size than the source.
    private func copyPropagatedAttachments(
        from source: CVPixelBuffer,
        to destination: CVPixelBuffer,
        signature: String
    ) {
        if propagatedAttachmentsSignature != signature {
            propagatedAttachments = CVBufferCopyAttachments(source, .shouldPropagate)
                as? [String: Any]
            propagatedAttachmentsSignature = signature
        }
        guard let attachments = propagatedAttachments else { return }
        for (key, value) in attachments {
            if key == kCVImageBufferCleanApertureKey as String
                || key == kCVImageBufferPreferredCleanApertureKey as String
                || key == kCVImageBufferDisplayDimensionsKey as String
                || key == kCVImageBufferDisplayMaskRectangleKey as String { continue }
            CVBufferSetAttachment(destination, key as CFString, value as CFTypeRef, .shouldPropagate)
        }
    }

    private func recordFailure(_ error: HorizonLockProcessingError) {
        CameraDiagnostics.shared.record(error: error, event: "horizon_lock_frame_processing_failed")
    }

    private func handleMotionReadiness(_ state: HorizonLockMotionReadiness) {
        switch state {
        case .stopped:
            publishReadiness(.stopped)
        case .unavailable:
            publishReadiness(.unavailable)
        case .starting:
            let isStarted = lock.withLock { started }
            if isStarted { publishReadiness(.starting) }
        case .ready:
            let isStarted = lock.withLock { started }
            if isStarted { publishReadiness(.ready) }
        case .failed:
            publishReadiness(.failed)
        }
    }

    private func publishReadiness(_ state: HorizonLockMotionReadiness) {
        let observer = lock.withLock { () -> (@Sendable (HorizonLockMotionReadiness) -> Void)? in
            if state == .failed || state == .unavailable || state == .stopped {
                started = false
            }
            guard motionReadiness != state else { return nil }
            motionReadiness = state
            return readinessObserver
        }
        observer?(state)
    }

    /// The frame's exposure time from its Exif attachment, or nil when the camera did not attach one.
    static func exposureSeconds(of sampleBuffer: CMSampleBuffer) -> Double? {
        let exif = CMGetAttachment(sampleBuffer, key: kCGImagePropertyExifDictionary, attachmentModeOut: nil)
            as? [String: Any]
        let metadata = CMGetAttachment(sampleBuffer, key: "MetadataDictionary" as CFString, attachmentModeOut: nil)
            as? [String: Any]
        let value = exif?[kCGImagePropertyExifExposureTime as String] ?? metadata?["ExposureTime"]
        guard let seconds = (value as? NSNumber)?.doubleValue, seconds.isFinite, seconds > 0 else { return nil }
        return seconds
    }

    /// The attachment keys a camera frame carries, recorded once per start to see where exposure lives.
    static func attachmentKeys(of sampleBuffer: CMSampleBuffer) -> String {
        var keys: [String] = []
        if let all = CMCopyDictionaryOfAttachments(allocator: nil, target: sampleBuffer,
                                                   attachmentMode: kCMAttachmentMode_ShouldPropagate) as? [String: Any] {
            keys += all.keys.map { "propagate:\($0)" }
        }
        if let all = CMCopyDictionaryOfAttachments(allocator: nil, target: sampleBuffer,
                                                   attachmentMode: kCMAttachmentMode_ShouldNotPropagate) as? [String: Any] {
            keys += all.keys.map { "local:\($0)" }
        }
        if let metadata = CMGetAttachment(sampleBuffer, key: "MetadataDictionary" as CFString, attachmentModeOut: nil)
            as? [String: Any] {
            keys += metadata.keys.prefix(40).map { "metadata:\($0)" }
        }
        return keys.sorted().joined(separator: ",")
    }

    private func hostTimestamp(for presentationTime: CMTime) -> Double? {
        guard presentationTime.isNumeric else { return nil }
        if let captureClock {
            let converted = CMSyncConvertTime(
                presentationTime,
                from: captureClock,
                to: CMClockGetHostTimeClock()
            )
            let seconds = CMTimeGetSeconds(converted)
            if converted.isNumeric, seconds.isFinite { return seconds }
            return nil
        }
        let seconds = CMTimeGetSeconds(presentationTime)
        return seconds.isFinite ? seconds : nil
    }
}

/// LUTLIVE1101: a take's full-frame LUT, prepared once when the take starts.
struct HorizonLiveLUT: @unchecked Sendable {
    let item: CameraLUTItem
    let intensity: Double
    let prepared: CameraPreparedLUTCube?
}
