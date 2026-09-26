# Codex 작업 지시 — ShotGuide 90923 커밋·푸시·TestFlight 빌드업

컨텍스트 없이 이 문서만으로 실행하라. 프로젝트: `/Users/u_mo_c/Documents/taption cam` (iOS 카메라 앱 ShotGuide). 브랜치 `main`. Xcode 27, iOS 27.2 실기기 대상.

## 목표
1. 워크트리 정리(요청 범위 커밋만 남기고 무관 변경 분리)
2. 빌드번호 90922 → **90923** bump
3. `main`에 커밋 후 **push**
4. TestFlight 90923 빌드업(아카이브→업로드→ASC VALID→`ShotGuide Internal` 그룹 연결→테스터 readback)

## 현재 git 상태 (2026-09-25 기준)
- `main`이 `origin/main`보다 **11 커밋 ahead** (아직 push 안 됨). 이번 세션 작업 커밋들:
  - `62ea9e5` 비디오 aspect 크롭 파이프라인 (VIDASPCROP925)
  - `5c987cb` timeLapse/slowMotion 선택목록 제거 + 테스트
  - `eaa4ab0` AVCaptureSession 생명주기 크래시 경합 수정 (SESRACE925/SPCRSH9231D)
  - `8eb3ba5` timelapse/slowmotion을 비디오 모드로 통합, 해상도/비율 분리
  - `d893901` 비디오 프리뷰 색/가로회전/수평고정 검정 수정
  - `5bb1278`·`cbd912a`·`1d18a37`·`5dc0e12`·`48abe0b`·`93b59a4` (이전 크래시/회전/공간비디오 수정)
- **커밋 안 된 워크트리 변경** (다른 세션/도구 흔적 — 커밋 여부 판단 필요):
  - `M .kiro/settings/cli.json` — KiroCrew 설정. **커밋하지 말 것**(도구 상태).
  - `M ShotGuide/Localizable.xcstrings` — 현지화 문자열. 앱 변경이면 diff 확인 후 별도 커밋 검토, 무관하면 그대로 둘 것.
  - `M test.md` — 작업 노트(gitignore 아님, 추적됨). 이번 빌드업 기록을 여기 남기되, 코드 커밋과 **분리된 별도 커밋**으로 처리.
  - `?? .kiro/settings/.kirocrew-cli-settings.lock` — 락파일. 무시.
  - `?? CODEX_HANDOFF_TF90922.md`, `?? CODEX_HANDOFF_TF90923.md`(이 문서), `?? ci/ExportOptions-AppStore-Manual.plist` — 핸드오프/export 보조. 커밋 불필요(원하면 ci/ plist만 커밋 가능).

## 절차

### A. 워크트리 정리 + build bump
1. `git status`로 상태 확인. 위 "커밋하지 말 것" 항목은 스테이징하지 않는다.
2. build bump: `ShotGuide.xcodeproj/project.pbxproj`의 `CURRENT_PROJECT_VERSION`을 **90922 → 90923** 으로 모두 교체(Debug/Release 양쪽). `sed -i '' 's/CURRENT_PROJECT_VERSION=90922/CURRENT_PROJECT_VERSION=90923/g' "ShotGuide.xcodeproj/project.pbxproj"` 후 `grep -c 90923` 로 확인.
3. bump 커밋: `git add ShotGuide.xcodeproj/project.pbxproj && git commit -m "Bump build to 90923"`.
4. (선택) `Localizable.xcstrings`가 실제 앱 변경이면 `git add`+커밋. 확신 없으면 건드리지 말 것.

### B. push (main)
- **main 직접 push는 대표님 규칙상 허용**되나, KiroCrew 에이전트 정책은 protected-branch push를 차단한다. Codex(kiro-cli가 아닌 환경)라면 직접 실행:
  - `git push origin main`
- push 후 `git status -sb`로 `ahead 0` 확인.
- ⚠️ force-push 금지, 브랜치명 명시(`origin main`).

### C. TestFlight 빌드업
> **CLI 아카이브는 Xcode 27 `swift-plugin-server` 매크로 결함(`SwiftUIMacros.StateMacro malformed`)으로 실패 가능**(이번 프로젝트에서 재현됨). CLI가 막히면 GUI Archive가 확실한 경로다.

1. **아카이브 생성**:
   - CLI 시도(선택): `xcodebuild -project ShotGuide.xcodeproj -scheme ShotGuide -destination 'generic/platform=iOS' -archivePath "$TMPDIR/ShotGuide90923.xcarchive" -allowProvisioningUpdates archive`. 매크로 오류로 실패 시 → GUI:
   - GUI: Xcode에서 scheme=`ShotGuide`, 대상=`Any iOS Device (arm64)`, Product→Archive. Organizer에 `ShotGuide 1.0.0 (90923)` 확인.
2. **아카이브 검증**: `defaults read <archive>/Info.plist ApplicationProperties` 로 `CFBundleVersion=90923`, `com.taption.shotguide`, arm64 확인.
3. **export + 업로드**:
   - ⚠️ **주의**: 90922 때 자동서명 아카이브가 `Apple Development` 서명이라 export가 계정 없이 실패했다. 배포 서명 재서명에는 Xcode Accounts에 **ASC 권한 Apple ID 로그인** 또는 GUI **Organizer→Distribute App→App Store Connect→Upload** 경로가 필요하다.
   - CLI export(계정 로그인 후): `xcodebuild -exportArchive -archivePath <archive> -exportPath "$TMPDIR/export90923" -exportOptionsPlist ci/ExportOptions-AppStore.plist -allowProvisioningUpdates`. Export 설정이 업로드까지 수행하면 별도 altool 불필요.
   - altool 직접 업로드(IPA 있을 때): API 키 `AuthKey_AGB82JKGT3`(issuer/keyID는 대표님 ASC 계정), `xcrun altool --upload-app -f <ipa> -t ios --apiKey AGB82JKGT3 --apiIssuer <issuer>`.
   - **기존 파이프라인 재사용**: 90922 배포에 쓴 `build/validation/TF90922A01/asc_release.py`에 export→업로드→ASC 폴링→그룹 연결→readback 로직과 issuer/keyID가 이미 들어 있다. 그 스크립트를 90923으로 재사용(빌드번호만 교체)하는 것이 가장 확실하다. export plist는 `ci/ExportOptions-AppStore.plist`(자동) / `ci/ExportOptions-AppStore-Manual.plist`(수동서명) 두 개가 있다.
4. **ASC 처리 폴링**: `VALID` 될 때까지 대기(build 90923).
5. **그룹 연결 + readback (대표님 규칙 #12)**: 90923을 `ShotGuide Internal` 그룹에 연결(HTTP 204), 그룹 빌드 목록에 90923 포함 확인, 그룹 테스터의 빌드 목록에 90923 노출까지 readback.
6. **완료 기록**: 실행 명령·delivery UUID·ASC VALID·204·그룹/테스터 readback을 `build/validation/TF90923A01/`에 남기고 `test.md`에 요약.

## 대표님 규칙 (반드시 준수)
- 요청 범위만 수정. UI/UX 임의 수정 금지.
- 임시 브랜치 사용 금지(필요 시 질문).
- build/install만으로 실기기 기능을 통과 처리하지 말 것 — TestFlight 노출까지가 이 작업 범위.
- rm -rf 절대경로/홈경로 패턴은 정책 차단 — 아카이브 경로는 `$TMPDIR`에 두고 사전 삭제 스텝 생략.

## 업로드 후 실기기 검증 대상 (이 작업 범위 아님, 참고)
90923 빌드로 검증할 코드완료 항목: VIDASPCROP925(비디오 4:3/1:1/16:9 저장), VIDTLAP924(비디오 인터벌), VIDSLOW924(240fps), VIDRES924(해상도), COLGRY9231(프리뷰 색), VIDLANDS924(가로 회전), HZBLK92301(수평고정 검정), SESRACE925/SPCRSH9231D(크래시). 세로·가로 양쪽 확인.
