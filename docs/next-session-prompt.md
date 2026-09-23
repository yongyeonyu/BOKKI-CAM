# 다음 채팅 이어가기 프롬프트 · 2026-09-23

아래 문장을 새 채팅에 그대로 보내면 됩니다.

> `/Users/u_mo_c/Documents/taption cam`의 ShotGuide 작업을 이어가 주세요. 먼저 `AGENTS.md` 지침, `temp.md`의 미완료 ID, `test.md`의 실제 검증 기록, `docs/camera-package-architecture.md`와 `docs/development-validation.md`의 최신 상단 섹션을 읽고 `git status -sb`, `git log -1`, App Store Connect의 1.0.0 (90921) 상태를 확인해 주세요. 이전 대화나 큰 로그 전체를 다시 읽지 말고 필요한 ID와 artifact만 찾으세요. 현재 우선순위는 iPhone 18 Pro Max/iOS 27.2에서 `ORTRAN9231` 세로→가로→세로 및 재실행 후 뷰포트/실제 장면, `ORIMAP9231` Creator·MultiCam PiP의 양쪽 센서 방향, `HZHOLD9231` 수평고정과 저장 MOV 방향/오디오, `HZBLK92301` 4224×3024/60fps 렌더 실패 및 자동 복귀를 각각 실제 입력과 저장 결과로 확인하는 것입니다. Color `COLGRY9231`, Spatial Video `SPCRSH9231`, Portrait 전환 `PTFLSH9231`도 열려 있습니다. 빌드·설치나 이전 기기 로그만으로 기능 통과를 주장하지 마세요. 변경이 필요하면 원인을 로그와 코드로 대조하고, 해당 ID의 원인·해결·검증 기준을 `temp.md`에 갱신한 뒤 구현해 주세요. 통과 증거가 생긴 ID만 `temp.md`에서 지우고 `test.md`에 실행 명령·기기·결과·artifact를 남겨 주세요. 임시 브랜치 없이 main의 다른 변경을 보존하고, Xcode 작업은 `/Users/u_mo_c/Documents/taption studio/ios/Scripts/build_lock.sh`를 사용하세요. TestFlight는 `ShotGuide Internal`의 빌드 목록과 테스터 화면 노출까지 readback해야 합니다.

## 근거의 위치

- 작업 전용 빌드·실기기 로그: `build/validation/ORIMAP9231/`, `build/validation/HZBLK92301/`, `build/validation/TFREL92301/`
- 사용자가 제공한 수평고정 녹화: `/Users/u_mo_c/Downloads/ScreenRecording_09-23-2026 11-57-45_1.MP4`
- 사용자가 제공한 회전 녹화: `/Users/u_mo_c/Downloads/ScreenRecording_09-23-2026 12-37-26_1.MP4`
- iPhone 18 Pro Max CoreDevice UDID: `00008160-000E195A1140000A`
- ASC 앱: `6804921457`; `ShotGuide Internal` 그룹: `6a07ae25-4122-4f8d-b215-16874a39683b`
- 90921 업로드/처리/API 그룹 연결은 완료됐습니다. Chrome ASC 로그인 후 그룹의 빌드 탭과 테스터 화면에서 90921 노출을 직접 확인하는 `TFREL92301` 게이트가 남아 있습니다. `build/validation/TFREL92301/asc-readback.txt`와 `test.md`를 먼저 확인하세요.
