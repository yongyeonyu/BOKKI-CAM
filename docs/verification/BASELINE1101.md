# BASELINE1101 — iPhone 11 Pro 기준선 (ARCHHW1031 S1·S2·S3 공통 비교 기준)

- 측정: 2026-10-31 23:53 ~ 2026-11-01 KST, S2 세션.
- 기기: iPhone 11 Pro `00008030-001628201AD2802E`(iPhone12,3, iOS 27.2 24B119), USB 연결·충전 중(배터리 100%, 상태 3=full) → **배터리 감소량은 이 조건에서 측정 불가**(대기).
- 소스: `main` `4e5b584`, 깨끗한 트리. Debug(`-Onone`, `SHOTGUIDE_RECORDING_ACCEPTANCE`) 빌드.
  - 빌드: `xcodebuild -project "BOKKI CAM.xcodeproj" -scheme "BOKKI CAM" -configuration Debug -destination platform=iOS,id=00008030-001628201AD2802E -derivedDataPath /private/tmp/HZBLK92301-device-derived -jobs 4 -allowProvisioningUpdates -skipPackagePluginValidation -skipMacroValidation "OTHER_SWIFT_FLAGS=\$(inherited) -Xfrontend -disable-sandbox" build` → `** BUILD SUCCEEDED **` (`/private/tmp/SG2801-devlogs/S2-baseline-build.log`).
  - 기준 앱 사본(재설치용): `/private/tmp/SG2801-devlogs/S2HW/baseline-ShotGuide.app`. 같은 앱을 다시 설치해 A/B 기준으로 쓴다.
- 장면: 기기를 같은 자리에 둔 채(어두운 실내, 화면에 거의 균일한 회갈색) 측정. 전후 비교도 같은 자리·같은 인자로 한다.
- 주의: 같은 시간에 다른 프로젝트(TaptionPlan) 세션이 같은 iPhone 11에 `devicectl --console`로 앱을 붙여 두고 있었다. 측정 중 BOKKI CAM이 전면에 있었음을 스크린샷으로 확인(`base-matrix/check1.png`).

## 1. 전체 매트릭스 (IP11OPT001 `full_camera_matrix`)
명령:
```
xcrun devicectl device process launch --terminate-existing --device 00008030-001628201AD2802E com.taption.shotguide -- -ShotGuideInitialMode photo -ShotGuideUITestPerformance -ShotGuideUITestNoPreferencePersistence -ShotGuideUITestCaptureReliability -camera.video.horizonLockMode off -camera.audio.enhancedMicrophoneEnabled NO -camera.hdr NO -camera.timeLapse.interval 0 -camera.video.captureFraming automatic
```
결과: `status=completed`, 모드 20/20·렌즈 20/20·원본 저장 5/5 완료. 산출물 `/private/tmp/SG2801-devlogs/S2HW/base-matrix/docs/0BF62EED-8AEB-4CE2-84EF-44F36AA614F3/measurements.json`, 진단 `base-matrix/camera-latest.jsonl`. 시작 열 상태 nominal(0), 종료 fair(1).

| 항목 | 값 |
|---|---|
| 앱 시작 → 유효 미리보기 (`camera_start_to_valid_preview`, 네이티브 레이어) | 2,533 ms |
| 앱 시작 → LUT 준비 | 6,032 ms |
| 모드 전환 (`mode_graph_ready`, 20회) 중앙값 / 최대 | **632 ms** / 1,327 ms |
| └ photo→video / video→photo | 451·557 / 624·621 ms |
| └ photo→creator / creator→photo | 673·575 / 695·1,291 ms |
| └ photo→dualCapture / dualCapture→photo | 591·606 / 1,327·1,285 ms |
| └ photo→multiPhoto / multiPhoto→photo | 881·922 / 815·799 ms |
| └ photo→dualAspect / dualAspect→photo | 641·587 / 561·548 ms |
| 렌즈 전환 (`lens_graph_ready`, 20회) 중앙값 / 최대 | 531 / 609 ms |
| 사진 셔터 → 보관함 (`photo_to_library`, 10회) 첫 장 / 중앙값 / 최대 | **1,391 ms** / 868 ms / 1,914 ms |
| 녹화 시작 (`record_start`, 5회) 중앙값 / 최대 | 321 / 438 ms |
| 정지 → 원본 저장 (Horizon off 3회 / on 2회) | 1,237–1,292 / 779–801 ms |
| 프로세스 peak RSS (매트릭스 전체) | 393.4 MB (footprint 165.3 MB) |

### 미리보기 60초 (Video, 4032×3024@30, 안정화 auto)
| 항목 | Horizon off | Horizon on |
|---|---|---|
| 전달 프레임 / 기대 | 1,797 / 1,800 | 1,800 / 1,800 |
| 프레임 간격 p95 / 최대 | 33.4 / 133.3 ms | 33.3 / 33.3 ms |
| PTS 기준 누락 추정 | 3 | 0 |
| 콜백 처리 p95 | 0.125 ms | **9.75 ms** |
| 캡처→콜백 p95 | 74.4 ms | 74.5 ms |
| CPU 시간 / 60 s | 24.8 s | 30.4 s |
| peak RSS | 289.4 MB | 296.6 MB |

### 미리보기 경로 (진단 `preview_frame_delivery_policy`, 적용 이벤트)
- photo·creator·dualCapture·multiPhoto 기본: `native_layer`, 센서 드라이버 프레임 전달 꺼짐 → **H1 CPU 복사 없음**.
- video(Horizon/분석 사용 시)·dualAspect·photo 일부: `data_output` + `thermalLimitedPreview` → 센서 드라이버가 매 프레임 전체 해상도를 앱 풀로 복사(H1 대상).

## 2. 10분 녹화 소크 (PERF1011A1)
명령:
```
xcrun devicectl device process launch --terminate-existing --device 00008030-001628201AD2802E com.taption.shotguide -- -ShotGuideUITestPerformance -ShotGuideUITestRecordingRepeat -ShotGuideUITestRecordingLongRun -ShotGuideUITestPerformanceSoak -ShotGuideUITestNoPreferencePersistence -ShotGuideUITestRecordingMode video -ShotGuideUITestRecordingCycles 1 -ShotGuideUITestRecordingSeconds 600 -ShotGuideUITestMinimumFreeBytes 6000000000
```
- 첫 시도(2026-10-31 23:59)는 무효: 시작 직후 다른 프로젝트 앱과 S3 빌드 설치가 기기를 차지해 BOKKI CAM이 백그라운드로 밀렸다(`base-soak10-INVALID-backgrounded/`).
- 유효 기준 소크(2026-11-01 01:49, 같은 기준 앱 재설치, 장면은 §1과 다른 밝은 책상 위): 600.38 s, 18,008프레임, 30.000 fps, 3024×4032, 누락 추정 6, PTS 역행 0, 간격 p95 33.4 ms / 최대 133.3 ms, 콜백 p95 3.5 ms, CPU 260.1 s, peak RSS 241.5 MB, 열 nominal → fair(serious 없음), 정지→원본 저장 5,809 ms. 산출물 `/private/tmp/SG2801-devlogs/S2HW/ab-A-soak/run/33CE70B9-A63E-43F2-8BA1-99052842DA60/`. 프로브 `failed`는 저장 자산 확인기의 기존 문제(녹화·저장은 정상).

## 1b. 같은 장면 재측정 (2026-11-01 00:50, 기기 위치가 바뀐 뒤)
- 기기가 다른 세션 작업 중 옮겨져 장면이 바뀌었으므로 A/B 비교는 S2-HWPATH §2(`git show 1903d9a:docs/verification/S2-HWPATH.md`)의 같은 장면 연속 측정(기준 앱 재설치)을 쓴다. 그 기준값: 모드 전환 중앙값 668 ms, 첫 사진 2,365 ms(중앙값 1,680), peak RSS 396.7 MB.

## 3. 이 기준선으로 말할 수 없는 것
- 배터리 감소: 충전 중이라 측정 불가.
- 멀티캠 PiP 녹화(H1 녹화 FIFO·H10) 수치: 이 매트릭스의 녹화는 단일 카메라 Video뿐이다.
- Release(-O) 수치: 모든 수치는 Debug(-Onone). 전후 비교는 같은 구성으로만 한다.
- `mode_stable_preview`(새 프레임 3장 확인)는 기존 센서 탭 경로가 있는 2회만 측정됨(`fresh_preview_complete=false`는 프로브 설계상 네이티브 레이어 경로를 세지 않기 때문).
