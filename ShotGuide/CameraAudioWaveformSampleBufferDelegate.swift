@preconcurrency import AVFoundation
import Foundation
import CoreMedia
import CameraMediaProcessing

// RFC0201007: callback owner retained and configured by CameraCaptureService.
final class AudioWaveformSampleBufferDelegate: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate {
    private let meter: AudioWaveformMeter
    private let generation: AudioWaveformMeter.Generation
    private let routeID: String
    private let label: String
    private let isShared: Bool

    init(meter: AudioWaveformMeter, routeID: String, label: String, isShared: Bool) {
        self.meter = meter
        generation = meter.currentGeneration()
        self.routeID = routeID
        self.label = label
        self.isShared = isShared
        super.init()
    }

    func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        meter.consume(
            sampleBuffer,
            routeID: routeID,
            label: label,
            isShared: isShared,
            generation: generation
        )
        LiveVoiceTap.shared.consume(sampleBuffer)   // REALTIME1116
    }
}

/// REALTIME1116: hands the take's microphone samples to the live Voice Clear writer, whichever audio delegate is
/// installed. Holds no writer outside a take.
final class LiveVoiceTap: @unchecked Sendable {
    static let shared = LiveVoiceTap()
    private let lock = NSLock()
    private var writer: LiveVoiceIsolationWriter?

    func attach(_ writer: LiveVoiceIsolationWriter?) {
        let previous = lock.withLock { () -> LiveVoiceIsolationWriter? in
            let previous = self.writer; self.writer = writer; return previous
        }
        previous?.cancel()
    }

    func detach() -> LiveVoiceIsolationWriter? {
        lock.withLock { let current = writer; writer = nil; return current }
    }

    func consume(_ sample: CMSampleBuffer) {
        lock.withLock { writer }?.append(sample)
    }

    /// SPEED11130 QK-01: a paused take leaves its paused span out of the movie, so the live voice leaves it out too.
    func setPaused(_ paused: Bool) {
        lock.withLock { writer }?.setPaused(paused)
    }
}

/// REALTIME1116: the live Voice Clear audio of a take, kept in the take folder until the voice stage uses it.
struct LiveVoiceSidecar: Codable, Sendable {
    static let fileName = "live-voice.json"
    static let audioFileName = "live-voice.m4a"
    /// Where the live audio's first sample falls on the movie timeline.
    let offsetSeconds: Double
    let audioSeconds: Double
    let processingSeconds: Double
    let silencedBuffers: Int
    let maximumBacklog: Int

    static func audioURL(in directory: URL) -> URL { directory.appendingPathComponent(audioFileName, isDirectory: false) }

    func write(to directory: URL) throws {
        try JSONEncoder().encode(self).write(to: directory.appendingPathComponent(Self.fileName), options: .atomic)
    }

    static func read(from directory: URL) -> LiveVoiceSidecar? {
        guard FileManager.default.fileExists(atPath: audioURL(in: directory).path),
              let data = try? Data(contentsOf: directory.appendingPathComponent(fileName)) else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }
}
