import CoreGraphics
import CoreImage
import Foundation
import os

/// HDRCUBE1116 (owner: "Fix before release"): a look applied to HDR must not cut highlights above 1 or
/// colours outside the cube's gamut.
///
/// A `.cube` covers 0…1 of the space it was authored in, and `CIColorCubeWithColorSpace` clamps
/// everything outside that range to the cube's edge: Seoul turned 2× SDR white into 0.94.
///
/// Extrapolating along the cube's edge slope was rejected: a look with a highlight shoulder has a slope
/// near zero at white (it still clips), and a slope taken from the last cell of a stylised cube can be
/// negative or steep, so a highlight could turn darker or overshoot. Instead the colour is split into
/// the part the cube covers and what lies outside it, and the outside part is put back as a ratio:
///
/// - Headroom: `x = m · p`, `m = max(1, max channel)`. The cube grades `p`, which has the same hue and
///   saturation; the result is multiplied by `m`. This is how a gain map works (an HDR pixel is its SDR
///   rendition times a gain), so a highlight keeps its headroom over the graded white.
/// - Gamut: `p` is pulled toward its own luminance until it is inside the cube's gamut (`c`). The cube
///   grades `c`; the excess `p − c` is added back, scaled by how much chroma the look kept at `c`
///   (never more than 1, so a monochrome look stays grey and nothing is amplified).
///
/// A colour already inside 0…1 takes neither step and the cube's value is returned as it was, so SDR
/// inside the cube's gamut renders as before. The identity cube returns the input exactly.
enum CameraLUTCubeRange {
    /// The linear form of the space a cube reads, with that space's luminance weights.
    struct Domain {
        let linear: CGColorSpace
        let weights: CIVector

        static let sRGB = Domain(
            linear: CGColorSpace(name: CGColorSpace.extendedLinearSRGB) ?? CGColorSpaceCreateDeviceRGB(),
            weights: CIVector(x: 0.2126, y: 0.7152, z: 0.0722))
        static let displayP3 = Domain(
            linear: CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3) ?? CGColorSpaceCreateDeviceRGB(),
            weights: CIVector(x: 0.2289746, y: 0.6917385, z: 0.0792869))
    }

    private static let shared = """
    vec3 cubeRangeInside(vec3 x, vec3 w) {
        float m = max(max(max(x.r, x.g), x.b), 1.0);
        vec3 p = x / m;
        float y = clamp(dot(p, w), 0.0, 1.0);
        float k = 1.0;
        if (p.r < 0.0) { k = min(k, y / (y - p.r)); }
        if (p.g < 0.0) { k = min(k, y / (y - p.g)); }
        if (p.b < 0.0) { k = min(k, y / (y - p.b)); }
        return clamp(vec3(y) + k * (p - vec3(y)), 0.0, 1.0);
    }
    float cubeRangeChroma(vec3 c) {
        return max(max(c.r, c.g), c.b) - min(min(c.r, c.g), c.b);
    }
    bool cubeRangeCovers(vec3 x) {
        // The tolerance keeps float noise of the colour-space conversion (sRGB 1.0 arrives as 1.0000001)
        // on the cube's own value, as before; the cube clamps it to the same edge.
        return min(min(x.r, x.g), x.b) >= -0.0001 && max(max(x.r, x.g), x.b) <= 1.0001;
    }
    """

    private static let splitKernel = try? CIColorKernel(source: shared + """
    kernel vec4 cubeRangeSplit(__sample s, vec3 w) {
        if (cubeRangeCovers(s.rgb)) { return s; }
        return vec4(cubeRangeInside(s.rgb, w), s.a);
    }
    """)

    private static let mergeKernel = try? CIColorKernel(source: shared + """
    kernel vec4 cubeRangeMerge(__sample s, __sample g, vec3 w) {
        vec3 x = s.rgb;
        if (cubeRangeCovers(x)) { return g; }
        float m = max(max(max(x.r, x.g), x.b), 1.0);
        vec3 c = cubeRangeInside(x, w);
        vec3 excess = x / m - c;
        float before = cubeRangeChroma(c);
        float keep = before > 0.0001 ? min(cubeRangeChroma(g.rgb) / before, 1.0) : 1.0;
        return vec4((g.rgb + keep * excess) * m, g.a);
    }
    """)

    private static let warned = OSAllocatedUnfairLock(initialState: false)

    static var isAvailable: Bool { splitKernel != nil && mergeKernel != nil }

    /// `cube` applies the cube to an image in working space. With the kernels unavailable it is applied
    /// directly, as before this fix (clipped, never uncorrected).
    static func apply(_ image: CIImage, domain: Domain, cube: (CIImage) -> CIImage?) -> CIImage? {
        guard let splitKernel, let mergeKernel,
              let linear = image.matchedFromWorkingSpace(to: domain.linear) else {
            if warned.withLock({ defer { $0 = true }; return !$0 }) {
                Logger(subsystem: "CameraLUTRender", category: "CubeRange")
                    .error("cube_range_kernel_unavailable: cube clips outside 0...1")
            }
            return cube(image)
        }
        let extent = image.extent
        guard let inside = splitKernel.apply(extent: extent, arguments: [linear, domain.weights])?
                .matchedToWorkingSpace(from: domain.linear),
              let graded = cube(inside)?.matchedFromWorkingSpace(to: domain.linear),
              let merged = mergeKernel.apply(extent: extent, arguments: [linear, graded, domain.weights])
        else { return cube(image) }
        return merged.matchedToWorkingSpace(from: domain.linear)
    }
}
