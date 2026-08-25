@preconcurrency import WatchConnectivity
import SwiftUI

@MainActor
final class WatchCameraRemoteSession: NSObject, ObservableObject {
    @Published private(set) var mode = "photo"
    @Published private(set) var isRecording = false
    @Published private(set) var isPaused = false
    @Published private(set) var duration: TimeInterval = 0
    @Published private(set) var zoom = 1.0
    @Published private(set) var thumbnail: UIImage?
    @Published private(set) var isReachable = false

    override init() {
        super.init()
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    func capture() { send(action: "capture") }
    func pause() { send(action: "pause") }
    func flip() { send(action: "flip") }

    func setZoom(_ value: Double) {
        zoom = value
        send(action: "zoom", value: value)
    }

    private func send(action: String, value: Double? = nil) {
        guard WCSession.default.isReachable else { return }
        var message: [String: Any] = ["action": action]
        if let value { message["value"] = value }
        WCSession.default.sendMessage(message, replyHandler: nil)
    }

    private func apply(_ state: [String: Any]) {
        mode = state["mode"] as? String ?? mode
        isRecording = state["recording"] as? Bool ?? isRecording
        isPaused = state["paused"] as? Bool ?? isPaused
        duration = state["duration"] as? TimeInterval ?? duration
        zoom = state["zoom"] as? Double ?? zoom
        if let data = state["thumbnail"] as? Data { thumbnail = UIImage(data: data) }
    }
}

extension WatchCameraRemoteSession: WCSessionDelegate {
#if !os(watchOS)
    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}

    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        session.activate()
    }
#endif

    nonisolated func session(
        _ session: WCSession,
        activationDidCompleteWith activationState: WCSessionActivationState,
        error: Error?
    ) {
        Task { @MainActor [weak self] in self?.isReachable = session.isReachable }
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        Task { @MainActor [weak self] in self?.isReachable = session.isReachable }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        Task { @MainActor [weak self] in self?.apply(applicationContext) }
    }
}
