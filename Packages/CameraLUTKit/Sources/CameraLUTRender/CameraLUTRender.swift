import CameraContracts
import CameraLUTCore
import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum CameraLUTRenderError: Error, Equatable, LocalizedError, Sendable {
    case unsupportedOneDimensionalLUT
    case invalidColorContract
    case colorSpaceUnavailable(CameraColorGamut, CameraTransferFunction)
    case filterUnavailable
    case outputUnavailable
    case tenBitEncodingRequiresFileDestination

    public var errorDescription: String? {
        switch self {
        case .unsupportedOneDimensionalLUT:
            "A 1D LUT is not supported by the image renderer."
        case .invalidColorContract:
            "The requested combination of color space, bit depth and dynamic range is not available."
        case .colorSpaceUnavailable(let gamut, let transferFunction):
            "The color space could not be created: \(gamut.rawValue)/\(transferFunction.rawValue)"
        case .filterUnavailable:
            "The Core Image LUT filter could not be created."
        case .outputUnavailable:
            "The LUT processing result could not be created."
        case .tenBitEncodingRequiresFileDestination:
            "10-bit HEIF must be encoded to a file destination."
        }
    }
}

public struct CameraPreparedLUTCube: Equatable, Sendable {
    public let identifier: String
    public let dimension: Int
    public let fingerprint: UInt64
    public let rgbaFloatData: Data

    public init(identifier: String, dimension: Int, fingerprint: UInt64, rgbaFloatData: Data) {
        self.identifier = identifier
        self.dimension = dimension
        self.fingerprint = fingerprint
        self.rgbaFloatData = rgbaFloatData
    }
}

/// An auxiliary image (an HDR gain map) taken from a source file, to be attached to an output.
public struct CameraLUTAuxiliaryImage: @unchecked Sendable {
    public let type: CFString
    public let info: CFDictionary

    public init(type: CFString, info: CFDictionary) {
        self.type = type
        self.info = info
    }

    /// The source's HDR gain map (Apple's or the ISO one), if it has one.
    public static func gainMap(from source: CGImageSource, at index: Int = 0) -> CameraLUTAuxiliaryImage? {
        for type in [kCGImageAuxiliaryDataTypeISOGainMap, kCGImageAuxiliaryDataTypeHDRGainMap] {
            if let info = CGImageSourceCopyAuxiliaryDataInfoAtIndex(source, index, type) {
                return CameraLUTAuxiliaryImage(type: type, info: info)
            }
        }
        return nil
    }

    public static func gainMap(inImageData data: Data) -> CameraLUTAuxiliaryImage? {
        CGImageSourceCreateWithData(data as CFData, nil).flatMap { gainMap(from: $0) }
    }
}

public final class CameraLUTRenderer: @unchecked Sendable {
    public static let shared = CameraLUTRenderer()

    /// The colour space a bundled `.cube` look is authored in.
    ///
    /// Display-referred cube files declare `DOMAIN_MIN 0 0 0` and
    /// `DOMAIN_MAX 1 1 1` over Rec.709/sRGB display encoding. `CIColorCubeWithColorSpace`
    /// converts the input image into the cube's domain, applies the cube, and
    /// converts the result back, so this domain has to be the space the cube was
    /// authored in — not the pipeline's working space.
    ///
    /// Feeding it Display P3 made the conversion hand the cube P3-encoded
    /// coordinates, which are numerically compressed for saturated colours
    /// (Rec.709 green 0.46/0.98/0.30 arrives as 0.46/0.98/0.30 in sRGB but as
    /// 0.19/0.98/0.31 in P3). The look was therefore evaluated further down its
    /// curve than intended and rendered visibly darker and more saturated than
    /// the same cube applied on Rec.709 coordinates.
    public static let cubeInputColorSpace: CGColorSpace =
        CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

    private let context: CIContext
    private let cacheLock = NSLock()
    private var preparedCubes: [UInt64: CameraPreparedLUTCube] = [:]
    /// Least recently used first; `preparedCubes` keeps at most `preparedCubeLimit` (a 33³ float cube is
    /// ~575 KB, a 65³ one ~4.4 MB, and every imported or tuned look used to stay for the process's life).
    private var preparedCubeOrder: [UInt64] = []
    /// LUTSOKCHO1130: the prepared second tables, by look and table version (`CameraLUTSplit.entry`).
    /// LUTBACK1209: only the fingerprint is kept here; the table itself lives in `preparedCubes`, so it leaves with
    /// the other least-recently-used tables instead of staying for the process's life.
    private var preparedBacks: [String: (version: Int, fingerprint: UInt64)] = [:]
    static let preparedCubeLimit = 8
    var preparedCubeCount: Int { cacheLock.withLock { preparedCubes.count } }

    /// Call with `cacheLock` held.
    private func touchPreparedCube(_ fingerprint: UInt64) {
        if let index = preparedCubeOrder.firstIndex(of: fingerprint) { preparedCubeOrder.remove(at: index) }
        preparedCubeOrder.append(fingerprint)
        while preparedCubeOrder.count > Self.preparedCubeLimit {
            preparedCubes[preparedCubeOrder.removeFirst()] = nil
        }
    }

    public init(context: CIContext = CIContext(options: [.cacheIntermediates: false])) {
        self.context = context
    }

    public func prepare(_ lut: CubeLUT) throws -> CameraPreparedLUTCube {
        guard lut.descriptor.dimension == .threeD else {
            throw CameraLUTRenderError.unsupportedOneDimensionalLUT
        }
        let fingerprint = Self.fingerprint(of: lut)
        cacheLock.lock()
        if let cached = preparedCubes[fingerprint] {
            touchPreparedCube(fingerprint)
            cacheLock.unlock()
            return cached
        }
        cacheLock.unlock()

        let prepared = CameraPreparedLUTCube(
            identifier: lut.descriptor.identifier,
            dimension: lut.descriptor.size,
            fingerprint: fingerprint,
            rgbaFloatData: Self.rgbaFloatData(lut.values)
        )
        cacheLock.lock()
        preparedCubes[fingerprint] = prepared
        touchPreparedCube(fingerprint)
        cacheLock.unlock()
        return prepared
    }

    public func filteredImage(
        _ input: CIImage,
        lut: CubeLUT,
        intensity: Double,
        colorContract: CameraImageColorContract = .displayP3SDR,
        preparedCube: CameraPreparedLUTCube? = nil,
        canvas: CGRect? = nil,
        faces: [CGRect] = [],
        faceColors: CameraLUTFaceColors? = nil,   // LUTFACE1102: nil corrects at full weight
        sensor: CameraLUTSensorContext? = nil,
        includesFinish: Bool = true,   // SAVEHW1101: the live grade bakes the colour part alone
        recipeTable: CameraLUTRecipeTable = .off,   // LITE1103: a table cannot hold values past 1, so SDR only
        includesCorrection: Bool = true,   // CALIBVERIFY1102: false to judge the look on a given colour
        division: CameraLUTDivision = .automatic,
        adaptiveLook: Bool = false,
        capture: CameraAdaptiveLook.Capture? = nil
    ) throws -> CIImage {
        try validate(colorContract)
        let amount = LUTIntensity.clamped(intensity)
        guard amount > 0, lut.descriptor.identifier != "identity" else { return input }
        let adapt = adaptiveLook && CameraAdaptiveLook.supports(lut) && colorContract.input.dynamicRange == .sdr
            && colorContract.output.dynamicRange == .sdr && colorContract.working.dynamicRange == .sdr
        // Otaru's bright-neutral shoulder already reduces movie luminance. Applying
        // the full midtone adjustment as well made snow darker than the still.
        let movieAmount = lut.descriptor.identifier == "shotguide-otaru_snow" ? amount * 0.55 : amount
        let cameraInput = adapt && capture == .video
            ? CameraAdaptiveLook.matchMovie(input, amount: movieAmount) : input
        // CALIB1101 / CALIBLUT1101: this look's measured colour correction comes before it.
        let corrected = includesCorrection
            ? CameraLUTInputCorrection.corrected(cameraInput, lutID: CameraLUTRecipe.baseIdentifier(lut.descriptor.identifier))
            : cameraInput
        // LUTRECIPE1102: the look's colour formula works on the camera's colours, before its cube.
        let recipe = CameraLUTRecipe.recipe(forIdentifier: lut.descriptor.identifier)
        let table = colorContract.input.dynamicRange == .hdr || adapt ? CameraLUTRecipeTable.off : recipeTable
        let source = recipe?.applyTable(to: corrected, amount: amount, mode: table) ?? corrected
        let replacesCube = recipe?.replacesCube == true
        // Trust a caller-supplied preparedCube without re-fingerprinting the
        // full 64^3 cube: hashing ~786k floats on every call is a per-frame
        // hotspot in the video LUT bake. Only recompute the fingerprint when no
        // prepared cube was passed (still-image / cold paths).
        // STABOPT1214 (3-5): lazily prepare the 3D cube so formula-only looks (`replacesCube`)
        // do not hash, convert, or evict LRU slots unless face-color or sensor adaptation needs it.
        var cachedPrepared: CameraPreparedLUTCube? = preparedCube
        func resolvePrepared() throws -> CameraPreparedLUTCube {
            if let cachedPrepared { return cachedPrepared }
            let created = try prepare(lut)
            cachedPrepared = created
            return created
        }
        var cubed: CIImage
        if replacesCube {
            cubed = source
        } else {
            cubed = try Self.cubeStage(source, cube: try resolvePrepared())
        }
        // LUTSOKCHO1130: a two-table look gives what is behind the subject its second table. The division needs the
        // whole picture, so it goes with the finish: the live grade's lattice holds the look's own table alone.
        let whole = canvas ?? source.extent
        if includesFinish, !replacesCube, !whole.isInfinite,
           let back = CameraLUTSplit.entry(forIdentifier: lut.descriptor.identifier) {
            let mask: CIImage? = switch division {
            case .automatic: CameraLUTSplit.mask(for: input, canvas: whole)
            case .mask(let given): CameraLUTSplit.fitted(given, to: whole)
            case .off: nil
            }
            if let mask {
                cubed = CameraLUTSplit.blend(front: cubed, back: try Self.cubeStage(source, cube: try preparedBack(back, for: lut)),
                                             mask: mask, canvas: whole)
            }
        }
        func blended(_ lighter: Double) -> CIImage {
            // A formula-only look scales the formula itself; the frame's own pass is `source`.
            if replacesCube, let recipe {
                return lighter == amount ? source : recipe.applyTable(to: corrected, amount: lighter, mode: table)
            }
            let amount = lighter
            guard amount < 1 else { return cubed }
            let mask = CIImage(color: CIColor(red: 1, green: 1, blue: 1, alpha: amount)).cropped(to: source.extent)
            return cubed.applyingFilter("CIBlendWithAlphaMask", parameters: [
                kCIInputBackgroundImageKey: source, kCIInputMaskImageKey: mask
            ])
        }
        var output = blended(amount)
        // LUTFACE1101: faces get the look more lightly (one more cube-free blend, no second cube pass).
        let frame = canvas ?? source.extent
        if !faces.isEmpty, !frame.isInfinite,
           let strength = CameraLUTFaceGuard.strength(forIdentifier: lut.descriptor.identifier),
           let faceMask = CameraLUTFaceGuard.mask(faces: faces, canvas: frame) {
            let weight: Double
            if let faceColors {
                weight = CameraLUTFaceGuard.weight(colors: faceColors, cube: try resolvePrepared(), amount: amount)
            } else {
                weight = 1
            }
            let region = CameraLUTFaceGuard.region(faces: faces, canvas: frame)
            if weight > 0.01, !region.isEmpty {
                // LUTFACE1103 (user: slow on iPhone 11): the second blend renders only around the faces,
                // not over the whole frame.
                // LUTRECIPE1102: a formula is not linear in its amount, so a formula-only look mixes in the
                // lighter render by the weight, as the live grade's two lattices do.
                let lighter = replacesCube ? blended(amount * (1 - strength)) : blended(amount * (1 - strength * weight))
                let mask = replacesCube
                    ? faceMask.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: weight)])
                    : faceMask
                output = lighter.cropped(to: region)
                    .applyingFilter("CIBlendWithAlphaMask", parameters: [
                        kCIInputBackgroundImageKey: output.cropped(to: region),
                        kCIInputMaskImageKey: mask.cropped(to: region)
                    ])
                    .cropped(to: region)
                    .composited(over: output)
            }
        }
        // FACEGLOW1102: the look's soft glow, faces only.
        if !faces.isEmpty, !frame.isInfinite, let glow = CameraLUTFaceGuard.softGlow(forIdentifier: lut.descriptor.identifier) {
            output = CameraLUTFaceGuard.softGlow(output, strength: glow * amount, faces: faces, canvas: frame)
        }
        // SENSLUT1101: corrections from the sensor's gain and white balance for this picture.
        if let sensor, !frame.isInfinite {
            output = CameraLUTSensorAdaptation.apply(to: output, cube: try resolvePrepared(), context: sensor,
                                                     amount: amount, canvas: frame)
        }
        if adapt, !frame.isInfinite, !frame.isEmpty {
            output = CameraAdaptiveLook.apply(output, source: corrected.cropped(to: frame),
                id: lut.descriptor.identifier, amount: amount, capture: capture)
        }
        // LUTFORM1101: the look's position-dependent part (vignette, bloom, halation, paper).
        if includesFinish, let finish = CameraLUTFinish.finish(forIdentifier: lut.descriptor.identifier) {
            output = finish.apply(to: output, canvas: canvas ?? source.extent, amount: amount)
        }
        return output.cropped(to: source.extent)
    }

    /// A look's second table prepared once per table version: the viewfinder draws a two-table look every frame.
    private func preparedBack(_ back: (cube: CubeLUT, version: Int), for lut: CubeLUT) throws -> CameraPreparedLUTCube {
        let key = CameraLUTRecipe.baseIdentifier(lut.descriptor.identifier)
        let kept: CameraPreparedLUTCube? = cacheLock.withLock {
            guard let entry = preparedBacks[key], entry.version == back.version,
                  let cube = preparedCubes[entry.fingerprint] else { return nil }
            touchPreparedCube(entry.fingerprint)
            return cube
        }
        if let kept { return kept }
        let prepared = try prepare(back.cube)
        cacheLock.withLock { preparedBacks[key] = (back.version, prepared.fingerprint) }
        return prepared
    }

    /// The cube itself. HDRCUBE1116: highlights above 1 and colours outside the cube's gamut are kept
    /// (`CameraLUTCubeRange`); a colour inside 0…1 gets exactly the cube's value.
    static func cubeStage(_ source: CIImage, cube prepared: CameraPreparedLUTCube) throws -> CIImage {
        var failure: CameraLUTRenderError?
        let output = CameraLUTCubeRange.apply(source, domain: .sRGB) { image in
            do { return try clippedCubeStage(image, cube: prepared) } catch {
                failure = error as? CameraLUTRenderError
                return nil
            }
        }
        if let failure { throw failure }
        guard let output else { throw CameraLUTRenderError.outputUnavailable }
        return output
    }

    /// The cube as Core Image applies it: clamped to 0…1 of `cubeInputColorSpace`.
    static func clippedCubeStage(_ source: CIImage, cube prepared: CameraPreparedLUTCube) throws -> CIImage {
        guard let filter = CIFilter(name: "CIColorCubeWithColorSpace") else {
            throw CameraLUTRenderError.filterUnavailable
        }
        filter.setValue(source, forKey: kCIInputImageKey)
        filter.setValue(prepared.dimension, forKey: "inputCubeDimension")
        filter.setValue(prepared.rgbaFloatData, forKey: "inputCubeData")
        // The cube domain is a property of the look, not of the pipeline. Using
        // `colorContract.working` here applied Rec.709-authored cubes on
        // Display P3 coordinates and darkened/saturated the rendered image.
        filter.setValue(Self.cubeInputColorSpace, forKey: "inputColorSpace")
        guard let output = filter.outputImage else {
            throw CameraLUTRenderError.outputUnavailable
        }
        return output
    }

    public func filteredImage(
        _ source: CIImage,
        selection: LUTSelectionSnapshot,
        library: LUTLibrary,
        colorContract: CameraImageColorContract = .displayP3SDR,
        preparedCube: CameraPreparedLUTCube? = nil
    ) throws -> CIImage {
        let resolved = library.resolve(selection)
        return try filteredImage(
            source,
            lut: resolved.lut,
            intensity: resolved.selection.effectiveIntensity,
            colorContract: colorContract,
            preparedCube: preparedCube
        )
    }

    public func jpegRepresentation(
        of image: CIImage,
        colorContract: CameraImageColorContract = .displayP3SDR,
        quality: Double = 1.0,  // PHOTOQ1101 (user: no compression)
        metadata: CGImageMetadata? = nil,
        properties: [CFString: Any] = [:],
        auxiliaryImages: [CameraLUTAuxiliaryImage] = []   // COLORREF1118: e.g. the source's HDR gain map
    ) throws -> Data {
        try validate(colorContract)
        if metadata != nil || !properties.isEmpty || !auxiliaryImages.isEmpty {
            return try encodedRepresentation(
                of: image,
                type: UTType.jpeg.identifier as CFString,
                colorContract: colorContract,
                quality: quality,
                metadata: metadata,
                properties: properties,
                auxiliaryImages: auxiliaryImages
            )
        }
        guard let data = context.jpegRepresentation(
            of: image,
            colorSpace: try colorSpace(for: colorContract.output),
            options: [
                kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption:
                    LUTIntensity.clamped(quality)
            ]
        ) else {
            throw CameraLUTRenderError.outputUnavailable
        }
        return data
    }

    public func heifRepresentation(
        of image: CIImage,
        colorContract: CameraImageColorContract = .displayP3SDR,
        quality: Double = 1.0,  // PHOTOQ1101 (user: no compression)
        metadata: CGImageMetadata? = nil,
        properties: [CFString: Any] = [:],
        auxiliaryImages: [CameraLUTAuxiliaryImage] = []   // COLORREF1118: e.g. the source's HDR gain map
    ) throws -> Data {
        try validate(colorContract)
        // COLORREF1118: a 10-bit contract writes a 10-bit file (it used to be refused).
        if colorContract.output.bitDepth != .eight {
            return try heif10Representation(
                of: image, colorContract: colorContract, quality: quality,
                metadata: metadata, properties: properties, auxiliaryImages: auxiliaryImages)
        }
        if metadata != nil || !properties.isEmpty || !auxiliaryImages.isEmpty {
            return try encodedRepresentation(
                of: image,
                type: UTType.heic.identifier as CFString,
                colorContract: colorContract,
                quality: quality,
                metadata: metadata,
                properties: properties,
                auxiliaryImages: auxiliaryImages
            )
        }
        guard let data = context.heifRepresentation(
            of: image,
            format: .RGBA8,
            colorSpace: try colorSpace(for: colorContract.output),
            options: [
                kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption:
                    LUTIntensity.clamped(quality)
            ]
        ) else {
            throw CameraLUTRenderError.outputUnavailable
        }
        return data
    }

    /// COLORREF1118: a 10-bit HEIF (no banding in gradients, no quality loss against a 10-bit source).
    /// Metadata, properties and auxiliary images (a source HDR gain map) are written with it.
    public func heif10Representation(
        of image: CIImage,
        colorContract: CameraImageColorContract = .displayP3SDR,
        quality: Double = 1.0,
        metadata: CGImageMetadata? = nil,
        properties: [CFString: Any] = [:],
        auxiliaryImages: [CameraLUTAuxiliaryImage] = []
    ) throws -> Data {
        try validate(colorContract)
        let space = try colorSpace(for: colorContract.output)
        let clamped = LUTIntensity.clamped(quality)
        if metadata == nil, properties.isEmpty, auxiliaryImages.isEmpty {
            do {
                return try context.heif10Representation(
                    of: image, colorSpace: space,
                    options: [kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: clamped])
            } catch {
                throw CameraLUTRenderError.outputUnavailable
            }
        }
        // ImageIO writes a 10-bit HEIC from a 16-bit float picture.
        guard let cgImage = context.createCGImage(image, from: image.extent, format: .RGBAh, colorSpace: space) else {
            throw CameraLUTRenderError.outputUnavailable
        }
        return try encode(cgImage, type: UTType.heic.identifier as CFString, quality: clamped,
                          metadata: metadata, properties: properties, auxiliaryImages: auxiliaryImages)
    }

    public func createCGImage(
        _ image: CIImage,
        colorContract: CameraImageColorContract = .displayP3SDR
    ) throws -> CGImage {
        try validate(colorContract)
        guard let image = context.createCGImage(
            image,
            from: image.extent,
            format: try workingFormat(for: colorContract.output),
            colorSpace: try colorSpace(for: colorContract.output)
        ) else {
            throw CameraLUTRenderError.outputUnavailable
        }
        return image
    }

    public func render(
        _ image: CIImage,
        to pixelBuffer: CVPixelBuffer,
        bounds: CGRect,
        colorContract: CameraImageColorContract
    ) throws {
        try validate(colorContract)
        context.render(
            image,
            to: pixelBuffer,
            bounds: bounds,
            colorSpace: try colorSpace(for: colorContract.output)
        )
    }

    public func colorSpace(for descriptor: CameraColorDescriptor) throws -> CGColorSpace {
        try validate(descriptor)
        let name: CFString
        switch (descriptor.gamut, descriptor.transferFunction) {
        case (.sRGB, .linear): name = CGColorSpace.extendedLinearSRGB
        case (.sRGB, .sRGB), (.sRGB, .rec709): name = CGColorSpace.sRGB
        case (.displayP3, .linear): name = CGColorSpace.extendedLinearDisplayP3
        case (.displayP3, .sRGB), (.displayP3, .rec709): name = CGColorSpace.displayP3
        case (.displayP3, .pq): name = CGColorSpace.displayP3_PQ
        case (.displayP3, .hlg): name = CGColorSpace.displayP3_HLG
        case (.rec709, .pq): name = CGColorSpace.itur_709_PQ
        case (.rec709, .hlg): name = CGColorSpace.itur_709_HLG
        case (.rec709, _): name = CGColorSpace.itur_709
        case (.rec2020, .pq): name = CGColorSpace.itur_2100_PQ
        case (.rec2020, .hlg): name = CGColorSpace.itur_2100_HLG
        case (.rec2020, .linear): name = CGColorSpace.extendedLinearITUR_2020
        case (.rec2020, .sRGB): name = CGColorSpace.itur_2020_sRGBGamma
        case (.rec2020, .rec709): name = CGColorSpace.itur_2020
        case (.sRGB, .hlg), (.sRGB, .pq):
            throw CameraLUTRenderError.colorSpaceUnavailable(
                descriptor.gamut,
                descriptor.transferFunction
            )
        }
        guard let colorSpace = CGColorSpace(name: name) else {
            throw CameraLUTRenderError.colorSpaceUnavailable(
                descriptor.gamut,
                descriptor.transferFunction
            )
        }
        return colorSpace
    }

    public func workingFormat(for descriptor: CameraColorDescriptor) throws -> CIFormat {
        try validate(descriptor)
        return descriptor.bitDepth == .eight && descriptor.dynamicRange == .sdr
            ? .RGBA8
            : .RGBAh
    }

    private func validate(_ contract: CameraImageColorContract) throws {
        try validate(contract.input)
        try validate(contract.working)
        try validate(contract.output)
    }

    private func validate(_ descriptor: CameraColorDescriptor) throws {
        guard descriptor.supportsRequestedDynamicRange else {
            throw CameraLUTRenderError.invalidColorContract
        }
        let hdrTransfer = descriptor.transferFunction == .hlg || descriptor.transferFunction == .pq
        guard descriptor.dynamicRange == .hdr || !hdrTransfer else {
            throw CameraLUTRenderError.invalidColorContract
        }
    }

    private func encodedRepresentation(
        of image: CIImage,
        type: CFString,
        colorContract: CameraImageColorContract,
        quality: Double,
        metadata: CGImageMetadata?,
        properties: [CFString: Any],
        auxiliaryImages: [CameraLUTAuxiliaryImage] = []
    ) throws -> Data {
        let cgImage = try createCGImage(image, colorContract: colorContract)
        return try encode(cgImage, type: type, quality: LUTIntensity.clamped(quality),
                          metadata: metadata, properties: properties, auxiliaryImages: auxiliaryImages)
    }

    private func encode(
        _ cgImage: CGImage,
        type: CFString,
        quality: Double,
        metadata: CGImageMetadata?,
        properties: [CFString: Any],
        auxiliaryImages: [CameraLUTAuxiliaryImage]
    ) throws -> Data {
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            output,
            type,
            1,
            nil
        ) else {
            throw CameraLUTRenderError.outputUnavailable
        }
        var destinationProperties = properties
        destinationProperties[kCGImageDestinationLossyCompressionQuality] = quality
        if let metadata {
            CGImageDestinationAddImageAndMetadata(
                destination,
                cgImage,
                metadata,
                destinationProperties as CFDictionary
            )
        } else {
            CGImageDestinationAddImage(
                destination,
                cgImage,
                destinationProperties as CFDictionary
            )
        }
        for auxiliary in auxiliaryImages {
            CGImageDestinationAddAuxiliaryDataInfo(destination, auxiliary.type, auxiliary.info)
        }
        guard CGImageDestinationFinalize(destination) else {
            throw CameraLUTRenderError.outputUnavailable
        }
        return output as Data
    }

    /// ENGFILTER1202: the cube's values as RGBA floats (alpha 1), written straight into the bytes Core Image takes. The
    /// old `flatMap` made a four-element array per value and then copied the whole list again: ~6 ms of the ~8 ms a cold
    /// 65³ `prepare` took on a Mac.
    static func rgbaFloatData(_ values: [LUTRGBFloat]) -> Data {
        var data = Data(count: values.count * 4 * MemoryLayout<Float>.stride)
        data.withUnsafeMutableBytes { raw in
            let out = raw.bindMemory(to: Float.self)
            values.withUnsafeBufferPointer { values in
                for (index, value) in values.enumerated() {
                    out[index * 4] = value.red
                    out[index * 4 + 1] = value.green
                    out[index * 4 + 2] = value.blue
                    out[index * 4 + 3] = 1
                }
            }
        }
        return data
    }

    /// PERF1117: the cache key of a cube. It used to feed every byte of every value through FNV-1a (24 bytes per
    /// value: ~45 ms for a 64³ cube on a Mac, over 90 % of `prepare`). Now one multiply-and-fold per 64-bit
    /// word. The value is only an in-memory cache key and is not stored anywhere.
    private static func fingerprint(of lut: CubeLUT) -> UInt64 {
        var hash: UInt64 = 14_695_981_039_346_656_037
        @inline(__always) func combine(_ word: UInt64) {
            hash = (hash ^ word) &* 0x9E37_79B9_7F4A_7C15
            hash ^= hash >> 29
        }
        for byte in lut.descriptor.identifier.utf8 { combine(UInt64(byte)) }
        combine(UInt64(truncatingIfNeeded: lut.descriptor.size))
        combine(UInt64(truncatingIfNeeded: lut.values.count))
        lut.values.withUnsafeBufferPointer { values in
            for value in values {
                combine(UInt64(value.red.bitPattern))
                combine(UInt64(value.green.bitPattern))
                combine(UInt64(value.blue.bitPattern))
            }
        }
        return hash
    }
}
