# ShotGuide / YYY CAM 개발 현황 — 2026-10-01

## 현재 상태 — TFBUP1001A (2026-10-01)
- 코드 main = origin/main = `49e0dba`: FIXRV3001A 리뷰 수정 4건, 회귀 테스트, 빌드 번호 1.0.1(5) 반영. 정상 push 완료. 기존 Kiro 모델 설정 변경도 보존하여 커밋했다.
- App Review: 1.0.1(4), WAITING_FOR_REVIEW(API 확인). 이전 1.0.1(2)는 거절되었으며 HealthKit 심사 대응은 HKRETRY3001 기록을 따른다.
- 1.0.1(5): Release 업로드·ASC VALID·ShotGuide Internal 그룹 빌드 목록 및 테스터 화면 노출 확인 완료. 두 iPhone에는 Release 개발본(5) 설치, 11 실행 확인, 18 실행은 잠금 해제 대기. TestFlight 앱 다운로드와 실사용 기능 통과는 별도 확인한다. 근거: `test.md` TFBUP1001A.
- FIXRV3001A: 패키지 7/7, 시뮬레이터 4/4, iPhone 11 Pro 4/4 통과. 실제 Apple Watch 심박/화면 수평계/기존 journal 마이그레이션은 별도 검증 대기.
- 아래 2026-09-29 섹션은 당시 이력이다. 현재 Git·배포 상태로 사용하지 않는다.

## 출시 (2026-09-29 당시) 
- App Store 1.0.1(2): 2026-09-28 16:53 KST 심사 제출, 승인 후 자동 출시. 앱 6804921457. 상태는 ASC에서 다시 확인한다.
- 제출 소스는 `731f90f`(= origin/main). 이후 개발분은 제출본에 없다.
- 다음 TestFlight: 1.0.1(3). pbxproj `CURRENT_PROJECT_VERSION = 3`(8곳 동일). ASC에 3이 이미 있으면 다음 번호로.

## Git (2026-09-29 16:50 기준)
- 로컬 main `8b6bc1b`, origin/main `731f90f`보다 7커밋 앞섬. 원격 반영 안 됨(Kiro 세션은 main push가 정책상 불가).
- 미커밋: `ShotGuide/CameraCaptureController.swift`(CHNHNG2901), `ShotGuideCameraKit/Sources/PanoramaModeKit/PanoramaCaptureEngine.swift`, `ShotGuideCameraKit/Tests/PanoramaModeKitTests/PanoramaCaptureEngineTests.swift`(PANOFX2801), `docs/` 갱신분. 커밋·push는 인계받은 쪽이 한다([chatgpt-handoff-prompt.md](chatgpt-handoff-prompt.md)).
- 과거 문서(검증표·리뷰)는 `git show 4b5e4f6:docs/<파일>`.

## 2026-09-28~29 오전 작업 (커밋됨, 실기기 확인은 test.md 기준)
- 야간(저조도) 전 모드(NGHTHZ2801), 버블 햅틱(BUBHAP2801), 사진 부분 LUT(LUTPHT2801)
- 조리개 HW/SW 전 모드(APRALL2801), 렌즈 자동 정렬(APRLNS2801), 전 범위·연속·OFF=Auto(APRFIN2801), 상단 HW/SW 배지(APRBDG2801)
- 시네마틱 피사체 갱신 분리(FOCMNU2801), AirPods 마이크 카드(AIRWGT2801), 처리 큐 자동 재시도·삭제(QRETRY2801)
- 렌즈·배율 표시 전 모드(ZMRDBK2801), 망원 물리 판정(ZMPHYS2801, **실기기 확인 완료**)
- 사진 수평고정↔Live Photo 상호 배타(PHHZLV2801), 수평 출력 해상도 라벨(PHRES2801), 수평 Video 1:1(VID11R2801), 상단 메뉴 균등 간격(TOPBAR2801)
- 공간 비디오: 모드 목록에서만 제거(SPTDEL2801 1단계), 소스 약 51곳 잔존

## 2026-09-29 오후 작업
- 커밋됨(`8b6bc1b`): 모드 전환 속도 1·2차(MODSPD2901: 사라질 멀티캠 프리뷰 재연결 제거, 취소된 전환 재시작 방지, 수평고정 준비 전 프리뷰 표시·녹화 시작은 준비 대기), 비동기 진단 로그(전용 큐, 백그라운드 진입 시 flush), 수평계 단일 publish, 컨트롤러 `@Observable` 전환, 마이크 위젯 개별 레벨(MICWGT2901), 노이즈 제거 어두운 원본 오판 수정(DNZBLK2901), AirPods 경로 진단(AIRSID2901), 리뷰 7건 수정(REVCOD2901), 테스트 기대값 3건 갱신.
- 미커밋: CHNHNG2901 — 11 Pro(공유 렌즈) Dual Aspect의 그래프 패밀리가 `.single`인데 `finishStartup`이 `.dualAspect`를 요구해 준비 완료가 조용히 취소, 전환 잠금이 풀리지 않던 기존 버그. 11 Pro 스트레스 40회에서 멀티캠→Dual Aspect 3/3 정상.
- 미커밋: PANOFX2801 — OpenCV 브리지는 BGRA·8bit NV12만 받아 그 외 포맷(10bit·압축)은 모든 프레임을 조용히 거부. 그 외 포맷은 BGRA로 변환 후 전달, 형식 코드 기록. 18 Pro Max의 실제 원인인지는 재촬영 로그로 확정 필요.

## 검증 현황 (2026-09-29)
- 호스트 패키지 테스트 통과(CameraContracts, ShotGuideCameraKit, PanoramaModeKitTests 9/9).
- 11 Pro 단위 테스트: 기대값 갱신 후 재실행 203건 통과. UI 테스트는 기기 "UI 자동화 허용" 미승인으로 0건 실행.
- 11 Pro 모드 전환 스트레스(앱 내장, 30·30·60·40회): 크래시 0.
- 18 Pro Max: 11:00 이후 빌드 미설치(CoreDevice 4016, 기기 미연결).

## 코드 리뷰 (미커밋 3파일, 2026-09-29 16:50)
- 차단 사유 없음. `publishedPlan == plan` 비교가 함께 있어 `.single` 허용이 다른 모드를 잘못 통과시키지 않는다. 독립 렌즈 Dual Aspect 판정(`dualAspectIndependentGraphActive`)은 그대로 `.dualAspect`만 인정한다.
- 낮음: CHNHNG2901 보정은 알려진 경로만 고친다. 다른 이유로 준비 완료가 조용히 취소되면 전환 잠금이 또 남을 수 있다(`camera_startup_cancelled_while_current`로 관측만 함). 잠금 해제 워치독은 미구현.
- 낮음: 파노라마 변환은 sRGB로 렌더해 10bit HDR 프레임의 톤이 미리보기와 다를 수 있다. 변환은 추가 후보 프레임에서만 일어나 풀 없이 할당해도 최대 18장 수준.

## 다음 후보
- 모드 전환 남은 과제: 멀티↔단일 콜드 재구성(카메라 동시 점유 불가로 선준비 불가), 전환 시간 재측정(11 Pro).
- 백그라운드 처리 큐(BGQUEU2901): 큐 화면 1초 폴링 제거 → BGContinuedProcessingTask(CPU 경로).
- 파노라마 재촬영으로 PANOFX2801 확정, 공간 비디오 소스 정리.
- 상세 리뷰: `docs/review-2026-09-29/`.

## 대표님 결정 대기
- STBAPP2801 손떨림 "적용 · Off" 표시, HZRSP2801 반응 속도 옵션, 설정의 노출 메뉴 위치, AIRSID2901(18에서 L/R 로그 비교 후 표시 방식).

## 문서
- 시작점: [README.md](README.md). 규칙: [engineering-rules.md](engineering-rules.md). 명령: [development-validation.md](development-validation.md).
