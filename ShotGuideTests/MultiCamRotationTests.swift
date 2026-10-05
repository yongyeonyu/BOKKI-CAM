import AVFoundation
import CameraCore
import CameraSessionRuntime
import UIKit
import XCTest
@testable import ShotGuide

final class MultiCamRotationTests: XCTestCase {
    @MainActor
    func testROTAUT1005MultiCameraAndCreatorNativePreviewUseResolvedSensorAngles() async throws {
        let service = MultiCamCaptureService()
        let view = MultiCamPreviewView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), previewService: service)
        let coordinator = CaptureSessionCoordinator()
        var attachment: UUID?
        do {
            _ = try await service.start(configuration: .default1080p30)
            func configure(angle: CGFloat, override: CGFloat?, creator: Bool) {
                view.configure(session: service.session, captureSessionCoordinator: coordinator,
                    captureGeneration: nil, attachesPreviewConnections: false,
                    rotationAngle: angle, fillsPreviewBounds: creator, configuration: .backMain,
                    frontSensorDriver: service.frontSensorDriver, backSensorDriver: service.backSensorDriver,
                    frontOutputSize: CGSize(width: 1920, height: 1080),
                    backOutputSize: CGSize(width: 1920, height: 1080),
                    frontOutputRotation: override, backOutputRotation: override)
                view.layoutIfNeeded()
            }
            func previewLayer(_ layer: CALayer) -> AVCaptureVideoPreviewLayer? {
                if let preview = layer as? AVCaptureVideoPreviewLayer { return preview }
                return layer.sublayers?.compactMap(previewLayer).first
            }
            configure(angle: 90, override: nil, creator: false)
            let frontContainer = try XCTUnwrap(view.subviews.first {
                $0.accessibilityIdentifier == "shotguide.multicam.preview.front"
            })
            let backContainer = try XCTUnwrap(view.subviews.first {
                $0.accessibilityIdentifier == "shotguide.multicam.preview.back"
            })
            let front = try XCTUnwrap(previewLayer(frontContainer.layer))
            let back = try XCTUnwrap(previewLayer(backContainer.layer))
            attachment = await service.attachPreviewConnections(frontLayer: front, backLayer: back)
            XCTAssertNotNil(attachment)
            let poses: [(CameraPhysicalOrientation, CGFloat)] = [
                (.portrait, 90), (.landscapeLeft, 0), (.portraitUpsideDown, 270), (.landscapeRight, 180)
            ]
            for creator in [false, true] {
                for override in [nil, 90.0, 180.0, 270.0, 0.0] as [Double?] {
                    for (pose, angle) in poses {
                        await service.setRecordingRotationAngle(angle, physicalOrientation: pose,
                            frontRotationOverride: override, backRotationOverride: override)
                        configure(angle: angle, override: override.map { CGFloat($0) }, creator: creator)
                        // The PIP rectangle describes the upright output, not
                        // the camera's model-specific mounting angle.
                        let portraitOutput = override.map { $0 == 90 || $0 == 270 }
                            ?? (pose == .portrait || pose == .portraitUpsideDown)
                        XCTAssertEqual(frontContainer.frame.width / frontContainer.frame.height,
                            portraitOutput ? 9.0 / 16.0 : 16.0 / 9.0, accuracy: 0.001,
                            "PIP aspect creator=\(creator) pose=\(pose) override=\(String(describing: override))")
                        for (layer, driver) in [(front, service.frontSensorDriver), (back, service.backSensorDriver)] {
                            let target = try XCTUnwrap(driver.previewOrientationTargetSnapshot)
                            let connection = try XCTUnwrap(layer.connection)
                            XCTAssertTrue(connection.isEnabled)
                            XCTAssertEqual(Double(connection.videoRotationAngle), target.previewRotationDegrees,
                                accuracy: 0.001, "creator=\(creator) pose=\(pose) override=\(String(describing: override))")
                        }
                    }
                }
                // An Auto front pane must remain independent of a manually
                // rotated rear pane in both presentation modes.
                await service.setRecordingRotationAngle(0, physicalOrientation: .landscapeLeft,
                    frontRotationOverride: nil, backRotationOverride: 180)
                view.configure(session: service.session, captureSessionCoordinator: coordinator,
                    captureGeneration: nil, attachesPreviewConnections: false,
                    rotationAngle: 0, fillsPreviewBounds: creator, configuration: .backMain,
                    frontSensorDriver: service.frontSensorDriver, backSensorDriver: service.backSensorDriver,
                    frontOutputRotation: nil, backOutputRotation: 180)
                view.layoutIfNeeded()
                XCTAssertEqual(Double(try XCTUnwrap(front.connection).videoRotationAngle),
                    try XCTUnwrap(service.frontSensorDriver.previewOrientationTargetSnapshot).previewRotationDegrees)
                XCTAssertEqual(Double(try XCTUnwrap(back.connection).videoRotationAngle),
                    try XCTUnwrap(service.backSensorDriver.previewOrientationTargetSnapshot).previewRotationDegrees)
            }
            if let attachment { await service.detachPreviewConnections(attachmentID: attachment) }
            try await service.stop()
        } catch {
            if let attachment { await service.detachPreviewConnections(attachmentID: attachment) }
            try? await service.stop()
            throw error
        }
    }

    @MainActor
    func testROTAUT1005RealSensorsResolveAutoAndFixedAnglesIndependently() async throws {
        // ROTAUT1005: real camera inputs; requested poses are a metadata matrix,
        // not evidence that the person physically rotated the phone.
        let service = MultiCamCaptureService()
        var rows: [[String: String]] = []
        do {
            _ = try await service.start(configuration: .default1080p30)
            let inputs = service.session.inputs.compactMap { $0 as? AVCaptureDeviceInput }
            let devices = try [AVCaptureDevice.Position.front, .back].map { position in
                try XCTUnwrap(inputs.first { $0.device.position == position }?.device)
            }
            let poses: [(CameraPhysicalOrientation, CGFloat)] = [
                (.portrait, 90), (.landscapeLeft, 0),
                (.portraitUpsideDown, 270), (.landscapeRight, 180)
            ]
            for override in [nil, 90.0, 180.0, 270.0, 0.0] as [Double?] {
                for (pose, angle) in poses {
                    await service.setRecordingRotationAngle(angle, physicalOrientation: pose,
                        frontRotationOverride: override, backRotationOverride: override)
                    for (device, driver) in zip(devices, [service.frontSensorDriver, service.backSensorDriver]) {
                        let target = try XCTUnwrap(driver.previewOrientationTargetSnapshot)
                        // Independent SDK oracle; do not compare the registry
                        // against another call to the production registry.
                        let expected: Double
                        if #available(iOS 27.0, *) {
                            let orientation: AVCaptureVideoOrientation
                            switch override ?? Double(angle) {
                            case 90: orientation = .portrait
                            case 180: orientation = .landscapeLeft
                            case 270: orientation = .portraitUpsideDown
                            default: orientation = .landscapeRight
                            }
                            expected = Double(AVCaptureDevice.RotationCoordinator(device: device,
                                previewLayer: nil).videoRotationAngleRelative(toDeviceOrientation: orientation))
                        } else {
                            expected = override ?? Double(angle)
                        }
                        rows.append([
                            "selection": override.map { String(($0 + 270).truncatingRemainder(dividingBy: 360)) } ?? "auto",
                            "requested_pose": pose.rawValue,
                            "actual_device_pose": String(UIDevice.current.orientation.rawValue),
                            "device_type": device.deviceType.rawValue,
                            "position": device.position == .front ? "front" : "back",
                            "preview_angle": String(target.previewRotationDegrees),
                            "capture_angle": String(target.captureRotationDegrees),
                            "expected_angle": String(expected),
                            "coordinator_angle": String(target.sensor.captureAngle)
                        ])
                        XCTAssertEqual(target.previewRotationDegrees, expected, accuracy: 0.001,
                            "\(pose.rawValue) \(device.position.rawValue) \(override.map(String.init(describing:)) ?? "auto")")
                        XCTAssertEqual(target.captureRotationDegrees, expected, accuracy: 0.001)
                    }
                }
            }
            try await service.stop()
        } catch {
            try? await service.stop()
            throw error
        }
        let directory = try FileManager.default.url(for: .documentDirectory, in: .userDomainMask,
            appropriateFor: nil, create: true).appendingPathComponent("ROTAUT1005", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let revision = ProcessInfo.processInfo.environment["SHOTGUIDE_ROTATION_REVISION"] ?? "current"
        try JSONSerialization.data(withJSONObject: rows, options: [.prettyPrinted, .sortedKeys])
            .write(to: directory.appendingPathComponent("sensor-matrix-\(revision).json"))
        XCTAssertEqual(rows.count, 40)
    }
}
