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
    private(set) var snapshot: DepthMonitorSnapshot?
    /// Why the session delivers no depth right now (nil while depth is attached).
    private(set) var unavailableReason: String?
    func publish(_ snapshot: DepthMonitorSnapshot?) {
        Task { @MainActor [weak self] in self?.snapshot = snapshot; self?.unavailableReason = nil }
    }
    func publishUnavailable(_ reason: String?) {
        Task { @MainActor [weak self] in self?.unavailableReason = reason }
    }
}

enum DepthMonitorRenderer {
    private static let context = CIContext(options: [.cacheIntermediates: false])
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
    @State private var now = ProcessInfo.processInfo.systemUptime
    private let clock = Timer.publish(every: 0.5, on: .main, in: .common).autoconnect()

    private var isStale: Bool {
        guard let snapshot = store.snapshot else { return true }
        return now - snapshot.updatedUptime > 1.5
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(sourceTitle)
                .font(.system(size: 10, weight: .semibold))
                .lineLimit(1)
            if let snapshot = store.snapshot, !isStale, let image = snapshot.image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .aspectRatio(CGFloat(snapshot.width) / CGFloat(max(snapshot.height, 1)), contentMode: .fit)
                    .frame(width: 96)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                Text(String(format: "%.2f–%.2f m · mid %.2f", snapshot.minimumMeters, snapshot.maximumMeters, snapshot.medianMeters))
                    .font(.system(size: 9).monospacedDigit())
                Text("\(snapshot.width)×\(snapshot.height) · \(snapshot.quality) · \(Int(snapshot.framesPerSecond.rounded())) fps")
                    .font(.system(size: 9).monospacedDigit())
            } else {
                RoundedRectangle(cornerRadius: 6)
                    .fill(.white.opacity(0.08))
                    .frame(width: 96, height: 72)
                    .overlay(Text("No depth").font(.system(size: 10)).foregroundStyle(.white.opacity(0.7)))
                Text(store.unavailableReason ?? (store.snapshot == nil ? "Waiting for depth output" : "Depth paused"))
                    .font(.system(size: 9))
                    .frame(width: 96, alignment: .leading)
            }
        }
        .foregroundStyle(.white)
        .padding(8)
        .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 10))
        .onReceive(clock) { _ in now = ProcessInfo.processInfo.systemUptime }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("shotguide.portrait.depthMonitor")
        .accessibilityValue(store.snapshot.map { "\($0.quality) \(Int($0.framesPerSecond.rounded()))fps" } ?? "none")
    }
}
