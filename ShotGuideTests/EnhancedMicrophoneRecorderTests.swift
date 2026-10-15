@preconcurrency import AVFoundation
import AudioToolbox
import CoreMedia
import CoreVideo
import XCTest
import UIKit
import CameraQualityCore
import MultiCameraRuntime
import CameraContracts
@testable import ShotGuide

final class EnhancedMicrophoneRecorderTests: XCTestCase {
    // MCTIM1015A: audio can arrive before EIS-delayed video while its PTS
    // starts a second later. Preserve the video head and the audio offset.
    func testMCTIM1015ALateAudioDoesNotTrimStabilizedVideoHead() async throws {
        let directory = try makeTemporaryDirectory(prefix: "MCTIM1015A")
        defer { try? FileManager.default.removeItem(at: directory) }
        let route = DualCaptureAudioRouteDescriptor(routeID: "shared", role: .aggregate, sourcePosition: "unspecified")
        let recorder = DualCaptureRecordingCoordinator(
            frontURL: directory.appendingPathComponent("front.mov"),
            backURL: directory.appendingPathComponent("back.mov"),
            audioRoutes: [route], frontAudioRouteID: route.routeID,
            backAudioRouteID: route.routeID, stemURLs: [:], videoCodec: .h264,
            hdrEnabled: false, frontFrameRate: 30, backFrameRate: 30,
            videoRotationAngle: 0, requestedCaptureStart: .zero)
        _ = recorder.appendAudio(try makeStereoAudioSample(
            presentationTimeStamp: CMTime(seconds: 1, preferredTimescale: 48_000),
            sampleRate: 48_000, frameCount: 480, leftAmplitude: 0.2, rightAmplitude: 0.2),
            routeID: route.routeID)
        let pixels = try makePixelBuffer(width: 160, height: 120)
        let format = try makeVideoFormat(for: pixels)
        for frame in 0..<6 {
            let sample = try makeVideoSample(pixelBuffer: pixels, format: format,
                presentationTimeStamp: CMTime(value: Int64(frame), timescale: 30))
            recorder.appendVideo(sample, side: .front)
            recorder.appendVideo(sample, side: .back)
        }
        XCTAssertEqual(try XCTUnwrap(recorder.commonStartSeconds), 0, accuracy: 0.001)
        let result = try await recorder.finish()
        XCTAssertEqual(result.commonStartSeconds, 0, accuracy: 0.001)
        XCTAssertEqual(result.frontFirstSampleSeconds, 0, accuracy: 0.001)
        XCTAssertEqual(result.backFirstSampleSeconds, 0, accuracy: 0.001)
        XCTAssertGreaterThan(result.frontFrameCount, 0)
        XCTAssertGreaterThan(result.backFrameCount, 0)
        XCTAssertEqual(try XCTUnwrap(result.audioFirstSampleSeconds), 1, accuracy: 0.001)
    }

    // OMNFR1010A: stopping callbacks after the delayed first video must still
    // preserve the queued audio, including its tail, in the finished movie.
    func testOMNFR1010AAudioBacklogBeforeVideoIsFullySavedAtFinish() async throws {
        let directory = try makeTemporaryDirectory(prefix: "OMNFR1010A-backlog")
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("backlog.mov")
        let recorder = try makeRecorder(outputURL: url)
        for block in 0..<160 {
            recorder.appendAudio(try makeStereoAudioSample(
                presentationTimeStamp: CMTime(value: Int64(block * 480), timescale: 48_000),
                sampleRate: 48_000, frameCount: 480,
                leftAmplitude: 0.3, rightAmplitude: 0.2
            ), routeID: "omni")
        }
        let pixels = try makePixelBuffer(width: 160, height: 120)
        let format = try makeVideoFormat(for: pixels)
        recorder.appendVideo(try makeVideoSample(
            pixelBuffer: pixels, format: format, presentationTimeStamp: .zero
        ))
        recorder.appendVideo(try makeVideoSample(
            pixelBuffer: pixels, format: format,
            presentationTimeStamp: CMTime(value: 8, timescale: 5)
        ))
        _ = try await recorder.finish()
        let decoded = try await decodedStereoPCM(at: url)
        let decodedSeconds = Double(decoded.count / 2) / 48_000
        XCTAssertEqual(decodedSeconds, 1.6, accuracy: 0.03)
        XCTAssertTrue(decoded.allSatisfy(\.isFinite))
        let tail = Array(decoded.suffix(4_800 * 2))
        let tailRMS = sqrt(tail.reduce(Float.zero) { $0 + $1 * $1 } / Float(tail.count))
        XCTAssertGreaterThan(tailRMS, 0.02, "The end of the queued audio must remain audible")
    }

    func testOMNMX1015AStationaryNoiseRemainsInEncodedStereoMovie() async throws {
        let directory = try makeTemporaryDirectory(prefix: "OMNNS1010A-noise")
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("noise.mov")
        let recorder = try makeRecorder(outputURL: url)
        let pixels = try makePixelBuffer(width: 160, height: 120)
        let format = try makeVideoFormat(for: pixels)
        recorder.appendVideo(try makeVideoSample(pixelBuffer: pixels, format: format, presentationTimeStamp: .zero))
        var state: UInt64 = 0x4f4d4e4e53313010
        var input: [Float] = []
        for block in 0..<300 {
            let samples = (0..<960).map { _ -> Float in
                state = state &* 6_364_136_223_846_793_005 &+ 1
                return (Float(state >> 40) / Float(1 << 24) * 2 - 1) * 0.12
            }
            input += samples
            recorder.appendAudio(try makeStereoAudioSample(
                presentationTimeStamp: CMTime(value: Int64(block * 480), timescale: 48_000),
                sampleRate: 48_000, frameCount: 480, leftAmplitude: 0, rightAmplitude: 0,
                overrideSamples: samples), routeID: "omni")
        }
        recorder.appendVideo(try makeVideoSample(pixelBuffer: pixels, format: format,
            presentationTimeStamp: CMTime(value: 3, timescale: 1)))
        _ = try await recorder.finish()
        let decoded = try await decodedStereoPCM(at: url)
        XCTAssertGreaterThan(decoded.count, 48_000 * 4)
        let rms: ([Float]) -> Float = { samples in
            sqrt(samples.reduce(0) { $0 + $1 * $1 } / Float(max(samples.count, 1)))
        }
        let ratio = rms(Array(decoded.suffix(48_000 * 2))) / rms(Array(input.suffix(48_000 * 2)))
        // NR is deliberately disabled; AAC may change broadband RMS slightly.
        XCTAssertGreaterThan(ratio, 0.8)
        XCTAssertLessThan(ratio, 1.2)
        XCTAssertTrue(decoded.allSatisfy(\.isFinite))
        XCTAssertTrue(decoded.allSatisfy { abs($0) < 0.98 })
        let tracks = try await AVURLAsset(url: url).loadTracks(withMediaType: .video)
        let size = try await XCTUnwrap(tracks.first).load(.naturalSize)
        XCTAssertEqual(size, CGSize(width: 160, height: 120))
        print("OMNNS1010A encoded noise ratio=\(ratio); dB=\(20 * log10(ratio)); stereo samples=\(decoded.count)")
        let attachment = XCTAttachment(data: try Data(contentsOf: url), uniformTypeIdentifier: "com.apple.quicktime-movie")
        attachment.name = "OMNNS1010A-noise-movie"; attachment.lifetime = .keepAlways; add(attachment)
    }

    func testOMNNS1010ATenMillisecondProcessingFitsDeviceBudget() {
        let engine = ClearSceneSelectiveFusionEngine()
        var state: UInt64 = 0x4f4d4e4e53313010
        var times: [Double] = []
        for _ in 0..<300 {
            let routes = ["front", "back", "omni"].map { routeID in
                let samples = (0..<960).map { _ -> Float in
                    state = state &* 6_364_136_223_846_793_005 &+ 1
                    return (Float(state >> 40) / Float(1 << 24) * 2 - 1) * 0.12
                }
                return ClearSceneAudioRouteBlock(routeID: routeID, samples: samples)
            }
            let start = ProcessInfo.processInfo.systemUptime
            let output = engine.process(routes)
            times.append(ProcessInfo.processInfo.systemUptime - start)
            XCTAssertEqual(output.samples.count, 960)
        }
        times.sort()
        let p95 = times[times.count * 95 / 100]
        XCTAssertLessThan(p95, 0.01, "Processing cannot keep up with the48kHz/10ms PCM producer")
        print("OMNNS1010A processing median_ms=\(times[times.count / 2] * 1_000); p95_ms=\(p95 * 1_000)")
    }

    func testOMNASP1009PhysicallyRotatedFramesKeepPortraitDimensionsAndCircleShape() async throws {
        let directory = try makeTemporaryDirectory(prefix: "OMNASP1009-raster")
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("portrait.mov")
        let recorder = try makeRecorder(outputURL: url) // sensor recommendation: 160 × 120
        let pixels = try makePixelBuffer(width: 120, height: 160) // physically rotated data output
        CVPixelBufferLockBaseAddress(pixels, [])
        let base = try XCTUnwrap(CVPixelBufferGetBaseAddress(pixels))
        let bytes = base.assumingMemoryBound(to: UInt8.self), rowBytes = CVPixelBufferGetBytesPerRow(pixels)
        for y in 0..<160 {
            for x in 0..<120 {
                let white: UInt8 = (x - 60) * (x - 60) + (y - 80) * (y - 80) <= 24 * 24 ? 255 : 0
                let offset = y * rowBytes + x * 4
                bytes[offset] = white; bytes[offset + 1] = white; bytes[offset + 2] = white; bytes[offset + 3] = 255
            }
        }
        CVPixelBufferUnlockBaseAddress(pixels, [])
        let format = try makeVideoFormat(for: pixels)
        for index in 0..<6 {
            let time = CMTime(value: Int64(index), timescale: 30)
            recorder.appendVideo(try makeVideoSample(pixelBuffer: pixels, format: format, presentationTimeStamp: time))
            recorder.appendAudio(try makeStereoAudioSample(presentationTimeStamp: time,
                sampleRate: 48_000, frameCount: 1600, leftAmplitude: 0.2, rightAmplitude: 0.15), routeID: "omni")
        }
        _ = try await recorder.finish()
        let cropped = try await CameraCaptureService.applyVideoAspectCropIfNeeded(at: url, aspect: .fourByThree)
        let asset = AVURLAsset(url: cropped)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let size = try await XCTUnwrap(tracks.first).load(.naturalSize)
        XCTAssertEqual(size, CGSize(width: 120, height: 160))
        let generator = AVAssetImageGenerator(asset: asset); generator.appliesPreferredTrackTransform = true
        let image = try await generator.image(at: CMTime(value: 1, timescale: 30)).image
        let data = try XCTUnwrap(image.dataProvider?.data) as Data
        var minX = image.width, maxX = 0, minY = image.height, maxY = 0
        for y in 0..<image.height {
            for x in 0..<image.width {
                let offset = y * image.bytesPerRow + x * (image.bitsPerPixel / 8)
                if data[offset] > 180 && data[offset + 1] > 180 && data[offset + 2] > 180 {
                    minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
                }
            }
        }
        XCTAssertGreaterThan(maxX - minX, 40)
        XCTAssertLessThanOrEqual(abs((maxX - minX) - (maxY - minY)), 2, "Encoding must not squash the circle")
        let attachment = XCTAttachment(data: try Data(contentsOf: cropped), uniformTypeIdentifier: "com.apple.quicktime-movie")
        attachment.name = "OMNASP1009-portrait-circle-movie"; attachment.lifetime = .keepAlways; add(attachment)
    }

    func testOMNASP1009AsynchronousMicrophoneOrderDoesNotChangeTheEncodedMix() async throws {
        let directory = try makeTemporaryDirectory(prefix: "OMNASP1009-mix")
        defer { try? FileManager.default.removeItem(at: directory) }
        let routes = ["front", "back", "omni"]
        var decoded: [[Float]] = []
        for order in [routes, Array(routes.reversed())] {
            let url = directory.appendingPathComponent(order[0] + ".mov")
            let recorder = try EnhancedMicrophoneRecorder(outputURL: url,
                videoSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 160, AVVideoHeightKey: 120],
                metadata: [], expectedAudioRouteIDs: Set(routes))
            let pixels = try makePixelBuffer(width: 160, height: 120)
            let format = try makeVideoFormat(for: pixels)
            recorder.appendVideo(try makeVideoSample(pixelBuffer: pixels, format: format, presentationTimeStamp: .zero))
            for block in 0..<12 {
                for route in order {
                    let amplitude: Float = route == "omni" ? 0.35 : (route == "back" ? 0.2 : 0.08)
                    recorder.appendAudio(try makeStereoAudioSample(
                        presentationTimeStamp: CMTime(value: Int64(block * 1024), timescale: 48_000),
                        sampleRate: 48_000, frameCount: 1024, leftAmplitude: amplitude,
                        rightAmplitude: amplitude * 0.8), routeID: route)
                }
            }
            recorder.appendVideo(try makeVideoSample(pixelBuffer: pixels, format: format,
                presentationTimeStamp: CMTime(value: 8, timescale: 30)))
            _ = try await recorder.finish()
            decoded.append(try await decodedStereoPCM(at: url))
            let attachment = XCTAttachment(data: try Data(contentsOf: url), uniformTypeIdentifier: "com.apple.quicktime-movie")
            attachment.name = "OMNASP1009-mix-callback-order-" + order[0]; attachment.lifetime = .keepAlways; add(attachment)
        }
        XCTAssertEqual(decoded[0].count, decoded[1].count)
        XCTAssertGreaterThan(decoded[0].count, 20_000)
        let count = min(decoded[0].count, decoded[1].count)
        let mse = zip(decoded[0].prefix(count), decoded[1].prefix(count)).reduce(Double.zero) { $0 + pow(Double($1.0 - $1.1), 2) } / Double(count)
        XCTAssertLessThan(sqrt(mse), 0.000_1, "Callback order introduced audible mix discontinuities")
        print("OMNASP1009 callback-order PCM RMSE=\(sqrt(mse)); samples=\(count)")
    }

    private func decodedStereoPCM(at url: URL) async throws -> [Float] {
        let asset = AVURLAsset(url: url)
        let reader = try AVAssetReader(asset: asset)
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        let output = AVAssetReaderTrackOutput(track: try XCTUnwrap(tracks.first), outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false, AVNumberOfChannelsKey: 2])
        reader.add(output); XCTAssertTrue(reader.startReading())
        var decoded: [Float] = []
        while let sample = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(sample) else { continue }
            let length = CMBlockBufferGetDataLength(block)
            var data = [Float](repeating: 0, count: length / MemoryLayout<Float>.size)
            let status = data.withUnsafeMutableBytes { CMBlockBufferCopyDataBytes(block, atOffset: 0,
                dataLength: length, destination: $0.baseAddress!) }
            XCTAssertEqual(status, kCMBlockBufferNoErr); decoded.append(contentsOf: data)
        }
        XCTAssertEqual(reader.status, .completed)
        return decoded
    }

    // AIR18T1004: opt-in physical Bluetooth capture; never substitutes synthetic
    // samples for the connected AirPods input or triggers the camera shutter.
    @MainActor
    func testAIR18T1004ConnectedAirPodsWritesPlayableAudio() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SHOTGUIDE_TEST_CONNECTED_AIRPODS"] == "1",
                          "Requires an explicitly requested physical AirPods recording test")
        #if targetEnvironment(simulator)
        throw XCTSkip("Bluetooth microphone hardware requires a physical iPhone")
        #endif

        // Transfer a bounded, sanitized tail through xcresult when CoreDevice
        // cannot copy the live, growing diagnostics file completely.
        CameraDiagnostics.shared.flush()
        let handle = try FileHandle(forReadingFrom: CameraDiagnostics.shared.logURL)
        let length = try handle.seekToEnd()
        let offset = length > 2_097_152 ? length - 2_097_152 : 0
        try handle.seek(toOffset: offset)
        var tail = try handle.read(upToCount: Int(min(length, 2_097_152))) ?? Data()
        try handle.close()
        if offset > 0, let newline = tail.firstIndex(of: 10) {
            tail = Data(tail.suffix(from: tail.index(after: newline)))
        }
        let log = XCTAttachment(data: CameraPrivacySanitizer.sanitizedDiagnosticLogData(tail),
                                uniformTypeIdentifier: "public.plain-text")
        log.name = "AIR18T1004-before-audio-diagnostics.jsonl"
        log.lifetime = .keepAlways
        add(log)

        let session = AVAudioSession.sharedInstance()
        let recorder = AirPodsTrackRecorder.shared
        try XCTSkipIf(recorder.isActive, "Preserve an existing microphone take")
        try XCTSkipUnless(AVAudioApplication.shared.recordPermission == .granted,
                          "Microphone permission must already be granted; no implicit permission request")
        let savedCategory = session.category
        let savedMode = session.mode
        let savedOptions = session.categoryOptions
        let savedPreferredInput = session.preferredInput
        var report: [String: Any] = ["requested_recording_seconds": 5]
        defer {
            let restorationSteps: [(String, () throws -> Void)] = [
                ("deactivate", { try session.setActive(false, options: [.notifyOthersOnDeactivation]) }),
                ("category", { try session.setCategory(savedCategory, mode: savedMode, options: savedOptions) }),
                ("preferred_input", { try session.setPreferredInput(savedPreferredInput) })
            ]
            var errors: [String] = []
            for (name, restore) in restorationSteps {
                do { try restore() }
                catch { errors.append("\(name): \(error.localizedDescription)") }
            }
            let restored = session.category == savedCategory && session.mode == savedMode
                && session.categoryOptions == savedOptions
                && session.preferredInput?.uid == savedPreferredInput?.uid
            report["test_session_configuration_restored"] = restored
            XCTAssertTrue(restored, "Restore the audio configuration before this opt-in probe")
            if !errors.isEmpty {
                report["test_session_restore_errors"] = errors
                XCTFail("Audio probe cleanup failed: \(errors.joined(separator: "; "))")
            }
            if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
                let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.json")
                attachment.name = "AIR18T1004-hardware-readback"
                attachment.lifetime = .keepAlways
                add(attachment)
            }
        }
        try session.setCategory(.playAndRecord, mode: .videoRecording, options: [.allowBluetoothHFP])
        try session.setActive(true)
        var inputs = session.availableInputs ?? []
        var inputDiscoveryPollCount = 0
        // Bluetooth input discovery can finish after activation. This bounded
        // fixture wait never substitutes a built-in microphone for AirPods.
        while !inputs.contains(where: {
            ($0.portType == .bluetoothHFP || $0.portType == .bluetoothLE)
                && $0.portName.localizedCaseInsensitiveContains("AirPods")
        }), inputDiscoveryPollCount < 24 {
            try await Task.sleep(for: .milliseconds(250))
            inputDiscoveryPollCount += 1
            inputs = session.availableInputs ?? []
        }
        report["input_discovery_poll_count"] = inputDiscoveryPollCount
        report["prepared_category"] = session.category.rawValue
        report["prepared_mode"] = session.mode.rawValue
        report["available_inputs"] = inputs.map { port in
            ["port_type": port.portType.rawValue, "channels": port.channels?.count ?? 0,
             "channel_metadata_present": port.channels != nil,
             "is_airpods": port.portName.localizedCaseInsensitiveContains("AirPods")] as [String: Any]
        }
        let bluetooth = inputs.filter { $0.portType == .bluetoothHFP || $0.portType == .bluetoothLE }
        try XCTSkipUnless(bluetooth.contains { $0.portName.localizedCaseInsensitiveContains("AirPods") },
                          "No connected AirPods microphone; connect and wear AirPods before retrying")

        // AIR18T1004: normal camera audio can hide a connected Bluetooth input.
        // Require the production recorder to discover it from that category,
        // instead of preparing an HFP-capable category on its behalf.
        try session.setCategory(.record, mode: .videoRecording, options: [])
        try session.setPreferredInput(nil)
        try session.setActive(true)
        report["recorder_entry_category"] = session.category.rawValue
        report["recorder_entry_options"] = session.categoryOptions.rawValue
        report["recorder_entry_input_types"] = (session.availableInputs ?? []).map { $0.portType.rawValue }
        let directory = try makeTemporaryDirectory(prefix: "AIR18T1004")
        let preparedPreferredInputUID = session.preferredInput?.uid
        let oldLevelHandler = recorder.levelHandler
        let levels = AirPodsHardwareLevelProbe()
        recorder.levelHandler = { role, rms, peak in levels.append(role: role.rawValue, rms: rms, peak: peak) }
        defer {
            if recorder.isActive {
                do {
                    if let failure = try recorder.finish()?.failure {
                        report["early_finish_error"] = failure
                        XCTFail("Audio probe early finish failed: \(failure)")
                    }
                } catch {
                    report["early_finish_error"] = error.localizedDescription
                    XCTFail("Audio probe early finish failed: \(error.localizedDescription)")
                }
            }
            recorder.levelHandler = oldLevelHandler
        }
        let start = try XCTUnwrap(try recorder.startIfAvailable(directory: directory),
                                 "A connected AirPods port must start the production recorder")
        report["start_mode"] = start.mode.rawValue
        report["roles"] = start.roles.map(\.rawValue)
        report["fallback_reason"] = start.fallbackReason ?? "none"
        report["active_bluetooth_route"] = AirPodsTrackRecorder.bluetoothRouteProbeFields()
        let appliedAirPods = try XCTUnwrap(session.currentRoute.inputs.first {
            ($0.portType == .bluetoothHFP || $0.portType == .bluetoothLE)
                && $0.portName.localizedCaseInsensitiveContains("AirPods")
        }, "The applied input must be the connected AirPods, not another Bluetooth microphone")
        let appliedAirPodsUID = appliedAirPods.uid
        try await Task.sleep(for: .seconds(5))
        let take = try XCTUnwrap(try recorder.finish())
        report["take_failure"] = take.failure ?? "none"
        report["level_callbacks"] = levels.snapshot()
        XCTAssertNil(take.failure)
        XCTAssertEqual(session.category, .record)
        XCTAssertEqual(session.mode, .videoRecording)
        XCTAssertEqual(session.categoryOptions, [])
        XCTAssertTrue(session.preferredInput?.uid == preparedPreferredInputUID,
                      "The recorder must restore the previous preferred input")
        XCTAssertFalse(recorder.isActive)
        let airPods = try XCTUnwrap(take.tracks.first { $0.role == .AirPods })
        XCTAssertTrue(airPods.inputUID == appliedAirPodsUID, "Recorded track belongs to the applied AirPods input")
        XCTAssertGreaterThanOrEqual(levels.count(for: "AirPods"), 10)
        var segmentReports: [[String: Any]] = []
        var recordedSeconds = 0.0
        for segment in airPods.segments {
            let file = try AVAudioFile(forReading: segment.fileURL)
            let format = file.processingFormat
            XCTAssertGreaterThan(file.length, 0)
            XCTAssertEqual(file.length, segment.frameCount)
            XCTAssertEqual(format.sampleRate, segment.sampleRate, accuracy: 1)
            let capacity = AVAudioFrameCount(min(file.length, 262_144))
            let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity))
            try file.read(into: buffer)
            let samples = try XCTUnwrap(buffer.floatChannelData)
            var energy = 0.0
            for channel in 0..<Int(format.channelCount) {
                for frame in 0..<Int(buffer.frameLength) {
                    let sample = Double(samples[channel][frame])
                    energy += sample * sample
                }
            }
            let seconds = Double(file.length) / format.sampleRate
            recordedSeconds += seconds
            segmentReports.append(["frame_count": file.length, "sample_rate": format.sampleRate,
                                   "channels": format.channelCount, "seconds": seconds,
                                   "decoded_sample_energy": energy])
            XCTAssertGreaterThan(energy, 0, "Actual Bluetooth audio must contain nonzero samples")
            let attachment = XCTAttachment(contentsOfFile: segment.fileURL)
            attachment.name = "AIR18T1004-AirPods-\(segmentReports.count).caf"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        report["airpods_segments"] = segmentReports
        report["recorded_seconds"] = recordedSeconds
        XCTAssertGreaterThan(recordedSeconds, 2.5)
        XCTAssertLessThan(recordedSeconds, 8)
        // Keep this test's media for failure analysis. User media and Photos are untouched.
    }

    func testIPHAUD914AAlignsIndependentAudioAndVideoClockEpochs() async throws {
        let directory = try makeTemporaryDirectory(prefix: "IPHAUD914A-clock")
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("clock.mov")
        let recorder = try makeRecorder(outputURL: url)
        let pixels = try makePixelBuffer(width: 160, height: 120)
        let format = try makeVideoFormat(for: pixels)

        recorder.appendVideo(try makeVideoSample(
            pixelBuffer: pixels, format: format,
            presentationTimeStamp: CMTime(seconds: 100, preferredTimescale: 48_000)
        ))
        recorder.appendAudio(try makeStereoAudioSample(
            presentationTimeStamp: CMTime(seconds: 101.5, preferredTimescale: 48_000),
            sampleRate: 48_000, frameCount: 4_800,
            leftAmplitude: 0.3, rightAmplitude: 0.3
        ), routeID: "enhanced.front")
        recorder.appendVideo(try makeVideoSample(
            pixelBuffer: pixels, format: format,
            presentationTimeStamp: CMTime(seconds: 100.1, preferredTimescale: 48_000)
        ))

        _ = try await recorder.finish()
        let asset = AVURLAsset(url: url)
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        let video = try XCTUnwrap(videoTracks.first)
        let audio = try XCTUnwrap(audioTracks.first)
        let videoRange = try await video.load(.timeRange)
        let audioRange = try await audio.load(.timeRange)
        XCTAssertLessThanOrEqual(abs(videoRange.start.seconds - audioRange.start.seconds), 0.05)
        XCTAssertLessThanOrEqual(abs(CMTimeRangeGetEnd(videoRange).seconds - CMTimeRangeGetEnd(audioRange).seconds), 0.1)
    }

    func testAudioBeforeFirstVideoAndCrossingEpochDoesNotAbort() async throws {
        let directory = try makeTemporaryDirectory(prefix: "MICEN913A1-epoch")
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("epoch.mov")
        let recorder = try makeRecorder(outputURL: url)
        let pcm = try makeStereoAudioSample(presentationTimeStamp: .zero, sampleRate: 48_000,
                                           frameCount: 1_440, leftAmplitude: 0.3, rightAmplitude: 0.3)
        recorder.appendAudio(pcm, routeID: "front")
        let pixels = try makePixelBuffer(width: 160, height: 120)
        recorder.appendVideo(try makeVideoSample(pixelBuffer: pixels, format: makeVideoFormat(for: pixels),
                                               presentationTimeStamp: CMTime(value: 480, timescale: 48_000)))
        recorder.appendAudio(pcm, routeID: "front")
        _ = try await recorder.finish()
        let audio = try await AVURLAsset(url: url).loadTracks(withMediaType: .audio)
        let range = try await XCTUnwrap(audio.first).load(.timeRange)
        XCTAssertLessThanOrEqual(range.duration.seconds, 0.04)
        XCTAssertGreaterThan(range.duration.seconds, 0.005)
    }

    func testExternalInputReplacesThreeRoutesAndPreservesOppositePhaseStereo() async throws {
        let directory = try makeTemporaryDirectory(prefix: "MICEN913A1-external")
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("external.mov")
        let recorder = try makeRecorder(outputURL: url)
        let pixels = try makePixelBuffer(width: 160, height: 120)
        let format = try makeVideoFormat(for: pixels)
        recorder.appendVideo(try makeVideoSample(pixelBuffer: pixels, format: format, presentationTimeStamp: .zero))
        for route in ["enhanced.front", "enhanced.back", "enhanced.omni"] {
            recorder.appendAudio(try makeStereoAudioSample(presentationTimeStamp: .zero, sampleRate: 48_000,
                frameCount: 960, leftAmplitude: 0.1, rightAmplitude: 0.1), routeID: route)
        }
        recorder.appendAudio(try makeStereoAudioSample(presentationTimeStamp: CMTime(value: 4_800, timescale: 48_000),
            sampleRate: 48_000, frameCount: 4_800, leftAmplitude: 0.5, rightAmplitude: -0.5), routeID: "enhanced.external")
        recorder.appendVideo(try makeVideoSample(pixelBuffer: pixels, format: format,
            presentationTimeStamp: CMTime(value: 5, timescale: 30)))
        _ = try await recorder.finish()
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        let track = try XCTUnwrap(tracks.first)
        let range = try await track.load(.timeRange)
        XCTAssertGreaterThan(range.duration.seconds, 0.17, "A fourth external route must not be discarded")
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false
        ])
        reader.add(output)
        XCTAssertTrue(reader.startReading())
        var channelEnergy: Float = 0
        var downmixEnergy: Float = 0
        while let sample = output.copyNextSampleBuffer() {
            guard CMSampleBufferGetPresentationTimeStamp(sample).seconds >= 0.12,
                  let block = CMSampleBufferGetDataBuffer(sample) else { continue }
            let length = CMBlockBufferGetDataLength(block)
            var values = [Float](repeating: 0, count: length / MemoryLayout<Float>.size)
            let status = values.withUnsafeMutableBytes {
                CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: $0.baseAddress!)
            }
            XCTAssertEqual(status, noErr)
            for index in stride(from: 0, to: values.count - 1, by: 2) {
                channelEnergy += values[index] * values[index] + values[index + 1] * values[index + 1]
                downmixEnergy += pow(values[index] + values[index + 1], 2)
            }
        }
        XCTAssertEqual(reader.status, .completed)
        XCTAssertGreaterThan(channelEnergy, 1, "External stereo must remain audible")
        XCTAssertLessThan(downmixEnergy, channelEnergy * 0.1, "Opposite-phase channels must remain separate")
    }

    func testExistingOutputIsNotOverwritten() throws {
        let directory = try makeTemporaryDirectory(prefix: "MICEN913A1-existing")
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("existing.mov")
        let original = Data("preserve-existing".utf8)
        try original.write(to: url)
        XCTAssertThrowsError(try makeRecorder(outputURL: url))
        XCTAssertEqual(try Data(contentsOf: url), original)
    }

    func testMissingAudioThrowsAndPreservesOutputForRecovery() async throws {
        let directory = try makeTemporaryDirectory(prefix: "MICEN913A1-missing-audio")
        defer { try? FileManager.default.removeItem(at: directory) }
        let outputURL = directory.appendingPathComponent("missing-audio.mov")
        let recorder = try makeRecorder(outputURL: outputURL)
        let pixelBuffer = try makePixelBuffer(width: 160, height: 120)
        let format = try makeVideoFormat(for: pixelBuffer)
        recorder.appendVideo(
            try makeVideoSample(
                pixelBuffer: pixelBuffer,
                format: format,
                presentationTimeStamp: .zero
            )
        )

        do {
            _ = try await recorder.finish()
            XCTFail("finish() must throw when no audio was received")
        } catch {
            let retained = try FileManager.default.contentsOfDirectory(at: directory,
                includingPropertiesForKeys: nil)
            XCTAssertFalse(retained.isEmpty)
        }
    }

    func testStereoPCMResamplesToStereoAACAndPreservesVideoDimensions() async throws {
        let directory = try makeTemporaryDirectory(prefix: "MICEN913A1-stereo")
        defer { try? FileManager.default.removeItem(at: directory) }
        let outputURL = directory.appendingPathComponent("stereo.mov")
        let recorder = try makeRecorder(outputURL: outputURL)
        let pixelBuffer = try makePixelBuffer(width: 160, height: 120)
        let videoFormat = try makeVideoFormat(for: pixelBuffer)

        recorder.appendVideo(
            try makeVideoSample(
                pixelBuffer: pixelBuffer,
                format: videoFormat,
                presentationTimeStamp: .zero
            )
        )
        recorder.appendAudio(
            try makeStereoAudioSample(
                presentationTimeStamp: .zero,
                sampleRate: 44_100,
                frameCount: 441,
                leftAmplitude: 0.35,
                rightAmplitude: 0.2
            ),
            routeID: "front"
        )
        recorder.appendVideo(
            try makeVideoSample(
                pixelBuffer: pixelBuffer,
                format: videoFormat,
                presentationTimeStamp: CMTime(value: 1, timescale: 30)
            )
        )
        recorder.appendAudio(
            try makeStereoAudioSample(
                presentationTimeStamp: CMTime(value: 480, timescale: 48_000),
                sampleRate: 48_000,
                frameCount: 480,
                leftAmplitude: 0.35,
                rightAmplitude: 0.2
            ),
            routeID: "front"
        )

        _ = try await recorder.finish()
        let asset = AVURLAsset(url: outputURL)
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        let videoTrack = try XCTUnwrap(videoTracks.first)
        let audioTrack = try XCTUnwrap(audioTracks.first)
        let naturalSize = try await videoTrack.load(.naturalSize)
        XCTAssertEqual(Int(naturalSize.width.rounded()), 160)
        XCTAssertEqual(Int(naturalSize.height.rounded()), 120)

        let descriptions = try await audioTrack.load(.formatDescriptions)
        let audioDescription = try XCTUnwrap(descriptions.first)
        let stream = try XCTUnwrap(
            CMAudioFormatDescriptionGetStreamBasicDescription(audioDescription)?.pointee
        )
        XCTAssertEqual(stream.mChannelsPerFrame, 2)
        XCTAssertEqual(stream.mFormatID, kAudioFormatMPEG4AAC)
    }

    func testDuplicateRouteBufferIsNotWrittenTwiceAndAvailableRouteFallsBack() async throws {
        let directory = try makeTemporaryDirectory(prefix: "MICEN913A1-duplicate")
        defer { try? FileManager.default.removeItem(at: directory) }
        let outputURL = directory.appendingPathComponent("duplicate.mov")
        let recorder = try makeRecorder(outputURL: outputURL)
        let pixelBuffer = try makePixelBuffer(width: 160, height: 120)
        let videoFormat = try makeVideoFormat(for: pixelBuffer)
        recorder.appendVideo(
            try makeVideoSample(
                pixelBuffer: pixelBuffer,
                format: videoFormat,
                presentationTimeStamp: .zero
            )
        )

        let block = try makeStereoAudioSample(
            presentationTimeStamp: .zero,
            sampleRate: 48_000,
            frameCount: 480,
            leftAmplitude: 0.4,
            rightAmplitude: 0.4
        )
        recorder.appendAudio(block, routeID: "shared")
        recorder.appendAudio(block, routeID: "shared")
        recorder.appendAudio(
            try makeStereoAudioSample(
                presentationTimeStamp: CMTime(value: 480, timescale: 48_000),
                sampleRate: 48_000,
                frameCount: 480,
                leftAmplitude: 0.4,
                rightAmplitude: 0.4
            ),
            routeID: "shared"
        )

        _ = try await recorder.finish()
        let audioTracks = try await AVURLAsset(url: outputURL).loadTracks(withMediaType: .audio)
        let audioTrack = try XCTUnwrap(audioTracks.first)
        let timeRange = try await audioTrack.load(.timeRange)
        XCTAssertEqual(timeRange.duration.seconds, 0.02, accuracy: 0.01)
    }

    func testPauseAppliesOneOffsetToVideoAndAudio() async throws {
        let directory = try makeTemporaryDirectory(prefix: "MICEN913A1-pause")
        defer { try? FileManager.default.removeItem(at: directory) }
        let outputURL = directory.appendingPathComponent("pause.mov")
        let recorder = try makeRecorder(outputURL: outputURL)
        let pixelBuffer = try makePixelBuffer(width: 160, height: 120)
        let videoFormat = try makeVideoFormat(for: pixelBuffer)

        recorder.appendVideo(
            try makeVideoSample(
                pixelBuffer: pixelBuffer,
                format: videoFormat,
                presentationTimeStamp: .zero
            )
        )
        recorder.appendAudio(
            try makeStereoAudioSample(
                presentationTimeStamp: CMTime(value: 480_000, timescale: 48_000),
                sampleRate: 48_000,
                frameCount: 480,
                leftAmplitude: 0.3,
                rightAmplitude: 0.3
            ),
            routeID: "front"
        )

        recorder.setPaused(true)
        recorder.appendVideo(
            try makeVideoSample(
                pixelBuffer: pixelBuffer,
                format: videoFormat,
                presentationTimeStamp: CMTime(value: 1, timescale: 30)
            )
        )
        recorder.appendAudio(
            try makeStereoAudioSample(
                presentationTimeStamp: CMTime(value: 528_000, timescale: 48_000),
                sampleRate: 48_000,
                frameCount: 480,
                leftAmplitude: 0.3,
                rightAmplitude: 0.3
            ),
            routeID: "front"
        )
        recorder.setPaused(false)

        recorder.appendVideo(
            try makeVideoSample(
                pixelBuffer: pixelBuffer,
                format: videoFormat,
                presentationTimeStamp: CMTime(value: 60, timescale: 30)
            )
        )
        recorder.appendAudio(
            try makeStereoAudioSample(
                presentationTimeStamp: CMTime(value: 576_000, timescale: 48_000),
                sampleRate: 48_000,
                frameCount: 480,
                leftAmplitude: 0.3,
                rightAmplitude: 0.3
            ),
            routeID: "front"
        )

        _ = try await recorder.finish()
        let asset = AVURLAsset(url: outputURL)
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        let videoTrack = try XCTUnwrap(videoTracks.first)
        let audioTrack = try XCTUnwrap(audioTracks.first)
        let videoRange = try await videoTrack.load(.timeRange)
        let audioRange = try await audioTrack.load(.timeRange)
        XCTAssertLessThan(videoRange.duration.seconds, 0.2)
        XCTAssertLessThan(audioRange.duration.seconds, 0.05)
        XCTAssertEqual(videoRange.start.seconds, audioRange.start.seconds, accuracy: 0.02)
    }

    func testCancelRemovesPartialOutput() throws {
        let directory = try makeTemporaryDirectory(prefix: "MICEN913A1-cancel")
        defer { try? FileManager.default.removeItem(at: directory) }
        let outputURL = directory.appendingPathComponent("cancel.mov")
        let recorder = try makeRecorder(outputURL: outputURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: outputURL.path) == false)
        recorder.cancel()
        XCTAssertFalse(FileManager.default.fileExists(atPath: outputURL.path))
    }

    private func makeRecorder(outputURL: URL) throws -> EnhancedMicrophoneRecorder {
        try EnhancedMicrophoneRecorder(
            outputURL: outputURL,
            videoSettings: [
                AVVideoCodecKey: AVVideoCodecType.h264,
                AVVideoWidthKey: 160,
                AVVideoHeightKey: 120
            ],
            metadata: []
        )
    }

    private func makeTemporaryDirectory(prefix: String) throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func makePixelBuffer(width: Int, height: Int) throws -> CVPixelBuffer {
        var pixelBuffer: CVPixelBuffer?
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            width,
            height,
            kCVPixelFormatType_32BGRA,
            [
                kCVPixelBufferCGImageCompatibilityKey: true,
                kCVPixelBufferCGBitmapContextCompatibilityKey: true,
                kCVPixelBufferIOSurfacePropertiesKey: [:]
            ] as CFDictionary,
            &pixelBuffer
        )
        guard status == kCVReturnSuccess, let pixelBuffer else {
            throw NSError(domain: "EnhancedMicrophoneRecorderTests", code: Int(status))
        }
        CVPixelBufferLockBaseAddress(pixelBuffer, [])
        if let baseAddress = CVPixelBufferGetBaseAddress(pixelBuffer) {
            memset(baseAddress, 127, CVPixelBufferGetDataSize(pixelBuffer))
        }
        CVPixelBufferUnlockBaseAddress(pixelBuffer, [])
        return pixelBuffer
    }

    private func makeVideoFormat(for pixelBuffer: CVPixelBuffer) throws -> CMVideoFormatDescription {
        var format: CMVideoFormatDescription?
        let status = CMVideoFormatDescriptionCreateForImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: pixelBuffer,
            formatDescriptionOut: &format
        )
        guard status == noErr, let format else {
            throw NSError(domain: "EnhancedMicrophoneRecorderTests", code: Int(status))
        }
        return format
    }

    private func makeVideoSample(
        pixelBuffer: CVPixelBuffer,
        format: CMVideoFormatDescription,
        presentationTimeStamp: CMTime
    ) throws -> CMSampleBuffer {
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: 30),
            presentationTimeStamp: presentationTimeStamp,
            decodeTimeStamp: .invalid
        )
        var sample: CMSampleBuffer?
        let status = CMSampleBufferCreateReadyWithImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: pixelBuffer,
            formatDescription: format,
            sampleTiming: &timing,
            sampleBufferOut: &sample
        )
        guard status == noErr, let sample else {
            throw NSError(domain: "EnhancedMicrophoneRecorderTests", code: Int(status))
        }
        return sample
    }

    private func makeStereoAudioSample(
        presentationTimeStamp: CMTime,
        sampleRate: Double,
        frameCount: Int,
        leftAmplitude: Float,
        rightAmplitude: Float,
        overrideSamples: [Float]? = nil
    ) throws -> CMSampleBuffer {
        var asbd = AudioStreamBasicDescription(
            mSampleRate: sampleRate,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagsNativeFloatPacked,
            mBytesPerPacket: UInt32(MemoryLayout<Float>.size * 2),
            mFramesPerPacket: 1,
            mBytesPerFrame: UInt32(MemoryLayout<Float>.size * 2),
            mChannelsPerFrame: 2,
            mBitsPerChannel: 32,
            mReserved: 0
        )
        var format: CMAudioFormatDescription?
        var status = CMAudioFormatDescriptionCreate(
            allocator: kCFAllocatorDefault,
            asbd: &asbd,
            layoutSize: 0,
            layout: nil,
            magicCookieSize: 0,
            magicCookie: nil,
            extensions: nil,
            formatDescriptionOut: &format
        )
        guard status == noErr, let format else {
            throw NSError(domain: "EnhancedMicrophoneRecorderTests", code: Int(status))
        }

        var samples = overrideSamples ?? [Float](repeating: 0, count: frameCount * 2)
        XCTAssertEqual(samples.count, frameCount * 2)
        if overrideSamples == nil {
            for frame in 0..<frameCount {
                let phase = Float(2 * Double.pi * 440 * Double(frame) / sampleRate)
                samples[frame * 2] = sin(phase) * leftAmplitude
                samples[frame * 2 + 1] = sin(phase) * rightAmplitude
            }
        }
        let data = samples.withUnsafeBytes { Data($0) }
        var blockBuffer: CMBlockBuffer?
        status = CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault,
            memoryBlock: nil,
            blockLength: data.count,
            blockAllocator: kCFAllocatorDefault,
            customBlockSource: nil,
            offsetToData: 0,
            dataLength: data.count,
            flags: 0,
            blockBufferOut: &blockBuffer
        )
        guard status == kCMBlockBufferNoErr, let blockBuffer else {
            throw NSError(domain: "EnhancedMicrophoneRecorderTests", code: Int(status))
        }
        status = try data.withUnsafeBytes { bytes in
            guard let source = bytes.baseAddress else {
                throw NSError(domain: "EnhancedMicrophoneRecorderTests", code: -1)
            }
            return CMBlockBufferReplaceDataBytes(
                with: source,
                blockBuffer: blockBuffer,
                offsetIntoDestination: 0,
                dataLength: data.count
            )
        }
        guard status == kCMBlockBufferNoErr else {
            throw NSError(domain: "EnhancedMicrophoneRecorderTests", code: Int(status))
        }

        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: CMTimeScale(sampleRate)),
            presentationTimeStamp: presentationTimeStamp,
            decodeTimeStamp: .invalid
        )
        var sample: CMSampleBuffer?
        var sampleSize = MemoryLayout<Float>.size * 2
        status = CMSampleBufferCreateReady(
            allocator: kCFAllocatorDefault,
            dataBuffer: blockBuffer,
            formatDescription: format,
            sampleCount: frameCount,
            sampleTimingEntryCount: 1,
            sampleTimingArray: &timing,
            sampleSizeEntryCount: 1,
            sampleSizeArray: &sampleSize,
            sampleBufferOut: &sample
        )
        guard status == noErr, let sample else {
            throw NSError(domain: "EnhancedMicrophoneRecorderTests", code: Int(status))
        }
        return sample
    }
}

private final class AirPodsHardwareLevelProbe: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: [String: Double]] = [:]

    func append(role: String, rms: Float, peak: Float) {
        lock.lock(); defer { lock.unlock() }
        let old = values[role] ?? ["callbacks": 0, "maximum_rms_db": -160, "maximum_peak_db": -160]
        values[role] = ["callbacks": old["callbacks", default: 0] + 1,
                        "maximum_rms_db": max(old["maximum_rms_db", default: -160], Double(rms)),
                        "maximum_peak_db": max(old["maximum_peak_db", default: -160], Double(peak))]
    }

    func count(for role: String) -> Double { snapshot()[role]?["callbacks"] ?? 0 }

    func snapshot() -> [String: [String: Double]] {
        lock.lock(); defer { lock.unlock() }
        return values
    }
}
