# 테스트 현황

통과한 기록은 지웠습니다. 이력은 `git show 1903d9a:test.md`로 봅니다. 남은 검증은 [docs/backlog.md](docs/backlog.md)에 있습니다.

현재 실패하는 패키지 테스트는 없습니다. 명령은 [docs/development-validation.md](docs/development-validation.md)의 "패키지 테스트 전체"입니다.

`CameraEngineKit`, `CameraPreviewKit`은 테스트가 0건입니다. iOS 전용 `ShotGuideTests`와 UI 테스트는 돌리지 않았습니다.

## 2026-11-12 TestFlight 126

- TestFlight 1.0.3(126): `./Scripts/testflight_release.sh --check`(13개 통과) → `./Scripts/testflight_release.sh`. UPLOAD SUCCEEDED, Delivery UUID `9340c313-581a-4d4f-93c9-739dcf100a32`, `processingState=VALID`, BOKKI CAM Internal 목록에 126. 기록 `build/testflight/20261111T160147Z/verification.json`, 로그 `/private/tmp/SG2801-devlogs/TF-126.log`. 커밋 `4995a66`(내용), `8ca1980`(CALIB1102·CALIBVERIFY1102 병합), `9be382d`(빌드 번호).
- 125 이후 포함: REVIEW1111, 그리드 메뉴(GRIDHIER1111·GRIDINVIEW1112), 구도 그리드(COMPGRID1112), 그리드 위치(GRIDPLACE1112), 커스텀 그리드 편집(OVLSEG1111·OVLTAP1111), 고성능 LUT(LUTSTEP1111)와 Jeju·Sapporo·Nice·Naples·Tromso, 영상 LUT 실시간 전용(VIDLIVE1112), 보정 차트 검증(CALIBVERIFY1102).
- 미확인: TestFlight 126 설치 후 실기기 동작, 위 항목들의 손 확인(backlog [손]).

## 2026-11-11 TestFlight 125

- TestFlight 1.0.3(125): `./Scripts/testflight_release.sh --check`(13개 통과) → `./Scripts/testflight_release.sh`. UPLOAD SUCCEEDED, Delivery UUID `9838457f-7da0-414c-bbf1-195c4939ab03`, `processingState=VALID`, BOKKI CAM Internal 목록에 125. 기록 `build/testflight/20261111T015106Z/verification.json`, 로그 `/private/tmp/SG2801-devlogs/TF-125.log`. 커밋 `34cd9c2`(내용), `ed1066e`(빌드 번호).
- 124 이후 포함: TLHANG1111(간격 촬영 저장 멈춤 수정), IP18NIGHT1111 계측·프로브 변경. TestFlight 바이너리에는 프로브가 없습니다.
- 미확인: TestFlight 125 설치 후 실기기 동작, AirPods 착용 경로.

## 2026-11-11 IP18NIGHT1111 iPhone 18 Pro Max 밤샘 자동 테스트

- 명령: `python3 -I scratchpad/ip18night.py <a|rb|c|d|e|f> /private/tmp/HZBLK92301-device-derived/Build/Products/Debug-iphoneos/ShotGuide.app` (devicectl 실행, 측정 파일이 completed/failed가 된 뒤에만 앱 종료). 결과 `/private/tmp/SG2801-devlogs/ip18night1111/`(`results.jsonl`, 항목별 `.json`·`.jsonl`, `driver.log`). 빌드 로그 `/private/tmp/SG2801-devlogs/IP18NIGHT1111*-build.log`. 빌드 기준 HEAD `5df0d17` + 아래 계측 변경(미커밋).
- 밤이라 방이 어두움(ISO 5280, 야간 장면 모드). 저장본 프레임으로 방향을 판정할 수 없어 방향은 미확인. 여유 공간 68→35.7 GB(사진 앱에 테스트 영상 누적).
- 첫 시도 a 배치의 일부 로그가 0바이트(앱이 쓰는 중에 복사). 드라이버를 앱 종료 뒤 복사·재시도로 고쳐 rb 배치로 다시 측정.

| 항목 | 결과 |
|---|---|
| 포맷 인자(FMTARG1110) | 1080p30 16:9 1920×1080 303프레임/10초, 4K60 16:9 608, 1080p240 2429, 4K120 1201, 1080p30 4:3 1080×1440 154/5초. 모두 요청대로 |
| 화면비 16:9 재설치 직후 ×2 | 2/2 적용(1920×1080) |
| 공유 센서 Dual Aspect 손전등(TORCHDA1109) | 저장된 세로 칸이 전면이라 첫 실행은 "Torch unavailable"(전면은 손전등 없음, 정상). 프로브가 후면 광각을 쓰게 고친 뒤 통과: 제자리·Video·재진입·재시작 모두 LED 켜짐(`t01-torch-da-back`) |
| Dual Aspect 렌즈 프로브 | `dual_aspect_focus_exposure_applied` 기록, 9:16 1080×1920 298프레임·16:9 1920×1080 299프레임 |
| 인자 없는 첫 실행 ×2 | 저장 모드가 Photo라 Dual Aspect 검은 칸 시험에 해당 없음. 미리보기 정상 |
| Multi Camera 8초 | 통과, 정지→원본 1.0초 |
| Multi Camera + Horizon | 프로브가 PiP 합성을 요구해 실패하던 것. 앱은 설계대로(LITE1103·FINISH1105) 수평 보정본만 저장. 프로브 기준 수정(MCHZPIP1111) 뒤 통과(`f01`). 오디오 1ch→2ch 보정본 쓰기 확인 |
| Multi Camera 4K60 실시간 | 60 요청이 `frame_rate_fallback`으로 30 fps 적용, 1803프레임/60초 |
| Multi Camera HUD 실시간 5분 | 통과, 9001프레임, 정지→전부 저장 7.4초, 발열 nominal |
| Multi Camera HUD 실시간 10분 Release(+`SHOTGUIDE_RECORDING_ACCEPTANCE`, `/private/tmp/rel-ip18-dd`) | 통과, 18002프레임, 정지→원본 10.1초·전부 22.6초, 끝까지 nominal(11/8 빌드 123은 4.94·14.33초, fair) |
| Multi Camera 원본만 60초 | 통과 |
| Horizon 4K 60초 LUT 없음/Berlin | 통과, 저장본 1230×922(backlog 그대로) |
| Action 4K / Action+Berlin | 통과. Action은 cinematicExtended(1920×1440, degraded), Berlin과 함께면 손떨림 off(11/8 결정대로) |
| 4K60 16:9 Berlin | 실시간 LUT로 저장(파생본 없음), 3606프레임/60초 |
| Seoul 4K | 마무리 질문에 "예"로 답하면 `lut_export_source_quality` 기록(목표=원본 1.33 Mbps). 전에 없던 이유는 프로브가 "아니오"로 답했기 때문 |
| 사진 10장 ×3 | `photo_settings_prepared` 기록, 첫 장 1.3초. 하지만 검증 실패: 원본 8064×6048, PHAsset 4032×3024(PHOTODIM1111) |
| Video 3초 ×3 | 3/3 -11832(사진 앱 사본 열기). 20·60초는 통과 |
| 간격 촬영 1초 ×4 | **4/4 멈춤(TLHANG1111)**. 기록기는 11프레임을 정상 완료, 이어지는 4:3 자르기 내보내기가 `video_aspect_crop_export_paused_for_capture`에서 영원히 대기. 원인: 자르기가 `stopRecording()` 안에서 돌고 내보내기 일시정지 조건 `isRecording`이 아직 true. 아래 수정 뒤 2/2 저장 |

- **TLHANG1111 수정(사용자 결정: 자르기만 일시정지 제외)**: `CompositedVideoWriter.export`·`exportKeepingSourceQuality`에 `holdsForCapture`(기본 true)를 두고, 화면비 자르기만 false로 부릅니다. false인 내보내기는 일시정지 대상 수에도 들어가지 않습니다. 다른 내보내기(PiP·LUT 등)는 그대로 촬영 중 멈춥니다. 단위 테스트 `testNonHoldingExportFinishesWhileGatedAndIsNotPausable` 추가. iPhone 18 확인(`g01`, `g02`): 정지→자르기 87 ms(`video_aspect_crop_applied` 1080×1440), `timelapse_recording_finished` 11프레임, 사진 앱 저장, 프로브 completed. 같은 배치의 4:3 일반 영상(`g03`)은 저장 뒤 앱이 배경으로 가서(`capture_session_interrupted reason=1`, 사용자 기상 시간) 사진 앱 검증이 끝나지 않음 — 수정과 무관(자르기 경로를 타지 않는 촬영), 판정 무효.
- 이번에 넣은 계측·프로브 변경(앱 동작 변경 없음, 미커밋): 간격 촬영 정지 단계 기록(`timelapse_finish_started`, `timelapse_recording_failed`, 기록기 `trace`), 자르기 내부 내보내기에 진단 연결, 손전등 Dual Aspect 프로브가 후면 광각 사용, Horizon 촬영은 PiP 기대 제외, 사진 크기 불일치 메시지에 값 표시.
- 패키지 테스트: ShotGuideCameraKit 176건, CameraQualityKit 113건(수정 테스트 포함) 통과. BOKKI Filter는 CameraQualityKit을 쓰지 않음(검색 결과 없음).
- 미확인: 저장본 방향(어두움), AirPods 착용 경로, MPCOMP1106 3렌즈(프로브 인자 없음), dualCapture 후면 앞 100 ms 검정.

## 2026-11-10 TestFlight 124

- TestFlight 1.0.3(124): `./Scripts/testflight_release.sh --check`(13개 통과) → `./Scripts/testflight_release.sh`. UPLOAD SUCCEEDED, Delivery UUID `6b227ab3-8f92-470e-9de1-237459882117`, `processingState=VALID`, BOKKI CAM Internal 목록에 124. 기록 `build/testflight/20261110T083745Z/verification.json`, 로그 `/private/tmp/SG2801-devlogs/TF-124.log`. 커밋 `683ede0`(내용), `d74b73c`(빌드 번호).
- 123 이후 포함: TORCHDA1109(Dual Aspect 손전등·AirPods 큐·11/8 방향·손전등), FMTARG1110, BATCH1110, TLAUD1110. TestFlight 바이너리에는 프로브가 없습니다.
- 미확인: iPhone 18 실기기 전체, AirPods 착용 경로. TestFlight 124는 TestFlight 앱에서 설치합니다.

## 2026-11-10 BATCH1110B iPhone 11 배치 2 (`scratchpad/batch1110b.sh`, 결과 `/private/tmp/SG2801-devlogs/batch1110b/`)

- 다른 세션(BOKKI Plan 단위 시험)과 겹쳐 첫 시도는 시작 직후 중단했고(결과 없음), 그쪽 종료 알림 뒤 재실행. 이후 두 세션 모두 `/tmp/bokki-device-<UDID>.lock`을 쓰기로 함.
- **a. 4:3 경로 프로브 탭 간격(hd1080@30 기본 4:3, `a-tap43`)**: 탭 간격 2회의 host 시각이 첫 프레임 +0.133·+0.333초이며, 둘 다 녹화 시작 재구성 구간(`recording_start_requested`~`recording_start_committed` 약 0.58초: 포맷·프레임레이트 재적용, 연결 방향, 손떨림 해석) 안에 있음. 저장 파일 157프레임/5.233초 완전. → backlog 171 닫음: 탭 측정 수치이며 파일 결함 아님.
- **b. Multi Camera 8초(`b-dual`)**: 통과, 원본 2개 저장, 녹화 시작 2182 ms, 정지→원본 1781 ms. 후면 앞 100 ms 검정(backlog 174)은 readback에 검은 프레임 판정이 없고 원본 파일은 저장 뒤 지워져 판정 불가.
- **c. Multi Camera + 수평계 8초(`c-dualhz`)**: 통과, 원본 2개(`derived_output_planned=true`). backlog 63의 "프로브 실패(사진 앱 ID 없음)" 미재현 → 그 항목 닫음.
- **f. Dual Aspect 재설치 후 인자 없는 첫 실행 ×2(저장 설정 경로, `f-plain.jsonl`, `f-plain-1~2.png`)**: 저장 모드가 dualAspect라 유효한 시험. 두 칸 첫 프레임 2.05/2.07초, 1.50/1.51초, 스크린샷 정상. 두 실행 모두 `camera_preview_buffer_copy_failed failure_reason=pool_unavailable driver=dual_aspect_vertical 3840x2160 failure_count=1 allocation_status=none`가 첫 프레임에 1회 — 풀이 아직 없을 때 첫 복사가 실패하는 경로로, 검은 칸 증상의 후보 메커니즘(이번에는 다음 프레임부터 정상). 누적 미재현: 11/8 1회 외 재시도 2 + 11/10 비저장 3 + 저장 2.
- **d. Slow Motion 프로브 `unsupported_mode`(`d-slomo`, Video 시작 `d2-slomo-fromvideo`)**: 원인은 기기 능력이 아님. `CameraModePolicyRegistry.standardDescriptors`에 slowMotion·timeLapse가 없음(커밋 `8eb3ba5` "Fold timelapse/slowmotion into video mode": Video의 120/240 fps 포맷과 간격 설정으로 흡수). `available_modes`는 video·creator·dualCapture·multiPhoto·dualAspect·photo로 설계와 일치하고, Video 포맷 옵션에는 240 fps가 있음. 프로브는 `-ShotGuideUITestRecordingMode video -ShotGuideUITestRecordingFPS 120|240`을 써야 함. → backlog 63 닫음.
- **e. 간격 촬영 프로브(TLAUD1110, Video + `-ShotGuideUITestRecordingTimeLapseInterval 1`, 10초)**: 첫 실행은 "Audio was expected but original AVAsset has no audio track"(`e-timelapse`), 오디오 기대를 `timeLapseIntervalSeconds == 0`일 때만으로 고친 뒤에는 "Long recording Photos validation failed"(`e2-timelapse`: 길이 검사가 `.timeLapse` 모드만 예외라 10초 촬영→0.37초 파일이 실패). 간격 촬영도 길이 검사에서 제외한 뒤 통과(`e3-timelapse`, run `B44FFAD0…`): 0.367초 11프레임, `audio_expected=false`, 녹화 시작 631 ms, 정지→저장 759 ms. 앱 동작 변경 없음(프로브 기준만). → backlog 65·80의 간격 촬영 항목 닫음.
- **h. Video 1080p240(`h-240`, run `ADD6BB63…`)**: `video_format_applied requested 1920x1080@240 → applied 1920x1080@240`, 저장본 1228프레임/5.165초 = 240.000 fps, 녹화 시작 298 ms, 정지→저장 547 ms. iPhone 11의 고프레임은 Video에서 그대로 동작(Slow Motion 모드 없이).
- **g. 화면비 미적용 재현 ×2(재설치 직후, `g-aspect1/2`)**: 둘 다 16:9 적용, 1920×1080. 누적 8회 중 1회(a169)만 미적용.

## 2026-11-10 BATCH1110 iPhone 11 배치: 1080p30 기준선·프레임 부족·Horizon 채널·Dual Aspect 첫 실행

- 명령: `scratchpad/batch1110.sh`(A~D 순서, 잠금 1회). 결과 `/private/tmp/SG2801-devlogs/batch1110/`, 빌드 `BATCH1110-build.log`.
- **A. 화면비 미적용 재현 시도**: 재설치 직후 바로 hd1080@30 16:9 실행 → 16:9 적용, 저장본 1920×1080(`A-aspect.jsonl`, run `60E61160…` completed). a169의 미적용은 5회 중 1회로 남고 재현 안 됨.
- **B. 1080p30 16:9 기준선(3×30초, `B-baseline.json/.jsonl`, run `69BD8210…`)**: 3/3 완료. 녹화 시작 94·83·86 ms, 정지→원본 저장 625·489·492 ms, 정지→전체 저장 685·544·560 ms, 발열 nominal. 저장본 3개 모두 1920×1080, 904프레임/30.128초 = 30.005 fps, 오디오 1트랙, A/V 시작 차 0 ms. heartbeat `delivered_frames=0`: 네이티브 16:9 녹화에는 프레임 탭이 없어 프레임 간격은 이 경로에서 측정 불가.
- **테이크 앞부분 프레임 부족(backlog 171) 판정**: 오늘 11개 저장 파일(4:3 크롭 7, 네이티브 16:9 4, 5~30초, 30·60 fps) 전부 `video_sample_count` = 구간×fps, 차이 0. heartbeat의 `estimated_missing_frames_from_pts` 4~13과 0.33·0.53초 간격은 **프로브 데이터 출력 탭에서만** 보이고 파일에는 없음 → 측정 탭의 한계로 판정, 저장본 결함 아님. 프로브에 `first_frame_host_seconds`·`large_gap_host_seconds`(FRMGAP1110)를 추가했지만 탭이 도는 4:3 경로 재측정은 하지 않음. 부수 관찰: 4:3 크롭 경로 A/V 시작 차 11~23 ms(네이티브 0 ms), 네이티브 HEVC는 `video_max_pts_regression_ms 66.667`(B-프레임 디코드 순서로 보임, 재생 영향 미확인).
- **C. Video + Horizon(hd1080@30, 8초, `C-horizon.jsonl`)**: `horizon_lock_recording_finished audio_source_channels=2 audio_output_channels=2`, 오디오 347/350 쓰기(3개 버림), 영상 241/241, 저장본 756×1008 241프레임 30.000 fps. iPhone 11은 원본 2ch→출력 2ch라 **HZAUD1108 모노(1ch) 축소 경로를 타지 않음** → 그 경로는 여기서 확인 불가. 종료 로그에 채널 readback 필드 추가.
- **D. Dual Aspect 설치 직후 첫 실행 ×3(`D-dual.jsonl`, `D-dual-1~3.png`)**: 재설치→첫 실행(`-ShotGuideUITestNoPreferencePersistence -ShotGuideInitialMode dualAspect`) 3회 모두 `dual_aspect_lens_graph_started` 0.74~0.82초, 두 칸 `dual_aspect_pane_first_frame` 1.0~1.8초, 스크린샷 두 칸 정상. 재현 안 됨(11/8 1회 + 오늘 3회 미재현). 사용자 설정을 지키려고 비저장 인자를 썼으므로 저장 설정으로 뜨는 실제 경로와는 다를 수 있음.
- 사진 앱에 영상 5개 추가(A 1, B 3, C 1).

## 2026-11-10 FMTARG1110 프로브 해상도·FPS 인자 미적용 원인 (iPhone 11 Pro)

- 증상(backlog 116, 4K60 FPS 인자): `-ShotGuideUITestRecordingResolution hd1080`을 줘도 `requested_format 4032x3024@30`으로 찍힘(`torch1109/perf/m3b.json`).
- 원인 1(앱): 프로브는 1.79초에 hd1080을 설정에 넣었지만, 첫 Video 그래프 시작(2.21초)에서 `needsInitialVideoDefaults`가 true라 UIFMT1020D "첫 진입은 최대 조합" 선택이 명시 해상도를 덮어씀(`CameraCaptureController.swift` 시작 경로 `video_initial_format_selected`/FMTMIC2701 4032x3024@30, 이어 `video_format_applied requested 4032x3024`, `torch1109/regress3.jsonl`). 설정을 저장하지 않는 실행에서는 이 플래그가 기본값 true로 남음.
- 원인 2(프로브): `-ShotGuideUITestRecordingFPS`는 SingleVideoSave·PreviewCadence 분기에서만 읽히고 일반 반복 녹화는 30으로 고정(`CameraRecordingRepeatProbe.swift`).
- 수정: 설정 비저장 + 해상도·FPS·VideoFormat 인자가 있으면 `needsInitialVideoDefaults = false`(기존 `-ShotGuideUITestCameraPosition` 선례와 같은 방식, 사용자 경로 변경 없음). 프로브는 FPS 인자를 모든 실행에 적용.
- 확인(`/private/tmp/SG2801-devlogs/fmtarg/`): hd1080@30 → `video_format_applied requested 1920x1080 applied 1920x1080 @30`, 저장본 `recording_track_readback` 30.000 fps. uhd4K@60 → `requested 3840x2160 @60 applied 3840x2160 @60`, 저장본 `measured_frame_rate 60.000`. 프로브 결과도 일치: run `43247824…` `requested_format 1920x1080@30`, run `F1F13A51…` `3840x2160@60`, 둘 다 `status=completed` 1/1(`fmtarg/run1.json`, `run2.json`). 로그 `first.jsonl`, `k60.jsonl`.
- 화면비: 처음 두 실행의 저장본은 1080×1440, 2160×2880으로 4:3 크롭됨. 프로브가 `-ShotGuideUITestRecordingAspect`를 SingleVideoSave 분기에서만 읽어 기본 4:3이 적용된 것. 일반 분기에서도 읽게 고침(FMTARG1110). 확인 hd1080@30 + 16:9: 3회 중 2회(`a169b.jsonl`, `a169c.jsonl`) `probe_settings_requested 16:9` → `capture_format_request_applied 4:3→16:9` → `mode_ready` 뒤 16:9 → 저장본 **1920×1080** 30.000 fps. 첫 실행(`a169.jsonl`, 수정 빌드 설치 30초 뒤)은 같은 인자인데 저장본이 1080×1440으로 남았고 계측 전이라 원인 미확정(설치 직후 이전 바이너리 실행 가능성, 증거 없음). 재현되면 `capture_format_request_applied`(화면비·해상도 변경 때만 기록)로 추적.
- 계측 추가: 컨트롤러 `capture_format_request_applied`(화면비·해상도가 바뀔 때만), 프로브 `probe_settings_requested`/`probe_settings_after_mode_ready`.
- 빌드 `/private/tmp/SG2801-devlogs/FMTARG1110-build.log`(전체 재빌드, DerivedData 재생성), `FMTARG1110b-build.log`. 사진 앱에 영상 2개 추가.

## 2026-11-10 CLEAN1110 디스크 정리 (사용자 승인 범위만)

- 전: 여유 180 MB(99%). DerivedData·시뮬레이터 뒤 35 GB(25%), xcresult 뒤 88 GB(12%). readback `df -h /`.
- 삭제 1 (빌드 산출물, 재빌드 가능): `/private/tmp/lite-w0-dd2`·`lite-w0-dd`·`rel123-dd`·`HZBLK92301-device-derived`·`sg-dd`, `build/dd-device`·`build/dd-unit` (약 28 GB). 다음 빌드는 전체 재빌드라 첫 빌드만 느림. `docs/development-validation.md`의 `/private/tmp/HZBLK92301-device-derived` 경로는 다음 빌드가 다시 만듦.
- 삭제 2 (시뮬레이터 13대, Shutdown 상태 확인 후 `simctl delete`): alg1102a01 1CF55158, BKL1104A01 7B1F580F, ARC1103A01 0EDD0400, BOKKI-FRT1104 1D3D0B88, IPD-iPhone17Pro 0B4D2459, LNG-iPhone17Pro 0A4A4541, OPT1102-sim 765BD8C1, RFA1102A01 5E5D9AEC, RIG1103-sim B70389EF, BOKKIFilter-375 5E24C639, BOKKI-FRT 3B8C9BFC, TaptionPlan-Check 7B67D90D, taption-probe C7695EEE. 남은 것은 부팅 중 5대(STK-iPhone17Pro, BOKKI-iPhone11, IPD-iPad11, HELP-CAPTURE iPad Pro 13, BOKKI-iPhoneDuo, 25 GB)와 런타임 iOS 27.0·27.1(14.8 GB).
- 승인됐지만 실행 안 함: `~/Library/Developer/Xcode/DerivedData`의 TaptionPlan·taption(8 GB). 지우려는 시점에 폴더가 이미 비어 있었음(0 B). 이 세션이 지운 것이 아님.
- 삭제 3 (사용자 승인, 복구 불가): `build/validation` 아래 `*.xcresult`·`*.xcresult.attachments` 250개, 31.2 GB(10/25~10/29 XCUITest 결과 번들: OVNT1029-ip18/ip11, MCSOAK1029-ip11, PHSAVE1025V, FIX26-1028 등). json·jsonl·md 3,780개와 로그·앱 사본은 유지. `build/validation` 42 GB → 10 GB.
- 보존: `SG2801-devlogs`(1.4 GB, 문서 참조 증거), `build/validation`의 나머지, `build/testflight`, 소스·문서, 기기 원본. 부팅 중 시뮬레이터 5대와 iOS 27.0·27.1 런타임은 다른 세션이 쓰고 있어 유지.

## 2026-11-10 11/9 검토 잔여 (2)(3)(5) (iPhone 11 Pro)

- (2) STABOVL1110: 손떨림 On이 효과 없는 형식(4:3 4032×3024, `connectionUnsupported`)에서 LUT만 예외였고 분석 오버레이는 look-ahead 규칙에 막혀 꺼졌음. `actionPreviewNative`에도 같은 예외(`stabilizationOnHasNoEffect`)를 적용. 확인: Video 3024×4032·30 + 히스토그램으로 새로 띄움 → `preview_frame_delivery_policy single_enabled=true preview_source=data_output reason=frame_consumer stabilization_preview_tap_suppressed=false`, 화면에 HISTOGRAM 표시(`/private/tmp/SG2801-devlogs/rev1109/video-hist.png`, 로그 `video-hist.jsonl`). 수정 전 같은 조건의 실행 기록은 없음(원인은 코드 판독).
- (3) STABFMT1110: `stabilizationOnHasNoEffect`가 위치·해상도로만 형식을 고르던 것을, 선택 렌즈(`deviceID`)와 요청 fps 범위로 좁힘. 좁힌 결과가 비면 해상도 기준으로 되돌아가 기존 동작 유지. 실기기: 위 (2) 실행에서 기본 조합(와이드·30 fps)이 전과 같이 판정됨. 렌즈·fps 때문에 답이 달라지는 조합은 iPhone 11에 없어 그 효과는 미확인.
- (5) MPFLASH1110: Multi Photo는 플래시 On일 때만 LED를 켜고(MPTORCH1108) Auto는 아무것도 안 함(`MultiPhotoCaptureService`에 flash 참조 없음, 컨트롤러는 `.on`만 검사). Auto 아이콘을 꺼짐으로 그리고 탭은 Off↔On만 오감(Multi Photo 한정, 다른 모드는 Off→Auto→On 그대로). 확인: `-ShotGuideInitialMode multiPhoto -ShotGuideUITestInitialFlashMode auto` 스크린샷 사선 번개(`rev1109/mp-auto.png`), Multi Photo On은 채워진 번개(`mp-on.png`), 대조 Photo Auto는 A 배지(`photo-auto.png`). 탭 순환은 devicectl로 조작할 수 없어 미확인.
- 시작값 인자 추가(Debug, NoPreferencePersistence일 때만): `-ShotGuideUITestInitialFlashMode off|auto|on`, `-ShotGuideUITestInitialHistogram`. 기기 설정은 건드리지 않음.
- 빌드 `/private/tmp/SG2801-devlogs/REV1109C-build.log`, 패키지 테스트 `/private/tmp/SG2801-devlogs/REV1109B-pkgtests.log`(실패 0).

## 2026-11-10 PROBEDRV1110 반복 녹화 프로브가 1사이클에서 멈춘 원인 (iPhone 11 Pro)

- 증상: `-ShotGuideUITestRecordingCycles 3`인데 1사이클 뒤 `status=failed`, `phase=cycle_0_derived_saved`, `Missing or reused Photos assets`(`/private/tmp/SG2801-devlogs/torch1109/perf/measurements.json`, run `105B0D52…`). 저장 자체는 정상(`savedToPhotos=true`, 원본 1개).
- 원인: 프로브의 `requiresDistinctDerivative`가 LUT 실시간이 아니면 항상 처리본을 요구함. LUT·Voice Clear·HUD·수평·심도가 없는 촬영은 처리본이 계획되지 않아 원본 1개가 정답. VOICEOFF1108 vc-off의 같은 실패도 이 기준 문제.
- 수정: 앱이 작업을 만들 때 `derivedOutputPlanned`(결과 메타데이터)와 `single_video_save_plan derived_output_planned`를 남기고(`CameraCaptureController+RecordingLifecycle.swift`), 프로브는 그 값이 `false`면 처리본을 요구하지 않음(`CameraRecordingRepeatProbe.swift`). 앱 동작 변경 없음.
- 확인: 같은 인자로 재실행 → `status=completed`, 3/3 사이클, 정지→원본 저장 945·788·760 ms, 정지→전체 저장 1008·846·816 ms, Photos 자산 3개(`perf/m3b.json`, run `7C284D76…`; 기기 로그 `regress3.jsonl`에 `derived_output_planned=false` 3건). 사진 앱에 1080p30 5초 영상 3개가 추가됨.
- 명령: `xcrun devicectl device process launch --device 00008030-001628201AD2802E --terminate-existing com.taption.shotguide -- -ShotGuideUITestPerformance -ShotGuideUITestRecordingRepeat -ShotGuideUITestRecordingLongRun -ShotGuideUITestPerformanceSoak -ShotGuideUITestNoPreferencePersistence -ShotGuideUITestRecordingMode video -ShotGuideUITestRecordingCycles 3 -ShotGuideUITestRecordingSeconds 5 -ShotGuideUITestRecordingResolution hd1080 -ShotGuideUITestMinimumFreeBytes 1000000000`
- 미확인: 처리본이 계획된 촬영(LUT 사후 처리 등)에서 기준이 그대로 동작하는지 재실행(코드상 `derivedOutputPlanned=true`면 이전과 같은 경로).

## 2026-11-09 TORCHDA1109·AIRQUEUE1109 (iPhone 11 Pro)

- TORCHDA1109: 공유 센서 Dual Aspect도 그래프가 `.dualAspect`로 표시되어 손전등 재적용이 건너뛰어짐. 수정 전 재현: 재진입 때 저장값 1.0인데 `torch_call` 없이 LED 꺼짐(`/private/tmp/SG2801-devlogs/torch1109/repro.jsonl`). 수정 후 재진입·세션 재시작 모두 켜지고 유지(`fix.jsonl`). 명령은 `docs/development-validation.md` 손전등 항목.
- 관찰: Dual Aspect → Video 전환에서 LED가 약 0.4초 깜빡임. 원인: 즉시 재적용(`warmReconfigureSingleCapture`)이 미리보기 연결 전에 실행돼 iOS가 버리고, 700 ms 대기 재적용이 다시 켬(`fix.jsonl`, 0.49 켜짐 → 0.79 꺼짐 → 1.20 켜짐).
- 수정: 즉시 재적용을 제거하고 700 ms 재적용만 남김. 실기기 확인(`noimm.jsonl`): Dual → Video 전환에서 LED 꺼짐 0.20초, 다시 켜짐 1.24초. 깜빡임은 사라졌고 꺼진 구간은 약 1초. 이 구간을 줄이려면 미리보기 연결 완료 신호에 맞춰 재적용해야 함(미구현).
- 같은 실행의 Video → Dual Aspect 전환은 꺼짐 13.25초, 켜짐 14.39초(약 1.1초). 깜빡임 없음.
- 미리보기 연결 직후 재적용 추가(`updateSinglePreviewBinding`에서 bound면 100 ms 뒤 재적용, `bind.jsonl`): Dual → Video 꺼짐 11.32초 → 연결 12.07초 → 켜짐 12.18초. 어두운 구간 1.04초 → 0.86초. 남은 0.86초는 세션 재시작(0.2초)부터 미리보기 연결(0.96초)까지의 시간이라 손전등 쪽에서 더 줄일 수 없음. 700 ms 대기 재적용은 그대로 남김. 같은 그래프에 1초 안 두 번째 성공은 기록만 생략(호출은 그대로, `lastTorchReassert`). 확인(`dedupe.jsonl`, 11/10): Dual → Video에서 `torch_call` 5.06·5.25초 두 번, `torch_reasserted` 5.06초 한 번. backlog 11/9 잔여 (4) 닫음. Video → Dual Aspect는 Dual Aspect 미리보기가 native 레이어 바인딩이 아니라(`detached`) 이 경로를 타지 않고, 700 ms 재적용으로 1.1초 뒤 켜짐(변화 없음).
- AIRQUEUE1109: `AirPodsTrackRecorder` 시작·일시정지·재개·종료·경로 변경을 전용 직렬 큐로 묶음. 경로 변경 처리도 메인 스레드 밖으로 이동. AirPods 없는 경로 녹화 통과(`airpods_recording_unavailable`, `video_originals_saved`). 첫 실행(`regress.jsonl`)은 3회 요청에 1회만 돌았는데, 원인은 아래 PROBEDRV1110(프로브 기준).
- 렌즈·초점 프로브(`-ShotGuideUITestDualAspectLensProbe`, `lens.jsonl`): 공유 센서에서 켠 LED는 칸 탭 초점(`camera_macro_focus_applied`) 뒤에도 유지. 독립 렌즈로 바꾸면 LED가 꺼짐(15.11초, 독립 렌즈 그래프에는 손전등이 없음). 독립 렌즈 칸 탭 초점은 `dual_aspect_focus_exposure_applied`(`lens2.jsonl`, 20.95초 뒤)로 확인: 요청 0.6/0.5가 그대로 적용, focus mode 2(continuousAutoFocus), exposure mode 2, 적용 읽기 시점에 `adjusting_focus=false`. 초점이 실제로 맞았는지(화면 선명도)는 미확인. 공유로 돌아오면 26.34초 재적용되어 켜짐. 설정값 1.0은 유지됨. 설정 UI에 독립 렌즈에서 손전등 값이 어떻게 보이는지는 미확인.
- 패키지 테스트 전체(11/10, `docs/development-validation.md` "패키지 테스트 전체" 명령): ShotGuideCameraKit 176, CameraContracts 29, CameraLUTKit 3, CameraOverlayKit 19, CameraQualityKit 112(5 건너뜀), 실패 0. 로그 `/private/tmp/SG2801-devlogs/PROBEDRV1110-pkgtests.log`.
- 미확인: AirPods 입력이 잡힌 경로의 직렬 큐, iPhone 18.

## 2026-11-08 TORCHKEEP1108 손전등·플래시 (iPhone 18 Pro Max, 자동 프로브)

- 프로브: `-ShotGuideUITestPerformance -ShotGuideUITestTorchProbe -ShotGuideUITestNoPreferencePersistence -ShotGuideInitialMode video -ShotGuideSelectAllMultiPhotoRoles`. 5 ms 간격으로 LED 상태를 읽어 `torch_probe_state`, 앱 호출을 `torch_call`로 기록. 실행 스크립트 `/private/tmp/SG2801-devlogs/torch/run.sh`, 결과 `p1~p4.jsonl`.
- 원인: 콜드 스타트 뒤 켠 LED를 앱 호출 없이 iOS가 0.16~0.33초 뒤 끔(`p1`, 미리보기 연결 150 ms 지연 직후). Multi Camera도 동일. 수정 전에는 켜졌다 꺼져 깜빡이고 꺼진 채 남음.
- 수정: 세션 준비 뒤에만 켬, 콜드 스타트는 700 ms 뒤(TORCHSETTLE1108). 모드 전환 중이거나 떠난 모드면 켜지 않음. 녹화 시작 뒤 재적용.
- Multi Photo: 플래시 On이면 세션이 뜬 뒤 LED 켬(MPTORCH1108). `p4`: 렌즈 3개 1묶음 촬영, 0.57초 켜짐 → 2.08초 꺼짐, 그 직후 3장 저장.
- 번개 아이콘 Auto/On 구분(FLASHICON1108). Photo는 On에서 터지고 Auto는 안 터짐(사용자 확인). 사진 모드에서는 손전등 값으로 LED를 켜지 않음(TORCHMODE1108).
- Video + 수평계 + AirPods: 3채널 입력으로 보정본 쓰기 실패(-11800/-12780) → 2채널로 기록(HZAUD1108). 저장·손전등 사용자 확인.
- AIRSTALL1108 AirPods 녹화 시작 멈춤: AirPods 전환을 메인 스레드 밖으로 옮기고, 경로 변경 때 메인 스레드에서 `AVAudioSession`을 읽던 코드 2곳을 옮기거나 미룸. 호출 스택 샘플 12개가 `audio_route_snapshot` 관찰자의 동기 XPC 대기를 가리킴. 수정 전 메인 최대 멈춤 1.98~2.07초(`airpods_recording_start_timing`). 최종 빌드는 8회 모두 AirPods 입력이 안 잡혀(`no_bluetooth_route_evidence`) 수치 미확인. AirPods 없는 경로 회귀 8회 완료.
- 남음: AirPods 경로에서 최종 빌드 멈춤 수치, 렌즈 전환 중 LED 상태.

### 11/9 코드 검토 (실기기 없이, 패키지 테스트 176개 통과)

- 직접 읽기 + 별도 검토 에이전트 1회. 고침: 공유 센서 Dual Aspect 손전등 회귀(`configureSession`에서 켜기를 뺀 뒤 재적용이 Dual Aspect를 제외해 아무도 켜지 않음 → 실행 중 그래프 기준으로 `.single`/`.multiCam`에 적용), 재적용이 스냅샷 대신 현재 `torchLevel`을 쓰도록, Multi Photo 손전등 로그가 켜기 전 `failure=none`으로 남던 것(`armed`/`released`+실제 실패), Horizon 보정본 오디오 축소를 2채널 출력뿐 아니라 1채널 출력에도 적용, 들여쓰기 4줄.
- 건전하다고 본 것: `stereoSample` 버퍼 계산과 잠금, Multi Photo 손전등 해제 경로(취소 포함), 경로 변경 관찰자의 전역 큐 이동, Dual Aspect 미리보기(360−세로 캡처 각)·파일(들고 있는 방향의 캡처 각) 분리, Multi Cam 수평 보정본의 나머지 회전 사용.
- 남은 항목은 `docs/backlog.md` "11/9 검토 잔여".

## 2026-11-08 MCHZROT1108 Multi Camera + Horizon 전면 보정본 방향 (iPhone 18 Pro Max)

- 증상(사용자): Multi Camera에서 수평계를 켜고 세로로 찍으면 앨범의 전면 영상이 반시계 90°로 누워 가로로 저장됨.
- 원인: 수평 보정본(`front-horizon.mov`) 트랙 회전에 전체 캡처 각도(전면 0°)를 썼음. 연결이 이미 270° 돌린 버퍼를 그리므로 원본 writer와 같은 나머지 회전(90°)이 맞음. 후면은 연결 회전이 0°라 두 값이 같아 드러나지 않았음. 로그 `multicam_writer_rotation_resolved` front input 270 / target 0 / residual 90.
- 수정: `MultiCamCaptureService+Recording.swift` 보정본 트랙 회전 = `frontWriterRotation`/`backWriterRotation`.
- 확인: 새 빌드로 세로 촬영 → 사용자가 앨범에서 전면 영상 똑바름 확인.
- 함께: Dual Aspect는 수평계를 지원하지 않으므로 다른 모드에서 넘어온 Horizon 값과 관계없이 고정 캔버스 경로를 씀(`CameraCaptureController.swift`, `ShotGuideCameraView.swift`). 앱에는 방향 잠금 메뉴가 없어 Dual Aspect는 항상 자동 회전.
- iPhone 11 가로 촬영 Dual Aspect 파일 9:16 1216×2160·16:9 3840×2160 똑바름(`/private/tmp/SG2801-devlogs/ip11files/p.jpg`).
- 후면 보정본은 세로 촬영에서 똑바름(사용자 확인).
- 미확인: Multi Camera + Horizon 가로 촬영, 칸 탭 초점 위치. 설치 직후 검은 화면은 iPhone 11에서 2회 재시도로 재현 안 됨.

## 2026-11-08 TestFlight 123 + Multi Camera 10분 (iPhone 18 Pro Max)

- TestFlight 1.0.3(123): `./Scripts/testflight_release.sh --check`(13개 통과) → `./Scripts/testflight_release.sh`. UPLOAD SUCCEEDED, Delivery UUID `910f9e34-cb92-41ff-93db-d1b7879c6cfd`, `processingState=VALID`, BOKKI CAM Internal 목록에 123. 기록 `build/testflight/20261108T080940Z/verification.json`, 로그 `/private/tmp/SG2801-devlogs/TF-123.log`. 커밋 `4a034c4`, `5f114f8`.
- TestFlight 바이너리에는 측정 프로브가 없어, 같은 커밋 Release 구성에 `SHOTGUIDE_RECORDING_ACCEPTANCE`만 더해 개발 서명으로 측정(`/private/tmp/rel123-dd`, 빌드 123).
- Multi Camera + HUD 실시간 합성 4K+4K 10분(`BOKKI_DEVICE=00008160-000E195A1140000A python3 Scripts/devicectl_night_ip11.py mc10b123 <app>`): 통과. Stop→원본 4.94초, 전부 14.33초, 발열 fair. 11/5(`combo18a`)는 4.81초·17.19초. 결과 `build/validation/IP11NIGHT1101/mc10b123.results.jsonl`.
- iPhone 18에는 지금 이 개발 서명 빌드가 설치돼 있습니다. TestFlight 123은 TestFlight 앱에서 설치합니다.

## 2026-11-08 DALAND1108 Dual Aspect 방향·미러 (iPhone 18 Pro Max, iPhone 11 Pro)

- 원인 1 (미리보기): 미리보기는 Core Image로 돌려 캡처 각도와 방향이 반대입니다. 손으로 고정한 화면에서는 모든 칸이 `360 − 세로 캡처 각도`를 쓰고, 폰을 돌려도 그대로입니다. 어제(11/7) iPhone 11 가로 확인은 기준이 틀렸습니다.
- 원인 2 (저장, HEAD 9642b0e부터): 녹화 회전에 센서 수평 각도를 써서 iPhone 11은 두 파일이, iPhone 18은 후면 16:9 파일이 90° 누웠습니다(HEAD 빌드로 재현). 이제 녹화 회전은 들고 있는 방향의 캡처 각도입니다.
- iPhone 18 Dual Aspect 모드에 저장돼 있던 후면 회전 270°는 사용자 결정으로 Auto로 되돌렸습니다(원본 `/private/tmp/SG2801-devlogs/ip18da/ms-before.json`).
- FRMIR1108: 전면 칸은 기본으로 미러(화면과 저장 모두, 사용자 결정). 기존 설정에도 한 번 적용하고, 칸별 미러를 끄면 유지합니다.
- 미리보기 확인(눈, 사용자 확인 포함): iPhone 18 세로·좌·우 가로(`/private/tmp/SG2801-devlogs/ip18da/p10.png`, `f1.png`, `f2.png`, `g1.png`), iPhone 11 세로·좌·우 가로(`/private/tmp/SG2801-devlogs/ip11da/a4.png`, `a5.png`, `a6.png`).
- 저장 파일 확인(기기에서 받아 프레임 추출): iPhone 18 세로 촬영 9:16 2160×3840·16:9 2160×1216, 가로 촬영 1216×2160·3840×2160 모두 똑바로(`/private/tmp/SG2801-devlogs/ip18files/o.jpg`). iPhone 11 세로 촬영 두 파일 똑바로(`/private/tmp/SG2801-devlogs/ip11files/n.jpg`, 직전 빌드).
- 저장 시간(`BOKKI_DEVICE=00008160-000E195A1140000A python3 Scripts/devicectl_night_ip11.py ip18dap3`, 60초 3회): Stop→전부 저장 15.93·16.09·15.81초(직전 19.4초). 결과 `build/validation/IP11NIGHT1101/ip18dap3.results.jsonl`. 이 측정은 녹화 회전 수정 전 빌드입니다.
- 패키지 테스트: `swift test --filter "DualAspect|DeviceFeatureTable"` 통과.
- iPhone 11 가로 촬영 파일도 똑바름(MCHZROT1108 항목). 앱에 방향 잠금 메뉴가 없고 Dual Aspect는 수평계를 지원하지 않아, 그 두 조건은 Dual Aspect에서 별도로 확인할 일이 없음.
- 미확인: iPhone 11 최종 빌드 세로 촬영 파일, iPhone 11 전면 미러 저장본 육안, 칸 탭 초점 위치.
- 따로 발견: 설치 직후 첫 실행에서 Dual Aspect 두 칸이 검게 나옴(HEAD에서도 재현, 다시 띄우면 정상).

## 2026-11-08 VOICEOFF1108 Voice Clear 끄기 (iPhone 11 Pro)

- 빌드: 미커밋 작업 트리, `-D SHOTGUIDE_RECORDING_ACCEPTANCE` (로그 `/private/tmp/SG2801-devlogs/VOICEOFF1108-accept-build.log`).
- 실행: `BOKKI_DEVICE=00008030-001628201AD2802E python3 Scripts/devicectl_night_ip11.py voice11 /private/tmp/lite-w0-dd/Build/Products/Debug-iphoneos/ShotGuide.app`. 마이크 Back, 1080p30, 15초, Original+Processed.
- 끔(`vc-off`): `single_video_save_plan voice_isolation=false`, 저장 파일은 `Original.mov` 1개. 프로브는 처리본이 없어 "Missing or reused Photos assets"로 실패 처리하는데, 처리할 것이 없는 경우라 정상입니다.
- 켬(`vc-on`): `voice_isolation=true`, `Original.mov`와 `VoiceClear.mov` 저장, Stop→전부 저장 2.69초.
- 메뉴: Auto에서는 스위치가 흐리게 표시됩니다(`/private/tmp/SG2801-devlogs/initmode/mic1.png`).
- 결과: `build/validation/IP11NIGHT1101/voice11/`, 기기 로그 `/private/tmp/SG2801-devlogs/voice11/camera-latest.jsonl`.
- 미확인: 끈 채 녹음한 소리 직접 듣기, 앱을 다시 켰을 때 끔 상태 유지.

## 2026-11-08 KVCSIZE1107 사진 정보 화면 크기 (iPhone 11 Pro)

- 같은 빌드에서 앨범 사진(`20261108_150728_000_Original.heic`) 정보 화면에 `Size 2 MB`가 표시됩니다. 화면 `/private/tmp/SG2801-devlogs/voice11/info2.png`.
- 미확인: 동영상 정보 화면의 크기 줄.

## 2026-11-06 iPhone 11 Pro

앱 `e304de5`(측정 빌드 `build/validation/LITE1103/app-storclr2`). 기록: [docs/verification/LITE1103-IP11-BENCH.md](docs/verification/LITE1103-IP11-BENCH.md).

- 식힌 재측정 `IP11NIGHT1101/rerun11`: 22개 중 21개 통과(LUT 60초 12회, 10분 2회, Dual Aspect, Multi Camera 2종, 사진 100장, 모드 전환, 세션 반복 200회). 촬영 중 내보내기 일시정지는 측정 조건이 맞지 않아 미측정. Multi Photo는 serious 발열에서 시간 초과, 식힌 뒤 통과.
- 어두운 장면 ISO 3074(`dark11b`): 수정 전 NaN이 있던 LUT 5개 통과.
- 10분 연속(`long11`): Multi Camera 4K+4K 원본, Hanoi·Los Angeles 4K30 실시간 통과.
- 남은 파일 정리(STORCLR1106): 앱 용량 5.83 GB → 0.08 GB.
- 마무리 질문(FINISH1105): Finish Now 51.9초, Keep Originals 통과.
- 미실행: `ShotGuideTests`(이번 변경의 단위 테스트 포함), 저장본 육안 확인, iPhone 18 정리 확인.

### GRIDPLACE1112 그리드를 미리보기 위에 그림 (2026-11-12)

- 요청: "고쳐" — COMPGRID1112에서 찾은, 그리드가 미리보기 밖(아래)으로 넘어가는 문제.
- 원인(iPhone 11 화소 측정): 미리보기는 상단 바 아래 119–619 pt인데, 그리드는 화면 전체 가운데에 맞춘 156–656 pt에 그려짐.
- 변경: `CameraPreviewPlacement`(미리보기의 실제 사각형 + 좌표 공간 이름). 단일 미리보기에서는 그리드(`CameraFramingOverlay.placed(on:)`), 커스텀 그리드 터치 띠(`CameraOverlayTapTarget`), 편집기(`OverlayGridEditorView.visibleRect`)가 모두 `singleMenuFrame` 안의 aspect-fit 사각형을 씀. 다른 화면 구성(멀티캠·MultiPhoto)이나 사각형을 아직 모를 때는 기존 가운데 맞춤.
- 빌드: Debug `** BUILD SUCCEEDED **`(`/private/tmp/SG2801-devlogs/GRIDPLACE1112/build.log`).
- iPhone 18 Pro Max 화면(iPhone 11은 다른 세션이 잠가 둠). 명령 `xcrun devicectl device process launch --device 00008160-000E195A1140000A --terminate-existing com.taption.shotguide -- -ShotGuideUITestNoPreferencePersistence -camera.gridPreset <goldenTriangle|thirds> -camera.mode photo`. 미리보기가 스크린샷의 y 529–2287 px. 황금 삼각형의 대각선이 미리보기 네 모서리에서 정확히 시작하고 끝남. 3분할 가로선은 1/3·2/3 지점(약 1115·1702 px). 결과 `build/validation/GRIDPLACE1112/ip18-goldenTriangle.png`, `ip18-ruleOfThirds.png`.
- 미확인: 편집기 선이 카메라 그리드와 겹치는지, 미리보기 터치로 편집기 열기(둘 다 손 조작), 가로 화면, Creator 모드, 저장 영역 가이드를 켰을 때, iPhone 11.

### COMPGRID1112 사진 작가 구도 그리드 (2026-11-12)

- 요청: 조사한 구도 그리드 추가(사용자 선택: 황금 삼각형, 대각선 구도, 황금 나선, 다이내믹 시메트리; 방향은 방향별로 따로 항목).
- 변경: `CameraGridPreset`에 `goldenTriangle`(↘)·`goldenTriangleRising`(↗), `diagonalMethod`, `dynamicSymmetry`(두 대각선 + 역대각선 4 + 역대각선이 긴 변과 만나는 점의 가로/세로선), 황금 나선 방향 `goldenRatioLowerLeft`·`UpperRight`·`UpperLeft`. 기존 "Golden ratio guide"가 이미 황금 사각형과 나선을 그리므로 같은 기능을 두 곳에 두지 않으려고 그 줄을 방향 4가지 목록으로 바꿈(`goldenRatio` = 오른쪽 아래). 화면 방향과 관계없이 나선의 눈이 고른 모서리로 감. 기존 세로 화면 사용자는 좌우가 한 번 바뀜. 삼각형·나선은 N×N처럼 한 줄에서 방향 목록. 영어 문자열 3개 추가. 사선·곡선 그리드는 실선.
- 테스트: `swift test --package-path ShotGuideCameraKit --filter CameraUIContractTests` 통과(새 `testCompositionGuidesKeepTheirGeometry`: 삼각형·역대각선 직교, 대각선 45°, 선이 틀 안, 나선 눈 위치, 가로/세로). 앱 빌드 `** TEST BUILD SUCCEEDED **`(`/private/tmp/SG2801-devlogs/COMPGRID1112-build.log`).
- iPhone 11 화면(`-ShotGuideUITestNoPreferencePersistence -camera.gridPreset <이름>`): 6종 모두 의도한 모양. `build/validation/COMPGRID1112/guides-on-ip11.png`.
- 발견(기존 문제): 그리드가 미리보기 밖으로 넘어감 → GRIDPLACE1112에서 고침. 기존 황금 나선은 매끈한 나선이 아니라 오목한 호가 뾰족하게 만나는 모양.
- 미확인: 메뉴에서 손으로 고르기, 가로 화면, iPhone 18.

### GRIDSLOW1111 그리드 메뉴 열림 측정 (2026-11-11, iPhone 11 Pro, Debug)

- 프로브: 그리드 버튼을 누른 때(또는 `-ShotGuideUITestGridMenuProbe`가 연 때)부터 메뉴 내용이 붙을 때(`appear_ms`), 그 뒤 메인 스레드가 빌 때(`main_free_ms`). 로그 `grid_menu_opened`. 명령 `xcrun devicectl device process launch --device 00008030-001628201AD2802E --terminate-existing com.taption.shotguide -- -ShotGuideUITestGridMenuProbe`.
- 결과(12회, 첫 회와 나머지 중앙값, ms): 지금 메뉴 첫 291 / 이후 149. `ViewThatFits` 뺀 판 173 / 122. 내용을 글자 하나로 바꾼 판 105 / 78. 즉 팝오버 표시와 부모 화면 재계산이 약 78 ms, 메뉴 내용이 약 71 ms이고 그중 `ViewThatFits`의 이중 배치가 약 27 ms.
- 결과 `build/validation/GRIDSLOW1111/ip11-grid-menu.json`. 임시 실험 스위치는 지웠고 측정 로그와 프로브는 남김.
- 수정(사용자 요청): 그리드 메뉴는 내용을 한 번만 배치(`CameraBoundedScrollContent(singlePass:)`, 스크롤 뷰 높이 = 내용 높이, 상한에서 스크롤). 열림 상태를 `CameraGridMenuButton`으로 옮겨 컨트롤 화면 전체가 다시 계산되지 않음. 닫기는 메뉴의 선택 동작이 직접 함.
- 수정 후(같은 프로브, 23:35): 첫 회 231 ms(전 291), 이후 중앙값 118.5 ms(전 149), 내용 붙기까지 67 ms(전 94). 약 21% 빨라짐. 메뉴가 열린 화면 `build/validation/GRIDSLOW1111/menu-open-after-fix.png`(두 열 정상, 높이 상한에서 오른쪽 열 스크롤).
- 2차(사용자 "더 줄여"): 부분별 실험(모두 팝오버로 뜨는 것을 화면으로 확인, 중앙값). 지금 118.5 ms, 팝오버 장식(`CameraPopoverChrome`) 뺌 101.8(첫 회 267→142), 테두리 선 뺌 112.7. 메뉴 내용과 그림자는 거의 0. 장식을 빼면 시스템 말풍선·화살표가 돌아와 빼지 않고, 장식이 붙을 때·나타나기 전·나타난 뒤 매번 같은 값을 다시 쓰던 것을 바뀐 값만 쓰게 고침.
- 최종(00:10, 2회): 첫 회 164~165 ms(원래 291), 이후 중앙값 119 ms(원래 149). 메뉴 화면 `build/validation/GRIDSLOW1111/menu-open-final.png`, 변형 비교 `chrome-border-variants.png`.
- 실수 기록: 1차 실험 판 일부가 팝오버 유지 설정 없이 전체 화면 시트로 떠서(사용자 지적) 그 값은 버리고 다시 쟀음. "그림자 24 ms"도 그 실험 방식 탓의 잘못된 판정이라 그림자는 되돌림.
- GRIDINVIEW1112(사용자 "바꿔", 2026-11-12): 시스템 팝오버 대신 컨트롤 화면 안에서 버튼 바로 아래에 직접 그림(`CameraGridMenuLayer`, 위치는 anchor). 메뉴 밖을 누르면 닫힘. 모양(유리·테두리·그림자·폭 330)은 같음. 열림 상태는 `CameraGridMenuState`이고 카메라 화면은 읽지 않으며, 열린 동안만 `CameraGridMenuLift`가 컨트롤을 상태 표시 층 위로 올림(처음엔 "Retry previous mode" 알림이 메뉴를 가렸음).
- 최종(00:21, iPhone 11 Debug, 2회): 첫 회 159~165 ms(원래 291), 이후 중앙값 92~93 ms(원래 149). 화면 `build/validation/GRIDSLOW1111/menu-in-view.png`.
- 미확인: 손가락으로 메뉴 밖 눌러 닫기, 둘째 화면의 사진 선택기, 가로 화면 위치, iPhone 18·Release.
- 미확인: iPhone 18·Release 빌드.

### OVLTAP1111 미리보기에서 커스텀 그리드 선을 누르면 편집기 (2026-11-11, 기기 미확인)

- 변경: 화면에 보이는 커스텀 그리드의 선 양옆 9 pt 띠만 터치 영역(`CameraOverlayTapTarget`, 그리기와 같은 `projectedPaths`). 선 위를 누르면 그 슬롯의 편집기가 열리고 띠 밖은 초점 터치 그대로. 녹화·처리 중, Multi Camera·Dual Aspect·Multi Photo에서는 꺼짐. 로그 `overlay_grid_preview_tapped`.
- 빌드: `** TEST BUILD SUCCEEDED **`, `/private/tmp/SG2801-devlogs/OVLTAP1111-build.log`. 실기기 터치 확인 미실행.

### LUTSTEP1111 고사양 LUT를 새 계산 방식 필터로 한정, 새 필터 5개 (2026-11-11)

- 요청: 고사양은 기존 필터에 없던 계산(색상 단계 반올림·특정 단계만 남기기, 흰색·검정·회색 쪽으로 반올림, 스펙트럼 영역 뒤집기·겹치기)으로 만든 필터만. 포토샵 수동 보정 느낌. 단순 색 변환은 일반.
- 변경: 공식 항 추가 `hueSteps`·`hueStepOffset`·`hueStepMask`·`droppedChroma`·`stepSharpness`·`toneSteps`·`toneBias`·`toneStepStrength`·`toneTowardMiddle`·`foldHue`·`foldWidth`·`foldOverlaps`. Swift 공식, Core Image 커널(stepped 변형), Metal 셰이더, 셰이더 미러 테스트에 같은 계산. 고사양 판정 = 이 항을 쓰는 필터(`isStepped`). 기존 필터는 모두 일반(표) 방식으로 되돌림.
- 새 필터(iPhone 18 Pro·Pro Max에서만 목록 노출, CPU 아이콘·로컬 톤): Athens(흑백 흰색 강조), Edinburgh(흑백 검정 강조), London(흑백 회색 강조), Seville(12단계 중 빨강·주황·노랑·파랑만), Marseille(파랑을 청록에 접어 겹침). 비교 `build/validation/LUTSTEP1111/new_ref.png`, `new_rose.png`.
- 테스트: `swift test --package-path Packages/CameraLUTKit --jobs 4` 71개 실패 0, 건너뜀 5(`/private/tmp/SG2801-devlogs/LUTSTEP1111-lutkit-tests.log`). 커널과 Swift 일치, 셰이더 사본 일치, 흰/검/회 비율, 색 빈칸·접기, 목록 노출 규칙.
- iPhone 18 프로브(부분): Athens·Edinburgh 픽셀 방식 평균 ΔE 0.02~0.03, p99 0.38. 4K 비용 p50 2.1~2.6 ms, p95 최대 4.8 ms. London·Seville·Marseille 색 일치는 177행에서 멈춰(폰 사용 중으로 보임) 중단. `build/validation/LUTSTEP1111/parity-420f-partial.json`.
- 미확인: London·Seville·Marseille 기기 색 일치, 실제 녹화·미리보기 눈 확인, 10비트·HLG.

### DUBLIN1111 Dublin 특색 강화 (2026-11-11)

- 원인: 초록 선택 범위가 색상 145°±30°라 흔한 나뭇잎 초록(110~130°)이 빠지고 회색 대비가 약함(0.04).
- 변경: 노란 초록(120°)을 에메랄드로 22° 돌려 합류, 초록 채도 1.8~1.9, 조금 어둡게, 회색 대비 0.2. 비교 `build/validation/DUBLIN1111/dublin_compare.png`. 엔진 테스트 통과. 기기 미확인.

### OVLSEG1111 그리드 편집기: 선택 옆 +/삭제, 선 이동 (2026-11-11, 기기 미확인)

- 변경: 점·선·도형을 선택하면 바로 옆에 [+][삭제]가 뜸(점: 옆 구간에 점 추가·점 삭제, 선: 가운데에 점 추가·도형 삭제, 도형: 가장 긴 선에 추가·도형 삭제, 길게 누르면 도형 삭제). 아래 도구 막대의 ⊕와 휴지통은 제거(같은 기능 두 곳 금지). 선택된 도형의 선을 누르면 선이 선택되고(청록 강조) 끌면 양 끝 점이 함께 이동. 처음 누른 도형은 전처럼 통째로 이동. 곡선·원·밀집 자유곡선은 선 선택 제외. 식별자 `overlayGrid.delete`·`overlayGrid.addPoint` 유지.
- 빌드: `** TEST BUILD SUCCEEDED **`, `/private/tmp/SG2801-devlogs/OVLSEG1111-build.log`. 실기기 조작과 UI 테스트 미실행(도구 막대 스와이프로 삭제 버튼을 찾던 테스트는 손봐야 할 수 있음).

### LUTPIXEL1111·LUTTONE1111 고사양 LUT (2026-11-11, iPhone 18 Pro Max)

- 요청: 고사양 폰 전용 LUT(사용자 선택: 실시간 픽셀 공식, iPhone 18 Pro·Pro Max만), CPU 아이콘, 기존 LUT에 없는 특별한 실시간 효과.
- 변경: 공식 필터(그림 스타일 제외)를 실시간 셰이더가 픽셀마다 계산(`liveLUTRecipe`, 센서 보정 포함). 로컬 톤(입체감) 마무리 추가, 사진·사후 처리는 Core Image, 실시간은 기존 빛 번짐 파이프라인 재사용. 기종 표 `gradesFormulaPerPixel`, 엔진 스위치 `CameraLUTHighPerformance`(기본 꺼짐), LUT 목록 `cpu` 아이콘(접근성 "High-performance"). 엔진 공개 API는 추가만 함(`shaderParameters`, `CameraLUTHighPerformance`, `CameraLUTFinish.localTone`).
- 호스트 테스트: `swift test --package-path Packages/CameraLUTKit --jobs 4` 68개 실패 0, 건너뜀 5(`/private/tmp/SG2801-devlogs/LUTTONE1111-lutkit-tests.log`). 셰이더 Swift 사본이 모든 공식 필터에서 공식과 상대 오차 0.2% 미만, 로컬 톤의 어두운 영역 열림·밝은 영역 유지·톤 순서. `swift test --package-path ShotGuideCameraKit --filter DeviceHealthKitTests` 통과(18 Pro만 켜짐).
- iPhone 18 일치 프로브(`-ShotGuideUITestPerformance -ShotGuideUITestLiveLUTParity 420f`, 392행, 발열 nominal): 공식 필터 21개 모두 Core Image 대비 픽셀 방식 평균 ΔE 0.06~0.22(표 방식 0.07~0.39), p99 최대 2.3(표 방식 5.1), 105쌍 중 100쌍이 표 방식보다 가까움. 그림 스타일 8개는 원래 실시간 대상이 아니라 표 방식 ΔE가 큼(기존과 동일). 결과 `build/validation/LUTPIXEL1111/parity-420f.json`.
- 4K 프레임 비용(로컬 톤 포함): 픽셀 방식 p50 2.2~3.8 ms, p95 최대 4.5 ms. 표 방식 1.6 / 3.6 ms. 4K60 한 프레임은 16.7 ms.
- 실제 녹화(Sapporo 4K60 10초, `-camera.output.storagePolicy processedOnly`): `lut_live_grader_prepared mode=per_pixel`, grade 617/617, 놓침 0, 기록 616/617, 저장 0.23초, Stop 뒤 재준비 0.38초. 프로브 결과 파일은 `failed`(phase record_start)로 남았는데 녹화·저장·재준비가 모두 정상이라 판정 원인 미확인. `build/validation/LUTPIXEL1111/rec2-measurements.json`. 원본+보정본 설정에서는 기존 규칙대로 사후 처리로 감(첫 녹화).
- 로컬 톤 화면 비교(Mac, 사용자 사진): `build/validation/LUTPIXEL1111/local_tone_jeju.png`.
- 미확인: 저장된 영상과 미리보기의 눈 확인, 10비트·HLG 일치(이번엔 420f만), 장시간 발열, iPhone 18 Pro(19,2), 수평 보정 Multi Camera는 사후 처리로 감, `ShotGuideTests` 미실행.

### VIDLIVE1112 영상 LUT는 실시간으로 입혀지는 것만, 저장은 LUT 영상 하나 (2026-11-12, iPhone 18 확인)

- 사용자 요청: LUT를 켜고 영상을 찍으면 묻지 않고 LUT 영상이 저장. 따로 인코딩해야 하는 LUT는 영상에서 사용 불가. 선택: "LUT 켜면 표준 보정", "LUT 영상만 저장".
- 영상 모드(Video, 단일 센서 Creator, 공유 센서 Dual Aspect)에서 실시간으로 못 입히는 look(Seoul처럼 뽀샤시·스타일 마무리가 있는 것, 사진 전용, 그 기기·fps에서 `LiveLUTPolicy`가 막는 것, ProRes·시간 경과·지역 LUT·조리개·노이즈 제거 조합)은 목록에서 흐리게 표시되고 고를 수 없음. Multi Camera·dualCapture는 실시간 PiP 합성일 때만 허용. 사진 아이콘은 영상에 못 쓰는 look 전부에 표시.
- 촬영 끝 사후 LUT 내보내기와 마무리 질문을 영상 LUT에서 제거(Multi Camera 마무리는 그대로). 실시간으로 입힌 영상이면 원본을 따로 남기지 않음.
- 손떨림 보정: LUT가 켜지면 1초 늦게 나오는 보정(cinematicExtended 계열)을 빼고 표준 보정으로. 그 보정 단계에서는 실시간 LUT가 꺼졌기 때문.
- 실기기(iPhone 18 Pro Max, 4K30, Helsinki, 저장 정책 originalAndProcessed, 10초):
  - 보정 끔: `lut_live_bake_finished` 303프레임, 놓친 프레임 0, 1개 저장 0.27초, 마무리 질문 없음. `/private/tmp/SG2801-devlogs/VIDLIVE1112/m1.json`, `run1.jsonl`.
  - 보정 On(auto): look 적용 뒤 `stabilization_resolved` candidates `standard`, applied_mode 1(look 적용 전엔 cinematicExtended). 307프레임 실시간, 놓친 프레임 0, `awaits_finish_approval false`, `video_originals_saved asset_count 1` 0.26초, 사진 앱 영상 1개, 305프레임 30fps. `/private/tmp/SG2801-devlogs/VIDLIVE1112/r3-measurements.json`, `r3-diagnostics.jsonl`.
  - 명령: `xcrun devicectl device process launch --device 00008160-000E195A1140000A --terminate-existing com.taption.shotguide -- -ShotGuideUITestPerformance -ShotGuideUITestRecordingRepeat -ShotGuideUITestRecordingLongRun -ShotGuideUITestPerformanceSoak -ShotGuideUITestNoPreferencePersistence -ShotGuideUITestMinimumFreeBytes 20000000000 -camera.output.storagePolicy originalAndProcessed -ShotGuideUITestRecordingCycles 1 -ShotGuideUITestRecordingResolution uhd4K -ShotGuideUITestRecordingMode video -ShotGuideUITestRecordingSeconds 10 -ShotGuideUITestRecordingWithoutHUD -ShotGuideUITestRecordingColorEffect -ShotGuideUITestRecordingLook shotguide-helsinki_blue -ShotGuideUITestRecordingStabilization auto`. 결과는 `Documents/PERF1011A1/<run>/`. 프로브는 `-ShotGuideUITestRecordingColorEffect`가 없으면 look을 고르지 않음.
- 테스트: `swift test --package-path ShotGuideCameraKit` 97개 실패 0(`LiveLUTStabilizationPolicyTests` 4개 추가, `/private/tmp/SG2801-devlogs/VIDLIVE1112-kit-tests.log`). 앱 빌드 `** TEST BUILD SUCCEEDED **`(`/private/tmp/SG2801-devlogs/VIDLIVE1112-build.log`).
- 미확인: 저장 영상 화면 눈 확인(로그상 실시간 grade 307프레임), 목록에서 흐린 look 화면 확인 [손], iPhone 11(4K60에서는 LUT 전부 사용 불가가 되는지), Action(보정 단계가 전부 lookahead라 LUT 선택 시 기존처럼 Action이 꺼짐), Multi Camera 실시간 PiP + LUT.

### PRINT1111·PHOTOONLY1111·NIGHT1111 Naples(낡은 인화 사진), 사진 전용 표시, Tromso(낮을 밤으로) (2026-11-11, 기기 미확인)

- Naples(`shotguide-naples_print`, 🇮🇹, Styles, 사진 전용): 누렇게 바랜 공식 + 그레인 + 마무리(닳은 종이 테두리, 가장자리부터의 변색, 얼룩, 빛샘, 먼지, 긁힘). 무늬는 짧은 변 기준이라 미리보기와 저장본이 같음. 날짜 도장은 기존 기능. 비교 `build/validation/CLOUDY1111/new_compare.jpg`.
- 사진 전용: `CameraLUTPresets.isPhotoOnly`(Naples 하나). LUT 목록에 `photo` 아이콘(접근성 "Photo only"). 영상을 찍는 모드에서는 미리보기와 촬영 모두 필터 없음(`lookAppliesInCurrentMode`). 나머지 필터는 모두 영상에 적용되어 아이콘 없음.
- Tromso(`shotguide-tromso_night`, 🇳🇴, Cool, 공식만, 영상에도 적용): 사용자 요청 "낮에 찍은 사진을 밤으로". 공식에 `exposure` 항(스톱 단위, 빛을 먼저 곱함)을 추가함. 기존 톤 항은 밝기에 더하는 방식이라 중간 톤을 충분히 못 내림. Swift 계산·Core Image 커널 앞단·Metal 셰이더·미러 테스트에 같은 계산. Tromso는 −2.1스톱, 대비 0.4, 채도 0.62, 파란 기. 사용자 지적("얼굴이 너무 어둡다")으로 피부색 범위만 밝기와 색을 되살림(어두운 머리는 제외되도록 밝기 하한을 둠). 원본 적용: 하늘 L 0.88→0.57, 바다 0.72→0.42, 산 0.49→0.23, 피부 0.73→0.59(수정 전 0.44). 비교 `build/validation/CLOUDY1111/night_compare.jpg`(원본, Tromso, 사용자의 플래시 보정본).
- 플래시(Ibiza)는 만들었다가 제거: 밝기·색은 사용자 사진과 맞췄으나(피부 0.84 대 0.83, 하늘 0.57 대 0.59) 피부 윤기와 입체감을 못 따라감. 사용자 기준("그 품질이 안 되면 만들지 말자")에 따라 필터, Vision 피사체 분리, 터치로 피사체 고르기, 선택 경계 표시를 모두 삭제. 그 사진은 AI로 빛을 다시 그린 것으로 보이며, 같은 품질에는 얼굴 형태를 추정해 빛을 다시 계산하는 모델이 필요. 마지막 결과 `build/validation/CLOUDY1111/flash_compare.jpg`, `flash_zoom.jpg`.
- 테스트: `swift test --package-path Packages/CameraLUTKit --jobs 4` 73개 실패 0, 건너뜀 5(`/private/tmp/SG2801-devlogs/NIGHT1111-lutkit-tests.log`). Tromso는 얼굴도 함께 처리되는 필터라 피부 보존 검사의 예외 목록에 넣음. `swift test --package-path Packages/CameraQualityKit --jobs 4` 종료 코드 0.
- 빌드: `** TEST BUILD SUCCEEDED **`, `/private/tmp/SG2801-devlogs/NIGHT1111-build.log`.
- 미확인: 실기기 전부(Naples 미리보기·저장 사진·아이콘·영상 모드에서 빠지는지, Tromso 미리보기·사진·영상·실시간 grade). 맑은 날 사진에서의 Tromso. 앱 look 목록 테스트(47개로 수정, 미실행).

### CLOUDY1111 흐린 날 사진 보정본 24장 대조, Nice 필터 추가 (2026-11-11, 기기 미확인)

- 요청: 흐린 날 원본 1장과 사람들이 보정한 24장(`~/Downloads/아카이브.zip`). 우리 필터와 비슷한 것은 손보고, 없는 것은 추려서 만들기.
- 방법: 원본과 24장의 하늘·바다·피부·튜브·산·수영장 영역을 OKLab으로 측정(`build/validation/CLOUDY1111/regions.txt`). 우리 공식 필터 전부를 원본에 엔진으로 렌더해 영역 거리로 가장 가까운 필터를 찾음. 보정본은 구도가 조금씩 달라 픽셀 단위가 아니라 영역 평균으로 비교.
- 결과: 24장 중 15장이 회색 하늘·바다를 파랗게 만든 것. 원본 하늘 채도 0.020, 바다 0.015인데 보정본은 0.04~0.15. 우리 필터는 채도 0.02 아래를 고르지 않아 아무것도 이 방향으로 가지 않았음(가장 가까운 Helsinki도 거리 0.31 이상).
- 새 필터 Nice(`shotguide-nice_azure`, 🇫🇷, Cool 묶음, Maldives 다음, 공식만, 모든 기종): 채도 0.004부터 옅은 파랑을 골라 2.6배, 회녹색 물은 파랑으로, 흰색은 차게, 피부는 밝고 따뜻하게, 검정은 내림. 원본 적용 결과 하늘 채도 0.020→0.059(보정본 0.043~0.069), 바다 0.015→0.048(0.029~0.074), 피부 밝기 0.73→0.81(0.80~0.84)·채도 0.057(0.062~0.070), 튜브 0.071(0.053~0.080). 비교 `build/validation/CLOUDY1111/nice_compare.jpg`(원본, Nice, 보정본 2장, Helsinki).
- 손본 것: Helsinki `skinProtection` 0.5→0.75. 파랗게 간 보정본은 모두 피부를 따뜻하게 뒀는데 Helsinki는 피부 채도를 0.048→0.026으로 뺐음(변경 후 0.036).
- 테스트: `swift test --package-path Packages/CameraLUTKit --jobs 4` 71개 실패 0, 건너뜀 5(`/private/tmp/SG2801-devlogs/CLOUDY1111-lutkit-tests.log`).
- 앱 빌드: 23:2x 첫 빌드는 메인 세션의 임시 코드(`CameraControlsView.swift:951`) 때문에 실패. 그 코드를 지운 뒤 23:31 빌드는 Nice 변경(23:23 저장)을 포함해 `** TEST BUILD SUCCEEDED **`, `/private/tmp/SG2801-devlogs/OVLTAP1111-build.log`.
- 미확인: 실기기, 맑은 날 사진에서 Nice가 과하지 않은지(기준 사진 한 장만 확인), 앱의 look 목록 테스트(Nice 추가, 미실행).

### LUTSAPPORO1111 Sapporo 필터 추가 (2026-11-11, 기기 미확인)

- 요청: 사용자가 준 원본·보정본 한 쌍(초록빛 방의 시계 → 크림 톤). 두 장을 픽셀 단위로 OKLab 비교: 초록 색조(색상 113~120°, 채도 0.045~0.07)가 모든 밝기에서 색상 90~96°, 채도 절반으로 바뀜. 밝기는 평균 L 0.58→0.73.
- 변경: 공식만 있는 look `shotguide-sapporo_cream`(이름 Sapporo, 사용자 확정, 🇯🇵, Clean 묶음, Jeju 다음). 큐브 파일 없음. 공개 API 변경 없음.
- 밝기: 그대로 맞추면 검정이 L 0.7까지 떠서(원본이 어둡게 찍힌 노출 차이) 검정 0.12 매트 띄움과 약한 중간 밝기 상승만 넣음. 노출은 카메라에 맡김.
- 결과(원본에 엔진 `filteredImage` 적용, Mac): 색상 118°→93°(보정본 92°), 채도 0.053→0.029(보정본 0.027), a·b 거리 0.0314→0.0061. 밝기 0.58→0.62(보정본 0.73). 비교 `build/validation/LUTSAPPORO1111/sapporo_vs_edit.png`(원본·필터·보정본).
- 일반 사진(`sapporo_reference.png`): 피부(색상 62°)·하늘·빨강 유지, 나뭇잎 초록은 베이지로 바뀜(보정본의 변환을 그대로 옮긴 결과). 밝기와 나뭇잎 처리는 사용자가 지금대로 확정.
- 테스트: `swift test --package-path Packages/CameraLUTKit --jobs 4` 63개 실패 0, 건너뜀 4(`/private/tmp/SG2801-devlogs/LUTSAPPORO1111-lutkit-tests.log`). 앱 빌드 `** TEST BUILD SUCCEEDED **`(`LUTSAPPORO1111-build.log`).
- 미확인: 실기기 미리보기·사진·영상, 실제 얼굴. 앱의 look 목록 테스트는 Sapporo를 넣어 고쳤지만 이번 빌드로는 미실행.

### LUTJEJU1111 Jeju 필터 추가 (2026-11-11, 기기 미확인)

- 요청: 사용자가 준 사진 5장(흰 담장의 여름 장미)의 느낌. 사진을 OKLab으로 측정: 검정 L 0.18~0.21(들뜸), 흰색 b −0.017(약간 푸름), 초록 색상 144~159°·어두움, 빨강 색상 25°·채도 0.17~0.18, 하늘 채도 0.03.
- 변경: 공식만 있는 look `shotguide-jeju_camellia`(이름 Jeju, 사용자 확정, 🇰🇷, Clean 묶음, Seoul 다음). 큐브 파일 없음. `CameraLUTRecipe.table`, `CameraLUTPresets`. 공개 API 변경 없음(BOKKI Filter는 목록을 읽어 자동 반영, Filter 빌드는 돌리지 않음).
- 렌더 확인(Mac, 엔진 `filteredImage`): `LUTRECIPE_SHEET_DIR=… LUTS_DIR=ShotGuide/LUTs REFERENCE=…/lut-reference.png swift test --package-path Packages/CameraLUTKit --filter testWriteComparisonWhenRequested`. 기준 이미지에서 검정 L 0.11→0.21, 초록 색상 117°→145°, 흰색 b −0.013→−0.021, 하늘 채도 0.044→0.039, 피부 색상 61°→56°. 전후 비교 `build/validation/LUTJEJU1111/jeju_compare.png`.
- 테스트: `swift test --package-path Packages/CameraLUTKit --jobs 4` 63개 실패 0, 건너뜀 4(`/private/tmp/SG2801-devlogs/LUTJEJU1111-lutkit-tests.log`). 다른 공식 look과의 구분, 톤 순서, 피부 보존, 색 계열 유지 검사 포함.
- 빌드: `** TEST BUILD SUCCEEDED **`, `/private/tmp/SG2801-devlogs/LUTJEJU1111-build.log`.
- 미확인: 실기기 미리보기·사진·영상, 실시간 grade, 실제 얼굴. `ShotGuideTests`의 look 목록 검사는 고쳤지만 미실행.

### GRIDHIER1111 그리드 메뉴 Overlay 숫자 우선 2단계 (2026-11-11, 기기 미확인)

- 요청: Overlay는 숫자를 고르면 다음 메뉴가 나오는 계층으로. 사용자 선택: 숫자를 누르면 그 Overlay를 켜고 다음 메뉴를 엶.
- 변경: `ShotGuide/CameraGridSettingsPanel.swift`. 첫 화면은 슬롯마다 한 줄(5줄, 이전 15줄). 둘째 화면은 `Show`, `Grid`+편집, `Photo`+삭제 또는 `Add Photo`. 기존 콜백만 사용, 새 기능 없음. Grid 쪽과 `Off` 두 줄은 그대로.
- 빌드: `** TEST BUILD SUCCEEDED **`, `/private/tmp/SG2801-devlogs/GRIDHIER1111-build.log`.
- 미확인: 실기기 화면과 조작. `ShotGuideUITests`의 Overlay 관련 UI 테스트는 이 변경 전부터 옛 동작(숫자 탭 = 편집기)을 기대하고 있어 맞지 않음(미수정).

### REVIEW1111 전체 코드 리뷰와 수정 (2026-11-11, 기기 미확인)

- 범위: 영역 6개 정적 리뷰(녹화·저장, Multi Camera, Horizon·오디오·간격 촬영, 사진·이미지 처리, LUT·미리보기, 보안·컨트롤러·UI). 발견 70여 건 중 코드로 다시 확인한 19건만 수정. 남은 것은 [docs/code-review-1111.md](docs/code-review-1111.md).
- 촬영 보존: 시스템이 끝낸 녹화를 사진 앱에 저장(`savesSystemEndedTake`, REVTOP1027 결정이 지연 저장 경로에서 무력화돼 있었음). Multi Camera 정지 꼬리 6초 시간 초과가 완성된 두 파일을 버리던 것을 반환으로 바꾸고, 세션이 멈추면 기다리지 않음. Live Photo 동영상 실패 시 사진은 유지. 화면비 자르기 교체를 삭제 후 이동에서 `replaceItemAt` 한 번으로.
- 사용자 파일: 실행 20초 뒤 정리가 `2025-06-trip.mov` 같은 Documents의 사용자 파일과 `CALIB1101` 보정 사진을 지우던 것 수정(요청 ID는 글자와 숫자가 모두 있어야 함).
- Horizon 녹화기: 오디오 입력이 잠깐 준비 안 될 때 대기열 맨 앞 샘플이 flush마다 복제되고 새 샘플이 먼저 들어가던 것 수정. `finish()` 취소 시 writer 정리.
- 설정: 읽을 수 없는 값이 한 모드에 있으면 모든 모드 설정이 초기화되던 것을 그 모드만 버리도록(원본 파일은 `mode-settings.corrupt-*`로 보존).
- 충돌 방어: OpenCV 파노라마 브리지에 C++ 예외 방어. Multi Camera Stop이 실패한 녹화에서 6초를 다 기다리던 것 수정. Horizon 저장 검증의 오디오 기대값을 촬영마다 초기화.
- 성능: 최근 촬영 썸네일 6곳을 원본 디코드에서 320px 다운샘플로. 녹화 시계(4 Hz)가 카메라 화면 전체를 다시 그리던 것을 라벨 하나로. Watch 앱이 없으면 0.5초마다 하던 썸네일 JPEG 인코딩 생략. LUT 선택 화면이 행·강도 단계마다 메인 스레드에서 1536×1024 PNG를 인코딩하던 것 제거.
- 보안: `.gitignore`에 `private_keys/`, `*.p8`, `*.p12`, `*.mobileprovision`. 진단 로그 폴더를 백업에서 제외. `photo_library_save_completed`의 `payload_bytes`가 항상 0이던 것 수정.
- 기각: "저널 없는 폴더에 영상이 있으면 보존" 제안은 완료된 촬영도 저널을 지우므로 저장 공간 정리를 막음. 적용하지 않고 backlog에 설계 메모로 남김.
- 빌드: `xcodebuild ... -configuration Debug build-for-testing` → `** TEST BUILD SUCCEEDED **`, `/private/tmp/SG2801-devlogs/REVIEW1111-build.log`.
- 호스트 테스트: `swift test --package-path ShotGuideCameraKit --jobs 4` 176개 실패 0(`REVIEW1111-kit-tests.log`), `swift test --package-path Packages/CameraQualityKit --jobs 4` 113개 실패 0, 건너뜀 5(`REVIEW1111-quality-tests.log`).
- iPhone 11 단위 테스트(21:51, GRIDHIER1111·LUTJEJU1111 포함 빌드): `xcodebuild test-without-building ... -only-testing:ShotGuideTests/CameraFeatureModelsTests -only-testing:ShotGuideTests/CameraModeSettingsStoreTests -only-testing:ShotGuideTests/CameraProcessingTests/testLUTSET0908BundledLooksAreCompleteAndDistinct`. 279개 중 3개 메서드 실패, 건너뜀 2. 로그 `/private/tmp/SG2801-devlogs/REVIEW1111-unit-ip11.log`.
  - 통과: `testREVIEW1111OneUnreadableModeDoesNotResetTheOthers`, `testSTORCLR1104OnlyCopiesAreNeverRemovedByDefault`(사용자 파일·CALIB1101 보존 검사 포함), 설정 저장소 전체.
  - `testLUTSET0908BundledLooksAreCompleteAndDistinct`: 모든 look의 큐브 크기를 33으로 기대해 공식만 쓰는 look(Kyoto, Zurich, Jeju 등, 2³)에서 실패. 사용자 선택으로 공식 look과 Custom을 크기 검사에서 제외, 나머지 검사는 유지. 고친 뒤 iPhone 11 단독 실행 통과.
  - `testCIBLK913A1RegionalPreviewTracksEffectiveSelection`, `testPRVCRS1003PreparingTransitionCancelsPendingRequestThenBindsReadyGeneration`: 변경 전 커밋 `c00087c`(임시 worktree 빌드)와 현재 빌드에서 각각 단독 2회씩 실행, 네 경우 모두 같은 단언으로 실패. 이번 변경과 무관한 기존 실패. 로그 `/private/tmp/SG2801-devlogs/REVIEW1111-compare/`(`base-*`, `current-*`).
- 미확인: 실기기 동작(오류 경로는 일부러 실패를 만들어야 함), iPhone 18, Release 빌드.

### MPCOMP1106 Multi Photo 합성 끄기 (iPhone 11급, 2026-11-06 21:50)

- 원인: 21:02 직접 촬영(빌드 122, Processed, Berlin)이 큐에 `Capture Again`으로 남음. 세 렌즈 촬영 시각이 0·586·969 ms로 50 ms 기준을 넘어 합성이 막혔고, 원본이 사진 앱에 없어 정리 대상이 아님. 이전 측정도 34장 모두 같은 이유(`b-matrix` 30, `fix11` 2, `m-outdef2` 2). 근거: `/private/tmp/SG2801-devlogs/q1106/manifest.json`.
- 변경: `DeviceFeatureTable.composesMultiPhoto`, A13 기종 끔. 꺼지면 합성 요청을 만들지 않음.
- 단위: `swift test --package-path ShotGuideCameraKit --filter DeviceFeatureTableTests` 3/3 통과.
- 실기기: `build/validation/LITE1103/combo.sh mpcomp11 build/validation/LITE1103/app-mpcomp/ShotGuide.app`. Processed 2장, Original+Processed 2장 모두 `durable_photo_job_full_contract`, 합성 불가 0, 저장 2.5~5.3초, 발열 serious. 로그 `multi_photo_capture_started composition=off` 4건. 새 작업 폴더 0개 남음. 결과 `build/validation/IP11NIGHT1101/mpcomp11/`.
- iPhone 18 (`IP11NIGHT1101/mpcomp18/`): 무효. 기기의 Multi Photo 선택이 광각 1개라 사진 1장만 찍힘(`selected_roles=backWide`). 1장짜리 작업은 저장 후 정리됐지만, 프로브가 합성 결과를 기다리다 시간 초과(Processed)와 `missingJob`(Original+Processed)으로 끝남. 첫 항목은 TestFlight 빌드 122로 실행됨. `-ShotGuideSelectAllMultiPhotoRoles`는 정의만 있고 읽는 코드가 없음.
- 미확인: iPhone 18 세 렌즈 합성 유지(새벽 전체 테스트로 미룸), 저장본 육안 확인. 21:02 항목은 iPhone 11에 그대로 있음.

### ALL11BENCH1106 전체 기능 점검 + PREPPH1106 (iPhone 11, 2026-11-07)

- 명령: `build/validation/LITE1103/combo.sh all11a` / `all11b build/validation/LITE1103/app-all11b/ShotGuide.app` / `all11c`, C7은 `prep11-before`·`prep11-after`. 결과 `build/validation/IP11NIGHT1101/<큐>/`, 표는 [docs/verification/LITE1103-IP11-BENCH.md](docs/verification/LITE1103-IP11-BENCH.md) "전체 기능 점검".
- 통과: Horizon+Action(±Berlin), HUD+Horizon(±Berlin), Dual Aspect+Berlin 2종, HDR 요청 2종, 초광각·망원·가로·강도 50%·FHD60(Berlin), 120/240 fps, Horizon 사진 10, Portrait 사진 10, Brussels 4K30·Seoul 4K60(원본 후 마무리 질문).
- 프로브 기준 문제: 간격 촬영은 오디오가 없어 실패 처리(저장 0.59초). iPhone 11에 없는 것: Cinematic.
- C7: 첫 사진 1.53·1.45초 → 1.39·1.27초. `photo_settings_prepared` 후 빌드에서만 확인.
- 미확인: HDR 실제 적용, Multi Camera·Dual Aspect 레이아웃, 10비트, RAW, 실제 얼굴, 오디오 장치, 저장본 육안 확인, iPhone 18의 C7.

## 2026-11-05~06 iPhone 18 Pro Max

색 비교 860건(HLG 평균 ΔE 최대 0.55), 실제 4K60 촬영 8개 LUT 저장, Horizon·Multi Camera 회귀 통과. Dual Aspect + Berlin 저장 56.6초 원인 미확인. 빌드 122: VALID, BOKKI CAM Internal 그룹 확인(테스터 화면 미확인), `build/validation/HOTFIX122/`.

## 2026-11-03 iPhone 18 Pro Max, 멀티카메라 LUT+HUD

결과: `build/validation/MULTILUT1103/HANDOVER.md`, `build/validation/IP11NIGHT1101/m18*`. 10분 4K30 실시간 합성 유지, 정지→저장 10.7초, 저장본 3개 3840×2160 HEVC 약 27.4 Mbps, 약 18,000프레임. Release 빌드와 직접 조작은 미확인. 실행한 테스트: CameraCore, `RealtimeVideoPairingPolicyTests`, ClearScene, CameraLUTKit 레시피·스타일. 전체 패키지 테스트와 `ShotGuideTests`는 이 변경에 돌리지 않았습니다.

## 2026-11-02 iPhone 18 Pro Max

결과: `build/validation/IP11NIGHT1101/p18*`, `build/validation/LUTRECIPE1102/ip18-*.json`. 저장 규칙과 레시피 4K30 실시간은 통과, 일반 영상 20초의 기기 검증 실패는 남았습니다(`docs/backlog.md`).
