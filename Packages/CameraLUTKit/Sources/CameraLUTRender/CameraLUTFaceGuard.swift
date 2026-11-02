import CoreGraphics
import CoreImage
import Foundation

/// The picture's colours a face correction is judged by: the largest face and the whole frame,
/// sRGB-encoded (the cube's domain), before the look.
public struct CameraLUTFaceColors: Equatable, Sendable {
    public var face: SIMD3<Double>
    public var background: SIMD3<Double>

    public init(face: SIMD3<Double>, background: SIMD3<Double>) {
        self.face = face
        self.background = background
    }
}

/// LUTFACE1101 (user: "use face recognition to tidy the face colours a look distorts"): inside each
/// detected face the look is applied more lightly, so skin keeps the look's mood without its hue
/// shift. A colour cube cannot tell skin from wood or sand of the same colour; the face position can.
/// Callers detect faces (photo once, preview and video throttled) and pass them normalized to the
/// picture (Vision's lower-left origin, 0…1). Blended through a feathered ellipse per face.
///
/// LUTFACE1102 (user: the correction is for when face and background colours differ strongly; fewer
/// looks, each working better): `weight` scales it by that difference in the graded picture.
public enum CameraLUTFaceGuard {
    /// How much of the look a face loses, 0…1, by bundled cube identifier, at full weight. Only looks
    /// that move skin colour by at least 9 a*b* units across the ten Monk tones (the rest barely touch
    /// a face), without the looks whose whole point is the face sharing the treatment (monochrome,
    /// sepia, bleach, duotone). The strongest shifts get the most back.
    static let strength: [String: Double] = [
        "shotguide-stockholm_night": 0.70,      // Stockholm (24.3)
        "shotguide-summer_platform": 0.45,      // Seoul (user)
        "shotguide-golden_years_film": 0.60,    // Rome (15.8)
        "shotguide-sydney_print": 0.50,         // Sydney (12.8, user)
        "shotguide-faded_memories": 0.50,       // Havana (12.3)
        "shotguide-hong_kong_90s": 0.60,        // Hanoi (10.9)
        // Selective colour: the face keeps some colour against the grey (user, Berlin)
        "shotguide-dublin_green": 0.45,         // Dublin (12.2)
        "shotguide-berlin_gray": 0.45,          // Berlin (10.0)
    ]

    public static func strength(forIdentifier identifier: String) -> Double? { strength[identifier] }

    /// FACESMOOTH1102 (user: natural, wrinkles gone): a pixel close to its surroundings is a wrinkle or a pore
    /// and takes the smooth copy; one far from them is an eye, a brow or a lip and stays. Compared on a
    /// perceptual scale, so shadows are judged like highlights. Some texture is always kept, or skin reads as plastic.
    private static let smoothingKernel: CIColorKernel? = try? CIColorKernel(source: """
    kernel vec4 bokkiSkinSmooth(__sample s, __sample b, float amount) {
      float ls = dot(s.rgb, vec3(0.2126, 0.7152, 0.0722));
      float lb = dot(b.rgb, vec3(0.2126, 0.7152, 0.0722));
      float d = abs(sqrt(max(ls, 0.0)) - sqrt(max(lb, 0.0)));
      return vec4(mix(s.rgb, b.rgb, amount * (1.0 - smoothstep(0.025, 0.09, d))), s.a);
    }
    """)

    /// FACEGLOW1102 (user: Seoul, faces only, a little): strength of the glow on a face, 0…1. Needs a blur,
    /// so a look with it takes the deferred grade, not the live lattice.
    static let softGlow: [String: Double] = ["shotguide-summer_platform": 0.40]

    public static func softGlow(forIdentifier identifier: String) -> Double? { softGlow[identifier] }

    /// Fine lines smoothed away, then a blurred copy screened over the face. Screening adds light and leaves
    /// the eyes and mouth sharp; a plain mix read as out of focus. Blurred small and only around the faces,
    /// so it stays cheap on a preview frame, and sized from the faces, so a preview and a 4K file look alike.
    public static func softGlow(_ image: CIImage, strength: Double, faces: [CGRect], canvas: CGRect) -> CIImage {
        let area = region(faces: faces, canvas: canvas)
        guard strength > 0.001, !area.isEmpty, let mask = mask(faces: faces, canvas: canvas) else { return image }
        let fullSigma = Double(min(area.width, area.height)) * 0.02
        let scale = min(1, 2 / max(fullSigma, 0.001))
        let padded = area.insetBy(dx: -CGFloat(fullSigma * 3), dy: -CGFloat(fullSigma * 3)).intersection(canvas)
        let blurred = image.cropped(to: padded)
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            .clampedToExtent()
            .applyingGaussianBlur(sigma: fullSigma * scale)
            .transformed(by: CGAffineTransform(scaleX: 1 / scale, y: 1 / scale))
            .cropped(to: area)
        func alpha(_ image: CIImage, _ a: Double) -> CIImage {
            image.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: a)])
        }
        func scaled(_ image: CIImage, _ k: Double) -> CIImage {
            image.applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: k, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: k, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: k, w: 0)
            ])
        }
        let base = image.cropped(to: area)
        let smoothing = min(0.7, strength * 1.5)
        let softened = smoothingKernel?.apply(extent: area, arguments: [base, blurred, smoothing])
            ?? blurred.applyingFilter("CIBlendWithAlphaMask", parameters: [
                kCIInputBackgroundImageKey: base,
                kCIInputMaskImageKey: alpha(CIImage(color: .white).cropped(to: area), strength * 0.3)
            ]).cropped(to: area)
        let glowing = scaled(blurred, strength * 0.3)
            .applyingFilter("CIScreenBlendMode", parameters: [kCIInputBackgroundImageKey: softened])
            .cropped(to: area)
        return glowing.applyingFilter("CIBlendWithAlphaMask", parameters: [
            kCIInputBackgroundImageKey: base, kCIInputMaskImageKey: mask.cropped(to: area)
        ]).cropped(to: area).composited(over: image)
    }

    /// 0…1: how far apart the face and the background are after the look, in a*b* units, so a face
    /// that already sits with its scene keeps the look and one that stands out is corrected.
    public static func weight(colors: CameraLUTFaceColors, cube: CameraPreparedLUTCube, amount: Double) -> Double {
        // LUTRECIPE1102: a look that is a formula alone is judged by the formula; its cube is not applied.
        let recipe = CameraLUTRecipe.recipe(forIdentifier: cube.identifier).flatMap { $0.replacesCube ? $0 : nil }
        func graded(_ color: SIMD3<Double>) -> SIMD3<Double> {
            if let recipe { return recipe.evaluate(sRGB: color, amount: amount) }
            return color + (sample(cube, color) - color) * amount
        }
        let face = chromaPlane(graded(colors.face))
        let background = chromaPlane(graded(colors.background))
        return CameraLUTSensorAdaptation.smooth(hypot(face.x - background.x, face.y - background.y), 10, 30)
    }

    /// Trilinear lookup, red fastest and blue slowest, as `CIColorCube` reads the data.
    private static func sample(_ cube: CameraPreparedLUTCube, _ color: SIMD3<Double>) -> SIMD3<Double> {
        let n = cube.dimension
        guard n > 1, cube.rgbaFloatData.count >= n * n * n * 16 else { return color }
        return cube.rgbaFloatData.withUnsafeBytes { raw -> SIMD3<Double> in
            let floats = raw.bindMemory(to: Float.self)
            let position = color.clamped(lowerBound: .zero, upperBound: .one) * Double(n - 1)
            let low = SIMD3<Int>(min(Int(position.x), n - 2), min(Int(position.y), n - 2), min(Int(position.z), n - 2))
            let t = position - SIMD3<Double>(Double(low.x), Double(low.y), Double(low.z))
            var out = SIMD3<Double>.zero
            for b in 0...1 {
                for g in 0...1 {
                    for r in 0...1 {
                        let w = (r == 1 ? t.x : 1 - t.x) * (g == 1 ? t.y : 1 - t.y) * (b == 1 ? t.z : 1 - t.z)
                        let i = ((low.x + r) + (low.y + g) * n + (low.z + b) * n * n) * 4
                        out += SIMD3<Double>(Double(floats[i]), Double(floats[i + 1]), Double(floats[i + 2])) * w
                    }
                }
            }
            return out
        }
    }

    /// CIE a*, b* (D65) of an sRGB-encoded colour.
    private static func chromaPlane(_ color: SIMD3<Double>) -> SIMD2<Double> {
        func linear(_ v: Double) -> Double {
            let v = min(max(v, 0), 1)
            return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
        }
        func f(_ t: Double) -> Double { t > 0.008856 ? cbrt(t) : 7.787 * t + 16.0 / 116 }
        let r = linear(color.x), g = linear(color.y), b = linear(color.z)
        let x = f((0.4124 * r + 0.3576 * g + 0.1805 * b) / 0.95047)
        let y = f(0.2126 * r + 0.7152 * g + 0.0722 * b)
        let z = f((0.0193 * r + 0.1192 * g + 0.9505 * b) / 1.08883)
        return SIMD2(500 * (x - y), 200 * (y - z))
    }

    /// LUTFACE1103: the part of `canvas` the mask can touch, so the lighter look renders only there.
    public static func region(faces: [CGRect], canvas: CGRect) -> CGRect {
        faces.reduce(CGRect.null) { union, face in
            guard face.width > 0, face.height > 0 else { return union }
            let centre = CGPoint(x: canvas.minX + face.midX * canvas.width, y: canvas.minY + face.midY * canvas.height)
            let rx = face.width * canvas.width * 0.68
            let ry = face.height * canvas.height * 0.85
            return union.union(CGRect(x: centre.x - rx, y: centre.y - ry, width: rx * 2, height: ry * 2))
        }.integral.intersection(canvas)
    }

    /// Alpha mask (1 inside the faces, feathered to 0) on `canvas`. `faces` are normalized rects.
    public static func mask(faces: [CGRect], canvas: CGRect) -> CIImage? {
        var mask: CIImage?
        for face in faces where face.width > 0 && face.height > 0 {
            let centre = CGPoint(x: canvas.minX + face.midX * canvas.width,
                                 y: canvas.minY + face.midY * canvas.height)
            // Vision's face box stops at the brow and the chin; the ellipse reaches the forehead,
            // ears and neck a little, with a soft edge so no seam shows when the box moves.
            let rx = face.width * canvas.width * 0.68
            let ry = face.height * canvas.height * 0.85
            guard rx > 1, ry > 1,
                  let gradient = CIFilter(name: "CIRadialGradient", parameters: [
                      "inputCenter": CIVector(x: 0, y: 0),
                      "inputRadius0": 0.62,
                      "inputRadius1": 1.0,
                      "inputColor0": CIColor(red: 1, green: 1, blue: 1, alpha: 1),
                      "inputColor1": CIColor(red: 0, green: 0, blue: 0, alpha: 0)
                  ])?.outputImage else { continue }
            let ellipse = gradient
                .transformed(by: CGAffineTransform(scaleX: rx, y: ry)
                    .concatenating(CGAffineTransform(translationX: centre.x, y: centre.y)))
                .cropped(to: CGRect(x: centre.x - rx, y: centre.y - ry, width: rx * 2, height: ry * 2))
            mask = mask.map { ellipse.applyingFilter("CIMaximumCompositing", parameters: [kCIInputBackgroundImageKey: $0]) }
                ?? ellipse
        }
        return mask.map { $0.composited(over: CIImage(color: .clear)).cropped(to: canvas) }
    }
}
