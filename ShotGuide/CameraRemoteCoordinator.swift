@preconcurrency import WatchConnectivity
import Combine
import UIKit

@MainActor
final class CameraRemoteCoordinator: NSObject {
    private weak var camera: CameraCaptureController?
    private var cancellables: Set<AnyCancellable> = []

    init(camera: CameraCaptureController) {
        self.camera = camera
        super.init()
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
        bindCameraState()
    }

    private func bindCameraState() {
        guard let camera else { return }
        Publishers.CombineLatest4(
            camera.$isRecording,
            camera.$isRecordingPaused,
            camera.$recordingDuration,
            camera.$recentThumbnail
        )
        .throttle(for: .milliseconds(500), scheduler: RunLoop.main, latest: true)
        .sink { [weak self] _, _, _, _ in self?.publishState() }
        .store(in: &cancellables)

        camera.$settings
            .removeDuplicates()
            .sink { [weak self] _ in self?.publishState() }
            .store(in: &cancellables)
    }

    private func publishState() {
        guard let camera, WCSession.default.activationState == .activated else { return }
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
            guard let zoom = message["value"] as? Double else { return }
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
