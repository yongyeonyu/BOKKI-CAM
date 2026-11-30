# CALIB1101 — BOKKI CAM ↔ BOKKI Chart calibration link (protocol v1)

CHARTNAME1101: BOKKI Checker was renamed BOKKI Chart. Builds already installed still send `app`: "BOKKI Checker"; the CAM reads neither `app` value (discovery uses `pv` and `token`, `ready` is decoded without it), so both connect. "Checker" below means the same app; the bundle ID, service type `bokki-calib` and `pv` are unchanged. Stored profiles keep their `checkerDevice` key.

User request (2026-11-01): connect BOKKI Checker (iPad/iPhone colour-chart display app, repo
`~/Documents/BOKKI Color`) and BOKKI CAM so the camera calibrates itself against the on-screen chart.
Shipped as a **user feature** from the start. Results feed three uses: a per-device colour-correction
profile applied before the look, data for tuning the bundled LUTs, and a colour regression check.

Both apps must implement this document exactly; the copy here is the source of truth. Any change
bumps `protocolVersion` and is made in both repositories.

## Roles and transport

- Transport: MultipeerConnectivity, no server. It runs over Bluetooth and peer-to-peer Wi-Fi automatically (user: "connect over Bluetooth"), so the devices only need to be near each other — no router. Bonjour service type **`bokki-calib`**
  (Info.plist: `NSLocalNetworkUsageDescription`, `NSBonjourServices` = `_bokki-calib._tcp`, `_bokki-calib._udp`).
- **Checker = advertiser** (`MCNearbyServiceAdvertiser`), display name = device name. It shows the
  targets. It accepts one camera at a time.
- **CAM = browser** (`MCNearbyServiceBrowser`) and controller. It asks for targets and shoots them.
- Discovery info (advertiser): `["app": "BOKKI Chart", "pv": "1", "token": "<token>"]`. CAM ignores
  peers with another `pv`. CAM invites each Checker **once**; a second invitation while the first is
  still connecting would be declined and drop both.
- **QR connect** (user, 2026-11-01): the Checker's waiting screen shows a QR code with
  `bokkicalib://connect?pv=1&token=<token>`, where `<token>` is a fresh random string per waiting
  screen (8+ letters/digits) that it also puts in the discovery info. BOKKI CAM reads QR codes in the
  Photo preview; on this one it opens the calibration card and connects to the Checker advertising
  that token only, and sends the token (UTF-8) as the invitation context; the Checker declines an
  invitation whose context is another token. Without a QR, CAM's Start connects to the first Checker
  it finds and sends no context.
- Messages: one JSON object per `MCSession.send(_:toPeers:with: .reliable)`, UTF-8, top-level key
  `"type"`. Unknown keys are ignored; unknown types are answered with `error`.

## Messages

All numbers are JSON numbers. Colour values are **Display P3 gamma-encoded 0…1** (what the Checker
puts on its screen) plus the published **Lab D50** reference when the chart has one.

### CAM → Checker

| type | fields | meaning |
|---|---|---|
| `hello` | `pv` (1), `app` ("BOKKI CAM"), `device` (model id, e.g. "iPhone19,7") | start; Checker answers `ready` |
| `show` | `seq` (Int, increasing), `target` (see Targets), `step`? {`index`, `total`, `label`} | put this target full screen; `step` is for showing progress |
| `captured` | `seq`, `ok` (Bool), `step`? | handshake: CAM has taken the shot for `seq`; Checker answers `ack` |
| `end` | — | calibration finished; Checker returns to its normal UI |

### Checker → CAM

| type | fields | meaning |
|---|---|---|
| `ready` | `pv`, `app` ("BOKKI Chart"), `device`, `display` {`gamut`: "P3", `brightnessLocked`: Bool, `trueTone`: Bool?, `nightShift`: Bool?, `widthPx`, `heightPx`}, `charts`: [chart ids it can show], `features`?: ["handshake"] | link up |
| `shown` | `seq`, `target`, `layout` (see Layout), `patches` (see Patch list) | target is on screen; sent **after** the frame containing it has been presented (next display link tick), never before |
| `ack` | `seq` | handshake: Checker saw `captured` for `seq`; CAM may send the next `show` |
| `error` | `seq`?, `message` | request refused (unknown chart, wrong pv, …) |

`trueTone`/`nightShift` are reported if the Checker can know them; when it cannot, it shows a
one-line reminder to switch them off. The CAM refuses to calibrate while `brightnessLocked` is false.

### Targets

- `{"kind": "chart", "id": "<chart id>"}` — a patch chart from the Checker catalog, **full-screen
  fill layout** (not physical ratio). v1 uses `cc24_after2014` (24 patches, 4×6) as the default.
- `{"kind": "flat", "p3": [r, g, b]}` — the whole screen one colour, **any colour the CAM asks for**
  (user requirement, 2026-11-01): white `[1,1,1]` for exposure and white balance, each chart patch's
  `p3` in turn, grey, black, or any other value. Edge to edge, no fiducials, no text, no UI chrome;
  the value is drawn exactly as sent (Display P3, no tone mapping or user tuning). The Checker must
  accept every `p3` in 0…1 — it is not limited to its catalog. `shown` for a flat has no `layout`
  and an empty `patches` list.

### Layout (in `shown`)

Lets the CAM find patches without guessing:

- `rows`, `columns`: patch grid.
- `marginFraction`: border around the grid as a fraction of the screen's shorter side (black).
- `gapFraction`: gap between patches as a fraction of one patch side (black).
- `fiducials`: true — four **white squares** in the screen corners, each `0.06 × shorter side`,
  inset `0.02 × shorter side` from the edges, on black. The CAM finds them to locate the screen and
  undo perspective. Patches never touch the fiducials.
- `orientation`: "portrait" | "landscape" — how the grid is drawn relative to the device's native
  portrait orientation; patch order is always row-major from the top-left as drawn.

### Patch list (in `shown`)

`[{"index": 0, "name": "dark skin", "row": 0, "column": 0, "p3": [r, g, b], "lab": [L, a, b] | null}, …]`
in row-major order. `p3` is exactly what was drawn (after any user tuning of the chart).

## Sequence (v1)

Every shot is one handshake round (user: "talk to each other step by step, not too fast"):
CAM `show` (+`step`) → Checker draws it, `shown` → CAM waits 1 s for the picture to settle and shoots
→ CAM `captured` → Checker `ack` → next round. While a round is open the Checker keeps the target on
screen and shows the step label and `index / total` small enough not to touch the measured area
(or nothing at all on flats). A Checker without `"handshake"` in `features` gets a 0.3 s pause
instead of `captured`.

1. CAM `hello` → Checker `ready`.
2. CAM `show flat white` → `shown` → CAM meters 2 s, then locks exposure and white balance.
3. Round "White": flat `[1,1,1]`. Round "Black": flat `[0,0,0]`. The CAM finds the screen as the
   area that changed between these two shots (room lights and reflections drop out), so flats must be
   edge to edge with nothing else drawn.
4. Rounds "Chart 1…3 of 3": chart `cc24_after2014`; CAM samples the inner half of each patch.
5. One round per chart patch: flat `<patch p3>`, labelled with the patch name; CAM reads the middle
   half of the screen.
6. CAM `end`. Total 29 rounds for a 24-patch chart.

Timeouts: `ready` 5 s, `shown` 3 s, `ack` 5 s; the CAM retries `show` once with the same `seq`, then
stops with a message. The Checker re-sends `shown` if it receives a duplicate `seq`.

The fit uses both sets (chart patches and full-screen colours); the report lists the full-screen
ones as `flat: <patch name>`. The CAM keeps the latest run's photos in its app container
(`Documents/CALIB1101/latest/NN-label.heic`) for checking a failed run.

## Sequence v2 (CALIBV2-1101, user: skin-tone calibration, closer Checker rounds)

The v1 run measured Apple-processed HEIC photos: Smart HDR / local tone mapping pulled every grey
flat to the same brightness (0.19…0.95 all read ≈ 0.8) and the chart patches were sampled in the
wrong places, so ΔE only went 24 → 22. v2 changes the measurement, not the transport:

- **Linear RAW.** Every shot is a Bayer RAW (DNG) at the locked exposure, developed with
  `CIRAWFilter` with boost, local tone mapping and EDR off, read as linear Display P3. Values are
  scaled so the white flat has luminance 1. A lens without Bayer RAW (virtual multi-camera devices)
  cannot be calibrated; the card says to pick a single lens.
- **Full-screen colours only.** The fit uses flats; the chart target is no longer shot.
- **One look per profile, two focuses.** The card picks *Balanced* (all colours weighted equally) or
  *Skin* (the Checker's two skin patches plus the 10 Monk Skin Tone scale tones weighted ×6,
  neutrals ×2, the rest ×0.5). Monk Skin Tone scale © Google, CC BY 4.0; the CAM converts its sRGB
  values to Display P3 and sends them as ordinary flats.
- **Profile:** weighted least-squares 3×3 matrix on linear P3, pulled gently toward identity
  (ridge), applied before that look only. Re-running a look replaces its profile; the look menu's
  trash button removes it (the look returns to its uncalibrated default).

Rounds (each one `show` → `shown` → shot → `captured` → `ack`, `step.phase` in brackets):

1. `[setup]` White (meter 2 s, lock exposure and white balance), then "White" and "Black" shots —
   the screen is found from their difference.
2. `[exposure]` "Grey 50 %" and "Grey 20 %" flats. The CAM checks the RAW values follow the screen
   (linear ratios within ±35 %) and that ISO / shutter in every shot match the lock; otherwise it
   relocks and repeats, then stops with "Exposure did not stay locked".
3. `[measure]` One flat per chart patch (24).
4. `[skin]` Skin focus only: 10 Monk Skin Tone flats ("Skin tone 1…10").
5. `[verify]` 6 flats shot again (2 skin patches, neutral 5, red, green, blue) and corrected with
   the new profile; their ΔE is reported separately. With LUTs chosen, each target is shot once
   per LUT under one `show` (CALIB1102, *Verify per LUT*).
6. CAM `result` (when the Checker lists `"results"`) → Checker shows the result screen → `ack`.
7. CAM `end`.

Retakes: a flat whose screen area is not even (std/mean of the sampled luminance, against the
white and black shots, > 6 %, i.e. the phone moved and the samples hit the bezel or the room) is
answered with `captured ok:false`; the CAM then repeats the same target with a new `seq` and
`step.retake: true` (at most twice, then it stops with "Hold the phone still"). A shot whose ISO or
shutter readback differs from the lock by more than 2 % is also answered with `captured ok:false`,
but the run stops with "Exposure did not stay locked" instead of repeating.

`result` message:

```json
{"type":"result","seq":41,"result":{"focus":"skin","look":"Istanbul Sepia",
 "averageBefore":6.2,"averageAfter":2.1,"skinAverageAfter":1.3,"verifyAverageAfter":2.4,
 "patches":[{"name":"dark skin","p3":[0.43,0.32,0.26],"before":5.1,"after":1.2,"skin":true}]}}
```

`result.verifyLUTs` (optional, per LUT verify error) is defined in CALIB1102, *Verify per LUT*.

## What the CAM computes

- Measured P3 per patch (camera raster → Display P3), target P3 per patch.
- ΔE2000 per patch and average/max, before and after correction.
- Correction profile: 3×3 matrix (least squares on linear values) + per-channel 1D tone curve, fitted
  to the 24 patches; stored per device model + camera (lens) + date, applied before the look. Users
  can switch it off.
- A JSON report (patches, ΔE, profile, display info, sensor ISO/exposure/CCT) kept with the profile;
  developers export it for LUT tuning and regression checks.

## Limits (shown to users in plain words)

An emissive screen is not a printed card: results correct the camera relative to the Checker
screen, which is close to — but not the same as — daylight on a real chart. True Tone, Night Shift
and auto-brightness must be off; room light should be dim so the screen is not reflecting.
