import Foundation

/// PIPSC1015A: the system movie (ReplayKit, whole application) is an explicit opt-in only.
/// HUDLIVE1016A: RTPIPH1006 validated live Metal composition + VideoToolbox hardware encoding
/// of PIP + HUD on iPhone 11 Pro (FHD) and iPhone 18 Pro Max (FHD/4K) without any system
/// permission prompt; a live admission failure falls back to the deferred hardware
/// composition. The 2026-10-16 iPhone 18 log showed the system recorder failing at stop
/// ("audio/video mixing failed") on both takes, so it is no longer the default for PIP + HUD.
public enum AppScreenRecordingPolicy {
    public static func usesSystemRecording(isMultiCameraVideo: Bool, pictureInPicture: Bool,
                                           hudEnabled: Bool, prefersSystemRecording: Bool = false) -> Bool {
        prefersSystemRecording && isMultiCameraVideo && pictureInPicture && hudEnabled
    }
}

@MainActor
public protocol AppScreenRecordingBackend: AnyObject {
    var isAvailable: Bool { get }
    var isRecording: Bool { get }
    var interruptionFailure: String? { get }
    func start(completion: @escaping @Sendable (String?) -> Void)
    func stop(to url: URL, completion: @escaping @Sendable (String?) -> Void)
}

public extension AppScreenRecordingBackend {
    var interruptionFailure: String? { nil }
}

/// Owns one system-recorder reservation, including delayed permission and
/// export callbacks. A timeout does not make an unfinished export disposable.
@MainActor
public final class AppScreenRecordingCoordinator {
    public enum Failure: Error, LocalizedError, Equatable {
        case unavailable, occupied, backend(String)
        public var errorDescription: String? {
            switch self {
            case .unavailable: "System screen recording is unavailable."
            case .occupied: "A screen recording or export is already in progress."
            case .backend(let message): message
            }
        }
    }
    private enum Phase {
        case idle, starting(UUID, URL), recording(UUID, URL), finishing(UUID, URL)
    }
    private let backend: any AppScreenRecordingBackend
    private let startTimeout: TimeInterval
    private let stopTimeout: TimeInterval
    private var phase: Phase = .idle
    private var abandonedStart: UUID?
    private var finishTask: Task<URL, Error>?

    public var ownsRecording: Bool {
        if case .idle = phase { return false }
        return true
    }

    public init(backend: any AppScreenRecordingBackend, startTimeout: TimeInterval = 120,
                stopTimeout: TimeInterval = 30) {
        self.backend = backend
        self.startTimeout = startTimeout
        self.stopTimeout = stopTimeout
    }

    public func start(outputURL: URL) async throws {
        guard !ownsRecording, !backend.isRecording else { throw Failure.occupied }
        guard backend.isAvailable else { throw Failure.unavailable }
        try Task.checkCancellation()
        let id = UUID()
        phase = .starting(id, outputURL)
        let message = await withTaskCancellationHandler {
            await CaptureCallbackDeadline.value(timeout: startTimeout,
                timeoutValue: Optional("Screen recording permission/start timed out.")) { completion in
                Task { @MainActor [self] in
                    backend.start { message in
                        Task { @MainActor [self] in
                            guard case .starting(let current, _) = phase, current == id else { return }
                            phase = message == nil ? .recording(id, outputURL) : .idle
                            completion(message)
                            if abandonedStart == id {
                                abandonedStart = nil
                                if message == nil { _ = try? await finish() }
                            }
                        }
                    }
                }
            }
        } onCancel: {
            Task { @MainActor [self] in abandonedStart = id }
        }
        if let message {
            if case .starting(let current, _) = phase, current == id { abandonedStart = id }
            throw Failure.backend(message)
        }
        if Task.isCancelled {
            abandonedStart = nil
            _ = try? await finish()
            throw CancellationError()
        }
    }

    public func finish() async throws -> URL {
        if let finishTask { return try await finishTask.value }
        guard case .recording(let id, let url) = phase else { throw Failure.occupied }
        // RVWAP1015A: a system interruption already stopped this owned session.
        // Its partial preview belongs to the backend; never issue a second stop.
        if let interruption = backend.interruptionFailure {
            phase = .idle
            throw Failure.backend(interruption)
        }
        phase = .finishing(id, url)
        let task = Task { @MainActor [self] in
            let message = await CaptureCallbackDeadline.value(timeout: stopTimeout,
                timeoutValue: Optional("Screen recording export timed out; its output is preserved.")) { completion in
                Task { @MainActor [self] in
                    backend.stop(to: url) { message in
                        Task { @MainActor [self] in
                            guard case .finishing(let current, _) = phase, current == id else { return }
                            // An error while the recorder is still running can
                            // be retried, but never transferred to a new take.
                            phase = message != nil && backend.isRecording ? .recording(id, url) : .idle
                            finishTask = nil
                            completion(message)
                        }
                    }
                }
            }
            if let message { throw Failure.backend(message) }
            return url
        }
        finishTask = task
        do { return try await task.value }
        catch {
            // Timeout keeps .finishing and the reservation until the real
            // callback arrives. It must not stop another recorder or delete data.
            finishTask = nil
            throw error
        }
    }
}
