// PKGTEST1112: host-runnable XCTest coverage for the platform-neutral parts of
// CameraPreviewCore that the swift-testing files next to this one do not reach:
// layout value types and their Codable shape, aspect scaling, long-run
// behaviour of the frame throttle, orientation-timeline lookup, and geometric
// invariants of the Dual Aspect placement. Nothing here touches AVFoundation,
// Metal or a real preview layer.
import CameraContracts
import CoreGraphics
import Foundation
import XCTest
@testable import CameraPreviewCore

// MARK: - Layout value types

final class PreviewLayoutXCTests: XCTestCase {
    func testNormalizedRectAlwaysStaysInsideTheUnitSquare() {
        let values: [Double] = [-5, -0.01, 0, 0.01, 0.05, 0.3, 0.5, 0.96, 1, 1.01, 40]
        for x in values {
            for y in values {
                for width in values {
                    for height in values {
                        let rect = PreviewNormalizedRect(x: x, y: y, width: width, height: height)
                        let label = "\(x),\(y),\(width),\(height)"
                        XCTAssertGreaterThanOrEqual(rect.width, 0.05, label)
                        XCTAssertGreaterThanOrEqual(rect.height, 0.05, label)
                        XCTAssertGreaterThanOrEqual(rect.x, 0, label)
                        XCTAssertGreaterThanOrEqual(rect.y, 0, label)
                        XCTAssertLessThanOrEqual(rect.x + rect.width, 1 + 1e-12, label)
                        XCTAssertLessThanOrEqual(rect.y + rect.height, 1 + 1e-12, label)
                    }
                }
            }
        }
    }

    func testNormalizedRectKeepsValidInputAndSlidesOversizedOnesBackIn() {
        let valid = PreviewNormalizedRect(x: 0.2, y: 0.4, width: 0.3, height: 0.25)
        XCTAssertEqual(valid.x, 0.2)
        XCTAssertEqual(valid.y, 0.4)
        XCTAssertEqual(valid.width, 0.3)
        XCTAssertEqual(valid.height, 0.25)

        // The size is kept and the origin moves, so a dragged PiP does not shrink at the edge.
        let pushed = PreviewNormalizedRect(x: 0.9, y: 0.95, width: 0.3, height: 0.3)
        XCTAssertEqual(pushed.width, 0.3)
        XCTAssertEqual(pushed.x, 0.7, accuracy: 1e-12)
        XCTAssertEqual(pushed.y, 0.7, accuracy: 1e-12)

        // A full-size rect can only sit at the origin.
        let full = PreviewNormalizedRect(x: 0.5, y: 0.5, width: 3, height: 3)
        XCTAssertEqual(full, PreviewNormalizedRect(x: 0, y: 0, width: 1, height: 1))
    }

    func testLayoutConfigurationRoundTripsThroughJSONForEveryKind() throws {
        for kind in PreviewLayoutKind.allCases {
            let layout = PreviewLayoutConfiguration(
                kind: kind,
                primaryRole: .backWide,
                secondaryRole: .front,
                contentMode: .aspectFill,
                pipFrame: PreviewNormalizedRect(x: 0.1, y: 0.2, width: 0.4, height: 0.25),
                pipIsCircular: true
            )
            let decoded = try JSONDecoder().decode(
                PreviewLayoutConfiguration.self, from: JSONEncoder().encode(layout)
            )
            XCTAssertEqual(decoded, layout, kind.rawValue)
        }

        // Optional roles survive as absent, not as a default role.
        let single = PreviewLayoutConfiguration(kind: .single)
        let decoded = try JSONDecoder().decode(
            PreviewLayoutConfiguration.self, from: JSONEncoder().encode(single)
        )
        XCTAssertNil(decoded.primaryRole)
        XCTAssertNil(decoded.secondaryRole)
        XCTAssertEqual(decoded, single)
    }

    func testDefaultPiPFrameIsAlreadyAValidOnScreenRect() {
        let frame = PreviewLayoutConfiguration(kind: .pip).pipFrame
        // The default must be a fixed point of the clamp, otherwise the first
        // drag would make the PiP jump.
        XCTAssertEqual(
            PreviewNormalizedRect(x: frame.x, y: frame.y, width: frame.width, height: frame.height),
            frame
        )
        XCTAssertLessThanOrEqual(frame.x + frame.width, 1)
        XCTAssertLessThanOrEqual(frame.y + frame.height, 1)
    }
}

// MARK: - Aspect scaling

final class PreviewAspectTransformXCTests: XCTestCase {
    func testFitShowsEverythingAndFillCoversEverything() {
        let sources: [(Double, Double)] = [(1920, 1080), (1080, 1920), (4032, 3024), (100, 100), (1, 5000)]
        let viewports: [(Double, Double)] = [(390, 844), (844, 390), (1024, 1024), (10, 3000)]
        for (sourceWidth, sourceHeight) in sources {
            for (viewWidth, viewHeight) in viewports {
                let fit = PreviewAspectTransform.scale(
                    sourceWidth: sourceWidth, sourceHeight: sourceHeight,
                    viewportWidth: viewWidth, viewportHeight: viewHeight, mode: .aspectFit
                )
                let fill = PreviewAspectTransform.scale(
                    sourceWidth: sourceWidth, sourceHeight: sourceHeight,
                    viewportWidth: viewWidth, viewportHeight: viewHeight, mode: .aspectFill
                )
                let label = "\(sourceWidth)x\(sourceHeight) in \(viewWidth)x\(viewHeight)"
                let epsilon = 1e-9
                // Fit: inside on both axes, touching on at least one.
                XCTAssertLessThanOrEqual(sourceWidth * fit, viewWidth + epsilon, label)
                XCTAssertLessThanOrEqual(sourceHeight * fit, viewHeight + epsilon, label)
                XCTAssertTrue(
                    abs(sourceWidth * fit - viewWidth) < epsilon || abs(sourceHeight * fit - viewHeight) < epsilon,
                    label
                )
                // Fill: covering on both axes, exact on at least one.
                XCTAssertGreaterThanOrEqual(sourceWidth * fill, viewWidth - epsilon, label)
                XCTAssertGreaterThanOrEqual(sourceHeight * fill, viewHeight - epsilon, label)
                XCTAssertTrue(
                    abs(sourceWidth * fill - viewWidth) < epsilon || abs(sourceHeight * fill - viewHeight) < epsilon,
                    label
                )
                XCTAssertLessThanOrEqual(fit, fill, label)
            }
        }
    }

    func testMatchingAspectRatiosNeedNoCrop() {
        let fit = PreviewAspectTransform.scale(
            sourceWidth: 1920, sourceHeight: 1080, viewportWidth: 960, viewportHeight: 540, mode: .aspectFit
        )
        let fill = PreviewAspectTransform.scale(
            sourceWidth: 1920, sourceHeight: 1080, viewportWidth: 960, viewportHeight: 540, mode: .aspectFill
        )
        XCTAssertEqual(fit, 0.5)
        XCTAssertEqual(fill, 0.5)
    }

    func testDegenerateSizesFallBackToIdentityScale() {
        // Before the first layout pass the viewport is 0x0; the scale must
        // stay finite so the renderer never receives inf/NaN.
        for (sourceWidth, sourceHeight, viewWidth, viewHeight) in [
            (0.0, 1080.0, 390.0, 844.0), (1920.0, 0.0, 390.0, 844.0),
            (1920.0, 1080.0, 0.0, 844.0), (1920.0, 1080.0, 390.0, 0.0),
            (-1920.0, 1080.0, 390.0, 844.0), (1920.0, 1080.0, 390.0, -844.0)
        ] {
            for mode in [PreviewContentMode.aspectFit, .aspectFill] {
                XCTAssertEqual(
                    PreviewAspectTransform.scale(
                        sourceWidth: sourceWidth, sourceHeight: sourceHeight,
                        viewportWidth: viewWidth, viewportHeight: viewHeight, mode: mode
                    ),
                    1
                )
            }
        }
    }
}

// MARK: - Frame throttle

final class CameraPreviewCadenceXCTests: XCTestCase {
    private func cadence(fps: Double) -> CameraPreviewProcessingCadence {
        CameraPreviewProcessingCadence(
            maximumFramesPerSecond: fps, analysisSampleStride: 6,
            segmentationSampleStride: 1, maximumSegmentationDimension: 512
        )
    }

    /// Feeds `seconds` of evenly spaced input and returns the accepted timestamps.
    private func accepted(inputFPS: Double, limitFPS: Double, seconds: Double) -> [TimeInterval] {
        let limit = cadence(fps: limitFPS)
        var next: TimeInterval?
        var result: [TimeInterval] = []
        for index in 0..<Int(inputFPS * seconds) {
            let uptime = 1_000 + Double(index) / inputFPS
            if limit.acceptsFrame(at: uptime, nextEligibleUptime: &next) { result.append(uptime) }
        }
        return result
    }

    func testSixtyHertzInputIsHalvedExactlyByAThirtyHertzLimit() {
        let frames = accepted(inputFPS: 60, limitFPS: 30, seconds: 10)
        XCTAssertEqual(frames.count, 300)
        // Even pacing: every accepted frame is exactly two source frames apart.
        for (previous, current) in zip(frames, frames.dropFirst()) {
            XCTAssertEqual(current - previous, 1.0 / 30, accuracy: 1e-6)
        }
    }

    func testLongRunRateNeverExceedsTheLimitAndDoesNotDriftFarBelowIt() {
        for (input, limit) in [(60.0, 24.0), (60.0, 20.0), (60.0, 10.0), (30.0, 24.0), (120.0, 30.0), (30.0, 20.0)] {
            let seconds = 20.0
            let frames = accepted(inputFPS: input, limitFPS: limit, seconds: seconds)
            let ceiling = Int(limit * seconds) + 1
            XCTAssertLessThanOrEqual(frames.count, ceiling, "\(input) -> \(limit)")
            // Input frames only land on a 1/input grid, so some loss against the
            // ideal rate is unavoidable; it must stay within one input period per frame.
            let worstInterval = 1 / limit + 1 / input
            XCTAssertGreaterThanOrEqual(
                frames.count, Int(seconds / worstInterval), "\(input) -> \(limit)"
            )
        }
    }

    func testInputSlowerThanTheLimitIsNeverDropped() {
        XCTAssertEqual(accepted(inputFPS: 15, limitFPS: 30, seconds: 4).count, 60)
        XCTAssertEqual(accepted(inputFPS: 24, limitFPS: 24, seconds: 5).count, 120)
    }

    func testAStallDoesNotReleaseABurstOfCatchUpFrames() {
        let limit = cadence(fps: 30)
        var next: TimeInterval?
        XCTAssertTrue(limit.acceptsFrame(at: 10, nextEligibleUptime: &next))
        // Five seconds without frames (session interruption), then frames 1 ms apart.
        XCTAssertTrue(limit.acceptsFrame(at: 15, nextEligibleUptime: &next))
        var burst = 0
        for step in 1...20 where limit.acceptsFrame(at: 15 + Double(step) * 0.001, nextEligibleUptime: &next) {
            burst += 1
        }
        XCTAssertEqual(burst, 0)
        XCTAssertTrue(limit.acceptsFrame(at: 15 + 1.0 / 30, nextEligibleUptime: &next))
    }

    func testAnEarlierTimestampIsRejectedWithoutMovingTheDeadline() {
        let limit = cadence(fps: 30)
        var next: TimeInterval?
        XCTAssertTrue(limit.acceptsFrame(at: 100, nextEligibleUptime: &next))
        let deadline = next
        XCTAssertFalse(limit.acceptsFrame(at: 99, nextEligibleUptime: &next))
        XCTAssertFalse(limit.acceptsFrame(at: 100.001, nextEligibleUptime: &next))
        XCTAssertEqual(next, deadline)
    }

    func testLimitingFramesPerSecondOnlyEverLowersTheCeiling() {
        let base = CameraPreviewProcessingCadence.resolve(thermalState: .fair, lowPowerMode: false)
        XCTAssertEqual(base.limitingFramesPerSecond(15).maximumFramesPerSecond, 15)
        // A looser limit must not speed a thermally limited preview back up.
        XCTAssertEqual(base.limitingFramesPerSecond(120), base)
        // Zero and negative limits floor at 1 fps instead of dividing by zero.
        XCTAssertEqual(base.limitingFramesPerSecond(0).maximumFramesPerSecond, 1)
        XCTAssertEqual(base.limitingFramesPerSecond(-30).minimumFrameInterval, 1)

        let limited = base.limitingFramesPerSecond(15)
        XCTAssertEqual(limited.analysisSampleStride, base.analysisSampleStride)
        XCTAssertEqual(limited.segmentationSampleStride, base.segmentationSampleStride)
        XCTAssertEqual(limited.maximumSegmentationDimension, base.maximumSegmentationDimension)
        XCTAssertEqual(limited.maximumDrawableDimension, base.maximumDrawableDimension)
    }

    func testHotterStatesNeverAskForMoreWorkThanCoolerOnes() {
        let ordered: [ProcessInfo.ThermalState] = [.nominal, .fair, .serious, .critical]
        let plans = ordered.map { CameraPreviewProcessingCadence.resolve(thermalState: $0, lowPowerMode: false) }
        for (cooler, hotter) in zip(plans, plans.dropFirst()) {
            XCTAssertLessThanOrEqual(hotter.maximumFramesPerSecond, cooler.maximumFramesPerSecond)
            XCTAssertLessThanOrEqual(hotter.maximumSegmentationDimension, cooler.maximumSegmentationDimension)
            XCTAssertLessThanOrEqual(
                hotter.maximumDrawableDimension ?? .infinity, cooler.maximumDrawableDimension ?? .infinity
            )
        }
        // Low power mode matters only while the device is cool; heat takes over after that.
        for state in ordered.dropFirst() {
            XCTAssertEqual(
                CameraPreviewProcessingCadence.resolve(thermalState: state, lowPowerMode: true),
                CameraPreviewProcessingCadence.resolve(thermalState: state, lowPowerMode: false)
            )
        }
        XCTAssertLessThan(
            CameraPreviewProcessingCadence.resolve(thermalState: .nominal, lowPowerMode: true).maximumFramesPerSecond,
            plans[0].maximumFramesPerSecond
        )
    }

    func testDrawableSizeNeverUpscalesAndNeverCollapsesToZero() {
        let capped = CameraPreviewProcessingCadence.resolve(thermalState: .critical, lowPowerMode: false)
        let uncapped = CameraPreviewProcessingCadence.resolve(thermalState: .nominal, lowPowerMode: false)

        // Before layout the bounds are empty; a 0x0 drawable is invalid.
        XCTAssertEqual(capped.drawableSize(bounds: .zero, scale: 3), CGSize(width: 1, height: 1))
        XCTAssertEqual(uncapped.drawableSize(bounds: .zero, scale: 0), CGSize(width: 1, height: 1))

        // A view already below the cap keeps its native pixel size.
        XCTAssertEqual(
            capped.drawableSize(bounds: CGSize(width: 100, height: 200), scale: 2),
            CGSize(width: 200, height: 400)
        )
        XCTAssertEqual(
            uncapped.drawableSize(bounds: CGSize(width: 430, height: 932), scale: 3),
            CGSize(width: 1290, height: 2796)
        )

        // Above the cap: longest side at the cap, aspect ratio within one pixel.
        for bounds in [CGSize(width: 430, height: 932), CGSize(width: 932, height: 430), CGSize(width: 800, height: 800)] {
            let size = capped.drawableSize(bounds: bounds, scale: 3)
            XCTAssertEqual(max(size.width, size.height), 720)
            XCTAssertEqual(
                size.width / size.height, bounds.width / bounds.height,
                accuracy: 1.0 / min(size.width, size.height) + 0.002
            )
        }
    }

    func testSegmentationSamplingStartsAtFrameOneAndFollowsTheStride() {
        let everyThird = CameraPreviewProcessingCadence(
            maximumFramesPerSecond: 30, analysisSampleStride: 6,
            segmentationSampleStride: 3, maximumSegmentationDimension: 256
        )
        XCTAssertEqual((-2...10).filter(everyThird.samplesSegmentation), [1, 4, 7, 10])

        // A zero or negative stride means "every frame", not a trap on modulo zero.
        let broken = CameraPreviewProcessingCadence(
            maximumFramesPerSecond: 30, analysisSampleStride: 6,
            segmentationSampleStride: 0, maximumSegmentationDimension: 256
        )
        XCTAssertEqual((0...4).filter(broken.samplesSegmentation), [1, 2, 3, 4])
    }

    func testFullRateCopyPolicyNeverTouchesThrottleState() {
        let limit = cadence(fps: 10)
        var active: CameraPreviewProcessingCadence?
        var next: TimeInterval?
        for index in 0..<120 {
            XCTAssertTrue(
                CameraPreviewFrameCopyPolicy.fullRate.shouldCopyBuffer(
                    isAppOwnedBuffer: false, cadence: limit, at: Double(index) / 120,
                    activeCadence: &active, nextEligibleUptime: &next
                )
            )
        }
        XCTAssertNil(active)
        XCTAssertNil(next)
    }

    func testThermalCopyPolicyThrottlesAtTheCadenceRateAndRestartsOnACadenceChange() {
        let slow = cadence(fps: 10)
        let fast = cadence(fps: 30)
        var active: CameraPreviewProcessingCadence?
        var next: TimeInterval?
        var copies = 0
        for index in 0..<120 where CameraPreviewFrameCopyPolicy.thermalLimitedPreview.shouldCopyBuffer(
            isAppOwnedBuffer: false, cadence: slow, at: 50 + Double(index) / 60,
            activeCadence: &active, nextEligibleUptime: &next
        ) {
            copies += 1
        }
        XCTAssertEqual(copies, 20)
        XCTAssertEqual(active, slow)

        // Switching cadence must not inherit the old 100 ms deadline.
        let switchTime = 50 + 119.0 / 60 + 0.001
        XCTAssertTrue(
            CameraPreviewFrameCopyPolicy.thermalLimitedPreview.shouldCopyBuffer(
                isAppOwnedBuffer: false, cadence: fast, at: switchTime,
                activeCadence: &active, nextEligibleUptime: &next
            )
        )
        XCTAssertEqual(active, fast)
        XCTAssertEqual(try XCTUnwrap(next), switchTime + 1.0 / 30, accuracy: 1e-9)
    }
}

// MARK: - Dual Aspect orientation timeline and placement

final class DualAspectRotationXCTests: XCTestCase {
    func testOrientationLookupMatchesALinearScanOnALargeUnsortedTimeline() {
        let orientations = CameraPhysicalOrientation.allCases
        // Deterministic pseudo-random, strictly distinct timestamps, shuffled.
        var state: UInt64 = 0x9E37_79B9_7F4A_7C15
        func nextRandom() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return state >> 33
        }
        var samples: [DualAspectRecordingOrientationSample] = []
        for index in 0..<257 {
            samples.append(
                DualAspectRecordingOrientationSample(
                    timeSeconds: Double(index) * 0.37 + 0.5,
                    physicalOrientation: orientations[Int(nextRandom() % UInt64(orientations.count))]
                )
            )
        }
        let ordered = samples
        for index in samples.indices.reversed() where index > 0 {
            samples.swapAt(index, Int(nextRandom() % UInt64(index + 1)))
        }
        let timeline = DualAspectRecordingRotationTimeline(
            startPhysicalOrientation: .portraitUpsideDown, samples: samples
        )

        var query = -1.0
        while query < 100 {
            let expected = ordered.last { $0.timeSeconds <= max(0, query) }?.physicalOrientation
                ?? .portraitUpsideDown
            XCTAssertEqual(timeline.physicalOrientation(at: query), expected, "t=\(query)")
            query += 0.0913
        }
        // Exactly on a sample boundary the new orientation already applies.
        for sample in ordered {
            XCTAssertEqual(
                timeline.physicalOrientation(at: sample.timeSeconds), sample.physicalOrientation
            )
        }
    }

    func testOrientationLookupEdgeCases() {
        let empty = DualAspectRecordingRotationTimeline(startPhysicalOrientation: .landscapeLeft)
        for time in [-10.0, 0, 3, .infinity, .nan] {
            XCTAssertEqual(empty.physicalOrientation(at: time), .landscapeLeft)
        }

        let timeline = DualAspectRecordingRotationTimeline(
            startPhysicalOrientation: .portrait,
            samples: [
                .init(timeSeconds: 2, physicalOrientation: .landscapeRight),
                .init(timeSeconds: 5, physicalOrientation: .portraitUpsideDown)
            ]
        )
        XCTAssertEqual(timeline.physicalOrientation(at: 1.999_999), .portrait)
        XCTAssertEqual(timeline.physicalOrientation(at: 2), .landscapeRight)
        XCTAssertEqual(timeline.physicalOrientation(at: 4.999_999), .landscapeRight)
        XCTAssertEqual(timeline.physicalOrientation(at: 1e12), .portraitUpsideDown)
        // Unusable query times are read as the start of the take, not its end.
        XCTAssertEqual(timeline.physicalOrientation(at: .nan), .portrait)
        XCTAssertEqual(timeline.physicalOrientation(at: .infinity), .portrait)
        XCTAssertEqual(timeline.physicalOrientation(at: -.infinity), .portrait)
    }

    func testASampleAtTimeZeroOverridesTheStartOrientationForLookupOnly() {
        let timeline = DualAspectRecordingRotationTimeline(
            startPhysicalOrientation: .portrait,
            samples: [.init(timeSeconds: 0, physicalOrientation: .landscapeLeft)]
        )
        XCTAssertEqual(timeline.physicalOrientation(at: 0), .landscapeLeft)
        // Rotation is still measured against the orientation the take started in.
        XCTAssertEqual(
            timeline.rotationDegrees(at: 0, paneOrientation: .portrait, defaultPaneOrientation: .portrait),
            270
        )
    }

    func testRotationOverATakeCountersThePhysicalTurnAndReturnsToTheStartValue() {
        let timeline = DualAspectRecordingRotationTimeline(
            startPhysicalOrientation: .portrait,
            samples: [
                .init(timeSeconds: 2, physicalOrientation: .landscapeLeft),
                .init(timeSeconds: 4, physicalOrientation: .portraitUpsideDown),
                .init(timeSeconds: 6, physicalOrientation: .landscapeRight),
                .init(timeSeconds: 8, physicalOrientation: .portrait)
            ]
        )
        func degrees(_ time: Double, pane: CameraPhysicalOrientation = .portrait) -> Double {
            timeline.rotationDegrees(at: time, paneOrientation: pane, defaultPaneOrientation: .portrait)
        }
        XCTAssertEqual([1, 3, 5, 7, 9].map { degrees($0) }, [0, 270, 180, 90, 0])
        // A pane preset adds a constant offset on top of the same physical correction.
        XCTAssertEqual([1, 3, 5, 7, 9].map { degrees($0, pane: .landscapeLeft) }, [90, 0, 270, 180, 90])
    }

    func testPresentationDegreesAreNormalisedAndCancelWhenNothingMoved() {
        for pane in CameraPhysicalOrientation.allCases {
            for defaultPane in CameraPhysicalOrientation.allCases {
                for start in CameraPhysicalOrientation.allCases {
                    for current in CameraPhysicalOrientation.allCases {
                        let value = DualAspectRecordingRotation.presentationDegrees(
                            paneOrientation: pane, defaultPaneOrientation: defaultPane,
                            startPhysicalOrientation: start, currentPhysicalOrientation: current
                        )
                        XCTAssertTrue((0..<360).contains(value), "\(value)")
                        XCTAssertEqual(value.truncatingRemainder(dividingBy: 90), 0)
                    }
                    // Phone not turned since the start: only the pane offset remains,
                    // whatever orientation the take started in.
                    XCTAssertEqual(
                        DualAspectRecordingRotation.presentationDegrees(
                            paneOrientation: pane, defaultPaneOrientation: defaultPane,
                            startPhysicalOrientation: start, currentPhysicalOrientation: start
                        ),
                        DualAspectRecordingRotation.presentationDegrees(
                            paneOrientation: pane, defaultPaneOrientation: defaultPane,
                            startPhysicalOrientation: .portrait, currentPhysicalOrientation: .portrait
                        )
                    )
                }
                // Default pane, phone not turned: no rotation at all.
                XCTAssertEqual(
                    DualAspectRecordingRotation.presentationDegrees(
                        paneOrientation: defaultPane, defaultPaneOrientation: defaultPane,
                        startPhysicalOrientation: pane, currentPhysicalOrientation: pane
                    ),
                    0
                )
            }
        }
    }

    func testFrameRotationOffsetIsAntisymmetricAndFallbackIsUsedWithoutASource() {
        for first in CameraPhysicalOrientation.allCases {
            XCTAssertEqual(DualAspectFrameRotation.offset(orientation: first, defaultOrientation: first), 0)
            for second in CameraPhysicalOrientation.allCases {
                XCTAssertEqual(
                    DualAspectFrameRotation.offset(orientation: first, defaultOrientation: second),
                    -DualAspectFrameRotation.offset(orientation: second, defaultOrientation: first)
                )
                let degrees = DualAspectFrameRotation.degrees(
                    source: nil, fallback: 90, orientation: first, defaultOrientation: second
                )
                XCTAssertTrue((0..<360).contains(degrees))
            }
        }
        XCTAssertEqual(
            DualAspectFrameRotation.degrees(
                source: nil, fallback: 90, orientation: .portrait, defaultOrientation: .portrait
            ),
            90
        )
        // landscapeRight is -90 from portrait: 90 - 90 wraps to 0, and 0 - 90 to 270.
        XCTAssertEqual(
            DualAspectFrameRotation.degrees(
                source: nil, fallback: 90, orientation: .landscapeRight, defaultOrientation: .portrait
            ),
            0
        )
        XCTAssertEqual(
            DualAspectFrameRotation.degrees(
                source: nil, fallback: 0, orientation: .landscapeRight, defaultOrientation: .portrait
            ),
            270
        )
        // A resolved source replaces the fallback entirely.
        let source = CameraOrientationResolution(
            sensor: SensorUprightSnapshot(position: .back, deviceType: "fixture", previewAngle: 180, captureAngle: 0),
            canvas: .followDevice, mirror: false
        )
        XCTAssertEqual(
            DualAspectFrameRotation.degrees(
                source: source, fallback: 90, orientation: .landscapeLeft, defaultOrientation: .portrait
            ),
            270
        )
    }

    func testAspectFitPlacementStaysCentredInsideTheCanvasAtAnyAngle() {
        let sources = [CGSize(width: 1920, height: 1080), CGSize(width: 1080, height: 1920), CGSize(width: 640, height: 640)]
        let canvases = [CGSize(width: 1080, height: 1920), CGSize(width: 1920, height: 1080), CGSize(width: 500, height: 500)]
        let epsilon: CGFloat = 1e-6
        for source in sources {
            for canvas in canvases {
                var angle = -720.0
                while angle <= 720 {
                    let placement = DualAspectRecordingRotation.aspectFitPlacement(
                        sourceSize: source, canvasSize: canvas, rotationDegrees: angle
                    )
                    let frame = placement.frame
                    let label = "\(source) in \(canvas) at \(angle)"
                    XCTAssertGreaterThanOrEqual(frame.minX, -epsilon, label)
                    XCTAssertGreaterThanOrEqual(frame.minY, -epsilon, label)
                    XCTAssertLessThanOrEqual(frame.maxX, canvas.width + epsilon, label)
                    XCTAssertLessThanOrEqual(frame.maxY, canvas.height + epsilon, label)
                    XCTAssertEqual(frame.midX, canvas.width / 2, accuracy: epsilon, label)
                    XCTAssertEqual(frame.midY, canvas.height / 2, accuracy: epsilon, label)
                    // Fit means at least one axis is used completely.
                    XCTAssertTrue(
                        abs(frame.width - canvas.width) < 1e-3 || abs(frame.height - canvas.height) < 1e-3,
                        label
                    )
                    XCTAssertTrue((0..<360).contains(placement.rotationDegrees), label)
                    angle += 22.5
                }
            }
        }
    }

    func testQuarterTurnSwapsTheFootprintAndFullTurnsAreEquivalent() {
        let landscape = CGSize(width: 1920, height: 1080)
        let portraitCanvas = CGSize(width: 1080, height: 1920)

        let upright = DualAspectRecordingRotation.aspectFitPlacement(
            sourceSize: landscape, canvasSize: portraitCanvas, rotationDegrees: 0
        )
        // Unrotated landscape in a portrait canvas is letterboxed.
        XCTAssertEqual(upright.frame.width, 1080, accuracy: 1e-6)
        XCTAssertEqual(upright.frame.height, 607.5, accuracy: 1e-6)

        let turned = DualAspectRecordingRotation.aspectFitPlacement(
            sourceSize: landscape, canvasSize: portraitCanvas, rotationDegrees: 90
        )
        // Turned a quarter, the same frame fills the canvas edge to edge.
        XCTAssertEqual(turned.frame.minX, 0, accuracy: 1e-6)
        XCTAssertEqual(turned.frame.minY, 0, accuracy: 1e-6)
        XCTAssertEqual(turned.frame.width, 1080, accuracy: 1e-6)
        XCTAssertEqual(turned.frame.height, 1920, accuracy: 1e-6)

        for equivalent: Double in [450, -270, 3690] {
            let placement = DualAspectRecordingRotation.aspectFitPlacement(
                sourceSize: landscape, canvasSize: portraitCanvas, rotationDegrees: equivalent
            )
            XCTAssertEqual(placement.rotationDegrees, 90)
            XCTAssertEqual(placement.frame.width, turned.frame.width, accuracy: 1e-6)
            XCTAssertEqual(placement.frame.height, turned.frame.height, accuracy: 1e-6)
        }

        // A non-finite angle is drawn upright instead of producing NaN geometry.
        for broken in [Double.nan, .infinity, -.infinity] {
            let placement = DualAspectRecordingRotation.aspectFitPlacement(
                sourceSize: landscape, canvasSize: portraitCanvas, rotationDegrees: broken
            )
            XCTAssertEqual(placement.rotationDegrees, 0)
            XCTAssertEqual(placement.frame.width, upright.frame.width, accuracy: 1e-6)
            XCTAssertEqual(placement.frame.height, upright.frame.height, accuracy: 1e-6)
        }
    }

    func testMirroringChangesOnlyTheRotationSign() {
        for angle in [0.0, 90, 180, 270, 45] {
            let plain = DualAspectRecordingRotation.aspectFitPlacement(
                sourceSize: CGSize(width: 1920, height: 1080), canvasSize: CGSize(width: 1080, height: 1920),
                rotationDegrees: angle
            )
            let mirrored = DualAspectRecordingRotation.aspectFitPlacement(
                sourceSize: CGSize(width: 1920, height: 1080), canvasSize: CGSize(width: 1080, height: 1920),
                rotationDegrees: angle, mirrored: true
            )
            XCTAssertEqual(mirrored.frame, plain.frame)
            XCTAssertEqual(mirrored.rotationDegrees, -plain.rotationDegrees)
        }
    }
}

// MARK: - Buffer pool bound

final class CameraPreviewBufferPoolXCTests: XCTestCase {
    func testPoolBoundGrowsMonotonicallyAndStaysFinite() {
        let range = [-3, 0, 1, 2, 4, 6, 8, 12, 16, 100]
        var maximumSeen = 0
        for minimum in range {
            for requested in range {
                for history in range {
                    for consumers in range {
                        let bound = CameraPreviewBufferPoolPolicy.maximumBufferCount(
                            minimumBufferCount: minimum, requestedMaximumBufferCount: requested,
                            retainedHistoryBufferCount: history, retainedConsumerBufferCount: consumers
                        )
                        maximumSeen = max(maximumSeen, bound)
                        // Always room for one warm buffer plus the next copy.
                        XCTAssertGreaterThanOrEqual(bound, 2)
                        // Holding one more buffer elsewhere can never shrink the pool.
                        XCTAssertGreaterThanOrEqual(
                            CameraPreviewBufferPoolPolicy.maximumBufferCount(
                                minimumBufferCount: minimum, requestedMaximumBufferCount: requested,
                                retainedHistoryBufferCount: history + 1, retainedConsumerBufferCount: consumers
                            ),
                            bound
                        )
                        XCTAssertGreaterThanOrEqual(
                            CameraPreviewBufferPoolPolicy.maximumBufferCount(
                                minimumBufferCount: minimum, requestedMaximumBufferCount: requested,
                                retainedHistoryBufferCount: history, retainedConsumerBufferCount: consumers + 1
                            ),
                            bound
                        )
                    }
                }
            }
        }
        // Runaway caller counts cannot make the pool unbounded.
        XCTAssertEqual(
            CameraPreviewBufferPoolPolicy.maximumBufferCount(
                minimumBufferCount: .max, requestedMaximumBufferCount: .max,
                retainedHistoryBufferCount: .max, retainedConsumerBufferCount: .max
            ),
            maximumSeen
        )
        XCTAssertEqual(
            CameraPreviewBufferPoolPolicy.maximumBufferCount(
                minimumBufferCount: .min, requestedMaximumBufferCount: .min,
                retainedHistoryBufferCount: .min, retainedConsumerBufferCount: .min
            ),
            2
        )
    }

    func testEveryRetainedBufferBelowTheCapsAddsExactlyOneSlot() {
        func bound(history: Int, consumers: Int) -> Int {
            CameraPreviewBufferPoolPolicy.maximumBufferCount(
                minimumBufferCount: 3, requestedMaximumBufferCount: 3,
                retainedHistoryBufferCount: history, retainedConsumerBufferCount: consumers
            )
        }
        // Too small a bound stalls the preview: each buffer a consumer still
        // holds must be matched by a free one.
        for history in 0...12 {
            for consumers in 0...16 {
                XCTAssertEqual(bound(history: history, consumers: consumers), 3 + history + consumers + 1)
            }
        }
    }
}
