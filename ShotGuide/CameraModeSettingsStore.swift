import Foundation
import CameraCore

struct CameraModeSettingsProfile: Codable {
    var settings: ShotGuideCaptureSettings
    var sensorRotations: [String: CameraSensorRotation] = [:]
    var photoResolutions: [String: CapturePhotoResolution] = [:]
    var orientationLock: CameraOrientationLock = .automatic
    var dualPaneRotations: [String: CameraSensorRotation] = [:]
    var dualPreview: MultiCamPreviewConfiguration = .backMain
    var dualAspect: DualAspectPreviewConfiguration = .init()
    var multiCameraLayout: MultiCameraLayout = .pictureInPicture
    var multiPhotoLayout: String = "rearThree"
    var selectedPhotoRoles: [String] = []
    var lutIdentifier: String = "identity"
    var lutIntensity: Double = 1
    var regionalLUT: RegionalLUTPreference = .init()
    var customLayoutEnabled = false
    var customRectangles: [String: CGRect] = [:]
    var customOrder: [String] = []
    var multiPhotoRoleOrder: [String] = []
    var customLayoutKey: String {
        settings.mode == .multiPhoto ? "photo" : (settings.mode == .dualAspect ? "aspect" : "multi")
    }

    init(settings: ShotGuideCaptureSettings) {
        self.settings = settings
        // These are shutter/session state, not a persistent sensor preference.
        self.settings.focusPoint = nil
        self.settings.exposurePoint = nil
        self.settings.horizonLockCaptureOrientation = nil
    }
}

/// One local document. Failed/unknown documents are never silently overwritten.
@MainActor
final class CameraModeSettingsStore {
    struct Document: Codable {
        var version = 1
        var lastMode: String?
        var modes: [String: CameraModeSettingsProfile] = [:]
    }
    static let shared = CameraModeSettingsStore(url: FileManager.default.urls(
        for: .applicationSupportDirectory, in: .userDomainMask
    )[0].appendingPathComponent("ShotGuide/Settings/mode-settings.json"))
    let url: URL
    private(set) var document = Document()
    private(set) var loadError: Error?
    private var writable = true
    private var lastWrittenData: Data?
    enum StoreError: Error { case unsupportedVersion }

    private static let backgroundCompositionPreferenceKey = "camera.processing.backgroundCompositionEnabled"

    static var backgroundCompositionEnabled: Bool {
        get {
            UserDefaults.standard.object(forKey: backgroundCompositionPreferenceKey) as? Bool ?? true
        }
        set {
            UserDefaults.standard.set(newValue, forKey: backgroundCompositionPreferenceKey)
        }
    }

    init(url: URL) {
        self.url = url
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        do {
            let data = try Data(contentsOf: url)
            // Merge missing fields with current defaults so added settings do not
            // invalidate all older profiles. Explicit stored values still win.
            guard var root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  var modes = root["modes"] as? [String: Any] else {
                throw CocoaError(.coderReadCorrupt)
            }
            guard root["version"] as? Int == 1 else { throw StoreError.unsupportedVersion }
            let encoder = JSONEncoder()
            let defaults = try JSONSerialization.jsonObject(with: encoder.encode(
                CameraModeSettingsProfile(settings: .default))) as! [String: Any]
            // REVIEW1111: a value this build cannot read (an enum case removed by an update, or written by a newer
            // build) drops that mode's profile only. Failing the whole document reset every mode's settings.
            var unreadable: [String] = []
            let decoder = JSONDecoder()
            for (key, value) in modes {
                guard let profile = value as? [String: Any],
                      profile["settings"] is [String: Any] else {
                    throw CocoaError(.coderReadCorrupt)
                }
                let merged = Self.mergingDefaults(defaults, with: profile)
                if let encoded = try? JSONSerialization.data(withJSONObject: merged),
                   let decoded = try? decoder.decode(CameraModeSettingsProfile.self, from: encoded),
                   decoded.settings.mode.rawValue == key {
                    modes[key] = merged
                } else {
                    modes[key] = nil
                    unreadable.append(key)
                }
            }
            if !unreadable.isEmpty {
                // The file as it was stays beside the document before a save rewrites it without those modes.
                try? FileManager.default.copyItem(at: url, to: url.deletingLastPathComponent().appendingPathComponent(
                    "mode-settings.corrupt-" + UUID().uuidString + ".json"))
                if let last = root["lastMode"] as? String, unreadable.contains(last) { root["lastMode"] = nil }
                CameraDiagnostics.shared.record("mode_settings_profiles_dropped", fields: [
                    "modes": unreadable.sorted().joined(separator: ","), "kept": String(modes.count)])
            }
            root["modes"] = modes
            document = try JSONDecoder().decode(Document.self, from: JSONSerialization.data(withJSONObject: root))
            guard document.modes.allSatisfy({ $0.key == $0.value.settings.mode.rawValue }) else {
                throw CocoaError(.coderReadCorrupt)
            }
        } catch {
            loadError = error
            writable = false
            document = Document()
            if !(error is StoreError) {
                let preserved = url.deletingLastPathComponent().appendingPathComponent(
                    "mode-settings.corrupt-" + UUID().uuidString + ".json")
                do {
                    try FileManager.default.copyItem(at: url, to: preserved)
                    writable = true
                } catch { /* Keep the source untouched if preservation failed. */ }
            }
        }
    }

    /// Recursively adds fields introduced by newer app versions while keeping
    /// every explicitly stored value, including nulls and empty collections.
    private static func mergingDefaults(_ defaults: Any, with stored: Any) -> Any {
        guard let defaultObject = defaults as? [String: Any],
              let storedObject = stored as? [String: Any] else {
            return stored
        }

        var result = defaultObject
        for (key, storedValue) in storedObject {
            if let defaultValue = defaultObject[key] {
                result[key] = mergingDefaults(defaultValue, with: storedValue)
            } else {
                result[key] = storedValue
            }
        }
        return result
    }

    func profile(for mode: CameraMode) -> CameraModeSettingsProfile? {
        document.modes[mode.rawValue]
    }
    var lastProfile: CameraModeSettingsProfile? {
        document.lastMode.flatMap { document.modes[$0] }
    }
    func save(_ profile: CameraModeSettingsProfile) throws {
        guard writable else { throw loadError ?? CocoaError(.fileWriteUnknown) }
        var next = document
        next.lastMode = profile.settings.mode.rawValue
        next.modes[profile.settings.mode.rawValue] = profile
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(next)
        guard data != lastWrittenData else { return }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
        document = next
        lastWrittenData = data
    }
}
