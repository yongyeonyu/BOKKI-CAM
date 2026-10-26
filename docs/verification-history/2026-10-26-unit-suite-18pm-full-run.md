# UNIT1026 — `ShotGuideTests` 전체 실행과 실패 8건의 출처 (2026-10-26)

이 문서는 **전체 단위 스위트를 기기에서 한 번 돌린 결과**와, 그중 실패 8건이 이번 변경
때문인지 아닌지를 `9de3d6f`(마지막 기준선)와의 A/B로 가른 기록이다.

`docs/verification-history/2026-10-26-device-suite-18pm.md`가 이미 "한 번에 돌리면 결과를
믿을 수 없다"를 보였고, 이 문서는 그 결론을 뒤집지 않는다. 오히려 같은 방향으로 한 번 더
확인한다: **8건 중 7건은 HEAD와 기준선 양쪽에서 실패하고, 1건은 이번 세션의 것이었다.**

---

## 1. 실행

```
DEV=00008160-000E195A1140000A        # iPhone 18 Pro Max, iOS 27.2
xcodebuild test -project "BOKKI CAM.xcodeproj" -scheme "BOKKI CAM" \
  -destination platform=iOS,id=$DEV \
  -resultBundlePath build/validation/UNIT1026/full.xcresult \
  -skipPackagePluginValidation -skipMacroValidation \
  -parallel-testing-enabled NO COMPILER_INDEX_STORE_ENABLE=NO \
  OTHER_SWIFT_FLAGS='$(inherited) -Xfrontend -disable-sandbox' \
  -only-testing:ShotGuideTests
```

UI 자동화를 쓰지 않으므로 **Wi-Fi 연결만으로 실행된다**(USB 불필요). 로그:
`build/validation/UNIT1026/run.log`.

| | 값 |
|---|---|
| 서로 다른 검사 | **469** |
| 통과 | 437 |
| 실패 | **8** (0 unexpected) |
| skip | 23 |
| 결과를 보고하지 않은 검사 | 1 (시작했으나 판정 없음) |

## 2. 실패 8건

| 검사 | 대표 오류 |
|---|---|
| `testPRVCRS1003PreparingTransitionCancelsPendingRequestThenBindsReadyGeneration` | `Timed out waiting for a native preview binding/readback` |
| `testPRVCRS1003RunningCameraPreviewSurvivesRepeatedSessionRetirement` | 같은 문구 |
| `testACTPER1005VideoAndCreatorApplyHardwareStabilizationBeforeRecording` | `("0") is not equal to ("4")` |
| `testASPECT1020FourByThreeFromSixteenByNineFormatIsCropped` | `captureFailed("The Recording audio and video durations do not match.")` |
| `testHFR1020FourKHighFrameRateRecordsOnTheLensThatOffersIt` | 같은 문구 |
| `testHFR1020LongFourKHighFrameRateTakeKeepsUpWithTheWriter` | 같은 문구 |
| `testHFR1020LongFourKTakeWithLivePreviewKeepsUpWithTheWriter` | 같은 문구 |
| `testMICRES1020MicrophoneModeKeepsVideoResolution` | `("1") is not equal to ("2")` — **이번 세션 것이었다** |

## 3. 기준선 대조 (`9de3d6f`)

`git worktree add /tmp/bokki-base 9de3d6f` → `build-for-testing`
(`/private/tmp/BASE1027-derived`) → 같은 7건을 `test-without-building`으로 실행.

| 검사 | 기준선 `9de3d6f` | HEAD | 판정 |
|---|---|---|---|
| `PRVCRS1003PreparingTransition…` | 실패 | 실패 | 동일 |
| `ACTPER1005VideoAndCreator…` | 실패 | 실패 | 동일 |
| `ASPECT1020FourByThree…` | 실패 | 실패 | 동일 |
| `HFR1020LongFourKHighFrameRateTake…` | 실패 | 실패 | 동일 |
| `HFR1020LongFourKTakeWithLivePreview…` | 실패 | 실패 | 동일 |
| `PRVCRS1003RunningCameraPreviewSurvives…` | 3/3 통과 → 5회 중 1통과 4실패 | 3회 중 2통과, 5회 중 2통과 | **양쪽 다 불안정** |
| `HFR1020FourKHighFrameRateRecords…` | 4회 중 1통과 3실패 | 1회 실패 후 러너 크래시 | **양쪽 다 불안정** |

기준선 1차(7건 한 번에)는 5실패 2통과였고, 그 2건만 5회 반복하니 위처럼 뒤집혔다.
즉 **통과/실패가 검사 자체가 아니라 그 실행의 기기 상태로 정해진다.** 오류 문구도 실행마다
다르다(`camera never became available`, `notConfigured`, `cameraUnavailable`,
`durations do not match`) — 모두 세션이 서지 못했을 때 나오는 서로 다른 얼굴이다.

`PRVCRS1003RunningCameraPreviewSurvives…`는 HEAD 쪽이 기준선보다 **조금 더** 통과했다
(2/5 대 1/5). 이 검사는 `CameraCaptureService`를 쓰지 않고 `SingleCameraSessionRuntime`에
`AVCaptureDeviceInput`을 직접 붙여 4사이클을 도는 하위 계층 검사다.

## 4. 이번 세션이 만든 1건 — MICRES1020

### 증상

전체 실행에서 `auto`는 2채널, `all`은 1채널이 나왔다. 반대가 아니라 **뒤집혀** 나왔고,
격리 재실행에서는 첫 테이크만 1채널이었다. 같은 코드가 같은 설정으로 다른 결과를 냈다.

```
pre_record mic=auto session_input_channels=1 source=뒷면 pattern=Subcardioid connection_channels=[1, 1, 1]
1920x1080 mic=auto video=1920x1080 audio_tracks=1 channels=1
pre_record mic=all  session_input_channels=2 source=뒷면 pattern=Stereo      connection_channels=[2, 2, 2]
```

### 원인

향상된 마이크(전면+후면)는 `multichannelAudioMode = .stereo`로 적용되는데, 데이터 소스의
폴라 패턴은 **두 단계로** 정해지고 있었다.

```swift
selectBuiltInDataSource(facing:)                     // 카디오이드/서브카디오이드
if selectedDataSource?.supportedPolarPatterns?.contains(.stereo) == true,
   selectedDataSource?.selectedPolarPattern != .stereo {
    try? selectedDataSource?.setPreferredPolarPattern(.stereo)   // ← 여기
}
```

`selectedDataSource`는 **라우트가 정착하기 전까지 nil**이다(MICROUTE1026C에서 라벨을
래치로 바꾼 이유와 같은 사실). 새 세션의 첫 테이크에서는 이 nil 때문에 두 번째 단계가
조용히 아무 일도 하지 않았고, 캡처 커넥션은 모노로 만들어졌다. 진단은 그 순간
`enhanced_applied=true`라고 적고 있었다. **조용히 다른 소리를 냈다.**

### 수정 (`3d0c702`)

패턴을 **같은 호출의 인자**로 넘긴다. 결정 규칙은 순수 함수로 옮겼다.

```swift
// VideoModes/MicrophoneRoutePolicy.swift
public static func polarPattern(prefersStereo: Bool,
                                supported: [MicrophonePolarPattern]) -> MicrophonePolarPattern?
```

- 향상된 쌍이면 `.stereo`.
- 단일 마이크면 `.cardioid`, 없으면 `.subcardioid`, 그것도 없으면 `nil`(건드리지 않음).
- `.stereo`를 지원하지 않는 하드웨어(iPhone 11 Pro)에서는 카디오이드가 답이고, 그때는
  `enhanced_applied=true` / `polar_pattern=cardioid`가 함께 남아 불일치가 **보인다**.

진단에 `polar_pattern` 필드를 추가했다. 모노 파일 뒤에 스테레오 요청이 있으면 이제
로그에서 바로 보인다.

### 검증

정책 단위 테스트 5개 추가 → `MicrophoneRoutePolicyTests` **23개 전부 통과**(패키지 전체 0 실패).

기기(iPhone 18 Pro Max), `testMICRES1020` 2회 시도 **모두 통과**, 4테이크 전부 2채널:

```
1920x1080 mic=auto  channels=2      pre_record connection_channels=[2, 2, 2]
1920x1080 mic=all   channels=2
3840x2160 mic=auto  channels=2
3840x2160 mic=all   channels=2
```

첫 테이크의 `pre_record pattern`은 여전히 `Subcardioid`로 찍힌다. 이 값은
`selectedPolarPattern`의 반영 지연이고, 파일을 정하는 것은 **캡처 커넥션**이다
(`connection_channels=[2, 2, 2]`, `channels=2`). 읽기 지연과 실제 결과를 섞지 않는다.

## 5. 이 문서가 증명하지 않는 것

- **8건 중 7건이 "고쳐졌다"는 뜻이 아니다.** 양쪽에서 실패한다는 뜻이고, 원인은 여전히
  미확정이다. `docs/verification-history/2026-10-26-device-suite-18pm.md`는 iOS 27.2의
  세션 시작 거부를 유력 후보로 적어 두었고, 이 실행은 그 판단을 바꾸지 않는다.
- **전체 스위트를 한 번 돌린 값은 재현되지 않는다.** 같은 명령을 다시 돌리면 실패 목록이
  달라진다. 통과를 주장하려면 검사를 격리해서 반복해야 한다.
- `HFR1020FourKHighFrameRateRecords…`는 HEAD에서 러너를 죽였다
  (`Restarting after unexpected exit, crash, or test timeout`). 그 실행의 판정은 1회분이다.
- **UI 자동화(`ShotGuideUITests`)는 이 실행에 포함되지 않았다.** USB가 필요하다.
