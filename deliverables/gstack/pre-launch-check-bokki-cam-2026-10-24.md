# BOKKI CAM 빌드 42 출시 전 전면 점검 보고서

**날짜**: 2026-10-24
**시나리오**: 출시 전 전면 점검 (코드 리뷰 + 보안 감사 + QA 테스트)
**참여 멤버**: product-reviewer(코드 리뷰) · security-officer(보안·개인정보) · qa-lead(QA·출시 게이트)

**점검 대상**: HEAD `4586029` "Bump build number to 42" — `git diff 52e6d76..HEAD` (47 파일, +1490/−392)
**핵심 커밋**: `c7a67b1` 카메라 시작 하드닝 + 리뷰 수정 / `d7be7d2` 4K 비율 크롭을 writer 경로로 이동 / `4586029` 빌드 번호

---

## 📌 TL;DR

- **전체 결론: 🔴 현 증거만으로 출시 불가(No-Go)** — 정적 결함 때문이 아니라 **검증 증거 부재** 때문이다. 4K 4:3/1:1 영상의 저장 경로가 빌드 41과 다르게 바뀌었는데 기기 측정이 0건이다.
- **차단 1건**: 4K 4:3/1:1 녹화 경로 무검증. 되돌림 비용은 **1줄**(`CameraCaptureService.swift:4954` 인자 제거)이라 "검증 못 하면 기능만 보류"가 가능하다.
- **출시 전 수정 권고 4건**: 방침에 전체 화면 녹화 미기재 + 시행일 미갱신, 녹화 시작 시 세션 전체 재구성 회귀, 시작 실패 시 최대 23.5초 무표시, AirPods 기기명·BT 주소 로그 노출.
- **호스트 근거는 확보**: 기기 목적지 빌드 `BUILD SUCCEEDED`(1.0.3(42), 6m52s, 오류 0), 신규 정책 테스트 **10 PASS / 0 FAIL**. 단 이 앱은 `swift test` 패키지 전체 실행이 구조적으로 불가해 검증 수단에 공백이 있다.
- **환경 제약**: 이번 점검 시점에 아이폰11 Pro 연결 불가, 아이폰18 Pro Max는 페어링만 된 미연결 상태 → 기기 수락 항목 D1~D19 전부 미검증.

---

## 🎯 핵심 결론 카드

| 항목 | 내용 |
|---|---|
| Go / No-Go | 🔴 **No-Go** (현 증거 기준) / 조건 충족 시 🟡 조건부 Go |
| 심각도 분포 | 🔴 1 / 🟠 4 / 🟡 10 / 🟢 4 |
| 핵심 액션 | 5건 (P0 2건 / P1 2건 / P2 1건) |
| 권고 담당 | 대표님(기기 확인·방침 결정) + 개발(코드 2건) |
| 최소 출시 조건 | D6~D9·D11~D13(4K 크롭) + D1·D2·D4(시작)를 아이폰11·아이폰18에서 로그로 확인 |

---

## 1. 각 멤버 핵심 결론

### 🔍 코드 리뷰 (product-reviewer) — 🟡 조건부 가능
정적 결함으로 출시를 막을 항목(크래시·데이터 손실·컴파일 오류)은 0건이고, 오히려 이번 범위에서 `Dictionary(uniqueKeysWithValues:)` 중복 키 크래시, NaN 전파, 임시 파일 잔존, 커밋 예외 크래시가 제거됐다. 다만 4K 4:3/1:1 저장 경로가 실기기 저장본 확인 없이 바뀐 점이 규칙 §2("저장본 확인"이 완료 조건)와 충돌하고, **녹화 버튼을 누를 때마다 세션을 전체 재구성하는 신규 성능 회귀**가 있다. 비율 수학(3840×2160에서 16:9/4:3), 크롭 실패 시 후처리 안전망, 오디오 배선, 안정화 요청값 일치는 직접 계산·추적으로 문제 없음을 확인했다.

### 🛡️ 보안·개인정보 (security-officer) — 🟡 조건부 가능
비밀키 유출·외부 업로드·심각한 취약점은 없다. 진단 로그 새니타이저가 2중으로 동작하고 GPS 좌표를 남기는 호출은 0건, 확장 3종은 required-reason API 미사용으로 매니페스트가 불필요하며, 커스텀 URL 스킴·App Group이 없어 딥링크/공유 컨테이너 공격면도 없다. **HealthKit·심박 코드가 없음도 확인**되어 방침의 심박수 삭제 조치는 코드와 일치한다. 문제는 코드가 아니라 **방침 문안과 실제 처리의 불일치**다 — 전체 화면 녹화(ReplayKit `whole_application`)와 AirPods WAV의 Documents 저장이 방침 1·3항에 없고, 시행일이 그대로다.

### ✅ QA·출시 게이트 (qa-lead) — 🔴 호스트 근거만으로 불가
기기 목적지 빌드는 `BUILD SUCCEEDED`(1.0.3(42), 6m52s, 오류 0, 경고 172), 신규 정책 테스트는 symlink 하네스로 **10 PASS / 0 FAIL**. 그러나 ① 패키지 전체 `swift test`는 이 Mac에서 샌드박스 문제로, `--disable-sandbox`로 우회하면 iOS 전용 API 컴파일 오류로 실행 불가 ② 시뮬레이터 목적지 빌드는 `ScreenCaptureKit` 부재로 원래 성립하지 않음 ③ 4K 크롭·시작 재시도 모두 기기 발동 사례 0건. 즉 "빌드 성공 + 정책 테스트 통과"는 §2 정의상 기능 통과가 아니다.

---

## 2. 종합 발견 (중복 병합·심각도 순)

| # | 심각도 | 분류 | 위치 | 문제 | 권고 | 출처 |
|---|---|---|---|---|---|---|
| 1 | 🔴 | 검증/저장경로 | `ShotGuide/CameraCaptureService.swift:4942-4954` → `:2914` | 4K 4:3·1:1 영상이 `MovieFileOutput`에서 공유 writer(`HorizonLockRecorder`) 경로로 이동. 저장본(방향·해상도·FPS·오디오·립싱크·EIS·HDR 태그) 기기 확인 0건 | 아이폰11 4K 4:3 1회 저장본 확인. 불가 시 `:4954` 인자만 제거해 빌드 41 동작 유지 | 리뷰+QA |
| 2 | 🟠 | 개인정보/심사 | `MultiCameraScreenRecording.swift:45-125`, `CameraCaptureController.swift:8106-8110,8200` / `docs/app-support-privacy.md` | 듀얼캠+PiP+HUD 조합이 ReplayKit `whole_application`으로 **화면 전체**를 녹화해 Photos에 저장하는데 방침 1·3항에 화면 기록이 없음. `NSScreenCaptureUsageDescription`도 "미리보기+HUD"만 언급 | 방침에 화면 녹화 처리·범위(알림/타 앱 화면 포함 가능) 명시, 권한 문구와 일치화 | 보안 |
| 3 | 🟠 | 개인정보/시행일 | `docs/app-support-privacy.md` | 시행일 2026-09-27 이후 추가된 처리 2건(화면 녹화 10-15, AirPods WAV Documents 저장 10-19)이 방침에 미반영. 문서 스스로 "처리 내용 변경 시 시행일 갱신"이라 규정 | 문안 반영 + 시행일 갱신 | 보안 |
| 4 | 🟠 | 회귀(성능) | `CameraCaptureService.swift:2785` ↔ `:4566-4567` | `forSettings(requested)`가 `sharesMovieData`를 빼고(기본 false) 그래프를 만들어 `activeGraph`와 항상 불일치 → 4K 4:3/1:1은 **녹화 시작마다** `configureSession` 전체 재구성. 빌드 41은 warm 재사용 | `:2785`에 `sharesMovieData: usesSharedHighRateMovieData(for: requested)` 전달 (1줄) | 리뷰 |
| 5 | 🟠 | UX/상태 | `CameraCaptureController.swift:6927-6977`, `:6546`, `:6799` | 시작 실패 시 유예 3~5초 × 4회 + 백오프 3.5초 → **최대 15.5~23.5초 무화면·무오류**. 재시도 중 `isBusy=false`, `accessState`·배너 변화 없음. 모드 전환 실패에도 동일 경로 | 재시도 중 상태 노출 또는 총 대기 상한(예 6초) 축소 | 리뷰+QA |
| 6 | 🟡 | 개인정보(PII) | `AirPodsTrackRecorder.swift:793-803` | `productName(fromPortName:)`가 제품 토큰 **이후** 문자열을 그대로 반환 → "AirPods - John"이면 소유자 이름이 로그에 남음 | 제품 토큰까지만 취하고 이후 절단 | 보안 |
| 7 | 🟡 | 개인정보(PII) | `airpods-audio-take.json`·저널 | 블루투스 포트 UID(=BT 주소) 평문 영속 | 해시/마스킹 또는 미기록 | 보안 |
| 8 | 🟡 | 저장소 위생 | `Documents/AirPods Audio` | WAV 무제한 누적·iCloud 백업 포함·보존정책 없음 | 크기/개수 상한, 백업 제외, 정리 정책 | 보안 |
| 9 | 🟡 | 입력 검증 | LUT 가져오기 경로 | 가져오기 크기 상한 없음 | 상한 설정 | 보안 |
| 10 | 🟡 | 성능 | `CameraCaptureService.swift:4615-4624` | 4K 4:3 **미리보기 중에도** full-size 4K 데이터 탭 상시 유지(preview-sized 아님) | 아이폰11 프리뷰 지연·CPU·발열 전후 측정, 문제 시 녹화 중에만 native | 리뷰 |
| 11 | 🟡 | 테스트 | `SingleCameraStartReadinessPolicyTests.swift:1-36` | 신규 테스트 4건이 `classify`·상수만 검증. 중복 시작 방지·취소·소진 후 대체·세대 불일치 미커버 | 상태기계를 Kit 정책으로 분리해 시나리오 테스트 | 리뷰 |
| 12 | 🟡 | 안정성 | `CameraCaptureService.swift:5017,7068,7118,7344,7459` | `try? commitCatchingObjCException`으로 commit 실패를 삼키고 이후 "applied"로 기록 | 실패 outcome 분기 기록 | 리뷰 |
| 13 | 🟡 | 빌드 위생 | 전역 | 경고 172건 중 Swift 6 모드에서 **오류가 될 동시성 경고 14건** | Swift 6 전환 전 정리 | QA |
| 14 | 🟡 | 검증 수단 | `ShotGuideCameraKit` | 패키지 전체 `swift test` 실행 불가(샌드박스 / iOS 전용 API) → 회귀 안전망 공백. 문서의 "host 6 PASS"는 정책 파일만 복사한 별도 하네스였음 | 패키지 테스트를 macOS에서 돌릴 수 있게 정리 또는 CI 하네스 고정 | QA |
| 15 | 🟢 | 진단/로그 | `CameraCaptureController.swift:3982` | 이벤트명 `multi_photo_capture_cancelled` → `exposure_bias_cancelled` 변경 | 로그 분석 도구 확인 후 유지/병기 | 리뷰 |
| 16 | 🟢 | 저장소 위생 | `Code_review.md`(루트, 911줄) | 리뷰 노트가 릴리스 커밋에 포함 | 출시 태그 전 분리(선택) | 리뷰 |
| 17 | 🟢 | 개선(유지) | `DualCaptureModels.swift:306-345` | 중복 routeID 크래시 제거, NaN·임시파일·커밋 예외 처리 개선 | 유지 | 리뷰 |
| 18 | 🟢 | 제약(기존) | 빌드 설정 | 시뮬레이터 목적지 빌드 불가(`ScreenCaptureKit` 미포함) — 빌드 42 이전부터 성립 | 문서에 명시 | QA |

---

## 🚧 차단 항목 목록 (Go 조건)

1. **#1 4K 4:3/1:1 저장 경로** — 다음 중 하나를 충족해야 한다.
   - (권장) 아이폰11 Pro에서 4K 4:3 3초 녹화 → Photos 사본의 방향·해상도(2880×2160)·FPS·오디오 트랙·색 확인 + `writer_final_aspect_crop_applied=true` 로그 확인
   - (대안) `CameraCaptureService.swift:4954`의 `requestedLandscapeCropRatio:` 인자 제거 후 재빌드 → 4K 4:3은 빌드 41과 동일 동작(정지 후 재인코딩 1.3~2.0초), 4K60은 writer 경로 유지
2. **#2·#3 방침 문안** — 화면 녹화·AirPods WAV 처리 추가 및 시행일 갱신. 게시된 사이트에도 반영해야 심사와 실물이 일치한다.

---

## ↩️ 롤백 예안

| 상황 | 조치 | 범위 |
|---|---|---|
| 4K 4:3 저장본 이상(비율·오디오·색) | `:4954` 인자 제거 → 재빌드 | 1줄, 4K60 경로 영향 없음 |
| 녹화 시작 체감 악화 | `:2785`에 `sharesMovieData` 전달 | 1줄 |
| 시작 실패 무표시가 문제로 확인 | 재시도 상한 축소 또는 즉시 Photo 대체 복원 | `CameraCaptureController.swift:6927-6977` |
| 전체 회귀 | 빌드 41 소스(`52e6d76`)로 아카이브 재생성 | 커밋 단위 |

---

## ✅ 액션 목록

| # | 액션 | 담당 | 긴급도 | 완료 기준 |
|---|---|---|---|---|
| 1 | 아이폰11에서 4K 4:3 3초 녹화 저장본 확인(또는 `:4954` 인자 제거 후 재빌드) | 대표님 확인 + 개발 | **P0** | Photos 사본 방향·해상도·FPS·오디오·색 + 진단 로그 |
| 2 | 방침에 화면 녹화·AirPods WAV 처리 추가 + 시행일 갱신(게시 사이트 포함) | 개발(문안) + 대표님 결정 | **P0** | `docs/app-support-privacy.md` 갱신 + 게시본 반영 |
| 3 | `:2785`에 `sharesMovieData` 전달 | 개발 | P1 | 빌드 42에서 `recording_session_configuration_reused` 로그 확인 |
| 4 | 시작 재시도 총 대기 상한 설정 + 재시도 중 상태 표시 | 개발 | P1 | 최악 대기 시간 단축, 무표시 구간 제거 |
| 5 | AirPods 로그에서 소유자 이름·BT UID 제거, WAV 보존정책 수립 | 개발 | P2 | 로그·저널 샘플에서 PII 부재 확인 |

---

## ⚠️ 미완 / 알려진 한계

- **기기 수락 D1~D19 전부 미검증**: 이번 시점에 아이폰11 Pro 연결 불가, 아이폰18 Pro Max는 페어링만 된 미연결. 시뮬레이터 생성은 규칙상 승인 필요라 만들지 않았다(기존 Booted 2개는 이번에 생성한 것 아님).
- **A13 4K30 실시간 인코딩 여유 미측정**: writer 경로에서 프레임 드롭·발열·Stop 지연이 실제로 개선되는지.
- **저장본 HDR/방향 태그 미확인**: writer 경로가 `MovieFileOutput`과 동일한 트랙 변환·컬러 메타데이터를 남기는지 Photos 사본으로만 확인 가능.
- **패키지 전체 테스트 실행 불가**: 이번 10 PASS는 신규 정책 2개 파일만 symlink로 돌린 결과다. 전체 회귀 수치는 아직 없다.
- **게시된 방침 웹페이지 실제 문구 미확인**: 저장소 문안과 게시본이 같은지 확인하지 않았다(사이트 주소 미제공).
- **ASC(App Store Connect) 설문 입력값 미확인**: 앱 개인정보 설문이 코드·문안과 일치하는지 API로 조회하지 않았다.
- **보안 멤버가 지적**: 지시문에 있던 "health-sample backup path"는 이전 리뷰 문서에서 찾지 못했다(현재 코드에 HealthKit이 없으므로 실효 이슈 아님).

---

## 📚 멤버 산출물

- product-reviewer(코드 리뷰): `deliverables/gstack/raw/product-reviewer.md`
- security-officer(보안·개인정보): `deliverables/gstack/raw/security-officer.md`
- qa-lead(QA·출시 게이트): `deliverables/gstack/raw/qa-lead.md`

### 빌드 증거 보존 위치 (정리 후)

- 빌드 산출물 `ShotGuide.app`(1.0.3 / 42 확인): `/private/tmp/gstack-qa-artifact/ShotGuide.app` (113MB)
- 빌드 로그: `/private/tmp/gstack-qa-build-dev.log`(성공), `gstack-qa-build2/3/4.log`(실패)
- 정책 테스트 하네스: `/private/tmp/gstack-qa-host/` (146MB)
- 삭제한 것(재생성 가능): QA DerivedData `gstack-qa-dd`(5.4G)·`gstack-qa-dd-dev`(5.3G), `ShotGuideCameraKit/.build`(6.3G). 이번 점검이 만들어낸 캐시이며, 다음 빌드는 처음부터 다시 컴파일한다.

---

> 본 보고서는 소프트웨어 공방 AI 협업으로 생성되었습니다. 빌드 성공·단위 테스트 통과는 기능 통과가 아니며, 최종 출시 판단은 엔지니어링 책임자(대표님)가 실기기 확인 후 내려야 합니다.
