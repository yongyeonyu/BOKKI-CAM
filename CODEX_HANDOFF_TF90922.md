# Codex 핸드오프 — ShotGuide TestFlight 90922 아카이브·업로드

## 목표 (한 문장)
ShotGuide build **90922**를 아카이브해 App Store Connect에 업로드하고, `ShotGuide Internal` 그룹에 연결한 뒤, 그룹 빌드 목록과 테스터 화면에 90922가 노출되는지 readback까지 확인한다.

## 프로젝트·환경
- 프로젝트: `/Users/u_mo_c/Documents/taption cam/ShotGuide.xcodeproj`
- scheme: `ShotGuide` (TaptionPlan 아님. 이 맥에 두 프로젝트가 함께 열려 있으니 창/스킴 혼동 주의)
- 빌드번호: 이미 `CURRENT_PROJECT_VERSION = 90922`로 bump됨(pbxproj 8개 config 전부). MARKETING_VERSION 1.0.0, bundle id `com.taption.shotguide`, DEVELOPMENT_TEAM `4FWG8XXYM7`.
- Xcode 27.0 (27A266a), iOS 27.2 타깃.

## 현재 git 상태 (로컬 main, origin보다 6 ahead — push는 대표님 터미널)
아래 커밋이 HEAD에 포함돼 있어야 함(이 빌드의 핵심):
- `48abe0b` VIDCRSH924 — 비디오 진입 크래시 수정(AVCaptureAudioDataOutput.spatialAudioChannelLayoutTag ↔ 입력 multichannelAudioMode 정합)
- `5dc0e12` SPCRSH9231 — 공간비디오 워치독 데드락 수정(CameraPreview.configure 세션 재바인드)
- `1d18a37` 공간 트랙 readback 진단
- `cbd912a` ICNTXT924R — 하단 모드텍스트 가로 회전
- `5bb1278` PTFLSH9231 — 프리뷰 rebind 계측
확인: `git -C "/Users/u_mo_c/Documents/taption cam" log --oneline -6`

## ⚠️ 알려진 블로커 (반드시 읽을 것)
**CLI `xcodebuild archive`는 재현적으로 실패한다.** Xcode 27.0 `swift-plugin-server`가 `SwiftUIMacros.StateMacro`(@State)/`Preview` 매크로에서 "produced malformed response"를 반환하는 툴체인 결함. `defaults write com.apple.dt.Xcode IDESkipMacroFingerprintValidation -bool YES`(이미 적용됨) + `-IDESkipMacroFingerprintValidation=YES` + plugin-server pkill 재시작 모두 무효(2회 확인, 로그 `build/logs/archive-90922-r2.log`, malformed 646건). 이건 신뢰(fingerprint)가 아니라 컴파일러↔플러그인 IPC 버그라 플래그로 못 뚫는다.
- **GUI Archive(Xcode Organizer)** 는 매크로를 in-process로 전개해 이 경로를 우회하므로 성공 가능. 따라서 아카이브 생성은 GUI가 유일하게 확실한 경로다.
- 코드 자체는 정상: `ShotGuideCameraKit` 패키지 격리 빌드는 BUILD SUCCEEDED(malformed 0). 실패 에러는 전부 앱 타깃 SwiftUI 매크로 미전개 연쇄.

## 해야 할 일

### A. 아카이브 생성 (build 90922)
GUI로: Xcode에서 ShotGuide.xcodeproj 창 → scheme `ShotGuide` → 대상 `Any iOS Device (arm64)` → Product → Archive. 매크로 프롬프트 뜨면 Trust & Enable.
- CLI 재시도하려면(가능성 낮음): 위 블로커를 우회할 새 방법을 찾은 경우에만. 단일 고정 DerivedData 경로 재사용(`$KIROCREW_SCRATCH` 하위), 매번 새 경로 생성 금지(디스크 소진→2차 장애).
- 아카이브 후 검증: `CFBundleVersion=90922`, `CFBundleIdentifier=com.taption.shotguide`, 바이너리 arm64. **90921이면 잘못된 것 — 프로젝트가 bump를 안 읽음, 중단.**
- 표준 위치: `~/Library/Developer/Xcode/Archives/<date>/ShotGuide-*.xcarchive`

### B. export + 업로드 (altool — Xcode ITunesSoftwareService 경로는 이전에 실패했음)
```
ARCH="<위 아카이브 경로>"
xcodebuild -exportArchive -archivePath "$ARCH" \
  -exportOptionsPlist "/Users/u_mo_c/Documents/taption cam/ci/ExportOptions-AppStore.plist" \
  -exportPath "$KIROCREW_SCRATCH/sg-export-90922" -allowProvisioningUpdates
xcrun altool --upload-app -f "$KIROCREW_SCRATCH/sg-export-90922/ShotGuide.ipa" -t ios \
  --apiKey AGB82JKGT3 --apiIssuer 229c124e-7477-462c-b3f0-3180eb81ff25
```
- ASC API 키: `~/.appstoreconnect/private_keys/AuthKey_AGB82JKGT3.p8` (key id `AGB82JKGT3`, issuer `229c124e-7477-462c-b3f0-3180eb81ff25`)
- "No errors uploading" + delivery UUID 확인.

### C. ASC 처리 + Internal 그룹 (규칙 TFINT82901 / 규칙 #12)
- 같은 API 키로 build 90922가 `PROCESSINGSTATE=VALID` 될 때까지 폴링.
- `ShotGuide Internal` 그룹에 90922 연결(POST, 204 기대).
- **readback**: 그룹 빌드 목록에 90922 포함 + 테스터 화면 노출까지 확인해야 완료. API readback 및 로그를 `build/validation/`에 저장.

### D. 완료 처리
- delivery UUID·readback을 대표님께 보고.
- `temp.md` 갱신: `TFREL92301` 정리, 90922가 90921을 대체하며 VIDCRSH924/SPCRSH9231/ICNTXT924R 수정을 실기기 검증 대상으로 담고 있음을 기록.
- `test.md`에 실행 명령·artifact 경로·결과 남김.

## 규칙 (대표님 지침)
- 임시 브랜치 금지. 커밋은 main 워킹트리에, push는 대표님 터미널(정책상 protected branch 직접 push 차단).
- build/install만으로 실기기 기능 통과 처리 금지 — TestFlight는 업로드·처리·그룹연결·readback까지가 완료.
- 불필요/임시 파일은 작업 후 삭제.

## 업로드 후 실기기 검증 대상 (이 빌드로 확인할 것)
- VIDCRSH924: video 모드 진입 반복(다른 모드↔video 왕복) 크래시 부재.
- SPCRSH9231: Spatial Video 진입/전환 반복 크래시(0x8BADF00D) 부재. `spatial_video_capture_readback` 로그 enabled=true + 저장영상 좌우뷰/공간메타.
- ICNTXT924R: 전 모드 세로→가로 시 하단 모드텍스트 회전(상단 아이콘은 코드상 이미 정상).
- PTFLSH9231: portrait 전·후면 왕복 후 `single_preview_layer_bound`의 `rebind_reason`/`previous_generation`로 중복 rebind 여부 판정.
