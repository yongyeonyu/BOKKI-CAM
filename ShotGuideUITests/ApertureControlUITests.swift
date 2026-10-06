import XCTest

/// APRDET1006: exercise the real popup and keep both iris endpoints for inspection.
final class ApertureControlUITests: XCTestCase {
    func testAPRDET1006FineApertureButtonsAndFullRangeOnPhysicalCamera() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-ShotGuideInitialMode", "video", "-ShotGuideUITestNoPreferencePersistence",
            "-ShotGuideUITestPerformance", "-ShotGuideUITestPerformanceManualStart",
            "-ShotGuideUITestProcessingQueueManualStart",
            "-camera.video.resolution", "1920x1080", "-camera.video.frameRate", "30",
            "-camera.video.horizonLockMode", "off", "-camera.rideHUD.enabled", "NO",
            "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)).tap()
        let aperture = app.buttons["shotguide.camera.aperture"]
        XCTAssertTrue(aperture.waitForExistence(timeout: 20))
        XCTAssertTrue(aperture.isHittable)
        aperture.tap()
        let toggle = app.switches["shotguide.camera.softwareApertureToggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 8))
        if toggle.value as? String == "0" { toggle.tap() }

        let prefix = "shotguide.camera.aperture.adjustment"
        let slider = app.sliders[prefix]
        XCTAssertTrue(slider.waitForExistence(timeout: 10))
        XCTAssertTrue(slider.isEnabled)
        let decrease = app.buttons[prefix + ".decrease"]
        let increase = app.buttons[prefix + ".increase"]
        for button in [decrease, increase] {
            XCTAssertGreaterThanOrEqual(button.frame.width, 43)
            XCTAssertGreaterThanOrEqual(button.frame.height, 43)
        }
        let value = app.staticTexts[prefix + ".value"]
        slider.adjust(toNormalizedSliderPosition: 0)
        XCTAssertTrue(value.waitForExistence(timeout: 5))
        let minimum = try fNumber(value.label)
        XCTAssertFalse(decrease.isEnabled)
        keep(app, name: "APRDET1006-open")
        increase.tap()
        expect(value, title: String(format: "f/%.2f", (minimum * 100).rounded() / 100 + 0.01))
        keep(app, name: "APRDET1006-fine-at-minimum")
        slider.adjust(toNormalizedSliderPosition: 1)
        let maximum = try fNumber(value.label)
        XCTAssertGreaterThan(maximum, minimum)
        XCTAssertFalse(increase.isEnabled)
        keep(app, name: "APRDET1006-closed")
        decrease.tap()
        let expected = String(format: "f/%.2f", maximum - 0.01)
        expect(value, title: expected)
        XCTAssertTrue((aperture.value as? String ?? "").hasPrefix(expected))
        keep(app, name: "APRDET1006-fine-at-maximum")
        let readback = XCTAttachment(string: "minimum=\(minimum);maximum=\(maximum);edited=\(value.label);toolbar=\(aperture.value ?? "missing")")
        readback.name = "APRDET1006-value-readback"
        readback.lifetime = .keepAlways
        add(readback)
        toggle.tap()
        XCTAssertFalse(slider.isEnabled)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.7)).tap()
        XCTAssertFalse(toggle.exists)
        XCTAssertEqual(aperture.value as? String, "Off")
    }

    private func fNumber(_ title: String) throws -> Double {
        try XCTUnwrap(Double(title.replacingOccurrences(of: "f/", with: "")), title)
    }

    private func expect(_ element: XCUIElement, title: String) {
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label == %@", title), object: element
        )], timeout: 5), .completed)
    }

    private func keep(_ app: XCUIApplication, name: String) {
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = name
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }
}
