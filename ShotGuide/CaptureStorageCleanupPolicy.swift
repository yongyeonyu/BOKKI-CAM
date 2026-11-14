@preconcurrency import AVFoundation
import CameraContracts
import CameraCore
import CameraMediaProcessing
import CameraQualityCore
import DeviceHealthKit
import Darwin
import Metal
import CoreGraphics
import Foundation
import LUTKit
import Photos
import UIKit

// REFSPLIT1112: which leftover capture folders may be removed, moved out of DeferredCaptureProcessing.swift unchanged.

/// STORCLR1104: what Free Up Storage may remove.
struct CaptureStorageCleanupSummary: Sendable, Equatable {
    var removableBytes: Int64 = 0
    var unsavedBytes: Int64 = 0
    var unsavedCount = 0
}

enum CaptureStorageCleanupKind: Sendable, Equatable {
    /// Finished, or failed after its originals reached Photos.
    case removable
    /// A failed take whose originals never reached Photos: this is the only copy.
    case unsaved
    case keep
}

struct CaptureStorageCleanupEntry: Sendable {
    let url: URL
    let kind: CaptureStorageCleanupKind
    let jobID: UUID?
    let bytes: Int64
}

enum CaptureStorageCleanupPolicy {
    /// A take without a journal may still be between Stop and its queue entry, or back a recent thumbnail.
    static let minimumAgeSeconds: TimeInterval = 3_600

    /// AUDIT1113 A2: `takeMarked` — the folder carries a take marker from an earlier launch (Stop had begun, or a
    /// failed Stop preserved it): someone's take, kept until the user deletes it as unsaved.
    /// `holdsCompleteMovie` — it holds a complete movie the launch adoption could not queue yet: kept.
    /// Only a journal-less folder with neither may go by the age rule.
    static func classify(hasJournal: Bool, journalReadable: Bool, isBusy: Bool, finished: Bool, failed: Bool,
                         originalsInPhotos: Bool, hasPendingManifest: Bool, ageSeconds: TimeInterval,
                         awaitsApproval: Bool = false, takeMarked: Bool = false,
                         holdsCompleteMovie: Bool = false) -> CaptureStorageCleanupKind {
        // FINISH1105: the user has not answered yet; its working copy is what Finish would render from.
        if isBusy || awaitsApproval { return .keep }
        if hasPendingManifest { return .unsaved }
        guard hasJournal else {
            if holdsCompleteMovie { return .keep }
            if takeMarked { return .unsaved }
            return ageSeconds >= minimumAgeSeconds ? .removable : .keep
        }
        guard journalReadable else { return .unsaved }
        if finished { return .removable }
        guard failed else { return .keep }
        return originalsInPhotos ? .removable : .unsaved
    }

    /// AUDIT1113 A2: a loose item (a child of tmp or of a loose root such as LUTVideos). Still an input of an
    /// unfinished journal, or a complete movie not yet adopted: kept. Preserved after a failed Stop: unsaved.
    /// Anything else — render scratch, copies made for one save, other frameworks' files — goes by the age rule.
    static func classifyLoose(namedByLiveJournal: Bool, preservedAfterFailure: Bool, holdsCompleteMovie: Bool,
                              ageSeconds: TimeInterval) -> CaptureStorageCleanupKind {
        if namedByLiveJournal || holdsCompleteMovie { return .keep }
        if preservedAfterFailure { return .unsaved }
        return ageSeconds >= minimumAgeSeconds ? .removable : .keep
    }
}

extension CaptureStorageCleanupPolicy {
    /// STORCLR1106 (user): measurement runs write reports into Documents, which the Files app shows. A launch the user
    /// opened removes them; a measurement launch has already had its report copied off. `AirPods Audio` is a feature's output.
    static func removeTestReports() {
        guard let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first,
              let entries = try? FileManager.default.contentsOfDirectory(at: documents, includingPropertiesForKeys: nil) else { return }
        var removed = 0
        for url in entries where isTestReport(url.lastPathComponent) {
            if (try? FileManager.default.removeItem(at: url)) != nil { removed += 1 }
        }
        if removed > 0 { CameraDiagnostics.shared.record("test_reports_removed", fields: ["count": String(removed)]) }
    }

    /// Report folders are named by request ID (capitals and digits, e.g. PERF1011A1); the rest are known debug dumps.
    static func isTestReport(_ name: String) -> Bool {
        let known: Set<String> = ["PortraitDebug", "CARRYTEST.txt", "HITTEST.txt", "MPRECT.txt", "ZEBDBG.txt", "PNGTEST.txt",
                                  "fix26-diag-tail.jsonl"]
        if known.contains(name) { return true }
        let stem = name.split(separator: "-").first.map(String.init) ?? name
        // REVIEW1111: Documents is open in Files. A request ID has letters and digits, so a file the user put there
        // (`2025-06-trip.mov`) is not one; CALIB1101 holds the calibration shots the app keeps on purpose.
        guard stem != "CALIB1101" else { return false }
        return stem.count >= 4 && stem.allSatisfy { ("A"..."Z").contains($0) || ("0"..."9").contains($0) }
            && stem.contains(where: { ("0"..."9").contains($0) }) && stem.contains(where: { ("A"..."Z").contains($0) })
    }
}
