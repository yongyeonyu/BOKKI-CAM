import XCTest
@testable import CaptureEngine

final class CaptureEngineRequestTests: XCTestCase {
    private let photo4k = EngineFormatCandidate(index: 0, dimensions: .init(width: 4032, height: 3024),
        maxPhotoDimensions: [.init(width: 4032, height: 3024)], maxFrameRate: 30, isFullRange: true, isVideoBinned: false)
    private let photoLight = EngineFormatCandidate(index: 1, dimensions: .init(width: 1920, height: 1440),
        maxPhotoDimensions: [.init(width: 1920, height: 1440), .init(width: 4032, height: 3024)], maxFrameRate: 30, isFullRange: true, isVideoBinned: false)
    private let video1080v = EngineFormatCandidate(index: 2, dimensions: .init(width: 1920, height: 1080),
        maxPhotoDimensions: [.init(width: 1920, height: 1080)], maxFrameRate: 60, isFullRange: false, isVideoBinned: false)
    private let video1080f = EngineFormatCandidate(index: 3, dimensions: .init(width: 1920, height: 1080),
        maxPhotoDimensions: [.init(width: 1920, height: 1080), .init(width: 3840, height: 2160)], maxFrameRate: 60, isFullRange: true, isVideoBinned: false)
    private let video4k = EngineFormatCandidate(index: 4, dimensions: .init(width: 3840, height: 2160),
        maxPhotoDimensions: [.init(width: 3840, height: 2160)], maxFrameRate: 30, isFullRange: true, isVideoBinned: false)

    func testENGV2ACT01PhotoGraphHasNoMovieOutputAndVideoKeepsStills() {
        let photo = CaptureEngineRequest(mode: .photo, position: .back, deviceID: nil)
        XCTAssertEqual(photo.outputs, [.preview, .photo])
        let video = CaptureEngineRequest(mode: .video, position: .back, deviceID: nil, includesAudio: true, deliversFrames: true)
        XCTAssertEqual(video.outputs, [.preview, .photo, .movieFile, .audioData, .videoData])
    }

    func testENGV2ACT01PhotoVideoSwitchIsOneReconfigureNotARebuild() {
        let photo = CaptureEngineRequest(mode: .photo, position: .back, deviceID: "wide").graphRequest()
        let video = CaptureEngineRequest(mode: .video, position: .back, deviceID: "wide",
                                         videoDimensions: .init(width: 1920, height: 1080), includesAudio: true).graphRequest()
        XCTAssertEqual(SingleCameraGraphPlanner.change(from: photo, to: video),
                       .reconfigure(add: [.movieFile, .audioData], remove: [], formatChanged: true))
        XCTAssertEqual(SingleCameraGraphPlanner.change(from: video, to: video), .unchanged)
    }

    func testENGV2ACT01PhotoPicksTheLightestFormatThatCarriesTheRequestedPhotoSize() throws {
        let request = CaptureEngineRequest(mode: .photo, position: .back, deviceID: nil, photoDimensions: .init(width: 4032, height: 3024))
        let choice = try XCTUnwrap(EngineFormatSelector.select(request, from: [photo4k, photoLight, video4k]))
        XCTAssertEqual(choice.candidate.index, 1)
        XCTAssertEqual(choice.photoDimensions, .init(width: 4032, height: 3024))
        XCTAssertFalse(choice.photoSizeLimitedByDevice)
    }

    /// 48 MP requested on a 12 MP lens (iPhone 11 Pro): the lens's own largest, flagged.
    func testENGV2ACT01PhotoLargerThanTheLensUsesTheLensMaximumAndSaysSo() throws {
        let request = CaptureEngineRequest(mode: .photo, position: .back, deviceID: nil, photoDimensions: .init(width: 8064, height: 6048))
        let choice = try XCTUnwrap(EngineFormatSelector.select(request, from: [photo4k, photoLight]))
        XCTAssertEqual(choice.photoDimensions, .init(width: 4032, height: 3024))
        XCTAssertTrue(choice.photoSizeLimitedByDevice)
    }

    /// CRITFL1005: an unavailable video size or rate is unsupported, never a smaller one.
    func testENGV2ACT01VideoNeverFallsToASmallerSizeOrLowerRate() throws {
        let fourK60 = CaptureEngineRequest(mode: .video, position: .back, deviceID: nil,
                                           videoDimensions: .init(width: 3840, height: 2160), frameRate: 60)
        XCTAssertNil(EngineFormatSelector.select(fourK60, from: [video1080v, video1080f, video4k]))
        let hd60 = CaptureEngineRequest(mode: .video, position: .back, deviceID: nil,
                                        videoDimensions: .init(width: 1920, height: 1080), frameRate: 60)
        let choice = try XCTUnwrap(EngineFormatSelector.select(hd60, from: [video1080v, video1080f, video4k]))
        XCTAssertEqual(choice.candidate.index, 3, "full range preferred")
        XCTAssertEqual(choice.photoDimensions, .init(width: 3840, height: 2160))
    }

    func testENGV2BUS02IntervalSummaryUsesNearestRankAndSkipsRestarts() throws {
        let summary = try XCTUnwrap(FrameIntervalSummary.of(timestamps: [0, 0.033, 0.066, 0.1, 0.05, 0.2]))
        XCTAssertEqual(summary.count, 4)
        XCTAssertEqual(summary.maxMilliseconds, 150, accuracy: 1e-6)
        let gaps = try XCTUnwrap(FrameIntervalSummary.of(gapsMilliseconds: Array(repeating: 33.3, count: 19) + [100]))
        XCTAssertEqual(gaps.medianMilliseconds, 33.3, accuracy: 1e-9)
        XCTAssertEqual(gaps.p95Milliseconds, 33.3, accuracy: 1e-9)
        XCTAssertNil(FrameIntervalSummary.of(timestamps: [1]))
    }

    func testENGV2BUS02WindowReportsOncePerSecond() {
        var window = FrameIntervalWindow()
        var summaries: [FrameIntervalSummary] = []
        for index in 0...90 {
            if let summary = window.add(Double(index) / 30) { summaries.append(summary) }
        }
        XCTAssertEqual(summaries.count, 3)
        XCTAssertEqual(summaries[0].medianMilliseconds, 1000.0 / 30, accuracy: 1e-6)
    }
}
