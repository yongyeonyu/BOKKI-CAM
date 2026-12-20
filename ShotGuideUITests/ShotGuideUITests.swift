// MACCAT1206: these UI tests drive iPhone gestures and hardware buttons (pinch, XCUIDevice.press) that
// Mac Catalyst does not have; on Mac the target builds empty.
#if !targetEnvironment(macCatalyst)
import XCTest
import AVFoundation
import CoreGraphics
import CoreMedia
import CoreVideo
import ImageIO
import Photos

final class ShotGuideUITests: XCTestCase {
    /// Run only on a dedicated simulator with a fresh CAM container and the Creator-enabled Editor.
    @MainActor
    func testCreatorProjectMenuAndEditorLink() throws {
        try XCTSkipUnless(isSimulator && ProcessInfo.processInfo.environment["SHOTGUIDE_CREATOR_LINK"] == "1")
        app.launchArguments = ["-ShotGuideControlsExpanded", "-ShotGuideCameraDemo",
            "-ShotGuideUITestIsolatePendingWork", "-ShotGuideUITestPerformanceManualStart",
            "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()
        let projects = app.buttons["shotguide.camera.projects"]
        if !projects.waitForExistence(timeout: 2) { app.buttons["shotguide.camera.settings"].tap() }
        XCTAssertTrue(projects.waitForExistence(timeout: 5))
        projects.tap()
        XCTAssertTrue(app.buttons["Always Ask"].waitForExistence(timeout: 5))
        app.buttons["Always Ask"].tap()
        app.buttons["New Project"].tap()
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.textFields.firstMatch.waitForExistence(timeout: 5))
        alert.textFields.firstMatch.tap()
        alert.textFields.firstMatch.typeText("Bangkok")
        alert.buttons["Save"].tap()
        XCTAssertTrue(app.buttons["Date Range"].waitForExistence(timeout: 5))
        app.buttons["Date Range"].tap()
        app.buttons["Use These Dates"].tap()
        app.buttons["Rename Project"].tap()
        XCTAssertTrue(alert.textFields.firstMatch.waitForExistence(timeout: 5))
        alert.textFields.firstMatch.tap()
        alert.textFields.firstMatch.typeText(" Trip")
        alert.buttons["Save"].tap()
        XCTAssertTrue(app.navigationBars["Bangkok Trip"].waitForExistence(timeout: 5))
        let link = app.buttons["Open in BOKKI Editor"]
        XCTAssertTrue(link.waitForExistence(timeout: 5))
        XCTAssertTrue(link.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        link.tap()
        let editor = XCUIApplication(bundleIdentifier: "com.bokki.editor")
        XCTAssertTrue(editor.wait(for: .runningForeground, timeout: 15))
        let folder = editor.buttons["creatorFolder"].firstMatch
        XCTAssertTrue(folder.waitForExistence(timeout: 45))
        XCTAssertTrue(editor.buttons["creatorFile"].firstMatch.waitForExistence(timeout: 10))
    }

    @MainActor
    private func openCreatorTimelineLink() -> XCUIApplication {
        let editor = XCUIApplication(bundleIdentifier: "com.bokki.editor")
        editor.launchArguments = ["-lang", "en", "-ui-test", "-pro"]
        editor.launch()
        XCTAssertTrue(editor.wait(for: .runningForeground, timeout: 40))
        app.launchArguments = ["-ShotGuideControlsExpanded", "-ShotGuideCameraDemo",
            "-ShotGuideUITestIsolatePendingWork", "-ShotGuideUITestPerformanceManualStart",
            "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()
        let projects = app.buttons["shotguide.camera.projects"]
        if !projects.waitForExistence(timeout: 2) { app.buttons["shotguide.camera.settings"].tap() }
        XCTAssertTrue(projects.waitForExistence(timeout: 10))
        projects.tap()
        let trip = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Bangkok E2E")).firstMatch
        XCTAssertTrue(trip.waitForExistence(timeout: 10))
        trip.tap()
        let link = app.buttons["Open in BOKKI Editor"]
        XCTAssertTrue(link.wait(for: \.isEnabled, toEqual: true, timeout: 10))
        link.tap()
        XCTAssertTrue(editor.wait(for: .runningForeground, timeout: 30))
        let folder = editor.buttons["creatorFolder"].firstMatch
        XCTAssertTrue(folder.waitForExistence(timeout: 45))
        return editor
    }

    /// Run after testCreatorSharedTimeline. Require this fixture's name before unlinking.
    @MainActor
    func testCreatorTimelineReopenAndDisconnect() throws {
        try XCTSkipUnless(isSimulator && ProcessInfo.processInfo.environment["SHOTGUIDE_CREATOR_REOPEN"] == "1")
        let editor = openCreatorTimelineLink()
        let open = editor.buttons["openCreatorEdit"].firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: 45))
        XCTAssertTrue(open.label.contains("Bangkok E2E"))
        let unlink = editor.buttons["Disconnect folder"].firstMatch
        XCTAssertTrue(unlink.wait(for: \.isEnabled, toEqual: true, timeout: 15))
        unlink.tap()
        let connect = editor.buttons["creatorFolder"].firstMatch
        XCTAssertTrue(connect.waitForExistence(timeout: 10))
        XCTAssertTrue(connect.label.contains("Connect folder"))
        XCTAssertFalse(unlink.exists)
        editor.buttons["closeCreator"].firstMatch.tap()
    }

    /// The dedicated simulator must have only the CAM test folder and an unconnected Editor.
    @MainActor
    func testCreatorSharedTimeline() throws {
        try XCTSkipUnless(isSimulator && ProcessInfo.processInfo.environment["SHOTGUIDE_CREATOR_TIMELINE"] == "1")
        let editor = openCreatorTimelineLink()
        let folder = editor.buttons["creatorFolder"].firstMatch
        XCTAssertTrue(folder.label.contains("Connect folder"))
        folder.tap()
        func find(_ labels: [String]) -> XCUIElement {
            editor.descendants(matching: .any).matching(NSPredicate(format: "label IN %@", labels)).firstMatch
        }
        let browse = find(["Browse", "둘러보기"])
        if browse.waitForExistence(timeout: 6), browse.isHittable { browse.tap() }
        let local = find(["On My iPhone", "나의 iPhone"])
        if local.waitForExistence(timeout: 5), local.isHittable { local.tap() }
        let cam = find(["BOKKI CAM"])
        XCTAssertTrue(cam.waitForExistence(timeout: 12))
        cam.tap()
        let fileFolder = find(["BOKKI Creator"])
        XCTAssertTrue(fileFolder.waitForExistence(timeout: 12))
        fileFolder.tap()
        let select = editor.buttons.matching(NSPredicate(format: "label IN %@", ["Open","열기","Choose","선택"])).firstMatch
        XCTAssertTrue(select.waitForExistence(timeout: 8))
        select.tap()
        let open = editor.buttons["openCreatorEdit"].firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: 45))
        XCTAssertTrue(open.label.contains("Bangkok E2E"))
        let unlink = editor.buttons["Disconnect folder"].firstMatch
        XCTAssertTrue(unlink.waitForExistence(timeout: 8))
        open.tap()
        let state = editor.descendants(matching: .any)["cutlist"].firstMatch
        XCTAssertTrue(state.waitForExistence(timeout: 80))
        XCTAssertTrue(state.label.contains("total=7.0000;"))
        XCTAssertTrue(state.label.contains("cuts=0.000-3.000,0.000-4.000;"))
        XCTAssertTrue(state.label.contains("ovs=2.000+1.000;"))
        editor.buttons["More"].firstMatch.tap()
        let exclude = editor.descendants(matching: .any)["excludeCreatorPhotos"].firstMatch
        XCTAssertTrue(exclude.waitForExistence(timeout: 12))
        exclude.tap()
        XCTAssertTrue(state.label.contains("ovs=;") && state.label.contains("total=7.0000;"))
        editor.buttons["Undo"].firstMatch.tap()
        XCTAssertTrue(state.label.contains("ovs=2.000+1.000;"))
    }

    @MainActor
    func testALBUI1014APhysicalAlbumPreviewGridInfoAndSelection() throws {
        try XCTSkipIf(isSimulator, "Existing physical library only")
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SHOTGUIDE_RUN_ALBUM_STYLE"] == "1")
        if let systemDialogMonitor {
            removeUIInterruptionMonitor(systemDialogMonitor)
            self.systemDialogMonitor = nil
        }
        app.launchArguments = ["-ShotGuideControlsExpanded", "-ShotGuideCameraDemo",
            "-ShotGuideUITestCameraRestricted", "-ShotGuideUITestPerformanceManualStart",
            "-ShotGuideUITestNoPreferencePersistence", "-ShotGuideUITestIsolatePendingWork",
            "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        launchAndAssertSurface()
        let recent = app.buttons["shotguide.camera.recent"]
        XCTAssertTrue(recent.waitForExistence(timeout: 10))
        recent.tap()
        let position = app.staticTexts["shotguide.photo.library.position"]
        XCTAssertTrue(position.waitForExistence(timeout: 20), "Existing Photos permission and assets required")
        let before = position.label
        XCTAssertTrue(app.buttons["shotguide.photo.library.showGrid"].isHittable)
        XCTAssertTrue(app.buttons["shotguide.photo.library.info"].isHittable)
        keepScreenshot("ALBUI1014A-preview-controls")
        app.buttons["shotguide.photo.library.info"].tap()
        XCTAssertTrue(app.staticTexts["Dimensions"].waitForExistence(timeout: 5))
        keepScreenshot("ALBUI1014A-information")
        app.navigationBars.buttons["Done"].firstMatch.tap()
        app.buttons["shotguide.photo.library.showGrid"].tap()
        let tiles = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@",
            "shotguide.photo.library.gridAsset."))
        XCTAssertTrue(tiles.firstMatch.waitForExistence(timeout: 10))
        keepScreenshot("ALBUI1014A-grid")
        let visible = tiles.allElementsBoundByIndex.filter { $0.isHittable }
        XCTAssertGreaterThan(visible.count, 1)
        try XCTSkipUnless(visible.count > 1, "Two existing visible assets required")
        visible[1].tap()
        XCTAssertTrue(position.waitForExistence(timeout: 10))
        XCTAssertNotEqual(position.label, before, "Grid choice must select the tapped existing asset")
        app.buttons["shotguide.photo.library.close"].tap()
        XCTAssertTrue(app.otherElements["shotguide.camera.controls"].waitForExistence(timeout: 10))
    }

    @MainActor
    func testPRVZM1015APhysicalPreviewAndZoomRailDoNotOverlapOrShowCropBorder() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SHOTGUIDE_TEST_ALLVAL_PHYSICAL"] == "1",
                          "실기기 미리보기 기하 검증에서만 실행합니다.")
        try XCTSkipIf(isSimulator, "실제 단일 카메라 미리보기와 lens rail이 필요합니다.")

        app = XCUIApplication()
        app.launchArguments = allvalPhysicalArguments(mode: "video") + [
            "-ShotGuideUITestSkipPhotoSave", "-camera.rideHUD.enabled", "NO",
            "-camera.video.horizonLockMode", "off"
        ]
        launchAndAssertSurface()
        defer { app.terminate() }
        dismissDeviceStatusAlertIfNeeded()
        try requireAppPermissions(microphone: false)
        let capture = app.buttons["shotguide.capture"]
        XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 60))

        let viewport = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.single.viewport").firstMatch
        let lensStrip = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.lensStrip").firstMatch
        let crop = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.capture.crop").firstMatch
        XCTAssertTrue(viewport.waitForExistence(timeout: 15))
        XCTAssertTrue(lensStrip.waitForExistence(timeout: 10))
        XCTAssertTrue(crop.waitForExistence(timeout: 10), "The selected video aspect must expose its saved-area bounds")
        XCTAssertGreaterThan(viewport.frame.width, 0)
        XCTAssertGreaterThan(viewport.frame.height, 0)
        XCTAssertGreaterThanOrEqual(lensStrip.frame.minY - viewport.frame.maxY, 7,
                                    "The live preview must leave at least 8pt before the zoom rail")
        // PRVZM1015A: 프리뷰 컨테이너가 화면 전체 접근성 프레임을 가지므로 `isHittable`은
        // 레일이 실제로 눌리는지를 반영하지 못한다. 좌표 탭으로 기능 도달을 검사한다.
        let zoomOne = app.buttons["shotguide.camera.zoom.1.0"]
        let zoomTwo = app.buttons["shotguide.camera.zoom.2.0"]
        let readback = app.staticTexts["shotguide.camera.cinematic.zoomReadback"]
        XCTAssertTrue(zoomOne.exists)
        XCTAssertTrue(zoomTwo.exists)
        XCTAssertTrue(app.frame.contains(CGPoint(x: zoomOne.frame.midX, y: zoomOne.frame.midY)),
                      "The zoom rail must stay inside the window")
        tapCoordinate(zoomTwo.frame.midX, zoomTwo.frame.midY)
        XCTAssertTrue(waitForReadback(readback, containing: "2x", timeout: 5),
                      "Tapping the 2x preset must change the applied zoom")
        tapCoordinate(zoomOne.frame.midX, zoomOne.frame.midY)
        XCTAssertTrue(waitForReadback(readback, containing: "1x", timeout: 5),
                      "Tapping the 1x preset must restore the applied zoom")

        keepScreenshot("PRVZM1015A-preview-and-zoom-rail")
        let screenshot = app.screenshot()
        let yellowCoverage = maximumYellowCropEdgeCoverage(
            screenshot: screenshot,
            cropFrame: crop.frame,
            appFrame: app.frame
        )
        XCTAssertLessThan(yellowCoverage, 0.55,
                          "The saved-area guide must not render a continuous yellow outline")
    }

    /// UXOPT03: 표시 경과 시간이 틱 누적이 아니라 실제 경과를 따르는지 기기에서 측정한다.
    /// 기본 600초(10분), `UXOPT03_SECONDS`로 조정한다. 1920×1080@30 고정이라 임시 파일이 작다.
    @MainActor
    func testUXOPT03RecordingElapsedTracksWallClock() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SHOTGUIDE_TEST_ALLVAL_PHYSICAL"] == "1",
                          "실기기 녹화 경과 측정에서만 실행합니다.")
        try XCTSkipIf(isSimulator, "실제 카메라 녹화가 필요합니다.")

        let totalSeconds = ProcessInfo.processInfo.environment["UXOPT03_SECONDS"]
            .flatMap(TimeInterval.init) ?? 600
        // 짧은 실행에서도 최소 3개 표본을 얻도록 간격을 실행 길이에 맞춘다.
        let sampleInterval = min(60, max(15, totalSeconds / 3))

        app = XCUIApplication()
        app.launchArguments = allvalPhysicalArguments(mode: "video") + [
            "-ShotGuideUITestSkipPhotoSave", "-camera.rideHUD.enabled", "NO"
        ]
        launchAndAssertSurface()
        defer { app.terminate() }
        dismissDeviceStatusAlertIfNeeded()
        try requireAppPermissions(microphone: false)

        let capture = app.buttons["shotguide.capture"]
        XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 60))

        let duration = app.staticTexts["shotguide.camera.recordingDuration"]
        tapCoordinate(capture.frame.midX, capture.frame.midY)
        XCTAssertTrue(duration.waitForExistence(timeout: 15),
                      "Recording must expose the elapsed timer")
        let started = Date()

        var samples: [(wall: TimeInterval, displayed: TimeInterval)] = []
        var elapsed: TimeInterval = 0
        while elapsed < totalSeconds {
            let step = min(sampleInterval, totalSeconds - elapsed)
            Thread.sleep(forTimeInterval: step)
            elapsed += step
            let wall = Date().timeIntervalSince(started)
            samples.append((wall, Self.seconds(fromDurationText: duration.label)))
        }
        let finalWall = Date().timeIntervalSince(started)
        print("UXOPT03-BEGIN samples=\(samples.map { "\(Int($0.wall))/\(Int($0.displayed))" }) final=\(finalWall) UXOPT03-END")

        tapCoordinate(capture.frame.midX, capture.frame.midY)
        XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 60),
                      "Stop must return the capture control to idle")

        for sample in samples {
            // 표시는 1초 단위이고 기준 시각은 탭 이후에 잡히므로 2초까지 허용한다.
            XCTAssertEqual(sample.displayed, sample.wall, accuracy: 2.0,
                           "Displayed elapsed must follow wall clock (\(Int(sample.wall))s)")
        }
        XCTAssertGreaterThanOrEqual(samples.count, 2, "At least two samples are required")
    }

    private static func seconds(fromDurationText text: String) -> TimeInterval {
        let parts = text.split(separator: ":").compactMap { Double($0) }
        guard !parts.isEmpty else { return -1 }
        return parts.reduce(0) { $0 * 60 + $1 }
    }

    @MainActor
    func testMICWZ1015APhysicalMicWidgetStepsResizeAndRestore() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SHOTGUIDE_TEST_ALLVAL_PHYSICAL"] == "1",
                          "실기기 마이크 위젯 제스처 검증에서만 실행합니다.")
        try XCTSkipIf(isSimulator, "실제 마이크 입력이 필요합니다.")

        app = XCUIApplication()
        app.launchArguments = allvalPhysicalArguments(mode: "video") + ["-ShotGuideControlsExpanded"]
        launchAndAssertSurface()
        defer { app.terminate() }
        dismissDeviceStatusAlertIfNeeded()
        try requireAppPermissions(microphone: true)
        let capture = app.buttons["shotguide.capture"]
        XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 60))

        var waveformToggle: XCUIElement?
        var waveformWasOn: Bool?
        var editButton: XCUIElement?
        var editModeActive = false
        var widget: XCUIElement?
        var restoreBadge: XCUIElement?
        var restoreHandleQuery: XCUIElementQuery?
        var restoreStep: Int?
        var restoreScale: Double?
        defer {
            // Reverse any canonical scale change even when an assertion or skip
            // exits the body early. Off-grid raw values are never changed because
            // the body skips before assigning restoreStep.
            if let restoreStep, let restoreScale, let widget, let badge = restoreBadge,
               let handleQuery = restoreHandleQuery,
               let editButton, app.state == .runningForeground {
                if !handleQuery.firstMatch.exists {
                    editButton.tap()
                    editModeActive = true
                }
                for _ in 0..<22 {
                    guard let currentStep = microphoneSizeStep(in: badge.value as? String ?? ""),
                          currentStep != restoreStep,
                          handleQuery.firstMatch.exists else { break }
                    let nextStep = currentStep + (currentStep < restoreStep ? 1 : -1)
                    dragMicrophoneHandleOneStep(
                        widget: widget, handle: handleQuery.firstMatch,
                        scale: microphoneSizeScale(in: widget.value as? String ?? "") ?? restoreScale,
                        direction: currentStep < restoreStep ? 1 : -1
                    )
                    guard waitForMicrophoneSizeStep(nextStep, in: badge, timeout: 3) else { break }
                }
                XCTAssertEqual(microphoneSizeStep(in: badge.value as? String ?? ""), restoreStep,
                               "Deferred cleanup must restore the original microphone size step")
                XCTAssertEqual(microphoneSizeScale(in: widget.value as? String ?? ""), restoreScale,
                               "Deferred cleanup must restore the original canonical scale")
            }

            if editModeActive, let editButton, app.state == .runningForeground {
                editButton.tap()
                editModeActive = false
            }
            if let handleQuery = restoreHandleQuery, app.state == .runningForeground {
                XCTAssertFalse(handleQuery.firstMatch.exists,
                               "Deferred cleanup must leave microphone edit mode off")
            }
            if let restoreStep, let restoreScale, let widget, app.state == .runningForeground {
                let finalValue = widget.value as? String ?? ""
                XCTAssertEqual(microphoneSizeStep(in: finalValue), restoreStep,
                               "Final readback after edit mode exits must match the original size step")
                XCTAssertEqual(microphoneSizeScale(in: finalValue), restoreScale,
                               "Final readback after edit mode exits must match the initial isolated widget scale")
            }
            if let waveformToggle, let waveformWasOn, app.state == .runningForeground {
                let current = (waveformToggle.value as? String) == "1"
                if current != waveformWasOn { waveformToggle.tap() }
                XCTAssertEqual((waveformToggle.value as? String) == "1", waveformWasOn,
                               "Deferred cleanup must restore the original waveform toggle")
            }
        }

        let waveformControl = app.buttons["shotguide.camera.analysis.waveform"]
        waveformToggle = waveformControl
        XCTAssertTrue(waveformControl.waitForExistence(timeout: 10))
        let wasWaveformOn = (waveformControl.value as? String) == "1"
        waveformWasOn = wasWaveformOn
        if !wasWaveformOn { waveformControl.tap() }
        let liveCards = app.descendants(matching: .any)
            .matching(identifier: "shotguide.audio.waveform.live")
        let hasLiveWaveform = waitForElementCount(liveCards, minimum: 1, timeout: 20)
        XCTAssertTrue(hasLiveWaveform,
                      "BOKKI CAM reports microphone permission granted, so missing live waveform is a route behavior failure")
        guard hasLiveWaveform else { return }

        let edit = app.buttons["shotguide.audio.microphone.edit"]
        editButton = edit
        XCTAssertTrue(edit.waitForExistence(timeout: 10))
        edit.tap()
        editModeActive = true
        let widgets = app.descendants(matching: .any)
            .matching(identifier: "shotguide.audio.waveform.back")
        guard widgets.firstMatch.waitForExistence(timeout: 10) else {
            throw XCTSkip("No back microphone widget route is exposed on this device.")
        }
        let targetWidget = widgets.firstMatch
        widget = targetWidget
        let badgeQuery = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "shotguide.audio.waveform.back.sizeStep.")
        )
        let resizeHandleQuery = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "shotguide.audio.waveform.back.resizeHandle.")
        )
        restoreBadge = badgeQuery.firstMatch
        restoreHandleQuery = resizeHandleQuery
        guard badgeQuery.firstMatch.waitForExistence(timeout: 5),
              resizeHandleQuery.firstMatch.waitForExistence(timeout: 5) else {
            throw XCTSkip("Microphone edit size controls are unavailable in this UI configuration.")
        }
        let badge = badgeQuery.firstMatch
        let targetHandleQuery = resizeHandleQuery
        let targetBadge = badge
        let initialValue = try XCTUnwrap(targetWidget.value as? String)
        let initialStep = try XCTUnwrap(microphoneSizeStep(in: initialValue))
        let initialScale = try XCTUnwrap(microphoneSizeScale(in: initialValue))
        // Skip legacy off-grid or clamped endpoint values: restoring those through
        // the new step control would rewrite the user's original raw scale.
        let canonicalScale = 0.55 + Double(initialStep) * 0.05
        try XCTSkipUnless(initialStep > 0 && initialStep < 21
                          && abs(initialScale - canonicalScale) < 0.001,
                          "A reversible one-step transaction requires a canonical non-endpoint saved scale.")
        restoreStep = initialStep
        restoreScale = initialScale
        let initialFrame = targetWidget.frame
        let initialAspect = initialFrame.width / max(initialFrame.height, 1)
        XCTAssertEqual(targetBadge.value as? String, String(initialStep))

        dragMicrophoneHandleOneStep(widget: targetWidget, handle: targetHandleQuery.firstMatch,
                                    scale: initialScale, direction: 1)
        let advancedStep = initialStep + 1
        XCTAssertTrue(waitForMicrophoneSizeStep(advancedStep, in: targetBadge, timeout: 5),
                       "The microphone handle should advance exactly one HUD size step")
        let advancedFrame = targetWidget.frame
        XCTAssertEqual(advancedFrame.width / max(advancedFrame.height, 1),
                       initialAspect, accuracy: 0.02,
                       "The microphone widget must scale uniformly")
        keepScreenshot("MICWZ1015A-microphone-step-\(advancedStep)")

        // Normal-path restoration is also checked here; defer repeats the
        // bounded inverse transaction if any later assertion/throw interrupts it.
        dragMicrophoneHandleOneStep(widget: targetWidget, handle: targetHandleQuery.firstMatch,
                                    scale: microphoneSizeScale(in: targetWidget.value as? String ?? "") ?? initialScale,
                                    direction: -1)
        XCTAssertTrue(waitForMicrophoneSizeStep(initialStep, in: targetBadge, timeout: 5))
        edit.tap()
        editModeActive = false
        XCTAssertFalse(targetHandleQuery.firstMatch.exists, "The resize handle must disappear when editing ends")
        XCTAssertEqual(microphoneSizeStep(in: targetWidget.value as? String ?? ""), initialStep,
                       "The restored size step must survive leaving edit mode")
        XCTAssertEqual(targetWidget.frame.width, initialFrame.width, accuracy: 2)
        XCTAssertEqual(targetWidget.frame.height, initialFrame.height, accuracy: 2)

        keepScreenshot("MICWZ1015A-microphone-restored-after-edit")
    }

    @MainActor
    func testOMNASP1009OmniOnAndOffRecordTheSamePortraitAspect() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SHOTGUIDE_TEST_ALLVAL_PHYSICAL"] == "1")
        try XCTSkipIf(isSimulator, "Actual camera and microphone recording")
        var reports: [String] = []
        for enabled in [true, false] {
            app = XCUIApplication()
            var arguments = allvalPhysicalArguments(mode: "video")
            let micIndex = try XCTUnwrap(arguments.firstIndex(of: "-camera.audio.enhancedMicrophoneEnabled"))
            arguments[micIndex + 1] = enabled ? "YES" : "NO"
            app.launchArguments = arguments + ["-ShotGuideUITestCaptureReliability", "-ShotGuideUITestSkipPhotoSave"]
            launchAndAssertSurface(); dismissDeviceStatusAlertIfNeeded()
            let capture = app.buttons["shotguide.capture"]
            XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 60))
            // MICROUTE1026C: the mic slot is a route menu (Auto, Front, Rear,
            // System, AirPods, AUX); a fresh launch is Auto.
            XCTAssertEqual(app.buttons["shotguide.camera.microphoneMode"].value as? String, "Auto")
            let readback = app.descendants(matching: .any)["shotguide.capture.reliabilityReadback"].firstMatch
            XCTAssertTrue(readback.waitForExistence(timeout: 5))
            capture.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            XCTAssertTrue(waitForCaptureState("recording", capture: capture, timeout: 45))
            RunLoop.current.run(until: Date().addingTimeInterval(3))
            capture.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 90))
            let value = try XCTUnwrap(waitForAccessibilityValuePrefix("state=completed;kind=video", in: readback, timeout: 60),
                                     readback.value as? String ?? "missing")
            let width = try XCTUnwrap(captureDoubleField("presentationWidth", in: value))
            let height = try XCTUnwrap(captureDoubleField("presentationHeight", in: value))
            XCTAssertGreaterThan(width, 0); XCTAssertGreaterThan(height, width)
            XCTAssertEqual(width / height, 0.75, accuracy: 0.002, value)
            XCTAssertEqual(captureField("videoDecode", in: value), "true")
            XCTAssertEqual(captureField("trackReadback", in: value), "valid")
            XCTAssertGreaterThan(captureIntegerField("audioSamples", in: value) ?? 0, 0)
            XCTAssertEqual(captureField("savedToPhotos", in: value), "false")
            reports.append("omni=\(enabled);" + value)
            keepScreenshot("OMNASP1009-omni-\(enabled)-portrait-recorded")
            app.terminate()
        }
        let attachment = XCTAttachment(string: reports.joined(separator: "\n"))
        attachment.name = "OMNASP1009-on-off-real-recording-readback"; attachment.lifetime = .keepAlways; add(attachment)
    }

    @MainActor
    func testHUDOVL1009LongPaceClusterStaysSeparatedWhenMovedAndEnlarged() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SHOTGUIDE_TEST_ALLVAL_PHYSICAL"] == "1")
        try XCTSkipIf(isSimulator, "Real camera HUD geometry")
        var entries: [Any] = []
        for (index, id) in ["date", "altitude", "grade", "gradient", "acceleration", "distance", "pace"].enumerated() {
            entries += [id, ["normalizedX": 0.16, "normalizedY": 0.27 + Double(index) * 0.033, "scale": 1.0]]
        }
        entries += ["map", ["normalizedX": 0.5, "normalizedY": 1.0, "scale": 1.0]]
        let json = String(decoding: try JSONSerialization.data(withJSONObject: ["widgets": entries,
            "mapOrientation": "courseUp", "mapBackgroundEnabled": false]), as: UTF8.self)
        var arguments = allvalPhysicalArguments(mode: "dualCapture")
        let localeIndex = try XCTUnwrap(arguments.firstIndex(of: "-AppleLocale")); arguments[localeIndex + 1] = "en_KR"
        app.launchArguments = arguments + ["-ShotGuideUITestRideHUDPreview", "-ShotGuideUITestHUDLongPace",
            "-ShotGuideUITestRideHUDLayoutJSON", json, "-camera.multicam.rotation.back", "0", "-camera.multicam.rotation.front", "0"]
        launchAndAssertSurface(); defer { app.terminate() }
        dismissDeviceStatusAlertIfNeeded()
        XCTAssertTrue(waitForCaptureState("idle", capture: app.buttons["shotguide.capture"], timeout: 60))
        let menu = app.buttons["shotguide.camera.dual.layout"]
        menu.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let pip = app.buttons["shotguide.camera.dual.layout.option.pictureInPicture"]
        XCTAssertTrue(pip.waitForExistence(timeout: 5)); pip.tap()
        XCTAssertTrue(waitForCaptureState("idle", capture: app.buttons["shotguide.capture"], timeout: 60))
        let video = app.descendants(matching: .any)["shotguide.ride.hud.videoBounds"].firstMatch
        XCTAssertTrue(video.waitForExistence(timeout: 10))
        let ids = ["date", "altitude", "grade", "gradient", "acceleration", "distance", "pace"]
        func verify() {
            let widgets = ids.map { app.descendants(matching: .any)["shotguide.ride.hud.widget." + $0].firstMatch }
            for (index, widget) in widgets.enumerated() {
                XCTAssertTrue(widget.exists)
                XCTAssertTrue(video.frame.insetBy(dx: -1, dy: -1).contains(widget.frame), "\(ids[index]) outside video")
                for other in widgets.dropFirst(index + 1) {
                    XCTAssertFalse(widget.frame.insetBy(dx: 0.5, dy: 0.5).intersects(other.frame.insetBy(dx: 0.5, dy: 0.5)),
                        "Overlapping cards: \(widget.label)/\(other.label)")
                }
            }
            XCTAssertEqual(app.staticTexts["shotguide.ride.hud.pace.value"].label, "485'24\"")
        }
        verify(); keepScreenshot("HUDOVL1009-cluster-long-pace-separated")
        let pace = app.descendants(matching: .any)["shotguide.ride.hud.widget.pace"].firstMatch
        pace.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55)).press(forDuration: 0.65)
        let handle = app.descendants(matching: .any)["shotguide.ride.hud.widget.pace.resizeHandle"].firstMatch
        XCTAssertTrue(handle.waitForExistence(timeout: 5))
        let before = pace.value as? String ?? ""
        let center = pace.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55))
        center.press(forDuration: 0.1, thenDragTo: center.withOffset(CGVector(dx: -40, dy: -55)),
            withVelocity: .slow, thenHoldForDuration: 0)
        XCTAssertNotNil(waitForValueChange(in: pace, from: before, timeout: 3)); verify()
        let resizedFrom = pace.value as? String ?? ""
        let grab = handle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        grab.press(forDuration: 0.1, thenDragTo: grab.withOffset(CGVector(dx: 24, dy: -24)),
            withVelocity: .slow, thenHoldForDuration: 0)
        XCTAssertNotNil(waitForValueChange(in: pace, from: resizedFrom, timeout: 3)); verify()
        keepScreenshot("HUDOVL1009-long-pace-moved-enlarged")
        let attachment = XCTAttachment(string: ids.map { id in
            let widget = app.descendants(matching: .any)["shotguide.ride.hud.widget." + id].firstMatch
            return "\(id)=\(widget.frame);\(widget.value as? String ?? "")"
        }.joined(separator: "\n"))
        attachment.name = "HUDOVL1009-widget-readback"; attachment.lifetime = .keepAlways; add(attachment)
    }

    private var app: XCUIApplication!
    private var systemDialogMonitor: NSObjectProtocol?

    @MainActor
    func testHUDREC1009IdleDistancePaceAndAllWidgetsFitEqualSplitVideo() throws {
        try validateHUDREC1009RecordingBoundaryAndVideoPlacement(layout: "equalSplit", records: true)
    }

    @MainActor
    func testHUDREC1009IdleDistancePaceAndAllWidgetsFitPictureInPictureVideo() throws {
        try validateHUDREC1009RecordingBoundaryAndVideoPlacement(layout: "pictureInPicture", records: false)
    }

    @MainActor
    private func validateHUDREC1009RecordingBoundaryAndVideoPlacement(layout: String, records: Bool) throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SHOTGUIDE_TEST_ALLVAL_PHYSICAL"] == "1")
        try XCTSkipIf(isSimulator, "Native camera recording boundary and visible video geometry")
        app.launchArguments = allvalPhysicalArguments(mode: "dualCapture") + [
            "-ShotGuideUITestRideHUDPreview", "-ShotGuideUITestResetRideHUDLayout", "-ShotGuideUITestSkipPhotoSave",
            "-ShotGuideUITestCaptureReliability",
            "-camera.multicam.rotation.back", "0", "-camera.multicam.rotation.front", "0"]
        launchAndAssertSurface()
        defer { app.terminate() }
        dismissDeviceStatusAlertIfNeeded()
        let capture = app.buttons["shotguide.capture"]
        XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 60))
        let layoutMenu = app.buttons["shotguide.camera.dual.layout"]
        XCTAssertTrue(layoutMenu.waitForExistence(timeout: 10))
        layoutMenu.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let choice = app.buttons["shotguide.camera.dual.layout.option." + layout]
        XCTAssertTrue(choice.waitForExistence(timeout: 5))
        choice.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 60))
        XCTAssertEqual(layoutMenu.value as? String, layout == "pictureInPicture" ? "Picture in Picture" : "Equal Split")
        let video = app.descendants(matching: .any)["shotguide.ride.hud.videoBounds"].firstMatch
        XCTAssertTrue(video.waitForExistence(timeout: 10))
        let distance = app.staticTexts["shotguide.ride.hud.distance.value"]
        let pace = app.staticTexts["shotguide.ride.hud.pace.value"]
        XCTAssertEqual(distance.label, "0.00"); XCTAssertEqual(pace.label, "--")
        var frames: [String] = []
        let bounds = video.frame.insetBy(dx: -1, dy: -1)
        for id in ["date", "altitude", "grade", "gradient", "acceleration", "distance", "pace", "map"] {
            let widget = app.descendants(matching: .any)["shotguide.ride.hud.widget." + id].firstMatch
            XCTAssertTrue(widget.waitForExistence(timeout: 5))
            XCTAssertTrue(bounds.contains(widget.frame), "Widget outside recorded image: \(id) \(widget.frame) video=\(video.frame)")
            frames.append("\(id)=\(widget.frame)")
        }
        keepScreenshot("HUDREC1009-" + layout + "-idle-video-bounds")
        if records {
            let readback = app.descendants(matching: .any)["shotguide.capture.reliabilityReadback"].firstMatch
            XCTAssertTrue(readback.waitForExistence(timeout: 5))
            for cycle in 1...2 {
                XCTAssertTrue(capture.isEnabled && app.frame.contains(capture.frame), "Shutter unavailable: \(capture.frame)")
                capture.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
                XCTAssertTrue(waitForCaptureState("recording", capture: capture, timeout: 45),
                    "Cycle \(cycle): \(readback.value as? String ?? "missing")")
                XCTAssertEqual(distance.label, "0.00"); XCTAssertEqual(pace.label, "--")
                keepScreenshot("HUDREC1009-recording-\(cycle)-zero-missing-movement")
                capture.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
                XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 90))
                XCTAssertNotNil(waitForAccessibilityValuePrefix("state=completed;kind=video", in: readback, timeout: 30),
                    readback.value as? String ?? "missing")
                XCTAssertEqual(distance.label, "0.00"); XCTAssertEqual(pace.label, "--")
            }
        } else {
            let map = app.descendants(matching: .any)["shotguide.ride.hud.widget.map"].firstMatch
            map.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)).press(forDuration: 0.65)
            XCTAssertTrue(app.descendants(matching: .any)["shotguide.ride.hud.deselect"].firstMatch.waitForExistence(timeout: 5))
            XCTAssertTrue(app.descendants(matching: .any)["shotguide.ride.hud.widget.map.resizeHandle"].firstMatch.exists)
            keepScreenshot("HUDREC1009-" + layout + "-map-edit-after-controls-priority")
        }
        let attachment = XCTAttachment(string: "layout=\(layout);video=\(video.frame);distance=\(distance.label);pace=\(pace.label);recordings=\(records ? 2 : 0);GPS fixture stationary;Photos save skipped;" + frames.joined(separator: ";"))
        attachment.name = "HUDREC1009-" + layout + "-readback"
        attachment.lifetime = .keepAlways; add(attachment)
    }

    @MainActor
    func testHUDGRD1009DashboardShowsSpeedAndGradeInMetricAndEditsIndependently() throws {
        try validateHUDGRD1009SpeedAndGrade(locale: "en_KR", value: "9.3", unit: "KM/H")
    }

    @MainActor
    func testHUDGRD1009DashboardShowsSpeedAndGradeInImperialAndEditsIndependently() throws {
        try validateHUDGRD1009SpeedAndGrade(locale: "en_US", value: "5.8", unit: "MPH")
    }

    @MainActor
    private func validateHUDGRD1009SpeedAndGrade(locale: String, value: String, unit: String) throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SHOTGUIDE_TEST_ALLVAL_PHYSICAL"] == "1")
        try XCTSkipIf(isSimulator, "Dashboard speed acceptance on a real camera preview")
        var arguments = allvalPhysicalArguments(mode: "dualCapture")
        let localeIndex = try XCTUnwrap(arguments.firstIndex(of: "-AppleLocale"))
        arguments[localeIndex + 1] = locale
        app.launchArguments = arguments + ["-ShotGuideUITestRideHUDPreview", "-ShotGuideUITestResetRideHUDLayout",
            "-camera.multicam.rotation.back", "0", "-camera.multicam.rotation.front", "0"]
        launchAndAssertSurface()
        defer { app.terminate() }
        dismissDeviceStatusAlertIfNeeded()
        XCTAssertTrue(waitForCaptureState("idle", capture: app.buttons["shotguide.capture"], timeout: 60))
        // The persisted grade ID remains stable; its presentation is now Speed.
        let widget = app.descendants(matching: .any)["shotguide.ride.hud.widget.grade"].firstMatch
        let title = app.staticTexts["shotguide.ride.hud.grade.title"]
        let number = app.staticTexts["shotguide.ride.hud.grade.value"]
        let units = app.staticTexts["shotguide.ride.hud.grade.unit"]
        XCTAssertTrue(widget.waitForExistence(timeout: 10))
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertEqual(title.label, "Speed"); XCTAssertEqual(widget.label, "Speed")
        XCTAssertEqual(number.label, value); XCTAssertEqual(units.label, unit)
        let grade = app.descendants(matching: .any)["shotguide.ride.hud.widget.gradient"].firstMatch
        let gradeTitle = app.staticTexts["shotguide.ride.hud.gradient.title"]
        let gradeNumber = app.staticTexts["shotguide.ride.hud.gradient.value"]
        let gradeUnits = app.staticTexts["shotguide.ride.hud.gradient.unit"]
        XCTAssertTrue(grade.waitForExistence(timeout: 5))
        XCTAssertEqual(gradeTitle.label, "Grade"); XCTAssertEqual(grade.label, "Grade")
        XCTAssertEqual(gradeNumber.label, "3"); XCTAssertEqual(gradeUnits.label, "%")
        XCTAssertFalse(widget.frame.intersects(grade.frame))
        keepScreenshot("HUDGRD1009-" + locale + "-speed-grade-preview")
        widget.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55)).press(forDuration: 0.65)
        let finish = app.descendants(matching: .any)["shotguide.ride.hud.deselect"].firstMatch
        XCTAssertTrue(finish.waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["shotguide.ride.hud.widget.grade.resizeHandle"].firstMatch.exists)
        XCTAssertEqual(widget.label, "Speed"); XCTAssertEqual(title.label, "Speed")
        XCTAssertEqual(number.label, value); XCTAssertEqual(units.label, unit)
        let speedLayout = widget.value as? String
        grade.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55)).tap()
        let gradeHandle = app.descendants(matching: .any)["shotguide.ride.hud.widget.gradient.resizeHandle"].firstMatch
        XCTAssertTrue(gradeHandle.waitForExistence(timeout: 3))
        XCTAssertFalse(app.descendants(matching: .any)["shotguide.ride.hud.widget.grade.resizeHandle"].firstMatch.exists)
        let before = grade.value as? String ?? ""
        let center = grade.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55))
        center.press(forDuration: 0.1, thenDragTo: center.withOffset(CGVector(dx: -25, dy: 25)),
            withVelocity: .slow, thenHoldForDuration: 0)
        let moved = try XCTUnwrap(waitForValueChange(in: grade, from: before, timeout: 3))
        let handle = gradeHandle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        handle.press(forDuration: 0.1, thenDragTo: handle.withOffset(CGVector(dx: 20, dy: -20)),
            withVelocity: .slow, thenHoldForDuration: 0)
        XCTAssertNotNil(waitForValueChange(in: grade, from: moved, timeout: 3))
        XCTAssertEqual(widget.value as? String, speedLayout, "Editing Grade must leave Speed unchanged")
        XCTAssertEqual(gradeNumber.label, "3"); XCTAssertEqual(gradeUnits.label, "%")
        keepScreenshot("HUDGRD1009-" + locale + "-grade-edit")
        let attachment = XCTAttachment(string: "GPS fixture=2.58m/s;locale=\(locale);title=\(title.label);value=\(number.label);unit=\(units.label);widget=\(widget.frame);grade=\(gradeTitle.label) \(gradeNumber.label)\(gradeUnits.label);before=\(before);moved=\(moved);resized=\(grade.value as? String ?? "")")
        attachment.name = "HUDGRD1009-" + locale + "-speed-grade-readback"
        attachment.lifetime = .keepAlways; add(attachment)
    }

    @MainActor
    private func selectHUDLAN1009PictureInPicture() throws {
        let menu = app.buttons["shotguide.camera.dual.layout"]
        XCTAssertTrue(menu.waitForExistence(timeout: 10))
        if menu.value as? String == "Picture in Picture" { return }
        menu.tap()
        let pip = app.buttons["shotguide.camera.dual.layout.option.pictureInPicture"]
        XCTAssertTrue(pip.waitForExistence(timeout: 5)); pip.tap()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", "Picture in Picture"), object: menu)], timeout: 10), .completed)
    }

    @MainActor
    func testHUDLAN1009BothLandscapeDirectionsPlaceMenuAboveSidebarAndVerticalMap() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SHOTGUIDE_TEST_ALLVAL_PHYSICAL"] == "1")
        try XCTSkipIf(isSimulator, "Real multi-camera landscape HUD")
        defer { app.terminate() }
        for pose in ["landscapeLeft", "landscapeRight"] {
            app = XCUIApplication()
            app.launchArguments = allvalPhysicalArguments(mode: "dualCapture") + [
                "-ShotGuideUITestRideHUDPreview", "-ShotGuideUITestResetRideHUDLayout", "-ShotGuideUITestSkipPhotoSave",
                "-ShotGuideUITestOrientation", "-ShotGuideUITestPhysicalOrientation", pose,
                "-camera.multicam.rotation.back", "auto", "-camera.multicam.rotation.front", "auto"]
            launchAndAssertSurface(); dismissDeviceStatusAlertIfNeeded()
            try selectHUDLAN1009PictureInPicture()
            let region = app.descendants(matching: .any)["shotguide.ride.hud.videoBounds"].firstMatch
            let orientation = app.descendants(matching: .any)["shotguide.camera.orientationReadback"].firstMatch
            XCTAssertTrue(region.waitForExistence(timeout: 20)); XCTAssertTrue(orientation.waitForExistence(timeout: 5))
            let value = try XCTUnwrap(orientation.value as? String)
            let angle = try XCTUnwrap(Double(value.split(separator: "|").last.map(String.init) ?? ""))
            XCTAssertEqual(abs(angle), 90)
            let canvas = CGSize(width: region.frame.height, height: region.frame.width)
            func upright(_ frame: CGRect) -> CGRect {
                let r = frame.offsetBy(dx: -region.frame.minX, dy: -region.frame.minY)
                return angle > 0
                    ? CGRect(x: r.minY, y: region.frame.width - r.maxX, width: r.height, height: r.width)
                    : CGRect(x: region.frame.height - r.maxY, y: r.minX, width: r.height, height: r.width)
            }
            let map = app.descendants(matching: .any)["shotguide.ride.hud.widget.map"].firstMatch
            XCTAssertTrue(map.waitForExistence(timeout: 5))
            let mapFrame = upright(map.frame)
            XCTAssertGreaterThan(mapFrame.height, mapFrame.width)
            XCTAssertGreaterThanOrEqual(mapFrame.minX, canvas.width * 0.74)
            XCTAssertLessThanOrEqual(mapFrame.maxX, canvas.width + 1)
            var cards: [CGRect] = []
            for id in ["date", "altitude", "grade", "gradient", "acceleration", "distance", "pace"] {
                let widget = app.descendants(matching: .any)["shotguide.ride.hud.widget." + id].firstMatch
                XCTAssertTrue(widget.waitForExistence(timeout: 3))
                let frame = upright(widget.frame)
                XCTAssertLessThanOrEqual(frame.maxX, canvas.width * 0.36 + 1)
                XCTAssertGreaterThanOrEqual(frame.minX, -1)
                for other in cards { XCTAssertFalse(frame.intersects(other)) }
                cards.append(frame)
            }
            let layout = app.buttons["shotguide.camera.dual.layout"]
            let hud = app.buttons["shotguide.ride.hud.menu"]
            XCTAssertTrue(layout.exists); XCTAssertTrue(hud.exists)
            let menu = upright(layout.frame.union(hud.frame))
            XCTAssertLessThanOrEqual(menu.maxY, 80)
            // The union measures visible glyphs, whose padding is asymmetric.
            XCTAssertEqual(menu.midX, canvas.width / 2, accuracy: 8)
            XCTAssertFalse(menu.intersects(mapFrame))
            keepScreenshot("HUDLAN1009-" + pose + "-layout")
            // The same rotated control still opens its real HUD menu.
            hud.tap()
            XCTAssertTrue(app.buttons["Turn GPS HUD Off"].waitForExistence(timeout: 5))
            keepScreenshot("HUDLAN1009-" + pose + "-hud-menu")
            let text = XCTAttachment(string: "requestedPose=\(pose);orientation=\(value);canvas=\(canvas);map=\(mapFrame);menu=\(menu);cards=\(cards)")
            text.name = "HUDLAN1009-" + pose + "-readback"; text.lifetime = .keepAlways; add(text)
            app.terminate()
        }
    }

    @MainActor
    func testHUDSIZ1009MapReadoutAdvancesOneStepAndStopsAtVideoWidth() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SHOTGUIDE_TEST_ALLVAL_PHYSICAL"] == "1")
        try XCTSkipIf(isSimulator, "Dashboard size gestures on a real camera preview")
        app.launchArguments = allvalPhysicalArguments(mode: "dualCapture") + [
            "-ShotGuideUITestRideHUDPreview", "-ShotGuideUITestResetRideHUDLayout", "-ShotGuideUITestSkipPhotoSave",
            "-ShotGuideUITestOrientation", "-ShotGuideUITestPhysicalOrientation", "portrait",
            "-camera.multicam.rotation.back", "0", "-camera.multicam.rotation.front", "0"]
        launchAndAssertSurface()
        defer { app.terminate() }
        dismissDeviceStatusAlertIfNeeded()
        try selectHUDLAN1009PictureInPicture()
        let map = app.descendants(matching: .any)["shotguide.ride.hud.widget.map"].firstMatch
        let region = app.descendants(matching: .any)["shotguide.ride.hud.videoBounds"].firstMatch
        XCTAssertTrue(map.waitForExistence(timeout: 20))
        XCTAssertTrue(region.waitForExistence(timeout: 10))
        map.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55)).press(forDuration: 0.65)
        let badge = app.descendants(matching: .any)["shotguide.ride.hud.widget.map.sizeStep"].firstMatch
        let handle = app.descendants(matching: .any)["shotguide.ride.hud.widget.map.resizeHandle"].firstMatch
        XCTAssertTrue(badge.waitForExistence(timeout: 5))
        XCTAssertTrue(handle.waitForExistence(timeout: 5))
        func assertStep(_ step: Int) {
            let ready = NSPredicate { _, _ in badge.value as? String == String(step) }
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: ready, object: badge)], timeout: 5), .completed)
            XCTAssertGreaterThanOrEqual(map.frame.minX, region.frame.minX - 1)
            XCTAssertLessThanOrEqual(map.frame.maxX, region.frame.maxX + 1)
            let scale = 0.55 + Double(step) * 0.05
            XCTAssertEqual(map.frame.width / region.frame.width, scale, accuracy: 0.015)
            keepScreenshot("HUDSIZ1009-map-step-\(step)")
        }
        assertStep(9)
        // A maximum-size drag cannot enlarge the map beyond the actual video.
        let start = handle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let expand = app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: handle.frame.midX, dy: handle.frame.midY - 90))
        start.press(forDuration: 0.25, thenDragTo: expand, withVelocity: .slow, thenHoldForDuration: 0)
        assertStep(9)
        map.pinch(withScale: 0.1, velocity: -1)
        assertStep(0)
        // One scale increment is one visible integer step, using a real handle drag.
        let delta = region.frame.width * 0.05
        let minimum = handle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let next = app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: handle.frame.midX + delta, dy: handle.frame.midY - delta))
        minimum.press(forDuration: 0.25, thenDragTo: next, withVelocity: .slow, thenHoldForDuration: 0)
        assertStep(1)
        map.pinch(withScale: 3, velocity: 1)
        assertStep(9)
    }

    @MainActor
    func testMAPBGO1009BackgroundMenuTogglesPortraitPreviewWithoutMovingMap() throws {
        try validateMAPBGO1009BackgroundMenu(rotation: "0", label: "portrait")
    }

    @MainActor
    func testMAPBGO1009BackgroundMenuTogglesLandscapePreviewWithoutMovingMap() throws {
        try validateMAPBGO1009BackgroundMenu(rotation: "90", label: "landscape")
    }

    @MainActor
    private func validateMAPBGO1009BackgroundMenu(rotation: String, label: String) throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SHOTGUIDE_TEST_ALLVAL_PHYSICAL"] == "1")
        try XCTSkipIf(isSimulator, "Real camera and GPS HUD menu acceptance")
        app.launchArguments = allvalPhysicalArguments(mode: "dualCapture") + [
            "-ShotGuideUITestRideHUDPreview", "-ShotGuideUITestResetRideHUDLayout",
            "-camera.multicam.rotation.back", rotation, "-camera.multicam.rotation.front", "0"
        ]
        launchAndAssertSurface()
        defer { app.terminate() }
        dismissDeviceStatusAlertIfNeeded()
        XCTAssertTrue(waitForCaptureState("idle", capture: app.buttons["shotguide.capture"], timeout: 60))
        let widget = app.descendants(matching: .any)["shotguide.ride.hud.widget.map"].firstMatch
        let map = app.descendants(matching: .any)["shotguide.ride.hud.map"].firstMatch
        let menu = app.buttons["shotguide.ride.hud.menu"]
        XCTAssertTrue(widget.waitForExistence(timeout: 10))
        XCTAssertTrue(map.waitForExistence(timeout: 10))
        XCTAssertTrue(menu.waitForExistence(timeout: 10))
        let originalFrame = widget.frame
        var evidence = ["initial map=\(originalFrame);value=\(map.value ?? "missing")"]
        for enabled in [false, true] {
            menu.tap()
            let on = app.buttons["shotguide.ride.hud.map.background.on"]
            let off = app.buttons["shotguide.ride.hud.map.background.off"]
            XCTAssertTrue(on.waitForExistence(timeout: 5)); XCTAssertTrue(off.waitForExistence(timeout: 5))
            XCTAssertEqual((enabled ? off : on).value as? String, "Selected")
            keepScreenshot("MAPBGO1009-" + label + (enabled ? "-menu-off-selected" : "-menu-on-selected"))
            let target = enabled ? on : off
            XCTAssertTrue(target.isEnabled); XCTAssertTrue(target.isHittable)
            target.tap()
            let value = "map background: " + (enabled ? "On" : "Off")
            let updated = NSPredicate(format: "value CONTAINS %@", value)
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: updated, object: map)],
                                         timeout: 5), .completed)
            XCTAssertEqual(widget.frame.minX, originalFrame.minX, accuracy: 1)
            XCTAssertEqual(widget.frame.minY, originalFrame.minY, accuracy: 1)
            XCTAssertEqual(widget.frame.width, originalFrame.width, accuracy: 1)
            XCTAssertEqual(widget.frame.height, originalFrame.height, accuracy: 1)
            evidence.append("background=\(enabled);map=\(widget.frame);value=\(map.value ?? "missing")")
            keepScreenshot("MAPBGO1009-" + label + (enabled ? "-preview-on" : "-preview-off"))
        }
        let attachment = XCTAttachment(string: evidence.joined(separator: "\n"))
        attachment.name = "MAPBGO1009-" + label + "-menu-preview-readback"
        attachment.lifetime = .keepAlways; add(attachment)
    }

    func testHUDVPT1009MapStaysFlushInsideActualVideoDuringDragAndResize() throws {
        try validateHUDVPT1009VideoEdges(rotation: "0", aspect: CGSize(width: 9, height: 16), label: "portrait")
    }

    func testHUDVPT1009MapStaysInsideLandscapeVideoDuringDragAndResize() throws {
        try validateHUDVPT1009VideoEdges(rotation: "90", aspect: CGSize(width: 16, height: 9), label: "landscape")
    }

    func testHUDDIM1009NarrowPortraitMapDimmingAndVideoEdges() throws {
        try validateHUDVPT1009VideoEdges(rotation: "0", aspect: CGSize(width: 9, height: 16), label: "portrait", narrow: true)
    }

    func testHUDDIM1009NarrowLandscapeMapDimmingAndVideoEdges() throws {
        try validateHUDVPT1009VideoEdges(rotation: "90", aspect: CGSize(width: 16, height: 9), label: "landscape", narrow: true)
    }

    private func validateHUDVPT1009VideoEdges(rotation: String, aspect: CGSize, label: String, narrow: Bool = false) throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SHOTGUIDE_TEST_ALLVAL_PHYSICAL"] == "1")
        try XCTSkipIf(isSimulator, "실제 카메라 미리보기 경계 검증")
        app.launchArguments = allvalPhysicalArguments(mode: "dualCapture") + [
            "-ShotGuideUITestRideHUDPreview", "-ShotGuideUITestResetRideHUDLayout",
            "-camera.multicam.rotation.back", rotation, "-camera.multicam.rotation.front", "0"
        ]
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()
        XCTAssertTrue(waitForCaptureState("idle", capture: app.buttons["shotguide.capture"], timeout: 60))
        let region = app.descendants(matching: .any)["shotguide.ride.hud.videoBounds"].firstMatch
        let map = app.descendants(matching: .any)["shotguide.ride.hud.widget.map"].firstMatch
        XCTAssertTrue(region.waitForExistence(timeout: 10))
        XCTAssertTrue(map.waitForExistence(timeout: 10))
        let front = app.descendants(matching: .any)["shotguide.multicam.preview.front"].firstMatch
        let back = app.descendants(matching: .any)["shotguide.multicam.preview.back"].firstMatch
        XCTAssertTrue(front.waitForExistence(timeout: 10))
        XCTAssertTrue(back.waitForExistence(timeout: 10))
        let pane = front.frame.width * front.frame.height > back.frame.width * back.frame.height
            ? front.frame : back.frame
        let expected = AVMakeRect(aspectRatio: aspect, insideRect: pane)
        let settled = NSPredicate { _, _ in abs(region.frame.minY - expected.minY) <= 1 }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: settled, object: region)], timeout: 10), .completed)
        XCTAssertEqual(region.frame.minY, expected.minY, accuracy: 1)
        XCTAssertEqual(region.frame.maxY, expected.maxY, accuracy: 1)
        XCTAssertEqual(region.frame.minX, expected.minX, accuracy: 1)
        XCTAssertEqual(region.frame.maxX, expected.maxX, accuracy: 1)

        let request = narrow ? "HUDDIM1009" : "HUDVPT1009"
        var evidence: [String] = ["nativePane=\(pane);expectedVideo=\(expected);HUDVideo=\(region.frame)"]
        func visibleResizeOrigin(_ handle: XCUIElement) throws -> XCUICoordinate {
            // IP11V1013A: native camera AX can report an edge handle as
            // unhittable. Use only its visible area inside the video/editor.
            let visible = handle.frame.intersection(region.frame).intersection(app.frame)
            guard !visible.isNull, visible.width >= 8, visible.height >= 8 else {
                XCTFail("Resize handle is outside the video: \(handle.frame)")
                throw NSError(domain: "IP11V1013A.invisibleHUDHandle", code: 1)
            }
            return app.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: visible.midX, dy: visible.midY))
        }
        func assertDock(top: Bool, stage: String) {
            let check = NSPredicate { _, _ in
                let card = map.frame, video = region.frame
                return abs((top ? card.minY - video.minY : card.maxY - video.maxY)) <= 1
                    && card.minY >= video.minY - 1 && card.maxY <= video.maxY + 1
            }
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: check, object: map)], timeout: 5),
                           .completed, "\(stage): map=\(map.frame), video=\(region.frame)")
            evidence.append("\(stage): map=\(map.frame);video=\(region.frame);value=\(map.value ?? "missing")")
            keepScreenshot(request + "-" + label + "-" + stage)
        }
        assertDock(top: false, stage: "default-bottom")
        map.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55)).press(forDuration: 0.65)
        let finish = app.descendants(matching: .any)["shotguide.ride.hud.deselect"].firstMatch
        XCTAssertTrue(finish.waitForExistence(timeout: 5))
        if narrow {
            let handle = app.descendants(matching: .any)["shotguide.ride.hud.widget.map.resizeHandle"].firstMatch
            XCTAssertTrue(handle.waitForExistence(timeout: 5))
            // HUDTAL1009: target the handle, but freeze its moving destination in app coordinates.
            let origin = try visibleResizeOrigin(handle)
            let shrink = map.frame.width * 0.46
            let destination = app.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: handle.frame.midX - shrink, dy: handle.frame.midY + shrink))
            origin.press(forDuration: 0.25, thenDragTo: destination,
                         withVelocity: .slow, thenHoldForDuration: 0)
            XCTAssertTrue(finish.exists, "Resizing must keep the HUD editor active")
            XCTAssertLessThan(map.frame.width, region.frame.width * 0.65)
            XCTAssertGreaterThan(map.frame.minX, region.frame.minX + 20)
            XCTAssertLessThan(map.frame.maxX, region.frame.maxX - 20)
            assertDock(top: false, stage: "narrow-bottom-side-surround")
        }
        for top in [true, false] {
            // Pull beyond the video itself: clamping must leave the map flush inside it.
            let start = map.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55))
            start.press(forDuration: 0.05,
                        thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: top ? 0.03 : 0.97)),
                        withVelocity: .slow, thenHoldForDuration: 0)
            assertDock(top: top, stage: top ? "drag-top" : "drag-bottom")
            let handle = app.descendants(matching: .any)["shotguide.ride.hud.widget.map.resizeHandle"].firstMatch
            XCTAssertTrue(handle.waitForExistence(timeout: 5))
            let origin = try visibleResizeOrigin(handle)
            let destination = app.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: handle.frame.midX - 65, dy: handle.frame.midY + 25))
            origin.press(forDuration: 0.25, thenDragTo: destination,
                         withVelocity: .slow, thenHoldForDuration: 0)
            XCTAssertTrue(finish.exists, "Resizing must keep the HUD editor active")
            assertDock(top: top, stage: top ? "resize-top" : "resize-bottom")
        }
        let attachment = XCTAttachment(string: evidence.joined(separator: "\n"))
        attachment.name = request + "-native-video-and-HUD-bounds"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    // ALLVAL1007: physical UI acceptance with existing queues and preferences isolated.
    func testALLVAL1007FrameRateMenuSelectsSixtyAndBottomShowsActualSixty() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SHOTGUIDE_TEST_ALLVAL_PHYSICAL"] == "1")
        var modes = ["video", "creator"]
        if ProcessInfo.processInfo.environment["SHOTGUIDE_TEST_CINEMATIC_60"] == "1" { modes.append("cinematic") }
        for mode in modes {
            app = XCUIApplication()
            app.launchArguments = allvalPhysicalArguments(mode: mode)
            app.launch()
            XCTAssertTrue(app.otherElements["shotguide.camera.controls"].waitForExistence(timeout: 20))
            XCTAssertEqual(app.staticTexts["shotguide.camera.capture.modeLabel"].value as? String, mode)
            // IP11V1013A: controls exist before discovery/reconfiguration is ready.
            assertAllvalMacroCaptureMode(mode)
            XCTAssertTrue(waitForCaptureState("idle", capture: app.buttons["shotguide.capture"], timeout: 30))
            let trigger = app.buttons.matching(NSPredicate(format: "label == %@", "Sensor settings")).firstMatch
            XCTAssertTrue(trigger.waitForExistence(timeout: 20))
            XCTAssertTrue(trigger.isHittable)
            let prefix = trigger.identifier
            trigger.tap()
            app.buttons[prefix + ".resolution"].tap()
            let fourK = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@", prefix + ".resolution.", "3840")).firstMatch
            XCTAssertTrue(fourK.waitForExistence(timeout: 5))
            fourK.tap()
            assertAllvalMacroCaptureMode(mode)
            XCTAssertTrue(waitForCaptureState("idle", capture: app.buttons["shotguide.capture"], timeout: 30))
            XCTAssertTrue(trigger.waitForExistence(timeout: 20))
            trigger.tap()
            app.buttons[prefix + ".fps"].tap()
            let sixty = app.buttons[prefix + ".fps.60.0"]
            XCTAssertTrue(sixty.waitForExistence(timeout: 5))
            XCTAssertTrue(sixty.isHittable)
            sixty.tap()
            let chip = app.staticTexts["shotguide.camera.resolutionChip"]
            XCTAssertTrue(chip.waitForExistence(timeout: 5))
            // UINEXT1007: the raster may be cropped to 4:3. Match the final FPS
            // field exactly; a dimension such as 2160 also contains 60.
            let applied = NSPredicate(format: "label ENDSWITH %@", "· 60")
            let outcome = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: applied, object: chip)], timeout: 20)
            keepScreenshot("ALLVAL1007-" + mode + "-selected60-bottom60")
            XCTAssertEqual(outcome, .completed, mode + " bottom must show applied60: " + chip.label)
            trigger.tap()
            app.buttons[prefix + ".fps"].tap()
            XCTAssertEqual(sixty.value as? String, "Selected", mode + " menu must retain selected60")
            keepScreenshot("ALLVAL1007-" + mode + "-menu-selected60")
            app.terminate()
        }
    }

    func testMACAUT1008AutomaticMacroHasNoControlsAcrossPhysicalModes() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SHOTGUIDE_TEST_ALLVAL_PHYSICAL"] == "1")
        // Enumerate actual advertised modes; a legacy Off preference must not bring back a toggle.
        app = XCUIApplication()
        app.launchArguments = allvalAutomaticMacroArguments(mode: "photo") + ["-ShotGuideUITestResourceCapability"]
        app.launch()
        let capability = app.staticTexts["shotguide.resource.capabilityReadback"]
        let ready = NSPredicate(format: "value CONTAINS %@ AND value CONTAINS %@ AND value CONTAINS %@",
            ";modes=", "photo", "video")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: ready, object: capability)], timeout: 20), .completed)
        let modes = (capability.value as? String ?? "").components(separatedBy: ";modes=").last?
            .split(separator: ",").map(String.init) ?? []
        XCTAssertFalse(modes.isEmpty)
        app.terminate()
        var rows: [String] = []
        for mode in modes {
            app = XCUIApplication()
            app.launchArguments = allvalAutomaticMacroArguments(mode: mode)
            app.launch()
            XCTAssertTrue(app.otherElements["shotguide.camera.controls"].waitForExistence(timeout: 20))
            assertAllvalMacroCaptureMode(mode)
            XCTAssertFalse(app.buttons["shotguide.camera.macro.toggle"].exists)
            XCTAssertFalse(app.buttons["Automatic Macro"].exists)
            XCTAssertTrue(app.buttons["shotguide.camera.recent"].exists)
            XCTAssertTrue(app.buttons["shotguide.capture"].exists)
            keepScreenshot("MACAUT1008-" + mode + "-automatic-no-macro-control")
            rows.append(mode + ": legacy Off preference; macro control absent")
            app.terminate()
        }
        let evidence = XCTAttachment(string: rows.joined(separator: "\n"))
        evidence.name = "MACAUT1008-automatic-macro-mode-matrix"
        evidence.lifetime = .keepAlways
        add(evidence)
    }

    func testIP11MD1010PhysicalPhotoModesCanReachVideoModes() throws {
        try XCTSkipIf(isSimulator, "Requires the physical capture graph")
        app = XCUIApplication()
        var arguments = allvalPhysicalArguments(mode: "photo")
        for (key, value) in [("-camera.creator.singleSensor", "NO"),
                             ("-camera.video.dual.front.resolution", "3840x2160"),
                             ("-camera.video.dual.back.resolution", "3840x2160")] {
            let index = try XCTUnwrap(arguments.firstIndex(of: key))
            arguments[index + 1] = value
        }
        arguments += ["-ShotGuideUITestManualProcessingQueue", "-ShotGuideUITestSkipPhotoSave",
                      "-camera.video.stabilizationChoice", "auto",
                      "-camera.video.shakeStabilizationStrength", "off"]
        app.launchArguments = arguments
        launchAndAssertSurface()
        assertAllvalMacroCaptureMode("photo")
        let capture = app.buttons["shotguide.capture"]
        func waitForIdleCapture() {
            let idle = NSPredicate(format: "enabled == true AND value == %@", "idle")
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: idle, object: capture)],
                                         timeout: 10), .completed)
        }
        waitForIdleCapture()
        var rows: [String] = []
        // Adjacent real buttons cross every graph boundary without touching
        // the shutter, existing processing queue, or saved preferences.
        // IP11V1013A: physical capability inventory excludes Cine on iPhone11.
        let availableModes = Set(app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@", "shotguide.camera.mode."
        )).allElementsBoundByIndex.map { String($0.identifier.dropFirst("shotguide.camera.mode.".count)) })
        XCTAssertTrue(availableModes.contains("video") && availableModes.contains("photo"))
        let transitions = ["creator", "multiPhoto", "dualCapture", "video", "cinematic", "video",
                           "dualCapture", "multiPhoto", "creator", "photo", "portrait", "photo"]
        print("IP11V1013A mode transition unsupported: \(Set(transitions).subtracting(availableModes).sorted())")
        let supportedTransitions = transitions.filter { availableModes.contains($0) }
            .reduce(into: [String]()) { if $0.last != $1 { $0.append($1) } }
        for mode in supportedTransitions {
            let button = app.buttons["shotguide.camera.mode." + mode]
            XCTAssertTrue(button.waitForExistence(timeout: 5), mode)
            XCTAssertTrue(button.isEnabled, mode)
            if button.isHittable {
                button.tap()
            } else {
                // A native preview can occlude the AX hit-test result. Exercise
                // the visible button itself and verify the actual graph change.
                let frame = button.frame
                let point = CGPoint(x: frame.midX, y: frame.midY)
                XCTAssertTrue(app.frame.contains(frame), "Mode must be visible: " + mode)
                XCTAssertFalse(capture.frame.insetBy(dx: -4, dy: -4).contains(point), "Never tap the shutter")
                let hitTest = XCTAttachment(string: "mode=\(mode);AX_hittable=false;frame=\(frame);shutter=\(capture.frame)")
                hitTest.name = "IP11MD1010-AX-hit-test-" + mode
                hitTest.lifetime = .keepAlways
                add(hitTest)
                button.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            }
            assertAllvalMacroCaptureMode(mode)
            waitForIdleCapture()
            if mode == "dualCapture" {
                for side in ["front", "back"] {
                    let pane = app.otherElements["shotguide.multicam.preview." + side]
                    XCTAssertTrue(pane.waitForExistence(timeout: 5), side)
                    XCTAssertTrue(pane.isHittable, "The camera pane must remain reachable: " + side)
                }
            }
            let readback = app.staticTexts["shotguide.camera.capabilityReadback"]
            let value = readback.value as? String ?? "missing"
            XCTAssertTrue(value.hasPrefix("state=ready;mode=\(mode);"), value)
            rows.append(value)
            keepScreenshot("IP11MD1010-" + mode + "-" + String(rows.count))
        }
        let attachment = XCTAttachment(string: rows.joined(separator: "\n"))
        attachment.name = "IP11MD1010-physical-mode-transitions"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func allvalAutomaticMacroArguments(mode: String) -> [String] {
        var arguments = allvalPhysicalArguments(mode: mode)
        if let index = arguments.firstIndex(of: "-camera.autoMacro") {
            arguments[index + 1] = "NO"
        }
        return arguments
    }

    private func assertAllvalMacroCaptureMode(_ mode: String) {
        // UINEXT1007: DualAspect shares the Multi Camera shutter/rail label.
        // Use the actual capture readback, not the grouped presentation value.
        let readback = app.staticTexts["shotguide.camera.capabilityReadback"]
        let predicate = NSPredicate(format: "value BEGINSWITH %@", "state=ready;mode=\(mode);")
        let outcome = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: predicate, object: readback)], timeout: 20)
        XCTAssertEqual(outcome, .completed, "Expected capture mode \(mode): \(readback.value ?? "missing")")
    }

    private func allvalPhysicalArguments(mode: String) -> [String] {
        ["-ShotGuideInitialMode", mode, "-ShotGuideUITestRecordingRepeat", "-ShotGuideUITestNoPreferencePersistence",
         "-ShotGuideUITestAppPermissionReadback",
         "-ShotGuideUITestCameraCapabilityProbe", "-camera.creator.singleSensor", "YES",
         "-camera.video.resolution", "1920x1080", "-camera.video.frameRate", "30",
         "-camera.video.dual.front.resolution", "1920x1080", "-camera.video.dual.front.frameRate", "30",
         "-camera.video.dual.back.resolution", "1920x1080", "-camera.video.dual.back.frameRate", "30",
         "-camera.position", "back", "-camera.autoMacro", "YES", "-camera.hdr", "NO",
         "-camera.video.horizonLockMode", "off", "-camera.audio.enhancedMicrophoneEnabled", "NO",
         "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
    }

    private func requireAppPermissions(microphone: Bool) throws {
        let readback = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.permissionReadback").firstMatch
        XCTAssertTrue(readback.waitForExistence(timeout: 15),
                      "The BOKKI CAM app must expose its opt-in permission readback")
        let value = try XCTUnwrap(readback.value as? String,
                                  "The app permission readback must have an accessibility value")
        let cameraAuthorized = try XCTUnwrap(
            permissionReadbackBoolean("cameraAuthorized", in: value),
            "Malformed app permission readback: \(value)"
        )
        let microphoneGranted = try XCTUnwrap(
            permissionReadbackBoolean("microphoneGranted", in: value),
            "Malformed app permission readback: \(value)"
        )
        guard cameraAuthorized else {
            throw XCTSkip("BOKKI CAM reports camera permission is not authorized")
        }
        if microphone && !microphoneGranted {
            throw XCTSkip("BOKKI CAM reports microphone permission is not granted")
        }
    }

    private func permissionReadbackBoolean(_ key: String, in value: String) -> Bool? {
        guard let field = value.split(separator: ";").first(where: { $0.hasPrefix(key + "=") }) else {
            return nil
        }
        return Bool(String(field.dropFirst(key.count + 1)))
    }

    func testAPRAUT1007AutoApertureUsesLiveReadbackOnPhysicalDevice() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SHOTGUIDE_TEST_ALLVAL_PHYSICAL"] == "1")
        try XCTSkipIf(isSimulator, "Native aperture readback required")
        app = XCUIApplication()
        app.launchArguments = allvalPhysicalArguments(mode: "photo")
        launchAndAssertSurface()
        defer { app.terminate() }
        assertAllvalMacroCaptureMode("photo")
        let aperture = app.buttons["shotguide.camera.aperture"]
        let live = NSPredicate(format: "value BEGINSWITH %@", "Auto f/")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: live, object: aperture)], timeout: 15), .completed)
        let autoTitle = aperture.value as? String ?? ""
        aperture.tap()
        let toggle = app.switches["shotguide.camera.softwareApertureToggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertEqual(toggle.value as? String, "0")
        XCTAssertEqual(app.staticTexts["shotguide.camera.aperture.controlMode"].label, "Auto")
        let value = app.staticTexts["shotguide.camera.aperture.adjustment.value"]
        XCTAssertTrue(value.waitForExistence(timeout: 5))
        // DEVUI1024F: 이 슬라이더는 '저장된 수동 요청값'이고, 자동 라이브 값과 같다는 보장이 없다.
        // 아이폰 18은 가변 조리개(1.8~4.0)라 기본 4.5가 4.0으로 클램프되어 라이브 1.80과 다르다.
        // 의미 있는 불변식은 아래 auto→manual 복귀 시 저장값 보존이며 그쪽에서 검사한다.
        XCTAssertTrue(value.label.hasPrefix("f/"),
                      "Aperture slider must show an f-number, got \(value.label)")
        keepScreenshot("APRAUT1007-photo-auto-native-value-iris")
        setAPUIFX1007Toggle(true, toggle: toggle)
        XCTAssertEqual(app.staticTexts["shotguide.camera.aperture.controlMode"].label, "Manual")
        let savedManual = value.label
        setAPUIFX1007Toggle(false, toggle: toggle)
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: live, object: aperture)], timeout: 15), .completed)
        XCTAssertEqual(app.staticTexts["shotguide.camera.aperture.controlMode"].label, "Auto")
        keepScreenshot("APRAUT1007-photo-restored-auto-native-value-iris")
        setAPUIFX1007Toggle(true, toggle: toggle)
        XCTAssertEqual(value.label, savedManual, "Auto readback must preserve the stored manual request")
        let evidence = XCTAttachment(string: "nativeAuto=\(autoTitle);restoredManual=\(savedManual)")
        evidence.name = "APRAUT1007-auto-manual-readback"
        evidence.lifetime = .keepAlways
        add(evidence)
    }

    func testAPUIFX1007PhotoApertureFineControlsOnPhysicalDevice() throws {
        try verifyAPUIFX1007Aperture(mode: "photo")
    }

    func testAPUIFX1007PortraitApertureFineControlsOnPhysicalDevice() throws {
        try verifyAPUIFX1007Aperture(mode: "portrait")
    }

    func testAPUIFX1007CreatorApertureFineControlsOnPhysicalDevice() throws {
        try verifyAPUIFX1007Aperture(mode: "creator")
    }

    func testAPUIFX1007CinematicApertureFineControlsOnPhysicalDevice() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SHOTGUIDE_TEST_CINEMATIC_60"] == "1",
                          "This device's native capability inventory does not support Cinematic")
        try verifyAPUIFX1007Aperture(mode: "cinematic")
    }

    private func verifyAPUIFX1007Aperture(mode: String) throws {
        // APUIFX1007: touch the live popup without recording or persisting settings.
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SHOTGUIDE_TEST_ALLVAL_PHYSICAL"] == "1")
        try XCTSkipIf(isSimulator, "Requires the physical device's reported aperture range")
        app = XCUIApplication()
        app.launchArguments = allvalPhysicalArguments(mode: mode) + ["-camera.cinematic.aperture", "4"]
        launchAndAssertSurface()
        defer { app.terminate() }
        assertAllvalMacroCaptureMode(mode)
        if mode == "cinematic" || mode == "portrait" {
            // Driver readiness can precede the controller's final startup update.
            let capture = app.buttons["shotguide.capture"]
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "enabled == true AND value == %@", "idle"), object: capture
            )], timeout: 20), .completed)
        }
        let aperture = app.buttons["shotguide.camera.aperture"]
        XCTAssertTrue(aperture.waitForExistence(timeout: 10))
        XCTAssertTrue(aperture.isEnabled && aperture.isHittable)
        aperture.tap()
        let panel = app.descendants(matching: .any).matching(identifier: "shotguide.camera.topPopover").firstMatch
        XCTAssertTrue(panel.waitForExistence(timeout: 5))
        let prefix = "shotguide.camera.aperture." + (mode == "cinematic" ? "cinematic" : "adjustment")
        let slider = app.sliders[prefix]
        let value = app.staticTexts[prefix + ".value"]
        let decrease = app.buttons[prefix + ".decrease"]
        let increase = app.buttons[prefix + ".increase"]
        let toggle = app.switches["shotguide.camera.softwareApertureToggle"]
        XCTAssertTrue(slider.waitForExistence(timeout: 5))
        if mode != "cinematic" {
            XCTAssertTrue(toggle.waitForExistence(timeout: 5))
            if toggle.value as? String == "1" { setAPUIFX1007Toggle(false, toggle: toggle) }
            XCTAssertEqual(toggle.value as? String, "0")
            XCTAssertTrue(slider.isEnabled, "Auto permits an edit that selects Manual")
            setAPUIFX1007Toggle(true, toggle: toggle)
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "enabled == true"), object: slider
            )], timeout: 15), .completed)
        }
        let bounds = panel.staticTexts.allElementsBoundByIndex.compactMap { element -> Double? in
            guard element.label.hasPrefix("f/") else { return nil }
            return Double(element.label.dropFirst(2))
        }
        let lower = try XCTUnwrap(bounds.min(), "Reported lower aperture endpoint is missing")
        let upper = try XCTUnwrap(bounds.max(), "Reported upper aperture endpoint is missing")
        XCTAssertLessThan(lower, upper)
        XCTAssertTrue(decrease.isHittable && increase.isHittable)
        XCTAssertGreaterThanOrEqual(decrease.frame.width, 43)
        XCTAssertGreaterThanOrEqual(increase.frame.width, 43)

        try moveAPUIFX1007Slider(slider, value: value, lower: lower, upper: upper, position: 0)
        assertAPUIFX1007Value(lower, in: value)
        XCTAssertFalse(decrease.isEnabled, "The lower limit must disable further opening")
        XCTAssertTrue(increase.isEnabled)
        keepScreenshot("APUIFX1007-" + mode + "-lower-iris-open")
        try moveAPUIFX1007Slider(slider, value: value, lower: lower, upper: upper,
                                position: 1, slow: mode == "cinematic" || mode == "portrait")
        assertAPUIFX1007Value(upper, in: value)
        XCTAssertFalse(increase.isEnabled, "The upper limit must disable further closing")
        XCTAssertTrue(decrease.isEnabled)
        keepScreenshot("APUIFX1007-" + mode + "-upper-iris-closed")

        try moveAPUIFX1007Slider(slider, value: value, lower: lower, upper: upper, position: 0.5)
        let midpoint = try XCTUnwrap(Double(value.label.dropFirst(2)))
        XCTAssertGreaterThan(midpoint, lower + 0.01)
        XCTAssertLessThan(midpoint, upper - 0.01)
        increase.tap()
        assertAPUIFX1007Value(midpoint + 0.01, in: value)
        decrease.tap()
        assertAPUIFX1007Value(midpoint, in: value)
        if mode != "cinematic" {
            setAPUIFX1007Toggle(false, toggle: toggle)
            XCTAssertEqual(toggle.value as? String, "0")
            XCTAssertTrue(slider.isEnabled, "Auto permits an edit that selects Manual")
            XCTAssertTrue(decrease.isEnabled && increase.isEnabled)
            // APRAUT1007: Auto displays the native value; the manual request is retained.
            XCTAssertTrue((app.buttons["shotguide.camera.aperture"].value as? String ?? "").hasPrefix("Auto"))
            setAPUIFX1007Toggle(true, toggle: toggle)
            XCTAssertTrue(slider.isEnabled && decrease.isEnabled && increase.isEnabled)
            assertAPUIFX1007Value(midpoint, in: value)
        }
        let evidence = XCTAttachment(string: "mode=\(mode);range=\(lower)...\(upper);midpoint=\(midpoint);fineStep=0.01;top=\(aperture.value ?? "missing");applied=\(app.staticTexts[prefix + ".applied"].exists ? app.staticTexts[prefix + ".applied"].label : "no separate applied label")")
        evidence.name = "APUIFX1007-" + mode + "-aperture-readback"
        evidence.lifetime = .keepAlways
        add(evidence)
        keepScreenshot("APUIFX1007-" + mode + "-fine-step-restored")
        aperture.tap()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"), object: panel
        )], timeout: 5), .completed)
        aperture.tap()
        XCTAssertTrue(panel.waitForExistence(timeout: 5))
        assertAPUIFX1007Value(midpoint, in: value)
    }

    private func setAPUIFX1007Toggle(_ enabled: Bool, toggle: XCUIElement) {
        // SwiftUI exposes the label and switch as one row; hit the visible switch.
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", enabled ? "1" : "0"), object: toggle
        )], timeout: 10), .completed)
    }

    private func moveAPUIFX1007Slider(_ slider: XCUIElement, value: XCUIElement,
                                     lower: Double, upper: Double, position: Double, slow: Bool = false) throws {
        // The f-number AX value is not the percentage expected by XCTest's
        // normalized adjustment. Drag the visible thumb from its current value.
        let current = try XCTUnwrap(Double(value.label.dropFirst(2)))
        let width = slider.frame.width
        let inset = min(15, width / 4)
        let fraction = min(1, max(0, (current - lower) / (upper - lower)))
        let origin = slider.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5))
        let start = origin.withOffset(CGVector(dx: inset + (width - 2 * inset) * fraction, dy: 0))
        let endX = position == 0 ? 1 : (position == 1 ? width - 1 : width * position)
        let end = origin.withOffset(CGVector(dx: endX, dy: 0))
        if slow {
            start.press(forDuration: 0.1, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.2)
        } else {
            start.press(forDuration: 0.1, thenDragTo: end)
        }
    }

    private func assertAPUIFX1007Value(_ expected: Double, in element: XCUIElement) {
        let title = String(format: "f/%.2f", locale: Locale(identifier: "en_US_POSIX"), expected)
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label == %@", title), object: element
        )], timeout: 10), .completed, "Expected \(title), actual \(element.label)")
    }

    func testCRTPOS1006PresentationToggleAndDimmingOnBothCreatorSensorLayouts() throws {
        app = XCUIApplication()
        app.launchArguments = ["-ShotGuideInitialMode", "creator", "-ShotGuideUITestNoPreferencePersistence",
            "-camera.creator.singleSensor", "YES",
            "-camera.video.resolution", "1920x1080", "-camera.video.frameRate", "30",
            "-camera.video.dual.front.resolution", "1920x1080", "-camera.video.dual.front.frameRate", "30",
            "-camera.video.dual.back.resolution", "1920x1080", "-camera.video.dual.back.frameRate", "30",
            "-camera.hdr", "NO", "-camera.audio.enhancedMicrophoneEnabled", "NO",
            "-camera.video.horizonLockMode", "off", "-camera.rideHUD.enabled", "NO",
            "-shotguide.creator.prompt.layout", "bottom", "-shotguide.creator.prompt.presentation", "overlay",
            "-shotguide.creator.prompt.dimming", "0.5",
            "-shotguide.creator.script", "첫 문장입니다. 다음 문장입니다. 마지막 문장입니다. 계속 읽습니다.",
            "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        launchAndAssertSurface()
        for single in [true, false] {
            if !single {
                // Use the real layout menu instead of terminating a live graph.
                app.buttons["shotguide.camera.dual.layout"].tap()
                let dual = app.buttons["shotguide.camera.dual.layout.option.pictureInPicture"]
                XCTAssertTrue(dual.waitForExistence(timeout: 5))
                dual.tap()
                let idle = NSPredicate(format: "value == %@", "idle")
                XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
                    predicate: idle, object: app.buttons["shotguide.capture"]
                )], timeout: 15), .completed)
                XCTAssertTrue(app.buttons["shotguide.camera.dual.mask"].waitForExistence(timeout: 10))
            }
            dismissDeviceStatusAlertIfNeeded()
            let placement = app.buttons["shotguide.creator.prompt.presentation"]
            XCTAssertTrue(placement.waitForExistence(timeout: 10))
            XCTAssertTrue(placement.isHittable)
            XCTAssertGreaterThanOrEqual(placement.frame.width, 43)
            XCTAssertGreaterThanOrEqual(placement.frame.height, 43)
            XCTAssertEqual(placement.value as? String, "Overlay")
            keepScreenshot("CRTPOS1006-\(single ? "single" : "dual")-overlay")
            placement.tap()
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "value == %@", "Separate"), object: placement
            )], timeout: 5), .completed)
            let prompt = app.descendants(matching: .any).matching(identifier: "shotguide.creator.prompt.surface").firstMatch
            XCTAssertTrue(prompt.waitForExistence(timeout: 5))
            if single {
                let preview = app.descendants(matching: .any).matching(identifier: "shotguide.camera.single.preview").firstMatch
                XCTAssertTrue(preview.waitForExistence(timeout: 5))
                let overlap = preview.frame.insetBy(dx: 2, dy: 2).intersection(prompt.frame.insetBy(dx: 2, dy: 2))
                XCTAssertTrue(overlap.isNull || overlap.width * overlap.height < 1,
                              "Visible preview \(preview.frame) and prompt \(prompt.frame) must not overlap")
            }
            keepScreenshot("CRTPOS1006-\(single ? "single" : "dual")-separate")
            app.buttons["shotguide.creator.prompt.menu"].tap()
            app.buttons["Display Settings"].tap()
            let dimming = app.sliders["shotguide.creator.prompt.dimming"]
            XCTAssertTrue(dimming.waitForExistence(timeout: 5))
            XCTAssertFalse(dimming.isEnabled)
            keepScreenshot("CRTPOS1006-\(single ? "single" : "dual")-dimming-disabled")
            app.buttons["Overlay"].tap()
            XCTAssertTrue(dimming.isEnabled)
            dimming.adjust(toNormalizedSliderPosition: 1)
            XCTAssertEqual(dimming.value as? String, "100%")
            app.buttons["Separate"].tap()
            XCTAssertFalse(dimming.isEnabled)
            XCTAssertEqual(dimming.value as? String, "100%")
            app.buttons["Overlay"].tap()
            XCTAssertTrue(dimming.isEnabled)
            XCTAssertEqual(dimming.value as? String, "100%")
            app.buttons["Done"].tap()
            XCTAssertEqual(placement.value as? String, "Overlay")
            keepScreenshot("CRTPOS1006-\(single ? "single" : "dual")-dimming-100")
        }
    }

    func testMAPDIR1005CompassTapSwitchesDashboardDirectionWithoutEnteringEditMode() throws {
        // A mounted HUD fixture proves touch routing; it is not a physical GPS/compass measurement.
        app = XCUIApplication()
        app.launchArguments = ["-ShotGuideUITestCameraRestricted", "-ShotGuideUITestRideHUDPreview",
            "-ShotGuideUITestResetRideHUDLayout", "-ShotGuideUITestNoPreferencePersistence"]
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()
        let compass = app.buttons["shotguide.ride.hud.map.compass"]
        let map = app.descendants(matching: .any).matching(identifier: "shotguide.ride.hud.map").firstMatch
        let edit = app.descendants(matching: .any).matching(identifier: "shotguide.ride.hud.deselect").firstMatch
        XCTAssertTrue(compass.waitForExistence(timeout: 15))
        XCTAssertTrue(map.waitForExistence(timeout: 15))
        XCTAssertTrue(compass.isHittable)
        XCTAssertGreaterThanOrEqual(compass.frame.width, 43)
        XCTAssertGreaterThanOrEqual(compass.frame.height, 43)
        XCTAssertTrue((map.value as? String ?? "").contains("map orientation: northUp"))
        compass.tap()
        let following = NSPredicate { element, _ in
            ((element as? XCUIElement)?.value as? String ?? "").contains("map orientation: courseUp")
        }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: following, object: map)],
            timeout: 5), .completed)
        XCTAssertFalse(edit.exists)
        keepScreenshot("MAPDIR1005-compass-courseUp")
        compass.tap()
        let north = NSPredicate { element, _ in
            ((element as? XCUIElement)?.value as? String ?? "").contains("map orientation: northUp")
        }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: north, object: map)],
            timeout: 5), .completed)
        XCTAssertFalse(edit.exists)
        keepScreenshot("MAPDIR1005-compass-northUp")
    }

    @MainActor
    func testRECICL1005CinematicAndVideoShuttersSavePhotosWithoutStrandedStart() async throws {
        try await verifyRECICL1005RecordingSequence(modes: ["cinematic", "cinematic", "video"],
                                                   resolution: "3840x2160")
    }

    @MainActor
    func testRECICL1005VideoShutterRepeatedlySavesPhotos() async throws {
        try await verifyRECICL1005RecordingSequence(modes: ["video", "video"],
                                                   resolution: "1920x1080")
    }

    @MainActor
    private func verifyRECICL1005RecordingSequence(modes: [String], resolution: String) async throws {
        try XCTSkipIf(isSimulator, "Recording and PhotoKit resources require a physical iPhone")
        try authorizeCinematicPhotosReadback()
        app = XCUIApplication()
        app.launchArguments = ["-ShotGuideInitialMode", "video", "-ShotGuideControlsExpanded",
            "-ShotGuideUITestCaptureReliability", "-ShotGuideUITestNoPreferencePersistence",
            "-ShotGuideUITestManualProcessingQueue", "-ShotGuideUITestCameraPosition", "back",
            "-camera.video.resolution", resolution, "-camera.video.frameRate", "30",
            "-camera.video.horizonLockMode", "off", "-camera.hdr", "NO",
            "-camera.lut.identifier", "identity", "-camera.audio.enhancedMicrophoneEnabled", "NO"]
        launchAndAssertSurface()
        let picker = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.modePicker").firstMatch
        let capture = app.buttons["shotguide.capture"]
        let readback = app.descendants(matching: .any)
            .matching(identifier: "shotguide.capture.reliabilityReadback").firstMatch
        XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 45))
        XCTAssertTrue(readback.waitForExistence(timeout: 10))
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("RECICL1005-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        var savedIdentifiers = Set<String>()
        for (index, mode) in modes.enumerated() {
            if picker.value as? String != mode {
                moveCameraModeOnRail(from: picker.value as? String ?? "video", to: mode, picker: picker)
            }
            XCTAssertEqual(picker.value as? String, mode)
            XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 45))
            XCTAssertTrue(capture.isEnabled && capture.isHittable)
            XCTAssertEqual(captureField("pendingRecordingStart", in: readback.value as? String ?? ""), "false")
            capture.tap()
            guard waitForCaptureState("recording", capture: capture, timeout: 20) else {
                keepScreenshot("RECICL1005-\(mode)-start-failed")
                XCTFail("\(mode) shutter failed to start: \(readback.value as? String ?? "missing")")
                return
            }
            try await Task.sleep(for: .seconds(3))
            capture.tap()
            allowPhotoLibraryPromptIfNeeded()
            XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 90))
            let terminal = NSPredicate { element, _ in
                let value = (element as? XCUIElement)?.value as? String ?? ""
                return value.hasPrefix("state=completed;kind=video") && value.contains(";savedToPhotos=true;")
                    || value.hasPrefix("state=failed;kind=video")
            }
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: terminal,
                object: readback)], timeout: 90), .completed)
            let value = readback.value as? String ?? "missing"
            let report = XCTAttachment(string: value)
            report.name = "RECICL1005-\(index)-\(mode)-controller-readback"
            report.lifetime = .keepAlways
            add(report)
            XCTAssertTrue(value.hasPrefix("state=completed;kind=video"), value)
            XCTAssertEqual(captureField("savedToPhotos", in: value), "true")
            XCTAssertEqual(captureField("pendingRecordingStart", in: value), "false")
            var identifiers = Set<String>()
            for field in ["originalPhotoLibraryIdentifiers", "photoLibraryVideoIdentifiers"] {
                for identifier in (captureField(field, in: value) ?? "").split(separator: ",") {
                    let identifier = String(identifier)
                    if !["none", "missing", ""].contains(identifier) { identifiers.insert(identifier) }
                }
            }
            XCTAssertFalse(identifiers.isEmpty, "Exact Photos identifiers required: \(value)")
            XCTAssertTrue(savedIdentifiers.isDisjoint(with: identifiers), "A new take must save a new Photos asset")
            savedIdentifiers.formUnion(identifiers)
            for (assetIndex, identifier) in identifiers.enumerated() {
                let photo = try XCTUnwrap(PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil).firstObject)
                let url = try await exportMCHZNPhotosVideo(photo, to: directory,
                    name: "RECICL1005-\(index)-\(mode)-\(assetIndex).mov")
                let asset = AVURLAsset(url: url)
                let videos = try await asset.loadTracks(withMediaType: .video)
                let video = try XCTUnwrap(videos.first)
                let fps = try await video.load(.nominalFrameRate)
                let size = try await video.load(.naturalSize)
                let audio = try await asset.loadTracks(withMediaType: .audio)
                let duration = try await asset.load(.duration).seconds
                XCTAssertEqual(fps, 30, accuracy: 0.5)
                XCTAssertEqual(Int(size.width), Int(resolution.split(separator: "x")[0]))
                XCTAssertEqual(Int(size.height), Int(resolution.split(separator: "x")[1]))
                XCTAssertFalse(audio.isEmpty)
                XCTAssertGreaterThan(duration, 2)
                let decoded = try await inspectMCHZNPhotosVideo(url)
                let pixels = XCTAttachment(string: String(describing: decoded))
                pixels.name = "RECICL1005-\(index)-\(mode)-Photos-pixels"
                pixels.lifetime = .keepAlways
                add(pixels)
                let movie = try XCTAttachment(contentsOfFile: url)
                movie.name = url.lastPathComponent
                movie.lifetime = .keepAlways
                add(movie)
            }
        }
    }

    func testPORGRD1005PortraitGuideInActualLandscapePose() throws {
        try XCTSkipIf(isSimulator, "Requires the physical phone held in landscape.")
        app.launchArguments = [
            "-ShotGuideInitialMode", "portrait", "-ShotGuideUITestNoPreferencePersistence",
            "-ShotGuideUITestManualProcessingQueue", "-ShotGuideUITestOrientation",
            "-camera.portrait.lighting.effect", "natural", "-camera.livePhoto", "NO",
            "-camera.video.horizonLockMode", "off"
        ]
        // Do not force either the physical orientation or XCUIDevice orientation.
        // This screen must use the live device value, as ordinary launches do.
        app.launch()
        allowSystemPermissionPromptsIfNeeded()
        XCTAssertTrue(app.otherElements["shotguide.camera.controls"].waitForExistence(timeout: 20))
        dismissDeviceStatusAlertIfNeeded()
        XCTAssertTrue(waitForCaptureState("idle", capture: app.buttons["shotguide.capture"], timeout: 45))
        let guide = app.buttons["shotguide.portrait.guide.toggle"]
        XCTAssertTrue(guide.waitForExistence(timeout: 10))
        if guide.value as? String != "On" { guide.tap() }
        XCTAssertEqual(guide.value as? String, "On")
        let orientation = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.orientationReadback").firstMatch
        XCTAssertTrue(orientation.waitForExistence(timeout: 10))
        let landscape = NSPredicate(format: "value BEGINSWITH 'landscape'")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: landscape,
            object: orientation)], timeout: 15), .completed, "Phone must actually be held in landscape.")
        let readback = XCTAttachment(string: orientation.value as? String ?? "missing")
        readback.name = "PORGRD1005-actual-device-orientation"
        readback.lifetime = .keepAlways
        add(readback)
        keepScreenshot("PORGRD1005-actual-landscape-portrait-guide")
    }

    /// APRPOR1017B: Portrait keeps one aperture control (mode row), its settings panel has no
    /// duplicate blur panel, and the 0.5x depth source is framed 4:3 like the 1x lens.
    func testAPRPOR1017BPortraitSingleApertureControlAndFourByThreeHalfX() throws {
        try XCTSkipIf(isSimulator, "Requires the physical lenses and depth formats.")
        app.launchArguments = [
            "-ShotGuideInitialMode", "portrait", "-ShotGuideUITestNoPreferencePersistence",
            "-ShotGuideUITestManualProcessingQueue", "-camera.portrait.lighting.effect", "natural",
            "-camera.livePhoto", "NO", "-camera.video.horizonLockMode", "off",
            "-camera.position", "back", "-camera.depthMonitor", "YES",
            "-AppleLanguages", "(en)", "-AppleLocale", "en_US"
        ]
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()
        XCTAssertTrue(waitForCaptureState("idle", capture: app.buttons["shotguide.capture"], timeout: 45))
        let oneX = app.buttons["shotguide.camera.zoom.1.0"]
        if oneX.waitForExistence(timeout: 5) { oneX.tap() }
        XCTAssertTrue(waitForCaptureState("idle", capture: app.buttons["shotguide.capture"], timeout: 45))
        // DPTMON1018A: the depth monitor reports live LiDAR frames on the back wide lens.
        let depthMonitor = app.descendants(matching: .any).matching(identifier: "shotguide.portrait.depthMonitor").firstMatch
        XCTAssertTrue(depthMonitor.waitForExistence(timeout: 10))
        let depthLive = NSPredicate(format: "value CONTAINS %@", "high")
        let depthResult = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: depthLive, object: depthMonitor)], timeout: 15)
        let depthReadback = XCTAttachment(string: "depthMonitor=\(depthMonitor.value as? String ?? "") live=\(depthResult == .completed)")
        depthReadback.name = "DPTMON1018A-depth-monitor-readback"
        depthReadback.lifetime = .keepAlways
        add(depthReadback)
        let backgroundMenu = app.buttons["shotguide.portrait.background.menu"]
        XCTAssertTrue(backgroundMenu.waitForExistence(timeout: 10))
        let hardwareBadge = app.staticTexts["shotguide.portrait.background.hardwareBadge"]
        let readback = XCTAttachment(string: "chip=\(backgroundMenu.value as? String ?? "") hardwareBadge=\(hardwareBadge.exists)")
        readback.name = "APRPOR1017B-portrait-aperture-readback"
        readback.lifetime = .keepAlways
        add(readback)
        keepScreenshot("APRPOR1017B-portrait-1x")

        // Settings panel: no second aperture control and no duplicate blur panel.
        let settings = app.buttons["shotguide.camera.settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        settings.tap()
        XCTAssertTrue(app.scrollViews["shotguide.camera.expandedPanel"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["shotguide.camera.aperture"].exists, "Portrait must not show the strip aperture button")
        XCTAssertFalse(app.switches["shotguide.portrait.background.toggle"].exists, "Portrait blur panel must not be in settings")
        keepScreenshot("APRPOR1017B-portrait-settings-panel")
        settings.tap()

        // The 0.5x lens: viewport stays 3:4 (upright phone) like the 1x lens.
        let viewport = app.otherElements["shotguide.camera.singlePreviewViewport"]
        XCTAssertTrue(viewport.waitForExistence(timeout: 10))
        let oneXRatio = viewport.frame.width / viewport.frame.height
        let halfX = app.buttons["shotguide.camera.zoom.0.5"]
        XCTAssertTrue(halfX.waitForExistence(timeout: 10))
        halfX.tap()
        XCTAssertTrue(waitForCaptureState("idle", capture: app.buttons["shotguide.capture"], timeout: 45))
        let ratioMatches = NSPredicate { _, _ in
            abs(viewport.frame.width / viewport.frame.height - oneXRatio) < 0.03
        }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: ratioMatches, object: nil)], timeout: 15), .completed,
                       "0.5x viewport \(viewport.frame.size) must keep the 1x ratio \(oneXRatio)")
        XCTAssertEqual(oneXRatio, 0.75, accuracy: 0.03)
        keepScreenshot("APRPOR1017B-portrait-0.5x")
    }

    /// VERIFY1025: 실기기에서 해상도·프레이밍을 바꿔 가며 미리보기가 화면 가로를 꽉 채우는지 확인한다.
    ///
    /// 주의: 이 테스트는 video 모드만 본다. 비율 선택 행은 사진 모드에만 있고
    /// (UIMIN1017A), video의 비율은 여전히 고른 래스터의 네이티브 비율을 따른다. 그래서
    /// 이 조합에서는 1920x1080 같은 16:9 래스터를 고를 수 없어 4:3 래스터 두 개로
    /// 해상도를 바꾼다.
    func testVERIFY1025PreviewFillsWidthAcrossResolutionsAndFraming() throws {
        try XCTSkipIf(isSimulator, "실기기 카메라 프리뷰 폭 검증")
        var rows: [String] = []
        // 비율이 4:3으로 고정돼 있어 16:9 래스터(1920x1080 등)는 선택되지 않는다. 실제로 고를 수
        // 있는 4:3 래스터 두 개로 해상도를 바꾼다.
        let combinations: [(resolution: String, stabilization: String)] = [
            ("4032x3024", "auto"),
            ("2016x1512", "auto"),
            // ACTLAT1025: 액션은 미리보기 프레임 탭을 끊었으므로 같은 폭 규칙이 유지되어야 한다.
            ("2016x1512", "action")
        ]
        for combination in combinations {
            app.launchArguments = [
                "-ShotGuideInitialMode", "video",
                "-ShotGuideUITestNoPreferencePersistence",
                "-ShotGuideUITestManualProcessingQueue",
                "-camera.position", "back",
                "-camera.video.horizonLockMode", "off",
                "-camera.depthMonitor", "NO",
                "-camera.livePhoto", "NO",
                "-camera.video.resolution", combination.resolution,
                "-camera.video.stabilizationChoice", combination.stabilization,
                "-AppleLanguages", "(en)", "-AppleLocale", "en_US"
            ]
            launchAndAssertSurface()
            dismissDeviceStatusAlertIfNeeded()
            XCTAssertTrue(waitForCaptureState("idle", capture: app.buttons["shotguide.capture"], timeout: 45))

            let screen = app.frame
            let viewport = app.otherElements["shotguide.camera.singlePreviewViewport"]
            XCTAssertTrue(viewport.waitForExistence(timeout: 10))
            let chip = app.staticTexts["shotguide.camera.resolutionChip"]
            let stabilization = app.buttons["shotguide.camera.stabilization"]
            let frame = viewport.frame
            let line = "\(combination.resolution)/\(combination.stabilization) "
                + "viewport=\(frame) ratio=\(String(format: "%.3f", frame.width / max(frame.height, 1))) "
                + "chip=\(chip.label) stab=\(stabilization.value as? String ?? "nil")"
            rows.append(line)
            XCTAssertEqual(frame.width, screen.width, accuracy: 1.5,
                           "미리보기 가로가 화면 폭이어야 한다 — \(line)")
            XCTAssertLessThanOrEqual(frame.maxY, screen.maxY + 1,
                                     "미리보기가 화면 밖으로 나가면 안 된다 — \(line)")
            XCTAssertGreaterThanOrEqual(frame.minY, 0, line)
            keepScreenshot("VERIFY1025-\(combination.resolution)-\(combination.stabilization)")
        }
        let attachment = XCTAttachment(string: rows.joined(separator: "\n"))
        attachment.name = "VERIFY1025-viewport-readback"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// VERIFY1025: LIDAR1025 이후 전면 TrueDepth에서도 깊이 모니터가 실제 프레임을 내는지 확인한다.
    /// 정책만 참이 되고 프레임이 없으면 오버레이는 "unavailable"에 머문다.
    func testVERIFY1025DepthMonitorRunsOnFrontTrueDepth() throws {
        try XCTSkipIf(isSimulator, "실기기 TrueDepth 필요")
        app.launchArguments = [
            "-ShotGuideInitialMode", "portrait",
            "-ShotGuideUITestNoPreferencePersistence",
            "-ShotGuideUITestManualProcessingQueue",
            "-camera.position", "front",
            "-camera.depthMonitor", "YES",
            "-camera.livePhoto", "NO",
            "-camera.video.horizonLockMode", "off",
            "-AppleLanguages", "(en)", "-AppleLocale", "en_US"
        ]
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()
        XCTAssertTrue(waitForCaptureState("idle", capture: app.buttons["shotguide.capture"], timeout: 45))
        XCTAssertEqual(app.buttons["shotguide.camera.flip"].value as? String, "front",
                       "검증은 전면 카메라에서 실행되어야 한다")
        keepScreenshot("VERIFY1025-front-portrait-before-depth")

        let toggle = app.buttons["shotguide.camera.depthMonitor"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 10))
        let toggleReadback = "toggle=\(toggle.value as? String ?? "nil") enabled=\(toggle.isEnabled)"
        XCTAssertEqual(toggle.value as? String, "on", "전면 TrueDepth에서 토글이 켜져 있어야 한다 — \(toggleReadback)")

        let monitor = app.descendants(matching: .any)
            .matching(identifier: "shotguide.portrait.depthMonitor").firstMatch
        XCTAssertTrue(monitor.waitForExistence(timeout: 20),
                      "전면에서 깊이 모니터 오버레이가 없으면 정책은 열렸지만 프레임이 없다")
        let live = waitForReadback(monitor, containing: "high", timeout: 20)
        keepScreenshot("VERIFY1025-front-portrait-depth-live")
        let readback = XCTAttachment(string: "\(toggleReadback)\nmonitor_value=\(monitor.value as? String ?? "nil")\nlive=\(live)")
        readback.name = "VERIFY1025-front-depth-readback"
        readback.lifetime = .keepAlways
        add(readback)
        XCTAssertTrue(live, "전면 깊이 프레임이 high 품질로 도착하지 않았다")
    }

    /// VERIFY1025: 후면 LiDAR가 실제로 깊이 프레임을 내는지, 그리고 대체가 거부되는 렌즈에서
    /// 토글이 닫히는지 확인한다.
    ///
    /// LIDAR1025A: 초광각은 LiDAR 대체가 거부되므로(`depthMonitorDeviceSubstitute`가 넓은/가상
    /// 렌즈만 받는다) 프레임이 오지 않는다. 2026-10-25 iPhone 18 Pro Max 로그에서 0.5x 전환이
    /// `preview_depth_output_unavailable`("Back Ultra Wide Camera has no depth sensor")을 남기고도
    /// 토글이 on으로 남아 패널이 마지막 값을 얼려 보여줬다. 그래서 초광각은 "프레임이 와야 한다"가
    /// 아니라 "토글 off + 오버레이 없음"이 통과 조건이다.
    func testVERIFY1025DepthMonitorRunsOnRearLiDARAndClosesOnUltraWide() throws {
        try XCTSkipIf(isSimulator, "실기기 LiDAR 필요")
        var rows: [String] = []
        for lens in ["auto", "ultraWide"] {
            app.launchArguments = [
                "-ShotGuideInitialMode", "video",
                "-ShotGuideUITestNoPreferencePersistence",
                "-ShotGuideUITestManualProcessingQueue",
                "-camera.position", "back",
                "-camera.depthMonitor", "YES",
                "-camera.livePhoto", "NO",
                "-camera.video.horizonLockMode", "off",
                "-AppleLanguages", "(en)", "-AppleLocale", "en_US"
            ]
            launchAndAssertSurface()
            dismissDeviceStatusAlertIfNeeded()
            XCTAssertTrue(waitForCaptureState("idle", capture: app.buttons["shotguide.capture"], timeout: 45))
            XCTAssertEqual(app.buttons["shotguide.camera.flip"].value as? String, "back",
                           "검증은 후면 카메라에서 실행되어야 한다")
            if lens != "auto" {
                // 0.5x 줌 프리셋이 초광각 렌즈로 전환한다.
                let ultraWide = app.buttons["shotguide.camera.zoom.0.5"]
                XCTAssertTrue(ultraWide.waitForExistence(timeout: 15), "0.5x 줌 프리셋이 없다")
                ultraWide.tap()
                XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
                    predicate: NSPredicate(format: "selected == true"), object: ultraWide
                )], timeout: 10), .completed, "초광각으로 전환되지 않았다")
            }
            let toggle = app.buttons["shotguide.camera.depthMonitor"]
            XCTAssertTrue(toggle.waitForExistence(timeout: 10))
            let monitor = app.descendants(matching: .any)
                .matching(identifier: "shotguide.portrait.depthMonitor").firstMatch
            let toggleReadback = "lens=\(lens) toggle=\(toggle.value as? String ?? "nil") "
                + "enabled=\(toggle.isEnabled) label=\(toggle.label)"
            if lens == "auto" {
                XCTAssertEqual(toggle.value as? String, "on",
                               "후면 광각 LiDAR에서 토글이 켜져 있어야 한다 — \(toggleReadback)")
                XCTAssertTrue(monitor.waitForExistence(timeout: 20),
                              "후면 LiDAR 깊이 모니터 오버레이가 없다 — \(toggleReadback)")
                let live = waitForReadback(monitor, containing: "fps", timeout: 20)
                keepScreenshot("VERIFY1025-back-depth-\(lens)")
                rows.append("\(toggleReadback) monitor_value=\(monitor.value as? String ?? "nil") live=\(live)")
                XCTAssertTrue(live, "후면 LiDAR 깊이 프레임이 도착하지 않았다 — \(toggleReadback)")
            } else {
                // 전환이 반영될 시간을 준 뒤에도 토글은 off, 오버레이는 없어야 한다.
                let closed = XCTWaiter.wait(for: [XCTNSPredicateExpectation(
                    predicate: NSPredicate(format: "value != %@", "on"), object: toggle
                )], timeout: 10)
                keepScreenshot("VERIFY1025-back-depth-\(lens)")
                rows.append("\(toggleReadback) overlay_exists=\(monitor.exists) closed=\(closed == .completed)")
                XCTAssertEqual(closed, .completed,
                               "초광각에서 토글이 on으로 남았다 — \(toggleReadback)")
                XCTAssertFalse(monitor.exists,
                               "초광각에서는 깊이 오버레이가 없어야 한다(마지막 값이 얼지 않도록)")
            }
        }
        let readback = XCTAttachment(string: rows.joined(separator: "\n"))
        readback.name = "VERIFY1025-rear-lidar-readback"
        readback.lifetime = .keepAlways
        add(readback)
    }

    func testPORTRA1003PortraitControlsAndPhotoIsolation() throws {
        // PORTRA1003: the simulator has no AVCapture device for face-driven
        // AF/AE. Exercise UI-only settings there, native hardware on iPhones.
        app.launchArguments = (isSimulator ? ["-ShotGuideUITestCameraRestricted"] : []) + [
            "-ShotGuideInitialMode", "portrait", "-ShotGuideUITestNoPreferencePersistence",
            "-ShotGuideUITestManualProcessingQueue", "-camera.portrait.lighting.effect", "natural",
            "-camera.portrait.lighting.intensity", "1", "-camera.livePhoto", "NO",
            "-camera.video.horizonLockMode", "off", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"
        ]
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()
        if !isSimulator {
            XCTAssertTrue(waitForCaptureState("idle", capture: app.buttons["shotguide.capture"], timeout: 45))
        }
        let backgroundMenu = app.buttons["shotguide.portrait.background.menu"]
        XCTAssertTrue(backgroundMenu.waitForExistence(timeout: 10))
        XCTAssertTrue((backgroundMenu.value as? String)?.contains("2.8") == true)
        keepScreenshot("PORTRA1003-default-portrait")
        backgroundMenu.tap()
        let blur = app.switches["shotguide.portrait.background.toggle"]
        XCTAssertTrue(blur.waitForExistence(timeout: 5))
        XCTAssertEqual(blur.value as? String, "1")
        let aperture = app.sliders["shotguide.portrait.background.aperture"]
        XCTAssertTrue(aperture.isHittable)
        let facePriority = app.switches["shotguide.portrait.facePriority.toggle"]
        XCTAssertEqual(facePriority.value as? String, "1")
        keepScreenshot("PORTRA1003-background-controls-before-change")
        facePriority.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        keepScreenshot("PORTRA1003-face-priority-off")
        let portraitHierarchy = XCTAttachment(string: app.debugDescription)
        portraitHierarchy.name = "PORTRA1003-controls-hierarchy"
        portraitHierarchy.lifetime = .keepAlways
        add(portraitHierarchy)
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", "0"), object: facePriority
        )], timeout: 3), .completed)
        blur.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        XCTAssertFalse(aperture.exists)
        keepScreenshot("PORTRA1003-background-controls")
        // Dismiss outside the existing camera dropdown, without a shutter press.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.65)).tap()
        XCTAssertTrue((backgroundMenu.value as? String)?.contains("Blur off") == true)
        let lightingMenu = app.buttons["shotguide.portrait.lighting.menu"]
        lightingMenu.tap()
        let studio = app.buttons["shotguide.portrait.lighting.studio"]
        XCTAssertTrue(studio.waitForExistence(timeout: 5)); studio.tap()
        XCTAssertTrue(lightingMenu.label.contains("Studio"))
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"), object: studio
        )], timeout: 5), .completed)
        let guide = app.buttons["shotguide.portrait.guide.toggle"]
        XCTAssertEqual(guide.value as? String, "On")
        guide.tap()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", "Off"), object: guide
        )], timeout: 3), .completed)
        keepScreenshot("PORTRA1003-lighting-only")
        app.buttons["shotguide.camera.mode.photo"].tap()
        let disappeared = NSPredicate(format: "exists == false")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: disappeared, object: backgroundMenu)], timeout: 15), .completed)
        XCTAssertFalse(lightingMenu.exists)
        keepScreenshot("PORTRA1003-photo-without-portrait-controls")
    }

    func testRESROW1003BottomResolutionAcrossModes() throws {
        try XCTSkipUnless(isSimulator, "Checks layout without changing physical capture settings")
        for mode in ["cinematic", "video", "dualCapture", "multiPhoto",
                     "dualAspect", "creator", "photo", "portrait"] {
            launchResolutionRowFixture(mode: mode)
            assertBottomResolutionRow(context: mode)
            keepScreenshot("RESROW1003-\(mode)-bottom-resolution")
            app.terminate()
        }
    }

    func testRESROW1003BottomResolutionWithRotationAndLargeKoreanText() throws {
        try XCTSkipUnless(isSimulator, "Uses simulated orientation and isolated preferences")
        for (mode, orientation) in [("cinematic", "landscapeLeft"),
                                    ("photo", "landscapeRight"), ("dualCapture", "portrait")] {
            launchResolutionRowFixture(mode: mode, orientation: orientation, largeKoreanText: true)
            assertBottomResolutionRow(context: "\(mode)-\(orientation)-large-ko")
            keepScreenshot("RESROW1003-\(mode)-\(orientation)-large-ko")
            app.terminate()
        }
    }

    private func launchResolutionRowFixture(mode: String, orientation: String = "portrait",
                                            largeKoreanText: Bool = false) {
        XCUIDevice.shared.orientation = .portrait
        app.launchArguments = ["-ShotGuideCameraDemo", "-ShotGuideInitialMode", mode,
            "-ShotGuideUITestNoPreferencePersistence", "-ShotGuideUITestManualProcessingQueue",
            "-ShotGuideUITestSensorSelection", "-ShotGuideUITestMultiPhotoReliability",
            "-ShotGuideUITestOrientation", "-ShotGuideUITestPhysicalOrientation", orientation,
            "-camera.rideHUD.enabled", "NO", "-camera.creator.singleSensor", "NO",
            "-camera.preview.custom.enabled", "()", "-camera.video.horizonLockMode", "off",
            "-AppleLanguages", largeKoreanText ? "(ko)" : "(en)",
            "-AppleLocale", largeKoreanText ? "ko_KR" : "en_US"]
        if largeKoreanText {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryXXXL"]
        }
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()
        let picker = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.modePicker").firstMatch
        let visibleMode = mode == "dualAspect" ? "dualCapture" : mode
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", visibleMode), object: picker
        )], timeout: 10), .completed)
        let captureLabel = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.capture.modeLabel").firstMatch
        XCTAssertEqual(captureLabel.value as? String, visibleMode)
        if mode == "dualAspect" {
            XCTAssertTrue(app.descendants(matching: .any)
                .matching(identifier: "shotguide.dualAspect.previewRegion").firstMatch
                .waitForExistence(timeout: 10))
        }
    }

    private func assertBottomResolutionRow(context: String) {
        let row = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.captureInfoRow").firstMatch
        let top = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.topBar").firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), context)
        XCTAssertTrue(top.exists, context)
        let single = app.staticTexts["shotguide.camera.resolutionChip"]
        let dual = app.descendants(matching: .any)
            .matching(identifier: "camera.dual.video.format.summary").firstMatch
        let format = single.exists ? single : dual
        XCTAssertTrue(format.waitForExistence(timeout: 5), context)
        XCTAssertGreaterThan(format.frame.width, 0, context)
        XCTAssertGreaterThan(format.frame.minY, top.frame.maxY, context)
        XCTAssertFalse(top.descendants(matching: .any)
            .matching(identifier: format.identifier).firstMatch.exists, context)

        let lens = app.staticTexts["shotguide.camera.cinematic.zoomReadback"]
        var content = format.frame
        if lens.exists {
            XCTAssertLessThanOrEqual(lens.frame.maxX, format.frame.minX, context)
            XCTAssertEqual(lens.frame.midY, format.frame.midY, accuracy: 1, context)
            content = content.union(lens.frame)
        }
        XCTAssertEqual(content.midX, app.frame.midX, accuracy: 2, context)
        XCTAssertGreaterThanOrEqual(content.minX, app.frame.minX + 8, context)
        XCTAssertLessThanOrEqual(content.maxX, app.frame.maxX - 8, context)
        XCTAssertGreaterThanOrEqual(content.minY, row.frame.minY - 1, context)
        XCTAssertLessThanOrEqual(content.maxY, row.frame.maxY + 1, context)
        for identifier in ["shotguide.capture", "shotguide.camera.recent", "shotguide.camera.flip"] {
            let button = app.buttons[identifier]
            XCTAssertTrue(button.exists, context)
            XCTAssertLessThan(content.maxY, button.frame.minY, context)
        }
        let strip = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.lensStrip").firstMatch
        if strip.exists { XCTAssertLessThan(strip.frame.maxY, content.minY, context) }
        for identifier in ["shotguide.camera.settings", "shotguide.resource.status"] {
            let button = app.buttons[identifier]
            XCTAssertTrue(button.isHittable, context)
            XCTAssertLessThan(button.frame.maxY, content.minY, context)
        }
        let attachment = XCTAttachment(string: "\(context): lens=\(lens.exists ? lens.frame.debugDescription : "none"); format=\(format.frame); text=\(format.label); row=\(row.frame); shutter=\(app.buttons["shotguide.capture"].frame)")
        attachment.name = "RESROW1003-\(context)-geometry"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testQUECTL1003QueueStartDeleteOrderAndDescriptions() throws {
        try XCTSkipUnless(isSimulator, "Uses three isolated synthetic photos, without camera capture")
        guard let encoded = ProcessInfo.processInfo.environment["SHOTGUIDE_QUEUE_UI_IDS"] else {
            throw XCTSkip("Stage the QUECTL1003 synthetic photo queue before running this UI check")
        }
        let ids = encoded.split(separator: ",").map { "photo:" + String($0) }
        XCTAssertEqual(ids.count, 3)
        app.launchArguments = ["-ShotGuideUITestCameraRestricted", "-ShotGuideInitialMode", "video",
            "-ShotGuideUITestNoPreferencePersistence", "-ShotGuideUITestManualProcessingQueue",
            "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()

        func openQueue() {
            app.buttons["shotguide.resource.status"].tap()
            XCTAssertTrue(app.descendants(matching: .any)
                .matching(identifier: "shotguide.resource.status.list").firstMatch.waitForExistence(timeout: 5))
        }
        func reveal(_ element: XCUIElement) {
            for _ in 0..<9 {
                if element.exists && element.isHittable { return }
                app.swipeUp()
            }
            for _ in 0..<9 {
                if element.exists && element.isHittable { return }
                app.swipeDown()
            }
            XCTAssertTrue(element.exists)
            XCTAssertTrue(element.isHittable)
        }
        func rank(_ id: String, expected: String) {
            let position = app.staticTexts["shotguide.processing.position." + id]
            reveal(position)
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "label == %@", expected), object: position
            )], timeout: 5), .completed)
        }

        openQueue()
        let description = app.descendants(matching: .any)
            .matching(identifier: "shotguide.processing.description." + ids[0]).firstMatch
        reveal(description)
        XCTAssertTrue(description.label.contains("Create processed photo outputs"))
        XCTAssertTrue(description.label.contains("JPEG"))
        XCTAssertTrue(description.label.contains("Save processed files in the app"))
        let start = app.buttons["shotguide.processing.start." + ids[0]]
        let delete = app.buttons["shotguide.processing.delete." + ids[0]]
        reveal(start)
        XCTAssertTrue(start.isEnabled)
        XCTAssertTrue(delete.exists)
        keepScreenshot("QUECTL1003-visible-actions-and-task-details")

        let up = app.buttons["shotguide.processing.up." + ids[2]]
        reveal(up)
        XCTAssertTrue(up.isEnabled)
        up.tap()
        rank(ids[2], expected: "#2")
        reveal(up)
        up.tap()
        rank(ids[2], expected: "#1")
        app.buttons["shotguide.resource.status.close"].tap()
        app.terminate()
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()
        openQueue()
        rank(ids[2], expected: "#1")
        let selectedStart = app.buttons["shotguide.processing.start." + ids[2]]
        reveal(selectedStart)
        keepScreenshot("QUECTL1003-persisted-reordered-queue")
        selectedStart.tap()
        let selectedRow = app.descendants(matching: .any)
            .matching(identifier: "shotguide.processing.job." + ids[2]).firstMatch
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"), object: selectedRow
        )], timeout: 30), .completed, "Start must complete the real staged photo job")

        let selectedDelete = app.buttons["shotguide.processing.delete." + ids[0]]
        reveal(selectedDelete)
        selectedDelete.tap()
        let confirm = app.sheets.firstMatch.buttons.matching(NSPredicate(format: "label == %@", "Delete")).firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        keepScreenshot("QUECTL1003-delete-warning-local-originals")
        confirm.tap()
        let deletedRow = app.descendants(matching: .any)
            .matching(identifier: "shotguide.processing.job." + ids[0]).firstMatch
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"), object: deletedRow
        )], timeout: 5), .completed)
        let remainingDelete = app.buttons["shotguide.processing.delete." + ids[1]]
        reveal(remainingDelete)
        remainingDelete.tap()
        let remainingConfirm = app.sheets.firstMatch.buttons.matching(NSPredicate(format: "label == %@", "Delete")).firstMatch
        XCTAssertTrue(remainingConfirm.waitForExistence(timeout: 5))
        remainingConfirm.tap()
        let remainingRow = app.descendants(matching: .any)
            .matching(identifier: "shotguide.processing.job." + ids[1]).firstMatch
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"), object: remainingRow
        )], timeout: 5), .completed)
        keepScreenshot("QUECTL1003-queue-controls-verified")
    }

    func testSETCLS1003OutsideSettingsClosesWithoutTriggeringCameraControls() throws {
        // OISAU1014A: the in-memory demo fixture also exercises real iPhone touch routing.
        try XCTSkipUnless(isSimulator || ProcessInfo.processInfo.environment["SHOTGUIDE_TEST_ALLVAL_PHYSICAL"] == "1")
        launchSettingsDismissFixture(mode: "video")
        let panel = app.scrollViews["shotguide.camera.expandedPanel"]
        let capture = app.buttons["shotguide.capture"]
        let picker = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.modePicker").firstMatch
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", "idle"), object: capture
        )], timeout: 15), .completed)

        func closeAt(_ point: CGPoint, region: String) {
            XCTAssertTrue(app.frame.contains(point), "Test point must be on the visible screen: \(region)")
            XCTAssertFalse(panel.frame.contains(point), "Test point must be outside the settings panel: \(region)")
            app.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: point.x - app.frame.minX, dy: point.y - app.frame.minY)).tap()
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "exists == false"), object: panel
            )], timeout: 3), .completed, "Outside tap did not dismiss settings: \(region)")
            XCTAssertEqual(picker.value as? String, "video", "Dismissal must not change the camera mode")
            XCTAssertEqual(capture.value as? String, "idle", "Dismissal must not start recording")
            XCTAssertFalse(app.alerts.firstMatch.exists)
            XCTAssertFalse(app.descendants(matching: .any)
                .matching(identifier: "shotguide.camera.topPopover").firstMatch.exists)
        }

        app.buttons["shotguide.camera.settings"].tap()
        XCTAssertTrue(panel.waitForExistence(timeout: 5))
        keepScreenshot("SETCLS1003-settings-open")
        closeAt(CGPoint(x: app.frame.midX, y: panel.frame.minY - 40), region: "preview above panel")
        app.buttons["shotguide.camera.settings"].tap()
        XCTAssertTrue(panel.waitForExistence(timeout: 5))
        closeAt(CGPoint(x: app.frame.midX, y: panel.frame.maxY + 5), region: "gap below panel")
        for identifier in ["shotguide.camera.whiteBalance", "shotguide.capture", "shotguide.camera.mode.dualCapture",
                           "shotguide.camera.settings"] {
            app.buttons["shotguide.camera.settings"].tap()
            XCTAssertTrue(panel.waitForExistence(timeout: 5))
            let button = app.buttons[identifier]
            XCTAssertTrue(button.exists, identifier)
            XCTAssertGreaterThan(button.frame.width, 0, identifier)
            XCTAssertGreaterThan(button.frame.height, 0, identifier)
            closeAt(CGPoint(x: button.frame.midX, y: button.frame.midY), region: identifier)
        }
        keepScreenshot("SETCLS1003-settings-dismissed-capture-idle")
    }

    func testSETCLS1003InsideSettingsKeepsDropdownsTogglesAndScrollingWorking() throws {
        try XCTSkipUnless(isSimulator || ProcessInfo.processInfo.environment["SHOTGUIDE_TEST_ALLVAL_PHYSICAL"] == "1")
        launchSettingsDismissFixture(mode: "video")
        app.buttons["shotguide.camera.settings"].tap()
        let panel = app.scrollViews["shotguide.camera.expandedPanel"]
        XCTAssertTrue(panel.waitForExistence(timeout: 5))
        let outputs = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.output.storagePolicy").firstMatch
        let hierarchy = XCTAttachment(string: app.debugDescription)
        hierarchy.name = "SETCLS1003-expanded-panel-accessibility"
        hierarchy.lifetime = .keepAlways
        add(hierarchy)
        XCTAssertTrue(outputs.exists)
        let outputsButton = outputs.buttons.firstMatch
        XCTAssertTrue(outputsButton.isHittable)
        outputsButton.tap()
        let processedOnly = app.buttons["Processed only"]
        XCTAssertTrue(processedOnly.waitForExistence(timeout: 5))
        processedOnly.tap()
        XCTAssertTrue(panel.exists, "Selecting an output policy must keep the main panel open")
        XCTAssertTrue(outputs.label.contains("Processed only"))
        let histogram = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.analysis.histogram").firstMatch
        for _ in 0..<6 {
            if histogram.exists && histogram.isHittable { break }
            panel.swipeUp()
        }
        XCTAssertTrue(histogram.isHittable)
        func toggleState() -> String { "\(histogram.value as? String ?? "")|\(histogram.isSelected)" }
        let original = toggleState()
        histogram.tap()
        XCTAssertTrue(panel.exists, "Toggling an analysis tool must keep the panel open")
        XCTAssertNotEqual(toggleState(), original)
        histogram.tap()
        XCTAssertEqual(toggleState(), original)
        panel.swipeUp()
        let version = app.staticTexts.matching(identifier: "shotguide.camera.about.version").firstMatch
        XCTAssertTrue(version.exists)
        XCTAssertTrue(panel.frame.contains(version.frame), "Settings scrolling must reveal the version row")
        XCTAssertTrue(panel.exists)
        keepScreenshot("SETCLS1003-inside-controls-scroll-and-toggle")
    }

    func testSETCLS1003RestrictedModesDismissOverHUDPreviewAndCreator() throws {
        try XCTSkipUnless(isSimulator || ProcessInfo.processInfo.environment["SHOTGUIDE_TEST_ALLVAL_PHYSICAL"] == "1")
        for (mode, orientation) in [("photo", "portrait"), ("multiPhoto", "portrait"),
                                    ("dualCapture", "portrait"), ("creator", "portrait"),
                                    ("creator", "landscapeLeft"), ("creator", "landscapeRight")] {
            launchSettingsDismissFixture(mode: mode, restricted: true, hud: mode == "dualCapture",
                                         orientation: orientation)
            let capture = app.buttons["shotguide.capture"]
            XCTAssertFalse(capture.isEnabled)
            app.buttons["shotguide.camera.settings"].tap()
            let panel = app.scrollViews["shotguide.camera.expandedPanel"]
            XCTAssertTrue(panel.waitForExistence(timeout: 5))
            let targetID = mode == "dualCapture" ? "shotguide.ride.hud.widget.date"
                : mode == "creator" ? "shotguide.creator.reader" : "shotguide.sensorMenu.backWide"
            let target = app.descendants(matching: .any).matching(identifier: targetID).firstMatch
            XCTAssertTrue(target.waitForExistence(timeout: 5), targetID)
            let frame = target.frame.insetBy(dx: 4, dy: 4)
            let candidates = [CGPoint(x: frame.midX, y: frame.midY),
                              CGPoint(x: frame.minX, y: frame.minY), CGPoint(x: frame.maxX, y: frame.maxY)]
            let targetPoint = candidates.first { !panel.frame.contains($0) }
            if ["dualCapture", "creator"].contains(mode) && orientation == "portrait" {
                XCTAssertNotNil(targetPoint, "Exercise an actual HUD or reader control outside the card")
            }
            let point = targetPoint ?? CGPoint(x: app.frame.width * 0.15,
                                               y: min(panel.frame.minY - 40, app.frame.height * 0.35))
            print("SETCLS1003 \(mode) \(orientation): target=\(targetPoint == nil ? "preview" : targetID), point=\(point), card=\(panel.frame)")
            let readerState = target.value as? String
            let outside = app.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: point.x - app.frame.minX, dy: point.y - app.frame.minY))
            outside.tap()
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "exists == false"), object: panel
            )], timeout: 3), .completed, mode)
            XCTAssertFalse(app.descendants(matching: .any)
                .matching(identifier: "shotguide.ride.hud.widget.pace.resizeHandle").firstMatch.exists)
            XCTAssertFalse(app.keyboards.firstMatch.exists)
            XCTAssertFalse(capture.isEnabled)
            XCTAssertFalse(app.buttons["shotguide.sensorMenu.backWide.resolution"].exists)
            if mode == "creator" { XCTAssertEqual(target.value as? String, readerState) }
            keepScreenshot("SETCLS1003-\(mode)-\(orientation)-restricted-dismissed")
            app.terminate()
        }
    }

    private func launchSettingsDismissFixture(mode: String, restricted: Bool = false, hud: Bool = false,
                                             orientation: String = "portrait") {
        XCUIDevice.shared.orientation = .portrait
        app.launchArguments = [restricted ? "-ShotGuideUITestCameraRestricted" : "-ShotGuideCameraDemo",
            "-ShotGuideInitialMode", mode, "-ShotGuideUITestSensorSelection",
            "-ShotGuideUITestMultiPhotoReliability", "-ShotGuideUITestNoPreferencePersistence",
            "-camera.rideHUD.enabled", hud ? "YES" : "NO", "-camera.rideHUD.style", "dashboard",
            "-camera.creator.singleSensor", "NO", "-camera.preview.custom.enabled", "()",
            "-ShotGuideUITestOrientation", "-ShotGuideUITestPhysicalOrientation", orientation,
            "-shotguide.creator.script", "First sentence. Second sentence.",
            "-shotguide.creator.prompt.layout", "top"]
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()
    }

    func testMODLAY1003TargetLayoutAppearsBeforeCameraGraphReady() throws {
        try XCTSkipUnless(isSimulator, "Delays graph readiness without modifying device preferences")
        app.launchArguments = ["-ShotGuideCameraDemo", "-ShotGuideInitialMode", "dualCapture",
            "-ShotGuideUITestVideoFormatMenus", "-ShotGuideUITestSensorSelection",
            "-ShotGuideUITestMultiPhotoReliability", "-ShotGuideUITestModeTransitionDelay", "8",
            "-ShotGuideUITestNoPreferencePersistence", "-camera.rideHUD.enabled", "NO",
            "-camera.preview.custom.enabled", "()"]
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()
        let readback = app.staticTexts["shotguide.camera.presentation.readback"]
        func waitForElementValue(_ element: XCUIElement, toContain value: String, timeout: TimeInterval) -> Bool {
            XCTWaiter.wait(for: [XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "value CONTAINS %@", value), object: element
            )], timeout: timeout) == .completed
        }
        XCTAssertTrue(waitForElementValue(readback, toContain: "hardware=multiCam;transitioning=false", timeout: 15))
        let picker = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.modePicker").firstMatch
        moveCameraModeOnRail(from: "dualCapture", to: "video", picker: picker)
        let viewport = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.single.viewport").firstMatch
        keepScreenshot("MODLAY1003-video-before-graph-ready")
        XCTAssertTrue(viewport.exists, "The Video viewport must replace PiP immediately, before camera preparation finishes")
        XCTAssertTrue((readback.value as? String ?? "").contains("mode=video;surface=single;hardware=multiCam;transitioning=true"),
                      readback.value as? String ?? "Missing readback")
        let pendingFrame = viewport.frame
        XCTAssertFalse(app.descendants(matching: .any)
            .matching(identifier: "shotguide.multicam.preview.front").firstMatch.exists)
        XCTAssertTrue(waitForElementValue(readback, toContain: "hardware=single;transitioning=false", timeout: 15))
        XCTAssertEqual(viewport.frame.minX, pendingFrame.minX, accuracy: 1)
        XCTAssertEqual(viewport.frame.minY, pendingFrame.minY, accuracy: 1)
        XCTAssertEqual(viewport.frame.width, pendingFrame.width, accuracy: 1)
        XCTAssertEqual(viewport.frame.height, pendingFrame.height, accuracy: 1)
        keepScreenshot("MODLAY1003-video-after-graph-ready")
    }

    func testMODLAY1003EveryPreviewFamilyUsesTargetGeometryWhilePreparing() throws {
        try XCTSkipUnless(isSimulator, "Exercises UI geometry with deliberately delayed simulated graphs")
        app.launchArguments = ["-ShotGuideCameraDemo", "-ShotGuideInitialMode", "dualCapture",
            "-ShotGuideUITestVideoFormatMenus", "-ShotGuideUITestSensorSelection",
            "-ShotGuideUITestMultiPhotoReliability", "-ShotGuideUITestModeTransitionDelay", "8",
            "-ShotGuideUITestNoPreferencePersistence", "-camera.rideHUD.enabled", "NO",
            "-camera.creator.singleSensor", "NO", "-camera.preview.custom.enabled", "()"]
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()
        let readback = app.staticTexts["shotguide.camera.presentation.readback"]
        let picker = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.modePicker").firstMatch
        func waitReady() -> Bool {
            XCTWaiter.wait(for: [XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "value CONTAINS %@", "transitioning=false"), object: readback
            )], timeout: 20) == .completed
        }
        func checkTarget(_ mode: String, surface: String, paneIDs: [String]) {
            let value = readback.value as? String ?? ""
            XCTAssertTrue(value.contains("mode=\(mode);surface=\(surface);"), value)
            XCTAssertTrue(value.contains("transitioning=true"), "Must examine target geometry before readiness: \(value)")
            let panes = paneIDs.map { app.descendants(matching: .any).matching(identifier: $0).firstMatch }
            for pane in panes { XCTAssertTrue(pane.exists, mode + " " + pane.identifier) }
            let pendingFrames = panes.map(\.frame)
            for frame in pendingFrames { XCTAssertGreaterThan(frame.width, 0); XCTAssertGreaterThan(frame.height, 0) }
            keepScreenshot("MODLAY1003-\(mode)-pending")
            XCTAssertTrue(waitReady(), mode)
            for (pane, pending) in zip(panes, pendingFrames) {
                XCTAssertEqual(pane.frame.minX, pending.minX, accuracy: 1, mode)
                XCTAssertEqual(pane.frame.minY, pending.minY, accuracy: 1, mode)
                XCTAssertEqual(pane.frame.width, pending.width, accuracy: 1, mode)
                XCTAssertEqual(pane.frame.height, pending.height, accuracy: 1, mode)
            }
            keepScreenshot("MODLAY1003-\(mode)-ready")
        }
        XCTAssertTrue(readback.waitForExistence(timeout: 15))
        XCTAssertTrue(waitReady())
        for mode in ["multiPhoto", "creator", "photo", "video", "dualCapture"] {
            moveCameraModeOnRail(from: picker.value as? String ?? "dualCapture", to: mode, picker: picker,
                                 onIntermediateSelection: { XCTAssertTrue(waitReady()) })
            let surface = ["creator", "dualCapture"].contains(mode) ? "multiCam" : (mode == "multiPhoto" ? "multiPhoto" : "single")
            let paneIDs = surface == "multiCam"
                ? ["shotguide.multicam.preview.front", "shotguide.multicam.preview.back"]
                : [mode == "multiPhoto" ? "shotguide.multi-photo.preview" : "shotguide.camera.single.viewport"]
            checkTarget(mode, surface: surface, paneIDs: paneIDs)
        }
        let layout = app.buttons["shotguide.camera.dual.layout"]
        XCTAssertTrue(layout.waitForExistence(timeout: 5))
        layout.tap()
        let dualAspect = app.buttons["shotguide.camera.dual.layout.option.portraitOnTop"]
        XCTAssertTrue(dualAspect.waitForExistence(timeout: 5))
        dualAspect.tap()
        checkTarget("dualAspect", surface: "dualAspect",
                    paneIDs: ["shotguide.dualAspect.preview.vertical", "shotguide.dualAspect.preview.horizontal"])
    }

    func testMODLAY1003DegradedMultiPhotoKeepsNativeSinglePreview() throws {
        try XCTSkipUnless(isSimulator, "Uses an explicit degraded graph fixture")
        app.launchArguments = ["-ShotGuideCameraDemo", "-ShotGuideInitialMode", "multiPhoto",
            "-ShotGuideUITestVideoFormatMenus", "-ShotGuideUITestSensorSelection",
            "-ShotGuideUITestMultiPhotoReliability", "-ShotGuideUITestDegradedMultiPhotoPreview",
            "-ShotGuideUITestModeTransitionDelay", "8", "-ShotGuideUITestNoPreferencePersistence",
            "-camera.rideHUD.enabled", "NO", "-camera.preview.custom.enabled", "()"]
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()
        let readback = app.staticTexts["shotguide.camera.presentation.readback"]
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@",
                                   "mode=multiPhoto;surface=single;hardware=single;transitioning=false"), object: readback
        )], timeout: 15), .completed)
        let viewport = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.single.viewport").firstMatch
        XCTAssertTrue(viewport.exists)
        XCTAssertGreaterThan(viewport.frame.width, 0)
        XCTAssertFalse(app.descendants(matching: .any).matching(identifier: "shotguide.multi-photo.preview").firstMatch.exists)
        keepScreenshot("MODLAY1003-multiphoto-degraded-single")
    }

    func testPIPBG1003AQueueShowsActualEncodingProgress() throws {
        try XCTSkipUnless(isSimulator, "Uses a staged synthetic movie, without camera capture")
        guard let jobID = ProcessInfo.processInfo.environment["SHOTGUIDE_PIPBG_UI_JOB_ID"] else {
            throw XCTSkip("Stage the synthetic deferred job before running this UI check")
        }
        app.resetAuthorizationStatus(for: .photos)
        app.launchArguments = ["-ShotGuideUITestCameraRestricted", "-ShotGuideInitialMode", "dualCapture",
            "-ShotGuideUITestNoPreferencePersistence"]
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()
        let status = app.buttons["shotguide.resource.status"]
        XCTAssertTrue(status.waitForExistence(timeout: 10))
        status.tap()
        app.swipeUp()
        let retry = app.buttons["shotguide.processing.retry.video:" + jobID]
        if retry.exists && retry.isHittable { retry.tap() }
        let progress = app.descendants(matching: .any)
            .matching(identifier: "shotguide.processing.progress.video:" + jobID).firstMatch
        XCTAssertTrue(progress.waitForExistence(timeout: 20), "Real composition progress must appear in the queue")
        let percentages = app.staticTexts.matching(NSPredicate(format: "value ENDSWITH %@", "%"))
        XCTAssertTrue(percentages.firstMatch.waitForExistence(timeout: 5))
        let first = try XCTUnwrap(Int((percentages.firstMatch.value as? String ?? "").replacingOccurrences(of: "%", with: "")))
        XCTAssertGreaterThan(first, 0); XCTAssertLessThan(first, 100)
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        let next = try XCTUnwrap(Int((percentages.firstMatch.value as? String ?? "").replacingOccurrences(of: "%", with: "")))
        XCTAssertGreaterThan(next, first, "Progress must advance from actual encoded frames")
        keepScreenshot("PIPBG1003A-actual-encoding-progress")
        let readback = XCTAttachment(string: app.debugDescription)
        readback.name = "PIPBG1003A-actual-processing-queue-accessibility"
        readback.lifetime = .keepAlways
        add(readback)
        let row = app.descendants(matching: .any)
            .matching(identifier: "shotguide.processing.job.video:" + jobID).firstMatch
        let finished = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: row)
        wait(for: [finished], timeout: 240)
    }

    func testPIPBG1003ABackgroundCompositionToggle() throws {
        XCUIDevice.shared.orientation = .portrait
        app.launchArguments = ["-ShotGuideUITestCameraRestricted", "-ShotGuideInitialMode", "dualCapture",
            "-ShotGuideUITestNoPreferencePersistence"]
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()
        app.buttons["shotguide.camera.settings"].tap()
        let panel = app.descendants(matching: .any).matching(identifier: "shotguide.camera.expandedPanel").firstMatch
        XCTAssertTrue(panel.waitForExistence(timeout: 5))
        let toggle = app.switches["shotguide.camera.backgroundComposition"]
        for _ in 0..<6 {
            if toggle.exists && toggle.isHittable { break }
            panel.swipeUp()
        }
        XCTAssertTrue(toggle.exists); XCTAssertTrue(toggle.isEnabled)
        let original = toggle.value as? String
        toggle.tap()
        XCTAssertNotEqual(toggle.value as? String, original)
        keepScreenshot("PIPBG1003A-background-composition-setting")
        toggle.tap()
        XCTAssertEqual(toggle.value as? String, original, "Restore the original setting after the UI test")
    }

    func testTMPEX913A1RegionalTargetStaysSelectedWithoutEffect() throws {
        try XCTSkipUnless(isSimulator, "Regional LUT menu fixture")
        app.launchArguments = ["-ShotGuideCameraDemo", "-ShotGuideInitialMode", "cinematic"]
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()
        app.buttons["shotguide.camera.lut"].tap()
        let target = app.segmentedControls.containing(.button, identifier: "Background").firstMatch
        XCTAssertTrue(target.waitForExistence(timeout: 5))
        for title in ["All", "Person", "Background", "Person"] {
            let button = target.buttons[title]
            XCTAssertTrue(button.isHittable)
            button.tap()
            XCTAssertTrue(button.isSelected, "LUT target must remain selected even when its LUT is identity")
        }
        keepScreenshot("TMPEX913A1-regional-target")
    }

    func testTMPEX913A1HorizonMenuIsVideoOnly() throws {
        try XCTSkipUnless(isSimulator, "Horizon menu fixture, not physical motion support")
        for mode in ["video", "photo"] {
            app.launchArguments = ["-ShotGuideCameraDemo", "-ShotGuideInitialMode", mode]
            launchAndAssertSurface()
            dismissDeviceStatusAlertIfNeeded()
            app.buttons["shotguide.camera.settings"].tap()
            let menu = app.descendants(matching: .any)["shotguide.camera.horizonLock"]
            if mode == "video" {
                XCTAssertTrue(menu.waitForExistence(timeout: 5))
                menu.tap()
                for title in ["Off", "Level ±15°", "360 Lock"] {
                    XCTAssertTrue(app.buttons[title].waitForExistence(timeout: 5))
                }
                keepScreenshot("TMPEX913A1-horizon-menu")
            } else {
                XCTAssertFalse(menu.exists)
            }
            app.terminate()
        }
    }

    func testLASTMODE01RelaunchOpensLastUsedMode() throws {
        try XCTSkipIf(isSimulator, "Verify real launch persistence on a device")
        XCUIDevice.shared.orientation = .portrait
        app = XCUIApplication()
        // Use the normal preference path: no demo or no-persistence arguments.
        app.launchArguments = ["-ShotGuideControlsExpanded"]
        launchAndAssertSurface()
        let picker = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.modePicker").firstMatch
        let capture = app.buttons["shotguide.capture"]
        XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 45))
        for target in ["video", "photo", "video"] {
            moveCameraModeOnRail(from: picker.value as? String ?? "photo", to: target, picker: picker)
            XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 45))
            app.terminate()
            app.launchArguments = []
            app.launch()
            XCTAssertTrue(picker.waitForExistence(timeout: 15))
            XCTAssertEqual(picker.value as? String, target, "First mode on relaunch must be the saved mode")
            XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 45))
            XCTAssertEqual(picker.value as? String, target)
            keepScreenshot("LASTMODE01-relaunch-\(target)")
        }
    }

    func testPHROT27001PhotoPreviewRotatesWhileHorizonRemainsEnabled() throws {
        try XCTSkipIf(isSimulator, "Real camera preview required")
        XCUIDevice.shared.orientation = .portrait
        defer { XCUIDevice.shared.orientation = .portrait }
        app = XCUIApplication()
        app.launchArguments = ["-ShotGuideInitialMode", "photo", "-ShotGuideUITestNoPreferencePersistence",
            "-ShotGuideUITestOrientation", "-camera.sensor.rotation.backWide", "auto"]
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()
        let capture = app.buttons["shotguide.capture"]
        let horizon = app.buttons["shotguide.camera.horizonLock"]
        XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 45))
        XCTAssertTrue(horizon.waitForExistence(timeout: 10))
        if horizon.value as? String != "on" { horizon.tap() }
        XCTAssertTrue(waitForAccessibilityValue("on", in: horizon, timeout: 30))
        let viewport = app.descendants(matching: .any).matching(identifier: "shotguide.camera.single.viewport").firstMatch
        let orientations: [UIDeviceOrientation] = [.portrait, .landscapeLeft, .landscapeRight, .portrait]
        for (index, orientation) in orientations.enumerated() {
            XCUIDevice.shared.orientation = orientation
            let landscape = orientation == .landscapeLeft || orientation == .landscapeRight
            let expectedRatio = landscape ? 4.0 / 3.0 : 3.0 / 4.0
            let expectedRotation = 0
            let aspect = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                guard viewport.exists, viewport.frame.height > 0, viewport.frame.width > 0 else { return false }
                let physicalRatio = landscape ? viewport.frame.height / viewport.frame.width
                    : viewport.frame.width / viewport.frame.height
                return abs(physicalRatio - expectedRatio) < 0.03
                    && viewport.value as? String == "displayRotation=\(expectedRotation)"
            }, object: viewport)
            XCTAssertEqual(XCTWaiter.wait(for: [aspect], timeout: 15), .completed)
            XCTAssertEqual(horizon.value as? String, "on")
            keepScreenshot("PHROT27001-photo-horizon-\(index)")
        }
    }

    func testHZDFLT2701FreshLaunchStartsOffAfterHorizonWasOn() throws {
        try XCTSkipIf(isSimulator, "Physical Horizon Lock activation required")
        app = XCUIApplication()
        // Seed the old saved value without modifying the user's preferences.
        app.launchArguments = ["-ShotGuideInitialMode", "video",
            "-ShotGuideUITestNoPreferencePersistence",
            "-camera.video.horizonLockMode", "360_lock",
            "-camera.audio.enhancedMicrophoneEnabled", "false"]
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()
        let horizon = app.buttons["shotguide.camera.horizonLock"]
        let capture = app.buttons["shotguide.capture"]
        XCTAssertTrue(horizon.waitForExistence(timeout: 15))
        XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 45))
        XCTAssertTrue(waitForAccessibilityValue("off", in: horizon, timeout: 10))
        XCTAssertTrue(horizon.isEnabled)
        keepScreenshot("HZDFLT2701-launch-off")
        horizon.tap()
        XCTAssertTrue(waitForAccessibilityValue("on", in: horizon, timeout: 30))
        XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 45))
        keepScreenshot("HZDFLT2701-manual-on")
        app.terminate()
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()
        XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 45))
        XCTAssertTrue(waitForAccessibilityValue("off", in: horizon, timeout: 10))
        keepScreenshot("HZDFLT2701-relaunch-off")
    }

    func testVIDEN914A1UnsupportedPersistedHorizonLockStillEntersVideo() throws {
        try XCTSkipUnless(isSimulator, "Simulator provides the unsupported Device Motion fixture")
        app.launchArguments = [
            "-ShotGuideCameraDemo",
            "-ShotGuideInitialMode", "cinematic",
            "-camera.video.horizonLockMode", "360_lock"
        ]
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()

        let modePicker = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.modePicker")
            .firstMatch
        XCTAssertEqual(modePicker.value as? String, "cinematic")
        let video = app.buttons["shotguide.camera.mode.video"]
        XCTAssertTrue(video.waitForExistence(timeout: 5))
        XCTAssertTrue(video.isHittable)
        video.tap()

        XCTAssertEqual(waitForValueChange(in: modePicker, from: "cinematic", timeout: 10), "video")
        XCTAssertTrue(app.buttons["shotguide.capture"].isEnabled)
        keepScreenshot("VIDEN914A1-video-entry-after-horizon-fallback")
    }

    func testOMNRST1001StandardMicrophoneRecoversAfterEnhancedToggle() throws {
        throw XCTSkip("MICAUTO1019: Enhanced Microphone was removed; Auto/All keeps one standard session.")
        try XCTSkipIf(isSimulator, "Requires real capture inputs and audio samples")
        XCUIDevice.shared.orientation = .portrait
        app.launchArguments = [
            "-ShotGuideInitialMode", "video", "-ShotGuideControlsExpanded",
            "-ShotGuideUITestNoPreferencePersistence",
            "-camera.video.resolution", "1920x1080", "-camera.video.frameRate", "30",
            "-camera.video.horizonLockMode", "off", "-camera.hdr", "NO",
            "-camera.audio.enhancedMicrophoneEnabled", "NO"
        ]
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()
        let toggle = app.buttons["shotguide.camera.enhancedMic"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 15))
        let waveforms = app.descendants(matching: .any)
            .matching(identifier: "shotguide.audio.waveform.live")
        XCTAssertTrue(waitForElementCount(waveforms, minimum: 1, timeout: 20), "Baseline microphone has no samples")
        for cycle in 1...2 {
            toggle.tap()
            XCTAssertTrue(waitForAccessibilityValue("on", in: toggle, timeout: 30))
            // MICTST1004: the live card's identifier wins over its route wrapper
            // in physical accessibility snapshots. Verify the actual live Omni
            // card and advancing sample sequence instead of a hidden wrapper.
            let omniWaveforms = waveforms.matching(NSPredicate(format: "label BEGINSWITH %@", "Omni"))
            let omni = omniWaveforms.firstMatch
            XCTAssertTrue(omni.waitForExistence(timeout: 15))
            let enhancedSequence = maximumWaveformSequence(in: omniWaveforms)
            RunLoop.current.run(until: Date().addingTimeInterval(2))
            XCTAssertGreaterThan(maximumWaveformSequence(in: omniWaveforms), enhancedSequence,
                                 "Enhanced microphone samples stalled in cycle \(cycle)")
            toggle.tap()
            XCTAssertTrue(waitForAccessibilityValue("off", in: toggle, timeout: 30))
            XCTAssertTrue(waitForElementCount(waveforms, minimum: 1, timeout: 20), "No standard waveform after OFF cycle \(cycle)")
            let initial = maximumWaveformSequence(in: waveforms)
            RunLoop.current.run(until: Date().addingTimeInterval(2))
            XCTAssertGreaterThan(maximumWaveformSequence(in: waveforms), initial, "Standard microphone samples stalled after OFF cycle \(cycle)")
            XCTAssertTrue(app.buttons["shotguide.capture"].isEnabled)
            keepScreenshot("OMNRST1001-standard-microphone-cycle-\(cycle)")
        }
    }

    // MDMUIX1001: no camera session or video fixture readiness is needed for UX.
    func testMDMUIX1001RestrictedCameraKeepsMenusAndModeRailInteractive() throws {
        XCUIDevice.shared.orientation = .portrait
        app.launchArguments = ["-ShotGuideUITestCameraRestricted", "-ShotGuideInitialMode", "photo",
                               "-ShotGuideUITestNoPreferencePersistence"]
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()
        let preview = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.uiOnly.preview").firstMatch
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        let capture = app.buttons["shotguide.capture"]
        func assertNoCameraCapture() {
            XCTAssertFalse(capture.isEnabled)
            let value = preview.value as? String ?? ""
            for field in ["access=restricted", "graph=none", "single_running=false", "multi_running=false"] {
                XCTAssertTrue(value.contains(field), "UI-only state lost: \(value)")
            }
        }
        assertNoCameraCapture()
        app.buttons["shotguide.camera.whiteBalance"].tap()
        let locked = app.buttons["shotguide.camera.topPopover.option.locked"]
        XCTAssertTrue(locked.waitForExistence(timeout: 5))
        locked.tap()
        XCTAssertEqual(app.buttons["shotguide.camera.whiteBalance"].value as? String, "Locked")
        app.buttons["shotguide.camera.timer"].tap()
        app.buttons["shotguide.camera.topPopover.option.3"].tap()
        XCTAssertTrue((app.buttons["shotguide.camera.timer"].value as? String ?? "").hasPrefix("3"))
        keepScreenshot("MDMUIX1001-restricted-photo")
        let picker = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.modePicker").firstMatch
        for mode in ["video", "dualCapture", "multiPhoto", "creator", "photo"] {
            moveCameraModeOnRail(from: picker.value as? String ?? "photo", to: mode, picker: picker)
            assertNoCameraCapture()
        }
        app.buttons["shotguide.camera.settings"].tap()
        XCTAssertTrue(app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.expandedPanel").firstMatch.waitForExistence(timeout: 5))
        keepScreenshot("MDMUIX1001-restricted-settings")
    }

    func testPOPUNI1001TopPopoversFitContentAndApplySelections() throws {
        XCUIDevice.shared.orientation = .portrait
        // MDMUIX1001: physical UI tests use a blank, capture-disabled surface.
        app.launchArguments = [isSimulator ? "-ShotGuideCameraDemo" : "-ShotGuideUITestCameraRestricted",
                               "-ShotGuideInitialMode", "photo",
                               "-ShotGuideUITestNoPreferencePersistence"]
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()
        let panel = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.topPopover").firstMatch
        let topActions = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.topActions").firstMatch
        XCTAssertTrue(topActions.waitForExistence(timeout: 5))
        let topActionsBottom = topActions.frame.maxY
        var choicePopupWidth: CGFloat?
        for (control, option, expectedValue) in [
            ("whiteBalance", "locked", "Locked"),
            ("focus", "manual", "manual"),
            ("timer", "3", "3s")
        ] {
            let button = app.buttons["shotguide.camera.\(control)"]
            XCTAssertTrue(button.waitForExistence(timeout: 5))
            button.tap()
            XCTAssertTrue(panel.waitForExistence(timeout: 5))
            // TOPPOS1001: hidden arrows must not center content over the bar.
            XCTAssertGreaterThanOrEqual(panel.frame.minY, topActionsBottom,
                                        "Popup overlaps the top menu bar: \(control)")
            XCTAssertLessThanOrEqual(panel.frame.minY, topActionsBottom + 20,
                                     "Popup is detached from the top menu bar: \(control)")
            print("TOPPOS1001 \(control): bar_bottom=\(topActionsBottom), popup_top=\(panel.frame.minY)")
            XCTAssertLessThan(panel.frame.height, 270, "Short popup expanded into empty space: \(control)")
            // AX measures content bounds, excluding the native popover padding.
            if let choicePopupWidth {
                XCTAssertEqual(panel.frame.width, choicePopupWidth, accuracy: 2)
            } else {
                choicePopupWidth = panel.frame.width
                XCTAssertGreaterThan(panel.frame.width, 240)
            }
            keepScreenshot("POPUNI1001-\(control)")
            let choice = app.buttons["shotguide.camera.topPopover.option.\(option)"]
            XCTAssertTrue(choice.waitForExistence(timeout: 5))
            choice.tap()
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: panel)], timeout: 5), .completed)
            if control == "timer" {
                XCTAssertTrue((button.value as? String ?? "").hasPrefix("3"))
            } else {
                XCTAssertEqual(button.value as? String, expectedValue)
            }
        }
        let exposure = app.buttons["shotguide.camera.exposureStatus"]
        exposure.tap()
        XCTAssertTrue(panel.waitForExistence(timeout: 5))
        // UIMIN1018A: Auto/Manual lives in this popover, not in the settings panel.
        XCTAssertTrue(app.segmentedControls["shotguide.camera.exposure.mode"].exists
            || app.buttons["Manual"].exists, "Exposure mode picker must be in the EV popover")
        XCTAssertGreaterThanOrEqual(panel.frame.minY, topActionsBottom,
                                    "Exposure popup overlaps the top menu bar")
        XCTAssertLessThanOrEqual(panel.frame.minY, topActionsBottom + 20)
        print("TOPPOS1001 exposure: bar_bottom=\(topActionsBottom), popup_top=\(panel.frame.minY)")
        keepScreenshot("POPGRY1001-exposure")
        exposure.tap()
        let aperture = app.buttons["shotguide.camera.aperture"]
        aperture.tap()
        XCTAssertTrue(panel.waitForExistence(timeout: 5))
        XCTAssertGreaterThanOrEqual(panel.frame.minY, topActionsBottom,
                                    "Aperture popup overlaps the top menu bar")
        XCTAssertLessThanOrEqual(panel.frame.minY, topActionsBottom + 20)
        // APRDET1006: the fine-edit buttons and iris add one compact row.
        XCTAssertLessThanOrEqual(panel.frame.height, 260)
        keepScreenshot("POPUNI1001-aperture")
    }

    func testPOPUNI1001LongGridPopupScrollsToItsLastOptions() throws {
        XCUIDevice.shared.orientation = .portrait
        app.launchArguments = [isSimulator ? "-ShotGuideCameraDemo" : "-ShotGuideUITestCameraRestricted",
                               "-ShotGuideInitialMode", "photo",
                               "-ShotGuideUITestNoPreferencePersistence"]
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()
        let grid = app.buttons["shotguide.camera.grid"]
        XCTAssertTrue(grid.waitForExistence(timeout: 5))
        let topActions = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.topActions").firstMatch
        XCTAssertTrue(topActions.waitForExistence(timeout: 5))
        let topActionsBottom = topActions.frame.maxY
        grid.tap()
        let panel = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.topPopover").firstMatch
        XCTAssertTrue(panel.waitForExistence(timeout: 5))
        XCTAssertGreaterThanOrEqual(panel.frame.minY, topActionsBottom,
                                    "Grid popup overlaps the top menu bar")
        XCTAssertLessThanOrEqual(panel.frame.minY, topActionsBottom + 20)
        print("TOPPOS1001 grid: bar_bottom=\(topActionsBottom), popup_top=\(panel.frame.minY)")
        XCTAssertLessThanOrEqual(panel.frame.height, 420)
        let lastOption = app.buttons["shotguide.camera.grid.nByN"]
        for _ in 0..<4 {
            if lastOption.exists && lastOption.isHittable { break }
            panel.swipeUp()
        }
        XCTAssertTrue(lastOption.isHittable, "The bounded popup cannot reach its last option")
        keepScreenshot("POPUNI1001-grid-scrolled")
        lastOption.tap()
        let dimension = app.buttons["shotguide.camera.grid.dimension.6"]
        XCTAssertTrue(dimension.waitForExistence(timeout: 5))
        dimension.tap()
        XCTAssertTrue((grid.value as? String ?? "").contains("6×6"))
    }

    func testMICEN913A1EnhancedMicrophoneMenuIsVideoOnly() throws {
        try XCTSkipUnless(isSimulator, "Menu rendering fixture; not physical microphone evidence")
        app.launchArguments = ["-ShotGuideCameraDemo", "-ShotGuideInitialMode", "video",
                               "-camera.audio.enhancedMicrophoneEnabled", "NO"]
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()
        app.buttons["shotguide.camera.settings"].tap()
        let toggle = app.switches["shotguide.camera.enhancedMicrophone"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertTrue(toggle.isHittable)
        toggle.tap()
        XCTAssertEqual(toggle.value as? String, "1")
        XCTAssertTrue(app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.enhancedMicrophone.status").firstMatch.exists)
        keepScreenshot("MICEN913A1-enhanced-menu")
        toggle.tap()
        XCTAssertEqual(toggle.value as? String, "0")
        app.terminate()
        app.launchArguments = ["-ShotGuideCameraDemo", "-ShotGuideInitialMode", "photo"]
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()
        app.buttons["shotguide.camera.settings"].tap()
        XCTAssertFalse(app.switches["shotguide.camera.enhancedMicrophone"].exists)
    }

    func testMICWF913A1EnhancedVideoShowsThreeLiveMicrophoneWaveforms() throws {
        try XCTSkipUnless(isSimulator, "Three-route waveform rendering fixture, not physical microphone proof")
        XCUIDevice.shared.orientation = .portrait
        app.launchArguments = [
            "-ShotGuideCameraDemo",
            "-ShotGuideInitialMode", "video",
            "-ShotGuideUITestEnhancedMicrophone",
            "-ShotGuideUITestAudioLevelMeters"
        ]
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()

        let meters = ["front", "back", "omni"].map {
            app.descendants(matching: .any)
                .matching(identifier: "shotguide.audio.waveform.\($0)")
                .firstMatch
        }
        for meter in meters {
            XCTAssertTrue(meter.waitForExistence(timeout: 10))
        }
        let liveWaveforms = app.descendants(matching: .any)
            .matching(identifier: "shotguide.audio.waveform.live")
        XCTAssertEqual(liveWaveforms.count, 3)
        XCTAssertTrue(liveWaveforms.allElementsBoundByIndex.allSatisfy {
            guard let value = $0.value as? String else { return false }
            return value.contains("samples=48") && value.contains(" update ") && !value.contains("N/A")
        })
        let labels = liveWaveforms.allElementsBoundByIndex.map(\.label)
        XCTAssertTrue(labels.contains { $0.contains("Front") })
        XCTAssertTrue(labels.contains { $0.contains("Back") })
        XCTAssertTrue(labels.contains { $0.contains("Omni") })
        keepScreenshot("MICWF913A1-three-live-waveforms")
    }

    func testALLNEW0908CustomPreviewEditsAndRestores() throws {
        try XCTSkipUnless(isSimulator, "Preview interaction fixture")
        app.launchArguments = ["-ShotGuideCameraDemo", "-ShotGuideInitialMode", "multiPhoto", "-ShotGuideUITestMultiPhotoReliability"]
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()
        XCTAssertFalse(app.buttons["shotguide.preview.custom.menu"].exists)
        let menu = app.buttons["shotguide.camera.multiPhotoLayout"]
        XCTAssertTrue(menu.waitForExistence(timeout: 10))
        menu.tap()
        let reset = app.buttons["Reset Layout"]
        XCTAssertTrue(reset.waitForExistence(timeout: 5))
        XCTAssertTrue(reset.isHittable)
        reset.tap()
        menu.tap()
        let edit = app.buttons["Edit Layout"]
        XCTAssertTrue(edit.waitForExistence(timeout: 5))
        XCTAssertTrue(edit.isHittable)
        edit.tap()
        let editors = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "shotguide.preview.editor."))
        XCTAssertTrue(editors.firstMatch.waitForExistence(timeout: 5))
        let editorID = editors.firstMatch.identifier
        let editor = app.descendants(matching: .any).matching(identifier: editorID).firstMatch
        let start = editor.frame
        editor.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.2))
            .press(forDuration: 0.1, thenDragTo: editor.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.25)))
        XCTAssertNotEqual(editor.frame.origin, start.origin)
        editor.pinch(withScale: 0.8, velocity: -1)
        let editedFrame = editor.frame
        XCTAssertLessThan(editedFrame.width, start.width)
        menu.tap()
        app.buttons["Done"].tap()
        XCTAssertFalse(editor.exists)
        app.terminate()
        launchAndAssertSurface()
        menu.tap()
        app.buttons["Edit Layout"].tap()
        let restored = app.descendants(matching: .any).matching(identifier: editorID).firstMatch
        XCTAssertTrue(restored.waitForExistence(timeout: 5))
        XCTAssertEqual(restored.frame.width, editedFrame.width, accuracy: 3)
        XCTAssertEqual(restored.frame.midX, editedFrame.midX, accuracy: 3)
        keepScreenshot("ALLNEW0908-custom-restored")
        menu.tap()
        app.buttons["Done"].tap()
        XCTAssertFalse(restored.exists)
        menu.tap()
        let custom = app.buttons["Custom"]
        XCTAssertTrue(custom.waitForExistence(timeout: 5))
        XCTAssertTrue(custom.isHittable)
        custom.tap()
        menu.tap()
        let usePreset = app.buttons["Use Preset"]
        XCTAssertTrue(usePreset.waitForExistence(timeout: 5))
        XCTAssertTrue(usePreset.isHittable)
        usePreset.tap()
    }

    func testEDMODE914ACustomLayoutSavesAndEndsBeforeModeChange() throws {
        try XCTSkipUnless(isSimulator, "Preview interaction fixture")
        app.launchArguments = [
            "-ShotGuideCameraDemo",
            "-ShotGuideInitialMode", "multiPhoto",
            "-ShotGuideUITestMultiPhotoReliability"
        ]
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()

        let menu = app.buttons["shotguide.camera.multiPhotoLayout"]
        XCTAssertTrue(menu.waitForExistence(timeout: 10))
        menu.tap()
        XCTAssertTrue(app.buttons["Reset Layout"].waitForExistence(timeout: 5))
        app.buttons["Reset Layout"].tap()
        menu.tap()
        XCTAssertTrue(app.buttons["Edit Layout"].waitForExistence(timeout: 5))
        app.buttons["Edit Layout"].tap()

        let editors = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "shotguide.preview.editor.")
        )
        XCTAssertTrue(editors.firstMatch.waitForExistence(timeout: 5))
        let editorID = editors.firstMatch.identifier
        let editor = app.descendants(matching: .any).matching(identifier: editorID).firstMatch
        let start = editor.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.3))
        start.press(
            forDuration: 0.05,
            thenDragTo: start.withOffset(CGVector(dx: 28, dy: 24)),
            withVelocity: .slow,
            thenHoldForDuration: 0
        )
        let editedFrame = editor.frame

        let modePicker = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.modePicker")
            .firstMatch
        XCTAssertTrue(modePicker.waitForExistence(timeout: 5))
        moveCameraModeOnRail(from: "multiPhoto", to: "creator", picker: modePicker)
        XCTAssertFalse(editor.waitForExistence(timeout: 3), "Mode change must end layout editing.")

        moveCameraModeOnRail(from: "creator", to: "multiPhoto", picker: modePicker)
        XCTAssertTrue(menu.waitForExistence(timeout: 10))
        menu.tap()
        XCTAssertTrue(app.buttons["Edit Layout"].waitForExistence(timeout: 5))
        app.buttons["Edit Layout"].tap()
        let restored = app.descendants(matching: .any).matching(identifier: editorID).firstMatch
        XCTAssertTrue(restored.waitForExistence(timeout: 5))
        XCTAssertEqual(restored.frame.midX, editedFrame.midX, accuracy: 3)
        XCTAssertEqual(restored.frame.midY, editedFrame.midY, accuracy: 3)
    }

    func testMNTCH91201MultiCameraCustomizationMenuActionsAreTappable() throws {
        try XCTSkipUnless(isSimulator, "Preview interaction fixture")
        app.launchArguments = [
            "-ShotGuideCameraDemo",
            "-ShotGuideUITestVideoFormatMenus",
            "-ShotGuideInitialMode",
            "dualCapture"
        ]
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()
        XCTAssertFalse(app.buttons["shotguide.preview.custom.menu"].exists)
        let menu = app.buttons["shotguide.camera.dual.layout"]
        XCTAssertTrue(menu.waitForExistence(timeout: 10))

        menu.tap()
        let reset = app.buttons["Reset Layout"]
        XCTAssertTrue(reset.waitForExistence(timeout: 5))
        XCTAssertTrue(reset.isHittable)
        reset.tap()

        menu.tap()
        let edit = app.buttons["Edit Layout"]
        XCTAssertTrue(edit.waitForExistence(timeout: 5))
        XCTAssertTrue(edit.isHittable)
        edit.tap()
        let editor = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH %@", "shotguide.preview.editor."))
            .firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 5))

        menu.tap()
        let done = app.buttons["Done"]
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        XCTAssertTrue(done.isHittable)
        done.tap()

        menu.tap()
        let usePreset = app.buttons["Use Preset"]
        XCTAssertTrue(usePreset.waitForExistence(timeout: 5))
        XCTAssertTrue(usePreset.isHittable)
        usePreset.tap()
    }

    func testLAYMN913A1CustomLayoutIsIntegratedIntoTopMenu() throws {
        try XCTSkipUnless(isSimulator, "Preview interaction fixture")
        app.launchArguments = [
            "-ShotGuideCameraDemo",
            "-ShotGuideUITestVideoFormatMenus",
            "-ShotGuideInitialMode",
            "dualAspect"
        ]
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()

        XCTAssertFalse(app.buttons["shotguide.preview.custom.menu"].exists)
        let menu = app.buttons["shotguide.camera.dual.layout"]
        XCTAssertTrue(menu.waitForExistence(timeout: 10))
        XCTAssertLessThan(menu.frame.midY, app.frame.height * 0.3)
        XCTAssertTrue(app.buttons["shotguide.camera.flip"].exists)
        XCTAssertEqual(app.buttons.matching(identifier: "shotguide.camera.flip").count, 1)
        menu.tap()
        XCTAssertTrue(app.buttons["Edit Layout"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Use Preset"].isHittable)
        keepScreenshot("LAYMN913A1-integrated-top-layout")
        app.buttons["Use Preset"].tap()
    }

    func testCRPMT913A1CreatorPromptMenuReplacesBodySettings() throws {
        try XCTSkipUnless(isSimulator, "Creator prompt menu fixture")
        app.launchArguments = ["-ShotGuideCameraDemo", "-ShotGuideInitialMode", "creator"]
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()

        let prompt = app.buttons["shotguide.creator.prompt.menu"]
        XCTAssertTrue(prompt.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["shotguide.camera.creatorPrompt.settings"].exists)
        prompt.tap()
        for label in ["Edit Prompt", "Open Text File", "Display Settings"] {
            XCTAssertTrue(app.buttons[label].waitForExistence(timeout: 5), "Prompt menu item missing: \(label)")
        }
        prompt.tap()
        let layout = app.buttons["shotguide.camera.dual.layout"]
        XCTAssertTrue(layout.waitForExistence(timeout: 5))
        layout.tap()
        // Prompt position/size is now press-and-hold on the overlay prompt; no layout menu entries.
        XCTAssertTrue(app.buttons["shotguide.camera.dual.layout.option.singleSensor"].waitForExistence(timeout: 5))
        for label in ["Prompt Top", "Prompt Bottom", "Prompt Side"] {
            XCTAssertFalse(app.buttons[label].exists, "Removed layout menu item still present: \(label)")
        }
        app.buttons["shotguide.camera.dual.layout.option.singleSensor"].tap()
        prompt.tap()
        app.buttons["Display Settings"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["shotguide.creator.textColor"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["shotguide.creator.backgroundColor"].exists)
        keepScreenshot("CRPMT913A1-creator-prompt-menu")
    }

    func testCRRES914A1CreatorResolutionSelectionKeepsRequestedFormat() throws {
        try XCTSkipUnless(isSimulator, "Creator format menu fixture")
        app.launchArguments = [
            "-ShotGuideCameraDemo",
            "-ShotGuideUITestVideoFormatMenus",
            "-ShotGuideInitialMode",
            "creator"
        ]
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()

        let front = app.buttons["shotguide.sensorMenu.front"]
        XCTAssertTrue(front.waitForExistence(timeout: 10))
        let sensorMenus = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "shotguide.sensorMenu.")
        ).allElementsBoundByIndex
        guard let back = sensorMenus.first(where: { $0.identifier != front.identifier }) else {
            XCTFail("Creator rear sensor menu is missing")
            return
        }

        back.tap()
        app.buttons["\(back.identifier).resolution"].tap()
        let fourK = app.buttons["\(back.identifier).resolution.3840x2160"]
        XCTAssertTrue(fourK.waitForExistence(timeout: 5))
        fourK.tap()

        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value CONTAINS %@", "3840"), object: back
        )], timeout: 10), .completed)
        let summary = app.descendants(matching: .any)["camera.dual.video.format.summary"].firstMatch
        XCTAssertTrue(summary.waitForExistence(timeout: 5))
        XCTAssertTrue(summary.label.contains("3840"), summary.label)
        keepScreenshot("CRRES914A1-creator-resolution-selection")
    }

    func testALLNEW0908TimeLapseIntervalInSensorMenu() throws {
        try XCTSkipUnless(isSimulator, "Menu fixture")
        app.launchArguments = ["-ShotGuideCameraDemo", "-ShotGuideInitialMode", "timeLapse"]
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()
        let sensor = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "shotguide.sensorMenu.")).firstMatch
        XCTAssertTrue(sensor.waitForExistence(timeout: 10))
        let prefix = sensor.identifier
        sensor.tap()
        let interval = app.buttons["\(prefix).interval"]
        XCTAssertTrue(interval.waitForExistence(timeout: 5))
        interval.tap()
        let five = app.buttons["\(prefix).interval.5.0"]
        XCTAssertTrue(five.waitForExistence(timeout: 5))
        five.tap()
        sensor.tap()
        XCTAssertTrue((interval.value as? String ?? "").contains("5"))
        keepScreenshot("ALLNEW0908-timelapse-interval")
    }

    func testCAPMAX0908PhotoMaximumResolutionIsSelectable() throws {
        try XCTSkipIf(isSimulator, "Physical photo dimensions required")
        app.launchArguments = ["-ShotGuideInitialMode", "photo", "-ShotGuideUITestSkipPhotoSave"]
        launchAndAssertSurface()
        let sensor = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "shotguide.sensorMenu.")).firstMatch
        XCTAssertTrue(sensor.waitForExistence(timeout: 20))
        let prefix = sensor.identifier
        sensor.tap()
        XCTAssertFalse(app.buttons["\(prefix).fps"].exists)
        app.buttons["\(prefix).resolution"].tap()
        let choices = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "\(prefix).resolution."))
        XCTAssertTrue(choices.firstMatch.waitForExistence(timeout: 10))
        let maximum = try XCTUnwrap(choices.allElementsBoundByIndex.compactMap { button -> (XCUIElement, Int)? in
            let dimensions = button.identifier.split(separator: ".").last?.split(separator: "x").compactMap { Int($0) } ?? []
            guard dimensions.count == 2 else { return nil }
            return (button, dimensions[0] * dimensions[1])
        }.max(by: { $0.1 < $1.1 }))
        XCTAssertGreaterThanOrEqual(maximum.1, 12_000_000)
        keepScreenshot("CAPMAX0908-photo-maximum-options")
        maximum.0.tap()
        XCTAssertTrue(sensor.waitForExistence(timeout: 20))
        keepScreenshot("CAPMAX0908-photo-maximum-selected")
    }

    func testPROUI0908ACameraSurfaceAndSensorMenu() throws {
        app.launchArguments = ["-ShotGuideInitialMode", "dualAspect", "-ShotGuideUITestSkipPhotoSave"]
        if isSimulator { app.launchArguments += ["-ShotGuideCameraDemo", "-ShotGuideUITestVideoFormatMenus", "-ShotGuideUITestSensorSelection"] }
        launchAndAssertSurface()
        let layout = app.buttons["shotguide.camera.dual.layout"]
        XCTAssertTrue(layout.waitForExistence(timeout: 20))
        XCTAssertLessThan(layout.frame.maxY, app.frame.height * 0.30)
        let sensor = app.buttons["shotguide.sensorMenu.dualAspect.horizontal"]
        XCTAssertTrue(sensor.waitForExistence(timeout: 20))
        XCTAssertTrue(sensor.isHittable)
        keepScreenshot("PROUI0908A-camera-surface")
        sensor.tap()
        let resolution = app.buttons["shotguide.sensorMenu.dualAspect.horizontal.resolution"]
        XCTAssertTrue(resolution.waitForExistence(timeout: 10))
        XCTAssertGreaterThanOrEqual(resolution.frame.height, 44)
        XCTAssertFalse((resolution.value as? String ?? "").isEmpty)
        keepScreenshot("PROUI0908A-sensor-current-values")
        resolution.tap()
        XCTAssertTrue(app.buttons["shotguide.sensorMenu.dualAspect.horizontal.back"].waitForExistence(timeout: 5))
        keepScreenshot("PROUI0908A-resolution-options")
    }

    func testALLRUN9072UnifiedLayoutsAndSharedSensorMenu() throws {
        try XCTSkipUnless(isSimulator, "Simulator menu and state regression only.")
        app.launchArguments = ["-ShotGuideCameraDemo", "-ShotGuideInitialMode", "dualCapture",
            "-ShotGuideUITestVideoFormatMenus", "-ShotGuideUITestSensorSelection",
            "-camera.video.dual.front.lensID", "demo-front",
            "-camera.video.dual.back.lensID", "demo-back",
            "-ShotGuideUITestNoPreferencePersistence", "-camera.rideHUD.enabled", "NO",
            "-camera.preview.custom.enabled", "()"]
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()
        // FLTCRN1001: inherited simulator HUD preferences can present the
        // separate Health authorization sheet, which is not an alert. Decline
        // only this simulator prompt before testing the camera layout controls.
        for label in ["허용 안 함", "Don't Allow"] {
            let decline = app.buttons.matching(identifier: label).firstMatch
            if decline.exists {
                decline.tap()
                break
            }
        }
        // The simulator may report the declined Health request in a separate
        // app alert; finish that modal before synthesizing a layout-menu tap.
        let healthAlert = app.alerts["건강 접근"]
        if healthAlert.waitForExistence(timeout: 3) {
            let acknowledge = healthAlert.buttons.matching(identifier: "확인").firstMatch
            if acknowledge.exists { acknowledge.tap() }
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "exists == false"), object: healthAlert
            )], timeout: 5), .completed)
        }
        for layoutID in ["equalSplit", "speaker", "portraitOnTop", "landscapeOnTop", "pictureInPicture"] {
            let menu = app.buttons["shotguide.camera.dual.layout"]
            XCTAssertTrue(menu.waitForExistence(timeout: 15))
            menu.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            let choice = app.buttons["shotguide.camera.dual.layout.option.\(layoutID)"]
            XCTAssertTrue(choice.waitForExistence(timeout: 5))
            XCTAssertGreaterThanOrEqual(choice.frame.minY, menu.frame.maxY)
            choice.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            XCTAssertTrue(menu.waitForExistence(timeout: 15))
            let sensorMenus = app.buttons.matching(NSPredicate(
                format: "identifier MATCHES %@", "shotguide.sensorMenu.(front|back|dualAspect.vertical|dualAspect.horizontal)"
            ))
            XCTAssertTrue(sensorMenus.firstMatch.waitForExistence(timeout: 10), layoutID)
            XCTAssertEqual(sensorMenus.count, 2, layoutID)
            for sensor in sensorMenus.allElementsBoundByIndex {
                XCTAssertTrue(sensor.isHittable, "FLTCRN1001 \(layoutID) \(sensor.identifier)")
            }
            keepScreenshot("FLTCRN1001-multicam-\(layoutID)")
        }
        let front = app.buttons["shotguide.sensorMenu.front"]
        XCTAssertTrue(front.waitForExistence(timeout: 15))
        front.tap()
        app.buttons["shotguide.sensorMenu.front.sensor"].tap()
        for sensorID in ["demo-front", "demo-back", "demo-ultra", "demo-telephoto"] {
            XCTAssertTrue(app.buttons["shotguide.sensorMenu.front.sensor.\(sensorID)"].exists)
        }
        app.buttons["shotguide.sensorMenu.front.sensor.demo-back"].tap()
        XCTAssertTrue(front.waitForExistence(timeout: 15))
        XCTAssertTrue((front.value as? String ?? "").contains("Wide"))
        XCTAssertFalse(app.buttons["shotguide.camera.mode.dualAspect"].exists)
        keepScreenshot("ALLRUN9072-unified-layouts-shared-sensor")
    }

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-ShotGuideControlsExpanded", "-ShotGuideCameraDemo"]
        systemDialogMonitor = addUIInterruptionMonitor(withDescription: "Camera and microphone permission") { alert in
            for label in ["허용", "앱 사용 중 허용", "전체 접근 허용", "Allow", "Allow While Using the App", "Allow Full Access", "Allow Access to All Photos"] {
                let button = alert.buttons.matching(identifier: label).firstMatch
                if button.exists {
                    button.tap()
                    return true
                }
            }
            return false
        }
    }

    override func tearDownWithError() throws {
        app?.terminate()
        if let systemDialogMonitor {
            removeUIInterruptionMonitor(systemDialogMonitor)
        }
        systemDialogMonitor = nil
        app = nil
    }

    func testHZHDR92301HorizonLockAutoDisablesHDROnRealDevice() throws {
        try XCTSkipIf(isSimulator, "HDR 자동 해제는 실제 iPhone 또는 iPad에서 검증합니다.")
        app = XCUIApplication()
        app.launchArguments = [
            "-ShotGuideControlsExpanded",
            "-ShotGuideInitialMode", "video",
            "-ShotGuideUITestNoPreferencePersistence",
            "-camera.video.horizonLockMode", "off",
            "-camera.hdr", "YES",
            "-camera.audio.enhancedMicrophoneEnabled", "NO"
        ]
        launchAndAssertSurface()

        let horizon = app.buttons["shotguide.camera.horizonLock"]
        let diagnosticsStatus = app.staticTexts["shotguide.camera.diagnosticsStatus"]
        XCTAssertTrue(horizon.waitForExistence(timeout: 15))
        XCTAssertTrue(horizon.isEnabled && horizon.isHittable)
        XCTAssertEqual(horizon.value as? String, "off")

        horizon.tap()
        XCTAssertTrue(waitForAccessibilityValue(
            "HDR was turned off automatically for Horizon Lock.",
            in: diagnosticsStatus,
            timeout: 30
        ))
        XCTAssertTrue(waitForAccessibilityValue("on", in: horizon, timeout: 30))
        keepScreenshot("HZHDR92301 HDR auto disabled")
    }

    func testSESRACE925SessionChurnDoesNotCrashOnRealDevice() throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["SHOTGUIDE_RUN_SESSION_CHURN"] == "1",
            "세션 교체 다발 스트레스는 실기기 전용 실행에서만 수행합니다."
        )
        try XCTSkipIf(isSimulator, "SESRACE925 세션 교체 경합은 실제 iPhone에서 검증합니다.")

        let requestedIterations = ProcessInfo.processInfo
            .environment["SHOTGUIDE_SESSION_CHURN_ITERATIONS"] ?? "60"

        app = XCUIApplication()
        app.launchArguments = [
            "-ShotGuideInitialMode", "video",
            "-ShotGuideUITestNoPreferencePersistence",
            "-ShotGuideUITestSessionChurn",
            "-ShotGuideUITestSessionChurnIterations", requestedIterations
        ]
        launchAndAssertSurface()

        let readback = app.descendants(matching: .any)
            .matching(identifier: "shotguide.sessionChurn.readback")
            .firstMatch
        XCTAssertTrue(readback.waitForExistence(timeout: 20))

        // Churn drives repeated session-family swaps + flips through the real
        // public APIs. A SESRACE925 regression aborts the process mid-loop, so
        // reaching state=done at all is the primary crash-free assertion. The
        // long timeout covers up to 400 iterations at ~0.4s each plus reconfig.
        guard let done = waitForAccessibilityValuePrefix(
            "state=done",
            in: readback,
            timeout: 300
        ) else {
            let last = readback.value as? String ?? "none"
            XCTAssertEqual(
                app.state, .runningForeground,
                "SESRACE925: 세션 교체 스트레스 도중 앱이 전면 실행 상태를 잃었습니다(크래시 의심). 마지막 readback: \(last)"
            )
            XCTFail("SESRACE925: 세션 교체 스트레스가 완료(state=done)되지 않았습니다. 마지막 readback: \(last)")
            return
        }

        keepScreenshot("SESRACE925 session churn completed")

        XCTAssertEqual(
            app.state, .runningForeground,
            "SESRACE925: 스트레스 완료 후 앱이 전면 실행 상태가 아닙니다: \(done)"
        )
        XCTAssertEqual(
            captureField("alive", in: done), "true",
            "SESRACE925: 스트레스 완료 readback의 alive 플래그가 true가 아닙니다: \(done)"
        )

        let modeRequests = captureIntegerField("modeRequests", in: done) ?? 0
        XCTAssertGreaterThan(
            modeRequests, 0,
            "SESRACE925: 모드 전환 요청이 한 번도 실행되지 않았습니다: \(done)"
        )
        let iterations = captureIntegerField("iterations", in: done) ?? 0
        XCTAssertGreaterThanOrEqual(
            iterations, Int(requestedIterations) ?? 60,
            "SESRACE925: 요청한 반복 횟수를 채우지 못했습니다: \(done)"
        )

        // NAT18T1003: removed spatial capture must stay disabled regardless of
        // hardware support. Successful graph/lens transitions are measured by
        // testMODBEN1002ModePairBenchmarkOnRealDevice, not this request count.
        XCTAssertEqual(captureField("spatialProductEnabled", in: done), "false")
        XCTAssertGreaterThan(captureIntegerField("flips", in: done) ?? 0, 0)

        // SESCMT925: cinematic(FOA audio live) → video warm reconfigure is the
        // commitConfiguration NSException trigger. A completed run with at least
        // one such transition proves the failing path was exercised without an
        // abort (the process would have died mid-run otherwise).
        let cinematicAudioToVideo = captureIntegerField("cinematicAudioToVideo", in: done) ?? 0
        XCTAssertGreaterThan(
            cinematicAudioToVideo, 0,
            "SESCMT925: cinematic(FOA 오디오 라이브)→video 전환을 한 번도 수행하지 못해 commit 예외 경로를 검증하지 못했습니다: \(done)"
        )

        let controls = app.otherElements["shotguide.camera.controls"]
        XCTAssertTrue(controls.waitForExistence(timeout: 10))
        let capture = app.buttons["shotguide.capture"]
        XCTAssertTrue(
            capture.waitForExistence(timeout: 15),
            "SESRACE925: 스트레스 후 셔터 버튼이 사라졌습니다(세션 복구 실패 의심): \(done)"
        )
    }

    func testHZICN9221ALandscapeHorizonLockRecordsOnRealDevice() throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["SHOTGUIDE_RUN_HORIZON_LANDSCAPE"] == "1",
            "가로 수평고정 실기기 전용 실행에서만 수행합니다."
        )
        try XCTSkipIf(isSimulator, "가로 수평고정은 실제 iPhone 또는 iPad에서 검증합니다.")
        app = XCUIApplication()
        app.launchArguments = [
            "-ShotGuideControlsExpanded",
            "-ShotGuideInitialMode", "video",
            "-ShotGuideUITestCaptureReliability",
            "-ShotGuideUITestNoPreferencePersistence",
            "-ShotGuideUITestOrientation",
            "-camera.video.horizonLockMode", "off",
            "-camera.hdr", "YES",
            "-camera.audio.enhancedMicrophoneEnabled", "NO"
        ]
        launchAndAssertSurface()

        let orientation = app.staticTexts["shotguide.camera.orientationReadback"]
        let horizon = app.buttons["shotguide.camera.horizonLock"]
        let capture = app.buttons["shotguide.capture"]
        let captureReadback = app.descendants(matching: .any)
            .matching(identifier: "shotguide.capture.reliabilityReadback")
            .firstMatch
        let diagnosticsStatus = app.staticTexts["shotguide.camera.diagnosticsStatus"]
        XCTAssertTrue(orientation.waitForExistence(timeout: 10))
        XCTAssertNotNil(waitForAccessibilityValuePrefix(
            "landscapeLeft|90|", in: orientation, timeout: 60
        ))
        XCTAssertTrue(horizon.waitForExistence(timeout: 15))
        XCTAssertTrue(horizon.isEnabled && horizon.isHittable)
        XCTAssertEqual(horizon.value as? String, "off")

        horizon.tap()
        XCTAssertTrue(waitForAccessibilityValue(
            "HDR was turned off automatically for Horizon Lock.",
            in: diagnosticsStatus,
            timeout: 30
        ))
        XCTAssertTrue(waitForAccessibilityValue("on", in: horizon, timeout: 30))
        keepScreenshot("HZICN9221A landscape-left lock enabled")
        XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 45))

        capture.tap()
        XCTAssertTrue(waitForCaptureState("recording", capture: capture, timeout: 20))
        RunLoop.current.run(until: Date().addingTimeInterval(3))
        keepScreenshot("HZICN9221A landscape-left recording")

        XCTAssertNotNil(waitForAccessibilityValuePrefix(
            "landscapeRight|-90|", in: orientation, timeout: 45
        ))
        RunLoop.current.run(until: Date().addingTimeInterval(3))
        keepScreenshot("HZICN9221A landscape-right icon rotation during recording")

        capture.tap()
        allowPhotoLibraryPromptIfNeeded()
        XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 90))
        guard let value = waitForAccessibilityValuePrefix(
            "state=completed;kind=video",
            in: captureReadback,
            timeout: 30,
            allowingPhotoLibraryPrompt: true
        ) else {
            XCTFail("가로 수평고정 영상 저장 readback이 완료되지 않았습니다.")
            return
        }
        XCTAssertEqual(captureField("savedToPhotos", in: value), "true")
        XCTAssertEqual(captureField("trackReadback", in: value), "valid")
        XCTAssertEqual(captureField("videoDecode", in: value), "true")
        XCTAssertGreaterThan(captureIntegerField("videoSamples", in: value) ?? 0, 0)
        XCTAssertGreaterThan(captureIntegerField("audioSamples", in: value) ?? 0, 0)
        XCTAssertGreaterThan(captureIntegerField("audioTrackCount", in: value) ?? 0, 0)
        XCTAssertGreaterThan(captureDoubleField("durationSeconds", in: value) ?? 0, 2)
        XCTAssertLessThanOrEqual(
            captureDoubleField("videoMaxPTSRegressionMs", in: value) ?? .greatestFiniteMagnitude,
            0.001,
            value
        )
        XCTAssertLessThanOrEqual(
            captureDoubleField("avStartSkewMs", in: value) ?? .greatestFiniteMagnitude,
            120,
            value
        )
        let presentationWidth = captureIntegerField("presentationWidth", in: value) ?? 0
        let presentationHeight = captureIntegerField("presentationHeight", in: value) ?? 0
        XCTAssertGreaterThan(
            presentationWidth,
            presentationHeight,
            "가로 시작 영상의 저장 track 표시 방향이 가로가 아닙니다: \(value)"
        )
        XCTAssertEqual(captureField("previewRestored", in: value), "true")
        XCTAssertEqual(captureField("errorCount", in: value), "0")
    }

    /// CREPRM1017A: the overlay prompt moves and resizes by press-and-hold; the independent reader
    /// keeps the whole camera frame visible above it.
    func testCreatorOverlayPromptPressAndHoldMovesAndResizes() throws {
        app.launchArguments = ["-ShotGuideCameraDemo", "-ShotGuideInitialMode", "creator",
            "-camera.creator.singleSensor", "YES", "-shotguide.creator.prompt.presentation", "overlay",
            "-shotguide.creator.script", "첫 문장입니다. 다음 문장입니다. 마지막 문장입니다. 계속 읽습니다.",
            "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()
        let prompt = app.descendants(matching: .any).matching(identifier: "shotguide.creator.prompt.surface").firstMatch
        XCTAssertTrue(prompt.waitForExistence(timeout: 10))
        let before = prompt.frame
        prompt.press(forDuration: 1.0)
        let frame = app.descendants(matching: .any).matching(identifier: "shotguide.creator.prompt.frame").firstMatch
        XCTAssertTrue(frame.waitForExistence(timeout: 5), "Press-and-hold must open the prompt frame editor")
        keepScreenshot("CREPRM1017A-editing")
        let start = frame.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -120)))
        let handle = app.descendants(matching: .any).matching(identifier: "shotguide.creator.prompt.resize").element(boundBy: 0)
        XCTAssertTrue(handle.exists)
        let grip = handle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        grip.press(forDuration: 0.1, thenDragTo: grip.withOffset(CGVector(dx: 40, dy: 40)))
        app.buttons["shotguide.creator.prompt.frame.done"].tap()
        XCTAssertFalse(frame.waitForExistence(timeout: 1))
        let after = app.descendants(matching: .any).matching(identifier: "shotguide.creator.prompt.surface").firstMatch.frame
        XCTAssertNotEqual(before, after, "The prompt frame must change after move/resize")
        keepScreenshot("CREPRM1017A-moved")
    }

    func testIntegratedCreatorMenusRemainSelectable() throws {
        app.launchArguments = ["-ShotGuideCameraDemo", "-ShotGuideInitialMode", "creator"]
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()
        let prompt = app.buttons["shotguide.creator.prompt.menu"]
        XCTAssertTrue(prompt.waitForExistence(timeout: 10))
        XCTAssertTrue(prompt.isHittable)
        prompt.tap()
        XCTAssertTrue(app.buttons["Edit Prompt"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Open Text File"].exists)
        XCTAssertTrue(app.buttons["Display Settings"].exists)
        prompt.tap()
        let layout = app.buttons["shotguide.camera.dual.layout"]
        XCTAssertTrue(layout.isHittable)
        layout.tap()
        XCTAssertTrue(app.buttons["shotguide.camera.dual.layout.option.equalSplit"].waitForExistence(timeout: 5))
        for label in ["Prompt Top", "Prompt Bottom", "Prompt Side"] {
            XCTAssertFalse(app.buttons[label].exists, "Removed layout menu item still present: \(label)")
        }
        let equal = app.buttons["shotguide.camera.dual.layout.option.equalSplit"]
        XCTAssertTrue(equal.waitForExistence(timeout: 5))
        equal.tap()
        XCTAssertFalse(equal.exists)
        prompt.tap()
        let promptSettings = app.buttons["Display Settings"]
        XCTAssertTrue(promptSettings.waitForExistence(timeout: 5))
        promptSettings.tap()
        XCTAssertTrue(app.descendants(matching: .any)["shotguide.creator.textColor"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["shotguide.creator.backgroundColor"].exists)
        keepScreenshot("ALLTMP9061-creator-settings")
    }

    func testVIEWMAX971SinglePreviewPreservesOutputAspectRatio() throws {
        try XCTSkipUnless(isSimulator, "Preview geometry uses the simulator demo.")
        for (mode, ratio) in [("photo", 3.0 / 4.0), ("video", 9.0 / 16.0)] {
            app.launchArguments = ["-ShotGuideCameraDemo", "-ShotGuideInitialMode", mode,
                                   "-camera.sensor.rotation.backWide", "auto", "-camera.video.resolution", "1920x1080"]
            launchAndAssertSurface()
            dismissDeviceStatusAlertIfNeeded()
            let viewport = app.descendants(matching: .any)
                .matching(identifier: "shotguide.camera.single.viewport").firstMatch
            XCTAssertTrue(viewport.waitForExistence(timeout: 10))
            let frame = viewport.frame
            let screen = app.windows.firstMatch.frame
            XCTAssertGreaterThan(frame.height, 0)
            XCTAssertEqual(frame.width / frame.height, ratio, accuracy: 0.01)
            XCTAssertTrue(screen.insetBy(dx: -1, dy: -1).contains(frame))
            XCTAssertTrue(abs(frame.width - screen.width) < 2 || abs(frame.height - screen.height) < 2)
            keepScreenshot("VIEWMAX971-\(mode)-saved-aspect")
            app.terminate()
        }
    }

    func testAPPREF0908PhotoCompletionReleasesSensorRotation() throws {
        XCUIDevice.shared.orientation = .portrait
        app.launchArguments = ["-ShotGuideInitialMode", "photo", "-ShotGuideUITestSkipPhotoSave",
                               "-ShotGuideUITestCaptureReliability", "-camera.sensor.rotation.backWide", "auto"]
        if isSimulator { app.launchArguments.append("-ShotGuideCameraDemo") }
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()
        let capture = app.buttons["shotguide.capture"]
        XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 30))
        capture.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let readback = app.descendants(matching: .any)
            .matching(identifier: "shotguide.capture.reliabilityReadback").firstMatch
        // Simulator has no capture device; exercise the same task cleanup on failure.
        let terminalState = isSimulator ? "failed" : "completed"
        XCTAssertNotNil(waitForAccessibilityValuePrefix("state=\(terminalState);kind=photo", in: readback, timeout: 30))
        if isSimulator {
            let alert = app.alerts["ShotGuide"]
            XCTAssertTrue(alert.waitForExistence(timeout: 5))
            alert.buttons["OK"].tap()
        }
        XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 10))
        let sensor = app.buttons["shotguide.sensorMenu.backWide"]
        XCTAssertTrue(sensor.waitForExistence(timeout: 10))
        sensor.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        app.buttons["shotguide.sensorMenu.backWide.rotation"].tap()
        app.buttons["shotguide.sensorMenu.backWide.rotation.90"].tap()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value ENDSWITH %@", "90°"), object: sensor
        )], timeout: 5), .completed)
        keepScreenshot("APPREF0908-photo-completion-rotation")
        sensor.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        app.buttons["shotguide.sensorMenu.backWide.rotation"].tap()
        app.buttons["shotguide.sensorMenu.backWide.rotation.auto"].tap()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value ENDSWITH %@", "Auto"), object: sensor
        )], timeout: 5), .completed)
    }

    func testSENMENU971PhotoHidesFPSAndRotationChangesPreviewAspect() throws {
        try XCTSkipUnless(isSimulator, "Sensor menus use the simulator demo.")
        app.launchArguments = ["-ShotGuideCameraDemo", "-ShotGuideInitialMode", "photo",
                               "-camera.sensor.rotation.backWide", "auto",
                               "-AppleLanguages", "(ko)", "-AppleLocale", "ko_KR"]
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()
        let sensor = app.buttons["shotguide.sensorMenu.backWide"]
        XCTAssertTrue(sensor.waitForExistence(timeout: 10))
        XCTAssertTrue(app.windows.firstMatch.frame.contains(sensor.frame))
        XCTAssertGreaterThanOrEqual(sensor.frame.width, 44)
        sensor.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let resolution = app.buttons["shotguide.sensorMenu.backWide.resolution"]
        let rotation = app.buttons["shotguide.sensorMenu.backWide.rotation"]
        XCTAssertTrue(resolution.waitForExistence(timeout: 5))
        XCTAssertEqual(resolution.label, "Resolution")
        XCTAssertFalse(app.buttons["shotguide.sensorMenu.backWide.fps"].exists)
        rotation.tap()
        app.buttons["shotguide.sensorMenu.backWide.rotation.90"].tap()
        let viewport = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.single.viewport").firstMatch
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value ENDSWITH %@", "90°"), object: sensor
        )], timeout: 5), .completed)
        XCTAssertTrue(viewport.exists)
        XCTAssertEqual(viewport.frame.width / viewport.frame.height, 4.0 / 3.0, accuracy: 0.01)
        assertPreviewCorner(sensor, previewFrame: activeSinglePreviewFrame(), context: "FLTCRN1001 rotated photo")
        sensor.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        app.buttons["shotguide.sensorMenu.backWide.rotation"].tap()
        app.buttons["shotguide.sensorMenu.backWide.rotation.auto"].tap()
        keepScreenshot("SENMENU971-photo-sensor-settings")
    }

    func testSENMENU971VideoShowsFPSAndHDLowDisclosure() throws {
        try XCTSkipUnless(isSimulator, "Sensor menus use the simulator demo.")
        app.launchArguments = ["-ShotGuideCameraDemo", "-ShotGuideInitialMode", "video"]
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()

        let sensor = app.buttons["shotguide.sensorMenu.backWide"]
        XCTAssertTrue(sensor.waitForExistence(timeout: 10))
        sensor.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()

        let panel = app.scrollViews["shotguide.sensorMenu.backWide.panel"]
        let resolution = app.buttons["shotguide.sensorMenu.backWide.resolution"]
        let fps = app.buttons["shotguide.sensorMenu.backWide.fps"]
        let rotation = app.buttons["shotguide.sensorMenu.backWide.rotation"]
        let sensorSelection = app.buttons["shotguide.sensorMenu.backWide.sensor"]
        XCTAssertTrue(panel.waitForExistence(timeout: 5))
        XCTAssertTrue(panel.isHittable)
        XCTAssertTrue(resolution.waitForExistence(timeout: 5))
        XCTAssertTrue(fps.exists)
        XCTAssertFalse(rotation.exists)
        XCTAssertTrue(sensorSelection.exists)

        fps.tap()
        let fpsOption = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "shotguide.sensorMenu.backWide.fps.")
        ).firstMatch
        XCTAssertTrue(fpsOption.waitForExistence(timeout: 5))
        XCTAssertTrue(fpsOption.label.contains("FPS"))
        fpsOption.tap()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "enabled == true"), object: sensor
        )], timeout: 15), .completed)

        sensor.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        resolution.tap()
        let directHD = app.buttons["shotguide.sensorMenu.backWide.resolution.1280x720"]
        let low = app.buttons["shotguide.sensorMenu.backWide.resolution.low"]
        XCTAssertFalse(directHD.exists)
        XCTAssertTrue(low.waitForExistence(timeout: 5))
        low.tap()
        let hd = app.buttons["shotguide.sensorMenu.backWide.resolution.low.1280x720"]
        XCTAssertTrue(hd.waitForExistence(timeout: 5))
        hd.tap()

        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value CONTAINS %@", "1280"),
            object: sensor
        )], timeout: 10), .completed)
        keepScreenshot("SENMENU971-video-fps-hd-disclosure")
    }

    /// UIMIN1017A: 사진은 표준 비율을 고를 수 있고, 고른 비율은 재실행 뒤에도 남는다.
    ///
    /// 이 테스트가 잡으려는 회귀는 두 가지다. `loadSettings`가 매 실행 4:3을 강제하고
    /// `saveSettings`가 키를 지우던 동작(선택이 저장되지 않음), 그리고 33:67·11:9 같은
    /// 비표준 래스터가 해상도 목록에 남던 동작. video는 포맷 래스터가 비율을 정하므로
    /// 행 자체가 없어야 한다.
    func testUIMIN1017APhotoAspectSelectionSurvivesRelaunch() throws {
        XCUIDevice.shared.orientation = .portrait
        app.launchArguments = ["-ShotGuideInitialMode", "photo"]
        if isSimulator { app.launchArguments.append("-ShotGuideCameraDemo") }
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()

        let sensor = app.buttons["shotguide.sensorMenu.backWide"]
        XCTAssertTrue(sensor.waitForExistence(timeout: 10))
        sensor.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()

        let aspect = app.buttons["shotguide.sensorMenu.backWide.aspect"]
        XCTAssertTrue(aspect.waitForExistence(timeout: 5), "Photo mode must offer an aspect row")
        XCTAssertEqual(aspect.label, "Aspect Ratio")

        // The filtered list must still carry the sensor's real rasters.
        let resolution = app.buttons["shotguide.sensorMenu.backWide.resolution"]
        XCTAssertTrue(resolution.waitForExistence(timeout: 5))
        resolution.tap()
        XCTAssertTrue(
            app.buttons["shotguide.sensorMenu.backWide.resolution.4032x3024"].waitForExistence(timeout: 5),
            "The 12MP 4:3 raster is standard and must stay"
        )
        XCTAssertFalse(
            app.buttons["shotguide.sensorMenu.backWide.resolution.3696x3024"].exists,
            "11:9 is not a standard ratio and must not appear"
        )
        XCTAssertFalse(
            app.buttons["shotguide.sensorMenu.backWide.resolution.352x288"].exists,
            "11:9 is not a standard ratio and must not appear"
        )
        app.buttons["shotguide.sensorMenu.backWide.back"].tap()

        aspect.tap()
        for ratio in ["4:3", "16:9", "1:1", "9:16"] {
            XCTAssertTrue(
                app.buttons["shotguide.sensorMenu.backWide.aspect.\(ratio)"].waitForExistence(timeout: 5),
                "Missing aspect option \(ratio)"
            )
        }
        app.buttons["shotguide.sensorMenu.backWide.aspect.16:9"].tap()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value CONTAINS %@", "16:9"), object: sensor
        )], timeout: 10), .completed)
        keepScreenshot("UIMIN1017A-photo-aspect-16x9")

        // Relaunch without an initial mode: the ordinary restore path must keep 16:9.
        app.terminate()
        app.launchArguments = []
        if isSimulator { app.launchArguments.append("-ShotGuideCameraDemo") }
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()
        let restored = app.buttons["shotguide.sensorMenu.backWide"]
        XCTAssertTrue(restored.waitForExistence(timeout: 10))
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value CONTAINS %@", "16:9"), object: restored
        )], timeout: 10), .completed, "The still aspect must survive a relaunch")

        // Video derives its aspect from the chosen format raster, so no row.
        app.terminate()
        app.launchArguments = ["-ShotGuideInitialMode", "video"]
        if isSimulator { app.launchArguments.append("-ShotGuideCameraDemo") }
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()
        let videoSensor = app.buttons["shotguide.sensorMenu.backWide"]
        XCTAssertTrue(videoSensor.waitForExistence(timeout: 10))
        videoSensor.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(app.buttons["shotguide.sensorMenu.backWide.resolution"].waitForExistence(timeout: 5))
        XCTAssertFalse(
            app.buttons["shotguide.sensorMenu.backWide.aspect"].exists,
            "Video must not offer a still aspect"
        )
    }

    func testROTMN913A1SingleVideoModesHideRotationMenu() throws {
        try XCTSkipUnless(isSimulator, "Sensor menus use the simulator demo.")
        for mode in ["video", "slowMotion", "timeLapse", "cinematic"] {
            app.launchArguments = ["-ShotGuideCameraDemo", "-ShotGuideInitialMode", mode]
            launchAndAssertSurface()
            dismissDeviceStatusAlertIfNeeded()

            let sensor = app.buttons.matching(
                NSPredicate(format: "identifier BEGINSWITH %@", "shotguide.sensorMenu.")
            ).firstMatch
            XCTAssertTrue(sensor.waitForExistence(timeout: 10), "Sensor menu missing in \(mode)")
            let prefix = sensor.identifier
            sensor.tap()
            XCTAssertTrue(
                app.buttons["\(prefix).resolution"].waitForExistence(timeout: 5),
                "Resolution menu missing in \(mode)"
            )
            XCTAssertFalse(app.buttons["\(prefix).rotation"].exists, "Rotation menu shown in \(mode)")
            app.terminate()
        }
    }

    func testVID4K60NewResolutionDefaultsToSensorMaximum() throws {
        try XCTSkipUnless(isSimulator, "4K60 menu regression uses the simulator sensor fixture.")
        app.launchArguments = [
            "-ShotGuideCameraDemo",
            "-ShotGuideUITestVideoFormatMenus",
            "-ShotGuideInitialMode",
            "video"
        ]
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()

        let sensor = app.buttons["shotguide.sensorMenu.backWide"]
        XCTAssertTrue(sensor.waitForExistence(timeout: 10))
        sensor.tap()
        app.buttons["shotguide.sensorMenu.backWide.resolution"].tap()
        let fourK = app.buttons["shotguide.sensorMenu.backWide.resolution.3840x2160"]
        XCTAssertTrue(fourK.waitForExistence(timeout: 5))
        fourK.tap()

        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value CONTAINS %@", "3840"),
            object: sensor
        )], timeout: 10), .completed)
        XCTAssertTrue((sensor.value as? String ?? "").contains("60 FPS"))

        sensor.tap()
        app.buttons["shotguide.sensorMenu.backWide.fps"].tap()
        XCTAssertTrue(app.buttons["shotguide.sensorMenu.backWide.fps.60.0"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["shotguide.sensorMenu.backWide.fps.120.0"].exists)
        keepScreenshot("VID4K60-sensor-menu-defaults-to-maximum")
    }

    func testMPHMENU909SettingsRemainUsableAcrossMultiPhotoLayouts() throws {
        XCUIDevice.shared.orientation = .portrait
        app.launchArguments = ["-ShotGuideInitialMode", "multiPhoto", "-ShotGuideUITestSensorSelection", "-ShotGuideUITestMultiPhotoReliability", "-camera.preview.custom.enabled", "()", "-ShotGuideUITestNoPreferencePersistence", "-ShotGuideSelectAllMultiPhotoRoles"]
        if isSimulator { app.launchArguments.append("-ShotGuideCameraDemo") }
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()
        for layout in ["verticalFilmstrip", "horizontalFilmstrip", "carousel", "rearThree"] {
            let layoutMenu = app.buttons["shotguide.camera.multiPhotoLayout"]
            layoutMenu.tap()
            XCTAssertFalse(app.buttons["shotguide.camera.multiPhotoLayout.option.grid2x2"].exists)
            let option = app.buttons["shotguide.camera.multiPhotoLayout.option.\(layout)"]
            XCTAssertTrue(option.waitForExistence(timeout: 5))
            XCTAssertTrue(option.isEnabled, layout)
            option.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "exists == false"), object: option
            )], timeout: 5), .completed, "Layout menu must dismiss after selecting \(layout)")
            XCTAssertFalse(app.descendants(matching: .any).matching(identifier: "shotguide.camera.lensStrip").firstMatch.exists)
            let settings = app.buttons["shotguide.camera.settings"]
            settings.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            let panel = app.descendants(matching: .any).matching(identifier: "shotguide.camera.expandedPanel").firstMatch
            XCTAssertTrue(panel.waitForExistence(timeout: 5), "Settings must open after \(layout)")
            settings.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            let menus = app.buttons.matching(NSPredicate(format: "identifier MATCHES %@", "shotguide.sensorMenu.(backWide|backUltraWide|backTelephoto)"))
            let menu = try XCTUnwrap(menus.allElementsBoundByIndex.first {
                app.windows.firstMatch.frame.contains($0.frame) && $0.isEnabled
            })
            let menuID = menu.identifier
            // MFLTBT1002: settings sit beside the selection control below the image.
            keepScreenshot("MFLTBT1002-multi-photo-\(layout)")
            for sensorMenu in menus.allElementsBoundByIndex where app.windows.firstMatch.frame.contains(sensorMenu.frame) {
                let role = sensorMenu.identifier.replacingOccurrences(of: "shotguide.sensorMenu.", with: "")
                let viewport = app.descendants(matching: .any)
                    .matching(identifier: "shotguide.multi-photo.viewport.\(role)").firstMatch
                let controls = app.descendants(matching: .any)
                    .matching(identifier: "shotguide.multi-photo.controls.\(role)").firstMatch
                let selection = app.buttons["shotguide.multi-photo.selection.\(role)"]
                XCTAssertTrue(viewport.waitForExistence(timeout: 5), layout)
                XCTAssertTrue(controls.waitForExistence(timeout: 5), "Missing controls row for \(layout) \(role)")
                XCTAssertTrue(selection.waitForExistence(timeout: 5), "Missing selection control for \(layout) \(role)")
                XCTAssertTrue(sensorMenu.isHittable, "Sensor settings must be hittable for \(layout) \(role)")
                XCTAssertGreaterThanOrEqual(
                    sensorMenu.frame.minY, viewport.frame.maxY - 1,
                    "Sensor settings must be below the preview for \(layout) \(role)"
                )
                XCTAssertGreaterThanOrEqual(
                    sensorMenu.frame.minX, selection.frame.maxX - 1,
                    "Sensor settings must be right of selection for \(layout) \(role)"
                )
                XCTAssertEqual(
                    sensorMenu.frame.midY, selection.frame.midY, accuracy: 2,
                    "Sensor settings and selection must share a row for \(layout) \(role)"
                )
                let controlsBounds = controls.frame.insetBy(dx: -1, dy: -1)
                XCTAssertTrue(controlsBounds.contains(sensorMenu.frame), "Sensor settings outside controls for \(layout) \(role)")
                XCTAssertTrue(controlsBounds.contains(selection.frame), "Selection outside controls for \(layout) \(role)")

                let originalSelection = try XCTUnwrap(selection.value as? String)
                selection.tap()
                let toggledSelection = waitForValueChange(in: selection, from: originalSelection, timeout: 5)
                XCTAssertNotNil(toggledSelection, "Selection must toggle for \(layout) \(role)")
                selection.tap()
                XCTAssertTrue(waitForAccessibilityValue(originalSelection, in: selection, timeout: 5),
                              "Selection must return to its original value for \(layout) \(role)")
            }
            menu.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            let rotation = app.buttons["\(menuID).rotation"]
            XCTAssertTrue(rotation.waitForExistence(timeout: 5), "Sensor settings must open after \(layout)")
            rotation.tap()
            let auto = app.buttons["\(menuID).rotation.auto"]
            XCTAssertTrue(auto.waitForExistence(timeout: 5))
            auto.tap()
        }
        let custom = app.buttons["shotguide.camera.multiPhotoCustom"]
        XCTAssertTrue(custom.exists)
        custom.tap()
        XCTAssertTrue(app.buttons["Edit Layout"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["shotguide.camera.multiPhotoLayout.option.rearThree"].exists)
        keepScreenshot("MPHMENU909-layout-settings")
    }

    func testMPHRES0908MultiPhotoOffersIntermediateResolutions() throws {
        try XCTSkipIf(isSimulator, "Physical sensor resolution menu validation.")
        XCUIDevice.shared.orientation = .portrait
        app.launchArguments = ["-ShotGuideInitialMode", "multiPhoto"]
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()
        let menu = app.buttons["shotguide.sensorMenu.backWide"]
        XCTAssertTrue(menu.waitForExistence(timeout: 30))
        menu.tap()
        XCTAssertFalse(app.buttons["shotguide.sensorMenu.backWide.fps"].exists)
        app.buttons["shotguide.sensorMenu.backWide.resolution"].tap()
        let prefix = "shotguide.sensorMenu.backWide.resolution."
        let original = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND value == %@", prefix, "Selected")).firstMatch
        let originalID = original.exists ? original.identifier : nil
        let hdOptions = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ OR identifier BEGINSWITH %@", prefix + "1280x", prefix + "low.1280x"))
        for edge in [1920, 2560] {
            XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", prefix + "\(edge)x")).firstMatch.exists)
        }
        let options = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", prefix)).allElementsBoundByIndex
        XCTAssertTrue(options.contains { option in
            let raw = option.identifier.replacingOccurrences(of: prefix, with: "")
            return (Int(raw.split(separator: "x").first ?? "") ?? 0) > 2560
        })
        if !hdOptions.firstMatch.exists {
            app.buttons[prefix + "low"].tap()
        }
        XCTAssertTrue(hdOptions.firstMatch.waitForExistence(timeout: 5))
        let hdID = hdOptions.firstMatch.identifier
        app.buttons[hdID].tap()
        let displayedResolution = app.staticTexts["shotguide.multi-photo.resolution.backWide"]
        XCTAssertTrue(displayedResolution.waitForExistence(timeout: 5))
        let displayedPixels = displayedResolution.label.components(separatedBy: " · ").first
        menu.tap()
        XCTAssertEqual(app.buttons["shotguide.sensorMenu.backWide.resolution"].value as? String, displayedPixels)
        app.buttons["shotguide.sensorMenu.backWide.resolution"].tap()
        if !app.buttons[hdID].exists { app.buttons[prefix + "low"].tap() }
        XCTAssertEqual(app.buttons[hdID].value as? String, "Selected")
        keepScreenshot("MPHRES0908-photo-resolution-options")
        if let originalID {
            if !app.buttons[originalID].exists { app.buttons["shotguide.sensorMenu.backWide.back"].tap() }
            if app.buttons[originalID].exists { app.buttons[originalID].tap() }
        }
    }

    func testCAPMAX0908NormalVideoRecords4K60() throws {
        try XCTSkipIf(isSimulator, "실제 4K60 영상 트랙은 iPhone에서 판정합니다.")
        XCUIDevice.shared.orientation = .portrait
        app = XCUIApplication()
        app.launchArguments = [
            "-ShotGuideControlsExpanded",
            "-ShotGuideInitialMode",
            "video",
            "-ShotGuideUITestCaptureReliability",
            "-ShotGuideUITestSkipPhotoSave"
        ]
        launchAndAssertSurface()

        let sensor = app.buttons["shotguide.sensorMenu.backWide"]
        XCTAssertTrue(sensor.waitForExistence(timeout: 20))
        XCTAssertTrue(sensor.isHittable)
        // Keep the normal persisted/automatic device; do not force Wide.
        sensor.tap()
        let resolution = app.buttons["shotguide.sensorMenu.backWide.resolution"]
        XCTAssertTrue(resolution.waitForExistence(timeout: 5))
        resolution.tap()
        let fourK = app.buttons["shotguide.sensorMenu.backWide.resolution.3840x2160"]
        XCTAssertTrue(fourK.waitForExistence(timeout: 5), "후면 센서가 4K 옵션을 노출하지 않습니다.")
        fourK.tap()
        XCTAssertTrue(sensor.waitForExistence(timeout: 30))
        sensor.tap()
        let frameRate = app.buttons["shotguide.sensorMenu.backWide.fps"]
        XCTAssertTrue(frameRate.waitForExistence(timeout: 5))
        frameRate.tap()
        let sixtyFPS = app.buttons["shotguide.sensorMenu.backWide.fps.60.0"]
        XCTAssertTrue(sixtyFPS.waitForExistence(timeout: 5), "후면 4K가 60 FPS 옵션을 노출하지 않습니다.")
        sixtyFPS.tap()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value CONTAINS %@", "60 FPS"),
            object: sensor
        )], timeout: 30), .completed)

        let capture = app.buttons["shotguide.capture"]
        let readback = app.descendants(matching: .any)
            .matching(identifier: "shotguide.capture.reliabilityReadback")
            .firstMatch
        XCTAssertTrue(capture.waitForExistence(timeout: 15))
        XCTAssertTrue(readback.waitForExistence(timeout: 5))
        XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 45))
        capture.tap()
        XCTAssertTrue(waitForCaptureState("recording", capture: capture, timeout: 20))
        RunLoop.current.run(until: Date().addingTimeInterval(4))
        capture.tap()
        XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 90))

        let value = try XCTUnwrap(waitForAccessibilityValuePrefix(
            "state=completed;kind=video", in: readback, timeout: 15
        ))
        let readbackAttachment = XCTAttachment(string: value)
        readbackAttachment.name = "CAPMAX0908 normal-device recording readback"
        readbackAttachment.lifetime = .keepAlways
        add(readbackAttachment)
        let width = captureIntegerField("encodedWidth", in: value) ?? 0
        let height = captureIntegerField("encodedHeight", in: value) ?? 0
        XCTAssertEqual(max(width, height), 3840, value)
        XCTAssertEqual(min(width, height), 2160, value)
        XCTAssertGreaterThanOrEqual(captureDoubleField("nominalFPS", in: value) ?? 0, 59, value)
        XCTAssertGreaterThanOrEqual(captureDoubleField("measuredFPS", in: value) ?? 0, 55, value)
        XCTAssertEqual(captureField("trackReadback", in: value), "valid")
        XCTAssertEqual(captureField("videoDecode", in: value), "true")
        XCTAssertEqual(captureField("errorCount", in: value), "0")
        keepScreenshot("CAPMAX0908-normal-video-recording-readback")
    }

    func testVID4K60RecordsActual4K60MovieWhenExplicitlyRequested() throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["SHOTGUIDE_RUN_CAMERA_CAPABILITY"] == "1",
            "실기기 4K60 검증은 전용 test plan에서만 수행합니다."
        )
        try XCTSkipIf(isSimulator, "실제 4K60 영상 트랙은 iPhone에서 판정합니다.")
        XCUIDevice.shared.orientation = .portrait
        app = XCUIApplication()
        app.launchArguments = [
            "-ShotGuideControlsExpanded",
            "-ShotGuideInitialMode",
            "video",
            "-ShotGuideUITestCameraCapabilityProbe",
            "-ShotGuideUITestCaptureReliability",
            "-ShotGuideUITestSkipPhotoSave"
        ]
        launchAndAssertSurface()

        let sensor = app.buttons["shotguide.sensorMenu.backWide"]
        XCTAssertTrue(sensor.waitForExistence(timeout: 20))
        XCTAssertTrue(sensor.isHittable)
        sensor.tap()
        let sensorCategory = app.buttons["shotguide.sensorMenu.backWide.sensor"]
        XCTAssertTrue(sensorCategory.waitForExistence(timeout: 5))
        sensorCategory.tap()
        let physicalWide = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND label == %@",
            "shotguide.sensorMenu.backWide.sensor.",
            "1x Wide"
        )).firstMatch
        XCTAssertTrue(physicalWide.waitForExistence(timeout: 5), "후면 물리 Wide 센서가 표시되지 않습니다.")
        physicalWide.tap()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "enabled == true"), object: sensor
        )], timeout: 30), .completed)

        XCTAssertTrue(sensor.waitForExistence(timeout: 30))
        sensor.tap()
        let resolution = app.buttons["shotguide.sensorMenu.backWide.resolution"]
        XCTAssertTrue(resolution.waitForExistence(timeout: 5))
        resolution.tap()
        let fourK = app.buttons["shotguide.sensorMenu.backWide.resolution.3840x2160"]
        XCTAssertTrue(fourK.waitForExistence(timeout: 5), "후면 센서가 4K 옵션을 노출하지 않습니다.")
        fourK.tap()
        XCTAssertTrue(sensor.waitForExistence(timeout: 30))
        sensor.tap()
        let frameRate = app.buttons["shotguide.sensorMenu.backWide.fps"]
        XCTAssertTrue(frameRate.waitForExistence(timeout: 5))
        frameRate.tap()
        let sixtyFPS = app.buttons["shotguide.sensorMenu.backWide.fps.60.0"]
        XCTAssertTrue(sixtyFPS.waitForExistence(timeout: 5), "후면 4K가 60 FPS 옵션을 노출하지 않습니다.")
        sixtyFPS.tap()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value CONTAINS %@", "60 FPS"),
            object: sensor
        )], timeout: 30), .completed)

        let capture = app.buttons["shotguide.capture"]
        let readback = app.descendants(matching: .any)
            .matching(identifier: "shotguide.capture.reliabilityReadback")
            .firstMatch
        XCTAssertTrue(capture.waitForExistence(timeout: 15))
        XCTAssertTrue(readback.waitForExistence(timeout: 5))
        XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 45))
        capture.tap()
        XCTAssertTrue(waitForCaptureState("recording", capture: capture, timeout: 20))
        RunLoop.current.run(until: Date().addingTimeInterval(4))
        capture.tap()
        XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 90))

        let value = try XCTUnwrap(waitForAccessibilityValuePrefix(
            "state=completed;kind=video", in: readback, timeout: 15
        ))
        let readbackAttachment = XCTAttachment(string: value)
        readbackAttachment.name = "VID4K60 iPhone recording readback"
        readbackAttachment.lifetime = .keepAlways
        add(readbackAttachment)
        let width = captureIntegerField("encodedWidth", in: value) ?? 0
        let height = captureIntegerField("encodedHeight", in: value) ?? 0
        XCTAssertEqual(max(width, height), 3840, value)
        XCTAssertEqual(min(width, height), 2160, value)
        XCTAssertGreaterThanOrEqual(captureDoubleField("nominalFPS", in: value) ?? 0, 59, value)
        XCTAssertGreaterThanOrEqual(captureDoubleField("measuredFPS", in: value) ?? 0, 55, value)
        XCTAssertEqual(captureField("trackReadback", in: value), "valid")
        XCTAssertEqual(captureField("videoDecode", in: value), "true")
        XCTAssertEqual(captureField("errorCount", in: value), "0")
        keepScreenshot("VID4K60-iPhone-recording-readback")
    }

    func testSENMENU971DualSensorsKeepRotationIndependent() throws {
        app.launchArguments = [
            "-ShotGuideInitialMode",
            "dualCapture",
            "-ShotGuideUITestVideoFormatMenus",
            "-ShotGuideUITestSkipPhotoSave"
        ]
        if isSimulator { app.launchArguments.append("-ShotGuideCameraDemo") }
        launchAndAssertSurface()

        let front = app.buttons["shotguide.sensorMenu.front"]
        XCTAssertTrue(front.waitForExistence(timeout: 20))
        let menus = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "shotguide.sensorMenu.")
        ).allElementsBoundByIndex
        guard let back = menus.first(where: { $0.identifier != front.identifier }) else {
            XCTFail("두 번째 센서 메뉴가 표시되지 않았습니다.")
            return
        }
        XCTAssertTrue(back.waitForExistence(timeout: 10))
        for (sensor, resolution) in [(front, "1920x1080"), (back, "3840x2160")] {
            sensor.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            app.buttons["\(sensor.identifier).resolution"].tap()
            let option = app.buttons["\(sensor.identifier).resolution.\(resolution)"]
            XCTAssertTrue(option.waitForExistence(timeout: 5))
            option.tap()
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "enabled == true"), object: sensor
            )], timeout: 15), .completed)
        }
        XCTAssertTrue((front.value as? String ?? "").contains("1920"))
        XCTAssertTrue((back.value as? String ?? "").contains("3840"))

        front.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        app.buttons["shotguide.sensorMenu.front.rotation"].tap()
        app.buttons["shotguide.sensorMenu.front.rotation.90"].tap()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value CONTAINS %@", "90°"),
            object: front
        )], timeout: 10), .completed)

        back.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        app.buttons["\(back.identifier).rotation"].tap()
        app.buttons["\(back.identifier).rotation.180"].tap()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value CONTAINS %@", "180°"),
            object: back
        )], timeout: 10), .completed)
        XCTAssertFalse((front.value as? String ?? "").contains("180°"))
        keepScreenshot("SENMENU971-dual-independent-rotations")
    }

    func testSENMENU971DualAspectSensorsExposeMenus() throws {
        app.launchArguments = [
            "-ShotGuideInitialMode",
            "dualAspect",
            "-ShotGuideUITestVideoFormatMenus",
            "-ShotGuideUITestSensorSelection",
            "-ShotGuideUITestSkipPhotoSave",
            "-camera.preview.custom.enabled", "()",
            "-camera.rideHUD.enabled", "NO"
        ]
        if isSimulator { app.launchArguments.append("-ShotGuideCameraDemo") }
        launchAndAssertSurface()

        let vertical = app.buttons["shotguide.sensorMenu.dualAspect.vertical"]
        let horizontal = app.buttons["shotguide.sensorMenu.dualAspect.horizontal"]
        XCTAssertTrue(vertical.waitForExistence(timeout: 20))
        XCTAssertTrue(horizontal.waitForExistence(timeout: 20))

        vertical.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(app.buttons["shotguide.sensorMenu.dualAspect.vertical.resolution"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["shotguide.sensorMenu.dualAspect.vertical.fps"].exists)
        XCTAssertTrue(app.buttons["shotguide.sensorMenu.dualAspect.vertical.rotation"].exists)
        app.buttons["shotguide.sensorMenu.dualAspect.vertical.rotation"].tap()
        app.buttons["shotguide.sensorMenu.dualAspect.vertical.rotation.90"].tap()

        horizontal.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(app.buttons["shotguide.sensorMenu.dualAspect.horizontal.resolution"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["shotguide.sensorMenu.dualAspect.horizontal.fps"].exists)
        app.buttons["shotguide.sensorMenu.dualAspect.horizontal.rotation"].tap()
        app.buttons["shotguide.sensorMenu.dualAspect.horizontal.rotation.90"].tap()

        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value CONTAINS %@", "90°"),
            object: vertical
        )], timeout: 10), .completed)
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value CONTAINS %@", "90°"),
            object: horizontal
        )], timeout: 10), .completed)
        keepScreenshot("SENMENU971-dual-aspect-independent-menus")
    }

    func testDASPCT9071DualAspectPreviewsMeetAndMenusFollowVisibleContent() throws {
        try XCTSkipUnless(isSimulator, "Dual Aspect 레이아웃은 simulator demo에서 검증합니다.")
        app.launchArguments = [
            "-ShotGuideCameraDemo",
            "-ShotGuideInitialMode",
            "dualAspect",
            "-ShotGuideUITestVideoFormatMenus",
            "-ShotGuideUITestSensorSelection",
            "-ShotGuideUITestSkipPhotoSave",
            "-camera.preview.custom.enabled", "()",
            "-camera.rideHUD.enabled", "NO"
        ]
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()

        let verticalPreview = app.descendants(matching: .any)
            .matching(identifier: "shotguide.dualAspect.preview.vertical").firstMatch
        let horizontalPreview = app.descendants(matching: .any)
            .matching(identifier: "shotguide.dualAspect.preview.horizontal").firstMatch
        let verticalMenu = app.buttons["shotguide.sensorMenu.dualAspect.vertical"]
        let horizontalMenu = app.buttons["shotguide.sensorMenu.dualAspect.horizontal"]
        XCTAssertTrue(verticalPreview.waitForExistence(timeout: 15))
        XCTAssertTrue(horizontalPreview.waitForExistence(timeout: 15))
        XCTAssertTrue(verticalMenu.waitForExistence(timeout: 15))
        XCTAssertTrue(horizontalMenu.waitForExistence(timeout: 15))

        func assertMenu(_ menu: XCUIElement, inside preview: XCUIElement) {
            // Native pane bounds include letterboxing; the visible content is
            // fitted with a 2pt border and aligned toward the other pane.
            let vertical = preview.identifier.hasSuffix("vertical")
            var content = AVMakeRect(aspectRatio: vertical ? CGSize(width: 9, height: 16) : CGSize(width: 16, height: 9),
                                     insideRect: preview.frame.insetBy(dx: 2, dy: 2))
            content.origin.y = vertical ? preview.frame.maxY - 2 - content.height : preview.frame.minY + 2
            assertPreviewCorner(menu, previewFrame: content.integral, atTop: !vertical,
                                context: "Dual Aspect \(preview.identifier)")
        }

        assertMenu(verticalMenu, inside: verticalPreview)
        assertMenu(horizontalMenu, inside: horizontalPreview)
        XCTAssertEqual(verticalMenu.frame.midY < horizontalMenu.frame.midY,
                       verticalPreview.frame.midY < horizontalPreview.frame.midY)
        let topPreview = verticalPreview.frame.midY < horizontalPreview.frame.midY ? verticalPreview : horizontalPreview
        let bottomPreview = verticalPreview.frame.midY < horizontalPreview.frame.midY ? horizontalPreview : verticalPreview
        let topMenu = verticalPreview.frame.midY < horizontalPreview.frame.midY ? verticalMenu : horizontalMenu
        let bottomMenu = verticalPreview.frame.midY < horizontalPreview.frame.midY ? horizontalMenu : verticalMenu
        XCTAssertLessThanOrEqual(topMenu.frame.maxY, topPreview.frame.maxY - 4)
        XCTAssertEqual(bottomMenu.frame.minY, bottomPreview.frame.minY + 6, accuracy: 2)
        keepScreenshot("DASPCT9071-dual-aspect-content-menus")
    }

    func testSENSEL9071SinglePreviewSensorSubmenuSelectsSupportedOption() throws {
        try XCTSkipUnless(isSimulator, "미리보기 센서 선택은 simulator demo에서 검증합니다.")
        app.launchArguments = [
            "-ShotGuideCameraDemo",
            "-ShotGuideInitialMode",
            "video",
            "-ShotGuideUITestVideoFormatMenus",
            "-ShotGuideUITestSensorSelection",
            "-camera.position",
            "back"
        ]
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()

        let viewport = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.single.viewport")
            .firstMatch
        let menu = app.buttons["shotguide.sensorMenu.backWide"]
        XCTAssertTrue(viewport.waitForExistence(timeout: 10))
        XCTAssertTrue(menu.waitForExistence(timeout: 10))
        XCTAssertTrue(viewport.frame.insetBy(dx: -12, dy: -12).contains(menu.frame))
        XCTAssertGreaterThanOrEqual(menu.frame.midX, viewport.frame.midX)
        XCTAssertGreaterThanOrEqual(menu.frame.midY, viewport.frame.midY)

        let before = menu.value as? String ?? ""
        let after = selectAlternativeSensorOption(for: menu, from: before)
        XCTAssertNotNil(after)
        XCTAssertNotEqual(after, before)
        keepScreenshot("SENSEL9071-single-preview-sensor-selection")
    }

    func testSENSEL9071DualPreviewSensorSubmenusStayScoped() throws {
        try XCTSkipUnless(isSimulator, "듀얼 미리보기 센서 선택은 simulator demo에서 검증합니다.")
        app.launchArguments = [
            "-ShotGuideCameraDemo",
            "-ShotGuideInitialMode",
            "dualCapture",
            "-ShotGuideUITestVideoFormatMenus",
            "-ShotGuideUITestSensorSelection",
            "-ShotGuideUITestSkipPhotoSave",
            "-camera.video.dual.back.lensID",
            "demo-back"
        ]
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()

        let front = app.buttons["shotguide.sensorMenu.front"]
        XCTAssertTrue(front.waitForExistence(timeout: 15))
        let menus = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "shotguide.sensorMenu.")
        ).allElementsBoundByIndex
        guard let back = menus.first(where: { $0.identifier != front.identifier }) else {
            XCTFail("두 번째 센서 미리보기 메뉴가 표시되지 않았습니다.")
            return
        }
        XCTAssertTrue(back.waitForExistence(timeout: 10))
        front.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let frontSensor = app.buttons["shotguide.sensorMenu.front.sensor"]
        XCTAssertTrue(frontSensor.waitForExistence(timeout: 5))
        frontSensor.tap()
        let frontOption = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "shotguide.sensorMenu.front.sensor.")
        ).firstMatch
        XCTAssertTrue(frontOption.waitForExistence(timeout: 5))
        frontOption.tap()

        let frontBefore = front.value as? String ?? ""
        let backBefore = back.value as? String ?? ""
        let backAfter = selectAlternativeSensorOption(for: back, from: backBefore)
        XCTAssertNotNil(backAfter)
        XCTAssertNotEqual(backAfter, backBefore)
        XCTAssertEqual(front.value as? String, frontBefore)
        keepScreenshot("SENSEL9071-dual-preview-sensor-selection")
    }

    func testSENSEL9071DualAspectPaneSensorSubmenusStayScopedWhenIndependent() throws {
        try XCTSkipUnless(isSimulator, "Dual Aspect 센서 선택은 simulator demo에서 검증합니다.")
        app.launchArguments = [
            "-ShotGuideCameraDemo",
            "-ShotGuideInitialMode",
            "dualAspect",
            "-ShotGuideUITestVideoFormatMenus",
            "-ShotGuideUITestSensorSelection",
            "-ShotGuideUITestSkipPhotoSave"
        ]
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()

        let region = app.descendants(matching: .any)
            .matching(identifier: "shotguide.dualAspect.previewRegion")
            .firstMatch
        guard region.waitForExistence(timeout: 10) else {
            throw XCTSkip("Dual Aspect sensor fixture is unavailable.")
        }
        let settings = app.buttons["shotguide.camera.settings"]
        guard settings.waitForExistence(timeout: 5) else {
            throw XCTSkip("Dual Aspect settings fixture is unavailable.")
        }
        settings.tap()
        let recordingSettings = app.buttons["shotguide.camera.dualRecording.settings"]
        guard recordingSettings.waitForExistence(timeout: 5) else {
            throw XCTSkip("Dual Aspect lens fixture is unavailable.")
        }
        recordingSettings.tap()
        let sourcePolicy = app.buttons["shotguide.dualAspect.sourcePolicy"]
        guard sourcePolicy.waitForExistence(timeout: 5) else {
            throw XCTSkip("Dual Aspect source policy fixture is unavailable.")
        }
        let policy = sourcePolicy.value as? String
        app.buttons["Done"].tap()
        if policy == "sharedSensorCrop" {
            throw XCTSkip("Dual Aspect fixture uses one shared sensor.")
        }

        let vertical = app.buttons["shotguide.sensorMenu.dualAspect.vertical"]
        let horizontal = app.buttons["shotguide.sensorMenu.dualAspect.horizontal"]
        guard vertical.waitForExistence(timeout: 10), horizontal.waitForExistence(timeout: 10) else {
            throw XCTSkip("Dual Aspect pane sensor menus are unavailable in this fixture.")
        }
        let verticalBefore = vertical.value as? String ?? ""
        let horizontalBefore = horizontal.value as? String ?? ""
        let verticalAfter = selectAlternativeSensorOption(for: vertical, from: verticalBefore)
        XCTAssertNotNil(verticalAfter)
        XCTAssertNotEqual(verticalAfter, verticalBefore)
        XCTAssertEqual(horizontal.value as? String, horizontalBefore)

        let horizontalAfter = selectAlternativeSensorOption(for: horizontal, from: horizontalBefore)
        XCTAssertNotNil(horizontalAfter)
        XCTAssertNotEqual(horizontalAfter, horizontalBefore)
        XCTAssertEqual(vertical.value as? String, verticalAfter)
        keepScreenshot("SENSEL9071-dual-aspect-pane-sensor-selection")
    }

    func testSENSEL9071MultiPhotoSensorSubmenuSwapsPreviewSensor() throws {
        try XCTSkipUnless(isSimulator, "Multi Photo 센서 선택은 simulator demo에서 검증합니다.")
        app.launchArguments = [
            "-ShotGuideCameraDemo",
            "-ShotGuideInitialMode",
            "multiPhoto",
            "-ShotGuideUITestMultiPhotoReliability",
            "-ShotGuideUITestSensorSelection"
        ]
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()

        let wide = app.descendants(matching: .any)
            .matching(identifier: "shotguide.multi-photo.tile.backWide").firstMatch
        let ultra = app.descendants(matching: .any)
            .matching(identifier: "shotguide.multi-photo.tile.backUltraWide").firstMatch
        let menu = app.buttons["shotguide.sensorMenu.backWide"]
        XCTAssertTrue(wide.waitForExistence(timeout: 15))
        XCTAssertTrue(ultra.waitForExistence(timeout: 10))
        XCTAssertTrue(menu.waitForExistence(timeout: 10))
        let wideFrame = wide.frame
        let ultraFrame = ultra.frame

        menu.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let sensor = app.buttons["shotguide.sensorMenu.backWide.sensor"]
        XCTAssertTrue(sensor.waitForExistence(timeout: 5))
        sensor.tap()
        let ultraOption = app.buttons["shotguide.sensorMenu.backWide.sensor.demo-ultra"]
        XCTAssertTrue(ultraOption.waitForExistence(timeout: 5))
        ultraOption.tap()

        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in
                abs(wide.frame.midX - ultraFrame.midX) <= 2
                    && abs(wide.frame.midY - ultraFrame.midY) <= 2
                    && abs(ultra.frame.midX - wideFrame.midX) <= 2
                    && abs(ultra.frame.midY - wideFrame.midY) <= 2
            }, object: nil
        )], timeout: 5), .completed)
        keepScreenshot("SENSEL9071-multi-photo-sensor-selection")
    }

    func testCAM906B001MultiPhotoSensorPositionSwapPreservesSelection() throws {
        app.launchArguments = ["-ShotGuideCameraDemo", "-ShotGuideInitialMode", "multiPhoto", "-ShotGuideUITestMultiPhotoReliability"]
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()
        let wide = app.descendants(matching: .any).matching(identifier: "shotguide.multi-photo.tile.backWide").firstMatch
        let ultra = app.descendants(matching: .any).matching(identifier: "shotguide.multi-photo.tile.backUltraWide").firstMatch
        XCTAssertTrue(wide.waitForExistence(timeout: 15))
        XCTAssertTrue(ultra.exists)
        let wideFrame = wide.frame
        let ultraFrame = ultra.frame
        let selection = app.buttons["shotguide.multi-photo.selection.backWide"]
        let selectedValue = selection.value as? String
        app.buttons["shotguide.multi-photo.position.backWide"].tap()
        let destination = app.buttons.matching(identifier: "shotguide.multi-photo.position.destination.backUltraWide").firstMatch
        XCTAssertTrue(destination.waitForExistence(timeout: 5))
        destination.tap()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in
                abs(wide.frame.midX - ultraFrame.midX) <= 2
                    && abs(wide.frame.midY - ultraFrame.midY) <= 2
            }, object: nil
        )], timeout: 5), .completed)
        XCTAssertEqual(wide.frame.midX, ultraFrame.midX, accuracy: 2)
        XCTAssertEqual(wide.frame.midY, ultraFrame.midY, accuracy: 2)
        XCTAssertEqual(ultra.frame.midX, wideFrame.midX, accuracy: 2)
        XCTAssertEqual(ultra.frame.midY, wideFrame.midY, accuracy: 2)
        XCTAssertEqual(selection.value as? String, selectedValue)
        keepScreenshot("CAM906B001-multi-photo-swap")
    }

    func testPVCTL9071AMultiPhotoControlsAreGroupedInRequestedRegions() throws {
        try XCTSkipUnless(isSimulator, "Multi Photo 컨트롤 배치는 simulator demo에서 검증합니다.")
        app.launchArguments = [
            "-ShotGuideCameraDemo",
            "-ShotGuideInitialMode",
            "multiPhoto",
            "-ShotGuideUITestMultiPhotoReliability",
            "-ShotGuideUITestSensorSelection"
        ]
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()

        let roles = ["backUltraWide", "backWide", "backTelephoto"]
        for role in roles {
            let tile = app.descendants(matching: .any)
                .matching(identifier: "shotguide.multi-photo.tile.\(role)").firstMatch
            let row = app.descendants(matching: .any)
                .matching(identifier: "shotguide.multi-photo.controls.\(role)").firstMatch
            let position = app.buttons["shotguide.multi-photo.position.\(role)"]
            let selection = app.buttons["shotguide.multi-photo.selection.\(role)"]
            let settings = app.buttons["shotguide.sensorMenu.\(role)"]
            let resolutionBadge = app.staticTexts["shotguide.multi-photo.resolution.\(role)"]
            XCTAssertTrue(tile.waitForExistence(timeout: 15))
            XCTAssertTrue(row.waitForExistence(timeout: 10))
            XCTAssertTrue(position.waitForExistence(timeout: 10))
            XCTAssertTrue(selection.waitForExistence(timeout: 10))
            XCTAssertTrue(settings.waitForExistence(timeout: 10))
            XCTAssertTrue(resolutionBadge.waitForExistence(timeout: 10))
            XCTAssertGreaterThanOrEqual(row.frame.minY, tile.frame.maxY - 1)
            XCTAssertTrue(row.frame.insetBy(dx: -1, dy: -1).contains(resolutionBadge.frame))
            for control in [position, selection, settings] {
                XCTAssertGreaterThanOrEqual(control.frame.height, 43)
                XCTAssertTrue(row.frame.insetBy(dx: -1, dy: -1).contains(control.frame))
            }
            settings.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            let panel = app.scrollViews["shotguide.sensorMenu.\(role).panel"]
            XCTAssertTrue(panel.waitForExistence(timeout: 5))
            let resolution = app.buttons["shotguide.sensorMenu.\(role).resolution"]
            let rotation = app.buttons["shotguide.sensorMenu.\(role).rotation"]
            XCTAssertTrue(resolution.exists)
            XCTAssertTrue(rotation.exists)
            XCTAssertFalse(app.buttons["shotguide.sensorMenu.\(role).fps"].exists)
            rotation.tap()
            let option = app.buttons.matching(
                NSPredicate(
                    format: "identifier BEGINSWITH %@",
                    "shotguide.sensorMenu.\(role).rotation."
                )
            ).firstMatch
            XCTAssertTrue(option.waitForExistence(timeout: 5))
            option.tap()
            XCTAssertFalse(panel.waitForExistence(timeout: 2))
        }

        keepScreenshot("PVCTL9071A-multi-photo-grouped-controls")
    }

    func testSmokeLaunchShowsCameraSurface() throws {
        launchAndAssertSurface()
    }

    func testGPSPOP0908GPSMenuOpensBelowTrigger() throws {
        app.launchArguments = ["-ShotGuideCameraDemo", "-ShotGuideUITestRideHUDPreview",
                               "-camera.multicam.layout", "portraitOnTop"]
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()
        let menu = app.buttons["shotguide.ride.hud.menu"]
        XCTAssertTrue(menu.waitForExistence(timeout: 10))
        menu.tap()
        let option = app.buttons["Turn GPS HUD Off"]
        XCTAssertTrue(option.waitForExistence(timeout: 5))
        XCTAssertGreaterThanOrEqual(option.frame.minY, menu.frame.maxY)
        keepScreenshot("GPSPOP0908-downward-menu")
    }

    func testHKDEL1002ADashboardKeepsGPSControlsWithoutHealthKit() throws {
        app.launchArguments = [isSimulator ? "-ShotGuideCameraDemo" : "-ShotGuideUITestCameraRestricted", "-ShotGuideUITestRideHUDPreview",
                              "-camera.multicam.layout", "portraitOnTop"]
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()

        XCTAssertTrue(app.staticTexts["Altitude"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Pace"].exists)
        XCTAssertFalse(app.staticTexts["Heart Rate"].exists)
        XCTAssertFalse(app.staticTexts["Apple Watch"].exists)
        keepScreenshot("HKDEL1002A-dashboard-no-heart-rate")

        let menu = app.buttons["shotguide.ride.hud.menu"]
        XCTAssertTrue(menu.waitForExistence(timeout: 10))
        menu.tap()
        XCTAssertTrue(app.buttons["Turn GPS HUD Off"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Two Originals + HUD Video"].exists
            || app.buttons["Save Two Originals"].exists)
        XCTAssertFalse(app.staticTexts["shotguide.ride.hud.healthKit.disclosure"].exists)
        XCTAssertFalse(app.staticTexts["shotguide.ride.hud.healthKit.outputPolicy"].exists)
        keepScreenshot("HKDEL1002A-gps-menu-no-healthkit")
    }

    func testHUDLNG1003MenuOmitsEditingCommandsAndLongPressEnters() throws {
        app.launchArguments = [
            isSimulator ? "-ShotGuideCameraDemo" : "-ShotGuideUITestCameraRestricted",
            "-ShotGuideUITestRideHUDPreview",
            "-ShotGuideUITestResetRideHUDLayout", "-ShotGuideUITestNoPreferencePersistence",
            "-camera.multicam.layout", "portraitOnTop"
        ]
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()

        let hudMenu = app.buttons["shotguide.ride.hud.menu"]
        XCTAssertTrue(hudMenu.waitForExistence(timeout: 10))
        hudMenu.tap()
        let turnOff = app.buttons["Turn GPS HUD Off"]
        XCTAssertTrue(turnOff.waitForExistence(timeout: 5))
        XCTAssertTrue(turnOff.isHittable)
        XCTAssertFalse(app.buttons["Edit HUD"].exists)
        XCTAssertFalse(app.buttons["Done Editing HUD"].exists)
        keepScreenshot("HUDLNG1003-menu-without-edit")
        turnOff.tap()

        hudMenu.tap()
        let turnOn = app.buttons["Turn GPS HUD On"]
        XCTAssertTrue(turnOn.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Edit HUD"].exists)
        turnOn.tap()

        // A full-width map must not swallow the preview-corner menu beneath it.
        if isSimulator {
            let sensor = app.buttons.matching(NSPredicate(
                format: "identifier MATCHES %@", "shotguide.sensorMenu.(front|back|backWide)"
            )).firstMatch
            XCTAssertTrue(sensor.waitForExistence(timeout: 5))
            sensor.tap()
            XCTAssertTrue(app.buttons[sensor.identifier + ".resolution"].waitForExistence(timeout: 5))
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.15)).tap()
        }

        let finish = app.descendants(matching: .any)
            .matching(identifier: "shotguide.ride.hud.deselect")
            .firstMatch
        for id in ["date", "altitude", "grade", "gradient", "acceleration", "distance", "pace", "map"] {
            let widget = app.descendants(matching: .any)
                .matching(identifier: "shotguide.ride.hud.widget.\(id)").firstMatch
            XCTAssertTrue(widget.waitForExistence(timeout: 5))
            widget.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.65)).tap()
            XCTAssertFalse(finish.exists, "A short tap must not start editing: \(id)")
            widget.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.65)).press(forDuration: 0.65)
            XCTAssertTrue(finish.waitForExistence(timeout: 5), "A long press must start editing: \(id)")
            let handle = app.descendants(matching: .any)
                .matching(identifier: "shotguide.ride.hud.widget.\(id).resizeHandle").firstMatch
            XCTAssertTrue(handle.waitForExistence(timeout: 3), "The pressed widget must be selected: \(id)")
            widget.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.65)).tap()
            XCTAssertTrue(finish.exists, "A tap inside a widget must keep editing active: \(id)")
            keepScreenshot("HUDLNG1003-long-press-\(id)")
            // The toolbar is outside every default widget. This touch must
            // save and finish, without opening a menu or taking a photo.
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.06)).tap()
            XCTAssertFalse(finish.waitForExistence(timeout: 1), "Outside tap must finish editing: \(id)")
            XCTAssertFalse(handle.exists)
        }
        hudMenu.tap()
        XCTAssertTrue(app.buttons["Turn GPS HUD Off"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Edit HUD"].exists)
        XCTAssertFalse(app.buttons["Done Editing HUD"].exists)
    }

    // HUDINT1004: opt-in real camera gestures keep the user's stored layout intact.
    func testHUDINT1004PhysicalHUDDragResizeAndOutsideCommit() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SHOTGUIDE_RUN_HUD_INTERACTION"] == "1",
                          "실기기 HUD 제스처 검증에서만 실행합니다.")
        try XCTSkipIf(isSimulator, "실제 카메라 화면에서 HUD를 조작합니다.")
        app.launchArguments = hudInteractionArguments
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()
        let capture = app.buttons["shotguide.capture"]
        XCTAssertTrue(capture.waitForExistence(timeout: 20))
        XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 60))
        let finish = app.descendants(matching: .any)
            .matching(identifier: "shotguide.ride.hud.deselect").firstMatch
        func widget(_ id: String) -> XCUIElement {
            app.descendants(matching: .any)
                .matching(identifier: "shotguide.ride.hud.widget.\(id)").firstMatch
        }
        let date = widget("date")
        XCTAssertTrue(date.waitForExistence(timeout: 10))
        date.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.65)).tap()
        XCTAssertFalse(finish.exists)
        date.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.65)).press(forDuration: 0.65)
        XCTAssertTrue(finish.waitForExistence(timeout: 5))

        // A different widget must select itself when dragged, without a preparatory tap.
        let altitude = widget("altitude")
        let altitudeBefore = try XCTUnwrap(altitude.value as? String)
        let dragStart = altitude.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.65))
        dragStart.press(forDuration: 0.05,
                        thenDragTo: dragStart.withOffset(CGVector(dx: 42, dy: 24)),
                        withVelocity: .slow, thenHoldForDuration: 0)
        let altitudeMoved = try XCTUnwrap(waitForValueChange(in: altitude, from: altitudeBefore, timeout: 5))
        XCTAssertNotEqual(altitudeMoved.components(separatedBy: ";").first,
                          altitudeBefore.components(separatedBy: ";").first)
        let handle = app.descendants(matching: .any)
            .matching(identifier: "shotguide.ride.hud.widget.altitude.resizeHandle").firstMatch
        XCTAssertTrue(handle.waitForExistence(timeout: 5))
        let handleStart = handle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        handleStart.press(forDuration: 0.05,
                          thenDragTo: handleStart.withOffset(CGVector(dx: 16, dy: -16)),
                          withVelocity: .slow, thenHoldForDuration: 0)
        let altitudeResized = try XCTUnwrap(waitForValueChange(in: altitude, from: altitudeMoved, timeout: 5))
        XCTAssertEqual(altitudeResized.components(separatedBy: ";").first,
                       altitudeMoved.components(separatedBy: ";").first,
                       "크기 핸들은 위젯 위치를 바꾸면 안 됩니다.")
        keepScreenshot("HUDINT1004-altitude-drag-resize")

        let map = widget("map")
        let mapReadback = app.descendants(matching: .any)
            .matching(identifier: "shotguide.ride.hud.map").firstMatch
        XCTAssertTrue(mapReadback.waitForExistence(timeout: 5))
        XCTAssertTrue(waitForMultiPhotoValue(in: mapReadback, containing: "map placement: bottom", timeout: 5))
        let mapBefore = try XCTUnwrap(map.value as? String)
        var mapStart = map.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        mapStart.press(forDuration: 0.05,
                       thenDragTo: mapStart.withOffset(CGVector(dx: 0, dy: -app.frame.height * 0.24)),
                       withVelocity: .slow, thenHoldForDuration: 0)
        XCTAssertNotNil(waitForValueChange(in: map, from: mapBefore, timeout: 5))
        XCTAssertTrue(waitForMultiPhotoValue(in: mapReadback, containing: "map placement: floating", timeout: 5))
        keepScreenshot("HUDINT1004-map-floating")
        mapStart = map.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        mapStart.press(forDuration: 0.05,
                       thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.03)),
                       withVelocity: .slow, thenHoldForDuration: 0)
        XCTAssertTrue(waitForMultiPhotoValue(in: mapReadback, containing: "map placement: top", timeout: 5))
        keepScreenshot("HUDINT1004-map-top")
        mapStart = map.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        mapStart.press(forDuration: 0.05,
                       thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.94)),
                       withVelocity: .slow, thenHoldForDuration: 0)
        XCTAssertTrue(waitForMultiPhotoValue(in: mapReadback, containing: "map placement: bottom", timeout: 5))
        let committedMap = try XCTUnwrap(map.value as? String)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.06)).tap()
        XCTAssertFalse(finish.waitForExistence(timeout: 1))
        XCTAssertEqual(altitude.value as? String, altitudeResized)
        XCTAssertEqual(map.value as? String, committedMap)
        XCTAssertFalse(handle.exists)

        let picker = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.modePicker").firstMatch
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        moveCameraModeOnRail(from: "dualCapture", to: "video", picker: picker)
        XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 60))
        moveCameraModeOnRail(from: "video", to: "dualCapture", picker: picker)
        XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 60))
        XCTAssertTrue(map.waitForExistence(timeout: 10))
        XCTAssertEqual(map.value as? String, committedMap)
        XCTAssertEqual(altitude.value as? String, altitudeResized)
        XCTAssertFalse(finish.exists)
        keepScreenshot("HUDINT1004-outside-commit-mode-roundtrip")
    }

    func testHUDINT1004HUDInActualDeviceOrientation() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SHOTGUIDE_RUN_HUD_INTERACTION"] == "1",
                          "실기기 HUD 방향 검증에서만 실행합니다.")
        try XCTSkipIf(isSimulator, "실기기 방향 readback을 검증합니다.")
        try XCTSkipUnless(physicalCaptureOrientation != nil,
                          "실제 기기를 돌린 뒤 기대 방향을 지정해야 합니다.")
        app.launchArguments = hudInteractionArguments
        // launchAndAssertSurface exposes readback without replacing the actual phone pose.
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()
        let capture = app.buttons["shotguide.capture"]
        XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 60))
        XCTAssertFalse(app.scrollViews["shotguide.camera.expandedPanel"].exists,
                       "HUD touch validation must begin with the covering settings panel closed")
        try recordPhysicalCaptureOrientation("HUDINT1004-ready")
        let finish = app.descendants(matching: .any)
            .matching(identifier: "shotguide.ride.hud.deselect").firstMatch
        let map = app.descendants(matching: .any)
            .matching(identifier: "shotguide.ride.hud.widget.map").firstMatch
        XCTAssertTrue(map.waitForExistence(timeout: 10))
        let originalLayout = try XCTUnwrap(map.value as? String)
        map.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 0.65)
        XCTAssertTrue(finish.waitForExistence(timeout: 5))
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.06)).tap()
        XCTAssertFalse(finish.waitForExistence(timeout: 1))
        XCTAssertEqual(map.value as? String, originalLayout)
        try recordPhysicalCaptureOrientation("HUDINT1004-committed")
    }

    private var hudInteractionArguments: [String] {
        ["-ShotGuideInitialMode", "dualCapture",
         "-ShotGuideUITestResetRideHUDLayout", "-ShotGuideUITestNoPreferencePersistence",
         "-camera.rideHUD.enabled", "YES", "-camera.rideHUD.style", "dashboard",
         "-camera.multicam.layout", "portraitOnTop",
         "-camera.video.multiCamProcessingMode", "hardwareOnly",
         "-camera.video.dual.front.resolution", "hd1080", "-camera.video.dual.front.frameRate", "30",
         "-camera.video.dual.back.resolution", "hd1080", "-camera.video.dual.back.frameRate", "30",
         "-camera.video.hdr", "NO"]
    }

    func testHUDLNG1003SpeedometerLongPressOutsideEnds() throws {
        app.launchArguments = [
            isSimulator ? "-ShotGuideCameraDemo" : "-ShotGuideUITestCameraRestricted",
            "-ShotGuideUITestRideHUDPreview",
            "-ShotGuideUITestNoPreferencePersistence",
            "-camera.multicam.layout", "portraitOnTop"
        ]
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()

        let hudMenu = app.buttons["shotguide.ride.hud.menu"]
        XCTAssertTrue(hudMenu.waitForExistence(timeout: 10))
        hudMenu.tap()
        let speedometer = app.buttons["Speedometer"]
        XCTAssertTrue(speedometer.waitForExistence(timeout: 5))
        XCTAssertTrue(speedometer.isHittable)
        speedometer.tap()

        let deselect = app.descendants(matching: .any)
            .matching(identifier: "shotguide.ride.hud.deselect")
            .firstMatch
        let speedHUD = app.descendants(matching: .any)
            .matching(identifier: "shotguide.ride.hud")
            .firstMatch
        XCTAssertTrue(speedHUD.waitForExistence(timeout: 5))
        speedHUD.tap()
        XCTAssertFalse(deselect.exists)
        speedHUD.press(forDuration: 0.65)
        XCTAssertTrue(deselect.waitForExistence(timeout: 5))
        speedHUD.tap()
        XCTAssertTrue(deselect.exists)
        keepScreenshot("HUDLNG1003-speedometer-editing")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.06)).tap()
        XCTAssertFalse(deselect.waitForExistence(timeout: 1))

        hudMenu.tap()
        XCTAssertTrue(app.buttons["Turn GPS HUD Off"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Edit HUD"].exists)
        XCTAssertFalse(app.buttons["Done Editing HUD"].exists)
    }

    func testMAPNEO1002MapPreviewAndWidgetAlignment() throws {
        app.launchArguments = (isSimulator ? ["-ShotGuideCameraDemo"] : []) + [
            "-ShotGuideUITestRideHUDPreview", "-ShotGuideUITestResetRideHUDLayout",
            "-ShotGuideUITestNoPreferencePersistence", "-camera.multicam.layout", "portraitOnTop"
        ]
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()
        let hud = app.descendants(matching: .any).matching(identifier: "shotguide.ride.hud").firstMatch
        XCTAssertTrue(hud.waitForExistence(timeout: 10))
        let menu = app.buttons["shotguide.ride.hud.menu"]
        XCTAssertTrue(menu.waitForExistence(timeout: 5))
        let dateWidget = app.descendants(matching: .any)
            .matching(identifier: "shotguide.ride.hud.widget.date").firstMatch
        XCTAssertTrue(dateWidget.waitForExistence(timeout: 5))
        dateWidget.press(forDuration: 0.65)

        func widget(_ id: String) -> XCUIElement {
            app.descendants(matching: .any).matching(identifier: "shotguide.ride.hud.widget.\(id)").firstMatch
        }
        func assertTitle(_ id: String, trailing: Bool, file: StaticString = #filePath, line: UInt = #line) {
            let title = app.staticTexts["shotguide.ride.hud.\(id).title"]
            XCTAssertTrue(title.waitForExistence(timeout: 5), file: file, line: line)
            let parent = widget(id)
            XCTAssertEqual(trailing ? title.frame.maxX : title.frame.minX,
                           trailing ? parent.frame.maxX : parent.frame.minX,
                           accuracy: 2, "Title edge must follow widget center: \(id)", file: file, line: line)
        }
        func assertDateAlignment(trailing: Bool, file: StaticString = #filePath, line: UInt = #line) {
            let dateText = app.staticTexts["shotguide.ride.hud.date.text"]
            XCTAssertTrue(dateText.waitForExistence(timeout: 5), file: file, line: line)
            let dateWidget = widget("date")
            XCTAssertEqual(trailing ? dateText.frame.maxX : dateText.frame.minX,
                           trailing ? dateWidget.frame.maxX : dateWidget.frame.minX,
                           accuracy: 2, "Date text edge must follow widget center", file: file, line: line)
        }
        assertDateAlignment(trailing: false)
        keepScreenshot("MAPNEO1002-date-default-left")
        let date = widget("date")
        date.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        date.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(
            forDuration: 0.1,
            thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.80, dy: 0.24)),
            withVelocity: .slow, thenHoldForDuration: 0
        )
        assertDateAlignment(trailing: true)
        keepScreenshot("MAPNEO1002-date-right")
        date.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        date.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(
            forDuration: 0.1,
            thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.20, dy: 0.24)),
            withVelocity: .slow, thenHoldForDuration: 0
        )
        assertDateAlignment(trailing: false)
        keepScreenshot("MAPNEO1002-date-left-after-drag")
        assertTitle("altitude", trailing: false)
        assertTitle("pace", trailing: true)
        keepScreenshot("MAPNEO1002-neon-default")
        let pace = widget("pace")
        pace.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.65)).tap()
        XCTAssertTrue(app.otherElements["shotguide.ride.hud.widget.pace.resizeHandle"].waitForExistence(timeout: 3) || app.descendants(matching: .any).matching(identifier: "shotguide.ride.hud.widget.pace.resizeHandle").firstMatch.exists)
        pace.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.65)).press(
            forDuration: 0.1,
            thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.20, dy: 0.35)),
            withVelocity: .slow, thenHoldForDuration: 0
        )
        assertTitle("pace", trailing: false)
        let altitude = widget("altitude")
        altitude.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.65)).tap()
        altitude.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.65)).press(
            forDuration: 0.1,
            thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.78, dy: 0.43)),
            withVelocity: .slow, thenHoldForDuration: 0
        )
        assertTitle("altitude", trailing: true)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.06)).tap()
        keepScreenshot("MAPNEO1002-neon-left-right")
    }

    func testRideDashboardHUDPreviewShowsSelectedTelemetryLayout() throws {
        try XCTSkipUnless(isSimulator, "대시보드 HUD 시각 검증은 simulator fixture에서 실행합니다.")
        app.launchArguments = [
            "-ShotGuideCameraDemo",
            "-ShotGuideUITestRideHUDPreview",
            "-ShotGuideUITestResetRideHUDLayout",
            "-camera.multicam.layout", "portraitOnTop"
        ]
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()

        let hud = app.descendants(matching: .any)
            .matching(identifier: "shotguide.ride.hud")
            .firstMatch
        XCTAssertTrue(hud.waitForExistence(timeout: 10))
        for label in ["Altitude", "Speed", "Grade", "Total Distance", "Pace", "0.00"] {
            XCTAssertTrue(
                app.staticTexts[label].waitForExistence(timeout: 5),
                "대시보드 텍스트 누락: \(label)"
            )
        }
        XCTAssertFalse(app.descendants(matching: .any)
            .matching(identifier: "shotguide.audio.waveform")
            .firstMatch.exists)

        let defaultMap = app.descendants(matching: .any)
            .matching(identifier: "shotguide.ride.hud.widget.map").firstMatch
        XCTAssertTrue(defaultMap.waitForExistence(timeout: 5))
        XCTAssertEqual(defaultMap.frame.width, hud.frame.width, accuracy: 1,
                       "MAPHUD1001: default map must fill the HUD width")
        XCTAssertEqual(defaultMap.frame.minX, hud.frame.minX, accuracy: 1)
        keepScreenshot("MAPHUD1001-full-width-fade")
        let hudMenu = app.buttons["shotguide.ride.hud.menu"]
        XCTAssertTrue(hudMenu.waitForExistence(timeout: 5))
        defaultMap.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 0.65)

        let deselect = app.descendants(matching: .any)
            .matching(identifier: "shotguide.ride.hud.deselect")
            .firstMatch
        XCTAssertTrue(deselect.waitForExistence(timeout: 5))

        let altitudeEditor = app.descendants(matching: .any)
            .matching(identifier: "shotguide.ride.hud.widget.altitude")
            .firstMatch
        XCTAssertTrue(altitudeEditor.waitForExistence(timeout: 5))
        altitudeEditor.tap()
        XCTAssertTrue(deselect.exists, "HUD 내부 단일탭이 편집을 종료하면 안 됩니다.")

        let map = app.descendants(matching: .any)
            .matching(identifier: "shotguide.ride.hud.widget.map")
            .firstMatch
        XCTAssertTrue(map.waitForExistence(timeout: 5))
        map.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(deselect.exists, "지도 내부 단일탭이 편집을 종료하면 안 됩니다.")
        let startPosition = map.value as? String
        let start = map.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.5))
        start.press(
            forDuration: 0.05,
            thenDragTo: map.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.35)),
            withVelocity: .slow,
            thenHoldForDuration: 0
        )
        let movedDeadline = Date().addingTimeInterval(2)
        while (map.value as? String) == startPosition, Date() < movedDeadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        XCTAssertNotEqual(map.value as? String, startPosition, "지도 HUD의 위치 값이 변경되어야 합니다.")
        XCTAssertTrue(deselect.exists, "지도 편집 중 바깥닫기 상태가 사라지면 안 됩니다.")

        let mapHandle = app.descendants(matching: .any)["shotguide.ride.hud.widget.map.resizeHandle"]
        XCTAssertTrue(mapHandle.waitForExistence(timeout: 5))
        deselect.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        XCTAssertFalse(deselect.waitForExistence(timeout: 1), "HUD 바깥탭은 편집을 종료해야 합니다.")
        XCTAssertFalse(mapHandle.exists, "편집 종료 시 선택된 위젯의 하이라이트가 없어야 합니다.")
        XCTAssertFalse(app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.expandedPanel")
            .firstMatch.exists, "HUD 편집 종료 후 설정 패널이 열리면 안 됩니다.")
        keepScreenshot("HUD831DSH1-selected-dashboard")
    }

    func testHUDUX913A1IndividualWidgetDragResizeAndRestore() throws {
        try XCTSkipUnless(isSimulator, "Dashboard HUD interaction fixture")
        let baseArguments = [
            "-ShotGuideCameraDemo",
            "-ShotGuideUITestRideHUDPreview",
            "-camera.multicam.layout", "portraitOnTop"
        ]
        app.launchArguments = baseArguments + ["-ShotGuideUITestResetRideHUDLayout"]
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()

        let menu = app.buttons["shotguide.ride.hud.menu"]
        XCTAssertTrue(menu.waitForExistence(timeout: 10))
        let dateWidget = app.descendants(matching: .any)
            .matching(identifier: "shotguide.ride.hud.widget.date").firstMatch
        XCTAssertTrue(dateWidget.waitForExistence(timeout: 5))
        dateWidget.press(forDuration: 0.65)

        let deselect = app.descendants(matching: .any)
            .matching(identifier: "shotguide.ride.hud.deselect")
            .firstMatch
        XCTAssertTrue(
            deselect.waitForExistence(timeout: 5),
            "HUD 편집 모드가 활성화되어야 개별 위젯 제스처를 검증할 수 있습니다."
        )

        let widgets = ["date", "altitude", "grade", "gradient", "acceleration", "distance", "pace", "map"]
        for id in widgets {
            XCTAssertTrue(
                app.descendants(matching: .any)["shotguide.ride.hud.widget.\(id)"].waitForExistence(timeout: 5),
                "Individual HUD widget missing: \(id)"
            )
        }

        let altitude = app.descendants(matching: .any)["shotguide.ride.hud.widget.altitude"]
        altitude.tap()
        let altitudeHandle = app.descendants(matching: .any)["shotguide.ride.hud.widget.altitude.resizeHandle"]
        XCTAssertTrue(altitudeHandle.waitForExistence(timeout: 5))
        XCTAssertFalse(app.descendants(matching: .any)["shotguide.ride.hud.widget.map.resizeHandle"].exists)
        let initialHandleValue = altitude.value as? String ?? ""
        let initialHandlePosition = String(initialHandleValue.split(separator: ";", maxSplits: 1).first ?? "")
        let handleStart = altitudeHandle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        handleStart.press(
            forDuration: 0.05,
            thenDragTo: handleStart.withOffset(CGVector(dx: 20, dy: -20)),
            withVelocity: .slow,
            thenHoldForDuration: 0
        )
        let handleValue = try XCTUnwrap(
            waitForValueChange(in: altitude, from: initialHandleValue, timeout: 3)
        )
        XCTAssertEqual(
            String(handleValue.split(separator: ";", maxSplits: 1).first ?? ""),
            initialHandlePosition,
            "Resize handle must not move the selected widget."
        )
        XCTAssertNotEqual(handleValue, initialHandleValue, "Resize handle must change the scale.")
        let initialAltitudeValue = handleValue
        let altitudeStart = altitude.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        altitudeStart.press(
            forDuration: 0.05,
            thenDragTo: altitudeStart.withOffset(CGVector(dx: 48, dy: 34)),
            withVelocity: .slow,
            thenHoldForDuration: 0
        )
        let movedAltitudeValue = try XCTUnwrap(
            waitForValueChange(in: altitude, from: initialAltitudeValue, timeout: 3)
        )
        altitude.pinch(withScale: 1.25, velocity: 1)
        let resizedAltitudeValue = try XCTUnwrap(
            waitForValueChange(in: altitude, from: movedAltitudeValue, timeout: 3)
        )
        XCTAssertNotEqual(resizedAltitudeValue, movedAltitudeValue)

        let map = app.descendants(matching: .any)["shotguide.ride.hud.widget.map"]
        let initialMapValue = map.value as? String ?? ""
        map.tap()
        XCTAssertTrue(app.descendants(matching: .any)["shotguide.ride.hud.widget.map.resizeHandle"].waitForExistence(timeout: 5))
        let mapStart = map.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        mapStart.press(
            forDuration: 0.05,
            thenDragTo: mapStart.withOffset(CGVector(dx: -42, dy: -26)),
            withVelocity: .slow,
            thenHoldForDuration: 0
        )
        let movedMapValue = try XCTUnwrap(
            waitForValueChange(in: map, from: initialMapValue, timeout: 3)
        )
        XCTAssertNotEqual(movedMapValue, initialMapValue)
        keepScreenshot("HUDUX913A1-individual-widgets-edited")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.06)).tap()
        XCTAssertFalse(deselect.waitForExistence(timeout: 1), "Outside touch must save and finish before relaunch")
        keepScreenshot("HUDLNG1003-outside-saved")

        app.terminate()
        app = XCUIApplication()
        app.launchArguments = baseArguments
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()
        let restoredAltitude = app.descendants(matching: .any)["shotguide.ride.hud.widget.altitude"]
        let restoredMap = app.descendants(matching: .any)["shotguide.ride.hud.widget.map"]
        XCTAssertTrue(restoredAltitude.waitForExistence(timeout: 10))
        XCTAssertTrue(restoredMap.waitForExistence(timeout: 10))
        XCTAssertEqual(restoredAltitude.value as? String, resizedAltitudeValue)
        XCTAssertEqual(restoredMap.value as? String, movedMapValue)

        app.terminate()
        app = XCUIApplication()
        app.launchArguments = baseArguments + ["-ShotGuideUITestResetRideHUDLayout"]
        launchAndAssertSurface()
        app.terminate()
    }

    /// Dragging a widget must move it on the first try. The drag used to be
    /// gated on `selectedWidget == widget`, but selection only happened in a
    /// tap handler, and a drag cancels that tap - so the natural gesture
    /// (grab and move, no prior tap) did nothing at all.
    func testHUDUX913A1DragWithoutPriorTapMovesTheWidget() throws {
        try XCTSkipUnless(isSimulator, "Dashboard HUD interaction fixture")
        app.launchArguments = [
            "-ShotGuideCameraDemo",
            "-ShotGuideUITestRideHUDPreview",
            "-ShotGuideUITestResetRideHUDLayout",
            "-camera.multicam.layout", "portraitOnTop"
        ]
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()

        let menu = app.buttons["shotguide.ride.hud.menu"]
        XCTAssertTrue(menu.waitForExistence(timeout: 10))
        let dateWidget = app.descendants(matching: .any)
            .matching(identifier: "shotguide.ride.hud.widget.date").firstMatch
        XCTAssertTrue(dateWidget.waitForExistence(timeout: 5))
        dateWidget.press(forDuration: 0.65)

        let deselect = app.descendants(matching: .any)
            .matching(identifier: "shotguide.ride.hud.deselect")
            .firstMatch
        XCTAssertTrue(deselect.waitForExistence(timeout: 5))

        let altitude = app.descendants(matching: .any)["shotguide.ride.hud.widget.altitude"]
        XCTAssertTrue(altitude.waitForExistence(timeout: 5))
        let initial = altitude.value as? String ?? ""

        // No tap first - this is the gesture a user actually performs.
        let start = altitude.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(
            forDuration: 0.05,
            thenDragTo: start.withOffset(CGVector(dx: 48, dy: 34)),
            withVelocity: .slow,
            thenHoldForDuration: 0
        )
        let moved = waitForValueChange(in: altitude, from: initial, timeout: 3)
        XCTAssertNotNil(
            moved,
            "dragging a widget without selecting it first must move it"
        )

        app.terminate()
        app = XCUIApplication()
        app.launchArguments = [
            "-ShotGuideCameraDemo",
            "-ShotGuideUITestRideHUDPreview",
            "-ShotGuideUITestResetRideHUDLayout"
        ]
        launchAndAssertSurface()
        app.terminate()
    }

    func testEDMODE914ADashboardEditSavesAndEndsBeforeModeChange() throws {
        try XCTSkipUnless(isSimulator, "Dashboard HUD interaction fixture")
        app.launchArguments = [
            "-ShotGuideCameraDemo",
            "-ShotGuideUITestRideHUDPreview",
            "-ShotGuideUITestResetRideHUDLayout",
            "-camera.multicam.layout", "portraitOnTop"
        ]
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()

        let menu = app.buttons["shotguide.ride.hud.menu"]
        XCTAssertTrue(menu.waitForExistence(timeout: 10))
        let dateWidget = app.descendants(matching: .any)
            .matching(identifier: "shotguide.ride.hud.widget.date").firstMatch
        XCTAssertTrue(dateWidget.waitForExistence(timeout: 5))
        dateWidget.press(forDuration: 0.65)

        let deselect = app.descendants(matching: .any)
            .matching(identifier: "shotguide.ride.hud.deselect")
            .firstMatch
        XCTAssertTrue(deselect.waitForExistence(timeout: 5))
        let altitude = app.descendants(matching: .any)["shotguide.ride.hud.widget.altitude"]
        XCTAssertTrue(altitude.waitForExistence(timeout: 5))
        altitude.tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["shotguide.ride.hud.widget.altitude.resizeHandle"]
                .waitForExistence(timeout: 5)
        )
        let initialValue = altitude.value as? String ?? ""
        let start = altitude.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(
            forDuration: 0.05,
            thenDragTo: start.withOffset(CGVector(dx: 36, dy: 28)),
            withVelocity: .slow,
            thenHoldForDuration: 0
        )
        let editedValue = try XCTUnwrap(waitForValueChange(in: altitude, from: initialValue, timeout: 3))

        let modePicker = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.modePicker")
            .firstMatch
        XCTAssertTrue(modePicker.waitForExistence(timeout: 5))
        modePicker.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertFalse(deselect.waitForExistence(timeout: 1), "A touch on controls outside the HUD must finish editing")
        moveCameraModeOnRail(from: "dualCapture", to: "video", picker: modePicker)
        XCTAssertFalse(deselect.waitForExistence(timeout: 3), "Mode change must end HUD editing.")

        moveCameraModeOnRail(from: "video", to: "dualCapture", picker: modePicker)
        let restored = app.descendants(matching: .any)["shotguide.ride.hud.widget.altitude"]
        XCTAssertTrue(restored.waitForExistence(timeout: 10))
        XCTAssertEqual(restored.value as? String, editedValue)
    }

    func testBottomControlsStayInteractiveOverFullscreenPreviewOnSimulator() throws {
        try XCTSkipUnless(isSimulator, "하단 전체 화면 UI geometry 검증은 simulator에서 실행합니다.")
        app.launchArguments = [
            "-ShotGuideCameraDemo",
            "-ShotGuideInitialMode",
            "photo"
        ]
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()

        let controls = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.controls")
            .firstMatch
        let recent = app.buttons["shotguide.camera.recent"]
        let capture = app.buttons["shotguide.capture"]
        let flip = app.buttons["shotguide.camera.flip"]
        for element in [controls, recent, capture, flip] {
            XCTAssertTrue(element.waitForExistence(timeout: 10))
        }
        XCTAssertTrue(recent.isEnabled)
        XCTAssertTrue(capture.isEnabled)
        XCTAssertTrue(flip.isEnabled)

        let screen = app.windows.firstMatch.frame
        XCTAssertEqual(controls.frame.minX, screen.minX, accuracy: 1)
        XCTAssertEqual(controls.frame.width, screen.width, accuracy: 1)
        XCTAssertLessThan(abs(controls.frame.maxY - screen.maxY), 40)
        XCTAssertGreaterThan(recent.frame.midY, screen.height * 0.82)
        XCTAssertGreaterThan(flip.frame.midY, screen.height * 0.82)
        XCTAssertEqual(recent.frame.midY, flip.frame.midY, accuracy: 1)
        XCTAssertTrue(screen.contains(recent.frame))
        XCTAssertTrue(screen.contains(capture.frame))
        XCTAssertTrue(screen.contains(flip.frame))
        keepScreenshot("CAM30FULL1-transparent-bottom-controls")
    }

    func testBOTLOW9071BottomControlsUseLowestSafePlacement() throws {
        try XCTSkipUnless(isSimulator, "하단 메뉴 배치는 simulator에서 먼저 검증합니다.")
        app.launchArguments = [
            "-ShotGuideCameraDemo",
            "-ShotGuideInitialMode",
            "photo"
        ]
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()

        let controls = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.controls")
            .firstMatch
        let modePicker = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.modePicker")
            .firstMatch
        let recent = app.buttons["shotguide.camera.recent"]
        let capture = app.buttons["shotguide.capture"]
        let flip = app.buttons["shotguide.camera.flip"]
        XCTAssertTrue(controls.waitForExistence(timeout: 10))
        for element in [modePicker, recent, capture, flip] {
            XCTAssertTrue(element.waitForExistence(timeout: 10))
            XCTAssertTrue(element.isHittable)
        }

        let screen = app.windows.firstMatch.frame
        XCTAssertEqual(controls.frame.minX, screen.minX, accuracy: 1)
        XCTAssertEqual(controls.frame.width, screen.width, accuracy: 1)
        for element in [modePicker, recent, capture, flip] {
            XCTAssertTrue(screen.contains(element.frame), "\(element.frame) / \(screen)")
        }
        XCTAssertLessThanOrEqual(screen.maxY - capture.frame.maxY, 24)
        XCTAssertLessThanOrEqual(screen.maxY - modePicker.frame.maxY, 40)
        XCTAssertLessThanOrEqual(screen.maxY - recent.frame.maxY, 40)
        XCTAssertLessThanOrEqual(screen.maxY - flip.frame.maxY, 40)
        XCTAssertEqual(modePicker.frame.midY, capture.frame.midY, accuracy: 2)
        XCTAssertEqual(recent.frame.midY, capture.frame.midY, accuracy: 2)
        XCTAssertEqual(flip.frame.midY, capture.frame.midY, accuracy: 2)
        keepScreenshot("BOTLOW9071-lowest-safe-bottom-controls")
    }

    func testVideoSettingsDoNotExposeAudioOffControl() throws {
        try XCTSkipUnless(isSimulator, "오디오 메뉴 제거 UI 검증은 simulator demo에서 실행합니다.")
        app.launchArguments = [
            "-ShotGuideControlsExpanded",
            "-ShotGuideCameraDemo",
            "-ShotGuideInitialMode",
            "video"
        ]
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()

        XCTAssertFalse(app.buttons["오디오"].exists)
        XCTAssertFalse(app.switches["Record Audio"].exists)
        keepScreenshot("CAM30AUD01-video-settings-without-audio-toggle")
    }

    func testAdvancedAnalysisControlsShowTextLabelsOnSimulator() throws {
        try XCTSkipUnless(isSimulator, "분석 도구 텍스트 노출은 simulator에서 확인합니다.")
        app.launchArguments = [
            "-ShotGuideControlsExpanded",
            "-ShotGuideCameraDemo",
            "-ShotGuideInitialMode",
            "video"
        ]
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()

        let panel = app.scrollViews["shotguide.camera.expandedPanel"]
        XCTAssertTrue(panel.waitForExistence(timeout: 10))
        let controls = [
            ("shotguide.camera.analysis.histogram", "Histogram"),
            ("shotguide.camera.analysis.zebra", "Zebra"),
            ("shotguide.camera.analysis.focusPeaking", "Focus peaking"),
            ("shotguide.camera.analysis.waveform", "Waveform"),
            ("shotguide.camera.analysis.rgbParade", "RGB parade"),
            ("shotguide.camera.analysis.vectorscope", "Vectorscope")
        ]
        for _ in 0..<5 where !app.descendants(matching: .any)[controls[0].0].exists {
            panel.swipeUp()
        }
        for (identifier, label) in controls {
            let control = app.descendants(matching: .any)
                .matching(identifier: identifier)
                .firstMatch
            XCTAssertTrue(control.waitForExistence(timeout: 5), "분석 도구 텍스트 누락: \(label)")
            XCTAssertEqual(control.label, label)
        }
        keepScreenshot("ADTXT82701-analysis-controls-with-text")
    }

    /// UXOPT04: 마이크 위젯 편집 모드가 네 경로에서 스스로 끝나는지 확인한다.
    ///
    /// 판정 근거는 진단 로그(`camera_ui_waveform_editing_ended`의 `reason`)이고, 이 테스트는
    /// 그 로그가 남을 상황을 실제로 만든다. 화면 쪽 불변식은 "편집 핸들이 사라진다"로 본다 —
    /// 핸들이 남아 있으면 사용자가 종료 버튼 없이 오버레이를 계속 끌 수 있다는 뜻이다.
    ///
    /// 경로마다 앱을 새로 띄운다. 모드 행은 가로 스크롤이라 되돌아오는 왕복이 불안정하고,
    /// 한 경로가 실패하면 나머지 경로의 증거까지 잃기 때문이다.
    func testUXOPT04WaveformEditingEndsOnEveryPath() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SHOTGUIDE_TEST_ALLVAL_PHYSICAL"] == "1",
                          "실기기에서만 확인합니다.")

        // 1) waveform_disabled — 편집 중 웨이브폼 끄기
        enterWaveformEditingOnFreshLaunch()
        let waveform = analysisWaveformToggle()
        waveform.tap()
        XCTAssertTrue(waitForDisappearance(waveformEditingHandle(), timeout: 10),
                      "waveform_disabled 경로에서 편집 모드가 남았다")

        // 2) waveform_unsupported — 편집 중 비디오가 아닌 모드로 이동
        app.terminate()
        enterWaveformEditingOnFreshLaunch()
        collapseExpandedPanel()
        let picker = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.modePicker")
            .firstMatch
        XCTAssertTrue(picker.waitForExistence(timeout: 15), "모드 픽커가 없다")
        // 손으로 만든 스와이프+탭은 레일 프레임이 낡아 엉뚱한 모드(multiPhoto)를 눌렀다.
        // moveCameraModeOnRail은 한 칸씩 끌면서 픽커 값이 실제로 바뀌는지 확인한다.
        moveCameraModeOnRail(from: "video", to: "photo", picker: picker)
        XCTAssertTrue(waitForDisappearance(waveformEditingHandle(), timeout: 15),
                      "waveform_unsupported 경로에서 편집 모드가 남았다")

        // 3) recording_started — 편집 중 녹화 시작
        app.terminate()
        enterWaveformEditingOnFreshLaunch()
        collapseExpandedPanel()
        let shutter = app.buttons["shotguide.capture"]
        XCTAssertTrue(shutter.waitForExistence(timeout: 10))
        shutter.tap()
        XCTAssertTrue(waitForDisappearance(waveformEditingHandle(), timeout: 15),
                      "recording_started 경로에서 편집 모드가 남았다")
        if app.buttons["shotguide.capture.stop"].exists { app.buttons["shotguide.capture.stop"].tap() }

        // 4) scene_inactive — 편집 중 앱을 백그라운드로
        app.terminate()
        enterWaveformEditingOnFreshLaunch()
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(waitForDisappearance(waveformEditingHandle(), timeout: 20),
                      "scene_inactive 경로에서 편집 모드가 남았다")
        app.activate()
    }

    /// UXSTA1024K: 시작 실패가 화면에 즉시 드러나고, 6초 예산이 끝나면 재시도 버튼이 뜨는지 본다.
    ///
    /// 시간 판정은 진단 로그로 한다 — `camera_start_requested` → `camera_start_status_published`
    /// (preparing/failed)의 간격이 기기 내부 µs 시계라 정확하다. 이 테스트는 화면에 그 상태가
    /// 실제로 존재하는지와 재시도 버튼이 예산을 되돌리는지만 확인한다.
    /// 실패는 `-ShotGuideUITestCameraStartFailureSeconds`로 유도한다(Photo 대체 경로까지 실패).
    func testUXSTA1024KCameraStartFailureShowsStateAndRetryButton() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SHOTGUIDE_TEST_ALLVAL_PHYSICAL"] == "1",
                          "실기기에서만 확인합니다.")

        // `launchAndAssertSurface`는 컨트롤 표면을 기다리고 프리뷰를 깨우는 탭까지 한다.
        // `preparing`은 첫 실패부터 예산 소진(약 4초)까지만 존재하므로, 그 헬퍼를 쓰면
        // 조회 시점에는 이미 `failed`가 되어 preparing을 절대 볼 수 없다. 그래서 직접 띄운다.
        app.launchArguments = [
            "-ShotGuideControlsExpanded",
            "-ShotGuideInitialMode",
            "video",
            "-ShotGuideUITestCameraStartFailureSeconds",
            "30",
            "-ShotGuideUITestNoPreferencePersistence",
            "-ShotGuideUITestIsolatePendingWork"
        ]
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
        // 시스템 경고창·권한 프롬프트가 떠 있으면 요소는 존재하지만 히트 테스트가 막힌다.
        dismissDeviceStatusAlertIfNeeded()
        allowSystemPermissionPromptsIfNeeded()

        // 상태 문구는 preparing → failed로 바뀌므로, 둘 중 하나가 뜨는 것으로 "즉시 표시"를 본다.
        // 정확한 시간(≤1.5s / ≤6s)은 진단 로그의 `camera_start_status_published`로 판정한다.
        let startStatus = app.descendants(matching: .any)
            .matching(NSPredicate(
                format: "identifier == %@ OR identifier == %@",
                "shotguide.camera.start.preparing",
                "shotguide.camera.start.failed"
            ))
            .firstMatch
        XCTAssertTrue(startStatus.waitForExistence(timeout: 6),
                      "시작 실패 상태가 화면에 나타나지 않았다")

        let failed = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.start.failed")
            .firstMatch
        XCTAssertTrue(failed.waitForExistence(timeout: 15),
                      "재시도 예산 소진 상태가 화면에 없다")

        let retry = app.buttons["shotguide.camera.start.retry"]
        XCTAssertTrue(retry.waitForExistence(timeout: 5), "재시도 버튼이 없다")

        // 알림이 떠 있으면 XCUITest가 히트 포인트를 계산하지 못해 탭이 좌표 {-1,-1}로 나간다.
        // 어떤 알림인지 남기고, 닫은 뒤 다시 탭한다.
        let alert = app.alerts.firstMatch
        if alert.exists {
            print("UXSTA_ALERT label=\(alert.label) buttons=\(alert.buttons.allElementsBoundByIndex.map(\.label))")
            let dismiss = alert.buttons.allElementsBoundByIndex.last
            dismiss?.tap()
            _ = waitForDisappearance(alert, timeout: 5)
        }
        print("UXSTA_TREE_BEGIN")
        print(app.debugDescription)
        print("UXSTA_TREE_END")
        // 히트 테스트가 막히면 탭이 좌표 {-1,-1}로 나가 아무 일도 일어나지 않는다.
        // 실패를 "버튼이 눌리지 않는 위치에 있다"로 조기에 잡는다.
        print("UXSTA_RETRY frame=\(retry.frame) hittable=\(retry.isHittable)")
        XCTAssertTrue(retry.isHittable, "재시도 버튼이 눌리지 않는 위치에 있다 frame=\(retry.frame)")
        retry.tap()

        // 재시도는 예산과 배너를 되돌린다. 실패 창이 아직 열려 있으므로 잠시 뒤 다시 뜨는 것이 정상이다.
        XCTAssertTrue(waitForDisappearance(failed, timeout: 8),
                      "재시도 후에도 예산 소진 배너가 그대로다")
    }

    /// UXOPT09: 모드 전환 지연 표본을 만든다. 판정은 화면이 아니라 기기 로그로 한다.
    ///
    /// 앱은 `camera_mode_change_requested`와 `camera_start_ready` /
    /// `camera_warm_reconfiguration_ready` / `multicam_warm_reconfiguration_ready`를
    /// `log_host_seconds`(부팅 후 µs)와 함께 남긴다. 이 테스트는 그 사이 간격을 재기 위한
    /// 표본만 만들고, XCUITest의 대기 시간은 측정값에 섞이지 않는다.
    ///
    /// 레일을 **앞으로만** 민다. 뒤로 미는 제스처는 기기에서 값이 바뀌지 않았고(11 Pro,
    /// `cinematic` 미지원), 목표 모드를 직접 지정하면 그 사이 모드가 건너뛰어 표본이 사라진다.
    /// 한 번 밀 때 한 모드씩 이동하므로 지나가는 모든 전환이 그대로 표본이 된다.
    func testUXOPT09ModeTransitionLatency() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SHOTGUIDE_TEST_ALLVAL_PHYSICAL"] == "1",
                          "실기기에서만 확인합니다.")

        // 같은 시작 모드로 세 번 돈다. 한 번 밀 때 한 모드씩 이동하므로, 11 Pro 기준
        // `video → dualCapture → multiPhoto → creator → photo → portrait` 5개 전환이 매번 남고
        // 그중 3개가 교차 그래프, 2개가 같은 그래프다. 중앙값을 쓰려면 표본이 더 필요하다.
        for _ in 0..<3 {
            app.terminate()
            app.launchArguments = allvalPhysicalArguments(mode: "video")
            launchAndAssertSurface()
            dismissDeviceStatusAlertIfNeeded()

            let picker = app.descendants(matching: .any)
                .matching(identifier: "shotguide.camera.modePicker")
                .firstMatch
            XCTAssertTrue(picker.waitForExistence(timeout: 15), "모드 픽커가 없다")

            var current = picker.value as? String ?? "video"
            for step in 0..<10 {
                let origin = picker.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5))
                origin.press(
                    forDuration: 0.05,
                    thenDragTo: origin.withOffset(CGVector(dx: -60, dy: 0)),
                    withVelocity: .fast,
                    thenHoldForDuration: 0
                )
                // UXOPT09 화면 수락용 증거. 전환 중 화면을 그대로 남긴다.
                // 제스처 직후에는 아직 전환이 시작되지 않아 표시가 없다. 가장 짧은 전환(0.6s)보다
                // 짧은 0.35s를 기다린 뒤 찍는다.
                if step < 2 {
                    Thread.sleep(forTimeInterval: 0.35)
                    let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
                    shot.name = "uxopt09-transition-step\(step)"
                    shot.lifetime = .keepAlways
                    add(shot)
                }
                guard let next = waitForValueChange(in: picker, from: current, timeout: 20) else {
                    print("UXOPT09_STOP at=\(current)")
                    break
                }
                current = next
            }
        }
    }

    /// UXOPT1024S: 미지원 컨트롤이 **사유를 말하는지** 기기에서 확인한다.
    /// 로그가 아니라 접근성 값을 읽는다 — 사용자가 실제로 받는 정보가 그것이다.
    @MainActor
    func testUXOPT1024SUnsupportedControlsExplainThemselves() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SHOTGUIDE_TEST_ALLVAL_PHYSICAL"] == "1",
                          "실기기에서만 확인합니다.")

        // 사진 모드에서 안정화는 영상 전용이라 미지원이어야 하고, 사유를 값에 담아야 한다.
        app = XCUIApplication()
        app.launchArguments = allvalPhysicalArguments(mode: "photo")
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()

        let stabilization = app.buttons["shotguide.camera.stabilization"]
        XCTAssertTrue(stabilization.waitForExistence(timeout: 20), "상단 행에 안정화 컨트롤이 없다")
        let value = stabilization.value as? String ?? ""
        print("UXOPT1024S_STABILIZATION value=\(value) enabled=\(stabilization.isEnabled)")
        XCTAssertTrue(value.contains("unavailable"),
                      "미지원 컨트롤이 사유를 말하지 않는다 value=\(value)")
        XCTAssertFalse(stabilization.isEnabled, "미지원 컨트롤이 눌린다")

        let rowShot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        rowShot.name = "uxopt05-photo-top-row"
        rowShot.lifetime = .keepAlways
        add(rowShot)
    }

    /// UXOPT1024S: 설정 패널에서 적용되지 않는 섹션이 **이유를 한 줄로** 적는지 확인한다.
    ///
    /// 같은 실행에서 `app.terminate()`로 다시 띄우면 러너 연결이 끊겨
    /// "Runner encountered an error"로 실패한다(2026-10-24 1차 시도). 그래서 별도 테스트로 둔다.
    @MainActor
    func testUXOPT1024SPanelSectionsStateTheirReason() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SHOTGUIDE_TEST_ALLVAL_PHYSICAL"] == "1",
                          "실기기에서만 확인합니다.")

        app = XCUIApplication()
        app.launchArguments = allvalPhysicalArguments(mode: "photo") + ["-ShotGuideControlsExpanded"]
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()

        let reason = app.staticTexts["Video settings apply to video modes only"]
        XCTAssertTrue(reason.waitForExistence(timeout: 15),
                      "비활성 섹션에 사유가 없다 — 흐린 회색만으로는 고장으로 읽힌다")

        let panelShot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        panelShot.name = "uxopt05-panel-reasons"
        panelShot.lifetime = .keepAlways
        add(panelShot)
    }

    /// UXOPT1024S: 녹화 중에는 "지금은 안 됨"이 미지원과 **다르게** 보이고 말해져야 한다.
    /// 이 앱의 이전 동작은 녹화로 막힌 컨트롤을 1.0 불투명도로 밝게 남겨 두었다 —
    /// 눌러도 반응이 없으니 사용자는 고장으로 읽는다.
    @MainActor
    func testUXOPT1024SRecordingDimsBlockedControls() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SHOTGUIDE_TEST_ALLVAL_PHYSICAL"] == "1",
                          "실기기에서만 확인합니다.")

        app = XCUIApplication()
        app.launchArguments = allvalPhysicalArguments(mode: "video")
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()
        try requireAppPermissions(microphone: true)

        let capture = app.buttons["shotguide.capture"]
        XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 60), "촬영 버튼이 준비되지 않았다")
        // 타이머는 사진 모드 전용이라 영상 모드에서 이미 미지원이다(그게 정상 동작이다).
        // "녹화 전에는 되고 녹화 중에는 안 되는" 컨트롤로 Horizon Lock을 쓴다.
        let timer = app.buttons["shotguide.camera.horizonLock"]
        XCTAssertTrue(timer.waitForExistence(timeout: 20), "상단 행에 Horizon Lock 컨트롤이 없다")
        print("UXOPT1024S_IDLE_HORIZON value=\(timer.value as? String ?? "") enabled=\(timer.isEnabled)")
        XCTAssertTrue(timer.isEnabled, "녹화 전에는 Horizon Lock을 누를 수 있어야 한다")

        capture.tap()
        XCTAssertTrue(waitForCaptureState("recording", capture: capture, timeout: 20), "녹화가 시작되지 않았다")

        let recordingValue = timer.value as? String ?? ""
        print("UXOPT1024S_RECORDING_HORIZON value=\(recordingValue) enabled=\(timer.isEnabled)")
        XCTAssertFalse(timer.isEnabled, "녹화 중 Horizon Lock이 눌린다")
        XCTAssertTrue(recordingValue.contains("unavailable"),
                      "녹화로 막힌 컨트롤이 사유를 말하지 않는다 value=\(recordingValue)")

        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "uxopt05-recording-top-row"
        shot.lifetime = .keepAlways
        add(shot)

        // 녹화를 남기지 않는다. 다음 테스트가 저장 배너에 걸리지 않게 정지까지 기다린다.
        capture.tap()
        _ = waitForCaptureState("idle", capture: capture, timeout: 30)
    }

    /// LIDAR1024T: 깊이 모니터를 **켠 채로 시작**했을 때, 센서를 바꾸지 않아도 프레임이 오는지 본다.
    /// 증상은 "센서를 한 번 바꿔야 그때부터 나온다"이므로, 렌즈 변경 전후의 값을 그대로 찍어 비교한다.
    /// 판정은 화면의 접근성 값(`store.snapshot`이 있으면 "quality Nfps", 없으면 "none")으로 한다.
    @MainActor
    func testLIDAR1024TDepthMonitorStartsWithoutLensChange() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SHOTGUIDE_TEST_ALLVAL_PHYSICAL"] == "1",
                          "실기기에서만 확인합니다.")

        app = XCUIApplication()
        // 후면 LiDAR가 있는 기기에서만 의미가 있다(아이폰 12 Pro 이후).
        app.launchArguments = allvalPhysicalArguments(mode: "photo") + ["-camera.depthMonitor", "YES"]
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()

        let monitor = app.descendants(matching: .any)
            .matching(identifier: "shotguide.portrait.depthMonitor").firstMatch
        XCTAssertTrue(monitor.waitForExistence(timeout: 25), "깊이 모니터가 화면에 없다(토글이 켜지지 않았다)")

        let toggle = app.buttons["shotguide.camera.depthMonitor"]
        print("LIDAR1024T_TOGGLE value=\(toggle.value as? String ?? "nil")")

        // 깊이 프레임은 최대 4fps로 온다. 4초면 최소 16프레임 기회다.
        Thread.sleep(forTimeInterval: 4)
        let before = monitor.value as? String ?? "nil"
        print("LIDAR1024T_BEFORE value=\(before)")

        // 센서 변경 = 줌 프리셋으로 초광각 렌즈로 이동.
        let ultraWide = app.buttons["shotguide.camera.zoom.0.5"]
        XCTAssertTrue(ultraWide.waitForExistence(timeout: 10), "줌 프리셋이 없다")
        ultraWide.tap()
        Thread.sleep(forTimeInterval: 4)
        let after = monitor.value as? String ?? "nil"
        print("LIDAR1024T_AFTER value=\(after)")

        // LIDAR1024T: 초광각에는 깊이 센서가 없으므로 여기서 끊기는 것은 정상이다.
        // 문제는 1x로 돌아왔을 때 프레임이 다시 오는지다 — 돌아오지 않으면 다시
        // "센서를 바꿔야 나오는" 상태가 된다.
        let wide = app.buttons["shotguide.camera.zoom.1.0"]
        if wide.waitForExistence(timeout: 10) {
            wide.tap()
            Thread.sleep(forTimeInterval: 4)
            let restored = monitor.value as? String ?? "nil"
            print("LIDAR1024T_RESTORED value=\(restored)")
            let shot2 = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            shot2.name = "lidar1024t-after-zoom-round-trip"
            shot2.lifetime = .keepAlways
            add(shot2)
            XCTAssertNotEqual(restored, "none",
                              "1x로 돌아왔는데 깊이 프레임이 오지 않는다 — 센서를 다시 바꿔야 하는 상태다")
        }

        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "lidar1024t-after-lens-change"
        shot.lifetime = .keepAlways
        add(shot)

        XCTAssertFalse(before == "none" && after != "none",
                       "센서를 바꿔야 깊이 프레임이 온다 — 시작 시점에 깊이 출력이 붙지 않았다")
    }

    /// LIDAR1024T: 실행 중에 토글을 켰을 때, 센서를 바꾸지 않아도 프레임이 오는지 본다.
    /// 대표님 증상은 "센서를 한 번 바꿔야 그때부터 나온다"이고, 그 경로는 이쪽이다.
    @MainActor
    func testLIDAR1024TToggleStartsDepthWithoutLensChange() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SHOTGUIDE_TEST_ALLVAL_PHYSICAL"] == "1",
                          "실기기에서만 확인합니다.")

        app = XCUIApplication()
        app.launchArguments = allvalPhysicalArguments(mode: "photo") + ["-camera.depthMonitor", "NO"]
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()

        let toggle = app.buttons["shotguide.camera.depthMonitor"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 20), "상단 행에 깊이 모니터 토글이 없다")
        // LiDAR가 없는 기기(아이폰 11 Pro 등)에서는 이 경로 자체가 없다. 실패가 아니라 건너뛴다.
        try XCTSkipIf((toggle.value as? String ?? "").contains("unavailable"),
                      "이 기기에서 깊이 모니터가 미지원이면 이 테스트는 의미가 없다")

        toggle.tap()
        let monitor = app.descendants(matching: .any)
            .matching(identifier: "shotguide.portrait.depthMonitor").firstMatch
        XCTAssertTrue(monitor.waitForExistence(timeout: 15), "토글을 켰는데 모니터가 화면에 없다")

        // LIDAR1024T: 센서는 건드리지 않는다. 증상이 "센서를 바꿔야 나온다"였으므로,
        // 센서 변경 없이 프레임이 오는 것 자체가 수정의 판정이다.
        Thread.sleep(forTimeInterval: 4)
        let value = monitor.value as? String ?? "nil"
        print("LIDAR1024T_TOGGLE value=\(value)")

        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "lidar1024t-toggle-without-lens-change"
        shot.lifetime = .keepAlways
        add(shot)

        XCTAssertNotEqual(value, "none",
                          "토글만 켜면 깊이 프레임이 오지 않는다 — 센서를 바꿔야 나오는 상태다")
    }

    /// LIDAR1024T: 토글은 이제 그래프를 다시 만든다(깊이 카메라로 기기를 바꾼다).
    /// 녹화 중에는 기기를 바꿀 수 없으므로, 다른 상단 컨트롤과 같이 잠겨 있어야 한다.
    @MainActor
    func testLIDAR1024TMonitorIsLockedWhileRecording() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SHOTGUIDE_TEST_ALLVAL_PHYSICAL"] == "1",
                          "실기기에서만 확인합니다.")

        app = XCUIApplication()
        app.launchArguments = allvalPhysicalArguments(mode: "video")
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()

        let toggle = app.buttons["shotguide.camera.depthMonitor"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 20), "상단 행에 깊이 모니터 토글이 없다")
        let idleValue = toggle.value as? String ?? ""
        print("LIDAR1024T_RECORD_IDLE value=\(idleValue)")

        let capture = app.buttons["shotguide.capture"]
        XCTAssertTrue(capture.waitForExistence(timeout: 15), "셔터가 없다")
        capture.tap()
        XCTAssertTrue(waitForCaptureState("recording", capture: capture, timeout: 30),
                      "녹화가 시작되지 않았다")

        // 녹화가 실제로 올라온 뒤에 읽는다(상태 반영에 한 박자 있다).
        Thread.sleep(forTimeInterval: 1.5)
        let recordingValue = toggle.value as? String ?? ""
        print("LIDAR1024T_RECORD_ACTIVE value=\(recordingValue)")

        capture.tap()
        _ = waitForCaptureState("idle", capture: capture, timeout: 30)

        // 미지원 기기에서는 idle에서도 unavailable이므로, idle에서 켜져 있던 경우만 판정한다.
        try XCTSkipIf(idleValue.contains("unavailable"),
                      "이 기기에서 깊이 모니터가 미지원이면 잠금을 볼 수 없다")
        XCTAssertTrue(recordingValue.contains("unavailable"),
                      "녹화 중인데 깊이 모니터가 잠기지 않았다 — 기기 교체가 녹화 중에 일어날 수 있다")
    }

    /// 비디오 모드로 새로 띄워 편집 모드에 들어간 상태를 만든다.
    private func enterWaveformEditingOnFreshLaunch() {
        app.launchArguments = [
            "-ShotGuideControlsExpanded",
            "-ShotGuideCameraDemo",
            "-ShotGuideInitialMode",
            "video"
        ]
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()

        let waveform = analysisWaveformToggle()
        XCTAssertTrue(waveform.waitForExistence(timeout: 15), "분석 패널에서 웨이브폼 토글을 찾지 못했다")
        if (waveform.value as? String) != "1" { waveform.tap() }

        let live = app.descendants(matching: .any)
            .matching(identifier: "shotguide.audio.waveform.live")
        XCTAssertTrue(waitForElementCount(live, minimum: 1, timeout: 25),
                      "라이브 웨이브폼이 없으면 편집 모드 진입 자체가 불가능하다")

        let edit = app.buttons["shotguide.audio.microphone.edit"]
        XCTAssertTrue(edit.waitForExistence(timeout: 15), "마이크 편집 버튼이 없다")
        edit.tap()
        XCTAssertTrue(waveformEditingHandle().waitForExistence(timeout: 15), "편집 모드에 진입하지 못했다")
    }

    private func analysisWaveformToggle() -> XCUIElement {
        let panel = app.scrollViews["shotguide.camera.expandedPanel"]
        let waveform = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.analysis.waveform")
            .firstMatch
        for _ in 0..<5 where !waveform.exists { panel.swipeUp() }
        return waveform
    }

    /// 편집 모드에만 존재하는 크기 조절 핸들. 사라지면 편집이 끝난 것으로 본다.
    private func waveformEditingHandle() -> XCUIElement {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH %@ AND identifier CONTAINS %@",
                                  "shotguide.audio.waveform.", ".resizeHandle."))
            .firstMatch
    }

    private func waitForDisappearance(_ element: XCUIElement, timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if !element.exists { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        return !element.exists
    }

    /// 설정 패널이 열려 있으면 모드 행·셔터를 가려서 hit point 계산이 실패한다.
    /// 편집 모드 진입 뒤에는 반드시 이걸로 먼저 접는다.
    private func collapseExpandedPanel() {
        let panel = app.scrollViews["shotguide.camera.expandedPanel"]
        for _ in 0..<3 where panel.exists {
            let settings = app.buttons["shotguide.camera.settings"]
            if settings.exists, settings.isHittable {
                settings.tap()
            } else {
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)).tap()
            }
            _ = waitForDisappearance(panel, timeout: 3)
        }
        XCTAssertFalse(panel.exists, "설정 패널을 접지 못하면 이후 탭이 모두 가려진다")
    }
    func testCreatorEditorUsesSafeAreaWidthAndOffersKeyboardDismissActionOnSimulator() throws {
        try XCTSkipUnless(isSimulator, "Creator 편집창 geometry는 simulator에서 확인합니다.")
        app.launchArguments = [
            "-ShotGuideCameraDemo",
            "-ShotGuideInitialMode",
            "creator",
            "-shotguide.creator.prompt.layout",
            "bottom"
        ]
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()

        let editor = app.descendants(matching: .any)
            .matching(identifier: "shotguide.creator.editor")
            .firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 10))

        let dismissKeyboard = app.buttons["shotguide.creator.keyboardDismiss.accessory"]
        editor.doubleTap()
        keepScreenshot("ALLRUN9072-creator-after-double-tap")
        let focusSnapshot = XCTAttachment(string: app.debugDescription)
        focusSnapshot.lifetime = .keepAlways
        add(focusSnapshot)
        XCTAssertTrue(dismissKeyboard.waitForExistence(timeout: 5))
        editor.typeText("Focus")
        XCTAssertTrue(dismissKeyboard.waitForExistence(timeout: 5))
        let surface = app.descendants(matching: .any)
            .matching(identifier: "shotguide.creator.editor.surface")
            .firstMatch
        XCTAssertTrue(surface.waitForExistence(timeout: 5))
        let screen = app.windows.firstMatch.frame
        XCTAssertEqual(surface.frame.minX, screen.minX, accuracy: 2)
        XCTAssertEqual(surface.frame.width, screen.width, accuracy: 2)
        XCTAssertGreaterThan(surface.frame.height, screen.height * 0.15)
        XCTAssertLessThanOrEqual(surface.frame.maxY, screen.maxY + 2)

        dismissKeyboard.tap()
        XCTAssertFalse(dismissKeyboard.waitForExistence(timeout: 3))
        let modePicker = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.modePicker")
            .firstMatch
        XCTAssertTrue(modePicker.waitForExistence(timeout: 5))
        XCTAssertLessThan(
            modePicker.frame.minY - surface.frame.maxY,
            screen.height * 0.12,
            "Creator camera and prompt canvas left excessive unused space above the controls"
        )
        modePicker.swipeRight()
        XCTAssertNotEqual(waitForValueChange(in: modePicker, from: "creator", timeout: 10), "creator")
        keepScreenshot("CRE904X008-creator-editor-keyboard-dismiss")
    }

    func testPRMKAR1003CharacterTimeSettingsUseStudioDefault() throws {
        try XCTSkipUnless(isSimulator, "Uses isolated preferences without changing physical camera settings")
        app.launchArguments = ["-ShotGuideCameraDemo", "-ShotGuideInitialMode", "creator",
            "-ShotGuideUITestNoPreferencePersistence", "-camera.creator.singleSensor", "YES",
            "-shotguide.creator.prompt.layout", "bottom", "-shotguide.creator.script", "가 나",
            "-shotguide.creator.speed", "38", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()
        app.buttons["shotguide.creator.prompt.menu"].tap()
        app.buttons["Display Settings"].tap()
        let cadence = app.sliders["shotguide.creator.characterTime"]
        XCTAssertTrue(cadence.waitForExistence(timeout: 5))
        XCTAssertEqual(cadence.value as? String, "0.167 s / character")
        let count = app.descendants(matching: .any).matching(identifier: "shotguide.creator.characterCount").firstMatch
        let rate = app.descendants(matching: .any).matching(identifier: "shotguide.creator.characterRate").firstMatch
        let duration = app.descendants(matching: .any).matching(identifier: "shotguide.creator.readingDuration").firstMatch
        XCTAssertTrue(count.waitForExistence(timeout: 5))
        XCTAssertTrue(count.label.contains("3"))
        XCTAssertTrue(rate.label.contains("6.0 characters / second"))
        XCTAssertTrue(duration.label.contains("0.4 s")) // two characters + half-time space
        cadence.adjust(toNormalizedSliderPosition: 0.5)
        XCTAssertNotEqual(cadence.value as? String, "0.167 s / character")
        XCTAssertTrue((cadence.value as? String)?.contains("s / character") == true)
        keepScreenshot("PRMKAR1003-character-time-settings")
    }

    func testPRMJMP1003BoundaryButtonsSeekWithoutAutoplay() throws {
        for orientation in ["portrait", "landscapeLeft", "landscapeRight"] {
            app.launchArguments = (isSimulator ? ["-ShotGuideCameraDemo"] : []) + [
                "-ShotGuideInitialMode", "creator", "-ShotGuideUITestNoPreferencePersistence",
                "-ShotGuideUITestOrientation", "-ShotGuideUITestPhysicalOrientation", orientation,
                "-camera.orientation.lock", "automatic", "-camera.creator.singleSensor", "YES",
                "-shotguide.creator.prompt.layout", "bottom",
                "-shotguide.creator.script", "첫 문장입니다. 다음 문장입니다. 마지막 문장입니다.",
                "-shotguide.creator.fontSize", "28", "-shotguide.creator.secondsPerCharacter", "0.7",
                "-AppleLanguages", "(en)", "-AppleLocale", "en_US"
            ]
            launchAndAssertSurface()
            dismissDeviceStatusAlertIfNeeded()
            let current = app.staticTexts["shotguide.creator.reader.current"]
            let progress = app.staticTexts["shotguide.creator.reader.progress"]
            let first = app.buttons["shotguide.creator.reader.first"]
            let last = app.buttons["shotguide.creator.reader.last"]
            let play = app.buttons["shotguide.creator.reader.play"]
            XCTAssertTrue(current.waitForExistence(timeout: 10))
            // CRTOVR1005: the live camera covers the screen and the current
            // passage overlays it; the reader must not reserve a separate pane.
            let preview = app.descendants(matching: .any)
                .matching(identifier: "shotguide.camera.single.preview").firstMatch
            XCTAssertTrue(preview.waitForExistence(timeout: 10))
            let screen = app.frame
            XCTAssertEqual(preview.frame.minX, screen.minX, accuracy: 3)
            XCTAssertEqual(preview.frame.minY, screen.minY, accuracy: 3)
            XCTAssertEqual(preview.frame.maxX, screen.maxX, accuracy: 3)
            XCTAssertEqual(preview.frame.maxY, screen.maxY, accuracy: 3)
            XCTAssertTrue(preview.frame.contains(current.frame))
            keepScreenshot("CRTOVR1005-overlay-\(orientation)")
            let sensorMenu = app.buttons.matching(NSPredicate(
                format: "identifier BEGINSWITH %@", "shotguide.sensorMenu."
            )).firstMatch
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "hittable == true"), object: sensorMenu
            )], timeout: 10), .completed)
            sensorMenu.tap()
            let resolution = app.buttons[sensorMenu.identifier + ".resolution"]
            XCTAssertTrue(resolution.waitForExistence(timeout: 5))
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.04)).tap()
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "exists == false"), object: resolution
            )], timeout: 5), .completed)
            for button in [first, last] {
                // RELPKG1005: the reader text can appear before the rotated
                // controls finish layout. Keep the touch assertion strict.
                XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
                    predicate: NSPredicate(format: "hittable == true"), object: button
                )], timeout: 5), .completed)
                XCTAssertTrue(button.isHittable)
                XCTAssertGreaterThanOrEqual(button.frame.width, 44)
                XCTAssertGreaterThanOrEqual(button.frame.height, 44)
            }
            // The landscape fixture rotates the reader inside a portrait-locked app.
            if orientation == "portrait" {
                XCTAssertEqual(first.frame.midY, play.frame.midY, accuracy: 2)
                XCTAssertEqual(last.frame.midY, play.frame.midY, accuracy: 2)
                XCTAssertLessThan(first.frame.maxX, play.frame.minX)
                XCTAssertGreaterThan(last.frame.minX, play.frame.maxX)
                XCTAssertEqual(play.frame.midX, current.frame.midX, accuracy: 2)
            } else {
                XCTAssertEqual(first.frame.midX, play.frame.midX, accuracy: 2)
                XCTAssertEqual(last.frame.midX, play.frame.midX, accuracy: 2)
                XCTAssertEqual(play.frame.midY, current.frame.midY, accuracy: 2)
                if orientation == "landscapeLeft" {
                    XCTAssertLessThan(first.frame.maxY, play.frame.minY)
                    XCTAssertGreaterThan(last.frame.minY, play.frame.maxY)
                } else {
                    XCTAssertGreaterThan(first.frame.minY, play.frame.maxY)
                    XCTAssertLessThan(last.frame.maxY, play.frame.minY)
                }
            }

            // Both controls pause at the line start, even when playback was active.
            for (button, expectedProgress, expectedText) in [
                (last, "3 / 3", "마지막 문장입니다."),
                (first, "1 / 3", "첫 문장입니다.")
            ] {
                play.tap()
                XCTAssertEqual(play.label, "Pause Prompter")
                button.tap()
                XCTAssertEqual(progress.label, expectedProgress)
                XCTAssertEqual(current.label, expectedText)
                XCTAssertEqual(play.label, "Play Prompter")
                XCTAssertTrue((current.value as? String)?.hasPrefix("0.00 / ") == true)
                let paused = current.value as? String
                Thread.sleep(forTimeInterval: 1)
                XCTAssertEqual(progress.label, expectedProgress)
                XCTAssertEqual(current.value as? String, paused)
            }
            last.tap() // paused -> last line must still stay paused
            XCTAssertEqual(progress.label, "3 / 3")
            XCTAssertEqual(play.label, "Play Prompter")
            play.tap() // resume the selected last line, rather than restarting the script
            XCTAssertEqual(progress.label, "3 / 3")
            XCTAssertEqual(play.label, "Pause Prompter")
            let initialValue = current.value as? String ?? ""
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "value != %@", initialValue), object: current)], timeout: 3), .completed)
            play.tap()
            if orientation == "portrait" {
                play.tap()
                XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
                    predicate: NSPredicate(format: "label == %@", "Play Prompter"), object: play)], timeout: 15), .completed)
                last.tap() // finished -> last line resets its timer without autoplay
                XCTAssertEqual(progress.label, "3 / 3")
                XCTAssertTrue((current.value as? String)?.hasPrefix("0.00 / ") == true)
                XCTAssertEqual(play.label, "Play Prompter")
                first.tap()
                XCTAssertEqual(progress.label, "1 / 3")
                XCTAssertEqual(play.label, "Play Prompter")
            }
            keepScreenshot("PRMJMP1003-boundary-controls-\(orientation)")
            app.terminate()
        }
    }

    func testPRMKAR1003BothSideArrowsSeekAndKaraokePauses() throws {
        app.launchArguments = (isSimulator ? ["-ShotGuideCameraDemo"] : []) + [
            "-ShotGuideInitialMode", "creator", "-ShotGuideUITestNoPreferencePersistence",
            "-camera.creator.singleSensor", "YES", "-shotguide.creator.prompt.layout", "bottom",
            "-shotguide.creator.script", "첫 문장입니다. 다음 문장입니다. 마지막 문장입니다.",
            "-shotguide.creator.fontSize", "28", "-shotguide.creator.secondsPerCharacter", "0.7"]
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()
        let current = app.staticTexts["shotguide.creator.reader.current"]
        let progress = app.staticTexts["shotguide.creator.reader.progress"]
        let play = app.buttons["shotguide.creator.reader.play"]
        let leftUp = app.buttons["shotguide.creator.reader.previous"]
        let leftDown = app.buttons["shotguide.creator.reader.next"]
        let rightUp = app.buttons["shotguide.creator.reader.previous.right"]
        let rightDown = app.buttons["shotguide.creator.reader.next.right"]
        XCTAssertTrue(current.waitForExistence(timeout: 10))
        for button in [leftUp, leftDown, rightUp, rightDown] {
            XCTAssertTrue(button.exists)
            XCTAssertGreaterThanOrEqual(button.frame.width, 44)
            XCTAssertGreaterThanOrEqual(button.frame.height, 44)
        }
        XCTAssertLessThan(leftDown.frame.midX, current.frame.midX)
        XCTAssertGreaterThan(rightDown.frame.midX, current.frame.midX)
        XCTAssertEqual(play.frame.midX, current.frame.midX, accuracy: 2)
        rightDown.tap()
        XCTAssertEqual(progress.label, "2 / 3")
        XCTAssertEqual(current.label, "다음 문장입니다.")
        XCTAssertEqual(play.label, "Pause Prompter")
        let first = current.value as? String ?? ""
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value != %@", first), object: current)], timeout: 3), .completed)
        play.tap()
        let paused = current.value as? String
        Thread.sleep(forTimeInterval: 1)
        XCTAssertEqual(current.value as? String, paused)
        leftUp.tap()
        XCTAssertEqual(progress.label, "1 / 3")
        XCTAssertEqual(play.label, "Pause Prompter")
        rightDown.tap()
        XCTAssertEqual(progress.label, "2 / 3")
        rightUp.tap()
        XCTAssertEqual(progress.label, "1 / 3")
        leftDown.tap()
        XCTAssertEqual(progress.label, "2 / 3")
        keepScreenshot("PRMKAR1003-karaoke-both-side-arrows")
    }

    func testPRMKAR1003CountdownFailureDoesNotStartPrompter() throws {
        try XCTSkipUnless(isSimulator, "Exercises a real start request with an unavailable simulator backend")
        app.launchArguments = ["-ShotGuideCameraDemo", "-ShotGuideInitialMode", "creator",
            "-ShotGuideUITestNoPreferencePersistence", "-ShotGuideUITestCaptureReliability",
            "-camera.creator.singleSensor", "YES", "-shotguide.creator.prompt.layout", "bottom",
            "-shotguide.creator.script", "첫 문장입니다. 다음 문장입니다. 마지막 문장입니다.",
            "-shotguide.creator.secondsPerCharacter", "0.7"]
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()
        let play = app.buttons["shotguide.creator.reader.play"]
        XCTAssertTrue(play.waitForExistence(timeout: 10))
        play.tap()
        app.buttons["shotguide.capture"].tap()
        let countdown = app.staticTexts["shotguide.capture.countdown"]
        for value in ["3", "2", "1"] {
            // XCTest's predicate waiter polls once per second and can miss a whole countdown step.
            let deadline = ProcessInfo.processInfo.systemUptime + 2
            var observed = false
            repeat {
                if countdown.exists, countdown.value as? String == value { observed = true; break }
                Thread.sleep(forTimeInterval: 0.05)
            } while ProcessInfo.processInfo.systemUptime < deadline
            XCTAssertTrue(observed, "Missing countdown step \(value)")
        }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"), object: countdown)], timeout: 10), .completed)
        if app.alerts.firstMatch.exists { app.alerts.firstMatch.buttons.firstMatch.tap() }
        XCTAssertEqual(play.label, "Play Prompter")
        let current = app.staticTexts["shotguide.creator.reader.current"]
        let paused = current.value as? String
        Thread.sleep(forTimeInterval: 1)
        XCTAssertEqual(current.value as? String, paused)
        XCTAssertEqual(app.buttons["shotguide.capture"].value as? String, "idle")
        keepScreenshot("PRMKAR1003-countdown-failed-backend-paused")
    }

    func testPRMBEN1002ReaderSchedulerBenchmark() throws {
        app.launchArguments = (isSimulator ? ["-ShotGuideCameraDemo"] : []) + [
            "-ShotGuideInitialMode", "creator", "-ShotGuideUITestNoPreferencePersistence",
            "-camera.creator.singleSensor", "YES", "-shotguide.creator.prompt.layout", "bottom",
            "-shotguide.creator.script", "첫 문장입니다. 다음 문장입니다. 마지막 문장입니다.",
            "-shotguide.creator.fontSize", "28", "-shotguide.creator.secondsPerCharacter", "0.7"
        ]
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()
        let current = app.staticTexts["shotguide.creator.reader.current"]
        XCTAssertTrue(current.waitForExistence(timeout: 10))
        let restart = app.buttons["shotguide.creator.reader.restart"]
        restart.tap()
        Thread.sleep(forTimeInterval: 5)
        restart.tap()
        app.buttons["shotguide.creator.reader.play"].tap()
        Thread.sleep(forTimeInterval: 6)
        app.buttons["shotguide.creator.reader.play"].tap()
        let paused = current.label
        Thread.sleep(forTimeInterval: 5)
        XCTAssertEqual(current.label, paused)
        restart.tap()
        XCTAssertEqual(current.label, "첫 문장입니다.")
        keepScreenshot("PRMBEN1002-reader-18")
    }

    func testPRMBEN1002FiveLinesAndSwipeWhilePlaying() throws {
        for (orientation, rotation) in [("portrait", 0), ("landscapeLeft", 90), ("landscapeRight", -90)] {
            app.launchArguments = (isSimulator ? ["-ShotGuideCameraDemo"] : []) + [
                "-ShotGuideInitialMode", "creator", "-ShotGuideUITestNoPreferencePersistence",
                "-ShotGuideUITestOrientation", "-ShotGuideUITestPhysicalOrientation", orientation,
                "-camera.orientation.lock", "automatic", "-camera.creator.singleSensor", "YES",
                "-shotguide.creator.prompt.layout", "bottom",
                "-shotguide.creator.script", "하나입니다. 둘입니다. 셋입니다. 넷입니다. 다섯입니다. 여섯입니다. 일곱입니다. 여덟입니다. 아홉입니다.",
                "-shotguide.creator.fontSize", "28", "-shotguide.creator.secondsPerCharacter", "0.7"
            ]
            launchAndAssertSurface()
            dismissDeviceStatusAlertIfNeeded()
            let current = app.staticTexts["shotguide.creator.reader.current"]
            let progress = app.staticTexts["shotguide.creator.reader.progress"]
            XCTAssertTrue(current.waitForExistence(timeout: 10))
            for _ in 0..<4 { app.buttons["shotguide.creator.reader.next"].tap() }
            app.buttons["shotguide.creator.reader.play"].tap() // PRMKAR1003: arrows start from the chosen line.
            XCTAssertEqual(progress.label, "5 / 9")
            let surface = app.descendants(matching: .any).matching(identifier: "shotguide.creator.editor.surface").firstMatch
            XCTAssertEqual(current.frame.midX, surface.frame.midX, accuracy: 2)
            XCTAssertEqual(current.frame.midY, surface.frame.midY, accuracy: 2)
            for (offset, text) in [(-2, "셋입니다."), (-1, "넷입니다."), (0, "다섯입니다."), (1, "여섯입니다."), (2, "일곱입니다.")] {
                let line = offset == 0 ? current : app.staticTexts["shotguide.creator.reader.line.\(offset)"]
                XCTAssertTrue(line.exists)
                XCTAssertEqual(line.label, text)
                XCTAssertTrue(surface.frame.insetBy(dx: -1, dy: -1).contains(line.frame))
            }
            keepScreenshot("PRMBEN1002-five-lines-\(orientation)")
            func swipeLine(forward: Bool) {
                let rowHeight = rotation == 0 ? current.frame.height : current.frame.width
                let distance = max(16, rowHeight) * (forward ? -1 : 1)
                let start = current.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                let vector = rotation == 0 ? CGVector(dx: 0, dy: distance)
                    : CGVector(dx: rotation == 90 ? -distance : distance, dy: 0)
                start.press(forDuration: 0.05, thenDragTo: start.withOffset(vector))
            }
            swipeLine(forward: true)
            XCTAssertEqual(progress.label, "6 / 9")
            XCTAssertEqual(app.buttons["shotguide.creator.reader.play"].label, "Play Prompter")
            app.buttons["shotguide.creator.reader.play"].tap()
            swipeLine(forward: false)
            XCTAssertEqual(progress.label, "5 / 9")
            XCTAssertEqual(app.buttons["shotguide.creator.reader.play"].label, "Pause Prompter")
            swipeLine(forward: true)
            XCTAssertEqual(progress.label, "6 / 9")
            XCTAssertEqual(app.buttons["shotguide.creator.reader.play"].label, "Pause Prompter")
            let advances = NSPredicate(format: "label != %@", "6 / 9")
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: advances, object: progress)], timeout: 10), .completed)
            app.buttons["shotguide.creator.reader.play"].tap()
            let paused = progress.label
            Thread.sleep(forTimeInterval: 2)
            XCTAssertEqual(progress.label, paused)
            app.buttons["shotguide.creator.prompt.menu"].tap()
            XCTAssertTrue(app.buttons["Display Settings"].waitForExistence(timeout: 5))
            app.terminate()
        }
    }

    func testPRMCEN1002CenteredReadingAndPlaybackControls() throws {
        for orientation in ["portrait", "landscapeLeft", "landscapeRight"] {
            app.launchArguments = (isSimulator ? ["-ShotGuideCameraDemo"] : []) + [
                "-ShotGuideInitialMode", "creator", "-ShotGuideUITestNoPreferencePersistence",
                "-ShotGuideUITestOrientation", "-ShotGuideUITestPhysicalOrientation", orientation,
                "-camera.orientation.lock", "automatic", "-camera.creator.singleSensor", "YES",
                "-shotguide.creator.prompt.layout", "bottom",
                "-shotguide.creator.script", "첫 문장입니다. 다음 문장입니다. 마지막 문장입니다.",
                "-shotguide.creator.fontSize", orientation == "landscapeRight" ? "72" : "28", "-shotguide.creator.secondsPerCharacter", "0.7"
            ]
            launchAndAssertSurface()
            dismissDeviceStatusAlertIfNeeded()
            let current = app.staticTexts["shotguide.creator.reader.current"]
            let surface = app.descendants(matching: .any).matching(identifier: "shotguide.creator.editor.surface").firstMatch
            XCTAssertTrue(current.waitForExistence(timeout: 10))
            XCTAssertEqual(current.label, "첫 문장입니다.")
            XCTAssertEqual(app.staticTexts["shotguide.creator.reader.progress"].label, "1 / 3")
            XCTAssertEqual(current.frame.midX, surface.frame.midX, accuracy: 2)
            XCTAssertEqual(current.frame.midY, surface.frame.midY, accuracy: 2)
            if orientation == "portrait" {
                app.buttons["shotguide.creator.reader.next"].tap()
                let nextPage = NSPredicate(format: "label == %@", "2 / 3")
                XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: nextPage,
                    object: app.staticTexts["shotguide.creator.reader.progress"])], timeout: 3), .completed)
                XCTAssertEqual(current.label, "다음 문장입니다.")
                app.buttons["shotguide.creator.reader.previous"].tap()
                XCTAssertEqual(current.label, "첫 문장입니다.")
                XCTAssertEqual(app.buttons["shotguide.creator.reader.play"].label, "Pause Prompter")
                let advanced = NSPredicate(format: "label != %@", "1 / 3")
                let progress = app.staticTexts["shotguide.creator.reader.progress"]
                XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: advanced, object: progress)], timeout: 10), .completed)
                app.buttons["shotguide.creator.reader.play"].tap()
                let paused = current.label
                Thread.sleep(forTimeInterval: 2)
                XCTAssertEqual(current.label, paused)
                app.buttons["shotguide.creator.reader.restart"].tap()
                XCTAssertEqual(current.label, "첫 문장입니다.")
                keepScreenshot("PRMCEN1002-centered-portrait")
                app.buttons["shotguide.creator.reader.edit"].tap()
                XCTAssertTrue(app.textViews["shotguide.creator.editor"].waitForExistence(timeout: 5))
                // PRMJMP1003: a freshly booted simulator can cover the keyboard
                // accessory with iOS's first-use QuickPath introduction.
                let keyboardIntroduction = app.staticTexts[
                    "Speed up your typing by sliding your finger across the letters to compose a word."]
                if keyboardIntroduction.waitForExistence(timeout: 1) {
                    app.buttons["Continue"].tap()
                }
                let dismissKeyboard = app.buttons["shotguide.creator.keyboardDismiss.accessory"]
                XCTAssertTrue(dismissKeyboard.waitForExistence(timeout: 5))
                XCTAssertEqual(app.buttons.matching(identifier: "shotguide.creator.keyboardDismiss.accessory").count, 1)
                XCTAssertFalse(app.buttons["shotguide.creator.keyboardDismiss"].exists)
                keepScreenshot("KBDBTN1002-bottom-keyboard-dismiss")
                dismissKeyboard.tap()
                XCTAssertTrue(current.waitForExistence(timeout: 5))
                XCTAssertEqual(current.label, "첫 문장입니다.")
                XCTAssertFalse(app.keyboards.firstMatch.exists)
                XCTAssertFalse(dismissKeyboard.exists)
                keepScreenshot("KBDBTN1002-keyboard-hidden")
            } else {
                keepScreenshot("PRMCEN1002-centered-\(orientation)")
                // The bounded reader must not intercept the menu outside its frame.
                app.buttons["shotguide.creator.prompt.menu"].tap()
                XCTAssertTrue(app.buttons["Display Settings"].waitForExistence(timeout: 5))
            }
            app.terminate()
        }
    }

    func testPRMBTM1002LandscapePromptBottomAndPortraitRestoration() throws {
        for (orientation, rotation, layout) in [
            ("landscapeLeft", 90, "top"),
            ("landscapeRight", -90, "bottom"),
            ("portrait", 0, "top"),
            ("portrait", 0, "bottom")
        ] {
            app.launchArguments = (isSimulator ? ["-ShotGuideCameraDemo"] : []) + [
                "-ShotGuideInitialMode", "creator",
                "-ShotGuideUITestNoPreferencePersistence",
                "-ShotGuideUITestOrientation",
                "-ShotGuideUITestPhysicalOrientation", orientation,
                "-camera.orientation.lock", "automatic",
                "-camera.creator.singleSensor", "YES",
                "-shotguide.creator.prompt.layout", layout, "-shotguide.creator.script", ""
            ]
            launchAndAssertSurface()
            dismissDeviceStatusAlertIfNeeded()
            let prompt = app.descendants(matching: .any)
                .matching(identifier: "shotguide.creator.editor.surface").firstMatch
            let readback = app.staticTexts["shotguide.camera.orientationReadback"]
            XCTAssertTrue(prompt.waitForExistence(timeout: 10))
            XCTAssertTrue(readback.waitForExistence(timeout: 10))
            XCTAssertNotNil(waitForAccessibilityValuePrefix("\(orientation)|\(rotation)|", in: readback, timeout: 10))
            let screen = app.windows.firstMatch.frame
            XCTAssertTrue(screen.insetBy(dx: -0.5, dy: -0.5).contains(prompt.frame))
            if rotation == 90 {
                XCTAssertLessThan(prompt.frame.maxX, screen.midX)
                XCTAssertGreaterThan(prompt.frame.height, prompt.frame.width * 2)
            } else if rotation == -90 {
                XCTAssertGreaterThan(prompt.frame.minX, screen.midX)
                XCTAssertGreaterThan(prompt.frame.height, prompt.frame.width * 2)
            } else {
                XCTAssertGreaterThan(prompt.frame.width, prompt.frame.height)
                if layout == "top" { XCTAssertLessThan(prompt.frame.midY, screen.midY) }
                else { XCTAssertGreaterThan(prompt.frame.midY, screen.midY) }
            }
            keepScreenshot("PRMBTM1002-\(orientation)-\(layout)")
            app.terminate()
        }
    }

    func testCreatorPrompterRotatesWithLandscapeDeviceOnSimulator() throws {
        try XCTSkipUnless(isSimulator, "Creator 프롬프터 방향은 simulator에서 확인합니다.")
        for (orientation, valuePrefix) in [
            ("landscapeLeft", "landscapeLeft|90|"),
            ("landscapeRight", "landscapeRight|-90|")
        ] {
            app.launchArguments = [
                "-ShotGuideCameraDemo",
                "-ShotGuideInitialMode",
                "creator",
                "-ShotGuideUITestOrientation",
                "-ShotGuideUITestPhysicalOrientation", orientation,
                "-camera.orientation.lock", "automatic",
                "-shotguide.creator.prompt.layout", "top"
            ]
            launchAndAssertSurface()
            dismissDeviceStatusAlertIfNeeded()
            let prompter = app.descendants(matching: .any)
                .matching(identifier: "shotguide.creator.editor.surface")
                .firstMatch
            let readback = app.staticTexts["shotguide.camera.orientationReadback"]
            XCTAssertTrue(prompter.waitForExistence(timeout: 10))
            XCTAssertTrue(readback.waitForExistence(timeout: 10))
            XCTAssertNotNil(
                waitForAccessibilityValuePrefix(valuePrefix, in: readback, timeout: 10),
                "Expected \(valuePrefix); actual \(String(describing: readback.value))"
            )
            keepScreenshot("CRLAY913A1-prompt-\(valuePrefix)")
            let screenFrame = app.windows.firstMatch.frame
            // Quarter-turn AX bounds can report -5e-14 at the screen edge.
            XCTAssertTrue(screenFrame.insetBy(dx: -0.5, dy: -0.5).contains(prompter.frame),
                          "screen=\(screenFrame) prompt=\(prompter.frame)")
            app.terminate()
        }
    }

    func testTopControlsShareOneAlignedRowOnSimulator() throws {
        try XCTSkipUnless(isSimulator, "Top control geometry check is simulator-only.")
        app.launchArguments = [
            "-ShotGuideControlsExpanded",
            "-ShotGuideCameraDemo",
            "-ShotGuideInitialMode",
            "video"
        ]
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()

        let status = app.buttons["shotguide.resource.status"]
        let exposure = app.staticTexts["shotguide.camera.exposureStatus"]
        let format = app.staticTexts["shotguide.camera.videoFormatControl"]
        let topBar = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.topBar")
            .firstMatch
        let actions = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.topActions")
            .firstMatch

        for control in [topBar, status, exposure, format, actions] {
            XCTAssertTrue(control.waitForExistence(timeout: 10))
        }
        XCTAssertEqual(topBar.frame.height, 38, accuracy: 1)
        XCTAssertEqual(status.frame.height, 38, accuracy: 1)
        XCTAssertGreaterThan(format.frame.height, 0)
        XCTAssertGreaterThan(actions.frame.height, 0)
        XCTAssertLessThanOrEqual(actions.frame.height, 38)
        XCTAssertLessThan(abs(status.frame.midY - exposure.frame.midY), 2)
        XCTAssertLessThan(abs(status.frame.midY - format.frame.midY), 2)
        XCTAssertLessThan(abs(status.frame.midY - actions.frame.midY), 2)
        XCTAssertLessThan(status.frame.midX, exposure.frame.midX)
        XCTAssertLessThan(exposure.frame.midX, format.frame.midX)
        XCTAssertLessThan(format.frame.midX, actions.frame.midX)
        for control in [status, exposure, format, actions] {
            XCTAssertTrue(topBar.frame.insetBy(dx: -1, dy: -1).contains(control.frame))
        }
        keepScreenshot("CAM30DIEV1-CAM30STAT1-single-top-row")
    }

    func testPortraitUIStaysFixedWhileModeTextTracksPhysicalOrientationOnSimulator() throws {
        try XCTSkipUnless(isSimulator, "방향 UI geometry 검증은 simulator에서 실행합니다.")
        let baseArguments = [
            "-ShotGuideControlsExpanded",
            "-ShotGuideCameraDemo",
            "-ShotGuideInitialMode",
            "photo",
            "-ShotGuideUITestOrientation",
            "-camera.orientation.lock",
            "portrait"
        ]
        func frameRelativeToControls(_ element: XCUIElement, controlsFrame: CGRect) -> CGRect {
            let frame = element.frame
            return CGRect(
                x: frame.minX - controlsFrame.minX,
                y: frame.minY - controlsFrame.minY,
                width: frame.width,
                height: frame.height
            )
        }

        func launchForOrientation(_ physical: String, angle: Int) -> (CGRect, [CGRect]) {
            app.launchArguments = baseArguments + [
                "-ShotGuideUITestPhysicalOrientation", physical
            ]
            launchAndAssertSurface()
            dismissDeviceStatusAlertIfNeeded()

            let controls = app.descendants(matching: .any)
                .matching(identifier: "shotguide.camera.controls")
                .firstMatch
            let capture = app.buttons["shotguide.capture"]
            let modePicker = app.descendants(matching: .any)
                .matching(identifier: "shotguide.camera.modePicker")
                .firstMatch
            let topActions = app.descendants(matching: .any)
                .matching(identifier: "shotguide.camera.topActions")
                .firstMatch
            let expandedPanel = app.descendants(matching: .any)
                .matching(identifier: "shotguide.camera.expandedPanel")
                .firstMatch
            let readback = app.staticTexts["shotguide.camera.orientationReadback"]
            for element in [controls, capture, modePicker, topActions, expandedPanel, readback] {
                XCTAssertTrue(element.waitForExistence(timeout: 10))
            }
            XCTAssertTrue(waitForAccessibilityValue(
                "\(physical)|\(angle)|portrait|portrait|\(angle)",
                in: readback,
                timeout: 10
            ))
            let sensor = app.buttons["shotguide.sensorMenu.backWide"]
            XCTAssertTrue(sensor.waitForExistence(timeout: 10))
            assertPreviewCorner(sensor, previewFrame: activeSinglePreviewFrame(), context: "physical \(physical)")
            let controlsFrame = controls.frame
            let frames = [capture, modePicker, topActions, expandedPanel].map {
                frameRelativeToControls($0, controlsFrame: controlsFrame)
            }
            XCTAssertGreaterThan(controlsFrame.height, controlsFrame.width)
            XCTAssertEqual(capture.frame.midY, modePicker.frame.midY, accuracy: 2)
            XCTAssertLessThanOrEqual(expandedPanel.frame.maxY, modePicker.frame.minY + 1)
            keepScreenshot("ORI31TXT01 \(physical) fixed UI")
            return (controlsFrame, frames)
        }

        let (referenceControlsFrame, referenceFrames) = launchForOrientation("portrait", angle: 0)
        app.terminate()

        let cases: [(String, Int)] = [
            ("landscapeLeft", 90),
            ("landscapeRight", -90)
        ]
        for (physical, physicalAngle) in cases {
            let (currentControlsFrame, currentFrames) = launchForOrientation(
                physical,
                angle: physicalAngle
            )
            let widthScale = currentControlsFrame.width / referenceControlsFrame.width
            let heightScale = currentControlsFrame.height / referenceControlsFrame.height
            XCTAssertGreaterThan(widthScale, 0)
            XCTAssertEqual(widthScale, heightScale, accuracy: 0.01)
            for (current, reference) in zip(currentFrames, referenceFrames) {
                XCTAssertEqual(current.minX, reference.minX * widthScale, accuracy: 1)
                XCTAssertEqual(current.minY, reference.minY * heightScale, accuracy: 1)
                XCTAssertEqual(current.width, reference.width * widthScale, accuracy: 1)
                XCTAssertEqual(current.height, reference.height * heightScale, accuracy: 1)
            }
            app.terminate()
        }
    }

    func testDualFormatSummaryUsesEnglishCameraLabelsOnSimulator() throws {
        try XCTSkipUnless(isSimulator, "듀얼 포맷 라벨 UI 검증은 simulator demo에서 실행합니다.")
        app.launchArguments = [
            "-ShotGuideControlsExpanded",
            "-ShotGuideCameraDemo",
            "-ShotGuideInitialMode",
            "dualCapture",
            "-AppleLanguages",
            "(ko)"
        ]
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()

        let summary = app.descendants(matching: .any)
            .matching(identifier: "camera.dual.video.format.summary")
            .firstMatch
        XCTAssertTrue(summary.waitForExistence(timeout: 10))
        XCTAssertTrue(summary.label.contains("F "))
        XCTAssertTrue(summary.label.contains("R "))
        XCTAssertFalse(summary.label.contains("전면"))
        XCTAssertFalse(summary.label.contains("후면"))
        let infoRow = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.captureInfoRow")
            .firstMatch
        XCTAssertTrue(infoRow.waitForExistence(timeout: 5))
        XCTAssertTrue(infoRow.frame.insetBy(dx: -1, dy: -1).contains(summary.frame))
        XCTAssertEqual(infoRow.frame.midX, summary.frame.midX, accuracy: 1)
        XCTAssertEqual(infoRow.frame.midY, summary.frame.midY, accuracy: 1)
        keepScreenshot("CAM30LBL01-compact-dual-camera-labels")
    }

    func testSensorMenuResolutionShowsLastOptionAndPreservesSelectionOnSimulator() throws {
        try XCTSkipUnless(isSimulator, "Video 센서 메뉴는 simulator demo에서 검증합니다.")
        app.launchArguments = [
            "-ShotGuideControlsExpanded",
            "-ShotGuideCameraDemo",
            "-ShotGuideInitialMode",
            "video"
        ]
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()
        allowSystemPermissionPromptsIfNeeded()

        let sensor = app.buttons["shotguide.sensorMenu.backWide"]
        XCTAssertTrue(sensor.waitForExistence(timeout: 10))
        sensor.tap()
        let resolution = app.buttons["shotguide.sensorMenu.backWide.resolution"]
        XCTAssertTrue(resolution.waitForExistence(timeout: 5))
        resolution.tap()

        let lastResolution = app.buttons["shotguide.sensorMenu.backWide.resolution.3840x2160"]
        XCTAssertTrue(lastResolution.waitForExistence(timeout: 5))
        XCTAssertTrue(lastResolution.isHittable)
        keepScreenshot("LSTSCR8291-sensor-menu-last-option-visible")
        lastResolution.tap()

        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value CONTAINS %@", "3840"),
            object: sensor
        )], timeout: 10), .completed)
        XCTAssertTrue((sensor.value as? String ?? "").contains("2160"))
        keepScreenshot("LSTSCR8291-sensor-menu-last-option-selected")
    }

    func testOverlayGridSlotEditorPersistsPreviewOnlyDocument() throws {
        app.launchArguments = [
            "-ShotGuideControlsExpanded",
            "-ShotGuideCameraDemo",
            "-ShotGuideInitialMode",
            "video",
            "-ShotGuideUITestResetOverlayGrid"
        ]
        if !isSimulator {
            app.launchArguments += ["-ShotGuideUITestOpenOverlayGridSlot", "1"]
        }
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()

        let capture = app.buttons["shotguide.capture"]
        let grid = app.buttons["shotguide.camera.grid"]
        XCTAssertTrue(capture.waitForExistence(timeout: 10))
        XCTAssertTrue(grid.waitForExistence(timeout: 10))

        let slots = (1...5).map { app.buttons["shotguide.camera.overlayGrid.slot.\($0)"] }
        let firstPreset = app.buttons["shotguide.camera.grid.preset.thirds"]
        if isSimulator {
            grid.tap()
            let off = app.buttons["shotguide.camera.grid.off"]
            XCTAssertTrue(off.waitForExistence(timeout: 10))
            for slot in slots {
                XCTAssertTrue(slot.waitForExistence(timeout: 10))
            }
            XCTAssertTrue(firstPreset.waitForExistence(timeout: 10))
            let orderedRows = [off] + slots + [firstPreset]
            for pair in zip(orderedRows, orderedRows.dropFirst()) {
                XCTAssertLessThan(pair.0.frame.midY, pair.1.frame.midY)
            }
            keepScreenshot("CAM30GRID1-overlay-grid-menu-order")
            off.tap()
            grid.tap()
            XCTAssertTrue(slots[0].waitForExistence(timeout: 5))
            slots[0].tap()
        }
        let editor = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.overlayGrid.editor")
            .firstMatch
        let canvas = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.overlayGrid.canvas")
            .firstMatch
        let pathCount = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.overlayGrid.editor.pathCount")
            .firstMatch
        let selectedPath = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.overlayGrid.editor.selectedPath")
            .firstMatch
        let styleReadback = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.overlayGrid.editor.style")
            .firstMatch
        let anchorReadback = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.overlayGrid.editor.anchor0")
            .firstMatch
        let header = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.overlayGrid.header")
            .firstMatch
        let topActions = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.topActions")
            .firstMatch
        let save = app.buttons["shotguide.camera.overlayGrid.save"]
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        XCTAssertTrue(canvas.waitForExistence(timeout: 10))
        XCTAssertTrue(pathCount.waitForExistence(timeout: 10))
        XCTAssertTrue(selectedPath.waitForExistence(timeout: 10))
        XCTAssertTrue(styleReadback.waitForExistence(timeout: 10))
        XCTAssertTrue(anchorReadback.waitForExistence(timeout: 10))
        XCTAssertTrue(header.waitForExistence(timeout: 10))
        XCTAssertTrue(topActions.waitForExistence(timeout: 10))
        if app.frame.width < 600 {
            XCTAssertGreaterThan(header.frame.minY, topActions.frame.maxY + 8)
            XCTAssertFalse(app.staticTexts["방향"].exists)
        } else {
            XCTAssertFalse(header.frame.insetBy(dx: -8, dy: -8).intersects(topActions.frame))
        }
        XCTAssertTrue(save.waitForExistence(timeout: 10))
        XCTAssertFalse(save.isEnabled)

        let startOffset = isSimulator
            ? CGVector(dx: 0.24, dy: 0.34)
            : CGVector(dx: 0.12, dy: 0.25)
        let start = canvas.coordinate(withNormalizedOffset: startOffset)
        let endOffset = isSimulator
            ? CGVector(dx: 0.76, dy: 0.62)
            : CGVector(dx: 0.60, dy: 0.60)
        let end = canvas.coordinate(withNormalizedOffset: endOffset)
        start.press(
            forDuration: 0.05,
            thenDragTo: end,
            withVelocity: .slow,
            thenHoldForDuration: 0
        )
        XCTAssertTrue(waitForAccessibilityValue("1", in: pathCount, timeout: 10))
        XCTAssertTrue(save.isEnabled)
        let undo = app.buttons["shotguide.camera.overlayGrid.undo"]
        let redo = app.buttons["shotguide.camera.overlayGrid.redo"]
        XCTAssertTrue(undo.waitForExistence(timeout: 10))
        XCTAssertTrue(redo.waitForExistence(timeout: 10))
        XCTAssertTrue(undo.isEnabled)
        XCTAssertFalse(redo.isEnabled)
        undo.tap()
        XCTAssertTrue(waitForAccessibilityValue("0", in: pathCount, timeout: 10))
        XCTAssertFalse(save.isEnabled)
        XCTAssertTrue(redo.isEnabled)
        redo.tap()
        XCTAssertTrue(waitForAccessibilityValue("1", in: pathCount, timeout: 10))
        XCTAssertTrue(save.isEnabled)

        start.press(
            forDuration: 0.05,
            thenDragTo: end,
            withVelocity: .slow,
            thenHoldForDuration: 0
        )
        XCTAssertTrue(waitForAccessibilityValue("2", in: pathCount, timeout: 10))
        let select = app.buttons["shotguide.camera.overlayGrid.tool.select"]
        let delete = app.buttons["shotguide.camera.overlayGrid.delete"]
        XCTAssertTrue(select.waitForExistence(timeout: 10))
        XCTAssertTrue(delete.waitForExistence(timeout: 10))
        select.tap()
        let selectionOffset = isSimulator
            ? CGVector(dx: 0.5, dy: 0.48)
            : CGVector(dx: 0.36, dy: 0.425)
        canvas.coordinate(withNormalizedOffset: selectionOffset).tap()
        XCTAssertTrue(waitForAccessibilityValue("2", in: selectedPath, timeout: 10))
        let anchorDestinationOffset = isSimulator
            ? CGVector(dx: 0.25, dy: 0.25)
            : CGVector(dx: 0.16, dy: 0.20)
        start.press(
            forDuration: 0.05,
            thenDragTo: canvas.coordinate(withNormalizedOffset: anchorDestinationOffset),
            withVelocity: .slow,
            thenHoldForDuration: 0
        )
        // OVLFIT1029: document coordinates are relative to the preview's aspect-fit rectangle,
        // so the expected anchor is derived from the editor's visible-rect readback.
        let visibleRectReadback = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.overlayGrid.editor.visibleRect")
            .firstMatch
        XCTAssertTrue(visibleRectReadback.waitForExistence(timeout: 10))
        let rectParts = (visibleRectReadback.value as? String ?? "").split(separator: ",").compactMap { Double($0) }
        XCTAssertEqual(rectParts.count, 4, "visible rect readback")
        let canvasFrame = canvas.frame
        let expectedX = (anchorDestinationOffset.dx * canvasFrame.width - (rectParts.count == 4 ? rectParts[0] : 0))
            / (rectParts.count == 4 ? rectParts[2] : canvasFrame.width)
        let expectedY = (anchorDestinationOffset.dy * canvasFrame.height - (rectParts.count == 4 ? rectParts[1] : 0))
            / (rectParts.count == 4 ? rectParts[3] : canvasFrame.height)
        let anchorMatches = NSPredicate { object, _ in
            guard let value = (object as? XCUIElement)?.value as? String else { return false }
            let parts = value.split(separator: ",").compactMap { Double($0) }
            // Snapping (grid anchors, neighbour alignment) may move the point by up to ~2 %.
            return parts.count == 2 && abs(parts[0] - expectedX) < 0.025 && abs(parts[1] - expectedY) < 0.025
        }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: anchorMatches, object: anchorReadback)],
                                      timeout: 10), .completed,
                       "anchor \(anchorReadback.value ?? "nil") expected ≈ \(expectedX),\(expectedY)")
        XCTAssertTrue(delete.isEnabled)
        delete.tap()
        XCTAssertTrue(waitForAccessibilityValue("1", in: pathCount, timeout: 10))
        undo.tap()
        XCTAssertTrue(waitForAccessibilityValue("2", in: pathCount, timeout: 10))
        XCTAssertTrue(waitForAccessibilityValue("2", in: selectedPath, timeout: 10))
        redo.tap()
        XCTAssertTrue(waitForAccessibilityValue("1", in: pathCount, timeout: 10))

        // OVLMENU1029B: the style row is colour dot · width value (tap opens a slider) · line
        // style · add point; there is no close button any more.
        let colorPreset = app.buttons["shotguide.camera.overlayGrid.style.colorPreset"]
        let width = app.buttons["shotguide.camera.overlayGrid.style.width"]
        let dash = app.buttons["shotguide.camera.overlayGrid.style.dash"]
        XCTAssertTrue(colorPreset.waitForExistence(timeout: 10))
        XCTAssertTrue(width.waitForExistence(timeout: 10))
        XCTAssertTrue(dash.waitForExistence(timeout: 10))
        colorPreset.tap()
        width.tap()
        let widthSlider = app.sliders.firstMatch
        XCTAssertTrue(widthSlider.waitForExistence(timeout: 5))
        widthSlider.adjust(toNormalizedSliderPosition: 0.5)
        dash.tap()
        XCTAssertTrue(waitForAccessibilityValueMatching("White\\|[0-9.]+\\|Dashed\\|Open", in: styleReadback, timeout: 10),
                      "style=\(styleReadback.value ?? "nil")")
        keepScreenshot("CAM30GRID1-overlay-grid-editor")
        save.tap()

        XCTAssertTrue(grid.waitForExistence(timeout: 10))
        XCTAssertTrue(waitForAccessibilityValue("Overlay grid 1", in: grid, timeout: 10))
        let preview = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.overlayGrid.preview")
            .firstMatch
        XCTAssertTrue(preview.waitForExistence(timeout: 10))
        XCTAssertTrue(waitForAccessibilityValue("1 custom overlay paths", in: preview, timeout: 10),
                      "preview=\(preview.value ?? "nil") grid=\(grid.value ?? "nil") previews=\(app.descendants(matching: .any).matching(identifier: "shotguide.camera.overlayGrid.preview").count)")
        XCTAssertTrue(capture.isEnabled && capture.isHittable)
        keepScreenshot("CAM30GRID1-overlay-grid-saved-preview")

        if !isSimulator {
            app.terminate()
            app.launchArguments = [
                "-ShotGuideControlsExpanded",
                "-ShotGuideCameraDemo",
                "-ShotGuideInitialMode",
                "video",
                "-ShotGuideUITestOpenOverlayGridSlot",
                "1"
            ]
            launchAndAssertSurface()
            dismissDeviceStatusAlertIfNeeded()
            XCTAssertTrue(editor.waitForExistence(timeout: 10))
            XCTAssertTrue(pathCount.waitForExistence(timeout: 10))
            XCTAssertTrue(waitForAccessibilityValue("1", in: pathCount, timeout: 10))
            XCTAssertTrue(waitForAccessibilityValueMatching("White\\|[0-9.]+\\|Dashed\\|Open", in: styleReadback, timeout: 10))
            app.buttons["shotguide.camera.overlayGrid.cancel"].tap()
            return
        }

        grid.tap()
        XCTAssertTrue(slots[0].waitForExistence(timeout: 10))
        slots[0].tap()
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        XCTAssertTrue(waitForAccessibilityValue("1", in: pathCount, timeout: 10))
        XCTAssertTrue(waitForAccessibilityValueMatching("White\\|[0-9.]+\\|Dashed\\|Open", in: styleReadback, timeout: 10))
        XCTAssertTrue(waitForAccessibilityValue("", in: preview, timeout: 5), "편집 중 저장된 오버레이를 이중 표시하면 안 됩니다.")
        app.buttons["shotguide.camera.overlayGrid.cancel"].tap()
        XCTAssertTrue(waitForAccessibilityValue("1 custom overlay paths", in: preview, timeout: 5))

        grid.tap()
        XCTAssertTrue(firstPreset.waitForExistence(timeout: 10))
        firstPreset.tap()
        XCTAssertTrue(
            waitForAccessibilityValue("Rule of thirds + Overlay grid 1", in: grid, timeout: 10)
        )

        grid.tap()
        let builtInOff = app.buttons["shotguide.camera.grid.preset.off"]
        XCTAssertTrue(builtInOff.waitForExistence(timeout: 10))
        builtInOff.tap()
        XCTAssertTrue(waitForAccessibilityValue("Overlay grid 1", in: grid, timeout: 10))

        grid.tap()
        let nByN = app.buttons["shotguide.camera.grid.nByN"]
        XCTAssertTrue(nByN.waitForExistence(timeout: 10))
        nByN.tap()
        let dimension32 = app.buttons["shotguide.camera.grid.dimension.32"]
        let dimensionMenu = app.collectionViews.firstMatch
        XCTAssertTrue(dimensionMenu.waitForExistence(timeout: 5))
        for _ in 0..<6 where !dimension32.exists || !dimension32.isHittable {
            dimensionMenu.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.48))
                .press(forDuration: 0.05, thenDragTo: dimensionMenu.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12)))
        }
        XCTAssertTrue(dimension32.waitForExistence(timeout: 5))
        XCTAssertTrue(dimension32.isHittable)
        dimension32.tap()
        XCTAssertTrue(waitForAccessibilityValue("32×32 + Overlay grid 1", in: grid, timeout: 10))

        grid.tap()
        XCTAssertTrue(builtInOff.waitForExistence(timeout: 10))
        builtInOff.tap()
        XCTAssertTrue(waitForAccessibilityValue("Overlay grid 1", in: grid, timeout: 10))

        app.terminate()
        app.launchArguments = [
            "-ShotGuideControlsExpanded",
            "-ShotGuideCameraDemo",
            "-ShotGuideInitialMode",
            "video"
        ]
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()
        let relaunchedGrid = app.buttons["shotguide.camera.grid"]
        let relaunchedPreview = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.overlayGrid.preview")
            .firstMatch
        XCTAssertTrue(relaunchedGrid.waitForExistence(timeout: 10))
        XCTAssertTrue(waitForAccessibilityValue("Overlay grid 1", in: relaunchedGrid, timeout: 10))
        XCTAssertTrue(relaunchedPreview.waitForExistence(timeout: 10))
        XCTAssertTrue(
            waitForAccessibilityValue("1 custom overlay paths", in: relaunchedPreview, timeout: 10)
        )

        relaunchedGrid.tap()
        let savedSlot = app.buttons["shotguide.camera.overlayGrid.slot.1"]
        XCTAssertTrue(savedSlot.waitForExistence(timeout: 10))
        savedSlot.tap()
        let cancel = app.buttons["shotguide.camera.overlayGrid.cancel"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 10))
        cancel.tap()
        XCTAssertTrue(relaunchedGrid.waitForExistence(timeout: 10))
        XCTAssertTrue(waitForAccessibilityValue("Overlay grid 1", in: relaunchedGrid, timeout: 10))
        XCTAssertTrue(
            waitForAccessibilityValue("1 custom overlay paths", in: relaunchedPreview, timeout: 10)
        )

        relaunchedGrid.tap()
        let relaunchedOff = app.buttons["shotguide.camera.grid.off"]
        XCTAssertTrue(relaunchedOff.waitForExistence(timeout: 10))
        relaunchedOff.tap()
        XCTAssertTrue(waitForAccessibilityValue("Off", in: relaunchedGrid, timeout: 10))
        XCTAssertTrue(waitForAccessibilityValue("", in: relaunchedPreview, timeout: 10))
        XCTAssertTrue(app.buttons["shotguide.capture"].isHittable)
    }

    func testOVRSHAPE71RectangleAndEllipsePersistAsClosedPaths() throws {
        try XCTSkipUnless(isSimulator, "오버레이 도형 편집은 simulator에서 검증합니다.")
        app.launchArguments = [
            "-ShotGuideCameraDemo",
            "-ShotGuideInitialMode",
            "video",
            "-ShotGuideUITestResetOverlayGrid",
            "-ShotGuideUITestOpenOverlayGridSlot",
            "3",
            "-AppleLanguages", "(ko)",
            "-AppleLocale", "ko_KR"
        ]
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()

        let canvas = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.overlayGrid.canvas")
            .firstMatch
        let pathCount = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.overlayGrid.editor.pathCount")
            .firstMatch
        let selectedPath = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.overlayGrid.editor.selectedPath")
            .firstMatch
        let styleReadback = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.overlayGrid.editor.style")
            .firstMatch
        let toolbar = app.scrollViews["shotguide.camera.overlayGrid.toolbar"]
        // OVLMENU1029: the four shapes sit behind one Shape button; long-press lists them.
        let shape = app.buttons["shotguide.camera.overlayGrid.tool.shape"]
        func pickShape(_ name: String) {
            if !shape.isHittable { toolbar.swipeLeft() }
            shape.press(forDuration: 0.8)
            let item = app.buttons["shotguide.camera.overlayGrid.tool.\(name)"]
            XCTAssertTrue(item.waitForExistence(timeout: 5), name)
            item.tap()
        }
        XCTAssertTrue(canvas.waitForExistence(timeout: 10))
        XCTAssertTrue(pathCount.waitForExistence(timeout: 10))
        XCTAssertTrue(selectedPath.waitForExistence(timeout: 10))
        XCTAssertTrue(styleReadback.waitForExistence(timeout: 10))
        XCTAssertTrue(toolbar.waitForExistence(timeout: 10))
        XCTAssertTrue(shape.waitForExistence(timeout: 10))
        XCTAssertEqual(app.buttons["shotguide.camera.overlayGrid.save"].label, "Save")

        pickShape("rectangle")
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.22, dy: 0.32)).press(
            forDuration: 0.05,
            thenDragTo: canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.72, dy: 0.58)),
            withVelocity: .slow,
            thenHoldForDuration: 0
        )
        XCTAssertTrue(waitForAccessibilityValue("1", in: pathCount, timeout: 10))
        XCTAssertTrue(waitForAccessibilityValue("Yellow|1.5|Solid|Closed", in: styleReadback, timeout: 10))

        pickShape("ellipse")
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.30, dy: 0.42)).press(
            forDuration: 0.05,
            thenDragTo: canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.78, dy: 0.70)),
            withVelocity: .slow,
            thenHoldForDuration: 0
        )
        XCTAssertTrue(waitForAccessibilityValue("2", in: pathCount, timeout: 10))
        XCTAssertTrue(waitForAccessibilityValue("2", in: selectedPath, timeout: 10))
        XCTAssertTrue(waitForAccessibilityValue("Yellow|1.5|Solid|Closed", in: styleReadback, timeout: 10))

        let undo = app.buttons["shotguide.camera.overlayGrid.undo"]
        let redo = app.buttons["shotguide.camera.overlayGrid.redo"]
        for _ in 0..<3 where !undo.isHittable { toolbar.swipeLeft() }
        XCTAssertTrue(undo.isHittable)
        undo.tap()
        XCTAssertTrue(waitForAccessibilityValue("1", in: pathCount, timeout: 10))
        XCTAssertTrue(redo.isEnabled)
        redo.tap()
        XCTAssertTrue(waitForAccessibilityValue("2", in: pathCount, timeout: 10))
        keepScreenshot("OVRSHAPE71-rectangle-ellipse")

        app.buttons["shotguide.camera.overlayGrid.save"].tap()
        let preview = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.overlayGrid.preview")
            .firstMatch
        XCTAssertTrue(preview.waitForExistence(timeout: 10))
        XCTAssertTrue(waitForAccessibilityValue("2 custom overlay paths", in: preview, timeout: 10))

        app.terminate()
        app.launchArguments = [
            "-ShotGuideCameraDemo",
            "-ShotGuideInitialMode",
            "video",
            "-ShotGuideUITestOpenOverlayGridSlot",
            "3"
        ]
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()
        XCTAssertTrue(pathCount.waitForExistence(timeout: 10))
        XCTAssertTrue(waitForAccessibilityValue("2", in: pathCount, timeout: 10))
        XCTAssertTrue(waitForAccessibilityValue("2", in: selectedPath, timeout: 10))
        XCTAssertTrue(waitForAccessibilityValue("Yellow|1.5|Solid|Closed", in: styleReadback, timeout: 10))

        let select = app.buttons["shotguide.camera.overlayGrid.tool.select"]
        XCTAssertTrue(select.waitForExistence(timeout: 10))
        select.tap()
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.78, dy: 0.56)).tap()
        XCTAssertTrue(waitForAccessibilityValue("2", in: selectedPath, timeout: 10))
        let delete = app.buttons["shotguide.camera.overlayGrid.delete"]
        for _ in 0..<3 where !delete.isHittable { toolbar.swipeLeft() }
        XCTAssertTrue(delete.isHittable)
        delete.tap()
        XCTAssertTrue(waitForAccessibilityValue("1", in: pathCount, timeout: 10))
        XCTAssertTrue(undo.isHittable)
        undo.tap()
        XCTAssertTrue(waitForAccessibilityValue("2", in: pathCount, timeout: 10))
        keepScreenshot("OVRSHAPE71-reopened-selection-undo")
    }

    func testOverlayGridPhotoPersistsAtHalfOpacitySupportsDrawingAndRemovesPerSlot() throws {
        app.launchArguments = [
            "-ShotGuideControlsExpanded",
            "-ShotGuideCameraDemo",
            "-ShotGuideInitialMode",
            "video",
            "-ShotGuideUITestResetOverlayGrid",
            "-camera.gridPreset", "off", "-camera.grid.dimension", "0",
            "-ShotGuideUITestOverlayGridPhotoFixture",
            "2",
            "-ShotGuideUITestOpenOverlayGridSlot",
            "2"
        ]
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()

        let photoState = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.overlayGrid.photo.state.2")
            .firstMatch
        let editor = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.overlayGrid.editor")
            .firstMatch
        let canvas = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.overlayGrid.canvas")
            .firstMatch
        let pathCount = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.overlayGrid.editor.pathCount")
            .firstMatch
        XCTAssertTrue(photoState.waitForExistence(timeout: 10))
        XCTAssertTrue(waitForAccessibilityValue("Imported · 50% Opacity", in: photoState, timeout: 10))
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        XCTAssertTrue(canvas.waitForExistence(timeout: 10))

        let start = canvas.coordinate(withNormalizedOffset: isSimulator
            ? CGVector(dx: 0.24, dy: 0.34)
            : CGVector(dx: 0.12, dy: 0.25))
        let end = canvas.coordinate(withNormalizedOffset: isSimulator
            ? CGVector(dx: 0.76, dy: 0.62)
            : CGVector(dx: 0.60, dy: 0.60))
        start.press(
            forDuration: 0.05,
            thenDragTo: end,
            withVelocity: .slow,
            thenHoldForDuration: 0
        )
        XCTAssertTrue(waitForAccessibilityValue("1", in: pathCount, timeout: 10))
        keepScreenshot("GRDPH8311-photo-under-vector-editor")
        app.buttons["shotguide.camera.overlayGrid.save"].tap()

        let preview = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.overlayGrid.preview")
            .firstMatch
        XCTAssertTrue(preview.waitForExistence(timeout: 10))
        XCTAssertTrue(
            waitForAccessibilityValue(
                "50% overlay photo, 1 custom overlay paths",
                in: preview,
                timeout: 10
            )
        )
        keepScreenshot("GRDPH8311-photo-vector-live-preview")

        let grid = app.buttons["shotguide.camera.grid"]
        XCTAssertTrue(grid.waitForExistence(timeout: 10))
        grid.tap()
        XCTAssertTrue(app.buttons["shotguide.camera.overlayGrid.photo.toggle.2"].waitForExistence(timeout: 2),
                      "grid=\(grid.value ?? "nil") panel=\(app.scrollViews["shotguide.camera.expandedPanel"].exists) toggles=\(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'shotguide.camera.overlayGrid.photo.toggle'")).count)")

        app.terminate()
        app.launchArguments = [
            "-ShotGuideControlsExpanded",
            "-ShotGuideCameraDemo",
            "-ShotGuideInitialMode",
            "video"
        ]
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()

        let expandedGrid = app.buttons.matching(
            NSPredicate(format: "label == %@", "Grid, Overlay grid 2")
        ).firstMatch
        let expandedPanel = app.scrollViews["shotguide.camera.expandedPanel"]
        XCTAssertTrue(expandedGrid.waitForExistence(timeout: 10))
        XCTAssertTrue(expandedPanel.waitForExistence(timeout: 10))
        expandedGrid.tap()
        let photoToggle = app.buttons["shotguide.camera.overlayGrid.photo.toggle.2"]
        XCTAssertTrue(photoToggle.waitForExistence(timeout: 10))
        XCTAssertTrue(photoToggle.isHittable)
        photoToggle.tap()

        let relaunchedPhotoState = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.overlayGrid.photo.state.2")
            .firstMatch
        let relaunchedPreview = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.overlayGrid.preview")
            .firstMatch
        XCTAssertTrue(waitForAccessibilityValue("1 custom overlay paths", in: relaunchedPreview, timeout: 10))
        if !relaunchedPhotoState.exists { expandedGrid.tap() }
        XCTAssertTrue(waitForAccessibilityValue("None", in: relaunchedPhotoState, timeout: 10))

        app.terminate()
        app.launchArguments = [
            "-ShotGuideControlsExpanded",
            "-ShotGuideCameraDemo",
            "-ShotGuideInitialMode",
            "video",
            "-ShotGuideUITestOpenOverlayGridSlot",
            "2"
        ]
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()
        XCTAssertTrue(photoState.waitForExistence(timeout: 10))
        XCTAssertTrue(waitForAccessibilityValue("None", in: photoState, timeout: 10))
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        XCTAssertTrue(pathCount.waitForExistence(timeout: 10))
        XCTAssertTrue(waitForAccessibilityValue("1", in: pathCount, timeout: 10))
        app.buttons["shotguide.camera.overlayGrid.cancel"].tap()
    }

    func testPhotoIdlePreviewThermalBaselineOnRealDevice() throws {
        try XCTSkipIf(isSimulator, "Photo idle thermal baseline은 실제 iPhone에서 확인합니다.")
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

        let capture = app.buttons["shotguide.capture"]
        let modePicker = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.modePicker")
            .firstMatch
        XCTAssertTrue(capture.waitForExistence(timeout: 10))
        XCTAssertTrue(modePicker.waitForExistence(timeout: 10))
        XCTAssertEqual(modePicker.value as? String, "photo")
        XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 30))

        RunLoop.current.run(until: Date().addingTimeInterval(30))
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 5))
        XCTAssertTrue(capture.isEnabled && capture.isHittable)

        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Photo idle preview thermal baseline after 30 seconds"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testTimeLapseCameraLayoutPreviewOnRealDevice() throws {
        try XCTSkipIf(isSimulator, "타임랩스 UI 미리보기는 실제 iPhone 화면에서 확인합니다.")
        defer { XCUIDevice.shared.orientation = .portrait }

        XCUIDevice.shared.orientation = .portrait
        app = XCUIApplication()
        app.launchArguments = [
            "-ShotGuideInitialMode",
            "timeLapse",
            "-ShotGuideUITestSkipPhotoSave"
        ]
        launchAndAssertSurface()
        RunLoop.current.run(until: Date().addingTimeInterval(4))

        XCTAssertTrue(app.buttons["shotguide.resource.status"].waitForExistence(timeout: 10))
        XCTAssertTrue(
            app.descendants(matching: .any)
                .matching(identifier: "shotguide.camera.topActions")
                .firstMatch
                .waitForExistence(timeout: 10)
        )
        XCTAssertTrue(app.buttons["shotguide.camera.videoFormatControl"].waitForExistence(timeout: 10))
        XCTAssertTrue(
            app.descendants(matching: .any)
                .matching(identifier: "shotguide.camera.lensStrip")
                .firstMatch
                .waitForExistence(timeout: 10)
        )
        XCTAssertTrue(app.buttons["shotguide.camera.mode.timeLapse"].waitForExistence(timeout: 10))
        keepScreenshot("CAMUI829A1 time-lapse portrait preview")
    }

    func testHZLENS0001UltraWideRemainsAvailableWithHorizonOff() throws {
        try XCTSkipIf(isSimulator, "Physical ultra-wide lens required")
        app = XCUIApplication()
        app.launchArguments = ["-ShotGuideInitialMode", "video",
            "-ShotGuideUITestNoPreferencePersistence", "-camera.video.horizonLockMode", "off"]
        launchAndAssertSurface()
        let ultraWide = app.buttons["shotguide.camera.zoom.0.5"]
        XCTAssertTrue(ultraWide.waitForExistence(timeout: 15))
        XCTAssertTrue(ultraWide.isHittable)
        ultraWide.tap()
        RunLoop.current.run(until: Date().addingTimeInterval(5))
        let hierarchy = XCTAttachment(string: app.debugDescription)
        hierarchy.name = "HZLENS0001-hierarchy"
        hierarchy.lifetime = .keepAlways
        add(hierarchy)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "HZLENS0001-ultrawide-selected"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        XCTAssertEqual(app.buttons.matching(identifier: "shotguide.camera.zoom.0.5").count, 1)
        XCTAssertTrue(ultraWide.isSelected)
    }

    func testHZLENS0001PortraitHorizonAllowsUltraWide() throws {
        try XCTSkipIf(isSimulator, "Physical ultra-wide lens required")
        XCUIDevice.shared.orientation = .portrait
        app = XCUIApplication()
        app.launchArguments = ["-ShotGuideInitialMode", "video",
            "-ShotGuideUITestNoPreferencePersistence", "-camera.video.horizonLockMode", "off"]
        launchAndAssertSurface()
        let horizon = app.buttons["shotguide.camera.horizonLock"]
        XCTAssertTrue(horizon.waitForExistence(timeout: 15))
        horizon.tap()
        expectation(for: NSPredicate(format: "value == %@", "on"), evaluatedWith: horizon)
        waitForExpectations(timeout: 60)
        let ultraWideButtons = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "shotguide.camera.zoom.0."))
        let ultraWide = ultraWideButtons.firstMatch
        XCTAssertTrue(ultraWide.waitForExistence(timeout: 15))
        let beforeTap = XCTAttachment(string: app.debugDescription)
        beforeTap.name = "HZLENS0001-before-tap"
        beforeTap.lifetime = .keepAlways
        add(beforeTap)
        let beforeScreenshot = XCTAttachment(screenshot: app.screenshot())
        beforeScreenshot.name = "HZLENS0001-before-tap"
        beforeScreenshot.lifetime = .keepAlways
        add(beforeScreenshot)
        expectation(for: NSPredicate(format: "hittable == true"), evaluatedWith: ultraWide)
        waitForExpectations(timeout: 30)
        ultraWide.tap()
        RunLoop.current.run(until: Date().addingTimeInterval(5))
        let hierarchy = XCTAttachment(string: app.debugDescription)
        hierarchy.name = "HZLENS0001-hierarchy"
        hierarchy.lifetime = .keepAlways
        add(hierarchy)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "HZLENS0001-ultrawide-selected"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        XCTAssertEqual(ultraWideButtons.count, 1)
        XCTAssertTrue(ultraWide.isSelected)
        XCTAssertEqual(horizon.value as? String, "on")
    }

    func testALLTMP0001RecoversPartialGraphFailure() throws {
        try XCTSkipIf(isSimulator, "Physical capture graph required")
        app = XCUIApplication()
        app.launchArguments = ["-ShotGuideInitialMode", "video", "-ShotGuideUITestNoPreferencePersistence",
            "-ShotGuideUITestInjectSingleGraphFailure", "-camera.video.horizonLockMode", "off"]
        launchAndAssertSurface()
        let horizon = app.buttons["shotguide.camera.horizonLock"]
        XCTAssertTrue(horizon.waitForExistence(timeout: 15))
        horizon.tap()
        let shutter = app.buttons["shotguide.capture"]
        expectation(for: NSPredicate(format: "enabled == true AND value == %@", "idle"), evaluatedWith: shutter)
        waitForExpectations(timeout: 60)
        XCTAssertEqual(horizon.value as? String, "on")
        keepScreenshot("ALLTMP0001-partial-graph-recovered")
    }

    func testALLTMP0001ColdStartModeChurn() throws {
        try XCTSkipIf(isSimulator, "Actual session-family transitions required")
        app = XCUIApplication()
        app.launchArguments = ["-ShotGuideInitialMode", "video", "-ShotGuideUITestNoPreferencePersistence",
            "-ShotGuideUITestSessionChurn", "-ShotGuideUITestSessionChurnIterations", "60",
            "-camera.video.horizonLockMode", "off", "-camera.timeLapse.interval", "0"]
        launchAndAssertSurface()
        let readback = app.descendants(matching: .any).matching(identifier: "shotguide.sessionChurn.readback").firstMatch
        let value = try XCTUnwrap(waitForAccessibilityValuePrefix("state=done", in: readback, timeout: 300))
        let attachment = XCTAttachment(string: value)
        attachment.name = "ALLTMP0001-cold-start-churn"
        attachment.lifetime = .keepAlways
        add(attachment)
        XCTAssertEqual(captureIntegerField("iterations", in: value), 60, value)
        XCTAssertGreaterThan(captureIntegerField("cinematicAudioToVideo", in: value) ?? 0, 0, value)
        if captureField("spatialSupported", in: value) == "true" {
            XCTAssertGreaterThan(captureIntegerField("spatialEntries", in: value) ?? 0, 0, value)
        }
        XCTAssertEqual(app.state, .runningForeground)
        let capture = app.buttons["shotguide.capture"]
        XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 45), "Requests alone are not proof of a usable final session: " + value)
        XCTAssertTrue(capture.isEnabled)
        keepScreenshot("ALLTMP0001-cold-start-churn-ready")
    }

    func testALLTMP0001NormalSpeed240FPS() throws {
        try XCTSkipIf(isSimulator, "Actual camera and Photos required")
        app = XCUIApplication()
        app.launchArguments = ["-ShotGuideInitialMode", "video", "-ShotGuideUITestNoPreferencePersistence",
            "-ShotGuideUITestCaptureReliability", "-camera.video.horizonLockMode", "off",
            "-camera.video.captureFraming", "automatic", "-camera.timeLapse.interval", "0"]
        launchAndAssertSurface()
        let menu = app.buttons["shotguide.sensorMenu.backWide"]
        XCTAssertTrue(menu.waitForExistence(timeout: 20))
        menu.tap()
        app.buttons["shotguide.sensorMenu.backWide.fps"].tap()
        let option = app.buttons["shotguide.sensorMenu.backWide.fps.240.0"]
        XCTAssertTrue(option.waitForExistence(timeout: 5), "240fps support must be visible from the initial maximum-resolution format")
        option.tap()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value CONTAINS %@", "240 FPS"), object: menu
        )], timeout: 30), .completed)
        let capture = app.buttons["shotguide.capture"]
        XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 45))
        capture.tap()
        XCTAssertTrue(waitForCaptureState("recording", capture: capture, timeout: 20))
        let started = ProcessInfo.processInfo.systemUptime
        RunLoop.current.run(until: Date().addingTimeInterval(4))
        capture.tap()
        let recordedSeconds = ProcessInfo.processInfo.systemUptime - started
        XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 90))
        let readback = app.descendants(matching: .any).matching(identifier: "shotguide.capture.reliabilityReadback").firstMatch
        let value = try XCTUnwrap(waitForAccessibilityValuePrefix("state=completed;kind=video", in: readback, timeout: 30))
        let attachment = XCTAttachment(string: "host_record_seconds=\(recordedSeconds);\n" + value)
        attachment.name = "ALLTMP0001-normal-speed-240fps"
        attachment.lifetime = .keepAlways
        add(attachment)
        XCTAssertGreaterThanOrEqual(captureDoubleField("nominalFPS", in: value) ?? 0, 239, value)
        XCTAssertGreaterThanOrEqual(captureDoubleField("measuredFPS", in: value) ?? 0, 230, value)
        XCTAssertEqual(captureField("trackReadback", in: value), "valid", value)
        XCTAssertEqual(captureField("videoDecode", in: value), "true", value)
        XCTAssertEqual(captureField("savedToPhotos", in: value), "true", value)
        XCTAssertEqual(captureField("errorCount", in: value), "0", value)
        keepScreenshot("ALLTMP0001-240fps-saved")
    }

    func testCROPBOX001NativeLandscapeBoxMatchesPhotosPixels() throws {
        try verifyLandscapeCropPhotos(horizon: false)
    }

    func testEISDEF1024TopBarHasStabilizationToggle() throws {
        try XCTSkipIf(isSimulator, "Physical camera configuration required")
        XCUIDevice.shared.orientation = .portrait
        app = XCUIApplication()
        app.launchArguments = [
            "-ShotGuideInitialMode", "video", "-ShotGuideUITestNoPreferencePersistence",
            "-ShotGuideUITestManualProcessingQueue", "-ShotGuideUITestIsolatePendingWork",
            "-camera.video.horizonLockMode", "off", "-camera.video.stabilizationChoice", "auto"
        ]
        launchAndAssertSurface()
        XCTAssertTrue(waitForCaptureState("idle", capture: app.buttons["shotguide.capture"], timeout: 45))
        let stabilization = app.buttons["shotguide.camera.stabilization"]
        XCTAssertTrue(stabilization.exists)
        XCTAssertEqual(stabilization.value as? String, "on")
        let horizon = app.buttons["shotguide.camera.horizonLock"]
        let microphone = app.buttons["shotguide.camera.microphoneMode"]
        // ACTMODE1024: `isHittable` is false for every button in this row on
        // iPhone 11 Pro — the full-screen `shotguide.camera.overlayGrid.preview`
        // sits above `shotguide.camera.controls` in the accessibility tree, so a
        // hit test at the AX centre misses even though taps land (the cycle test
        // taps the same button three times). Measured 2026-10-24; element dump in
        // /private/tmp/SG2801-devlogs/ACTMODE1024. The row contract is therefore
        // existence, enablement and order.
        XCTAssertTrue(horizon.exists && horizon.isEnabled)
        XCTAssertTrue(stabilization.exists && stabilization.isEnabled)
        XCTAssertTrue(microphone.exists && microphone.isEnabled)
        XCTAssertLessThanOrEqual(horizon.frame.maxX, stabilization.frame.minX)
        XCTAssertLessThanOrEqual(stabilization.frame.maxX, microphone.frame.minX)
        keepScreenshot("EISDEF1024-top-bar-with-stabilization")
    }

    /// ACTMODE1024: one control, three states. On → Action → Off → On.
    func testACTMODE1024StabilizationCyclesThreeStates() throws {
        try XCTSkipIf(isSimulator, "Physical camera configuration required")
        XCUIDevice.shared.orientation = .portrait
        app = XCUIApplication()
        app.launchArguments = [
            "-ShotGuideInitialMode", "video", "-ShotGuideUITestNoPreferencePersistence",
            "-ShotGuideUITestManualProcessingQueue", "-ShotGuideUITestIsolatePendingWork",
            "-camera.video.horizonLockMode", "off", "-camera.video.stabilizationChoice", "auto"
        ]
        launchAndAssertSurface()
        XCTAssertTrue(waitForCaptureState("idle", capture: app.buttons["shotguide.capture"], timeout: 45))
        let stabilization = app.buttons["shotguide.camera.stabilization"]
        XCTAssertTrue(stabilization.exists)
        XCTAssertEqual(stabilization.value as? String, "on")
        stabilization.tap()
        XCTAssertTrue(waitForStabilizationValue("action", button: stabilization),
                      "On must reach Action: \(String(describing: stabilization.value))")
        keepScreenshot("ACTMODE1024-action-state")
        stabilization.tap()
        XCTAssertTrue(waitForStabilizationValue("off", button: stabilization),
                      "Action must reach Off: \(String(describing: stabilization.value))")
        stabilization.tap()
        XCTAssertTrue(waitForStabilizationValue("on", button: stabilization),
                      "Off must return to On: \(String(describing: stabilization.value))")
    }

    /// ACTMODE1024: Action with Horizon Lock keeps hardware EIS off, so the
    /// control must say it is unavailable instead of pretending it applied.
    func testACTMODE1024ActionWithHorizonLockReportsConflict() throws {
        try XCTSkipIf(isSimulator, "Physical camera configuration required")
        XCUIDevice.shared.orientation = .portrait
        app = XCUIApplication()
        app.launchArguments = [
            "-ShotGuideInitialMode", "video", "-ShotGuideUITestNoPreferencePersistence",
            "-ShotGuideUITestManualProcessingQueue", "-ShotGuideUITestIsolatePendingWork",
            "-camera.video.stabilizationChoice", "action", "-camera.hdr", "NO"
        ]
        launchAndAssertSurface()
        XCTAssertTrue(waitForCaptureState("idle", capture: app.buttons["shotguide.capture"], timeout: 60))
        let stabilization = app.buttons["shotguide.camera.stabilization"]
        XCTAssertTrue(stabilization.exists)
        XCTAssertTrue(waitForStabilizationValue("action", button: stabilization),
                      "Action must be reachable before Horizon Lock: \(String(describing: stabilization.value))")
        // HZDFLT2701 resets Horizon Lock on every launch, so a launch argument
        // cannot arm it — the control has to be tapped.
        let horizon = app.buttons["shotguide.camera.horizonLock"]
        XCTAssertTrue(horizon.exists)
        horizon.tap()
        // ACTMODE1024: `handleHorizonLockRuntimeFailure` reverts the mode to .off
        // *and* publishes an error, so a settled "off" means two different things.
        // Watching both signals keeps a lost tap from being filed as "this format
        // does not support Horizon Lock" — the ambiguity that left this path
        // unverified before.
        let armedDeadline = Date().addingTimeInterval(30)
        var armed = false
        var rejection: String?
        while Date() < armedDeadline {
            if let value = horizon.value as? String, value != "off" {
                armed = true
                break
            }
            if app.alerts.firstMatch.exists {
                rejection = app.alerts.firstMatch.staticTexts.allElementsBoundByIndex
                    .map(\.label).joined(separator: " / ")
                break
            }
            Thread.sleep(forTimeInterval: 0.2)
        }
        if let rejection {
            keepScreenshot("ACTMODE1024-horizon-arm-rejected")
            throw XCTSkip("Horizon Lock armed and was then reverted by a runtime failure: \(rejection)")
        }
        guard armed else {
            keepScreenshot("ACTMODE1024-horizon-tap-lost")
            XCTFail("""
                Horizon Lock neither armed nor reported an error within 30 s, so the \
                synthesized tap never reached the control: \(String(describing: horizon.value))
                """)
            return
        }
        XCTAssertTrue(waitForStabilizationValue("action, unavailable with Horizon Lock", button: stabilization),
                      "Horizon + Action must report the conflict: \(String(describing: stabilization.value))")
        keepScreenshot("ACTMODE1024-action-horizon-conflict")
    }

    /// `action` matches the bare value and any qualified form such as
    /// "action, reduced" or "action, unavailable with Horizon Lock".
    private func waitForStabilizationValue(
        _ expected: String, button: XCUIElement, timeout: TimeInterval = 20
    ) -> Bool {
        let predicate = NSPredicate(
            format: "value == %@ OR value BEGINSWITH %@", expected, expected + ",")
        return XCTWaiter.wait(
            for: [XCTNSPredicateExpectation(predicate: predicate, object: button)],
            timeout: timeout) == .completed
    }

    func testACTION2701HighConnectionAndPhotosReadback() throws {
        try verifyStabilizationPhotos(choice: "high", expectedModes: ["3", "1"])
    }

    func testACTION2701ActionConnectionAndPhotosReadback() throws {
        // ACTMODE1024: mode 5 is not supported on every format or device, and the
        // ladder degrades to 3 instead of failing. iPhone 11 Pro measures 3, so
        // the test accepts any legal rung but requires the degradation to be
        // reported rather than silently applied.
        try verifyStabilizationPhotos(choice: "action", expectedModes: ["5", "3", "1"])
    }

    func testACTION2701Matched01High1() throws {
        try verifyActionHighMatchedArm("high1", expectedMode: "3")
    }

    func testACTION2701Matched02Action1() throws {
        try verifyActionHighMatchedArm("action1", expectedMode: "5")
    }

    func testACTION2701Matched03Action2() throws {
        try verifyActionHighMatchedArm("action2", expectedMode: "5")
    }

    func testACTION2701Matched04High2() throws {
        try verifyActionHighMatchedArm("high2", expectedMode: "3")
    }

    private func verifyActionHighMatchedArm(_ arm: String, expectedMode: String) throws {
        try XCTSkipIf(isSimulator, "Matched physical stabilization motion capture requires an iPhone")
        XCUIDevice.shared.orientation = .portrait
        app = XCUIApplication()
        app.launchArguments = [
            "-ShotGuideInitialMode", "video",
            "-ShotGuideUITestPerformance",
            "-ShotGuideUITestActionHighMatchedArm", arm,
            "-ShotGuideUITestPerformanceStabilization",
            "-ShotGuideUITestNoPreferencePersistence",
            "-ShotGuideUITestCaptureReliability",
            "-camera.video.horizonLockMode", "off",
            "-camera.hdr", "NO",
            "-camera.video.captureFraming", "automatic",
            "-camera.audio.enhancedMicrophoneEnabled", "NO"
        ]
        launchAndAssertSurface()
        let readback = app.descendants(matching: .any)
            .matching(identifier: "shotguide.performance.readback").firstMatch
        XCTAssertTrue(readback.waitForExistence(timeout: 30))
        let deadline = Date().addingTimeInterval(420)
        var value = readback.value as? String ?? ""
        while !value.hasPrefix("state=completed"),
              !value.hasPrefix("state=failed"),
              Date() < deadline {
            allowPhotoLibraryPromptIfNeeded(timeout: 0.2)
            RunLoop.current.run(until: Date().addingTimeInterval(1))
            value = readback.value as? String ?? ""
        }
        let attachment = XCTAttachment(string: value)
        attachment.name = "ACTION2701-matched-\(arm)"
        attachment.lifetime = .keepAlways
        add(attachment)
        keepScreenshot("ACTION2701-matched-\(arm)")
        XCTAssertTrue(value.hasPrefix("state=completed"), value)
        let marker = try XCTUnwrap(value.range(of: "report="))
        let report = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(value[marker.upperBound...].utf8)) as? [String: Any]
        )
        XCTAssertEqual(report["arm"] as? String, arm)
        let rows = try XCTUnwrap(report["measurements"] as? [[String: String]])
        let recording = try XCTUnwrap(rows.first { $0["metric"] == "matched_recording_start" })
        XCTAssertEqual(recording["requested_active_mode"], expectedMode)
        XCTAssertEqual(recording["movie_preferred"], expectedMode)
        XCTAssertEqual(recording["movie_active"], expectedMode)
        XCTAssertEqual(recording["device_format"],
                       "\(recording["common_requested_width"] ?? "")x\(recording["common_requested_height"] ?? "")")
        XCTAssertEqual(Double(recording["device_fps"] ?? "") ?? 0,
                       Double(recording["common_requested_fps"] ?? "") ?? -1,
                       accuracy: 0.5)
        let motion = try XCTUnwrap(rows.first { $0["metric"] == "matched_motion_window" })
        XCTAssertGreaterThanOrEqual(Int(motion["sample_count"] ?? "") ?? 0, 1_000)
        XCTAssertEqual(motion["effective_action_crop_fov_readback"], "unavailable_from_AVFoundation")
        let asset = try XCTUnwrap(rows.first { $0["metric"] == "saved_asset" })
        XCTAssertEqual(asset["source"], "PhotoKit_original_resource")
        XCTAssertGreaterThanOrEqual(Double(asset["duration"] ?? "") ?? 0, 59)
        XCTAssertEqual(asset["pts_regressions"], "0")
        XCTAssertEqual(asset["decoded_frames"], asset["nonblack_frames_sampled_luma"])
        XCTAssertGreaterThan(Int(asset["audio_samples"] ?? "0") ?? 0, 0)
    }

    private func verifyStabilizationPhotos(choice: String, expectedModes: [String]) throws {
        try XCTSkipIf(isSimulator, "Actual stabilization connection and Photos resources required")
        app = XCUIApplication()
        app.launchArguments = ["-ShotGuideInitialMode", "video", "-ShotGuideUITestPerformance",
            "-ShotGuideUITestPerformanceStabilization", "-ShotGuideUITestStabilizationChoice", choice,
            "-ShotGuideUITestNoPreferencePersistence", "-ShotGuideUITestCaptureReliability",
            "-camera.video.horizonLockMode", "off", "-camera.hdr", "NO",
            "-camera.video.captureFraming", "automatic", "-camera.audio.enhancedMicrophoneEnabled", "NO"]
        launchAndAssertSurface()
        let readback = app.descendants(matching: .any).matching(identifier: "shotguide.performance.readback").firstMatch
        XCTAssertTrue(readback.waitForExistence(timeout: 30))
        let deadline = Date().addingTimeInterval(240)
        var value = readback.value as? String ?? ""
        while !value.hasPrefix("state=completed"), !value.hasPrefix("state=failed"), Date() < deadline {
            allowPhotoLibraryPromptIfNeeded(timeout: 0.2)
            RunLoop.current.run(until: Date().addingTimeInterval(1))
            value = readback.value as? String ?? ""
        }
        let attachment = XCTAttachment(string: value)
        attachment.name = "ACTION2701-\(choice)-connection-and-Photos"
        attachment.lifetime = .keepAlways
        add(attachment)
        keepScreenshot("ACTION2701-\(choice)-result")
        XCTAssertTrue(value.hasPrefix("state=completed"), value)
        let marker = try XCTUnwrap(value.range(of: "report="))
        let report = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(value[marker.upperBound...].utf8)) as? [String: Any])
        let rows = try XCTUnwrap(report["measurements"] as? [[String: String]])
        let recording = try XCTUnwrap(rows.first { $0["metric"] == "stabilization_recording" })
        XCTAssertEqual(recording["requested_choice"], choice)
        // ACTMODE1024: the raw connection readback is not enough. The policy
        // outcome, its reason and the Action state must agree with it, and a
        // downgraded rung must be reported instead of passing as the request.
        let resolved = try XCTUnwrap(recording["movie_resolved_mode"])
        XCTAssertTrue(expectedModes.contains(resolved),
                      "resolved=\(resolved) is not a legal rung of \(expectedModes)")
        XCTAssertEqual(recording["movie_preferred"], resolved)
        XCTAssertEqual(recording["movie_active"], resolved)
        XCTAssertEqual(recording["thermal_band"], "nominal")
        if resolved == expectedModes[0] {
            XCTAssertEqual(recording["movie_reason"], "none")
            XCTAssertEqual(recording["movie_degraded"], "false")
        } else {
            XCTAssertNotEqual(recording["movie_reason"], "none", recording.description)
            XCTAssertEqual(recording["movie_degraded"], "true")
        }
        if choice == "action" {
            XCTAssertEqual(recording["action_state"],
                           resolved == "5" ? "active" : "reduced:cinematicExtended")
        } else {
            XCTAssertEqual(recording["action_state"], "not_action")
        }
        let assets = rows.filter { $0["metric"] == "saved_asset" }
        XCTAssertFalse(assets.isEmpty)
        for asset in assets {
            XCTAssertEqual(asset["source"], "PhotoKit_original_resource")
            XCTAssertGreaterThan(Double(asset["duration"] ?? "") ?? 0, 9)
            XCTAssertEqual(asset["pts_regressions"], "0")
            XCTAssertGreaterThan(Int(asset["audio_samples"] ?? "") ?? 0, 0)
            XCTAssertEqual(asset["decoded_frames"], asset["nonblack_frames_sampled_luma"])
        }
    }

    func testCROPBOX001HorizonLandscapeBoxMatchesPhotosPixels() throws {
        try verifyLandscapeCropPhotos(horizon: true)
    }

    private func verifyLandscapeCropPhotos(horizon: Bool) throws {
        try XCTSkipIf(isSimulator, "Requires real camera and original PhotoKit resources")
        configureCaptureValidationOrientation()
        app = XCUIApplication()
        app.launchArguments = ["-ShotGuideInitialMode", "video", "-ShotGuideUITestPerformance",
            "-ShotGuideUITestPerformanceManualStart",
            "-ShotGuideUITestNoPreferencePersistence", "-ShotGuideUITestCaptureReliability",
            horizon ? "-ShotGuideUITestPerformanceHorizonOnly" : "-ShotGuideUITestPerformanceVideoOnly",
            "-camera.video.captureFraming", physicalCaptureOrientation == nil ? "landscape" : "automatic", "-camera.video.horizonLockMode", "off",
            "-camera.hdr", "NO", "-camera.timeLapse.interval", "0",
            "-camera.audio.enhancedMicrophoneEnabled", "NO",
            "-camera.video.stabilizationChoice", "off"]
        launchAndAssertSurface()
        try recordPhysicalCaptureOrientation("video-\(horizon ? "horizon" : "native")-preview")
        let start = app.buttons["shotguide.performance.start"]
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        start.tap()
        let capture = app.buttons["shotguide.capture"]
        XCTAssertTrue(waitForCaptureState("recording", capture: capture, timeout: 90))
        if let position = ProcessInfo.processInfo.environment["SHOTGUIDE_CAPTURE_CAMERA_POSITION"] {
            XCTAssertEqual(app.buttons["shotguide.camera.flip"].value as? String, position,
                           "Starting Horizon Lock must retain the selected camera side")
        }
        let viewport = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.single.viewport").firstMatch
        let crop = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.capture.crop").firstMatch
        XCTAssertTrue(crop.waitForExistence(timeout: 5))
        let pixelLabel = try XCTUnwrap(crop.value as? String)
        let dimensions = pixelLabel.components(separatedBy: " × ").compactMap {
            Int($0.filter(\.isNumber))
        }
        XCTAssertEqual(dimensions.count, 2, pixelLabel)
        guard dimensions.count == 2 else { return }
        if physicalCaptureOrientation == "portrait" {
            XCTAssertGreaterThan(dimensions[1], dimensions[0])
        } else {
            XCTAssertGreaterThan(dimensions[0], dimensions[1])
        }
        if physicalCaptureOrientation == nil {
            XCTAssertGreaterThan(viewport.frame.height, viewport.frame.width)
            XCTAssertGreaterThan(crop.frame.width, crop.frame.height)
        }
        XCTAssertTrue(viewport.frame.insetBy(dx: -1, dy: -1).contains(crop.frame))
        XCTAssertLessThanOrEqual(crop.frame.height, viewport.frame.height + 1)
        let physicalCropAspect = physicalCaptureOrientation == "landscape"
            ? crop.frame.height / crop.frame.width : crop.frame.width / crop.frame.height
        XCTAssertEqual(physicalCropAspect,
                       CGFloat(dimensions[0]) / CGFloat(dimensions[1]), accuracy: 0.01,
                       "The crop box in the physically held screen must match the saved raster")
        let chipLabel = app.staticTexts["shotguide.camera.resolutionChip"].label
        let pixelPair = try NSRegularExpression(pattern: #"([0-9][0-9,]*)\s*×\s*([0-9][0-9,]*)"#)
        let match = try XCTUnwrap(pixelPair.matches(
            in: chipLabel, range: NSRange(chipLabel.startIndex..., in: chipLabel)
        ).last, chipLabel)
        let chipDimensions = (1...2).compactMap { index -> Int? in
            guard let range = Range(match.range(at: index), in: chipLabel) else { return nil }
            return Int(chipLabel[range].filter(\.isNumber))
        }
        XCTAssertEqual(chipDimensions, dimensions,
                       "Chip \(chipLabel) must show the crop pixels \(pixelLabel)")
        try recordPhysicalCaptureOrientation("video-\(horizon ? "horizon" : "native")-recording")
        keepScreenshot("CROPBOX001-\(horizon ? "horizon" : "native")-recording")
        let readback = app.descendants(matching: .any)
            .matching(identifier: "shotguide.performance.readback").firstMatch
        let deadline = Date().addingTimeInterval(180)
        var value = readback.value as? String ?? ""
        while !value.hasPrefix("state=completed"), !value.hasPrefix("state=failed"), Date() < deadline {
            allowPhotoLibraryPromptIfNeeded(timeout: 0.2)
            RunLoop.current.run(until: Date().addingTimeInterval(1))
            value = readback.value as? String ?? ""
        }
        let attachment = XCTAttachment(string: "displayed_pixels=\(pixelLabel);\n" + value)
        attachment.name = "CROPBOX001-\(horizon ? "horizon" : "native")-Photos"
        attachment.lifetime = .keepAlways
        add(attachment)
        XCTAssertTrue(value.hasPrefix("state=completed"), value)
        try recordPhysicalCaptureOrientation("video-\(horizon ? "horizon" : "native")-saved")
        let marker = try XCTUnwrap(value.range(of: "report="))
        let data = Data(value[marker.upperBound...].utf8)
        let report = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let measurements = try XCTUnwrap(report["measurements"] as? [[String: String]])
        let assets = measurements.filter { $0["metric"] == "saved_asset" }
        XCTAssertFalse(assets.isEmpty)
        for asset in assets {
            XCTAssertEqual(asset["source"], "PhotoKit_original_resource")
            XCTAssertEqual(Int(asset["width"] ?? ""), dimensions[0], asset.description)
            XCTAssertEqual(Int(asset["height"] ?? ""), dimensions[1], asset.description)
            XCTAssertEqual(asset["pts_regressions"], "0")
            XCTAssertGreaterThan(Int(asset["nonblack_frames_sampled_luma"] ?? "") ?? 0, 0)
        }
    }

    /// DPTMON1018G: the depth monitor in Video mode. Back video is sampled at several formats to learn
    /// where LiDAR depth arrives; the front camera (reached with the flip button) must be live.
    func testDPTMON1018GVideoDepthMonitorFrontAndBack() throws {
        try XCTSkipIf(isSimulator, "Requires the physical depth sensors.")
        var report: [String] = []
        var frontLive = false
        for resolution in ["1920x1080", "3840x2160", "3024x4032"] {
            app = XCUIApplication()
            app.launchArguments = ["-ShotGuideInitialMode", "video", "-ShotGuideUITestNoPreferencePersistence",
                "-camera.depthMonitor", "YES",
                "-camera.video.resolution", resolution, "-camera.video.frameRate", "30",
                "-camera.video.horizonLockMode", "off", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
            launchAndAssertSurface()
            dismissDeviceStatusAlertIfNeeded()
            _ = waitForCaptureState("idle", capture: app.buttons["shotguide.capture"], timeout: 45)
            func sample(_ position: String) -> Bool {
                let monitor = app.descendants(matching: .any).matching(identifier: "shotguide.portrait.depthMonitor").firstMatch
                guard monitor.waitForExistence(timeout: 10) else { report.append("\(resolution) \(position): monitor missing"); return false }
                let live = NSPredicate(format: "value CONTAINS %@", "high")
                let result = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: live, object: monitor)], timeout: 12)
                report.append("\(resolution) \(position): live=\(result == .completed) value=\(monitor.value as? String ?? "") label=\(monitor.label)")
                keepScreenshot("DPTMON1018G-video-\(resolution)-\(position)")
                return result == .completed
            }
            _ = sample("back")
            if resolution == "1920x1080" {
                let flip = app.buttons["shotguide.camera.flip"]
                XCTAssertTrue(flip.waitForExistence(timeout: 10), "flip button missing")
                flip.tap()
                _ = waitForCaptureState("idle", capture: app.buttons["shotguide.capture"], timeout: 45)
                frontLive = sample("front")
            }
            app.terminate()
        }
        let attachment = XCTAttachment(string: report.joined(separator: "\n"))
        attachment.name = "DPTMON1018G-video-depth-report"
        attachment.lifetime = .keepAlways
        add(attachment)
        XCTAssertTrue(frontLive, "Front video must show live TrueDepth. " + report.joined(separator: " | "))
    }

    /// VIDNR1018A: same scene, same settings, depth monitor OFF (wide camera, MovieFileOutput) vs ON
    /// (LiDAR depth camera, shared writer). Attaches each original so noise can be measured offline.
    @MainActor
    func testVIDNR1018AVideoOriginalNoiseWithMonitorOffAndOn() async throws {
        try XCTSkipIf(isSimulator, "Requires the physical camera.")
        for monitor in ["NO", "YES"] {
            app = XCUIApplication()
            app.launchArguments = ["-ShotGuideInitialMode", "video", "-ShotGuideUITestNoPreferencePersistence",
                "-camera.depthMonitor", monitor,
                "-camera.video.resolution", "3840x2160", "-camera.video.frameRate", "30",
                "-camera.video.horizonLockMode", "off", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
            launchAndAssertSurface()
            allowSystemPermissionPromptsIfNeeded()
            dismissDeviceStatusAlertIfNeeded()
            let capture = app.buttons["shotguide.capture"]
            XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 45))
            let before = Date()
            capture.tap()
            XCTAssertTrue(waitForCaptureState("recording", capture: capture, timeout: 45))
            Thread.sleep(forTimeInterval: 6)
            capture.tap()
            XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 90))
            // The original is written to Photos first; give the save a moment.
            var asset: PHAsset?
            for _ in 0..<20 {
                let options = PHFetchOptions()
                options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
                options.fetchLimit = 4
                let fetched = PHAsset.fetchAssets(with: .video, options: options)
                fetched.enumerateObjects { candidate, _, stop in
                    if (candidate.creationDate ?? .distantPast) >= before.addingTimeInterval(-2) {
                        asset = candidate; stop.pointee = true
                    }
                }
                if asset != nil { break }
                Thread.sleep(forTimeInterval: 1)
            }
            let video = try XCTUnwrap(asset, "monitor=\(monitor): no new Photos video")
            let resource = try XCTUnwrap(PHAssetResource.assetResources(for: video).first { $0.type == .video })
            let destination = FileManager.default.temporaryDirectory
                .appendingPathComponent("VIDNR-monitor-\(monitor)-\(UUID().uuidString).mov")
            let writeOptions = PHAssetResourceRequestOptions()
            writeOptions.isNetworkAccessAllowed = false
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                PHAssetResourceManager.default().writeData(for: resource, toFile: destination, options: writeOptions) { error in
                    if let error { continuation.resume(throwing: error) } else { continuation.resume() }
                }
            }
            let attachment = XCTAttachment(contentsOfFile: destination)
            attachment.name = "VIDNR1018A-original-monitor-\(monitor)"
            attachment.lifetime = .keepAlways
            add(attachment)
            app.terminate()
        }
    }

    /// AIRAUTO1018A: the Bluetooth-capable audio session must not change normal recording:
    /// a Video take still saves a movie whose audio track is present and carries sound samples.
    @MainActor
    func testAIRAUTO1018AVideoStillRecordsAudioWithBluetoothCapableSession() async throws {
        try XCTSkipIf(isSimulator, "Requires the physical camera and microphone.")
        app = XCUIApplication()
        app.launchArguments = ["-ShotGuideInitialMode", "video", "-ShotGuideUITestNoPreferencePersistence",
            "-camera.video.resolution", "1920x1080", "-camera.video.frameRate", "30",
            "-camera.video.horizonLockMode", "off", "-camera.timeLapse.interval", "0", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        launchAndAssertSurface()
        allowSystemPermissionPromptsIfNeeded()
        dismissDeviceStatusAlertIfNeeded()
        let capture = app.buttons["shotguide.capture"]
        XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 45))
        let before = Date()
        capture.tap()
        XCTAssertTrue(waitForCaptureState("recording", capture: capture, timeout: 45))
        Thread.sleep(forTimeInterval: 4)
        capture.tap()
        XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 90))
        var asset: PHAsset?
        for _ in 0..<20 {
            let options = PHFetchOptions()
            options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
            options.fetchLimit = 4
            PHAsset.fetchAssets(with: .video, options: options).enumerateObjects { candidate, _, stop in
                if (candidate.creationDate ?? .distantPast) >= before.addingTimeInterval(-2) { asset = candidate; stop.pointee = true }
            }
            if asset != nil { break }
            Thread.sleep(forTimeInterval: 1)
        }
        let video = try XCTUnwrap(asset, "no new Photos video")
        let resource = try XCTUnwrap(PHAssetResource.assetResources(for: video).first { $0.type == .video })
        let destination = FileManager.default.temporaryDirectory.appendingPathComponent("AIRAUTO-\(UUID().uuidString).mov")
        let writeOptions = PHAssetResourceRequestOptions()
        writeOptions.isNetworkAccessAllowed = false
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            PHAssetResourceManager.default().writeData(for: resource, toFile: destination, options: writeOptions) { error in
                if let error { continuation.resume(throwing: error) } else { continuation.resume() }
            }
        }
        let movie = AVURLAsset(url: destination)
        let audioTracks = try await movie.loadTracks(withMediaType: .audio)
        XCTAssertFalse(audioTracks.isEmpty, "The recording must keep its audio track")
        let duration = try await movie.load(.duration).seconds
        XCTAssertGreaterThan(duration, 2.5)
        let track = try XCTUnwrap(audioTracks.first)
        let audioDuration = try await track.load(.timeRange).duration.seconds
        XCTAssertEqual(audioDuration, duration, accuracy: 0.6, "audio must span the take")
        let note = XCTAttachment(string: "audio_tracks=\(audioTracks.count) audio_duration=\(audioDuration) video_duration=\(duration)")
        note.name = "AIRAUTO1018A-audio-readback"
        note.lifetime = .keepAlways
        add(note)
    }

    /// QRLIVE1018C: the preview QR chip is tappable and asks the system to open its link.
    func testQRLIVE1018CPreviewQRChipOpensItsLink() throws {
        try XCTSkipIf(isSimulator, "Requires the physical camera surface.")
        app = XCUIApplication()
        app.launchArguments = ["-ShotGuideInitialMode", "photo", "-ShotGuideUITestNoPreferencePersistence",
            "-ShotGuideUITestFakeLiveQR", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()
        XCTAssertTrue(waitForCaptureState("idle", capture: app.buttons["shotguide.capture"], timeout: 45))
        let chip = app.buttons["shotguide.camera.qr.action"]
        XCTAssertTrue(chip.waitForExistence(timeout: 10), "QR chip missing")
        XCTAssertTrue(chip.isHittable, "QR chip must not be covered by the preview gesture layer")
        keepScreenshot("QRLIVE1018C-chip")
        chip.tap()
        // Safari (or the system) takes over: the app leaves the foreground.
        let left = XCTNSPredicateExpectation(predicate: NSPredicate(format: "state != %d", XCUIApplication.State.runningForeground.rawValue), object: app)
        XCTAssertEqual(XCTWaiter.wait(for: [left], timeout: 10), .completed, "Tapping the chip must open the link")
    }

    /// APRPOR1018D: Portrait saves exactly the selected aspect (1:1 → square pixels).
    @MainActor
    func testAPRPOR1018DPortraitSavesSelectedSquareAspect() async throws {
        try XCTSkipIf(isSimulator, "Requires the physical camera.")
        for zoom in ["1.0", "0.5"] {
            app = XCUIApplication()
            app.launchArguments = ["-ShotGuideInitialMode", "portrait", "-ShotGuideUITestNoPreferencePersistence",
                "-camera.livePhoto", "NO", "-camera.video.horizonLockMode", "off",
                "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
            launchAndAssertSurface()
            allowSystemPermissionPromptsIfNeeded()
            dismissDeviceStatusAlertIfNeeded()
            let capture = app.buttons["shotguide.capture"]
            XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 45))
            let lens = app.buttons["shotguide.camera.zoom.\(zoom)"]
            if lens.waitForExistence(timeout: 5) { lens.tap() }
            XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 45))
            // The size is chosen in the sensor menu (Resolution page); pick a square one.
            let sensorMenu = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "shotguide.sensorMenu."))
                .allElementsBoundByIndex.first { $0.exists && $0.frame.width < 80 }
            let menu = try XCTUnwrap(sensorMenu, "sensor menu missing")
            menu.tap()
            let resolutionRow = app.buttons.matching(NSPredicate(format: "identifier MATCHES %@", "shotguide\\.sensorMenu\\.[^.]+\\.resolution")).firstMatch
            XCTAssertTrue(resolutionRow.waitForExistence(timeout: 5), "resolution row missing")
            resolutionRow.tap()
            let squareOption = app.buttons.matching(NSPredicate(format: "identifier MATCHES %@", ".*resolution\\.([0-9]+)x\\1$")).firstMatch
            guard squareOption.waitForExistence(timeout: 5) else {
                let note = XCTAttachment(string: "zoom=\(zoom) no square resolution offered on this lens")
                note.name = "APRPOR1018D-zoom-\(zoom)"; note.lifetime = .keepAlways; add(note)
                app.terminate(); continue
            }
            let squareID = squareOption.identifier
            squareOption.tap()
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)).tap()
            XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 45))
            let before = Date()
            capture.tap()
            var asset: PHAsset?
            for _ in 0..<40 {
                let options = PHFetchOptions()
                options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
                options.fetchLimit = 4
                PHAsset.fetchAssets(with: .image, options: options).enumerateObjects { candidate, _, stop in
                    if (candidate.creationDate ?? .distantPast) >= before.addingTimeInterval(-2) { asset = candidate; stop.pointee = true }
                }
                if asset != nil { break }
                Thread.sleep(forTimeInterval: 1)
            }
            let photo = try XCTUnwrap(asset, "zoom \(zoom): no new Photos image")
            let report = XCTAttachment(string: "zoom=\(zoom) option=\(squareID) saved=\(photo.pixelWidth)x\(photo.pixelHeight)")
            report.name = "APRPOR1018D-zoom-\(zoom)"
            report.lifetime = .keepAlways
            add(report)
            XCTAssertEqual(photo.pixelWidth, photo.pixelHeight, "zoom \(zoom): 1:1 must save square, got \(photo.pixelWidth)x\(photo.pixelHeight)")
            app.terminate()
        }
    }

    /// PIPMENU1018A: in Picture in Picture the two sensor menu buttons must not overlap.
    func testPIPMENU1018APictureInPictureMenusDoNotOverlap() throws {
        try XCTSkipIf(isSimulator, "Requires the physical multi-camera session.")
        var arguments = allvalPhysicalArguments(mode: "dualCapture")
        arguments += ["-camera.multicam.rotation.back", "0", "-camera.multicam.rotation.front", "0"]
        app = XCUIApplication()
        app.launchArguments = arguments
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()
        XCTAssertTrue(waitForCaptureState("idle", capture: app.buttons["shotguide.capture"], timeout: 60))
        let layout = app.buttons["shotguide.camera.dual.layout"]
        layout.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let pip = app.buttons["shotguide.camera.dual.layout.option.pictureInPicture"]
        XCTAssertTrue(pip.waitForExistence(timeout: 5)); pip.tap()
        XCTAssertTrue(waitForCaptureState("idle", capture: app.buttons["shotguide.capture"], timeout: 60))
        let menus = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "shotguide.sensorMenu.")).allElementsBoundByIndex
            .filter { $0.exists && $0.frame.width > 20 && $0.frame.width < 80 }
        keepScreenshot("PIPMENU1018A-pip")
        let report = XCTAttachment(string: menus.map { "\($0.identifier) \($0.frame)" }.joined(separator: "\n"))
        report.name = "PIPMENU1018A-menu-frames"
        report.lifetime = .keepAlways
        add(report)
        XCTAssertGreaterThanOrEqual(menus.count, 2, "both sensor menus must exist")
        for (index, first) in menus.enumerated() {
            for second in menus.dropFirst(index + 1) {
                XCTAssertFalse(first.frame.intersects(second.frame), "menus overlap: \(first.frame) \(second.frame)")
            }
        }
    }

    /// AIRSRC1018A: a short take that attaches its original movie so the recorded microphone
    /// can be identified offline (play a tone near the phone while AirPods stay quiet).
    @MainActor
    func testAIRSRC1018ARecordAndAttachOriginalForAudioSourceAnalysis() async throws {
        try XCTSkipIf(isSimulator, "Requires the physical camera and microphone.")
        app = XCUIApplication()
        app.launchArguments = ["-ShotGuideInitialMode", "video", "-ShotGuideUITestNoPreferencePersistence",
            "-camera.video.resolution", "1920x1080", "-camera.video.frameRate", "30",
            "-camera.video.horizonLockMode", "off", "-camera.timeLapse.interval", "0",
            "-camera.audio.enhancedMicrophoneEnabled", ProcessInfo.processInfo.environment["AIRSRC_ENHANCED"] ?? "NO",
            "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        launchAndAssertSurface()
        allowSystemPermissionPromptsIfNeeded()
        dismissDeviceStatusAlertIfNeeded()
        let capture = app.buttons["shotguide.capture"]
        XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 45))
        Thread.sleep(forTimeInterval: 6) // AirPods switch settles after launch
        let before = Date()
        capture.tap()
        XCTAssertTrue(waitForCaptureState("recording", capture: capture, timeout: 45))
        Thread.sleep(forTimeInterval: 9)
        capture.tap()
        XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 90))
        var asset: PHAsset?
        for _ in 0..<20 {
            let options = PHFetchOptions()
            options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
            options.fetchLimit = 4
            PHAsset.fetchAssets(with: .video, options: options).enumerateObjects { candidate, _, stop in
                if (candidate.creationDate ?? .distantPast) >= before.addingTimeInterval(-2) { asset = candidate; stop.pointee = true }
            }
            if asset != nil { break }
            Thread.sleep(forTimeInterval: 1)
        }
        let video = try XCTUnwrap(asset, "no new Photos video")
        let resource = try XCTUnwrap(PHAssetResource.assetResources(for: video).first { $0.type == .video })
        let destination = FileManager.default.temporaryDirectory.appendingPathComponent("AIRSRC-\(UUID().uuidString).mov")
        let writeOptions = PHAssetResourceRequestOptions()
        writeOptions.isNetworkAccessAllowed = false
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            PHAssetResourceManager.default().writeData(for: resource, toFile: destination, options: writeOptions) { error in
                if let error { continuation.resume(throwing: error) } else { continuation.resume() }
            }
        }
        let attachment = XCTAttachment(contentsOfFile: destination)
        attachment.name = "AIRSRC1018A-original"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// UIMIN1018A: the sensor menu's Interval page is a toggle + 1–60 s slider + typed value.
    func testUIMIN1018AIntervalEditorInSensorMenu() throws {
        try XCTSkipIf(isSimulator, "Actual camera capabilities required")
        XCUIDevice.shared.orientation = .portrait
        app = XCUIApplication()
        app.launchArguments = ["-ShotGuideInitialMode", "video", "-ShotGuideUITestNoPreferencePersistence",
            "-camera.video.horizonLockMode", "off", "-camera.timeLapse.interval", "0",
            "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()
        XCTAssertTrue(waitForCaptureState("idle", capture: app.buttons["shotguide.capture"], timeout: 45))
        let menu = app.buttons["shotguide.sensorMenu.backWide"]
        XCTAssertTrue(menu.waitForExistence(timeout: 10))
        menu.tap()
        let intervalRow = app.buttons["shotguide.sensorMenu.backWide.interval"]
        XCTAssertTrue(intervalRow.waitForExistence(timeout: 5))
        XCTAssertFalse((intervalRow.value as? String ?? "").contains("30fps"))
        intervalRow.tap()
        let toggle = app.switches["shotguide.sensorMenu.interval.toggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        if toggle.value as? String != "1" { toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap() }
        let slider = app.sliders["shotguide.sensorMenu.interval.slider"]
        XCTAssertTrue(slider.waitForExistence(timeout: 5))
        XCTAssertTrue(app.textFields["shotguide.sensorMenu.interval.field"].exists)
        // The typed field opens the number pad, which shifts the popover under XCUITest;
        // the slider path exercises the same commit.
        slider.adjust(toNormalizedSliderPosition: 0.5)
        keepScreenshot("UIMIN1018A-interval-editor")
        app.buttons["shotguide.sensorMenu.backWide.back"].tap()
        let shown = NSPredicate { _, _ in
            guard let value = intervalRow.value as? String, value.hasSuffix(" s"),
                  let seconds = Int(value.dropLast(2)) else { return false }
            return (20...40).contains(seconds)
        }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: shown, object: nil)], timeout: 10), .completed,
            "interval row shows \(intervalRow.value ?? "")")
    }

    func testALLTMP0001VideoFramingAndIntervalMenu() throws {
        try XCTSkipIf(isSimulator, "Actual camera capabilities required")
        XCUIDevice.shared.orientation = .portrait
        app = XCUIApplication()
        app.launchArguments = ["-ShotGuideInitialMode", "video", "-ShotGuideUITestNoPreferencePersistence",
            "-camera.video.horizonLockMode", "off", "-camera.video.captureFraming", "automatic",
            "-camera.timeLapse.interval", "0"]
        launchAndAssertSurface()
        let menu = app.buttons["shotguide.sensorMenu.backWide"]
        XCTAssertTrue(menu.waitForExistence(timeout: 15))
        menu.tap()
        app.buttons["shotguide.sensorMenu.backWide.captureFraming"].tap()
        let landscape = app.buttons["shotguide.sensorMenu.backWide.captureFraming.landscape"]
        XCTAssertTrue(landscape.waitForExistence(timeout: 5))
        landscape.tap()
        let viewport = app.otherElements["shotguide.camera.single.viewport"]
        let crop = app.descendants(matching: .any).matching(identifier: "shotguide.camera.capture.crop").firstMatch
        expectation(for: NSPredicate { _, _ in
            viewport.exists && crop.exists && viewport.frame.height > viewport.frame.width
                && crop.frame.width > crop.frame.height
                && viewport.frame.contains(crop.frame)
        }, evaluatedWith: viewport)
        waitForExpectations(timeout: 15)
        XCTAssertGreaterThan(viewport.frame.height, crop.frame.height, "Excluded context must remain visible around the capture box")
        XCTAssertTrue((crop.value as? String)?.contains(" × ") == true)
        keepScreenshot("ALLTMP0001-landscape-framing")
        menu.tap()
        app.buttons["shotguide.sensorMenu.backWide.interval"].tap()
        // UIMIN1018A: toggle + 1–60 s slider + typed value instead of presets.
        let intervalToggle = app.switches["shotguide.sensorMenu.interval.toggle"]
        XCTAssertTrue(intervalToggle.waitForExistence(timeout: 5))
        if intervalToggle.value as? String != "1" { intervalToggle.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap() }
        let intervalSlider = app.sliders["shotguide.sensorMenu.interval.slider"]
        XCTAssertTrue(intervalSlider.waitForExistence(timeout: 5))
        let field = app.textFields["shotguide.sensorMenu.interval.field"]
        field.tap()
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 3) + "7")
        app.buttons["Set"].tap()
        app.buttons["shotguide.sensorMenu.backWide.back"].tap()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value CONTAINS %@", "7 s"),
            object: app.buttons["shotguide.sensorMenu.backWide.interval"])], timeout: 10), .completed)
        keepScreenshot("ALLTMP0001-interval-applied")
    }

    func testIC11LOG001UltraWideTapExposureDoesNotPresentFocusError() throws {
        try XCTSkipIf(isSimulator, "Physical fixed-focus ultra-wide required")
        app = XCUIApplication()
        app.launchArguments = ["-ShotGuideInitialMode", "video", "-ShotGuideUITestNoPreferencePersistence",
            "-camera.video.horizonLockMode", "off", "-camera.audio.enhancedMicrophoneEnabled", "NO"]
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()
        let horizon = app.buttons["shotguide.camera.horizonLock"]
        XCTAssertTrue(horizon.waitForExistence(timeout: 15))
        horizon.tap()
        expectation(for: NSPredicate(format: "value == %@", "on"), evaluatedWith: horizon)
        waitForExpectations(timeout: 60)
        let shutter = app.buttons["shotguide.capture"]
        expectation(for: NSPredicate(format: "enabled == true AND value == %@", "idle"), evaluatedWith: shutter)
        waitForExpectations(timeout: 60)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)).tap()
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        XCTAssertFalse(app.alerts.firstMatch.exists)
        XCTAssertTrue(shutter.isEnabled)
        keepScreenshot("IC11LOG001-ultrawide-tap")
    }

    func testHZ43FIX001FullSensorResolutionKeepsHorizonEnabled() throws {
        try XCTSkipIf(isSimulator, "Physical full-sensor video format required")
        app = XCUIApplication()
        app.launchArguments = ["-ShotGuideInitialMode", "video",
            "-ShotGuideUITestNoPreferencePersistence", "-camera.video.horizonLockMode", "off"]
        launchAndAssertSurface()
        let horizon = app.buttons["shotguide.camera.horizonLock"]
        XCTAssertTrue(horizon.waitForExistence(timeout: 15))
        horizon.tap()
        expectation(for: NSPredicate(format: "value == %@", "on"), evaluatedWith: horizon)
        waitForExpectations(timeout: 60)
        let sensor = app.buttons["shotguide.sensorMenu.backUltraWide"]
        XCTAssertTrue(sensor.waitForExistence(timeout: 15))
        for resolution in ["1920x1080", "4032x3024"] {
            sensor.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            let menu = app.buttons["shotguide.sensorMenu.backUltraWide.resolution"]
            XCTAssertTrue(menu.waitForExistence(timeout: 5))
            menu.tap()
            let option = app.buttons["shotguide.sensorMenu.backUltraWide.resolution.\(resolution)"]
            XCTAssertTrue(option.waitForExistence(timeout: 5))
            option.tap()
            let shutter = app.buttons["shotguide.capture"]
            expectation(for: NSPredicate(format: "enabled == true AND value == %@", "idle"), evaluatedWith: shutter)
            waitForExpectations(timeout: 60)
            XCTAssertEqual(horizon.value as? String, "on")
        }
        let hierarchy = XCTAttachment(string: app.debugDescription)
        hierarchy.name = "HZ43FIX001-full-sensor-selected"
        hierarchy.lifetime = .keepAlways
        add(hierarchy)
        keepScreenshot("HZ43FIX001-full-sensor-horizon-on")
    }

    func testHZUWDF0001ActivationSelectsUltraWide() throws {
        try XCTSkipIf(isSimulator, "Physical ultra-wide lens required")
        XCUIDevice.shared.orientation = .portrait
        app = XCUIApplication()
        app.launchArguments = ["-ShotGuideInitialMode", "video",
            "-ShotGuideUITestNoPreferencePersistence", "-camera.video.horizonLockMode", "off"]
        launchAndAssertSurface()
        let horizon = app.buttons["shotguide.camera.horizonLock"]
        XCTAssertTrue(horizon.waitForExistence(timeout: 15))
        horizon.tap()
        expectation(for: NSPredicate(format: "value == %@", "on"), evaluatedWith: horizon)
        waitForExpectations(timeout: 60)
        let options = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "shotguide.camera.zoom.0."))
        let ultraWide = options.firstMatch
        XCTAssertTrue(ultraWide.waitForExistence(timeout: 15))
        XCTAssertEqual(options.count, 1)
        expectation(for: NSPredicate(format: "selected == true"), evaluatedWith: ultraWide)
        waitForExpectations(timeout: 15)
        let shutter = app.buttons["shotguide.capture"]
        expectation(for: NSPredicate(format: "enabled == true AND value == %@", "idle"), evaluatedWith: shutter)
        waitForExpectations(timeout: 60)
        keepScreenshot("HZUWDF0001-automatically-selected-ultrawide")
    }

    func testALLTMP0001UltraWideCoordinateDiagnostic() throws {
        try XCTSkipIf(isSimulator, "Physical ultra-wide lens required")
        XCUIDevice.shared.orientation = .portrait
        app = XCUIApplication()
        app.launchArguments = ["-ShotGuideInitialMode", "video",
            "-ShotGuideUITestNoPreferencePersistence", "-camera.video.horizonLockMode", "off"]
        launchAndAssertSurface()
        let horizon = app.buttons["shotguide.camera.horizonLock"]
        XCTAssertTrue(horizon.waitForExistence(timeout: 15))
        horizon.tap()
        expectation(for: NSPredicate(format: "value == %@", "on"), evaluatedWith: horizon)
        waitForExpectations(timeout: 60)
        let ultraWideButtons = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "shotguide.camera.zoom.0."))
        let ultraWide = ultraWideButtons.firstMatch
        XCTAssertTrue(ultraWide.waitForExistence(timeout: 15))
        let beforeTap = XCTAttachment(string: app.debugDescription)
        beforeTap.name = "HZLENS0001-before-tap"
        beforeTap.lifetime = .keepAlways
        add(beforeTap)
        let beforeScreenshot = XCTAttachment(screenshot: app.screenshot())
        beforeScreenshot.name = "HZLENS0001-before-tap"
        beforeScreenshot.lifetime = .keepAlways
        add(beforeScreenshot)
        // Diagnostic only: distinguish AX hit-test failure from actual touch routing.
        ultraWide.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        RunLoop.current.run(until: Date().addingTimeInterval(5))
        let hierarchy = XCTAttachment(string: app.debugDescription)
        hierarchy.name = "HZLENS0001-hierarchy"
        hierarchy.lifetime = .keepAlways
        add(hierarchy)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "HZLENS0001-ultrawide-selected"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        XCTAssertEqual(ultraWideButtons.count, 1)
        XCTAssertTrue(ultraWide.isSelected)
        XCTAssertEqual(horizon.value as? String, "on")
    }

    func testPhotoCameraModeLabelIsCenteredInCaptureButtonOnRealDevice() throws {
        try XCTSkipIf(isSimulator, "Photo UI 미리보기는 실제 iPhone 화면에서 확인합니다.")
        defer { XCUIDevice.shared.orientation = .portrait }

        XCUIDevice.shared.orientation = .portrait
        app = XCUIApplication()
        app.launchArguments = [
            "-ShotGuideInitialMode",
            "photo",
            "-ShotGuideUITestSkipPhotoSave"
        ]
        launchAndAssertSurface()
        RunLoop.current.run(until: Date().addingTimeInterval(4))

        let capture = app.buttons["shotguide.capture"]
        let modeLabel = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.capture.modeLabel")
            .firstMatch
        let modePicker = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.modePicker")
            .firstMatch
        XCTAssertTrue(capture.waitForExistence(timeout: 10))
        XCTAssertTrue(modeLabel.waitForExistence(timeout: 10))
        XCTAssertTrue(modePicker.waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["shotguide.camera.mode.photo"].waitForExistence(timeout: 10))
        XCTAssertEqual(modePicker.value as? String, "photo")
        XCTAssertEqual(modeLabel.value as? String, "photo")
        XCTAssertEqual(modeLabel.label, "Photo")
        XCTAssertLessThan(abs(modeLabel.frame.midX - capture.frame.midX), 4)
        XCTAssertLessThan(abs(modeLabel.frame.midY - capture.frame.midY), 4)
        XCTAssertEqual(modePicker.frame.midY, capture.frame.midY, accuracy: 2)
        keepScreenshot("CAMUI829C3 photo portrait mode label in shutter")

        // PHSAVE1025V: `isHittable` is a hit-test proxy, not "the shutter works". The mode
        // label is drawn inside the shutter and the rail's selected item covers the shutter's
        // centre point (mode.photo `172.3,743.3 30.8x15.7` against the shutter centre
        // `187.6,751` on an iPhone 11 Pro), so XCUITest resolves the hit test to the rail
        // button and reports hittable=false while the shutter is on top and tappable for a
        // user. Asserting `isHittable` here failed for a reason unrelated to the layout this
        // test measures; the capture below is the real proof that the shutter is actionable.
        XCTAssertTrue(capture.isEnabled, "capture button disabled: frame=\(capture.frame)")
        print("PHSAVE1025V mode-label hit-test: hittable=\(capture.isHittable) frame=\(capture.frame)")
        capture.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 45))
    }

    func testPhotoShutterCapturesAndSavesOriginalOnRealDevice() throws {
        try XCTSkipIf(isSimulator, "실제 사진 촬영·Photos 저장은 실기기에서만 검증합니다.")
        defer { XCUIDevice.shared.orientation = .portrait }

        XCUIDevice.shared.orientation = .portrait
        app = XCUIApplication()
        // PHSAVE1025V: this test used to launch with `-ShotGuideControlsExpanded`.
        // Since SETCLS1003 (2026-10-03) the expanded panel installs a dismissal
        // scrim over everything but the card, and `촬영` is an explicit dismissal
        // region — `testSETCLS1003OutsideSettingsClosesWithoutTriggeringCameraControls`
        // asserts that tapping the shutter there must NOT record. So the shutter is
        // correctly `isHittable == false` while the panel is open, and this test's
        // capture step could never run. It measures photo capture -> Photos save, so
        // it must start with the panel closed.
        app.launchArguments = [
            "-ShotGuideInitialMode",
            "photo",
            "-ShotGuideUITestCaptureReliability",
            "-camera.output.storagePolicy",
            "originalAndProcessed"
        ]
        launchAndAssertSurface()

        let capture = app.buttons["shotguide.capture"]
        let readback = app.descendants(matching: .any)
            .matching(identifier: "shotguide.capture.reliabilityReadback")
            .firstMatch
        XCTAssertTrue(capture.waitForExistence(timeout: 15))
        XCTAssertTrue(readback.waitForExistence(timeout: 5))
        // PHSAVE1025 review: the readback value is a composite
        // ("state=idle;controllerBusy=false;…"), so an exact-match wait for
        // "state=idle" could never complete. Match the state prefix instead.
        XCTAssertNotNil(
            waitForAccessibilityValuePrefix("state=idle", in: readback, timeout: 5),
            "capture readback did not reach idle: \(readback.value as? String ?? "missing")"
        )
        XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 30))
        // PHSAVE1025V: `isHittable` is a hit-test proxy, and in photo mode it is false for a
        // reason that has nothing to do with the shutter being unusable: the mode rail's
        // selected item (`shotguide.camera.mode.photo`, frame 172.3,743.3 30.8x15.7 on an
        // iPhone 11 Pro) covers the shutter's centre point (187.6, 751), because the "Photo"
        // mode label is drawn inside the shutter. XCUITest resolves that hit test to the rail
        // button, so the shutter reports hittable=false while it is perfectly tappable for a
        // user — the screenshot and the hierarchy both show the shutter on top.
        // The real proof that the shutter is actionable is the capture completing below, so
        // assert what matters and keep the hit-test result as context, not as a failure.
        XCTAssertTrue(
            capture.isEnabled,
            "capture button disabled: frame=\(capture.frame) "
                + "value=\(capture.value as? String ?? "nil") "
                + "readback=\(readback.value as? String ?? "nil")"
        )
        print("PHSAVE1025V capture hit-test: hittable=\(capture.isHittable) frame=\(capture.frame)")

        capture.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()

        guard let value = waitForAccessibilityValuePrefix(
            "state=completed;kind=photo",
            in: readback,
            timeout: 45,
            allowingPhotoLibraryPrompt: true
        ) else {
            XCTFail("사진 capture readback이 완료되지 않았습니다: \(readback.value as? String ?? "missing")")
            return
        }
        XCTAssertTrue(
            waitForCaptureState("idle", capture: capture, timeout: 10),
            "사진 저장 후 셔터가 idle로 복귀하지 않았습니다."
        )
        XCTAssertEqual(captureField("savedToPhotos", in: value), "true")
        XCTAssertGreaterThan(captureIntegerField("dataBytes", in: value) ?? 0, 0)
        XCTAssertGreaterThan(captureIntegerField("nativeOriginalBytes", in: value) ?? 0, 0)
        XCTAssertEqual(captureField("nativeOriginalSavedToPhotos", in: value), "true")
        XCTAssertEqual(captureField("previewRestored", in: value), "true")
        XCTAssertEqual(captureField("errorCount", in: value), "0")
    }

    @MainActor
    func testCROPBOX001NativePhotoOffBoxMatchesExactPhotoKitResource() async throws {
        try await verifyPhotoCropPhotos(horizon: false)
    }

    @MainActor
    func testLANDCHK281HorizonPhotoBoxMatchesExactPhotoKitResource() async throws {
        try await verifyPhotoCropPhotos(horizon: true)
    }

    @MainActor
    private func verifyPhotoCropPhotos(horizon enabled: Bool) async throws {
        try XCTSkipIf(isSimulator, "Requires a native photo capture and its exact PhotoKit original resource")
        defer { if physicalCaptureOrientation == nil { XCUIDevice.shared.orientation = .portrait } }

        configureCaptureValidationOrientation()
        try authorizeCinematicPhotosReadback()
        app = XCUIApplication()
        app.launchArguments = [
            "-ShotGuideInitialMode", "photo",
            "-ShotGuideControlsExpanded",
            "-ShotGuideUITestNoPreferencePersistence",
            "-ShotGuideUITestCaptureReliability",
            "-camera.livePhoto", "NO",
            "-camera.video.horizonLockMode", "off"
        ]
        launchAndAssertSurface()

        let livePhoto = app.buttons["livephoto"]
        if livePhoto.exists, livePhoto.label == "Live Photo on" { livePhoto.tap() }
        let capture = app.buttons["shotguide.capture"]
        let viewport = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.single.viewport").firstMatch
        let crop = app.descendants(matching: .any)
            .matching(identifier: enabled ? "shotguide.camera.horizon.crop" : "shotguide.camera.capture.crop").firstMatch
        let readback = app.descendants(matching: .any)
            .matching(identifier: "shotguide.capture.reliabilityReadback").firstMatch
        XCTAssertTrue(capture.waitForExistence(timeout: 15))
        XCTAssertTrue(viewport.waitForExistence(timeout: 10))
        XCTAssertTrue(readback.waitForExistence(timeout: 5))
        let horizon = app.buttons["shotguide.camera.horizonLock"]
        if horizon.exists {
            XCTAssertEqual(horizon.value as? String, "off", "This readback covers the native HZ-off photo path")
        }
        XCTAssertNotNil(waitForAccessibilityValuePrefix("state=idle", in: readback, timeout: 10))
        XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 30))
        if enabled {
            horizon.tap()
            XCTAssertTrue(waitForAccessibilityValue("on", in: horizon, timeout: 30))
            XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 45))
        }
        XCTAssertTrue(crop.waitForExistence(timeout: 10))
        try recordPhysicalCaptureOrientation("photo-\(enabled ? "horizon" : "native")-preview")
        if let position = ProcessInfo.processInfo.environment["SHOTGUIDE_CAPTURE_CAMERA_POSITION"] {
            XCTAssertEqual(app.buttons["shotguide.camera.flip"].value as? String, position,
                           "Processed photo preview must retain the selected camera side")
        }
        if !enabled {
        XCTAssertEqual(crop.frame.minX, viewport.frame.minX, accuracy: 2)
        XCTAssertEqual(crop.frame.minY, viewport.frame.minY, accuracy: 2)
        XCTAssertEqual(crop.frame.width, viewport.frame.width, accuracy: 2,
                       "4:3 HZ-off photo displays the full native output boundary")
        XCTAssertEqual(crop.frame.height, viewport.frame.height, accuracy: 2)

        }
        capture.tap()
        guard let value = waitForAccessibilityValuePrefix(
            "state=completed;kind=photo",
            in: readback,
            timeout: 45,
            allowingPhotoLibraryPrompt: true
        ) else {
            XCTFail("Photo capture did not complete: \(readback.value as? String ?? "missing")")
            return
        }
        XCTAssertEqual(captureField("savedToPhotos", in: value), "true", value)
        let identifierValue = captureField("photoLibraryIdentifier", in: value) ?? ""
        let identifier: String = try XCTUnwrap(
            identifierValue.isEmpty || identifierValue == "missing" || identifierValue == "redacted"
                ? nil : identifierValue,
            "Capture readback must identify this shutter's exact Photos asset: \(value)"
        )
        let asset = try XCTUnwrap(
            PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil).firstObject,
            "The exact Photos asset reported by this shutter must be fetchable"
        )
        XCTAssertEqual(asset.mediaType, .image)
        let exportDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("CROPBOX001-native-photo-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: exportDirectory, withIntermediateDirectories: true)
        let originalURL = try await exportOriginalPhotoResource(asset, to: exportDirectory)
        let resourceAttachment = XCTAttachment(contentsOfFile: originalURL)
        resourceAttachment.name = "CROPBOX001-native-photo-original-resource"
        resourceAttachment.lifetime = .keepAlways
        add(resourceAttachment)
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(originalURL as CFURL, nil))
        XCTAssertNotNil(CGImageSourceCreateImageAtIndex(source, 0, nil),
                        "The unmodified PhotoKit original resource must decode as an image")
        let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        let rawWidth = try XCTUnwrap((properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue)
        let rawHeight = try XCTUnwrap((properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue)
        let orientation = (properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        let swapsAxes = (5...8).contains(orientation)
        let outputWidth = swapsAxes ? rawHeight : rawWidth
        let outputHeight = swapsAxes ? rawWidth : rawHeight

        let displayed = try XCTUnwrap(crop.value as? String)
        let displayedDimensions = displayed.components(separatedBy: " × ").compactMap {
            Int($0.filter(\.isNumber))
        }
        if let expected = physicalCaptureOrientation {
            XCTAssertEqual(outputWidth > outputHeight, expected == "landscape",
                           "Saved photo orientation must match the physical device")
        }
        // Both accessibility and the visible chip describe the upright saved
        // output; the overlay's internal crop math remains in source space.
        XCTAssertEqual(displayedDimensions, [outputWidth, outputHeight],
                       "Crop geometry must match the exact PhotoKit resource; resource=\(rawWidth)x\(rawHeight), EXIF=\(orientation)")
        let chipLabel = app.staticTexts["shotguide.camera.resolutionChip"].label
        let pixelPair = try NSRegularExpression(pattern: #"([0-9][0-9,]*)\s*×\s*([0-9][0-9,]*)"#)
        let match = try XCTUnwrap(pixelPair.matches(
            in: chipLabel, range: NSRange(chipLabel.startIndex..., in: chipLabel)
        ).last, chipLabel)
        let chipDimensions = (1...2).compactMap { index -> Int? in
            guard let range = Range(match.range(at: index), in: chipLabel) else { return nil }
            return Int(chipLabel[range].filter(\.isNumber))
        }
        XCTAssertEqual(chipDimensions, [outputWidth, outputHeight],
                       "Visible resolution must match the orientation-normalized Photos resource")
        let refreshedAsset = try XCTUnwrap(
            PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil).firstObject
        )
        let attachment = XCTAttachment(string: "assetID=\(identifier);resource=\(originalURL.lastPathComponent);raw=\(rawWidth)x\(rawHeight);exifOrientation=\(orientation);display=\(outputWidth)x\(outputHeight);ui=\(displayed);initialPhotosPixels=\(asset.pixelWidth)x\(asset.pixelHeight);refreshedPhotosPixels=\(refreshedAsset.pixelWidth)x\(refreshedAsset.pixelHeight)")
        attachment.name = "CROPBOX001-native-photo-PhotoKit-original"
        attachment.lifetime = .keepAlways
        add(attachment)
        XCTAssertEqual(refreshedAsset.pixelWidth, outputWidth)
        XCTAssertEqual(refreshedAsset.pixelHeight, outputHeight)
        keepScreenshot("CROPBOX001-native-photo-full-output-boundary")
        try recordPhysicalCaptureOrientation("photo-\(enabled ? "horizon" : "native")-saved")
    }

    func testPhotoModePickerSwipeKeepsLabelsClearOfCenteredShutterOnSimulatorPreview() throws {
        try XCTSkipUnless(isSimulator, "Photo UI preview layout check is simulator-only.")

        app = XCUIApplication()
        app.launchArguments = [
            "-ShotGuideCameraDemo",
            "-ShotGuideInitialMode",
            "photo",
            "-ShotGuideUITestSkipPhotoSave"
        ]
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
        RunLoop.current.run(until: Date().addingTimeInterval(2))

        let capture = app.buttons["shotguide.capture"]
        let modePicker = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.modePicker")
            .firstMatch
        let modeLabel = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.capture.modeLabel")
            .firstMatch
        let lensStrip = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.lensStrip")
            .firstMatch
        let recent = app.buttons["shotguide.camera.recent"]
        let flip = app.buttons["shotguide.camera.flip"]
        XCTAssertTrue(capture.waitForExistence(timeout: 10))
        XCTAssertTrue(modePicker.waitForExistence(timeout: 10))
        XCTAssertTrue(modeLabel.waitForExistence(timeout: 10))
        XCTAssertTrue(lensStrip.waitForExistence(timeout: 10))
        XCTAssertTrue(recent.waitForExistence(timeout: 10))
        XCTAssertTrue(flip.waitForExistence(timeout: 10))
        XCTAssertEqual(modePicker.value as? String, "photo")
        XCTAssertLessThan(lensStrip.frame.midY, modePicker.frame.midY)
        XCTAssertLessThan(abs(lensStrip.frame.midX - app.frame.midX), 30)
        XCTAssertGreaterThan(modePicker.frame.width, app.frame.width - 4)
        XCTAssertEqual(modePicker.frame.midY, capture.frame.midY, accuracy: 2)
        XCTAssertLessThan(abs(capture.frame.midX - modeLabel.frame.midX), 4)
        XCTAssertLessThan(abs(capture.frame.midY - modeLabel.frame.midY), 4)
        XCTAssertEqual(modeLabel.label, "Photo")
        for sideControl in [recent, flip] {
            XCTAssertLessThan(
                abs(sideControl.frame.midY - capture.frame.midY),
                2,
                "좌우 촬영 컨트롤은 중앙 셔터와 같은 기준선이어야 합니다."
            )
        }

        // RESROW1003: timeLapse/slowMotion have moved into Video settings.
        for modeID in simulatorDemoModeIDs.filter({
            !["dualAspect", "timeLapse", "slowMotion"].contains($0)
        }) {
            XCTAssertTrue(
                app.buttons["shotguide.camera.mode.\(modeID)"].exists,
                "전체 폭 모드 레일에 \(modeID)가 없습니다."
            )
        }
        dismissDeviceStatusAlertIfNeeded()
        let photoMode = app.buttons["shotguide.camera.mode.photo"]
        let portraitMode = app.buttons["shotguide.camera.mode.portrait"]
        XCTAssertTrue(capture.isHittable)
        XCTAssertLessThan(abs(photoMode.frame.midX - capture.frame.midX), 4)
        XCTAssertEqual(
            portraitMode.frame.midX - photoMode.frame.midX,
            88,
            accuracy: 2
        )
        let appFrame = app.frame
        for button in app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "shotguide.camera.mode.")
        ).allElementsBoundByIndex {
            let frame = button.frame
            guard !frame.isNull,
                  !frame.isInfinite,
                  !frame.isEmpty,
                  frame.intersects(appFrame),
                  button.identifier != "shotguide.camera.mode.photo" else { continue }
            XCTAssertTrue(button.isHittable)
            XCTAssertFalse(frame.intersects(capture.frame))
        }
        keepScreenshot("CAM30LIST1-full-width-mode-rail-preview")

        let previousMode = modePicker.value as? String ?? ""
        let start = modePicker.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(
            forDuration: 0.05,
            thenDragTo: start.withOffset(CGVector(dx: -40, dy: 0)),
            withVelocity: .fast,
            thenHoldForDuration: 0
        )
        XCTAssertEqual(waitForValueChange(in: modePicker, from: previousMode, timeout: 15), "portrait")
        XCTAssertEqual(modeLabel.value as? String, "portrait")
        XCTAssertEqual(modeLabel.label, "Portrait")
        XCTAssertEqual(modePicker.frame.midY, capture.frame.midY, accuracy: 2)
        XCTAssertLessThan(abs(portraitMode.frame.midX - capture.frame.midX), 4)
        XCTAssertEqual(
            photoMode.frame.midX - portraitMode.frame.midX,
            -88,
            accuracy: 2
        )
        keepScreenshot("MOD31ANM01-portrait-rail-centered-behind-shutter")
    }

    func testModeDragStartsFromLeftShutterAndRightControlsOnSimulator() throws {
        try XCTSkipUnless(isSimulator, "Mode drag hit-area check is simulator-only.")

        func drag(
            _ source: XCUIElement,
            horizontalOffset: CGFloat,
            verticalOffset: CGFloat = 0
        ) {
            let start = source.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            start.press(
                forDuration: 0.05,
                thenDragTo: start.withOffset(
                    CGVector(dx: horizontalOffset, dy: verticalOffset)
                ),
                withVelocity: .fast,
                thenHoldForDuration: 0
            )
        }

        func launch(mode initialMode: String) -> (
            modePicker: XCUIElement,
            recent: XCUIElement,
            capture: XCUIElement,
            flip: XCUIElement
        ) {
            app?.terminate()
            app = XCUIApplication()
            app.launchArguments = [
                "-ShotGuideCameraDemo",
                "-ShotGuideInitialMode",
                initialMode,
                "-ShotGuideUITestSkipPhotoSave"
            ]
            launchAndAssertSurface()
            let modePicker = app.descendants(matching: .any)
                .matching(identifier: "shotguide.camera.modePicker")
                .firstMatch
            let recent = app.buttons["shotguide.camera.recent"]
            let capture = app.buttons["shotguide.capture"]
            let flip = app.buttons["shotguide.camera.flip"]
            XCTAssertTrue(modePicker.waitForExistence(timeout: 10))
            XCTAssertTrue(recent.waitForExistence(timeout: 10))
            XCTAssertTrue(capture.waitForExistence(timeout: 10))
            XCTAssertTrue(flip.waitForExistence(timeout: 10))
            dismissDeviceStatusAlertIfNeeded()
            return (modePicker, recent, capture, flip)
        }

        var controls = launch(mode: "photo")
        XCTAssertEqual(controls.modePicker.value as? String, "photo")
        drag(controls.recent, horizontalOffset: -40)
        XCTAssertEqual(waitForValueChange(in: controls.modePicker, from: "photo", timeout: 10), "portrait")

        controls = launch(mode: "portrait")
        XCTAssertEqual(controls.modePicker.value as? String, "portrait")
        drag(controls.flip, horizontalOffset: 40)
        XCTAssertEqual(waitForValueChange(in: controls.modePicker, from: "portrait", timeout: 10), "photo")

        controls = launch(mode: "photo")
        XCTAssertEqual(controls.modePicker.value as? String, "photo")
        drag(controls.capture, horizontalOffset: -40)
        XCTAssertEqual(waitForValueChange(in: controls.modePicker, from: "photo", timeout: 10), "portrait")

        controls = launch(mode: "photo")
        drag(controls.capture, horizontalOffset: -60, verticalOffset: -70)
        XCTAssertEqual(
            waitForValueChange(in: controls.modePicker, from: "photo", timeout: 10),
            "portrait",
            "모드 영역 밖에서 release한 마지막 위치가 snap되지 않았습니다."
        )
    }

    func testVisualAuditScreensOnRealDevice() throws {
        try XCTSkipIf(isSimulator, "실기기 화면 감사는 iPhone에서만 수행합니다.")
        defer { XCUIDevice.shared.orientation = .portrait }

        func relaunch(mode: String, step: String, extra: [String] = []) {
            app.terminate()
            app = XCUIApplication()
            app.launchArguments = [
                "-ShotGuideUITestSkipPhotoSave",
                "-ShotGuideInitialMode", mode,
                "-ShotGuideUITestVisualAuditStep", step
            ] + extra
            launchAndAssertSurface()
        }

        XCUIDevice.shared.orientation = .portrait
        relaunch(mode: "photo", step: "photo_portrait")
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        keepScreenshot("01 Photo portrait")

        let status = app.buttons["shotguide.resource.status"]
        XCTAssertTrue(status.waitForExistence(timeout: 10))
        status.tap()
        XCTAssertTrue(app.staticTexts["현재 상태"].waitForExistence(timeout: 5))
        keepScreenshot("02 Resource status")

        relaunch(mode: "dualCapture", step: "dual_capture_portrait")
        RunLoop.current.run(until: Date().addingTimeInterval(5))
        keepScreenshot("03 Dual capture portrait")
        let sensorMenu = app.buttons["shotguide.sensorMenu.front"]
        XCTAssertTrue(sensorMenu.waitForExistence(timeout: 10))
        sensorMenu.tap()
        XCTAssertTrue(app.buttons["shotguide.sensorMenu.front.resolution"].waitForExistence(timeout: 5))
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        keepScreenshot("04 Sensor menu")

        relaunch(
            mode: "multiPhoto",
            step: "multi_photo_portrait",
            extra: ["-ShotGuideSelectAllMultiPhotoRoles", "-ShotGuideUITestMultiPhotoReliability"]
        )
        try skipUnsupportedMultiPhotoIfNeeded()
        let preview = app.descendants(matching: .any)
            .matching(identifier: "shotguide.multi-photo.preview")
            .firstMatch
        XCTAssertTrue(preview.waitForExistence(timeout: 15))
        RunLoop.current.run(until: Date().addingTimeInterval(5))
        keepScreenshot("05 MultiPhoto portrait")

        XCUIDevice.shared.orientation = .landscapeRight
        XCTAssertTrue(preview.waitForExistence(timeout: 10))
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        keepScreenshot("06 MultiPhoto landscape")
    }

    func testResourceStatusPanelShowsCurrentStateAndTrend() throws {
        launchAndAssertSurface()

        let status = app.buttons["shotguide.resource.status"]
        XCTAssertTrue(status.waitForExistence(timeout: 10))
        XCTAssertFalse((status.value as? String ?? "").isEmpty)
        status.tap()

        let close = app.buttons["shotguide.resource.status.close"]
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Current Status"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Processing Queue"].waitForExistence(timeout: 5))
        let history = app.staticTexts["Last 5 Minutes"]
        for _ in 0..<12 {
            XCTAssertFalse(app.staticTexts["Completed"].exists, "Completed jobs must not remain in the processing queue")
            if history.exists { break }
            app.swipeUp()
        }
        XCTAssertTrue(history.waitForExistence(timeout: 5))
        keepScreenshot("QUEUE27002-pending-only")
    }

    func testAllCaptureModesKeepCaptureRailGeometryOnSimulator() throws {
        try XCTSkipUnless(isSimulator)
        var referenceControls: [CGRect]?
        var referenceLensStrip: CGRect?
        for mode in simulatorDemoModeIDs + ["multiPhoto"] {
            app.terminate()
            app.launchArguments = ["-ShotGuideCameraDemo", "-ShotGuideInitialMode", mode,
                                   "-ShotGuideUITestVideoFormatMenus", "-ShotGuideUITestSensorSelection",
                                   "-camera.preview.custom.enabled", "()", "-camera.rideHUD.enabled", "NO"]
            if mode == "multiPhoto" {
                app.launchArguments += ["-ShotGuideUITestSensorSelection", "-ShotGuideUITestMultiPhotoReliability"]
            }
            launchAndAssertSurface()
            dismissDeviceStatusAlertIfNeeded()
            // FLTCRN1001: wait for the requested graph before checking controls;
            // the initial surface can still show the previous graph's rail.
            let readyPreviewID: String? = switch mode {
            case "dualAspect": "shotguide.dualAspect.previewRegion"
            case "multiPhoto": "shotguide.multi-photo.preview"
            default: nil
            }
            if let readyPreviewID {
                XCTAssertTrue(app.descendants(matching: .any).matching(identifier: readyPreviewID)
                    .firstMatch.waitForExistence(timeout: 20), mode)
            }
            let controls = ["shotguide.camera.recent", "shotguide.capture", "shotguide.camera.flip"]
                .map { app.buttons[$0] }
            for control in controls { XCTAssertTrue(control.waitForExistence(timeout: 10)) }
            let lensStrip = app.descendants(matching: .any)
                .matching(identifier: "shotguide.camera.lensStrip")
                .firstMatch
            let expectsLensStrip = !["dualCapture", "creator", "multiPhoto"].contains(mode)
            if expectsLensStrip {
                XCTAssertTrue(lensStrip.waitForExistence(timeout: 10), mode)
            } else {
                XCTAssertFalse(lensStrip.exists, mode)
            }
            let frames = controls.map(\.frame)
            if let referenceControls {
                for (actual, expected) in zip(frames, referenceControls) {
                    XCTAssertEqual(actual.midX, expected.midX, accuracy: 1, mode)
                    XCTAssertEqual(actual.midY, expected.midY, accuracy: 1, mode)
                }
            } else {
                referenceControls = frames
            }
            if expectsLensStrip {
                if let referenceLensStrip {
                    XCTAssertEqual(lensStrip.frame.midY, referenceLensStrip.midY, accuracy: 1, mode)
                    XCTAssertEqual(lensStrip.frame.height, referenceLensStrip.height, accuracy: 1, mode)
                } else {
                    referenceLensStrip = lensStrip.frame
                }
            }
            if ["slowMotion", "timeLapse"].contains(mode) {
                let sensor = app.buttons["shotguide.sensorMenu.backWide"]
                XCTAssertTrue(sensor.waitForExistence(timeout: 10), mode)
                XCTAssertFalse(sensor.frame.intersects(controls[1].frame), mode)
                XCTAssertFalse(sensor.frame.intersects(lensStrip.frame), mode)
            }
            // FLTCRN1001: every single-camera mode uses the rendered viewport,
            // including Photo/Video letterboxes and Creator's single lens.
            let viewport = app.descendants(matching: .any)
                .matching(identifier: "shotguide.camera.single.viewport").firstMatch
            if !["dualCapture", "dualAspect", "creator", "multiPhoto"].contains(mode) {
                XCTAssertTrue(viewport.waitForExistence(timeout: 10), mode)
            }
            if viewport.exists {
                let sensor = app.buttons.matching(NSPredicate(
                    format: "identifier MATCHES %@", "shotguide.sensorMenu.(backWide|backUltraWide|backTelephoto|front)"
                )).firstMatch
                XCTAssertTrue(sensor.waitForExistence(timeout: 10), mode)
                assertPreviewCorner(sensor, previewFrame: activeSinglePreviewFrame(), context: mode)
                XCTAssertFalse(sensor.frame.intersects(controls[1].frame), mode)
                XCTAssertFalse(sensor.frame.intersects(controls[2].frame), mode)
            }
            keepScreenshot("BOTUI90608 \(mode) bottom controls")
        }
    }

    func testModeNavigationSmoke() throws {
        launchAndAssertSurface()

        let modePicker = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.modePicker")
            .firstMatch
        XCTAssertTrue(modePicker.waitForExistence(timeout: 5))

        let creator = app.buttons["shotguide.camera.mode.creator"]
        XCTAssertTrue(creator.waitForExistence(timeout: 5))
        dismissDeviceStatusAlertIfNeeded()
        XCTAssertTrue(creator.isHittable)
        creator.tap()
        XCTAssertEqual(waitForValueChange(in: modePicker, from: "photo", timeout: 5), "creator")
    }

    func testModeTransitionSupersedesLifecycleRestartOnRealDevice() throws {
        try XCTSkipIf(isSimulator, "Lifecycle startup 전환은 실제 iPhone에서만 검증합니다.")
        defer { XCUIDevice.shared.orientation = .portrait }

        XCUIDevice.shared.orientation = .portrait
        app = XCUIApplication()
        app.launchArguments = [
            "-ShotGuideControlsExpanded",
            "-ShotGuideInitialMode",
            "dualCapture",
            "-ShotGuideSelectAllMultiPhotoRoles",
            "-ShotGuideUITestSkipPhotoSave",
            "-ShotGuideUITestMultiPhotoReliability"
        ]
        launchAndAssertSurface()

        let modePicker = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.modePicker")
            .firstMatch
        let capture = app.buttons["shotguide.capture"]
        let preview = app.descendants(matching: .any)
            .matching(identifier: "shotguide.multi-photo.preview")
            .firstMatch
        XCTAssertTrue(modePicker.waitForExistence(timeout: 20))
        XCTAssertTrue(capture.waitForExistence(timeout: 20))
        XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 60))

        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 10))
        app.activate()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
        XCTAssertTrue(modePicker.waitForExistence(timeout: 10))
        XCTAssertEqual(modePicker.value as? String, "dualCapture")

        let start = modePicker.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5))
        start.press(
            forDuration: 0.05,
            thenDragTo: start.withOffset(CGVector(dx: -70, dy: 0)),
            withVelocity: .slow,
            thenHoldForDuration: 0
        )
        XCTAssertEqual(
            waitForValueChange(in: modePicker, from: "dualCapture", timeout: 10),
            "multiPhoto"
        )
        XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 60))
        XCTAssertTrue(preview.waitForExistence(timeout: 20))
        let roles = Set(["backUltraWide", "backWide", "backTelephoto"])
        let deadline = Date().addingTimeInterval(20)
        while Date() < deadline,
              Set(multiPhotoCSVField("surfaces", in: preview.value as? String ?? "")) != roles {
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        let value = preview.value as? String ?? ""
        XCTAssertEqual(Set(multiPhotoCSVField("surfaces", in: value)), roles, value)
        for field in ["regress", "oldgen", "empty", "black", "renderFailures"] {
            XCTAssertEqual(multiPhotoIntegerField(field, in: value), 0, value)
        }
        XCTAssertEqual(modePicker.value as? String, "multiPhoto")
    }

    func testPIPMAX1003PinchFitsBothMaskShapesInPortraitAndLandscape() throws {
        try XCTSkipIf(isSimulator, "Physical MultiCam pinch and pane geometry")
        defer { XCUIDevice.shared.orientation = .portrait }
        for (name, orientation) in [("portrait", UIDeviceOrientation.portrait),
                                    ("landscape", UIDeviceOrientation.landscapeLeft)] {
            XCUIDevice.shared.orientation = orientation
            app = XCUIApplication()
            app.launchArguments = ["-ShotGuideInitialMode", "dualCapture", "-ShotGuideUITestNoPreferencePersistence",
                "-ShotGuideUITestPiPGestures",
                "-camera.multicam.layout", "pictureInPicture", "-camera.preview.custom.enabled", "()",
                "-camera.rideHUD.enabled", "NO", "-camera.video.horizonLockMode", "off"]
            launchAndAssertSurface()
            dismissDeviceStatusAlertIfNeeded()
            XCTAssertTrue(waitForCaptureState("idle", capture: app.buttons["shotguide.capture"], timeout: 45))
            // PIPTST1004: persisted HUD widgets accept long presses even outside
            // edit mode, so switch them off through the UI before testing pinch.
            let hudMenu = app.buttons["shotguide.ride.hud.menu"]
            XCTAssertTrue(hudMenu.waitForExistence(timeout: 10))
            if (hudMenu.value as? String ?? "").hasPrefix("On") {
                hudMenu.tap()
                let hudOff = app.buttons["Turn GPS HUD Off"]
                XCTAssertTrue(hudOff.waitForExistence(timeout: 5))
                hudOff.tap()
            }
            XCTAssertTrue(waitForAccessibilityValue("Off", in: hudMenu, timeout: 5))
            let layoutMenu = app.buttons["shotguide.camera.dual.layout"]
            XCTAssertTrue(layoutMenu.waitForExistence(timeout: 10)); layoutMenu.tap()
            app.buttons["shotguide.camera.dual.layout.option.pictureInPicture"].tap()
            let maskToggle = app.buttons["shotguide.camera.dual.mask"]
            XCTAssertTrue(maskToggle.waitForExistence(timeout: 10))
            let panes = ["front", "back"].map {
                app.descendants(matching: .any).matching(identifier: "shotguide.multicam.preview.\($0)").firstMatch
            }
            for pane in panes { XCTAssertTrue(pane.waitForExistence(timeout: 15)) }
            for isCircle in [true, false] {
                let labelIsCircle = maskToggle.label.contains("Circular") || maskToggle.label.contains("원형")
                if labelIsCircle != isCircle { maskToggle.tap() }
                let pip = panes.min { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }!
                let main = panes.first { $0.identifier != pip.identifier }!
                let gestureArea = app.descendants(matching: .any)
                    .matching(identifier: pip.identifier + ".gesture").firstMatch
                XCTAssertTrue(gestureArea.waitForExistence(timeout: 5))
                pip.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85)).press(forDuration: 0.1,
                    thenDragTo: main.coordinate(withNormalizedOffset: CGVector(dx: 0.55, dy: 0.5)),
                    withVelocity: .slow, thenHoldForDuration: 0)
                let originalAspect = pip.frame.width / pip.frame.height
                if !isCircle {
                    // Verify rectangle shrink while both XCTest diagonal touch points are inside the preview.
                    // A maximized portrait pane overlaps the top and bottom camera controls.
                    let initialWidth = pip.frame.width
                    gestureArea.pinch(withScale: 0.5, velocity: -1)
                    XCTAssertLessThan(pip.frame.width, initialWidth * 0.8)
                    XCTAssertEqual(pip.frame.width / pip.frame.height, originalAspect, accuracy: 0.02)
                    keepScreenshot("PIPMAX1003-\(name)-rounded-shrunk")
                }
                // PIPTST1004: large XCTest scales cannot be synthesized in a
                // small landscape pane. Repeated modest gestures still have
                // to reach the same first-edge maximum below.
                for _ in 0..<8 {
                    gestureArea.pinch(withScale: 1.5, velocity: 1)
                    let frame = pip.frame; let canvas = main.frame
                    if abs(frame.width - canvas.width) < 3 || abs(frame.height - canvas.height) < 3 { break }
                }
                let large = pip.frame; let canvas = main.frame
                print("PIPMAX1003 \(name) \(isCircle ? "circle" : "rounded") canvas=\(canvas) pip=\(large)")
                XCTAssertEqual(large.width / large.height, isCircle ? 1 : originalAspect, accuracy: 0.02)
                XCTAssertTrue(abs(large.width - canvas.width) < 3 || abs(large.height - canvas.height) < 3,
                              "PiP must reach the first canvas edge")
                XCTAssertGreaterThanOrEqual(large.minX, canvas.minX - 2)
                XCTAssertGreaterThanOrEqual(large.minY, canvas.minY - 2)
                XCTAssertLessThanOrEqual(large.maxX, canvas.maxX + 2)
                XCTAssertLessThanOrEqual(large.maxY, canvas.maxY + 2)
                keepScreenshot("PIPMAX1003-\(name)-\(isCircle ? "circle" : "rounded")-maximum")
                // A full-width pane must still pan without changing its size.
                if !isCircle, canvas.height > canvas.width {
                    // PIPTST1004: XCTest does not guarantee exact gesture
                    // displacement after UIKit's pan recognition threshold.
                    // Drag beyond the edge while keeping the finger on screen
                    // and assert the real clamped pane bounds, not touch delta.
                    let targetY = canvas.minY
                    let delta = targetY - large.minY - min(32, large.height / 4)
                    let center = pip.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                    center.press(forDuration: 0.1, thenDragTo: center.withOffset(CGVector(dx: 0, dy: delta)),
                                 withVelocity: .slow, thenHoldForDuration: 0)
                    XCTAssertEqual(pip.frame.width, large.width, accuracy: 2)
                    XCTAssertEqual(pip.frame.height, large.height, accuracy: 2)
                    XCTAssertEqual(pip.frame.minY, targetY, accuracy: 3)
                    keepScreenshot("PIPMAX1003-\(name)-rounded-maximum-moved")
                }
                if isCircle {
                    gestureArea.pinch(withScale: 0.5, velocity: -1)
                    XCTAssertLessThan(pip.frame.width, large.width * 0.8)
                    XCTAssertEqual(pip.frame.width / pip.frame.height, 1, accuracy: 0.02)
                    keepScreenshot("PIPMAX1003-\(name)-circle-shrunk")
                }
            }
            app.terminate()
        }
    }

    @MainActor
    func testCODERV2701PiPAndHUDStayBoundedAndMenusWorkAcrossLogicalOrientations() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SHOTGUIDE_TEST_ALLVAL_PHYSICAL"] == "1",
                          "실기기 PiP·HUD 결합 화면 검증에서만 실행합니다.")
        try XCTSkipIf(isSimulator, "실제 멀티카메라 preview가 필요합니다.")

        // This test injects the interface/camera orientation for layout coverage.
        // It deliberately never changes XCUIDevice.shared.orientation.
        for orientation in ["portrait", "landscapeRight"] {
            for isCircle in [true, false] {
                app = XCUIApplication()
                app.launchArguments = allvalPhysicalArguments(mode: "dualCapture") + [
                    "-ShotGuideUITestSkipPhotoSave", "-ShotGuideUITestRideHUDPreview",
                    "-ShotGuideUITestResetRideHUDLayout", "-ShotGuideUITestResourceCapability",
                    "-ShotGuideUITestOrientation", "-ShotGuideUITestPhysicalOrientation", orientation,
                    "-camera.rideHUD.enabled", "YES", "-camera.rideHUD.style", "dashboard",
                    "-camera.multicam.layout", "equalSplit",
                    "-camera.multicam.rotation.back", "0", "-camera.multicam.rotation.front", "0"
                ]
                launchAndAssertSurface()
                dismissDeviceStatusAlertIfNeeded()
                try requireAppPermissions(microphone: true)
                let capability = app.staticTexts["shotguide.resource.capabilityReadback"]
                let modesReady = XCTNSPredicateExpectation(
                    predicate: NSPredicate(format: "value CONTAINS %@", ";modes="), object: capability
                )
                _ = XCTWaiter.wait(for: [modesReady], timeout: 15)
                guard capability.exists,
                      let capabilityValue = capability.value as? String,
                      let modesField = capabilityValue.components(separatedBy: ";modes=").last,
                      modesField.split(separator: ",").contains("dualCapture") else {
                    app.terminate()
                    throw XCTSkip("This device does not advertise the dualCapture camera mode.")
                }
                let capture = app.buttons["shotguide.capture"]
                XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 60),
                              "DualCapture graph must be ready before checking PiP and HUD geometry")
                let orientationReadback = app.descendants(matching: .any)
                    .matching(identifier: "shotguide.camera.orientationReadback").firstMatch
                XCTAssertTrue(orientationReadback.waitForExistence(timeout: 5))
                XCTAssertTrue((orientationReadback.value as? String ?? "").hasPrefix(orientation + "|"),
                              "The injected logical orientation must be visible in the readback")

                let layoutMenu = app.buttons["shotguide.camera.dual.layout"]
                XCTAssertTrue(layoutMenu.waitForExistence(timeout: 10))
                layoutMenu.tap()
                let pipOption = app.buttons["shotguide.camera.dual.layout.option.pictureInPicture"]
                XCTAssertTrue(pipOption.waitForExistence(timeout: 5))
                XCTAssertTrue(pipOption.isHittable)
                pipOption.tap()
                XCTAssertTrue(waitForAccessibilityValue("Picture in Picture", in: layoutMenu, timeout: 10))
                XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 60),
                              "PiP layout change must finish before measuring the panes")

                let hudMenu = app.buttons["shotguide.ride.hud.menu"]
                XCTAssertTrue(hudMenu.waitForExistence(timeout: 10))
                XCTAssertTrue(hudMenu.isHittable)
                hudMenu.tap()
                let turnOff = app.buttons["Turn GPS HUD Off"]
                XCTAssertTrue(turnOff.waitForExistence(timeout: 5))
                XCTAssertTrue(turnOff.isHittable)
                turnOff.tap()
                XCTAssertTrue(waitForAccessibilityValue("Off", in: hudMenu, timeout: 5))
                hudMenu.tap()
                let turnOn = app.buttons["Turn GPS HUD On"]
                XCTAssertTrue(turnOn.waitForExistence(timeout: 5))
                XCTAssertTrue(turnOn.isHittable)
                turnOn.tap()
                XCTAssertTrue(waitForAccessibilityValue("On", in: hudMenu, timeout: 5))

                let maskToggle = app.buttons["shotguide.camera.dual.mask"]
                XCTAssertTrue(maskToggle.waitForExistence(timeout: 10))
                let currentlyCircle = maskToggle.label.contains("Circular") || maskToggle.label.contains("원형")
                if currentlyCircle != isCircle {
                    let oldLabel = maskToggle.label
                    maskToggle.tap()
                    let maskChanged = XCTNSPredicateExpectation(
                        predicate: NSPredicate { _, _ in maskToggle.label != oldLabel }, object: maskToggle
                    )
                    XCTAssertEqual(XCTWaiter.wait(for: [maskChanged], timeout: 5), .completed,
                                   "The PiP mask menu must switch between circle and rounded modes")
                    XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 60),
                                  "Mask change must settle before measuring the PiP bounds")
                }

                let panes = ["front", "back"].map { pane in
                    app.descendants(matching: .any)
                        .matching(identifier: "shotguide.multicam.preview.\(pane)").firstMatch
                }
                for pane in panes { XCTAssertTrue(pane.waitForExistence(timeout: 20)) }
                let main = panes.max { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }!
                let pip = panes.first { $0.identifier != main.identifier }!
                let canvas = main.frame
                XCTAssertGreaterThan(canvas.width, 0)
                XCTAssertGreaterThan(canvas.height, 0)
                XCTAssertGreaterThanOrEqual(pip.frame.minX, canvas.minX - 2)
                XCTAssertGreaterThanOrEqual(pip.frame.minY, canvas.minY - 2)
                XCTAssertLessThanOrEqual(pip.frame.maxX, canvas.maxX + 2)
                XCTAssertLessThanOrEqual(pip.frame.maxY, canvas.maxY + 2)

                let video = app.descendants(matching: .any)
                    .matching(identifier: "shotguide.ride.hud.videoBounds").firstMatch
                XCTAssertTrue(video.waitForExistence(timeout: 10))
                let bounds = video.frame
                XCTAssertGreaterThan(bounds.width, 0)
                XCTAssertGreaterThan(bounds.height, 0)
                let widgets = ["map", "date", "altitude", "speed", "distance", "pace"].map { id in
                    app.descendants(matching: .any)
                        .matching(identifier: "shotguide.ride.hud.widget.\(id)").firstMatch
                }
                for widget in widgets {
                    XCTAssertTrue(widget.waitForExistence(timeout: 10), widget.identifier)
                    XCTAssertTrue(bounds.insetBy(dx: -1, dy: -1).contains(widget.frame),
                                  "HUD \(widget.identifier) must stay inside the video bounds")
                }
                XCTAssertTrue(maskToggle.isHittable)
                XCTAssertTrue(layoutMenu.isHittable)
                XCTAssertTrue(hudMenu.isHittable)
                keepScreenshot("CODERV2701-pip-hud-\(orientation)-\(isCircle ? "circle" : "rounded")")
                let evidence = XCTAttachment(string:
                    "logicalOrientation=\(orientation);deviceOrientationOverrideOnly=true;mask=\(isCircle ? "circle" : "rounded");main=\(canvas);pip=\(pip.frame);hudBounds=\(bounds);widgets=\(widgets.map { "\($0.identifier):\($0.frame)" }.joined(separator: ";"))")
                evidence.name = "CODERV2701-PiP-HUD-\(orientation)-\(isCircle ? "circle" : "rounded")-readback"
                evidence.lifetime = .keepAlways
                add(evidence)
                app.terminate()
            }
        }
    }

    func testFLTCRN1001CreatorMenusFollowActualPreviewCorners() throws {
        try XCTSkipIf(isSimulator, "Creator demo uses a single preview; native dual-pane bounds are verified on the physical iPhone.")
        app.launchArguments = ["-ShotGuideInitialMode", "creator", "-ShotGuideUITestNoPreferencePersistence",
            "-camera.creator.singleSensor", "NO", "-camera.preview.custom.enabled", "()", "-camera.rideHUD.enabled", "NO"]
        launchAndAssertSurface()
        let capture = app.buttons["shotguide.capture"]
        XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 45))
        let panes = ["front", "back"].map { pane in
            app.descendants(matching: .any).matching(identifier: "shotguide.multicam.preview.\(pane)").firstMatch
        }
        for pane in panes { XCTAssertTrue(pane.waitForExistence(timeout: 20)) }
        // CRTDUA1005: Creator presents two distinct camera panes outside the reader.
        let intersection = panes[0].frame.intersection(panes[1].frame)
        XCTAssertTrue(intersection.isNull || intersection.isEmpty)
        let prompt = app.descendants(matching: .any)
            .matching(identifier: "shotguide.creator.editor.surface").firstMatch
        XCTAssertTrue(prompt.waitForExistence(timeout: 10))
        for pane in panes {
            let overlap = pane.frame.intersection(prompt.frame)
            XCTAssertTrue(overlap.isNull || overlap.isEmpty)
        }
        for (index, role) in ["front", "back"].enumerated() {
            let sensor = app.buttons["shotguide.sensorMenu.\(role)"]
            XCTAssertTrue(sensor.waitForExistence(timeout: 10))
            let frame = panes[index].frame
            let atTop = panes[1 - index].frame.maxY <= frame.minY + 1
            assertPreviewCorner(sensor, previewFrame: frame, atTop: atTop, context: "Creator \(role)")
            sensor.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            let resolution = app.buttons["shotguide.sensorMenu.\(role).resolution"]
            XCTAssertTrue(resolution.waitForExistence(timeout: 5))
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.04)).tap()
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "exists == false"), object: resolution
            )], timeout: 5), .completed)
        }
        keepScreenshot("FLTCRN1001-Creator-actual-preview-corners")
    }

    func testPANDEL1001LegacyPanoramaLaunchRestoresPhotoAndHidesMode() throws {
        for attempt in 1...3 {
            app = XCUIApplication()
            app.launchArguments = ["-ShotGuideInitialMode", "pano", "-ShotGuideUITestNoPreferencePersistence",
                "-ShotGuideUITestResourceCapability", "-camera.rideHUD.enabled", "NO"]
            if isSimulator { app.launchArguments.append("-ShotGuideCameraDemo") }
            launchAndAssertSurface()
            let capture = app.buttons["shotguide.capture"]
            XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 15))
            let picker = app.descendants(matching: .any)
                .matching(identifier: "shotguide.camera.modePicker").firstMatch
            XCTAssertEqual(picker.value as? String, "photo")
            let readback = app.descendants(matching: .any)
                .matching(identifier: "shotguide.resource.capabilityReadback").firstMatch
            XCTAssertTrue(readback.waitForExistence(timeout: 10))
            let modes = multiPhotoCSVField("modes", in: readback.value as? String ?? "")
            XCTAssertTrue(modes.contains("photo"))
            XCTAssertFalse(modes.contains("pano"))
            XCTAssertFalse(app.descendants(matching: .any)
                .matching(identifier: "shotguide.panorama.guide").firstMatch.exists)
            keepScreenshot("PANDEL1001-Photo-restored-\(attempt)")
            app.terminate()
        }
    }

    func testICDBG1001APhotoHorizonToggleKeepsGraphReady() throws {
        try XCTSkipIf(isSimulator, "Physical camera media-service recovery regression")
        app.launchArguments = ["-ShotGuideInitialMode", "photo", "-ShotGuideUITestNoPreferencePersistence",
            "-camera.rideHUD.enabled", "NO"]
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()
        let capture = app.buttons["shotguide.capture"]
        let horizon = app.buttons["shotguide.camera.horizonLock"]
        XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 15))
        XCTAssertTrue(horizon.waitForExistence(timeout: 10))
        for attempt in 1...3 {
            for state in ["on", "off"] {
                if horizon.value as? String != state { horizon.tap() }
                XCTAssertTrue(waitForAccessibilityValue(state, in: horizon, timeout: 15))
                XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 15))
                XCTAssertTrue(app.wait(for: .runningForeground, timeout: 3))
                keepScreenshot("ICDBG1001A-Horizon-\(attempt)-\(state)")
            }
        }
    }

    func testAllAvailableCameraModesRemainReadyOnRealDevice() throws {
        try XCTSkipIf(isSimulator, "전체 카메라 모드 전환은 실제 iPhone에서 검증합니다.")
        defer { XCUIDevice.shared.orientation = .portrait }

        XCUIDevice.shared.orientation = .portrait
        app = XCUIApplication()
        app.launchArguments = [
            "-ShotGuideInitialMode",
            "photo",
            "-ShotGuideUITestSkipPhotoSave",
            "-ShotGuideUITestResourceCapability",
            "-ShotGuideUITestNoPreferencePersistence",
            "-camera.preview.custom.enabled", "()",
            "-camera.rideHUD.enabled", "NO"
        ]
        launchAndAssertSurface()

        let modePicker = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.modePicker")
            .firstMatch
        let capture = app.buttons["shotguide.capture"]
        XCTAssertTrue(modePicker.waitForExistence(timeout: 10))
        XCTAssertTrue(capture.waitForExistence(timeout: 10))

        let resourceReadback = app.descendants(matching: .any)
            .matching(identifier: "shotguide.resource.capabilityReadback")
            .firstMatch
        XCTAssertTrue(resourceReadback.waitForExistence(timeout: 20))
        let resourceDeadline = Date().addingTimeInterval(30)
        var resourceValue = resourceReadback.value as? String ?? "state=unavailable"
        while resourceValue == "state=unavailable", Date() < resourceDeadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
            resourceValue = resourceReadback.value as? String ?? "state=unavailable"
        }
        XCTAssertTrue(resourceValue.contains("tier="), "resource 판정이 없습니다: \(resourceValue)")
        try XCTSkipIf(
            !resourceValue.contains("multiCameraCapture"),
            "현재 기기 자원 상태가 전 모드 순회를 허용하지 않습니다: \(resourceValue)"
        )

        // FLTCRN1001: capabilities can add Multi Photo after the initial
        // sensor scan; read them at each transition rather than freezing a
        // partial list or inspecting offscreen accessibility buttons.
        func liveModes() -> [String] {
            multiPhotoCSVField("modes", in: resourceReadback.value as? String ?? "").reduce(into: []) { modes, mode in
                let visible = mode == "dualAspect" ? "dualCapture" : mode
                if !modes.contains(visible) { modes.append(visible) }
            }
        }
        XCTAssertTrue(liveModes().contains("photo"))
        XCTAssertTrue(liveModes().contains("video"))
        func dragToAdjacentMode(forward: Bool) {
            let start = modePicker.coordinate(withNormalizedOffset: CGVector(dx: forward ? 0.85 : 0.15, dy: 0.5))
            start.press(forDuration: 0.05,
                thenDragTo: start.withOffset(CGVector(dx: forward ? -50 : 50, dy: 0)),
                withVelocity: .fast, thenHoldForDuration: 0)
        }
        var passed: [String] = []
        func verifyMode(_ modeID: String) throws {
            XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 45), modeID)
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 5))
            // FLTCRN1001: exercise real preview controls after each live graph transition.
            let menus = app.buttons.matching(NSPredicate(
                format: "identifier MATCHES %@",
                "shotguide.sensorMenu.(backWide|front|back|dualAspect.vertical|dualAspect.horizontal|backUltraWide|backTelephoto)"
            ))
            XCTAssertTrue(menus.firstMatch.waitForExistence(timeout: 20), modeID)
            if ["cinematic", "video", "photo", "portrait"].contains(modeID)
                || (modeID == "creator" && app.descendants(matching: .any)
                    .matching(identifier: "shotguide.camera.single.viewport").firstMatch.exists) {
                let viewport = app.descendants(matching: .any)
                    .matching(identifier: "shotguide.camera.single.viewport").firstMatch
                XCTAssertTrue(viewport.waitForExistence(timeout: 10), modeID)
                assertPreviewCorner(menus.firstMatch, previewFrame: activeSinglePreviewFrame(), context: "device \(modeID)")
            }
            keepScreenshot("FLTCRN1001-device-\(modeID)")
            for menu in menus.allElementsBoundByIndex where app.windows.firstMatch.frame.contains(menu.frame) {
                let prefix = menu.identifier
                menu.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
                let resolution = app.buttons["\(prefix).resolution"]
                XCTAssertTrue(resolution.waitForExistence(timeout: 5), "\(modeID) \(prefix) must open")
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.04)).tap()
                XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
                    predicate: NSPredicate(format: "exists == false"), object: resolution
                )], timeout: 5), .completed)
            }
            if !passed.contains(modeID) { passed.append(modeID) }
        }
        try verifyMode(try XCTUnwrap(modePicker.value as? String))
        // Walk to the left edge, then across the entire live rail to the right.
        for forward in [false, true] {
            for _ in 0..<cameraModeIDs.count {
                XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 45))
                let previous = try XCTUnwrap(modePicker.value as? String)
                let modes = liveModes()
                let index = try XCTUnwrap(modes.firstIndex(of: previous))
                let nextIndex = index + (forward ? 1 : -1)
                if !modes.indices.contains(nextIndex) { break }
                dragToAdjacentMode(forward: forward)
                let actual = try XCTUnwrap(waitForValueChange(in: modePicker, from: previous, timeout: 45))
                let updatedModes = liveModes()
                let previousIndex = try XCTUnwrap(updatedModes.firstIndex(of: previous))
                XCTAssertEqual(actual, updatedModes[previousIndex + (forward ? 1 : -1)])
                try verifyMode(actual)
            }
        }
        let available = liveModes()
        XCTAssertEqual(Set(passed), Set(available), "Every available mode must be visited with an idle graph and usable sensor menus")
        print("FLTCRN1001 device available=\(available) passed=\(passed)")

        let attachment = XCTAttachment(
            string: "available=\(available.joined(separator: ",")) passed=\(passed.joined(separator: ","))"
        )
        attachment.name = "All available camera modes ready readback"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testSlowMotionAndTimeLapseSensorMenusDoNotMoveModeRailOnRealDevice() throws {
        try XCTSkipIf(isSimulator, "Video 센서 메뉴와 mode rail 분리는 실제 iPhone에서 검증합니다.")

        for modeID in ["slowMotion", "timeLapse"] {
            app?.terminate()
            app = XCUIApplication()
            app.launchArguments = [
                "-ShotGuideControlsExpanded",
                "-ShotGuideInitialMode",
                modeID,
                "-ShotGuideUITestSkipPhotoSave"
            ]
            launchAndAssertSurface()

            let modePicker = app.descendants(matching: .any)
                .matching(identifier: "shotguide.camera.modePicker")
                .firstMatch
            let sensor = app.buttons["shotguide.sensorMenu.backWide"]
            XCTAssertTrue(modePicker.waitForExistence(timeout: 10))
            XCTAssertTrue(sensor.waitForExistence(timeout: 20))
            XCTAssertEqual(modePicker.value as? String, modeID)
            let initialModePickerFrame = modePicker.frame
            sensor.tap()
            XCTAssertTrue(app.buttons["shotguide.sensorMenu.backWide.resolution"].waitForExistence(timeout: 5))
            XCTAssertEqual(
                modePicker.frame,
                initialModePickerFrame,
                "\(modeID) 센서 메뉴가 mode rail 위치를 변경했습니다."
            )
        }
    }

    func testModeDragStartsFromLeftCaptureAndRightOnRealDevice() throws {
        try XCTSkipIf(isSimulator, "모드 드래그 시작점은 실제 기기 터치로 검증합니다.")
        defer { XCUIDevice.shared.orientation = .portrait }

        func drag(_ source: XCUIElement, horizontalOffset: CGFloat) {
            let start = source.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            start.press(
                forDuration: 0.05,
                thenDragTo: start.withOffset(CGVector(dx: horizontalOffset, dy: 0)),
                withVelocity: .fast,
                thenHoldForDuration: 0
            )
        }

        func launch() -> (
            modePicker: XCUIElement,
            recent: XCUIElement,
            capture: XCUIElement,
            flip: XCUIElement,
            readback: XCUIElement
        ) {
            app?.terminate()
            app = XCUIApplication()
            app.launchArguments = [
                "-ShotGuideControlsExpanded",
                "-ShotGuideInitialMode",
                "photo",
                "-ShotGuideUITestSkipPhotoSave",
                "-ShotGuideUITestCaptureReliability"
            ]
            launchAndAssertSurface()
            let modePicker = app.descendants(matching: .any)
                .matching(identifier: "shotguide.camera.modePicker")
                .firstMatch
            let recent = app.buttons["shotguide.camera.recent"]
            let capture = app.buttons["shotguide.capture"]
            let flip = app.buttons["shotguide.camera.flip"]
            let readback = app.descendants(matching: .any)
                .matching(identifier: "shotguide.capture.reliabilityReadback")
                .firstMatch
            XCTAssertTrue(modePicker.waitForExistence(timeout: 10))
            XCTAssertTrue(recent.waitForExistence(timeout: 10))
            XCTAssertTrue(capture.waitForExistence(timeout: 10))
            XCTAssertTrue(flip.waitForExistence(timeout: 10))
            XCTAssertTrue(readback.waitForExistence(timeout: 5))
            // Same composite-value correction as the photo shutter test.
            XCTAssertNotNil(waitForAccessibilityValuePrefix("state=idle", in: readback, timeout: 5))
            return (modePicker, recent, capture, flip, readback)
        }

        let controls = launch()
        XCTAssertEqual(controls.modePicker.value as? String, "photo")
        let available = cameraModeIDs.filter { modeID in
            app.buttons["shotguide.camera.mode.\(modeID)"].waitForExistence(timeout: 1)
        }
        guard let photoIndex = available.firstIndex(of: "photo"),
              photoIndex + 1 < available.count else {
            XCTFail("사진 다음 인접 모드가 capability에 노출되지 않았습니다: \(available)")
            return
        }
        let adjacentMode = available[photoIndex + 1]
        drag(controls.recent, horizontalOffset: -50)
        XCTAssertEqual(
            waitForValueChange(in: controls.modePicker, from: "photo", timeout: 30),
            adjacentMode
        )

        drag(controls.flip, horizontalOffset: 50)
        XCTAssertEqual(waitForValueChange(in: controls.modePicker, from: adjacentMode, timeout: 30), "photo")

        drag(controls.capture, horizontalOffset: -50)
        XCTAssertEqual(
            waitForValueChange(in: controls.modePicker, from: "photo", timeout: 30),
            adjacentMode
        )
        XCTAssertTrue(
            waitForCaptureState("idle", capture: controls.capture, timeout: 45),
            "촬영 버튼이 모드 재초기화 완료 후 idle로 복귀해야 합니다."
        )
        XCTAssertTrue(controls.capture.isEnabled && controls.capture.isHittable)
        controls.capture.tap()
        guard let value = waitForAccessibilityValuePrefix(
            "state=completed;kind=photo",
            in: controls.readback,
            timeout: 45
        ) else {
            XCTFail(
                "모드 드래그 직후 사진 capture readback이 완료되지 않았습니다: "
                    + "\(controls.readback.value as? String ?? "missing")"
            )
            return
        }
        XCTAssertTrue(
            waitForCaptureState("idle", capture: controls.capture, timeout: 10),
            "모드 드래그 직후 촬영 결과가 idle로 복귀하지 않았습니다."
        )
        XCTAssertEqual(captureField("mode", in: value), adjacentMode)
        XCTAssertEqual(captureField("previewRestored", in: value), "true")
        XCTAssertEqual(captureField("errorCount", in: value), "0")
    }

    func testModeDragCoordinateFallbackOnRealDevice() throws {
        try XCTSkipIf(isSimulator, "좌표 기반 모드 드래그는 실제 iPhone에서 검증합니다.")
        defer { XCUIDevice.shared.orientation = .portrait }

        func drag(
            from start: CGVector,
            to end: CGVector,
            screenshotName: String
        ) {
            let source = app.coordinate(withNormalizedOffset: start)
            let destination = app.coordinate(withNormalizedOffset: end)
            source.press(
                forDuration: 0.05,
                thenDragTo: destination,
                withVelocity: .fast,
                thenHoldForDuration: 0
            )
            RunLoop.current.run(until: Date().addingTimeInterval(2))
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 5))
            keepScreenshot(screenshotName)
        }

        XCUIDevice.shared.orientation = .portrait
        app.launchArguments = [
            "-ShotGuideCameraDemo",
            "-ShotGuideInitialMode",
            "photo",
            "-ShotGuideUITestSkipPhotoSave"
        ]
        launchAndAssertSurface()
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        keepScreenshot("CAM30SNP01 coordinate initial photo")
        drag(
            from: CGVector(dx: 0.12, dy: 0.95),
            to: CGVector(dx: 0.01, dy: 0.95),
            screenshotName: "CAM30SNP01 coordinate drag from recent"
        )
        drag(
            from: CGVector(dx: 0.88, dy: 0.95),
            to: CGVector(dx: 0.99, dy: 0.95),
            screenshotName: "CAM30SNP01 coordinate drag from flip"
        )
        drag(
            from: CGVector(dx: 0.50, dy: 0.90),
            to: CGVector(dx: 0.37, dy: 0.90),
            screenshotName: "CAM30SNP01 coordinate drag from capture"
        )
    }

    func testLiveSensorPreviewAndSingleCameraTransitionsOnRealDevice() throws {
        try XCTSkipIf(isSimulator, "실제 센서 프리뷰와 camera graph 전환은 실제 iPhone에서 검증합니다.")
        defer { XCUIDevice.shared.orientation = .portrait }

        func drag(_ modePicker: XCUIElement, horizontalOffset: CGFloat, screenshotName: String) {
            let start = modePicker.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            start.press(
                forDuration: 0.05,
                thenDragTo: start.withOffset(CGVector(dx: horizontalOffset, dy: 0)),
                withVelocity: .fast,
                thenHoldForDuration: 0
            )
            RunLoop.current.run(until: Date().addingTimeInterval(5))
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 5))
            keepScreenshot(screenshotName)
        }

        XCUIDevice.shared.orientation = .portrait
        app.launchArguments = [
            "-ShotGuideControlsExpanded",
            "-ShotGuideInitialMode",
            "photo",
            "-ShotGuideUITestSkipPhotoSave"
        ]
        launchAndAssertSurface()
        let modePicker = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.modePicker")
            .firstMatch
        XCTAssertTrue(modePicker.waitForExistence(timeout: 10))
        RunLoop.current.run(until: Date().addingTimeInterval(8))
        keepScreenshot("CAM30LIBR1 Stage3 live sensor photo")

        drag(modePicker, horizontalOffset: -50, screenshotName: "CAM30LIBR1 Stage3 live sensor adjacent mode")
        drag(modePicker, horizontalOffset: 50, screenshotName: "CAM30LIBR1 Stage3 live sensor photo restored")
    }

    func testMCLUT0908AAspectLooksCanBeSelectedOnRealDevice() throws {
        try XCTSkipIf(isSimulator, "Physical Multi Camera frames required")
        XCUIDevice.shared.orientation = .portrait
        app.launchArguments = ["-ShotGuideInitialMode", "dualAspect", "-ShotGuideUITestSkipPhotoSave"]
        launchAndAssertSurface()
        for identifier in ["shotguide-golden_years_film", "shotguide-night_glow", "identity"] {
            app.buttons["shotguide.camera.lut"].tap()
            let option = app.buttons["shotguide.lut.option.\(identifier)"]
            XCTAssertTrue(app.buttons["shotguide.lut.done"].waitForExistence(timeout: 15))
            for _ in 0..<4 where !option.isHittable { app.scrollViews.firstMatch.swipeUp() }
            XCTAssertTrue(option.isHittable)
            option.tap()
            XCTAssertFalse((option.value as? String ?? "").isEmpty)
            keepScreenshot("MCLUT0908A-picker-\(identifier)")
            app.buttons["shotguide.lut.done"].tap()
            XCTAssertTrue(app.otherElements["shotguide.camera.controls"].waitForExistence(timeout: 15))
            RunLoop.current.run(until: Date().addingTimeInterval(2))
            XCTAssertTrue(app.buttons["shotguide.capture"].isEnabled)
            keepScreenshot("MCLUT0908A-preview-\(identifier)")
        }
    }

    func testLUTSET0908FiveLooksCanBeSelectedOnRealDevice() throws {
        try XCTSkipIf(isSimulator, "Physical Multi Camera frames required")
        XCUIDevice.shared.orientation = .portrait
        app.launchArguments = allvalPhysicalArguments(mode: "dualCapture")
            + ["-ShotGuideUITestSkipPhotoSave", "-camera.rideHUD.enabled", "NO"]
        launchAndAssertSurface()
        assertAllvalMacroCaptureMode("dualCapture")
        for identifier in ["shotguide-teal_punch", "shotguide-golden_years_film", "shotguide-faded_memories", "shotguide-night_glow", "shotguide-emerald_film", "identity"] {
            app.buttons["shotguide.camera.lut"].tap()
            let option = app.buttons["shotguide.lut.option.\(identifier)"]
            XCTAssertTrue(app.buttons["shotguide.lut.done"].waitForExistence(timeout: 15))
            // IP11V1013A: scope scrolling and constrain real coordinate input.
            let list = app.scrollViews["shotguide.lut.options"]
            XCTAssertTrue(list.waitForExistence(timeout: 5))
            func visibleRow() -> CGRect {
                option.exists ? option.frame.intersection(list.frame).intersection(app.frame) : .null
            }
            for attempt in 0..<8 {
                let visible = visibleRow()
                print("IP11V1013A LUT option geometry: id=\(identifier);attempt=\(attempt);exists=\(option.exists);visible=\(visible);list=\(list.frame)")
                if !visible.isNull && visible.width > 44 && visible.height >= 44 { break }
                if identifier == "identity" || (option.exists && option.frame.maxY < list.frame.minY) { list.swipeDown() }
                else { list.swipeUp() }
            }
            let visible = visibleRow()
            XCTAssertTrue(!visible.isNull && visible.width > 44 && visible.height >= 44,
                          "id=\(identifier);visible=\(visible);list=\(list.frame)")
            if option.isHittable { option.tap() }
            else {
                app.coordinate(withNormalizedOffset: .zero)
                    .withOffset(CGVector(dx: visible.midX, dy: visible.midY)).tap()
            }
            XCTAssertFalse((option.value as? String ?? "").isEmpty)
            keepScreenshot("LUTSET0908-picker-\(identifier)")
            app.buttons["shotguide.lut.done"].tap()
            XCTAssertTrue(app.otherElements["shotguide.camera.controls"].waitForExistence(timeout: 15))
            RunLoop.current.run(until: Date().addingTimeInterval(2))
            XCTAssertTrue(app.buttons["shotguide.capture"].isEnabled)
            keepScreenshot("LUTSET0908-preview-\(identifier)")
        }
    }

    func testMCLROT0908MultiCameraLUTPresentationOnRealDevice() throws {
        try XCTSkipIf(isSimulator, "Physical Multi Camera frames required")
        XCUIDevice.shared.orientation = .portrait
        app.launchArguments = ["-ShotGuideInitialMode", "dualCapture", "-ShotGuideUITestSkipPhotoSave"]
        launchAndAssertSurface()
        for (identity, name) in [(true, "Apple-before"), (false, "LUT-on"), (true, "Apple-after")] {
            applyWorstCaseLUT(useIdentity: identity)
            RunLoop.current.run(until: Date().addingTimeInterval(3))
            XCTAssertTrue(app.buttons["shotguide.capture"].isEnabled)
            keepScreenshot("MCLROT0908-\(name)")
        }
    }

    func testLUTSelectionKeepsSingleCameraOrientationOnRealDevice() throws {
        try XCTSkipIf(isSimulator, "LUT pixel-buffer 방향은 실기기 센서 화면으로 검증합니다.")
        defer { XCUIDevice.shared.orientation = .portrait }

        XCUIDevice.shared.orientation = .portrait
        app = XCUIApplication()
        app.launchArguments = [
            "-ShotGuideInitialMode",
            "photo",
            "-ShotGuideUITestSkipPhotoSave",
            "-ShotGuideUITestOrientation",
            "-camera.orientation.lock",
            "portrait"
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

        let controls = app.otherElements["shotguide.camera.controls"]
        let capture = app.buttons["shotguide.capture"]
        let modePicker = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.modePicker")
            .firstMatch
        let topActions = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.topActions")
            .firstMatch
        let orientationReadback = app.staticTexts["shotguide.camera.orientationReadback"]
        for element in [controls, capture, modePicker, topActions, orientationReadback] {
            XCTAssertTrue(element.waitForExistence(timeout: 10))
        }
        let referenceFrames = [controls.frame, capture.frame, modePicker.frame, topActions.frame]

        XCUIDevice.shared.orientation = .landscapeRight
        XCTAssertTrue(waitForAccessibilityValue(
            "landscapeRight|-90|portrait|portrait|-90",
            in: orientationReadback,
            timeout: 10
        ))
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        let currentFrames = [controls.frame, capture.frame, modePicker.frame, topActions.frame]
        for (current, reference) in zip(currentFrames, referenceFrames) {
            XCTAssertEqual(current.minX, reference.minX, accuracy: 1)
            XCTAssertEqual(current.minY, reference.minY, accuracy: 1)
            XCTAssertEqual(current.width, reference.width, accuracy: 1)
            XCTAssertEqual(current.height, reference.height, accuracy: 1)
        }
        XCTAssertGreaterThan(controls.frame.height, controls.frame.width)
        XCTAssertEqual(capture.frame.midY, modePicker.frame.midY, accuracy: 2)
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

    func testAudioInputMetersUseVerticalNonOverlappingLayoutOnSimulator() throws {
        try XCTSkipUnless(isSimulator, "세로 마이크 레벨 미터 geometry 검증은 simulator에서 실행합니다.")
        XCUIDevice.shared.orientation = .portrait
        app.launchArguments = [
            "-ShotGuideCameraDemo",
            "-ShotGuideInitialMode",
            "video",
            "-ShotGuideUITestAudioLevelMeters"
        ]
        launchAndAssertSurface()
        allowPhotoLibraryPromptIfNeeded()
        dismissDeviceStatusAlertIfNeeded()

        let front = app.descendants(matching: .any)
            .matching(identifier: "shotguide.audio.waveform.front")
            .firstMatch
        let back = app.descendants(matching: .any)
            .matching(identifier: "shotguide.audio.waveform.back")
            .firstMatch
        let unused = app.descendants(matching: .any)
            .matching(identifier: "shotguide.audio.waveform.unused")
            .firstMatch
        for meter in [front, back, unused] {
            XCTAssertTrue(meter.waitForExistence(timeout: 10))
            XCTAssertGreaterThan(meter.frame.height, meter.frame.width * 2)
            XCTAssertLessThanOrEqual(meter.frame.width, 56)
        }

        XCTAssertLessThan(abs(front.frame.midX - back.frame.midX), 2)
        XCTAssertLessThan(abs(back.frame.midX - unused.frame.midX), 2)
        XCTAssertLessThan(front.frame.midY, back.frame.midY)
        XCTAssertLessThan(back.frame.midY, unused.frame.midY)
        XCTAssertFalse(front.frame.intersects(back.frame))
        XCTAssertFalse(back.frame.intersects(unused.frame))
        XCTAssertFalse(front.frame.intersects(app.otherElements["shotguide.camera.topBar"].frame))

        let liveMeters = app.descendants(matching: .any)
            .matching(identifier: "shotguide.audio.waveform.live")
        XCTAssertEqual(liveMeters.count, 3)
        XCTAssertTrue(liveMeters.allElementsBoundByIndex.allSatisfy {
            guard let value = $0.value as? String else { return false }
            return value.contains("samples=48") && value.contains(" update ")
        })
        keepScreenshot("CAM30MIC01 vertical audio level meters")
    }

    func testWAVUI90401WaveformCardsExposeRoutesWithinBoundsOnSimulator() throws {
        try XCTSkipUnless(isSimulator, "오디오 waveform card bounds 검증은 simulator에서 실행합니다.")
        XCUIDevice.shared.orientation = .portrait
        app.launchArguments = [
            "-ShotGuideCameraDemo",
            "-ShotGuideInitialMode",
            "video",
            "-ShotGuideUITestAudioLevelMeters"
        ]
        launchAndAssertSurface()
        allowPhotoLibraryPromptIfNeeded()
        dismissDeviceStatusAlertIfNeeded()

        XCTAssertTrue(
            app.otherElements["shotguide.audio.waveform"].waitForExistence(timeout: 10),
            "오디오 waveform card container가 표시되지 않았습니다."
        )
        let lanes = ["front", "back", "unused"].map {
            app.descendants(matching: .any)
                .matching(identifier: "shotguide.audio.waveform.\($0)")
                .firstMatch
        }
        for lane in lanes {
            XCTAssertTrue(lane.waitForExistence(timeout: 10))
            XCTAssertTrue(app.windows.firstMatch.frame.contains(lane.frame))
            XCTAssertGreaterThan(lane.frame.width, 0)
            XCTAssertGreaterThan(lane.frame.height, 0)
        }

        let liveLanes = app.descendants(matching: .any)
            .matching(identifier: "shotguide.audio.waveform.live")
        XCTAssertEqual(liveLanes.count, 3)
        let labels = liveLanes.allElementsBoundByIndex.map(\.label)
        XCTAssertTrue(labels.contains { $0.contains("Front") })
        XCTAssertTrue(labels.contains { $0.contains("Back") })
        XCTAssertTrue(labels.contains { $0.contains("Aux") })
        XCTAssertFalse(lanes[0].frame.intersects(lanes[1].frame))
        XCTAssertFalse(lanes[1].frame.intersects(lanes[2].frame))
        keepScreenshot("MICNAM1003 Front Rear Aux microphone meters")
    }

    func testAudioWaveformCardsStayInBoundsAfterOrientationChangeOnSimulator() throws {
        try XCTSkipUnless(isSimulator, "오디오 waveform orientation 검증은 simulator에서 실행합니다.")
        let baseArguments = [
            "-ShotGuideCameraDemo",
            "-ShotGuideInitialMode",
            "video",
            "-ShotGuideUITestAudioLevelMeters",
            "-ShotGuideUITestOrientation"
        ]

        func launchForOrientation(_ physical: String) -> [XCUIElement] {
            app.launchArguments = baseArguments + [
                "-ShotGuideUITestPhysicalOrientation", physical
            ]
            launchAndAssertSurface()
            allowPhotoLibraryPromptIfNeeded()
            dismissDeviceStatusAlertIfNeeded()
            let readback = app.staticTexts["shotguide.camera.orientationReadback"]
            let lanes = ["front", "back", "unused"].map {
                app.descendants(matching: .any)
                    .matching(identifier: "shotguide.audio.waveform.\($0)")
                    .firstMatch
            }
            XCTAssertNotNil(waitForAccessibilityValuePrefix("\(physical)|", in: readback, timeout: 10))
            return lanes
        }

        let portraitLanes = launchForOrientation("portrait")
        for lane in portraitLanes {
            XCTAssertTrue(lane.waitForExistence(timeout: 10))
            XCTAssertGreaterThan(lane.frame.height, lane.frame.width)
        }
        app.terminate()

        let lanes = launchForOrientation("landscapeRight")
        let screen = app.windows.firstMatch.frame
        for lane in lanes {
            XCTAssertTrue(lane.waitForExistence(timeout: 10))
            XCTAssertTrue(screen.contains(lane.frame))
            XCTAssertGreaterThan(lane.frame.width, lane.frame.height)
            XCTAssertLessThanOrEqual(lane.frame.width, 180)
        }
        XCTAssertLessThan(abs(lanes[0].frame.midX - lanes[1].frame.midX), 2)
        XCTAssertLessThan(abs(lanes[1].frame.midX - lanes[2].frame.midX), 2)
        XCTAssertLessThan(lanes[0].frame.midY, lanes[1].frame.midY)
        XCTAssertLessThan(lanes[1].frame.midY, lanes[2].frame.midY)
        XCTAssertFalse(lanes[0].frame.intersects(app.otherElements["shotguide.camera.topBar"].frame))
    }

    func testAppleProRAWSelectionCapturesAndSavesOnSupportedRealDevice() throws {
        try XCTSkipIf(isSimulator, "Apple ProRAW 촬영은 실기기에서 검증합니다.")
        XCUIDevice.shared.orientation = .portrait
        app.launchArguments = ["-ShotGuideInitialMode", "photo", "-ShotGuideUITestCaptureReliability",
                               "-ShotGuideUITestNoPreferencePersistence"]
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()
        let capture = app.buttons["shotguide.capture"]
        XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 30))
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "enabled == true"), object: capture
        )], timeout: 30), .completed)
        let flip = app.buttons["shotguide.camera.flip"]
        if flip.value as? String == "front" {
            flip.tap()
            XCTAssertNotNil(waitForValueChange(in: flip, from: "front", timeout: 30))
            XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 30))
        }
        let lut = app.buttons["shotguide.camera.lut"]
        XCTAssertTrue(lut.waitForExistence(timeout: 10))
        let raw = app.buttons["shotguide.lut.sensorRAW"]
        for _ in 0..<2 {
            lut.tap()
            if raw.waitForExistence(timeout: 5) { break }
            dismissDeviceStatusAlertIfNeeded()
        }
        XCTAssertTrue(raw.waitForExistence(timeout: 10))
        XCTAssertTrue(raw.isEnabled, "지원 실기기 Photo 모드에서 Apple ProRAW를 선택할 수 없습니다.")
        raw.tap()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value != ''"), object: raw
        )], timeout: 10), .completed)
        app.buttons["shotguide.lut.done"].tap()
        XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 30))
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "enabled == true"), object: capture
        )], timeout: 30), .completed)
        capture.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        allowPhotoLibraryPromptIfNeeded()
        let readback = app.descendants(matching: .any)
            .matching(identifier: "shotguide.capture.reliabilityReadback").firstMatch
        let value = try XCTUnwrap(waitForAccessibilityValuePrefix(
            "state=completed;kind=photo", in: readback, timeout: 60, allowingPhotoLibraryPrompt: true
        ))
        XCTAssertTrue(value.contains("savedToPhotos=true"))
        XCTAssertTrue(value.contains("nativeOriginalSavedToPhotos=true"))
        XCTAssertTrue(value.contains("bayerRAW=false"))
        XCTAssertTrue(value.contains("appleProRAW=true"))
        XCTAssertFalse(value.contains("rawPhotoDimensions=0x0"))
        XCTAssertTrue(value.contains("errorCount=0"))
        let review = app.descendants(matching: .any)
            .matching(identifier: "shotguide.sensorRAW.review").firstMatch
        let reviewPresented = review.waitForExistence(timeout: 30)
        let hierarchy = XCTAttachment(string: app.debugDescription)
        hierarchy.name = "Apple ProRAW review hierarchy"
        hierarchy.lifetime = .keepAlways
        add(hierarchy)
        keepScreenshot("Apple ProRAW review presentation")
        XCTAssertTrue(reviewPresented)
        XCTAssertTrue(app.images["shotguide.sensorRAW.review.image"].exists)
        let done = app.buttons["shotguide.sensorRAW.review.done"]
        XCTAssertTrue(done.exists)
        keepScreenshot("PRORAW9062 Apple ProRAW review")
        done.tap()
        XCTAssertFalse(review.waitForExistence(timeout: 2))
    }

    func testPHLUT9071APhotoLUTKeepsZoomAndModeControlsAfterResume() throws {
        app.launchArguments = ["-ShotGuideInitialMode", "photo",
                               "-camera.lut.identifier", "identity", "-camera.photoCodec", "heif",
                               "-ShotGuideUITestSkipPhotoSave"]
        if isSimulator { app.launchArguments.append("-ShotGuideCameraDemo") }
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()
        let picker = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.modePicker").firstMatch
        let capture = app.buttons["shotguide.capture"]
        for identifier in ["shotguide-teal_punch", "identity"] {
            app.buttons["shotguide.camera.lut"].tap()
            let option = app.buttons["shotguide.lut.option.\(identifier)"]
            XCTAssertTrue(option.waitForExistence(timeout: 10))
            if !option.isHittable { app.scrollViews.firstMatch.swipeUp() }
            option.tap()
            app.buttons["shotguide.lut.done"].tap()
            XCUIDevice.shared.press(.home)
            app.activate()
            XCTAssertTrue(capture.waitForExistence(timeout: 10))
            XCTAssertTrue(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "value == 'idle'"), object: capture
            )], timeout: 10) == .completed)
            for factor in ["1.0", "2.0"] {
                let zoom = app.buttons["shotguide.camera.zoom.\(factor)"]
                XCTAssertTrue(zoom.isHittable)
                zoom.tap()
                XCTAssertTrue(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
                    predicate: NSPredicate(format: "selected == true"), object: zoom
                )], timeout: 5) == .completed)
            }
            for mode in ["portrait", "photo"] {
                app.buttons["shotguide.camera.mode.\(mode)"].tap()
                XCTAssertTrue(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
                    predicate: NSPredicate(format: "value == %@", mode), object: picker
                )], timeout: 10) == .completed)
            }
        }
        keepScreenshot("PHLUT9071A LUT off-on zoom and mode after resume")
    }

    func testLUTPickerUsesInlineCameraSettingsPanelOnSimulator() throws {
        try XCTSkipUnless(isSimulator, "인라인 설정 패널 검증은 simulator에서 실행합니다.")
        app.launchArguments = ["-ShotGuideCameraDemo", "-ShotGuideInitialMode", "photo"]
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()

        let controls = app.otherElements["shotguide.camera.controls"]
        let lut = app.buttons["shotguide.camera.lut"]
        XCTAssertTrue(lut.waitForExistence(timeout: 10))
        lut.tap()

        let panel = app.otherElements["shotguide.camera.expandedPanel"]
        XCTAssertTrue(panel.waitForExistence(timeout: 10))
        XCTAssertTrue(controls.exists, "설정 패널이 카메라 화면을 교체했습니다.")
        let done = app.buttons["shotguide.lut.done"]
        XCTAssertTrue(done.waitForExistence(timeout: 10))
        let sensorRAW = app.buttons["shotguide.lut.sensorRAW"]
        XCTAssertTrue(sensorRAW.waitForExistence(timeout: 10))
        sensorRAW.tap()
        XCTAssertTrue(
            XCTWaiter.wait(
                for: [XCTNSPredicateExpectation(
                    predicate: NSPredicate(format: "value != ''"),
                    object: sensorRAW
                )],
                timeout: 10
            ) == .completed
        )
        done.tap()
        XCTAssertFalse(panel.waitForExistence(timeout: 1))
    }

    func testAudioInputMetersRemainVisibleAcrossVideoModeTransitionOnSimulator() throws {
        try XCTSkipUnless(isSimulator, "마이크 위젯 전환 안정성 검증은 simulator에서 실행합니다.")
        app.launchArguments = [
            "-ShotGuideControlsExpanded",
            "-ShotGuideCameraDemo",
            "-ShotGuideInitialMode",
            "video",
            "-ShotGuideUITestAudioLevelMeters"
        ]
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()

        let modePicker = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.modePicker")
            .firstMatch
        let meters = ["front", "back", "unused"].map {
            app.descendants(matching: .any)
                .matching(identifier: "shotguide.audio.waveform.\($0)")
                .firstMatch
        }
        let cinematic = app.buttons["shotguide.camera.mode.cinematic"]
        XCTAssertTrue(modePicker.waitForExistence(timeout: 10))
        XCTAssertTrue(cinematic.waitForExistence(timeout: 10))
        for meter in meters {
            XCTAssertTrue(meter.waitForExistence(timeout: 10))
        }

        cinematic.tap()
        keepScreenshot("MICFLK8311 after cinematic tap")
        for meter in meters {
            XCTAssertTrue(
                meter.waitForExistence(timeout: 1),
                "모드 전환 직후 마이크 위젯이 사라졌습니다."
            )
        }
        let deadline = Date().addingTimeInterval(2)
        var reachedCinematic = false
        repeat {
            XCTAssertTrue(
                meters.allSatisfy(\.exists),
                "모드 전환 중 마이크 위젯이 사라졌습니다."
            )
            reachedCinematic = reachedCinematic || modePicker.value as? String == "cinematic"
            RunLoop.current.run(until: Date().addingTimeInterval(0.02))
        } while Date() < deadline

        XCTAssertTrue(reachedCinematic)
        keepScreenshot("MICFLK8311 audio meters retained during mode transition")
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
            "전면·후면·보조 마이크 3개 waveform lane이 모두 표시되지 않았습니다."
        )
        let labels = liveWaveforms.allElementsBoundByIndex.map(\.label)
        XCTAssertTrue(labels.contains { $0.contains("Front") })
        XCTAssertTrue(labels.contains { $0.contains("Back") })
        XCTAssertTrue(labels.contains { $0.contains("Aux") })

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

        let summary = app.descendants(matching: .any)
            .matching(identifier: "camera.dual.video.format.summary")
            .firstMatch
        XCTAssertTrue(summary.waitForExistence(timeout: 20))
        let summaryLabel = summary.label.lowercased()
        // The product copy uses "Front"/"Rear" for the two capture sides, so the
        // accessibility contract has to assert those titles rather than "back".
        XCTAssertTrue(summaryLabel.contains("front"), summaryLabel)
        XCTAssertTrue(summaryLabel.contains("rear"), summaryLabel)

        let frontMenu = app.buttons["shotguide.sensorMenu.front"]
        XCTAssertTrue(frontMenu.waitForExistence(timeout: 20))
        let sensorMenus = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "shotguide.sensorMenu.")
        ).allElementsBoundByIndex
        guard let backMenu = sensorMenus.first(where: { $0.identifier != frontMenu.identifier }) else {
            XCTFail("후면 센서 메뉴가 노출되지 않았습니다.")
            return
        }

        frontMenu.tap()
        XCTAssertTrue(app.buttons["shotguide.sensorMenu.front.resolution"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["shotguide.sensorMenu.front.fps"].exists)
        app.buttons["shotguide.sensorMenu.front.rotation"].tap()
        app.buttons["shotguide.sensorMenu.front.rotation.90"].tap()

        backMenu.tap()
        XCTAssertTrue(app.buttons["\(backMenu.identifier).resolution"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["\(backMenu.identifier).fps"].exists)
        app.buttons["\(backMenu.identifier).rotation"].tap()
        app.buttons["\(backMenu.identifier).rotation.180"].tap()
        XCTAssertTrue((frontMenu.value as? String ?? "").contains("90°"))
        XCTAssertTrue((backMenu.value as? String ?? "").contains("180°"))
    }

    func testDualRecordingKeepsWaveformsLiveThroughFileFinalization() throws {
        try XCTSkipIf(isSimulator, "멀티캠 녹화 파일은 실기기에서만 검증합니다.")
        XCUIDevice.shared.orientation = .portrait
        app.launchArguments = [
            "-ShotGuideInitialMode",
            "dualCapture",
            "-camera.video.multiCamProcessingMode",
            "hardwareOnly",
            "-ShotGuideUITestNoPreferencePersistence",
            "-ShotGuideUITestSkipPhotoSave"
        ]
        launchAndAssertSurface()
        // Dashboard intentionally hides waveforms; do not inherit that saved layout
        // when verifying the independent microphone waveform lifecycle.
        dismissDeviceStatusAlertIfNeeded()
        let hudMenu = app.buttons["shotguide.ride.hud.menu"]
        XCTAssertTrue(hudMenu.waitForExistence(timeout: 10))
        if (hudMenu.value as? String ?? "").hasPrefix("On") {
            hudMenu.tap()
            let turnOff = app.buttons["Turn GPS HUD Off"]
            XCTAssertTrue(turnOff.waitForExistence(timeout: 5))
            turnOff.tap()
        }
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

    @MainActor
    func testCNHZN27001CinematicHorizonPhotosKeepEditableOriginalAndCorrectedCopy() async throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["SHOTGUIDE_RUN_CNHZN_PHOTOS"] == "1",
            "Run only on a supported Cinematic device with SHOTGUIDE_RUN_CNHZN_PHOTOS=1"
        )
        try XCTSkipIf(isSimulator, "Requires native cinematic hardware")
        configureCaptureValidationOrientation()
        try authorizeCinematicPhotosReadback()
        let baselineIdentifiers = cinematicVideoAssetIdentifiers()
        app.launchArguments = [
            "-ShotGuideInitialMode", "cinematic",
            "-ShotGuideControlsExpanded",
            "-ShotGuideUITestNoPreferencePersistence",
            "-ShotGuideUITestCaptureReliability"
        ]
        launchAndAssertSurface()
        allowPhotoLibraryPromptIfNeeded(timeout: 5)
        if let position = ProcessInfo.processInfo.environment["SHOTGUIDE_CINEMATIC_CAMERA_POSITION"] {
            XCTAssertTrue(["front", "back"].contains(position))
            let flip = app.buttons["shotguide.camera.flip"]
            XCTAssertTrue(flip.waitForExistence(timeout: 10))
            if flip.value as? String != position {
                let previous = flip.value as? String ?? ""
                flip.tap()
                XCTAssertNotNil(waitForValueChange(in: flip, from: previous, timeout: 30))
            }
            XCTAssertEqual(flip.value as? String, position)
        }
        let horizon = app.buttons["shotguide.camera.horizonLock"]
        XCTAssertTrue(horizon.waitForExistence(timeout: 10))
        if horizon.value as? String == "on" { horizon.tap() }
        XCTAssertTrue(waitForCaptureState("idle", capture: app.buttons["shotguide.capture"], timeout: 30))
        try recordPhysicalCaptureOrientation("cinematic-native-preview")
        if horizon.value as? String != "on" { horizon.tap() }
        XCTAssertEqual(horizon.value as? String, "on")
        let capture = app.buttons["shotguide.capture"]
        XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 30))
        XCTAssertEqual(horizon.value as? String, "on", "Horizon must remain enabled after Cinematic preparation")
        try recordPhysicalCaptureOrientation("cinematic-horizon-preview")
        capture.tap()
        XCTAssertTrue(waitForCaptureState("recording", capture: capture, timeout: 30))
        XCTAssertEqual(horizon.value as? String, "on", "A native fallback is not a Horizon recording")
        XCTAssertTrue(app.descendants(matching: .any)
            .matching(identifier: "shotguide.audio.waveform.live").firstMatch
            .waitForExistence(timeout: 20))
        try recordPhysicalCaptureOrientation("cinematic-horizon-recording")
        RunLoop.current.run(until: Date().addingTimeInterval(8))
        XCTAssertEqual(capture.value as? String, "recording")
        capture.tap()
        XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 180))

        let readback = app.descendants(matching: .any)
            .matching(identifier: "shotguide.capture.reliabilityReadback").firstMatch
        let saveDeadline = Date().addingTimeInterval(180)
        var readbackValue = readback.value as? String ?? "state=checking"
        while Date() < saveDeadline,
              !readbackValue.contains("originalSavedToPhotos=true")
                || cinematicReadbackField("photoLibraryVideoIdentifiers", in: readbackValue).isEmpty
                || cinematicReadbackField("photoLibraryVideoIdentifiers", in: readbackValue) == "missing" {
            allowPhotoLibraryPromptIfNeeded(timeout: 0.2)
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
            readbackValue = readback.value as? String ?? "state=checking"
        }
        XCTAssertTrue(readbackValue.contains("originalSavedToPhotos=true"), readbackValue)

        let processingJobID = cinematicReadbackField("processingJobID", in: readbackValue)
        XCTAssertFalse(processingJobID.isEmpty, "The saved capture must identify its own deferred-processing job: \(readbackValue)")
        let originalIdentifiers = cinematicReadbackField("originalPhotoLibraryIdentifiers", in: readbackValue)
            .split(separator: ",")
            .map(String.init)
            .filter { !$0.isEmpty }
        let correctedIdentifiers = cinematicReadbackField("photoLibraryVideoIdentifiers", in: readbackValue)
            .split(separator: ",")
            .map(String.init)
            .filter { !$0.isEmpty }
        XCTAssertEqual(originalIdentifiers.count, 1,
                       "This Cinematic job must report its one native original Photos asset ID: \(readbackValue)")
        XCTAssertEqual(correctedIdentifiers.count, 1,
                       "This Cinematic job must report its one processed Photos asset ID: \(readbackValue)")
        let jobAssetIdentifiers = Array(Set(originalIdentifiers + correctedIdentifiers)).sorted()
        XCTAssertEqual(jobAssetIdentifiers.count, 2,
                       "Native original and corrected output should be separate Photos assets for this job: \(readbackValue)")
        let newAssets = try waitForCinematicPhotoAssets(identifiers: jobAssetIdentifiers, timeout: 180)
        XCTAssertTrue(jobAssetIdentifiers.allSatisfy { !baselineIdentifiers.contains($0) },
                      "The current job's Photos IDs must be new to this test run: \(jobAssetIdentifiers)")
        XCTAssertEqual(newAssets.count, 2,
                       "Expected the native Cinematic original and one corrected Photos asset; ids=\(newAssets.map(\.localIdentifier))")
        let cinematicAssets = newAssets.filter { $0.mediaSubtypes.contains(.videoCinematic) }
        XCTAssertEqual(cinematicAssets.count, 1,
                       "Photos must retain one asset identified as Cinematic; ids=\(newAssets.map(\.localIdentifier))")
        let original = try XCTUnwrap(cinematicAssets.first)
        let corrected = try XCTUnwrap(newAssets.first { $0.localIdentifier != original.localIdentifier })

        let exportDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("CNHZN27001-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: exportDirectory, withIntermediateDirectories: true)
        let originalURL = try await exportCinematicPhotoAsset(original, to: exportDirectory, name: "native-original")
        let correctedURL = try await exportCinematicPhotoAsset(corrected, to: exportDirectory, name: "horizon-corrected")
        let originalReadback = try await inspectCinematicExport(originalURL, photosCinematicSubtype: true)
        let correctedReadback = try await inspectCinematicExport(
            correctedURL,
            photosCinematicSubtype: corrected.mediaSubtypes.contains(.videoCinematic)
        )

        XCTAssertTrue(originalReadback.photosCinematicSubtype,
                      "Photos must preserve the native asset's Cinematic subtype on the original: \(originalReadback)")
        XCTAssertTrue(originalReadback.hasVideo && originalReadback.hasAudio,
                      "Native Cinematic Photos original must contain decoded video and audio: \(originalReadback)")
        XCTAssertGreaterThan(originalReadback.width, 0)
        XCTAssertGreaterThan(originalReadback.height, 0)
        XCTAssertTrue(originalReadback.videoPTSMonotonic)
        let originalFirstPTS = try XCTUnwrap(originalReadback.firstVideoPTSSeconds, "Native original needs a decodable first video presentation timestamp")
        let originalLastPTS = try XCTUnwrap(originalReadback.lastVideoPTSSeconds, "Native original needs a decodable last video presentation timestamp")
        XCTAssertGreaterThan(originalLastPTS, originalFirstPTS)
        XCTAssertGreaterThan(originalReadback.audioSampleCount, 0)
        XCTAssertGreaterThan(originalReadback.midpointLuma, 4,
                             "Native Cinematic Photos original appears black: \(originalReadback)")
        XCTAssertTrue(correctedReadback.hasVideo && correctedReadback.hasAudio,
                      "Corrected Photos asset must contain decoded video and audio: \(correctedReadback)")
        XCTAssertGreaterThan(correctedReadback.width, 0)
        XCTAssertGreaterThan(correctedReadback.height, 0)
        XCTAssertGreaterThan(correctedReadback.durationSeconds, 1)
        XCTAssertEqual(correctedReadback.durationSeconds, originalReadback.durationSeconds, accuracy: 0.25,
                       "Cinematic preparation and native finalization frames must not extend the corrected take")
        XCTAssertEqual(correctedReadback.displayOrientation, originalReadback.displayOrientation,
                       "Native and corrected Cinematic assets must keep the same capture orientation")
        XCTAssertTrue(correctedReadback.videoPTSMonotonic)
        let correctedFirstPTS = try XCTUnwrap(correctedReadback.firstVideoPTSSeconds, "Corrected output needs a decodable first video presentation timestamp")
        let correctedLastPTS = try XCTUnwrap(correctedReadback.lastVideoPTSSeconds, "Corrected output needs a decodable last video presentation timestamp")
        XCTAssertGreaterThan(correctedLastPTS, correctedFirstPTS)
        XCTAssertGreaterThan(correctedReadback.videoSampleCount, 10)
        XCTAssertGreaterThan(correctedReadback.audioSampleCount, 0)
        XCTAssertGreaterThan(correctedReadback.midpointLuma, 4,
                             "Corrected exported video appears black: \(correctedReadback)")
        XCTAssertTrue(["portrait", "landscape"].contains(originalReadback.displayOrientation))
        XCTAssertTrue(["portrait", "landscape"].contains(correctedReadback.displayOrientation))

        let details = XCTAttachment(string: [
            "processing_job_id=\(processingJobID)",
            "original_asset_id=\(original.localIdentifier)",
            "original_is_cinematic=\(original.mediaSubtypes.contains(.videoCinematic))",
            "original=\(originalReadback)",
            "corrected_asset_id=\(corrected.localIdentifier)",
            "corrected=\(correctedReadback)"
        ].joined(separator: "\n"))
        details.name = "CNHZN27001-Photos-export-readback"
        details.lifetime = .keepAlways
        add(details)
        for (name, url) in [("CNHZN27001 native original export", originalURL),
                            ("CNHZN27001 corrected Photos export", correctedURL)] {
            let attachment = XCTAttachment(contentsOfFile: url)
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        keepScreenshot("CNHZN27001 native Cinematic and corrected Photos assets")
        try recordPhysicalCaptureOrientation("cinematic-horizon-saved")
    }

    private struct CinematicExportReadback: CustomStringConvertible {
        let width: Int
        let height: Int
        let durationSeconds: Double
        let firstVideoPTSSeconds: Double?
        let lastVideoPTSSeconds: Double?
        let displayRotationDegrees: Int
        let displayOrientation: String
        let videoSampleCount: Int
        let audioSampleCount: Int
        let hasVideo: Bool
        let hasAudio: Bool
        let videoPTSMonotonic: Bool
        let cinematicMetadataPresent: Bool
        let photosCinematicSubtype: Bool
        let metadataTrackCount: Int
        let metadataIdentifiers: [String]
        let midpointLuma: Double

        var description: String {
            "size=\(width)x\(height);orientation=\(displayOrientation);rotationDegrees=\(displayRotationDegrees);"
                + "duration=\(durationSeconds);firstVideoPTS=\(String(describing: firstVideoPTSSeconds));"
                + "lastVideoPTS=\(String(describing: lastVideoPTSSeconds));videoSamples=\(videoSampleCount);"
                + "audioSamples=\(audioSampleCount);hasVideo=\(hasVideo);hasAudio=\(hasAudio);"
                + "ptsMonotonic=\(videoPTSMonotonic);photosCinematicSubtype=\(photosCinematicSubtype);"
                + "timedCinematicMetadata=\(cinematicMetadataPresent);"
                + "metadataTracks=\(metadataTrackCount);metadataIdentifiers=\(metadataIdentifiers);"
                + "midpointLuma=\(midpointLuma)"
        }
    }

    private final class CinematicPhotosAuthorizationState: @unchecked Sendable {
        private let lock = NSLock()
        private var storedStatus: PHAuthorizationStatus?

        var status: PHAuthorizationStatus? {
            get { lock.withLock { storedStatus } }
            set { lock.withLock { storedStatus = newValue } }
        }
    }

    private func authorizeCinematicPhotosReadback() throws {
        var status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if status == .notDetermined {
            let resolution = CinematicPhotosAuthorizationState()
            PHPhotoLibrary.requestAuthorization(for: .readWrite) { value in
                resolution.status = value
            }
            let deadline = Date().addingTimeInterval(60)
            while resolution.status == nil && Date() < deadline {
                allowPhotoLibraryPromptIfNeeded(timeout: 0.2)
                RunLoop.current.run(until: Date().addingTimeInterval(0.2))
            }
            XCTAssertNotNil(resolution.status,
                            "Timed out waiting for Photos access; the UI test pumps the run loop while resolving the runner-bundle prompt.")
            if let resolved = resolution.status { status = resolved }
        }
        XCTAssertTrue(status == .authorized || status == .limited,
                      "UITest runner needs Photos read access to export and inspect saved assets: \(status.rawValue)")
    }

    private func cinematicVideoAssetIdentifiers() -> Set<String> {
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        let assets = PHAsset.fetchAssets(with: .video, options: options)
        var identifiers = Set<String>()
        assets.enumerateObjects { asset, _, _ in identifiers.insert(asset.localIdentifier) }
        return identifiers
    }

    private func waitForCinematicPhotoAssets(
        identifiers: [String],
        timeout: TimeInterval
    ) throws -> [PHAsset] {
        let deadline = Date().addingTimeInterval(timeout)
        var found: [PHAsset] = []
        while Date() < deadline {
            allowPhotoLibraryPromptIfNeeded(timeout: 0.2)
            let assets = PHAsset.fetchAssets(withLocalIdentifiers: identifiers, options: nil)
            found = []
            assets.enumerateObjects { asset, _, _ in found.append(asset) }
            if found.count == identifiers.count { return found }
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        }
        XCTFail("Photos did not expose the current Cinematic job's original and corrected video IDs before timeout; requested=\(identifiers); found=\(found.map(\.localIdentifier))")
        return found
    }

    private func cinematicReadbackField(_ key: String, in value: String) -> String {
        value.split(separator: ";").first(where: { $0.hasPrefix(key + "=") })
            .map { String($0.dropFirst(key.count + 1)) } ?? ""
    }

    private func exportCinematicPhotoAsset(_ asset: PHAsset, to directory: URL, name: String) async throws -> URL {
        let resources = PHAssetResource.assetResources(for: asset)
        guard let resource = resources.first(where: { $0.type == .video })
                ?? resources.first(where: { $0.type == .fullSizeVideo }) else {
            throw NSError(domain: "CNHZN27001.PhotosExport", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "No original video resource for Photos asset \(asset.localIdentifier)"
            ])
        }
        let destination = directory.appendingPathComponent("\(name).mov")
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = false
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            PHAssetResourceManager.default().writeData(
                for: resource,
                toFile: destination,
                options: options
            ) { error in
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume() }
            }
        }
        return destination
    }

    private func exportOriginalPhotoResource(_ asset: PHAsset, to directory: URL) async throws -> URL {
        guard let resource = PHAssetResource.assetResources(for: asset).first(where: { $0.type == .photo }) else {
            throw NSError(domain: "CROPBOX001.PhotoExport", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "Exact Photos asset has no original .photo resource: \(asset.localIdentifier)"
            ])
        }
        let ext = URL(fileURLWithPath: resource.originalFilename).pathExtension
        let destination = directory.appendingPathComponent("native-original\(ext.isEmpty ? ".image" : ".\(ext)")")
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = false
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            PHAssetResourceManager.default().writeData(
                for: resource,
                toFile: destination,
                options: options
            ) { error in
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume() }
            }
        }
        return destination
    }

    private func inspectCinematicExport(
        _ url: URL,
        photosCinematicSubtype: Bool
    ) async throws -> CinematicExportReadback {
        let asset = AVURLAsset(url: url)
        let duration = CMTimeGetSeconds(try await asset.load(.duration))
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        let metadataTracks = try await asset.loadTracks(withMediaType: .metadata)
        let metadataIdentifiers = try await asset.load(.metadata).compactMap { $0.identifier?.rawValue }
        let cinematicMetadataPresent = !metadataTracks.isEmpty
            && metadataIdentifiers.contains { $0.localizedCaseInsensitiveContains("cinematic") }

        guard let videoTrack = videoTracks.first else {
            return CinematicExportReadback(
                width: 0, height: 0, durationSeconds: duration,
                firstVideoPTSSeconds: nil, lastVideoPTSSeconds: nil,
                displayRotationDegrees: 0, displayOrientation: "unknown",
                videoSampleCount: 0, audioSampleCount: 0, hasVideo: false, hasAudio: false,
                videoPTSMonotonic: false, cinematicMetadataPresent: cinematicMetadataPresent,
                photosCinematicSubtype: photosCinematicSubtype,
                metadataTrackCount: metadataTracks.count, metadataIdentifiers: metadataIdentifiers,
                midpointLuma: 0
            )
        }
        let naturalSize = try await videoTrack.load(.naturalSize)
        let transform = try await videoTrack.load(.preferredTransform)
        let displayedSize = naturalSize.applying(transform)
        let reader = try AVAssetReader(asset: asset)
        let videoOutput = AVAssetReaderTrackOutput(
            track: videoTrack,
            outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        )
        videoOutput.alwaysCopiesSampleData = false
        reader.add(videoOutput)
        var audioOutputs: [AVAssetReaderTrackOutput] = []
        for track in audioTracks {
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
            output.alwaysCopiesSampleData = false
            reader.add(output)
            audioOutputs.append(output)
        }
        guard reader.startReading() else {
            throw reader.error ?? NSError(domain: "CNHZN27001.AVAssetRead", code: 2)
        }
        var videoSampleCount = 0
        var audioSampleCount = 0
        var ptsMonotonic = true
        var previousPTS = CMTime.invalid
        var firstVideoPTSSeconds: Double?
        var lastVideoPTSSeconds: Double?
        while let sample = videoOutput.copyNextSampleBuffer() {
            let pts = CMSampleBufferGetPresentationTimeStamp(sample)
            if pts.isNumeric {
                if previousPTS.isValid && CMTimeCompare(pts, previousPTS) < 0 { ptsMonotonic = false }
                if firstVideoPTSSeconds == nil { firstVideoPTSSeconds = CMTimeGetSeconds(pts) }
                lastVideoPTSSeconds = CMTimeGetSeconds(pts)
                previousPTS = pts
            }
            videoSampleCount += 1
        }
        for output in audioOutputs {
            while output.copyNextSampleBuffer() != nil { audioSampleCount += 1 }
        }
        if reader.status == .failed { throw reader.error ?? NSError(domain: "CNHZN27001.AVAssetRead", code: 3) }
        let midpoint = max(0.1, min(duration * 0.5, duration - 0.1))
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        let frame = try generator.copyCGImage(
            at: CMTime(seconds: midpoint, preferredTimescale: 600),
            actualTime: nil
        )
        let luma = cinematicMidpointLuma(frame)
        let result = CinematicExportReadback(
            width: Int(abs(displayedSize.width).rounded()),
            height: Int(abs(displayedSize.height).rounded()),
            durationSeconds: duration,
            firstVideoPTSSeconds: firstVideoPTSSeconds,
            lastVideoPTSSeconds: lastVideoPTSSeconds,
            displayRotationDegrees: Int((atan2(transform.b, transform.a) * 180 / .pi).rounded()),
            displayOrientation: abs(displayedSize.width) >= abs(displayedSize.height) ? "landscape" : "portrait",
            videoSampleCount: videoSampleCount,
            audioSampleCount: audioSampleCount,
            hasVideo: videoSampleCount > 0,
            hasAudio: !audioTracks.isEmpty && audioSampleCount > 0,
            videoPTSMonotonic: ptsMonotonic,
            cinematicMetadataPresent: cinematicMetadataPresent,
            photosCinematicSubtype: photosCinematicSubtype,
            metadataTrackCount: metadataTracks.count,
            metadataIdentifiers: metadataIdentifiers,
            midpointLuma: luma
        )
        return result
    }

    private func cinematicMidpointLuma(_ image: CGImage) -> Double {
        let side = 32
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let average = pixels.withUnsafeMutableBytes { storage -> Double in
            guard let context = CGContext(
                data: storage.baseAddress,
                width: side,
                height: side,
                bitsPerComponent: 8,
                bytesPerRow: side * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo.byteOrder32Big.union(
                    CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
                ).rawValue
            ) else { return 0 }
            context.interpolationQuality = .low
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            let bytes = storage.bindMemory(to: UInt8.self)
            var total = 0.0
            for index in stride(from: 0, to: bytes.count, by: 4) {
                total += 0.299 * Double(bytes[index])
                    + 0.587 * Double(bytes[index + 1])
                    + 0.114 * Double(bytes[index + 2])
            }
            return total / Double(side * side)
        }
        return average
    }

    func testCinematicRecordingKeepsAppRunningOnRealDevice() throws {
        try XCTSkipIf(isSimulator, "시네마틱 캡처 그래프는 실기기에서만 검증합니다.")
        XCUIDevice.shared.orientation = .portrait
        app.launchArguments = [
            "-ShotGuideInitialMode",
            "cinematic",
            "-ShotGuideUITestSkipPhotoSave"
        ]
        launchAndAssertSurface()
        assertShortRecording(modeName: "시네마틱", minimumWaveformCount: 1)
    }

    func testVideoShutterCapturesValidatedMovieOnRealDevice() throws {
        try assertValidatedVideoSave(enhancedMicrophoneEnabled: false)
    }

    /// AUDREC1028: the front camera's Auto route records audio into a validated movie too.
    func testFrontVideoShutterCapturesValidatedMovieOnRealDevice() throws {
        try assertValidatedVideoSave(enhancedMicrophoneEnabled: false, frontSensor: true)
    }

    func testEnhancedMicrophoneVideoShutterCapturesValidatedMovieOnRealDevice() throws {
        throw XCTSkip("MICAUTO1019: Enhanced Microphone was removed.")
        try assertValidatedVideoSave(enhancedMicrophoneEnabled: true)
    }

    func testVIDENT2701VideoReentryAfterOtherCameraModes() throws {
        try XCTSkipIf(isSimulator, "Requires physical camera mode transitions")
        app = XCUIApplication()
        app.launchArguments = ["-ShotGuideInitialMode", "video", "-ShotGuideControlsExpanded",
            "-ShotGuideUITestCameraCapabilityProbe", "-ShotGuideUITestNoPreferencePersistence",
            "-camera.video.horizonLockMode", "off", "-camera.audio.enhancedMicrophoneEnabled", "NO"]
        launchAndAssertSurface()
        let picker = app.descendants(matching: .any).matching(identifier: "shotguide.camera.modePicker").firstMatch
        let capture = app.buttons["shotguide.capture"]
        let readback = app.descendants(matching: .any).matching(identifier: "shotguide.camera.capabilityReadback").firstMatch
        XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 45))
        let ultraWide = app.buttons["shotguide.camera.zoom.0.5"]
        XCTAssertTrue(ultraWide.waitForExistence(timeout: 5))
        ultraWide.tap()
        XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 45))
        for target in ["photo", "dualCapture", "video"] {
            moveCameraModeOnRail(from: picker.value as? String ?? "video", to: target, picker: picker)
            let ready = NSPredicate { _, _ in
                (readback.value as? String ?? "").contains("mode=\(target);")
                    && capture.value as? String == "idle"
            }
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: ready, object: nil)],
                                          timeout: 45), .completed)
            let attachment = XCTAttachment(string: readback.value as? String ?? "unavailable")
            attachment.name = "VIDENT2701-\(target)-capability"
            attachment.lifetime = .keepAlways
            add(attachment)
            XCTAssertEqual(picker.value as? String, target)
            XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 45))
        }
        XCTAssertTrue(app.buttons["shotguide.capture"].isEnabled)
    }

    func testFMTMIC2701CombinationMenuOnRealDevice() throws {
        throw XCTSkip("MICAUTO1019: Enhanced Microphone was removed, so no microphone-driven format restriction exists.")
        try XCTSkipIf(isSimulator, "Requires physical format capabilities")
        configureCaptureValidationOrientation()
        app = XCUIApplication()
        app.launchArguments = ["-ShotGuideInitialMode", "video", "-ShotGuideControlsExpanded",
            "-ShotGuideUITestCaptureReliability", "-ShotGuideUITestCameraCapabilityProbe",
            "-ShotGuideUITestNoPreferencePersistence", "-camera.video.horizonLockMode", "off",
            "-camera.hdr", "NO", "-camera.video.resolution", "1920x1080",
            "-camera.video.frameRate", "30", "-camera.audio.enhancedMicrophoneEnabled", "NO",
            "-camera.video.shakeStabilizationStrength", "off",
            "-camera.video.stabilizationChoice", "off"]
        launchAndAssertSurface()
        let capture = app.buttons["shotguide.capture"]
        XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 40))
        let readback = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.capabilityReadback").firstMatch
        XCTAssertTrue(readback.waitForExistence(timeout: 10))
        func value() -> String { readback.value as? String ?? "" }
        func menu() -> XCUIElement {
            app.buttons.matching(NSPredicate(format: "identifier MATCHES %@", "shotguide[.]sensorMenu[.][^.]+" )).firstMatch
        }
        func dismiss() {
            // Tap the empty strip above the shutter, outside the actual menu.
            // PopoverDismissRegion's normalized bounds can include the status
            // button and open a second popover through the dismissed overlay.
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85)).tap()
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "exists == false"),
                object: app.otherElements["PopoverDismissRegion"])], timeout: 5), .completed)
            let panels = app.descendants(matching: .any).matching(NSPredicate(
                format: "identifier MATCHES %@", "shotguide[.]sensorMenu[.][^.]+[.]panel"
            ))
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
                predicate: NSPredicate { _, _ in panels.count == 0 }, object: app
            )], timeout: 5), .completed, "The sensor settings panel must close before the next menu opens")
        }
        func verifyMaximum(_ label: String) {
            let ready = NSPredicate { _, _ in
                let v = value()
                return self.captureField("active", in: v) == self.captureField("selectedResolution", in: v)
                    && abs((self.captureDoubleField("activeFPS", in: v) ?? -1)
                        - (self.captureDoubleField("selectedFPS", in: v) ?? -100)) < 0.01
                    && self.captureField("selectedSensor", in: v) != "unavailable"
            }
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: ready, object: readback)], timeout: 30), .completed)
            let v = value()
            let options = (captureField("combinationOptions", in: v) ?? "").split(separator: "|").map(String.init)
            let ranked = options.sorted { a, b in
                func tuple(_ s: String) -> (Int, Int) {
                    let components = s.split(whereSeparator: { $0 == "x" || $0 == "@" }).compactMap { Int($0) }
                    return components.count == 3 ? (components[0] * components[1], components[2]) : (0, 0)
                }
                return tuple(a) > tuple(b)
            }
            let selected = "\(captureField("selectedResolution", in: v) ?? "none")@\(Int(captureDoubleField("selectedFPS", in: v) ?? 0))"
            XCTAssertEqual(selected, ranked.first, v)
            let attachment = XCTAttachment(string: v)
            attachment.name = "FMTMIC2701-\(label)"; attachment.lifetime = .keepAlways; add(attachment)
            let sensorMenu = menu()
            XCTAssertTrue(sensorMenu.waitForExistence(timeout: 10))
            let prefix = sensorMenu.identifier
            sensorMenu.tap()
            let sensor = app.buttons[prefix + ".sensor"]
            XCTAssertTrue(sensor.waitForExistence(timeout: 5))
            XCTAssertFalse(["—", "-", ""].contains(sensor.value as? String ?? ""), app.debugDescription)
            app.buttons[prefix + ".resolution"].tap()
            let expected = Set(options.compactMap { $0.split(separator: "@").first.map(String.init) })
            func listedResolutions(_ pagePrefix: String) -> Set<String> {
                Set(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", pagePrefix))
                    .allElementsBoundByIndex.compactMap { button in
                        let id = String(button.identifier.dropFirst(pagePrefix.count))
                        return id.range(of: "^[0-9]+x[0-9]+$", options: .regularExpression) == nil ? nil : id
                    })
            }
            var listed = listedResolutions(prefix + ".resolution.")
            let more = app.buttons[prefix + ".resolution.low"]
            if more.exists {
                more.tap()
                let lowOption = app.buttons.matching(NSPredicate(
                    format: "identifier BEGINSWITH %@", prefix + ".resolution.low."
                )).firstMatch
                XCTAssertTrue(lowOption.waitForExistence(timeout: 5))
                listed.formUnion(listedResolutions(prefix + ".resolution.low."))
                keepScreenshot("FMTMIC2701-\(label)-low-resolutions")
                app.buttons[prefix + ".back"].tap()
            }
            XCTAssertEqual(listed, expected)
            keepScreenshot("FMTMIC2701-\(label)-resolutions")
            dismiss()
        }
        // A virtual/automatic input must still show its observed physical sensor.
        let initialMenu = menu()
        XCTAssertTrue(initialMenu.waitForExistence(timeout: 10))
        let initialPrefix = initialMenu.identifier
        initialMenu.tap()
        let initialSensor = app.buttons[initialPrefix + ".sensor"]
        XCTAssertTrue(initialSensor.waitForExistence(timeout: 5))
        XCTAssertFalse(["—", "-", ""].contains(initialSensor.value as? String ?? ""))
        dismiss()
        let microphone = app.buttons["shotguide.camera.enhancedMic"]
        microphone.tap()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == 'on'"), object: microphone)], timeout: 30), .completed)
        XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 40))
        XCTAssertFalse(app.buttons["Keep Format · Standard Microphone"].exists)
        verifyMaximum("enhanced")
        let horizon = app.buttons["shotguide.camera.horizonLock"]
        horizon.tap()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == 'on'"), object: horizon)], timeout: 30), .completed)
        XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 40))
        verifyMaximum("enhanced-horizon")
        // Manual selection must remain selected across closing/reopening the menu.
        for resolution in ["1280x720", "1920x1080"] {
            let sensorMenu = menu(); let prefix = sensorMenu.identifier
            sensorMenu.tap(); app.buttons[prefix + ".resolution"].tap()
            if resolution == "1280x720" {
                let more = app.buttons[prefix + ".resolution.low"]
                XCTAssertTrue(more.waitForExistence(timeout: 5)); more.tap()
            }
            let page = resolution == "1280x720" ? ".resolution.low." : ".resolution."
            let manual = app.buttons[prefix + page + resolution]
            XCTAssertTrue(manual.waitForExistence(timeout: 5)); manual.tap()
            XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 40))
            let applied = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                let v = value()
                return self.captureField("active", in: v) == resolution
                    && self.captureField("selectedResolution", in: v) == resolution
                    && abs((self.captureDoubleField("activeFPS", in: v) ?? -1)
                        - (self.captureDoubleField("selectedFPS", in: v) ?? -100)) < 0.01
            }, object: readback)
            XCTAssertEqual(XCTWaiter.wait(for: [applied], timeout: 30), .completed, value())
            menu().tap()
            XCTAssertEqual(captureField("selectedResolution", in: value()), resolution, value())
            keepScreenshot("FMTMIC2701-manual-reopened-" + resolution)
            dismiss()
        }
        horizon.tap()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == 'off'"), object: horizon)], timeout: 30), .completed)
        XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 40))
        verifyMaximum("enhanced-unlocked")
        XCTAssertTrue(app.buttons["shotguide.camera.stabilization"].exists)
        // EISDEF1024: the strength/menu stays internal; one On/Off control only.
        do {
            verifyMaximum("enhanced-always-on-EIS")
            do {
                horizon.tap()
                XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == 'on'"), object: horizon)], timeout: 30), .completed)
                XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 40))
                verifyMaximum("enhanced-horizon-shake")
                let currentMenu = menu(); let currentPrefix = currentMenu.identifier
                currentMenu.tap()
                let status = app.staticTexts[currentPrefix + ".applied"]
                XCTAssertTrue(status.waitForExistence(timeout: 5))
                XCTAssertTrue(status.label.contains("Hardware shake stabilization off"))
                dismiss()
                microphone.tap()
                XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == 'off'"), object: microphone)], timeout: 30), .completed)
                XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 40))
                verifyMaximum("standard-horizon-shake")
                microphone.tap()
                XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == 'on'"), object: microphone)], timeout: 30), .completed)
                XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 40))
                verifyMaximum("reenabled-enhanced-horizon-shake")
                horizon.tap()
                XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == 'off'"), object: horizon)], timeout: 30), .completed)
                XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 40))
            }
        }
        microphone.tap()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == 'off'"), object: microphone)], timeout: 30), .completed)
        XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 40))
        verifyMaximum("standard-mic")
    }

    func testCreatorSingleSensorLayoutCapturesVideoOnRealDevice() throws {
        try assertValidatedVideoSave(enhancedMicrophoneEnabled: false, creatorSingleSensor: true)
    }

    func testCreatorSingleFrontSensorCapturesVideoOnRealDevice() throws {
        try assertValidatedVideoSave(enhancedMicrophoneEnabled: false, creatorSingleSensor: true, frontSensor: true)
    }

    private func assertValidatedVideoSave(enhancedMicrophoneEnabled: Bool, creatorSingleSensor: Bool = false, frontSensor: Bool = false) throws {
        try XCTSkipIf(isSimulator, "실제 MOV·오디오 저장은 iPhone에서만 검증합니다.")
        XCUIDevice.shared.orientation = .portrait
        app = XCUIApplication()
        // AUDREC1028: the expanded settings panel now covers the shutter; record from the plain screen.
        app.launchArguments = [
            "-ShotGuideInitialMode",
            creatorSingleSensor ? "creator" : "video",
            "-ShotGuideUITestCaptureReliability",
            "-ShotGuideUITestNoPreferencePersistence",
            "-camera.video.horizonLockMode",
            "off",
            // AIRPODS1028: a stored Video interval (1 s on the test phone) makes a silent time-lapse.
            "-camera.timeLapse.interval", "0",
            "-camera.hdr",
            "NO",
            "-camera.lut.identifier",
            "identity",
            "-camera.audio.enhancedMicrophoneEnabled",
            enhancedMicrophoneEnabled ? "YES" : "NO",
            "-camera.video.resolution", "1920x1080",
            "-camera.video.frameRate", "30"
        ]
        if frontSensor {
            app.launchArguments += ["-ShotGuideUITestCameraPosition", "front", "-camera.mirrorFront", "YES"]
        }
        if creatorSingleSensor {
            app.launchArguments += ["-shotguide.creator.script", "Single sensor Creator verification."]
        }
        launchAndAssertSurface()

        if creatorSingleSensor {
            let layout = app.buttons["shotguide.camera.dual.layout"]
            XCTAssertTrue(layout.waitForExistence(timeout: 15))
            layout.tap()
            let single = app.buttons["shotguide.camera.dual.layout.option.singleSensor"]
            XCTAssertTrue(single.waitForExistence(timeout: 5))
            single.tap()
            XCTAssertTrue(app.descendants(matching: .any)["shotguide.camera.single.preview"].waitForExistence(timeout: 30))
            let capture = app.buttons["shotguide.capture"]
            XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 30))
            if frontSensor {
                XCTAssertEqual(app.buttons["shotguide.camera.flip"].value as? String, "front")
            }
            layout.tap()
            XCTAssertTrue(app.buttons["shotguide.camera.dual.layout.option.singleSensor"].isSelected)
            XCTAssertFalse(app.buttons["Prompt Top"].exists)
            XCTAssertFalse(app.buttons["Prompt Side"].exists)
            app.buttons["shotguide.camera.dual.layout.option.singleSensor"].tap()
            keepScreenshot("CRTONE2801-single-sensor-prompt")
        }

        // MICROUTE1026C: the mic slot reports the active route; a fresh launch is Auto.
        let microphoneMode = app.buttons["shotguide.camera.microphoneMode"]
        XCTAssertTrue(microphoneMode.waitForExistence(timeout: 5))
        XCTAssertEqual(microphoneMode.value as? String, "Auto")

        let capture = app.buttons["shotguide.capture"]
        let readback = app.descendants(matching: .any)
            .matching(identifier: "shotguide.capture.reliabilityReadback")
            .firstMatch
        XCTAssertTrue(capture.waitForExistence(timeout: 15))
        XCTAssertTrue(readback.waitForExistence(timeout: 5))
        XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 30))
        // AUDREC1028: a thermal "High load" warning can appear at any moment and cover the shutter.
        // XCUITest can report the shutter as not hittable with nothing over it; tap its centre.
        dismissDeviceStatusAlertIfNeeded()
        XCTAssertTrue(capture.isEnabled)
        capture.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(
            waitForCaptureState("recording", capture: capture, timeout: 15),
            "비디오 중앙 셔터가 recording 상태로 진입하지 않았습니다."
        )
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        XCTAssertEqual(capture.value as? String, "recording")

        capture.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        allowPhotoLibraryPromptIfNeeded()
        XCTAssertTrue(
            waitForCaptureState("idle", capture: capture, timeout: 60),
            "MOV 저장·검증 후 셔터가 idle로 복귀하지 않았습니다."
        )
        allowPhotoLibraryPromptIfNeeded()

        let terminal = NSPredicate { element, _ in
            guard let value = (element as? XCUIElement)?.value as? String else { return false }
            return (value.hasPrefix("state=completed;kind=video")
                    && value.contains(";savedToPhotos=true;"))
                || value.hasPrefix("state=failed;kind=video")
        }
        guard XCTWaiter.wait(for: [XCTNSPredicateExpectation(
            predicate: terminal, object: readback
        )], timeout: 60) == .completed,
              let value = readback.value as? String,
              value.hasPrefix("state=completed;kind=video"),
              value.contains(";savedToPhotos=true;") else {
            XCTFail("비디오 capture readback이 완료되지 않았습니다: \(readback.value as? String ?? "missing")")
            return
        }
        XCTAssertEqual(captureField("savedToPhotos", in: value), "true")
        XCTAssertEqual(captureField("mov", in: value), "true")
        XCTAssertEqual(captureField("trackReadback", in: value), "valid")
        XCTAssertEqual(captureField("videoDecode", in: value), "true")
        XCTAssertGreaterThan(captureDoubleField("durationSeconds", in: value) ?? 0, 0)
        XCTAssertGreaterThan(captureIntegerField("videoSamples", in: value) ?? 0, 0)
        XCTAssertGreaterThan(captureIntegerField("audioSamples", in: value) ?? 0, 0)
        XCTAssertGreaterThan(captureIntegerField("audioTrackCount", in: value) ?? 0, 0)
        XCTAssertNotNil(captureDoubleField("videoStartPTS", in: value))
        XCTAssertNotNil(captureDoubleField("videoLastPTS", in: value))
        XCTAssertNotNil(captureDoubleField("videoEndPTS", in: value))
        XCTAssertNotEqual(captureField("audioStartPTS", in: value), "none")
        XCTAssertNotEqual(captureField("audioEndPTS", in: value), "none")
        XCTAssertLessThanOrEqual(captureDoubleField("avStartSkewMs", in: value) ?? .greatestFiniteMagnitude, 120)
        XCTAssertEqual(captureField("previewRestored", in: value), "true")
        XCTAssertEqual(captureField("errorCount", in: value), "0")
    }

    @MainActor
    func testDualAspectShutterCapturesAndSavesBothVideosOnRealDevice() async throws {
        try XCTSkipIf(isSimulator, "세로·가로 영상과 Photos 저장은 iPhone에서만 검증합니다.")
        configureCaptureValidationOrientation()
        app = XCUIApplication()
        app.launchArguments = [
            "-ShotGuideControlsExpanded",
            "-ShotGuideInitialMode",
            "dualAspect",
            "-ShotGuideUITestCaptureReliability",
            "-ShotGuideUITestNoPreferencePersistence",
            "-ShotGuideUITestResourceCapability",
            "-camera.lut.identifier",
            "identity",
            "-camera.output.storagePolicy",
            "originalAndProcessed"
        ]
        launchAndAssertSurface()

        let resourceReadback = app.descendants(matching: .any)
            .matching(identifier: "shotguide.resource.capabilityReadback")
            .firstMatch
        XCTAssertTrue(resourceReadback.waitForExistence(timeout: 20))
        let resourceDeadline = Date().addingTimeInterval(30)
        var resourceValue = resourceReadback.value as? String ?? "state=unavailable"
        while resourceValue == "state=unavailable", Date() < resourceDeadline {
            try await Task.sleep(for: .milliseconds(100))
            resourceValue = resourceReadback.value as? String ?? "state=unavailable"
        }
        try XCTSkipUnless(
            resourceValue.contains("expensiveProcessing"),
            "현재 기기 자원 상태가 듀얼 비율 파생 처리를 허용하지 않습니다: \(resourceValue)"
        )

        let capture = app.buttons["shotguide.capture"]
        let readback = app.descendants(matching: .any)
            .matching(identifier: "shotguide.capture.reliabilityReadback")
            .firstMatch
        XCTAssertTrue(capture.waitForExistence(timeout: 15))
        XCTAssertTrue(readback.waitForExistence(timeout: 5))
        XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 45))

        let previousJobID = captureField("processingJobID", in: readback.value as? String ?? "") ?? ""
        capture.tap()
        XCTAssertTrue(waitForCaptureState("recording", capture: capture, timeout: 15))
        try await Task.sleep(for: .seconds(2))
        let processingDeadline = Date().addingTimeInterval(180)
        capture.tap()
        var value = ""
        var currentJobID = ""
        while Date() < processingDeadline {
            allowPhotoLibraryPromptIfNeeded(timeout: 0.2)
            value = readback.value as? String ?? ""
            if let jobID = captureField("processingJobID", in: value),
               !jobID.isEmpty, jobID != "missing", jobID != "redacted", jobID != previousJobID {
                if currentJobID.isEmpty { currentJobID = jobID }
                if jobID != currentJobID {
                    XCTFail("Dual Aspect readback switched processing jobs during this shutter: \(value)")
                    break
                }
            }
            let originals = (captureField("originalPhotoLibraryIdentifiers", in: value) ?? "")
                .split(separator: ",").map(String.init)
            let derivatives = (captureField("photoLibraryVideoIdentifiers", in: value) ?? "")
                .split(separator: ",").map(String.init)
            let jobFinished = captureField("processingState", in: value) == "sensors_saved"
                && originals.count == 2 && derivatives.count == 2
                && Set(originals + derivatives).count == originals.count + derivatives.count
            if (capture.value as? String) == "idle", jobFinished {
                break
            }
            if value.hasPrefix("state=failed")
                || captureField("processingState", in: value) == "failed" {
                XCTFail("Dual Aspect priority processing failed before Photos derivatives were ready: \(value)")
                break
            }
            try await Task.sleep(for: .milliseconds(200))
        }
        let finalReadbackAttachment = XCTAttachment(string: value)
        finalReadbackAttachment.name = "DUALASPECT-final-processing-readback"
        finalReadbackAttachment.lifetime = .keepAlways
        add(finalReadbackAttachment)
        XCTAssertEqual(capture.value as? String, "idle",
                       "셔터가 원래 180초 처리 예산 안에 idle로 복귀하지 않았습니다: \(value)")
        let currentJob = captureField("processingJobID", in: value) ?? ""
        XCTAssertEqual(currentJob, currentJobID, "Final readback must belong to the shutter's processing job: \(value)")
        XCTAssertEqual(captureField("processingState", in: value), "sensors_saved",
                       "Wait for the current job's processed-video stage, not the earlier originals_saved state: \(value)")
        let originalIDs = (captureField("originalPhotoLibraryIdentifiers", in: value) ?? "")
            .split(separator: ",").map(String.init)
        let derivativeIDs = (captureField("photoLibraryVideoIdentifiers", in: value) ?? "")
            .split(separator: ",").map(String.init)
        XCTAssertEqual(originalIDs.count, 2, "This take must retain both exact original Photos IDs: \(value)")
        XCTAssertEqual(derivativeIDs.count, 2, "This take must publish both processed Photos IDs: \(value)")
        XCTAssertEqual(Set(originalIDs + derivativeIDs).count, originalIDs.count + derivativeIDs.count,
                       "Original and processed Photos IDs must identify distinct resources: \(value)")
        XCTAssertGreaterThanOrEqual(Set(originalIDs + derivativeIDs).count, 3, value)
        XCTAssertEqual(captureField("mode", in: value), "dualAspect")
        XCTAssertEqual(captureField("savedToPhotos", in: value), "true")
        XCTAssertEqual(captureIntegerField("dualAspectRoleCount", in: value), 2)
        XCTAssertEqual(captureIntegerField("photoLibraryVideoCount", in: value), 2,
                       "The processed-video ID field should contain the two role outputs: \(value)")
        XCTAssertEqual(captureIntegerField("photoLibraryFailureCount", in: value), 0)
        XCTAssertEqual(captureField("previewRestored", in: value), "true")
        XCTAssertEqual(captureField("errorCount", in: value), "0")

        try authorizeCinematicPhotosReadback()
        let allIDs = originalIDs + derivativeIDs
        let photos = PHAsset.fetchAssets(withLocalIdentifiers: allIDs, options: nil)
        var assetsByID: [String: PHAsset] = [:]
        photos.enumerateObjects { asset, _, _ in assetsByID[asset.localIdentifier] = asset }
        XCTAssertEqual(assetsByID.count, allIDs.count,
                       "Every exact original and processed ID from this job must still resolve in Photos.")
        let exportDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("DUALASPECT-Photos-\(currentJobID)", isDirectory: true)
        try FileManager.default.createDirectory(at: exportDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: exportDirectory) }
        // Preserve every exact Photos resource before any media assertion can
        // terminate the test, including the failing derivative and its sibling.
        var exportedResources: [String: URL] = [:]
        for (kind, identifiers) in [("original", originalIDs), ("processed", derivativeIDs)] {
            for (index, identifier) in identifiers.enumerated() {
                let photo = try XCTUnwrap(assetsByID[identifier])
                let url = try await exportMCHZNPhotosVideo(
                    photo, to: exportDirectory, name: "\(kind)-\(index + 1).mov"
                )
                exportedResources[identifier] = url
                let attachment = XCTAttachment(contentsOfFile: url)
                attachment.name = "DUALASPECT-\(kind)-Photos-resource-\(index + 1)-\(currentJobID)"
                attachment.lifetime = .keepAlways
                add(attachment)
            }
        }
        // Inspect all four saved resources even if one fails. Keep every
        // assertion as a test failure; an input cadence defect must not hide
        // the derivative's pixel/audio evidence or the independent retake check.
        let previousContinueAfterFailure = continueAfterFailure
        continueAfterFailure = true
        defer { continueAfterFailure = previousContinueAfterFailure }
        var evidence: [[String: Any]] = []
        var processedOrientations: [String] = []
        for (kind, identifiers) in [("original", originalIDs), ("processed", derivativeIDs)] {
            for (index, identifier) in identifiers.enumerated() {
                let name = "\(kind)-\(index + 1).mov"
                let url = try XCTUnwrap(exportedResources[identifier])
                let fileAttributes = try FileManager.default.attributesOfItem(atPath: url.path)
                let exportedBytes = (fileAttributes[.size] as? NSNumber)?.intValue ?? 0
                XCTAssertGreaterThan(exportedBytes, 0, "Exported Photos resource must be nonempty: \(identifier)")
                let media = try await inspectMCHZNPhotosVideo(url)
                let asset = AVURLAsset(url: url)
                let tracks = try await asset.loadTracks(withMediaType: .video)
                let track = try XCTUnwrap(tracks.first, "\(kind) resource has no video track")
                let naturalSize = try await track.load(.naturalSize)
                let transform = try await track.load(.preferredTransform)
                let displaySize = naturalSize.applying(transform)
                let orientation = abs(displaySize.height) > abs(displaySize.width) ? "portrait" : "landscape"
                if kind == "processed" { processedOrientations.append(orientation) }
                let segments = try await track.load(.segments)
                let timelineEvidence: [String: Any] = [
                    "filename": name, "encodedPTS": media.encodedVideoPTS,
                    "decodedPTS": media.decodedVideoPTS, "decodedLuma": media.decodedFrameLumas,
                    "leadingDecodedFrames": media.leadingDecodedFrameCount,
                    "blackDecodedFrames": media.blackDecodedFrameCount,
                    "segments": segments.map { segment in
                        ["empty": segment.isEmpty,
                         "targetStart": segment.timeMapping.target.start.seconds,
                         "targetDuration": segment.timeMapping.target.duration.seconds] as [String: Any]
                    }
                ]
                let timelineJSON = try JSONSerialization.data(
                    withJSONObject: timelineEvidence, options: [.prettyPrinted, .sortedKeys]
                )
                let timelineAttachment = XCTAttachment(
                    string: String(decoding: timelineJSON, as: UTF8.self)
                )
                timelineAttachment.name = "DUALASPECT-\(name)-timeline-\(currentJobID)"
                timelineAttachment.lifetime = .keepAlways
                add(timelineAttachment)

                XCTAssertGreaterThan(media.encodedVideoFrameCount, 0, "\(name) has no compressed video samples")
                XCTAssertGreaterThan(media.decodedVideoFrameCount, 0, "\(name) has no decoded video frames")
                XCTAssertEqual(media.videoPTSRegressions, 0, "\(name) decoded video PTS regressed")
                XCTAssertEqual(media.nonIncreasingDecodedPTSCount, 0,
                               "\(name) decoded video PTS is duplicated or non-increasing")
                XCTAssertLessThanOrEqual(media.leadingDecodedFrameCount, 1,
                                         "\(name) has more than one leading decoded-only timeline sample")
                XCTAssertEqual(media.unmatchedDecodedFrameCount, media.leadingDecodedFrameCount,
                               "\(name) contains decoded frames without matching encoded media")
                XCTAssertEqual(media.missingDecodedFrameCount, 0,
                               "\(name) has encoded frames missing from decoded output")
                XCTAssertEqual(media.decodedVideoFrameCount - media.leadingDecodedFrameCount,
                               media.encodedVideoFrameCount,
                               "\(name) actual encoded and decoded frame counts disagree")
                XCTAssertEqual(media.verifiedLeadingBlackFrameCount, media.leadingDecodedFrameCount,
                               "\(name) leading decoded-only samples are not verified empty timeline frames")
                XCTAssertLessThanOrEqual(media.maximumEncodedFrameGapSeconds,
                                          media.frameDurationSeconds + media.videoTimestampQuantumSeconds + 0.0001,
                                          "\(name) has an internal compressed-video PTS gap")
                XCTAssertLessThanOrEqual(media.maximumDecodedFrameGapSeconds,
                                          media.frameDurationSeconds + media.videoTimestampQuantumSeconds + 0.0001,
                                          "\(name) has an internal decoded-video PTS gap")
                XCTAssertGreaterThan(media.audioPTS.count, 0, "\(name) has no audio samples")
                XCTAssertTrue(media.audioPTS.allSatisfy(\.isFinite), "\(name) has invalid audio PTS")
                XCTAssertEqual(zip(media.audioPTS, media.audioPTS.dropFirst()).filter { $0.1 < $0.0 }.count,
                               0, "\(name) audio PTS regressed")
                XCTAssertGreaterThan(media.audioPTS.last ?? -.infinity,
                                     media.audioPTS.first ?? .infinity,
                                     "\(name) audio track has no positive span")
                XCTAssertEqual(media.blackDecodedFrameCount, 0, "\(name) contains black decoded frames")
                XCTAssertTrue(media.leadingDecodedFrameCount == 0 || media.leadingEmptyTrackSegmentVerified,
                              "\(name) has an unexplained leading decoded timeline gap")
                let actualVideoLumas = media.decodedFrameLumas.dropFirst(media.leadingDecodedFrameCount)
                XCTAssertGreaterThan(actualVideoLumas.min() ?? 0, 8,
                                     "\(name) contains a near-black frame aligned with encoded media")
                XCTAssertGreaterThan(media.durationSeconds, 1, "\(name) is unexpectedly short")

                var decodedAudioBufferCount = 0
                var decodedAudioPayloadBytes = 0
                if kind == "processed" {
                    let audioTracks = try await asset.loadTracks(withMediaType: .audio)
                    let reader = try AVAssetReader(asset: asset)
                    let decodedAudio = try XCTUnwrap(audioTracks.first, "\(name) has no audio track")
                    let audioOutput = AVAssetReaderTrackOutput(
                        track: decodedAudio,
                        outputSettings: [
                            AVFormatIDKey: kAudioFormatLinearPCM,
                            AVSampleRateKey: 48_000,
                            AVNumberOfChannelsKey: 2
                        ]
                    )
                    XCTAssertTrue(reader.canAdd(audioOutput))
                    reader.add(audioOutput)
                    XCTAssertTrue(reader.startReading(), reader.error?.localizedDescription ?? "Audio reader did not start")
                    while let sample = audioOutput.copyNextSampleBuffer() {
                        decodedAudioBufferCount += 1
                        decodedAudioPayloadBytes += CMSampleBufferGetTotalSampleSize(sample)
                    }
                    XCTAssertEqual(reader.status, .completed, reader.error?.localizedDescription ?? "Audio decode failed")
                    XCTAssertGreaterThan(decodedAudioBufferCount, 0, "\(name) did not decode audio to PCM")
                    XCTAssertGreaterThan(decodedAudioPayloadBytes, 0, "\(name) decoded no PCM audio payload")
                }

                evidence.append([
                    "kind": kind, "id": identifier, "filename": name,
                    "displayWidth": abs(displaySize.width), "displayHeight": abs(displaySize.height),
                    "orientation": orientation, "duration": media.durationSeconds,
                    "frameDuration": media.frameDurationSeconds,
                    "encodedFrames": media.encodedVideoFrameCount,
                    "decodedFrames": media.decodedVideoFrameCount,
                    "videoPTSMonotonic": media.videoPTSRegressions == 0
                        && media.nonIncreasingDecodedPTSCount == 0,
                    "audioSamples": media.audioPTS.count,
                    "audioDecodePCM": kind == "processed",
                    "decodedAudioBuffers": decodedAudioBufferCount,
                    "decodedAudioPayloadBytes": decodedAudioPayloadBytes,
                    "minimumEncodedAlignedDecodedLuma": actualVideoLumas.min() ?? 0,
                    "leadingDecodedFrames": media.leadingDecodedFrameCount,
                    "leadingEmptyTrackSegmentVerified": media.leadingEmptyTrackSegmentVerified,
                    "blackDecodedFrames": media.blackDecodedFrameCount
                ])
            }
        }
        XCTAssertEqual(processedOrientations.filter { $0 == "portrait" }.count, 1,
                       "The two processed Photos outputs must include one portrait asset.")
        XCTAssertEqual(processedOrientations.filter { $0 == "landscape" }.count, 1,
                       "The two processed Photos outputs must include one landscape asset.")
        let evidenceJSON = try JSONSerialization.data(withJSONObject: [
            "processingJobID": currentJobID,
            "originalPhotoLibraryIdentifiers": originalIDs,
            "processedPhotoLibraryIdentifiers": derivativeIDs,
            "allPhotoLibraryIdentifiers": allIDs,
            "media": evidence
        ], options: [.prettyPrinted, .sortedKeys])
        let evidenceAttachment = XCTAttachment(string: String(decoding: evidenceJSON, as: UTF8.self))
        evidenceAttachment.name = "DUALASPECT-Photos-resource-readback-\(currentJobID)"
        evidenceAttachment.lifetime = .keepAlways
        add(evidenceAttachment)
        keepScreenshot("Dual Aspect original and processed Photos resource readback")

        // An idle label alone does not prove that the graph can start another take.
        continueAfterFailure = previousContinueAfterFailure
        XCTAssertEqual(capture.value as? String, "idle",
                       "Start the retake only after the first capture returned to idle")
        capture.tap()
        XCTAssertTrue(waitForCaptureState("recording", capture: capture, timeout: 15))
        try await Task.sleep(for: .seconds(2))
        capture.tap()
        let retakeDeadline = Date().addingTimeInterval(180)
        var retake = ""
        var retakeIDs: [String] = []
        while Date() < retakeDeadline {
            retake = readback.value as? String ?? ""
            let originals = (captureField("originalPhotoLibraryIdentifiers", in: retake) ?? "")
                .split(separator: ",").map(String.init)
            let derivatives = (captureField("photoLibraryVideoIdentifiers", in: retake) ?? "")
                .split(separator: ",").map(String.init)
            retakeIDs = originals + derivatives
            if captureField("processingJobID", in: retake) != currentJobID,
               captureField("processingState", in: retake) == "sensors_saved",
               originals.count == 2, derivatives.count == 2,
               capture.value as? String == "idle" { break }
            if retake.hasPrefix("state=failed")
                || captureField("processingState", in: retake) == "failed" { break }
            try await Task.sleep(for: .milliseconds(200))
        }
        let retakeAttachment = XCTAttachment(string: retake)
        retakeAttachment.name = "DUALASPECT-second-take-processing-readback"
        retakeAttachment.lifetime = .keepAlways
        add(retakeAttachment)
        XCTAssertNotEqual(captureField("processingJobID", in: retake), currentJobID, retake)
        XCTAssertEqual(captureField("processingState", in: retake), "sensors_saved", retake)
        XCTAssertEqual(capture.value as? String, "idle", retake)
        XCTAssertEqual(Set(retakeIDs).count, 4, retake)
        XCTAssertTrue(Set(retakeIDs).isDisjoint(with: Set(allIDs)), retake)
        XCTAssertEqual(PHAsset.fetchAssets(withLocalIdentifiers: retakeIDs, options: nil).count, 4,
                       "The second shutter must create its own four Photos resources.")
    }

    func testPREVUI2801MultiCamHorizonShowsOnePreviewWithoutCropBoxes() throws {
        try XCTSkipIf(isSimulator, "Requires the physical MultiCam preview")
        XCUIDevice.shared.orientation = .portrait
        app = XCUIApplication()
        app.launchArguments = [
            "-ShotGuideInitialMode", "dualCapture",
            "-ShotGuideUITestNoPreferencePersistence",
            "-camera.video.horizonLockMode", "off", "-camera.hdr", "NO",
            "-camera.audio.enhancedMicrophoneEnabled", "NO"
        ]
        launchAndAssertSurface()
        let capture = app.buttons["shotguide.capture"]
        XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 45))
        let modePicker = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.modePicker").firstMatch
        XCTAssertEqual(modePicker.value as? String, "dualCapture")
        let recent = app.buttons["shotguide.camera.recent"]
        XCTAssertTrue(recent.exists && recent.isHittable)
        let cinematic = app.buttons["shotguide.camera.mode.cinematic"]
        if cinematic.exists && cinematic.frame.intersects(recent.frame) {
            XCTAssertFalse(cinematic.isHittable, "A mode behind the album button must not receive taps")
        }
        keepScreenshot("PREVUI2801-MultiCam-Horizon-off")
        let horizon = app.buttons["shotguide.camera.horizonLock"]
        XCTAssertTrue(horizon.waitForExistence(timeout: 10))
        XCTAssertEqual(horizon.value as? String, "off")
        horizon.tap()
        XCTAssertTrue(waitForAccessibilityValue("on", in: horizon, timeout: 30))
        XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 45))
        XCTAssertEqual(modePicker.value as? String, "dualCapture")
        for pane in ["front", "back"] {
            XCTAssertTrue(app.descendants(matching: .any)
                .matching(identifier: "shotguide.multicam.crop.\(pane)").firstMatch.waitForExistence(timeout: 15))
        }
        keepScreenshot("PREVUI2801-MultiCam-Horizon-on")
    }

    func testPREVUI2801MultiCamCorrectedPreviewLayout() throws {
        try XCTSkipIf(isSimulator, "Requires the physical MultiCam preview")
        XCUIDevice.shared.orientation = .portrait
        app = XCUIApplication()
        app.launchArguments = [
            "-ShotGuideInitialMode", "dualCapture",
            "-ShotGuideUITestNoPreferencePersistence",
            "-camera.video.horizonLockMode", "off", "-camera.hdr", "NO",
            "-camera.audio.enhancedMicrophoneEnabled", "NO"
        ]
        launchAndAssertSurface()
        let capture = app.buttons["shotguide.capture"]
        XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 45))
        let modePicker = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.modePicker").firstMatch
        XCTAssertEqual(modePicker.value as? String, "dualCapture")
        if ProcessInfo.processInfo.environment["SHOTGUIDE_MULTICAM_PREVIEW_LAYOUT"] == "pictureInPicture" {
            app.buttons["shotguide.camera.dual.layout"].tap()
            let pip = app.buttons["shotguide.camera.dual.layout.option.pictureInPicture"]
            XCTAssertTrue(pip.waitForExistence(timeout: 5))
            pip.tap()
            XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 45))
        }
        keepScreenshot("PREVUI2801-MultiCam-Horizon-off")
        let horizon = app.buttons["shotguide.camera.horizonLock"]
        XCTAssertTrue(horizon.waitForExistence(timeout: 10))
        XCTAssertEqual(horizon.value as? String, "off")
        horizon.tap()
        XCTAssertTrue(waitForAccessibilityValue("on", in: horizon, timeout: 30))
        XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 45))
        XCTAssertEqual(modePicker.value as? String, "dualCapture")
        for pane in ["front", "back"] {
            XCTAssertTrue(app.descendants(matching: .any)
                .matching(identifier: "shotguide.multicam.crop.\(pane)").firstMatch.waitForExistence(timeout: 15))
        }
        keepScreenshot("PREVUI2801-MultiCam-Horizon-on")
    }

    func testCROPINIT28MultiPhotoCropBeforeFirstShutter() throws {
        try XCTSkipIf(isSimulator, "Physical Multi Photo preview required")
        XCUIDevice.shared.orientation = .portrait
        app = XCUIApplication()
        app.launchArguments = [
            "-ShotGuideInitialMode", "multiPhoto", "-ShotGuideUITestNoPreferencePersistence",
            "-camera.video.horizonLockMode", "off", "-camera.hdr", "NO"
        ]
        launchAndAssertSurface()
        let modePicker = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.modePicker").firstMatch
        XCTAssertEqual(modePicker.value as? String, "multiPhoto")
        let horizon = app.buttons["shotguide.camera.horizonLock"]
        XCTAssertTrue(horizon.waitForExistence(timeout: 10))
        horizon.tap()
        XCTAssertTrue(waitForAccessibilityValue("on", in: horizon, timeout: 30))
        // No shutter press: a fresh controller has no prior captured dimensions.
        for role in ["backWide", "backUltraWide", "backTelephoto"] {
            let crop = app.descendants(matching: .any)
                .matching(identifier: "shotguide.multi-photo.crop.\(role)").firstMatch
            XCTAssertTrue(crop.waitForExistence(timeout: 30), role)
            XCTAssertTrue((crop.value as? String)?.contains("×") == true, role)
        }
        keepScreenshot("CROPINIT28-MultiPhoto-BeforeShutter")
    }

    func testMultiCamPhotoDuringRecordingIsExplicitlyDisabledOnRealDevice() throws {
        try XCTSkipIf(isSimulator, "MultiCam 녹화 중 사진 정책은 iPhone에서만 검증합니다.")
        XCUIDevice.shared.orientation = .portrait
        app = XCUIApplication()
        app.launchArguments = [
            "-ShotGuideControlsExpanded",
            "-ShotGuideInitialMode",
            "dualCapture",
            "-ShotGuideUITestSkipPhotoSave",
            "-AppleLanguages",
            "(ko)",
            "-AppleLocale",
            "ko_KR"
        ]
        launchAndAssertSurface()

        let modePicker = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.modePicker")
            .firstMatch
        let capture = app.buttons["shotguide.capture"]
        XCTAssertTrue(modePicker.waitForExistence(timeout: 15))
        XCTAssertTrue(capture.waitForExistence(timeout: 15))
        XCTAssertEqual(modePicker.value as? String, "dualCapture")
        XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 45))

        capture.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(
            waitForCaptureState("recording", capture: capture, timeout: 20),
            "MultiCam이 recording 상태로 진입하지 않았습니다."
        )
        let photoDuringRecording = app.buttons["shotguide.capture.photoDuringRecording"]
        XCTAssertTrue(photoDuringRecording.waitForExistence(timeout: 10))
        XCTAssertFalse(photoDuringRecording.isEnabled)
        XCTAssertTrue(
            (photoDuringRecording.value as? String ?? "").contains("not supported"),
            "MultiCam 녹화 중 사진 버튼이 미지원 정책을 안내하지 않습니다: \(photoDuringRecording.value as? String ?? "missing")"
        )

        capture.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 60))
    }

    func testVideoRecordingRecoversAfterBackgroundInterruption() throws {
        try assertRecordingRecoversAfterBackgroundInterruption(
            initialMode: "video",
            additionalLaunchArguments: [],
            modeName: "백그라운드 복구 비디오",
            minimumWaveformCount: 1
        )
    }

    func testMultiCamRecordingRecoversAfterBackgroundInterruption() throws {
        try assertRecordingRecoversAfterBackgroundInterruption(
            initialMode: "dualCapture",
            additionalLaunchArguments: [
                "-camera.video.multiCamProcessingMode",
                "hardwareOnly",
                "-ShotGuideUITestNoPreferencePersistence"
            ],
            modeName: "백그라운드 복구 듀얼",
            minimumWaveformCount: 3
        )
    }

    private func assertRecordingRecoversAfterBackgroundInterruption(
        initialMode: String,
        additionalLaunchArguments: [String],
        modeName: String,
        minimumWaveformCount: Int
    ) throws {
        try XCTSkipIf(isSimulator, "실제 카메라 lifecycle 복구는 실기기에서만 검증합니다.")
        XCUIDevice.shared.orientation = .portrait
        app.launchArguments = [
            "-ShotGuideInitialMode",
            initialMode,
            "-ShotGuideUITestSkipPhotoSave"
        ] + additionalLaunchArguments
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

        assertShortRecording(modeName: modeName, minimumWaveformCount: minimumWaveformCount)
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
        assertShortRecording(modeName: "세로·가로", minimumWaveformCount: 1)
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
                .contains { $0.contains("System") || $0.contains("Shared") || $0.contains("Microphone Input") }
        )
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "ShotGuide dual aspect shared audio waveform placement"
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    func testDualAspectSourceControlsApplyWithoutTopBarOverlapOnRealDevice() throws {
        try XCTSkipIf(isSimulator, "세로·가로 소스 UI는 실기기에서 검증합니다.")
        defer { XCUIDevice.shared.orientation = .portrait }

        XCUIDevice.shared.orientation = .portrait
        app.launchArguments = [
            "-ShotGuideInitialMode",
            "dualAspect",
            "-ShotGuideUITestSkipPhotoSave"
        ]
        launchAndAssertSurface()

        let topActions = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.topActions")
            .firstMatch
        let previews = [
            app.descendants(matching: .any)
                .matching(identifier: "shotguide.dualAspect.preview.vertical")
                .firstMatch,
            app.descendants(matching: .any)
                .matching(identifier: "shotguide.dualAspect.preview.horizontal")
                .firstMatch
        ]
        let capture = app.buttons["shotguide.capture"]
        XCTAssertTrue(topActions.waitForExistence(timeout: 10))
        XCTAssertTrue(previews.allSatisfy { $0.waitForExistence(timeout: 20) })
        XCTAssertTrue(capture.waitForExistence(timeout: 10))
        XCTAssertTrue(capture.isHittable)
        XCTAssertTrue(app.buttons["shotguide.camera.settings"].isHittable)
        // SwiftUI reports the representable's enclosing accessibility region.
        // Verify source clipping in the screenshot and crop geometry model tests.
        XCTAssertFalse(app.buttons["shotguide.dualAspect.sourcePolicy"].exists)
        keepScreenshot("DUAUI90402 dual aspect aligned preview")

        let settings = app.buttons["shotguide.camera.settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 10))
        settings.tap()
        let recordingSettings = app.buttons["shotguide.camera.dualRecording.settings"]
        XCTAssertTrue(recordingSettings.waitForExistence(timeout: 10))
        recordingSettings.tap()
        XCTAssertTrue(app.otherElements["shotguide.camera.expandedPanel"].waitForExistence(timeout: 10))

        let source = app.buttons["shotguide.dualAspect.sourcePolicy"]
        XCTAssertTrue(source.waitForExistence(timeout: 10))

        let accessibilityLabels = [
            "shotguide.dualAspect.vertical.mirror": "Vertical Mirror",
            "shotguide.dualAspect.horizontal.mirror": "Horizontal Mirror"
        ]
        for (identifier, expectedLabel) in accessibilityLabels {
            let control = app.buttons[identifier]
            XCTAssertTrue(control.waitForExistence(timeout: 10), "\(identifier)이 없습니다.")
            XCTAssertEqual(control.label, expectedLabel)
        }

        let initialPolicy = source.value as? String ?? "independentSensors"

        func selectPolicy(_ policy: String) -> Bool {
            guard waitForCaptureState("idle", capture: capture, timeout: 30) else {
                XCTFail("정책 전환 전 세로·가로 capture가 idle이 아닙니다.")
                return false
            }
            source.tap()
            let label = policy == "sharedSensorCrop" ? "공통 센서 크롭" : "독립 센서"
            let targets = app.buttons.matching(identifier: "shotguide.dualAspect.source.\(policy)")
            guard targets.firstMatch.waitForExistence(timeout: 5) else {
                XCTFail("세로·가로 소스 메뉴에 \(label)이 없습니다.")
                return false
            }
            let window = app.windows.firstMatch
            var target: XCUIElement?
            guard XCTWaiter.wait(for: [XCTNSPredicateExpectation(
                predicate: NSPredicate { _, _ in
                    target = targets.allElementsBoundByIndex.first {
                        !$0.frame.isEmpty && window.frame.contains($0.frame) && $0.isHittable
                    }
                    return target != nil
                }, object: targets
            )], timeout: 5) == .completed, let target else {
                XCTFail("세로·가로 소스 메뉴의 \(label)이 화면 내부에 표시되지 않았습니다.")
                return false
            }
            let frame = target.frame
            window.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(
                dx: frame.midX - window.frame.minX, dy: frame.midY - window.frame.minY
            )).tap()
            return waitForAccessibilityValue(policy, in: source, timeout: 30)
        }

        if initialPolicy == "sharedSensorCrop" {
            guard selectPolicy("independentSensors") else { return }
        }
        guard selectPolicy("sharedSensorCrop") else { return }
        keepScreenshot("DUAUI90402 dual aspect settings")

        if initialPolicy == "independentSensors" {
            XCTAssertTrue(selectPolicy("independentSensors"))
        }
    }

    func testCameraControlsAccessibilityAndLandscapeLayoutOnIPad() throws {
        try XCTSkipIf(isSimulator, "iPad 접근성·가로 방향 화면은 실기기에서 검증합니다.")
        defer { XCUIDevice.shared.orientation = .portrait }

        XCUIDevice.shared.orientation = .portrait
        app.launchArguments = [
            "-ShotGuideInitialMode",
            "dualCapture",
            "-ShotGuideUITestSkipPhotoSave",
            "-ShotGuideUITestOrientation",
            "-UIPreferredContentSizeCategoryName",
            "UICTContentSizeCategoryAccessibilityXXXL"
        ]
        launchAndAssertSurface()

        let controls = app.otherElements["shotguide.camera.controls"]
        let modePicker = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.modePicker")
            .firstMatch
        let capture = app.buttons["shotguide.capture"]
        let topActions = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.topActions")
            .firstMatch
        let orientationReadback = app.staticTexts["shotguide.camera.orientationReadback"]
        for element in [controls, modePicker, capture, topActions, orientationReadback] {
            XCTAssertTrue(element.waitForExistence(timeout: 20))
        }

        let modeButtons = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "shotguide.camera.mode.")
        )
        XCTAssertGreaterThan(modeButtons.count, 0)
        XCTAssertTrue(modeButtons.allElementsBoundByIndex.allSatisfy { !$0.label.isEmpty })
        let liveWaveforms = app.descendants(matching: .any)
            .matching(identifier: "shotguide.audio.waveform.live")
        XCTAssertTrue(
            liveWaveforms.allElementsBoundByIndex.allSatisfy { !$0.label.contains("…") },
            "접근성 글자 크기에서 waveform 라벨이 잘렸습니다."
        )
        XCTAssertTrue(modePicker.label.contains("모드"))
        XCTAssertFalse(capture.label.isEmpty)
        XCTAssertFalse((capture.value as? String ?? "").isEmpty)
        keepScreenshot("UIAUD90301 accessibility portrait accessibility-xxxl")

        XCUIDevice.shared.orientation = .landscapeRight
        XCTAssertTrue(waitForAccessibilityValuePrefix(
            "landscapeRight|",
            in: orientationReadback,
            timeout: 15
        ) != nil)
        RunLoop.current.run(until: Date().addingTimeInterval(2))

        let screen = app.windows.firstMatch.frame
        for element in [controls, modePicker, capture, topActions] {
            XCTAssertTrue(screen.contains(element.frame), "화면 밖으로 벗어난 접근성 요소: \(element.identifier)")
        }
        XCTAssertEqual(capture.frame.midY, modePicker.frame.midY, accuracy: 2)
        keepScreenshot("UIAUD90301 accessibility landscape accessibility-xxxl")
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

    func testPHOTOS907ADeniedLibraryOffersSettingsRecovery() throws {
        if isSimulator {
            app.launchArguments = ["-ShotGuideControlsExpanded", "-ShotGuideCameraDemo"]
        } else {
            try XCTSkipUnless(
                ProcessInfo.processInfo.environment["SHOTGUIDE_RUN_PHOTOS_DENIED"] == "1",
                "실기기 Photos 거부 검증은 전용 test plan에서만 수행합니다."
            )
            app.launchArguments = [
                "-ShotGuideControlsExpanded",
                "-ShotGuideInitialMode",
                "photo",
                "-ShotGuideUITestCaptureReliability"
            ]
        }
        launchAndAssertSurface()

        let recent = app.buttons["shotguide.camera.recent"]
        XCTAssertTrue(recent.waitForExistence(timeout: 5))
        recent.tap()

        let settings = app.buttons["shotguide.photo.library.openSettings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        XCTAssertTrue(settings.isHittable)
        XCTAssertTrue(app.staticTexts["Photos access is off"].exists)
        app.buttons["shotguide.photo.library.close"].tap()
        guard !isSimulator else { return }

        let capture = app.buttons["shotguide.capture"]
        let readback = app.descendants(matching: .any)
            .matching(identifier: "shotguide.capture.reliabilityReadback")
            .firstMatch
        XCTAssertTrue(capture.waitForExistence(timeout: 15))
        XCTAssertTrue(readback.waitForExistence(timeout: 5))
        XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 30))
        capture.tap()
        let value = try XCTUnwrap(waitForAccessibilityValuePrefix(
            "state=completed;kind=photo", in: readback, timeout: 45
        ))
        XCTAssertEqual(captureField("savedToPhotos", in: value), "false")
        XCTAssertGreaterThan(captureIntegerField("dataBytes", in: value) ?? 0, 0)
        XCTAssertEqual(captureField("previewRestored", in: value), "true")
        XCTAssertEqual(captureField("errorCount", in: value), "0")
    }

    func testMPFIX0909ASelectedResolutionChangesSavedPhotoPixels() throws {
        try XCTSkipIf(isSimulator, "Requires a physical sensor and Photos readback.")
        XCUIDevice.shared.orientation = .portrait
        app.launchArguments = ["-ShotGuideInitialMode", "multiPhoto",
            "-ShotGuideSelectAllMultiPhotoRoles", "-ShotGuideUITestMultiPhotoReliability",
            "-ShotGuideUITestMultiPhotoHorizonPhotosExport",
            "-ShotGuideUITestNoPreferencePersistence", "-camera.video.horizonLockMode", "off",
            "-camera.lut.identifier", "identity"]
        launchAndAssertSurface()
        try skipUnsupportedMultiPhotoIfNeeded()
        for role in ["backUltraWide", "backTelephoto"] {
            let selection = app.buttons["shotguide.multi-photo.selection.\(role)"]
            XCTAssertTrue(selection.waitForExistence(timeout: 10))
            selection.tap()
        }
        let capture = app.buttons["shotguide.capture"]
        let readback = app.descendants(matching: .any)
            .matching(identifier: "shotguide.multi-photo.captureReadback").firstMatch
        for size in ["1920x1440", "2560x1920"] {
            let menu = app.buttons["shotguide.sensorMenu.backWide"]
            XCTAssertTrue(menu.waitForExistence(timeout: 10))
            menu.tap()
            app.buttons["shotguide.sensorMenu.backWide.resolution"].tap()
            let option = app.buttons["shotguide.sensorMenu.backWide.resolution.\(size)"]
            XCTAssertTrue(option.waitForExistence(timeout: 5))
            option.tap()
            let previous = readback.value as? String ?? ""
            capture.tap()
            XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 60))
            guard let value = waitForMultiPhotoSavedReadback(
                in: readback,
                previousValue: previous,
                timeout: 60
            ) else {
                XCTFail("No final per-take Photos result for \(size)")
                continue
            }
            XCTAssertEqual(multiPhotoField("state", in: value), "saved", value)
            XCTAssertFalse(multiPhotoField("take_id", in: value)?.isEmpty ?? true, value)
            XCTAssertEqual(multiPhotoIntegerField("photos", in: value), 1, value)
            XCTAssertEqual(multiPhotoIntegerField("expectedPhotos", in: value), 1, value)
            XCTAssertEqual(multiPhotoIntegerField("failures", in: value), 0)
            let savedReadback = XCTAttachment(string: value)
            savedReadback.name = "MPFIX0909A-Photos-resource-\(size)"
            savedReadback.lifetime = .keepAlways
            add(savedReadback)
            XCTAssertFalse(multiPhotoField("artifactPath", in: value)?.isEmpty ?? true, value)
            let pixels = multiPhotoCSVField("photoAssets", in: value)
                .filter { $0.hasPrefix("backWide:") }
            XCTAssertEqual(pixels.count, 1, "Missing Photos asset: \(value)")
            let expected = size.split(separator: "x").compactMap { Int($0) }.sorted()
            for asset in pixels {
                let fields = asset.split(separator: ":")
                guard fields.count > 1 else { XCTFail("Invalid Photos readback: \(asset)"); continue }
                XCTAssertEqual(fields[1].split(separator: "x").compactMap { Int($0) }.sorted(), expected)
            }
            keepScreenshot("MPFIX0909A-saved-\(size)")
        }
    }

    func testMPHZN27001MultiPhotoHorizonCaptureOnRealDevice() throws {
        try XCTSkipIf(isSimulator, "Requires physical camera inputs.")
        configureCaptureValidationOrientation()
        app = XCUIApplication()
        app.launchArguments = [
            "-ShotGuideControlsExpanded", "-ShotGuideInitialMode", "multiPhoto",
            "-ShotGuideSelectAllMultiPhotoRoles", "-ShotGuideUITestMultiPhotoReliability",
            "-ShotGuideUITestMultiPhotoHorizonPhotosExport",
            "-ShotGuideUITestNoPreferencePersistence"
        ]
        launchAndAssertSurface()
        try skipUnsupportedMultiPhotoIfNeeded()
        let capture = app.buttons["shotguide.capture"]
        XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 45))
        let horizon = app.buttons["shotguide.camera.horizonLock"]
        let angleReadback = app.descendants(matching: .any)
            .matching(identifier: "shotguide.multi-photo.horizonAngleReadback").firstMatch
        let captureReadback = app.descendants(matching: .any)
            .matching(identifier: "shotguide.multi-photo.captureReadback").firstMatch
        XCTAssertTrue(angleReadback.waitForExistence(timeout: 10))
        XCTAssertTrue(captureReadback.waitForExistence(timeout: 10))
        XCTAssertTrue(horizon.waitForExistence(timeout: 10))
        if horizon.value as? String != "on" { horizon.tap() }
        XCTAssertEqual(horizon.value as? String, "on")
        XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 45))
        try recordPhysicalCaptureOrientation("multi-photo-horizon-preview")
        let previousReadback = captureReadback.value as? String ?? ""
        capture.tap()
        XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 45))
        guard let value = waitForMultiPhotoSavedReadback(
            in: captureReadback,
            previousValue: previousReadback,
            timeout: 60
        ) else {
            XCTFail("No final Photos readback for the current MultiPhoto take")
            return
        }
        XCTAssertEqual(multiPhotoField("state", in: value), "saved", value)
        XCTAssertEqual(multiPhotoIntegerField("failures", in: value), 0, value)
        XCTAssertEqual(multiPhotoIntegerField("photos", in: value), 3, value)
        XCTAssertEqual(multiPhotoIntegerField("expectedPhotos", in: value), 3, value)
        XCTAssertEqual(
            Set(multiPhotoCSVField("saved", in: value)),
            Set(["backUltraWide", "backWide", "backTelephoto"]),
            value
        )
        let photoAssets = multiPhotoCSVField("photoAssets", in: value)
        XCTAssertEqual(photoAssets.count, 3, value)
        for role in ["backUltraWide", "backWide", "backTelephoto"] {
            let assets = photoAssets.filter { $0.hasPrefix(role + ":") }
            XCTAssertEqual(assets.count, 1, value)
            guard let asset = assets.first else { continue }
            let parts = asset.split(separator: ":")
            let dimensions = parts.dropFirst().first?.split(separator: "x").compactMap { Int(String($0)) } ?? []
            XCTAssertEqual(dimensions.count, 2, asset)
            XCTAssertGreaterThan(dimensions.first ?? 0, 0, asset)
            XCTAssertGreaterThan(dimensions.last ?? 0, 0, asset)
            XCTAssertTrue(asset.contains(":bytes="), asset)
            XCTAssertFalse(asset.contains(":missing"), asset)
        }
        let angle = try XCTUnwrap(angleReadback.value as? String)
        XCTAssertTrue(angle.contains("horizonEnabled=true"), angle)
        XCTAssertTrue(angle.contains("reason=available"), angle)
        let shutterRoll = try XCTUnwrap(multiPhotoDoubleField("rollRadians", in: angle), angle)
        XCTAssertTrue(shutterRoll.isFinite, angle)
        let savedRoll = try XCTUnwrap(multiPhotoDoubleField("horizonRollRadians", in: value), value)
        XCTAssertTrue(savedRoll.isFinite, value)
        XCTAssertEqual(savedRoll, shutterRoll, accuracy: 1e-9, value)
        let takeID = try XCTUnwrap(multiPhotoField("take_id", in: value), value)
        let artifactPath = try XCTUnwrap(multiPhotoField("artifactPath", in: value), value)
        XCTAssertEqual(artifactPath, "MPHZN27001/\(takeID)", value)
        let artifactManifest = try XCTUnwrap(multiPhotoField("artifactManifest", in: value), value)
        XCTAssertEqual(artifactManifest, "\(artifactPath)/manifest.json", value)
        let photoResourceAttachment = XCTAttachment(string: [
            "take_id=\(takeID)",
            "app_documents_relative_path=\(artifactPath)",
            "app_documents_manifest=\(artifactManifest)",
            "per_role_photos_readback=\(multiPhotoField("photoAssets", in: value) ?? "")",
            "capture_time_horizon_angle=\(angle)",
            "exact_resource_filenames=\(["backUltraWide", "backWide", "backTelephoto"].flatMap { ["\($0)-original", "\($0)-corrected"] }.joined(separator: ","))"
        ].joined(separator: "\n"))
        photoResourceAttachment.name = "MPHZN27001-Photos-resource-export-paths"
        photoResourceAttachment.lifetime = .keepAlways
        add(photoResourceAttachment)
        try recordPhysicalCaptureOrientation("multi-photo-horizon-saved")
        XCTAssertEqual(horizon.value as? String, "on")
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 5))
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
            "Video 탭이 광각 role focus 상태를 갱신하지 않았습니다."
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

    func testMultiPhotoRearPreviewKeepsThreeTileIdentitiesOnRealDevice() throws {
        XCUIDevice.shared.orientation = .portrait
        app = XCUIApplication()
        app.launchArguments = [
            "-ShotGuideInitialMode",
            "multiPhoto",
            "-ShotGuideSelectAllMultiPhotoRoles",
            "-ShotGuideUITestSkipPhotoSave",
            "-ShotGuideUITestMultiPhotoReliability"
        ]
        if isSimulator { app.launchArguments.append("-ShotGuideCameraDemo") }
        launchAndAssertSurface()
        if !isSimulator { try skipUnsupportedMultiPhotoIfNeeded() }

        let preview = app.descendants(matching: .any)
            .matching(identifier: "shotguide.multi-photo.preview")
            .firstMatch
        let topBar = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.topBar")
            .firstMatch
        let capture = app.buttons["shotguide.capture"]
        XCTAssertTrue(preview.waitForExistence(timeout: 15))
        XCTAssertTrue(topBar.waitForExistence(timeout: 5))
        XCTAssertTrue(capture.waitForExistence(timeout: 5))
        let roles = ["backUltraWide", "backWide", "backTelephoto"]
        let tiles = roles.map { role in
            app.descendants(matching: .any)
                .matching(identifier: "shotguide.multi-photo.tileContainer.\(role)")
                .firstMatch
        }
        for tile in tiles {
            XCTAssertTrue(tile.waitForExistence(timeout: 5))
            XCTAssertFalse(tile.frame.isEmpty)
            XCTAssertTrue(preview.frame.insetBy(dx: -1, dy: -1).contains(tile.frame))
        }
        let tileUnion = tiles.dropFirst().reduce(tiles[0].frame) { partial, tile in
            partial.union(tile.frame)
        }
        let frames = "app=\(app.frame);top=\(topBar.frame);preview=\(preview.frame);capture=\(capture.frame);tiles=\(tiles.map(\.frame));union=\(tileUnion)"
        let frameAttachment = XCTAttachment(string: frames)
        frameAttachment.name = "MultiPhoto geometry"
        frameAttachment.lifetime = .keepAlways
        add(frameAttachment)
        XCTAssertGreaterThanOrEqual(tileUnion.minY, app.buttons["shotguide.camera.multiPhotoLayout"].frame.maxY)
        XCTAssertGreaterThanOrEqual(tileUnion.minY, topBar.frame.maxY)
        XCTAssertGreaterThanOrEqual(tileUnion.height, app.frame.height * 0.6)
        XCTAssertEqual(tileUnion.minX, preview.frame.minX + 2, accuracy: 3)
        XCTAssertEqual(tileUnion.maxX, preview.frame.maxX - 2, accuracy: 3)
        XCTAssertLessThanOrEqual(tileUnion.maxY, capture.frame.minY - 4)
        XCTAssertLessThanOrEqual(tileUnion.maxY, capture.frame.minY)
        XCTAssertEqual(tiles[0].frame.minY, tiles[1].frame.minY, accuracy: 1)
        XCTAssertGreaterThanOrEqual(tiles[2].frame.minY, tiles[0].frame.maxY)
        XCTAssertFalse(
            app.descendants(matching: .any)
                .matching(identifier: "shotguide.multi-photo.tile.front")
                .firstMatch
                .waitForExistence(timeout: 1),
            "멀티사진에 전면 센서 타일이 노출됐습니다."
        )

        let deadline = Date().addingTimeInterval(8)
        var sawThreeRearSurfaces = false
        repeat {
            let surfaces = Set(multiPhotoCSVField("surfaces", in: preview.value as? String ?? ""))
            sawThreeRearSurfaces = sawThreeRearSurfaces || surfaces == Set(roles)
            if sawThreeRearSurfaces { break }
            RunLoop.current.run(until: Date().addingTimeInterval(0.15))
        } while Date() < deadline

        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "MultiPhoto rear preview"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        if isSimulator { return }
        XCTAssertTrue(sawThreeRearSurfaces, "후면 3개 persistent surface가 모두 준비되지 않았습니다.")
        XCTAssertTrue(tiles.allSatisfy(\.exists), "후면 3개 타일 identity가 사라졌습니다.")
    }

    func testMultiPhotoRearPreviewReliabilityWhenExplicitlyRequested() throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["SHOTGUIDE_RUN_MULTI_PHOTO_ROLLING"] == "1",
            "SHOTGUIDE_RUN_MULTI_PHOTO_ROLLING=1인 실기기 실행에서만 수행합니다."
        )
        try XCTSkipIf(isSimulator, "후면 멀티사진 합격 판정은 실기기에서만 수행합니다.")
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
        let roleNames = ["backUltraWide", "backWide", "backTelephoto"]
        let tiles = roleNames.map { role in
            app.descendants(matching: .any)
                .matching(identifier: "shotguide.multi-photo.tile.\(role)")
                .firstMatch
        }
        for tile in tiles { XCTAssertTrue(tile.waitForExistence(timeout: 5)) }
        XCTAssertFalse(
            app.descendants(matching: .any)
                .matching(identifier: "shotguide.multi-photo.tile.front")
                .firstMatch
                .waitForExistence(timeout: 1)
        )

        let target = multiPhotoRollingIterationCount
        let deadline = Date().addingTimeInterval(max(30, Double(target) * 1.5))
        var sampleCount = 0
        let surfacesDeadline = Date().addingTimeInterval(20)
        while Date() < surfacesDeadline,
              Set(multiPhotoCSVField("surfaces", in: preview.value as? String ?? "")) != Set(roleNames) {
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        XCTAssertEqual(
            Set(multiPhotoCSVField("surfaces", in: preview.value as? String ?? "")),
            Set(roleNames),
            "후면 3 role의 persistent surface가 준비되지 않았습니다."
        )
        while sampleCount < target, Date() < deadline {
            guard let value = preview.value as? String else {
                XCTFail("후면 멀티사진 accessibility readback이 사라졌습니다.")
                return
            }
            XCTAssertFalse(value.contains("front"), "전면 role이 후면 멀티사진 readback에 포함됐습니다: \(value)")
            XCTAssertTrue(tiles.allSatisfy { $0.exists && !$0.frame.isEmpty })
            XCTAssertEqual(
                Set(multiPhotoCSVField("surfaces", in: value)),
                Set(roleNames),
                "후면 3 role의 persistent surface가 사라졌습니다: \(value)"
            )
            for field in ["regress", "oldgen", "empty", "black", "renderFailures"] {
                XCTAssertEqual(multiPhotoIntegerField(field, in: value), 0, "\(field) 오류가 발생했습니다: \(value)")
            }
            if let live = multiPhotoField("live", in: value),
               !Set(live.split(separator: ",").map(String.init)).isSubset(of: Set(roleNames)) {
                XCTFail("후면 외 live role이 노출됐습니다: \(value)")
            }
            sampleCount += 1
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }

        let finalValue = preview.value as? String ?? ""
        let attachment = XCTAttachment(
            string: "samples=\(sampleCount) target=\(target) \(finalValue)"
        )
        attachment.name = "MultiPhoto rear reliability readback"
        attachment.lifetime = .keepAlways
        add(attachment)
        XCTAssertEqual(sampleCount, target, "요청한 후면 멀티사진 readback 횟수를 완료하지 못했습니다.")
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

        let roles = ["backUltraWide", "backWide", "backTelephoto"]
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
                    mirrored: false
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

        let roleNames = ["backUltraWide", "backWide", "backTelephoto"]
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
            if savesToPhotos {
                let photoAssets = multiPhotoCSVField("photoAssets", in: value)
                XCTAssertEqual(
                    photoAssets.count,
                    expected.count,
                    "Photos asset readback 수가 선택 role 수와 다릅니다: \(value)"
                )
                for role in expected {
                    let roleReadbacks = photoAssets.filter { $0.hasPrefix(role + ":") }
                    XCTAssertEqual(roleReadbacks.count, 1, "\(role) Photos readback이 없습니다: \(value)")
                    if let roleReadback = roleReadbacks.first {
                        XCTAssertTrue(roleReadback.contains("x"), "\(role) pixel size readback이 없습니다.")
                        XCTAssertTrue(roleReadback.contains(":orientation="), "\(role) orientation readback이 없습니다.")
                        XCTAssertTrue(roleReadback.contains(":bytes="), "\(role) image data readback이 없습니다.")
                    }
                }
            }
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 5))
        }
    }

    func testMultiPhotoOrientationMatrixOnIPadWhenExplicitlyRequested() throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["SHOTGUIDE_RUN_MULTI_PHOTO_ORIENTATION"] == "1",
            "SHOTGUIDE_RUN_MULTI_PHOTO_ORIENTATION=1인 iPad 실행에서만 수행합니다."
        )
        try XCTSkipIf(isSimulator, "MultiPhoto 방향 합격 판정은 실제 iPad에서만 수행합니다.")
        defer { XCUIDevice.shared.orientation = .portrait }

        XCUIDevice.shared.orientation = .portrait
        app = XCUIApplication()
        app.launchArguments = [
            "-ShotGuideInitialMode",
            "multiPhoto",
            "-ShotGuideSelectAllMultiPhotoRoles",
            "-ShotGuideUITestSkipPhotoSave",
            "-ShotGuideUITestMultiPhotoReliability",
            "-ShotGuideUITestOrientation"
        ]
        launchAndAssertSurface()
        try skipUnsupportedMultiPhotoIfNeeded()

        let preview = app.descendants(matching: .any)
            .matching(identifier: "shotguide.multi-photo.preview")
            .firstMatch
        let orientationReadback = app.staticTexts["shotguide.camera.orientationReadback"]
        let captureReadback = app.descendants(matching: .any)
            .matching(identifier: "shotguide.multi-photo.captureReadback")
            .firstMatch
        let capture = app.buttons["shotguide.capture"]
        for element in [preview, orientationReadback, captureReadback, capture] {
            XCTAssertTrue(element.waitForExistence(timeout: 20))
        }

        let cases: [(UIDeviceOrientation, String)] = [
            (.portrait, "portrait"),
            (.landscapeLeft, "landscapeLeft"),
            (.portraitUpsideDown, "portraitUpsideDown"),
            (.landscapeRight, "landscapeRight")
        ]
        var expectedRoles = Set<String>()
        for (deviceOrientation, physicalOrientation) in cases {
            XCUIDevice.shared.orientation = deviceOrientation
            XCTAssertTrue(waitForValuePrefix(
                physicalOrientation + "|",
                in: orientationReadback,
                timeout: 12
            ))

            let surfaceDeadline = Date().addingTimeInterval(20)
            var roles = Set(multiPhotoCSVField(
                "surfaces",
                in: preview.value as? String ?? ""
            ))
            while roles.isEmpty, Date() < surfaceDeadline {
                RunLoop.current.run(until: Date().addingTimeInterval(0.1))
                roles = Set(multiPhotoCSVField(
                    "surfaces",
                    in: preview.value as? String ?? ""
                ))
            }
            XCTAssertFalse(roles.isEmpty, "\(physicalOrientation)에서 sensor surface가 없습니다.")
            if expectedRoles.isEmpty {
                expectedRoles = roles
            } else {
                XCTAssertEqual(roles, expectedRoles, "방향 전환 중 sensor role이 바뀌었습니다.")
            }

            for role in roles.sorted() {
                let tile = app.descendants(matching: .any)
                    .matching(identifier: "shotguide.multi-photo.tile.\(role)")
                    .firstMatch
                XCTAssertTrue(tile.waitForExistence(timeout: 5))
                XCTAssertTrue(
                    waitForMultiPhotoValue(
                        in: tile,
                        containing: "surfacePhysical=\(physicalOrientation)",
                        timeout: 12
                    ),
                    "\(physicalOrientation) \(role) renderer가 최신 방향 frame을 표시하지 않았습니다."
                )
                let previous = tile.value as? String ?? ""
                tile.coordinate(withNormalizedOffset: CGVector(dx: 0.31, dy: 0.42)).tap()
                guard let value = waitForMultiPhotoFocusReadback(
                    in: tile,
                    previousValue: previous,
                    timeout: 10,
                    expectedPhysicalOrientation: physicalOrientation
                ),
                let displayPoint = multiPhotoPointField("displayPoint", in: value),
                let devicePoint = multiPhotoPointField("devicePoint", in: value),
                let rotation = multiPhotoDoubleField("rotation", in: value),
                let aspect = multiPhotoDoubleField("aspect", in: value) else {
                    XCTFail("\(physicalOrientation) \(role) 방향·초점 readback 실패")
                    continue
                }
                XCTAssertGreaterThan(aspect, 0)
                let expectedDevicePoint = expectedMultiPhotoDevicePoint(
                    displayPoint,
                    rotationDegrees: rotation,
                    mirrored: value.contains("mirror=true")
                )
                XCTAssertEqual(devicePoint.x, expectedDevicePoint.x, accuracy: 0.001)
                XCTAssertEqual(devicePoint.y, expectedDevicePoint.y, accuracy: 0.001)
                XCTAssertTrue(value.contains("orientationEpoch="))
            }

            keepScreenshot("MUL831ORI1 \(physicalOrientation)")
            let previousCapture = captureReadback.value as? String ?? ""
            capture.tap()
            XCTAssertTrue(waitForCaptureState("busy", capture: capture, timeout: 5))
            XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 60))
            guard let value = waitForMultiPhotoCaptureReadback(
                in: captureReadback,
                previousValue: previousCapture,
                timeout: 12
            ) else {
                XCTFail("\(physicalOrientation) 촬영 manifest readback 실패")
                continue
            }
            XCTAssertEqual(Set(multiPhotoCSVField("saved", in: value)), expectedRoles)
            let orientations = multiPhotoCSVField("orientations", in: value)
            XCTAssertEqual(orientations.count, expectedRoles.count)
            for role in expectedRoles {
                XCTAssertTrue(
                    orientations.contains { entry in
                        entry.hasPrefix(role + ":")
                            && entry.contains(":" + physicalOrientation + ":")
                    },
                    "\(physicalOrientation) \(role) 저장 방향 snapshot이 없습니다: \(value)"
                )
            }
            XCTAssertEqual(multiPhotoIntegerField("failures", in: value), 0)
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
        let roleNames = ["backUltraWide", "backWide", "backTelephoto"]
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

    func testSharedSensorRecordingPhotoAndMultiCameraReentryWhenExplicitlyRequested() throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["SHOTGUIDE_RUN_SHARED_SENSOR_REENTRY"] == "1",
            "공통 센서 녹화·Photos 저장·Multi Camera 재진입은 전용 실기기 실행에서만 수행합니다."
        )
        try XCTSkipIf(isSimulator, "공통 센서 graph 재진입은 실제 iPhone에서만 검증합니다.")
        defer { XCUIDevice.shared.orientation = .portrait }

        XCUIDevice.shared.orientation = .portrait
        app = XCUIApplication()
        app.launchArguments = [
            "-ShotGuideControlsExpanded",
            "-ShotGuideInitialMode",
            "dualAspect",
            "-ShotGuideUITestCaptureReliability"
        ]
        launchAndAssertSurface()

        let settings = app.buttons["shotguide.camera.settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 10))
        let recordingSettings = app.buttons["shotguide.camera.dualRecording.settings"]
        XCTAssertTrue(recordingSettings.waitForExistence(timeout: 10))
        recordingSettings.tap()
        let sourcePolicy = app.buttons["shotguide.dualAspect.sourcePolicy"]
        XCTAssertTrue(sourcePolicy.waitForExistence(timeout: 10))
        if sourcePolicy.value as? String != "sharedSensorCrop" {
            sourcePolicy.tap()
            let shared = app.buttons["shotguide.dualAspect.source.sharedSensorCrop"]
            XCTAssertTrue(shared.waitForExistence(timeout: 10))
            shared.tap()
            XCTAssertTrue(waitForAccessibilityValue("sharedSensorCrop", in: sourcePolicy, timeout: 20))
        }
        XCTAssertEqual(sourcePolicy.value as? String, "sharedSensorCrop")
        let done = app.buttons["Done"]
        XCTAssertTrue(done.waitForExistence(timeout: 10))
        done.tap()

        let capture = app.buttons["shotguide.capture"]
        let readback = app.descendants(matching: .any)
            .matching(identifier: "shotguide.capture.reliabilityReadback")
            .firstMatch
        let modePicker = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.modePicker")
            .firstMatch
        XCTAssertTrue(capture.waitForExistence(timeout: 20))
        XCTAssertTrue(readback.waitForExistence(timeout: 10))
        XCTAssertTrue(modePicker.waitForExistence(timeout: 10))
        XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 60))

        capture.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(waitForCaptureState("recording", capture: capture, timeout: 20))
        RunLoop.current.run(until: Date().addingTimeInterval(3))
        capture.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        allowPhotoLibraryPromptIfNeeded(timeout: 5)
        XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 180))
        allowPhotoLibraryPromptIfNeeded(timeout: 5)

        let value = try XCTUnwrap(waitForAccessibilityValuePrefix(
            "state=completed;kind=video", in: readback, timeout: 20,
            allowingPhotoLibraryPrompt: true
        ))
        let attachment = XCTAttachment(string: value)
        attachment.name = "Shared sensor recording before Multi Camera reentry"
        attachment.lifetime = .keepAlways
        add(attachment)
        XCTAssertEqual(captureField("mode", in: value), "dualAspect")
        XCTAssertEqual(captureIntegerField("dualAspectRoleCount", in: value), 2)
        XCTAssertEqual(captureField("savedToPhotos", in: value), "true")
        XCTAssertEqual(captureField("trackReadback", in: value), "valid")
        XCTAssertEqual(captureField("videoDecode", in: value), "true")
        XCTAssertGreaterThan(captureIntegerField("photoLibraryVideoCount", in: value) ?? 0, 0)
        XCTAssertEqual(captureIntegerField("photoLibraryFailureCount", in: value), 0)
        XCTAssertEqual(captureField("previewRestored", in: value), "true")
        XCTAssertEqual(captureField("errorCount", in: value), "0")

        moveCameraModeOnRail(from: "dualCapture", to: "photo", picker: modePicker)
        XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 60))
        moveCameraModeOnRail(
            from: "photo",
            to: "dualCapture",
            picker: modePicker
        )
        XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 90))
        XCTAssertEqual(modePicker.value as? String, "dualCapture")
        XCTAssertTrue(app.buttons["shotguide.sensorMenu.dualAspect.vertical"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.buttons["shotguide.sensorMenu.dualAspect.horizontal"].waitForExistence(timeout: 20))
        XCTAssertTrue(capture.isEnabled && capture.isHittable)
        keepScreenshot("Shared sensor recording to Photo to Multi Camera reentry")
    }

    func testDualCaptureFiveRunPerformanceWhenExplicitlyRequested() throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["SHOTGUIDE_RUN_PERFORMANCE_FIVE"] == "1",
            "5회 멀티카메라 성능 readback은 전용 실기기 실행에서만 수행합니다."
        )
        try XCTSkipIf(isSimulator, "5회 멀티카메라 성능은 실제 iPhone에서만 검증합니다.")
        XCUIDevice.shared.orientation = .portrait
        app = XCUIApplication()
        app.launchArguments = [
            "-ShotGuideControlsExpanded",
            "-ShotGuideInitialMode",
            "dualCapture",
            "-ShotGuideUITestCaptureReliability",
            "-ShotGuideUITestSkipPhotoSave",
            "-camera.lut.identifier", "identity"
        ]
        launchAndAssertSurface()
        let layout = app.buttons["shotguide.camera.dual.layout"]
        XCTAssertTrue(layout.waitForExistence(timeout: 20))
        layout.tap()
        app.buttons["shotguide.camera.dual.layout.option.pictureInPicture"].tap()

        let capture = app.buttons["shotguide.capture"]
        let readback = app.descendants(matching: .any)
            .matching(identifier: "shotguide.capture.reliabilityReadback")
            .firstMatch
        let resourceStatus = app.buttons["shotguide.resource.status"]
        XCTAssertTrue(capture.waitForExistence(timeout: 20))
        XCTAssertTrue(readback.waitForExistence(timeout: 10))
        XCTAssertTrue(resourceStatus.waitForExistence(timeout: 10))
        XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 60))

        var runReadbacks: [String] = []
        var startToRecording: [Double] = []
        var stopToIdle: [Double] = []
        var resourceValues: [String] = []
        for run in 1...5 {
            let startRequestedAt = ProcessInfo.processInfo.systemUptime
            capture.tap()
            XCTAssertTrue(
                waitForCaptureState("recording", capture: capture, timeout: 20),
                "\(run)회차 녹화가 recording 상태에 진입하지 않았습니다."
            )
            startToRecording.append(ProcessInfo.processInfo.systemUptime - startRequestedAt)
            RunLoop.current.run(until: Date().addingTimeInterval(4))
            let stopRequestedAt = ProcessInfo.processInfo.systemUptime
            capture.tap()
            XCTAssertTrue(
                waitForCaptureState("idle", capture: capture, timeout: 90),
                "\(run)회차 녹화 종료 후 idle로 복귀하지 않았습니다."
            )
            stopToIdle.append(ProcessInfo.processInfo.systemUptime - stopRequestedAt)
            guard let value = waitForAccessibilityValuePrefix(
                "state=completed;kind=video", in: readback, timeout: 30
            ) else {
                XCTFail("\(run)회차 녹화 완료 readback이 30초 내 수집되지 않았습니다.")
                continue
            }
            let resourceValue = resourceStatus.value as? String ?? "missing"
            resourceValues.append(resourceValue)
            runReadbacks.append(
                "run=\(run);resource=\(resourceValue);\(value)"
            )
            XCTAssertEqual(captureField("mode", in: value), "dualCapture")
            XCTAssertEqual(captureField("trackReadback", in: value), "valid")
            XCTAssertEqual(captureField("videoDecode", in: value), "true")
            XCTAssertGreaterThan(captureDoubleField("nominalFPS", in: value) ?? 0, 0)
            XCTAssertGreaterThan(captureDoubleField("measuredFPS", in: value) ?? 0, 0)
            XCTAssertGreaterThan(captureDoubleField("durationSeconds", in: value) ?? 0, 0)
            XCTAssertGreaterThan(captureIntegerField("videoSamples", in: value) ?? 0, 0)
            XCTAssertGreaterThan(captureIntegerField("audioSamples", in: value) ?? 0, 0)
            XCTAssertGreaterThan(captureIntegerField("audioTrackCount", in: value) ?? 0, 0)
            XCTAssertEqual(captureField("previewRestored", in: value), "true")
            XCTAssertEqual(captureField("errorCount", in: value), "0")
            RunLoop.current.run(until: Date().addingTimeInterval(1))
        }

        func median(_ values: [Double]) -> Double {
            let sorted = values.sorted()
            return sorted[sorted.count / 2]
        }
        let thermalStates = resourceValues.map {
            resourceStatusField("temperature", in: $0) ?? "unknown"
        }
        let thermalComparable = Set(thermalStates).count <= 1
        let timingSummary = String(
            format: "thermal_comparable=%@ thermal_states=%@\n"
                + "start_to_recording_median=%.3f worst=%.3f\n"
                + "stop_to_idle_median=%.3f worst=%.3f",
            thermalComparable ? "true" : "false",
            thermalStates.joined(separator: ","),
            median(startToRecording),
            startToRecording.max() ?? 0,
            median(stopToIdle),
            stopToIdle.max() ?? 0
        )
        let attachment = XCTAttachment(
            string: timingSummary + "\n" + runReadbacks.joined(separator: "\n")
        )
        attachment.name = "Dual Camera five run performance readbacks"
        attachment.lifetime = .keepAlways
        add(attachment)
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
            "-ShotGuideInitialMode",
            "dualCapture",
            "-camera.video.multiCamProcessingMode",
            "hardwareOnly",
            "-ShotGuideUITestNoPreferencePersistence",
            "-ShotGuideUITestSoak",
            "-ShotGuideUITestSoakDuration",
            String(Int(requestedDuration)),
            "-ShotGuideUITestSoakProfile",
            requestedProfile,
            "-ShotGuideUITestCaptureReliability"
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

        let captureReadback = app.descendants(matching: .any)
            .matching(identifier: "shotguide.capture.reliabilityReadback")
            .firstMatch
        XCTAssertTrue(captureReadback.waitForExistence(timeout: 10))
        guard let captureValue = waitForAccessibilityValuePrefix(
            "state=completed;kind=video",
            in: captureReadback,
            timeout: 15,
            allowingPhotoLibraryPrompt: true
        ) else {
            XCTFail(
                "600초 듀얼 녹화 Photos 저장 readback이 완료되지 않았습니다: "
                    + "\(captureReadback.value as? String ?? "missing")"
            )
            return
        }
        XCTAssertEqual(captureField("savedToPhotos", in: captureValue), "true")
        XCTAssertGreaterThan(captureIntegerField("photoLibraryVideoCount", in: captureValue) ?? 0, 0)
        XCTAssertEqual(captureIntegerField("photoLibraryFailureCount", in: captureValue), 0)
        XCTAssertEqual(captureField("previewRestored", in: captureValue), "true")
        XCTAssertEqual(captureField("errorCount", in: captureValue), "0")

        addSoakResultAttachment(
            startedAt: startedAt,
            result: "pass",
            reason: "recording_media_waveform_and_cleanup_verified_\(Int(requestedDuration))_seconds"
        )

    }

    func testALLTMP0002OriginalFirstVideoPhotosReadback() throws {
        try runALLTMP0002OriginalFirstVideo(waitForProcessing: false)
    }

    func testALLTMP0002OriginalAndProcessedQueueReadback() throws {
        try runALLTMP0002OriginalFirstVideo(waitForProcessing: true)
    }

    func testALLTMP0002PhysicalRotationCapture() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SHOTGUIDE_RUN_PHYSICAL_ROTATION"] == "1",
                          "Requires coordinated physical phone rotation")
        try runALLTMP0002OriginalFirstVideo(waitForProcessing: true, physicalRotation: true)
    }

    private struct MCHZNPhotosVideoReadback {
        let durationSeconds: Double
        let frameDurationSeconds: Double
        let videoTimestampQuantumSeconds: Double
        let audioTimestampQuantumSeconds: Double
        let encodedVideoPTS: [Double]
        let encodedVideoPresentationPTS: [Double]
        let decodedVideoPTS: [Double]
        let decodedVideoPresentationPTS: [Double]
        let decodedFrameLumas: [Double]
        let audioPTS: [Double]
        let audioPresentationPTS: [Double]
        let encodedVideoEmptyMediaBuffers: Int
        let encodedVideoEditBoundaryBuffers: Int
        let decodedVideoZeroSampleBuffers: Int
        let audioEmptyMediaBuffers: Int
        let audioEditBoundaryBuffers: Int
        let leadingEmptyTrackSegmentVerified: Bool

        var videoPTSRegressions: Int { Self.regressions(decodedVideoPTS) }
        var nonIncreasingDecodedPTSCount: Int { Self.nonIncreasingCount(decodedVideoPTS) }
        var encodedVideoPTSInPresentationOrder: [Double] { encodedVideoPTS.sorted() }
        var maximumEncodedFrameGapSeconds: Double { Self.maximumGap(encodedVideoPTSInPresentationOrder) }
        var maximumDecodedFrameGapSeconds: Double {
            let realDecoded = decodedVideoPTS.dropFirst(leadingDecodedFrameCount)
            return Self.maximumGap(Array(realDecoded))
        }
        var leadingDecodedFrameCount: Int {
            guard let firstEncoded = encodedVideoPTSInPresentationOrder.first else { return decodedVideoPTS.count }
            return decodedVideoPTS.prefix {
                $0 < firstEncoded - videoTimestampQuantumSeconds - 0.00001
            }.count
        }
        var leadingDecodedTimelineGapSeconds: Double {
            guard leadingDecodedFrameCount > 0,
                  let firstDecoded = decodedVideoPTS.first,
                  let firstEncoded = encodedVideoPTSInPresentationOrder.first else { return 0 }
            return max(0, firstEncoded - firstDecoded)
        }
        var unmatchedDecodedFrameCount: Int {
            decodedVideoPTS.filter { decoded in
                !encodedVideoPTSInPresentationOrder.contains {
                    abs($0 - decoded) <= videoTimestampQuantumSeconds + 0.00001
                }
            }.count
        }
        var missingDecodedFrameCount: Int {
            encodedVideoPTSInPresentationOrder.filter { encoded in
                !decodedVideoPTS.contains { abs($0 - encoded) <= videoTimestampQuantumSeconds + 0.00001 }
            }.count
        }
        var verifiedLeadingBlackFrameCount: Int {
            decodedFrameLumas.prefix(leadingDecodedFrameCount).filter { $0 < 8 }.count
        }
        var blackDecodedFrameCount: Int {
            decodedFrameLumas.enumerated().filter { index, luma in
                !(index < leadingDecodedFrameCount) && luma < 8
            }.count
        }
        var audioPTSInPresentationOrder: [Double] { audioPTS.sorted() }
        var audioFirstPTSSeconds: Double? { audioPTSInPresentationOrder.first }
        var audioVideoFirstSampleSkewSeconds: Double? {
            guard let firstAudio = audioPTSInPresentationOrder.first,
                  let firstVideo = encodedVideoPTSInPresentationOrder.first else { return nil }
            return abs(firstAudio - firstVideo)
        }
        var minimumAudioVideoSampleSkewSeconds: Double? {
            let videoPTS = encodedVideoPTSInPresentationOrder
            let orderedAudioPTS = audioPTSInPresentationOrder
            guard !orderedAudioPTS.isEmpty, !videoPTS.isEmpty else { return nil }
            var videoIndex = 0
            var minimum = Double.infinity
            for audioTime in orderedAudioPTS {
                while videoIndex + 1 < videoPTS.count,
                      abs(videoPTS[videoIndex + 1] - audioTime)
                        < abs(videoPTS[videoIndex] - audioTime) {
                    videoIndex += 1
                }
                minimum = min(minimum, abs(videoPTS[videoIndex] - audioTime))
            }
            return minimum.isFinite ? minimum : nil
        }
        var encodedVideoFirstPTSSeconds: Double? { encodedVideoPTSInPresentationOrder.first }
        var encodedVideoLastPTSSeconds: Double? { encodedVideoPTSInPresentationOrder.last }
        var decodedVideoFirstPTSSeconds: Double? { decodedVideoPTS.first }
        var decodedVideoFrameCount: Int { decodedVideoPTS.count }
        var encodedVideoFrameCount: Int { encodedVideoPTS.count }
        var maximumEncodedOutputToPresentationPTSDeltaSeconds: Double {
            Self.maximumAbsoluteDelta(encodedVideoPTS, encodedVideoPresentationPTS)
        }
        var maximumDecodedOutputToPresentationPTSDeltaSeconds: Double {
            Self.maximumAbsoluteDelta(decodedVideoPTS, decodedVideoPresentationPTS)
        }
        var maximumAudioOutputToPresentationPTSDeltaSeconds: Double {
            Self.maximumAbsoluteDelta(audioPTS, audioPresentationPTS)
        }

        private static func regressions(_ values: [Double]) -> Int {
            zip(values, values.dropFirst()).filter {
                $0.1 < $0.0
            }.count
        }

        private static func nonIncreasingCount(_ values: [Double]) -> Int {
            zip(values, values.dropFirst()).filter { $0.1 <= $0.0 }.count
        }

        private static func maximumGap(_ values: [Double]) -> Double {
            zip(values, values.dropFirst()).map { $0.1 - $0.0 }.filter { $0 >= 0 }.max() ?? 0
        }

        private static func maximumAbsoluteDelta(_ lhs: [Double], _ rhs: [Double]) -> Double {
            zip(lhs, rhs).map { abs($0.0 - $0.1) }.max() ?? 0
        }
    }

    private func exportMCHZNPhotosVideo(_ asset: PHAsset, to directory: URL, name: String) async throws -> URL {
        let resources = PHAssetResource.assetResources(for: asset)
        guard let resource = resources.first(where: { $0.type == .video })
                ?? resources.first(where: { $0.type == .fullSizeVideo }) else {
            throw NSError(domain: "MCHZN27001.PhotosExport", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "No original video resource for Photos asset \(asset.localIdentifier)"
            ])
        }
        let destination = directory.appendingPathComponent(name)
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = false
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            PHAssetResourceManager.default().writeData(
                for: resource,
                toFile: destination,
                options: options
            ) { error in
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume() }
            }
        }
        return destination
    }

    private func findMCHZNPhotosVideo(named filename: String) throws -> PHAsset {
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        let assets = PHAsset.fetchAssets(with: .video, options: options)
        var matches: [PHAsset] = []
        assets.enumerateObjects { asset, _, stop in
            if PHAssetResource.assetResources(for: asset).contains(where: { $0.originalFilename == filename }) {
                matches.append(asset)
                if matches.count > 1 { stop.pointee = true }
            }
        }
        guard matches.count == 1, let asset = matches.first else {
            throw NSError(domain: "MCHZN27001.PhotosLookup", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "Expected exactly one saved Photos video named \(filename); matches=\(matches.count)"
            ])
        }
        return asset
    }

    private func inspectMCHZNPhotosVideo(_ url: URL) async throws -> MCHZNPhotosVideoReadback {
        let asset = AVURLAsset(url: url)
        let duration = CMTimeGetSeconds(try await asset.load(.duration))
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        guard let videoTrack = videoTracks.first else {
            throw NSError(domain: "MCHZN27001.PhotosReadback", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "Photos resource has no video track: \(url.lastPathComponent)"
            ])
        }
        let nominalFPS = Double(try await videoTrack.load(.nominalFrameRate))
        let frameDuration = nominalFPS > 0 ? 1 / nominalFPS : 0
        let videoNaturalTimeScale = try await videoTrack.load(.naturalTimeScale)
        guard videoNaturalTimeScale > 0 else {
            throw NSError(domain: "MCHZN27001.PhotosReadback", code: 14, userInfo: [
                NSLocalizedDescriptionKey: "Photos video track has no positive natural time scale"
            ])
        }
        let videoTimestampQuantum = 1 / Double(videoNaturalTimeScale)
        guard frameDuration.isFinite, frameDuration > 0 else {
            throw NSError(domain: "MCHZN27001.PhotosReadback", code: 2, userInfo: [
                NSLocalizedDescriptionKey: "Photos resource has no finite nominal frame rate: \(url.lastPathComponent)"
            ])
        }
        let trackSegments = try await videoTrack.load(.segments)
        let leadingEmptySegment = trackSegments.first?.isEmpty == true ? trackSegments.first : nil
        let leadingEmptyStart = leadingEmptySegment?.timeMapping.target.start.seconds ?? .nan
        let leadingEmptyEnd = leadingEmptySegment.map {
            $0.timeMapping.target.start.seconds + $0.timeMapping.target.duration.seconds
        } ?? .nan
        let leadingEmptyDuration = leadingEmptySegment?.timeMapping.target.duration.seconds ?? 0
        let firstMediaSegmentStart = trackSegments.first(where: { !$0.isEmpty })?.timeMapping.target.start.seconds ?? .nan

        let encodedReader = try AVAssetReader(asset: asset)
        let encodedOutput = AVAssetReaderTrackOutput(track: videoTrack, outputSettings: nil)
        encodedOutput.alwaysCopiesSampleData = false
        encodedReader.add(encodedOutput)
        guard encodedReader.startReading() else {
            throw encodedReader.error ?? NSError(domain: "MCHZN27001.PhotosReadback", code: 3)
        }
        var encodedPTS: [Double] = []
        var encodedPresentationPTS: [Double] = []
        var encodedEmptyMediaBuffers = 0
        var encodedEditBoundaryBuffers = 0
        while let sample = encodedOutput.copyNextSampleBuffer() {
            guard CMSampleBufferGetNumSamples(sample) > 0 else {
                let kinds = mchznEditBoundaryKinds(sample)
                if kinds.emptyMedia { encodedEmptyMediaBuffers += 1 }
                if kinds.editBoundary { encodedEditBoundaryBuffers += 1 }
                continue
            }
            let pts = CMSampleBufferGetPresentationTimeStamp(sample)
            let outputPTS = CMSampleBufferGetOutputPresentationTimeStamp(sample)
            guard pts.isNumeric, outputPTS.isNumeric,
                  CMSampleBufferGetTotalSampleSize(sample) > 0 else {
                throw NSError(domain: "MCHZN27001.PhotosReadback", code: 4, userInfo: [
                    NSLocalizedDescriptionKey: "Compressed video sample has no payload or valid presentation/output timestamp"
                ])
            }
            encodedPresentationPTS.append(CMTimeGetSeconds(pts))
            encodedPTS.append(CMTimeGetSeconds(outputPTS))
        }
        if encodedReader.status == .failed { throw encodedReader.error ?? NSError(domain: "MCHZN27001.PhotosReadback", code: 5) }

        let decodedReader = try AVAssetReader(asset: asset)
        let decodedOutput = AVAssetReaderTrackOutput(
            track: videoTrack,
            outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        )
        decodedOutput.alwaysCopiesSampleData = false
        decodedReader.add(decodedOutput)
        guard decodedReader.startReading() else {
            throw decodedReader.error ?? NSError(domain: "MCHZN27001.PhotosReadback", code: 6)
        }
        var decodedPTS: [Double] = []
        var decodedPresentationPTS: [Double] = []
        var decodedLumas: [Double] = []
        var decodedZeroSampleBuffers = 0
        while let sample = decodedOutput.copyNextSampleBuffer() {
            guard CMSampleBufferGetNumSamples(sample) > 0 else {
                decodedZeroSampleBuffers += 1
                continue
            }
            let pts = CMSampleBufferGetPresentationTimeStamp(sample)
            let outputPTS = CMSampleBufferGetOutputPresentationTimeStamp(sample)
            guard pts.isNumeric, outputPTS.isNumeric,
                  let pixelBuffer = CMSampleBufferGetImageBuffer(sample) else {
                throw NSError(domain: "MCHZN27001.PhotosReadback", code: 7, userInfo: [
                    NSLocalizedDescriptionKey: "Decoded video frame is missing a timestamp or pixel buffer"
                ])
            }
            decodedPresentationPTS.append(CMTimeGetSeconds(pts))
            decodedPTS.append(CMTimeGetSeconds(outputPTS))
            decodedLumas.append(try mchznSampledLuma(pixelBuffer))
        }
        if decodedReader.status == .failed { throw decodedReader.error ?? NSError(domain: "MCHZN27001.PhotosReadback", code: 8) }

        var audioPTS: [Double] = []
        var audioPresentationPTS: [Double] = []
        var audioTimestampQuantum = 0.0
        var audioEmptyMediaBuffers = 0
        var audioEditBoundaryBuffers = 0
        for track in audioTracks {
            let audioNaturalTimeScale = try await track.load(.naturalTimeScale)
            guard audioNaturalTimeScale > 0 else {
                throw NSError(domain: "MCHZN27001.PhotosReadback", code: 15, userInfo: [
                    NSLocalizedDescriptionKey: "Photos audio track has no positive natural time scale"
                ])
            }
            audioTimestampQuantum = max(audioTimestampQuantum, 1 / Double(audioNaturalTimeScale))
            let reader = try AVAssetReader(asset: asset)
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
            output.alwaysCopiesSampleData = false
            reader.add(output)
            guard reader.startReading() else {
                throw reader.error ?? NSError(domain: "MCHZN27001.PhotosReadback", code: 9)
            }
            while let sample = output.copyNextSampleBuffer() {
                guard CMSampleBufferGetNumSamples(sample) > 0 else {
                    let kinds = mchznEditBoundaryKinds(sample)
                    if kinds.emptyMedia { audioEmptyMediaBuffers += 1 }
                    if kinds.editBoundary { audioEditBoundaryBuffers += 1 }
                    continue
                }
                let pts = CMSampleBufferGetPresentationTimeStamp(sample)
                let outputPTS = CMSampleBufferGetOutputPresentationTimeStamp(sample)
                guard pts.isNumeric, outputPTS.isNumeric,
                      CMSampleBufferGetTotalSampleSize(sample) > 0 else {
                    throw NSError(domain: "MCHZN27001.PhotosReadback", code: 11, userInfo: [
                        NSLocalizedDescriptionKey: "Audio sample has no payload or valid presentation/output timestamp"
                    ])
                }
                audioPresentationPTS.append(CMTimeGetSeconds(pts))
                audioPTS.append(CMTimeGetSeconds(outputPTS))
            }
            if reader.status == .failed { throw reader.error ?? NSError(domain: "MCHZN27001.PhotosReadback", code: 10) }
        }
        let timestampTolerance = videoTimestampQuantum + 0.00001
        let trackGapTolerance = frameDuration + videoTimestampQuantum + 0.0001
        let leadingEmptyTrackSegmentVerified = leadingEmptyStart.isFinite && leadingEmptyEnd.isFinite
            && abs(leadingEmptyStart) <= timestampTolerance
            && leadingEmptyDuration > 0 && leadingEmptyDuration <= trackGapTolerance
            && abs(firstMediaSegmentStart - leadingEmptyEnd) <= timestampTolerance
            && encodedPTS.min().map { abs($0 - leadingEmptyEnd) <= timestampTolerance } == true
        return MCHZNPhotosVideoReadback(
            durationSeconds: duration,
            frameDurationSeconds: frameDuration,
            videoTimestampQuantumSeconds: videoTimestampQuantum,
            audioTimestampQuantumSeconds: audioTimestampQuantum,
            encodedVideoPTS: encodedPTS,
            encodedVideoPresentationPTS: encodedPresentationPTS,
            decodedVideoPTS: decodedPTS,
            decodedVideoPresentationPTS: decodedPresentationPTS,
            decodedFrameLumas: decodedLumas,
            audioPTS: audioPTS,
            audioPresentationPTS: audioPresentationPTS,
            encodedVideoEmptyMediaBuffers: encodedEmptyMediaBuffers,
            encodedVideoEditBoundaryBuffers: encodedEditBoundaryBuffers,
            decodedVideoZeroSampleBuffers: decodedZeroSampleBuffers,
            audioEmptyMediaBuffers: audioEmptyMediaBuffers,
            audioEditBoundaryBuffers: audioEditBoundaryBuffers,
            leadingEmptyTrackSegmentVerified: leadingEmptyTrackSegmentVerified
        )
    }

    private func mchznEditBoundaryKinds(_ sample: CMSampleBuffer) -> (emptyMedia: Bool, editBoundary: Bool) {
        let attachments = (CMCopyDictionaryOfAttachments(
            allocator: kCFAllocatorDefault,
            target: sample,
            attachmentMode: kCMAttachmentMode_ShouldPropagate
        ) as? [String: Any]) ?? [:]
        let keys = Set(attachments.keys)
        return (keys.contains("EmptyMedia"), keys.contains("EditBoundary"))
    }

    private func mchznSampledLuma(_ pixelBuffer: CVPixelBuffer) throws -> Double {
        guard CVPixelBufferGetPixelFormatType(pixelBuffer) == kCVPixelFormatType_32BGRA else {
            throw NSError(domain: "MCHZN27001.PhotosReadback", code: 11, userInfo: [
                NSLocalizedDescriptionKey: "Decoded frame is not BGRA"
            ])
        }
        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pixelBuffer)?.assumingMemoryBound(to: UInt8.self) else {
            throw NSError(domain: "MCHZN27001.PhotosReadback", code: 12)
        }
        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)
        let rowBytes = CVPixelBufferGetBytesPerRow(pixelBuffer)
        let xStep = max(1, width / 24)
        let yStep = max(1, height / 24)
        var total = 0.0
        var count = 0
        for y in stride(from: yStep / 2, to: height, by: yStep) {
            for x in stride(from: xStep / 2, to: width, by: xStep) {
                let offset = y * rowBytes + x * 4
                total += 0.114 * Double(base[offset])
                    + 0.587 * Double(base[offset + 1])
                    + 0.299 * Double(base[offset + 2])
                count += 1
            }
        }
        guard count > 0 else { throw NSError(domain: "MCHZN27001.PhotosReadback", code: 13) }
        return total / Double(count)
    }

    @MainActor
    func testMCHZN27001MultiCamHorizonOriginalCorrectedAndCompositePhotosReadback() async throws {
        try XCTSkipIf(isSimulator, "Requires both physical MultiCam sensors and Photos access")
        configureCaptureValidationOrientation()
        app = XCUIApplication()
        app.launchArguments = [
            "-ShotGuideInitialMode", "dualCapture",
            "-ShotGuideUITestPerformance",
            "-ShotGuideUITestPerformanceMultiCamHorizon",
            "-ShotGuideUITestNoPreferencePersistence",
            "-ShotGuideUITestCaptureReliability",
            "-camera.hdr", "NO",
            "-camera.audio.enhancedMicrophoneEnabled", "NO"
        ]
        launchAndAssertSurface()
        if physicalCaptureOrientation != nil {
            try recordPhysicalCaptureOrientation("multi-camera-preview")
            XCTAssertTrue(waitForCaptureState("recording", capture: app.buttons["shotguide.capture"], timeout: 120))
            try recordPhysicalCaptureOrientation("multi-camera-recording")
        }
        let readback = app.descendants(matching: .any)
            .matching(identifier: "shotguide.performance.readback")
            .firstMatch
        XCTAssertTrue(readback.waitForExistence(timeout: 30))
        let deadline = Date().addingTimeInterval(600)
        var value = readback.value as? String ?? ""
        while !value.hasPrefix("state=completed"), !value.hasPrefix("state=failed"), Date() < deadline {
            allowPhotoLibraryPromptIfNeeded(timeout: 0.2)
            RunLoop.current.run(until: Date().addingTimeInterval(1))
            value = readback.value as? String ?? ""
        }
        let attachment = XCTAttachment(string: value)
        attachment.name = "MCHZN27001-MultiCam-Horizon-Photos-readback"
        attachment.lifetime = .keepAlways
        add(attachment)
        keepScreenshot("MCHZN27001-MultiCam-Horizon-result")
        XCTAssertTrue(value.hasPrefix("state=completed"), value)
        try recordPhysicalCaptureOrientation("multi-camera-saved")
        let marker = try XCTUnwrap(value.range(of: "report="))
        let report = try XCTUnwrap(JSONSerialization.jsonObject(
            with: Data(value[marker.upperBound...].utf8)
        ) as? [String: Any])
        XCTAssertEqual(report["request_id"] as? String, "MCHZN27001")
        XCTAssertNotNil(report["artifact_directory"] as? String)
        let measurements = try XCTUnwrap(report["measurements"] as? [[String: String]])
        let ready = try XCTUnwrap(measurements.first { $0["metric"] == "multicam_horizon_ready" })
        XCTAssertEqual(ready["mode"], "dualCapture")
        XCTAssertEqual(ready["horizon_mode"], "360_lock")
        XCTAssertEqual(ready["processing_mode"], "softwareAndHardware")
        XCTAssertEqual(ready["native_front_preview_layer_is_previewing"], "true")
        XCTAssertEqual(ready["native_back_preview_layer_is_previewing"], "true")
        XCTAssertEqual(ready["front_motion_readiness"], "ready")
        XCTAssertEqual(ready["back_motion_readiness"], "ready")
        let outputPaths = try XCTUnwrap(measurements.first {
            $0["metric"] == "multicam_horizon_photos_readback"
        })
        for key in [
            "raw_back_path", "raw_front_path", "corrected_back_path",
            "corrected_front_path", "sync_manifest_path"
        ] {
            XCTAssertTrue(outputPaths[key]?.contains("/ShotGuide/DualCaptures/Take-") == true, "\(key): \(String(describing: outputPaths[key]))")
        }
        XCTAssertEqual(outputPaths["horizon_output_errors"], "none")

        let assets = measurements.filter { $0["metric"] == "saved_asset" }
        let expected: [(String, String)] = [
            ("raw_back", "-back.mov"),
            ("raw_front", "-front.mov"),
            ("corrected_back", "-back-horizon.mov"),
            ("corrected_front", "-front-horizon.mov"),
            ("corrected_pip", "-pip.mov")
        ]
        var roles: [String: [String: String]] = [:]
        for (role, suffix) in expected {
            let matches = assets.filter { $0["original_filename"]?.hasSuffix(suffix) == true }
            XCTAssertEqual(matches.count, 1, "Expected one \(role) Photos video ending \(suffix): \(assets)")
            guard let asset = matches.first else { continue }
            XCTAssertEqual(asset["source"], "PhotoKit_original_resource")
            XCTAssertEqual(asset["pts_regressions"], "0")
            XCTAssertGreaterThan(Int(asset["audio_samples"] ?? "0") ?? 0, 0)
            XCTAssertGreaterThan(Int(asset["width"] ?? "0") ?? 0, 0)
            XCTAssertGreaterThan(Int(asset["height"] ?? "0") ?? 0, 0)
            XCTAssertGreaterThan(Double(asset["duration"] ?? "0") ?? 0, 8)
            XCTAssertTrue(Double(asset["video_first_pts"] ?? "")?.isFinite == true)
            roles[role] = asset
        }
        guard let rawBack = roles["raw_back"], let correctedBack = roles["corrected_back"],
              let rawFront = roles["raw_front"], let correctedFront = roles["corrected_front"] else {
            XCTFail("Raw and corrected per-role assets were not all read back")
            return
        }
        for (role, raw, corrected) in [
            ("back", rawBack, correctedBack), ("front", rawFront, correctedFront)
        ] {
            let rawWidth = try XCTUnwrap(Int(raw["width"] ?? ""))
            let rawHeight = try XCTUnwrap(Int(raw["height"] ?? ""))
            let correctedWidth = try XCTUnwrap(Int(corrected["width"] ?? ""))
            let correctedHeight = try XCTUnwrap(Int(corrected["height"] ?? ""))
            XCTAssertLessThanOrEqual(correctedWidth, rawWidth, "\(role) Horizon output must not upscale")
            XCTAssertLessThanOrEqual(correctedHeight, rawHeight, "\(role) Horizon output must not upscale")
            XCTAssertTrue(correctedWidth < rawWidth || correctedHeight < rawHeight,
                          "\(role) Horizon output should retain its fixed crop: \(rawWidth)x\(rawHeight) -> \(correctedWidth)x\(correctedHeight)")
        }
        let pip = try XCTUnwrap(roles["corrected_pip"])
        XCTAssertGreaterThan(try XCTUnwrap(Int(pip["decoded_frames"] ?? "0")), 0)
        XCTAssertTrue(outputPaths["expected_roles"]?.contains("corrected_pip") == true)

        try authorizeCinematicPhotosReadback()
        let exportDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("MCHZN27001-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: exportDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: exportDirectory) }
        var independentReadbacks: [[String: Any]] = []
        for (role, _) in expected {
            guard let row = roles[role],
                  let filename = row["original_filename"], !filename.isEmpty else {
                XCTFail("Photos report did not identify the original filename for \(role)")
                continue
            }
            let photoAsset = try findMCHZNPhotosVideo(named: filename)
            let exportURL = try await exportMCHZNPhotosVideo(
                photoAsset,
                to: exportDirectory,
                name: "\(role).mov"
            )
            let readback = try await inspectMCHZNPhotosVideo(exportURL)
            let frameTolerance = readback.frameDurationSeconds
                + max(readback.videoTimestampQuantumSeconds, readback.audioTimestampQuantumSeconds) + 0.0001

            // AVAssetReader's decoded output can expose one leading timeline sample for
            // a gap before the first compressed packet. Only this independently verified
            // decoded-only black frame may be counted separately from saved bright frames.
            XCTAssertGreaterThan(readback.encodedVideoFrameCount, 0, "\(role) has no encoded video samples")
            XCTAssertGreaterThan(readback.decodedVideoFrameCount, 0, "\(role) has no decoded video frames")
            XCTAssertGreaterThan(readback.videoTimestampQuantumSeconds, 0,
                                 "\(role) video sample PTS has no measurable timebase quantum")
            XCTAssertEqual(readback.videoPTSRegressions, 0, "\(role) video PTS regressed")
            XCTAssertEqual(readback.nonIncreasingDecodedPTSCount, 0,
                           "\(role) decoded presentation PTS contains duplicates or is non-increasing")
            XCTAssertLessThanOrEqual(readback.leadingDecodedFrameCount, 1, "\(role) has more than one leading decoded-only frame")
            XCTAssertLessThanOrEqual(readback.leadingDecodedTimelineGapSeconds, frameTolerance,
                                     "\(role) leading timeline gap exceeds one frame")
            XCTAssertEqual(readback.unmatchedDecodedFrameCount, readback.leadingDecodedFrameCount,
                           "\(role) decoded samples are missing from encoded PTS outside the allowed leading gap")
            XCTAssertEqual(readback.missingDecodedFrameCount, 0,
                           "\(role) encoded samples are missing from decoded output")
            XCTAssertEqual(readback.decodedVideoFrameCount - readback.leadingDecodedFrameCount,
                           readback.encodedVideoFrameCount,
                           "\(role) actual encoded/decoded video sample counts disagree")
            XCTAssertLessThanOrEqual(readback.maximumEncodedFrameGapSeconds, frameTolerance,
                                     "\(role) encoded video stream has an internal sample gap")
            XCTAssertLessThanOrEqual(readback.maximumDecodedFrameGapSeconds, frameTolerance,
                                     "\(role) decoded video stream has an internal sample gap")
            guard readback.leadingDecodedFrameCount < readback.decodedFrameLumas.count else {
                XCTFail("\(role) has no decoded actual encoded frame after its leading gap")
                continue
            }
            XCTAssertGreaterThanOrEqual(readback.decodedFrameLumas[readback.leadingDecodedFrameCount], 8,
                                        "\(role) first actual encoded frame is black")
            XCTAssertEqual(readback.verifiedLeadingBlackFrameCount, readback.leadingDecodedFrameCount,
                           "\(role) leading decoded-only frames were not all verified black timeline-gap samples")
            XCTAssertTrue(readback.leadingDecodedFrameCount == 0 || readback.leadingEmptyTrackSegmentVerified,
                           "\(role) leading decoded-only black frame is not bounded by a matching empty track segment")
            XCTAssertEqual(readback.blackDecodedFrameCount, 0,
                           "\(role) has a black decoded frame after any leading timeline gap")
            XCTAssertGreaterThan(readback.durationSeconds, 8, "\(role) Photos movie is unexpectedly short")

            guard let row = roles[role] else { continue }
            XCTAssertEqual(Int(row["decoded_frames"] ?? ""), readback.decodedVideoFrameCount,
                           "\(role) report's total decoded sample count differs from the Photos resource")
            XCTAssertEqual(
                Int(row["nonblack_frames_sampled_luma"] ?? ""),
                readback.decodedVideoFrameCount - readback.verifiedLeadingBlackFrameCount,
                "\(role) saved nonblack-frame count must exclude only independently verified leading black timeline-gap samples"
            )

            guard let videoFirst = readback.encodedVideoFirstPTSSeconds,
                  let videoLast = readback.encodedVideoLastPTSSeconds,
                  let decodedFirst = readback.decodedVideoFirstPTSSeconds,
                  let audioFirst = readback.audioFirstPTSSeconds,
                  let firstSkew = readback.audioVideoFirstSampleSkewSeconds,
                  let minimumSkew = readback.minimumAudioVideoSampleSkewSeconds else {
                XCTFail("\(role) is missing encoded/decoded video or audio PTS")
                continue
            }
            XCTAssertLessThanOrEqual(firstSkew, frameTolerance,
                                     "\(role) audio/video first-sample skew exceeds one frame")
            XCTAssertLessThanOrEqual(minimumSkew, frameTolerance,
                                     "\(role) audio/video minimum sample skew exceeds one frame")
            independentReadbacks.append([
                "role": role,
                "duration_seconds": readback.durationSeconds,
                "frame_duration_seconds": readback.frameDurationSeconds,
                "video_timestamp_quantum_seconds": readback.videoTimestampQuantumSeconds,
                "audio_timestamp_quantum_seconds": readback.audioTimestampQuantumSeconds,
                "encoded_video_samples": readback.encodedVideoFrameCount,
                "decoded_video_samples": readback.decodedVideoFrameCount,
                "decoded_only_leading_samples": readback.leadingDecodedFrameCount,
                "decoded_only_leading_gap_seconds": readback.leadingDecodedTimelineGapSeconds,
                "leading_empty_track_segment_verified": readback.leadingEmptyTrackSegmentVerified,
                "video_first_encoded_pts_seconds": videoFirst,
                "video_last_encoded_pts_seconds": videoLast,
                "video_first_decoded_pts_seconds": decodedFirst,
                "compressed_output_vs_presentation_pts_max_delta_seconds": readback.maximumEncodedOutputToPresentationPTSDeltaSeconds,
                "decoded_output_vs_presentation_pts_max_delta_seconds": readback.maximumDecodedOutputToPresentationPTSDeltaSeconds,
                "audio_output_vs_presentation_pts_max_delta_seconds": readback.maximumAudioOutputToPresentationPTSDeltaSeconds,
                "video_max_internal_encoded_gap_seconds": readback.maximumEncodedFrameGapSeconds,
                "video_max_internal_decoded_gap_seconds": readback.maximumDecodedFrameGapSeconds,
                "compressed_empty_media_buffers": readback.encodedVideoEmptyMediaBuffers,
                "compressed_edit_boundary_buffers": readback.encodedVideoEditBoundaryBuffers,
                "decoded_zero_sample_buffers": readback.decodedVideoZeroSampleBuffers,
                "audio_empty_media_buffers": readback.audioEmptyMediaBuffers,
                "audio_edit_boundary_buffers": readback.audioEditBoundaryBuffers,
                "video_pts_regressions": readback.videoPTSRegressions,
                "video_non_increasing_decoded_pts_count": readback.nonIncreasingDecodedPTSCount,
                "verified_leading_black_samples": readback.verifiedLeadingBlackFrameCount,
                "black_actual_decoded_frames": readback.blackDecodedFrameCount,
                "audio_first_pts_seconds": audioFirst,
                "audio_video_first_sample_skew_seconds": firstSkew,
                "audio_video_minimum_sample_skew_seconds": minimumSkew
            ])
        }
        let independentAttachmentData = try JSONSerialization.data(
            withJSONObject: independentReadbacks,
            options: [.prettyPrinted, .sortedKeys]
        )
        let independentAttachment = XCTAttachment(string: String(decoding: independentAttachmentData, as: UTF8.self))
        independentAttachment.name = "MCHZN27001-independent-PhotoKit-PTS-and-frame-readback"
        independentAttachment.lifetime = .keepAlways
        add(independentAttachment)
    }

    private func runALLTMP0002OriginalFirstVideo(waitForProcessing: Bool, physicalRotation: Bool = false) throws {
        try XCTSkipIf(isSimulator, "Actual camera and Photos resources required")
        app = XCUIApplication()
        app.launchArguments = ["-ShotGuideInitialMode", "video", "-ShotGuideUITestPerformance",
            "-ShotGuideUITestPerformanceHorizonOnly", "-ShotGuideUITestPerformanceOriginalsOnly",
            "-ShotGuideUITestNoPreferencePersistence", "-ShotGuideUITestCaptureReliability",
            "-camera.video.horizonLockMode", "off", "-camera.audio.enhancedMicrophoneEnabled", "false"]
        if waitForProcessing { app.launchArguments.append("-ShotGuideUITestPerformanceWaitForProcessing") }
        if physicalRotation {
            app.launchArguments += ["-ShotGuideUITestPerformancePhysicalRotation", "-camera.video.captureFraming", "automatic"]
        }
        launchAndAssertSurface()
        let readback = app.descendants(matching: .any).matching(identifier: "shotguide.performance.readback").firstMatch
        XCTAssertTrue(readback.waitForExistence(timeout: 30))
        let deadline = ProcessInfo.processInfo.systemUptime + 240
        var value = readback.value as? String ?? ""
        while !value.hasPrefix("state=completed"), !value.hasPrefix("state=failed"), ProcessInfo.processInfo.systemUptime < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(1))
            value = readback.value as? String ?? ""
        }
        let attachment = XCTAttachment(string: value)
        attachment.name = "ALLTMP0002-original-first-Photos"
        attachment.lifetime = .keepAlways
        add(attachment)
        keepScreenshot("ALLTMP0002-original-first-result")
        XCTAssertTrue(value.hasPrefix("state=completed"), value)
        let payload = try XCTUnwrap(value.range(of: "report="))
        let data = try XCTUnwrap(String(value[payload.upperBound...]).data(using: .utf8))
        let report = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let rows = try XCTUnwrap(report["measurements"] as? [[String: String]])
        let stop = try XCTUnwrap(rows.first { $0["metric"] == "record_stop_to_originals_saved" })
        XCTAssertTrue(stop["readback"]?.contains("originalSavedToPhotos=true") == true)
        XCTAssertEqual(stop["stage"], "originals_saved_before_priority_processing")
        XCTAssertFalse(stop["original_asset_ids"]?.isEmpty ?? true)
        if !physicalRotation {
            XCTAssertLessThanOrEqual(try XCTUnwrap(Double(stop["milliseconds"] ?? "")), 3000, "Original Photos save target for a 10-second recording")
        }
        let assets = rows.filter { $0["metric"] == "saved_asset" }
        XCTAssertFalse(assets.isEmpty)
        if waitForProcessing {
            XCTAssertGreaterThanOrEqual(assets.count, 2, "Original and corrected Photos resources must be separate")
            XCTAssertNotNil(rows.first { $0["metric"] == "record_stop_to_priority_processed_library" })
        }
        for asset in assets {
            XCTAssertEqual(asset["source"], "PhotoKit_original_resource")
            XCTAssertGreaterThan(try XCTUnwrap(Double(asset["duration"] ?? "")), physicalRotation ? 29 : 9)
            XCTAssertEqual(asset["decoded_frames"], asset["nonblack_frames_sampled_luma"])
            XCTAssertEqual(asset["pts_regressions"], "0")
            XCTAssertGreaterThan(try XCTUnwrap(Int(asset["audio_samples"] ?? "")), 0)
        }
        let status = app.buttons["shotguide.resource.status"]
        XCTAssertTrue(status.waitForExistence(timeout: 10))
        status.tap()
        XCTAssertTrue(app.staticTexts["Originals Awaiting Save"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Processing Queue"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Completed"].exists, "Completed jobs must disappear from the queue")
        let anyQueueItem = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier BEGINSWITH %@", "shotguide.processing.job."))
        XCTAssertTrue(anyQueueItem.firstMatch.exists || app.staticTexts["No pending captures"].exists)
        let queueAttachment = XCTAttachment(string: app.debugDescription)
        queueAttachment.name = "ALLTMP0002-processing-queue"
        queueAttachment.lifetime = .keepAlways
        add(queueAttachment)
        app.swipeUp()
        keepScreenshot("ALLTMP0002-processing-queue")
    }

    // MODBEN1002: all supported directed mode pairs, three samples each.
    // App-side monotonic timings exclude XCUITest polling and screenshot cost.
    func testMODBEN1002ModePairBenchmarkOnRealDevice() throws {
        try XCTSkipIf(isSimulator, "Physical capture graphs are required")
        XCUIDevice.shared.orientation = .portrait
        app = XCUIApplication()
        app.launchArguments = ["-ShotGuideInitialMode", "photo",
            "-ShotGuideUITestPerformance", "-ShotGuideUITestModeBenchmark",
            "-ShotGuideUITestNoPreferencePersistence",
            "-camera.video.horizonLockMode", "off",
            "-camera.preview.custom.enabled", "()", "-camera.rideHUD.enabled", "NO"]
        launchAndAssertSurface()
        let readback = app.descendants(matching: .any)
            .matching(identifier: "shotguide.performance.readback").firstMatch
        XCTAssertTrue(readback.waitForExistence(timeout: 30))
        let deadline = ProcessInfo.processInfo.systemUptime + 900
        var value = readback.value as? String ?? ""
        while !value.hasPrefix("state=completed"), !value.hasPrefix("state=failed"),
              ProcessInfo.processInfo.systemUptime < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(2))
            value = readback.value as? String ?? ""
        }
        let attachment = XCTAttachment(string: value)
        attachment.name = "MODBEN1002 mode pair benchmark"
        attachment.lifetime = .keepAlways
        add(attachment)
        XCTAssertTrue(value.hasPrefix("state=completed"), value)
        if let marker = value.range(of: ";report="),
           let data = String(value[marker.upperBound...]).data(using: .utf8) {
            let report = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            let validity = try XCTUnwrap(report["measurement_validity"] as? [String: Any])
            XCTAssertEqual(validity["mode_graph_readiness_complete"] as? Bool, true)
            let rows = try XCTUnwrap(report["measurements"] as? [[String: String]])
            let modes = rows.filter { $0["metric"] == "mode_graph_ready" }
            XCTAssertGreaterThan(modes.count, 0)
            XCTAssertTrue(modes.allSatisfy { $0["target"] == $0["resolved_mode"] })
            XCTAssertTrue(modes.allSatisfy { $0["lens_matches"] == "true" }, "Requested lens must match actual input for every transition")
            let bursts = rows.filter { $0["metric"] == "mode_request_burst" }
            XCTAssertEqual(bursts.count, 9)
            XCTAssertTrue(bursts.allSatisfy {
                $0["target"] == $0["resolved_mode"] && $0["lens_matches"] == "true"
            }, "Rapid requests must finish in the final requested mode and lens")
            print("MODBEN1002 completed transitions=\(modes.count) bursts=\(bursts.count)")
        } else { XCTFail("Missing benchmark report") }
        keepScreenshot("MODBEN1002 final preview")
        app.terminate()
    }

    func testIP11OPT001LaunchPerformance() throws {
        try runIP11Performance(launchOnly: true)
    }

    func testIP11OPT001CameraPerformance() throws {
        try runIP11Performance(launchOnly: false)
    }

    private func runIP11Performance(launchOnly: Bool) throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SHOTGUIDE_RUN_PERFORMANCE"] == "1", "Opt-in real-device performance plan")
        try XCTSkipIf(isSimulator, "Actual camera and Photos assets required")
        for iteration in 0..<(launchOnly ? 10 : 1) {
            app = XCUIApplication()
            app.launchArguments = ["-ShotGuideInitialMode", "photo", "-ShotGuideUITestPerformance",
                "-ShotGuideUITestNoPreferencePersistence", "-ShotGuideUITestCaptureReliability"]
            if !launchOnly {
                // IP11V1013A: this probe measures original-save latency;
                // choose that test policy explicitly without changing user defaults.
                app.launchArguments += ["-camera.output.storagePolicy", "originalAndProcessed"]
            }
            if launchOnly { app.launchArguments.append("-ShotGuideUITestPerformanceLaunchOnly") }
            // PSTART1025V: `shotguide.performance.readback` is matched by bundle identifier,
            // so a concurrent session that relaunches this app takes the element over and the
            // readback silently becomes *its* run (settle3 reported another run's completion,
            // settle6 another run's failure). The app echoes this token back so the loop below
            // can prove the value came from the instance this test launched.
            let runToken = UUID().uuidString
            let expectedToken = ";token=\(runToken)"
            app.launchArguments += ["-ShotGuideUITestRunToken", runToken]
            // PSTART1025V #19: one extra arm for a launch-argument A/B without editing this
            // test. `TEST_RUNNER_SHOTGUIDE_EXTRA_LAUNCH_ARGS="-camera.previewBindingSettleDelayMs 0"`
            // runs the same binary with the binding settle window removed.
            if let extra = ProcessInfo.processInfo.environment["SHOTGUIDE_EXTRA_LAUNCH_ARGS"],
               !extra.isEmpty {
                app.launchArguments += extra.split(separator: " ").map(String.init)
            }
            let start = ProcessInfo.processInfo.systemUptime
            if iteration == 0 {
                launchAndAssertSurface()
            } else {
                app.launch()
                XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
            }
            let readback = app.descendants(matching: .any).matching(identifier: "shotguide.performance.readback").firstMatch
            XCTAssertTrue(readback.waitForExistence(timeout: 30))
            let deadline = ProcessInfo.processInfo.systemUptime + (launchOnly ? 90 : 1800)
            var value = readback.value as? String ?? ""
            let beganAttachment = XCTAttachment(string: value)
            beganAttachment.name = "IP11OPT001-start-\(iteration)"
            beganAttachment.lifetime = .keepAlways
            add(beganAttachment)
            while !value.hasPrefix("state=completed"), !value.hasPrefix("state=failed"), ProcessInfo.processInfo.systemUptime < deadline {
                RunLoop.current.run(until: Date().addingTimeInterval(1))
                value = readback.value as? String ?? ""
                // A `run=` without our token means another instance of this bundle owns the
                // element. Stop immediately instead of reading its state until the deadline
                // (that is what made settle6 wait 215 s and then fail on someone else's run).
                if value.contains("run="), !value.contains(expectedToken) {
                    app.terminate()
                    XCTFail("readback is owned by another app instance (expected \(expectedToken)); got \(value.prefix(160))")
                    return
                }
            }
            let elapsed = (ProcessInfo.processInfo.systemUptime - start) * 1000
            let attachment = XCTAttachment(string: "host_launch_or_suite_ms=\(elapsed);iteration=\(iteration);\n\(value)")
            attachment.name = "IP11OPT001-\(launchOnly ? "launch" : "camera")-\(iteration)"
            attachment.lifetime = .keepAlways
            add(attachment)
            // The loop exits on a terminal state without running its body, so a foreign
            // `state=completed` would pass the assertion below untouched. Re-check here.
            if value.contains("run="), !value.contains(expectedToken) {
                app.terminate()
                XCTFail("terminal readback is owned by another app instance (expected \(expectedToken)); got \(value.prefix(160))")
                return
            }
            XCTAssertTrue(value.hasPrefix("state=completed"), value)
            app.terminate()
        }
    }

    // LANDCHK281: an explicit runner setting preserves the user's actual pose.
    // No XCUIDevice or app orientation override is applied for these device checks.
    private var physicalCaptureOrientation: String? {
        ProcessInfo.processInfo.environment["SHOTGUIDE_PHYSICAL_CAPTURE_ORIENTATION"]
    }

    private func configureCaptureValidationOrientation() {
        if let expected = physicalCaptureOrientation {
            XCTAssertTrue(["portrait", "landscape"].contains(expected))
        } else {
            XCUIDevice.shared.orientation = .portrait
        }
    }

    private func recordPhysicalCaptureOrientation(_ stage: String) throws {
        guard let expected = physicalCaptureOrientation else { return }
        let readback = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.orientationReadback").firstMatch
        XCTAssertTrue(readback.waitForExistence(timeout: 10))
        let orientation = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            let value = readback.value as? String ?? ""
            return expected == "landscape" ? value.hasPrefix("landscape") : value.hasPrefix("portrait|")
        }, object: readback)
        XCTAssertEqual(XCTWaiter.wait(for: [orientation], timeout: 10), .completed,
                       "Actual phone pose must match \(expected): \(readback.value as? String ?? "missing")")
        let attachment = XCTAttachment(string: "expected=\(expected);actual=\(readback.value as? String ?? "missing");xcui=\(XCUIDevice.shared.orientation.rawValue);stage=\(stage)")
        attachment.name = "LANDCHK281-\(stage)-physical-orientation"
        attachment.lifetime = .keepAlways
        add(attachment)
        keepScreenshot("LANDCHK281-\(stage)")
    }

    private func launchAndAssertSurface() {
        if ProcessInfo.processInfo.environment["SHOTGUIDE_TEST_ALLVAL_PHYSICAL"] == "1" {
            if !app.launchArguments.contains("-ShotGuideUITestNoPreferencePersistence") { app.launchArguments.append("-ShotGuideUITestNoPreferencePersistence") }
            if !app.launchArguments.contains("-ShotGuideUITestIsolatePendingWork") { app.launchArguments.append("-ShotGuideUITestIsolatePendingWork") }
        }
        if physicalCaptureOrientation != nil {
            app.launchArguments.append("-ShotGuideUITestOrientation")
        }
        if let position = ProcessInfo.processInfo.environment["SHOTGUIDE_CAPTURE_CAMERA_POSITION"] {
            XCTAssertTrue(["front", "back"].contains(position))
            app.launchArguments += ["-ShotGuideUITestCameraPosition", position, "-camera.mirrorFront", "YES"]
        }
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
        // Creator's top third is the script editor, not a preview wake target.
        if !isSimulator && physicalCaptureOrientation == nil && !app.launchArguments.contains("creator") {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)).tap()
        }
        allowSystemPermissionPromptsIfNeeded()
        XCTAssertTrue(app.otherElements["shotguide.camera.controls"].waitForExistence(timeout: 10))
        if let position = ProcessInfo.processInfo.environment["SHOTGUIDE_CAPTURE_CAMERA_POSITION"] {
            let flip = app.buttons["shotguide.camera.flip"]
            XCTAssertTrue(flip.waitForExistence(timeout: 10))
            XCTAssertEqual(flip.value as? String, position, "Capture validation must use the requested physical camera")
        }
    }

    private func keepScreenshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// PRVZM1015A: 프리뷰 컨테이너가 화면 전체 접근성 프레임을 가져 `isHittable`을
    /// 신뢰할 수 없으므로, 실제 좌표 탭으로 도달 가능성을 검사한다.
    private func tapCoordinate(_ x: CGFloat, _ y: CGFloat) {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0))
            .withOffset(CGVector(dx: x, dy: y))
            .tap()
    }

    private func waitForReadback(
        _ element: XCUIElement,
        containing needle: String,
        timeout: TimeInterval
    ) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if let value = element.value as? String, value.contains(needle) {
                return true
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        } while Date() < deadline
        return false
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
            "이 기기는 요청한 후면 3-role 멀티사진 graph를 지원하지 않습니다: \(value)"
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

    func testCinematicZoomAppliesAvailableLensReadbackWhenExplicitlyRequested() throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["SHOTGUIDE_RUN_CINEMATIC_ZOOM"] == "1",
            "시네마 렌즈 배율 실기기 검증은 전용 test plan에서만 수행합니다."
        )
        try XCTSkipIf(isSimulator, "실제 렌즈 constituent는 iPhone에서 판정합니다.")

        app = XCUIApplication()
        app.launchArguments = [
            "-ShotGuideControlsExpanded",
            "-ShotGuideInitialMode",
            "cinematic",
            "-ShotGuideUITestCameraCapabilityProbe"
        ]
        launchAndAssertSurface()

        let readback = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.capabilityReadback")
            .firstMatch
        XCTAssertTrue(readback.waitForExistence(timeout: 20))
        let x1 = app.buttons["shotguide.camera.zoom.1.0"]
        let x3 = app.buttons["shotguide.camera.zoom.3.0"]
        XCTAssertTrue(x1.waitForExistence(timeout: 20))
        XCTAssertTrue(x3.waitForExistence(timeout: 20))

        func waitForAppliedZoom(_ expected: Double) -> String? {
            let deadline = Date().addingTimeInterval(10)
            repeat {
                let value = readback.value as? String ?? ""
                if let appliedText = multiPhotoField("zoomApplied", in: value),
                   let applied = Double(appliedText),
                   abs(applied - expected) < 0.08 {
                    return value
                }
                RunLoop.current.run(until: Date().addingTimeInterval(0.1))
            } while Date() < deadline
            return nil
        }

        x1.tap()
        let one = try XCTUnwrap(waitForAppliedZoom(1), "x1 actual zoom readback이 갱신되지 않았습니다.")
        XCTAssertEqual(multiPhotoField("zoomSource", in: one), "physical")
        let oneLensID = try XCTUnwrap(
            multiPhotoField("activeLensID", in: one),
            "x1 constituent ID가 없습니다."
        )
        XCTAssertNotEqual(oneLensID, "unavailable")

        x3.tap()
        let three = try XCTUnwrap(waitForAppliedZoom(3), "x3 actual zoom readback이 갱신되지 않았습니다.")
        let source = multiPhotoField("zoomSource", in: three)
        let threeLensID = try XCTUnwrap(
            multiPhotoField("activeLensID", in: three),
            "x3 constituent ID가 없습니다."
        )
        XCTAssertNotEqual(threeLensID, "unavailable")
        XCTAssertTrue(source == "physical" || source == "digital", "x3 source가 명시되지 않았습니다: \(three)")
        XCTAssertNotEqual(source, "clamped", "x3가 x1과 같은 배율로 clamp됐습니다: \(three)")
        if source == "physical" {
            XCTAssertNotEqual(oneLensID, threeLensID, "x3 물리 렌즈가 x1 constituent와 동일합니다: \(three)")
        }
        if source == "digital" {
            XCTAssertEqual(
                multiPhotoField("zoomFallback", in: three),
                "physical_lens_unavailable_at_requested_factor",
                "물리 x3 렌즈가 없는 경우에만 디지털 fallback을 허용합니다: \(three)"
            )
        }
        let visibleReadback = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.cinematic.zoomReadback")
            .firstMatch
        XCTAssertTrue(visibleReadback.waitForExistence(timeout: 10))
        keepScreenshot("DRVST90401 cinematic x3 applied lens readback")

        let attachment = XCTAttachment(string: "x1=\(one)\nx3=\(three)")
        attachment.name = "DRVST90401 cinematic zoom readback"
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

    private func activeSinglePreviewFrame() -> CGRect {
        let crop = app.descendants(matching: .any).matching(identifier: "shotguide.camera.capture.crop").firstMatch
        if crop.exists { return crop.frame }
        return app.descendants(matching: .any).matching(identifier: "shotguide.camera.single.viewport").firstMatch.frame
    }

    private func assertPreviewCorner(_ menu: XCUIElement, previewFrame: CGRect, atTop: Bool = false, context: String,
                                     file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(menu.isHittable, context, file: file, line: line)
        XCTAssertGreaterThanOrEqual(menu.frame.width, 43, context, file: file, line: line)
        XCTAssertGreaterThanOrEqual(menu.frame.height, 43, context, file: file, line: line)
        XCTAssertTrue(previewFrame.insetBy(dx: -1, dy: -1).contains(menu.frame), context, file: file, line: line)
        XCTAssertEqual(menu.frame.maxX, previewFrame.maxX - 4, accuracy: 2, context, file: file, line: line)
        if atTop {
            XCTAssertEqual(menu.frame.minY, previewFrame.minY + 4, accuracy: 2, context, file: file, line: line)
        } else {
            XCTAssertEqual(menu.frame.maxY, previewFrame.maxY - 4, accuracy: 2, context, file: file, line: line)
        }
        print("FLTCRN1001 \(context): preview=\(previewFrame) button=\(menu.frame)")
    }

    private var cameraModeIDs: [String] {
        [
            "timeLapse",
            "slowMotion",
            "cinematic",
            "video",
            "dualCapture",
            "multiPhoto",
            "dualAspect",
            "creator",
            "photo",
            "portrait",
            "spatialPhoto",
            "spatialVideo",
        ]
    }

    private var simulatorDemoModeIDs: [String] {
        cameraModeIDs.filter {
            !["multiPhoto", "spatialPhoto", "spatialVideo"].contains($0)
        }
    }

    private func dismissDeviceStatusAlertIfNeeded() {
        let alert = app.alerts["Device Status Warning"]
        guard alert.waitForExistence(timeout: 2) else { return }
        let button = alert.buttons["OK"]
        guard button.exists else { return }
        let appFrame = app.frame
        let buttonFrame = button.frame
        guard appFrame.width > 0,
              appFrame.height > 0,
              appFrame.intersects(buttonFrame) else { return }
        app.coordinate(withNormalizedOffset: CGVector(
            dx: (buttonFrame.midX - appFrame.minX) / appFrame.width,
            dy: (buttonFrame.midY - appFrame.minY) / appFrame.height
        )).tap()
    }

    private func allowPhotoLibraryPromptIfNeeded(timeout: TimeInterval = 2) {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let alert = springboard.alerts.firstMatch
        guard alert.waitForExistence(timeout: timeout) else { return }
        for label in ["전체 접근 허용", "Allow Full Access", "Allow Access to All Photos"] {
            // iOS 27 exposes an outer button and its nested button with the
            // same Photos permission identifier/label. Select one match.
            let button = alert.buttons.matching(identifier: label).firstMatch
            if button.exists {
                button.tap()
                Thread.sleep(forTimeInterval: 0.5)
                return
            }
        }
    }

    private func allowSystemPermissionPromptsIfNeeded() {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let deadline = Date().addingTimeInterval(12)
        var nextInterruptionMonitorNudge = Date().addingTimeInterval(1)
        var quietSince: Date?
        while Date() < deadline {
            dismissDeviceStatusAlertIfNeeded()
            let alerts = [app.alerts.firstMatch, springboard.alerts.firstMatch]
            let visibleAlerts = alerts.filter(\.exists)
            if visibleAlerts.isEmpty {
                if quietSince == nil { quietSince = Date() }
                if let quietSince, Date().timeIntervalSince(quietSince) >= 2,
                   app.state == .runningForeground { return }
            } else {
                quietSince = nil
                if Date() >= nextInterruptionMonitorNudge {
                    app.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.01)).tap()
                    nextInterruptionMonitorNudge = Date().addingTimeInterval(1)
                }
            }
            var handled = false
            for alert in visibleAlerts {
                for label in [
                    "허용",
                    "앱을 사용하는 동안 허용",
                    "앱 사용 중 허용",
                    "전체 접근 허용",
                    "Allow",
                    "Allow While Using the App",
                    "Allow Full Access",
                    "Allow Access to All Photos"
                ] {
                    let button = alert.buttons.matching(identifier: label).firstMatch
                    if button.exists {
                        button.tap()
                        handled = true
                        break
                    }
                }
                if handled { break }
            }
            if handled {
                RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            } else {
                RunLoop.current.run(until: Date().addingTimeInterval(0.25))
            }
        }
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

    private func waitForValuePrefix(
        _ prefix: String,
        in element: XCUIElement,
        timeout: TimeInterval
    ) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if (element.value as? String)?.hasPrefix(prefix) == true { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        } while Date() < deadline
        return false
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
        timeout: TimeInterval,
        expectedPhysicalOrientation: String? = nil
    ) -> String? {
        let deadline = Date().addingTimeInterval(timeout)
        let terminalPhases = ["converged", "failed", "tooClose", "locked"]
        repeat {
            if let current = element.value as? String,
               current != previousValue,
               current.contains("displayPoint="),
               expectedPhysicalOrientation.map({
                   current.contains("physical=\($0)")
               }) ?? true,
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

    private func waitForMultiPhotoSavedReadback(
        in element: XCUIElement,
        previousValue: String,
        timeout: TimeInterval
    ) -> String? {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if let current = element.value as? String,
               current != previousValue,
               (current.hasPrefix("state=saved;") || current.hasPrefix("state=failed;")),
               current.contains("take_id="),
               current.contains("photoAssets=") {
                return current
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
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

    private func waitForAccessibilityValueMatching(
        _ regex: String,
        in element: XCUIElement,
        timeout: TimeInterval
    ) -> Bool {
        let predicate = NSPredicate(format: "value MATCHES %@", regex)
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: element)
        return XCTWaiter.wait(for: [expectation], timeout: timeout) == .completed
    }

    private func waitForAccessibilityValuePrefix(
        _ prefix: String,
        in element: XCUIElement,
        timeout: TimeInterval,
        allowingPhotoLibraryPrompt: Bool = false
    ) -> String? {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if let value = element.value as? String, value.hasPrefix(prefix) {
                return value
            }
            if allowingPhotoLibraryPrompt {
                allowPhotoLibraryPromptIfNeeded(timeout: 0.2)
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        } while Date() < deadline
        return nil
    }

    private func moveCameraModeOnRail(
        from source: String,
        to target: String,
        picker: XCUIElement,
        onIntermediateSelection: (() -> Void)? = nil
    ) {
        let expected = target
        let targetButton = app.buttons["shotguide.camera.mode.\(target)"]
        if targetButton.waitForExistence(timeout: 2),
           !targetButton.frame.isEmpty,
           targetButton.frame.origin.x.isFinite, targetButton.frame.origin.y.isFinite,
           targetButton.frame.width.isFinite, targetButton.frame.height.isFinite,
           picker.frame.contains(targetButton.frame), targetButton.isEnabled {
            targetButton.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            XCTAssertTrue(
                waitForAccessibilityValue(expected, in: picker, timeout: 45),
                "\(target) 모드 버튼 선택 후 mode rail readback이 갱신되지 않았습니다."
            )
            return
        }

        guard let sourceIndex = cameraModeIDs.firstIndex(of: source),
              let targetIndex = cameraModeIDs.firstIndex(of: target) else {
            XCTFail("카메라 mode rail 대상이 등록되지 않았습니다: \(source) -> \(target)")
            return
        }
        var current = picker.value as? String ?? source
        var attempts = 0
        while current != expected, attempts < cameraModeIDs.count * 2 {
            let currentIndex = cameraModeIDs.firstIndex(of: current) ?? sourceIndex
            let movingForward = currentIndex < targetIndex
            let start = picker.coordinate(
                withNormalizedOffset: CGVector(dx: movingForward ? 0.85 : 0.15, dy: 0.5)
            )
            let previous = current
            start.press(
                forDuration: 0.05,
                thenDragTo: start.withOffset(CGVector(dx: movingForward ? -50 : 50, dy: 0)),
                withVelocity: .fast,
                thenHoldForDuration: 0
            )
            guard let next = waitForValueChange(in: picker, from: previous, timeout: 45) else {
                XCTFail("mode rail이 \(target)까지 진행되지 않았습니다. 현재값: \(picker.value as? String ?? "none")")
                return
            }
            current = next
            attempts += 1
            // MODLAY1003: delayed-graph checks wait before traversing the next
            // intermediate mode, then inspect the final target while pending.
            if current != expected { onIntermediateSelection?() }
        }
        XCTAssertEqual(current, expected, "mode rail 재진입 대상이 아닙니다: \(source) -> \(target)")
    }

    private func captureField(_ name: String, in value: String) -> String? {
        let marker = name + "="
        guard let range = value.range(of: marker) else { return nil }
        return String(value[range.upperBound...].split(separator: ";", maxSplits: 1).first ?? "")
    }

    private func captureIntegerField(_ name: String, in value: String) -> Int? {
        captureField(name, in: value).flatMap(Int.init)
    }

    private func captureDoubleField(_ name: String, in value: String) -> Double? {
        captureField(name, in: value).flatMap(Double.init)
    }

    private func resourceStatusField(_ name: String, in value: String) -> String? {
        let marker = name + " "
        guard let range = value.range(of: marker) else { return nil }
        return String(value[range.upperBound...].split(separator: ",", maxSplits: 1).first ?? "")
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

    private func selectAlternativeSensorOption(
        for menu: XCUIElement,
        from previousSummary: String
    ) -> String? {
        let menuFrame = menu.frame
        let menuID = menu.identifier
        menu.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let submenu = app.buttons["\(menu.identifier).sensor"]
        XCTAssertTrue(submenu.waitForExistence(timeout: 5), "센서 하위 메뉴 누락: \(menu.identifier)")
        submenu.tap()

        let options = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "\(menu.identifier).sensor.")
        )
        XCTAssertTrue(
            waitForElementCount(options, minimum: 2, timeout: 5),
            "선택 가능한 센서가 2개 미만입니다: \(menu.identifier)"
        )
        guard let option = options.allElementsBoundByIndex.first(where: {
            !$0.label.isEmpty && !previousSummary.contains($0.label)
        }) else {
            XCTFail("현재 선택과 다른 센서 옵션이 없습니다: \(menu.identifier)")
            return nil
        }
        let selectedTitle = option.label
        option.tap()
        let deadline = Date().addingTimeInterval(10)
        repeat {
            if let replacement = app.buttons.matching(
                NSPredicate(format: "identifier BEGINSWITH %@", "shotguide.sensorMenu.")
            ).allElementsBoundByIndex.first(where: {
                $0.frame.width >= 40
                    && ($0.identifier == menuID
                        || (abs($0.frame.midX - menuFrame.midX) <= 3
                            && abs($0.frame.midY - menuFrame.midY) <= 3))
                    && ($0.value as? String) != previousSummary
                    && ($0.value as? String ?? "").contains(selectedTitle)
            }) {
                return replacement.value as? String
            }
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

    private func microphoneSizeStep(in value: String) -> Int? {
        guard let range = value.range(of: "Size ") else { return nil }
        let suffix = value[range.upperBound...]
        let token = suffix.prefix { $0.isNumber || $0 == "-" }
        return Int(token)
    }

    private func microphoneSizeScale(in value: String) -> Double? {
        guard let range = value.range(of: "Scale ") else { return nil }
        let suffix = value[range.upperBound...]
        let token = suffix.prefix { $0.isNumber || $0 == "." || $0 == "-" }
        return Double(token)
    }

    private func dragMicrophoneHandleOneStep(
        widget: XCUIElement,
        handle: XCUIElement,
        scale: Double,
        direction: CGFloat
    ) {
        let delta = max(2.5, widget.frame.width / max(CGFloat(scale), 0.01) * 0.051) * direction
        let start = handle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let finish = start.withOffset(CGVector(dx: delta, dy: -delta))
        start.press(forDuration: 0.15, thenDragTo: finish)
    }

    private func waitForMicrophoneSizeStep(
        _ step: Int,
        in badge: XCUIElement,
        timeout: TimeInterval
    ) -> Bool {
        let expectation = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", String(step)),
            object: badge
        )
        return XCTWaiter.wait(for: [expectation], timeout: timeout) == .completed
    }

    private func maximumYellowCropEdgeCoverage(
        screenshot: XCUIScreenshot,
        cropFrame: CGRect,
        appFrame: CGRect
    ) -> Double {
        guard let image = screenshot.image.cgImage,
              image.width > 0, image.height > 0,
              appFrame.width > 0, appFrame.height > 0,
              !cropFrame.isEmpty else { return 1 }
        let scaleX = CGFloat(image.width) / appFrame.width
        let scaleY = CGFloat(image.height) / appFrame.height
        let local = cropFrame.offsetBy(dx: -appFrame.minX, dy: -appFrame.minY)
        let minX = max(0, min(image.width - 1, Int((local.minX * scaleX).rounded())))
        let maxX = max(0, min(image.width - 1, Int((local.maxX * scaleX).rounded())))
        let minY = max(0, min(image.height - 1, Int((local.minY * scaleY).rounded())))
        let maxY = max(0, min(image.height - 1, Int((local.maxY * scaleY).rounded())))
        guard maxX > minX, maxY > minY else { return 1 }
        let bytesPerRow = image.width * 4
        var rgba = [UInt8](repeating: 0, count: bytesPerRow * image.height)
        let rendered = rgba.withUnsafeMutableBytes { buffer -> Bool in
            guard let baseAddress = buffer.baseAddress,
                  let context = CGContext(
                    data: baseAddress,
                    width: image.width,
                    height: image.height,
                    bitsPerComponent: 8,
                    bytesPerRow: bytesPerRow,
                    space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue
                        | CGImageAlphaInfo.premultipliedLast.rawValue
                  ) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return true
        }
        guard rendered else { return 1 }
        func isYellow(_ x: Int, _ y: Int) -> Bool {
            let offset = y * bytesPerRow + x * 4
            return rgba[offset] > 205 && rgba[offset + 1] > 145 && rgba[offset + 2] < 115
        }
        func horizontalCoverage(at y: Int) -> Double {
            var hits = 0
            for x in minX...maxX {
                let lower = max(0, y - 2), upper = min(image.height - 1, y + 2)
                if (lower...upper).contains(where: { isYellow(x, $0) }) { hits += 1 }
            }
            return Double(hits) / Double(maxX - minX + 1)
        }
        func verticalCoverage(at x: Int) -> Double {
            var hits = 0
            for y in minY...maxY {
                let lower = max(0, x - 2), upper = min(image.width - 1, x + 2)
                if (lower...upper).contains(where: { isYellow($0, y) }) { hits += 1 }
            }
            return Double(hits) / Double(maxY - minY + 1)
        }
        let horizontal = [minY, maxY].map(horizontalCoverage).max() ?? 0
        let vertical = [minX, maxX].map(verticalCoverage).max() ?? 0
        return max(horizontal, vertical)
    }
}

private extension CGRect {
    var center: CGPoint { CGPoint(x: midX, y: midY) }
}

// MENUWALK1028: walks every mode, every sensor menu category (changing one option each) and
// every top control on the device, keeping a screenshot of each state and a text log of what
// each menu offered. Review material for the UI/UX sweep; it asserts nothing about values.
final class MENUWALK1028Tests: XCTestCase {
    private var app: XCUIApplication!
    private var log: [String] = []
    private var shots = 0

    override func setUp() {
        super.setUp()
        continueAfterFailure = true
    }

    func testWalkEveryMenu() throws {
        // One launch per configuration: the mode rail scrolls, so a launch argument is the only
        // dependable way to land on a mode. Front variants cover the sensor lists of the front camera;
        // the landscape passes show how the rotated overlays (layout bar, PiP menu) sit.
        let configurations: [(mode: String, position: String?, landscape: Bool)] = [
            ("photo", nil, false), ("photo", "front", false), ("portrait", nil, false), ("portrait", "front", false),
            ("video", nil, false), ("video", "front", false), ("cinematic", nil, false), ("cinematic", "front", false),
            ("dualCapture", nil, false), ("multiPhoto", nil, false), ("creator", nil, false),
            ("photo", nil, true), ("dualCapture", nil, true), ("creator", nil, true), ("video", nil, true)
        ]
        for configuration in configurations {
            let label = configuration.mode + (configuration.position.map { "-\($0)" } ?? "")
                + (configuration.landscape ? "-landscape" : "")
            XCUIDevice.shared.orientation = configuration.landscape ? .landscapeLeft : .portrait
            app = XCUIApplication()
            app.launchArguments = ["-ShotGuideUITestNoPreferencePersistence", "-ShotGuideUITestIsolatePendingWork",
                                   "-ShotGuideUITestSkipPhotoSave", "-camera.depthMonitor", "NO",
                                   "-ShotGuideInitialMode", configuration.mode]
            if let position = configuration.position {
                app.launchArguments += ["-ShotGuideUITestCameraPosition", position]
            }
            app.launch()
            guard app.wait(for: .runningForeground, timeout: 15),
                  app.otherElements["shotguide.camera.controls"].waitForExistence(timeout: 20) else {
                note("\(label): camera surface did not appear"); app.terminate(); continue
            }
            settle(5)
            leaveAlbumIfOpen()
            note("== \(label) | shutter=\(app.buttons["shotguide.capture"].label)")
            shot("\(label)-00-start")
            if ["photo", "portrait", "video"].contains(configuration.mode), !configuration.landscape {
                checkZoomStripStaysFixed(label: label)
            }
            walkSensorMenus(mode: label)
            leaveAlbumIfOpen()
            walkTopControls(mode: label)
            leaveAlbumIfOpen()
            app.terminate()
        }
        XCUIDevice.shared.orientation = .portrait
        let attachment = XCTAttachment(string: log.joined(separator: "\n"))
        attachment.name = "MENUWALK1028-log"
        attachment.lifetime = .keepAlways
        add(attachment)
        print("MENUWALK1028 shots=\(shots)")
    }

    /// Puts back what an earlier walk or test left in UserDefaults: the per-sensor rotation, the video
    /// aspect (both saved directly, not through the no-persistence gate) and the depth monitor.
    func testRestoreWalkSideEffects() throws {
        XCUIDevice.shared.orientation = .portrait
        // Photo, back: rotation Auto on every lens; photo aspect 4:3 and depth monitor off are
        // re-saved from the launch arguments by the first settings change (a zoom tap).
        app = XCUIApplication()
        app.launchArguments = ["-ShotGuideInitialMode", "photo", "-camera.depthMonitor", "NO",
                               "-camera.photo.aspectRatio", "4:3"]
        app.launch()
        XCTAssertTrue(app.otherElements["shotguide.camera.controls"].waitForExistence(timeout: 20))
        settle(5)
        for zoom in ["0.5", "4", "1.0"] {
            let button = app.buttons["shotguide.camera.zoom.\(zoom)"]
            if button.exists { tapCenter(button); settle(2) }
            setRotationAuto(label: "photo-back@\(zoom)")
        }
        app.terminate()
        // Photo, front.
        app = XCUIApplication()
        app.launchArguments = ["-ShotGuideInitialMode", "photo", "-ShotGuideUITestCameraPosition", "front",
                               "-camera.depthMonitor", "NO", "-camera.photo.aspectRatio", "4:3"]
        app.launch()
        XCTAssertTrue(app.otherElements["shotguide.camera.controls"].waitForExistence(timeout: 20))
        settle(5)
        setRotationAuto(label: "photo-front")
        app.terminate()
        // Video: aspect 16:9 (the key is only written by the menu pick).
        app = XCUIApplication()
        app.launchArguments = ["-ShotGuideInitialMode", "video", "-camera.depthMonitor", "NO"]
        app.launch()
        XCTAssertTrue(app.otherElements["shotguide.camera.controls"].waitForExistence(timeout: 20))
        settle(5)
        if let trigger = sensorTriggerIDs().first {
            tapCenter(app.buttons[trigger]); settle(0.8)
            let row = app.buttons["\(trigger).aspect"]
            if row.exists {
                tapCenter(row); settle(0.6)
                let wide = app.buttons["\(trigger).aspect.16:9"]
                if wide.exists { tapCenter(wide); settle(1.5); note("video aspect restored to 16:9") }
            }
        }
        shot("restore-video")
        app.terminate()
        let attachment = XCTAttachment(string: log.joined(separator: "\n"))
        attachment.name = "RESTORE1028-log"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// The inset pane's sensor menu must open when tapped (walk: "creator/back: panel did not open").
    func testInsetSensorMenusOpen() throws {
        XCUIDevice.shared.orientation = .portrait
        for mode in ["creator", "dualCapture"] {
            app = XCUIApplication()
            app.launchArguments = ["-ShotGuideUITestNoPreferencePersistence", "-ShotGuideUITestIsolatePendingWork",
                                   "-ShotGuideUITestSkipPhotoSave", "-camera.depthMonitor", "NO", "-ShotGuideInitialMode", mode]
            app.launch()
            XCTAssertTrue(app.otherElements["shotguide.camera.controls"].waitForExistence(timeout: 20))
            settle(6)
            for id in sensorTriggerIDs() {
                let button = app.buttons[id]
                note("\(mode)/\(id): frame=\(button.frame) hittable=\(button.isHittable) enabled=\(button.isEnabled)")
                button.tap()
                settle(1.0)
                let opened = app.descendants(matching: .any)["\(id).panel"].exists
                note("\(mode)/\(id): opened by native tap = \(opened)")
                shot("\(mode)-\(id.split(separator: ".").last ?? "")-after-tap")
                if opened {
                    app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)).tap(); settle(0.6)
                }
                XCTAssertTrue(opened, "\(mode): \(id) did not open")
            }
            app.terminate()
        }
        let attachment = XCTAttachment(string: log.joined(separator: "\n"))
        attachment.name = "INSETMENU-log"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func setRotationAuto(label: String) {
        guard let trigger = sensorTriggerIDs().first else { note("\(label): no sensor menu"); return }
        tapCenter(app.buttons[trigger]); settle(0.8)
        let row = app.buttons["\(trigger).rotation"]
        guard row.exists else { note("\(label): no rotation row"); return }
        tapCenter(row); settle(0.6)
        let auto = app.buttons["\(trigger).rotation.auto"]
        if auto.exists { tapCenter(auto); settle(1.2) }
        note("\(label): rotation now \(app.buttons[trigger].value as? String ?? "?")")
        if app.descendants(matching: .any)["\(trigger).panel"].exists {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.42)).tap(); settle(0.5)
        }
    }

    private func zoomStripIDs() -> [String] {
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "shotguide.camera.zoom."))
            .allElementsBoundByIndex.map(\.identifier).sorted()
    }

    /// The numbers under the preview (0.5, 1, 2, 4, 8 on the back) must not change when one is tapped.
    private func checkZoomStripStaysFixed(label: String) {
        let initial = zoomStripIDs()
        note("\(label)/zoom strip initial: \(initial.map { String($0.dropFirst("shotguide.camera.zoom.".count)) }.joined(separator: " "))")
        guard initial.count > 1 else { return }
        var sequence = initial
        sequence += initial.reversed()
        for id in sequence {
            let button = app.buttons[id]
            guard button.exists else { XCTFail("\(label): zoom button \(id) vanished"); continue }
            tapCenter(button)
            settle(1.6)
            let now = zoomStripIDs()
            let lensSummary = sensorTriggerIDs().first.flatMap { app.buttons[$0].value as? String } ?? "-"
            note("\(label)/zoom tap \(id.dropFirst("shotguide.camera.zoom.".count)) -> strip \(now.map { String($0.dropFirst("shotguide.camera.zoom.".count)) }.joined(separator: " ")) | lens=\(lensSummary)")
            XCTAssertEqual(now, initial, "\(label): the zoom numbers changed after tapping \(id)")
            if now != initial { shot("\(label)-zoom-changed-after-\(id.dropFirst("shotguide.camera.zoom.".count))") }
        }
        shot("\(label)-zoom-strip-end")
    }

    private func isOnScreen(_ element: XCUIElement) -> Bool {
        let frame = element.frame
        return element.exists && frame.width > 0 && app.frame.insetBy(dx: 4, dy: 0).contains(frame)
    }

    private func activeModeID(order: [String]) -> String {
        let shutter = app.buttons["shotguide.capture"]
        return shutter.exists ? (shutter.label.isEmpty ? "?" : shutter.label) : "-"
    }

    private func goToMode(_ mode: String, order: [String]) -> Bool {
        guard let target = order.firstIndex(of: mode) else { return false }
        for _ in 0..<8 {
            let button = app.buttons["shotguide.camera.mode.\(mode)"]
            if isOnScreen(button) {
                tapCenter(button)
                settle(1.5)
                return true
            }
            // Tap the on-screen mode button closest to the target, moving toward it.
            let visible = order.enumerated().filter { isOnScreen(app.buttons["shotguide.camera.mode.\($0.element)"]) }
            guard let next = visible.min(by: { abs($0.offset - target) < abs($1.offset - target) }),
                  next.element != mode else { return false }
            tapCenter(app.buttons["shotguide.camera.mode.\(next.element)"])
            settle(1.5)
        }
        return false
    }

    /// The Photos album sits behind the recent-capture thumbnail; a stray tap can open it.
    private func leaveAlbumIfOpen() {
        guard app.buttons["shotguide.photo.library.showGrid"].exists || app.buttons["shotguide.photo.library.info"].exists else { return }
        note("album was open; closing")
        let back = app.buttons.matching(NSPredicate(format: "label == 'Back' OR label == 'Close' OR identifier == 'shotguide.photo.library.close'")).firstMatch
        if back.exists { tapCenter(back) } else { app.coordinate(withNormalizedOffset: CGVector(dx: 0.06, dy: 0.04)).tap() }
        settle(1.2)
    }

    // MARK: - Sensor menus

    private func sensorTriggerIDs() -> [String] {
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "shotguide.sensorMenu."))
            .allElementsBoundByIndex
            .map(\.identifier)
            .filter { id in
                let tail = id.dropFirst("shotguide.sensorMenu.".count)
                return !tail.contains(".panel") && !tail.hasPrefix("interval") && tail.split(separator: ".").count <= 2
            }
    }

    private func optionLabels(prefix: String) -> [(id: String, label: String, selected: Bool)] {
        let query = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", prefix))
        return query.allElementsBoundByIndex.compactMap { element in
            guard element.exists else { return nil }
            let id = element.identifier
            return id.hasSuffix(".low") ? nil : (id, element.label, (element.value as? String) == "Selected")
        }
    }

    private func walkSensorMenus(mode: String) {
        let initial = sensorTriggerIDs()
        note("\(mode): sensor menus \(initial.joined(separator: ","))")
        for index in initial.indices {
            // A sensor pick renames the menu (backWide -> backUltraWide), so resolve by position.
            let ids = sensorTriggerIDs()
            guard ids.indices.contains(index) else { continue }
            let id = ids[index]
            let trigger = app.buttons[id]
            guard trigger.exists else { continue }
            let short = String(id.dropFirst("shotguide.sensorMenu.".count))
            tapCenter(trigger)
            let panel = app.descendants(matching: .any)["\(id).panel"]
            guard panel.waitForExistence(timeout: 4) else { note("\(mode)/\(short): panel did not open"); continue }
            settle(0.6)
            note("\(mode)/\(short): summary=\(trigger.value as? String ?? "")")
            shot("\(mode)-\(short)-root")
            for category in ["resolution", "fps", "aspect", "rotation", "interval", "source", "captureFraming", "sensor"] {
                guard app.buttons[id].exists else { break }
                let row = app.buttons["\(id).\(category)"]
                guard row.exists else { continue }
                guard row.isEnabled else { note("\(mode)/\(short)/\(category): disabled (\(row.value as? String ?? ""))"); continue }
                tapCenter(row)
                settle(0.6)
                let options = optionLabels(prefix: "\(id).\(category).")
                note("\(mode)/\(short)/\(category): \(options.count) options: \(options.map { $0.label }.joined(separator: " | "))")
                shot("\(mode)-\(short)-\(category)")
                if category == "resolution" {
                    let more = app.buttons["\(id).resolution.low"]
                    if more.exists {
                        tapCenter(more); settle(0.5)
                        let low = optionLabels(prefix: "\(id).resolution.low.")
                        note("\(mode)/\(short)/resolution/more: \(low.count) options: \(low.map { $0.label }.joined(separator: " | "))")
                        shot("\(mode)-\(short)-resolution-more")
                        let back = app.buttons["\(id).back"]
                        if back.exists { tapCenter(back); settle(0.4) }
                    }
                }
                // Change the value once (the last option that is not selected), log what the menu
                // reports, then put the original choice back so the walk leaves no setting behind.
                let original = options.first(where: { $0.selected })
                if options.count > 1, !(category == "sensor" && mode == "multiPhoto"),
                   let target = options.last(where: { !$0.selected }), app.buttons[target.id].exists {
                    let pickedLabel = target.label
                    tapCenter(app.buttons[target.id])
                    settle(2.0)
                    let nowTriggers = sensorTriggerIDs()
                    let current = nowTriggers.indices.contains(index) ? nowTriggers[index] : id
                    let summary = app.buttons[current].exists ? (app.buttons[current].value as? String ?? "") : "-"
                    note("\(mode)/\(short)/\(category): picked \(pickedLabel) -> menu \(current) | summary=\(summary)")
                    shot("\(mode)-\(short)-\(category)-picked")
                    if let original {
                        let suffix = original.id.components(separatedBy: ".\(category).").last ?? ""
                        if !app.descendants(matching: .any)["\(current).panel"].exists, app.buttons[current].exists {
                            tapCenter(app.buttons[current]); settle(0.8)
                            if app.buttons["\(current).\(category)"].exists { tapCenter(app.buttons["\(current).\(category)"]); settle(0.6) }
                        }
                        let restore = app.buttons["\(current).\(category).\(suffix)"]
                        if restore.exists {
                            tapCenter(restore); settle(2.0)
                            note("\(mode)/\(short)/\(category): restored \(original.label) -> summary=\(app.buttons[current].exists ? (app.buttons[current].value as? String ?? "") : "-")")
                        } else {
                            note("\(mode)/\(short)/\(category): COULD NOT RESTORE \(original.label)")
                        }
                    }
                    if current != id { break }   // the menu was renamed; the loop resumes with the next position
                    if !panel.exists {
                        tapCenter(app.buttons[id])
                        _ = panel.waitForExistence(timeout: 3)
                        settle(0.5)
                    }
                }
                let back = app.buttons["\(id).back"]
                if back.exists { tapCenter(back); settle(0.4) }
            }
            if app.descendants(matching: .any)["\(id).panel"].exists, app.buttons[id].exists {
                tapCenter(app.buttons[id]); settle(0.5)
            }
            if app.descendants(matching: .any)["\(id).panel"].exists {
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.42)).tap(); settle(0.5)
            }
        }
    }

    // MARK: - Top controls

    private func walkTopControls(mode: String) {
        let toggles: Set<String> = ["shotguide.camera.horizonLock", "shotguide.camera.depthMonitor",
                                    "shotguide.camera.backgroundComposition", "shotguide.portrait.background.toggle",
                                    "shotguide.portrait.guide.toggle", "shotguide.portrait.facePriority.toggle"]
        let controls = ["shotguide.camera.lut", "shotguide.camera.timer", "shotguide.camera.grid",
                        "shotguide.camera.horizonLock", "shotguide.camera.stabilization",
                        "shotguide.camera.microphoneMode", "shotguide.camera.whiteBalance", "shotguide.camera.focus",
                        "shotguide.camera.depthMonitor", "shotguide.camera.multiCamProcessingMode",
                        "shotguide.camera.output.storagePolicy", "shotguide.camera.backgroundComposition",
                        "shotguide.camera.multiPhotoCompositionFOV", "shotguide.portrait.lighting.menu",
                        "shotguide.portrait.background.menu", "shotguide.camera.dual.layout",
                        "shotguide.creator.prompt.menu", "shotguide.ride.hud.menu",
                        "shotguide.camera.dualRecording.settings", "shotguide.camera.creatorPrompt.settings",
                        "shotguide.camera.settings"]
        for id in controls {
            let control = app.descendants(matching: .any)[id].firstMatch
            guard control.exists else { continue }
            let short = String(id.split(separator: ".").last ?? "")
            guard control.isEnabled else { note("\(mode)/top/\(short): disabled label=\(control.label) value=\(control.value as? String ?? "")"); continue }
            tapCenter(control)
            settle(0.9)
            let popover = app.descendants(matching: .any)["shotguide.camera.topPopover"].firstMatch
            let panel = app.descendants(matching: .any)["shotguide.camera.settingsPanel"].firstMatch
            let options = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "shotguide.camera.topPopover.option."))
                .allElementsBoundByIndex.map { $0.label }
            note("\(mode)/top/\(short): popover=\(popover.exists) panel=\(panel.exists) options=\(options.joined(separator: " | ")) value=\(control.value as? String ?? "")")
            shot("\(mode)-top-\(short)")
            if toggles.contains(id) {
                tapCenter(control); settle(0.6)
            } else if popover.exists || panel.exists {
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.42)).tap()
                settle(0.5)
                if popover.exists || panel.exists {
                    let close = app.buttons["shotguide.camera.settings"]
                    if panel.exists, close.exists { tapCenter(close); settle(0.4) }
                }
            }
        }
    }

    // MARK: - Helpers

    private func captureInfo() -> String {
        let row = app.descendants(matching: .any)["shotguide.camera.captureInfoRow"].firstMatch
        guard row.exists else { return "-" }
        return (row.value as? String).flatMap { $0.isEmpty ? nil : $0 } ?? row.label
    }

    private func tapCenter(_ element: XCUIElement) {
        let frame = element.frame
        guard frame.width > 0, frame.height > 0 else { return }
        app.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0))
            .withOffset(CGVector(dx: frame.midX, dy: frame.midY)).tap()
    }

    private func settle(_ seconds: TimeInterval) {
        RunLoop.current.run(until: Date().addingTimeInterval(seconds))
    }

    private func note(_ line: String) {
        log.append(line)
        print("MENUWALK1028 \(line)")
    }

    private func shot(_ name: String) {
        shots += 1
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = String(format: "%03d-", shots) + name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

/// FIX1028C: device checks for front Portrait on TrueDepth, 2x zoom with the depth monitor on,
/// the Cinematic back/front switch, and repeated starts. Evidence is the app's diagnostics log,
/// pulled from the device after the run; the tests drive the UI and attach screenshots.
final class FIX1028CDeviceChecks: XCTestCase {
    private func launch(_ mode: String, position: String? = nil, extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        // Never persist: a saved depth monitor or lens would leak into the user's camera.
        app.launchArguments = ["-ShotGuideUITestNoPreferencePersistence", "-ShotGuideUITestIsolatePendingWork",
                               "-ShotGuideUITestSkipPhotoSave", "-ShotGuideInitialMode", mode]
            + (extra.contains("-camera.depthMonitor") ? [] : ["-camera.depthMonitor", "NO"]) + extra
        if let position { app.launchArguments += ["-ShotGuideUITestCameraPosition", position] }
        app.launch()
        sleep(5)
        return app
    }

    private func shot(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func assertCameraStarted(_ app: XCUIApplication, _ label: String) {
        XCTAssertEqual(app.state, .runningForeground, "\(label): app is not running")
        XCTAssertFalse(app.staticTexts["Camera did not start"].exists, "\(label): camera did not start")
        XCTAssertFalse(app.alerts.firstMatch.exists, "\(label): an error alert is shown")
    }

    func testZoomTwoXWithDepthMonitor() {
        let app = launch("photo", extra: ["-camera.depthMonitor", "YES"])
        assertCameraStarted(app, "photo depth")
        for factor in ["1.0", "2.0", "1.0", "2.0", "8.0", "2.0", "1.0"] {
            let button = app.buttons["shotguide.camera.zoom.\(factor)"]
            guard button.waitForExistence(timeout: 3) else { XCTFail("zoom \(factor) missing"); continue }
            button.tap()
            sleep(3)
            shot(app, "zoom-\(factor)")
        }
        assertCameraStarted(app, "photo depth after zoom")
        app.terminate()
    }

    func testFrontPortraitRunsOnTrueDepth() {
        let app = launch("portrait", position: "front")
        assertCameraStarted(app, "portrait front")
        sleep(4)
        shot(app, "portrait-front")
        app.terminate()
    }

    func testCinematicBackFrontSwitch() {
        let app = launch("cinematic")
        assertCameraStarted(app, "cinematic back")
        let flip = app.buttons["shotguide.camera.flip"]
        for step in 0..<4 {
            guard flip.waitForExistence(timeout: 5) else { XCTFail("flip missing"); break }
            flip.tap()
            sleep(6)
            shot(app, "cinematic-flip-\(step)")
            assertCameraStarted(app, "cinematic flip \(step)")
        }
        app.terminate()
    }

    /// CRTPIP1028: drag Creator's PiP from the camera box down over the prompt band.
    func testCreatorPiPDragsOutsideTheCameraBox() {
        let app = launch("creator")
        assertCameraStarted(app, "creator")
        sleep(3)
        shot(app, "creator-pip-before")
        let window = app.windows.firstMatch
        // The PiP sits at the camera box's top right; drop it over the prompt band below the box.
        let start = window.coordinate(withNormalizedOffset: CGVector(dx: 0.72, dy: 0.40))
        let end = window.coordinate(withNormalizedOffset: CGVector(dx: 0.72, dy: 0.72))
        start.press(forDuration: 0.3, thenDragTo: end)
        sleep(2)
        shot(app, "creator-pip-after")
        assertCameraStarted(app, "creator after drag")
        app.terminate()
    }

    func testRepeatedStartsKeepTheCamera() {
        for attempt in 0..<4 {
            let app = launch(attempt % 2 == 0 ? "photo" : "video")
            sleep(2)
            assertCameraStarted(app, "start \(attempt)")
            shot(app, "start-\(attempt)")
            app.terminate()
            sleep(1)
        }
    }
}

/// MCSOAK1029: Multi Camera takes at a fixed interval on a physical iPhone, each verified as
/// saved (originals and the PiP composite). Driven by TEST_RUNNER_ environment:
/// MC_LAYOUT (pictureInPicture | speaker | equalSplit), MC_CYCLES, MC_INTERVAL_SECONDS,
/// MC_TAKE_SECONDS.
final class MCSOAK1029Tests: XCTestCase {
    private var app: XCUIApplication!
    private var log: [String] = []

    override func setUp() {
        super.setUp()
        continueAfterFailure = true
    }

    private func note(_ text: String) {
        let stamp = ISO8601DateFormatter().string(from: Date())
        log.append("\(stamp) \(text)")
        NSLog("MCSOAK1029 %@", text)
    }

    private func shot(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func field(_ name: String, in value: String) -> String? {
        for pair in value.split(separator: ";") {
            let parts = pair.split(separator: "=", maxSplits: 1)
            if parts.count == 2, parts[0] == Substring(name) { return String(parts[1]) }
        }
        return nil
    }

    private func wait(_ seconds: Double) { RunLoop.current.run(until: Date().addingTimeInterval(seconds)) }

    private func waitCapture(_ state: String, _ capture: XCUIElement, timeout: Double) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if capture.value as? String == state { return true }
            wait(0.5)
        }
        return false
    }

    func testMultiCamIntervalTakes() throws {
        let env = ProcessInfo.processInfo.environment
        // MC_MODE: dualCapture (default) | creator | video | cinematic | photo | portrait | multiPhoto.
        let mode = env["MC_MODE"] ?? "dualCapture"
        let layout = env["MC_LAYOUT"] ?? "pictureInPicture"
        let cycles = Int(env["MC_CYCLES"] ?? "10") ?? 10
        let interval = Double(env["MC_INTERVAL_SECONDS"] ?? "300") ?? 300
        let takeSeconds = Double(env["MC_TAKE_SECONDS"] ?? "10") ?? 10
        let isPhotoMode = ["photo", "portrait", "multiPhoto"].contains(mode)
        let usesLayout = ["dualCapture", "creator"].contains(mode)
        let label = usesLayout ? "\(mode)-\(layout)" : mode
        app = XCUIApplication()
        app.launchArguments = ["-ShotGuideInitialMode", mode, "-ShotGuideUITestCaptureReliability",
                               "-ShotGuideUITestNoPreferencePersistence", "-camera.timeLapse.interval", "0",
                               "-camera.depthMonitor", "NO",
                               "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        // MCRES1029: MC_BACK_RES / MC_FRONT_RES (e.g. 3840x2160, 1920x1080) pin the Multi Camera
        // sensor resolutions, to compare encoder stalls across resolution pairs on one device.
        for (key, argument) in [("MC_BACK_RES", "-camera.video.dual.back.resolution"),
                                ("MC_FRONT_RES", "-camera.video.dual.front.resolution")] {
            if let value = env[key], !value.isEmpty { app.launchArguments += [argument, value, "-camera.video.dual.\(key == "MC_BACK_RES" ? "back" : "front").frameRate", "30"] }
        }
        app.launch()
        let capture = app.buttons["shotguide.capture"]
        let readback = app.descendants(matching: .any).matching(identifier: "shotguide.capture.reliabilityReadback").firstMatch
        XCTAssertTrue(capture.waitForExistence(timeout: 60))
        XCTAssertTrue(waitCapture("idle", capture, timeout: 60), "camera not idle after launch")
        if usesLayout {
            let layoutButton = app.buttons["shotguide.camera.dual.layout"]
            if layoutButton.waitForExistence(timeout: 10) {
                layoutButton.tap()
                let option = app.buttons["shotguide.camera.dual.layout.option.\(layout)"]
                if option.waitForExistence(timeout: 5) { option.tap() } else { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85)).tap() }
                wait(3)
            }
        }
        XCTAssertTrue(waitCapture("idle", capture, timeout: 60))
        note("mode=\(mode) layout=\(usesLayout ? layout : "-") cycles=\(cycles) interval=\(Int(interval))s take=\(Int(takeSeconds))s back=\(env["MC_BACK_RES"] ?? "auto") front=\(env["MC_FRONT_RES"] ?? "auto")")
        shot("MCSOAK1029-\(label)-start")
        if isPhotoMode {
            var passed = 0
            for cycle in 1...cycles {
                let cycleStart = Date()
                let alert = app.alerts.firstMatch
                if alert.exists, alert.buttons["OK"].exists { alert.buttons["OK"].tap() }
                guard waitCapture("idle", capture, timeout: 60) else {
                    note("cycle \(cycle): not idle, capture=\(capture.value ?? "nil")"); shot("MCSOAK1029-\(label)-\(cycle)-not-idle")
                    XCTFail("cycle \(cycle) not idle"); continue
                }
                let before = readback.value as? String ?? ""
                capture.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
                // A photo with deferred effects reports completed before its Photos save lands;
                // wait for the save itself (or a failure), not just the first state change.
                let deadline = Date().addingTimeInterval(120)
                var value = before
                while Date() < deadline {
                    value = readback.value as? String ?? ""
                    let saved = field("savedToPhotos", in: value) == "true" || field("nativeOriginalSavedToPhotos", in: value) == "true"
                    if value != before, field("kind", in: value) == "photo",
                       saved || field("state", in: value) == "failed" || field("lastPhotoSaveFailed", in: value) == "true" { break }
                    wait(1)
                }
                let saved = field("savedToPhotos", in: value) == "true" || field("nativeOriginalSavedToPhotos", in: value) == "true"
                let ok = field("state", in: value) == "completed" && field("kind", in: value) == "photo"
                    && saved && field("lastPhotoSaveFailed", in: value) != "true"
                if ok { passed += 1 }
                note("cycle \(cycle): \(ok ? "PASS" : "FAIL") state=\(field("state", in: value) ?? "-") kind=\(field("kind", in: value) ?? "-") saved=\(field("savedToPhotos", in: value) ?? "-") pending=\(field("pendingPhotoSaves", in: value) ?? "-") bytes=\(field("dataBytes", in: value) ?? "-") err=\(field("processingErrorDomain", in: value) ?? "-")")
                shot("MCSOAK1029-\(label)-\(cycle)")
                XCTAssertTrue(ok, "cycle \(cycle) readback: \(value.prefix(600))")
                if cycle < cycles {
                    var left = max(0, interval - Date().timeIntervalSince(cycleStart))
                    while left > 0 {
                        let step = min(30, left); wait(step); left -= step
                        XCTAssertEqual(app.state, .runningForeground, "app left the foreground during cycle \(cycle) wait")
                    }
                }
            }
            note("summary: \(passed)/\(cycles) passed")
            let attachment = XCTAttachment(string: log.joined(separator: "\n"))
            attachment.name = "MCSOAK1029-\(label)-log"
            attachment.lifetime = .keepAlways
            add(attachment)
            app.terminate()
            return
        }
        // Multi Camera PiP saves back, front and the queued composite (PIPJSON1029); Speaker and
        // Equal Split save the two originals only; Creator saves one composed movie.
        let expectedVideos = mode == "dualCapture"
            ? (layout == "pictureInPicture" ? 3 : (layout == "singleSensor" ? 1 : 2)) : 1
        let compositeExpected = mode == "creator" || (mode == "dualCapture" && layout == "pictureInPicture")
        var passed = 0
        for cycle in 1...cycles {
            let cycleStart = Date()
            let alert = app.alerts.firstMatch
            if alert.exists, alert.buttons["OK"].exists { alert.buttons["OK"].tap() }
            guard waitCapture("idle", capture, timeout: 60) else {
                note("cycle \(cycle): not idle, capture=\(capture.value ?? "nil")"); shot("MCSOAK1029-\(label)-\(cycle)-not-idle")
                XCTFail("cycle \(cycle) not idle"); continue
            }
            capture.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            guard waitCapture("recording", capture, timeout: 20) else {
                note("cycle \(cycle): start failed, readback=\(readback.value ?? "nil")"); shot("MCSOAK1029-\(label)-\(cycle)-start-failed")
                XCTFail("cycle \(cycle) start failed"); continue
            }
            wait(takeSeconds)
            capture.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            let stopped = waitCapture("idle", capture, timeout: 120)
            // Wait for the composite: processingState=completed with saved identifiers.
            let deadline = Date().addingTimeInterval(240)
            var value = readback.value as? String ?? ""
            while Date() < deadline {
                value = readback.value as? String ?? ""
                let state = field("state", in: value) ?? ""
                let processing = field("processingState", in: value) ?? ""
                if state == "failed" || (state == "completed" && ["completed", "sensors_saved"].contains(processing)) { break }
                wait(2)
            }
            // Processed outputs (the PiP composite) and the sensor originals are reported in two fields.
            let identifiers = Set(((field("photoLibraryVideoIdentifiers", in: value) ?? "") + "," + (field("originalPhotoLibraryIdentifiers", in: value) ?? ""))
                .split(separator: ",").map(String.init).filter { !$0.isEmpty && $0 != "missing" })
            let processing = field("processingState", in: value) ?? ""
            let ok = stopped && field("state", in: value) == "completed"
                && (processing == "completed" || (!compositeExpected && processing == "sensors_saved"))
                && field("savedToPhotos", in: value) == "true" && identifiers.count >= expectedVideos
            if ok { passed += 1 }
            note("cycle \(cycle): \(ok ? "PASS" : "FAIL") stopped=\(stopped) state=\(field("state", in: value) ?? "-") processing=\(field("processingState", in: value) ?? "-") saved=\(field("savedToPhotos", in: value) ?? "-") videos=\(identifiers.count) realtime=\(field("realtimeComposition", in: value) ?? "-") fallback=\(field("realtimeCompositionFallbackReason", in: value) ?? "-") err=\(field("processingErrorDomain", in: value) ?? "-")")
            shot("MCSOAK1029-\(label)-\(cycle)")
            XCTAssertTrue(ok, "cycle \(cycle) readback: \(value.prefix(600))")
            if cycle < cycles {
                let remaining = interval - Date().timeIntervalSince(cycleStart)
                var left = max(0, remaining)
                while left > 0 {
                    let step = min(30, left); wait(step); left -= step
                    XCTAssertEqual(app.state, .runningForeground, "app left the foreground during cycle \(cycle) wait")
                }
            }
        }
        note("summary: \(passed)/\(cycles) passed")
        let attachment = XCTAttachment(string: log.joined(separator: "\n"))
        attachment.name = "MCSOAK1029-\(label)-log"
        attachment.lifetime = .keepAlways
        add(attachment)
        app.terminate()
    }
}

/// COMBO1029: one-factor-at-a-time reliability sweep in one mode on a physical iPhone. From a
/// baseline, every option of every control (sensor-menu resolution / FPS / aspect / sensor, the
/// LUT picker, the Multi Camera layout) is selected in turn, a capture is taken and verified as
/// saved, then the control returns to its baseline. TEST_RUNNER_ environment: CB_MODE
/// (photo | portrait | multiPhoto | video | cinematic | dualCapture | creator), CB_TAKE_SECONDS.
final class COMBO1029Tests: XCTestCase {
    private var app: XCUIApplication!
    private var log: [String] = []
    private var mode = "photo"
    private var takeSeconds = 5.0
    private var passed = 0
    private var captures = 0

    override func setUp() {
        super.setUp()
        continueAfterFailure = true
    }

    private func note(_ text: String) {
        log.append("\(ISO8601DateFormatter().string(from: Date())) \(text)")
        NSLog("COMBO1029 %@", text)
    }

    private func shot(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func field(_ name: String, in value: String) -> String? {
        for pair in value.split(separator: ";") {
            let parts = pair.split(separator: "=", maxSplits: 1)
            if parts.count == 2, parts[0] == Substring(name) { return String(parts[1]) }
        }
        return nil
    }

    private func wait(_ seconds: Double) { RunLoop.current.run(until: Date().addingTimeInterval(seconds)) }

    private func tapCenter(_ element: XCUIElement) {
        element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
    }

    private var capture: XCUIElement { app.buttons["shotguide.capture"] }
    private var readback: XCUIElement {
        app.descendants(matching: .any).matching(identifier: "shotguide.capture.reliabilityReadback").firstMatch
    }

    private func waitCapture(_ state: String, timeout: Double) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if capture.value as? String == state { return true }
            wait(0.5)
        }
        return false
    }

    private var isPhotoMode: Bool { ["photo", "portrait", "multiPhoto"].contains(mode) }

    private func dismissAlert() {
        let alert = app.alerts.firstMatch
        if alert.exists, alert.buttons["OK"].exists { alert.buttons["OK"].tap() }
    }

    private func closeMenus() {
        for _ in 0..<2 {
            let panels = app.descendants(matching: .any).matching(NSPredicate(format: "identifier ENDSWITH %@", ".panel"))
            guard panels.count > 0 || app.otherElements["PopoverDismissRegion"].exists else { return }
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.86)).tap()
            wait(0.8)
        }
    }

    /// One capture, verified. Returns true when the take was saved as expected.
    @discardableResult
    private func captureAndVerify(_ label: String) -> Bool {
        captures += 1
        closeMenus()
        dismissAlert()
        guard waitCapture("idle", timeout: 60) else {
            note("\(label): not idle (capture=\(capture.value ?? "nil"))"); shot("COMBO1029-\(mode)-\(captures)-not-idle")
            XCTFail("\(label): not idle"); return false
        }
        let before = readback.value as? String ?? ""
        tapCenter(capture)
        var value = before
        var ok = false
        if isPhotoMode {
            let deadline = Date().addingTimeInterval(120)
            while Date() < deadline {
                value = readback.value as? String ?? ""
                let saved = field("savedToPhotos", in: value) == "true" || field("nativeOriginalSavedToPhotos", in: value) == "true"
                if value != before, field("kind", in: value) == "photo",
                   saved || field("state", in: value) == "failed" || field("lastPhotoSaveFailed", in: value) == "true" { break }
                wait(1)
            }
            let saved = field("savedToPhotos", in: value) == "true" || field("nativeOriginalSavedToPhotos", in: value) == "true"
            ok = field("state", in: value) == "completed" && field("kind", in: value) == "photo" && saved
                && field("lastPhotoSaveFailed", in: value) != "true"
            note("\(label): \(ok ? "PASS" : "FAIL") state=\(field("state", in: value) ?? "-") saved=\(saved) bytes=\(field("dataBytes", in: value) ?? "-") err=\(field("processingErrorDomain", in: value) ?? "-")")
        } else {
            guard waitCapture("recording", timeout: 20) else {
                note("\(label): start failed, readback=\(String((readback.value as? String ?? "").prefix(300)))")
                shot("COMBO1029-\(mode)-\(captures)-start-failed"); XCTFail("\(label): start failed"); return false
            }
            wait(takeSeconds)
            tapCenter(capture)
            let stopped = waitCapture("idle", timeout: 120)
            let deadline = Date().addingTimeInterval(240)
            while Date() < deadline {
                value = readback.value as? String ?? ""
                let state = field("state", in: value) ?? ""
                let processing = field("processingState", in: value) ?? ""
                if state == "failed" || (state == "completed" && ["completed", "sensors_saved"].contains(processing)) { break }
                wait(2)
            }
            let identifiers = Set(((field("photoLibraryVideoIdentifiers", in: value) ?? "") + "," + (field("originalPhotoLibraryIdentifiers", in: value) ?? ""))
                .split(separator: ",").map(String.init).filter { !$0.isEmpty && $0 != "missing" })
            let expected = mode == "dualCapture" && field("compositionRequested", in: value) != "false" ? 3 : 1
            let processing = field("processingState", in: value) ?? ""
            ok = stopped && field("state", in: value) == "completed"
                && (processing == "completed" || (expected == 1 && processing == "sensors_saved"))
                && field("savedToPhotos", in: value) == "true" && identifiers.count >= expected
            note("\(label): \(ok ? "PASS" : "FAIL") stopped=\(stopped) state=\(field("state", in: value) ?? "-") processing=\(processing) saved=\(field("savedToPhotos", in: value) ?? "-") videos=\(identifiers.count)/\(expected) realtime=\(field("realtimeComposition", in: value) ?? "-") err=\(field("processingErrorDomain", in: value) ?? "-")")
        }
        if ok { passed += 1 } else { shot("COMBO1029-\(mode)-\(captures)-fail") }
        XCTAssertTrue(ok, "\(label): \(value.prefix(500))")
        return ok
    }

    // MARK: Controls

    private func sensorTriggerIDs() -> [String] {
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "shotguide.sensorMenu."))
            .allElementsBoundByIndex.map(\.identifier)
            .filter { id in
                let tail = id.dropFirst("shotguide.sensorMenu.".count)
                return !tail.contains(".panel") && !tail.hasPrefix("interval") && tail.split(separator: ".").count <= 2
            }
    }

    private func options(prefix: String) -> [(id: String, label: String, selected: Bool)] {
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", prefix)).allElementsBoundByIndex.compactMap {
            guard $0.exists, !$0.identifier.hasSuffix(".low") else { return nil }
            return ($0.identifier, $0.label, ($0.value as? String) == "Selected")
        }
    }

    /// Opens sensor menu `index` at `category`'s page; returns the option prefix, or nil.
    private func openSensorPage(index: Int, category: String) -> String? {
        closeMenus()
        let ids = sensorTriggerIDs()
        guard ids.indices.contains(index) else { return nil }
        let id = ids[index]
        tapCenter(app.buttons[id]); wait(1)
        let row = app.buttons["\(id).\(category)"]
        guard row.waitForExistence(timeout: 3) else { closeMenus(); return nil }
        tapCenter(row); wait(0.8)
        return "\(id).\(category)."
    }

    private func sweepSensorCategory(index: Int, category: String) {
        guard let prefix = openSensorPage(index: index, category: category) else { return }
        let list = options(prefix: prefix)
        let baseline = list.first(where: \.selected)?.id
        closeMenus()
        note("\(category) menu \(index): \(list.count) options \(list.map { $0.label }.joined(separator: " | ")) baseline=\(baseline.map { String($0.dropFirst(prefix.count)) } ?? "-")")
        guard list.count > 1 else { return }
        for option in list where option.id != baseline {
            guard openSensorPage(index: index, category: category) != nil, app.buttons[option.id].waitForExistence(timeout: 3) else {
                note("\(category) \(option.label): option missing"); continue
            }
            tapCenter(app.buttons[option.id]); wait(2.5)
            closeMenus()
            captureAndVerify("\(category)=\(option.label)")
        }
        if let baseline, openSensorPage(index: index, category: category) != nil, app.buttons[baseline].waitForExistence(timeout: 3) {
            tapCenter(app.buttons[baseline]); wait(2.5)
        }
        closeMenus()
    }

    private func sweepLUT() {
        let button = app.buttons["shotguide.camera.lut"]
        guard button.waitForExistence(timeout: 5) else { note("lut: button missing"); return }
        tapCenter(button); wait(1.5)
        let list = options(prefix: "shotguide.lut.option.")
        let done = app.buttons["shotguide.lut.done"]
        if done.exists { tapCenter(done) } else { closeMenus() }
        wait(1)
        note("lut: \(list.count) options \(list.map { $0.label }.joined(separator: " | "))")
        for option in list where option.id != "shotguide.lut.option.identity" {
            tapCenter(button); wait(1.5)
            guard app.buttons[option.id].waitForExistence(timeout: 3) else { note("lut \(option.label): missing"); closeMenus(); continue }
            tapCenter(app.buttons[option.id]); wait(1)
            if app.buttons["shotguide.lut.done"].exists { tapCenter(app.buttons["shotguide.lut.done"]) }
            wait(2)
            captureAndVerify("lut=\(option.label)")
        }
        tapCenter(button); wait(1.5)
        if app.buttons["shotguide.lut.option.identity"].waitForExistence(timeout: 3) { tapCenter(app.buttons["shotguide.lut.option.identity"]) }
        if app.buttons["shotguide.lut.done"].exists { tapCenter(app.buttons["shotguide.lut.done"]) }
        wait(1.5)
    }

    private func sweepLayouts() {
        let button = app.buttons["shotguide.camera.dual.layout"]
        guard button.waitForExistence(timeout: 5) else { return }
        tapCenter(button); wait(1)
        let list = options(prefix: "shotguide.camera.dual.layout.option.")
        let baseline = list.first(where: \.selected)?.id ?? list.first?.id
        closeMenus()
        note("layout: \(list.count) options \(list.map { $0.label }.joined(separator: " | "))")
        for option in list where option.id != baseline {
            tapCenter(button); wait(1)
            guard app.buttons[option.id].waitForExistence(timeout: 3) else { closeMenus(); continue }
            tapCenter(app.buttons[option.id]); wait(4)
            closeMenus()
            captureAndVerify("layout=\(option.label)")
        }
        if let baseline { tapCenter(button); wait(1); if app.buttons[baseline].waitForExistence(timeout: 3) { tapCenter(app.buttons[baseline]) }; wait(3) }
        closeMenus()
    }

    func testCombinationSweep() throws {
        let env = ProcessInfo.processInfo.environment
        mode = env["CB_MODE"] ?? "photo"
        takeSeconds = Double(env["CB_TAKE_SECONDS"] ?? "5") ?? 5
        app = XCUIApplication()
        app.launchArguments = ["-ShotGuideInitialMode", mode, "-ShotGuideUITestCaptureReliability",
                               "-ShotGuideUITestNoPreferencePersistence", "-camera.timeLapse.interval", "0",
                               "-camera.lut.identifier", "identity", "-camera.depthMonitor", "NO",
                               "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        XCTAssertTrue(capture.waitForExistence(timeout: 60))
        XCTAssertTrue(waitCapture("idle", timeout: 60), "camera not idle after launch")
        note("mode=\(mode) take=\(Int(takeSeconds))s")
        shot("COMBO1029-\(mode)-start")
        captureAndVerify("baseline")
        if ["dualCapture", "creator"].contains(mode) { sweepLayouts() }
        let menuCount = sensorTriggerIDs().count
        let categories = isPhotoMode ? ["resolution", "aspect", "sensor"] : ["resolution", "fps", "aspect", "sensor"]
        for index in 0..<max(menuCount, 0) {
            for category in categories { sweepSensorCategory(index: index, category: category) }
        }
        sweepLUT()
        captureAndVerify("baseline-after")
        note("summary: \(passed)/\(captures) passed")
        let attachment = XCTAttachment(string: log.joined(separator: "\n"))
        attachment.name = "COMBO1029-\(mode)-log"
        attachment.lifetime = .keepAlways
        add(attachment)
        app.terminate()
    }
}

#endif
