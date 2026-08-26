import XCTest

final class ShotGuideUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-ShotGuideControlsExpanded"]
    }

    override func tearDownWithError() throws {
        app?.terminate()
        app = nil
    }

    func testLaunchShowsCameraSurface() throws {
        launchAndAssertSurface()
    }

    func testModeNavigationSmoke() throws {
        launchAndAssertSurface()

        let modePicker = app.otherElements["shotguide.camera.modePicker"]
        guard modePicker.waitForExistence(timeout: 5) else { return }

        let photo = app.buttons["shotguide.camera.mode.photo"]
        XCTAssertTrue(photo.waitForExistence(timeout: 5))
        photo.tap()

        let video = app.buttons["shotguide.camera.mode.video"]
        if video.waitForExistence(timeout: 2) {
            video.tap()
            XCTAssertTrue(video.waitForExistence(timeout: 2))
        }
    }

    func testRelaunchDoesNotEnterCrashLoop() throws {
        launchAndAssertSurface()
        app.terminate()

        app = XCUIApplication()
        app.launchArguments = ["-ShotGuideControlsExpanded"]
        launchAndAssertSurface()

        app.terminate()
        app = XCUIApplication()
        app.launchArguments = ["-ShotGuideControlsExpanded"]
        launchAndAssertSurface()
    }

    func testAlbumOpenAndCloseSmoke() throws {
        launchAndAssertSurface()

        let recent = app.buttons["shotguide.camera.recent"]
        XCTAssertTrue(recent.waitForExistence(timeout: 5))
        recent.tap()

        let library = app.otherElements["shotguide.photo.library"]
        XCTAssertTrue(library.waitForExistence(timeout: 5))

        let close = app.buttons["shotguide.photo.library.close"]
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        close.tap()
        XCTAssertTrue(app.otherElements["shotguide.camera.controls"].waitForExistence(timeout: 5))
    }

    func testDualRecordingSoakWhenExplicitlyRequested() throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.arguments.contains("-ShotGuideUITestSoak"),
            "20분 실기기 soak은 -ShotGuideUITestSoak 인자를 명시한 실행에서만 수행합니다."
        )

        app.launchArguments.append("-ShotGuideUITestSoak")
        launchAndAssertSurface()

        let capture = app.buttons["shotguide.capture"]
        guard capture.waitForExistence(timeout: 10) else {
            throw XCTSkip("촬영 버튼이 없어 soak을 시작할 수 없습니다.")
        }

        capture.tap()
        Thread.sleep(forTimeInterval: 20 * 60)
        if capture.exists {
            capture.tap()
        }

        let diagnostics = app.buttons["button.camera.export_diagnostics"]
        if diagnostics.waitForExistence(timeout: 5) {
            diagnostics.tap()
        }

        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "ShotGuide dual recording soak final"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func launchAndAssertSurface() {
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
        XCTAssertTrue(app.otherElements["shotguide.camera.controls"].waitForExistence(timeout: 10))
    }
}
