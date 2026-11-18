import Accelerate
import CoreVideo
import Foundation
import SensorEngine
import Vision

/// HZSYNC1117: measures, while Horizon Lock runs, how far the picture really turned between frames
/// (Vision image registration on a small luma copy) and hands those turns to `HorizonLockSyncEstimator`.
/// The estimator's constant offset then times every frame's roll reading, and is kept per format so the
/// next take starts in sync.
///
/// Work stays off the frame thread: the frame thread only shrinks the luma plane (about 0.3 ms) when the
/// worker is idle, so a busy worker skips frames instead of delaying them.
final class HorizonLockSyncMonitor: @unchecked Sendable {
    static let maximumMeasurementsPerSecond = 20.0
    static let maximumPairGapSeconds = 0.12
    static let estimateIntervalSeconds = 1.0
    /// 512 px: on a Mac check (11/17) the turn read within 0.05° from 0.5° to 6°; at 256 px a 6° turn read 4.9°.
    static let thumbnailWidth = 512
    /// New confident estimates move the kept offset this far toward themselves.
    static let storedBlend = 0.4

    private struct Thumbnail {
        let buffer: CVPixelBuffer
        let hostTime: Double
        let exposure: Double
        let appliedRoll: Double?
    }

    private let queue = DispatchQueue(label: "com.taption.shotguide.horizon-sync", qos: .utility)
    private let lock = NSLock()
    private let defaults: UserDefaults
    private let roll: @Sendable (Double) -> Double?
    private var busy = false
    private var lastSubmittedHostTime: Double?
    private var lastFrameHostTime: Double?
    private var previous: Thumbnail?
    private var estimator = HorizonLockSyncEstimator()
    private var lastEstimateHostTime: Double?
    private var latestEstimate: HorizonLockSyncEstimator.Estimate?
    private var bestConfidentEstimate: HorizonLockSyncEstimator.Estimate?
    private var formatKey: String?
    /// The capturing camera (device type and position): sensors read out at different speeds, so each
    /// keeps its own offset.
    private var cameraIdentity = "unknown"
    private var storedBase: Double?
    private var intervals: [Double] = []
    private var measurements = 0
    private var registrationFailures = 0
    private var thumbnailFailures = 0
    private var measureSeconds = 0.0
    private var sourceSize = (width: 0, height: 0)
    private var pool: CVPixelBufferPool?
    private var poolSize = (width: 0, height: 0)

    init(defaults: UserDefaults = .standard, roll: @escaping @Sendable (Double) -> Double?) {
        self.defaults = defaults
        self.roll = roll
    }

    /// The measured constant offset for the running format: the kept value, or nil before any measurement.
    var baseOffsetSeconds: Double? { lock.withLock { storedBase } }

    /// Names the camera the frames come from. A different camera starts a new measurement.
    func setCamera(_ identity: String) {
        let changed = lock.withLock { () -> Bool in
            guard identity != cameraIdentity else { return false }
            cameraIdentity = identity
            return true
        }
        if changed { reset() }
    }

    func reset() {
        lock.withLock {
            previous = nil
            lastSubmittedHostTime = nil
            lastFrameHostTime = nil
            estimator.reset()
            lastEstimateHostTime = nil
            latestEstimate = nil
            bestConfidentEstimate = nil
            formatKey = nil
            storedBase = nil
            intervals.removeAll()
            measurements = 0
            registrationFailures = 0
            thumbnailFailures = 0
            measureSeconds = 0
        }
    }

    /// Called from the frame thread for every source frame (before leveling).
    func submit(_ source: CVPixelBuffer, hostTime: Double, exposureSeconds: Double, appliedRoll: Double?) {
        let accepted = lock.withLock { () -> Bool in
            // The same frame can reach the processor twice (preview and writer); count it once.
            if let lastFrame = lastFrameHostTime {
                guard hostTime > lastFrame else { return false }
                if intervals.count < 240 { intervals.append(hostTime - lastFrame) }
            }
            lastFrameHostTime = hostTime
            if let last = lastSubmittedHostTime,
               hostTime - last < 1 / Self.maximumMeasurementsPerSecond - 0.002 { return false }
            guard !busy else { return false }
            busy = true
            lastSubmittedHostTime = hostTime
            return true
        }
        guard accepted else { return }
        let width = CVPixelBufferGetWidth(source), height = CVPixelBufferGetHeight(source)
        updateFormat(width: width, height: height)
        guard let thumbnail = makeThumbnail(source) else {
            let first = lock.withLock { () -> Bool in
                busy = false
                thumbnailFailures += 1
                return thumbnailFailures == 1
            }
            if first {
                CameraDiagnostics.shared.record("horizon_sync_thumbnail_unavailable", fields: [
                    "pixel_format": String(CVPixelBufferGetPixelFormatType(source)),
                    "planes": String(CVPixelBufferGetPlaneCount(source))
                ])
            }
            return
        }
        let current = Thumbnail(buffer: thumbnail, hostTime: hostTime, exposure: exposureSeconds, appliedRoll: appliedRoll)
        queue.async { [self] in
            measure(current)
            lock.withLock { busy = false }
        }
    }

    /// One line for the end of a take (and every couple of seconds while recording).
    func report(final: Bool) -> [String: String] {
        lock.withLock {
            let shown = bestConfidentEstimate ?? latestEstimate
            func degrees(_ radians: Double?) -> String {
                radians.map { $0.isFinite ? String(format: "%.3f", $0 * 180 / .pi) : "none" } ?? "none"
            }
            return [
                "final": String(final),
                "format": formatKey ?? "unknown",
                "camera": cameraIdentity,
                "frame_rate": String(format: "%.2f", measuredFrameRate ?? 0),
                "measurements": String(measurements),
                "registration_failures": String(registrationFailures),
                "thumbnail_failures": String(thumbnailFailures),
                "measure_ms_avg": String(format: "%.2f", measurements > 0 ? measureSeconds / Double(measurements) * 1000 : 0),
                "pairs": String(shown?.pairCount ?? 0),
                "confident": String(bestConfidentEstimate != nil),
                "measured_base_ms": shown.map { String(format: "%.2f", $0.baseOffsetSeconds * 1000) } ?? "none",
                "applied_base_ms": storedBase.map { String(format: "%.2f", $0 * 1000) } ?? "estimated",
                "correlation": shown.map { String(format: "%.4f", $0.correlation) } ?? "none",
                "gain": shown.map { String(format: "%.3f", $0.gain) } ?? "none",
                "excitation_deg_rms": degrees(shown?.excitationRMSRadians),
                // Leftover tilt change per measured pair of the leveled picture, in degrees:
                // what the pipeline did, what reading at the presentation time would give, and the best possible.
                "residual_applied_deg_rms": degrees(shown?.residualAppliedRMSRadians),
                "residual_presentation_deg_rms": degrees(shown?.residualAtPresentationRMSRadians),
                "residual_best_deg_rms": degrees(shown?.residualAtBestRMSRadians)
            ]
        }
    }

    // MARK: - Worker

    private func measure(_ current: Thumbnail) {
        let previous = lock.withLock { () -> Thumbnail? in
            defer { self.previous = current }
            return self.previous
        }
        guard let previous, current.hostTime - previous.hostTime <= Self.maximumPairGapSeconds else { return }
        let start = ProcessInfo.processInfo.systemUptime
        let turn = Self.imageTurnRadians(from: previous.buffer, to: current.buffer)
        let elapsed = ProcessInfo.processInfo.systemUptime - start
        lock.withLock {
            measurements += 1
            measureSeconds += elapsed
            guard let turn else { registrationFailures += 1; return }
            estimator.add(.init(
                startHostTime: previous.hostTime, endHostTime: current.hostTime,
                startExposureSeconds: previous.exposure, endExposureSeconds: current.exposure,
                imageTurnRadians: turn,
                appliedStartRoll: previous.appliedRoll, appliedEndRoll: current.appliedRoll
            ))
        }
        let due = lock.withLock { () -> Bool in
            guard lastEstimateHostTime.map({ current.hostTime - $0 >= Self.estimateIntervalSeconds }) ?? true else {
                return false
            }
            lastEstimateHostTime = current.hostTime
            return true
        }
        guard due else { return }
        let snapshot = lock.withLock { estimator }
        let estimate = snapshot.estimate(roll: roll)
        lock.withLock {
            latestEstimate = estimate
            guard let estimate, estimate.isConfident else { return }
            if bestConfidentEstimate.map({ estimate.correlation.magnitude >= $0.correlation.magnitude }) ?? true {
                bestConfidentEstimate = estimate
            }
            let blended = storedBase.map { $0 + (estimate.baseOffsetSeconds - $0) * Self.storedBlend }
                ?? estimate.baseOffsetSeconds
            storedBase = blended
            if let formatKey { defaults.set(blended, forKey: formatKey) }
        }
        if CameraDiagnostics.shared.shouldSample("horizon_sync_estimate", interval: 2.0) {
            CameraDiagnostics.shared.record("horizon_sync_estimate", fields: report(final: false))
        }
    }

    // MARK: - Format

    private var measuredFrameRate: Double? {
        guard intervals.count >= 5 else { return nil }
        let sorted = intervals.sorted()
        let median = sorted[sorted.count / 2]
        return median > 0 ? 1 / median : nil
    }

    private func updateFormat(width: Int, height: Int) {
        lock.withLock {
            sourceSize = (width, height)
            guard formatKey == nil, let rate = measuredFrameRate else { return }
            let rounded = [24.0, 25, 30, 48, 50, 60, 100, 120, 240].min { abs($0 - rate) < abs($1 - rate) } ?? rate
            let key = Self.storageKey(camera: cameraIdentity, width: width, height: height, frameRate: rounded)
            formatKey = key
            let kept = defaults.object(forKey: key) as? Double
            storedBase = kept.flatMap { HorizonLockSyncEstimator.searchRangeSeconds.contains($0) ? $0 : nil }
        }
    }

    static func storageKey(camera: String, width: Int, height: Int, frameRate: Double) -> String {
        "camera.video.horizonSyncBase.\(camera).\(max(width, height))x\(min(width, height))@\(Int(frameRate.rounded()))"
    }

    // MARK: - Image turn

    /// A uniformly scaled copy of the luma plane (8-bit 4:2:0 sources only).
    private func makeThumbnail(_ source: CVPixelBuffer) -> CVPixelBuffer? {
        let format = CVPixelBufferGetPixelFormatType(source)
        guard format == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
                || format == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
              CVPixelBufferGetPlaneCount(source) >= 1 else { return nil }
        let sourceWidth = CVPixelBufferGetWidthOfPlane(source, 0)
        let sourceHeight = CVPixelBufferGetHeightOfPlane(source, 0)
        guard sourceWidth > 0, sourceHeight > 0 else { return nil }
        let width = Self.thumbnailWidth
        let height = max(16, Int((Double(sourceHeight) * Double(width) / Double(sourceWidth)).rounded()))
        guard let destination = makeBuffer(width: width, height: height) else { return nil }
        CVPixelBufferLockBaseAddress(source, .readOnly)
        CVPixelBufferLockBaseAddress(destination, [])
        defer {
            CVPixelBufferUnlockBaseAddress(destination, [])
            CVPixelBufferUnlockBaseAddress(source, .readOnly)
        }
        guard let sourceBase = CVPixelBufferGetBaseAddressOfPlane(source, 0),
              let destinationBase = CVPixelBufferGetBaseAddress(destination) else { return nil }
        var input = vImage_Buffer(data: sourceBase, height: vImagePixelCount(sourceHeight),
                                  width: vImagePixelCount(sourceWidth),
                                  rowBytes: CVPixelBufferGetBytesPerRowOfPlane(source, 0))
        var output = vImage_Buffer(data: destinationBase, height: vImagePixelCount(height),
                                   width: vImagePixelCount(width),
                                   rowBytes: CVPixelBufferGetBytesPerRow(destination))
        guard vImageScale_Planar8(&input, &output, nil, vImage_Flags(kvImageNoFlags)) == kvImageNoError else {
            return nil
        }
        return destination
    }

    private func makeBuffer(width: Int, height: Int) -> CVPixelBuffer? {
        lock.lock()
        defer { lock.unlock() }
        if pool == nil || poolSize != (width, height) {
            let attributes: [CFString: Any] = [
                kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_OneComponent8,
                kCVPixelBufferWidthKey: width,
                kCVPixelBufferHeightKey: height,
                kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary
            ]
            var created: CVPixelBufferPool?
            CVPixelBufferPoolCreate(nil, [kCVPixelBufferPoolMinimumBufferCountKey: 4] as CFDictionary,
                                    attributes as CFDictionary, &created)
            pool = created
            poolSize = (width, height)
        }
        guard let pool else { return nil }
        var buffer: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
        return buffer
    }

    /// The in-plane turn that registers `previous` onto `current`, in radians, or nil when Vision finds no fit.
    static func imageTurnRadians(from previous: CVPixelBuffer, to current: CVPixelBuffer) -> Double? {
        let request = VNHomographicImageRegistrationRequest(targetedCVPixelBuffer: current, options: [:])
        let handler = VNImageRequestHandler(cvPixelBuffer: previous, options: [:])
        do { try handler.perform([request]) } catch { return nil }
        guard let observation = request.results?.first as? VNImageHomographicAlignmentObservation else { return nil }
        let matrix = observation.warpTransform
        // The rotation part of the upper-left 2×2 (its antisymmetric half). A single entry also carries the
        // fit's shear: atan2(h10, h00) alone read a 3° turn as 3.4°.
        let h00 = Double(matrix.columns.0.x), h10 = Double(matrix.columns.0.y)
        let h01 = Double(matrix.columns.1.x), h11 = Double(matrix.columns.1.y)
        let angle = atan2(h10 - h01, h00 + h11)
        return angle.isFinite ? angle : nil
    }
}
