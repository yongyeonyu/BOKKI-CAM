import CoreVideo
import Foundation
import Metal
import CameraQualityRender

/// Direct Metal replacement for the Core Image horizon-lock render.
///
/// The correction is exactly one rotated sample per output pixel, but the Core
/// Image path rebuilt a filter graph, resolved a colour space and matched the
/// destination format on every frame. This draws once into the destination
/// texture instead, writing straight into the planes of the pooled output
/// buffer so the capture queue never round-trips through a filter graph.
///
/// It is intentionally opt-in. The Core Image path stays the default until this
/// has been verified on device, and every unsupported case below returns
/// `false` so the caller falls back rather than emitting a wrong frame.
final class HorizonLockMetalRenderer: @unchecked Sendable {

    /// The luma and, for bi-planar sources, the chroma plane of one buffer.
    private struct PlaneTextures {
        let luma: MTLTexture
        let chroma: MTLTexture?
        /// MODSW1015A: owners of `luma`/`chroma`; must outlive the GPU work.
        let holders: [CVMetalTexture]
    }

    /// Mirrors `HorizonLockUniforms` in HorizonLockShaders.metal. Declared as
    /// six scalars rather than two `float2` fields so the Swift and MSL
    /// layouts cannot disagree about vector alignment.
    private struct Uniforms {
        var srcWidth: Float
        var srcHeight: Float
        var dstWidth: Float
        var dstHeight: Float
        var cosine: Float
        var sine: Float
        var translationX: Float
        var translationY: Float
    }

    /// Tracks why the renderer did not engage, so a silent fallback is visible.
    enum FallbackReason: String {
        case noDevice
        case noCommandQueue
        case noTextureCache
        case missingShader
        case pipelineCreationFailed
        case unsupportedSourceFormat
        case unsupportedDestinationFormat
        case textureCreationFailed
        case commandBufferFailed
    }

    private let device: MTLDevice
    private let commandQueue: MTLCommandQueue
    private let textureCache: CVMetalTextureCache
    private let lumaPipeline: MTLRenderPipelineState
    private let chromaPipeline: MTLRenderPipelineState
    private let colorPipeline: MTLRenderPipelineState
    private let lock = NSLock()

    /// Reason for the most recent fallback, for diagnostics only.
    private(set) var lastFallbackReason: FallbackReason?

    /// Returns `nil` when Metal or any required piece is unavailable, in which
    /// case the caller must keep using the Core Image path.
    init?() {
        // HWPATH-H3: shared device and texture cache; the command queue stays this renderer's own.
        guard let resources = CameraGPUResources.shared,
              let queue = resources.makeCommandQueue(label: "HorizonLockMetalRenderer") else { return nil }
        let device = resources.device
        let textureCache = resources.textureCache

        guard let library = device.makeDefaultLibrary(),
              let vertex = library.makeFunction(name: "hzVertex"),
              let luma = library.makeFunction(name: "hzFragmentLuma"),
              let chroma = library.makeFunction(name: "hzFragmentChroma"),
              let color = library.makeFunction(name: "hzFragmentColor") else { return nil }

        func pipeline(fragment: MTLFunction, format: MTLPixelFormat) -> MTLRenderPipelineState? {
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = vertex
            descriptor.fragmentFunction = fragment
            descriptor.colorAttachments[0].pixelFormat = format
            return try? device.makeRenderPipelineState(descriptor: descriptor)
        }
        guard let lumaPipeline = pipeline(fragment: luma, format: .r8Unorm),
              let chromaPipeline = pipeline(fragment: chroma, format: .rg8Unorm),
              let colorPipeline = pipeline(fragment: color, format: .bgra8Unorm) else { return nil }

        self.device = device
        self.commandQueue = queue
        self.textureCache = textureCache
        self.lumaPipeline = lumaPipeline
        self.chromaPipeline = chromaPipeline
        self.colorPipeline = colorPipeline
    }

    deinit {
        CVMetalTextureCacheFlush(textureCache, 0)
    }

    /// Renders the corrected frame into `destination`.
    ///
    /// Returns `false` without touching the destination when anything is
    /// unsupported, so the caller can fall back to Core Image.
    func render(
        source: CVPixelBuffer,
        destination: CVPixelBuffer,
        rotationDegrees: Double,
        zoom: Double = 1,
        translationX: Double = 0,
        translationY: Double = 0
    ) -> Bool {
        guard GPUForegroundGate.allowsGPUWait else { return false }
        guard let sourceTextures = textures(from: source) else {
            lastFallbackReason = .unsupportedSourceFormat
            return false
        }
        guard let destinationTextures = textures(from: destination) else {
            lastFallbackReason = .unsupportedDestinationFormat
            return false
        }
        // Both buffers must have the same number of planes, otherwise the
        // single-plane and two-plane passes below would disagree.
        guard (sourceTextures.chroma == nil) == (destinationTextures.chroma == nil) else {
            lastFallbackReason = .unsupportedDestinationFormat
            return false
        }
        let radians = rotationDegrees * .pi / 180
        // HZFIX1029: the shader maps destination → source through this rotation matrix, so
        // dividing by the zoom samples a smaller (magnified) source region.
        let magnification = zoom.isFinite && zoom > 1 ? zoom : 1
        let cosine = Float(cos(radians) / magnification)
        let sine = Float(sin(radians) / magnification)
        let txLuma = Float(translationX)
        let tyLuma = Float(translationY)

        lock.lock()
        defer { lock.unlock() }
        // Untracked command buffer: this render reads one source texture and
        // writes one destination, both externally synchronised by the pool and
        // the waitUntilCompleted below, so Metal's automatic hazard tracking is
        // pure overhead here. Disabling it shaves per-frame CPU encode cost.
        let bufferDescriptor = MTLCommandBufferDescriptor()
        bufferDescriptor.retainedReferences = false
        guard let commandBuffer = commandQueue.makeCommandBuffer(descriptor: bufferDescriptor) else {
            lastFallbackReason = .commandBufferFailed
            return false
        }

        var allEncoded = true
        if let sourceChroma = sourceTextures.chroma, let destinationChroma = destinationTextures.chroma {
            allEncoded = encode(
                commandBuffer: commandBuffer,
                source: sourceTextures.luma,
                destination: destinationTextures.luma,
                pipeline: lumaPipeline,
                cosine: cosine,
                sine: sine,
                translationX: txLuma,
                translationY: tyLuma
            ) && allEncoded
            allEncoded = encode(
                commandBuffer: commandBuffer,
                source: sourceChroma,
                destination: destinationChroma,
                pipeline: chromaPipeline,
                cosine: cosine,
                sine: sine,
                // Chroma plane is half resolution, so its pixel offset is half.
                translationX: txLuma / 2,
                translationY: tyLuma / 2
            ) && allEncoded
        } else {
            allEncoded = encode(
                commandBuffer: commandBuffer,
                source: sourceTextures.luma,
                destination: destinationTextures.luma,
                pipeline: colorPipeline,
                cosine: cosine,
                sine: sine,
                translationX: txLuma,
                translationY: tyLuma
            ) && allEncoded
        }
        commandBuffer.commit()
        // The destination is handed to the preview and the writer as soon as
        // this returns, so the GPU work has to be complete. This is the same
        // synchronisation Core Image's render already imposed.
        let waitStart = ProcessInfo.processInfo.systemUptime
        commandBuffer.waitUntilCompleted()
        CameraPerformanceProbe.shared.recordCaptureRender(commandBuffer, waitStartedAt: waitStart)
        // The command buffer retains no references, so keep the CVMetalTextures alive
        // through the GPU wait above.
        withExtendedLifetime((sourceTextures.holders, destinationTextures.holders)) {}
        guard allEncoded, commandBuffer.status == .completed else {
            lastFallbackReason = .commandBufferFailed
            return false
        }
        lastFallbackReason = nil
        return true
    }

    private func encode(
        commandBuffer: MTLCommandBuffer,
        source: MTLTexture,
        destination: MTLTexture,
        pipeline: MTLRenderPipelineState,
        cosine: Float,
        sine: Float,
        translationX: Float,
        translationY: Float
    ) -> Bool {
        var uniforms = Uniforms(
            srcWidth: Float(source.width),
            srcHeight: Float(source.height),
            dstWidth: Float(destination.width),
            dstHeight: Float(destination.height),
            cosine: cosine,
            sine: sine,
            translationX: translationX,
            translationY: translationY
        )
        let descriptor = MTLRenderPassDescriptor()
        descriptor.colorAttachments[0].texture = destination
        // The triangle covers every destination pixel, so loading the previous
        // contents would only cost bandwidth.
        descriptor.colorAttachments[0].loadAction = .dontCare
        descriptor.colorAttachments[0].storeAction = .store
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: descriptor) else { return false }
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentBytes(
            &uniforms,
            length: MemoryLayout<Uniforms>.size,
            index: 0
        )
        encoder.setFragmentTexture(source, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        return true
    }

    private func textures(from buffer: CVPixelBuffer) -> PlaneTextures? {
        let pixelFormat = CVPixelBufferGetPixelFormatType(buffer)
        let width = CVPixelBufferGetWidth(buffer)
        let height = CVPixelBufferGetHeight(buffer)
        guard let luma = makeTexture(
            from: buffer,
            plane: 0,
            width: width,
            height: height,
            pixelFormat: pixelFormat
        ) else { return nil }
        guard CVPixelBufferGetPlaneCount(buffer) > 1 else {
            return PlaneTextures(luma: luma.texture, chroma: nil, holders: [luma.holder])
        }
        guard let chroma = makeTexture(
            from: buffer,
            plane: 1,
            width: width / 2,
            height: height / 2,
            pixelFormat: pixelFormat
        ) else { return nil }
        return PlaneTextures(luma: luma.texture, chroma: chroma.texture, holders: [luma.holder, chroma.holder])
    }

    private func makeTexture(
        from buffer: CVPixelBuffer,
        plane: Int,
        width: Int,
        height: Int,
        pixelFormat: OSType
    ) -> (texture: MTLTexture, holder: CVMetalTexture)? {
        let format: MTLPixelFormat
        switch pixelFormat {
        case kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
             kCVPixelFormatType_420YpCbCr8BiPlanarFullRange:
            format = plane == 0 ? .r8Unorm : .rg8Unorm
        case kCVPixelFormatType_32BGRA:
            format = .bgra8Unorm
        default:
            // 10-bit bi-planar is stored as 16-bit components, which these
            // 8-bit pipelines cannot address. Fall back to Core Image.
            return nil
        }
        var texture: CVMetalTexture?
        let status = CVMetalTextureCacheCreateTextureFromImage(
            kCFAllocatorDefault,
            textureCache,
            buffer,
            nil,
            format,
            width,
            height,
            plane,
            &texture
        )
        guard status == kCVReturnSuccess, let created = texture,
              let metalTexture = CVMetalTextureGetTexture(created) else { return nil }
        // MODSW1015A (HORIZON F1): CoreVideo requires the CVMetalTexture to stay
        // retained until the GPU has finished with the MTLTexture it vends.
        return (metalTexture, created)
    }
}
