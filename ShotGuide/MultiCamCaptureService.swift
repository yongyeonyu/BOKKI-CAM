@preconcurrency import AVFoundation
import CoreMedia
import Foundation

/// A capability snapshot for the public AVCaptureMultiCamSession surface.
/// The report deliberately distinguishes device support from runtime readiness:
/// an MDM restriction, missing permissions, or an unavailable audio route can
/// make a supported device unusable for a particular take.
struct DualCaptureCapabilityReport: Codable, Equatable, Sendable {
    let isSupported: Bool
    let frontCameraID: String?
    let backCameraID: String?
    let frontCameraName: String?
    let backCameraName: String?
    let supportsAudio: Bool
    let supportsIndependentVideoOutputs: Bool
    let hardwareCost: Float?
    let systemPressureCost: Float?
    let reason: String?

    static func unavailable(_ reason: String) -> DualCaptureCapabilityReport {
        DualCaptureCapabilityReport(
            isSupported: false,
            frontCameraID: nil,
            backCameraID: nil,
            frontCameraName: nil,
            backCameraName: nil,
            supportsAudio: false,
            supportsIndependentVideoOutputs: false,
            hardwareCost: nil,
            systemPressureCost: nil,
            reason: reason
        )
    }
}

enum DualCapturePreviewLayout: String, Codable, Sendable {
    case frontMain
    case backMain
}

/// The two video resources share a common AVAssetWriter epoch. Audio is also
/// written to a separate m4a resource; public iOS APIs expose the selected
/// aggregate input route, not individually addressable microphone capsules.
struct DualCaptureSyncManifest: Codable, Equatable, Sendable {
    let commonStartSeconds: Double
    let frontFirstSampleSeconds: Double
    let backFirstSampleSeconds: Double
    let audioFirstSampleSeconds: Double?
    let frontFrameCount: Int
    let backFrameCount: Int
    let audioSampleCount: Int
    let frontVideoURL: URL
    let backVideoURL: URL
    let audioURL: URL?

    var frontOffsetSeconds: Double {
        frontFirstSampleSeconds - commonStartSeconds
    }

    var backOffsetSeconds: Double {
        backFirstSampleSeconds - commonStartSeconds
    }
}

struct DualCaptureTake: Equatable, Sendable {
    let frontVideoURL: URL
    let backVideoURL: URL
    let audioURL: URL?
    let manifest: DualCaptureSyncManifest
}

/// A small, deterministic policy used before touching AVCaptureMultiCamSession.
/// Keeping this pure makes support decisions testable in the simulator.
enum DualCaptureSupportPolicy {
    static func evaluate(
        isMultiCamSupported: Bool,
        hasFrontCamera: Bool,
        hasBackCamera: Bool,
        canAddIndependentOutputs: Bool,
        supportsAudio: Bool,
        hardwareCost: Float?,
        systemPressureCost: Float?
    ) -> DualCaptureCapabilityReport {
        guard isMultiCamSupported else { return .unavailable("이 기기는 멀티캠을 지원하지 않습니다.") }
        guard hasFrontCamera && hasBackCamera else { return .unavailable("전면과 후면 카메라가 모두 필요합니다.") }
        guard canAddIndependentOutputs else { return .unavailable("동시 영상 출력을 구성할 수 없습니다.") }
        guard hardwareCost.map({ $0 <= 1.0 }) ?? true else {
            return .unavailable("카메라 하드웨어 비용이 한도를 초과합니다.")
        }
        guard systemPressureCost.map({ $0 <= 1.0 }) ?? true else {
            return .unavailable("현재 시스템 압력으로 멀티캠을 시작할 수 없습니다.")
        }
        return DualCaptureCapabilityReport(
            isSupported: true,
            frontCameraID: nil,
            backCameraID: nil,
            frontCameraName: nil,
            backCameraName: nil,
            supportsAudio: supportsAudio,
            supportsIndependentVideoOutputs: true,
            hardwareCost: hardwareCost,
            systemPressureCost: systemPressureCost,
            reason: supportsAudio ? nil : "마이크 없이 영상만 사용할 수 있습니다."
        )
    }
}

struct DualCaptureDeviceDescriptor: Equatable, Sendable {
    enum Position: String, Sendable {
        case front
        case back
        case unspecified
    }

    let id: String
    let position: Position
    let deviceType: String
    let isVirtual: Bool
}

struct DualCaptureDevicePairSelection: Equatable, Sendable {
    let frontID: String
    let backID: String
}

/// Selects only a pair Apple explicitly lists as valid for simultaneous use.
/// The preference for physical wide cameras keeps the initial graph cost low,
/// while still admitting the Ultra Wide Center Stage camera used by iPad.
enum DualCaptureDevicePairSelector {
    static func select(
        from supportedSets: [[DualCaptureDeviceDescriptor]]
    ) -> DualCaptureDevicePairSelection? {
        var candidates: [(selection: DualCaptureDevicePairSelection, score: Int)] = []
        for set in supportedSets {
            let fronts = set.filter { $0.position == .front }
            let backs = set.filter { $0.position == .back }
            for front in fronts {
                for back in backs {
                    candidates.append((
                        DualCaptureDevicePairSelection(frontID: front.id, backID: back.id),
                        rank(front) + rank(back)
                    ))
                }
            }
        }
        return candidates.min {
            if $0.score != $1.score { return $0.score < $1.score }
            if $0.selection.frontID != $1.selection.frontID {
                return $0.selection.frontID < $1.selection.frontID
            }
            return $0.selection.backID < $1.selection.backID
        }?.selection
    }

    private static func rank(_ device: DualCaptureDeviceDescriptor) -> Int {
        let virtualPenalty = device.isVirtual ? 100 : 0
        let typeRank: Int
        switch device.deviceType {
        case AVCaptureDevice.DeviceType.builtInWideAngleCamera.rawValue:
            typeRank = 0
        case AVCaptureDevice.DeviceType.builtInUltraWideCamera.rawValue:
            typeRank = 1
        case AVCaptureDevice.DeviceType.builtInTrueDepthCamera.rawValue:
            typeRank = 2
        case AVCaptureDevice.DeviceType.builtInTelephotoCamera.rawValue:
            typeRank = 3
        default:
            typeRank = 10
        }
        return virtualPenalty + typeRank
    }
}

private enum DualCaptureCameraSide: Sendable {
    case front
    case back
}

/// The recorder receives both camera streams and the public aggregate audio
/// route. It waits for the first sample from each stream, then starts all
/// writers at the earliest source timestamp. This preserves the initial frame
/// relationship without inventing timestamps or using private sensor APIs.
private final class DualCaptureRecordingCoordinator: @unchecked Sendable {
    private let lock = NSLock()
    private let frontURL: URL
    private let backURL: URL
    private let audioURL: URL?
    private let includeAudio: Bool
    private var frontWriter: AVAssetWriter?
    private var backWriter: AVAssetWriter?
    private var audioWriter: AVAssetWriter?
    private var frontInput: AVAssetWriterInput?
    private var backInput: AVAssetWriterInput?
    private var frontAudioInput: AVAssetWriterInput?
    private var backAudioInput: AVAssetWriterInput?
    private var audioInput: AVAssetWriterInput?
    private var frontFirst: CMTime?
    private var backFirst: CMTime?
    private var audioFirst: CMTime?
    private var commonStart: CMTime?
    private var frontPending: [CMSampleBuffer] = []
    private var backPending: [CMSampleBuffer] = []
    private var audioPending: [CMSampleBuffer] = []
    private var frontCount = 0
    private var backCount = 0
    private var audioCount = 0
    private var didStart = false
    private var didFinish = false

    init(frontURL: URL, backURL: URL, audioURL: URL?, includeAudio: Bool) {
        self.frontURL = frontURL
        self.backURL = backURL
        self.audioURL = audioURL
        self.includeAudio = includeAudio
    }

    func appendVideo(_ sampleBuffer: CMSampleBuffer, side: DualCaptureCameraSide) {
        lock.lock()
        defer { lock.unlock() }
        guard !didFinish, let timestamp = sampleTimestamp(sampleBuffer) else { return }
        switch side {
        case .front:
            if frontFirst == nil {
                frontFirst = timestamp
                CameraDiagnostics.shared.record("multicam_first_video_sample", fields: [
                    "side": "front",
                    "pts_seconds": String(timestamp.seconds)
                ])
            }
            if !didStart { frontPending.append(sampleBuffer) }
            else { append(sampleBuffer, to: frontInput) }
            frontCount += 1
        case .back:
            if backFirst == nil {
                backFirst = timestamp
                CameraDiagnostics.shared.record("multicam_first_video_sample", fields: [
                    "side": "back",
                    "pts_seconds": String(timestamp.seconds)
                ])
            }
            if !didStart { backPending.append(sampleBuffer) }
            else { append(sampleBuffer, to: backInput) }
            backCount += 1
        }
        startIfReadyLocked()
    }

    func appendAudio(_ sampleBuffer: CMSampleBuffer) {
        lock.lock()
        defer { lock.unlock() }
        guard !didFinish, includeAudio, let timestamp = sampleTimestamp(sampleBuffer) else { return }
        if audioFirst == nil {
            audioFirst = timestamp
            CameraDiagnostics.shared.record("multicam_first_audio_sample", fields: [
                "pts_seconds": String(timestamp.seconds)
            ])
        }
        if !didStart { audioPending.append(sampleBuffer) }
        else {
            append(sampleBuffer, to: frontAudioInput)
            append(sampleBuffer, to: backAudioInput)
            append(sampleBuffer, to: audioInput)
        }
        audioCount += 1
        startIfReadyLocked()
    }

    func finish() async throws -> DualCaptureSyncManifest {
        try await withCheckedThrowingContinuation { continuation in
            lock.lock()
            guard !didFinish else {
                lock.unlock()
                continuation.resume(throwing: CaptureError.captureFailed("멀티캠 녹화가 이미 종료되었습니다."))
                return
            }
            didFinish = true
            guard didStart, let commonStart, let frontFirst, let backFirst else {
                lock.unlock()
                continuation.resume(throwing: CaptureError.captureFailed("멀티캠의 양쪽 첫 프레임을 받지 못했습니다."))
                return
            }
            [frontInput, backInput, frontAudioInput, backAudioInput, audioInput]
                .compactMap { $0 }
                .forEach { $0.markAsFinished() }
            let writers = [frontWriter, backWriter, audioWriter].compactMap { $0 }
            let frontCount = self.frontCount
            let backCount = self.backCount
            let audioCount = self.audioCount
            let audioFirst = self.audioFirst
            self.frontWriter = nil
            self.backWriter = nil
            self.audioWriter = nil
            lock.unlock()

            let group = DispatchGroup()
            for writer in writers {
                group.enter()
                writer.finishWriting { group.leave() }
            }
            group.notify(queue: .global(qos: .userInitiated)) {
                let failed = writers.first { $0.status == .failed }
                if let error = failed?.error {
                    CameraDiagnostics.shared.record(error: error, event: "multicam_writer_finish_failed")
                    continuation.resume(throwing: error)
                    return
                }
                CameraDiagnostics.shared.record("multicam_recording_finished", fields: [
                    "common_start_seconds": String(commonStart.seconds),
                    "front_first_seconds": String(frontFirst.seconds),
                    "back_first_seconds": String(backFirst.seconds),
                    "audio_first_seconds": audioFirst.map { String($0.seconds) } ?? "none",
                    "front_frame_count": String(frontCount),
                    "back_frame_count": String(backCount),
                    "audio_sample_count": String(audioCount)
                ])
                continuation.resume(returning: DualCaptureSyncManifest(
                    commonStartSeconds: commonStart.seconds,
                    frontFirstSampleSeconds: frontFirst.seconds,
                    backFirstSampleSeconds: backFirst.seconds,
                    audioFirstSampleSeconds: audioFirst?.seconds,
                    frontFrameCount: frontCount,
                    backFrameCount: backCount,
                    audioSampleCount: audioCount,
                    frontVideoURL: self.frontURL,
                    backVideoURL: self.backURL,
                    audioURL: self.audioURL
                ))
            }
        }
    }

    private func startIfReadyLocked() {
        guard !didStart, let frontFirst, let backFirst else { return }
        if includeAudio && audioFirst == nil { return }
        guard let frontSample = frontPending.first,
              let backSample = backPending.first,
              let frontFormat = CMSampleBufferGetFormatDescription(frontSample),
              let backFormat = CMSampleBufferGetFormatDescription(backSample) else { return }
        do {
            let frontWriter = try AVAssetWriter(outputURL: frontURL, fileType: .mov)
            let backWriter = try AVAssetWriter(outputURL: backURL, fileType: .mov)
            let frontInput = AVAssetWriterInput(
                mediaType: .video,
                outputSettings: videoSettings(for: frontFormat),
                sourceFormatHint: frontFormat
            )
            let backInput = AVAssetWriterInput(
                mediaType: .video,
                outputSettings: videoSettings(for: backFormat),
                sourceFormatHint: backFormat
            )
            frontInput.expectsMediaDataInRealTime = true
            backInput.expectsMediaDataInRealTime = true
            guard frontWriter.canAdd(frontInput), backWriter.canAdd(backInput) else { return }
            frontWriter.add(frontInput)
            backWriter.add(backInput)

            var audioWriter: AVAssetWriter?
            var frontAudioInput: AVAssetWriterInput?
            var backAudioInput: AVAssetWriterInput?
            var audioInput: AVAssetWriterInput?
            if includeAudio, let audioURL, let audioSample = audioPending.first,
               let audioFormat = CMSampleBufferGetFormatDescription(audioSample) {
                let writer = try AVAssetWriter(outputURL: audioURL, fileType: .m4a)
                let settings = Self.audioSettings(for: audioFormat)
                let frontAudio = AVAssetWriterInput(mediaType: .audio, outputSettings: settings, sourceFormatHint: audioFormat)
                let backAudio = AVAssetWriterInput(mediaType: .audio, outputSettings: settings, sourceFormatHint: audioFormat)
                let standaloneAudio = AVAssetWriterInput(mediaType: .audio, outputSettings: settings, sourceFormatHint: audioFormat)
                [frontAudio, backAudio, standaloneAudio].forEach { $0.expectsMediaDataInRealTime = true }
                guard writer.canAdd(standaloneAudio) else { return }
                guard frontWriter.canAdd(frontAudio), backWriter.canAdd(backAudio) else { return }
                frontWriter.add(frontAudio)
                backWriter.add(backAudio)
                writer.add(standaloneAudio)
                audioWriter = writer
                frontAudioInput = frontAudio
                backAudioInput = backAudio
                audioInput = standaloneAudio
            }

            let epoch = max(frontFirst, backFirst, audioFirst ?? frontFirst)
            guard frontWriter.startWriting(), backWriter.startWriting() else { return }
            if let audioWriter, !audioWriter.startWriting() { return }
            frontWriter.startSession(atSourceTime: epoch)
            backWriter.startSession(atSourceTime: epoch)
            audioWriter?.startSession(atSourceTime: epoch)
            self.frontWriter = frontWriter
            self.backWriter = backWriter
            self.audioWriter = audioWriter
            self.frontInput = frontInput
            self.backInput = backInput
            self.frontAudioInput = frontAudioInput
            self.backAudioInput = backAudioInput
            self.audioInput = audioInput
            commonStart = epoch
            didStart = true
            frontPending.forEach { appendIfAtOrAfterEpoch($0, to: self.frontInput, epoch: epoch) }
            backPending.forEach { appendIfAtOrAfterEpoch($0, to: self.backInput, epoch: epoch) }
            audioPending.forEach {
                appendIfAtOrAfterEpoch($0, to: self.frontAudioInput, epoch: epoch)
                appendIfAtOrAfterEpoch($0, to: self.backAudioInput, epoch: epoch)
                appendIfAtOrAfterEpoch($0, to: self.audioInput, epoch: epoch)
            }
            frontPending.removeAll(keepingCapacity: false)
            backPending.removeAll(keepingCapacity: false)
            audioPending.removeAll(keepingCapacity: false)
        } catch {
            CameraDiagnostics.shared.record(error: error, event: "multicam_writer_start_failed")
        }
    }

    private func append(_ sampleBuffer: CMSampleBuffer, to input: AVAssetWriterInput?) {
        guard let input, input.isReadyForMoreMediaData else { return }
        _ = input.append(sampleBuffer)
    }

    private func appendIfAtOrAfterEpoch(
        _ sampleBuffer: CMSampleBuffer,
        to input: AVAssetWriterInput?,
        epoch: CMTime
    ) {
        guard let timestamp = sampleTimestamp(sampleBuffer), timestamp >= epoch else { return }
        append(sampleBuffer, to: input)
    }

    private func sampleTimestamp(_ sampleBuffer: CMSampleBuffer) -> CMTime? {
        let timestamp = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        return timestamp.isNumeric ? timestamp : nil
    }

    private func videoSettings(for format: CMFormatDescription) -> [String: Any] {
        let dimensions = CMVideoFormatDescriptionGetDimensions(format)
        return [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: Int(dimensions.width),
            AVVideoHeightKey: Int(dimensions.height),
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: Int(max(2_000_000, dimensions.width * dimensions.height * 5)),
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel
            ]
        ]
    }

    private static func audioSettings(for format: CMFormatDescription) -> [String: Any] {
        let streamDescription = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee
        return [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: streamDescription?.mSampleRate ?? 44_100,
            AVNumberOfChannelsKey: Int(streamDescription?.mChannelsPerFrame ?? 1),
            AVEncoderBitRateKey: 128_000
        ]
    }
}

private final class DualCaptureSampleBufferDelegate: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureAudioDataOutputSampleBufferDelegate {
    let side: DualCaptureCameraSide?
    let recorder: DualCaptureRecordingCoordinator

    init(side: DualCaptureCameraSide?, recorder: DualCaptureRecordingCoordinator) {
        self.side = side
        self.recorder = recorder
    }

    func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        if let side { recorder.appendVideo(sampleBuffer, side: side) }
        else { recorder.appendAudio(sampleBuffer) }
    }
}

/// Public-API front/rear capture service. It is intentionally separate from
/// CameraCaptureService so single-camera mode keeps its existing graph and
/// lifecycle. The UI can opt into this service only after checking the report.
actor MultiCamCaptureService {
    nonisolated let session: AVCaptureMultiCamSession

    private let frontOutput = AVCaptureVideoDataOutput()
    private let backOutput = AVCaptureVideoDataOutput()
    private let audioOutput = AVCaptureAudioDataOutput()
    private let frontQueue = DispatchQueue(label: "com.taption.shotguide.multicam.front")
    private let backQueue = DispatchQueue(label: "com.taption.shotguide.multicam.back")
    private let audioQueue = DispatchQueue(label: "com.taption.shotguide.multicam.audio")
    private var frontInput: AVCaptureDeviceInput?
    private var backInput: AVCaptureDeviceInput?
    private var audioInput: AVCaptureDeviceInput?
    private var delegates: [DualCaptureSampleBufferDelegate] = []
    private var recorder: DualCaptureRecordingCoordinator?
    private var configured = false
    private var isRecording = false

    init() {
        session = AVCaptureMultiCamSession()
    }

    func capabilityReport() -> DualCaptureCapabilityReport {
        let discovery = discoverCameraPair()
        let front = frontInput?.device ?? discovery.front
        let back = backInput?.device ?? discovery.back
        let canAddOutputs = (front != nil && back != nil)
            && (configured || (session.canAddOutput(frontOutput) && session.canAddOutput(backOutput)))
        let base = DualCaptureSupportPolicy.evaluate(
            isMultiCamSupported: AVCaptureMultiCamSession.isMultiCamSupported,
            hasFrontCamera: discovery.devices.contains { $0.position == .front },
            hasBackCamera: discovery.devices.contains { $0.position == .back },
            canAddIndependentOutputs: canAddOutputs,
            supportsAudio: AVCaptureDevice.default(for: .audio) != nil,
            hardwareCost: configured ? session.hardwareCost : nil,
            systemPressureCost: configured ? session.systemPressureCost : nil
        )
        let report = base.isSupported ? DualCaptureCapabilityReport(
            isSupported: true,
            frontCameraID: front?.uniqueID,
            backCameraID: back?.uniqueID,
            frontCameraName: front?.localizedName,
            backCameraName: back?.localizedName,
            supportsAudio: base.supportsAudio,
            supportsIndependentVideoOutputs: true,
            hardwareCost: session.hardwareCost,
            systemPressureCost: session.systemPressureCost,
            reason: base.reason
        ) : base
        CameraDiagnostics.shared.record("multicam_capability_report", fields: [
            "is_multicam_supported": String(AVCaptureMultiCamSession.isMultiCamSupported),
            "is_supported": String(report.isSupported),
            "reason": report.reason ?? "none",
            "discovered_devices": discovery.deviceSummary,
            "supported_device_sets": discovery.supportedSetSummary,
            "selected_front": front.map(Self.deviceSummary) ?? "none",
            "selected_back": back.map(Self.deviceSummary) ?? "none",
            "hardware_cost": configured ? String(session.hardwareCost) : "not_configured",
            "system_pressure_cost": configured ? String(session.systemPressureCost) : "not_configured"
        ])
        return report
    }

    func start() async throws -> DualCaptureCapabilityReport {
        CameraDiagnostics.shared.record("multicam_start_requested", fields: [
            "is_multicam_supported": String(AVCaptureMultiCamSession.isMultiCamSupported)
        ])
        guard AVCaptureMultiCamSession.isMultiCamSupported else {
            throw CaptureError.unsupported("이 기기는 멀티캠을 지원하지 않습니다.")
        }
        try await requestAuthorization()
        do {
            try configureIfNeeded()
        } catch {
            CameraDiagnostics.shared.record(error: error, event: "multicam_configuration_failed")
            throw error
        }
        let report = capabilityReport()
        guard report.isSupported else {
            throw CaptureError.unsupported(report.reason ?? "멀티캠 비용 한도를 초과했습니다.")
        }
        if !session.isRunning { session.startRunning() }
        guard session.isRunning else {
            let error = CaptureError.configurationFailed(
                "MultiCam 세션이 시작되지 않았습니다. 하드웨어 비용 \(session.hardwareCost), 시스템 압력 \(session.systemPressureCost)."
            )
            CameraDiagnostics.shared.record(error: error, event: "multicam_session_start_failed", fields: [
                "hardware_cost": String(session.hardwareCost),
                "system_pressure_cost": String(session.systemPressureCost)
            ])
            throw error
        }
        CameraDiagnostics.shared.record("multicam_session_started", fields: [
            "front_camera": frontInput.map { Self.deviceSummary($0.device) } ?? "none",
            "back_camera": backInput.map { Self.deviceSummary($0.device) } ?? "none",
            "audio_enabled": String(audioInput != nil),
            "hardware_cost": String(session.hardwareCost),
            "system_pressure_cost": String(session.systemPressureCost)
        ])
        return report
    }

    func stop() async throws {
        if isRecording { _ = try await stopRecording() }
        if session.isRunning { session.stopRunning() }
        CameraDiagnostics.shared.record("multicam_session_stopped")
    }

    func startRecording() throws -> (frontVideoURL: URL, backVideoURL: URL, audioURL: URL?) {
        guard configured, session.isRunning else { throw CaptureError.notConfigured }
        guard !isRecording else { throw CaptureError.alreadyRecording }
        let includeAudio = audioInput != nil
        let takeDirectory = try makeTakeDirectory()
        let frontURL = takeDirectory.appendingPathComponent("front.mov")
        let backURL = takeDirectory.appendingPathComponent("back.mov")
        let audioURL = includeAudio
            ? takeDirectory.appendingPathComponent("microphone.m4a")
            : nil
        let recorder = DualCaptureRecordingCoordinator(
            frontURL: frontURL,
            backURL: backURL,
            audioURL: audioURL,
            includeAudio: includeAudio
        )
        self.recorder = recorder
        let frontDelegate = DualCaptureSampleBufferDelegate(side: .front, recorder: recorder)
        let backDelegate = DualCaptureSampleBufferDelegate(side: .back, recorder: recorder)
        let audioDelegate = DualCaptureSampleBufferDelegate(side: nil, recorder: recorder)
        delegates = [frontDelegate, backDelegate, audioDelegate]
        frontOutput.setSampleBufferDelegate(frontDelegate, queue: frontQueue)
        backOutput.setSampleBufferDelegate(backDelegate, queue: backQueue)
        audioOutput.setSampleBufferDelegate(audioDelegate, queue: audioQueue)
        isRecording = true
        CameraDiagnostics.shared.record("multicam_recording_started", fields: [
            "audio_enabled": String(includeAudio),
            "front_camera_id": frontInput?.device.uniqueID ?? "none",
            "back_camera_id": backInput?.device.uniqueID ?? "none"
        ])
        return (frontURL, backURL, audioURL)
    }

    func stopRecording() async throws -> DualCaptureTake {
        guard isRecording, let recorder else { throw CaptureError.notRecording }
        isRecording = false
        frontOutput.setSampleBufferDelegate(nil, queue: nil)
        backOutput.setSampleBufferDelegate(nil, queue: nil)
        audioOutput.setSampleBufferDelegate(nil, queue: nil)
        let manifest = try await recorder.finish()
        let manifestData = try JSONEncoder().encode(manifest)
        try manifestData.write(
            to: manifest.frontVideoURL.deletingLastPathComponent().appendingPathComponent("sync.json"),
            options: .atomic
        )
        self.recorder = nil
        delegates.removeAll()
        return DualCaptureTake(
            frontVideoURL: manifest.frontVideoURL,
            backVideoURL: manifest.backVideoURL,
            audioURL: manifest.audioURL,
            manifest: manifest
        )
    }

    private func requestAuthorization() async throws {
        var videoStatus = AVCaptureDevice.authorizationStatus(for: .video)
        if videoStatus == .notDetermined {
            let granted = await AVCaptureDevice.requestAccess(for: .video)
            videoStatus = granted ? .authorized : .denied
        }
        CameraDiagnostics.shared.record("multicam_video_authorization", fields: [
            "status": Self.authorizationName(videoStatus)
        ])
        switch videoStatus {
        case .authorized:
            break
        case .restricted:
            throw CaptureError.cameraRestricted
        case .denied, .notDetermined:
            throw CaptureError.cameraDenied
        @unknown default:
            throw CaptureError.cameraDenied
        }

        guard AVCaptureDevice.default(for: .audio) != nil else {
            CameraDiagnostics.shared.record("multicam_audio_authorization", fields: [
                "status": "no_audio_device"
            ])
            return
        }
        var audioStatus = AVCaptureDevice.authorizationStatus(for: .audio)
        if audioStatus == .notDetermined {
            let granted = await AVCaptureDevice.requestAccess(for: .audio)
            audioStatus = granted ? .authorized : .denied
        }
        CameraDiagnostics.shared.record("multicam_audio_authorization", fields: [
            "status": Self.authorizationName(audioStatus)
        ])
    }

    private func configureIfNeeded() throws {
        guard !configured else { return }
        let discovery = discoverCameraPair()
        guard let front = discovery.front, let back = discovery.back else {
            throw CaptureError.unsupported(
                "이 iPad에서 Apple이 허용한 전·후면 MultiCam 조합을 찾지 못했습니다."
            )
        }
        try ensureMultiCamFormat(on: front)
        try ensureMultiCamFormat(on: back)
        let frontInput = try AVCaptureDeviceInput(device: front)
        let backInput = try AVCaptureDeviceInput(device: back)
        session.beginConfiguration()
        var succeeded = false
        defer {
            if !succeeded {
                if session.outputs.contains(where: { $0 === audioOutput }) { session.removeOutput(audioOutput) }
                if session.outputs.contains(where: { $0 === frontOutput }) { session.removeOutput(frontOutput) }
                if session.outputs.contains(where: { $0 === backOutput }) { session.removeOutput(backOutput) }
                if session.inputs.contains(where: { $0 === frontInput }) { session.removeInput(frontInput) }
                if session.inputs.contains(where: { $0 === backInput }) { session.removeInput(backInput) }
                if let audioInput, session.inputs.contains(where: { $0 === audioInput }) {
                    session.removeInput(audioInput)
                }
                self.audioInput = nil
            }
            session.commitConfiguration()
        }

        let canAddFrontInput = session.canAddInput(frontInput)
        let canAddBackInput = session.canAddInput(backInput)
        let canAddFrontOutput = session.canAddOutput(frontOutput)
        let canAddBackOutput = session.canAddOutput(backOutput)
        CameraDiagnostics.shared.record("multicam_graph_preflight", fields: [
            "front_device": Self.deviceSummary(front),
            "back_device": Self.deviceSummary(back),
            "can_add_front_input": String(canAddFrontInput),
            "can_add_back_input": String(canAddBackInput),
            "can_add_front_output": String(canAddFrontOutput),
            "can_add_back_output": String(canAddBackOutput)
        ])
        guard canAddFrontInput, canAddBackInput, canAddFrontOutput, canAddBackOutput else {
            throw CaptureError.unsupported("전면·후면 멀티캠 그래프를 구성할 수 없습니다.")
        }
        session.addInputWithNoConnections(frontInput)
        session.addInputWithNoConnections(backInput)
        session.addOutputWithNoConnections(frontOutput)
        session.addOutputWithNoConnections(backOutput)
        try addVideoConnection(input: frontInput, output: frontOutput)
        try addVideoConnection(input: backInput, output: backOutput)

        if AVCaptureDevice.authorizationStatus(for: .audio) == .authorized,
           let audioDevice = AVCaptureDevice.default(for: .audio),
           let audioInput = try? AVCaptureDeviceInput(device: audioDevice),
           session.canAddInput(audioInput), session.canAddOutput(audioOutput) {
            session.addInputWithNoConnections(audioInput)
            session.addOutputWithNoConnections(audioOutput)
            if let port = audioInput.ports.first(where: { $0.mediaType == .audio }) {
                let connection = AVCaptureConnection(inputPorts: [port], output: audioOutput)
                if session.canAddConnection(connection) {
                    session.addConnection(connection)
                    self.audioInput = audioInput
                } else {
                    session.removeOutput(audioOutput)
                    session.removeInput(audioInput)
                    CameraDiagnostics.shared.record("multicam_audio_graph_skipped", fields: [
                        "reason": "connection_rejected"
                    ])
                }
            } else {
                session.removeOutput(audioOutput)
                session.removeInput(audioInput)
                CameraDiagnostics.shared.record("multicam_audio_graph_skipped", fields: [
                    "reason": "missing_audio_port"
                ])
            }
        }
        self.frontInput = frontInput
        self.backInput = backInput
        configured = true
        succeeded = true
        CameraDiagnostics.shared.record("multicam_graph_configured", fields: [
            "front_device": Self.deviceSummary(front),
            "back_device": Self.deviceSummary(back),
            "audio_enabled": String(audioInput != nil),
            "hardware_cost": String(session.hardwareCost),
            "system_pressure_cost": String(session.systemPressureCost)
        ])
    }

    private func addVideoConnection(input: AVCaptureDeviceInput, output: AVCaptureVideoDataOutput) throws {
        guard let port = input.ports.first(where: { $0.mediaType == .video }) else {
            throw CaptureError.unsupported("비디오 입력 포트를 찾을 수 없습니다.")
        }
        let connection = AVCaptureConnection(inputPorts: [port], output: output)
        guard session.canAddConnection(connection) else {
            throw CaptureError.unsupported("멀티캠 비디오 연결을 구성할 수 없습니다.")
        }
        session.addConnection(connection)
        CameraDiagnostics.shared.record("multicam_video_connection_added", fields: [
            "device": Self.deviceSummary(input.device),
            "port_count": String(input.ports.count)
        ])
    }

    private struct CameraPairDiscovery {
        let devices: [AVCaptureDevice]
        let front: AVCaptureDevice?
        let back: AVCaptureDevice?
        let deviceSummary: String
        let supportedSetSummary: String
    }

    private func discoverCameraPair() -> CameraPairDiscovery {
        let types: [AVCaptureDevice.DeviceType] = [
            .builtInWideAngleCamera,
            .builtInUltraWideCamera,
            .builtInTelephotoCamera,
            .builtInTrueDepthCamera,
            .builtInDualCamera,
            .builtInDualWideCamera,
            .builtInTripleCamera
        ]
        let discovery = AVCaptureDevice.DiscoverySession(
            deviceTypes: types,
            mediaType: .video,
            position: .unspecified
        )
        let supportedSets = discovery.supportedMultiCamDeviceSets.map(Array.init)
        let descriptors = supportedSets.map { $0.map(Self.descriptor) }
        let selection = DualCaptureDevicePairSelector.select(from: descriptors)
        let devicesByID = Dictionary(uniqueKeysWithValues: discovery.devices.map { ($0.uniqueID, $0) })
        let setSummary = supportedSets.enumerated().map { index, set in
            "set\(index)=[\(set.map(Self.deviceSummary).sorted().joined(separator: ","))]"
        }.joined(separator: ";")
        return CameraPairDiscovery(
            devices: discovery.devices,
            front: selection.flatMap { devicesByID[$0.frontID] },
            back: selection.flatMap { devicesByID[$0.backID] },
            deviceSummary: discovery.devices.map(Self.deviceSummary).joined(separator: ";"),
            supportedSetSummary: setSummary.isEmpty ? "none" : setSummary
        )
    }

    private func ensureMultiCamFormat(on device: AVCaptureDevice) throws {
        guard !device.activeFormat.isMultiCamSupported else { return }
        let supported = device.formats.filter(\.isMultiCamSupported)
        guard !supported.isEmpty else {
            throw CaptureError.unsupported("\(device.localizedName)에 MultiCam 지원 포맷이 없습니다.")
        }
        let preferred = supported.filter {
            let dimensions = CMVideoFormatDescriptionGetDimensions($0.formatDescription)
            let pixels = Int(dimensions.width) * Int(dimensions.height)
            return pixels <= 1_920 * 1_080
                && $0.videoSupportedFrameRateRanges.contains { $0.minFrameRate <= 30 && $0.maxFrameRate >= 30 }
        }.max {
            let left = CMVideoFormatDescriptionGetDimensions($0.formatDescription)
            let right = CMVideoFormatDescriptionGetDimensions($1.formatDescription)
            return Int(left.width) * Int(left.height) < Int(right.width) * Int(right.height)
        } ?? supported[0]
        try device.lockForConfiguration()
        defer { device.unlockForConfiguration() }
        device.activeFormat = preferred
        if preferred.videoSupportedFrameRateRanges.contains(where: { $0.minFrameRate <= 30 && $0.maxFrameRate >= 30 }) {
            let duration = CMTime(value: 1, timescale: 30)
            device.activeVideoMinFrameDuration = duration
            device.activeVideoMaxFrameDuration = duration
        }
        let dimensions = CMVideoFormatDescriptionGetDimensions(preferred.formatDescription)
        CameraDiagnostics.shared.record("multicam_format_selected", fields: [
            "device": Self.deviceSummary(device),
            "width": String(dimensions.width),
            "height": String(dimensions.height),
            "target_fps": "30"
        ])
    }

    private static func descriptor(_ device: AVCaptureDevice) -> DualCaptureDeviceDescriptor {
        let position: DualCaptureDeviceDescriptor.Position = switch device.position {
        case .front: .front
        case .back: .back
        default: .unspecified
        }
        return DualCaptureDeviceDescriptor(
            id: device.uniqueID,
            position: position,
            deviceType: device.deviceType.rawValue,
            isVirtual: device.isVirtualDevice
        )
    }

    private static func deviceSummary(_ device: AVCaptureDevice) -> String {
        let position = switch device.position {
        case .front: "front"
        case .back: "back"
        default: "unspecified"
        }
        let multiCamFormats = device.formats.lazy.filter(\.isMultiCamSupported).count
        return "\(position)|\(device.deviceType.rawValue)|\(device.localizedName)|id=\(device.uniqueID)|virtual=\(device.isVirtualDevice)|multicam_formats=\(multiCamFormats)"
    }

    private static func authorizationName(_ status: AVAuthorizationStatus) -> String {
        switch status {
        case .notDetermined: return "not_determined"
        case .restricted: return "restricted"
        case .denied: return "denied"
        case .authorized: return "authorized"
        @unknown default: return "unknown"
        }
    }

    private func makeTakeDirectory() throws -> URL {
        let root = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        ).appendingPathComponent("ShotGuide/DualCaptures", isDirectory: true)
        let directory = root.appendingPathComponent("Take-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }
}
