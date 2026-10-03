import AVFoundation
import CameraCore
import CoreHaptics
import SwiftUI

@MainActor
protocol BubbleLevelHapticPlayback: AnyObject {
    var supportsHaptics: Bool { get }
    func play(_ action: BubbleLevelHapticPolicy.Action) async throws
    func stop()
}

/// BUBHAP1003: one coordinator survives mode changes; there are no per-tick publishers.
@MainActor
final class BubbleLevelHapticDriver: ObservableObject {
    private let playback: any BubbleLevelHapticPlayback
    private var policy = BubbleLevelHapticPolicy()
    private var generation: UInt64 = 0
    private var sessionGeneration: UInt64 = 0
    private var playbackRequested = false
    private var retryAfter: TimeInterval = 0
    private var reportedError: String?
    var supportsHaptics: Bool { playback.supportsHaptics }

    init(playback: (any BubbleLevelHapticPlayback)? = nil) {
        self.playback = playback ?? CoreBubbleLevelHapticPlayback()
    }

    @discardableResult
    func update(x: Double, y: Double, at time: TimeInterval, enabled: Bool) async -> BubbleLevelHapticPolicy.Action? {
        guard supportsHaptics else { return nil }
        // A pause must cancel a pending engine start or continuous player immediately.
        guard enabled else { stopPlayback(at: time); return nil }
        var candidate = policy
        guard let action = candidate.update(x: x, y: y, at: time, enabled: true) else {
            policy = candidate
            return nil
        }
        if action == .stop {
            policy = candidate
            playback.stop()
            playbackRequested = false
            return action
        }
        guard time >= retryAfter else { return nil }
        let requestGeneration = generation
        playbackRequested = true
        do {
            try await playback.play(action)
            guard requestGeneration == generation, !Task.isCancelled else { return nil }
            // Commit the center latch only after actual playback succeeds.
            policy = candidate
            retryAfter = 0
            reportedError = nil
            return action
        } catch {
            guard requestGeneration == generation, !Task.isCancelled else { return nil }
            _ = policy.update(x: 0, y: 0, at: time, enabled: false)
            playback.stop()
            playbackRequested = false
            retryAfter = time + 0.5
            let errorCode = "\((error as NSError).domain):\((error as NSError).code)"
            if reportedError != errorCode {
                reportedError = errorCode
                CameraDiagnostics.shared.record("bubble_haptics_unavailable", fields: ["error": errorCode])
            }
            return nil
        }
    }

    func pause(at time: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        sessionGeneration &+= 1
        stopPlayback(at: time)
    }

    private func stopPlayback(at time: TimeInterval) {
        generation &+= 1
        _ = policy.update(x: 0, y: 0, at: time, enabled: false)
        if playbackRequested { playback.stop() }
        playbackRequested = false
        retryAfter = 0
    }

    func beginSession() -> UInt64 {
        pause()
        return sessionGeneration
    }

    func isCurrentSession(_ token: UInt64) -> Bool { sessionGeneration == token }

    func endSession(_ token: UInt64) {
        // An old cancelled SwiftUI task must not stop its replacement task.
        if isCurrentSession(token) { pause() }
    }
}

struct BubbleLevelHapticContext: Equatable {
    var active: Bool
    var physicalOrientation: CameraPhysicalOrientation?
    var rotationDegrees: Double
}

/// A server reset may discard the platform's completion callback. Bound the wait
/// and resolve cancellation explicitly so a stale task cannot strand guidance.
@MainActor
final class BubbleHapticCompletion {
    enum Failure: Error { case timedOut }
    private var result: Result<Void, Error>?
    private var continuation: CheckedContinuation<Void, Error>?
    private var timeoutTask: Task<Void, Never>?

    func wait(timeout: TimeInterval) async throws {
        if let result { return try result.get() }
        try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            timeoutTask = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(timeout)) }
                catch { return }
                self?.finish(.failure(Failure.timedOut))
            }
        }
    }

    func finish(_ result: Result<Void, Error>) {
        guard self.result == nil else { return }
        self.result = result
        timeoutTask?.cancel()
        timeoutTask = nil
        continuation?.resume(with: result)
        continuation = nil
    }
}

enum BubbleLevelHapticPatterns {
    // BUBCTR1003: the bubble has only its half-second center feedback pattern.
    static func centered() throws -> CHHapticPattern {
        try CHHapticPattern(events: [CHHapticEvent(eventType: .hapticContinuous, parameters: [
            CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.65),
            CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.4),
            CHHapticEventParameter(parameterID: .sustained, value: 1)
        ], relativeTime: 0, duration: BubbleLevelHapticPolicy.centeredDuration)], parameters: [])
    }
}

/// The engine starts lazily and asynchronously, sharing the capture audio session.
/// It emits no audio, changes no capture category/route, and shuts down when idle.
@MainActor
final class CoreBubbleLevelHapticPlayback: BubbleLevelHapticPlayback {
    let supportsHaptics = CHHapticEngine.capabilitiesForHardware().supportsHaptics
    private let audioSession: AVAudioSession
    private var engine: CHHapticEngine?
    private var engineID = UUID()
    private var centeredPlayer: (any CHHapticAdvancedPatternPlayer)?
    private var centeredPattern: CHHapticPattern?
    private var pendingCompletion: BubbleHapticCompletion?
    private var pendingStart: BubbleHapticCompletion?
    private var running = false
    private var generation: UInt64 = 0

    init(audioSession: AVAudioSession = .sharedInstance()) { self.audioSession = audioSession }

    func play(_ action: BubbleLevelHapticPolicy.Action) async throws {
        guard supportsHaptics else { return }
        if action == .stop { stop(); return }
        let requestGeneration = generation
        if !audioSession.allowHapticsAndSystemSoundsDuringRecording {
            // BUBHAP1003: capture's category/mode changes can reset this flag.
            // Restore only haptic permission; keep the mic category and route.
            // Run the synchronous session call off the UI actor, with the same
            // bounded/cancellable wait used for engine startup.
            let completion = BubbleHapticCompletion()
            pendingStart = completion
            defer { if pendingStart === completion { pendingStart = nil } }
            Task.detached(priority: .userInitiated) { [audioSession, weak completion] in
                do {
                    try audioSession.setAllowHapticsAndSystemSoundsDuringRecording(true)
                    await completion?.finish(.success(()))
                } catch {
                    await completion?.finish(.failure(error))
                }
            }
            try await completion.wait(timeout: 2)
            guard generation == requestGeneration, !Task.isCancelled else { throw CancellationError() }
        }
        let engine = try prepareEngine()
        if !running {
            let completion = BubbleHapticCompletion()
            pendingStart = completion
            defer { if pendingStart === completion { pendingStart = nil } }
            engine.start(completionHandler: { [weak completion] error in
                Task { @MainActor [weak completion] in
                    if let error { completion?.finish(.failure(error)) }
                    else { completion?.finish(.success(())) }
                }
            })
            try await completion.wait(timeout: 2)
            guard generation == requestGeneration, !Task.isCancelled else { throw CancellationError() }
            running = true
        }
        guard generation == requestGeneration, !Task.isCancelled else { throw CancellationError() }
        switch action {
        case .centered:
            if centeredPattern == nil { centeredPattern = try BubbleLevelHapticPatterns.centered() }
            guard let centeredPattern else { return }
            // BUBCTR1003: each center event owns its completion so stopped
            // players cannot finish a later center request.
            let player = try engine.makeAdvancedPlayer(with: centeredPattern)
            centeredPlayer = player
            let completion = BubbleHapticCompletion()
            pendingCompletion = completion
            defer {
                try? player.stop(atTime: CHHapticTimeImmediate)
                if centeredPlayer === player { centeredPlayer = nil }
                if pendingCompletion === completion { pendingCompletion = nil }
            }
            player.completionHandler = { [weak completion] error in
                Task { @MainActor [weak completion] in
                    if let error { completion?.finish(.failure(error)) }
                    else { completion?.finish(.success(())) }
                }
            }
            try player.start(atTime: CHHapticTimeImmediate)
            try await completion.wait(timeout: BubbleLevelHapticPolicy.centeredDuration + 0.5)
            guard generation == requestGeneration, !Task.isCancelled else { throw CancellationError() }
        case .stop: break
        }
    }

    func stop() {
        generation &+= 1
        pendingStart?.finish(.failure(CancellationError()))
        pendingStart = nil
        pendingCompletion?.finish(.failure(CancellationError()))
        pendingCompletion = nil
        try? centeredPlayer?.stop(atTime: CHHapticTimeImmediate)
        engine?.stop(completionHandler: nil)
        running = false
    }

    private func prepareEngine() throws -> CHHapticEngine {
        if let engine { return engine }
        let engine = try CHHapticEngine(audioSession: audioSession)
        engine.playsHapticsOnly = true
        engine.isMutedForAudio = true
        engine.isAutoShutdownEnabled = true
        let id = UUID()
        engineID = id
        engine.stoppedHandler = { [weak self] reason in
            Task { @MainActor [weak self] in
                guard let self, self.engineID == id else { return }
                self.running = false
                // A center pattern interrupted by the OS must not commit a success latch.
                if reason != .idleTimeout {
                    self.generation &+= 1
                    self.pendingStart?.finish(.failure(CancellationError()))
                    self.pendingStart = nil
                    self.pendingCompletion?.finish(.failure(CancellationError()))
                    self.pendingCompletion = nil
                }
            }
        }
        engine.resetHandler = { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.engineID == id else { return }
                self.generation &+= 1
                self.running = false
                self.pendingStart?.finish(.failure(CancellationError()))
                self.pendingStart = nil
                self.centeredPlayer = nil
                self.pendingCompletion?.finish(.failure(CancellationError()))
                self.pendingCompletion = nil
            }
        }
        self.engine = engine
        return engine
    }

    deinit {
        engine?.stoppedHandler = { _ in }
        engine?.resetHandler = {}
        engine?.stop(completionHandler: nil)
    }
}
