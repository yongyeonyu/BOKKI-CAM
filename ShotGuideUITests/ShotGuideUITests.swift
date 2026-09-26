import XCTest

final class ShotGuideUITests: XCTestCase {
    private var app: XCUIApplication!
    private var systemDialogMonitor: NSObjectProtocol?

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
        XCTAssertTrue(labels.contains { $0.contains("Rear") })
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
        for label in ["Prompt Top", "Prompt Bottom", "Prompt Side"] {
            XCTAssertTrue(app.buttons[label].waitForExistence(timeout: 5), "Layout menu item missing: \(label)")
        }
        app.buttons["Prompt Side"].tap()
        layout.tap()
        XCTAssertEqual(app.buttons["Prompt Side"].value as? String, "Selected")
        app.buttons["Prompt Top"].tap()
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
            "-camera.video.dual.back.lensID", "demo-back"]
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()
        for layoutID in ["equalSplit", "speaker", "portraitOnTop", "landscapeOnTop", "pictureInPicture"] {
            let menu = app.buttons["shotguide.camera.dual.layout"]
            XCTAssertTrue(menu.waitForExistence(timeout: 15))
            menu.tap()
            let choice = app.buttons["shotguide.camera.dual.layout.option.\(layoutID)"]
            XCTAssertTrue(choice.waitForExistence(timeout: 5))
            XCTAssertGreaterThanOrEqual(choice.frame.minY, menu.frame.maxY)
            choice.tap()
            XCTAssertTrue(menu.waitForExistence(timeout: 15))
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
            for label in ["허용", "앱 사용 중 허용", "Allow", "Allow While Using the App"] {
                let button = alert.buttons[label]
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

        let modeSwitches = captureIntegerField("modeSwitches", in: done) ?? 0
        XCTAssertGreaterThan(
            modeSwitches, 0,
            "SESRACE925: 모드 전환이 한 번도 실행되지 않아 세션 교체 경로를 밟지 못했습니다: \(done)"
        )
        let iterations = captureIntegerField("iterations", in: done) ?? 0
        XCTAssertGreaterThanOrEqual(
            iterations, Int(requestedIterations) ?? 60,
            "SESRACE925: 요청한 반복 횟수를 채우지 못했습니다: \(done)"
        )

        // SPCRSH9231D: entering .spatialVideo runs setSpatialVideoCaptureEnabled
        // on the capture queue while the following mode switch rebinds the
        // preview layer on the main thread — the deadlock (0x8BADF00D) trigger.
        // Reaching state=done without a hang proves the path is crash-free; a
        // spatialEntries count > 0 proves the device actually exercised it (0 is
        // acceptable only on hardware without spatial-video support).
        if captureField("spatialSupported", in: done) == "true" {
            let spatialEntries = captureIntegerField("spatialEntries", in: done) ?? 0
            XCTAssertGreaterThan(
                spatialEntries, 0,
                "SPCRSH9231D: spatialVideo에 한 번도 진입하지 못해 프리뷰 리바인드 데드락 경로를 검증하지 못했습니다: \(done)"
            )
        }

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
        XCTAssertTrue(app.buttons["Prompt Top"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Prompt Bottom"].exists)
        XCTAssertTrue(app.buttons["Prompt Side"].exists)
        app.buttons["Prompt Bottom"].tap()
        layout.tap()
        XCTAssertEqual(app.buttons["Prompt Bottom"].value as? String, "Selected")
        app.buttons["Prompt Top"].tap()
        layout.tap()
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

    func testPanoramaGuideRemainsInsidePortraitUIInBothLandscapeDirections() throws {
        try XCTSkipUnless(isSimulator, "Simulator panorama guide regression")
        for (orientation, prefix) in [("landscapeLeft", "landscapeLeft|90|"),
                                      ("landscapeRight", "landscapeRight|-90|")] {
            app.launchArguments = [
                "-ShotGuideCameraDemo", "-ShotGuideInitialMode", "pano",
                "-ShotGuideUITestOrientation", "-ShotGuideUITestPhysicalOrientation", orientation
            ]
            launchAndAssertSurface()
            dismissDeviceStatusAlertIfNeeded()
            let guide = app.descendants(matching: .any)["shotguide.panorama.guide"]
            let readback = app.staticTexts["shotguide.camera.orientationReadback"]
            XCTAssertTrue(guide.waitForExistence(timeout: 10))
            XCTAssertNotNil(waitForAccessibilityValuePrefix(prefix, in: readback, timeout: 10), "actual=\(String(describing: readback.value))")
            XCTAssertTrue(app.windows.firstMatch.frame.contains(guide.frame), "\(guide.frame)")
            keepScreenshot("ALLTMP9061-panorama-\(orientation)")
            app.terminate()
        }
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
        app.launchArguments = ["-ShotGuideInitialMode", "multiPhoto", "-ShotGuideUITestSensorSelection", "-ShotGuideUITestMultiPhotoReliability"]
        if isSimulator { app.launchArguments.append("-ShotGuideCameraDemo") }
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()
        for layout in ["grid2x2", "verticalFilmstrip", "horizontalFilmstrip", "carousel", "rearThree"] {
            let layoutMenu = app.buttons["shotguide.camera.multiPhotoLayout"]
            layoutMenu.tap()
            let option = app.buttons["shotguide.camera.multiPhotoLayout.option.\(layout)"]
            XCTAssertTrue(option.waitForExistence(timeout: 5))
            option.tap()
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
            menu.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            let rotation = app.buttons["\(menuID).rotation"]
            XCTAssertTrue(rotation.waitForExistence(timeout: 5), "Sensor settings must open after \(layout)")
            rotation.tap()
            let auto = app.buttons["\(menuID).rotation.auto"]
            XCTAssertTrue(auto.waitForExistence(timeout: 5))
            auto.tap()
        }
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
            "-ShotGuideUITestSkipPhotoSave"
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
            "-ShotGuideUITestSkipPhotoSave"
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
            XCTAssertTrue(menu.isHittable)
            XCTAssertGreaterThanOrEqual(menu.frame.width, 43)
            XCTAssertGreaterThanOrEqual(menu.frame.height, 43)
            XCTAssertTrue(preview.frame.insetBy(dx: -1, dy: -1).contains(menu.frame))
        }

        assertMenu(verticalMenu, inside: verticalPreview)
        assertMenu(horizontalMenu, inside: horizontalPreview)
        XCTAssertEqual(verticalMenu.frame.midY < horizontalMenu.frame.midY,
                       verticalPreview.frame.midY < horizontalPreview.frame.midY)
        let topPreview = verticalPreview.frame.midY < horizontalPreview.frame.midY ? verticalPreview : horizontalPreview
        let bottomPreview = verticalPreview.frame.midY < horizontalPreview.frame.midY ? horizontalPreview : verticalPreview
        let topMenu = verticalPreview.frame.midY < horizontalPreview.frame.midY ? verticalMenu : horizontalMenu
        let bottomMenu = verticalPreview.frame.midY < horizontalPreview.frame.midY ? horizontalMenu : verticalMenu
        XCTAssertEqual(topMenu.frame.maxY, topPreview.frame.maxY - 4, accuracy: 2)
        XCTAssertEqual(bottomMenu.frame.minY, bottomPreview.frame.minY + 4, accuracy: 2)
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
        for (index, role) in roles.enumerated() {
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
            XCTAssertTrue(tile.frame.insetBy(dx: -1, dy: -1).contains(row.frame))
            XCTAssertTrue(row.frame.insetBy(dx: -1, dy: -1).contains(resolutionBadge.frame))
            XCTAssertEqual(index < 2, row.frame.midY > tile.frame.midY)
            for control in [position, selection, settings] {
                XCTAssertGreaterThanOrEqual(control.frame.height, 43)
                XCTAssertTrue(row.frame.insetBy(dx: -1, dy: -1).contains(control.frame))
            }
            settings.tap()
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

    func testHUDED914A1EditHUDFromOffEnablesHUD() throws {
        try XCTSkipUnless(isSimulator, "HUD edit command fixture")
        app.launchArguments = [
            "-ShotGuideCameraDemo",
            "-ShotGuideUITestRideHUDPreview",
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
        turnOff.tap()

        hudMenu.tap()
        let editHUD = app.buttons["Edit HUD"]
        XCTAssertTrue(editHUD.waitForExistence(timeout: 5))
        XCTAssertTrue(editHUD.isHittable)
        XCTAssertTrue(editHUD.isEnabled, "Edit HUD must remain available while HUD is Off")
        editHUD.tap()

        let deselect = app.descendants(matching: .any)
            .matching(identifier: "shotguide.ride.hud.deselect")
            .firstMatch
        XCTAssertTrue(deselect.waitForExistence(timeout: 5))
        hudMenu.tap()
        XCTAssertTrue(app.buttons["Turn GPS HUD Off"].waitForExistence(timeout: 5))
        let doneEditing = app.buttons["Done Editing HUD"]
        XCTAssertTrue(doneEditing.waitForExistence(timeout: 5))
        XCTAssertTrue(doneEditing.isHittable)
        doneEditing.tap()
        XCTAssertFalse(deselect.waitForExistence(timeout: 3))
    }

    func testHUDED914A1SpeedometerEditAndDone() throws {
        try XCTSkipUnless(isSimulator, "HUD speedometer edit fixture")
        app.launchArguments = [
            "-ShotGuideCameraDemo",
            "-ShotGuideUITestRideHUDPreview",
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

        hudMenu.tap()
        let editHUD = app.buttons["Edit HUD"]
        XCTAssertTrue(editHUD.waitForExistence(timeout: 5))
        XCTAssertTrue(editHUD.isHittable)
        editHUD.tap()

        let deselect = app.descendants(matching: .any)
            .matching(identifier: "shotguide.ride.hud.deselect")
            .firstMatch
        XCTAssertTrue(deselect.waitForExistence(timeout: 5))
        let speedHUD = app.descendants(matching: .any)
            .matching(identifier: "shotguide.ride.hud")
            .firstMatch
        XCTAssertTrue(speedHUD.exists)

        hudMenu.tap()
        let doneEditing = app.buttons["Done Editing HUD"]
        XCTAssertTrue(doneEditing.waitForExistence(timeout: 5))
        XCTAssertTrue(doneEditing.isHittable)
        doneEditing.tap()
        XCTAssertFalse(deselect.waitForExistence(timeout: 3))
    }

    func testRideDashboardHUDPreviewShowsSelectedTelemetryLayout() throws {
        try XCTSkipUnless(isSimulator, "대시보드 HUD 시각 검증은 simulator fixture에서 실행합니다.")
        app.launchArguments = [
            "-ShotGuideCameraDemo",
            "-ShotGuideUITestRideHUDPreview",
            "-camera.multicam.layout", "portraitOnTop"
        ]
        launchAndAssertSurface()
        dismissDeviceStatusAlertIfNeeded()

        let hud = app.descendants(matching: .any)
            .matching(identifier: "shotguide.ride.hud")
            .firstMatch
        XCTAssertTrue(hud.waitForExistence(timeout: 10))
        for label in ["Altitude", "Grade", "Total Distance", "Pace", "Heart Rate", "Apple Watch", "Connected", "142", "1.62"] {
            XCTAssertTrue(
                app.staticTexts[label].waitForExistence(timeout: 5),
                "대시보드 텍스트 누락: \(label)"
            )
        }
        XCTAssertFalse(app.descendants(matching: .any)
            .matching(identifier: "shotguide.audio.waveform")
            .firstMatch.exists)

        keepScreenshot("CAM906B001-HUD-before-editing")
        let hudMenu = app.buttons["shotguide.ride.hud.menu"]
        XCTAssertTrue(hudMenu.waitForExistence(timeout: 5))
        hudMenu.tap()
        let editHUD = app.buttons["Edit HUD"]
        XCTAssertTrue(editHUD.waitForExistence(timeout: 5))
        XCTAssertTrue(editHUD.isHittable)
        editHUD.tap()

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
        XCTAssertTrue(deselect.exists, "HUD 바깥탭은 선택만 해제해야 합니다.")
        XCTAssertFalse(mapHandle.exists, "HUD 바깥탭은 선택된 위젯의 하이라이트를 해제해야 합니다.")
        hudMenu.tap()
        let doneEditing = app.buttons["Done Editing HUD"]
        XCTAssertTrue(doneEditing.waitForExistence(timeout: 5))
        doneEditing.tap()
        XCTAssertFalse(deselect.waitForExistence(timeout: 3), "Done Editing HUD가 편집을 종료해야 합니다.")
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
        menu.tap()
        let edit = app.buttons["Edit HUD"]
        XCTAssertTrue(edit.waitForExistence(timeout: 5))
        XCTAssertTrue(edit.isHittable)
        edit.tap()

        let deselect = app.descendants(matching: .any)
            .matching(identifier: "shotguide.ride.hud.deselect")
            .firstMatch
        XCTAssertTrue(
            deselect.waitForExistence(timeout: 5),
            "HUD 편집 모드가 활성화되어야 개별 위젯 제스처를 검증할 수 있습니다."
        )

        let widgets = ["date", "altitude", "grade", "acceleration", "distance", "pace", "map"]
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
        menu.tap()
        let edit = app.buttons["Edit HUD"]
        XCTAssertTrue(edit.waitForExistence(timeout: 5))
        edit.tap()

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
        menu.tap()
        XCTAssertTrue(app.buttons["Edit HUD"].waitForExistence(timeout: 5))
        app.buttons["Edit HUD"].tap()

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

        let dismissKeyboard = app.buttons["shotguide.creator.keyboardDismiss"]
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
        XCTAssertTrue(summary.label.contains("Front "))
        XCTAssertTrue(summary.label.contains("Rear "))
        XCTAssertFalse(summary.label.contains("전면"))
        XCTAssertFalse(summary.label.contains("후면"))
        let topBar = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.topBar")
            .firstMatch
        XCTAssertTrue(topBar.waitForExistence(timeout: 5))
        XCTAssertTrue(topBar.frame.insetBy(dx: -1, dy: -1).contains(summary.frame))
        XCTAssertLessThan(abs(topBar.frame.midY - summary.frame.midY), 12)
        keepScreenshot("CAM30LBL01-compact-dual-camera-labels")
    }

    func testSensorMenuResolutionShowsLastOptionAndPreservesSelectionOnSimulator() throws {
        try XCTSkipUnless(isSimulator, "영상 센서 메뉴는 simulator demo에서 검증합니다.")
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
        let expectedAnchor = isSimulator ? "0.250,0.250" : "0.160,0.200"
        XCTAssertTrue(waitForAccessibilityValue(expectedAnchor, in: anchorReadback, timeout: 10))
        XCTAssertTrue(delete.isEnabled)
        delete.tap()
        XCTAssertTrue(waitForAccessibilityValue("1", in: pathCount, timeout: 10))
        undo.tap()
        XCTAssertTrue(waitForAccessibilityValue("2", in: pathCount, timeout: 10))
        XCTAssertTrue(waitForAccessibilityValue("2", in: selectedPath, timeout: 10))
        redo.tap()
        XCTAssertTrue(waitForAccessibilityValue("1", in: pathCount, timeout: 10))

        let colorPreset = app.buttons["shotguide.camera.overlayGrid.style.colorPreset"]
        let widthIncrease = app.buttons["shotguide.camera.overlayGrid.style.width.increase"]
        let dash = app.buttons["shotguide.camera.overlayGrid.style.dash"]
        let closed = app.buttons["shotguide.camera.overlayGrid.style.closed"]
        XCTAssertTrue(colorPreset.waitForExistence(timeout: 10))
        XCTAssertTrue(widthIncrease.waitForExistence(timeout: 10))
        XCTAssertTrue(dash.waitForExistence(timeout: 10))
        XCTAssertTrue(closed.waitForExistence(timeout: 10))
        colorPreset.tap()
        widthIncrease.tap()
        dash.tap()
        closed.tap()
        XCTAssertTrue(waitForAccessibilityValue("White|2.0|Dashed|Closed", in: styleReadback, timeout: 10))
        keepScreenshot("CAM30GRID1-overlay-grid-editor")
        save.tap()

        XCTAssertTrue(grid.waitForExistence(timeout: 10))
        XCTAssertTrue(waitForAccessibilityValue("오버레이 그리드 1", in: grid, timeout: 10))
        let preview = app.descendants(matching: .any)
            .matching(identifier: "shotguide.camera.overlayGrid.preview")
            .firstMatch
        XCTAssertTrue(preview.waitForExistence(timeout: 10))
        XCTAssertTrue(waitForAccessibilityValue("사용자 오버레이 경로 1개", in: preview, timeout: 10))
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
            XCTAssertTrue(waitForAccessibilityValue("White|2.0|Dashed|Closed", in: styleReadback, timeout: 10))
            app.buttons["shotguide.camera.overlayGrid.cancel"].tap()
            return
        }

        grid.tap()
        XCTAssertTrue(slots[0].waitForExistence(timeout: 10))
        slots[0].tap()
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        XCTAssertTrue(waitForAccessibilityValue("1", in: pathCount, timeout: 10))
        XCTAssertTrue(waitForAccessibilityValue("White|2.0|Dashed|Closed", in: styleReadback, timeout: 10))
        XCTAssertTrue(waitForAccessibilityValue("", in: preview, timeout: 5), "편집 중 저장된 오버레이를 이중 표시하면 안 됩니다.")
        app.buttons["shotguide.camera.overlayGrid.cancel"].tap()
        XCTAssertTrue(waitForAccessibilityValue("사용자 오버레이 경로 1개", in: preview, timeout: 5))

        grid.tap()
        XCTAssertTrue(firstPreset.waitForExistence(timeout: 10))
        firstPreset.tap()
        XCTAssertTrue(
            waitForAccessibilityValue("Rule of thirds + 오버레이 그리드 1", in: grid, timeout: 10)
        )

        grid.tap()
        let builtInOff = app.buttons["shotguide.camera.grid.preset.off"]
        XCTAssertTrue(builtInOff.waitForExistence(timeout: 10))
        builtInOff.tap()
        XCTAssertTrue(waitForAccessibilityValue("오버레이 그리드 1", in: grid, timeout: 10))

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
        XCTAssertTrue(waitForAccessibilityValue("32×32 + 오버레이 그리드 1", in: grid, timeout: 10))

        grid.tap()
        XCTAssertTrue(builtInOff.waitForExistence(timeout: 10))
        builtInOff.tap()
        XCTAssertTrue(waitForAccessibilityValue("오버레이 그리드 1", in: grid, timeout: 10))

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
        XCTAssertTrue(waitForAccessibilityValue("오버레이 그리드 1", in: relaunchedGrid, timeout: 10))
        XCTAssertTrue(relaunchedPreview.waitForExistence(timeout: 10))
        XCTAssertTrue(
            waitForAccessibilityValue("사용자 오버레이 경로 1개", in: relaunchedPreview, timeout: 10)
        )

        relaunchedGrid.tap()
        let savedSlot = app.buttons["shotguide.camera.overlayGrid.slot.1"]
        XCTAssertTrue(savedSlot.waitForExistence(timeout: 10))
        savedSlot.tap()
        let cancel = app.buttons["shotguide.camera.overlayGrid.cancel"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 10))
        cancel.tap()
        XCTAssertTrue(relaunchedGrid.waitForExistence(timeout: 10))
        XCTAssertTrue(waitForAccessibilityValue("오버레이 그리드 1", in: relaunchedGrid, timeout: 10))
        XCTAssertTrue(
            waitForAccessibilityValue("사용자 오버레이 경로 1개", in: relaunchedPreview, timeout: 10)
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
        let rectangle = app.buttons["shotguide.camera.overlayGrid.tool.rectangle"]
        let ellipse = app.buttons["shotguide.camera.overlayGrid.tool.ellipse"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 10))
        XCTAssertTrue(pathCount.waitForExistence(timeout: 10))
        XCTAssertTrue(selectedPath.waitForExistence(timeout: 10))
        XCTAssertTrue(styleReadback.waitForExistence(timeout: 10))
        XCTAssertTrue(toolbar.waitForExistence(timeout: 10))
        XCTAssertTrue(rectangle.waitForExistence(timeout: 10))
        XCTAssertTrue(ellipse.waitForExistence(timeout: 10))
        XCTAssertEqual(rectangle.label, "Rectangle")
        XCTAssertEqual(ellipse.label, "Ellipse")
        XCTAssertEqual(app.buttons["shotguide.camera.overlayGrid.save"].label, "Save")

        rectangle.tap()
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.22, dy: 0.32)).press(
            forDuration: 0.05,
            thenDragTo: canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.72, dy: 0.58)),
            withVelocity: .slow,
            thenHoldForDuration: 0
        )
        XCTAssertTrue(waitForAccessibilityValue("1", in: pathCount, timeout: 10))
        XCTAssertTrue(waitForAccessibilityValue("Yellow|1.5|Solid|Closed", in: styleReadback, timeout: 10))

        if !ellipse.isHittable { toolbar.swipeLeft() }
        XCTAssertTrue(ellipse.isHittable)
        ellipse.tap()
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
        XCTAssertTrue(waitForAccessibilityValue("사용자 오버레이 경로 2개", in: preview, timeout: 10))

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
                "50% 오버레이 사진, 사용자 오버레이 경로 1개",
                in: preview,
                timeout: 10
            )
        )
        keepScreenshot("GRDPH8311-photo-vector-live-preview")

        let grid = app.buttons["shotguide.camera.grid"]
        XCTAssertTrue(grid.waitForExistence(timeout: 10))
        grid.tap()
        XCTAssertTrue(app.buttons["shotguide.camera.overlayGrid.photo.toggle.2"].waitForExistence(timeout: 2))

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
            NSPredicate(format: "label == %@", "Grid, 오버레이 그리드 2")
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
        XCTAssertTrue(waitForAccessibilityValue("사용자 오버레이 경로 1개", in: relaunchedPreview, timeout: 10))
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
        expectation(for: NSPredicate { _, _ in viewport.exists && viewport.frame.width > viewport.frame.height }, evaluatedWith: viewport)
        waitForExpectations(timeout: 15)
        keepScreenshot("ALLTMP0001-landscape-framing")
        menu.tap()
        app.buttons["shotguide.sensorMenu.backWide.interval"].tap()
        for value in ["0.0", "1.0", "2.0", "5.0", "10.0", "30.0"] {
            XCTAssertTrue(app.buttons["shotguide.sensorMenu.backWide.interval." + value].exists)
        }
        app.buttons["shotguide.sensorMenu.backWide.interval.1.0"].tap()
        menu.tap()
        XCTAssertTrue((app.buttons["shotguide.sensorMenu.backWide.interval"].value as? String)?.contains("30fps") == true)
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

        XCTAssertTrue(capture.isEnabled && capture.isHittable)
        capture.tap()
        XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 45))
    }

    func testPhotoShutterCapturesAndSavesOriginalOnRealDevice() throws {
        try XCTSkipIf(isSimulator, "실제 사진 촬영·Photos 저장은 실기기에서만 검증합니다.")
        defer { XCUIDevice.shared.orientation = .portrait }

        XCUIDevice.shared.orientation = .portrait
        app = XCUIApplication()
        app.launchArguments = [
            "-ShotGuideControlsExpanded",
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
        XCTAssertTrue(waitForAccessibilityValue("state=idle", in: readback, timeout: 5))
        XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 30))
        XCTAssertTrue(capture.isEnabled && capture.isHittable)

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

        for modeID in simulatorDemoModeIDs.filter({ $0 != "dualAspect" }) {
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
            app.launchArguments = ["-ShotGuideCameraDemo", "-ShotGuideInitialMode", mode]
            if mode == "multiPhoto" {
                app.launchArguments += ["-ShotGuideUITestSensorSelection", "-ShotGuideUITestMultiPhotoReliability"]
            }
            launchAndAssertSurface()
            dismissDeviceStatusAlertIfNeeded()
            let controls = ["shotguide.camera.recent", "shotguide.capture", "shotguide.camera.flip"]
                .map { app.buttons[$0] }
            for control in controls { XCTAssertTrue(control.waitForExistence(timeout: 10)) }
            let lensStrip = app.descendants(matching: .any)
                .matching(identifier: "shotguide.camera.lensStrip")
                .firstMatch
            let expectsLensStrip = !["dualCapture", "dualAspect", "creator", "multiPhoto"].contains(mode)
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

    func testAllAvailableCameraModesRemainReadyOnRealDevice() throws {
        try XCTSkipIf(isSimulator, "전체 카메라 모드 전환은 실제 iPhone에서 검증합니다.")
        defer { XCUIDevice.shared.orientation = .portrait }

        XCUIDevice.shared.orientation = .portrait
        app = XCUIApplication()
        app.launchArguments = [
            "-ShotGuideControlsExpanded",
            "-ShotGuideInitialMode",
            "photo",
            "-ShotGuideUITestSkipPhotoSave",
            "-ShotGuideUITestResourceCapability"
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

        let available = cameraModeIDs.filter { modeID in
            app.buttons["shotguide.camera.mode.\(modeID)"].waitForExistence(timeout: 1)
        }
        XCTAssertTrue(available.contains("photo"), "기본 사진 모드가 노출되지 않았습니다.")
        XCTAssertTrue(available.contains("video"), "기본 비디오 모드가 노출되지 않았습니다.")

        guard let initialMode = modePicker.value as? String,
              var currentIndex = available.firstIndex(of: initialMode) else {
            XCTFail("현재 모드가 capability에 노출된 목록에 없습니다: \(modePicker.value as? String ?? "none")")
            return
        }

        func dragToAdjacentMode(forward: Bool) {
            let start = modePicker.coordinate(
                withNormalizedOffset: CGVector(dx: forward ? 0.85 : 0.15, dy: 0.5)
            )
            start.press(
                forDuration: 0.05,
                thenDragTo: start.withOffset(
                    CGVector(dx: forward ? -50 : 50, dy: 0)
                ),
                withVelocity: .fast,
                thenHoldForDuration: 0
            )
        }

        var passed: [String] = []
        for targetIndex in available.indices {
            while currentIndex != targetIndex {
                let movingForward = currentIndex < targetIndex
                let nextIndex = currentIndex + (movingForward ? 1 : -1)
                let expectedMode = available[nextIndex]
                let previous = modePicker.value as? String ?? ""
                dragToAdjacentMode(forward: movingForward)
                XCTAssertEqual(
                    waitForValueChange(in: modePicker, from: previous, timeout: 45),
                    expectedMode,
                    "\(expectedMode) 모드로 스와이프 전환되지 않았습니다. 현재값: \(modePicker.value as? String ?? "none")"
                )
                currentIndex = nextIndex
            }

            let modeID = available[targetIndex]
            XCTAssertTrue(
                waitForCaptureState("idle", capture: capture, timeout: 45),
                "\(modeID) 모드에서 camera graph가 idle로 복귀하지 않았습니다."
            )
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 5))
            passed.append(modeID)
        }

        let attachment = XCTAttachment(
            string: "available=\(available.joined(separator: ",")) passed=\(passed.joined(separator: ","))"
        )
        attachment.name = "All available camera modes ready readback"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testSlowMotionAndTimeLapseSensorMenusDoNotMoveModeRailOnRealDevice() throws {
        try XCTSkipIf(isSimulator, "영상 센서 메뉴와 mode rail 분리는 실제 iPhone에서 검증합니다.")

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
            XCTAssertTrue(waitForAccessibilityValue("state=idle", in: readback, timeout: 5))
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
        app.launchArguments = ["-ShotGuideInitialMode", "dualCapture", "-ShotGuideUITestSkipPhotoSave"]
        launchAndAssertSurface()
        for identifier in ["shotguide-teal_punch", "shotguide-golden_years_film", "shotguide-faded_memories", "shotguide-night_glow", "shotguide-emerald_film", "identity"] {
            app.buttons["shotguide.camera.lut"].tap()
            let option = app.buttons["shotguide.lut.option.\(identifier)"]
            XCTAssertTrue(app.buttons["shotguide.lut.done"].waitForExistence(timeout: 15))
            for _ in 0..<4 where !option.isHittable { app.scrollViews.firstMatch.swipeUp() }
            XCTAssertTrue(option.isHittable)
            option.tap()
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
        XCTAssertTrue(labels.contains { $0.contains("Rear") })
        XCTAssertTrue(labels.contains { $0.contains("Unused") })
        XCTAssertFalse(lanes[0].frame.intersects(lanes[1].frame))
        XCTAssertFalse(lanes[1].frame.intersects(lanes[2].frame))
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
        app.launchArguments = ["-ShotGuideInitialMode", "photo", "-ShotGuideUITestCaptureReliability"]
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

        let panel = app.otherElements["shotguide.camera.settingsPanel"]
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
            "전면·후면·미사용 마이크 3개 waveform lane이 모두 표시되지 않았습니다."
        )
        let labels = liveWaveforms.allElementsBoundByIndex.map(\.label)
        XCTAssertTrue(labels.contains { $0.contains("Front") })
        XCTAssertTrue(labels.contains { $0.contains("Rear") })
        XCTAssertTrue(labels.contains { $0.contains("Unused") })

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

    func testEnhancedMicrophoneVideoShutterCapturesValidatedMovieOnRealDevice() throws {
        try assertValidatedVideoSave(enhancedMicrophoneEnabled: true)
    }

    func testFMTMIC2701CombinationMenuOnRealDevice() throws {
        try XCTSkipIf(isSimulator, "Requires physical format capabilities")
        XCUIDevice.shared.orientation = .portrait
        app = XCUIApplication()
        app.launchArguments = ["-ShotGuideInitialMode", "video", "-ShotGuideControlsExpanded",
            "-ShotGuideUITestCaptureReliability", "-ShotGuideUITestCameraCapabilityProbe",
            "-ShotGuideUITestNoPreferencePersistence", "-camera.video.horizonLockMode", "off",
            "-camera.hdr", "NO", "-camera.video.resolution", "1920x1080",
            "-camera.video.frameRate", "30", "-camera.audio.enhancedMicrophoneEnabled", "NO",
            "-camera.video.shakeStabilizationStrength", "off"]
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
        }
        func verifyMaximum(_ label: String) {
            let ready = NSPredicate { _, _ in
                let v = value()
                return self.captureField("active", in: v) == self.captureField("selectedResolution", in: v)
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
            let listed = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", prefix + ".resolution.")).allElementsBoundByIndex
            XCTAssertEqual(Set(listed.map { String($0.identifier.dropFirst((prefix + ".resolution.").count)) }), expected)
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
        let sensorMenu = menu(); let prefix = sensorMenu.identifier
        sensorMenu.tap(); app.buttons[prefix + ".resolution"].tap()
        let manual = app.buttons[prefix + ".resolution.1920x1080"]
        XCTAssertTrue(manual.exists); manual.tap()
        XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 40))
        menu().tap()
        XCTAssertEqual(captureField("selectedResolution", in: value()), "1920x1080", value())
        keepScreenshot("FMTMIC2701-manual-reopened")
        dismiss()
        horizon.tap()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == 'off'"), object: horizon)], timeout: 30), .completed)
        XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 40))
        verifyMaximum("enhanced-unlocked")
        let shake = app.buttons["shotguide.camera.shakeStabilization"]
        for strength in ["5%", "10%", "15%", "Off"] {
            shake.tap()
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "value == %@", strength), object: shake)], timeout: 15), .completed)
            XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 40))
            verifyMaximum("enhanced-shake-" + strength)
            if strength == "15%" {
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

    private func assertValidatedVideoSave(enhancedMicrophoneEnabled: Bool) throws {
        try XCTSkipIf(isSimulator, "실제 MOV·오디오 저장은 iPhone에서만 검증합니다.")
        XCUIDevice.shared.orientation = .portrait
        app = XCUIApplication()
        app.launchArguments = [
            "-ShotGuideControlsExpanded",
            "-ShotGuideInitialMode",
            "video",
            "-ShotGuideUITestCaptureReliability",
            "-ShotGuideUITestNoPreferencePersistence",
            "-camera.video.horizonLockMode",
            "off",
            "-camera.hdr",
            "NO",
            "-camera.lut.identifier",
            "identity",
            "-camera.audio.enhancedMicrophoneEnabled",
            enhancedMicrophoneEnabled ? "YES" : "NO",
            "-camera.video.resolution", "1920x1080",
            "-camera.video.frameRate", "30"
        ]
        launchAndAssertSurface()

        let enhancedMicrophone = app.buttons["shotguide.camera.enhancedMic"]
        XCTAssertTrue(enhancedMicrophone.waitForExistence(timeout: 5))
        XCTAssertEqual(
            enhancedMicrophone.value as? String,
            enhancedMicrophoneEnabled ? "on" : "off"
        )

        let capture = app.buttons["shotguide.capture"]
        let readback = app.descendants(matching: .any)
            .matching(identifier: "shotguide.capture.reliabilityReadback")
            .firstMatch
        XCTAssertTrue(capture.waitForExistence(timeout: 15))
        XCTAssertTrue(readback.waitForExistence(timeout: 5))
        XCTAssertTrue(waitForCaptureState("idle", capture: capture, timeout: 30))
        XCTAssertTrue(capture.isEnabled && capture.isHittable)

        capture.tap()
        XCTAssertTrue(
            waitForCaptureState("recording", capture: capture, timeout: 15),
            "비디오 중앙 셔터가 recording 상태로 진입하지 않았습니다."
        )
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        XCTAssertEqual(capture.value as? String, "recording")

        capture.tap()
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

    func testDualAspectShutterCapturesAndSavesBothVideosOnRealDevice() throws {
        try XCTSkipIf(isSimulator, "세로·가로 영상과 Photos 저장은 iPhone에서만 검증합니다.")
        XCUIDevice.shared.orientation = .portrait
        app = XCUIApplication()
        app.launchArguments = [
            "-ShotGuideControlsExpanded",
            "-ShotGuideInitialMode",
            "dualAspect",
            "-ShotGuideUITestCaptureReliability",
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
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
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

        capture.tap()
        XCTAssertTrue(waitForCaptureState("recording", capture: capture, timeout: 15))
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        capture.tap()
        allowPhotoLibraryPromptIfNeeded()
        XCTAssertTrue(
            waitForCaptureState("idle", capture: capture, timeout: 180),
            "세로·가로 파생 영상 저장 후 셔터가 idle로 복귀하지 않았습니다."
        )

        guard let value = waitForAccessibilityValuePrefix(
            "state=completed;kind=video",
            in: readback,
            timeout: 15
        ) else {
            XCTFail("세로·가로 capture readback이 완료되지 않았습니다: \(readback.value as? String ?? "missing")")
            return
        }
        XCTAssertEqual(captureField("mode", in: value), "dualAspect")
        XCTAssertEqual(captureField("savedToPhotos", in: value), "true")
        XCTAssertEqual(captureField("trackReadback", in: value), "valid")
        XCTAssertEqual(captureField("videoDecode", in: value), "true")
        XCTAssertEqual(captureIntegerField("dualAspectRoleCount", in: value), 2)
        XCTAssertGreaterThanOrEqual(captureIntegerField("photoLibraryVideoCount", in: value) ?? 0, 3)
        XCTAssertEqual(captureIntegerField("photoLibraryFailureCount", in: value), 0)
        XCTAssertEqual(captureField("previewRestored", in: value), "true")
        XCTAssertEqual(captureField("errorCount", in: value), "0")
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
            (photoDuringRecording.value as? String ?? "").contains("지원하지 않습니다"),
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
                .contains { $0.contains("Shared") || $0.contains("Microphone Input") }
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
        XCTAssertTrue(app.otherElements["shotguide.camera.settingsPanel"].waitForExistence(timeout: 10))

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
            "-ShotGuideSelectAllMultiPhotoRoles", "-ShotGuideUITestMultiPhotoReliability"]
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
            guard let value = waitForMultiPhotoCaptureReadback(in: readback, previousValue: previous, timeout: 60) else {
                XCTFail("No completed capture for \(size)")
                continue
            }
            XCTAssertEqual(multiPhotoIntegerField("failures", in: value), 0)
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
                .matching(identifier: "shotguide.multi-photo.tile.\(role)")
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
        XCTAssertEqual(tileUnion.minY, preview.frame.minY + 2, accuracy: 3)
        XCTAssertGreaterThan(tileUnion.maxY, topBar.frame.maxY)
        XCTAssertGreaterThanOrEqual(tileUnion.height, app.frame.height * 0.5)
        XCTAssertEqual(tileUnion.minX, preview.frame.minX + 2, accuracy: 3)
        XCTAssertEqual(tileUnion.maxX, preview.frame.maxX - 2, accuracy: 3)
        XCTAssertEqual(tileUnion.maxY, preview.frame.maxY - 2, accuracy: 3)
        XCTAssertLessThan(capture.frame.minY, tileUnion.maxY)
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

        let diagnostics = app.buttons["button.camera.export_diagnostics"]
        if diagnostics.waitForExistence(timeout: 5) { diagnostics.tap() }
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
        let stop = try XCTUnwrap(rows.first { $0["metric"] == "record_stop_to_library" })
        XCTAssertTrue(stop["readback"]?.contains("originalSavedToPhotos=true") == true)
        if !physicalRotation {
            XCTAssertLessThanOrEqual(try XCTUnwrap(Double(stop["milliseconds"] ?? "")), 3000, "Original Photos save target for a 10-second recording")
        }
        let assets = rows.filter { $0["metric"] == "saved_asset" }
        XCTAssertFalse(assets.isEmpty)
        if waitForProcessing {
            XCTAssertGreaterThanOrEqual(assets.count, 2, "Original and corrected Photos resources must be separate")
            XCTAssertNotNil(rows.first { $0["metric"] == "record_stop_to_processed_library" })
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
            if launchOnly { app.launchArguments.append("-ShotGuideUITestPerformanceLaunchOnly") }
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
            }
            let elapsed = (ProcessInfo.processInfo.systemUptime - start) * 1000
            let attachment = XCTAttachment(string: "host_launch_or_suite_ms=\(elapsed);iteration=\(iteration);\n\(value)")
            attachment.name = "IP11OPT001-\(launchOnly ? "launch" : "camera")-\(iteration)"
            attachment.lifetime = .keepAlways
            add(attachment)
            XCTAssertTrue(value.hasPrefix("state=completed"), value)
            app.terminate()
        }
    }

    private func launchAndAssertSurface() {
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
        if !isSimulator { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)).tap() }
        allowSystemPermissionPromptsIfNeeded()
        XCTAssertTrue(app.otherElements["shotguide.camera.controls"].waitForExistence(timeout: 10))
    }

    private func keepScreenshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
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
            "pano",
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
            "pano"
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
            let button = alert.buttons[label]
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
                    let button = alert.buttons[label]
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
        picker: XCUIElement
    ) {
        let expected = target
        let targetButton = app.buttons["shotguide.camera.mode.\(target)"]
        if targetButton.waitForExistence(timeout: 2),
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
}

private extension CGRect {
    var center: CGPoint { CGPoint(x: midX, y: midY) }
}
