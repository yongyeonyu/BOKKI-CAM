# CAMUI829A1 Design QA

## Comparison input

- Source reference: `/Users/u_mo_c/Downloads/스크린샷,_2026-08-29_23.20.51.png` (1179 × 2556)
- Implementation preview: `/tmp/CAMUI829A1-preview-attachments/76204CB2-0F78-4299-9E62-F9D6A99870DE.png` (1178 × 2556)
- Device and viewport: iPhone 14 Pro, portrait, real-device capture
- State: time-lapse initial mode, idle/non-recording, `주의` resource status, `1080 × 1920 · 9:16 · 30`, `.5 1x 2 3 4 8`, `타임랩스` selected

The source and implementation were reviewed together in one comparison input at the same portrait viewport. The one-pixel width difference is from the source screenshot and device capture; no layout scaling was applied.

## Scope comparison

- Top-left status/readiness cluster matches the marked placement.
- Top-right action capsule and the format capsule below it match the marked placement.
- Zoom preset strip and bottom mode bar match the marked placement, with `타임랩스` selected.
- Blue checkmarks, white redactions, the red circle, system chrome, and live camera content were treated as annotations or device-owned content, not app UI requirements.

## QA findings

- No actionable P0, P1, or P2 visual findings.
- Device-owned status chrome and the live camera scene vary between captures and are intentionally not compared as app layout.
- Accessibility readback passed for the status control, top actions, video format control, lens strip, and time-lapse mode.

## QA history

- Initial implementation comparison: adjusted the resource status to leading, placed actions at the top trailing edge, and placed the video-format control below it at the trailing edge.
- Final comparison: no further visual correction required.
- `git diff --check`: passed.
- Real-device UI tests: `testTimeLapseCameraLayoutPreviewOnRealDevice` passed; `testVisualAuditScreensOnRealDevice` passed after the UI change.

# CAMUI829E5 Design QA

## Comparison input

- Source reference: `/var/folders/q1/0p9tcvnx7yx5l12y55zm4tdm0000gn/T/codex-clipboard-0154854a-b4b2-42a5-9cee-f5964b898f6f.png` (582 × 250 lower-control crop)
- Implementation preview: `/tmp/CAMUI829E5-sim-photo-preview.png` (1206 × 2622, Photo portrait simulator)
- Combined lower-control comparison: `/tmp/CAMUI829E5-lower-ui-comparison.png`
- State: Photo idle, `1x` selected, current mode title `사진`

The reference crop and the normalized implementation lower-control crop were opened together. The requested layout relationship matches: the zoom selector is grouped at the bottom directly above the mode/capture bar, the selected zoom is centered, and the capture/mode control remains below it. The reference crop contains a different neighboring mode state, so only the requested zoom relocation and shared lower-control geometry were compared.

## QA findings

- No actionable P0, P1, or P2 visual findings for CAMUI829E5.
- `lensStrip` now lives inside `bottomControls`; it is centered above the gray mode bar instead of floating in the live area.
- Existing `1x` selection, zoom buttons, shutter action, mode swipe, and accessibility identifiers remain in the same functional path.
- Simulator-only system status/resource indicators and the unavailable live sensor feed are device-owned differences, not this UI change.

## Verification

- Simulator app build: passed.
- `testPhotoModePickerSwipeAndLowerShutterLayoutOnSimulatorPreview`: passed, including zoom-strip-above-mode-bar geometry and Photo→Portrait swipe readback.
- `git diff --check`: passed.
- iPhone 14 Pro UI touch/readback: not run; Xcode authentication gate remains separate.

final result: passed

# HUD831DSH1 Design QA

## Comparison input

- Source reference: `/Users/u_mo_c/.codex/generated_images/01a04de2-594c-7f12-9ed2-c45885417465/exec-ba102f11-0a94-4287-abd7-75f801fed881.png` (853 × 1844)
- Implementation preview: `/private/tmp/HUD831DSH1-final.5T8HQC/79F6F9A2-74FC-45C3-9AE1-317538C4B10E.png` (1206 × 2622)
- Normalized side-by-side comparison: `/private/tmp/HUD831DSH1-comparison.png` (1706 × 1844)
- Device and viewport: iPhone 17 Pro simulator, portrait, 3x implementation capture normalized to the 853 × 1844 source viewport
- State: dual capture ride dashboard fixture, recording controls visible, Seoul route fixture, 9 km/h, 21 m altitude, 1.62 km distance, 3% grade, 142 BPM

The complete source and implementation screens were normalized to the same height and opened together in one comparison input. The full viewport was used because the requested dashboard is a composition of the upper telemetry rails, center capture region, lower route map, and bottom camera controls. No smaller crop would preserve all of those relationships.

## Scope comparison

- The dashboard preserves the selected option 2 structure: timestamp at upper leading, three stacked metrics at leading, pace and heart-rate metrics at trailing, and a full-width route widget near the bottom.
- Telemetry uses borderless white labels over the camera preview; the route widget is clipped to a compact strip and does not compete with the capture controls.
- The implementation keeps ShotGuide's production top controls, shutter, mode rail, and zoom controls rather than copying brand-specific elements from the visual reference.
- The target street scene and operational OpenFreeMap tiles differ from the simulator's black camera surface and network-fallback GPS radar. These are fixture/environment differences, not geometry substitutions.

## QA findings

- No actionable P0, P1, or P2 visual findings remain.
- The timestamp, telemetry rails, heart-rate status, map strip, and bottom controls are readable without overlap at the verified portrait viewport.
- The dashboard intentionally suppresses the visible audio waveform widget while preserving audio capture, so the telemetry and route map remain unobstructed.
- Accessibility identifiers and readable labels are exercised by the focused UI test.

## QA history

1. The initial fixture requested location permission and the system alert blocked the target state. The UI-test fixture was changed to use deterministic route telemetry without requesting location access.
2. The horizontal `마이크 준비 중` card covered the route map. The production dashboard state now hides waveform UI while audio recording remains active.
3. The initial map surface expanded from its content width and occupied too much vertical space. Its outer frame is now fixed and clipped to 150 points.
4. The inactive heart-rate provider repeatedly published `nil` and cleared the deterministic fixture. The unavailable provider is now idempotent and only clears on an actual active-to-inactive transition.
5. The final focused simulator UI test passed 1/1 and verified all dashboard metrics, the absence of waveform overlap, and the final screenshot state.

final result: passed
