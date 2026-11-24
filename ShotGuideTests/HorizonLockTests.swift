import AVFoundation
import CameraCore
import CoreMedia
import CoreVideo
import XCTest
import simd
import SensorEngine
@testable import ShotGuide

final class HorizonLockTests: XCTestCase {
    func testSTBAUT1011GyroHistoryUsesFrameTimeAndRejectsMotionGaps() throws {
        let timeline = HorizonLockMotionTimeline()
        timeline.append(HorizonLockMotionSample(hostTimestamp: 1, rollRadians: 0,
                                                rotationRate: SIMD3(0, 0, 0)))
        timeline.append(HorizonLockMotionSample(hostTimestamp: 1.1, rollRadians: 0,
                                                rotationRate: SIMD3(2, 4, 6)))
        let rate = try XCTUnwrap(timeline.rotationRate(at: 1.025))
        XCTAssertEqual(rate.x, 0.5, accuracy: 0.000001)
        XCTAssertEqual(rate.y, 1, accuracy: 0.000001)
        XCTAssertEqual(rate.z, 1.5, accuracy: 0.000001)
        XCTAssertNil(timeline.rotationRate(at: 1.5))
        timeline.append(HorizonLockMotionSample(hostTimestamp: 2, rollRadians: 0,
                                                rotationRate: SIMD3(10, 10, 10)))
        XCTAssertNil(timeline.rotationRate(at: 1.5), "Do not integrate across a motion outage")
        timeline.reset()
        XCTAssertNil(timeline.rotationRate(at: 2))
    }

    // HZSEIS1024 re-enabled the gyro translation path that STBOF1015A had switched off, so the
    // active-path assertions this test kept commented out are now the contract.
    func testHZSEIS1024GyroTranslationShiftsCoreImageAndMetalFrames() throws {
        for metal in [false, true] {
            let source = TestMotionSource()
            let processor = HorizonLockFrameProcessor(mode: .lock360, motionSource: source,
                metalRendererEnabled: metal, translationEnabled: true)
            XCTAssertTrue(processor.translationEnabledValue)
            XCTAssertTrue(processor.rollEnabledValue)
            processor.setStabilizationProjection(fieldOfView: 70, zoom: 1)
            try processor.start()
            defer { processor.stop() }
            var frames: [HorizonLockFrame] = []
            for n in 0..<3 {
                let t = 1 + Double(n) / 30
                source.emit(HorizonLockMotionSample(hostTimestamp: t, rollRadians: 0,
                                                    rotationRate: SIMD3(0, 0.4, 0)))
                frames.append(try XCTUnwrap(processor.process(try makePatternSample(width: 160, height: 120,
                    timestamp: CMTime(seconds: t, preferredTimescale: 600)))))
            }
            let first = try XCTUnwrap(frames.first), last = try XCTUnwrap(frames.last)
            XCTAssertEqual(first.transform.translationX, 0)
            XCTAssertLessThan(last.transform.translationX, -1)
            XCTAssertEqual(last.transform.translationY, 0)
            XCTAssertEqual(first.transform.outputDimensions, last.transform.outputDimensions)
            func bytes(_ frame: HorizonLockFrame) throws -> Data {
                let buffer = try XCTUnwrap(CMSampleBufferGetImageBuffer(frame.sampleBuffer))
                CVPixelBufferLockBaseAddress(buffer, .readOnly)
                defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
                let base = try XCTUnwrap(CVPixelBufferGetBaseAddress(buffer))
                var pixels = Data()
                for y in 0..<CVPixelBufferGetHeight(buffer) {
                    pixels.append(Data(bytes: base.advanced(by: y * CVPixelBufferGetBytesPerRow(buffer)),
                                       count: CVPixelBufferGetWidth(buffer) * 4))
                }
                return pixels
            }
            XCTAssertNotEqual(try bytes(first), try bytes(last), "Gyro translation must reach both renderers")
        }
    }

    /// LUTLIVE1101: with a live LUT the leveled frame is graded in the same render (even when the
    /// Metal renderer is enabled), counted, and clearing the LUT returns to the ungraded frame.
    func testLUTLIVE1101LiveLUTGradesLeveledFramesAndCounts() async throws {
        let items = try await CameraLUTLibrary().load()
        let item = try XCTUnwrap(items.first { $0.id == "shotguide-berlin_gray" })
        for metal in [false, true] {
            let source = TestMotionSource()
            let processor = HorizonLockFrameProcessor(mode: .lock360, motionSource: source,
                metalRendererEnabled: metal, translationEnabled: false)
            try processor.start()
            defer { processor.stop() }
            func centre(at t: Double) throws -> [UInt8] {
                source.emit(HorizonLockMotionSample(hostTimestamp: t, rollRadians: 0))
                let frame = try XCTUnwrap(processor.process(try makePatternSample(width: 160, height: 120,
                    timestamp: CMTime(seconds: t, preferredTimescale: 600))))
                let buffer = try XCTUnwrap(CMSampleBufferGetImageBuffer(frame.sampleBuffer))
                CVPixelBufferLockBaseAddress(buffer, .readOnly)
                defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
                let base = try XCTUnwrap(CVPixelBufferGetBaseAddress(buffer)).assumingMemoryBound(to: UInt8.self)
                let offset = (CVPixelBufferGetHeight(buffer) / 2) * CVPixelBufferGetBytesPerRow(buffer)
                    + (CVPixelBufferGetWidth(buffer) / 4) * 4
                return Array(UnsafeBufferPointer(start: base + offset, count: 4))
            }
            let plain = try centre(at: 1)
            processor.setLiveLUT(item, intensity: 1)
            let graded = try centre(at: 1.1)
            XCTAssertEqual(processor.liveLUTCounts.graded, 1)
            XCTAssertEqual(processor.liveLUTCounts.missed, 0)
            XCTAssertNotEqual(plain, graded, "metal=\(metal): the live LUT must change the leveled pixels")
            processor.setLiveLUT(nil, intensity: 0)
            XCTAssertEqual(try centre(at: 1.2), plain, "metal=\(metal): clearing the LUT restores the ungraded frame")
            XCTAssertEqual(processor.liveLUTCounts.graded, 0)
        }
    }

    func testHZFAST2701RotationUsesFrameTimeInsteadOfFutureMotion() throws {
        let source = TestMotionSource()
        let processor = HorizonLockFrameProcessor(mode: .lock360, motionSource: source,
                                                  translationEnabled: false)
        try processor.start()
        defer { processor.stop() }
        source.emit(HorizonLockMotionSample(hostTimestamp: 1, rollRadians: 0))
        source.emit(HorizonLockMotionSample(hostTimestamp: 1.1, rollRadians: 18 * .pi / 180))
        let frame = try XCTUnwrap(processor.process(try makePatternSample(
            width: 160, height: 120,
            timestamp: CMTime(seconds: 1.05, preferredTimescale: 600))))
        // HZSYNC1117: the roll is read where the middle of the picture was exposed, a little after the
        // presentation time (no exposure attached here, first frame: half the estimated readout).
        let captureOffset = HorizonLockCaptureTiming.centerCaptureOffsetSeconds(
            exposureSeconds: nil, frameIntervalSeconds: nil)
        XCTAssertGreaterThan(captureOffset, 0)
        XCTAssertEqual(frame.transform.rotationDegrees, 9 + 18 * captureOffset / 0.1, accuracy: 0.001)
        XCTAssertEqual(frame.transform.presentationTimestamp, 1.05, accuracy: 0.000001)
        // A historical clock offset must not select a much older angle or drop a frame.
        let offsetFrame = try XCTUnwrap(processor.process(try makePatternSample(
            width: 160, height: 120,
            timestamp: CMTime(seconds: 3, preferredTimescale: 600))))
        XCTAssertEqual(offsetFrame.transform.rotationDegrees, 18, accuracy: 0.001)
    }

    func testHZFAST2701PrefetchedMotionAdoptsReadyStream() async throws {
#if targetEnvironment(simulator)
        throw XCTSkip("Requires physical Core Motion")
#else
        CoreMotionHorizonLockSource.cancelPrefetch()
        CoreMotionHorizonLockSource.prefetch()
        defer { CoreMotionHorizonLockSource.cancelPrefetch() }
        let source = try XCTUnwrap(CoreMotionHorizonLockSource.consumePrefetched())
        defer { source.stop() }
        let deadline = ProcessInfo.processInfo.systemUptime + 5
        while source.readiness == .starting && ProcessInfo.processInfo.systemUptime < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(source.readiness, .ready)
        let delivered = expectation(description: "adopted motion stream delivers")
        delivered.assertForOverFulfill = false
        let state = source.start({ sample in
            if sample.hostTimestamp.isFinite { delivered.fulfill() }
        }, readinessHandler: { _ in })
        XCTAssertEqual(state, .ready, "Adoption must not restart a ready sensor")
        await fulfillment(of: [delivered], timeout: 2)
#endif
    }

    // RELREVIEW1124: the processor's own pre-start `stop()` used to kill the prefetched stream, so `start` always began cold.
    func testRELREVIEW1124ProcessorStartAdoptsThePrefetchedStreamInsteadOfRestartingIt() async throws {
#if targetEnvironment(simulator)
        throw XCTSkip("Requires physical Core Motion")
#else
        CoreMotionHorizonLockSource.cancelPrefetch()
        CoreMotionHorizonLockSource.prefetch()
        defer { CoreMotionHorizonLockSource.cancelPrefetch() }
        let processor = HorizonLockFrameProcessor(mode: .lock360)
        defer { processor.stop() }
        try await Task.sleep(for: .milliseconds(1500))   // the prefetched stream warms up while the session is built
        let readiness = try processor.start()
        XCTAssertEqual(readiness, .ready, "a warm prefetched stream is ready at once; a cold start would answer .starting")
#endif
    }

    func testIP11OPT001NativePassthroughBecomesReadyWithoutClaimingRenderedFrames() throws {
        let source = TestMotionSource()
        let processor = HorizonLockFrameProcessor(mode: .lock360, motionSource: source)
        processor.setForcePassthrough(true)
        let sample = try makePatternSample(width: 16, height: 16,
            timestamp: CMTime(seconds: 1, preferredTimescale: 600))
        XCTAssertNotNil(processor.process(sample))
        XCTAssertEqual(processor.nativePassthroughFrameCount, 0)
        try processor.start()
        defer { processor.stop() }
        source.emit(HorizonLockMotionSample(hostTimestamp: 1, rollRadians: 0))
        for index in 0..<3 {
            let input = try makePatternSample(width: 16, height: 16,
                timestamp: CMTime(seconds: 1 + Double(index) / 30, preferredTimescale: 600))
            let output = try XCTUnwrap(processor.process(input))
            XCTAssertTrue(output.sampleBuffer === input, "Native fallback must preserve original pixels")
        }
        XCTAssertEqual(processor.nativePassthroughFrameCount, 3)
        XCTAssertEqual(processor.renderedFrameCount, 0)
        XCTAssertTrue(CameraCaptureService.horizonPipelineReady(renderedFrames: 0,
            audioRequired: true, inputChannels: 1, sampleRate: 48000, recordingAudioMode: true,
            nativePassthroughFrames: processor.nativePassthroughFrameCount))
        XCTAssertFalse(CameraCaptureService.horizonPipelineReady(renderedFrames: 0,
            audioRequired: true, inputChannels: 0, sampleRate: 48000, recordingAudioMode: true,
            nativePassthroughFrames: 3))
        processor.stop()
        XCTAssertEqual(processor.nativePassthroughFrameCount, 0)
        try processor.start()
        XCTAssertEqual(processor.nativePassthroughFrameCount, 0)
        processor.setForcePassthrough(false)
        XCTAssertEqual(processor.nativePassthroughFrameCount, 0)
    }

    func testHZICN9221ALandscapeActivationUsesItsInitialCardinalReference() throws {
        for baseDegrees in [0.0, 90.0, -90.0] {
            let source = TestMotionSource()
            let processor = HorizonLockFrameProcessor(mode: .lock360, motionSource: source)
            processor.setOrientation(baseRotationDegrees: baseDegrees, mirrored: false)
            XCTAssertEqual(source.fallbackRollRadians, baseDegrees * .pi / 180, accuracy: 0.000_001)
            try processor.start()
            defer { processor.stop() }

            source.emit(HorizonLockMotionSample(
                hostTimestamp: 1,
                rollRadians: baseDegrees * .pi / 180
            ))
            let frame = try XCTUnwrap(processor.process(try makePatternSample(
                width: 160,
                height: 120,
                timestamp: CMTime(seconds: 1, preferredTimescale: 600)
            )))
            XCTAssertEqual(frame.transform.rotationDegrees, 0, accuracy: 0.000_001)
        }
    }

    func testHZICN9221ARunningLockKeepsItsActivationReference() throws {
        let source = TestMotionSource()
        let processor = HorizonLockFrameProcessor(mode: .lock360, motionSource: source)
        processor.setOrientation(baseRotationDegrees: 90, mirrored: false)
        try processor.start()
        defer { processor.stop() }

        processor.setOrientation(baseRotationDegrees: 0, mirrored: false)
        XCTAssertEqual(source.fallbackRollRadians, .pi / 2, accuracy: 0.000_001)
        source.emit(HorizonLockMotionSample(hostTimestamp: 1, rollRadians: .pi / 2))
        let frame = try XCTUnwrap(processor.process(try makePatternSample(
            width: 160,
            height: 120,
            timestamp: CMTime(seconds: 1, preferredTimescale: 600)
        )))
        XCTAssertEqual(frame.transform.rotationDegrees, 0, accuracy: 0.000_001)
    }

    func testVIDHZ913A1GravityRollUsesImagePlaneAndHoldsFlatDegeneracy() throws {
        let uprightRoll = try XCTUnwrap(
            CoreMotionHorizonLockSource.rollRadians(gravityX: 0, gravityY: -1)
        )
        XCTAssertEqual(
            uprightRoll,
            0,
            accuracy: 0.000_001
        )
        XCTAssertEqual(
            CoreMotionHorizonLockSource.rollRadians(gravityX: -1, gravityY: 0) ?? 0,
            .pi / 2,
            accuracy: 0.000_001
        )
        XCTAssertNil(CoreMotionHorizonLockSource.rollRadians(gravityX: 0.01, gravityY: 0.01))
        let flatRoll = try XCTUnwrap(
            CoreMotionHorizonLockSource.resolvedRollRadians(
                gravityX: 0.01,
                gravityY: 0.01,
                fallback: nil
            )
        )
        XCTAssertEqual(flatRoll, 0, accuracy: 0.000_001)
        let heldRoll = try XCTUnwrap(
            CoreMotionHorizonLockSource.resolvedRollRadians(
                gravityX: 0.01,
                gravityY: 0.01,
                fallback: .pi / 6
            )
        )
        XCTAssertEqual(heldRoll, .pi / 6, accuracy: 0.000_001)
    }

    func testHORIZ914C1MotionSampleKeepsLegacyInitializerAndOptionalSensorData() {
        let legacy = HorizonLockMotionSample(hostTimestamp: 1, rollRadians: 0)
        XCTAssertNil(legacy.quaternion)
        XCTAssertNil(legacy.gravity)
        XCTAssertNil(legacy.rotationRate)
        XCTAssertNil(legacy.sensorCardinalDegrees)

        let quaternion = simd_quatd(angle: .pi / 4, axis: SIMD3(0.0, 0.0, 1.0))
        let gravity = SIMD3(-1.0, 0.0, 0.0)
        let rotationRate = SIMD3(0.0, 0.0, 1.0)
        let sample = HorizonLockMotionSample(
            hostTimestamp: 2,
            rollRadians: .pi / 2,
            quaternion: quaternion,
            gravity: gravity,
            rotationRate: rotationRate,
            sensorCardinalDegrees: 90
        )

        XCTAssertEqual(sample.quaternion, quaternion)
        XCTAssertEqual(sample.gravity, gravity)
        XCTAssertEqual(sample.rotationRate, rotationRate)
        XCTAssertEqual(sample.sensorCardinalDegrees, 90)
    }

    func testHORIZ914C1SensorCardinalsUseFourDirectionsAndHysteresis() {
        let cases: [(x: Double, y: Double, degrees: Double)] = [
            (0, -1, 0),
            (-1, 0, 90),
            (0, 1, 180),
            (1, 0, -90)
        ]
        for item in cases {
            XCTAssertEqual(
                CoreMotionHorizonLockSource.sensorCardinalDegrees(
                    gravityX: item.x,
                    gravityY: item.y
                ),
                item.degrees
            )
        }

        var estimator = HorizonLockSensorCardinalEstimator()
        XCTAssertEqual(estimator.update(gravity: gravity(forRollDegrees: 0)), 0)
        XCTAssertEqual(estimator.update(gravity: gravity(forRollDegrees: 49)), 0)
        XCTAssertEqual(estimator.update(gravity: gravity(forRollDegrees: 51)), 90)
        XCTAssertEqual(estimator.update(gravity: gravity(forRollDegrees: 41)), 90)
        XCTAssertEqual(estimator.update(gravity: gravity(forRollDegrees: 39)), 0)
        XCTAssertNil(estimator.update(gravity: SIMD3(0.01, 0.01, 0.98)))
    }

    func testHORIZ914C1QuaternionDeltaUsesInverseRelativeTwistForNonIdentityAttitude() throws {
        let theta: Double = 30 * .pi / 180
        let q0 = simd_quatd(angle: -.pi / 2, axis: SIMD3(1.0, 0.0, 0.0))
        let q1 = simd_quatd(angle: -theta, axis: SIMD3(0.0, 0.0, 1.0)) * q0
        let delta = try XCTUnwrap(
            HorizonLockRollEstimator.opticalZDeltaRadians(from: q0, to: q1)
        )
        let signEquivalentDelta = try XCTUnwrap(
            HorizonLockRollEstimator.opticalZDeltaRadians(from: -q0, to: -q1)
        )

        XCTAssertEqual(delta, theta, accuracy: 0.000_001)
        XCTAssertEqual(signEquivalentDelta, theta, accuracy: 0.000_001)
        let down = SIMD3<Double>(0, 0, -1)
        let initialGravity = q0.act(down)
        let rotatedGravity = q1.act(down)
        XCTAssertEqual(initialGravity.y, -1, accuracy: 0.000_001)
        XCTAssertEqual(rotatedGravity.x, -sin(theta), accuracy: 0.000_001)
        XCTAssertEqual(rotatedGravity.y, -cos(theta), accuracy: 0.000_001)
        XCTAssertEqual(
            HorizonLockRollEstimator.opticalZDeltaRadians(from: q0, to: -q1) ?? 0,
            theta,
            accuracy: 0.000_001
        )
        XCTAssertEqual(
            CoreMotionHorizonLockSource.rollRadians(
                gravityX: -sin(theta),
                gravityY: -cos(theta)
            ) ?? 0,
            theta,
            accuracy: 0.000_001
        )
    }

    func testHORIZ914C1FlatInitialFallbackIsPhysicalPortraitAndNotCardinal() throws {
        var estimator = HorizonLockRollEstimator()
        estimator.setFallbackRollRadians(.pi / 2)

        let estimate = try XCTUnwrap(estimator.update(
            timestamp: 0,
            quaternion: simd_quatd(angle: 0, axis: SIMD3(0.0, 0.0, 1.0)),
            gravity: SIMD3(0.0, 0.0, -1.0)
        ))
        XCTAssertEqual(estimate.rollRadians, .pi / 2, accuracy: 0.000_001)
        XCTAssertNil(estimate.sensorCardinalDegrees)

        estimator.setFallbackRollRadians(.pi / 2)
        let unchanged = try XCTUnwrap(estimator.update(
            timestamp: 0.01,
            quaternion: nil,
            gravity: SIMD3(0.0, 0.0, -1.0)
        ))
        XCTAssertEqual(unchanged.rollRadians, .pi / 2, accuracy: 0.000_001)
        XCTAssertNil(unchanged.sensorCardinalDegrees)
    }

    func testHORIZ914C1LateScreenFallbackPreservesRelativeMotionUntilGravityResolves() throws {
        var estimator = HorizonLockRollEstimator()
        _ = estimator.update(timestamp: 0, quaternion: nil, gravity: SIMD3(0, 0, -1))
        _ = estimator.update(
            timestamp: 0.1, quaternion: nil, gravity: SIMD3(0, 0, -1),
            rotationRate: SIMD3(0, 0, .pi)
        )
        estimator.setFallbackRollRadians(.pi / 2)
        XCTAssertEqual(estimator.rollRadians, .pi / 2 + .pi * 0.1, accuracy: 0.000_001)
        _ = estimator.update(timestamp: 0.2, quaternion: nil, gravity: SIMD3(0, -1, 0))
        let resolved = estimator.rollRadians
        estimator.setFallbackRollRadians(0)
        XCTAssertEqual(estimator.rollRadians, resolved, accuracy: 0.000_001)
    }

    /// A full-turn lock must stay orientation agnostic, so a cardinal change
    /// may not restart the correction, trim the motion history, or withhold a
    /// frame. The pre-boundary frame is delivered with the mapping that was in
    /// effect when it was captured.
    func testHZOPT916A1FullTurnOrientationChangeKeepsFramesAndOldMapping() throws {
        let source = TestMotionSource()
        let processor = HorizonLockFrameProcessor(mode: .lock360, motionSource: source)
        try processor.start()
        defer { processor.stop() }
        source.emit(HorizonLockMotionSample(hostTimestamp: 1, rollRadians: 0))
        source.rebasesFallback = true
        processor.setOrientation(baseRotationDegrees: 90, mirrored: false, effectiveHostTimestamp: 2)
        source.emit(HorizonLockMotionSample(hostTimestamp: 1.9, rollRadians: 0))
        let oldFrame = try makePatternSample(
            width: 160, height: 120, timestamp: CMTime(seconds: 1.9, preferredTimescale: 600)
        )
        // The pre-boundary frame is delivered with its original presentation
        // timestamp and fixed raster.
        let delivered = try XCTUnwrap(
            processor.process(oldFrame),
            "a cardinal change must not drop the frames that straddle it"
        )
        XCTAssertEqual(
            CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(delivered.sampleBuffer)),
            1.9,
            accuracy: 0.000_001
        )
        XCTAssertEqual(processor.readiness, .ready)

        source.emit(HorizonLockMotionSample(hostTimestamp: 2, rollRadians: .pi / 2))
        let frame = try makePatternSample(
            width: 160, height: 120, timestamp: CMTime(seconds: 2, preferredTimescale: 600)
        )
        let current = try XCTUnwrap(processor.process(frame))
        XCTAssertEqual(
            CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(current.sampleBuffer)),
            2,
            accuracy: 0.000_001
        )
        XCTAssertEqual(current.transform.outputDimensions, delivered.transform.outputDimensions)
    }

    /// The processor continues delivering a fixed raster across an orientation
    /// boundary. Physical preview orientation remains a device validation gate.
    func testHZOPT916A1FullTurnOrientationChangeKeepsFrameRaster() throws {
        let source = TestMotionSource()
        let processor = HorizonLockFrameProcessor(mode: .lock360, motionSource: source)
        processor.setOrientation(baseRotationDegrees: 0, mirrored: false)
        try processor.start()
        defer { processor.stop() }

        source.emit(HorizonLockMotionSample(hostTimestamp: 1, rollRadians: 0))
        let portrait = try XCTUnwrap(processor.process(try makePatternSample(
            width: 160, height: 120, timestamp: CMTime(seconds: 1, preferredTimescale: 600)
        )))
        XCTAssertEqual(
            CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(portrait.sampleBuffer)),
            1,
            accuracy: 0.000_001
        )

        // The capture connection changes orientation while motion continues.
        source.emit(HorizonLockMotionSample(hostTimestamp: 2, rollRadians: .pi / 2))
        let landscape = try XCTUnwrap(processor.process(try makePatternSample(
            width: 160, height: 120,
            timestamp: CMTime(seconds: 2, preferredTimescale: 600)
        )))
        XCTAssertEqual(landscape.transform.outputDimensions, portrait.transform.outputDimensions)

        processor.setOrientation(baseRotationDegrees: 90, mirrored: false, effectiveHostTimestamp: 2.5)
        source.emit(HorizonLockMotionSample(hostTimestamp: 3, rollRadians: .pi / 2))
        let rebound = try XCTUnwrap(processor.process(try makePatternSample(
            width: 160, height: 120, timestamp: CMTime(seconds: 3, preferredTimescale: 600)
        )))
        XCTAssertEqual(
            CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(rebound.sampleBuffer)),
            3,
            accuracy: 0.000_001
        )
        XCTAssertEqual(
            rebound.transform.outputDimensions.width,
            portrait.transform.outputDimensions.width
        )
        XCTAssertEqual(
            rebound.transform.outputDimensions.height,
            portrait.transform.outputDimensions.height
        )
    }

    /// Regression guard for the reported jump: the correction must never leap a
    /// whole turn when the base is re-referenced while the device keeps rolling.
    func testHZOPT916A1FullTurnCorrectionNeverWrapsAcrossCardinalChanges() throws {
        let source = TestMotionSource()
        let processor = HorizonLockFrameProcessor(mode: .lock360, motionSource: source)
        processor.setOrientation(baseRotationDegrees: 0, mirrored: false)
        try processor.start()
        defer { processor.stop() }

        var base = 0.0
        var previousRotation: Double?
        for step in 0...36 {
            let degrees = Double(step) * 10
            let cardinal = (degrees / 90).rounded(.down) * 90
            if cardinal != base {
                base = cardinal
                processor.setOrientation(baseRotationDegrees: base, mirrored: false)
            }
            let timestamp = 1 + Double(step) * 0.05
            source.emit(HorizonLockMotionSample(
                hostTimestamp: timestamp,
                rollRadians: degrees * .pi / 180
            ))
            let frame = try XCTUnwrap(
                processor.process(try makePatternSample(
                    width: 160, height: 120,
                    timestamp: CMTime(seconds: timestamp, preferredTimescale: 600)
                )),
                "frame \(step) was dropped"
            )
            let rotation = frame.transform.rotationDegrees
            if let previousRotation {
                XCTAssertLessThan(
                    abs(rotation - previousRotation),
                    180,
                    "the correction wrapped at \(degrees) degrees of device roll"
                )
            }
            previousRotation = rotation
        }
    }

    /// The gravity reading used to derive the roll is only trustworthy while the
    /// device still has a meaningful projection onto the screen plane. Near flat
    /// `atan2(-gx, -gy)` is dominated by sensor noise, and following it ramped
    /// the derived roll by tens of degrees as a phone was laid down, leaving 360
    /// mode rendering a quarter-turned image.
    func testHZOPT916B1NearFlatGravityIsNotUsedForTheRoll() {
        // The exact gravity sample that moved the correction 64 degrees in one
        // second on device while the phone was being laid down.
        XCTAssertNotNil(
            CoreMotionHorizonLockSource.rollRadians(
                gravityX: -0.266,
                gravityY: -0.083,
                outageSeconds: 0
            ),
            "the base threshold is used before a gravity outage"
        )
        XCTAssertNil(
            CoreMotionHorizonLockSource.rollRadians(
                gravityX: -0.266,
                gravityY: -0.083,
                outageSeconds: HorizonLockRollEstimator.gravityThresholdRelaxSeconds
            ),
            "the relaxed threshold rejects a 0.28 projection during a sustained outage"
        )
        XCTAssertNil(
            CoreMotionHorizonLockSource.rollRadians(gravityX: -0.010, gravityY: 0.017),
            "a phone lying flat has no image-plane roll at all"
        )
        // A phone held at a normal shooting angle is still fully usable.
        XCTAssertNotNil(
            CoreMotionHorizonLockSource.rollRadians(gravityX: -0.30, gravityY: -0.95)
        )
        XCTAssertNotNil(
            CoreMotionHorizonLockSource.rollRadians(gravityX: 0, gravityY: -1)
        )
        XCTAssertEqual(HorizonLockRollEstimator.gravityProjectionThresholdBase, 0.25)
        XCTAssertEqual(HorizonLockRollEstimator.gravityProjectionThresholdMax, 0.35)
    }

    /// A phone lying flat has no usable gravity roll, but it can still be spun
    /// in the plane and that rotation is real, so the gyroscope must carry it.
    /// It must not be allowed to carry it *indefinitely* though: a wrong
    /// estimate held while the device stays flat can never be unwound, which is
    /// exactly how 360 mode ended up frozen a quarter turn off.
    func testHZOPT916B1GyroCarriesTheRollOnlyBrieflyWithoutGravity() {
        var estimator = HorizonLockRollEstimator()
        let flat = SIMD3<Double>(-0.010, 0.017, -1.0)
        let twist = SIMD3<Double>(0, 0, 2.0)
        var timestamp = 0.0
        var rollAtTwoSeconds: Double?

        for _ in 0...600 {
            timestamp += 1.0 / 120
            _ = estimator.update(
                timestamp: timestamp,
                quaternion: nil,
                gravity: flat,
                rotationRate: twist
            )
            if rollAtTwoSeconds == nil, timestamp >= 2 {
                rollAtTwoSeconds = estimator.rollRadians
            }
        }

        // Free running for the whole five seconds would be ten radians.
        XCTAssertLessThan(
            abs(estimator.rollRadians),
            HorizonLockRollEstimator.gravityFreeRunLimitSeconds * 2.0 + 0.1
        )
        // Past the bridge the roll is held, so it stops growing.
        guard let rollAtTwoSeconds else {
            XCTFail("missing two-second sample")
            return
        }
        XCTAssertEqual(estimator.rollRadians, rollAtTwoSeconds, accuracy: 0.000_001)
    }

    /// The device scenario, replayed: a phone held at a normal angle is laid
    /// flat while 360 lock is running.
    ///
    /// These are the logged gravity vectors around the failure. The device
    /// reported 8.47 degrees of roll at a 0.627 projection, then 72.60 degrees
    /// at a 0.278 projection, then nothing usable at all. The old estimator
    /// followed the middle reading, the free-run carried it to 90.29 degrees,
    /// and because the phone stayed flat it never unwound: the correction sat
    /// at -90.29 degrees for the rest of the session and 360 mode rendered a
    /// quarter-turned image. Nothing in the test suite asserted that an
    /// excursion into the near-flat region has to come *back*.
    func testHZOPT916B1LayingThePhoneFlatDoesNotWindTheRoll() {
        var estimator = HorizonLockRollEstimator()
        var timestamp = 0.0
        let step = 1.0 / 120

        // Held at a normal shooting angle. `rollRadians(gravityX: -0.0924,
        // gravityY: -0.6206)` is the logged 8.47 degree reference.
        let held = SIMD3<Double>(-0.0924, -0.6206, -0.7790)
        for _ in 0..<120 {
            timestamp += step
            _ = estimator.update(
                timestamp: timestamp,
                quaternion: nil,
                gravity: held,
                rotationRate: nil
            )
        }
        let settled = estimator.rollRadians
        XCTAssertEqual(settled * 180 / .pi, 8.47, accuracy: 0.5)

        // The single bad reading, taken while the phone was nearly flat.
        timestamp += step
        _ = estimator.update(
            timestamp: timestamp,
            quaternion: nil,
            gravity: SIMD3<Double>(-0.2656, -0.0832, -0.9600),
            rotationRate: nil
        )
        XCTAssertEqual(
            estimator.lastGravityGate, .disagreed,
            "the dynamic base threshold admits the projection, but the inconsistent roll must be refused"
        )
        XCTAssertLessThan(
            abs(estimator.rollRadians - settled) * 180 / .pi, 1.0,
            "a refused reading must not move the estimate"
        )

        // Then the phone lies flat for five seconds.
        for _ in 0..<600 {
            timestamp += step
            _ = estimator.update(
                timestamp: timestamp,
                quaternion: nil,
                gravity: SIMD3<Double>(-0.016, 0.015, -1.0),
                rotationRate: nil
            )
        }

        XCTAssertEqual(estimator.lastGravityGate, .tooFlat)
        XCTAssertEqual(
            estimator.rollRadians, settled, accuracy: 0.000_001,
            "the roll must hold the last trustworthy horizon while the phone is flat"
        )
    }

    /// A gravity reading wildly inconsistent with the propagated roll is a
    /// bad measurement, not drift. Following it is what moved the correction
    /// 64 degrees in a single second on device.
    func testHZOPT916B1DisagreeingGravityReadingIsRefused() {
        var estimator = HorizonLockRollEstimator()
        var timestamp = 0.0
        let step = 1.0 / 120

        // Settle at a level 0 degrees, where gravity is fully usable.
        let level = SIMD3<Double>(0, -0.98, -0.20)
        for _ in 0..<120 {
            timestamp += step
            _ = estimator.update(
                timestamp: timestamp, quaternion: nil, gravity: level, rotationRate: nil
            )
        }
        XCTAssertEqual(estimator.lastGravityGate, .accepted)

        // A usable projection, but reporting 72 degrees of roll out of nowhere.
        timestamp += step
        _ = estimator.update(
            timestamp: timestamp,
            quaternion: nil,
            gravity: SIMD3<Double>(-0.90, -0.29, -0.33),
            rotationRate: nil
        )
        XCTAssertEqual(estimator.lastGravityGate, .disagreed)
        XCTAssertLessThan(
            abs(estimator.rollRadians) * 180 / .pi,
            HorizonLockRollEstimator.gravityAgreementDegrees,
            "the estimate must not jump to the bad reading"
        )
    }

    /// A cardinal change must not restart accumulated roll correction.
    func testHZOPT916A1UnifiedLockKeepsFramesAcrossOrientationChange() throws {
        let source = TestMotionSource()
        let processor = HorizonLockFrameProcessor(mode: .lock360, motionSource: source)
        processor.setOrientation(baseRotationDegrees: 0, mirrored: false)
        try processor.start()
        defer { processor.stop() }

        source.emit(HorizonLockMotionSample(hostTimestamp: 1, rollRadians: 10 * .pi / 180))
        let portrait = try XCTUnwrap(processor.process(try makePatternSample(
            width: 160, height: 120, timestamp: CMTime(seconds: 1, preferredTimescale: 600)
        )))
        XCTAssertEqual(
            CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(portrait.sampleBuffer)),
            1,
            accuracy: 0.000_001
        )

        source.emit(HorizonLockMotionSample(hostTimestamp: 1.9, rollRadians: 10 * .pi / 180))
        processor.setOrientation(baseRotationDegrees: 90, mirrored: false, effectiveHostTimestamp: 2)
        let straddling = try XCTUnwrap(processor.process(try makePatternSample(
            width: 160, height: 120, timestamp: CMTime(seconds: 1.9, preferredTimescale: 600)
        )))
        XCTAssertEqual(
            CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(straddling.sampleBuffer)),
            1.9,
            accuracy: 0.000_001
        )
        XCTAssertEqual(straddling.transform.outputDimensions, portrait.transform.outputDimensions)

        source.emit(HorizonLockMotionSample(hostTimestamp: 2, rollRadians: 100 * .pi / 180))
        let landscape = try XCTUnwrap(processor.process(try makePatternSample(
            width: 160, height: 120, timestamp: CMTime(seconds: 2, preferredTimescale: 600)
        )))
        XCTAssertEqual(
            CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(landscape.sampleBuffer)),
            2,
            accuracy: 0.000_001
        )
    }

    func testHORIZ914C1FlatQuaternionContinuesAndGravityRejoinsSmoothly() throws {
        let q0 = simd_quatd(angle: 0, axis: SIMD3(0.0, 0.0, 1.0))
        let q1 = simd_quatd(angle: -15 * .pi / 180, axis: SIMD3(0.0, 0.0, 1.0)) * q0
        let q2 = simd_quatd(angle: -20 * .pi / 180, axis: SIMD3(0.0, 0.0, 1.0)) * q0
        var estimator = HorizonLockRollEstimator()

        _ = try XCTUnwrap(estimator.update(
            timestamp: 0,
            quaternion: q0,
            gravity: SIMD3(0.0, 0.0, -1.0)
        ))
        let firstFlat = try XCTUnwrap(estimator.update(
            timestamp: 0.01,
            quaternion: q1,
            gravity: SIMD3(0.0, 0.0, -1.0)
        ))
        XCTAssertEqual(firstFlat.rollRadians, 15 * .pi / 180, accuracy: 0.000_001)

        let secondFlat = try XCTUnwrap(estimator.update(
            timestamp: 0.02,
            quaternion: q2,
            gravity: SIMD3(0.0, 0.0, -1.0)
        ))
        XCTAssertEqual(secondFlat.rollRadians, 20 * .pi / 180, accuracy: 0.000_001)
        XCTAssertNil(secondFlat.sensorCardinalDegrees)

        let firstRejoin = try XCTUnwrap(estimator.update(
            timestamp: 0.03,
            quaternion: q2,
            gravity: SIMD3(0.0, -1.0, 0.0)
        ))
        XCTAssertGreaterThan(firstRejoin.rollRadians, 0)
        XCTAssertLessThan(firstRejoin.rollRadians, 20 * .pi / 180)
        XCTAssertEqual(firstRejoin.sensorCardinalDegrees, 0)

        var final = firstRejoin
        for index in 4...24 {
            let previous = final.rollRadians
            final = try XCTUnwrap(estimator.update(
                timestamp: Double(index) * 0.01,
                quaternion: q2,
                gravity: SIMD3(0.0, -1.0, 0.0)
            ))
            XCTAssertLessThan(abs(final.rollRadians - previous), 4 * .pi / 180)
        }
        XCTAssertEqual(final.rollRadians, 0, accuracy: 0.000_001)
    }

    func testHORIZ914C1RotationRatePositiveZAdvancesPositiveFlatRollWhenQuaternionMissing() throws {
        var estimator = HorizonLockRollEstimator()
        _ = try XCTUnwrap(estimator.update(
            timestamp: 0,
            quaternion: nil,
            gravity: SIMD3(0.0, 0.0, -1.0)
        ))
        let estimate = try XCTUnwrap(estimator.update(
            timestamp: 0.1,
            quaternion: nil,
            gravity: SIMD3(0.0, 0.0, -1.0),
            rotationRate: SIMD3(0.0, 0.0, .pi)
        ))
        XCTAssertEqual(estimate.rollRadians, .pi * 0.1, accuracy: 0.000_001)
        XCTAssertNil(estimator.update(
            timestamp: 0.05, quaternion: nil, gravity: SIMD3(0.0, 0.0, -1.0)
        ))
    }

    func testHORIZ914C1UnifiedLockTracksTheAccumulatedFullTurn() {
        var filter = HorizonLockAngleFilter(mode: .lock360)
        for degree in stride(from: 0, through: 360, by: 10) {
            let transform = filter.transform(
                rollRadians: Double(degree) * .pi / 180,
                timestamp: Double(degree) / 60, width: 160, height: 120
            )
            XCTAssertEqual(transform.rotationDegrees, -Double(degree), accuracy: 0.000_001)
        }
    }

    func testVIDHZ913A1MotionStartReportsStartingUntilValidSampleAndPropagatesFailure() throws {
        let source = TestMotionSource(startReadiness: .starting)
        let processor = HorizonLockFrameProcessor(mode: .lock360, motionSource: source)
        let observed = ReadinessRecorder()
        processor.setReadinessObserver { observed.append($0) }

        let startReadiness = try processor.start()
        XCTAssertEqual(startReadiness, .starting)
        XCTAssertEqual(processor.readiness, .starting)

        source.emit(HorizonLockMotionSample(hostTimestamp: .nan, rollRadians: 0))
        XCTAssertEqual(processor.readiness, .starting)

        source.emit(HorizonLockMotionSample(hostTimestamp: 1, rollRadians: 0))
        XCTAssertEqual(processor.readiness, .ready)

        source.fail()
        XCTAssertEqual(processor.readiness, .failed)
        XCTAssertFalse(processor.isRunning)
        XCTAssertTrue(observed.values.contains(.starting))
        XCTAssertTrue(observed.values.contains(.ready))
        XCTAssertTrue(observed.values.contains(.failed))
    }

    func testVIDHZ913A1MotionStartFailureIsNotReportedAsUnavailable() {
        let source = TestMotionSource(startReadiness: .failed)
        let processor = HorizonLockFrameProcessor(mode: .lock360, motionSource: source)

        XCTAssertThrowsError(try processor.start()) { error in
            guard let processingError = error as? HorizonLockProcessingError else {
                XCTFail("unexpected Horizon Lock startup error: \(error)")
                return
            }
            guard case .motionStartFailed = processingError else {
                XCTFail("startup failure must remain distinct from unavailable hardware")
                return
            }
        }
        XCTAssertEqual(processor.readiness, .failed)
    }

    func testVIDREL914BMotionTimelineRejectsStaleExtrapolation() {
        let timeline = HorizonLockMotionTimeline()
        timeline.append(HorizonLockMotionSample(hostTimestamp: 1, rollRadians: .pi / 6))

        XCTAssertEqual(
            timeline.rollRadians(at: 1.25, maximumExtrapolationSeconds: 0.25) ?? 0,
            .pi / 6,
            accuracy: 0.000_001
        )
        XCTAssertNil(timeline.rollRadians(at: 1.251, maximumExtrapolationSeconds: 0.25))
        XCTAssertEqual(
            timeline.rollRadians(at: 0.75, maximumExtrapolationSeconds: 0.25) ?? 0,
            .pi / 6,
            accuracy: 0.000_001
        )
        XCTAssertNil(timeline.rollRadians(at: 0.749, maximumExtrapolationSeconds: 0.25))
    }

    func testHORIZ914C1MotionTimelineUnwrapsBranchCut() {
        let timeline = HorizonLockMotionTimeline()
        timeline.append(HorizonLockMotionSample(
            hostTimestamp: 1,
            rollRadians: 179 * .pi / 180
        ))
        timeline.append(HorizonLockMotionSample(
            hostTimestamp: 2,
            rollRadians: -179 * .pi / 180
        ))

        XCTAssertEqual(
            timeline.rollRadians(at: 2) ?? 0,
            181 * .pi / 180,
            accuracy: 0.000_001
        )
    }

    func testVIDREL914BProcessorFailsAfterMotionSamplesRemainStale() throws {
        let source = TestMotionSource()
        let processor = HorizonLockFrameProcessor(mode: .lock360, motionSource: source)
        let observed = ReadinessRecorder()
        processor.setReadinessObserver { observed.append($0) }

        try processor.start()
        source.emit(HorizonLockMotionSample(hostTimestamp: 1, rollRadians: 0))
        let live = try XCTUnwrap(processor.process(try makePatternSample(
            width: 160,
            height: 120,
            timestamp: CMTime(seconds: 1.2, preferredTimescale: 600)
        )))
        // A gap shorter than the interruption grace holds the last correction
        // instead of dropping the frame, so preview and writer both keep
        // receiving frames at the fixed raster.
        Thread.sleep(forTimeInterval: 0.3)
        let held = try XCTUnwrap(processor.process(try makePatternSample(
            width: 160,
            height: 120,
            timestamp: CMTime(seconds: 1.4, preferredTimescale: 600)
        )))
        XCTAssertEqual(
            held.transform.rotationDegrees,
            live.transform.rotationDegrees,
            accuracy: 0.000_001
        )
        XCTAssertEqual(held.transform.cropScale, live.transform.cropScale, accuracy: 0.000_001)
        XCTAssertEqual(
            held.transform.outputDimensions.width,
            live.transform.outputDimensions.width
        )
        XCTAssertEqual(
            held.transform.outputDimensions.height,
            live.transform.outputDimensions.height
        )
        XCTAssertEqual(
            CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(held.sampleBuffer)),
            1.4,
            accuracy: 0.000_001
        )
        XCTAssertEqual(processor.readiness, .ready)

        // A gap beyond the grace reports failure but keeps the preview moving
        // with an identity passthrough frame instead of withholding it.
        let staleFrame = try XCTUnwrap(processor.process(try makePatternSample(
            width: 160,
            height: 120,
            timestamp: CMTime(seconds: 2, preferredTimescale: 600)
        )))
        XCTAssertEqual(staleFrame.transform.rotationDegrees, 0, accuracy: 0.000_001)
        XCTAssertEqual(staleFrame.transform.cropScale, 1, accuracy: 0.000_001)
        XCTAssertEqual(
            CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(staleFrame.sampleBuffer)),
            2,
            accuracy: 0.000_001
        )

        XCTAssertEqual(processor.readiness, .failed)
        XCTAssertFalse(processor.isRunning)
        XCTAssertTrue(observed.values.contains(.failed))
    }

    func testVIDHZ913A1PortraitAndLandscapeCardinalReferencesIgnoreConnectionAngle() {
        let portrait = HorizonLockFrameOrientation(baseRotationDegrees: 0)
        XCTAssertEqual(
            portrait.opticalRollRadians(from: 0),
            0,
            accuracy: 0.000_001,
            "Upright portrait with a 90-degree output connection is already level."
        )

        let landscapeLeft = HorizonLockFrameOrientation(baseRotationDegrees: 90)
        XCTAssertEqual(
            landscapeLeft.opticalRollRadians(from: .pi / 2),
            0,
            accuracy: 0.000_001,
            "Upright landscape roll is measured from the physical cardinal orientation."
        )

        let landscapeRight = HorizonLockFrameOrientation(baseRotationDegrees: -90)
        XCTAssertEqual(
            landscapeRight.opticalRollRadians(from: -.pi / 2),
            0,
            accuracy: 0.000_001
        )

        let frontMirrored = HorizonLockFrameOrientation(baseRotationDegrees: 0, isMirrored: true)
        XCTAssertEqual(
            frontMirrored.opticalRollRadians(from: 15 * .pi / 180),
            -15 * .pi / 180,
            accuracy: 0.000_001
        )
    }

    func testHORIZ914C1UnifiedLockContinuesDeliveringAfterOrientationSwitch() throws {
        let source = TestMotionSource()
        let processor = HorizonLockFrameProcessor(mode: .lock360, motionSource: source)
        processor.setOrientation(baseRotationDegrees: 0, mirrored: false)
        try processor.start()
        defer { processor.stop() }
        processor.appendMotionSample(HorizonLockMotionSample(
            hostTimestamp: 1,
            rollRadians: .pi / 2
        ))

        let first = try XCTUnwrap(processor.process(try makePatternSample(
            width: 160,
            height: 120,
            timestamp: CMTime(seconds: 1, preferredTimescale: 600)
        )))
        XCTAssertEqual(
            CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(first.sampleBuffer)),
            1,
            accuracy: 0.000_001
        )

        processor.setOrientation(baseRotationDegrees: 90, mirrored: false)
        let remapped = try XCTUnwrap(processor.process(try makePatternSample(
            width: 160,
            height: 120,
            timestamp: CMTime(seconds: 1, preferredTimescale: 600)
        )))
        XCTAssertEqual(remapped.transform.outputDimensions, first.transform.outputDimensions)
    }

    func testVIDHZ913A1UnifiedLockUsesAbsoluteHorizonForInitialTilt() {
        var filter = HorizonLockAngleFilter(mode: .lock360)
        let transform = filter.transform(
            rollRadians: 15 * .pi / 180,
            timestamp: 0,
            width: 160,
            height: 120
        )

        XCTAssertEqual(transform.rotationDegrees, -15, accuracy: 0.000_001)
        XCTAssertEqual(
            transform.cropScale,
            HorizonLockGeometry.fixedCropScale(
                width: 160,
                height: 120,
                maximumCorrectionDegrees: HorizonLockMode.lock360.fixedCropMaximumDegrees
            ),
            accuracy: 0.000_001
        )
    }

    func testVIDHZ913A1FixedCropIsAppliedAtAlignedRollWithoutBreathing() {
        var filter = HorizonLockAngleFilter(mode: .lock360)
        let expectedScale = HorizonLockGeometry.fixedCropScale(
            width: 160,
            height: 120,
            maximumCorrectionDegrees: HorizonLockMode.lock360.fixedCropMaximumDegrees
        )

        let aligned = filter.transform(
            rollRadians: 0,
            timestamp: 0,
            width: 160,
            height: 120
        )
        let tilted = filter.transform(
            rollRadians: 10 * .pi / 180,
            timestamp: 1,
            width: 160,
            height: 120
        )

        XCTAssertEqual(aligned.rotationDegrees, 0, accuracy: 0.000_001)
        XCTAssertEqual(aligned.cropScale, expectedScale, accuracy: 0.000_001)
        XCTAssertEqual(tilted.cropScale, expectedScale, accuracy: 0.000_001)
    }

    func testHORIZ914C1AngleFilterHasNoFixed45MillisecondLag() {
        var filter = HorizonLockAngleFilter(mode: .lock360)
        _ = filter.transform(
            rollRadians: 0,
            timestamp: 0,
            width: 160,
            height: 120
        )
        let transform = filter.transform(
            rollRadians: 10 * .pi / 180,
            timestamp: 1.0 / 120.0,
            width: 160,
            height: 120
        )

        XCTAssertEqual(transform.rotationDegrees, -10, accuracy: 0.000_001)
    }

    func testVIDHZ913A1OutputDimensionsUseEvenFixedCrop() {
        let cropScale = HorizonLockGeometry.fixedCropScale(
            width: 3840,
            height: 2160,
            maximumCorrectionDegrees: HorizonLockMode.lock360.fixedCropMaximumDegrees
        )
        let output = HorizonLockGeometry.outputDimensions(
            width: 3840,
            height: 2160,
            maximumCorrectionDegrees: HorizonLockMode.lock360.fixedCropMaximumDegrees
        )
        XCTAssertEqual(output.width, Int(floor(3840.0 / cropScale)) / 2 * 2)
        XCTAssertEqual(output.height, Int(floor(2160.0 / cropScale)) / 2 * 2)
        XCTAssertLessThan(output.width, 3840)
        XCTAssertLessThan(output.height, 2160)
        XCTAssertEqual(output.width % 2, 0)
        XCTAssertEqual(output.height % 2, 0)
    }

    func testVIDHZ913A1FullTurnRemainsContinuousPast360Degrees() {
        var filter = HorizonLockAngleFilter(mode: .lock360)
        var transform: HorizonLockTransform?
        for index in 0...5 {
            transform = filter.transform(
                rollRadians: Double(index) * 90 * .pi / 180,
                timestamp: Double(index),
                width: 160,
                height: 120
            )
        }

        guard let transform else {
            XCTFail("missing full-turn transform")
            return
        }
        XCTAssertEqual(transform.rotationDegrees, -450, accuracy: 0.000_001)
        XCTAssertEqual(
            transform.cropScale,
            HorizonLockGeometry.fixedCropScale(
                width: 160,
                height: 120,
                maximumCorrectionDegrees: HorizonLockMode.lock360.fixedCropMaximumDegrees
            ),
            accuracy: 0.000_001
        )
    }

    func testVIDHZ913A1InitialTiltRendersReducedDimensionsWithoutBlackCorners() throws {
        let motion = TestMotionSource()
        let processor = HorizonLockFrameProcessor(mode: .lock360, motionSource: motion)
        processor.setOrientation(baseRotationDegrees: 0, mirrored: false)
        try processor.start()
        defer { processor.stop() }
        processor.appendMotionSample(HorizonLockMotionSample(
            hostTimestamp: 0,
            rollRadians: 15 * .pi / 180
        ))

        let source = try makePatternSample(width: 160, height: 120, timestamp: .zero)
        let sourcePixels = try XCTUnwrap(CMSampleBufferGetImageBuffer(source))
        let geometryKeys = [kCVImageBufferCleanApertureKey, kCVImageBufferPreferredCleanApertureKey,
                            kCVImageBufferDisplayDimensionsKey, kCVImageBufferDisplayMaskRectangleKey]
        for key in geometryKeys {
            CVBufferSetAttachment(sourcePixels, key, ["Width": 160, "Height": 120] as CFDictionary, .shouldPropagate)
        }
        CVBufferSetAttachment(sourcePixels, kCVImageBufferColorPrimariesKey,
                              kCVImageBufferColorPrimaries_ITU_R_709_2, .shouldPropagate)
        let frame = try XCTUnwrap(processor.process(source))
        let output = try XCTUnwrap(CMSampleBufferGetImageBuffer(frame.sampleBuffer))
        for key in geometryKeys {
            XCTAssertNil(CVBufferGetAttachment(output, key, nil))
        }
        XCTAssertEqual(CVBufferGetAttachment(output, kCVImageBufferColorPrimariesKey, nil)?
            .takeUnretainedValue() as? String, kCVImageBufferColorPrimaries_ITU_R_709_2 as String)
        let expectedDimensions = HorizonLockGeometry.outputDimensions(
            width: 160,
            height: 120,
            maximumCorrectionDegrees: HorizonLockMode.lock360.fixedCropMaximumDegrees
        )
        XCTAssertEqual(CVPixelBufferGetWidth(output), expectedDimensions.width)
        XCTAssertEqual(CVPixelBufferGetHeight(output), expectedDimensions.height)
        XCTAssertLessThan(expectedDimensions.width, 160)
        XCTAssertLessThan(expectedDimensions.height, 120)
        XCTAssertEqual(frame.transform.outputDimensions.width, expectedDimensions.width)
        XCTAssertEqual(frame.transform.outputDimensions.height, expectedDimensions.height)
        XCTAssertEqual(frame.transform.rotationDegrees, 15, accuracy: 0.000_001)
        XCTAssertEqual(
            frame.transform.cropScale,
            HorizonLockGeometry.fixedCropScale(
                width: 160,
                height: 120,
                maximumCorrectionDegrees: HorizonLockMode.lock360.fixedCropMaximumDegrees
            ),
            accuracy: 0.000_001
        )
        assertCenterMarkerAndVisibleCorners(in: output)
    }

    func testVIDHZ913A1FourHundredFiftyDegreeRenderKeepsCenterAndCornersVisible() throws {
        let motion = TestMotionSource()
        let processor = HorizonLockFrameProcessor(mode: .lock360, motionSource: motion)
        try processor.start()
        defer { processor.stop() }
        var frame: HorizonLockFrame?
        for index in 0...5 {
            processor.appendMotionSample(HorizonLockMotionSample(
                hostTimestamp: Double(index),
                rollRadians: Double(index) * 90 * .pi / 180
            ))
            let source = try makePatternSample(
                width: 160,
                height: 120,
                timestamp: CMTime(seconds: Double(index), preferredTimescale: 600)
            )
            frame = processor.process(source)
        }

        let finalFrame = try XCTUnwrap(frame)
        XCTAssertEqual(finalFrame.transform.rotationDegrees, 450, accuracy: 0.000_001)
        let output = try XCTUnwrap(CMSampleBufferGetImageBuffer(finalFrame.sampleBuffer))
        let expectedDimensions = HorizonLockGeometry.outputDimensions(
            width: 160,
            height: 120,
            maximumCorrectionDegrees: HorizonLockMode.lock360.fixedCropMaximumDegrees
        )
        XCTAssertEqual(CVPixelBufferGetWidth(output), expectedDimensions.width)
        XCTAssertEqual(CVPixelBufferGetHeight(output), expectedDimensions.height)
        XCTAssertLessThan(expectedDimensions.width, 160)
        XCTAssertLessThan(expectedDimensions.height, 120)
        XCTAssertEqual(finalFrame.transform.outputDimensions.width, expectedDimensions.width)
        XCTAssertEqual(finalFrame.transform.outputDimensions.height, expectedDimensions.height)
        assertCenterMarkerAndVisibleCorners(in: output)
    }

    func testHORIZ914C2OrientationChangeKeepsTheSameHorizon() {
        let portrait = HorizonLockFrameOrientation(baseRotationDegrees: 0)
        let landscape = HorizonLockFrameOrientation(baseRotationDegrees: 90)
        var filter = HorizonLockAngleFilter(mode: .lock360)

        let first = filter.transform(
            rollRadians: portrait.opticalRollRadians(from: 20 * .pi / 180),
            timestamp: 0,
            width: 160,
            height: 120
        )
        XCTAssertEqual(first.rotationDegrees, -20, accuracy: 0.000_001)

        // The capture connection re-orients the delivered frame at the same
        // moment as the cardinal change, so the mapped roll is unchanged and the
        // correction must stay on the same horizon. The filter is deliberately
        // not restarted here: production never restarts it for a cardinal
        // change, and the unchanged mapped roll already absorbs the switch.
        let second = filter.transform(
            rollRadians: landscape.opticalRollRadians(from: 110 * .pi / 180),
            timestamp: 1,
            width: 160,
            height: 120
        )
        XCTAssertEqual(second.rotationDegrees, -20, accuracy: 0.000_001)
    }

    // MARK: - Unified lock contract

    func testUnifiedLockMetadataUsesOneUnboundedCorrectionMode() {
        XCTAssertEqual(HorizonLockMode.allCases, [.off, .lock360])
        XCTAssertEqual(HorizonLockMode.lock360.maximumCorrectionDegrees, .infinity)
        // FIX26-1028 (#14): full quarter-turn cover crop.
        XCTAssertEqual(HorizonLockMode.lock360.fixedCropMaximumDegrees, 90)
        XCTAssertFalse(HorizonLockMode.lock360.usesOrientationReference)
        XCTAssertNil(HorizonLockMode.lock360.levelClampDegrees)
        XCTAssertTrue(HorizonLockMode.lock360.isEnabled)
        XCTAssertEqual(HorizonLockMode.lock360.displayName, "On")
    }

    func testLegacyPersistedLevelValuesDecodeAsUnifiedLock() throws {
        let encoder = JSONEncoder()
        let encodedLock = try encoder.encode(HorizonLockMode.lock360)
        XCTAssertEqual(String(data: encodedLock, encoding: .utf8), "\"360_lock\"")

        let decoder = JSONDecoder()
        for legacyValue in ["level_15", "level_30", "level_60", "level_90"] {
            let data = Data("\"\(legacyValue)\"".utf8)
            XCTAssertEqual(try decoder.decode(HorizonLockMode.self, from: data), .lock360)
        }
        XCTAssertEqual(
            Set(HorizonLockMode.allCases.map(\.rawValue)).count,
            HorizonLockMode.allCases.count
        )
    }

    func testUnifiedLockTracksPastFormerLevelClampAngles() {
        var filter = HorizonLockAngleFilter(mode: .lock360)
        for degree in [0, 15, 30, 40, 170, 180, 190] {
            let transform = filter.transform(
                rollRadians: Double(degree) * .pi / 180,
                timestamp: Double(degree) / 60,
                width: 1_920,
                height: 1_080
            )
            XCTAssertEqual(transform.rotationDegrees, -Double(degree), accuracy: 0.000_001)
        }
    }

    func testUnifiedLockDoesNotFlipOrClampAtTheHalfTurn() {
        var filter = HorizonLockAngleFilter(mode: .lock360)
        var previous: Double?
        for degree in stride(from: 170, through: 190, by: 1) {
            let rotation = filter.transform(
                rollRadians: Double(degree) * .pi / 180,
                timestamp: Double(degree) / 60,
                width: 160,
                height: 120
            ).rotationDegrees
            XCTAssertEqual(rotation, -Double(degree), accuracy: 0.000_001)
            if let previous {
                XCTAssertLessThanOrEqual(abs(rotation - previous), 2)
            }
            previous = rotation
        }
    }

    func testUnifiedLockUsesOneFullCoverFixedCropWindow() {
        let maximumCorrectionDegrees = HorizonLockMode.lock360.fixedCropMaximumDegrees
        let expectedScale = HorizonLockGeometry.fixedCropScale(
            width: 1_920,
            height: 1_080,
            maximumCorrectionDegrees: maximumCorrectionDegrees
        )
        XCTAssertGreaterThan(expectedScale, 1)

        let dimensions = HorizonLockGeometry.outputDimensions(
            width: 1_920,
            height: 1_080,
            maximumCorrectionDegrees: maximumCorrectionDegrees
        )
        XCTAssertEqual(dimensions.width % 2, 0)
        XCTAssertEqual(dimensions.height % 2, 0)
        XCTAssertLessThan(dimensions.width, 1_920)
        XCTAssertLessThan(dimensions.height, 1_080)
        XCTAssertGreaterThan(dimensions.width, 0)
        XCTAssertGreaterThan(dimensions.height, 0)
    }

    func testHORIZ914C2MotionTimelineTrimKeepsLaterSamples() {
        let timeline = HorizonLockMotionTimeline()
        timeline.append(HorizonLockMotionSample(hostTimestamp: 1, rollRadians: .pi / 6))
        timeline.append(HorizonLockMotionSample(hostTimestamp: 2, rollRadians: .pi / 3))
        timeline.trim(before: 1.5)

        XCTAssertNil(timeline.rollRadians(at: 1.25, maximumExtrapolationSeconds: 0.25))
        XCTAssertEqual(
            timeline.rollRadians(at: 2, maximumExtrapolationSeconds: 0.25) ?? 0,
            .pi / 3,
            accuracy: 0.000_001
        )
    }

    func testVIDHZ913A1IdentityFastPathKeepsFixedCropDimensions() throws {
        let motion = TestMotionSource()
        let processor = HorizonLockFrameProcessor(mode: .lock360, motionSource: motion)
        processor.setOrientation(baseRotationDegrees: 0, mirrored: false)
        try processor.start()
        defer { processor.stop() }
        processor.appendMotionSample(HorizonLockMotionSample(hostTimestamp: 0, rollRadians: 0))

        let frame = try XCTUnwrap(processor.process(try makePatternSample(
            width: 160,
            height: 120,
            timestamp: .zero
        )))
        XCTAssertEqual(frame.transform.rotationDegrees, 0, accuracy: 0.000_001)
        let output = try XCTUnwrap(CMSampleBufferGetImageBuffer(frame.sampleBuffer))
        let expectedDimensions = HorizonLockGeometry.outputDimensions(
            width: 160,
            height: 120,
            maximumCorrectionDegrees: HorizonLockMode.lock360.fixedCropMaximumDegrees
        )
        XCTAssertEqual(CVPixelBufferGetWidth(output), expectedDimensions.width)
        XCTAssertEqual(CVPixelBufferGetHeight(output), expectedDimensions.height)
        XCTAssertEqual(frame.transform.outputDimensions.width, expectedDimensions.width)
        XCTAssertEqual(frame.transform.outputDimensions.height, expectedDimensions.height)
        assertCenterMarkerAndVisibleCorners(in: output)
    }

    func testVIDHZ913A1DestinationPixelFormatMatchesSource() throws {
        let motion = TestMotionSource()
        let processor = HorizonLockFrameProcessor(mode: .lock360, motionSource: motion)
        processor.setOrientation(baseRotationDegrees: 0, mirrored: false)
        try processor.start()
        defer { processor.stop() }
        processor.appendMotionSample(HorizonLockMotionSample(
            hostTimestamp: 0,
            rollRadians: 10 * .pi / 180
        ))

        let frame = try XCTUnwrap(processor.process(try makeBiPlanarPatternSample(
            width: 160,
            height: 120,
            timestamp: .zero
        )))
        let output = try XCTUnwrap(CMSampleBufferGetImageBuffer(frame.sampleBuffer))
        XCTAssertEqual(
            CVPixelBufferGetPixelFormatType(output),
            kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
            "the render destination must match the delivered capture format"
        )
        let expectedDimensions = HorizonLockGeometry.outputDimensions(
            width: 160,
            height: 120,
            maximumCorrectionDegrees: HorizonLockMode.lock360.fixedCropMaximumDegrees
        )
        XCTAssertEqual(CVPixelBufferGetWidth(output), expectedDimensions.width)
        XCTAssertEqual(CVPixelBufferGetHeight(output), expectedDimensions.height)

        CVPixelBufferLockBaseAddress(output, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(output, .readOnly) }
        let luma = try XCTUnwrap(CVPixelBufferGetBaseAddressOfPlane(output, 0))
        let base = luma.assumingMemoryBound(to: UInt8.self)
        let bytesPerRow = CVPixelBufferGetBytesPerRowOfPlane(output, 0)
        let center = base[(expectedDimensions.height / 2) * bytesPerRow + expectedDimensions.width / 2]
        let corner = base[0]
        XCTAssertGreaterThan(
            Int(center),
            Int(corner) + 60,
            "the rotated luma plane is empty"
        )
    }

    func testVIDHZ913A1FormatDescriptionIsCachedAcrossFrames() throws {
        let motion = TestMotionSource()
        let processor = HorizonLockFrameProcessor(mode: .lock360, motionSource: motion)
        processor.setOrientation(baseRotationDegrees: 0, mirrored: false)
        try processor.start()
        defer { processor.stop() }
        processor.appendMotionSample(HorizonLockMotionSample(hostTimestamp: 0, rollRadians: 0))

        let first = try XCTUnwrap(processor.process(try makePatternSample(
            width: 160,
            height: 120,
            timestamp: .zero
        )))
        processor.appendMotionSample(HorizonLockMotionSample(hostTimestamp: 0.1, rollRadians: 0))
        let second = try XCTUnwrap(processor.process(try makePatternSample(
            width: 160,
            height: 120,
            timestamp: CMTime(seconds: 0.1, preferredTimescale: 600)
        )))

        let firstFormat = try XCTUnwrap(CMSampleBufferGetFormatDescription(first.sampleBuffer))
        let secondFormat = try XCTUnwrap(CMSampleBufferGetFormatDescription(second.sampleBuffer))
        XCTAssertTrue(
            firstFormat === secondFormat,
            "a fixed output raster must reuse one format description"
        )
    }

    private func gravity(forRollDegrees degrees: Double) -> SIMD3<Double> {
        let radians = degrees * .pi / 180
        return SIMD3(-sin(radians), -cos(radians), 0)
    }

    private func assertCenterMarkerAndVisibleCorners(in pixelBuffer: CVPixelBuffer) {
        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }
        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)
        let bytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer)
        guard let baseAddress = CVPixelBufferGetBaseAddress(pixelBuffer) else {
            XCTFail("missing pixel buffer base address")
            return
        }
        let base = baseAddress.assumingMemoryBound(to: UInt8.self)
        let center = base.advanced(
            by: (height / 2) * bytesPerRow + (width / 2) * 4
        )
        XCTAssertGreaterThan(Int(center[2]), 180, "center marker was not preserved")
        XCTAssertLessThan(Int(center[1]), 80, "center marker was not preserved")
        for point in [
            (0, 0), (width - 1, 0), (0, height - 1),
            (width - 1, height - 1), (width / 2, height / 2)
        ] {
            let pixel = base.advanced(by: point.1 * bytesPerRow + point.0 * 4)
            XCTAssertGreaterThan(Int(pixel[0]) + Int(pixel[1]) + Int(pixel[2]), 30, "black pixel at \(point)")
            XCTAssertGreaterThan(Int(pixel[3]), 200, "transparent pixel at \(point)")
            if point.0 != width / 2 || point.1 != height / 2 {
                XCTAssertLessThan(Int(pixel[2]), 180, "edge was replaced by center marker at \(point)")
            }
        }
    }

    private func makePatternSample(
        width: Int,
        height: Int,
        timestamp: CMTime
    ) throws -> CMSampleBuffer {
        var pixelBuffer: CVPixelBuffer?
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            width,
            height,
            kCVPixelFormatType_32BGRA,
            [kCVPixelBufferIOSurfacePropertiesKey as String: [:]] as CFDictionary,
            &pixelBuffer
        )
        XCTAssertEqual(status, kCVReturnSuccess)
        guard let pixelBuffer else { throw HorizonLockTestError.pixelBuffer }
        CVPixelBufferLockBaseAddress(pixelBuffer, [])
        if let baseAddress = CVPixelBufferGetBaseAddress(pixelBuffer) {
            let base = baseAddress.assumingMemoryBound(to: UInt8.self)
            let bytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer)
            for y in 0..<height {
                for x in 0..<width {
                    let pixel = base.advanced(by: y * bytesPerRow + x * 4)
                    let isCenter = abs(x - width / 2) <= 10 && abs(y - height / 2) <= 10
                    let isCorner = (x < 14 || x >= width - 14) &&
                        (y < 14 || y >= height - 14)
                    if isCenter {
                        pixel[0] = 16
                        pixel[1] = 16
                        pixel[2] = 240
                    } else if isCorner {
                        pixel[0] = 220
                        pixel[1] = 40
                        pixel[2] = 40
                    } else {
                        pixel[0] = 40
                        pixel[1] = 100
                        pixel[2] = 40
                    }
                    pixel[3] = 255
                }
            }
        }
        CVPixelBufferUnlockBaseAddress(pixelBuffer, [])

        var format: CMVideoFormatDescription?
        guard CMVideoFormatDescriptionCreateForImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: pixelBuffer,
            formatDescriptionOut: &format
        ) == noErr, let format else {
            throw HorizonLockTestError.format
        }
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: 30),
            presentationTimeStamp: timestamp,
            decodeTimeStamp: .invalid
        )
        var sampleBuffer: CMSampleBuffer?
        guard CMSampleBufferCreateReadyWithImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: pixelBuffer,
            formatDescription: format,
            sampleTiming: &timing,
            sampleBufferOut: &sampleBuffer
        ) == noErr, let sampleBuffer else {
            throw HorizonLockTestError.sampleBuffer
        }
        return sampleBuffer
    }

    /// A 420f bi-planar fixture. Live SDR video reaches the pipeline in this
    /// format, so the destination-format contract has to be exercised with the
    /// same layout the capture path actually delivers rather than with BGRA.
    private func makeBiPlanarPatternSample(
        width: Int,
        height: Int,
        timestamp: CMTime
    ) throws -> CMSampleBuffer {
        var pixelBuffer: CVPixelBuffer?
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            width,
            height,
            kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
            [kCVPixelBufferIOSurfacePropertiesKey as String: [:]] as CFDictionary,
            &pixelBuffer
        )
        XCTAssertEqual(status, kCVReturnSuccess)
        guard let pixelBuffer else { throw HorizonLockTestError.pixelBuffer }

        CVPixelBufferLockBaseAddress(pixelBuffer, [])
        if let lumaBase = CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, 0) {
            let luma = lumaBase.assumingMemoryBound(to: UInt8.self)
            let lumaBytesPerRow = CVPixelBufferGetBytesPerRowOfPlane(pixelBuffer, 0)
            for y in 0..<height {
                for x in 0..<width {
                    let isCenter = abs(x - width / 2) <= 10 && abs(y - height / 2) <= 10
                    let isCorner = (x < 14 || x >= width - 14) &&
                        (y < 14 || y >= height - 14)
                    let value: UInt8 = isCenter ? 240 : (isCorner ? 40 : 100)
                    luma[y * lumaBytesPerRow + x] = value
                }
            }
        }
        if let chromaBase = CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, 1) {
            let chroma = chromaBase.assumingMemoryBound(to: UInt8.self)
            let chromaBytesPerRow = CVPixelBufferGetBytesPerRowOfPlane(pixelBuffer, 1)
            // Neutral chroma keeps the fixture achromatic so the luma contrast
            // survives the round trip through the YCbCr matrix.
            for y in 0..<((height + 1) / 2) {
                for x in 0..<((width + 1) / 2) {
                    chroma[y * chromaBytesPerRow + x * 2] = 128
                    chroma[y * chromaBytesPerRow + x * 2 + 1] = 128
                }
            }
        }
        CVPixelBufferUnlockBaseAddress(pixelBuffer, [])

        var format: CMVideoFormatDescription?
        guard CMVideoFormatDescriptionCreateForImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: pixelBuffer,
            formatDescriptionOut: &format
        ) == noErr, let format else {
            throw HorizonLockTestError.format
        }
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: 30),
            presentationTimeStamp: timestamp,
            decodeTimeStamp: .invalid
        )
        var sampleBuffer: CMSampleBuffer?
        guard CMSampleBufferCreateReadyWithImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: pixelBuffer,
            formatDescription: format,
            sampleTiming: &timing,
            sampleBufferOut: &sampleBuffer
        ) == noErr, let sampleBuffer else {
            throw HorizonLockTestError.sampleBuffer
        }
        return sampleBuffer
    }
}

private enum HorizonLockTestError: Error {
    case pixelBuffer
    case format
    case sampleBuffer
}

private final class TestMotionSource: HorizonLockMotionSource {
    var isAvailable = true
    var rebasesFallback = false
    private(set) var fallbackRollRadians = 0.0
    func setFallbackRollRadians(_ radians: Double) -> Bool {
        fallbackRollRadians = radians
        return rebasesFallback
    }
    private var handler: ((HorizonLockMotionSample) -> Void)?
    private var readinessHandler: ((HorizonLockMotionReadiness) -> Void)?
    private let startReadiness: HorizonLockMotionReadiness
    private(set) var readiness: HorizonLockMotionReadiness = .stopped

    init(startReadiness: HorizonLockMotionReadiness = .starting) {
        self.startReadiness = startReadiness
    }

    @discardableResult
    func start(
        _ handler: @escaping (HorizonLockMotionSample) -> Void,
        readinessHandler: @escaping (HorizonLockMotionReadiness) -> Void
    ) -> HorizonLockMotionReadiness {
        self.handler = handler
        self.readinessHandler = readinessHandler
        readiness = startReadiness
        readinessHandler(startReadiness)
        return startReadiness
    }

    func emit(_ sample: HorizonLockMotionSample) {
        handler?(sample)
        if sample.hostTimestamp.isFinite, sample.rollRadians.isFinite {
            readiness = .ready
            readinessHandler?(.ready)
        }
    }

    func fail() {
        readiness = .failed
        readinessHandler?(.failed)
    }

    func stop() {
        handler = nil
        readinessHandler = nil
        readiness = .stopped
    }
}

private final class ReadinessRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var recordedValues: [HorizonLockMotionReadiness] = []

    func append(_ value: HorizonLockMotionReadiness) {
        lock.withLock { recordedValues.append(value) }
    }

    var values: [HorizonLockMotionReadiness] {
        lock.withLock { recordedValues }
    }
}
