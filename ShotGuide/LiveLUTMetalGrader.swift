@preconcurrency import AVFoundation
import CameraContracts
import CameraPreviewKit
import CameraQualityCore
import LUTKit
import CameraQualityRender
import CoreImage
import CoreMedia
import CoreVideo
import Foundation
import Metal
import MetalPerformanceShaders
import simd

/// SAVEHW1101 (user: LUT video through the hardware, not a re-encode after Stop): grades a take's
/// frames on the GPU while it records. The colour comes from a lattice baked through the same Core
/// Image graph the deferred export uses, so the two stay the same look by construction; bloom,
/// halation, paper, vignette and the face guard are the finish a cube cannot carry.
///
/// `render` returns false without promising anything about the destination when it cannot serve a
/// frame; the caller keeps the frame and counts it.
final class LiveLUTMetalGrader: @unchecked Sendable {

    /// Destination to source mapping. Identity for a plain take; the Horizon transform when leveling.
    struct Placement {
        var rotationDegrees = 0.0
        var zoom = 1.0
        var translationX = 0.0
        var translationY = 0.0
    }

    /// Mirrors `LiveLUTUniforms` in HorizonLockShaders.metal.
    private struct Uniforms {
        var srcWidth: Float = 0, srcHeight: Float = 0, dstWidth: Float = 0, dstHeight: Float = 0
        var cosine: Float = 1, sine: Float = 0, translationX: Float = 0, translationY: Float = 0
        var ycc = SIMD4<Float>.zero
        var kRkB = SIMD2<Float>.zero
        var latticeMap = SIMD2<Float>.zero
        var workToSource0 = SIMD4<Float>.zero
        var workToSource1 = SIMD4<Float>.zero
        var workToSource2 = SIMD4<Float>.zero
        var tfMax: Float = 1, faceCount: Float = 0, hasHalation: Float = 0, hasBloom: Float = 0
        var hasPaper: Float = 0, hasVignette: Float = 0, glowScale: Float = 1, strength: Float = 0
        var hasInverseCube: Float = 0, faceWeight: Float = 1, pad1: Float = 0, pad2: Float = 0
        var face0 = SIMD4<Float>.zero, face1 = SIMD4<Float>.zero, face2 = SIMD4<Float>.zero
        var face3 = SIMD4<Float>.zero, face4 = SIMD4<Float>.zero, face5 = SIMD4<Float>.zero
        var canvas = SIMD4<Float>.zero
    }

    /// Compiled once per process; a take should not pay for pipeline creation.
    private final class Pipelines: @unchecked Sendable {
        let luma8, chroma8, luma16, chroma16, glowSource, halation, bloom: MTLRenderPipelineState
        init?(device: MTLDevice) {
            guard let library = device.makeDefaultLibrary(), let vertex = library.makeFunction(name: "hzVertex") else { return nil }
            func make(_ name: String, _ format: MTLPixelFormat) -> MTLRenderPipelineState? {
                guard let fragment = library.makeFunction(name: name) else { return nil }
                let descriptor = MTLRenderPipelineDescriptor()
                descriptor.vertexFunction = vertex
                descriptor.fragmentFunction = fragment
                descriptor.colorAttachments[0].pixelFormat = format
                return try? device.makeRenderPipelineState(descriptor: descriptor)
            }
            guard let luma8 = make("liveLUTFragmentLuma", .r8Unorm),
                  let chroma8 = make("liveLUTFragmentChroma", .rg8Unorm),
                  let luma16 = make("liveLUTFragmentLuma", .r16Unorm),
                  let chroma16 = make("liveLUTFragmentChroma", .rg16Unorm),
                  let glowSource = make("liveLUTFragmentGlowSource", .rgba16Float),
                  let halation = make("liveLUTFragmentHalation", .rgba16Float),
                  let bloom = make("liveLUTFragmentBloom", .rgba16Float) else { return nil }
            (self.luma8, self.chroma8, self.luma16, self.chroma16) = (luma8, chroma8, luma16, chroma16)
            (self.glowSource, self.halation, self.bloom) = (glowSource, halation, bloom)
        }
        static let shared: Pipelines? = CameraGPUResources.shared.flatMap { Pipelines(device: $0.device) }
    }

    /// What the bake depends on: the source's colour space, read from its tags.
    private struct ColorKey: Equatable {
        var primaries: String?
        var transfer: String?
        init(_ buffer: CVPixelBuffer) {
            primaries = CVBufferCopyAttachment(buffer, kCVImageBufferColorPrimariesKey, nil) as? String
            transfer = CVBufferCopyAttachment(buffer, kCVImageBufferTransferFunctionKey, nil) as? String
        }
        init(_ format: CMFormatDescription) {
            let extensions = CMFormatDescriptionGetExtensions(format) as NSDictionary? ?? [:]
            primaries = extensions[kCMFormatDescriptionExtension_ColorPrimaries] as? String
            transfer = extensions[kCMFormatDescriptionExtension_TransferFunction] as? String
        }
    }

    private struct Baked {
        let key: ColorKey
        let lattice: MTLTexture
        let faceLattice: MTLTexture
        let inverseTF: MTLTexture
        let inverseCube: MTLTexture?
        let tfMax: Float
        let workToSource: simd_float3x3
    }

    /// The finish's textures for one canvas.
    private struct FinishTextures {
        let frame: CGSize
        let canvas: CGSize
        let glowScale: Int
        let glowSource: MTLTexture?
        let halationExtract: MTLTexture?
        let halation: MTLTexture?
        let bloomExtract: MTLTexture?
        let bloom: MTLTexture?
        let halationBlur: MPSImageGaussianBlur?
        let bloomBlur: MPSImageGaussianBlur?
        let paper: MTLTexture?
        let vignette: MTLTexture?
    }

    static let latticeDimension = 65
    private static let inverseTFSize = 4096

    let item: CameraLUTItem
    let amount: Double
    private let sensor: CameraLUTSensorContext?
    private let prepared: CameraPreparedLUTCube?
    private let finish: CameraLUTFinish?
    private let faceStrength: Double?
    private let device: MTLDevice
    private let queue: MTLCommandQueue
    private let textureCache: CVMetalTextureCache
    private let pipelines: Pipelines
    private let bakeContext: CIContext
    private let placeholder2D: MTLTexture
    /// Touched from the capture callback only, after `prepare`.
    private var baked: Baked?
    private var finishTextures: FinishTextures?
    /// The frame raster's final canvas (the writer's centre crop); nil keeps the whole frame.
    private var canvasForFrame: (@Sendable (CGSize) -> CGSize)?
    private let faceTracker: CameraFaceRegionTracker?

    /// Identity lattice input, built once: every bake starts from the same grid.
    private static let latticeInput: Data = {
        let n = latticeDimension
        var input = [Float](repeating: 1, count: n * n * n * 4)
        let scale = 1 / Float(n - 1)
        for b in 0..<n {
            for g in 0..<n {
                for r in 0..<n {
                    let i = (r + n * g + n * n * b) * 4
                    input[i] = Float(r) * scale
                    input[i + 1] = Float(g) * scale
                    input[i + 2] = Float(b) * scale
                }
            }
        }
        return input.withUnsafeBytes { Data($0) }
    }()

    /// Preparing a cube hashes every value of it; a look keeps its prepared form between takes.
    nonisolated(unsafe) private static var preparedCubes: [String: CameraPreparedLUTCube] = [:]
    private static let preparedCubesLock = NSLock()

    private static func preparedCube(for item: CameraLUTItem) -> CameraPreparedLUTCube? {
        if let cached = preparedCubesLock.withLock({ preparedCubes[item.id] }) { return cached }
        let prepared = CameraLUTRenderer.prepareCubeData(for: item)
        preparedCubesLock.withLock { preparedCubes[item.id] = prepared }
        return prepared
    }

    /// Builds what every take shares, off the capture path, when a look is selected.
    static func warmUp(for item: CameraLUTItem?) {
        _ = latticeInput
        _ = Pipelines.shared
        if let item { _ = preparedCube(for: item) }
    }

    init?(item: CameraLUTItem, intensity: Double, sensor: CameraLUTSensorContext?) {
        guard item.cube.descriptor.dimension == .threeD, !item.isIdentity, intensity > 0,
              let resources = CameraGPUResources.shared, let pipelines = Pipelines.shared,
              let queue = resources.makeCommandQueue(label: "LiveLUTMetalGrader") else { return nil }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r16Float, width: 1, height: 1, mipmapped: false)
        guard let placeholder = resources.device.makeTexture(descriptor: descriptor) else { return nil }
        self.item = item
        self.amount = min(max(intensity, 0), 1)
        self.sensor = sensor
        prepared = Self.preparedCube(for: item)
        finish = CameraLUTFinish.finish(forIdentifier: item.id).flatMap { $0.isEmpty ? nil : $0 }
        faceStrength = CameraLUTFaceGuard.strength(forIdentifier: item.id)
        faceTracker = faceStrength == nil ? nil : CameraFaceRegionTracker(interval: 0.2)
        device = resources.device
        self.queue = queue
        textureCache = resources.textureCache
        self.pipelines = pipelines
        bakeContext = CameraGPUResources.context(.realtime)
        placeholder2D = placeholder
    }

    // MARK: Bake

    /// Bakes for the colour tags the take will deliver; call before its first frame.
    func prepare(format: CMFormatDescription) {
        let start = ProcessInfo.processInfo.systemUptime
        let attachments = CMFormatDescriptionGetExtensions(format) as NSDictionary? ?? [:]
        baked = bake(key: ColorKey(format), attachments: attachments, profile: CameraVideoColorProfile.read(from: format))
        CameraDiagnostics.shared.record("lut_live_grader_prepared", fields: [
            "look": item.id, "bake_ms": String(Int((ProcessInfo.processInfo.systemUptime - start) * 1000)),
            "ok": String(baked != nil), "primaries": ColorKey(format).primaries ?? "untagged",
            "transfer": ColorKey(format).transfer ?? "untagged",
            "matrix": attachments[kCMFormatDescriptionExtension_YCbCrMatrix] as? String ?? "untagged"
        ])
    }

    /// The finish follows the raster the writer keeps; known once the writer exists.
    func prepareFinish(frame: CGSize, canvasForFrame: (@Sendable (CGSize) -> CGSize)?) {
        self.canvasForFrame = canvasForFrame
        finishTextures = makeFinishTextures(frame: frame)
    }

    private func bake(buffer: CVPixelBuffer) -> Baked? {
        let attachments = CVBufferCopyAttachments(buffer, .shouldPropagate) as NSDictionary? ?? [:]
        return bake(key: ColorKey(buffer), attachments: attachments, profile: CameraVideoColorProfile.read(from: buffer))
    }

    /// The space Core Image reads a frame with these tags in; untagged frames are Display P3 (COLGRY9231).
    private func bake(key: ColorKey, attachments: NSDictionary, profile: CameraVideoColorProfile) -> Baked? {
        let tagged = key.primaries != nil || key.transfer != nil
        let colorSpace = (tagged ? CVImageBufferCreateColorSpaceFromAttachments(attachments)?.takeRetainedValue() : nil)
            ?? CGColorSpace(name: CGColorSpace.displayP3)
        return bake(key: key, colorSpace: colorSpace, profile: profile)
    }

    private func bake(key: ColorKey, colorSpace: CGColorSpace?, profile: CameraVideoColorProfile) -> Baked? {
        guard let colorSpace, let linear = CGColorSpaceCreateExtendedLinearized(colorSpace),
              let working = CGColorSpace(name: CGColorSpace.extendedLinearSRGB) else { return nil }
        let contract = profile.colorContract
        guard let lattice = bakeLattice(amount: amount, colorSpace: colorSpace, working: working, contract: contract) else { return nil }
        // Faces take the look more lightly (CameraLUTFaceGuard): the same bake at the lighter amount.
        let faceLattice = faceStrength.flatMap { strength in
            bakeLattice(amount: amount * (1 - strength), colorSpace: colorSpace, working: working, contract: contract)
        } ?? lattice
        guard let matrix = workingToLinearSource(working: working, linear: linear),
              let table = bakeInverseTF(colorSpace: colorSpace, linear: linear) else { return nil }
        let hdr = key.transfer == (kCVImageBufferTransferFunction_ITU_R_2100_HLG as String)
            || key.transfer == (kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ as String)
        return Baked(key: key, lattice: lattice, faceLattice: faceLattice, inverseTF: table.texture,
                     inverseCube: hdr ? bakeInverseCube(colorSpace: colorSpace, linear: linear, maximum: table.maximum) : nil,
                     tfMax: table.maximum, workToSource: matrix)
    }

    private func bakeLattice(amount: Double, colorSpace: CGColorSpace, working: CGColorSpace,
                             contract: CameraImageColorContract) -> MTLTexture? {
        let n = Self.latticeDimension
        let size = CGSize(width: n * n, height: n)
        let image = CIImage(bitmapData: Self.latticeInput, bytesPerRow: n * n * 16, size: size,
                            format: .RGBAf, colorSpace: colorSpace)
        guard let graded = try? SharedCameraLUTRenderer.shared.filteredImage(
            image, lut: item.cube, intensity: amount, colorContract: contract, preparedCube: prepared,
            canvas: image.extent, faces: [], sensor: sensor, includesFinish: false) else { return nil }
        var output = [Float16](repeating: 0, count: n * n * n * 4)
        output.withUnsafeMutableBytes {
            bakeContext.render(graded, toBitmap: $0.baseAddress!, rowBytes: n * n * 8, bounds: image.extent,
                               format: .RGBAh, colorSpace: working)
        }
        let descriptor = MTLTextureDescriptor()
        descriptor.textureType = .type3D
        descriptor.pixelFormat = .rgba16Float
        (descriptor.width, descriptor.height, descriptor.depth) = (n, n, n)
        guard let texture = device.makeTexture(descriptor: descriptor) else { return nil }
        output.withUnsafeBytes {
            texture.replace(region: MTLRegionMake3D(0, 0, 0, n, n, n), mipmapLevel: 0, slice: 0,
                            withBytes: $0.baseAddress!, bytesPerRow: n * 8, bytesPerImage: n * n * 8)
        }
        return texture
    }

    /// The working space's red, green and blue as the source's linear light, measured through Core
    /// Image so it holds for whatever primaries the frames are tagged with.
    private func workingToLinearSource(working: CGColorSpace, linear: CGColorSpace) -> simd_float3x3? {
        let basis: [Float] = [1, 0, 0, 1, 0, 1, 0, 1, 0, 0, 1, 1]
        let image = CIImage(bitmapData: basis.withUnsafeBytes { Data($0) }, bytesPerRow: 48,
                            size: CGSize(width: 3, height: 1), format: .RGBAf, colorSpace: working)
        var out = [Float](repeating: 0, count: 12)
        out.withUnsafeMutableBytes {
            bakeContext.render(image, toBitmap: $0.baseAddress!, rowBytes: 48, bounds: image.extent,
                               format: .RGBAf, colorSpace: linear)
        }
        return simd_float3x3(SIMD3(out[0], out[1], out[2]), SIMD3(out[4], out[5], out[6]), SIMD3(out[8], out[9], out[10]))
    }

    /// Linear light back to the source's encoding, from a grey ramp through Core Image. Indexed by
    /// sqrt(value / maximum), which keeps the steps small in the shadows.
    private func bakeInverseTF(colorSpace: CGColorSpace, linear: CGColorSpace) -> (texture: MTLTexture, maximum: Float)? {
        let count = Self.inverseTFSize
        var ramp = [Float](repeating: 1, count: count * 4)
        for i in 0..<count {
            let k = Float(i) / Float(count - 1)
            (ramp[i * 4], ramp[i * 4 + 1], ramp[i * 4 + 2]) = (k, k, k)
        }
        let image = CIImage(bitmapData: ramp.withUnsafeBytes { Data($0) }, bytesPerRow: count * 16,
                            size: CGSize(width: count, height: 1), format: .RGBAf, colorSpace: colorSpace)
        var out = [Float](repeating: 0, count: count * 4)
        out.withUnsafeMutableBytes {
            bakeContext.render(image, toBitmap: $0.baseAddress!, rowBytes: count * 16, bounds: image.extent,
                               format: .RGBAf, colorSpace: linear)
        }
        let maximum = max(out[(count - 1) * 4], 1e-3)
        var table = [UInt16](repeating: 0, count: count)
        var j = 0
        for i in 0..<count {
            let x = Float(i) / Float(count - 1)
            let target = x * x * maximum
            while j < count - 2, out[(j + 1) * 4] < target { j += 1 }
            let a = out[j * 4], b = out[(j + 1) * 4]
            let t = b > a ? min(max((target - a) / (b - a), 0), 1) : 0
            table[i] = UInt16((min(max((Float(j) + t) / Float(count - 1), 0), 1) * 65535).rounded())
        }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r16Unorm, width: count, height: 1, mipmapped: false)
        guard let texture = device.makeTexture(descriptor: descriptor) else { return nil }
        table.withUnsafeBytes {
            texture.replace(region: MTLRegionMake2D(0, 0, count, 1), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: count * 2)
        }
        return (texture, maximum)
    }

    /// HLG's system gamma makes encoding depend on all three channels. Indexed like the 1D table.
    private func bakeInverseCube(colorSpace: CGColorSpace, linear: CGColorSpace, maximum: Float) -> MTLTexture? {
        let n = Self.latticeDimension
        var input = Self.latticeInput.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        for i in 0..<(n * n * n) {
            for channel in 0..<3 { input[i * 4 + channel] = input[i * 4 + channel] * input[i * 4 + channel] * maximum }
        }
        let image = CIImage(bitmapData: input.withUnsafeBytes { Data($0) }, bytesPerRow: n * n * 16,
                            size: CGSize(width: n * n, height: n), format: .RGBAf, colorSpace: linear)
        var output = [Float16](repeating: 0, count: n * n * n * 4)
        output.withUnsafeMutableBytes {
            bakeContext.render(image, toBitmap: $0.baseAddress!, rowBytes: n * n * 8, bounds: image.extent,
                               format: .RGBAh, colorSpace: colorSpace)
        }
        let descriptor = MTLTextureDescriptor()
        descriptor.textureType = .type3D
        descriptor.pixelFormat = .rgba16Float
        (descriptor.width, descriptor.height, descriptor.depth) = (n, n, n)
        guard let texture = device.makeTexture(descriptor: descriptor) else { return nil }
        output.withUnsafeBytes {
            texture.replace(region: MTLRegionMake3D(0, 0, 0, n, n, n), mipmapLevel: 0, slice: 0,
                            withBytes: $0.baseAddress!, bytesPerRow: n * 8, bytesPerImage: n * n * 8)
        }
        return texture
    }

    // MARK: Finish

    private func makeFinishTextures(frame: CGSize) -> FinishTextures? {
        guard let finish else { return nil }
        let canvas = canvasForFrame?(frame) ?? frame
        let short = Double(min(canvas.width, canvas.height))
        let scale = max(2, Int(short / 270))
        let lowWidth = max(1, Int(frame.width) / scale), lowHeight = max(1, Int(frame.height) / scale)
        func target() -> MTLTexture? {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: lowWidth, height: lowHeight, mipmapped: false)
            descriptor.usage = [.renderTarget, .shaderRead, .shaderWrite]
            descriptor.storageMode = .private
            return device.makeTexture(descriptor: descriptor)
        }
        let wantsGlow = finish.halation > 0 || finish.bloom > 0
        let wantsHalation = finish.halation > 0, wantsBloom = finish.bloom > 0
        func blur(_ sigma: Double) -> MPSImageGaussianBlur {
            let filter = MPSImageGaussianBlur(device: device, sigma: Float(sigma / Double(scale)))
            filter.edgeMode = .clamp
            return filter
        }
        // A multiplier is the finish applied to white; both are constant for the whole take.
        func multiplier(_ part: CameraLUTFinish, size: CGSize, format: MTLPixelFormat = .r16Float) -> MTLTexture? {
            let rect = CGRect(origin: .zero, size: size)
            let white = CIImage(color: .white).cropped(to: rect)
            let image = part.apply(to: white, canvas: rect, amount: amount)
            let width = Int(size.width), height = Int(size.height)
            guard let working = CGColorSpace(name: CGColorSpace.extendedLinearSRGB) else { return nil }
            var pixels = [Float16](repeating: 1, count: width * height * 4)
            pixels.withUnsafeMutableBytes {
                bakeContext.render(image, toBitmap: $0.baseAddress!, rowBytes: width * 8, bounds: rect,
                                   format: .RGBAh, colorSpace: working)
            }
            var red = [Float16](repeating: 1, count: width * height)
            for i in 0..<(width * height) { red[i] = pixels[i * 4] }
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: width, height: height, mipmapped: false)
            guard let texture = device.makeTexture(descriptor: descriptor) else { return nil }
            red.withUnsafeBytes {
                texture.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: width * 2)
            }
            return texture
        }
        let lowCanvas = CGSize(width: max(1, Int(canvas.width) / scale), height: max(1, Int(canvas.height) / scale))
        return FinishTextures(
            frame: frame, canvas: canvas, glowScale: scale,
            glowSource: wantsGlow ? target() : nil,
            halationExtract: wantsHalation ? target() : nil,
            halation: wantsHalation ? target() : nil,
            bloomExtract: wantsBloom ? target() : nil,
            bloom: wantsBloom ? target() : nil,
            halationBlur: wantsHalation ? blur(short * 0.008) : nil,
            bloomBlur: wantsBloom ? blur(short * 0.02) : nil,
            paper: finish.paper > 0 ? multiplier(CameraLUTFinish(paper: finish.paper), size: canvas) : nil,
            vignette: finish.vignette > 0 ? multiplier(CameraLUTFinish(vignette: finish.vignette), size: lowCanvas) : nil
        )
    }

    // MARK: Frame

    /// The faces of a live frame: last boxes now, a new detection in the background when one is due.
    func liveFaces(in source: CVPixelBuffer) -> [CGRect] {
        faceTracker?.latestFaces(updatingWith: CIImage(cvPixelBuffer: source)) ?? []
    }

    /// The colours measured with the live faces, for the correction's weight.
    var liveFaceColors: CameraLUTFaceColors? { faceTracker?.latestColors }

    /// `faces` are normalized to the source, lower-left origin, like `CameraLUTFaceGuard.mask`.
    /// LUTFACE1102: the correction scales with `faceColors`; nil corrects at full weight.
    func render(source: CVPixelBuffer, destination: CVPixelBuffer, placement: Placement = Placement(), faces: [CGRect],
                faceColors: CameraLUTFaceColors? = nil) -> Bool {
        guard CVPixelBufferGetPixelFormatType(source) == CVPixelBufferGetPixelFormatType(destination),
              let plan = Self.plan(for: CVPixelBufferGetPixelFormatType(source)),
              let matrix = Self.matrixCoefficients(of: source) else { return false }
        if baked == nil || baked?.key != ColorKey(source) { baked = bake(buffer: source) }
        guard let baked else { return false }
        let frame = CGSize(width: CVPixelBufferGetWidth(destination), height: CVPixelBufferGetHeight(destination))
        if finish != nil, finishTextures?.frame != frame { finishTextures = makeFinishTextures(frame: frame) }
        guard let sourceLuma = texture(source, plane: 0, format: plan.luma),
              let sourceChroma = texture(source, plane: 1, format: plan.chroma),
              let destinationLuma = texture(destination, plane: 0, format: plan.luma),
              let destinationChroma = texture(destination, plane: 1, format: plan.chroma),
              let commandBuffer = queue.makeCommandBuffer() else { return false }

        var u = Uniforms()
        u.srcWidth = Float(CVPixelBufferGetWidth(source))
        u.srcHeight = Float(CVPixelBufferGetHeight(source))
        u.dstWidth = Float(frame.width)
        u.dstHeight = Float(frame.height)
        let radians = placement.rotationDegrees * .pi / 180
        let magnification = placement.zoom.isFinite && placement.zoom > 1 ? placement.zoom : 1
        u.cosine = Float(cos(radians) / magnification)
        u.sine = Float(sin(radians) / magnification)
        u.translationX = Float(placement.translationX)
        u.translationY = Float(placement.translationY)
        u.ycc = plan.ycc
        u.kRkB = matrix
        let n = Float(Self.latticeDimension)
        u.latticeMap = SIMD2((n - 1) / n, 0.5 / n)
        let m = baked.workToSource
        u.workToSource0 = SIMD4(m.columns.0, 0)
        u.workToSource1 = SIMD4(m.columns.1, 0)
        u.workToSource2 = SIMD4(m.columns.2, 0)
        u.tfMax = baked.tfMax
        u.hasInverseCube = baked.inverseCube == nil ? 0 : 1
        let weight = faceColors.flatMap { colors in
            prepared.map { CameraLUTFaceGuard.weight(colors: colors, cube: $0, amount: amount) }
        } ?? 1
        u.faceWeight = Float(weight)
        let boxes = faceStrength == nil || weight <= 0.01 ? [] : Array(faces.prefix(6)).map { face -> SIMD4<Float> in
            SIMD4(Float(face.midX) * u.srcWidth, Float(face.midY) * u.srcHeight,
                  Float(face.width) * u.srcWidth * 0.68, Float(face.height) * u.srcHeight * 0.85)
        }
        u.faceCount = Float(boxes.count)
        withUnsafeMutablePointer(to: &u.face0) { first in
            first.withMemoryRebound(to: SIMD4<Float>.self, capacity: 6) { pointer in
                for (index, box) in boxes.enumerated() { pointer[index] = box }
            }
        }
        let textures = finish == nil ? nil : finishTextures
        let canvas = textures?.canvas ?? frame
        u.canvas = SIMD4(Float((frame.width - canvas.width) / 2), Float((frame.height - canvas.height) / 2),
                         Float(canvas.width), Float(canvas.height))
        if let textures, let finish {
            u.glowScale = Float(textures.glowScale)
            u.hasPaper = textures.paper == nil ? 0 : 1
            u.hasVignette = textures.vignette == nil ? 0 : 1
            guard encodeGlow(commandBuffer, textures: textures, finish: finish, uniforms: &u, luma: sourceLuma.texture,
                             chroma: sourceChroma.texture, baked: baked) else { return false }
        }
        let halation = textures?.halation ?? placeholder2D
        let bloom = textures?.bloom ?? placeholder2D
        let paper = textures?.paper ?? placeholder2D
        let vignette = textures?.vignette ?? placeholder2D
        func pass(_ target: MTLTexture, _ pipeline: MTLRenderPipelineState) -> Bool {
            let descriptor = MTLRenderPassDescriptor()
            descriptor.colorAttachments[0].texture = target
            descriptor.colorAttachments[0].loadAction = .dontCare
            descriptor.colorAttachments[0].storeAction = .store
            guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: descriptor) else { return false }
            encoder.setRenderPipelineState(pipeline)
            encoder.setFragmentBytes(&u, length: MemoryLayout<Uniforms>.size, index: 0)
            encoder.setFragmentTexture(sourceLuma.texture, index: 0)
            encoder.setFragmentTexture(sourceChroma.texture, index: 1)
            encoder.setFragmentTexture(baked.lattice, index: 2)
            encoder.setFragmentTexture(baked.faceLattice, index: 3)
            encoder.setFragmentTexture(halation, index: 4)
            encoder.setFragmentTexture(bloom, index: 5)
            encoder.setFragmentTexture(paper, index: 6)
            encoder.setFragmentTexture(vignette, index: 7)
            encoder.setFragmentTexture(baked.inverseTF, index: 8)
            encoder.setFragmentTexture(baked.inverseCube ?? baked.lattice, index: 9)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            encoder.endEncoding()
            return true
        }
        guard pass(destinationLuma.texture, plan.sixteenBit ? pipelines.luma16 : pipelines.luma8),
              pass(destinationChroma.texture, plan.sixteenBit ? pipelines.chroma16 : pipelines.chroma8) else { return false }
        commandBuffer.commit()
        // The destination goes to the writer as soon as this returns.
        let waitStart = ProcessInfo.processInfo.systemUptime
        commandBuffer.waitUntilCompleted()
        CameraPerformanceProbe.shared.recordCaptureRender(commandBuffer, waitStartedAt: waitStart)
        withExtendedLifetime((sourceLuma.holder, sourceChroma.holder, destinationLuma.holder, destinationChroma.holder)) {}
        return commandBuffer.status == .completed
    }

    private func encodeGlow(_ commandBuffer: MTLCommandBuffer, textures: FinishTextures, finish: CameraLUTFinish,
                            uniforms u: inout Uniforms, luma: MTLTexture, chroma: MTLTexture, baked: Baked) -> Bool {
        guard let glowSource = textures.glowSource else { return true }
        func draw(_ target: MTLTexture, _ pipeline: MTLRenderPipelineState, _ inputs: [MTLTexture]) -> Bool {
            let descriptor = MTLRenderPassDescriptor()
            descriptor.colorAttachments[0].texture = target
            descriptor.colorAttachments[0].loadAction = .dontCare
            descriptor.colorAttachments[0].storeAction = .store
            guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: descriptor) else { return false }
            encoder.setRenderPipelineState(pipeline)
            encoder.setFragmentBytes(&u, length: MemoryLayout<Uniforms>.size, index: 0)
            for (index, input) in inputs.enumerated() { encoder.setFragmentTexture(input, index: index) }
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            encoder.endEncoding()
            return true
        }
        guard draw(glowSource, pipelines.glowSource, [luma, chroma, baked.lattice, baked.faceLattice]) else { return false }
        if let extract = textures.halationExtract, let blurred = textures.halation, let blur = textures.halationBlur {
            u.strength = Float(finish.halation * amount)
            guard draw(extract, pipelines.halation, [glowSource]) else { return false }
            blur.encode(commandBuffer: commandBuffer, sourceTexture: extract, destinationTexture: blurred)
            u.hasHalation = 1
        }
        if let extract = textures.bloomExtract, let blurred = textures.bloom, let blur = textures.bloomBlur {
            u.strength = Float(finish.bloom * amount)
            guard draw(extract, pipelines.bloom, [glowSource, textures.halation ?? placeholder2D]) else { return false }
            blur.encode(commandBuffer: commandBuffer, sourceTexture: extract, destinationTexture: blurred)
            u.hasBloom = 1
        }
        return true
    }

    // MARK: Formats

    private struct FormatPlan {
        let luma: MTLPixelFormat
        let chroma: MTLPixelFormat
        let sixteenBit: Bool
        let ycc: SIMD4<Float>
    }

    /// Texel value to Y' and C. 10-bit planes store the code in the top bits of 16, so a texel is
    /// code * 64 / 65535.
    private static func plan(for format: OSType) -> FormatPlan? {
        let tenBit: Float = 65535 / 64
        switch format {
        case kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange:
            return FormatPlan(luma: .r8Unorm, chroma: .rg8Unorm, sixteenBit: false,
                              ycc: SIMD4(255 / 219, -16 / 219, 255 / 224, -128 / 224))
        case kCVPixelFormatType_420YpCbCr8BiPlanarFullRange:
            return FormatPlan(luma: .r8Unorm, chroma: .rg8Unorm, sixteenBit: false,
                              ycc: SIMD4(1, 0, 1, -128 / 255))
        case kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange:
            return FormatPlan(luma: .r16Unorm, chroma: .rg16Unorm, sixteenBit: true,
                              ycc: SIMD4(tenBit / 876, -64 / 876, tenBit / 896, -512 / 896))
        case kCVPixelFormatType_420YpCbCr10BiPlanarFullRange:
            return FormatPlan(luma: .r16Unorm, chroma: .rg16Unorm, sixteenBit: true,
                              ycc: SIMD4(tenBit / 1023, 0, tenBit / 1023, -512 / 1023))
        default:
            return nil
        }
    }

    private static func matrixCoefficients(of buffer: CVPixelBuffer) -> SIMD2<Float>? {
        let matrix = CVBufferCopyAttachment(buffer, kCVImageBufferYCbCrMatrixKey, nil) as? String
        if matrix == nil || matrix == (kCVImageBufferYCbCrMatrix_ITU_R_709_2 as String) { return SIMD2(0.2126, 0.0722) }
        if matrix == (kCVImageBufferYCbCrMatrix_ITU_R_2020 as String) { return SIMD2(0.2627, 0.0593) }
        if matrix == (kCVImageBufferYCbCrMatrix_ITU_R_601_4 as String) { return SIMD2(0.299, 0.114) }
        return nil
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

/// SAVEHW1101: which takes grade live, only where it was measured with no frame lost; every other
/// take keeps the deferred grade (CRITFL1005). iPhone 18 Pro Max: 4K30 and 4K60, none lost. iPhone 11
/// Pro stays off: a 10-minute 4K30 take at serious thermal state held 6158 of about 18000 frames (10 s
/// takes lost none), 4K60 held 373 of 625. `-camera.video.liveLUT YES/NO` overrides.
enum LiveLUTPolicy {
    static let overrideKey = "camera.video.liveLUT"

    static func allows(frameRate: Double) -> Bool {
        if UserDefaults.standard.object(forKey: overrideKey) != nil {
            return UserDefaults.standard.bool(forKey: overrideKey)
        }
        return deviceModel == "iPhone19,7"
    }

    private static let deviceModel: String = {
        var system = utsname()
        uname(&system)
        return withUnsafeBytes(of: &system.machine) { String(cString: $0.bindMemory(to: CChar.self).baseAddress!) }
    }()
}

/// SAVEHW1101: a plain take's frames on their way to the writer. The viewfinder keeps the sensor frame.
final class LiveLUTFrameGrader: @unchecked Sendable {
    private let grader: LiveLUTMetalGrader
    private let lock = NSLock()
    private var graded = 0
    private var missed = 0
    private var pool: CVPixelBufferPool?
    private var poolSignature: String?
    private var format: CMVideoFormatDescription?

    init(grader: LiveLUTMetalGrader) { self.grader = grader }

    var counts: (graded: Int, missed: Int) { lock.withLock { (graded, missed) } }

    /// The graded copy of a frame; the frame itself when it cannot be graded, which is counted.
    func grade(_ sample: CMSampleBuffer) -> CMSampleBuffer {
        guard let source = CMSampleBufferGetImageBuffer(sample),
              let destination = makeBuffer(like: source),
              grader.render(source: source, destination: destination, faces: grader.liveFaces(in: source),
                            faceColors: grader.liveFaceColors) || renderOnCoreImage(source, to: destination),
              let output = makeSample(destination, matching: sample, source: source) else {
            lock.withLock { missed += 1 }
            return sample
        }
        lock.withLock { graded += 1 }
        return output
    }

    /// A frame the GPU pass could not serve still takes the look, so the file has no ungraded frames in it.
    private func renderOnCoreImage(_ source: CVPixelBuffer, to destination: CVPixelBuffer) -> Bool {
        let image = CIImage(cvPixelBuffer: source)
        guard let space = image.colorSpace ?? CGColorSpace(name: CGColorSpace.displayP3),
              let graded = CameraLUTRenderer.filteredImage(image, item: grader.item, intensity: grader.amount,
                                                           colorSpace: space) else { return false }
        CameraGPUResources.context(.realtime).render(graded, to: destination, bounds: image.extent, colorSpace: space)
        return true
    }

    private func makeBuffer(like source: CVPixelBuffer) -> CVPixelBuffer? {
        let width = CVPixelBufferGetWidth(source), height = CVPixelBufferGetHeight(source)
        let pixelFormat = CVPixelBufferGetPixelFormatType(source)
        let signature = "\(width)x\(height):\(pixelFormat)"
        if poolSignature != signature {
            pool = nil
            var created: CVPixelBufferPool?
            guard CVPixelBufferPoolCreate(
                kCFAllocatorDefault, [kCVPixelBufferPoolMinimumBufferCountKey as String: 4] as CFDictionary,
                [kCVPixelBufferPixelFormatTypeKey as String: pixelFormat, kCVPixelBufferWidthKey as String: width,
                 kCVPixelBufferHeightKey as String: height, kCVPixelBufferIOSurfacePropertiesKey as String: [:]] as CFDictionary,
                &created) == kCVReturnSuccess else { return nil }
            pool = created
            poolSignature = signature
            format = nil
        }
        var buffer: CVPixelBuffer?
        guard let pool, CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &buffer) == kCVReturnSuccess else { return nil }
        return buffer
    }

    private func makeSample(_ buffer: CVPixelBuffer, matching sample: CMSampleBuffer, source: CVPixelBuffer) -> CMSampleBuffer? {
        if let attachments = CVBufferCopyAttachments(source, .shouldPropagate) {
            CVBufferSetAttachments(buffer, attachments, .shouldPropagate)
        }
        if format == nil {
            guard CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: buffer,
                                                               formatDescriptionOut: &format) == noErr else { return nil }
        }
        guard let format else { return nil }
        var timing = CMSampleTimingInfo(duration: CMSampleBufferGetDuration(sample),
                                        presentationTimeStamp: CMSampleBufferGetPresentationTimeStamp(sample),
                                        decodeTimeStamp: CMSampleBufferGetDecodeTimeStamp(sample))
        var output: CMSampleBuffer?
        guard CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: buffer, formatDescription: format,
                                                       sampleTiming: &timing, sampleBufferOut: &output) == noErr else { return nil }
        return output
    }
}
