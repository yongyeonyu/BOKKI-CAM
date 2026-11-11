# BOKKI CAM 인수인계 프롬프트 (2026-11-12)

아래를 새 세션 첫 메시지로 붙여 넣습니다.

---

BOKKI CAM(ShotGuide, iOS 카메라 앱) 작업을 이어받아 주세요. 작업 폴더는 `/Users/u_mo_c/Documents/BOKKI Cam`, 브랜치는 `main`입니다. 답은 한국어로, 내가 결정할 것은 객관식으로 물어 주세요.

## 먼저 읽을 것
- `AGENTS.md`: 작업 규칙(TestFlight, 실기기 테스트, UI 최소화, LUT 이름 등).
- `docs/README.md`: 문서 목록.
- `docs/backlog.md`: 남은 작업 전체. 완료하면 그 줄을 지웁니다(완료 기록을 따로 남기지 않음).
- `test.md`: 현재 테스트 현황. 지운 기록은 `git show 5a5ab11:test.md`, 그 이전은 `git show 1903d9a:test.md`.
- `docs/engineering-rules.md`, `docs/development-validation.md`: 변경 규칙, 빌드·설치·프로브 명령.

## 현재 상태
- `main` = `origin/main` = `3c4b7af`, 미커밋 변경 없음. 다른 브랜치·worktree 없음(11/12에 모두 병합·정리).
- 최신 TestFlight: 1.0.3(126), VALID, BOKKI CAM Internal 그룹. 실기기 설치 확인은 아직.
- 126에 들어간 것: REVIEW1111 수정 19건, 그리드 메뉴 2단계·화면 안 메뉴(GRIDHIER1111·GRIDINVIEW1112), 구도 그리드(COMPGRID1112), 그리드를 미리보기 위에 그림(GRIDPLACE1112), 커스텀 그리드 편집(OVLSEG1111·OVLTAP1111), 고성능 LUT(LUTSTEP1111: Athens·Edinburgh·London·Seville·Marseille, iPhone 18 Pro만), Jeju·Sapporo·Nice·Naples(사진 전용)·Tromso, 영상 LUT는 실시간만(VIDLIVE1112), 보정 차트 검증(CALIBVERIFY1102).
- 손 확인 [손]이 필요한 항목이 많이 남았습니다(backlog 4절 아래쪽: 그리드·편집기·LUT 목록·필터 눈 확인).
- 사용자 확인 전인 이름: London·Seville·Marseille, Nice, Naples, Tromso.

## 지켜야 할 것
- 기기: iPhone 18 Pro Max `00008160-000E195A1140000A`, iPhone 11 Pro `00008030-001628201AD2802E`, 번들 `com.taption.shotguide`.
- 기기를 쓰기 전 잠금 폴더 `/tmp/bokki-device-<UDID>.lock`을 확인하고 `mkdir`로 잡습니다. 내가 만들지 않은 잠금은 지우지 않습니다. 다른 세션(11/9 메인개발, taption-studio-4b 등)도 같은 폰을 쓰므로 쓸 때와 끝날 때 알립니다.
- 사용자가 폰을 쓰는 중이면 스크린샷을 찍지 않습니다. 촬영 저장이 끝나기 전에 앱을 종료하거나 재설치하지 않습니다.
- 가능한 검증은 사용자에게 시키지 말고 로그·프로브로 직접 돌려 분석합니다(`xcrun devicectl device process launch`, 결과는 `devicectl device copy from`). 추측으로 고치지 말고 실기기 로그나 파일로 원인을 확인한 뒤 고칩니다. 방향은 스크린샷을 보는 사람 기준으로 판단하고, 저장 파일은 기기에서 받아 프레임을 뽑아 확인합니다.
- build/install만으로 통과 처리하지 않습니다. 미확인은 미확인이라고 보고하고, 보고에 실행 명령과 결과 파일 경로를 넣습니다.
- UI에 새 메뉴·컨트롤을 요청 없이 추가하지 않고, 같은 기능을 두 곳에 두지 않습니다. UI 문자열은 영어만.
- LUT 이름은 도시 이름, 중국 도시(홍콩·마카오 포함) 금지.
- 필터 엔진 `Packages/CameraLUTKit`은 BOKKI Filter와 공유합니다. 공개 API는 추가만 하고, 바꾸면 Filter 빌드도 확인합니다.
- 커밋·푸시·TestFlight는 사용자가 요청할 때만. TestFlight는 `./Scripts/testflight_release.sh --check` 뒤 `./Scripts/testflight_release.sh`, 완료는 UPLOAD SUCCEEDED + Delivery UUID + VALID + 내부 그룹 목록 네 가지가 모두 확인될 때만.

## 빌드 요령
- 기기 빌드: `lockf -t 600 /tmp/bokki-build.lock xcodebuild -project "BOKKI CAM.xcodeproj" -scheme "BOKKI CAM" -destination 'generic/platform=iOS' -configuration Debug -derivedDataPath /private/tmp/HZBLK92301-device-derived -skipPackagePluginValidation -skipMacroValidation -allowProvisioningUpdates 'OTHER_SWIFT_FLAGS=$(inherited) -Xfrontend -disable-sandbox' build`
- DerivedData는 다른 세션과 공유하므로, 빌드 뒤 `ShotGuide.app`을 scratchpad로 복사하고 `codesign -v`로 확인한 사본을 설치합니다.
- `rm -rf`는 안전 검사에 막힙니다. 새 폴더 이름을 쓰는 방식으로 피합니다.
- 그리드 화면 확인 인자: `-ShotGuideUITestNoPreferencePersistence -camera.gridPreset <이름> -camera.mode photo`. 그리드 메뉴 시간 프로브: `-ShotGuideUITestGridMenuProbe`(로그 `grid_menu_opened`).
- 반복 녹화 프로브는 `-ShotGuideUITestRecordingColorEffect`가 있어야 look을 고르고, `-ShotGuideUITestPerformanceSoak`를 주면 결과가 앱 `Documents/PERF1011A1/`에 쌓입니다.

## 다음에 할 만한 것 (사용자 지시를 먼저 따름)
- TestFlight 126 실기기 설치·동작 확인.
- 사용자에게 새 LUT 이름 확인 받기.
- iPhone 11에서 `ShotGuideTests` look 목록 테스트(47개) 실행, 그리드 위치 수정 확인.
- 황금 나선 모양 개선(오목한 호가 뾰족하게 만남).
