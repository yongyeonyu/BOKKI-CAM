import AVFoundation
import CameraContracts
import CoreMedia
import Foundation
import QuartzCore

/// Registers the AVFoundation rotation coordinator once per physical sensor.
/// The registry is shared by camera modes so they consume the same immutable
/// sensor snapshot instead of deriving a role-specific angle independently.
public final class SensorOrientationRegistry: @unchecked Sendable {
    private let lock = NSLock()
    private var coordinators: [String: AVCaptureDevice.RotationCoordinator] = [:]
    private var revisions: [String: UInt64] = [:]

    public init() {}

    public func register(
        device: AVCaptureDevice,
        role: MultiCameraRole? = nil,
        previewLayer: CALayer? = nil,
        orientationEpoch: UInt64 = 0,
        supportsMirroring: Bool = false,
        mirrorsByDefault: Bool = false
    ) -> SensorUprightSnapshot {
        snapshot(
            device: device,
            role: role,
            previewLayer: previewLayer,
            orientationEpoch: orientationEpoch,
            supportsMirroring: supportsMirroring,
            mirrorsByDefault: mirrorsByDefault
        )
    }

    public func snapshot(
        device: AVCaptureDevice,
        role: MultiCameraRole? = nil,
        previewLayer: CALayer? = nil,
        orientationEpoch: UInt64 = 0,
        supportsMirroring: Bool = false,
        mirrorsByDefault: Bool = false
    ) -> SensorUprightSnapshot {
        let sourceDimensions = CMVideoFormatDescriptionGetDimensions(
            device.activeFormat.formatDescription
        )
        lock.lock()
        let coordinator: AVCaptureDevice.RotationCoordinator
        if let current = coordinators[device.uniqueID],
           current.device === device,
           current.previewLayer === previewLayer {
            coordinator = current
        } else {
            coordinator = AVCaptureDevice.RotationCoordinator(
                device: device,
                previewLayer: previewLayer
            )
            coordinators[device.uniqueID] = coordinator
        }
        let revision = (revisions[device.uniqueID] ?? 0) &+ 1
        revisions[device.uniqueID] = revision
        lock.unlock()
        return SensorUprightSnapshot(
            role: role,
            position: device.position == .front ? .front : .back,
            deviceType: device.deviceType.rawValue,
            previewAngle: Double(coordinator.videoRotationAngleForHorizonLevelPreview),
            captureAngle: Double(coordinator.videoRotationAngleForHorizonLevelCapture),
            supportsMirroring: supportsMirroring,
            mirrorsByDefault: mirrorsByDefault,
            sourceWidth: Int(sourceDimensions.width),
            sourceHeight: Int(sourceDimensions.height),
            orientationEpoch: orientationEpoch,
            revision: revision,
            source: .rotationCoordinator
        )
    }
}
