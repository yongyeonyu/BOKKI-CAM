import CameraCore
import Foundation
import Synchronization
import Testing

struct CaptureCallbackDeadlineTests {
    @Test func audioRecoveryKeepsTheOriginalFormatExtension() throws {
        let manager = FileManager.default
        let directory = manager.temporaryDirectory.appendingPathComponent("RECSP1015A-audio-\(UUID())")
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: directory) }
        let source = directory.appendingPathComponent("microphone.wav")
        let bytes = Data("owned audio recovery fixture".utf8)
        try bytes.write(to: source)
        #expect(CaptureCallbackDeadline.preserveIncompleteOutput(at: source))
        let files = try manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent != source.lastPathComponent }
        let recovery = try #require(files.first)
        #expect(recovery.pathExtension == "wav")
        try manager.removeItem(at: source)
        #expect(try Data(contentsOf: recovery) == bytes)
    }
    @Test func timeoutRecoveryDoesNotOverwriteOrLoseSourceBytes() throws {
        let manager = FileManager.default
        let directory = manager.temporaryDirectory.appendingPathComponent("RECSP1015A-\(UUID())")
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: directory) }
        let source = directory.appendingPathComponent("writer.mov")
        let bytes = Data("owned test recording".utf8)
        try bytes.write(to: source)
        #expect(CaptureCallbackDeadline.preserveIncompleteOutput(at: source))
        #expect(CaptureCallbackDeadline.preserveIncompleteOutput(at: source))
        let recovered = try manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent != source.lastPathComponent }
        #expect(recovered.count == 2)
        try manager.removeItem(at: source) // Simulated AVAssetWriter cancellation of this test's output.
        for url in recovered { #expect(try Data(contentsOf: url) == bytes) }
        #expect(!CaptureCallbackDeadline.preserveIncompleteOutput(at: source))
    }
    @Test func synchronousCompletionWinsAndDoesNotRunTimeoutCleanup() async {
        let cleanups = Mutex(0)
        let result = await CaptureCallbackDeadline.value(timeout: 0.05, timeoutValue: -1,
            onTimeout: { cleanups.withLock { $0 += 1 } }) { completion in completion(42) }
        try? await Task.sleep(for: .milliseconds(100))
        #expect(result == 42)
        #expect(cleanups.withLock { $0 } == 0)
    }
    @Test func aMissingCallbackReleasesTheWaitAndRunsCleanupOnce() async {
        let cleanups = Mutex(0)
        let result = await CaptureCallbackDeadline.value(timeout: 0.01, timeoutValue: false,
            onTimeout: { cleanups.withLock { $0 += 1 } }) { _ in }
        #expect(!result)
        #expect(cleanups.withLock { $0 } == 1)
    }
    @Test func duplicateAndLateCallbacksCannotResumeTheContinuationAgain() async {
        let result = await CaptureCallbackDeadline.value(timeout: 0.01, timeoutValue: -1) { completion in
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.05) {
                completion(1); completion(2)
            }
        }
        #expect(result == -1)
        try? await Task.sleep(for: .milliseconds(100))
    }
    @Test func cancelledCallerStillCompletesDurableCallbackOwnership() async {
        let task = Task {
            await CaptureCallbackDeadline.value(timeout: 1, timeoutValue: -1) { completion in
                DispatchQueue.global().asyncAfter(deadline: .now() + 0.01) { completion(7) }
            }
        }
        task.cancel()
        #expect(await task.value == 7)
    }
}
