# BIM8F4K2Q6 — Bokki Cam feature artwork

Created 2026-10-08. Feature baseline: submitted 1.0.3(16), commit `64c653e`.

## Deliverables

- `bokki-cam-compose-1206x2622.png`: 1206 × 2622, opaque PNG.
- `bokki-cam-creator-1206x2622.png`: 1206 × 2622, opaque PNG.
- `bokki-cam-compose-web.jpg`, `bokki-cam-creator-web.jpg`: 603 × 1311, opaque JPEG.
- `composition-original.png`, `creator-original.png`: original generated raster sources before export scaling.
- `official-AppIcon.png`: unchanged copy of the verified app icon.
- `prompts.json`: exact generation prompts; editable text, not a layered layout.
- `manifest.json`: provenance, dimensions and SHA-256 records.

## English copy

### Composition

Bokki Cam / COMPOSE & CAPTURE

**Find your frame.**

Composition guides and multi-camera capture.

Multi-camera availability depends on device and mode.

### Creator

Bokki Cam / CREATE WITH INTENTION

**Your words. Your color.**

Creator teleprompter. LUT color controls.

Sample script in the illustration: “A new perspective.”

Both footers: **ILLUSTRATIVE FEATURE ARTWORK / Not an app screenshot.**

## Provenance and limits

These are completed illustrative website marketing drafts, not genuine device screenshots. All coastal scenes, translucent frames and script/color illustrations were generated with the built-in image_gen tool. They are not photos or videos captured by this app, actual LUT output comparisons, or replicas of the application's controls. Generated imagery is not embedded inside any actual UI. No public-safe submitted-build screen was available in the reviewed assets; the historical STORE28002 screenshot directory is absent. Existing private camera screenshots were not reused.

The supplied AppIcon.png was a generation reference. The small lens marks in the posters are generated adaptations rather than pixel-identical reproductions. The unchanged official icon is supplied separately for exact brand placement by the website designer. The website name Bokki Cam follows the website brief; the submitted app is still named YYY CAM. No download, release, price, speed, FPS, or universal compatibility claim appears in the artwork.

Actual device UI must be captured and incorporated before treating these as App Store screenshot submissions. Dimensions and opacity alone do not make them submission-ready. Layered editable artwork is unavailable; preserve the original generated PNGs and exact prompts for revisions.

## Feature and build evidence

All paths below are relative to the ShotGuide repository.

- `ShotGuide/CameraGridSettingsPanel.swift`: composition grid/preset controls.
- `ShotGuide/MultiCamCaptureService.swift`: supported multi-camera graph and device capability handling.
- `ShotGuide/CameraCreatorPromptSettingsView.swift`: Creator teleprompter script/cadence settings.
- `ShotGuide/CameraLUTPickerView.swift`: LUT selection/import controls.
- `ShotGuide/CameraLUTPreview.swift`: LUT preview implementation.
- `test.md`, RELAPP1007: archive/export/signing, 1.0.3(16) TestFlight and review submission evidence. No new claim about current review status is made by these images.
- `test.md`, APRREV1007: real multi-camera aperture graph checks, not universal capture or visual quality proof.

## Validation

Both full-size exports were checked with sips: 1206 × 2622, hasAlpha=no. Both web exports: 603 × 1311, hasAlpha=no. Visual inspection confirmed readable English copy, qualifications and illustrative-artwork disclosure without an invented app UI. The export only resampled the generated raster to requested delivery sizes. App source, signing, build outputs, submissions and device/user data were not changed. No commit, push or website publication was performed.
