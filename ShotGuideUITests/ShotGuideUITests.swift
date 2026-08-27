import XCTest

final class ShotGuideUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-ShotGuideControlsExpanded", "-ShotGuideCameraDemo"]
    }

    override func tearDownWithError() throws {
        app?.terminate()
        app = nil
    }

    func testSmokeLaunchShowsCameraSurface() throws {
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
        app.launchArguments = ["-ShotGuideControlsExpanded", "-ShotGuideCameraDemo"]
        launchAndAssertSurface()

        app.terminate()
        app = XCUIApplication()
        app.launchArguments = ["-ShotGuideControlsExpanded", "-ShotGuideCameraDemo"]
        launchAndAssertSurface()
    }

    func testAlbumOpenAndCloseSmoke() throws {
        launchAndAssertSurface()
        let permissionMonitor = addUIInterruptionMonitor(
            withDescription: "Photo library permission"
        ) { alert in
            for label in [
                "Allow Full Access",
                "Allow Access to All Photos",
                "전체 접근 허용"
            ] where alert.buttons[label].exists {
                alert.buttons[label].tap()
                return true
            }
            return false
        }
        defer { removeUIInterruptionMonitor(permissionMonitor) }

        let recent = app.buttons["shotguide.camera.recent"]
        XCTAssertTrue(recent.waitForExistence(timeout: 5))
        recent.tap()

        let close = app.buttons["shotguide.photo.library.close"]
        if !close.waitForExistence(timeout: 2) {
            app.tap()
        }
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        close.tap()
        XCTAssertTrue(app.otherElements["shotguide.camera.controls"].waitForExistence(timeout: 5))
    }

    func testMultiPhotoCaptureReturnsToReadyOnRealDevice() throws {
        try XCTSkipIf(isSimulator, "실제 멀티센서 촬영은 실기기에서만 검증합니다.")
        XCUIDevice.shared.orientation = .portrait
        app = XCUIApplication()
        app.launchArguments = [
            "-ShotGuideControlsExpanded",
            "-ShotGuideInitialMode",
            "multiPhoto",
            "-ShotGuideSelectAllMultiPhotoRoles"
        ]
        launchAndAssertSurface()

        let capture = app.buttons["shotguide.capture"]
        XCTAssertTrue(capture.waitForExistence(timeout: 15))
        let ready = NSPredicate(format: "enabled == true")
        XCTAssertEqual(
            XCTWaiter.wait(
                for: [XCTNSPredicateExpectation(predicate: ready, object: capture)],
                timeout: 15
            ),
            .completed
        )

        capture.tap()
        XCTAssertTrue(
            waitForCaptureState("busy", capture: capture, timeout: 5),
            "멀티사진 셔터가 중복 입력을 차단하지 않았습니다."
        )
        XCTAssertTrue(
            waitForCaptureState("idle", capture: capture, timeout: 45),
            "멀티사진 원본 촬영과 저장 뒤 셔터가 복구되지 않았습니다."
        )
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 5))
    }

    func testDualRecordingSoakWhenExplicitlyRequested() throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.arguments.contains("-ShotGuideUITestSoak"),
            "20분 실기기 soak은 -ShotGuideUITestSoak 인자를 명시한 실행에서만 수행합니다."
        )
        try XCTSkipUnless(
            !isSimulator,
            "실제 sensor pass는 Simulator에서 완료 처리하지 않습니다."
        )

        app = XCUIApplication()
        app.launchArguments = ["-ShotGuideControlsExpanded", "-ShotGuideUITestSoak"]
        launchAndAssertSurface()

        let dualMode = app.buttons["shotguide.camera.mode.dualCapture"]
        guard dualMode.waitForExistence(timeout: 10) else {
            throw XCTSkip("이 기기에서 듀얼 카메라 모드가 제공되지 않습니다.")
        }
        dualMode.tap()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 5))

        let capture = app.buttons["shotguide.capture"]
        guard capture.waitForExistence(timeout: 10) else {
            throw XCTSkip("촬영 버튼이 없어 soak을 시작할 수 없습니다.")
        }

        let startedAt = Date()
        capture.tap()
        XCTAssertTrue(
            waitForCaptureState("recording", capture: capture, timeout: 15),
            "듀얼 녹화가 실제 recording 상태에 진입하지 않았습니다."
        )
        let deadline = startedAt.addingTimeInterval(20 * 60)
        var nextAttachmentAt = startedAt.addingTimeInterval(30)
        while Date() < deadline {
            let now = Date()
            RunLoop.current.run(until: min(deadline, now.addingTimeInterval(1)))
            guard app.wait(for: .runningForeground, timeout: 2) else {
                addSoakResultAttachment(
                    startedAt: startedAt,
                    result: "fail",
                    reason: "app_not_running"
                )
                XCTFail("20분 듀얼 녹화 중 앱이 foreground 상태를 잃었습니다.")
                return
            }
            guard capture.exists, capture.value as? String == "recording" else {
                addSoakResultAttachment(
                    startedAt: startedAt,
                    result: "fail",
                    reason: "recording_stopped_before_deadline"
                )
                XCTFail("20분 완료 전에 듀얼 녹화 상태가 종료되었습니다.")
                return
            }
            if Date() >= nextAttachmentAt {
                addSoakHeartbeatAttachment(startedAt: startedAt)
                nextAttachmentAt = nextAttachmentAt.addingTimeInterval(30)
            }
        }
        XCTAssertTrue(capture.exists, "20분 완료 후 촬영 버튼이 사라졌습니다.")
        capture.tap()
        XCTAssertTrue(
            waitForCaptureState("idle", capture: capture, timeout: 30),
            "듀얼 writer 종료 후 idle 상태로 복귀하지 않았습니다."
        )

        addSoakResultAttachment(
            startedAt: startedAt,
            result: "pass",
            reason: "recording_state_held_for_20_minutes_and_stopped"
        )

        let diagnostics = app.buttons["button.camera.export_diagnostics"]
        if diagnostics.waitForExistence(timeout: 5) { diagnostics.tap() }
    }

    private func launchAndAssertSurface() {
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
        XCTAssertTrue(app.otherElements["shotguide.camera.controls"].waitForExistence(timeout: 10))
    }

    private var isSimulator: Bool {
        let environment = ProcessInfo.processInfo.environment
        return environment["SIMULATOR_DEVICE_NAME"] != nil
            || environment["SIMULATOR_UDID"] != nil
            || environment["SIMULATOR_ROOT"] != nil
    }

    private func waitForCaptureState(
        _ expectedValue: String,
        capture: XCUIElement,
        timeout: TimeInterval
    ) -> Bool {
        let predicate = NSPredicate(format: "value == %@", expectedValue)
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: capture)
        return XCTWaiter.wait(for: [expectation], timeout: timeout) == .completed
    }

    private func addSoakHeartbeatAttachment(startedAt: Date) {
        let elapsed = Date().timeIntervalSince(startedAt)
        let attachment = XCTAttachment(
            string: String(format: "soak_heartbeat elapsed_seconds=%.1f app=foreground", elapsed)
        )
        attachment.name = String(format: "ShotGuide soak heartbeat %.0fs", elapsed)
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func addSoakResultAttachment(startedAt: Date, result: String, reason: String) {
        let elapsed = Date().timeIntervalSince(startedAt)
        let attachment = XCTAttachment(
            string: String(
                format: "soak_result=%@ reason=%@ elapsed_seconds=%.1f sensor_validation=real_device_required",
                result,
                reason,
                elapsed
            )
        )
        attachment.name = "ShotGuide dual recording soak result"
        attachment.lifetime = .keepAlways
        add(attachment)

        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "ShotGuide dual recording soak final"
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }
}
