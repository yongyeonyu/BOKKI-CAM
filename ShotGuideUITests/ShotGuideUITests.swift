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

    func testMultiPhotoTileSelectionTogglesOnRealDevice() throws {
        try XCTSkipIf(isSimulator, "실제 멀티센서 타일 선택은 실기기에서만 검증합니다.")
        XCUIDevice.shared.orientation = .portrait
        app = XCUIApplication()
        app.launchArguments = [
            "-ShotGuideInitialMode",
            "multiPhoto",
            "-ShotGuideSelectAllMultiPhotoRoles",
            "-ShotGuideUITestSkipPhotoSave"
        ]
        launchAndAssertSurface()

        let tile = app.descendants(matching: .any)
            .matching(identifier: "shotguide.multi-photo.tile.backWide")
            .firstMatch
        XCTAssertTrue(tile.waitForExistence(timeout: 15))
        let initiallySelected = tile.value as? String ?? ""
        XCTAssertTrue(initiallySelected.contains("선택됨"), "광각 타일의 기본 선택 상태가 아닙니다.")

        tile.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let deselected = waitForValueChange(in: tile, from: initiallySelected, timeout: 5)
        XCTAssertNotNil(deselected, "광각 타일 선택 해제가 반영되지 않았습니다.")
        XCTAssertTrue((tile.value as? String)?.contains("선택 안 됨") == true)

        let deselectedValue = tile.value as? String ?? ""
        tile.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertNotNil(
            waitForValueChange(in: tile, from: deselectedValue, timeout: 5),
            "광각 타일 재선택이 반영되지 않았습니다."
        )
        XCTAssertTrue((tile.value as? String)?.contains("선택됨") == true)
    }

    func testMultiPhotoRollingPreviewKeepsFourTileIdentitiesOnRealDevice() throws {
        try XCTSkipIf(isSimulator, "실제 멀티센서 롤링 미리보기는 실기기에서만 검증합니다.")
        XCUIDevice.shared.orientation = .portrait
        app = XCUIApplication()
        app.launchArguments = [
            "-ShotGuideInitialMode",
            "multiPhoto",
            "-ShotGuideSelectAllMultiPhotoRoles",
            "-ShotGuideUITestSkipPhotoSave"
        ]
        launchAndAssertSurface()

        let preview = app.descendants(matching: .any)
            .matching(identifier: "shotguide.multi-photo.preview")
            .firstMatch
        XCTAssertTrue(preview.waitForExistence(timeout: 15))
        try XCTSkipIf(
            preview.value as? String != "rollingOverlap",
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

    private var isSimulator: Bool {
        let environment = ProcessInfo.processInfo.environment
        return environment["SIMULATOR_DEVICE_NAME"] != nil
            || environment["SIMULATOR_UDID"] != nil
            || environment["SIMULATOR_ROOT"] != nil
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
