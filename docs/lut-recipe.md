# LUTRECIPE1102 — LUT recipes

A look's colour decisions as a formula, computed per pixel in OKLab, not read from a table.

## Shared engine

ENGSHARE1102: this repository owns the engine. `CameraLUTKit` holds the formula, the recipes, the face finish and the city list (`CameraLUTPresets`); `ShotGuide/LUTs` holds the cube files. BOKKI Filter reads both through relative paths in its `project.yml` and never changes them, so both folders must stay side by side in `~/Documents`.

PERF1117: the bundled cubes are `ShotGuide/LUTs/*.cubebin` (float32, half the size, no parsing at launch). The text originals are `ShotGuide/LUTSources/*.cube`; the `Scripts/generate_*_lut*.py` scripts write there. After changing one, run `python3 -I Scripts/build_cubebin.py` and commit both; `CubeLUTBinaryTests` fails when they disagree. `CubeLUT.values` is `[LUTRGBFloat]` (Float; domain and `sample` results stay `LUTRGB` Double). `CameraLUTPresets.load` reads `.cubebin` first and falls back to `.cube`, so BOKKI Filter needs no change.

## Who can change what

| Look | Recipe | Cube |
|---|---|---|
| Cities | Tuned in code and shipped (`CameraLUTRecipe.table`). Cannot be changed on the device. Formula only: Jeju, Sapporo, Nice, Tromso, Copenhagen, Maldives, Marrakech, Los Angeles, Prague, Singapore, Amsterdam, Dubai, Kyoto, Zurich, Oslo, Helsinki, Berlin, Dublin, Budapest, Vienna, Bali, Las Vegas, Miami, and the styles below. Formula before the cube: Santorini, Rome, Paris, Havana, Stockholm, Reykjavik. | A converted look sets `replacesCube`; the others keep their cube. Zurich, Jeju, Sapporo and the looks added with FORMULA1102 and STYLIZE1102 have no cube file. |
| Custom | One slot, tuned on the device. | None. |
| Imported `.cube` | Tuned on the device, applied before its cube. | Its own, always. |

## Captures

A capture uses `CameraLUTRecipeStore.frozen`: Custom and imported looks get an identifier fixed to the values at that moment (`<id>@<hash>`), stored across launches, the latest 32. Tuning later does not change a queued take. An untuned Custom is treated as no look.

## Formula

`Packages/CameraLUTKit/Sources/CameraLUTRender/CameraLUTRecipe.swift`. Order in `filteredImage`: calibration → recipe → cube → face guard → sensor → finish.

- Up to 6 bands: hue, width, fade, chroma gate, lightness range; each moves hue, chroma and lightness.
- `baseChroma` applies to what no band selects; 0 keeps only the bands' colours.
- `tint`, `warmth`, `shadowWarmth`, `highlightWarmth`, `contrast`, `shadows`, `highlights`, `shadowTint`, `highlightTint`; `skinProtection` keeps skin's own colour against all of it.
- FORMULA1102: `lightnessTwist` turns a colour's hue by its brightness. `chromaTwist` turns it by its chroma. `attractors`, `attractorHue` and `attractorStrength` gather all hues at equally spaced points: the turn is `-strength * sin(n * (h - h0)) / n`, so hues gather without any of them passing its neighbour. `chromaDensity` darkens a colour by its chroma, as film dyes do. `lightnessFlip` turns lightness over and leaves hue, sparing what the bands select: the tone at 1 − flip becomes white and darker tones rise to it, so a partial flip keeps its full range instead of reaching grey. A look without these terms uses the shorter kernel and does not pay for them.
- NIGHT1111: `exposure` in stops multiplies the light before everything else. The tone terms add to lightness and cannot bring the middle down far, which a day turned to night (Tromso) needs.
- CURVE1120 (BOKKI Filter, user): `toneCurve`, a hand-drawn lightness curve of up to 7 values added to OKLab lightness at 1/8 … 7/8 (each within ±0.5; black and white stay; smoothstep easing between points, `curveMove`). Empty or all zero is off and costs nothing (a separate kernel variant). Shipped looks do not use it. The live per-pixel Metal shader (`shaderParameters`) does not carry it, so a look with a curve is drawn by the Core Image kernel or its table.
- Intensity scales the moves, not a mix with the source.

The kernel and `evaluate(linear:)` are the same formula (`testKernelMatchesTheSwiftFormula`). The kernel is Core Image Kernel Language, which is deprecated, because looks also render on software contexts, which cannot run Metal kernels. If it stops compiling, `apply` bakes the same formula into a 65³ cube and logs `recipe_kernel_unavailable`.

The Metal live grade needs no change: it bakes its 65³ lattice through `filteredImage`, so a recipe arrives in it. Between lattice points it interpolates, so live takes do not get the per-pixel edge.

A 65³ cube could hold any of these per-pixel maps at limited precision, so what the formula adds is narrow selection without steps (Berlin's edges), skin protection tied to hue and chroma, and no banding. Position and face-dependent effects live in the face finish and `CameraLUTFinish`, not here.

## High performance (LUTPIXEL1111, LUTTONE1111)

iPhone 18 Pro and Pro Max only (`DeviceFeatures.gradesFormulaPerPixel`). The app turns `CameraLUTHighPerformance` on at launch; it is off by default, so BOKKI Filter is unchanged unless it asks for it.

- **Which looks (LUTSTEP1111):** only looks built on the step and fold terms (`CameraLUTRecipe.isStepped`): hue steps with a mask of kept steps, tone levels rounded toward white, black or mid grey, and a part of the spectrum mirrored or folded. Athens, Edinburgh, London, Seville, Marseille. They are listed only when high performance is on. Every other look keeps the lattice.
- **Per pixel:** such a look is computed per pixel by the live shader (`liveLUTRecipe` in `HorizonLockShaders.metal`) instead of read from the 65³ lattice. The lattice then holds only the source in working light with the look's calibration. The sensor correction runs in the shader too. `CameraLUTRecipe.shaderParameters` packs the formula; `CameraLUTShaderParametersTests` checks a Swift copy of the shader against the formula for every look.
- **Local tone:** the same looks get `CameraLUTFinish.localTone` (0.6): each pixel is set against its blurred surroundings (3 % of the short side), so large dark areas open, large bright ones hold and edges gain depth. The gain is held to 0.6…2. Photos and after-Stop takes get it through `filteredImage`; the live shader gets it from the glow pipeline's low-resolution picture. Glows are taken from the picture before local tone in both.
- The picker marks these looks with a CPU icon.
- Leveled Multi Camera keeps such looks on the deferred grade, because its live render has no finish.

Measured on iPhone 18 Pro Max (2026-11-11, `build/validation/LUTPIXEL1111/`): against Core Image, mean ΔE2000 0.06–0.22 per look per pixel against 0.07–0.39 from the lattice, p99 at most 2.3 against 5.1. 4K frame cost p50 2.2–3.8 ms, p95 at most 4.5 ms (lattice 1.6 / 3.6 ms).

## Face finish

`CameraLUTFaceGuard.softGlow` (FACEGLOW1102, FACESMOOTH1102) is a position-dependent finish, not part of a recipe. Seoul only, faces only: fine lines and pores take a blurred copy where they are close to their surroundings, eyes, brows and lips stay, then a little blurred light is screened on top. It needs a blur, so a look with it takes the deferred grade, not the live lattice. The look's row in the picker shows a sparkle on its face icon.

On iPhone 11 Pro, one face adds about 6 ms per 1080p frame on the GPU and about 15 ms per 4K frame. Frames with no face add nothing.

LUTMERGE1103: Lisbon became Porto and Quebec became Kyoto. `CameraLUTPresets.currentIdentifier` carries saved selections and queued takes across.

## Berlin and skin

Berlin keeps only clean red, yellow, green, blue and skin. Skin is chosen by colour as well as through the face guard, so arms, necks and faces the detector misses keep it: a band at hue 40 with a low chroma gate and a chroma ceiling (`chromaCeiling`), so orange stays grey. Skin measured on a real person overcast and in shade sits at hue 31…38, chroma 0.025…0.09. Pale pink-brown wood in that range keeps some colour; that is the accepted cost.

## Styles

`CameraLUTStylize` (STYLIZE1102) needs neighbouring pixels, so it is part of `CameraLUTFinish`, not a recipe. One path serves all of them: smoothing at no more than 1080 pixels on the short side, edges found in the smooth picture, then a paint kernel assembled from only the steps a style uses, drawing at full resolution. Preview, photo, video and thumbnails get it through `filteredImage`.

| City | Style | What it does |
|---|---|---|
| Brussels | Comic | Heavy ink, rough clumps, strong shade |
| Rio | Animation | Thin lines, soft shade steps, skin and open sky kept continuous |
| Florence | Sketch | Pencil lines and hatching, hardly any colour |
| Mumbai | Watercolour | Bleeding, pigment beside edges, bare paper in highlights |
| Mexico City | Oil | Kuwahara with strokes along contours, lit relief |
| Montreal | 3D game | Clean surfaces, shade steps, shade and light along edges. Worked out from the photo with no depth, so it is an approximation of a rendered frame |
| Porto | Film | Recipe shoulder and lifted blacks, halation, fine grain |
| Manila | Old digital camera | Recipe colour and white balance, oversharpening, colour noise in the dark |
| Naples | Old print (PRINT1111) | Yellowed, faded recipe; grain; a worn paper frame, stains, a light leak, dust and scratches fixed to the picture. Photos only |
| Cape Town | Colour steps | Six steps of lightness and chroma, with clean red, green, blue and yellow reduced to a few loud ones |
| New York | Pop art | Flat near-primary fields, deep darks, halftone dots |

PHOTOONLY1111: `CameraLUTPresets.isPhotoOnly` marks Naples. The picker shows a photo icon, and in a mode that records video it is no look, on the viewfinder and in the take.

Paper, hatching and pigment follow a noise fixed to the picture's position, so they hold still between frames. Film grain and colour noise take a new seed on each `apply`, so they move like grain. Video noise can still move a level's edge from frame to frame.

The live grade's lattice only holds a colour map, so `liveLUTGradingEligible` sends these takes to the deferred grade.

## Tuning against the chart

Setup: room dark, iPad on BOKKI Chart's waiting screen (True Tone and Night Shift off), iPhone on a tripod with the whole screen in frame, unlocked.

```bash
xcrun devicectl device process launch --device 00008030-001628201AD2802E --terminate-existing com.taption.shotguide -- -ShotGuideUITestPerformance -ShotGuideUITestRecipeChart
```

```bash
xcrun devicectl device copy from --device 00008030-001628201AD2802E --domain-type appDataContainer --domain-identifier com.taption.shotguide --source Documents/LUTRECIPE1102/chart.json --destination build/validation/LUTRECIPE1102/chart.json
```

Default colours: the chart's 24 patches, the 10 Monk skin tones and a 12-step hue ring. For specific colours or looks, copy `Documents/LUTRECIPE1102/chart-plan.json` to the app first: `{"targets":[{"label":"…","p3":[r,g,b]}],"looks":["shotguide-…"]}`.

Each row has `sent_p3`, `raw_linear_p3` (sensor, white screen = 1), `photo_p3` (Apple's processing, what a look receives from a photo) and `looks` (each look's output for that shot). Shots are kept in `Documents/CALIB1101/latest`, never in Photos. Video frames take another path through Apple's processing, which this does not measure.

### Chart check (FORMULA1102)

The 24 patches shot by iPhone 18 Pro Max on 2026-11-01 (`Documents/CALIB1101/latest/03…05-Chart-*.heic`, HEIC from the first calibration sequence, 1.0.3 build 119) read ΔE2000 13.0 against the X-Rite values, at most 19.1, with greys about 18 L* too bright, white clipped and a blue cast (b* −15). Exposure and white balance alone give 6.6, and a tone curve on the neutrals 5.7. That is Apple's processing and the iPad screen, not the looks, so it is not built into any recipe: it belongs to the calibration profile, which runs before the look and measures linear RAW. What the recipes correct is what the looks themselves do to the chart's reference colours: skin hue under the cubes of Rome, Paris and Stockholm, and washed-out skin in Santorini. Stockholm's cube still turns skin about −70° and relies on the face guard.

## Speed

`-ShotGuideUITestRecipeBench` writes `Documents/LUTRECIPE1102/bench.json`. Results: `docs/verification/IP11NIGHT1101.md`.
