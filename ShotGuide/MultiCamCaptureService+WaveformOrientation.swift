// STRUCT1101 (R7): split from MultiCamCaptureService.swift; bodies unchanged. Night-exposure code stays in the main file.
@preconcurrency import AVFoundation
import CameraCore
import CameraMediaProcessing
import CameraModesKit
import CameraPreviewKit
import CameraHardwareKit
import CoreMedia
import CoreImage
import DeviceHealthKit
import DualCameraEngine
import MultiCameraModes
import MultiCameraRuntime
import MultiCameraModeRuntime
import MultiCameraRecordingPolicy
import Foundation
import Metal
import SensorEngine
import VideoModes
import VideoModeRuntime
import VideoToolbox

extension MultiCamCaptureService {
    func installAudioWaveformDelegates() {
        guard let audioWaveformMeter, !audioRoutes.isEmpty else {
            audioRoutes.forEach { $0.output.setSampleBufferDelegate(nil, queue: nil) }
            delegates = [frontVideoDelegate, backVideoDelegate].compactMap { $0 as NSObject? }
            return
        }
        let waveformSampleHandler = makeWaveformSampleHandler(for: audioWaveformMeter)
        let waveformGeneration = audioWaveformMeter.currentGeneration()
        let audioDelegates = audioRoutes.map { route in
            MultiCameraSampleBufferDelegate(
                side: nil,
                audioRouteID: route.descriptor.routeID,
                waveformSampleHandler: waveformSampleHandler,
                waveformRouteID: waveformRouteID(for: route.descriptor),
                waveformLabel: waveformLabel(for: route.descriptor),
                waveformIsShared: waveformIsShared(route.descriptor),
                waveformGeneration: waveformGeneration,
                recordDiagnostic: { event, fields in
                    CameraDiagnostics.shared.record(event, fields: fields)
                }
            )
        }
        delegates = [frontVideoDelegate, backVideoDelegate].compactMap { $0 as NSObject? }
            + audioDelegates.map { $0 as NSObject }
        for (route, delegate) in zip(audioRoutes, audioDelegates) {
            route.output.setSampleBufferDelegate(delegate, queue: route.queue)
        }
    }

    func waveformRouteID(for descriptor: DualCaptureAudioRouteDescriptor) -> String {
        "multicam.\(descriptor.role.rawValue).\(descriptor.routeID)"
    }

    func makeWaveformSampleHandler(
        for meter: AudioWaveformMeter
    ) -> MultiCameraWaveformSampleHandler {
        { sampleBuffer, routeID, label, isShared, generation in
            meter.consume(
                sampleBuffer,
                routeID: routeID,
                label: label,
                isShared: isShared,
                generation: generation
            )
        }
    }

    func waveformLabel(for descriptor: DualCaptureAudioRouteDescriptor) -> String {
        waveformLabel(for: descriptor.role, sourcePosition: descriptor.sourcePosition)
    }

    func waveformLabel(for role: DualCaptureAudioRole, sourcePosition: String) -> String {
        switch role {
        case .frontCamera: "Front"
        case .backCamera: "Back"
        // FIX26-1028 (#11): one vocabulary with the single-camera widget.
        case .aggregate: usesExternalAudioInput ? "Ext" : "System"
        // MICNAM1003: this extra input is still metered/recorded; name its UI role.
        // MICBTM1029: it is the phone's third built-in microphone (Apple's "Bottom" data
        // source, position unspecified), not an external input, so it is no longer "EXT".
        case .unused:
            switch sourcePosition {
            case "front": "Front"
            case "back": "Back"
            default: "Bottom"
            }
        }
    }

    func waveformIsShared(_ descriptor: DualCaptureAudioRouteDescriptor) -> Bool {
        descriptor.role == .aggregate
            || (frontAudioRouteID == descriptor.routeID && backAudioRouteID == descriptor.routeID)
    }

    func refreshSensorOrientationResolutions() {
        orientationEpoch &+= 1
        let sensors: [(device: AVCaptureDevice?, driver: CameraSensorDriver,
                       slot: String, override: Double?)] = [
            (frontInput?.device, frontSensorDriver, "front", frontRotationOverride),
            (backInput?.device, backSensorDriver, "back", backRotationOverride)
        ]
        for (device, driver, slot, paneOverride) in sensors {
            guard let device else { continue }
            let role = sensorRole(for: device)
            let isPhysicallyFront = device.position == .front
            let sensor = sensorOrientationRegistry.snapshot(
                device: device,
                role: role,
                orientationEpoch: orientationEpoch,
                supportsMirroring: isPhysicallyFront,
                mirrorsByDefault: isPhysicallyFront
            )
            // ROTAUT1005: Auto follows the committed physical cardinal, not an
            // earlier gravity snapshot. Manual angles use the same per-sensor
            // mapping: upright 0° is not raw AVFoundation 90° on every camera.
            let manualAngle = paneOverride
            let requestedAngle = manualAngle ?? Double(recordingRotationAngle)
            let resolvedAngle = sensorOrientationRegistry.captureRotationAngle(
                for: device, deviceOrientationAngle: requestedAngle
            )
            let previewDeviceAngle = MultiCamPreviewRotationPolicy.deviceAngle(
                captureAngle: Double(recordingRotationAngle),
                paneOverride: manualAngle,
                fixedCanvasAngle: fixedCanvasPreviewRotation.map { Double($0) }
            )
            let previewAngle = sensorOrientationRegistry.captureRotationAngle(
                for: device, deviceOrientationAngle: previewDeviceAngle
            )
            driver.setPreviewOrientationTarget(CameraOrientationResolution(
                sensor: sensor,
                canvas: .followDevice,
                mirror: isPhysicallyFront,
                physicalOrientation: physicalOrientation,
                previewRotationDegrees: previewAngle,
                captureRotationDegrees: resolvedAngle,
                orientationEpoch: orientationEpoch
            ))
            CameraDiagnostics.shared.record("multicam_sensor_orientation_resolved", fields: [
                "role": role.rawValue,
                "position": slot,
                "rotation_selection": manualAngle.map {
                    String(Int(($0 + 270).truncatingRemainder(dividingBy: 360)))
                } ?? "auto",
                "requested_device_angle": String(requestedAngle),
                "sensor_upright_angle": sensor.portraitCaptureAngle.map { String($0) } ?? "unknown",
                "coordinator_capture_angle": String(sensor.captureAngle),
                "coordinator_preview_angle": String(sensor.previewAngle),
                "preview_device_angle": String(previewDeviceAngle),
                "fixed_canvas_preview_angle": fixedCanvasPreviewRotation.map { String(describing: $0) } ?? "none",
                "target_preview_angle": String(previewAngle),
                "target_capture_angle": String(resolvedAngle),
                "physical_orientation": physicalOrientation.rawValue
            ])
        }
        updateHorizonProcessorOrientations()
    }

    private func updateHorizonProcessorOrientations() {
        guard horizonMode.isEnabled, !horizonProcessors.isEmpty else { return }
        let now = CMTimeGetSeconds(CMClockGetTime(CMClockGetHostTimeClock()))
        horizonProcessors[.front]?.setOrientation(
            baseRotationDegrees: portraitSensorRotationDegrees(for: .front) - resolvedHorizonCaptureRotationDegrees(for: .front),
            mirrored: horizonMirroredBySide[.front] ?? false,
            effectiveHostTimestamp: now
        )
        horizonProcessors[.back]?.setOrientation(
            baseRotationDegrees: portraitSensorRotationDegrees(for: .back) - resolvedHorizonCaptureRotationDegrees(for: .back),
            mirrored: horizonMirroredBySide[.back] ?? false,
            effectiveHostTimestamp: now
        )
    }

    func portraitSensorRotationDegrees(for side: DualCaptureCameraSide) -> Double {
        guard let device = side == .front ? frontInput?.device : backInput?.device else { return 90 }
        return sensorOrientationRegistry.captureRotationAngle(for: device, deviceOrientationAngle: 90)
    }

    func resolvedHorizonCaptureRotationDegrees(for side: DualCaptureCameraSide) -> Double {
        let resolvedBySensor = side == .front
            ? frontSensorDriver.orientationResolutionSnapshot?.captureRotationDegrees
            : backSensorDriver.orientationResolutionSnapshot?.captureRotationDegrees
        return resolvedBySensor
            ?? horizonCaptureRotationDegrees
            ?? Double(recordingRotationAngle)
    }

    private func sensorRole(for device: AVCaptureDevice) -> MultiCameraRole {
        if device.position == .front { return .front }
        switch device.deviceType {
        case .builtInUltraWideCamera: return .backUltraWide
        case .builtInTelephotoCamera: return .backTelephoto
        default: return .backWide
        }
    }
}
