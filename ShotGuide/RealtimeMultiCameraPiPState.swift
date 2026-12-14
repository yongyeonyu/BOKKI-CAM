@preconcurrency import CoreImage
import CoreMedia
import Foundation
import CameraCore
import CameraQualityRender

/// PIPBG1003A: The capture callbacks read one immutable snapshot and never
/// touch SwiftUI state. Updates are timestamped on the host clock so a frame
/// never picks a layout or HUD value which arrived after its presentation time.
final class RealtimeMultiCameraPiPState: @unchecked Sendable {
    struct Snapshot: @unchecked Sendable {
        let hostTimeSeconds: Double
        let configuration: MultiCamPreviewConfiguration
        let hudStyle: RideHUDStyle?
        let measurementSystem: RideMeasurementSystem
        let hudLayout: RideHUDVideoLayout
        let hudState: RideTelemetryState?
        let mapImage: CGImage?
        let presentationClock: MediaWallClock?

        // GPSHUD1004: absent location is an explicit HUD state, not a map error.
        var hasMissingRequiredDashboardMap: Bool {
            hudStyle == .dashboard && mapImage == nil
                && (hudState != nil || presentationClock == nil)
        }

        func presentationTimestamp(atHostSeconds seconds: Double) -> Date? {
            presentationClock?.timestamp(atHostSeconds: seconds) ?? hudState?.timestamp
        }
    }

    private let lock = NSLock()
    // STABOPT1214 (W2 S6): reuse shared realtime CIContext.
    private var mapContext: CIContext { CameraGPUResources.context(.realtime) }
    private var snapshots: [Snapshot]
    private let maximumSnapshots = 240
    private var historyWasPruned = false

    init(
        configuration: MultiCamPreviewConfiguration,
        hudStyle: RideHUDStyle?,
        measurementSystem: RideMeasurementSystem,
        hudLayout: RideHUDVideoLayout
    ) {
        let startedAt = Self.hostTimeSeconds()
        snapshots = [Snapshot(
            hostTimeSeconds: startedAt,
            configuration: configuration,
            hudStyle: hudStyle,
            measurementSystem: measurementSystem,
            hudLayout: hudLayout,
            hudState: nil,
            mapImage: nil,
            presentationClock: MediaWallClock(hostTimeSeconds: startedAt, timestamp: Date())
        )]
    }

    func update(configuration: MultiCamPreviewConfiguration) {
        lock.lock()
        defer { lock.unlock() }
        guard let current = snapshots.last else { return }
        append(Snapshot(
            hostTimeSeconds: Self.hostTimeSeconds(),
            configuration: configuration,
            hudStyle: current.hudStyle,
            measurementSystem: current.measurementSystem,
            hudLayout: current.hudLayout,
            hudState: current.hudState,
            mapImage: current.mapImage,
            presentationClock: current.presentationClock
        ))
    }

    func update(hudState: RideTelemetryState?, mapImage: CIImage? = nil) {
        let mapCGImage: CGImage?
        if hudState != nil, let mapImage, !mapImage.extent.isNull, !mapImage.extent.isInfinite,
           mapImage.extent.width > 0, mapImage.extent.height > 0 {
            mapCGImage = self.mapContext.createCGImage(mapImage, from: mapImage.extent)
        } else {
            mapCGImage = nil
        }
        update(hudState: hudState, mapCGImage: mapCGImage)
    }

    // RTPIPH1006: MapLibre already returns a CGImage. Publish map + telemetry
    // atomically without another GPU render or per-frame bitmap conversion.
    func update(hudState: RideTelemetryState?, mapCGImage: CGImage?) {
        lock.lock()
        defer { lock.unlock() }
        guard let current = snapshots.last else { return }
        append(Snapshot(
            hostTimeSeconds: Self.hostTimeSeconds(),
            configuration: current.configuration,
            hudStyle: current.hudStyle,
            measurementSystem: current.measurementSystem,
            hudLayout: current.hudLayout,
            hudState: hudState,
            mapImage: hudState == nil ? nil : mapCGImage,
            presentationClock: current.presentationClock
        ))
    }

    func snapshot(atHostTimeSeconds hostTimeSeconds: Double) -> Snapshot? {
        lock.lock()
        defer { lock.unlock() }
        guard !snapshots.isEmpty else { return nil }

        // The list is normally small and append-only. Binary search keeps the
        // per-frame lookup bounded even during long recordings.
        var lower = 0
        var upper = snapshots.count
        while lower < upper {
            let middle = (lower + upper) / 2
            if snapshots[middle].hostTimeSeconds <= hostTimeSeconds {
                lower = middle + 1
            } else {
                upper = middle
            }
        }
        guard lower > 0 || !historyWasPruned else { return nil }
        return snapshots[max(0, lower - 1)]
    }

    private func append(_ snapshot: Snapshot) {
        if let last = snapshots.last, snapshot.hostTimeSeconds < last.hostTimeSeconds {
            let index = snapshots.partitioningIndex { $0.hostTimeSeconds > snapshot.hostTimeSeconds }
            snapshots.insert(snapshot, at: index)
        } else if snapshots.last?.hostTimeSeconds == snapshot.hostTimeSeconds {
            snapshots[snapshots.count - 1] = snapshot
        } else {
            snapshots.append(snapshot)
        }
        if snapshots.count > maximumSnapshots {
            snapshots.removeFirst(snapshots.count - maximumSnapshots)
            historyWasPruned = true
        }
        // RTPIPH1006: camera/encoder queues are bounded well below three seconds.
        // Keep one predecessor for exact lookup, not minutes of distinct map bitmaps.
        if let latest = snapshots.last {
            var removalCount = 0
            while removalCount + 1 < snapshots.count,
                  snapshots[removalCount + 1].hostTimeSeconds < latest.hostTimeSeconds - 3 {
                removalCount += 1
            }
            if removalCount > 0 {
                snapshots.removeFirst(removalCount); historyWasPruned = true
            }
        }
    }

    private static func hostTimeSeconds() -> Double {
        CMTimeGetSeconds(CMClockGetTime(CMClockGetHostTimeClock()))
    }
}

private extension Array where Element == RealtimeMultiCameraPiPState.Snapshot {
    func partitioningIndex(where predicate: (Element) -> Bool) -> Int {
        var lower = 0
        var upper = count
        while lower < upper {
            let middle = (lower + upper) / 2
            if predicate(self[middle]) {
                upper = middle
            } else {
                lower = middle + 1
            }
        }
        return lower
    }
}
