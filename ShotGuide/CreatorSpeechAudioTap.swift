@preconcurrency import AVFoundation
import CoreMedia
import Foundation

// VOICEFOLLOW1116: the capture graph already delivers microphone buffers to the waveform meter
// (single camera, Dual Aspect and Multi Camera). The voice-following prompter borrows those buffers
// instead of opening a second microphone client next to AVCaptureSession.
final class CreatorSpeechAudioTap: @unchecked Sendable {
    static let shared = CreatorSpeechAudioTap()

    typealias Sink = @Sendable (CMSampleBuffer) -> Void

    private let lock = NSLock()
    private var sink: Sink?
    private var routeID: String?
    private var routeLastDelivery: TimeInterval = 0

    /// A route that has sent nothing for this long is treated as gone (AirPods or an external mic
    /// connected or left mid-take and the graph rebuilt its audio delegate under a new id).
    static let routeSilenceHandover: TimeInterval = 0.5

    /// Installs (or removes, with nil) the one consumer. The first route that delivers after
    /// installation is kept, so a multi-microphone graph does not feed the same speech twice.
    func setSink(_ sink: Sink?) {
        lock.lock()
        self.sink = sink
        routeID = nil
        lock.unlock()
    }

    /// Called on the capture audio queue for every microphone buffer. Costs one lock when idle.
    func deliver(_ sampleBuffer: CMSampleBuffer, routeID: String) {
        let now = ProcessInfo.processInfo.systemUptime
        lock.lock()
        guard let sink else { lock.unlock(); return }
        if self.routeID == nil || (self.routeID != routeID && now - routeLastDelivery > Self.routeSilenceHandover) {
            self.routeID = routeID
        }
        let matches = self.routeID == routeID
        if matches { routeLastDelivery = now }
        lock.unlock()
        if matches { sink(sampleBuffer) }
    }
}

/// Converts capture audio (any channel count, integer or float, interleaved or not) to the mono
/// format the speech analyzer asks for. Used only on the capture audio queue.
final class CreatorSpeechAudioConverter: @unchecked Sendable {
    private let target: AVAudioFormat
    private var sourceDescription: CMAudioFormatDescription?
    private var toFloat: AVAudioConverter?
    private var floatFormat: AVAudioFormat?
    private var monoFormat: AVAudioFormat?
    private var toTarget: AVAudioConverter?

    private let statsLock = NSLock()
    private var received = 0
    private var delivered = 0
    private var peak: Float = 0
    private var sourceSummary = "none"
    private var failure = "none"

    private func fail(_ stage: String) -> AVAudioPCMBuffer? {
        statsLock.lock(); failure = stage; statsLock.unlock()
        return nil
    }

    init(target: AVAudioFormat) {
        self.target = target
    }

    /// Diagnostics for the stopped event: buffers seen, buffers handed to the analyzer, loudest sample.
    func stats() -> [String: String] {
        statsLock.lock(); defer { statsLock.unlock() }
        return ["buffers_in": String(received), "buffers_out": String(delivered),
                "peak": String(format: "%.3f", peak), "source": sourceSummary, "failure": failure, "target": "\(target)"]
    }

    func convert(_ sampleBuffer: CMSampleBuffer) -> AVAudioPCMBuffer? {
        statsLock.lock(); received += 1; statsLock.unlock()
        let result = convertBuffer(sampleBuffer)
        if result != nil { statsLock.lock(); delivered += 1; statsLock.unlock() }
        return result
    }

    private func convertBuffer(_ sampleBuffer: CMSampleBuffer) -> AVAudioPCMBuffer? {
        guard let description = CMSampleBufferGetFormatDescription(sampleBuffer) else { return fail("no_description") }
        let frames = AVAudioFrameCount(CMSampleBufferGetNumSamples(sampleBuffer))
        guard frames > 0 else { return fail("no_frames") }
        if sourceDescription.map({ !CMFormatDescriptionEqual($0, otherFormatDescription: description) }) ?? true {
            guard prepare(for: description) else { return fail("prepare") }
        }
        guard let toFloat, let floatFormat, let monoFormat, let toTarget else { return fail("not_prepared") }
        let sourceFormat = toFloat.inputFormat
        guard let source = AVAudioPCMBuffer(pcmFormat: sourceFormat, frameCapacity: frames) else { return fail("source_buffer") }
        source.frameLength = frames
        guard CMSampleBufferCopyPCMDataIntoAudioBufferList(sampleBuffer, at: 0, frameCount: Int32(frames),
                                                           into: source.mutableAudioBufferList) == noErr else { return fail("copy_pcm") }
        guard let floats = AVAudioPCMBuffer(pcmFormat: floatFormat, frameCapacity: frames) else { return fail("float_buffer") }
        do { try toFloat.convert(to: floats, from: source) } catch { return fail("to_float") }
        guard let mono = AVAudioPCMBuffer(pcmFormat: monoFormat, frameCapacity: floats.frameLength),
              let input = floats.floatChannelData, let output = mono.floatChannelData else { return fail("mono_buffer") }
        // The first channel is the camera's microphone pattern; spatial channels would only blur speech.
        output[0].update(from: input[0], count: Int(floats.frameLength))
        mono.frameLength = floats.frameLength
        var loudest: Float = 0
        for index in 0..<Int(mono.frameLength) { loudest = max(loudest, abs(output[0][index])) }
        statsLock.lock(); peak = max(peak, loudest); statsLock.unlock()
        let ratio = target.sampleRate / monoFormat.sampleRate
        let capacity = AVAudioFrameCount((Double(mono.frameLength) * ratio).rounded(.up)) + 16
        guard let converted = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return fail("target_buffer") }
        var supplied = false
        var conversionError: NSError?
        let status = toTarget.convert(to: converted, error: &conversionError) { _, inputStatus in
            if supplied { inputStatus.pointee = .noDataNow; return nil }
            supplied = true
            inputStatus.pointee = .haveData
            return mono
        }
        guard status != .error, converted.frameLength > 0 else { return fail("resample_\(status.rawValue)_\(converted.frameLength)_\(floats.frameLength)") }
        return converted
    }

    private func prepare(for description: CMAudioFormatDescription) -> Bool {
        sourceDescription = description
        toFloat = nil; toTarget = nil
        let source = AVAudioFormat(cmAudioFormatDescription: description)
        guard source.channelCount > 0,
              let floats = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: source.sampleRate,
                                         channels: source.channelCount, interleaved: false),
              let mono = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: source.sampleRate,
                                       channels: 1, interleaved: false),
              let first = AVAudioConverter(from: source, to: floats),
              let second = AVAudioConverter(from: mono, to: target) else { return false }
        toFloat = first; floatFormat = floats; monoFormat = mono; toTarget = second
        statsLock.lock()
        sourceSummary = "\(Int(source.sampleRate))Hz/\(source.channelCount)ch/\(source.commonFormat.rawValue)"
        statsLock.unlock()
        return true
    }
}
