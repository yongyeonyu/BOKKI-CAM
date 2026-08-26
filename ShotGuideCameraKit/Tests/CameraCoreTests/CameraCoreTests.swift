import XCTest
@testable import CameraCore

final class CameraCoreTests: XCTestCase {
    func testCapabilityModeOrderAndGates() {
        var capability = CaptureCapability(hasBackCamera: true, supportsCinematic: true, supportsDualCapture: true, supportsDualAspect: true, supportsCreator: true)
        XCTAssertEqual(capability.availableModes, [.timeLapse, .cinematic, .video, .dualCapture, .dualAspect, .creator, .photo])
        capability.supportsDualCapture = false
        XCTAssertFalse(capability.availableModes.contains(.dualCapture))
        XCTAssertTrue(capability.supports(.creator))
    }

    func testCaptureContractsRoundTripThroughCodable() throws {
        let start = CaptureClock(nanoseconds: 10_000_000_000)
        let sync = SyncManifest(captureID: "set-1", commonStart: start, streams: [
            StreamTiming(streamID: "front", kind: .video, firstPresentationTimestamp: start, sampleCount: 2),
            StreamTiming(streamID: "back", kind: .video, firstPresentationTimestamp: CaptureClock(nanoseconds: 10_033_000_000), sampleCount: 2)
        ])
        let asset = CaptureAsset(id: "front-movie", kind: .video, url: URL(fileURLWithPath: "/tmp/front.mov"), firstPresentationTimestamp: start)
        let set = CaptureSetManifest(captureID: "set-1", assets: [asset], audioStems: [AudioStemDescriptor(id: "unused-1", role: .unused, assetID: "mic.wav")], synchronization: sync)
        let result = CaptureResult(mode: .dualCapture, assets: [asset], metadata: ["pipeline": "nativeMax"], setManifest: set)
        let copy = try JSONDecoder().decode(CaptureResult.self, from: JSONEncoder().encode(result))
        XCTAssertEqual(copy, result)
        XCTAssertEqual(sync.offset(of: "back"), -33_000_000)
    }

    func testVideoModeClassification() {
        XCTAssertTrue(CameraMode.creator.recordsVideo)
        XCTAssertFalse(CameraMode.dualAspect == .photo)
        XCTAssertFalse(CameraMode.portrait.recordsVideo)
    }
}
