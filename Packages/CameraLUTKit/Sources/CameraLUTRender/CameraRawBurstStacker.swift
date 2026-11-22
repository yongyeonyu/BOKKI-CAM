import CoreGraphics
import CoreImage
import CoreVideo
import Foundation

/// RAWSTACK1122: how many Bayer frames one shutter press takes and how they are exposed.
public enum RawBurstStackMode: String, CaseIterable, Codable, Sendable {
    /// One frame, developed as before.
    case off
    /// Three frames at the same exposure: less noise, same highlights.
    case uniform3
    /// The metered frame, one two stops under for the highlights, one a stop over for the shadows.
    case hdrBracket3

    /// Exposure bias of each frame in stops. The first frame is the reference: it is taken first,
    /// so it is the moment the shutter was pressed, and every other frame is fitted to it.
    public var exposureBiases: [Float] {
        switch self {
        case .off: [0]
        case .uniform3: [0, 0, 0]
        case .hdrBracket3: [0, -2, 1]
        }
    }

    public var frameCount: Int { exposureBiases.count }
    public static let referenceIndex = 0
    /// The stacker never takes more than this many frames (memory: one 12 MP frame is 96 MB).
    public static let maximumFrameCount = 4
}

/// One developed frame of a burst: scene light with no shoulder and no clipping removed
/// (`CameraBayerDebayer.linearImage` with rolloff 0), and how it was exposed against the others.
public struct RawBurstFrame {
    public var image: CIImage
    /// Stops against the metered exposure; only differences between frames matter.
    public var exposureBias: Float

    public init(image: CIImage, exposureBias: Float = 0) {
        self.image = image
        self.exposureBias = exposureBias.isFinite ? min(max(exposureBias, -8), 8) : 0
    }
}

public struct RawBurstStackOptions: Equatable, Sendable {
    /// A frame's own value at or above this is a clipped photosite and is not averaged in.
    public var clipLevel: Float
    /// Relative difference from the reference where a frame starts to lose weight, and where it has none.
    public var ghostStart: Float
    public var ghostEnd: Float
    /// Added to the level the difference is measured against, so shadow noise is not read as motion.
    public var noiseFloor: Float
    /// Finds each frame's shift against the reference; off leaves the frames where they are.
    public var aligns: Bool

    public init(
        clipLevel: Float = 0.95, ghostStart: Float = 0.08, ghostEnd: Float = 0.2, noiseFloor: Float = 0.02,
        aligns: Bool = true
    ) {
        self.clipLevel = clipLevel.isFinite ? min(max(clipLevel, 0.2), 4) : 0.95
        let start = ghostStart.isFinite ? min(max(ghostStart, 0.01), 1) : 0.08
        self.ghostStart = start
        self.ghostEnd = ghostEnd.isFinite ? max(ghostEnd, start + 0.01) : start + 0.12
        self.noiseFloor = noiseFloor.isFinite ? min(max(noiseFloor, 0.0001), 1) : 0.02
        self.aligns = aligns
    }

    public static let standard = RawBurstStackOptions()
}

public struct RawBurstStackResult {
    /// The merged frame, same extent and scale as the reference, held in a 16-bit float buffer.
    /// Values above 1 are highlights the under-exposed frame kept; give it to `CameraFilmRolloff`.
    public let image: CIImage
    /// Frames that went into the merge, the reference included.
    public let mergedFrameCount: Int
    /// The shift applied to each input frame in pixels (Core Image axes); zero for the reference
    /// and for frames that were left out.
    public let offsets: [CGVector]
}

/// RAWSTACK1122: merges 2...4 developed Bayer frames into one. Each frame is brought to the
/// reference's exposure and position; where it still differs from the reference (something moved)
/// it gets no weight, so the reference alone shows there. Still areas are averaged, weighted by
/// exposure. A clipped value is never averaged in, and where the reference itself clipped, a darker
/// frame that kept the highlight takes over.
public enum CameraRawBurstStacker {
    /// 16-bit float throughout, in extended linear sRGB, so highlights above 1 survive the merge.
    public static let context: CIContext = {
        var options: [CIContextOption: Any] = [.workingFormat: CIFormat.RGBAh, .cacheIntermediates: false]
        if let space = CGColorSpace(name: CGColorSpace.extendedLinearSRGB) { options[.workingColorSpace] = space }
        return CIContext(options: options)
    }()

    public static func stack(
        _ frames: [RawBurstFrame], referenceIndex: Int = RawBurstStackMode.referenceIndex,
        options: RawBurstStackOptions = .standard, context: CIContext = CameraRawBurstStacker.context
    ) -> RawBurstStackResult? {
        guard frames.indices.contains(referenceIndex) else { return nil }
        let referenceFrame = frames[referenceIndex]
        let extent = referenceFrame.image.extent
        guard !extent.isEmpty, !extent.isInfinite, extent.width >= 8, extent.height >= 8 else { return nil }
        // Everything below works with the frame's corner at the origin.
        let toOrigin = CGAffineTransform(translationX: -extent.minX, y: -extent.minY)
        let canvas = CGRect(origin: .zero, size: extent.size)
        var offsets = [CGVector](repeating: .zero, count: frames.count)
        guard let seedKernel, let sameKernel, let addKernel, let resolveKernel,
              let reference = sanitized(referenceFrame.image.transformed(by: toOrigin)),
              let referenceProbe = Probe(reference, gain: 1, canvas: canvas, context: context),
              var sum = seedKernel.apply(extent: canvas, arguments: [reference, options.clipLevel]) else { return nil }
        let referencePlanes = options.aligns
            ? AlignmentPlanes(reference, probe: referenceProbe, gain: 1, canvas: canvas, context: context) : nil

        var merged = 1
        for (index, frame) in frames.enumerated() where index != referenceIndex && merged < RawBurstStackMode.maximumFrameCount {
            guard frame.image.extent == extent, let clean = sanitized(frame.image.transformed(by: toOrigin)) else { continue }
            let stops = frame.exposureBias - referenceFrame.exposureBias
            // Brings the frame to the reference's exposure; a frame exposed longer carries less
            // noise at the same scene level, so it counts for more.
            let gain = pow(2, -stops)
            let weight = min(max(pow(2, stops), 1.0 / 16), 16)
            guard let probe = Probe(clean, gain: gain, canvas: canvas, context: context) else { continue }
            var shift = CGVector.zero
            if let referencePlanes,
               let planes = AlignmentPlanes(clean, probe: probe, gain: gain, canvas: canvas, context: context) {
                shift = referencePlanes.offset(of: planes)
            }
            offsets[index] = shift
            let moved = shift == .zero ? clean
                : clean.transformed(by: CGAffineTransform(translationX: shift.dx, y: shift.dy)).clampedToExtent().cropped(to: canvas)
            let scale = probe.scale
            let movedProbe = probe.image
                .transformed(by: CGAffineTransform(translationX: shift.dx * scale, y: shift.dy * scale))
                .clampedToExtent().cropped(to: probe.image.extent)
            guard let same = sameKernel.apply(extent: probe.image.extent, arguments: [
                referenceProbe.image, movedProbe, options.clipLevel, options.ghostStart, options.ghostEnd, options.noiseFloor
            ]) else { continue }
            // The test is taken at its lowest over a small neighbourhood, so the soft edge of
            // something that moved is left out with it; then it is brought back to full size.
            let reach = scale < 1 ? 3 : 5
            let eroded = same.clampedToExtent()
                .applyingFilter("CIMorphologyRectangleMinimum", parameters: ["inputWidth": reach, "inputHeight": reach])
                .transformed(by: CGAffineTransform(scaleX: 1 / scale, y: 1 / scale))
                .cropped(to: canvas)
            guard let next = addKernel.apply(
                extent: canvas, arguments: [sum, moved, eroded, gain, weight, options.clipLevel]) else { continue }
            sum = next
            merged += 1
        }
        guard let resolved = resolveKernel.apply(extent: canvas, arguments: [sum, reference]),
              let image = rendered(resolved, canvas: canvas, context: context) else { return nil }
        return RawBurstStackResult(
            image: image.transformed(by: CGAffineTransform(translationX: extent.minX, y: extent.minY)),
            mergedFrameCount: merged, offsets: offsets)
    }

    // MARK: - Kernels

    /// Not-a-number and infinite samples become finite before anything reads a neighbour.
    private static let sanitizeKernel = try? CIColorKernel(source: """
    kernel vec4 stackSanitize(__sample s) {
        vec3 c = clamp(s.rgb, vec3(-4.0), vec3(64.0));
        c = vec3(c.r == c.r ? c.r : 0.0, c.g == c.g ? c.g : 0.0, c.b == c.b ? c.b : 0.0);
        return vec4(c, 1.0);
    }
    """)

    /// rgb is the weighted sum, alpha the weight so far. A clipped reference keeps a little weight
    /// so the sum is never empty.
    private static let seedKernel = try? CIColorKernel(source: """
    kernel vec4 stackSeed(__sample ref, float clip) {
        float peak = max(ref.r, max(ref.g, ref.b));
        float w = max(1.0 - smoothstep(clip - 0.1, clip, peak), 0.002);
        return vec4(ref.rgb * w, w);
    }
    """)

    /// What the motion test and the alignment read: red is brightness at the reference's exposure,
    /// green the frame's own highest channel (for clipping).
    private static let probeKernel = try? CIColorKernel(source: """
    kernel vec4 stackProbe(__sample s, float gain) {
        float l = max(dot(s.rgb, vec3(0.2126, 0.7152, 0.0722)), 0.0) * gain;
        return vec4(l, max(s.r, max(s.g, s.b)), 0.0, 1.0);
    }
    """)

    /// On probes: 1 where the frame shows the same thing as the reference, 0 where something moved.
    private static let sameKernel = try? CIColorKernel(source: """
    kernel vec4 stackSame(__sample ref, __sample frame, float clip, float ghostStart, float ghostEnd, float noiseFloor) {
        float refClipped = smoothstep(clip - 0.1, clip, ref.g);
        float lr = max(ref.r, 0.0);
        float lf = max(frame.r, 0.0);
        float same = 1.0 - smoothstep(ghostStart, ghostEnd, abs(lf - lr) / (noiseFloor + max(lr, lf)));
        // Where the reference clipped, a frame that is brighter there is the missing highlight, not motion.
        same = mix(same, step(lr * 0.9, lf), refClipped);
        return vec4(vec3(same), 1.0);
    }
    """)

    private static let addKernel = try? CIColorKernel(source: """
    kernel vec4 stackAdd(__sample sum, __sample frame, __sample same, float gain, float weight, float clip) {
        float frameClipped = smoothstep(clip - 0.1, clip, max(frame.r, max(frame.g, frame.b)));
        float w = weight * clamp(same.r, 0.0, 1.0) * (1.0 - frameClipped);
        w = w == w ? w : 0.0;
        vec3 add = frame.rgb * gain * w;
        return w > 0.0 ? vec4(sum.rgb + add, sum.a + w) : sum;
    }
    """)

    private static let resolveKernel = try? CIColorKernel(source: """
    kernel vec4 stackResolve(__sample sum, __sample ref) {
        vec3 c = sum.a > 0.0001 ? sum.rgb / sum.a : ref.rgb;
        return vec4(c, 1.0);
    }
    """)

    /// Brightness as the matcher compares it: square root, so highlights do not outvote the rest.
    private static let toneKernel = try? CIColorKernel(source: """
    kernel vec4 stackTone(__sample s) { return vec4(vec3(sqrt(clamp(s.r, 0.0, 1.0))), 1.0); }
    """)

    private static func sanitized(_ image: CIImage) -> CIImage? {
        sanitizeKernel?.apply(extent: image.extent, arguments: [image])
    }

    private static let bandHeight: CGFloat = 512

    private static func rendered(_ image: CIImage, canvas: CGRect, context: CIContext) -> CIImage? {
        guard let space = CGColorSpace(name: CGColorSpace.extendedLinearSRGB) else { return nil }
        var buffer: CVPixelBuffer?
        let attributes: [CFString: Any] = [
            kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary, kCVPixelBufferMetalCompatibilityKey: true
        ]
        guard CVPixelBufferCreate(
            kCFAllocatorDefault, Int(canvas.width.rounded()), Int(canvas.height.rounded()),
            kCVPixelFormatType_64RGBAHalf, attributes as CFDictionary, &buffer) == kCVReturnSuccess, let buffer else { return nil }
        // In bands: Core Image then keeps its working copies band-sized instead of frame-sized.
        let destination = CIRenderDestination(pixelBuffer: buffer)
        destination.colorSpace = space
        destination.alphaMode = .none
        var y = canvas.minY
        while y < canvas.maxY {
            let band = CGRect(x: canvas.minX, y: y, width: canvas.width, height: min(bandHeight, canvas.maxY - y))
            guard let task = try? context.startTask(
                toRender: image, from: band, to: destination, at: CGPoint(x: band.minX - canvas.minX, y: band.minY - canvas.minY)),
                  (try? task.waitUntilCompleted()) != nil else { return nil }
            y = band.maxY
        }
        return CIImage(cvPixelBuffer: buffer, options: [.colorSpace: space])
    }

    /// A frame's brightness and peak at a size the motion test can afford: a quarter of a large
    /// frame (so three 12 MP frames need megabytes here, not hundreds), softened so the test
    /// compares areas and not single noisy photosites. Held in its own small buffer.
    struct Probe {
        let image: CIImage
        let scale: CGFloat

        init?(_ frame: CIImage, gain: Float, canvas: CGRect, context: CIContext) {
            guard let probeKernel = CameraRawBurstStacker.probeKernel,
                  let full = probeKernel.apply(extent: canvas, arguments: [frame, gain]) else { return nil }
            let long = max(canvas.width, canvas.height)
            scale = long > 2048 ? 0.25 : (long > 1024 ? 0.5 : 1)
            var small = full
            if scale < 1 {
                small = full.clampedToExtent().applyingFilter(
                    "CILanczosScaleTransform", parameters: [kCIInputScaleKey: scale, kCIInputAspectRatioKey: 1])
            }
            let size = CGRect(
                x: 0, y: 0, width: (canvas.width * scale).rounded(.down), height: (canvas.height * scale).rounded(.down))
            guard size.width >= 8, size.height >= 8 else { return nil }
            let blurred = small.clampedToExtent().applyingGaussianBlur(sigma: scale < 1 ? 0.8 : 2).cropped(to: size)
            guard let soft = CameraRawBurstStacker.sanitized(blurred), let held = CameraRawBurstStacker.rendered(soft, canvas: size, context: context) else { return nil }
            image = held
        }
    }

    // MARK: - Alignment

    /// Block matching on small brightness planes, coarse to fine: the whole frame about 256 pixels
    /// wide, the probe, then the centre of the frame at full size. Whole pixels only; what is left
    /// over (rotation, parallax, sub-pixel shift) is handled by the motion test.
    struct AlignmentPlanes {
        struct Level {
            /// Plane pixels per frame pixel.
            let scale: CGFloat
            let width: Int
            let height: Int
            let radius: Int
            let plane: [Float]
        }

        let levels: [Level]

        init?(_ frame: CIImage, probe: Probe, gain: Float, canvas: CGRect, context: CIContext) {
            guard let toneKernel = CameraRawBurstStacker.toneKernel, let probeKernel = CameraRawBurstStacker.probeKernel,
                  let toned = toneKernel.apply(extent: probe.image.extent, arguments: [probe.image]) else { return nil }
            let long = max(canvas.width, canvas.height)
            var built: [Level] = []
            var previous: CGFloat?
            func add(_ image: CIImage, scale: CGFloat) -> Bool {
                let radius = previous.map { Int(ceil(scale / $0)) + 1 } ?? 8
                guard let level = Self.level(image, scale: scale, radius: radius, context: context) else { return false }
                built.append(level)
                previous = scale
                return true
            }
            if long > 384 {
                let scale = 256 / long
                let coarse = toned.clampedToExtent().applyingFilter(
                    "CILanczosScaleTransform", parameters: [kCIInputScaleKey: scale / probe.scale, kCIInputAspectRatioKey: 1])
                    .cropped(to: CGRect(x: 0, y: 0, width: (canvas.width * scale).rounded(.down), height: (canvas.height * scale).rounded(.down)))
                guard add(coarse, scale: scale) else { return nil }
            }
            if probe.scale < 1 { guard add(toned, scale: probe.scale) else { return nil } }
            let side = min(1024, canvas.width, canvas.height).rounded(.down)
            let centre = CGRect(
                x: (canvas.midX - side / 2).rounded(), y: (canvas.midY - side / 2).rounded(), width: side, height: side)
            guard let luma = probeKernel.apply(extent: canvas, arguments: [frame, gain]),
                  let fine = toneKernel.apply(extent: canvas, arguments: [luma]) else { return nil }
            let cropped = fine.cropped(to: centre)
                .transformed(by: CGAffineTransform(translationX: -centre.minX, y: -centre.minY))
            guard add(cropped, scale: 1) else { return nil }
            levels = built
        }

        /// The translation (Core Image axes, frame pixels) that puts `moving` on this frame.
        func offset(of moving: AlignmentPlanes) -> CGVector {
            var dx = 0.0, dy = 0.0   // frame pixels, bitmap axes (y down)
            for (level, other) in zip(levels, moving.levels) where level.width == other.width && level.height == other.height {
                let base = (Int((dx * level.scale).rounded()), Int((dy * level.scale).rounded()))
                guard let best = Self.bestShift(
                    reference: level.plane, moving: other.plane, width: level.width, height: level.height,
                    around: base, radius: level.radius) else { continue }
                dx = Double(best.0) / level.scale
                dy = Double(best.1) / level.scale
            }
            // Bitmap rows run down, Core Image's up.
            return CGVector(dx: dx.rounded(), dy: -dy.rounded())
        }

        private static func level(_ image: CIImage, scale: CGFloat, radius: Int, context: CIContext) -> Level? {
            let width = Int(image.extent.width.rounded(.down)), height = Int(image.extent.height.rounded(.down))
            guard width >= 8, height >= 8, !image.extent.isInfinite else { return nil }
            var values = [Float](repeating: 0, count: width * height)
            values.withUnsafeMutableBytes { bytes in
                guard let base = bytes.baseAddress else { return }
                context.render(
                    image, toBitmap: base, rowBytes: width * MemoryLayout<Float>.stride,
                    bounds: CGRect(x: image.extent.minX, y: image.extent.minY, width: CGFloat(width), height: CGFloat(height)),
                    format: .Rf, colorSpace: nil)
            }
            // A sample that is not a number would make every comparison it is part of false.
            for index in values.indices where !(values[index] >= 0 && values[index] <= 1) { values[index] = 0 }
            return Level(scale: scale, width: width, height: height, radius: radius, plane: values)
        }

        /// The (dx, dy) for which `moving` shifted by it differs least from `reference`: the mean
        /// absolute difference over the part both cover, on a checkerboard of samples (half of them, with
        /// odd and even rows and columns both seen, so a one-pixel shift never hides).
        static func bestShift(
            reference: [Float], moving: [Float], width: Int, height: Int, around base: (Int, Int), radius: Int
        ) -> (Int, Int)? {
            let margin = radius + max(abs(base.0), abs(base.1))
            guard width - 2 * margin >= 8, height - 2 * margin >= 8,
                  reference.count == width * height, moving.count == width * height else { return nil }
            var best = base
            var bestCost = Float.greatestFiniteMagnitude
            reference.withUnsafeBufferPointer { ref in
                moving.withUnsafeBufferPointer { mov in
                    for dy in (base.1 - radius)...(base.1 + radius) {
                        for dx in (base.0 - radius)...(base.0 + radius) {
                            var cost: Float = 0
                            var y = margin
                            while y < height - margin {
                                let refRow = y * width, movRow = (y - dy) * width - dx
                                var x = margin + (y & 1)
                                while x < width - margin {
                                    // Capped, so a few wild samples cannot outvote the picture.
                                    cost += min(abs(ref[refRow + x] - mov[movRow + x]), 0.25)
                                    x += 2
                                }
                                y += 1
                            }
                            // Ties go to the smaller shift.
                            let distance = Float(abs(dx) + abs(dy)) * 1e-6
                            if cost + distance < bestCost {
                                bestCost = cost + distance
                                best = (dx, dy)
                            }
                        }
                    }
                }
            }
            return bestCost.isFinite ? best : nil
        }
    }
}
