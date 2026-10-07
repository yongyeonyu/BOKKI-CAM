@preconcurrency import AVFoundation
import Foundation
import CoreMedia

// RFC0201007: callback owner retained and configured by CameraCaptureService.
final class EnhancedMicrophoneAudioDelegate: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate {
    let routeID: String
    private let label: String
    private var meter: AudioWaveformMeter?
    private var generation: AudioWaveformMeter.Generation?
    private let lock = NSLock()
    private var recorder: EnhancedMicrophoneRecorder?
    private var horizonSink: HorizonLockMediaSink?
    private var enabled = true
    private var external = false
    private var lastSampleUptime: TimeInterval = 0

    init(routeID: String, label: String, meter: AudioWaveformMeter?) {
        self.routeID = routeID
        self.label = label
        self.meter = meter
        generation = meter?.currentGeneration()
    }

    func setRecorder(_ recorder: EnhancedMicrophoneRecorder?) {
        lock.withLock { self.recorder = recorder }
    }

    func setHorizonLockSink(_ sink: HorizonLockMediaSink?) {
        lock.withLock { horizonSink = sink }
    }

    func setMeter(_ meter: AudioWaveformMeter) {
        lock.withLock {
            self.meter = meter
            self.generation = meter.currentGeneration()
        }
    }

    func setExternal(_ external: Bool, enabled: Bool) {
        lock.withLock {
            if self.external != external || self.enabled != enabled {
                lastSampleUptime = 0
            }
            self.external = external
            self.enabled = enabled
        }
    }

    func liveRouteID(now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> String? {
        lock.withLock {
            guard enabled, lastSampleUptime > 0, now - lastSampleUptime < 1 else { return nil }
            return external ? "enhanced.external" : routeID
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        let state = lock.withLock {
            if enabled { lastSampleUptime = ProcessInfo.processInfo.systemUptime }
            return (recorder, horizonSink, enabled, external, meter, generation)
        }
        guard state.2 else { return }
        let id = state.3 ? "enhanced.external" : routeID
        state.4?.consume(sampleBuffer, routeID: id, label: state.3 ? "External" : label,
                       generation: state.5)
        state.0?.appendAudio(sampleBuffer, routeID: id)
        state.1?.appendAudio(sampleBuffer, routeID: id)
    }
}
