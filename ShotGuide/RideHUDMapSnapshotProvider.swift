import CoreGraphics
import CoreLocation
import CryptoKit
import Foundation
import CameraCore
import CameraUI
import ImageIO
#if canImport(MapLibre)
@preconcurrency import MapLibre
#endif
import UIKit
import UniformTypeIdentifiers

/// Precomputes the map portion of a recorded ride HUD without retaining every
/// rendered map image in memory. The returned snapshot collection keeps a
/// bounded on-disk cache and a small in-memory LRU for frame-by-frame lookup.
struct RideHUDMapSnapshotProvider {
    enum ProviderError: Swift.Error, LocalizedError, Equatable {
        case invalidArguments
        case mapStyleUnavailable
        case foregroundMapPrecomputeRequired
        case mapUnavailable(String)
        case cacheLimitExceeded
        case corruptedCache(String)

        var errorDescription: String? {
            switch self {
            case .invalidArguments:
                return "Ride HUD map snapshot arguments are invalid."
            case .mapStyleUnavailable:
                return "The RacingHUDMapStyle resource is unavailable."
            case .foregroundMapPrecomputeRequired:
                return "Map snapshots must be precomputed while the app is in the foreground."
            case let .mapUnavailable(message):
                return message.isEmpty ? "Map data is unavailable." : "Map data is unavailable: \(message)"
            case .cacheLimitExceeded:
                return "The Ride HUD map snapshot cache exceeded its limit."
            case let .corruptedCache(message):
                return message.isEmpty ? "The Ride HUD map snapshot cache is corrupted." : message
            }
        }
    }

    enum SnapshotLookupError: Swift.Error, LocalizedError, Equatable {
        case missingFile(String)
        case corruptImage(String)

        var errorDescription: String? {
            switch self {
            case let .missingFile(file):
                return "Ride HUD map cache file is missing: \(file)"
            case let .corruptImage(file):
                return "Ride HUD map cache image is corrupt: \(file)"
            }
        }
    }

    private struct PreparedSample {
        let mediaSeconds: Double
        let state: RideTelemetryState?
        let track: [RideCoordinate]
    }

    private static let maximumSampleCount = 600
    private static let maximumCacheBytes = 64 * 1024 * 1024
    private static let memoryCacheCount = 12
    private static let maximumSnapshotAttempts = 3
    // MAPHUD1001: old cached maps have a different alpha mask.
    private static let manifestVersion = 11 // HUDTAL1009: longer low-opacity background tail.
    // MAPNEO1002: cached exports must change when the bundled map style changes.
    private static let mapStyleSignature = SHA256.hash(data: RacingHUDMapStyle.data() ?? Data())
        .map { String(format: "%02x", $0) }.joined()
    private static let manifestFileName = "manifest.json"

    private struct CacheManifest: Codable {
        let version: Int
        let inputSignature: String
        let commonStartSeconds: Double
        let duration: Double
        let width: Double
        let height: Double
        let samples: [ManifestSample]
    }

    private struct ManifestSample: Codable {
        let mediaSeconds: Double
        let fileName: String?
    }

    private struct SignatureInput: Codable {
        let timeline: RideTelemetryTimeline
        let commonStartSeconds: Double
        let duration: Double
        let width: Double
        let height: Double
        let manifestVersion: Int
        let mapStyleSignature: String
        let placement: HUDMapFadeLayout.Placement
        let orientation: RideHUDMapOrientation
        // Omit default On so pre-existing version 11 caches keep their signature.
        let mapBackgroundEnabled: Bool?
    }

    /// A time-indexed, disk-backed map cache. A nil file URL is intentional: it
    /// represents a recorded interval with no usable GPS fix, so callers do
    /// not accidentally display a stale map while the preview says "Waiting
    /// for GPS".
    final class Snapshots: @unchecked Sendable {
        fileprivate struct Entry {
            let mediaSeconds: Double
            let fileURL: URL?
        }

        private let entries: [Entry]
        private let cacheDirectory: URL
        let commonStartSeconds: Double
        let duration: Double
        private let lock = NSLock()
        private var memoryCache: [Int: CGImage] = [:]
        private var memoryOrder: [Int] = []
        private var storedReadbackFailure: SnapshotLookupError?

        fileprivate init(
            entries: [Entry],
            cacheDirectory: URL,
            commonStartSeconds: Double,
            duration: Double
        ) {
            self.entries = entries
            self.cacheDirectory = cacheDirectory
            self.commonStartSeconds = commonStartSeconds
            self.duration = duration
        }

        /// Set when a previously successful map render cannot be read back
        /// during video composition. Main should fail the export after the
        /// exporter returns instead of silently omitting a map frame.
        var hasReadbackFailure: Bool {
            lock.lock()
            defer { lock.unlock() }
            return storedReadbackFailure != nil
        }

        var readbackFailure: SnapshotLookupError? {
            lock.lock()
            defer { lock.unlock() }
            return storedReadbackFailure
        }

        /// Returns the most recent precomputed map at or before media time.
        /// A no-GPS entry deliberately returns nil instead of falling back to
        /// an older image.
        func value(atMediaSeconds mediaSeconds: Double) -> CGImage? {
            guard mediaSeconds.isFinite, !entries.isEmpty else { return nil }
            let index = index(atOrBefore: max(0, mediaSeconds))
            guard let fileURL = entries[index].fileURL else { return nil }

            lock.lock()
            if let image = memoryCache[index] {
                touch(index)
                lock.unlock()
                return image
            }
            lock.unlock()

            guard FileManager.default.fileExists(atPath: fileURL.path) else {
                markReadbackFailure(.missingFile(fileURL.lastPathComponent))
                return nil
            }
            guard let source = CGImageSourceCreateWithURL(fileURL as CFURL, nil) else {
                markReadbackFailure(.corruptImage(fileURL.lastPathComponent))
                return nil
            }
            guard let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
                markReadbackFailure(.corruptImage(fileURL.lastPathComponent))
                return nil
            }

            lock.lock()
            memoryCache[index] = image
            touch(index)
            while memoryOrder.count > RideHUDMapSnapshotProvider.memoryCacheCount {
                let evicted = memoryOrder.removeFirst()
                memoryCache.removeValue(forKey: evicted)
            }
            lock.unlock()
            return image
        }

        /// Resolves an absolute host/capture timestamp against this cache's
        /// own epoch. Unlike media-time lookup, requests outside the cache's
        /// covered interval return nil instead of clamping to an endpoint.
        func value(atHostSeconds hostSeconds: Double) -> CGImage? {
            guard hostSeconds.isFinite else { return nil }
            let mediaSeconds = hostSeconds - commonStartSeconds
            guard mediaSeconds >= 0, mediaSeconds <= duration else { return nil }
            return value(atMediaSeconds: mediaSeconds)
        }

        private func index(atOrBefore mediaSeconds: Double) -> Int {
            var lower = 0
            var upper = entries.count
            while lower < upper {
                let middle = (lower + upper) / 2
                if entries[middle].mediaSeconds <= mediaSeconds {
                    lower = middle + 1
                } else {
                    upper = middle
                }
            }
            return max(0, lower - 1)
        }

        private func touch(_ index: Int) {
            memoryOrder.removeAll { $0 == index }
            memoryOrder.append(index)
        }

        private func markReadbackFailure(_ error: SnapshotLookupError) {
            lock.lock()
            if storedReadbackFailure == nil {
                storedReadbackFailure = error
            }
            lock.unlock()
        }
    }

    /// Builds a bounded map timeline. Rendering is intentionally sequential so
    /// MapLibre does not create hundreds of concurrent tile requests.
    static func build(
        timeline: RideTelemetryTimeline,
        commonStartSeconds: Double,
        duration: Double,
        size: CGSize,
        cacheDirectory: URL,
        placement: HUDMapFadeLayout.Placement = .bottom,
        orientation: RideHUDMapOrientation = .northUp,
        backgroundEnabled: Bool = true
    ) async throws -> Snapshots {
        guard commonStartSeconds.isFinite,
              duration.isFinite,
              duration >= 0,
              size.width.isFinite,
              size.height.isFinite,
              size.width > 0,
              size.height > 0 else {
            throw ProviderError.invalidArguments
        }
        guard Bundle.main.url(forResource: RacingHUDMapStyle.resourceName, withExtension: "json") != nil else {
            throw ProviderError.mapStyleUnavailable
        }
        let isForeground = await MainActor.run {
            UIApplication.shared.applicationState == .active
        }
        guard isForeground else {
            throw ProviderError.foregroundMapPrecomputeRequired
        }

        try FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
        let inputSignature = try cacheInputSignature(
            timeline: timeline,
            commonStartSeconds: commonStartSeconds,
            duration: duration,
            size: size,
            placement: placement,
            orientation: orientation,
            backgroundEnabled: backgroundEnabled
        )
        let samples = prepareSamples(
            timeline: timeline,
            commonStartSeconds: commonStartSeconds,
            duration: duration,
            fallbackOrientation: orientation
        )
        let filePrefix = "map-\(inputSignature)-\(UUID().uuidString)"
        var entries: [Snapshots.Entry] = []
        entries.reserveCapacity(samples.count)
        var cacheBytes = try directorySize(cacheDirectory)
        var newFiles: [URL] = []
        newFiles.reserveCapacity(samples.count)

        do {
            for (index, sample) in samples.enumerated() {
                try Task.checkCancellation()
                guard let state = sample.state,
                      isValidCoordinate(latitude: state.latitude, longitude: state.longitude) else {
                    entries.append(.init(mediaSeconds: sample.mediaSeconds, fileURL: nil))
                    continue
                }

                let image = try await renderWithRetry(
                    state: state,
                    track: sample.track,
                    size: size,
                    placement: placement,
                    orientation: orientation,
                    backgroundEnabled: backgroundEnabled
                )
                let url = try writeImage(
                    image,
                    index: index,
                    filePrefix: filePrefix,
                    directory: cacheDirectory
                )
                newFiles.append(url)
                let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
                let bytes = (attributes[.size] as? NSNumber)?.intValue ?? 0
                cacheBytes += bytes
                guard cacheBytes <= maximumCacheBytes else {
                    throw ProviderError.cacheLimitExceeded
                }
                entries.append(.init(mediaSeconds: sample.mediaSeconds, fileURL: url))
            }
            let manifest = CacheManifest(
                version: manifestVersion,
                inputSignature: inputSignature,
                commonStartSeconds: commonStartSeconds,
                duration: duration,
                width: Double(size.width),
                height: Double(size.height),
                samples: entries.map {
                    .init(mediaSeconds: $0.mediaSeconds, fileName: $0.fileURL?.lastPathComponent)
                }
            )
            try publishManifest(manifest, in: cacheDirectory)
            cleanupStaleFiles(
                in: cacheDirectory,
                keeping: Set(entries.compactMap { $0.fileURL?.lastPathComponent })
            )
        } catch {
            for fileURL in newFiles {
                try? FileManager.default.removeItem(at: fileURL)
            }
            throw error
        }

        return Snapshots(
            entries: entries,
            cacheDirectory: cacheDirectory,
            commonStartSeconds: commonStartSeconds,
            duration: duration
        )
    }

    /// Loads only a complete, matching persistent cache. This path performs no
    /// MapLibre or application-state work and is safe for a CPU-only compositor.
    /// A missing manifest or a valid manifest for different inputs returns nil;
    /// malformed metadata or image data throws.
    static func loadValidated(
        cacheDirectory: URL,
        timeline: RideTelemetryTimeline,
        commonStartSeconds: Double,
        duration: Double,
        size: CGSize,
        placement: HUDMapFadeLayout.Placement = .bottom,
        orientation: RideHUDMapOrientation = .northUp,
        backgroundEnabled: Bool = true
    ) throws -> Snapshots? {
        guard commonStartSeconds.isFinite,
              duration.isFinite,
              duration >= 0,
              size.width.isFinite,
              size.height.isFinite,
              size.width > 0,
              size.height > 0 else {
            throw ProviderError.invalidArguments
        }

        let fileManager = FileManager.default
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: cacheDirectory.path, isDirectory: &isDirectory) else {
            return nil
        }
        guard isDirectory.boolValue else {
            throw ProviderError.corruptedCache("The Ride HUD map cache path is not a directory.")
        }
        let manifestURL = cacheDirectory.appendingPathComponent(manifestFileName)
        guard fileManager.fileExists(atPath: manifestURL.path) else { return nil }

        let manifestData: Data
        do {
            manifestData = try Data(contentsOf: manifestURL)
        } catch {
            throw ProviderError.corruptedCache("Unable to read the Ride HUD map manifest.")
        }
        let manifest: CacheManifest
        do {
            manifest = try JSONDecoder().decode(CacheManifest.self, from: manifestData)
        } catch {
            throw ProviderError.corruptedCache("Unable to decode the Ride HUD map manifest.")
        }
        let inputSignature = try cacheInputSignature(
            timeline: timeline,
            commonStartSeconds: commonStartSeconds,
            duration: duration,
            size: size,
            placement: placement,
            orientation: orientation,
            backgroundEnabled: backgroundEnabled
        )
        guard manifest.version == manifestVersion,
              manifest.inputSignature == inputSignature,
              manifest.commonStartSeconds == commonStartSeconds,
              manifest.duration == duration,
              manifest.width == Double(size.width),
              manifest.height == Double(size.height) else {
            return nil
        }
        guard !manifest.samples.isEmpty,
              manifest.samples.count <= maximumSampleCount + timeline.samples.count + timeline.mapDirectionSampleCount,
              abs(manifest.samples[0].mediaSeconds) <= 0.0001,
              abs(manifest.samples[manifest.samples.count - 1].mediaSeconds - duration) <= 0.0001 else {
            throw ProviderError.corruptedCache("The Ride HUD map manifest has invalid time entries.")
        }

        let renderSize = HUDMapFadeLayout.renderSize(for: size)
        let expectedWidth = max(1, Int(renderSize.width))
        let expectedHeight = max(1, Int(renderSize.height))
        var entries: [Snapshots.Entry] = []
        entries.reserveCapacity(manifest.samples.count)
        var previousTime = -Double.infinity
        var fileNames = Set<String>()
        for sample in manifest.samples {
            guard sample.mediaSeconds.isFinite,
                  sample.mediaSeconds >= 0,
                  sample.mediaSeconds <= duration,
                  sample.mediaSeconds > previousTime else {
                throw ProviderError.corruptedCache("The Ride HUD map manifest has unsorted time entries.")
            }
            previousTime = sample.mediaSeconds
            guard let fileName = sample.fileName else {
                entries.append(.init(mediaSeconds: sample.mediaSeconds, fileURL: nil))
                continue
            }
            guard fileName.hasPrefix("map-\(inputSignature)-"),
                  fileName.hasSuffix(".png"),
                  fileName == URL(fileURLWithPath: fileName).lastPathComponent,
                  !fileName.contains("/"),
                  fileNames.insert(fileName).inserted else {
                throw ProviderError.corruptedCache("The Ride HUD map manifest has an invalid image filename.")
            }
            let fileURL = cacheDirectory.appendingPathComponent(fileName)
            var imageIsDirectory: ObjCBool = false
            let attributes = try? fileManager.attributesOfItem(atPath: fileURL.path)
            let fileSize = (attributes?[.size] as? NSNumber)?.intValue ?? 0
            guard fileManager.fileExists(atPath: fileURL.path, isDirectory: &imageIsDirectory),
                  !imageIsDirectory.boolValue,
                  fileSize > 0,
                  let source = CGImageSourceCreateWithURL(fileURL as CFURL, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
                  image.width == expectedWidth,
                  image.height == expectedHeight else {
                throw ProviderError.corruptedCache("The Ride HUD map cache image is missing or corrupt.")
            }
            entries.append(.init(mediaSeconds: sample.mediaSeconds, fileURL: fileURL))
        }
        return Snapshots(
            entries: entries,
            cacheDirectory: cacheDirectory,
            commonStartSeconds: commonStartSeconds,
            duration: duration
        )
    }

    /// Stable signature shared by the writer, validator, and the journal.
    /// It intentionally covers all recorded telemetry and render dimensions.
    static func cacheInputSignature(
        timeline: RideTelemetryTimeline,
        commonStartSeconds: Double,
        duration: Double,
        size: CGSize,
        placement: HUDMapFadeLayout.Placement = .bottom,
        orientation: RideHUDMapOrientation = .northUp,
        backgroundEnabled: Bool = true
    ) throws -> String {
        let input = SignatureInput(
            timeline: timeline,
            commonStartSeconds: commonStartSeconds,
            duration: duration,
            width: Double(size.width),
            height: Double(size.height),
            manifestVersion: manifestVersion,
            mapStyleSignature: Self.mapStyleSignature,
            placement: placement,
            orientation: orientation,
            mapBackgroundEnabled: backgroundEnabled ? nil : false
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(input)
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static func directorySize(_ directory: URL) throws -> Int {
        let fileManager = FileManager.default
        return try fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey])
            .reduce(into: 0) { total, fileURL in
                guard let values = try? fileURL.resourceValues(forKeys: [.fileSizeKey]),
                      let fileSize = values.fileSize else { return }
                total += fileSize
            }
    }

    private static func publishManifest(_ manifest: CacheManifest, in directory: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(manifest)
        let fileManager = FileManager.default
        let manifestURL = directory.appendingPathComponent(manifestFileName)
        let temporaryURL = directory.appendingPathComponent(
            ".manifest-\(UUID().uuidString).tmp",
            isDirectory: false
        )
        do {
            try data.write(to: temporaryURL, options: .atomic)
            if fileManager.fileExists(atPath: manifestURL.path) {
                _ = try fileManager.replaceItemAt(manifestURL, withItemAt: temporaryURL)
            } else {
                try fileManager.moveItem(at: temporaryURL, to: manifestURL)
            }
        } catch {
            try? fileManager.removeItem(at: temporaryURL)
            throw ProviderError.corruptedCache("Unable to publish the Ride HUD map manifest.")
        }
    }

    private static func cleanupStaleFiles(in directory: URL, keeping: Set<String>) {
        let fileManager = FileManager.default
        guard let files = try? fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil
        ) else { return }
        for fileURL in files {
            let name = fileURL.lastPathComponent
            guard (name.hasPrefix("map-") && name.hasSuffix(".png")) || name.hasPrefix(".manifest-") else {
                continue
            }
            guard !keeping.contains(name) else { continue }
            try? fileManager.removeItem(at: fileURL)
        }
    }

    private static func writeImage(
        _ image: CGImage,
        index: Int,
        filePrefix: String,
        directory: URL
    ) throws -> URL {
        let url = directory.appendingPathComponent(
            "\(filePrefix)-\(String(format: "%04d", index)).png",
            isDirectory: false
        )
        guard let destination = CGImageDestinationCreateWithURL(
            url as CFURL,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            throw ProviderError.cacheLimitExceeded
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            try? FileManager.default.removeItem(at: url)
            throw ProviderError.cacheLimitExceeded
        }

        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        let bytes = (attributes[.size] as? NSNumber)?.intValue ?? 0
        guard bytes > 0, bytes <= maximumCacheBytes else {
            try? FileManager.default.removeItem(at: url)
            throw ProviderError.cacheLimitExceeded
        }
        return url
    }

    static func snapshotTimes(
        timeline: RideTelemetryTimeline,
        commonStartSeconds: Double,
        duration: Double,
        fallbackOrientation: RideHUDMapOrientation = .northUp
    ) -> [Double] {
        guard commonStartSeconds.isFinite, duration.isFinite, duration >= 0 else { return [] }
        let interval = max(
            1,
            ceil(duration / Double(max(1, maximumSampleCount - 1)))
        )
        var times: [Double] = []
        times.reserveCapacity(min(maximumSampleCount, Int(duration / interval) + 2))
        var time = 0.0
        while time < duration {
            times.append(time)
            time += interval
        }
        times.append(duration)
        if times.isEmpty { times = [0] }

        var previousOrientation: RideHUDMapOrientation?
        var orientationEventTimes: [Double] = []
        for sample in timeline.samples {
            let effectiveOrientation = sample.state.mapOrientation ?? fallbackOrientation
            if let previousOrientation, effectiveOrientation != previousOrientation {
                let mediaSeconds = sample.hostTimeSeconds - commonStartSeconds
                if mediaSeconds.isFinite, mediaSeconds >= 0, mediaSeconds <= duration {
                    orientationEventTimes.append(mediaSeconds)
                }
            }
            previousOrientation = effectiveOrientation
        }

        let directionEvents = timeline.mapOrientationChangeHostTimes(fallback: fallbackOrientation)
            .map { $0 - commonStartSeconds }
            .filter { $0.isFinite && $0 >= 0 && $0 <= duration }
        return Array(Set(times + orientationEventTimes + directionEvents)).sorted()
    }

    private static func prepareSamples(
        timeline: RideTelemetryTimeline,
        commonStartSeconds: Double,
        duration: Double,
        fallbackOrientation: RideHUDMapOrientation
    ) -> [PreparedSample] {
        let times = snapshotTimes(
            timeline: timeline,
            commonStartSeconds: commonStartSeconds,
            duration: duration,
            fallbackOrientation: fallbackOrientation
        )

        let recordedSamples = timeline.samples
        var route: [RideCoordinate] = []
        route.reserveCapacity(600)
        var routeIndex = 0
        return times.map { mediaSeconds in
            let targetHostTime = commonStartSeconds + mediaSeconds
            while routeIndex < recordedSamples.count,
                  recordedSamples[routeIndex].hostTimeSeconds <= targetHostTime {
                let state = recordedSamples[routeIndex].state
                // MAPDIR1005: compass updates reuse the latest GPS fix; duplicate
                // coordinates must not evict useful route history from this cap.
                if isValidCoordinate(latitude: state.latitude, longitude: state.longitude),
                   route.last?.latitude != state.latitude || route.last?.longitude != state.longitude {
                    route.append(RideCoordinate(latitude: state.latitude, longitude: state.longitude))
                    if route.count > 600 { route.removeFirst(route.count - 600) }
                }
                routeIndex += 1
            }
            let state = timeline.state(
                atMediaSeconds: mediaSeconds,
                commonStartSeconds: commonStartSeconds
            )
            var currentRoute = route
            if let state,
               isValidCoordinate(latitude: state.latitude, longitude: state.longitude),
               currentRoute.last?.latitude != state.latitude || currentRoute.last?.longitude != state.longitude {
                currentRoute.append(RideCoordinate(latitude: state.latitude, longitude: state.longitude))
                if currentRoute.count > 600 { currentRoute.removeFirst(currentRoute.count - 600) }
            }
            return PreparedSample(
                mediaSeconds: mediaSeconds,
                state: state,
                track: currentRoute
            )
        }
    }

    // RTPIPH1006: bounded in-memory map for live PIP; reuse the export style,
    // dock alpha, scale, direction and decoration instead of capturing app UI.
    static func realtimeSnapshot(state: RideTelemetryState, track: [RideCoordinate], size: CGSize,
                                 placement: HUDMapFadeLayout.Placement,
                                 orientation: RideHUDMapOrientation, backgroundEnabled: Bool = true) async throws -> CGImage {
        try await renderWithRetry(state: state, track: track, size: size,
                                  placement: placement, orientation: orientation, backgroundEnabled: backgroundEnabled)
    }

    private static func renderWithRetry(
        state: RideTelemetryState,
        track: [RideCoordinate],
        size: CGSize,
        placement: HUDMapFadeLayout.Placement,
        orientation: RideHUDMapOrientation,
        backgroundEnabled: Bool
    ) async throws -> CGImage {
        var lastError: Swift.Error?
        for attempt in 0..<maximumSnapshotAttempts {
            try Task.checkCancellation()
            let isForeground = await MainActor.run {
                UIApplication.shared.applicationState == .active
            }
            guard isForeground else {
                throw ProviderError.foregroundMapPrecomputeRequired
            }
            do {
                return try await render(state: state, track: track, size: size,
                    placement: placement, orientation: orientation, backgroundEnabled: backgroundEnabled)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                lastError = error
                if attempt + 1 < maximumSnapshotAttempts {
                    try await Task.sleep(nanoseconds: UInt64(attempt + 1) * 250_000_000)
                }
            }
        }
        if let lastError { throw lastError }
        throw ProviderError.mapUnavailable("")
    }

    private static func render(
        state: RideTelemetryState,
        track: [RideCoordinate],
        size: CGSize,
        placement: HUDMapFadeLayout.Placement,
        orientation: RideHUDMapOrientation,
        backgroundEnabled: Bool
    ) async throws -> CGImage {
        #if !canImport(MapLibre)
        throw ProviderError.mapUnavailable("MapLibre is unavailable on this platform.")
        #else
        let cancellation = SnapshotCancellation()
        await MainActor.run { cancellation.startObserving() }
        do {
            let image = try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation {
                    (continuation: CheckedContinuation<CGImage, Swift.Error>) in
                    let gate = SnapshotContinuationGate(continuation)
                    cancellation.set(gate: gate)
                    DispatchQueue.main.async {
                        guard !cancellation.isCancelled,
                              UIApplication.shared.applicationState == .active else {
                            cancellation.stopObserving()
                            gate.resume(throwing: cancellation.isCancelled
                                ? CancellationError()
                                : ProviderError.foregroundMapPrecomputeRequired)
                            return
                        }
                    guard let styleURL = Bundle.main.url(
                        forResource: RacingHUDMapStyle.resourceName,
                        withExtension: "json"
                    ) else {
                        cancellation.stopObserving()
                        gate.resume(throwing: ProviderError.mapStyleUnavailable)
                        return
                    }

                    let options = snapshotOptions(state: state, size: size, styleURL: styleURL,
                        orientation: orientation)

                    let snapshotter = MLNMapSnapshotter(options: options)
                    let delegate = SnapshotterDelegate(placement: placement, backgroundEnabled: backgroundEnabled)
                    snapshotter.delegate = delegate
                    cancellation.set(snapshotter)
                    guard !cancellation.isCancelled,
                          UIApplication.shared.applicationState == .active else {
                        cancellation.stopObserving()
                        cancellation.clear()
                        gate.resume(throwing: cancellation.isCancelled
                            ? CancellationError()
                            : ProviderError.foregroundMapPrecomputeRequired)
                        return
                    }
                    // STABOPT1214 (3-5): bound MapLibre snapshot wait so poor connectivity cannot stall recording start.
                    let timeoutItem = DispatchWorkItem {
                        cancellation.stopObserving()
                        cancellation.clear()
                        snapshotter.cancel()
                        gate.resume(throwing: ProviderError.mapUnavailable("Map snapshot timed out."))
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(8), execute: timeoutItem)
                    snapshotter.start(overlayHandler: { overlay in
                        drawRoute(track, in: overlay, canvasSize: HUDMapFadeLayout.featureRenderSize(for: size))
                    }, completionHandler: { snapshot, error in
                        timeoutItem.cancel()
                        cancellation.stopObserving()
                        if cancellation.isCancelled {
                            cancellation.clear()
                            gate.resume(throwing: CancellationError())
                            return
                        }
                        cancellation.clear()
                        if let error {
                            gate.resume(throwing: ProviderError.mapUnavailable(error.localizedDescription))
                            return
                        }
                        if let failure = delegate.failure {
                            gate.resume(throwing: ProviderError.mapUnavailable(failure))
                            return
                        }
                        guard let image = snapshot?.image.cgImage else {
                            gate.resume(throwing: ProviderError.mapUnavailable("MapLibre returned no image."))
                            return
                        }
                        do {
                            let decorated = try decorate(image, state: state, size: size,
                                placement: placement, orientation: orientation, backgroundEnabled: backgroundEnabled)
                            gate.resume(returning: decorated)
                        } catch {
                            gate.resume(throwing: error)
                        }
                    })
                    }
                }
        } onCancel: {
            cancellation.cancel()
        }
            await MainActor.run { cancellation.stopObserving() }
            return image
        } catch {
            await MainActor.run { cancellation.stopObserving() }
            throw error
        }
        #endif
    }

    #if canImport(MapLibre)
    private static func drawRoute(
        _ track: [RideCoordinate],
        in overlay: MLNMapSnapshotOverlay,
        canvasSize: CGSize
    ) {
        let points = track.suffix(600).map { overlay.point(for: $0.coordinate) }
            .filter { $0.x.isFinite && $0.y.isFinite }
        guard points.count >= 2 else { return }

        let context = overlay.context
        let widthScale = max(canvasSize.width / 320, 0.01)
        let path = CGMutablePath()
        path.move(to: points[0])
        for point in points.dropFirst() { path.addLine(to: point) }

        context.saveGState()
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.setLineWidth(15 * widthScale)
        context.setStrokeColor(BokkiPalette.ink950.cgColor(opacity: 0.94))
        context.addPath(path)
        context.strokePath()

        context.setLineWidth(8 * widthScale)
        context.setShadow(
            offset: .zero,
            blur: 5 * widthScale,
            color: BokkiColors.accent.dark.cgColor(opacity: 0.26)
        )
        context.setStrokeColor(BokkiColors.accent.dark.cgColor(opacity: 0.26))
        context.addPath(path)
        context.strokePath()
        context.setShadow(offset: .zero, blur: 0, color: nil)

        context.setLineWidth(4 * widthScale)
        context.setStrokeColor(BokkiColors.accent.dark.cgColor(opacity: 0.98))
        context.addPath(path)
        context.strokePath()
        context.restoreGState()
    }
    #endif

    static func decorate(
        _ image: CGImage,
        state: RideTelemetryState,
        size: CGSize,
        placement: HUDMapFadeLayout.Placement = .bottom,
        orientation: RideHUDMapOrientation = .northUp,
        backgroundEnabled: Bool = true
    ) throws -> CGImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let renderSize = HUDMapFadeLayout.renderSize(for: size)
        let cardBounds = HUDMapFadeLayout.cardFrame(in: size)
        let featureBounds = HUDMapFadeLayout.featureFrame(in: size)
        let rendered = UIGraphicsImageRenderer(size: renderSize, format: format).image { rendererContext in
            let context = rendererContext.cgContext
            let bounds = CGRect(origin: .zero, size: renderSize)
            // HUDFADE03A: background and features have separate fade ranges.
            // CG image masks use bottom-left coordinates; UIKit text uses top-left.
            context.saveGState()
            context.translateBy(x: 0, y: renderSize.height)
            context.scaleBy(x: 1, y: -1)
            if backgroundEnabled && placement.hasBackground, let mask = makeMapMask(size: renderSize, placement: placement) {
                context.saveGState()
                context.clip(to: bounds, mask: mask)
                context.setFillColor(RacingHUDMapStyle.dimColor.cgColor)
                context.fill(bounds)
                context.restoreGState()
            }
            if let mask = makeMask(size: featureBounds.size, stops: HUDMapFadeLayout.featureStops(for: placement),
                                   horizontalStops: HUDMapFadeLayout.horizontalStops) {
                context.saveGState()
                context.clip(to: featureBounds, mask: mask)
                context.draw(image, in: featureBounds)
                context.restoreGState()
            } else {
                context.draw(image, in: featureBounds)
            }
            context.restoreGState()
            context.saveGState()
            context.translateBy(x: cardBounds.minX, y: cardBounds.minY)
            let resolvedOrientation = state.mapOrientation ?? orientation
            let bearing = RideHUDMapDirectionPolicy.bearingDegrees(
                orientation: resolvedOrientation,
                courseDegrees: state.courseDegrees,
                headingDegrees: state.headingDegrees,
                speedMetersPerSecond: state.speedMetersPerSecond
            )
            drawMarker(in: context, size: size, state: state, bearingDegrees: bearing)
            drawAttribution(
                in: context,
                size: size,
                state: state,
                bearingDegrees: bearing
            )
            context.restoreGState()
        }
        guard let cgImage = rendered.cgImage else {
            throw ProviderError.mapUnavailable("Unable to compose the map snapshot.")
        }
        return cgImage
    }

    static func makeMapMask(size: CGSize, placement: HUDMapFadeLayout.Placement = .bottom) -> CGImage? {
        makeMask(size: size, stops: HUDMapFadeLayout.backgroundStops(for: placement),
                 horizontalStops: HUDMapFadeLayout.horizontalBackgroundStops)
    }

    private static func makeMask(size: CGSize, stops: [HUDMapFadeLayout.Stop],
                                 horizontalStops: [HUDMapFadeLayout.Stop]) -> CGImage? {
        let width = max(1, Int(size.width.rounded(.up)))
        let height = max(1, Int(size.height.rounded(.up)))
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width,
            space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ), let gradient = CGGradient(
            colorSpace: CGColorSpaceCreateDeviceGray(),
            // MAPHUD1001: raw mask components avoid gray color-space conversion.
            colorComponents: stops.flatMap { [$0.alpha, 1] },
            locations: stops.map(\.location),
            count: stops.count
        ) else { return nil }
        context.drawLinearGradient(
            gradient,
            start: CGPoint(x: 0, y: size.height),
            end: CGPoint.zero,
            options: []
        )
        // HUDDIM1009: multiply the same horizontal falloff used by SwiftUI.
        guard let horizontal = CGGradient(colorSpace: CGColorSpaceCreateDeviceGray(),
            colorComponents: horizontalStops.flatMap { [$0.alpha, 1] },
            locations: horizontalStops.map(\.location),
            count: horizontalStops.count) else { return nil }
        context.setBlendMode(.multiply)
        context.drawLinearGradient(horizontal, start: .zero,
            end: CGPoint(x: size.width, y: 0), options: [])
        return context.makeImage()
    }

    private static func drawMarker(
        in context: CGContext,
        size: CGSize,
        state: RideTelemetryState,
        bearingDegrees: Double
    ) {
        let scale = HUDMapFadeLayout.decorationScale(cardSize: size)
        let markerSize = 31 * scale
        let markerRect = CGRect(
            x: (size.width - markerSize) / 2,
            y: (size.height - markerSize) / 2 + 7 * scale,
            width: markerSize,
            height: markerSize
        )
        let configuration = UIImage.SymbolConfiguration(
            pointSize: markerSize,
            weight: .bold,
            scale: .default
        )
        let marker = UIImage(systemName: "location.north.fill", withConfiguration: configuration)?
            .withTintColor(UIColor(cgColor: BokkiColors.accent.dark.cgColor), renderingMode: .alwaysOriginal)
        context.saveGState()
        context.setShadow(offset: .zero, blur: 3 * scale, color: UIColor.black.withAlphaComponent(0.92).cgColor)
        context.translateBy(x: markerRect.midX, y: markerRect.midY)
        let rotation = RideHUDMapDirectionPolicy.markerRotationDegrees(
            courseDegrees: state.courseDegrees,
            headingDegrees: state.headingDegrees,
            speedMetersPerSecond: state.speedMetersPerSecond,
            bearingDegrees: bearingDegrees
        )
        context.rotate(by: rotation * .pi / 180)
        context.translateBy(x: -markerRect.midX, y: -markerRect.midY)
        marker?.draw(in: markerRect)
        context.restoreGState()
    }

    private static func drawAttribution(
        in context: CGContext,
        size: CGSize,
        state: RideTelemetryState,
        bearingDegrees: Double
    ) {
        let scale = HUDMapFadeLayout.decorationScale(cardSize: size)
        let horizontalPadding = 7 * scale
        let bottom = size.height - 5 * scale
        let white = UIColor.white
        let shadow: [NSAttributedString.Key: Any] = [
            .foregroundColor: white,
            .shadow: {
                let value = NSShadow()
                value.shadowColor = UIColor.black
                value.shadowBlurRadius = 2 * scale
                value.shadowOffset = .zero
                return value
            }()
        ]
        let nFont = UIFont.monospacedSystemFont(ofSize: 10 * scale, weight: .bold)
        let nAttributes = shadow.merging([.font: nFont]) { _, new in new }
        let nSize = ("N" as NSString).size(withAttributes: nAttributes)
        ("N" as NSString).draw(
            at: CGPoint(x: horizontalPadding + (26 * scale - nSize.width) / 2, y: bottom - 26 * scale),
            withAttributes: nAttributes
        )

        let northSize = 11 * scale
        let northRect = CGRect(
            x: horizontalPadding + (26 * scale - northSize) / 2,
            y: bottom - 14 * scale,
            width: northSize,
            height: northSize
        )
        context.saveGState()
        context.translateBy(x: northRect.midX, y: northRect.midY)
        context.rotate(by: RideHUDMapDirectionPolicy.northRotationDegrees(
            bearingDegrees: bearingDegrees
        ) * .pi / 180)
        context.translateBy(x: -northRect.midX, y: -northRect.midY)
        let north = UIImage(systemName: "location.north.fill")?.withTintColor(white, renderingMode: .alwaysOriginal)
        north?.draw(in: northRect)
        context.restoreGState()

        let heading = RideHUDMapCameraPolicy.headingText(courseDegrees:
            RideHUDMapDirectionPolicy.bearingDegrees(orientation: .courseUp,
                courseDegrees: state.courseDegrees, headingDegrees: state.headingDegrees,
                speedMetersPerSecond: state.speedMetersPerSecond))
        let headingFont = UIFont.monospacedDigitSystemFont(ofSize: 10 * scale, weight: .semibold)
        let headingAttributes = shadow.merging([.font: headingFont]) { _, new in new }
        let headingWidth = (heading as NSString).size(withAttributes: headingAttributes).width
        let headingX = size.width - horizontalPadding - headingWidth
        (heading as NSString).draw(
            at: CGPoint(x: headingX, y: bottom - 14 * scale),
            withAttributes: headingAttributes
        )

        let attribution = RacingHUDMapStyle.attribution as NSString
        let attributionX = horizontalPadding + 26 * scale + 8 * scale
        let availableWidth = max(0, headingX - attributionX - 4 * scale)
        guard availableWidth > 0 else { return }
        let baseFontSize = 7.5 * scale
        let baseFont = UIFont.systemFont(ofSize: baseFontSize, weight: .medium)
        let baseAttributes = shadow.merging([.font: baseFont]) { _, new in new }
        let baseWidth = attribution.size(withAttributes: baseAttributes).width
        let fontSize = baseWidth > availableWidth
            ? max(baseFontSize * 0.7, baseFontSize * availableWidth / max(baseWidth, 1))
            : baseFontSize
        let attributes = shadow.merging([
            .font: UIFont.systemFont(ofSize: fontSize, weight: .medium)
        ]) { _, new in new }
        attribution.draw(
            at: CGPoint(x: attributionX, y: bottom - 12 * scale),
            withAttributes: attributes
        )
    }

#if canImport(MapLibre)
    // HUDSPD1003: the options used by the actual snapshotter are also read back
    // in integration tests, including the stopped scale above the old live cap.
    static func snapshotOptions(
        state: RideTelemetryState,
        size: CGSize,
        styleURL: URL,
        orientation: RideHUDMapOrientation = .northUp
    ) -> MLNMapSnapshotOptions {
        let coordinate = CLLocationCoordinate2D(latitude: state.latitude, longitude: state.longitude)
        let resolvedOrientation = state.mapOrientation ?? orientation
        let bearing = RideHUDMapDirectionPolicy.bearingDegrees(
            orientation: resolvedOrientation,
            courseDegrees: state.courseDegrees,
            headingDegrees: state.headingDegrees,
            speedMetersPerSecond: state.speedMetersPerSecond
        )
        let camera = MLNMapCamera(lookingAtCenter: coordinate, altitude: 100, pitch: 0,
            heading: bearing)
        let options = MLNMapSnapshotOptions(styleURL: styleURL, camera: camera,
            size: HUDMapFadeLayout.featureRenderSize(for: size))
        options.zoomLevel = RacingHUDMapStyle.zoomLevel(speedMetersPerSecond: state.speedMetersPerSecond,
            viewportSize: options.size)
        options.scale = 1
        options.showsLogo = false
        options.showsAttribution = false
        return options
    }
    #endif

    private static func isValidCoordinate(latitude: Double, longitude: Double) -> Bool {
        latitude.isFinite && longitude.isFinite &&
            (-90...90).contains(latitude) && (-180...180).contains(longitude)
    }

    /// MapLibre may release its completion block when cancelled. This gate is
    /// therefore the sole owner of the continuation and makes cancellation
    /// safe even when the framework never calls back.
    private final class SnapshotContinuationGate: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<CGImage, Swift.Error>?

        init(_ continuation: CheckedContinuation<CGImage, Swift.Error>) {
            self.continuation = continuation
        }

        func resume(returning image: CGImage) {
            lock.lock()
            let continuation = self.continuation
            self.continuation = nil
            lock.unlock()
            continuation?.resume(returning: image)
        }

        func resume(throwing error: Swift.Error) {
            lock.lock()
            let continuation = self.continuation
            self.continuation = nil
            lock.unlock()
            continuation?.resume(throwing: error)
        }
    }

    private final class SnapshotCancellation: @unchecked Sendable {
        private let lock = NSLock()
#if canImport(MapLibre)
        private var snapshotter: MLNMapSnapshotter?
        #else
        private var snapshotter: NSObject?
        #endif
        private var gate: SnapshotContinuationGate?
        private var cancelled = false
        private var observer: NSObjectProtocol?

        var isCancelled: Bool {
            lock.lock()
            defer { lock.unlock() }
            return cancelled
        }

        func set(gate: SnapshotContinuationGate) {
            lock.lock()
            self.gate = gate
            let shouldCancel = cancelled
            lock.unlock()
            if shouldCancel {
                gate.resume(throwing: CancellationError())
            }
        }

#if canImport(MapLibre)
        func set(_ snapshotter: MLNMapSnapshotter) {
            lock.lock()
            self.snapshotter = snapshotter
            let shouldCancel = cancelled
            lock.unlock()
            if shouldCancel { cancelSnapshotter(snapshotter) }
        }
        #endif

        func clear() {
            lock.lock()
            snapshotter = nil
            gate = nil
            lock.unlock()
        }

        func cancel() {
            lock.lock()
            cancelled = true
            let snapshotter = self.snapshotter
            let gate = self.gate
            lock.unlock()
            gate?.resume(throwing: CancellationError())
            #if canImport(MapLibre)
            if let snapshotter { cancelSnapshotter(snapshotter) }
            #else
            _ = snapshotter
            #endif
        }

#if canImport(MapLibre)
        private func cancelSnapshotter(_ snapshotter: MLNMapSnapshotter) {
            if Thread.isMainThread {
                snapshotter.cancel()
            } else {
                DispatchQueue.main.async {
                    snapshotter.cancel()
                }
            }
        }
        #endif

        func startObserving() {
            lock.lock()
            guard observer == nil else {
                lock.unlock()
                return
            }
            lock.unlock()
            let observer = NotificationCenter.default.addObserver(
                forName: UIApplication.willResignActiveNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                self?.cancel()
            }
            lock.lock()
            self.observer = observer
            lock.unlock()
        }

        func stopObserving() {
            lock.lock()
            let observer = self.observer
            self.observer = nil
            lock.unlock()
            if let observer {
                NotificationCenter.default.removeObserver(observer)
            }
        }
    }

#if canImport(MapLibre)
    private final class SnapshotterDelegate: NSObject, MLNMapSnapshotterDelegate {
        private let placement: HUDMapFadeLayout.Placement
        private let backgroundEnabled: Bool
        private let lock = NSLock()
        private var storedFailure: String?

        init(placement: HUDMapFadeLayout.Placement, backgroundEnabled: Bool) {
            self.placement = placement
            self.backgroundEnabled = backgroundEnabled
        }

        func mapSnapshotter(_ snapshotter: MLNMapSnapshotter, didFinishLoading style: MLNStyle) {
            RacingHUDMapStyle.apply(placement: placement, backgroundEnabled: backgroundEnabled, to: style)
        }

        var failure: String? {
            lock.lock()
            defer { lock.unlock() }
            return storedFailure
        }

        func mapSnapshotterDidFail(_ snapshotter: MLNMapSnapshotter, withError error: Error) {
            lock.lock()
            storedFailure = error.localizedDescription
            lock.unlock()
        }
    }
    #endif
}
