# 리뷰 — `origin/main..9faadd4` (16 커밋, 프리뷰 지연·계측·문서)

대상: `origin/main`(=`9de3d6f`의 부모) → `9faadd4`. 18파일 `+1138 / −38`.
규칙: `docs/engineering-rules.md` §11 — **확정 결함은 재현으로 확인하고, 추정·오탐·대기는
후보로만 적는다.** 아래 `확정`은 재현 또는 실행 결과가 있는 것, `후보`는 근거가 서지 않은 것이다.

---

## 1. 확정 결함 — 고침

### R1. `previewInheritsRecordingLookahead`의 nil 경로를 문서가 틀리게 설명했다

`VideoStabilizationPolicy.swift`의 doc 주석은 이렇게 주장했다.

> A route that falls back to `.standard` or `.off` has no lookahead to inherit and keeps its tap.

구현은 `recordingPreference ?? ladder(for: intent).first`이므로, **nil을 넘기면 포맷이 실제로
`.standard`로 강등됐는지 알 수 없고** 사다리의 최강 rung(`.cinematicExtended`)으로 답한다.
그런데 호출처 두 곳이 모두 nil을 넘긴다.

- `CameraFeatureModels.stabilizedSingleCameraPreviewEnabled` (값 타입이라 연결 지원을 물을 수 없다)
- `CameraCaptureController`의 `stabilizationPreviewTapSuppressed` 진단

즉 **강등 포맷에서도 탭이 멈춘다.** 손실은 한쪽이다 — 지연(약 1초)은 절대 지불하지 않고,
소프트웨어 안정화 프리뷰를 잃을 수 있다. 동작은 수용 가능하지만 문서가 "정확하다"고 읽히게
쓰여 있었다. **주석을 보수적 동작으로 다시 쓰고, nil과 `.standard`의 답이 다르다는 것을
테스트로 고정**했다(`testACallerWithoutTheResolvedRungIsConservativeOnPurpose`).

19검사 통과(`LUTPreviewLookaheadPolicyTests` 7 + `PreviewLookaheadInheritanceTests` 12).

---

## 2. 확정 — 이번 브랜치와 무관한 기존 실패

### R2. `Scripts/audit_design_tokens.sh`가 실패한다 (`.white.opacity` 94 > 기준선 93)

```
.white.opacity(...)            94         93   회귀 (+1)
실패: 새 리터럴이 추가되었습니다.
```

**이번 16커밋이 만든 것이 아니다.**

```
git grep -o "\.white\.opacity(" origin/main -- ShotGuide | wc -l   → 94
git grep -o "\.white\.opacity(" HEAD        -- ShotGuide | wc -l   → 94
```

`origin/main`에서 이미 94다. 기준선 파일은 `84fdea7`에서 마지막으로 갱신됐고 그 뒤에 늘어난
1건을 반영하지 못했다. `--update`는 설계상 **기준선을 올리는 것을 거부**한다
("현재 값이 기준선보다 많습니다. 먼저 리터럴을 줄이세요."). 그래서 기준선을 강제로 올리지
않았고, 이 실패는 **브랜치 이전부터 있던 상태로 남긴다.** 정리하려면 94번째 리터럴을
`BokkiColors` 토큰으로 바꾸는 별도 작업이 필요하다.

---

## 3. 후보 — 근거 부족, 고치지 않음

### R3. `CameraCaptureController.swift`(13,227줄)가 +35줄 늘었다

§5는 "1만 줄 이상 파일에는 새 기능을 직접 늘리지 않고 확장 파일이나 패키지로 뺀다"고 한다.
이번 변경에서 **정책 자체는 패키지로 갔다**(`VideoStabilizationPolicy`, 올바름). 앱에 남은 것은
10줄 어댑터(`lutPreviewFramesRequired(for:)`)와 진단 필드 3개다. 기능 추가가 아니라 호출부
적응이므로 위반으로 단정하지 않지만, 다음에 같은 자리를 만지면
`CameraCaptureController+PreviewPolicy.swift`로 빼는 것이 규칙에 맞다.

### R4. `bindingSettleDelay`가 `UserDefaults.standard`를 한 번만 읽는다

```swift
private static let bindingSettleDelay: DispatchTimeInterval = { … }()
```

지금은 실행 인자(`-camera.previewBindingSettleDelayMs`)만 이 키를 쓴다. 그러나 이 값이 어느
경로로든 **영속 저장**되면 이후 모든 실행의 정착 창이 조용히 바뀌고, 로그에는 그 사실이 남지
않는다(`preview_frame_delivery_policy`는 창 값을 기록하지 않는다). 오늘 결함은 아니다.
재현 없음 → 고치지 않음. 창 값을 진단에 남기는 것이 다음 사람에게 유용하다.

### R5. `ShotGuideApp.init()`이 `app_launch`를 쓰고 `markAppStart()`를 다시 찍는다

SwiftUI는 `App.init`이 프로세스당 한 번이라는 것을 계약으로 보장하지 않는다. 두 번 불리면
`app_launch` 행이 중복되고 앵커가 뒤로 밀린다. 측정한 모든 실행에서 `app_launch`는 **정확히
1건**이었으므로(3139행 중 1행) 실제로는 한 번이다. `markAppStart()`는 이 변경 이전부터 같은
자리에 있었으므로 새 결함도 아니다. 1회 가드(`hasEmittedLaunchRow`)를 두면 계약에 의존하지
않게 되지만, 오늘 재현되는 문제가 아니므로 후보로만 남긴다.

### R6. `environment()`가 모든 실행 인자를 기록한다

`CameraDiagnostics.swift`의 `launch_arguments`는 `arguments.dropFirst()`를 그대로 남긴다.
프로브 실행에서는 "어떤 fixture로 떴는가"를 남기는 것이 목적이고 그 목적은 달성된다. 다만
**리댁션 없이** 진단 JSONL과 readback 문자열에 들어가므로, 나중에 실행 인자로 경로나 사용자
값을 넘기게 되면 그대로 저장된다. 지금 넘기는 인자는 모두 고정 문자열이다. 후보.

---

## 4. 확인된 좋은 변경

- **중복 제거**: `CameraCaptureService.aspectCropRatio`가
  `VideoFramingGeometry.videoAspectCropRatio`로 위임한다(§11 "앱/패키지 사본 금지" 충족).
  `sharesHighRateMovieData`도 `CameraCaptureService`의 사본이 아니라 설정의 속성이 되어,
  캡처 그래프와 프리뷰 정책이 **같은 술어**를 읽는다.
- **`requestedFPS == 0` 센티널**: `requiresSharedHighRateMovieData`가 `requestedFPS == 0`을
  "공유한다"로 처리한다. 문서가 지적한 "0을 '60 아님'으로 읽던" 오진이 코드에 없다.
- **LUT 기본값 무영향**: `lutPreviewFramesRequired`는 `guard lutRequiresFrames else { return false }`로
  시작하므로, LUT이 identity인 출시 기본 설정에서는 이 변경이 아무것도 바꾸지 않는다.
  실기기 `settle8`/`settle9`의 `preview_frame_delivery_policy` 204행이 전부
  `lut_preview_deferred=false`인 것으로 확인했다.
- **진단 비용**: 새 이벤트 2개(`single_preview_binding_requested`,
  `single_preview_binding_round_trip`)는 바인딩당 1건(실행당 5건)이다. `app_launch` 계열은
  실행당 1건. 측정 실행의 총 이벤트 수는 3139 → 3178로, 같은 하네스의 실행 간 변동 폭 안이다.
- **락 스크립트**: `take_over_stale_lock`이 `unlink`/`rmdir` 불가 환경에서도 소유권을
  확보한다. 샌드박스에서 락이 영구히 남던 문제를 없앤다.

---

## 5. 검증 실행

| 항목 | 결과 |
|---|---|
| `swift test --disable-sandbox` (패키지 전체) | **166검사 0실패**, swift-testing 스위트 통과, exit 0 |
| `PreviewLookaheadInheritanceTests` + `LUTPreviewLookaheadPolicyTests` | **19검사 0실패** (R1 수정 후) |
| `Scripts/audit_camera_package_boundaries.sh` | 통과 (소스 경계만 — 매니페스트는 샌드박스로 생략) |
| `Scripts/audit_design_tokens.sh` | **실패 — R2, 브랜치 이전부터 존재** |
| Release `build-for-testing` | 성공 (18 Pro Max, `-disable-sandbox`) |

---

## 6. 리뷰하지 않은 범위

- `docs/`·`build/` 산출물의 문장 정확성은 이 리뷰에서 다시 대조하지 않았다. 수치는
  `2026-10-26-device-suite-18pm.md`가 근거를 갖고 있고, 그 문서의 수치는 이 세션에서
  직접 추출한 값이다.
- UI 테스트 17건(확장 패널 + 셔터 탭)은 소스 스캔만 했고 실행하지 않았다.
- `test.md`의 변경(13줄)은 실행 기록이며 코드가 아니다.
