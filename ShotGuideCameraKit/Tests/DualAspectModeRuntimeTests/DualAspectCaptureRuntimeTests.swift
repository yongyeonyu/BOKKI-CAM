#if os(iOS)
import AVFoundation
import CameraCore
import CoreGraphics
import CoreMedia
import DualAspectModeRuntime
import MultiCameraModes
import XCTest

final class DualAspectCaptureRuntimeTests: XCTestCase {
    func testStartReservationRejectsReentryAndStopCancelsSuspendedStart() async {
        let checkpointGate = DualAspectStartCheckpointGate()
        let runtime = DualAspectCaptureRuntime(
            verticalFrameSink: DualAspectRuntimeTestFrameSink(),
            horizontalFrameSink: DualAspectRuntimeTestFrameSink()
        )
        let request = DualAspectCaptureRequest(
            verticalLensID: nil,
            horizontalLensID: nil,
            verticalResolution: .hd1080,
            horizontalResolution: .hd1080,
            verticalFrameRate: 30,
            horizontalFrameRate: 30,
            verticalCropCenter: CGPoint(x: 0.5, y: 0.5),
            horizontalCropCenter: CGPoint(x: 0.5, y: 0.5),
            rotationAngle: 90,
            physicalOrientation: .portrait,
            sourcePolicy: .independentSensors,
            verticalMirror: false,
            horizontalMirror: false,
            verticalOrientation: .landscapeRight,
            horizontalOrientation: .portraitUpsideDown
        )
        let pendingStart = Task {
            _ = try await runtime.start(request: request) {
                await checkpointGate.hold()
            }
        }
        await checkpointGate.waitUntilHeld()

        do {
            _ = try await runtime.start(request: request)
            XCTFail("A second start must be rejected while the first checkpoint is suspended.")
        } catch DualAspectRuntimeError.configurationFailed(let reason) {
            XCTAssertEqual(reason, "The Dual Aspect independent sensor graph is already running.")
        } catch {
            XCTFail("Unexpected second-start error: \(error)")
        }

        do {
            try await runtime.stop()
        } catch {
            XCTFail("Stopping a pending start should not fail: \(error)")
        }
        await checkpointGate.release()

        do {
            _ = try await pendingStart.value
            XCTFail("Stopping must invalidate the suspended start operation.")
        } catch is CancellationError {
        } catch {
            XCTFail("Unexpected pending-start error: \(error)")
        }

        do {
            _ = try await runtime.start(request: request)
            XCTFail("The cancelled start must release its start reservation.")
        } catch DualAspectRuntimeError.unsupported(let reason) {
            XCTAssertEqual(reason, "lensesRequired")
        } catch {
            XCTFail("Unexpected retry error: \(error)")
        }
    }
}

private actor DualAspectStartCheckpointGate {
    private var isHeld = false
    private var entryWaiters: [CheckedContinuation<Void, Never>] = []
    private var releaseContinuation: CheckedContinuation<Void, Never>?

    func hold() async {
        isHeld = true
        entryWaiters.forEach { $0.resume() }
        entryWaiters.removeAll()
        await withCheckedContinuation { releaseContinuation = $0 }
    }

    func waitUntilHeld() async {
        guard !isHeld else { return }
        await withCheckedContinuation { entryWaiters.append($0) }
    }

    func release() {
        releaseContinuation?.resume()
        releaseContinuation = nil
    }
}

private final class DualAspectRuntimeTestFrameSink: DualAspectPreviewFrameSink, @unchecked Sendable {
    var orientationResolutionSnapshot: CameraOrientationResolution? { nil }

    func setOrientationResolution(_ resolution: CameraOrientationResolution?) {}

    func receive(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {}
}
#endif
