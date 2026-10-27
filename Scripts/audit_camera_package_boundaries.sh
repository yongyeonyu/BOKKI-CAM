#!/bin/zsh
set -euo pipefail

repository_dir="$(cd "$(dirname "$0")/.." && pwd)"
cd "$repository_dir"

typeset -a package_manifests
while IFS= read -r manifest; do
  package_manifests+=("$manifest")
done < <(
  find Packages ShotGuideCameraKit \
    \( -type d \( -name .build -o -name .git -o -name build \) -prune \) -o \
    \( -name Package.swift -type f -print \) | sort
)

if (( ${#package_manifests[@]} == 0 )); then
  print -u2 'No camera package manifests were found.'
  exit 1
fi

# TEST1024A: 이 Mac은 SwiftPM 샌드박스가 막혀 있어(sandbox_apply: Operation not permitted)
# `swift package describe`가 실패한다. 그 경우 매니페스트 검증만 건너뛰고
# 소스 경계 검사는 그대로 수행한다. 통과로 보고하지 않고 경고를 남긴다.
manifest_validation_skipped=0
manifest_validation_reason=''
if [[ "${SKIP_MANIFEST_VALIDATION:-0}" == "1" ]]; then
  manifest_validation_skipped=1
  manifest_validation_reason='SKIP_MANIFEST_VALIDATION=1'
fi

if (( ! manifest_validation_skipped )); then
  for manifest in "${package_manifests[@]}"; do
    if ! describe_error="$(swift package --package-path "${manifest:h}" describe --type json 2>&1 >/dev/null)"; then
      if [[ "$describe_error" == *"sandbox_apply"* || "$describe_error" == *"Operation not permitted"* ]]; then
        manifest_validation_skipped=1
        manifest_validation_reason='SwiftPM 샌드박스 차단(sandbox_apply: Operation not permitted)'
        break
      fi
      print -u2 "Manifest validation failed: ${manifest:h}"
      print -u2 -r -- "$describe_error"
      exit 1
    fi
  done
fi

if (( ! manifest_validation_skipped )); then
  if ! deps_error="$(swift package --package-path ShotGuideCameraKit show-dependencies --format json 2>&1 >/dev/null)"; then
    if [[ "$deps_error" == *"sandbox_apply"* || "$deps_error" == *"Operation not permitted"* ]]; then
      manifest_validation_skipped=1
      manifest_validation_reason='SwiftPM 샌드박스 차단(sandbox_apply: Operation not permitted)'
    else
      print -u2 'Dependency resolution failed for ShotGuideCameraKit.'
      print -u2 -r -- "$deps_error"
      exit 1
    fi
  fi
fi

typeset -a contract_roots mode_roots interaction_roots ui_roots hardware_roots health_roots runtime_roots mode_runtime_roots multi_photo_runtime_roots multi_camera_runtime_roots multi_camera_mode_runtime_roots dual_aspect_runtime_roots single_camera_runtime_roots
contract_roots=(Packages/CameraContracts/Sources)

while IFS= read -r source_root; do
  mode_roots+=("$source_root")
done < <(
  find Packages -mindepth 2 -maxdepth 2 -type d -path '*CameraMode/Sources' -print
  find ShotGuideCameraKit/Sources -mindepth 1 -maxdepth 1 -type d \
    \( -name '*CameraMode' -o -name CameraModesKit -o -name '*Modes' \
       -o -name MultiPhotoModeKit -o -name PanoramaModeKit \) -print
)

while IFS= read -r source_root; do
  interaction_roots+=("$source_root")
done < <(
  find ShotGuideCameraKit/Sources -mindepth 1 -maxdepth 1 -type d \
    -name CameraInteractionKit -print
)

while IFS= read -r source_root; do
  ui_roots+=("$source_root")
done < <(
  find Packages ShotGuideCameraKit/Sources -type d \
    \( -name CameraUI -o -name CameraUIComponents -o -name CameraPreviewUI \) -print
)

while IFS= read -r source_root; do
  hardware_roots+=("$source_root")
done < <(
  find Packages ShotGuideCameraKit/Sources -type d \
    \( -name CameraHardwareKit -o -name CameraHardwareDomain -o -name SensorAudioRuntime \) -print
)

while IFS= read -r source_root; do
  health_roots+=("$source_root")
done < <(
  find Packages ShotGuideCameraKit/Sources -type d \
    \( -name DeviceHealthKit -o -name DeviceHealthDomain -o -name DeviceHealthRuntime \) -print
)

while IFS= read -r source_root; do
  runtime_roots+=("$source_root")
done < <(
  find Packages ShotGuideCameraKit/Sources -type d -name CameraSessionRuntime -print
)

while IFS= read -r source_root; do
  mode_runtime_roots+=("$source_root")
done < <(
  find ShotGuideCameraKit/Sources -mindepth 1 -maxdepth 1 -type d -name VideoModeRuntime -print
)

while IFS= read -r source_root; do
  multi_photo_runtime_roots+=("$source_root")
done < <(
  find ShotGuideCameraKit/Sources -mindepth 1 -maxdepth 1 -type d -name MultiPhotoModeRuntime -print
)

while IFS= read -r source_root; do
  multi_camera_runtime_roots+=("$source_root")
done < <(
  find ShotGuideCameraKit/Sources -mindepth 1 -maxdepth 1 -type d -name MultiCameraRuntime -print
)

while IFS= read -r source_root; do
  multi_camera_mode_runtime_roots+=("$source_root")
done < <(
  find ShotGuideCameraKit/Sources -mindepth 1 -maxdepth 1 -type d -name MultiCameraModeRuntime -print
)

while IFS= read -r source_root; do
  dual_aspect_runtime_roots+=("$source_root")
done < <(
  find ShotGuideCameraKit/Sources -mindepth 1 -maxdepth 1 -type d -name DualAspectModeRuntime -print
)

while IFS= read -r source_root; do
  single_camera_runtime_roots+=("$source_root")
done < <(
  find ShotGuideCameraKit/Sources -mindepth 1 -maxdepth 1 -type d -name SingleCameraModeRuntime -print
)

failure_count=0

check_sources() {
  local rule_name="$1"
  local pattern="$2"
  shift 2
  local -a source_roots=("$@")
  local matches

  if (( ${#source_roots[@]} == 0 )); then
    return
  fi
  # REVTOP1027: a type named in a `//` or `///` comment is documentation, not a dependency.
  matches="$(rg -n --glob '*.swift' "$pattern" "${source_roots[@]}" \
    | rg -v '^[^:]+:[0-9]+:[[:space:]]*//' || true)"
  if [[ -n "$matches" ]]; then
    print -u2 "Boundary violation: $rule_name"
    print -u2 -r -- "$matches"
    (( failure_count += 1 ))
  fi
}

check_sources \
  'CameraContracts must remain platform-light' \
  '^[[:space:]]*(@preconcurrency[[:space:]]+)?import[[:space:]]+(AVFoundation|UIKit|SwiftUI|CoreImage|Metal|MetalKit)([[:space:]]|$)' \
  "${contract_roots[@]}"

check_sources \
  'mode policy targets must not import capture or UI frameworks' \
  '^[[:space:]]*(@preconcurrency[[:space:]]+)?import[[:space:]]+(AVFoundation|UIKit|SwiftUI)([[:space:]]|$)' \
  "${mode_roots[@]}"

check_sources \
  'mode policy targets must not own capture sessions' \
  'AVCapture(Session|MultiCamSession|DeviceInput|PhotoOutput|MovieFileOutput)|\.(startRunning|stopRunning)[[:space:]]*\(' \
  "${mode_roots[@]}"

check_sources \
  'CameraInteractionKit must remain platform and UI independent' \
  '^[[:space:]]*(@preconcurrency[[:space:]]+)?import[[:space:]]+(AVFoundation|UIKit|SwiftUI|CoreImage|Metal|MetalKit)([[:space:]]|$)' \
  "${interaction_roots[@]}"

check_sources \
  'CameraInteractionKit must not own capture services or sessions' \
  'CameraCaptureService|MultiCamCaptureService|DualAspectLensCaptureService|MultiPhotoCaptureService|AVCapture(Session|MultiCamSession)' \
  "${interaction_roots[@]}"

check_sources \
  'CameraUI must not import AVFoundation' \
  '^[[:space:]]*(@preconcurrency[[:space:]]+)?import[[:space:]]+AVFoundation([[:space:]]|$)' \
  "${ui_roots[@]}"

check_sources \
  'CameraUI must not depend on concrete capture services or sessions' \
  'CameraCaptureService|MultiCamCaptureService|DualAspectLensCaptureService|MultiPhotoCaptureService|AVCapture(Session|MultiCamSession)' \
  "${ui_roots[@]}"

check_sources \
  'CameraHardwareKit must discover hardware without owning sessions' \
  'AVCapture(Session|MultiCamSession)|\.(startRunning|stopRunning|beginConfiguration|commitConfiguration)[[:space:]]*\(' \
  "${hardware_roots[@]}"

check_sources \
  'DeviceHealthKit must remain free of capture and UI frameworks' \
  '^[[:space:]]*(@preconcurrency[[:space:]]+)?import[[:space:]]+(AVFoundation|UIKit|SwiftUI|CoreImage|Metal|MetalKit)([[:space:]]|$)' \
  "${health_roots[@]}"

check_sources \
  'DeviceHealthKit must return decisions instead of mutating sessions' \
  '\.(startRunning|stopRunning|beginConfiguration|commitConfiguration)[[:space:]]*\(' \
  "${health_roots[@]}"

check_sources \
  'CameraSessionRuntime must coordinate lifecycle without platform sessions' \
  '^[[:space:]]*(@preconcurrency[[:space:]]+)?import[[:space:]]+(AVFoundation|UIKit|SwiftUI|CoreImage|Metal|MetalKit)([[:space:]]|$)|AVCapture(Session|MultiCamSession)' \
  "${runtime_roots[@]}"

check_sources \
  'mode runtime targets must not own capture sessions or UI' \
  '^[[:space:]]*(@preconcurrency[[:space:]]+)?import[[:space:]]+(UIKit|SwiftUI)([[:space:]]|$)|AVCapture(Session|MultiCamSession|DeviceInput|PhotoOutput)|\.(startRunning|stopRunning)[[:space:]]*\(|CameraCaptureService|MultiCamCaptureService|MultiPhotoCaptureService' \
  "${mode_runtime_roots[@]}"

check_sources \
  'MultiPhotoModeRuntime must not import UI or another capture service' \
  '^[[:space:]]*(@preconcurrency[[:space:]]+)?import[[:space:]]+(UIKit|SwiftUI)([[:space:]]|$)|CameraCaptureService|MultiCamCaptureService|DualAspectLensCaptureService' \
  "${multi_photo_runtime_roots[@]}"

check_sources \
  'MultiCameraRuntime must not own capture graphs, UI, or app-only adapters' \
  '^[[:space:]]*(@preconcurrency[[:space:]]+)?import[[:space:]]+(UIKit|SwiftUI)([[:space:]]|$)|AVCapture(Session|MultiCamSession|DeviceInput|PhotoOutput|MovieFileOutput)|CameraCaptureService|MultiCamCaptureService|DualAspectLensCaptureService|CameraDiagnostics|CaptureMetadataSnapshot|MediaTrackReadback|DualCaptureSyncManifest' \
  "${multi_camera_runtime_roots[@]}"

check_sources \
  'MultiCameraModeRuntime must keep UI, persistence, and app-only adapters outside the package' \
  '^[[:space:]]*(@preconcurrency[[:space:]]+)?import[[:space:]]+(UIKit|SwiftUI)([[:space:]]|$)|CameraDiagnostics|CaptureMetadataSnapshot|CameraSensorDriver|AudioWaveformMeter|DualCaptureSyncManifest|DualCaptureTake|CameraPrivacySanitizer|MultiCamCaptureService|DualAspectLensCaptureService|DualAspectVideoProcessor|MediaTrackReadback' \
  "${multi_camera_mode_runtime_roots[@]}"

check_sources \
  'DualAspectModeRuntime must keep app UI, persistence, diagnostics, and preview adapters outside the package' \
  '^[[:space:]]*(@preconcurrency[[:space:]]+)?import[[:space:]]+(UIKit|SwiftUI)([[:space:]]|$)|CameraCaptureService|MultiCamCaptureService|CameraDiagnostics|CaptureMetadataSnapshot|CameraPrivacySanitizer|DualAspectVideoProcessor|CameraSensorDriver|AudioWaveformMeter|DualCaptureSyncManifest|DualCaptureTake' \
  "${dual_aspect_runtime_roots[@]}"

check_sources \
  'SingleCameraModeRuntime must own only AVFoundation session lifecycle, not app UI or capture orchestration' \
  '^[[:space:]]*(@preconcurrency[[:space:]]+)?import[[:space:]]+(UIKit|SwiftUI)([[:space:]]|$)|CameraCaptureService|MultiCamCaptureService|CameraSensorDriver|HorizonLockFrameProcessor|CameraDiagnostics' \
  "${single_camera_runtime_roots[@]}"

check_sources \
  'DualCaptureRecordingCoordinator must be owned by MultiCameraRuntime' \
  '^[[:space:]]*(public[[:space:]]+)?(final[[:space:]]+)?class[[:space:]]+DualCaptureRecordingCoordinator' \
  ShotGuide

check_sources \
  'AVFoundation stabilization mode writes must be owned by VideoModeRuntime' \
  'preferredVideoStabilizationMode[[:space:]]*=([^=]|$)' \
  ShotGuide

check_sources \
  'CameraCaptureController must route backend lifecycle through CaptureSessionCoordinator' \
  '(captureService|multiCamService|dualAspectLensService|multiPhotoCaptureService)\.(start|reconfigure|reset|stop|preparePreview)[[:space:]]*\(' \
  ShotGuide/CameraCaptureController.swift

for module_name in CameraModesKit MultiCameraModes MultiCameraRuntime DualAspectModeRuntime VideoModes VideoModeRuntime MultiPhotoModeRuntime CameraInteractionKit CameraUI SingleCameraModeRuntime; do
  if ! rg -q "^[[:space:]]*import[[:space:]]+${module_name}([[:space:]]|$)" ShotGuide; then
    print -u2 "Boundary violation: production app must import ${module_name}"
    (( failure_count += 1 ))
  fi
done

for module_name in StillModes MultiCameraModes MultiPhotoModeKit VideoModes; do
  if ! rg -q "^[[:space:]]*import[[:space:]]+${module_name}([[:space:]]|$)" \
    ShotGuideCameraKit/Sources/CameraModesKit; then
    print -u2 "Boundary violation: CameraModesKit registry must import ${module_name}"
    (( failure_count += 1 ))
  fi
done

legacy_mode_bridges='(Photo|Video|Portrait|SpatialPhoto|SpatialVideo|Cinematic|Panorama|SlowMotion|TimeLapse|DualVideo|Creator|MultiPhoto|DualAspect)CameraModeBridge'
legacy_bridge_matches="$(rg -n "$legacy_mode_bridges" ShotGuide ShotGuideCameraKit/Package.swift "BOKKI CAM.xcodeproj"/project.pbxproj || true)"
if [[ -n "$legacy_bridge_matches" ]]; then
  print -u2 'Boundary violation: legacy mode bridge products must be removed after CameraModesKit adoption'
  print -u2 -r -- "$legacy_bridge_matches"
  (( failure_count += 1 ))
fi

typeset -a legacy_mode_manifests
while IFS= read -r manifest; do
  legacy_mode_manifests+=("$manifest")
done < <(find Packages -mindepth 2 -maxdepth 2 -path '*CameraMode/Package.swift' -type f -print | sort)
if (( ${#legacy_mode_manifests[@]} > 0 )); then
  print -u2 'Boundary violation: legacy per-mode package roots must be removed after CameraModesKit adoption'
  print -u2 -r -- "${(F)legacy_mode_manifests}"
  (( failure_count += 1 ))
fi

if (( failure_count > 0 )); then
  print -u2 "Camera package boundary audit failed with $failure_count rule violation(s)."
  exit 1
fi

if (( manifest_validation_skipped )); then
  print -u2 "경고: 매니페스트 검증을 건너뛰었습니다 — ${manifest_validation_reason}"
  print -u2 "      소스 경계 검사만 통과했습니다. 매니페스트·의존성 해석은 다른 환경에서 확인해야 합니다."
  print "Camera package boundary audit partially passed (source checks only): ${#package_manifests[@]} manifests found, prohibited ownership/import violations 0."
  exit 0
fi

print "Camera package boundary audit passed: ${#package_manifests[@]} manifests resolved, dependency cycles 0, prohibited ownership/import violations 0."
