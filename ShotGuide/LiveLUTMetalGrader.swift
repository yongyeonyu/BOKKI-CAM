@preconcurrency import AVFoundation
import CameraContracts
import CameraCore
import CameraLUTRender
import CameraPreviewKit
import CameraQualityCore
import LUTKit
import CameraQualityRender
import CoreImage
import CoreMedia
import DeviceHealthKit
import CoreVideo
import Foundation
import Metal
import UIKit
import os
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
        var hasInverseCube: Float = 0, faceWeight: Float = 1, mirrored: Float = 0, formula: Float = 0
        var face0 = SIMD4<Float>.zero, face1 = SIMD4<Float>.zero, face2 = SIMD4<Float>.zero
        var face3 = SIMD4<Float>.zero, face4 = SIMD4<Float>.zero, face5 = SIMD4<Float>.zero
        var canvas = SIMD4<Float>.zero
        var localTone = SIMD4<Float>.zero
        var develop = SIMD4<Float>.zero
        /// LOGLIVE1124: the Y'CbCr matrix the graded frame is written with (xy); the source's unless Log is baked.
        var kRkBOut = SIMD4<Float>.zero
    }

    /// Compiled once per process; a take should not pay for pipeline creation.
    private final class Pipelines: @unchecked Sendable {
        let luma8, chroma8, luma16, chroma16, glowSource, halation, bloom, display: MTLRenderPipelineState
        init?(device: MTLDevice) {
            guard let library = device.makeDefaultLibrary(), let vertex = library.makeFunction(name: "hzVertex"),
                  let shadeVertex = library.makeFunction(name: "liveLUTVertex") else { return nil }
            func make(_ name: String, _ format: MTLPixelFormat, shades: Bool = true) -> MTLRenderPipelineState? {
                guard let fragment = library.makeFunction(name: name) else { return nil }
                let descriptor = MTLRenderPipelineDescriptor()
                descriptor.vertexFunction = shades ? shadeVertex : vertex
                descriptor.fragmentFunction = fragment
                descriptor.colorAttachments[0].pixelFormat = format
                return try? device.makeRenderPipelineState(descriptor: descriptor)
            }
            guard let luma8 = make("liveLUTFragmentLuma", .r8Unorm),
                  let chroma8 = make("liveLUTFragmentChroma", .rg8Unorm),
                  let luma16 = make("liveLUTFragmentLuma", .r16Unorm),
                  let chroma16 = make("liveLUTFragmentChroma", .rg16Unorm),
                  let glowSource = make("liveLUTFragmentGlowSource", .rgba16Float, shades: false),
                  let halation = make("liveLUTFragmentHalation", Self.glowFormat, shades: false),
                  let bloom = make("liveLUTFragmentBloom", Self.glowFormat, shades: false),
                  let display = make("liveLUTFragmentDisplay", .bgra8Unorm) else { return nil }
            (self.luma8, self.chroma8, self.luma16, self.chroma16) = (luma8, chroma8, luma16, chroma16)
            (self.glowSource, self.halation, self.bloom, self.display) = (glowSource, halation, bloom, display)
        }
        /// LUTFAST1105: half the bytes of RGBA16F per full-frame read, with no alpha to carry. Glow is never negative.
        static let glowFormat = MTLPixelFormat.rg11b10Float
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
        /// LUTTONE1111: the graded picture blurred for local tone.
        let tone: MTLTexture?
        let toneBlur: MPSImageGaussianBlur?
    }

    static let latticeDimension = 65
    private static let inverseTFSize = 4096

    let item: CameraLUTItem
    let amount: Double
    private let sensor: CameraLUTSensorContext?
    private let prepared: CameraPreparedLUTCube?
    private let finish: CameraLUTFinish?
    /// RELFIX1123: what the Core Image fallback (`LiveLUTFrameGrader`) needs to grade a frame as this grader does.
    var sensorContext: CameraLUTSensorContext? { sensor }
    var preparedCube: CameraPreparedLUTCube? { prepared }
    private let faceStrength: Double?
    /// LOGFILM1122: the frames are Apple Log code values. Core Image has no such space, so the lattice starts from the
    /// engine's own decode (Log, scene light, highlight shoulder).
    /// LOGP3U1124/LOGLIVE1124 (user decisions): the picture leaves in `CameraVideoColorProfilePolicy.logBakedGamut`
    /// (Display P3) with the Rec. 709 curve and matrix, and the frame is tagged so (`bakedLogAttachments`).
    let sourceIsAppleLog = CameraCaptureColorSpacePolicy.activeIsAppleLog
    /// The three colour tags a Log frame takes once the look is baked into it.
    static var bakedLogAttachments: [CFString: CFString] {
        let p3 = CameraVideoColorProfilePolicy.logBakedGamut == .displayP3
        return [kCVImageBufferColorPrimariesKey: p3 ? kCVImageBufferColorPrimaries_P3_D65 : kCVImageBufferColorPrimaries_ITU_R_709_2,
                kCVImageBufferTransferFunctionKey: kCVImageBufferTransferFunction_ITU_R_709_2,
                kCVImageBufferYCbCrMatrixKey: kCVImageBufferYCbCrMatrix_ITU_R_709_2]
    }
    private static var bakedLogColorSpace: CGColorSpace? {
        CVImageBufferCreateColorSpaceFromAttachments(bakedLogAttachments as CFDictionary)?.takeRetainedValue()
    }
    private let device: MTLDevice
    private let queue: MTLCommandQueue
    private let textureCache: CVMetalTextureCache
    private let pipelines: Pipelines
    private let bakeContext: CIContext
    private let placeholder2D: MTLTexture
    /// Touched from the capture callback only, after `prepare`.
    private var baked: Baked?
    /// SPEED11130 R1: a bake that failed for this colour key, and when. Retried after a second instead of at every
    /// frame (a failing bake is three lattice renders plus 60 ms of sleep on the capture queue).
    private var failedBake: (key: ColorKey, at: TimeInterval)?
    private var finishTextures: FinishTextures?
    private var developFrame: UInt32 = 0
    /// LOGFILM1122: how much of the finish the viewfinder draws (`PreviewEffectLoadGuard`). Read by `encodeViewfinder`
    /// only; `render`, which makes the frames that are saved, always draws everything.
    var viewfinderEffects: PreviewEffectLevel = .full
    /// The frame raster's final canvas (the writer's centre crop); nil keeps the whole frame.
    private var canvasForFrame: (@Sendable (CGSize) -> CGSize)?
    private let faceTracker: CameraFaceRegionTracker?
    /// LUTPIXEL1111: `LiveLUTFormula` in HorizonLockShaders.metal (the look's formula at its amount, at the faces' amount,
    /// then the sensor correction), when this take computes its formula per pixel. nil reads the look from the lattice.
    private let formula: [SIMD4<Float>]?
    var gradesPerPixel: Bool { formula != nil }
    private static let formulaVectors = 28 * 2 + 1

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

    /// `perPixel` nil follows the device (LUTPIXEL1111: iPhone 18 Pro and Pro Max); the parity probe sets it to compare.
    init?(item: CameraLUTItem, intensity: Double, sensor: CameraLUTSensorContext?, perPixel: Bool? = nil) {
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
        formula = Self.formula(item: item, amount: amount, sensor: sensor, prepared: prepared, faceStrength: faceStrength,
                               finish: finish, perPixel: perPixel ?? LiveLUTPolicy.gradesFormulaPerPixel)
    }

    deinit {
        CVMetalTextureCacheFlush(textureCache, 0)
    }

    /// A look that is its formula alone, with no drawing style, on a phone that runs it per pixel.
    private static func formula(item: CameraLUTItem, amount: Double, sensor: CameraLUTSensorContext?,
                                prepared: CameraPreparedLUTCube?, faceStrength: Double?, finish: CameraLUTFinish?,
                                perPixel: Bool) -> [SIMD4<Float>]? {
        guard perPixel, LiveLUTPolicy.isHighPerformanceLook(item, finish: finish),
              let recipe = CameraLUTRecipe.recipe(forIdentifier: item.id) else { return nil }
        let main = recipe.shaderParameters(amount: amount)
        let face = faceStrength.map { recipe.shaderParameters(amount: amount * (1 - $0)) } ?? main
        // CameraLUTSensorAdaptation.apply, as numbers.
        var sensorVector = SIMD4<Float>.zero
        if let sensor {
            let warmth = prepared.map { CameraLUTSensorAdaptation.lookWarmth($0) } ?? 0
            let correction = CameraLUTSensorAdaptation.warmthCorrection(lookWarmth: warmth,
                                                                         colorTemperature: sensor.colorTemperature) * amount
            if abs(correction) > 0.002 { sensorVector.x = Float(min(0.35, 1.6 * abs(correction)) * (correction > 0 ? 1 : -1)) }
            sensorVector.y = Float(CameraLUTSensorAdaptation.noiseWeight(iso: sensor.iso) * amount)
        }
        let vectors = main + face + [sensorVector]
        return vectors.count == formulaVectors ? vectors : nil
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
            "mode": formula == nil ? "lattice" : "per_pixel",
            "tf_max": baked.map { String($0.tfMax) } ?? "none",
            "lattice_grey": baked.map { String(Self.fingerprint($0).grey) } ?? "none",
            "sensor": sensor.map { "\($0.fields)" } ?? "none",
            "transfer": ColorKey(format).transfer ?? "untagged",
            "matrix": attachments[kCMFormatDescriptionExtension_YCbCrMatrix] as? String ?? "untagged"
        ])
    }

    /// The finish follows the raster the writer keeps; known once the writer exists.
    func prepareFinish(frame: CGSize, canvasForFrame: (@Sendable (CGSize) -> CGSize)?) {
        self.canvasForFrame = canvasForFrame
        finishTextures = makeFinishTextures(frame: frame)
    }

    /// `CIContext.render(toBitmap:)` reports nothing when it writes nothing. Every table's input is opaque, so a pixel
    /// that is not opaque was never written. A guard: 6,000 stress bakes on iPhone 11 Pro never tripped it.
    private static let failedRendersLock = NSLock()
    nonisolated(unsafe) private static var failedRenders: [String: Int] = [:]
    static var failedRenderCounts: [String: Int] { failedRendersLock.withLock { failedRenders } }

    private static func renderChecked(_ table: String, attempt: () -> Bool) -> Bool {
        for tryNumber in 1...3 {
            if attempt() { return true }
            failedRendersLock.withLock { failedRenders[table, default: 0] += 1 }
            CameraDiagnostics.shared.record("lut_live_bake_render_unwritten", fields: ["table": table, "try": String(tryNumber)])
            Thread.sleep(forTimeInterval: 0.02)
        }
        return false
    }

    private static func everyAlphaIsOpaque<Value: BinaryFloatingPoint>(_ pixels: [Value]) -> Bool {
        var index = 3
        while index < pixels.count {
            if pixels[index] < 0.99 { return false }
            index += 4
        }
        return true
    }

    /// `-ShotGuideUITestLiveLUTBakeStress`: shows what the unfiltered lattice does to a dark frame.
    nonisolated(unsafe) static var keepsNonFiniteForProbe = false

    /// CORRUPT1105: what a bake came to, so two bakes of one look can be compared and a broken take can be read back.
    private static func fingerprint(_ baked: Baked) -> (tfMax: Float, lattice: Int, grey: Bool) {
        let n = latticeDimension
        var pixels = [Float16](repeating: 0, count: n * n * n * 4)
        pixels.withUnsafeMutableBytes {
            baked.lattice.getBytes($0.baseAddress!, bytesPerRow: n * 8, bytesPerImage: n * n * 8,
                                   from: MTLRegionMake3D(0, 0, 0, n, n, n), mipmapLevel: 0, slice: 0)
        }
        var hasher = Hasher()
        pixels.withUnsafeBytes { hasher.combine(bytes: $0) }
        var grey = true
        var index = 0
        while index < pixels.count {
            if abs(pixels[index] - pixels[index + 2]) > 0.002 { grey = false; break }
            index += 4
        }
        return (baked.tfMax, hasher.finalize(), grey)
    }

#if DEBUG || SHOTGUIDE_RECORDING_ACCEPTANCE
    // REFACTOR1117: probe-only readbacks stay out of Release.
    /// `-ShotGuideUITestLiveLUTBakeStress`: the lattice's values, to say how far apart two bakes that differ are.
    func latticeForStress(buffer: CVPixelBuffer) -> [Float16]? {
        guard let baked = bake(buffer: buffer) else { return nil }
        let n = Self.latticeDimension
        var pixels = [Float16](repeating: 0, count: n * n * n * 4)
        pixels.withUnsafeMutableBytes {
            baked.lattice.getBytes($0.baseAddress!, bytesPerRow: n * 8, bytesPerImage: n * n * 8,
                                   from: MTLRegionMake3D(0, 0, 0, n, n, n), mipmapLevel: 0, slice: 0)
        }
        return pixels
    }

    /// `-ShotGuideUITestLiveLUTBakeStress`: one full bake, for repeating. nil when it failed.
    func bakeForStress(buffer: CVPixelBuffer) -> (tfMax: Float, lattice: Int, grey: Bool)? {
        bake(buffer: buffer).map(Self.fingerprint)
    }
#endif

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
        let colorSpace = sourceIsAppleLog ? Self.bakedLogColorSpace : colorSpace
        guard let colorSpace, let linear = CGColorSpaceCreateExtendedLinearized(colorSpace),
              let working = CGColorSpace(name: CGColorSpace.extendedLinearSRGB) else { return nil }
        let contract = profile.colorContract
        guard let lattice = bakeLattice(amount: amount, colorSpace: colorSpace, working: working, contract: contract) else { return nil }
        // Faces take the look more lightly (CameraLUTFaceGuard): the same bake at the lighter amount. LUTPIXEL1111: per pixel,
        // the shader evaluates the formula at that amount itself, and the lattice holds only what comes before the look.
        let faceLattice = formula != nil ? lattice : faceStrength.flatMap { strength in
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
        let image: CIImage
        if sourceIsAppleLog {
            let codes = CIImage(bitmapData: Self.latticeInput, bytesPerRow: n * n * 16, size: size, format: .RGBAf, colorSpace: nil)
            guard let scene = CameraLogFilmLook.sceneImage(fromAppleLogCodeValues: codes) else { return nil }
            image = scene.cropped(to: codes.extent)
        } else {
            image = CIImage(bitmapData: Self.latticeInput, bytesPerRow: n * n * 16, size: size,
                            format: .RGBAf, colorSpace: colorSpace)
        }
        // LUTPIXEL1111: per pixel, the lattice is the source in working light with this look's calibration, as
        // `filteredImage` hands it to the formula; the shader does the formula and the sensor correction.
        let graded: CIImage
        if formula != nil {
            graded = CameraLUTInputCorrection.corrected(image, lutID: CameraLUTRecipe.baseIdentifier(item.id))
        } else {
            guard let full = try? SharedCameraLUTRenderer.shared.filteredImage(
                image, lut: item.cube, intensity: amount, colorContract: contract, preparedCube: prepared,
                canvas: image.extent, faces: [], sensor: sensor, includesFinish: false) else { return nil }
            graded = full
        }
        var output = [Float16](repeating: 0, count: n * n * n * 4)
        guard Self.renderChecked("lattice", attempt: {
            output.withUnsafeMutableBytes {
                bakeContext.render(graded, toBitmap: $0.baseAddress!, rowBytes: n * n * 8, bounds: image.extent,
                                   format: .RGBAh, colorSpace: working)
            }
            return Self.everyAlphaIsOpaque(output)
        }) else { return nil }
        // CORRUPT1105: the recipe kernel once baked NaN into the grid's black corner, and a dark room recorded as
        // black-and-white noise at 900 Mbps with no original behind it. No look should reach this now; it stays as the
        // guard against the next one. Black stays black; any other cell takes its lower neighbour's value.
        var nonFinite = 0
        for index in output.indices where index % 4 != 3 && !output[index].isFinite {
            nonFinite += 1
            if !Self.keepsNonFiniteForProbe { output[index] = index >= 4 ? output[index - 4] : 0 }
        }
        if nonFinite > 0 {
            Self.failedRendersLock.withLock { Self.failedRenders["lattice_non_finite_\(sensor == nil ? "no_sensor" : "sensor")", default: 0] += 1 }
            CameraDiagnostics.shared.record("lut_live_bake_non_finite", fields: ["look": item.id, "values": String(nonFinite),
                                                                                 "sensor": sensor.map { "\($0.fields)" } ?? "none"])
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
        guard Self.renderChecked("matrix", attempt: {
            out.withUnsafeMutableBytes {
                bakeContext.render(image, toBitmap: $0.baseAddress!, rowBytes: 48, bounds: image.extent,
                                   format: .RGBAf, colorSpace: linear)
            }
            return out[3] > 0.99 && out[7] > 0.99 && out[11] > 0.99
        }) else { return nil }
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
        guard Self.renderChecked("inverse_tf", attempt: {
            out.withUnsafeMutableBytes {
                bakeContext.render(image, toBitmap: $0.baseAddress!, rowBytes: count * 16, bounds: image.extent,
                                   format: .RGBAf, colorSpace: linear)
            }
            return out[(count - 1) * 4] > 0.25 && Self.everyAlphaIsOpaque(out)
        }) else { return nil }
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
        guard Self.renderChecked("inverse_cube", attempt: {
            output.withUnsafeMutableBytes {
                bakeContext.render(image, toBitmap: $0.baseAddress!, rowBytes: n * n * 8, bounds: image.extent,
                                   format: .RGBAh, colorSpace: colorSpace)
            }
            return Self.everyAlphaIsOpaque(output)
        }) else { return nil }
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
        func target(_ format: MTLPixelFormat = Pipelines.glowFormat) -> MTLTexture? {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: lowWidth, height: lowHeight, mipmapped: false)
            descriptor.usage = [.renderTarget, .shaderRead, .shaderWrite]
            descriptor.storageMode = .private
            return device.makeTexture(descriptor: descriptor)
        }
        let wantsTone = finish.localTone > 0
        let wantsGlow = finish.halation > 0 || finish.bloom > 0 || wantsTone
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
            glowSource: wantsGlow ? target(.rgba16Float) : nil,
            halationExtract: wantsHalation ? target() : nil,
            halation: wantsHalation ? target() : nil,
            bloomExtract: wantsBloom ? target() : nil,
            bloom: wantsBloom ? target() : nil,
            halationBlur: wantsHalation ? blur(short * 0.008) : nil,
            bloomBlur: wantsBloom ? blur(short * 0.02) : nil,
            paper: finish.paper > 0 ? multiplier(CameraLUTFinish(paper: finish.paper), size: canvas) : nil,
            vignette: finish.vignette > 0 ? multiplier(CameraLUTFinish(vignette: finish.vignette), size: lowCanvas) : nil,
            tone: wantsTone ? target(.rgba16Float) : nil,
            toneBlur: wantsTone ? blur(short * CameraLUTFinish.localToneSigmaFraction) : nil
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
        guard GPUForegroundGate.allowsGPUWait else { return false }
        guard CVPixelBufferGetPixelFormatType(source) == CVPixelBufferGetPixelFormatType(destination),
              let plan = Self.plan(for: CVPixelBufferGetPixelFormatType(source)),
              let matrix = Self.matrixCoefficients(of: source) else { return false }
        let key = ColorKey(source)
        if baked == nil || baked?.key != key {
            let now = ProcessInfo.processInfo.systemUptime
            if let failedBake, failedBake.key == key, now - failedBake.at < 1 { return false }
            baked = bake(buffer: source)
            failedBake = baked == nil ? (key, now) : nil
        }
        guard let baked else { return false }
        let frame = CGSize(width: CVPixelBufferGetWidth(destination), height: CVPixelBufferGetHeight(destination))
        if finish != nil, finishTextures?.frame != frame { finishTextures = makeFinishTextures(frame: frame) }
        guard let sourceLuma = texture(source, plane: 0, format: plan.luma),
              let sourceChroma = texture(source, plane: 1, format: plan.chroma),
              let destinationLuma = texture(destination, plane: 0, format: plan.luma),
              let destinationChroma = texture(destination, plane: 1, format: plan.chroma),
              let commandBuffer = queue.makeCommandBuffer() else { return false }
        let radians = placement.rotationDegrees * .pi / 180
        let magnification = placement.zoom.isFinite && placement.zoom > 1 ? placement.zoom : 1
        var u = uniforms(source: source, frame: frame, plan: plan, matrix: matrix, baked: baked,
                         cosine: Float(cos(radians) / magnification), sine: Float(sin(radians) / magnification),
                         translationX: Float(placement.translationX), translationY: Float(placement.translationY),
                         faces: faces, faceColors: faceColors)
        let textures = finish == nil ? nil : finishTextures
        if let textures, let finish {
            guard encodeGlow(commandBuffer, textures: textures, finish: finish, uniforms: &u, luma: sourceLuma.texture,
                             chroma: sourceChroma.texture, baked: baked) else { return false }
        }
        func pass(_ target: MTLTexture, _ pipeline: MTLRenderPipelineState) -> Bool {
            encodeShade(commandBuffer, target: target, pipeline: pipeline, uniforms: &u, luma: sourceLuma.texture,
                        chroma: sourceChroma.texture, baked: baked, textures: textures)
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

    /// LITE1103: everything a viewfinder draw needs, built off the main thread. Finishes follow the drawable.
    func prepareViewfinder(source: CVPixelBuffer, drawable: CGSize) -> Bool {
        // The space the viewfinder reads a frame in; the saved file's tags can read the same codes brighter.
        let profile = CameraVideoColorProfile.read(from: source)
        baked = bake(key: ColorKey(source), colorSpace: CameraVideoColorProfile.sourceColorSpace(for: source, profile: profile),
                     profile: profile)
        if finish != nil { finishTextures = makeFinishTextures(frame: drawable) }
        return baked != nil && (finish == nil || finishTextures != nil)
    }

    func viewfinderIsPrepared(for source: CVPixelBuffer) -> Bool { baked?.key == ColorKey(source) }

    /// LITE1103: the look on the viewfinder, with no Core Image graph per frame. `rotationDegrees` is the capture
    /// angle, clockwise and a multiple of 90. Returns what the command buffer must keep alive, nil when it cannot draw.
    func encodeViewfinder(source: CVPixelBuffer, target: MTLTexture, commandBuffer: MTLCommandBuffer,
                          rotationDegrees: Double, mirrored: Bool, fillsBounds: Bool,
                          faces: [CGRect], faceColors: CameraLUTFaceColors?) -> AnyObject? {
        let frame = CGSize(width: target.width, height: target.height)
        guard let baked, let plan = Self.plan(for: CVPixelBufferGetPixelFormatType(source)), !plan.sixteenBit,
              let matrix = Self.matrixCoefficients(of: source),
              finish == nil || finishTextures?.frame == frame,
              let luma = texture(source, plane: 0, format: plan.luma),
              let chroma = texture(source, plane: 1, format: plan.chroma) else { return nil }
        let quarterTurned = Int(rotationDegrees.rounded()) % 180 != 0
        let width = Double(CVPixelBufferGetWidth(source)), height = Double(CVPixelBufferGetHeight(source))
        let scaleX = Double(frame.width) / (quarterTurned ? height : width)
        let scaleY = Double(frame.height) / (quarterTurned ? width : height)
        let scale = fillsBounds ? max(scaleX, scaleY) : min(scaleX, scaleY)
        let radians = -rotationDegrees * .pi / 180
        var u = uniforms(source: source, frame: frame, plan: plan, matrix: matrix, baked: baked,
                         cosine: Float(cos(radians) / scale), sine: Float(sin(radians) / scale),
                         translationX: 0, translationY: 0, faces: faces, faceColors: faceColors)
        u.mirrored = mirrored ? 1 : 0
        if !viewfinderEffects.drawsGrain { u.develop = .zero }
        let textures = finish == nil ? nil : finishTextures
        if let textures, let finish, viewfinderEffects.drawsGlow {
            guard encodeGlow(commandBuffer, textures: textures, finish: finish, uniforms: &u, luma: luma.texture,
                             chroma: chroma.texture, baked: baked) else { return nil }
        }
        guard encodeShade(commandBuffer, target: target, pipeline: pipelines.display, uniforms: &u, luma: luma.texture,
                          chroma: chroma.texture, baked: baked, textures: textures) else { return nil }
        return [luma.holder, chroma.holder, source] as NSArray
    }

    private func uniforms(source: CVPixelBuffer, frame: CGSize, plan: FormatPlan, matrix: SIMD2<Float>, baked: Baked,
                          cosine: Float, sine: Float, translationX: Float, translationY: Float,
                          faces: [CGRect], faceColors: CameraLUTFaceColors?) -> Uniforms {
        var u = Uniforms()
        u.srcWidth = Float(CVPixelBufferGetWidth(source))
        u.srcHeight = Float(CVPixelBufferGetHeight(source))
        u.dstWidth = Float(frame.width)
        u.dstHeight = Float(frame.height)
        u.cosine = cosine
        u.sine = sine
        u.translationX = translationX
        u.translationY = translationY
        u.ycc = plan.ycc
        u.kRkB = matrix
        let outputMatrix = sourceIsAppleLog ? SIMD2<Float>(0.2126, 0.0722) : matrix
        u.kRkBOut = SIMD4(outputMatrix.x, outputMatrix.y, 0, 0)
        let n = Float(Self.latticeDimension)
        u.latticeMap = SIMD2((n - 1) / n, 0.5 / n)
        let m = baked.workToSource
        u.workToSource0 = SIMD4(m.columns.0, 0)
        u.workToSource1 = SIMD4(m.columns.1, 0)
        u.workToSource2 = SIMD4(m.columns.2, 0)
        u.tfMax = baked.tfMax
        u.hasInverseCube = baked.inverseCube == nil ? 0 : 1
        u.formula = formula == nil ? 0 : 1
        let weight = faceColors.flatMap { colors in
            prepared.map { CameraLUTFaceGuard.weight(colors: colors, cube: $0, amount: amount) }
        } ?? 1
        u.faceWeight = Float(weight)
        let srcWidth = u.srcWidth, srcHeight = u.srcHeight
        let boxes = faceStrength == nil || weight <= 0.01 ? [] : Array(faces.prefix(6)).map { face -> SIMD4<Float> in
            SIMD4(Float(face.midX) * srcWidth, Float(face.midY) * srcHeight,
                  Float(face.width) * srcWidth * 0.68, Float(face.height) * srcHeight * 0.85)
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
        // VIDGRAIN1112: grain moves on every frame, as in `CameraLUTStylize.developed`.
        if let style = finish?.stylize, style.gradesLive, style.liveGrain > 0 || style.liveColourNoise > 0 {
            developFrame &+= 1
            u.develop = SIMD4(Float(style.liveGrain * amount), Float(style.liveColourNoise * amount),
                              Float(developFrame % 251) * 7.31, Float(developFrame % 241) * 3.17)
        }
        if let textures {
            u.glowScale = Float(textures.glowScale)
            u.hasPaper = textures.paper == nil ? 0 : 1
            u.hasVignette = textures.vignette == nil ? 0 : 1
        }
        return u
    }

    private func encodeShade(_ commandBuffer: MTLCommandBuffer, target: MTLTexture, pipeline: MTLRenderPipelineState,
                             uniforms u: inout Uniforms, luma: MTLTexture, chroma: MTLTexture, baked: Baked,
                             textures: FinishTextures?) -> Bool {
        let descriptor = MTLRenderPassDescriptor()
        descriptor.colorAttachments[0].texture = target
        descriptor.colorAttachments[0].loadAction = .dontCare
        descriptor.colorAttachments[0].storeAction = .store
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: descriptor) else { return false }
        encoder.setRenderPipelineState(pipeline)
        encoder.setVertexBytes(&u, length: MemoryLayout<Uniforms>.size, index: 0)
        encoder.setFragmentBytes(&u, length: MemoryLayout<Uniforms>.size, index: 0)
        setFormula(encoder)
        encoder.setFragmentTexture(luma, index: 0)
        encoder.setFragmentTexture(chroma, index: 1)
        encoder.setFragmentTexture(baked.lattice, index: 2)
        encoder.setFragmentTexture(baked.faceLattice, index: 3)
        encoder.setFragmentTexture(textures?.halation ?? placeholder2D, index: 4)
        encoder.setFragmentTexture(textures?.bloom ?? placeholder2D, index: 5)
        encoder.setFragmentTexture(textures?.paper ?? placeholder2D, index: 6)
        encoder.setFragmentTexture(textures?.vignette ?? placeholder2D, index: 7)
        encoder.setFragmentTexture(baked.inverseTF, index: 8)
        encoder.setFragmentTexture(baked.inverseCube ?? baked.lattice, index: 9)
        encoder.setFragmentTexture(textures?.tone ?? placeholder2D, index: 10)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        return true
    }

    /// Every shade and glow-source function reads buffer 1; a lattice take binds zeros there.
    private static let noFormula = [SIMD4<Float>](repeating: .zero, count: formulaVectors)

    private func setFormula(_ encoder: MTLRenderCommandEncoder) {
        (formula ?? Self.noFormula).withUnsafeBytes { encoder.setFragmentBytes($0.baseAddress!, length: $0.count, index: 1) }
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
            setFormula(encoder)
            for (index, input) in inputs.enumerated() { encoder.setFragmentTexture(input, index: index) }
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            encoder.endEncoding()
            return true
        }
        guard draw(glowSource, pipelines.glowSource, [luma, chroma, baked.lattice, baked.faceLattice]) else { return false }
        if let tone = textures.tone, let blur = textures.toneBlur {
            blur.encode(commandBuffer: commandBuffer, sourceTexture: glowSource, destinationTexture: tone)
            u.localTone = SIMD4(Float(finish.localTone * amount), 1, 0, 0)
        }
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

    struct FormatPlan {
        let luma: MTLPixelFormat
        let chroma: MTLPixelFormat
        let sixteenBit: Bool
        let ycc: SIMD4<Float>
    }

    /// Texel value to Y' and C. 10-bit planes store the code in the top bits of 16, so a texel is
    /// code * 64 / 65535.
    static func plan(for format: OSType) -> FormatPlan? {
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
        // LOGLIVE1124: Apple Log arrives as 4:2:2 (`x422`). The chroma plane is half width and full height; the shader
        // samples planes by normalized coordinates, so only the plane formats are needed.
        case kCVPixelFormatType_422YpCbCr10BiPlanarVideoRange:
            return FormatPlan(luma: .r16Unorm, chroma: .rg16Unorm, sixteenBit: true,
                              ycc: SIMD4(tenBit / 876, -64 / 876, tenBit / 896, -512 / 896))
        case kCVPixelFormatType_422YpCbCr10BiPlanarFullRange:
            return FormatPlan(luma: .r16Unorm, chroma: .rg16Unorm, sixteenBit: true,
                              ycc: SIMD4(tenBit / 1023, 0, tenBit / 1023, -512 / 1023))
        default:
            return nil
        }
    }

    static func matrixCoefficients(of buffer: CVPixelBuffer) -> SIMD2<Float>? {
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

/// SAVEHW1101: which takes grade live, only where no frame is lost; every other take keeps the deferred grade
/// (CRITFL1005). HWGATE1105: `DeviceFeatureTable` decides per model. `-camera.video.liveLUT YES/NO` overrides.
enum LiveLUTPolicy {
    static let overrideKey = "camera.video.liveLUT"

    /// LITE1103: the viewfinder draws a look through the lattice. `-camera.preview.metalLUT NO` keeps Core Image.
    static let viewfinderAllowed = UserDefaults.standard.object(forKey: "camera.preview.metalLUT") == nil
        || UserDefaults.standard.bool(forKey: "camera.preview.metalLUT")

    static func allows(frameRate: Double, lutIdentifier: String? = nil) -> Bool {
        if UserDefaults.standard.object(forKey: overrideKey) != nil {
            return UserDefaults.standard.bool(forKey: overrideKey)
        }
        let finish = lutIdentifier.flatMap(CameraLUTFinish.finish(forIdentifier:))
        return features.allowsLiveLUT(frameRate: frameRate, hasGlow: (finish?.bloom ?? 0) > 0 || (finish?.halation ?? 0) > 0)
    }

    /// REALTIME1116: the Video GPS HUD is drawn while recording wherever looks are; `-camera.video.liveLUT` overrides.
    static func drawsVideoHUDLive(frameRate: Double) -> Bool {
        if UserDefaults.standard.object(forKey: overrideKey) != nil {
            return UserDefaults.standard.bool(forKey: overrideKey)
        }
        return features.drawsVideoHUDLive(frameRate: frameRate)
    }

    /// REALTIME1116: Voice Clear while recording. Off in the table; `-camera.audio.liveVoiceClear YES` measures it.
    static var isolatesVoiceLive: Bool {
        if UserDefaults.standard.object(forKey: "camera.audio.liveVoiceClear") != nil {
            return UserDefaults.standard.bool(forKey: "camera.audio.liveVoiceClear")
        }
        return features.isolatesVoiceLive
    }

    static var composesPiPInRealtime: Bool {
        if UserDefaults.standard.object(forKey: overrideKey) != nil {
            return UserDefaults.standard.bool(forKey: overrideKey)
        }
        return features.composesPiPInRealtime
    }

    /// HWGATE1105: a device limit, so `-camera.video.liveLUT` does not change it.
    static var allowsMultiCamHorizon: Bool { features.allowsMultiCamHorizon }

    /// REALTIME1116: a device limit like the one above.
    static var finishesMultiCameraWithoutAsking: Bool { features.finishesMultiCameraWithoutAsking }

    /// MPCOMP1106: a device limit like the one above. Off, a Multi Photo take is its three shots only.
    static var composesMultiPhoto: Bool { features.composesMultiPhoto }

    /// LUTPIXEL1111: a device limit like the ones above.
    static var gradesFormulaPerPixel: Bool { features.gradesFormulaPerPixel }

    /// CINEMA60FPS1122: a device limit like the ones above.
    static var videoEffectMaxFrameRate: Double { features.videoEffectMaxFrameRate }

    /// NEXT1126: short-side pixel cap (1080 on A13) for live Cinema video; nil means unrestricted.
    static var cinemaVideoMaxShortSide: Int? { features.cinemaVideoMaxShortSide }

    /// LUTPIXEL1111 / LUTSTEP1111: a look built on the step and fold terms, which a table cannot hold. On a phone that
    /// grades per pixel, these are the looks the shader computes and the picker marks; every other look keeps the lattice.
    static func isHighPerformanceLook(_ item: CameraLUTItem, finish: CameraLUTFinish? = nil) -> Bool {
        guard !item.isIdentity, CameraLUTRecipe.recipe(forIdentifier: item.id)?.isStepped == true else { return false }
        return (finish ?? CameraLUTFinish.finish(forIdentifier: item.id))?.stylize == nil
    }

    static func gradesPerPixel(_ item: CameraLUTItem) -> Bool { gradesFormulaPerPixel && isHighPerformanceLook(item) }

    private static let features = DeviceFeatureTable.features(machineIdentifier: deviceModel)

    private static let deviceModel: String = {
        var system = utsname()
        uname(&system)
        return withUnsafeBytes(of: &system.machine) { String(cString: $0.bindMemory(to: CChar.self).baseAddress!) }
    }()
}

/// SAVEHW1101: a plain take's frames on their way to the writer. The viewfinder keeps the sensor frame.
/// LIGHTVID1114: the Light effect is drawn after the look, or alone on a take with no look.
final class LiveLUTFrameGrader: @unchecked Sendable {
    private let grader: LiveLUTMetalGrader?
    private let light: LiveLightTrailRenderer?
    private let cinema: LiveCinemaFrameRenderer?   // CINEMA1122
    private let lock = NSLock()
    private var graded = 0
    private var missed = 0
    private var lit = 0
    private var unlit = 0
    private var cinemaDrawn = 0
    private var cinemaUndrawn = 0
    private var pool: CVPixelBufferPool?
    private var poolSignature: String?
    private var poolFailureGate = PixelBufferPoolFailureGate()
    private var poolThreshold = 8
    private var poolThresholdReported = false
    private var format: CMVideoFormatDescription?

    private let hud: LiveHUDFrameRenderer?
    private var drawnHUD = 0
    private var undrawnHUD = 0

    init(grader: LiveLUTMetalGrader?, light: LiveLightTrailRenderer? = nil, cinema: LiveCinemaFrameRenderer? = nil,
         hud: LiveHUDFrameRenderer? = nil) {
        self.grader = grader
        self.light = light
        self.cinema = cinema
        self.hud = hud
    }

    /// REALTIME1116: frames that took the GPS HUD, and frames that should have and did not.
    var hudCounts: (drawn: Int, undrawn: Int)? { hud == nil ? nil : lock.withLock { (drawnHUD, undrawnHUD) } }

    /// Frames that took the look, and frames that should have and did not.
    var counts: (graded: Int, missed: Int) { lock.withLock { (graded, missed) } }
    /// LIGHTVID1114: frames that took the Light effect, and frames that should have and did not.
    var lightCounts: (lit: Int, unlit: Int)? { light == nil ? nil : lock.withLock { (lit, unlit) } }

    /// CINEMA1122: frames that took the cinema techniques, and frames that should have and did not (the take is not cut).
    var cinemaAverageMilliseconds: Double? { cinema?.averageMilliseconds }   // CINEMAFPS1122
    var cinemaCounts: (drawn: Int, undrawn: Int)? { cinema == nil ? nil : lock.withLock { (cinemaDrawn, cinemaUndrawn) } }

    /// The frame with the look and the Light effect; a stage that cannot be drawn is skipped and counted.
    func grade(_ sample: CMSampleBuffer) -> CMSampleBuffer {
        guard let source = CMSampleBufferGetImageBuffer(sample) else {
            lock.withLock { missed += grader == nil ? 0 : 1; unlit += light == nil ? 0 : 1; cinemaUndrawn += cinema == nil ? 0 : 1 }
            return sample
        }
        var current = source
        if let grader {
            let faces = grader.liveFaces(in: source)
            // LOGLIVE1124: Core Image reads no Apple Log, so a Log frame the Metal pass cannot grade is counted missed.
            if let destination = makeBuffer(like: source),
               grader.render(source: source, destination: destination, faces: faces,
                             faceColors: grader.liveFaceColors)
                || (!grader.sourceIsAppleLog && renderOnCoreImage(grader, source, to: destination, faces: faces)) {
                propagate(from: source, to: destination)
                if grader.sourceIsAppleLog {
                    for (key, value) in LiveLUTMetalGrader.bakedLogAttachments {
                        CVBufferSetAttachment(destination, key, value, .shouldPropagate)
                    }
                }
                current = destination
                lock.withLock { graded += 1 }
            } else {
                lock.withLock { missed += 1 }
            }
        }
        if let light {
            if let destination = makeBuffer(like: current) {
                // The renderer reads the frame's colour tags; a pooled buffer has none until they are copied.
                propagate(from: current, to: destination)
                if light.render(source: current, destination: destination) {
                    current = destination
                    lock.withLock { lit += 1 }
                } else {
                    lock.withLock { unlit += 1 }
                }
            } else {
                lock.withLock { unlit += 1 }
            }
        }
        if let cinema {
            // CINEMA1122: after the look and the light effect, before the HUD; a frame it cannot draw goes on as it is.
            if let destination = makeBuffer(like: current) {
                propagate(from: current, to: destination)
                if cinema.render(source: current, destination: destination) {
                    current = destination
                    lock.withLock { cinemaDrawn += 1 }
                } else {
                    lock.withLock { cinemaUndrawn += 1 }
                }
            } else {
                lock.withLock { cinemaUndrawn += 1 }
            }
        }
        if let hud {
            // REALTIME1116: the overlay is blended onto a buffer this grader owns, only where it draws; the camera's
            // own buffer is copied first (a plane copy, not a full-frame render: on iPhone 11 Pro the 4K render
            // dropped about 7% of frames).
            var target: CVPixelBuffer? = current !== source ? current : nil
            if target == nil, let copy = makeBuffer(like: source), Self.copyPlanes(from: source, to: copy) {
                propagate(from: source, to: copy)
                target = copy
            }
            if let target, hud.blend(onto: target, presentationTime: CMSampleBufferGetPresentationTimeStamp(sample)) {
                current = target
                lock.withLock { drawnHUD += 1 }
            } else {
                lock.withLock { undrawnHUD += 1 }
            }
        }
        guard current !== source, let output = makeSample(current, matching: sample) else { return sample }
        return output
    }

    static func copyPlanes(from source: CVPixelBuffer, to destination: CVPixelBuffer) -> Bool {
        guard CVPixelBufferGetPixelFormatType(source) == CVPixelBufferGetPixelFormatType(destination),
              CVPixelBufferGetPlaneCount(source) == CVPixelBufferGetPlaneCount(destination) else { return false }
        CVPixelBufferLockBaseAddress(source, .readOnly); CVPixelBufferLockBaseAddress(destination, [])
        defer { CVPixelBufferUnlockBaseAddress(destination, []); CVPixelBufferUnlockBaseAddress(source, .readOnly) }
        let planes = max(1, CVPixelBufferGetPlaneCount(source))
        for plane in 0..<planes {
            let planar = CVPixelBufferIsPlanar(source)
            guard let from = planar ? CVPixelBufferGetBaseAddressOfPlane(source, plane) : CVPixelBufferGetBaseAddress(source),
                  let to = planar ? CVPixelBufferGetBaseAddressOfPlane(destination, plane) : CVPixelBufferGetBaseAddress(destination)
            else { return false }
            let rows = planar ? CVPixelBufferGetHeightOfPlane(source, plane) : CVPixelBufferGetHeight(source)
            let fromStride = planar ? CVPixelBufferGetBytesPerRowOfPlane(source, plane) : CVPixelBufferGetBytesPerRow(source)
            let toStride = planar ? CVPixelBufferGetBytesPerRowOfPlane(destination, plane) : CVPixelBufferGetBytesPerRow(destination)
            if fromStride == toStride {
                memcpy(to, from, rows * fromStride)
            } else {
                let width = min(fromStride, toStride)
                for row in 0..<rows { memcpy(to + row * toStride, from + row * fromStride, width) }
            }
        }
        return true
    }

    /// A frame the GPU pass could not serve still takes the look, so the file has no ungraded frames in it.
    /// RELFIX1123: not while the GPU gate is closed (this render waits on the GPU too; the Metal pass refused for that
    /// reason), and graded as the deferred export grades a take (`CameraLUTVideoProcessor`): the frame's colour
    /// contract, the grader's prepared cube, the faces and their colours, the sensor context and the look's finish.
    private func renderOnCoreImage(_ grader: LiveLUTMetalGrader, _ source: CVPixelBuffer, to destination: CVPixelBuffer,
                                   faces: [CGRect]) -> Bool {
        guard GPUForegroundGate.allowsGPUWait else { return false }
        let image = CIImage(cvPixelBuffer: source)
        guard let space = image.colorSpace ?? CGColorSpace(name: CGColorSpace.displayP3),
              let graded = CameraLUTRenderer.filteredImage(
                image, item: grader.item, intensity: grader.amount,
                colorContract: CameraVideoColorProfile.read(from: source).colorContract,
                preparedCubeData: grader.preparedCube, canvas: image.extent, faces: faces,
                faceColors: faces.isEmpty ? nil : grader.liveFaceColors, sensor: grader.sensorContext) else { return false }
        CameraGPUResources.context(.realtime).render(graded, to: destination, bounds: image.extent, colorSpace: space)
        return true
    }

    private func propagate(from source: CVPixelBuffer, to buffer: CVPixelBuffer) {
        if let attachments = CVBufferCopyAttachments(source, .shouldPropagate) {
            CVBufferSetAttachments(buffer, attachments, .shouldPropagate)
        }
    }

    private func makeBuffer(like source: CVPixelBuffer) -> CVPixelBuffer? {
        let width = CVPixelBufferGetWidth(source), height = CVPixelBufferGetHeight(source)
        let pixelFormat = CVPixelBufferGetPixelFormatType(source)
        let signature = "\(width)x\(height):\(pixelFormat)"
        if poolSignature != signature {
            pool = nil
            // D5: a pool that cannot be made is retried a few times, not on every frame.
            if poolFailureGate.isBlocked(signature) { return nil }
            let (created, poolStatus) = CameraPixelBufferPoolFactory.makePool(
                width: width,
                height: height,
                pixelFormat: pixelFormat,
                minimumBufferCount: hud == nil ? 4 : 6,
                metalCompatible: false
            )
            guard poolStatus == kCVReturnSuccess, let created else {
                if poolFailureGate.recordFailure(signature) {
                    CameraDiagnostics.shared.record("live_lut_pool_creation_gave_up", fields: ["signature": signature])
                }
                return nil
            }
            CameraGPUResources.shared?.flushTextureCache()
            poolFailureGate.recordSuccess()
            pool = created
            poolSignature = signature
            poolThreshold = Self.poolThreshold(width: width, height: height, pixelFormat: pixelFormat, warm: hud == nil ? 4 : 6)
            poolThresholdReported = false
            format = nil
        }
        var buffer: CVPixelBuffer?
        guard let pool else { return nil }
        // LOGFILM1122: a writer that falls behind must not grow the pool without limit (4K 10-bit is 25 to 33 MB a frame).
        let status = CVPixelBufferPoolCreatePixelBufferWithAuxAttributes(
            kCFAllocatorDefault, pool, [kCVPixelBufferPoolAllocationThresholdKey: poolThreshold] as CFDictionary, &buffer)
        if status == kCVReturnWouldExceedAllocationThreshold, !poolThresholdReported {
            poolThresholdReported = true
            CameraDiagnostics.shared.record("live_lut_pool_threshold_reached", fields: [
                "signature": signature, "threshold": String(poolThreshold)])
        }
        return status == kCVReturnSuccess ? buffer : nil
    }

    /// 4:2:0 has one chroma position per four pixels, 4:2:2 two, 4:4:4 four.
    private static func poolThreshold(width: Int, height: Int, pixelFormat: OSType, warm: Int) -> Int {
        let tenBit = [kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange, kCVPixelFormatType_420YpCbCr10BiPlanarFullRange,
                      kCVPixelFormatType_422YpCbCr10BiPlanarVideoRange, kCVPixelFormatType_422YpCbCr10BiPlanarFullRange,
                      kCVPixelFormatType_444YpCbCr10BiPlanarVideoRange, kCVPixelFormatType_444YpCbCr10BiPlanarFullRange]
            .contains(pixelFormat)
        let chroma: Int
        switch pixelFormat {
        case kCVPixelFormatType_422YpCbCr10BiPlanarVideoRange, kCVPixelFormatType_422YpCbCr10BiPlanarFullRange,
             kCVPixelFormatType_422YpCbCr8BiPlanarVideoRange, kCVPixelFormatType_422YpCbCr8BiPlanarFullRange: chroma = 2
        case kCVPixelFormatType_444YpCbCr10BiPlanarVideoRange, kCVPixelFormatType_444YpCbCr10BiPlanarFullRange,
             kCVPixelFormatType_444YpCbCr8BiPlanarVideoRange, kCVPixelFormatType_444YpCbCr8BiPlanarFullRange,
             kCVPixelFormatType_32BGRA: chroma = 4
        default: chroma = 1
        }
        return CameraPreviewBufferPoolPolicy.liveGradeAllocationThreshold(
            width: width, height: height,
            bitsPerPixel: CameraPreviewBufferPoolPolicy.bitsPerPixel(tenBit: tenBit, chromaSamplesPerFourPixels: chroma),
            warmBufferCount: warm)
    }

    private func makeSample(_ buffer: CVPixelBuffer, matching sample: CMSampleBuffer) -> CMSampleBuffer? {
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

/// REALTIME1116 (user: every phone that grades looks live draws the Video GPS HUD live too, even if frames drop).
/// Draws the same overlay the Multi Camera recorder and the after-Stop HUD copy draw, onto a single-camera frame on its
/// way to the writer. Frames arrive in sensor orientation; the writer turns them by `rotationDegrees` and keeps the
/// centered `canvas` of each, so the overlay is drawn upright for that canvas and turned back into the frame.
final class LiveHUDFrameRenderer: @unchecked Sendable {
    let state: RealtimeMultiCameraPiPState
    private let rotationDegrees: Double
    private let canvasForFrame: @Sendable (CGSize) -> CGSize
    private let hostSeconds: @Sendable (CMTime) -> Double
    private let context = CameraGPUResources.context(.realtime)
    // Only the video callback queue touches these.
    private var cachedOverlay: CIImage?
    private var cachedTime = -Double.infinity
    private var cachedSignature: RideHUDOverlaySignature?
    private var cachedFrame: CGSize = .zero
    private(set) var overlayDraws = 0

    init(state: RealtimeMultiCameraPiPState, rotationDegrees: Double,
         canvasForFrame: @escaping @Sendable (CGSize) -> CGSize, hostSeconds: @escaping @Sendable (CMTime) -> Double) {
        self.state = state
        self.rotationDegrees = rotationDegrees
        self.canvasForFrame = canvasForFrame
        self.hostSeconds = hostSeconds
    }

    /// The overlay for a frame, in the frame's own (sensor) coordinates; nil when there is nothing to draw yet.
    func overlay(frame: CGSize, presentationTime: CMTime) -> CIImage? {
        let seconds = hostSeconds(presentationTime)
        guard seconds.isFinite, let snapshot = state.snapshot(atHostTimeSeconds: seconds),
              let style = snapshot.hudStyle,
              let timestamp = snapshot.presentationTimestamp(atHostSeconds: seconds) else { return nil }
        let canvas = canvasForFrame(frame)
        let quarterTurn = Int((rotationDegrees / 90).rounded()) % 2 != 0
        let upright = CGRect(origin: .zero, size: quarterTurn ? CGSize(width: canvas.height, height: canvas.width) : canvas)
        // PIPBG1003A: telemetry changes at sensor cadence; the bitmap is redrawn at most five times a second, or as
        // soon as GPS is lost or found (GPSHUD1004).
        if cachedOverlay == nil || frame != cachedFrame || seconds - cachedTime >= 0.2
            || cachedSignature?.hasLocation != (snapshot.hudState != nil) {
            cachedTime = seconds
            let signature = RideHUDOverlaySignature(state: snapshot.hudState, timestamp: timestamp, mapImage: snapshot.mapImage)
            if cachedOverlay == nil || frame != cachedFrame || signature != cachedSignature {
                let drawn = RideHUDVideoProcessor.makeOverlayFrame(style: style, state: snapshot.hudState,
                    timestamp: timestamp, measurementSystem: snapshot.measurementSystem, sourceExtent: upright,
                    layout: snapshot.hudLayout, mapImage: snapshot.mapImage)
                cachedOverlay = Self.intoFrame(drawn, upright: upright, frame: frame, canvas: canvas,
                                               rotationDegrees: rotationDegrees)
                cachedSignature = signature
                cachedFrame = frame
                overlayDraws += 1
            }
        }
        return cachedOverlay
    }

    /// The writer turns pixel rows clockwise by `rotationDegrees` (y down); in Core Image (y up) that is the opposite
    /// turn, so the upright overlay turns back by `rotationDegrees` and lands on the centered canvas.
    static func intoFrame(_ overlay: CIImage, upright: CGRect, frame: CGSize, canvas: CGSize, rotationDegrees: Double) -> CIImage {
        let turn = CGAffineTransform(rotationAngle: rotationDegrees * .pi / 180)
        let turned = upright.applying(turn).standardized
        let origin = CGPoint(x: (frame.width - canvas.width) / 2, y: (frame.height - canvas.height) / 2)
        return overlay.transformed(by: turn.concatenating(
            CGAffineTransform(translationX: origin.x - turned.minX, y: origin.y - turned.minY)))
    }

    /// Draws the overlay over `buffer` in place, only inside the overlay's own extent.
    func blend(onto buffer: CVPixelBuffer, presentationTime: CMTime) -> Bool {
        guard GPUForegroundGate.allowsGPUWait else { return false }
        let frame = CGSize(width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer))
        guard let overlay = overlay(frame: frame, presentationTime: presentationTime) else { return false }
        let area = overlay.extent.intersection(CGRect(origin: .zero, size: frame)).integral
        guard !area.isNull, !area.isEmpty else { return true }
        let destination = CIRenderDestination(pixelBuffer: buffer)
        destination.blendKernel = .sourceOver
        destination.colorSpace = CIImage(cvPixelBuffer: buffer).colorSpace
            ?? CGColorSpace(name: CGColorSpace.itur_709) ?? CGColorSpaceCreateDeviceRGB()
        do {
            try context.startTask(toRender: overlay.cropped(to: area), from: area, to: destination, at: area.origin)
                .waitUntilCompleted()
            return true
        } catch {
            return false
        }
    }
}


/// D5: bounds the retries of a source-format pixel buffer pool that cannot be created, so a failing
/// format is not tried again on every frame. Remembers one signature; a different one starts over.
struct PixelBufferPoolFailureGate: Equatable {
    static let attemptLimit = 3
    private var signature: String?
    private var failures = 0

    func isBlocked(_ signature: String) -> Bool {
        self.signature == signature && failures >= Self.attemptLimit
    }

    /// Returns true exactly once, when this failure reaches the limit (the caller logs then).
    mutating func recordFailure(_ signature: String) -> Bool {
        if self.signature != signature { self.signature = signature; failures = 0 }
        failures += 1
        return failures == Self.attemptLimit
    }

    mutating func recordSuccess() { signature = nil; failures = 0 }
}


/// D open item: the GPU `waitUntilCompleted` paths must not run once the app is in the background (iOS
/// rejects the work and the wait only stalls the capture queue). A frame that arrives then is dropped.
/// Thread-safe flag fed by the app lifecycle notifications; true until the app has entered the background.
enum GPUForegroundGate {
    private static let foreground = OSAllocatedUnfairLock(initialState: true)
    private static let observers: [NSObjectProtocol] = {
        let center = NotificationCenter.default
        return [
            center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: nil) { _ in
                foreground.withLock { $0 = false }
            },
            center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: nil) { _ in
                foreground.withLock { $0 = true }
            }
        ]
    }()

    /// False once the app is in the background; the caller returns without committing GPU work.
    static var allowsGPUWait: Bool {
        _ = observers
        return foreground.withLock { $0 }
    }

    /// For tests.
    static func setForeground(_ value: Bool) { _ = observers; foreground.withLock { $0 = value } }
}
