import CoreGraphics
import CoreVideo
import XCTest
@testable import ShotGuide

/// HZSYNC1117: the picture's own turn between two frames is what the sync estimator compares with the
/// motion history, so the measurement must read a known turn back.
final class HorizonLockSyncMonitorTests: XCTestCase {
    /// A textured scene (deterministic blobs and bars) drawn turned by `degrees` about the centre.
    private func scene(width: Int = 512, height: Int = 288, degrees: Double, shiftX: Double = 0) throws -> CVPixelBuffer {
        var created: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_OneComponent8,
                            [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary] as CFDictionary, &created)
        let buffer = try XCTUnwrap(created)
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let context = try XCTUnwrap(CGContext(
            data: CVPixelBufferGetBaseAddress(buffer), width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: CGImageAlphaInfo.none.rawValue))
        context.setFillColor(gray: 0.5, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.translateBy(x: CGFloat(width) / 2 + shiftX, y: CGFloat(height) / 2)
        context.rotate(by: degrees * .pi / 180)
        var seed: UInt64 = 0x5eed
        func next() -> Double {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Double(seed >> 11) / Double(1 << 53)
        }
        for _ in 0..<160 {
            context.setFillColor(gray: next(), alpha: 1)
            let size = 4 + next() * 22
            let rect = CGRect(x: (next() - 0.5) * 420, y: (next() - 0.5) * 320, width: size, height: size * (0.4 + next()))
            if next() < 0.5 { context.fillEllipse(in: rect) } else { context.fill(rect) }
        }
        return buffer
    }

    func testMeasuresAKnownTurn() throws {
        let still = try scene(degrees: 0)
        let turned = try scene(degrees: 3)
        let turn = try XCTUnwrap(HorizonLockSyncMonitor.imageTurnRadians(from: still, to: turned))
        XCTAssertEqual(abs(turn) * 180 / .pi, 3, accuracy: 0.15)
        let back = try XCTUnwrap(HorizonLockSyncMonitor.imageTurnRadians(from: turned, to: still))
        XCTAssertEqual(back, -turn, accuracy: 0.15 * .pi / 180, "Turning back must read the opposite sign")
    }

    func testATurnWithASideShiftStillReadsTheTurn() throws {
        let still = try scene(degrees: 0)
        let moved = try scene(degrees: -2, shiftX: 9)
        let turn = try XCTUnwrap(HorizonLockSyncMonitor.imageTurnRadians(from: still, to: moved))
        XCTAssertEqual(abs(turn) * 180 / .pi, 2, accuracy: 0.15)
    }

    /// Prints the per-measurement cost on the device (the worker runs at most 20 a second).
    func testMeasurementCost() throws {
        let still = try scene(degrees: 0)
        let turned = try scene(degrees: 1.5)
        _ = HorizonLockSyncMonitor.imageTurnRadians(from: still, to: turned)
        let start = ProcessInfo.processInfo.systemUptime
        let runs = 20
        for _ in 0..<runs { _ = HorizonLockSyncMonitor.imageTurnRadians(from: still, to: turned) }
        let milliseconds = (ProcessInfo.processInfo.systemUptime - start) / Double(runs) * 1000
        print("HZSYNCCOST registration_ms=\(String(format: "%.2f", milliseconds)) size=512x288")
        XCTAssertLessThan(milliseconds, 40)
    }

    func testNoTurnReadsNearZero() throws {
        let still = try scene(degrees: 0)
        let turn = try XCTUnwrap(HorizonLockSyncMonitor.imageTurnRadians(from: still, to: try scene(degrees: 0)))
        XCTAssertLessThan(abs(turn) * 180 / .pi, 0.1)
    }

    func testStorageKeyIsOrientationFree() {
        XCTAssertEqual(HorizonLockSyncMonitor.storageKey(camera: "wide.1", width: 1080, height: 1920, frameRate: 29.97),
                       HorizonLockSyncMonitor.storageKey(camera: "wide.1", width: 1920, height: 1080, frameRate: 30))
    }

    /// Sensors read out at different speeds, so the front and back cameras keep separate offsets.
    func testStorageKeyIsPerCamera() {
        XCTAssertNotEqual(HorizonLockSyncMonitor.storageKey(camera: "wide.1", width: 1920, height: 1080, frameRate: 30),
                          HorizonLockSyncMonitor.storageKey(camera: "wide.2", width: 1920, height: 1080, frameRate: 30))
    }

    func testChangingTheCameraStartsANewMeasurement() {
        let defaults = UserDefaults(suiteName: "HorizonLockSyncMonitorTests")!
        defaults.removePersistentDomain(forName: "HorizonLockSyncMonitorTests")
        let monitor = HorizonLockSyncMonitor(defaults: defaults) { _ in nil }
        monitor.setCamera("wide.1")
        XCTAssertEqual(monitor.report(final: false)["camera"], "wide.1")
        monitor.setCamera("wide.2")
        XCTAssertEqual(monitor.report(final: false)["camera"], "wide.2")
        XCTAssertEqual(monitor.report(final: false)["format"], "unknown")
        XCTAssertNil(monitor.baseOffsetSeconds)
    }
}

/// REMAIN1120: interval tally (B4/E7), pool failure gate (D5), background GPU gate.
final class RemainingFixesPolicyTests: XCTestCase {
    func testIntervalTallyCountsSavesNotAttempts() {
        var tally = PhotoIntervalTally()
        XCTAssertFalse(tally.record(saved: true))
        XCTAssertFalse(tally.record(saved: false))
        XCTAssertFalse(tally.record(saved: true))
        XCTAssertEqual(tally.savedShots, 2)
    }

    func testIntervalTallyEndsAfterRepeatedFailuresInARow() {
        var tally = PhotoIntervalTally()
        XCTAssertFalse(tally.record(saved: false))
        XCTAssertFalse(tally.record(saved: false))
        XCTAssertFalse(tally.record(saved: true), "a save resets the run")
        XCTAssertFalse(tally.record(saved: false))
        XCTAssertFalse(tally.record(saved: false))
        XCTAssertTrue(tally.record(saved: false))
        XCTAssertEqual(tally.savedShots, 1)
    }

    func testPoolFailureGateStopsRetryingAndLogsOnce() {
        var gate = PixelBufferPoolFailureGate()
        var logged = 0
        for _ in 0..<PixelBufferPoolFailureGate.attemptLimit {
            XCTAssertFalse(gate.isBlocked("a"))
            if gate.recordFailure("a") { logged += 1 }
        }
        XCTAssertEqual(logged, 1)
        XCTAssertTrue(gate.isBlocked("a"))
        XCTAssertFalse(gate.isBlocked("b"), "another format starts over")
        gate.recordSuccess()
        XCTAssertFalse(gate.isBlocked("a"))
    }

    func testBackgroundGateBlocksGPUWait() {
        GPUForegroundGate.setForeground(false)
        XCTAssertFalse(GPUForegroundGate.allowsGPUWait)
        GPUForegroundGate.setForeground(true)
        XCTAssertTrue(GPUForegroundGate.allowsGPUWait)
    }
}
