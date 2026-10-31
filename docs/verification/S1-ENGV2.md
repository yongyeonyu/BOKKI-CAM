# S1-ENGV2 — 캡처 엔진 P1·P2 검증 (ARCHHW1031, 2026-11-01)

브랜치 `claude/s1-capture-engine-8cd4e1`, 측정 소스 `2d3c42b`. 설계와 범위는 ADR `docs/review-2026-10-31/ARCHHW1031-structure-and-hw-resources.md`의 "진행 기록 — S1 엔진".

## 1. 호스트 테스트
| 명령 | 결과 | 로그 |
|---|---|---|
| `cd ShotGuideCameraKit && swift test` | exit 0, 실패 0, 통과 케이스 923 | `/private/tmp/SG2801-devlogs/S1-sgck-swifttest.log` |
| `cd ShotGuideCameraKit && swift test --filter CaptureEngineTests` (마지막 변경 뒤 재실행) | 38/38 통과 | — |
| `cd Packages/CameraQualityKit && swift test` | exit 0, 실패 0 (`CameraGPUResourcesTests` 6개 포함) | `/private/tmp/SG2801-devlogs/S1-cqk-swifttest.log` |

## 2. 앱 빌드
`xcodebuild -project "BOKKI CAM.xcodeproj" -scheme "BOKKI CAM" -configuration Debug -destination platform=iOS,id=00008030-001628201AD2802E -derivedDataPath /private/tmp/HZBLK92301-device-derived -jobs 4 -allowProvisioningUpdates -skipPackagePluginValidation -skipMacroValidation "OTHER_SWIFT_FLAGS=\$(inherited) -Xfrontend -disable-sandbox" build` → `** BUILD SUCCEEDED **` (`/private/tmp/SG2801-devlogs/S1-engv2-build6.log`, `/tmp/bokki-build.lock` 사용). 측정에 쓴 앱 사본: `/private/tmp/SG2801-devlogs/S1ENGV2/s1-engv2-ShotGuide.app`.

## 3. iPhone 11 Pro A/B (같은 빌드, `-CaptureEngineV2` on/off)
- 기기 `00008030-001628201AD2802E`, iOS 27.2, USB 충전 중, 같은 자리(책상 위, 실내). 순서: on → off → on → off (2026-10-31 16:43–16:48 UTC). `/tmp/bokki-device-…lock` 사용.
- 실행: `xcrun devicectl device process launch --terminate-existing --device 00008030-001628201AD2802E com.taption.shotguide -- -ShotGuideInitialMode photo -ShotGuideUITestCameraPosition back -ShotGuideUITestNoPreferencePersistence -camera.video.horizonLockMode off -camera.audio.enhancedMicrophoneEnabled NO -camera.hdr NO -camera.livePhoto '<false/>' -camera.timeLapse.interval 0 -camera.video.captureFraming automatic -CaptureEngineV2Probe [-CaptureEngineV2]`
- 수집: `devicectl device copy from … Documents/ENGV2`, `… Library/Application Support/ShotGuide/Diagnostics/camera-latest.jsonl`. 산출물 `/private/tmp/SG2801-devlogs/S1ENGV2/{abON1,abOFF1,abON2,abOFF2}/` (run.txt, measurements.json, camera-latest.jsonl, screen-early/end.png).
- 각 실행의 진단 세션 안에서: 열 상태 nominal 유지, 백그라운드·중단 이벤트 0, `stray_capture_session_stopped` 0. off 실행의 `engine_v2_*` 이벤트는 프로브 종료 기록 1건뿐이다 → 기본 경로에서 엔진은 움직이지 않는다.
- Live Photo는 두 쪽 모두 껐다. 켜 두면 V2가 요청을 기존 서비스로 넘긴다(`engine_v2_ineligible reason=live_photo`, on1·on2 실행에서 확인).

| 항목 | V2 on (run 1 / 2) | V1 off (run 1 / 2) | 측정 방식 |
|---|---|---|---|
| 프로세스 시작 → 첫 준비 | 1,573 / 1,483 ms | 1,854 / 1,719 ms | 프로브, 프로세스 시작 시각 → 컨트롤러 ready |
| Photo↔Video 전환 10회 중앙값 | **222 / 218 ms** | **525 / 515 ms** | 진단 로그 `camera_mode_change_requested` → `camera_start_ready` (`log_host_seconds`) |
| 같은 항목 p95 / 최대 | 270 / 273 ms | 654 / 654 ms | 〃 |
| 엔진 내부(구성+실행 대기) | change `reconfigure(±audio,movie)`, configure 4–14 ms, 실행 대기 ~205 ms | — | `engine_v2_ready` |
| Video 60 s 프레임 간격 중앙값 / p95 / 최대 | 33.33 / 33.34 / 33.35 ms, 1,802 프레임, 1.5배 초과 0 | 이 프로브로는 미측정(아래) | FrameBus 참조 소비자(PTS) |
| FrameBus 복사 | 0회 (참조 전달만) | — | `bus_copies` |

- V1 프레임 간격: 이번 프로브는 V1에 프레임 탭을 붙이지 않는다(붙이면 V1 그래프가 바뀜). 참고값은 S2 기준선 BASELINE1101 `preview_60s` Horizon off — p95 33.4 ms, 최대 133.3 ms, 누락 추정 3(같은 4032×3024@30 Video, 다른 시각·빌드 `4e5b584`). 같은 빌드에서의 V1 프레임 간격 A/B는 **대기**.
- V2의 프레임 측정은 video-data 출력을 추가한 상태의 값이다(프로브가 켜져 있을 때만 추가됨). 미리보기 레이어 자체의 표시 간격은 측정하지 않았다.

### 저장본 (V2 on, 두 실행 모두)
| 항목 | 결과 |
|---|---|
| 사진 | 엔진 `AVCapturePhotoOutput` HEVC, maxPhotoDimensions 4032×3024(요청 4032×3024) → 기존 `CameraPhotoLibraryImporter.stagePhotoToLibrary` + `commitPhotoSave` → 보관함 자산 존재, 3024×4032. 셔터→데이터 469 / 461 ms |
| 영상 | 엔진 `AVCaptureMovieFileOutput` 5 s → 파일 4032×3024, 30.01 fps, 회전 90°, 오디오 1트랙 → `saveVideoToLibrary` true, 보관함 영상 수 +1, 최신 자산 3024×4032. run 2는 최신 자산 길이 5.132 s = 파일 길이와 일치 |
- 보관함 최신 영상의 `creationDate`가 녹화 시작보다 앞서 기록되어 `library_created_after_start=false`로 나왔다(run 1의 최신 자산 길이 5.198 s는 직전 실행 on5의 영상일 수 있음). 저장 근거는 영상 수 +1과 run 2의 길이 일치로 본다.
- V1 경로의 사진·영상 저장은 이번에 다시 하지 않았다(기본 경로 코드 변경 없음, S2 기준선의 `photo_to_library`·`record_stop_to_originals_saved`가 참고값).

## 4. 확인한 결함 수정
- **야간 노출 상한 복원**(단일 카메라 서비스는 취소 시 복원하지 않음): 엔진 `SceneMonitor`가 정지·렌즈 변경·야간 해제·취소 모두에서 상한과 사용자 바이어스를 되돌린다. 호스트 테스트 `testENGV2SCN01CancelAtNightRestoresTheDevice` 외 4개. **기기에서 야간 진입→복원 장면은 미검증**(측정 장면이 밝았음, `engine_v2_night_*` 이벤트 없음).
- 측정 중 찾아 고친 것: ① 앱의 stray-session 감시가 엔진 세션을 "unknown"으로 보고 400 ms 뒤 정지시킴 → 엔진 `owns(_:)`와 `sessionName`의 `engine_v2` 1줄. ② 엔진 사진 포맷이 192×144를 고름 → 기존 `StillModeFormatSelectionPolicy` 사용. ③ V2 경로에서 capability가 비어 모드 전환이 거부됨 → 같은 discovery로 capability 게시.

## 5. 미검증·남은 것
- iPhone 18 Pro Max: 미실행(다른 세션이 기기 잠금 보유).
- V2 경로 UI: 상태 칩이 "Checking · Pending"으로 남는다(활성 포맷 readback 미게시). UI의 셔터·녹화 버튼은 P2에서 기존 서비스로 가므로 V2에서 동작하지 않는다 → P3(RecordingPipeline)에서 연결.
- 엔진이 아직 적용하지 않는 설정(안정화·코덱·줌·수동 노출/초점/WB)은 `engine_v2_unapplied_settings`로 기록만 한다. 이번 측정에서는 stabilization=auto, video_codec=hevc가 기록됐다 — V2 영상에는 안정화가 적용되지 않은 상태라 V1과 화질 조건이 완전히 같지는 않다.
- `systemPressureState` 관찰: 기기에서 nominal↔fair 이벤트 기록 확인(on3), 계획 변화(serious 이상)는 미발생.
- 열·CPU·메모리·배터리: 미측정.
