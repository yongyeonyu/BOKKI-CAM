#include <metal_stdlib>
using namespace metal;

// Direct Metal replacement for the Core Image horizon-lock render.
//
// The correction is exactly one rotated sample per output pixel. Core Image
// rebuilt a filter graph, resolved a colour space and matched the destination
// format on every frame; this draws once into the destination instead.
//
// The mapping is the inverse of HorizonLockTransform.affineTransform, which is
//   translate(output / 2) * rotate(angle) * translate(-source / 2)
// expressed in Core Image's y-up image space. Metal's [[position]] is y-down
// from the top, so the destination row is flipped once here to move back into
// that y-up space before the inverse affine is applied.

struct HorizonLockUniforms {
    float srcWidth;
    float srcHeight;
    float dstWidth;
    float dstHeight;
    float cosine;
    float sine;
    float translationX;
    float translationY;
};

struct HorizonLockVaryings {
    float4 position [[position]];
};

// Oversized triangle: three vertices are enough to cover the destination and
// cost less than the diagonal seam of a two-triangle quad.
vertex HorizonLockVaryings hzVertex(uint vertexID [[vertex_id]]) {
    float2 corners[3] = { float2(-1.0, -1.0), float2(3.0, -1.0), float2(-1.0, 3.0) };
    HorizonLockVaryings out;
    out.position = float4(corners[vertexID], 0.0, 1.0);
    return out;
}

float2 hzSourceCoordinate(float2 destinationPixel, constant HorizonLockUniforms& u) {
    float2 centred = destinationPixel - float2(u.dstWidth, u.dstHeight) * 0.5;
    float2 unrotated = float2(
        u.cosine * centred.x + u.sine * centred.y,
        -u.sine * centred.x + u.cosine * centred.y
    );
    // Stabilization: shift the sampled source region by the shake offset so the
    // rendered frame holds steady. Both axes are added in this y-up sampling
    // space; the offsets are already expressed in that space by the caller, and
    // on device the vertical correction was inverted when y was negated here.
    float2 source = unrotated + float2(u.srcWidth, u.srcHeight) * 0.5
        + float2(u.translationX, u.translationY);
    return float2(source.x / u.srcWidth, 1.0 - source.y / u.srcHeight);
}

// Bi-planar luma plane. Only the red channel is meaningful for an r8 target.
fragment float4 hzFragmentLuma(
    HorizonLockVaryings in [[stage_in]],
    constant HorizonLockUniforms& u [[buffer(0)]],
    texture2d<float, access::sample> source [[texture(0)]]
) {
    constexpr sampler linearSampler(coord::normalized, filter::linear);
    float2 destination = float2(in.position.x, u.dstHeight - in.position.y);
    return float4(source.sample(linearSampler, hzSourceCoordinate(destination, u)).r, 0.0, 0.0, 1.0);
}

// Bi-planar chroma plane. Width/height are the plane's own, so the rotation is
// expressed at the plane scale and needs no extra factor.
fragment float4 hzFragmentChroma(
    HorizonLockVaryings in [[stage_in]],
    constant HorizonLockUniforms& u [[buffer(0)]],
    texture2d<float, access::sample> source [[texture(0)]]
) {
    constexpr sampler linearSampler(coord::normalized, filter::linear);
    float2 destination = float2(in.position.x, u.dstHeight - in.position.y);
    float4 value = source.sample(linearSampler, hzSourceCoordinate(destination, u));
    return float4(value.r, value.g, 0.0, 1.0);
}

// Single-plane RGBA/BGRA destination.
fragment float4 hzFragmentColor(
    HorizonLockVaryings in [[stage_in]],
    constant HorizonLockUniforms& u [[buffer(0)]],
    texture2d<float, access::sample> source [[texture(0)]]
) {
    constexpr sampler linearSampler(coord::normalized, filter::linear);
    float2 destination = float2(in.position.x, u.dstHeight - in.position.y);
    return source.sample(linearSampler, hzSourceCoordinate(destination, u));
}

// SAVEHW1101: live LUT grade. A 3D lattice baked through the real Core Image graph (calibration,
// cube, intensity, sensor adaptation) maps encoded source R'G'B' to linear light; the finish parts a
// cube cannot carry are applied there, then the result goes back to the source's encoding and to
// Y'CbCr. One draw per destination plane, so the capture queue never walks a filter graph.

struct LiveLUTUniforms {
    HorizonLockUniforms place;
    float4 ycc;             // luma scale, luma offset, chroma scale, chroma offset (texel to code value)
    float2 kRkB;            // Y'CbCr matrix coefficients
    float2 latticeMap;      // scale, offset into the 3D texture
    float4 workToSource[3]; // working linear light to the source's linear light (columns)
    float tfMax;            // linear value of encoded 1.0
    float faceCount;
    float hasHalation;
    float hasBloom;
    float hasPaper;
    float hasVignette;
    float glowScale;        // destination pixels per low-resolution pixel
    float strength;         // extraction passes
    float hasInverseCube;   // HLG/PQ: per-channel inversion does not hold, so encode through a 3D table
    float faceWeight;       // LUTFACE1102: how much of the correction this picture earns
    float mirrored;         // LITE1103: the viewfinder flips a front camera
    float pad2;
    float4 faces[6];        // centre x, y, radius x, y in source pixels, y up
    float4 canvas;          // canvas origin x, y (destination pixels, y down), size w, h
};

constexpr sampler liveLUTLinear(coord::normalized, filter::linear, address::clamp_to_edge);

// LUTFAST1105: every coordinate of a fragment is an affine function of its position, so the vertices carry them
// and the rasterizer interpolates. The GPU then reads the camera planes without a per-pixel matrix.
struct LiveLUTVaryings {
    float4 position [[position]];
    float2 uv [[center_no_perspective]];
    float2 frameUV [[center_no_perspective]];
    float2 canvasUV [[center_no_perspective]];
};

vertex LiveLUTVaryings liveLUTVertex(uint vertexID [[vertex_id]], constant LiveLUTUniforms& u [[buffer(0)]]) {
    float2 corners[3] = { float2(-1.0, -1.0), float2(3.0, -1.0), float2(-1.0, 3.0) };
    float2 corner = corners[vertexID];
    float2 size = float2(u.place.dstWidth, u.place.dstHeight);
    float2 pixel = float2(corner.x + 1.0, 1.0 - corner.y) * 0.5 * size;
    if (u.mirrored > 0.0) { pixel.x = size.x - pixel.x; }
    LiveLUTVaryings out;
    out.position = float4(corner, 0.0, 1.0);
    out.uv = hzSourceCoordinate(float2(pixel.x, size.y - pixel.y), u.place);
    out.frameUV = pixel / size;
    out.canvasUV = (pixel - u.canvas.xy) / u.canvas.zw;
    return out;
}

float3 liveLUTSourceRGB(float luma, float2 chroma, constant LiveLUTUniforms& u) {
    float y = luma * u.ycc.x + u.ycc.y;
    float cb = chroma.x * u.ycc.z + u.ycc.w;
    float cr = chroma.y * u.ycc.z + u.ycc.w;
    float kr = u.kRkB.x, kb = u.kRkB.y;
    float3 rgb = float3(y + 2.0 * (1.0 - kr) * cr,
                        y - (2.0 * kb * (1.0 - kb) * cb + 2.0 * kr * (1.0 - kr) * cr) / (1.0 - kr - kb),
                        y + 2.0 * (1.0 - kb) * cb);
    return clamp(rgb, 0.0, 1.0);
}

// Same ellipse as CameraLUTFaceGuard.mask: 1 inside radius 0.62, 0 at the edge, strongest face wins.
float liveLUTFaceMask(float2 uv, constant LiveLUTUniforms& u) {
    float2 p = float2(uv.x * u.place.srcWidth, (1.0 - uv.y) * u.place.srcHeight);
    float mask = 0.0;
    for (int i = 0; i < int(u.faceCount); i++) {
        float2 d = (p - u.faces[i].xy) / u.faces[i].zw;
        mask = max(mask, 1.0 - clamp((length(d) - 0.62) / 0.38, 0.0, 1.0));
    }
    return mask * u.faceWeight;
}

float3 liveLUTGraded(float3 rgb, float2 uv, constant LiveLUTUniforms& u,
                     texture3d<float, access::sample> lattice,
                     texture3d<float, access::sample> faceLattice) {
    float3 coordinate = rgb * u.latticeMap.x + u.latticeMap.y;
    float3 linearLight = lattice.sample(liveLUTLinear, coordinate).rgb;
    if (u.faceCount > 0.0) {
        float mask = liveLUTFaceMask(uv, u);
        if (mask > 0.0) {
            linearLight = mix(linearLight, faceLattice.sample(liveLUTLinear, coordinate).rgb, mask);
        }
    }
    return linearLight;
}

// The grade of the pixel at this fragment, in working linear light.
float3 liveLUTLight(LiveLUTVaryings in, constant LiveLUTUniforms& u,
                    texture2d<float, access::sample> luma, texture2d<float, access::sample> chroma,
                    texture3d<float, access::sample> lattice, texture3d<float, access::sample> faceLattice,
                    texture2d<float, access::sample> halation, texture2d<float, access::sample> bloom,
                    texture2d<float, access::sample> paper, texture2d<float, access::sample> vignette) {
    float3 rgb = liveLUTSourceRGB(luma.sample(liveLUTLinear, in.uv).r, chroma.sample(liveLUTLinear, in.uv).rg, u);
    float3 c = liveLUTGraded(rgb, in.uv, u, lattice, faceLattice);
    // LIVECOLOR1105: a formula look leaves values past the gamut, below 0 and above 1. Core Image's blends meet them
    // at 0 and 1; here negatives swallowed the glow, and vivid colours stayed flat primaries.
    if (u.hasHalation > 0.0) { c = min(max(c, 0.0) + halation.sample(liveLUTLinear, in.frameUV).rgb, 1.0); }
    if (u.hasBloom > 0.0) {
        c = saturate(c);
        float3 glow = bloom.sample(liveLUTLinear, in.frameUV).rgb;
        c = c + glow - c * glow;
    }
    if (u.hasPaper > 0.0) { c *= paper.sample(liveLUTLinear, in.canvasUV).r; }
    if (u.hasVignette > 0.0) { c *= vignette.sample(liveLUTLinear, in.canvasUV).r; }
    return c;
}

// The grade of the pixel at this fragment, in the source's encoding.
float3 liveLUTShade(LiveLUTVaryings in, constant LiveLUTUniforms& u,
                    texture2d<float, access::sample> luma, texture2d<float, access::sample> chroma,
                    texture3d<float, access::sample> lattice, texture3d<float, access::sample> faceLattice,
                    texture2d<float, access::sample> halation, texture2d<float, access::sample> bloom,
                    texture2d<float, access::sample> paper, texture2d<float, access::sample> vignette,
                    texture2d<float, access::sample> inverseTF, texture3d<float, access::sample> inverseCube) {
    float3 c = liveLUTLight(in, u, luma, chroma, lattice, faceLattice, halation, bloom, paper, vignette);
    float3 s = max(u.workToSource[0].xyz * c.r + u.workToSource[1].xyz * c.g + u.workToSource[2].xyz * c.b, 0.0);
    float3 x = sqrt(clamp(s / u.tfMax, 0.0, 1.0));
    if (u.hasInverseCube > 0.0) { return inverseCube.sample(liveLUTLinear, x * u.latticeMap.x + u.latticeMap.y).rgb; }
    return float3(inverseTF.sample(liveLUTLinear, float2(x.r, 0.5)).r,
                  inverseTF.sample(liveLUTLinear, float2(x.g, 0.5)).r,
                  inverseTF.sample(liveLUTLinear, float2(x.b, 0.5)).r);
}

fragment float4 liveLUTFragmentLuma(
    LiveLUTVaryings in [[stage_in]], constant LiveLUTUniforms& u [[buffer(0)]],
    texture2d<float, access::sample> luma [[texture(0)]], texture2d<float, access::sample> chroma [[texture(1)]],
    texture3d<float, access::sample> lattice [[texture(2)]], texture3d<float, access::sample> faceLattice [[texture(3)]],
    texture2d<float, access::sample> halation [[texture(4)]], texture2d<float, access::sample> bloom [[texture(5)]],
    texture2d<float, access::sample> paper [[texture(6)]], texture2d<float, access::sample> vignette [[texture(7)]],
    texture2d<float, access::sample> inverseTF [[texture(8)]], texture3d<float, access::sample> inverseCube [[texture(9)]]
) {
    float3 s = liveLUTShade(in, u, luma, chroma, lattice, faceLattice, halation, bloom, paper, vignette, inverseTF, inverseCube);
    float y = u.kRkB.x * s.r + (1.0 - u.kRkB.x - u.kRkB.y) * s.g + u.kRkB.y * s.b;
    return float4((y - u.ycc.y) / u.ycc.x, 0.0, 0.0, 1.0);
}

fragment float4 liveLUTFragmentChroma(
    LiveLUTVaryings in [[stage_in]], constant LiveLUTUniforms& u [[buffer(0)]],
    texture2d<float, access::sample> luma [[texture(0)]], texture2d<float, access::sample> chroma [[texture(1)]],
    texture3d<float, access::sample> lattice [[texture(2)]], texture3d<float, access::sample> faceLattice [[texture(3)]],
    texture2d<float, access::sample> halation [[texture(4)]], texture2d<float, access::sample> bloom [[texture(5)]],
    texture2d<float, access::sample> paper [[texture(6)]], texture2d<float, access::sample> vignette [[texture(7)]],
    texture2d<float, access::sample> inverseTF [[texture(8)]], texture3d<float, access::sample> inverseCube [[texture(9)]]
) {
    float3 s = liveLUTShade(in, u, luma, chroma, lattice, faceLattice, halation, bloom, paper, vignette, inverseTF, inverseCube);
    float y = u.kRkB.x * s.r + (1.0 - u.kRkB.x - u.kRkB.y) * s.g + u.kRkB.y * s.b;
    float cb = (s.b - y) / (2.0 * (1.0 - u.kRkB.y));
    float cr = (s.r - y) / (2.0 * (1.0 - u.kRkB.x));
    return float4((cb - u.ycc.w) / u.ycc.z, (cr - u.ycc.w) / u.ycc.z, 0.0, 1.0);
}

// LITE1103: the viewfinder. Display P3 with its sRGB curve, what the Core Image path wrote to the same layer.
fragment float4 liveLUTFragmentDisplay(
    LiveLUTVaryings in [[stage_in]], constant LiveLUTUniforms& u [[buffer(0)]],
    texture2d<float, access::sample> luma [[texture(0)]], texture2d<float, access::sample> chroma [[texture(1)]],
    texture3d<float, access::sample> lattice [[texture(2)]], texture3d<float, access::sample> faceLattice [[texture(3)]],
    texture2d<float, access::sample> halation [[texture(4)]], texture2d<float, access::sample> bloom [[texture(5)]],
    texture2d<float, access::sample> paper [[texture(6)]], texture2d<float, access::sample> vignette [[texture(7)]]
) {
    if (in.uv.x < 0.0 || in.uv.x > 1.0 || in.uv.y < 0.0 || in.uv.y > 1.0) { return float4(0.0, 0.0, 0.0, 1.0); }
    float3 c = liveLUTLight(in, u, luma, chroma, lattice, faceLattice, halation, bloom, paper, vignette);
    float3 p3 = float3(0.8225 * c.r + 0.1775 * c.g,
                       0.0332 * c.r + 0.9668 * c.g,
                       0.0171 * c.r + 0.0724 * c.g + 0.9105 * c.b);
    p3 = clamp(p3, 0.0, 1.0);
    float3 low = p3 * 12.92;
    float3 high = 1.055 * pow(p3, float3(1.0 / 2.4)) - 0.055;
    return float4(select(high, low, p3 <= 0.0031308), 1.0);
}

// Low-resolution graded picture the blurred finishes are built from, in working linear light.
fragment float4 liveLUTFragmentGlowSource(
    HorizonLockVaryings in [[stage_in]], constant LiveLUTUniforms& u [[buffer(0)]],
    texture2d<float, access::sample> luma [[texture(0)]], texture2d<float, access::sample> chroma [[texture(1)]],
    texture3d<float, access::sample> lattice [[texture(2)]], texture3d<float, access::sample> faceLattice [[texture(3)]]
) {
    float2 pixel = in.position.xy * u.glowScale;
    float2 uv = hzSourceCoordinate(float2(pixel.x, u.place.dstHeight - pixel.y), u.place);
    float2 o = u.glowScale * 0.25 / float2(u.place.srcWidth, u.place.srcHeight);
    float y = 0.25 * (luma.sample(liveLUTLinear, uv + float2(-o.x, -o.y)).r + luma.sample(liveLUTLinear, uv + float2(o.x, -o.y)).r
                      + luma.sample(liveLUTLinear, uv + float2(-o.x, o.y)).r + luma.sample(liveLUTLinear, uv + float2(o.x, o.y)).r);
    float2 c = chroma.sample(liveLUTLinear, uv).rg;
    return float4(liveLUTGraded(liveLUTSourceRGB(y, c, u), uv, u, lattice, faceLattice), 1.0);
}

// CameraLUTFinish.halation's colour matrix and clamp, scaled by the look's strength.
fragment float4 liveLUTFragmentHalation(
    HorizonLockVaryings in [[stage_in]], constant LiveLUTUniforms& u [[buffer(0)]],
    texture2d<float, access::sample> graded [[texture(0)]]
) {
    float3 c = graded.read(uint2(in.position.xy)).rgb;
    float3 h = clamp(float3(1.6, 0.55, 0.25) * c + float3(-0.95, -0.33, -0.15), 0.0, 1.0);
    return float4(h * u.strength, 1.0);
}

// CameraLUTFinish.bloom's matrix and clamp, on the picture with its halation already added.
fragment float4 liveLUTFragmentBloom(
    HorizonLockVaryings in [[stage_in]], constant LiveLUTUniforms& u [[buffer(0)]],
    texture2d<float, access::sample> graded [[texture(0)]], texture2d<float, access::sample> halation [[texture(1)]]
) {
    float3 c = graded.read(uint2(in.position.xy)).rgb;
    if (u.hasHalation > 0.0) { c = min(c + halation.read(uint2(in.position.xy)).rgb, 1.0); }
    return float4(clamp(1.8 * c - 1.0, 0.0, 1.0) * u.strength, 1.0);
}
