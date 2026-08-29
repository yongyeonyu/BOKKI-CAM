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
