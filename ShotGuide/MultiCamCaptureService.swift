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
            if frontFirst == nil { frontFirst = timestamp }
            if !didStart { frontPending.append(sampleBuffer) }
            else { append(sampleBuffer, to: frontInput) }
            frontCount += 1
        case .back:
            if backFirst == nil { backFirst = timestamp }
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
        if audioFirst == nil { audioFirst = timestamp }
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
                    continuation.resume(throwing: error)
                    return
                }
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
            return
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
        let front = findCamera(position: .front)
        let back = findCamera(position: .back)
        let canAddOutputs = configured || (session.canAddOutput(frontOutput) && session.canAddOutput(backOutput))
        let base = DualCaptureSupportPolicy.evaluate(
            isMultiCamSupported: AVCaptureMultiCamSession.isMultiCamSupported,
            hasFrontCamera: front != nil,
            hasBackCamera: back != nil,
            canAddIndependentOutputs: canAddOutputs,
            supportsAudio: AVCaptureDevice.default(for: .audio) != nil,
            hardwareCost: nil,
            systemPressureCost: nil
        )
        guard base.isSupported else { return base }
        return DualCaptureCapabilityReport(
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
        )
    }

    func start() async throws -> DualCaptureCapabilityReport {
        guard AVCaptureMultiCamSession.isMultiCamSupported else {
            throw CaptureError.unsupported("이 기기는 멀티캠을 지원하지 않습니다.")
        }
        let authorization = await requestAuthorization()
        guard authorization else { throw CaptureError.cameraDenied }
        try configureIfNeeded()
        let report = capabilityReport()
        guard report.isSupported else {
            throw CaptureError.unsupported(report.reason ?? "멀티캠 비용 한도를 초과했습니다.")
        }
        if !session.isRunning { session.startRunning() }
        guard session.isRunning else { throw CaptureError.cameraUnavailable }
        return report
    }

    func stop() async throws {
        if isRecording { _ = try await stopRecording() }
        if session.isRunning { session.stopRunning() }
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

    private func requestAuthorization() async -> Bool {
        let videoStatus = AVCaptureDevice.authorizationStatus(for: .video)
        let videoGranted: Bool
        if videoStatus == .authorized { videoGranted = true }
        else if videoStatus == .notDetermined {
            videoGranted = await AVCaptureDevice.requestAccess(for: .video)
        } else { videoGranted = false }
        guard videoGranted else { return false }
        if AVCaptureDevice.default(for: .audio) != nil,
           AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
            _ = await AVCaptureDevice.requestAccess(for: .audio)
        }
        return true
    }

    private func configureIfNeeded() throws {
        guard !configured else { return }
        guard let front = findCamera(position: .front), let back = findCamera(position: .back) else {
            throw CaptureError.cameraUnavailable
        }
        let frontInput = try AVCaptureDeviceInput(device: front)
        let backInput = try AVCaptureDeviceInput(device: back)
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        guard session.canAddInput(frontInput), session.canAddInput(backInput),
              session.canAddOutput(frontOutput), session.canAddOutput(backOutput) else {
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
            guard let port = audioInput.ports.first(where: { $0.mediaType == .audio }) else {
                throw CaptureError.unsupported("오디오 입력 포트를 찾을 수 없습니다.")
            }
            let connection = AVCaptureConnection(inputPorts: [port], output: audioOutput)
            guard session.canAddConnection(connection) else {
                throw CaptureError.unsupported("오디오 연결을 구성할 수 없습니다.")
            }
            session.addConnection(connection)
            self.audioInput = audioInput
        }
        self.frontInput = frontInput
        self.backInput = backInput
        configured = true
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
    }

    private func findCamera(position: AVCaptureDevice.Position) -> AVCaptureDevice? {
        let types: [AVCaptureDevice.DeviceType] = position == .front
            ? [.builtInTrueDepthCamera, .builtInWideAngleCamera]
            : [.builtInTripleCamera, .builtInDualWideCamera, .builtInWideAngleCamera]
        let discovery = AVCaptureDevice.DiscoverySession(
            deviceTypes: types,
            mediaType: .video,
            position: position
        )
        return discovery.devices.first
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
