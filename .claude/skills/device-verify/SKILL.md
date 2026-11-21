---
name: device-verify
description: BOKKI CAM을 실기기(iPhone 11 Pro·18 Pro Max)에 빌드·설치해 화면·프로브·단위 테스트를 확인한다. "기기에서 확인", "실기기 테스트", "스크린샷 찍어", "프로브 돌려" 요청에 쓴다. 잠금·임시 폴더·정리 규칙을 지키며 가장 빠른 경로로 간다.
---

# 실기기 확인 (DEVCTL1030 / SCRATCH1116 / SCRATCHDIR1118)

기기: iPhone 11 Pro `00008030-001628201AD2802E`, iPhone 18 Pro Max `00008160-000E195A1140000A`. 시뮬레이터는 만들지 않는다(SIMRUL1003).

## 준비 (한 번에)
```bash
xcrun devicectl list devices | grep physical          # 연결 확인(없으면 사용자에게 연결·잠금 해제 요청)
ls /Volumes | grep BOKKICamWork || hdiutil attach "/Volumes/외장형HDD/dev-scratch/BOKKI-Cam/BOKKICamWork.sparseimage"
O=/Volumes/BOKKICamWork/tmp/<요청ID>; mkdir -p $O      # 임시 폴더는 한 단계 아래, 끝나면 이 폴더만 삭제
```

## 빌드·설치 (Debug, 공용 캐시 사용)
```bash
lockf -t 900 /tmp/bokki-build.lock xcodebuild -project "BOKKI CAM.xcodeproj" -scheme "BOKKI CAM" \
  -destination "id=<UDID>" -configuration Debug -derivedDataPath /Volumes/BOKKICamWork/dd \
  -clonedSourcePackagesDirPath /Volumes/BOKKICamWork/spm -skipPackagePluginValidation -skipMacroValidation \
  -allowProvisioningUpdates 'OTHER_SWIFT_FLAGS=$(inherited) -Xfrontend -disable-sandbox' build > $O/build.log 2>&1
grep -E " error:|BUILD (SUCCEEDED|FAILED)" $O/build.log | sort -u
```
긴 빌드는 `run_in_background`로 돌리고 완료 알림을 기다린다(폴링·긴 sleep 금지). 메인 체크아웃에서 빌드하면 다른 세션의 미커밋 변경이 포함된다는 점을 보고에 적는다.

## 실행·캡처 (기기 잠금 mkdir)
```bash
L=/tmp/bokki-device-<UDID>.lock; mkdir $L || { echo 다른 세션이 사용 중; exit 1; }   # 남의 잠금은 지우지 않는다
xcrun devicectl device install app --device <UDID> /Volumes/BOKKICamWork/dd/Build/Products/Debug-iphoneos/ShotGuide.app
xcrun devicectl device process launch --device <UDID> --terminate-existing com.taption.shotguide -- <앱 인자>   # 앱 인자 앞 `--` 필수
sleep 6; xcrun devicectl device capture screenshot --device <UDID> --destination $O/<이름>.png   # --output 아님, .png 필수
rmdir $L
```
- 결제 화면 상태: `-ShotGuideAccess notStarted|trial|expired|unlocked` (Debug 전용). 프로브·테스트 실행에는 보통 `unlocked`.
- 단위 테스트: `Scripts/run_device_unit_tests.sh <UDID> [-only-testing:ShotGuideTests/<Class>/<test>]`(카메라 제한 호스트, 일부 테스트는 사진 앱에 테스트 영상을 저장 — 테스트 중 다른 카메라 앱 금지).
- 프로브 인자·로그 읽기는 `docs/development-validation.md`. 9 MB 넘는 로그는 `-ShotGuideUITestLogTail`.
- 이미지는 Read 도구로 직접 확인하고, 확인한 것과 못 한 것을 구분해 보고한다.

## 끝
스크린샷 등 남길 것은 scratchpad로 복사 → `rm -rf $O` → 잠금 해제 확인. 이미지는 다른 세션이 쓸 수 있으니 detach하지 않는다. detach가 필요하면 `hdiutil detach`만(`-force` 금지), 막으면 `lsof /Volumes/BOKKICamWork`로 잡은 프로세스를 사용자에게 보고하고 사용자가 이 채팅에서 직접 지시할 때만 종료한다.
