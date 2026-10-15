@preconcurrency import AVFoundation
import CameraCore
import Foundation
@preconcurrency import ReplayKit
import SwiftUI

// RVWAP1015A: the system retains an interrupted movie behind this controller;
// hand it to its native preview rather than treating it as a saved app movie.
@MainActor
struct MultiCameraScreenRecovery: Identifiable {
    let id = UUID()
    let preview: RPPreviewViewController
}

@MainActor
struct MultiCameraScreenRecoveryView: UIViewControllerRepresentable {
    let recovery: MultiCameraScreenRecovery
    let onDone: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onDone: onDone) }
    func makeUIViewController(context: Context) -> RPPreviewViewController {
        recovery.preview.previewControllerDelegate = context.coordinator
        return recovery.preview
    }
    func updateUIViewController(_ controller: RPPreviewViewController, context: Context) {}
    static func dismantleUIViewController(_ controller: RPPreviewViewController, coordinator: Coordinator) {
        if controller.previewControllerDelegate === coordinator {
            controller.previewControllerDelegate = nil
        }
    }

    @MainActor
    final class Coordinator: NSObject, RPPreviewViewControllerDelegate {
        private let onDone: () -> Void
        init(onDone: @escaping () -> Void) { self.onDone = onDone }
        nonisolated func previewControllerDidFinish(_ previewController: RPPreviewViewController) {
            Task { @MainActor [weak self] in self?.onDone() }
        }
    }
}

/// PIPSC1015A: ReplayKit owns movie encoding. No camera writer,
/// offscreen PIP compositor or post-recording effect encoder is created here.
@MainActor
final class MultiCameraScreenRecording {
    private let backend = ReplayKitMovieBackend()
    private lazy var coordinator = AppScreenRecordingCoordinator(backend: backend)
    private var includesMicrophone = false

    var ownsRecording: Bool { coordinator.ownsRecording }
    var onRecoveryAvailable: (() -> Void)? {
        get { backend.onRecoveryAvailable }
        set { backend.onRecoveryAvailable = newValue }
    }
    func takeInterruptedRecovery() -> MultiCameraScreenRecovery? {
        guard let preview = backend.takeInterruptedPreview() else { return nil }
        return MultiCameraScreenRecovery(preview: preview)
    }
    var onInterruption: ((String) -> Void)? {
        get { backend.onInterruption }
        set { backend.onInterruption = newValue }
    }

    func start(includeAudio: Bool, usesOmni: Bool, savePerRouteWAV: Bool,
               hasPostOnlyEffects: Bool) async throws {
        guard !hasPostOnlyEffects else {
            throw CaptureError.unsupported(Locale.preferredLanguages.first?.hasPrefix("ko") == true
                ? "화면 녹화는 보이는 효과를 저장합니다. 멀티카메라 SW 심도·영역 LUT 후처리는 지원하지 않습니다. 설정을 변경해 주세요."
                : "Screen recording saves visible effects. Multi-camera software depth and regional LUT post-processing are unavailable. Change these settings to record.")
        }
        guard !includeAudio || (!usesOmni && !savePerRouteWAV) else {
            throw CaptureError.unsupported(Locale.preferredLanguages.first?.hasPrefix("ko") == true
                ? "PIP+HUD 화면 녹화는 시스템 마이크를 사용합니다. 옴니 다중 입력·마이크별 WAV는 지원하지 않습니다. 설정을 변경해 주세요."
                : "PIP + HUD screen recording uses the system microphone. Omni mixing and per-microphone WAV are unavailable. Change these settings to record.")
        }
        let output = try await Task.detached(priority: .userInitiated) {
            let root = try FileManager.default.url(for: .applicationSupportDirectory,
                in: .userDomainMask, appropriateFor: nil, create: true)
            let directory = root.appendingPathComponent("ShotGuide/ScreenTakes/" + UUID().uuidString,
                                                       isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            return directory.appendingPathComponent("pip-hud-screen.mp4")
        }.value
        includesMicrophone = includeAudio
        backend.includeMicrophone = includeAudio
        CameraDiagnostics.shared.record("multicam_screen_recording_requested", fields: [
            "capture_api": "ReplayKit_system_movie", "capture_region": "whole_application",
            "camera_movie_writers": "0", "custom_composition_encoders": "0",
            "quality_control": "system_screen_recording", "microphone_requested": String(includeAudio)
        ])
        try await coordinator.start(outputURL: output)
    }

    /// Finishing produces one durable movie; the existing journal only saves
    /// that file to Photos, with no PIP, HUD, LUT, blur or audio render plan.
    func finish(saveToPhotos: Bool, metadataSnapshot: CaptureMetadataSnapshot?) async throws -> CaptureResult {
        let url = try await coordinator.finish()
        let needsAudio = includesMicrophone
        let readback = try await Task.detached(priority: .userInitiated) {
            let asset = AVURLAsset(url: url)
            let video = try await asset.loadTracks(withMediaType: .video)
            guard let track = video.first else {
                throw CaptureError.captureFailed("Screen recording has no video track; its file is preserved.")
            }
            let duration = try await asset.load(.duration).seconds
            let size = try await track.load(.naturalSize)
            let transform = try await track.load(.preferredTransform)
            let display = CGRect(origin: .zero, size: size).applying(transform)
            let fps = try await track.load(.nominalFrameRate)
            let audio = try await asset.loadTracks(withMediaType: .audio)
            guard duration.isFinite, duration > 0, display.width > 0, display.height > 0 else {
                throw CaptureError.captureFailed("Screen recording is incomplete; its file is preserved.")
            }
            guard !needsAudio || !audio.isEmpty else {
                throw CaptureError.captureFailed("Screen recording has no requested audio track; its file is preserved.")
            }
            return ["recordingDurationSeconds": String(duration),
                    "recordingWidth": String(Int(display.width.rounded())),
                    "recordingHeight": String(Int(display.height.rounded())),
                    "recordingNominalFrameRate": String(fps),
                    "recordingAudioTrackCount": String(audio.count)]
        }.value
        var fields = readback.merging([
            "recordingPath": "ReplayKit_system_movie", "captureRegion": "whole_application",
            "cameraMovieWriterCount": "0", "customCompositionEncoderCount": "0",
            "processingOriginalAssetCount": "0", "nativeOriginalPreserved": "false",
            "compositionRequested": "false", "qualityControl": "system_screen_recording"
        ]) { _, new in new }
        if saveToPhotos {
            let job = DeferredCaptureJob(directory: url.deletingLastPathComponent(),
                originalVideoURLs: [url], metadataSnapshot: metadataSnapshot,
                storagePolicy: .processedOnly)
            try await DeferredCaptureProcessing.shared.enqueue(job)
            fields["processingJobID"] = job.id.uuidString
            fields["processingState"] = "saving_screen_recording"
            CaptureIdleScheduler.schedule()
        }
        CameraDiagnostics.shared.record("multicam_screen_recording_finished", fields: fields)
        return CaptureResult(kind: .video, fileURL: url, mode: .dualCapture,
            capturedAt: metadataSnapshot?.capturedAt ?? Date(), metadata: fields)
    }

    // Cancel a committed start by finalizing to its owned file, never by
    // discarding ReplayKit's movie or changing an existing processing queue.
    func finishCancelledStart() async {
        guard ownsRecording else { return }
        do { _ = try await coordinator.finish() }
        catch { CameraDiagnostics.shared.record(error: error, event: "multicam_screen_start_cleanup_failed") }
    }
}

@MainActor
private final class ReplayKitMovieBackend: NSObject, AppScreenRecordingBackend {
    private let recorder = RPScreenRecorder.shared()
    var includeMicrophone = true
    var onInterruption: ((String) -> Void)?
    var onRecoveryAvailable: (() -> Void)?
    private var previousMicrophone = false
    private var previousCamera = false
    private weak var previousDelegate: (any RPScreenRecorderDelegate)?
    private var ownsSession = false
    private var exporting = false
    // ReplayKit can vend a partial preview on interruption. Retain it for
    // recovery rather than invoking discardRecording or pretending it saved.
    private var interruptedPreviews: [RPPreviewViewController] = []
    private weak var lastInterruptedPreview: RPPreviewViewController?
    private var generation = UUID()
    private var interruptionDelegate: ReplayKitInterruptionDelegate?
    private(set) var interruptionFailure: String?

    var isAvailable: Bool { recorder.isAvailable }
    var isRecording: Bool { recorder.isRecording }

    func takeInterruptedPreview() -> RPPreviewViewController? {
        guard !interruptedPreviews.isEmpty else { return nil }
        return interruptedPreviews.removeFirst()
    }

    func start(completion: @escaping @Sendable (String?) -> Void) {
        guard !ownsSession, !recorder.isRecording else {
            completion("Another screen recording is in progress."); return
        }
        previousMicrophone = recorder.isMicrophoneEnabled
        interruptionFailure = nil
        previousCamera = recorder.isCameraEnabled
        previousDelegate = recorder.delegate
        ownsSession = true
        generation = UUID()
        let ticket = generation
        interruptionDelegate = ReplayKitInterruptionDelegate { [weak self] preview, message in
            self?.handleInterruption(preview: preview, message: message, generation: ticket)
        }
        recorder.delegate = interruptionDelegate
        recorder.isMicrophoneEnabled = includeMicrophone
        // The app already owns both camera previews; ReplayKit must not open
        // a third camera or add its own camera bubble.
        recorder.isCameraEnabled = false
        recorder.startRecording { [weak self] error in
            let message = error?.localizedDescription
            Task { @MainActor in
                if message != nil { self?.restoreIfStopped() }
                completion(message)
            }
        }
    }

    func stop(to url: URL, completion: @escaping @Sendable (String?) -> Void) {
        guard ownsSession else { completion("Screen recording ownership is missing."); return }
        // RVWAP1015A: the ObjC delegate can still be waiting for its MainActor
        // hop after the system has stopped. Do not call ReplayKit stop again;
        // keep backend ownership until that delegate retains the partial preview.
        guard recorder.isRecording else {
            completion(interruptionFailure ?? "System screen recording already stopped; output recovery is pending.")
            return
        }
        exporting = true
        recorder.stopRecording(withOutput: url) { [weak self] error in
            let message = error?.localizedDescription
            Task { @MainActor in
                self?.exporting = false
                self?.restoreIfStopped()
                completion(message ?? self?.interruptionFailure)
            }
        }
    }

    private func restoreIfStopped() {
        guard ownsSession, !recorder.isRecording else { return }
        if recorder.delegate === interruptionDelegate { recorder.delegate = previousDelegate }
        recorder.isMicrophoneEnabled = previousMicrophone
        recorder.isCameraEnabled = previousCamera
        ownsSession = false
        interruptionDelegate = nil
    }

    private func handleInterruption(preview: RPPreviewViewController?, message: String, generation ticket: UUID) {
        // RVWAP1015A: retain even an export-time/late owned preview. A per-take
        // delegate ticket prevents a delayed callback from stopping a newer take.
        if let preview, preview !== lastInterruptedPreview,
           !interruptedPreviews.contains(where: { $0 === preview }) {
            lastInterruptedPreview = preview
            interruptedPreviews.append(preview)
            onRecoveryAvailable?()
        }
        guard generation == ticket else { return }
        interruptionFailure = message
        if !exporting { restoreIfStopped() }
        CameraDiagnostics.shared.record("multicam_screen_recording_interrupted", fields: [
            "reason": message, "partial_preview_available": String(preview != nil)
        ])
        onInterruption?(message)
    }
}

private final class ReplayKitInterruptionDelegate: NSObject, RPScreenRecorderDelegate {
    private let receive: @MainActor @Sendable (RPPreviewViewController?, String) -> Void
    init(receive: @escaping @MainActor @Sendable (RPPreviewViewController?, String) -> Void) {
        self.receive = receive
    }
    func screenRecorder(_ screenRecorder: RPScreenRecorder,
                        didStopRecordingWith previewViewController: RPPreviewViewController?, error: Error?) {
        let message = error?.localizedDescription ?? "System screen recording was interrupted."
        let receive = receive
        Task { @MainActor in receive(previewViewController, message) }
    }
}
