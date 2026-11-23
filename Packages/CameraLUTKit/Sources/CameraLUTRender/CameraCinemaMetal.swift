import Foundation

/// CINEMA1122: the Metal compute source of the seven cinema techniques. One library, compiled once at run time
/// (`CameraCinemaGPU`). Every kernel reads a parameter array at buffer 0 (`p[n]`, documented per kernel) and works
/// on RGBA half-float textures that hold the picture as it is (sRGB-encoded, values above 1 kept). Kernels that
/// need light-linear maths convert in the kernel. Every result is made finite and keeps the input's alpha.
enum CameraCinemaMetal {
    static let source = """
    #include <metal_stdlib>
    using namespace metal;

    constexpr sampler cinemaSampler(coord::normalized, address::clamp_to_edge, filter::linear);

    inline float3 cFinite(float3 c) { return select(float3(0.0), c, isfinite(c)); }
    inline float cLuma(float3 c) { return dot(c, float3(0.2126, 0.7152, 0.0722)); }
    inline float cMax(float3 c) { return max(c.r, max(c.g, c.b)); }

    // sRGB transfer, mirrored below zero so extended values survive the round trip.
    inline float3 cToLinear(float3 v) {
      float3 a = abs(v);
      float3 lo = a / 12.92;
      float3 hi = pow((a + 0.055) / 1.055, 2.4);
      return sign(v) * select(hi, lo, a <= 0.04045);
    }
    inline float3 cToGamma(float3 v) {
      float3 a = abs(v);
      float3 lo = a * 12.92;
      float3 hi = 1.055 * pow(a, 1.0 / 2.4) - 0.055;
      return sign(v) * select(hi, lo, a <= 0.0031308);
    }

    // p0 mode (0 plain, 1 highlight gate on the picture, 2 highlight gate in linear light), p1 low, p2 high.
    // Writes a texture half the size: the mean of 2 x 2 source pixels, gated before it is averaged.
    kernel void cinemaPrefilter(texture2d<float, access::sample> src [[texture(0)]],
                                texture2d<float, access::write> dst [[texture(1)]],
                                constant float *p [[buffer(0)]],
                                uint2 gid [[thread_position_in_grid]]) {
      uint w = dst.get_width(), h = dst.get_height();
      if (gid.x >= w || gid.y >= h) return;
      float2 size = float2(w, h);
      float3 acc = float3(0.0);
      for (int j = 0; j < 2; j++) {
        for (int i = 0; i < 2; i++) {
          float2 uv = (float2(gid) + float2(0.25 + 0.5 * float(i), 0.25 + 0.5 * float(j))) / size;
          float3 c = cFinite(src.sample(cinemaSampler, uv).rgb);
          if (p[0] > 1.5) {
            float3 l = cToLinear(c);
            c = max(l, 0.0) * smoothstep(p[1], p[2], cMax(l));
          } else if (p[0] > 0.5) {
            c = max(c, 0.0) * smoothstep(p[1], p[2], cMax(c));
          }
          acc += c;
        }
      }
      dst.write(float4(acc * 0.25, 1.0), gid);
    }

    // p0, p1 step direction in texels, p2 sigma in texels. One axis of a Gaussian blur.
    kernel void cinemaBlur(texture2d<float, access::sample> src [[texture(0)]],
                           texture2d<float, access::write> dst [[texture(1)]],
                           constant float *p [[buffer(0)]],
                           uint2 gid [[thread_position_in_grid]]) {
      uint w = dst.get_width(), h = dst.get_height();
      if (gid.x >= w || gid.y >= h) return;
      float2 size = float2(w, h);
      float2 centre = float2(gid) + 0.5;
      float sigma = p[2];
      if (sigma < 0.05) {
        dst.write(src.sample(cinemaSampler, centre / size), gid);
        return;
      }
      int radius = min(int(ceil(sigma * 3.0)), 40);
      float4 acc = float4(0.0);
      float total = 0.0;
      for (int i = -radius; i <= radius; i++) {
        float weight = exp(-0.5 * float(i * i) / (sigma * sigma));
        acc += src.sample(cinemaSampler, (centre + float2(p[0], p[1]) * float(i)) / size) * weight;
        total += weight;
      }
      dst.write(acc / total, gid);
    }

    // 1: Black Pro-Mist. p0 gain. Screen below 1, plain addition above, so an HDR highlight is not clipped and a
    // pixel far from every highlight stays exactly as it was.
    kernel void cinemaMist(texture2d<float, access::sample> src [[texture(0)]],
                           texture2d<float, access::sample> tight [[texture(1)]],
                           texture2d<float, access::sample> wide [[texture(2)]],
                           texture2d<float, access::write> dst [[texture(3)]],
                           constant float *p [[buffer(0)]],
                           uint2 gid [[thread_position_in_grid]]) {
      uint w = dst.get_width(), h = dst.get_height();
      if (gid.x >= w || gid.y >= h) return;
      float2 uv = (float2(gid) + 0.5) / float2(w, h);
      float4 s = src.sample(cinemaSampler, uv);
      float3 base = cFinite(s.rgb);
      float3 mist = tight.sample(cinemaSampler, uv).rgb * 0.35 + wide.sample(cinemaSampler, uv).rgb * 0.65;
      float3 g = clamp(cFinite(mist) * p[0], 0.0, 2.0);
      float3 low = clamp(base, 0.0, 1.0);
      float3 o = low + g - low * g + max(base - 1.0, 0.0) + min(base, 0.0);
      dst.write(float4(cFinite(o), s.a), gid);
    }

    // 2: halation. p0 gain, p1..p3 tint (red-orange weights), p4 threshold (linear light).
    // The blurred highlight light is added in linear light, weaker where the pixel is itself a highlight core,
    // so it shows as a rim around bright edges and not as a veil over the lamp.
    kernel void cinemaHalation(texture2d<float, access::sample> src [[texture(0)]],
                               texture2d<float, access::sample> tight [[texture(1)]],
                               texture2d<float, access::sample> wide [[texture(2)]],
                               texture2d<float, access::write> dst [[texture(3)]],
                               constant float *p [[buffer(0)]],
                               uint2 gid [[thread_position_in_grid]]) {
      uint w = dst.get_width(), h = dst.get_height();
      if (gid.x >= w || gid.y >= h) return;
      float2 uv = (float2(gid) + 0.5) / float2(w, h);
      float4 s = src.sample(cinemaSampler, uv);
      float3 lin = cToLinear(cFinite(s.rgb));
      float3 spread = cFinite(tight.sample(cinemaSampler, uv).rgb * 0.4 + wide.sample(cinemaSampler, uv).rgb * 0.6);
      float core = smoothstep(p[4], p[4] + 0.3, cMax(lin));
      float rim = cMax(spread) * (1.0 - 0.8 * core);
      float3 glow = rim * float3(p[1], p[2], p[3]) * p[0];
      dst.write(float4(cFinite(cToGamma(lin + glow)), s.a), gid);
    }

    // 3: anamorphic. p0 edge distortion, p1 chromatic aberration, p2 streak gain, p3..p5 streak tint, p6 oval gain,
    // p7 aspect (width / height), p8 visible half height (0.5 = whole picture), p9 how dark the bars of the guide are.
    kernel void cinemaAnamorphic(texture2d<float, access::sample> src [[texture(0)]],
                                 texture2d<float, access::sample> streak [[texture(1)]],
                                 texture2d<float, access::sample> oval [[texture(2)]],
                                 texture2d<float, access::write> dst [[texture(3)]],
                                 constant float *p [[buffer(0)]],
                                 uint2 gid [[thread_position_in_grid]]) {
      uint w = dst.get_width(), h = dst.get_height();
      if (gid.x >= w || gid.y >= h) return;
      float2 uv = (float2(gid) + 0.5) / float2(w, h);
      float2 c = uv - 0.5;
      float aspect = max(p[7], 0.1);
      float rn = length(c * float2(aspect, 1.0)) / (0.5 * sqrt(aspect * aspect + 1.0));
      float r2 = rn * rn;
      float k = p[0] * r2, ca = p[1] * r2;
      float4 mid = src.sample(cinemaSampler, 0.5 + c * (1.0 + k));
      float3 base = float3(src.sample(cinemaSampler, 0.5 + c * (1.0 + k + ca)).r, mid.g,
                           src.sample(cinemaSampler, 0.5 + c * (1.0 - ca + k)).b);
      float3 s = cFinite(streak.sample(cinemaSampler, uv).rgb);
      float3 tint = float3(p[3], p[4], p[5]);
      float3 streakColour = mix(s, cMax(s) * tint, 0.75) * p[2];
      float3 o = cFinite(base) + streakColour + cFinite(oval.sample(cinemaSampler, uv).rgb) * p[6];
      o *= 1.0 - step(p[8], abs(c.y)) * p[9];
      dst.write(float4(cFinite(o), mid.a), gid);
    }

    // 4: step printing. p0 how far the picture moves to the current frame, p1..p6 trail weights (0 = unused).
    // Textures: base, current, six earlier frames. A trail only lightens: it shows where an earlier frame was brighter.
    kernel void cinemaStep(texture2d<float, access::sample> base [[texture(0)]],
                           texture2d<float, access::sample> cur [[texture(1)]],
                           texture2d<float, access::sample> r0 [[texture(2)]],
                           texture2d<float, access::sample> r1 [[texture(3)]],
                           texture2d<float, access::sample> r2 [[texture(4)]],
                           texture2d<float, access::sample> r3 [[texture(5)]],
                           texture2d<float, access::sample> r4 [[texture(6)]],
                           texture2d<float, access::sample> r5 [[texture(7)]],
                           texture2d<float, access::write> dst [[texture(8)]],
                           constant float *p [[buffer(0)]],
                           uint2 gid [[thread_position_in_grid]]) {
      uint w = dst.get_width(), h = dst.get_height();
      if (gid.x >= w || gid.y >= h) return;
      float2 uv = (float2(gid) + 0.5) / float2(w, h);
      float4 b = base.sample(cinemaSampler, uv);
      float3 o = mix(cFinite(b.rgb), cFinite(cur.sample(cinemaSampler, uv).rgb), p[0]);
      if (p[1] > 0.0) o = max(o, cFinite(r0.sample(cinemaSampler, uv).rgb) * p[1]);
      if (p[2] > 0.0) o = max(o, cFinite(r1.sample(cinemaSampler, uv).rgb) * p[2]);
      if (p[3] > 0.0) o = max(o, cFinite(r2.sample(cinemaSampler, uv).rgb) * p[3]);
      if (p[4] > 0.0) o = max(o, cFinite(r3.sample(cinemaSampler, uv).rgb) * p[4]);
      if (p[5] > 0.0) o = max(o, cFinite(r4.sample(cinemaSampler, uv).rgb) * p[5]);
      if (p[6] > 0.0) o = max(o, cFinite(r5.sample(cinemaSampler, uv).rgb) * p[6]);
      dst.write(float4(o, b.a), gid);
    }

    // 5a: luma of a block of source pixels, one coarse pixel each. p0 unused.
    kernel void cinemaLuma(texture2d<float, access::sample> src [[texture(0)]],
                           texture2d<float, access::write> dst [[texture(1)]],
                           constant float *p [[buffer(0)]],
                           uint2 gid [[thread_position_in_grid]]) {
      uint w = dst.get_width(), h = dst.get_height();
      if (gid.x >= w || gid.y >= h) return;
      float2 size = float2(w, h);
      float acc = 0.0;
      for (int j = 0; j < 4; j++) {
        for (int i = 0; i < 4; i++) {
          float2 uv = (float2(gid) + (float2(i, j) + 0.5) / 4.0) / size;
          acc += cLuma(clamp(cFinite(src.sample(cinemaSampler, uv).rgb), 0.0, 1.0));
        }
      }
      dst.write(float4(acc / 16.0, 0.0, 0.0, 1.0), gid);
    }

    // 5b: Lucas-Kanade flow on the coarse luma, 5 x 5 window. p0 largest flow in coarse pixels, p1 smallest
    // eigenvalue that is trusted (flat areas have no flow). Writes (u, v) in coarse pixels per frame.
    kernel void cinemaFlow(texture2d<float, access::read> cur [[texture(0)]],
                           texture2d<float, access::read> prev [[texture(1)]],
                           texture2d<float, access::write> dst [[texture(2)]],
                           constant float *p [[buffer(0)]],
                           uint2 gid [[thread_position_in_grid]]) {
      int w = int(dst.get_width()), h = int(dst.get_height());
      if (int(gid.x) >= w || int(gid.y) >= h) return;
      int2 hi = int2(w - 1, h - 1);
      float a = 0.0, b = 0.0, c = 0.0, bx = 0.0, by = 0.0;
      for (int dy = -2; dy <= 2; dy++) {
        for (int dx = -2; dx <= 2; dx++) {
          int2 q = clamp(int2(gid) + int2(dx, dy), int2(0), hi);
          int2 qx0 = clamp(q - int2(1, 0), int2(0), hi), qx1 = clamp(q + int2(1, 0), int2(0), hi);
          int2 qy0 = clamp(q - int2(0, 1), int2(0), hi), qy1 = clamp(q + int2(0, 1), int2(0), hi);
          float ix = 0.25 * ((cur.read(uint2(qx1)).r - cur.read(uint2(qx0)).r) + (prev.read(uint2(qx1)).r - prev.read(uint2(qx0)).r));
          float iy = 0.25 * ((cur.read(uint2(qy1)).r - cur.read(uint2(qy0)).r) + (prev.read(uint2(qy1)).r - prev.read(uint2(qy0)).r));
          float it = cur.read(uint2(q)).r - prev.read(uint2(q)).r;
          a += ix * ix; b += ix * iy; c += iy * iy; bx += ix * it; by += iy * it;
        }
      }
      float2 flow = float2(0.0);
      float mean = 0.5 * (a + c);
      float spread = sqrt(max(0.25 * (a - c) * (a - c) + b * b, 0.0));
      float smallest = mean - spread;
      float det = a * c - b * b;
      if (smallest > p[1] && det > 1e-9) {
        flow = float2(-(c * bx - b * by), -(a * by - b * bx)) / det;
        float len = length(flow);
        if (!isfinite(len)) flow = float2(0.0);
        else if (len > p[0]) flow *= p[0] / len;
      }
      dst.write(float4(flow, 0.0, 1.0), gid);
    }

    // 5c: motion blur along the flow. p0 scale (full-size pixels of blur per coarse pixel of flow: coarse factor x
    // shutter fraction x strength), p1 longest blur in pixels, p2 shortest blur that is drawn. The average is taken in
    // linear light, as an exposure is. A pixel that does not move is returned exactly as it was.
    kernel void cinemaMotionBlur(texture2d<float, access::sample> src [[texture(0)]],
                                 texture2d<float, access::sample> flow [[texture(1)]],
                                 texture2d<float, access::write> dst [[texture(2)]],
                                 constant float *p [[buffer(0)]],
                                 uint2 gid [[thread_position_in_grid]]) {
      uint w = dst.get_width(), h = dst.get_height();
      if (gid.x >= w || gid.y >= h) return;
      float2 size = float2(w, h);
      float2 uv = (float2(gid) + 0.5) / size;
      float4 s = src.sample(cinemaSampler, uv);
      float2 v = cFinite(float3(flow.sample(cinemaSampler, uv).rg, 0.0)).xy * p[0];
      float len = length(v);
      if (len > p[1]) { v *= p[1] / len; len = p[1]; }
      if (len < p[2]) { dst.write(float4(cFinite(s.rgb), s.a), gid); return; }
      int count = clamp(int(ceil(len)) + 1, 3, 24);
      float3 acc = float3(0.0);
      for (int i = 0; i < count; i++) {
        float t = float(i) / float(count - 1) - 0.5;
        acc += cToLinear(cFinite(src.sample(cinemaSampler, uv + v * t / size).rgb));
      }
      float3 blurred = cToGamma(acc / float(count));
      float mixAmount = smoothstep(p[2], 2.0 * p[2], len);
      dst.write(float4(cFinite(mix(cFinite(s.rgb), blurred, mixAmount)), s.a), gid);
    }

    // 6: Kodak 2383 print and bleach bypass. curve = print (S-curve) amount, split = split tone amount, bleach =
    // bleach bypass amount. RELFIX1123: one function, so the print stage and the full-size composite draw the same.
    inline float3 cPrintColour(float3 c, float curveAmount, float split, float bleach) {
      // Bleach bypass: the silver stays, so the picture is laid over its own luma (overlay) and loses colour.
      if (bleach > 0.0) {
        float3 lo = clamp(c, 0.0, 1.0);
        float y = clamp(cLuma(lo), 0.0, 1.0);
        float3 overlay = select(1.0 - 2.0 * (1.0 - y) * (1.0 - lo), 2.0 * y * lo, bool3(y < 0.5));
        float3 bleached = mix(mix(lo, overlay, 0.85), float3(cLuma(mix(lo, overlay, 0.85))), 0.35);
        c = mix(c, bleached + (c - lo), bleach);
      }
      // 2383 S-curve with a toe and a shoulder; what is above 1 or below 0 is carried as it is.
      if (curveAmount > 0.0) {
        float3 lo = clamp(c, 0.0, 1.0);
        float3 curve = lo * lo * (3.0 - 2.0 * lo);
        c = mix(lo, mix(lo, curve, 0.8), curveAmount) + (c - lo);
      }
      // Split tone: teal in the shadows, amber in the lights; the luma is put back so only colour moves.
      if (split > 0.0) {
        float y = clamp(cLuma(clamp(c, 0.0, 1.0)), 0.0, 1.0);
        float shadow = 1.0 - smoothstep(0.0, 0.5, y), light = smoothstep(0.45, 1.0, y);
        float3 shift = (float3(-0.050, 0.018, 0.045) * shadow + float3(0.060, 0.022, -0.060) * light) * split;
        shift -= cLuma(shift);
        c += shift;
      }
      return c;
    }

    // 6: p0 print (S-curve) amount, p1 split tone amount, p2 bleach bypass amount.
    kernel void cinemaPrint(texture2d<float, access::sample> src [[texture(0)]],
                            texture2d<float, access::write> dst [[texture(1)]],
                            constant float *p [[buffer(0)]],
                            uint2 gid [[thread_position_in_grid]]) {
      uint w = dst.get_width(), h = dst.get_height();
      if (gid.x >= w || gid.y >= h) return;
      float2 uv = (float2(gid) + 0.5) / float2(w, h);
      float4 s = src.sample(cinemaSampler, uv);
      float3 c = cPrintColour(cFinite(s.rgb), p[0], p[1], p[2]);
      dst.write(float4(cFinite(c), s.a), gid);
    }

    // RELFIX1123: how much of the full-size picture's own detail survives the layers that replace the picture (shutter
    // angle, step printing, split diopter), written to alpha with the picture kept in rgb. p0 1 = compare `after` with
    // `before` (a pixel the time effects moved or blurred keeps none), p1..p2 the change (largest channel) where the
    // detail starts and ends fading, p3 1 = split diopter drawn, p4 cos, p5 sin, p6 position, p7 feather in pixels,
    // p8 strength, p9 side: the diopter's own blend weight, as `cinemaDiopter` computes it.
    kernel void cinemaKeep(texture2d<float, access::sample> before [[texture(0)]],
                           texture2d<float, access::sample> after [[texture(1)]],
                           texture2d<float, access::write> dst [[texture(2)]],
                           constant float *p [[buffer(0)]],
                           uint2 gid [[thread_position_in_grid]]) {
      uint w = dst.get_width(), h = dst.get_height();
      if (gid.x >= w || gid.y >= h) return;
      float2 size = float2(w, h);
      float2 uv = (float2(gid) + 0.5) / size;
      float4 a = after.sample(cinemaSampler, uv);
      float keep = 1.0;
      if (p[0] > 0.5) {
        float3 change = abs(cFinite(a.rgb) - cFinite(before.sample(cinemaSampler, uv).rgb));
        keep = 1.0 - smoothstep(p[1], p[2], cMax(change));
      }
      if (p[3] > 0.5) {
        float2 n = float2(p[4], p[5]);
        float extent = abs(n.x) * size.x + abs(n.y) * size.y;
        float d = dot(uv * size - 0.5 * size, n) - (p[6] - 0.5) * extent;
        float m = smoothstep(-0.5 * p[7], 0.5 * p[7], d * p[9]);
        keep = min(keep, 1.0 - smoothstep(0.0, 0.35, m) * p[8]);
      }
      dst.write(float4(cFinite(a.rgb), clamp(keep, 0.0, 1.0)), gid);
    }

    // RELFIX1123: texture coordinates of an image point q (y up, Core Image) in a texture that holds `region` (x, y,
    // w, h) with its first row at the top, as Core Image hands a processor kernel its textures.
    inline float2 cRegionUV(float2 q, float4 region) {
      return float2((q.x - region.x) / region.z, (region.y + region.w - q.y) / region.w);
    }

    // The full picture at a canvas position (0...1, y up), held inside the canvas (the lens kernel clamps to its edge).
    inline float4 cFullAt(texture2d<float, access::sample> t, float2 at, float4 canvas, float4 region) {
      float2 point = clamp(canvas.xy + at * canvas.zw, canvas.xy + 0.5, canvas.xy + canvas.zw - 0.5);
      return t.sample(cinemaSampler, cRegionUV(point, region));
    }

    // A reduced layer (its image placed at the origin, `size` points) at a canvas position (0...1, y up).
    inline float4 cLowAt(texture2d<float, access::sample> t, float2 at, float2 size, float4 region) {
      return t.sample(cinemaSampler, cRegionUV(at * size, region));
    }

    // RELFIX1123: the full-size picture from the layers drawn on a reduced copy. The layers' result is upscaled and
    // the picture's own detail (the full-size picture less the reduced copy the layers started from) is laid back on
    // it, so a glow adds light without softening the picture; where a layer replaced the picture (blur, motion, held
    // frame) the detail fades with the keep weight in the result's alpha. The anamorphic lens warp and fringe, and the
    // scope guide's bars, are applied to the detail as they were to the copy. The print runs last, at full size.
    // Textures: full picture, layers' result (rgb, keep in alpha), reduced copy, output. p0..p3 output region, p4..p7
    // full picture region, p8..p11 reduced region, p12..p15 canvas (all x, y, w, h in image points), p16 1 = layers
    // drawn (else only the print), p17 1 = keep weight in alpha, p18 lens warp, p19 fringe, p20 aspect, p21 visible
    // half height, p22 bar darkness, p23..p25 print curve / split tone / bleach, p26, p27 reduced size.
    kernel void cinemaComposite(texture2d<float, access::sample> full [[texture(0)]],
                                texture2d<float, access::sample> layer [[texture(1)]],
                                texture2d<float, access::sample> before [[texture(2)]],
                                texture2d<float, access::write> dst [[texture(3)]],
                                constant float *p [[buffer(0)]],
                                uint2 gid [[thread_position_in_grid]]) {
      uint w = dst.get_width(), h = dst.get_height();
      if (gid.x >= w || gid.y >= h) return;
      float4 outRegion = float4(p[0], p[1], p[2], p[3]);
      float4 fullRegion = float4(p[4], p[5], p[6], p[7]);
      float4 lowRegion = float4(p[8], p[9], p[10], p[11]);
      float4 canvas = float4(p[12], p[13], p[14], p[15]);
      float2 lowSize = float2(p[26], p[27]);
      float2 q = float2(outRegion.x + float(gid.x) + 0.5, outRegion.y + outRegion.w - float(gid.y) - 0.5);
      float2 uv = (q - canvas.xy) / canvas.zw;
      float4 f = cFullAt(full, uv, canvas, fullRegion);
      float3 o = cFinite(f.rgb);
      if (p[16] > 0.5) {
        float4 r = cLowAt(layer, uv, lowSize, lowRegion);
        float2 c = uv - 0.5;
        float3 detail;
        if (p[18] != 0.0 || p[19] != 0.0) {
          float aspect = max(p[20], 0.1);
          float rn = length(c * float2(aspect, 1.0)) / (0.5 * sqrt(aspect * aspect + 1.0));
          float r2 = rn * rn;
          float k = p[18] * r2, ca = p[19] * r2;
          float2 ur = 0.5 + c * (1.0 + k + ca), ug = 0.5 + c * (1.0 + k), ub = 0.5 + c * (1.0 - ca + k);
          detail = float3(cFullAt(full, ur, canvas, fullRegion).r - cLowAt(before, ur, lowSize, lowRegion).r,
                          cFullAt(full, ug, canvas, fullRegion).g - cLowAt(before, ug, lowSize, lowRegion).g,
                          cFullAt(full, ub, canvas, fullRegion).b - cLowAt(before, ub, lowSize, lowRegion).b);
        } else {
          detail = f.rgb - cLowAt(before, uv, lowSize, lowRegion).rgb;
        }
        float keep = p[17] > 0.5 ? clamp(r.a, 0.0, 1.0) : 1.0;
        float bars = 1.0 - step(p[21], abs(c.y)) * p[22];
        o = cFinite(r.rgb) + cFinite(detail) * keep * bars;
      }
      o = cPrintColour(o, p[23], p[24], p[25]);
      dst.write(float4(cFinite(o), f.a), gid);
    }

    // 7: split diopter. p0 cos, p1 sin of the line's angle, p2 position along the normal (0...1), p3 feather in
    // pixels, p4 strength, p5 side (+1 or -1: which side is out of focus). Two blurs, so the feather band
    // goes from sharp through a light blur to the full one.
    kernel void cinemaDiopter(texture2d<float, access::sample> src [[texture(0)]],
                              texture2d<float, access::sample> light [[texture(1)]],
                              texture2d<float, access::sample> heavy [[texture(2)]],
                              texture2d<float, access::write> dst [[texture(3)]],
                              constant float *p [[buffer(0)]],
                              uint2 gid [[thread_position_in_grid]]) {
      uint w = dst.get_width(), h = dst.get_height();
      if (gid.x >= w || gid.y >= h) return;
      float2 size = float2(w, h);
      float2 uv = (float2(gid) + 0.5) / size;
      float4 s = src.sample(cinemaSampler, uv);
      float2 n = float2(p[0], p[1]);
      float extent = abs(n.x) * size.x + abs(n.y) * size.y;
      float d = dot(uv * size - 0.5 * size, n) - (p[2] - 0.5) * extent;
      float m = smoothstep(-0.5 * p[3], 0.5 * p[3], d * p[5]);
      float3 base = cFinite(s.rgb);
      float3 soft = mix(cFinite(light.sample(cinemaSampler, uv).rgb), cFinite(heavy.sample(cinemaSampler, uv).rgb), m);
      float3 o = mix(base, soft, smoothstep(0.0, 0.35, m) * p[4]);
      dst.write(float4(cFinite(o), s.a), gid);
    }
    """
}
