@preconcurrency import AVFoundation
import CameraCore
import CameraHardwareKit
import CoreMedia
import Foundation
import MultiCameraModes

#if os(iOS)
public struct MultiCameraConfiguredAudioRoute {
    public let descriptor: DualCaptureAudioRouteDescriptor
    public let port: AVCaptureInput.Port
    public let output: AVCaptureAudioDataOutput
    public let queue: DispatchQueue

    public init(
        descriptor: DualCaptureAudioRouteDescriptor,
        port: AVCaptureInput.Port,
        output: AVCaptureAudioDataOutput,
        queue: DispatchQueue
    ) {
        self.descriptor = descriptor
        self.port = port
        self.output = output
        self.queue = queue
    }
}

/// Owns the standard MultiCam session and its input/output graph. Calls are
/// serialized by the app capture-service actor that owns this runtime.
public final class MultiCameraCaptureGraphRuntime {
    public struct DeviceConfigurationSnapshot {
        fileprivate let activeFormat: AVCaptureDevice.Format
        fileprivate let minimumFrameDuration: CMTime
        fileprivate let maximumFrameDuration: CMTime
        fileprivate let automaticallyAdjustsVideoHDREnabled: Bool
        fileprivate let videoHDREnabled: Bool
    }

    public let session: AVCaptureMultiCamSession
    public let frontOutput = AVCaptureVideoDataOutput()
    public let backOutput = AVCaptureVideoDataOutput()
    public let frontQueue = DispatchQueue(label: "com.taption.shotguide.multicam.front", qos: .userInteractive)
    public let backQueue = DispatchQueue(label: "com.taption.shotguide.multicam.back", qos: .userInteractive)

    public private(set) var frontInput: AVCaptureDeviceInput?
    public private(set) var backInput: AVCaptureDeviceInput?
    public private(set) var audioInput: AVCaptureDeviceInput?
    public private(set) var audioRoutes: [MultiCameraConfiguredAudioRoute] = []
    public private(set) var frontAudioRouteID: String?
    public private(set) var backAudioRouteID: String?
    public private(set) var isConfigured = false
    /// EXTMIC1104: the audio session is on an external input, so the built-in position ports mean
    /// nothing. Read when the graph is configured; both cameras share the one input.
    public var prefersExternalAudioInput = false

    private let recordDiagnostic: @Sendable (String, [String: String]) -> Void

    public func resourceCostSnapshot() -> MultiCameraSessionResourceCostSnapshot {
        let hardwareCost = session.hardwareCost
        let systemPressureCost = session.systemPressureCost
        return MultiCameraSessionResourceCostSnapshot(
            hardwareCost: hardwareCost,
            systemPressureCost: systemPressureCost
        )
    }

    public func applyFormats(
        front frontFormat: AVCaptureDevice.Format,
        back backFormat: AVCaptureDevice.Format,
        frontFrameRate: Double,
        backFrameRate: Double,
        frontDevice: AVCaptureDevice,
        backDevice: AVCaptureDevice,
        hdrEnabled: Bool?
    ) throws {
        guard let frontInput,
              let backInput,
              frontInput.device === frontDevice,
              backInput.device === backDevice else {
            throw MultiCameraModeRuntimeError.notConfigured
        }
        let previousFront = Self.captureDeviceConfiguration(frontDevice)
        let previousBack = Self.captureDeviceConfiguration(backDevice)
        let previousFrontMinimumFrameDurationOverride = frontInput.videoMinFrameDurationOverride
        let previousBackMinimumFrameDurationOverride = backInput.videoMinFrameDurationOverride
        try MultiCameraConfigurationTransaction.perform(
            beginConfiguration: { session.beginConfiguration() },
            apply: {
                try setFormat(frontFormat, frameRate: frontFrameRate, hdrEnabled: hdrEnabled, on: frontDevice)
                try setFormat(backFormat, frameRate: backFrameRate, hdrEnabled: hdrEnabled, on: backDevice)
                frontInput.videoMinFrameDurationOverride = Self.frameDuration(for: frontFrameRate)
                backInput.videoMinFrameDurationOverride = Self.frameDuration(for: backFrameRate)
                guard let appliedFrontRate = MultiCameraVideoFormatPolicy.frameRate(
                        from: frontInput.videoMinFrameDurationOverride
                      ), abs(appliedFrontRate - frontFrameRate) <= 0.1,
                      let appliedBackRate = MultiCameraVideoFormatPolicy.frameRate(
                        from: backInput.videoMinFrameDurationOverride
                      ), abs(appliedBackRate - backFrameRate) <= 0.1 else {
                    throw MultiCameraModeRuntimeError.configurationFailed(
                        "The result of applying the MultiCam input FPS cap differs from the request."
                    )
                }
            },
            rollback: {
                var restoreFailure: Error?
                do {
                    try restoreDeviceConfigurations([
                        ("front", previousFront, frontDevice),
                        ("back", previousBack, backDevice)
                    ])
                } catch {
                    restoreFailure = error
                }
                frontInput.videoMinFrameDurationOverride = previousFrontMinimumFrameDurationOverride
                backInput.videoMinFrameDurationOverride = previousBackMinimumFrameDurationOverride
                if let restoreFailure { throw restoreFailure }
            },
            commitConfiguration: {
                try runCatchingObjCException { session.commitConfiguration() }
            },
            rollbackFailed: { error in
                recordDiagnostic("multicam_independent_format_rollback_failed", [
                    "reason": error.localizedDescription
                ])
            }
        )
    }

    public func applySharedFormat(
        _ format: AVCaptureDevice.Format,
        frameRate: Double,
        input: AVCaptureDeviceInput,
        hdrEnabled: Bool
    ) throws {
        guard let frontInput,
              frontInput === backInput,
              frontInput === input else {
            throw MultiCameraModeRuntimeError.notConfigured
        }
        let device = input.device
        let previousDeviceConfiguration = Self.captureDeviceConfiguration(device)
        let previousMinimumFrameDurationOverride = input.videoMinFrameDurationOverride
        try MultiCameraConfigurationTransaction.perform(
            beginConfiguration: { session.beginConfiguration() },
            apply: {
                try setFormat(format, frameRate: frameRate, hdrEnabled: hdrEnabled, on: device)
                input.videoMinFrameDurationOverride = Self.frameDuration(for: frameRate)
                guard let appliedRate = MultiCameraVideoFormatPolicy.frameRate(
                    from: input.videoMinFrameDurationOverride
                ), abs(appliedRate - frameRate) <= 0.1 else {
                    throw MultiCameraModeRuntimeError.configurationFailed(
                        "The result of applying the shared sensor input FPS cap differs from the request."
                    )
                }
            },
            rollback: {
                var restoreFailure: Error?
                do {
                    try restoreDeviceConfigurations([
                        ("shared", previousDeviceConfiguration, device)
                    ])
                } catch {
                    restoreFailure = error
                }
                input.videoMinFrameDurationOverride = previousMinimumFrameDurationOverride
                if let restoreFailure { throw restoreFailure }
            },
            commitConfiguration: {
                try runCatchingObjCException { session.commitConfiguration() }
            },
            rollbackFailed: { error in
                recordDiagnostic("multicam_shared_format_rollback_failed", [
                    "reason": error.localizedDescription
                ])
            }
        )
    }

    public static func captureDeviceConfiguration(
        _ device: AVCaptureDevice
    ) -> DeviceConfigurationSnapshot {
        DeviceConfigurationSnapshot(
            activeFormat: device.activeFormat,
            minimumFrameDuration: device.activeVideoMinFrameDuration,
            maximumFrameDuration: device.activeVideoMaxFrameDuration,
            automaticallyAdjustsVideoHDREnabled: device.automaticallyAdjustsVideoHDREnabled,
            videoHDREnabled: device.isVideoHDREnabled
        )
    }

    public static func restoreDeviceConfiguration(
        _ snapshot: DeviceConfigurationSnapshot,
        on device: AVCaptureDevice
    ) throws {
        try device.lockForConfiguration()
        defer { device.unlockForConfiguration() }
        device.activeFormat = snapshot.activeFormat
        UltraWideGeometricCorrection.applyWhileLocked(device)
        // STABOPT1214 (RELQA1121): guard immutable HDR state ObjC exceptions during MultiCam restore.
        try? runCatchingObjCException {
            device.automaticallyAdjustsVideoHDREnabled = false
            if snapshot.activeFormat.isVideoHDRSupported,
               device.isVideoHDREnabled != snapshot.videoHDREnabled {
                device.isVideoHDREnabled = snapshot.videoHDREnabled
            }
        }
        device.activeVideoMinFrameDuration = snapshot.minimumFrameDuration
        device.activeVideoMaxFrameDuration = snapshot.maximumFrameDuration
        try? runCatchingObjCException {
            device.automaticallyAdjustsVideoHDREnabled = snapshot.automaticallyAdjustsVideoHDREnabled
        }
    }

    private func restoreDeviceConfigurations(
        _ snapshots: [(String, DeviceConfigurationSnapshot, AVCaptureDevice)]
    ) throws {
        var failures: [String] = []
        for (label, snapshot, device) in snapshots {
            do {
                try Self.restoreDeviceConfiguration(snapshot, on: device)
            } catch {
                failures.append("\(label): \(error.localizedDescription)")
            }
        }
        guard failures.isEmpty else {
            throw MultiCameraModeRuntimeError.configurationFailed(
                "MultiCam device rollback failed: \(failures.joined(separator: "; "))"
            )
        }
    }

    private func setFormat(
        _ format: AVCaptureDevice.Format,
        frameRate: Double,
        hdrEnabled: Bool?,
        on device: AVCaptureDevice
    ) throws {
        guard frameRate.isFinite, frameRate > 0 else {
            throw MultiCameraModeRuntimeError.unsupported("Invalid FPS \(frameRate)")
        }
        guard format.videoSupportedFrameRateRanges.contains(where: {
            $0.minFrameRate <= frameRate && $0.maxFrameRate >= frameRate
        }) else {
            throw MultiCameraModeRuntimeError.unsupported("\(device.localizedName) \(frameRate) FPS")
        }
        try device.lockForConfiguration()
        defer { device.unlockForConfiguration() }
        device.activeFormat = format
        UltraWideGeometricCorrection.applyWhileLocked(device)
        // Capability preflight changes formats repeatedly. HDR state must not
        // be toggled during that probe because some MultiCam formats expose an
        // immutable HDR state and AVFoundation raises an Objective-C exception.
        if let hdrEnabled, format.isVideoHDRSupported {
            // STABOPT1214 (RELQA1121): MultiCam formats can raise an uncatchable NSException when toggling HDR.
            do {
                try runCatchingObjCException {
                    device.automaticallyAdjustsVideoHDREnabled = false
                    if device.isVideoHDREnabled != hdrEnabled {
                        device.isVideoHDREnabled = hdrEnabled
                    }
                }
            } catch {
                throw MultiCameraModeRuntimeError.configurationFailed(
                    "MultiCam HDR toggle failed on \(device.localizedName): \(error.localizedDescription)"
                )
            }
        }
        let duration = Self.frameDuration(for: frameRate)
        device.activeVideoMinFrameDuration = duration
        device.activeVideoMaxFrameDuration = duration
        guard device.activeFormat === format,
              let appliedRate = MultiCameraVideoFormatPolicy.frameRate(from: device.activeVideoMinFrameDuration),
              abs(appliedRate - frameRate) <= 0.1 else {
            throw MultiCameraModeRuntimeError.configurationFailed(
                "The result of applying activeFormat/FPS on \(device.localizedName) differs from the request."
            )
        }
    }

    private static func frameDuration(for frameRate: Double) -> CMTime {
        CMTime(seconds: 1 / frameRate, preferredTimescale: 60_000)
    }

    public init(
        recordDiagnostic: @escaping @Sendable (String, [String: String]) -> Void = { _, _ in }
    ) {
        session = AVCaptureMultiCamSession()
        self.recordDiagnostic = recordDiagnostic
        for output in [frontOutput, backOutput] {
            output.automaticallyConfiguresOutputBufferDimensions = false
            output.deliversPreviewSizedOutputBuffers = false
        }
    }

    public func attachPreviewConnections(
        frontLayer: AVCaptureVideoPreviewLayer,
        backLayer: AVCaptureVideoPreviewLayer
    ) -> [AVCaptureConnection] {
        guard isConfigured, session.isRunning else { return [] }
        var addedConnections: [AVCaptureConnection] = []
        session.beginConfiguration()
        defer { _ = try? runCatchingObjCException { session.commitConfiguration() } }
        for (layer, input) in [(frontLayer, frontInput), (backLayer, backInput)] {
            if let connection = layer.connection,
               session.connections.contains(where: { $0 === connection }) {
                session.removeConnection(connection)
            }
            layer.session = nil
            guard let input,
                  let port = input.ports.first(where: { $0.mediaType == .video }) else { continue }
            layer.setSessionWithNoConnection(session)
            let connection = AVCaptureConnection(inputPort: port, videoPreviewLayer: layer)
            guard session.canAddConnection(connection) else {
                layer.session = nil
                continue
            }
            session.addConnection(connection)
            addedConnections.append(connection)
        }
        return addedConnections
    }

    public var configuredDeviceIDs: (front: String?, back: String?) {
        (frontInput?.device.uniqueID, backInput?.device.uniqueID)
    }

    public func detachPreviewConnections(_ connections: [AVCaptureConnection]) {
        session.beginConfiguration()
        defer { _ = try? runCatchingObjCException { session.commitConfiguration() } }
        for connection in connections {
            let layer = connection.videoPreviewLayer
            let stillOwnsLayerConnection = layer?.connection === connection
            if session.connections.contains(where: { $0 === connection }) {
                session.removeConnection(connection)
            }
            if stillOwnsLayerConnection { layer?.session = nil }
        }
    }

    public func configureIfNeeded(
        front: AVCaptureDevice,
        back: AVCaptureDevice,
        frontVideoDelegate: AVCaptureVideoDataOutputSampleBufferDelegate,
        backVideoDelegate: AVCaptureVideoDataOutputSampleBufferDelegate
    ) throws {
        guard !isConfigured else { return }
        let previousFrontConfiguration = Self.captureDeviceConfiguration(front)
        let previousBackConfiguration = front === back
            ? nil
            : Self.captureDeviceConfiguration(back)
        var candidateFrontInput: AVCaptureDeviceInput?
        var candidateBackInput: AVCaptureDeviceInput?
        var configurationOpen = false

        try MultiCameraConfigurationTransaction.perform(
            beginConfiguration: {},
            apply: {
                try ensureMultiCamFormat(on: front)
                if front !== back { try ensureMultiCamFormat(on: back) }
                let newFrontInput = try AVCaptureDeviceInput(device: front)
                let newBackInput = front === back
                    ? newFrontInput
                    : try AVCaptureDeviceInput(device: back)
                candidateFrontInput = newFrontInput
                candidateBackInput = newBackInput

                session.beginConfiguration()
                configurationOpen = true
                let canAddFrontInput = session.canAddInput(newFrontInput)
                let canAddBackInput = front === back || session.canAddInput(newBackInput)
                let canAddFrontOutput = session.canAddOutput(frontOutput)
                let canAddBackOutput = session.canAddOutput(backOutput)
                recordDiagnostic("multicam_graph_preflight", [
                    "front_device": Self.deviceSummary(front),
                    "back_device": Self.deviceSummary(back),
                    "can_add_front_input": String(canAddFrontInput),
                    "can_add_back_input": String(canAddBackInput),
                    "can_add_front_output": String(canAddFrontOutput),
                    "can_add_back_output": String(canAddBackOutput)
                ])
                guard canAddFrontInput, canAddBackInput, canAddFrontOutput, canAddBackOutput else {
                    throw MultiCameraModeRuntimeError.unsupported("graph_input_output_unavailable")
                }
                session.addInputWithNoConnections(newFrontInput)
                if front !== back { session.addInputWithNoConnections(newBackInput) }
                session.addOutputWithNoConnections(frontOutput)
                session.addOutputWithNoConnections(backOutput)
                try addVideoConnection(input: newFrontInput, output: frontOutput)
                try addVideoConnection(input: newBackInput, output: backOutput)
                // NIGHTAUTO1027: iOS 27 hardware low-light video noise reduction. It is active on
                // one output at a time, and its default automatic enablement targets movie file
                // outputs, which this graph does not use. Ask for it on the back (main) output in
                // this same configuration so the commit below applies it; a connection that does
                // not support it ignores the request. The app records the readback.
                if #available(iOS 27.0, *) {
                    frontOutput.connection(with: .video)?.automaticallyEnablesLowLightVideoNoiseReduction = false
                    backOutput.connection(with: .video)?.automaticallyEnablesLowLightVideoNoiseReduction = true
                }

                if CameraHardwareDiscovery.authorizationState(for: .audio) == .authorized,
                   let candidateAudioInput = CameraHardwareDiscovery.makeDefaultAudioInput(),
                   session.canAddInput(candidateAudioInput) {
                    session.addInputWithNoConnections(candidateAudioInput)
                    let configuredRoutes = configureAudioRoutes(for: candidateAudioInput)
                    if configuredRoutes.isEmpty {
                        session.removeInput(candidateAudioInput)
                        recordDiagnostic("multicam_audio_graph_skipped", [
                            "reason": "no_connectable_public_audio_ports"
                        ])
                    } else {
                        audioInput = candidateAudioInput
                        audioRoutes = configuredRoutes
                    }
                }
                frontInput = newFrontInput
                backInput = newBackInput
                frontOutput.alwaysDiscardsLateVideoFrames = false
                backOutput.alwaysDiscardsLateVideoFrames = false
                frontOutput.setSampleBufferDelegate(frontVideoDelegate, queue: frontQueue)
                backOutput.setSampleBufferDelegate(backVideoDelegate, queue: backQueue)
                isConfigured = true
                let resourceCosts = resourceCostSnapshot()
                recordDiagnostic("multicam_graph_configured", [
                    "front_device": Self.deviceSummary(front),
                    "back_device": Self.deviceSummary(back),
                    "audio_enabled": String(!audioRoutes.isEmpty),
                    "front_audio_route": frontAudioRouteID ?? "none",
                    "back_audio_route": backAudioRouteID ?? "none",
                    "unused_audio_routes": audioRoutes
                        .filter { $0.descriptor.role == .unused }
                        .map(\.descriptor.routeID)
                        .joined(separator: ","),
                    "hardware_cost": String(resourceCosts.hardwareCost),
                    "system_pressure_cost": String(resourceCosts.systemPressureCost)
                ])
            },
            rollback: {
                if configurationOpen {
                    for route in audioRoutes where session.outputs.contains(where: { $0 === route.output }) {
                        session.removeOutput(route.output)
                    }
                    if session.outputs.contains(where: { $0 === frontOutput }) { session.removeOutput(frontOutput) }
                    if session.outputs.contains(where: { $0 === backOutput }) { session.removeOutput(backOutput) }
                    if let candidateFrontInput,
                       session.inputs.contains(where: { $0 === candidateFrontInput }) {
                        session.removeInput(candidateFrontInput)
                    }
                    if front !== back,
                       let candidateBackInput,
                       session.inputs.contains(where: { $0 === candidateBackInput }) {
                        session.removeInput(candidateBackInput)
                    }
                    if let audioInput, session.inputs.contains(where: { $0 === audioInput }) {
                        session.removeInput(audioInput)
                    }
                }
                self.frontInput = nil
                self.backInput = nil
                self.audioInput = nil
                audioRoutes.removeAll(keepingCapacity: false)
                frontAudioRouteID = nil
                backAudioRouteID = nil
                isConfigured = false

                var snapshots = [("front", previousFrontConfiguration, front)]
                if let previousBackConfiguration {
                    snapshots.append(("back", previousBackConfiguration, back))
                }
                try restoreDeviceConfigurations(snapshots)
            },
            commitConfiguration: {
                if configurationOpen {
                    configurationOpen = false
                    try runCatchingObjCException { session.commitConfiguration() }
                }
            },
            rollbackFailed: { error in
                recordDiagnostic("multicam_graph_configuration_rollback_failed", [
                    "reason": error.localizedDescription
                ])
            }
        )
    }

    public func stopRunning() {
        if session.isRunning { session.stopRunning() }
    }

    public func resetGraph() {
        frontOutput.setSampleBufferDelegate(nil, queue: nil)
        backOutput.setSampleBufferDelegate(nil, queue: nil)
        audioRoutes.forEach { $0.output.setSampleBufferDelegate(nil, queue: nil) }
        session.beginConfiguration()
        for connection in session.connections {
            session.removeConnection(connection)
        }
        session.outputs.forEach(session.removeOutput)
        session.inputs.forEach(session.removeInput)
        _ = try? runCatchingObjCException { session.commitConfiguration() }
        frontInput = nil
        backInput = nil
        audioInput = nil
        audioRoutes.removeAll(keepingCapacity: false)
        frontAudioRouteID = nil
        backAudioRouteID = nil
        isConfigured = false
    }

    public static func deviceSummary(_ device: AVCaptureDevice) -> String {
        let position = switch device.position {
        case .front: "front"
        case .back: "back"
        default: "unspecified"
        }
        let multiCamFormats = device.formats.lazy.filter(\.isMultiCamSupported).count
        return "\(position)|\(device.deviceType.rawValue)|\(device.localizedName)|id=\(device.uniqueID)|virtual=\(device.isVirtualDevice)|multicam_formats=\(multiCamFormats)"
    }

    private func configureAudioRoutes(
        for input: AVCaptureDeviceInput
    ) -> [MultiCameraConfiguredAudioRoute] {
        struct Candidate {
            let id: String
            let position: AVCaptureDevice.Position
            let port: AVCaptureInput.Port
        }
        struct Connected {
            let candidate: Candidate
            let output: AVCaptureAudioDataOutput
            let queue: DispatchQueue
        }

        let requestedPositions: [AVCaptureDevice.Position] = [.front, .back, .unspecified]
        var candidates: [Candidate] = []
        var seenPorts = Set<ObjectIdentifier>()
        for position in requestedPositions {
            let ports = input.ports(
                for: .audio,
                sourceDeviceType: .microphone,
                sourceDevicePosition: position
            )
            for (index, port) in ports.enumerated() where seenPorts.insert(ObjectIdentifier(port)).inserted {
                candidates.append(Candidate(
                    id: "\(Self.positionName(port.sourceDevicePosition))-\(index)",
                    position: port.sourceDevicePosition,
                    port: port
                ))
            }
        }
        for (index, port) in input.ports.filter({ $0.mediaType == .audio }).enumerated()
            where seenPorts.insert(ObjectIdentifier(port)).inserted {
            candidates.append(Candidate(
                id: "aggregate-\(index)",
                position: port.sourceDevicePosition,
                port: port
            ))
        }

        if prefersExternalAudioInput,
           let shared = candidates.first(where: { $0.position == .unspecified }) ?? candidates.first {
            candidates = [shared]
        }

        var connected: [Connected] = []
        for candidate in candidates {
            let output = AVCaptureAudioDataOutput()
            guard session.canAddOutput(output) else { continue }
            session.addOutputWithNoConnections(output)
            let connection = AVCaptureConnection(inputPorts: [candidate.port], output: output)
            guard session.canAddConnection(connection) else {
                session.removeOutput(output)
                continue
            }
            session.addConnection(connection)
            connected.append(Connected(
                candidate: candidate,
                output: output,
                queue: DispatchQueue(label: "com.taption.shotguide.multicam.audio.\(candidate.id)")
            ))
        }

        let routingPorts = connected.map { route in
            let channels = route.candidate.port.formatDescription.flatMap {
                CMAudioFormatDescriptionGetStreamBasicDescription($0)?.pointee.mChannelsPerFrame
            } ?? 1
            let position: CameraCore.CameraPosition?
            switch route.candidate.position {
            case .front: position = .front
            case .back: position = .back
            default: position = nil
            }
            return AudioInputPort(
                id: route.candidate.id,
                label: Self.positionName(route.candidate.position),
                position: position,
                channelCount: Int(channels)
            )
        }
        recordDiagnostic("multicam_audio_ports", [
            "ports": routingPorts.map { "\($0.id):\($0.channelCount)" }.joined(separator: ","),
            "external": String(prefersExternalAudioInput)
        ])
        let plan = AudioRoutingPlanner().plan(ports: routingPorts)
        let omniRouteID = connected.first { $0.candidate.position == .unspecified }?.candidate.id
        frontAudioRouteID = plan.frontPortID ?? omniRouteID ?? plan.backPortID
        backAudioRouteID = plan.backPortID ?? omniRouteID ?? plan.frontPortID

        let usedRouteIDs = Set([frontAudioRouteID, backAudioRouteID].compactMap { $0 })
        var routes = connected.map { route in
            let role: DualCaptureAudioRole
            if route.candidate.id == frontAudioRouteID && route.candidate.id == backAudioRouteID {
                role = .aggregate
            } else if route.candidate.id == frontAudioRouteID {
                role = .frontCamera
            } else if route.candidate.id == backAudioRouteID {
                role = .backCamera
            } else {
                role = .unused
            }
            return MultiCameraConfiguredAudioRoute(
                descriptor: DualCaptureAudioRouteDescriptor(
                    routeID: route.candidate.id,
                    role: role,
                    sourcePosition: Self.positionName(route.candidate.position)
                ),
                port: route.candidate.port,
                output: route.output,
                queue: route.queue
            )
        }
        let resourceCosts = resourceCostSnapshot()
        if !MultiCameraResourceCostPolicy.isHardwareWithinBudget(resourceCosts.hardwareCost) {
            let expendable = routes.filter { !usedRouteIDs.contains($0.descriptor.routeID) }
            for route in expendable where session.outputs.contains(where: { $0 === route.output }) {
                session.removeOutput(route.output)
            }
            routes.removeAll { route in expendable.contains(where: { $0.output === route.output }) }
            recordDiagnostic("multicam_unused_audio_removed_for_cost", [
                "removed_routes": expendable.map(\.descriptor.routeID).joined(separator: ","),
                "hardware_cost": String(resourceCosts.hardwareCost)
            ])
        }
        recordDiagnostic("multicam_audio_routes_configured", [
            "device": input.device.localizedName,
            "candidate_count": String(candidates.count),
            "connected_count": String(routes.count),
            "front_route": frontAudioRouteID ?? "none",
            "back_route": backAudioRouteID ?? "none",
            "routes": routes.map {
                "\($0.descriptor.routeID)|\($0.descriptor.sourcePosition)|\($0.descriptor.role.rawValue)"
            }.joined(separator: ";"),
            "planner_reason": plan.reason ?? "none"
        ])
        return routes
    }

    private func addVideoConnection(
        input: AVCaptureDeviceInput,
        output: AVCaptureVideoDataOutput
    ) throws {
        guard let port = input.ports.first(where: { $0.mediaType == .video }) else {
            throw MultiCameraModeRuntimeError.unsupported("video_input_port_missing")
        }
        let connection = AVCaptureConnection(inputPorts: [port], output: output)
        guard session.canAddConnection(connection) else {
            throw MultiCameraModeRuntimeError.unsupported("video_connection_unavailable")
        }
        session.addConnection(connection)
        recordDiagnostic("multicam_video_connection_added", [
            "device": Self.deviceSummary(input.device),
            "port_count": String(input.ports.count)
        ])
    }

    private func ensureMultiCamFormat(on device: AVCaptureDevice) throws {
        guard !device.activeFormat.isMultiCamSupported else { return }
        let supported = device.formats.filter(\.isMultiCamSupported)
        guard !supported.isEmpty else {
            throw MultiCameraModeRuntimeError.unsupported("no_multicam_format")
        }
        let preferred = supported.filter {
            let dimensions = CMVideoFormatDescriptionGetDimensions($0.formatDescription)
            let pixels = Int(dimensions.width) * Int(dimensions.height)
            return pixels <= 1_920 * 1_080
                && $0.videoSupportedFrameRateRanges.contains { $0.minFrameRate <= 30 && $0.maxFrameRate >= 30 }
        }.max {
            let left = CMVideoFormatDescriptionGetDimensions($0.formatDescription)
            let right = CMVideoFormatDescriptionGetDimensions($1.formatDescription)
            return Int(left.width) * Int(left.height) < Int(right.width) * Int(right.height)
        } ?? supported[0]
        try device.lockForConfiguration()
        defer { device.unlockForConfiguration() }
        device.activeFormat = preferred
        UltraWideGeometricCorrection.applyWhileLocked(device)
        if preferred.videoSupportedFrameRateRanges.contains(where: { $0.minFrameRate <= 30 && $0.maxFrameRate >= 30 }) {
            let duration = CMTime(seconds: 1 / 30, preferredTimescale: 60_000)
            device.activeVideoMinFrameDuration = duration
            device.activeVideoMaxFrameDuration = duration
        }
        let dimensions = CMVideoFormatDescriptionGetDimensions(preferred.formatDescription)
        var selectedFields = [
            "device": Self.deviceSummary(device),
            "width": String(dimensions.width),
            "height": String(dimensions.height),
            "target_fps": "30"
        ]
        if UltraWideGeometricCorrection.containsUltraWide(device) {
            selectedFields.merge(UltraWideGeometricCorrection.diagnosticFields(for: device)) { first, _ in first }
        }
        recordDiagnostic("multicam_format_selected", selectedFields)
    }

    private static func positionName(_ position: AVCaptureDevice.Position) -> String {
        switch position {
        case .front: "front"
        case .back: "back"
        case .unspecified: "unspecified"
        @unknown default: "unknown"
        }
    }
}
#endif
