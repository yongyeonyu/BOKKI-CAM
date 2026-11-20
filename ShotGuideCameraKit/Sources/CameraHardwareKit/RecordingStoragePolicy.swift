import Foundation

/// STORAGE1114 (QA 11/14, audit D1): the one place that decides what free storage means for a take.
///
/// Before, free space was only written to the log. A take that filled the phone ended in a write error, and a
/// take started on a full phone failed after the first frames. Now a take does not start below `startBytes`, and
/// a running take is stopped and saved while there is still room to close its file, at `stopBytes`.
///
/// A reading that could not be taken (nil, zero or negative) never blocks or stops a take.
public enum RecordingStoragePolicy {
    public enum Decision: Equatable, Sendable {
        case proceed
        /// Not enough room to start a take.
        case refuseStart
        /// A running take must be stopped now so its file can be closed and saved.
        case stopAndSave
    }

    /// Room for about a minute of the heaviest take (4K60 HEVC with a companion file) plus the save's copy.
    public static let startBytes: Int64 = 500_000_000
    /// Room to finish the file, write its fragments and hand it to Photos.
    public static let stopBytes: Int64 = 200_000_000
    /// How often a running take reads free space.
    public static let checkIntervalSeconds = 2.0

    public static let refuseStartNotice = "Not enough storage to record. Free up space and try again."
    public static let stoppedNotice = "Storage is almost full. Recording stopped and saved."

    /// REMAIN1120 A6: room for one still (a ProRAW file is about 75 MB) plus its staging copy and the Photos copy.
    public static let photoBytes: Int64 = 200_000_000
    public static let refusePhotoNotice = "Not enough storage to take a photo. Free up space and try again."
    /// How long the low-storage notice stays on screen (STORAGE1114 decision: 5 s, was 2 s).
    public static let noticeSeconds = 5.0

    /// A photo is not taken when the reading says there is not room for it. An unreadable reading never blocks.
    public static func allowsPhoto(freeBytes: Int64?) -> Bool {
        guard let freeBytes, freeBytes > 0 else { return true }
        return freeBytes >= photoBytes
    }

    public static func decision(freeBytes: Int64?, isRecording: Bool) -> Decision {
        guard let freeBytes, freeBytes > 0 else { return .proceed }
        if isRecording { return freeBytes < stopBytes ? .stopAndSave : .proceed }
        return freeBytes < startBytes ? .refuseStart : .proceed
    }

    /// Free space the system would give this app for something the user asked for, in bytes; nil when it cannot be read.
    public static func freeBytes(at directory: URL = URL(fileURLWithPath: NSHomeDirectory())) -> Int64? {
        if let values = try? directory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]),
           let capacity = values.volumeAvailableCapacityForImportantUsage, capacity > 0 {
            return capacity
        }
        let attributes = try? FileManager.default.attributesOfFileSystem(forPath: directory.path)
        return (attributes?[.systemFreeSize] as? NSNumber)?.int64Value
    }
}
