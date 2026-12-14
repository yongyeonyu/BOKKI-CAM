import CameraLUTRender
import CameraMediaProcessing
import CameraQualityRender
import CoreImage
import CoreVideo
import Foundation
import Metal
import MetalPerformanceShaders

/// LIGHTVID1114 (user: Glow and Starlight on video, a lighter version that keeps the frame rate): draws the Light
/// effect on a take's frames on their way to the writer. The trails are built on a copy `workingShortSide` pixels on
/// its short side, from the numbers the photo effect uses (`CameraLightTrailPlan`), then laid on the full frame in the
/// two draws that write its planes. Shaders: LightTrailShaders.metal.
///
/// `render` returns false without promising anything about the destination when it cannot serve a frame; the caller
/// keeps the frame and counts it.
final class LiveLightTrailRenderer: @unchecked Sendable {
    /// Short side of the copy the trails are built on. The photo effect uses 1080; a third of that keeps the passes
    /// to a few milliseconds on iPhone 11 Pro, and a lamp smaller than a working pixel still counts by its area.
    static let workingShortSide = 360.0

    /// Mirrors `LightTrailUniforms` in LightTrailShaders.metal.
    private struct Uniforms {
        var ycc = SIMD4<Float>.zero
        var kRkB = SIMD2<Float>.zero
        var targetSize = SIMD2<Float>.zero
        var sourceTexel = SIMD2<Float>.zero
        var step = SIMD2<Float>.zero
        var attenuation: Float = 0
        var threshold: Float = 1
        var gain: Float = 0
        var peak: Float = 1
        var surroundCut: Float = 0
        var footprint: Float = 1
        var surroundEase: Float = 0
        /// LIGHT2_1120: rgb = the colour a tinted trail is painted in, w = tint (0 draws the plain trail).
        var paint = SIMD4<Float>.zero
    }

    /// Compiled once per process; a take should not pay for pipeline creation.
    private final class Pipelines: @unchecked Sendable {
        let extract, points, pass, passAdded, luma8, chroma8, luma16, chroma16: MTLRenderPipelineState
        let extractDisplay, display: MTLRenderPipelineState
        init?(device: MTLDevice) {
            guard let library = device.makeDefaultLibrary(),
                  let vertex = library.makeFunction(name: "lightTrailVertex") else { return nil }
            func make(_ name: String, _ format: MTLPixelFormat, added: Bool = false, screened: Bool = false) -> MTLRenderPipelineState? {
                guard let fragment = library.makeFunction(name: name) else { return nil }
                let descriptor = MTLRenderPipelineDescriptor()
                descriptor.vertexFunction = vertex
                descriptor.fragmentFunction = fragment
                descriptor.colorAttachments[0].pixelFormat = format
                if added {
                    // The last pass of each ray is summed into one texture.
                    descriptor.colorAttachments[0].isBlendingEnabled = true
                    descriptor.colorAttachments[0].sourceRGBBlendFactor = .one
                    descriptor.colorAttachments[0].destinationRGBBlendFactor = .one
                    descriptor.colorAttachments[0].sourceAlphaBlendFactor = .one
                    descriptor.colorAttachments[0].destinationAlphaBlendFactor = .zero
                }
                if screened {
                    // Screen onto what the viewfinder already drew: trail * (1 - picture) + picture.
                    descriptor.colorAttachments[0].isBlendingEnabled = true
                    descriptor.colorAttachments[0].sourceRGBBlendFactor = .oneMinusDestinationColor
                    descriptor.colorAttachments[0].destinationRGBBlendFactor = .one
                    descriptor.colorAttachments[0].sourceAlphaBlendFactor = .zero
                    descriptor.colorAttachments[0].destinationAlphaBlendFactor = .one
                }
                return try? device.makeRenderPipelineState(descriptor: descriptor)
            }
            guard let extract = make("lightTrailFragmentExtract", Self.workingFormat),
                  let points = make("lightTrailFragmentPoints", Self.workingFormat),
                  let pass = make("lightTrailFragmentPass", Self.workingFormat),
                  let passAdded = make("lightTrailFragmentPass", Self.workingFormat, added: true),
                  let luma8 = make("lightTrailFragmentLuma", .r8Unorm),
                  let chroma8 = make("lightTrailFragmentChroma", .rg8Unorm),
                  let luma16 = make("lightTrailFragmentLuma", .r16Unorm),
                  let chroma16 = make("lightTrailFragmentChroma", .rg16Unorm),
                  let extractDisplay = make("lightTrailFragmentExtractDisplay", Self.workingFormat),
                  let display = make("lightTrailFragmentDisplay", Self.displayFormat, screened: true) else { return nil }
            (self.extractDisplay, self.display) = (extractDisplay, display)
            (self.extract, self.points, self.pass, self.passAdded) = (extract, points, pass, passAdded)
            (self.luma8, self.chroma8, self.luma16, self.chroma16) = (luma8, chroma8, luma16, chroma16)
        }
        /// Light is never negative and needs no alpha.
        static let workingFormat = MTLPixelFormat.rg11b10Float
        /// The viewfinder's SDR drawable.
        static let displayFormat = MTLPixelFormat.bgra8Unorm
        static let shared: Pipelines? = CameraGPUResources.shared.flatMap { Pipelines(device: $0.device) }
    }

    /// The small textures for one frame size.
    private struct Textures {
        let frame: CGSize
        let width: Int
        let height: Int
        let lights: MTLTexture
        let ping: MTLTexture
        let pong: MTLTexture
        /// Starlight: the rays summed.
        let sum: MTLTexture?
        /// Every light before the large ones are cut or eased, and that blurred.
        let every: MTLTexture?
        let around: MTLTexture?
        let aroundBlur: MPSImageGaussianBlur?
        var short: Double { Double(min(width, height)) }
    }

    let effect: CameraLightEffect
    private let plan: CameraLightTrailPlan
    /// The plan's directions in the frame's own raster, degrees counter-clockwise from its right.
    private let rasterAngles: [Double]
    private let device: MTLDevice
    private let queue: MTLCommandQueue
    private let textureCache: CVMetalTextureCache
    private let pipelines: Pipelines
    /// Touched from the capture callback only.
    private var textures: Textures?

    /// Builds the pipelines off the capture path, when the effect is chosen.
    static func warmUp() { _ = Pipelines.shared }

    /// `displayRotationDegrees` is the clockwise turn a player applies to the frame (the writer's track transform):
    /// a trail set to run right as the take is watched runs along that turn in the raster.
    init?(effect: CameraLightEffect, displayRotationDegrees: Double) {
        guard let plan = effect.trailPlan, plan.length * Self.workingShortSide >= 1, let resources = CameraGPUResources.shared, let pipelines = Pipelines.shared,
              let queue = resources.makeCommandQueue(label: "LiveLightTrailRenderer") else { return nil }
        self.effect = effect
        self.plan = plan
        rasterAngles = Self.rasterAngles(plan.anglesDegrees, displayRotationDegrees: displayRotationDegrees)
        device = resources.device
        self.queue = queue
        textureCache = resources.textureCache
        self.pipelines = pipelines
    }

    deinit {
        CVMetalTextureCacheFlush(textureCache, 0)
    }

    /// The picture is the raster turned clockwise by the display rotation, so a direction seen at `a` lies at
    /// `a + rotation` in the raster.
    static func rasterAngles(_ seen: [Double], displayRotationDegrees: Double) -> [Double] {
        let turn = displayRotationDegrees.isFinite ? displayRotationDegrees : 0
        return seen.map { angle in
            let value = (angle + turn).truncatingRemainder(dividingBy: 360)
            return value < 0 ? value + 360 : value
        }
    }

    /// Size of the working copy for a frame: `workingShortSide` on the short side, never larger than the frame.
    static func workingSize(for frame: CGSize) -> (width: Int, height: Int) {
        let short = max(1, Double(min(frame.width, frame.height)))
        let scale = min(1, workingShortSide / short)
        return (max(1, Int((Double(frame.width) * scale).rounded())), max(1, Int((Double(frame.height) * scale).rounded())))
    }

    /// The trail's brightest value in the frame's code range: full white in SDR, about SDR white in HLG and PQ, so a
    /// trail is not the brightest thing an HDR screen can show.
    static func peak(transferFunction: String?) -> Float {
        if transferFunction == (kCVImageBufferTransferFunction_ITU_R_2100_HLG as String) { return 0.75 }
        if transferFunction == (kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ as String) { return 0.58 }
        return 1
    }

    private func makeTextures(frame: CGSize) -> Textures? {
        let size = Self.workingSize(for: frame)
        func target() -> MTLTexture? {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: Pipelines.workingFormat, width: size.width, height: size.height, mipmapped: false)
            descriptor.usage = [.renderTarget, .shaderRead, .shaderWrite]
            descriptor.storageMode = .private
            return device.makeTexture(descriptor: descriptor)
        }
        guard let lights = target(), let ping = target(), let pong = target() else { return nil }
        let many = rasterAngles.count > 1
        let short = Double(min(size.width, size.height))
        var blur: MPSImageGaussianBlur?
        let surrounded = plan.surroundCut > 0 || plan.surroundEase > 0
        if surrounded {
            let filter = MPSImageGaussianBlur(device: device, sigma: Float(max(1, short * CameraLightTrailPlan.surroundSigmaFraction)))
            filter.edgeMode = .clamp
            blur = filter
        }
        let sum = many ? target() : nil
        let every = surrounded ? target() : nil
        let around = surrounded ? target() : nil
        guard !many || sum != nil, !surrounded || (every != nil && around != nil) else { return nil }
        return Textures(frame: frame, width: size.width, height: size.height, lights: lights, ping: ping, pong: pong,
                        sum: sum, every: every, around: around, aroundBlur: blur)
    }

    private func draw(_ commandBuffer: MTLCommandBuffer, _ target: MTLTexture, _ pipeline: MTLRenderPipelineState,
                      _ inputs: [MTLTexture], uniforms u: inout Uniforms, size: SIMD2<Float>,
                      load: MTLLoadAction = .dontCare) -> Bool {
        let descriptor = MTLRenderPassDescriptor()
        descriptor.colorAttachments[0].texture = target
        descriptor.colorAttachments[0].loadAction = load
        descriptor.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        descriptor.colorAttachments[0].storeAction = .store
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: descriptor) else { return false }
        u.targetSize = size
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentBytes(&u, length: MemoryLayout<Uniforms>.stride, index: 0)
        for (index, input) in inputs.enumerated() { encoder.setFragmentTexture(input, index: index) }
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        return true
    }

    /// The trails on the working copy, from lights drawn by `extract` (pipeline and inputs). nil when a draw failed.
    private func encodeTrails(_ commandBuffer: MTLCommandBuffer, textures: Textures, uniforms u: inout Uniforms,
                              extract: MTLRenderPipelineState, inputs: [MTLTexture]) -> MTLTexture? {
        let working = SIMD2(Float(textures.width), Float(textures.height))
        // Lights, and for Starlight only the small ones.
        if let every = textures.every, let around = textures.around, let blur = textures.aroundBlur {
            guard draw(commandBuffer, every, extract, inputs, uniforms: &u, size: working) else { return nil }
            blur.encode(commandBuffer: commandBuffer, sourceTexture: every, destinationTexture: around)
            guard draw(commandBuffer, textures.lights, pipelines.points, [every, around], uniforms: &u, size: working)
            else { return nil }
        } else {
            guard draw(commandBuffer, textures.lights, extract, inputs, uniforms: &u, size: working) else { return nil }
        }
        // Every ray is a few passes from the lights; several rays end summed in one texture.
        let lengthPixels = plan.length * textures.short
        let spacings = CameraLightTrailPlan.passSpacings(lengthPixels: lengthPixels)
        let perPixel = CameraLightTrailPlan.attenuationPerPixel(lengthPixels: lengthPixels)
        guard !spacings.isEmpty else { return nil }
        var trail = textures.lights
        for (ray, angle) in rasterAngles.enumerated() {
            let radians = angle * .pi / 180
            // Metal's rows run down; the plan's angles run counter-clockwise with y up.
            let direction = SIMD2(Float(cos(radians)), Float(-sin(radians)))
            var input = textures.lights
            for (index, spacing) in spacings.enumerated() {
                u.step = direction * Float(spacing) / working
                u.attenuation = Float(pow(perPixel, spacing))
                if index == spacings.count - 1, let sum = textures.sum {
                    guard draw(commandBuffer, sum, pipelines.passAdded, [input], uniforms: &u, size: working,
                               load: ray == 0 ? .clear : .load) else { return nil }
                    trail = sum
                } else {
                    let target = index % 2 == 0 ? textures.ping : textures.pong
                    guard draw(commandBuffer, target, pipelines.pass, [input], uniforms: &u, size: working) else { return nil }
                    input = target
                    trail = target
                }
            }
        }
        let thickness = max(1, textures.short * CameraLightTrailPlan.thicknessFraction)
        u.gain = Float(plan.gain / thickness)
        return trail
    }

    private func uniforms(frame: CGSize, textures: Textures) -> Uniforms {
        var u = Uniforms()
        u.threshold = Float(plan.threshold)
        u.surroundCut = Float(plan.surroundCut)
        u.surroundEase = Float(plan.surroundEase)
        if plan.tint > 0.0001 {
            let colour = CameraLightTrailPlan.tintColor(hue: plan.hue)
            u.paint = SIMD4(Float(colour.r), Float(colour.g), Float(colour.b), Float(min(plan.tint, 1)))
        }
        u.sourceTexel = SIMD2(1 / Float(frame.width), 1 / Float(frame.height))
        u.footprint = Float(frame.width) / Float(textures.width)
        return u
    }

    func render(source: CVPixelBuffer, destination: CVPixelBuffer) -> Bool {
        guard GPUForegroundGate.allowsGPUWait else { return false }
        guard CVPixelBufferGetPixelFormatType(source) == CVPixelBufferGetPixelFormatType(destination),
              CVPixelBufferGetWidth(source) == CVPixelBufferGetWidth(destination),
              CVPixelBufferGetHeight(source) == CVPixelBufferGetHeight(destination),
              let format = LiveLUTMetalGrader.plan(for: CVPixelBufferGetPixelFormatType(source)),
              let matrix = LiveLUTMetalGrader.matrixCoefficients(of: source) else { return false }
        let frame = CGSize(width: CVPixelBufferGetWidth(source), height: CVPixelBufferGetHeight(source))
        if textures?.frame != frame { textures = makeTextures(frame: frame) }
        guard let textures,
              let sourceLuma = texture(source, plane: 0, format: format.luma),
              let sourceChroma = texture(source, plane: 1, format: format.chroma),
              let destinationLuma = texture(destination, plane: 0, format: format.luma),
              let destinationChroma = texture(destination, plane: 1, format: format.chroma),
              let commandBuffer = queue.makeCommandBuffer() else { return false }
        var u = uniforms(frame: frame, textures: textures)
        u.ycc = format.ycc
        u.kRkB = matrix
        guard let trail = encodeTrails(commandBuffer, textures: textures, uniforms: &u, extract: pipelines.extract,
                                       inputs: [sourceLuma.texture, sourceChroma.texture]) else { return false }
        // The frame with its trails, one draw per plane.
        u.peak = Self.peak(transferFunction: CVBufferCopyAttachment(source, kCVImageBufferTransferFunctionKey, nil) as? String)
        let inputs = [sourceLuma.texture, sourceChroma.texture, trail]
        let lumaTarget = destinationLuma.texture, chromaTarget = destinationChroma.texture
        guard draw(commandBuffer, lumaTarget, format.sixteenBit ? pipelines.luma16 : pipelines.luma8, inputs, uniforms: &u,
                   size: SIMD2(Float(lumaTarget.width), Float(lumaTarget.height))),
              draw(commandBuffer, chromaTarget, format.sixteenBit ? pipelines.chroma16 : pipelines.chroma8, inputs,
                   uniforms: &u, size: SIMD2(Float(chromaTarget.width), Float(chromaTarget.height))) else { return false }
        commandBuffer.commit()
        // The destination goes to the writer as soon as this returns.
        let waitStart = ProcessInfo.processInfo.systemUptime
        commandBuffer.waitUntilCompleted()
        CameraPerformanceProbe.shared.recordCaptureRender(commandBuffer, waitStartedAt: waitStart)
        withExtendedLifetime((sourceLuma.holder, sourceChroma.holder, destinationLuma.holder, destinationChroma.holder)) {}
        return commandBuffer.status == .completed
    }

    /// LIGHTVID1114: the trails on the viewfinder, encoded after the picture has been drawn on `target` in the same
    /// command buffer and before it is presented. Only the SDR drawable is served; false leaves the picture as it is.
    func encodeViewfinder(target: MTLTexture, commandBuffer: MTLCommandBuffer) -> Bool {
        guard target.pixelFormat == Pipelines.displayFormat else { return false }
        let frame = CGSize(width: target.width, height: target.height)
        if textures?.frame != frame { textures = makeTextures(frame: frame) }
        guard let textures else { return false }
        var u = uniforms(frame: frame, textures: textures)
        guard let trail = encodeTrails(commandBuffer, textures: textures, uniforms: &u, extract: pipelines.extractDisplay,
                                       inputs: [target]) else { return false }
        u.peak = 1
        return draw(commandBuffer, target, pipelines.display, [trail], uniforms: &u,
                    size: SIMD2(Float(target.width), Float(target.height)), load: .load)
    }

    private func texture(_ buffer: CVPixelBuffer, plane: Int, format: MTLPixelFormat) -> (texture: MTLTexture, holder: CVMetalTexture)? {
        var holder: CVMetalTexture?
        guard CVMetalTextureCacheCreateTextureFromImage(
            kCFAllocatorDefault, textureCache, buffer, nil, format,
            CVPixelBufferGetWidthOfPlane(buffer, plane), CVPixelBufferGetHeightOfPlane(buffer, plane), plane, &holder
        ) == kCVReturnSuccess, let holder, let texture = CVMetalTextureGetTexture(holder) else { return nil }
        return (texture, holder)
    }
}

/// CINEMA1122: draws the cinema techniques on a take's frames on their way to the writer. The frame is turned upright
/// first (a streak is sideways and a diopter's angle is measured on the picture as watched, not on the sensor raster),
/// run through one `CameraCinemaProcessor` (it keeps the earlier frames step printing and shutter angle need), and
/// turned back. The device's thermal state sets the load every frame: `serious` drops the time effects and caps the
/// blurs, `critical` leaves colour only. A frame that cannot be drawn is written as it came, so the file is never cut.
///
/// RELFIX1123 (user: a 4K take keeps its resolution): the processor runs the blur, glow, lens and time layers on a copy
/// `workingLongEdge` long and keeps the print and the frame's own detail at the take's size; the full-size step is
/// drawn in the one render that writes the destination, so no full-size GPU wait is added.
final class LiveCinemaFrameRenderer: @unchecked Sendable {
    private let stack: CameraCinemaStack
    private let turnDegrees: Double
    private let processor = CameraCinemaProcessor(temporal: true)
    private let thermalState: @Sendable () -> ProcessInfo.ThermalState

    /// nil when the stack draws nothing or there is no Metal device. `displayRotationDegrees` is the clockwise turn a
    /// player applies to the frame (the writer's track transform), as `LiveLightTrailRenderer` takes it.
    init?(stack: CameraCinemaStack, displayRotationDegrees: Double,
          thermalState: @escaping @Sendable () -> ProcessInfo.ThermalState = { ProcessInfo.processInfo.thermalState }) {
        var normalized = stack.normalized
        // A take keeps its frame size: the scope crop is not drawn (the guide is).
        if normalized.anamorphic.scope == .crop { normalized.anamorphic.scope = .off }
        guard !normalized.isEmpty, processor.isAvailable else { return nil }
        processor.spatialLongEdge = Double(Self.workingLongEdge)   // RELFIX1123
        self.stack = normalized
        let turn = displayRotationDegrees.isFinite ? displayRotationDegrees : 0
        turnDegrees = (turn.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360)
        self.thermalState = thermalState
    }

    /// What the last frame did (for the take's diagnostics).
    var lastReport: CameraCinemaReport { processor.lastReport }

    /// CINEMAFPS1122: a 12 MP frame took ~170 ms on iPhone 11 Pro (log: 56 of 300 frames drawn, FrameWasLate ~25/s).
    /// RELFIX1123: the layers that blur or spread light, the lens and the time effects run on a copy whose long edge
    /// is at most this (`CameraCinemaProcessor.spatialLongEdge`); the print and the detail stay at the take's size.
    static let workingLongEdge: CGFloat = 1440
    private let timing = NSLock()
    private var millisecondsTotal = 0.0
    private var framesTimed = 0

    /// Mean time `render` took per frame this take (for the take's diagnostics); nil before the first frame.
    var averageMilliseconds: Double? { timing.withLock { framesTimed == 0 ? nil : millisecondsTotal / Double(framesTimed) } }

    /// RELFIX1123: on a memory warning, the cinema GPU pools (free scratch textures, picture-buffer pools) and the
    /// app's shared Metal texture cache let go of everything nobody holds; the next frame builds what it needs again.
    static func releaseGPUMemory() {
        CameraCinemaProcessor.releaseGPUMemory()
        CameraGPUResources.shared?.flushTextureCache()
    }

    /// Draws `source` into `destination` (same size and format). False when nothing was drawn: the caller keeps the frame.
    func render(source: CVPixelBuffer, destination: CVPixelBuffer) -> Bool {
        // RELFIX1123: as the other live renderers, no GPU wait while the app is in the background.
        guard GPUForegroundGate.allowsGPUWait else { return false }
        let started = DispatchTime.now().uptimeNanoseconds
        defer {
            let elapsed = Double(DispatchTime.now().uptimeNanoseconds - started) / 1_000_000
            timing.withLock { millisecondsTotal += elapsed; framesTimed += 1 }
        }
        processor.load = CameraCinemaLoad(thermalState: thermalState())
        let raster = CIImage(cvPixelBuffer: source)
        var upright = raster
        if turnDegrees != 0 {
            upright = raster.transformed(by: CGAffineTransform(rotationAngle: -turnDegrees * .pi / 180))
            upright = upright.transformed(by: CGAffineTransform(translationX: -upright.extent.minX, y: -upright.extent.minY))
        }
        // RELFIX1123: the full-size upright frame goes in; the processor reduces only what blurs (see the type's note).
        let drawn = processor.process(upright, canvas: upright.extent, stack: stack)
        let report = processor.lastReport
        guard !report.steps.isEmpty, report.skipped == nil else { return false }
        var output = drawn
        if turnDegrees != 0 {
            output = drawn.transformed(by: CGAffineTransform(rotationAngle: turnDegrees * .pi / 180))
            output = output.transformed(by: CGAffineTransform(translationX: -output.extent.minX, y: -output.extent.minY))
        }
        guard let space = raster.colorSpace ?? CGColorSpace(name: CGColorSpace.displayP3) else { return false }
        CameraGPUResources.context(.realtime).render(output, to: destination, bounds: raster.extent, colorSpace: space)
        return true
    }
}
