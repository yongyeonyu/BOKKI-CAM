@preconcurrency import AVFoundation
import CoreImage
import CoreMedia
import CoreVideo
import Foundation
import CameraContracts
import MultiCameraModeRuntime
import MultiCameraRuntime
import UIKit
import VideoToolbox
import XCTest
@testable import ShotGuide

final class RealtimePiPRecordingTests: XCTestCase {
    func test4KPlanarFramesCanArriveInSensorBatchesWithinSharedByteBudget() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("RTPIPH1006-4k-batch-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let size = CGSize(width: 3840, height: 2160)
        let recorder = try RealtimeMultiCameraPiPRecorder(state: makeState(style: nil),
            outputURL: directory.appendingPathComponent("4k-batch.mov"), mainSide: .back,
            mainAudioRouteID: nil, frontSize: size, backSize: size, frontRotationDegrees: 0,
            backRotationDegrees: 0, frontFrameRate: 30, backFrameRate: 30, codec: .hevc,
            bitrate: 27_371_520, metadata: [])
        let main = try solidBuffer(width: 3840, height: 2160, color: CIColor(red: 1, green: 0, blue: 0),
                                   format: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)
        let sub = try solidBuffer(width: 3840, height: 2160, color: CIColor(red: 0, green: 0, blue: 1),
                                  format: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)
        let origin = CMClockGetTime(CMClockGetHostTimeClock()).seconds + 0.2
        for frame in 0..<3 {
            recorder.enqueueVideo(try sample(sub, at: origin + Double(frame) / 30 - 0.010), side: .front)
        }
        // Three planar frames fit the A13 budget. A raster*4 estimate formerly
        // rejected this legal arrival order after just two frames at 4K.
        XCTAssertNil(recorder.failureReason)
        let staged = recorder.readback
        XCTAssertGreaterThanOrEqual(Int(staged["retained_video_bytes"] ?? "0") ?? 0,
                                    3 * CVPixelBufferGetDataSize(sub))
        for frame in 0..<3 {
            recorder.enqueueVideo(try sample(main, at: origin + Double(frame) / 30), side: .back)
            try await Task.sleep(for: .milliseconds(100))
        }
        let finished = await recorder.finish()
        XCTAssertNil(recorder.failureReason)
        let result = recorder.readback
        XCTAssertEqual(result["hardware_encoder"], "true")
        XCTAssertEqual(result["encoded_frames"], "3")
        XCTAssertEqual(result["retained_video_bytes"], "0")
        let peak = try XCTUnwrap(Int(result["peak_retained_video_bytes"] ?? ""))
        let budget = try XCTUnwrap(Int(result["callback_byte_budget"] ?? ""))
        XCTAssertLessThanOrEqual(peak, budget)
        let asset = AVURLAsset(url: try XCTUnwrap(finished))
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let track = try XCTUnwrap(tracks.first)
        let raster = try await track.load(.naturalSize)
        XCTAssertEqual(raster, size)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange])
        reader.add(output); XCTAssertTrue(reader.startReading())
        var frames = 0
        while output.copyNextSampleBuffer() != nil { frames += 1 }
        XCTAssertEqual(reader.status, .completed, reader.error?.localizedDescription ?? "")
        XCTAssertEqual(frames, 3)
        let attachment = XCTAttachment(contentsOfFile: try XCTUnwrap(finished))
        attachment.name = "RTPIPH1006-4k-asymmetric-arrival.mov"; attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// MCDIAG1019: measures how long a camera callback is held while a multicam segment rotates.
    /// Reports the numbers; the only hard check is that the take finishes cleanly.
    func testMCROT1020SegmentRotationHoldOnCameraCallback() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("MCROT1020-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        var events: [String] = []
        let eventLock = NSLock()
        let coordinator = DualCaptureRecordingCoordinator(
            frontURL: directory.appendingPathComponent("front.mov"),
            backURL: directory.appendingPathComponent("back.mov"), audioRoutes: [],
            frontAudioRouteID: nil, backAudioRouteID: nil, stemURLs: [:],
            videoCodec: .hevc, hdrEnabled: false, frontFrameRate: 30, backFrameRate: 30,
            videoRotationAngle: 0,
            diagnosticRecorder: { event, fields in
                guard event == "multicam_segment_rotation_wait" else { return }
                eventLock.lock(); events.append("\(event) \(fields)"); eventLock.unlock()
            })
        let front = try solidBuffer(width: 1920, height: 1080, color: CIColor(red: 0, green: 0, blue: 1))
        let back = try solidBuffer(width: 1920, height: 1080, color: CIColor(red: 1, green: 0, blue: 0))
        let origin = CMClockGetTime(CMClockGetHostTimeClock()).seconds + 0.2
        var callMillis: [Double] = []
        let frames = 300
        for frame in 0..<frames {
            let seconds = origin + Double(frame) / 30
            for (buffer, side) in [(front, DualCaptureCameraSide.front), (back, .back)] {
                let started = ProcessInfo.processInfo.systemUptime
                coordinator.appendVideo(try sample(buffer, at: seconds), side: side)
                callMillis.append((ProcessInfo.processInfo.systemUptime - started) * 1_000)
            }
            try await Task.sleep(for: .milliseconds(33))
        }
        _ = try await coordinator.finish()
        let sorted = callMillis.sorted()
        let report = String(format: "calls=%d p50_ms=%.1f p99_ms=%.1f max_ms=%.1f over_33ms=%d\nrotation_wait_events=%d\n%@",
            sorted.count, sorted[sorted.count / 2], sorted[Int(Double(sorted.count) * 0.99)], sorted.last ?? 0,
            sorted.filter { $0 > 33 }.count, events.count, events.joined(separator: "\n"))
        let attachment = XCTAttachment(string: report)
        attachment.name = "MCROT1020-report"; attachment.lifetime = .keepAlways
        add(attachment)
        print("MCROT1020 \(report)")
    }

    /// MCROT1020B: same measurement at 4K30 with a shared PCM microphone route (the heaviest realistic writer load).
    /// Reports the numbers; the only hard check is that the take finishes cleanly.
    func testMCROT1020B4KSegmentRotationHoldWithAudio() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("MCROT1020-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let route = DualCaptureAudioRouteDescriptor(routeID: "shared", role: .aggregate, sourcePosition: "unspecified")
        var events: [String] = []
        let eventLock = NSLock()
        let coordinator = DualCaptureRecordingCoordinator(
            frontURL: directory.appendingPathComponent("front.mov"),
            backURL: directory.appendingPathComponent("back.mov"), audioRoutes: [route],
            frontAudioRouteID: route.routeID, backAudioRouteID: route.routeID, stemURLs: [:],
            videoCodec: .hevc, hdrEnabled: false, frontFrameRate: 30, backFrameRate: 30,
            videoRotationAngle: 0,
            diagnosticRecorder: { event, fields in
                guard event == "multicam_segment_rotation_wait" else { return }
                eventLock.lock(); events.append("\(event) \(fields)"); eventLock.unlock()
            })
        let front = try solidBuffer(width: 3840, height: 2160, color: CIColor(red: 0, green: 0, blue: 1))
        let back = try solidBuffer(width: 3840, height: 2160, color: CIColor(red: 1, green: 0, blue: 0))
        let origin = CMClockGetTime(CMClockGetHostTimeClock()).seconds + 0.2
        var callMillis: [Double] = []
        let frames = 300
        for frame in 0..<frames {
            let seconds = origin + Double(frame) / 30
            for (buffer, side) in [(front, DualCaptureCameraSide.front), (back, .back)] {
                let started = ProcessInfo.processInfo.systemUptime
                coordinator.appendVideo(try sample(buffer, at: seconds), side: side)
                callMillis.append((ProcessInfo.processInfo.systemUptime - started) * 1_000)
            }
            if let packet = try? pcmSample(at: seconds) {
                let started = ProcessInfo.processInfo.systemUptime
                _ = coordinator.appendAudio(packet, routeID: route.routeID)
                callMillis.append((ProcessInfo.processInfo.systemUptime - started) * 1_000)
            }
            try await Task.sleep(for: .milliseconds(33))
        }
        _ = try await coordinator.finish()
        let sorted = callMillis.sorted()
        let report = String(format: "calls=%d p50_ms=%.1f p99_ms=%.1f max_ms=%.1f over_33ms=%d\nrotation_wait_events=%d\n%@",
            sorted.count, sorted[sorted.count / 2], sorted[Int(Double(sorted.count) * 0.99)], sorted.last ?? 0,
            sorted.filter { $0 > 33 }.count, events.count, events.joined(separator: "\n"))
        let attachment = XCTAttachment(string: report)
        attachment.name = "MCROT1020-report"; attachment.lifetime = .keepAlways
        add(attachment)
        print("MCROT1020B \(report)")
    }

    func testQueuedMicrophonePrerollUsesRawEpochWithoutFillingVideoPairQueue() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("RTPIPH1006-preroll-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let origin = CMClockGetTime(CMClockGetHostTimeClock()).seconds + 0.2
        let audioOrigin = origin + 0.75
        let route = DualCaptureAudioRouteDescriptor(routeID: "shared", role: .aggregate,
                                                    sourcePosition: "unspecified")
        let raw = DualCaptureRecordingCoordinator(
            frontURL: directory.appendingPathComponent("front.mov"),
            backURL: directory.appendingPathComponent("back.mov"), audioRoutes: [route],
            frontAudioRouteID: route.routeID, backAudioRouteID: route.routeID, stemURLs: [:],
            videoCodec: .h264, hdrEnabled: false, frontFrameRate: 30, backFrameRate: 30,
            videoRotationAngle: 0)
        let live = try RealtimeMultiCameraPiPRecorder(state: makeState(style: nil),
            outputURL: directory.appendingPathComponent("preroll-pip.mov"), mainSide: .back,
            mainAudioRouteID: route.routeID, frontSize: CGSize(width: 320, height: 240),
            backSize: CGSize(width: 320, height: 240), frontRotationDegrees: 0, backRotationDegrees: 0,
            frontFrameRate: 30, backFrameRate: 30, codec: .h264, bitrate: 500_000, metadata: [],
            sourceTimelineOriginProvider: { raw.commonStartSeconds })
        let audioOutput = AVCaptureAudioDataOutput()
        let connection = AVCaptureConnection(inputPorts: [], output: audioOutput)
        let audioDelegate = MultiCameraSampleBufferDelegate(side: nil, audioRouteID: route.routeID,
            recorder: raw, realtimeAudioSampleHandler: { buffer, routeID in
                live.enqueueAudio(buffer, routeID: routeID)
            })
        // The real A13 failure occurred with ~0.75s of stabilized video delay.
        // Deliver more than eight admitted PCM packets before either camera.
        for packet in 0..<23 {
            audioDelegate.captureOutput(audioOutput,
                didOutput: try pcmSample(at: audioOrigin + Double(packet) / 30), from: connection)
        }
        XCTAssertNil(raw.commonStartSeconds)
        try await Task.sleep(for: .milliseconds(50))
        let red = try solidBuffer(width: 320, height: 240, color: CIColor(red: 1, green: 0, blue: 0))
        let blue = try solidBuffer(width: 320, height: 240, color: CIColor(red: 0, green: 0, blue: 1))
        for frame in 0..<45 {
            let main = try sample(red, at: origin + Double(frame) / 30)
            let sub = try sample(blue, at: origin + Double(frame) / 30 - 0.010)
            raw.appendVideo(sub, side: .front); raw.appendVideo(main, side: .back)
            live.enqueueVideo(sub, side: .front); live.enqueueVideo(main, side: .back)
            try await Task.sleep(for: .milliseconds(35))
        }
        let finished = await live.finish()
        let rawResult = try await raw.finish()
        XCTAssertNil(live.failureReason)
        // MCTIM1015A: late microphone startup keeps its own PTS; the camera epoch is the first
        // video sample, so the 0.75s of queued audio must not delay or drop any video.
        XCTAssertEqual(rawResult.commonStartSeconds, origin, accuracy: 0.0001)
        let liveStart = try XCTUnwrap(live.hostStartSeconds)
        XCTAssertGreaterThanOrEqual(liveStart, origin - 0.0001)
        XCTAssertLessThan(liveStart, origin + 0.1)
        XCTAssertEqual(live.readback["maximum_pending_audio_samples"], "23")
        XCTAssertGreaterThanOrEqual(Int(live.readback["encoded_frames"] ?? "0") ?? 0, 44)
        let asset = AVURLAsset(url: try XCTUnwrap(finished))
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        let videoTrack = try XCTUnwrap(videoTracks.first)
        let audioTrack = try XCTUnwrap(audioTracks.first)
        let reader = try AVAssetReader(asset: asset)
        let video = AVAssetReaderTrackOutput(track: videoTrack,
            outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        let audio = AVAssetReaderTrackOutput(track: audioTrack,
            outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 16,
                             AVLinearPCMIsFloatKey: false, AVLinearPCMIsNonInterleaved: false])
        reader.add(video); reader.add(audio)
        XCTAssertTrue(reader.startReading())
        var frames = 0
        while let buffer = video.copyNextSampleBuffer() {
            XCTAssertEqual(CMSampleBufferGetPresentationTimeStamp(buffer).seconds,
                           Double(frames) / 30, accuracy: 0.001)
            frames += 1
        }
        var audioSamples = 0
        while let buffer = audio.copyNextSampleBuffer() { audioSamples += CMSampleBufferGetNumSamples(buffer) }
        XCTAssertEqual(reader.status, .completed, reader.error?.localizedDescription ?? "")
        XCTAssertGreaterThanOrEqual(frames, 44)
        XCTAssertGreaterThan(audioSamples, 30_000, "The queued microphone samples must be audible in the live movie.")
        let attachment = XCTAttachment(contentsOfFile: try XCTUnwrap(finished))
        attachment.name = "RTPIPH1006-raw-epoch-queued-pcm.mov"; attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testRealtimePiPUsesHardwarePassthroughAndFlushesFinalMainFrameForH264AndHEVC() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("RTPIPH1006-encode-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        for codec in [AVVideoCodecType.h264, .hevc] {
            let state = makeState(style: nil)
            let outputURL = directory.appendingPathComponent("\(codec.rawValue).mov")
            let recorder = try makeRecorder(state: state, outputURL: outputURL, codec: codec)
            let main = try solidBuffer(width: 320, height: 240, color: CIColor(red: 1, green: 0, blue: 0))
            let sub = try solidBuffer(width: 320, height: 240, color: CIColor(red: 0, green: 0, blue: 1))
            let origin = CMClockGetTime(CMClockGetHostTimeClock()).seconds + 0.2
            let phaseOffset = 0.010
            let frameCount = 8

            for frame in 0..<frameCount {
                let seconds = origin + Double(frame) / 30
                if frame == 0 {
                    recorder.enqueueVideo(try sample(sub, at: seconds - phaseOffset), side: .front)
                }
                recorder.enqueueVideo(try sample(main, at: seconds), side: .back)
                if frame + 1 < frameCount {
                    let lookahead = origin + Double(frame + 1) / 30 - phaseOffset
                    recorder.enqueueVideo(try sample(sub, at: lookahead), side: .front)
                }
                try await Task.sleep(for: .milliseconds(35))
            }

            let finishedOutput = await recorder.finish()
            let finishedURL = try XCTUnwrap(finishedOutput)
            // A previously scheduled readiness retry must not cancel/delete a
            // completed movie after finish has returned.
            try await Task.sleep(for: .milliseconds(40))
            XCTAssertTrue(FileManager.default.fileExists(atPath: finishedURL.path))
            XCTAssertNil(recorder.failureReason)
            XCTAssertEqual(try XCTUnwrap(recorder.hostStartSeconds), origin, accuracy: 0.0001)
            let readback = recorder.readback
            XCTAssertEqual(readback["renderer"], "metal_core_image")
            XCTAssertFalse(try XCTUnwrap(readback["gpu"]).isEmpty)
            XCTAssertEqual(readback["hardware_encoder"], "true")
            XCTAssertEqual(readback["codec"], codec.rawValue)
            XCTAssertEqual(readback["rendered_frames"], String(frameCount))
            XCTAssertEqual(readback["encoded_frames"], String(frameCount))
            let maximumSkew = try XCTUnwrap(readback["pairing_max_skew_seconds"].flatMap(Double.init))
            XCTAssertEqual(maximumSkew, phaseOffset, accuracy: 0.002)

            let asset = AVURLAsset(url: finishedURL)
            let tracks = try await asset.loadTracks(withMediaType: .video)
            let track = try XCTUnwrap(tracks.first)
            let raster = try await track.load(.naturalSize)
            let frameRate = try await track.load(.nominalFrameRate)
            XCTAssertEqual(raster, CGSize(width: 320, height: 240))
            XCTAssertEqual(frameRate, 30, accuracy: 0.2)
            let descriptions = try await track.load(.formatDescriptions)
            let expectedCodec = codec == .hevc ? kCMVideoCodecType_HEVC : kCMVideoCodecType_H264
            XCTAssertEqual(CMFormatDescriptionGetMediaSubType(try XCTUnwrap(descriptions.first)), expectedCodec)

            let reader = try AVAssetReader(asset: asset)
            let videoOutput = AVAssetReaderTrackOutput(track: track, outputSettings: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
            ])
            XCTAssertTrue(reader.canAdd(videoOutput))
            reader.add(videoOutput)
            XCTAssertTrue(reader.startReading())
            var decodedPTS: [Double] = []
            var firstFrame: CGImage?
            var finalFrame: CGImage?
            while let decoded = videoOutput.copyNextSampleBuffer() {
                let pts = CMSampleBufferGetPresentationTimeStamp(decoded)
                XCTAssertTrue(pts.isNumeric)
                decodedPTS.append(pts.seconds)
                if let imageBuffer = CMSampleBufferGetImageBuffer(decoded) {
                    let image = CIImage(cvPixelBuffer: imageBuffer)
                    if firstFrame == nil {
                        firstFrame = CIContext().createCGImage(image, from: image.extent)
                    }
                    finalFrame = CIContext().createCGImage(image, from: image.extent)
                }
            }
            XCTAssertEqual(reader.status, .completed, reader.error?.localizedDescription ?? "")
            XCTAssertEqual(decodedPTS.count, frameCount)
            XCTAssertEqual(decodedPTS.first ?? -1, 0, accuracy: 0.001)
            XCTAssertEqual(decodedPTS.last ?? -1, Double(frameCount - 1) / 30, accuracy: 0.002,
                           "End-of-stream must encode the final main frame without a sub-camera lookahead.")
            let timeRange = try await track.load(.timeRange)
            XCTAssertEqual(timeRange.duration.seconds, Double(frameCount) / 30, accuracy: 0.003)
            XCTAssertTrue(isRed(pixel(in: try XCTUnwrap(firstFrame), x: 64, y: 192)), "Main pane must decode as red.")
            XCTAssertTrue(isBlue(pixel(in: try XCTUnwrap(firstFrame), x: 300, y: 200)), "PIP must decode as blue.")
            XCTAssertTrue(isRed(pixel(in: try XCTUnwrap(finalFrame), x: 64, y: 192)), "Final main frame must be retained.")
            XCTAssertTrue(isBlue(pixel(in: try XCTUnwrap(finalFrame), x: 300, y: 200)), "Final PIP frame must be retained.")
            let attachment = XCTAttachment(contentsOfFile: finishedURL)
            attachment.name = "RTPIPH1006-\(codec.rawValue)-passthrough-readback.mov"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }

    func testDashboardMissingMapRejectsRealtimeCandidateWithPreservedFallbackReason() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("RTPIPH1006-missing-map-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let state = makeState(style: .dashboard)
        state.update(hudState: telemetry()) // No MapLibre image: dashboard maps are required.
        let candidate = try makeRecorder(state: state,
            outputURL: directory.appendingPathComponent("must-fallback.mov"), codec: .h264)
        let red = try solidBuffer(width: 320, height: 240, color: CIColor(red: 1, green: 0, blue: 0))
        let blue = try solidBuffer(width: 320, height: 240, color: CIColor(red: 0, green: 0, blue: 1))
        let timestamp = CMClockGetTime(CMClockGetHostTimeClock()).seconds + 0.2
        candidate.enqueueVideo(try sample(red, at: timestamp), side: .back)
        candidate.enqueueVideo(try sample(blue, at: timestamp - 0.005), side: .front)
        candidate.enqueueVideo(try sample(blue, at: timestamp + 1 / 30 - 0.005), side: .front)

        let rejectedOutput = await candidate.finish()
        XCTAssertNil(rejectedOutput)
        XCTAssertEqual(candidate.failureReason, "dashboard_map_snapshot_unavailable")
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appendingPathComponent("must-fallback.mov").path))
        // Actual two-source preservation/Photos readback is exercised by the
        // recording probe; this fixture only tests the rejected derivative.
    }

    @MainActor
    func testPrepareTelemetryPublishesMapLibreSnapshotAndClearsItWhenGPSWaits() async throws {
        let layout = RideHUDLayoutSnapshot.dashboardDefault.exportLayout(style: .dashboard, opacity: 1)
        let session = RecordingCompositionSession(
            configuration: .backMain,
            hudStyle: .dashboard,
            measurementSystem: .metric,
            hudLayout: RideHUDVideoLayout(normalizedX: 0.5, normalizedY: 0.7, scale: 1, opacity: 1,
                                          dashboardLayout: layout),
            backgroundEnabled: false,
            hostSeconds: CMClockGetTime(CMClockGetHostTimeClock()).seconds
        )
        await session.prepareTelemetry(telemetry(), canvasAspectRatio: 4 / 3)
        let validSnapshot = try XCTUnwrap(session.state.snapshot(
            atHostTimeSeconds: CMClockGetTime(CMClockGetHostTimeClock()).seconds))
        XCTAssertEqual(try XCTUnwrap(validSnapshot.hudState).latitude, 37.3349, accuracy: 0.0001)
        XCTAssertNotNil(validSnapshot.mapImage, "A valid GPS fix must carry the actual MapLibre snapshot.")
        XCTAssertFalse(validSnapshot.hasMissingRequiredDashboardMap)
        let mapAttachment = XCTAttachment(image: UIImage(cgImage: try XCTUnwrap(validSnapshot.mapImage)))
        mapAttachment.name = "RTPIPH1006-realtime-map.png"; mapAttachment.lifetime = .keepAlways
        add(mapAttachment)

        await session.prepareTelemetry(nil, canvasAspectRatio: 4 / 3)
        let waitingSnapshot = try XCTUnwrap(session.state.snapshot(
            atHostTimeSeconds: CMClockGetTime(CMClockGetHostTimeClock()).seconds))
        XCTAssertNil(waitingSnapshot.hudState, "WaitingGPS must clear the previous fix.")
        XCTAssertNil(waitingSnapshot.mapImage, "WaitingGPS must clear the previous map image.")
        XCTAssertFalse(waitingSnapshot.hasMissingRequiredDashboardMap,
                       "A missing location is an explicit waiting state, not a map render failure.")
        session.finishHUDUpdates()
    }

    private func makeState(style: RideHUDStyle?) -> RealtimeMultiCameraPiPState {
        RealtimeMultiCameraPiPState(
            configuration: MultiCamPreviewConfiguration(mode: .pictureInPicture, mainPane: .back,
                pipRect: .init(x: 0.70, y: 0.05, width: 0.25, height: 0.25), pipMask: .roundedRectangle),
            hudStyle: style,
            measurementSystem: .metric,
            hudLayout: RideHUDVideoLayout(normalizedX: 0.5, normalizedY: 0.7, scale: 1, opacity: 1,
                dashboardLayout: style == .dashboard
                    ? RideHUDLayoutSnapshot.dashboardDefault.exportLayout(style: .dashboard, opacity: 1) : nil)
        )
    }

    private func makeRecorder(state: RealtimeMultiCameraPiPState, outputURL: URL,
                              codec: AVVideoCodecType) throws -> RealtimeMultiCameraPiPRecorder {
        try RealtimeMultiCameraPiPRecorder(state: state, outputURL: outputURL, mainSide: .back,
            mainAudioRouteID: nil, frontSize: CGSize(width: 320, height: 240),
            backSize: CGSize(width: 320, height: 240), frontRotationDegrees: 0, backRotationDegrees: 0,
            frontFrameRate: 30, backFrameRate: 30, codec: codec, bitrate: 500_000, metadata: [])
    }

    private func telemetry() -> RideTelemetryState {
        RideTelemetryState(timestamp: Date(), latitude: 37.3349, longitude: -122.0090,
            speedMetersPerSecond: 8, altitudeMeters: 10, horizontalAccuracy: 4,
            courseDegrees: 90, distanceMeters: 120, gradePercent: 1, elapsedSeconds: 12)
    }

    private func solidBuffer(width: Int, height: Int, color: CIColor,
                             format: OSType = kCVPixelFormatType_32BGRA) throws -> CVPixelBuffer {
        var result: CVPixelBuffer?
        let status = CVPixelBufferCreate(kCFAllocatorDefault, width, height, format,
            [kCVPixelBufferIOSurfacePropertiesKey: [:], kCVPixelBufferMetalCompatibilityKey: true] as CFDictionary,
            &result)
        guard status == kCVReturnSuccess, let result else {
            throw NSError(domain: "RTPIPH1006", code: Int(status))
        }
        CIContext().render(CIImage(color: color).cropped(to: CGRect(x: 0, y: 0, width: width, height: height)),
            to: result)
        return result
    }

    private func sample(_ pixelBuffer: CVPixelBuffer, at seconds: Double) throws -> CMSampleBuffer {
        var format: CMVideoFormatDescription?
        let formatStatus = CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault,
            imageBuffer: pixelBuffer, formatDescriptionOut: &format)
        guard formatStatus == noErr, let format else { throw NSError(domain: "RTPIPH1006", code: Int(formatStatus)) }
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 30),
            presentationTimeStamp: CMTime(seconds: seconds, preferredTimescale: 60_000), decodeTimeStamp: .invalid)
        var output: CMSampleBuffer?
        let status = CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault,
            imageBuffer: pixelBuffer, formatDescription: format, sampleTiming: &timing, sampleBufferOut: &output)
        guard status == noErr, let output else { throw NSError(domain: "RTPIPH1006", code: Int(status)) }
        return output
    }

    private func pcmSample(at seconds: Double) throws -> CMSampleBuffer {
        let sampleCount = 1_600
        var description = AudioStreamBasicDescription(mSampleRate: 48_000,
            mFormatID: kAudioFormatLinearPCM, mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 2, mFramesPerPacket: 1, mBytesPerFrame: 2, mChannelsPerFrame: 1,
            mBitsPerChannel: 16, mReserved: 0)
        var format: CMAudioFormatDescription?
        XCTAssertEqual(CMAudioFormatDescriptionCreate(allocator: kCFAllocatorDefault, asbd: &description,
            layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil,
            formatDescriptionOut: &format), noErr)
        var block: CMBlockBuffer?
        XCTAssertEqual(CMBlockBufferCreateWithMemoryBlock(allocator: kCFAllocatorDefault, memoryBlock: nil,
            blockLength: sampleCount * 2, blockAllocator: kCFAllocatorDefault, customBlockSource: nil,
            offsetToData: 0, dataLength: sampleCount * 2, flags: 0, blockBufferOut: &block), noErr)
        let data = (0..<sampleCount).map { Int16(8_000 * sin(Double($0) * 2 * .pi * 440 / 48_000)) }
        let storage = try XCTUnwrap(block)
        XCTAssertEqual(data.withUnsafeBytes { CMBlockBufferReplaceDataBytes(with: $0.baseAddress!,
            blockBuffer: storage, offsetIntoDestination: 0, dataLength: sampleCount * 2) }, noErr)
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 48_000),
            presentationTimeStamp: CMTime(seconds: seconds, preferredTimescale: 60_000), decodeTimeStamp: .invalid)
        var size = 2
        var result: CMSampleBuffer?
        XCTAssertEqual(CMSampleBufferCreateReady(allocator: kCFAllocatorDefault, dataBuffer: storage,
            formatDescription: try XCTUnwrap(format), sampleCount: sampleCount, sampleTimingEntryCount: 1,
            sampleTimingArray: &timing, sampleSizeEntryCount: 1, sampleSizeArray: &size,
            sampleBufferOut: &result), noErr)
        return try XCTUnwrap(result)
    }

    private func pixel(in image: CGImage, x: Int, y: Int) -> (red: UInt8, green: UInt8, blue: UInt8) {
        let data = NSMutableData(length: image.width * image.height * 4)!
        let context = CGContext(data: data.mutableBytes, width: image.width, height: image.height,
            bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue)
        context?.translateBy(x: 0, y: CGFloat(image.height))
        context?.scaleBy(x: 1, y: -1)
        context?.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let bytes = data.bytes.assumingMemoryBound(to: UInt8.self)
        let offset = (y * image.width + x) * 4
        return (bytes[offset], bytes[offset + 1], bytes[offset + 2])
    }

    private func isRed(_ pixel: (red: UInt8, green: UInt8, blue: UInt8)) -> Bool {
        Int(pixel.red) > 100 && Int(pixel.red) > Int(pixel.blue) + 35
    }

    private func isBlue(_ pixel: (red: UInt8, green: UInt8, blue: UInt8)) -> Bool {
        Int(pixel.blue) > 100 && Int(pixel.blue) > Int(pixel.red) + 35
    }
}
