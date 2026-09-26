import Foundation
@preconcurrency import AVFoundation
import Photos
import UIKit
import CoreImage
import ImageIO

/// IP11OPT001: inert unless explicitly launched by the real-device test plan.
final class CameraPerformanceProbe: @unchecked Sendable {
    static let enabled = ProcessInfo.processInfo.arguments.contains("-ShotGuideUITestPerformance")
    static let shared = CameraPerformanceProbe()
    private let lock = NSLock()
    private var assetIDs: Set<String> = []
    private var completedVideoJobs: Set<String> = []
    private let runStartedAt = Date()
    private var frameTimes: [Double] = []
    private var collecting = false
    private var previewing = false
    private var launchUptime = ProcessInfo.processInfo.systemUptime
    func markAppStart() { lock.withLock { launchUptime = ProcessInfo.processInfo.systemUptime } }
    var appStartUptime: Double { lock.withLock { launchUptime } }

    func setPreviewing(_ value: Bool) {
        guard Self.enabled else { return }
        lock.withLock { previewing = value }
    }
    var nativePreviewing: Bool { lock.withLock { previewing } }
    func saved(_ identifiers: [String]) {
        guard Self.enabled else { return }
        let fetched = PHAsset.fetchAssets(withLocalIdentifiers: identifiers, options: nil)
        var currentRunIDs: [String] = []
        fetched.enumerateObjects { asset, _, _ in
            if let created = asset.creationDate, created >= self.runStartedAt {
                currentRunIDs.append(asset.localIdentifier)
            }
        }
        lock.withLock { assetIDs.formUnion(currentRunIDs) }
    }
    var savedCount: Int { lock.withLock { assetIDs.count } }
    func videoJobCompleted(_ jobID: UUID, identifiers: [String]) {
        guard Self.enabled else { return }
        saved(identifiers)
        lock.withLock {
            if !identifiers.isEmpty && identifiers.allSatisfy({ assetIDs.contains($0) }) {
                completedVideoJobs.insert(jobID.uuidString)
            }
        }
    }
    func hasCompletedVideoJob(_ jobID: String) -> Bool {
        lock.withLock { completedVideoJobs.contains(jobID) }
    }
    func frame(_ buffer: CMSampleBuffer) {
        guard Self.enabled else { return }
        let seconds = CMSampleBufferGetPresentationTimeStamp(buffer).seconds
        guard seconds.isFinite else { return }
        lock.withLock { if collecting && frameTimes.count < 36_000 { frameTimes.append(seconds) } }
    }
    func beginFrames() {
        lock.withLock { frameTimes = []; collecting = true }
    }
    func endFrames(expectedFPS: Double?) -> [String: String] {
        let times = lock.withLock { () -> [Double] in collecting = false; return frameTimes }
        let gaps = zip(times.dropFirst(), times).map { ($0 - $1) * 1_000 }
        let sorted = gaps.sorted()
        var result = ["delivered_frames": String(times.count),
                "frame_gap_p95_ms": sorted.isEmpty ? "unavailable" : String(sorted[min(sorted.count - 1, Int(ceil(Double(sorted.count) * 0.95)) - 1)]),
                "frame_gap_max_ms": sorted.last.map { String($0) } ?? "unavailable",
                "pts_regressions": String(gaps.filter { $0 <= 0 }.count),
                "sampling_path": "single_video_data_output"]
        if let expectedFPS, expectedFPS.isFinite, expectedFPS > 0, !gaps.isEmpty {
            result["expected_fps"] = String(expectedFPS)
            result["estimated_missing_frames_from_pts"] = String(gaps.reduce(0) {
                $0 + max(0, Int(($1 * expectedFPS / 1_000).rounded()) - 1)
            })
        } else {
            result["estimated_missing_frames_from_pts"] = "unavailable"
        }
        return result
    }
    static func environment() -> [String: String] {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        func seconds(_ value: timeval) -> Double { Double(value.tv_sec) + Double(value.tv_usec) / 1_000_000 }
        var system = utsname()
        uname(&system)
        let model = withUnsafePointer(to: &system.machine) {
            $0.withMemoryRebound(to: CChar.self, capacity: 256) { String(cString: $0) }
        }
        return ["device_model": model, "uptime": String(ProcessInfo.processInfo.systemUptime),
                "cpu_seconds": String(seconds(usage.ru_utime) + seconds(usage.ru_stime)),
                "peak_rss_bytes": String(usage.ru_maxrss),
                "thermal": String(ProcessInfo.processInfo.thermalState.rawValue),
                "low_power": String(ProcessInfo.processInfo.isLowPowerModeEnabled),
                "os": ProcessInfo.processInfo.operatingSystemVersionString]
    }
    /// Read back only assets whose PhotoKit transactions completed in this process.
    /// Resource export is after timing, so validation does not pollute capture latency.
    func exportSavedAssets(to directory: URL) async throws -> [[String: String]] {
        let identifiers = lock.withLock { Array(assetIDs).sorted() }
        var results: [[String: String]] = []
        for (index, identifier) in identifiers.enumerated() {
            guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil).firstObject else {
                throw NSError(domain: "IP11OPT001.assetMissing", code: 1)
            }
            let resources = PHAssetResource.assetResources(for: asset)
            guard let resource = resources.first(where: { $0.type == .video || $0.type == .photo }) else {
                throw NSError(domain: "IP11OPT001.resourceMissing", code: 1)
            }
            let ext = URL(fileURLWithPath: resource.originalFilename).pathExtension
            let url = directory.appendingPathComponent("asset-\(index).\(ext.isEmpty ? "bin" : ext)")
            let options = PHAssetResourceRequestOptions()
            options.isNetworkAccessAllowed = false
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                PHAssetResourceManager.default().writeData(for: resource, toFile: url, options: options) { error in
                    if let error { continuation.resume(throwing: error) } else { continuation.resume() }
                }
            }
            var row = ["file": url.lastPathComponent, "source": "PhotoKit_original_resource",
                       "width": String(asset.pixelWidth), "height": String(asset.pixelHeight)]
            if asset.mediaType == .video {
                let movie = AVURLAsset(url: url)
                let tracks = try await movie.loadTracks(withMediaType: .video)
                guard let track = tracks.first else { throw NSError(domain: "IP11OPT001.noVideo", code: 1) }
                row["fps"] = String(try await track.load(.nominalFrameRate))
                row["duration"] = String(try await movie.load(.duration).seconds)
                let audioTracks = try await movie.loadTracks(withMediaType: .audio)
                guard !audioTracks.isEmpty else { throw NSError(domain: "IP11OPT001.missingAudio", code: 1) }
                row["audio_tracks"] = String(audioTracks.count)
                row["preferred_transform"] = String(describing: try await track.load(.preferredTransform))
                let reader = try AVAssetReader(asset: movie)
                let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange])
                output.alwaysCopiesSampleData = false
                reader.add(output)
                guard reader.startReading() else { throw reader.error ?? NSError(domain: "IP11OPT001.decode", code: 1) }
                var frames = 0
                var nonBlack = 0
                while let sample = output.copyNextSampleBuffer() {
                    frames += 1
                    if let buffer = CMSampleBufferGetImageBuffer(sample) {
                        CVPixelBufferLockBaseAddress(buffer, .readOnly)
                        if let base = CVPixelBufferGetBaseAddressOfPlane(buffer, 0) {
                            let width = CVPixelBufferGetWidthOfPlane(buffer, 0)
                            let height = CVPixelBufferGetHeightOfPlane(buffer, 0)
                            let stride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
                            let bytes = base.assumingMemoryBound(to: UInt8.self)
                            var maximum: UInt8 = 0
                            for y in Swift.stride(from: 0, to: height, by: max(1, height / 32)) {
                                for x in Swift.stride(from: 0, to: width, by: max(1, width / 32)) { maximum = max(maximum, bytes[y * stride + x]) }
                            }
                            if maximum > 20 { nonBlack += 1 }
                        }
                        CVPixelBufferUnlockBaseAddress(buffer, .readOnly)
                    }
                }
                guard reader.status == .completed, frames > 0, nonBlack > 0 else {
                    throw reader.error ?? NSError(domain: "IP11OPT001.blackOrUndecodableMovie", code: 1)
                }
                let audioReader = try AVAssetReader(asset: movie)
                let audioOutput = AVAssetReaderTrackOutput(track: audioTracks[0], outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM])
                audioReader.add(audioOutput)
                guard audioReader.startReading() else { throw audioReader.error ?? NSError(domain: "IP11OPT001.audioDecode", code: 1) }
                var audioSamples = 0
                while let sample = audioOutput.copyNextSampleBuffer() { audioSamples += CMSampleBufferGetNumSamples(sample) }
                guard audioReader.status == .completed, audioSamples > 0 else {
                    throw audioReader.error ?? NSError(domain: "IP11OPT001.emptyAudio", code: 1)
                }
                row["audio_samples"] = String(audioSamples)
                row["decoded_frames"] = String(frames)
                row["nonblack_frames_sampled_luma"] = String(nonBlack)
            } else {
                guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                      CGImageSourceCreateImageAtIndex(source, 0, nil) != nil else {
                    throw NSError(domain: "IP11OPT001.photoDecode", code: 1)
                }
                row["decoded"] = "true"
            }
            results.append(row)
        }
        return results
    }
}
