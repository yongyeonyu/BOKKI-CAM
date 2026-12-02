#include <metal_stdlib>
using namespace metal;

// LIGHTVID1114 (user: Glow and Starlight on video, a lighter version that keeps the frame rate): light trails for a
// video frame. The photo effect (CameraLightStreak, Core Image) costs 24 to 200 ms a frame on iPhone 11 Pro; this one
// builds the trails on a copy about 360 pixels on its short side and lays them on the frame in the two draws that
// write its planes. The numbers come from the same CameraLightTrailPlan the photo uses.

struct LightTrailUniforms {
    float4 ycc;        // luma scale, luma offset, chroma scale, chroma offset (texel to code value)
    float2 kRkB;       // Y'CbCr matrix coefficients
    float2 targetSize; // pixels of the texture being drawn
    float2 sourceTexel; // one source pixel in source uv
    float2 step;       // one trail sample in working uv
    float attenuation; // weight lost per sample
    float threshold;   // brightest-channel level where a light starts
    float gain;
    float peak;        // the trail's brightest value in the frame's code range
    float surroundCut; // how much of the light around a pixel is taken off it
    float footprint;   // source pixels under one working pixel, per axis
    float surroundEase; // the pixel's light is divided by 1 + this x the light around it
    float4 paint;      // LIGHT2_1120: rgb = the colour a tinted trail is painted in (brightest channel 1), w = tint 0...1
};

struct LightTrailVaryings {
    float4 position [[position]];
};

vertex LightTrailVaryings lightTrailVertex(uint vertexID [[vertex_id]]) {
    float2 corners[3] = { float2(-1.0, -1.0), float2(3.0, -1.0), float2(-1.0, 3.0) };
    LightTrailVaryings out;
    out.position = float4(corners[vertexID], 0.0, 1.0);
    return out;
}

constexpr sampler lightTrailClamp(coord::normalized, filter::linear, address::clamp_to_edge);
// Outside the picture there is no light: black, not the edge repeated.
constexpr sampler lightTrailBlack(coord::normalized, filter::linear, address::clamp_to_zero);

static float3 lightTrailRGB(float luma, float2 chroma, constant LightTrailUniforms& u) {
    float y = luma * u.ycc.x + u.ycc.y;
    float cb = chroma.x * u.ycc.z + u.ycc.w;
    float cr = chroma.y * u.ycc.z + u.ycc.w;
    float kr = u.kRkB.x, kb = u.kRkB.y;
    float3 rgb = float3(y + 2.0 * (1.0 - kr) * cr,
                        y - (2.0 * kb * (1.0 - kb) * cb + 2.0 * kr * (1.0 - kr) * cr) / (1.0 - kr - kb),
                        y + 2.0 * (1.0 - kb) * cb);
    return clamp(rgb, 0.0, 1.0);
}

// Lights only, on the small copy. Each working pixel averages a 3 x 3 grid of taps over the source pixels under it,
// and the threshold is taken per tap: a lamp smaller than a working pixel still counts by the area it covers, instead
// of being averaged below the threshold first.
fragment float4 lightTrailFragmentExtract(
    LightTrailVaryings in [[stage_in]], constant LightTrailUniforms& u [[buffer(0)]],
    texture2d<float, access::sample> luma [[texture(0)]], texture2d<float, access::sample> chroma [[texture(1)]]
) {
    float2 uv = in.position.xy / u.targetSize;
    float2 spread = u.sourceTexel * u.footprint / 3.0;
    float3 sum = float3(0.0);
    for (int j = -1; j <= 1; j++) {
        for (int i = -1; i <= 1; i++) {
            float2 at = uv + float2(float(i), float(j)) * spread;
            float3 c = lightTrailRGB(luma.sample(lightTrailClamp, at).r, chroma.sample(lightTrailClamp, at).rg, u);
            float m = max(c.r, max(c.g, c.b));
            float k = smoothstep(u.threshold, 1.0, m);
            sum += c * k * k;
        }
    }
    return float4(sum / 9.0, 1.0);
}

// A light against the light around it: a lamp stays, a large bright area is cut (Starlight) or eased (Glow).
fragment float4 lightTrailFragmentPoints(
    LightTrailVaryings in [[stage_in]], constant LightTrailUniforms& u [[buffer(0)]],
    texture2d<float, access::sample> lights [[texture(0)]], texture2d<float, access::sample> around [[texture(1)]]
) {
    float3 s = lights.read(uint2(in.position.xy)).rgb;
    float3 a = around.read(uint2(in.position.xy)).rgb;
    float m = max(s.r, max(s.g, s.b));
    float b = max(a.r, max(a.g, a.b));
    float keep = m > 0.0001 ? clamp((m - b * u.surroundCut) / m, 0.0, 1.0) / (1.0 + u.surroundEase * b) : 0.0;
    return float4(s * keep, 1.0);
}

// One pass of Kawase's streak filter: four samples back along the trail.
fragment float4 lightTrailFragmentPass(
    LightTrailVaryings in [[stage_in]], constant LightTrailUniforms& u [[buffer(0)]],
    texture2d<float, access::sample> source [[texture(0)]]
) {
    float2 uv = in.position.xy / u.targetSize;
    float3 sum = float3(0.0);
    float w = 1.0;
    for (int i = 0; i < 4; i++) {
        sum += source.sample(lightTrailBlack, uv - u.step * float(i)).rgb * w;
        w *= u.attenuation;
    }
    return float4(sum, 1.0);
}

// The compressed trail, then its colour moved towards the paint by the tint with the brightness (the brightest channel)
// kept: the photo's bokkiStreakLayTint. With no tint it is the plain trail, as before.
// ENGFILTER1202: the photo mixes in linear light (Core Image's working space) and this frame holds gamma-encoded values,
// so a part tint came out bluer here and a hue between two primaries darker in its weaker channel. The mix is now made
// on the trail brought to linear light (gamma 2.2) and taken back; PhotoLightEffectTests compares the two paths.
static float3 lightTrailShaded(float3 light, constant LightTrailUniforms& u) {
    float m = max(light.r, max(light.g, light.b));
    float3 plain = light / (1.0 + m);
    if (u.paint.w > 0.0001) {
        float3 linear = pow(plain, float3(2.2));
        float k = max(linear.r, max(linear.g, linear.b));
        plain = pow(mix(linear, u.paint.rgb * k, u.paint.w), float3(1.0 / 2.2));
    }
    return plain * u.peak;
}

// The frame with its trails. The trail is compressed by its brightest channel (x / (1 + x)), so a wide sign's trail
// still fades along its length and keeps its colour, and is laid on as a screen, which never passes white.
static float3 lightTrailLaid(float2 uv, constant LightTrailUniforms& u, texture2d<float, access::sample> luma,
                             texture2d<float, access::sample> chroma, texture2d<float, access::sample> trail) {
    float3 base = lightTrailRGB(luma.sample(lightTrailClamp, uv).r, chroma.sample(lightTrailClamp, uv).rg, u);
    float3 light = max(trail.sample(lightTrailClamp, uv).rgb, 0.0) * u.gain;
    light = lightTrailShaded(light, u);
    return 1.0 - (1.0 - base) * (1.0 - light);
}

fragment float4 lightTrailFragmentLuma(
    LightTrailVaryings in [[stage_in]], constant LightTrailUniforms& u [[buffer(0)]],
    texture2d<float, access::sample> luma [[texture(0)]], texture2d<float, access::sample> chroma [[texture(1)]],
    texture2d<float, access::sample> trail [[texture(2)]]
) {
    float3 s = lightTrailLaid(in.position.xy / u.targetSize, u, luma, chroma, trail);
    float y = u.kRkB.x * s.r + (1.0 - u.kRkB.x - u.kRkB.y) * s.g + u.kRkB.y * s.b;
    return float4((y - u.ycc.y) / u.ycc.x, 0.0, 0.0, 1.0);
}

fragment float4 lightTrailFragmentChroma(
    LightTrailVaryings in [[stage_in]], constant LightTrailUniforms& u [[buffer(0)]],
    texture2d<float, access::sample> luma [[texture(0)]], texture2d<float, access::sample> chroma [[texture(1)]],
    texture2d<float, access::sample> trail [[texture(2)]]
) {
    float3 s = lightTrailLaid(in.position.xy / u.targetSize, u, luma, chroma, trail);
    float y = u.kRkB.x * s.r + (1.0 - u.kRkB.x - u.kRkB.y) * s.g + u.kRkB.y * s.b;
    float cb = (s.b - y) / (2.0 * (1.0 - u.kRkB.y));
    float cr = (s.r - y) / (2.0 * (1.0 - u.kRkB.x));
    return float4((cb - u.ycc.w) / u.ycc.z, (cr - u.ycc.w) / u.ycc.z, 0.0, 1.0);
}

// The viewfinder: the same trails from the picture already drawn on the screen's texture, which holds display
// values. Each working pixel averages a 3 x 3 grid of taps, with the threshold per tap as above.
fragment float4 lightTrailFragmentExtractDisplay(
    LightTrailVaryings in [[stage_in]], constant LightTrailUniforms& u [[buffer(0)]],
    texture2d<float, access::sample> picture [[texture(0)]]
) {
    float2 uv = in.position.xy / u.targetSize;
    float2 spread = u.sourceTexel * u.footprint / 3.0;
    float3 sum = float3(0.0);
    for (int j = -1; j <= 1; j++) {
        for (int i = -1; i <= 1; i++) {
            float3 c = clamp(picture.sample(lightTrailClamp, uv + float2(float(i), float(j)) * spread).rgb, 0.0, 1.0);
            float m = max(c.r, max(c.g, c.b));
            float k = smoothstep(u.threshold, 1.0, m);
            sum += c * k * k;
        }
    }
    return float4(sum / 9.0, 1.0);
}

// The trail alone. The pipeline blends it as source * (1 - destination) + destination, which is the screen the
// recorded frame gets, without reading the screen's texture while writing it.
fragment float4 lightTrailFragmentDisplay(
    LightTrailVaryings in [[stage_in]], constant LightTrailUniforms& u [[buffer(0)]],
    texture2d<float, access::sample> trail [[texture(0)]]
) {
    float3 light = max(trail.sample(lightTrailClamp, in.position.xy / u.targetSize).rgb, 0.0) * u.gain;
    return float4(lightTrailShaded(light, u), 1.0);
}
