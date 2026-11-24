import CameraContracts
import CameraOverlayKit
import CameraUI
import SwiftUI
import UIKit

// MENUSWEEP1121 (user: check that every menu is connected, and run the whole check on an iPhone 11):
// `-ShotGuideUITestPerformance -ShotGuideUITestMenuSweep` walks every mode and layout, finds each control
// through the accessibility tree, judges whether a layer above it takes its touch (`UISweepOcclusion`),
// activates it and records whether anything on screen changed. Development builds only; nothing here is
// reachable from the app's own UI. Results: `Documents/MENUSWEEP1121/<run>/sweep.json` and screenshots.
// What it cannot see: real finger gestures (drags, pinches), the inside of system menus, and layers that
// do not report themselves to `UISweepRegistry`.

#if DEBUG || SHOTGUIDE_RECORDING_ACCEPTANCE

extension Notification.Name {
    /// Closes every panel, sheet and in-view menu the sweep may have opened.
    static let uiSweepCloseAll = Notification.Name("shotguide.uisweep.closeAll")
}

@MainActor
enum UISweepRegistry {
    /// Touch-taking layers of the camera surface, written by the surface while it lays out.
    static var layers: [String: UISweepLayer] = [:]
    static var isRunning = false

    static func set(_ id: String, zIndex: Double, rects: [CGRect]) {
        let layer = UISweepLayer(id: id, zIndex: zIndex, hitRects: rects)
        if layers[id] != layer { layers[id] = layer }
    }
}

struct UISweepElement {
    let id: String
    let label: String
    let value: String
    let frame: CGRect
    let object: NSObject
}

@MainActor
enum UISweepAccessibility {
    static var keyWindow: UIWindow? {
        UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.windows.first(where: \.isKeyWindow) }
            .first
    }

    /// SwiftUI builds its accessibility tree only while an assistive client is attached; this is the
    /// switch UI automation flips. Private, which is why the sweep is compiled into development builds only.
    static func enable() {
        guard let handle = dlopen("/usr/lib/libAccessibility.dylib", RTLD_NOW) else { return }
        typealias Setter = @convention(c) (Int32) -> Void
        for name in ["_AXSSetAutomationEnabled", "_AXSApplicationAccessibilitySetEnabled"] {
            if let symbol = dlsym(handle, name) { unsafeBitCast(symbol, to: Setter.self)(1) }
        }
    }

    private static func string(_ object: NSObject, _ selector: String) -> String {
        let sel = Selector((selector))
        guard object.responds(to: sel), let value = object.perform(sel)?.takeUnretainedValue() else { return "" }
        if let text = value as? String { return text }
        if let text = value as? NSAttributedString { return text.string }
        return ""
    }

    /// Every accessibility node with an identifier or a label, front window only.
    static func elements() -> [UISweepElement] {
        guard let window = keyWindow else { return [] }
        var found: [UISweepElement] = []
        var visited = Set<ObjectIdentifier>()
        func walk(_ object: NSObject, depth: Int) {
            guard depth < 80, found.count < 4000, visited.insert(ObjectIdentifier(object)).inserted else { return }
            let id = string(object, "accessibilityIdentifier")
            let label = string(object, "accessibilityLabel")
            if !id.isEmpty || !label.isEmpty {
                found.append(UISweepElement(id: id, label: label, value: string(object, "accessibilityValue"),
                                            frame: object.accessibilityFrame, object: object))
            }
            if let children = object.accessibilityElements {
                for case let child as NSObject in children { walk(child, depth: depth + 1) }
            } else if let view = object as? UIView {
                for child in view.subviews { walk(child, depth: depth + 1) }
            }
        }
        walk(window, depth: 0)
        return found
    }

    /// What is on screen. `ignoring` holds the keys that change by themselves (meters, clocks).
    static func signature(_ elements: [UISweepElement], ignoring unstable: Set<String> = []) -> Set<String> {
        Set(elements.map { "\($0.id)|\($0.label)|\($0.value)" }).subtracting(unstable)
    }

    /// A node a finger can act on: a button, a link, a switch or a slider.
    static func isPressable(_ element: UISweepElement) -> Bool {
        let traits = element.object.accessibilityTraits
        return traits.contains(.button) || traits.contains(.link) || traits.contains(.adjustable)
            || traits.contains(.keyboardKey)
    }

    static func screenshot() -> Data? {
        guard let window = keyWindow else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: false)
        }
        return image.jpegData(compressionQuality: 0.6)
    }

    /// A system menu or sheet a control presented; the sweep cannot use it and must not leave it up.
    static func dismissPresented() -> Bool {
        guard let presented = keyWindow?.rootViewController?.presentedViewController else { return false }
        presented.dismiss(animated: false)
        return true
    }
}

extension CameraCaptureController {
    private struct SweepScenario {
        let name: String
        let mode: CameraMode
        let layout: MultiCameraLayout?
        var creatorPresentation: String? = nil
        var creatorScript: String? = nil
    }

    /// Controls the sweep does not press: they capture, leave the app, spend money or delete.
    private static func sweepSkipsActivation(_ id: String) -> String? {
        let rules: [(String, String)] = [
            ("shotguide.capture", "captures"), ("shotguide.camera.mode.", "mode rail (each mode is a scenario)"),
            ("about", "leaves the app"), ("calibration", "starts calibration"), ("purchase", "purchase"),
            ("paywall", "purchase"), ("delete", "deletes"), ("cleanup", "deletes"), ("storage", "storage action"),
            ("performance", "probe readback"), ("sessionChurn", "probe readback"), ("readback", "probe readback"),
            ("shotguide.camera.single.preview", "preview surface"), ("shotguide.creator.editor.surface", "surface"),
            ("shotguide.creator.prompt.surface", "surface"), ("shotguide.camera.controls", "container"),
            ("shotguide.camera.topActions", "container"), ("shotguide.camera.modePicker", "container"),
            ("shotguide.camera.lensStrip", "container"), ("shotguide.camera.settingsPanel", "container")
        ]
        return rules.first { id.contains($0.0) }?.1
    }

    /// Controller state a press may change without changing any label on screen.
    private func sweepControllerState() -> String {
        "\(settings)|\(multiCameraLayout)|\(dualPreviewConfiguration)|\(isRecording)|\(isBusy)"
    }

    func runMenuSweep() async {
        UISweepRegistry.isRunning = true
        UISweepAccessibility.enable()
        // A probe that was killed leaves the launch recovery offer on screen. Pressing it restarts the
        // camera, which cancels this sweep (iPhone 18 Pro Max, 11/22: 17 scenarios ended in one second).
        clearPendingLaunchRecovery()
        let runID = Self.uitestRunToken ?? UUID().uuidString
        let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MENUSWEEP1121/\(runID)", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let defaults = UserDefaults.standard
        // The sweep presses everything, so it changes settings. The user's preferences and per-mode settings
        // are put back when it ends, and the app then quits so nothing swept is written again.
        let domain = Bundle.main.bundleIdentifier ?? ""
        let savedDefaults = defaults.persistentDomain(forName: domain)
        let modeSettingsURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ShotGuide/Settings/mode-settings.json")
        let savedModeSettings = try? Data(contentsOf: modeSettingsURL)
        let savedScript = defaults.string(forKey: "shotguide.creator.script")
        let savedPresentation = defaults.string(forKey: "shotguide.creator.prompt.presentation")
        let savedMode = settings.mode
        var rows: [[String: Any]] = []
        var scenarioRows: [[String: Any]] = []
        var shots = 0

        func sleep(_ milliseconds: Int) async { try? await Task.sleep(for: .milliseconds(milliseconds)) }
        func ready() -> Bool { accessState == .ready && !isBusy && !isModeTransitioning && hasActiveCaptureSession }
        func settle() async -> Bool {
            for _ in 0..<60 where !ready() { await sleep(250) }
            await sleep(1200)
            return ready()
        }
        func closeAll() async {
            NotificationCenter.default.post(name: .uiSweepCloseAll, object: nil)
            if UISweepAccessibility.dismissPresented() { await sleep(300) }
            await sleep(450)
        }
        func save(_ name: String) {
            guard shots < 400, let data = UISweepAccessibility.screenshot() else { return }
            shots += 1
            let safe = name.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: " ", with: "_")
            try? data.write(to: folder.appendingPathComponent("\(safe).jpg"))
        }
        func write(status: String) {
            let blocked = rows.filter { ($0["blocked_by"] as? [String])?.isEmpty == false }.count
            let dead = rows.filter { $0["result"] as? String == "no_change" }.count
            let payload: [String: Any] = [
                "status": status, "run": runID, "device_model": UIDevice.current.model,
                "scenarios": scenarioRows, "rows": rows,
                "summary": ["controls": rows.count, "blocked": blocked, "no_change": dead, "screenshots": shots]
            ]
            if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]) {
                try? data.write(to: folder.appendingPathComponent("sweep.json"), options: .atomic)
            }
            performanceReadbackValue = "state=\(status);run=\(runID);controls=\(rows.count);blocked=\(blocked);no_change=\(dead)\(runTokenField)"
        }

        var scenarios: [SweepScenario] = [
            SweepScenario(name: "photo", mode: .photo, layout: nil),
            SweepScenario(name: "portrait", mode: .portrait, layout: nil),
            SweepScenario(name: "video", mode: .video, layout: nil),
            SweepScenario(name: "multiPhoto", mode: .multiPhoto, layout: nil),
            SweepScenario(name: "multiCamera-pip", mode: .dualCapture, layout: .pictureInPicture),
            SweepScenario(name: "multiCamera-speaker", mode: .dualCapture, layout: .speaker),
            SweepScenario(name: "multiCamera-split", mode: .dualCapture, layout: .equalSplit),
            SweepScenario(name: "dualAspect-portraitOnTop", mode: .dualAspect, layout: .portraitOnTop),
            SweepScenario(name: "dualAspect-landscapeOnTop", mode: .dualAspect, layout: .landscapeOnTop)
        ]
        for layout in [MultiCameraLayout.pictureInPicture, .singleSensor] {
            for presentation in ["overlay", "independent"] {
                for script in ["", "First sentence. Second sentence. Third sentence."] {
                    scenarios.append(SweepScenario(
                        name: "creator-\(layout == .singleSensor ? "single" : "pip")-\(presentation)-\(script.isEmpty ? "empty" : "script")",
                        mode: .creator, layout: layout, creatorPresentation: presentation, creatorScript: script))
                }
            }
        }
        if let wanted = LaunchArguments.value(after: .uiTestMenuSweepScenarios) {
            let names = Set(wanted.split(separator: ",").map(String.init))
            scenarios = scenarios.filter { scenario in names.contains { scenario.name.hasPrefix($0) } }
        }

        func apply(_ scenario: SweepScenario) async -> Bool {
            // RELREVIEW1124 (A6): the photo scenario's last press is "Flip camera", which left every later single-camera
            // scenario on the front camera (Portrait there is TrueDepth, 1x only, so its 4x and 8x presses did nothing).
            // Each scenario starts on the back camera, as a single-scenario run does.
            if settings.position == .front, settings.mode != .dualAspect, !settings.usesMultiCamSession {
                flipCamera()
                _ = await settle()
            }
            if let presentation = scenario.creatorPresentation {
                defaults.set(presentation, forKey: "shotguide.creator.prompt.presentation")
            }
            if let script = scenario.creatorScript { defaults.set(script, forKey: "shotguide.creator.script") }
            if scenario.mode == .portrait {
                if settings.mode != .photo { setMode(.photo); _ = await settle() }
                setMode(.portrait)
            } else if scenario.mode == .creator {
                if settings.mode != .creator { setMode(.creator); _ = await settle() }
                if let layout = scenario.layout { setMultiCameraLayout(layout) }
            } else if let layout = scenario.layout {
                if settings.mode != .dualCapture && settings.mode != .dualAspect { setMode(.dualCapture); _ = await settle() }
                setMultiCameraLayout(layout)
            } else {
                setMode(scenario.mode)
            }
            let isReady = await settle()
            return isReady && settings.mode == scenario.mode
        }

        write(status: "running")
        CameraDiagnostics.shared.record("menu_sweep_started", fields: ["run": runID, "scenarios": String(scenarios.count)])
        for scenario in scenarios {
            await closeAll()
            let applied = await apply(scenario)
            var scenarioRow: [String: Any] = ["name": scenario.name, "applied": applied, "mode": settings.mode.rawValue]
            guard applied else {
                scenarioRow["skipped"] = "mode_unavailable_or_not_ready"
                scenarioRows.append(scenarioRow)
                continue
            }
            save("\(scenario.name)--base")
            let base = UISweepAccessibility.elements()
            // Three looks a second apart: whatever differs between them changes by itself.
            var unstable = Set<String>()
            var previous = UISweepAccessibility.signature(base)
            for _ in 0..<3 {
                await sleep(700)
                let next = UISweepAccessibility.signature(UISweepAccessibility.elements())
                unstable.formUnion(previous.symmetricDifference(next))
                previous = next
            }
            scenarioRow["elements"] = base.count
            scenarioRow["idle_noise"] = unstable.count
            scenarioRow["layers"] = UISweepRegistry.layers.values.sorted { $0.zIndex < $1.zIndex }
                .map { "\($0.id)@\($0.zIndex):\($0.hitRects.map { NSCoder.string(for: $0) }.joined(separator: " "))" }
            scenarioRows.append(scenarioRow)

            var seen = Set<String>()
            let controls = base.filter {
                $0.id.hasPrefix("shotguide.") && UISweepAccessibility.isPressable($0) && seen.insert($0.id).inserted
            }
            scenarioRow["identified_not_pressable"] = base.filter {
                $0.id.hasPrefix("shotguide.") && !UISweepAccessibility.isPressable($0)
            }.count
            scenarioRows[scenarioRows.count - 1] = scenarioRow
            for control in controls {
                var row: [String: Any] = [
                    "scenario": scenario.name, "id": control.id, "label": control.label,
                    "frame": NSCoder.string(for: control.frame)
                ]
                let layerID = UISweepOcclusion.layerID(forControl: control.id)
                let target = UISweepTarget(id: control.id, frame: control.frame, layerID: layerID)
                let blockers = UISweepOcclusion.blockers(for: target, layers: Array(UISweepRegistry.layers.values))
                row["layer"] = layerID
                row["blocked_by"] = blockers
                let screen = UISweepAccessibility.keyWindow?.bounds ?? .zero
                row["on_screen"] = screen.intersects(control.frame) && control.frame.width > 0
                if let reason = Self.sweepSkipsActivation(control.id) {
                    row["result"] = "not_pressed"
                    row["reason"] = reason
                    rows.append(row)
                    continue
                }
                let traits = control.object.accessibilityTraits
                if traits.contains(.notEnabled) {
                    row["result"] = "disabled"
                    row["hint"] = control.object.accessibilityHint ?? ""
                    rows.append(row)
                    continue
                }
                // Fresh node: the tree is rebuilt as the screen changes.
                let live = UISweepAccessibility.elements().first { $0.id == control.id } ?? control
                let before = UISweepAccessibility.signature(UISweepAccessibility.elements(), ignoring: unstable)
                let modeBefore = settings.mode
                let stateBefore = sweepControllerState()
                let activated = live.object.accessibilityActivate()
                await sleep(900)
                let afterElements = UISweepAccessibility.elements()
                let after = UISweepAccessibility.signature(afterElements, ignoring: unstable)
                let stateChanged = sweepControllerState() != stateBefore
                let appeared = after.subtracting(before)
                let presented = UISweepAccessibility.keyWindow?.rootViewController?.presentedViewController != nil
                row["activated"] = activated
                row["appeared"] = Array(appeared.sorted().prefix(10))
                row["system_presentation"] = presented
                let changed = !appeared.isEmpty || !before.subtracting(after).isEmpty || presented
                    || settings.mode != modeBefore || stateChanged
                row["state_changed"] = stateChanged
                row["result"] = changed ? "changed" : "no_change"
                if !changed || !blockers.isEmpty { save("\(scenario.name)--\(control.id)--\(changed ? "blocked" : "no_change")") }
                rows.append(row)
                await closeAll()
                if settings.mode != scenario.mode || !ready() {
                    _ = await apply(scenario)
                } else if let script = scenario.creatorScript, defaults.string(forKey: "shotguide.creator.script") != script {
                    defaults.set(script, forKey: "shotguide.creator.script")
                    await sleep(400)
                }
            }
            write(status: "running")
            CameraDiagnostics.shared.record("menu_sweep_step", fields: ["scenario": scenario.name, "controls": String(controls.count)])
        }
        await closeAll()
        defaults.set(savedScript, forKey: "shotguide.creator.script")
        defaults.set(savedPresentation, forKey: "shotguide.creator.prompt.presentation")
        setMode(savedMode)
        write(status: "completed")
        CameraDiagnostics.shared.record("menu_sweep_finished", fields: ["run": runID, "controls": String(rows.count)])
        UISweepRegistry.isRunning = false
        await sleep(1500)
        CameraDiagnostics.shared.flush()
        if let savedDefaults { defaults.setPersistentDomain(savedDefaults, forName: domain) }
        if let savedModeSettings { try? savedModeSettings.write(to: modeSettingsURL, options: .atomic) }
        defaults.synchronize()
        exit(0)
    }
}

extension GuideEditorView {
    /// Tells the sweep where the surface's touch-taking layers are (screen points).
    func recordSweepLayers(surface: CGRect, freePiP: MultiCamFreePiPLayout?, creatorCameraFrame: CGRect,
                           previewFallback: CGRect, promptRect: CGRect, isMultiPhotoSurface: Bool,
                           controlsZ: Double, isPromptEditing: Bool) {
        func screen(_ rect: CGRect) -> CGRect { rect.offsetBy(dx: surface.minX, dy: surface.minY) }
        let isCreator = camera.settings.mode == .creator
        let previewRects: [CGRect]
        let previewZ: Double
        if let freePiP {
            previewRects = creatorFreePiPHitRects(freePiP)
            previewZ = creatorPromptPresentation != .overlay ? 6.5 : 0
        } else {
            previewRects = [screen(isCreator ? creatorCameraFrame : previewFallback)]
            previewZ = isMultiPhotoSurface ? (controlsExpanded ? 1 : 3) : 0
        }
        UISweepRegistry.set("preview", zIndex: previewZ, rects: previewRects)
        UISweepRegistry.set("controls", zIndex: controlsZ, rects: [])
        let previewOnTop = freePiP != nil && creatorPromptPresentation != .overlay
        UISweepRegistry.set("sensorMenu", zIndex: previewOnTop ? 6.6 : 3, rects: [])
        UISweepRegistry.set("subWidget", zIndex: previewOnTop ? 6.7 : 5, rects: [])
        UISweepRegistry.set("creatorPrompt", zIndex: isPromptEditing ? 7.5 : 6, rects: isCreator ? [screen(promptRect)] : [])
        let wholeScreen = UISweepAccessibility.keyWindow?.bounds ?? surface
        UISweepRegistry.set("promptFrameEditor", zIndex: 8,
                            rects: creatorPromptFrameEditing && isCreator && creatorPromptPresentation == .overlay ? [wholeScreen] : [])
    }

    func handleSweepCloseAll() {
        closeSettingsPanels()
        controlsExpanded = false
        gridMenu.presented = false
        showingRecentCapture = false
        showingResourceStatus = false
        showingCalibration = false
        creatorPromptEditing = false
        creatorEditorFocused = false
        creatorPromptFrameEditing = false
        creatorPromptImporting = false
        presentedSensorMenuID = nil
        showingMultiPhotoCustomMenu = false
        isRideHUDEditing = false
        isWaveformEditing = false
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }
}

extension View {
    /// Runs `action` when the sweep closes everything.
    func onSweepCloseAll(_ action: @escaping () -> Void) -> some View {
        onReceive(NotificationCenter.default.publisher(for: .uiSweepCloseAll)) { _ in action() }
    }
}

#else

extension GuideEditorView {
    @inline(__always)
    func recordSweepLayers(surface: CGRect, freePiP: MultiCamFreePiPLayout?, creatorCameraFrame: CGRect,
                           previewFallback: CGRect, promptRect: CGRect, isMultiPhotoSurface: Bool,
                           controlsZ: Double, isPromptEditing: Bool) {}

    /// The Release build has no sweep; the view still names this in `onSweepCloseAll`.
    @inline(__always)
    func handleSweepCloseAll() {}
}

extension View {
    @inline(__always)
    func onSweepCloseAll(_ action: @escaping () -> Void) -> some View { self }
}

#endif
