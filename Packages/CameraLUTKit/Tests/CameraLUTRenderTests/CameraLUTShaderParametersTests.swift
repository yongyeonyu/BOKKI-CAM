@testable import CameraLUTRender
import simd
import XCTest

/// LUTPIXEL1111: the live shader's formula (`liveLUTRecipe` in ShotGuide/HorizonLockShaders.metal), written again in
/// Swift from the same parameters, must give what the formula gives. A change to either side breaks this.
final class CameraLUTShaderParametersTests: XCTestCase {
    private func smooth(_ a: Float, _ b: Float, _ x: Float) -> Float {
        let t = min(max((x - a) / (b - a), 0), 1)
        return t * t * (3 - 2 * t)
    }

    private func root(_ x: Float) -> Float { x < 0 ? -pow(-x, 1 / 3) : pow(x, 1 / 3) }

    private func wrapped(_ x: Float) -> Float { x - 2 * .pi * ((x + .pi) / (2 * .pi)).rounded(.down) }

    private func steppedHue(_ h: Float, _ steps: SIMD4<Float>, _ fold: SIMD4<Float>, _ sharpness: Float) -> (Float, Float) {
        var hue = h
        if fold.y > 0 {
            let d = wrapped(hue - fold.x)
            if abs(d) < fold.y { hue = fold.z > 0.5 ? fold.x - abs(d) : fold.x - d }
        }
        var factor: Float = 1
        if steps.x >= 1 {
            let segment = 2 * Float.pi / steps.x
            let r = wrapped(hue - steps.y) / segment
            let i = r.rounded(.down)
            let w = 0.5 * (1 - sharpness) + 0.02
            let s = smooth(0.5 - w, 0.5 + w, r - i)
            hue = steps.y + (i + s) * segment
            func kept(_ index: Float) -> Float {
                let k = fmodf(fmodf(index, steps.x) + steps.x, steps.x)
                return fmodf((steps.z / pow(2, k)).rounded(.down), 2)
            }
            factor = 1 + (steps.w - 1) * (1 - (kept(i) + (kept(i + 1) - kept(i)) * s))
        }
        return (h + wrapped(hue - h) * fold.w, factor)
    }

    /// Line for line the Metal function.
    private func shader(_ source: SIMD3<Float>, _ v: [SIMD4<Float>]) -> SIMD3<Float> {
        let (base, tone, skin, turn, pull, misc) = (v[0], v[1], v[2], v[3], v[4], v[5])
        let s = source * misc.w
        let l = root(0.4122214708 * s.x + 0.5363325363 * s.y + 0.0514459929 * s.z)
        let m = root(0.2119034982 * s.x + 0.6806995451 * s.y + 0.1073969566 * s.z)
        let t = root(0.0883024619 * s.x + 0.2817188376 * s.y + 0.6299787005 * s.z)
        var L = 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * t
        let ab = SIMD2<Float>(1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * t,
                              0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * t)
        let C = simd_length(ab) + 0.000001
        let u = ab / C
        var sum: Float = 0
        var acc = SIMD3<Float>.zero
        for i in 0..<min(Int(misc.z), 6) {
            let (h, g, c) = (v[6 + 3 * i], v[7 + 3 * i], v[8 + 3 * i])
            let w = smooth(h.w, h.z, simd_dot(u, SIMD2(h.x, h.y))) * smooth(g.x, g.y, C) * (1 - smooth(c.w, c.w + 0.03, C))
                * smooth(g.z - 0.08, g.z + 0.08, L) * (1 - smooth(g.w - 0.08, g.w + 0.08, L))
            sum += w
            acc += w * SIMD3(c.x, c.y, c.z)
        }
        let n = max(sum, 1)
        let keep = misc.x * smooth(skin.w, skin.z, simd_dot(u, SIMD2(skin.x, skin.y)))
            * smooth(0.012, 0.03, C) * (1 - smooth(0.13, 0.19, C))
        let scale = 1 + (base.x * (1 - min(sum, 1)) + acc.y / n - 1) * (1 - keep)
        let T = min(max(L, 0), 1)
        var angle = acc.x / n
        let shaped = turn != .zero || pull != .zero || misc.y != 0
        if shaped {
            angle += turn.x * (1 - 2 * T) + turn.y * C
            let points = max(turn.z, 1)
            angle -= pull.x * sin(points * (atan2(u.y, u.x + 0.000001) - turn.w)) / points * smooth(0.015, 0.05, C)
        }
        angle *= 1 - keep
        L += (acc.z / n + tone.x * (T - 0.5) * 4 * T * (1 - T) + tone.y * (1 - T) * (1 - T) + tone.z * T * T) * (1 - keep)
        let (co, si) = (cos(angle), sin(angle))
        if shaped {
            let flip = misc.y
            L -= pull.w * C * (1 - keep)
            if flip > 0 {
                let soft = 0.02 * flip
                let up = (T + soft) / (1 - flip + soft), down = (1 - T) / max(flip, 0.0001)
                let blend = min(max(0.5 + (down - up) / 0.12, 0), 1)
                var flipped = min(max(down + (up - down) * blend - 0.06 * blend * (1 - blend), 0), 1)
                flipped += (flipped * flipped * (3 - 2 * flipped) - flipped) * smooth(0, 0.5, flip)
                L += (flipped - L) * (1 - keep) * (1 - min(sum, 1))
            }
        }
        let (steps, tones, fold, toneMode) = (v[24], v[25], v[26], v[27])
        if tones.x >= 2 {
            let TT = min(max(L, 0), 1)
            let nn = tones.x - 1
            let rr = TT * nn
            let ii = rr.rounded(.down)
            let ww = 0.5 * (1 - tones.z) + 0.02
            let bb = toneMode.x > 0.5 ? abs(tones.y) * ((ii + 0.5) / nn < 0.5 ? 1 : -1) : tones.y
            let cc = 0.5 - bb * 0.4
            L += ((ii + smooth(cc - ww, cc + ww, rr - ii)) / nn - TT) * tones.w * (1 - keep)
        }
        var o = SIMD2<Float>(ab.x * co - ab.y * si, ab.x * si + ab.y * co) * scale
            + SIMD2(base.y + pull.y * (1 - T) * (1 - T) + pull.z * T * T, base.z + tone.w * (1 - T) * (1 - T) + base.w * T * T) * (1 - keep)
        if steps.x >= 1 || fold.y > 0 {
            let (hue, factor) = steppedHue(atan2(o.y, o.x + 0.000001), steps, fold, tones.z)
            let moved = SIMD2(cos(hue), sin(hue)) * simd_length(o) * factor
            o += (moved - o) * (1 - keep)
        }
        var ol = L + 0.3963377774 * o.x + 0.2158037573 * o.y
        var om = L - 0.1055613458 * o.x - 0.0638541728 * o.y
        var ot = L - 0.0894841775 * o.x - 1.2914855480 * o.y
        ol = ol * ol * ol; om = om * om * om; ot = ot * ot * ot
        return SIMD3(4.0767416621 * ol - 3.3077115913 * om + 0.2309699292 * ot,
                     -1.2684380046 * ol + 2.6097574011 * om - 0.3413193965 * ot,
                     -0.0041960863 * ol - 0.7034186147 * om + 1.7076147010 * ot)
    }

    func testLUTPIXEL1111ShaderParametersGiveTheFormulaForEveryShippedLook() throws {
        let levels: [Double] = [0, 0.02, 0.08, 0.18, 0.35, 0.55, 0.8, 1, 1.4]
        var colours: [SIMD3<Double>] = []
        for r in levels { for g in levels { for b in levels { colours.append([r, g, b]) } } }
        var checked = 0
        for file in CameraLUTPresets.cities.map(\.file) {
            let id = "shotguide-" + file
            guard let recipe = CameraLUTRecipe.recipe(forIdentifier: id), recipe.replacesCube else { continue }
            for amount in [1.0, 0.45] {
                let parameters = recipe.shaderParameters(amount: amount)
                XCTAssertEqual(parameters.count, 28, id)
                var worst: Double = 0
                for colour in colours {
                    let expected = recipe.evaluate(linear: colour, amount: amount)
                    let got = shader(SIMD3<Float>(colour), parameters)
                    let difference = SIMD3<Double>(got) - expected
                    worst = max(worst, abs(difference).max() / max(1, abs(expected).max()))
                }
                XCTAssertLessThan(worst, 2e-3, "\(id) at \(amount)")
                checked += 1
            }
        }
        XCTAssertGreaterThan(checked, 40, "every formula look at two amounts")
    }

    func testLUTPIXEL1111UnusedBandsAreZeroAndCountIsKept() throws {
        let recipe = try XCTUnwrap(CameraLUTRecipe.recipe(forIdentifier: "shotguide-sapporo_cream"))
        let parameters = recipe.shaderParameters(amount: 1)
        XCTAssertEqual(parameters[5].z, Float(recipe.bands.count))
        for index in (6 + 3 * recipe.bands.count)..<24 { XCTAssertEqual(parameters[index], .zero, "vector \(index)") }
        XCTAssertEqual(parameters.count, 28)
    }
}
