# LUT research: what would improve how the looks read

Goal: looks that keep their character but are each clearly distinct. Past complaints: "no character", "too distorted", "can't tell what changed". Read on 2026-11-02. As of 2026-11-21 none of the shortlist fields exist in the engine (`attractorKeep`, `dyeSaturation`, `shadowChroma`/`highlightChroma`, `channelContrast`); the `toneCurve` added by CURVE1120 is unrelated (a hand-drawn lightness curve for BOKKI Filter).

How to read the marks:

- **Read**: I opened the primary source.
- **Second-hand**: a mirror, another paper or a search result, not the source itself.
- **Unverified**: not confirmed. Do not rely on it until checked.
- **Mine**: my derivation, not from any source. Numbers marked "computed" come from a small script on nine test colours using the engine's OKLab matrices. They are arithmetic, not photos and not the engine. Nothing here has been seen on a photograph.

Rules that apply: GPL code is never copied, only published formulas and concepts re-implemented. No film manufacturer data or trademarks, no artist or work names in anything that ships.

## What the engine does today, and where it falls short

Read from `CameraLUTRecipe.swift`, `CameraLUTFinish.swift`, `CameraLUTStylize.swift`.

- `attractors` turn hue by `-s·sin(n(h−h0))/n`, with `s` clamped to 1. It never jumps, which is right. At high strength it also flattens: computed for n=2, s=0.9 (Los Angeles), hues ±5°, ±10°, ±20° from an attractor land at ±0.5°, ±1.2°, ±3.4°. Everything near a point becomes one colour. Five looks use this (Marrakech, Los Angeles, Singapore, Zurich, Oslo).
- `chromaDensity` is `L −= k·C`. It ignores hue and lightness, so dark colours lose as much as bright ones, and yellow loses as much as blue of the same chroma. Only Kyoto uses it.
- `baseChroma` and band chroma do not depend on lightness (bands can gate on it, the base cannot). No look can have colour bleach toward white in the highlights unless a band is built for it.
- `contrast`, `shadows`, `highlights` act on OKLab L only, so hue and chroma never react to the tone curve.
- Halation has one blur size for all channels.

## Sources

### Colour Harmonization, Cohen-Or et al., 2006

- URL: https://www.microsoft.com/en-us/research/wp-content/uploads/2006/07/harmonization.pdf (**read**, full text)
- Licence: a paper, no code. Patent status not checked.
- Idea: seven hue templates (sectors 18°, 79.2°, 93.6° or 180°; two-sector centres at 180° or 90°). Fit by `F = Σ ‖H(p) − E(p)‖·S(p)`, where a hue inside a sector costs zero. Move hues with `H' = C + (w/2)(1 − Gσ(‖H − C‖))`, `σ = w/2`, chosen so hues already inside a sector are little disturbed.
- Limits the paper itself states, which match our complaints:
  - Natural photos already fit a template, so the best fit changes little. A poorly matching template "gives unnatural results".
  - Harmonizing can reduce the set of colours, so different objects end up identical.
  - Hues near the middle of two sectors split a region, so it needs a graph cut over neighbouring pixels. Not possible per pixel.
- Maps to: `attractors`. Our smooth sine already avoids the split. What we lack is the sector: a zone that is left alone.
- Helps: every gathering look (one earth, two-colour, three inks).
- Verdict: **apply the sector idea, not the method** (shortlist 2). Graph cut and per-image fitting are not useful: they break a look's fixed identity and hold-still between video frames. `F` is usable as a measure.

### Palette-based decomposition, harmonization and transfer, Tan, Echevarria, Gingold

- URL: https://arxiv.org/pdf/1804.01225. The PDF was too large for the reader, so I read the HTML mirror https://ar5iv.labs.arxiv.org/html/1804.01225 (**second-hand mirror of the same paper**).
- Code: https://github.com/CraGL/fastLayerDecomposition, MIT shown on the repository page (LICENSE file itself not opened).
- Idea: pixels as mixes of a small palette from a convex hull, `p = Σ wᵢcᵢ`. Harmonize the palette only, weighting each colour by coverage, lightness and chroma: `D = Σ W·L·C·|H − T|`. Also fits lines in the lightness and chroma plane (LC templates), not only hue. Strength β blends from unchanged to fully on the axis.
- Maps to: per-image decomposition has no engine term and costs far too much per frame. The LC idea maps to a new chroma-by-lightness term.
- Helps: looks that differ by tone (pastel, deep, vivid) instead of by hue.
- Verdict: **concept only**. Decomposition is not useful for a per-pixel formula. LC templates support shortlist 4: tone is a separate axis for telling looks apart.

### agx-emulsion (now also named spektrafilm)

- URL: https://github.com/andreavolpato/agx-emulsion
- Licence: **GPL-3.0, read** at https://raw.githubusercontent.com/andreavolpato/agx-emulsion/main/LICENSE. Profiles and LUTs are CC BY-SA 4.0 with attribution and share-alike, **read** at https://github.com/andreavolpato/agx-emulsion/blob/main/SPEKTRAFILM_LICENSE.txt. The README also calls the LUTs "commercial use, free share, no resale"; the licence file lists no resale as a non-binding request.
- Idea (README, no equations): negative, then print, then scan. Curves alone are "really not enough"; couplers matter for saturation. DIR couplers released where density forms inhibit density in the same and neighbouring layers: more saturation and contrast, and if they diffuse, more local contrast. Halation has per-channel Gaussian sizes and strengths.
- Maps to: `chromaDensity` (colour costs light), `CameraLUTFinish.halation`.
- Helps: film and dye looks (Kyoto, Rome, Paris, Porto).
- Verdict: **concept only**. Code is GPL, and profiles derive from manufacturer datasheets, so neither may be used. Do not open its coupler code while implementing.

### spectral_film_lut

- URL: https://github.com/JanLohse/spectral_film_lut
- Licence: **MIT, read** at https://raw.githubusercontent.com/JanLohse/spectral_film_lut/main/LICENSE (Copyright 2026 Jan Lohse).
- Idea: same multi-step simulation, exporting LUTs. README shows no formulas and says interlayer effects are approximated because little data exists.
- Verdict: **not useful directly**. MIT permits the code, but its input is digitized manufacturer datasheets, which our rule forbids. I did not read its source files.

### AgX tone mapping

- URLs: https://docs.darktable.org/usermanual/development/en/module-reference/processing-modules/agx/ (**read**), https://discuss.pixls.us/t/blender-agx-in-darktable-proof-of-concept/48697/3 (**read**, forum), https://github.com/sobotka/AgX and https://github.com/EaryChow/AgX (**read**).
- Licence: **no licence shown** on either AgX repository, so treat as all rights reserved. Blender is GPL-2-or-later for its code, stated at https://www.blender.org/about/license/. darktable's port is GPL-3.
- Idea: attenuate and rotate primaries, apply the curve per channel in log, apply the look as `out = (in·slope)^power` then saturation, then reverse the rotation by a chosen amount. Result: bright colours fade to white along a controlled path, and hue moves with intensity.
- Maps to: `lightnessTwist` is our form of the rotation. Attenuation has no term. Per-channel curve has no term.
- Helps: any look that should feel photographic instead of graded.
- Verdict: **concept only, and strong**. Copy no matrix values: I could not verify them from a licensed source. The two behaviours (path to white, per-channel curve) are re-implementable in our own terms: shortlist 4 and 5.

### Film density and subtractive saturation

- URLs: https://dvresolve.com/tutorial/subtractive-saturation-color-film-emulation/ (**read**), https://colorculture.org/film-density-dctl-davinci-resolve/ and vendor listings (search snippets only). fylm.ai: nothing found.
- Licence: none applies. One forum report says a popular density script has no licence attached, so do not use its code.
- Idea: "More color? Less light." No page gave a formula.
- Maps to: `chromaDensity`, confirming the concept. Nothing about the exact form.
- Verdict: **concept only**. Formula in shortlist 3 is **mine**, from dye density.

### darktable modules

Licence for all: **GPL-3, read** at https://raw.githubusercontent.com/darktable-org/darktable/master/LICENSE. The manual also says it is GPL 3.0 (https://docs.darktable.org/usermanual/development/en/). Formulas and concepts only.

- **sigmoid** (**read**, https://docs.darktable.org/usermanual/development/en/module-reference/processing-modules/sigmoid/). Per-channel versus RGB ratio; with hue preservation at 0 "yellow sunsets and cyan skies". Primaries are attenuated so bright pure colours fade to neutral. Maps to a new per-channel term. **Apply concept** (shortlist 5).
- **color balance rgb** (**read**, https://docs.darktable.org/usermanual/development/en/module-reference/processing-modules/color-balance-rgb/). Saturation and chroma per shadow, midtone and highlight range. Saturation is like mixing white paint, brilliance is near an exposure change, and vibrance favours low-chroma colours. Module gives no formulas. Maps to `baseChroma` by lightness. **Apply concept** (shortlist 4).
- **filmic rgb** (**read**, https://docs.darktable.org/usermanual/development/en/module-reference/processing-modules/filmic-rgb/). Curve on a norm, including the RGB power norm `(R³+G³+B³)/(R²+G²+B²)`, a published mathematical form. Mixes saturation-keeping and bleaching at the extremes. **Concept only**.
- **negadoctor** (**read**, https://docs.darktable.org/usermanual/development/en/module-reference/processing-modules/negadoctor/). `out = (in·exposure + black)^grade`. Same form as the AgX look. Not needed: a whole-picture slope and power adds little beyond `contrast`, `shadows`. **Not useful** now.

### darktable UCS article, Aurélien Pierre

- URL: https://eng.aurelienpierre.com/2022/02/color-saturation-control-for-the-21th-century/ (**read**, first 100,000 of about 190,000 characters)
- Licence: not stated on what I read. Formulas only.
- Idea: more chroma looks brighter at the same luminance (Helmholtz-Kohlrausch). Fitted brightness `B = (1 + 0.10111571·C')·J`, where C' is that article's own chroma, not OKLab's. Desaturating should go paler, not greyer.
- Maps to: every chroma multiplier above 1. Oklab's author does not mention this effect on the Oklab page, and I found no Oklab-specific correction.
- Helps: strong chroma looks (Singapore 1.6, Dubai 1.25), which brighten and read "too distorted".
- Verdict: **concept only**. The coefficient does not carry over to OKLab without refitting. Shortlist 3 removes light when adding chroma, which works in the same direction.

### RawTherapee

- Licence: **GPL-3, read** at https://raw.githubusercontent.com/Beep6581/RawTherapee/dev/LICENSE. The RawPedia pages state no licence.
- Film Negative (**read**, https://rawpedia.pixls.us/film_negative/): each channel is proportional to a power of the reciprocal of the exposure, with per-channel exponents, in words only. **Not useful**: we do not invert negatives.
- Film Simulation (**read**, https://rawpedia.pixls.us/film_simulation/): an image that stores a lookup table, with no formulas. Its collection has trademarked names and no stated licence. **Not useful, and do not take those tables.**
- Color Toning: not found in the docs I reached. **Unverified**.

### Oklab, Björn Ottosson

- URL: https://bottosson.github.io/posts/oklab/ (**read**). Licence: public domain, or MIT if preferred, as the page states.
- Idea: lightness, chroma and hue meant to be perceived as independent, with the data built from a colour appearance model and not from direct experiments. Hue is good but slightly behind two other spaces in its error table.
- Verdict: **keep**. Nothing here suggests changing the engine's space.

### Perceptual distance

- **ΔEOK scale.** https://lists.w3.org/Archives/Public/public-css-archive/2024Mar/0390.html (**read**). Ottosson says a and b should be scaled "slightly more than 2": 2.016 on one dataset, 2.045 on another. Formula is free to use. **Apply** (shortlist 1).
- **Oklch+ preprint**, Uchida, 2026. https://arxiv.org/abs/2606.05255 (**read abstract only**). Plain Oklab STRESS 47.35, CIEDE2000 29.13, Oklch+ 29.09. **Not peer reviewed**, licence of any code not checked. Confirms unscaled Oklab distance is a poor judge. **Concept only**.
- **CIEDE2000**, Sharma et al. https://hajim.rochester.edu/ece/sites/gsharma/ciede2000/ (**read**). Test data for checking an implementation, plus a noted discontinuity. Their MATLAB and spreadsheet are for personal or research use with citation; the page is less explicit about the data. Write our own from the published formula. **Apply, tooling only.** That the test data may sit in our test target is **unverified**.
- **Multiscale sliced Wasserstein**, He et al. https://arxiv.org/abs/2407.10181 (**read abstract only**). Whole-image colour difference that tolerates misalignment. Code at github.com/real-hjq/MS-SWD, **licence unverified**. **Concept only**, if whole-picture comparison with finishes is needed later.
- **LUT-to-LUT distance.** I found no published metric for the distance between two looks independent of the image. The method in shortlist 1 is **mine**.

### Colour aesthetics

Little is directly usable. Honest summary:

- **Colourfulness, Hasler and Süsstrunk.** `M = √(σrg²+σyb²) + 0.3·√(μrg²+μyb²)`, `rg = R−G`, `yb = (R+G)/2 − B`. **Second-hand**: read as equation 3 of https://ar5iv.labs.arxiv.org/html/1908.08505. The original paper's page gave only its abstract, with over 90% correlation to ratings. Formula is free to use. **Apply as a measure.**
- **Colour emotion, Ou et al., 2004.** Three axes: activity, weight, heat, from 31 observers rating 20 colours. https://pureportal.coventry.ac.uk/en/publications/a-study-of-colour-emotion-and-colour-preference-part-i-colour-emo/ (abstract). Coefficients: **unverified**, full text not reachable, so none are given here. It rates flat colour, not photos. **Concept only**: a way to describe a look's mood, not a judge of it.
- **Colour naming, Heer and Stone, 2012.** https://idl.uw.edu/papers/color-naming-models (**read abstract**, PDF refused). Colours are close if people name them alike. Code and model at https://github.com/StanfordHCI/c3, **BSD-3, read** at https://raw.githubusercontent.com/StanfordHCI/c3/master/LICENSE; model data looks crowd-sourced and its licence is **unverified**. Fits "can't tell what changed": a shift that crosses a name (green to teal) should read more clearly than a larger one that does not. That reading is **mine and untested**. **Concept only**.
- **Harmony scores** (Ou and Luo models, 2006 and 2011). Search results only; one study shows correlations of 0.50 to 0.65 on apparel images. **Not useful** for grading photos.
- I found no model I would trust to rank looks as good or bad. The user's eye stays the judge.

## Shortlist

Ranked by gain against effort. All formulas are for the BOKKI CAM engine, and each needs the Swift formula and kernel to match (`testKernelMatchesTheSwiftFormula`). All new fields default to no change, so existing looks stay as they are until tuned. Numbers are computed, not seen on photos.

### 1. Measure how far apart the looks are (no pixel change)

Finds twins and invisible looks, and checks items 2 to 5. Source: Ottosson scale, method mine.

Over probes P (the existing chart set: 24 patches, 10 skin tones, 12-step hue ring), for looks A and B:

```
ΔE(x, y) = √(ΔL² + (2.016·Δa)² + (2.016·Δb)²)    in OKLab, or CIEDE2000
D(A, B)  = 90th percentile over P of ΔE(A(p), B(p))
S(A)     = D(A, source)
```

Report mean ΔL, ΔC and Δh next to each D, so a pair is known to differ only in contrast, say. Probes must run through `filteredImage` to include cubes; finishes do not show on a patch list. Add M from above, on a few test photos, per look. Thresholds are not in any source. Set them by showing the user the closest pairs and asking which cannot be told apart.

### 2. Keep the colours inside a sector: `attractorKeep` κ

Answers "too distorted" and "no character" together. Source: Cohen-Or sector, formula mine. `θ = h − h0`.

```
Δh = −s · sin(nθ)/n · ((1−κ) + κ · sin²(nθ/2))
```

- κ=0 is today's formula. No hue passes its neighbour while `s < 1.78` at κ=1 (derived, and checked numerically), so the clamp on `s` must rise to that for κ>0.
- Computed for n=2: today (s=0.9) ±5°, ±10°, ±20°, ±45° go to ±0.5°, ±1.2°, ±3.4°, ±19.2°. With κ=1, s=1.5 they go to ±4.9°, ±9.6°, ±16.8°, ±23.5°.
- Trade-off: colours next to a point keep their variety, and the strongest turn is similar (25.8° at s=0.9 today, 27.9° at κ=1, s=1.5), but the far hues gather less tightly. Singapore's "three inks" may want κ low. Marrakech, Zurich and Los Angeles are the first to try.

### 3. Dye saturation: `dyeSaturation` d

"Good colour": richer, not louder. Source: density concept (dvresolve, agx-emulsion README), formula mine. In linear RGB, at the end of the formula, mixed by `1 − keep`:

```
M    = max(R, G, B)
RGB' = M · (max(RGB, 0) / M)^(1 + d)
```

Only removes light, greys do not change. Computed for d=0.5 (L, C, h):

| Colour | Source | `L − 0.45·C` L | Dye |
|---|---|---|---|
| Sky blue | 0.639, 0.128, 258° | 0.582 | 0.564, 0.172, 261° |
| Deep blue | 0.286, 0.150, 267° | 0.218 | 0.260, 0.168, 265° |
| Yellow | 0.880, 0.171, 100° | 0.803 | 0.855, 0.173, 95° |
| Red | 0.543, 0.206, 28° | 0.450 | 0.533, 0.216, 29° |
| Orange | 0.736, 0.162, 59° | 0.663 | 0.682, 0.189, 46° |
| Skin | 0.764, 0.074, 52° | 0.731 | 0.719, 0.103, 49° |

Sky blue deepens most, while yellow and red hold their light: the darkening depends on hue with no bands. Risks: orange turns 13° toward red, and skin moves, so it needs `skinProtection`. `M` has a corner, so check gradients and the 65³ lattice near zero. Kyoto's `chromaDensity` stays until this is compared on photos. Smaller alternative if this is too much: `L' = L · exp(−k·C)`, which only spares dark colours.

### 4. Chroma by lightness: `shadowChroma` cs, `highlightChroma` ch

Colour that fades to white in the highlights gives a photographic feel, and tone becomes an axis for telling looks apart (pale tops, deep shadows). Source: AgX attenuation, colour balance rgb per-range chroma, Tan's LC idea. Same shape as the existing tone terms, `t` clamped lightness:

```
C' = C · max(0, 1 + cs·(1−t)² + ch·t²)
```

Cheapest of the set: two numbers, no new pixel work of note. Skin spared by `keep`.

### 5. Curve on the channels: `channelContrast` ρ

The tone curve changes hue and chroma, as film and video curves do. Source: sigmoid per-channel, AgX. Same S-shape as `contrast`, on each encoded channel, with `e = c^(1/2.2)`:

```
e' = e + ρ·K·(e − 0.5)·4·e·(1 − e)
```

The L curve's contrast is then scaled by `(1 − ρ)`, with K the look's `contrast`. Expected: skies toward cyan and sunsets toward yellow, more chroma in midtones. Size of these turns not computed. Skin must be spared. Overlaps `lightnessTwist`, so a look should use one or the other.

### 6. Halation spread per channel

Lowest gain, and it adds a blur. Source: agx-emulsion README's concept of per-channel size, no code. Today one σ = 0.008 of the short side.

```
glow = (G[σ](R), G[σ·0.5](G), G[σ·0.5](B))
```

Red spreads wide, green tight, so the edge goes red-orange outward rather than one flat rim. The 0.5 is a starting guess. Only for Rome, Paris, Miami, Hanoi, Porto, Kyoto, and only on the deferred grade path.

## Not verified

- Colour emotion coefficients (Ou et al.): not given.
- Licences: c3 model data, MS-SWD code. No licence shown on the sobotka and EaryChow AgX repositories.
- CIEDE2000 test data: whether it may be kept in our test target.
- Color Toning docs for RawTherapee: not found.
- Tan paper read through its HTML mirror. Hasler formula read through a citing paper. Heer and Stone, Oklch+, MS-SWD: abstract only.
- Patents on the harmonization method: not checked.
- All of the shortlist: not run in the engine, not seen on photos.
