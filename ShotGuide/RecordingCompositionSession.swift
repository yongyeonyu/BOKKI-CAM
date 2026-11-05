import Foundation
import CameraCore
import CoreGraphics

/// Position, size, mask and main-camera changes on the raw take's common clock.
struct PiPVideoLayoutSample: Codable, Sendable {
    let mediaSeconds: Double
    let configuration: MultiCamPreviewConfiguration

    static func configuration(at seconds: Double, samples: [Self], fallback: MultiCamPreviewConfiguration) -> MultiCamPreviewConfiguration {
        guard let index = MediaTimelineSelection.latestIndex(sampleCount: samples.count, at: seconds, timestamp: { samples[$0].mediaSeconds }) else { return fallback }
        return samples[index].configuration
    }
}

/// PIPJSON1029: the PiP layout of a take as a file next to its originals. A PiP recording now
/// records the two sensors as plain movies, samples every PiP position/size/mask/main-camera
/// change on the take's common clock, writes this file into the take folder at stop, and the
/// composition is queued as a separate job that renders from these samples after both originals
/// are saved. The job journal carries the same samples; this file is the durable, inspectable copy.
struct PiPLayoutSidecar: Codable, Sendable {
    static let fileName = "pip-layout.json"
    static let currentVersion = 1

    let version: Int
    let createdAt: Date
    let mode: String
    /// The multi-camera take's common start on the host clock, when known.
    let commonStartSeconds: Double?
    /// File names of the originals in the same folder, back then front.
    let originals: [String]
    /// The configuration the take started with (also `samples[0]`).
    let configuration: MultiCamPreviewConfiguration
    /// Every layout change, `mediaSeconds` from the take's common start.
    let samples: [PiPVideoLayoutSample]
    let hudIncluded: Bool

    static func url(in directory: URL) -> URL { directory.appendingPathComponent(fileName, isDirectory: false) }

    func write(to directory: URL) throws -> URL {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let url = Self.url(in: directory)
        try encoder.encode(self).write(to: url, options: .atomic)
        return url
    }

    static func read(from directory: URL) throws -> PiPLayoutSidecar {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(PiPLayoutSidecar.self, from: Data(contentsOf: url(in: directory)))
    }
}

/// MULTILUT1103 (user): a PiP take composes while it records on the phone that has the room for it;
/// the save has nothing left to render. Any other phone, or a take the live path cannot serve, composes
/// after the take from the sidecar (PIPJSON1029). The two sensor files are kept either way.
enum PiPRecordingPolicy {
    static var composesInRealtime: Bool { LiveLUTPolicy.composesPiPInRealtime }
}

/// LITE1103: what BOKKI Filter needs to finish a Multi Camera original, written into the movie at the start of the take.
enum TakePostProcessingFields {
    static func fields(lutIdentifier: String?, lutIntensity: Double,
                       configuration: MultiCamPreviewConfiguration?, hudStyle: RideHUDStyle?) -> [String: String] {
        var fields: [String: String] = [:]
        if let lutIdentifier {
            fields["postLUT"] = lutIdentifier
            fields["postLUTIntensity"] = String(lutIntensity)
        }
        if let configuration, let data = try? JSONEncoder().encode(configuration) {
            fields["postPiP"] = String(data: data, encoding: .utf8)
        }
        if let hudStyle { fields["postHUDStyle"] = hudStyle.rawValue }
        return fields
    }
}

/// PIPBG1003A: capture sidecars separately from frame delivery and UI rendering.
@MainActor
final class RecordingCompositionSession {
    let state: RealtimeMultiCameraPiPState
    let backgroundEnabled: Bool
    private let startedAt: Double
    private(set) var layoutSamples: [PiPVideoLayoutSample]
    private let hudStyle: RideHUDStyle?
    private let hudLayout: RideHUDVideoLayout
    private var mapTask: Task<Void, Never>?
    private var pendingMapState: RideTelemetryState?
    private var mapGeneration = 0
    private var acceptsHUDUpdates = true
    private var canvasAspectRatio: CGFloat = 16 / 9
    private var mapTrack: [RideCoordinate] = []
    private var preparingInitialMap = false

    init(configuration: MultiCamPreviewConfiguration, hudStyle: RideHUDStyle?, measurementSystem: RideMeasurementSystem,
         hudLayout: RideHUDVideoLayout, backgroundEnabled: Bool, hostSeconds: Double) {
        self.backgroundEnabled = backgroundEnabled
        self.hudStyle = hudStyle; self.hudLayout = hudLayout
        startedAt = hostSeconds
        state = RealtimeMultiCameraPiPState(configuration: configuration, hudStyle: hudStyle,
                                           measurementSystem: measurementSystem, hudLayout: hudLayout)
        layoutSamples = [.init(mediaSeconds: 0, configuration: configuration)]
    }

    // RTPIPH1006: prepare the initial valid-GPS map before capture admission.
    // Subsequent snapshots use one in-flight task and coalesce heading ticks.
    func prepareTelemetry(_ telemetry: RideTelemetryState?, canvasAspectRatio: CGFloat) async {
        self.canvasAspectRatio = max(0.1, canvasAspectRatio)
        guard let telemetry, hudStyle == .dashboard else {
            updateTelemetry(telemetry); return
        }
        mapGeneration += 1; mapTask?.cancel(); mapTask = nil
        preparingInitialMap = true
        await publishMap(for: telemetry)
        preparingInitialMap = false
        if let pending = pendingMapState { updateTelemetry(pending) }
    }

    func updateTelemetry(_ telemetry: RideTelemetryState?) {
        guard acceptsHUDUpdates else { return }
        guard let telemetry, hudStyle == .dashboard else {
            mapGeneration += 1
            mapTask?.cancel(); mapTask = nil; pendingMapState = nil
            state.update(hudState: telemetry); return
        }
        pendingMapState = telemetry
        guard mapTask == nil, !preparingInitialMap else { return }
        let generation = mapGeneration
        mapTask = Task { [weak self] in
            guard let self else { return }
            while self.acceptsHUDUpdates, !Task.isCancelled,
                  generation == self.mapGeneration, let pending = self.pendingMapState {
                self.pendingMapState = nil
                await self.publishMap(for: pending)
                do { try await Task.sleep(for: .milliseconds(500)) }
                catch { break }
            }
            if generation == self.mapGeneration { self.mapTask = nil }
        }
    }

    func finishHUDUpdates() {
        acceptsHUDUpdates = false; mapGeneration += 1
        mapTask?.cancel(); mapTask = nil; pendingMapState = nil
    }

    private func publishMap(for telemetry: RideTelemetryState) async {
        guard let dashboard = hudLayout.dashboardLayout else {
            state.update(hudState: telemetry); return
        }
        let generation = mapGeneration
        let canvas = CGSize(width: 540, height: 540 * canvasAspectRatio)
        let size = RideHUDDashboardLayoutMetrics.frame(for: .map, layout: dashboard, in: canvas).size
        let coordinate = RideCoordinate(latitude: telemetry.latitude, longitude: telemetry.longitude)
        if mapTrack.last != coordinate { mapTrack.append(coordinate) }
        if mapTrack.count > 600 { mapTrack.removeFirst(mapTrack.count - 600) }
        do {
            let image = try await RideHUDMapSnapshotProvider.realtimeSnapshot(state: telemetry,
                track: mapTrack, size: size, placement: dashboard.mapPlacement(snapshotSize: size),
                orientation: telemetry.mapOrientation ?? dashboard.mapOrientation,
                backgroundEnabled: dashboard.mapBackgroundEnabled)
            guard acceptsHUDUpdates, generation == mapGeneration, !Task.isCancelled else { return }
            state.update(hudState: telemetry, mapCGImage: image)
        } catch is CancellationError { return }
        catch {
            guard acceptsHUDUpdates, generation == mapGeneration else { return }
            // A required map failure must retain both originals and fall back;
            // never export a dashboard with its chosen map silently omitted.
            state.update(hudState: telemetry)
            CameraDiagnostics.shared.record("realtime_pip_map_unavailable",
                fields: ["reason": error.localizedDescription])
        }
    }

    func samples(commonStartSeconds: Double) -> [PiPVideoLayoutSample] {
        let rebased = layoutSamples.map { sample in
            PiPVideoLayoutSample(mediaSeconds: sample.mediaSeconds + startedAt - commonStartSeconds, configuration: sample.configuration)
        }
        let initial = rebased.last(where: { $0.mediaSeconds <= 0 })?.configuration ?? layoutSamples[0].configuration
        return [.init(mediaSeconds: 0, configuration: initial)] + rebased.filter { $0.mediaSeconds > 0 }
    }

    func updateConfiguration(_ configuration: MultiCamPreviewConfiguration, hostSeconds: Double) {
        state.update(configuration: configuration)
        let sample = PiPVideoLayoutSample(mediaSeconds: max(0, hostSeconds - startedAt), configuration: configuration)
        // Gestures may emit at display frequency. Preserve endpoints at up to 10 Hz.
        if layoutSamples.count > 1, let last = layoutSamples.last,
           sample.mediaSeconds - last.mediaSeconds < 0.1 {
            layoutSamples[layoutSamples.count - 1] = sample
        } else { layoutSamples.append(sample) }
    }
}

extension Notification.Name {
    static let shotGuideCompositionCompleted = Notification.Name("com.taption.shotguide.composition-completed")
}
