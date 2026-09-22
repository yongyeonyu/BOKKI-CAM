# HZOPT916A1 이어가기 프로토콜 (Continuation Protocol)

> 작성: 2026-09-17. ShotGuide Horizon Lock 360° 보정 오류(T13) 수정 작업의 **인계·재개** 문서.
> 이 파일 하나로 다음 세션이 중단 지점부터 이어갈 수 있다.
> NEXT_CHAT_PROMPT.md(프로젝트 전체 인계)와 별개로, **이 작업 전용** 절차·함정·환경을 정리한다.
> §3/§6의 branch·작업트리·기기·DerivedData 값과 명령은 2026-09-17 인계 시점의 스냅샷이다. 재개할 때 현재 Git 상태, 빌드 lock, 연결된 기기와 앱 산출물 경로를 다시 읽는다.

---

## 0. 한 줄 요약

T13(360° 보정이 -90.29°에 고정되는 결함) 수정 완료 + 기기 검증 PASS + 단위 348통과.
남은 건 **T12(LUT 5종 실기기 육안)** 와 **E5(회전 시 프리뷰 정지, 제품 결정)** 뿐.

---

## 1. 완료 현황 (마무리됨 — 재점검 불필요)

| 항목 | 결과 | 근거 |
|---|---|---|
| 소스 수정 + 커밋/푸시 | ✅ `b72b57b` | 7파일, +868/−53, origin/main |
| T13 기기 재검증 | ✅ PASS | 평평 세션 0.00° 유지, 보정 범위 251.6°→17.74°, 프레임 점프 67°→3.06° |
| 확장 기기 세션(1799프레임) | ✅ PASS | 세션 `78CD589A`: 회전 시 roll 정상 추종(최대 92.4°/sec = 3.08°/frame @30fps), 고착 없음. 게이트 tooFlat 1785 / accepted 12 / rejoin 2 정상. 3.06°/frame 보고값과 일치 → 회귀 아님 |
| 단위 스윕(12클래스) | ✅ 348 passed / 0 failed | `/tmp/sg-units/*.log` |
| 오디오 테스트 | ✅ 단독 통과(0.162s) | 전체 실행 시 flaky, 변경 무관 |
| 리포트 | ✅ `build/validation/HZOPT916A1/device-test-report.md` | §3-J, §5 갱신 |

Git 상태: `git status --short` 빈(clean). `temp.md`·`build/` 는 gitignored 로컬 산출물.

---

## 2. 미완료 항목 (다음 세션이 이어할 일)

### T12 — LUT 5종 실기기 육안 확인
- **대상**: `teal_punch`, `golden_years_film`, `faded_memories`, `night_glow`, `emerald_film`
- **방법 A(수동)**: 기기에서 ShotGuide 실행 → LUT 피커 열기 → 각 LUT 선택 → 색 확인.
- **방법 B(자동)**: UI 테스트 `testLUTSET0908FiveLooksCanBeSelectedOnRealDevice` 실행. dualCapture 모드로 기기에서 5 LUT + identity 선택하며 `keepScreenshot` 으로 캡처.
  - 사전 빌드 필요: `xcodebuild build-for-testing ... -scheme ShotGuide -destination 'platform=iOS,id=<UDID>'` (이미 빌드됨, DerivedData `/tmp/sg-dd`)
  - 기기 화면 잠금 해제 필수(§4 함정).
- 시뮬레이터 회귀는 통과했으나 실기기 육안은 미완.

### E5 — 회전 시 프리뷰 정지(1.3~1.8s) — **제품 결정 대기**
- **원인 확정**: 회전 시 캡처 커넥션 `videoRotationAngle` 이 바뀌며 전달 버퍼 기하가 세로↔가로로 뒤집힘 → 픽셀 버퍼 풀 재구성 → 스트림 정지. **Horizon Lock 변경과 무관**(같은 구간 `horizon_lock_frame_path` 드롭 0).
- **선택지**: 360°에서 커넥션 회전 고정 시 정지 소멸. **단, 녹화 래스터가 기기 방향을 안 따라감(세로 고정)**.
- **판단 주체**: 사용자(제품 결정). 코드 변경은 하지 말고 결정만 받는다.

---

## 3. 재개 절차 (환경 참조)

| 항목 | 값 |
|---|---|
| 작업트리 | 단일 `main`, clean |
| 빌드 락 | `/tmp/.taption-build.lock`, helper `~/Documents/taption studio/ios/Scripts/build_lock.sh` |
| 기기 UDID | `00008120-00092C3E14F0201E` (iPhone 14 Pro, 14.2? — 버전은 재확인) |
| Simulator | `F1B8F784-4A9E-4866-8293-47F5CDF5DB7D` (RUN0903G01 iPhone) |
| DerivedData | `/tmp/sg-dd` |
| 단위 로그 | `/tmp/sg-units/<Class>.log` |
| 기기 진단 | `Library/Application Support/ShotGuide/Diagnostics/camera-latest.jsonl` |
| 리포트(로컬) | `build/validation/HZOPT916A1/device-test-report.md` (gitignored) |
| 작업기록(로컬) | `temp.md` (gitignored) |

### 3.1 단위 테스트 (클래스별 실행)
```sh
/tmp/sg-run-one.sh <ClassName>
# 예: /tmp/sg-run-one.sh HorizonLockTests
# 로그: /tmp/sg-units/<ClassName>.log
```
- 빌드 락을 스크립트가 자동 획득/해제. 타임아웃 900s 워치독.
- **주의**: 전체 클래스 일괄 실행은 xcodebuild 시뮬레이터 교착(≈7분 멈춤) 가능. **클래스별 분리 실행** 권장.

### 3.2 기기 빌드 + 설치 + 실행 (360° 모드)
```sh
/tmp/sg-device-build.sh                                  # generic/platform=iOS 빌드 → /tmp/sg-dd
DEV=00008120-00092C3E14F0201E
APP=/tmp/sg-dd/Build/Products/Debug-iphoneos/ShotGuide.app
xcrun devicectl device install app --device $DEV "$APP"
xcrun devicectl device process launch --device $DEV --terminate-existing \
  com.taption.shotguide -- -ShotGuideInitialMode video \
  -camera.video.horizonLockMode 360_lock
```

### 3.3 기기 진단 회수 + 분석
```sh
xcrun devicectl device copy from --device $DEV \
  --domain-type=appDataContainer --domain-identifier=com.taption.shotguide \
  --source="Library/Application Support/ShotGuide/Diagnostics/camera-latest.jsonl" \
  --destination=/tmp/sg-v8/camera-latest.jsonl
```
분석(파이썬): `horizon_lock_frame_metrics` 이벤트에서 `gravity_gate`, `measured_roll_degrees`,
`accumulated_roll_degrees` 추출. `measured`와 `accumulated` 는 매 프레임 mod 360 합동(편차 0.0).
마지막 세션은 `sessionID` 기준 최신 타임스탬프로 선정.

---

## 4. 알려진 함정 (재발 방지 — 반드시 숙지)

1. **기기 화면 잠금 → error 60** (`NSPOSIXErrorDomain error 60`): `device copy`/`info files` 가
   오류 대신 **무응답으로 멈춤**(macOS에 `timeout` 없음). → 시작 전 **설정 → 화면 표시 및 밝기 →
   자동 잠금 → 안 함** 으로 변경 요청. 회수는 3회 재시도 루프. `devicectl` 은 여전히 `connected` 라
   진단 헷갈림(실제로는 잠금).
2. **빌드 락 경합**: 다른 세션이 잡으면 대기/실패. `acquire → 작업 → release` 엄수. 살아 있는
   owner 를 강제 종료하거나 락 파일 삭제 금지.
3. **시뮬레이터 교착**: 클래스 일괄 실행 시 멈춤. 클래스별 분리 실행.
4. **오디오 테스트 불안정**: `testVIDHZ913A1IncludeAudioWritesSyntheticPCMAndKeepsAVDurationsSane`
   전체 실행 시 1건 실패하나 **단독 실행 시 통과**(0.162s, flaky, 시뮬레이터 부하 탓). Horizon Lock
   변경과 무관 — 실패를 결함으로 오보고하지 말 것.
5. **`motion_roll` 단위 = 라디안**: 도로 환산 필수(1.5759 rad = 90.29°). 누적기 `filter.unwrappedRoll`
   은 2π 합동이라 자체 드리프트 불가 — 문제는 입력 측정값.
6. **xcodebuild 샌드박스**: 이 환경에서 샌드박스 내 실행 시 매크로 오류 941건.
   `OTHER_SWIFT_FLAGS="-disable-sandbox"` 로 0건. 코드 결함 아님.
7. **진단 이벤트는 1초 윈도우 — 프레임당 아님 (함정 중 최위험)**:
   `horizon_lock_frame_metrics` 의 타임스탬프 간격은 **약 1초**(실측 1791/1798 = 1.0s, 나머지는 0/2s)다.
   따라서 인접 이벤트의 roll 차이는 **deg/sec(초당 회전량)** 이며 **프레임당 점프가 아니다.**
   - 실측: 세션 `78CD589A` 에서 인접 차이 최대 **92.98°** → 언뜻 "수정 후 3.06°/프레임"을
     위배한 회귀로 보인다. **그러나 92.4°/sec ÷ 30fps = 3.08°/frame** 으로, 보고된
     3.06°/frame과 **거의 정확히 일치**한다 → 회귀가 아니라 정상 추종이다.
   - **규칙**: 리포트의 "프레임당 최대 점프 3.06°"와 비교하려면 초당 변화량을 **fps(30)으로 나눌 것**.
     나누지 않고 비교하면 거짓 회귀 보고가 나온다(이 함정으로 실제로 오판할 뻔했다).

---

## 5. 수정/검증 파일 맵

| 파일 | 역할 |
|---|---|
| `ShotGuide/HorizonLock.swift` | `gravityProjectionThreshold 0.10→0.35`, `gravityAgreementDegrees=25`, `gravityFreeRunLimitSeconds=1.0` |
| `ShotGuide/HorizonLockFrameProcessor.swift` | `appOwnedBufferAttachmentKey`, 공유 `CIContext`, 프레임 드랍 제거 |
| `ShotGuide/CameraPreview.swift`, `CameraProcessing.swift` | 렌더 경로 최적화 |
| `Packages/CameraLUTKit/.../CameraLUTRender.swift` | LUT 큐브 도메인 sRGB 고정 |
| `ShotGuideTests/HorizonLockTests.swift` | 신규 4건(기기 로그 재생 포함) |
| `ShotGuideTests/RegionLUTTests.swift` | LUT 회귀 3건 |

---

## 6. 재개 명령 (복붙용)
```sh
git status --short --branch
git rev-parse HEAD origin/main
xcrun devicectl list devices
# 기기 화면 켜기 + Auto-Lock=Never 확인 후:
/tmp/sg-run-one.sh HorizonLockTests          # 회귀 빠르게
# T12 수동: 기기에서 LUT 5종 육안
# E5: 사용자 제품 결정 대기
```
