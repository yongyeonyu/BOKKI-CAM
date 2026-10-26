# UIMIN1017A — 사진 종횡비 선택 복구 + 표준 비율만 남기기 (2026-10-26)

사용자 지시: **"사진모드에서 3:4 16:9 1:1 등 센서에서 지원하는 모든 해상도를 남기되 33:67 같은
두자리 비율은 삭제하라는 것"** — 즉 (1) 사진 모드에서 비율을 고를 수 있게 되살리고, (2) 해상도
목록에서 **표준 비율이 아닌 래스터만** 지운다.

---

## 1. 왜 비율을 고를 수 없었나

두 곳이 서로를 막고 있었다.

- `CameraCaptureController+SettingsPersistence.loadSettings`가 매 실행
  `settings.aspectRatio = .fourByThree`를 **강제**했고,
- 같은 파일의 `saveSettings`가 `defaults.removeObject(forKey: "camera.aspectRatio")`로
  **저장을 지웠다**.

그래서 앱 안에서 비율을 바꿀 수 있는 유일한 UI였던 `CameraFormatSettingsPanel`은 (어디서도
생성되지 않는 dead code였을 뿐 아니라) 값을 저장해도 다음 실행에 4:3으로 돌아갔다.

## 2. 비율의 주인을 둘로 나눴다

`aspectRatio` 하나를 같이 쓰면 안 된다. 그 필드는 **video 포맷 선택**에 속해 있고,
`settingsByEnforcingHorizonLockHDRCompatibility`가 Horizon Lock이 켜질 때 4:3/1:1로
**덮어쓴다**. 사진 비율을 거기에 두면 video를 한 번 찍는 순간 사용자의 사진 선택이 지워진다.

| 필드 | 주인 | 저장 키 |
|---|---|---|
| `aspectRatio` | video (네이티브 래스터에서 유도, Horizon Lock이 재작성) | 없음(유도값) |
| `photoAspectRatio` (**신규**) | 사진·인물 모드의 저장 비율 | `camera.photo.aspectRatio` |

`ShotGuideCaptureSettings`는 `Codable`이고 **합성 디코더는 프로퍼티 기본값을 무시**한다.
비옵셔널 필드를 추가하면 그 필드가 없는 JSON은 디코드에 실패한다. 모드 프로필 경로는
`CameraModeSettingsStore`가 저장 전에 기본값을 **병합**해 주므로(`mergingDefaults`) 그 경로만
보면 비옵셔널도 통과하지만, 그 보호는 이 스토어를 거치는 JSON에만 적용된다. 직접 디코드하는
곳이 하나라도 생기면 조용히 프로필 전체가 날아가므로, 저장 필드는 옵셔널로 두고 계산 접근자로
기본값을 준다.

```swift
var photoAspectRatioStored: CameraAspectRatio? = nil
var photoAspectRatio: CameraAspectRatio {
    get { photoAspectRatioStored ?? .fourByThree }
    set { photoAspectRatioStored = newValue }
}
```

`nil`은 인코딩 시 키 자체가 빠지므로, 예전 프로필은 필드가 없는 상태로 남고 새 프로필만 값을
싣는다.

전역 값이므로 **모드 프로필 복원이 덮어쓰지 않게** 두 경로(실행 시 `lastProfile`, 모드 전환
`restoreModeProfileExtras`)에서 `photoAspectRatio`를 보존한다.

## 3. UI는 살아 있는 메뉴에 붙였다

dead code인 `CameraFormatSettingsPanel`을 되살리는 대신, 실제로 쓰이는
`SensorPreviewMenuView`(센서 설정 팝오버)에 `Aspect Ratio` 행을 추가했다.

- 노출 조건: `!multiPhoto && (mode == .photo || mode == .portrait)`
  — 멀티포토는 센서별로 합성하고 파노·공간은 자체 프레임을 스티칭하므로 제외.
- Horizon Lock이 켜져 있으면 선택지를 4:3 · 1:1로 좁힌다(수평 크롭이 그 두 비율만 남긴다).
- 값이 바뀌면 `applySettings`로 반영되고, 미리보기 크롭 박스(`photoCaptureCropSize`,
  `photoCaptureBox`, `showsPhotoCaptureCropBox`)와 저장 크롭(`transformedPhotoResult`,
  `centerCroppedPhotoData`)이 모두 `photoAspectRatio`를 읽는다.

기기/UI 테스트에서 쓸 식별자:

| 대상 | 식별자 |
|---|---|
| 행 | `shotguide.sensorMenu.<sensorID>.aspect` |
| 선택지 | `shotguide.sensorMenu.<sensorID>.aspect.16:9` (값은 rawValue: `4:3` `16:9` `1:1` `9:16`) |
| 뒤로 | `shotguide.sensorMenu.<sensorID>.back` |

### 3-1. ProRAW에서 비율은 어떻게 되나 (동작 변화 한 가지)

예전에는 RAW를 고르면 `aspectRatio = .fourByThree`로 **사진 비율 자체가 지워졌다**(그 필드가
사진 비율이었으므로). 이제 사진 비율은 별도 필드이고, RAW는 모든 사진 크롭 경로에서 이미
제외되어 있다(`transformedPhotoResult`·`photoCaptureCropSize`·`showsPhotoCaptureCropBox`가
모두 `photoCodec != .raw`로 빠진다). 즉 **RAW는 비율을 무시한다.**

그래서 16:9를 고른 뒤 RAW로 찍으면 DNG는 4:3 원본 그대로 저장되고, 16:9 선택은 지워지지 않고
남아 있다가 HEIF로 돌아오면 다시 적용된다. 사용자가 보기에는 "RAW에서는 비율이 안 먹는다"로
보이는데, 이는 크롭이 불가능한 포맷의 성질이지 이번 수정의 부작용이 아니다.
`selectSensorRAW`의 `aspectRatio = .fourByThree` 줄은 video 쪽 동작을 바꾸지 않기 위해 그대로
두고, 이제 사진 비율을 강제하지 않는다는 주석만 달았다.

## 4. 표준 비율이 아닌 래스터만 지운다

기기는 "비율"이 아니라 **래스터**를 광고한다. 그중에는 앱이 저장할 수 없는 모양(33:67 같은
두자리 비율, 혹은 앱이 4:3으로 되돌려 크롭할 3:2)도 섞여 있다. 목록에 남겨 두면 고를 수는
있지만 결과가 말과 달라진다.

`StandardPhotoAspectPolicy`가 판정하고 `supportedPhotoResolutions`가 그 필터를 통과시킨다.

| 비율 | 판정 |
|---|---|
| 4:3 · 3:4 · 16:9 · 9:16 · 1:1 | 유지 |
| 33:67 · 3:2 · 그 밖의 모양 | 삭제 |

- 허용 오차 0.02 — 5,712×3,213(16:9)처럼 반올림된 래스터도 통과한다.
- **필터가 목록을 비우면 입력을 그대로 돌려준다.** 표준 비율 래스터를 하나도 광고하지 않는
  기기에서 해상도 선택지가 사라지는 일은 없다.
- 사용자가 예전에 고른 해상도가 필터로 목록 밖으로 나가면?
  `SingleCameraSettingsReconciliationPolicy`가 이미 "지원 목록에 없으면 지원되는 가장 큰
  래스터로" 처리하고(`photoResolutionFallback`), 컨트롤러가 그 값을 반영한다
  (`photo_resolution_controls_reconciled` 진단). 새 예외 처리를 만들지 않았다.

## 5. 검증한 것

- `StillModesTests` **64개 통과, 0 실패** — 그중 신규 `StandardPhotoAspectPolicyTests` 5개:
  - 12/24/48MP와 그 세로 래스터는 표준이다.
  - 16:9 · 9:16 · 1:1 래스터는 표준이다.
  - 33:67 등 비표준은 거부된다.
  - 필터는 표준만 남기고 **순서를 보존**한다.
  - 전부 비표준이면 **입력을 그대로 반환**한다(빈 목록 금지).
- `ShotGuideTests/CameraModeSettingsStoreTests` 신규 3개 — **컴파일만 확인했고 실행은 못 했다**(§6):
  - 사진 16:9 · 인물 1:1을 저장하고 다시 열면 **모드별로** 그대로 돌아온다.
  - `photoAspectRatio`가 없던 시절의 JSON이 4:3으로 디코드되고, 그 안의 `aspectRatio: "16:9"`가
    사진 비율로 **새지 않는다**.
  - `aspectRatio`와 `photoAspectRatio`는 서로를 바꾸지 않는다.
- `xcodebuild ... -destination 'generic/platform=iOS'` → **BUILD SUCCEEDED**.
- `xcodebuild build-for-testing ...` → **TEST BUILD SUCCEEDED**.

## 6. 검증하지 못한 것

**기기 실행 없음.** 폰이 이 Mac의 네트워크/USB에 붙어 있지 않아(TFIX1026A 영수증 §6)
아래는 소스·단위 테스트·빌드로만 뒷받침된다.

### 6-1. 앱 타깃은 시뮬레이터로 빌드되지 않는다 (이번에 확인)

`ShotGuide/PiPScreenCaptureFallback.swift`가 `import ScreenCaptureKit`을 조건 없이 쓰는데,
이 프레임워크는 **iPhoneOS SDK에만 있고 iPhoneSimulator SDK에는 없다**(직접 확인:
`iPhoneSimulator27.1.sdk/System/Library/Frameworks`에 없음). 그래서 `-destination 'platform=iOS
Simulator'`로 앱을 빌드하면 `Unable to resolve module dependency: 'ScreenCaptureKit'`로 죽는다.

결과적으로 **앱 타깃에 붙은 `ShotGuideTests`는 시뮬레이터에서 실행할 수 없다.** 호스트에서
돌릴 수 있는 테스트는 `ShotGuideCameraKit` SPM 패키지 쪽뿐이다. 이번에 추가한 스토어 테스트
3개는 `build-for-testing`(generic/platform=iOS)으로 **컴파일만** 확인했고, 실행은 기기가 붙을
때로 미룬다.

### 6-2. 기기에서 확인할 것

1. 사진 모드 센서 메뉴에 `Aspect Ratio` 행이 뜨고, 16:9를 고르면 미리보기 크롭 박스와 저장
   결과가 모두 16:9인가. (인물 모드도 동일)
2. video 모드·멀티포토에서는 그 행이 **뜨지 않는가.**
3. 16:9를 고르고 앱을 완전히 종료·재실행해도 16:9인가(이번 수정의 핵심 — 예전엔 4:3으로
   돌아갔다). 여기서 `ShotGuideTests/CameraModeSettingsStoreTests`의 신규 3개도 함께 돌린다.
4. 해상도 목록에 33:67 같은 두자리 비율이 **없고**, 12/24/48MP는 그대로 있는가.
5. 16:9 + 24MP + LUT 조합에서 크롭과 LUT이 **동시에** 적용되는가
   (TFIX1026A의 `cropsPhotoAspect`가 이제 `photoAspectRatio`를 읽는다).
6. Horizon Lock을 켜면 비율 선택지가 4:3 · 1:1로 줄고, 끄면 16:9 · 9:16이 돌아오는가.

## 7. UI 테스트 문서 정정

`ShotGuideUITests.testVERIFY1025...`의 주석이 "비율을 바꾸는 UI가 없다"고 단정하고 있었다.
이제 사진 모드에는 있다. 그 테스트는 video만 보므로 "video의 비율은 여전히 고른 래스터의
네이티브 비율을 따른다"로 문구를 고쳤다. 테스트 동작은 변경 없음.
