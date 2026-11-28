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
    /// The largest picture the one-pass chain draws at its own size: the work buffers are half-float RGBA (8 bytes a
    /// pixel). RELFIX1123: a larger one (24 and 48 MP stills) takes the processor's reduced path instead of being skipped.
    static let maximumPixels = 16_800_000

    let device: MTLDevice
    let queue: MTLCommandQueue
    let ciContext: CIContext
    /// RELFIX1123: a colour-managed context that writes its working values as they are. The reduced copy of the
    /// split path is rendered with it from a picture already matched to its own colour space, so the copy holds the
    /// same encoded values the full-size picture holds when a managed context draws the composite.
    let managedContext: CIContext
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
        managedContext = CIContext(mtlCommandQueue: queue, options: [.outputColorSpace: NSNull(), .cacheIntermediates: false])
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

    /// RELFIX1123: the pool key of a size, for `trim`.
    static func sizeKey(_ width: Int, _ height: Int) -> String { key(width, height) }

    /// RELFIX1123: drops the free scratch textures and the picture-buffer pools of these sizes (after a still: its
    /// sizes are not met again soon, and a 12 MP still left about 100 MB per pooled texture behind). Textures and
    /// buffers still in use are not touched; they go when their user lets go of them.
    func trim(sizes: Set<String>) {
        lock.lock()
        for size in sizes {
            freeTextures[size] = nil
            for prefix in ["in:", "out:"] {
                if let pool = bufferPools.removeValue(forKey: prefix + size) { CVPixelBufferPoolFlush(pool, .excessBuffers) }
            }
        }
        lock.unlock()
        flushTextureCache()
    }

    /// RELFIX1123: drops every free scratch texture and every picture-buffer pool (memory warning, end of a take).
    func purge() {
        lock.lock()
        freeTextures.removeAll()
        for pool in bufferPools.values { CVPixelBufferPoolFlush(pool, .excessBuffers) }
        // RELREVIEW1123: output pools are flushed but kept. A writer may still hold up to a dozen of their buffers;
        // a fresh pool would start its own allocation threshold and double the held memory during a warning.
        bufferPools = bufferPools.filter { $0.key.hasPrefix("out:") }
        seenSurfaces.removeAll()
        lock.unlock()
        flushTextureCache()
    }

    /// RELFIX1123: how many scratch textures and buffer pools are kept now (tests).
    var pooledCounts: (textures: Int, pools: Int) {
        lock.lock(); defer { lock.unlock() }
        return (freeTextures.values.reduce(0) { $0 + $1.count }, bufferPools.count)
    }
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
    /// RELFIX1123: every size this frame took a scratch texture of (a still trims them afterwards).
    private(set) var sizes = Set<String>()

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
        sizes.insert(CameraCinemaGPU.sizeKey(max(1, width), max(1, height)))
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
/// fails (no Metal, the pool is at its bound) the picture is returned as it came in.
///
/// RELFIX1123 (user: a 4K take must keep its resolution): when the picture is larger than `spatialLongEdge` (takes
/// set it), or larger than `CameraCinemaGPU.maximumPixels` (24 and 48 MP stills), only the layers that blur or spread
/// light and the time effects run on a reduced copy; the colour stage (print, bleach bypass) and the picture's own
/// detail stay at full size (`CameraCinemaCompositeKernel`, drawn lazily by whoever renders the result). Other
/// pictures take the one-pass chain above at their own size, as before.
///
/// Thread-safe: the stills processor is shared, so its report and settings are behind a lock and a frame's GPU work
/// runs under the temporal state's lock.
public final class CameraCinemaProcessor: @unchecked Sendable {
    /// The processor stills use; it has no earlier frames, so the two temporal effects are off.
    public static let stills = CameraCinemaProcessor(temporal: false)

    /// RELFIX1123: the long edge a still above `CameraCinemaGPU.maximumPixels` runs its layers at: the GPU memory of
    /// a 12 MP still, whatever the still's size.
    public static let largeStillLongEdge = 4032.0

    /// A processor for takes has frame memory; the stills one does not.
    public let isTemporal: Bool
    /// Whether the cinema-scope crop may change the picture's size (stills only: a take keeps its frame size).
    public var allowsCrop: Bool { !isTemporal }
    public let state = CameraCinemaTemporalState()

    private let lock = NSLock()
    private var storedLoad: CameraCinemaLoad
    private var storedSpatialLongEdge: Double?
    private var storedReport = CameraCinemaReport()
    /// The largest picture the one-pass chain draws at its own size (tests lower it).
    let pixelLimit: Int
    /// The layers' long edge for a picture above `pixelLimit` (tests lower it).
    let largePictureLongEdge: Double

    public var load: CameraCinemaLoad {
        get { lock.withLock { storedLoad } }
        set { lock.withLock { storedLoad = newValue } }
    }

    /// RELFIX1123: the longest edge the blur, glow, lens and time layers run at; a larger picture runs them on a
    /// reduced copy and keeps its colour stage and detail at full size. nil (stills) runs everything at full size up to
    /// `CameraCinemaGPU.maximumPixels`.
    public var spatialLongEdge: Double? {
        get { lock.withLock { storedSpatialLongEdge } }
        set { lock.withLock { storedSpatialLongEdge = newValue } }
    }

    /// What the last frame did, for diagnostics and tests.
    public var lastReport: CameraCinemaReport { lock.withLock { storedReport } }

    public convenience init(temporal: Bool = true, load: CameraCinemaLoad = .full) {
        self.init(temporal: temporal, load: load, pixelLimit: CameraCinemaGPU.maximumPixels,
                  largePictureLongEdge: Self.largeStillLongEdge)
    }

    init(temporal: Bool, load: CameraCinemaLoad, pixelLimit: Int, largePictureLongEdge: Double) {
        self.isTemporal = temporal
        storedLoad = load
        self.pixelLimit = pixelLimit
        self.largePictureLongEdge = largePictureLongEdge
    }

    public var isAvailable: Bool { CameraCinemaGPU.shared != nil }

    public func reset() { state.reset() }

    /// RELFIX1123: drops the cinema GPU pools (free scratch textures, picture-buffer pools, the texture cache). Call on a
    /// memory warning and when a take ends; the next frame builds what it needs again.
    public static func releaseGPUMemory() { CameraCinemaGPU.shared?.purge() }

    /// RELFIX1123: the reduced size the layers run at for a `width` x `height` picture, or nil when they run at the
    /// picture's own size. Never above `pixelLimit`, never below 8 pixels a side.
    static func layerSize(width: Int, height: Int, requestedLongEdge: Double?, pixelLimit: Int,
                          largePictureLongEdge: Double) -> (width: Int, height: Int)? {
        guard width > 0, height > 0 else { return nil }
        let long = Double(max(width, height))
        var edge: Double?
        if let requested = requestedLongEdge, requested.isFinite, requested >= 8, long > requested { edge = requested }
        if width * height > pixelLimit { edge = min(edge ?? largePictureLongEdge, largePictureLongEdge) }
        guard let edge else { return nil }
        let ratio = min(edge / long, (Double(pixelLimit) / Double(width * height)).squareRoot())
        let reduced = (max(8, Int((Double(width) * ratio).rounded(.down))), max(8, Int((Double(height) * ratio).rounded(.down))))
        return reduced.0 * reduced.1 <= pixelLimit ? reduced : nil
    }

    /// RELREVIEW1123: `untaggedSpace` is how a picture with no colour space is encoded. A still reaches the stack as a
    /// filter output inside a colour-managed context (no colour space, working-space values); passing sRGB there draws it
    /// like a tagged picture. nil keeps the raw reading (an unmanaged pipeline's values).
    public func process(_ image: CIImage, canvas: CGRect, stack rawStack: CameraCinemaStack,
                        untaggedSpace: CGColorSpace? = nil) -> CIImage {
        processWithReport(image, canvas: canvas, stack: rawStack, untaggedSpace: untaggedSpace).image
    }

    /// RELREVIEW1124: `process`, and what this very frame did. `lastReport` is whoever drew last on a shared processor
    /// (`stills`), so a caller that logs what happened to its own picture reads this instead. The same report is also
    /// stored as `lastReport` and handed to `CameraCinemaReportCapture` when one is open on this thread.
    public func processWithReport(_ image: CIImage, canvas: CGRect, stack rawStack: CameraCinemaStack,
                                  untaggedSpace: CGColorSpace? = nil) -> (image: CIImage, report: CameraCinemaReport) {
        var report = CameraCinemaReport()
        let result = draw(image, canvas: canvas, stack: rawStack, untaggedSpace: untaggedSpace, report: &report)
        CameraCinemaReportCapture.record(report)
        return (result, report)
    }

    private func draw(_ image: CIImage, canvas: CGRect, stack rawStack: CameraCinemaStack,
                      untaggedSpace: CGColorSpace?, report: inout CameraCinemaReport) -> CIImage {
        let (load, requestedLongEdge) = lock.withLock { (storedLoad, storedSpatialLongEdge) }
        let stack = rawStack.normalized
        let steps = stack.plan(load: load, temporal: isTemporal)
        report = CameraCinemaReport(steps: steps.map(\.rawValue), load: load)
        defer { let final = report; lock.withLock { storedReport = final } }
        // An effect that was skipped for load must not leave a stale frame behind.
        if load != .full || !isTemporal { state.reset() }
        let cropped = allowsCrop ? stack.anamorphic.cropRect(for: canvas) : nil
        func finish(_ result: CIImage) -> CIImage { cropped.map { result.cropped(to: $0) } ?? result }
        guard !steps.isEmpty, !canvas.isInfinite, !canvas.isNull else { return finish(image) }
        let width = Int(canvas.width.rounded(.down)), height = Int(canvas.height.rounded(.down))
        guard width >= 8, height >= 8, let gpu = CameraCinemaGPU.shared else {
            report.skipped = "unavailable"
            return finish(image)
        }
        // NEXT1128: a still with only colour steps needs no work buffers; the composite draws it, tiled by Core Image.
        // The one-pass chain holds three half-float pictures (about 290 MB at 12 MP), which Multi Photo's three
        // stills could not afford on a 4 GB phone.
        if !isTemporal, steps.allSatisfy(\.isColour) {
            return finish(processReduced(image, canvas: canvas, layer: (width, height), steps: steps, stack: stack,
                                         load: load, gpu: gpu, untaggedSpace: untaggedSpace, report: &report) ?? image)
        }
        if width * height > pixelLimit || requestedLongEdge.map({ Double(max(width, height)) > $0 }) == true {
            guard let layer = Self.layerSize(width: width, height: height, requestedLongEdge: requestedLongEdge,
                                             pixelLimit: pixelLimit, largePictureLongEdge: largePictureLongEdge) else {
                report.skipped = "unavailable"
                return finish(image)
            }
            report.layerLongEdge = max(layer.width, layer.height)
            return finish(processReduced(image, canvas: canvas, layer: layer, steps: steps, stack: stack, load: load,
                                         gpu: gpu, untaggedSpace: untaggedSpace, report: &report) ?? image)
        }
        guard let input = gpu.pictureBuffer(width: width, height: height, held: false),
              let output = gpu.pictureBuffer(width: width, height: height, held: true) else {
            report.skipped = "pool"
            return finish(image)
        }
        let source = image.cropped(to: canvas).transformed(by: CGAffineTransform(translationX: -canvas.minX, y: -canvas.minY))
        let pictureSpace = image.colorSpace ?? untaggedSpace
        if image.colorSpace == nil, let untaggedSpace {
            gpu.managedContext.render(source, to: input, bounds: CGRect(x: 0, y: 0, width: width, height: height),
                                      colorSpace: untaggedSpace)
        } else {
            gpu.ciContext.render(source, to: input, bounds: CGRect(x: 0, y: 0, width: width, height: height), colorSpace: nil)
        }
        guard let (inputTexture, inputKeep) = gpu.texture(for: input),
              let (outputTexture, outputKeep) = gpu.texture(for: output),
              let run = CameraCinemaRun(gpu: gpu, width: width, height: height, state: state) else {
            report.skipped = "texture"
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
        // RELFIX1123: a still's sizes are not met again soon; its scratch textures and pools go now.
        if !isTemporal { gpu.trim(sizes: run.sizes.union([CameraCinemaGPU.sizeKey(width, height)])) }
        guard ok else {
            report.skipped = "gpu"
            state.reset()
            return finish(image)
        }
        let tagged = pictureSpace.map { [CIImageOption.colorSpace: $0] } ?? [CIImageOption.colorSpace: NSNull()]
        let result = CIImage(cvPixelBuffer: output, options: tagged)
            .transformed(by: CGAffineTransform(translationX: canvas.minX, y: canvas.minY))
        // The buffer is a whole number of pixels; the canvas may not be, so the rest keeps the original.
        if CGFloat(width) == canvas.width, CGFloat(height) == canvas.height { return finish(result) }
        return finish(result.composited(over: image.cropped(to: canvas)).cropped(to: canvas))
    }

    /// RELFIX1123: the layers on a reduced copy, the colour stage and the detail at full size. The layers run now (one
    /// GPU wait at the reduced size); the full-size composite is a Core Image step drawn by whoever renders the result,
    /// so a take pays no extra wait for it. nil when it could not be drawn (`report.skipped` says why).
    private func processReduced(_ image: CIImage, canvas: CGRect, layer: (width: Int, height: Int), steps: [CameraCinemaStep],
                                stack: CameraCinemaStack, load: CameraCinemaLoad, gpu: CameraCinemaGPU,
                                untaggedSpace: CGColorSpace?, report: inout CameraCinemaReport) -> CIImage? {
        guard gpu.pipeline("cinemaComposite") != nil else { report.skipped = "pipeline"; return nil }
        let layerSteps = steps.filter { !$0.isColour }
        let space = image.colorSpace ?? untaggedSpace
        // The full-size picture in its own encoding, the values every kernel works on.
        var full = image.cropped(to: canvas)
        if let space {
            guard let matched = full.matchedFromWorkingSpace(to: space) else { report.skipped = "color"; return nil }
            full = matched
        }
        var plan = CameraCinemaCompositeKernel.Plan(canvas: canvas)
        if steps.contains(.print) {
            let value = stack.print
            plan.print = (Float(value.intensity), Float(value.splitTone * max(value.intensity, value.bleachBypass)),
                          Float(value.bleachBypass))
        }
        var inputs = [full]
        if !layerSteps.isEmpty {
            let (lw, lh) = layer
            guard let before = gpu.pictureBuffer(width: lw, height: lh, held: true),
                  let after = gpu.pictureBuffer(width: lw, height: lh, held: true) else {
                report.skipped = "pool"
                return nil
            }
            let reduced = full.transformed(by: CGAffineTransform(translationX: -canvas.minX, y: -canvas.minY))
                .transformed(by: CGAffineTransform(scaleX: CGFloat(lw) / canvas.width, y: CGFloat(lh) / canvas.height))
            (space == nil ? gpu.ciContext : gpu.managedContext)
                .render(reduced, to: before, bounds: CGRect(x: 0, y: 0, width: lw, height: lh), colorSpace: nil)
            guard let (beforeTexture, beforeKeep) = gpu.texture(for: before),
                  let (afterTexture, afterKeep) = gpu.texture(for: after),
                  let run = CameraCinemaRun(gpu: gpu, width: lw, height: lh, state: state) else {
                report.skipped = "texture"
                return nil
            }
            let lastReplacing = layerSteps.lastIndex(where: \.replacesPicture)
            let timeEffects = layerSteps.contains(.shutterAngle) || layerSteps.contains(.stepPrinting)
            var drewDiopter = false, drewLens = false
            let ok = state.withLock { () -> Bool in
                state.adopt(size: (lw, lh))
                var current = beforeTexture
                for (index, step) in layerSteps.enumerated() {
                    guard let target = run.fullTexture() else { break }
                    if step.encode(stack, run: run, source: current, destination: target, load: load) {
                        if current !== beforeTexture { run.release(current) }
                        current = target
                        if step == .splitDiopter { drewDiopter = true }
                        if step == .anamorphic { drewLens = true }
                    } else {
                        run.release(target)
                    }
                    // After the last layer that replaces the picture: how much full-size detail survives, in alpha.
                    if index == lastReplacing {
                        guard let keep = run.fullTexture() else { break }
                        run.dispatch("cinemaKeep", [beforeTexture, current, keep],
                                     Self.keepParameters(stack, timeEffects: timeEffects, diopter: drewDiopter, width: lw, height: lh))
                        if current !== beforeTexture { run.release(current) }
                        current = keep
                    }
                }
                run.copy(current, to: afterTexture)
                return run.finish()
            }
            withExtendedLifetime((beforeKeep, afterKeep)) {}
            if !isTemporal { gpu.trim(sizes: run.sizes.union([CameraCinemaGPU.sizeKey(lw, lh)])) }
            guard ok else {
                report.skipped = "gpu"
                state.reset()
                return nil
            }
            let raw: [CIImageOption: Any] = [.colorSpace: NSNull()]
            inputs.append(CIImage(cvPixelBuffer: after, options: raw))
            inputs.append(CIImage(cvPixelBuffer: before, options: raw))
            plan.layerSize = CGSize(width: lw, height: lh)
            plan.keepInAlpha = lastReplacing != nil
            if drewLens { plan.setLens(stack.anamorphic, load: load, aspect: Double(lw) / Double(lh)) }
        }
        guard var result = try? CameraCinemaCompositeKernel.apply(withExtent: canvas, inputs: inputs,
                                                                   arguments: plan.arguments) else {
            report.skipped = "kernel"
            return nil
        }
        if let space {
            guard let back = result.matchedToWorkingSpace(from: space) else { report.skipped = "color"; return nil }
            result = back
        }
        return result
    }

    /// RELFIX1123: `cinemaKeep`'s parameters. The diopter's weight is its own kernel's (`CameraSplitDiopter.encode`).
    static func keepParameters(_ stack: CameraCinemaStack, timeEffects: Bool, diopter: Bool, width: Int, height: Int) -> [Float] {
        var p: [Float] = [timeEffects ? 1 : 0, 0.008, 0.05, 0, 0, 0, 0, 0, 0, 0]
        if diopter {
            let value = stack.splitDiopter.normalized
            let short = Double(min(width, height))
            let angle = value.angleDegrees * .pi / 180
            p[3] = 1
            p[4] = Float(cos(angle)); p[5] = Float(sin(angle)); p[6] = Float(value.position)
            p[7] = Float(max(1, value.feather * short)); p[8] = Float(value.intensity)
            p[9] = value.blurredSide == .far ? 1 : -1
        }
        return p
    }
}

/// RELREVIEW1124: collects the reports of every cinema frame drawn on the calling thread while `body` runs. A still is
/// drawn synchronously on the thread that processes it, so what comes back belongs to that picture alone, whatever
/// other pictures are drawn on other threads in the meantime. Nesting is safe: each scope sees its own frames.
public enum CameraCinemaReportCapture {
    private final class Box { var reports: [CameraCinemaReport] = [] }
    private static let key = "CameraCinemaReportCapture.box"

    public static func capture<T>(_ body: () throws -> T) rethrows -> (value: T, reports: [CameraCinemaReport]) {
        let dictionary = Thread.current.threadDictionary
        let outer = dictionary[key]
        let box = Box()
        dictionary[key] = box
        defer { if let outer { dictionary[key] = outer } else { dictionary.removeObject(forKey: key) } }
        let value = try body()
        return (value, box.reports)
    }

    static func record(_ report: CameraCinemaReport) {
        (Thread.current.threadDictionary[key] as? Box)?.reports.append(report)
    }
}

/// CINEMA1122: what one frame did.
public struct CameraCinemaReport: Equatable, Sendable {
    public var steps: [String] = []
    public var load: CameraCinemaLoad = .full
    /// Why the frame went through untouched, when it did: "unavailable", "pool", "texture", "gpu", and for the reduced
    /// path (RELFIX1123) "pipeline", "color" or "kernel".
    public var skipped: String?
    /// RELFIX1123: the long edge the blur, glow, lens and time layers ran at when it was below the picture's own; nil
    /// when everything ran at full size.
    public var layerLongEdge: Int?

    public init(steps: [String] = [], load: CameraCinemaLoad = .full, skipped: String? = nil, layerLongEdge: Int? = nil) {
        self.steps = steps
        self.load = load
        self.skipped = skipped
        self.layerLongEdge = layerLongEdge
    }
}
