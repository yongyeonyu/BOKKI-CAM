#if os(iOS) || os(tvOS) || os(visionOS) || targetEnvironment(macCatalyst)

@preconcurrency import AVFoundation
import CameraCore
import CameraHardwareKit
import CameraMediaProcessing
import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import ImagePipeline
import LUTKit
import MultiPhotoModeKit
import simd

// REFACTOR1117: moved unchanged out of MultiPhotoCaptureService.swift (DEVCAL1113 lens geometry, FIX26-1028 depth monitor).
extension MultiPhotoCaptureService {
    /// The latest intrinsic values of each running rear preview feed and the fixed angles and distances
    /// between the lenses. Readings carry `ProcessInfo.systemUptime`; an old one means the feed stopped.
    public func lensGeometrySnapshot() -> DeviceLensGeometrySnapshot {
        lensGeometryLock.withLock { lensGeometry }
    }

    /// Per preview frame this is one dictionary lookup and a compare; the attachment is read four times
    /// a second per lens.
    func recordLensGeometryOnQueue(role: MultiCameraRole, sampleBuffer: CMSampleBuffer, now: UInt64) {
        if let last = lensGeometryLastReadUptime[role],
           now &- last < Self.lensGeometryReadIntervalNanoseconds { return }
        guard role != .front else { return }
        lensGeometryLastReadUptime[role] = now
        // matrix_float3x3, column-major: (fx, 0, 0), (0, fy, 0), (cx, cy, 1).
        guard let data = CMGetAttachment(
            sampleBuffer, key: kCMSampleBufferAttachmentKey_CameraIntrinsicMatrix, attachmentModeOut: nil
        ) as? Data,
            data.count >= MemoryLayout<matrix_float3x3>.size,
            let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let matrix = data.withUnsafeBytes { $0.loadUnaligned(as: matrix_float3x3.self) }
        let device = configuredPreviewInputs.first(where: { $0.role == role })?.device
        let reading = LensIntrinsicsReading(
            focalLengthX: Double(matrix.columns.0.x),
            focalLengthY: Double(matrix.columns.1.y),
            principalPointX: Double(matrix.columns.2.x),
            principalPointY: Double(matrix.columns.2.y),
            frameWidth: CVPixelBufferGetWidth(buffer),
            frameHeight: CVPixelBufferGetHeight(buffer),
            lensPosition: device.map { Double($0.lensPosition) },
            uptimeSeconds: ProcessInfo.processInfo.systemUptime
        )
        // The factory angles and distances do not change; they are read once per session graph.
        var extrinsics: (ultraWide: LensExtrinsics?, telephoto: LensExtrinsics?)?
        if !lensExtrinsicsRead {
            lensExtrinsicsRead = true
            extrinsics = readLensExtrinsics()
        }
        lensGeometryLock.withLock {
            lensGeometry.setIntrinsics(reading, for: role)
            if let extrinsics {
                lensGeometry.ultraWideToWide = extrinsics.ultraWide
                lensGeometry.telephotoToWide = extrinsics.telephoto
            }
        }
    }

    private func readLensExtrinsics() -> (ultraWide: LensExtrinsics?, telephoto: LensExtrinsics?) {
        var devices: [MultiCameraRole: AVCaptureDevice] = [:]
        for device in makeDiscoverySession().devices where device.constituentDevices.isEmpty {
            guard let role = role(for: device), devices[role] == nil else { continue }
            devices[role] = device
        }
        guard let wide = devices[.backWide] else { return (nil, nil) }
        // matrix_float4x3, column-major: three rotation columns, then the translation in millimetres;
        // X_to = R * X_from + t.
        func extrinsics(from role: MultiCameraRole) -> LensExtrinsics? {
            guard let device = devices[role],
                  let data = AVCaptureDevice.extrinsicMatrix(from: device, to: wide),
                  data.count >= MemoryLayout<matrix_float4x3>.size else { return nil }
            let columns = data.withUnsafeBytes { $0.loadUnaligned(as: matrix_float4x3.self) }.columns
            return LensExtrinsics(columnMajor: [
                columns.0.x, columns.0.y, columns.0.z,
                columns.1.x, columns.1.y, columns.1.z,
                columns.2.x, columns.2.y, columns.2.z,
                columns.3.x, columns.3.y, columns.3.z
            ].map(Double.init))
        }
        return (extrinsics(from: .backUltraWide), extrinsics(from: .backTelephoto))
    }

    /// A preview feed is being (re)built: its old reading no longer describes it.
    func resetLensGeometryOnQueue(role: MultiCameraRole) {
        lensGeometryLastReadUptime.removeValue(forKey: role)
        lensExtrinsicsRead = false
        lensGeometryLock.withLock { lensGeometry.setIntrinsics(nil, for: role) }
    }

    // `-camera.multiPhoto.calibrationProbe YES`: one `lens_calibration_probe` line per feed per preview
    // configuration, with the raw numbers.
    #if DEBUG
    static let calibrationProbeEnabled = UserDefaults.standard.bool(forKey: "camera.multiPhoto.calibrationProbe")
    #else
    static let calibrationProbeEnabled = false
    #endif

    func emitCalibrationProbe(role: MultiCameraRole, sampleBuffer: CMSampleBuffer) {
        func floats(_ data: Data?) -> [Float] {
            guard let data else { return [] }
            return data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        }
        func text(_ values: [Float]) -> String { values.map { String(format: "%.5f", $0) }.joined(separator: ",") }
        let devices = Dictionary(
            makeDiscoverySession().devices.compactMap { device -> (MultiCameraRole, AVCaptureDevice)? in
                guard device.constituentDevices.isEmpty, let role = self.role(for: device) else { return nil }
                return (role, device)
            },
            uniquingKeysWith: { first, _ in first }
        )
        var fields: [String: String] = ["role": role.rawValue]
        if let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) {
            fields["buffer"] = "\(CVPixelBufferGetWidth(buffer))x\(CVPixelBufferGetHeight(buffer))"
        }
        // 3x3, column-major, columns padded to four floats: fx 0 0 _ | 0 fy 0 _ | cx cy 1 _
        let intrinsic = floats(CMGetAttachment(
            sampleBuffer, key: kCMSampleBufferAttachmentKey_CameraIntrinsicMatrix, attachmentModeOut: nil
        ) as? Data)
        fields["intrinsic_raw"] = intrinsic.isEmpty ? "none" : text(intrinsic)
        if intrinsic.count >= 10 {
            fields["fx"] = String(format: "%.3f", intrinsic[0])
            fields["fy"] = String(format: "%.3f", intrinsic[5])
            fields["cx"] = String(format: "%.3f", intrinsic[8])
            fields["cy"] = String(format: "%.3f", intrinsic[9])
        }
        if let device = devices[role] {
            let format = device.activeFormat
            let dimensions = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            fields["format"] = "\(dimensions.width)x\(dimensions.height)"
            fields["fov"] = String(format: "%.3f", format.videoFieldOfView)
            fields["fov_corrected"] = String(format: "%.3f", format.geometricDistortionCorrectedVideoFieldOfView)
            fields["correction_supported"] = String(device.isGeometricDistortionCorrectionSupported)
            fields["correction_enabled"] = String(device.isGeometricDistortionCorrectionEnabled)
            fields["lens_position"] = String(format: "%.4f", device.lensPosition)
            // 4x3, column-major: rotation columns, then translation in millimetres, from this lens to the wide.
            if role != .backWide, let wide = devices[.backWide] {
                let extrinsic = floats(AVCaptureDevice.extrinsicMatrix(from: device, to: wide))
                fields["extrinsic_to_wide"] = extrinsic.isEmpty ? "none" : text(extrinsic)
            }
        }
        emit("lens_calibration_probe", fields)
    }

    // MARK: - FIX26-1028 (#13) depth monitor on the multi-photo session

    func depthSubstituteDevice(
        for role: MultiCameraRole, replacing device: AVCaptureDevice
    ) -> AVCaptureDevice? {
        guard role == .backWide, depthMonitorEnabled,
              device.deviceType == .builtInWideAngleCamera,
              let lidar = AVCaptureDevice.default(.builtInLiDARDepthCamera, for: .video, position: .back),
              lidar.formats.contains(where: { !$0.supportedDepthDataFormats.isEmpty })
        else { return nil }
        return lidar
    }

    func attachDepthOutputOnQueue(device: AVCaptureDevice, input: AVCaptureDeviceInput, role: MultiCameraRole) {
        func unavailable(_ reason: String) {
            emit("depth_output_unavailable", ["role": role.rawValue, "reason": reason])
        }
        guard let depthPort = input.ports.first(where: { $0.mediaType == .depthData }) else {
            return unavailable("no_depth_port")
        }
        let depthFormats = device.activeFormat.supportedDepthDataFormats.filter {
            CMFormatDescriptionGetMediaSubType($0.formatDescription) == kCVPixelFormatType_DepthFloat16
                || CMFormatDescriptionGetMediaSubType($0.formatDescription) == kCVPixelFormatType_DepthFloat32
        }
        guard let depthFormat = depthFormats.max(by: {
            CMVideoFormatDescriptionGetDimensions($0.formatDescription).width
                < CMVideoFormatDescriptionGetDimensions($1.formatDescription).width
        }) else { return unavailable("no_depth_format_for_active_format") }
        let output = AVCaptureDepthDataOutput()
        output.alwaysDiscardsLateDepthData = true
        output.isFilteringEnabled = true
        guard session.canAddOutput(output) else { return unavailable("cannot_add_output") }
        session.addOutputWithNoConnections(output)
        let connection = AVCaptureConnection(inputPorts: [depthPort], output: output)
        guard session.canAddConnection(connection) else {
            session.removeOutput(output)
            return unavailable("cannot_add_connection")
        }
        session.addConnection(connection)
        do {
            try device.lockForConfiguration()
            device.activeDepthDataFormat = depthFormat
            device.unlockForConfiguration()
        } catch {
            unavailable("depth_format_lock_failed")
        }
        let delegate = PreviewDepthDelegate { [weak self] depth, timestamp in
            guard let self else { return }
            let handler = self.eventLock.withLock { self.storedDepthDataHandler }
            handler?(depth, timestamp)
        }
        output.setDelegate(delegate, callbackQueue: queue)
        depthDataOutput = output
        depthDataDelegate = delegate
        let dimensions = CMVideoFormatDescriptionGetDimensions(depthFormat.formatDescription)
        emit("depth_output_configured", [
            "role": role.rawValue,
            "device_type": device.deviceType.rawValue,
            "width": String(dimensions.width),
            "height": String(dimensions.height)
        ])
    }
}

#endif
