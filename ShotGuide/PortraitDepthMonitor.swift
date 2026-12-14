import CameraQualityRender
import CameraUI
import Combine
import CoreImage
import CoreVideo
import Observation
import SwiftUI

/// DPTMON1018A: live readback of the depth sensor feeding Portrait (LiDAR on the back
/// wide lens, TrueDepth on the front). Updated by `CameraSensorDriver` at most 4×/s.
struct DepthMonitorSnapshot: Equatable {
    static func == (lhs: Self, rhs: Self) -> Bool { lhs.updatedUptime == rhs.updatedUptime }
    let image: CGImage?
    let width: Int
    let height: Int
    let quality: String
    let minimumMeters: Double
    let medianMeters: Double
    let maximumMeters: Double
    let framesPerSecond: Double
    let updatedUptime: TimeInterval
}

@Observable
final class DepthMonitorStore: @unchecked Sendable {
    /// DPTMON1018D: one store for every sensor driver; only one depth delegate is live at a time,
    /// but video modes use a different driver instance than the orientation driver.
    static let shared = DepthMonitorStore()
    private(set) var snapshot: DepthMonitorSnapshot?
    /// Why the session delivers no depth right now (nil while depth is attached).
    private(set) var unavailableReason: String?
    /// The video format the depth output was attached for, and when (for the silent-format notice).
    private(set) var configuredFormat: String?
    private(set) var configuredUptime: TimeInterval = 0
    func publish(_ snapshot: DepthMonitorSnapshot?) {
        Task { @MainActor [weak self] in self?.snapshot = snapshot; self?.unavailableReason = nil }
    }
    func publishUnavailable(_ reason: String?) {
        Task { @MainActor [weak self] in
            self?.unavailableReason = reason
            // DSTALE1025: a feed the session just called unavailable must not keep the last
            // frame. The panel already hid stale frames after 1.5 s, but `accessibilityValue` did
            // not, so a depth check could read the previous quality/fps long after frames stopped
            // (the same shape as the ultra-wide false pass in VERIFY1025). Drop the snapshot so
            // "no depth" is the only thing a reader can observe.
            if reason != nil { self?.snapshot = nil }
        }
    }
    func publishConfigured(format: String) {
        let now = ProcessInfo.processInfo.systemUptime
        Task { @MainActor [weak self] in
            self?.configuredFormat = format; self?.configuredUptime = now
            self?.unavailableReason = nil; self?.snapshot = nil
        }
    }
}

enum DepthMonitorRenderer {
    // STABOPT1214 (W2 S6): reuse shared realtime CIContext.
    private static var context: CIContext { CameraGPUResources.context(.realtime) }
    private static let thumbnailWidth: CGFloat = 96

    /// Heat-map thumbnail of the normalized (0…255, near = bright) depth map.
    static func thumbnail(from normalized: CVPixelBuffer) -> CGImage? {
        let source = CIImage(cvPixelBuffer: normalized)
        let scale = thumbnailWidth / max(source.extent.width, 1)
        let scaled = source.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let colored = CIFilter(name: "CIFalseColor", parameters: [
            kCIInputImageKey: scaled,
            "inputColor0": CIColor(red: 0.05, green: 0.05, blue: 0.35),
            "inputColor1": CIColor(red: 1.0, green: 0.85, blue: 0.2)
        ])?.outputImage ?? scaled
        return context.createCGImage(colored, from: colored.extent)
    }

    /// Metric range from a Float32 depth map, sampled on a coarse grid.
    static func metricRange(_ depthMap: CVPixelBuffer) -> (min: Double, median: Double, max: Double)? {
        guard CVPixelBufferGetPixelFormatType(depthMap) == kCVPixelFormatType_DepthFloat32 else { return nil }
        CVPixelBufferLockBaseAddress(depthMap, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(depthMap, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(depthMap) else { return nil }
        let width = CVPixelBufferGetWidth(depthMap), height = CVPixelBufferGetHeight(depthMap)
        let stride = CVPixelBufferGetBytesPerRow(depthMap) / MemoryLayout<Float>.size
        let step = max(1, min(width, height) / 48)
        var samples: [Float] = []
        samples.reserveCapacity((width / step + 1) * (height / step + 1))
        var y = 0
        while y < height {
            let row = base.advanced(by: y * stride * MemoryLayout<Float>.size).assumingMemoryBound(to: Float.self)
            var x = 0
            while x < width {
                let value = row[x]
                if value.isFinite, value > 0 { samples.append(value) }
                x += step
            }
            y += step
        }
        guard !samples.isEmpty else { return nil }
        samples.sort()
        return (Double(samples[0]), Double(samples[samples.count / 2]), Double(samples[samples.count - 1]))
    }
}

/// Small monitor in Portrait: heat map (near = yellow, far = blue), range, quality, rate.
struct PortraitDepthMonitorView: View {
    let store: DepthMonitorStore
    let sourceTitle: String
    /// DPTMOV1018B: pinch scales only the heat map; text stays at the top-bar size (12 pt).
    var imageScale: Double = 1
    private var imageWidth: CGFloat { 96 * imageScale }
    private let textFont = Font.system(size: 12, weight: .semibold)
    private let valueFont = Font.system(size: 12).monospacedDigit()
    @State private var now = ProcessInfo.processInfo.systemUptime
    private let clock = Timer.publish(every: 0.5, on: .main, in: .common).autoconnect()

    /// DPTMON1018F: a format can list a depth format yet never deliver (4K on LiDAR); say so.
    private var silentNotice: String {
        if store.snapshot != nil { return "Depth paused" }
        if let format = store.configuredFormat, now - store.configuredUptime > 3 {
            return "No depth frames at \(format) · try 1080p or 4:3"
        }
        return "Waiting for depth output"
    }

    private var isStale: Bool {
        guard let snapshot = store.snapshot else { return true }
        return now - snapshot.updatedUptime > 1.5
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(sourceTitle)
                .font(textFont)
                .lineLimit(1)
            if let snapshot = store.snapshot, !isStale, let image = snapshot.image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .aspectRatio(CGFloat(snapshot.width) / CGFloat(max(snapshot.height, 1)), contentMode: .fit)
                    .frame(width: imageWidth)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                Text(String(format: "%.2f–%.2f m · mid %.2f", snapshot.minimumMeters, snapshot.maximumMeters, snapshot.medianMeters))
                    .font(valueFont)
                Text("\(snapshot.width)×\(snapshot.height) · \(snapshot.quality) · \(Int(snapshot.framesPerSecond.rounded())) fps")
                    .font(valueFont)
            } else {
                RoundedRectangle(cornerRadius: 6)
                    .fill(BokkiColors.glass.color)
                    .frame(width: imageWidth, height: imageWidth * 0.75)
                    .overlay(Text("No depth").font(valueFont).foregroundStyle(.white.opacity(0.7)))
                Text(store.unavailableReason ?? silentNotice)
                    .font(valueFont)
                    .frame(width: max(imageWidth, 160), alignment: .leading)
            }
        }
        .foregroundStyle(.white)
        .padding(8)
        .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 10))
        .onReceive(clock) { _ in now = ProcessInfo.processInfo.systemUptime }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("shotguide.portrait.depthMonitor")
        .accessibilityValue(accessibilityReadback)
    }

    /// DSTALE1025: report a frame only while it is live. Contract unchanged for readers —
    /// "quality Nfps" when a current frame exists, "none" otherwise — but a snapshot that stopped
    /// updating no longer reads as live depth.
    private var accessibilityReadback: String {
        guard let snapshot = store.snapshot, !isStale else { return "none" }
        return "\(snapshot.quality) \(Int(snapshot.framesPerSecond.rounded()))fps"
    }
}
