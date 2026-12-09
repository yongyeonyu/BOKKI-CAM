@preconcurrency import AVFoundation
import AudioToolbox
import CameraContracts
import CameraModesKit
import SingleCameraModeRuntime
import enum CameraCore.CameraPhysicalOrientation
import struct CameraCore.CameraOrientationResolution
import enum CameraCore.MultiPhotoFocusPointMapper
import struct CameraCore.OverlayVectorDocument
import enum CameraCore.HorizonLockMode
import enum CameraCore.HorizonLockGeometry
import enum CameraCore.VideoFramingGeometry
import CameraUI
import CoreImage
import CoreVideo
import MetalKit
import SwiftUI
import UIKit
import Vision

// RFC0131006: keep native layer binding, representable lifetime and coordinate conversion together.
/// Displays the live capture session with AVFoundation's hardware-backed preview.
///
/// The user-facing preview stays on the session's native preview layer. The
/// sensor driver is enabled only for paths that actually consume copied frames,
/// such as panorama, quality processing, LUT, or analysis overlays.
/// Session attachment and removal are serialized by the capture-service actor.
struct CameraNativePreviewLayerReference: @unchecked Sendable {
    let binding: SingleCameraNativePreviewBinding
    let request: SingleCameraNativePreviewBinding.Request

    var layer: AVCaptureVideoPreviewLayer { binding.layer }
}

struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession
    let sensorDriver: CameraSensorDriver?
    let connectionGeneration: Int
    let allowsSessionBinding: Bool
    let onBindingRequest: (CameraNativePreviewLayerReference) async -> SingleCameraNativePreviewBinding.Outcome
    let fillsBounds: Bool
    let mirrored: Bool
    let rotationAngle: CGFloat
    let usesHorizonLevelRotation: Bool
    let coordinateConverter: CameraPreviewCoordinateConverter?
    /// HANG1026B: the active video device, supplied as data.
    ///
    /// `CameraPreviewView` used to derive it from `session.inputs` on the main
    /// thread. `-[AVCaptureSession inputs]` takes the session's `@synchronized`
    /// lock, which the capture actor holds for the whole of `startRunning()`, so
    /// a layout pass during a session start blocked the main thread. On
    /// 2026-10-26 that block outlived the system's exit watchdog and iOS killed
    /// the app with 0x8BADF00D (see HANG1026B).
    let videoDeviceID: String?

    init(
        session: AVCaptureSession,
        sensorDriver: CameraSensorDriver? = nil,
        connectionGeneration: Int = 0,
        allowsSessionBinding: Bool = true,
        onBindingRequest: @escaping (CameraNativePreviewLayerReference) async -> SingleCameraNativePreviewBinding.Outcome,
        fillsBounds: Bool = true,
        mirrored: Bool = false,
        rotationAngle: CGFloat = 90,
        usesHorizonLevelRotation: Bool = true,
        coordinateConverter: CameraPreviewCoordinateConverter? = nil,
        videoDeviceID: String? = nil
    ) {
        self.session = session
        self.sensorDriver = sensorDriver
        self.connectionGeneration = connectionGeneration
        self.allowsSessionBinding = allowsSessionBinding
        self.onBindingRequest = onBindingRequest
        self.fillsBounds = fillsBounds
        self.mirrored = mirrored
        self.rotationAngle = rotationAngle
        self.usesHorizonLevelRotation = usesHorizonLevelRotation
        self.coordinateConverter = coordinateConverter
        self.videoDeviceID = videoDeviceID
    }

    func makeUIView(context: Context) -> CameraPreviewView {
        let view = CameraPreviewView(frame: .zero)
        apply(to: view)
        return view
    }

    func updateUIView(_ uiView: CameraPreviewView, context: Context) {
        apply(to: uiView)
    }

    /// REVTOP1027: make and update push the same state, so they share one body.
    private func apply(to view: CameraPreviewView) {
        view.onBindingRequest = onBindingRequest
        view.setFillsBounds(fillsBounds)
        view.configure(
            session: session,
            sensorDriver: sensorDriver,
            connectionGeneration: connectionGeneration,
            allowsSessionBinding: allowsSessionBinding,
            mirrored: mirrored,
            rotationAngle: rotationAngle,
            usesHorizonLevelRotation: usesHorizonLevelRotation,
            videoDeviceID: videoDeviceID
        )
        view.setCoordinateConverter(coordinateConverter)
        coordinateConverter?.attach(view)
    }

    static func dismantleUIView(_ uiView: CameraPreviewView, coordinator: ()) {
        uiView.disconnect()
    }
}

@MainActor
final class CameraPreviewCoordinateConverter {
    private weak var view: CameraPreviewView?
    private weak var lutView: LUTCameraPreviewView?

    func attach(_ view: CameraPreviewView) {
        self.view = view
        lutView = nil
    }

    func attach(_ view: LUTCameraPreviewView) {
        lutView = view
        self.view = nil
    }

    func detach(_ view: CameraPreviewView) {
        if self.view === view { self.view = nil }
    }

    func detach(_ view: LUTCameraPreviewView) {
        if lutView === view { lutView = nil }
    }

    func layerRect(fromMetadataRect rect: CGRect, fallbackSize: CGSize) -> CGRect {
        view?.layerRect(fromMetadataRect: rect) ?? CGRect(
            x: rect.minX * fallbackSize.width,
            y: rect.minY * fallbackSize.height,
            width: rect.width * fallbackSize.width,
            height: rect.height * fallbackSize.height
        )
    }

    func captureDevicePoint(fromLayerPoint point: CGPoint) -> CGPoint? {
        if let lutView {
            return lutView.captureDevicePoint(fromLayerPoint: point)
        }
        return view?.captureDevicePoint(fromLayerPoint: point)
    }
}

final class CameraPreviewView: UIView {
    var onBindingRequest: ((CameraNativePreviewLayerReference) async -> SingleCameraNativePreviewBinding.Outcome)?
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }

    private var previewLayer: AVCaptureVideoPreviewLayer {
        layer as! AVCaptureVideoPreviewLayer
    }

    private var isMirrored = false
    private var rotationAngle: CGFloat = 90
    private var usesHorizonLevelRotation = true
    private var rotationCoordinator: AVCaptureDevice.RotationCoordinator?
    private var performancePreviewObservation: NSKeyValueObservation?
    private var rotationObservation: NSKeyValueObservation?
    private var rotationDeviceID: String?
    private var connectionGeneration = -1
    private lazy var nativeBinding = SingleCameraNativePreviewBinding(layer: previewLayer)
    private var bindingTask: Task<Void, Never>?
    private var pendingBindingSession: AVCaptureSession?
    private var pendingBindingStart: DispatchWorkItem?
    /// PRVBLACK1125: a bind refused as `notReady` (a take starting or running, or a graph still being
    /// configured) is asked again, since no view update may follow to ask for it.
    private var bindingRetry: DispatchWorkItem?
    private var bindingRetryCount = 0
    private weak var sensorDriver: CameraSensorDriver?
    private var sensorOrientationObserverID: UUID?
    private weak var coordinateConverter: CameraPreviewCoordinateConverter?
    /// HANG1026B: resolved from the ID the controller publishes, never from
    /// `session.inputs`. Reading the session on the main thread blocks while the
    /// capture actor is inside `startRunning()`, which holds the session lock.
    private var videoDevice: AVCaptureDevice?
    private var videoDeviceID: String?

    func setFillsBounds(_ fillsBounds: Bool) {
        previewLayer.videoGravity = fillsBounds ? .resizeAspectFill : .resizeAspect
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        previewLayer.videoGravity = .resizeAspectFill
        if CameraPerformanceProbe.enabled {
            performancePreviewObservation = previewLayer.observe(\.isPreviewing, options: [.initial, .new]) { layer, _ in
                CameraPerformanceProbe.shared.setPreviewing(layer.isPreviewing)
            }
        }
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        backgroundColor = .black
        previewLayer.videoGravity = .resizeAspectFill
    }

    func configure(
        session: AVCaptureSession,
        sensorDriver: CameraSensorDriver?,
        connectionGeneration: Int,
        allowsSessionBinding: Bool = true,
        mirrored: Bool,
        rotationAngle: CGFloat,
        usesHorizonLevelRotation: Bool,
        videoDeviceID: String? = nil
    ) {
        // PRVCRS1003: a stale representable snapshot cannot roll back the
        // committed generation, orientation, or a newer pending bind.
        guard connectionGeneration >= self.connectionGeneration else { return }
        isMirrored = mirrored
        bindSensorDriver(sensorDriver)
        cacheVideoDevice(videoDeviceID)
        self.rotationAngle = rotationAngle
        self.usesHorizonLevelRotation = usesHorizonLevelRotation
        // PRVCRS1003: invalidate a pending attachment immediately, while
        // retaining an existing same-session preview during warm transitions.
        guard allowsSessionBinding else {
            cancelPendingBinding()
            return
        }
        let needsSessionRebind = previewLayer.session !== session
            || self.connectionGeneration != connectionGeneration
        if needsSessionRebind {
            let sessionChanged = previewLayer.session !== session
            let previousGeneration = self.connectionGeneration
            if previousGeneration != connectionGeneration { bindingRetryCount = 0 }
            invalidateRotationCoordinator()
            self.connectionGeneration = connectionGeneration
            // setSession is a capture-graph mutation, even though the layer is
            // hosted by UIKit. Main-thread binding caused PRVCRS1003 SIGABRT.
            if sessionChanged {
                requestBinding(to: session, previousGeneration: previousGeneration)
                return
            }
            recordBinding(to: session, previousGeneration: previousGeneration, reason: "generation_only")
        }
        configureRotationCoordinator(for: videoDevice)
        updateConnection()
    }

    /// HANG1026B: the only place the preview view learns which device it shows.
    ///
    /// `AVCaptureDevice(uniqueID:)` is a registry lookup and does not touch the
    /// capture session, so it cannot contend with a running `startRunning()`.
    private func cacheVideoDevice(_ identifier: String?) {
        guard identifier != videoDeviceID else { return }
        videoDeviceID = identifier
        videoDevice = identifier.flatMap { AVCaptureDevice(uniqueID: $0) }
        // The coordinator is bound to one device; a sensor change needs a new one.
        if rotationDeviceID != videoDevice?.uniqueID {
            invalidateRotationCoordinator()
        }
    }

    /// PSTART1025V: one 60Hz frame is 16.7ms and the mode change that discards a
    /// fresh binding was measured 15-19ms after the request, so the window has to
    /// clear a frame with margin. 150ms also covers the graph commit that the
    /// binding was previously racing.
    ///
    /// PSTART1025V #19: the window is measurable instead of fixed.
    /// `-camera.previewBindingSettleDelayMs 0` removes the wait for one run, so the
    /// `+158ms` this window adds to a cold start can be attributed to it directly rather
    /// than inferred. A launch argument rather than a build variant keeps both arms of the
    /// comparison on one binary, which is the only way to separate the window from thermal
    /// drift on this device.
    ///
    /// SETTLE1026D: the window stays for the launch binding too, and the two
    /// measurements that decided it are here rather than in a commit message.
    ///
    /// *What the window costs.* On the 18 Pro Max (`thermal=fair`, 5 launches per arm,
    /// `-ShotGuideInitialMode photo`), removing it moved the request offset and the
    /// attach by ~150ms and changed nothing else:
    ///
    ///     window 0ms     request +5.7…6.0ms     commit 492-521ms   attach 1186-1312ms
    ///     window 150ms   request +155.8…165.4ms commit 497-542ms   attach 1359-1408ms
    ///
    /// No `superseded` in any of those 10 launches and no transition started before
    /// the attach — because nothing changed modes. That is the trap: an idle launch
    /// cannot show what the window is for.
    ///
    /// *What the window buys.* Drive one transition right after launch
    /// (`-ShotGuideUITestSessionChurn`) and the exempted launch binding reproduces
    /// PSTART1025V #8 exactly:
    ///
    ///     launch binding  delay 0ms    -> superseded, round_trip 1014.8ms
    ///     next binding    delay 150ms  -> attached,   round_trip  559.5ms
    ///
    /// The transition waits on the actor for the whole superseded commit. So the
    /// window trades 150ms of preview latency for not paying ~1s when a mode change
    /// follows a launch — which is what profile restore does whenever it needs a new
    /// graph. Keep it.
    private static let bindingSettleMilliseconds: Int = {
        let key = "camera.previewBindingSettleDelayMs"
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: key) != nil else { return 150 }
        return max(0, defaults.integer(forKey: key))
    }()

    private static var bindingSettleDelay: DispatchTimeInterval {
        .milliseconds(bindingSettleMilliseconds)
    }

    /// True once this view has asked for a binding at all. Recorded so a run can
    /// tell the launch binding from the ones that follow a transition.
    private var hasRequestedAnyBinding = false

    private func requestBinding(to session: AVCaptureSession, previousGeneration: Int) {
        guard pendingBindingSession !== session, onBindingRequest != nil else { return }
        cancelPendingBinding()
        pendingBindingSession = session
        let isLaunchBinding = !hasRequestedAnyBinding
        hasRequestedAnyBinding = true
        // The window value was invisible in the log, which is how a review of this
        // file had to infer it from the offset. Record it with the request instead.
        CameraDiagnostics.shared.record("single_preview_binding_settle", fields: [
            "launch": String(isLaunchBinding),
            "delay_ms": String(Self.bindingSettleMilliseconds),
            "window_ms": String(Self.bindingSettleMilliseconds),
            "generation": String(connectionGeneration)
        ])
        // PSTART1025V: `layer.session` costs ~0.14s on a settled session but
        // 0.7-1.8s when it lands in the same update cycle as a graph commit, and
        // it holds the capture-service actor the whole time. A mode change
        // issued right after the previous transition finished replaces this view
        // before the commit lands, so the wait buys nothing: on the 18 Pro Max
        // the creator transition spent 1007ms of its 1706ms inside a discarded
        // bind, and during rapid mode cycling no bind ever landed at all (22
        // consecutive `superseded` commits, 6.2s-62.9s of the probe run).
        // Let the session settle, then bind once; a mode change that arrives
        // during the wait cancels the request through `cancelPendingBinding`
        // instead of paying for a commit that is thrown away.
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.pendingBindingSession === session else { return }
            self.beginBinding(to: session, previousGeneration: previousGeneration)
        }
        pendingBindingStart = work
        DispatchQueue.main.asyncAfter(
            deadline: .now() + Self.bindingSettleDelay,
            execute: work
        )
    }

    private func beginBinding(to session: AVCaptureSession, previousGeneration: Int) {
        pendingBindingStart = nil
        guard previewLayer.session !== session else {
            // A bind that started before this request settled the layer first.
            pendingBindingSession = nil
            configureRotationCoordinator(for: videoDevice)
            updateConnection()
            recordBinding(
                to: session,
                previousGeneration: previousGeneration,
                reason: "settled_before_commit"
            )
            return
        }
        guard let onBindingRequest else {
            pendingBindingSession = nil
            return
        }
        let binding = nativeBinding
        let request = binding.request(session: session)
        let reference = CameraNativePreviewLayerReference(binding: binding, request: request)
        // PSTART1025V: `applyPreviewBinding` reports its own `apply_ms`, but not
        // how long the request waited for the capture-service actor first. The
        // split decides whether a slow bind is queueing or the graph commit.
        let requestedAt = ProcessInfo.processInfo.systemUptime
        // HANG1026B: `isRunning` takes the session lock that the capture actor
        // holds for the whole of `startRunning()`, and a bind is requested exactly
        // in that window. Record the readback off the main thread.
        let requestedRevision = request.revision
        let requestedGeneration = connectionGeneration
        let boundAlready = previewLayer.session === session
        DispatchQueue.global(qos: .utility).async { [weak session] in
            CameraDiagnostics.shared.record("single_preview_binding_requested", fields: [
                "revision": String(requestedRevision),
                "generation": String(requestedGeneration),
                "previous_generation": String(previousGeneration),
                "session_bound": String(boundAlready),
                "session_running": String(session?.isRunning ?? false)
            ])
        }
        bindingTask = Task { [weak self] in
            let outcome = await onBindingRequest(reference)
            CameraDiagnostics.shared.record("single_preview_binding_round_trip", fields: [
                "revision": String(request.revision),
                "round_trip_ms": String(format: "%.1f",
                    (ProcessInfo.processInfo.systemUptime - requestedAt) * 1_000),
                "outcome": outcome.rawValue
            ])
            guard let self, binding.isCurrent(request), !Task.isCancelled else { return }
            self.pendingBindingSession = nil
            self.bindingTask = nil
            guard outcome.isBound, self.previewLayer.session === session else {
                if outcome == .notReady { self.scheduleBindingRetry(to: session, generation: requestedGeneration) }
                return
            }
            self.bindingRetryCount = 0
            self.configureRotationCoordinator(for: videoDevice)
            self.updateConnection()
            self.recordBinding(to: session, previousGeneration: previousGeneration, reason: "session_changed")
        }
    }

    /// PRVBLACK1125: a take started before the first bind (a probe, or a shutter press right at launch) left
    /// the layer unbound, and the viewfinder black, until the app was opened again. Ask again after
    /// 0.5 s, doubling up to 4 s while the take runs; a newer request, a new session or a disconnect cancels it.
    private func scheduleBindingRetry(to session: AVCaptureSession, generation: Int) {
        bindingRetry?.cancel()
        let delay = min(4.0, 0.5 * pow(2.0, Double(min(bindingRetryCount, 3))))
        bindingRetryCount += 1
        if bindingRetryCount == 1 {
            CameraDiagnostics.shared.record("single_preview_binding_retry_scheduled", fields: [
                "delay_ms": String(Int(delay * 1_000)), "generation": String(generation)
            ])
        }
        let work = DispatchWorkItem { [weak self, weak session] in
            guard let self, let session else { return }
            self.bindingRetry = nil
            guard self.window != nil, self.connectionGeneration == generation,
                  self.previewLayer.session !== session, self.pendingBindingSession == nil else { return }
            self.requestBinding(to: session, previousGeneration: generation)
        }
        bindingRetry = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func cancelPendingBinding() {
        bindingRetry?.cancel()
        bindingRetry = nil
        pendingBindingStart?.cancel()
        pendingBindingStart = nil
        guard bindingTask != nil else {
            pendingBindingSession = nil
            return
        }
        let reference = CameraNativePreviewLayerReference(
            binding: nativeBinding,
            request: nativeBinding.request(session: nil)
        )
        bindingTask?.cancel()
        bindingTask = nil
        pendingBindingSession = nil
        // PRVCRS1003: invalidating the token alone cannot drain an attachment
        // whose actor operation already finished but UI completion is pending.
        // A later ready request supersedes this nil command, preserving its bind.
        if let onBindingRequest {
            Task { _ = await onBindingRequest(reference) }
        }
    }

    private func recordBinding(to session: AVCaptureSession, previousGeneration: Int, reason: String) {
        let generation = connectionGeneration
        var fields = diagnosticVisibilityFields()
        fields["generation"] = String(generation)
        fields["previous_generation"] = String(previousGeneration)
        fields["rebind_reason"] = reason
        fields["session_bound"] = String(previewLayer.session === session)
        // HANG1026B: a bind completes inside the window where the capture actor is
        // still inside `startRunning()`, which holds the session lock. Reading
        // `isRunning`/`isInterrupted` here would block the main thread for the
        // length of that start, so read them on a utility queue like the readbacks.
        DispatchQueue.global(qos: .utility).async { [weak session] in
            var payload = fields
            payload["session_running"] = String(session?.isRunning ?? false)
            payload["session_interrupted"] = String(session?.isInterrupted ?? false)
            CameraDiagnostics.shared.record("single_preview_layer_bound", fields: payload)
        }
        scheduleReadbacks(for: session, generation: generation)
    }

    func setCoordinateConverter(_ converter: CameraPreviewCoordinateConverter?) {
        coordinateConverter = converter
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        previewLayer.frame = bounds
        updateConnection()
    }

    func layerRect(fromMetadataRect rect: CGRect) -> CGRect {
        previewLayer.layerRectConverted(fromMetadataOutputRect: rect)
    }

    func captureDevicePoint(fromLayerPoint point: CGPoint) -> CGPoint {
        previewLayer.captureDevicePointConverted(fromLayerPoint: point)
    }

    func disconnect() {
        coordinateConverter?.detach(self)
        coordinateConverter = nil
        bindSensorDriver(nil)
        invalidateRotationCoordinator()
        cancelPendingBinding()
        let binding = nativeBinding
        let request = binding.request(session: nil)
        let reference = CameraNativePreviewLayerReference(binding: binding, request: request)
        if let onBindingRequest {
            // A retained reference keeps the layer alive until actor teardown.
            Task { _ = await onBindingRequest(reference) }
        }
    }

    private func bindSensorDriver(_ driver: CameraSensorDriver?) {
        guard sensorDriver !== driver else { return }
        if let sensorOrientationObserverID {
            sensorDriver?.removePreviewOrientationObserver(sensorOrientationObserverID)
        }
        sensorDriver = driver
        sensorOrientationObserverID = nil
        guard let driver else { return }
        let id = UUID()
        sensorOrientationObserverID = id
        driver.addPreviewOrientationObserver(id) { [weak self] in
            DispatchQueue.main.async { [weak self] in
                self?.updateConnection()
            }
        }
    }

    private func updateConnection() {
        guard let connection = previewLayer.connection else { return }
        let sensorAngle = sensorDriver?.previewOrientationTargetSnapshot.map {
            CGFloat($0.previewRotationDegrees)
        }
        #if targetEnvironment(macCatalyst)
        // FIRSTGAP1209: a Mac camera has no gravity and the portrait angles below turned its picture 90°; the
        // system's own angle for the camera (0 for a built-in or desk camera) is used instead.
        _ = sensorAngle
        let resolvedAngle = rotationCoordinator?.videoRotationAngleForHorizonLevelCapture ?? 0
        #else
        let resolvedAngle = usesHorizonLevelRotation
            ? sensorAngle
                ?? rotationCoordinator?.videoRotationAngleForHorizonLevelCapture
                ?? rotationAngle
            : (sensorAngle ?? rotationAngle)
        #endif
        if connection.isVideoRotationAngleSupported(resolvedAngle) {
            connection.videoRotationAngle = resolvedAngle
        }
        if connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = isMirrored
        }
        if CameraDiagnostics.shared.shouldSample("native_preview_connection", interval: 0.1) {
            var fields = diagnosticVisibilityFields()
            fields["requested_rotation"] = String(describing: resolvedAngle)
            fields["actual_rotation"] = String(describing: connection.videoRotationAngle)
            fields["rotation_supported"] = String(connection.isVideoRotationAngleSupported(resolvedAngle))
            fields["actual_mirror"] = String(connection.isVideoMirrored)
            fields["uses_horizon_level_rotation"] = String(usesHorizonLevelRotation)
            if CameraDiagnostics.shared.shouldSample("native_device_state", interval: 1),
               let device = videoDevice {
                fields.merge(CameraDiagnostics.deviceFields(device)) { _, new in new }
            }
            CameraDiagnostics.shared.record("native_preview_connection_readback", fields: fields)
        }

    }

    private func diagnosticVisibilityFields() -> [String: String] {
        var effectiveAlpha = CGFloat(1)
        var hiddenAncestor = false
        var ancestor: UIView? = self
        while let view = ancestor {
            effectiveAlpha *= view.alpha
            hiddenAncestor = hiddenAncestor || view.isHidden
            ancestor = view.superview
        }
        let visibleBounds: String
        if let window {
            let windowRect = convert(bounds, to: window).intersection(window.bounds)
            visibleBounds = "\(Int(windowRect.width.rounded()))x\(Int(windowRect.height.rounded()))"
        } else {
            visibleBounds = "unattached"
        }
        return [
            "layer_bounds": "\(Int(bounds.width.rounded()))x\(Int(bounds.height.rounded()))",
            "window_attached": String(window != nil),
            "view_hidden": String(isHidden),
            "hidden_ancestor": String(hiddenAncestor),
            "view_alpha": String(format: "%.3f", alpha),
            "effective_alpha": String(format: "%.3f", effectiveAlpha),
            "visible_bounds": visibleBounds
        ]
    }

    private func scheduleReadbacks(for session: AVCaptureSession, generation: Int) {
        for delayMilliseconds in SingleCameraPreviewReadbackPolicy.delayMilliseconds {
            DispatchQueue.main.asyncAfter(
                deadline: .now() + .milliseconds(delayMilliseconds)
            ) { [weak self, weak session] in
                guard let self else {
                    CameraDiagnostics.shared.record("single_preview_layer_readback_skipped", fields: [
                        "delay_ms": String(delayMilliseconds),
                        "generation": String(generation),
                        "reason": "view_deallocated"
                    ])
                    return
                }
                guard let session else {
                    CameraDiagnostics.shared.record("single_preview_layer_readback_skipped", fields: [
                        "delay_ms": String(delayMilliseconds),
                        "generation": String(generation),
                        "reason": "session_deallocated"
                    ])
                    return
                }
                guard self.previewLayer.session === session else {
                    CameraDiagnostics.shared.record("single_preview_layer_readback_skipped", fields: [
                        "delay_ms": String(delayMilliseconds),
                        "generation": String(generation),
                        "reason": "session_rebound"
                    ])
                    return
                }
                guard self.connectionGeneration == generation else {
                    CameraDiagnostics.shared.record("single_preview_layer_readback_skipped", fields: [
                        "delay_ms": String(delayMilliseconds),
                        "generation": String(generation),
                        "current_generation": String(self.connectionGeneration),
                        "reason": "generation_changed"
                    ])
                    return
                }
                // HANG1026B: `isRunning` and `isInterrupted` take the same session
                // lock as `inputs`, which the capture actor holds across
                // `startRunning()`. Read them off the main thread and come back for
                // the view-only fields, so a layout pass can never block on it.
                DispatchQueue.global(qos: .utility).async { [weak self, weak session] in
                    guard let session else { return }
                    let running = session.isRunning
                    let interrupted = session.isInterrupted
                    DispatchQueue.main.async {
                        self?.recordLayerReadback(
                            generation: generation,
                            delayMilliseconds: delayMilliseconds,
                            sessionRunning: running,
                            sessionInterrupted: interrupted
                        )
                    }
                }
            }
        }
    }

    private func recordLayerReadback(
        generation: Int,
        delayMilliseconds: Int,
        sessionRunning: Bool,
        sessionInterrupted: Bool
    ) {
        let connection = previewLayer.connection
        let state = SingleCameraPreviewReadbackPolicy.classify(
            sessionRunning: sessionRunning,
            sessionInterrupted: sessionInterrupted,
            isPreviewing: previewLayer.isPreviewing,
            connectionAvailable: connection != nil,
            connectionEnabled: connection?.isEnabled ?? false
        )
        var fields = diagnosticVisibilityFields()
        fields["delay_ms"] = String(delayMilliseconds)
        fields["generation"] = String(generation)
        fields["session_running"] = String(sessionRunning)
        fields["session_interrupted"] = String(sessionInterrupted)
        fields["is_previewing"] = String(previewLayer.isPreviewing)
        fields["connection_available"] = String(connection != nil)
        fields["connection_enabled"] = String(connection?.isEnabled ?? false)
        fields["connection_rotation_angle"] = connection.map {
            String(describing: $0.videoRotationAngle)
        } ?? "none"
        fields["coordinator_preview_angle"] = rotationCoordinator.map {
            String(describing: $0.videoRotationAngleForHorizonLevelPreview)
        } ?? "none"
        fields["coordinator_capture_angle"] = rotationCoordinator.map {
            String(describing: $0.videoRotationAngleForHorizonLevelCapture)
        } ?? "none"
        fields["sensor_target_angle"] = sensorDriver?.previewOrientationTargetSnapshot.map {
            String(describing: $0.previewRotationDegrees)
        } ?? "none"
        if let videoDevice {
            fields.merge(CameraDiagnostics.deviceFields(videoDevice)) { _, new in new }
        }
        fields["state"] = state.rawValue
        CameraDiagnostics.shared.record("single_preview_layer_readback", fields: fields)
    }

    private func configureRotationCoordinator(for device: AVCaptureDevice?) {
        guard let device else { return }
        guard rotationDeviceID != device.uniqueID else {
            return
        }
        invalidateRotationCoordinator()
        // The capture service publishes its registered sensor angle through
        // sensorDriver. This local coordinator is only a fallback.
        let coordinator = AVCaptureDevice.RotationCoordinator(
            device: device,
            previewLayer: nil
        )
        rotationCoordinator = coordinator
        rotationDeviceID = device.uniqueID
        rotationObservation = coordinator.observe(
            \.videoRotationAngleForHorizonLevelCapture,
            options: [.initial, .new]
        ) { [weak self] _, _ in
            self?.updateConnection()
        }
    }

    private func invalidateRotationCoordinator() {
        rotationObservation?.invalidate()
        rotationObservation = nil
        rotationCoordinator = nil
        rotationDeviceID = nil
    }
}
