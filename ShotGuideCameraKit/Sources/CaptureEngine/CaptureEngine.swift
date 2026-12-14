#if os(iOS)
@preconcurrency import AVFoundation
import CameraCore
import CameraModesKit
import Foundation
import StillModes

/// ARCHHW1031 P2 / ENGV2ACT01: the single owner of one single-camera `AVCaptureSession`.
///
/// - Every graph change goes plan → diff (`SingleCameraGraphPlanner`) → one
///   `beginConfiguration`/`commitConfiguration`. A request equal to the running graph
///   touches nothing.
/// - The session never leaves the actor. A preview gets attached by `attachPreview`, which
///   sets the layer's session on the engine's own queue; callers only hold the layer.
/// - The actor runs on its own serial queue (`unownedExecutor`), so AVFoundation's
///   blocking calls (`commitConfiguration`, `startRunning`) never run on the main thread.
/// - Frames go out on a separate queue through `FrameBus`, only while a consumer is
///   registered (`CaptureEngineRequest.deliversFrames`).
/// - One `SceneMonitor` per lens. Leaving a lens, stopping, or turning night off restores
///   the exposure ceiling and the user's bias (the single-camera service did not).
/// - `systemPressureState` is observed and fed to `ResourceGovernorMonitor`; the plan only
///   resizes the frame-bus pool. Quality is never touched (CRITFL1005).
public actor CaptureEngine {
    public struct State: Equatable, Sendable {
        public let request: CaptureEngineRequest
        public let lensName: String
        public let activeFormat: String
        public let photoDimensions: EngineDimensions?
        public let photoSizeLimitedByDevice: Bool
        public let isRunning: Bool
    }

    public struct ApplyReport: Equatable, Sendable {
        public let change: String
        public let configureMilliseconds: Double
        public let startMilliseconds: Double
        public let totalMilliseconds: Double
        public let state: State
    }

    public nonisolated let frameBus: FrameBus
    public nonisolated let governor: ResourceGovernorMonitor

    private let queue: DispatchSerialQueue
    private let frameQueue = DispatchQueue(label: "com.bokkiyaw.cam.engine.frames", qos: .userInitiated)
    private let diagnostics: any EngineDiagnostics
    private let session: AVCaptureSession
    private let photoOutput = AVCapturePhotoOutput()
    private let movieOutput = AVCaptureMovieFileOutput()
    private let videoDataOutput = AVCaptureVideoDataOutput()
    private let frameTap: FrameTap
    private var videoInput: AVCaptureDeviceInput?
    private var audioInput: AVCaptureDeviceInput?
    private var currentGraph: SingleCameraGraphRequest?
    private var currentState: State?
    private var previewLayers: [ObjectIdentifier: WeakLayer] = [:]
    private var sceneMonitors: [String: SceneMonitor] = [:]
    private var sceneTask: Task<Void, Never>?
    private var pressureObservation: NSKeyValueObservation?
    private var notificationTokens: [any NSObjectProtocol] = []
    private var operationTail: Task<Void, Never>?
    private var photoWaiters: [Int64: PhotoWaiter] = [:]
    private var recording: MovieWaiter?
    private var governorSubscription: UUID?

    public nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    private nonisolated let sessionIdentity: ObjectIdentifier

    /// True when `object` is this engine's session. Lets the app's stray-session guard and
    /// session-name diagnostics recognise the engine without the session leaving the actor.
    public nonisolated func owns(_ object: AnyObject) -> Bool {
        ObjectIdentifier(object) == sessionIdentity
    }

    public init(diagnostics: any EngineDiagnostics = SilentEngineDiagnostics()) {
        queue = DispatchSerialQueue(label: "com.bokkiyaw.cam.engine.session", qos: .userInitiated)
        self.diagnostics = diagnostics
        let session = AVCaptureSession()
        self.session = session
        sessionIdentity = ObjectIdentifier(session)
        let bus = FrameBus()
        frameBus = bus
        frameTap = FrameTap(bus: bus, diagnostics: diagnostics)
        governor = ResourceGovernorMonitor(diagnostics: diagnostics)
        videoDataOutput.alwaysDiscardsLateVideoFrames = true
        videoDataOutput.setSampleBufferDelegate(frameTap, queue: frameQueue)
    }

    public var state: State? { currentState }

    // MARK: Graph

    /// Applies `request` with the smallest change from the running graph and returns once
    /// the session runs uninterrupted. Calls are serialised in arrival order.
    @discardableResult
    public func apply(_ request: CaptureEngineRequest) async throws -> ApplyReport {
        try await serialized { engine in try await engine.performApply(request) }
    }

    public func stop() async {
        await serialized { engine in engine.performStop() }
    }

    private func performApply(_ request: CaptureEngineRequest) async throws -> ApplyReport {
        let began = ProcessInfo.processInfo.systemUptime
        guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized else {
            throw CaptureEngineError.notAuthorized
        }
        observeSessionIfNeeded()
        let nextGraph = request.graphRequest()
        let change = SingleCameraGraphPlanner.change(from: currentGraph, to: nextGraph)
        diagnostics.record("engine_v2_apply_requested", fields: [
            "change": Self.name(change), "mode": request.mode.rawValue, "lens": request.lensID,
            "format": nextGraph.formatKey, "outputs": nextGraph.outputs.map(\.rawValue).sorted().joined(separator: ",")
        ])
        var configureMs = 0.0
        if change != .unchanged {
            let configureStart = ProcessInfo.processInfo.systemUptime
            try configure(request, change: change)
            configureMs = (ProcessInfo.processInfo.systemUptime - configureStart) * 1_000
        }
        let startBegan = ProcessInfo.processInfo.systemUptime
        if !session.isRunning {
            session.startRunning()
        }
        try await waitUntilRunning()
        let now = ProcessInfo.processInfo.systemUptime
        guard let state = currentState else { throw CaptureEngineError.notRunning("no_state") }
        let report = ApplyReport(
            change: Self.name(change), configureMilliseconds: configureMs,
            startMilliseconds: (now - startBegan) * 1_000, totalMilliseconds: (now - began) * 1_000,
            state: state
        )
        diagnostics.record("engine_v2_ready", fields: [
            "change": report.change, "mode": request.mode.rawValue, "lens": state.lensName,
            "active_format": state.activeFormat,
            "photo_dimensions": state.photoDimensions?.description ?? "none",
            "photo_size_limited_by_device": String(state.photoSizeLimitedByDevice),
            "configure_ms": String(format: "%.1f", configureMs),
            "start_ms": String(format: "%.1f", report.startMilliseconds),
            "total_ms": String(format: "%.1f", report.totalMilliseconds)
        ])
        startSceneWatch(request)
        return report
    }

    private func configure(_ request: CaptureEngineRequest, change: SingleCameraGraphChange) throws {
        let device = try resolveDevice(request)
        let choice = try chooseFormat(request, device: device)
        // Leaving a lens: give its exposure ceiling and bias back before anything else.
        if let current = videoInput?.device, current.uniqueID != device.uniqueID {
            restoreScene(on: current)
        }
        session.beginConfiguration()
        var committed = false
        defer {
            if !committed {
                _ = try? runCatchingObjCException { session.commitConfiguration() }
                currentGraph = nil   // the next apply rebuilds from scratch
            }
        }
        if session.sessionPreset != .inputPriority, session.canSetSessionPreset(.inputPriority) {
            session.sessionPreset = .inputPriority
        }
        if videoInput?.device.uniqueID != device.uniqueID {
            if let videoInput { session.removeInput(videoInput) }
            videoInput = nil
            let input = try AVCaptureDeviceInput(device: device)
            guard session.canAddInput(input) else { throw CaptureEngineError.cannotAdd("video_input") }
            session.addInput(input)
            videoInput = input
        }
        try device.lockForConfiguration()
        if device.activeFormat != choice.format { device.activeFormat = choice.format }
        if request.mode == .video {
            let frameDuration = CMTime(value: 1, timescale: CMTimeScale(request.frameRate))
            device.activeVideoMinFrameDuration = frameDuration
            device.activeVideoMaxFrameDuration = frameDuration
        } else {
            // Photo keeps the format's own rate, as the current service does.
            device.activeVideoMinFrameDuration = .invalid
            device.activeVideoMaxFrameDuration = .invalid
        }
        device.unlockForConfiguration()

        try setOutput(photoOutput, enabled: request.outputs.contains(.photo), name: "photo")
        try setOutput(movieOutput, enabled: request.outputs.contains(.movieFile), name: "movie")
        try setOutput(videoDataOutput, enabled: request.outputs.contains(.videoData), name: "video_data")
        try setAudio(enabled: request.outputs.contains(.audioData))
        if let dimensions = choice.photoDimensions {
            photoOutput.maxPhotoDimensions = CMVideoDimensions(width: Int32(dimensions.width), height: Int32(dimensions.height))
        }
        if photoOutput.maxPhotoQualityPrioritization != .quality {
            photoOutput.maxPhotoQualityPrioritization = .quality
        }

        #if DEBUG || SHOTGUIDE_RECORDING_ACCEPTANCE
        if EngineTestHooks.shared.consumeGraphCommitFailure() {
            throw CaptureEngineError.commitFailed("injected")
        }
        #endif
        do {
            try runCatchingObjCException { session.commitConfiguration() }
        } catch {
            committed = true
            currentGraph = nil
            throw CaptureEngineError.commitFailed(error.localizedDescription)
        }
        committed = true
        reattachPreviews()
        observePressure(device)
        currentGraph = request.graphRequest()
        currentState = State(
            request: request, lensName: device.localizedName,
            activeFormat: Self.describe(choice.format),
            photoDimensions: choice.photoDimensions,
            photoSizeLimitedByDevice: choice.limited,
            isRunning: session.isRunning
        )
        diagnostics.record("engine_v2_graph_committed", fields: [
            "change": Self.name(change), "lens": device.localizedName,
            "active_format": Self.describe(choice.format),
            "requested_photo": request.photoDimensions?.description ?? "max",
            "applied_photo": choice.photoDimensions?.description ?? "none",
            "requested_video": request.videoDimensions?.description ?? "none",
            "frame_rate": String(request.frameRate)
        ])
    }

    private func setOutput(_ output: AVCaptureOutput, enabled: Bool, name: String) throws {
        let attached = session.outputs.contains { $0 === output }
        if enabled, !attached {
            guard session.canAddOutput(output) else { throw CaptureEngineError.cannotAdd(name) }
            session.addOutput(output)
        } else if !enabled, attached {
            session.removeOutput(output)
        }
    }

    private func setAudio(enabled: Bool) throws {
        if enabled, audioInput == nil {
            guard let microphone = AVCaptureDevice.default(for: .audio) else { throw CaptureEngineError.noDevice("microphone") }
            let input = try AVCaptureDeviceInput(device: microphone)
            guard session.canAddInput(input) else { throw CaptureEngineError.cannotAdd("audio_input") }
            session.addInput(input)
            audioInput = input
        } else if !enabled, let audioInput {
            session.removeInput(audioInput)
            self.audioInput = nil
        }
    }

    private func performStop() {
        sceneTask?.cancel()
        sceneTask = nil
        if let device = videoInput?.device { restoreScene(on: device) }
        if session.isRunning { session.stopRunning() }
        frameBus.releasePool()
        diagnostics.record("engine_v2_stopped", fields: ["had_graph": String(currentGraph != nil)])
        // The graph stays configured: the next apply of the same request only restarts.
        if let state = currentState {
            currentState = State(request: state.request, lensName: state.lensName, activeFormat: state.activeFormat,
                                 photoDimensions: state.photoDimensions, photoSizeLimitedByDevice: state.photoSizeLimitedByDevice,
                                 isRunning: false)
        }
    }

    private func waitUntilRunning(timeout: Double = 3) async throws {
        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        while ProcessInfo.processInfo.systemUptime < deadline {
            if session.isRunning, !session.isInterrupted {
                if let state = currentState, !state.isRunning {
                    currentState = State(request: state.request, lensName: state.lensName, activeFormat: state.activeFormat,
                                         photoDimensions: state.photoDimensions, photoSizeLimitedByDevice: state.photoSizeLimitedByDevice,
                                         isRunning: true)
                }
                return
            }
            try await Task.sleep(for: .milliseconds(20))
        }
        diagnostics.record("engine_v2_running_timeout", fields: [
            "running": String(session.isRunning), "interrupted": String(session.isInterrupted)
        ])
        throw CaptureEngineError.notRunning(session.isInterrupted ? "interrupted" : "not_running")
    }

    // MARK: Devices and formats

    private func resolveDevice(_ request: CaptureEngineRequest) throws -> AVCaptureDevice {
        let position: AVCaptureDevice.Position = request.position == .front ? .front : .back
        if let id = request.deviceID, let device = AVCaptureDevice(uniqueID: id), device.position == position {
            return device
        }
        let preferred: [AVCaptureDevice.DeviceType] = position == .front
            ? [.builtInTrueDepthCamera, .builtInWideAngleCamera]
            : [.builtInWideAngleCamera]
        for type in preferred {
            if let device = AVCaptureDevice.default(type, for: .video, position: position) { return device }
        }
        throw CaptureEngineError.noDevice(request.lensID)
    }

    private func chooseFormat(_ request: CaptureEngineRequest, device: AVCaptureDevice) throws -> (format: AVCaptureDevice.Format, photoDimensions: EngineDimensions?, limited: Bool) {
        let formats = device.formats
        switch request.mode {
        case .photo:
            // ENGV2ACT01: the same policy the current service uses (`preferredPhotoFormat`),
            // so both engines show the same preview format and save the same photo size.
            let facts = formats.enumerated().map { index, format in
                let preview = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
                return StillPhotoFormatFacts(
                    deviceOrder: index,
                    previewWidth: Int(preview.width), previewHeight: Int(preview.height),
                    frameRateRanges: format.videoSupportedFrameRateRanges.map {
                        StillModeFrameRateRange(minimum: $0.minFrameRate, maximum: $0.maxFrameRate)
                    },
                    supportedPhotoDimensions: format.supportedMaxPhotoDimensions.map {
                        StillPhotoDimensions(width: Int($0.width), height: Int($0.height))
                    },
                    supportsDepth: !format.supportedDepthDataFormats.isEmpty,
                    isHighPhotoQualitySupported: format.isHighPhotoQualitySupported,
                    isHighestPhotoQualitySupported: format.isHighestPhotoQualitySupported,
                    supportsVariableAperture: Self.hasVariableAperture(format)
                )
            }
            let wanted = request.photoDimensions ?? EngineDimensions(width: Int.max / 4, height: 1)
            let target = StillPhotoDimensions(width: wanted.width, height: wanted.height)
            guard let index = StillModeFormatSelectionPolicy.selectPhotoFormatDeviceOrder(
                from: facts, requestedDimensions: target, requiresDepth: false
            ), formats.indices.contains(index),
                let photo = StillModeFormatSelectionPolicy.selectPhotoOutputDimensions(
                    from: facts[index].supportedPhotoDimensions, requestedDimensions: target
                ) else {
                throw CaptureEngineError.unsupportedFormat(request.formatKey())
            }
            let applied = EngineDimensions(width: photo.width, height: photo.height)
            return (formats[index], applied, request.photoDimensions.map { $0 != applied } ?? false)
        case .video:
            let candidates = formats.enumerated().map { index, format in
                let dimensions = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
                let subtype = CMFormatDescriptionGetMediaSubType(format.formatDescription)
                return EngineFormatCandidate(
                    index: index,
                    dimensions: EngineDimensions(width: Int(dimensions.width), height: Int(dimensions.height)),
                    maxPhotoDimensions: format.supportedMaxPhotoDimensions.map { EngineDimensions(width: Int($0.width), height: Int($0.height)) },
                    maxFrameRate: format.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() ?? 0,
                    isFullRange: subtype == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
                    isVideoBinned: format.isVideoBinned
                )
            }
            guard let choice = EngineFormatSelector.select(request, from: candidates) else {
                throw CaptureEngineError.unsupportedFormat(request.formatKey())
            }
            return (formats[choice.candidate.index], choice.photoDimensions, false)
        }
    }

    private static func hasVariableAperture(_ format: AVCaptureDevice.Format) -> Bool {
        guard #available(iOS 27, *) else { return false }
        return format.minLensAperture.isFinite && format.maxLensAperture.isFinite
            && format.minLensAperture > 0 && format.maxLensAperture > format.minLensAperture + 0.01
    }

    // MARK: Preview

    /// Attaches `layer` to the engine's session. The engine keeps the layer weakly and
    /// reconnects it after an input change; the caller never sees the session.
    public func attachPreview(_ layer: AVCaptureVideoPreviewLayer) -> Bool {
        let key = ObjectIdentifier(layer)
        previewLayers[key] = WeakLayer(layer: layer)
        if layer.session !== session { layer.session = session }
        diagnostics.record("engine_v2_preview_attached", fields: ["layers": String(previewLayers.count)])
        return true
    }

    public func detachPreview(_ layer: AVCaptureVideoPreviewLayer) {
        previewLayers[ObjectIdentifier(layer)] = nil
        if layer.session === session { layer.session = nil }
    }

    private func reattachPreviews() {
        previewLayers = previewLayers.filter { $0.value.layer != nil }
        for entry in previewLayers.values {
            guard let layer = entry.layer, layer.session !== session else { continue }
            layer.session = session
        }
    }

    // MARK: Photo

    public struct PhotoOptions: Sendable {
        public var codec: AVVideoCodecType
        public var flashOn: Bool
        public var rotationDegrees: Double

        public init(codec: AVVideoCodecType = .hevc, flashOn: Bool = false, rotationDegrees: Double = 90) {
            self.codec = codec
            self.flashOn = flashOn
            self.rotationDegrees = rotationDegrees
        }
    }

    public struct CapturedPhoto: Sendable {
        public let data: Data
        public let dimensions: EngineDimensions
        public let shutterToDataMilliseconds: Double
    }

    public func capturePhoto(_ options: PhotoOptions = PhotoOptions()) async throws -> CapturedPhoto {
        guard session.isRunning, session.outputs.contains(where: { $0 === photoOutput }) else {
            throw CaptureEngineError.notRunning("photo_output")
        }
        let codec = photoOutput.availablePhotoCodecTypes.contains(options.codec) ? options.codec : .jpeg
        let settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: codec])
        settings.maxPhotoDimensions = photoOutput.maxPhotoDimensions
        settings.photoQualityPrioritization = photoOutput.maxPhotoQualityPrioritization
        if options.flashOn, photoOutput.supportedFlashModes.contains(.on) { settings.flashMode = .on }
        if let connection = photoOutput.connection(with: .video), connection.isVideoRotationAngleSupported(options.rotationDegrees) {
            connection.videoRotationAngle = options.rotationDegrees
        }
        let began = ProcessInfo.processInfo.systemUptime
        let id = settings.uniqueID
        let data: Data = try await withCheckedThrowingContinuation { continuation in
            let waiter = PhotoWaiter(continuation: continuation) { [weak self] in
                guard let self else { return }
                Task { await self.forgetPhoto(id) }
            }
            photoWaiters[id] = waiter
            photoOutput.capturePhoto(with: settings, delegate: waiter)
        }
        let dims = photoOutput.maxPhotoDimensions
        let result = CapturedPhoto(
            data: data, dimensions: EngineDimensions(width: Int(dims.width), height: Int(dims.height)),
            shutterToDataMilliseconds: (ProcessInfo.processInfo.systemUptime - began) * 1_000
        )
        diagnostics.record("engine_v2_photo_captured", fields: [
            "bytes": String(data.count), "codec": codec.rawValue,
            "max_photo_dimensions": result.dimensions.description,
            "shutter_to_data_ms": String(format: "%.1f", result.shutterToDataMilliseconds)
        ])
        return result
    }

    private func forgetPhoto(_ id: Int64) { photoWaiters[id] = nil }

    // MARK: Movie

    public func startRecording(to url: URL, rotationDegrees: Double = 90) async throws {
        guard recording == nil, !movieOutput.isRecording else { throw CaptureEngineError.busy("recording") }
        guard session.isRunning, session.outputs.contains(where: { $0 === movieOutput }) else {
            throw CaptureEngineError.notRunning("movie_output")
        }
        if let connection = movieOutput.connection(with: .video), connection.isVideoRotationAngleSupported(rotationDegrees) {
            connection.videoRotationAngle = rotationDegrees
        }
        let waiter = MovieWaiter()
        recording = waiter
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            waiter.started = continuation
            movieOutput.startRecording(to: url, recordingDelegate: waiter)
        }
        diagnostics.record("engine_v2_recording_started", fields: ["file": url.lastPathComponent])
    }

    public func stopRecording() async throws -> URL {
        guard let waiter = recording else { throw CaptureEngineError.notRunning("recording") }
        defer { recording = nil }
        let url: URL = try await withCheckedThrowingContinuation { continuation in
            waiter.finished = continuation
            movieOutput.stopRecording()
        }
        diagnostics.record("engine_v2_recording_finished", fields: ["file": url.lastPathComponent])
        return url
    }

    // MARK: Scene (night)

    private func startSceneWatch(_ request: CaptureEngineRequest) {
        sceneTask?.cancel()
        guard let device = videoInput?.device else { return }
        guard request.automaticNight else {
            restoreScene(on: device)
            return
        }
        sceneTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: NightScenePolicy.sampleInterval)
                guard !Task.isCancelled, let self else { return }
                await self.sampleScene()
            }
        }
    }

    private func sampleScene() {
        guard let device = videoInput?.device, (try? device.lockForConfiguration()) != nil else { return }
        defer { device.unlockForConfiguration() }
        let adapter = DeviceSceneAdapter(device: device)
        var monitor = sceneMonitors[device.uniqueID] ?? SceneMonitor(userBias: Double(device.exposureTargetBias))
        let event = monitor.sample(device: adapter, enabled: adapter.supportsAutomaticCeiling, sharpnessPriority: false)
        sceneMonitors[device.uniqueID] = monitor
        switch event {
        case .enteredNight(let ev): diagnostics.record("engine_v2_night_entered", fields: ["ev100": String(format: "%.2f", ev)])
        case .leftNight(let ev): diagnostics.record("engine_v2_night_left", fields: ["ev100": String(format: "%.2f", ev)])
        case nil: break
        }
    }

    /// ENGV2SCN01: the defect fix. Stop, lens change and night-off all come here.
    private func restoreScene(on device: AVCaptureDevice) {
        guard var monitor = sceneMonitors[device.uniqueID] else { return }
        let held = monitor.holdsDeviceChanges
        if held, (try? device.lockForConfiguration()) != nil {
            monitor.cancel(device: DeviceSceneAdapter(device: device))
            device.unlockForConfiguration()
            diagnostics.record("engine_v2_night_restored", fields: [
                "lens": device.localizedName,
                "max_exposure_ms": String(format: "%.2f", device.activeMaxExposureDuration.seconds * 1_000),
                "bias": String(format: "%.2f", device.exposureTargetBias)
            ])
        }
        sceneMonitors[device.uniqueID] = nil
    }

    // MARK: Pressure, interruptions

    private func observePressure(_ device: AVCaptureDevice) {
        pressureObservation = device.observe(\.systemPressureState, options: [.initial, .new]) { [governor, diagnostics] device, _ in
            let reported = EngineCameraPressure(device.systemPressureState.level)
            #if DEBUG || SHOTGUIDE_RECORDING_ACCEPTANCE
            let level = EngineTestHooks.shared.cameraPressure(overriding: reported)
            #else
            let level = reported
            #endif
            diagnostics.record("engine_v2_system_pressure", fields: [
                "level": "\(level)", "factors": String(device.systemPressureState.factors.rawValue)
            ])
            governor.update { $0.cameraPressure = level }
        }
        if governorSubscription == nil {
            governorSubscription = governor.subscribe { [frameBus] plan, _ in
                frameBus.setRetainedFrameLimit(plan.retainedPreviewFrames)
            }
        }
    }

    private func observeSessionIfNeeded() {
        guard notificationTokens.isEmpty else { return }
        let center = NotificationCenter.default
        let diagnostics = diagnostics
        notificationTokens.append(center.addObserver(forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: nil) { note in
            let error = note.userInfo?[AVCaptureSessionErrorKey] as? NSError
            diagnostics.record("engine_v2_runtime_error", fields: ["code": String(error?.code ?? 0), "domain": error?.domain ?? "none"])
        })
        notificationTokens.append(center.addObserver(forName: AVCaptureSession.wasInterruptedNotification, object: session, queue: nil) { note in
            let reason = note.userInfo?[AVCaptureSessionInterruptionReasonKey] as? Int
            diagnostics.record("engine_v2_interrupted", fields: ["reason": String(reason ?? -1)])
        })
        notificationTokens.append(center.addObserver(forName: AVCaptureSession.interruptionEndedNotification, object: session, queue: nil) { _ in
            diagnostics.record("engine_v2_interruption_ended", fields: [:])
        })
        let governor = governor
        notificationTokens.append(center.addObserver(forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: nil) { _ in
            governor.refreshProcessState()
        })
        notificationTokens.append(center.addObserver(forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: nil) { _ in
            governor.refreshProcessState()
        })
    }

    // MARK: Helpers

    private func serialized<T: Sendable>(_ body: @escaping @Sendable (isolated CaptureEngine) async throws -> T) async throws -> T {
        let previous = operationTail
        let task = Task { () async throws -> T in
            await previous?.value
            return try await body(self)
        }
        operationTail = Task { _ = try? await task.value }
        return try await task.value
    }

    private func serialized(_ body: @escaping @Sendable (isolated CaptureEngine) async -> Void) async {
        _ = try? await serialized { engine async throws -> Bool in
            await body(engine)
            return true
        }
    }

    private static func name(_ change: SingleCameraGraphChange) -> String {
        switch change {
        case .unchanged: "unchanged"
        case .start: "start"
        case .rebuildInput(let stops): stops ? "rebuild_input_stopped" : "rebuild_input"
        case .reconfigure(let add, let remove, let formatChanged):
            "reconfigure(+\(add.map(\.rawValue).sorted().joined(separator: "+")),-\(remove.map(\.rawValue).sorted().joined(separator: "-")),format=\(formatChanged))"
        }
    }

    private static func describe(_ format: AVCaptureDevice.Format) -> String {
        let dims = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
        let rate = format.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() ?? 0
        let subtype = CMFormatDescriptionGetMediaSubType(format.formatDescription)
        let range = subtype == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange ? "420f" : "\(subtype)"
        return "\(dims.width)x\(dims.height)@\(Int(rate))/\(range)\(format.isVideoBinned ? "/binned" : "")"
    }
}

extension EngineCameraPressure {
    init(_ level: AVCaptureDevice.SystemPressureState.Level) {
        switch level {
        case .nominal: self = .nominal
        case .fair: self = .fair
        case .serious: self = .serious
        case .critical: self = .critical
        case .shutdown: self = .shutdown
        default: self = .critical
        }
    }
}

private struct WeakLayer {
    weak var layer: AVCaptureVideoPreviewLayer?
}

/// Delivers camera frames to the bus and keeps a one-second interval summary.
final class FrameTap: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let bus: FrameBus
    private let diagnostics: any EngineDiagnostics
    private var intervals = FrameIntervalWindow()
    private var dropped = 0

    init(bus: FrameBus, diagnostics: any EngineDiagnostics) {
        self.bus = bus
        self.diagnostics = diagnostics
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let seconds = CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds
        bus.publish(pixelBuffer, timestampSeconds: seconds)
        if let summary = intervals.add(seconds) {
            diagnostics.record("engine_v2_frame_interval_summary", fields: [
                "count": String(summary.count), "median_ms": String(format: "%.2f", summary.medianMilliseconds),
                "p95_ms": String(format: "%.2f", summary.p95Milliseconds), "dropped": String(dropped)
            ])
            dropped = 0
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didDrop sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        dropped += 1
    }
}

private final class PhotoWaiter: NSObject, AVCapturePhotoCaptureDelegate, @unchecked Sendable {
    private var continuation: CheckedContinuation<Data, any Error>?
    private var data: Data?
    private var failure: (any Error)?
    private let done: @Sendable () -> Void

    init(continuation: CheckedContinuation<Data, any Error>, done: @escaping @Sendable () -> Void) {
        self.continuation = continuation
        self.done = done
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: (any Error)?) {
        if let error { failure = error } else { data = photo.fileDataRepresentation() }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings, error: (any Error)?) {
        let continuation = continuation
        self.continuation = nil
        if let data, error == nil, failure == nil {
            continuation?.resume(returning: data)
        } else {
            continuation?.resume(throwing: error ?? failure ?? CaptureEngineError.captureFailed("no_photo_data"))
        }
        done()
    }
}

private final class MovieWaiter: NSObject, AVCaptureFileOutputRecordingDelegate, @unchecked Sendable {
    var started: CheckedContinuation<Void, any Error>?
    var finished: CheckedContinuation<URL, any Error>?

    func fileOutput(_ output: AVCaptureFileOutput, didStartRecordingTo fileURL: URL, from connections: [AVCaptureConnection]) {
        started?.resume()
        started = nil
    }

    func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo outputFileURL: URL, from connections: [AVCaptureConnection], error: (any Error)?) {
        // A finished file with an error can still be complete (e.g. max duration reached).
        let complete = (error as NSError?)?.userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool ?? (error == nil)
        if let started {
            started.resume(throwing: error ?? CaptureEngineError.captureFailed("recording_did_not_start"))
            self.started = nil
        }
        if complete {
            finished?.resume(returning: outputFileURL)
        } else {
            finished?.resume(throwing: error ?? CaptureEngineError.captureFailed("recording"))
        }
        finished = nil
    }
}

/// Wraps an `AVCaptureDevice` whose configuration lock the caller holds.
private final class DeviceSceneAdapter: SceneMonitorDevice {
    let device: AVCaptureDevice

    init(device: AVCaptureDevice) { self.device = device }

    /// `activeMaxExposureDuration` only affects auto exposure; a manual exposure keeps the
    /// device untouched (and the watch restores what it changed).
    var supportsAutomaticCeiling: Bool {
        device.exposureMode == .continuousAutoExposure || device.exposureMode == .autoExpose
    }

    var formatIdentity: ObjectIdentifier { ObjectIdentifier(device.activeFormat) }
    var maxExposureSeconds: Double {
        get { device.activeMaxExposureDuration.seconds }
        set {
            let format = device.activeFormat
            guard newValue.isFinite else { return }
            // EXPCLAMP1121: clamped on the CMTime; rounded seconds can pass the format's limit.
            let requested = CMTime(seconds: newValue, preferredTimescale: 1_000_000_000)
            device.activeMaxExposureDuration = CMTimeMinimum(
                CMTimeMaximum(requested, format.minExposureDuration), format.maxExposureDuration)
        }
    }
    var frameDurationSeconds: Double { device.activeVideoMaxFrameDuration.seconds }
    var formatMinimumExposureSeconds: Double { device.activeFormat.minExposureDuration.seconds }
    var formatMaximumExposureSeconds: Double { device.activeFormat.maxExposureDuration.seconds }
    var exposureBias: Double { Double(device.exposureTargetBias) }
    var minimumExposureBias: Double { Double(device.minExposureTargetBias) }
    var maximumExposureBias: Double { Double(device.maxExposureTargetBias) }

    func setExposureBias(_ bias: Double) {
        device.setExposureTargetBias(Float(bias), completionHandler: nil)
    }

    func sceneMeasurement() -> NightSceneMeasurement? {
        NightSceneMeasurement(
            iso: Double(device.iso),
            exposureDurationSeconds: device.exposureDuration.seconds,
            lensAperture: Double(device.lensAperture),
            appliedExposureBias: Double(device.exposureTargetBias)
        )
    }
}
#endif
