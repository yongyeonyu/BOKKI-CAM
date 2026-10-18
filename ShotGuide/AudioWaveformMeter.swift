@preconcurrency import AVFoundation
import AudioToolbox
import Foundation

// RFC1231006: The bounded waveform producer retains its existing lock and generation.
struct AudioWaveformSnapshot: Identifiable, Equatable, Sendable {
    let routeID: String
    let label: String
    let samples: [Float]
    let rmsDecibels: Float
    let peakDecibels: Float
    let peakHoldDecibels: Float
    let isClipping: Bool
    let isShared: Bool
    let presentationTime: Double
    let updateSequence: UInt64
    var availabilityLabel: String? = nil
    /// AIRLR1018A: per-channel RMS in dB when the input delivers exactly two channels
    /// (left, right); empty for mono and multichannel inputs.
    var channelDecibels: [Float] = []

    var id: String { routeID }
}

enum EnhancedMicrophonePresentation {
    static let requiredBuiltInRouteIDs: Set<String> = [
        "enhanced.front", "enhanced.back", "enhanced.omni"
    ]

    static func hasAllBuiltInRoutes<S: Sequence>(_ routeIDs: S) -> Bool where S.Element == String {
        requiredBuiltInRouteIDs.isSubset(of: Set(routeIDs))
    }

    /// `directionalRoutes`: Front/Rear microphone ports exist only on an
    /// AVCaptureMultiCamSession (AVCaptureInput.h). A single-camera session
    /// delivers one Omni port, so MICWGT2901 hides the Front/Rear cards there
    /// instead of showing permanent "N/A" placeholders.
    static func snapshots(
        _ received: [AudioWaveformSnapshot],
        directionalRoutes: Bool = true
    ) -> [AudioWaveformSnapshot] {
        let newest = received.map(\.presentationTime).max() ?? 0
        let live = received.filter { $0.routeID.hasPrefix("enhanced.") && newest - $0.presentationTime < 1 }
        let external = live.first { $0.routeID == "enhanced.external" }
        let routes = directionalRoutes
            ? [("front", "Front"), ("back", "Rear"), ("omni", "Omni")]
            : [("omni", "Omni")]
        return routes.map { id, label in
            if external == nil, let actual = live.first(where: { $0.routeID == "enhanced.\(id)" }) { return actual }
            if id == "omni", let external {
                return AudioWaveformSnapshot(
                    routeID: "enhanced.omni", label: "Omni · External", samples: external.samples,
                    rmsDecibels: external.rmsDecibels, peakDecibels: external.peakDecibels,
                    peakHoldDecibels: external.peakHoldDecibels, isClipping: external.isClipping,
                    isShared: true, presentationTime: external.presentationTime,
                    updateSequence: external.updateSequence, availabilityLabel: "External"
                )
            }
            return AudioWaveformSnapshot(
                routeID: "enhanced.\(id)", label: label, samples: [], rmsDecibels: -80,
                peakDecibels: -80, peakHoldDecibels: -80, isClipping: false, isShared: false,
                presentationTime: 0, updateSequence: 0, availabilityLabel: "N/A"
            )
        }
    }
}

final class AudioWaveformMeter: @unchecked Sendable {
    typealias Generation = UInt64

    private struct RouteState {
        var label: String
        var points: [Float] = []
        var nextPointIndex = 0
        var rmsDecibels: Float = -80
        var peakDecibels: Float = -80
        var peakHoldDecibels: Float = -80
        var peakHoldUntilUptime = 0.0
        var displayAmplitude: Float = 0
        var isClipping = false
        var isShared = false
        var presentationTime = 0.0
        var updateSequence: UInt64 = 0
        var channelDecibels: [Float] = []
    }

    private let lock = NSLock()
    /// AIRLR1018C: left/right levels only describe an input that delivers a real stereo pair.
    /// When several inputs feed the take (iPhone microphone plus AirPods) their channels are
    /// different devices, not ears, so the breakdown is switched off.
    private var reportsChannelBreakdown = true
    private var routes: [String: RouteState] = [:]
    private var observer: (([AudioWaveformSnapshot]) -> Void)?
    private var lastPublishedUptime = 0.0
    private var lastValidSampleUptime = 0.0
    private var generation: Generation = 0
    private let pointLimit = 48
    private let routeLimit = 8
    // OMNMX1015A: Meter presentation does not need 24 main-thread updates/sec.
    private let publishInterval = 1.0 / 10.0
    private let peakHoldDuration = 1.0
    private static let maximumSampleBytes = 1_048_576

    func setReportsChannelBreakdown(_ enabled: Bool) {
        lock.lock()
        reportsChannelBreakdown = enabled
        lock.unlock()
    }

    func setObserver(_ observer: @escaping ([AudioWaveformSnapshot]) -> Void) {
        lock.lock()
        self.observer = observer
        lock.unlock()
    }

    func currentGeneration() -> Generation {
        lock.lock()
        defer { lock.unlock() }
        return generation
    }

    func consume(
        _ sampleBuffer: CMSampleBuffer,
        routeID: String,
        label: String,
        isShared: Bool = false,
        generation expectedGeneration: Generation? = nil
    ) {
        lock.lock()
        let isExpectedGeneration = expectedGeneration == nil || expectedGeneration == generation
        lock.unlock()
        guard isExpectedGeneration else { return }
        guard let measurement = Self.measure(sampleBuffer) else { return }
        let uptime = ProcessInfo.processInfo.systemUptime
        let timestamp = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sampleBuffer))
        var callback: (([AudioWaveformSnapshot]) -> Void)?
        var snapshots: [AudioWaveformSnapshot] = []
        var publicationGeneration: Generation = 0
        lock.lock()
        guard expectedGeneration == nil || expectedGeneration == generation else {
            lock.unlock()
            return
        }
        guard routes[routeID] != nil || routes.count < routeLimit else {
            lock.unlock()
            return
        }
        var state = routes[routeID] ?? RouteState(label: label)
        state.label = label
        state.channelDecibels = reportsChannelBreakdown ? measurement.channelRMS.map(Self.decibels) : []
        state.rmsDecibels = Self.decibels(measurement.rms)
        state.peakDecibels = Self.decibels(measurement.peak)
        state.displayAmplitude = max(measurement.rms, state.displayAmplitude * 0.92)
        if state.peakDecibels >= state.peakHoldDecibels || uptime >= state.peakHoldUntilUptime {
            state.peakHoldDecibels = state.peakDecibels
            state.peakHoldUntilUptime = uptime + peakHoldDuration
        }
        state.isClipping = measurement.peak >= 0.98
        state.isShared = isShared
        state.presentationTime = timestamp.isFinite ? timestamp : 0
        state.updateSequence &+= 1
        routes[routeID] = state
        lastValidSampleUptime = uptime
        let shouldPublish = uptime - lastPublishedUptime >= publishInterval
        if shouldPublish {
            lastPublishedUptime = uptime
            for key in Array(routes.keys) {
                guard var route = routes[key] else { continue }
                if route.points.count < pointLimit {
                    route.points.append(route.displayAmplitude)
                } else {
                    route.points[route.nextPointIndex] = route.displayAmplitude
                    route.nextPointIndex = (route.nextPointIndex + 1) % pointLimit
                }
                routes[key] = route
            }
            callback = observer
            publicationGeneration = generation
            snapshots = routes.map { Self.snapshot(routeID: $0.key, state: $0.value, limit: pointLimit) }
                .sorted { $0.routeID < $1.routeID }
        }
        lock.unlock()
        guard let callback else { return }
        DispatchQueue.main.async { [weak self] in
            guard self?.isCurrent(publicationGeneration) == true else { return }
            callback(snapshots)
        }
    }

    func hasRecentValidSample(
        within interval: TimeInterval,
        now: TimeInterval = ProcessInfo.processInfo.systemUptime
    ) -> Bool {
        guard interval.isFinite, interval >= 0, now.isFinite else { return false }
        lock.lock()
        defer { lock.unlock() }
        let age = now - lastValidSampleUptime
        return lastValidSampleUptime > 0 && age >= 0 && age <= interval
    }

    func reset() {
        lock.lock()
        generation &+= 1
        routes.removeAll()
        lastPublishedUptime = 0
        lastValidSampleUptime = 0
        let callback = observer
        let resetGeneration = generation
        lock.unlock()
        DispatchQueue.main.async { [weak self] in
            guard self?.isCurrent(resetGeneration) == true else { return }
            callback?([])
        }
    }

    private func isCurrent(_ expectedGeneration: Generation) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return generation == expectedGeneration
    }

    private static func snapshot(
        routeID: String,
        state: RouteState,
        limit: Int
    ) -> AudioWaveformSnapshot {
        let ordered: [Float]
        if state.points.count < limit || state.nextPointIndex == 0 {
            ordered = Array(repeating: 0, count: max(0, limit - state.points.count)) + state.points
        } else {
            ordered = Array(state.points[state.nextPointIndex...])
                + Array(state.points[..<state.nextPointIndex])
        }
        return AudioWaveformSnapshot(
            routeID: routeID,
            label: state.label,
            samples: ordered,
            rmsDecibels: state.rmsDecibels,
            peakDecibels: state.peakDecibels,
            peakHoldDecibels: state.peakHoldDecibels,
            isClipping: state.isClipping,
            isShared: state.isShared,
            presentationTime: state.presentationTime,
            updateSequence: state.updateSequence,
            channelDecibels: state.channelDecibels
        )
    }

    private static func measure(_ sampleBuffer: CMSampleBuffer) -> (rms: Float, peak: Float, channelRMS: [Float])? {
        guard let formatDescription = CMSampleBufferGetFormatDescription(sampleBuffer),
              let description = CMAudioFormatDescriptionGetStreamBasicDescription(formatDescription)?.pointee,
              description.mFormatID == kAudioFormatLinearPCM,
              let blockBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) else { return nil }
        let length = CMBlockBufferGetDataLength(blockBuffer)
        guard length > 0, length <= maximumSampleBytes else { return nil }
        var lengthAtOffset = 0
        var totalLength = 0
        var bytes: UnsafeMutablePointer<Int8>?
        let status = CMBlockBufferGetDataPointer(
            blockBuffer,
            atOffset: 0,
            lengthAtOffsetOut: &lengthAtOffset,
            totalLengthOut: &totalLength,
            dataPointerOut: &bytes
        )
        if status == kCMBlockBufferNoErr, let bytes, totalLength >= length {
            return measureBytes(
                UnsafeRawPointer(bytes),
                byteCount: length,
                description: description
            )
        }
        var copied = Data(count: length)
        let copyStatus = copied.withUnsafeMutableBytes { rawBuffer in
            guard let baseAddress = rawBuffer.baseAddress else { return OSStatus(-1) }
            return CMBlockBufferCopyDataBytes(
                blockBuffer,
                atOffset: 0,
                dataLength: length,
                destination: baseAddress
            )
        }
        guard copyStatus == kCMBlockBufferNoErr else { return nil }
        return copied.withUnsafeBytes { rawBuffer in
            guard let baseAddress = rawBuffer.baseAddress else { return nil }
            return measureBytes(baseAddress, byteCount: length, description: description)
        }
    }

    private static func measureBytes(
        _ bytes: UnsafeRawPointer,
        byteCount: Int,
        description: AudioStreamBasicDescription
    ) -> (rms: Float, peak: Float, channelRMS: [Float])? {
        let flags = description.mFormatFlags
        let isFloat = flags & kAudioFormatFlagIsFloat != 0
        let isSigned = flags & kAudioFormatFlagIsSignedInteger != 0
        let bits = Int(description.mBitsPerChannel)
        var sumSquares = 0.0
        var peak = 0.0
        var count = 0
        // AIRLR1018A: left/right levels for a stereo input (interleaved or planar).
        let channels = Int(description.mChannelsPerFrame)
        let isPlanar = flags & kAudioFormatFlagIsNonInterleaved != 0
        let bytesPerSample = max(1, bits / 8)
        let totalSamples = byteCount / bytesPerSample
        var channelSquares = [Double](repeating: 0, count: channels == 2 ? 2 : 0)
        var channelCounts = [Int](repeating: 0, count: channels == 2 ? 2 : 0)

        func append(_ value: Double) {
            let amplitude = min(max(abs(value), 0), 1)
            if channels == 2, totalSamples > 1 {
                let channel = isPlanar ? (count < totalSamples / 2 ? 0 : 1) : count % 2
                channelSquares[channel] += amplitude * amplitude
                channelCounts[channel] += 1
            }
            sumSquares += amplitude * amplitude
            peak = max(peak, amplitude)
            count += 1
        }

        if isFloat, bits == 32 {
            let values = bytes.bindMemory(to: Float.self, capacity: byteCount / 4)
            for index in 0..<(byteCount / 4) { append(Double(values[index])) }
        } else if isFloat, bits == 64 {
            let values = bytes.bindMemory(to: Double.self, capacity: byteCount / 8)
            for index in 0..<(byteCount / 8) { append(values[index]) }
        } else if isSigned, bits == 16 {
            let values = bytes.bindMemory(to: Int16.self, capacity: byteCount / 2)
            for index in 0..<(byteCount / 2) { append(Double(values[index]) / 32_768) }
        } else if isSigned, bits == 32 {
            let values = bytes.bindMemory(to: Int32.self, capacity: byteCount / 4)
            for index in 0..<(byteCount / 4) { append(Double(values[index]) / 2_147_483_648) }
        } else if isSigned, bits == 24 {
            let values = bytes.assumingMemoryBound(to: UInt8.self)
            for index in stride(from: 0, to: byteCount - 2, by: 3) {
                var value = Int32(values[index])
                    | Int32(values[index + 1]) << 8
                    | Int32(values[index + 2]) << 16
                if value & 0x0080_0000 != 0 { value |= ~0x00FF_FFFF }
                append(Double(value) / 8_388_608)
            }
        }
        guard count > 0 else { return nil }
        let channelRMS: [Float] = zip(channelSquares, channelCounts).map {
            $1 > 0 ? Float(($0 / Double($1)).squareRoot()) : 0
        }
        return (Float(sqrt(sumSquares / Double(count))), Float(peak), channelRMS)
    }

    private static func decibels(_ amplitude: Float) -> Float {
        max(-80, min(0, 20 * log10(max(amplitude, 0.0001))))
    }
}
