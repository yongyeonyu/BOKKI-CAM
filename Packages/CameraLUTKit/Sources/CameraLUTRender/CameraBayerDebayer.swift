import CoreGraphics
import CoreImage
import CoreVideo
import Foundation
import ImageIO
import Metal

/// BAYERZERO1121: which develop path turns a RAW file into a linear image.
public enum RawDevelopEngine: String, CaseIterable, Codable, Sendable {
    /// Apple's `CIRAWFilter`: fast, reads every RAW the system supports, applies lens correction
    /// and noise reduction. Used for previews and as the fallback.
    case appleCIRAW
    /// The app's own Metal demosaic and highlight rolloff: no Apple colour rendering, no local
    /// tone mapping, no sharpening. Bayer DNG only.
    case bokkiMetalZero
}

/// What the Metal develop does after the demosaic.
public struct BayerDevelopSettings: Equatable, Sendable {
    /// Exposure in EV, applied in linear light before the rolloff.
    public var exposureEV: Float
    /// Film highlight rolloff, 0 (none) ... 1 (the shoulder starts at half of white).
    public var highlightRolloff: Float

    public init(exposureEV: Float = 0, highlightRolloff: Float = 0.5) {
        self.exposureEV = exposureEV.isFinite ? min(max(exposureEV, -8), 8) : 0
        self.highlightRolloff = CameraFilmRolloff.clampedStrength(highlightRolloff)
    }

    public static let standard = BayerDevelopSettings()
}

/// BAYERZERO1121: develops a Bayer mosaic on the GPU. Black level and white level normalisation,
/// Malvar-He-Cutler 5 x 5 demosaic, as-shot white balance, camera matrix to linear sRGB, exposure
/// and the film highlight rolloff run in one compute pass into a 16-bit float image.
public final class CameraBayerDebayer: @unchecked Sendable {
    /// One instance for the system's default GPU; nil where Metal is not available.
    public static let shared = CameraBayerDebayer()

    private let device: MTLDevice
    private let queue: MTLCommandQueue
    private let pipeline: MTLComputePipelineState
    private let textureCache: CVMetalTextureCache

    public init?(device: MTLDevice? = MTLCreateSystemDefaultDevice()) {
        guard let device, let queue = device.makeCommandQueue(),
              let library = try? device.makeLibrary(source: Self.source, options: nil),
              let function = library.makeFunction(name: "bayerDebayerKernel"),
              let pipeline = try? device.makeComputePipelineState(function: function) else { return nil }
        var cache: CVMetalTextureCache?
        guard CVMetalTextureCacheCreate(kCFAllocatorDefault, nil, device, nil, &cache) == kCVReturnSuccess,
              let cache else { return nil }
        self.device = device
        self.queue = queue
        self.pipeline = pipeline
        textureCache = cache
    }

    /// The developed image in extended linear sRGB, cropped to the file's default crop and turned
    /// upright. Feed it to the look chain (`CameraLUTSensorAdaptation` → cube → `CameraLUTFinish`).
    /// BAYERTILE1124 (user decision): a frame above `tiledPixelThreshold` (48 MP) is developed tile by tile as Core
    /// Image asks for it, so the whole 64-bit frame (about 384 MB at 48 MP) never exists at once. `tiled` forces it.
    public func linearImage(from raw: BayerRawImage, settings: BayerDevelopSettings = .standard,
                            tiled: Bool? = nil) -> CIImage? {
        guard let space = CGColorSpace(name: CGColorSpace.extendedLinearSRGB) else { return nil }
        let pixels = raw.metadata.width * raw.metadata.height
        var image: CIImage
        if tiled ?? (pixels > Self.tiledPixelThreshold) {
            guard let tiles = tiledImage(from: raw, settings: settings, colorSpace: space) else { return nil }
            image = tiles
        } else {
            guard let buffer = developedPixelBuffer(from: raw, settings: settings) else { return nil }
            image = CIImage(cvPixelBuffer: buffer, options: [.colorSpace: space])
        }
        if let crop = raw.metadata.defaultCrop {
            // Core Image counts rows from the bottom.
            let flipped = CGRect(
                x: crop.minX, y: CGFloat(raw.metadata.height) - crop.maxY, width: crop.width, height: crop.height)
            image = image.cropped(to: flipped)
                .transformed(by: CGAffineTransform(translationX: -flipped.minX, y: -flipped.minY))
        }
        if let orientation = CGImagePropertyOrientation(rawValue: UInt32(raw.metadata.orientation)), orientation != .up {
            image = image.oriented(orientation)
            image = image.transformed(by: CGAffineTransform(translationX: -image.extent.minX, y: -image.extent.minY))
        }
        return image
    }

    /// BAYERTILE1124: above this many photosites (24 MP frames stay whole) the develop is tiled.
    public static let tiledPixelThreshold = 30_000_000
    /// The side of one developed tile, in pixels (8 MB of half float each).
    public static let tileSide = 1024

    /// BAYERTILE1124: the frame as a Core Image provider image; each tile is one compute pass over its rectangle (the
    /// 5 x 5 filter reads the shared mosaic around it, so tile edges match the whole-frame develop exactly).
    func tiledImage(from raw: BayerRawImage, settings: BayerDevelopSettings, colorSpace: CGColorSpace,
                    tileSide: Int = CameraBayerDebayer.tileSide) -> CIImage? {
        let width = raw.metadata.width, height = raw.metadata.height
        guard width >= 4, height >= 4, width <= 16384, height <= 16384, let input = mosaicTexture(raw) else { return nil }
        let provider = BayerTileProvider(
            device: device, queue: queue, pipeline: pipeline, input: input,
            parameters: Parameters(metadata: raw.metadata, settings: settings))
        return CIImage(imageProvider: provider, size: width, height, format: .RGBAh, colorSpace: colorSpace,
                       options: [.providerTileSize: [tileSide, tileSide]])
    }

    private func mosaicTexture(_ raw: BayerRawImage) -> MTLTexture? {
        let width = raw.metadata.width, height = raw.metadata.height
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .r16Uint, width: width, height: height, mipmapped: false)
        descriptor.usage = .shaderRead
        guard let input = device.makeTexture(descriptor: descriptor) else { return nil }
        raw.samples.withUnsafeBytes { bytes in
            guard let base = bytes.baseAddress else { return }
            input.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: base,
                          bytesPerRow: width * MemoryLayout<UInt16>.stride)
        }
        return input
    }

    /// The whole sensor frame as 64-bit RGBA half float (linear sRGB primaries), not cropped or turned.
    public func developedPixelBuffer(from raw: BayerRawImage, settings: BayerDevelopSettings = .standard)
        -> CVPixelBuffer? {
        let metadata = raw.metadata
        let width = metadata.width, height = metadata.height
        // The 5 x 5 filter mirrors at the border, which needs at least 4 photosites each way.
        guard width >= 4, height >= 4, width <= 16384, height <= 16384 else { return nil }

        guard let input = mosaicTexture(raw) else { return nil }

        var buffer: CVPixelBuffer?
        let attributes: [CFString: Any] = [
            kCVPixelBufferMetalCompatibilityKey: true,
            kCVPixelBufferIOSurfacePropertiesKey: [String: Any]()
        ]
        guard CVPixelBufferCreate(
            kCFAllocatorDefault, width, height, kCVPixelFormatType_64RGBAHalf, attributes as CFDictionary, &buffer
        ) == kCVReturnSuccess, let buffer else { return nil }
        var wrapped: CVMetalTexture?
        guard CVMetalTextureCacheCreateTextureFromImage(
            kCFAllocatorDefault, textureCache, buffer, nil, .rgba16Float, width, height, 0, &wrapped
        ) == kCVReturnSuccess, let wrapped, let output = CVMetalTextureGetTexture(wrapped) else { return nil }

        var parameters = Parameters(metadata: metadata, settings: settings)
        guard let commands = queue.makeCommandBuffer(), let encoder = commands.makeComputeCommandEncoder() else {
            return nil
        }
        encoder.setComputePipelineState(pipeline)
        encoder.setTexture(input, index: 0)
        encoder.setTexture(output, index: 1)
        encoder.setBytes(&parameters, length: MemoryLayout<Parameters>.stride, index: 0)
        let group = MTLSize(width: 16, height: 16, depth: 1)
        encoder.dispatchThreadgroups(
            MTLSize(width: (width + 15) / 16, height: (height + 15) / 16, depth: 1), threadsPerThreadgroup: group)
        encoder.endEncoding()
        commands.commit()
        commands.waitUntilCompleted()
        guard commands.status == .completed else { return nil }
        return buffer
    }

    /// Matches `Params` in the shader: nine 16-byte vectors.
    fileprivate struct Parameters {
        var black: SIMD4<Float>
        var scale: SIMD4<Float>
        var gains: SIMD4<Float>
        var row0: SIMD4<Float>
        var row1: SIMD4<Float>
        var row2: SIMD4<Float>
        var colors: SIMD4<Int32>
        /// x: linear exposure gain, y: rolloff strength.
        var tone: SIMD4<Float>
        /// BAYERTILE1124: xy the photosite the destination's first pixel develops (0 for the whole frame).
        var origin = SIMD4<Int32>.zero

        init(metadata: BayerRawMetadata, settings: BayerDevelopSettings) {
            func vector(_ values: [Double]) -> SIMD4<Float> {
                SIMD4(Float(values[0]), Float(values[1]), Float(values[2]), values.count > 3 ? Float(values[3]) : 0)
            }
            black = vector(metadata.blackLevel)
            scale = vector(metadata.normalizationScale)
            gains = vector(metadata.whiteBalanceGains)
            let matrix = metadata.cameraToLinearSRGB
            row0 = vector(Array(matrix[0..<3]))
            row1 = vector(Array(matrix[3..<6]))
            row2 = vector(Array(matrix[6..<9]))
            let pattern = metadata.cfaPattern.colors.map { Int32($0) }
            colors = SIMD4(pattern[0], pattern[1], pattern[2], pattern[3])
            tone = SIMD4(Float(pow(2, Double(settings.exposureEV))), settings.highlightRolloff, 0, 0)
        }
    }

    private static let source = """
    #include <metal_stdlib>
    using namespace metal;

    struct Params {
        float4 black;
        float4 scale;
        float4 gains;
        float4 row0;
        float4 row1;
        float4 row2;
        int4 colors;
        float4 tone;
        int4 origin;
    };

    // (raw - black) / (white - black) of the photosite at p. The border is mirrored about the edge
    // photosite, which keeps the colour of the position.
    static inline float bayerSample(texture2d<ushort, access::read> source, int2 p, int2 size, constant Params &u) {
        if (p.x < 0) { p.x = -p.x; }
        if (p.y < 0) { p.y = -p.y; }
        if (p.x >= size.x) { p.x = 2 * (size.x - 1) - p.x; }
        if (p.y >= size.y) { p.y = 2 * (size.y - 1) - p.y; }
        p = clamp(p, int2(0), size - 1);
        int slot = (p.y & 1) * 2 + (p.x & 1);
        float value = (float(source.read(uint2(p)).r) - u.black[slot]) * u.scale[slot];
        return clamp(value, 0.0f, 1.0f);
    }

    // Film shoulder: identity below the knee, then an exponential approach to white.
    static inline float filmRolloff(float x, float strength) {
        float knee = mix(1.0f, 0.5f, strength);
        float range = 1.0f - knee;
        if (range <= 0.0001f || x <= knee) { return x; }
        return knee + range * (1.0f - exp(-(x - knee) / range));
    }

    kernel void bayerDebayerKernel(texture2d<ushort, access::read> source [[texture(0)]],
                                   texture2d<float, access::write> destination [[texture(1)]],
                                   constant Params &u [[buffer(0)]],
                                   uint2 gid [[thread_position_in_grid]]) {
        int2 size = int2(source.get_width(), source.get_height());
        if (gid.x >= destination.get_width() || gid.y >= destination.get_height()) { return; }
        int2 p = int2(gid) + u.origin.xy;
        if (p.x >= size.x || p.y >= size.y) { return; }

        float c = bayerSample(source, p, size, u);
        float n = bayerSample(source, p + int2(0, -1), size, u);
        float s = bayerSample(source, p + int2(0, 1), size, u);
        float w = bayerSample(source, p + int2(-1, 0), size, u);
        float e = bayerSample(source, p + int2(1, 0), size, u);
        float n2 = bayerSample(source, p + int2(0, -2), size, u);
        float s2 = bayerSample(source, p + int2(0, 2), size, u);
        float w2 = bayerSample(source, p + int2(-2, 0), size, u);
        float e2 = bayerSample(source, p + int2(2, 0), size, u);
        float diagonal = bayerSample(source, p + int2(-1, -1), size, u) + bayerSample(source, p + int2(1, -1), size, u)
            + bayerSample(source, p + int2(-1, 1), size, u) + bayerSample(source, p + int2(1, 1), size, u);

        int color = u.colors[(p.y & 1) * 2 + (p.x & 1)];
        float3 rgb;
        if (color == 1) {
            // Green photosite: one of red and blue lies left and right, the other above and below.
            float along = (5.0f * c + 4.0f * (w + e) - (w2 + e2) - diagonal + 0.5f * (n2 + s2)) / 8.0f;
            float across = (5.0f * c + 4.0f * (n + s) - (n2 + s2) - diagonal + 0.5f * (w2 + e2)) / 8.0f;
            int beside = u.colors[(p.y & 1) * 2 + ((p.x + 1) & 1)];
            rgb = beside == 0 ? float3(along, c, across) : float3(across, c, along);
        } else {
            float green = (4.0f * c + 2.0f * (n + s + w + e) - (n2 + s2 + w2 + e2)) / 8.0f;
            float other = (6.0f * c + 2.0f * diagonal - 1.5f * (n2 + s2 + w2 + e2)) / 8.0f;
            rgb = color == 0 ? float3(c, green, other) : float3(other, green, c);
        }
        rgb = clamp(rgb, 0.0f, 1.0f);

        // White balance; a channel the sensor clipped stays at white, so blown areas stay neutral.
        rgb = min(rgb * u.gains.rgb, float3(1.0f));
        rgb = float3(dot(u.row0.rgb, rgb), dot(u.row1.rgb, rgb), dot(u.row2.rgb, rgb));
        rgb *= u.tone.x;
        rgb = float3(filmRolloff(rgb.r, u.tone.y), filmRolloff(rgb.g, u.tone.y), filmRolloff(rgb.b, u.tone.y));
        if (any(isnan(rgb)) || any(isinf(rgb))) { rgb = float3(0.0f); }
        destination.write(float4(rgb, 1.0f), gid);
    }
    """
}

/// BAYERTILE1124: develops the rectangles Core Image asks for. Core Image may ask from several threads; one pass runs
/// at a time, and each tile's texture is freed as soon as its bytes are copied out.
private final class BayerTileProvider: NSObject, @unchecked Sendable {
    private let device: MTLDevice
    private let queue: MTLCommandQueue
    private let pipeline: MTLComputePipelineState
    private let input: MTLTexture
    private let parameters: CameraBayerDebayer.Parameters
    private let lock = NSLock()

    init(device: MTLDevice, queue: MTLCommandQueue, pipeline: MTLComputePipelineState, input: MTLTexture,
         parameters: CameraBayerDebayer.Parameters) {
        self.device = device
        self.queue = queue
        self.pipeline = pipeline
        self.input = input
        self.parameters = parameters
    }

    override func provideImageData(_ data: UnsafeMutableRawPointer, bytesPerRow rowbytes: Int, origin x: Int, _ y: Int,
                                size width: Int, _ height: Int, userInfo info: Any?) {
        lock.lock()
        defer { lock.unlock() }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba16Float, width: width, height: height, mipmapped: false)
        descriptor.usage = .shaderWrite
        descriptor.storageMode = .shared
        var parameters = parameters
        parameters.origin = SIMD4(Int32(x), Int32(y), 0, 0)
        guard width > 0, height > 0, let output = device.makeTexture(descriptor: descriptor),
              let commands = queue.makeCommandBuffer(), let encoder = commands.makeComputeCommandEncoder() else {
            memset(data, 0, rowbytes * height)
            return
        }
        encoder.setComputePipelineState(pipeline)
        encoder.setTexture(input, index: 0)
        encoder.setTexture(output, index: 1)
        encoder.setBytes(&parameters, length: MemoryLayout<CameraBayerDebayer.Parameters>.stride, index: 0)
        encoder.dispatchThreadgroups(
            MTLSize(width: (width + 15) / 16, height: (height + 15) / 16, depth: 1),
            threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
        encoder.endEncoding()
        commands.commit()
        commands.waitUntilCompleted()
        guard commands.status == .completed else {
            memset(data, 0, rowbytes * height)
            return
        }
        output.getBytes(data, bytesPerRow: rowbytes, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
    }
}

/// BAYERZERO1121: the film highlight shoulder of the Metal develop, as a number and as a Core Image
/// step for images that did not come through the Metal kernel (the `CIRAWFilter` path).
public enum CameraFilmRolloff {
    public static func clampedStrength(_ strength: Float) -> Float {
        strength.isFinite ? min(max(strength, 0), 1) : 0
    }

    /// Linear in, linear out. Identity below the knee and at strength 0; never reaches above 1
    /// once the strength is above 0.
    public static func value(_ x: Double, strength: Float) -> Double {
        let knee = 1 - 0.5 * Double(clampedStrength(strength))
        let range = 1 - knee
        guard x.isFinite else { return 0 }
        guard range > 0.0001, x > knee else { return x }
        return knee + range * (1 - exp(-(x - knee) / range))
    }

    private static let kernel = try? CIColorKernel(source: """
    kernel vec4 filmRolloff(__sample s, float knee) {
        float range = 1.0 - knee;
        vec3 over = max(s.rgb - vec3(knee), vec3(0.0));
        vec3 rolled = vec3(knee) + range * (vec3(1.0) - exp(-over / range));
        vec3 rgb = vec3(s.r > knee ? rolled.r : s.r, s.g > knee ? rolled.g : s.g, s.b > knee ? rolled.b : s.b);
        return vec4(rgb, s.a);
    }
    """)

    /// The same shoulder for a linear image. Returns the input at strength 0.
    public static func apply(to image: CIImage, strength: Float) -> CIImage {
        let knee = 1 - 0.5 * clampedStrength(strength)
        guard 1 - knee > 0.0001, let kernel,
              let space = CGColorSpace(name: CGColorSpace.extendedLinearSRGB),
              let linear = image.matchedFromWorkingSpace(to: space),
              let rolled = kernel.apply(extent: image.extent, arguments: [linear, knee]),
              let back = rolled.matchedToWorkingSpace(from: space) else { return image }
        return back
    }
}
