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
    float formula;          // LUTPIXEL1111: the lattice holds only the correction; the look's formula runs per pixel
    float4 faces[6];        // centre x, y, radius x, y in source pixels, y up
    float4 canvas;          // canvas origin x, y (destination pixels, y down), size w, h
    float4 localTone;       // LUTTONE1111: x strength, y on
    float4 develop;         // VIDGRAIN1112: x grain, y colour noise, zw this frame's seed
    float4 kRkBOut;         // LOGLIVE1124: xy the Y'CbCr matrix the frame is written with (the source's unless Log is baked)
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

// LUTPIXEL1111 (user: high-end phones only): a formula look evaluated per pixel instead of read from the lattice, so a
// narrow colour range keeps its edge in the live take as it does in a photo. `v` is CameraLUTRecipe.shaderParameters:
// base, tone, skin, turn, pull, (protection, flip, band count, exposure gain), then hue, gate, change per band, then LUTSTEP1111's
// steps, tones, fold and tone mode.
struct LiveLUTRecipe { float4 v[28]; };
struct LiveLUTFormula {
    LiveLUTRecipe main;
    LiveLUTRecipe face;     // the lighter amount faces take (CameraLUTFaceGuard)
    float4 sensor;          // x: warmth gain taken back (SENSLUT1101), y: shadow saturation pulled back at high gain
};

float liveLUTSmooth(float a, float b, float x) {
    float t = clamp((x - a) / (b - a), 0.0, 1.0);
    return t * t * (3.0 - 2.0 * t);
}

float liveLUTRoot(float x) { return sign(x) * pow(abs(x), 1.0 / 3.0); }

float liveLUTWrapped(float x) { return x - 6.28318530718 * floor((x + 3.14159265359) / 6.28318530718); }

// LUTSTEP1111: CameraLUTRecipe.steppedHue. Returns the new hue in x and the chroma factor in y.
float2 liveLUTSteppedHue(float h, float4 steps, float4 fold, float sharpness) {
    float hue = h;
    if (fold.y > 0.0) {
        float d = liveLUTWrapped(hue - fold.x);
        if (abs(d) < fold.y) { hue = fold.z > 0.5 ? fold.x - abs(d) : fold.x - d; }
    }
    float factor = 1.0;
    if (steps.x >= 1.0) {
        float segment = 6.28318530718 / steps.x;
        float r = liveLUTWrapped(hue - steps.y) / segment;
        float i = floor(r);
        float w = 0.5 * (1.0 - sharpness) + 0.02;
        float s = liveLUTSmooth(0.5 - w, 0.5 + w, r - i);
        hue = steps.y + (i + s) * segment;
        float lower = floor(fmod(steps.z / pow(2.0, fmod(fmod(i, steps.x) + steps.x, steps.x)), 2.0));
        float upper = floor(fmod(steps.z / pow(2.0, fmod(fmod(i + 1.0, steps.x) + steps.x, steps.x)), 2.0));
        factor = 1.0 + (steps.w - 1.0) * (1.0 - mix(lower, upper, s));
    }
    return float2(h + liveLUTWrapped(hue - h) * fold.w, factor);
}

// The Core Image kernel in CameraLUTRecipe, line for line, on working linear sRGB.
float3 liveLUTRecipe(float3 s, constant LiveLUTRecipe& r) {
    float4 base = r.v[0], tone = r.v[1], skin = r.v[2], turn = r.v[3], pull = r.v[4], misc = r.v[5];
    s *= misc.w;   // NIGHT1111: exposure first
    float l = liveLUTRoot(0.4122214708 * s.r + 0.5363325363 * s.g + 0.0514459929 * s.b);
    float m = liveLUTRoot(0.2119034982 * s.r + 0.6806995451 * s.g + 0.1073969566 * s.b);
    float t = liveLUTRoot(0.0883024619 * s.r + 0.2817188376 * s.g + 0.6299787005 * s.b);
    float L = 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * t;
    float2 ab = float2(1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * t,
                       0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * t);
    float C = length(ab) + 0.000001;
    float2 u = ab / C;
    float sum = 0.0;
    float3 acc = float3(0.0);
    int count = int(misc.z);
    for (int i = 0; i < 6; i++) {
        if (i >= count) { break; }
        float4 h = r.v[6 + 3 * i], g = r.v[7 + 3 * i], c = r.v[8 + 3 * i];
        float w = liveLUTSmooth(h.w, h.z, dot(u, h.xy)) * liveLUTSmooth(g.x, g.y, C) * (1.0 - liveLUTSmooth(c.w, c.w + 0.03, C))
            * liveLUTSmooth(g.z - 0.08, g.z + 0.08, L) * (1.0 - liveLUTSmooth(g.w - 0.08, g.w + 0.08, L));
        sum += w;
        acc += w * c.xyz;
    }
    float n = max(sum, 1.0);
    float keep = misc.x * liveLUTSmooth(skin.w, skin.z, dot(u, skin.xy))
        * liveLUTSmooth(0.012, 0.03, C) * (1.0 - liveLUTSmooth(0.13, 0.19, C));
    float scale = 1.0 + (base.x * (1.0 - min(sum, 1.0)) + acc.y / n - 1.0) * (1.0 - keep);
    float T = clamp(L, 0.0, 1.0);
    float angle = acc.x / n;
    bool shaped = any(turn != 0.0) || any(pull != 0.0) || misc.y != 0.0;
    if (shaped) {
        angle += turn.x * (1.0 - 2.0 * T) + turn.y * C;
        float points = max(turn.z, 1.0);
        // CORRUPT1105: atan(0, 0) is NaN on the iPhone GPU, and pure black asks for it.
        angle -= pull.x * sin(points * (atan2(u.y, u.x + 0.000001) - turn.w)) / points * liveLUTSmooth(0.015, 0.05, C);
    }
    angle *= 1.0 - keep;
    L += (acc.z / n + tone.x * (T - 0.5) * 4.0 * T * (1.0 - T)
        + tone.y * (1.0 - T) * (1.0 - T) + tone.z * T * T) * (1.0 - keep);
    float co = cos(angle), si = sin(angle);
    if (shaped) {
        float flip = misc.y;
        L -= pull.w * C * (1.0 - keep);
        if (flip > 0.0) {
            float soft = 0.02 * flip;
            float up = (T + soft) / (1.0 - flip + soft), down = (1.0 - T) / max(flip, 0.0001);
            float blend = clamp(0.5 + (down - up) / 0.12, 0.0, 1.0);
            float flipped = clamp(mix(down, up, blend) - 0.06 * blend * (1.0 - blend), 0.0, 1.0);
            flipped = mix(flipped, flipped * flipped * (3.0 - 2.0 * flipped), liveLUTSmooth(0.0, 0.5, flip));
            L += (flipped - L) * (1.0 - keep) * (1.0 - min(sum, 1.0));
        }
    }
    float4 steps = r.v[24], tones = r.v[25], fold = r.v[26], toneMode = r.v[27];
    if (tones.x >= 2.0) {
        float TT = clamp(L, 0.0, 1.0);
        float nn = tones.x - 1.0;
        float rr = TT * nn;
        float ii = floor(rr);
        float ww = 0.5 * (1.0 - tones.z) + 0.02;
        float bb = toneMode.x > 0.5 ? abs(tones.y) * ((ii + 0.5) / nn < 0.5 ? 1.0 : -1.0) : tones.y;
        float cc = 0.5 - bb * 0.4;
        L += ((ii + liveLUTSmooth(cc - ww, cc + ww, rr - ii)) / nn - TT) * tones.w * (1.0 - keep);
    }
    float2 o = float2(ab.x * co - ab.y * si, ab.x * si + ab.y * co) * scale
        + float2(base.y + pull.y * (1.0 - T) * (1.0 - T) + pull.z * T * T,
                 base.z + tone.w * (1.0 - T) * (1.0 - T) + base.w * T * T) * (1.0 - keep);
    if (steps.x >= 1.0 || fold.y > 0.0) {
        float2 hf = liveLUTSteppedHue(atan2(o.y, o.x + 0.000001), steps, fold, tones.z);
        o = mix(o, float2(cos(hf.x), sin(hf.x)) * length(o) * hf.y, 1.0 - keep);
    }
    float ol = L + 0.3963377774 * o.x + 0.2158037573 * o.y;
    float om = L - 0.1055613458 * o.x - 0.0638541728 * o.y;
    float ot = L - 0.0894841775 * o.x - 1.2914855480 * o.y;
    ol = ol * ol * ol; om = om * om * om; ot = ot * ot * ot;
    return float3(4.0767416621 * ol - 3.3077115913 * om + 0.2309699292 * ot,
                  -1.2684380046 * ol + 2.6097574011 * om - 0.3413193965 * ot,
                  -0.0041960863 * ol - 0.7034186147 * om + 1.7076147010 * ot);
}

// CameraLUTSensorAdaptation.apply: channel gains with Core Image's clamp, then calmer shadows at high gain.
float3 liveLUTSensor(float3 c, float4 sensor) {
    if (sensor.x != 0.0) { c = clamp(float3(c.r * (1.0 - sensor.x), c.g, c.b * (1.0 + sensor.x)), 0.0, 1.0); }
    if (sensor.y > 0.01) {
        float mask = clamp(1.0 - 8.0 * dot(c, float3(0.2126, 0.7152, 0.0722)), 0.0, 1.0);
        float grey = dot(c, float3(0.2125, 0.7154, 0.0721));
        c = mix(c, mix(float3(grey), c, 1.0 - 0.55 * sensor.y), mask);
    }
    return c;
}

// LUTTONE1111: CameraLUTFinish.localTone. `around` is the graded picture blurred at 3 % of the short side.
float3 liveLUTLocalTone(float3 c, float3 around, float strength) {
    float3 w = float3(0.2126, 0.7152, 0.0722);
    float y = max(dot(c, w), 0.0001);
    float yb = max(dot(around, w), 0.0001);
    float target = 0.18 * pow(yb / 0.18, 1.0 - 0.25 * strength) * pow(y / yb, 1.0 + 0.4 * strength);
    return c * clamp(target / y, 0.6, 2.0);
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
                     texture3d<float, access::sample> faceLattice,
                     constant LiveLUTFormula& f) {
    float3 coordinate = rgb * u.latticeMap.x + u.latticeMap.y;
    float3 linearLight = lattice.sample(liveLUTLinear, coordinate).rgb;
    if (u.formula > 0.0) {
        float3 graded = liveLUTRecipe(linearLight, f.main);
        if (u.faceCount > 0.0) {
            float mask = liveLUTFaceMask(uv, u);
            if (mask > 0.0) { graded = mix(graded, liveLUTRecipe(linearLight, f.face), mask); }
        }
        return liveLUTSensor(graded, f.sensor);
    }
    if (u.faceCount > 0.0) {
        float mask = liveLUTFaceMask(uv, u);
        if (mask > 0.0) {
            linearLight = mix(linearLight, faceLattice.sample(liveLUTLinear, coordinate).rgb, mask);
        }
    }
    return linearLight;
}

// VIDGRAIN1112: CameraLUTStylize's `bokkiStyleDevelop` (grain, then colour noise), the same noise and weights.
float liveLUTHash(float2 p) { return fract(sin(dot(p, float2(127.1, 311.7))) * 43758.5453); }
float liveLUTNoise(float2 p) {
    float2 i = floor(p), f = fract(p);
    f = f * f * (3.0 - 2.0 * f);
    return mix(mix(liveLUTHash(i), liveLUTHash(i + float2(1.0, 0.0)), f.x),
               mix(liveLUTHash(i + float2(0.0, 1.0)), liveLUTHash(i + float2(1.0, 1.0)), f.x), f.y);
}
float3 liveLUTDevelop(float3 c, float2 canvasUV, constant LiveLUTUniforms& u) {
    float2 q = canvasUV * u.canvas.zw / max(min(u.canvas.z, u.canvas.w), 1.0);
    float2 seed = u.develop.zw;
    if (u.develop.x > 0.0) {
        float n = liveLUTNoise(q * 520.0 + seed) * 0.6 + liveLUTNoise(q * 240.0 + seed) * 0.4 - 0.5;
        float luma = dot(c, float3(0.2126, 0.7152, 0.0722));
        c *= 1.0 + u.develop.x * n * (1.2 - smoothstep(0.1, 1.0, sqrt(max(luma, 0.0))));
    }
    if (u.develop.y > 0.0) {
        float3 n = float3(liveLUTNoise(q * 240.0 + seed), liveLUTNoise(q * 240.0 + seed + 41.0),
                          liveLUTNoise(q * 240.0 + seed + 83.0)) - 0.5;
        float luma = dot(c, float3(0.2126, 0.7152, 0.0722));
        c += u.develop.y * n * (1.0 - smoothstep(0.0, 0.35, luma));
    }
    return c;
}

// The grade of the pixel at this fragment, in working linear light.
float3 liveLUTLight(LiveLUTVaryings in, constant LiveLUTUniforms& u,
                    texture2d<float, access::sample> luma, texture2d<float, access::sample> chroma,
                    texture3d<float, access::sample> lattice, texture3d<float, access::sample> faceLattice,
                    texture2d<float, access::sample> halation, texture2d<float, access::sample> bloom,
                    texture2d<float, access::sample> paper, texture2d<float, access::sample> vignette,
                    texture2d<float, access::sample> tone, constant LiveLUTFormula& f) {
    float3 rgb = liveLUTSourceRGB(luma.sample(liveLUTLinear, in.uv).r, chroma.sample(liveLUTLinear, in.uv).rg, u);
    float3 c = liveLUTGraded(rgb, in.uv, u, lattice, faceLattice, f);
    if (u.develop.x > 0.0 || u.develop.y > 0.0) { c = liveLUTDevelop(c, in.canvasUV, u); }   // the style comes first
    if (u.localTone.y > 0.0) { c = liveLUTLocalTone(c, tone.sample(liveLUTLinear, in.frameUV).rgb, u.localTone.x); }
    // LIVECOLOR1105: a formula look leaves values past the gamut, below 0 and above 1. Core Image's blends meet them
    // at 0 and 1; here negatives swallowed the glow, and vivid colours stayed flat primaries.
    // HDRGLOW1117: the light above 1 stays. Halation adds to it, and bloom screens only the 0...1 part and puts the part
    // above 1 back, as CameraLUTFinish does. The source's encoding clamps the result once, in `liveLUTShade`.
    if (u.hasHalation > 0.0) { c = max(c, 0.0) + halation.sample(liveLUTLinear, in.frameUV).rgb; }
    if (u.hasBloom > 0.0) {
        float3 low = saturate(c);
        float3 glow = bloom.sample(liveLUTLinear, in.frameUV).rgb;
        c = low + glow - low * glow + max(c - 1.0, 0.0);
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
                    texture2d<float, access::sample> inverseTF, texture3d<float, access::sample> inverseCube,
                    texture2d<float, access::sample> tone, constant LiveLUTFormula& f) {
    float3 c = liveLUTLight(in, u, luma, chroma, lattice, faceLattice, halation, bloom, paper, vignette, tone, f);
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
    texture2d<float, access::sample> inverseTF [[texture(8)]], texture3d<float, access::sample> inverseCube [[texture(9)]],
    texture2d<float, access::sample> tone [[texture(10)]], constant LiveLUTFormula& f [[buffer(1)]]
) {
    float3 s = liveLUTShade(in, u, luma, chroma, lattice, faceLattice, halation, bloom, paper, vignette, inverseTF, inverseCube, tone, f);
    float y = u.kRkBOut.x * s.r + (1.0 - u.kRkBOut.x - u.kRkBOut.y) * s.g + u.kRkBOut.y * s.b;
    return float4((y - u.ycc.y) / u.ycc.x, 0.0, 0.0, 1.0);
}

fragment float4 liveLUTFragmentChroma(
    LiveLUTVaryings in [[stage_in]], constant LiveLUTUniforms& u [[buffer(0)]],
    texture2d<float, access::sample> luma [[texture(0)]], texture2d<float, access::sample> chroma [[texture(1)]],
    texture3d<float, access::sample> lattice [[texture(2)]], texture3d<float, access::sample> faceLattice [[texture(3)]],
    texture2d<float, access::sample> halation [[texture(4)]], texture2d<float, access::sample> bloom [[texture(5)]],
    texture2d<float, access::sample> paper [[texture(6)]], texture2d<float, access::sample> vignette [[texture(7)]],
    texture2d<float, access::sample> inverseTF [[texture(8)]], texture3d<float, access::sample> inverseCube [[texture(9)]],
    texture2d<float, access::sample> tone [[texture(10)]], constant LiveLUTFormula& f [[buffer(1)]]
) {
    float3 s = liveLUTShade(in, u, luma, chroma, lattice, faceLattice, halation, bloom, paper, vignette, inverseTF, inverseCube, tone, f);
    float y = u.kRkBOut.x * s.r + (1.0 - u.kRkBOut.x - u.kRkBOut.y) * s.g + u.kRkBOut.y * s.b;
    float cb = (s.b - y) / (2.0 * (1.0 - u.kRkBOut.y));
    float cr = (s.r - y) / (2.0 * (1.0 - u.kRkBOut.x));
    return float4((cb - u.ycc.w) / u.ycc.z, (cr - u.ycc.w) / u.ycc.z, 0.0, 1.0);
}

// LITE1103: the viewfinder. Display P3 with its sRGB curve, what the Core Image path wrote to the same layer.
fragment float4 liveLUTFragmentDisplay(
    LiveLUTVaryings in [[stage_in]], constant LiveLUTUniforms& u [[buffer(0)]],
    texture2d<float, access::sample> luma [[texture(0)]], texture2d<float, access::sample> chroma [[texture(1)]],
    texture3d<float, access::sample> lattice [[texture(2)]], texture3d<float, access::sample> faceLattice [[texture(3)]],
    texture2d<float, access::sample> halation [[texture(4)]], texture2d<float, access::sample> bloom [[texture(5)]],
    texture2d<float, access::sample> paper [[texture(6)]], texture2d<float, access::sample> vignette [[texture(7)]],
    texture2d<float, access::sample> tone [[texture(10)]], constant LiveLUTFormula& f [[buffer(1)]]
) {
    if (in.uv.x < 0.0 || in.uv.x > 1.0 || in.uv.y < 0.0 || in.uv.y > 1.0) { return float4(0.0, 0.0, 0.0, 1.0); }
    float3 c = liveLUTLight(in, u, luma, chroma, lattice, faceLattice, halation, bloom, paper, vignette, tone, f);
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
    texture3d<float, access::sample> lattice [[texture(2)]], texture3d<float, access::sample> faceLattice [[texture(3)]],
    constant LiveLUTFormula& f [[buffer(1)]]
) {
    float2 pixel = in.position.xy * u.glowScale;
    float2 uv = hzSourceCoordinate(float2(pixel.x, u.place.dstHeight - pixel.y), u.place);
    float2 o = u.glowScale * 0.25 / float2(u.place.srcWidth, u.place.srcHeight);
    float y = 0.25 * (luma.sample(liveLUTLinear, uv + float2(-o.x, -o.y)).r + luma.sample(liveLUTLinear, uv + float2(o.x, -o.y)).r
                      + luma.sample(liveLUTLinear, uv + float2(-o.x, o.y)).r + luma.sample(liveLUTLinear, uv + float2(o.x, o.y)).r);
    float2 c = chroma.sample(liveLUTLinear, uv).rg;
    return float4(liveLUTGraded(liveLUTSourceRGB(y, c, u), uv, u, lattice, faceLattice, f), 1.0);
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
