// MACCAT1206: RotationCoordinator.videoRotationAngleRelative is unavailable on Mac Catalyst; the Mac has no
// multi-camera rotation to check.
#if !targetEnvironment(macCatalyst)
import AVFoundation
import CameraCore
import CameraSessionRuntime
import UIKit
import XCTest
@testable import ShotGuide

final class MultiCamRotationTests: XCTestCase {
    @MainActor
    func testMCROTA1009AutoUsesPortraitPreviewCanvasAndIndependentCaptureAngles() async throws {
        guard AVCaptureMultiCamSession.isMultiCamSupported,
              AVCaptureDevice.authorizationStatus(for: .video) == .authorized else {
            throw XCTSkip("Physical MultiCam support and camera permission are required")
        }
        let service = MultiCamCaptureService()
        let view = MultiCamPreviewView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), previewService: service)
        let coordinator = CaptureSessionCoordinator()
        var attachment: UUID?
        var rows: [[String: String]] = []
        func sdkAngle(_ device: AVCaptureDevice, logical: Double) -> Double {
            if #available(iOS 27, *) {
                let orientation: AVCaptureVideoOrientation = switch logical {
                case 90: .portrait
                case 180: .landscapeLeft
                case 270: .portraitUpsideDown
                default: .landscapeRight
                }
                return Double(AVCaptureDevice.RotationCoordinator(device: device, previewLayer: nil)
                    .videoRotationAngleRelative(toDeviceOrientation: orientation))
            }
            return logical
        }
        func previewLayer(_ layer: CALayer) -> AVCaptureVideoPreviewLayer? {
            if let preview = layer as? AVCaptureVideoPreviewLayer { return preview }
            return layer.sublayers?.compactMap(previewLayer).first
        }
        do {
            _ = try await service.start(configuration: .default1080p30)
            let devices = try [AVCaptureDevice.Position.front, .back].map { position in
                try XCTUnwrap(service.session.inputs.compactMap { $0 as? AVCaptureDeviceInput }
                    .first { $0.device.position == position }?.device)
            }
            func configure(angle: CGFloat, manual: Double?, configuration: MultiCamPreviewConfiguration,
                           processing: MultiCamProcessingMode) {
                view.configure(session: service.session, captureSessionCoordinator: coordinator,
                    captureGeneration: nil, attachesPreviewConnections: false,
                    rotationAngle: angle, fixedCanvasPreviewRotation: 90, processingMode: processing,
                    configuration: configuration,
                    frontSensorDriver: service.frontSensorDriver, backSensorDriver: service.backSensorDriver,
                    frontOutputSize: CGSize(width: 1920, height: 1080),
                    backOutputSize: CGSize(width: 1920, height: 1080),
                    frontOutputRotation: nil, backOutputRotation: manual.map { CGFloat($0) })
                view.layoutIfNeeded()
            }
            configure(angle: 90, manual: nil, configuration: .backMain, processing: .hardwareOnly)
            let containers = try ["front", "back"].map { side in
                try XCTUnwrap(view.subviews.first { $0.accessibilityIdentifier == "shotguide.multicam.preview.\(side)" })
            }
            let layers = try containers.map { try XCTUnwrap(previewLayer($0.layer)) }
            attachment = await service.attachPreviewConnections(frontLayer: layers[0], backLayer: layers[1])
            XCTAssertNotNil(attachment)
            var split = MultiCamPreviewConfiguration.backMain
            split.mode = .equalSplit
            let poses: [(CameraPhysicalOrientation, CGFloat)] = [
                (.portrait, 90), (.landscapeLeft, 0), (.portraitUpsideDown, 270), (.landscapeRight, 180)
            ]
            for processing: MultiCamProcessingMode in [.hardwareOnly, .softwareAndHardware] {
                for configuration in [MultiCamPreviewConfiguration.backMain, .frontMain, split] {
                    for manual in [nil, 90.0, 180, 270, 0] as [Double?] {
                        for (pose, angle) in poses {
                            await service.setRecordingRotationAngle(angle, physicalOrientation: pose,
                                fixedCanvasPreviewRotation: 90, frontRotationOverride: nil, backRotationOverride: manual)
                            configure(angle: angle, manual: manual, configuration: configuration, processing: processing)
                            for index in [0, 1] {
                                let driver = index == 0 ? service.frontSensorDriver : service.backSensorDriver
                                let target = try XCTUnwrap(driver.previewOrientationTargetSnapshot)
                                let paneManual = index == 0 ? nil : manual
                                let expectedPreview = sdkAngle(devices[index], logical: paneManual ?? 90)
                                let expectedCapture = sdkAngle(devices[index], logical: paneManual ?? Double(angle))
                                let connection = try XCTUnwrap(layers[index].connection)
                                XCTAssertEqual(target.previewRotationDegrees, expectedPreview, accuracy: 0.001)
                                XCTAssertEqual(target.captureRotationDegrees, expectedCapture, accuracy: 0.001)
                                XCTAssertEqual(Double(connection.videoRotationAngle), expectedPreview, accuracy: 0.001)
                                // Rectangle PiP must use the display axes too; a circle alone hides this regression.
                                if configuration.mode == .pictureInPicture,
                                   configuration.mainPane.opposite == (index == 0 ? .front : .back) {
                                    let portraitPreview = paneManual == nil || paneManual == 90 || paneManual == 270
                                    XCTAssertEqual(containers[index].frame.width / containers[index].frame.height,
                                        portraitPreview ? 9.0 / 16.0 : 16.0 / 9.0, accuracy: 0.001)
                                }
                                rows.append(["processing": processing.rawValue, "layout": configuration.mode.rawValue,
                                    "main": configuration.mainPane.rawValue, "requested_pose": pose.rawValue,
                                    "actual_pose": String(UIDevice.current.orientation.rawValue),
                                    "side": index == 0 ? "front" : "back",
                                    "manual_device_angle": paneManual.map { String($0) } ?? "auto",
                                    "preview_angle": String(target.previewRotationDegrees),
                                    "capture_angle": String(target.captureRotationDegrees)])
                            }
                        }
                    }
                }
            }
            if let attachment { await service.detachPreviewConnections(attachmentID: attachment) }
            view.disconnect()
            try await service.stop()
        } catch {
            if let attachment { await service.detachPreviewConnections(attachmentID: attachment) }
            view.disconnect()
            try? await service.stop()
            throw error
        }
        XCTAssertEqual(rows.count, 240)
        let data = try JSONSerialization.data(withJSONObject: rows, options: [.prettyPrinted, .sortedKeys])
        let attachmentResult = XCTAttachment(data: data, uniformTypeIdentifier: "public.json")
        attachmentResult.name = "MCROTA1009-preview-capture-matrix"
        attachmentResult.lifetime = .keepAlways
        add(attachmentResult)
    }

    func testMCROTA1009ActualCaptureKeepsItsRasterIndependentOfPreview() async throws {
        guard AVCaptureMultiCamSession.isMultiCamSupported,
              AVCaptureDevice.authorizationStatus(for: .video) == .authorized else {
            throw XCTSkip("Physical MultiCam support and camera permission are required")
        }
        let service = MultiCamCaptureService()
        var rows: [[String: String]] = []
        // Physical cameras run here; requested poses are a metadata matrix.
        // Physical handset turns and Photos/UI acceptance remain separate.
        let cases: [(String, CameraPhysicalOrientation, CGFloat, Double?)] = [
            ("auto-left", .landscapeLeft, 0, nil), ("auto-right", .landscapeRight, 180, nil),
            ("auto-portrait", .portrait, 90, nil), ("manual-zero", .landscapeLeft, 0, 90)
        ]
        do {
            _ = try await service.start(configuration: .default1080p30)
            for (name, pose, angle, manual) in cases {
                await service.setRecordingRotationAngle(angle, physicalOrientation: pose,
                    fixedCanvasPreviewRotation: 90, frontRotationOverride: manual, backRotationOverride: manual)
                _ = try await service.startRecording(previewFrameDelivery: false)
                try await Task.sleep(for: .milliseconds(1400))
                let take = try await service.stopRecording()
                for (side, url) in [("front", take.frontVideoURL), ("back", take.backVideoURL)] {
                    let asset = AVURLAsset(url: url)
                    let tracks = try await asset.loadTracks(withMediaType: .video)
                    let track = try XCTUnwrap(tracks.first)
                    let size = try await track.load(.naturalSize)
                    let transform = try await track.load(.preferredTransform)
                    let display = CGRect(origin: .zero, size: size).applying(transform)
                    let expectedPortrait = manual != nil || pose == .portrait
                    XCTAssertEqual(abs(display.width), expectedPortrait ? 1080 : 1920, accuracy: 1)
                    XCTAssertEqual(abs(display.height), expectedPortrait ? 1920 : 1080, accuracy: 1)
                    let fps = try await track.load(.nominalFrameRate)
                    XCTAssertEqual(fps, 30, accuracy: 1)
                    let duration = try await asset.load(.duration).seconds
                    XCTAssertGreaterThan(duration, 0.5)
                    let actualPose = await MainActor.run { UIDevice.current.orientation.rawValue }
                    rows.append(["case": name, "side": side, "display_width": String(Double(abs(display.width))),
                        "display_height": String(Double(abs(display.height))), "fps": String(fps),
                        "actual_pose": String(actualPose), "duration": String(duration)])
                    let movie = XCTAttachment(contentsOfFile: url)
                    movie.name = "MCROTA1009-\(name)-\(side).mov"
                    movie.lifetime = .keepAlways
                    add(movie)
                }
            }
            try await service.stop()
        } catch {
            _ = try? await service.stopRecording()
            try? await service.stop()
            throw error
        }
        XCTAssertEqual(rows.count, 8)
        let matrix = XCTAttachment(data: try JSONSerialization.data(withJSONObject: rows, options: [.prettyPrinted, .sortedKeys]),
            uniformTypeIdentifier: "public.json")
        matrix.name = "MCROTA1009-actual-capture-matrix"
        matrix.lifetime = .keepAlways
        add(matrix)
    }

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

#endif
