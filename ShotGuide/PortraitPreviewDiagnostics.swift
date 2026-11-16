@preconcurrency import AVFoundation
import AudioToolbox
import AVFoundation
import CameraContracts
import CameraPreviewKit
import enum CameraCore.CameraPhysicalOrientation
import struct CameraCore.CameraOrientationResolution
import enum CameraCore.MultiPhotoFocusPointMapper
import struct CameraCore.OverlayVectorDocument
import struct CameraCore.LatestPendingAnalysisWork
import enum CameraCore.HorizonLockMode
import enum CameraCore.HorizonLockGeometry
import enum CameraCore.VideoFramingGeometry
import CameraMediaProcessing
import CameraUI
import CoreImage
import CoreVideo
import LUTKit
import MetalKit
import SwiftUI
import UIKit
import Vision
import CameraQualityRender

// REFACTOR1116: Portrait preview dump and bench recorder moved out of CameraLUTPreview.swift unchanged.
/// PRVDUMP1029: with `-ShotGuidePortraitPreviewDump`, the live Portrait preview writes its
/// input frame, background mask and output every few seconds as PNGs under
/// `Diagnostics/portrait-dump/`, so a misplaced preview blur can be inspected off the phone
/// (stills come out right, so only the preview's own inputs explain the fault).
enum PortraitPreviewDump {
    static let enabled = LaunchArguments.contains(ProcessInfo.processInfo.arguments, .portraitPreviewDump)
    private static let queue = DispatchQueue(label: "shotguide.portrait.preview.dump", qos: .utility)
    private static let context = CameraGPUResources.context(.realtime)
    private static let lock = NSLock()
    private static var lastDumpUptime: TimeInterval = 0
    private static var count = 0

    static func dump(input: CIImage, mask: CIImage, output: CIImage, maskSource: String) {
        guard enabled else { return }
        let now = ProcessInfo.processInfo.systemUptime
        lock.lock()
        guard now - lastDumpUptime >= 3, count < 20 else { lock.unlock(); return }
        lastDumpUptime = now
        count += 1
        let index = count
        lock.unlock()
        let normalizedMask = CameraMaskCompositor.normalizedMask(mask, to: input.extent)
        queue.async {
            guard let base = try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                          appropriateFor: nil, create: true) else { return }
            let directory = base.appendingPathComponent("ShotGuide/Diagnostics/portrait-dump", isDirectory: true)
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let stamp = String(format: "%02d", index)
            var written: [String] = []
            for (name, image) in [("input", input), ("mask", normalizedMask), ("output", output)] {
                let url = directory.appendingPathComponent("\(stamp)-\(name).png")
                if let png = context.pngRepresentation(of: image.settingAlphaOne(in: image.extent),
                                                       format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB()) {
                    try? png.write(to: url)
                    written.append(url.lastPathComponent)
                }
            }
            CameraDiagnostics.shared.record("portrait_preview_dump", fields: [
                "index": stamp, "files": written.joined(separator: ","), "mask_source": maskSource,
                "input_extent": "\(input.extent)", "mask_extent": "\(mask.extent)", "output_extent": "\(output.extent)"
            ])
        }
    }
}

/// PORBENCH1030: overnight portrait-preview benchmark. Variants are chosen by launch argument
/// (`-ShotGuidePortraitBench v0…v4`) in debug/acceptance builds only; without it nothing changes.
enum PortraitBench {
    struct Variant {
        let name: String
        let resolutionScale: CGFloat
        let alternateBlur: Bool
        let fpsCap: Double?
        let effectsOff: Bool
    }

    static let variant: Variant? = {
        #if DEBUG || SHOTGUIDE_RECORDING_ACCEPTANCE
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = LaunchArguments.index(in: arguments, .portraitBench),
              arguments.indices.contains(index + 1) else { return nil }
        switch arguments[index + 1].lowercased() {
        case "v0": return Variant(name: "v0", resolutionScale: 1, alternateBlur: false, fpsCap: nil, effectsOff: false)
        case "v1": return Variant(name: "v1", resolutionScale: 0.5, alternateBlur: false, fpsCap: nil, effectsOff: false)
        case "v2": return Variant(name: "v2", resolutionScale: 0.5, alternateBlur: true, fpsCap: nil, effectsOff: false)
        case "v3": return Variant(name: "v3", resolutionScale: 0.5, alternateBlur: false, fpsCap: 24, effectsOff: false)
        case "v4": return Variant(name: "v4", resolutionScale: 1, alternateBlur: false, fpsCap: nil, effectsOff: true)
        default: return nil
        }
        #else
        return nil
        #endif
    }()

    static var resolutionScale: CGFloat { variant?.resolutionScale ?? 0.5 }
    static var alternateBlur: Bool { variant?.alternateBlur ?? false }
    static var fpsCap: Double? { variant?.fpsCap }
    static var effectsOff: Bool { variant?.effectsOff ?? false }
    static var minutes: Double {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = LaunchArguments.index(in: arguments, .portraitBenchMinutes),
              arguments.indices.contains(index + 1), let value = Double(arguments[index + 1]) else { return 10 }
        return max(0.5, value)
    }
}

/// Samples the portrait preview once a second and writes small result files that can be copied
/// back reliably (`Documents/PORBENCH/<run>/summary.json` + `samples.json`).
final class PortraitBenchRecorder: @unchecked Sendable {
    static let shared = PortraitBenchRecorder()

    private let lock = NSLock()
    private var started = false
    private var finished = false
    private var startUptime = 0.0
    private var frames = 0
    private var gpuSum = 0.0, gpuCount = 0
    private var e2eSum = 0.0, e2eCount = 0
    private var latestState = ""
    private var stateSamples: [String: Int] = [:]
    private var interruptions = 0
    private var samples: [[String: Any]] = []
    private var lastFrames = 0
    private var lastCPU = 0.0
    private var lastWall = 0.0
    private var directory: URL?
    private var timer: Timer?
    private var observers: [NSObjectProtocol] = []
    private var firstSeconds: [String: Double] = [:]
    private var thermalSamples: [Int: Int] = [:]

    func noteState(_ state: String) {
        guard PortraitBench.variant != nil else { return }
        lock.lock(); latestState = state; lock.unlock()
        startIfNeeded()
    }

    func noteFrame(gpuMs: Double?, endToEndMs: Double?) {
        guard PortraitBench.variant != nil else { return }
        lock.lock()
        frames += 1
        if let gpuMs { gpuSum += gpuMs; gpuCount += 1 }
        if let endToEndMs { e2eSum += endToEndMs; e2eCount += 1 }
        lock.unlock()
        startIfNeeded()
    }

    private func startIfNeeded() {
        lock.lock()
        guard !started, let variant = PortraitBench.variant else { lock.unlock(); return }
        started = true
        startUptime = ProcessInfo.processInfo.systemUptime
        lastWall = startUptime
        lastCPU = Double(clock()) / Double(CLOCKS_PER_SEC)
        let position = UserDefaults.standard.string(forKey: "camera.position") ?? "unknown"
        let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PORBENCH/\(variant.name)-\(position)-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        directory = folder
        lock.unlock()
        DispatchQueue.main.async { [self] in
            UIApplication.shared.isIdleTimerDisabled = true
            UIDevice.current.isBatteryMonitoringEnabled = true
            let center = NotificationCenter.default
            observers.append(center.addObserver(forName: AVCaptureSession.wasInterruptedNotification, object: nil, queue: .main) { [weak self] _ in
                self?.lock.lock(); self?.interruptions += 1; self?.lock.unlock()
            })
            let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.sample() }
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        }
    }

    private func sample() {
        let now = ProcessInfo.processInfo.systemUptime
        let cpuNow = Double(clock()) / Double(CLOCKS_PER_SEC)
        lock.lock()
        guard !finished, let variant = PortraitBench.variant else { lock.unlock(); return }
        let elapsed = now - startUptime
        let wall = max(0.001, now - lastWall)
        let thermal = ProcessInfo.processInfo.thermalState.rawValue
        let framesDelta = frames - lastFrames
        let cpuPercent = max(0, cpuNow - lastCPU) / wall * 100
        let gpuAverage = gpuCount > 0 ? gpuSum / Double(gpuCount) : nil
        let e2eAverage = e2eCount > 0 ? e2eSum / Double(e2eCount) : nil
        gpuSum = 0; gpuCount = 0; e2eSum = 0; e2eCount = 0
        lastFrames = frames; lastCPU = cpuNow; lastWall = now
        thermalSamples[thermal, default: 0] += 1
        stateSamples[latestState, default: 0] += 1
        for (name, level) in [("fair", 1), ("serious", 2), ("critical", 3)] where thermal >= level && firstSeconds[name] == nil {
            firstSeconds[name] = elapsed
        }
        var row: [String: Any] = [
            "t": (elapsed * 10).rounded() / 10, "thermal": thermal, "fps": framesDelta,
            "cpu_pct": (cpuPercent * 10).rounded() / 10, "state": latestState,
            "interruptions": interruptions,
            "battery": UIDevice.current.batteryLevel, "charging": UIDevice.current.batteryState.rawValue
        ]
        if let gpuAverage { row["gpu_ms"] = (gpuAverage * 100).rounded() / 100 }
        if let e2eAverage { row["e2e_ms"] = (e2eAverage * 100).rounded() / 100 }
        samples.append(row)
        let done = elapsed >= PortraitBench.minutes * 60
        if done { finished = true }
        let shouldWrite = done || samples.count % 30 == 0
        let snapshot = shouldWrite ? summary(variant: variant, elapsed: elapsed, complete: done) : nil
        let allSamples = shouldWrite ? samples : []
        let folder = directory
        lock.unlock()
        if done {
            timer?.invalidate(); timer = nil
            observers.forEach(NotificationCenter.default.removeObserver); observers = []
        }
        if let snapshot, let folder {
            write(snapshot, to: folder.appendingPathComponent("summary.json"))
            write(allSamples, to: folder.appendingPathComponent("samples.json"))
        }
    }

    /// Caller holds `lock`.
    private func summary(variant: PortraitBench.Variant, elapsed: Double, complete: Bool) -> [String: Any] {
        let steady = samples.filter { ($0["t"] as? Double ?? 0) >= 10 }
        func mean(_ key: String) -> Double? {
            let values = steady.compactMap { ($0[key] as? Double) ?? ($0[key] as? Int).map(Double.init) }
            return values.isEmpty ? nil : (values.reduce(0, +) / Double(values.count) * 100).rounded() / 100
        }
        var result: [String: Any] = [
            "variant": variant.name, "complete": complete, "seconds": (elapsed * 10).rounded() / 10,
            "samples": samples.count, "device": CameraDiagnostics.hardwareModel(),
            "position": UserDefaults.standard.string(forKey: "camera.position") ?? "unknown",
            "first_thermal_seconds": firstSeconds, "thermal_samples": thermalSamples.reduce(into: [String: Int]()) { $0[String($1.key)] = $1.value },
            "states": stateSamples, "interruptions": interruptions,
            "start_thermal": (samples.first?["thermal"] as? Int) ?? -1,
            "min_battery": samples.compactMap { $0["battery"] as? Float }.min() ?? -1
        ]
        if let value = mean("fps") { result["mean_fps"] = value }
        if let value = mean("cpu_pct") { result["mean_cpu_pct"] = value }
        if let value = mean("gpu_ms") { result["mean_gpu_ms"] = value }
        if let value = mean("e2e_ms") { result["mean_e2e_ms"] = value }
        return result
    }

    private func write(_ object: Any, to url: URL) {
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]) else { return }
        try? data.write(to: url, options: .atomic)
    }
}
