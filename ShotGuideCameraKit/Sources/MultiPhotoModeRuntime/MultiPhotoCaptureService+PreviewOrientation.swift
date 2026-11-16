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

// REFACTOR1117: moved unchanged out of MultiPhotoCaptureService.swift (preview layer connections and rotation).
extension MultiPhotoCaptureService {
    func connectRegisteredPreviewLayers() throws {
        previewLayers = previewLayers.filter { $0.value.layer != nil }
        for configured in configuredPreviewInputs {
            if previewLayers[configured.role]?.layer == nil { continue }
            try connectRegisteredPreviewLayer(for: configured)
        }
    }

    func connectRegisteredPreviewLayer(
        for configured: ConfiguredPreviewInput
    ) throws {
        guard let layer = previewLayers[configured.role]?.layer else {
            throw MultiPhotoCaptureError.previewLayerUnavailable(configured.role.rawValue)
        }
        let portIDs = Set(configured.input.ports.map(ObjectIdentifier.init))
        if previewConnections.contains(where: { connection in
            connection.videoPreviewLayer === layer
                && connection.inputPorts.contains { portIDs.contains(ObjectIdentifier($0)) }
        }) {
            return
        }
        guard let port = configured.input.ports.first(where: { $0.mediaType == .video }) else {
            throw MultiPhotoCaptureError.videoPortUnavailable(configured.deviceID)
        }
        let connection = AVCaptureConnection(inputPort: port, videoPreviewLayer: layer)
        let orientation = sensorOrientationRegistry.register(
            device: configured.device,
            role: configured.role,
            previewLayer: layer,
            orientationEpoch: orientationEpoch,
            supportsMirroring: configured.role == .front,
            mirrorsByDefault: configured.role == .front
        )
        sensorOrientationSnapshots[configured.role] = orientation
        applyPreviewVideoTransform(
            to: connection,
            role: configured.role
        )
        emit("sensor_orientation_snapshot", [
            "role": configured.role.rawValue,
            "preview_angle": String(orientation.previewAngle),
            "capture_angle": String(orientation.captureAngle),
            "epoch": String(orientation.orientationEpoch),
            "revision": String(orientation.revision),
            "source": orientation.source.rawValue
        ])
        guard session.canAddConnection(connection) else {
            throw MultiPhotoCaptureError.cannotAddOutput(configured.deviceID)
        }
        session.addConnection(connection)
        previewConnections.append(connection)
    }

    func applyVideoRotation(
        to connection: AVCaptureConnection,
        angle: CGFloat? = nil
    ) {
        let resolvedAngle = angle ?? videoRotationAngle
        if connection.isVideoRotationAngleSupported(resolvedAngle) {
            connection.videoRotationAngle = resolvedAngle
        }
    }

    func applyPreviewVideoTransform(
        to connection: AVCaptureConnection,
        role: MultiCameraRole
    ) {
        let resolvedAngle = previewRotationAngle(for: role)
        applyVideoRotation(to: connection, angle: resolvedAngle)
        if connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = role == .front
        }
    }

    func applyRawPreviewVideoTransform(to connection: AVCaptureConnection) {
        if connection.isVideoRotationAngleSupported(0) {
            connection.videoRotationAngle = 0
        }
        if connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = false
        }
    }

    private func sensorCaptureRotationAngle(_ angle: CGFloat, for role: MultiCameraRole) -> CGFloat {
        guard let device = configuredPreviewInputs.first(where: { $0.role == role })?.device else { return angle }
        return CGFloat(sensorOrientationRegistry.captureRotationAngle(
            for: device, deviceOrientationAngle: Double(angle)
        ))
    }

    func previewRotationAngle(for role: MultiCameraRole) -> CGFloat {
        let isLandscape = physicalOrientation == .landscapeLeft
            || physicalOrientation == .landscapeRight
        let sensorAngle: CGFloat
        if let override = sensorRotationOverrides[role] {
            return CGFloat(override)
        } else if isLandscape {
            // Keep the last valid handset direction, then resolve the selected
            // sensor's mounting angle. Front and rear need not share that angle.
            sensorAngle = sensorCaptureRotationAngle(videoRotationAngle, for: role)
        } else if usesHorizonLevelRotation {
            sensorAngle = CGFloat(
                sensorOrientationSnapshots[role]?.previewAngle ?? Double(videoRotationAngle)
            )
        } else {
            sensorAngle = sensorCaptureRotationAngle(videoRotationAngle, for: role)
        }
        return Self.previewRotationAngle(
            sensorAngle: sensorAngle,
            physicalOrientation: physicalOrientation,
            mirrored: role == .front,
            fixedCanvasRotation: fixedCanvasPreviewRotation.map { sensorCaptureRotationAngle($0, for: role) }
        )
    }

    func previewDataOutputRotationAngle(for role: MultiCameraRole) -> Double {
        previewDataOutputs[role]?
            .connection(with: .video)
            .map { Double($0.videoRotationAngle) } ?? 0
    }

    func previewRotationResidualAngle(for role: MultiCameraRole) -> Double {
        Self.rotationDifference(
            target: Double(previewRotationAngle(for: role)),
            applied: previewDataOutputRotationAngle(for: role)
        )
    }

    func orientationReadback(
        value: (MultiCameraRole) -> Double
    ) -> String {
        sensorOrientationSnapshots.keys
            .sorted { $0.rawValue < $1.rawValue }
            .map { "\($0.rawValue)=\(String(format: "%.1f", value($0)))" }
            .joined(separator: ",")
    }

    static func previewRotationAngle(
        sensorAngle: CGFloat,
        physicalOrientation: CameraPhysicalOrientation,
        mirrored: Bool,
        fixedCanvasRotation: CGFloat? = nil
    ) -> CGFloat {
        // The phone canvas turns with the handset; capture keeps its own basis.
        if let fixedCanvasRotation { return fixedCanvasRotation }
        guard physicalOrientation == .portrait || physicalOrientation == .portraitUpsideDown else {
            return sensorAngle
        }
        // Mirroring follows rotation, so its input angle must turn the other way
        // to produce the same clockwise quarter-turn on the displayed preview.
        return CGFloat(CameraSourceToDisplayTransform(
            rotationDegrees: Double(sensorAngle) + (mirrored ? -90 : 90),
            mirrorsHorizontally: mirrored
        ).rotationDegrees)
    }

    func captureRotationAngle(for role: MultiCameraRole) -> CGFloat {
        if let override = sensorRotationOverrides[role] { return CGFloat(override) }
        guard usesHorizonLevelRotation else { return sensorCaptureRotationAngle(videoRotationAngle, for: role) }
        return CGFloat(sensorOrientationSnapshots[role]?.captureAngle ?? Double(videoRotationAngle))
    }

    func orientationResolution(for role: MultiCameraRole) -> CameraOrientationResolution {
        let position: CameraPosition = role == .front ? .front : .back
        let previewTargetRotationDegrees = previewRotationAngle(for: role)
        let appliedPreviewRotationDegrees = previewDataOutputs[role]?
            .connection(with: .video)
            .map { Double($0.videoRotationAngle) } ?? 0
        let appliedCaptureRotationDegrees = configuredOutputs
            .first(where: { $0.role == role })?
            .output
            .connection(with: .video)
            .map { Double($0.videoRotationAngle) }
        let sensor = sensorOrientationSnapshots[role] ?? SensorUprightSnapshot(
            role: role,
            position: position,
            deviceType: "unavailable",
            previewAngle: Double(videoRotationAngle),
            captureAngle: Double(videoRotationAngle),
            supportsMirroring: role == .front,
            mirrorsByDefault: role == .front,
            orientationEpoch: orientationEpoch,
            source: .unavailable
        )
        return CameraOrientationResolution(
            sensor: sensor,
            canvas: .followDevice,
            mirror: sensor.supportsMirroring && sensor.mirrorsByDefault,
            physicalOrientation: physicalOrientation,
            // Video-data buffers can already carry an AVFoundation rotation.
            // The preview renderer receives only the remaining source-to-screen
            // rotation, so a frame is never rotated twice.
            previewRotationDegrees: Self.rotationDifference(
                target: Double(previewTargetRotationDegrees),
                applied: appliedPreviewRotationDegrees
            ),
            captureRotationDegrees: appliedCaptureRotationDegrees
                ?? Double(captureRotationAngle(for: role)),
            orientationEpoch: orientationEpoch
        )
    }

    private static func rotationDifference(target: Double, applied: Double) -> Double {
        CameraSourceToDisplayTransform(
            rotationDegrees: target - applied,
            mirrorsHorizontally: false
        ).rotationDegrees
    }

    func appliedPreviewFrameDurationNanosecondsOnQueue(
        for role: MultiCameraRole
    ) -> Int64? {
        guard let device = configuredPreviewInputs.first(where: { $0.role == role })?.device else {
            return nil
        }
        let seconds = device.activeVideoMinFrameDuration.seconds
        guard seconds.isFinite, seconds > 0 else { return nil }
        return max(1, Int64((seconds * 1_000_000_000).rounded()))
    }
}

#endif
