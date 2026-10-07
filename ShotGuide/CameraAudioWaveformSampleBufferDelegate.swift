@preconcurrency import AVFoundation
import Foundation
import CoreMedia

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
    }
}
