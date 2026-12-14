#if os(iOS)
@preconcurrency import AVFoundation
import CameraCore
import os

/// Owns session identity, session-family replacement, and canonical teardown.
/// Calls that mutate the session are serialized by the app capture-service actor.
public final class SingleCameraSessionRuntime: @unchecked Sendable {
    private struct State {
        var active: AVCaptureSession
        var retired: [AVCaptureSession] = []
        var previews: [ObjectIdentifier: SingleCameraNativePreviewBinding] = [:]
    }

    private static let retiredSessionGenerations = 3
    private let state = OSAllocatedUnfairLock(initialState: State(
        active: SingleCameraSessionRuntime.makeSession(multiCam: false)
    ))
    private let lifecycleLock = OSAllocatedUnfairLock(initialState: ())

    public init() {}

    /// Outcome of one start attempt. `.timedOut` means AVFoundation never returned
    /// from `startRunning()`; the session is then unusable and must be replaced.
    public enum SessionStartOutcome: Equatable, Sendable {
        case running
        case alreadyRunning
        case timedOut
    }

    /// FSTALL1026A: `AVCaptureSession.startRunning()` is synchronous and has no
    /// timeout of its own. When the media service wedges it never returns, so the
    /// caller needs its own bound. Four seconds is far above a normal start
    /// (measured 0.6 s on iPhone 18 Pro Max) and short enough to keep the UI
    /// responsive instead of freezing until the app is killed.
    public static let startTimeout: Duration = .seconds(4)

    /// Sessions whose `startRunning()` never returned. They must never be stopped,
    /// reconfigured, or released: a thread is still blocked inside them, and
    /// `stopRunning()`/`beginConfiguration()` would wait on the same wedged service.
    private static let wedgedSessions = OSAllocatedUnfairLock(initialState: Set<ObjectIdentifier>())

    /// True when the active session is one that failed to start.
    public var hasWedgedSession: Bool {
        let active = session
        return Self.isWedged(active)
    }

    static func isWedged(_ session: AVCaptureSession) -> Bool {
        wedgedSessions.withLock { $0.contains(ObjectIdentifier(session)) }
    }

    public var session: AVCaptureSession {
        state.withLock { $0.active }
    }

    var retiredSessionGenerationCount: Int {
        state.withLock { $0.retired.count }
    }

    public var processLifetimeQuarantineCount: Int {
        Self.processLifetimeQuarantine.withLock { $0.count }
    }

    @discardableResult
    public func replaceSessionIfNeeded(multiCam: Bool) -> Bool {
        lifecycleLock.withLock { _ in
            let oldSession = session
            guard (oldSession is AVCaptureMultiCamSession) != multiCam else { return false }
            _ = replaceActiveSession(oldSession, multiCam: multiCam)
            return true
        }
    }

    /// Fully releases the current graph and publishes a fresh session of the
    /// same family. A stopped, stripped capture session can retain stale media
    /// service state after backgrounding, so lifecycle reset must not reuse it.
    @discardableResult
    public func recreateSessionPreservingFamily() -> AVCaptureSession {
        lifecycleLock.withLock { _ in
            let oldSession = session
            return replaceActiveSession(
                oldSession,
                multiCam: oldSession is AVCaptureMultiCamSession
            )
        }
    }

    private func replaceActiveSession(
        _ oldSession: AVCaptureSession,
        multiCam: Bool
    ) -> AVCaptureSession {
        // PRVCRS1003: remove previews before stripping their old graph. A view
        // may still exist, but no queued bind may attach to this retired identity.
        detachPreviews(from: oldSession)
        // FSTALL1026A: a session whose startRunning() never returned still has a
        // thread inside it. Tearing it down would wait on the same wedged media
        // service, and releasing it could deallocate under that thread. Publish the
        // replacement and keep the wedged one for the process lifetime instead.
        // REVTOP1027: this check runs before anything reads the old session —
        // `outputs` takes the same lock the wedged start thread holds. The
        // quarantined session keeps its outputs alive on its own.
        if Self.isWedged(oldSession) {
            let replacement = Self.makeSession(multiCam: multiCam)
            Self.processLifetimeQuarantine.withLock { $0.append(oldSession) }
            state.withLock { $0.active = replacement }
            return replacement
        }
        // CRASH1001A: retain outputs alongside quarantined sessions. Pending
        // Fig configuration notifications must not observe deallocated outputs.
        if #available(iOS 26.7, *) {
            let outputs = oldSession.outputs
            Self.retiredOutputs.withLock { $0.append(contentsOf: outputs) }
        }
        Self.teardown(oldSession)
        let replacement = Self.makeSession(multiCam: multiCam)
        let evicted: [AVCaptureSession] = state.withLock { state in
            state.active = replacement
            state.retired.append(oldSession)
            guard state.retired.count > Self.retiredSessionGenerations else { return [] }
            let overflow = state.retired.count - Self.retiredSessionGenerations
            let removed = Array(state.retired.prefix(overflow))
            state.retired.removeFirst(overflow)
            return removed
        }
        // iOS 26.7 and 27.2 can assert in AVCaptureOutput.detachFromFigCaptureSession
        // when a stripped session is deallocated even after a delayed release.
        // IP11OPT001 reproduced the same dealloc assertion on iPhone 11 Pro/26.7.
        // Keep evicted sessions alive on these OS versions so AVFoundation
        // never performs that second detach while capture continues. Their
        // inputs, outputs, controls, and connections were removed by teardown.
        if !evicted.isEmpty {
            if #available(iOS 26.7, *) {
                Self.processLifetimeQuarantine.withLock { $0.append(contentsOf: evicted) }
            } else {
                Self.retirementDrainQueue.asyncAfter(deadline: .now() + 0.25) { _ = evicted }
            }
        }
        return replacement
    }

    private static let retiredOutputs = OSAllocatedUnfairLock(initialState: [AVCaptureOutput]())

    private static let processLifetimeQuarantine = OSAllocatedUnfairLock(initialState: [AVCaptureSession]())

    /// Serialized queue that owns the final release of retired sessions, keeping
    /// their dealloc off the lifecycle/notification path (see SESRACE925).
    private static let retirementDrainQueue = DispatchQueue(
        label: "com.taption.shotguide.session-retirement-drain"
    )

    private static func makeSession(multiCam: Bool) -> AVCaptureSession {
        let session: AVCaptureSession = multiCam ? AVCaptureMultiCamSession() : AVCaptureSession()
        // The capture service selects the device color space for each format.
        // Keep AVFoundation from replacing that choice during graph changes.
        session.automaticallyConfiguresCaptureDeviceForWideColor = false
        return session
    }

    @discardableResult
    public func startRunning() -> SessionStartOutcome {
        startRunning(timeout: Self.startTimeout)
    }

    /// Starts the active session and gives up after `timeout`.
    ///
    /// The blocking AVFoundation call deliberately runs **outside** `lifecycleLock`:
    /// holding the lock across a call that can never return is what made the
    /// 2026-10-26 freeze unrecoverable — the session replacement that is the only
    /// way out needs the same lock. The capture-service actor already serializes
    /// graph mutation, so the lock is defence in depth rather than the serializer.
    ///
    /// Each attempt gets its own queue because a wedged attempt parks its thread
    /// permanently; a shared queue would leave every later start waiting behind it.
    @discardableResult
    public func startRunning(timeout: Duration) -> SessionStartOutcome {
        let active = session
        if active.isRunning { return .alreadyRunning }
        let semaphore = DispatchSemaphore(value: 0)
        let queue = DispatchQueue(
            label: "com.taption.shotguide.session-start-\(UUID().uuidString)",
            qos: .userInitiated
        )
        queue.async {
            if !active.isRunning { active.startRunning() }
            semaphore.signal()
        }
        let seconds = Self.seconds(timeout)
        guard semaphore.wait(timeout: .now() + seconds) == .success else {
            Self.wedgedSessions.withLock { _ = $0.insert(ObjectIdentifier(active)) }
            return .timedOut
        }
        return .running
    }

    private static func seconds(_ duration: Duration) -> Double {
        let components = duration.components
        return Double(components.seconds)
            + Double(components.attoseconds) / 1_000_000_000_000_000_000
    }

    public func stopRunning() {
        lifecycleLock.withLock { _ in
            let active = session
            // A wedged session reports not-running anyway; the guard keeps a future
            // caller from waiting on a stop that can never finish.
            guard !Self.isWedged(active), active.isRunning || active.isInterrupted else { return }
            active.stopRunning()
        }
    }

    /// Stops and removes the active session graph while preserving session identity.
    /// Calls that mutate the session are serialized by the app capture-service actor.
    public func tearDownActiveGraph() {
        lifecycleLock.withLock { _ in
            detachPreviews(from: session)
            Self.teardown(session)
        }
    }

    deinit {
        detachPreviews(from: session)
        Self.teardown(session)
    }

    /// Called only on the same capture-service executor as graph configuration.
    /// Never enter from a UIView update; setSession itself commits the graph.
    @discardableResult
    public func applyPreviewBinding(
        _ binding: SingleCameraNativePreviewBinding,
        request: SingleCameraNativePreviewBinding.Request
    ) -> SingleCameraNativePreviewBinding.Outcome {
        lifecycleLock.withLock { _ in
            guard binding.isCurrent(request) else { return .superseded }
            let key = ObjectIdentifier(binding)
            guard let requestedSession = request.session else {
                if binding.layer.session != nil { binding.layer.session = nil }
                _ = state.withLock { $0.previews.removeValue(forKey: key) }
                return .detached
            }
            guard requestedSession === session else { return .retiredSession }
            let changed = binding.layer.session !== requestedSession
            if changed { binding.layer.session = requestedSession }
            // Cancellation can arrive while AVFoundation is committing. Drain
            // the superseded attachment here before the next actor operation.
            guard binding.isCurrent(request) else {
                binding.layer.session = nil
                _ = state.withLock { $0.previews.removeValue(forKey: key) }
                return .superseded
            }
            state.withLock { $0.previews[key] = binding }
            return changed ? .attached : .unchanged
        }
    }

    private func detachPreviews(from session: AVCaptureSession) {
        let previews = state.withLock { state in
            let matching = state.previews.filter { $0.value.layer.session === session }
            for key in matching.keys { state.previews.removeValue(forKey: key) }
            return Array(matching.values)
        }
        for preview in previews { preview.layer.session = nil }
    }

    private static func teardown(_ session: AVCaptureSession) {
        // FSTALL1026A: never touch a session whose startRunning() never returned.
        // Both calls below go through the media service that is already stuck.
        if isWedged(session) { return }
        // FIX26-1028: an interrupted session reports isRunning == false but resumes on its own
        // when the interruption ends, taking the camera back from its replacement. Stop it too.
        if session.isRunning || session.isInterrupted { session.stopRunning() }
        session.beginConfiguration()
        session.controls.forEach(session.removeControl)
        for connection in session.connections { session.removeConnection(connection) }
        session.outputs.forEach(session.removeOutput)
        session.inputs.forEach(session.removeInput)
        _ = try? runCatchingObjCException { session.commitConfiguration() }
    }
}
#endif
