# Codex(ChatGPT) 인계 프롬프트 — 2026-09-29 16:50

아래 블록을 Codex에 그대로 보낸다.

```text
대표님 Mac의 로컬 저장소 /Users/u_mo_c/Documents/taption cam (GitHub https://github.com/yongyeonyu/ShotGuide, 브랜치 main)에서 iOS 카메라 앱 ShotGuide(표시 이름 YYY CAM) 작업을 이어받아 주세요. 사용자는 "대표님"이며 한국어 존댓말로, 결론 먼저 짧게 보고합니다.

## 목표
1) 미커밋 변경을 main에 커밋 → 2) origin main에 push → 3) TestFlight 1.0.1(3) 빌드 업로드 → 4) 내부 그룹 "ShotGuide Internal"에 추가하고 readback까지 확인.

## 먼저 읽을 것
AGENTS.md → docs/README.md → docs/development-status.md → docs/engineering-rules.md → docs/development-validation.md.
규칙: 요청 밖 UI 변경 금지, 빌드 동시 실행 금지, 빌드·업로드 성공을 실기기 기능 통과로 보고하지 않기, force push 금지.

## 현재 Git 상태 (인계 시점)
- 로컬 main 8b6bc1b, origin/main 731f90f보다 7커밋 앞섬(원격 미반영).
- 미커밋(커밋 대상, 이 목록 외 파일이 있으면 커밋하지 말고 대표님께 확인):
  - ShotGuide/CameraCaptureController.swift — CHNHNG2901: 공유 렌즈 Dual Aspect(.single 그래프)에서 finishStartup이 조용히 취소돼 전환이 멈추던 버그 수정 + camera_startup_cancelled_while_current 진단
  - ShotGuideCameraKit/Sources/PanoramaModeKit/PanoramaCaptureEngine.swift — PANOFX2801: OpenCV가 못 읽는 픽셀 포맷을 BGRA로 변환
  - ShotGuideCameraKit/Tests/PanoramaModeKitTests/PanoramaCaptureEngineTests.swift — 420f·x420 수용 테스트
  - docs/development-status.md, docs/chatgpt-handoff-prompt.md, docs/README.md — 문서 갱신
- temp.md는 .gitignore 대상이라 커밋되지 않는 것이 정상입니다.

## 할 일
1. 확인: `git status --short`, `git log -3 --oneline`, `git fetch origin && git status -sb`. origin/main이 731f90f가 아니면(누가 먼저 push함) 멈추고 대표님께 보고.
2. 검증(커밋 전, 가벼운 것만. 호스트 메모리가 부족하니 동시에 돌리지 말 것):
   - `cd ShotGuideCameraKit && swift test --disable-sandbox --filter PanoramaModeKitTests` → 9/9 통과
   - docs/development-validation.md의 Debug 기기 빌드 명령 → BUILD SUCCEEDED
3. 커밋: 위 파일만 개별 stage(`git add <파일>`, `git add .` 금지). 메시지 예:
   "Fix shared-lens Dual Aspect startup stall; convert unsupported panorama formats"
   본문에 검증됨(호스트 테스트, Debug 빌드, 11 Pro 스트레스 40회)과 미검증(18 Pro Max 설치·파노라마 실촬영)을 구분해 적을 것. 비밀키·토큰이 섞이지 않았는지 `git diff --cached`로 확인.
4. Push: `git push origin main` (force 금지). 거부되면 rebase/force 하지 말고 대표님께 보고.
5. TestFlight:
   - 빌드 번호: pbxproj CURRENT_PROJECT_VERSION = 3(8곳 동일), MARKETING_VERSION 1.0.1. App Store Connect(앱 ID 6804921457)에 1.0.1(3)이 이미 있으면 모든 타깃을 같은 다음 번호로 올리고 그 변경도 커밋·push.
   - Release 아카이브: `xcodebuild -project ShotGuide.xcodeproj -scheme ShotGuide -configuration Release -destination 'generic/platform=iOS' -archivePath <스크래치>/ShotGuide.xcarchive -allowProvisioningUpdates archive`
   - 업로드: `xcodebuild -exportArchive -archivePath <스크래치>/ShotGuide.xcarchive -exportOptionsPlist ci/ExportOptions-AppStore.plist -exportPath <스크래치>/export -allowProvisioningUpdates` (destination=upload, 팀 4FWG8XXYM7). 자동 서명 실패 시 ci/ExportOptions-AppStore-Manual.plist.
   - 확인할 것: 업로드 IPA가 iPhone 전용이고 Watch companion이 끼지 않았는지(커밋 731f90f 참고). "UPLOAD SUCCEEDED"와 Delivery UUID를 로그에서 확인.
   - ASC 처리 완료(VALID) 대기 → 수출 규정 응답이 필요하면 처리 → 내부 그룹 "ShotGuide Internal"에 빌드 추가.
   - readback(AGENTS.md TFINT82901): 그룹의 빌드 목록에 해당 빌드가 있는지, 테스터 화면(TestFlight 앱 또는 ASC 테스터 상태)에 노출되는지 확인한 뒤에만 완료 보고.
   - 심사 중인 1.0.1(2) 제출을 취소하거나 새로 심사 제출하지 말 것.
6. 보고(한 번에, 항목별 구분): 커밋 해시, push 결과, 빌드 번호, 업로드 결과(Delivery UUID), ASC 처리 상태, 그룹 추가·readback 결과, 실행 명령과 로그 경로. 실패한 단계가 있으면 그 단계와 원인만 짧게.

## 이번 빌드 내용 (실기기 확인 상태)
- 실기기 확인 완료: 망원 4x 물리 표시(ZMPHYS2801).
- 빌드·설치만 됨(대표님 확인 필요): 야간 전 모드, 버블 진동, 사진 부분 LUT, 조리개 HW/SW·연속 조절·배지·렌즈 자동 정렬, 시네마틱 메뉴 반응성, AirPods·iPhone 마이크 개별 레벨 위젯, 처리 큐 재시도·삭제, 노이즈 제거 오판 수정, 렌즈/배율 표시, 사진 수평고정↔Live Photo 배타, 수평 해상도 라벨, 수평 Video 1:1, 상단 메뉴 균등 간격, 모드 전환 속도 개선·@Observable·비동기 로그, 공간 비디오 목록 제거.
- 11 Pro 스트레스 확인: 멀티캠→Dual Aspect 멈춤 수정(CHNHNG2901).
- 미확정: 파노라마 실촬영(PANOFX2801, 재촬영 후 panorama_engine_rejections 로그로 판정).

## 이후 개발 (대표님 지시 전 착수 금지)
- 후보: 백그라운드 처리 큐(BGQUEU2901), 멀티↔단일 전환 재측정, 공간 비디오 소스 정리. 근거는 docs/review-2026-09-29/*.md, 열린 항목은 docs/review-2026-09-29/open-items-triage.md.
- 결정 대기: STBAPP2801, HZRSP2801, 설정 노출 메뉴 위치, AIRSID2901.

## 금지
요청 없는 UI/UX 변경, 원본 사진 삭제, force push, 심사 취소, 비밀키·토큰을 커밋/대화에 노출, 빌드·업로드 성공을 기능 통과로 보고.
```
