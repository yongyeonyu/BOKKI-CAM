import CoreImage
import Metal
import XCTest
@testable import CameraQualityRender

// REVTOP1027: equivalence tests for the Metal replacements of the deprecated
// CIKL kernels. During the migration every kernel was rendered side by side
// with its original `CIKernel(source:)` on these 64x64 gradient+noise inputs
// (linear and sRGB/managed contexts, origins (0,0) and (37,-20), whole-image
// and sub-rect renders). Max abs channel difference, old vs new:
//   radialUndistort      0.41/255   edgeAwareSpatial   0.12/255
//   confidenceTemporal   0.66/255   (two chained passes, offset candidate)
//   portraitMaskEndpoints 0.12/255  portraitBackgroundNormalize 0.12/255
// The CIKL kernels are gone, so these tests pin the new kernels to CPU
// reference implementations of the legacy semantics instead. The residual
// difference is the half-float working format, so the tolerance is 1/255.
final class CameraMetalImageKernelsTests: XCTestCase {
    private let tolerance: Float = 1 / 255
    private let context = CIContext(options: [
        .workingColorSpace: NSNull(),
        .outputColorSpace: NSNull(),
        .cacheIntermediates: false
    ])

    func testRadialUndistortionMatchesLegacySamplerSpaceReference() throws {
        let coefficientSets: [(Double, Double, Double)] = [(0.08, -0.03, 0.01), (-0.2, 0.05, 0), (0.6, 0.4, -0.3)]
        for origin in [CGPoint.zero, CGPoint(x: 37, y: -20)] {
            let source = KernelTestImage(seed: 3, origin: origin, premultipliedAlpha: true)
            let extent = source.image.extent
            // Callers pass the centre the CIKL kernel received.
            let legacyCenter = CGPoint(x: extent.minX + extent.width * 0.43, y: extent.minY + extent.height * 0.61)
            let radius = max(extent.width, extent.height)
            for k in coefficientSets {
                let output = try XCTUnwrap(CameraMetalImageKernels.radialUndistortion(
                    source.image,
                    center: CameraMetalImageKernels.workingSpaceCenter(legacySamplerCenter: legacyCenter, extent: extent),
                    radius: radius,
                    coefficients: (CGFloat(k.0), CGFloat(k.1), CGFloat(k.2))
                ))
                XCTAssertEqual(output.extent, extent)
                let expected = legacyRadialReference(source, center: legacyCenter, radius: Double(radius), k: k)
                // Whole image and a sub-rect (exercises the ROI callback).
                let sub = CGRect(x: extent.minX + 5, y: extent.minY + 40, width: 20, height: 17)
                for rect in [extent, sub] {
                    let actual = render(output, rect)
                    let difference = maxDifference(actual, crop(expected, size: 64, extent: extent, to: rect))
                    XCTAssertLessThanOrEqual(difference, tolerance, "origin \(origin) k \(k) rect \(rect)")
                }
            }
        }
    }

    func testRadialUndistortionROIContainsEverySample() {
        let extent = CGRect(x: 0, y: 0, width: 400, height: 300)
        let center = CGPoint(x: 180, y: 170)
        let radius = 400.0
        for k in [(0.08, -0.03, 0.01), (-0.2, 0.05, 0.0), (0.6, 0.4, -0.3), (-0.5, -0.1, 0.9)] {
            for rect in [CGRect(x: 0, y: 0, width: 32, height: 32), CGRect(x: 170, y: 150, width: 40, height: 50),
                         CGRect(x: 360, y: 260, width: 40, height: 40), CGRect(x: 100, y: 0, width: 300, height: 10)] {
                let roi = CameraRadialUndistortionROI.rect(
                    forOutput: rect, center: center, radius: radius, coefficients: k, inputExtent: extent)
                XCTAssertTrue(extent.contains(roi), "\(roi)")
                for y in stride(from: rect.minY + 0.5, to: rect.maxY, by: 1) {
                    for x in stride(from: rect.minX + 0.5, to: rect.maxX, by: 1) {
                        let dx = (x - center.x) / radius, dy = (y - center.y) / radius
                        let s = dx * dx + dy * dy
                        let f = 1 + k.0 * s + k.1 * s * s + k.2 * s * s * s
                        // Texels with non-zero bilinear weight, clamped to the
                        // edge as the shader does.
                        let u = center.x + dx * radius * f - 0.5, v = center.y + dy * radius * f - 0.5
                        let clampX = { (t: Double) in min(max(t, extent.minX), extent.maxX - 1) }
                        let clampY = { (t: Double) in min(max(t, extent.minY), extent.maxY - 1) }
                        let x0 = clampX(floor(u)), x1 = clampX(ceil(u))
                        let y0 = clampY(floor(v)), y1 = clampY(ceil(v))
                        let footprint = CGRect(x: x0, y: y0, width: x1 - x0 + 1, height: y1 - y0 + 1)
                        XCTAssertTrue(roi.contains(footprint), "k \(k) rect \(rect) sample \(u),\(v) roi \(roi)")
                    }
                }
            }
        }
    }

    func testEdgeAwareSpatialMatchesReference() throws {
        for origin in [CGPoint.zero, CGPoint(x: 37, y: -20)] {
            for (strength, threshold) in [(0.3, 0.105), (0.9, 0.18)] {
                let source = KernelTestImage(seed: 9, origin: origin)
                let extent = source.image.extent
                let output = try XCTUnwrap(CameraMetalImageKernels.edgeAwareSpatial(
                    source.image.clampedToExtent(), extent: extent, strength: strength, edgeThreshold: threshold
                )).cropped(to: extent)
                let pixels = render(source.image, extent)
                var expected = pixels
                let weights: [Float] = [0.2126, 0.7152, 0.0722]
                func at(_ x: Int, _ y: Int) -> ArraySlice<Float> {
                    let i = (min(max(y, 0), 63) * 64 + min(max(x, 0), 63)) * 4
                    return pixels[i..<i + 4]
                }
                func luma(_ p: ArraySlice<Float>) -> Float {
                    zip(p.prefix(3), weights).map(*).reduce(0, +)
                }
                for y in 0..<64 {
                    for x in 0..<64 {
                        let center = at(x, y)
                        var sum = Array(center.prefix(3)), total: Float = 1
                        for dy in -1...1 {
                            for dx in -1...1 where dx != 0 || dy != 0 {
                                let n = at(x + dx, y + dy)
                                let w = 1 / (1 + abs(luma(n) - luma(center)) / max(Float(threshold), 0.001))
                                for c in 0..<3 { sum[c] += n[n.startIndex + c] * w }
                                total += w
                            }
                        }
                        for c in 0..<3 {
                            let value = center[center.startIndex + c]
                            expected[(y * 64 + x) * 4 + c] = value + (sum[c] / total - value) * Float(strength)
                        }
                    }
                }
                XCTAssertLessThanOrEqual(maxDifference(render(output, extent), expected), tolerance)
            }
        }
    }

    func testConfidenceTemporalMatchesReferenceAcrossChainedPasses() throws {
        let current = KernelTestImage(seed: 1).image
        let extent = current.extent
        for offset in [CGPoint.zero, CGPoint(x: 3, y: -2)] {
            let candidate = KernelTestImage(seed: 2, origin: offset).image
            let candidatePixels = render(candidate.clampedToExtent(), extent)
            var expected = render(current, extent)
            var output = current
            for _ in 0..<2 {
                output = try XCTUnwrap(CameraMetalImageKernels.confidenceTemporal(
                    current: output.clampedToExtent(), candidate: candidate.clampedToExtent(),
                    extent: extent, strength: 0.35, confidence: 0.9, ghostThreshold: 0.08
                )).cropped(to: extent)
                for i in stride(from: 0, to: expected.count, by: 4) {
                    let weights: [Float] = [0.2126, 0.7152, 0.0722]
                    let residual = (0..<3).map { abs(candidatePixels[i + $0] - expected[i + $0]) * weights[$0] }
                        .reduce(0, +)
                    let agreement = 1 - min(1, residual / 0.08)
                    let weight = min(max(0.35 * 0.9 * agreement, 0), 0.5)
                    for c in 0..<3 { expected[i + c] += (candidatePixels[i + c] - expected[i + c]) * weight }
                }
            }
            XCTAssertLessThanOrEqual(maxDifference(render(output, extent), expected), tolerance, "\(offset)")
        }
    }

    func testPortraitMaskEndpointsSnapsAndClamps() throws {
        let mask = KernelTestImage(seed: 5, grey: true, range: -0.01...1.01).image
        let extent = mask.extent
        let output = try XCTUnwrap(CameraMetalImageKernels.portraitMaskEndpoints(mask, extent: extent))
        var expected = render(mask, extent)
        for i in stride(from: 0, to: expected.count, by: 4) {
            var value = min(max(expected[i], 0), 1)
            if value < 0.001 { value = 0 }
            if value > 0.999 { value = 1 }
            expected[i] = value; expected[i + 1] = value; expected[i + 2] = value; expected[i + 3] = 1
        }
        XCTAssertLessThanOrEqual(maxDifference(render(output, extent), expected), tolerance)
    }

    func testPortraitBackgroundNormalizeDividesOrKeepsOriginal() throws {
        let original = KernelTestImage(seed: 6, premultipliedAlpha: true).image
        let extent = original.extent
        // Production shape: weighted colour never exceeds its coverage.
        let coverage = KernelTestImage(seed: 8, grey: true, range: -0.2...1).image
            .applyingFilter("CIColorClamp", parameters: [
                "inputMinComponents": CIVector(x: 0, y: 0, z: 0, w: 1),
                "inputMaxComponents": CIVector(x: 1, y: 1, z: 1, w: 1)
            ])
        let weighted = KernelTestImage(seed: 7).image
            .applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: coverage])
            .cropped(to: extent)
        let output = try XCTUnwrap(CameraMetalImageKernels.portraitBackgroundNormalize(
            weighted: weighted, coverage: coverage, original: original, extent: extent))
        let w = render(weighted, extent), c = render(coverage, extent)
        var expected = render(original, extent)
        var keptOriginal = 0
        for i in stride(from: 0, to: expected.count, by: 4) where c[i] > 0.0001 {
            for channel in 0..<3 { expected[i + channel] = w[i + channel] / c[i] }
        }
        keptOriginal = stride(from: 0, to: c.count, by: 4).filter { c[$0] <= 0.0001 }.count
        XCTAssertGreaterThan(keptOriginal, 0, "fixture must cover the zero-coverage branch")
        XCTAssertLessThanOrEqual(maxDifference(render(output, extent), expected), tolerance)
    }

    // MARK: - Helpers

    /// The CIKL kernel evaluated in sampler space: the input's top-down pixel
    /// grid, which is also the bitmap layout `render` returns.
    private func legacyRadialReference(
        _ source: KernelTestImage,
        center: CGPoint,
        radius: Double,
        k: (Double, Double, Double)
    ) -> [Float] {
        let pixels = render(source.image, source.image.extent)
        let size = 64
        func texel(_ x: Int, _ y: Int) -> Int { (min(max(y, 0), size - 1) * size + min(max(x, 0), size - 1)) * 4 }
        var output = [Float](repeating: 0, count: pixels.count)
        for row in 0..<size {
            for col in 0..<size {
                let nx = (Double(col) + 0.5 - Double(center.x)) / radius
                let ny = (Double(row) + 0.5 - Double(center.y)) / radius
                let s = nx * nx + ny * ny
                let f = 1 + k.0 * s + k.1 * s * s + k.2 * s * s * s
                let u = Double(center.x) + nx * radius * f - 0.5
                let v = Double(center.y) + ny * radius * f - 0.5
                let x0 = Int(floor(u)), y0 = Int(floor(v))
                let fx = Float(u - floor(u)), fy = Float(v - floor(v))
                for c in 0..<4 {
                    let a = pixels[texel(x0, y0) + c], b = pixels[texel(x0 + 1, y0) + c]
                    let d = pixels[texel(x0, y0 + 1) + c], e = pixels[texel(x0 + 1, y0 + 1) + c]
                    let top = a + (b - a) * fx, bottom = d + (e - d) * fx
                    output[(row * size + col) * 4 + c] = top + (bottom - top) * fy
                }
            }
        }
        return output
    }

    private func render(_ image: CIImage, _ rect: CGRect) -> [Float] {
        let width = Int(rect.width), height = Int(rect.height)
        var output = [Float](repeating: 0, count: width * height * 4)
        output.withUnsafeMutableBytes { buffer in
            context.render(image, toBitmap: buffer.baseAddress!, rowBytes: width * 16, bounds: rect,
                           format: .RGBAf, colorSpace: nil)
        }
        return output
    }

    /// Crops a top-down bitmap of `extent` to `rect`.
    private func crop(_ pixels: [Float], size: Int, extent: CGRect, to rect: CGRect) -> [Float] {
        let left = Int(rect.minX - extent.minX), top = Int(extent.maxY - rect.maxY)
        var output: [Float] = []
        for row in 0..<Int(rect.height) {
            let start = ((top + row) * size + left) * 4
            output.append(contentsOf: pixels[start..<start + Int(rect.width) * 4])
        }
        return output
    }

    private func maxDifference(_ lhs: [Float], _ rhs: [Float]) -> Float {
        XCTAssertEqual(lhs.count, rhs.count)
        return zip(lhs, rhs).map { abs($0 - $1) }.max() ?? .infinity
    }

    // HWPATH-H4: concurrent first uses (warm-up racing a real render) share one pipeline.
    func testConcurrentPipelineRequestsShareOneState() throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let functions = CameraMetalImageFunction.allCases
        final class Collected: @unchecked Sendable {
            let lock = NSLock()
            var states: [String: [ObjectIdentifier]] = [:]
        }
        let collected = Collected()
        DispatchQueue.concurrentPerform(iterations: functions.count * 4) { index in
            let function = functions[index % functions.count]
            guard let state = try? CameraMetalPipelineCache.shared.pipeline(for: function, device: device) else { return }
            collected.lock.withLock {
                collected.states[function.rawValue, default: []].append(ObjectIdentifier(state as AnyObject))
            }
        }
        XCTAssertEqual(collected.states.count, functions.count)
        for identifiers in collected.states.values {
            XCTAssertEqual(identifiers.count, 4)
            XCTAssertEqual(Set(identifiers).count, 1)
        }
    }
}

/// Deterministic 64x64 gradient + LCG noise, optionally premultiplied alpha.
struct KernelTestImage {
    let image: CIImage

    init(
        seed: UInt32,
        origin: CGPoint = .zero,
        premultipliedAlpha: Bool = false,
        grey: Bool = false,
        range: ClosedRange<Float> = 0...1
    ) {
        let size = 64
        var state = seed
        var values = [Float](repeating: 0, count: size * size * 4)
        for y in 0..<size {
            for x in 0..<size {
                var pixel = [Float](repeating: 0, count: 4)
                for c in 0..<4 {
                    state = state &* 1664525 &+ 1013904223
                    let noise = Float(state >> 8) / Float(1 << 24)
                    let gradient = Float(x + 2 * y + c * 7) / Float(3 * size + 21)
                    pixel[c] = range.lowerBound + (range.upperBound - range.lowerBound) * (0.6 * gradient + 0.4 * noise)
                }
                if grey { pixel[1] = pixel[0]; pixel[2] = pixel[0] }
                let alpha: Float = premultipliedAlpha ? max(0.2, pixel[3]) : 1
                for c in 0..<3 { values[(y * size + x) * 4 + c] = pixel[c] * alpha }
                values[(y * size + x) * 4 + 3] = alpha
            }
        }
        let data = values.withUnsafeBytes { Data($0) }
        image = CIImage(bitmapData: data, bytesPerRow: size * 16, size: CGSize(width: size, height: size),
                        format: .RGBAf, colorSpace: nil)
            .transformed(by: CGAffineTransform(translationX: origin.x, y: origin.y))
    }
}
