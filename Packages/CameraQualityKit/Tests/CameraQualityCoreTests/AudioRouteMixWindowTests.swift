import XCTest
@testable import CameraQualityCore

final class AudioRouteMixWindowTests: XCTestCase {
    func testDelayedCallbacksWaitForAllConfiguredInputs() {
        XCTAssertEqual(AudioRouteMixWindow.endFrame(routeEnds: [1024, nil, nil], maximumEnd: 1024, origin: 0, maximumLag: 48000, final: false), 0)
        XCTAssertEqual(AudioRouteMixWindow.endFrame(routeEnds: [2048, 1024, 1800], maximumEnd: 2048, origin: 0, maximumLag: 48000, final: false), 1024)
        XCTAssertEqual(AudioRouteMixWindow.endFrame(routeEnds: [1024], maximumEnd: 1024, origin: 0, maximumLag: 48000, final: false), 1024)
    }

    func testMissingInputIsBoundedAndFinalTailIsFlushed() {
        XCTAssertEqual(AudioRouteMixWindow.endFrame(routeEnds: [49024, nil], maximumEnd: 49024, origin: 0, maximumLag: 48000, final: false), 49024)
        XCTAssertEqual(AudioRouteMixWindow.endFrame(routeEnds: [2048, 1024], maximumEnd: 2048, origin: 0, maximumLag: 48000, final: true), 2048)
        XCTAssertEqual(AudioRouteMixWindow.endFrame(routeEnds: [], maximumEnd: 2048, origin: 0, maximumLag: 48000, final: false), 2048)
    }
}
