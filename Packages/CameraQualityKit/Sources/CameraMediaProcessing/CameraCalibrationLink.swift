import Foundation
@preconcurrency import MultipeerConnectivity

/// CALIB1101: the camera end of the BOKKI Checker link. MultipeerConnectivity runs over Bluetooth and
/// peer-to-peer Wi-Fi, so the two devices need no router or server — only to be near each other.
/// Browses for `bokki-calib`, connects to the first Checker that speaks protocol v1, and turns the
/// request/answer pairs of the protocol into async calls.
public final class CameraCalibrationLink: NSObject, @unchecked Sendable {
    public enum LinkError: Error, LocalizedError, Equatable {
        case noChecker, timeout(String), refused(String), notLocked

        public var errorDescription: String? {
            switch self {
            case .noChecker: "No BOKKI Checker found nearby. Open its Calibration target screen."
            case .timeout(let what): "BOKKI Checker did not answer (\(what))."
            case .refused(let why): "BOKKI Checker refused: \(why)"
            case .notLocked: "BOKKI Checker's brightness is not locked."
            }
        }
    }

    private let peer: MCPeerID
    private let session: MCSession
    private let browser: MCNearbyServiceBrowser
    private let lock = NSLock()
    private var checker: MCPeerID?
    private var connected: CheckedContinuation<Void, Error>?
    private var waiting: [String: CheckedContinuation<CalibrationMessage, Error>] = [:]
    private var nextSeq = 1
    /// The Checker answers `captured` with `ack` (it listed the `handshake` feature).
    public private(set) var handshake = false
    private var invited: Set<String> = []
    /// From the Checker's QR code: only the Checker advertising this token is invited.
    private var token: String?

    public init(displayName: String) {
        peer = MCPeerID(displayName: displayName)
        session = MCSession(peer: peer, securityIdentity: nil, encryptionPreference: .required)
        browser = MCNearbyServiceBrowser(peer: peer, serviceType: CalibrationProtocol.serviceType)
        super.init()
        session.delegate = self
        browser.delegate = self
    }

    /// Finds a Checker and completes the `hello`/`ready` handshake.
    public func connect(device: String, token: String? = nil, timeout: Double = 15) async throws
        -> (device: String, display: CalibrationDisplayInfo, charts: [String], features: [String]) {
        try await withTimeout(timeout, .noChecker) {
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
                self.lock.withLock {
                    self.connected = c
                    self.token = token
                }
                self.browser.startBrowsingForPeers()
            }
        }
        browser.stopBrowsingForPeers()
        let reply = try await request(.hello(device: device), expecting: "ready", timeout: 5)
        guard case .ready(let checkerDevice, let display, let charts, let features) = reply else {
            throw LinkError.refused("no ready")
        }
        guard display.brightnessLocked else { throw LinkError.notLocked }
        handshake = features.contains(CalibrationProtocol.handshakeFeature)
        return (checkerDevice, display, charts, features)
    }

    /// Asks for a target and returns once the Checker says it is on screen. Retries once.
    public func show(_ target: CalibrationTarget, step: CalibrationStep? = nil) async throws
        -> (seq: Int, layout: CalibrationLayout?, patches: [CalibrationPatch]) {
        let seq = lock.withLock { () -> Int in defer { nextSeq += 1 }; return nextSeq }
        for attempt in 0..<2 {
            do {
                let reply = try await request(.show(seq: seq, target: target, step: step), expecting: "shown", timeout: 3)
                if case .shown(_, _, let layout, let patches) = reply { return (seq, layout, patches) }
            } catch LinkError.timeout(let what) where attempt == 0 {
                _ = what
                continue
            }
        }
        throw LinkError.timeout("shown")
    }

    /// Handshake: tells the Checker the shot of `seq` is done and waits for its `ack` before the
    /// run moves on. Without the handshake feature it only pauses briefly.
    public func captured(seq: Int, ok: Bool, step: CalibrationStep? = nil) async throws {
        guard handshake else {
            try await Task.sleep(for: .milliseconds(300))
            return
        }
        let reply = try await request(.captured(seq: seq, ok: ok, step: step), expecting: "ack", timeout: 5)
        guard case .ack(let acked) = reply, acked == seq else { throw LinkError.refused("ack for another step") }
    }

    public func end() {
        if let checker = lock.withLock({ checker }), let data = try? CalibrationMessage.end.encoded() {
            try? session.send(data, toPeers: [checker], with: .reliable)
        }
        browser.stopBrowsingForPeers()
        session.disconnect()
    }

    private func request(_ message: CalibrationMessage, expecting type: String, timeout: Double) async throws -> CalibrationMessage {
        guard let checker = lock.withLock({ checker }) else { throw LinkError.noChecker }
        let data = try message.encoded()
        return try await withTimeout(timeout, .timeout(type)) {
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<CalibrationMessage, Error>) in
                self.lock.withLock { self.waiting[type] = c }
                do { try self.session.send(data, toPeers: [checker], with: .reliable) } catch {
                    self.lock.withLock { self.waiting[type] = nil }
                    c.resume(throwing: error)
                }
            }
        }
    }

    private func withTimeout<T: Sendable>(_ seconds: Double, _ error: LinkError,
                                          _ body: @escaping @Sendable () async throws -> T) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask { try await body() }
            group.addTask {
                try await Task.sleep(for: .seconds(seconds))
                throw error
            }
            defer { group.cancelAll() }
            guard let first = try await group.next() else { throw error }
            return first
        }.self
    }

    private func fail(_ type: String, _ error: Error) {
        lock.withLock { waiting.removeValue(forKey: type) }?.resume(throwing: error)
    }
}

extension CameraCalibrationLink: MCNearbyServiceBrowserDelegate {
    public func browser(_ browser: MCNearbyServiceBrowser, foundPeer peerID: MCPeerID, withDiscoveryInfo info: [String: String]?) {
        // Invite each Checker once: a second invitation while the first is still connecting is
        // declined by the Checker (one camera at a time), and that drops the first one too.
        let first = lock.withLock { () -> Bool in
            guard checker == nil, !invited.contains(peerID.displayName),
                  token == nil || info?["token"] == token else { return false }
            invited.insert(peerID.displayName)
            return true
        }
        guard info?["pv"] == String(CalibrationProtocol.version), first else { return }
        browser.invitePeer(peerID, to: session, withContext: nil, timeout: 10)
    }

    public func browser(_ browser: MCNearbyServiceBrowser, lostPeer peerID: MCPeerID) {}
}

extension CameraCalibrationLink: MCSessionDelegate {
    public func session(_ session: MCSession, peer peerID: MCPeerID, didChange state: MCSessionState) {
        switch state {
        case .connected:
            let c = lock.withLock { () -> CheckedContinuation<Void, Error>? in
                checker = peerID
                defer { connected = nil }
                return connected
            }
            c?.resume()
        case .notConnected:
            let pending = lock.withLock { () -> [CheckedContinuation<CalibrationMessage, Error>] in
                guard checker == peerID else { return [] }
                checker = nil
                defer { waiting.removeAll() }
                return Array(waiting.values)
            }
            pending.forEach { $0.resume(throwing: LinkError.noChecker) }
        default: break
        }
    }

    public func session(_ session: MCSession, didReceive data: Data, fromPeer peerID: MCPeerID) {
        guard let message = try? CalibrationMessage.decode(data) else { return }
        let type: String
        switch message {
        case .ready: type = "ready"
        case .shown: type = "shown"
        case .ack: type = "ack"
        case .error(_, let why):
            let all = lock.withLock { () -> [CheckedContinuation<CalibrationMessage, Error>] in
                defer { waiting.removeAll() }
                return Array(waiting.values)
            }
            all.forEach { $0.resume(throwing: LinkError.refused(why)) }
            return
        default: return
        }
        lock.withLock { waiting.removeValue(forKey: type) }?.resume(returning: message)
    }

    public func session(_ session: MCSession, didReceive stream: InputStream, withName streamName: String, fromPeer peerID: MCPeerID) {}
    public func session(_ session: MCSession, didStartReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, with progress: Progress) {}
    public func session(_ session: MCSession, didFinishReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, at localURL: URL?, withError error: Error?) {}
}
