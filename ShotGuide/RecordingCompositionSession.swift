import Foundation
import CameraCore

/// Position, size, mask and main-camera changes on the raw take's common clock.
struct PiPVideoLayoutSample: Codable, Sendable {
    let mediaSeconds: Double
    let configuration: MultiCamPreviewConfiguration

    static func configuration(at seconds: Double, samples: [Self], fallback: MultiCamPreviewConfiguration) -> MultiCamPreviewConfiguration {
        guard let index = MediaTimelineSelection.latestIndex(sampleCount: samples.count, at: seconds, timestamp: { samples[$0].mediaSeconds }) else { return fallback }
        return samples[index].configuration
    }
}

/// PIPBG1003A: capture sidecars separately from frame delivery and UI rendering.
@MainActor
final class RecordingCompositionSession {
    let state: RealtimeMultiCameraPiPState
    let backgroundEnabled: Bool
    private let startedAt: Double
    private(set) var layoutSamples: [PiPVideoLayoutSample]

    init(configuration: MultiCamPreviewConfiguration, hudStyle: RideHUDStyle?, measurementSystem: RideMeasurementSystem,
         hudLayout: RideHUDVideoLayout, backgroundEnabled: Bool, hostSeconds: Double) {
        self.backgroundEnabled = backgroundEnabled
        startedAt = hostSeconds
        state = RealtimeMultiCameraPiPState(configuration: configuration, hudStyle: hudStyle,
                                           measurementSystem: measurementSystem, hudLayout: hudLayout)
        layoutSamples = [.init(mediaSeconds: 0, configuration: configuration)]
    }

    func samples(commonStartSeconds: Double) -> [PiPVideoLayoutSample] {
        let rebased = layoutSamples.map { sample in
            PiPVideoLayoutSample(mediaSeconds: sample.mediaSeconds + startedAt - commonStartSeconds, configuration: sample.configuration)
        }
        let initial = rebased.last(where: { $0.mediaSeconds <= 0 })?.configuration ?? layoutSamples[0].configuration
        return [.init(mediaSeconds: 0, configuration: initial)] + rebased.filter { $0.mediaSeconds > 0 }
    }

    func updateConfiguration(_ configuration: MultiCamPreviewConfiguration, hostSeconds: Double) {
        state.update(configuration: configuration)
        let sample = PiPVideoLayoutSample(mediaSeconds: max(0, hostSeconds - startedAt), configuration: configuration)
        // Gestures may emit at display frequency. Preserve endpoints at up to 10 Hz.
        if layoutSamples.count > 1, let last = layoutSamples.last,
           sample.mediaSeconds - last.mediaSeconds < 0.1 {
            layoutSamples[layoutSamples.count - 1] = sample
        } else { layoutSamples.append(sample) }
    }
}

extension Notification.Name {
    static let shotGuideCompositionCompleted = Notification.Name("com.taption.shotguide.composition-completed")
}
