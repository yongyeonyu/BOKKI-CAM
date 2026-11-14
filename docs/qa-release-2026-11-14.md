# 출시 전 QA 점검 (QAREL1114, 2026-11-14)

판정: **아직 출시 불가.** 자동으로 돌릴 수 있는 검사는 통과했지만, 출시를 막는 항목이 남아 있고 iPhone 18 Pro Max와 손으로 하는 확인이 비어 있다.
이전 점검은 [audit-2026-11-13.md](audit-2026-11-13.md), 남은 작업 전체는 [backlog.md](backlog.md).

## 1. 이번에 돌린 것

| 검사 | 결과 | 근거 |
|---|---|---|
| Mac 패키지 테스트 7개 패키지 | 1,528 통과, 실패 0, 건너뜀 16 | `swift test --package-path <패키지> --jobs 4 --disable-sandbox` |
| iPhone 11 Pro 단위 테스트 전체 | 905 실행, 863 통과, 42 건너뜀, 실패 0 (수정 뒤 재실행) | `Scripts/run_device_unit_tests.sh 00008030-001628201AD2802E` |
| Release 빌드 | **실패 → 수정 → 성공** (1.0.3 빌드 126, dSYM 생성) | 2절 |
| Release 빌드 iPhone 11 실행 | 실행·미리보기 정상, 26초 뒤에도 실행 중, 테스트용 실행 인자 무시됨 | `build/validation/QAREL1114/release_smoke.jpg` |
| 모드별 프로브 (iPhone 11, Debug) | 사진 3장·인물 6장·Multi Photo 9장·Multi Camera 2회·Dual Aspect 2회 통과. **Video 1회 실패**(2절), Creator 단일 렌즈 검증 실패, Creator 미완료 | `build/validation/QAREL1114/mode-matrix-ip11.jsonl` |
| 패키지 경계 점검 | 통과 | `Scripts/audit_camera_package_boundaries.sh` |
| 디자인 토큰 점검 | **실패**: 고정 글자 크기 +16, 모서리 값 +10, 색 직접 지정 +15 (기준선 대비) | `Scripts/audit_design_tokens.sh` |
| 권한 문구·개인정보 선언·수출 규정 키 | 있음. 문제는 4절 | `ShotGuide/Info.plist`, `PrivacyInfo.xcprivacy` |
| LUT 이름 | 화면 이름에 중국 도시 없음(`hong_kong_*` 파일은 Tokyo·Hanoi로 표시) | `CameraLUTPresets.swift` |

돌리지 않은 것: iPhone 18 Pro Max 전부, UI 자동화, 손으로 하는 확인, 장시간·발열, TestFlight 업로드.

## 2. 이번에 찾아 고친 것 (커밋 전)

| 항목 | 내용 | 확인 |
|---|---|---|
| RELBUILD1114 | Release 빌드가 `LongRunPhotoReadback`를 찾지 못해 실패. 11/12 파일 분리(`e864a60`) 때 테스트 빌드 전용 타입을 쓰는 함수가 조건 밖으로 나갔다. TestFlight 126 이후의 코드는 출시용으로 빌드된 적이 없었다. | Release 빌드 성공, 기기 실행 |
| LATEAUDIO1114 | 실행 후 첫 Video 촬영에서 소리가 0.48초 늦게 시작되면 저장 검증이 영상을 거부해 "Capture failed"를 띄웠다(iPhone 11 Pro, 4032×3024 30fps, 오늘 2회). 소리가 1.5초까지 늦게 시작해도 저장하고 `recording_audio_started_late`를 남긴다. | Mac 테스트 추가·통과. 수정 뒤 기기 6회 촬영은 모두 정상이었으나 늦은 소리가 다시 나오지 않아 **수정 경로는 기기에서 못 봄** |

| STORAGE1114 (D1) | 남은 공간 500MB 미만이면 녹화를 시작하지 않고, 녹화 중 200MB 아래로 내려가면 멈추고 저장한다(2초마다 확인). 규칙은 `RecordingStoragePolicy`. | Mac 테스트 5개. iPhone 11 Pro에서 `-camera.storage.simulatedFreeBytes`로 흉내: 시작 거부(`recording_start_rejected reason=storage_low`), 6.5초에 정지 후 6.7초 영상 저장(`recording_stopped_storage_low` → `video_originals_saved`). **안내 문구가 화면에 뜬 장면은 캡처하지 못함**(2초 알림). 실제로 가득 찬 폰에서는 미확인 |
| 화면 문구 | 출력 크기 표시의 개발용 문구("Estimated output · … · Crop unknown", "Output Pending · … readback" 등 20곳)를 "Output · 3024 × 4032", "Output · Preparing"으로 | 빌드만. 화면 캡처 미확인 |
| 내부 이름 (D7 일부) | 앨범 "ShotGuide MultiCam" → "BOKKI CAM"(옛 앨범이 있으면 계속 사용), 오류의 "Diagnostic ID" → "Support code" | 빌드만 |

D7에서 남긴 것: 사진 파일명 `ShotGuide-…`는 중복 저장 방지·복구가 이 이름으로 기존 사진을 찾기 때문에 바꾸지 않았다. iCloud 로그 폴더 `ShotGuideLogs`도 그대로다.

수정 뒤 재검증: Release 빌드 성공(흉내용 키는 Release 바이너리에 없음), ShotGuideCameraKit 1,049·CameraQualityKit 185 통과,
iPhone 11 Pro 단위 테스트 863 통과·실패 0.

LATEAUDIO1114에서 남은 것: 소리가 늦게 시작되는 원인(녹화 시작 때 세션 재구성으로 보임)은 고치지 않았다. 그 촬영은 앞 0.5초가 무음이다. Multi Camera 쪽 검증은 그대로 엄격하다.

## 3. 출시를 막는 것 (남음)

| # | 항목 | 상태 |
|---|---|---|
| 1 | D1 저장 공간 확인 | **수정(STORAGE1114)**. 남은 것: 실제로 가득 찬 폰, Multi Camera·타임랩스에서 정지 후 저장, 알림이 2초뿐인 점 |
| 2 | D8 앱 안에 오픈소스 고지·개인정보 처리방침·지원 화면 없음 | 미착수 (화면 추가는 UIMIN1017A에 따라 결정 필요) |
| 3 | 위치 태그가 실행할 때마다 켜짐, 권한 문구는 "켰을 때" (심사 5.1.1 위험) | 결정 필요 |
| 4 | HUD 지도가 타일 좌표를 외부 서버(`tiles.openfreemap.org`)로 보냄, 개인정보 선언에 없음 | 결정 필요 |
| 5 | 지원 사이트·개인정보 처리방침 게시본이 옛 이름과 옛 내용 | 미착수 |
| 6 | iPhone 18 Pro Max: 11/13 이후 수정 전부 미검증. 알려진 문제(4K Horizon 저장 해상도 1230×922, 낮은 비트레이트, 사진 크기 불일치) 미해결 | 미검증 |
| 7 | 손으로만 되는 확인: 마이크 거부 촬영(C3), 사진 권한 나중 허용(A3), 처리 중 강제 종료 2회(B1), Merge 메모리(B3) | 미실시 |

## 4. 높음

- D2 망원 없는 기종에서 Multi Photo 전체가 숨겨짐. D3 동영상 LUT 제한이 기종별로 뒤집혀 있고 목록에 없는 기종은 꺼짐.
- D6 시스템이 녹화를 끝냈는데 화면은 녹화 중. D7 사용자에게 보이는 내부 이름("ShotGuide-…" 파일명, 앨범 "ShotGuide MultiCam", "Diagnostic ID").
- D9 패키지 안 `commitConfiguration()` 30곳에 예외 방어 없음.
- 손상된 `deferred-processing.json` 하나가 백그라운드 처리를 계속 다시 예약함(`DeferredCaptureProcessing+Queue.swift:499`).
- 사진 권한 거부 때 "It will retry" 안내.
- Creator 단일 렌즈 촬영본: 프로브 검증이 "decoded and encoded output PTS do not match one-to-one"로 거부(이번 실행 1회, 원인 미확인). Creator 2회 촬영은 50초 안에 끝나지 않아 판정 못 함.
- Multi Photo 첫 촬영에서 −11819가 다시 발생(자동 재시도로 9장 저장됨).
- 디자인 토큰 점검 실패(릴리스 게이트 G2).
- 확장 타깃(`ShotGuideCaptureExtension`, `ShotGuideControls`)에 개인정보 선언 파일이 없음.
- 로컬 네트워크 권한 문구가 미출시 앱(BOKKI Chart)을 가리킴.

## 5. 결정이 필요한 것

위치 태그 기본값, 지도 타일 선언 또는 제거, 앱 안 법적 고지 화면, BOKKI Chart 보정 메뉴를 첫 버전에 둘지, 가격 구조,
망원 없는 기종 지원 범위, 영상 Light를 켠 촬영의 손떨림 보정 고정.

## 6. 테스트 폰에 남은 것

- iPhone 11 Pro에는 지금 Debug 테스트 빌드가 깔려 있다(단위 테스트가 마지막에 설치).
- 사진 앱에 오늘 프로브가 저장한 테스트 사진·영상이 수십 개 있다. 앱 문서 폴더에 `PERF1011A1` 등 프로브 결과 폴더가 있다(Debug 전용).
