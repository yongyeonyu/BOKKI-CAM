@preconcurrency import AVFoundation
import CoreImage
import CoreMedia
import CoreVideo
import Foundation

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
    private let lock = NSLock()
    private let mode: HorizonLockMode
    private let motionSource: HorizonLockMotionSource
    private let timeline = HorizonLockMotionTimeline()
    private let context: CIContext
    private let captureClock: CMClock?
    private var filter: HorizonLockAngleFilter
    private var pixelBufferPool: CVPixelBufferPool?
    private var poolSignature: String?
    private var started = false
    private var motionReadiness: HorizonLockMotionReadiness = .stopped
    private var readinessObserver: (@Sendable (HorizonLockMotionReadiness) -> Void)?
    private var lastTransform: HorizonLockTransform?
    private var orientation = HorizonLockFrameOrientation()
    private var latestSensorCardinalDegrees: Double?
    private var latestMotionSample: HorizonLockMotionSample?
    private var orientationEffectiveHostTimestamp: Double?
    private var motionReferenceEffectiveHostTimestamp: Double?
    private var staleMotionStartHostTimestamp: Double?
    private var diagnosticWindowStart: Double?
    private var diagnosticFrameCount = 0
    private var diagnosticRenderSeconds = 0.0
    private static let maximumMotionExtrapolationSeconds = 0.25
    private static let motionInterruptionGraceSeconds = 0.5

    init(
        mode: HorizonLockMode,
        motionSource: HorizonLockMotionSource = CoreMotionHorizonLockSource(),
        context: CIContext = CIContext(options: [.cacheIntermediates: false]),
        captureClock: CMClock? = nil
    ) {
        self.mode = mode
        self.motionSource = motionSource
        self.context = context
        self.captureClock = captureClock
        filter = HorizonLockAngleFilter(mode: mode)
    }

    var isAvailable: Bool { motionSource.isAvailable }

    var modeValue: HorizonLockMode { mode }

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

    var latestTransform: HorizonLockTransform? {
        lock.withLock { lastTransform }
    }

    /// A sensor-derived cardinal direction, or nil until gravity can resolve it.
    var sensorCardinalDegrees: Double? {
        lock.withLock { latestSensorCardinalDegrees }
    }

    func setOrientation(
        baseRotationDegrees: Double,
        mirrored: Bool,
        effectiveHostTimestamp: Double? = nil
    ) {
        let rebased = motionSource.setFallbackRollRadians(baseRotationDegrees * .pi / 180)
        lock.withLock {
            if rebased {
                timeline.reset()
                filter.reset(mode: mode)
                motionReferenceEffectiveHostTimestamp = effectiveHostTimestamp
                    ?? ProcessInfo.processInfo.systemUptime
            }
            let updated = HorizonLockFrameOrientation(
                baseRotationDegrees: baseRotationDegrees,
                isMirrored: mirrored
            )
            if orientation != updated {
                filter.reset(mode: mode)
                orientation = updated
                orientationEffectiveHostTimestamp = effectiveHostTimestamp
            }
        }
    }

    @discardableResult
    func start() throws -> HorizonLockMotionReadiness {
        guard mode != .off else {
            stop()
            return .stopped
        }
        guard motionSource.isAvailable else {
            publishReadiness(.unavailable)
            throw HorizonLockProcessingError.motionUnavailable
        }
        stop()
        timeline.reset()
        lock.withLock {
            filter.reset(mode: mode)
            lastTransform = nil
            latestSensorCardinalDegrees = nil
            latestMotionSample = nil
            motionReferenceEffectiveHostTimestamp = nil
            staleMotionStartHostTimestamp = nil
            diagnosticWindowStart = nil
            diagnosticFrameCount = 0
            diagnosticRenderSeconds = 0
            started = true
        }
        publishReadiness(.starting)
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

    func stop() {
        motionSource.stop()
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
            if let cardinal = sample.sensorCardinalDegrees {
                latestSensorCardinalDegrees = cardinal
            }
            timeline.append(sample)
            return true
        }
        // Keep history in device coordinates. Mapping on insertion mixes two
        // coordinate frames when the preview changes portrait/landscape.
        guard accepted else { return }
        lock.withLock { staleMotionStartHostTimestamp = nil }
        let shouldPublishReady = lock.withLock {
            started && motionReadiness == .starting
        }
        if shouldPublishReady {
            publishReadiness(.ready)
        }
    }

    func process(_ sampleBuffer: CMSampleBuffer) -> HorizonLockFrame? {
        guard mode != .off else {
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
        guard lock.withLock({ started }) else { return nil }
        if motionSource.readiness == .failed {
            publishReadiness(.failed)
            recordFailure(HorizonLockProcessingError.motionStartFailed)
            return nil
        }
        guard let source = CMSampleBufferGetImageBuffer(sampleBuffer),
              CMSampleBufferGetNumSamples(sampleBuffer) > 0 else {
            recordFailure(HorizonLockProcessingError.invalidVideoFrame)
            return nil
        }
        let presentationTimestamp = CMTimeGetSeconds(
            CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        )
        guard presentationTimestamp.isFinite else {
            recordFailure(HorizonLockProcessingError.invalidVideoFrame)
            return nil
        }
        let width = CVPixelBufferGetWidth(source)
        let height = CVPixelBufferGetHeight(source)
        guard width > 0, height > 0 else {
            recordFailure(HorizonLockProcessingError.invalidVideoFrame)
            return nil
        }
        guard let frameHostTimestamp = hostTimestamp(
            for: CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        ) else {
            recordFailure(HorizonLockProcessingError.invalidVideoFrame)
            return nil
        }
        guard let rollRadians = timeline.rollRadians(
            at: frameHostTimestamp,
            maximumExtrapolationSeconds: Self.maximumMotionExtrapolationSeconds
        ) else {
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
                publishReadiness(.failed)
            }
            return nil
        }
        lock.withLock { staleMotionStartHostTimestamp = nil }

        lock.lock()
        if let boundary = orientationEffectiveHostTimestamp, frameHostTimestamp < boundary {
            lock.unlock()
            return nil
        }
        var transform = filter.transform(
            rollRadians: orientation.opticalRollRadians(from: rollRadians),
            timestamp: frameHostTimestamp,
            width: width,
            height: height
        )
        lock.unlock()
        transform = HorizonLockTransform(
            presentationTimestamp: presentationTimestamp,
            hostTimestamp: transform.hostTimestamp,
            rotationDegrees: transform.rotationDegrees,
            cropScale: transform.cropScale,
            sourceWidth: transform.sourceWidth,
            sourceHeight: transform.sourceHeight
        )
        let renderStart = ProcessInfo.processInfo.systemUptime
        guard let rendered = render(source, transform: transform),
              let output = makeSampleBuffer(rendered, matching: sampleBuffer) else {
            recordFailure(HorizonLockProcessingError.renderFailed)
            return nil
        }
        lock.withLock { lastTransform = transform }
        recordProcessingMetrics(transform, renderSeconds: ProcessInfo.processInfo.systemUptime - renderStart)
        return HorizonLockFrame(sampleBuffer: output, transform: transform)
    }

    private func recordProcessingMetrics(_ transform: HorizonLockTransform, renderSeconds: Double) {
        let fields: [String: String]? = lock.withLock {
            diagnosticFrameCount += 1
            diagnosticRenderSeconds += renderSeconds
            guard let start = diagnosticWindowStart else {
                diagnosticWindowStart = transform.hostTimestamp
                diagnosticFrameCount = 0
                diagnosticRenderSeconds = 0
                return nil
            }
            let elapsed = transform.hostTimestamp - start
            guard elapsed >= 1 else { return nil }
            let gravity: SIMD3<Double>? = latestMotionSample?.gravity
            let gravityText = gravity.map { "\($0.x),\($0.y),\($0.z)" } ?? "none"
            let dimensions = transform.outputDimensions
            let fields: [String: String] = [
                "mode": mode.rawValue,
                "host_timestamp": String(transform.hostTimestamp),
                "motion_timestamp": latestMotionSample.map { String($0.hostTimestamp) } ?? "none",
                "motion_roll": latestMotionSample.map { String($0.rollRadians) } ?? "none",
                "gravity": gravityText,
                "rotation_degrees": String(transform.rotationDegrees),
                "base_degrees": String(orientation.baseRotationDegrees),
                "sensor_cardinal": latestSensorCardinalDegrees.map { String($0) } ?? "unresolved",
                "output": "\(dimensions.width)x\(dimensions.height)",
                "fps": String(Double(diagnosticFrameCount) / elapsed),
                "render_ms": String(diagnosticRenderSeconds * 1000 / Double(diagnosticFrameCount))
            ]
            diagnosticWindowStart = transform.hostTimestamp
            diagnosticFrameCount = 0
            diagnosticRenderSeconds = 0
            return fields
        }
        if let fields { CameraDiagnostics.shared.record("horizon_lock_frame_metrics", fields: fields) }
    }

    private func render(
        _ source: CVPixelBuffer,
        transform: HorizonLockTransform
    ) -> CVPixelBuffer? {
        let dimensions = transform.outputDimensions
        guard dimensions.isValid,
              let destination = makePixelBuffer(
                width: dimensions.width,
                height: dimensions.height
              ) else {
            recordFailure(HorizonLockProcessingError.pixelBufferAllocationFailed)
            return nil
        }
        let extent = CGRect(
            x: 0,
            y: 0,
            width: dimensions.width,
            height: dimensions.height
        )
        let image = CIImage(cvPixelBuffer: source)
            .transformed(by: transform.affineTransform)
        let colorSpace = CVImageBufferGetColorSpace(source)?.takeUnretainedValue()
            ?? CGColorSpace(name: CGColorSpace.sRGB)
        context.render(image, to: destination, bounds: extent, colorSpace: colorSpace)
        copyPropagatedAttachments(from: source, to: destination)
        return destination
    }

    private func makePixelBuffer(width: Int, height: Int) -> CVPixelBuffer? {
        let signature = "\(width)x\(height):\(kCVPixelFormatType_32BGRA)"
        if poolSignature != signature {
            var pool: CVPixelBufferPool?
            let status = CVPixelBufferPoolCreate(
                kCFAllocatorDefault,
                [kCVPixelBufferPoolMinimumBufferCountKey as String: 2] as CFDictionary,
                [
                    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                    kCVPixelBufferWidthKey as String: width,
                    kCVPixelBufferHeightKey as String: height,
                    kCVPixelBufferIOSurfacePropertiesKey as String: [:]
                ] as CFDictionary,
                &pool
            )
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
        var format: CMVideoFormatDescription?
        guard CMVideoFormatDescriptionCreateForImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: pixelBuffer,
            formatDescriptionOut: &format
        ) == noErr,
        let format else { return nil }
        var timing = CMSampleTimingInfo(
            duration: CMSampleBufferGetDuration(source),
            presentationTimeStamp: CMSampleBufferGetPresentationTimeStamp(source),
            decodeTimeStamp: CMSampleBufferGetDecodeTimeStamp(source)
        )
        var sampleBuffer: CMSampleBuffer?
        guard CMSampleBufferCreateReadyWithImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: pixelBuffer,
            formatDescription: format,
            sampleTiming: &timing,
            sampleBufferOut: &sampleBuffer
        ) == noErr else { return nil }
        return sampleBuffer
    }

    private func copyPropagatedAttachments(from source: CVPixelBuffer, to destination: CVPixelBuffer) {
        guard let attachments = CVBufferCopyAttachments(source, .shouldPropagate)
            as? [String: Any] else { return }
        for (key, value) in attachments {
            // Source display geometry is invalid after the native-pixel crop.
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
        // Some capture outputs already publish host-clock PTS values. Preserve
        // that verified domain without adding callback delivery latency.
        let seconds = CMTimeGetSeconds(presentationTime)
        return seconds.isFinite ? seconds : nil
    }
}
