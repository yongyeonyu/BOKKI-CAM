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
                        let connectionChannels = service.session.outputs.compactMap {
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
                XCTAssertEqual(try XCTUnwrap(Double(readback["device_fps"] ?? "")), 60, accuracy: 0.1)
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
        let lut = try XCTUnwrap(items.first { $0.id == "shotguide-teal_punch" })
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
                                request: binding.request(session: service.session))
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
                    XCTAssertEqual(settled.activeVideoResolution, settings.videoResolution)
                    XCTAssertEqual(settled.activeVideoFrameRate ?? 0, 30, accuracy: 0.1)
                    let preview = try XCTUnwrap(nativePreview)
                    let connection = try XCTUnwrap(preview.layer.connection)
                    if connection.isVideoStabilizationSupported {
                        XCTAssertEqual(connection.preferredVideoStabilizationMode.rawValue, 4)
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
            var firstFormats: [String: String]?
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
                if let firstFormats { XCTAssertEqual(formats, firstFormats) } else { firstFormats = formats }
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
        let supportsGPU = BGTaskScheduler.supportedResources.contains(.gpu)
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
        XCTAssertEqual(rendered.fields["renderer"], resource)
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
        print("BGGPU1003A supportedGPU=\(supportsGPU) OSGranted=\(resource) renderer=\(resource) 320x240@30 duration=\(duration.seconds) Photos=1")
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
        print("PIPBG1003A realtime=320x240@30 alongsideRawWriters=2 rawFrames=15/15 fallback=\(rejected.failureReason ?? "none") bgGPU=\(BGTaskScheduler.supportedResources.contains(.gpu))")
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
    // RESOPT1002: Identical fixture and end-to-end save path before/after changes.
    func testRESOPT1002TwoSensorLUTAndPiPBenchmark() async throws {
        let authorization = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        try XCTSkipUnless(authorization == .authorized || authorization == .limited, "Requires Photos access")
        let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                  appropriateFor: nil, create: true)
        let root = support.appendingPathComponent("ShotGuide/RESOPT1002-\(UUID().uuidString)")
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
        let lut = try XCTUnwrap(items.first { $0.id == "shotguide-teal_punch" })
        for iteration in 0..<4 {
            let directory = root.appendingPathComponent("take-\(iteration)")
            let job = DeferredCaptureJob(directory: directory, originalVideoURLs: sources, lutCube: lut.cube,
                completesCompositionInForeground: true,
                pipConfiguration: MultiCamPreviewConfiguration(mode: .pictureInPicture, mainPane: .back,
                    pipRect: MultiCamPreviewNormalizedRect(x: 0.1, y: 0.1, width: 0.35, height: 0.35), pipMask: .circle))
            try await DeferredCaptureProcessing.shared.enqueue(job)
            var row = CameraPerformanceProbe.environment()
            let began = ProcessInfo.processInfo.systemUptime
            let result = try await DeferredCaptureProcessing.shared.processPriority(jobID: job.id)
            row["iteration"] = String(iteration)
            row["elapsed_ms"] = String((ProcessInfo.processInfo.systemUptime - began) * 1000)
            row["end_thermal"] = String(ProcessInfo.processInfo.thermalState.rawValue)
            row["end_peak_rss_bytes"] = CameraPerformanceProbe.environment()["peak_rss_bytes"]
            XCTAssertEqual(result.urls.count, 1)
            XCTAssertEqual(result.photoLibraryIdentifiers.count, 1)
            XCTAssertEqual(PHAsset.fetchAssets(withLocalIdentifiers: result.photoLibraryIdentifiers, options: nil).count, 1)
            let asset = AVURLAsset(url: try XCTUnwrap(result.urls.first))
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
        let lut = try XCTUnwrap(items.first { $0.id == "shotguide-teal_punch" })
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
        do {
            _ = try await processing.value
            XCTFail("A new recording must interrupt parallel processing")
        } catch DeferredCaptureProcessing.ProcessingError.resourceConstrained { }
        XCTAssertEqual(try Data(contentsOf: source), bytes)
        let journal = directory.appendingPathComponent("deferred-processing.json")
        let checkpoint = try JSONDecoder().decode(DeferredCaptureJob.self, from: Data(contentsOf: journal))
        XCTAssertFalse(checkpoint.priorityCompleted)
        XCTAssertFalse(checkpoint.idleCompleted)
        XCTAssertEqual((try? FileManager.default.contentsOfDirectory(atPath: scratch.path)) ?? [], [])
        XCTAssertFalse(checkpoint.photoIdentifiers.isEmpty, "Original Photos save remains durable")
        // Simulate a delayed finish notification followed immediately by a new take.
        CameraProcessingActivity.shared.setRecording(false, owner: ObjectIdentifier(owner))
        CameraProcessingActivity.shared.setRecording(true, owner: ObjectIdentifier(owner))
        await DeferredCaptureProcessing.shared.processPendingPriority()
        try await Task.sleep(for: .milliseconds(300))
        let duringRecording = try JSONDecoder().decode(DeferredCaptureJob.self, from: Data(contentsOf: journal))
        XCTAssertFalse(duringRecording.priorityCompleted, "A stale finish notification must not process a new take")
        XCTAssertEqual((try? FileManager.default.contentsOfDirectory(atPath: scratch.path)) ?? [], [])
        CameraProcessingActivity.shared.setRecording(false, owner: ObjectIdentifier(owner))
        // IP11V1013A: isolated acceptance deliberately suppresses global recovery.
        // Resume only this owned fixture; normal runs still exercise the finish wake.
        if CameraPerformanceProbe.isolatesPendingWork {
            _ = try await DeferredCaptureProcessing.shared.processPriority(jobID: job.id)
        }
        // The recording-finished notification resumes the durable job automatically
        // outside the explicitly isolated acceptance environment.
        let deadline = Date().addingTimeInterval(30)
        while FileManager.default.fileExists(atPath: journal.path), Date() < deadline {
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: journal.path), "Recording completion must resume the saved job")
        let recovered = try await DeferredCaptureProcessing.shared.processPriority(jobID: job.id)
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
        let histogramLayer = try XCTUnwrap(
            view.layer.sublayers?.compactMap { $0 as? CAShapeLayer }.dropFirst().first
        )
        XCTAssertNil(histogramLayer.path)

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
        XCTAssertNil(histogramLayer.path, "A's queued analysis must not publish after switching to B")

        for index in 0...cadence.analysisSampleStride {
            try send(driverB, index: index)
        }
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        XCTAssertNotNil(histogramLayer.path, "B's analysis must still publish")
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
        XCTAssertEqual(items.map(\.name).dropFirst(), ["Teal Punch", "Golden Years", "Faded Memories", "Night Glow", "Emerald Film"])
        XCTAssertEqual(items.first?.id, "identity")
        let colorSpace = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let swatches = [(0.18, 0.18, 0.18), (0.65, 0.42, 0.30), (0.15, 0.40, 0.65), (0.25, 0.55, 0.20)]
        var signatures: [[UInt8]] = []
        for item in items {
            if !item.isIdentity { XCTAssertEqual(item.cube.descriptor.size, 33) }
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
            XCTAssertFalse(signatures.contains(signature), "Duplicate look: \(item.name)")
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
        let result = PortraitLightingRenderer.renderPortraitPhoto(imageData: sourceData,
            apertureFNumber: 1.4, effect: .natural, intensity: 1,
            depthData: normalized.data, codec: .jpeg)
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
            XCTAssertEqual(result.maskSource, PortraitLightingMaskSource.portraitEffectsMatte.rawValue)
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
        let builtIns = library.filter { !$0.isIdentity && !$0.isUserImported }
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
            XCTAssertEqual(resource.originalFilename, CameraCaptureController.photoLibraryOriginalFilename(for: original))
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
        let previewImage = CIImage(cvPixelBuffer: previewBuffer)
        let previewNear = try pixel(from: previewImage, at: CGPoint(x: 1, y: 0))
        let previewFar = try pixel(from: previewImage, at: CGPoint(x: 6, y: 0))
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
                $0.id == "shotguide-teal_punch"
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
        let cyanPixels = try await cyanPixelCount(inFirstFrameOf: asset)
        XCTAssertEqual(videoTracks.count, 1)
        XCTAssertEqual(audioTracks.count, 0)
        XCTAssertEqual(duration.seconds, 0.1, accuracy: 0.04)
        XCTAssertGreaterThan(cyanPixels, 12)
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

    private func cyanPixelCount(inFirstFrameOf asset: AVAsset) async throws -> Int {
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
                if pixel[0] > 150, pixel[1] > 150, pixel[2] < 120 {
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

    private func pixel(from image: CIImage, at point: CGPoint) throws -> [UInt8] {
        let colorSpace = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        var bytes = [UInt8](repeating: 0, count: 4)
        CIContext(options: [.cacheIntermediates: false]).render(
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
                let output = try XCTUnwrap(service.session.outputs.compactMap { $0 as? AVCapturePhotoOutput }.first)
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
                    "configured_output_supported": supported, "session_running": service.session.isRunning])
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
            let output = try XCTUnwrap(service.session.outputs.compactMap { $0 as? AVCapturePhotoOutput }.first)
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
                    let clock = service.session.synchronizationClock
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
                let clock = service.session.synchronizationClock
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
                let audioOutput = try XCTUnwrap(service.session.outputs.compactMap { $0 as? AVCaptureAudioDataOutput }.first)
                let expectedAudioChannels = (audioOutput.recommendedAudioSettingsForAssetWriter(writingTo: .mov)?[AVNumberOfChannelsKey] as? NSNumber)?.intValue
                    ?? max(1, AVAudioSession.sharedInstance().inputNumberOfChannels)
                try await service.startRecording(settings: settings)
                let output = try XCTUnwrap(service.session.outputs.compactMap { $0 as? AVCapturePhotoOutput }.first)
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
                let output = try XCTUnwrap(service.session.outputs.compactMap { $0 as? AVCapturePhotoOutput }.first)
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
                object: service.session, queue: nil) { _ in noRuntimeErrors.fulfill() }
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
                    let audioOutput = try XCTUnwrap(service.session.outputs.compactMap { $0 as? AVCaptureAudioDataOutput }.first)
                    XCTAssertFalse(audioOutput.isDeferredStartEnabled)
                    // Staying running for several seconds and real audio callbacks
                    // catches the post-ready failure missed by startRunning checks.
                    try await Task.sleep(for: .seconds(2))
                    XCTAssertTrue(service.session.isRunning)
                    // EISON1015A: a persisted Off must request hardware EIS without
                    // re-enabling Action/gyro processing. Verify actual movie connection.
                    XCTAssertEqual(creator.effectiveVideoStabilizationChoice, .auto)
                    let movie = service.session.outputs.compactMap { $0 as? AVCaptureMovieFileOutput }.first
                    let data = service.session.outputs.compactMap { $0 as? AVCaptureVideoDataOutput }.first
                    let connection = try XCTUnwrap(movie?.connection(with: .video) ?? data?.connection(with: .video))
                    let supported = connection.isVideoStabilizationSupported
                        && (device.activeFormat.isVideoStabilizationModeSupported(.standard)
                            || device.activeFormat.isVideoStabilizationModeSupported(.lowLatency))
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
