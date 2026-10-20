import AVFoundation
import Foundation

// UIFMT1020C: the real (single-lens) camera sensors of this device and the video formats each one
// offers. Surveyed once after install and again only when the device model or iOS build changes, so
// the resolution / frame-rate lists the user sees come from one stored catalog instead of whatever the
// currently selected lens, aspect ratio or stabilization setting happens to expose.

struct SensorRecord: Codable, Hashable, Sendable {
    let id: String
    let name: String
    let position: String
}

struct SensorFormatRecord: Codable, Hashable, Sendable {
    let id: String
    let sensorID: String
    let position: String
    let width: Int
    let height: Int
    let minimumFrameRate: Double
    let maximumFrameRate: Double
    let pixelFormatType: UInt32
    let supportsHDR: Bool
    let supportsMultiCam: Bool
    let colorSpaces: [Int]
    let stabilizationModes: [Int]
}

struct SensorCapabilityCatalog: Codable, Sendable {
    static let schemaVersion = 1

    let schema: Int
    let deviceModel: String
    let osVersion: String
    let createdAt: Date
    let sensors: [SensorRecord]
    let formats: [SensorFormatRecord]

    /// Builds the catalog from a freshly discovered capability: single-lens sensors only, never the
    /// combined multi-lens cameras (Dual / Triple), which expose a reduced subset of their lenses' formats.
    static func survey(
        capability: CaptureCapability, deviceModel: String, osVersion: String, now: Date = Date()
    ) -> SensorCapabilityCatalog? {
        let physical = capability.lenses.filter { !$0.isVirtualDevice }
        guard !physical.isEmpty else { return nil }
        let ids = Set(physical.map(\.id))
        let formats = capability.formats.filter { ids.contains($0.deviceID) }
        guard !formats.isEmpty else { return nil }
        return SensorCapabilityCatalog(
            schema: schemaVersion, deviceModel: deviceModel, osVersion: osVersion, createdAt: now,
            sensors: physical.map { SensorRecord(id: $0.id, name: $0.localizedName, position: $0.position.rawValue) },
            formats: formats.map {
                SensorFormatRecord(
                    id: $0.id, sensorID: $0.deviceID, position: $0.position.rawValue,
                    width: $0.width, height: $0.height,
                    minimumFrameRate: $0.minimumFrameRate, maximumFrameRate: $0.maximumFrameRate,
                    pixelFormatType: $0.pixelFormatType, supportsHDR: $0.supportsHDR,
                    supportsMultiCam: $0.supportsMultiCam,
                    colorSpaces: $0.supportedColorSpaceRawValues, stabilizationModes: $0.supportedStabilizationModes)
            })
    }

    func isCurrent(deviceModel: String, osVersion: String) -> Bool {
        schema == Self.schemaVersion && self.deviceModel == deviceModel && self.osVersion == osVersion
    }

    /// The stored formats of the given single-lens sensors, as the capability model uses them.
    func formats(sensorIDs: Set<String>) -> [CameraFormat] {
        formats.filter { sensorIDs.contains($0.sensorID) }.compactMap { record in
            guard let position = CameraLensPosition(rawValue: record.position) else { return nil }
            return CameraFormat(
                id: record.id, deviceID: record.sensorID, position: position,
                width: record.width, height: record.height,
                minimumFrameRate: record.minimumFrameRate, maximumFrameRate: record.maximumFrameRate,
                pixelFormatType: record.pixelFormatType, supportsHDR: record.supportsHDR,
                supportsMultiCam: record.supportsMultiCam, supportsCinematicVideo: false,
                supportsSpatialVideo: false, supportedColorSpaceRawValues: record.colorSpaces,
                supportedStabilizationModes: record.stabilizationModes)
        }
    }
}

final class SensorCatalogStore: @unchecked Sendable {
    static let shared = SensorCatalogStore()

    private let lock = NSLock()
    private let fileURL: URL
    private let deviceModel: String
    private let osVersion: String
    private var catalog: SensorCapabilityCatalog? {
        didSet { formatCache.removeAll() }
    }
    private var formatCache: [Set<String>: [CameraFormat]] = [:]
    private var didLoad = false
    private let writeQueue = DispatchQueue(label: "com.taption.shotguide.sensor-catalog", qos: .utility)

    init(
        directory: URL? = nil,
        deviceModel: String = SensorCatalogStore.currentDeviceModel(),
        osVersion: String = ProcessInfo.processInfo.operatingSystemVersionString
    ) {
        let base = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first?.appendingPathComponent("ShotGuide", isDirectory: true)
            ?? FileManager.default.temporaryDirectory
        self.fileURL = base.appendingPathComponent("sensor-catalog.json", isDirectory: false)
        self.deviceModel = deviceModel
        self.osVersion = osVersion
    }

    static func currentDeviceModel() -> String {
        var info = utsname()
        uname(&info)
        return withUnsafePointer(to: &info.machine) {
            $0.withMemoryRebound(to: CChar.self, capacity: Int(_SYS_NAMELEN)) { String(cString: $0) }
        }
    }

    /// The stored catalog for this device model and iOS build, or nil before the first survey.
    var current: SensorCapabilityCatalog? {
        lock.lock(); defer { lock.unlock() }
        loadLocked()
        return catalog
    }

    /// Stored formats of the given sensors; empty when no catalog exists or it lacks those sensors.
    func formats(sensorIDs: Set<String>) -> [CameraFormat] {
        guard !sensorIDs.isEmpty else { return [] }
        lock.lock(); defer { lock.unlock() }
        loadLocked()
        guard let catalog else { return [] }
        // The menu asks on every render; convert the stored records once per sensor set.
        if let cached = formatCache[sensorIDs] { return cached }
        let converted = catalog.formats(sensorIDs: sensorIDs)
        formatCache[sensorIDs] = converted
        return converted
    }

    /// Surveys the device the first time real hardware is discovered (or after a device-model / iOS
    /// change) and stores the result. Cheap once a current catalog exists.
    func surveyIfNeeded(_ capability: CaptureCapability) {
        // UI-test fixtures use demo lenses; they must never become the device's stored catalog.
        guard !capability.lenses.contains(where: { $0.id.hasPrefix("demo") }) else { return }
        lock.lock(); defer { lock.unlock() }
        loadLocked()
        let liveSensorIDs = Set(capability.lenses.filter { !$0.isVirtualDevice }.map(\.id))
        if let catalog, catalog.isCurrent(deviceModel: deviceModel, osVersion: osVersion),
           liveSensorIDs.isSubset(of: Set(catalog.sensors.map(\.id))) {
            // Also refresh when a live sensor offers more formats than were stored (an incomplete first survey).
            var stored: [String: Int] = [:], live: [String: Int] = [:]
            for format in catalog.formats { stored[format.sensorID, default: 0] += 1 }
            for format in capability.formats where liveSensorIDs.contains(format.deviceID) {
                live[format.deviceID, default: 0] += 1
            }
            if !live.contains(where: { $0.value > (stored[$0.key] ?? 0) }) { return }
        }
        guard let fresh = SensorCapabilityCatalog.survey(
            capability: capability, deviceModel: deviceModel, osVersion: osVersion) else { return }
        catalog = fresh
        let url = fileURL
        writeQueue.async {
            do {
                try FileManager.default.createDirectory(
                    at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                let data = try JSONEncoder().encode(fresh)
                try data.write(to: url, options: .atomic)
                // Re-creatable from the hardware, so it does not belong in a backup.
                var values = URLResourceValues()
                values.isExcludedFromBackup = true
                var mutableURL = url
                try? mutableURL.setResourceValues(values)
                CameraDiagnostics.shared.record("sensor_catalog_saved", fields: [
                    "device_model": fresh.deviceModel, "sensors": String(fresh.sensors.count),
                    "formats": String(fresh.formats.count)
                ])
            } catch {
                CameraDiagnostics.shared.record(error: error, event: "sensor_catalog_save_failed")
            }
        }
    }

    private func loadLocked() {
        guard !didLoad else { return }
        didLoad = true
        guard let data = try? Data(contentsOf: fileURL),
              let stored = try? JSONDecoder().decode(SensorCapabilityCatalog.self, from: data),
              stored.isCurrent(deviceModel: deviceModel, osVersion: osVersion) else { return }
        catalog = stored
    }
}
