#if os(iOS) || os(tvOS) || os(visionOS) || targetEnvironment(macCatalyst)

// RFC0071006: read the committed graph on the existing service queue. This
// adapter retains no graph snapshot across a queue hop or configuration change.
@preconcurrency import AVFoundation
import CameraCore
import Foundation
import MultiPhotoModeKit

struct MultiPhotoConfiguredPhotoOutput {
    let role: MultiCameraRole
    let deviceID: String
    let device: AVCaptureDevice
    let input: AVCaptureDeviceInput
    let output: AVCapturePhotoOutput
}

enum MultiPhotoCaptureGraphReadiness {
    enum Check: Sendable {
        case ready
        case waiting(String)
        case failed(MultiPhotoCaptureError)
    }

    static func check(
        session: AVCaptureMultiCamSession,
        outputs: [MultiPhotoConfiguredPhotoOutput],
        phase: MultiPhotoCapturePhase,
        hasActiveDelegates: Bool,
        deviceRole: (AVCaptureDevice) -> MultiCameraRole?
    ) -> Check {
        guard session.isRunning else { return .waiting("session_not_running") }
        guard phase.roles.count == phase.deviceIDs.count,
              outputs.count == phase.roles.count else {
            return .failed(.captureFailed("The photo roles and output configuration do not match."))
        }
        guard !hasActiveDelegates else { return .waiting("previous_delegate_active") }
        for (index, configured) in outputs.enumerated() {
            let expectedRole = phase.roles[index]
            let expectedDeviceID = phase.deviceIDs[index]
            guard configured.role == expectedRole,
                  configured.deviceID == expectedDeviceID,
                  deviceRole(configured.device) == expectedRole else {
                return .failed(.roleDeviceMismatch(
                    role: expectedRole.rawValue,
                    deviceID: expectedDeviceID
                ))
            }
            guard session.inputs.contains(where: { $0 === configured.input }),
                  session.outputs.contains(where: { $0 === configured.output }),
                  let connection = configured.output.connection(with: .video),
                  connection.isEnabled,
                  connection.isActive else {
                return .waiting(configured.deviceID + ":connection_not_active")
            }
            let dimensions = configured.output.maxPhotoDimensions
            guard dimensions.width > 0, dimensions.height > 0 else {
                return .failed(.captureOutputNotReady(configured.deviceID + ":invalid_dimensions"))
            }
            guard configured.output.captureReadiness == .ready else {
                return .waiting(
                    configured.deviceID + ":readiness_" + String(configured.output.captureReadiness.rawValue)
                )
            }
        }
        return .ready
    }

    static func preparedGraphMatches(
        session: AVCaptureMultiCamSession,
        outputs: [MultiPhotoConfiguredPhotoOutput],
        phase: MultiPhotoCapturePhase,
        hasActiveDelegates: Bool,
        requestedDimensions: (MultiCameraRole) -> MultiPhotoDimensions?,
        expectedDimensions: (MultiPhotoConfiguredPhotoOutput) -> CMVideoDimensions?,
        photoAspectMatches: (CMVideoDimensions, MultiPhotoDimensions) -> Bool
    ) -> Bool {
        guard session.isRunning,
              session.hardwareCost <= 1,
              !hasActiveDelegates,
              phase.roles.count == phase.deviceIDs.count,
              outputs.count == phase.roles.count else {
            return false
        }
        let matches = zip(outputs.indices, outputs).allSatisfy {
            index, configured in
            if let requested = requestedDimensions(configured.role),
               !configured.device.activeFormat.supportedMaxPhotoDimensions.contains(where: {
                   Int($0.width) >= requested.width && Int($0.height) >= requested.height
                       && photoAspectMatches($0, requested)
               }) {
                return false
            }
            guard configured.role == phase.roles[index],
                  configured.deviceID == phase.deviceIDs[index],
                  session.inputs.contains(where: { $0 === configured.input }),
                  session.outputs.contains(where: { $0 === configured.output }),
                  let connection = configured.output.connection(with: .video),
                  connection.isEnabled,
                  connection.isActive,
                  let expected = expectedDimensions(configured) else { return false }
            let applied = configured.output.maxPhotoDimensions
            return applied.width == expected.width && applied.height == expected.height
        }
        return matches
    }
}

#endif
