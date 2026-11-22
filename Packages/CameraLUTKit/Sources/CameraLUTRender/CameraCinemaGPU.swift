import CoreGraphics
import CoreImage
import CoreVideo
import Foundation
import IOSurface
import Metal

/// CINEMA1122: how much of the cinema stack a frame may spend. Follows the device's thermal state; the recording
/// never drops a frame for it, the heavy effects are only skipped or made cheaper.
public enum CameraCinemaLoad: Int, Comparable, Sendable, Codable {
    /// Everything on.
    case full = 0
    /// Thermal `serious`: step printing and shutter angle are off, wide blurs are capped.
    case reduced = 1
    /// Thermal `critical`: only the print (colour) stage and the framing guide are left; no blur at all.
    case minimal = 2

    public init(thermalState: ProcessInfo.ThermalState) {
        switch thermalState {
        case .serious: self = .reduced
        case .critical: self = .minimal
        default: self = .full
        }
    }

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }

    /// The widest blur (a fraction of the short side) a bloom-type effect may use at this load.
    var radiusCap: Double {
        switch self {
        case .full: 1
        case .reduced: 0.03
        case .minimal: 0
        }
    }
}

/// CINEMA1122: the one Metal setup the seven cinema techniques share: the library, pipeline states, a pool of
/// scratch textures and pools of picture buffers, so a frame after the first allocates nothing.
final class CameraCinemaGPU: @unchecked Sendable {
    /// nil where Metal (or the library) is not available.
    static let shared = CameraCinemaGPU()
    /// A picture larger than this is left alone: the work buffers are half-float RGBA (8 bytes a pixel).
    static let maximumPixels = 16_800_000

    let device: MTLDevice
    let queue: MTLCommandQueue
    let ciContext: CIContext
    private let library: MTLLibrary
    private let textureCache: CVMetalTextureCache
    private let lock = NSLock()
    private var pipelines: [String: MTLComputePipelineState] = [:]
    private var freeTextures: [String: [MTLTexture]] = [:]
    private var bufferPools: [String: CVPixelBufferPool] = [:]
    private var scratchCount = 0, bufferCount = 0
    private var seenSurfaces = Set<UInt32>()

    /// Allocations since start: scratch textures and picture buffers (a steady frame adds none).
    var allocationCounts: (textures: Int, buffers: Int) {
        lock.lock(); defer { lock.unlock() }
        return (scratchCount, bufferCount)
    }

    init?(device: MTLDevice? = MTLCreateSystemDefaultDevice()) {
        guard let device, let queue = device.makeCommandQueue(),
              let library = try? device.makeLibrary(source: CameraCinemaMetal.source, options: nil) else { return nil }
        var cache: CVMetalTextureCache?
        guard CVMetalTextureCacheCreate(kCFAllocatorDefault, nil, device, nil, &cache) == kCVReturnSuccess,
              let cache else { return nil }
        self.device = device
        self.queue = queue
        self.library = library
        textureCache = cache
        ciContext = CIContext(mtlCommandQueue: queue, options: [
            .workingColorSpace: NSNull(), .outputColorSpace: NSNull(), .cacheIntermediates: false])
    }

    func pipeline(_ name: String) -> MTLComputePipelineState? {
        lock.lock(); defer { lock.unlock() }
        if let cached = pipelines[name] { return cached }
        guard let function = library.makeFunction(name: name),
              let state = try? device.makeComputePipelineState(function: function) else { return nil }
        pipelines[name] = state
        return state
    }

    // MARK: Scratch textures

    private static func key(_ width: Int, _ height: Int) -> String { "\(width)x\(height)" }

    func takeTexture(width: Int, height: Int) -> MTLTexture? {
        let key = Self.key(width, height)
        lock.lock()
        if var list = freeTextures[key], let texture = list.popLast() {
            freeTextures[key] = list
            lock.unlock()
            return texture
        }
        scratchCount += 1
        lock.unlock()
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: width, height: height,
                                                                  mipmapped: false)
        descriptor.usage = [.shaderRead, .shaderWrite]
        descriptor.storageMode = .private
        return device.makeTexture(descriptor: descriptor)
    }

    func giveTexture(_ texture: MTLTexture) {
        let key = Self.key(texture.width, texture.height)
        lock.lock(); defer { lock.unlock() }
        var list = freeTextures[key] ?? []
        // Keep a few of each size; a change of size drops the old sizes' extras.
        if list.count < 6 { list.append(texture) }
        freeTextures[key] = list
        if freeTextures.count > 12, let stale = freeTextures.keys.first(where: { $0 != key }) { freeTextures[stale] = nil }
    }

    /// A texture the caller owns (for state that outlives one frame); not pooled.
    func makeStateTexture(width: Int, height: Int) -> MTLTexture? {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: width, height: height,
                                                                  mipmapped: false)
        descriptor.usage = [.shaderRead, .shaderWrite]
        descriptor.storageMode = .private
        lock.lock(); scratchCount += 1; lock.unlock()
        return device.makeTexture(descriptor: descriptor)
    }

    // MARK: Picture buffers (a CVPixelBufferPool per size, with an upper bound so a stall cannot grow memory)

    /// nil when the pool is at its bound: the caller leaves that frame unprocessed rather than waiting.
    /// `held` buffers are the ones a take's writer keeps for a few frames (the output); the input buffer lives for one
    /// call only. The bound is by memory (about 160 MB of held output, at least 4 frames, at most 12).
    func pictureBuffer(width: Int, height: Int, held: Bool) -> CVPixelBuffer? {
        let key = (held ? "out:" : "in:") + Self.key(width, height)
        let bound = held ? min(12, max(4, 160_000_000 / (width * height * 8))) : 3
        lock.lock()
        var pool = bufferPools[key]
        if pool == nil {
            let attributes: [CFString: Any] = [
                kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_64RGBAHalf,
                kCVPixelBufferWidthKey: width, kCVPixelBufferHeightKey: height,
                kCVPixelBufferMetalCompatibilityKey: true,
                kCVPixelBufferIOSurfacePropertiesKey: [String: Any]()
            ]
            var created: CVPixelBufferPool?
            CVPixelBufferPoolCreate(kCFAllocatorDefault, nil, attributes as CFDictionary, &created)
            pool = created
            if let created {
                if bufferPools.count >= 6 { bufferPools.removeAll() }
                bufferPools[key] = created
            }
        }
        lock.unlock()
        guard let pool else { return nil }
        var buffer: CVPixelBuffer?
        let aux: [CFString: Any] = [kCVPixelBufferPoolAllocationThresholdKey: bound]
        let status = CVPixelBufferPoolCreatePixelBufferWithAuxAttributes(kCFAllocatorDefault, pool, aux as CFDictionary, &buffer)
        guard status == kCVReturnSuccess, let buffer else { return nil }
        // A recycled buffer keeps its surface: only a surface not seen before is an allocation.
        if let surface = CVPixelBufferGetIOSurface(buffer)?.takeUnretainedValue() {
            let id = IOSurfaceGetID(surface)
            lock.lock()
            if seenSurfaces.insert(id).inserted { bufferCount += 1 }
            lock.unlock()
        }
        return buffer
    }

    func texture(for buffer: CVPixelBuffer) -> (MTLTexture, CVMetalTexture)? {
        var wrapped: CVMetalTexture?
        guard CVMetalTextureCacheCreateTextureFromImage(
            kCFAllocatorDefault, textureCache, buffer, nil, .rgba16Float,
            CVPixelBufferGetWidth(buffer), CVPixelBufferGetHeight(buffer), 0, &wrapped) == kCVReturnSuccess,
              let wrapped, let texture = CVMetalTextureGetTexture(wrapped) else { return nil }
        return (texture, wrapped)
    }

    func flushTextureCache() { CVMetalTextureCacheFlush(textureCache, 0) }
}

/// CINEMA1122: one frame's worth of GPU work: a command buffer, scratch textures taken from the pool and given
/// back when the frame is done (or earlier, when a pass no longer needs one).
final class CameraCinemaRun {
    let gpu: CameraCinemaGPU
    let width: Int
    let height: Int
    let state: CameraCinemaTemporalState
    private let commands: MTLCommandBuffer
    private var borrowed: [ObjectIdentifier: MTLTexture] = [:]
    private(set) var failed = false

    init?(gpu: CameraCinemaGPU, width: Int, height: Int, state: CameraCinemaTemporalState) {
        guard let commands = gpu.queue.makeCommandBuffer() else { return nil }
        self.gpu = gpu
        self.width = width
        self.height = height
        self.state = state
        self.commands = commands
    }

    func texture(_ width: Int, _ height: Int) -> MTLTexture? {
        guard let texture = gpu.takeTexture(width: max(1, width), height: max(1, height)) else { failed = true; return nil }
        borrowed[ObjectIdentifier(texture)] = texture
        return texture
    }

    func fullTexture() -> MTLTexture? { texture(width, height) }

    func release(_ texture: MTLTexture) {
        if borrowed.removeValue(forKey: ObjectIdentifier(texture)) != nil { gpu.giveTexture(texture) }
    }

    /// One compute pass over a grid the size of the last texture (the output).
    func dispatch(_ kernel: String, _ textures: [MTLTexture], _ params: [Float]) {
        guard !failed, let output = textures.last, let pipeline = gpu.pipeline(kernel),
              let encoder = commands.makeComputeCommandEncoder() else { failed = true; return }
        encoder.setComputePipelineState(pipeline)
        for (index, texture) in textures.enumerated() { encoder.setTexture(texture, index: index) }
        var values = params + [Float](repeating: 0, count: max(0, 16 - params.count))
        values.withUnsafeMutableBytes { encoder.setBytes($0.baseAddress!, length: $0.count, index: 0) }
        encoder.dispatchThreads(MTLSize(width: output.width, height: output.height, depth: 1),
                                threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
        encoder.endEncoding()
    }

    func copy(_ source: MTLTexture, to destination: MTLTexture) {
        guard !failed, source.width == destination.width, source.height == destination.height,
              let blit = commands.makeBlitCommandEncoder() else { failed = true; return }
        blit.copy(from: source, to: destination)
        blit.endEncoding()
    }

    /// The blurred copy of `source` (full size) that `sigmaX` and `sigmaY` (full-size pixels) ask for, built on a
    /// reduced copy: halved until the sigma is at most 6 texels, so a wide blur costs little. The result is at that
    /// reduced size; sample it with a linear sampler to bring it back. `mode`/`low`/`high` gate the highlights while
    /// the first reduction is made (`cinemaPrefilter`).
    func blurLayer(of source: MTLTexture, mode: Float, low: Float, high: Float, sigmaX: Double, sigmaY: Double) -> MTLTexture? {
        let widest = max(sigmaX, sigmaY, 1)
        let level = min(max(Int(ceil(log2(widest / 6))), 1), 4)
        var size = (source.width, source.height)
        var current: MTLTexture?
        for step in 1...level {
            size = (max(1, (size.0 + 1) / 2), max(1, (size.1 + 1) / 2))
            guard let next = texture(size.0, size.1) else { return nil }
            dispatch("cinemaPrefilter", [current ?? source, next], step == 1 ? [mode, low, high] : [0, 0, 0])
            if let current { release(current) }
            current = next
        }
        guard var blurred = current else { return nil }
        let scale = Double(1 << level)
        for axis in 0..<2 {
            let sigma = (axis == 0 ? sigmaX : sigmaY) / scale
            guard sigma >= 0.3, let target = texture(size.0, size.1) else { continue }
            dispatch("cinemaBlur", [blurred, target], axis == 0 ? [1, 0, Float(sigma)] : [0, 1, Float(sigma)])
            release(blurred)
            blurred = target
        }
        return blurred
    }

    /// Runs what was encoded; false when a pass could not be made or the GPU reported an error.
    func finish() -> Bool {
        commands.commit()
        commands.waitUntilCompleted()
        for texture in borrowed.values { gpu.giveTexture(texture) }
        borrowed.removeAll()
        return !failed && commands.status == .completed
    }
}

/// CINEMA1122: what a take remembers from frame to frame: the earlier frames of step printing and the earlier luma
/// of the shutter angle's flow. One per recording; `reset()` when the take starts, the size changes or the effect
/// was skipped (a stale frame must not be drawn as a trail).
public final class CameraCinemaTemporalState: @unchecked Sendable {
    private let lock = NSLock()
    /// Step printing: newest first; the first is the frame held on screen.
    var frames: [MTLTexture] = []
    var stepFrame = 0
    /// Shutter angle: the earlier frame's coarse luma.
    var previousLuma: MTLTexture?
    var frameSize = (0, 0)

    public init() {}

    public func reset() {
        lock.lock(); defer { lock.unlock() }
        frames.removeAll()
        stepFrame = 0
        previousLuma = nil
    }

    func withLock<T>(_ body: () -> T) -> T {
        lock.lock(); defer { lock.unlock() }
        return body()
    }

    /// Forgets everything when the frame size changes.
    func adopt(size: (Int, Int)) {
        if frameSize != size {
            frames.removeAll()
            stepFrame = 0
            previousLuma = nil
            frameSize = size
        }
    }
}

/// CINEMA1122: draws a `CameraCinemaStack` on pictures. Stills use `CameraCinemaStack.apply`; a take makes one
/// processor so the step printing and shutter angle have their earlier frames.
///
/// One GPU pass chain per frame: the picture is rendered once into a pooled half-float buffer, every active effect
/// runs on scratch textures, and the result comes back as a Core Image picture over a pooled buffer. If anything
/// fails (no Metal, the picture is too large, the pool is at its bound) the picture is returned as it came in.
public final class CameraCinemaProcessor: @unchecked Sendable {
    /// The processor stills use; it has no earlier frames, so the two temporal effects are off.
    public static let stills = CameraCinemaProcessor(temporal: false)

    public var load: CameraCinemaLoad
    /// A processor for takes has frame memory; the stills one does not.
    public let isTemporal: Bool
    /// Whether the cinema-scope crop may change the picture's size (stills only: a take keeps its frame size).
    public var allowsCrop: Bool { !isTemporal }
    public let state = CameraCinemaTemporalState()
    /// What the last frame did, for diagnostics and tests.
    public private(set) var lastReport = CameraCinemaReport()

    public init(temporal: Bool = true, load: CameraCinemaLoad = .full) {
        self.isTemporal = temporal
        self.load = load
    }

    public var isAvailable: Bool { CameraCinemaGPU.shared != nil }

    public func reset() { state.reset() }

    public func process(_ image: CIImage, canvas: CGRect, stack rawStack: CameraCinemaStack) -> CIImage {
        let stack = rawStack.normalized
        let steps = stack.plan(load: load, temporal: isTemporal)
        lastReport = CameraCinemaReport(steps: steps.map(\.rawValue), load: load)
        // An effect that was skipped for load must not leave a stale frame behind.
        if load != .full || !isTemporal { state.reset() }
        let cropped = allowsCrop ? stack.anamorphic.cropRect(for: canvas) : nil
        func finish(_ result: CIImage) -> CIImage { cropped.map { result.cropped(to: $0) } ?? result }
        guard !steps.isEmpty, !canvas.isInfinite, !canvas.isNull else { return finish(image) }
        let width = Int(canvas.width.rounded(.down)), height = Int(canvas.height.rounded(.down))
        guard width >= 8, height >= 8, width * height <= CameraCinemaGPU.maximumPixels,
              let gpu = CameraCinemaGPU.shared else {
            lastReport.skipped = "unavailable"
            return finish(image)
        }
        guard let input = gpu.pictureBuffer(width: width, height: height, held: false),
              let output = gpu.pictureBuffer(width: width, height: height, held: true) else {
            lastReport.skipped = "pool"
            return finish(image)
        }
        let source = image.cropped(to: canvas).transformed(by: CGAffineTransform(translationX: -canvas.minX, y: -canvas.minY))
        gpu.ciContext.render(source, to: input, bounds: CGRect(x: 0, y: 0, width: width, height: height), colorSpace: nil)
        guard let (inputTexture, inputKeep) = gpu.texture(for: input),
              let (outputTexture, outputKeep) = gpu.texture(for: output),
              let run = CameraCinemaRun(gpu: gpu, width: width, height: height, state: state) else {
            lastReport.skipped = "texture"
            return finish(image)
        }
        let ok = state.withLock { () -> Bool in
            state.adopt(size: (width, height))
            var current = inputTexture
            for step in steps {
                guard let target = run.fullTexture() else { break }
                if step.encode(stack, run: run, source: current, destination: target, load: load) {
                    if current !== inputTexture { run.release(current) }
                    current = target
                } else {
                    run.release(target)
                }
            }
            run.copy(current, to: outputTexture)
            return run.finish()
        }
        withExtendedLifetime((inputKeep, outputKeep, input)) {}
        guard ok else {
            lastReport.skipped = "gpu"
            state.reset()
            return finish(image)
        }
        let tagged = image.colorSpace.map { [CIImageOption.colorSpace: $0] } ?? [CIImageOption.colorSpace: NSNull()]
        let result = CIImage(cvPixelBuffer: output, options: tagged)
            .transformed(by: CGAffineTransform(translationX: canvas.minX, y: canvas.minY))
        // The buffer is a whole number of pixels; the canvas may not be, so the rest keeps the original.
        if CGFloat(width) == canvas.width, CGFloat(height) == canvas.height { return finish(result) }
        return finish(result.composited(over: image.cropped(to: canvas)).cropped(to: canvas))
    }
}

/// CINEMA1122: what one frame did.
public struct CameraCinemaReport: Equatable, Sendable {
    public var steps: [String] = []
    public var load: CameraCinemaLoad = .full
    /// Why the frame went through untouched, when it did: "unavailable", "pool", "texture" or "gpu".
    public var skipped: String?
}
