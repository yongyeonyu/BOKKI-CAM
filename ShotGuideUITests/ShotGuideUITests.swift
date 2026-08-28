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

    func testResourceStatusPanelShowsCurrentStateAndTrend() throws {
        launchAndAssertSurface()

        let status = app.buttons["shotguide.resource.status"]
        XCTAssertTrue(status.waitForExistence(timeout: 10))
        XCTAssertFalse((status.value as? String ?? "").isEmpty)
        status.tap()

        let close = app.buttons["닫기"]
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["현재 상태"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["최근 5분"].waitForExistence(timeout: 5))
    }

    func testModeNavigationSmoke() throws {
        launchAndAssertSurface()

        let modePicker = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.modePicker")
            .matching(NSPredicate(format: "isSelected == true"))
            .firstMatch
        XCTAssertTrue(modePicker.waitForExistence(timeout: 5))

        let photo = app.buttons["shotguide.camera.mode.photo"]
        XCTAssertTrue(photo.waitForExistence(timeout: 5))
        photo.tap()

        let video = app.buttons["shotguide.camera.mode.video"]
        XCTAssertTrue(video.waitForExistence(timeout: 2))
        video.tap()
        XCTAssertTrue(video.waitForExistence(timeout: 2))
    }

    func testLUTSelectionKeepsSingleCameraOrientationOnRealDevice() throws {
        try XCTSkipIf(isSimulator, "LUT pixel-buffer 방향은 실기기 센서 화면으로 검증합니다.")
        defer { XCUIDevice.shared.orientation = .portrait }

        XCUIDevice.shared.orientation = .portrait
        app = XCUIApplication()
        app.launchArguments = [
            "-ShotGuideControlsExpanded",
            "-ShotGuideInitialMode",
            "photo",
            "-ShotGuideUITestSkipPhotoSave"
        ]
        launchAndAssertSurface()

        applyWorstCaseLUT(useIdentity: true)
        let flipCamera = app.buttons["shotguide.camera.flip"]
        XCTAssertTrue(flipCamera.waitForExistence(timeout: 10))
        if flipCamera.value as? String != "front" {
            let previousPosition = flipCamera.value as? String ?? ""
            flipCamera.tap()
            XCTAssertNotNil(
                waitForValueChange(in: flipCamera, from: previousPosition, timeout: 30),
                "전면 카메라로 전환되지 않았습니다."
            )
        }
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        let defaultFrontPortrait = XCTAttachment(screenshot: app.screenshot())
        defaultFrontPortrait.name = "ShotGuide LUT Apple default front portrait"
        defaultFrontPortrait.lifetime = .keepAlways
        add(defaultFrontPortrait)

        applyWorstCaseLUT(useIdentity: false)
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 5))
        let lutFrontPortrait = XCTAttachment(screenshot: app.screenshot())
        lutFrontPortrait.name = "ShotGuide LUT enabled front portrait"
        lutFrontPortrait.lifetime = .keepAlways
        add(lutFrontPortrait)

        XCUIDevice.shared.orientation = .landscapeRight
        XCTAssertTrue(app.otherElements["shotguide.camera.controls"].waitForExistence(timeout: 10))
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        let lutLandscape = XCTAttachment(screenshot: app.screenshot())
        lutLandscape.name = "ShotGuide LUT enabled landscape"
        lutLandscape.lifetime = .keepAlways
        add(lutLandscape)
    }

    func testModeAndCameraSwitchWorstCaseWhenExplicitlyRequested() throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.arguments.contains("-ShotGuideUITestWorstCase"),
            "실기기 worst-case는 -ShotGuideUITestWorstCase 인자를 명시한 실행에서만 수행합니다."
        )
        try XCTSkipIf(isSimulator, "카메라 graph 반복 전환은 실기기에서만 검증합니다.")

        let iterations = worstCaseIterationCount
        app = XCUIApplication()
        app.launchArguments = [
            "-ShotGuideControlsExpanded",
            "-ShotGuideInitialMode",
            "photo",
            "-ShotGuideUITestWorstCase",
            "-ShotGuideUITestSkipPhotoSave"
        ]
        launchAndAssertSurface()

        let modePicker = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.modePicker")
            .matching(NSPredicate(format: "isSelected == true"))
            .firstMatch
        let capture = app.buttons["shotguide.capture"]
        XCTAssertTrue(modePicker.waitForExistence(timeout: 10))
        XCTAssertTrue(capture.waitForExistence(timeout: 10))
        var movesForward = true
        for iteration in 0..<iterations {
            let previousMode = modePicker.value as? String ?? ""
            if movesForward {
                modePicker.swipeLeft()
            } else {
                modePicker.swipeRight()
            }
            if waitForValueChange(in: modePicker, from: previousMode, timeout: 3) == nil {
                movesForward.toggle()
                if movesForward {
                    modePicker.swipeLeft()
                } else {
                    modePicker.swipeRight()
                }
            }
            XCTAssertNotNil(
                waitForValueChange(in: modePicker, from: previousMode, timeout: 30),
                "모드 반복 \(iteration + 1)회에서 다음 모드로 전환되지 않았습니다."
            )
            XCTAssertTrue(
                waitForCaptureState("idle", capture: capture, timeout: 45),
                "모드 반복 \(iteration + 1)회에서 camera graph가 ready로 복구되지 않았습니다."
            )
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 5))
            if (iteration + 1).isMultiple(of: 10) {
                addWorstCaseHeartbeat(
                    phase: "mode",
                    iteration: iteration + 1,
                    value: modePicker.value as? String ?? "unknown"
                )
            }
        }

        app.terminate()
        app = XCUIApplication()
        app.launchArguments = [
            "-ShotGuideControlsExpanded",
            "-ShotGuideInitialMode",
            "video",
            "-ShotGuideUITestWorstCase",
            "-ShotGuideUITestSkipPhotoSave"
        ]
        launchAndAssertSurface()

        let videoCapture = app.buttons["shotguide.capture"]
        let flipCamera = app.buttons["shotguide.camera.flip"]
        XCTAssertTrue(videoCapture.waitForExistence(timeout: 10))
        XCTAssertTrue(flipCamera.waitForExistence(timeout: 10))
        for iteration in 0..<iterations {
            XCTAssertTrue(flipCamera.isEnabled && flipCamera.isHittable)
            let previousPosition = flipCamera.value as? String ?? ""
            flipCamera.tap()
            XCTAssertNotNil(
                waitForValueChange(in: flipCamera, from: previousPosition, timeout: 30),
                "카메라 반복 \(iteration + 1)회에서 전·후면 위치가 바뀌지 않았습니다."
            )
            XCTAssertTrue(
                waitForCaptureState("idle", capture: videoCapture, timeout: 45),
                "카메라 반복 \(iteration + 1)회에서 graph가 ready로 복구되지 않았습니다."
            )
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 5))

            if (iteration + 1).isMultiple(of: 20) {
                let orientationIndex = ((iteration + 1) / 20) % 3
                XCUIDevice.shared.orientation = [
                    UIDeviceOrientation.portrait,
                    .landscapeLeft,
                    .landscapeRight
                ][orientationIndex]
                XCTAssertTrue(app.otherElements["shotguide.camera.controls"].waitForExistence(timeout: 10))
            }
            if (iteration + 1).isMultiple(of: 25) {
                applyWorstCaseLUT(useIdentity: ((iteration + 1) / 25).isMultiple(of: 2))
            }
            if (iteration + 1).isMultiple(of: 50) {
                XCUIDevice.shared.press(.home)
                XCTAssertTrue(app.wait(for: .runningBackground, timeout: 10))
                app.activate()
                XCTAssertTrue(app.wait(for: .runningForeground, timeout: 20))
                XCTAssertTrue(app.otherElements["shotguide.camera.controls"].waitForExistence(timeout: 20))
                XCTAssertTrue(waitForCaptureState("idle", capture: videoCapture, timeout: 45))
            }
            if (iteration + 1).isMultiple(of: 10) {
                addWorstCaseHeartbeat(
                    phase: "camera",
                    iteration: iteration + 1,
                    value: flipCamera.value as? String ?? "unknown"
                )
            }
        }

        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(app.otherElements["shotguide.camera.controls"].waitForExistence(timeout: 10))
        assertShortRecording(modeName: "worst-case 이후 비디오", minimumWaveformCount: 1)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "ShotGuide worst-case final"
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    func testVideoModeShowsAudioWaveformStatus() throws {
        XCUIDevice.shared.orientation = .portrait
        app.launchArguments += ["-ShotGuideInitialMode", "video"]
        launchAndAssertSurface()

        XCTAssertTrue(
            app.otherElements["shotguide.audio.waveform"].waitForExistence(timeout: 5),
            "비디오 모드에서 오디오 웨이브폼 상태가 표시되지 않았습니다."
        )
        if !isSimulator {
            let liveWaveform = app.descendants(matching: .any)
                .matching(identifier: "shotguide.audio.waveform.live")
                .firstMatch
            XCTAssertTrue(
                liveWaveform.waitForExistence(timeout: 15),
                "실기기 마이크 PCM 입력이 웨이브폼에 도착하지 않았습니다."
            )
            XCTAssertTrue(
                (liveWaveform.value as? String)?.contains(" update ") == true,
                "실기기 웨이브폼 상태값이 유효하지 않습니다."
            )
        }
    }

    func testDualCaptureShowsThreeAudioInputLanes() throws {
        try XCTSkipIf(isSimulator, "멀티캠 마이크 route는 실기기에서만 검증합니다.")
        XCUIDevice.shared.orientation = .portrait
        app.launchArguments = ["-ShotGuideInitialMode", "dualCapture"]
        launchAndAssertSurface()

        let liveWaveforms = app.descendants(matching: .any)
            .matching(identifier: "shotguide.audio.waveform.live")
        XCTAssertTrue(
            waitForElementCount(liveWaveforms, minimum: 3, timeout: 20),
            "전면·후면·미사용 마이크 3개 waveform lane이 모두 표시되지 않았습니다."
        )
        let labels = liveWaveforms.allElementsBoundByIndex.map(\.label)
        XCTAssertTrue(labels.contains { $0.contains("전면 마이크") })
        XCTAssertTrue(labels.contains { $0.contains("후면 마이크") })
        XCTAssertTrue(labels.contains { $0.contains("미사용 마이크") })

        let frontWaveform = app.descendants(matching: .any)
            .matching(identifier: "shotguide.audio.waveform.front")
            .firstMatch
        let backWaveform = app.descendants(matching: .any)
            .matching(identifier: "shotguide.audio.waveform.back")
            .firstMatch
        let unusedWaveform = app.descendants(matching: .any)
            .matching(identifier: "shotguide.audio.waveform.unused")
            .firstMatch
        XCTAssertTrue(frontWaveform.waitForExistence(timeout: 5))
        XCTAssertTrue(backWaveform.waitForExistence(timeout: 5))
        XCTAssertTrue(unusedWaveform.waitForExistence(timeout: 5))

        let frontPreview = app.otherElements
            .matching(NSPredicate(format: "label == %@", "전면 카메라 미리보기"))
            .firstMatch
        let backPreview = app.otherElements
            .matching(NSPredicate(format: "label == %@", "후면 카메라 미리보기"))
            .firstMatch
        XCTAssertTrue(frontPreview.waitForExistence(timeout: 5))
        XCTAssertTrue(backPreview.waitForExistence(timeout: 5))
        XCTAssertTrue(frontPreview.frame.contains(frontWaveform.frame.center))
        XCTAssertTrue(backPreview.frame.contains(backWaveform.frame.center))

        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "ShotGuide dual audio waveform pane placement"
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    func testDualFormatSummaryUsesPerCameraValues() throws {
        try XCTSkipIf(isSimulator, "듀얼 카메라 포맷 표시는 실기기에서 검증합니다.")
        XCUIDevice.shared.orientation = .portrait
        app.launchArguments = [
            "-ShotGuideInitialMode",
            "dualCapture",
            "-ShotGuideControlsExpanded"
        ]
        launchAndAssertSurface()

        let summary = app.buttons["camera.dual.video.format.summary"]
        XCTAssertTrue(summary.waitForExistence(timeout: 20))
        let summaryLabel = summary.label.lowercased()
        XCTAssertTrue(summaryLabel.contains("전면") || summaryLabel.contains("front"))
        XCTAssertTrue(summaryLabel.contains("후면") || summaryLabel.contains("back"))

        summary.tap()
        let frontMenu = app.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS[c] %@", "front")
        ).firstMatch
        let localizedFrontMenu = app.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS[c] %@", "전면")
        ).firstMatch
        let backMenu = app.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS[c] %@", "back")
        ).firstMatch
        let localizedBackMenu = app.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS[c] %@", "후면")
        ).firstMatch
        XCTAssertTrue(
            frontMenu.waitForExistence(timeout: 5) || localizedFrontMenu.waitForExistence(timeout: 5),
            "전면 side별 포맷 메뉴가 노출되지 않았습니다."
        )
        XCTAssertTrue(
            backMenu.waitForExistence(timeout: 5) || localizedBackMenu.waitForExistence(timeout: 5),
            "후면 side별 포맷 메뉴가 노출되지 않았습니다."
        )
    }

    func testDualRecordingKeepsWaveformsLiveThroughFileFinalization() throws {
        try XCTSkipIf(isSimulator, "멀티캠 녹화 파일은 실기기에서만 검증합니다.")
        XCUIDevice.shared.orientation = .portrait
        app.launchArguments = [
            "-ShotGuideInitialMode",
            "dualCapture",
            "-ShotGuideUITestSkipPhotoSave"
        ]
        launchAndAssertSurface()
        assertShortRecording(modeName: "듀얼", minimumWaveformCount: 3)
    }

    func testVideoRecordingKeepsWaveformLiveThroughFileFinalization() throws {
        try XCTSkipIf(isSimulator, "실제 비디오 오디오 녹화는 실기기에서만 검증합니다.")
        XCUIDevice.shared.orientation = .portrait
        app.launchArguments = [
            "-ShotGuideInitialMode",
            "video",
            "-ShotGuideUITestSkipPhotoSave"
        ]
        launchAndAssertSurface()
        assertShortRecording(modeName: "비디오", minimumWaveformCount: 1)
    }

    func testVideoRecordingRecoversAfterBackgroundInterruption() throws {
        try XCTSkipIf(isSimulator, "실제 카메라 lifecycle 복구는 실기기에서만 검증합니다.")
        XCUIDevice.shared.orientation = .portrait
        app.launchArguments = [
            "-ShotGuideInitialMode",
            "video",
            "-ShotGuideUITestSkipPhotoSave"
        ]
        launchAndAssertSurface()
        let capture = app.buttons["shotguide.capture"]
        XCTAssertTrue(capture.waitForExistence(timeout: 15))
        capture.tap()
        XCTAssertTrue(waitForCaptureState("recording", capture: capture, timeout: 15))
        RunLoop.current.run(until: Date().addingTimeInterval(2))

        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 10))
        app.activate()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
        XCTAssertTrue(app.otherElements["shotguide.camera.controls"].waitForExistence(timeout: 15))
        XCTAssertTrue(
            waitForCaptureState("idle", capture: capture, timeout: 60),
            "백그라운드 종료 처리 뒤 카메라가 idle 상태로 복구되지 않았습니다."
        )

        assertShortRecording(modeName: "백그라운드 복구 비디오", minimumWaveformCount: 1)
    }

    func testDualAspectRecordingKeepsSharedWaveformLiveThroughFileFinalization() throws {
        try XCTSkipIf(isSimulator, "세로·가로 오디오 녹화는 실기기에서만 검증합니다.")
        XCUIDevice.shared.orientation = .portrait
        app.launchArguments = [
            "-ShotGuideInitialMode",
            "dualAspect",
            "-ShotGuideUITestSkipPhotoSave"
        ]
        launchAndAssertSurface()
        assertShortRecording(modeName: "세로·가로", minimumWaveformCount: 2)
    }

    func testDualAspectShowsSharedAudioInputLane() throws {
        try XCTSkipIf(isSimulator, "세로·가로 마이크 route는 실기기에서만 검증합니다.")
        XCUIDevice.shared.orientation = .portrait
        app.launchArguments = ["-ShotGuideInitialMode", "dualAspect"]
        launchAndAssertSurface()

        let liveWaveforms = app.descendants(matching: .any)
            .matching(identifier: "shotguide.audio.waveform.live")
        XCTAssertTrue(
            waitForElementCount(liveWaveforms, minimum: 1, timeout: 20),
            "세로·가로 모드의 공유 마이크 waveform이 표시되지 않았습니다."
        )
        XCTAssertTrue(
            liveWaveforms.allElementsBoundByIndex.map(\.label)
                .contains { $0.contains("공유 마이크") || $0.contains("마이크 입력") }
        )
        let verticalWaveform = app.descendants(matching: .any)
            .matching(identifier: "shotguide.audio.waveform.vertical")
            .firstMatch
        let horizontalWaveform = app.descendants(matching: .any)
            .matching(identifier: "shotguide.audio.waveform.horizontal")
            .firstMatch
        XCTAssertTrue(verticalWaveform.waitForExistence(timeout: 5))
        XCTAssertTrue(horizontalWaveform.waitForExistence(timeout: 5))
        XCTAssertNotEqual(verticalWaveform.frame.center, horizontalWaveform.frame.center)

        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "ShotGuide dual aspect shared audio waveform placement"
        screenshot.lifetime = .keepAlways
        add(screenshot)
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
            "-ShotGuideSelectAllMultiPhotoRoles",
            "-ShotGuideUITestMultiPhotoReliability"
        ]
        launchAndAssertSurface()
        try skipUnsupportedMultiPhotoIfNeeded()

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

    func testMultiPhotoTileSelectionTogglesOnRealDevice() throws {
        try XCTSkipIf(isSimulator, "실제 멀티센서 타일 선택은 실기기에서만 검증합니다.")
        XCUIDevice.shared.orientation = .portrait
        app = XCUIApplication()
        app.launchArguments = [
            "-ShotGuideInitialMode",
            "multiPhoto",
            "-ShotGuideSelectAllMultiPhotoRoles",
            "-ShotGuideUITestSkipPhotoSave",
            "-ShotGuideUITestMultiPhotoReliability"
        ]
        launchAndAssertSurface()
        try skipUnsupportedMultiPhotoIfNeeded()

        let tile = app.descendants(matching: .any)
            .matching(identifier: "shotguide.multi-photo.tile.backWide")
            .firstMatch
        XCTAssertTrue(tile.waitForExistence(timeout: 15))
        let initiallySelected = tile.value as? String ?? ""
        XCTAssertTrue(initiallySelected.contains("선택됨"), "광각 타일의 기본 선택 상태가 아닙니다.")

        let selection = app.buttons["shotguide.multi-photo.selection.backWide"]
        XCTAssertTrue(selection.waitForExistence(timeout: 5))

        selection.tap()
        let deselected = waitForValueChange(in: tile, from: initiallySelected, timeout: 5)
        XCTAssertNotNil(deselected, "광각 타일 선택 해제가 반영되지 않았습니다.")
        XCTAssertTrue((tile.value as? String)?.contains("선택 안 됨") == true)

        let deselectedValue = tile.value as? String ?? ""
        selection.tap()
        XCTAssertNotNil(
            waitForValueChange(in: tile, from: deselectedValue, timeout: 5),
            "광각 타일 재선택이 반영되지 않았습니다."
        )
        XCTAssertTrue((tile.value as? String)?.contains("선택됨") == true)

        let selectedValue = tile.value as? String ?? ""
        tile.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertNotNil(
            waitForValueChange(in: tile, from: selectedValue, timeout: 5),
            "영상 탭이 광각 role focus 상태를 갱신하지 않았습니다."
        )
        XCTAssertTrue((tile.value as? String)?.contains("focus=") == true)

        tile.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.6)
        let lockDeadline = Date().addingTimeInterval(5)
        while Date() < lockDeadline,
              (tile.value as? String)?.contains("focus=locked") != true {
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        XCTAssertTrue(
            (tile.value as? String)?.contains("focus=locked") == true,
            "길게 누르기가 광각 role의 실제 AE/AF LOCK 상태로 수렴하지 않았습니다."
        )
    }

    func testMultiPhotoRollingPreviewKeepsFourTileIdentitiesOnRealDevice() throws {
        try XCTSkipIf(isSimulator, "실제 멀티센서 롤링 미리보기는 실기기에서만 검증합니다.")
        XCUIDevice.shared.orientation = .portrait
        app = XCUIApplication()
        app.launchArguments = [
            "-ShotGuideInitialMode",
            "multiPhoto",
            "-ShotGuideSelectAllMultiPhotoRoles",
            "-ShotGuideUITestSkipPhotoSave",
            "-ShotGuideUITestMultiPhotoReliability"
        ]
        launchAndAssertSurface()
        try skipUnsupportedMultiPhotoIfNeeded()

        let preview = app.descendants(matching: .any)
            .matching(identifier: "shotguide.multi-photo.preview")
            .firstMatch
        XCTAssertTrue(preview.waitForExistence(timeout: 15))
        try XCTSkipIf(
            (preview.value as? String)?.hasPrefix("rollingOverlap;") != true,
            "이 기기의 capability가 rolling-overlap preview를 선택하지 않았습니다."
        )

        let roles = ["backUltraWide", "backWide", "backTelephoto", "front"]
        let tiles = roles.map { role in
            app.descendants(matching: .any)
                .matching(identifier: "shotguide.multi-photo.tile.\(role)")
                .firstMatch
        }
        for tile in tiles {
            XCTAssertTrue(tile.waitForExistence(timeout: 5))
            XCTAssertFalse(tile.frame.isEmpty)
        }

        let deadline = Date().addingTimeInterval(8)
        var sawThreeLiveTiles = false
        var sawRefreshingTile = false
        repeat {
            let values = tiles.map { $0.value as? String ?? "" }
            let liveCount = values.filter {
                $0.contains("실시간 미리보기") || $0.contains("Live preview")
            }.count
            sawThreeLiveTiles = sawThreeLiveTiles || liveCount >= 3
            sawRefreshingTile = sawRefreshingTile || values.contains {
                $0.contains("갱신 중") || $0.contains("Refreshing now")
            }
            if sawThreeLiveTiles && sawRefreshingTile { break }
            RunLoop.current.run(until: Date().addingTimeInterval(0.15))
        } while Date() < deadline

        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "MultiPhoto rolling preview"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        XCTAssertTrue(sawThreeLiveTiles, "동시에 세 타일이 live인 안정 window를 관찰하지 못했습니다.")
        XCTAssertTrue(sawRefreshingTile, "교체 타일의 갱신 중 상태를 관찰하지 못했습니다.")
        XCTAssertTrue(tiles.allSatisfy(\.exists), "롤링 중 고정된 네 타일 identity가 사라졌습니다.")
    }

    func testMultiPhotoRollingReliabilityWhenExplicitlyRequested() throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["SHOTGUIDE_RUN_MULTI_PHOTO_ROLLING"] == "1",
            "SHOTGUIDE_RUN_MULTI_PHOTO_ROLLING=1인 실기기 실행에서만 수행합니다."
        )
        try XCTSkipIf(isSimulator, "센서 롤링 합격 판정은 실기기에서만 수행합니다.")
        XCUIDevice.shared.orientation = .portrait
        app = XCUIApplication()
        app.launchArguments = [
            "-ShotGuideInitialMode",
            "multiPhoto",
            "-ShotGuideSelectAllMultiPhotoRoles",
            "-ShotGuideUITestSkipPhotoSave",
            "-ShotGuideUITestMultiPhotoReliability"
        ]
        launchAndAssertSurface()
        try skipUnsupportedMultiPhotoIfNeeded()

        let preview = app.descendants(matching: .any)
            .matching(identifier: "shotguide.multi-photo.preview")
            .firstMatch
        let transitionReadback = app.descendants(matching: .any)
            .matching(identifier: "shotguide.multi-photo.transitionReadback")
            .firstMatch
        XCTAssertTrue(preview.waitForExistence(timeout: 15))
        XCTAssertTrue(transitionReadback.waitForExistence(timeout: 5))
        try XCTSkipIf(
            (preview.value as? String)?.hasPrefix("rollingOverlap;") != true,
            "이 기기의 capability가 rolling-overlap preview를 선택하지 않았습니다."
        )
        let tiles = ["backUltraWide", "backWide", "backTelephoto", "front"].map { role in
            app.descendants(matching: .any)
                .matching(identifier: "shotguide.multi-photo.tile.\(role)")
                .firstMatch
        }
        for tile in tiles { XCTAssertTrue(tile.waitForExistence(timeout: 5)) }

        let target = multiPhotoRollingIterationCount
        let deadline = Date().addingTimeInterval(max(30, Double(target) * 1.5))
        var stableWindow: String?
        var phaseAdvanceCount = 0
        let canonicalWindows = [
            "backUltraWide,backWide,backTelephoto",
            "backWide,backTelephoto,front",
            "backTelephoto,front,backUltraWide",
            "front,backUltraWide,backWide"
        ]
        let surfacesDeadline = Date().addingTimeInterval(20)
        while Date() < surfacesDeadline,
              multiPhotoCSVField("surfaces", in: preview.value as? String ?? "").count < 4 {
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        XCTAssertEqual(
            Set(multiPhotoCSVField("surfaces", in: preview.value as? String ?? "")),
            Set(["backUltraWide", "backWide", "backTelephoto", "front"]),
            "네 role의 persistent surface가 준비되지 않았습니다."
        )
        while phaseAdvanceCount < target, Date() < deadline {
            guard let value = preview.value as? String else {
                XCTFail("rolling preview accessibility readback이 사라졌습니다.")
                return
            }
            XCTAssertTrue(value.hasPrefix("rollingOverlap;"), "rolling preview가 폴백됐습니다: \(value)")
            XCTAssertTrue(tiles.allSatisfy { $0.exists && !$0.frame.isEmpty })
            XCTAssertEqual(
                Set(multiPhotoCSVField("surfaces", in: value)),
                Set(["backUltraWide", "backWide", "backTelephoto", "front"]),
                "rolling 중 persistent surface가 사라졌습니다: \(value)"
            )
            for field in ["regress", "oldgen", "empty", "black", "renderFailures"] {
                XCTAssertEqual(multiPhotoIntegerField(field, in: value), 0, "\(field) 오류가 발생했습니다: \(value)")
            }
            if let live = multiPhotoField("live", in: value),
               live.split(separator: ",").count == 3,
               live != stableWindow {
                if let previous = stableWindow,
                   let previousIndex = canonicalWindows.firstIndex(of: previous) {
                    XCTAssertEqual(
                        live,
                        canonicalWindows[(previousIndex + 1) % canonicalWindows.count],
                        "rolling window 순서가 ABC→BCD→CDA→DAB 계약과 다릅니다."
                    )
                    let transitionValue = waitForMultiPhotoTransitionReadback(
                        in: transitionReadback,
                        roles: live,
                        timeout: 3
                    )
                    XCTAssertNotNil(
                        transitionValue,
                        "\(live) 전환의 PTS continuity readback이 없습니다."
                    )
                    if let transitionValue {
                        XCTAssertEqual(
                            multiPhotoField(
                                "preserved_pts_within_two_frames",
                                in: transitionValue
                            ),
                            "true",
                            "보존 role의 PTS gap이 2 frame을 넘었습니다: \(transitionValue)"
                        )
                        let gaps = multiPhotoNamedDoubleValues(
                            "preserved_pts_gap_frames",
                            in: transitionValue
                        )
                        XCTAssertEqual(gaps.count, 2, "보존 role 2개의 PTS gap이 기록되지 않았습니다.")
                        XCTAssertTrue(
                            gaps.values.allSatisfy { $0 <= 2 },
                            "보존 role의 PTS gap이 2 frame을 넘었습니다: \(transitionValue)"
                        )
                    }
                    phaseAdvanceCount += 1
                } else {
                    XCTAssertTrue(canonicalWindows.contains(live), "알 수 없는 rolling window입니다: \(live)")
                }
                stableWindow = live
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }

        let finalValue = preview.value as? String ?? ""
        let attachment = XCTAttachment(
            string: "phase_advances=\(phaseAdvanceCount) target=\(target) \(finalValue)"
        )
        attachment.name = "MultiPhoto rolling reliability readback"
        attachment.lifetime = .keepAlways
        add(attachment)
        XCTAssertEqual(phaseAdvanceCount, target, "요청한 rolling 횟수를 완료하지 못했습니다.")
        XCTAssertGreaterThan(multiPhotoIntegerField("swaps", in: finalValue) ?? 0, 0)
    }

    func testMultiPhotoFocusMatrixWhenExplicitlyRequested() throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["SHOTGUIDE_RUN_MULTI_PHOTO_FOCUS"] == "1",
            "SHOTGUIDE_RUN_MULTI_PHOTO_FOCUS=1인 실기기 실행에서만 수행합니다."
        )
        try XCTSkipIf(isSimulator, "실제 AF/AE 합격 판정은 실기기에서만 수행합니다.")
        XCUIDevice.shared.orientation = .portrait
        app = XCUIApplication()
        app.launchArguments = [
            "-ShotGuideInitialMode",
            "multiPhoto",
            "-ShotGuideSelectAllMultiPhotoRoles",
            "-ShotGuideUITestSkipPhotoSave",
            "-ShotGuideUITestMultiPhotoReliability"
        ]
        launchAndAssertSurface()
        try skipUnsupportedMultiPhotoIfNeeded()

        let roles = ["backUltraWide", "backWide", "backTelephoto", "front"]
        let iterationCount = multiPhotoFocusIterationCount
        for role in roles {
            var observedDisplayPoints = Set<String>()
            for index in 0..<iterationCount {
                let orientation: UIDeviceOrientation = index < iterationCount / 2
                    ? .portrait
                    : .landscapeRight
                if XCUIDevice.shared.orientation != orientation {
                    XCUIDevice.shared.orientation = orientation
                    RunLoop.current.run(until: Date().addingTimeInterval(1))
                }
                let tile = app.descendants(matching: .any)
                    .matching(identifier: "shotguide.multi-photo.tile.\(role)")
                    .firstMatch
                XCTAssertTrue(tile.waitForExistence(timeout: 5))
                let previous = tile.value as? String ?? ""
                let x = 0.22 + Double(index % 10) * 0.055
                let y = 0.25 + Double((index / 10) % 5) * 0.10
                tile.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y)).tap()
                guard let readback = waitForMultiPhotoFocusReadback(
                    in: tile,
                    previousValue: previous,
                    timeout: 8
                ),
                let displayPoint = multiPhotoPointField("displayPoint", in: readback),
                let devicePoint = multiPhotoPointField("devicePoint", in: readback),
                let rotation = multiPhotoDoubleField("rotation", in: readback) else {
                    XCTFail("\(role) focus 좌표 readback 실패: \(tile.value as? String ?? "none")")
                    continue
                }
                observedDisplayPoints.insert(String(format: "%.4f:%.4f", displayPoint.x, displayPoint.y))
                let expected = expectedMultiPhotoDevicePoint(
                    displayPoint,
                    rotationDegrees: rotation,
                    mirrored: role == "front"
                )
                XCTAssertEqual(devicePoint.x, expected.x, accuracy: 0.001)
                XCTAssertEqual(devicePoint.y, expected.y, accuracy: 0.001)
                XCTAssertTrue(readback.contains("focus="))
            }
            XCTAssertEqual(
                observedDisplayPoints.count,
                iterationCount,
                "\(role) focus 좌표가 요청 횟수만큼 구분되지 않았습니다."
            )

            let tile = app.descendants(matching: .any)
                .matching(identifier: "shotguide.multi-photo.tile.\(role)")
                .firstMatch
            tile.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                .press(forDuration: 0.6)
            XCTAssertTrue(
                waitForMultiPhotoValue(in: tile, containing: "focus=locked", timeout: 10),
                "\(role) AE/AF LOCK이 수렴하지 않았습니다."
            )
            for otherRole in roles where otherRole != role {
                let other = app.descendants(matching: .any)
                    .matching(identifier: "shotguide.multi-photo.tile.\(otherRole)")
                    .firstMatch
                XCTAssertFalse(
                    (other.value as? String)?.contains("hardwareLock=true") == true,
                    "\(role) LOCK 중 \(otherRole)도 hardware lock으로 표시됐습니다."
                )
            }
            tile.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                .press(forDuration: 0.6)
            XCTAssertTrue(
                waitForMultiPhotoValue(in: tile, containing: "hardwareLock=false", timeout: 10),
                "\(role) AE/AF LOCK 해제가 반영되지 않았습니다."
            )
        }
    }

    func testMultiPhotoCaptureSelectionMatrixWhenExplicitlyRequested() throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["SHOTGUIDE_RUN_MULTI_PHOTO_CAPTURE_MATRIX"] == "1",
            "SHOTGUIDE_RUN_MULTI_PHOTO_CAPTURE_MATRIX=1인 실기기 실행에서만 수행합니다."
        )
        try XCTSkipIf(isSimulator, "실제 sensor capture/save 판정은 실기기에서만 수행합니다.")
        let savesToPhotos = ProcessInfo.processInfo.environment[
            "SHOTGUIDE_MULTI_PHOTO_SAVE_TO_PHOTOS"
        ] == "1"
        XCUIDevice.shared.orientation = .portrait
        app = XCUIApplication()
        app.launchArguments = [
            "-ShotGuideInitialMode",
            "multiPhoto",
            "-ShotGuideSelectAllMultiPhotoRoles",
            "-ShotGuideUITestMultiPhotoReliability"
        ]
        if !savesToPhotos { app.launchArguments.append("-ShotGuideUITestSkipPhotoSave") }
        launchAndAssertSurface()
        try skipUnsupportedMultiPhotoIfNeeded()

        let roleNames = ["backUltraWide", "backWide", "backTelephoto", "front"]
        let capture = app.buttons["shotguide.capture"]
        let readback = app.descendants(matching: .any)
            .matching(identifier: "shotguide.multi-photo.captureReadback")
            .firstMatch
        XCTAssertTrue(capture.waitForExistence(timeout: 15))
        XCTAssertTrue(readback.waitForExistence(timeout: 5))

        for mask in 1..<(1 << roleNames.count) {
            let expected = Set(roleNames.enumerated().compactMap { index, role in
                mask & (1 << index) == 0 ? nil : role
            })
            for role in roleNames {
                let tile = app.descendants(matching: .any)
                    .matching(identifier: "shotguide.multi-photo.tile.\(role)")
                    .firstMatch
                let shouldSelect = expected.contains(role)
                let isSelected = (tile.value as? String)?.contains("선택됨") == true
                if isSelected != shouldSelect {
                    let selection = app.buttons["shotguide.multi-photo.selection.\(role)"]
                    XCTAssertTrue(selection.waitForExistence(timeout: 5))
                    selection.tap()
                    XCTAssertTrue(
                        waitForMultiPhotoValue(
                            in: tile,
                            containing: shouldSelect ? "선택됨" : "선택 안 됨",
                            timeout: 5
                        )
                    )
                }
            }

            let previousReadback = readback.value as? String ?? ""
            capture.tap()
            XCTAssertTrue(waitForCaptureState("busy", capture: capture, timeout: 5))
            XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 60))
            guard let value = waitForMultiPhotoCaptureReadback(
                in: readback,
                previousValue: previousReadback,
                timeout: 10
            ) else {
                XCTFail("mask \(mask) capture readback이 완료되지 않았습니다.")
                continue
            }
            let selected = Set(multiPhotoCSVField("selected", in: value))
            let staged = Set(multiPhotoCSVField("staged", in: value))
            let saved = Set(multiPhotoCSVField("saved", in: value))
            XCTAssertEqual(selected, expected, "mask \(mask) 선택 role readback 불일치")
            XCTAssertEqual(staged, expected, "mask \(mask) staging에 선택 외 role이 포함됐습니다.")
            XCTAssertEqual(saved, expected, "mask \(mask) 이외 role이 촬영됐습니다.")
            XCTAssertEqual(multiPhotoIntegerField("savedCount", in: value), expected.count)
            XCTAssertEqual(multiPhotoIntegerField("failures", in: value), 0)
            XCTAssertEqual(
                multiPhotoIntegerField("photos", in: value),
                savesToPhotos ? expected.count : 0
            )
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 5))
        }
    }

    func testMultiPhotoSoakOneMinuteWhenExplicitlyRequested() throws {
        try runMultiPhotoSoakWhenExplicitlyRequested(duration: 60)
    }

    func testMultiPhotoSoakFiveMinutesWhenExplicitlyRequested() throws {
        try runMultiPhotoSoakWhenExplicitlyRequested(duration: 300)
    }

    func testMultiPhotoSoakTwentyMinutesWhenExplicitlyRequested() throws {
        try runMultiPhotoSoakWhenExplicitlyRequested(duration: 1_200)
    }

    private func runMultiPhotoSoakWhenExplicitlyRequested(
        duration: TimeInterval
    ) throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["SHOTGUIDE_RUN_MULTI_PHOTO_SOAK"] == "1",
            "SHOTGUIDE_RUN_MULTI_PHOTO_SOAK=1인 실기기 실행에서만 수행합니다."
        )
        try XCTSkipIf(isSimulator, "MultiPhoto soak 합격 판정은 실기기에서만 수행합니다.")
        XCUIDevice.shared.orientation = .portrait
        app = XCUIApplication()
        app.launchArguments = [
            "-ShotGuideInitialMode",
            "multiPhoto",
            "-ShotGuideSelectAllMultiPhotoRoles",
            "-ShotGuideUITestSkipPhotoSave",
            "-ShotGuideUITestMultiPhotoReliability"
        ]
        launchAndAssertSurface()
        try skipUnsupportedMultiPhotoIfNeeded()

        let preview = app.descendants(matching: .any)
            .matching(identifier: "shotguide.multi-photo.preview")
            .firstMatch
        let capture = app.buttons["shotguide.capture"]
        let roleNames = ["backUltraWide", "backWide", "backTelephoto", "front"]
        XCTAssertTrue(preview.waitForExistence(timeout: 15))
        XCTAssertTrue(capture.waitForExistence(timeout: 15))
        let startedAt = Date()
        var nextCaptureAt = startedAt.addingTimeInterval(min(30, duration / 2))
        var nextRotationAt = startedAt.addingTimeInterval(30)
        var didBackgroundRoundTrip = false

        while Date().timeIntervalSince(startedAt) < duration {
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 5))
            XCTAssertTrue(preview.exists)
            for role in roleNames {
                let tile = app.descendants(matching: .any)
                    .matching(identifier: "shotguide.multi-photo.tile.\(role)")
                    .firstMatch
                XCTAssertTrue(tile.exists && !tile.frame.isEmpty, "soak 중 \(role) 타일이 사라졌습니다.")
            }
            if let value = preview.value as? String {
                for field in ["regress", "oldgen", "empty", "black", "renderFailures"] {
                    XCTAssertEqual(
                        multiPhotoIntegerField(field, in: value),
                        0,
                        "soak 중 \(field) 오류가 발생했습니다: \(value)"
                    )
                }
            }

            let now = Date()
            if now >= nextCaptureAt, capture.isEnabled {
                capture.tap()
                if capture.isEnabled { capture.tap() }
                XCTAssertTrue(waitForCaptureState("busy", capture: capture, timeout: 5))
                XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 60))
                nextCaptureAt = Date().addingTimeInterval(60)
            }
            if now >= nextRotationAt {
                XCUIDevice.shared.orientation = XCUIDevice.shared.orientation == .portrait
                    ? .landscapeRight
                    : .portrait
                nextRotationAt = Date().addingTimeInterval(30)
            }
            if !didBackgroundRoundTrip,
               now.timeIntervalSince(startedAt) >= duration / 3 {
                XCUIDevice.shared.press(.home)
                RunLoop.current.run(until: Date().addingTimeInterval(2))
                app.activate()
                XCTAssertTrue(preview.waitForExistence(timeout: 20))
                didBackgroundRoundTrip = true
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }

        let finalValue = preview.value as? String ?? ""
        let attachment = XCTAttachment(
            string: String(
                format: "soak_duration_seconds=%.1f app=foreground %@",
                Date().timeIntervalSince(startedAt),
                finalValue
            )
        )
        attachment.name = "MultiPhoto soak result"
        attachment.lifetime = .keepAlways
        add(attachment)
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 5))
        XCTAssertTrue(preview.exists)
    }

    func testDualRecordingSoakWhenExplicitlyRequested() throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.arguments.contains("-ShotGuideUITestSoak"),
            "실기기 soak은 -ShotGuideUITestSoak 인자를 명시한 실행에서만 수행합니다."
        )
        try XCTSkipUnless(
            !isSimulator,
            "실제 sensor pass는 Simulator에서 완료 처리하지 않습니다."
        )

        let requestedDuration = soakDurationSeconds
        let requestedProfile = soakProfileName
        guard ["fhd30", "fhd60", "4k30"].contains(requestedProfile) else {
            XCTFail("지원하지 않는 soak 프로필입니다: \(requestedProfile)")
            return
        }
        app = XCUIApplication()
        app.launchArguments = [
            "-ShotGuideControlsExpanded",
            "-ShotGuideInitialMode",
            "dualCapture",
            "-ShotGuideUITestSoak",
            "-ShotGuideUITestSoakDuration",
            String(Int(requestedDuration)),
            "-ShotGuideUITestSoakProfile",
            requestedProfile,
            "-ShotGuideUITestPurgeCaptureStaging",
            "-ShotGuideUITestSkipPhotoSave"
        ]
        launchAndAssertSurface()

        let appliedProfile = app.descendants(matching: .any)
            .matching(identifier: "shotguide.soak.appliedProfile")
            .firstMatch
        XCTAssertTrue(appliedProfile.waitForExistence(timeout: 20))
        XCTAssertTrue(
            waitForAccessibilityValue(
                expectedSoakProfileValue(requestedProfile),
                in: appliedProfile,
                timeout: 20
            ),
            "요청한 \(requestedProfile) 프로필이 실제 전·후면 graph에 적용되지 않았습니다."
        )

        let waveformHealth = app.descendants(matching: .any)
            .matching(identifier: "shotguide.soak.waveform")
            .firstMatch
        XCTAssertTrue(waveformHealth.waitForExistence(timeout: 20))
        XCTAssertTrue(
            waitForWaveformRoles(in: waveformHealth, expected: ["front", "back", "unused"], timeout: 20),
            "듀얼 카메라 graph와 세 오디오 waveform route가 준비되지 않았습니다."
        )
        var lastWaveformSequences = waveformSequences(in: waveformHealth)
        XCTAssertGreaterThanOrEqual(lastWaveformSequences.count, 3)

        let capture = app.buttons["shotguide.capture"]
        XCTAssertTrue(capture.waitForExistence(timeout: 10))

        capture.tap()
        XCTAssertTrue(
            waitForCaptureState("recording", capture: capture, timeout: 15),
            "듀얼 녹화가 실제 recording 상태에 진입하지 않았습니다."
        )
        addTeardownBlock { [weak self] in
            guard let self,
                  self.app.wait(for: .runningForeground, timeout: 2),
                  capture.exists,
                  capture.value as? String == "recording" else { return }
            capture.tap()
            _ = self.waitForCaptureState("idle", capture: capture, timeout: 180)
        }
        let startedAt = Date()
        let deadline = startedAt.addingTimeInterval(requestedDuration)
        var nextAttachmentAt = startedAt.addingTimeInterval(30)
        while Date() < deadline {
            let now = Date()
            RunLoop.current.run(until: min(deadline, now.addingTimeInterval(1)))
            if Date() >= deadline { break }
            guard app.wait(for: .runningForeground, timeout: 2) else {
                addSoakResultAttachment(
                    startedAt: startedAt,
                    result: "fail",
                    reason: "app_not_running"
                )
                XCTFail("요청 시간의 듀얼 녹화 중 앱이 foreground 상태를 잃었습니다.")
                return
            }
            guard capture.exists, capture.value as? String == "recording" else {
                addSoakResultAttachment(
                    startedAt: startedAt,
                    result: "fail",
                    reason: "recording_stopped_before_deadline"
                )
                XCTFail("요청 시간 완료 전에 듀얼 녹화 상태가 종료되었습니다.")
                return
            }
            if Date() >= nextAttachmentAt {
                let currentWaveformSequences = waveformSequences(in: waveformHealth)
                let stalledRoutes = lastWaveformSequences.compactMap { entry in
                    currentWaveformSequences[entry.key, default: 0] > entry.value
                        ? nil
                        : entry.key
                }
                guard currentWaveformSequences.count >= 3, stalledRoutes.isEmpty else {
                    addSoakResultAttachment(
                        startedAt: startedAt,
                        result: "fail",
                        reason: "waveform_routes_stalled_\(stalledRoutes.joined(separator: "-"))"
                    )
                    XCTFail("듀얼 녹화 중 waveform route 갱신이 멈췄습니다: \(stalledRoutes)")
                    return
                }
                lastWaveformSequences = currentWaveformSequences
                addSoakHeartbeatAttachment(startedAt: startedAt)
                nextAttachmentAt = Date().addingTimeInterval(30)
            }
        }
        XCTAssertTrue(capture.exists, "요청 시간 완료 후 촬영 버튼이 사라졌습니다.")
        capture.tap()
        XCTAssertTrue(
            waitForCaptureState("idle", capture: capture, timeout: 180),
            "듀얼 writer 종료 후 idle 상태로 복귀하지 않았습니다."
        )

        let finalResult = app.descendants(matching: .any)
            .matching(identifier: "shotguide.soak.finalResult")
            .firstMatch
        XCTAssertTrue(finalResult.waitForExistence(timeout: 10))
        XCTAssertTrue(
            waitForAccessibilityValue("pass", in: finalResult, timeout: 10),
            "실제 포맷·MOV/WAV sample·waveform·staging 검증이 통과하지 않았습니다: "
                + "\(finalResult.value as? String ?? "missing")"
        )

        addSoakResultAttachment(
            startedAt: startedAt,
            result: "pass",
            reason: "recording_media_waveform_and_cleanup_verified_\(Int(requestedDuration))_seconds"
        )

        let diagnostics = app.buttons["button.camera.export_diagnostics"]
        if diagnostics.waitForExistence(timeout: 5) { diagnostics.tap() }
    }

    private func launchAndAssertSurface() {
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
        XCTAssertTrue(app.otherElements["shotguide.camera.controls"].waitForExistence(timeout: 10))
    }

    private func skipUnsupportedMultiPhotoIfNeeded() throws {
        let readback = app.descendants(matching: .any)
            .matching(identifier: "shotguide.multi-photo.capabilityReadback")
            .firstMatch
        XCTAssertTrue(
            readback.waitForExistence(timeout: 10),
            "멀티사진 capability readback이 노출되지 않았습니다."
        )
        let deadline = Date().addingTimeInterval(20)
        var value = readback.value as? String ?? "state=checking"
        while value.hasPrefix("state=checking"), Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
            value = readback.value as? String ?? "state=checking"
        }
        try XCTSkipIf(
            value.hasPrefix("state=unsupported"),
            "이 기기는 요청한 4-role 멀티사진 graph를 지원하지 않습니다: \(value)"
        )
        XCTAssertTrue(
            value.hasPrefix("state=supported"),
            "멀티사진 capability 판정이 완료되지 않았습니다: \(value)"
        )
    }

    private func assertShortRecording(modeName: String, minimumWaveformCount: Int) {
        let capture = app.buttons["shotguide.capture"]
        XCTAssertTrue(capture.waitForExistence(timeout: 15))
        capture.tap()
        XCTAssertTrue(
            waitForCaptureState("recording", capture: capture, timeout: 15),
            "\(modeName) 녹화가 recording 상태에 진입하지 않았습니다."
        )
        let liveWaveforms = app.descendants(matching: .any)
            .matching(identifier: "shotguide.audio.waveform.live")
        XCTAssertTrue(
            waitForElementCount(liveWaveforms, minimum: minimumWaveformCount, timeout: 15),
            "\(modeName) 녹화 중 waveform이 유지되지 않았습니다."
        )
        let initialSequence = maximumWaveformSequence(in: liveWaveforms)
        RunLoop.current.run(until: Date().addingTimeInterval(8))
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 5))
        XCTAssertEqual(capture.value as? String, "recording")
        XCTAssertGreaterThan(
            maximumWaveformSequence(in: liveWaveforms),
            initialSequence,
            "\(modeName) 녹화 중 waveform sample 갱신이 멈췄습니다."
        )

        capture.tap()
        XCTAssertTrue(
            waitForCaptureState("idle", capture: capture, timeout: 60),
            "\(modeName) 파일 검증과 임시 파일 정리가 끝나지 않았습니다."
        )
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 5))
    }

    func testCameraFormatCapabilityInventoryWhenExplicitlyRequested() throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["SHOTGUIDE_RUN_CAMERA_CAPABILITY"] == "1",
            "실기기 capability probe는 전용 test plan에서만 수행합니다."
        )
        try XCTSkipIf(isSimulator, "실제 센서 format capability는 Simulator에서 판정하지 않습니다.")

        app = XCUIApplication()
        app.launchArguments = [
            "-ShotGuideControlsExpanded",
            "-ShotGuideInitialMode",
            "video",
            "-ShotGuideUITestCameraCapabilityProbe"
        ]
        launchAndAssertSurface()

        let readback = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.capabilityReadback")
            .firstMatch
        XCTAssertTrue(readback.waitForExistence(timeout: 20))
        let deadline = Date().addingTimeInterval(30)
        var value = readback.value as? String ?? "state=checking"
        while value.hasPrefix("state=checking"), Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
            value = readback.value as? String ?? "state=checking"
        }
        XCTAssertTrue(value.hasPrefix("state=ready;"), "카메라 capability readback이 준비되지 않았습니다: \(value)")
        XCTAssertTrue(value.contains("rearAll="))
        XCTAssertTrue(value.contains("rearMultiCam="))
        XCTAssertTrue(value.contains("dualBack="))
        XCTAssertTrue(value.contains("dualFront="))

        let rearAll = multiPhotoField("rearAll", in: value) ?? ""
        let rearMultiCam = multiPhotoField("rearMultiCam", in: value) ?? ""
        let result = [
            "single_rear_4k60=\(rearAll.split(separator: "|").contains("3840x2160@60"))",
            "multicam_rear_4k60=\(rearMultiCam.split(separator: "|").contains("3840x2160@60"))",
            value
        ].joined(separator: "\n")
        let attachment = XCTAttachment(string: result)
        attachment.name = "Camera format capability inventory"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testRuntimeResourceCapabilityReadbackWhenExplicitlyRequested() throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["SHOTGUIDE_RUN_RESOURCE_CAPABILITY"] == "1",
            "실기기 resource probe는 전용 test plan에서만 수행합니다."
        )
        try XCTSkipIf(isSimulator, "실행 기기 resource capability는 Simulator에서 판정하지 않습니다.")

        app = XCUIApplication()
        app.launchArguments = [
            "-ShotGuideControlsExpanded",
            "-ShotGuideInitialMode",
            "video",
            "-ShotGuideUITestResourceCapability"
        ]
        launchAndAssertSurface()

        let readback = app.descendants(matching: .any)
            .matching(identifier: "shotguide.resource.capabilityReadback")
            .firstMatch
        XCTAssertTrue(readback.waitForExistence(timeout: 20))
        let deadline = Date().addingTimeInterval(30)
        var value = readback.value as? String ?? "state=checking"
        while value == "state=unavailable", Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
            value = readback.value as? String ?? "state=checking"
        }
        XCTAssertTrue(value.contains("tier="), "resource allocation readback이 없습니다: \(value)")
        XCTAssertTrue(value.contains("bufferedFrames="))
        XCTAssertTrue(value.contains("cacheBytes="))
        XCTAssertTrue(value.contains("encoders="))
        XCTAssertTrue(value.contains("reason="))

        let attachment = XCTAttachment(string: value)
        attachment.name = "Runtime resource capability readback"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testSensorBootstrapAndBufferPoolReadbackWhenExplicitlyRequested() throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["SHOTGUIDE_RUN_SENSOR_BOOTSTRAP"] == "1",
            "실기기 sensor bootstrap은 전용 test plan에서만 수행합니다."
        )
        try XCTSkipIf(isSimulator, "실제 센서 bootstrap은 Simulator에서 판정하지 않습니다.")

        app = XCUIApplication()
        app.launchArguments = [
            "-ShotGuideControlsExpanded",
            "-ShotGuideInitialMode",
            "video",
            "-ShotGuideUITestSensorBootstrap"
        ]
        launchAndAssertSurface()

        let registry = app.descendants(matching: .any)
            .matching(identifier: "shotguide.sensor.registryReadback")
            .firstMatch
        let pool = app.descendants(matching: .any)
            .matching(identifier: "shotguide.sensor.bufferPoolReadback")
            .firstMatch
        XCTAssertTrue(registry.waitForExistence(timeout: 20))
        XCTAssertTrue(pool.waitForExistence(timeout: 20))

        let deadline = Date().addingTimeInterval(30)
        var registryValue = registry.value as? String ?? "state=uninitialized"
        var poolValue = pool.value as? String ?? "state=unprepared"
        while (registryValue == "state=uninitialized" || poolValue == "state=unprepared"),
              Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
            registryValue = registry.value as? String ?? "state=uninitialized"
            poolValue = pool.value as? String ?? "state=unprepared"
        }
        XCTAssertTrue(registryValue.contains("generation="), "sensor registry readback이 없습니다: \(registryValue)")
        XCTAssertTrue(registryValue.contains("physical="))
        XCTAssertTrue(poolValue.hasPrefix("state=ready;"), "sensor buffer pool readback이 없습니다: \(poolValue)")
        XCTAssertTrue(poolValue.contains("preallocated="))

        let attachment = XCTAttachment(string: [registryValue, poolValue].joined(separator: "\n"))
        attachment.name = "Sensor bootstrap and buffer pool readback"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private var isSimulator: Bool {
        let environment = ProcessInfo.processInfo.environment
        return environment["SIMULATOR_DEVICE_NAME"] != nil
            || environment["SIMULATOR_UDID"] != nil
            || environment["SIMULATOR_ROOT"] != nil
    }

    private var multiPhotoRollingIterationCount: Int {
        1_000
    }

    private var multiPhotoFocusIterationCount: Int {
        50
    }

    private func multiPhotoField(_ name: String, in value: String) -> String? {
        let prefix = name + "="
        return value.split(separator: ";", omittingEmptySubsequences: false)
            .map(String.init)
            .first { $0.hasPrefix(prefix) }
            .map { String($0.dropFirst(prefix.count)) }
    }

    private func multiPhotoIntegerField(_ name: String, in value: String) -> Int? {
        multiPhotoField(name, in: value).flatMap(Int.init)
    }

    private func multiPhotoDoubleField(_ name: String, in value: String) -> Double? {
        let marker = name + "="
        guard let range = value.range(of: marker) else { return nil }
        let suffix = value[range.upperBound...]
        let token = suffix.prefix { $0 != "," && $0 != ";" && !$0.isWhitespace }
        return Double(token)
    }

    private func multiPhotoNamedDoubleValues(
        _ name: String,
        in value: String
    ) -> [String: Double] {
        guard let field = multiPhotoField(name, in: value) else { return [:] }
        return field.split(separator: ",").reduce(into: [:]) { values, pair in
            let components = pair.split(separator: "=", maxSplits: 1).map(String.init)
            guard components.count == 2, let value = Double(components[1]) else { return }
            values[components[0]] = value
        }
    }

    private func multiPhotoPointField(_ name: String, in value: String) -> CGPoint? {
        let marker = name + "="
        guard let range = value.range(of: marker) else { return nil }
        let suffix = value[range.upperBound...]
        let token = suffix.prefix { $0 != "," && $0 != ";" && !$0.isWhitespace }
        let components = token.split(separator: ":").compactMap { Double($0) }
        guard components.count == 2 else { return nil }
        return CGPoint(x: components[0], y: components[1])
    }

    private func multiPhotoCSVField(_ name: String, in value: String) -> [String] {
        multiPhotoField(name, in: value)?.split(separator: ",").map(String.init) ?? []
    }

    private func expectedMultiPhotoDevicePoint(
        _ point: CGPoint,
        rotationDegrees: Double,
        mirrored: Bool
    ) -> CGPoint {
        let x = mirrored ? 1 - point.x : point.x
        let quarterTurns = ((Int((rotationDegrees / 90).rounded()) % 4) + 4) % 4
        switch quarterTurns {
        case 1: return CGPoint(x: point.y, y: 1 - x)
        case 2: return CGPoint(x: 1 - x, y: 1 - point.y)
        case 3: return CGPoint(x: 1 - point.y, y: x)
        default: return CGPoint(x: x, y: point.y)
        }
    }

    private func waitForMultiPhotoFocusReadback(
        in element: XCUIElement,
        previousValue: String,
        timeout: TimeInterval
    ) -> String? {
        let deadline = Date().addingTimeInterval(timeout)
        let terminalPhases = ["converged", "failed", "tooClose", "locked"]
        repeat {
            if let current = element.value as? String,
               current != previousValue,
               current.contains("displayPoint="),
               terminalPhases.contains(where: { current.contains("focus=\($0)") }) {
                return current
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        } while Date() < deadline
        return nil
    }

    private func waitForMultiPhotoValue(
        in element: XCUIElement,
        containing token: String,
        timeout: TimeInterval
    ) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if (element.value as? String)?.contains(token) == true { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        } while Date() < deadline
        return (element.value as? String)?.contains(token) == true
    }

    private func waitForMultiPhotoCaptureReadback(
        in element: XCUIElement,
        previousValue: String,
        timeout: TimeInterval
    ) -> String? {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if let current = element.value as? String,
               current != previousValue,
               current.hasPrefix("state=completed;") {
                return current
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        } while Date() < deadline
        return nil
    }

    private func waitForMultiPhotoTransitionReadback(
        in element: XCUIElement,
        roles: String,
        timeout: TimeInterval
    ) -> String? {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if let current = element.value as? String,
               current.hasPrefix("state=advanced"),
               multiPhotoField("roles", in: current) == roles {
                return current
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        } while Date() < deadline
        return nil
    }

    private var soakDurationSeconds: TimeInterval {
        let arguments = ProcessInfo.processInfo.arguments
        let argumentValue = arguments.firstIndex(of: "-ShotGuideUITestSoakDuration").flatMap {
            arguments.indices.contains($0 + 1) ? Int(arguments[$0 + 1]) : nil
        }
        let requested = argumentValue
            ?? ProcessInfo.processInfo.environment["SHOTGUIDE_SOAK_DURATION_SECONDS"]
                .flatMap(Int.init)
            ?? 10 * 60
        return TimeInterval(min(max(requested, 60), 120 * 60))
    }

    private var soakProfileName: String {
        let arguments = ProcessInfo.processInfo.arguments
        let argumentValue = arguments.firstIndex(of: "-ShotGuideUITestSoakProfile").flatMap {
            arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil
        }
        return argumentValue
            ?? ProcessInfo.processInfo.environment["SHOTGUIDE_SOAK_PROFILE"]
            ?? "fhd30"
    }

    private func expectedSoakProfileValue(_ profile: String) -> String {
        switch profile {
        case "fhd60": "front=1920x1080@60;back=1920x1080@60"
        case "4k30": "front=3840x2160@30;back=3840x2160@30"
        default: "front=1920x1080@30;back=1920x1080@30"
        }
    }

    private func waitForAccessibilityValue(
        _ expectedValue: String,
        in element: XCUIElement,
        timeout: TimeInterval
    ) -> Bool {
        let predicate = NSPredicate(format: "value == %@", expectedValue)
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: element)
        return XCTWaiter.wait(for: [expectation], timeout: timeout) == .completed
    }

    private var worstCaseIterationCount: Int {
        let arguments = ProcessInfo.processInfo.arguments
        let argumentValue = arguments.firstIndex(of: "-ShotGuideUITestWorstCaseIterations").flatMap {
            arguments.indices.contains($0 + 1) ? Int(arguments[$0 + 1]) : nil
        }
        let requested = argumentValue
            ?? ProcessInfo.processInfo.environment["SHOTGUIDE_WORST_CASE_ITERATIONS"].flatMap(Int.init)
            ?? 100
        return min(max(requested, 1), 500)
    }

    private func waitForValueChange(
        in element: XCUIElement,
        from previousValue: String,
        timeout: TimeInterval
    ) -> String? {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if let current = element.value as? String, current != previousValue { return current }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        } while Date() < deadline
        return nil
    }

    private func applyWorstCaseLUT(useIdentity: Bool) {
        let lutButton = app.buttons["shotguide.camera.lut"]
        XCTAssertTrue(lutButton.waitForExistence(timeout: 10))
        lutButton.tap()
        let options = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "shotguide.lut.option.")
        )
        XCTAssertTrue(waitForElementCount(options, minimum: 2, timeout: 15))
        options.element(boundBy: useIdentity ? 0 : 1).tap()
        let done = app.buttons["shotguide.lut.done"]
        XCTAssertTrue(done.waitForExistence(timeout: 10))
        done.tap()
        XCTAssertTrue(app.otherElements["shotguide.camera.controls"].waitForExistence(timeout: 15))
    }

    private func addWorstCaseHeartbeat(phase: String, iteration: Int, value: String) {
        let attachment = XCTAttachment(
            string: "worst_case phase=\(phase) iteration=\(iteration) value=\(value) app=foreground"
        )
        attachment.name = "ShotGuide worst-case \(phase) \(iteration)"
        attachment.lifetime = .keepAlways
        add(attachment)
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

    private func waitForElementCount(
        _ query: XCUIElementQuery,
        minimum: Int,
        timeout: TimeInterval
    ) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if query.count >= minimum { return true }
            Thread.sleep(forTimeInterval: 0.25)
        } while Date() < deadline
        return query.count >= minimum
    }

    private func maximumWaveformSequence(in query: XCUIElementQuery) -> UInt64 {
        query.allElementsBoundByIndex.compactMap { element in
            guard let value = element.value as? String,
                  let token = value.split(separator: " ").last else { return nil }
            return UInt64(token.filter(\.isNumber))
        }.max() ?? 0
    }

    private func waveformSequences(in element: XCUIElement) -> [String: UInt64] {
        var sequences: [String: UInt64] = [:]
        guard let value = element.value as? String else { return sequences }
        for entry in value.split(separator: ";") {
            let parts = entry.split(separator: "=", maxSplits: 1)
            guard parts.count == 2, let sequence = UInt64(parts[1]) else { continue }
            sequences[String(parts[0])] = sequence
        }
        return sequences
    }

    private func waitForWaveformRoles(
        in element: XCUIElement,
        expected: Set<String>,
        timeout: TimeInterval
    ) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if Set(waveformSequences(in: element).keys).isSuperset(of: expected) { return true }
            Thread.sleep(forTimeInterval: 0.25)
        } while Date() < deadline
        return Set(waveformSequences(in: element).keys).isSuperset(of: expected)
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

private extension CGRect {
    var center: CGPoint { CGPoint(x: midX, y: midY) }
}
