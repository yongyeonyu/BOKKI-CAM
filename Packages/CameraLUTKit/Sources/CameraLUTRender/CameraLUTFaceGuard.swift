import CoreGraphics
import CoreImage
import Foundation

/// LUTFACE1101 (user: "use face recognition to tidy the face colours a look distorts"): inside each
/// detected face the look is applied more lightly, so skin keeps the look's mood without its hue
/// shift. A colour cube cannot tell skin from wood or sand of the same colour; the face position can.
/// Callers detect faces (photo once, preview and video throttled) and pass them normalized to the
/// picture (Vision's lower-left origin, 0…1). Blended through a feathered ellipse per face.
public enum CameraLUTFaceGuard {
    /// How much of the look a face loses, 0…1, by bundled cube identifier. Looks whose whole point is
    /// the face sharing the treatment (monochrome, sepia, bleach, duotone, print) are absent.
    static let strength: [String: Double] = [
        // Clean and bright
        "shotguide-summer_platform": 0.45, "shotguide-santorini_airy": 0.40,
        "shotguide-copenhagen_blossom": 0.45, "shotguide-maldives_vivid": 0.60, "shotguide-night_glow": 0.55,
        // Warm, golden and film
        "shotguide-golden_years_film": 0.55, "shotguide-pirate_gold": 0.50, "shotguide-faded_memories": 0.45,
        "shotguide-lisbon_polaroid": 0.45, "shotguide-quebec_autumn": 0.55, "shotguide-marrakech_desert": 0.55,
        "shotguide-barcelona_kodachrome": 0.60,
        // Cinematic and night
        "shotguide-hero_cinema": 0.55, "shotguide-prague_dusk": 0.55, "shotguide-singapore_neon": 0.60,
        "shotguide-hong_kong_street": 0.60, "shotguide-hong_kong_90s": 0.65, "shotguide-amsterdam_cross": 0.65,
        "shotguide-dubai_cyber": 0.65,
        // Cool and blue
        "shotguide-oslo_fjord": 0.55, "shotguide-helsinki_blue": 0.50, "shotguide-stockholm_night": 0.50,
        // Selective colour: the face keeps some colour against the grey (user, Berlin)
        "shotguide-berlin_gray": 0.45, "shotguide-dublin_green": 0.45,
        // Art
        "shotguide-bali_infrared": 0.65,
    ]

    public static func strength(forIdentifier identifier: String) -> Double? { strength[identifier] }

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
