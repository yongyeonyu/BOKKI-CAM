@preconcurrency import AVFoundation
import BackgroundTasks
import VideoToolbox
import CoreImage
import CryptoKit
import CameraContracts
import CameraHardwareKit
import CameraCore
import CameraUI
import CameraMediaProcessing
import Metal
import Vision
import CameraModesKit
import CameraPreviewKit
import CoreVideo
import CameraQualityCore
import ImageIO
import LUTKit
import Photos
@preconcurrency import ReplayKit
import MultiCameraRecordingPolicy
import MultiCameraRuntime
import MultiCameraModeRuntime
import QuartzCore
import SensorEngine
import SingleCameraModeRuntime
import UniformTypeIdentifiers
import UIKit
import VideoModes
import XCTest
@testable import MultiPhotoModeRuntime
@testable import ShotGuide

final class CameraProcessingTests: XCTestCase {
    // IP11MD1010: the iPhone11 failure happened after Auto added hardware cost
    // to an otherwise accepted 4K30 pair. Exercise cold and retained graphs.
    func testIP11MD1010AutoKeeps4K30AndStartsColdAndWarmMultiCamera() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SHOTGUIDE_IP11MD_CAMERA_RUN"] == "1")
        try XCTSkipUnless(AVCaptureMultiCamSession.isMultiCamSupported)
        try XCTSkipUnless(AVCaptureDevice.authorizationStatus(for: .video) == .authorized)
        let service = MultiCamCaptureService()
        var rows: [[String: String]] = []
        do {
            var sensorIDs: [String: String]?
            for (index, preference) in [VideoConnectionStabilizationPreference.automatic, .off, .automatic].enumerated() {
                let configuration = DualCaptureVideoConfiguration(
                    resolution: CaptureVideoResolution(width: 3840, height: 2160), frameRate: 30,
                    codec: .hevc, processingMode: .hardwareOnly,
                    mainPane: index == 2 ? .front : .back)
                _ = try await service.start(configuration: configuration, stabilization: preference)
                try await Task.sleep(for: .milliseconds(150))
                XCTAssertTrue(service.session.isRunning)
                let report = await service.capabilityReport()
                XCTAssertTrue(report.isSupported, report.reason ?? "Missing supported report")
                let applied = try XCTUnwrap(report.appliedVideoConfiguration)
                XCTAssertFalse(applied.didFallback)
                XCTAssertEqual(applied.frontWidth, 3840)
                XCTAssertEqual(applied.frontHeight, 2160)
                XCTAssertEqual(applied.backWidth, 3840)
                XCTAssertEqual(applied.backHeight, 2160)
                XCTAssertEqual(try XCTUnwrap(applied.frontFrameRate), 30, accuracy: 0.1)
                XCTAssertEqual(try XCTUnwrap(applied.backFrameRate), 30, accuracy: 0.1)
                XCTAssertLessThanOrEqual(try XCTUnwrap(report.hardwareCost), 1)
                let ids = await service.currentInputDeviceIDs()
                if let sensorIDs { XCTAssertEqual(ids, sensorIDs) } else { sensorIDs = ids }
                let states = await service.stabilizationReadback()
                for side in ["front", "back"] {
                    let state = try XCTUnwrap(states[side])
                    XCTAssertEqual(state.requested, preference)
                    XCTAssertTrue(state.isApplied, "\(side): requested=\(preference), active=\(String(describing: state.activeModeRawValue))")
                    rows.append(["iteration": String(index), "side": side, "requested": preference.rawValue,
                                 "preferred": state.preferredModeRawValue.map(String.init) ?? "nil",
                                 "active": state.activeModeRawValue.map(String.init) ?? "nil",
                                 "hardware_cost": report.hardwareCost.map { String($0) } ?? "nil",
                                 "raster": "3840x2160", "fps": "30"])
                }
            }
            try await service.reset()
        } catch {
            try? await service.reset()
            throw error
        }
        let attachment = XCTAttachment(data: try JSONSerialization.data(withJSONObject: rows, options: [.prettyPrinted]),
                                       uniformTypeIdentifier: "public.json")
        attachment.name = "IP11MD1010-auto-4K30-cold-warm"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    // PHAPQ01010: one real Photo request on the lens that previously triggered automatic stacking.
    func testPHAPQ01010ActualPhotoUsesOneNativeShutterWithoutPhotosWrites() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SHOTGUIDE_PHAPQ_CAMERA_RUN"] == "1")
        try XCTSkipUnless(AVCaptureDevice.authorizationStatus(for: .video) == .authorized)
        let device = try XCTUnwrap(AVCaptureDevice.default(.builtInUltraWideCamera, for: .video, position: .back)
            ?? AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back))
        var settings = ShotGuideCaptureSettings.default
        settings.mode = .photo; settings.position = .back; settings.lensID = device.uniqueID
        settings.photoResolution = .megapixels12; settings.photoCodec = .heif
        settings.saveToPhotos = false; settings.livePhotoEnabled = false; settings.flashMode = .off
        settings.softwareApertureEnabled = true; settings.simulatedAperture = 1.4
        let service = CameraCaptureService()
        do {
            _ = try await service.start(settings: settings)
            try await Task.sleep(for: .milliseconds(400))
            let result = try await service.capturePhoto(settings: settings)
            XCTAssertEqual(result.mode, .photo)
            XCTAssertFalse(result.savedToPhotos)
            XCTAssertEqual(result.metadata["focusStackFrameCountRecommended"], "1")
            XCTAssertEqual(result.metadata["focusStackCaptureExecuted"], "false")
            XCTAssertNotNil(result.metadata["photoNativeRequestID"])
            let data = try XCTUnwrap(result.data)
            let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
            XCTAssertEqual(CGImageSourceGetCount(source), 1)
            let directory = try FileManager.default.url(for: .documentDirectory, in: .userDomainMask,
                appropriateFor: nil, create: true).appendingPathComponent("PHAPQ01010", isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let take = UUID().uuidString
            try data.write(to: directory.appendingPathComponent(take + ".heic"), options: .atomic)
            let report = result.metadata.merging(["testLens": device.deviceType.rawValue,
                "photosWrites": "0"]) { _, new in new }
            try JSONEncoder().encode(report).write(to: directory.appendingPathComponent(take + ".json"), options: .atomic)
            await service.stop()
        } catch {
            await service.stop()
            throw error
        }
    }

    // PHAPQ01010: reprocess the preserved affected photo read-only, outside Photos and the user's queue.
    func testPHAPQ01010PreservedClutteredPhotoStaysSharpWithoutSubject() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SHOTGUIDE_PHAPQ_REPROCESS_RUN"] == "1")
        let relativePath = try XCTUnwrap(ProcessInfo.processInfo.environment["SHOTGUIDE_PHAPQ_ORIGINAL_PATH"])
        let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
            appropriateFor: nil, create: false)
        let originalURL = support.appendingPathComponent(relativePath)
        let data = try Data(contentsOf: originalURL)
        let result = try CinematicBackgroundLUTRenderer.applySoftwareAperture(
            to: data, fNumber: 1.4, depthData: nil, depthIsDisparity: false,
            portraitEffectsMatte: nil, codec: .heif)
        // The real cluttered desk has no separated foreground instance on this device.
        // Its unsupported scene must retain the exact sharp bytes rather than global blur.
        XCTAssertEqual(result.maskSource, "subject_unavailable")
        XCTAssertEqual(result.data, data)
        XCTAssertEqual(try Data(contentsOf: originalURL), data)
        let before = try XCTUnwrap(CIImage(data: data, options: [.applyOrientationProperty: true]))
        let after = try XCTUnwrap(CIImage(data: result.data, options: [.applyOrientationProperty: true]))
        XCTAssertEqual(before.extent, after.extent)
        let directory = try FileManager.default.url(for: .documentDirectory, in: .userDomainMask,
            appropriateFor: nil, create: true).appendingPathComponent("PHAPQ01010", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try result.data.write(to: directory.appendingPathComponent("preserved-photo-reprocess.heic"), options: .atomic)
        let report = ["maskSource": result.maskSource, "originalSHA256": SHA256.hash(data: data).description,
            "originalPreserved": "true", "photosWrites": "0", "queueWrites": "0"]
        try JSONEncoder().encode(report).write(to: directory.appendingPathComponent("preserved-photo-reprocess.json"), options: .atomic)
    }

    // PHAPQ01010: verify the actual encoded still protects its subject and blurs only background.
    func testPHAPQ01010SoftwareApertureProtectsSubjectAndOutputDimensions() throws {
        let extent = CGRect(x: 0, y: 0, width: 640, height: 480)
        var pixels = [UInt8](repeating: 255, count: 640 * 480 * 4)
        for y in 0..<480 {
            for x in 0..<640 {
                let value: UInt8 = (x / 4 + y / 4).isMultiple(of: 2) ? 255 : 0
                for c in 0..<3 { pixels[(y * 640 + x) * 4 + c] = value }
            }
        }
        let colorSpace = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let image = CIImage(bitmapData: Data(pixels), bytesPerRow: 640 * 4,
            size: extent.size, format: .RGBA8, colorSpace: colorSpace)
        let context = CIContext(options: [.cacheIntermediates: false])
        let original = try XCTUnwrap(context.jpegRepresentation(of: image, colorSpace: colorSpace, options: [:]))
        let matte = CIImage(color: .white).cropped(to: CGRect(x: 160, y: 120, width: 320, height: 240))
            .composited(over: CIImage(color: .black).cropped(to: extent))
        let matteData = try XCTUnwrap(context.pngRepresentation(of: matte, format: .RGBA8,
            colorSpace: colorSpace, options: [:]))
        let output = try CinematicBackgroundLUTRenderer.applySoftwareAperture(
            to: original, fNumber: 1.4, depthData: nil, depthIsDisparity: false,
            portraitEffectsMatte: matteData, codec: .jpeg)
        XCTAssertEqual(output.maskSource, "portrait_effects_matte")
        let before = try XCTUnwrap(CIImage(data: original)), after = try XCTUnwrap(CIImage(data: output.data))
        XCTAssertEqual(after.extent, before.extent)
        func contrast(_ source: CIImage, _ rect: CGRect) -> Double {
            var values = [UInt8](repeating: 0, count: Int(rect.width * rect.height) * 4)
            values.withUnsafeMutableBytes {
                context.render(source, toBitmap: $0.baseAddress!, rowBytes: Int(rect.width) * 4,
                    bounds: rect, format: .RGBA8, colorSpace: colorSpace)
            }
            let reds = stride(from: 0, to: values.count, by: 4).map { Double(values[$0]) }
            let mean = reds.reduce(0, +) / Double(reds.count)
            return sqrt(reds.reduce(0) { $0 + pow($1 - mean, 2) } / Double(reds.count))
        }
        let subject = CGRect(x: 220, y: 180, width: 160, height: 120)
        let background = CGRect(x: 60, y: 60, width: 64, height: 64)
        XCTAssertGreaterThan(contrast(after, subject), contrast(before, subject) * 0.8)
        XCTAssertLessThan(contrast(after, background), contrast(before, background) * 0.65)
    }

    func testPHAPQ01010SubjectFreeSceneKeepsOriginalBytes() throws {
        let context = CIContext(options: [.cacheIntermediates: false])
        let colorSpace = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let source = CIImage(color: CIColor(red: 0.5, green: 0.5, blue: 0.5))
            .cropped(to: CGRect(x: 0, y: 0, width: 256, height: 256))
        let data = try XCTUnwrap(context.jpegRepresentation(of: source, colorSpace: colorSpace, options: [:]))
        let output = try CinematicBackgroundLUTRenderer.applySoftwareAperture(
            to: data, fNumber: 1.4, depthData: nil, depthIsDisparity: false,
            portraitEffectsMatte: nil, codec: .jpeg)
        XCTAssertEqual(output.maskSource, "subject_unavailable")
        XCTAssertEqual(output.data, data)
    }

    /// VFMT1020: lists the Video-mode resolution/frame-rate options per lens, aspect and HDR state.
    func testVFMT1020VideoOptionsPerLens() async throws {
        try XCTSkipIf(ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] != nil)
        try XCTSkipUnless(AVCaptureDevice.authorizationStatus(for: .video) == .authorized,
            "Existing camera permission required")
        let service = CameraCaptureService()
        var rows: [String] = []
        do {
            var settings = ShotGuideCaptureSettings.default
            settings.mode = .video; settings.position = .back; settings.lensID = nil
            settings.videoResolution = CaptureVideoResolution(width: 1920, height: 1080); settings.frameRate = 30
            settings.videoCodec = .hevc; settings.aspectRatio = .sixteenByNine
            settings.hdrEnabled = false; settings.horizonLockMode = .off; settings.includeAudio = false
            var started = false
            for _ in 0..<4 where !started {
                do { _ = try await service.start(settings: settings); started = true }
                catch CaptureError.cameraUnavailable { await service.reset(); try await Task.sleep(for: .seconds(3)) }
            }
            let capability = await service.currentCapability()
            rows.append("formats_total=\(capability.formats.count) lenses=\(capability.lenses.map { "\($0.localizedName)|\($0.position)|virtual=\($0.isVirtualDevice)" })")
            for position in [CameraLensPosition.back, .front] {
                for lens in capability.lenses where lens.position == position {
                    for aspect in [CameraAspectRatio.sixteenByNine, .fourByThree] {
                        for hdr in [false, true] {
                            var s = settings
                            s.position = position; s.lensID = lens.id; s.aspectRatio = aspect; s.hdrEnabled = hdr
                            let options = VideoCombinationFormatPolicy.options(settings: s, capability: capability)
                            var byResolution: [String: [Int]] = [:]
                            for o in options { byResolution["\(o.width)x\(o.height)", default: []].append(Int(o.frameRate.rounded())) }
                            let text = byResolution.keys.sorted().map { "\($0):\(Set(byResolution[$0]!).sorted())" }.joined(separator: " ")
                            rows.append("\(position) \(lens.localizedName) virtual=\(lens.isVirtualDevice) aspect=\(aspect) hdr=\(hdr) -> \(text)")
                        }
                    }
                }
            }
            await service.reset()
        } catch { await service.reset(); throw error }
        print("VFMT1020\n" + rows.joined(separator: "\n"))
        let attachment = XCTAttachment(string: rows.joined(separator: "\n"))
        attachment.name = "VFMT1020"; attachment.lifetime = .keepAlways; add(attachment)
    }

    /// UIFMT1020A: a 4:3 take from a 16:9 sensor format (4K) must come out 4:3 after the post-record crop.
    func testASPECT1020FourByThreeFromSixteenByNineFormatIsCropped() async throws {
        try XCTSkipIf(ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] != nil)
        try XCTSkipUnless(AVCaptureDevice.authorizationStatus(for: .video) == .authorized,
            "Existing camera permission required")
        let service = CameraCaptureService()
        var rows: [String] = []
        do {
            var settings = ShotGuideCaptureSettings.default
            settings.mode = .video; settings.position = .back; settings.lensID = nil
            settings.videoResolution = .uhd4K; settings.frameRate = 30; settings.videoCodec = .hevc
            settings.aspectRatio = .fourByThree; settings.videoCaptureFraming = .landscape
            settings.hdrEnabled = false; settings.horizonLockMode = .off
            settings.includeAudio = false; settings.saveToPhotos = false
            await service.setVideoRotationAngle(0, physicalOrientation: .landscapeRight,
                                                usesHorizonLevelRotation: false)
            var started = false
            for _ in 0..<4 where !started {
                do { _ = try await service.start(settings: settings); started = true }
                catch CaptureError.cameraUnavailable { await service.reset(); try await Task.sleep(for: .seconds(3)) }
            }
            XCTAssertTrue(started, "camera never became available")
            try await Task.sleep(for: .seconds(1))
            try await service.startRecording(settings: settings)
            try await Task.sleep(for: .seconds(3))
            let began = ProcessInfo.processInfo.systemUptime
            let result = try await service.stopRecording()
            let stopSeconds = ProcessInfo.processInfo.systemUptime - began
            let asset = AVURLAsset(url: try XCTUnwrap(result.fileURL))
            let tracks = try await asset.loadTracks(withMediaType: .video)
            let track = try XCTUnwrap(tracks.first)
            let size = try await track.load(.naturalSize)
            let transform = try await track.load(.preferredTransform)
            let presented = CGRect(origin: .zero, size: size).applying(transform).standardized.size
            rows.append("requested=3840x2160 aspect=4:3 presented=\(Int(presented.width))x\(Int(presented.height)) stop_seconds=\(String(format: "%.2f", stopSeconds))")
            XCTAssertEqual(presented.width / presented.height, 4.0 / 3.0, accuracy: 0.01)
            await service.reset()
        } catch { await service.reset(); throw error }
        print("ASPECT1020\n" + rows.joined(separator: "\n"))
    }

    /// VFMT1020B: raw AVFoundation view of every >=4K format with 100+ fps, per back/front device, and whether the
    /// app's color-space filter keeps it. Used to explain 4K120 that the system Camera offers but the app list lacks.
    func testVFMT1020B4K120RawFormats() throws {
        try XCTSkipIf(ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] != nil)
        let discovery = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInTripleCamera, .builtInDualWideCamera, .builtInDualCamera, .builtInWideAngleCamera,
                          .builtInUltraWideCamera, .builtInTelephotoCamera, .builtInTrueDepthCamera],
            mediaType: .video, position: .unspecified)
        var rows: [String] = []
        for device in discovery.devices {
            for format in device.formats {
                let d = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
                guard d.width >= 3840, format.videoSupportedFrameRateRanges.contains(where: { $0.maxFrameRate >= 100 }) else { continue }
                let spaces = format.supportedColorSpaces.map(\.rawValue)
                let kept = CameraCaptureColorSpacePolicy.preferred(
                    supported: format.supportedColorSpaces, hdrEnabled: false) != nil
                let fourcc = String(format: "%c%c%c%c",
                    (CMFormatDescriptionGetMediaSubType(format.formatDescription) >> 24) & 255,
                    (CMFormatDescriptionGetMediaSubType(format.formatDescription) >> 16) & 255,
                    (CMFormatDescriptionGetMediaSubType(format.formatDescription) >> 8) & 255,
                    CMFormatDescriptionGetMediaSubType(format.formatDescription) & 255)
                rows.append("\(device.localizedName) \(d.width)x\(d.height) fps=\(format.videoSupportedFrameRateRanges.map { "\($0.minFrameRate)-\($0.maxFrameRate)" }) pix=\(fourcc) hdr=\(format.isVideoHDRSupported) spaces=\(spaces) appKeeps=\(kept) multicam=\(format.isMultiCamSupported) stab=\(format.isVideoStabilizationModeSupported(.standard))")
            }
        }
        print("VFMT1020B\n" + rows.joined(separator: "\n"))
        let attachment = XCTAttachment(string: rows.joined(separator: "\n"))
        attachment.name = "VFMT1020B"; attachment.lifetime = .keepAlways; add(attachment)
    }

    /// UIFMT1020B: the best 100+ fps 4K combination the phone offers records at that rate on the lens that provides it.
    func testHFR1020FourKHighFrameRateRecordsOnTheLensThatOffersIt() async throws {
        try XCTSkipIf(ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] != nil)
        try XCTSkipUnless(AVCaptureDevice.authorizationStatus(for: .video) == .authorized,
            "Existing camera permission required")
        let service = CameraCaptureService()
        do {
            var settings = ShotGuideCaptureSettings.default
            settings.mode = .video; settings.position = .back; settings.lensID = nil
            settings.videoResolution = CaptureVideoResolution(width: 1920, height: 1080); settings.frameRate = 30
            settings.videoCodec = .hevc; settings.aspectRatio = .sixteenByNine
            settings.hdrEnabled = false; settings.horizonLockMode = .off
            settings.includeAudio = false; settings.saveToPhotos = false
            var started = false
            for _ in 0..<4 where !started {
                do { _ = try await service.start(settings: settings); started = true }
                catch CaptureError.cameraUnavailable { await service.reset(); try await Task.sleep(for: .seconds(3)) }
            }
            XCTAssertTrue(started, "camera never became available")
            let capability = await service.currentCapability()
            let union = VideoCombinationFormatPolicy.unionOptions(settings: settings, capability: capability)
            guard let best = union.filter({ $0.resolution == .uhd4K }).max(by: { $0.frameRate < $1.frameRate }),
                  best.frameRate >= 100 else {
                throw XCTSkip("This device offers no 4K 100+ fps combination")
            }
            let lens = try XCTUnwrap(VideoCombinationFormatPolicy.lensSupporting(
                resolution: .uhd4K, frameRate: best.frameRate, settings: settings, capability: capability))
            settings.lensID = lens.id; settings.zoomFactor = lens.minimumZoomFactor
            settings.videoResolution = .uhd4K; settings.frameRate = best.frameRate
            _ = try await service.reconfigure(settings: settings)
            try await service.startRecording(settings: settings)
            try await Task.sleep(for: .seconds(3))
            let result = try await service.stopRecording(deferPostProcessing: true)
            let asset = AVURLAsset(url: try XCTUnwrap(result.fileURL))
            let tracks = try await asset.loadTracks(withMediaType: .video)
            let track = try XCTUnwrap(tracks.first)
            let size = try await track.load(.naturalSize)
            let fps = try await track.load(.nominalFrameRate)
            print("HFR1020 lens=\(lens.localizedName) requested=4K@\(best.frameRate) saved=\(Int(size.width))x\(Int(size.height))@\(fps)")
            XCTAssertEqual(Int(max(size.width, size.height)), 3840)
            XCTAssertEqual(Int(min(size.width, size.height)), 2160)
            XCTAssertEqual(Double(fps), best.frameRate, accuracy: 2)
            await service.reset()
        } catch { await service.reset(); throw error }
    }

    /// UIFMT1020B: the best 100+ fps 4K combination the phone offers records at that rate on the lens that provides it.
    func testHFR1020LongFourKHighFrameRateTakeKeepsUpWithTheWriter() async throws {
        try XCTSkipIf(ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] != nil)
        try XCTSkipUnless(AVCaptureDevice.authorizationStatus(for: .video) == .authorized,
            "Existing camera permission required")
        let service = CameraCaptureService()
        do {
            var settings = ShotGuideCaptureSettings.default
            settings.mode = .video; settings.position = .back; settings.lensID = nil
            settings.videoResolution = CaptureVideoResolution(width: 1920, height: 1080); settings.frameRate = 30
            settings.videoCodec = .hevc; settings.aspectRatio = .sixteenByNine
            settings.hdrEnabled = false; settings.horizonLockMode = .off
            settings.includeAudio = false; settings.saveToPhotos = false
            var started = false
            for _ in 0..<4 where !started {
                do { _ = try await service.start(settings: settings); started = true }
                catch CaptureError.cameraUnavailable { await service.reset(); try await Task.sleep(for: .seconds(3)) }
            }
            XCTAssertTrue(started, "camera never became available")
            let capability = await service.currentCapability()
            let union = VideoCombinationFormatPolicy.unionOptions(settings: settings, capability: capability)
            guard let best = union.filter({ $0.resolution == .uhd4K }).max(by: { $0.frameRate < $1.frameRate }),
                  best.frameRate >= 100 else {
                throw XCTSkip("This device offers no 4K 100+ fps combination")
            }
            let lens = try XCTUnwrap(VideoCombinationFormatPolicy.lensSupporting(
                resolution: .uhd4K, frameRate: best.frameRate, settings: settings, capability: capability))
            settings.lensID = lens.id; settings.zoomFactor = lens.minimumZoomFactor
            settings.videoResolution = .uhd4K; settings.frameRate = best.frameRate
            _ = try await service.reconfigure(settings: settings)
            try await service.startRecording(settings: settings)
            try await Task.sleep(for: .seconds(20))
            let result = try await service.stopRecording(deferPostProcessing: true)
            let asset = AVURLAsset(url: try XCTUnwrap(result.fileURL))
            let tracks = try await asset.loadTracks(withMediaType: .video)
            let track = try XCTUnwrap(tracks.first)
            let size = try await track.load(.naturalSize)
            let fps = try await track.load(.nominalFrameRate)
            print("HFR1020LONG lens=\(lens.localizedName) requested=4K@\(best.frameRate) saved=\(Int(size.width))x\(Int(size.height))@\(fps)")
            XCTAssertEqual(Int(max(size.width, size.height)), 3840)
            XCTAssertEqual(Int(min(size.width, size.height)), 2160)
            XCTAssertEqual(Double(fps), best.frameRate, accuracy: 2)
            let seconds = try await asset.load(.duration).seconds
            print("HFR1020LONG duration=\(seconds)")
            XCTAssertGreaterThan(seconds, 18)
            await service.reset()
        } catch { await service.reset(); throw error }
    }

    /// UIFMT1020B: same long take with a live preview consumer attached (the real app's condition).
    func testHFR1020LongFourKTakeWithLivePreviewKeepsUpWithTheWriter() async throws {
        try XCTSkipIf(ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] != nil)
        try XCTSkipUnless(AVCaptureDevice.authorizationStatus(for: .video) == .authorized,
            "Existing camera permission required")
        let service = CameraCaptureService()
        do {
            var settings = ShotGuideCaptureSettings.default
            settings.mode = .video; settings.position = .back; settings.lensID = nil
            settings.videoResolution = CaptureVideoResolution(width: 1920, height: 1080); settings.frameRate = 30
            settings.videoCodec = .hevc; settings.aspectRatio = .sixteenByNine
            settings.hdrEnabled = false; settings.horizonLockMode = .off
            settings.includeAudio = false; settings.saveToPhotos = false
            var started = false
            for _ in 0..<4 where !started {
                do { _ = try await service.start(settings: settings); started = true }
                catch CaptureError.cameraUnavailable { await service.reset(); try await Task.sleep(for: .seconds(3)) }
            }
            XCTAssertTrue(started, "camera never became available")
            let capability = await service.currentCapability()
            let union = VideoCombinationFormatPolicy.unionOptions(settings: settings, capability: capability)
            guard let best = union.filter({ $0.resolution == .uhd4K }).max(by: { $0.frameRate < $1.frameRate }),
                  best.frameRate >= 100 else {
                throw XCTSkip("This device offers no 4K 100+ fps combination")
            }
            let lens = try XCTUnwrap(VideoCombinationFormatPolicy.lensSupporting(
                resolution: .uhd4K, frameRate: best.frameRate, settings: settings, capability: capability))
            settings.lensID = lens.id; settings.zoomFactor = lens.minimumZoomFactor
            settings.videoResolution = .uhd4K; settings.frameRate = best.frameRate
            // The app always shows a live preview while recording: attach a preview consumer like the UI does.
            let driver = CameraSensorDriver(bufferLimit: 2, diagnosticLabel: "HFR1020")
            _ = try await service.reconfigure(settings: settings, videoFrameSink: driver, generation: .init(rawValue: 1))
            try await service.startRecording(settings: settings)
            try await Task.sleep(for: .seconds(20))
            let result = try await service.stopRecording(deferPostProcessing: true)
            let asset = AVURLAsset(url: try XCTUnwrap(result.fileURL))
            let tracks = try await asset.loadTracks(withMediaType: .video)
            let track = try XCTUnwrap(tracks.first)
            let size = try await track.load(.naturalSize)
            let fps = try await track.load(.nominalFrameRate)
            print("HFR1020PREVIEW lens=\(lens.localizedName) requested=4K@\(best.frameRate) saved=\(Int(size.width))x\(Int(size.height))@\(fps)")
            XCTAssertEqual(Int(max(size.width, size.height)), 3840)
            XCTAssertEqual(Int(min(size.width, size.height)), 2160)
            XCTAssertEqual(Double(fps), best.frameRate, accuracy: 2)
            let seconds = try await asset.load(.duration).seconds
            print("HFR1020PREVIEW frames=\(driver.currentFrameSnapshot()?.sequence ?? 0) duration=\(seconds)")
            XCTAssertGreaterThan(seconds, 18)
            await service.reset()
        } catch { await service.reset(); throw error }
    }

    /// MCSENS1020: which physical/virtual sensors the multi-camera feature can use and what each offers.
    func testMCSENS1020MultiCamSensorsAndFormats() async throws {
        try XCTSkipIf(ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] != nil)
        try XCTSkipUnless(AVCaptureMultiCamSession.isMultiCamSupported, "MultiCam not supported")
        var rows: [String] = []
        let discovery = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInTripleCamera, .builtInDualWideCamera, .builtInDualCamera, .builtInWideAngleCamera,
                          .builtInUltraWideCamera, .builtInTelephotoCamera, .builtInTrueDepthCamera],
            mediaType: .video, position: .unspecified)
        for device in discovery.devices {
            var byDims: [String: Set<Int>] = [:]
            for format in device.formats where format.isMultiCamSupported {
                let d = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
                let key = "\(d.width)x\(d.height)"
                for r in format.videoSupportedFrameRateRanges { byDims[key, default: []].insert(Int(r.maxFrameRate.rounded())) }
            }
            let text = byDims.keys.sorted().map { "\($0)@\(byDims[$0]!.sorted())" }.joined(separator: " ")
            rows.append("device \(device.localizedName) \(device.position == .front ? "front" : "back") virtual=\(device.isVirtualDevice) multicamFormats: \(text.isEmpty ? "none" : text)")
        }
        for set in discovery.supportedMultiCamDeviceSets {
            rows.append("supportedSet: " + set.map(\.localizedName).sorted().joined(separator: " + "))
        }
        let service = MultiCamCaptureService()
        let backIDs = await service.supportedBackCameraIDs()
        let names = Dictionary(uniqueKeysWithValues: discovery.devices.map { ($0.uniqueID, $0.localizedName) })
        rows.append("supportedBackCameraIDs: " + backIDs.map { names[$0] ?? $0 }.joined(separator: ", "))
        let snapshot = await service.supportedVideoOptionsSnapshot()
        func list(_ o: [DualCaptureVideoOption]) -> String {
            var m: [String: Set<Int>] = [:]
            for x in o { m["\(x.width)x\(x.height)", default: []].insert(Int(x.frameRate.rounded())) }
            return m.keys.sorted().map { "\($0)@\(m[$0]!.sorted())" }.joined(separator: " ")
        }
        rows.append("app common: " + list(snapshot.common))
        rows.append("app front: " + list(snapshot.front))
        rows.append("app back: " + list(snapshot.back))
        print("MCSENS1020\n" + rows.joined(separator: "\n"))
        let attachment = XCTAttachment(string: rows.joined(separator: "\n"))
        attachment.name = "MCSENS1020"; attachment.lifetime = .keepAlways; add(attachment)
    }

    /// SENCAT1020: after the app has discovered its cameras the sensor catalog exists, belongs to this device
    /// model and iOS build, and lists real single-lens sensors only.
    func testSENCAT1020CatalogIsSurveyedForThisDeviceAndHasOnlyRealSensors() async throws {
        try XCTSkipIf(ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] != nil)
        try XCTSkipUnless(AVCaptureDevice.authorizationStatus(for: .video) == .authorized,
            "Existing camera permission required")
        let service = CameraCaptureService()
        var settings = ShotGuideCaptureSettings.default
        settings.mode = .video; settings.includeAudio = false; settings.saveToPhotos = false
        var started = false
        for _ in 0..<4 where !started {
            do { _ = try await service.start(settings: settings); started = true }
            catch CaptureError.cameraUnavailable { await service.reset(); try await Task.sleep(for: .seconds(3)) }
        }
        XCTAssertTrue(started, "camera never became available")
        let capability = await service.currentCapability()
        await service.reset()
        // An isolated store: the app's own catalog (same container) must not decide this test.
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("SENSORCAT-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = SensorCatalogStore(directory: directory)
        store.surveyIfNeeded(capability)
        let catalog = try XCTUnwrap(store.current)
        XCTAssertTrue(catalog.isCurrent(deviceModel: SensorCatalogStore.currentDeviceModel(),
                                         osVersion: ProcessInfo.processInfo.operatingSystemVersionString))
        XCTAssertFalse(catalog.sensors.isEmpty)
        let virtualIDs = Set(capability.lenses.filter(\.isVirtualDevice).map(\.id))
        XCTAssertTrue(catalog.sensors.allSatisfy { !virtualIDs.contains($0.id) })
        XCTAssertTrue(catalog.formats.allSatisfy { f in catalog.sensors.contains { $0.id == f.sensorID } })
        print("SENCAT1020 model=\(catalog.deviceModel) os=\(catalog.osVersion) sensors=\(catalog.sensors.map(\.name)) formats=\(catalog.formats.count)")
    }

    /// RESTART1020: service-level stop -> next-take-ready timing on a real camera (no UI automation).
    /// Measures stopRecording() and the following startRecording() for 1080p and 4K Video takes.
    func testRESTART1020StopToNextTakeAcceptedTiming() async throws {
        try XCTSkipIf(ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] != nil)
        try XCTSkipUnless(AVCaptureDevice.authorizationStatus(for: .video) == .authorized,
            "Existing camera permission required")
        var rows: [String] = []
        for resolution in [CaptureVideoResolution(width: 1920, height: 1080), .uhd4K] {
            let service = CameraCaptureService()
            do {
                var settings = ShotGuideCaptureSettings.default
                settings.mode = .video; settings.position = .back; settings.lensID = nil
                settings.videoResolution = resolution; settings.frameRate = 30; settings.videoCodec = .hevc
                settings.aspectRatio = .sixteenByNine; settings.videoCaptureFraming = .landscape
                settings.hdrEnabled = false; settings.horizonLockMode = .off
                settings.includeAudio = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
                settings.saveToPhotos = false
                await service.setVideoRotationAngle(0, physicalOrientation: .landscapeRight,
                                                    usesHorizonLevelRotation: false)
                var started = false
                for _ in 0..<4 where !started {
                    do { _ = try await service.start(settings: settings); started = true }
                    catch CaptureError.cameraUnavailable { await service.reset(); try await Task.sleep(for: .seconds(3)) }
                }
                XCTAssertTrue(started, "camera never became available")
                try await Task.sleep(for: .seconds(1))
                for take in 0..<3 {
                    try await service.startRecording(settings: settings)
                    try await Task.sleep(for: .seconds(10))
                    let stopBegan = ProcessInfo.processInfo.systemUptime
                    _ = try await service.stopRecording(deferPostProcessing: true)
                    let stopMs = (ProcessInfo.processInfo.systemUptime - stopBegan) * 1_000
                    let restartBegan = ProcessInfo.processInfo.systemUptime
                    try await service.startRecording(settings: settings)
                    let restartMs = (ProcessInfo.processInfo.systemUptime - restartBegan) * 1_000
                    XCTAssertLessThan(stopMs, 5_000, "Stopping a take must not take 5 s or more")
                    XCTAssertLessThan(restartMs, 2_000, "The next take must be accepted within 2 s")
                    rows.append(String(format: "%dx%d take=%d stop_ms=%.0f next_start_accepted_ms=%.0f",
                        resolution.width, resolution.height, take, stopMs, restartMs))
                    _ = try await service.stopRecording(deferPostProcessing: true)
                }
                await service.reset()
            } catch {
                await service.reset()
                throw error
            }
        }
        let attachment = XCTAttachment(string: rows.joined(separator: "\n"))
        attachment.name = "RESTART1020"; attachment.lifetime = .keepAlways
        add(attachment)
        print("RESTART1020\n" + rows.joined(separator: "\n"))
    }

    /// MICRES1020: Mic Auto/All must never change the recorded video resolution. Real device only;
    /// skipped without existing camera and microphone permission for the test host.
    func testMICRES1020MicrophoneModeKeepsVideoResolution() async throws {
        try XCTSkipIf(ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] != nil)
        try XCTSkipUnless(AVCaptureDevice.authorizationStatus(for: .video) == .authorized
            && AVCaptureDevice.authorizationStatus(for: .audio) == .authorized,
            "Existing camera/microphone permission required")
        var rows: [String] = []
        var stereoSupported = false
        if let mic = AVCaptureDevice.default(for: .audio), let input = try? AVCaptureDeviceInput(device: mic) {
            stereoSupported = input.isMultichannelAudioModeSupported(.stereo)
            rows.append("device_input stereo_supported=\(input.isMultichannelAudioModeSupported(.stereo)) wind_noise_supported=\(input.isWindNoiseRemovalSupported)")
        }
        for resolution in [CaptureVideoResolution(width: 1920, height: 1080), .uhd4K] {
            for mode in [CaptureMicrophoneMode.auto, .all] {
                let service = CameraCaptureService()
                do {
                    var settings = ShotGuideCaptureSettings.default
                    settings.mode = .video; settings.position = .back; settings.lensID = nil
                    settings.videoResolution = resolution; settings.frameRate = 30; settings.videoCodec = .hevc
                    settings.aspectRatio = .sixteenByNine; settings.videoCaptureFraming = .landscape
                    settings.hdrEnabled = false; settings.horizonLockMode = .off
                    settings.includeAudio = true; settings.saveToPhotos = false
                    settings.microphoneMode = mode
                    await service.setVideoRotationAngle(0, physicalOrientation: .landscapeRight,
                                                        usesHorizonLevelRotation: false)
                    // The hosting app's own launch-time camera session can still hold the camera.
                    var started = false
                    for _ in 0..<4 where !started {
                        do { _ = try await service.start(settings: settings); started = true }
                        catch CaptureError.cameraUnavailable { await service.reset(); try await Task.sleep(for: .seconds(3)) }
                    }
                    XCTAssertTrue(started, "camera never became available")
                    try await Task.sleep(for: .seconds(1))
                    do {
                        let audioSession = AVAudioSession.sharedInstance()
                        let source = audioSession.currentRoute.inputs.first?.selectedDataSource
                        let connectionChannels = service.previewSessionIdentity.outputs.compactMap {
                            $0.connection(with: .audio)?.audioChannels.count
                        }
                        rows.append("pre_record mic=\(mode) session_input_channels=\(audioSession.inputNumberOfChannels) source=\(source?.dataSourceName ?? "nil") pattern=\(source?.selectedPolarPattern?.rawValue ?? "nil") supported=\((source?.supportedPolarPatterns ?? []).map(\.rawValue)) connection_channels=\(connectionChannels)")
                    }
                    try await service.startRecording(settings: settings)
                    try await Task.sleep(for: .seconds(3))
                    let result = try await service.stopRecording(deferPostProcessing: true)
                    let asset = AVURLAsset(url: try XCTUnwrap(result.fileURL))
                    let videoTracks = try await asset.loadTracks(withMediaType: .video)
                    let video = try XCTUnwrap(videoTracks.first)
                    let size = try await video.load(.naturalSize)
                    let audio = try await asset.loadTracks(withMediaType: .audio)
                    var channels = 0
                    if let audioTrack = audio.first {
                        let formats = try await audioTrack.load(.formatDescriptions)
                        if let format = formats.first,
                           let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(format) {
                            channels = Int(asbd.pointee.mChannelsPerFrame)
                        }
                    }
                    XCTAssertEqual(Int(size.width), resolution.width, "mic \(mode) changed the video width")
                    XCTAssertEqual(Int(size.height), resolution.height, "mic \(mode) changed the video height")
                    XCTAssertFalse(audio.isEmpty, "mic \(mode) recorded no audio")
                    // MICROUTE1026C: Auto follows the priority ladder, and with no
                    // aux or AirPods connected the built-in pair IS the enhanced
                    // combination the route spec defines (front + rear). So Auto
                    // records stereo whenever the array supports it. The old
                    // "Auto stays on the directional mono source" contract
                    // belonged to the Auto/All toggle; `all` is no longer in the
                    // menu, so a mono-only Auto would make the enhanced
                    // combination unreachable.
                    XCTAssertEqual(
                        channels, stereoSupported ? 2 : 1,
                        "mic \(mode) channel count (stereo supported: \(stereoSupported))"
                    )
                    rows.append("\(resolution.width)x\(resolution.height) mic=\(mode) video=\(Int(size.width))x\(Int(size.height)) audio_tracks=\(audio.count) channels=\(channels)")
                    await service.reset()
                } catch {
                    await service.reset()
                    throw error
                }
            }
        }
        CameraDiagnostics.shared.flush()
        if let log = try? String(contentsOf: CameraDiagnostics.shared.logURL, encoding: .utf8) {
            for line in log.split(separator: "\n") where line.contains("microphone_mode_applied") {
                rows.append("diag " + String(line.suffix(260)))
            }
        }
        let attachment = XCTAttachment(string: rows.joined(separator: "\n"))
        attachment.name = "MICRES1020"; attachment.lifetime = .keepAlways
        add(attachment)
        print("MICRES1020\n" + rows.joined(separator: "\n"))
    }

    // OMNASP1009: actual camera/microphone capture without the UI automation authentication gate.
    func testOMNASP1009ActualOmniOnAndOffSavePortraitFourByThreeAtSupportedResolutions() async throws {
        let args = ProcessInfo.processInfo.arguments
        try XCTSkipUnless(args.contains("-ShotGuideUITestPerformanceManualStart")
            && args.contains("-ShotGuideUITestNoPreferencePersistence"))
        try XCTSkipIf(ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] != nil)
        try XCTSkipUnless(AVCaptureDevice.authorizationStatus(for: .video) == .authorized
            && AVCaptureDevice.authorizationStatus(for: .audio) == .authorized,
            "Existing camera/microphone permission required")
        let device = try XCTUnwrap(AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back))
        var rows: [[String: String]] = []
        for resolution in [CaptureVideoResolution(width: 1920, height: 1080), .uhd4K] {
            let supports = device.formats.contains {
                let size = CMVideoFormatDescriptionGetDimensions($0.formatDescription)
                return size.width == resolution.width && size.height == resolution.height
                    && $0.isMultiCamSupported && $0.videoSupportedFrameRateRanges.contains { $0.maxFrameRate >= 30 }
            }
            guard supports else {
                rows.append(["requested": "\(resolution.width)x\(resolution.height)", "state": "SDK_UNSUPPORTED_MULTICAM"])
                continue
            }
            for enabled in [false] {
                let service = CameraCaptureService()
                do {
                    var settings = ShotGuideCaptureSettings.default
                    settings.mode = .video; settings.position = .back; settings.lensID = device.uniqueID
                    settings.videoResolution = resolution; settings.frameRate = 30; settings.videoCodec = .hevc
                    settings.aspectRatio = .fourByThree; settings.videoCaptureFraming = .automatic
                    settings.hdrEnabled = false; settings.horizonLockMode = .off
                    settings.includeAudio = true
                    settings.saveToPhotos = false
                    await service.setVideoRotationAngle(90, physicalOrientation: .portrait, usesHorizonLevelRotation: false)
                    let applied = try await service.start(settings: settings)
                    try await Task.sleep(for: .seconds(1))
                    try await service.startRecording(settings: settings)
                    try await Task.sleep(for: .seconds(3))
                    let result = try await service.stopRecording()
                    XCTAssertFalse(result.savedToPhotos)
                    let url = try XCTUnwrap(result.fileURL), asset = AVURLAsset(url: try XCTUnwrap(result.fileURL))
                    let tracks = try await asset.loadTracks(withMediaType: .video)
                    let track = try XCTUnwrap(tracks.first)
                    let size = try await track.load(.naturalSize), transform = try await track.load(.preferredTransform)
                    let presented = CGRect(origin: .zero, size: size).applying(transform).standardized.size
                    let fps = try await track.load(.nominalFrameRate)
                    let audio = try await asset.loadTracks(withMediaType: .audio)
                    XCTAssertGreaterThan(presented.height, presented.width)
                    XCTAssertEqual(presented.width / presented.height, 0.75, accuracy: 0.002)
                    XCTAssertEqual(fps, 30, accuracy: 0.5)
                    XCTAssertFalse(audio.isEmpty); XCTAssertEqual(result.metadata["recordingVideoDecode"], "true")
                    var row = ["requested": "\(resolution.width)x\(resolution.height)", "omni": String(enabled),
                        "state": "PASS", "presented": "\(Int(presented.width))x\(Int(presented.height))",
                        "encoded": "\(Int(size.width))x\(Int(size.height))", "fps": String(fps),
                        "audio_track_count": String(audio.count), "saved_to_photos": "false",
                        "orientation": "portrait_capture_angle_90_API"]
                    row["active_resolution"] = applied.activeVideoResolution.map { "\($0.width)x\($0.height)" } ?? "unknown"
                    row["audio_route_count"] = result.metadata["audioRouteCount"] ?? "system"
                    rows.append(row)
                    let clip = XCTAttachment(contentsOfFile: url)
                    clip.name = "OMNASP1009-actual-\(resolution.width)-omni-\(enabled)"
                    clip.lifetime = .keepAlways; add(clip)
                    await service.stop()
                } catch { await service.stop(); throw error }
            }
        }
        // Omni (Enhanced Microphone) was removed; the row list only carries the standard take now.
        XCTAssertTrue(rows.contains { $0["state"] == "PASS" }, "Must record an actual supported take")
        let attachment = XCTAttachment(string: String(decoding: try JSONSerialization.data(withJSONObject: rows,
            options: [.prettyPrinted, .sortedKeys]), as: UTF8.self))
        attachment.name = "OMNASP1009-actual-camera-microphone-readback"; attachment.lifetime = .keepAlways; add(attachment)
    }

    // ALLVAL1007: opt-in actual capture / movie readback, without writing Photos or preferences.
    func testALLVAL1007SelectedSixtyFPSReachesCaptureAndSavedMovie() async throws {
        let args = ProcessInfo.processInfo.arguments
        try XCTSkipUnless(args.contains("-ShotGuideUITestPerformanceManualStart")
            && args.contains("-ShotGuideUITestNoPreferencePersistence"))
        try XCTSkipIf(ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] != nil)
        try XCTSkipUnless(AVCaptureDevice.authorizationStatus(for: .video) == .authorized)
        let device = try XCTUnwrap(AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back))
        let supportsCine60 = device.formats.contains {
            let d = CMVideoFormatDescriptionGetDimensions($0.formatDescription)
            return d.width == 3840 && d.height == 2160 && $0.isCinematicVideoCaptureSupported
                && ($0.videoFrameRateRangeForCinematicVideo?.maxFrameRate ?? 0) >= 60
        }
        var rows: [[String: String]] = []
        for mode in [CameraMode.video, .creator, .cinematic] {
            if mode == .cinematic && !supportsCine60 {
                rows.append(["mode": mode.rawValue, "state": "SDK_UNSUPPORTED_4K60"])
                continue
            }
            let service = CameraCaptureService()
            do {
                var settings = ShotGuideCaptureSettings.default
                settings.mode = mode
                settings.creatorSingleSensor = true
                settings.position = .back
                settings.lensID = device.uniqueID
                settings.videoResolution = .uhd4K
                settings.frameRate = 60
                settings.videoCodec = .hevc
                settings.aspectRatio = .sixteenByNine
                settings.videoCaptureFraming = .landscape
                settings.hdrEnabled = false
                settings.horizonLockMode = .off
                settings.includeAudio = false
                settings.saveToPhotos = false
                await service.setVideoRotationAngle(0, physicalOrientation: .landscapeRight, usesHorizonLevelRotation: false)
                let applied = try await service.start(settings: settings)
                let previewFPS = try XCTUnwrap(applied.activeVideoFrameRate)
                XCTAssertEqual(previewFPS, 60, accuracy: 0.1, mode.rawValue + " preview")
                let active = await service.currentCaptureSettings()
                XCTAssertEqual(active.frameRate, 60, accuracy: 0.1, "Selection must not be reconciled to30")
                try await service.startRecording(settings: settings)
                try await Task.sleep(for: .seconds(2))
                let readback = await service.stabilizationProbeReadback()
                // The probe readback exists only on a host launched with `-ShotGuideUITestPerformance
                // -ShotGuideUITestPerformanceStabilization`; the saved movie's rate is checked below either way.
                if let deviceFPS = Double(readback["device_fps"] ?? "") { XCTAssertEqual(deviceFPS, 60, accuracy: 0.1) }
                let result = try await service.stopRecording(deferPostProcessing: true)
                XCTAssertFalse(result.savedToPhotos)
                let url = try XCTUnwrap(result.fileURL)
                let asset = AVURLAsset(url: url)
                let tracks = try await asset.loadTracks(withMediaType: .video)
                let track = try XCTUnwrap(tracks.first)
                let fps = try await track.load(.nominalFrameRate)
                let size = try await track.load(.naturalSize)
                XCTAssertEqual(fps, 60, accuracy: 0.5, mode.rawValue + " movie")
                XCTAssertEqual(size.width, 3840)
                XCTAssertEqual(size.height, 2160)
                rows.append(["mode": mode.rawValue, "state": "PASS", "preview_fps": String(previewFPS),
                    "recording_fps": readback["device_fps"] ?? "", "movie_fps": String(fps), "raster": "3840x2160"])
                let attachment = XCTAttachment(contentsOfFile: url)
                attachment.name = "ALLVAL1007-" + mode.rawValue + "-4K60-local"
                attachment.lifetime = .keepAlways
                add(attachment)
                await service.stop()
            } catch { await service.stop(); throw error }
        }
        let attachment = XCTAttachment(string: String(data: try JSONSerialization.data(withJSONObject: rows, options: [.prettyPrinted]), encoding: .utf8)!)
        attachment.name = "ALLVAL1007-FPS-native-readback"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testALLVAL1007MacroSDKToggleRestoresFullFocusAndPreservesOtherFallback() throws {
        let args = ProcessInfo.processInfo.arguments
        try XCTSkipUnless(args.contains("-ShotGuideUITestPerformanceManualStart")
            && args.contains("-ShotGuideUITestNoPreferencePersistence"))
        try XCTSkipIf(ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] != nil)
        let devices = AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInUltraWideCamera, .builtInDualWideCamera, .builtInTripleCamera],
            mediaType: .video, position: .back).devices
        var rows: [[String: String]] = []
        for device in devices where CameraMacroFocusControl.supportsControl(for: device) {
            try device.lockForConfiguration()
            let range = device.autoFocusRangeRestriction
            let mode = device.focusMode
            let behavior = device.primaryConstituentDeviceSwitchingBehavior
            let conditions = device.primaryConstituentDeviceRestrictedSwitchingBehaviorConditions
            let fallback = device.fallbackPrimaryConstituentDevices
            defer {
                if device.isVirtualDevice, behavior != .unsupported {
                    device.fallbackPrimaryConstituentDevices = fallback
                    device.setPrimaryConstituentDeviceSwitchingBehavior(behavior, restrictedSwitchingBehaviorConditions: conditions)
                }
                if device.isAutoFocusRangeRestrictionSupported { device.autoFocusRangeRestriction = range }
                device.focusMode = mode
                device.unlockForConfiguration()
            }
            CameraMacroFocusControl.applyToLockedDevice(device)
            if device.isAutoFocusRangeRestrictionSupported { XCTAssertEqual(device.autoFocusRangeRestriction, .none) }
            CameraMacroFocusControl.applyToLockedDevice(device, enabled: false)
            if device.deviceType == .builtInUltraWideCamera { XCTAssertEqual(device.autoFocusRangeRestriction, .far) }
            if device.isVirtualDevice {
                XCTAssertFalse(device.fallbackPrimaryConstituentDevices.contains { $0.deviceType == .builtInUltraWideCamera })
                XCTAssertEqual(Set(device.fallbackPrimaryConstituentDevices.map(\.uniqueID)),
                    Set(device.supportedFallbackPrimaryConstituentDevices.filter { $0.deviceType != .builtInUltraWideCamera }.map(\.uniqueID)))
            }
            CameraMacroFocusControl.applyToLockedDevice(device)
            if device.isAutoFocusRangeRestrictionSupported { XCTAssertEqual(device.autoFocusRangeRestriction, .none) }
            if device.isVirtualDevice { XCTAssertEqual(Set(device.fallbackPrimaryConstituentDevices.map(\.uniqueID)), Set(device.supportedFallbackPrimaryConstituentDevices.map(\.uniqueID))) }
            rows.append(["device_type": device.deviceType.rawValue, "state": "PASS", "on_range": "none", "off_range": device.isVirtualDevice ? "none" : "far"])
        }
        let attachment = XCTAttachment(string: String(data: try JSONSerialization.data(withJSONObject: rows, options: [.prettyPrinted]), encoding: .utf8)!)
        attachment.name = "ALLVAL1007-macro-native-readback"
        attachment.lifetime = .keepAlways
        add(attachment)
        try XCTSkipUnless(!rows.isEmpty, "No controllable autofocusing macro sensor on this device")
    }

    func testCRTSAV1005AspectCropPreservesCodecHDRAndUprightFraming() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("CRTSAV1005-crop-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        var rows: [[String: String]] = []
        for (index, plan) in [(AVVideoCodecType.h264, false), (.hevc, false), (.hevc, true)].enumerated() {
            let source = directory.appendingPathComponent("crop-\(index).mov")
            let buffer: CVPixelBuffer
            if plan.1 {
                var tenBit: CVPixelBuffer?
                XCTAssertEqual(CVPixelBufferCreate(kCFAllocatorDefault, 640, 360,
                    kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange,
                    [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &tenBit), kCVReturnSuccess)
                buffer = try XCTUnwrap(tenBit)
                CVBufferSetAttachment(buffer, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_2020, .shouldPropagate)
                CVBufferSetAttachment(buffer, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_2100_HLG, .shouldPropagate)
                CVBufferSetAttachment(buffer, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_2020, .shouldPropagate)
            } else {
                buffer = try makePixelBuffer(width: 640, height: 360)
            }
            let colorSpace = try XCTUnwrap(CGColorSpace(name: plan.1 ? CGColorSpace.itur_2100_HLG : CGColorSpace.sRGB))
            CIContext().render(CIImage(color: CIColor(red: 0.3, green: 0.6, blue: 0.2))
                .cropped(to: CGRect(x: 0, y: 0, width: 640, height: 360)), to: buffer,
                bounds: CGRect(x: 0, y: 0, width: 640, height: 360), colorSpace: colorSpace)
            let rotation = plan.1 ? CGAffineTransform(rotationAngle: .pi / 2) : .identity
            try makeVideo(at: source, width: 640, height: 360, transform: rotation,
                          pixelBuffer: buffer, frameCount: 30, codec: plan.0, hdr: plan.1)
            let original = AVURLAsset(url: source)
            let originalTracks = try await original.loadTracks(withMediaType: .video)
            let originalTrack = try XCTUnwrap(originalTracks.first)
            let originalFormats = try await originalTrack.load(.formatDescriptions)
            let originalFormat = try XCTUnwrap(originalFormats.first)
            let codec = CMFormatDescriptionGetMediaSubType(originalFormat)
            let transfer = CMFormatDescriptionGetExtension(originalFormat,
                extensionKey: kCMFormatDescriptionExtension_TransferFunction) as? String
            if plan.1 { XCTAssertEqual(transfer, AVVideoTransferFunction_ITU_R_2100_HLG) }
            let url = try await CameraCaptureService.applyVideoAspectCropIfNeeded(at: source, aspect: .fourByThree)
            let output = AVURLAsset(url: url)
            let outputTracks = try await output.loadTracks(withMediaType: .video)
            let outputTrack = try XCTUnwrap(outputTracks.first)
            let outputFormats = try await outputTrack.load(.formatDescriptions)
            let outputFormat = try XCTUnwrap(outputFormats.first)
            XCTAssertEqual(CMFormatDescriptionGetMediaSubType(outputFormat), codec)
            let size = try await outputTrack.load(.naturalSize)
            XCTAssertEqual(size.width, plan.1 ? 360 : 480)
            XCTAssertEqual(size.height, plan.1 ? 480 : 360)
            let fps = try await outputTrack.load(.nominalFrameRate)
            XCTAssertEqual(fps, 30, accuracy: 0.1)
            XCTAssertEqual(CMFormatDescriptionGetExtension(outputFormat,
                extensionKey: kCMFormatDescriptionExtension_TransferFunction) as? String,
                transfer ?? AVVideoTransferFunction_ITU_R_709_2)
            if plan.1 {
                let extensions = try XCTUnwrap(CMFormatDescriptionGetExtensions(outputFormat)) as NSDictionary
                let atoms = try XCTUnwrap(extensions[kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms] as? [String: Data])
                let hvcc = try XCTUnwrap(atoms["hvcC"])
                XCTAssertGreaterThan(hvcc.count, 2)
                XCTAssertEqual(hvcc[1] & 0x1f, 2, "HDR crop must retain HEVC Main10")
            }
            let generator = AVAssetImageGenerator(asset: output)
            generator.appliesPreferredTrackTransform = true
            let image = try await generator.image(at: .zero).image
            XCTAssertEqual(image.width, Int(size.width))
            XCTAssertEqual(image.height, Int(size.height))
            let luma = try await CameraDenoisedVideoProcessor.maximumSampledLuma(url: url, context: CIContext())
            XCTAssertGreaterThan(try XCTUnwrap(luma), 8)
            rows.append(["codec": plan.0.rawValue, "hdr": String(plan.1), "width": String(image.width),
                         "height": String(image.height), "fps": String(fps), "transfer": transfer ?? "none"])
        }
        let evidence = XCTAttachment(data: try JSONSerialization.data(withJSONObject: rows, options: [.prettyPrinted]),
                                     uniformTypeIdentifier: "public.json")
        evidence.name = "CRTSAV1005-crop-codec-hdr-framing.json"
        evidence.lifetime = .keepAlways
        add(evidence)
    }

    func testCRTSAV1005SingleCreatorRetainsSelectedEffectsAndLegacyJobPlan() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("CRTSAV1005-plan-\(UUID())")
        let items = try await CameraLUTLibrary().load()
        let lut = try XCTUnwrap(items.first { $0.id == "shotguide-maldives_vivid" })
        let permitted = SingleCameraVideoSavePolicy.permitsAutomaticDenoiseCopy(mode: .creator, isSingleSensorCreator: true)
        let current = DeferredCaptureJob(directory: directory, originalVideoURLs: [directory.appendingPathComponent("native.mov")],
            lutCube: lut.cube, softwareApertureFNumber: 4.5, completesCompositionInForeground: true, denoise: permitted)
        let encoder = JSONEncoder(), decoder = JSONDecoder()
        let restored = try decoder.decode(DeferredCaptureJob.self, from: encoder.encode(current))
        XCTAssertFalse(restored.priorityDenoiseRequired)
        XCTAssertNotNil(restored.lutCube)
        XCTAssertEqual(restored.softwareApertureFNumber, 4.5)
        XCTAssertTrue(restored.completesCompositionInForeground)
        let legacy = DeferredCaptureJob(directory: directory, originalVideoURLs: current.originalVideoURLs,
            lutCube: lut.cube, softwareApertureFNumber: 4.5, denoise: true)
        let restoredLegacy = try decoder.decode(DeferredCaptureJob.self, from: encoder.encode(legacy))
        XCTAssertTrue(restoredLegacy.priorityDenoiseRequired)
        XCTAssertNotNil(restoredLegacy.lutCube)
        XCTAssertEqual(restoredLegacy.softwareApertureFNumber, 4.5)
    }

    func testRECICL1005NativeCinematicWarmStartRecordsSelected4KFormat() async throws {
        try XCTSkipIf(ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] != nil,
                      "Native Cinematic requires a physical supported iPhone")
        // 2026-10-24: 권한이 없으면 service.start가 반환되지 않아 15분 이상 멈춘다.
        // 다른 실기기 검사와 동일하게 권한이 없으면 skip한다(아이폰 18 Pro Max에서 재현).
        try XCTSkipUnless(AVCaptureDevice.authorizationStatus(for: .video) == .authorized,
                          "Existing camera permission required")
        let service = CameraCaptureService()
        var rows: [[String: String]] = []
        do {
            var settings = ShotGuideCaptureSettings.default
            settings.mode = .video
            settings.position = .back
            settings.videoResolution = .uhd4K
            settings.frameRate = 30
            settings.videoCodec = .hevc
            settings.aspectRatio = .sixteenByNine
            settings.hdrEnabled = false
            settings.horizonLockMode = .off
            settings.includeAudio = true
            settings.saveToPhotos = false
            let video = try await service.start(settings: settings)
            guard video.supportsCinematic else {
                await service.stop()
                throw XCTSkip("This device does not support native Cinematic capture")
            }
            settings.mode = .cinematic
            settings.simulatedAperture = 16
            _ = try await service.reconfigure(settings: settings)
            let cinematic = await service.cinematicCapabilityStatus()
            XCTAssertTrue(cinematic.isActive)
            XCTAssertEqual(cinematic.appliedAperture, 16, accuracy: 0.01)
            for index in 0..<2 {
                try await service.startRecording(settings: settings)
                try await Task.sleep(for: .seconds(3))
                let result = try await service.stopRecording(deferPostProcessing: true)
                let url = try XCTUnwrap(result.fileURL)
                let asset = AVURLAsset(url: url)
                let tracks = try await asset.loadTracks(withMediaType: .video)
                let track = try XCTUnwrap(tracks.first)
                let size = try await track.load(.naturalSize)
                let fps = try await track.load(.nominalFrameRate)
                let duration = try await asset.load(.duration).seconds
                let audio = try await asset.loadTracks(withMediaType: .audio)
                XCTAssertEqual(size.width, 3840)
                XCTAssertEqual(size.height, 2160)
                XCTAssertEqual(fps, 30, accuracy: 0.1)
                XCTAssertGreaterThan(duration, 2.5)
                XCTAssertFalse(audio.isEmpty)
                rows.append(["take": String(index), "width": String(Int(size.width)),
                             "height": String(Int(size.height)), "fps": String(fps),
                             "duration": String(duration), "audio_tracks": String(audio.count)])
                let movie = try XCTAttachment(contentsOfFile: url)
                movie.name = "RECICL1005-native-cinematic-\(index).mov"
                movie.lifetime = .keepAlways
                add(movie)
            }
            await service.stop()
        } catch {
            await service.stop()
            let report = XCTAttachment(data: try JSONSerialization.data(withJSONObject:
                ["rows": rows, "error": String(describing: error)], options: [.prettyPrinted]),
                uniformTypeIdentifier: "public.json")
            report.name = "RECICL1005-native-cinematic-failure"
            report.lifetime = .keepAlways
            add(report)
            throw error
        }
        let report = XCTAttachment(data: try JSONSerialization.data(withJSONObject: rows,
            options: [.prettyPrinted]), uniformTypeIdentifier: "public.json")
        report.name = "RECICL1005-native-cinematic-readback"
        report.lifetime = .keepAlways
        add(report)
    }

    func testACTPER1005MultiCameraRecordsStabilizationWithoutChangingSelectedSensorsOrOutput() async throws {
        final class CheckpointCounter: @unchecked Sendable {
            private let lock = NSLock()
            private var count = 0
            func advance() -> Int { lock.withLock { count += 1; return count } }
        }
        guard AVCaptureMultiCamSession.isMultiCamSupported,
              AVCaptureDevice.authorizationStatus(for: .video) == .authorized else {
            throw XCTSkip("Physical MultiCam support and camera permission are required")
        }
        let service = MultiCamCaptureService()
        var rows: [[String: String]] = []
        func record(_ choice: String, frontDeviceID: String? = nil) async throws {
            let states = await service.stabilizationReadback()
            XCTAssertEqual(states.count, 2)
            XCTAssertTrue(states.values.allSatisfy(\.isApplied))
            _ = try await service.startRecording(previewFrameDelivery: false)
            try await Task.sleep(for: .seconds(3))
            let finish = Task { try await service.stopRecording() }
            try await Task.sleep(for: .milliseconds(20))
            do {
                _ = try await service.start(configuration: .default1080p30, stabilization: .off)
                XCTFail("Do not reconfigure a recording while its stabilized tail is being finalized")
            } catch CaptureError.alreadyRecording { }
            let reset = Task { try await service.reset() }
            let restart = Task {
                _ = try await finish.value
                return try await service.start(configuration: .default1080p30,
                    frontDeviceID: frontDeviceID, stabilization: choice == "action"
                        ? .cinematicExtendedEnhanced : .cinematicExtended)
            }
            let take = try await finish.value
            try await reset.value
            let restarted = try await restart.value
            XCTAssertTrue(restarted.isSupported)
            XCTAssertTrue(service.session.isRunning,
                "A pending reset must finish before it can tear down the next recording graph")
            rows.append(["metric": "finalization_lifecycle", "choice": choice,
                "reconfiguration_rejected": "true", "reset_completed_after_finish": "true",
                "restart_running_after_reset": "true"])
            for (side, url) in [("front", take.frontVideoURL), ("back", take.backVideoURL)] {
                let asset = AVURLAsset(url: url)
                let tracks = try await asset.loadTracks(withMediaType: .video)
                let track = try XCTUnwrap(tracks.first)
                let size = try await track.load(.naturalSize)
                let fps = try await track.load(.nominalFrameRate)
                let duration = try await asset.load(.duration).seconds
                let formats = try await track.load(.formatDescriptions)
                let format = try XCTUnwrap(formats.first)
                let state = try XCTUnwrap(states[side])
                XCTAssertEqual([Int(size.width), Int(size.height)].sorted(), [1080, 1920])
                XCTAssertEqual(fps, 30, accuracy: 0.5)
                XCTAssertEqual(duration, 3, accuracy: 0.35)
                XCTAssertEqual(CMFormatDescriptionGetMediaSubType(format), kCMVideoCodecType_HEVC)
                let attachment = try XCTAttachment(contentsOfFile: url)
                attachment.name = "ACTPER1005-multicam-\(choice)-\(side)-recording"
                attachment.lifetime = .keepAlways
                add(attachment)
                rows.append(["choice": choice, "side": side,
                    "active": String(state.activeModeRawValue ?? -99), "applied": String(state.isApplied),
                    "dimensions": "\(Int(size.width))x\(Int(size.height))", "fps": String(fps),
                    "duration_seconds": String(duration), "codec": "hevc", "saved_to_photos": "false"])
            }
        }
        do {
            await service.setRecordingRotationAngle(0, physicalOrientation: .landscapeRight)
            _ = try await service.start(configuration: .default1080p30, stabilization: .cinematicExtended)
            try await Task.sleep(for: .milliseconds(200))
            let statesBeforeCancellation = await service.stabilizationReadback()
            let checkpoints = CheckpointCounter()
            do {
                _ = try await service.start(configuration: .default1080p30, stabilization: .off,
                    checkpoint: { if checkpoints.advance() == 3 { throw CancellationError() } })
                XCTFail("The warm-retain checkpoint must propagate cancellation")
            } catch is CancellationError { }
            let statesAfterCancellation = await service.stabilizationReadback()
            XCTAssertEqual(statesAfterCancellation, statesBeforeCancellation)
            rows.append(["metric": "cancelled_warm_stabilization", "readback_unchanged":
                String(statesAfterCancellation == statesBeforeCancellation)])
            try await record("high")
            try await service.reset()
            let fronts = AVCaptureDevice.DiscoverySession(
                deviceTypes: [.builtInTrueDepthCamera, .builtInWideAngleCamera, .builtInUltraWideCamera],
                mediaType: .video, position: .front).devices
            let front = fronts.first { device in
                device.formats.contains { format in
                    let d = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
                    return format.isMultiCamSupported && d.width == 1920 && d.height == 1080
                        && format.isVideoStabilizationModeSupported(.cinematicExtendedEnhanced)
                        && format.videoSupportedFrameRateRanges.contains { $0.minFrameRate <= 30 && $0.maxFrameRate >= 30 }
                }
            }
            if let front, await service.capabilityReport(frontDeviceID: front.uniqueID).isSupported {
                // This fixture explicitly selects its sensor; production must
                // never silently replace a user's TrueDepth lens with UltraWide.
                await service.setRecordingRotationAngle(0, physicalOrientation: .landscapeRight)
                let baseline = try await service.start(configuration: .default1080p30,
                    frontDeviceID: front.uniqueID, stabilization: .off)
                let beforeConfiguration = await service.currentVideoConfiguration()
                let before = try XCTUnwrap(beforeConfiguration)
                let stabilized = try await service.start(configuration: .default1080p30,
                    frontDeviceID: front.uniqueID, stabilization: .cinematicExtendedEnhanced)
                try await Task.sleep(for: .milliseconds(250))
                let afterConfiguration = await service.currentVideoConfiguration()
                let after = try XCTUnwrap(afterConfiguration)
                XCTAssertEqual(stabilized.frontCameraID, baseline.frontCameraID)
                XCTAssertEqual(stabilized.backCameraID, baseline.backCameraID)
                XCTAssertEqual(after.applied, before.applied)
                XCTAssertFalse(after.didFallback)
                rows.append(["metric": "action_selected_sensor_contract", "front_type": front.deviceType.rawValue,
                    "sensor_ids_preserved": String(stabilized.frontCameraID == baseline.frontCameraID
                        && stabilized.backCameraID == baseline.backCameraID),
                    "output_contract_preserved": String(after.applied == before.applied),
                    "front_format_changed": String(after.frontFormatID != before.frontFormatID),
                    "back_format_changed": String(after.backFormatID != before.backFormatID),
                    "hardware_cost": String(stabilized.hardwareCost ?? -1)])
                try await record("action", frontDeviceID: front.uniqueID)
            } else {
                rows.append(["metric": "action_selected_sensor_contract", "compatible_front_sensor": "unavailable"])
            }
            try await service.reset()
        } catch {
            let failure = XCTAttachment(data: try JSONSerialization.data(withJSONObject:
                ["rows": rows, "error": String(describing: error)], options: [.prettyPrinted]),
                uniformTypeIdentifier: "public.json")
            failure.name = "ACTPER1005-multicam-recording-failure"
            failure.lifetime = .keepAlways
            add(failure)
            try? await service.reset()
            throw error
        }
        let attachment = XCTAttachment(data: try JSONSerialization.data(withJSONObject: rows, options: [.prettyPrinted]),
            uniformTypeIdentifier: "public.json")
        attachment.name = "ACTPER1005-multicam-recording-readback"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testACTPER1005RecordsActiveStabilizationWithoutChangingRasterOrFrameRate() async throws {
        guard ProcessInfo.processInfo.arguments.contains("-ShotGuideUITestPerformanceStabilization") else {
            throw XCTSkip("Needs the opt-in stabilization probe (-ShotGuideUITestPerformanceStabilization)")
        }
        guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized else {
            throw XCTSkip("Physical-camera permission is required")
        }
        // The hosting app starts its own camera session at launch; let it settle first.
        try await Task.sleep(for: .seconds(5))
        let service = CameraCaptureService()
        var rows: [[String: String]] = []
        do {
            var settings = ShotGuideCaptureSettings.default
            settings.mode = .video
            settings.position = .back
            settings.lensID = nil
            settings.videoResolution = CaptureVideoResolution(width: 1920, height: 1080)
            settings.frameRate = 30
            settings.videoCodec = .hevc
            settings.aspectRatio = .sixteenByNine
            settings.videoCaptureFraming = .landscape
            settings.hdrEnabled = false
            settings.includeAudio = false
            settings.horizonLockMode = .off
            settings.videoStabilizationChoice = .high
            settings.saveToPhotos = false
            await service.setVideoRotationAngle(0, physicalOrientation: .landscapeRight,
                                                usesHorizonLevelRotation: false)
            let initial = try await service.start(settings: settings)
            let actionSupported = initial.formats.contains {
                $0.deviceID == initial.activeVideoDeviceID && $0.width == 1920 && $0.height == 1080
                    && $0.minimumFrameRate <= 30 && $0.maximumFrameRate >= 30
                    && $0.supportedStabilizationModes.contains(5)
            }
            // Keep each device's explicit native support; do not describe High
            // on iPhone 11 as an enhanced Action recording.
            settings.videoStabilizationChoice = actionSupported ? .action : .high
            for mode in [CameraMode.video, .creator] {
                settings.mode = mode
                settings.creatorSingleSensor = mode == .creator
                _ = try await service.reconfigure(settings: settings)
                try await service.startRecording(settings: settings)
                let readback = await service.stabilizationProbeReadback()
                XCTAssertEqual(readback["movie_recording"], "true")
                XCTAssertTrue(["1", "6"].contains(readback["movie_active"] ?? "none"))
                try await Task.sleep(for: .seconds(3))
                let result = try await service.stopRecording(deferPostProcessing: true)
                XCTAssertFalse(result.savedToPhotos)
                let url = try XCTUnwrap(result.fileURL)
                let asset = AVURLAsset(url: url)
                let tracks = try await asset.loadTracks(withMediaType: .video)
                let track = try XCTUnwrap(tracks.first)
                let size = try await track.load(.naturalSize)
                let fps = try await track.load(.nominalFrameRate)
                let duration = try await asset.load(.duration).seconds
                let formats = try await track.load(.formatDescriptions)
                let format = try XCTUnwrap(formats.first)
                let codec = CMFormatDescriptionGetMediaSubType(format)
                XCTAssertEqual(size.width, 1920)
                XCTAssertEqual(size.height, 1080)
                XCTAssertEqual(fps, 30, accuracy: 0.5)
                XCTAssertGreaterThan(duration, 2)
                let clip = try XCTAttachment(contentsOfFile: url)
                clip.name = "ACTPER1005-\(mode.rawValue)-\(actionSupported ? "action" : "high")-native-recording"
                clip.lifetime = .keepAlways
                add(clip)
                rows.append(readback.merging(["mode": mode.rawValue,
                    "choice": settings.effectiveVideoStabilizationChoice.rawValue,
                    "saved_dimensions": "\(Int(size.width))x\(Int(size.height))",
                    "saved_fps": String(fps), "duration_seconds": String(duration),
                    "codec_fourcc": String(codec), "requested_codec": "hevc",
                    "action_format_supported": String(actionSupported), "saved_to_photos": "false"
                ]) { _, new in new })
            }
            let frontDevices = AVCaptureDevice.DiscoverySession(
                deviceTypes: [.builtInTrueDepthCamera, .builtInWideAngleCamera, .builtInUltraWideCamera],
                mediaType: .video, position: .front).devices
            for device in frontDevices {
                let enhanced = device.formats.filter {
                    let dimensions = CMVideoFormatDescriptionGetDimensions($0.formatDescription)
                    return $0.isMultiCamSupported && dimensions.width == 1920 && dimensions.height == 1080
                        && $0.isVideoStabilizationModeSupported(.cinematicExtendedEnhanced)
                        && $0.videoSupportedFrameRateRanges.contains { $0.minFrameRate <= 30 && $0.maxFrameRate >= 30 }
                }
                rows.append(["metric": "front_enhanced_multicam_inventory", "device_type": device.deviceType.rawValue,
                    "enhanced_1080p30_multicam_format_count": String(enhanced.count)])
            }
            await service.reset()
        } catch {
            await service.reset()
            throw error
        }
        let attachment = XCTAttachment(data: try JSONSerialization.data(withJSONObject: rows, options: [.prettyPrinted]),
                                       uniformTypeIdentifier: "public.json")
        attachment.name = "ACTPER1005-native-recording-readback"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testACTPER1005StabilizedPreviewDeliversNativeFramesAtRequestedFormat() async throws {
        guard ProcessInfo.processInfo.arguments.contains("-ShotGuideUITestPerformanceStabilization") else {
            throw XCTSkip("Needs the opt-in stabilization probe (-ShotGuideUITestPerformanceStabilization)")
        }
        guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized else {
            throw XCTSkip("Physical-camera permission is required")
        }
        let service = CameraCaptureService()
        let driver = CameraSensorDriver(bufferLimit: 2, diagnosticLabel: "ACTPER1005")
        var rows: [[String: String]] = []
        do {
            var settings = ShotGuideCaptureSettings.default
            settings.mode = .video
            settings.position = .back
            settings.lensID = nil
            settings.videoResolution = CaptureVideoResolution(width: 1920, height: 1080)
            settings.frameRate = 30
            settings.hdrEnabled = false
            settings.includeAudio = false
            settings.horizonLockMode = .off
            settings.videoStabilizationChoice = .high
            let initial = try await service.start(settings: settings)
            let actionSupported = initial.formats.contains {
                $0.deviceID == initial.activeVideoDeviceID && $0.width == 1920 && $0.height == 1080
                    && $0.minimumFrameRate <= 30 && $0.maximumFrameRate >= 30
                    && $0.supportedStabilizationModes.contains(5)
            }
            let choices: [VideoStabilizationChoice] = actionSupported ? [.high, .auto, .action] : [.high, .auto]
            var generation: UInt64 = 1
            for mode in [CameraMode.video, .creator] {
                settings.mode = mode
                settings.creatorSingleSensor = mode == .creator
                for choice in choices {
                    settings.videoStabilizationChoice = choice
                    // ACTLAT1025: Action keeps the native viewfinder, so it no longer asks for
                    // the stabilized preview tap; the sink below is still attached explicitly.
                    XCTAssertEqual(settings.stabilizedSingleCameraPreviewEnabled, choice != .action)
                    let applied = try await service.reconfigure(settings: settings, videoFrameSink: driver,
                        generation: .init(rawValue: generation))
                    generation += 1
                    // Frames delivered while commitConfiguration was pending
                    // must not satisfy the post-change preview acceptance.
                    let before = driver.currentFrameSnapshot()?.sequence ?? 0
                    let deadline = ProcessInfo.processInfo.systemUptime + 4
                    while (driver.currentFrameSnapshot()?.sequence ?? 0) < before + 6,
                          ProcessInfo.processInfo.systemUptime < deadline {
                        try await Task.sleep(for: .milliseconds(50))
                    }
                    let frame = try XCTUnwrap(driver.currentFrameSnapshot(), "No stabilized preview frame delivered")
                    XCTAssertGreaterThanOrEqual(frame.sequence, before + 6, "Preview must advance after each warm selection")
                    let readback = await service.stabilizationProbeReadback()
                    XCTAssertEqual(readback["data_attached"], "true")
                    XCTAssertEqual(readback["movie_attached"], "true")
                    XCTAssertTrue(["1", "6"].contains(readback["movie_preferred"] ?? "none"))
                    XCTAssertEqual(readback["movie_preferred"], readback["movie_active"])
                    XCTAssertEqual(readback["data_preferred"], readback["data_active"])
                    XCTAssertTrue(["1", "6"].contains(readback["data_active"] ?? "none"))
                    XCTAssertEqual(applied.activeVideoResolution, settings.videoResolution)
                    XCTAssertEqual(applied.activeVideoFrameRate ?? 0, 30, accuracy: 0.1)
                    let width = CVPixelBufferGetWidth(frame.pixelBuffer)
                    let height = CVPixelBufferGetHeight(frame.pixelBuffer)
                    XCTAssertEqual(min(width, height), 1080)
                    XCTAssertEqual(max(width, height), 1920)
                    rows.append(readback.merging(["mode": mode.rawValue, "choice": choice.rawValue,
                        "frame_sequence_delta": String(frame.sequence - before),
                        "preview_dimensions": "\(width)x\(height)",
                        "action_format_supported": String(actionSupported)]) { _, new in new })
                }
            }
            await service.reset()
        } catch {
            await service.reset()
            throw error
        }
        let attachment = XCTAttachment(data: try JSONSerialization.data(withJSONObject: rows, options: [.prettyPrinted]),
                                       uniformTypeIdentifier: "public.json")
        attachment.name = "ACTPER1005-stabilized-native-preview-frames"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testACTPER1005VideoAndCreatorApplyHardwareStabilizationBeforeRecording() async throws {
        guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized else {
            throw XCTSkip("Physical-camera permission is required; do not treat this as a quality comparison")
        }
        let service = CameraCaptureService()
        var rows: [[String: String]] = []
        var nativePreview: CameraNativePreviewLayerReference?
        do {
            var started = false
            var firstRaster: [String: CaptureVideoResolution?] = [:]
            for mode in [CameraMode.video, .creator] {
                for choice in VideoStabilizationChoice.userChoices {
                    var settings = ShotGuideCaptureSettings.default
                    settings.mode = mode
                    settings.creatorSingleSensor = mode == .creator
                    settings.position = .back
                    settings.lensID = nil
                    settings.videoResolution = CaptureVideoResolution(width: 1920, height: 1080)
                    settings.frameRate = 30
                    settings.hdrEnabled = false
                    settings.includeAudio = false
                    settings.horizonLockMode = .off
                    settings.videoStabilizationChoice = choice
                    let start = ProcessInfo.processInfo.systemUptime
                    let snapshot: ShotGuide.CaptureCapability
                    if started {
                        snapshot = try await service.reconfigure(settings: settings)
                    } else {
                        snapshot = try await service.start(settings: settings)
                        started = true
                    }
                    if nativePreview == nil {
                        let reference = await MainActor.run {
                            let layer = AVCaptureVideoPreviewLayer()
                            let binding = SingleCameraNativePreviewBinding(layer: layer)
                            return CameraNativePreviewLayerReference(binding: binding,
                                request: binding.request(session: service.previewSessionIdentity))
                        }
                        let outcome = await service.updatePreviewBinding(reference)
                        XCTAssertTrue(outcome.isBound)
                        nativePreview = reference
                    }
                    var settled = snapshot
                    // ACTMODE1024: an explicit Off resolves to Off, so only an
                    // enabled choice has anything to settle.
                    if choice != .off {
                        let deadline = ProcessInfo.processInfo.systemUptime + 2
                        while (settled.activeVideoStabilizationModeRawValue ?? 0) == 0,
                              ProcessInfo.processInfo.systemUptime < deadline {
                            try await Task.sleep(for: .milliseconds(50))
                            settled = await service.currentCapability()
                        }
                    }
                    // ACTMODE1024: the expected rung comes from the ladder the
                    // policy owns — On is 3→1, Action is 5→3→1 — not from the
                    // former fixed [1, 6] system-Auto pair.
                    let expectedModes: [Int] = switch choice {
                    case .off: [0]
                    case .action: [5, 3, 1]
                    default: [3, 1]
                    }
                    let preferredMode = settled.preferredVideoStabilizationModeRawValue ?? -99
                    XCTAssertTrue(expectedModes.contains(preferredMode),
                                  "choice=\(choice.rawValue) preferred=\(preferredMode)")
                    XCTAssertEqual(settled.activeVideoStabilizationModeRawValue ?? -99, preferredMode,
                                   "The applied mode must match the resolved rung before the button is pressed")
                    // IP11NIGHT1101 (1903d9a): the default 4:3 take reads a 4:3 sensor format of the requested width
                    // (1920 x 1440) and the writer crops it, so the raster is that format's, not 16:9. What matters here
                    // is that a stabilization choice never changes it.
                    // The 4:3 format differs by phone (1920 x 1440 on iPhone 18 Pro Max, 1024 x 768 on iPhone 11 Pro).
                    XCTAssertNotNil(settled.activeVideoResolution)
                    let rasterKey = mode.rawValue
                    // FILLW1027: Action falls back to its own stabilizable format (1920 x 1440 on iPhone 18 Pro Max).
                    if choice == .action {
                    } else if let first = firstRaster[rasterKey] {
                        XCTAssertEqual(settled.activeVideoResolution, first, "\(mode.rawValue)/\(choice.rawValue)")
                    } else {
                        firstRaster[rasterKey] = settled.activeVideoResolution
                    }
                    XCTAssertEqual(settled.activeVideoFrameRate ?? 0, 30, accuracy: 0.1)
                    let preview = try XCTUnwrap(nativePreview)
                    let connection = try XCTUnwrap(preview.layer.connection)
                    if connection.isVideoStabilizationSupported {
                        // ACTMODE1024 (84fdea7): an explicit Off resolves to Off on the preview too.
                        XCTAssertEqual(connection.preferredVideoStabilizationMode.rawValue, choice == .off ? 0 : 4)
                    }
                    rows.append(["mode": mode.rawValue, "choice": choice.rawValue,
                                 "preferred": String(settled.preferredVideoStabilizationModeRawValue ?? -99),
                                 "active": String(settled.activeVideoStabilizationModeRawValue ?? -99),
                                 "preview_supported": String(connection.isVideoStabilizationSupported),
                                 "preview_preferred": String(connection.preferredVideoStabilizationMode.rawValue),
                                 "preview_active": String(connection.activeVideoStabilizationMode.rawValue),
                                 "configuration_ms": String((ProcessInfo.processInfo.systemUptime - start) * 1_000)])
                }
            }
            if let nativePreview {
                let detach = CameraNativePreviewLayerReference(binding: nativePreview.binding,
                    request: nativePreview.binding.request(session: nil))
                _ = await service.updatePreviewBinding(detach)
            }
            await service.reset()
        } catch {
            if let nativePreview {
                let detach = CameraNativePreviewLayerReference(binding: nativePreview.binding,
                    request: nativePreview.binding.request(session: nil))
                _ = await service.updatePreviewBinding(detach)
            }
            await service.reset()
            throw error
        }
        let attachment = XCTAttachment(data: try JSONSerialization.data(withJSONObject: rows, options: [.prettyPrinted]),
                                       uniformTypeIdentifier: "public.json")
        attachment.name = "ACTPER1005-single-active-stabilization"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testACTPER1005MultiCameraAppliesChoicesAndKeepsFormatsOnWarmReuse() async throws {
        guard AVCaptureMultiCamSession.isMultiCamSupported,
              AVCaptureDevice.authorizationStatus(for: .video) == .authorized else {
            throw XCTSkip("Physical MultiCam support and camera permission are required")
        }
        let service = MultiCamCaptureService()
        var rows: [[String: String]] = []
        let previews = await MainActor.run {
            ["front", "back"].map { _ in
                let layer = AVCaptureVideoPreviewLayer()
                let binding = SingleCameraNativePreviewBinding(layer: layer)
                return CameraNativePreviewLayerReference(binding: binding,
                    request: binding.request(session: nil))
            }
        }
        var attachmentID: UUID?
        do {
            // ACTPER1005: a stabilization rung (.standard, .cinematicExtended) may pick another format with the same
            // raster and cadence; warm reuse keeps the format per rung, and the 30 fps cadence always.
            var firstFormats: [Int: [String: String]] = [:]
            for choice in [VideoStabilizationChoice.off, .low, .high, .auto, .action, .off] {
                let requested = VideoModeStabilizationPolicy.preference(for: choice)
                let start = ProcessInfo.processInfo.systemUptime
                _ = try await service.start(configuration: .default1080p30, stabilization: requested)
                if attachmentID == nil {
                    attachmentID = await service.attachPreviewConnections(
                        frontLayer: previews[0].layer, backLayer: previews[1].layer)
                    XCTAssertNotNil(attachmentID)
                }
                // Let native active-mode notifications settle; no Photos capture,
                // output resampling, or software processing is used by this probe.
                try await Task.sleep(for: .milliseconds(150))
                let states = await service.stabilizationReadback()
                let report = await service.capabilityReport()
                let currentConfiguration = await service.currentVideoConfiguration()
                let applied = try XCTUnwrap(currentConfiguration)
                let formats = ["front": applied.frontFormatID ?? "nil", "back": applied.backFormatID ?? "nil"]
                let hint = (requested == .off || requested == .automatic) ? 0 : requested.modeRawValue
                if let first = firstFormats[hint] { XCTAssertEqual(formats, first, "\(choice)") } else { firstFormats[hint] = formats }
                XCTAssertEqual(applied.applied.frameRate(for: .front), 30, accuracy: 0.1)
                XCTAssertEqual(applied.applied.frameRate(for: .back), 30, accuracy: 0.1)
                XCTAssertEqual(applied.applied.processingMode, .hardwareOnly)
                XCTAssertEqual(applied.frontWidth, 1920)
                XCTAssertEqual(applied.frontHeight, 1080)
                XCTAssertEqual(applied.backWidth, 1920)
                XCTAssertEqual(applied.backHeight, 1080)
                XCTAssertEqual(states.count, 2)
                for side in ["front", "back"] {
                    let state = try XCTUnwrap(states[side])
                    if state.connectionSupported {
                        if choice.resolvesAutomatically {
                            // IP11V1013A: unified Auto resolves a supported low-latency mode.
                            XCTAssertTrue([1, 6].contains(state.preferredModeRawValue ?? -99))
                        } else {
                            XCTAssertEqual(state.preferredModeRawValue, requested.modeRawValue)
                        }
                    }
                    if state.isSupported && !choice.resolvesAutomatically {
                        XCTAssertEqual(state.activeModeRawValue, requested.modeRawValue,
                                       "\(side)/\(choice) must reflect active stabilization")
                    } else if !state.isSupported {
                        XCTAssertFalse(state.isApplied, "Never label unsupported MultiCam stabilization as applied")
                    }
                    let preview = try XCTUnwrap(previews[side == "front" ? 0 : 1].layer.connection)
                    if preview.isVideoStabilizationSupported {
                        let expectedPreview = VideoModeStabilizationPolicy.nativePreviewPreference(for: requested).modeRawValue
                        let readBack = preview.preferredVideoStabilizationMode.rawValue
                        if expectedPreview == AVCaptureVideoStabilizationMode.auto.rawValue {
                            // Newer hardware reads an Auto request back as the mode it resolved to.
                            XCTAssertNotEqual(readBack, AVCaptureVideoStabilizationMode.off.rawValue)
                        } else {
                            XCTAssertEqual(readBack, expectedPreview)
                        }
                    }
                    rows.append(["side": side, "choice": choice.rawValue,
                                 "supported": String(state.isSupported), "applied": String(state.isApplied),
                                 "preferred": String(state.preferredModeRawValue ?? -99),
                                 "active": String(state.activeModeRawValue ?? -99),
                                 "native_preview_supported": String(preview.isVideoStabilizationSupported),
                                 "native_preview_preferred": String(preview.preferredVideoStabilizationMode.rawValue),
                                 "native_preview_active": String(preview.activeVideoStabilizationMode.rawValue),
                                 "configuration_ms": String((ProcessInfo.processInfo.systemUptime - start) * 1_000),
                                 "hardware_cost": String(report.hardwareCost ?? -1)])
                }
            }
            if let attachmentID { await service.detachPreviewConnections(attachmentID: attachmentID) }
            try await service.reset()
        } catch {
            if let attachmentID { await service.detachPreviewConnections(attachmentID: attachmentID) }
            try? await service.reset()
            throw error
        }
        let attachment = XCTAttachment(data: try JSONSerialization.data(withJSONObject: rows, options: [.prettyPrinted]),
                                       uniformTypeIdentifier: "public.json")
        attachment.name = "ACTPER1005-multicam-active-stabilization"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    func testHUDGAP1004SavedMetricKeepsVisibleUnitOnValueBaselineAtBothEdgesAndScales() throws {
        // HUDGAP1004: inspect actual rasterized 88 M glyphs independently of
        // the text-layout helper, including the production 540px HUD raster.
        let pixelOrderControl = CIImage(color: .red).cropped(to: CGRect(x: 0, y: 0, width: 2, height: 1))
            .composited(over: CIImage(color: .blue).cropped(to: CGRect(x: 0, y: 0, width: 2, height: 2)))
        let controlBytes = gpsHUD1004Pixels(pixelOrderControl, in: CGRect(x: 0, y: 0, width: 2, height: 2))
        XCTAssertEqual(controlBytes[2], 255, "Bitmap rows start at the visual top; compare glyph maxY for the baseline")
        XCTAssertEqual(controlBytes[8], 255, "The bottom row is the red control")
        let state = RideTelemetryState(timestamp: Date(timeIntervalSince1970: 0), latitude: 0, longitude: 0,
            speedMetersPerSecond: 3, altitudeMeters: 88, horizontalAccuracy: 1, courseDegrees: 0,
            distanceMeters: 260, gradePercent: -2, elapsedSeconds: 1)
        for size in [CGSize(width: 540, height: 960), CGSize(width: 1920, height: 1080)] {
            for center in [0.25, 0.75] {
                for scale in [0.55, 1.0, 1.6] {
                    var snapshot = RideHUDLayoutSnapshot.dashboardDefault
                    for widget in RideHUDWidgetID.allCases {
                        snapshot.set(.init(normalizedX: center, normalizedY: widget == .altitude ? 0.5 : 0.1,
                            scale: scale), for: widget)
                    }
                    let layout = snapshot.exportLayout(style: .dashboard, opacity: 1)
                    let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = false
                    let image = UIGraphicsImageRenderer(size: size, format: format).image {
                        RideHUDDashboardRenderer.draw(in: $0.cgContext, canvasSize: size, state: state,
                            measurementSystem: .metric, layout: layout, accelerationG: 0.08)
                    }
                    let raster = CIImage(cgImage: try XCTUnwrap(image.cgImage))
                    let frame = RideHUDDashboardLayoutMetrics.frame(for: .altitude, layout: layout, in: size)
                    let row = CGRect(x: frame.minX, y: size.height - frame.minY - frame.height * 0.78,
                        width: frame.width, height: frame.height * 0.44).integral
                    let bytes = gpsHUD1004Pixels(raster, in: row)
                    let width = Int(row.width)
                    var columns: [Int: [Int]] = [:]
                    for offset in stride(from: 0, to: bytes.count, by: 4) {
                        if bytes[offset] >= 120 && bytes[offset + 1] >= 120 && bytes[offset + 2] >= 120
                            && bytes[offset + 3] >= 120 {
                            columns[(offset / 4) % width, default: []].append((offset / 4) / width)
                        }
                    }
                    var glyphs: [[Int]] = []
                    var previousX: Int?
                    for x in columns.keys.sorted() {
                        if previousX == nil || x > previousX! + 1 { glyphs.append([]) }
                        glyphs[glyphs.count - 1].append(x)
                        previousX = x
                    }
                    let label = "\(Int(size.width))x\(Int(size.height)), x=\(center), scale=\(scale)"
                    XCTAssertEqual(glyphs.count, 3, "Both digits and a separate M unit must be visible: \(label)")
                    if glyphs.count == 3 {
                        let valueYs = glyphs[0...1].flatMap { $0.flatMap { columns[$0]! } }
                        let unitYs = glyphs[2].flatMap { columns[$0]! }
                        XCTAssertLessThanOrEqual(abs(valueYs.max()! - unitYs.max()!), 2,
                            "Digit and uppercase-unit strokes must end on the same baseline: \(label)")
                        XCTAssertLessThan(unitYs.max()! - unitYs.min()!, valueYs.max()! - valueYs.min()!, label)
                        print("HUDGAP1004 raster \(label) value_baseline=\(valueYs.max()!) unit_baseline=\(unitYs.max()!)")
                    }
                    let oldUnitBand = CGRect(x: frame.minX, y: size.height - frame.maxY,
                        width: frame.width, height: frame.height * 0.18).integral
                    let oldBytes = gpsHUD1004Pixels(raster, in: oldUnitBand)
                    XCTAssertFalse(stride(from: 0, to: oldBytes.count, by: 4).contains {
                        oldBytes[$0] >= 120 && oldBytes[$0 + 1] >= 120 && oldBytes[$0 + 2] >= 120
                            && oldBytes[$0 + 3] >= 120
                    }, "The lower unit line must be empty: \(label)")
                    if scale == 1 {
                        let attachment = XCTAttachment(image: image)
                        attachment.name = "HUDGAP1004-inline-metric-\(Int(size.width))-\(center)"
                        attachment.lifetime = .keepAlways; add(attachment)
                    }
                }
            }
        }
    }

    func testGPSHUD1004LandscapeNoFixDashboardKeepsDateAndMetricRowsReadable() throws {
        // Exercise the FHD landscape output seen in the real-device saved movie.
        let extent = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        let export = RideHUDLayoutSnapshot.dashboardDefault.exportLayout(style: .dashboard, opacity: 1)
        let layout = RideHUDVideoLayout(normalizedX: 0.5, normalizedY: 0.7, scale: 1, opacity: 1,
            dashboardLayout: export)
        let overlay = RideHUDVideoProcessor.makeOverlayFrame(style: .dashboard, state: nil,
            timestamp: Date(timeIntervalSince1970: 1_800_000_000), measurementSystem: .metric,
            sourceExtent: extent, layout: layout, mapImage: nil)
        let fadedExport = RideHUDLayoutSnapshot.dashboardDefault.exportLayout(style: .dashboard, opacity: 0.25)
        let faded = RideHUDVideoProcessor.makeOverlayFrame(style: .dashboard, state: nil,
            timestamp: Date(timeIntervalSince1970: 1_800_000_000), measurementSystem: .metric,
            sourceExtent: extent, layout: .init(normalizedX: 0.5, normalizedY: 0.7, scale: 1,
                opacity: 0.25, dashboardLayout: fadedExport), mapImage: nil)
        func containsReadableGlyph(in topDown: CGRect, opacity: Double = 1, image: CIImage? = nil) -> Bool {
            let region = CGRect(x: topDown.minX, y: extent.height - topDown.maxY,
                width: topDown.width, height: topDown.height).integral
            let bytes = gpsHUD1004Pixels(image ?? overlay, in: region)
            // Text edges are antialiased and titles/units intentionally translucent.
            // Require substantial stroke coverage at 60% of the intended opacity,
            // plus a faded negative control, rather than a fully opaque pixel.
            let minimum = UInt8((255 * opacity * 0.60).rounded())
            let opaquePixels = stride(from: 0, to: bytes.count, by: 4).filter {
                bytes[$0] >= minimum && bytes[$0 + 1] >= minimum && bytes[$0 + 2] >= minimum
                    && bytes[$0 + 3] >= minimum
            }
            guard opaquePixels.count >= 12 else { return false }
            let width = Int(region.width)
            let xs = opaquePixels.map { ($0 / 4) % width }
            let ys = opaquePixels.map { ($0 / 4) / width }
            return xs.max()! - xs.min()! >= 6 && ys.max()! - ys.min()! >= 1
        }
        let date = RideHUDDashboardLayoutMetrics.frame(for: .date, layout: export, in: extent.size)
        XCTAssertTrue(containsReadableGlyph(in: CGRect(x: date.minX, y: date.minY, width: date.width, height: date.height / 2)))
        XCTAssertTrue(containsReadableGlyph(in: CGRect(x: date.minX, y: date.midY, width: date.width, height: date.height / 2)),
            "The time line must not be clipped by landscape date height")
        XCTAssertFalse(containsReadableGlyph(in: date, image: faded), "Faded date text must not pass the coverage test")
        var previous: CGRect?
        for id in [RideHUDWidgetID.altitude, .speed, .acceleration, .distance] {
            let frame = RideHUDDashboardLayoutMetrics.frame(for: id, layout: export, in: extent.size)
            if let previous { XCTAssertGreaterThan(frame.minY, previous.maxY) }
            previous = frame
            // HUDGAP1004: units now share the value baseline; native raster
            // coverage for the separate unit is checked by the inline-row test.
            for (name, range, opacity) in [("title", 0.08..<0.32, 0.82),
                                          ("value/unit", 0.34..<0.78, 1.0)] {
                let band = CGRect(x: frame.minX, y: frame.minY + frame.height * range.lowerBound,
                    width: frame.width, height: frame.height * (range.upperBound - range.lowerBound))
                XCTAssertTrue(containsReadableGlyph(in: band, opacity: opacity),
                    "Landscape \(id.rawValue) \(name) must be visible")
                XCTAssertFalse(containsReadableGlyph(in: band, opacity: opacity, image: faded),
                    "Faded \(id.rawValue) \(name) must not pass the coverage test")
            }
        }
        let image = try XCTUnwrap(CIContext().createCGImage(overlay, from: extent))
        let attachment = XCTAttachment(image: UIImage(cgImage: image))
        attachment.name = "GPSHUD1004 landscape date and unavailable metric rows"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testGPSHUD1004NoFixDashboardRendersDateAndUnavailableMetricsWithoutStaleMap() throws {
        let extent = CGRect(x: 0, y: 0, width: 540, height: 960)
        let layout = RideHUDVideoLayout(normalizedX: 0.5, normalizedY: 0.7, scale: 1, opacity: 1,
            dashboardLayout: RideHUDLayoutSnapshot.dashboardDefault.exportLayout(style: .dashboard, opacity: 1))
        let context = CIContext(options: [.cacheIntermediates: false])
        let map = try XCTUnwrap(context.createCGImage(CIImage(color: .red).cropped(to: extent), from: extent))
        let capturedAt = Date(timeIntervalSince1970: 1_800_000_000)
        let absent = RideHUDVideoProcessor.makeOverlayFrame(style: .dashboard, state: nil,
            timestamp: capturedAt, measurementSystem: .metric, sourceExtent: extent, layout: layout, mapImage: nil)
        let stale = RideHUDVideoProcessor.makeOverlayFrame(style: .dashboard, state: nil,
            timestamp: capturedAt, measurementSystem: .metric, sourceExtent: extent, layout: layout, mapImage: map)
        XCTAssertEqual(gpsHUD1004Pixels(absent, in: extent), gpsHUD1004Pixels(stale, in: extent))
        let export = try XCTUnwrap(layout.dashboardLayout)
        for widget in [RideHUDWidgetID.date, .pace, .altitude, .speed, .acceleration, .distance] {
            let topDown = RideHUDDashboardLayoutMetrics.frame(for: widget, layout: export, in: extent.size)
            let region = CGRect(x: topDown.minX, y: extent.height - topDown.maxY,
                                width: topDown.width, height: topDown.height).integral
            let pixels = gpsHUD1004Pixels(absent, in: region)
            XCTAssertTrue(stride(from: 3, to: pixels.count, by: 4).contains {
                pixels[$0] > 0
            }, "Missing \(widget.rawValue) in no-GPS dashboard")
            if widget != .date {
                let valueRegion = CGRect(x: region.minX, y: region.maxY - region.height * 0.78,
                    width: region.width, height: region.height * 0.44).integral
                let valuePixels = gpsHUD1004Pixels(absent, in: valueRegion)
                XCTAssertTrue(stride(from: 0, to: valuePixels.count, by: 4).contains {
                    valuePixels[$0] > 220 && valuePixels[$0 + 1] > 220 && valuePixels[$0 + 2] > 220
                }, "Unavailable -- value must be visible for \(widget.rawValue)")
            }
        }
        let image = try XCTUnwrap(context.createCGImage(absent, from: extent))
        let attachment = XCTAttachment(image: UIImage(cgImage: image))
        attachment.name = "GPSHUD1004 no GPS date and unavailable metrics"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testGPSHUD1004OutageInvalidatesOverlayWithinSameCacheBucket() throws {
        let extent = CGRect(x: 0, y: 0, width: 320, height: 480)
        let layout = RideHUDVideoLayout(normalizedX: 0.5, normalizedY: 0.5, scale: 1, opacity: 1)
        let capturedAt = Date(timeIntervalSince1970: 1_800_000_000)
        var timeline = RideTelemetryTimeline()
        timeline.beginPresentation(atHostSeconds: 100, timestamp: capturedAt)
        timeline.append(.init(hostTimeSeconds: 100, state: .init(timestamp: capturedAt,
            latitude: 37.5, longitude: 127, speedMetersPerSecond: 5, altitudeMeters: 21,
            horizontalAccuracy: 4, courseDegrees: 90, distanceMeters: 10, gradePercent: 0, elapsedSeconds: 0)))
        timeline.markLocationUnavailable(atHostSeconds: 100.1)
        let context = RideHUDVideoCompositingContext(style: .speedometer, measurementSystem: .metric,
            timeline: timeline, commonStartSeconds: 100, layout: layout)
        let valid = try XCTUnwrap(context.overlay(atMediaSeconds: 0.05, sourceExtent: extent))
        let unavailable = try XCTUnwrap(context.overlay(atMediaSeconds: 0.11, sourceExtent: extent))
        XCTAssertNotEqual(gpsHUD1004Pixels(valid, in: extent), gpsHUD1004Pixels(unavailable, in: extent))
        let expected = RideHUDVideoProcessor.makeOverlayFrame(style: .speedometer, state: nil,
            timestamp: capturedAt.addingTimeInterval(0.11), measurementSystem: .metric,
            sourceExtent: extent, layout: layout, mapImage: nil)
        XCTAssertEqual(gpsHUD1004Pixels(unavailable, in: extent), gpsHUD1004Pixels(expected, in: extent))
    }

    func testGPSHUD1004NoFixDeferredAndFusedExportsPreserveHUDAndSourceTiming() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("GPSHUD1004-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let back = root.appendingPathComponent("back.mov")
        let front = root.appendingPathComponent("front.mov")
        try makeVideo(at: back, width: 320, height: 480, transform: .identity, frameCount: 30, codec: .hevc)
        try makeVideo(at: front, width: 320, height: 480, transform: .identity, frameCount: 30, codec: .hevc)
        let backBytes = try Data(contentsOf: back)
        let frontBytes = try Data(contentsOf: front)
        var timeline = RideTelemetryTimeline()
        timeline.beginPresentation(atHostSeconds: 100, timestamp: Date(timeIntervalSince1970: 1_800_000_000.375))
        timeline.markLocationUnavailable(atHostSeconds: 100)
        let layout = RideHUDVideoLayout(normalizedX: 0.5, normalizedY: 0.7, scale: 1, opacity: 1,
            dashboardLayout: RideHUDLayoutSnapshot.dashboardDefault.exportLayout(style: .dashboard, opacity: 1))
        let loadedMapSize = try await RideHUDVideoProcessor.mapSnapshotSize(sourceURL: back, layout: layout)
        let mapSize = try XCTUnwrap(loadedMapSize)
        XCTAssertEqual(mapSize.width, 540, "Text quality must not enlarge durable map PNGs")
        XCTAssertEqual(mapSize.height, 810 * 0.18, accuracy: 0.001)
        let hud = DeferredCaptureHUD(style: .dashboard, measurementSystem: .metric, timeline: timeline,
            commonStartSeconds: 100, layout: layout)
        XCTAssertFalse(hud.requiresMapSnapshots)
        let restored = try JSONDecoder().decode(DeferredCaptureHUD.self, from: JSONEncoder().encode(hud))
        XCTAssertTrue(restored.timeline.hasPresentation)
        XCTAssertTrue(restored.timeline.samples.isEmpty)
        let standalone = try await RideHUDVideoProcessor(usesSoftwareRenderer: true).process(sourceURL: back,
            style: .dashboard, measurementSystem: .metric, timeline: restored.timeline,
            commonStartSeconds: 100, layout: layout)
        defer { try? FileManager.default.removeItem(at: standalone.fileURL) }
        let processor = DualCapturePiPVideoProcessor(usesSoftwareRenderer: true)
        let configuration = MultiCamPreviewConfiguration(mode: .pictureInPicture, mainPane: .back,
            pipRect: .init(x: 0.6, y: 0.05, width: 0.3, height: 0.3), pipMask: .circle)
        let fused = try await processor.process(frontURL: front, backURL: back, configuration: configuration,
            finalMixAudioURL: nil, metadataSnapshot: nil,
            hudContext: .init(style: .dashboard, measurementSystem: .metric, timeline: restored.timeline,
                commonStartSeconds: 100, layout: layout))
        defer { try? FileManager.default.removeItem(at: fused) }
        for output in [standalone.fileURL, fused] {
            let asset = AVURLAsset(url: output)
            let duration = try await asset.load(.duration)
            XCTAssertEqual(duration.seconds, 1, accuracy: 0.035)
            let tracks = try await asset.loadTracks(withMediaType: .video)
            let track = try XCTUnwrap(tracks.first)
            let size = try await track.load(.naturalSize)
            XCTAssertEqual(size, CGSize(width: 320, height: 480))
            let rate = try await track.load(.nominalFrameRate)
            XCTAssertEqual(rate, 30, accuracy: 0.05)
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            let frame = try await generator.image(at: CMTime(seconds: 0.1, preferredTimescale: 600)).image
            let image = CIImage(cgImage: frame)
            let dateFrame = RideHUDDashboardLayoutMetrics.frame(for: .date,
                layout: try XCTUnwrap(layout.dashboardLayout), in: size)
            let region = CGRect(x: dateFrame.minX, y: size.height - dateFrame.maxY,
                                width: dateFrame.width, height: dateFrame.height).integral
            let pixels = gpsHUD1004Pixels(image, in: region)
            XCTAssertTrue(stride(from: 0, to: pixels.count, by: 4).contains {
                pixels[$0] > 220 && pixels[$0 + 1] > 220 && pixels[$0 + 2] > 220
            }, "Saved date must contain white text")
            let attachment = XCTAttachment(image: UIImage(cgImage: frame))
            attachment.name = "GPSHUD1004 " + output.lastPathComponent
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        XCTAssertEqual(try Data(contentsOf: back), backBytes)
        XCTAssertEqual(try Data(contentsOf: front), frontBytes)
        timeline.append(.init(hostTimeSeconds: 100, state: .init(timestamp: Date(), latitude: 37.5,
            longitude: 127, speedMetersPerSecond: 5, altitudeMeters: 21, horizontalAccuracy: 4,
            courseDegrees: 90, distanceMeters: 10, gradePercent: 0, elapsedSeconds: 0)))
        let validHUD = DeferredCaptureHUD(style: .dashboard, measurementSystem: .metric, timeline: timeline,
            commonStartSeconds: 100, layout: layout)
        XCTAssertTrue(validHUD.requiresMapSnapshots)
        do {
            _ = try await processor.process(frontURL: front, backURL: back, configuration: configuration,
                finalMixAudioURL: nil, metadataSnapshot: nil,
                hudContext: .init(style: .dashboard, measurementSystem: .metric, timeline: timeline,
                    commonStartSeconds: 100, layout: layout))
            XCTFail("A valid GPS track with a missing map must retain strict map validation")
        } catch { XCTAssertTrue(String(describing: error).contains("HUD maps need to be prepared")) }
    }

    func testHUDEDG1008DockedHUDCoversOutputEdgeAtEveryResolutionAndScale() throws {
        let state = RideTelemetryState(timestamp: Date(timeIntervalSince1970: 1_800_000_000),
            latitude: 37.56648, longitude: 126.97795, speedMetersPerSecond: 0,
            altitudeMeters: 21, horizontalAccuracy: 4, courseDegrees: 0,
            distanceMeters: 0, gradePercent: 0, elapsedSeconds: 1)
        for size in [CGSize(width: 1080, height: 1920), CGSize(width: 1920, height: 1080),
                     CGSize(width: 2160, height: 3840), CGSize(width: 3840, height: 2160)] {
            let extent = CGRect(origin: .zero, size: size)
            for scale in [0.55, 1.0, 1.6] {
                for (y, placement) in [(0.0, HUDMapFadeLayout.Placement.top), (1.0, .bottom)] {
                    for opacity in [1.0, 0.25] {
                        var snapshot = RideHUDLayoutSnapshot.dashboardDefault
                        snapshot.set(.init(normalizedX: 0.5, normalizedY: y, scale: scale), for: .map)
                        let export = snapshot.exportLayout(style: .dashboard, opacity: opacity)
                        let layout = RideHUDVideoLayout(normalizedX: 0.5, normalizedY: 0.7,
                            scale: 1, opacity: opacity, dashboardLayout: export)
                        // Use the same bounded map raster and decoration as saved video.
                        let mapCanvas = CGSize(width: 540, height: 540 * size.height / size.width)
                        let mapSize = RideHUDDashboardLayoutMetrics.frame(for: .map,
                            layout: export, in: mapCanvas).size
                        let format = UIGraphicsImageRendererFormat(); format.scale = 1
                        let empty = try XCTUnwrap(UIGraphicsImageRenderer(
                            size: HUDMapFadeLayout.renderSize(for: mapSize), format: format).image { _ in }.cgImage)
                        let map = try RideHUDMapSnapshotProvider.decorate(empty,
                            state: state, size: mapSize, placement: placement)
                        let overlay = RideHUDVideoProcessor.makeOverlayFrame(style: .dashboard,
                            state: state, measurementSystem: .metric, sourceExtent: extent,
                            layout: layout, mapImage: map)
                        let row = CGRect(x: size.width * 0.3,
                            y: placement == .top ? size.height - 1 : 0,
                            width: size.width * 0.4, height: 1)
                        let pixels = gpsHUD1004Pixels(overlay, in: row)
                        // Saved layouts retain the existing minimum-opacity contract.
                        let expectedAlpha = Int((export.opacity * 255).rounded())
                        let matching = stride(from: 3, to: pixels.count, by: 4).filter {
                            abs(Int(pixels[$0]) - expectedAlpha) <= 1
                        }.count
                        let label = "\(Int(size.width))x\(Int(size.height)) \(placement.rawValue) scale=\(scale) opacity=\(export.opacity) requested=\(opacity)"
                        XCTAssertEqual(matching, pixels.count / 4, "HUD edge must retain the requested opacity: \(label)")
                        print("HUDEDG1008 raster \(label) edge_matching=\(matching)/\(pixels.count / 4)")
                        let alphas = stride(from: 3, to: pixels.count, by: 4).map { pixels[$0] }
                        print("HUDEDG1008 diagnostic \(label) alpha=\(alphas.min() ?? 0)...\(alphas.max() ?? 0) extent=\(overlay.extent)")
                        if size.width == 1080 && scale == 1 && opacity == 1 {
                            let context = CIContext(options: [.cacheIntermediates: false])
                            let attachment = XCTAttachment(image: UIImage(cgImage: try XCTUnwrap(
                                context.createCGImage(overlay, from: extent))))
                            attachment.name = "HUDEDG1008-" + placement.rawValue
                            attachment.lifetime = .keepAlways; add(attachment)
                        }
                    }
                }
            }
        }
    }

    private func gpsHUD1004Pixels(_ image: CIImage, in bounds: CGRect) -> [UInt8] {
        let rect = bounds.integral
        var pixels = [UInt8](repeating: 0, count: Int(rect.width * rect.height) * 4)
        CIContext(options: [.cacheIntermediates: false]).render(image, toBitmap: &pixels,
            rowBytes: Int(rect.width) * 4, bounds: rect, format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
        return pixels
    }

    func testPORQLT1004StageForegroundTextureDoesNotDependOnBlur() throws {
        let extent = CGRect(x: 0, y: 0, width: 256, height: 128)
        let source = CIImage(color: .white).cropped(to: CGRect(x: 127, y: 0, width: 2, height: 128))
            .composited(over: CIImage(color: .black).cropped(to: extent))
        let mask = CIImage(color: CIColor(red: 0.5, green: 0.5, blue: 0.5)).cropped(to: extent)
        for style in [PortraitLightingEffect.stage, .stageMono, .highKeyMono] {
            let sharp = PortraitEffectsRenderer.render(image: source, backgroundMask: mask,
                apertureFNumber: nil, lighting: style, lightingIntensity: 1).image
            let wide = PortraitEffectsRenderer.render(image: source, backgroundMask: mask,
                apertureFNumber: 1.4, lighting: style, lightingIntensity: 1).image
            for x in [122, 126, 127, 128, 130, 134] {
                for (actual, expected) in zip(try pixel(from: wide, at: CGPoint(x: x, y: 64)),
                                             try pixel(from: sharp, at: CGPoint(x: x, y: 64))) {
                    XCTAssertEqual(Double(actual), Double(expected), accuracy: 1, style.rawValue)
                }
            }
        }
    }

    func testPIPBG1003AContinuedTaskConcreteRegistrationAndCompletion() async throws {
        let authorization = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        try XCTSkipUnless(authorization == .authorized || authorization == .limited, "Requires Photos access")
        let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let directory = support.appendingPathComponent("ShotGuide/PIPBG1003A-continued-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let sources = [directory.appendingPathComponent("back.mov"), directory.appendingPathComponent("front.mov")]
        for url in sources { try makeVideo(at: url, width: 320, height: 240, transform: .identity, frameCount: 60) }
        let job = DeferredCaptureJob(directory: directory, originalVideoURLs: sources,
            backgroundCompositionEnabled: true, compositionVideoBitRate: 500_000, pipConfiguration: .backMain)
        try await DeferredCaptureProcessing.shared.enqueue(job)
        let completed = expectation(description: "Concrete continued task completes one durable take")
        let observer = NotificationCenter.default.addObserver(forName: .shotGuideCompositionCompleted, object: nil, queue: nil) { note in
            if note.object as? UUID == job.id { completed.fulfill() }
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        // BGGPU1003A: verify the OS resource grant reaches the actual renderer.
        let supportsGPU = backgroundGPUGranted()
        await MainActor.run { BackgroundCompositionCoordinator.start(jobID: job.id, enabled: true) }
        await fulfillment(of: [completed], timeout: 45)
        let result = try await DeferredCaptureProcessing.shared.processPriority(jobID: job.id)
        XCTAssertEqual(result.urls.count, 1); XCTAssertEqual(result.photoLibraryIdentifiers.count, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appendingPathComponent("deferred-processing.json").path))
        func jobEvents() throws -> [CameraDiagnosticEntry] {
            CameraDiagnostics.shared.flush()
            let handle = try FileHandle(forReadingFrom: CameraDiagnostics.shared.logURL)
            defer { try? handle.close() }
            let end = try handle.seekToEnd()
            try handle.seek(toOffset: end > 1_048_576 ? end - 1_048_576 : 0)
            let data = try handle.readToEnd() ?? Data()
            return data.split(separator: 0x0A).compactMap {
                try? JSONDecoder().decode(CameraDiagnosticEntry.self, from: Data($0))
            }.filter { $0.fields["job_id"] == job.id.uuidString }
        }
        var events = try jobEvents()
        for _ in 0..<30 {
            if events.contains(where: { $0.event == "composition_continued_task_completed" }) { break }
            try await Task.sleep(for: .milliseconds(100))
            events = try jobEvents()
        }
        let accepted = try XCTUnwrap(events.first { $0.event == "composition_continued_task_accepted" })
        let started = try XCTUnwrap(events.first { $0.event == "composition_continued_task_started" })
        let rendered = try XCTUnwrap(events.first {
            $0.event == "video_processing_resources_selected" && $0.fields["stage"] == "pip"
        })
        let finished = try XCTUnwrap(events.first { $0.event == "composition_continued_task_completed" })
        let resource = try XCTUnwrap(accepted.fields["resource"])
        XCTAssertEqual(started.fields["resource"], resource)
        // SAVEHW1101 (1903d9a, user: use the hardware): on screen the GPU renders under any grant (a job restarts on the
        // CPU if the app leaves); off screen the renderer must never exceed what the system granted.
        let onScreen = await MainActor.run { UIApplication.shared.applicationState == .active }
        if resource == "gpu" || !onScreen {
            XCTAssertEqual(rendered.fields["renderer"], resource)
        } else {
            XCTAssertTrue(["gpu", "cpu"].contains(rendered.fields["renderer"] ?? ""))
        }
        XCTAssertEqual(finished.fields["resource"], resource)
        XCTAssertEqual(finished.fields["cancelled"], "false")
        if supportsGPU {
            XCTAssertTrue(events.contains {
                $0.event == "composition_continued_resources_requested" && $0.fields["resource"] == "gpu"
            })
            if resource == "cpu" {
                XCTAssertTrue(events.contains {
                    $0.event == "composition_continued_task_submit_failed" && $0.fields["resource"] == "gpu"
                }, "CPU fallback on a GPU-capable device must have a recorded GPU rejection")
            }
        } else {
            XCTAssertEqual(resource, "cpu")
        }
        let asset = AVURLAsset(url: try XCTUnwrap(result.urls.first))
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let track = try XCTUnwrap(tracks.first)
        let size = try await track.load(.naturalSize), fps = try await track.load(.nominalFrameRate)
        let duration = try await asset.load(.duration)
        XCTAssertEqual(size, CGSize(width: 320, height: 240))
        XCTAssertEqual(fps, 30, accuracy: 0.2)
        XCTAssertEqual(duration.seconds, 2, accuracy: 0.02)
        let logAttachment = XCTAttachment(data: try JSONEncoder().encode(events), uniformTypeIdentifier: UTType.json.identifier)
        logAttachment.name = "BGGPU1003A-OS-resource-renderer-events.json"
        logAttachment.lifetime = .keepAlways; add(logAttachment)
        let movieAttachment = XCTAttachment(contentsOfFile: try XCTUnwrap(result.urls.first))
        movieAttachment.name = "BGGPU1003A-OS-granted-composition.mov"
        movieAttachment.lifetime = .keepAlways; add(movieAttachment)
        print("BGGPU1003A supportedGPU=\(supportsGPU) OSGranted=\(resource) renderer=\(rendered.fields["renderer"] ?? "nil") onScreen=\(onScreen) 320x240@30 duration=\(duration.seconds) Photos=1")
        print("PIPBG1003A continued coordinator completion=1 Photos=1; verify accepted/started/completed OS events in this test log")
    }

    // HUDSAV1005: validate the map-preparation gate and durable Photos output together.
    func testHUDSAV1005DashboardMapRecoverySavesFusedPiPHUDToPhotos() async throws {
        let authorization = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        try XCTSkipUnless(authorization == .authorized || authorization == .limited, "Requires existing Photos access")
        let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
            appropriateFor: nil, create: true)
        let directory = support.appendingPathComponent("ShotGuide/HUDSAV1005-recovery-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let back = directory.appendingPathComponent("back.mov"), front = directory.appendingPathComponent("front.mov")
        for (url, color) in [(back, CIColor(red: 0, green: 0, blue: 1)), (front, CIColor(red: 1, green: 0, blue: 0))] {
            let buffer = try makePixelBuffer(width: 320, height: 480)
            CIContext().render(CIImage(color: color).cropped(to: .init(x: 0, y: 0, width: 320, height: 480)), to: buffer)
            try makeVideo(at: url, width: 320, height: 480, transform: .identity, pixelBuffer: buffer,
                frameCount: 30, codec: .hevc)
        }
        let originalBytes = try [back, front].map { try Data(contentsOf: $0) }
        var timeline = RideTelemetryTimeline()
        timeline.beginPresentation(atHostSeconds: 100, timestamp: Date(timeIntervalSince1970: 1_800_000_000))
        timeline.append(.init(hostTimeSeconds: 100, state: RideTelemetryState(
            timestamp: Date(timeIntervalSince1970: 1_800_000_000), latitude: 37.5665, longitude: 126.978,
            speedMetersPerSecond: 5, altitudeMeters: 20, horizontalAccuracy: 3, courseDegrees: 90,
            distanceMeters: 100, gradePercent: 2, elapsedSeconds: 10)))
        timeline.appendMapDirection(atHostSeconds: 100.5, headingDegrees: 90, orientation: .courseUp)
        let layout = RideHUDVideoLayout(normalizedX: 0.5, normalizedY: 0.7, scale: 1, opacity: 1,
            dashboardLayout: RideHUDLayoutSnapshot.dashboardDefault.exportLayout(style: .dashboard, opacity: 1))
        let hud = DeferredCaptureHUD(style: .dashboard, measurementSystem: .metric,
            timeline: timeline, commonStartSeconds: 100, layout: layout)
        XCTAssertTrue(hud.requiresMapSnapshots)
        let configuration = MultiCamPreviewConfiguration(mode: .pictureInPicture, mainPane: .back,
            pipRect: .init(x: 0.65, y: 0.05, width: 0.30, height: 0.25), pipMask: .circle)
        let job = DeferredCaptureJob(directory: directory, originalVideoURLs: [back, front],
            backgroundCompositionEnabled: true,
            pipLayoutTimeline: [.init(mediaSeconds: 0, configuration: configuration)],
            compositionVideoBitRate: 1_000_000, pipConfiguration: configuration, hud: hud, denoise: false)
        try await DeferredCaptureProcessing.shared.enqueue(job)
        let progress = Progress(totalUnitCount: 1_000)
        let completed = await DeferredCaptureProcessing.shared.processComposition(jobID: job.id,
            progress: { progress.completedUnitCount = Int64($0 * 1_000) })
        XCTAssertTrue(completed, "Required dashboard-map preparation must complete before saving the fused video")
        XCTAssertEqual(progress.completedUnitCount, 1_000)
        let saved = try await DeferredCaptureProcessing.shared.processPriority(jobID: job.id)
        XCTAssertEqual(saved.urls.count, 1)
        XCTAssertEqual(saved.photoLibraryIdentifiers.count, 1)
        let repeated = try await DeferredCaptureProcessing.shared.processPriority(jobID: job.id)
        XCTAssertEqual(repeated.photoLibraryIdentifiers, saved.photoLibraryIdentifiers, "Recovery must not duplicate the final Photos video")
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appendingPathComponent("deferred-processing.json").path))
        XCTAssertEqual(try [back, front].map { try Data(contentsOf: $0) }, originalBytes)
        let asset = try XCTUnwrap(PHAsset.fetchAssets(withLocalIdentifiers: saved.photoLibraryIdentifiers, options: nil).firstObject)
        let resource = try XCTUnwrap(PHAssetResource.assetResources(for: asset).first { $0.type == .video })
        let readback = directory.appendingPathComponent("photos-pip-hud.mov")
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            PHAssetResourceManager.default().writeData(for: resource, toFile: readback, options: nil) { error in
                if let error { continuation.resume(throwing: error) } else { continuation.resume() }
            }
        }
        let movie = AVURLAsset(url: readback)
        let tracks = try await movie.loadTracks(withMediaType: .video)
        let track = try XCTUnwrap(tracks.first)
        let size = try await track.load(.naturalSize)
        let frameRate = try await track.load(.nominalFrameRate)
        let duration = try await movie.load(.duration)
        XCTAssertEqual(size, CGSize(width: 320, height: 480))
        XCTAssertEqual(frameRate, 30, accuracy: 0.2)
        XCTAssertEqual(duration.seconds, 1, accuracy: 0.035)
        let descriptions = try await track.load(.formatDescriptions)
        XCTAssertEqual(CMFormatDescriptionGetMediaSubType(try XCTUnwrap(descriptions.first)), kCMVideoCodecType_HEVC)
        let generator = AVAssetImageGenerator(asset: movie)
        for seconds in [0.2, 0.8] {
            let image = try generator.copyCGImage(at: .init(seconds: seconds, preferredTimescale: 30), actualTime: nil)
            let png = XCTAttachment(image: UIImage(cgImage: image)); png.name = "HUDSAV1005-Photos-fused-\(seconds)"; png.lifetime = .keepAlways; add(png)
        }
        let attachment = XCTAttachment(contentsOfFile: readback)
        attachment.name = "HUDSAV1005-Photos-fused-PiP-dashboard-map.mov"; attachment.lifetime = .keepAlways; add(attachment)
        let report = XCTAttachment(data: try JSONSerialization.data(withJSONObject: [
            "job": job.id.uuidString, "finalPhotoIdentifiers": saved.photoLibraryIdentifiers,
            "coordinateSource": "public Seoul fixture; not physical GPS movement", "progress": 1,
            "requiresMapSnapshots": true, "backgroundEnabled": true, "rendererRequest": "cpu"
        ], options: [.prettyPrinted]), uniformTypeIdentifier: "public.json")
        report.name = "HUDSAV1005-Photos-fused-map-readback"; report.lifetime = .keepAlways; add(report)
    }

    func testPIPBG1003AQueueProgressCancellationAndPhotosRecovery() async throws {
        let authorization = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        try XCTSkipUnless(authorization == .authorized || authorization == .limited, "Requires Photos access")
        let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let directory = support.appendingPathComponent("ShotGuide/PIPBG1003A-recovery-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let back = directory.appendingPathComponent("back.mov"), front = directory.appendingPathComponent("front.mov")
        for (url, color) in [(back, CIColor(red: 0, green: 0, blue: 1)), (front, CIColor(red: 1, green: 0, blue: 0))] {
            let buffer = try makePixelBuffer(width: 320, height: 240)
            CIContext().render(CIImage(color: color).cropped(to: .init(x: 0, y: 0, width: 320, height: 240)), to: buffer)
            try makeVideo(at: url, width: 320, height: 240, transform: .identity, pixelBuffer: buffer, frameCount: 30)
        }
        let originals = try [back, front].map { try Data(contentsOf: $0) }
        var telemetry = RideTelemetryTimeline()
        telemetry.append(.init(hostTimeSeconds: 100, state: RideTelemetryState(timestamp: Date(), latitude: 37, longitude: 127,
            speedMetersPerSecond: 10, altitudeMeters: 20, horizontalAccuracy: 3, courseDegrees: 0,
            distanceMeters: 100, gradePercent: 2, elapsedSeconds: 10)))
        let configuration = MultiCamPreviewConfiguration(mode: .pictureInPicture, mainPane: .back,
            pipRect: .init(x: 0.05, y: 0.05, width: 0.25, height: 0.25), pipMask: .circle)
        let job = DeferredCaptureJob(directory: directory, originalVideoURLs: [back, front],
            backgroundCompositionEnabled: false, pipLayoutTimeline: [.init(mediaSeconds: 0, configuration: configuration)],
            compositionVideoBitRate: 500_000, pipConfiguration: configuration,
            hud: .init(style: .speedometer, measurementSystem: .metric, timeline: telemetry, commonStartSeconds: 100,
                layout: .init(normalizedX: 0.5, normalizedY: 0.7, scale: 1, opacity: 1)), denoise: false)
        try await DeferredCaptureProcessing.shared.enqueue(job)
        let cancelled = Task { await DeferredCaptureProcessing.shared.processComposition(jobID: job.id, progress: { _ in }) }
        cancelled.cancel()
        let cancelledResult = await cancelled.value
        XCTAssertFalse(cancelledResult)
        let journal = directory.appendingPathComponent("deferred-processing.json")
        XCTAssertTrue(FileManager.default.fileExists(atPath: journal.path), "Interrupted work must preserve its durable journal")
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        let restored = try decoder.decode(DeferredCaptureJob.self, from: Data(contentsOf: journal))
        XCTAssertEqual(restored.pipLayoutTimeline.count, 1); XCTAssertEqual(restored.hud?.timeline.samples.count, 1)
        let progress = Progress(totalUnitCount: 1000)
        let recovered = await DeferredCaptureProcessing.shared.processComposition(jobID: restored.id,
            progress: { progress.completedUnitCount = Int64($0 * 1000) })
        XCTAssertTrue(recovered); XCTAssertEqual(progress.completedUnitCount, 1000)
        let repeated = try await DeferredCaptureProcessing.shared.processPriority(jobID: job.id)
        XCTAssertEqual(repeated.urls.count, 1); XCTAssertEqual(repeated.photoLibraryIdentifiers.count, 1)
        let second = try await DeferredCaptureProcessing.shared.processPriority(jobID: job.id)
        XCTAssertEqual(second.photoLibraryIdentifiers, repeated.photoLibraryIdentifiers, "Retry must not duplicate Photos saves")
        XCTAssertFalse(FileManager.default.fileExists(atPath: journal.path))
        XCTAssertEqual(try [back, front].map { try Data(contentsOf: $0) }, originals)
        let photo = try XCTUnwrap(PHAsset.fetchAssets(withLocalIdentifiers: repeated.photoLibraryIdentifiers, options: nil).firstObject)
        let resource = try XCTUnwrap(PHAssetResource.assetResources(for: photo).first { $0.type == .video })
        let readback = directory.appendingPathComponent("photos-final.mov")
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            PHAssetResourceManager.default().writeData(for: resource, toFile: readback, options: nil) { error in
                if let error { continuation.resume(throwing: error) } else { continuation.resume() }
            }
        }
        let image = try AVAssetImageGenerator(asset: AVURLAsset(url: readback)).copyCGImage(at: .zero, actualTime: nil)
        XCTAssertTrue(isRed(pixel(in: image, x: 56, y: 198))); XCTAssertTrue(isBlue(pixel(in: image, x: 300, y: 200)))
        let attachment = XCTAttachment(contentsOfFile: readback); attachment.name = "PIPBG1003A-recovered-Photos-PiP-HUD.mov"; attachment.lifetime = .keepAlways; add(attachment)
        print("PIPBG1003A recovery journal+HUD+layout+originals preserved, progress=100%, Photos=1 and retry deduplicated")
    }

    func testPIPBG1003APassthroughMuxPreservesVideoPacketsAndAlignsCompleteAudio() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("PIPBG1003A-mux-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let video = root.appendingPathComponent("video.mov"), audio = root.appendingPathComponent("mix.wav")
        try makeVideo(at: video, width: 320, height: 240, transform: .identity, frameCount: 30, codec: .hevc)
        try makeWAV(at: audio, duration: 1.2, frequency: 880)
        let output = try await VideoAudioPassthroughMuxer.replaceAudio(videoURL: video, audioURL: audio,
            destination: root.appendingPathComponent("mux.mov"), audioStartSeconds: 0.2)
        func packets(_ url: URL) async throws -> [Data] {
            let asset = AVURLAsset(url: url)
            let tracks = try await asset.loadTracks(withMediaType: .video)
            let reader = try AVAssetReader(asset: asset)
            let output = AVAssetReaderTrackOutput(track: try XCTUnwrap(tracks.first), outputSettings: nil)
            reader.add(output); XCTAssertTrue(reader.startReading())
            var result: [Data] = []
            while let sample = output.copyNextSampleBuffer() {
                guard CMSampleBufferGetTotalSampleSize(sample) > 0 else {
                    XCTAssertNil(CMSampleBufferGetImageBuffer(sample), "Packet readback must remain compressed")
                    continue
                }
                let block = try XCTUnwrap(CMSampleBufferGetDataBuffer(sample))
                var bytes = Data(count: CMBlockBufferGetDataLength(block))
                let byteCount = bytes.count
                let status = bytes.withUnsafeMutableBytes { CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: byteCount, destination: $0.baseAddress!) }
                XCTAssertEqual(status, noErr); result.append(bytes)
            }
            XCTAssertEqual(reader.status, .completed)
            return result
        }
        let sourcePackets = try await packets(video), finalPackets = try await packets(output)
        XCTAssertEqual(finalPackets, sourcePackets, "Compressed video must remain byte-identical after replacing microphone mix")
        XCTAssertEqual(finalPackets.count, 30)
        let asset = AVURLAsset(url: output)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let track = try XCTUnwrap(tracks.first)
        let size = try await track.load(.naturalSize), fps = try await track.load(.nominalFrameRate)
        XCTAssertEqual(size, CGSize(width: 320, height: 240)); XCTAssertEqual(fps, 30, accuracy: 0.2)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        XCTAssertEqual(audioTracks.count, 1)
        let reader = try AVAssetReader(asset: asset)
        let audioOutput = AVAssetReaderTrackOutput(track: try XCTUnwrap(audioTracks.first), outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false])
        reader.add(audioOutput); XCTAssertTrue(reader.startReading())
        var count = 0, energy = 0.0
        while let sample = audioOutput.copyNextSampleBuffer() {
            let block = try XCTUnwrap(CMSampleBufferGetDataBuffer(sample))
            var values = [Int16](repeating: 0, count: CMBlockBufferGetDataLength(block) / 2)
            let bytesCount = values.count * 2
            _ = values.withUnsafeMutableBytes { CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: bytesCount, destination: $0.baseAddress!) }
            for value in values { energy += Double(value) * Double(value) }; count += values.count
        }
        XCTAssertEqual(count, 48_000, accuracy: 100)
        XCTAssertGreaterThan(sqrt(energy / Double(count)), 8_000)
        let duration = try await asset.load(.duration)
        XCTAssertEqual(duration.seconds, 1, accuracy: 0.02)
        let lateOutput = try await VideoAudioPassthroughMuxer.replaceAudio(videoURL: video, audioURL: audio,
            destination: root.appendingPathComponent("late-mux.mov"), audioOffsetSeconds: 0.2)
        let latePackets = try await packets(lateOutput)
        XCTAssertEqual(latePackets, sourcePackets, "Late audio must leave the full video untouched")
        let lateAsset = AVURLAsset(url: lateOutput)
        let lateTracks = try await lateAsset.loadTracks(withMediaType: .audio)
        let lateTrack = try XCTUnwrap(lateTracks.first)
        let lateRange = try await lateTrack.load(.timeRange)
        let lateSegments = try await lateTrack.load(.segments)
        let firstAudioMedia = try XCTUnwrap(lateSegments.first { !$0.isEmpty })
        XCTAssertEqual(firstAudioMedia.timeMapping.target.start.seconds, 0.2, accuracy: 0.003)
        XCTAssertEqual(lateRange.end.seconds, 1, accuracy: 0.003)
        let attachment = XCTAttachment(contentsOfFile: output); attachment.name = "PIPBG1003A-passthrough-complete-mix.mov"; attachment.lifetime = .keepAlways; add(attachment)
        print("PIPBG1003A mux byteIdenticalPackets=true videoFrames=\(finalPackets.count) audioSamples=\(count)")
    }

    func testPIPBG1003AHEVCMain10HLGSurvivesFusedComposition() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("PIPBG1003A-hdr-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let back = root.appendingPathComponent("back.mov"), front = root.appendingPathComponent("front.mov")
        var buffer: CVPixelBuffer?
        XCTAssertEqual(CVPixelBufferCreate(kCFAllocatorDefault, 320, 240, kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange,
            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer), kCVReturnSuccess)
        let frame = try XCTUnwrap(buffer)
        let colorSpace = try XCTUnwrap(CGColorSpace(name: CGColorSpace.itur_2100_HLG))
        CVBufferSetAttachment(frame, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_2020, .shouldPropagate)
        CVBufferSetAttachment(frame, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_2100_HLG, .shouldPropagate)
        CVBufferSetAttachment(frame, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_2020, .shouldPropagate)
        CIContext().render(CIImage(color: .init(red: 0.3, green: 0.5, blue: 0.7)).cropped(to: .init(x: 0, y: 0, width: 320, height: 240)),
            to: frame, bounds: .init(x: 0, y: 0, width: 320, height: 240), colorSpace: colorSpace)
        for url in [back, front] { try makeVideo(at: url, width: 320, height: 240, transform: .identity,
            pixelBuffer: frame, frameCount: 15, codec: .hevc, hdr: true) }
        let output = try await DualCapturePiPVideoProcessor().process(frontURL: front, backURL: back,
            configuration: .backMain, finalMixAudioURL: nil, metadataSnapshot: nil, requestedBitRate: 500_000)
        for url in [back, output] {
            let asset = AVURLAsset(url: url)
            let tracks = try await asset.loadTracks(withMediaType: .video)
            let track = try XCTUnwrap(tracks.first)
            let formats = try await track.load(.formatDescriptions)
            let format = try XCTUnwrap(formats.first)
            XCTAssertEqual(CMFormatDescriptionGetMediaSubType(format), kCMVideoCodecType_HEVC)
            let extensions = try XCTUnwrap(CMFormatDescriptionGetExtensions(format)) as NSDictionary
            XCTAssertEqual(extensions[kCMFormatDescriptionExtension_ColorPrimaries] as? String, AVVideoColorPrimaries_ITU_R_2020)
            XCTAssertEqual(extensions[kCMFormatDescriptionExtension_TransferFunction] as? String, AVVideoTransferFunction_ITU_R_2100_HLG)
            let atoms = try XCTUnwrap(extensions[kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms] as? [String: Data])
            let hvcc = try XCTUnwrap(atoms["hvcC"])
            XCTAssertGreaterThan(hvcc.count, 2); XCTAssertEqual(hvcc[1] & 0x1f, 2, "Must retain HEVC Main10, not silently convert to 8-bit")
            let size = try await track.load(.naturalSize), fps = try await track.load(.nominalFrameRate)
            XCTAssertEqual(size, CGSize(width: 320, height: 240)); XCTAssertEqual(fps, 30, accuracy: 0.2)
        }
        let attachment = XCTAttachment(contentsOfFile: output); attachment.name = "PIPBG1003A-HEVC-Main10-HLG.mov"; attachment.lifetime = .keepAlways; add(attachment)
        print("PIPBG1003A HDR=HEVC Main10 Rec2020 HLG 320x240@30")
    }

    func testPIPBG1003ARealtimeWriterAndBadSynchronizationFallback() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("PIPBG1003A-live-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let configuration = MultiCamPreviewConfiguration(mode: .pictureInPicture, mainPane: .back,
            pipRect: .init(x: 0.05, y: 0.05, width: 0.3, height: 0.3), pipMask: .circle)
        let state = RealtimeMultiCameraPiPState(configuration: configuration, hudStyle: .speedometer,
            measurementSystem: .metric, hudLayout: .init(normalizedX: 0.5, normalizedY: 0.7, scale: 1, opacity: 1))
        state.update(hudState: RideTelemetryState(timestamp: Date(), latitude: 37, longitude: 127,
            speedMetersPerSecond: 10, altitudeMeters: 20, horizontalAccuracy: 3, courseDegrees: 0,
            distanceMeters: 100, gradePercent: 2, elapsedSeconds: 10))
        func recorder(_ name: String, audioRoute: String? = nil) throws -> RealtimeMultiCameraPiPRecorder {
            try RealtimeMultiCameraPiPRecorder(state: state, outputURL: root.appendingPathComponent(name),
                mainSide: .back, mainAudioRouteID: audioRoute, frontSize: .init(width: 320, height: 240),
                backSize: .init(width: 320, height: 240), frontRotationDegrees: 0, backRotationDegrees: 0,
                frontFrameRate: 30, backFrameRate: 30, codec: .h264, bitrate: 500_000, metadata: [])
        }
        let blue = try makePixelBuffer(width: 320, height: 240), red = try makePixelBuffer(width: 320, height: 240)
        let context = CIContext()
        for (buffer, color) in [(blue, CIColor(red: 0, green: 0, blue: 1)), (red, CIColor(red: 1, green: 0, blue: 0))] {
            context.render(CIImage(color: color).cropped(to: .init(x: 0, y: 0, width: 320, height: 240)), to: buffer)
        }
        func sample(_ buffer: CVPixelBuffer, _ seconds: Double) throws -> CMSampleBuffer {
            let format = try XCTUnwrap(makeFormatDescription(for: buffer))
            var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 30),
                presentationTimeStamp: CMTime(seconds: seconds, preferredTimescale: 60_000), decodeTimeStamp: .invalid)
            var result: CMSampleBuffer?
            XCTAssertEqual(CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: buffer,
                formatDescription: format, sampleTiming: &timing, sampleBufferOut: &result), noErr)
            return try XCTUnwrap(result)
        }
        let live = try recorder("live.mov")
        let raw = DualCaptureRecordingCoordinator(frontURL: root.appendingPathComponent("front-raw.mov"),
            backURL: root.appendingPathComponent("back-raw.mov"), audioRoutes: [], frontAudioRouteID: nil,
            backAudioRouteID: nil, stemURLs: [:], videoCodec: .h264, hdrEnabled: false,
            frontFrameRate: 30, backFrameRate: 30, videoRotationAngle: 0)
        let origin = CMClockGetTime(CMClockGetHostTimeClock()).seconds + 0.05
        for frame in 0..<15 {
            let seconds = origin + Double(frame) / 30
            let frontSample = try sample(red, seconds), backSample = try sample(blue, seconds)
            raw.appendVideo(frontSample, side: .front); raw.appendVideo(backSample, side: .back)
            live.enqueueVideo(frontSample, side: .front); live.enqueueVideo(backSample, side: .back)
            // Allow lazy hardware encoder setup, then exercise continuous delivery.
            try await Task.sleep(for: .milliseconds(frame == 0 ? 300 : 34))
        }
        let output = await live.finish()
        let rawResult = try await raw.finish()
        XCTAssertEqual(rawResult.frontFrameCount, 15); XCTAssertEqual(rawResult.backFrameCount, 15)
        XCTAssertTrue(FileManager.default.fileExists(atPath: rawResult.frontVideoURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: rawResult.backVideoURL.path))
        XCTAssertNil(live.failureReason)
        let asset = AVURLAsset(url: try XCTUnwrap(output))
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let track = try XCTUnwrap(tracks.first)
        let liveSize = try await track.load(.naturalSize)
        let liveRate = try await track.load(.nominalFrameRate)
        XCTAssertEqual(liveSize, CGSize(width: 320, height: 240))
        XCTAssertEqual(liveRate, 30, accuracy: 0.2)
        let descriptions = try await track.load(.formatDescriptions)
        XCTAssertEqual(CMFormatDescriptionGetMediaSubType(try XCTUnwrap(descriptions.first)), kCMVideoCodecType_H264)
        XCTAssertEqual(try XCTUnwrap(live.hostStartSeconds), origin, accuracy: 0.0001)
        let image = try AVAssetImageGenerator(asset: asset).copyCGImage(at: .zero, actualTime: nil)
        XCTAssertTrue(isRed(pixel(in: image, x: 64, y: 192)))
        XCTAssertTrue(isBlue(pixel(in: image, x: 300, y: 200)))
        let readback = XCTAttachment(contentsOfFile: try XCTUnwrap(output)); readback.name = "PIPBG1003A-realtime-synthetic.mov"; readback.lifetime = .keepAlways; add(readback)
        // Startup audio may arrive after two synchronized video pairs. Keep
        // the first pair instead of failing or silently dropping its frame.
        let delayedAudio = try recorder("audio-start.mov", audioRoute: "back")
        for frame in 0..<2 {
            let seconds = origin + Double(frame) / 30
            delayedAudio.enqueueVideo(try sample(red, seconds), side: .front)
            delayedAudio.enqueueVideo(try sample(blue, seconds), side: .back)
            try await Task.sleep(for: .milliseconds(34))
        }
        let audioURL = root.appendingPathComponent("audio-start.wav")
        try makeWAV(at: audioURL, duration: 0.25)
        let audioAsset = AVURLAsset(url: audioURL)
        let audioTracks = try await audioAsset.loadTracks(withMediaType: .audio)
        let audioReader = try AVAssetReader(asset: audioAsset)
        let audioOutput = AVAssetReaderTrackOutput(track: try XCTUnwrap(audioTracks.first), outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false, AVLinearPCMIsNonInterleaved: false])
        audioReader.add(audioOutput); XCTAssertTrue(audioReader.startReading())
        let audioSample = try XCTUnwrap(audioOutput.copyNextSampleBuffer())
        var audioTiming = CMSampleTimingInfo()
        XCTAssertEqual(CMSampleBufferGetSampleTimingInfo(audioSample, at: 0, timingInfoOut: &audioTiming), noErr)
        audioTiming.presentationTimeStamp = CMTime(seconds: origin + 1 / 30, preferredTimescale: 60_000)
        var timedAudio: CMSampleBuffer?
        XCTAssertEqual(CMSampleBufferCreateCopyWithNewTiming(allocator: kCFAllocatorDefault, sampleBuffer: audioSample,
            sampleTimingEntryCount: 1, sampleTimingArray: &audioTiming, sampleBufferOut: &timedAudio), noErr)
        delayedAudio.enqueueAudio(try XCTUnwrap(timedAudio), routeID: "back")
        try await Task.sleep(for: .milliseconds(300))
        delayedAudio.enqueueVideo(try sample(red, origin + 2 / 30), side: .front)
        delayedAudio.enqueueVideo(try sample(blue, origin + 2 / 30), side: .back)
        let audioMovie = await delayedAudio.finish()
        XCTAssertNil(delayedAudio.failureReason, "Delayed initial audio must keep the live candidate")
        let delayedAsset = AVURLAsset(url: try XCTUnwrap(audioMovie))
        let delayedVideoTracks = try await delayedAsset.loadTracks(withMediaType: .video)
        let delayedVideo = try XCTUnwrap(delayedVideoTracks.first)
        let delayedRange = try await delayedVideo.load(.timeRange)
        let delayedAudioTracks = try await delayedAsset.loadTracks(withMediaType: .audio)
        XCTAssertEqual(delayedRange.start.seconds, 0, accuracy: 0.0001)
        XCTAssertEqual(delayedRange.duration.seconds, 3 / 30, accuracy: 0.002)
        XCTAssertEqual(delayedAudioTracks.count, 1)
        XCTAssertEqual(try XCTUnwrap(delayedAudio.hostStartSeconds), origin, accuracy: 0.0001)
        let rejected = try recorder("rejected.mov")
        rejected.enqueueVideo(try sample(red, origin), side: .front)
        rejected.enqueueVideo(try sample(blue, origin + 0.2), side: .back)
        let failed = await rejected.finish()
        XCTAssertNil(failed)
        XCTAssertNotNil(rejected.failureReason)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("rejected.mov").path))
        print("PIPBG1003A realtime=320x240@30 alongsideRawWriters=2 rawFrames=15/15 fallback=\(rejected.failureReason ?? "none") bgGPU=\(backgroundGPUGranted())")
    }

    func testPIPBG1003AFused720pCPUAndGPUBenchmark() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("PIPBG1003A-720p-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let sources = [root.appendingPathComponent("back.mov"), root.appendingPathComponent("front.mov")]
        for (index, url) in sources.enumerated() {
            let frame = try makePixelBuffer(width: 1280, height: 720)
            CIContext().render(CIImage(color: index == 0 ? .init(red: 0.1, green: 0.3, blue: 0.7) : .init(red: 0.7, green: 0.3, blue: 0.1))
                .cropped(to: .init(x: 0, y: 0, width: 1280, height: 720)), to: frame)
            try makeVideo(at: url, width: 1280, height: 720, transform: .identity, pixelBuffer: frame, frameCount: 60)
        }
        var timeline = RideTelemetryTimeline()
        timeline.append(.init(hostTimeSeconds: 100, state: .init(timestamp: Date(), latitude: 37, longitude: 127,
            speedMetersPerSecond: 10, altitudeMeters: 20, horizontalAccuracy: 3, courseDegrees: 0,
            distanceMeters: 100, gradePercent: 2, elapsedSeconds: 10)))
        let hud = RideHUDVideoCompositingContext(style: .speedometer, measurementSystem: .metric, timeline: timeline,
            commonStartSeconds: 100, layout: .init(normalizedX: 0.5, normalizedY: 0.7, scale: 1, opacity: 1), mapSnapshots: nil)
        for software in [false, true] {
            let start = ProcessInfo.processInfo.systemUptime
            let output = try await DualCapturePiPVideoProcessor(usesSoftwareRenderer: software).process(frontURL: sources[1],
                backURL: sources[0], configuration: .backMain, finalMixAudioURL: nil, metadataSnapshot: nil,
                hudContext: hud, requestedBitRate: 6_000_000)
            let elapsed = ProcessInfo.processInfo.systemUptime - start
            let asset = AVURLAsset(url: output)
            let tracks = try await asset.loadTracks(withMediaType: .video)
            let track = try XCTUnwrap(tracks.first)
            let size = try await track.load(.naturalSize), fps = try await track.load(.nominalFrameRate), duration = try await asset.load(.duration)
            XCTAssertEqual(size, CGSize(width: 1280, height: 720)); XCTAssertEqual(fps, 30, accuracy: 0.2)
            XCTAssertEqual(duration.seconds, 2, accuracy: 0.03)
            print("PIPBG1003A 720p fused PIP+HUD renderer=\(software ? "CPU" : "GPU") videoSeconds=2 encodeSeconds=\(elapsed) requestedBitrate=6000000")
        }
    }

    func testPIPBG1003AFusedUsesVideoTailInsteadOfLongerAudioAssetDuration() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("PIPBG1003A-tail-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let video = root.appendingPathComponent("video.mov"), audio = root.appendingPathComponent("audio.wav"), source = root.appendingPathComponent("source.mov")
        try makeVideo(at: video, width: 320, height: 240, transform: .identity, frameCount: 30)
        try makeWAV(at: audio, duration: 1.2)
        try await makeMovieWithDelayedAudio(videoURL: video, audioURL: audio, outputURL: source, audioStartSeconds: 0)
        let sourceDuration = try await AVURLAsset(url: source).load(.duration)
        XCTAssertGreaterThan(sourceDuration.seconds, 1.15)
        let output = try await DualCapturePiPVideoProcessor().process(frontURL: source, backURL: source,
            configuration: .backMain, finalMixAudioURL: nil, metadataSnapshot: nil)
        let duration = try await AVURLAsset(url: output).load(.duration)
        XCTAssertEqual(duration.seconds, 1, accuracy: 0.03, "Extra audio must not request nonexistent video frames")
    }

    func testPIPBG1003AFusedHUDLayoutCodecProgressAndCancellation() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("PIPBG1003A-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let back = root.appendingPathComponent("back.mov"), front = root.appendingPathComponent("front.mov")
        for (url, color) in [(back, CIColor(red: 0, green: 0, blue: 1)), (front, CIColor(red: 1, green: 0, blue: 0))] {
            let buffer = try makePixelBuffer(width: 320, height: 240)
            CIContext().render(CIImage(color: color).cropped(to: CGRect(x: 0, y: 0, width: 320, height: 240)), to: buffer)
            try makeVideo(at: url, width: 320, height: 240, transform: .identity, pixelBuffer: buffer, frameCount: 30)
        }
        let originalBytes = try [back, front].map { try Data(contentsOf: $0) }
        var layout = MultiCamPreviewConfiguration(mode: .pictureInPicture, mainPane: .back,
            pipRect: .init(x: 0.05, y: 0.05, width: 0.25, height: 0.25), pipMask: .circle)
        let firstLayout = layout
        layout.pipRect = .init(x: 0.70, y: 0.05, width: 0.25, height: 0.25)
        let layouts = [PiPVideoLayoutSample(mediaSeconds: 0, configuration: firstLayout),
                       PiPVideoLayoutSample(mediaSeconds: 0.5, configuration: layout)]
        let state = RideTelemetryState(timestamp: Date(), latitude: 37, longitude: 127, speedMetersPerSecond: 10,
            altitudeMeters: 20, horizontalAccuracy: 3, courseDegrees: 0, distanceMeters: 100,
            gradePercent: 2, elapsedSeconds: 10)
        var timeline = RideTelemetryTimeline()
        timeline.append(.init(hostTimeSeconds: 100, state: state))
        let hud = RideHUDVideoCompositingContext(style: .speedometer, measurementSystem: .metric,
            timeline: timeline, commonStartSeconds: 100,
            layout: .init(normalizedX: 0.5, normalizedY: 0.7, scale: 1, opacity: 1), mapSnapshots: nil)
        let progress = Progress(totalUnitCount: 1000)
        let start = ProcessInfo.processInfo.systemUptime
        let output = try await DualCapturePiPVideoProcessor().process(frontURL: front, backURL: back,
            configuration: firstLayout, finalMixAudioURL: nil, metadataSnapshot: nil, hudContext: hud,
            configurationTimeline: layouts, requestedBitRate: 500_000,
            onProgress: { fraction in progress.completedUnitCount = Int64(fraction * 1000) })
        let asset = AVURLAsset(url: output)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let track = try XCTUnwrap(tracks.first)
        let size = try await track.load(.naturalSize), rate = try await track.load(.nominalFrameRate)
        let descriptions = try await track.load(.formatDescriptions)
        XCTAssertEqual(size, CGSize(width: 320, height: 240))
        XCTAssertEqual(rate, 30, accuracy: 0.2)
        XCTAssertEqual(CMFormatDescriptionGetMediaSubType(try XCTUnwrap(descriptions.first)), kCMVideoCodecType_H264)
        XCTAssertEqual(progress.completedUnitCount, 1000)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.requestedTimeToleranceBefore = .zero; generator.requestedTimeToleranceAfter = .zero
        let before = try generator.copyCGImage(at: CMTime(seconds: 0.2, preferredTimescale: 30), actualTime: nil)
        let after = try generator.copyCGImage(at: CMTime(seconds: 0.8, preferredTimescale: 30), actualTime: nil)
        let leftX: CGFloat = 56, rightX: CGFloat = 264, pipY: CGFloat = 198
        XCTAssertTrue(isRed(pixel(in: before, x: leftX, y: pipY)))
        XCTAssertTrue(isBlue(pixel(in: before, x: rightX, y: pipY)))
        XCTAssertTrue(isBlue(pixel(in: after, x: leftX, y: pipY)))
        XCTAssertTrue(isRed(pixel(in: after, x: rightX, y: pipY)))
        var bytes = [UInt8](repeating: 0, count: before.width * before.height * 4)
        CIContext().render(CIImage(cgImage: before), toBitmap: &bytes, rowBytes: before.width * 4,
            bounds: CGRect(x: 0, y: 0, width: before.width, height: before.height), format: .RGBA8,
            colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
        let nonSourcePixels = stride(from: 0, to: bytes.count, by: 4).filter {
            bytes[$0 + 1] > 80 && bytes[$0] > 80
        }.count
        XCTAssertGreaterThan(nonSourcePixels, 50, "The HUD must appear in the same encoded movie")
        XCTAssertEqual(try [back, front].map { try Data(contentsOf: $0) }, originalBytes)
        let movie = XCTAttachment(contentsOfFile: output); movie.name = "PIPBG1003A-fused-hud-dynamic-layout.mov"; movie.lifetime = .keepAlways; add(movie)
        print("PIPBG1003A fused encode seconds=\(ProcessInfo.processInfo.systemUptime - start) raster=320x240 fps=\(rate) hudPixels=\(nonSourcePixels)")
        let cancelled = Task {
            try await DualCapturePiPVideoProcessor().process(frontURL: front, backURL: back,
                configuration: firstLayout, finalMixAudioURL: nil, metadataSnapshot: nil)
        }
        cancelled.cancel()
        do { _ = try await cancelled.value; XCTFail("Cancelled encoding must not publish a movie") }
        catch { XCTAssertTrue(cancelled.isCancelled) }
        XCTAssertEqual(try [back, front].map { try Data(contentsOf: $0) }, originalBytes)
    }

    func testPIPBG1003ATimelineUsesLatestPastConfiguration() {
        let times = [0.0, 0.5, 0.5, 10.0]
        let cases: [(Double, Int?)] = [(-1.0, nil), (0.0, 0), (0.499, 0), (0.5, 2), (11.0, 3)]
        for (time, expected) in cases {
            XCTAssertEqual(MediaTimelineSelection.latestIndex(sampleCount: times.count, at: time, timestamp: { times[$0] }), expected)
        }
        XCTAssertNil(MediaTimelineSelection.latestIndex(sampleCount: times.count, at: .nan, timestamp: { times[$0] }))
    }
    // RESOPT1002: Identical fixture before/after changes. WRITERCOLOR1112: this test writes to a temporary
    // folder only and never saves to the Photos library (it used to leave a red test video there), so it
    // runs the PiP + LUT export directly instead of the deferred queue's Photos save.
    func testRESOPT1002TwoSensorLUTAndPiPBenchmark() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("RESOPT1002-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let sources = [root.appendingPathComponent("back.mov"), root.appendingPathComponent("front.mov")]
        for (index, url) in sources.enumerated() {
            let buffer = try makePixelBuffer(width: 1280, height: 720)
            let color = index == 0 ? CIColor(red: 0.1, green: 0.35, blue: 0.8) : CIColor(red: 0.8, green: 0.2, blue: 0.1)
            CIContext().render(CIImage(color: color).cropped(to: CGRect(x: 0, y: 0, width: 1280, height: 720)), to: buffer)
            try makeVideo(at: url, width: 1280, height: 720, transform: .identity, pixelBuffer: buffer, frameCount: 60)
        }
        let originalBytes = try sources.map { try Data(contentsOf: $0) }
        let items = try await CameraLUTLibrary().load()
        let lut = try XCTUnwrap(items.first { $0.id == "shotguide-maldives_vivid" })
        let configuration = MultiCamPreviewConfiguration(mode: .pictureInPicture, mainPane: .back,
            pipRect: MultiCamPreviewNormalizedRect(x: 0.1, y: 0.1, width: 0.35, height: 0.35), pipMask: .circle)
        for iteration in 0..<4 {
            var row = CameraPerformanceProbe.environment()
            let began = ProcessInfo.processInfo.systemUptime
            let output = try await DualCapturePiPVideoProcessor(usesSoftwareRenderer: false).process(
                frontURL: sources[1], backURL: sources[0], configuration: configuration,
                finalMixAudioURL: nil, metadataSnapshot: nil, look: lut, lookIntensity: 1)
            defer { try? FileManager.default.removeItem(at: output) }
            row["iteration"] = String(iteration)
            row["elapsed_ms"] = String((ProcessInfo.processInfo.systemUptime - began) * 1000)
            row["end_thermal"] = String(ProcessInfo.processInfo.thermalState.rawValue)
            row["end_peak_rss_bytes"] = CameraPerformanceProbe.environment()["peak_rss_bytes"]
            let asset = AVURLAsset(url: output)
            let tracks = try await asset.loadTracks(withMediaType: .video)
            let duration = try await asset.load(.duration)
            XCTAssertEqual(tracks.count, 1)
            XCTAssertEqual(duration.seconds, 2, accuracy: 0.05)
            XCTAssertEqual(try sources.map { try Data(contentsOf: $0) }, originalBytes)
            print("RESOPT1002 benchmark " + String(decoding: try JSONEncoder().encode(row), as: UTF8.self))
        }
    }

    func testRESOPT1002RecoveryCompletionCanBeReadByForegroundCaller() async throws {
        let authorization = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        try XCTSkipUnless(authorization == .authorized || authorization == .limited, "Requires Photos access")
        let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                  appropriateFor: nil, create: true)
        let directory = support.appendingPathComponent("ShotGuide/RESOPT1002-recovery-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appendingPathComponent("source.mov")
        try makeVideo(at: source, width: 160, height: 120, transform: .identity)
        let bytes = try Data(contentsOf: source)
        let job = DeferredCaptureJob(directory: directory, originalVideoURLs: [source], completesCompositionInForeground: true)
        try await DeferredCaptureProcessing.shared.enqueue(job)
        await DeferredCaptureProcessing.shared.processPendingPriority()
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appendingPathComponent("deferred-processing.json").path))
        let result = try await DeferredCaptureProcessing.shared.processPriority(jobID: job.id)
        XCTAssertEqual(result.urls.count, 1)
        XCTAssertEqual(result.photoLibraryIdentifiers.count, 1)
        XCTAssertEqual(PHAsset.fetchAssets(withLocalIdentifiers: result.photoLibraryIdentifiers, options: nil).count, 1)
        let originals = try await DeferredCaptureProcessing.shared.saveOriginals(jobID: job.id)
        XCTAssertEqual(originals, result.photoLibraryIdentifiers)
        XCTAssertEqual(try Data(contentsOf: source), bytes)
    }

    func testRESOPT1002ParallelExportYieldsToRecordingAndRecovers() async throws {
        let authorization = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        try XCTSkipUnless(authorization == .authorized || authorization == .limited, "Requires Photos access")
        try XCTSkipUnless(ProcessInfo.processInfo.thermalState == .nominal, "Parallel admission requires nominal thermal state")
        let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                  appropriateFor: nil, create: true)
        let directory = support.appendingPathComponent("ShotGuide/RESOPT1002-yield-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appendingPathComponent("source.mov")
        let buffer = try makePixelBuffer(width: 1280, height: 720)
        CIContext().render(CIImage(color: CIColor(red: 0.2, green: 0.4, blue: 0.8))
            .cropped(to: CGRect(x: 0, y: 0, width: 1280, height: 720)), to: buffer)
        try makeVideo(at: source, width: 1280, height: 720, transform: .identity, pixelBuffer: buffer, frameCount: 180)
        let secondSource = directory.appendingPathComponent("second.mov")
        try FileManager.default.copyItem(at: source, to: secondSource)
        let bytes = try Data(contentsOf: source)
        let items = try await CameraLUTLibrary().load()
        let lut = try XCTUnwrap(items.first { $0.id == "shotguide-maldives_vivid" })
        let job = DeferredCaptureJob(directory: directory, originalVideoURLs: [source, secondSource], lutCube: lut.cube,
                                    completesCompositionInForeground: true)
        try await DeferredCaptureProcessing.shared.enqueue(job)
        let processing = Task { try await DeferredCaptureProcessing.shared.processPriority(jobID: job.id) }
        let scratch = directory.appendingPathComponent(".scratch")
        var admitted = false
        for _ in 0..<500 {
            let contents = (try? FileManager.default.contentsOfDirectory(at: scratch, includingPropertiesForKeys: nil)) ?? []
            if contents.count >= 2 { admitted = true; break }
            try await Task.sleep(for: .milliseconds(10))
        }
        guard admitted else {
            processing.cancel()
            _ = try? await processing.value
            throw XCTSkip("Runtime policy did not admit two independent exports")
        }
        try await Task.sleep(for: .milliseconds(100))
        let owner = NSObject()
        CameraProcessingActivity.shared.setRecording(true, owner: ObjectIdentifier(owner))
        defer { CameraProcessingActivity.shared.setRecording(false, owner: ObjectIdentifier(owner)) }
        // QUEUEHOLD1102: a running export holds still while the camera records and carries on from the same frame
        // afterwards, instead of being cancelled and started over. TOPFMT1115: the old expectation (a thrown
        // resourceConstrained while recording) hung here on iPhone 18, where both exports are admitted.
        try await Task.sleep(for: .seconds(1))
        let journal = directory.appendingPathComponent("deferred-processing.json")
        let held = try JSONDecoder().decode(DeferredCaptureJob.self, from: Data(contentsOf: journal))
        XCTAssertFalse(held.priorityCompleted, "No export may finish while the camera records")
        XCTAssertFalse(held.photoIdentifiers.isEmpty, "Original Photos save remains durable")
        XCTAssertEqual(try Data(contentsOf: source), bytes)
        CameraProcessingActivity.shared.setRecording(false, owner: ObjectIdentifier(owner))
        let recovered: (urls: [URL], photoLibraryIdentifiers: [String])
        do {
            recovered = try await processing.value
        } catch DeferredCaptureProcessing.ProcessingError.resourceConstrained {
            // A stage that cannot hold still (no export running at that moment) gives way and resumes from its checkpoint.
            recovered = try await DeferredCaptureProcessing.shared.processPriority(jobID: job.id)
        }
        XCTAssertEqual(recovered.urls.count, 2)
        XCTAssertEqual(recovered.photoLibraryIdentifiers.count, 2)
        XCTAssertEqual(PHAsset.fetchAssets(withLocalIdentifiers: recovered.photoLibraryIdentifiers, options: nil).count, 2)
        XCTAssertEqual(try Data(contentsOf: source), bytes)
        XCTAssertEqual(try Data(contentsOf: secondSource), bytes)
        print("RESOPT1002 recording yield and recovery passed")
    }

    // CRAUTO1002: Exercise the actual foreground queue and read the Photos copy,
    // using synthetic camera colors so the test never films the user's surroundings.
    func testCRAUTO1002CreatorPiPSavesToPhotosWithoutIdlePass() async throws {
        let authorization = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        try XCTSkipUnless(authorization == .authorized || authorization == .limited,
                          "Requires granted Photos access for real save/readback")
        let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                  appropriateFor: nil, create: true)
        let directory = support.appendingPathComponent("ShotGuide/CRAUTO1002-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let back = directory.appendingPathComponent("back.mov")
        let front = directory.appendingPathComponent("front.mov")
        for (url, color) in [(back, CIColor(red: 0, green: 0, blue: 1)),
                             (front, CIColor(red: 1, green: 0, blue: 0))] {
            let buffer = try makePixelBuffer(width: 160, height: 120)
            CIContext().render(CIImage(color: color).cropped(to: CGRect(x: 0, y: 0, width: 160, height: 120)), to: buffer)
            try makeVideo(at: url, width: 160, height: 120, transform: .identity, pixelBuffer: buffer, frameCount: 15)
        }
        let originalBytes = try [back, front].map { try Data(contentsOf: $0) }
        let job = DeferredCaptureJob(directory: directory, originalVideoURLs: [back, front],
            completesCompositionInForeground: true,
            pipConfiguration: MultiCamPreviewConfiguration(mode: .pictureInPicture, mainPane: .back,
                pipRect: MultiCamPreviewNormalizedRect(x: 0.1, y: 0.1, width: 0.35, height: 0.35), pipMask: .circle),
            denoise: false)
        try await DeferredCaptureProcessing.shared.enqueue(job)
        let processed = try await DeferredCaptureProcessing.shared.processPriority(jobID: job.id)
        // RESOPT1002: A foreground caller arriving after recovery retired the journal
        // must receive the same complete composition, without a second Photos save.
        let repeated = try await DeferredCaptureProcessing.shared.processPriority(jobID: job.id)
        XCTAssertEqual(repeated.urls, processed.urls)
        XCTAssertEqual(repeated.photoLibraryIdentifiers, processed.photoLibraryIdentifiers)
        XCTAssertEqual(processed.urls.count, 1, "Foreground completion must return the PiP composite")
        XCTAssertEqual(processed.photoLibraryIdentifiers.count, 1)
        XCTAssertEqual(try [back, front].map { try Data(contentsOf: $0) }, originalBytes)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appendingPathComponent("deferred-processing.json").path))
        let asset = try XCTUnwrap(PHAsset.fetchAssets(withLocalIdentifiers: processed.photoLibraryIdentifiers, options: nil).firstObject)
        let resource = try XCTUnwrap(PHAssetResource.assetResources(for: asset).first { $0.type == .video })
        let savedCopy = directory.appendingPathComponent("photos-readback.mov")
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = false
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            PHAssetResourceManager.default().writeData(for: resource, toFile: savedCopy, options: options) { error in
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume() }
            }
        }
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: savedCopy))
        generator.appliesPreferredTrackTransform = true
        let image = try generator.copyCGImage(at: .zero, actualTime: nil)
        var pixels = [UInt8](repeating: 0, count: image.width * image.height * 4)
        CIContext().render(CIImage(cgImage: image), toBitmap: &pixels, rowBytes: image.width * 4,
            bounds: CGRect(x: 0, y: 0, width: image.width, height: image.height), format: .RGBA8,
            colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
        var red = 0
        var blue = 0
        for offset in stride(from: 0, to: pixels.count, by: 4) {
            if pixels[offset] > 180 && pixels[offset + 2] < 80 { red += 1 }
            if pixels[offset + 2] > 180 && pixels[offset] < 80 { blue += 1 }
        }
        XCTAssertGreaterThan(red, 100, "Front PiP must be visible in the Photos copy")
        XCTAssertGreaterThan(blue, 100, "Back camera must be visible in the Photos copy")
        let attachment = XCTAttachment(contentsOfFile: savedCopy)
        attachment.name = "CRAUTO1002-Photos-PiP-readback.mov"
        attachment.lifetime = .keepAlways
        add(attachment)
        print("CRAUTO1002 Photos readback \(image.width)x\(image.height) red=\(red) blue=\(blue) assets=\(processed.photoLibraryIdentifiers)")
    }

    func testLAND432801LeveledVideoKeepsUprightPixelsAndLocksOnlyCropShape() {
        for locked in [CameraInterfaceOrientation.portrait, .portraitUpsideDown, .landscapeLeft, .landscapeRight] {
            var settings = ShotGuideCaptureSettings.default
            settings.mode = .video
            settings.horizonLockMode = .lock360
            settings.horizonLockCaptureOrientation = locked
            settings.videoCaptureFraming = .automatic
            XCTAssertEqual(settings.uprightHorizonVideoRotationDegrees, 90)
            XCTAssertEqual(settings.forcesLandscapeVideoOutput, locked.isLandscape)
            settings.videoCaptureFraming = .landscape
            XCTAssertTrue(settings.forcesLandscapeVideoOutput)
            let source = CGSize(width: 1230, height: 2188)
            let crop = VideoFramingGeometry.cropRect(source: source, ratio: 4.0 / 3.0)
            XCTAssertEqual(crop.size, CGSize(width: 1230, height: 922))
            XCTAssertTrue(CGRect(origin: .zero, size: source).contains(crop))
            for applied in [0.0, 90.0, 180.0, 270.0] {
                let residual = TimeLapseRotationPolicy.residualRotationDegrees(
                    capture: settings.uprightHorizonVideoRotationDegrees!, applied: applied, mirrored: false)
                XCTAssertEqual((residual + applied).truncatingRemainder(dividingBy: 360), 90)
            }
        }
        var settings = ShotGuideCaptureSettings.default
        settings.mode = .cinematic
        settings.horizonLockMode = .lock360
        settings.horizonLockCaptureOrientation = .landscapeRight
        XCTAssertEqual(settings.uprightHorizonVideoRotationDegrees, 90)
        XCTAssertTrue(settings.forcesLandscapeVideoOutput)
        settings.horizonLockCaptureOrientation = .portrait
        settings.videoCaptureFraming = .landscape
        XCTAssertFalse(settings.forcesLandscapeVideoOutput,
                       "The Video-only framing preference must not alter Cinematic's locked pose")
        settings.mode = .video
        settings.horizonLockMode = .off
        XCTAssertNil(settings.uprightHorizonVideoRotationDegrees)
    }

    func testCROPINIT28PhotoPlanUsesNativeExactOrLargerMatchingAspect() {
        let native = [CMVideoDimensions(width: 4032, height: 3024),
                      CMVideoDimensions(width: 1920, height: 1080),
                      CMVideoDimensions(width: 3840, height: 2160)]
        let exact = MultiPhotoCaptureService.selectPhotoDimensions(
            native, requested: .init(width: 1920, height: 1080),
            preferLowestCost: false, maximumPixelCount: nil)
        XCTAssertEqual(exact?.width, 1920)
        XCTAssertEqual(exact?.height, 1080)
        let larger = MultiPhotoCaptureService.selectPhotoDimensions(
            native, requested: .init(width: 2560, height: 1440),
            preferLowestCost: false, maximumPixelCount: 2560 * 1440)
        XCTAssertEqual(larger?.width, 3840)
        XCTAssertEqual(larger?.height, 2160)
    }

    func testCROPINIT28PhotoPlanPreservesCaptureBudgetFallback() {
        let native = [CMVideoDimensions(width: 4032, height: 3024),
                      CMVideoDimensions(width: 1920, height: 1080)]
        let limited = MultiPhotoCaptureService.selectPhotoDimensions(
            native, requested: nil, preferLowestCost: false, maximumPixelCount: 3_000_000)
        XCTAssertEqual(limited?.width, 1920)
        XCTAssertNil(MultiPhotoCaptureService.selectPhotoDimensions(
            [], requested: .init(width: 4032, height: 3024),
            preferLowestCost: false, maximumPixelCount: nil))
    }

    func testPreviewCopyCadenceThrottlesOnlyUnownedPreviewBuffers() {
        let serious = CameraPreviewProcessingCadence.resolve(
            thermalState: .serious,
            lowPowerMode: false
        )
        var activeCadence: CameraPreviewProcessingCadence?
        var nextEligibleUptime: TimeInterval?
        var delivered = 0
        var skipped = 0

        for index in 0..<300 {
            let accepted = CameraPreviewFrameCopyPolicy.thermalLimitedPreview.shouldCopyBuffer(
                isAppOwnedBuffer: false,
                cadence: serious,
                at: Double(index) / 30,
                activeCadence: &activeCadence,
                nextEligibleUptime: &nextEligibleUptime
            )
            if accepted {
                delivered += 1
            } else {
                skipped += 1
            }
        }

        XCTAssertEqual(delivered, 240)
        XCTAssertEqual(300, delivered + skipped)

        var ownedNextEligibleUptime: TimeInterval?
        for index in 0..<300 {
            XCTAssertTrue(CameraPreviewFrameCopyPolicy.thermalLimitedPreview.shouldCopyBuffer(
                isAppOwnedBuffer: true,
                cadence: serious,
                at: Double(index) / 30,
                activeCadence: &activeCadence,
                nextEligibleUptime: &ownedNextEligibleUptime
            ))
        }
        XCTAssertNil(ownedNextEligibleUptime)

        var fullRateNextEligibleUptime: TimeInterval?
        for index in 0..<300 {
            XCTAssertTrue(CameraPreviewFrameCopyPolicy.fullRate.shouldCopyBuffer(
                isAppOwnedBuffer: false,
                cadence: serious,
                at: Double(index) / 30,
                activeCadence: &activeCadence,
                nextEligibleUptime: &fullRateNextEligibleUptime
            ))
        }
        XCTAssertNil(fullRateNextEligibleUptime)

        let critical = CameraPreviewProcessingCadence.resolve(
            thermalState: .critical,
            lowPowerMode: false
        )
        var transitionedCadence: CameraPreviewProcessingCadence? = serious
        var transitionedDeadline: TimeInterval? = 20.2
        XCTAssertTrue(CameraPreviewFrameCopyPolicy.thermalLimitedPreview.shouldCopyBuffer(
            isAppOwnedBuffer: false,
            cadence: critical,
            at: 20,
            activeCadence: &transitionedCadence,
            nextEligibleUptime: &transitionedDeadline
        ))
        XCTAssertFalse(CameraPreviewFrameCopyPolicy.thermalLimitedPreview.shouldCopyBuffer(
            isAppOwnedBuffer: false,
            cadence: critical,
            at: 20 + 1.0 / 30,
            activeCadence: &transitionedCadence,
            nextEligibleUptime: &transitionedDeadline
        ))
    }

    @MainActor
    func testAPPREF0908AnalysisRejectsQueuedFrameFromPreviousDriver() throws {
        let driverA = CameraSensorDriver()
        let driverB = CameraSensorDriver()
        let view = CameraAnalysisOverlayView(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        view.configure(
            sensorDriver: driverA,
            visibleAspectRatio: 0.75,
            rotationAngle: 90,
            histogramEnabled: true,
            zebraEnabled: false,
            focusPeakingEnabled: false,
            waveformEnabled: false,
            rgbParadeEnabled: false,
            vectorscopeEnabled: false
        )
        view.layoutIfNeeded()
        // SCOPES1030 moved the histogram from shape layers on this view to a scope widget fed by
        // `AnalysisScopeStore`; the analysis this view publishes is that store's snapshot.
        let store = AnalysisScopeStore.shared
        store.snapshot = nil
        defer { store.snapshot = nil }
        XCTAssertNil(store.snapshot)

        let source = try makePixelBuffer(width: 16, height: 16)
        var formatDescription: CMVideoFormatDescription?
        XCTAssertEqual(CMVideoFormatDescriptionCreateForImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: source,
            formatDescriptionOut: &formatDescription
        ), noErr)
        let format = try XCTUnwrap(formatDescription)
        let output = AVCaptureVideoDataOutput()
        let connection = AVCaptureConnection(inputPorts: [], output: output)
        let cadence = CameraPreviewProcessingCadence.resolve(
            thermalState: ProcessInfo.processInfo.thermalState,
            lowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled
        )

        func send(_ driver: CameraSensorDriver, index: Int) throws {
            var timing = CMSampleTimingInfo(
                duration: CMTime(value: 1, timescale: 30),
                presentationTimeStamp: CMTime(value: Int64(index), timescale: 30),
                decodeTimeStamp: .invalid
            )
            var sample: CMSampleBuffer?
            XCTAssertEqual(CMSampleBufferCreateReadyWithImageBuffer(
                allocator: kCFAllocatorDefault,
                imageBuffer: source,
                formatDescription: format,
                sampleTiming: &timing,
                sampleBufferOut: &sample
            ), noErr)
            driver.captureOutput(output, didOutput: try XCTUnwrap(sample), from: connection)
            Thread.sleep(forTimeInterval: cadence.minimumFrameInterval + 0.01)
        }

        for index in 0...cadence.analysisSampleStride {
            try send(driverA, index: index)
        }
        view.configure(
            sensorDriver: driverB,
            visibleAspectRatio: 0.75,
            rotationAngle: 90,
            histogramEnabled: true,
            zebraEnabled: false,
            focusPeakingEnabled: false,
            waveformEnabled: false,
            rgbParadeEnabled: false,
            vectorscopeEnabled: false
        )
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        XCTAssertNil(store.snapshot, "A's queued analysis must not publish after switching to B")

        for index in 0...cadence.analysisSampleStride {
            try send(driverB, index: index)
        }
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        XCTAssertNotNil(store.snapshot, "B's analysis must still publish")
        view.disconnect()
    }

    func testAPPREF0908PreviewPoolBoundsRetentionAndRecovers() throws {
        let driver = CameraSensorDriver(bufferLimit: 6)
        driver.prepareBufferPool(width: 16, height: 16, pixelFormatType: kCVPixelFormatType_32BGRA)
        let source = try makePixelBuffer(width: 16, height: 16)
        var description: CMVideoFormatDescription?
        XCTAssertEqual(CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault,
            imageBuffer: source, formatDescriptionOut: &description), noErr)
        let format = try XCTUnwrap(description)
        let output = AVCaptureVideoDataOutput()
        let connection = AVCaptureConnection(inputPorts: [], output: output)
        var retained: [CVPixelBuffer] = []
        let handler = driver.addLiveFrameHandler { buffer, _ in retained.append(buffer) }
        defer { driver.removeLiveFrameHandler(handler) }
        func send(_ index: Int) throws {
            var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 30),
                presentationTimeStamp: CMTime(value: Int64(index), timescale: 30), decodeTimeStamp: .invalid)
            var sample: CMSampleBuffer?
            XCTAssertEqual(CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault,
                imageBuffer: source, formatDescription: format, sampleTiming: &timing,
                sampleBufferOut: &sample), noErr)
            driver.captureOutput(output, didOutput: try XCTUnwrap(sample), from: connection)
        }
        for index in 0..<7 { try send(index) }
        XCTAssertEqual(retained.count, 7)
        try send(7)
        XCTAssertEqual(retained.count, 7, "Retained GPU frames must not bypass the pool limit")
        let before = driver.frameProgress().sequence
        retained.removeFirst()
        try send(8)
        XCTAssertEqual(driver.frameProgress().sequence, before + 1, "Releasing a frame must resume delivery")
    }

    func testLOG11O1005PreviewPoolReservesConsumerFramesAndKeepsItsBound() throws {
        let driver = CameraSensorDriver(bufferLimit: 6)
        driver.prepareBufferPool(width: 16, height: 16, pixelFormatType: kCVPixelFormatType_32BGRA)
        XCTAssertTrue(driver.bufferPoolReadbackValue.contains("maximum=8"))
        let source = try makePixelBuffer(width: 16, height: 16)
        CVPixelBufferLockBaseAddress(source, [])
        if let address = CVPixelBufferGetBaseAddress(source) {
            memset(address, 37, CVPixelBufferGetBytesPerRow(source) * CVPixelBufferGetHeight(source))
        }
        CVPixelBufferUnlockBaseAddress(source, [])
        var description: CMVideoFormatDescription?
        XCTAssertEqual(CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault,
            imageBuffer: source, formatDescriptionOut: &description), noErr)
        let format = try XCTUnwrap(description)
        let output = AVCaptureVideoDataOutput()
        let connection = AVCaptureConnection(inputPorts: [], output: output)
        var retained: [CVPixelBuffer] = []
        let handler = driver.addLiveFrameHandler(retainedBufferAllowance: 5) { buffer, _ in
            retained.append(buffer)
        }
        XCTAssertTrue(driver.bufferPoolReadbackValue.contains("maximum=13"))
        XCTAssertTrue(driver.bufferPoolReadbackValue.contains("preallocated=1"),
                      "Reserving a bounded lease must not preallocate more surfaces")
        func send(_ index: Int) throws {
            var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 30),
                presentationTimeStamp: CMTime(value: Int64(index), timescale: 30), decodeTimeStamp: .invalid)
            var sample: CMSampleBuffer?
            XCTAssertEqual(CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault,
                imageBuffer: source, formatDescription: format, sampleTiming: &timing,
                sampleBufferOut: &sample), noErr)
            driver.captureOutput(output, didOutput: try XCTUnwrap(sample), from: connection)
        }
        for index in 0..<12 { try send(index) }
        XCTAssertEqual(retained.count, 12, "Portrait consumer leases need room beyond recent history")
        XCTAssertEqual(driver.copyMetricsSnapshot().allocationFailures, 0)
        for buffer in retained {
            XCTAssertEqual(CVPixelBufferGetWidth(buffer), 16)
            XCTAssertEqual(CVPixelBufferGetHeight(buffer), 16)
            CVPixelBufferLockBaseAddress(buffer, .readOnly)
            XCTAssertEqual(CVPixelBufferGetBaseAddress(buffer)?.load(as: UInt8.self), 37)
            CVPixelBufferUnlockBaseAddress(buffer, .readOnly)
        }
        try send(12)
        XCTAssertEqual(retained.count, 12, "A stalled consumer still cannot allocate without a bound")
        XCTAssertEqual(driver.copyMetricsSnapshot().allocationFailures, 1)
        let sequence = driver.frameProgress().sequence
        driver.removeLiveFrameHandler(handler)
        retained.removeAll()
        XCTAssertTrue(driver.bufferPoolReadbackValue.contains("maximum=8"))
        XCTAssertEqual(driver.frameProgress().sequence, sequence,
                       "Changing consumer budget must not discard the live pool/history")
        try send(13)
        XCTAssertEqual(driver.frameProgress().sequence, sequence + 1)
    }

    func testMCLOG0910MultiCamPreviewPoolProvidesRoomForSoftwarePreview() throws {
        let driver = CameraSensorDriver(bufferLimit: 1)
        driver.prepareBufferPool(width: 16, height: 16, pixelFormatType: kCVPixelFormatType_32BGRA)
        let source = try makePixelBuffer(width: 16, height: 16)
        var description: CMVideoFormatDescription?
        XCTAssertEqual(CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault,
            imageBuffer: source, formatDescriptionOut: &description), noErr)
        let format = try XCTUnwrap(description)
        let output = AVCaptureVideoDataOutput()
        let connection = AVCaptureConnection(inputPorts: [], output: output)
        var retained: [CVPixelBuffer] = []
        let handler = driver.addLiveFrameHandler { buffer, _ in retained.append(buffer) }
        defer { driver.removeLiveFrameHandler(handler) }
        for index in 0..<5 {
            var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 30),
                presentationTimeStamp: CMTime(value: Int64(index), timescale: 30), decodeTimeStamp: .invalid)
            var sample: CMSampleBuffer?
            XCTAssertEqual(CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault,
                imageBuffer: source, formatDescription: format, sampleTiming: &timing,
                sampleBufferOut: &sample), noErr)
            driver.captureOutput(output, didOutput: try XCTUnwrap(sample), from: connection)
        }
        XCTAssertEqual(retained.count, 5, "A MultiCam LUT renderer must have room for its in-flight and latest frames")
    }

    func testMCFRZ0909PreviewDeliveryResumesWithExistingConsumer() throws {
        let driver = CameraSensorDriver(bufferLimit: 1)
        let source = try makePixelBuffer(width: 16, height: 16)
        var description: CMVideoFormatDescription?
        XCTAssertEqual(CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault,
            imageBuffer: source, formatDescriptionOut: &description), noErr)
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 30),
            presentationTimeStamp: .zero, decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        XCTAssertEqual(CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault,
            imageBuffer: source, formatDescription: try XCTUnwrap(description), sampleTiming: &timing,
            sampleBufferOut: &sample), noErr)
        let frame = try XCTUnwrap(sample)
        let output = AVCaptureVideoDataOutput()
        let connection = AVCaptureConnection(inputPorts: [], output: output)
        var received = 0
        let handler = driver.addLiveFrameHandler { _, _ in received += 1 }
        defer { driver.removeLiveFrameHandler(handler) }
        for enabled in [false, true, false, true] {
            driver.setFrameDeliveryEnabled(enabled)
            let before = received
            driver.captureOutput(output, didOutput: frame, from: connection)
            XCTAssertEqual(received, before + (enabled ? 1 : 0))
        }
        XCTAssertEqual(received, 2, "The retained preview consumer must resume after LUT delivery is enabled")
    }

    func testLUTSET0908BundledLooksAreCompleteAndDistinct() async throws {
        let items = try await CameraLUTLibrary().load().filter { !$0.isUserImported }
        // LUTSTEP1111: the high-performance looks are listed only on a phone that runs them (iPhone 18 class).
        let highPerformance: Set<String> = ["Athens", "Edinburgh", "London", "Seville", "Marseille"]
        let expected = ["Seoul", "Jeju", "Sokcho", "Sapporo", "Otaru", "Santorini", "Copenhagen", "Bangkok", "Jeonju", "Gangneung", "Rome", "Paris", "Havana", "Marrakech", "Geoje", "Suncheon", "Los Angeles", "Miami", "Prague", "Tokyo", "Hanoi", "Kyoto", "Zurich", "Barcelona", "Budapest", "Bali", "Sydney", "Mokpo", "Gyeongju", "Yeosu", "Gunsan", "Maldives", "Nice", "Oslo", "Helsinki", "Stockholm", "Tromso", "Chuncheon", "Pohang", "Berlin", "Dublin", "Vienna", "Istanbul", "Reykjavik", "Athens", "Edinburgh", "London", "Singapore", "Amsterdam", "Dubai", "Las Vegas", "Seville", "Marseille", "Brussels", "Rio", "Florence", "Mumbai", "Mexico City", "Montreal", "Porto", "Manila", "Naples", "Cape Town", "New York"]
            .filter { CameraLUTHighPerformance.isEnabled || !highPerformance.contains($0) }
        XCTAssertEqual(Array(items.map(\.name).dropFirst().prefix(expected.count)), expected)
        XCTAssertEqual(items.last?.id, CameraLUTRecipe.customIdentifier, "Custom, the look the user tunes, comes last")
        XCTAssertEqual(items.first?.id, "identity")
        let colorSpace = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let swatches = [(0.18, 0.18, 0.18), (0.65, 0.42, 0.30), (0.15, 0.40, 0.65), (0.25, 0.55, 0.20)]
        var signatures: [[UInt8]] = []
        for item in items {
            // REVIEW1111: a look that is a formula alone (Kyoto, Zurich, Jeju…) carries a 2³ cube that only names it.
            let formulaOnly = CameraLUTRecipe.recipe(forIdentifier: item.id)?.replacesCube == true
                || item.id == CameraLUTRecipe.customIdentifier
            if !item.isIdentity, !formulaOnly { XCTAssertEqual(item.cube.descriptor.size, 33, item.name) }
            let data = try XCTUnwrap(CameraLUTRenderer.prepareCubeData(for: item))
            var signature: [UInt8] = []
            for (r, g, b) in swatches {
                let source = CIImage(color: CIColor(red: r, green: g, blue: b))
                    .cropped(to: CGRect(x: 0, y: 0, width: 1, height: 1))
                let output = try XCTUnwrap(CameraLUTRenderer.filteredImage(source, item: item,
                    intensity: 1, colorSpace: colorSpace, preparedCubeData: data))
                let zero = try XCTUnwrap(CameraLUTRenderer.filteredImage(source, item: item,
                    intensity: 0, colorSpace: colorSpace, preparedCubeData: data))
                XCTAssertEqual(try pixel(from: zero, at: .zero), try pixel(from: source, at: .zero))
                signature += try pixel(from: output, at: .zero)
            }
            // LUTRECIPE1102: Custom starts from the user's own settings (neutral by default), so it may match identity.
            if item.id != CameraLUTRecipe.customIdentifier {
                XCTAssertFalse(signatures.contains(signature), "Duplicate look: \(item.name)")
            }
            signatures.append(signature)
        }
    }

    func testPORLIT0908PortraitLightingEffectsUseDepthAndIntensity() throws {
        let left = CIImage(color: CIColor(red: 0.75, green: 0.16, blue: 0.10))
            .cropped(to: CGRect(x: 0, y: 0, width: 32, height: 32))
        let right = CIImage(color: CIColor(red: 0.10, green: 0.20, blue: 0.75))
            .cropped(to: CGRect(x: 32, y: 0, width: 32, height: 32))
        let source = right.composited(over: left)
        let depth = try makePortraitDepthBuffer(width: 64, height: 32)

        let zero = PortraitLightingRenderer.render(
            image: source,
            effect: .stage,
            intensity: 0,
            depthPixelBuffer: depth
        )
        XCTAssertFalse(zero.status.applied)
        XCTAssertEqual(try pixel(from: zero.image, at: CGPoint(x: 8, y: 8)),
                       try pixel(from: source, at: CGPoint(x: 8, y: 8)))

        for effect in PortraitLightingEffect.allCases.dropFirst() {
            let result = PortraitLightingRenderer.render(
                image: source,
                effect: effect,
                intensity: 1,
                depthPixelBuffer: depth
            )
            XCTAssertTrue(result.status.applied, effect.rawValue)
            XCTAssertEqual(result.status.maskSource, .depth)
            XCTAssertNil(result.status.unavailableReason)
            XCTAssertNotEqual(
                try pixel(from: result.image, at: CGPoint(x: 8, y: 8)),
                try pixel(from: source, at: CGPoint(x: 8, y: 8)),
                effect.rawValue
            )
        }
    }

    func testPORLIT0908PreviewAndSaveShareDepthMask() throws {
        let source = CIImage(color: CIColor(red: 0.6, green: 0.3, blue: 0.2))
            .cropped(to: CGRect(x: 0, y: 0, width: 64, height: 32))
        let depth = try makePortraitDepthBuffer(width: 64, height: 32)
        let background = try XCTUnwrap(CameraMaskCompositor.depthBackgroundMask(
            CIImage(cvPixelBuffer: depth), threshold: 0.5, isDisparity: false, to: source.extent))
        for effect in PortraitLightingEffect.allCases {
            let saved = PortraitLightingRenderer.render(image: source, effect: effect, intensity: 0.7, depthPixelBuffer: depth)
            let preview = PortraitLightingRenderer.render(image: source, effect: effect, intensity: 0.7,
                personMask: background.applyingFilter("CIColorInvert"))
            for x in [8, 30, 34, 56] {
                XCTAssertEqual(try pixel(from: saved.image, at: CGPoint(x: x, y: 16)),
                               try pixel(from: preview.image, at: CGPoint(x: x, y: 16)), effect.rawValue)
            }
        }
    }

    func testPORLIT0908NativeFallbackReportsUnavailableReason() throws {
        let invalid = PortraitLightingRenderer.render(
            image: CIImage.empty(),
            effect: .studio,
            intensity: 1
        )
        XCTAssertFalse(invalid.status.applied)
        XCTAssertEqual(invalid.status.unavailableReason, .invalidSource)

        let sourceData = try makePlainJPEG()
        let raw = PortraitLightingRenderer.render(
            imageData: sourceData,
            effect: .studio,
            intensity: 1,
            codec: .raw
        )
        XCTAssertEqual(raw.data, sourceData)
        XCTAssertEqual(raw.status.unavailableReason, .unsupportedCodec)
    }


    // PORFIX1003: exercise the still-photo PNG matte and codec boundary, not
    // only the in-memory lighting filter. The opaque subject must retain shadows.
    func testPORFIX1003HighKeyMonoPreservesShadowDetailInJPEGAndHEIF() throws {
        let extent = CGRect(x: 0, y: 0, width: 96, height: 64)
        let source = portraitIntegritySource(extent: extent)
        let sourceData = try portraitIntegrityPNG(source)
        let matte = portraitIntegrityMatte(extent: extent)
        let matteData = try portraitIntegrityPNG(matte)
        for codec in [CapturePhotoCodec.jpeg, .heif] {
            let result = PortraitLightingRenderer.renderPortraitPhoto(imageData: sourceData,
                apertureFNumber: nil, effect: .highKeyMono, intensity: 1,
                portraitEffectsMatteData: matteData, codec: codec)
            XCTAssertTrue(result.status.applied)
            XCTAssertEqual(result.status.maskSource, .portraitEffectsMatte)
            XCTAssertFalse(result.backgroundBlurApplied)
            let decoded = try XCTUnwrap(CIImage(data: result.data, options: [.applyOrientationProperty: true]))
            XCTAssertEqual(decoded.extent.size, extent.size)
            let subject = try pixel(from: decoded, at: CGPoint(x: 16, y: 32))
            let background = try pixel(from: decoded, at: CGPoint(x: 80, y: 32))
            XCTAssertGreaterThan(subject[0], 40, "High-key must lift dark hair/skin instead of clipping it to black")
            XCTAssertLessThan(subject[0], 90, "Subject shadow detail must remain distinct from the bright background")
            XCTAssertGreaterThan(background[0], 170)
            XCTAssertEqual(Double(subject[0]), Double(subject[1]), accuracy: 2)
            XCTAssertEqual(Double(subject[1]), Double(subject[2]), accuracy: 2)
            let imageSource = try XCTUnwrap(CGImageSourceCreateWithData(result.data as CFData, nil))
            let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(imageSource, 0, nil) as? [String: Any])
            XCTAssertEqual((properties[kCGImagePropertyOrientation as String] as? NSNumber)?.intValue, 1)
        }
    }

    func testPORFIX1003OrientedPhotoAndUprightMatteStayAligned() throws {
        let extent = CGRect(x: 0, y: 0, width: 96, height: 64)
        let sourceData = try portraitIntegrityPNG(portraitIntegritySource(extent: extent), orientation: 6)
        // AVCapturePhoto's matte is already oriented before it is persisted.
        let matte = portraitIntegrityMatte(extent: extent).oriented(.right)
        let result = PortraitLightingRenderer.renderPortraitPhoto(imageData: sourceData,
            apertureFNumber: nil, effect: .highKeyMono, intensity: 1,
            portraitEffectsMatteData: try portraitIntegrityPNG(matte), codec: .jpeg)
        let original = try XCTUnwrap(CIImage(data: sourceData, options: [.applyOrientationProperty: true]))
        let output = try XCTUnwrap(CIImage(data: result.data, options: [.applyOrientationProperty: true]))
        XCTAssertEqual(output.extent.size, CGSize(width: 64, height: 96))
        XCTAssertEqual(output.extent.size, original.extent.size)
        var subjectCount = 0
        var backgroundCount = 0
        for point in [CGPoint(x: 32, y: 16), CGPoint(x: 32, y: 80)] {
            let before = try pixel(from: original, at: point)
            let after = try pixel(from: output, at: point)
            if before[1] < 40 {
                subjectCount += 1
                XCTAssertGreaterThan(after[0], 40)
                XCTAssertLessThan(after[0], 90)
            } else {
                backgroundCount += 1
                XCTAssertGreaterThan(after[0], 170)
            }
        }
        XCTAssertEqual(subjectCount, 1)
        XCTAssertEqual(backgroundCount, 1)
    }

    func testPORFIX1003NaturalLightingOffReturnsOriginalBytes() throws {
        let extent = CGRect(x: 0, y: 0, width: 96, height: 64)
        let sourceData = try portraitIntegrityPNG(portraitIntegritySource(extent: extent))
        let result = PortraitLightingRenderer.renderPortraitPhoto(imageData: sourceData,
            apertureFNumber: nil, effect: .natural, intensity: 1,
            portraitEffectsMatteData: try portraitIntegrityPNG(portraitIntegrityMatte(extent: extent)), codec: .jpeg)
        XCTAssertEqual(result.data, sourceData)
        XCTAssertFalse(result.status.applied)
        XCTAssertFalse(result.backgroundBlurApplied)
    }

    private func portraitIntegritySource(extent: CGRect) -> CIImage {
        let background = CIImage(color: CIColor(red: 0.12, green: 0.36, blue: 0.08)).cropped(to: extent)
        let subject = CIImage(color: CIColor(red: 0.08, green: 0.06, blue: 0.04))
            .cropped(to: CGRect(x: 0, y: 0, width: 48, height: 64))
        return subject.composited(over: background)
    }

    private func portraitIntegrityMatte(extent: CGRect) -> CIImage {
        CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: 48, height: 64))
            .composited(over: CIImage(color: .black).cropped(to: extent))
    }

    private func portraitIntegrityPNG(_ image: CIImage, orientation: Int = 1) throws -> Data {
        let context = CIContext(options: [.cacheIntermediates: false])
        let cgImage = try XCTUnwrap(context.createCGImage(image, from: image.extent,
            format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!))
        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data,
            UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, cgImage, [kCGImagePropertyOrientation: orientation] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return data as Data
    }

    // PORMAT1003: normalized depth, even with background holes, cannot invent
    // a person when a semantic person mask is unavailable.
    func testPORMAT1003InvalidDepthCannotInventPersonOrApplyBlur() throws {
        let extent = CGRect(x: 0, y: 0, width: 128, height: 64)
        let background = CIImage(color: CIColor(red: 0.1, green: 0.4, blue: 0.1)).cropped(to: extent)
        let sourceData = try portraitIntegrityPNG(background)
        var buffer: CVPixelBuffer?
        XCTAssertEqual(CVPixelBufferCreate(kCFAllocatorDefault, 128, 64,
            kCVPixelFormatType_DepthFloat32, nil, &buffer), kCVReturnSuccess)
        let depth = try XCTUnwrap(buffer)
        CVPixelBufferLockBaseAddress(depth, [])
        let values = try XCTUnwrap(CVPixelBufferGetBaseAddress(depth)).assumingMemoryBound(to: Float.self)
        let stride = CVPixelBufferGetBytesPerRow(depth) / MemoryLayout<Float>.stride
        for y in 0..<64 { for x in 0..<128 {
            values[y * stride + x] = x < 48 ? 1 : 5
            if x >= 64 && x < 88 { values[y * stride + x] = y < 32 ? .nan : 0 }
        } }
        CVPixelBufferUnlockBaseAddress(depth, [])
        let normalized = try XCTUnwrap(PhotoDepthMapNormalizer.encode(depth))
        XCTAssertGreaterThan(normalized.validPixelRatio, 0.7)
        // OFFBLUR1030 (10/30): with depth and an aperture the still takes Apple's depth blur; the depth decides near
        // and far, no person is inferred from it.
        let depthBlur = PortraitLightingRenderer.renderPortraitPhoto(imageData: sourceData,
            apertureFNumber: 1.4, effect: .natural, intensity: 1,
            depthData: normalized.data, codec: .jpeg)
        XCTAssertEqual(depthBlur.maskSource, "depth_blur_ci")
        // Without depth the person mask decides, and a picture with no person gets no invented one and no blur.
        let result = PortraitLightingRenderer.renderPortraitPhoto(imageData: sourceData,
            apertureFNumber: 1.4, effect: .natural, intensity: 1, codec: .jpeg)
        XCTAssertFalse(result.backgroundBlurApplied)
        XCTAssertEqual(result.status.unavailableReason, .personMaskUnavailable)
        XCTAssertEqual(result.maskSource, "unavailable")
        XCTAssertEqual(result.data, sourceData)
    }

    func testPORMAT1003MatteBackgroundRemainsCleanInJPEGAndHEIF() throws {
        let extent = CGRect(x: 0, y: 0, width: 512, height: 256)
        let background = CIImage(color: CIColor(red: 0, green: 0.7, blue: 0.2)).cropped(to: extent)
        let foreground = CIImage(color: CIColor(red: 1, green: 0, blue: 0))
            .cropped(to: CGRect(x: 0, y: 0, width: 256, height: 256))
        let source = foreground.composited(over: background)
        let matte = CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: 256, height: 256))
            .composited(over: CIImage(color: .black).cropped(to: extent))
        let sourceData = try portraitIntegrityPNG(source)
        let maskData = try portraitIntegrityPNG(matte)
        for codec in [CapturePhotoCodec.jpeg, .heif] {
            let result = PortraitLightingRenderer.renderPortraitPhoto(imageData: sourceData,
                apertureFNumber: 1.4, effect: .natural, intensity: 1,
                depthData: maskData, portraitEffectsMatteData: maskData, codec: codec)
            // OFFBLUR1030: depth and an aperture take Apple's depth blur, with the matte keeping the subject sharp.
            XCTAssertEqual(result.maskSource, "depth_blur_ci")
            XCTAssertTrue(result.backgroundBlurApplied)
            let output = try XCTUnwrap(CIImage(data: result.data, options: [.applyOrientationProperty: true]))
            XCTAssertEqual(output.extent, extent)
            for x in [268, 280, 330] {
                let after = try pixel(from: output, at: CGPoint(x: x, y: 128))
                let before = try pixel(from: background, at: CGPoint(x: x, y: 128))
                for channel in 0..<3 { XCTAssertEqual(Double(after[channel]), Double(before[channel]), accuracy: 5) }
            }
            let subject = try pixel(from: output, at: CGPoint(x: 200, y: 128))
            XCTAssertGreaterThan(subject[0], 245)
            XCTAssertLessThan(subject[1], 5)
        }
    }

    func testPORMAT1003ProvidedPersonFixtureSegmentationAndEdgeIntegrity() throws {
        guard let relativePath = ProcessInfo.processInfo.environment["SHOTGUIDE_PORTRAIT_FIXTURE_RELATIVE_PATH"] else {
            throw XCTSkip("An external person fixture must be explicitly provided; no private photo is in Git")
        }
        let path = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(relativePath)
        let input = try XCTUnwrap(CIImage(data: Data(contentsOf: path)))
        let image = CameraPersonMaskRenderer.analysisImage(input, maximumDimension: 512)
        let context = CIContext(options: [.cacheIntermediates: false])
        let quality = CameraPersonMaskQualityPolicy.quality(for: .portraitPreview)
        XCTAssertEqual(quality, .balanced)
        var latencies: [Double] = []
        var lastMask: CIImage?
        for _ in 0..<4 {
            let started = ProcessInfo.processInfo.systemUptime
            lastMask = try XCTUnwrap(CameraPersonMaskRenderer.backgroundMask(for: image,
                quality: quality, maximumDimension: 512, requiresPerson: true))
            latencies.append((ProcessInfo.processInfo.systemUptime - started) * 1000)
        }
        let mask = try XCTUnwrap(lastMask)
        // The external fixture is a portrait crop: face at upper center, sky
        // in its upper corners. This checks actual Vision execution on device.
        // The screenshot includes crosshair/face-guide graphics. Those pixels
        // are not camera input and Vision legitimately treats them as non-person;
        // sample two cheek areas clear of the overlays instead of the center line.
        let facePoints = [CGPoint(x: image.extent.width * 0.4, y: image.extent.height * 0.60),
            CGPoint(x: image.extent.width * 0.6, y: image.extent.height * 0.60)]
        let sky = CGPoint(x: image.extent.width * 0.08, y: image.extent.height * 0.92)
        for face in facePoints { XCTAssertLessThan(try pixel(from: mask, at: face)[0], 64) }
        XCTAssertGreaterThan(try pixel(from: mask, at: sky)[0], 190)
        let result = PortraitEffectsRenderer.render(image: image, backgroundMask: mask,
            apertureFNumber: 1.4, lighting: .natural, lightingIntensity: 1)
        XCTAssertTrue(result.backgroundBlurApplied)
        let started = ProcessInfo.processInfo.systemUptime
        for _ in 0..<4 {
            _ = try XCTUnwrap(context.createCGImage(result.image, from: image.extent))
        }
        let meanRenderMs = (ProcessInfo.processInfo.systemUptime - started) * 1000 / 4
        print("PORMAT1003_FIXTURE balanced_ms=\(latencies) render_mean_ms=\(meanRenderMs) extent=\(image.extent)")
        let attachment = XCTAttachment(image: UIImage(cgImage: try XCTUnwrap(context.createCGImage(result.image, from: image.extent))))
        attachment.name = "PORMAT1003-external-preview-fixture-reprocessed-not-camera-capture"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testPORMAT1003RendererKeepsLinearHDRAndAlphaOnDevice() throws {
        let extent = CGRect(x: 0, y: 0, width: 128, height: 64)
        let colorSpace = try XCTUnwrap(CGColorSpace(name: CGColorSpace.extendedLinearSRGB))
        let context = CIContext(options: [.cacheIntermediates: false])
        for alpha in [CGFloat(1), CGFloat(0.35)] {
            let color = try XCTUnwrap(CIColor(red: 2.4, green: 1.2, blue: 0.3, alpha: alpha, colorSpace: colorSpace))
            let source = CIImage(color: color)
                .cropped(to: extent)
            let output = PortraitEffectsRenderer.render(image: source,
                backgroundMask: CIImage(color: .white).cropped(to: extent),
                apertureFNumber: 1.4, lighting: .natural, lightingIntensity: 1)
            XCTAssertTrue(output.backgroundBlurApplied)
            var actual = [Float](repeating: 0, count: 4)
            var expected = actual
            let sample = CGRect(x: 64, y: 32, width: 1, height: 1)
            context.render(output.image, toBitmap: &actual, rowBytes: 16,
                bounds: sample, format: .RGBAf, colorSpace: colorSpace)
            context.render(source, toBitmap: &expected, rowBytes: 16,
                bounds: sample, format: .RGBAf, colorSpace: colorSpace)
            for (actual, expected) in zip(actual, expected) {
                XCTAssertEqual(Double(actual), Double(expected), accuracy: 0.002)
                XCTAssertTrue(actual.isFinite)
            }
            if alpha == 1 { XCTAssertGreaterThan(actual[0], 2) }
        }
    }

    @MainActor
    func testLUTPreviewResidualRotationKeepsAsymmetricCorners() async throws {
        let source = CIImage(color: CIColor(red: 1, green: 0, blue: 0))
            .cropped(to: CGRect(x: 0, y: 0, width: 4, height: 3))
        let green = CIImage(color: CIColor(red: 0, green: 1, blue: 0))
            .cropped(to: CGRect(x: 0, y: 0, width: 2, height: 1))
        let blue = CIImage(color: CIColor(red: 0, green: 0, blue: 1))
            .cropped(to: CGRect(x: 3, y: 2, width: 1, height: 1))
        let frame = blue.composited(over: green.composited(over: source))
        let library = try await CameraLUTLibrary().load()
        // LUTFORM1101 / STYLIZE1102 (0571006, d9700e2): paper fibre is pinned to the canvas and stylize grain is reseeded
        // per call, so those looks cannot match across orientations pixel for pixel; the rest must.
        let builtIns = library.filter { item in
            guard !item.isIdentity, !item.isUserImported else { return false }
            let finish = CameraLUTFinish.finish(forIdentifier: item.cube.descriptor.identifier)
            return (finish?.paper ?? 0) <= 0 && finish?.stylize == nil
        }
        let imported = CameraLUTItem(cube: try CubeLUTParser().parse(
            "LUT_3D_SIZE 2\n0 0 0\n1 0 0\n0 1 0\n1 1 0\n0 0 1\n1 0 1\n0 1 1\n1 1 1",
            identifier: "user-orientation-fixture"
        ))
        let colorSpace = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        for mirrored in [false, true] {
            for target in [0.0, 90.0, 180.0, 270.0] {
                let sensor = SensorUprightSnapshot(position: .back, deviceType: "fixture",
                    previewAngle: target, captureAngle: 270, orientationEpoch: 7)
                let resolution = CameraOrientationResolution(sensor: sensor, canvas: .followDevice,
                    mirror: mirrored, previewRotationDegrees: target, captureRotationDegrees: 270)
                for appliedMirror in [false, true] {
                    for applied in [0.0, 90.0, 180.0, 270.0] {
                        let remaining = CameraSensorDriver.resolvePreviewOrientation(resolution,
                            appliedRotation: applied, appliedMirroring: appliedMirror)
                        XCTAssertEqual(remaining.captureRotationDegrees, 270)
                        XCTAssertEqual(remaining.orientationEpoch, 7)
                        let buffer = LUTCameraPreviewView.orientedImage(frame, rotationAngle: applied, mirrored: appliedMirror)
                        let rendered = LUTCameraPreviewView.orientedImage(buffer,
                            rotationAngle: remaining.previewRotationDegrees, mirrored: remaining.mirror)
                        let exif: CGImagePropertyOrientation = switch target {
                        case 90: .right
                        case 180: .down
                        case 270: .left
                        default: .up
                        }
                        var expected = frame.oriented(exif)
                        if mirrored {
                            expected = expected.transformed(by: CGAffineTransform(
                                a: -1, b: 0, c: 0, d: 1, tx: expected.extent.width, ty: 0
                            ))
                        }
                        for item: CameraLUTItem? in [nil, imported] + builtIns.map(Optional.some) {
                            func filtered(_ image: CIImage) -> CIImage {
                                guard let item else { return image }
                                return CameraLUTRenderer.filteredImage(image, item: item, intensity: 1,
                                    colorSpace: colorSpace, preparedCubeData: CameraLUTRenderer.prepareCubeData(for: item)) ?? image
                            }
                            let actual = filtered(rendered)
                            let reference = filtered(expected)
                            XCTAssertEqual(actual.extent.width, reference.extent.width, accuracy: 0.001)
                            XCTAssertEqual(actual.extent.height, reference.extent.height, accuracy: 0.001)
                            for point in [CGPoint(x: 0, y: 0), CGPoint(x: reference.extent.width - 1, y: 0),
                                          CGPoint(x: 0, y: reference.extent.height - 1),
                                          CGPoint(x: reference.extent.width - 1, y: reference.extent.height - 1)] {
                                XCTAssertEqual(try pixel(from: actual, at: point), try pixel(from: reference, at: point))
                            }
                        }
                    }
                }
            }
        }
    }

    func testLUTPreviewUsesCaptureAngleWhenVideoDataHasNoPreviewLayer() async {
        let service = CameraCaptureService()
        let sensor = SensorUprightSnapshot(position: .back, deviceType: "fixture",
            previewAngle: 0, captureAngle: 90, orientationEpoch: 7)
        for override: Double? in [nil, 0, 90, 180, 270] {
            await service.setVideoRotationAngle(90, usesHorizonLevelRotation: true,
                sensorRotationOverrides: override.map { [.backWide: $0] } ?? [:])
            let target = await service.orientationResolution(for: sensor)
            let connectionAngle = await service.previewRotationAngle(for: sensor)
            let expected = override ?? 90
            XCTAssertEqual(connectionAngle, expected)
            XCTAssertEqual(target.previewRotationDegrees, expected)
            for applied in [0.0, 90.0, 180.0, 270.0] {
                for mirrored in [false, true] {
                    let remaining = CameraSensorDriver.resolvePreviewOrientation(target,
                        appliedRotation: applied, appliedMirroring: mirrored)
                    let expectedRotation = CameraSourceToDisplayTransform(
                        rotationDegrees: (expected - applied) * (mirrored ? -1 : 1),
                        mirrorsHorizontally: false).rotationDegrees
                    XCTAssertEqual(remaining.previewRotationDegrees, expectedRotation)
                    XCTAssertEqual(remaining.mirror, mirrored)
                }
            }
        }
        await service.setVideoRotationAngle(270, usesHorizonLevelRotation: false)
        let lockedTarget = await service.orientationResolution(for: sensor)
        let lockedConnection = await service.previewRotationAngle(for: sensor)
        XCTAssertEqual(lockedTarget.previewRotationDegrees, 270)
        XCTAssertEqual(lockedConnection, 270)
    }

    func testMultiCamPreviewUsesLUTRendererInHardwareOnlyWhenSelected() {
        XCTAssertTrue(MultiCamPreviewView.softwarePreviewRequired(
            processingMode: .hardwareOnly,
            hasLUT: true
        ))
        XCTAssertFalse(MultiCamPreviewView.softwarePreviewRequired(
            processingMode: .hardwareOnly,
            hasLUT: false
        ))
        XCTAssertTrue(MultiCamPreviewView.softwarePreviewRequired(
            processingMode: .softwareAndHardware,
            hasLUT: false
        ))
        XCTAssertTrue(MultiCamPreviewView.softwarePreviewRequired(
            processingMode: .hardwareOnly,
            hasLUT: false,
            horizonLockEnabled: true
        ), "Horizon Lock must display its corrected frames even while processing-mode UI is being reconciled")
    }

    func testCREMAX914ACreatorFillsEveryPreviewPane() {
        for mode in MultiCamPreviewLayoutMode.allCases {
            let configuration = MultiCamPreviewConfiguration(
                mode: mode,
                mainPane: .front
            )
            XCTAssertTrue(MultiCamPreviewView.fillsPreviewBounds(
                for: .front,
                configuration: configuration,
                fillsAllPanes: true
            ))
            XCTAssertTrue(MultiCamPreviewView.fillsPreviewBounds(
                for: .back,
                configuration: configuration,
                fillsAllPanes: true
            ))
        }
    }

    @MainActor
    func testCRTDUA1005CreatorTilesAndRestoresPIPWithoutChangingCaptureConfiguration() throws {
        let service = MultiCamCaptureService()
        let session = AVCaptureMultiCamSession()
        let view = MultiCamPreviewView(frame: CGRect(x: 0, y: 0, width: 390, height: 240),
                                      previewService: service)
        let front = CameraSensorDriver()
        let back = CameraSensorDriver()
        let source = try makePixelBuffer(width: 32, height: 16)
        var description: CMVideoFormatDescription?
        XCTAssertEqual(CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault,
            imageBuffer: source, formatDescriptionOut: &description), noErr)
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 30),
            presentationTimeStamp: .zero, decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        XCTAssertEqual(CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault,
            imageBuffer: source, formatDescription: try XCTUnwrap(description),
            sampleTiming: &timing, sampleBufferOut: &sample), noErr)
        let output = AVCaptureVideoDataOutput()
        let connection = AVCaptureConnection(inputPorts: [], output: output)
        var frames: [MultiCamPreviewPane: CGRect] = [:]
        var captureLayoutUpdates = 0
        view.onPaneFramesChanged = { frames = $0 }
        view.onConfigurationChanged = { _ in captureLayoutUpdates += 1 }
        for main in MultiCamPreviewPane.allCases {
            for layout in MultiCamPreviewLayoutMode.allCases {
                var configuration = MultiCamPreviewConfiguration(mode: layout, mainPane: main)
                configuration.pipMask = .circle
                configuration.paneSpacing = 4
                for horizon in [HorizonLockMode.off, .lock360] {
                    view.configure(session: session, captureSessionCoordinator: .init(),
                                   captureGeneration: nil, attachesPreviewConnections: false,
                                   horizonLockMode: horizon, fillsPreviewBounds: true,
                                   automaticallyTilesPanes: true, configuration: configuration,
                                   frontSensorDriver: front, backSensorDriver: back,
                                   frontOutputSize: CGSize(width: 1920, height: 1080),
                                   backOutputSize: CGSize(width: 1920, height: 1080))
                    if horizon.isEnabled {
                        for driver in [front, back] {
                            driver.captureOutput(output, didOutput: try XCTUnwrap(sample), from: connection)
                        }
                    }
                    for size in [CGSize(width: 390, height: 240), CGSize(width: 180, height: 450)] {
                        view.frame.size = size
                        view.setNeedsLayout()
                        view.layoutIfNeeded()
                        let a = try XCTUnwrap(frames[.front])
                        let b = try XCTUnwrap(frames[.back])
                        let intersection = a.intersection(b)
                        XCTAssertTrue(intersection.isNull || intersection.isEmpty)
                        XCTAssertEqual(a.union(b), view.bounds)
                        let mainFrame = try XCTUnwrap(frames[main])
                        let mainArea = mainFrame.width * mainFrame.height
                        XCTAssertEqual(mainArea / (a.width * a.height + b.width * b.height),
                                       layout == .speaker ? 0.7 : 0.5, accuracy: 0.00001)
                        let panes = view.subviews.filter {
                            $0.layer.sublayers?.contains(where: { $0 is AVCaptureVideoPreviewLayer }) == true
                        }
                        XCTAssertEqual(panes.count, 2)
                        for pane in panes {
                            pane.layoutIfNeeded()
                            let native = try XCTUnwrap(pane.layer.sublayers?.compactMap {
                                $0 as? AVCaptureVideoPreviewLayer
                            }.first)
                            XCTAssertEqual(native.videoGravity, .resizeAspectFill)
                            XCTAssertEqual(native.isHidden, horizon.isEnabled)
                            XCTAssertEqual(pane.layer.cornerRadius, 0, "Tiled panes must not retain a circular PIP mask")
                            XCTAssertEqual(native.affineTransform(), .identity)
                            if horizon.isEnabled {
                                let corrected = try XCTUnwrap(pane.subviews.compactMap { $0 as? LUTCameraPreviewView }.first)
                                XCTAssertEqual(corrected.frame, pane.bounds)
                                XCTAssertEqual(corrected.transform, .identity)
                                for point in [CGPoint(x: 1, y: corrected.bounds.midY),
                                              CGPoint(x: corrected.bounds.maxX - 1, y: corrected.bounds.midY),
                                              CGPoint(x: corrected.bounds.midX, y: 1),
                                              CGPoint(x: corrected.bounds.midX, y: corrected.bounds.maxY - 1)] {
                                    XCTAssertNotNil(corrected.captureDevicePoint(fromLayerPoint: point),
                                                    "Both corrected images must fill the tiled pane's edges")
                                }
                            }
                        }
                    }
                }
            }
            // Leaving Creator restores the same PIP geometry instead of persisting a split layout.
            var pip = MultiCamPreviewConfiguration(mode: .pictureInPicture, mainPane: main)
            pip.pipMask = .circle
            view.configure(session: session, captureSessionCoordinator: .init(),
                           captureGeneration: nil, attachesPreviewConnections: false,
                           fillsPreviewBounds: false, automaticallyTilesPanes: false, configuration: pip)
            view.setNeedsLayout()
            view.layoutIfNeeded()
            XCTAssertEqual(frames[main], view.bounds)
            let secondary = try XCTUnwrap(frames[main.opposite])
            XCTAssertTrue(view.bounds.contains(secondary))
            XCTAssertGreaterThan(secondary.width, 0)
            XCTAssertEqual(secondary.width, secondary.height, accuracy: 0.00001)
            XCTAssertFalse(view.bounds.intersection(secondary).isEmpty)
        }
        XCTAssertEqual(captureLayoutUpdates, 0, "A preview layout change must not write capture/PIP settings")
    }

    @MainActor
    func testMultiCamHorizonPreviewReplacesNativeLayersAndRestoresThemWhenDisabled() throws {
        let view = MultiCamPreviewView(frame: CGRect(x: 0, y: 0, width: 400, height: 800),
                                       previewService: MultiCamCaptureService())
        let session = AVCaptureMultiCamSession()
        let front = CameraSensorDriver()
        let back = CameraSensorDriver()
        for mode in [HorizonLockMode.lock360, .off] {
            view.configure(
                session: session,
                captureSessionCoordinator: .init(),
                captureGeneration: nil, // No hardware graph is attached by this layout regression.
                horizonLockMode: mode,
                processingMode: .hardwareOnly,
                configuration: MultiCamPreviewConfiguration(mode: .equalSplit, mainPane: .back),
                frontSensorDriver: front,
                backSensorDriver: back,
                frontOutputSize: CGSize(width: 3840, height: 2160),
                backOutputSize: CGSize(width: 3840, height: 2160)
            )
            for size in [CGSize(width: 400, height: 800), CGSize(width: 800, height: 400)] {
                view.frame.size = size
                view.setNeedsLayout()
                view.layoutIfNeeded()
                let panes = view.subviews.filter {
                    $0.layer.sublayers?.contains(where: { $0 is AVCaptureVideoPreviewLayer }) == true
                }
                XCTAssertEqual(panes.count, 2)
                for pane in panes {
                    pane.layoutIfNeeded()
                    let native = try XCTUnwrap(pane.layer.sublayers?.compactMap {
                        $0 as? AVCaptureVideoPreviewLayer
                    }.first)
                    XCTAssertEqual(native.isHidden, mode.isEnabled)
                    let rendered = pane.subviews.compactMap { $0 as? LUTCameraPreviewView }
                    XCTAssertEqual(rendered.count, mode.isEnabled ? 1 : 0)
                    if let corrected = rendered.first {
                        XCTAssertEqual(corrected.frame, pane.bounds,
                                       "The corrected frame must not be inset into a second source-preview crop window")
                    }
                }
            }
        }
    }

    @MainActor
    func testHorizonPiPMaskEdgesMapToImageInsteadOfLetterbox() throws {
        for main in [MultiCamPreviewPane.front, .back] {
            let view = MultiCamPreviewView(frame: CGRect(x: 0, y: 0, width: 400, height: 800),
                                          previewService: MultiCamCaptureService())
            let front = CameraSensorDriver()
            let back = CameraSensorDriver()
            var configuration = MultiCamPreviewConfiguration(mode: .pictureInPicture, mainPane: main)
            configuration.pipMask = .circle
            view.configure(session: AVCaptureMultiCamSession(), captureSessionCoordinator: .init(),
                           captureGeneration: nil, horizonLockMode: .lock360,
                           configuration: configuration, frontSensorDriver: front, backSensorDriver: back,
                           frontOutputSize: CGSize(width: 32, height: 16),
                           backOutputSize: CGSize(width: 32, height: 16))
            view.layoutIfNeeded()
            let source = try makePixelBuffer(width: 32, height: 16)
            var description: CMVideoFormatDescription?
            XCTAssertEqual(CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault,
                imageBuffer: source, formatDescriptionOut: &description), noErr)
            var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 30),
                presentationTimeStamp: .zero, decodeTimeStamp: .invalid)
            var sample: CMSampleBuffer?
            XCTAssertEqual(CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault,
                imageBuffer: source, formatDescription: try XCTUnwrap(description),
                sampleTiming: &timing, sampleBufferOut: &sample), noErr)
            let output = AVCaptureVideoDataOutput()
            let connection = AVCaptureConnection(inputPorts: [], output: output)
            for driver in [front, back] {
                driver.captureOutput(output, didOutput: try XCTUnwrap(sample), from: connection)
            }
            let pane = try XCTUnwrap(view.subviews.first {
                $0.frame.width > 0 && $0.frame.width < view.bounds.width
                    && abs($0.frame.width - $0.frame.height) < 1
            })
            pane.layoutIfNeeded()
            let preview = try XCTUnwrap(pane.subviews.compactMap { $0 as? LUTCameraPreviewView }.first)
            preview.layoutIfNeeded()
            // The middle of all four mask edges must hit actual image pixels.
            // A fitted portrait/landscape frame leaves two of these in black bars.
            for point in [CGPoint(x: 1, y: preview.bounds.midY),
                          CGPoint(x: preview.bounds.maxX - 1, y: preview.bounds.midY),
                          CGPoint(x: preview.bounds.midX, y: 1),
                          CGPoint(x: preview.bounds.midX, y: preview.bounds.maxY - 1)] {
                XCTAssertNotNil(preview.captureDevicePoint(fromLayerPoint: point), "\(main): \(point)")
            }
        }
    }

    func testCREMAX914ANormalMultiCamOnlyFillsPictureInPicturePane() {
        let configuration = MultiCamPreviewConfiguration(
            mode: .pictureInPicture,
            mainPane: .front
        )
        XCTAssertFalse(MultiCamPreviewView.fillsPreviewBounds(
            for: .front,
            configuration: configuration,
            fillsAllPanes: false
        ))
        XCTAssertTrue(MultiCamPreviewView.fillsPreviewBounds(
            for: .back,
            configuration: configuration,
            fillsAllPanes: false
        ))

        for mode in [MultiCamPreviewLayoutMode.speaker, .equalSplit] {
            let split = MultiCamPreviewConfiguration(mode: mode, mainPane: .front)
            XCTAssertFalse(MultiCamPreviewView.fillsPreviewBounds(
                for: .front,
                configuration: split,
                fillsAllPanes: false
            ))
            XCTAssertFalse(MultiCamPreviewView.fillsPreviewBounds(
                for: .back,
                configuration: split,
                fillsAllPanes: false
            ))
        }
    }

    func testDualAspectRotationMapsToExistingPaneOrientationContract() throws {
        let defaults = DualAspectPreviewConfiguration()
        XCTAssertEqual(defaults.orientation(for: .vertical), .portrait)
        XCTAssertEqual(defaults.orientation(for: .horizontal), .landscapeRight)
        let encodedBaseline = Data(
            #"{"verticalOrientation":"portrait","horizontalOrientation":"landscapeRight"}"#.utf8
        )
        let decodedBaseline = try JSONDecoder().decode(
            DualAspectPreviewConfiguration.self,
            from: encodedBaseline
        )
        XCTAssertEqual(decodedBaseline.orientation(for: .vertical), .portrait)
        XCTAssertEqual(decodedBaseline.orientation(for: .horizontal), .landscapeRight)

        let panes: [DualAspectPreviewPane] = [.vertical, .horizontal]
        for pane in panes {
            XCTAssertNil(CameraSensorRotation.automatic.dualAspectPhysicalOrientation(for: pane))
        }
        XCTAssertEqual(
            CameraSensorRotation.zero.dualAspectPhysicalOrientation(for: .vertical),
            .portrait
        )
        XCTAssertEqual(
            CameraSensorRotation.zero.dualAspectPhysicalOrientation(for: .horizontal),
            .landscapeRight
        )
        XCTAssertEqual(
            CameraSensorRotation.ninety.dualAspectPhysicalOrientation(for: .vertical),
            .landscapeLeft
        )
        XCTAssertEqual(
            CameraSensorRotation.ninety.dualAspectPhysicalOrientation(for: .horizontal),
            .portrait
        )
        XCTAssertEqual(
            CameraSensorRotation.oneEighty.dualAspectPhysicalOrientation(for: .vertical),
            .portraitUpsideDown
        )
        XCTAssertEqual(
            CameraSensorRotation.oneEighty.dualAspectPhysicalOrientation(for: .horizontal),
            .landscapeLeft
        )
        XCTAssertEqual(
            CameraSensorRotation.twoSeventy.dualAspectPhysicalOrientation(for: .vertical),
            .landscapeRight
        )
        XCTAssertEqual(
            CameraSensorRotation.twoSeventy.dualAspectPhysicalOrientation(for: .horizontal),
            .portraitUpsideDown
        )

        let rotations: [CameraSensorRotation] = [.zero, .ninety, .oneEighty, .twoSeventy]
        let normalized: (Double) -> Double = { value in
            let remainder = value.truncatingRemainder(dividingBy: 360)
            return remainder >= 0 ? remainder : remainder + 360
        }
        for rotation in rotations {
            let vertical = try XCTUnwrap(rotation.dualAspectPhysicalOrientation(for: .vertical))
            let horizontal = try XCTUnwrap(rotation.dualAspectPhysicalOrientation(for: .horizontal))
            let verticalOffset = vertical.modeTextRotationAngle
                - CameraPhysicalOrientation.portrait.modeTextRotationAngle
            let horizontalOffset = horizontal.modeTextRotationAngle
                - CameraPhysicalOrientation.landscapeRight.modeTextRotationAngle
            let normalizedVertical = normalized(verticalOffset)
            let normalizedHorizontal = normalized(horizontalOffset)
            XCTAssertEqual(normalizedVertical, normalizedHorizontal, accuracy: 0.001)
            XCTAssertEqual(normalizedVertical, try XCTUnwrap(rotation.uprightRotationDegrees), accuracy: 0.001)
        }
    }

    func testMultiCamPiPOutputAspectUsesRotatedDimensionsAndPreservesCircle() {
        let landscape = CGSize(width: 1_920, height: 1_080)
        XCTAssertEqual(
            MultiCamPreviewNormalizedRect.rotatedOutputAspectRatio(
                sourceSize: landscape,
                rotationAngle: 0
            )!,
            16.0 / 9.0,
            accuracy: 0.0001
        )
        XCTAssertEqual(
            MultiCamPreviewNormalizedRect.rotatedOutputAspectRatio(
                sourceSize: landscape,
                rotationAngle: 90
            )!,
            9.0 / 16.0,
            accuracy: 0.0001
        )
        let portraitStoredFormat = CGSize(width: 1_080, height: 1_920)
        XCTAssertEqual(
            MultiCamPreviewNormalizedRect.rotatedOutputAspectRatio(
                sourceSize: portraitStoredFormat,
                rotationAngle: 90
            )!,
            9.0 / 16.0,
            accuracy: 0.0001
        )
        XCTAssertEqual(
            MultiCamPreviewNormalizedRect.rotatedOutputAspectRatio(
                sourceSize: portraitStoredFormat,
                rotationAngle: 0
            )!,
            16.0 / 9.0,
            accuracy: 0.0001
        )

        let bounds = CGRect(x: 0, y: 0, width: 400, height: 800)
        let normalized = MultiCamPreviewNormalizedRect(
            x: 0.78, y: 0.78, width: 0.40, height: 0.30
        )
        let portraitFrame = normalized.resolvedPiP(
            in: bounds,
            mask: .roundedRectangle,
            outputAspectRatio: 9.0 / 16.0
        )
        XCTAssertEqual(portraitFrame.width / portraitFrame.height, 9.0 / 16.0, accuracy: 0.0001)
        XCTAssertTrue(bounds.contains(portraitFrame))

        let circleFrame = normalized.resolvedPiP(
            in: bounds,
            mask: .circle,
            outputAspectRatio: 9.0 / 16.0
        )
        XCTAssertEqual(circleFrame.width, circleFrame.height, accuracy: 0.0001)
    }

    func testPiPCompositionKeepsSelectedMainCanvasForLargeInset() throws {
        let main = CGSize(width: 1_920, height: 1_080)
        let sub = CGSize(width: 600, height: 400)
        let rect = MultiCamPreviewNormalizedRect(x: 0.1, y: 0.1, width: 0.4, height: 0.4)
        let canvas = try XCTUnwrap(
            DualCapturePiPVideoProcessor.boundedRenderSize(main: main, sub: sub, pipRect: rect)
        )
        let normalized = rect.clamped(minimumSize: .zero)
        let resolved = PiPLayoutGeometry.resolvedFrame(
            normalizedRect: CGRect(x: normalized.x, y: normalized.y,
                                   width: normalized.width, height: normalized.height),
            in: CGRect(origin: .zero, size: canvas),
            isCircle: false,
            outputAspectRatio: sub.width / sub.height
        )

        XCTAssertEqual(canvas.width, main.width)
        XCTAssertEqual(canvas.height, main.height)
        XCTAssertGreaterThan(resolved.width, sub.width, "Large PiP must not shrink the entire main movie")
        XCTAssertGreaterThan(resolved.height, sub.height)
        XCTAssertEqual(canvas.width / canvas.height, main.width / main.height, accuracy: 0.005)
    }

    func testPiPExportResolvedGeometryAndPixelsAtPortraitAndLandscapeBounds() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("PIPMAX1003-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let subSize = CGSize(width: 320, height: 240)
        let mainColors = [UInt8](arrayLiteral: 255, 0, 0, 255) // BGRA blue
        let subColors = [UInt8](arrayLiteral: 0, 0, 255, 255) // BGRA red
        let subBuffer = try makeSolidPixelBuffer(width: 320, height: 240, bgra: subColors)
        let seed = MultiCamPreviewNormalizedRect.defaultPiP
        let documentsURL = try FileManager.default.url(
            for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true
        )
        let readbackDirectory = documentsURL.appendingPathComponent("PIPMAX1003", isDirectory: true)
        try FileManager.default.createDirectory(at: readbackDirectory, withIntermediateDirectories: true)

        for (name, mainSize) in [("landscape", CGSize(width: 800, height: 450)),
                                 ("portrait", CGSize(width: 400, height: 800))] {
            for mask in [MultiCamPreviewMask.circle, .roundedRectangle] {
                let suffix = mask == .circle ? "circle" : "rounded"
                let caseName = "\(name)-\(suffix)"
                // Use real phone-shaped preview bounds that differ from the movie's aspect.
                let bounds = name == "portrait"
                    ? CGRect(x: 0, y: 0, width: 375, height: 812)
                    : CGRect(x: 0, y: 0, width: 812, height: 375)
                let referenceAspect = bounds.width / bounds.height
                let pipRect = seed.resizedPiP(
                    in: bounds,
                    scale: 100,
                    mask: mask,
                    outputAspectRatio: subSize.width / subSize.height
                )
                let mainURL = directory.appendingPathComponent("\(caseName)-main.mov")
                let subURL = directory.appendingPathComponent("\(caseName)-sub.mov")
                try makeVideo(
                    at: mainURL, width: Int(mainSize.width), height: Int(mainSize.height),
                    transform: .identity,
                    pixelBuffer: try makeSolidPixelBuffer(width: Int(mainSize.width),
                                                          height: Int(mainSize.height), bgra: mainColors)
                )
                try makeVideo(at: subURL, width: 320, height: 240,
                              transform: .identity, pixelBuffer: subBuffer)
                let originalBytes = try [mainURL, subURL].map { try Data(contentsOf: $0) }
                let configuration = MultiCamPreviewConfiguration(
                    mode: .pictureInPicture,
                    mainPane: .back,
                    pipRect: pipRect,
                    pipReferenceCanvasAspectRatio: referenceAspect,
                    pipMask: mask
                )

                let outputURL = try await DualCapturePiPVideoProcessor().process(
                    frontURL: subURL,
                    backURL: mainURL,
                    configuration: configuration,
                    finalMixAudioURL: nil,
                    metadataSnapshot: nil
                )
                XCTAssertEqual(try [mainURL, subURL].map { try Data(contentsOf: $0) }, originalBytes,
                               "PiP export must preserve both captured input files: \(caseName)")
                let readbackURL = readbackDirectory.appendingPathComponent("\(caseName).mov")
                try Data(contentsOf: outputURL).write(to: readbackURL, options: .atomic)
                XCTAssertTrue(FileManager.default.fileExists(atPath: readbackURL.path))
                let asset = AVURLAsset(url: outputURL)
                let tracks = try await asset.loadTracks(withMediaType: .video)
                let videoTrack = try XCTUnwrap(tracks.first)
                let outputSize = try await videoTrack.load(.naturalSize)
                let expectedCanvas = try XCTUnwrap(DualCapturePiPVideoProcessor.boundedRenderSize(
                    main: mainSize, sub: subSize, pipRect: pipRect, mask: mask,
                    referenceCanvasAspectRatio: referenceAspect
                ))
                XCTAssertEqual(outputSize.width, expectedCanvas.width, accuracy: 2)
                XCTAssertEqual(outputSize.height, expectedCanvas.height, accuracy: 2)

                let frame = try AVAssetImageGenerator(asset: asset).copyCGImage(at: .zero, actualTime: nil)
                let frameAttachment = XCTAttachment(image: UIImage(cgImage: frame))
                frameAttachment.name = "PIPMAX1003-\(caseName)"
                frameAttachment.lifetime = .keepAlways
                add(frameAttachment)
                XCTAssertEqual(Double(frame.width), Double(expectedCanvas.width), accuracy: 2)
                XCTAssertEqual(Double(frame.height), Double(expectedCanvas.height), accuracy: 2)
                let expectedFrame = PiPLayoutGeometry.resolvedFrame(
                    normalizedRect: CGRect(x: pipRect.x, y: pipRect.y,
                                           width: pipRect.width, height: pipRect.height),
                    in: CGRect(origin: .zero, size: expectedCanvas),
                    isCircle: mask == .circle,
                    outputAspectRatio: subSize.width / subSize.height,
                    referenceCanvasAspectRatio: referenceAspect
                )
                XCTAssertTrue(CGRect(origin: .zero, size: expectedCanvas).contains(expectedFrame))
                XCTAssertTrue(
                    abs(expectedFrame.maxX - expectedCanvas.width) <= 1
                        || abs(expectedFrame.maxY - expectedCanvas.height) <= 1,
                    "The enlarged PiP should reach the first canvas edge: \(name), \(mask)"
                )
                if mask == .circle {
                    XCTAssertEqual(expectedFrame.width, expectedFrame.height, accuracy: 1)
                } else {
                    XCTAssertEqual(expectedFrame.width / expectedFrame.height,
                                   subSize.width / subSize.height, accuracy: 0.02)
                }
                // PIPMAX1003: pixel(in:) reads bottom-left rows; this frame uses UIKit top-left coordinates.
                func topLeftPixel(x: CGFloat, y: CGFloat) -> (red: UInt8, green: UInt8, blue: UInt8) {
                    pixel(in: frame, x: x, y: CGFloat(frame.height) - 1 - y)
                }
                XCTAssertTrue(isRed(topLeftPixel(x: expectedFrame.midX, y: expectedFrame.midY)),
                              "PiP center must contain the sub source: \(name), \(mask)")
                XCTAssertTrue(isBlue(topLeftPixel(x: expectedFrame.minX + 1, y: expectedFrame.minY + 1)),
                              "Mask corner must reveal the main source: \(name), \(mask)")
            }
        }
    }

    func testFullViewDualAspectPreservesRequestedSizeOnlyWhenSourceCanSupplyIt() {
        let requested = CGSize(width: 1_920, height: 1_080)
        let smallSource = CGSize(width: 600, height: 338)
        let bounded = DualAspectVideoProcessor.outputSize(
            crop: CGRect(origin: .zero, size: smallSource),
            preferred: requested,
            maximum: smallSource,
            preserveRequestedSize: true
        )
        XCTAssertLessThanOrEqual(bounded.width, smallSource.width)
        XCTAssertLessThanOrEqual(bounded.height, smallSource.height)
        XCTAssertEqual(bounded, CGSize(width: 600, height: 336))

        let source = CGSize(width: 1_920, height: 1_080)
        XCTAssertEqual(
            DualAspectVideoProcessor.outputSize(
                crop: CGRect(origin: .zero, size: source),
                preferred: CGSize(width: 1_280, height: 720),
                maximum: source,
                preserveRequestedSize: true
            ), CGSize(width: 1_280, height: 720)
        )
    }

    func testSensorRAWReviewRequiresAppleProRAWDNGResult() {
        XCTAssertTrue(SensorRAWReviewRenderer.shouldRender(
            codec: .raw,
            metadata: ["bayerRAW": "false", "appleProRAW": "true"]
        ))
        XCTAssertFalse(SensorRAWReviewRenderer.shouldRender(
            codec: .raw,
            metadata: ["bayerRAW": "true", "appleProRAW": "false"]
        ))
        XCTAssertFalse(SensorRAWReviewRenderer.shouldRender(
            codec: .heif,
            metadata: ["appleProRAW": "true"]
        ))
    }

    func testDualCapturePiPProcessorExportsSnapshotLayout() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("PIPIM90401-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let frontURL = directory.appendingPathComponent("front.mov")
        let backURL = directory.appendingPathComponent("back.mov")
        try makeVideo(at: frontURL, width: 160, height: 120, transform: .identity)
        try makeVideo(at: backURL, width: 160, height: 120, transform: .identity)
        let configuration = MultiCamPreviewConfiguration(
            mode: .pictureInPicture,
            mainPane: .back,
            pipRect: MultiCamPreviewNormalizedRect(x: 0.1, y: 0.1, width: 0.35, height: 0.35),
            pipMask: .circle
        )

        let outputURL = try await DualCapturePiPVideoProcessor().process(
            frontURL: frontURL,
            backURL: backURL,
            configuration: configuration,
            finalMixAudioURL: nil,
            metadataSnapshot: nil
        )

        XCTAssertTrue(FileManager.default.fileExists(atPath: frontURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: backURL.path))
        let asset = AVURLAsset(url: outputURL)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let duration = try await asset.load(.duration)
        XCTAssertEqual(tracks.count, 1)
        XCTAssertGreaterThan(duration.seconds, 0)

        let correctedOutputURL = try await DualCapturePiPVideoProcessor().process(
            frontURL: frontURL,
            backURL: backURL,
            configuration: configuration,
            finalMixAudioURL: nil,
            metadataSnapshot: nil,
            correctedOffsetsFromCommonStart: [0, 1.0 / 30.0]
        )
        XCTAssertTrue(FileManager.default.fileExists(atPath: frontURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: backURL.path))
        let correctedAsset = AVURLAsset(url: correctedOutputURL)
        let correctedTracks = try await correctedAsset.loadTracks(withMediaType: .video)
        XCTAssertEqual(correctedTracks.count, 1)
        let correctedDuration = try await correctedAsset.load(.duration)
        XCTAssertEqual(correctedDuration.seconds, 2.0 / 30.0, accuracy: 0.02)
        let correctedFrame = try AVAssetImageGenerator(asset: correctedAsset)
            .copyCGImage(at: .zero, actualTime: nil)
        XCTAssertGreaterThan(correctedFrame.width, 0)
        XCTAssertGreaterThan(correctedFrame.height, 0)
    }

    func testPiPTrackOrientationMatchesAVFoundationForRawAndCorrectedMarkerVideos() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("PIPORIENT-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let backURL = directory.appendingPathComponent("back.mov")
        try makeVideo(at: backURL, width: 120, height: 120, transform: .identity)

        let transforms = [
            CGAffineTransform(rotationAngle: .pi / 2),
            CGAffineTransform(rotationAngle: -.pi / 2),
            CGAffineTransform(rotationAngle: .pi),
            CGAffineTransform(rotationAngle: .pi / 2)
                .concatenating(CGAffineTransform(scaleX: -1, y: 1))
        ]
        let markerPixels = try makePiPOrientationMarkerBuffer()
        for (index, transform) in transforms.enumerated() {
            let frontURL = directory.appendingPathComponent("front-\(index).mov")
            try makeVideo(
                at: frontURL,
                width: 120,
                height: 120,
                transform: transform,
                pixelBuffer: markerPixels
            )
            let expectedGenerator = AVAssetImageGenerator(asset: AVURLAsset(url: frontURL))
            expectedGenerator.appliesPreferredTrackTransform = true
            let expectedFrame = try expectedGenerator.copyCGImage(at: .zero, actualTime: nil)
            let mainPane: MultiCamPreviewPane = index.isMultiple(of: 2) ? .back : .front
            let sampleRegion = mainPane == .back
                ? CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5)
                : CGRect(x: 0, y: 0, width: 1, height: 1)
            let samplePoints = mainPane == .back
                ? [CGPoint(x: 0.25, y: 0.25), CGPoint(x: 0.75, y: 0.25),
                   CGPoint(x: 0.25, y: 0.75), CGPoint(x: 0.75, y: 0.75)]
                : [CGPoint(x: 0.15, y: 0.15), CGPoint(x: 0.85, y: 0.15),
                   CGPoint(x: 0.15, y: 0.85), CGPoint(x: 0.85, y: 0.85)]
            let expectedColors = try markerColors(
                in: expectedFrame,
                normalizedRegion: CGRect(x: 0, y: 0, width: 1, height: 1),
                points: samplePoints
            )
            let configuration = MultiCamPreviewConfiguration(
                mode: .pictureInPicture,
                mainPane: mainPane,
                pipRect: MultiCamPreviewNormalizedRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5),
                pipMask: .circle
            )

            for corrected in [false, true] {
                let outputURL = try await DualCapturePiPVideoProcessor().process(
                    frontURL: frontURL,
                    backURL: backURL,
                    configuration: configuration,
                    finalMixAudioURL: nil,
                    metadataSnapshot: nil,
                    correctedOffsetsFromCommonStart: corrected ? [0, 0] : nil
                )
                let outputGenerator = AVAssetImageGenerator(asset: AVURLAsset(url: outputURL))
                outputGenerator.appliesPreferredTrackTransform = false
                let outputFrame = try outputGenerator.copyCGImage(at: .zero, actualTime: nil)
                let actualColors = try markerColors(
                    in: outputFrame,
                    normalizedRegion: sampleRegion,
                    points: samplePoints
                )
                XCTAssertEqual(
                    actualColors,
                    expectedColors,
                    "PiP must preserve AVFoundation's displayed marker orientation for transform \(transform), corrected=\(corrected), mainPane=\(mainPane)."
                )
            }
        }
    }

    func testCorrectedPiPTimelineTrimsToSharedVideoAndAudioOverlap() {
        let window = DualCapturePiPVideoProcessor.alignedTimelineWindow(
            backOffset: -0.2,
            backTrackStart: 0,
            backDuration: 2,
            frontOffset: 0.4,
            frontTrackStart: 0,
            frontDuration: 2,
            audioOffset: 0,
            audioTrackStart: 0,
            audioDuration: 2
        )

        XCTAssertEqual(window?.commonStartSeconds ?? .nan, 0.4, accuracy: 0.0001)
        XCTAssertEqual(window?.durationSeconds ?? .nan, 1.4, accuracy: 0.0001)
        XCTAssertEqual(window?.backSourceStartSeconds ?? .nan, 0.6, accuracy: 0.0001)
        XCTAssertEqual(window?.frontSourceStartSeconds ?? .nan, 0, accuracy: 0.0001)
        XCTAssertEqual(window?.audioSourceStartSeconds ?? .nan, 0.4, accuracy: 0.0001)
    }

    func testCorrectedPiPStartsAtFirstRealSegmentAfterLeadingEmptyEdits() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("PIPEDIT-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let frontURL = directory.appendingPathComponent("front-leading-edit.mov")
        let backURL = directory.appendingPathComponent("back-leading-edit.mov")
        try makeVideo(
            at: frontURL,
            width: 160,
            height: 120,
            transform: .identity,
            firstPresentationTimeSeconds: 0.1,
            frameCount: 6
        )
        try makeVideo(
            at: backURL,
            width: 160,
            height: 120,
            transform: .identity,
            firstPresentationTimeSeconds: 0.2,
            frameCount: 6
        )
        let configuration = MultiCamPreviewConfiguration(
            mode: .pictureInPicture,
            mainPane: .back,
            pipRect: MultiCamPreviewNormalizedRect(x: 0.1, y: 0.1, width: 0.35, height: 0.35),
            pipMask: .circle
        )

        let maybeWindow = try await DualCapturePiPVideoProcessor.correctedTimelineWindow(
            frontURL: frontURL,
            backURL: backURL,
            finalMixAudioURL: nil,
            configuration: configuration,
            offsetsFromCommonStart: [0, 0]
        )
        let window = try XCTUnwrap(maybeWindow)
        XCTAssertEqual(window.commonStartSeconds, 0.2, accuracy: 0.002)
        XCTAssertEqual(window.durationSeconds, 0.1, accuracy: 0.005)
        XCTAssertEqual(window.backSourceStartSeconds, 0.2, accuracy: 0.002)
        XCTAssertEqual(window.frontSourceStartSeconds, 0.2, accuracy: 0.002)

        let pipURL = try await DualCapturePiPVideoProcessor().process(
            frontURL: frontURL,
            backURL: backURL,
            configuration: configuration,
            finalMixAudioURL: nil,
            metadataSnapshot: nil,
            correctedOffsetsFromCommonStart: [0, 0]
        )
        let pipAsset = AVURLAsset(url: pipURL)
        let image = try AVAssetImageGenerator(asset: pipAsset).copyCGImage(at: .zero, actualTime: nil)
        XCTAssertGreaterThan(image.width, 0)
        XCTAssertGreaterThan(image.height, 0)
        let duration = try await pipAsset.load(.duration)
        XCTAssertEqual(duration.seconds, 0.1, accuracy: 0.02)
    }

    func testCorrectedPiPRejectsInternalEmptyEditWithoutDiscardingLaterMedia() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("PIPGAP-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let sourceURL = directory.appendingPathComponent("source.mov")
        let gappedURL = directory.appendingPathComponent("gapped.mov")
        let backURL = directory.appendingPathComponent("back.mov")
        try makeVideo(at: sourceURL, width: 160, height: 120, transform: .identity, frameCount: 12)
        try makeVideo(at: backURL, width: 160, height: 120, transform: .identity, frameCount: 12)

        let sourceAsset = AVURLAsset(url: sourceURL)
        let sourceTracks = try await sourceAsset.loadTracks(withMediaType: .video)
        let sourceTrack = try XCTUnwrap(sourceTracks.first)
        let composition = AVMutableComposition()
        let compositionTrack = try XCTUnwrap(composition.addMutableTrack(
            withMediaType: .video,
            preferredTrackID: kCMPersistentTrackID_Invalid
        ))
        let firstRange = CMTimeRange(start: .zero, duration: CMTime(value: 3, timescale: 30))
        let laterRange = CMTimeRange(
            start: CMTime(value: 6, timescale: 30),
            duration: CMTime(value: 3, timescale: 30)
        )
        try compositionTrack.insertTimeRange(firstRange, of: sourceTrack, at: .zero)
        try compositionTrack.insertTimeRange(laterRange, of: sourceTrack, at: CMTime(value: 6, timescale: 30))
        guard let exporter = AVAssetExportSession(
            asset: composition,
            presetName: AVAssetExportPresetPassthrough
        ) else {
            XCTFail("Passthrough exporter should be available for the internal-gap fixture")
            return
        }
        try await exporter.export(to: gappedURL, as: .mov)

        let gappedAsset = AVURLAsset(url: gappedURL)
        let gappedTracks = try await gappedAsset.loadTracks(withMediaType: .video)
        let gappedTrack = try XCTUnwrap(gappedTracks.first)
        let segments = try await gappedTrack.load(.segments)
        let mediaSegments = segments.filter { !$0.isEmpty }.sorted {
            CMTimeCompare($0.timeMapping.target.start, $1.timeMapping.target.start) < 0
        }
        XCTAssertEqual(mediaSegments.count, 2, "Fixture must retain both sides of the internal gap")
        guard mediaSegments.count == 2 else { return }
        let firstMediaEnd = CMTimeRangeGetEnd(mediaSegments[0].timeMapping.target)
        let secondMediaStart = mediaSegments[1].timeMapping.target.start
        XCTAssertEqual(CMTimeGetSeconds(firstMediaEnd), 0.1, accuracy: 0.002)
        XCTAssertEqual(CMTimeGetSeconds(secondMediaStart), 0.2, accuracy: 0.002)
        XCTAssertTrue(segments.contains { segment in
            segment.isEmpty
                && segment.timeMapping.target.start.seconds <= 0.1
                && CMTimeRangeGetEnd(segment.timeMapping.target).seconds >= 0.2
        }, "Fixture must expose the edit gap as an empty track segment")

        let configuration = MultiCamPreviewConfiguration(
            mode: .pictureInPicture,
            mainPane: .back,
            pipRect: MultiCamPreviewNormalizedRect(x: 0.1, y: 0.1, width: 0.35, height: 0.35),
            pipMask: .circle
        )
        let window = try await DualCapturePiPVideoProcessor.correctedTimelineWindow(
            frontURL: gappedURL,
            backURL: backURL,
            finalMixAudioURL: nil,
            configuration: configuration,
            offsetsFromCommonStart: [0, 0]
        )
        XCTAssertNil(window, "A discontiguous role track must not be shortened to its first media island")

        let originalBytes = try Data(contentsOf: gappedURL)
        do {
            _ = try await DualCapturePiPVideoProcessor().process(
                frontURL: gappedURL,
                backURL: backURL,
                configuration: configuration,
                finalMixAudioURL: nil,
                metadataSnapshot: nil,
                correctedOffsetsFromCommonStart: [0, 0]
            )
            XCTFail("PiP must fail closed when a required role has an internal media gap")
        } catch {
            XCTAssertTrue(FileManager.default.fileExists(atPath: gappedURL.path))
            XCTAssertEqual(try Data(contentsOf: gappedURL), originalBytes)
        }
    }

    func testCorrectedPiPTimelineRejectsMissingOverlapAndNonfiniteOffsets() {
        XCTAssertNil(DualCapturePiPVideoProcessor.alignedTimelineWindow(
            backOffset: 0,
            backTrackStart: 0,
            backDuration: 1,
            frontOffset: 2,
            frontTrackStart: 0,
            frontDuration: 1
        ))
        XCTAssertNil(DualCapturePiPVideoProcessor.alignedTimelineWindow(
            backOffset: .infinity,
            backTrackStart: 0,
            backDuration: 1,
            frontOffset: 0,
            frontTrackStart: 0,
            frontDuration: 1
        ))
    }

    func testDenoisedVideoProcessorExportsDerivativeAndPreservesOriginal() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("DENOI90401-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let sourceURL = directory.appendingPathComponent("source.mov")
        try makeVideo(at: sourceURL, width: 160, height: 120, transform: .identity)

        let outputURL = try await CameraDenoisedVideoProcessor().process(
            sourceURL: sourceURL,
            metadataSnapshot: nil
        )

        XCTAssertTrue(FileManager.default.fileExists(atPath: sourceURL.path))
        XCTAssertNotEqual(sourceURL, outputURL)
        let output = AVURLAsset(url: outputURL)
        let tracks = try await output.loadTracks(withMediaType: .video)
        let duration = try await output.load(.duration)
        XCTAssertEqual(tracks.count, 1)
        XCTAssertGreaterThan(duration.seconds, 0)
    }

    func testOMNMX1015ANormalMicrophonePacketsSurviveVideoDenoiseWithoutAudioProcessing() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("OMNMX1015A-normal-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let video = root.appendingPathComponent("video.mov")
        let audio = root.appendingPathComponent("audio.wav")
        let source = root.appendingPathComponent("source.mov")
        try makeVideo(at: video, width: 160, height: 120, transform: .identity, frameCount: 12)
        try makeWAV(at: audio, duration: 0.3, frequency: 880)
        try await makeMovieWithDelayedAudio(videoURL: video, audioURL: audio,
                                           outputURL: source, audioStartSeconds: 0.05)
        let output = try await CameraDenoisedVideoProcessor().process(sourceURL: source, metadataSnapshot: nil)
        func packets(_ url: URL) async throws -> (data: Data, firstPTS: Double) {
            let asset = AVURLAsset(url: url)
            let tracks = try await asset.loadTracks(withMediaType: .audio)
            let reader = try AVAssetReader(asset: asset)
            let track = try XCTUnwrap(tracks.first)
            let sink = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
            reader.add(sink)
            XCTAssertTrue(reader.startReading())
            var data = Data()
            var firstPTS: Double?
            while let sample = sink.copyNextSampleBuffer() {
                firstPTS = firstPTS ?? CMSampleBufferGetPresentationTimeStamp(sample).seconds
                // Marker samples without payload carry no packets to compare.
                guard let block = CMSampleBufferGetDataBuffer(sample) else { continue }
                let size = CMBlockBufferGetDataLength(block)
                var bytes = [UInt8](repeating: 0, count: size)
                XCTAssertEqual(CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: size, destination: &bytes), kCMBlockBufferNoErr)
                data.append(contentsOf: bytes)
            }
            XCTAssertEqual(reader.status, .completed)
            return (data, try XCTUnwrap(firstPTS))
        }
        let before = try await packets(source), after = try await packets(output)
        XCTAssertFalse(before.data.isEmpty)
        XCTAssertEqual(after.data, before.data)
        XCTAssertEqual(after.firstPTS, before.firstPTS, accuracy: 0.001)
    }

    func testCRITFL1005WriterKeepsSelectedBitrateWhenStorageEstimateIsLow() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("CRITFL1005-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let planRecorded = expectation(description: "Production writer bitrate plan")
        let coordinator = DualCaptureRecordingCoordinator(
            frontURL: directory.appendingPathComponent("front.mov"),
            backURL: directory.appendingPathComponent("back.mov"),
            audioRoutes: [], frontAudioRouteID: nil, backAudioRouteID: nil, stemURLs: [:],
            videoCodec: .hevc, hdrEnabled: false, frontFrameRate: 30, backFrameRate: 30,
            videoRotationAngle: 0,
            diagnosticRecorder: { event, fields in
                guard event == "multicam_encoding_bitrate_plan" else { return }
                XCTAssertEqual(fields["front_requested_bps"], "6842880")
                XCTAssertEqual(fields["back_requested_bps"], "6842880")
                XCTAssertEqual(fields["front_applied_bps"], fields["front_requested_bps"])
                XCTAssertEqual(fields["back_applied_bps"], fields["back_requested_bps"])
                XCTAssertEqual(fields["constrained"], "false")
                XCTAssertEqual(fields["storage_budget_state"], "over")
                XCTAssertEqual(fields["storage_budget_advisory"], "true")
                planRecorded.fulfill()
            },
            storageBudget: DualCaptureStorageBudget(measuredWriteBytesPerSecond: 1),
            isCriticalResourcePressure: { false }
        )
        let pixelBuffer = try makePixelBuffer(width: 1_920, height: 1_080)
        let format = try XCTUnwrap(makeFormatDescription(for: pixelBuffer))
        let origin = CMClockGetTime(CMClockGetHostTimeClock())
        for frame in 0..<4 {
            var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 30),
                presentationTimeStamp: CMTimeAdd(origin, CMTime(value: Int64(frame), timescale: 30)),
                decodeTimeStamp: .invalid)
            var sample: CMSampleBuffer?
            let status = CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault,
                imageBuffer: pixelBuffer, formatDescription: format, sampleTiming: &timing,
                sampleBufferOut: &sample)
            XCTAssertEqual(status, noErr)
            let ready = try XCTUnwrap(sample)
            coordinator.appendVideo(ready, side: .front)
            coordinator.appendVideo(ready, side: .back)
            try await Task.sleep(for: .milliseconds(frame == 0 ? 300 : 34))
        }
        let output = try await coordinator.finish()
        await fulfillment(of: [planRecorded], timeout: 2)
        XCTAssertGreaterThan(output.frontFrameCount, 0)
        XCTAssertGreaterThan(output.backFrameCount, 0)
    }

    func testA18MIC1005OriginalAudioRecoveryKeepsPacketsRawFilesAndPhotosIdentity() async throws {
        let authorization = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        try XCTSkipUnless(authorization == .authorized || authorization == .limited,
                          "Requires real Photos transaction and readback")
        // SAVEFMT1030: the save container is process-wide and follows the host's stored choice; an MP4 pass-through
        // drops the QuickTime track names this test reads. It checks the MOV original, so pin MOV for the test.
        var movSettings = ShotGuideCaptureSettings.default
        movSettings.videoContainerChoice = .mov
        SaveFormatConverter.update(from: movSettings)
        defer { SaveFormatConverter.update(from: .default) }
        let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                  appropriateFor: nil, create: true)
        let directory = support.appendingPathComponent("ShotGuide/A18MIC1005-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let back = directory.appendingPathComponent("back.mov")
        let front = directory.appendingPathComponent("front.mov")
        let frontVideo = directory.appendingPathComponent("front-video.mov")
        let microphone = directory.appendingPathComponent("microphone.wav")
        try makeVideo(at: back, width: 320, height: 240, transform: .identity, frameCount: 30, codec: .hevc)
        try makeVideo(at: frontVideo, width: 320, height: 240, transform: .identity, frameCount: 30, codec: .hevc)
        try makeWAV(at: microphone, duration: 1, frequency: 880)
        try await makeMovieWithDelayedAudio(videoURL: frontVideo, audioURL: microphone,
                                             outputURL: front, audioStartSeconds: 0)
        let originalBytes = try [back, front].map { try Data(contentsOf: $0) }
        let tracks = [AirPodsAudioJournal.Role.iPhone, .AirPods].map { role in
            AirPodsAudioJournal.Track(role: role, inputUID: "fixture-\(role.rawValue)", segments: [
                .init(fileURL: microphone, hostStartSeconds: 100, frameCount: 48_000,
                      sampleRate: 48_000, inputUID: "fixture-\(role.rawValue)")])
        }
        let plan = AirPodsMovieAudioPlan(take: .init(mode: .dualRoute, tracks: tracks,
                                                    finishedAt: Date()), videoHostStartSeconds: 100)
        var job = DeferredCaptureJob(directory: directory, originalVideoURLs: [back, front],
                                    airPodsAudioPlan: plan, denoise: false)
        // Simulate a restart with a usable movie but no recovered audio.
        let staleStage = directory.appendingPathComponent("DeferredOutputs/original-0-independent-audio.mov")
        try FileManager.default.createDirectory(at: staleStage.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: back, to: staleStage)
        let staleAudio = try await AVURLAsset(url: staleStage).loadTracks(withMediaType: .audio)
        XCTAssertTrue(staleAudio.isEmpty)
        job.completedOutputs["original.0.independent-audio"] = staleStage
        try await DeferredCaptureProcessing.shared.enqueue(job)
        async let first = DeferredCaptureProcessing.shared.saveOriginals(jobID: job.id)
        async let concurrent = DeferredCaptureProcessing.shared.saveOriginals(jobID: job.id)
        let (identifiers, repeated) = try await (first, concurrent)
        XCTAssertEqual(identifiers.count, 2)
        XCTAssertEqual(repeated, identifiers)

        func packets(_ url: URL) async throws -> [Data] {
            let asset = AVURLAsset(url: url)
            let videoTracks = try await asset.loadTracks(withMediaType: .video)
            let reader = try AVAssetReader(asset: asset)
            let output = AVAssetReaderTrackOutput(track: try XCTUnwrap(videoTracks.first), outputSettings: nil)
            reader.add(output); XCTAssertTrue(reader.startReading())
            var values: [Data] = []
            while let sample = output.copyNextSampleBuffer() {
                guard CMSampleBufferGetTotalSampleSize(sample) > 0 else { continue }
                let block = try XCTUnwrap(CMSampleBufferGetDataBuffer(sample))
                var data = Data(count: CMBlockBufferGetDataLength(block))
                data.withUnsafeMutableBytes { _ = CMBlockBufferCopyDataBytes(block, atOffset: 0,
                    dataLength: $0.count, destination: $0.baseAddress!) }
                values.append(data)
            }
            XCTAssertEqual(reader.status, .completed)
            return values
        }
        for (index, original) in [back, front].enumerated() {
            let photo = try XCTUnwrap(PHAsset.fetchAssets(withLocalIdentifiers: [identifiers[index]], options: nil).firstObject)
            let resource = try XCTUnwrap(PHAssetResource.assetResources(for: photo).first { $0.type == .video })
            // FILENAME1031: originals are saved as `<yyyyMMdd>_<HHmmss>_Original[_n].<ext>`.
            XCTAssertNotNil(resource.originalFilename.range(of: #"^\d{8}_\d{6}_Original(_\d+)?\.\w+$"#,
                                                            options: .regularExpression), resource.originalFilename)
            let readback = directory.appendingPathComponent("photos-\(index).mov")
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                PHAssetResourceManager.default().writeData(for: resource, toFile: readback, options: nil) { error in
                    if let error { continuation.resume(throwing: error) } else { continuation.resume() }
                }
            }
            let inputPackets = try await packets(original)
            let savedPackets = try await packets(readback)
            XCTAssertEqual(savedPackets, inputPackets, "Original video packets must survive audio recovery")
            let audio = try await AVURLAsset(url: readback).loadTracks(withMediaType: .audio)
            XCTAssertEqual(audio.count, index == 0 ? 2 : 1, "Existing native microphone audio remains untouched")
            if index == 0 {
                var names: [String] = []
                for track in audio {
                    let metadata = try await track.load(.metadata)
                    let named = try XCTUnwrap(metadata.first { $0.identifier == .quickTimeUserDataTrackName })
                    let name = try await named.load(.stringValue)
                    names.append(try XCTUnwrap(name))
                    let range = try await track.load(.timeRange)
                    XCTAssertEqual(range.duration.seconds, 1, accuracy: 0.002)
                }
                XCTAssertEqual(names, ["iPhone", "AirPods"], "Never label shared audio as a directional microphone")
            }
        }
        let journal = directory.appendingPathComponent("deferred-processing.json")
        var checkpoint = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: journal)) as? [String: Any])
        XCTAssertEqual((checkpoint["photoIdentifiers"] as? [String: String])?[back.path], identifiers[0])
        XCTAssertEqual((checkpoint["photoIdentifiers"] as? [String: String])?[front.path], identifiers[1])
        checkpoint["photoIdentifiers"] = [String: String]()
        try JSONSerialization.data(withJSONObject: checkpoint).write(to: journal, options: .atomic)
        let recovered = try await DeferredCaptureProcessing.shared.saveOriginals(jobID: job.id)
        XCTAssertEqual(recovered, identifiers, "A lost Photos checkpoint must reuse both original identities")
        XCTAssertEqual(try [back, front].map { try Data(contentsOf: $0) }, originalBytes)
    }

    func testQUEUE27001ConcurrentOriginalSaveAndLostCheckpointReusePhotosAsset() async throws {
        let authorization = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        try XCTSkipUnless(authorization == .authorized || authorization == .limited,
                          "Requires granted Photos access; this is a real PhotoKit transaction test")
        let root = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                               appropriateFor: nil, create: true)
        let directory = root.appendingPathComponent("ShotGuide/QUEUE27001-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appendingPathComponent("queue-fixture.mov")
        try makeVideo(at: source, width: 160, height: 120, transform: .identity)
        let sourceBytes = try Data(contentsOf: source)
        let job = DeferredCaptureJob(directory: directory, originalVideoURLs: [source], denoise: false)
        try await DeferredCaptureProcessing.shared.enqueue(job)
        async let first = DeferredCaptureProcessing.shared.saveOriginals(jobID: job.id)
        async let concurrent = DeferredCaptureProcessing.shared.saveOriginals(jobID: job.id)
        let (identifiers, repeated) = try await (first, concurrent)
        XCTAssertEqual(identifiers.count, 1)
        XCTAssertEqual(repeated, identifiers)
        XCTAssertEqual(PHAsset.fetchAssets(withLocalIdentifiers: identifiers, options: nil).count, 1)

        // Reproduce a process ending after the Photos transaction but before
        // the identifier checkpoint. Recovery must find the existing asset.
        let journal = directory.appendingPathComponent("deferred-processing.json")
        var checkpoint = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: journal)) as? [String: Any])
        checkpoint["photoIdentifiers"] = [String: String]()
        try JSONSerialization.data(withJSONObject: checkpoint).write(to: journal, options: .atomic)
        let recovered = try await DeferredCaptureProcessing.shared.saveOriginals(jobID: job.id)
        XCTAssertEqual(recovered, identifiers)
        XCTAssertEqual(try Data(contentsOf: source), sourceBytes)
        let restored = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: journal)) as? [String: Any])
        XCTAssertEqual((restored["photoIdentifiers"] as? [String: String])?[source.path], identifiers.first)
        XCTAssertEqual(restored["priorityCompleted"] as? Bool, false)
    }

    func testQUEUE27001RelocatedLostCheckpointFindsOldPhotosFilename() async throws {
        let authorization = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        try XCTSkipUnless(authorization == .authorized || authorization == .limited,
                          "Requires granted Photos access")
        let take = "QUEUE27001-\(UUID().uuidString)"
        let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                  appropriateFor: nil, create: true)
        let current = support.appendingPathComponent("ShotGuide/\(take)")
        let old = URL(fileURLWithPath: "/previous-container/Library/Application Support/ShotGuide/\(take)")
        try FileManager.default.createDirectory(at: current, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: current) }
        let source = current.appendingPathComponent("relocation-fixture.mov")
        let oldSource = old.appendingPathComponent(source.lastPathComponent)
        try makeVideo(at: source, width: 160, height: 120, transform: .identity)
        let date = try XCTUnwrap(source.resourceValues(forKeys: [.creationDateKey]).creationDate)
        var existingIdentifier: String?
        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCreationRequest.forAsset()
            request.creationDate = date
            let options = PHAssetResourceCreationOptions()
            options.originalFilename = CameraCaptureController.photoLibraryOriginalFilename(for: oldSource)
            request.addResource(with: .video, fileURL: source, options: options)
            existingIdentifier = request.placeholderForCreatedAsset?.localIdentifier
        }
        let identifier = try XCTUnwrap(existingIdentifier)
        let job = DeferredCaptureJob(directory: old, originalVideoURLs: [oldSource], denoise: false)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let journal = current.appendingPathComponent("deferred-processing.json")
        try encoder.encode(job).write(to: journal, options: .atomic)
        let recovered = try await DeferredCaptureProcessing.shared.saveOriginals(jobID: job.id)
        XCTAssertEqual(recovered, [identifier])
        let restored = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: journal)) as? [String: Any])
        XCTAssertEqual((restored["photoIdentifiers"] as? [String: String])?[source.path], identifier)
        XCTAssertEqual(restored["storagePolicy"] as? String, "originalAndProcessed")
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
    }

    func testDenoisedVideoProcessorRetriesOnlyMediaServicesResetWithinBound() {
        let reset = NSError(
            domain: AVFoundationErrorDomain,
            code: AVError.mediaServicesWereReset.rawValue
        )
        XCTAssertEqual(
            CameraDenoisedVideoProcessor.mediaServicesRetryDelayMilliseconds(
                after: reset,
                failedAttempt: 1
            ),
            750
        )
        XCTAssertEqual(
            CameraDenoisedVideoProcessor.mediaServicesRetryDelayMilliseconds(
                after: reset,
                failedAttempt: 2
            ),
            1_500
        )
        XCTAssertEqual(
            CameraDenoisedVideoProcessor.mediaServicesRetryDelayMilliseconds(
                after: reset,
                failedAttempt: 3
            ),
            3_000
        )
        XCTAssertNil(
            CameraDenoisedVideoProcessor.mediaServicesRetryDelayMilliseconds(
                after: reset,
                failedAttempt: 4
            )
        )
        XCTAssertNil(
            CameraDenoisedVideoProcessor.mediaServicesRetryDelayMilliseconds(
                after: NSError(
                    domain: AVFoundationErrorDomain,
                    code: AVError.exportFailed.rawValue
                ),
                failedAttempt: 1
            )
        )
    }

    func testPreviewFrameCopyDoesNotRetainCameraOwnedBuffer() throws {
        let source = try makePatternedPixelBuffer(width: 16, height: 12)
        let destination = try makePixelBuffer(width: 16, height: 12)

        XCTAssertTrue(CameraSensorDriver.copyPixelBuffer(source, to: destination))

        CVPixelBufferLockBaseAddress(source, .readOnly)
        CVPixelBufferLockBaseAddress(destination, .readOnly)
        defer {
            CVPixelBufferUnlockBaseAddress(destination, .readOnly)
            CVPixelBufferUnlockBaseAddress(source, .readOnly)
        }
        let sourceBase = try XCTUnwrap(CVPixelBufferGetBaseAddress(source))
        let destinationBase = try XCTUnwrap(CVPixelBufferGetBaseAddress(destination))
        let sourceData = Data(bytes: sourceBase, count: CVPixelBufferGetDataSize(source))
        let destinationData = Data(
            bytes: destinationBase,
            count: CVPixelBufferGetDataSize(destination)
        )
        XCTAssertEqual(destinationData, sourceData)
    }

    func testResourcePressureTokenMatchesGeneration() {
        let pressureToken = CameraResourcePressureToken(
            lifecycleGeneration: 7,
            recordingEpoch: 11
        )
        XCTAssertTrue(pressureToken.matches(lifecycleGeneration: 7, recordingEpoch: 11))
        XCTAssertFalse(pressureToken.matches(lifecycleGeneration: 8, recordingEpoch: 11))
        XCTAssertFalse(pressureToken.matches(lifecycleGeneration: 7, recordingEpoch: 12))
    }

    func testDNGMetadataBuildsCalibrationProfile() throws {
        let properties: [CFString: Any] = [
            kCGImagePropertyPixelWidth: 4032,
            kCGImagePropertyPixelHeight: 3024,
            kCGImagePropertyExifDictionary: [
                kCGImagePropertyExifISOSpeedRatings: [80]
            ],
            kCGImagePropertyDNGDictionary: [
                kCGImagePropertyDNGUniqueCameraModel: "Fixture Camera",
                kCGImagePropertyDNGBlackLevel: [64, 64, 64, 64],
                kCGImagePropertyDNGWhiteLevel: 4095,
                kCGImagePropertyDNGNoiseProfile: [0.01, 0.0004, 0.02, 0.0008],
                kCGImagePropertyDNGColorMatrix1: [1, 0, 0, 0, 1, 0, 0, 0, 1],
                kCGImagePropertyDNGAsShotNeutral: [0.5, 1, 0.7],
                kCGImagePropertyDNGLensInfo: [6.86, 6.86, 1.78, 1.78]
            ]
        ]

        let profile = try XCTUnwrap(
            CameraDNGMetadataReader.profile(properties: properties, lensIdentifier: "wide")
        )
        XCTAssertTrue(profile.isUsable)
        XCTAssertEqual(profile.noise.shotNoiseCoefficient, 0.015, accuracy: 0.000_001)
        XCTAssertEqual(profile.noise.readNoiseVariance, 0.0006, accuracy: 0.000_001)
        XCTAssertEqual(profile.lens.focalLengthMillimeters, 6.86)
        XCTAssertEqual(profile.source, "public_dng_metadata")
    }

    func testCRITFL1005ThermalAndPowerPreserveRequestedQualityUntilCritical() {
        let nominal = CameraQualityPolicy.decision(
            requested: .maximum,
            thermalState: .nominal,
            lowPowerMode: false
        )
        XCTAssertEqual(nominal.effective, .maximum)
        for thermal in [ProcessInfo.ThermalState.fair, .serious] {
            for power in [false, true] {
                let result = CameraQualityPolicy.decision(requested: .maximum, thermalState: thermal, lowPowerMode: power)
                XCTAssertEqual(result.effective, .maximum)
                XCTAssertFalse(result.requiresNativeFallback)
                XCTAssertTrue(result.shouldUseExpensiveFilters)
                XCTAssertTrue(result.shouldUsePortraitDepth)
            }
        }

        let critical = CameraQualityPolicy.decision(
            requested: .maximum,
            thermalState: .critical,
            lowPowerMode: false
        )
        XCTAssertEqual(critical.effective, .economy)

        let lowPower = CameraQualityPolicy.decision(
            requested: .maximum,
            thermalState: .nominal,
            lowPowerMode: true
        )
        XCTAssertEqual(lowPower.effective, .maximum)

        let memoryPressure = CameraQualityPolicy.decision(
            requested: .enhanced,
            thermalState: .nominal,
            lowPowerMode: false,
            memoryPressure: true
        )
        XCTAssertTrue(memoryPressure.requiresNativeFallback)
        XCTAssertTrue(memoryPressure.memoryPressure)
        XCTAssertEqual(memoryPressure.effective, .economy)
    }

    func testNativeFallbackPreservesInputAndRecordsProvenance() throws {
        let buffer = try makePixelBuffer(width: 8, height: 6)
        let result = try CameraFrameProcessor().process(
            pixelBuffer: buffer,
            options: CameraProcessingOptions(
                pipeline: .nativeFallback,
                fallbackReason: .thermalPressure
            )
        )
        XCTAssertEqual(result.metadata.pipeline, .nativeFallback)
        XCTAssertEqual(result.metadata.fallbackReason, .thermalPressure)
        XCTAssertTrue(result.metadata.appliedFeatures.isEmpty)
        XCTAssertEqual(result.image.extent.width, 8)
    }

    func testQualityAdoptionGateRejectsRegressionAndLowPreference() {
        let baseline = CameraQualityMetrics(
            snr: 20, mtf50: 100, dynamicRangeStops: 12,
            deltaE2000: 2, ghostingScore: 1, temporalFlicker: 1,
            droppedFrameRate: 0.1, blindPreference: 0.5
        )
        let candidate = CameraQualityMetrics(
            snr: 18, mtf50: 100, dynamicRangeStops: 12,
            deltaE2000: 2, ghostingScore: 1, temporalFlicker: 1,
            droppedFrameRate: 0.1, blindPreference: 0.55
        )
        let result = CameraQualityAdoptionGate().evaluate(candidate: candidate, baseline: baseline)
        XCTAssertFalse(result.passed)
        XCTAssertTrue(result.reasons.contains("snr_regressed"))
        XCTAssertTrue(result.reasons.contains("blind_preference_below_gate"))
    }

    func testBurstPlanAndCalibrationModelsRejectInvalidDimensions() {
        let plan = CameraBurstFramePlan(
            strategy: .constantExposure,
            frameCount: 0,
            exposureValues: [0, 0],
            maximumDuration: -1,
            requiresStableScene: true
        )
        XCTAssertEqual(plan.frameCount, 1)
        XCTAssertEqual(plan.maximumDuration, 0)

        let profile = CameraCalibrationProfile(
            identifier: "test",
            deviceModel: "simulator",
            lensIdentifier: "wide",
            width: 8,
            height: 6,
            isoMinimum: 25,
            isoMaximum: 6400,
            blackLevel: [64],
            whiteLevel: 4095,
            noise: CameraNoiseProfile(shotNoiseCoefficient: 1, readNoiseVariance: 2),
            color: CameraColorCalibrationProfile(colorMatrix: Array(repeating: 0, count: 9)),
            lens: CameraLensCalibrationProfile(),
            source: "measured"
        )
        XCTAssertTrue(profile.isUsable)
    }

    func testBurstMergerRegistersAndAveragesStableFrames() async throws {
        let first = try makePatternedPixelBuffer(width: 128, height: 96)
        let second = try makePatternedPixelBuffer(width: 128, height: 96)
        let merged = await CameraBurstMerger().merge(pixelBuffers: [first, second])
        let result = try XCTUnwrap(merged)
        XCTAssertTrue(result.decision.accepted)
        XCTAssertEqual(result.decision.outputPipeline, .shotGuideBurst)
        XCTAssertGreaterThanOrEqual(result.alignment.alignedFrameCount, 2)
        XCTAssertTrue(result.alignment.isReliable)
        XCTAssertEqual(result.image.extent, CGRect(x: 0, y: 0, width: 128, height: 96))
    }

    func testProcessingOptionsDecodesLegacyPayloadWithQualityDefaults() throws {
        let legacyPayload = Data(#"{"quality":"economy"}"#.utf8)
        let options = try JSONDecoder().decode(
            CameraProcessingOptions.self,
            from: legacyPayload
        )

        XCTAssertEqual(options.quality, .economy)
        XCTAssertTrue(options.automaticAdjustment)
        XCTAssertTrue(options.hdrLikeTone)
        XCTAssertTrue(options.lowLightRecovery)
        XCTAssertTrue(options.portraitDepth)
        XCTAssertEqual(options.style, .natural)
        XCTAssertEqual(options.pipeline, .shotGuideCoreImage)
        XCTAssertEqual(options.fallbackReason, .none)
        XCTAssertNil(options.noiseProfile)
        XCTAssertNil(options.qualityPlan)
        XCTAssertEqual(options.thermal, .nominal)
        XCTAssertNil(options.motionScore)
        XCTAssertNil(options.ghostConfidence)
        XCTAssertNil(options.occlusionConfidence)
    }

    func testProcessorDoesNotMutateSourceAndReportsDimensions() throws {
        let buffer = try makePixelBuffer(width: 8, height: 6)
        let before = try pixelData(from: buffer)
        let result = try CameraFrameProcessor().process(
            pixelBuffer: buffer,
            options: CameraProcessingOptions(quality: .economy)
        )
        XCTAssertEqual(result.metadata.inputWidth, 8)
        XCTAssertEqual(result.metadata.inputHeight, 6)
        XCTAssertTrue(result.metadata.sourceIsUnmodified)
        XCTAssertEqual(result.metadata.qualityDecision.appliedLevel, .q0)
        XCTAssertEqual(result.image.extent.width, 8)
        XCTAssertEqual(result.image.extent.height, 6)
        XCTAssertEqual(try pixelData(from: buffer), before)
    }

    func testExplicitQualityContextAppliesQ1AndQ2Readback() throws {
        let sourceBuffer = try makePatternedPixelBuffer(width: 16, height: 12)
        let source = CIImage(cvPixelBuffer: sourceBuffer)
        let profile = NoiseProfileSnapshot.captureStart(
            captureID: "QLTY902141-q1-q2",
            mediaKind: .video,
            inputKind: .video,
            estimatedVariance: 0.25,
            strength: .standard,
            maximumFrameWindow: 5
        )
        let q1 = QualityProcessingPlan(
            tier: .reduced,
            stages: [.spatialDenoise, .temporalDenoise, .colorManagement, .outputEncode],
            maximumFrameCount: 2,
            preservesNativeISPResult: true,
            reason: "realtime_pipeline",
            qualityLevel: .q1,
            inputKind: .video,
            noiseProfile: profile,
            maximumInFlightFrames: 2
        )
        let q2 = QualityProcessingPlan(
            tier: .enhanced,
            stages: [.spatialDenoise, .temporalDenoise, .colorManagement, .outputEncode],
            maximumFrameCount: 3,
            preservesNativeISPResult: true,
            reason: "saved_quality_pipeline",
            qualityLevel: .q2,
            inputKind: .video,
            noiseProfile: profile,
            maximumInFlightFrames: 3
        )
        let frames = CameraProcessingFrameWindow(
            frames: [source, source, source],
            orientation: .up
        )

        let q1Result = try CameraFrameProcessor().process(
            pixelBuffer: sourceBuffer,
            options: CameraProcessingOptions(
                automaticAdjustment: false,
                hdrLikeTone: false,
                lowLightRecovery: false,
                portraitDepth: false,
                qualityPlan: q1,
                ghostConfidence: 0.95,
                occlusionConfidence: 0.95
            ),
            frameWindow: frames
        )
        XCTAssertEqual(q1Result.metadata.qualityDecision.appliedLevel, .q1)
        XCTAssertEqual(q1Result.metadata.qualityDecision.selectedFrameCount, 2)
        XCTAssertTrue(q1Result.metadata.appliedFeatures.contains("shotguide_spatial_denoise"))
        XCTAssertTrue(q1Result.metadata.appliedFeatures.contains("shotguide_temporal_denoise"))

        let q2Result = try CameraFrameProcessor().process(
            pixelBuffer: sourceBuffer,
            options: CameraProcessingOptions(
                automaticAdjustment: false,
                hdrLikeTone: false,
                lowLightRecovery: false,
                portraitDepth: false,
                qualityPlan: q2,
                ghostConfidence: 0.95,
                occlusionConfidence: 0.95
            ),
            frameWindow: frames
        )
        XCTAssertEqual(q2Result.metadata.qualityDecision.appliedLevel, .q2)
        XCTAssertEqual(q2Result.metadata.qualityDecision.selectedFrameCount, 3)
        let decodedMetadata = try JSONDecoder().decode(
            FrameProcessingMetadata.self,
            from: JSONEncoder().encode(q2Result.metadata)
        )
        XCTAssertEqual(decodedMetadata.qualityDecision, q2Result.metadata.qualityDecision)
    }

    func testQualityWindowMismatchFallsBackAtomicallyToQ0() throws {
        let sourceBuffer = try makePatternedPixelBuffer(width: 16, height: 12)
        let source = CIImage(cvPixelBuffer: sourceBuffer)
        let wrongSizeBuffer = try makePatternedPixelBuffer(width: 8, height: 12)
        let profile = NoiseProfileSnapshot.captureStart(
            captureID: "QLTY902141-window",
            mediaKind: .video,
            inputKind: .video,
            estimatedVariance: 0.25,
            strength: .standard
        )
        let plan = QualityProcessingPlan(
            tier: .reduced,
            stages: [.spatialDenoise, .temporalDenoise, .colorManagement, .outputEncode],
            maximumFrameCount: 2,
            preservesNativeISPResult: true,
            reason: "realtime_pipeline",
            qualityLevel: .q1,
            inputKind: .video,
            noiseProfile: profile,
            maximumInFlightFrames: 2
        )
        let options = CameraProcessingOptions(
            automaticAdjustment: false,
            hdrLikeTone: false,
            lowLightRecovery: false,
            portraitDepth: false,
            qualityPlan: plan,
            ghostConfidence: 0.95,
            occlusionConfidence: 0.95
        )

        let missing = try CameraFrameProcessor().process(
            pixelBuffer: sourceBuffer,
            options: options
        )
        XCTAssertEqual(missing.metadata.qualityDecision.appliedLevel, .q0)
        XCTAssertEqual(missing.metadata.qualityDecision.reason, "quality_frame_window_mismatch")
        XCTAssertEqual(missing.metadata.fallbackReason, .qualityFrameWindowMismatch)
        XCTAssertTrue(missing.metadata.appliedFeatures.isEmpty)

        let wrongSize = try CameraFrameProcessor().process(
            pixelBuffer: sourceBuffer,
            options: options,
            frameWindow: CameraProcessingFrameWindow(
                frames: [source, CIImage(cvPixelBuffer: wrongSizeBuffer)],
                orientation: .up
            )
        )
        XCTAssertEqual(wrongSize.metadata.qualityDecision.appliedLevel, .q0)
        XCTAssertEqual(wrongSize.metadata.qualityDecision.reason, "quality_frame_window_mismatch")
        XCTAssertEqual(wrongSize.metadata.fallbackReason, .qualityFrameWindowMismatch)

        let wrongDirection = try CameraFrameProcessor().process(
            pixelBuffer: sourceBuffer,
            options: options,
            frameWindow: CameraProcessingFrameWindow(
                frames: [source, source],
                orientation: .right
            )
        )
        XCTAssertEqual(wrongDirection.metadata.qualityDecision.appliedLevel, .q0)
        XCTAssertEqual(wrongDirection.metadata.qualityDecision.reason, "quality_frame_window_mismatch")
        XCTAssertEqual(wrongDirection.metadata.fallbackReason, .qualityFrameWindowMismatch)
    }

    func testQualityThermalMotionAndUnknownConfidenceGatesAreReadBack() throws {
        let buffer = try makePatternedPixelBuffer(width: 16, height: 12)
        let source = CIImage(cvPixelBuffer: buffer)
        let profile = NoiseProfileSnapshot.captureStart(
            captureID: "QLTY902141-gates",
            mediaKind: .video,
            inputKind: .video,
            estimatedVariance: 0.25,
            strength: .standard
        )
        let plan = QualityProcessingPlan(
            tier: .enhanced,
            stages: [.spatialDenoise, .temporalDenoise, .colorManagement, .outputEncode],
            maximumFrameCount: 2,
            preservesNativeISPResult: true,
            reason: "saved_quality_pipeline",
            qualityLevel: .q2,
            inputKind: .video,
            noiseProfile: profile,
            maximumInFlightFrames: 2
        )
        let frames = CameraProcessingFrameWindow(frames: [source, source])
        let makeOptions: (ThermalState, Double?, Double?, Double?) -> CameraProcessingOptions = {
            thermal,
            motion,
            ghost,
            occlusion in
            CameraProcessingOptions(
                automaticAdjustment: false,
                hdrLikeTone: false,
                lowLightRecovery: false,
                portraitDepth: false,
                qualityPlan: plan,
                thermal: thermal,
                motionScore: motion,
                ghostConfidence: ghost,
                occlusionConfidence: occlusion
            )
        }

        let thermal = try CameraFrameProcessor().process(
            pixelBuffer: buffer,
            options: makeOptions(.serious, 0, 0.95, 0.95),
            frameWindow: frames
        )
        XCTAssertEqual(thermal.metadata.qualityDecision.appliedLevel, .q1)
        XCTAssertEqual(thermal.metadata.qualityDecision.reason, "thermal_reduction")
        XCTAssertEqual(thermal.metadata.fallbackReason, .thermalPressure)

        let motion = try CameraFrameProcessor().process(
            pixelBuffer: buffer,
            options: makeOptions(.nominal, 0.9, 0.95, 0.95),
            frameWindow: frames
        )
        XCTAssertEqual(motion.metadata.qualityDecision.appliedLevel, .q0)
        XCTAssertEqual(motion.metadata.qualityDecision.reason, "motion_limit")
        XCTAssertEqual(motion.metadata.fallbackReason, .motionOrGhosting)

        let ghost = try CameraFrameProcessor().process(
            pixelBuffer: buffer,
            options: makeOptions(.nominal, 0, 0.05, 0.95),
            frameWindow: frames
        )
        XCTAssertEqual(ghost.metadata.qualityDecision.appliedLevel, .q0)
        XCTAssertEqual(ghost.metadata.qualityDecision.reason, "ghost_or_occlusion")
        XCTAssertEqual(ghost.metadata.fallbackReason, .motionOrGhosting)

        let unknown = try CameraFrameProcessor().process(
            pixelBuffer: buffer,
            options: makeOptions(.nominal, 0, nil, 0.95),
            frameWindow: frames
        )
        XCTAssertEqual(unknown.metadata.qualityDecision.appliedLevel, .q0)
        XCTAssertEqual(unknown.metadata.qualityDecision.reason, "quality_confidence_unknown")
        XCTAssertEqual(unknown.metadata.qualityDecision.ghostConfidence, 0)
        XCTAssertEqual(unknown.metadata.fallbackReason, .qualityConfidenceUnknown)
    }

    func testFrameProcessorKeepsSharedQualityFeatureOrder() throws {
        let buffer = try makePixelBuffer(width: 8, height: 6)
        let result = try CameraFrameProcessor().process(
            pixelBuffer: buffer,
            options: CameraProcessingOptions(
                quality: .enhanced,
                portraitDepth: false,
                style: .warm
            )
        )

        // FrameProcessor is deliberately thermal-aware. Expensive low-light
        // recovery is available only when the effective tier remains
        // enhanced/maximum; assert the feature order for the tier actually
        // used instead of assuming a cool host regardless of system state.
        var expectedFeatures = ["shotguide_auto_adjustment"]
        if result.metadata.effectiveQuality != .economy {
            expectedFeatures.append("shotguide_hdr_like_tone")
        }
        if result.metadata.effectiveQuality == .enhanced
            || result.metadata.effectiveQuality == .maximum {
            expectedFeatures.append("shotguide_low_light_recovery")
        }
        expectedFeatures.append("shotguide_style_warm")
        XCTAssertEqual(result.metadata.appliedFeatures, expectedFeatures)
    }

    func testAppLUTBridgeUsesSharedPreparedCubeAndIntensity() throws {
        let cube = try CubeLUTParser().parse(
            """
            LUT_3D_SIZE 2
            0 0 0
            0 0 1
            0 1 0
            0 1 1
            1 0 0
            1 0 1
            1 1 0
            1 1 1
            """,
            identifier: "stage4-swap"
        )
        let item = CameraLUTItem(cube: cube)
        let prepared = try XCTUnwrap(CameraLUTRenderer.prepareCubeData(for: item))
        let source = CIImage(color: CIColor(red: 1, green: 0, blue: 0))
            .cropped(to: CGRect(x: 0, y: 0, width: 1, height: 1))
        let colorSpace = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let zero = try XCTUnwrap(CameraLUTRenderer.filteredImage(
            source,
            item: item,
            intensity: 0,
            colorSpace: colorSpace,
            preparedCubeData: prepared
        ))
        let full = try XCTUnwrap(CameraLUTRenderer.filteredImage(
            source,
            item: item,
            intensity: 1,
            colorSpace: colorSpace,
            preparedCubeData: prepared
        ))

        XCTAssertEqual(try pixel(from: zero), [255, 0, 0, 255])
        XCTAssertEqual(try pixel(from: full), [0, 0, 255, 255])
    }

    func testSavedLUTDerivativePreservesOriginalAndCarriesQualityReadback() throws {
        let original = try makePlainJPEG()
        let originalCopy = original
        let cube = try CubeLUTParser().parse(
            """
            LUT_3D_SIZE 2
            0 0 0
            0 0 1
            0 1 0
            0 1 1
            1 0 0
            1 0 1
            1 1 0
            1 1 1
            """,
            identifier: "QLTY902141-saved"
        )
        let snapshot = NoiseProfileSnapshot.captureStart(
            captureID: "QLTY902141-saved",
            mediaKind: .photo,
            inputKind: .photo,
            estimatedVariance: 0.25,
            strength: .standard,
            maximumFrameWindow: 3
        )
        let plan = QualityProcessingPlan(
            tier: .enhanced,
            stages: [.spatialDenoise, .colorManagement, .outputEncode],
            maximumFrameCount: 1,
            preservesNativeISPResult: true,
            reason: "saved_quality_pipeline",
            qualityLevel: .q2,
            inputKind: .photo,
            noiseProfile: snapshot,
            maximumInFlightFrames: 1
        )
        let result = try CameraLUTRenderer.applyWithReadback(
            CameraLUTItem(cube: cube),
            intensity: 0,
            to: original,
            codec: .jpeg,
            qualityContext: CameraProcessingQualityContext(
                noiseProfile: snapshot,
                qualityPlan: plan,
                ghostConfidence: 0.95,
                occlusionConfidence: 0.95
            )
        )

        XCTAssertEqual(original, originalCopy)
        XCTAssertEqual(result.qualityDecision.appliedLevel, .q2)
        XCTAssertTrue(result.qualityDecision.appliedStages.contains(.spatialDenoise))
        XCTAssertFalse(result.data.isEmpty)
    }

    func testPhotoDepthNormalizerPreservesMetricNearFarOrdering() throws {
        var buffer: CVPixelBuffer?
        XCTAssertEqual(
            CVPixelBufferCreate(
                kCFAllocatorDefault,
                8,
                1,
                kCVPixelFormatType_DepthFloat32,
                [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary,
                &buffer
            ),
            kCVReturnSuccess
        )
        let depthBuffer = try XCTUnwrap(buffer)
        CVPixelBufferLockBaseAddress(depthBuffer, [])
        let values: [Float] = [1, 1, 1, 1, 5, 5, 5, 5]
        let baseAddress = try XCTUnwrap(CVPixelBufferGetBaseAddress(depthBuffer))
            .assumingMemoryBound(to: Float.self)
        for (index, value) in values.enumerated() { baseAddress[index] = value }
        CVPixelBufferUnlockBaseAddress(depthBuffer, [])

        let normalized = try XCTUnwrap(PhotoDepthMapNormalizer.encode(depthBuffer))
        XCTAssertEqual(normalized.nearDepthMeters, 1, accuracy: 0.001)
        XCTAssertEqual(normalized.farDepthMeters, 5, accuracy: 0.001)
        XCTAssertEqual(normalized.validPixelRatio, 1, accuracy: 0.001)
        let source = try XCTUnwrap(
            CGImageSourceCreateWithData(normalized.data as CFData, nil)
        )
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let nearPixel = try pixel(from: CIImage(cgImage: image), at: CGPoint(x: 1, y: 0))
        let farPixel = try pixel(from: CIImage(cgImage: image), at: CGPoint(x: 6, y: 0))
        XCTAssertLessThan(Int(nearPixel[0]), 16)
        XCTAssertGreaterThan(Int(farPixel[0]), 239)

        let previewBuffer = try XCTUnwrap(
            PhotoDepthMapNormalizer.normalizedPixelBuffer(depthBuffer)
        )
        XCTAssertEqual(
            CVPixelBufferGetPixelFormatType(previewBuffer),
            kCVPixelFormatType_OneComponent8
        )
        // CPUPROF1030: the live preview keeps every second pixel, so the 8-wide depth becomes 4 wide; the far half
        // starts at x = 2 (source x = 4), and x = 6 lies past the edge.
        XCTAssertEqual(CVPixelBufferGetWidth(previewBuffer), 4)
        let previewImage = CIImage(cvPixelBuffer: previewBuffer)
        let previewNear = try pixel(from: previewImage, at: CGPoint(x: 0, y: 0))
        let previewFar = try pixel(from: previewImage, at: CGPoint(x: 3, y: 0))
        XCTAssertLessThan(Int(previewNear[0]), 16)
        XCTAssertGreaterThan(Int(previewFar[0]), 239)
    }

    func testCinematicPhotoSourceAppliesEXIFOrientationBeforeDepthMasking() throws {
        let pixels: [UInt8] = [
            255, 0, 0, 255,
            0, 0, 255, 255
        ]
        let provider = try XCTUnwrap(CGDataProvider(data: Data(pixels) as CFData))
        let image = try XCTUnwrap(CGImage(
            width: 2,
            height: 1,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: 8,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        ))
        let encoded = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(
            encoded,
            UTType.jpeg.identifier as CFString,
            1,
            nil
        ))
        CGImageDestinationAddImage(destination, image, [
            kCGImagePropertyOrientation: 6
        ] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))

        let oriented = try XCTUnwrap(
            CinematicBackgroundLUTRenderer.orientedSourceImage(from: encoded as Data)
        )
        XCTAssertEqual(oriented.extent.width, 1, accuracy: 0.01)
        XCTAssertEqual(oriented.extent.height, 2, accuracy: 0.01)
    }

    func testVideoColorProfileMapsSDRAndHDRTriples() {
        let sdr = CameraVideoColorProfile.resolve(
            colorPrimaries: nil,
            transferFunction: nil,
            yCbCrMatrix: nil
        )
        XCTAssertEqual(sdr.colorContract.output, .rec709SDR8Video)
        XCTAssertEqual(sdr.colorPrimaries, AVVideoColorPrimaries_ITU_R_709_2)

        let hlg = CameraVideoColorProfile.resolve(
            colorPrimaries: AVVideoColorPrimaries_P3_D65,
            transferFunction: AVVideoTransferFunction_ITU_R_2100_HLG,
            yCbCrMatrix: AVVideoYCbCrMatrix_ITU_R_709_2
        )
        XCTAssertEqual(hlg.colorContract.output, .displayP3HLG10Video)

        let pq = CameraVideoColorProfile.resolve(
            colorPrimaries: AVVideoColorPrimaries_ITU_R_2020,
            transferFunction: AVVideoTransferFunction_SMPTE_ST_2084_PQ,
            yCbCrMatrix: AVVideoYCbCrMatrix_ITU_R_2020
        )
        XCTAssertEqual(pq.colorContract.output, .rec2020HDR10Video)

        let linearHDR = CameraVideoColorProfile.resolve(
            colorPrimaries: AVVideoColorPrimaries_ITU_R_2020,
            transferFunction: AVVideoTransferFunction_Linear,
            yCbCrMatrix: AVVideoYCbCrMatrix_ITU_R_2020
        )
        XCTAssertEqual(linearHDR.colorContract.output.dynamicRange, .hdr)
        XCTAssertEqual(linearHDR.colorContract.output.bitDepth, .sixteenFloat)
    }

    func testCOLPTH913ACommonPreviewPreservesInputAndUsesDisplayP3ForSDR() {
        let sdr = CameraVideoColorProfile.resolve(
            colorPrimaries: AVVideoColorPrimaries_ITU_R_709_2,
            transferFunction: AVVideoTransferFunction_ITU_R_709_2,
            yCbCrMatrix: AVVideoYCbCrMatrix_ITU_R_709_2
        )
        XCTAssertEqual(sdr.sdrPreviewColorContract.input, sdr.colorContract.input)
        XCTAssertEqual(sdr.sdrPreviewColorContract.working, .displayP3SDR8Full)
        XCTAssertEqual(sdr.sdrPreviewColorContract.output, .displayP3SDR8Full)
        let hdr = CameraVideoColorProfile.resolve(
            colorPrimaries: AVVideoColorPrimaries_ITU_R_2020,
            transferFunction: AVVideoTransferFunction_ITU_R_2100_HLG,
            yCbCrMatrix: AVVideoYCbCrMatrix_ITU_R_2020
        )
        XCTAssertEqual(hdr.sdrPreviewColorContract.input, hdr.colorContract.input)
        XCTAssertEqual(hdr.sdrPreviewColorContract.working, .displayP3SDR8Full)
        XCTAssertEqual(hdr.sdrPreviewColorContract.output, .displayP3SDR8Full)
        XCTAssertEqual(
            MultiCameraVideoFormatPolicy.preferredPixelFormatTypes(hdrApplied: false),
            [
                kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
                kCVPixelFormatType_32BGRA
            ]
        )
        XCTAssertEqual(
            MultiCameraVideoFormatPolicy.preferredPixelFormatTypes(hdrApplied: true),
            [kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange]
        )
        XCTAssertEqual(
            CameraVideoColorProfile.colorRange(for: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange),
            .full
        )
        XCTAssertEqual(
            CameraVideoColorProfile.colorRange(for: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange),
            .video
        )
    }

    func testMPLUT9071BMultiPhotoPreviewUsesTaggedInputAndDisplayP3SDROutput() {
        let profiles = [
            CameraVideoColorProfile.resolve(
                colorPrimaries: AVVideoColorPrimaries_ITU_R_709_2,
                transferFunction: AVVideoTransferFunction_ITU_R_709_2,
                yCbCrMatrix: AVVideoYCbCrMatrix_ITU_R_709_2
            ),
            CameraVideoColorProfile.resolve(
                colorPrimaries: AVVideoColorPrimaries_P3_D65,
                transferFunction: AVVideoTransferFunction_ITU_R_2100_HLG,
                yCbCrMatrix: AVVideoYCbCrMatrix_ITU_R_709_2
            ),
            CameraVideoColorProfile.resolve(
                colorPrimaries: AVVideoColorPrimaries_ITU_R_2020,
                transferFunction: AVVideoTransferFunction_SMPTE_ST_2084_PQ,
                yCbCrMatrix: AVVideoYCbCrMatrix_ITU_R_2020
            )
        ]

        for profile in profiles {
            let preview = profile.sdrPreviewColorContract
            XCTAssertEqual(preview.input, profile.colorContract.input)
            XCTAssertEqual(preview.working, .displayP3SDR8Full)
            XCTAssertEqual(preview.output, .displayP3SDR8Full)
        }
    }

    func testMPFIX0909ATaggedPreviewPreservesColorAndPixelPositions() throws {
        let buffer = try makePixelBuffer(width: 8, height: 8)
        CVPixelBufferLockBaseAddress(buffer, [])
        let base = try XCTUnwrap(CVPixelBufferGetBaseAddress(buffer))
            .assumingMemoryBound(to: UInt8.self)
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        for y in 0..<8 {
            for x in 0..<8 {
                let offset = y * stride + x * 4
                base[offset] = y < 4 ? 32 : 190
                base[offset + 1] = x < 4 ? 90 : 160
                base[offset + 2] = y < 4 ? 210 : 45
                base[offset + 3] = 255
            }
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        let taggedSpace = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        CVBufferSetAttachment(buffer, kCVImageBufferCGColorSpaceKey, taggedSpace, .shouldPropagate)
        let profile = CameraVideoColorProfile.resolve(
            colorPrimaries: AVVideoColorPrimaries_ITU_R_709_2,
            transferFunction: AVVideoTransferFunction_ITU_R_709_2,
            yCbCrMatrix: AVVideoYCbCrMatrix_ITU_R_709_2
        )
        let preview = CameraPreviewDisplayColorPlan.previewImage(from: buffer, profile: profile, toneMapHDRInput: false)
        let canonical = CIImage(cvPixelBuffer: buffer)
        XCTAssertEqual(preview.extent, canonical.extent)
        for point in [CGPoint(x: 1, y: 1), CGPoint(x: 6, y: 1), CGPoint(x: 1, y: 6), CGPoint(x: 6, y: 6)] {
            XCTAssertEqual(try pixel(from: preview, at: point), try pixel(from: canonical, at: point))
        }
        XCTAssertNotEqual(try pixel(from: preview, at: CGPoint(x: 1, y: 1)),
                          try pixel(from: preview, at: CGPoint(x: 1, y: 6)))
    }

    func testMCHDR91201PreviewPrefersVideoProfileOverConflictingPixelBufferSpace() throws {
        let buffer = try makePixelBuffer(width: 8, height: 8)
        let conflictingColorSpace = try XCTUnwrap(CGColorSpace(name: CGColorSpace.displayP3))
        CVBufferSetAttachment(buffer, kCVImageBufferCGColorSpaceKey, conflictingColorSpace, .shouldPropagate)
        CVBufferSetAttachment(
            buffer,
            kCVImageBufferColorPrimariesKey,
            AVVideoColorPrimaries_ITU_R_709_2 as CFString,
            .shouldPropagate
        )
        CVBufferSetAttachment(
            buffer,
            kCVImageBufferTransferFunctionKey,
            AVVideoTransferFunction_ITU_R_709_2 as CFString,
            .shouldPropagate
        )
        CVBufferSetAttachment(
            buffer,
            kCVImageBufferYCbCrMatrixKey,
            AVVideoYCbCrMatrix_ITU_R_709_2 as CFString,
            .shouldPropagate
        )
        let profile = CameraVideoColorProfile.resolve(
            colorPrimaries: AVVideoColorPrimaries_ITU_R_709_2,
            transferFunction: AVVideoTransferFunction_ITU_R_709_2,
            yCbCrMatrix: AVVideoYCbCrMatrix_ITU_R_709_2
        )

        let preview = CameraPreviewDisplayColorPlan.previewImage(from: buffer, profile: profile, toneMapHDRInput: false)

        XCTAssertEqual(preview.colorSpace?.name, CGColorSpace.itur_709)
        XCTAssertNotEqual(preview.colorSpace?.name, conflictingColorSpace.name)
    }

    func testMPLUT9071BPreviewLUTPixelsMatchSavedDerivative() throws {
        let original = try makePlainJPEG()
        let cube = try CubeLUTParser().parse(
            """
            LUT_3D_SIZE 2
            0 0 0
            0 0 1
            0 1 0
            0 1 1
            1 0 0
            1 0 1
            1 1 0
            1 1 1
            """,
            identifier: "MPLUT9071B-swap"
        )
        let item = CameraLUTItem(cube: cube)
        let profile = CameraVideoColorProfile.resolve(
            colorPrimaries: AVVideoColorPrimaries_P3_D65,
            transferFunction: AVVideoTransferFunction_ITU_R_709_2,
            yCbCrMatrix: AVVideoYCbCrMatrix_ITU_R_709_2
        )
        let source = try XCTUnwrap(CIImage(
            data: original,
            options: [.applyOrientationProperty: true]
        ))

        for intensity in [0.0, 0.5, 1.0] {
            let plan = CameraPreviewDisplayColorPlan.resolve(
                profile: profile, usesVideoColorProfile: false,
                supportsExtendedDynamicRangeContent: false
            )
            let preview = try XCTUnwrap(CameraLUTRenderer.filteredImage(
                source,
                item: item,
                intensity: intensity,
                colorContract: plan.colorContract
            ))
            let saved = try XCTUnwrap(CIImage(data: CameraLUTRenderer.apply(
                item,
                intensity: intensity,
                to: original,
                codec: .jpeg
            )))
            let previewPixel = try pixel(from: preview)
            let savedPixel = try pixel(from: saved)
            let multiPhoto = try MultiPhotoImageProcessor().process(
                originalData: original,
                selection: MultiPhotoLUTSelection(role: .backWide, identifier: cube.descriptor.identifier, intensity: intensity),
                library: LUTLibrary([cube]), outputFormat: .jpeg
            )
            let multiPhotoPixel = try pixel(from: XCTUnwrap(CIImage(data: multiPhoto.data)))
            for channel in 0..<3 {
                XCTAssertEqual(
                    Int(previewPixel[channel]),
                    Int(savedPixel[channel]),
                    accuracy: 5
                )
                XCTAssertEqual(Int(multiPhotoPixel[channel]), Int(savedPixel[channel]), accuracy: 5)
            }
        }
    }

    func testLUTVideoProcessorExportsDerivativeAndPreservesSDRColorTags() async throws {
        let rootURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("ShotGuideLUTVideoTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: rootURL) }

        let sourceURL = rootURL.appendingPathComponent("source.mov")
        try makeVideo(at: sourceURL, width: 64, height: 48, transform: .identity)
        let cube = try CubeLUTParser().parse(
            """
            LUT_3D_SIZE 2
            0 0 0
            0 0 1
            0 1 0
            0 1 1
            1 0 0
            1 0 1
            1 1 0
            1 1 1
            """,
            identifier: "stage4-video-swap"
        )
        let result = try await CameraLUTVideoProcessor().process(
            sourceURL: sourceURL,
            item: CameraLUTItem(cube: cube),
            intensity: 0.5
        )
        defer { try? FileManager.default.removeItem(at: result.derivativeURL) }

        XCTAssertNotEqual(result.derivativeURL, sourceURL)
        XCTAssertEqual(result.intensity, 0.5)
        let derivative = AVURLAsset(url: result.derivativeURL)
        let tracks = try await derivative.loadTracks(withMediaType: .video)
        let track = try XCTUnwrap(tracks.first)
        let duration = try await derivative.load(.duration)
        let naturalSize = try await track.load(.naturalSize)
        XCTAssertEqual(CMTimeGetSeconds(duration), 0.1, accuracy: 0.04)
        XCTAssertEqual(naturalSize, CGSize(width: 64, height: 48))
        let profile = CameraVideoColorProfile.read(
            from: try await track.load(.formatDescriptions).first
        )
        XCTAssertEqual(profile.colorContract.output, .rec709SDR8Video)
    }

    func testLUTVideoProcessorBakesBundledLUTIntoDecodedPixels() async throws {
        let rootURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("ShotGuideLUTVideoPixelTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: rootURL) }

        let sourceURL = rootURL.appendingPathComponent("source.mov")
        let fixture = try makePixelBuffer(width: 64, height: 48)
        CVPixelBufferLockBaseAddress(fixture, [])
        if let baseAddress = CVPixelBufferGetBaseAddress(fixture) {
            let rowBytes = CVPixelBufferGetBytesPerRow(fixture)
            for y in 0..<48 {
                let row = baseAddress.advanced(by: y * rowBytes)
                    .assumingMemoryBound(to: UInt8.self)
                for x in 0..<64 {
                    let pixel = row.advanced(by: x * 4)
                    pixel[0] = 24
                    pixel[1] = 96
                    pixel[2] = 224
                    pixel[3] = 255
                }
            }
        }
        CVPixelBufferUnlockBaseAddress(fixture, [])
        try makeVideo(
            at: sourceURL,
            width: 64,
            height: 48,
            transform: .identity,
            pixelBuffer: fixture
        )

        let bundledItems = try await CameraLUTLibrary().load()
        let item = try XCTUnwrap(
            bundledItems.first {
                $0.id == "shotguide-maldives_vivid"
                    && !$0.isIdentity
                    && !$0.isUserImported
                    && $0.cube.descriptor.dimension == .threeD
            }
        )
        let result = try await CameraLUTVideoProcessor().process(
            sourceURL: sourceURL,
            item: item,
            intensity: 1
        )
        defer { try? FileManager.default.removeItem(at: result.derivativeURL) }

        let sourcePixel = try await firstVideoPixel(at: sourceURL)
        let derivativePixel = try await firstVideoPixel(at: result.derivativeURL)
        let pixelDelta = zip(sourcePixel, derivativePixel).dropLast().reduce(0) {
            $0 + abs(Int($1.0) - Int($1.1))
        }

        XCTAssertNotEqual(result.derivativeURL.standardizedFileURL, sourceURL.standardizedFileURL)
        XCTAssertGreaterThan(
            pixelDelta,
            8,
            "The bundled LUT must be baked into decoded video pixels, not only metadata."
        )
    }

    func testMCROT913A1WriterPreviewRotationSurvivesDualAspectAndLUTDerivative() async throws {
        let cube = try CubeLUTParser().parse(
            """
            LUT_3D_SIZE 2
            0 0 0
            0 0 1
            0 1 0
            0 1 1
            1 0 0
            1 0 1
            1 1 0
            1 1 1
            """,
            identifier: "MCROT913A1-channel-swap"
        )
        let lutItem = CameraLUTItem(cube: cube)

        for previewAngle in [90.0, 180.0, 270.0, 0.0] {
            let rootURL = FileManager.default.temporaryDirectory
                .appendingPathComponent(
                    "ShotGuideMCROT913A1-\(Int(previewAngle))-\(UUID().uuidString)",
                    isDirectory: true
                )
            try FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: rootURL) }

            let fixture = try makeAsymmetricNativeFixture()
            let sensor = SensorUprightSnapshot(
                position: .back,
                deviceType: "MCROT913A1-fixture",
                previewAngle: previewAngle,
                captureAngle: previewAngle + 90,
                orientationEpoch: 1
            )
            let resolution = CameraOrientationResolution(
                sensor: sensor,
                canvas: .portrait,
                mirror: false,
                physicalOrientation: .portrait,
                previewRotationDegrees: previewAngle,
                captureRotationDegrees: previewAngle + 90
            )
            XCTAssertNotEqual(resolution.previewRotationDegrees, resolution.captureRotationDegrees)
            let resolvedRotation = DualAspectFrameRotation.degrees(
                source: resolution,
                fallback: 0,
                orientation: .portrait,
                defaultOrientation: .portrait
            )
            let expectedPreviewRotation = previewAngle
            XCTAssertEqual(resolvedRotation, expectedPreviewRotation, accuracy: 0.001)

            let manifest = try await makeDualCaptureWriterFixture(
                rootURL: rootURL,
                pixelBuffer: fixture,
                frontRotation: expectedPreviewRotation,
                backRotation: expectedPreviewRotation
            )
            let expectedURL = rootURL.appendingPathComponent("expected.mov")
            try makeVideo(
                at: expectedURL,
                width: 192,
                height: 108,
                transform: orientationTransform(
                    degrees: expectedPreviewRotation,
                    width: 192,
                    height: 108
                ),
                pixelBuffer: fixture
            )

            let writerMarker = try displayedMarkerSignature(at: manifest.frontVideoURL)
            let expectedMarker = try displayedMarkerSignature(at: expectedURL)
            XCTAssertEqual(
                markerQuadrant(writerMarker),
                markerQuadrant(expectedMarker),
                "Decoded writer pixels must use the preview rotation for \(previewAngle) degrees."
            )
            XCTAssertEqual(writerMarker.width, expectedMarker.width)
            XCTAssertEqual(writerMarker.height, expectedMarker.height)

            let derivatives = try await DualAspectVideoProcessor(usesSoftwareRenderer: true).process(
                verticalSourceURL: manifest.frontVideoURL,
                horizontalSourceURL: manifest.backVideoURL,
                verticalResolution: CaptureVideoResolution(width: 90, height: 160),
                horizontalResolution: CaptureVideoResolution(width: 160, height: 90)
            )
            let derivativeDirectory = derivatives.vertical.fileURL.deletingLastPathComponent()
            defer { try? FileManager.default.removeItem(at: derivativeDirectory) }

            let dualAspectMarker = try displayedMarkerSignature(at: derivatives.vertical.fileURL)
            XCTAssertEqual(
                markerQuadrant(dualAspectMarker),
                markerQuadrant(writerMarker),
                "Dual-aspect decoding must retain the writer's displayed direction."
            )

            let lutResult = try await CameraLUTVideoProcessor(usesSoftwareRenderer: true).process(
                sourceURL: derivatives.vertical.fileURL,
                item: lutItem,
                intensity: 1
            )
            defer { try? FileManager.default.removeItem(at: lutResult.derivativeURL) }

            let lutMarker = try displayedMarkerSignature(at: lutResult.derivativeURL)
            XCTAssertEqual(
                markerQuadrant(lutMarker),
                markerQuadrant(dualAspectMarker),
                "A LUT derivative must retain the decoded orientation."
            )
            XCTAssertGreaterThan(
                markerColorDistance(dualAspectMarker, lutMarker),
                40,
                "The LUT derivative must change decoded marker pixels, not only metadata."
            )
        }
    }

    /// DASLOW1107: grading a two-lens Dual Aspect inside its crop pass must give the pixels the old order
    /// gave (LUT export of the whole sensor file, then the crop), including an off-centre crop of a
    /// rotated source, where Core Image's y-up crop has to be flipped.
    func testDASLOW1107CropPassGradeMatchesGradeThenCrop() async throws {
        let rootURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("DASLOW1107-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: rootURL) }
        let width = 160, height = 90
        let gradient = try makePixelBuffer(width: width, height: height)
        CVPixelBufferLockBaseAddress(gradient, [])
        let base = try XCTUnwrap(CVPixelBufferGetBaseAddress(gradient)).assumingMemoryBound(to: UInt8.self)
        let rowBytes = CVPixelBufferGetBytesPerRow(gradient)
        for y in 0..<height {
            for x in 0..<width {
                let pixel = base.advanced(by: y * rowBytes + x * 4)   // BGRA
                pixel[0] = 60
                pixel[1] = UInt8(40 + 180 * y / height)
                pixel[2] = UInt8(30 + 200 * x / width)
                pixel[3] = 255
            }
        }
        CVPixelBufferUnlockBaseAddress(gradient, [])
        let frontURL = rootURL.appendingPathComponent("front.mov")
        let backURL = rootURL.appendingPathComponent("back.mov")
        try makeVideo(at: frontURL, width: width, height: height, transform: .identity, pixelBuffer: gradient)
        try makeVideo(at: backURL, width: width, height: height,
                      transform: orientationTransform(degrees: 90, width: width, height: height),
                      pixelBuffer: gradient)
        let library = try await CameraLUTLibrary().load()
        let item = try XCTUnwrap(library.first {
            $0.id == "shotguide-berlin_gray" && $0.cube.descriptor.dimension == .threeD
        })
        let verticalCenter = CGPoint(x: 0.3, y: 0.5)
        let horizontalCenter = CGPoint(x: 0.5, y: 0.25)
        let lut = CameraLUTVideoProcessor(usesSoftwareRenderer: true)
        let gradedFront = try await lut.process(sourceURL: frontURL, item: item, intensity: 1).derivativeURL
        let gradedBack = try await lut.process(sourceURL: backURL, item: item, intensity: 1).derivativeURL
        let processor = DualAspectVideoProcessor(usesSoftwareRenderer: true)
        let old = try await processor.process(
            verticalSourceURL: gradedFront, horizontalSourceURL: gradedBack,
            verticalResolution: CaptureVideoResolution(width: 54, height: 96),
            horizontalResolution: CaptureVideoResolution(width: 96, height: 54),
            verticalCenter: verticalCenter, horizontalCenter: horizontalCenter
        )
        let plain = try await processor.process(
            verticalSourceURL: try copiedMovie(frontURL, in: rootURL),
            horizontalSourceURL: try copiedMovie(backURL, in: rootURL),
            verticalResolution: CaptureVideoResolution(width: 54, height: 96),
            horizontalResolution: CaptureVideoResolution(width: 96, height: 54),
            verticalCenter: verticalCenter, horizontalCenter: horizontalCenter
        )
        let new = try await processor.process(
            verticalSourceURL: try copiedMovie(frontURL, in: rootURL),
            horizontalSourceURL: try copiedMovie(backURL, in: rootURL),
            verticalResolution: CaptureVideoResolution(width: 54, height: 96),
            horizontalResolution: CaptureVideoResolution(width: 96, height: 54),
            verticalCenter: verticalCenter, horizontalCenter: horizontalCenter,
            grade: DualAspectLUTGrade(item: item, intensity: 1, sensor: nil)
        )
        for (role, oldURL, newURL, plainURL) in [
            ("vertical", old.vertical.fileURL, new.vertical.fileURL, plain.vertical.fileURL),
            ("horizontal", old.horizontal.fileURL, new.horizontal.fileURL, plain.horizontal.fileURL)
        ] {
            let oldPixels = try displayedRGBA(at: oldURL)
            let newPixels = try displayedRGBA(at: newURL)
            let plainPixels = try displayedRGBA(at: plainURL)
            XCTAssertEqual(oldPixels.width, newPixels.width, role)
            XCTAssertEqual(oldPixels.height, newPixels.height, role)
            XCTAssertLessThan(meanAbsoluteDifference(oldPixels.bytes, newPixels.bytes), 6,
                              "\(role): the crop-pass grade must match grade-then-crop")
            XCTAssertGreaterThan(meanAbsoluteDifference(plainPixels.bytes, newPixels.bytes), 10,
                                 "\(role): the crop-pass grade must change the pixels")
        }
    }

    private func copiedMovie(_ url: URL, in directory: URL) throws -> URL {
        let copy = directory.appendingPathComponent(UUID().uuidString + ".mov")
        try FileManager.default.copyItem(at: url, to: copy)
        return copy
    }

    private func displayedRGBA(at url: URL) throws -> (bytes: [UInt8], width: Int, height: Int) {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let image = try generator.copyCGImage(at: .zero, actualTime: nil)
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        CIContext(options: [.cacheIntermediates: false]).render(
            CIImage(cgImage: image), toBitmap: &bytes, rowBytes: image.width * 4,
            bounds: CGRect(x: 0, y: 0, width: image.width, height: image.height),
            format: .RGBA8, colorSpace: try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        )
        return (bytes, image.width, image.height)
    }

    private func meanAbsoluteDifference(_ lhs: [UInt8], _ rhs: [UInt8]) -> Double {
        guard lhs.count == rhs.count, !lhs.isEmpty else { return .infinity }
        let total = zip(lhs, rhs).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }
        return Double(total) / Double(lhs.count)
    }

    func testMultiCamNativeWriterUsesAppliedRotationResidualForMarkerFrames() async throws {
        let markerPixels = try makePiPOrientationMarkerBuffer()
        let cases: [(target: Double, applied: Double, preview: Double)] = [
            (target: 90, applied: 270, preview: 90),
            (target: 0, applied: 0, preview: 0),
            // Capture orientation remains authoritative when the preview has
            // a different remaining rotation.
            (target: 90, applied: 0, preview: 0)
        ]

        for (index, testCase) in cases.enumerated() {
            let rootURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("ShotGuideNativeRotationResidual-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: rootURL) }

            let sensor = SensorUprightSnapshot(
                position: .front,
                deviceType: "native-rotation-residual-fixture",
                previewAngle: testCase.preview,
                captureAngle: testCase.target,
                supportsMirroring: true,
                mirrorsByDefault: false,
                orientationEpoch: UInt64(index + 1)
            )
            let target = CameraOrientationResolution(
                sensor: sensor,
                canvas: .followDevice,
                mirror: false,
                physicalOrientation: .landscapeLeft,
                previewRotationDegrees: testCase.preview,
                captureRotationDegrees: testCase.target
            )
            let residual = CameraSourceToDisplayTransform(
                rotationDegrees: target.captureRotationDegrees - testCase.applied,
                mirrorsHorizontally: false
            ).rotationDegrees
            XCTAssertEqual(
                residual,
                CameraSourceToDisplayTransform(
                    rotationDegrees: testCase.target - testCase.applied,
                    mirrorsHorizontally: false
                ).rotationDegrees
            )

            let inputPixels = try rotatedPiPOrientationMarkerBuffer(
                markerPixels,
                degrees: testCase.applied
            )
            let manifest = try await makeDualCaptureWriterFixture(
                rootURL: rootURL,
                pixelBuffer: inputPixels,
                frontRotation: residual,
                backRotation: 0
            )
            let expectedURL = rootURL.appendingPathComponent("expected.mov")
            try makeVideo(
                at: expectedURL,
                width: 120,
                height: 120,
                transform: orientationTransform(degrees: testCase.target, width: 120, height: 120),
                pixelBuffer: markerPixels
            )

            let actual = try displayedMarkerSignature(at: manifest.frontVideoURL)
            let expected = try displayedMarkerSignature(at: expectedURL)
            XCTAssertEqual(
                markerQuadrant(actual),
                markerQuadrant(expected),
                "Native writer must cancel the applied \(testCase.applied)° input rotation from target \(testCase.target)° using residual \(residual)°."
            )
            XCTAssertEqual(actual.width, expected.width)
            XCTAssertEqual(actual.height, expected.height)
        }

        let unmirroredTarget = CameraOrientationResolution(
            sensor: SensorUprightSnapshot(
                position: .front,
                deviceType: "native-rotation-residual-mirror-fixture",
                previewAngle: 90,
                captureAngle: 90,
                supportsMirroring: true,
                mirrorsByDefault: false,
                orientationEpoch: 4
            ),
            canvas: .followDevice,
            mirror: false,
            physicalOrientation: .landscapeLeft,
            previewRotationDegrees: 90,
            captureRotationDegrees: 90
        )
        let mirroredResidual = CameraSourceToDisplayTransform(
            rotationDegrees: (unmirroredTarget.captureRotationDegrees - 0) * -1,
            mirrorsHorizontally: false
        ).rotationDegrees
        XCTAssertEqual(mirroredResidual, 270,
                       "Rotation residual direction must match preview's mirrored-input contract.")
    }

    func testDualCaptureSyncSidecarFailurePreservesGeneratedTakeAndSuccessReadsBack() async throws {
        let rootURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("ShotGuideSyncSidecarTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: rootURL) }

        let pixelBuffer = try makeAsymmetricNativeFixture()
        let baseManifest = try await makeDualCaptureWriterFixture(
            rootURL: rootURL,
            pixelBuffer: pixelBuffer,
            frontRotation: 90,
            backRotation: 90
        )
        let audioURL = rootURL.appendingPathComponent("route.wav")
        try makeWAV(at: audioURL, duration: 0.2)
        let audioStem = DualCaptureAudioStem(
            routeID: "fixture-route",
            role: .unused,
            sourcePosition: "fixture",
            firstSampleSeconds: 12.5,
            sampleCount: 9_600,
            fileURL: audioURL
        )
        let manifest = DualCaptureSyncManifest(
            commonStartSeconds: baseManifest.commonStartSeconds,
            frontFirstSampleSeconds: baseManifest.frontFirstSampleSeconds,
            backFirstSampleSeconds: baseManifest.backFirstSampleSeconds,
            audioFirstSampleSeconds: 12.5,
            frontFrameCount: baseManifest.frontFrameCount,
            backFrameCount: baseManifest.backFrameCount,
            audioSampleCount: 9_600,
            frontVideoURL: baseManifest.frontVideoURL,
            backVideoURL: baseManifest.backVideoURL,
            audioURL: audioURL,
            audioStems: [audioStem],
            recordingConfiguration: baseManifest.recordingConfiguration,
            audioRoutingPlan: baseManifest.audioRoutingPlan,
            commonEpoch: baseManifest.commonEpoch,
            sourcePolicy: baseManifest.sourcePolicy,
            resultRoles: ["vertical", "horizontal"],
            appliedConfiguration: baseManifest.appliedConfiguration
        )
        let originalFrontBytes = try Data(contentsOf: manifest.frontVideoURL)
        let originalBackBytes = try Data(contentsOf: manifest.backVideoURL)
        let originalAudioBytes = try Data(contentsOf: audioURL)
        let sidecarURL = rootURL.appendingPathComponent("sync.json")
        try FileManager.default.createDirectory(at: sidecarURL, withIntermediateDirectories: false)

        XCTAssertFalse(manifest.writeSidecar(in: rootURL))
        XCTAssertEqual(try Data(contentsOf: manifest.frontVideoURL), originalFrontBytes)
        XCTAssertEqual(try Data(contentsOf: manifest.backVideoURL), originalBackBytes)
        XCTAssertEqual(try Data(contentsOf: audioURL), originalAudioBytes)
        XCTAssertEqual(manifest.audioURL, audioURL)
        XCTAssertEqual(manifest.audioStems, [audioStem])
        XCTAssertEqual(manifest.audioSampleCount, 9_600)
        XCTAssertTrue(FileManager.default.fileExists(atPath: manifest.frontVideoURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: manifest.backVideoURL.path))

        try FileManager.default.removeItem(at: sidecarURL)
        XCTAssertTrue(manifest.writeSidecar(in: rootURL))
        let sidecarData = try Data(contentsOf: sidecarURL)
        let restored = try JSONDecoder().decode(DualCaptureSyncManifest.self, from: sidecarData)
        // The diagnostic sidecar intentionally redacts filesystem paths; the
        // in-memory manifest is what carries usable URLs into the save queue.
        XCTAssertFalse(String(decoding: sidecarData, as: UTF8.self).contains(rootURL.path))
        for url in [restored.frontVideoURL, restored.backVideoURL,
                    try XCTUnwrap(restored.audioURL), try XCTUnwrap(restored.audioStems.first?.fileURL)] {
            XCTAssertEqual(url.absoluteString.removingPercentEncoding, "[redacted]")
        }
        XCTAssertEqual(restored.commonStartSeconds, manifest.commonStartSeconds)
        XCTAssertEqual(restored.frontFirstSampleSeconds, manifest.frontFirstSampleSeconds)
        XCTAssertEqual(restored.backFirstSampleSeconds, manifest.backFirstSampleSeconds)
        XCTAssertEqual(restored.frontFrameCount, 3)
        XCTAssertEqual(restored.backFrameCount, 3)
        XCTAssertEqual(restored.audioFirstSampleSeconds, 12.5)
        XCTAssertEqual(restored.audioSampleCount, 9_600)
        XCTAssertEqual(restored.resultRoles, ["vertical", "horizontal"])
        XCTAssertEqual(restored.audioStems.count, 1)
        XCTAssertEqual(restored.audioStems.first?.routeID, audioStem.routeID)
        XCTAssertEqual(restored.audioStems.first?.role, audioStem.role)
        XCTAssertEqual(restored.audioStems.first?.firstSampleSeconds, audioStem.firstSampleSeconds)
        XCTAssertEqual(restored.audioStems.first?.sampleCount, audioStem.sampleCount)
        XCTAssertEqual(manifest.audioURL, audioURL)
        XCTAssertEqual(manifest.audioStems, [audioStem])
    }

    func testRideHUDVideoProcessorUsesCaptureEpochAndPreservesSourceMovie() async throws {
        let rootURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("ShotGuideRideHUDTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: rootURL) }

        let sourceURL = rootURL.appendingPathComponent("source.mov")
        try makeVideo(at: sourceURL, width: 320, height: 240, transform: .identity)
        let capturedAt = Date(timeIntervalSince1970: 1_800_000_000)
        var timeline = RideTelemetryTimeline()
        timeline.append(RideTelemetryTimelineSample(
            hostTimeSeconds: 100,
            state: RideTelemetryState(
                timestamp: capturedAt,
                latitude: 37.5665,
                longitude: 126.978,
                speedMetersPerSecond: 10,
                altitudeMeters: 21,
                horizontalAccuracy: 4,
                courseDegrees: 180,
                distanceMeters: 1_620,
                gradePercent: 3,
                elapsedSeconds: 12
            )
        ))

        let result = try await RideHUDVideoProcessor().process(
            sourceURL: sourceURL,
            style: .speedometer,
            measurementSystem: .metric,
            timeline: timeline,
            commonStartSeconds: 100,
            layout: RideHUDVideoLayout(
                normalizedX: 0.5,
                normalizedY: 0.5,
                scale: 1,
                opacity: 1
            )
        )
        defer { try? FileManager.default.removeItem(at: result.fileURL) }

        XCTAssertTrue(FileManager.default.fileExists(atPath: sourceURL.path))
        XCTAssertNotEqual(result.fileURL, sourceURL)
        XCTAssertEqual(result.style, .speedometer)
        XCTAssertEqual(result.telemetrySampleCount, 1)
        let asset = AVURLAsset(url: result.fileURL)
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        let duration = try await asset.load(.duration)
        let accentPixels = try await accentBluePixelCount(inFirstFrameOf: asset)
        let sourceAccentPixels = try await accentBluePixelCount(inFirstFrameOf: AVURLAsset(url: sourceURL))
        XCTAssertEqual(videoTracks.count, 1)
        XCTAssertEqual(audioTracks.count, 0)
        XCTAssertEqual(duration.seconds, 0.1, accuracy: 0.04)
        XCTAssertEqual(sourceAccentPixels, 0, "The gray source must not count as the HUD accent")
        XCTAssertGreaterThan(accentPixels, 12)
        print("rideHUDAccentPixels=\(accentPixels) source=\(sourceAccentPixels)")
    }

    func testDualAspectProcessorExportsRealRasterOrientations() async throws {
        let rootURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("ShotGuideDualAspectTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: rootURL) }

        let sourceURL = rootURL.appendingPathComponent("source.mov")
        try makeVideo(
            at: sourceURL,
            width: 320,
            height: 180,
            transform: CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 180, ty: 0)
        )
        let result = try await DualAspectVideoProcessor().process(sourceURL: sourceURL)
        defer { try? FileManager.default.removeItem(at: result.masterURL.deletingLastPathComponent()) }

        XCTAssertFalse(FileManager.default.fileExists(atPath: sourceURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: result.masterURL.path))
        XCTAssertLessThan(result.vertical.outputWidth, result.vertical.outputHeight)
        XCTAssertGreaterThan(result.horizontal.outputWidth, result.horizontal.outputHeight)
        try await assertIdentityVideo(
            at: result.vertical.fileURL,
            expectedWidth: result.vertical.outputWidth,
            expectedHeight: result.vertical.outputHeight
        )
        try await assertIdentityVideo(
            at: result.horizontal.fileURL,
            expectedWidth: result.horizontal.outputWidth,
            expectedHeight: result.horizontal.outputHeight
        )
    }

    func testDualAspectProcessorRebasesLeadingEmptyEditWithoutEncodingBlackFrame() async throws {
        let rootURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("ShotGuideDualAspectLeadingEdit-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: rootURL) }

        let backURL = rootURL.appendingPathComponent("back.mov")
        let frontURL = rootURL.appendingPathComponent("front.mov")
        let backVideoOnlyURL = rootURL.appendingPathComponent("back-video-only.mov")
        let frontVideoOnlyURL = rootURL.appendingPathComponent("front-video-only.mov")
        let audioURL = rootURL.appendingPathComponent("audio.wav")
        try makeWAV(at: audioURL, duration: 0.25)
        var sourceAudioVideoSkew: Double?
        for (url, videoOnlyURL) in [(backURL, backVideoOnlyURL), (frontURL, frontVideoOnlyURL)] {
            try makeVideo(
                at: videoOnlyURL,
                width: 320,
                height: 180,
                transform: .identity,
                firstPresentationTimeSeconds: 0.1,
                frameCount: 6
            )
            try await makeMovieWithDelayedAudio(
                videoURL: videoOnlyURL,
                audioURL: audioURL,
                outputURL: url,
                audioStartSeconds: 0.12
            )
            let sourceAsset = AVURLAsset(url: url)
            let sourceTracks = try await sourceAsset.loadTracks(withMediaType: .video)
            let sourceTrack = try XCTUnwrap(sourceTracks.first)
            let sourceSegments = try await sourceTrack.load(.segments)
            XCTAssertTrue(sourceSegments.first?.isEmpty == true,
                          "Fixture must begin with an empty edit before its first video sample")
            let sourceAudioTracks = try await sourceAsset.loadTracks(withMediaType: .audio)
            let sourceAudioTrack = try XCTUnwrap(sourceAudioTracks.first)
            let sourceAudioSegments = try await sourceAudioTrack.load(.segments)
            let sourceVideoStart = try XCTUnwrap(sourceSegments.first { !$0.isEmpty })
                .timeMapping.target.start.seconds
            let sourceAudioStart = try XCTUnwrap(sourceAudioSegments.first { !$0.isEmpty })
                .timeMapping.target.start.seconds
            XCTAssertEqual(sourceAudioStart - sourceVideoStart, 0.02, accuracy: 0.003,
                           "Fixture audio must begin 20 ms after its first video media")
            let sourceVideoEnd = try XCTUnwrap(sourceSegments.filter { !$0.isEmpty }
                .map { CMTimeRangeGetEnd($0.timeMapping.target).seconds }.max())
            let sourceAudioEnd = try XCTUnwrap(sourceAudioSegments.filter { !$0.isEmpty }
                .map { CMTimeRangeGetEnd($0.timeMapping.target).seconds }.max())
            XCTAssertEqual(sourceAudioEnd - sourceVideoEnd, 0.07, accuracy: 0.003,
                           "Fixture audio must extend 70 ms beyond video to verify output-tail clipping")
            let sourceTiming = try await dualAspectAudioTimingEvidence(at: url)
            let sourceTimingAttachment = XCTAttachment(string: try sourceTiming.jsonString())
            sourceTimingAttachment.name = "DUALASPECT-leading-edit-source-timeline-\(url.lastPathComponent)"
            sourceTimingAttachment.lifetime = .keepAlways
            add(sourceTimingAttachment)
            let sourceMovieAttachment = XCTAttachment(contentsOfFile: url)
            sourceMovieAttachment.name = "DUALASPECT-leading-edit-source-\(url.lastPathComponent)"
            sourceMovieAttachment.lifetime = .keepAlways
            add(sourceMovieAttachment)
            let sourceSignalSkew = try XCTUnwrap(sourceTiming.pcmOnsetSeconds) - sourceVideoStart
            XCTAssertEqual(sourceSignalSkew, 0.02, accuracy: 0.002,
                           "Fixture waveform onset must establish its 20 ms source A/V skew")
            if let previousSkew = sourceAudioVideoSkew {
                XCTAssertEqual(sourceSignalSkew, previousSkew, accuracy: 0.002)
            } else {
                sourceAudioVideoSkew = sourceSignalSkew
            }
        }
        let expectedSourceAudioVideoSkew = try XCTUnwrap(sourceAudioVideoSkew)

        let derivatives = try await DualAspectVideoProcessor(usesSoftwareRenderer: true).process(
            verticalSourceURL: frontURL,
            horizontalSourceURL: backURL,
            verticalResolution: CaptureVideoResolution(width: 90, height: 160),
            horizontalResolution: CaptureVideoResolution(width: 160, height: 90)
        )
        defer { try? FileManager.default.removeItem(at: derivatives.vertical.fileURL.deletingLastPathComponent()) }

        for (url, center) in [
            (derivatives.vertical.fileURL, CGPoint(x: 45, y: 80)),
            (derivatives.horizontal.fileURL, CGPoint(x: 80, y: 45))
        ] {
            let asset = AVURLAsset(url: url)
            let tracks = try await asset.loadTracks(withMediaType: .video)
            let track = try XCTUnwrap(tracks.first)
            let segments = try await track.load(.segments)
            let firstSegment = try XCTUnwrap(segments.first)
            XCTAssertFalse(firstSegment.isEmpty, "Rebased derivative must begin with media, not an empty edit")
            XCTAssertEqual(firstSegment.timeMapping.target.start.seconds, 0, accuracy: 0.002)

            let reader = try AVAssetReader(asset: asset)
            let output = AVAssetReaderTrackOutput(
                track: track,
                outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
            )
            reader.add(output)
            XCTAssertTrue(reader.startReading(), reader.error?.localizedDescription ?? "Video reader did not start")
            let sample = try XCTUnwrap(output.copyNextSampleBuffer())
            XCTAssertEqual(CMSampleBufferGetPresentationTimeStamp(sample).seconds, 0, accuracy: 0.002)
            let frame = try XCTUnwrap(CMSampleBufferGetImageBuffer(sample))
            XCTAssertGreaterThan(try luma(at: frame, x: Int(center.x), y: Int(center.y)), 32,
                                 "First encoded derivative frame must contain the source image")

            let audioTracks = try await asset.loadTracks(withMediaType: .audio)
            let audioTrack = try XCTUnwrap(audioTracks.first)
            let audioReader = try AVAssetReader(asset: asset)
            let audioOutput = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: nil)
            audioReader.add(audioOutput)
            XCTAssertTrue(audioReader.startReading(),
                          audioReader.error?.localizedDescription ?? "Audio reader did not start")
            var firstAudioPTS: CMTime?
            while let audioSample = audioOutput.copyNextSampleBuffer() {
                guard CMSampleBufferGetNumSamples(audioSample) > 0 else { continue }
                firstAudioPTS = CMSampleBufferGetPresentationTimeStamp(audioSample)
                break
            }
            let derivativeTiming = try await dualAspectAudioTimingEvidence(at: url)
            let derivativeTimingAttachment = XCTAttachment(string: try derivativeTiming.jsonString())
            derivativeTimingAttachment.name = "DUALASPECT-leading-edit-derivative-timeline-\(url.lastPathComponent)"
            derivativeTimingAttachment.lifetime = .keepAlways
            add(derivativeTimingAttachment)
            let derivativeMovieAttachment = XCTAttachment(contentsOfFile: url)
            derivativeMovieAttachment.name = "DUALASPECT-leading-edit-derivative-\(url.lastPathComponent)"
            derivativeMovieAttachment.lifetime = .keepAlways
            add(derivativeMovieAttachment)
            let derivativeVideoEnd = try XCTUnwrap(derivativeTiming.videoSegments
                .filter { !$0.empty }
                .map { $0.targetStartSeconds + $0.targetDurationSeconds }.max())
            let derivativeAudioEnd = try XCTUnwrap(derivativeTiming.audioSegments
                .filter { !$0.empty }
                .map { $0.targetStartSeconds + $0.targetDurationSeconds }.max())
            XCTAssertEqual(derivativeAudioEnd, derivativeVideoEnd, accuracy: 0.003,
                           "Audio trailing beyond the source video window must not lengthen the derivative")
            let videoPTS = CMSampleBufferGetPresentationTimeStamp(sample).seconds
            XCTAssertNotNil(firstAudioPTS, "Processed output must contain compressed audio samples")
            XCTAssertEqual(try XCTUnwrap(derivativeTiming.pcmOnsetSeconds) - videoPTS,
                           expectedSourceAudioVideoSkew, accuracy: 0.002,
                           "Decoded audio signal onset must preserve the source A/V skew; the first AAC packet may contain priming silence")
        }

        let rotatedSourceURL = rootURL.appendingPathComponent("rotation-timeline.mov")
        let markerFrame = try makePiPOrientationMarkerBuffer()
        try makeVideo(
            at: rotatedSourceURL,
            width: 180,
            height: 320,
            transform: .identity,
            pixelBuffer: markerFrame,
            firstPresentationTimeSeconds: 0.1,
            frameCount: 6
        )
        let rotationTimeline = DualAspectRecordingRotationTimeline(
            startPhysicalOrientation: .portrait,
            samples: [DualAspectRecordingOrientationSample(
                timeSeconds: 0.05,
                physicalOrientation: .landscapeRight
            )]
        )
        let rotatedResult = try await DualAspectVideoProcessor(usesSoftwareRenderer: true).process(
            sourceURL: rotatedSourceURL,
            verticalResolution: CaptureVideoResolution(width: 90, height: 160),
            horizontalResolution: CaptureVideoResolution(width: 160, height: 90),
            sourceFraming: .fullView,
            rotationTimeline: rotationTimeline
        )
        defer { try? FileManager.default.removeItem(at: rotatedResult.masterURL.deletingLastPathComponent()) }
        let rotatedTopLuma = try await lumaInFirstFrame(
            at: rotatedResult.vertical.fileURL,
            x: 45,
            y: 8
        )
        let rotatedCenterLuma = try await lumaInFirstFrame(
            at: rotatedResult.vertical.fileURL,
            x: 45,
            y: 80
        )
        XCTAssertLessThan(
            rotatedTopLuma,
            24,
            "The first visible frame must use the source-time rotation sample, leaving aspect-fit bars"
        )
        XCTAssertGreaterThan(rotatedCenterLuma, 30)
    }

    func testDeferredIndependentDualAspectCropConsumesCopiesAndPreservesNativeSources() async throws {
        let rootURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("ShotGuideDeferredDualAspectSources-\(UUID().uuidString)", isDirectory: true)
        let sourceDirectory = rootURL.appendingPathComponent("native", isDirectory: true)
        let scratchDirectory = rootURL.appendingPathComponent("crop-inputs", isDirectory: true)
        try FileManager.default.createDirectory(at: sourceDirectory, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: scratchDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: rootURL) }

        let backURL = sourceDirectory.appendingPathComponent("back.mov")
        let frontURL = sourceDirectory.appendingPathComponent("front.mov")
        try makeVideo(at: backURL, width: 320, height: 180, transform: .identity, frameCount: 6)
        try makeVideo(at: frontURL, width: 320, height: 180, transform: .identity, frameCount: 6)
        let backBytes = try Data(contentsOf: backURL)
        let frontBytes = try Data(contentsOf: frontURL)

        // DualAspectVideoProcessor owns and removes its input URLs. Deferred
        // processing must therefore pass scratch copies, never the originals
        // that were already saved to Photos.
        let backCopy = scratchDirectory.appendingPathComponent("back.mov")
        let frontCopy = scratchDirectory.appendingPathComponent("front.mov")
        try FileManager.default.copyItem(at: backURL, to: backCopy)
        try FileManager.default.copyItem(at: frontURL, to: frontCopy)
        let derivatives = try await DualAspectVideoProcessor(usesSoftwareRenderer: true).process(
            verticalSourceURL: frontCopy,
            horizontalSourceURL: backCopy,
            verticalResolution: CaptureVideoResolution(width: 90, height: 160),
            horizontalResolution: CaptureVideoResolution(width: 160, height: 90)
        )
        defer {
            try? FileManager.default.removeItem(at: derivatives.vertical.fileURL.deletingLastPathComponent())
        }

        XCTAssertTrue(FileManager.default.fileExists(atPath: backURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: frontURL.path))
        XCTAssertEqual(try Data(contentsOf: backURL), backBytes)
        XCTAssertEqual(try Data(contentsOf: frontURL), frontBytes)
        XCTAssertFalse(FileManager.default.fileExists(atPath: backCopy.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: frontCopy.path))
        XCTAssertLessThan(derivatives.vertical.outputWidth, derivatives.vertical.outputHeight)
        XCTAssertGreaterThan(derivatives.horizontal.outputWidth, derivatives.horizontal.outputHeight)
        try await assertIdentityVideo(
            at: derivatives.vertical.fileURL,
            expectedWidth: derivatives.vertical.outputWidth,
            expectedHeight: derivatives.vertical.outputHeight
        )
        try await assertIdentityVideo(
            at: derivatives.horizontal.fileURL,
            expectedWidth: derivatives.horizontal.outputWidth,
            expectedHeight: derivatives.horizontal.outputHeight
        )
    }

    func testDualAspectProcessorUsesEachSelectedResolutionAsOutputRaster() async throws {
        let rootURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("ShotGuideDualAspectFormatTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: rootURL) }

        let sourceURL = rootURL.appendingPathComponent("source.mov")
        try makeVideo(
            at: sourceURL,
            width: 640,
            height: 480,
            transform: .identity
        )
        let result = try await DualAspectVideoProcessor().process(
            sourceURL: sourceURL,
            verticalResolution: CaptureVideoResolution(width: 320, height: 240),
            horizontalResolution: CaptureVideoResolution(width: 480, height: 270),
            verticalFrameRate: 12,
            horizontalFrameRate: 24
        )
        defer { try? FileManager.default.removeItem(at: result.masterURL.deletingLastPathComponent()) }

        XCTAssertEqual(result.vertical.outputWidth, 240)
        XCTAssertEqual(result.vertical.outputHeight, 320)
        XCTAssertEqual(result.horizontal.outputWidth, 480)
        XCTAssertEqual(result.horizontal.outputHeight, 270)
        try await assertIdentityVideo(
            at: result.vertical.fileURL,
            expectedWidth: 240,
            expectedHeight: 320
        )
        try await assertIdentityVideo(
            at: result.horizontal.fileURL,
            expectedWidth: 480,
            expectedHeight: 270
        )
        let verticalAsset = AVURLAsset(url: result.vertical.fileURL)
        let horizontalAsset = AVURLAsset(url: result.horizontal.fileURL)
        let verticalTracks = try await verticalAsset.loadTracks(withMediaType: .video)
        let horizontalTracks = try await horizontalAsset.loadTracks(withMediaType: .video)
        let verticalTrack = try XCTUnwrap(verticalTracks.first)
        let horizontalTrack = try XCTUnwrap(horizontalTracks.first)
        let verticalFPS = try await verticalTrack.load(.nominalFrameRate)
        let horizontalFPS = try await horizontalTrack.load(.nominalFrameRate)
        XCTAssertEqual(verticalFPS, 12.0, accuracy: 0.5)
        XCTAssertEqual(horizontalFPS, 24.0, accuracy: 0.5)
    }

    func testASPRES0908FullViewSharedProcessorLetterboxesBothOutputsAtRequestedRaster() async throws {
        let rootURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("ShotGuideASPRES0908FullView-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
        defer { if testRun?.failureCount == 0 { try? FileManager.default.removeItem(at: rootURL) } }

        let sourceURL = rootURL.appendingPathComponent("source.mov")
        try makeTimelineVideo(
            at: sourceURL,
            width: 320,
            height: 240,
            transform: .identity,
            frameCount: 3
        )
        let result = try await DualAspectVideoProcessor().process(
            sourceURL: sourceURL,
            verticalResolution: CaptureVideoResolution(width: 160, height: 90),
            horizontalResolution: CaptureVideoResolution(width: 160, height: 90),
            sourceFraming: .fullView
        )
        defer { if testRun?.failureCount == 0 { try? FileManager.default.removeItem(at: result.masterURL.deletingLastPathComponent()) } }

        XCTAssertEqual(result.vertical.outputWidth, 90)
        XCTAssertEqual(result.vertical.outputHeight, 160)
        XCTAssertEqual(result.horizontal.outputWidth, 160)
        XCTAssertEqual(result.horizontal.outputHeight, 90)
        XCTAssertEqual(result.vertical.cropX, 0, accuracy: 0.001)
        XCTAssertEqual(result.vertical.cropY, 0, accuracy: 0.001)
        XCTAssertEqual(result.vertical.cropWidth, 320, accuracy: 0.001)
        XCTAssertEqual(result.vertical.cropHeight, 240, accuracy: 0.001)
        XCTAssertEqual(result.horizontal.cropX, 0, accuracy: 0.001)
        XCTAssertEqual(result.horizontal.cropY, 0, accuracy: 0.001)
        XCTAssertEqual(result.horizontal.cropWidth, 320, accuracy: 0.001)
        XCTAssertEqual(result.horizontal.cropHeight, 240, accuracy: 0.001)
        try await assertIdentityVideo(at: result.vertical.fileURL, expectedWidth: 90, expectedHeight: 160)
        try await assertIdentityVideo(at: result.horizontal.fileURL, expectedWidth: 160, expectedHeight: 90)

        let verticalTop = try await lumaInFirstFrame(at: result.vertical.fileURL, x: 45, y: 8)
        let verticalCenter = try await lumaInFirstFrame(at: result.vertical.fileURL, x: 45, y: 80)
        let horizontalLeft = try await lumaInFirstFrame(at: result.horizontal.fileURL, x: 8, y: 45)
        let horizontalCenter = try await lumaInFirstFrame(at: result.horizontal.fileURL, x: 80, y: 45)
        XCTAssertLessThan(verticalTop, 24)
        XCTAssertGreaterThan(verticalCenter, 30)
        XCTAssertLessThan(horizontalLeft, 24)
        XCTAssertGreaterThan(horizontalCenter, 30)
    }

    func testASPRES0908LandscapeSourceCropsVerticalFromLandscapeRegionAtFixedRaster() async throws {
        let rootURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("ShotGuideASPRES0908Landscape-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
        defer { if testRun?.failureCount == 0 { try? FileManager.default.removeItem(at: rootURL) } }

        let sourceURL = rootURL.appendingPathComponent("source.mov")
        try makeTimelineVideo(
            at: sourceURL,
            width: 240,
            height: 320,
            transform: .identity,
            frameCount: 3
        )
        let result = try await DualAspectVideoProcessor().process(
            sourceURL: sourceURL,
            verticalResolution: CaptureVideoResolution(width: 160, height: 90),
            horizontalResolution: CaptureVideoResolution(width: 160, height: 90),
            sourceFraming: .landscapeSource
        )
        defer { if testRun?.failureCount == 0 { try? FileManager.default.removeItem(at: result.masterURL.deletingLastPathComponent()) } }

        let verticalCrop = CGRect(
            x: result.vertical.cropX,
            y: result.vertical.cropY,
            width: result.vertical.cropWidth,
            height: result.vertical.cropHeight
        )
        let horizontalCrop = CGRect(
            x: result.horizontal.cropX,
            y: result.horizontal.cropY,
            width: result.horizontal.cropWidth,
            height: result.horizontal.cropHeight
        )
        let native = CGRect(x: 0, y: 0, width: 240, height: 320)
        let tolerance: CGFloat = 1
        XCTAssertGreaterThanOrEqual(horizontalCrop.minX, native.minX - tolerance)
        XCTAssertGreaterThanOrEqual(horizontalCrop.minY, native.minY - tolerance)
        XCTAssertLessThanOrEqual(horizontalCrop.maxX, native.maxX + tolerance)
        XCTAssertLessThanOrEqual(horizontalCrop.maxY, native.maxY + tolerance)
        XCTAssertTrue(horizontalCrop.width <= native.width)
        XCTAssertTrue(horizontalCrop.height <= native.height)
        XCTAssertGreaterThanOrEqual(verticalCrop.minX, horizontalCrop.minX - tolerance)
        XCTAssertGreaterThanOrEqual(verticalCrop.minY, horizontalCrop.minY - tolerance)
        XCTAssertLessThanOrEqual(verticalCrop.maxX, horizontalCrop.maxX + tolerance)
        XCTAssertLessThanOrEqual(verticalCrop.maxY, horizontalCrop.maxY + tolerance)
        XCTAssertLessThanOrEqual(verticalCrop.width, horizontalCrop.width)
        XCTAssertLessThanOrEqual(verticalCrop.height, horizontalCrop.height)
        try await assertIdentityVideo(at: result.vertical.fileURL, expectedWidth: 76, expectedHeight: 136)
        try await assertIdentityVideo(at: result.horizontal.fileURL, expectedWidth: 160, expectedHeight: 90)
    }

    func testALLRUN0908SharedSourceSelectionFollowsPhysicalOrientation() {
        let formats = [
            CameraFormat(
                id: "1080p30",
                deviceID: "rear-wide",
                position: .back,
                width: 1_920,
                height: 1_080,
                minimumFrameRate: 24,
                maximumFrameRate: 30,
                pixelFormatType: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                supportsHDR: true,
                supportsMultiCam: true,
                supportsCinematicVideo: false,
                supportsSpatialVideo: false
            ),
            CameraFormat(
                id: "4K60",
                deviceID: "rear-wide",
                position: .back,
                width: 3_840,
                height: 2_160,
                minimumFrameRate: 24,
                maximumFrameRate: 60,
                pixelFormatType: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                supportsHDR: true,
                supportsMultiCam: true,
                supportsCinematicVideo: false,
                supportsSpatialVideo: false
            )
        ]
        let configuration = DualAspectPreviewConfiguration(
            lensConfiguration: DualAspectLensConfiguration(
                verticalLensID: "rear-wide",
                horizontalLensID: "rear-wide",
                sourcePolicy: .sharedSensorCrop
            ),
            verticalResolution: CaptureVideoResolution(width: 960, height: 540),
            horizontalResolution: .hd1080,
            verticalFrameRate: 30,
            horizontalFrameRate: 30
        )
        let portraitSource = CameraCaptureController.sharedDualAspectSourceResolution(
            configuration: configuration,
            formats: formats,
            physicalOrientation: .portrait
        )
        let landscapeSource = CameraCaptureController.sharedDualAspectSourceResolution(
            configuration: configuration,
            formats: formats,
            physicalOrientation: .landscapeRight
        )
        XCTAssertEqual(portraitSource, .uhd4K)
        XCTAssertEqual(landscapeSource, .hd1080)
    }

    func testALLRUN0908RotationTimelineKeepsCanvasAndUsesAspectFitBars() {
        let timeline = DualAspectRecordingRotationTimeline(
            startPhysicalOrientation: .portrait,
            samples: [
                DualAspectRecordingOrientationSample(
                    timeSeconds: 1,
                    physicalOrientation: .landscapeRight
                )
            ]
        )
        XCTAssertEqual(
            timeline.rotationDegrees(
                at: 0,
                paneOrientation: .portrait,
                defaultPaneOrientation: .portrait
            ),
            0,
            accuracy: 0.001
        )
        XCTAssertEqual(
            timeline.rotationDegrees(
                at: 1,
                paneOrientation: .portrait,
                defaultPaneOrientation: .portrait
            ),
            90,
            accuracy: 0.001
        )

        let canvas = CGSize(width: 1_080, height: 1_920)
        let initial = DualAspectRecordingRotation.aspectFitPlacement(
            sourceSize: canvas,
            canvasSize: canvas,
            rotationDegrees: 0
        )
        let rotated = DualAspectRecordingRotation.aspectFitPlacement(
            sourceSize: canvas,
            canvasSize: canvas,
            rotationDegrees: 90
        )
        XCTAssertEqual(initial.frame, CGRect(origin: .zero, size: canvas))
        XCTAssertEqual(rotated.frame.width, canvas.width, accuracy: 0.001)
        XCTAssertLessThan(rotated.frame.height, canvas.height)
        XCTAssertEqual(rotated.frame.midX, canvas.width / 2, accuracy: 0.001)
        XCTAssertEqual(rotated.frame.midY, canvas.height / 2, accuracy: 0.001)
    }

    func testALLRUN0908TimelineExportKeepsOneRasterAndAddsRotationBars() async throws {
        let rootURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("ShotGuideALLRUN0908-(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: rootURL) }

        let sourceURL = rootURL.appendingPathComponent("source.mov")
        try makeTimelineVideo(
            at: sourceURL,
            width: 180,
            height: 320,
            transform: CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 320, ty: 0),
            frameCount: 4
        )
        let timeline = DualAspectRecordingRotationTimeline(
            startPhysicalOrientation: .portrait,
            samples: [
                DualAspectRecordingOrientationSample(
                    timeSeconds: 0.05,
                    physicalOrientation: .landscapeRight
                )
            ]
        )
        let result = try await DualAspectVideoProcessor().process(
            sourceURL: sourceURL,
            verticalResolution: CaptureVideoResolution(width: 90, height: 160),
            horizontalResolution: CaptureVideoResolution(width: 160, height: 90),
            verticalFrameRate: 30,
            horizontalFrameRate: 30,
            sourceFraming: .fullView,
            rotationTimeline: timeline
        )
        defer { try? FileManager.default.removeItem(at: result.masterURL.deletingLastPathComponent()) }

        let asset = AVURLAsset(url: result.vertical.fileURL)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        XCTAssertEqual(tracks.count, 1)
        let track = try XCTUnwrap(tracks.first)
        let size = try await track.load(.naturalSize)
        let transform = try await track.load(.preferredTransform)
        XCTAssertEqual(size.width, 90, accuracy: 0.5)
        XCTAssertEqual(size.height, 160, accuracy: 0.5)
        XCTAssertEqual(transform, .identity)

        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(
            track: track,
            outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        )
        reader.add(output)
        XCTAssertTrue(reader.startReading())
        var samples: [CMSampleBuffer] = []
        while let sample = output.copyNextSampleBuffer() {
            samples.append(sample)
        }
        XCTAssertGreaterThanOrEqual(samples.count, 4)

        let firstBuffer = try XCTUnwrap(CMSampleBufferGetImageBuffer(samples[0]))
        let lastBuffer = try XCTUnwrap(CMSampleBufferGetImageBuffer(samples.last!))
        XCTAssertLessThan(try luma(at: firstBuffer, x: 45, y: 4), 16)
        XCTAssertGreaterThan(try luma(at: firstBuffer, x: 45, y: 80), 30)
        XCTAssertGreaterThan(try luma(at: lastBuffer, x: 45, y: 4), 30)
        XCTAssertGreaterThan(try luma(at: lastBuffer, x: 45, y: 155), 30)
    }

    func testUnusedAudioCompanionMovieContainsBlackVideoAndLosslessPCM() async throws {
        let rootURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("ShotGuideUnusedAudioTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: rootURL) }
        let wavURL = rootURL.appendingPathComponent("microphone-unused-01.wav")
        try makeWAV(at: wavURL, duration: 0.2)

        let result = try await AudioCompanionMovieProcessor().process(
            wavURL: wavURL,
            displayLines: ["back.mov", "front.mov", "Front Microphone"],
            metadataSnapshot: nil
        )
        let asset = AVURLAsset(url: result.movieURL)
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        let loadedDuration = try await asset.load(.duration)
        XCTAssertEqual(videoTracks.count, 1)
        let audioTrack = try XCTUnwrap(audioTracks.first)
        let descriptions = try await audioTrack.load(.formatDescriptions)
        let description = try XCTUnwrap(descriptions.first)
        let stream = try XCTUnwrap(
            CMAudioFormatDescriptionGetStreamBasicDescription(description)?.pointee
        )
        XCTAssertEqual(stream.mFormatID, kAudioFormatLinearPCM)
        XCTAssertEqual(stream.mBitsPerChannel, 24)
        XCTAssertGreaterThan(loadedDuration.seconds, 0.15)

        let timeline = try await MediaTrackReadback.validateAudio(
            at: result.movieURL,
            expectedDurationSeconds: loadedDuration.seconds,
            label: "미사용 route MOV"
        )
        XCTAssertEqual(timeline.minimumPresentationSeconds, 0, accuracy: 0.001)

        let reader = try AVAssetReader(asset: asset)
        let videoOutput = AVAssetReaderTrackOutput(
            track: try XCTUnwrap(videoTracks.first),
            outputSettings: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
            ]
        )
        reader.add(videoOutput)
        XCTAssertTrue(reader.startReading())
        let sample = try XCTUnwrap(videoOutput.copyNextSampleBuffer())
        let pixelBuffer = try XCTUnwrap(CMSampleBufferGetImageBuffer(sample))
        let rendered = try XCTUnwrap(CIContext().createCGImage(
            CIImage(cvPixelBuffer: pixelBuffer),
            from: CGRect(x: 0, y: 0, width: 1280, height: 720)
        ))
        let attachment = XCTAttachment(image: UIImage(cgImage: rendered))
        attachment.name = "CAM906B001 MOV annotations"
        attachment.lifetime = .keepAlways
        add(attachment)
        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }
        let base = try XCTUnwrap(CVPixelBufferGetBaseAddress(pixelBuffer))
            .assumingMemoryBound(to: UInt8.self)
        let x = 16
        let y = 16
        let offset = y * CVPixelBufferGetBytesPerRow(pixelBuffer) + x * 4
        XCTAssertLessThan(base[offset], 8)
        XCTAssertLessThan(base[offset + 1], 8)
        XCTAssertLessThan(base[offset + 2], 8)
        for row in [270..<310, 340..<380, 410..<450] {
            XCTAssertTrue(row.contains { y in
                (80..<1200).contains { x in
                    base[y * CVPixelBufferGetBytesPerRow(pixelBuffer) + x * 4] > 200
                }
            }, "Each of the three annotation rows must contain white text")
        }
    }

    func testFinalMixCompanionCombinesRoutesIntoWhiteLosslessMovie() async throws {
        let rootURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("ShotGuideFinalMixTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: rootURL) }
        let frontWAV = rootURL.appendingPathComponent("front.wav")
        let backWAV = rootURL.appendingPathComponent("back.wav")
        let outputURL = rootURL.appendingPathComponent("final-mix-white.mov")
        try makeWAV(at: frontWAV, duration: 0.6)
        try makeWAV(at: backWAV, duration: 0.6)

        let renderedURL = try await AudioCompanionMovieProcessor().processFinalMix(
            sources: [
                DualCaptureAudioOutputSource(
                    routeID: "front",
                    role: .frontCamera,
                    sourceURL: frontWAV
                ),
                DualCaptureAudioOutputSource(
                    routeID: "back",
                    role: .backCamera,
                    sourceURL: backWAV
                )
            ],
            outputURL: outputURL,
            displayLines: ["back.mov", "front.mov", "This recording was generated synthetically."]
        )
        XCTAssertEqual(renderedURL, outputURL)
        let asset = AVURLAsset(url: renderedURL)
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        let videoTrack = try XCTUnwrap(videoTracks.first)
        let audioTrack = try XCTUnwrap(audioTracks.first)
        let audioDescriptions = try await audioTrack.load(.formatDescriptions)
        let audioDescription = try XCTUnwrap(audioDescriptions.first)
        let stream = try XCTUnwrap(
            CMAudioFormatDescriptionGetStreamBasicDescription(audioDescription)?.pointee
        )
        XCTAssertEqual(stream.mFormatID, kAudioFormatLinearPCM)
        XCTAssertEqual(stream.mBitsPerChannel, 24)
        let loadedDuration = try await asset.load(.duration)
        XCTAssertEqual(loadedDuration.seconds, 0.6, accuracy: 0.02)
        let timeline = try await MediaTrackReadback.validateAudio(
            at: renderedURL,
            expectedDurationSeconds: loadedDuration.seconds,
            label: "최종 믹스 MOV"
        )
        XCTAssertEqual(timeline.minimumPresentationSeconds, 0, accuracy: 0.001)

        let reader = try AVAssetReader(asset: asset)
        let videoOutput = AVAssetReaderTrackOutput(
            track: videoTrack,
            outputSettings: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
            ]
        )
        reader.add(videoOutput)
        XCTAssertTrue(reader.startReading())
        let sample = try XCTUnwrap(videoOutput.copyNextSampleBuffer())
        let pixelBuffer = try XCTUnwrap(CMSampleBufferGetImageBuffer(sample))
        let rendered = try XCTUnwrap(CIContext().createCGImage(
            CIImage(cvPixelBuffer: pixelBuffer),
            from: CGRect(x: 0, y: 0, width: 1280, height: 720)
        ))
        let attachment = XCTAttachment(image: UIImage(cgImage: rendered))
        attachment.name = "CAM906B001 MOV annotations"
        attachment.lifetime = .keepAlways
        add(attachment)
        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }
        let base = try XCTUnwrap(CVPixelBufferGetBaseAddress(pixelBuffer))
            .assumingMemoryBound(to: UInt8.self)
        let x = 16
        let y = 16
        let offset = y * CVPixelBufferGetBytesPerRow(pixelBuffer) + x * 4
        XCTAssertGreaterThan(base[offset], 240)
        XCTAssertGreaterThan(base[offset + 1], 240)
        XCTAssertGreaterThan(base[offset + 2], 240)
        for row in [270..<310, 340..<380, 410..<450] {
            XCTAssertTrue(row.contains { y in
                (80..<1200).contains { x in
                    base[y * CVPixelBufferGetBytesPerRow(pixelBuffer) + x * 4] < 40
                }
            }, "Each of the three annotation rows must contain black text")
        }
    }

    func testOMNMX1015AFinalMixRetainsEveryRouteRegardlessOfLegacyControls() async throws {
        let rootURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("ShotGuideAUDMER0904FinalMixTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: rootURL) }

        let routeURLs = try (0..<4).map { index -> URL in
            let url = rootURL.appendingPathComponent("route-\(index).wav")
            try makeWAV(at: url, duration: 0.2, frequency: 440 + Double(index) * 110)
            return url
        }
        let outputURL = rootURL.appendingPathComponent("final-mix-white.mov")
        let metadata = CaptureMetadataSnapshot.current(location: nil)
        _ = try await AudioCompanionMovieProcessor().processFinalMix(
            sources: routeURLs.enumerated().map { index, url in
                DualCaptureAudioOutputSource(
                    routeID: "route-\(index)",
                    role: .unused,
                    sourceURL: url
                )
            },
            outputURL: outputURL,
            metadataSnapshot: metadata,
            controls: .bypass
        )

        let asset = AVURLAsset(url: outputURL)
        let metadataItems = try await asset.load(.metadata)
        let captureItem = try XCTUnwrap(metadataItems.first {
            $0.identifier?.rawValue == "mdta/com.taption.shotguide.capture"
        })
        let payload = try XCTUnwrap(captureItem.value as? String)
        let fields = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(payload.utf8)) as? [String: String]
        )
        XCTAssertEqual(fields["audioInputRouteCount"], "4")
        XCTAssertEqual(fields["audioRawInputRouteCount"], "4")
        XCTAssertEqual(fields["audioSelectedRouteCount"], "4")
        XCTAssertEqual(fields["audioNoiseReduction"], "0.000")
        XCTAssertEqual(fields["audioBypassed"], "false")
        XCTAssertEqual(fields["audioAlgorithm"], ClearSceneSynchronizedMixer.algorithm)
        XCTAssertEqual(fields["audioDroppedRouteIDs"], "")
        XCTAssertEqual(fields["audioFallbackReasons"], "")
    }

    func testClearSceneUsesAtMostThreeUniqueRoutesAndRejectsDuplicateBeam() {
        let engine = ClearSceneSelectiveFusionEngine()
        let front = makeStereoAudioBlock(routeID: "front", frequency: 880, amplitude: 0.25)
        let duplicatedBack = ClearSceneAudioRouteBlock(routeID: "back", samples: front.samples)
        let omni = makeStereoAudioBlock(routeID: "omni", frequency: 311, amplitude: 0.18)
        let ignoredFourth = makeStereoAudioBlock(routeID: "external", frequency: 173, amplitude: 0.1)

        let result = engine.process([front, duplicatedBack, omni, ignoredFourth])

        XCTAssertEqual(result.decision.rawInputRouteCount, 4)
        XCTAssertEqual(result.decision.inputRouteCount, 3)
        XCTAssertEqual(result.decision.duplicateRouteIDs, ["back"])
        XCTAssertEqual(result.decision.droppedRouteIDs, ["back"])
        XCTAssertNil(result.decision.fallbackReason)
        XCTAssertEqual(result.samples.count, 960)
        XCTAssertEqual(
            result.decision.routeWeights.values.reduce(0, +),
            1,
            accuracy: 0.001
        )
    }

    func testClearSceneFallsBackFromThreeToTwoToOneActualRoutes() {
        let front = makeStereoAudioBlock(routeID: "front", frequency: 880, amplitude: 0.25)
        let back = makeStereoAudioBlock(routeID: "back", frequency: 440, amplitude: 0.2)
        let omni = makeStereoAudioBlock(routeID: "omni", frequency: 233, amplitude: 0.15)

        let three = ClearSceneSelectiveFusionEngine().process([front, back, omni])
        let two = ClearSceneSelectiveFusionEngine().process([front, back])
        let one = ClearSceneSelectiveFusionEngine().process([front])

        XCTAssertEqual(three.decision.inputRouteCount, 3)
        XCTAssertEqual(three.decision.rawInputRouteCount, 3)
        XCTAssertEqual(two.decision.inputRouteCount, 2)
        XCTAssertEqual(two.decision.rawInputRouteCount, 2)
        XCTAssertEqual(one.decision.inputRouteCount, 1)
        XCTAssertEqual(one.decision.rawInputRouteCount, 1)
        XCTAssertNil(three.decision.fallbackReason)
        XCTAssertEqual(two.decision.fallbackReason, "2_route_fallback")
        XCTAssertEqual(one.decision.fallbackReason, "1_route_fallback")
        XCTAssertTrue(one.decision.usedSingleReferenceFallback)
        XCTAssertEqual(one.decision.routeWeights, ["front": 1])
    }

    func testClearSceneReportsRouteCapAndDroppedRoute() {
        let routes = [
            makeStereoAudioBlock(routeID: "front", frequency: 1_200, amplitude: 0.25),
            makeStereoAudioBlock(routeID: "back", frequency: 2_400, amplitude: 0.2),
            makeStereoAudioBlock(routeID: "omni", frequency: 3_600, amplitude: 0.15),
            makeStereoAudioBlock(routeID: "external", frequency: 4_800, amplitude: 0.1)
        ]

        let result = ClearSceneSelectiveFusionEngine().process(routes)

        XCTAssertEqual(result.decision.rawInputRouteCount, 4)
        XCTAssertEqual(result.decision.inputRouteCount, 3)
        XCTAssertEqual(result.decision.droppedRouteIDs.count, 1)
        XCTAssertEqual(result.decision.fallbackReason, "route_cap_3_dropped")
        XCTAssertFalse(result.decision.routeWeights.isEmpty)
        XCTAssertLessThanOrEqual(result.decision.routeWeights.count, 3)
    }

    func testClearSceneBypassPreservesSamplesExactly() {
        let route = makeStereoAudioBlock(routeID: "front", frequency: 880, amplitude: 0.25)

        let result = ClearSceneSelectiveFusionEngine().process(
            [route],
            controls: .bypass
        )

        XCTAssertEqual(result.samples, route.samples)
        XCTAssertTrue(result.decision.bypassed)
        XCTAssertEqual(result.decision.fallbackReason, "1_route_fallback")
        XCTAssertFalse(result.decision.highConfidenceNoiseAttenuation)
    }

    func testClearSceneNoiseReductionOnlyChangesStationaryNuisance() {
        let clean = makeStereoAudioBlock(routeID: "clean", frequency: 880, amplitude: 0.25)
        let noReduction = ClearSceneSelectiveFusionEngine().process(
            [clean],
            controls: ClearSceneFusionControls(noiseReduction: 0)
        )
        let fullReduction = ClearSceneSelectiveFusionEngine().process(
            [clean],
            controls: ClearSceneFusionControls(noiseReduction: 1)
        )

        XCTAssertEqual(noReduction.samples.count, fullReduction.samples.count)
        for (left, right) in zip(noReduction.samples, fullReduction.samples) {
            XCTAssertEqual(left, right, accuracy: 0.000_001)
        }
        XCTAssertFalse(fullReduction.decision.highConfidenceNoiseAttenuation)

        let hum = makeStereoAudioBlock(routeID: "hum", frequency: 60, amplitude: 0.3)
        let untouchedHum = ClearSceneSelectiveFusionEngine().process(
            [hum],
            controls: ClearSceneFusionControls(noiseReduction: 0)
        )
        var reducedHum = untouchedHum
        let engine = ClearSceneSelectiveFusionEngine()
        for _ in 0..<40 {
            reducedHum = engine.process(
                [hum],
                controls: ClearSceneFusionControls(noiseReduction: 1)
            )
        }

        XCTAssertTrue(reducedHum.decision.highConfidenceNoiseAttenuation)
        XCTAssertLessThan(audioRMS(reducedHum.samples), audioRMS(untouchedHum.samples))
    }

    func testClearSceneFractionalDelayInterpolatesWithoutBypassMutation() {
        let samples: [Float] = [1, 1, 0, 0, 0, 0]

        let aligned = ClearSceneFractionalDelay.apply(samples, fraction: 0.5)

        XCTAssertEqual(aligned[0], 0.5, accuracy: 0.000_001)
        XCTAssertEqual(aligned[1], 0.5, accuracy: 0.000_001)
        XCTAssertEqual(aligned[2], 0.5, accuracy: 0.000_001)
        XCTAssertEqual(aligned[3], 0.5, accuracy: 0.000_001)
        XCTAssertEqual(ClearSceneFractionalDelay.apply(samples, fraction: 0), samples)
    }

    func testClearSceneAttenuatesOnlyHighConfidenceStationaryNuisance() {
        let engine = ClearSceneSelectiveFusionEngine()
        let hum = makeStereoAudioBlock(routeID: "omni", frequency: 60, amplitude: 0.3)
        var result = engine.process([hum])
        for _ in 0..<39 {
            result = engine.process([hum])
        }

        XCTAssertTrue(result.decision.highConfidenceNoiseAttenuation)
        XCTAssertLessThan(audioRMS(result.samples), audioRMS(hum.samples) * 0.8)
    }

    func testClearScenePreservesUncertainAmbienceAndSanitizesInvalidSamples() {
        let ambience = makeStereoAudioBlock(routeID: "ambient", frequency: 440, amplitude: 0.2)
        let preserved = ClearSceneSelectiveFusionEngine().process([ambience])
        XCTAssertFalse(preserved.decision.highConfidenceNoiseAttenuation)
        XCTAssertGreaterThan(audioRMS(preserved.samples), 0.05)

        let quietUncertain = makeStereoAudioBlock(
            routeID: "uncertain",
            frequency: 213,
            amplitude: 0.001
        )
        let twoRouteResult = ClearSceneSelectiveFusionEngine().process([ambience, quietUncertain])
        XCTAssertEqual(
            twoRouteResult.decision.routeWeights["uncertain"] ?? -1,
            0.15,
            accuracy: 0.001
        )

        var invalidSamples = ambience.samples
        invalidSamples[0] = .nan
        invalidSamples[1] = .infinity
        let sanitized = ClearSceneSelectiveFusionEngine().process([
            ClearSceneAudioRouteBlock(routeID: "invalid", samples: invalidSamples)
        ])
        XCTAssertTrue(sanitized.samples.allSatisfy(\.isFinite))
        XCTAssertTrue(sanitized.samples.allSatisfy { abs($0) <= 0.98 })
    }

    func testUnusedAudioCompanionCancellationRemovesPartialMovie() async throws {
        let rootURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("ShotGuideUnusedAudioCancellation-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: rootURL) }
        let wavURL = rootURL.appendingPathComponent("microphone-unused-01.wav")
        let movieURL = wavURL.deletingPathExtension().appendingPathExtension("audio.mov")
        try makeWAV(at: wavURL, duration: 0.2)

        let task = Task {
            try await AudioCompanionMovieProcessor().process(
                wavURL: wavURL,
                metadataSnapshot: nil
            )
        }
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("취소된 companion 처리가 성공으로 끝났습니다.")
        } catch is CancellationError {
            // Expected.
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: movieURL.path))
    }

    func testMediaTrackReadbackValidatesWAVSampleTimeline() async throws {
        let rootURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("ShotGuideReadbackTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: rootURL) }
        let wavURL = rootURL.appendingPathComponent("audio.wav")
        try makeWAV(at: wavURL, duration: 0.2)

        let timeline = try await MediaTrackReadback.validateAudio(
            at: wavURL,
            expectedDurationSeconds: 0.2,
            label: "테스트 WAV"
        )

        XCTAssertGreaterThan(timeline.sampleCount, 0)
        XCTAssertEqual(timeline.minimumPresentationSeconds, 0, accuracy: 0.001)
        XCTAssertGreaterThan(timeline.maximumEndSeconds, 0.15)
        XCTAssertEqual(timeline.maximumRegressionSeconds, 0, accuracy: 0.001)
    }

    func testMediaTrackReadbackAcceptsShortAudioButRejectsOverrun() {
        // An audio track that stops short of the last video frame only leaves a
        // quiet tail, so it must not destroy the take. The 4K60 Horizon Lock
        // path was measured leaving the audio 0.78 s short while its own sample
        // count matched the real recording duration, and the symmetric check
        // rejected every one of those recordings.
        XCTAssertTrue(MediaTrackReadback.acceptsAudioEndOverrun(-0.78))
        XCTAssertTrue(MediaTrackReadback.acceptsAudioEndOverrun(-0.35))
        XCTAssertTrue(MediaTrackReadback.acceptsAudioEndOverrun(0))
        XCTAssertTrue(MediaTrackReadback.acceptsAudioEndOverrun(0.35))

        // Audio running past the last frame is never played, so it stays strict.
        XCTAssertFalse(MediaTrackReadback.acceptsAudioEndOverrun(0.36))
        XCTAssertFalse(MediaTrackReadback.acceptsAudioEndOverrun(0.78))

        // A shortfall this large means the audio track genuinely failed.
        XCTAssertFalse(MediaTrackReadback.acceptsAudioEndOverrun(-2.01))
    }

    func testQualityLabRequiresExplicitOptInAndDeletesEverything() throws {
        let rootURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("ShotGuideTests-\(UUID().uuidString)", isDirectory: true)
        let lab = CameraQualityLab(rootURL: rootURL)
        let buffer = try makePixelBuffer(width: 8, height: 6)
        let result = try CameraFrameProcessor().process(pixelBuffer: buffer)

        XCTAssertNil(try lab.record(original: buffer, processed: result))
        XCTAssertFalse(FileManager.default.fileExists(atPath: rootURL.path))

        lab.setOptIn(true)
        XCTAssertEqual(lab.currentLifecycle, .enabled)
        let recordURL = try XCTUnwrap(lab.record(original: buffer, processed: result))
        XCTAssertTrue(FileManager.default.fileExists(atPath: recordURL.appendingPathComponent("original.jpg").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: recordURL.appendingPathComponent("processed.jpg").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: recordURL.appendingPathComponent("metadata.json").path))
        XCTAssertEqual(lab.evidenceSummary.recordCount, 1)
        XCTAssertEqual(lab.currentLifecycle, .enabled)

        try lab.deleteAll()
        XCTAssertFalse(FileManager.default.fileExists(atPath: rootURL.path))
    }

    private func makePixelBuffer(width: Int, height: Int) throws -> CVPixelBuffer {
        var pixelBuffer: CVPixelBuffer?
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            width,
            height,
            kCVPixelFormatType_32BGRA,
            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary,
            &pixelBuffer
        )
        XCTAssertEqual(status, kCVReturnSuccess)
        let buffer = try XCTUnwrap(pixelBuffer)
        CVPixelBufferLockBaseAddress(buffer, [])
        if let baseAddress = CVPixelBufferGetBaseAddress(buffer) {
            memset(baseAddress, 127, CVPixelBufferGetDataSize(buffer))
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        return buffer
    }

    private func makeSolidPixelBuffer(width: Int, height: Int, bgra: [UInt8]) throws -> CVPixelBuffer {
        XCTAssertEqual(bgra.count, 4)
        let buffer = try makePixelBuffer(width: width, height: height)
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let base = try XCTUnwrap(CVPixelBufferGetBaseAddress(buffer)).assumingMemoryBound(to: UInt8.self)
        let bytesPerRow = CVPixelBufferGetBytesPerRow(buffer)
        for y in 0..<height {
            let row = base.advanced(by: y * bytesPerRow)
            for x in 0..<width {
                let pixel = row.advanced(by: x * 4)
                pixel[0] = bgra[0]
                pixel[1] = bgra[1]
                pixel[2] = bgra[2]
                pixel[3] = bgra[3]
            }
        }
        return buffer
    }

    private func pixel(in image: CGImage, x: CGFloat, y: CGFloat) -> (red: UInt8, green: UInt8, blue: UInt8) {
        let width = image.width
        let height = image.height
        var rgba = [UInt8](repeating: 0, count: width * height * 4)
        let bitmapInfo = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        rgba.withUnsafeMutableBytes { bytes in
            guard let context = CGContext(
                data: bytes.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: bitmapInfo
            ) else { return }
            context.translateBy(x: 0, y: CGFloat(height))
            context.scaleBy(x: 1, y: -1)
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        let px = min(max(Int(x.rounded(.down)), 0), width - 1)
        let py = min(max(Int(y.rounded(.down)), 0), height - 1)
        let offset = (py * width + px) * 4
        return (rgba[offset], rgba[offset + 1], rgba[offset + 2])
    }

    private func isRed(_ pixel: (red: UInt8, green: UInt8, blue: UInt8)) -> Bool {
        Int(pixel.red) > 100 && Int(pixel.red) > Int(pixel.blue) + 35
    }

    private func isBlue(_ pixel: (red: UInt8, green: UInt8, blue: UInt8)) -> Bool {
        Int(pixel.blue) > 100 && Int(pixel.blue) > Int(pixel.red) + 35
    }

    private func makePiPOrientationMarkerBuffer() throws -> CVPixelBuffer {
        let width = 120
        let height = 120
        let buffer = try makePixelBuffer(width: width, height: height)
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let base = try XCTUnwrap(CVPixelBufferGetBaseAddress(buffer))
            .assumingMemoryBound(to: UInt8.self)
        let bytesPerRow = CVPixelBufferGetBytesPerRow(buffer)
        // Distinct top/bottom and left/right markers expose quarter turns,
        // half turns, and reflected track transforms after video export.
        let colors: [[UInt8]] = [
            [0, 0, 255, 255],       // top-left red (BGRA)
            [0, 255, 0, 255],       // top-right green
            [255, 0, 0, 255],       // bottom-left blue
            [0, 255, 255, 255]      // bottom-right yellow
        ]
        for y in 0..<height {
            for x in 0..<width {
                let quadrant = (y < height / 2 ? 0 : 2) + (x < width / 2 ? 0 : 1)
                let pixel = base.advanced(by: y * bytesPerRow + x * 4)
                pixel[0] = colors[quadrant][0]
                pixel[1] = colors[quadrant][1]
                pixel[2] = colors[quadrant][2]
                pixel[3] = colors[quadrant][3]
            }
        }
        return buffer
    }

    private func rotatedPiPOrientationMarkerBuffer(
        _ source: CVPixelBuffer,
        degrees: Double
    ) throws -> CVPixelBuffer {
        let width = CVPixelBufferGetWidth(source)
        let height = CVPixelBufferGetHeight(source)
        guard width == height else {
            throw CaptureError.captureFailed("회전 marker fixture는 정사각형이어야 합니다.")
        }
        let normalized = Int(CameraSourceToDisplayTransform(
            rotationDegrees: degrees,
            mirrorsHorizontally: false
        ).rotationDegrees.rounded())
        let destination = try makePixelBuffer(width: width, height: height)
        CVPixelBufferLockBaseAddress(source, .readOnly)
        CVPixelBufferLockBaseAddress(destination, [])
        defer {
            CVPixelBufferUnlockBaseAddress(destination, [])
            CVPixelBufferUnlockBaseAddress(source, .readOnly)
        }
        let sourceBase = try XCTUnwrap(CVPixelBufferGetBaseAddress(source))
            .assumingMemoryBound(to: UInt8.self)
        let destinationBase = try XCTUnwrap(CVPixelBufferGetBaseAddress(destination))
            .assumingMemoryBound(to: UInt8.self)
        let sourceBytesPerRow = CVPixelBufferGetBytesPerRow(source)
        let destinationBytesPerRow = CVPixelBufferGetBytesPerRow(destination)
        for y in 0..<height {
            for x in 0..<width {
                let (sourceX, sourceY): (Int, Int) = switch normalized {
                case 90: (y, height - 1 - x)
                case 180: (width - 1 - x, height - 1 - y)
                case 270: (width - 1 - y, x)
                default: (x, y)
                }
                let sourcePixel = sourceBase.advanced(by: sourceY * sourceBytesPerRow + sourceX * 4)
                let destinationPixel = destinationBase.advanced(by: y * destinationBytesPerRow + x * 4)
                destinationPixel.update(from: sourcePixel, count: 4)
            }
        }
        return destination
    }

    private func markerColors(
        in image: CGImage,
        normalizedRegion: CGRect,
        points: [CGPoint]
    ) throws -> [Int] {
        var renderedBuffer: CVPixelBuffer?
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            image.width,
            image.height,
            kCVPixelFormatType_32BGRA,
            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary,
            &renderedBuffer
        )
        XCTAssertEqual(status, kCVReturnSuccess)
        let pixels = try XCTUnwrap(renderedBuffer)
        CIContext().render(
            CIImage(cgImage: image),
            to: pixels,
            bounds: CGRect(x: 0, y: 0, width: image.width, height: image.height),
            colorSpace: CGColorSpaceCreateDeviceRGB()
        )
        CVPixelBufferLockBaseAddress(pixels, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixels, .readOnly) }
        let base = try XCTUnwrap(CVPixelBufferGetBaseAddress(pixels))
            .assumingMemoryBound(to: UInt8.self)
        let bytesPerRow = CVPixelBufferGetBytesPerRow(pixels)
        let region = CGRect(
            x: normalizedRegion.minX * CGFloat(image.width),
            y: normalizedRegion.minY * CGFloat(image.height),
            width: normalizedRegion.width * CGFloat(image.width),
            height: normalizedRegion.height * CGFloat(image.height)
        )
        return points.map { point in
            let x = min(image.width - 1, max(0, Int(region.minX + point.x * region.width)))
            let y = min(image.height - 1, max(0, Int(region.minY + point.y * region.height)))
            let pixel = base.advanced(by: y * bytesPerRow + x * 4)
            let blue = Int(pixel[0])
            let green = Int(pixel[1])
            let red = Int(pixel[2])
            if red > 160, green > 160 { return 3 } // yellow
            if red > green, red > blue { return 0 }
            if green > red, green > blue { return 1 }
            if blue > red, blue > green { return 2 }
            return -1
        }
    }

    private func makePortraitDepthBuffer(width: Int, height: Int) throws -> CVPixelBuffer {
        var pixelBuffer: CVPixelBuffer?
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            width,
            height,
            kCVPixelFormatType_OneComponent8,
            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary,
            &pixelBuffer
        )
        XCTAssertEqual(status, kCVReturnSuccess)
        let buffer = try XCTUnwrap(pixelBuffer)
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let bytesPerRow = CVPixelBufferGetBytesPerRow(buffer)
        let base = try XCTUnwrap(CVPixelBufferGetBaseAddress(buffer))
            .assumingMemoryBound(to: UInt8.self)
        for y in 0..<height {
            for x in 0..<width {
                base[y * bytesPerRow + x] = x < width / 2 ? 0 : 255
            }
        }
        return buffer
    }

    private func makeWAV(
        at url: URL,
        duration: TimeInterval,
        frequency: Double = 440
    ) throws {
        let format = try XCTUnwrap(
            AVAudioFormat(
                commonFormat: .pcmFormatInt16,
                sampleRate: 48_000,
                channels: 1,
                interleaved: true
            )
        )
        let file = try AVAudioFile(
            forWriting: url,
            settings: format.settings,
            commonFormat: .pcmFormatInt16,
            interleaved: true
        )
        let frameCount = AVAudioFrameCount(48_000 * duration)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount))
        buffer.frameLength = frameCount
        let channel = try XCTUnwrap(buffer.int16ChannelData?[0])
        for frame in 0..<Int(frameCount) {
            channel[frame] = Int16(sin(Double(frame) * 2 * .pi * frequency / 48_000) * 12_000)
        }
        try file.write(from: buffer)
    }

    private func makeMovieWithDelayedAudio(
        videoURL: URL,
        audioURL: URL,
        outputURL: URL,
        audioStartSeconds: Double
    ) async throws {
        let videoAsset = AVURLAsset(url: videoURL)
        let audioAsset = AVURLAsset(url: audioURL)
        let sourceVideoTracks = try await videoAsset.loadTracks(withMediaType: .video)
        let sourceAudioTracks = try await audioAsset.loadTracks(withMediaType: .audio)
        let sourceVideo = try XCTUnwrap(sourceVideoTracks.first)
        let sourceAudio = try XCTUnwrap(sourceAudioTracks.first)
        let videoDuration = try await videoAsset.load(.duration)
        let audioDuration = try await audioAsset.load(.duration)
        let composition = AVMutableComposition()
        let video = try XCTUnwrap(composition.addMutableTrack(
            withMediaType: .video,
            preferredTrackID: kCMPersistentTrackID_Invalid
        ))
        let audio = try XCTUnwrap(composition.addMutableTrack(
            withMediaType: .audio,
            preferredTrackID: kCMPersistentTrackID_Invalid
        ))
        try video.insertTimeRange(
            CMTimeRange(start: .zero, duration: videoDuration),
            of: sourceVideo,
            at: .zero
        )
        try audio.insertTimeRange(
            CMTimeRange(start: .zero, duration: audioDuration),
            of: sourceAudio,
            at: CMTime(seconds: audioStartSeconds, preferredTimescale: 60_000)
        )
        let exporter = try XCTUnwrap(AVAssetExportSession(
            asset: composition,
            presetName: AVAssetExportPresetPassthrough
        ))
        try await exporter.export(to: outputURL, as: .mov)
    }

    private struct DualAspectTrackSegmentEvidence: Codable {
        let empty: Bool
        let sourceStartSeconds: Double
        let sourceDurationSeconds: Double
        let targetStartSeconds: Double
        let targetDurationSeconds: Double
    }

    private struct DualAspectAudioTimingEvidence: Codable {
        let videoSegments: [DualAspectTrackSegmentEvidence]
        let audioSegments: [DualAspectTrackSegmentEvidence]
        let encodedAudioFirstPTSSeconds: Double?
        let encodedAudioInitialPTSSeconds: [Double]
        let decodedPCMFirstPTSSeconds: Double?
        let decodedPCMOnsetSeconds: Double?
        let decodedPCMOnsetAmplitude: Float?
        let decodedPCMInitialSamples: [Float]
        let decodedPCMStatus: String

        var pcmOnsetSeconds: Double? { decodedPCMOnsetSeconds }

        func jsonString() throws -> String {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            return String(decoding: try encoder.encode(self), as: UTF8.self)
        }
    }

    private func dualAspectAudioTimingEvidence(at url: URL) async throws -> DualAspectAudioTimingEvidence {
        let asset = AVURLAsset(url: url)
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        let videoTrack = try XCTUnwrap(videoTracks.first)
        let audioTrack = try XCTUnwrap(audioTracks.first)
        let videoSegments = try await videoTrack.load(.segments)
        let audioSegments = try await audioTrack.load(.segments)
        func segmentRows(_ segments: [AVAssetTrackSegment]) -> [DualAspectTrackSegmentEvidence] {
            segments.map { segment in
                let source = segment.timeMapping.source
                let target = segment.timeMapping.target
                return DualAspectTrackSegmentEvidence(
                    empty: segment.isEmpty,
                    sourceStartSeconds: source.start.isNumeric ? source.start.seconds : -1,
                    sourceDurationSeconds: source.duration.isNumeric ? source.duration.seconds : -1,
                    targetStartSeconds: target.start.isNumeric ? target.start.seconds : -1,
                    targetDurationSeconds: target.duration.isNumeric ? target.duration.seconds : -1
                )
            }
        }

        let encodedReader = try AVAssetReader(asset: asset)
        let encodedOutput = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: nil)
        encodedReader.add(encodedOutput)
        guard encodedReader.startReading() else {
            throw encodedReader.error ?? CaptureError.captureFailed("오디오 packet readback을 시작할 수 없습니다.")
        }
        var encodedPTS: [Double] = []
        while let sample = encodedOutput.copyNextSampleBuffer() {
            guard CMSampleBufferGetNumSamples(sample) > 0 else { continue }
            let pts = CMSampleBufferGetPresentationTimeStamp(sample)
            if pts.isNumeric { encodedPTS.append(pts.seconds) }
        }
        if encodedReader.status == .failed {
            throw encodedReader.error ?? CaptureError.captureFailed("오디오 packet readback에 실패했습니다.")
        }

        let pcmReader = try AVAssetReader(asset: asset)
        let pcmOutput = AVAssetReaderTrackOutput(
            track: audioTrack,
            outputSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: 48_000,
                AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 32,
                AVLinearPCMIsFloatKey: true,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false
            ]
        )
        pcmReader.add(pcmOutput)
        guard pcmReader.startReading() else {
            throw pcmReader.error ?? CaptureError.captureFailed("오디오 PCM readback을 시작할 수 없습니다.")
        }
        var firstPCMPTS: Double?
        var onsetSeconds: Double?
        var onsetAmplitude: Float?
        var initialSamples: [Float] = []
        while let sample = pcmOutput.copyNextSampleBuffer() {
            guard let blockBuffer = CMSampleBufferGetDataBuffer(sample) else { continue }
            let pts = CMSampleBufferGetPresentationTimeStamp(sample)
            guard pts.isNumeric else { continue }
            if firstPCMPTS == nil { firstPCMPTS = pts.seconds }
            let byteCount = CMBlockBufferGetDataLength(blockBuffer)
            guard byteCount >= MemoryLayout<Float>.size else { continue }
            var values = [Float](repeating: 0, count: byteCount / MemoryLayout<Float>.size)
            let status = values.withUnsafeMutableBytes { bytes in
                CMBlockBufferCopyDataBytes(
                    blockBuffer,
                    atOffset: 0,
                    dataLength: byteCount,
                    destination: bytes.baseAddress!
                )
            }
            guard status == kCMBlockBufferNoErr else {
                throw CaptureError.captureFailed("오디오 PCM buffer를 읽을 수 없습니다.")
            }
            if initialSamples.count < 16 {
                initialSamples.append(contentsOf: values.prefix(16 - initialSamples.count))
            }
            if onsetSeconds == nil,
               let index = values.firstIndex(where: { abs($0) > 0.01 }) {
                onsetSeconds = pts.seconds + Double(index) / 48_000
                onsetAmplitude = values[index]
            }
        }
        if pcmReader.status == .failed {
            throw pcmReader.error ?? CaptureError.captureFailed("오디오 PCM readback에 실패했습니다.")
        }

        return DualAspectAudioTimingEvidence(
            videoSegments: segmentRows(videoSegments),
            audioSegments: segmentRows(audioSegments),
            encodedAudioFirstPTSSeconds: encodedPTS.first,
            encodedAudioInitialPTSSeconds: Array(encodedPTS.prefix(8)),
            decodedPCMFirstPTSSeconds: firstPCMPTS,
            decodedPCMOnsetSeconds: onsetSeconds,
            decodedPCMOnsetAmplitude: onsetAmplitude,
            decodedPCMInitialSamples: initialSamples,
            decodedPCMStatus: String(describing: pcmReader.status)
        )
    }

    private func makeStereoAudioBlock(
        routeID: String,
        frequency: Double,
        amplitude: Float,
        frameCount: Int = 480
    ) -> ClearSceneAudioRouteBlock {
        var samples = [Float](repeating: 0, count: frameCount * 2)
        for frame in 0..<frameCount {
            let sample = amplitude * Float(sin(2 * Double.pi * frequency * Double(frame) / 48_000))
            samples[frame * 2] = sample
            samples[frame * 2 + 1] = sample
        }
        return ClearSceneAudioRouteBlock(routeID: routeID, samples: samples)
    }

    private func audioRMS(_ samples: [Float]) -> Float {
        guard !samples.isEmpty else { return 0 }
        let energy = samples.reduce(Float.zero) { $0 + $1 * $1 }
        return sqrt(energy / Float(samples.count))
    }

    /// Counts pixels with the hue of the HUD accent `#3D9CFF` (blue over green over red).
    /// Hue and saturation are compared because compression and text edges darken the exact color.
    /// FIRSTGAP1209: the accent's hue is 211° and its saturation 0.76; the window keeps out other blues such as
    /// system blue `#007AFF` (saturation 1) and sky blue `#87CEEB` (saturation 0.43).
    private func accentBluePixelCount(inFirstFrameOf asset: AVAsset) async throws -> Int {
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let track = try XCTUnwrap(tracks.first)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(
            track: track,
            outputSettings: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
            ]
        )
        reader.add(output)
        XCTAssertTrue(reader.startReading())
        let sample = try XCTUnwrap(output.copyNextSampleBuffer())
        let pixelBuffer = try XCTUnwrap(CMSampleBufferGetImageBuffer(sample))
        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }
        let base = try XCTUnwrap(CVPixelBufferGetBaseAddress(pixelBuffer))
            .assumingMemoryBound(to: UInt8.self)
        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)
        let bytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer)
        var count = 0
        for y in 0..<height {
            let row = base.advanced(by: y * bytesPerRow)
            for x in 0..<width {
                let pixel = row.advanced(by: x * 4)
                let blue = Int(pixel[0]), green = Int(pixel[1]), red = Int(pixel[2])
                guard blue > 150, blue > green, green > red else { continue }
                let spread = Double(blue - red)
                let hue = 240 + 60 * Double(red - green) / spread
                let saturation = spread / Double(blue)
                if (200...222).contains(hue), (0.62...0.88).contains(saturation) {
                    count += 1
                }
            }
        }
        return count
    }

    private func makeVideo(
        at url: URL,
        width: Int,
        height: Int,
        transform: CGAffineTransform,
        pixelBuffer: CVPixelBuffer? = nil,
        firstPresentationTimeSeconds: Double = 0,
        frameCount: Int = 3,
        codec: AVVideoCodecType = .h264,
        hdr: Bool = false
    ) throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        var compression: [String: Any] = [AVVideoAverageBitRateKey: 500_000, AVVideoExpectedSourceFrameRateKey: 30]
        if hdr { compression[AVVideoProfileLevelKey] = kVTProfileLevel_HEVC_Main10_AutoLevel }
        var settings: [String: Any] = [AVVideoCodecKey: codec, AVVideoWidthKey: width,
            AVVideoHeightKey: height, AVVideoCompressionPropertiesKey: compression]
        if hdr { settings[AVVideoColorPropertiesKey] = [
            AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_2020,
            AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_2100_HLG,
            AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_2020] }
        let input = AVAssetWriterInput(
            mediaType: .video,
            outputSettings: settings
        )
        input.transform = transform
        input.expectsMediaDataInRealTime = false
        guard writer.canAdd(input) else { throw CaptureError.captureFailed("fixture video input을 추가할 수 없습니다.") }
        writer.add(input)
        guard writer.startWriting() else {
            throw writer.error ?? CaptureError.captureFailed("fixture video writer를 시작할 수 없습니다.")
        }
        writer.startSession(atSourceTime: .zero)
        let frame: CVPixelBuffer
        if let pixelBuffer {
            frame = pixelBuffer
        } else {
            frame = try makePixelBuffer(width: width, height: height)
        }
        guard let formatDescription = makeFormatDescription(for: frame) else {
            throw CaptureError.captureFailed("fixture video format을 만들 수 없습니다.")
        }
        for index in 0..<frameCount {
            while !input.isReadyForMoreMediaData {
                RunLoop.current.run(until: Date().addingTimeInterval(0.01))
            }
            var timing = CMSampleTimingInfo(
                duration: CMTime(value: 1, timescale: 30),
                presentationTimeStamp: CMTime(
                    seconds: firstPresentationTimeSeconds + Double(index) / 30,
                    preferredTimescale: 60_000
                ),
                decodeTimeStamp: .invalid
            )
            var sampleBuffer: CMSampleBuffer?
            let status = CMSampleBufferCreateReadyWithImageBuffer(
                allocator: kCFAllocatorDefault,
                imageBuffer: frame,
                formatDescription: formatDescription,
                sampleTiming: &timing,
                sampleBufferOut: &sampleBuffer
            )
            guard status == noErr, let sampleBuffer else {
                throw CaptureError.captureFailed("fixture video sample을 만들 수 없습니다.")
            }
            guard input.append(sampleBuffer) else {
                throw writer.error ?? CaptureError.captureFailed("fixture video sample을 기록할 수 없습니다.")
            }
        }
        input.markAsFinished()
        let semaphore = DispatchSemaphore(value: 0)
        writer.finishWriting { semaphore.signal() }
        guard semaphore.wait(timeout: .now() + 10) == .success,
              writer.status == .completed else {
            throw writer.error ?? CaptureError.captureFailed("fixture video를 종료할 수 없습니다.")
        }
    }

    private func makeDualCaptureWriterFixture(
        rootURL: URL,
        pixelBuffer: CVPixelBuffer,
        frontRotation: Double,
        backRotation: Double
    ) async throws -> DualCaptureSyncManifest {
        let coordinator = DualCaptureRecordingCoordinator(
            frontURL: rootURL.appendingPathComponent("front.mov"),
            backURL: rootURL.appendingPathComponent("back.mov"),
            audioRoutes: [],
            frontAudioRouteID: nil,
            backAudioRouteID: nil,
            stemURLs: [:],
            videoCodec: .h264,
            hdrEnabled: false,
            frontFrameRate: 30,
            backFrameRate: 30,
            videoRotationAngle: CGFloat(frontRotation),
            frontVideoRotationAngle: CGFloat(frontRotation),
            backVideoRotationAngle: CGFloat(backRotation)
        )
        let formatDescription = try XCTUnwrap(makeFormatDescription(for: pixelBuffer))
        for index in 0..<3 {
            var timing = CMSampleTimingInfo(
                duration: CMTime(value: 1, timescale: 30),
                presentationTimeStamp: CMTime(value: Int64(index), timescale: 30),
                decodeTimeStamp: .invalid
            )
            var sampleBuffer: CMSampleBuffer?
            let status = CMSampleBufferCreateReadyWithImageBuffer(
                allocator: kCFAllocatorDefault,
                imageBuffer: pixelBuffer,
                formatDescription: formatDescription,
                sampleTiming: &timing,
                sampleBufferOut: &sampleBuffer
            )
            guard status == noErr, let sampleBuffer else {
                throw CaptureError.captureFailed("MCROT913A1 fixture sample을 만들 수 없습니다.")
            }
            coordinator.appendVideo(sampleBuffer, side: .front)
            coordinator.appendVideo(sampleBuffer, side: .back)
        }
        return try await coordinator.finish().syncManifest
    }

    private func makeAsymmetricNativeFixture() throws -> CVPixelBuffer {
        let width = 192
        let height = 108
        let buffer = try makePixelBuffer(width: width, height: height)
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let baseAddress = CVPixelBufferGetBaseAddress(buffer) else { return buffer }
        let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
        for y in 0..<height {
            let row = baseAddress.advanced(by: y * rowBytes).assumingMemoryBound(to: UInt8.self)
            for x in 0..<width {
                let pixel = row.advanced(by: x * 4)
                pixel[0] = 92
                pixel[1] = 92
                pixel[2] = 92
                pixel[3] = 255
            }
        }
        for y in 8..<28 {
            let row = baseAddress.advanced(by: y * rowBytes).assumingMemoryBound(to: UInt8.self)
            for x in 74..<94 {
                let pixel = row.advanced(by: x * 4)
                pixel[0] = 240
                pixel[1] = 24
                pixel[2] = 24
                pixel[3] = 255
            }
        }
        return buffer
    }

    private func orientationTransform(degrees: Double, width: Int, height: Int) -> CGAffineTransform {
        let normalized = ((Int(degrees.rounded()) % 360) + 360) % 360
        switch normalized {
        case 90:
            return CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: CGFloat(height), ty: 0)
        case 180:
            return CGAffineTransform(
                a: -1,
                b: 0,
                c: 0,
                d: -1,
                tx: CGFloat(width),
                ty: CGFloat(height)
            )
        case 270:
            return CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: CGFloat(width))
        default:
            return .identity
        }
    }

    private struct DisplayedMarkerSignature {
        let centroid: CGPoint
        let color: [UInt8]
        let width: Int
        let height: Int
    }

    private enum MarkerQuadrant: Equatable {
        case topLeft
        case topRight
        case bottomLeft
        case bottomRight
    }

    private func displayedMarkerSignature(at url: URL) throws -> DisplayedMarkerSignature {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let image = try generator.copyCGImage(at: .zero, actualTime: nil)
        let width = image.width
        let height = image.height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let colorSpace = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        CIContext(options: [.cacheIntermediates: false]).render(
            CIImage(cgImage: image),
            toBitmap: &bytes,
            rowBytes: width * 4,
            bounds: CGRect(x: 0, y: 0, width: width, height: height),
            format: .RGBA8,
            colorSpace: colorSpace
        )

        var sumX = 0.0
        var sumY = 0.0
        var sumR = 0
        var sumG = 0
        var sumB = 0
        var count = 0
        for y in 0..<height {
            for x in 0..<width {
                let offset = (y * width + x) * 4
                let red = bytes[offset]
                let green = bytes[offset + 1]
                let blue = bytes[offset + 2]
                let maximum = max(red, max(green, blue))
                let minimum = min(red, min(green, blue))
                guard maximum > 130, Int(maximum) - Int(minimum) > 50 else { continue }
                sumX += Double(x)
                sumY += Double(y)
                sumR += Int(red)
                sumG += Int(green)
                sumB += Int(blue)
                count += 1
            }
        }
        guard count > 0 else {
            throw CaptureError.captureFailed("MCROT913A1 decoded marker를 찾을 수 없습니다.")
        }
        return DisplayedMarkerSignature(
            centroid: CGPoint(x: sumX / Double(count), y: sumY / Double(count)),
            color: [
                UInt8(sumR / count),
                UInt8(sumG / count),
                UInt8(sumB / count)
            ],
            width: width,
            height: height
        )
    }

    private func markerQuadrant(_ marker: DisplayedMarkerSignature) -> MarkerQuadrant {
        let isLeft = marker.centroid.x < CGFloat(marker.width) / 2
        let isTop = marker.centroid.y < CGFloat(marker.height) / 2
        switch (isLeft, isTop) {
        case (true, true): return .topLeft
        case (false, true): return .topRight
        case (true, false): return .bottomLeft
        case (false, false): return .bottomRight
        }
    }

    private func markerColorDistance(
        _ lhs: DisplayedMarkerSignature,
        _ rhs: DisplayedMarkerSignature
    ) -> Int {
        zip(lhs.color, rhs.color).reduce(0) {
            $0 + abs(Int($1.0) - Int($1.1))
        }
    }

    private func firstVideoPixel(at url: URL) async throws -> [UInt8] {
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let track = try XCTUnwrap(tracks.first)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(
            track: track,
            outputSettings: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
            ]
        )
        reader.add(output)
        XCTAssertTrue(reader.startReading())
        let sample = try XCTUnwrap(output.copyNextSampleBuffer())
        let buffer = try XCTUnwrap(CMSampleBufferGetImageBuffer(sample))
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let baseAddress = try XCTUnwrap(CVPixelBufferGetBaseAddress(buffer))
            .assumingMemoryBound(to: UInt8.self)
        let pixel = baseAddress.advanced(by: 8 * CVPixelBufferGetBytesPerRow(buffer) + 8 * 4)
        return [pixel[0], pixel[1], pixel[2], pixel[3]]
    }

    private func makeTimelineVideo(
        at url: URL,
        width: Int,
        height: Int,
        transform: CGAffineTransform,
        frameCount: Int
    ) throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(
            mediaType: .video,
            outputSettings: [
                AVVideoCodecKey: AVVideoCodecType.h264,
                AVVideoWidthKey: width,
                AVVideoHeightKey: height,
                AVVideoCompressionPropertiesKey: [
                    AVVideoAverageBitRateKey: 500_000,
                    AVVideoExpectedSourceFrameRateKey: 30
                ]
            ]
        )
        input.transform = transform
        input.expectsMediaDataInRealTime = false
        guard writer.canAdd(input) else {
            throw CaptureError.captureFailed("timeline fixture video input을 추가할 수 없습니다.")
        }
        writer.add(input)
        guard writer.startWriting() else {
            throw writer.error ?? CaptureError.captureFailed("timeline fixture writer를 시작할 수 없습니다.")
        }
        writer.startSession(atSourceTime: .zero)
        for index in 0..<frameCount {
            let frame = try makeOrientationFrame(width: width, height: height, index: index)
            guard let formatDescription = makeFormatDescription(for: frame) else {
                throw CaptureError.captureFailed("timeline fixture video format을 만들 수 없습니다.")
            }
            while !input.isReadyForMoreMediaData {
                RunLoop.current.run(until: Date().addingTimeInterval(0.01))
            }
            var timing = CMSampleTimingInfo(
                duration: CMTime(value: 1, timescale: 30),
                presentationTimeStamp: CMTime(value: CMTimeValue(index), timescale: 30),
                decodeTimeStamp: .invalid
            )
            var sampleBuffer: CMSampleBuffer?
            let status = CMSampleBufferCreateReadyWithImageBuffer(
                allocator: kCFAllocatorDefault,
                imageBuffer: frame,
                formatDescription: formatDescription,
                sampleTiming: &timing,
                sampleBufferOut: &sampleBuffer
            )
            guard status == noErr, let sampleBuffer, input.append(sampleBuffer) else {
                throw writer.error ?? CaptureError.captureFailed("timeline fixture video frame을 기록할 수 없습니다.")
            }
        }
        input.markAsFinished()
        let semaphore = DispatchSemaphore(value: 0)
        writer.finishWriting { semaphore.signal() }
        guard semaphore.wait(timeout: .now() + 10) == .success,
              writer.status == .completed else {
            throw writer.error ?? CaptureError.captureFailed("timeline fixture video를 종료할 수 없습니다.")
        }
    }

    private func makeOrientationFrame(width: Int, height: Int, index: Int) throws -> CVPixelBuffer {
        let buffer = try makePixelBuffer(width: width, height: height)
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let baseAddress = CVPixelBufferGetBaseAddress(buffer) else { return buffer }
        let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
        let gray = UInt8(min(180, 96 + index * 12))
        for y in 0..<height {
            let row = baseAddress.advanced(by: y * rowBytes).assumingMemoryBound(to: UInt8.self)
            for x in 0..<width {
                let pixel = row.advanced(by: x * 4)
                pixel[0] = gray
                pixel[1] = gray
                pixel[2] = gray
                pixel[3] = 255
            }
        }
        for y in 8..<min(height, 48) {
            let row = baseAddress.advanced(by: y * rowBytes).assumingMemoryBound(to: UInt8.self)
            for x in 8..<min(width, 48) {
                let pixel = row.advanced(by: x * 4)
                pixel[0] = 32
                pixel[1] = 32
                pixel[2] = 230
            }
        }
        return buffer
    }

    private func makeFormatDescription(for pixelBuffer: CVPixelBuffer) -> CMFormatDescription? {
        var formatDescription: CMFormatDescription?
        let status = CMVideoFormatDescriptionCreateForImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: pixelBuffer,
            formatDescriptionOut: &formatDescription
        )
        return status == noErr ? formatDescription : nil
    }

    private func assertIdentityVideo(
        at url: URL,
        expectedWidth: Int,
        expectedHeight: Int
    ) async throws {
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let track = try XCTUnwrap(tracks.first)
        let size = try await track.load(.naturalSize)
        let transform = try await track.load(.preferredTransform)
        XCTAssertEqual(Int(size.width.rounded()), expectedWidth)
        XCTAssertEqual(Int(size.height.rounded()), expectedHeight)
        XCTAssertEqual(transform.a, 1, accuracy: 0.001)
        XCTAssertEqual(transform.b, 0, accuracy: 0.001)
        XCTAssertEqual(transform.c, 0, accuracy: 0.001)
        XCTAssertEqual(transform.d, 1, accuracy: 0.001)
        XCTAssertEqual(transform.tx, 0, accuracy: 0.001)
        XCTAssertEqual(transform.ty, 0, accuracy: 0.001)
    }

    private func lumaInFirstFrame(at url: URL, x: Int, y: Int) async throws -> UInt8 {
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let track = try XCTUnwrap(tracks.first)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(
            track: track,
            outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        )
        reader.add(output)
        XCTAssertTrue(reader.startReading())
        let sample = try XCTUnwrap(output.copyNextSampleBuffer())
        let buffer = try XCTUnwrap(CMSampleBufferGetImageBuffer(sample))
        return try luma(at: buffer, x: x, y: y)
    }

    private func makePatternedPixelBuffer(width: Int, height: Int) throws -> CVPixelBuffer {
        let buffer = try makePixelBuffer(width: width, height: height)
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let baseAddress = CVPixelBufferGetBaseAddress(buffer) else { return buffer }
        let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
        for y in 0..<height {
            let row = baseAddress.advanced(by: y * rowBytes).assumingMemoryBound(to: UInt8.self)
            for x in 0..<width {
                let value = UInt8((x * 13 + y * 29 + ((x / 8 + y / 8) % 2) * 97) % 256)
                row[x * 4] = value
                row[x * 4 + 1] = UInt8(255 - Int(value))
                row[x * 4 + 2] = value
                row[x * 4 + 3] = 255
            }
        }
        return buffer
    }

    private func pixelData(from buffer: CVPixelBuffer) throws -> Data {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let baseAddress = try XCTUnwrap(CVPixelBufferGetBaseAddress(buffer))
        return Data(bytes: baseAddress, count: CVPixelBufferGetDataSize(buffer))
    }

    private func luma(at buffer: CVPixelBuffer, x: Int, y: Int) throws -> UInt8 {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let width = CVPixelBufferGetWidth(buffer)
        let height = CVPixelBufferGetHeight(buffer)
        guard (0..<width).contains(x), (0..<height).contains(y),
              let baseAddress = CVPixelBufferGetBaseAddress(buffer) else {
            throw CaptureError.captureFailed("fixture pixel 좌표를 읽을 수 없습니다.")
        }
        let pixel = baseAddress
            .advanced(by: y * CVPixelBufferGetBytesPerRow(buffer))
            .assumingMemoryBound(to: UInt8.self)
            .advanced(by: x * 4)
        return UInt8((Int(pixel[0]) + Int(pixel[1]) + Int(pixel[2])) / 3)
    }

    private func makePlainJPEG() throws -> Data {
        let image = CIImage(color: CIColor(red: 0.2, green: 0.4, blue: 0.8))
            .cropped(to: CGRect(x: 0, y: 0, width: 8, height: 6))
        return try XCTUnwrap(
            CIContext(options: [.cacheIntermediates: false]).jpegRepresentation(
                of: image,
                colorSpace: CGColorSpaceCreateDeviceRGB(),
                options: [:]
            )
        )
    }

    private func pixel(from image: CIImage) throws -> [UInt8] {
        try pixel(from: image, at: .zero)
    }

    private static let pixelContext = CIContext(options: [.cacheIntermediates: false])

    private func pixel(from image: CIImage, at point: CGPoint) throws -> [UInt8] {
        let colorSpace = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        var bytes = [UInt8](repeating: 0, count: 4)
        Self.pixelContext.render(
            image,
            toBitmap: &bytes,
            rowBytes: 4,
            bounds: CGRect(x: point.x, y: point.y, width: 1, height: 1),
            format: .RGBA8,
            colorSpace: colorSpace
        )
        return bytes
    }

    func testCAMFIX9140AudioCompanionRendersWrappedFilenamesAndDescription() async throws {
        let rootURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("ShotGuideCAMFIX9140-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: rootURL) }

        let displayLines = [
            "Back Camera 2026-09-13 \(String(repeating: "actual-capture-segment ", count: 12))take.mov",
            "Front Camera 2026-09-13 \(String(repeating: "actual-capture-segment ", count: 12))Cafe\u{301}-take.mov",
            "Front Microphone / 이 녹음은 합성으로 생성되었습니다."
        ]

        for (index, gray) in [CGFloat(0), CGFloat(1)].enumerated() {
            let wavURL = rootURL.appendingPathComponent("microphone-\(index).wav")
            try makeWAV(at: wavURL, duration: 0.2)
            let renderedURL: URL
            if gray == 0 {
                let result = try await AudioCompanionMovieProcessor().process(
                    wavURL: wavURL,
                    displayLines: displayLines,
                    metadataSnapshot: nil
                )
                renderedURL = result.movieURL
            } else {
                renderedURL = try await AudioCompanionMovieProcessor().processFinalMix(
                    sources: [
                        DualCaptureAudioOutputSource(
                            routeID: "front",
                            role: .frontCamera,
                            sourceURL: wavURL
                        )
                    ],
                    outputURL: rootURL.appendingPathComponent("final-mix-white-\(index).mov"),
                    displayLines: displayLines
                )
            }
            let asset = AVURLAsset(url: renderedURL)
            let videoTracks = try await asset.loadTracks(withMediaType: .video)
            let videoTrack = try XCTUnwrap(videoTracks.first)
            let reader = try AVAssetReader(asset: asset)
            let output = AVAssetReaderTrackOutput(
                track: videoTrack,
                outputSettings: [
                    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
                ]
            )
            reader.add(output)
            XCTAssertTrue(reader.startReading())
            let sample = try XCTUnwrap(output.copyNextSampleBuffer())
            let pixelBuffer = try XCTUnwrap(CMSampleBufferGetImageBuffer(sample))
            XCTAssertEqual(CVPixelBufferGetWidth(pixelBuffer), 1_280)
            XCTAssertEqual(CVPixelBufferGetHeight(pixelBuffer), 720)

            CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
            let base = try XCTUnwrap(CVPixelBufferGetBaseAddress(pixelBuffer))
                .assumingMemoryBound(to: UInt8.self)
            let rowBytes = CVPixelBufferGetBytesPerRow(pixelBuffer)
            let corner = base.advanced(by: 16 * rowBytes + 16 * 4)
            if gray == 0 {
                XCTAssertLessThan(corner[0], 8)
                XCTAssertLessThan(corner[1], 8)
                XCTAssertLessThan(corner[2], 8)
            } else {
                XCTAssertGreaterThan(corner[0], 240)
                XCTAssertGreaterThan(corner[1], 240)
                XCTAssertGreaterThan(corner[2], 240)
            }

            var inkBandCount = 0
            var inInkBand = false
            for y in 80..<640 {
                var inkPixelCount = 0
                for x in stride(from: 80, to: 1_200, by: 4) {
                    let pixel = base.advanced(by: y * rowBytes + x * 4)
                    let luma = (Int(pixel[0]) + Int(pixel[1]) + Int(pixel[2])) / 3
                    if gray == 0 ? luma > 160 : luma < 160 {
                        inkPixelCount += 1
                    }
                }
                let hasInk = inkPixelCount >= 2
                if hasInk && !inInkBand {
                    inkBandCount += 1
                }
                inInkBand = hasInk
            }
            CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly)

            XCTAssertGreaterThanOrEqual(
                inkBandCount,
                5,
                "두 롱 파일명이 줄바꿈되고 설명 문구까지 렌더되어야 합니다. gray=\(gray)"
            )
        }
    }

}


extension CameraProcessingTests {
    /// SHUSIL1006: compare configured outputs and actual native shutters. This
    /// does not claim audible silence or put uneffected portrait fixtures in Photos.
    func testSHUSIL1006ConfiguredPhotoAndPortraitNativeShutterReadback() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SHOTGUIDE_TEST_NATIVE_SHUTTER_READBACK"] == "1")
        try XCTSkipIf(ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] != nil)
        try XCTSkipUnless(AVCaptureDevice.authorizationStatus(for: .video) == .authorized)
        let device = try XCTUnwrap(
            AVCaptureDevice.default(.builtInTrueDepthCamera, for: .video, position: .front)
                ?? AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front))
        let maximum = try XCTUnwrap(device.formats.flatMap(\.supportedMaxPhotoDimensions).max {
            Int64($0.width) * Int64($0.height) < Int64($1.width) * Int64($1.height)
        })
        let service = CameraCaptureService()
        var settings = ShotGuideCaptureSettings.default
        settings.position = .front
        settings.lensID = device.uniqueID
        settings.photoCodec = .heif
        settings.photoResolution = CapturePhotoResolution(width: Int(maximum.width), height: Int(maximum.height))
        settings.aspectRatio = .fourByThree
        settings.flashMode = .off
        settings.zoomFactor = 1
        settings.horizonLockMode = .off
        settings.softwareApertureEnabled = false
        settings.livePhotoEnabled = false
        settings.timerDuration = 0
        settings.saveToPhotos = false
        var rows: [[String: Any]] = []
        do {
            for (mode, lighting) in [(CameraContracts.CameraMode.photo, CameraMediaProcessing.PortraitLightingEffect.natural),
                                     (.portrait, .natural), (.portrait, .highKeyMono)] {
                settings.mode = mode
                settings.portraitLightingEffect = lighting
                if rows.isEmpty { _ = try await service.start(settings: settings) }
                else { _ = try await service.reconfigure(settings: settings) }
                let output = try XCTUnwrap(service.previewSessionIdentity.outputs.compactMap { $0 as? AVCapturePhotoOutput }.first)
                let supported = output.isShutterSoundSuppressionSupported
                let width = Int(output.maxPhotoDimensions.width)
                let height = Int(output.maxPhotoDimensions.height)
                try await Task.sleep(for: .milliseconds(500))
                let result = try await service.capturePhoto(settings: settings, defersPortraitEffects: true)
                let source = try phfastDecodedPhoto(try XCTUnwrap(result.photoPayload?.imageData))
                XCTAssertEqual(result.metadata["photoShutterSoundSupported"], String(supported))
                XCTAssertEqual(result.metadata["photoShutterSoundEnabled"], String(supported))
                XCTAssertEqual(result.metadata["photoNativeRequestedWidth"], String(width))
                XCTAssertEqual(result.metadata["photoNativeRequestedHeight"], String(height))
                XCTAssertEqual(result.metadata["photoNativeQualityPrioritization"], "3")
                XCTAssertEqual(result.metadata["photoLivePhotoRequested"], "false")
                XCTAssertEqual(result.metadata["photoLivePhotoActive"], "false")
                XCTAssertEqual(source["uti"] as? String, "public.heic")
                XCTAssertFalse(result.savedToPhotos)
                rows.append(["mode": mode.rawValue, "lighting": lighting.rawValue,
                    "source": source, "native_request": result.metadata,
                    "configured_output_supported": supported, "session_running": service.previewSessionIdentity.isRunning])
            }
            await service.reset()
        } catch {
            await service.reset()
            throw error
        }
        let koreanPath = try XCTUnwrap(Bundle.main.path(forResource: "ko", ofType: "lproj"))
        let koreanBundle = try XCTUnwrap(Bundle(path: koreanPath))
        let title = koreanBundle.localizedString(forKey: "Portrait · effects ready", value: nil, table: nil)
        XCTAssertEqual(title, "Portrait · effects ready")
        let evidence = XCTAttachment(data: try JSONSerialization.data(withJSONObject: [
            "request_id": "SHUSIL1006", "photos_created": 0, "audible_silence_measured": false,
            "portrait_effect_rendering_bypassed_for_native_shutter_probe": true,
            "korean_resource_portrait_ready": title, "rows": rows], options: [.prettyPrinted]),
            uniformTypeIdentifier: "public.json")
        evidence.name = "SHUSIL1006-configured-native-shutter-readback"
        evidence.lifetime = .keepAlways
        add(evidence)
    }

    func testPHFAST1006PhotoBatchFailureRetainsOriginalAndCheckpointReplayDoesNotDuplicate() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SHOTGUIDE_TEST_PHOTO_BATCH_RECOVERY"] == "1")
        let data = NSMutableData()
        let context = try XCTUnwrap(CGContext(data: nil, width: 64, height: 48, bitsPerComponent: 8,
            bytesPerRow: 64 * 4, space: try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(CGColor(red: 0.2, green: 0.6, blue: 0.8, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 64, height: 48))
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, "public.heic" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        let readback = try await CameraCaptureService().photoPairRecoveryAcceptance(original: data as Data)
        XCTAssertEqual(readback["batch_rejected"], "true")
        XCTAssertEqual(readback["durable_files_after_failure"], "true")
        XCTAssertEqual(readback["checkpoint_replay_same_identifiers"], "true")
        XCTAssertEqual(readback["concurrent_replay_same_identifiers"], "true")
        XCTAssertNotEqual(readback["original_identifier"], readback["processed_identifier"])
        let attachment = XCTAttachment(data: try JSONSerialization.data(withJSONObject: readback, options: [.prettyPrinted]),
            uniformTypeIdentifier: "public.json")
        attachment.name = "PHFAST1006-pair-failure-replay-readback"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// Explicit physical maximum-quality acceptance. Keeps the new assets and
    /// original resources; no preference writes or historical queue processing.
    func testPHFAST1006MaximumPhotoCaptureAndExactPhotosReadback() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SHOTGUIDE_TEST_MAX_PHOTO_SAVE"] == "1")
        try XCTSkipIf(ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] != nil)
        guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized,
              [.authorized, .limited].contains(PHPhotoLibrary.authorizationStatus(for: .readWrite)) else {
            throw XCTSkip("Existing physical camera and Photos permissions are required")
        }
        let device = try XCTUnwrap(AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back))
        let maximum = try XCTUnwrap(device.formats.flatMap(\.supportedMaxPhotoDimensions).max {
            Int64($0.width) * Int64($0.height) < Int64($1.width) * Int64($1.height)
        })
        let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PHFAST1006/" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let service = CameraCaptureService()
        var rows: [[String: Any]] = []
        var ownedIDs = Set<String>()
        var settings = ShotGuideCaptureSettings.default
        settings.mode = .photo
        settings.position = .back
        settings.lensID = device.uniqueID
        settings.photoResolution = CapturePhotoResolution(width: Int(maximum.width), height: Int(maximum.height))
        settings.photoCodec = .heif
        settings.autoMacroEnabled = false
        settings.zoomFactor = 1
        settings.flashMode = .off
        settings.aspectRatio = .fourByThree
        settings.horizonLockMode = .off
        settings.softwareApertureEnabled = false
        settings.livePhotoEnabled = false
        settings.hdrEnabled = false
        settings.timerDuration = 0
        settings.saveToPhotos = true
        settings.outputStoragePolicy = .originalAndProcessed
        let location = CaptureLocationSnapshot(latitude: 37.5665, longitude: 126.9780, altitude: 35,
            horizontalAccuracy: 5, verticalAccuracy: 4, timestamp: Date())
        do {
            let capability = try await service.start(settings: settings)
            XCTAssertEqual(capability.activeVideoDeviceID, device.uniqueID)
            let output = try XCTUnwrap(service.previewSessionIdentity.outputs.compactMap { $0 as? AVCapturePhotoOutput }.first)
            XCTAssertEqual(output.maxPhotoDimensions.width, maximum.width)
            XCTAssertEqual(output.maxPhotoDimensions.height, maximum.height)
            XCTAssertEqual(output.maxPhotoQualityPrioritization, .quality)
            // Compare steady-state maximum-raster saves. A separate cold-start
            // observation is retained when AVFoundation returns a smaller image
            // (maxPhotoDimensions is an upper bound, not a delivery guarantee).
            try await Task.sleep(for: .seconds(1))
            for index in 0..<5 {
                settings.aspectRatio = index < 3 ? .fourByThree : .sixteenByNine
                if index == 3 { _ = try await service.reconfigure(settings: settings) }
                let snapshot = CaptureMetadataSnapshot.current(location: location,
                    mediaFields: ["request_id": "PHFAST1006", "iteration": String(index), "mode": "photo"])
                let started = ProcessInfo.processInfo.systemUptime
                let result = try await service.capturePhoto(settings: settings, metadataSnapshot: snapshot)
                let elapsed = ProcessInfo.processInfo.systemUptime - started
                XCTAssertTrue(result.savedToPhotos)
                let data = try XCTUnwrap(result.data)
                let native = try XCTUnwrap(result.photoPayload?.imageData)
                let identifiers = [result.metadata["nativeOriginalPhotoLibraryIdentifier"],
                                   result.metadata["photoLibraryIdentifier"]].compactMap { $0 }
                XCTAssertEqual(identifiers.count, index < 3 ? 1 : 2)
                XCTAssertTrue(ownedIDs.isDisjoint(with: identifiers))
                ownedIDs.formUnion(identifiers)
                let nativeInfo = try phfastDecodedPhoto(native)
                let finalInfo = try phfastDecodedPhoto(data)
                if index < 3, nativeInfo["pixel_sha256"] as? String != finalInfo["pixel_sha256"] as? String {
                    try native.write(to: directory.appendingPathComponent("native-mismatch-\(index).heic"), options: .atomic)
                }
                XCTAssertEqual(nativeInfo["width"] as? Int, Int(maximum.width))
                XCTAssertEqual(nativeInfo["height"] as? Int, Int(maximum.height))
                XCTAssertEqual(finalInfo["uti"] as? String, "public.heic")
                XCTAssertEqual(finalInfo["orientation"] as? Int, nativeInfo["orientation"] as? Int)
                if index >= 3 {
                    let crop = VideoFramingGeometry.photoAspectCropRect(
                        source: CGSize(width: Int(maximum.width), height: Int(maximum.height)), ratio: 16 / 9
                    )
                    XCTAssertEqual(finalInfo["width"] as? Int, Int(crop.width))
                    XCTAssertEqual(finalInfo["height"] as? Int, Int(crop.height))
                }
                if index < 3, ProcessInfo.processInfo.environment["SHOTGUIDE_TEST_PHOTO_LOSSLESS_EXPECTED"] == "1" {
                    XCTAssertEqual(nativeInfo["pixel_sha256"] as? String, finalInfo["pixel_sha256"] as? String)
                    XCTAssertEqual(nativeInfo["color_space"] as? String, finalInfo["color_space"] as? String)
                    XCTAssertEqual(nativeInfo["bits_per_component"] as? Int, finalInfo["bits_per_component"] as? Int)
                    XCTAssertEqual(nativeInfo["orientation"] as? Int, finalInfo["orientation"] as? Int)
                }
                var saved: [[String: Any]] = []
                for (assetIndex, identifier) in identifiers.enumerated() {
                    let asset = try XCTUnwrap(PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil).firstObject)
                    XCTAssertEqual(try XCTUnwrap(asset.location).coordinate.latitude, location.latitude, accuracy: 0.000001)
                    XCTAssertEqual(try XCTUnwrap(asset.creationDate).timeIntervalSince1970,
                                   snapshot.capturedAt.timeIntervalSince1970, accuracy: 1)
                    let resource = try XCTUnwrap(PHAssetResource.assetResources(for: asset).first { $0.type == .photo })
                    let url = directory.appendingPathComponent("photo-\(index)-asset-\(assetIndex).heic")
                    let options = PHAssetResourceRequestOptions()
                    options.isNetworkAccessAllowed = false
                    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                        PHAssetResourceManager.default().writeData(for: resource, toFile: url, options: options) { error in
                            if let error { continuation.resume(throwing: error) }
                            else { continuation.resume() }
                        }
                    }
                    let savedData = try Data(contentsOf: url, options: .mappedIfSafe)
                    var info = try phfastDecodedPhoto(savedData)
                    try phfastAssertEmbeddedMetadata(savedData, snapshot: snapshot)
                    if identifier == result.metadata["photoLibraryIdentifier"] {
                        XCTAssertEqual(SHA256.hash(data: savedData), SHA256.hash(data: data),
                                       "Photos must retain the exact final encoded resource")
                    } else if ProcessInfo.processInfo.environment["SHOTGUIDE_TEST_PHOTO_LOSSLESS_EXPECTED"] == "1" {
                        XCTAssertEqual(info["pixel_sha256"] as? String, nativeInfo["pixel_sha256"] as? String)
                        XCTAssertEqual(info["width"] as? Int, Int(maximum.width))
                        XCTAssertEqual(info["height"] as? Int, Int(maximum.height))
                    }
                    info["identifier"] = identifier
                    info["file"] = url.lastPathComponent
                    saved.append(info)
                }
                let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
                let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
                let tiff = try XCTUnwrap(properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any])
                let exif = try XCTUnwrap(properties[kCGImagePropertyExifDictionary] as? [CFString: Any])
                let gps = try XCTUnwrap(properties[kCGImagePropertyGPSDictionary] as? [CFString: Any])
                XCTAssertEqual(tiff[kCGImagePropertyTIFFMake] as? String, "Apple")
                XCTAssertEqual(tiff[kCGImagePropertyTIFFModel] as? String, snapshot.hardwareModel)
                XCTAssertTrue((exif[kCGImagePropertyExifUserComment] as? String ?? "").contains("request_id=PHFAST1006"))
                XCTAssertEqual(try XCTUnwrap(gps[kCGImagePropertyGPSLatitude] as? Double), location.latitude, accuracy: 0.000001)
                XCTAssertEqual(try XCTUnwrap(gps[kCGImagePropertyGPSLongitude] as? Double), location.longitude, accuracy: 0.000001)
                let row: [String: Any] = ["iteration": index, "aspect": settings.aspectRatio.rawValue,
                    "shutter_to_all_photos_seconds": elapsed, "native": nativeInfo, "final": finalInfo,
                    "lossless_equality_required": ProcessInfo.processInfo.environment["SHOTGUIDE_TEST_PHOTO_LOSSLESS_EXPECTED"] == "1",
                    "saved": saved, "pipeline_metadata": result.metadata, "environment": CameraPerformanceProbe.environment()]
                rows.append(row)
                try JSONSerialization.data(withJSONObject: rows, options: [.prettyPrinted, .sortedKeys])
                    .write(to: directory.appendingPathComponent("measurements.json"), options: .atomic)
            }
            await service.reset()
        } catch {
            await service.reset()
            try? CameraPerformanceProbe.shared.exportProcessDiagnostics(to: directory)
            throw error
        }
        try CameraPerformanceProbe.shared.exportProcessDiagnostics(to: directory)
        let evidence = XCTAttachment(data: try JSONSerialization.data(withJSONObject: ["request_id": "PHFAST1006",
            "directory": directory.path, "measurements": rows, "identifiers": ownedIDs.sorted(),
            "settings_persistence": false, "photos_deleted": false], options: [.prettyPrinted, .sortedKeys]),
            uniformTypeIdentifier: "public.json")
        evidence.name = "PHFAST1006-maximum-photos-readback"
        evidence.lifetime = .keepAlways
        add(evidence)
    }

    private func phfastDecodedPhoto(_ data: Data) throws -> [String: Any] {
        try autoreleasepool {
            let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
            let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
            let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0,
                [kCGImageSourceShouldCacheImmediately: true] as CFDictionary))
            let pixels = try XCTUnwrap(image.dataProvider?.data)
            return ["width": image.width, "height": image.height, "bits_per_component": image.bitsPerComponent,
                "color_space": image.colorSpace?.name as String? ?? "none",
                "orientation": properties[kCGImagePropertyOrientation] as? Int ?? 1,
                "uti": CGImageSourceGetType(source) as String? ?? "none", "bytes": data.count,
                "pixel_sha256": SHA256.hash(data: pixels as Data).map { String(format: "%02x", $0) }.joined(),
                "encoded_sha256": SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined(),
                "full_decode": true]
        }
    }

    private func phfastAssertEmbeddedMetadata(_ data: Data, snapshot: ShotGuide.CaptureMetadataSnapshot) throws {
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        let tiff = try XCTUnwrap(properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any])
        let exif = try XCTUnwrap(properties[kCGImagePropertyExifDictionary] as? [CFString: Any])
        let gps = try XCTUnwrap(properties[kCGImagePropertyGPSDictionary] as? [CFString: Any])
        let location = try XCTUnwrap(snapshot.location)
        XCTAssertEqual(tiff[kCGImagePropertyTIFFModel] as? String, snapshot.hardwareModel)
        XCTAssertTrue((exif[kCGImagePropertyExifUserComment] as? String ?? "").contains("request_id=PHFAST1006"))
        XCTAssertEqual(exif[kCGImagePropertyExifDateTimeOriginal] as? String, tiff[kCGImagePropertyTIFFDateTime] as? String)
        XCTAssertEqual(try XCTUnwrap(gps[kCGImagePropertyGPSLatitude] as? Double), location.latitude, accuracy: 0.000001)
        XCTAssertEqual(try XCTUnwrap(gps[kCGImagePropertyGPSLongitude] as? Double), location.longitude, accuracy: 0.000001)
        XCTAssertEqual(gps[kCGImagePropertyGPSLatitudeRef] as? String, "N")
        XCTAssertEqual(gps[kCGImagePropertyGPSLongitudeRef] as? String, "E")
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy:MM:dd"
        XCTAssertEqual(gps[kCGImagePropertyGPSDateStamp] as? String, formatter.string(from: location.timestamp))
        formatter.dateFormat = "HH:mm:ss"
        XCTAssertTrue((gps[kCGImagePropertyGPSTimeStamp] as? String ?? "").hasPrefix(formatter.string(from: location.timestamp)))
    }
}

// ACTLAT1006: opt-in physical-camera timing, independent of Photos and user settings.
extension CameraProcessingTests {
    func testSTBAUT1011UnifiedAutoLatencyAndRecordingPreservation() async throws {
        guard ProcessInfo.processInfo.arguments.contains("-ShotGuideUITestPerformanceStabilization"),
              ProcessInfo.processInfo.arguments.contains("-ShotGuideUITestNoPreferencePersistence"),
              AVCaptureDevice.authorizationStatus(for: .video) == .authorized else {
            throw XCTSkip("Explicit physical-camera latency probe and existing permission required")
        }
        let service = CameraCaptureService()
        let driver = CameraSensorDriver(bufferLimit: 2, diagnosticLabel: "STBAUT1011")
        let generation = CaptureGeneration(rawValue: 1006)
        var rows: [[String: String]] = []
        await service.advanceVideoFrameSinkGeneration(to: generation)
        await service.setVideoFrameSink(driver, generation: generation,
            queue: DispatchQueue(label: "STBAUT1011.frames", qos: .userInteractive))
        do {
            var started = false
            for (mode, enhanced) in [(CameraMode.video, false), (.creator, false)] {
                var settings = ShotGuideCaptureSettings.default
                settings.mode = mode
                settings.creatorSingleSensor = mode == .creator
                settings.position = .back
                settings.lensID = nil
                settings.videoResolution = CaptureVideoResolution(width: 3840, height: 2160)
                settings.frameRate = 30
                settings.aspectRatio = .sixteenByNine
                settings.videoCaptureFraming = .landscape
                settings.videoCodec = .hevc
                settings.hdrEnabled = false
                settings.includeAudio = enhanced
                settings.horizonLockMode = .off
                settings.videoStabilizationChoice = .auto
                settings.saveToPhotos = false
                await service.setVideoRotationAngle(0, physicalOrientation: .landscapeRight,
                    usesHorizonLevelRotation: false)
                let capability = started ? try await service.reconfigure(settings: settings)
                    : try await service.start(settings: settings)
                started = true
                _ = capability
                try await Task.sleep(for: .seconds(1))
                let initialReadback = await service.stabilizationProbeReadback()
                let captureMode = try XCTUnwrap(initialReadback[enhanced ? "data_active" : "movie_active"])
                XCTAssertTrue(["1", "6"].contains(captureMode), "Auto must resolve to supported low-latency EIS")
                var baselineMedian: Double?
                for captureMatched in [true, false] {
                    await service.setPreviewStabilizationForLatencyProbe(captureMatched: captureMatched)
                    try await Task.sleep(for: .seconds(2))
                    let before = driver.frameProgress()
                    try await Task.sleep(for: .seconds(2))
                    let frames = driver.frameProgressWindow(after: before)
                    let clock = service.previewSessionIdentity.synchronizationClock
                    let lags = frames.compactMap { frame -> Double? in
                        guard let pts = frame.presentationTimestamp, let delivered = frame.deliveryUptime else { return nil }
                        let host = clock.map { CMSyncConvertTime(pts, from: $0, to: CMClockGetHostTimeClock()) } ?? pts
                        let ms = (delivered - host.seconds) * 1000
                        return ms.isFinite && ms >= 0 ? ms : nil
                    }.sorted()
                    // IP11V1013A: retain frame/clock evidence even if flow validation fails.
                    let diagnostic: [String: Any] = [
                        "mode": mode.rawValue, "enhanced": enhanced, "capture_matched": captureMatched,
                        "before_sequence": before.sequence, "after_sequence": driver.frameProgress().sequence,
                        "frame_count": frames.count, "nonnegative_lag_count": lags.count,
                        "clock_present": clock != nil, "stabilization": await service.stabilizationProbeReadback(),
                        "sample_pts_seconds": frames.prefix(5).compactMap { $0.presentationTimestamp?.seconds }.filter { $0.isFinite },
                        "sample_delivery_uptime": frames.prefix(5).compactMap { $0.deliveryUptime }.filter { $0.isFinite }
                    ]
                    let diagnosticData = try JSONSerialization.data(withJSONObject: diagnostic, options: [.sortedKeys])
                    let diagnosticAttachment = XCTAttachment(data: diagnosticData, uniformTypeIdentifier: "public.json")
                    diagnosticAttachment.name = "IP11V1013A-latency-flow-\(mode.rawValue)-\(enhanced)-\(captureMatched)"
                    diagnosticAttachment.lifetime = .keepAlways; add(diagnosticAttachment)
                    if lags.count <= 20 {
                        let directory = try FileManager.default.url(for: .documentDirectory, in: .userDomainMask,
                            appropriateFor: nil, create: true).appendingPathComponent("IP11V1013A-latency-\(UUID().uuidString)")
                        let diagnostics = CameraDiagnostics.shared
                        diagnostics.flush()
                        try CameraSessionLogExporter.export(source: diagnostics.logURL, directory: directory,
                            sessionID: diagnostics.sessionIdentifier, maximumSegmentBytes: 4 * 1_024 * 1_024)
                        print("IP11V1013A latency failure diagnostics: \(directory.lastPathComponent)")
                    }
                    // IP11V1013A: legacy Auto can exceed this physical graph's
                    // hardware budget and stop callbacks. Preserve that failed
                    // baseline explicitly; optimized flow and recording remain mandatory.
                    if captureMatched && lags.count <= 20 {
                        rows.append((await service.stabilizationProbeReadback()).merging([
                            "phase": "capture_matched_baseline", "mode": mode.rawValue,
                            "enhanced": String(enhanced), "sample_count": String(lags.count),
                            "measurement_valid": "false", "reason": "legacy_auto_insufficient_flow"
                        ]) { _, new in new })
                        _ = try await service.start(settings: settings)
                        continue
                    }
                    XCTAssertGreaterThan(lags.count, 20, "Need actual flowing camera frames")
                    let median = try XCTUnwrap(lags.isEmpty ? nil : lags[lags.count / 2])
                    let p95 = lags[min(lags.count - 1, Int(Double(lags.count) * 0.95))]
                    let readback = await service.stabilizationProbeReadback()
                    let previewMode = readback[readback["preview_attached"] == "true" ? "preview_active" : "data_active"]
                    if !enhanced || !captureMatched {
                        XCTAssertEqual(readback[enhanced ? "data_active" : "movie_active"], captureMode)
                    }
                    if captureMatched { baselineMedian = median }
                    else {
                        XCTAssertTrue(previewMode == "4" || previewMode == "6" || previewMode == "1",
                            "Report unsupported fast preview explicitly; do not count unchanged latency as success")
                        XCTAssertLessThan(median, 200, "Fast preview must avoid cinematic lookahead")
                        if let baselineMedian, baselineMedian > 200 {
                            XCTAssertLessThan(median, baselineMedian * 0.6)
                        }
                    }
                    rows.append(readback.merging(["phase": captureMatched ? "capture_matched_baseline" : "optimized_preview",
                        "mode": mode.rawValue, "enhanced": String(enhanced), "unified_choice": "auto",
                        "sample_count": String(lags.count), "median_ms": String(median), "p95_ms": String(p95)
                    ]) { _, new in new })
                }
                try await service.startRecording(settings: settings)
                try await Task.sleep(for: .seconds(3))
                let readback = await service.stabilizationProbeReadback()
                XCTAssertEqual(readback[enhanced ? "data_active" : "movie_active"], captureMode)
                let result = try await service.stopRecording(deferPostProcessing: true)
                XCTAssertFalse(result.savedToPhotos)
                let url = try XCTUnwrap(result.fileURL)
                let asset = AVURLAsset(url: url)
                let tracks = try await asset.loadTracks(withMediaType: .video)
                let track = try XCTUnwrap(tracks.first)
                let size = try await track.load(.naturalSize)
                let fps = try await track.load(.nominalFrameRate)
                let duration = try await asset.load(.duration).seconds
                let formats = try await track.load(.formatDescriptions)
                let format = try XCTUnwrap(formats.first)
                XCTAssertEqual(size.width, 3840)
                XCTAssertEqual(size.height, 2160)
                XCTAssertEqual(fps, 30, accuracy: 0.5)
                XCTAssertGreaterThan(duration, 2)
                XCTAssertEqual(CMFormatDescriptionGetMediaSubType(format), kCMVideoCodecType_HEVC)
                let clip = try XCTAttachment(contentsOfFile: url)
                clip.name = "STBAUT1011-\(mode.rawValue)-enhanced-\(enhanced)-recording"
                clip.lifetime = .keepAlways
                add(clip)
                rows.append(readback.merging(["phase": "recording_preserved", "mode": mode.rawValue,
                    "enhanced": String(enhanced), "saved_dimensions": "\(Int(size.width))x\(Int(size.height))",
                    "saved_fps": String(fps), "duration_seconds": String(duration), "saved_to_photos": "false",
                    "codec": "hevc"
                ]) { _, new in new })
                if enhanced {
                    _ = try await service.reconfigure(settings: settings, videoFrameSink: driver,
                        generation: CaptureGeneration(rawValue: 1007))
                    try await Task.sleep(for: .seconds(1))
                    let rebound = await service.stabilizationProbeReadback()
                    XCTAssertEqual(rebound["data_active"], captureMode)
                    XCTAssertEqual(rebound["preview_attached"], "false")
                    XCTAssertTrue(["6", "1"].contains(rebound["data_active"] ?? "none"))
                    rows.append(rebound.merging(["phase": "generation_reconfiguration", "mode": mode.rawValue,
                        "enhanced": "true"]) { _, new in new })
                    var ordinary = settings
                    _ = try await service.reconfigure(settings: ordinary)
                    try await Task.sleep(for: .seconds(1))
                    let detached = await service.stabilizationProbeReadback()
                    XCTAssertEqual(detached["preview_attached"], "false")
                    XCTAssertEqual(detached["movie_active"], captureMode)
                    XCTAssertTrue(["4", "6", "1"].contains(detached["data_active"] ?? "none"))
                    rows.append(detached.merging(["phase": "proxy_detached_on_plain_video", "mode": mode.rawValue,
                        "enhanced": "false"]) { _, new in new })
                }
            }
            await service.reset()
        } catch {
            await service.reset()
            let attachment = XCTAttachment(data: try JSONSerialization.data(withJSONObject: rows, options: [.prettyPrinted]),
                uniformTypeIdentifier: "public.json")
            attachment.name = "STBAUT1011-partial-latency-readback"
            attachment.lifetime = .keepAlways
            add(attachment)
            throw error
        }
        let attachment = XCTAttachment(data: try JSONSerialization.data(withJSONObject: rows, options: [.prettyPrinted]),
            uniformTypeIdentifier: "public.json")
        attachment.name = "STBAUT1011-latency-and-recording-readback"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

// CINLAT1006: opt-in real-camera callbacks and native movie preservation.
// This does not measure Metal presentation or write to the user's Photos library.
extension CameraProcessingTests {
    func testCINLAT1006CinematicWarmPreviewLatencyAndRecordingPreservation() async throws {
        let arguments = ProcessInfo.processInfo.arguments
        guard arguments.contains("-ShotGuideUITestPerformance"),
              arguments.contains("-ShotGuideUITestPerformanceStabilization"),
              arguments.contains("-ShotGuideUITestNoPreferencePersistence"),
              AVCaptureDevice.authorizationStatus(for: .video) == .authorized else {
            throw XCTSkip("Explicit physical-camera probe and existing camera permission required")
        }
        try XCTSkipIf(ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] != nil,
                      "Native Cinematic latency requires a supported physical iPhone")
        // PRVREG1007: unsupported devices must be identified before a probe
        // starts a session; a setup error must not stand in for a capability check.
        let backDevices = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera, .builtInDualCamera,
                          .builtInDualWideCamera, .builtInTripleCamera],
            mediaType: .video, position: .back).devices
        let supportedFormatCounts = backDevices.map { device in
            device.formats.filter(\.isCinematicVideoCaptureSupported).count
        }
        let capabilityReport = XCTAttachment(string: "PRVREG1007 physical_back_device_count=\(backDevices.count) cinematic_format_counts=\(supportedFormatCounts)")
        capabilityReport.name = "CINLAT1006-native-cinematic-format-support"
        capabilityReport.lifetime = .keepAlways
        add(capabilityReport)
        try XCTSkipUnless(supportedFormatCounts.contains { $0 > 0 },
                          "This physical device has no native Cinematic capture format")
        let service = CameraCaptureService()
        let driver = CameraSensorDriver(bufferLimit: 2, diagnosticLabel: "CINLAT1006")
        let generation = CaptureGeneration(rawValue: 1006)
        await service.advanceVideoFrameSinkGeneration(to: generation)
        await service.setVideoFrameSink(driver, generation: generation,
            queue: DispatchQueue(label: "CINLAT1006.frames", qos: .userInteractive))
        var rows: [[String: String]] = []
        do {
            var settings = ShotGuideCaptureSettings.default
            settings.mode = .video
            settings.position = .back
            settings.lensID = nil
            settings.videoResolution = .uhd4K
            settings.frameRate = 30
            settings.videoCodec = .hevc
            settings.aspectRatio = .sixteenByNine
            settings.videoCaptureFraming = .landscape
            settings.hdrEnabled = false
            settings.horizonLockMode = .off
            settings.timeLapseIntervalSeconds = 0
            settings.includeAudio = false
            settings.saveToPhotos = false
            settings.simulatedAperture = 16
            await service.setVideoRotationAngle(0, physicalOrientation: .landscapeRight,
                usesHorizonLevelRotation: false)
            let capability = try await service.start(settings: settings)
            guard capability.supportsCinematic else {
                throw XCTSkip("This physical device does not support native Cinematic capture")
            }
            for previousChoice in [VideoStabilizationChoice.auto, .off, .high] {
                settings.mode = .video
                settings.videoStabilizationChoice = previousChoice
                _ = try await service.reconfigure(settings: settings)
                try await Task.sleep(for: .seconds(2))
                let previous = await service.stabilizationProbeReadback()
                settings.mode = .cinematic
                _ = try await service.reconfigure(settings: settings)
                try await Task.sleep(for: .seconds(2))
                let before = driver.frameProgress()
                try await Task.sleep(for: .seconds(2))
                let frames = driver.frameProgressWindow(after: before)
                let clock = service.previewSessionIdentity.synchronizationClock
                let lags = frames.compactMap { frame -> Double? in
                    guard let pts = frame.presentationTimestamp, let delivered = frame.deliveryUptime else { return nil }
                    let host = clock.map { CMSyncConvertTime(pts, from: $0, to: CMClockGetHostTimeClock()) } ?? pts
                    let milliseconds = (delivered - host.seconds) * 1_000
                    return milliseconds.isFinite && milliseconds >= 0 ? milliseconds : nil
                }.sorted()
                XCTAssertGreaterThan(lags.count, 20, "Need actual flowing Cine frames after warm reconfiguration")
                let median = try XCTUnwrap(lags.isEmpty ? nil : lags[lags.count / 2])
                let p95 = lags[min(lags.count - 1, Int(Double(lags.count) * 0.95))]
                let readback = await service.stabilizationProbeReadback()
                let cinematic = await service.cinematicCapabilityStatus()
                XCTAssertTrue(cinematic.isActive)
                XCTAssertEqual(cinematic.appliedAperture, 16, accuracy: 0.01)
                XCTAssertTrue(["1", "4", "6"].contains(readback["data_active"] ?? "unavailable"),
                    "Unsupported fast preview must fail explicitly rather than count retained lookahead as success")
                XCTAssertEqual(readback["movie_active"], "3", "Native Cine recording retains extended stabilization")
                XCTAssertEqual(readback["device_format"], "3840x2160")
                XCTAssertEqual(try XCTUnwrap(Double(readback["device_fps"] ?? "")), 30, accuracy: 0.1)
                XCTAssertLessThan(median, 250, "Cine preview must not inherit the previous Auto/High lookahead")
                rows.append(readback.merging([
                    "phase": "cinematic_after_warm_video", "previous_choice": previousChoice.rawValue,
                    "previous_data_preferred": previous["data_preferred"] ?? "unavailable",
                    "previous_data_active": previous["data_active"] ?? "unavailable",
                    "sample_count": String(lags.count), "median_ms": String(median), "p95_ms": String(p95),
                    "cinematic_active": String(cinematic.isActive), "applied_aperture": String(cinematic.appliedAperture),
                    "display_presentation_measured": "false", "photos_written": "false"
                ]) { _, new in new })
            }
            try await service.startRecording(settings: settings)
            try await Task.sleep(for: .seconds(3))
            let recording = await service.stabilizationProbeReadback()
            XCTAssertEqual(recording["movie_active"], "3")
            XCTAssertTrue(["1", "4", "6"].contains(recording["data_active"] ?? "unavailable"))
            let result = try await service.stopRecording(deferPostProcessing: true)
            XCTAssertFalse(result.savedToPhotos)
            let url = try XCTUnwrap(result.fileURL)
            let asset = AVURLAsset(url: url)
            let tracks = try await asset.loadTracks(withMediaType: .video)
            let track = try XCTUnwrap(tracks.first)
            let size = try await track.load(.naturalSize)
            let fps = try await track.load(.nominalFrameRate)
            let duration = try await asset.load(.duration).seconds
            let formats = try await track.load(.formatDescriptions)
            let format = try XCTUnwrap(formats.first)
            XCTAssertEqual(size.width, 3840)
            XCTAssertEqual(size.height, 2160)
            XCTAssertEqual(fps, 30, accuracy: 0.5)
            XCTAssertGreaterThan(duration, 2.5)
            XCTAssertEqual(CMFormatDescriptionGetMediaSubType(format), kCMVideoCodecType_HEVC)
            let movie = XCTAttachment(contentsOfFile: url)
            movie.name = "CINLAT1006-native-cinematic-recording"
            movie.lifetime = .keepAlways
            add(movie)
            rows.append(recording.merging([
                "phase": "native_recording_preserved", "saved_dimensions": "\(Int(size.width))x\(Int(size.height))",
                "saved_fps": String(fps), "duration_seconds": String(duration), "codec": "hevc",
                "photos_written": "false", "display_presentation_measured": "false"
            ]) { _, new in new })
            await service.reset()
        } catch {
            await service.reset()
            let report = XCTAttachment(data: try JSONSerialization.data(withJSONObject: rows, options: [.prettyPrinted]),
                uniformTypeIdentifier: "public.json")
            report.name = "CINLAT1006-partial-readback"
            report.lifetime = .keepAlways
            add(report)
            throw error
        }
        let report = XCTAttachment(data: try JSONSerialization.data(withJSONObject: rows, options: [.prettyPrinted]),
            uniformTypeIdentifier: "public.json")
        report.name = "CINLAT1006-cinematic-latency-and-recording-readback"
        report.lifetime = .keepAlways
        add(report)
    }
}

// IP11V1013A: opt-in, read-only evidence for physical graph startup failures.
extension CameraProcessingTests {
    func testIP11V1013ARecentPhysicalGraphFailureReadback() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SHOTGUIDE_PHYSICAL_FAILURE_READBACK"] == "1")
        let file = try FileHandle(forReadingFrom: CameraDiagnostics.shared.logURL)
        defer { try? file.close() }
        let end = try file.seekToEnd()
        try file.seek(toOffset: end > 2 * 1_024 * 1_024 ? end - 2 * 1_024 * 1_024 : 0)
        let data = try file.readToEnd() ?? Data()
        let selected = data.split(separator: 10).compactMap { line -> [String: Any]? in
            guard let value = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                  let event = value["event"] as? String,
                  event.contains("failed") || event.contains("fallback") || event.contains("runtime_error") else { return nil }
            return value
        }
        let attachment = XCTAttachment(data: try JSONSerialization.data(withJSONObject: selected, options: [.sortedKeys]),
                                       uniformTypeIdentifier: "public.json")
        attachment.name = "IP11V1013A-recent-physical-graph-failures"
        attachment.lifetime = .keepAlways
        add(attachment)
        print("IP11V1013A recent physical graph failure records: \(selected.count)")
    }
}

// IP11V1013A: reproduce the UI's portrait warm 4K60 graph with a real sink.
extension CameraProcessingTests {
    func testIP11V1013A4K60PreviewCompanionKeepsMovieAndNativeStillQuality() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SHOTGUIDE_HIGH_RATE_PREVIEW_RUN"] == "1")
        try XCTSkipUnless(AVCaptureDevice.authorizationStatus(for: .video) == .authorized)
        let device = try XCTUnwrap(AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back))
        let driver = CameraSensorDriver(bufferLimit: 2, diagnosticLabel: "IP11V1013A-4K60")
        let generation = CaptureGeneration(rawValue: 1013)
        var rows: [[String: Any]] = []
        let fullFormat = try XCTUnwrap(device.formats.filter {
            $0.videoSupportedFrameRateRanges.contains { $0.minFrameRate <= 30 && $0.maxFrameRate >= 30 }
        }.max {
            let a = CMVideoFormatDescriptionGetDimensions($0.formatDescription)
            let b = CMVideoFormatDescriptionGetDimensions($1.formatDescription)
            return Int64(a.width) * Int64(a.height) < Int64(b.width) * Int64(b.height)
        })
        let fullDimensions = CMVideoFormatDescriptionGetDimensions(fullFormat.formatDescription)
        let fullResolution = CaptureVideoResolution(width: Int(fullDimensions.width), height: Int(fullDimensions.height))
        for (mode, requestedFPS, resolution, horizon) in [
            (CameraMode.video, 60.0, CaptureVideoResolution.uhd4K, false),
            (.creator, 60.0, .uhd4K, false), (.video, 0.0, .uhd4K, false),
            (.video, 30.0, fullResolution, false), (.video, 30.0, fullResolution, true)
        ] {
            let service = CameraCaptureService()
            do {
                await service.advanceVideoFrameSinkGeneration(to: generation)
                await service.setVideoFrameSink(driver, generation: generation,
                    queue: DispatchQueue(label: "IP11V1013A-4K60.frames"))
                var settings = ShotGuideCaptureSettings.default
                settings.mode = mode; settings.creatorSingleSensor = true
                settings.position = .back; settings.lensID = device.uniqueID
                settings.videoResolution = CaptureVideoResolution(width: 1920, height: 1080); settings.frameRate = 30
                settings.videoCodec = .hevc
                settings.aspectRatio = resolution == .uhd4K ? .sixteenByNine : .fourByThree
                settings.videoCaptureFraming = .automatic; settings.hdrEnabled = false
                settings.horizonLockMode = horizon ? .lock360 : .off
                settings.includeAudio = true
                settings.videoStabilizationChoice = .auto; settings.saveToPhotos = false
                await service.setVideoRotationAngle(90, physicalOrientation: .portrait, usesHorizonLevelRotation: false)
                _ = try await service.start(settings: settings)
                settings.videoResolution = resolution; settings.frameRate = requestedFPS
                let applied = try await service.reconfigure(settings: settings)
                let appliedFPS = try XCTUnwrap(applied.activeVideoFrameRate)
                if requestedFPS > 0 { XCTAssertEqual(appliedFPS, requestedFPS, accuracy: 0.1) }
                // Removing/replacing the UI consumer must leave a recordable graph.
                await service.setVideoFrameSink(nil, generation: generation)
                let withoutConsumer = await service.stabilizationProbeReadback()
                XCTAssertEqual(withoutConsumer["movie_attached"], "false")
                await service.setVideoFrameSink(driver, generation: generation,
                    queue: DispatchQueue(label: "IP11V1013A-4K60.rebound"))
                try await Task.sleep(for: .seconds(1))
                let before = driver.frameProgress()
                try await Task.sleep(for: .seconds(2))
                let frames = driver.frameProgressWindow(after: before)
                let readback = await service.stabilizationProbeReadback()
                XCTAssertGreaterThan(Double(frames.count), appliedFPS * 1.3, "The preview must keep delivering after the warm change")
                XCTAssertEqual(readback["data_preview_sized"], "false")
                XCTAssertEqual(readback["movie_attached"], "false")
                XCTAssertEqual(readback["device_format"], "\(resolution.width)x\(resolution.height)")
                XCTAssertLessThanOrEqual(try XCTUnwrap(Float(readback["hardware_cost"] ?? "")), 1)
                let audioOutput = try XCTUnwrap(service.previewSessionIdentity.outputs.compactMap { $0 as? AVCaptureAudioDataOutput }.first)
                let expectedAudioChannels = (audioOutput.recommendedAudioSettingsForAssetWriter(writingTo: .mov)?[AVNumberOfChannelsKey] as? NSNumber)?.intValue
                    ?? max(1, AVAudioSession.sharedInstance().inputNumberOfChannels)
                try await service.startRecording(settings: settings)
                let output = try XCTUnwrap(service.previewSessionIdentity.outputs.compactMap { $0 as? AVCapturePhotoOutput }.first)
                let photoDimensions = output.maxPhotoDimensions
                let still = try await service.capturePhotoWhileRecording(saveToPhotos: false)
                let data = try XCTUnwrap(still.photoPayload?.imageData ?? still.data)
                let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
                let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
                // OISAU1014A: the SDK explicitly permits delivery below this
                // requested upper bound. Verify the native request and resolved
                // payload rather than promising the upper bound as an exact size.
                XCTAssertEqual(still.metadata["photoNativeRequestedWidth"], String(photoDimensions.width))
                XCTAssertEqual(still.metadata["photoNativeRequestedHeight"], String(photoDimensions.height))
                XCTAssertEqual(image.width * image.height,
                    try XCTUnwrap(Int(still.metadata["photoResolvedWidth"] ?? ""))
                        * (try XCTUnwrap(Int(still.metadata["photoResolvedHeight"] ?? ""))))
                XCTAssertGreaterThanOrEqual(image.width * image.height, 3840 * 2160,
                    "The native still must not be replaced by a small preview snapshot")
                XCTAssertLessThanOrEqual(image.width * image.height, Int(photoDimensions.width) * Int(photoDimensions.height))
                try await Task.sleep(for: .seconds(2))
                let result = try await service.stopRecording(deferPostProcessing: true)
                XCTAssertFalse(result.savedToPhotos)
                let url = try XCTUnwrap(result.fileURL)
                let asset = AVURLAsset(url: url)
                let tracks = try await asset.loadTracks(withMediaType: .video)
                let track = try XCTUnwrap(tracks.first)
                let size = try await track.load(.naturalSize)
                let fps = try await track.load(.nominalFrameRate)
                let transform = try await track.load(.preferredTransform)
                let display = CGRect(origin: .zero, size: size).applying(transform).standardized.size
                if horizon {
                    XCTAssertGreaterThan(display.height, display.width)
                    XCTAssertLessThanOrEqual(display.width, CGFloat(resolution.height))
                    XCTAssertLessThanOrEqual(display.height, CGFloat(resolution.width))
                    XCTAssertEqual(display.height / display.width, 4.0 / 3.0, accuracy: 0.005)
                } else {
                    XCTAssertEqual(display.width, CGFloat(resolution.height))
                    XCTAssertEqual(display.height, CGFloat(resolution.width))
                }
                XCTAssertEqual(Double(fps), appliedFPS, accuracy: 0.5)
                let audioTracks = try await asset.loadTracks(withMediaType: .audio)
                XCTAssertEqual(audioTracks.count, 1, "Standard audio must reach the shared writer without a waveform meter")
                if let audioTrack = audioTracks.first {
                    let descriptions = try await audioTrack.load(.formatDescriptions)
                    let audioFormat = try XCTUnwrap(descriptions.first)
                    let audioDescription = try XCTUnwrap(CMAudioFormatDescriptionGetStreamBasicDescription(audioFormat))
                    XCTAssertEqual(Int(audioDescription.pointee.mChannelsPerFrame), horizon ? 2 : expectedAudioChannels)
                    let audioRange = try await audioTrack.load(.timeRange)
                    let videoRange = try await track.load(.timeRange)
                    XCTAssertGreaterThan(audioRange.duration.seconds, 1)
                    XCTAssertLessThan(abs(audioRange.end.seconds - videoRange.end.seconds), 0.15)
                }
                let clip = try XCTAttachment(contentsOfFile: url)
                clip.name = "IP11V1013A-preview-native-still-\(mode.rawValue)-\(requestedFPS)-\(resolution.width)x\(resolution.height)-horizon\(horizon)"
                clip.lifetime = .keepAlways; add(clip)
                rows.append(["mode": mode.rawValue, "requested_fps": requestedFPS, "applied_fps": appliedFPS, "preview_frames_2s": frames.count,
                             "stabilization": readback, "movie_fps": fps,
                             "movie_dimensions": "\(size.width)x\(size.height)", "horizon": horizon,
                             "held_video_frames": result.metadata["heldVideoFrames"] ?? "missing",
                             "unique_source_video_frames": result.metadata["uniqueSourceVideoFrames"] ?? "missing",
                             "native_photo_pixels": image.width * image.height])
                await service.reset()
            } catch { await service.reset(); throw error }
        }
        let attachment = XCTAttachment(data: try JSONSerialization.data(withJSONObject: rows, options: [.sortedKeys]),
                                       uniformTypeIdentifier: "public.json")
        attachment.name = "IP11V1013A-4K60-companion-readback"; attachment.lifetime = .keepAlways; add(attachment)
    }
}

// OISAU1014A: observe public lens/format capabilities without taking photos or
// changing the user's storage, settings, or restored processing queue.
extension CameraProcessingTests {
    func testOISAU1014APublicOISCapabilityIsBracketScopedPerPhysicalCamera() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SHOTGUIDE_OIS_CAPABILITY_RUN"] == "1")
        try XCTSkipUnless(AVCaptureDevice.authorizationStatus(for: .video) == .authorized)
        let devices = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera, .builtInUltraWideCamera,
                          .builtInTelephotoCamera, .builtInTrueDepthCamera],
            mediaType: .video, position: .unspecified).devices
        XCTAssertFalse(devices.isEmpty)
        var rows: [[String: Any]] = []
        for device in devices.sorted(by: { $0.uniqueID < $1.uniqueID }) {
            let service = CameraCaptureService()
            do {
                var settings = ShotGuideCaptureSettings.default
                settings.mode = .photo
                settings.position = device.position == .front ? .front : .back
                settings.lensID = device.uniqueID
                settings.livePhotoEnabled = false
                settings.horizonLockMode = .off
                settings.saveToPhotos = false
                let applied = try await service.start(settings: settings)
                let output = try XCTUnwrap(service.previewSessionIdentity.outputs.compactMap { $0 as? AVCapturePhotoOutput }.first)
                let dimensions = output.maxPhotoDimensions
                XCTAssertGreaterThan(dimensions.width, 0)
                XCTAssertGreaterThan(dimensions.height, 0)
                rows.append([
                    "device_type": device.deviceType.rawValue,
                    "position": device.position == .front ? "front" : "back",
                    "lens_id": device.uniqueID,
                    "native_photo_dimensions": "\(dimensions.width)x\(dimensions.height)",
                    "max_photo_quality": output.maxPhotoQualityPrioritization.rawValue,
                    "format_high_photo_quality_supported": device.activeFormat.isHighPhotoQualitySupported,
                    "bracket_lens_stabilization_supported": output.isLensStabilizationDuringBracketedCaptureSupported,
                    "maximum_bracket_photo_count": output.maxBracketedCapturePhotoCount,
                    "normal_photo_independent_ois_toggle_available": false,
                    "video_independent_ois_toggle_available": false,
                    "public_control_scope": "AVCapturePhotoBracketSettings only",
                    "supported_video_stabilization_modes": [0, 1, 2, 3, 4, 5, 6].filter {
                        AVCaptureVideoStabilizationMode(rawValue: $0).map {
                            device.activeFormat.isVideoStabilizationModeSupported($0)
                        } == true
                    },
                    "advertised_modes": applied.availableModes.map(\.rawValue)
                ])
                await service.reset()
            } catch { await service.reset(); throw error }
        }
        let data = try JSONSerialization.data(withJSONObject: rows, options: [.sortedKeys, .prettyPrinted])
        let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.json")
        attachment.name = "OISAU1014A-public-OIS-lens-format-capabilities"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

// RVWAP1015A: the recovery UI closes independently of Photos publication.
@MainActor
final class ScreenRecordingRecoveryDelegateTests: XCTestCase {
    func testDoneDismissesRecoveryAndDismantleReleasesOnlyItsOwnedDelegate() async throws {
        let preview = RPPreviewViewController(nibName: nil, bundle: nil)
        let recovery = MultiCameraScreenRecovery(preview: preview)
        var dismissed = false
        let view = MultiCameraScreenRecoveryView(recovery: recovery, onDone: { dismissed = true })
        let coordinator = view.makeCoordinator()
        preview.previewControllerDelegate = coordinator
        coordinator.previewControllerDidFinish(preview)
        for _ in 0..<100 where !dismissed { await Task.yield() }
        XCTAssertTrue(dismissed)
        MultiCameraScreenRecoveryView.dismantleUIViewController(preview, coordinator: coordinator)
        XCTAssertNil(preview.previewControllerDelegate)
        let other = MultiCameraScreenRecoveryView(recovery: recovery, onDone: {}).makeCoordinator()
        preview.previewControllerDelegate = other
        MultiCameraScreenRecoveryView.dismantleUIViewController(preview, coordinator: coordinator)
        XCTAssertTrue(preview.previewControllerDelegate === other)
    }
}

extension CameraProcessingTests {
    // CRTFX1015A: reproduce the shipped Photo -> single Creator 4K60 path:
    // native preview only, audio enabled, no pre-existing video/audio graph.
    func testCRTFX1015APhotoCreatorTransitionsKeepLiveAudioAndSavedTracks() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SHOTGUIDE_CREATOR_AUDIO_RUN"] == "1")
        try XCTSkipUnless(AVCaptureDevice.authorizationStatus(for: .video) == .authorized)
        try XCTSkipUnless(AVCaptureDevice.authorizationStatus(for: .audio) == .authorized)
        let discovery = AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInWideAngleCamera, .builtInUltraWideCamera],
            mediaType: .video, position: .back)
        let devices = discovery.devices.filter { device in
            device.formats.contains { format in
                let size = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
                return size.width == 3840 && size.height == 2160
                    && format.videoSupportedFrameRateRanges.contains { $0.maxFrameRate >= 60 }
            }
        }
        XCTAssertFalse(devices.isEmpty, "Must exercise a real 4K60 sensor")
        var rows: [[String: String]] = []
        for device in devices {
            let service = CameraCaptureService()
            let meter = AudioWaveformMeter()
            await service.setAudioWaveformMeter(meter)
            let noRuntimeErrors = expectation(description: "No runtime error: \(device.deviceType.rawValue)")
            noRuntimeErrors.isInverted = true
            noRuntimeErrors.assertForOverFulfill = false
            let observer = NotificationCenter.default.addObserver(forName: AVCaptureSession.runtimeErrorNotification,
                object: service.previewSessionIdentity, queue: nil) { _ in noRuntimeErrors.fulfill() }
            do {
                var photo = ShotGuideCaptureSettings.default
                photo.mode = .photo; photo.livePhotoEnabled = false
                photo.lensID = device.uniqueID; photo.position = .back
                photo.horizonLockMode = .off; photo.saveToPhotos = false
                _ = try await service.start(settings: photo)
                for attempt in 0..<3 {
                    var creator = photo
                    creator.mode = .creator; creator.creatorSingleSensor = true
                    creator.includeAudio = true
                    creator.videoResolution = .uhd4K; creator.frameRate = 60
                    creator.videoCodec = .hevc; creator.hdrEnabled = false
                    creator.videoStabilizationChoice = .off
                    let capability = try await service.reconfigure(settings: creator)
                    XCTAssertEqual(capability.activeVideoFrameRate ?? 0, 60, accuracy: 0.1)
                    let audioOutput = try XCTUnwrap(service.previewSessionIdentity.outputs.compactMap { $0 as? AVCaptureAudioDataOutput }.first)
                    XCTAssertFalse(audioOutput.isDeferredStartEnabled)
                    // Staying running for several seconds and real audio callbacks
                    // catches the post-ready failure missed by startRunning checks.
                    try await Task.sleep(for: .seconds(2))
                    XCTAssertTrue(service.previewSessionIdentity.isRunning)
                    // EISON1015A: a persisted Off must request hardware EIS without
                    // re-enabling Action/gyro processing. Verify actual movie connection.
                    XCTAssertEqual(creator.effectiveVideoStabilizationChoice, .auto)
                    let movie = service.previewSessionIdentity.outputs.compactMap { $0 as? AVCaptureMovieFileOutput }.first
                    let data = service.previewSessionIdentity.outputs.compactMap { $0 as? AVCaptureVideoDataOutput }.first
                    let connection = try XCTUnwrap(movie?.connection(with: .video) ?? data?.connection(with: .video))
                    let supported = connection.isVideoStabilizationSupported
                        && (device.activeFormat.isVideoStabilizationModeSupported(.standard)
                            || device.activeFormat.sgSupportsLowLatencyStabilization)
                    if supported { XCTAssertGreaterThan(connection.activeVideoStabilizationMode.rawValue, 0) }
                    rows.append(["sensor": device.deviceType.rawValue, "attempt": String(attempt),
                        "eis_supported": String(supported),
                        "eis_preferred": String(connection.preferredVideoStabilizationMode.rawValue),
                        "eis_active": String(connection.activeVideoStabilizationMode.rawValue)])
                    XCTAssertTrue(meter.hasRecentValidSample(within: 1), "Creator must deliver actual microphone samples")
                    if attempt == 2 {
                        try await service.startRecording(settings: creator)
                        try await Task.sleep(for: .seconds(2))
                        let result = try await service.stopRecording(deferPostProcessing: true)
                        let url = try XCTUnwrap(result.fileURL)
                        let asset = AVURLAsset(url: url)
                        let video = try await asset.loadTracks(withMediaType: .video)
                        let audio = try await asset.loadTracks(withMediaType: .audio)
                        XCTAssertEqual(video.count, 1); XCTAssertEqual(audio.count, 1)
                        let duration = try await asset.load(.duration).seconds
                        XCTAssertGreaterThan(duration, 1.5)
                        rows.append(["sensor": device.deviceType.rawValue, "url": url.path,
                                     "seconds": String(duration), "audio_tracks": String(audio.count)])
                    }
                    _ = try await service.reconfigure(settings: photo)
                }
                await fulfillment(of: [noRuntimeErrors], timeout: 0.1)
                NotificationCenter.default.removeObserver(observer)
                await service.reset()
            } catch {
                await fulfillment(of: [noRuntimeErrors], timeout: 0.1)
                NotificationCenter.default.removeObserver(observer)
                await service.reset()
                throw error
            }
        }
        let attachment = XCTAttachment(data: try JSONSerialization.data(withJSONObject: rows, options: [.prettyPrinted]),
            uniformTypeIdentifier: UTType.json.identifier)
        attachment.name = "CRTFX1015A-creator-audio-transitions"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

private extension VideoStabilizationChoice {
    /// EISON1015A: Action maps to the automatic preference, so the active mode is whatever
    /// the system resolves rather than a fixed raw value.
    var resolvesAutomatically: Bool { self == .auto || self == .action }
}

// FIX26-1028 (portrait blur): the Metal processor kernels replaced the CIKL kernels in ffca5ed and
// were only measured on macOS. These run the same renderer on the device's GPU and check the two
// properties the portrait preview depends on: the subject stays untouched and the background
// blur never carries subject colour.
final class FIX26PortraitRendererDeviceTests: XCTestCase {
    private let size = 256

    private func pixels(_ image: CIImage) throws -> [UInt8] {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let context = CIContext(mtlDevice: device, options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()])
        var data = [UInt8](repeating: 0, count: size * size * 4)
        data.withUnsafeMutableBytes { buffer in
            context.render(image, toBitmap: buffer.baseAddress!, rowBytes: size * 4,
                           bounds: CGRect(x: 0, y: 0, width: size, height: size), format: .RGBA8, colorSpace: nil)
        }
        return data
    }

    private func sceneAndMask() -> (image: CIImage, mask: CIImage) {
        // Left half: solid red subject. Right half: 4 px black/white checkerboard background.
        let extent = CGRect(x: 0, y: 0, width: size, height: size)
        let red = CIImage(color: CIColor(red: 1, green: 0, blue: 0)).cropped(to: CGRect(x: 0, y: 0, width: size / 2, height: size))
        let checker = CIFilter(name: "CICheckerboardGenerator", parameters: [
            "inputColor0": CIColor.black, "inputColor1": CIColor.white, "inputWidth": 4, "inputSharpness": 1
        ])!.outputImage!.cropped(to: CGRect(x: size / 2, y: 0, width: size / 2, height: size))
        let image = red.composited(over: checker).cropped(to: extent)
        // Background mask: 1 where background, 0 on the subject.
        let mask = CIImage(color: .white).cropped(to: CGRect(x: size / 2, y: 0, width: size / 2, height: size))
            .composited(over: CIImage(color: .black).cropped(to: extent)).cropped(to: extent)
        return (image, mask)
    }

    func testBackgroundBlurKeepsSubjectAndDoesNotLeakItsColour() throws {
        let (image, mask) = sceneAndMask()
        let result = PortraitEffectsRenderer.render(
            image: image, backgroundMask: mask, apertureFNumber: 2.0, lighting: .natural, lightingIntensity: 0)
        XCTAssertTrue(result.backgroundBlurApplied)
        XCTAssertNil(result.lightingStatus.unavailableReason)
        let out = try pixels(result.image)
        func rgb(_ x: Int, _ y: Int) -> (Int, Int, Int) {
            let i = (y * size + x) * 4; return (Int(out[i]), Int(out[i + 1]), Int(out[i + 2]))
        }
        // Subject interior untouched.
        let subject = rgb(40, 128)
        XCTAssertGreaterThan(subject.0, 240); XCTAssertLessThan(subject.1, 15); XCTAssertLessThan(subject.2, 15)
        // Background well inside: blurred to mid grey (checker averaged) with no red bias.
        let background = rgb(220, 128)
        XCTAssertTrue((60...200).contains(background.0), "\(background)")
        XCTAssertLessThan(abs(background.0 - background.1), 12, "red leaked into background blur: \(background)")
        XCTAssertLessThan(abs(background.0 - background.2), 12, "red leaked into background blur: \(background)")
        // Background near the edge (8 px into the background): still no subject colour.
        let edge = rgb(136, 128)
        XCTAssertLessThan(edge.0 - max(edge.1, edge.2), 40, "subject colour bleeds into the background near the edge: \(edge)")
    }
}


// FIX26-1028 (portrait blur): the full preview chain — Vision person segmentation at the preview
// quality, then PortraitEffectsRenderer — on a real selfie frame (540×720 crop of a sharp
// screenshot). Masks from the three ways Vision can be driven (default device, the deprecated
// `usesCPUOnly`, and `setComputeDevice(cpu)` which ffca5ed switched to) and the rendered results
// are attached for inspection; the assertions only check that the chain ran.
final class FIX26PortraitChainDeviceTests: XCTestCase {
    private static let fixtureBase64Chunks: [String] = [
        "/9j/4AAQSkZJRgABAQAASABIAAD/4QBARXhpZgAATU0AKgAAAAgAAYdpAAQAAAABAAAAGgAAAAAAAqACAAQAAAABAAACHKADAAQA",
        "AAABAAAC0AAAAAD/7QA4UGhvdG9zaG9wIDMuMAA4QklNBAQAAAAAAAA4QklNBCUAAAAAABDUHYzZjwCyBOmACZjs+EJ+/+ICKElD",
        "Q19QUk9GSUxFAAEBAAACGGFwcGwEAAAAbW50clJHQiBYWVogB+YAAQABAAAAAAAAYWNzcEFQUEwAAAAAQVBQTAAAAAAAAAAAAAAA",
        "AAAAAAAAAPbWAAEAAAAA0y1hcHBsAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAKZGVzYwAA",
        "APwAAAAwY3BydAAAASwAAABQd3RwdAAAAXwAAAAUclhZWgAAAZAAAAAUZ1hZWgAAAaQAAAAUYlhZWgAAAbgAAAAUclRSQwAAAcwA",
        "AAAgY2hhZAAAAewAAAAsYlRSQwAAAcwAAAAgZ1RSQwAAAcwAAAAgbWx1YwAAAAAAAAABAAAADGVuVVMAAAAUAAAAHABEAGkAcwBw",
        "AGwAYQB5ACAAUAAzbWx1YwAAAAAAAAABAAAADGVuVVMAAAA0AAAAHABDAG8AcAB5AHIAaQBnAGgAdAAgAEEAcABwAGwAZQAgAEkA",
        "bgBjAC4ALAAgADIAMAAyADJYWVogAAAAAAAA9tUAAQAAAADTLFhZWiAAAAAAAACD3wAAPb////+7WFlaIAAAAAAAAEq/AACxNwAA",
        "CrlYWVogAAAAAAAAKDgAABELAADIuXBhcmEAAAAAAAMAAAACZmYAAPKnAAANWQAAE9AAAApbc2YzMgAAAAAAAQxCAAAF3v//8yYA",
        "AAeTAAD9kP//+6L///2jAAAD3AAAwG7/wAARCALQAhwDASIAAhEBAxEB/8QAHwAAAQUBAQEBAQEAAAAAAAAAAAECAwQFBgcICQoL",
        "/8QAtRAAAgEDAwIEAwUFBAQAAAF9AQIDAAQRBRIhMUEGE1FhByJxFDKBkaEII0KxwRVS0fAkM2JyggkKFhcYGRolJicoKSo0NTY3",
        "ODk6Q0RFRkdISUpTVFVWV1hZWmNkZWZnaGlqc3R1dnd4eXqDhIWGh4iJipKTlJWWl5iZmqKjpKWmp6ipqrKztLW2t7i5usLDxMXG",
        "x8jJytLT1NXW19jZ2uHi4+Tl5ufo6erx8vP09fb3+Pn6/8QAHwEAAwEBAQEBAQEBAQAAAAAAAAECAwQFBgcICQoL/8QAtREAAgEC",
        "BAQDBAcFBAQAAQJ3AAECAxEEBSExBhJBUQdhcRMiMoEIFEKRobHBCSMzUvAVYnLRChYkNOEl8RcYGRomJygpKjU2Nzg5OkNERUZH",
        "SElKU1RVVldYWVpjZGVmZ2hpanN0dXZ3eHl6goOEhYaHiImKkpOUlZaXmJmaoqOkpaanqKmqsrO0tba3uLm6wsPExcbHyMnK0tPU",
        "1dbX2Nna4uPk5ebn6Onq8vP09fb3+Pn6/9sAQwACAgICAgIDAgIDBAMDAwQFBAQEBAUGBQUFBQUGCAYGBgYGBggICAgICAgICQkJ",
        "CQkJCwsLCwsMDAwMDAwMDAwM/9sAQwECAgIDAwMFAwMFDAgHCAwMDAwMDAwMDAwMDAwMDAwMDAwMDAwMDAwMDAwMDAwMDAwMDAwM",
        "DAwMDAwMDAwMDAwM/90ABAAi/9oADAMBAAIRAxEAPwDMQjAzVlCtYZu1DkA9DUi3g9afKdLZ0kZWtSEKegrlYbsE9a3bafOKLCOg",
        "jVcdBVgbQORVCOTimSXAXvSSFc0g6DjAp6yp6Cuce+APWov7R561agxcx1yzJ7VMJk9BXHjUfepF1DPeqUGHMdrFMmegrrtKKMw4",
        "FeW214GYc16NoDl2Wq5ROR7RosSEL8o/Ku8UP5QXJxjpXIaBEWVfwqzrnxC+H3hZjbeI/EulabMOsVzeQpIPrGW3fpWUjIXUogc5",
        "FcNeQjJ4rN1H48fBMEg+NtGP0uQf5CuQufjj8F3Jx4z0g/8Abf8A+tUks6eSAZ6VGIBnpXEP8bfgyT/yOWk/9/8A/wCtTR8a/gyD",
        "/wAjlpP/AH//APrVPKKx6Tb24yOK34LbGCB0ryq2+N3wWBG7xnpA/wC2/wD9auht/jl8EAOfG2jD/tv/APWosFmd1NbM+WbknueT",
        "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",
        "gqcqfU2wmHfOpvY6TRNLh2mXULn7LaRfMZSu5jjsgJGW+pwO9bt94v0fT4B/wjunpEqqdtxKBNdSE+kjDCZ9I1GPWvC/GHiefVtd",
        "tfDdkPLslkVJdvViDyv0Xv6mvadH0SJ9s8i5KjbGp6DA6/U15UqHsIxlUfxa2PahL6w2o7IwXn166U3OoSsjueIl52DtlmySfWo4",
        "7O9+bc8hJOcs2fyFenPYRlOOe/NYOqT2tjE08zpEiD5nchVH1JriqYq/wo9KjQjFanDy2V2rZMzj0Ab+nSqha/U+U53oPvBxnI9K",
        "mv8AxDpNoomvrk26yHCNLFLGjf7jOoU/gaz08S6FL/qdQgZv97H860pzlON4xuiIyw1RXhNP0aZdSG2ZstGI29V4/TpTpLdk5xlT",
        "3FR/arecCSNgQe6nINX7eVR8rYIPY+lTU8zoinFXjqVYolBwOVzXQ2ERz8wrLeHyZAB91uQa2LOQbgh//VXm1pNXTPRoSUloXJI1",
        "XLcHNZbW5ky5AB9B/jW9IsZAyRg014VEW5SCBXJz66HVKOhw17GZIv3SGA5IxxmudfSiT5rsXkxhSQPl/wB0dB78Z967W9Kg5HFY",
        "7vvOB+HvXfSqu1kedOnHqYK2EVshAGZCfmJ7/T2qk2m+YS0cW9j6DNdq9nFFGJL0ZOMiPv8AjWNJcXshAtU+zRDpgfMf8K7Ic3Vn",
        "LJpq0Uc9H4W1fUbiONbU7mdY4UGMvIxCqMD1JFdB4l8ALZa9fafp0wuYLKX7OJJCMvJEoWUjaB8vmBtvfGM5q9p9pqwjk1aE3GLG",
        "WLM8bsBBI5JiO4HIYlSVxzxUj6XHKrSbyXfk5OSSeSTnua39skrXOKVCUnc8/l8D6vE++OFGxzlXxkn1DY/Q07+xdSjiktp7eWPg",
        "t8y/KQewbp9PWuqis5rd3/eSQyA/L5bEfQHBxU+q6tr2g2CaiqrcYBykgwTjvuXB/pWicpuyZyzjy7o8H8R2221knIPBIbHt2H0r",
        "y20s2aWS5YkqCcf7zV9WreeG/HOnSWVxANNv7jlWAGDIONwAwrj2wrfWvCfEfh298KXcdhqC5XmRZQcpMFz8yn+YIyD1rsw1RpOE",
        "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",
        "oU4UqXs4LQ4ee3Mbq5PeuqsdpRWcDtior+xLwFlXpxxUdg6hPLbqPX2rl5+aOgqPuux2Fs+1lOMZ4rqrOTIxg8c1xUM4AQ4JyQOO",
        "a7jR1Wc4TIOcHPt6VwVextPRXZ6RoCqFCEEBlO3v7nNXph9nlLjnPSk0uHyolfptB4pDvup9qdjjjsD0rJnmSd2z0Lw1cC2likmx",
        "8kZcEn+InA/TNejQ6+v96vBdXv8A+zZnwCiw+XCMnO443E47elU4fFJ/v/rXsYSkpUk0fFZzFxxT9EfTUWvL/eq6uvKP4q+cIfFJ",
        "/v1cHivA+/Wrw55nMfQp8QKP4qYfEaD+L9a+dZfFpH8dZsvjEj+P9aX1djPpn/hJk/v/AK0f8JOn9/8AWvltvGh/v/rUZ8bEf8tP",
        "1o+rMZ9T/wDCTx/3x+dJ/wAJPH/eH518qnxtj/lp+tRHxz6yfrVLDMLn1cfFEf8Af/WmN4pjH8Yr5Pbx2B/y0/Wqz+PgP+Wn61aw",
        "rFc+r5PFUePvj86xbvxPGQfn/Wvl2Tx+P+en61Ql8db/APlp+tdFKhZktn0Bf+IkfPzfrXOHWFkk4avEH8WmU8PWjYa0ZXHzV2ys",
        "ojgtT6R0O93svNewaPNuC184+Gr0uV5r3rQpcqteRW1Z0pHpls2VFXwwx0rItG+UVqqRjkVyjP/VvG2BJOOtJ9lHpW/5HtR5HtXx",
        "ftj2+QxFtwO1XI021d8kelL5XoKpVhezFjlKipvtLVBsNJtNWq7J5CYzmk+0kd6gKmmEGl7YOQuC7Yd6cL1qzttG2l7RMXL5GmL1",
        "vWnfbm7msraaXYaOdEuBq/bj6mo2vGPeqISneUaFUSE4DZbpz3rLlnc5rTaDNVWtSar2xPszKM0mamSV6tfY/anramn7UPZjFlap",
        "hK/XNPFuRT/s5o9qheyGLM/rUyzyDnNNFuaeLc+lP2ovZEy3UmODSNdyep/Om+QfSjyD6Ue2QvZFeSeQ1RkZ26mtT7MfSj7IaPbD",
        "VITRF/ezZ/uD+dX7kE5cdKLOHyWZv9mnT5ZcqQa8PMG5Vbo+vyT/AHe3mzlNUY7Qo465qnZxAW3mvyQD+tWtSLNGXUZPt7VWhLNb",
        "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",
        "/9k=",
    ]

    private func visionMask(_ image: CIImage, quality: VNGeneratePersonSegmentationRequest.QualityLevel,
                            variant: String) throws -> CIImage? {
        let request = VNGeneratePersonSegmentationRequest()
        switch variant {
        case "legacyCPU": request.usesCPUOnly = true
        case "computeCPU":
            if let devices = try? request.supportedComputeStageDevices[.main],
               let cpu = devices.first(where: { if case .cpu = $0 { return true }; return false }) {
                request.setComputeDevice(cpu, for: .main)
            }
        default: break
        }
        request.qualityLevel = quality
        request.outputPixelFormat = kCVPixelFormatType_OneComponent8
        try VNImageRequestHandler(ciImage: image, options: [:]).perform([request])
        guard let observation = request.results?.first else { return nil }
        return CIImage(cvPixelBuffer: observation.pixelBuffer)
    }

    func testPortraitChainOnSelfie() throws {
        let data = try XCTUnwrap(Data(base64Encoded: Self.fixtureBase64Chunks.joined()))
        let source = try XCTUnwrap(CIImage(data: data))
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let context = CIContext(mtlDevice: device)
        func attach(_ image: CIImage, _ name: String) {
            guard let cg = context.createCGImage(image, from: image.extent) else { return XCTFail("render \(name)") }
            let attachment = XCTAttachment(image: UIImage(cgImage: cg))
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        attach(source, "0-source")
        let analysis = CameraPersonMaskRenderer.analysisImage(source, maximumDimension: 640)
        for variant in ["default", "legacyCPU", "computeCPU"] {
            for (quality, qualityName) in [(VNGeneratePersonSegmentationRequest.QualityLevel.balanced, "balanced"),
                                           (.accurate, "accurate")] {
                guard let raw = try visionMask(analysis, quality: quality, variant: variant) else {
                    XCTFail("no mask \(variant)/\(qualityName)"); continue
                }
                // Vision returns person = 1; the renderer wants background = 1.
                let background = raw.applyingFilter("CIColorInvert")
                let normalized = CameraMaskCompositor.normalizedMask(background, to: source.extent)
                attach(normalized, "1-mask-\(variant)-\(qualityName)")
                if qualityName == "balanced" {
                    let natural = PortraitEffectsRenderer.render(
                        image: source, backgroundMask: normalized, apertureFNumber: 2.8,
                        lighting: .natural, lightingIntensity: 0)
                    XCTAssertNil(natural.lightingStatus.unavailableReason, variant)
                    attach(natural.image, "2-result-natural-\(variant)")
                    let studio = PortraitEffectsRenderer.render(
                        image: source, backgroundMask: normalized, apertureFNumber: 2.8,
                        lighting: .studio, lightingIntensity: 1)
                    attach(studio.image, "3-result-studio-\(variant)")
                }
            }
        }
        // The app's own mask path, as the preview calls it.
        let appMask = try XCTUnwrap(CameraPersonMaskRenderer.backgroundMask(
            for: analysis, quality: CameraPersonMaskQualityPolicy.quality(for: .portraitPreview),
            usesCPUOnly: true, requiresPerson: true, feathersEdges: false))
        attach(CameraMaskCompositor.normalizedMask(appMask, to: source.extent), "4-mask-app-path")
    }
}

/// APPOPT1116: the launch sweep's "named by a live journal" check gives the same answers as `String.contains`.
final class JournalTextIndexTests: XCTestCase {
    typealias Index = DeferredCaptureProcessing.JournalTextIndex

    func testAPPOPT1116MatchesStringContains() {
        let texts = [#"{"originalVideoURLs":["file:///tmp/ShotGuide-9F1C2D3E-1111-2222-3333-444455556666.mov"]}"#,
                     #"{"stage":"running","output":"LUTVideos/front-AB12.mov","name":"Café"}"#]
        let index = Index(texts)
        let names = ["ShotGuide-9F1C2D3E-1111-2222-3333-444455556666.mov", "front-AB12.mov", "back-AB12.mov",
                     "ShotGuide-00000000-1111-2222-3333-444455556666.mov", "Café", "Cafe", "", "stage\":"]
        for name in names {
            XCTAssertEqual(index.contains(name), texts.contains { $0.contains(name) }, name)
        }
        let long = "ShotGuide-9F1C2D3E-1111-2222-3333-444455556666.unfinished-1.mov"
        XCTAssertEqual(index.contains(long.prefix(36)), texts.contains { $0.contains(long.prefix(36)) })
        XCTAssertFalse(Index([]).contains("anything"))
        XCTAssertFalse(Index([]).contains(""))
    }

    /// The device case: 27 loose names against 3.4 MB of journal text took 107 s with `String.contains`.
    func testAPPOPT1116DeviceSizedSearchIsFast() {
        let journal = String(repeating: #"{"t":1.25,"lat":37.5,"lon":127.0,"speed":3.2},"#, count: 36_000)
        let index = Index([journal, journal])
        let names = (0..<27).map { _ in "LUTVideos-\(UUID().uuidString).mov" }
        let began = ProcessInfo.processInfo.systemUptime
        for name in names { XCTAssertFalse(index.contains(name)); XCTAssertFalse(index.contains(name.prefix(36))) }
        XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - began, 2)
    }
}

/// APPOPT1116: log rotation reads only the retained tail and keeps the same bytes as before (whole lines, newest last).
final class CameraDiagnosticsRotationTests: XCTestCase {
    func testAPPOPT1116RotationKeepsWholeLinesFromTheRetainedTail() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("APPOPT1116-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let diagnostics = CameraDiagnostics(baseDirectoryURL: root)
        diagnostics.flush()
        // 33 MB of 1000-byte lines, past the 32 MB limit, so the next record rotates.
        let line = Data((String(repeating: "x", count: 999) + "\n").utf8)
        var filler = Data(capacity: 33 * 1_024 * 1_024)
        while filler.count < 33 * 1_024 * 1_024 { filler.append(line) }
        try filler.write(to: diagnostics.logURL)
        diagnostics.record("appopt1116_rotation_probe")
        diagnostics.flush()

        let rotated = try Data(contentsOf: diagnostics.logURL)
        XCTAssertLessThanOrEqual(rotated.count, 16 * 1_024 * 1_024)
        XCTAssertGreaterThan(rotated.count, 15 * 1_024 * 1_024)
        let lines = rotated.split(separator: 0x0A)
        XCTAssertEqual(lines.first.map { Data($0) }, line.dropLast())
        let last = try XCTUnwrap(lines.last)
        XCTAssertEqual(try JSONDecoder().decode(CameraDiagnosticEntry.self, from: Data(last)).event, "appopt1116_rotation_probe")
        XCTAssertTrue(lines.dropLast().allSatisfy { $0.count == 999 })
    }

    /// EXPCLAMP1121: a duration outside the format's range crashes `setExposureModeCustom`.
    func testEXPCLAMP1121ExposureDurationStaysInsideTheFormatRange() {
        let minimum = CMTime(value: 1, timescale: 8000)       // 1/8000 s
        let maximum = CMTime(value: 1, timescale: 3)          // 1/3 s, not exact in nanoseconds
        func clamp(_ seconds: Double) -> CMTime {
            CameraCaptureService.exposureDuration(seconds: seconds, minimum: minimum, maximum: maximum)
        }
        for seconds in [0.000_001, 1.0 / 8000, 1.0 / 60, 1.0 / 3, 0.333_333_334, 5, .nan, .infinity, -1, 0] {
            let time = clamp(seconds)
            XCTAssertTrue(CMTimeCompare(time, minimum) >= 0, "\(seconds) fell below the minimum")
            XCTAssertTrue(CMTimeCompare(time, maximum) <= 0, "\(seconds) passed the maximum")
        }
        XCTAssertEqual(CMTimeCompare(clamp(1.0 / 60), CMTime(seconds: 1.0 / 60, preferredTimescale: 1_000_000_000)), 0)
        XCTAssertEqual(CameraCaptureService.finiteOr(Float.nan, 50), 50)
        XCTAssertEqual(CameraCaptureService.finiteOr(Float(400), 50), 400)
    }
}

/// MACCAT1206: Mac Catalyst has no continued-processing resources; the job runs in the foreground there.
private func backgroundGPUGranted() -> Bool {
    #if targetEnvironment(macCatalyst)
    false
    #else
    BGTaskScheduler.supportedResources.contains(.gpu)
    #endif
}
