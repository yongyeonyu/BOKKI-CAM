import Foundation
@preconcurrency import MultipeerConnectivity

/// CALIB1101: the camera end of the BOKKI Chart link. MultipeerConnectivity runs over Bluetooth and
/// peer-to-peer Wi-Fi, so the two devices need no router or server — only to be near each other.
/// Browses for `bokki-calib`, connects to the first Checker that speaks protocol v1, and turns the
/// request/answer pairs of the protocol into async calls.
public final class CameraCalibrationLink: NSObject, @unchecked Sendable {
    public enum LinkError: Error, LocalizedError, Equatable {
        case noChecker, timeout(String), refused(String), notLocked
        /// CALIB1102: the Checker's `ready.features` lacks what the call needs; nothing was sent.
        case unsupported(String)
        case invalid(String)
        /// A rejoin found no Checker with the QR's token: the Chart has gone back to a new QR.
        case newQRCode

        public var errorDescription: String? {
            switch self {
            case .noChecker: "No BOKKI Chart found nearby. Open its Calibration target screen."
            case .timeout(let what): "BOKKI Chart did not answer (\(what))."
            case .refused(let why): "BOKKI Chart refused: \(why)"
            case .notLocked: "BOKKI Chart's brightness is not locked."
            case .unsupported(let feature): "This BOKKI Chart version does not support \(feature). Update BOKKI Chart."
            case .invalid(let why): "Invalid colours: \(why)"
            case .newQRCode: "BOKKI Chart started a new session. Point the camera at its new QR code."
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
    /// Set once `hello` succeeded; a dropped link is rejoined with the same `hello`.
    private var helloDevice: String?
    /// CALIBDROP1101: every state change, send, reply, timeout and rejoin, for the run's link log.
    public var onEvent: (@Sendable (String) -> Void)?

    public init(displayName: String) {
        peer = MCPeerID(displayName: displayName)
        session = MCSession(peer: peer, securityIdentity: nil, encryptionPreference: .required)
        browser = MCNearbyServiceBrowser(peer: peer, serviceType: CalibrationProtocol.serviceType)
        super.init()
        session.delegate = self
        browser.delegate = self
    }

    /// Finds a Checker and completes the `hello`/`ready` handshake.
    /// Optional parts of the protocol the Checker listed in `ready`.
    public private(set) var features: [String] = []

    public func connect(device: String, token: String? = nil, timeout: Double = 15) async throws
        -> (device: String, display: CalibrationDisplayInfo, charts: [String], features: [String]) {
        lock.withLock { self.token = token }
        try await waitForChecker(timeout)
        let reply = try await send(.hello(device: device), expecting: "ready", timeout: 5)
        guard case .ready(let checkerDevice, let display, let charts, let features) = reply else {
            throw LinkError.refused("no ready")
        }
        guard display.brightnessLocked else { throw LinkError.notLocked }
        handshake = features.contains(CalibrationProtocol.handshakeFeature)
        self.features = features
        lock.withLock { helloDevice = device }
        return (checkerDevice, display, charts, features)
    }

    /// Browses until a Checker (the QR's one, when there is a token) joins the session.
    private func waitForChecker(_ timeout: Double) async throws {
        event("browse")
        try await withTimeout(timeout, .noChecker, onExit: { error in
            self.lock.withLock { () -> CheckedContinuation<Void, Error>? in
                defer { self.connected = nil }
                return self.connected
            }?.resume(throwing: error)
        }) {
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
                self.lock.withLock { self.connected = c }
                self.browser.startBrowsingForPeers()
            }
        }
        browser.stopBrowsingForPeers()
    }

    /// CALIBDROP1101 (user: "the link keeps dropping"): a run stopped half way when the link fell.
    /// Find the same Checker again and repeat `hello`; the caller then resends what was lost.
    private func rejoin() async throws {
        guard let device = lock.withLock({ () -> String? in
            checker = nil
            invited.removeAll()
            return helloDevice
        }) else { throw LinkError.noChecker }
        session.disconnect()
        do {
            try await waitForChecker(15)
        } catch LinkError.noChecker where lock.withLock({ token != nil }) {
            // The Chart keeps its token only for its rejoin window, then shows a fresh QR.
            throw LinkError.newQRCode
        }
        let reply = try await send(.hello(device: device), expecting: "ready", timeout: 5)
        guard case .ready = reply else { throw LinkError.refused("no ready") }
        event("rejoined")
    }

    /// Asks for a target and returns once the Checker says it is on screen. Retries once.
    public func show(_ target: CalibrationTarget, step: CalibrationStep? = nil) async throws
        -> (seq: Int, layout: CalibrationLayout?, patches: [CalibrationPatch]) {
        if case .patches = target {
            try require(CalibrationProtocol.customFeature)
            if let why = target.problem { throw LinkError.invalid(why) }
        }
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

    /// CALIB1102: shows the CAM's own colours (row-major, `rows * columns` patches) with the same
    /// fiducials, margin and gap as every chart, so the patch finder is unchanged. The returned
    /// patches carry the colours as drawn, with `clipped` set where `p3` was out of gamut.
    public func show(rows: Int, columns: Int, patches: [CalibrationCustomPatch], step: CalibrationStep? = nil) async throws
        -> (seq: Int, layout: CalibrationLayout?, patches: [CalibrationPatch]) {
        try await show(.patches(rows: rows, columns: columns, patches: patches), step: step)
    }

    /// CALIB1102: the Checker's showable charts. Needs the `catalog` feature.
    public func catalog() async throws -> [CalibrationChartInfo] {
        try require(CalibrationProtocol.catalogFeature)
        let reply = try await request(.catalogRequest, expecting: "catalog", timeout: 5)
        guard case .catalog(let rows) = reply else { throw LinkError.refused("no catalog") }
        return rows
    }

    /// CALIB1102: a chart's colours, without putting it on screen. Needs the `catalog` feature.
    public func describe(_ id: String) async throws -> (info: CalibrationChartInfo?, patches: [CalibrationPatch]) {
        try require(CalibrationProtocol.catalogFeature)
        let seq = lock.withLock { () -> Int in defer { nextSeq += 1 }; return nextSeq }
        let reply = try await request(.describe(seq: seq, id: id), expecting: "described", timeout: 5)
        guard case .described(_, let described, let info, let patches) = reply, described == id else {
            throw LinkError.refused("described another chart")
        }
        return (info, patches)
    }

    /// Never send a message whose feature the Checker did not list (an old Chart answers `error`).
    private func require(_ feature: String) throws {
        guard features.contains(feature) else { throw LinkError.unsupported(feature) }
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

    /// CALIBV2-1101: puts the run's result on the Checker's screen (when it lists `results`).
    public func showResult(_ result: CalibrationResult) async throws {
        let seq = lock.withLock { () -> Int in defer { nextSeq += 1 }; return nextSeq }
        let reply = try await request(.result(seq: seq, result: result), expecting: "ack", timeout: 5)
        guard case .ack(let acked) = reply, acked == seq else { throw LinkError.refused("ack for another step") }
    }

    public func end() {
        event("end")
        lock.withLock { helloDevice = nil }
        browser.stopBrowsingForPeers()
        guard let checker = lock.withLock({ checker }), let data = try? CalibrationMessage.end.encoded(),
              (try? session.send(data, toPeers: [checker], with: .reliable)) != nil else {
            session.disconnect()
            return
        }
        // CALIBEND1101 (Checker report): disconnecting at once often lost `end`, so the Checker took
        // it for a drop and held the last target. Give the reliable send time to leave first.
        let session = session
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 0.5) { session.disconnect() }
    }

    /// Sends and waits for the answer; when the link has fallen, rejoins (twice at most) and resends.
    private func request(_ message: CalibrationMessage, expecting type: String, timeout: Double) async throws -> CalibrationMessage {
        var rejoins = 0
        while true {
            do {
                return try await send(message, expecting: type, timeout: timeout)
            } catch LinkError.noChecker where rejoins < 2 && !Task.isCancelled {
                rejoins += 1
                event("dropped while waiting for \(type); rejoin \(rejoins)")
                try await rejoin()
            }
        }
    }

    private func send(_ message: CalibrationMessage, expecting type: String, timeout: Double) async throws -> CalibrationMessage {
        guard let checker = lock.withLock({ checker }) else { throw LinkError.noChecker }
        let data = try message.encoded()
        event("send, expecting \(type)")
        let reply = try await withTimeout(timeout, .timeout(type), onExit: { self.fail(type, $0) }) {
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<CalibrationMessage, Error>) in
                self.lock.withLock { self.waiting[type] = c }
                do { try self.session.send(data, toPeers: [checker], with: .reliable) } catch {
                    self.event("send failed: \(error.localizedDescription)")
                    self.fail(type, LinkError.noChecker)
                }
            }
        }
        event("got \(type)")
        return reply
    }

    /// Runs `body` for at most `seconds`. A continuation never resumes on its own when the task
    /// group is cancelled, so `onExit` resumes whatever `body` is waiting on — on time-out and on
    /// cancellation — or the group would wait for it forever.
    private func withTimeout<T: Sendable>(_ seconds: Double, _ error: LinkError,
                                          onExit: @escaping @Sendable (Error) -> Void,
                                          _ body: @escaping @Sendable () async throws -> T) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask { try await body() }
            group.addTask { [weak self] in
                do { try await Task.sleep(for: .seconds(seconds)) } catch {
                    onExit(CancellationError())
                    throw CancellationError()
                }
                self?.event("timed out: \(error.localizedDescription)")
                onExit(error)
                throw error
            }
            defer { group.cancelAll() }
            guard let first = try await group.next() else { throw error }
            return first
        }
    }

    private func event(_ text: String) { onEvent?(text) }

    private func fail(_ type: String, _ error: Error) {
        lock.withLock { waiting.removeValue(forKey: type) }?.resume(throwing: error)
    }
}

extension CameraCalibrationLink: MCNearbyServiceBrowserDelegate {
    public func browser(_ browser: MCNearbyServiceBrowser, foundPeer peerID: MCPeerID, withDiscoveryInfo info: [String: String]?) {
        // Invite each Checker once: a second invitation while the first is still connecting is
        // declined by the Checker (one camera at a time), and that drops the first one too.
        let context = lock.withLock { () -> Data?? in
            guard checker == nil,
                  let context = Self.invitation(info: info, name: peerID.displayName, token: token, invited: invited)
            else { return nil }
            invited.insert(peerID.displayName)
            return context
        }
        guard let context else { return }
        event("invite \(peerID.displayName)")
        browser.invitePeer(peerID, to: session, withContext: context, timeout: 10)
    }

    /// Whether to invite a peer, and with what context: nil to skip it, `.some(nil)` to invite without a
    /// token. The `pv` check comes first, so a peer seen with another version stays invitable. CALIB1101 QR
    /// connect: the token goes in the invitation, so the Chart accepts only the camera that read its QR.
    static func invitation(info: [String: String]?, name: String, token: String?, invited: Set<String>) -> Data?? {
        guard info?["pv"] == String(CalibrationProtocol.version), !invited.contains(name),
              token == nil || info?["token"] == token else { return nil }
        return .some(token.map { Data($0.utf8) })
    }

    public func browser(_ browser: MCNearbyServiceBrowser, lostPeer peerID: MCPeerID) {
        event("lost \(peerID.displayName)")
    }
}

extension CameraCalibrationLink: MCSessionDelegate {
    public func session(_ session: MCSession, peer peerID: MCPeerID, didChange state: MCSessionState) {
        event("\(peerID.displayName) " + (state == .connected ? "connected" : state == .connecting ? "connecting" : "not connected"))
        switch state {
        case .connected:
            let c = lock.withLock { () -> CheckedContinuation<Void, Error>? in
                checker = peerID
                defer { connected = nil }
                return connected
            }
            c?.resume()
        case .notConnected:
            let (pending, retry) = lock.withLock { () -> ([CheckedContinuation<CalibrationMessage, Error>], Bool) in
                guard checker == peerID else {
                    // An invitation that timed out or was declined: let the peer be invited again.
                    invited.remove(peerID.displayName)
                    return ([], connected != nil)
                }
                checker = nil
                defer { waiting.removeAll() }
                return (Array(waiting.values), false)
            }
            pending.forEach { $0.resume(throwing: LinkError.noChecker) }
            if retry {
                // Browsing again reports the peers still advertising; a pause keeps a busy Chart from a tight loop.
                let browser = browser
                DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 1) { [weak self] in
                    guard let self, self.lock.withLock({ self.connected != nil && self.checker == nil }) else { return }
                    browser.stopBrowsingForPeers()
                    browser.startBrowsingForPeers()
                }
            }
        default: break
        }
    }

    public func session(_ session: MCSession, didReceive data: Data, fromPeer peerID: MCPeerID) {
        guard let message = try? CalibrationMessage.decode(data) else { return }
        let type: String
        switch message {
        case .ready: type = "ready"
        case .shown: type = "shown"
        case .catalog: type = "catalog"
        case .described: type = "described"
        case .ack: type = "ack"
        case .error(_, let why):
            event("checker error: \(why)")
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
