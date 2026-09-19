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
