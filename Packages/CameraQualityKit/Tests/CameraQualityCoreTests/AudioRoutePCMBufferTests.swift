import XCTest
import CameraQualityCore

// PERF1011A1: Frame positions and exact samples are the contract; storage may
// compact at any time without changing already returned mixer blocks.
final class AudioRoutePCMBufferTests: XCTestCase {
    func testOverlapKeepsFirstSamplesAndSilenceFillsTimestampGap() {
        let buffer = AudioRoutePCMBuffer(startFrame: 100, maximumFrames: 12)
        buffer.insert(samples: stereo([1, 2, 3]), at: 100)
        buffer.insert(samples: stereo([30, 4, 5]), at: 102)
        buffer.insert(samples: stereo([8, 9]), at: 107)
        XCTAssertEqual(buffer.startFrame, 100)
        XCTAssertEqual(buffer.endFrame, 109)
        XCTAssertEqual(buffer.samples(startFrame: 98, frameCount: 13),
                       stereo([0, 0, 1, 2, 3, 4, 5, 0, 0, 8, 9, 0, 0]))
    }

    func testConsumedPrefixAndOldCallbacksDoNotReappear() {
        let buffer = AudioRoutePCMBuffer(startFrame: 10, maximumFrames: 8)
        buffer.insert(samples: stereo([1, 2, 3, 4]), at: 10)
        buffer.discard(before: 12)
        buffer.insert(samples: stereo([8, 8, 8, 8, 5]), at: 10)
        XCTAssertEqual(buffer.samples(startFrame: 12, frameCount: 3), stereo([3, 4, 5]))
        buffer.discard(before: 100)
        XCTAssertEqual(buffer.startFrame, 15)
        XCTAssertEqual(buffer.frameCount, 0)
        buffer.insert(samples: stereo([9, 9, 9]), at: 14)
        XCTAssertEqual(buffer.frameCount, 0, "An empty route must reject stale callbacks as before")
        buffer.insert(samples: stereo([6]), at: 17)
        XCTAssertEqual(buffer.startFrame, 17)
        XCTAssertEqual(buffer.endFrame, 18)
    }

    func testBoundedTailWithLargeCallbacksAndGapReset() {
        let buffer = AudioRoutePCMBuffer(startFrame: 0, maximumFrames: 4)
        buffer.insert(samples: stereo([1, 2, 3, 4, 5, 6]), at: 0)
        XCTAssertEqual(buffer.startFrame, 2)
        XCTAssertEqual(buffer.samples(startFrame: 2, frameCount: 4), stereo([3, 4, 5, 6]))
        buffer.insert(samples: stereo([9]), at: 10) // Exactly capacity: retain silence.
        XCTAssertEqual(buffer.startFrame, 7)
        XCTAssertEqual(buffer.samples(startFrame: 7, frameCount: 4), stereo([0, 0, 0, 9]))
        buffer.insert(samples: stereo([10, 11]), at: 16) // Beyond capacity: start a new run.
        XCTAssertEqual(buffer.startFrame, 16)
        XCTAssertEqual(buffer.samples(startFrame: 16, frameCount: 2), stereo([10, 11]))
    }

    func testReturnedBlockSurvivesTrimAppendAndReuse() {
        let buffer = AudioRoutePCMBuffer(startFrame: 0, maximumFrames: 8)
        buffer.insert(samples: stereo([1, 2, 3, 4, 5, 6, 7, 8]), at: 0)
        let output = buffer.samples(startFrame: 2, frameCount: 4)
        buffer.discard(before: 7)
        buffer.insert(samples: stereo([9, 10, 11, 12]), at: 8)
        XCTAssertEqual(buffer.samples(startFrame: 7, frameCount: 5), stereo([8, 9, 10, 11, 12]))
        buffer.discard(before: 20)
        buffer.insert(samples: stereo([21]), at: 20)
        XCTAssertEqual(output, stereo([3, 4, 5, 6]))
    }

    func testLongStereoStreamMaintainsEveryChannelAndFrame() {
        let buffer = AudioRoutePCMBuffer(startFrame: 0, maximumFrames: 96_000)
        var cursor: Int64 = 0
        var end: Int64 = 0
        for _ in 0..<2_000 {
            let incoming = (0..<1_024).flatMap { offset -> [Float] in
                let value = Float(end + Int64(offset))
                return [value, -value]
            }
            buffer.insert(samples: incoming, at: end)
            end += 1_024
            while cursor + 960 <= end {
                let samples = buffer.samples(startFrame: cursor, frameCount: 480)
                for frame in 0..<480 {
                    XCTAssertEqual(samples[frame * 2], Float(cursor + Int64(frame)))
                    XCTAssertEqual(samples[frame * 2 + 1], -Float(cursor + Int64(frame)))
                }
                cursor += 480
                buffer.discard(before: cursor)
            }
            XCTAssertLessThanOrEqual(buffer.frameCount, 96_000)
            XCTAssertEqual(buffer.endFrame, end)
        }
    }

    func testPartialStereoAndEmptyInputLeaveTimelineUnchanged() {
        let buffer = AudioRoutePCMBuffer(startFrame: 12, maximumFrames: 4)
        buffer.insert(samples: [], at: 100)
        buffer.insert(samples: [1, 2, 3], at: 100)
        XCTAssertEqual(buffer.startFrame, 12)
        XCTAssertEqual(buffer.frameCount, 0)
        XCTAssertEqual(buffer.samples(startFrame: 12, frameCount: 0), [])
    }

    private func stereo(_ left: [Float]) -> [Float] {
        left.flatMap { [$0, $0 == 0 ? 0 : -$0] }
    }
}
