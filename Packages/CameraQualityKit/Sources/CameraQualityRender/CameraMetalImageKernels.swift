import CameraContracts
import CoreImage
import Foundation
import Metal

// REVTOP1027: replaces the deprecated Core Image Kernel Language kernels
// (`CIKernel(source:)` / `CIColorKernel(source:)`). SwiftPM cannot pass
// `-fcikernel` to the Metal compiler, so each kernel is a Metal compute
// function compiled at runtime and encoded by a `CIImageProcessorKernel`.
// Every function works in Core Image working-space coordinates (pixel centres
// at +0.5) and on the working-format textures, like the CIKL kernels did.
public enum CameraMetalImageKernels {
    /// Brown radial undistortion warp: each output pixel bilinearly samples
    /// `center + n * radius * (1 + k1 r^2 + k2 r^4 + k3 r^6)` where
    /// `n = (p - center) / radius`. Samples outside `image.extent` repeat the
    /// nearest edge pixel, which is what the CIKL kernel produced for a
    /// whole-image render (its ROI never extended past the output rect).
    public static func radialUndistortion(
        _ image: CIImage,
        center: CGPoint,
        radius: CGFloat,
        coefficients: (CGFloat, CGFloat, CGFloat)
    ) -> CIImage? {
        let extent = image.extent
        guard !extent.isEmpty, !extent.isInfinite, radius > 0 else { return nil }
        return apply(
            .radialUndistort,
            extent: extent,
            inputs: [image],
            parameters0: CIVector(x: center.x, y: center.y, z: radius, w: 0),
            parameters1: CIVector(x: coefficients.0, y: coefficients.1, z: coefficients.2, w: 0),
            inputExtent: extent
        )
    }

    /// MERGEAUTO1119: local warp. Each output pixel bilinearly samples `image` at its own position plus the
    /// displacement the same pixel holds in `displacement` (red = x, green = y, in working-space pixels,
    /// y up). `displacement` has the extent of `image` and should be a float picture made without colour
    /// management. Samples outside `image.extent` repeat the nearest edge pixel. `maximumDisplacement`
    /// (pixels) bounds how far a sample can come from, for the region of interest.
    public static func displacementWarp(
        _ image: CIImage,
        displacement: CIImage,
        maximumDisplacement: CGFloat
    ) -> CIImage? {
        let extent = image.extent
        guard !extent.isEmpty, !extent.isInfinite, maximumDisplacement >= 0 else { return nil }
        return apply(
            .displacementWarp,
            extent: extent,
            inputs: [image, displacement],
            parameters0: CIVector(x: maximumDisplacement, y: 0, z: 0, w: 0),
            inputExtent: extent
        )
    }

    /// Luma-edge-aware 3x3 average blended with the centre by `strength`.
    /// `image` should be clamped (it is sampled one pixel outside `extent`).
    public static func edgeAwareSpatial(
        _ image: CIImage,
        extent: CGRect,
        strength: Double,
        edgeThreshold: Double
    ) -> CIImage? {
        apply(
            .edgeAwareSpatial,
            extent: extent,
            inputs: [image],
            parameters0: CIVector(x: CGFloat(strength), y: CGFloat(edgeThreshold), z: 0, w: 0)
        )
    }

    /// Per-pixel temporal blend of `candidate` into `current`, weighted by
    /// strength * confidence * luma agreement and capped at 0.5.
    public static func confidenceTemporal(
        current: CIImage,
        candidate: CIImage,
        extent: CGRect,
        strength: Double,
        confidence: Double,
        ghostThreshold: Double
    ) -> CIImage? {
        apply(
            .confidenceTemporal,
            extent: extent,
            inputs: [current, candidate],
            parameters0: CIVector(
                x: CGFloat(strength),
                y: CGFloat(confidence),
                z: CGFloat(ghostThreshold),
                w: 0
            )
        )
    }

    /// Clamps a mask's red channel to [0, 1], snaps values below 0.001 to 0
    /// and above 0.999 to 1, and returns an opaque grey mask.
    public static func portraitMaskEndpoints(_ mask: CIImage, extent: CGRect) -> CIImage? {
        apply(.portraitMaskEndpoints, extent: extent, inputs: [mask])
    }

    /// Normalised convolution: `weighted.rgb / coverage.r` with the original
    /// alpha, or the original pixel where coverage is <= 0.0001.
    public static func portraitBackgroundNormalize(
        weighted: CIImage,
        coverage: CIImage,
        original: CIImage,
        extent: CGRect
    ) -> CIImage? {
        apply(.portraitBackgroundNormalize, extent: extent, inputs: [weighted, coverage, original])
    }

    /// REFACTOR1117: the lens calibration's Brown coefficients applied with `radialUndistortion` (radius = long
    /// side, centre = the calibration's principal point). Returns `image` unchanged when every coefficient is
    /// zero or the kernel cannot run. Shared by the multi-lens composers, which each kept a copy.
    public static func undistorted(_ image: CIImage, calibration: MultiPhotoLensCalibration) -> CIImage {
        let coefficients = calibration.intrinsic.distortionCoefficients
        guard coefficients.contains(where: { abs($0) > 0.000001 }) else {
            return image
        }
        let extent = image.extent
        // REVTOP1027: the CIKL kernel read this centre in its top-down sampler
        // space; map it to the working-space point it actually used.
        let center = workingSpaceCenter(
            legacySamplerCenter: CGPoint(
                x: extent.minX + extent.width * CGFloat(calibration.intrinsic.principalPointX),
                y: extent.minY + extent.height * CGFloat(calibration.intrinsic.principalPointY)
            ),
            extent: extent
        )
        let radius = max(1, max(extent.width, extent.height))
        let coefficient = { (index: Int) -> CGFloat in
            coefficients.indices.contains(index) ? CGFloat(coefficients[index]) : 0
        }
        return radialUndistortion(
            image,
            center: center,
            radius: radius,
            coefficients: (coefficient(0), coefficient(1), coefficient(2))
        ) ?? image
    }

    /// The CIKL radial kernel read its `center` argument in sampler space,
    /// which Core Image defines as the input's own top-down pixel grid
    /// `(x - extent.minX, extent.maxY - y)` (measured with a probe kernel).
    /// Returns the working-space point that the legacy kernel actually
    /// distorted around, so callers keep their pixels unchanged.
    public static func workingSpaceCenter(legacySamplerCenter center: CGPoint, extent: CGRect) -> CGPoint {
        CGPoint(x: extent.minX + center.x, y: extent.maxY - center.y)
    }

    private static func apply(
        _ function: CameraMetalImageFunction,
        extent: CGRect,
        inputs: [CIImage],
        parameters0: CIVector = CIVector(x: 0, y: 0, z: 0, w: 0),
        parameters1: CIVector = CIVector(x: 0, y: 0, z: 0, w: 0),
        inputExtent: CGRect = .null
    ) -> CIImage? {
        guard !extent.isEmpty, !extent.isInfinite else { return nil }
        var arguments: [String: Any] = [
            CameraMetalProcessorKernel.functionKey: function.rawValue,
            CameraMetalProcessorKernel.parameters0Key: parameters0,
            CameraMetalProcessorKernel.parameters1Key: parameters1
        ]
        if !inputExtent.isNull {
            arguments[CameraMetalProcessorKernel.inputExtentKey] = CIVector(cgRect: inputExtent)
        }
        return try? CameraMetalProcessorKernel.apply(
            withExtent: extent,
            inputs: inputs,
            arguments: arguments
        )
    }
}

enum CameraMetalImageFunction: String, CaseIterable, Sendable {
    case radialUndistort
    case displacementWarp
    case edgeAwareSpatial
    case confidenceTemporal
    case portraitMaskEndpoints
    case portraitBackgroundNormalize
}

enum CameraMetalImageKernelError: Error {
    case metalUnavailable
    case invalidArguments
    case compileFailed(String)
}

/// REVTOP1027: Region of interest for the radial warp. The sampled position
/// is `c + d * f(|d|^2 / R^2)` for `d = p - c`; over the output rect `d` lies
/// in a box and `f` in `[fMin, fMax]`, and `d * f` is bilinear, so the
/// bounding box of the box corners scaled by `fMin` / `fMax` contains every
/// sample. Bilinear support is added and the result is limited to the input
/// extent; the shader clamps to the texture edge, which then equals clamping
/// to the image edge.
enum CameraRadialUndistortionROI {
    static func rect(
        forOutput outputRect: CGRect,
        center: CGPoint,
        radius: Double,
        coefficients: (Double, Double, Double),
        inputExtent: CGRect
    ) -> CGRect {
        let bounded = inputExtent
        guard !outputRect.isEmpty, !outputRect.isInfinite, radius > 0 else { return bounded }
        let minX = Double(outputRect.minX) + 0.5 - Double(center.x)
        let maxX = Double(outputRect.maxX) - 0.5 - Double(center.x)
        let minY = Double(outputRect.minY) + 0.5 - Double(center.y)
        let maxY = Double(outputRect.maxY) - 0.5 - Double(center.y)
        let nearestX = minX > 0 ? minX : (maxX < 0 ? maxX : 0)
        let nearestY = minY > 0 ? minY : (maxY < 0 ? maxY : 0)
        let farthestX = max(abs(minX), abs(maxX))
        let farthestY = max(abs(minY), abs(maxY))
        let radiusSquared = radius * radius
        let sMin = (nearestX * nearestX + nearestY * nearestY) / radiusSquared
        let sMax = (farthestX * farthestX + farthestY * farthestY) / radiusSquared
        let (k1, k2, k3) = coefficients
        let factor = { (s: Double) -> Double in 1 + k1 * s + k2 * s * s + k3 * s * s * s }
        // f'(s) = k1 + 2 k2 s + 3 k3 s^2: interior extrema are its real roots.
        var candidates = [sMin, sMax]
        if abs(k3) > 1e-12 {
            let a = 3 * k3, b = 2 * k2, discriminant = b * b - 4 * a * k1
            if discriminant >= 0 {
                let root = discriminant.squareRoot()
                candidates.append((-b + root) / (2 * a))
                candidates.append((-b - root) / (2 * a))
            }
        } else if abs(k2) > 1e-12 {
            candidates.append(-k1 / (2 * k2))
        }
        let values = candidates.filter { $0 >= sMin && $0 <= sMax }.map(factor)
        guard let fMin = values.min(), let fMax = values.max(), fMin.isFinite, fMax.isFinite else {
            return bounded
        }
        var lowX = Double.infinity, highX = -Double.infinity
        var lowY = Double.infinity, highY = -Double.infinity
        for f in [fMin, fMax] {
            for x in [minX, maxX] {
                lowX = min(lowX, x * f)
                highX = max(highX, x * f)
            }
            for y in [minY, maxY] {
                lowY = min(lowY, y * f)
                highY = max(highY, y * f)
            }
        }
        let sampled = CGRect(
            x: Double(center.x) + lowX,
            y: Double(center.y) + lowY,
            width: highX - lowX,
            height: highY - lowY
        ).insetBy(dx: -2, dy: -2).integral
        // Clamp into the extent. When every sample lies beyond one edge the
        // ROI collapses to that edge's one-pixel strip, which is all the
        // clamp-to-edge shader reads.
        let x0 = min(max(sampled.minX, bounded.minX), bounded.maxX - 1)
        let y0 = min(max(sampled.minY, bounded.minY), bounded.maxY - 1)
        let x1 = max(min(sampled.maxX, bounded.maxX), x0 + 1)
        let y1 = max(min(sampled.maxY, bounded.maxY), y0 + 1)
        return CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
    }
}

final class CameraMetalProcessorKernel: CIImageProcessorKernel {
    static let functionKey = "function"
    static let parameters0Key = "parameters0"
    static let parameters1Key = "parameters1"
    static let inputExtentKey = "inputExtent"

    /// Core Image hands processor kernels Metal textures whose first row is
    /// the region's maximum Y (measured: a bottom-up mapping makes sub-rect
    /// renders disagree with whole-image renders).
    static let textureRowsAreBottomUp = false

    private struct Geometry {
        var outputRegion: SIMD4<Float>
        var inputRegion0: SIMD4<Float>
        var inputRegion1: SIMD4<Float>
        var inputRegion2: SIMD4<Float>
        var parameters0: SIMD4<Float>
        var parameters1: SIMD4<Float>
        var flags: SIMD4<Float>
    }

    private static let outputTextureIndex = 8

    override class func roi(
        forInput input: Int32,
        arguments: [String: Any]?,
        outputRect: CGRect
    ) -> CGRect {
        guard let name = arguments?[functionKey] as? String,
              let function = CameraMetalImageFunction(rawValue: name) else {
            return outputRect
        }
        switch function {
        case .edgeAwareSpatial:
            return outputRect.insetBy(dx: -1, dy: -1)
        case .radialUndistort:
            guard let parameters0 = arguments?[parameters0Key] as? CIVector,
                  let parameters1 = arguments?[parameters1Key] as? CIVector,
                  let inputExtent = (arguments?[inputExtentKey] as? CIVector)?.cgRectValue else {
                return outputRect
            }
            return CameraRadialUndistortionROI.rect(
                forOutput: outputRect,
                center: CGPoint(x: parameters0.x, y: parameters0.y),
                radius: Double(parameters0.z),
                coefficients: (Double(parameters1.x), Double(parameters1.y), Double(parameters1.z)),
                inputExtent: inputExtent
            )
        case .displacementWarp:
            // Input 0 is read up to `maximumDisplacement` away (plus bilinear support); input 1 under the pixel.
            guard input == 0 else { return outputRect }
            let reach = CGFloat((arguments?[parameters0Key] as? CIVector)?.x ?? 0) + 2
            let wanted = outputRect.insetBy(dx: -reach, dy: -reach).integral
            guard let inputExtent = (arguments?[inputExtentKey] as? CIVector)?.cgRectValue else { return wanted }
            let bounded = wanted.intersection(inputExtent)
            return bounded.isNull ? CGRect(x: inputExtent.minX, y: inputExtent.minY, width: 1, height: 1) : bounded
        case .confidenceTemporal, .portraitMaskEndpoints, .portraitBackgroundNormalize:
            return outputRect
        }
    }

    override class func process(
        with inputs: [any CIImageProcessorInput]?,
        arguments: [String: Any]?,
        output: any CIImageProcessorOutput
    ) throws {
        guard let name = arguments?[functionKey] as? String,
              let function = CameraMetalImageFunction(rawValue: name) else {
            throw CameraMetalImageKernelError.invalidArguments
        }
        guard let commandBuffer = output.metalCommandBuffer,
              let destination = output.metalTexture else {
            throw CameraMetalImageKernelError.metalUnavailable
        }
        let pipeline = try CameraMetalPipelineCache.shared.pipeline(
            for: function,
            device: commandBuffer.device
        )
        let inputs = inputs ?? []
        var regions: [SIMD4<Float>] = []
        for input in inputs {
            regions.append(vector(input.region))
        }
        while regions.count < 3 { regions.append(.zero) }
        var geometry = Geometry(
            outputRegion: vector(output.region),
            inputRegion0: regions[0],
            inputRegion1: regions[1],
            inputRegion2: regions[2],
            parameters0: vector(arguments?[parameters0Key] as? CIVector),
            parameters1: vector(arguments?[parameters1Key] as? CIVector),
            flags: SIMD4(textureRowsAreBottomUp ? 0 : 1, 0, 0, 0)
        )
        guard let encoder = commandBuffer.makeComputeCommandEncoder() else {
            throw CameraMetalImageKernelError.metalUnavailable
        }
        encoder.label = "REVTOP1027.\(function.rawValue)"
        encoder.setComputePipelineState(pipeline)
        for (index, input) in inputs.enumerated() {
            guard let texture = input.metalTexture else {
                encoder.endEncoding()
                throw CameraMetalImageKernelError.metalUnavailable
            }
            encoder.setTexture(texture, index: index)
        }
        encoder.setTexture(destination, index: outputTextureIndex)
        encoder.setBytes(&geometry, length: MemoryLayout<Geometry>.stride, index: 0)
        let width = pipeline.threadExecutionWidth
        let height = max(1, pipeline.maxTotalThreadsPerThreadgroup / width)
        encoder.dispatchThreads(
            MTLSize(width: destination.width, height: destination.height, depth: 1),
            threadsPerThreadgroup: MTLSize(width: width, height: height, depth: 1)
        )
        encoder.endEncoding()
    }

    private static func vector(_ rect: CGRect) -> SIMD4<Float> {
        SIMD4(Float(rect.minX), Float(rect.minY), Float(rect.width), Float(rect.height))
    }

    private static func vector(_ value: CIVector?) -> SIMD4<Float> {
        guard let value else { return .zero }
        return SIMD4(Float(value.x), Float(value.y), Float(value.z), Float(value.w))
    }
}

/// REVTOP1027: one runtime-compiled library per device; pipeline states are
/// created once and shared by every render thread.
/// HWPATH-H4: single-flight per device library and per pipeline. The table lock only guards
/// lookups, so a cached pipeline never waits behind another function's compile, and a first
/// real use that races the background warm-up waits on the in-flight compile instead of
/// compiling a second time. Errors are not cached, so a failed compile is retried next call.
final class CameraMetalPipelineCache: @unchecked Sendable {
    static let shared = CameraMetalPipelineCache()

    /// HWPATH-H4: holder whose own lock serialises the one compile for its key.
    private final class Slot<Value>: @unchecked Sendable {
        let lock = NSLock()
        var value: Value?
    }

    private let lock = NSLock()
    private var libraries: [UInt64: Slot<any MTLLibrary>] = [:]
    private var pipelines: [String: Slot<any MTLComputePipelineState>] = [:]

    func pipeline(
        for function: CameraMetalImageFunction,
        device: any MTLDevice
    ) throws -> any MTLComputePipelineState {
        let key = "\(device.registryID).\(function.rawValue)"
        let (pipelineSlot, librarySlot) = lock.withLock { () -> (Slot<any MTLComputePipelineState>, Slot<any MTLLibrary>) in
            let pipelineSlot = pipelines[key] ?? Slot()
            pipelines[key] = pipelineSlot
            let librarySlot = libraries[device.registryID] ?? Slot()
            libraries[device.registryID] = librarySlot
            return (pipelineSlot, librarySlot)
        }
        pipelineSlot.lock.lock()
        defer { pipelineSlot.lock.unlock() }
        if let pipeline = pipelineSlot.value { return pipeline }
        let library = try Self.library(in: librarySlot, device: device)
        guard let entry = library.makeFunction(name: function.rawValue) else {
            throw CameraMetalImageKernelError.compileFailed(function.rawValue)
        }
        let pipeline = try device.makeComputePipelineState(function: entry)
        pipelineSlot.value = pipeline
        return pipeline
    }

    private static func library(in slot: Slot<any MTLLibrary>, device: any MTLDevice) throws -> any MTLLibrary {
        slot.lock.lock()
        defer { slot.lock.unlock() }
        if let library = slot.value { return library }
        let options = MTLCompileOptions()
        // Precise math keeps division and comparisons at the thresholds
        // deterministic across devices.
        options.mathMode = .safe
        let library: any MTLLibrary
        do {
            library = try device.makeLibrary(source: CameraMetalImageKernelSource.source, options: options)
        } catch {
            throw CameraMetalImageKernelError.compileFailed(String(describing: error))
        }
        slot.value = library
        return library
    }
}

enum CameraMetalImageKernelSource {
    static let source = """
    #include <metal_stdlib>
    using namespace metal;

    struct Geometry {
        float4 outputRegion;
        float4 inputRegion0;
        float4 inputRegion1;
        float4 inputRegion2;
        float4 parameters0;
        float4 parameters1;
        float4 flags;
    };

    // Working-space position of an output texel centre.
    static float2 outputPosition(constant Geometry& g, uint2 gid) {
        float4 r = g.outputRegion;
        float y = g.flags.x > 0.5 ? (r.y + r.w - float(gid.y) - 0.5) : (r.y + float(gid.y) + 0.5);
        return float2(r.x + float(gid.x) + 0.5, y);
    }

    // Continuous texel coordinate (texel centres at +0.5) of a working-space position.
    static float2 texelPosition(constant Geometry& g, float4 r, float2 p) {
        float y = g.flags.x > 0.5 ? (r.y + r.w - p.y) : (p.y - r.y);
        return float2(p.x - r.x, y);
    }

    static float4 readClear(texture2d<float, access::read> t, int2 c) {
        if (c.x < 0 || c.y < 0 || c.x >= int(t.get_width()) || c.y >= int(t.get_height())) {
            return float4(0.0);
        }
        return t.read(uint2(c));
    }

    // Unclamped inputs: outside the texture is outside the image, i.e. clear.
    static float4 readClearAt(constant Geometry& g, texture2d<float, access::read> t, float4 r, float2 p) {
        return readClear(t, int2(floor(texelPosition(g, r, p))));
    }

    static float4 readEdge(texture2d<float, access::read> t, int2 c) {
        int2 limit = int2(int(t.get_width()) - 1, int(t.get_height()) - 1);
        return t.read(uint2(clamp(c, int2(0), limit)));
    }

    // Clamped inputs: Core Image may hand a `clampedToExtent()` image over as
    // its finite region only, so reads beyond the texture repeat the edge.
    static float4 readEdgeAt(constant Geometry& g, texture2d<float, access::read> t, float4 r, float2 p) {
        return readEdge(t, int2(floor(texelPosition(g, r, p))));
    }

    // Bilinear sample with clamp-to-edge addressing.
    static float4 bilinearEdge(texture2d<float, access::read> t, float2 texel) {
        float2 u = texel - 0.5;
        float2 base = floor(u);
        float2 f = u - base;
        int2 i = int2(base);
        float4 a = readEdge(t, i);
        float4 b = readEdge(t, i + int2(1, 0));
        float4 c = readEdge(t, i + int2(0, 1));
        float4 d = readEdge(t, i + int2(1, 1));
        return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
    }

    kernel void radialUndistort(
        texture2d<float, access::read> image [[texture(0)]],
        texture2d<float, access::write> destination [[texture(8)]],
        constant Geometry& g [[buffer(0)]],
        uint2 gid [[thread_position_in_grid]]
    ) {
        if (gid.x >= destination.get_width() || gid.y >= destination.get_height()) { return; }
        float2 center = g.parameters0.xy;
        float radius = g.parameters0.z;
        float4 coefficients = g.parameters1;
        float2 normalized = (outputPosition(g, gid) - center) / radius;
        float radiusSquared = dot(normalized, normalized);
        float radiusFourth = radiusSquared * radiusSquared;
        float factor = 1.0
            + coefficients.x * radiusSquared
            + coefficients.y * radiusFourth
            + coefficients.z * radiusFourth * radiusSquared;
        float2 source = center + normalized * radius * factor;
        destination.write(bilinearEdge(image, texelPosition(g, g.inputRegion0, source)), gid);
    }

    // MERGEAUTO1119: sample the picture at p + d(p), d read from the second texture (same pixel grid).
    kernel void displacementWarp(
        texture2d<float, access::read> image [[texture(0)]],
        texture2d<float, access::read> displacement [[texture(1)]],
        texture2d<float, access::write> destination [[texture(8)]],
        constant Geometry& g [[buffer(0)]],
        uint2 gid [[thread_position_in_grid]]
    ) {
        if (gid.x >= destination.get_width() || gid.y >= destination.get_height()) { return; }
        float2 p = outputPosition(g, gid);
        float2 d = readEdgeAt(g, displacement, g.inputRegion1, p).xy;
        destination.write(bilinearEdge(image, texelPosition(g, g.inputRegion0, p + d)), gid);
    }

    kernel void edgeAwareSpatial(
        texture2d<float, access::read> image [[texture(0)]],
        texture2d<float, access::write> destination [[texture(8)]],
        constant Geometry& g [[buffer(0)]],
        uint2 gid [[thread_position_in_grid]]
    ) {
        if (gid.x >= destination.get_width() || gid.y >= destination.get_height()) { return; }
        float2 p = outputPosition(g, gid);
        float4 r = g.inputRegion0;
        float strength = g.parameters0.x;
        float edgeScale = max(g.parameters0.y, 0.001);
        const float3 lumaWeights = float3(0.2126, 0.7152, 0.0722);
        float4 center = readEdgeAt(g, image, r, p);
        float centerLuma = dot(center.rgb, lumaWeights);
        float3 sum = center.rgb;
        float total = 1.0;
        for (int dy = -1; dy <= 1; dy++) {
            for (int dx = -1; dx <= 1; dx++) {
                if (dx == 0 && dy == 0) { continue; }
                float4 n = readEdgeAt(g, image, r, p + float2(dx, dy));
                float w = 1.0 / (1.0 + abs(dot(n.rgb, lumaWeights) - centerLuma) / edgeScale);
                sum += n.rgb * w;
                total += w;
            }
        }
        float3 average = sum / total;
        destination.write(float4(mix(center.rgb, average, min(max(strength, 0.0), 1.0)), center.a), gid);
    }

    kernel void confidenceTemporal(
        texture2d<float, access::read> current [[texture(0)]],
        texture2d<float, access::read> candidate [[texture(1)]],
        texture2d<float, access::write> destination [[texture(8)]],
        constant Geometry& g [[buffer(0)]],
        uint2 gid [[thread_position_in_grid]]
    ) {
        if (gid.x >= destination.get_width() || gid.y >= destination.get_height()) { return; }
        float2 p = outputPosition(g, gid);
        float4 currentPixel = readEdgeAt(g, current, g.inputRegion0, p);
        float4 candidatePixel = readEdgeAt(g, candidate, g.inputRegion1, p);
        float strength = g.parameters0.x;
        float confidence = g.parameters0.y;
        float ghostThreshold = g.parameters0.z;
        float residual = dot(abs(candidatePixel.rgb - currentPixel.rgb), float3(0.2126, 0.7152, 0.0722));
        float agreement = 1.0 - min(1.0, residual / max(ghostThreshold, 0.001));
        float weight = min(max(strength * confidence * agreement, 0.0), 0.5);
        destination.write(float4(mix(currentPixel.rgb, candidatePixel.rgb, weight), currentPixel.a), gid);
    }

    kernel void portraitMaskEndpoints(
        texture2d<float, access::read> mask [[texture(0)]],
        texture2d<float, access::write> destination [[texture(8)]],
        constant Geometry& g [[buffer(0)]],
        uint2 gid [[thread_position_in_grid]]
    ) {
        if (gid.x >= destination.get_width() || gid.y >= destination.get_height()) { return; }
        float value = clamp(readClearAt(g, mask, g.inputRegion0, outputPosition(g, gid)).r, 0.0, 1.0);
        if (value < 0.001) { value = 0.0; }
        if (value > 0.999) { value = 1.0; }
        destination.write(float4(value, value, value, 1.0), gid);
    }

    kernel void portraitBackgroundNormalize(
        texture2d<float, access::read> weighted [[texture(0)]],
        texture2d<float, access::read> coverage [[texture(1)]],
        texture2d<float, access::read> original [[texture(2)]],
        texture2d<float, access::write> destination [[texture(8)]],
        constant Geometry& g [[buffer(0)]],
        uint2 gid [[thread_position_in_grid]]
    ) {
        if (gid.x >= destination.get_width() || gid.y >= destination.get_height()) { return; }
        float2 p = outputPosition(g, gid);
        float4 originalPixel = readClearAt(g, original, g.inputRegion2, p);
        float coverageValue = readClearAt(g, coverage, g.inputRegion1, p).r;
        if (coverageValue <= 0.0001) {
            destination.write(originalPixel, gid);
            return;
        }
        float3 weightedRGB = readClearAt(g, weighted, g.inputRegion0, p).rgb;
        destination.write(float4(weightedRGB / coverageValue, originalPixel.a), gid);
    }
    """
}
