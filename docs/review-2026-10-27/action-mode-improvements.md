# ACTFMT1027 — 액션 모드 개선

요청(2026-10-27): 액션 모드 개선.

대표님 선택:
- 1 보정이 되는 포맷 자동 선택(**액션일 때만**)
- 2 16:9 선택 가능
- 3 초광각으로 찍고 잘라 쓰기

## 배경 (기존 실측)

- 액션 모드에서 모드 5(`cinematicExtendedEnhanced`)는 18 Pro Max의 1080p30·4K60에서 실제로 적용된다(`2026-10-26-device-suite-18pm.md`).
- **Video 기본 포맷 4032×3024는 두 기기 모두 안정화를 지원하지 않는다**(`connectionUnsupported`, `action-mode-research.md` §9.2). 그래서 4:3·30fps로 액션을 켜도 보정이 0이었다.
- 액션 사다리 5→3→1은 런타임에서만 적용되고, 포맷 선택에서는 일부러 `.automatic`이었다(ACTMODE1024: 사용자의 해상도를 조용히 바꾸지 않기 위해).

## 1. 액션일 때 보정 가능한 포맷 선택 — 구현

- 정책: `ShotGuideCameraKit/Sources/VideoModes/ActionStabilizationFormatPolicy.swift`
  - 사다리 순서(5→3→1)대로 내려가며, 그 단계를 지원하고 **화면비와 FPS가 같은** 포맷만 후보로 남긴다.
  - 하나도 없으면 아무것도 좁히지 않는다(기존 동작과 같고, 런타임 사다리가 강등을 기록한다).
- 적용: `CameraCaptureService.preferredVideoFormatSelection`
  - Video + 액션 + Horizon Lock 꺼짐일 때만 동작한다.
  - 남은 후보 중에서는 기존 "가장 가까운 해상도" 선택이 그대로 고른다.
- **사용자가 저장한 해상도는 바꾸지 않는다.** 액션을 끄면 원래 해상도로 돌아간다.
  - 하단 칩은 기존 방식대로 `요청 → 적용`(예: `4032 × 3024 → 2016 × 1512`)으로 실제 녹화 해상도를 보여준다.
- 안정화 선택이 바뀌면 이미 그래프를 재구성하므로(`needsReconfiguration`의 `videoStabilizationChoice`), 액션을 켜는 즉시 적용된다.
- 진단: `action_stabilizable_format_selected`(requested_resolution, selected_resolution, aspect, frame_rate, rung, candidates)
- 테스트: `ActionStabilizationFormatPolicyTests` 5건

## 2. Video 16:9 선택 — 구현

- 원인:
  - Video의 화면비(`settings.aspectRatio`)를 고를 UI가 없었다(`CameraFormatSettingsPanel`은 쓰이지 않는 코드다).
  - 저장할 때마다 화면비 값이 지워져서, 실행할 때마다 4:3으로 돌아갔다(VERIFY1025 결함).
- 수정:
  - 설정 패널의 기존 **Aspect Ratio 행**을 Video 모드(단일 카메라)에도 보여준다. 선택지는 16:9와 4:3이고, Horizon Lock이 켜져 있으면 4:3과 1:1이다. **새 컨트롤은 추가하지 않았다**(UIMIN1017A).
  - 화면비를 고르면 `CameraCaptureController.setVideoAspectRatio`가 현재 렌즈에서 그 화면비를 그대로 가진 가장 큰 해상도로 옮긴다. 그래서 16:9가 4:3을 잘라 만든 것이 아니라 실제 16:9 센서 픽셀로 기록된다. FPS는 지원되면 유지한다.
  - 선택값은 `camera.video.aspectRatio`에 저장하고 실행할 때 복원한다. 저장은 선택했을 때만 한다. Horizon Lock이 화면비를 4:3으로 바꿔 쓰더라도 사용자 선택이 덮이지 않게 하기 위해서다.
- 진단: `video_aspect_ratio_selected`
- 참고: `aspectRatio`는 Video 계열 모드(슬로모션·타임랩스 등)가 함께 쓰는 값이다. 16:9를 고르면 그 모드들도 16:9로 프레이밍된다.

## 3. 액션 때 초광각으로 찍고 잘라 쓰기 — 이번에 구현하지 않음

다음 세 가지가 실기기 확인 없이는 정할 수 없어 보류했다.
1. **초광각 포맷이 액션 단계(5/3)를 지원하는지**: 포맷마다 다르고, 이 저장소에 초광각의 포맷별 안정화 지원 실측이 없다.
2. **화질 손실**: 초광각을 2배 디지털 확대해 1배 화각을 맞추면 해상도와 저조도 화질이 떨어진다. 보정 여유가 커지는 이득과 비교하려면 같은 장면을 A/B로 찍어 봐야 한다.
3. **렌즈 선택 로직과의 충돌**: 앱에는 이미 렌즈 고정·가상 장치 자동 전환·매크로 대체 규칙이 있다. 액션이 렌즈를 바꾸면 "사용자가 고른 렌즈 유지" 결정과 충돌할 수 있다.

필요한 다음 단계: 기기를 연결하고, 렌즈별·포맷별 `isVideoStabilizationModeSupported` 표를 한 번 덤프한다. 그 결과로 할지 말지를 정한다.

## 검증

- `build-for-testing` **TEST BUILD SUCCEEDED**(`/private/tmp/SG2801-devlogs/REVTOP1027/build-action.log`). 바꾼 파일에서 새 경고는 없다.
- `ShotGuideCameraKit` 호스트 테스트 822건 통과, 실패 0
- **실기기 미검증.** 확인할 것:
  1. 4:3·30fps로 액션을 켜면 `action_stabilizable_format_selected`와 `stabilization_resolved resolved≠off`가 나오는지, 그리고 실제 보정이 되는지
  2. 액션을 끄면 원래 해상도로 돌아가는지
  3. 설정 패널에서 Video 16:9를 고르면 16:9 래스터(예: 3840×2160)가 선택되는지, 재실행 후에도 유지되는지
  4. 아이폰 11 Pro에서는 모드 3 포맷이 선택되는지
