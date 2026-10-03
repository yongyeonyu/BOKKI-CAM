import AVFoundation
import CameraCore
import CoreHaptics
import XCTest
@testable import ShotGuide

@MainActor
final class BubbleLevelHapticsTests: XCTestCase {
    func testCenteredPatternIsContinuousForHalfSecondWithoutAudio() throws {
        let pattern = try BubbleLevelHapticPatterns.centered()
        XCTAssertEqual(pattern.duration, 0.5, accuracy: 0.000_001)
        let dictionary = try pattern.exportDictionary()
        let data = try JSONSerialization.data(withJSONObject: dictionary)
        let json = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(json.contains("HapticContinuous"))
        XCTAssertFalse(json.contains("HapticTransient"))
        XCTAssertFalse(json.contains("AudioContinuous"))
        XCTAssertFalse(json.contains("AudioCustom"))
    }

    func testCenterJitterAndResumeStaySilentUntilLeavingReleaseBand() async {
        let playback = PlaybackSpy()
        let driver = BubbleLevelHapticDriver(playback: playback)
        await expectAction(driver, x: 0, y: 0, at: 10, enabled: true, expected: .centered(duration: 0.5))
        await expectAction(driver, x: 0.05, y: 0, at: 11, enabled: true, expected: nil)
        driver.pause(at: 12)
        await expectAction(driver, x: 0, y: 0, at: 13, enabled: true, expected: nil)
        XCTAssertEqual(playback.actions, [.centered(duration: 0.5)])
        await expectAction(driver, x: 0.2, y: 0, at: 14, enabled: true, expected: nil)
        await expectAction(driver, x: 0, y: 0, at: 14.1, enabled: true, expected: .centered(duration: 0.5))
    }

    func testOffCenterApproachDoesNotStartPlayback() async {
        // BUBCTR1003: the real driver must keep its playback engine idle off-center.
        let playback = PlaybackSpy()
        let driver = BubbleLevelHapticDriver(playback: playback)
        let edge = BubbleLevelHapticPolicy.engageDistance + 0.000_001
        for i in 0...100 {
            let distance = 1 - (1 - edge) * Double(i) / 100
            await expectAction(driver, x: distance, y: 0, at: Double(i), enabled: true, expected: nil)
            await expectAction(driver, x: 0, y: -distance, at: Double(i) + 0.5, enabled: true, expected: nil)
        }
        XCTAssertTrue(playback.actions.isEmpty)
        XCTAssertEqual(playback.stops, 0)
        await expectAction(driver, x: 0, y: 0, at: 101, enabled: true, expected: .centered(duration: 0.5))
        XCTAssertEqual(playback.actions, [.centered(duration: 0.5)])
    }

    func testFailedCenterPlaybackRetriesWithoutLatchingFalseSuccess() async {
        let playback = PlaybackSpy()
        playback.failNext = true
        let driver = BubbleLevelHapticDriver(playback: playback)
        await expectAction(driver, x: 0, y: 0, at: 1, enabled: true, expected: nil)
        await expectAction(driver, x: 0, y: 0, at: 1.2, enabled: true, expected: nil)
        await expectAction(driver, x: 0, y: 0, at: 1.5, enabled: true, expected: .centered(duration: 0.5))
        XCTAssertEqual(playback.actions, [.centered(duration: 0.5)])
    }

    func testPauseCancelsAwaitedPlaybackAndDoesNotCommitCenterLatch() async {
        let playback = PlaybackSpy()
        playback.waitNext = true
        let driver = BubbleLevelHapticDriver(playback: playback)
        let started = expectation(description: "Playback waiting")
        playback.onWait = { started.fulfill() }
        let task = Task { await driver.update(x: 0, y: 0, at: 1, enabled: true) }
        await fulfillment(of: [started], timeout: 2)
        driver.pause(at: 1.1)
        playback.finishWaiting()
        let result = await task.value
        XCTAssertNil(result)
        await expectAction(driver, x: 0, y: 0, at: 1.2, enabled: true, expected: .centered(duration: 0.5))
    }

    func testOldTaskCleanupCannotStopNewGuidanceSession() async {
        let playback = PlaybackSpy()
        let driver = BubbleLevelHapticDriver(playback: playback)
        let old = driver.beginSession()
        let current = driver.beginSession()
        XCTAssertFalse(driver.isCurrentSession(old))
        let stops = playback.stops
        driver.endSession(old)
        XCTAssertEqual(playback.stops, stops)
        XCTAssertTrue(driver.isCurrentSession(current))
        driver.endSession(current)
        XCTAssertFalse(driver.isCurrentSession(current))
    }

    func testMissingMotionSampleDoesNotTerminatePollingOrSpamEngineStop() async {
        let playback = PlaybackSpy()
        let driver = BubbleLevelHapticDriver(playback: playback)
        let token = driver.beginSession()
        await expectAction(driver, x: 0, y: 0, at: 1, enabled: false, expected: nil)
        await expectAction(driver, x: 0, y: 0, at: 1.1, enabled: false, expected: nil)
        XCTAssertTrue(driver.isCurrentSession(token))
        XCTAssertEqual(playback.stops, 0)
        await expectAction(driver, x: 0, y: 0, at: 1.2, enabled: true, expected: .centered(duration: 0.5))
        driver.pause(at: 2)
        XCTAssertFalse(driver.isCurrentSession(token))
        XCTAssertEqual(playback.stops, 1)
    }

    func testMissingPlatformCompletionTimesOutAndLateCallbacksAreIgnored() async {
        let completion = BubbleHapticCompletion()
        do {
            try await completion.wait(timeout: 0.01)
            XCTFail("Lost platform callback must terminate the wait with an error")
        } catch {
            XCTAssertTrue(error is BubbleHapticCompletion.Failure)
        }
        completion.finish(.success(()))
        do {
            try await completion.wait(timeout: 0.01)
            XCTFail("Late success must not turn an interrupted playback into a success")
        } catch { XCTAssertTrue(error is BubbleHapticCompletion.Failure) }
    }

    func testCancellationBeforePlatformCallbackWinsOnce() async {
        let completion = BubbleHapticCompletion()
        completion.finish(.failure(CancellationError()))
        completion.finish(.success(()))
        do {
            try await completion.wait(timeout: 1)
            XCTFail("Cancellation must remain an error")
        } catch { XCTAssertTrue(error is CancellationError) }
    }

    func testSuccessfulPlatformCompletionWinsOverLaterCancellation() async throws {
        let completion = BubbleHapticCompletion()
        completion.finish(.success(()))
        completion.finish(.failure(CancellationError()))
        try await completion.wait(timeout: 1)
    }

    func testInvalidSampleStopsAndUnsupportedHardwareNeverPlays() async {
        let playback = PlaybackSpy()
        let driver = BubbleLevelHapticDriver(playback: playback)
        await expectAction(driver, x: 0, y: 0, at: 1, enabled: true, expected: .centered(duration: 0.5))
        await expectAction(driver, x: .nan, y: 0, at: 1.1, enabled: true, expected: .stop)
        XCTAssertGreaterThan(playback.stops, 0)
        let unsupported = PlaybackSpy()
        unsupported.supportsHaptics = false
        let silentDriver = BubbleLevelHapticDriver(playback: unsupported)
        await expectAction(silentDriver, x: 0, y: 0, at: 1, enabled: true, expected: nil)
        XCTAssertTrue(unsupported.actions.isEmpty)
    }

    func testNativeHardwarePlaysHalfSecondAndPreservesCaptureAudioConfiguration() async throws {
        #if targetEnvironment(simulator)
        throw XCTSkip("Physical Taptic Engine is required")
        #else
        let playback = CoreBubbleLevelHapticPlayback()
        try XCTSkipUnless(playback.supportsHaptics, "Device has no haptic hardware")
        let session = AVAudioSession.sharedInstance()
        let category = session.category
        let mode = session.mode
        let options = session.categoryOptions
        defer { playback.stop() }
        let start = ProcessInfo.processInfo.systemUptime
        try await playback.play(.centered(duration: 0.5))
        let elapsed = ProcessInfo.processInfo.systemUptime - start
        XCTAssertGreaterThanOrEqual(elapsed, 0.4)
        XCTAssertLessThan(elapsed, 1.5)
        XCTAssertEqual(session.category, category)
        XCTAssertEqual(session.mode, mode)
        XCTAssertEqual(session.categoryOptions, options)
        let evidence = XCTAttachment(string: "BUBCTR1003 physical_haptics=true center_only=true center_completion_seconds=\(elapsed) category=\(category.rawValue) mode=\(mode.rawValue)")
        evidence.lifetime = .keepAlways
        add(evidence)
        #endif
    }

    func testNativeStartStopAndReplacementCenterPreserveAudioConfiguration() async throws {
        #if targetEnvironment(simulator)
        throw XCTSkip("Physical engine start/stop callbacks are required")
        #else
        let playback = CoreBubbleLevelHapticPlayback()
        try XCTSkipUnless(playback.supportsHaptics, "Device has no haptic hardware")
        let session = AVAudioSession.sharedInstance()
        let category = session.category
        let mode = session.mode
        let options = session.categoryOptions
        let inputs = session.currentRoute.inputs.map(\.uid)
        defer { playback.stop() }
        let old = Task { try await playback.play(.centered(duration: 0.5)) }
        try await Task.sleep(for: .milliseconds(20))
        playback.stop()
        let replacement = Task { try await playback.play(.centered(duration: 0.5)) }
        do {
            try await old.value
            XCTFail("Interrupted center playback must not report completion")
        } catch { XCTAssertTrue(error is CancellationError) }
        try await replacement.value
        XCTAssertEqual(session.category, category)
        XCTAssertEqual(session.mode, mode)
        XCTAssertEqual(session.categoryOptions, options)
        XCTAssertEqual(session.currentRoute.inputs.map(\.uid), inputs)
        let evidence = XCTAttachment(string: "BUBHAP1003 physical_start_stop_replacement=true audio_configuration_preserved=true")
        evidence.lifetime = .keepAlways
        add(evidence)
        #endif
    }

    func testNativeHalfSecondHapticsWhileMicrophoneDeliversVideoRecordingAudio() async throws {
        #if targetEnvironment(simulator)
        throw XCTSkip("Physical microphone and Taptic Engine are required")
        #else
        try XCTSkipUnless(AVAudioApplication.shared.recordPermission == .granted,
                          "Microphone permission must already be granted")
        let playback = CoreBubbleLevelHapticPlayback()
        try XCTSkipUnless(playback.supportsHaptics, "Device has no haptic hardware")
        let session = AVAudioSession.sharedInstance()
        let category = session.category, mode = session.mode, options = session.categoryOptions
        let allowed = session.allowHapticsAndSystemSoundsDuringRecording
        XCTAssertTrue(allowed, "App startup must allow haptics while recording")
        let engine = AVAudioEngine()
        var installedTap = false
        defer {
            playback.stop()
            engine.stop()
            if installedTap { engine.inputNode.removeTap(onBus: 0) }
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
            try? session.setCategory(category, mode: mode, options: options)
            try? session.setAllowHapticsAndSystemSoundsDuringRecording(allowed)
        }
        try session.setCategory(.playAndRecord, mode: .videoRecording, options: .defaultToSpeaker)
        let allowedBeforePlayback = session.allowHapticsAndSystemSoundsDuringRecording
        try session.setActive(true)
        let counter = BubbleHapticAudioFrameCounter()
        engine.inputNode.installTap(onBus: 0, bufferSize: 512, format: nil) { buffer, _ in
            counter.add(Int(buffer.frameLength))
        }
        installedTap = true
        try engine.start()
        try await Task.sleep(for: .milliseconds(60))
        let inputRoute = session.currentRoute.inputs.map(\.uid)
        let before = counter.frames
        let start = ProcessInfo.processInfo.systemUptime
        try await playback.play(.centered(duration: 0.5))
        let elapsed = ProcessInfo.processInfo.systemUptime - start
        let after = counter.frames
        XCTAssertGreaterThan(after, before)
        XCTAssertGreaterThanOrEqual(elapsed, 0.4)
        XCTAssertLessThan(elapsed, 1.5)
        XCTAssertEqual(session.category, .playAndRecord)
        XCTAssertEqual(session.mode, .videoRecording)
        XCTAssertEqual(session.categoryOptions, .defaultToSpeaker)
        XCTAssertEqual(session.currentRoute.inputs.map(\.uid), inputRoute)
        XCTAssertTrue(session.allowHapticsAndSystemSoundsDuringRecording)
        let evidence = XCTAttachment(string: "BUBCTR1003 physical_microphone=true center_only=true haptics_allowed_before_playback=\(allowedBeforePlayback) haptics_allowed_after_playback=\(session.allowHapticsAndSystemSoundsDuringRecording) frames_before=\(before) frames_after=\(after) center_completion_seconds=\(elapsed) category=\(session.category.rawValue) mode=\(session.mode.rawValue) audio_configuration_preserved=true")
        evidence.lifetime = .keepAlways
        add(evidence)
        #endif
    }

    private func expectAction(_ driver: BubbleLevelHapticDriver, x: Double, y: Double,
                              at time: TimeInterval, enabled: Bool,
                              expected: BubbleLevelHapticPolicy.Action?,
                              file: StaticString = #filePath, line: UInt = #line) async {
        let actual = await driver.update(x: x, y: y, at: time, enabled: enabled)
        XCTAssertEqual(actual, expected, file: file, line: line)
    }

    private final class PlaybackSpy: BubbleLevelHapticPlayback {
        var supportsHaptics = true
        var actions: [BubbleLevelHapticPolicy.Action] = []
        var stops = 0
        var failNext = false
        var waitNext = false
        var onWait: (() -> Void)?
        private var pending: CheckedContinuation<Void, Never>?
        private enum Failure: Error { case interrupted }

        func play(_ action: BubbleLevelHapticPolicy.Action) async throws {
            if failNext { failNext = false; throw Failure.interrupted }
            if waitNext {
                waitNext = false
                await withCheckedContinuation { continuation in pending = continuation; onWait?() }
            }
            actions.append(action)
        }
        func stop() { stops += 1 }
        func finishWaiting() { pending?.resume(); pending = nil }
    }
}

private final class BubbleHapticAudioFrameCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    func add(_ frames: Int) { lock.lock(); value += frames; lock.unlock() }
    var frames: Int { lock.lock(); defer { lock.unlock() }; return value }
}
