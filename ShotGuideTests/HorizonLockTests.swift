import AVFoundation
import CoreMedia
import CoreVideo
import XCTest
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

    func testVIDHZ913A1LevelUsesAbsoluteHorizonForInitialTilt() {
        var filter = HorizonLockAngleFilter(mode: .level15)
        let transform = filter.transform(
            rollRadians: 15 * .pi / 180,
            timestamp: 0,
            width: 160,
            height: 120
        )

        XCTAssertEqual(transform.rotationDegrees, -15, accuracy: 0.000_001)
        XCTAssertGreaterThan(transform.cropScale, 1)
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

    func testVIDHZ913A1InitialTiltRendersNativeDimensionsWithoutBlackCorners() throws {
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
        let frame = try XCTUnwrap(processor.process(source))
        let output = try XCTUnwrap(CMSampleBufferGetImageBuffer(frame.sampleBuffer))
        XCTAssertEqual(CVPixelBufferGetWidth(output), 160)
        XCTAssertEqual(CVPixelBufferGetHeight(output), 120)
        XCTAssertEqual(frame.transform.rotationDegrees, -15, accuracy: 0.000_001)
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
        XCTAssertEqual(CVPixelBufferGetWidth(output), 160)
        XCTAssertEqual(CVPixelBufferGetHeight(output), 120)
        assertCenterMarkerAndVisibleCorners(in: output)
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
}

private enum HorizonLockTestError: Error {
    case pixelBuffer
    case format
    case sampleBuffer
}

private final class TestMotionSource: HorizonLockMotionSource {
    var isAvailable = true
    private var handler: ((HorizonLockMotionSample) -> Void)?

    @discardableResult
    func start(_ handler: @escaping (HorizonLockMotionSample) -> Void) -> Bool {
        self.handler = handler
        return true
    }

    func stop() {
        handler = nil
    }
}
