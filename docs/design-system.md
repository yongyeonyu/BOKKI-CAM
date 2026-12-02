# BOKKI CAM 디자인 시스템 1.0.0

| 항목 | 값 |
|---|---|
| 규격 버전 | 1.0.0 (`BokkiDesignSystem.version`) |
| 코드 | `ShotGuideCameraKit/Sources/CameraUI/DesignSystem/` |
| 검사 | `ShotGuideCameraKit/Tests/CameraUITests/BokkiDesignSystemTests.swift` |
| 적용 범위 | 촬영 화면 크롬, 설정 패널, 프리뷰 오버레이, 라이드 HUD, 라이브러리 브라우저 |
| 적용 제외 | LUT 적용 결과 이미지, 사용자 오버레이 사진, 영상 합성 결과물(색 관리 대상) |
| 현재 상태 | 토큰·컴포넌트 있음, 기존 화면은 대부분 미치환(병존). 리터럴 기준선은 `Scripts/design-token-baseline.txt`(값은 내려가기만 함, `Scripts/audit_design_tokens.sh`) |

---

## 1. 원칙

1. **프리뷰가 주인공이다.** 크롬은 물러난다. 화면의 60% 이상은 프리뷰가 차지하고, 컨트롤은 가장자리와 하단에만 둔다.
2. **장면은 예측할 수 없다.** 프리뷰 위 정보는 색이 아니라 스크림·유리 면 위에서 읽힌다. 밝은 하늘과 야간이 같은 대비를 가져야 한다.
3. **한 손, 장갑, 이동 중.** 최소 터치 44pt, 주 동작 56pt, 인접 간격 8pt 이상. 호버·정밀 포인터를 전제하지 않는다.
4. **상태는 명시적이다.** 켜짐·꺼짐만이 아니라 "지금은 안 됨(disabled)"과 "지원 안 됨(unsupported)"을 구분한다. 미지원은 반드시 사유를 보여준다.
5. **모션은 피드백이다.** 0.09~0.32초. 장식용 전환 금지. 모션 줄이기에서 0이 된다.
6. **값은 한 곳에 있다.** 화면 코드에 색·글꼴·간격 리터럴을 쓰지 않는다.

## 2. 색

### 2.1 의미 토큰

앱 크롬은 **다크 고정**이다. 촬영 화면은 항상 프리뷰 위에 얹히고, 라이트 크롬은 밝은 장면에서 대비를 잃는다. 라이트 값은 설정 문서·지원 사이트·마케팅용이다.

표면:

| 토큰 | 다크 | 라이트 | 용도 |
|---|---|---|---|
| `surface.viewfinder` | `#05070A` | `#F7F9FC` | 프리뷰 뒤 배경, 대비 계산의 기준 |
| `surface.panel` | `#12161D` | `#FFFFFF` | 설정 패널 본문 |
| `surface.panelRaised` | `#1A2029` | `#EDF1F7` | 패널 위 카드·선택 행 |
| `surface.glass` | white 8% | ink 6% | 프리뷰 위 칩·툴바 |
| `surface.glassPressed` | white 16% | ink 12% | 눌림·선택된 유리 면 |
| `surface.backdrop` | black 42% | white 42% | 프리뷰 위 컨트롤 캡슐·원형 버튼 받침(상단 바·렌즈 줄) |
| `surface.backdropStrong` | black 72% | white 72% | 프리뷰 위 편집 도구 바·라벨의 진한 받침(`BokkiScrim` 기본 세기와 같음) |

텍스트 (다크 대비는 `surface.viewfinder` 기준 실측):

| 토큰 | 다크 | 다크 대비 | 라이트 | 라이트 대비 | 용도 |
|---|---|---|---|---|---|
| `text.primary` | `#FFFFFF` | **20.17:1** | `#05070A` | 19.12:1 | 본문·수치 |
| `text.secondary` | white 72% (`#B9BABA`) | **10.34:1** | `#46536A` | 7.36:1 | 보조 설명 |
| `text.tertiary` | white 56% (`#919293`) | **6.46:1** | `#5B6880` | 5.33:1 | 단위·3차 라벨 |
| `text.disabled` | white 38% (`#646567`) | 3.47:1 | slate 60% | — | 비활성(큰 글자·비필수) |
| `text.onSignal` | `#05070A` | — | `#05070A` | — | 신호색 면 위 라벨 |

선:

| 토큰 | 다크 | 라이트 | 용도 |
|---|---|---|---|
| `stroke.base` | white 16% | ink 12% | 구분선·테두리(장식 전용) |
| `stroke.emphasis` | white 28% | ink 24% | 선택·포커스 |

신호 (다크 대비 실측):

| 토큰 | 값 | 다크 대비 | 라이트 대비 | 용도 |
|---|---|---|---|---|
| `signal.record` | `#FF453A` | **5.92:1** | 3.23:1 | 녹화 중 |
| `signal.attention` | `#FF9F0A` | **9.81:1** | 1.95:1 | 주의·한계 안내 |
| `signal.success` | `#32D74B` | **10.52:1** | 1.82:1 | 저장 완료·정상 |
| `signal.accent` | `#3D9CFF` | **7.10:1** | 2.69:1 | 유일한 행동 색: 주 동작 버튼·선택 링·지도 경로 |
| `signal.guide` | `#FFD900` | **14.58:1** | — | 가이드 오버레이 선 |

### 2.2 색 규칙 3개 (실측 근거)

1. **신호색은 면과 표시자에만 쓴다.** 라이트 표면 위 텍스트로 쓰면 AA(4.5:1)를 못 넘는다 — accent 2.69:1, attention 1.95:1, success 1.82:1. 라이트 배경의 강조 텍스트는 `text.primary`/`text.secondary`를 쓴다.
2. **신호색 면 위 라벨은 흰색이 아니라 `text.onSignal`(잉크)이다.** 흰색은 blue 2.84:1, attention 2.06:1, success 1.92:1로 읽히지 않는다. 잉크는 같은 면에서 7.10:1 / 9.81:1 / 10.52:1이다.
3. **프리뷰 위 텍스트는 스크림 또는 유리 면 위에서만.** 유리 면(white 8%) 위에서도 보조 텍스트는 9.41:1을 유지한다. 맨 프리뷰 위 흰 텍스트는 밝은 장면에서 0에 가까워진다.

`signal.accent`는 DESIGNDJI1130에서 시안 `#00E0F2`를 블루 `#3D9CFF`로 바꿨다. 레퍼런스는 루트 `DESIGN.md`(getdesign.md의 DJI 분석, 참고용)다. 그 문서의 DJI 블루 `#0070D5`는 다크 표면에서 4.11:1이라 같은 계열을 밝혀 7.10:1(AAA)을 확보했다. 라이드 HUD 지도 경로(실시간 지도·영상 합성 스냅샷)도 이 토큰을 쓴다. `signal.guide`는 기존 `GuideColor.yellow`(1, 0.85, 0)와 같은 값이다. 테스트가 두 값을 고정한다.

DJI 레퍼런스에서 가져온 원칙(다크 고정·SF·HIG가 우선): 행동 색은 하나, 보조 동작은 외곽선 캡슐, 제목은 semibold 이하(큰 수치 `countdown`만 예외), 주황(`attention`)은 작은 라벨·배지에만. 흰 바탕·Open Sans·DJI 문구와 로고는 가져오지 않는다.

## 3. 타이포그래피

| 스타일 | 크기 | 무게 | 디자인 | 행 높이 | 자간 | 용도 |
|---|---|---|---|---|---|---|
| `countdown` | 76 | bold | rounded | 84 | −0.5 | 카운트다운·대형 타이머 |
| `hero` | 44 | semibold | rounded | 52 | −0.5 | 화면당 하나의 큰 값(속도) |
| `display` | 28 | semibold | default | 34 | −0.5 | 패널 제목 |
| `title` | 22 | semibold | default | 28 | 0 | 섹션 제목 |
| `headline` | 17 | semibold | default | 22 | 0 | 행 제목·버튼 |
| `body` | 15 | regular | default | 20 | 0 | 본문·설명 |
| `label` | 13 | semibold | default | 18 | +0.4 | 컨트롤 라벨·탭 |
| `caption` | 12 | medium | default | 16 | +0.4 | 보조 설명 |
| `micro` | 10 | semibold | default | 13 | +0.6 | 최소 라벨·배지 |
| `readout` | 12 | semibold | monospaced | 16 | 0 | ISO·셔터·FPS |
| `readoutLarge` | 20 | semibold | monospaced | 24 | 0 | 경과 시간·타임코드 |

규칙:

- **10pt 미만 금지.** 기존 7·7.5·8·9pt 라벨은 `micro`로 올린다. A13 실기기에서 판독되지 않는다.
- **수치는 `readout`/`readoutLarge`만.** `monospacedDigit`으로 자리수가 흔들리지 않아야 한다. 녹화 경과가 9:59 → 10:00에서 폭이 변하면 시선이 튄다.
- 대문자 라벨은 자간 +0.4 이상을 함께 적용한다.

기존 값 → 토큰 매핑(실측 22종):

| 기존 크기 | 토큰 |
|---|---|
| 7, 7.5, 8, 9 | `micro` (10) |
| 11, 12 | `caption` (12) |
| 13, 14 | `label` (13) |
| 15 | `body` (15) |
| 16, 17 | `headline` (17) |
| 20 | `readoutLarge` (20) |
| 22 | `title` (22) |
| 28 | `display` (28) |
| 31, 42, 44 | `hero` (44) |
| 76 | `countdown` (76) |

## 4. 간격·형태·터치

| 세트 | 값 |
|---|---|
| `BokkiSpacing` | 2 · 4 · 6 · 8 · 12 · 16 · 20 · 24 · 32 · 40 |
| `BokkiRadius` | 4 · 8 · 12 · 16 · 20 · 28 · capsule |
| `BokkiStroke` | hairline 0.5 · thin 1 · medium 1.5 · focus 2 |
| `BokkiHitTarget` | minimum 44 · comfortable 48 · primary 56 · spacing 8 |
| `BokkiShadow` | none · raised(10/3) · floating(18/6) |

- 간격은 4pt 그리드. 예외는 2pt(헤어라인 보정)와 6pt(칩 내부)뿐이며 테스트가 이를 고정한다.
- 그림 썸네일·아이콘 칸은 직각, 옵션 행은 `BokkiRadius` 8pt, 영상 배지는 4pt(DESIGNDJI1130).
- 그림자는 패널에만. 프리뷰 위에서는 그림자 대신 스크림을 쓴다(밝은 장면에서 그림자는 보이지 않는다).

## 5. 모션

| 토큰 | 값 | 용도 |
|---|---|---|
| `instant` | 0.09s | 눌림 피드백 |
| `quick` | 0.14s | 칩·토글 |
| `standard` | 0.20s | 상태 전환 |
| `slow` | 0.32s | 패널 등장 |
| `spring` | response 0.28 / damping 0.86 | 시트·메뉴 |

모션 줄이기(`accessibilityReduceMotion`)에서 `effectiveDuration`은 0, `animation`은 `nil`을 돌려준다. 테스트가 이를 검사한다.

## 6. 컴포넌트

| 컴포넌트 | 규격 |
|---|---|
| `BokkiScrim` | 상/하단 그라디언트. 시작 불투명도 기본 0.72, 0.55 지점 0.55배, 끝 0. 터치 통과 |
| `BokkiPanelSurface` | `panel` 면 + hairline + 반경 + 그림자. `View.bokkiPanel()` |
| `BokkiCapsuleButtonStyle` | 최소 높이 44pt. primary(블루 면+잉크, 테두리 없음) / quiet(유리 면+흰색+1pt `stroke.emphasis` 외곽선) / destructive(레코드 면+잉크) |

## 7. 컨트롤 상태

| 상태 | 불투명도 | 입력 | 진행 표시 | 사유 표시 | 쓰임 |
|---|---|---|---|---|---|
| `enabled` | 1.0 | 받음 | — | — | 기본 |
| `selected` | 1.0 | 받음 | — | — | 현재 선택값 |
| `busy` | 0.6 | 안 받음 | 필요 | — | 모드 전환·저장 중 |
| `disabled` | 0.38 | 안 받음 | — | 선택 | 녹화 중 변경 불가 등 일시적 |
| `unsupported` | 0.30 | 안 받음 | — | **필수** | 하드웨어·포맷·경로 미지원 |

`unsupported`가 `disabled`와 분리된 이유는 이 앱의 실제 조건 때문이다. 멀티카메라 조합, 외부 오디오 라우트, 포맷 제약은 "잠깐 안 됨"이 아니라 "이 기기·이 설정에서는 안 됨"이며, 프로젝트 규칙 `MCOPT82901`은 그 사유를 기록·표시하도록 요구한다. 회색으로만 처리하면 사용자는 고장으로 읽는다.

## 8. 접근성

- 본문 텍스트 AA 4.5:1 이상, 기본 텍스트 AAA 7:1 이상(실측 20.17:1).
- 비텍스트 표시자(점·테두리) 3:1 이상.
- 색만으로 상태를 구분하지 않는다. 녹화는 빨간 점 + 경과 시간, 미지원은 회색 + 사유 문구.
- Dynamic Type: `BokkiTextStyle`은 고정 크기다. 본문·설정 패널은 `body`/`headline`에 `.dynamicTypeSize(...DynamicTypeSize.accessibility2)` 범위를 허용하고, 수치·HUD는 고정을 유지한다(레이아웃이 픽셀 단위로 맞물려 있음).
- VoiceOver: `BokkiControlState.accessibilityValue`가 "selected / in progress / unavailable"를 읽는다. **영어인 이유**: 앱 UI가 영어 고정인데 이 값만 한국어여서, VoiceOver가 "Timer, off, 사용 불가"처럼 영어 라벨 뒤에 한국어를 이어 읽고 있었다(UXOPT1024S에서 정정). 접근성 문자열도 화면 언어를 따라야 한다.
- 미지원 사유는 `BokkiControlStatus.reason`으로 화면과 VoiceOver 양쪽에 전달한다. 빈 사유는 `disabled`로 강등되므로 사유 없는 미지원이 만들어지지 않는다(단위 테스트가 고정).

## 9. 마이그레이션

현재 리터럴 수의 기준선은 `Scripts/design-token-baseline.txt`(`white_opacity`·`black_opacity`·`system_font_size`·`corner_radius`·`color_rgb_literal`)이고 `Scripts/audit_design_tokens.sh`가 늘어나지 않았는지 검사한다(G2 게이트). 줄이면 `--update`로 기준선을 내린다.

치환 예:

```swift
// before
Text(title)
    .font(.system(size: 12, weight: .semibold))
    .foregroundStyle(.white.opacity(0.7))
    .padding(.horizontal, 12)
    .background(.white.opacity(0.08), in: Capsule())

// after
Text(title)
    .bokkiTextStyle(.caption)
    .foregroundStyle(BokkiColors.textSecondary.color)
    .padding(.horizontal, BokkiSpacing.lg)
    .background(BokkiColors.glass.color, in: Capsule())
```

3단계 적용:

1. **병존** — 토큰·컴포넌트가 있고 기존 화면은 그대로.
2. **크롬 1개 영역**(적용 중인 화면은 `rg -l 'bokkiTextStyle|BokkiColors' ShotGuide`) — 상단 액션 행 또는 모드 선택 행 하나만 치환하고 iPhone 11 Pro·18 Pro Max에서 실기기 확인. 여기서 레이아웃 회귀가 나오면 토큰이 아니라 적용 범위를 줄인다.
3. **확대** — 설정 패널 → HUD → 라이브러리. 화면당 1커밋, 각 커밋에 `.white.opacity` 신규 사용 0을 확인.

금지:

- 토큰을 이유로 새 컨트롤·메뉴를 추가하지 않는다(`UIMIN1017A`).
- 한 화면에서 같은 기능을 두 곳에서 조작하게 만들지 않는다.
- 기존 화면을 "정리" 목적으로 통째로 재작성하지 않는다. 치환은 국소적으로.

## 10. 검증

```bash
# 컴파일 (Swift 6 모드)
cd "ShotGuideCameraKit"
xcodebuild -scheme CameraUI -destination 'generic/platform=iOS' \
  -derivedDataPath /Volumes/BOKKICamWork/tmp/<요청ID>/ds-dd CODE_SIGNING_ALLOWED=NO \
  OTHER_SWIFT_FLAGS='$(inherited) -disable-sandbox' build

# 토큰 회귀 검사
# 이 패키지는 macOS에서 전체 빌드가 불가능하다(CameraHardwareKit 등 iOS 전용 API, 출시 전 점검 #14).
# 그래서 호스트에서 돌릴 수 있는 파일만 심볼릭 링크한 임시 하네스를 만들어 실행한다.
# 스크립트가 하네스 생성→실행→정리를 모두 처리한다.
Scripts/run_host_tests.sh
```

검사 항목(`BokkiDesignSystemTests`): 다크/라이트 텍스트 대비, 신호색 라이트 텍스트 금지, 신호 면 잉크 라벨, 유리 면 대비, 토큰 이름 유일성, 강조 블루 값·대비, 제목 무게 semibold 이하, 가이드색 연속성, 타입 스케일 순서, 10pt 하한, 행 높이, 수치 고정, 간격 그리드, 반경 순서, 터치 하한, 선 두께, 상태 상호작용·불투명도·사유, 모션 시간·모션 줄이기, 대비 계산기 기준값.
