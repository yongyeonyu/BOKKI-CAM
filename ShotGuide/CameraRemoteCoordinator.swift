@preconcurrency import WatchConnectivity
import Observation
import UIKit

@MainActor
final class CameraRemoteCoordinator: NSObject {
    private weak var camera: CameraCaptureController?
    private var pendingPublish: Task<Void, Never>?
    private var lastPublishedSettings: ShotGuideCaptureSettings?

    init(camera: CameraCaptureController) {
        self.camera = camera
        super.init()
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
        bindCameraState()
    }

    private func bindCameraState() {
        publishState()
        lastPublishedSettings = camera?.settings
        observeCameraState()
        observeSettings()
    }

    /// REVCOD2901: settings changes reach the watch immediately (deduplicated),
    /// as the former `$settings.removeDuplicates()` sink did.
    private func observeSettings() {
        guard let camera else { return }
        withObservationTracking {
            _ = camera.settings
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, let camera = self.camera else { return }
                if camera.settings != self.lastPublishedSettings {
                    self.lastPublishedSettings = camera.settings
                    self.publishState()
                }
                self.observeSettings()
            }
        }
    }

    /// @Observable replacement for the former Combine pipeline: re-arm a
    /// one-shot observation after each change and throttle to one watch
    /// update per 500 ms.
    private func observeCameraState() {
        guard let camera else { return }
        withObservationTracking {
            _ = camera.isRecording
            _ = camera.isRecordingPaused
            _ = camera.recordingDuration
            _ = camera.recentThumbnail
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                self?.scheduleStatePublish()
                self?.observeCameraState()
            }
        }
    }

    private func scheduleStatePublish() {
        guard pendingPublish == nil else { return }
        pendingPublish = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            self?.pendingPublish = nil
            self?.publishState()
        }
    }

    private func publishState() {
        // REVIEW1111: this runs every 500 ms while recording; without a watch app there is nobody to send to.
        guard let camera, WCSession.default.activationState == .activated,
              WCSession.default.isPaired, WCSession.default.isWatchAppInstalled else { return }
        var state: [String: Any] = [
            "mode": camera.settings.mode.rawValue,
            "position": camera.settings.position.rawValue,
            "recording": camera.isRecording,
            "paused": camera.isRecordingPaused,
            "duration": camera.recordingDuration,
            "zoom": camera.settings.zoomFactor
        ]
        if let image = camera.recentThumbnail,
           let thumbnail = image.preparingThumbnail(of: CGSize(width: 160, height: 160)),
           let data = thumbnail.jpegData(compressionQuality: 0.55) {
            state["thumbnail"] = data
        }
        try? WCSession.default.updateApplicationContext(state)
    }

    private func handle(_ message: [String: Any]) {
        guard let camera, let action = message["action"] as? String else { return }
        switch action {
        case "capture":
            camera.captureFromRemote()
        case "pause":
            camera.toggleRecordingPause()
        case "flip":
            camera.flipCamera()
        case "zoom":
            guard let zoom = message["value"] as? Double, zoom.isFinite, zoom > 0 else { return }
            var settings = camera.settings
            settings.zoomFactor = zoom
            camera.applySettings(settings)
        default:
            break
        }
        publishState()
    }
}

extension CameraRemoteCoordinator: WCSessionDelegate {
    nonisolated func session(
        _ session: WCSession,
        activationDidCompleteWith activationState: WCSessionActivationState,
        error: Error?
    ) {
        Task { @MainActor [weak self] in self?.publishState() }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        Task { @MainActor [weak self] in self?.handle(message) }
    }

    nonisolated func session(
        _ session: WCSession,
        didReceiveMessage message: [String: Any],
        replyHandler: @escaping ([String: Any]) -> Void
    ) {
        Task { @MainActor [weak self] in
            self?.handle(message)
            replyHandler(["accepted": true])
        }
    }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}

    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        session.activate()
    }
}
