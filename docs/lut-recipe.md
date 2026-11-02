# LUTRECIPE1102 — LUT recipes

A look's colour decisions as a formula, computed per pixel in OKLab, not read from a table.

## Who can change what

| Look | Recipe | Cube |
|---|---|---|
| Cities | Tuned in code and shipped (`CameraLUTRecipe.table`). Cannot be changed on the device. Converted so far: Berlin, Dublin, Helsinki, Zurich (draft values). | A converted look sets `replacesCube`; the others keep their cube. Zurich has no cube file. |
| Custom | One slot, tuned on the device. | None. |
| Imported `.cube` | Tuned on the device, applied before its cube. | Its own, always. |

## Captures

A capture uses `CameraLUTRecipeStore.frozen`: Custom and imported looks get an identifier fixed to the values at that moment (`<id>@<hash>`), stored across launches, the latest 32. Tuning later does not change a queued take. An untuned Custom is treated as no look.

## Formula

`Packages/CameraLUTKit/Sources/CameraLUTRender/CameraLUTRecipe.swift`. Order in `filteredImage`: calibration → recipe → cube → face guard → sensor → finish.

- Up to 6 bands: hue, width, fade, chroma gate, lightness range; each moves hue, chroma and lightness.
- `baseChroma` applies to what no band selects; 0 keeps only the bands' colours.
- `tint`, `warmth`, `shadowWarmth`, `highlightWarmth`, `contrast`, `shadows`, `highlights`; `skinProtection` keeps skin's own colour against all of it.
- Intensity scales the moves, not a mix with the source.

The kernel and `evaluate(linear:)` are the same formula (`testKernelMatchesTheSwiftFormula`). The kernel is Core Image Kernel Language, which is deprecated, because looks also render on software contexts, which cannot run Metal kernels. If it stops compiling, `apply` bakes the same formula into a 65³ cube and logs `recipe_kernel_unavailable`.

The Metal live grade needs no change: it bakes its 65³ lattice through `filteredImage`, so a recipe arrives in it. Between lattice points it interpolates, so live takes do not get the per-pixel edge.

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

## Speed

`-ShotGuideUITestRecipeBench` writes `Documents/LUTRECIPE1102/bench.json`. Results: `docs/verification/IP11NIGHT1101.md`.
