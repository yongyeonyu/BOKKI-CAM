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
| 2 | D8 앱 안 고지 화면 | **수정**(About, 4-1절) |
| 3 | 위치 태그 | **수정**(끌 수 있음, 4-1절) |
| 4 | HUD 지도 타일 선언 | **수정**(앱 안 선언). App Store Connect 입력은 남음 |
| 5 | 지원 사이트·개인정보 처리방침 게시본이 옛 이름과 옛 내용 | 미착수 |
| 6 | iPhone 18 Pro Max | 4-3절: 영상 시작 0.1초 검은 화면, Multi Photo `missingJob` 두 건은 고침. 알려진 문제(4K Horizon 저장 해상도, 낮은 비트레이트)는 이번에 보지 않음 |
| 7 | 손으로만 되는 확인: 마이크 거부 촬영(C3), 사진 권한 나중 허용(A3), 처리 중 강제 종료 2회(B1), Merge 메모리(B3) | 미실시 |

## 4. 높음

- D2 망원 없는 기종의 Multi Photo: 2렌즈로 열림(4-2절, 실제 기종 미확인). D3: 목록 밖 기종은 30fps까지 허용으로 바뀜. LUT 선택 화면이 fps 제한을 보여 주지 않는 점은 그대로.
- D6 시스템이 녹화를 끝냈는데 화면은 녹화 중: 고침(SYSEND1114, 4-4절). D7 사용자에게 보이는 내부 이름("ShotGuide-…" 파일명, 앨범 "ShotGuide MultiCam", "Diagnostic ID").
- D9 패키지 안 `commitConfiguration()` 30곳에 예외 방어 없음.
- 손상된 `deferred-processing.json` 하나가 백그라운드 처리를 계속 다시 예약함(`DeferredCaptureProcessing+Queue.swift:499`).
- 사진 권한 거부 때 "It will retry" 안내.
- Creator 단일 렌즈 촬영본: 프로브 검증이 "decoded and encoded output PTS do not match one-to-one"로 거부(이번 실행 1회, 원인 미확인). Creator 2회 촬영은 50초 안에 끝나지 않아 판정 못 함.
- Multi Photo 첫 촬영에서 −11819가 다시 발생(자동 재시도로 9장 저장됨).
- 디자인 토큰 점검 실패(릴리스 게이트 G2).
- 확장 타깃(`ShotGuideCaptureExtension`, `ShotGuideControls`)에 개인정보 선언 파일이 없음.
- 로컬 네트워크 권한 문구: 앱 이름을 빼고 고침(4-4절).

## 4-1. 11/14 사용자 결정과 구현 (커밋 `db55bb3` 뒤)

| 결정 | 구현 | 확인 |
|---|---|---|
| 위치 태그: 기본 켜짐, 끌 수 있게 | 설정 패널에 "Location" 구역과 `Location Tagging` 토글. 저장된 선택을 따르고(없으면 켜짐) 실행 때 강제로 켜지 않음. 권한 문구 변경 | iPhone 11 화면 캡처(`build/validation/QAREL1114/settings_location_about.jpg`). 끈 상태로 찍은 사진에 위치가 없는지는 **미확인** |
| HUD 지도: 유지, 수집 안 함 (LISTURL1116, 11/16 결정) | `PrivacyInfo.xcprivacy` 수집 데이터 없음. 지도 타일 요청은 처리방침 본문에 설명 | 파일 형식 검사만. 다음 TestFlight 빌드부터 반영 |
| 법적 고지: 설정 맨 아래 About 한 줄 | `CameraAboutRow` → 버전, 지원 메일, 개인정보 처리방침(앱 안 본문), 오픈소스 고지(`OpenSourceNotices.txt`) | iPhone 11 화면 캡처. 하위 두 화면과 메일 링크는 **미확인** |
| Calibrate with BOKKI Chart: 그대로 둠 | 변경 없음 | 심사에서 지적될 수 있음(사용자 결정) |

지원 사이트 게시본(`site/`, 공개 저장소)은 새 이름·새 메일·새 처리방침으로 고쳐 올렸다(`813249a`). 이 저장소가 실제 지원 URL로 쓰이는 페이지인지는 확인하지 못했다. 처리방침에 AirPods 녹음·화면 녹화 설명은 아직 없다(backlog).
오픈소스 고지에 OpenCV·MapLibre·LUT 출처는 있다. 그 밖에 포함된 제3자 코드가 더 있는지는 점검하지 않았다.

## 4-2. 11/14 두 번째 결정과 구현

| 결정 | 구현 | 확인 |
|---|---|---|
| 망원 없는 기종: Multi Photo를 2렌즈로 열기 (TWOLENS1114) | Multi Photo의 렌즈 목록을 폰에 있는 후면 렌즈로 정한다(초광각+광각이면 그 둘). 세 렌즈 기종은 그대로 | 해당 기종이 없어 iPhone 11 Pro에서 `-ShotGuideUITestHideTelephoto`로 망원을 뺀 채 확인(아래). **실제 2렌즈 기종에서는 미확인** |
| 목록에 없는 기종: 영상 LUT 30fps까지 (UNLISTED1114) | `DeviceFeatureTable`: 목록에 없는 iPhone은 30fps까지 실시간, 실시간 합성은 안 함. iPad 등은 꺼짐 | Mac 테스트 |
| 용량 안내: 확인 버튼 있는 알림창 | 시작 거부·자동 정지 모두 기존 오류 알림창(OK)으로 표시 | 아래 |
| 지원 사이트: 고치고 푸시 | 위 | 푸시 완료 |

iPhone 11 Pro 확인(`build/validation/QAREL1114/two_lens_and_storage_alert.jpg`): 망원을 뺀 Multi Photo가 초광각·광각 두 칸으로 열리고
3회 촬영에 6장 저장(`requested_roles=backUltraWide,backWide`). 광각 칸이 납작하게 잘려 보여 두 칸 배치는 손질이 필요하다.
용량 부족 시작 거부는 OK 버튼이 있는 알림창으로 표시됨.

최종 재검증(모든 변경 포함): Release 빌드 성공(테스트용 인자 없음), Mac 패키지 ShotGuideCameraKit 1,050·CameraContracts 125·
CameraQualityKit 185·CameraLUTKit 84 통과, iPhone 11 Pro 단위 테스트 863 통과·42 건너뜀·실패 0.

## 4-3. iPhone 18 Pro Max (11/14 저녁, 커밋 `3d30233` + Otaru)

| 검사 | 결과 |
|---|---|
| 단위 테스트 전체 | 905 실행, 851 통과, 36 건너뜀, **18 실패**. 실패한 묶음(지도·HUD 12, Multi Camera 회전 4, 카메라 2)만 다시 돌리니 79개 모두 통과 → 첫 실행의 일시적 요인(지도 타일·카메라 점유)으로 본다. 전체를 한 번에 통과한 기록은 아직 없다 |
| Light 영상 렌더 시간 | 4K Glow 2.1ms, Starlight 8갈래 4.0ms (iPhone 11 Pro는 9.2ms, 14.5ms) |
| 모드별 프로브 | Cinematic 2회·Multi Camera 2회·Dual Aspect 2회·Creator 2회 통과 |
| Video, Creator 단일 렌즈 | **실패**: 저장된 영상의 영상 트랙이 0.093~0.1초(약 3프레임) 늦게 시작한다(오디오는 0.0초). 맨 앞이 검은 화면으로 디코드됨. 프로브 문구 "decoded and encoded output PTS do not match one-to-one". iPhone 11 Pro의 Creator 단일 렌즈도 같은 문구 |
| Multi Photo | **실패**: 첫 촬영 합성 저장 단계에서 `missingJob`. 원인 미확인 |

두 건 모두 원인을 찾아 고쳤다(11/14 밤, 미커밋).

- 영상 시작 0.1초 검은 화면 (FIRSTFRAME1114): 직접 쓰는 writer가 영상 시간의 0점을 준비 시점으로 잡았고, 첫 프레임은 약 3프레임 뒤에 도착했다.
  단일 카메라 writer는 이제 첫 영상 프레임을 0점으로 삼는다(`HorizonLockRecorder.startsOnFirstVideoFrame`). 확인: iPhone 18 Video 3회·Creator 단일 3회,
  iPhone 11 Pro Video 3회·Creator 단일 3회 모두 첫 영상 PTS 0.0, 앞쪽 빈 구간 0, 검은 프레임 0, PTS 일치. 4절의 "Creator 단일 렌즈 PTS 불일치"도 같은 원인이었다.
- Multi Photo `missingJob` (ONELENS1114): 이 폰에는 Multi Photo 렌즈가 광각 하나만 선택돼 있었다. 세 렌즈 합성은 렌즈가 셋일 때만 되는데 하나일 때도 요청돼,
  작업이 "blocked"로 멈춘 채 대기열에 "Retrying (0/3)"로 남았고 실행 20초 뒤 정리 작업이 지우면서 프로브가 실패했다. 세 렌즈가 모두 선택됐을 때만
  합성을 요청하도록 고쳤다(`multiPhotoCompositionRequest`). 확인: iPhone 18에서 렌즈 1개 선택 3장 저장 완료, 3개 선택 9장 저장 완료. 이 조건의 자동 테스트는 없다.

Slow Motion·Time-lapse는 두 폰 모두 모드 목록에 없어 건너뜀.

## 4-4. 11/15 정리 (커밋 `c9bfd41` 뒤)

- SYSEND1114 (D6): 시스템이 녹화를 끝내고 영상이 보존되면 서비스가 화면에 알리고, 화면은 평소 정지 절차로 녹화 상태를 벗어난다.
  실패 표시 대신 "Recording was ended by the system. The video is saved to Photos." 알림창(OK)이 뜬다. `AVCaptureMovieFileOutput` 경로(Cinematic 등)에만 해당한다.
  **실제 상황(용량 가득·시스템 중단)은 재현하지 못했다.** 확인한 것은 기존 동작뿐: iPhone 18 Video 2회·Cinematic 2회, iPhone 11 Pro Video 2회 저장, 오류 없음(앱 로그).
- 로컬 네트워크 권한 문구: "BOKKI CAM connects to a colour chart shown on a nearby device to calibrate the camera's colour."
- 확장 타깃 개인정보 선언: 두 확장은 선언이 필요한 API를 쓰지 않는다(소스와 빌드 산출물 확인). 파일을 추가하지 않았다.
- 디자인 토큰 점검: 10/27 기준선보다 68곳 많다(25개 파일, 3주 누적). 출시 직전에 화면 수십 곳을 바꾸게 되어 손대지 않았다.

## 4-5. iPhone 11 Pro (11/15 오후, 빌드 128 코드)

- Creator 두 렌즈 10초 2회: 두 번 모두 저장(각 2개, 프레임 306·307), 오류·늦은 소리 없음.
- Multi Photo 렌즈 1개 3회(합성 요청 없음, 3장), 3개 3회(9장), Merge 5회 연속(합성 5장, 렌더 1.7~2.2초, 메모리 최대 546~588 MB, 앱 유지). 실패·재시도 기록 없음.
- 단위 테스트(SYSEND1114 포함 최신 코드): 전체 906건 실행에서 24건 실패, 원인은 폰의 XCTest 암호 입력 창이 앱을 가린 것. 암호 입력 뒤 그 24건만 재실행해 21 통과·3 건너뜀(기종 미지원)·실패 0. 한 번의 실행으로 전체가 통과한 기록은 아님. `build/validation/UNIT-REL1115-00008030-full2`, `-rerun2`. 실기기 테스트를 시작하면 암호 창이 뜰 수 있으니 시작 직후 폰 화면을 확인한다.
- 로그 `-ShotGuideUITestLogTail`(`-ShotGuideUITestPerformance` 함께 필요). 렌즈 선택 인자 `-camera.multiPhoto.selectedRoles '(backWide)'`.

## 4-6. iPhone 18 Pro Max (11/15 밤, 빌드 128 코드 + TOPFMT1115)

- TOPFMT1115(사용자 제보, 화면 캡처): HEIC 형식 알약이 위로 올라가지 않고 상단 아이콘 줄과 겹침. 원인은 11/14 `b1c5e89`에서 위치 지정(`alignmentGuide`)이 `if` 안으로 들어가 overlay까지 전달되지 않은 것. `if` 밖으로 옮겨 Dynamic Island 왼쪽으로 올라간 것을 iPhone 18 화면 캡처로 확인. iPhone 11(노치)은 같은 코드 경로지만 화면 미확인.
- 단위 테스트 906건: 첫 실행 484건 끝(476 통과·8 건너뜀) 뒤 `testRESOPT1002ParallelExportYieldsToRecordingAndRecovers`에서 멈춤(두 번 재현). 원인은 테스트가 옛 동작(녹화 시작 시 내보내기 취소)을 기대한 것. QUEUEHOLD1102 이후 내보내기는 녹화 중 멈췄다가 이어서 하므로 녹화를 켠 채 기다리던 테스트가 끝나지 않았다(iPhone 11은 병렬 내보내기가 허용되지 않아 건너뜀). 테스트를 지금 동작(녹화 중 멈춤 → 끝난 뒤 완료)에 맞춤: 재실행 통과, 멈춤 0.94초 뒤 재개 기록.
- 나머지 421건: 402 통과·18 건너뜀·1 실패(`testRESTART1020StopToNextTakeAcceptedTiming`, "endedBySystem"). 재실행 통과(iPhone 11도 첫 실행 실패·재실행 통과). `build/validation/UNIT-REL1115-00008160`, `-rest`, `-rerun2`. 암호 입력 창은 뜨지 않음.
- Multi Photo 렌즈 1개 3회: 3장, 대기열 0, 실패 없음. 세 렌즈 + Merge 3회: 한 번에 광각·초광각·합친 사진 3장씩 9장, 대기열 0, 실패 없음. 결과는 앱 `Documents/PERF1011A1/<run>/measurements.json`.
- `-ShotGuideUITestLogTail`은 실행 시점의 로그를 한 번 저장한다. 프로브와 함께 주면 프로브가 돌지 않았다. 프로브가 끝난 뒤 따로 실행해 로그를 받는다.

## 4-7. 실행 성능 최적화 APPOPT1116 (11/16, iPhone 11 Pro, 브랜치 `claude/app-optimize-9d83fe`)

- 찾은 것:
  - 실행 20초 뒤 도는 저장 공간 정리가 iPhone 11에서 CPU 코어 1개를 약 2분 동안 100% 썼다. 촬영하지 않고 미리보기만 켜 둔 상태에서도 그랬다.
  - 원인은 남은 파일 27개마다 진행 중 저널 2개(합계 약 340만 자)를 Swift `String.contains`로 훑은 것이다. 이 함수는 유니코드 정규화 비교라 느리다.
  - 측정값:
    - 정리 단계: 107,539 ms
    - 프로브 자체 집계 스캔: 32,360 ms
- 고친 것 (`bb5e97f`, `ee06382`):
  - 저널을 바이트로 한 번 바꾸고 `memmem`으로 찾는 `JournalTextIndex`를 추가했다. 이름이 ASCII가 아니면 원래 비교를 쓴다.
  - 진단 로그 회전은 32 MB 전체를 두 번 복사하던 방식을 바꿔, 남길 뒤쪽 16 MB만 읽는다.
  - 정리 판단은 그대로다(항목 27, 삭제 대상 27, 삭제 0 바이트: 전후 동일). 화면과 동작은 바꾸지 않았다.
- 측정: Release + `SHOTGUIDE_RECORDING_ACCEPTANCE` 빌드를 `devicectl`로 실행했다.
  - 프로브 `-ShotGuideUITestLitePreview`(120초), `-ShotGuideUITestPerformance`(IP11OPT001 전체 매트릭스), `-ShotGuideUITestLogTail`을 썼다.
  - 결과 폴더는 `/Volumes/BOKKIOptWork/runs/<태그>-00008030-001628201AD2802E/`다(외장 디스크 번들 `/Volumes/외장형HDD/BOKKIOpt/BOKKIOptWork-hfs.sparsebundle`).
  - base는 `136b521`(빌드 129 코드), after는 `bb5e97f`다.

| 지표 (iPhone 11 Pro) | 전 | 후 | 결과 |
|---|---|---|---|
| 사진 미리보기 120초 CPU | 120.3 CPU초 (코어 1.00 내내) | 8.6 CPU초 (0.06–0.13) | `base-…/lite-photo.json` → `opt1-…/lite-photo.json` |
| 영상 미리보기 120초 CPU | 91.7 CPU초 (94초까지 1.0) | 19.3 CPU초 (0.15–0.19) | `base-…/lite-video.json` → `opt1-…/lite-video.json` |
| 실행→미리보기 (사진/영상) | 2140 / 1645 ms | 1926 / 1765 ms | 같은 파일. 실행마다 1.6–2.1초로 흔들려 변화 없음으로 본다 |
| 메모리 최고 (사진/영상) | 108 / 132 MB | 107 / 129 MB | 같은 파일 |
| 발열 상태 (120초) | 0 → 0 | 0 → 0 | 같은 파일 |
| 화면 갱신 간격 p95 | 16.69 ms | 16.69 ms | 같은 파일 |
| 정리 스캔 중 남은 파일 확인 | 107,539 ms | 387–390 ms | `diag-…/log-tail.jsonl` → `opt1-…/log-tail.jsonl` (`storage_cleanup_scan_timing`) |
| 프로브 정리 집계 스캔 | 32,360 ms | 152–155 ms | 같은 파일 |
| 모드 전환 그래프 준비 ×20 (중앙값/최대) | 미측정 (중단) | 623 / 1245 ms | `basem-…/matrix.json` → `opt1m-…/matrix.json` |
| 렌즈 전환 ×20 (중앙값/최대) | 미측정 (중단) | 524 / 598 ms | 같은 |
| 사진→사진 앱 저장 ×10 (중앙값/최대) | 미측정 (중단) | 866 / 1565 ms | 같은 |
| 녹화 시작 ×5 (중앙값/최대) | 미측정 (중단) | 351 / 470 ms | 같은 |
| 녹화 정지→원본 저장 ×5 (중앙값/최대) | 미측정 (중단) | 1145 / 1237 ms | 같은 |
| 매트릭스 첫 미리보기 / LUT 준비 | 미측정 (중단) | 1975 / 1982 ms | 같은 |
| 매트릭스 미리보기 60초 CPU (2회) | 미측정 (중단) | 9.3 / 31.1 CPU초 | 같은 |

- 건드리지 않은 것과 이유:
  - `HorizonLeveling`의 `CIContext` 공유: 호스트 벤치에서 차이가 잡음 범위였다(새로 만들 때 331–357 ms, 공유할 때 344–551 ms). 패치는 넣지 않았다.
  - 코드 리뷰 1111 §D의 나머지 후보: 측정으로 이득을 확인하지 못했거나, 다른 세션이 수정 중인 파일(녹화 세션·LUT·듀얼 처리·`ShotGuideCameraView` 등)에 있다.
  - 실행→미리보기 시간: 이번 수정과 무관하고 흔들림이 커서 손대지 않았다.
- 남은 것:
  - 매트릭스 '전' 열: 수정 전(base) 매트릭스 실행을 사용자 요청으로 중단해 비어 있다. 같은 명령으로 `136b521` 빌드를 다시 돌리면 채울 수 있다. 미리보기 CPU 차이는 위 120초 측정으로 확인했다.
  - iPhone 18 Pro Max 측정: 사용자 요청으로 생략(11/16).
  - 단위 테스트 실기기 실행: 다른 세션의 빌드 일시 중지 뒤로 미뤘다. 대상은 아래와 같다.
    - 새 테스트: `JournalTextIndexTests`, `CameraDiagnosticsRotationTests`
    - 기존 테스트: STORCLR1104·AUDIT1113 정리·입양 테스트, 진단 JSONL 테스트
  - 정리가 실행마다 27개를 "삭제 대상"으로 판정하고도 0 바이트를 지우는 이유를 확인해야 한다. 이번 변경 전에도 같았다.

## 5. 결정이 필요한 것

위치 태그 기본값, 지도 타일 선언 또는 제거, 앱 안 법적 고지 화면, BOKKI Chart 보정 메뉴를 첫 버전에 둘지, 가격 구조,
망원 없는 기종 지원 범위, 영상 Light를 켠 촬영의 손떨림 보정 고정.

## 6. 테스트 폰에 남은 것

- iPhone 11 Pro에는 지금 Debug 테스트 빌드가 깔려 있다(단위 테스트가 마지막에 설치).
- 사진 앱에 오늘 프로브가 저장한 테스트 사진·영상이 수십 개 있다. 앱 문서 폴더에 `PERF1011A1` 등 프로브 결과 폴더가 있다(Debug 전용).
