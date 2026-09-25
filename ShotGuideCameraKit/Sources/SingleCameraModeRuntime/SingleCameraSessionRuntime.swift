#if os(iOS)
@preconcurrency import AVFoundation
import os

/// Owns session identity, session-family replacement, and canonical teardown.
/// Calls that mutate the session are serialized by the app capture-service actor.
public final class SingleCameraSessionRuntime: @unchecked Sendable {
    private struct State {
        var active: AVCaptureSession
        var retired: [AVCaptureSession] = []
    }

    private static let retiredSessionGenerations = 3
    private let state = OSAllocatedUnfairLock(initialState: State(
        active: SingleCameraSessionRuntime.makeSession(multiCam: false)
    ))
    private let lifecycleLock = OSAllocatedUnfairLock(initialState: ())

    public init() {}

    public var session: AVCaptureSession {
        state.withLock { $0.active }
    }

    var retiredSessionGenerationCount: Int {
        state.withLock { $0.retired.count }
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
        // A stripped session's dealloc still runs -[AVCaptureSession
        // _makeConfigurationLive:], which detaches outputs on the Fig sync queue.
        // If AVFoundation's own capturesession.notifications queue is mid-detach
        // on the same session, releasing it synchronously here makes the two
        // detaches race and __assert_rtn aborts (SESRACE925). Hand the evicted
        // sessions to a background queue so their final release lands after any
        // in-flight teardown notification has drained, never on this path.
        if !evicted.isEmpty {
            // Release after the current runloop/notification cycle so the Fig
            // detach the teardown commit just queued has drained; releasing on
            // the same tick lets dealloc's _makeConfigurationLive race it.
            Self.retirementDrainQueue.asyncAfter(deadline: .now() + 0.25) { _ = evicted }
        }
        return replacement
    }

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

    public func startRunning() {
        lifecycleLock.withLock { _ in
            let active = session
            if !active.isRunning { active.startRunning() }
        }
    }

    public func stopRunning() {
        lifecycleLock.withLock { _ in
            let active = session
            if active.isRunning { active.stopRunning() }
        }
    }

    /// Stops and removes the active session graph while preserving session identity.
    /// Calls that mutate the session are serialized by the app capture-service actor.
    public func tearDownActiveGraph() {
        lifecycleLock.withLock { _ in
            Self.teardown(session)
        }
    }

    deinit {
        Self.teardown(session)
    }

    private static func teardown(_ session: AVCaptureSession) {
        if session.isRunning { session.stopRunning() }
        session.beginConfiguration()
        session.controls.forEach(session.removeControl)
        for connection in session.connections { session.removeConnection(connection) }
        session.outputs.forEach(session.removeOutput)
        session.inputs.forEach(session.removeInput)
        session.commitConfiguration()
    }
}
#endif
