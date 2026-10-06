#if os(iOS)
import AVFoundation
import VideoModes
import VideoModeRuntime

/// ACTLAT1006: a preview proxy never replaces the full-resolution recording output.
/// The caller owns the session configuration transaction and capture actor.
public final class ActionPreviewOutputRuntime {
    public private(set) var output = AVCaptureVideoDataOutput()
    public private(set) var rejectionReason: String?
    public private(set) var stabilizationPreference: VideoConnectionStabilizationPreference?
    private var rejectedSignature: String?

    public init() {}

    public func isAttached(to session: AVCaptureSession) -> Bool {
        session.outputs.contains { $0 === output }
    }

    public func requiresConfiguration(in session: AVCaptureSession,
                                      input: AVCaptureDeviceInput?, enabled: Bool) -> Bool {
        let attached = isAttached(to: session)
        guard enabled, let input else { return attached }
        if attached {
            return output.connection(with: .video)?.inputPorts.contains {
                input.ports.contains($0)
            } != true || fastPreference(for: input) != stabilizationPreference
        }
        return !attached && rejectedSignature != signature(input)
    }

    @discardableResult
    public func configure(in session: AVCaptureSession, input: AVCaptureDeviceInput?,
                          enabled: Bool, delegate: AVCaptureVideoDataOutputSampleBufferDelegate,
                          queue: DispatchQueue, pixelFormat: OSType?) -> Bool {
        let attached = isAttached(to: session)
        guard enabled, let input else {
            detach(from: session)
            rejectedSignature = nil
            rejectionReason = nil
            return false
        }
        if attached && !requiresConfiguration(in: session, input: input, enabled: true) { return true }
        if attached { detach(from: session) }
        let key = signature(input)
        guard rejectedSignature != key else { return false }
        rejectionReason = nil
        guard let preference = fastPreference(for: input),
              VideoStabilizationConnectionRuntime.nativeMode(for: preference) != nil else {
            return reject("preview_stabilization_format_unsupported", signature: key)
        }
        // Configure proxy dimensions before attaching: mutating these on an
        // attached output can raise an AVFoundation exception.
        output.automaticallyConfiguresOutputBufferDimensions = false
        output.deliversPreviewSizedOutputBuffers = true
        output.alwaysDiscardsLateVideoFrames = true
        if let pixelFormat { output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: pixelFormat] }
        guard session.canAddOutput(output) else { return reject("preview_output_unavailable", signature: key) }
        session.addOutputWithNoConnections(output)
        let ports = input.ports.filter { $0.mediaType == .video }
        guard !ports.isEmpty else {
            session.removeOutput(output)
            return reject("video_port_unavailable", signature: key)
        }
        let connection = AVCaptureConnection(inputPorts: ports, output: output)
        guard session.canAddConnection(connection) else {
            session.removeOutput(output)
            return reject("shared_video_port_unavailable", signature: key)
        }
        session.addConnection(connection)
        guard session.hardwareCost <= 1 else {
            detach(from: session)
            return reject("preview_hardware_cost_exceeded", signature: key)
        }
        guard VideoStabilizationConnectionRuntime.apply(preference, to: connection) != nil else {
            detach(from: session)
            return reject("preview_connection_stabilization_unsupported", signature: key)
        }
        stabilizationPreference = preference
        output.setSampleBufferDelegate(delegate, queue: queue)
        return true
    }

    /// Keep a cached unsupported configuration while rebuilding its input ports.
    public func detach(from session: AVCaptureSession) {
        output.setSampleBufferDelegate(nil, queue: nil)
        if isAttached(to: session) {
            output.connections.forEach(session.removeConnection)
            session.removeOutput(output)
        }
        stabilizationPreference = nil
    }

    public func reset() {
        output.setSampleBufferDelegate(nil, queue: nil)
        output = AVCaptureVideoDataOutput()
        rejectedSignature = nil
        rejectionReason = nil
        stabilizationPreference = nil
    }

    private func fastPreference(for input: AVCaptureDeviceInput) -> VideoConnectionStabilizationPreference? {
        let format = input.device.activeFormat
        return VideoModeStabilizationPolicy.fastPreviewPreference(previewSized: true,
            supportsPreviewOptimized: format.isVideoStabilizationModeSupported(.previewOptimized),
            supportsLowLatency: format.isVideoStabilizationModeSupported(.lowLatency),
            supportsStandard: format.isVideoStabilizationModeSupported(.standard))
    }

    private func signature(_ input: AVCaptureDeviceInput) -> String {
        "\(input.device.uniqueID):\(ObjectIdentifier(input.device.activeFormat))"
    }

    private func reject(_ reason: String, signature: String) -> Bool {
        rejectedSignature = signature
        rejectionReason = reason
        return false
    }
}
#endif
