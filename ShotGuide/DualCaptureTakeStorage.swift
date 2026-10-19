import Foundation

// RFTOP1019A: one place creates the per-take directory under
// Application Support/ShotGuide/DualCaptures (was copied in MultiCamCaptureService
// and DualAspectLensCaptureService).
enum DualCaptureTakeStorage {
    static func makeTakeDirectory() throws -> URL {
        let root = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        ).appendingPathComponent("ShotGuide/DualCaptures", isDirectory: true)
        let directory = root.appendingPathComponent("Take-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }
}
