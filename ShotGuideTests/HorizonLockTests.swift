import AVFoundation
import CoreMedia
import CoreVideo
import XCTest
import simd
@testable import ShotGuide

final class HorizonLockTests: XCTestCase {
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

    func testHORIZ914C1RebasedFallbackDiscardsOldCoordinateSamples() throws {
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
        XCTAssertNil(processor.process(oldFrame))
        source.emit(HorizonLockMotionSample(hostTimestamp: 2, rollRadians: .pi / 2))
        let frame = try makePatternSample(
            width: 160, height: 120, timestamp: CMTime(seconds: 2, preferredTimescale: 600)
        )
        XCTAssertEqual(try XCTUnwrap(processor.process(frame)).transform.rotationDegrees, 0, accuracy: 0.000_001)
    }

    func testHORIZ914C1FlatQuaternionContinuesAndGravityRejoinsSmoothly() throws {
        let q0 = simd_quatd(angle: 0, axis: SIMD3(0.0, 0.0, 1.0))
        let q1 = simd_quatd(angle: -30 * .pi / 180, axis: SIMD3(0.0, 0.0, 1.0)) * q0
        let q2 = simd_quatd(angle: -40 * .pi / 180, axis: SIMD3(0.0, 0.0, 1.0)) * q0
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
        XCTAssertEqual(firstFlat.rollRadians, 30 * .pi / 180, accuracy: 0.000_001)

        let secondFlat = try XCTUnwrap(estimator.update(
            timestamp: 0.02,
            quaternion: q2,
            gravity: SIMD3(0.0, 0.0, -1.0)
        ))
        XCTAssertEqual(secondFlat.rollRadians, 40 * .pi / 180, accuracy: 0.000_001)
        XCTAssertNil(secondFlat.sensorCardinalDegrees)

        let firstRejoin = try XCTUnwrap(estimator.update(
            timestamp: 0.03,
            quaternion: q2,
            gravity: SIMD3(0.0, -1.0, 0.0)
        ))
        XCTAssertGreaterThan(firstRejoin.rollRadians, 0)
        XCTAssertLessThan(firstRejoin.rollRadians, 40 * .pi / 180)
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

    func testHORIZ914C1Level15ReturnsToLevelAfterAFullTurn() {
        var filter = HorizonLockAngleFilter(mode: .level15)
        for degree in stride(from: 0, through: 360, by: 10) {
            let transform = filter.transform(
                rollRadians: Double(degree) * .pi / 180,
                timestamp: Double(degree) / 60, width: 160, height: 120
            )
            XCTAssertLessThanOrEqual(abs(transform.rotationDegrees), 15)
            if degree == 360 {
                XCTAssertEqual(transform.rotationDegrees, 0, accuracy: 0.000_001)
            }
        }
    }

    func testVIDHZ913A1MotionStartReportsStartingUntilValidSampleAndPropagatesFailure() throws {
        let source = TestMotionSource(startReadiness: .starting)
        let processor = HorizonLockFrameProcessor(mode: .level15, motionSource: source)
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
        let processor = HorizonLockFrameProcessor(mode: .level15, motionSource: source)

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
        let processor = HorizonLockFrameProcessor(mode: .level15, motionSource: source)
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

        // A gap beyond the grace still reports failure so a dead sensor is never
        // silently compensated with a stale angle.
        XCTAssertNil(processor.process(try makePatternSample(
            width: 160,
            height: 120,
            timestamp: CMTime(seconds: 2, preferredTimescale: 600)
        )))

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

    func testHORIZ914C1ProcessorRemapsRawHistoryAfterOrientationSwitch() throws {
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
        XCTAssertEqual(first.transform.rotationDegrees, -90, accuracy: 0.000_001)

        processor.setOrientation(baseRotationDegrees: 90, mirrored: false)
        let remapped = try XCTUnwrap(processor.process(try makePatternSample(
            width: 160,
            height: 120,
            timestamp: CMTime(seconds: 1, preferredTimescale: 600)
        )))
        XCTAssertEqual(remapped.transform.rotationDegrees, 0, accuracy: 0.000_001)
    }

    func testVIDHZ913A1LevelUsesAbsoluteHorizonForInitialTilt() {
        var filter = HorizonLockAngleFilter(mode: .level15)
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
                maximumCorrectionDegrees: 15
            ),
            accuracy: 0.000_001
        )
    }

    func testVIDHZ913A1FixedCropIsAppliedAtAlignedRollWithoutBreathing() {
        var filter = HorizonLockAngleFilter(mode: .level15)
        let expectedScale = HorizonLockGeometry.fixedCropScale(
            width: 160,
            height: 120,
            maximumCorrectionDegrees: 15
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
        var filter = HorizonLockAngleFilter(mode: .level15)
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
                maximumCorrectionDegrees: 180
            ),
            accuracy: 0.000_001
        )
    }

    func testVIDHZ913A1InitialTiltRendersReducedDimensionsWithoutBlackCorners() throws {
        let motion = TestMotionSource()
        let processor = HorizonLockFrameProcessor(mode: .level15, motionSource: motion)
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
            maximumCorrectionDegrees: 15
        )
        XCTAssertEqual(CVPixelBufferGetWidth(output), expectedDimensions.width)
        XCTAssertEqual(CVPixelBufferGetHeight(output), expectedDimensions.height)
        XCTAssertLessThan(expectedDimensions.width, 160)
        XCTAssertLessThan(expectedDimensions.height, 120)
        XCTAssertEqual(frame.transform.outputDimensions.width, expectedDimensions.width)
        XCTAssertEqual(frame.transform.outputDimensions.height, expectedDimensions.height)
        XCTAssertEqual(frame.transform.rotationDegrees, -15, accuracy: 0.000_001)
        XCTAssertEqual(
            frame.transform.cropScale,
            HorizonLockGeometry.fixedCropScale(
                width: 160,
                height: 120,
                maximumCorrectionDegrees: 15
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
        XCTAssertEqual(finalFrame.transform.rotationDegrees, -450, accuracy: 0.000_001)
        let output = try XCTUnwrap(CMSampleBufferGetImageBuffer(finalFrame.sampleBuffer))
        let expectedDimensions = HorizonLockGeometry.outputDimensions(
            width: 160,
            height: 120,
            maximumCorrectionDegrees: 180
        )
        XCTAssertEqual(CVPixelBufferGetWidth(output), expectedDimensions.width)
        XCTAssertEqual(CVPixelBufferGetHeight(output), expectedDimensions.height)
        XCTAssertLessThan(expectedDimensions.width, 160)
        XCTAssertLessThan(expectedDimensions.height, 120)
        XCTAssertEqual(finalFrame.transform.outputDimensions.width, expectedDimensions.width)
        XCTAssertEqual(finalFrame.transform.outputDimensions.height, expectedDimensions.height)
        assertCenterMarkerAndVisibleCorners(in: output)
    }

    func testHORIZ914C2OrientationChangeRestartsFromMappedRoll() {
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
        // correction must stay on the same horizon instead of carrying the old
        // accumulation across the switch.
        filter.reset(mode: .lock360)
        let second = filter.transform(
            rollRadians: landscape.opticalRollRadians(from: 110 * .pi / 180),
            timestamp: 1,
            width: 160,
            height: 120
        )
        XCTAssertEqual(second.rotationDegrees, -20, accuracy: 0.000_001)
    }

    func testHORIZ914C2Level15DoesNotFlipAtHalfTurn() {
        var filter = HorizonLockAngleFilter(mode: .level15)
        var previous: Double?
        for degree in stride(from: 170, through: 190, by: 1) {
            let transform = filter.transform(
                rollRadians: Double(degree) * .pi / 180,
                timestamp: Double(degree) / 60,
                width: 160,
                height: 120
            )
            XCTAssertLessThanOrEqual(abs(transform.rotationDegrees), 15)
            if let previous {
                XCTAssertLessThanOrEqual(
                    abs(transform.rotationDegrees - previous),
                    2,
                    "the level clamp must not step at a half turn (\(degree) degrees)"
                )
            }
            previous = transform.rotationDegrees
        }
        XCTAssertEqual(try XCTUnwrap(previous), -10, accuracy: 0.000_001)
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
        let processor = HorizonLockFrameProcessor(mode: .level15, motionSource: motion)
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
            maximumCorrectionDegrees: 15
        )
        XCTAssertEqual(CVPixelBufferGetWidth(output), expectedDimensions.width)
        XCTAssertEqual(CVPixelBufferGetHeight(output), expectedDimensions.height)
        XCTAssertEqual(frame.transform.outputDimensions.width, expectedDimensions.width)
        XCTAssertEqual(frame.transform.outputDimensions.height, expectedDimensions.height)
        assertCenterMarkerAndVisibleCorners(in: output)
    }

    func testVIDHZ913A1DestinationPixelFormatMatchesSource() throws {
        let motion = TestMotionSource()
        let processor = HorizonLockFrameProcessor(mode: .level15, motionSource: motion)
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
            maximumCorrectionDegrees: 15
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
        let processor = HorizonLockFrameProcessor(mode: .level15, motionSource: motion)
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
    func setFallbackRollRadians(_ radians: Double) -> Bool { rebasesFallback }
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
