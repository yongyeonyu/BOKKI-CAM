# 남은 작업·실기기 테스트 (2026-11-18 기준)

남은 작업, 실기기 테스트, 현재 테스트 현황을 이 파일 한 곳에 둡니다. 완료하고 검증까지 끝난 항목은 지웁니다(이력은 git). 작업 기준 브랜치는 `main`입니다.

- 기기: [11] iPhone 11 Pro, [18] iPhone 18 Pro Max, [손] 대표님 조작 필요. **불확실:** 오래된 기록이라 지금 코드에서 아직 유효한지 확인하지 못한 항목, 처리 전에 재현부터 합니다.
- 각 줄 앞 라벨은 출처(리뷰·작업 ID), 끝 괄호는 근거입니다. `파일:줄`은 `1903d9a` 시점 파일(`git show 1903d9a:<파일>`), 11/3 이후 `test.md 항목명`은 `git show 5a5ab11:test.md`, 11/16에 지운 리뷰·점검·결정 문서(code-review-1107·1111, audit-2026-11-13, qa-release-2026-11-14, hand-check-127, decisions-1105·1107, review-2026-10-24~11-01, lightweight-architecture-plan 등)는 `git show e3ea6e4:docs/<파일>`. 줄임말: `ver/`=`docs/verification/`, `hist/`=`1903d9a`의 `docs/verification-history/`, `dv`=`docs/development-validation.md`. 이전 남은 작업 목록: `git show 357e420:docs/backlog.md`.
- 리뷰에 적힌 소스 줄 번호는 그 뒤 파일 분리로 바뀌었습니다. 함수·타입 이름으로 찾습니다. 기준: REVIEW1111(11/11 전체 리뷰, 정적 읽기) `c00087c`, REVIEW1117(11/17 저장·UI 리뷰와 성능 세션) main `aec16ad`, CODEREV1107(11/7 옛 코드 리뷰 140건 재검증, 정적 읽기) 11/7, REVIEW1116은 11/16 6개 영역 리뷰(34건 중 31건 수정, 빌드 131 대상).
- 정해진 제품 결정은 `docs/shotguide-session-protocol.md`, 기종별 규칙은 `docs/device-feature-table.md`에 있습니다.

## 1. 현재 테스트 현황

지난 테스트 기록은 git에 있습니다.

```bash
git show 26a3176:test.md
git show 5a5ab11:test.md
git show 1903d9a:test.md
```

- `26a3176`: 11/12~11/17 기록(REVIEW1116 881/0, REALTIME1116 실측, VOICEFOLLOW1116 정렬기 벤치, GRIDNIGHT1112)
- `5a5ab11`: 11/2~11/12 기록(TestFlight 123~126, IP18NIGHT1111, BATCH1110, REVIEW1111, 그리드·LUT 작업 등)
- `1903d9a`: 그 이전 기록

현재 상태 (2026-11-18, PAIDQA1120은 11/20):

- 최신 TestFlight: 1.0.3(135), `processingState=VALID`, BOKKI CAM Internal, `internalBuildState=IN_BETA_TESTING`. 커밋 `7e479cf`. 1.0.3 심사에 연결된 빌드는 11/16 기록상 131.
- 최신 변경(HZSYNC1117 `540033f`, HZFULL1117 `42cf318`): ShotGuideCameraKit 187건 0 실패. iPhone 11 Pro `ShotGuideTests` Horizon 관련 클래스 103/0. 실기기 결과와 남은 확인은 2-4의 HZSYNC1117·HZFULL1117.
- REVIEW1118(11/18, 싱크 오프셋을 카메라별로 저장): iPhone 11 Pro `HorizonLockSyncMonitorTests`·`HorizonLockTests` 56/0(`build/validation/UNIT-20261118T194847/unit.log`). 패키지 코드는 바뀌지 않음.
- iOS 단위 테스트 전체(`ShotGuideTests`, `Scripts/run_device_unit_tests.sh <UDID>`):
  - iPhone 11 Pro: 11/16 881 통과·0 실패(REVIEW1116 병합 뒤). 그 뒤 변경(REVIEW1117·PERF1117·REFACTOR1117·HZSYNC1117·HZFULL1117·REVIEW1118)을 넣은 전체 실행 기록은 없습니다.
  - iPhone 18 Pro Max: 11/14 18건 실패 → 재실행 통과(11/12는 842 통과·5 실패, 수정 뒤 개별 통과). 한 번에 전부 통과한 기록은 없습니다(2-1 첫 항목).
- 패키지 테스트: 11/16 CameraContracts 125, CameraEngineKit 43, CameraPreviewKit 29, CameraOverlayKit 19 + Swift Testing, CameraLUTKit 103(건너뜀 7), CameraQualityKit 148(건너뜀 5) 모두 0 실패. 실패하는 패키지 테스트는 없습니다. 명령은 [docs/development-validation.md](docs/development-validation.md)의 "패키지 테스트 전체".
- UI 테스트(`ShotGuideUITests`)는 돌리지 않았습니다(DEVCTL1030).
- PAIDQA1120(11/20, 유료 출시 전 점검. 판정표·남은 항목은 7절). 산출물 `build/validation/PAIDQA1120/`(단위 테스트·호스트 로그, 기기 로그 끝부분 `gdc*.jsonl`, 프로브 스크립트 `probe.sh`, 변경 패치). 설치 상태: iPhone 11 Pro는 이 작업 변경 + 페이월(PAY1120)이 든 Debug 빌드, iPhone 18 Pro Max는 커밋 `1b162a7`의 Debug 빌드(페이월 포함):
  - 호스트: `swift test --package-path ShotGuideCameraKit` 1079 통과·0 실패(`UltraWideGeometricCorrection.swift`의 기기 호출을 `#if os(iOS)`로 감싸 Mac 빌드 복구, `testHorizonLockMotionTimelineCapsHistoryAndResets`는 기록 640개 기준으로 고침).
  - iPhone 11 Pro 단위 테스트(HEAD `dc7534d` + 이 작업 변경만 얹은 worktree, 페이월 없음): `ProductDiagnosticsTests`·`CameraFeatureModelsTests`·`CameraProcessingTests`·`RealtimePiPRecordingTests` 423 통과·1 실패. 실패는 `testBUBROT2701BubbleAxesFollowPhysicalPhotoOrientation`(0.2277 ≠ 0.3367, LEVELWIDE1120에서 버블 범위를 1.5배로 넓힌 뒤 기대값이 안 맞음, 이 작업과 무관. 3-11).
  - PostHog 수신 확인: 두 기기에서 `-ShotGuideDebugDiagnosticsSelfTest <tag>`로 경고 1건·오류 1건을 보내고 PostHog Logs(`service.name=bokki-cam-ios`, `deployment.environment=debug`)에서 조회. iPhone 11 Pro `paidqa-1120022708` 0.6초 뒤 도착, iPhone 18 Pro Max `paidqa18-025131` 0.1초 뒤 도착. 파일명 속성(`sample_file_name`)은 빠지고 경로는 `<path>`로 가려짐. Release(`production`) 빌드에서의 수신은 미확인.
  - iPhone 11 Pro 0.5x 보정 끔 촬영(`-ShotGuideUITestUltraWideCorrectionToggle`): Photo 0.5x 3장 저장(`correction_enabled=false` 재구성 확인), Multi Photo 3렌즈 3회 완료(`missing_roles` 없음). 옛 방식(`liveNO`, 실행 중 세션에서 바로 끄기)도 Photo·Multi Photo 모두 3회 정상이라 보고된 "셔터 안 눌림"은 재현되지 않음(7절).
  - iPhone 18 Pro Max(11/20 03:30, 커밋 `1b162a7` Debug, `-ShotGuideAccess unlocked`): Photo 0.5x 보정 끔 3장 저장. Multi Photo 후면 3렌즈 3회 모두 `composition=off`·`asset_count=3`·`missing_roles` 없음, 보정 스위치 끔→켬이 재구성으로 적용(`correction_enabled=true`). 영상 인터벌 4초: 10.6초 촬영에 3프레임(`selected_interval_seconds=4.0`, 수정 전이면 0.5초 간격). 녹화 시작에 `idle_timer_changed keeps_awake=true`, 끝나면 false. PostHog 자체 테스트 `paidqa18b-033242`: `reason`이 `<text>`, `error_code`는 그대로, 1회만 도착.
  - iPhone 18 Pro Max 단위 테스트(같은 4개 클래스): 429 통과·1 실패(같은 `testBUBROT2701…`), `build/validation/PAIDQA1120/unit18/unit.log`.

## 2. 실기기 테스트

### 2-1. iPhone 11 Pro와 18 Pro Max 둘 다

출시 게이트·전체 재실행
- [ ] QAREL1114: iPhone 18 단위 테스트 전체를 한 번에 통과한 기록이 없음(11/14 18건 실패 → 재실행 통과, `testRESTART1020StopToNextTakeAcceptedTiming` 첫 실행 실패) [18]. iPhone 11은 11/16 881/0이고, 11/17 변경(REVIEW1117·PERF1117·REFACTOR1117·HZSYNC1117·HZFULL1117)과 REVIEW1118을 넣은 전체 재실행이 남음 [11].
- [ ] QAREL1114 APPOPT1116 남은 것: 매트릭스 '전' 열(`136b521` 빌드로 같은 명령 재실행), iPhone 18 측정(사용자 요청으로 생략), 새 테스트의 iPhone 18 실행(iPhone 11은 11/16 전체 881/0에 포함).
- [ ] REVIEW1111: 수정 19건의 실기기 동작 확인이 없습니다(오류 경로는 일부러 실패를 만들어야 함). iPhone 11 단위 테스트의 새 테스트와 고친 look 목록 테스트는 통과. `test.md` REVIEW1111.
- [ ] 11/2 리뷰: 기기에서 실행하지 못한 수정: 보정본 실패 시 원본 저장, 앱 이탈 후 CPU 재시작, 실시간 LUT 실패 프레임 대체. 일부러 실패를 만들어야 합니다.

저장·유실
- [ ] REVIEW1116 기기 확인 [11][18]: 잠금 화면·제어 센터 카메라로 찍은 사진·영상이 사진 앱에 들어가는지(`locked_capture_saved`), 권한 없을 때 다음 실행에서 다시 저장되는지.
- [ ] REVIEW1116 기기 확인 [11][18]: 녹화 중 writer 실패 시 그때까지 찍은 부분이 저장되는지(`recordingEndedEarlyByWriterFailure`), Horizon 수평본 실패 시 원본이 테이크로 남는지(`horizonCopyError`), 정지 시간 초과·끊김 뒤 늦은 finish가 저장되는지.
- [ ] PAIDQA1120 수정의 기기 확인 [11][18] (코드·단위 테스트만 통과, 실제 실패는 일부러 만들어야 함):
  - A1 녹화 중 사진: 룩 없이 Save to Photos 켠 상태(기본)에서 녹화 중 찍은 사진이 사진 앱에 들어가는지 [손: 녹화 중 사진 버튼]. 수정 전에는 썸네일만 보이고 저장되지 않았음(`saveToPhotos: nil`이 테이크의 꺼진 값을 따름).
  - C1 Multi Camera 녹화기가 시작 못 함·양쪽 실패: 2초 주기 감시가 `recording_stopped_writer_failed`로 테이크를 끝내는지(늦은 마이크 0.75초, 한쪽 카메라 무프레임 5초). 단위 테스트 `testPAIDQA1120HealthReportsARecorderThatWritesNothing`.
  - E2 인터벌(타임랩스) writer 중간 실패: 같은 경로로 정지·저장(`recording_writer_failed_mid_take writer=interval`). 단위 테스트 `testWriterFailureIsReportedOnceWhileRecording`.
  - A2 영화 출력(Cinematic·Slow Motion 등) 테이크가 오류로 끝날 때: 256 KB 이상 기록된 파일은 지우지 않고 남겨 다음 실행 복구가 저장(`recording_failed_staging_kept_for_recovery`), 화면은 "Recording was ended by the system. The video is kept in the app."
  - C2 Multi Camera 정지 실패 뒤 테이크 폴더가 "unsaved"로 표시되어 저장 공간 정리에서 안 지워지는지(`multicam_take_preserved_after_stop_failed`).
  - B1 2렌즈 Dual Aspect 녹화 중 전화·Siri: 테이크가 마감·저장되는지(전에는 그 세션의 중단·런타임 오류를 무시).
  - E3 화면 자동 잠금 [손]: 녹화 중 화면 유지 값이 켜졌다 꺼지는 것은 iPhone 18 Pro Max 로그로 확인. 실제로 자동 잠금 30초에서 인터벌 사진 3분이 끊기지 않는지는 미확인.
  - E1 영상 인터벌: 4초는 iPhone 18 Pro Max에서 확인. 남은 것: 3·15·45초, iPhone 11 Pro, 재실행 뒤 값 유지.
  - D1 0.5x 보정 스위치를 메뉴에서 끄고 켠 직후 촬영 [손]: Video·Multi Camera·Dual Aspect. 프로브로는 두 기기의 Photo·Multi Photo만 확인.
- [ ] REVIEW1116 기기 확인 [11][18]: 색 보정 LUT 연사가 프레임마다 사진 앱에 모두 들어가는지(이름에 테이크 태그 8자리), 큐 쓰기 실패·렌더 3회 실패 시 원본이 사진 앱에 가는지.
- [ ] REVIEW1117-SAVE Q1(`e285905`, `MultiCamCaptureService+Recording.swift`)은 수정 전 실패를 기기에서 따로 확인하지 못함(테스트가 새 판정 함수를 직접 호출).
- [ ] QAREL1114 LATEAUDIO1114 [11][18]: 소리가 늦게 시작된 촬영이 저장되는지 기기에서 확인(`recording_audio_started_late`). 원인(녹화 시작 때 소리가 0.5초 늦음)과 Multi Camera 쪽 검증 규칙은 그대로.
- [ ] 11/2 리뷰: 사후 내보내기가 실시간 모드로 돕니다(인터리빙, 버퍼 증가). 비트레이트를 지키려는 선택이라 유지했고, HUD·Dual Aspect 기기 확인 때 함께 봅니다. `Packages/CameraQualityKit/Sources/CameraMediaProcessing/CompositedVideoWriter.swift:208`
- [ ] 저장 큐(iPhone 14 제보): 얼굴이 있는 프레임의 미리보기 지연: 이전 Seoul 가짜 얼굴 GPU 38.6 ms, 1192 중 982 버림. 11/6 녹화 재측정은 인코딩 p95 2.75 ms, 누락 증가 없음. 다른 얼굴 LUT는 미측정.
- [ ] 실기기 영상·저장: 프리셋 대체 경로, 정지 경로 화면비 자르기 기기 미실행 (ver/SAVEHW1101.md:97)
- [ ] 실기기 영상·저장: GPU→CPU 재시작 미실행, 저널 캐시 미측정 (ver/SAVEHW1101.md:12-14)
- [ ] 실기기 영상·저장: Dual Aspect Both 재실행, Multi Photo Processed 파일명 (ver/IP11NIGHT1101.md:70)
- [ ] 실기기 영상·저장: 저장본 이름·개수: Cinematic+LUT, HZORIG, MP4/PNG/RAW (test.md:388,407,422,428,627)
- [ ] 실기기 영상·저장: 처리 큐 진행 막대, 촬영 중 일시정지·재개, 발열 (test.md:99,101)
- [ ] 실기기 영상·저장: readback 변경 기기 확인, 멀티캠 반복, 저장본 동등성 (ver/S3-STRUCT.md:18,38,60)
- [ ] 실기기 영상·저장: 75분 소크(지금까지 최대 30분) (ver/IP11NIGHT1101.md:24)
- [ ] 실기기 영상·저장: 배터리, 멀티캠 PiP 효과, Release 수치 (ver/S2-HWPATH.md:98-100; ver/BASELINE1101.md:61-63)
- [ ] PROBEDRV1110: 반복 녹화 프로브의 `derivedOutputPlanned` 기준을 처리본이 계획된 촬영(사후 처리 등)에서 재실행.
- [ ] FMTARG1110: 화면비 16:9 인자 미적용 8회 중 1회(a169). 재현되면 `capture_format_request_applied`로 추적.

수평·Horizon·Action
- [ ] 11/2 리뷰: 명시적 방향 잠금에서 수평계 이중 회전이 남는지 기기 재현이 필요합니다(코드 판단만). `ShotGuide/ShotGuideCameraView.swift` `singlePreviewDisplayRotation`
- [ ] LITE1103: Horizon 저장본 1514×2018 (4K 요청) 원인과, Horizon + 실시간 LUT 저장본에 LUT가 입혀졌는지 확인.
- [ ] 실기기 수평: 수평 고정을 실제로 기울여 확인: 영상·전면·멀티·각도·Auto fit·크롭 일치 (test.md:435-572,744)
- [ ] ACTFMT1027 액션 포맷 [11][18]: 4:3·30fps로 Action을 켜면 `action_stabilizable_format_selected`와 `stabilization_resolved resolved≠off`가 나오고 실제 보정되는지, 끄면 원래 해상도로 돌아오는지, 설정 패널 Video 16:9가 16:9 래스터(예: 3840×2160)를 고르고 재실행 뒤 유지되는지, iPhone 11에서 모드 3 포맷이 골라지는지.
- [ ] 실기기 Action: Action 배제 3경로 탭과 알림 (test.md:24)
- [ ] NIGHTAUTO1027 야간 자동 [11][18]: 약 5 lux에서 1.5초 뒤 `night_scene_mode_changed is_night=true`, 밝은 곳에서 false, 같은 장면 적용 전후 저장본 밝기·노이즈, 가로등 아래 패닝에서 반복 전환 없음, `.quality`로 늘어난 셔터 지연, 30/60fps 유지. Multi Camera는 `multicam_night_scene_mode_changed`가 앞·뒤 각각, `multicam_low_light_video_noise_reduction`의 `back_supported`/`back_enabled`, 런타임 오류 없음. 임계값 10/20 lux는 조정이 필요할 수 있음.

오디오
- [ ] EXTMIC1104 외부 마이크: 수신기 없는 Multi Camera 저장본 소리(Multi Camera·Creator 시작·녹화는 5회 통과), AirPods와 수신기 동시 연결을 iPhone 11에서 확인. PiP 합성은 위 실시간 합성 실패 항목으로 옮김. 송신기 2개가 1채널에 합쳐지는지도 확인. AirPods 단독 실기기 경로, 추가한 단위 테스트 실행도 남았다. 음량은 사용자가 들어 보고 문제없다고 판단했지만 큰 소리의 최대값이 약 -40 dB로 낮은 이유는 미확인이고 미터도 기준음으로 검증하지 않았다. 측정용 임시 프로브는 커밋하지 않았다(`build/validation/EXTMIC1104/`). iPhone 11 Lightning 수신기는 iOS 입력 최대 1채널이라 2채널과 `Ext 2CH` 표시는 iPhone 18에서만 추가 확인 가능.
- [ ] 실기기 오디오: AirPods 없는 일반 경로 회귀, Voice Isolation 정상 테이크, 전면 writer 채널 (test.md:929,939,955)

LUT·색·사진·Light
- [ ] 실기기 LUT·색: 실제 HLG 파일(지금은 BT.709 10비트로 기록), HLG 프로브 28/30 정지, 강도 50% ΔE 1.33 (ver/SAVEHW1101.md:63,106)
- [ ] 실기기 LUT·색: 4K 속도가 해상도에 비례하지 않는 원인, 발열을 맞춘 저장 시간 재측정 (ver/IP11NIGHT1101.md:83,85)
- [ ] 실기기 LUT·색: 파일 크기를 Apple 카메라와 비교, LUT final 센서 필드 재촬영 (test.md:13,30,43)
- [ ] 실기기 LUT·색: 센서 보정 실제 텅스텐·고ISO, 스탬프·얼굴 보정 실촬영 (test.md:38,45)
- [ ] 실기기 LUT·색: 도시 룩 실카메라·저장 영상 체감 (test.md:50,63,72,78,88,124,129,135,147,152)
- [ ] 실기기 LUT·색: LUT 메뉴 썸네일, 상단 아이콘·국기 표시 (test.md:115,152,285,310,449)
- [ ] 실기기 사진: Multi Photo 스탬프, 실제 얼굴 미리보기 속도, 프레임 드롭 설정 (ver/IP11NIGHT1101.md:44)
- [ ] 실기기 사진: 사진 수평 % 값과 저장 크기 일치, Multi Photo (test.md:578,590)
- [ ] 실기기 사진: 인물: 토글, 저장 모드 복원, 심도 슬라이더, LUT 경계, 발열 체감 (test.md:578,648,652,659,665,680,690)
- [ ] LOOKMATCH1114 Otaru(`shotguide-otaru_snow`, 공식만 있는 필터): 사용자가 준 눈 장면 before/after 세 쌍에 맞춤(참고 사진과의 차이 1.74, Santorini 5.97). 실기기 [11][18]에서 눈 없는 장면·인물·밝은 장면(노출 +0.86스톱이라 날아갈 수 있음)·영상 확인. 비교 도구 `CameraLookMatchTests`, 결과 `build/validation/LOOKMATCH1114/`. 이름 확정은 4절.
- [ ] GLOW1114·STAR1114 Light 효과 실기기 확인 [11][18]: 모드(Off/Glow/Starlight)별 저장본. 세로·가로(왼쪽/오른쪽)·앞카메라에서 Glow 각도 0°/90°가 보는 방향 그대로인지, Starlight 6갈래가 똑바로 서는지. 룩 없음·룩 있음, HEIC·JPEG, 원본 보관 정책, 인물, 연사, Live Photo, Multi Photo 렌즈별·Merge. 명령은 `dv`의 "Light 효과".
- [ ] LIGHTVID1114 영상 Light 남은 것: ① 화면(뷰파인더) 표시는 됨(11 Pro 캡처 확인). 화면과 저장본 한 프레임 일치 확인, 큰 조명 조정함(LIGHTTUNE1114). 남은 것: 작은 불빛이 있는 밤 장면에서 세기·길이, 가는 네온 선에서 Starlight가 남는 정도, 폰을 가로로 든 화면의 방향, HDR 화면, 화면 표시가 미리보기 프레임률에 주는 영향. ② 실기기 [11][18]: 빛이 있는 장면, LUT와 함께, Starlight, 10bit HDR, 가로·전면 카메라 방향, 60fps 가능 여부(`-camera.video.light.maxFrameRate`), 장시간 발열. ③ 범위 밖으로 둔 촬영(Horizon Lock, 타임랩스, ProRes, Multi Cam·PiP, Dual Aspect, Cinematic, 촬영 후 적용 LUT)에서 Light 항목이 꺼져 보이는지와 넣을지 여부. ④ 설정 키가 `camera.photo.light.*`로 사진·영상 공용임. 절차·실측은 `docs/development-validation.md` "영상 Light".

Multi Photo·Dual Aspect·Multi Camera
- [ ] AUDIT1113 D5 → PAIDQA1120 C3 [11][18]: Multi Photo 저장 직후 미리보기 복구(약 1초) 동안의 셔터 입력은 이제 오류 대신 무시됨(`multi_photo_capture_ignored reason=preview_restore_in_flight`). 원인은 복구와 촬영이 같은 작업 토큰을 쓰는 것. 기기에서 빠른 두 번 누르기로 오류 알림이 안 뜨는지 확인(프로브는 한 장씩 기다려 찍어 이 경로를 안 탐).
- [ ] CODEREV1107 G4-1: 같은 렌즈를 두 칸에 고른 Dual Aspect(공유 센서)에서 16:9 칸이 검게 남음(secondary driver nil) [기기 확인].
- [ ] CODEREV1107: 퀵테이크 해제가 `isCaptureDisabled`를 확인해, 비활성 중 손을 떼면 퀵테이크 녹화가 안 멈출 수 있음 [기기].
- [ ] TORCHDA1109·TORCHKEEP1108 손전등: 독립 렌즈 Dual Aspect에서 설정 화면의 손전등 값 표시, 렌즈 전환 중 LED 상태.

UI
- [ ] REVIEW1117 기기 확인 [11][18] UI: 녹화 중 줌 프리셋은 같은 렌즈면 허용·다른 물리 렌즈만 잠금(단위 테스트로 직접 검증 안 됨). 백그라운드 복귀 resume 가드, 모드 스와이프, 오버레이 슬롯 갱신, 녹화 중 메뉴 잠금, 녹화 시작 시 보류 컨트롤 폐기도 화면 확인 안 함.
- [ ] 실기기 UI: 가로 마이크 세트, 지도 독, 하단 독 HUD 저장본 (test.md:94)
- [ ] 실기기 UI: PiP 전 화면 이동·스냅 감, 녹화본 가장자리 배치 (test.md:100,261,963)
- [ ] 실기기 UI: 상단바·서브 위젯 탭, Creator 탭, 프롬프터 전환 (test.md:233-346)
- [ ] 실기기 UI: 앨범 재생 1초 멈춤 수정, 앨범 정보 오버레이 (test.md:414,598)
- [ ] 실기기 UI: 분석 위젯: 전면·가로·모드별, 드래그, 제브라, 수평 연동 (test.md:555-619)
- [ ] 실기기 UI: 타이머 지연 시작, 모드 간 값 반영, 인터벌 촬영, 공통 알림 (test.md:555,561,584)
- [ ] 실기기 UI: 디자인 시스템: Dynamic Type, VoiceOver, 다크/라이트 (docs/design-system.md:232)
- [ ] 실기기 UI: 탭 기준 재촬영 체감 (`RestartTimingUITests` 미실행) (dv:2033-2035)
- [ ] 실기기 UI: 깊이 모니터 패널 `none` UI 확인 (test.md:1188)
- [ ] 실기기 UI: UI 테스트 재실행: 확장 패널 셔터 후보, Horizon·DualAspect·MultiPhoto (hist/2026-10-26-carryover-decisions.md:122-140)
- [ ] 실기기 UI: 멀티캠 팬 폭 재현 캡처 (New_Chat.md:63)
- [ ] GRIDHIER1111 그리드 메뉴 2단계: 실기기 화면·조작 확인. `ShotGuideUITests`의 Overlay 테스트가 옛 동작을 기대합니다. (`Off` 합치기 제안은 4절)

안정성
- [ ] 실기기 안정성: 오류·동시성 수정 기기 확인: E1·E2·C1-C5·C10·C11 (docs/review-2026-10-27/code-review-refactor-top5.md:108-115,209,218)
- [ ] 실기기 안정성: 10-26 프리즈 재현(25분 백그라운드), iCloud 컨테이너 경로 (hist/2026-10-26-hang1026b-main-thread-session-lock.md:121-125)

### 2-2. iPhone 18 Pro Max만

- [ ] REVIEW1116 기기 확인 [18]: 음성 따라가기 — 모델 미설치 첫 테이크는 시간 속도로 진행하고 다음 테이크부터 듣는지, AirPods 연결·해제 중에도 계속 따라가는지(0.5초 무음 뒤 새 경로로 전환), 이전 줄로 옮긴 뒤 되돌아가지 않는지. [11/20 iPhone 11 Pro 확인] 말 따라가기는 11에서 동작하지 않음: 한국어(ko_KR)·영어(en_US) 모두 `creator_voice_unavailable reason=locale_unsupported`(약 3~7 ms) 뒤 `voice_unavailable_timed`(정한 글자 속도)로 진행함. 맥북 `say`로 두 언어를 재생했으나 대본은 시간 속도로만 이동. 시간 속도 폴백은 설정대로 움직임(한국어 대본 11줄, 녹화 시작 뒤 약 10초 동안 줄 번호: 0.05초/글자 1→11, 0.167초/글자 1→7, 0.5초/글자 1→2). 실제 말 따라가기는 iPhone 18에서만 확인 가능. 진단 인자: `-ShotGuideUITestRecordingMode creator -shotguide.creator.script "..." -shotguide.creator.followsVoice YES -ShotGuideUITestVoiceFollowLocale ko_KR`. [11/20 iPhone 18 Pro Max 확인] 맥북 스피커(한국어 Yuna, 영어 Samantha, 120·180·260wpm, 4문장)로 말 따라가기가 동작해 6조합 모두 마지막 구절까지 이동. 인식은 약 1초 간격으로 몰려 와서 구절이 말보다 평균 0.75~0.9초 늦게 넘어갔음 → VOICELEAD1120: 말 속도(최근 4초) × (0.8초 + 마지막 인식 뒤 경과, 최대 1초)만큼 앞서 보여 주고(인식 구절의 두 구절 뒤까지), 0.2초마다 다시 계산, 8글자 이하 후퇴는 인식 흔들림으로 무시. 수정 뒤 평균 한국어 -0.4~-0.6초, 영어 -0.3~0초(음수=먼저 넘어감), 뒤로 튀는 이동 0회. 시작 직후 첫 1~2구절은 속도를 모르는 동안 최대 약 1.5초 늦음. Debug 빌드 측정(`v3an.py` 방식, 시계 오차 0.01초, 지연값은 문장 안 글자 속도를 일정하다고 본 추정).
- [ ] IP18·Chart: 일반 영상 검증 도구 오류 원인 [18]. 기기 검증은 -11832로 실패하지만 같은 파일은 Mac에서 607프레임 전부 디코딩됩니다(`build/validation/LUTRECIPE1102/validation-failed.mov`). 4K30·4K60 60초 파일도 같은 실패인데 사진 앱 재생은 정상입니다(사용자 확인). 11/11에는 반대로 3초가 3/3 실패(-11832/-12431, 사진 앱 사본을 10초간 3번 열기 실패), 20·60초는 통과. 앱 쪽 readback은 정상(85프레임), 저장 형식은 MP4 변환. 단서(REVIEW1111): 검증 도구가 썸네일 6장 시각을 영상 트랙이 아니라 자산 전체 길이(오디오 포함)로 잡아 마지막 요청이 마지막 프레임 밖에 걸릴 수 있음(`CameraLongRunAssetValidation.swift`). 요청별 실패 시각과 트랙 범위를 로그로 남기면 확정.
- [ ] IP18·Chart: 저장본 비트레이트와 Horizon 해상도(LUT 없음 1230×922, 11/11 4K Horizon 60초도 1230×922) [18]. 밝은 장면 Video + Berlin 6.6 Mbps, 어두운 장면 1.0 Mbps, iPhone 11은 22.6 Mbps. 차이 원인 미확인. Horizon 단서: 세로로 돌린 2160×3840 버퍼에 30° crop(1230×2188) 뒤 가로 4:3 crop을 한 번 더 한 값과 정확히 일치, 회전 전 버퍼에서 자르면 1640×1230(`HorizonLockRecorder.swift`, `horizon_lock_frame_metrics`로 확인).
- [ ] IP18·Chart: Dual Aspect + LUT 저장 중 앱이 강제 종료된 촬영의 복구 [18]. 프로브 다음 실행의 복구 작업이 0건이었습니다. 동시 내보내기가 멈춘 원인도 미확인(DAHANG1105, 한 번에 하나로 수정).
- [ ] IP18·Chart: iPhone 18 미리보기 Dual Aspect + Berlin 2·3회차가 카메라 없이 측정된 원인 [18].
- [ ] IP18·Chart PHOTODIM1111: **iPhone 18 사진 10장 프로브가 첫 장에서 실패**: 원본 데이터 8064×6048(방향 3)인데 PHAsset은 4032×3024 [18]. 48MP 원본과 사진 앱 메타데이터가 다른 이유 미확인. 근거 `ip18night1111/d04-photo10.json`. 단서(REVIEW1111): 앱이 줄이는 단계는 없음. 48MP는 proxy로 저장되고 검증이 proxy 시점 `PHAsset` 크기와 최종 원본을 비교하는 것으로 보임. proxy delegate에서 `photoDimensions`·`deferredPhotoProxyDimensions`를 기록하면 판정 가능.
- [ ] IP18·Chart: 65³ 격자가 좁은 색 구간과 피부 경계를 무디게 하는지, 촬영 전 격자 굽기 시간 [18]
- [ ] MULTILUT1103: 4K60 멀티카메라 실시간 [18]. 11/11: 60 요청이 `front/back_frame_rate_fallback`으로 30 적용(선택 포맷 최대 30 fps). 기기에 멀티캠 4K60 포맷이 있는지는 미확인. 단서: 포맷 탐색의 하드웨어 비용 예산에서 탈락(`MultiCamCaptureService+VideoConfiguration.swift`), "HW only" 녹화의 프레임 복사(3-4 성능)도 후보.
  - 기준(MULTILUT1103): iPhone 18 4K30 PiP+HUD+Berlin 10분: 정지→전체 저장 271.8초 → 10.7초, 누락 0. 측정 빌드는 Debug 설정에 `-O`. 근거: `build/validation/MULTILUT1103/HANDOVER.md`.
- [ ] MULTILUT1103: 10분 후반 `serious` 유지. 더 긴 촬영에서 `critical`이 되는지 미확인 [18]. 11/11 Release 10분은 서늘한 방에서 끝까지 nominal.
- [ ] LITE1103 W0 나머지: iPhone 18 전체, 모드 전환, 트레이스. iPhone 11 결과와 재개 방법은 `docs/verification/LITE1103-W0.md`.
- [ ] LITE1103 MPCOMP1106 iPhone 18 확인 [18]: 렌즈 3개 선택 후 `IP11NIGHT1101/mpcomp11.json` 큐로 합성 켜짐(`composition=on`)과 저장. 11/6 실행은 렌즈 1개라 무효. `-ShotGuideSelectAllMultiPhotoRoles`로 세 렌즈를 고를 수 있음.
- [ ] LITE1103 STORCLR1104: 삭제 메뉴 화면·실제 삭제 확인, iPhone 18 전달.
- [ ] 실기기 LUT·색: HDR gain map: 실제 HDR 사진의 LUT·16:9·Horizon 후 보존 [18] (test.md:13,18,30)
- [ ] HDRCUBE1116 [18] 저녁 퇴근 후: 엔진이 큐브 단계에서 1.0 넘는 하이라이트와 sRGB 밖 색을 보존함(`72532cd`, 단위 테스트만 통과). ① 실제 HLG 영상·게인맵 사진에 서울 룩을 적용해 하이라이트가 눌리지 않는지 확인. ② HDRGLOW1117(`9b09ad5`, 머지됨): 라이브 셰이더·지연 마감의 halation·bloom이 1.0 위 하이라이트를 유지함. iPhone 11 Pro 합성 HLG 프로브만 통과했으니 18 Pro Max에서 `-ShotGuideUITestLiveLUTParity`를 한 번 더 돌리고, HLG 녹화가 가능해지면(2-1 실제 HLG 파일 항목) 실녹화로 재확인. 기기 잠금 `/tmp/bokki-device-<UDID>.lock`을 잡고 `devicectl`로 실행.
- [ ] 실기기 사진: 48MP proxy가 +2초에 교체되는지, `all_saved_ms` 의미 (ver/SAVEHW1101.md:24-25)
- [ ] GLOW1114·STAR1114: 48MP(iPhone 18) 저장 시간·메모리 [18]: `light_effect_applied`의 `render_ms`, 피크 메모리. 효과는 짧은 변 1080 사본에서 만들고 원본 크기에 한 번 합칩니다.
- [ ] CORRUPT1105 실시간 LUT NaN 수정: iPhone 11 ISO 3074 수동 노출 5개 LUT 통과. iPhone 18 어두운 장면, 기기 적용 ISO 로그 확인 남음 [18]. 기록: `docs/verification/LITE1103-IP11-BENCH.md`.
- [ ] 실기기 영상·저장: 라이브 그레이드 없는 10분 테이크 발열 비교 [18] (ver/SAVEHW1101.md:57,103)
- [ ] 실기기 영상·저장: 엔진 V2: [18] 미실행, 같은 빌드 V1 A/B, 열·CPU·메모리 (ver/S1-ENGV2.md:31,47,51)
- [ ] STORCLR1106: iPhone 18에서 앱 내부 파일 자동 삭제 확인(사진 작업 폴더, Dual Aspect, AirPods 녹음) [18].
- [ ] 실기기 안정성: [18] dualCapture 후면 검정 여부 (test.md:1181)
- [ ] WRITERCOLOR1112 Multi Camera PiP 내보내기 강제 종료 반복(iPhone 18, iOS 27): 원본 색 태그가 일부만 있으면(이번 건: 709 primaries·transfer는 있고 matrix 없음) `CompositedVideoWriter`가 세 키가 다 없는 `AVVideoColorPropertiesKey`를 넘겨 `AVAssetWriterInput`이 예외를 던지고 앱이 종료됨. 대기 중이던 내보내기가 실행할 때마다 다시 돌아 앱이 켜지지 않았음(11/12 04:01부터 24회). 단위 테스트 `testRESOPT1002TwoSensorLUTAndPiPBenchmark`가 만든 촬영이 계기. 수정: 세 값이 모두 있을 때만 색 태그를 넘기고 아니면 원본 태그를 따름(`composited_export_color_properties_omitted` 기록). 수정 뒤 대기 작업이 끝까지 처리되고(`finished_take_removed`) 새 강제 종료 0. 남은 것: 다른 녹화 경로(TimeLapse·DualCapture는 세 값을 직접 지정해 해당 없음), Apple Log 2 원본으로 확인. (테스트 영상 삭제 결정은 4절)
- [ ] IP18NIGHT1111: 저장본 방향(밤이라 어두워 판정 못 함) [18].

### 2-3. iPhone 11 Pro만

- [ ] REVIEW1116: `MultiCamRotationTests.testMCROTA1009ActualCaptureKeepsItsRasterIndependentOfPreview` 간헐 실패 [11]: 11/16 한 번 1.4초 테이크 28.6fps(back pressure 드롭 3회) 뒤 다음 테이크 "first frames … not received". 수정 전 HEAD 단독 4/4 통과, 병합 후 전체 실행 881/881 통과로 재현 안 됨. 다음 테이크가 첫 프레임을 못 받는 원인 미확인.
- [ ] IP18·Chart: iPhone 11 4K60 실시간 LUT [11]: 코드(`DeviceFeatureTable`)는 A13에서 60 fps까지 켜고 번짐 룩만 30 fps까지. Berlin은 7회 통과(10분 3.98초), Hanoi는 약 15% 프레임 부족이었으므로 이 규칙으로 룩별 재확인.
- [ ] 저장 큐(iPhone 14 제보): 내보내기 일시정지(QUEUEHOLD1102)를 iPhone 11에서 중첩 촬영으로 확인. 4K30 LUT가 실시간이라 내보내기가 생기지 않고, 4K60 16:9 인자가 3024×4032 30 fps로 바뀌어 측정 못 함.
- [ ] LITE1103: iPhone 11 Metal 대 Core Image CPU 재측정.
- [ ] LITE1103 ALL11BENCH1106 남은 iPhone 11 항목: HDR 실제 적용 확인, Multi Camera·Dual Aspect 레이아웃(설정 JSON을 넘기는 프로브 인자 필요), Horizon+Action 최대 간격 267 ms 원인.
- [ ] IP11NIGHT1101 (`build/validation/IP11NIGHT1101/final11*`; 식힌 재측정 `rerun11`에서 22개 중 21개 통과, 기록 `docs/verification/LITE1103-IP11-BENCH.md`): 2초 hold 전후 비교 (ver/IP11NIGHT1101.md:43)
- [ ] IP11NIGHT1101: Multi Photo가 serious 발열에서 2장째 시간 초과(식힌 뒤 통과). 원인 미확인 [11]
- [ ] IP11NIGHT1101 GRIDNIGHT1112: Dual Aspect 미리보기가 검게 나옴(11/8 iPhone 11 설치 직후 1회, 11/12 iPhone 18 야간 매트릭스에서 Portrait on Top·Landscape on Top 약 9회에 1번). 원인(GRIDNIGHT1112, iPhone 18 로그): Dual Aspect 세션이 그래프가 활성으로 표시되기(`camera_start_ready`) 전에 돌기 시작하면, 400 ms 뒤 "다른 세션 정리" 검사(`stopStrayCaptureSession`)가 이름 없는 세션으로 보고 멈춤(`stray_capture_session_stopped family=multi`, 그 뒤 프레임 없음). 수정: `sessionName`이 Dual Aspect 런타임 세션을 `dual_aspect`로 인식. 수정 뒤 iPhone 18 30회(세로 위 20, 가로 위 10) 모두 정상, stray 정지 0. 남은 것: iPhone 11 확인, 11/8의 `pool_unavailable` 경로가 같은 원인인지 확인.
- [ ] IP11NIGHT1101: 11/9 검토 뒤 실기기 미확인: 앱 프로세스를 새로 띄우는 콜드 스타트는 프로브가 세션 재시작으로 대신함.
- [ ] IP11NIGHT1101 DALAND1108·MCHZROT1108 남은 확인: Dual Aspect 칸 탭 초점 위치(독립 렌즈 가로 칸은 로그로 적용 확인, 화면 선명도 미확인), Multi Camera + Horizon 가로 촬영(11/8 시도는 iPhone 화면 회전 잠금으로 앱이 세로로 받아 무효로 추정).
- [ ] DALAND1108: iPhone 11 최종 빌드 세로 촬영 파일, 전면 미러 저장본 육안.
- [ ] QAREL1114 TOPFMT1115: HEIC 형식 알약 겹침 수정은 iPhone 18에서만 화면 확인. iPhone 11(노치)·Video 모드(MOV/MP4)에서 위치와 탭 확인. 빌드 129에 포함.
- [ ] 실기기 영상·저장: 식은 상태 롱테이크, 포맷 허용 판단 [11] (ver/SAVEHW1101.md:55,104)
- [ ] 실기기 영상·저장: After-Stop 쿨 값, 10비트·HLG 색 비교, 소스 비트레이트 경로 [11] (ver/SAVEHW1101.md:64,95,105,107)
- [ ] 실기기 안정성: 바인딩 정착 창 A/B, 11 Pro 측정 (hist/2026-10-26-settle1026d-launch-binding-window.md:98)

### 2-4. 대표님 조작 필요 [손]

출시 확인
- [ ] TestFlight 최신 빌드(135) 설치 확인: 테스터 화면 노출과 실기기 동작 [손]. 1.0.3 심사에 연결된 빌드는 11/16 기록상 131.
- [ ] QAREL1114 AUDIT1113 수정의 손 확인 [손] (Debug 빌드를 지우고 TestFlight를 새로 설치해 권한 상태를 초기화한 뒤): 마이크 거부로 영상 10초(C3, 소리 없이 저장, 모드별 저장본·알림), 사진 권한 거부 후 설정에서 허용(A3, 찍어 둔 사진이 들어가는지, "It will retry" 안내가 맞는지), 처리 중 2회 강제 종료 → Failed + Retry 대기(B1), 사진 연속 촬영 직후 강제 종료·재실행 2회(모두 저장), 위치 권한 문구. 문제는 About의 버전과 알림창의 "Support code"를 남김.
- [ ] QAREL1114: 결정 반영 확인 [손]: Location Tagging을 끈 사진에 위치가 없는지, About의 Privacy Policy·Open-Source Notices·메일 링크, 녹화 중 자동 정지 알림창.
- [ ] QAREL1114: 출력 크기 문구·앨범 이름("BOKKI CAM")·"Support code" 화면 확인 [손]. 사진 파일명 `ShotGuide-…`는 그대로.
- [ ] iPhone 18 정리 [손]: 사진 앱의 측정 영상(약 36 GB, 11/16 21:09~21:44, 사용자가 직접 삭제하기로 함), 대기열의 측정 촬영 항목(FINISH1105).

저장·용량·권한
- [ ] QAREL1114 STORAGE1114 [손]: 실제로 가득 찬 폰에서 시작 거부·자동 정지, Multi Camera·타임랩스·Dual Aspect에서 정지 후 저장, 안내가 2초 알림뿐인 점(알림 길이 결정은 4절).
- [ ] QAREL1114 SYSEND1114(시스템이 끝낸 녹화의 화면 처리)는 실제 상황 미확인 [손]: 용량이 가득 찬 폰에서 Cinematic 촬영.
- [ ] QAREL1114 FIRSTFRAME1114: 일반 영상 5초의 첫 프레임에 검은 화면이 없는지 사진 앱에서 [11][18][손](프로브로는 첫 PTS 0.0 확인됨).
- [ ] IP18·Chart: iPhone 18 설정 복구 확인: 타임랩스(원래 10초), 해상도, LUT, 저장 형식 MP4 [18][손]
- [ ] FINISH1105 질문 창과 진행 화면 직접 조작 확인, 합성본 화면 확인 [손]. Dual Aspect + Berlin 저장 56.6초 원인. 기록: `docs/verification/LITE1103-IP11-BENCH.md`.

HUD·Multi Camera·Dual Aspect
- [ ] IP18·Chart: HUD·Dual Aspect 비트레이트: 최신 빌드로 직접 촬영 후 로그 확인 [18][손]. 명령은 `dv`.
- [ ] MULTILUT1103 직접 촬영: 큐 패널 표시, HUD 내용, 두 번 연속 촬영, 앱 이탈 중 저장 [18][손]
- [ ] MULTILUT1103: 큐에 안 뜨던 증상이 12초 숨김 규칙 때문이었는지 직접 확인 [18][손]
- [ ] REALTIME1116 Video HUD 버튼·지도 표시 직접 촬영 확인, iPhone 18 Video HUD 측정 [18][손].
- [ ] IP11NIGHT1101: Dual Aspect 실제 사용자 첫 진입(렌즈 미선택 상태) 화면 확인 [손]. 프로브 녹화는 11/6 통과.
- [ ] QAREL1114 AUDIT1113 B2 블루투스(16/24 kHz 모노)·3채널 이상 외장 마이크로 Multi Camera·PiP 녹화 [손]. A4 부분 실패(−11819, 한쪽 실패, 30초 시간 초과)는 일으킬 방법이 없어 실제 발생 때 로그로 확인.

오디오
- [ ] AIRSTALL1108: AirPods 입력이 잡힌 상태에서 녹화 시작 메인 스레드 멈춤 재측정(`airpods_recording_start_timing`, 수정 전 약 2초) [손: AirPods 착용]. AIRQUEUE1109(시작·일시정지·재개·종료·경로 변경을 전용 직렬 큐로 묶음)도 AirPods 경로는 미실행이라 같은 측정에서 확인한다.
- [ ] REALTIME1116 실시간 Voice Clear(모든 iPhone에서 켬): 음성 싱크를 직접 촬영으로 귀로 확인 [손], iPhone 18·12~17 측정 [18].
- [ ] 실기기 오디오: AirPods 실제 청취, WAV 싱크·파일명 [손] (docs/handoff-prompt-2026-10-20.md:16)
- [ ] VOICEISO1027 음성 분리(인핸스드 마이크 Video에 자동 적용) [손]: 처리 큐에 "Isolate voice"가 뜨고 끝나는지, 말소리는 남고 소음이 줄며 입 모양과 싱크가 맞는지, `OriginalAudio/`에 원본 m4a가 남는지, 10분 넘는 테이크의 처리 시간·메모리·발열, 음악·현장음이 지워지는지(그렇다면 끄는 방법을 정해야 함, 지금은 끄는 컨트롤 없음).
- [ ] VOICEOFF1108: 끈 채 녹음한 소리 듣기, 재실행 뒤 끔 유지 [손]. KVCSIZE1107: 동영상 정보 화면의 크기 줄.

수평·Horizon·Action
- [ ] HZSYNC1117 [손][11][18] 센서·프레임 싱크: Video에서 Horizon Lock을 켜고 30·60·120fps에서 각각 몇 초간 세게 좌우로 기울이며 녹화한 뒤 `-ShotGuideUITestLogTail`로 `horizon_sync_report`·`horizon_sync_estimate`를 받는다. 비교값은 `residual_applied_deg_rms`(보정 뒤 남은 프레임 사이 기울기, 낮을수록 안정), 기준은 `residual_presentation_deg_rms`(옛 방식)·`residual_best_deg_rms`(최선). `confident=true`가 나와야 측정 오프셋(`measured_base_ms`)이 적용되고 카메라·형식별로 저장된다(`camera.video.horizonSyncBase.<deviceType>.<position>.<W>x<H>@<fps>`, REVIEW1118: 전면·후면·렌즈마다 센서 읽기 속도가 달라 따로 둠, 11/17 값은 새 키로 옮기지 않아 다시 측정됨). 가상 기기(듀얼·트리플 카메라)는 확대 중 물리 렌즈가 바뀌어도 키가 같아 렌즈별 오프셋 차이가 섞일 수 있음: 렌즈별 `measured_base_ms`가 실제로 다른지 확인 뒤 키를 나눌지 정한다. 측정 1회 약 15.7 ms(Debug, 초당 최대 20회, utility 큐)라 CPU 부담을 함께 볼 것. Multi Camera에는 아직 적용 안 함.
  - 11/17 iPhone 11 Pro 정지: 측정 976회 실패 0, 노출 읽힘, 흔들림 부족으로 미적용(정상).
  - 11/17 iPhone 18 Pro Max 손 흔들기(Build 134, 4032×3024@30, ±30°): 저장본의 문 모서리 각도를 프레임마다 재서 원본과 비교하니 ±30° 안은 잔차 2.9° RMS(원근 오차 포함 상한), 30°를 넘는 프레임은 넘은 만큼 그대로 남음(최대 51°, 상한 모델과 1.2° RMS로 일치) → 원인은 싱크가 아니라 각도 상한(HZFULL1117). 같은 테이크에서 싱크 추정은 `correlation 0.35`·`gain 0.18`로 미적용(정상 거부): 프레임 사이 회전이 커서(초당 300°대) Vision 정합이 맞지 않음. 이어진 약한 흔들기에서 `confident=true`, `measured_base_ms 6.52`가 저장됨. 남은 것: 60·120fps, 세게 흔들 때도 쓸 수 있는 정합(쌍 거르기 또는 더 짧은 간격), 원본 로그 `/Volumes/BOKKICamWork/logs/hz18-shake1/`(외장 이미지라 보관 안 됨).
- [ ] HZFULL1117 [손][18] Leveling Full(각도 목록의 `Full`, 값 180): 어떤 기울기든 한 확대율로 수평 유지. 크롭은 프레임 대각선 각도에서 더 커지지 않아 4:3은 1.67배(4032×3024 → 2418×1814, ±30° 대비 변마다 약 8% 작음), 16:9는 2.04배(1080p → 940×528, 약 14% 작음). 11/17 iPhone 11 Pro 정지 녹화(`-camera.horizon.fixedCropAngle 180`)로 `crop_scale 2.04`·302프레임 누락 0 확인. 남은 것: 30°를 넘게 세게 흔든 저장본이 수평인지(Build 135), 사진·Multi Photo에서 Full의 저장 크기와 미리보기 크롭이 맞는지. (16:9 해상도 손실 결정은 4절)
- [ ] ACTMODE1024 남은 것: 발열 가드 강등·복귀와 녹화 중 보류(`stabilization_thermal_band*` 0건, 10~20분 연속 촬영 필요), Horizon + Action 충돌 표시(Horizon 컨트롤 탭이 안 먹어 미확인, 접근성 프레임 23.7×11.7 의심), 손떨림 화질·지터 RMS·롤 유지 [손], 시작 지연 +150 ms 이하(LGTIP1015A), 모드 5의 4K 지원 여부 [11][18].

LUT·색·필터
- [ ] IP18·Chart: Chart 측정과 Berlin·Dublin·Helsinki·Zurich 튜닝 [손]. Dublin 강화(DUBLIN1111)와 Helsinki 피부 보존 0.75(CLOUDY1111)는 기기 미확인. 절차는 `docs/lut-recipe.md`.
- [ ] IP18·Chart: Custom·가져온 LUT 튜닝 직접 조작, 실제 얼굴 색 [손]
- [ ] IP18·Chart: Seoul 얼굴 뽀샤시·주름 완화 실제 얼굴 확인, LUT 목록의 얼굴+반짝이 아이콘 확인 [손]. 미리보기 체감과 저장본 일치까지 봅니다.
- [ ] 실기기 사진: 실제 인물 조명별 사진 검수 [손] (docs/review-2026-10-05/pending-validation.md:14)
- [ ] LIVECOLOR1105 실시간·후처리 실제 촬영 색 비교 [손].
- [ ] LUTSTEP1111 새 고사양 필터 5개: London·Seville·Marseille 기기 색 일치, 녹화·미리보기 눈 확인 [손]. 이름은 11/12 사용자 확정(London·Seville·Marseille·Nice·Naples·Tromso).
- [ ] LUTPIXEL1111·LUTTONE1111 고사양 LUT: 저장 영상·미리보기 눈 확인 [손], 10비트·HLG 일치 프로브(`-ShotGuideUITestLiveLUTParity x420`), 10분 발열, iPhone 18 Pro(19,2), 프로브가 정상 녹화를 `failed`로 적는 원인. `test.md`.
- [ ] CLOUDY1111 Nice 필터: 실기기와 맑은 날 사진 확인 [손]. (이름 확인은 4절)
- [ ] PRINT1111 Naples(사진 전용)·NIGHT1111 Tromso: 실기기 미리보기·저장 사진·영상, 사진 아이콘, 영상 모드에서 Naples가 빠지는지 확인 [손]. 맑은 날 사진의 Tromso·Nice. (이름 확인은 4절)
- [ ] LUTSAPPORO1111 Sapporo 필터: 실기기 미리보기·사진·영상과 실제 얼굴 확인 [손]. 이름 Sapporo, 은은한 밝기, 나뭇잎도 크림으로 바꾸는 것은 사용자 확정(2026-11-11).
- [ ] LUTJEJU1111 Jeju 필터: 실기기 미리보기·사진·영상과 실제 얼굴 확인 [손]. 이름 Jeju는 사용자 확정(2026-11-11).
- [ ] VIDGRAIN1112·VIDSTYLE1112 (11/12, 사용자: 동영상에서 되는 LUT 늘리기): Porto(그레인)·Manila(색 노이즈, 샤픈 빠짐)·Seoul(얼굴 글로우 빠짐)은 녹화 중 실시간 그레이딩. 그림 효과 8개(Brussels·Florence·Mumbai·Rio·Mexico City·Montreal·Cape Town·New York)는 일반 Video에서 원본으로 녹화한 뒤 정지 후 그레이딩(사용자 결정, VIDLIVE1112의 유일한 예외). Naples는 사진 전용 유지. iPhone 11 Pro 확인: Porto 1080p30 실시간 124프레임·누락 0(`lut_live_bake_finished`), Brussels 4초 영상 후처리 12.3초(`lut_export_source_quality`). 남은 것: 저장본 화면 눈 확인, Manila·Seoul 녹화, 색 일치(`-ShotGuideUITestLiveLUTParity`), 4K·긴 영상 후처리 시간, 후처리 중 진행 표시, Multi Camera·Dual Aspect에서는 그림 효과 미적용(의도) [손].
- [ ] VIDLIVE1112 남은 확인: 영상 모드 목록에서 실시간 불가 look이 흐리게 보이는지 [손], 저장 LUT 영상 눈 확인, iPhone 11, Multi Camera 실시간 PiP + LUT, Action(보정 단계가 전부 lookahead라 LUT를 고르면 Action이 꺼짐) 확인. 기록: `test.md` VIDLIVE1112.
- [ ] GLOW1114·STAR1114 패널 정지 화면 [11][18][손]: 열 때마다 새로 잡히는지, 기본 미리보기(프레임 없음)에서 한 장 받아 오는 시간(최대 2초), 닫은 뒤 미리보기 프레임 탭이 다시 꺼지는지(`preview_frame_delivery_policy` `native_preview_only`), 가로로 들었을 때 패널 정지 화면의 각도. Multi Photo는 단일 렌즈 프레임이 없어 룩 메뉴 참고 사진을 씁니다.

Multi Photo·Merge
- [ ] MPOUT1112 (11/12 사용자 결정: 4장 모두 결과물): Processed + 합성 Multi Photo의 결과 목록이 합성본(맨 앞) + 역할별 사진 3장을 돌려줌. 단위 테스트로 확인. 남은 것: 최근 사진 썸네일·앨범에서 4장이 이번 촬영으로 묶이는지 실기기 확인 [손].
- [ ] MPFLASH1110: Multi Photo 플래시 탭 순환 Off↔On 손 확인, STABFMT1110 렌즈·fps별 판정(iPhone 11에는 해당 조합 없음) [18].
- [ ] WIDEBIG1112 (11/12, 사용자: 1x 기준으로 초광각을 늘려 붙인 큰 사진 한 장): Multi Photo 상단 줄 `Merge` 메뉴(Off / Wide + Ultra Wide (big), 기본 Off, `camera.multiPhoto.mergeMode`). 켜고 Wide·Ultra Wide를 함께 고르면 역할별 사진에 더해 합성본 1장 저장(`WideExtendedCompositionCore`, 캔버스 = wide × 배율 ≈ 48 MP, 64 MP 초과 시에만 비례 축소). 기기 플래그(`composesMultiPhoto`)·50 ms 규칙 없이 두 렌즈 간격 500 ms까지 허용, baseline 배율 2.0에서도 동작. 호스트 단위 테스트와 generic iOS 빌드만 통과, **실기기 미확인**. 확인할 것 [11][18]: 메뉴 열림·선택 유지, `wide_extended_composition_completed`의 canvas·zoom_ratio·shift·registration_scale·confidence·skew_ms·applied_scale 값, iPhone 11 두 렌즈 실제 간격이 500 ms 안인지(넘으면 `wide_extended_composition_blocked`), 48 MP 렌더 시간·메모리(iPhone 11, 소프트웨어 렌더 경로 포함)·HEIC 저장, 이음새·시차(가까운 피사체)·색 일치 눈 확인, 세로/가로 방향, LUT 적용본 합성, 사진 앱에 합성본+역할 사진 묶임, iPhone 18의 24/48 MP wide에서 64 MP 상한 적용. 켜면 그 촬영의 기존 3렌즈 합성 대신 이 합성본이 만들어짐(합성 자리 1개, 결정은 4절). 11/12 iPhone 11 Pro 실행: 합성 완료(6244×8326, 28 MB, 촬영 간격 902 ms라 제한을 1.5초로 올림), 사진 4장 저장. 책상 위 근접 장면이라 시차로 정렬 신뢰도 0.12·정렬 미적용, 경계에서 케이블이 이중으로 보임. 먼 장면 화질·경계, 밝기 보정값(0.65로 제한에 걸림), 48 MP 처리 시간·메모리, Merge 메뉴 손 조작은 미확인 [손]. 11/12 추가: 광각이 1배보다 훨씬 어두운 장면에서 가운데 1배 사진이 밝은 사각형으로 뜨던 문제를 위치별 밝기 맞춤(겹치는 영역의 저주파 밝기 비율 지도)으로 수정, iPhone 11 Pro 합성본에서 사각형 사라짐 확인. 남은 것: 근접 장면의 시차로 인한 이중상(정렬 신뢰도 0.10), 아래쪽 경계의 약한 단차, 큰 크기 결과 눈 확인(검증 내보내기는 320px, `-camera.validation.thumbnailSide`가 사진 경로에 안 먹음), 촬영 1회 `AVFoundation -11819`(미디어 서비스 재시작) 발생 후 재시도 성공.
- [ ] DISTTABLE1112 (11/12, 사용자: 기기·렌즈별 왜곡 표, 값은 ①기기 보고값 ②차트 ③사용자 보정 순): 1단계만 됨. 표·맞춤·선택 규칙(`CameraContracts/LensDistortionTable.swift`), 큰 합성에서 표가 있는 렌즈만 기존 radial 커널로 펴고 붙임(`distortion_source`·계수·`distortion_status` 기록), 측정 인자 `-ShotGuideUITestDistortionProbe`. 내장 표는 비어 있어 지금 합성 결과는 전과 같음. 남음: 두 기기에서 측정 인자 실행(값이 실제로 오는지, 가상 카메라 측정 촬영이 되는지 미확인) → `distortion.json`을 `LensDistortionTable.bundled`에 넣기. 초광각은 기기 자체 보정이 켜져 있으면 기기 보고값(보정 전 렌즈 기준)을 쓰지 않으므로 그 위에 남는 오차는 2단계(차트 미세 조정, `refinement` 칸)에서 채움. 3단계 사용자 보정 안내. 수평 보정으로 돌린 사진·렌즈 2개 기기(프로파일 없음)·촬영 직후 받은 값이 다음 촬영부터 쓰이는 점 확인.
  - 11/12 튜닝 준비: iPhone 11 Pro는 기기 보고값이 오지 않음(세 렌즈 모두 `photo_without_calibration_data`)이고 Multi Photo 광각은 iOS 보정이 이미 켜져 있어, 표 값은 1배·광각 쌍에서 남은 왜곡을 재서 채운다(`LensPairDistortionFitter`, `Scripts/tune_lens_pair.swift`, 합성 그림으로 검증). [손] 먼 장면 쌍이 있어야 값을 넣을 수 있음: 표(`LensDistortionTable.bundled`)는 아직 비어 있고 합성은 전과 같다. 2단계(차트)·3단계(사용자 보정 화면)는 같은 맞춤을 쓰며 화면은 미착수.
  - ZOOMMEAS1113(11/13): 합성이 어긋나던 주원인은 왜곡이 아니라 배율. 화각으로 계산한 1배/광각 배율 2.065가 실제 사진에서는 1.92~1.94(두 장면 다섯 쌍)였고, 7% 차이는 정합 허용(4%)을 넘어 광각이 약 3% 크게 남았다. iPhone 11 Pro(`iPhone12,3`)에 실측값 1.93 적용(`WideExtendedCompositionPolicy.measuredZoomRatios`), 캔버스 6244×8326 → 5836×7782. 같은 방 장면에서 문 모서리 끊김·스탠드 이중상이 크게 줄어듦을 확인. [손] iPhone 18 Pro Max는 미측정(같은 문제가 있을 수 있음): `BOKKI_TUNE_ZOOM` 없이 스크립트를 돌려 `scale`을 보면 된다(실제 배율 = zoom / scale).
  - 왜곡 표 첫 값(11/13): iPhone 11 Pro 광각 k1 = 0.10(`source: measured`, iOS 보정 뒤 남은 값). 두 렌즈가 약 67° 대각선으로 떨어져 있어 그 방향의 시차를 빼고(`--parallax automatic`) 수직 성분만으로 맞춤: 방 안 네 쌍에서 0.080·0.096·0.105·0.106, 오차 2.0~3.2px(4032px 기준). 적용 후 같은 방에서 `distortion_status backUltraWide:applied`, 문 모서리·스탠드 이음매가 배율만 고친 결과와 같거나 조금 나음(구도가 달라 엄밀한 비교는 아님), 캔버스 7469×5603. 근거가 약함(왜곡 항으로 줄어드는 오차 약 10%, 실내 한 장면): [손] 창밖 등 전체가 먼 장면에서 재측정해 값 확정.
  - MERGEPV1113(11/13, 사용자): Merge를 고르면 망원을 쓰지 않고(미리보기·촬영 모두 `backUltraWide,backWide`, iPhone 11 Pro 로그로 확인: 촬영 그래프 cost 0.41) 0.5배 미리보기 위에 1배 화면을 합성될 자리(배율 1.93, 중앙)에 얹는다. iPhone 11 Pro 세로 화면 확인. 저장된 렌즈 선택과 레이아웃은 건드리지 않아 Merge를 끄면 돌아온다. [손] Merge 끔 복귀·가로 방향·탭 초점(1배 영역을 탭하면 두 렌즈 모두 초점)·iPhone 18 미확인.
  - MERGEBLK1119(11/19): 폰에서 합성본의 광각 바깥(초광각 부분)이 검게 나오던 문제. 원인은 렌더 메모리 예산(128MB)이 출력 캔버스(5651×7534 = RGBA8 162MB)보다 작아서, 오류 없이 바깥이 비었다(맥은 같은 예산에서 정상이라 단위 테스트로는 안 잡힘). iPhone 11 Pro 빌드 135에서 예산별로 쟀다: 128·160MB 검정, 192·256·512·2048MB 정상. 예산 = max(128, 원본 1장, 캔버스×4바이트×1.5)로 수정(`renderMemoryTargetMegabytes(…outputPixels:)`), iPhone 11 Pro 실행 뒤 정상 확인. [ ] 남은 것: iPhone 18 Pro Max에서 같은 확인(원 보고 기기), TestFlight 빌드에 반영. iPhone 11 Pro 메모리 피크는 예산 260MB에서 557~601MB(전 511MB)로 확인.
  - MERGEOFF1120(11/20, 사용자: 머지는 적자, 한방에 찍히는 기능만 유지): Merge 메뉴를 숨기고 모드를 항상 off로 고정했다(`MultiPhotoMergeMode.isOffered = false`, 저장값·런치 인자도 무시). 머지 코드·Adjust·미리보기 정렬 파일은 그대로 두었고 스위치를 true로 바꾸면 되살아난다. 두 실기기에서 Multi Photo 한 번 촬영 시 렌즈별 사진 3장(각 3024x4032)이 저장되고 합성본은 없음을 확인. 근거(PHOTORES1119): 광각+초광각 동시 촬영은 두 기종 모두 최대 12MP(멀티캠·가상 카메라 동일), iPhone 18 Pro Max 단독 렌즈만 48MP. 머지는 가운데가 초광각 단독보다 선명하나 이음새(깊이 차이)가 약점. 되살릴 때 남은 일: 이음새, Adjust 세분화, 목표 원 캘리브레이션, 0.5x 보정 끔 연동.
  - CROPDIM1120(11/20, 사용자: 비율에 따라 미리보기 음영이 저장본과 안 맞음): 사진 모드에서 센서 래스터는 가로, 뷰포트는 세로인데 표시 회전이 0이라 크롭 박스가 틀린 축에 그려졌다(16:9 사진이 좌우로 잘려 저장되는데 위아래가 음영). `photoCaptureBox`(GuideEditorView+Handlers.swift)가 래스터·뷰포트 방향이 다르면 4분의 1 회전으로 계산한다. 확인: iPhone 18 Pro Max 세로 16:9·1:1과 iPhone 11 Pro 가로 16:9·1:1에서 음영 폭 비율이 저장 크기와 같음(2268x4032, 3024x3024, 4032x2268). 미확인: 9:16·4:3, 가로 두 방향(왼쪽/오른쪽), Horizon Lock 켠 상태, 비디오 모드의 음영. 같은 검증 인자는 `-camera.photo.aspectRatio 16:9|1:1`.
  - MERGEPREV1119(11/19, 사용자: 미리보기를 저장본처럼): 머지 미리보기의 초광각에도 저장본과 같은 자동 정렬(원근 변환 + k1 변화)을 적용. 미리보기 좌표로 광각 자리(footprint)를 정해 두 라이브 프레임에서 2초마다 측정(`WideExtendedCompositionCore.measurePreviewAlignment`, 512px, 백그라운드), 새 값과 이전 값을 절반씩 섞어 화면이 튀지 않게 하고, footprint나 straightening이 바뀌면 처음부터. 연속 3번 실패하면 끔. 국소 워프·레지스트레이션(이동+배율 탐색)은 미리보기에 없음. 로그 `merge_preview_alignment`(`applied`·`model`·`k1_delta`·`rotation_deg`·`matches`). iPhone 18 Pro Max 실기기: 정적 장면에서 19회 측정 모두 적용(homography 대부분, 가끔 similarity), k1_delta 0.014~0.046, rotation 0.07~0.4°, 화면에 검은 영역·튐 없음. [ ] 남은 것: 같은 장면 전후 눈 비교, 모델이 homography/similarity로 번갈아 바뀌며 k1_delta가 0.02↔0.045로 흔들림(이력 필요), 손으로 든 상태의 안정성, 미리보기 프레임레이트 영향 측정, iPhone 11 Pro 확인, 단위 테스트(호스트 빌드는 PAIDQA1120에서 복구).
  - MERGEAUTO1119(11/19, 사용자: 촬영 뒤 자동 최적화, 어떤 각도로 찍어도 맞게): 정합(이동+배율) 뒤에 자동 정렬 단계 추가. 광각 가장자리를 따라 두 줄 + 안쪽 5×5 격자의 패치를 NCC로 초광각에서 찾고(`LensPairMatcher`), 남은 차이를 원근 변환(8자유도: 렌즈 사이 회전·기울기, 가까운 평면의 원근) + 초광각 k1로 맞춘다(`LensPairAlignmentFitter`, Levenberg–Marquardt, 이상치 2회 제거, 모델 사다리 homography → similarity → none, 상한: 회전 2°·배율 3%·이동 0.02·원근 0.04·k1 0.1, 수동 Adjust가 있으면 절반 이하). 이음새 오차(`seam_error`, 광각 가장자리 띠의 블록별 평균 제거 절대차)가 3% 이상 줄 때만 초광각에 적용(k1은 기존 왜곡에 더해 한 번에, 변환은 `CIPerspectiveTransform`). 새 UI 없음, 미리보기는 그대로(저장본에만 적용). 로그: `auto_model`·`auto_fit`·`auto_reason`·`auto_matches`·`auto_rotation_deg`·`auto_k1_delta`·`auto_perspective`·`auto_rms_px`(전>후, 4032px 기준)·`seam_error_before`·`seam_error`. 맥에서 실제 사진 쌍: iPhone 18 Pro Max 욕실 7.5→3.9px(seam 0.0157→0.0143), iPhone 11 Pro 방 24→15px. iPhone 11 Pro 실행 2회: homography 적용, 22→13px·15→7.6px, seam 0.0399→0.0372·0.0388→0.0361, `render_ms` 3225~3485(수정 전 빌드 135는 2031이나 그때는 바깥이 검게 비던 렌더라 자동 단계만의 증가분은 미측정), 피크 557~601MB. 로컬 워프(같은 날): 전역 보정 뒤 남는 시차를 매치 잔차의 가우시안 가중 평균(`LensPairResidualField`, 64×48 격자, σ 0.06, 최대 0.006)으로 펴 `CameraMetalImageKernels.displacementWarp`(새 Metal 커널)로 초광각에 적용, 이음새 오차가 3% 더 줄 때만. 로그 `local_warp_px`·`local_warp_matches`. 맥 실제 사진: iPhone 18 Pro Max seam 0.0143→0.0129(최대 4.3px 이동), iPhone 11 Pro 방 0.0382→0.0329. iPhone 11 Pro 실행 3회: 2회 적용(15.0·12.2px), seam 0.0361→0.0296, 0.0356→0.0327, 1회는 전역 보정조차 이득 없어 그대로(0.0356); `render_ms` 3450~3510(변화 없음), 피크 600~637MB. 눈으로: 타일·벽은 매끈해졌으나 욕조 모서리처럼 깊이가 불연속인 곳의 계단은 남음(부드러운 변위장으로는 불연속을 못 맞춤). 작업 크기 1024→768(같은 날): iPhone 11 Pro 실행 `render_ms` 2950(3450 안팎에서 약 0.5초 감소, 수정 전 빌드 2031 대비 증가분은 약 0.9초), auto_matches 63, seam 0.0412→0.0318, 둘레는 검지 않음. 이음새 오차가 크면 페더를 넓힘: seam 0.03 미만은 그대로, 0.08에서 저신뢰 폭(`lowConfidenceFeatherFraction`)까지 선형(`featherWidenFromSeamError`·`featherWidenSpan`, 맥 테스트 통과, 기기에서 폭 변화는 `feather_pixels`로 확인 가능하나 눈으로는 미확인). [ ] 남은 것: iPhone 18 Pro Max 실행(저녁), 자세 9종(pitch 0/−30/−60 × roll 0/45/90) 전후 비교 [손], 자동 단계만의 시간을 끈 상태와 비교한 값(총 시간 차이로만 추정), 가까운 물체의 시차는 변환 하나로 못 맞춤(욕조 모서리·천의 어긋남 남음; 이음새 따라 국소 워프가 다음 후보, 결정 필요), 보정 뒤 캔버스가 최대 4% 줄어듦(초광각의 유효 영역이 줄어서), 계획의 나머지: 촬영 자세(중력) 기록·중력 평면 후보·기기 R로 만든 시작값·기기별 값 축적은 미구현(자세 기록은 쓰는 곳이 생길 때 같이). 수동 k1이 −0.185처럼 크면 자동 단계는 상한 때문에 아무것도 하지 않는다(`auto_reason=…_k1`).
  - MERGESYNC1113(11/13): 사진 셔터 시차 해결. 원인은 촬영용 센서 포맷: 4:3 사진을 요청하면 '1080p 이하' 제한 때문에 640×480 포맷만 남았고(그 사이에 4:3 포맷이 없음), iPhone 11 Pro는 이 포맷에서 일부 렌즈의 사진을 요청 뒤 한참 지나 찍는다(1배 0.65~0.84초, 단독 촬영도 같음, 3렌즈 한 번은 망원 0.98초). 제한을 1920×1440으로 올리자 모든 렌즈가 이미 들어온 프레임으로 찍는다: Merge 2렌즈 시차 0.70~0.87초 → 0.13~0.20초(그래프 cost 0.45), 3렌즈 세 장이 0.19~0.22초 안(cost 0.53 → 0.59). 망원 제외·`speed` 우선은 효과가 없었다. 시차 값(`skew_ms`)은 사진의 실제 촬영 시각으로 계산(전에는 처리 완료 시각). 로그 `capture_format_applied`(렌즈별 포맷·후보), 실험 인자 `-camera.multiPhoto.captureFormat small|largest|unbinned|fourThirds`, `-camera.multiPhoto.captureQuality speed`. [손] iPhone 18 Pro Max 미확인(11/13 새벽 연결 끊김): 큰 포맷에서 cost·예산 초과 여부와 시차. [ ] 남은 0.19초는 광각이 약 0.25초 전 프레임을, 1배가 약 0.06초 전 프레임을 쓰는 차이: 더 줄일 수 있는지 미확인.
  - MERGESYNC1113 추가 실측(11/13 오후, iPhone 11 Pro): Merge 등 2렌즈 이하 촬영은 입력 30fps(3렌즈는 15fps 유지): 광각·1배 시차 0.12~0.25초 → 0.06~0.09초, 그래프 cost 0.45 → 0.69. 3렌즈 12회 번갈아 비교(새 포맷 6·이전 포맷 6): 실패 0/12. 새 포맷은 광각·1배가 항상 0.16~0.22초 안, 이전 포맷은 1배가 0.7~1.1초 늦음(6회 중 5회). 망원은 두 포맷 모두 가끔 2~3초 늦다(새 포맷 6회 중 2회, 이전 6회 중 2회): [ ] 원인 미확인(망원 고유). (−11819 자동 재시도 없음은 3-9)
  - DEVCAL 저장 기록: 재실행 뒤 첫 화면부터 저장된 기기 배율로 시작하는 것 확인(11/13, 첫 실행 1.93 → 재실행 2.043). (초점마다 다시 기록하는 문제는 3-4 REVIEW1111 센서 폴링 항목과 합침)
  - MERGEADJ 패널 버튼 44pt(11/13): 세로 화면에서 패널이 1배 상자 아래쪽 약 1/4을 가림. [손] 써 보고 유지 여부 결정(두 열 배치 또는 30pt 복귀).
  - MERGEADJ1113(11/13, 사용자 결정): Merge 미리보기 수동 정렬. Merge 메뉴 안 `Adjust` → 미리보기 위 패널(`Left / Right`·`Up / Down`·`Size`·`Distortion` 각 `− 값 +`, 길게 누르면 연속, `Reset`·`Done`). 최소 단위는 위치 0.0005(4032px 사진에서 약 2px)·배율 0.001·k1 0.005, 한계는 위치 ±0.05·배율 0.95~1.05·k1 ±0.30. 값은 센서 기준으로 기기에 저장(`camera.multiPhoto.mergeAdjustment`)하고 미리보기(광각 화면에 왜곡 보정을 실시간 적용)와 저장되는 합성(정합의 출발 위치, 배율, 광각 k1) 양쪽에 쓴다. 기본값은 센서 중앙 + 기본 왜곡 표. iPhone 11 Pro 확인: 패널 표시(가로로 세운 상태), 인자로 넣은 값이 합성 로그에 반영(`adjust_*`, `zoom_ratio 1.9377`, `distortion_ultra_wide 0.12`, `distortion_source user`). [손] 버튼을 손으로 눌러 본 적 없음: 네 방향이 보는 방향대로 움직이는지(세로·가로), 길게 누르기, 패널이 1배 상자를 가리는지, 미리보기 15fps 유지·발열, 앱 재시작 뒤 값 유지, iPhone 18. `Size`의 +는 배율 숫자를 올려 화면의 상자는 작아진다. 패널 버튼 높이 30pt(디자인 최소 44pt 미만). 화면만 찍으려면 `-ShotGuideUITestMergeAdjustPanel`, 값 주입은 `-camera.multiPhoto.mergeAdjustment '{offsetX="0.004";scale="1.004";}'`(JSON 문자열은 인자로 전달되지 않았음).
  - MERGEZOOM1113(11/13, 사용자 결정): Merge의 Adjust 패널이 열려 있는 동안 미리보기를 두 손가락으로 1~8배 확대, 한 손가락으로 이동, 두 번 탭으로 복귀. 광각·1배를 한 번에 합성해 카메라 프레임 자체를 확대해서 그린다(화면 픽셀을 늘리는 방식이 아님). 패널이 열려 있는 동안 탭 초점·길게 눌러 잠금은 꺼지고, 확대 중에는 격자를 숨긴다. iPhone 11 Pro에서 실행 인자(`-ShotGuideUITestMergeAdjustZoom 4`)로 4배 화면 확인. [손] 손가락 제스처(확대 기준점, 이동 한계, 두 번 탭), 패널 버튼과의 터치 간섭, 15fps라 끊겨 보이는지, 세로로 든 상태, Horizon 켠 상태는 미확인.
  - MERGEHZ1113(11/13, 사용자 승인): Horizon으로 수평 보정된 사진의 Merge. 보정은 렌즈별 사진을 중심 기준으로 돌리고 가운데를 자르며 크기는 키우지 않는다. 실제 적용된 기울기와 보정 전 크기를 사진마다 기록(`MultiPhotoAsset.horizonLeveling`, 촬영과 합성이 같은 `HorizonLeveling.appliedRoll` 사용)하고, 합성은 위치 값(수동 조정·기기 중심)을 그 각도만큼 돌려 보정 전 픽셀 기준으로 적용하며 왜곡 반경도 보정 전 긴 변을 쓴다. 촬영 직후 합성과 지연 합성 모두 적용, 정보가 없으면 결과는 이전과 같다. 배율은 변화 없음(테스트로 확인). 회전된 사진의 가장자리 1px 고리(크롭 반올림으로 일부 비어 있음)를 합성에서 제외(요청 외 수정: 그 고리가 광각 전체를 어둡게 만들던 원인, 캔버스 약 2px 축소). Mac 테스트(실제 보정 함수로 만든 쌍, 정합 불신 상태 평균 오차): +8° 6.13→1.05, −12° 5.68→1.14, 고정 10° 4.45→1.13, 비보정 기준 0.80. 로그 `horizon_roll_degrees`·`horizon_source_long_side`·`horizon_mismatch`. Merge 미리보기는 광각+1배를 통째로 회전해 그려서 같은 문제가 없음. [손] 실기기 미확인: Horizon 켜고 폰을 10° 안팎 기울여 찍어 위 로그와 이음매 확인(세로 사진 포함), LUT 켠 경우.
  - [ ] 폰을 숙였을 때 1배 광학 중심 이동(11/13): intrinsic으로 세로 8px(1080 기준) 이동을 확인(DEVCAL1113). 기기 중심 위치 적용(`deviceCentreOffset`)을 켜면 따라가지만 부호 확정 전이라 꺼져 있음. 같은 먼 장면을 수평·아래 45°·위 45°로 찍어 `wide_extended_device_check`로 확인.
  - 참고(11/13 확인): Multi Photo는 항상 최대 크기로 찍은 뒤 설정된 해상도로 줄여 저장한다(`resizedPhotoData`). 해상도 설정을 바꿔도 촬영 포맷과 셔터 시차는 같다.
  - DEVCAL1113(11/13, 사용자: 폰마다 보정값을 읽어 기본값으로): 미리보기 영상 프레임의 intrinsic(초점거리·광학 중심)과 렌즈 간 extrinsic을 개체별로 읽는다(`lensGeometrySnapshot`, `DeviceLensGeometry`). iPhone 11 Pro 실측: 1배 fx 1384.5/1364.4(초점 위치 0.77/0.71), 광각 fx 718.7(고정), 비 1.926/1.898(사진으로 잰 1.92~1.94와 일치), 1배 광학 중심은 읽을 때마다 세로 8px(1080 기준) 이동(손떨림 보정·자세), 렌즈 간 회전 0.16°·0.10°·roll 0.02°(회전 조정 항목 불필요), 거리 15.0mm 대각선. Merge 배율 기본값 순서: 지금 폰이 알려 주는 값 → 저장해 둔 그 폰의 값(`camera.multiPhoto.deviceLensDefaults`) → 기종 측정표(1.93) → 화각 계산 → 2.0. 수동 `Size`는 그 위에 곱한다. iPhone 11 Pro 확인: 합성 3회 `device_source live`, `zoom_ratio 1.934~1.937`. 중심 위치는 계산·기록만 하고 적용은 `-camera.multiPhoto.deviceCentreOffset YES`일 때만(기본 꺼짐): 3회 비교에서 예측(-0.001, +0.003~0.005)과 정합 측정(-0.005, +0.005)의 부호는 두 축 모두 같았으나 정합 신뢰도가 0.08~0.18로 낮고 실내라 시차가 섞여 확정 못 함. [손] 먼 장면(정합 신뢰도 0.25 이상)에서 `wide_extended_device_check`의 `difference_offset_*`가 0 근처인지 확인 후 켤 것. 왜곡 표는 폰에서 못 받음(시도하지 않은 구성 둘: 구성 렌즈 각각의 iOS 보정을 commit 전에 끄기, depth 경로. 둘 다 보정을 끈 상태의 값이라 Multi Photo 광각 사진에 그대로는 못 씀). [손] iPhone 18 미확인(extrinsic이 오는지 포함), 재실행 뒤 저장값 사용 미확인.
  - iPhone 18 Pro Max 배율(11/13, 방 장면 두 쌍): 실측 1.81~1.83이고 앱이 만든 합성본도 1.82로 맞아 있어 배율 보정은 필요 없음(iPhone 11 Pro와 달리 화각 계산값이 맞음). 왜곡 k1은 두 쌍에서 −0.05~+0.10으로 흩어져 값을 넣지 않음: [손] 먼 장면에서 재측정.
  - IDZOOM1113(11/13): `tune_lens_pair --identify`가 준 배율과 그 주변 배율(1.75~2.07)을 모두 시도하도록 수정. iPhone 18 두 쌍과 iPhone 11 두 쌍에서 1배·광각·합성본을 모두 맞게 가림. (측정 배율을 직접 줘야 하는 문제는 3-11)
  - SEAMGAIN1112(11/12): 광각 밝기 올림 상한 3배 → 8배(선형 기준). 어두운 실내에서 1배가 밝은 상자로 남던 원인. iPhone 11 Pro 책상 근접 장면은 두 렌즈 차이가 약 5스톱이라 이 상한으로도 다 못 메운다.
  - [손] 퇴근 후: iPhone 11 Pro를 잠금 해제하고 케이블을 뽑았다 꽂은 뒤(11/12 오후 devicectl 파일 복사가 응답 없음, 실행·프로세스 조회는 됨) 먼 장면으로 고정하고 `./Scripts/tune_lens_pair_device.sh` 실행. 스크립트 전체 흐름(촬영→원본 크기 4장 받기→렌즈 식별→측정)은 11/12 저녁 iPhone 11 Pro에서 끝까지 확인(근접 장면이라 측정은 거부됨). 받아 온 파일 순서는 촬영마다 달라서 도구가 그림으로 렌즈를 가린다(`--identify`).

그리드·오버레이·메뉴·UI
- [ ] 실기기 UI: 오버레이 편집기 손 확인 (test.md:720,735,755,800)
- [ ] 실기기 UI: 화면 수락 [손]: UXOPT03 녹화 시간 표시(두 기기 드리프트 0 측정됨), UXOPT05 녹화 중 상단 행이 0.38로 어두워짐, UXOPT09 모드 전환 진행 표시(레일 아래 2pt).
- [ ] POPINVIEW1112 (11/12, 사용자: 다른 팝업도 느림): 시스템 팝오버 10곳을 그리드 메뉴처럼 카메라 화면 안에 그리는 `cameraInViewMenu`로 바꿈(상단 선택 메뉴, 레이아웃 메뉴, 노출, 조리개, 인물 배경, 센서 메뉴, 설정 행 메뉴, Multi Photo 커스텀). 색상 휠만 시스템 팝오버 유지. iPhone 18에서 White Balance·Microphone·Timer 열림 확인(`-ShotGuideUITestMenuProbe <제목>`). 남은 것: 여는 시간 측정(iPhone 11), 손으로 밖 눌러 닫기·가로 화면·메뉴 안의 메뉴·설정 패널 안 메뉴(위로 열림)·센서 메뉴 확인 [손].
- [ ] OVLTAPOUT1112 (11/12, 사용자: 미리보기에서 고른 그리드는 그리드 아닌 곳을 누르면 선택 취소): 미리보기에서 선을 눌러 연 편집기는 편집 도구로 시작하고, 아무것도 바꾸지 않은 상태에서 빈 곳을 누르면 닫힘(바꾼 뒤에는 선택만 해제). 메뉴로 연 편집기는 그대로. 빌드만 확인, 실기기 터치 확인 [손].
- [ ] GRIDADD1112·GRIDROT1112·GRIDICON1112·OVLOFF1112 (11/12): 파이 그리드, 음식(접시·접시 3개), SNS 자르기(4:5·9:16), 오버레이 끄기, 그리드 모양 메뉴 아이콘, 프리셋 그리드를 든 방향에 맞춰 회전. iPhone 18 GRIDNIGHT1112 매트릭스(사진 19종×세로·가로 양쪽, Video·Portrait·Multi Photo·Creator·멀티캠 5개 레이아웃×6종+오버레이×실제 가로·세로 강제·가로 강제)에서 화면 위치·방향 확인. 남은 것: 메뉴 아래쪽 음식·SNS 행과 방향 선택 목록을 손으로 열기, iPhone 11 확인 [손].
- [ ] OVLPROP1112·GRIDNIGHT1112 멀티캠 그리드·오버레이: 오버레이는 저장 때 그린 화면 비율을 기록하고 여러 칸 미리보기에서는 그 비율로 칸을 채움(이전 저장분은 3:4로 간주). 그리드·오버레이는 칸 전체가 아니라 실제 영상이 보이는 영역에 그림(Equal Split·Speaker·Multi Photo에서 폰을 가로로 들면 검은 띠 위로 선이 나가던 문제 수정). iPhone 18에서 5개 레이아웃·Multi Photo 확인. 남은 것: 칸 위쪽 약 9pt가 상단 도구줄에 가림, 새로 저장한 9:16 오버레이, iPhone 11 확인 [손].
- [ ] GRIDPLACE1112 그리드 위치 수정: 편집기 선과 카메라 그리드 겹침, 미리보기 터치로 편집기 열기, 가로 화면, Creator, 저장 영역 가이드, iPhone 11 확인 [손].
- [ ] COMPGRID1112 구도 그리드: 메뉴에서 손으로 고르기·가로 화면 확인 [손].
- [ ] GRIDSLOW1111·GRIDINVIEW1112 그리드 메뉴: 화면 안 메뉴로 바꿔 iPhone 11 Debug 첫 회 291→160 ms, 이후 149→93 ms. 손으로 밖 눌러 닫기·사진 선택기·가로 화면·iPhone 18·Release 확인 [손].
- [ ] OVLTAP1111 미리보기에서 그리드 선 눌러 편집기: 실기기 터치 확인 [손].
- [ ] OVLSEG1111 편집기 선택 옆 +/삭제·선 이동: 실기기 조작 확인 [손], 삭제 버튼을 쓰는 UI 테스트 2개 점검.

### 2-6. PAY1120 7일 체험 + 일회성 구매 (구현됨, 미검증)
- 구현: `ShotGuide/PurchaseStore.swift`(상품 `com.taption.shotguide.unlock` 비소모성, 체험 시작일·시계 하한은 Keychain), `PaywallView.swift`, 설정 About 시트의 Purchase 섹션(상태·가격·Restore Purchases·환불 안내), `ShotGuideApp` 게이트, 로컬 `ShotGuide/Products.storekit`(9.99, 스킴 연결). 순수 로직 `Packages/CameraContracts/.../AccessPolicy.swift`(+테스트 5건 통과).
- 대기: 상품 ID·가격 확정과 App Store Connect 등록(참고 앱 Encoder의 $9.99 평생 해제를 따랐음), 실기기에서 `-ShotGuideAccess notStarted|trial|expired|unlocked`(Debug)로 화면 확인, Sandbox/StoreKit로 구매·복원·환불 확인, 체험 만료 시 녹화 중이던 촬영 처리, 잠금화면 캡처 확장(ShotGuideCaptureExtension)·Controls 위젯은 아직 잠기지 않음.

### 2-7. REMAIN1120 (11/20 코드 완료, iPhone 11 Pro만 확인함 [18 미확인])
- 확인함(iPhone 11 Pro): 단위 테스트 ShotGuideTests 915 통과 후 실패 4건(옛 버블 범위 값 2, 시작 인자가 덮어쓴 구매 테스트 2)을 고쳐 해당 클래스 292/0. 첫 화면 `notStarted|trial|expired|unlocked` 4상태 화면(스크린샷 `/Volumes/BOKKICamWork/tmp/REMAIN1120/shots`는 임시). 만료 화면에서 가격은 이 빌드에 StoreKit 상품이 없어 "Unlock"만 보임.
- 기기 미확인(코드·정책 단위 테스트만): PAY1120 만료 중 녹화 유지와 잠금화면 카메라·Controls 위젯 차단(확장이 `appContext`를 읽는지, 정지 직후 250 ms 안 재시작 틈, 사진·Multi Photo·인터벌은 보호 없음, 시계를 돌리면 잠금화면이 열릴 수 있음). 구매·복원·환불 Sandbox 확인.
- 기기 미확인(PAIDQA1120 11/20 수정): A4(복사 실패 알림·다음 실행 복구), A5, A6(사진 셔터 용량 검사, 200 MB는 추정값), B2, B3(중단 표시), B4·E7(인터벌 성공 횟수·연속 3회 실패 종료·카운트다운 정지), C5, C6, D5, 백그라운드 GPU 검사(호출부가 false를 받을 때 Core Image 대체 여부 미확인), E8, PostHog reason 1 제외(`multi_photo_service_...` 이벤트의 `reason` 키 이름은 확인 안 함).
- 결정 기록: 용량 부족 안내(녹화 시작 거부·용량으로 멈춤·사진 셔터 거부)는 11/14 결정대로 확인 버튼이 있는 알림으로 유지(알림띠 5초안은 되돌림). G5-15는 HDR만 바꾸면 고른 포맷 유지, 없으면 가장 가까운 포맷(알림 문구 없음). WRITERCOLOR1112 테스트는 더 이상 사진 앱에 저장하지 않음(이미 저장된 빨간 테스트 영상은 사용자가 사진 앱에서 직접 삭제). WIDEBIG1112는 Merge 숨김으로 해결. HZFULL1117은 현재 동작 유지.
- LIGHT1120: CameraLUTKit에 빛샘·햇살·렌즈 플레어·보케·프리즘·먼지·날짜 도장·글로우·안개·글리터와 Trails·Stars `tint`·`hue`(8973e51). 앱 영상 Metal 경로도 `tint`·`hue`를 그리도록 함(기기 영상 육안 미확인, 이 앱은 새 필드를 아직 노출하지 않음). 실제 사진 튜닝·48MP 실측 없음.
- UWGDC1120: 0.5x 초광각 보정 켬/끔을 센서 메뉴로 옮김, INTERVAL1120: 인터벌 셔터 빨강+정지 네모(둘 다 사용자 확인). iPhone 11 GDC 켬/끔 4장 프로브는 이번 실행에서 "done"으로 끝났으나 네 변형의 화각 값이 모두 105.2로 같아 켬/끔 차이가 값으로 보이지 않음(11/20 이전 실행에서는 켬 106.3·끔 107.8, 그때는 "Cannot Record") — 원인 미확인.
- 크롭 음영: 11/20 iPhone 11에서 9:16·4:3 촬영은 돌렸으나 저장본과 음영 박스를 비교하지 않음(native-capture 파일 크기만 확인). 가로 나머지·Horizon·영상 미확인.

### 2-5. 다른 기종 필요(보유 기기 없음)

- [ ] QAREL1114 TWOLENS1114: 실제 2렌즈 기종에서 Multi Photo·Merge 확인(기기 없음, 11 Pro에서 `-ShotGuideUITestHideTelephoto`로만 확인). 두 칸 배치에서 광각 칸이 납작하게 잘림. Merge·합성 레이아웃 메뉴가 2렌즈에서 맞는지.
- [ ] 실기기 영상·저장: 다른 A13 이하 기기, scratch 제거 readback (ver/IP11NIGHT1101.md:14,47)

## 3. 코드 작업

### 3-1. 저장·유실

- [ ] 11/2 리뷰: 영상 저장 검증은 파일 범위까지만 확인합니다. 파일 안의 비트 손상은 잡지 못합니다. `MediaTrackReadback.swift` `sampleTableTimeline`
- [ ] 11/2 리뷰: 고도는 정수 m로 저장되어도 통과합니다(재인코딩을 피하려는 선택). `EncodedPhotoMetadataWriter.swift` `gpsCoordinateTolerance`
- [ ] REVIEW1117 의심(미확인) 저장: `DeferredPhotoLibraryWriter.savePhotosBatch`가 createAssets 성공 뒤 readback이 계속 실패하면 자산을 다시 만들어 중복 가능. RAW + 지역 LUT + Processed only가 `.blocked`로 영구 미저장(UI가 RAW에서 LUT를 막는지 확인). 단일 Horizon 수평본 이동 실패 시 look 손실(`lutBakedLive=true`로 남음). enqueue 성공 뒤 미리보기 복원 오류가 "녹화 실패"로 표시(`RecordingSession.swift:255`). 정지 처리 중 모드 전환 시 aperture 등을 스냅샷 대신 현재 값으로 읽음. `publishOriginalIfRetriesExhausted`가 `.originalAndProcessed`로 강제해 이후 수동 재시도에서 보정본이 빠질 수 있음. 사진 접근이 limited일 때 삭제 판정 오판 가능.
- [ ] CODEREV1107 G8-9: 배치 원본 저장 확인에서 빠진 항목을 개별 저장으로 다시 만들어 같은 사진이 두 장 생길 수 있음.
- [ ] REVIEW1111 촬영 유실: Multi Camera 한쪽 파일이 아예 없으면 여전히 "실패" 알림(남은 쪽은 다음 실행에 거둬들임). 부분 결과 알림이 2초 상단 알림이라 곧 이은 "saved"에 덮임. Merge에서 렌즈가 빠진 촬영이 대기열에 실패로 보일 수 있음.
- [ ] REVIEW1111 → PAIDQA1120 A3: 30초 시간 초과 뒤 도착한 사진의 원본은 이제 저장되지만 룩·크롭·스탬프·위치 없이 들어감. 같은 계열로, 셔터가 풀린 뒤 처리 중인 사진이 앱 이탈·그래프 교체(`reset()`)로 끊기면 "Capture cancelled" 알림과 함께 룩 없는 사진만 남거나 유실 가능(기기 미확인). `CameraCaptureService+Completion.swift`, `+PreviewAndCalibration.swift` `reset`
- [ ] REVIEW1111 촬영 유실: 응답 없는 사진 delegate가 Multi Photo를 모드 이탈 전까지 막음(가능). `MultiPhotoCaptureService.swift`
- [ ] AUDIT1113: "Processed" 저장 설정이면 원본이 처리 성공 전까지 보관함에 가지 않음. `DeferredCaptureProcessing+Stages.swift`
- [ ] AUDIT1113: 저장 공간 정리가 실행마다 27개를 "삭제 대상"으로 판정하고 0바이트를 지우는 이유(APPOPT1116 전후 같음).
- [ ] CODEREV1107 G7-7: 손상된 `deferred-processing.json` 하나가 앱 활성화마다 백그라운드 처리를 다시 예약하고 자동 정리도 안 됨(11/14 QA에서도 남음). `DeferredCaptureProcessing+Queue.swift`
- [ ] CODEREV1107 G5-16: 미디어 없는 잠금 촬영 세션이 invalidate되지 않아 매 실행 다시 들어옴.
- [ ] CODEREV1107 G5-18: nominalFrameRate가 0인 소스면 오류 없이 1 fps 파생본.
- [ ] CODEREV1107 G8-7: `processPending`이 take 락 없이 stage를 써서 `processPriority`의 기록과 서로 덮을 수 있음.
- [ ] CODEREV1107 G8-8: 읽을 수 없는 레거시 `staging.json`이 대기열과 `hasPendingJobs`에서 빠짐(구버전 데이터 기기만).
- [ ] CODEREV1107: Dual Aspect 두 소스 내보내기 실패 시 부분 출력 폴더가 남을 수 있음.
- [ ] 버그: 사진 stage 실패 시 소실, pending 저널 누락 영구 잔존 (docs/review-2026-11-01/EDGE1101.md:23,38)
- [ ] 버그: Photos 거부에도 "It will retry", 영상 보류 알림 없음 (docs/review-2026-11-01/EDGE1101.md:24-25)
- [ ] 저장 큐(iPhone 14 제보): 멈춤 없는 경우의 재시작은 남아 있습니다: 발열 critical, 메모리 critical, 앱 이탈, 프리셋 대체 경로.

### 3-2. 오디오 (AirPods, 기기 확인 필요)

- [ ] REVIEW1111: AirPods 정지·일시정지·재개가 메인 스레드에서 `AVAudioSession`을 기다리고, 메인 액터의 직접 읽기가 3곳 남음(§4A 위반). AIRQUEUE1109 뒤 재확인. `AirPodsTrackRecorder.swift`
- [ ] REVIEW1111: 3채널 입력에서 "AirPods 양쪽 채널" 변환이 동작하지 않고 앞 두 채널만 남김. `AudioChannelRemap.swift`
- [ ] REVIEW1111: 촬영 중 오디오 형식 변경(AirPods 연결·해제)이 writer를 실패시킴(가능). `HorizonLockRecorder.swift`
- [ ] REVIEW1111: 경로 변경 뒤 엔진 재시작이 한 번 실패하면 그 촬영의 AirPods 오디오가 끝까지 무음(가능). `AirPodsTrackRecorder.swift`
- [ ] REVIEW1111: `openTracks`를 잠금 없이 두 스레드에서 접근, `installTap` ObjC 예외 미처리(가능). `AirPodsTrackRecorder.swift`
- [ ] CODEREV1107 G8-4: AirPods 탭 콜백이 writeLock을 잡은 채 약 1초마다 저널 JSON 인코딩·원자 교체.
- [ ] CODEREV1107 G1-5: 일시정지 연타 시 AirPods 트랙의 두 번째 `pause()`가 `notRecording`을 던져 오류 배너.

### 3-3. 화질·색·LUT

- [ ] REVIEW1116 COLORREF1118: 입력 보정이 룩 기준이라 Multi Photo 초광각·망원에도 광각 매트릭스가 적용됨(메타데이터에는 이제 기준을 쓰지 않음). 렌즈별 보정은 미구현.
- [ ] REVIEW1116: 손상·누락된 기본 LUT 큐브는 건너뛰고 `lastSkippedCubes`에 남기지만 앱(`CameraLUTLibrary.swift`)에서 진단으로 알리지 않음.
- [ ] REVIEW1117: CameraLUTKit이 SDR P3 사진의 sRGB 밖 색을 보존하도록 바뀜(`72532cd`). SDR P3 스냅샷 기대값이 달라질 수 있음.
- [ ] REVIEW1111: Custom·가져온 LUT를 편집해도 뷰파인더가 이전 bake를 그림(저장본은 정상). 키에 레시피·보정 프로파일이 없음. 고치면 슬라이더 틱마다 재bake가 생기므로 iPhone 11 측정과 함께. `CameraLUTPreview.swift`
- [ ] REVIEW1111: 히스토그램·파형·벡터스코프가 10비트(HDR) 프레임을 8비트로 읽음. `CameraAnalysisPreview.swift`
- [ ] REVIEW1111: 세로로 든 Multi Photo 합성이 가로 캔버스에 만들어짐(기기 미확인). `RearUltraWideDetailFusion.swift`, `TelephotoPanoramaExpansion.swift`
- [ ] REVIEW1111: 재인코딩 경로가 Display P3를 sRGB로 자르고, Multi Photo 축소 저장이 HDR gain map·P3를 버림. `CinematicBackgroundLUTRenderer.swift`, `HorizonLeveling.swift`, `MultiPhotoCaptureService.swift`
- [ ] REVIEW1111: 배경 LUT 사진이 원본 EXIF를 잃음. `CinematicBackgroundLUTRenderer.swift`
- [ ] REVIEW1111: 발열·메모리 critical 때의 해상도 축소가 축소가 아니라 좌하단 1/4 자르기. `DualCaptureRecordingCoordinator.swift`
- [ ] REVIEW1111: 노이즈 제거 영상은 0초부터, 오디오는 원본 시각 그대로 넣어 어긋날 수 있음. `CameraDenoisedVideoProcessor.swift`
- [ ] PAIDQA1120 D4: Horizon 렌더 실패·동작 센서 공백 때 수평 보정 안 된 원본 크기 프레임이 보정본 크기로 맞춘 writer에 그대로 들어가, 테이크 중간에 기울고 비율이 다른 프레임이 섞임(알림 없음). 센서가 0.5초 넘게 끊기면 테이크를 알림과 함께 정지·저장하는 것은 확인됨(옛 "오류 없이 멈춤" 항목은 해결). `HorizonLockFrameProcessor.swift`, `CameraVideoDataMultiplexer.swift`
- [ ] REVIEW1111: 간격 촬영 풀 복사가 버퍼 attachment를 옮기지 않음(가능). `TimeLapseRecordingCoordinator.swift`
- [ ] REVIEW1111: `.cube` 가져오기가 크기 128 초과와 0…1 밖 DOMAIN을 받아들이지만 그리지 못함. 파서 변경은 BOKKI Filter에도 적용(ENGSHARE1102). `CameraLUTCore.swift`
- [ ] CODEREV1107 G2-23: Portrait 1:1·16:9에서 깊이·매트를 원본 4:3 기하로 늘려 붙여 배경 흐림 경계가 피사체와 어긋남.
- [ ] CODEREV1107 G5-5: 고정 조리개 포맷에서 이전 custom 노출이 auto로 돌아가지 않음(iOS 27 가변 조리개 기기).
- [ ] CODEREV1107 G8-6: 사진 모드에서 LUT 없이 소프트웨어 조리개만 켜고 1:1·수평 보정이면 크롭·레벨링 전 원본으로 블러를 걸어 비율·수평이 빠진 사진이 저장됨.
- [ ] 실기기 LUT·색: 영상 프레임 색 측정 방법 정하기. Chart 도구는 사진 경로만 잽니다.
- [ ] 버그: 10비트 사후 처리 비트레이트가 원본의 71%(8.7→6.2 Mbps), 원인 미상 (temp.md:53)
- [ ] 버그: LUT가 저장본에서 센서 직후가 아님, 스코프 pre-LUT, HDR 값 클램프 (test.md:81-83)

### 3-4. 성능 (iPhone 11 측정과 함께. `HorizonLeveling` CIContext 공유는 APPOPT1116 측정에서 이득이 없어 뺐습니다)

- [ ] 11/2 리뷰: 레시피만 쓰는 LUT도 큐브를 파싱·해시하고 저널에 저장합니다. `Packages/CameraLUTKit/Sources/CameraLUTRender/CameraLUTRender.swift` `prepare`
- [ ] REVIEW1117: GPS HUD 텔레메트리(rideTelemetry·rideLocation·rideTrack)와 Multi Photo 썸네일·포커스 데이터가 `GuideEditorView+Surface.swift` 전체를 다시 그림. RecordingDurationLabel처럼 분리 필요.
- [ ] REVIEW1117 성능 미조사(PERF1117): `DeviceCapabilityCatalog.bundled()` JSON 디코드, `ProductDiagnostics.start()` 비용, 선택한 큐브만 지연 로딩, 바이너리 크기. 상주 메모리 감소는 패스별 편차가 커서 미입증(Instruments 필요). xctrace는 iPhone 11 Pro에서 "Timed out waiting for device to boot"로 기록 불가. 연사 저장 직렬화 10.8 s.
- [ ] REVIEW1111: "HW only" Multi Camera 녹화가 모든 프레임을 평면 단위로 복사(4K30 양쪽 약 0.75 GB/s, 계산값). 4K60 불가의 후보 원인. `MultiCameraRecordingFrameQueue.swift`
- [ ] REVIEW1111: Core Image 경로가 프레임마다 `CIColorCubeWithColorSpace` 필터를 새로 만듦(Mac 65³ 0.85 ms). `CameraLUTRender.swift`, `CameraLUTRecipe.swift`
- [ ] REVIEW1111: LUT·강도 변경마다 쓰지 않는 CPU 테이블 bake가 전 코어에서 돎. `CameraLUTPreview.swift`
- [ ] REVIEW1111: Multi Camera 실시간 LUT가 첫 프레임에서 bake(단일 카메라는 시작 전에 함). `MultiCamCaptureService+Recording.swift`
- [ ] REVIEW1111·DEVCAL: 센서 상태 폴링(2 Hz)과 기기 렌즈 값 폴링(1초)이 LUT가 꺼져도, 화면이 비활성이어도 돎. 렌즈 저장값을 초점이 바뀔 때마다 다시 씀. DEVCAL: 초점이 움직일 때마다(0.2% 초과 변화) 다시 기록해 한 실행에 3번 씀: 기준 완화 필요.
- [ ] REVIEW1111: 뷰파인더 grader 재생성 때 얼굴 보정이 잠깐 빠지고 센서와 무관한 작업을 다시 함. `CameraLUTPreview.swift`
- [ ] REVIEW1111: HUD 지도 스냅샷에 시간 제한이 없어 통신이 약하면(비행기 모드 포함) 녹화 시작이 지연되거나 멈춤. `RideHUDMapSnapshotProvider.swift`, `RecordingCompositionSession.swift`
- [ ] REVIEW1111: 세그먼트 교체가 캡처 콜백을 최대 5초 막음(critical 때만, sample 경로에서 lock을 잡고 `finishWriting`을 기다림). `DualCaptureRecordingCoordinator.swift`
- [ ] REVIEW1111: 파노라마가 OpenCV 실패 때만 쓰는 프레임 사본을 한 벌 더 유지(약 100 MB, 계산값). `PanoramaCaptureEngine.swift`
- [ ] REVIEW1111: 고른 사진을 메인 스레드에서 원본 크기로 디코드(가능). `PhotoLibraryPickerSelection.swift`
- [ ] REVIEW1111: 프레임당 소액 할당(문자열 서명, attachment 사전)과 `CVMetalTextureCache` 미정리. `CameraPreview.swift`, `CameraGPUResources.swift`
- [ ] CODEREV1107 G2-32: 콜드 런치에 장치 목록이 비면 액터를 최대 1초 `Thread.sleep`.
- [ ] CODEREV1107 G3-14: `CameraDiagnostics.shared` 첫 접근에서 1 MB 동기 쓰기와 fsync.
- [ ] CODEREV1107 G8-15: Horizon 원본 포맷 풀 생성이 실패하면 매 프레임 재시도.
- [ ] UXOPT01 콜드 스타트: 프로세스 기동→프리뷰 레이어 1.58~2.01초(예산 1.2초, iPhone 11 5회), 병목은 첫 로그 이전 구간. APPOPT1116에서도 1.6~2.1초. 오버레이·가이드 저장소 로드를 첫 프레임 뒤로 옮기는 안(로드 실패 시 파일은 지우지 않음). [11]
- [ ] 계획: 모드 전환 목표(같은 그래프 ≤ 0.60s, 교차 ≤ 1.00s)에 닿으려면: `multiPhoto` 종료 경로(최악 `multiPhoto→creator` 1.961s), 시네마틱↔포토 세션 재사용(`creator→photo` 전이의 `startRunning()` 1.1~1.2초, PSTART1025V).

### 3-5. UI·접근성

- [ ] REVIEW1117: 렌즈 막대의 `.disabled`를 완전히 빼면 iPhone 11 Pro에서 `bottomControls`의 `View.opacity` EXC_BAD_ACCESS. 원인 미상, `.disabled(isRecording && 전 프리셋 잠김)`으로 우회. 크래시 리포트 `/Volumes/BOKKICamWork/logs/review1117-ui-keep/`. [11]
- [ ] REVIEW1117: 접근성 identifier 없음: Codec, Audio Files, Performance Policy, Encoding Quality, Encoder Topology 메뉴, Front Screen Light 토글(`CameraControlsView+TopBar.swift`), `customPreviewLayoutMenu` 버튼(`GuideEditorView+Previews.swift`).
- [ ] AUDIT1113 D3: LUT 선택 화면이 기종별 fps 제한을 보여 주지 않고 조용히 빠짐.
- [ ] AUDIT1113: 사진 타이머 카운트다운을 취소할 수 없음(카운트다운 중 셔터가 막힘).
- [ ] AUDIT1113: Pro 기종에서 일반 기종으로 복원하면 저장된 Multi Photo 모드가 "사용 불가"와 내부 토큰(`requested_roles_not_supported`)을 보임.
- [ ] AUDIT1113: 용어·철자가 섞여 있음("Multi Camera/MultiCam/Multi-camera", "Colour/Color"), VoiceOver가 내부 값을 읽음.
- [ ] AUDIT1113: Adjust 패널: 버튼을 누른 채 전화·제어 센터가 끼어들면 값이 한계까지 움직일 수 있고, 패널을 연 채 모드를 바꿨다 오면 패널과 "탭 초점 꺼짐"이 남음.
- [ ] AUDIT1113: 빈 실행 화면, 온보딩 없음. 줌 칩이 5배 기종에서 4와 5를 나란히 보임.
- [ ] AUDIT1113: 메모리 부족 알림이 녹화 중이 아닐 때도 뜸(SE 시뮬레이터에서 봄).
- [ ] CODEREV1107 G7-2: HUD 투명도 메뉴가 45%를 골라도 100%에 체크 표시(`CameraDualPreviewLayoutBar.swift`, 11/16에도 있음).
- [ ] CODEREV1107 G2-35: 지도 경로 마지막 구간이 1초 스로틀에 버려지고 GPS가 멈추면 다음 갱신 전까지 안 그려짐.
- [ ] CODEREV1107 G3-9: 접근성 readback Text가 런치 인자 없이 슬롯마다 생겨 VoiceOver가 의미 없는 항목 3개를 읽음.
- [ ] CODEREV1107 G4-10: 저장 가이드 로드의 `try?`가 손상 파일을 "No Saved Guides"로 숨김.
- [ ] CODEREV1107 G6-10: 처리 큐 위/아래 버튼 연타 시 두 번째 이동이 낡은 스냅샷 기준이라 첫 이동이 되돌아감.
- [ ] CODEREV1107 G1-13: iCloud 진행률 단조 증가 검사가 실행되지 않아 진행 막대가 뒤로 갈 수 있음.
- [ ] CODEREV1107 G4-14: 최근 사진 썸네일을 늦게 끝난 앞 요청이 덮음.
- [ ] CODEREV1107 G6-11: "Originals Awaiting Save" 수에 로컬 전용 항목이 들어가 줄지 않음.
- [ ] QAREL1114: 디자인 토큰 점검 실패(기준선 +68곳, 25개 파일): 출시 뒤 정리.
- [ ] 계획: 디자인 토큰 2·3단계 (docs/design-system.md:199-203)
- [ ] 계획 UX 미착수: UXOPT06 상단 크롬을 `BokkiColors`·`BokkiTextStyle`·`BokkiSpacing`으로(레이아웃 수치 유지, 전후 스크린샷), UXOPT07 프리뷰 위 텍스트는 스크림 위·최소 10pt, UXOPT10 2탭 넘는 설정 목록·중복 조작 감사(감사까지만). UXOPT05 남은 것: 모드 레일·줌 스트립에도 적용할지, 사유 문장 12개 문안 검수. UXOPT03: 표시값과 저장 길이를 같은 시점에 비교(정지 이벤트에 `recording_elapsed_seconds` 상시 기록).

### 3-6. 동시성·상태

- [ ] REVIEW1117 의심(미확인) UI·동시성: `recordingStartTask = nil`로 소유권이 무효화되면 `clearRecordingStartSnapshots`·`rideTelemetryReducer.cancelRecording`이 건너뛰어질 수 있음. `flipCamera`가 busy 중 조용히 무시됨. 일부 Task 핸들이 deinit·`stopCaptureSession`에서 취소 안 됨. BGProcessingTask 패스가 우선 복구 패스와 겹칠 수 있음.
- [ ] AUDIT1113: 바쁜 동안 바꾼 설정은 보류 칸이 하나라 두 번째 변경이 첫 번째를 덮음. Merge 메뉴 선택도 바쁠 때 조용히 무시됨(아래 "카메라 시작 중 변경 유실"과 같은 계열).
- [ ] 버그: 카메라 시작 중 변경 유실: EV (setMode는 이제 보류했다가 다시 적용됨, PAIDQA1120 확인). `flipCamera`는 바쁜 동안 조용히 무시됨.
- [ ] 버그: 녹화 중 보류된 프리뷰 바인딩이 재시도되지 않음 (test.md:635)
- [ ] AUDIT1113: 볼륨 버튼·카메라 컨트롤 셔터가 바쁜 동안 꺼짐. `MultiPhotoCaptureService` 일부 상태를 큐 밖에서 읽고 씀.

### 3-7. 안정성·예외

- [ ] CODEREV1107 G2-16: `configureSessionGraphPreservingRecording`: 주석은 프리뷰 브랜치를 빼고 1회 재시도를 약속하지만 본문은 단순 호출. 선택적 프리뷰 브랜치가 그래프 구성을 실패시키면 녹화 준비 전체가 throw(높음).
- [ ] AUDIT1113 D9: 패키지 안 `commitConfiguration()` 약 30곳에 ObjC 예외 방어가 없음(앱 타깃에만 있음). 보정 전용 `prepareCalibrationRAW`도 래퍼 없이 commit.
- [ ] AUDIT1113: 설정 파일이 알 수 없는 버전이면 영구히 읽기 전용이 되고 손상 사본이 쌓임.
- [ ] CODEREV1107 G2-27: Horizon 프로세서 재구성 실패를 `try?`로 삼켜 다음 녹화 실패의 원인이 안 남음.
- [ ] CODEREV1107 G4-5: LUT 미리보기 실패 래치가 그래프 준비 중 버려진 보고 뒤에도 남아 이후 실제 고장을 보고하지 않음.

### 3-8. Multi Camera·Dual Aspect

- [ ] REVIEW1116 #3: Multi Camera 세그먼트 교체가 finishWriting을 최대 5초 기다리는 동안 공용 오디오 콜백이 멈춤. 다음 writer를 먼저 띄우면 인코더 3개가 잠시 겹쳐 iPhone 11 Pro 확인이 필요해 보류. [11]
- [ ] REVIEW1116 #5: Multi Camera 세그먼트 병합이 `AVAssetExportPresetHighestQuality`로 재인코딩해 HEVC·비트레이트·HDR을 잃고, 세그먼트 사이 시간 공백을 없앰. 병합 메타데이터(크기·fps)도 빠짐.
- [ ] REVIEW1117: `selectMaximumCombinationFormat` 실패 경로가 LUT를 지움.
- [ ] AUDIT1113: 4 GB A14/A15 기종(12, 13, SE 3)에 Multi Camera 자동 해상도 제한이 없음. `MultiCameraAutomaticResolutionPolicy.swift`
- [ ] CODEREV1107 G4-2: MultiCam 미리보기 연결이 `graphNotReady`로 실패하면 세대만 갱신되어 같은 세대로 재연결하지 않고 진단도 없음.
- [ ] CODEREV1107 G5-2: MultiCam 자원 압박 복구 Task가 2초 안의 여러 알림에 중복 실행되고, await 뒤 `reset()`이 비운 상태를 다시 채움.
- [ ] 버그: `MultiCamCaptureService`가 `startRunning()`을 직접 호출, 메인 세션 읽기 잔존 (hist/2026-10-26-hang1026b-main-thread-session-lock.md:130-136)
- [ ] 버그: dualCapture 후면 앞 100 ms 검정 [11] (test.md:1179). 자동 판정 수단 없음: readback에 검은 프레임 필드가 없고 원본은 저장 뒤 삭제됨(BATCH1110B). 단서: 두 writer 시작 시각을 늦은 쪽 첫 프레임에 맞추고 시작 직후 `input_not_ready`로 버린 프레임이 트랙 앞 빈 구간이 됨(`DualCaptureRecordingCoordinator.swift`). 단일 카메라 쪽 같은 문제는 FIRSTFRAME1114로 고침. (처리안 결정은 4절)

### 3-9. Multi Photo·Merge

- [ ] AUDIT1113: 타이머 촬영 시 Merge 배율이 카운트다운 전에 고정되어 그 사이 초점이 바뀌면 최대 1.5% 어긋남.
- [ ] AUDIT1113: Merge 측정 배율이 `iPhone12,3`에만 묶여 있음(11 Pro Max는 화각 계산값. 기기가 값을 주면 그 값이 우선).

### 3-9A. PAIDQA1120 남은 발견 (11/20 정적 리뷰, 기기 미확인. 상세·근거 줄은 세션 노트 `paidqa1120-A~E-*.md`)

- [ ] A4: 시스템이 끝낸 테이크는 복사로 사진 앱에 넣는데, 용량이 거의 없으면 복사가 실패(로그만)하고 알림은 "saved to Photos"라고 함. 파일은 tmp에서 다음 실행을 기다림. `CameraPhotoLibraryImporter.swift`
- [ ] A5: Quick Take에서 저장 등록은 성공했는데 미리보기 복원 오류가 나면 "녹화 실패" 알림. `CameraCaptureController+RecordingSession.swift`
- [ ] A6: 사진 셔터에는 저장 공간 검사가 없음(녹화에는 있음). 가득 찬 폰에서 찍을 때마다 원시 쓰기 오류. `CameraPhotoLibraryImporter.swift`
- [ ] B2: 자동으로 끝난 Quick Take(중단·발열·용량·writer 실패) 뒤 Photo 화면 뒤에 1080p 영상 그래프가 남아 다음 사진이 셔터 시점에 세션을 다시 만듦.
- [ ] B3: 실행 중인 카메라가 중단(전화 등)돼도 화면에 표시가 없고 멈춘 미리보기 위에 셔터가 켜져 있음.
- [ ] B4·E7 인터벌 사진: 장수 표시가 성공이 아니라 시도 횟수, 계속 실패해도 반복이 끝나지 않음, 정지해도 카운트다운 중인 한 장은 찍힘, Photo 메뉴 문구가 "30 fps 클립이 된다"고 함(`SensorPreviewMenuView.swift`).
- [ ] C5: 응답 없는 사진 delegate가 Multi Photo를 모드 이탈 전까지 막음(15초 뒤 나머지 렌즈는 저장되지만 `activeDelegates`가 `stop()`에서만 비워져 이후 촬영이 7초 뒤 실패).
- [ ] C6: Multi Camera critical 압박의 "해상도 축소"는 8비트 BGRA 모서리 자르기이고 세그먼트 병합이 테이크 전체를 다시 인코딩(3-3·3-8 기존 항목과 같은 원인). critical이면 2초 안에 테이크를 끝내므로 세그먼트 교체를 끄는 것이 가장 단순.
- [ ] D5: Horizon·실시간 LUT 원본 포맷 풀 생성 실패를 매 프레임 재시도(G8-15 그대로).
- [ ] D 미확인: GPU `waitUntilCompleted`에 앱 상태 검사가 없음(백그라운드 진입 직후 프레임), "Processed only" 테이크의 정지 후 그레이딩이 계속 실패할 때 원본이 저장되는지.
- [ ] E8: `ProductDiagnostics.report`가 호출 스레드(영상 데이터 큐 포함)에서 가림 처리와 posthog-ios 파일 쓰기를 함(이벤트당 2초·20회 제한 안).
- [ ] E U1 [18]: Video + 인터벌 + ProRes가 `AVAssetWriterInput`에 비트레이트·재정렬 키를 `canApply` 없이 넘김(ObjC 예외 가능). iPhone 18 Pro Max에서 한 번 실행.
- [ ] PostHog 잡음: 백그라운드 진입마다 `capture_session_interrupted`(reason 1)·`multi_photo_service_capture_session_interrupted`가 warn으로 전송됨(11/19~20 로그의 대부분). reason 1은 보내지 않게 할지 검토.
- [ ] Portrait·Cinematic·Creator 고유 경로, 사진 LUT·Light 효과, 연사(버튼에서 닿는 경로 없음)는 이번 리뷰에서 깊이 보지 못함.

### 3-10. 진단·로그

- [ ] CODEREV1107 G5-12: 정렬 confidence·이동량으로 거부된 버스트도 `ghostingRejected=true`(진단만).
- [ ] CODEREV1107 G6-8·G8-14: Horizon 진단 회계: origin 대기 중 received만 늘어 received ≠ written + dropped(G6-8), 보정 프레임이 passthrough·rendered에 이중 집계(G8-14).
- [ ] CODEREV1107 G6-9: 롱런 검증이 검은 영상·사진도 `validation_passed=true`로 기록.
- [ ] CODEREV1107 G8-12: 메타데이터 삽입 실패를 기록 없이 원본으로 대체해 GPS·촬영 시각 누락 원인이 안 남음.
- [ ] EDGE1101: 렌즈·포맷이 없을 때 가장 가까운 fps·해상도로 바꾸고 진단 로그(`fallback_reason`)에만 남김: 선택값과 적용값이 다를 수 있음.
- [ ] 버그: 중단 사유가 숫자만 기록됨 (docs/review-2026-11-01/EDGE1101.md:15)
- [ ] 버그 REALTIME1116: Multi Camera fps 사유가 두 번씩 남음(`front_frame_rate_fallback` 중복, `negotiated.fallbackReasons`와 다시 추가하는 검사). 기능 영향 없음.

### 3-11. 테스트·도구

- [ ] QAREL1114 ONELENS1114(렌즈를 셋보다 적게 고른 Multi Photo는 합성을 요청하지 않음)는 자동 테스트 없음: iPhone 11·18 프로브로만 확인(11/15 둘 다 통과). 자동 테스트 추가.
- [ ] PAIDQA1120: `CameraFeatureModelsTests.testBUBROT2701BubbleAxesFollowPhysicalPhotoOrientation` 실패(11/20 iPhone 11 Pro, 0.2277 ≠ 0.3367). LEVELWIDE1120(`aba475c`)에서 버블 이동 범위가 바뀐 뒤 기대값을 안 고친 것으로 보임.
- [ ] PAIDQA1120: 영상 반복 프로브(`-ShotGuideUITestRecordingRepeat` 단독)에서 `-ShotGuideUITestRecordingLens ultraWide`가 적용되지 않음(11/20 iPhone 11 Pro, 화각 67°로 녹화). 0.5x 영상 검증에 필요.
- [ ] PAIDQA1120: `Scripts/testflight_release.sh`의 PostHog 토큰 점검(새 preflight 10번, 아카이브 뒤 Info.plist 확인)은 문법 검사만 함. 다음 TestFlight 빌드업의 `--check`에서 확인.
- [ ] 버그: 기존 실패 테스트 14건 원인 미조사 (ver/S2-HWPATH.md:90,101)
- [ ] 버그: LOG11O1005 호스트 크래시, PORMAT 경로 불일치, MP4 트랙 이름 손실 (test.md:161,173)
- [ ] DISTTABLE1112: 영상 프로브의 LUT 지정(`-ShotGuideUITestRecordingLook shotguide-porto`)이 11/13 밤 `Color-effect acceptance requires an installed 3D LUT`로 실패: LUT ID 변경 또는 라이브러리 로드 시점 문제, 미확인.
- [ ] IDZOOM1113: 기기 스크립트의 측정 배율(`BOKKI_TUNE_ZOOM`, 기본 2.0651)은 여전히 기종에 맞게 직접 줘야 한다(iPhone 11 Pro 1.93, iPhone 18 Pro Max 1.82).

### 3-12. 보안·개인정보

- [ ] REVIEW1111: 화면에 보인 보정 QR이 확인 없이 보정 실행을 시작하고, 상대 기기는 QR에 인쇄된 토큰만으로 신뢰. 패치 수 상한 없음. `CameraCalibrationLink.swift`
- [ ] REVIEW1111: TestFlight 빌드가 Swift 샌드박스를 끄고(`-disable-sandbox`) 만들어지고, `/Volumes/BOKKICamWork`가 없으면 `/private/tmp` 고정 경로로 떨어짐(`Scripts/testflight_release.sh` `DEFAULT_DERIVED`).
- [ ] REVIEW1111: `testflight_release.sh`·`asc.py`가 저장소 안 `./private_keys`를 키 후보로 봄(TFCFG1024A는 저장소 밖만 허용). `Scripts/testflight_release.sh:136`, `Scripts/testflight/asc.py`
- [ ] AUDIT1113: OpenCV를 제3자 재패키징 저장소에서 받음(내용·라이선스 미검증).

### 3-13. 정리(죽은 코드·내부 이름)

- [ ] CODEREV1107: 죽은 코드 정리: `retimedVideoResult`의 `1/15` 분기(G2-17), `cameraStatusView`의 `onOpenSettings` 분기(G3-8), `meetsMinimumVideoResolution`(G5-8, 11/16에도 있음), `CameraControlsView`의 미사용 `@State` 2개.
- [ ] AUDIT1113 D7: 남은 내부 이름: 개발용 오류 문장("The MultiCam graph must be stopped…"), 화면 문구 `Output Pending · Capture orientation readback`(`CameraViewSupportViews.swift`), `MultiPhotoPreview`·`GuideEditorView+Previews`의 개발용 문구. 사진 파일명 `ShotGuide-…`과 `ShotGuideLogs`는 유지 결정.
- [ ] AUDIT1113: 쓰지 않는 설정 정리: Watch 연결 활성화, 불필요한 권한 문구 키 둘.
- [ ] 버그: 스탬프 카메라 줄이 `IPHONE12,3`으로 찍힘 (ver/IP11NIGHT1101.md:46)
- [ ] PKGTEST1112에서 본 의심 항목(소스 미수정, 확인 필요): `PreviewNormalizedRect`가 디코딩 때 범위 제한을 안 함(CameraPreviewCore.swift:18-31, 앱은 자체 타입 사용), 줌 범위가 뒤집혀 들어오면 한 점으로 줄어듦(SensorEngine.swift:17-18, EV는 바꿔 줌), `ResourceFeatureGate`가 발열·저전력에서 고프레임·LUT를 빼는 규칙(RuntimeResourceSnapshot.swift:259-278)은 CRITFL1005와 어긋나지만 앱에서 읽는 곳이 없어 보임.

### 3-14. 구조 (LITE1103 W1–W4, 패키지, 엔진 공유)

목표 구조·통과 기준: `docs/camera-package-architecture.md` "LITE1103 목표 구조". W1 이후 착수 승인은 4절.
- [ ] LITE1103 W1 S1 필요할 때만 실행: 모션(33 Hz, 메인 스레드), 발열 타이머 2초, 오디오 미터를 쓰는 기능이 켜졌을 때만 돌리고, 프레임마다 도는 로그 문자열·잠금을 없앰. Release에서 켜진 로그 711곳(용량 44%가 항목 2개).
- [ ] LITE1103 W1 S2 시작: 큐브 텍스트 파싱은 PERF1117 `.cubebin`으로 없앰(Mac 라이브러리 로드 65.7 → 2.1 ms, iPhone 11 미측정). 남은 것: 선택한 LUT만 읽기, Metal 커널(첫 사용 때 소스 컴파일)·서비스 생성을 첫 프레임 뒤로. `CameraLUTPresets`는 공용 엔진이라 Filter 빌드도 확인(ENGSHARE1102).
- [ ] LITE1103 W1 S3 화면 분리: `GuideEditorView`가 컨트롤러 속성 약 230개를 읽어 4~10 Hz 값 때문에 통째로 다시 계산될 가능성(추정), `CameraControlsView` 입력 62개. 녹화 시간·파형·수평계만 다시 그리도록 작은 뷰로. 화면 모양은 그대로(UIMIN1017A).
- [ ] LITE1103 W1 S4 정리: `CaptureEngine`(V2)을 W3에서 쓸지 지울지 보고(shim 패키지·`CameraEngineStateMachine`은 지워짐).
- [ ] LITE1103 W2 S5 프레임 경로(위험 가장 큼): Video 소프트웨어 미리보기의 프레임마다 전체 해상도 복사(4032×3024 약 18 MB) 제거, 스코프가 약 1.2만 점을 읽으려고 프레임 전체를 복사하는 것 제거, 얼굴 마스크 축소·재사용(11/5 결정 A5, 인물 분할 요청을 매 프레임 새로 만듦), Horizon·실시간 LUT의 `waitUntilCompleted`를 완료 콜백으로(Horizon 콜백 p95 9.75 ms, 끄면 0.125 ms; PERF1117 측정: LUT 켠 `LiveLUTMetalGrader` 대기 p50 16.9 ms가 녹화 중 가장 큰 병목).
- [ ] LITE1103 W2 S6 GPU 자원: `CIContext`·커맨드 큐·픽셀 풀을 같은 설정끼리 합침(11/1 기준 `MTLCreateSystemDefaultDevice` 12곳, `CIContext(` 60곳). S5와 파일 담당을 먼저 정함.
- [ ] LITE1103 W3 세션 소유자 교체: Photo → Video → Dual Aspect → Multi Photo → Multi Camera → Creator 순으로 옮기고 옮긴 모드의 옛 코드를 지움. 엔진 V2의 P3 `RecordingPipeline`·P4 멀티캠·P5 기본값 전환·미적용 설정(안정화·코덱·줌·수동 노출, `engine_v2_unapplied_settings`)과 겹침. 단일/멀티캠 중복(야간 감시: 단일 카메라는 취소 때 노출 한도를 복원하지 않음, 녹화본 확인 함수 2벌, writer 구성)도 여기서 합침.
- [ ] LITE1103 W4 녹화기를 `MovieWriter` 하나로 합치고(11/1 기준 `AVAssetWriter` 12곳) 옛 경로 삭제, 전체 저장 매트릭스 재검증.
- [ ] 계획 Swift 6 준비(앱 타깃은 아직 `SWIFT_VERSION = 5.0`, 패키지는 Swift 6 모드): ① 앱에 `SWIFT_STRICT_CONCURRENCY = complete`만 켠 Debug 빌드로 파일별 경고 집계 ② transitive import·중복 모델 정리(아래) ③ Kit의 락 기반 클래스를 `Mutex`/actor로 ④ `CameraCaptureService`의 `nonisolated var session` 노출 제거(미리보기 접속을 actor API로) ⑤ `Task.detached` 정리 ⑥ 앱 `@unchecked Sendable` 줄이기 ⑦ 앱 6.0, 확장·테스트 타깃은 그 뒤.
- [ ] 계획 ARCH1101: 앱이 product로 선언하지 않은 모듈을 직접 import(`CameraMediaProcessing`·`CameraQualityCore`·`CameraQualityRender`·`CameraLUTRender`, products에 없는 `MultiCameraRecordingPolicy`): product로 노출해 명시하거나 파사드 하나로.
- [ ] 계획 RELPKG1005: 앱과 패키지에 같은 이름·역할 타입이 따로 있음(`CameraLens`, `CameraLensKind`, `CaptureCapability`, `CaptureResult`, `CinematicFocusCommand`, `CaptureMetadataSnapshot`, `CameraLUTRenderer`, `NormalizedRect`, `CompletionGate`). 필드 비교 후 통합.
- [ ] 계획: 앱에 남은 순수 정책을 패키지로: `VideoCombinationFormatPolicy`·`CameraCaptureColorSpacePolicy`, `CameraQualityPolicy`, `PiPRecordingPolicy`·`CameraFeaturePolicy`, `CameraFeatureModels.swift`의 값·로직. `CameraCore`(잡동사니 최하단: Horizon*, RideHUD*, PhotoLibrary*, Recording*Policy) 분할과 `sources:` 명시 목록 제거.
- [ ] 계획: C10 녹화 시작 commit 잔여, 리팩토링 잔여 3건, 경고 3건 (docs/review-2026-10-27/code-review-refactor-top5.md:159-161,215-217)
- [ ] GLOW1114·STAR1114 BOKKI Filter 미반영: 엔진(`Packages/CameraLUTKit`)에 공개 타입 `CameraLightStreak`·`CameraStarlight`가 생겼습니다. Filter는 아직 쓰지 않으며 빌드 확인도 하지 않았습니다. 설정·인코더(`CameraLightEffect*`)는 `CameraQualityKit`에 있어 Filter와 무관합니다.
- [ ] PAIDQA1120 리팩토링 후보(동작 변화 없음, 이번에는 하지 않음. 2,000줄 넘는 파일은 없음): ① "끝난 영상 파일을 지울지·복구로 넘길지·저장할지"가 네 곳에서 따로 결정됨 → `CameraCore`의 순수 정책 하나(A2가 여기서 나옴) ② `needsReconfiguration`·`modeFormatChanged`를 패키지의 순수 함수 + 표 테스트로(D1이 여기서 나옴) ③ `saveToPhotos`가 사진에서는 "사용자 설정", 녹화에서는 "서비스가 직접 저장"으로 뜻이 달라짐 → 별도 플래그(A1이 여기서 나옴) ④ `observeSessionNotifications`의 판정을 `CameraSessionRuntime` 정책으로 ⑤ `suspendForBackground`와 `stopCaptureSession`의 상태 초기화 약 25줄 중복 ⑥ 타이머 카운트다운 반복문 3벌(취소 가능하게 만들 자리) ⑦ 픽셀 버퍼 풀 생성 3벌(실패 기억 포함, D5) ⑧ 2,000줄에 가까운 파일: `CameraCaptureController+RecordingLifecycle.swift` 1,868(`stopRecordingStageDeferredSave` 약 390줄, Multi Camera 정지가 두 번 적힘), `CameraCaptureService+HorizonAndRecordingStart.swift` 1,834(사진 촬영이 들어 있음), `DualCaptureRecordingCoordinator.swift` 1,998(앞·뒤 writer 입력 구성이 두 번).

### 3-15. 미구현·계획

- [ ] LITE1103: Filter가 촬영 설정(LUT, PiP, HUD)을 읽는 기능. 지금은 저장본에 LUT와 HUD가 없고 `ride-hud.json`은 앱 안에만 있음.
- [ ] 계획 H9: Horizon on/off 전환(사진 모드 포함)이 세션 stop/start를 함: 출력 교체로 할 수 있는지 기기 A/B.
- [ ] 계획: Seoul 얼굴 뽀샤시를 Metal 실시간 경로에 넣기. VIDLIVE1112부터 Seoul은 영상에서 사용 불가입니다.
- [ ] 계획: 녹화 후 재인코딩 축소: LUT+HUD, DualAspect, 내보내기 진단 이벤트 (ver/S2-HWPATH.md:81-84)
- [ ] 계획: Release 문자열 게이트 2개 (ver/S3-STRUCT.md:29,43)
- [ ] 계획: 스탬프가 촬영을 막지 않게, 압축 저널 (ver/SAVEHW1101.md:101,109)
- [ ] 계획: 얼굴 보정 미연결 경로, Portrait·Cinematic finish 생략 (test.md:41,50)
- [ ] 계획: Multi Photo 일부 저장 이름, 수평 크롭 함수 통일 (test.md:422,468)
- [ ] 계획 ACTFMT1027 3번(보류): 초광각으로 찍고 잘라 쓰는 Action: 렌즈·포맷별 `isVideoStabilizationModeSupported` 표를 먼저 덤프하고, 2배 디지털 확대의 화질 손실 A/B와 "고른 렌즈 유지" 결정과의 충돌을 본 뒤 결정.
- [ ] 계획: 후면 깊이(듀얼 광각) (test.md:666), 촬영 후 오프라인 안정화 옵션(OpenCV videostab 계열, 발열·시간 비용 큼, 보류), 자이로 + 광학흐름 융합·롤링셔터 보정(장기 제안).
- [ ] 계획: 오디오 다음 후보: AUAudioMix(iOS 26, FOA 녹음과 공간 오디오 메타데이터가 필요하고 Video는 지금 스테레오), RNNoise(48 kHz 실시간·저전력, C 라이브러리 포함). DeepFilterNet은 라이선스 미확인.
- [ ] 계획: LUT 레시피 전체 도시로 확대, 조건부 적용(ISO, 색온도)
- [ ] CLOUDY1111 보정본에 있고 아직 없는 것: 하늘·바다 교체와 해 넣기(생성이라 필터 불가), 거친 그레인 로파이, HDR 팝(고사양 로컬 톤 + 채도). `test.md` CLOUDY1111.
- [ ] 계획 11/5 결정 새 기능(코드에 없음): Apple Log / Log 2, Center Stage, 전면 비율 전환, 렌즈 얼룩 알림, 시네마틱 조건 경고, 공간 촬영 경고, 카메라 컨트롤에 LUT·렌즈. 사진 RAW·잠금 화면에서 앱 열기는 일부 코드가 있어 범위 확인. 대상 API는 `docs/apple-camera-apis.md`.
- [ ] 계획 11/7 결정: iPhone 18 전용 16:9·손떨림 보정 즉시 전환(출력 2개로 촬영 중에도 바로 바뀜) 구현 여부 확인 [18].
- [ ] 계획: 그리드: 황금 나선 모양 개선(오목한 호가 뾰족하게 만남).
- [ ] 계획: 판화·스탬프 느낌 필터 검토: 색 제한 + 위치 기반 마감(잉크 질감, 거친 경계, 종이). 레시피만으로는 안 됩니다.

## 4. 결정 대기

정해진 결정은 `docs/shotguide-session-protocol.md`, 기종별 규칙은 `docs/device-feature-table.md`에 있습니다.

제품·기획
- [ ] BOKKI Filter(`~/Documents/BOKKI Filter`, 빈 앱 뼈대) 기획: 화면, D-Log, 내보내기, `BOKKI Editor` 연결. 가격 구조도 정합니다. 유료 다운로드는 프로모 코드가 버전·플랫폼당 100개, 인앱 결제는 오퍼 코드를 씁니다.
- [ ] LITE1103: 최적안 후보 구현 여부: `idea.md`. 1순위 Dual Aspect 실시간 LUT(원본 먼저 저장은 이미 동작), 2순위 Video+LUT 설정을 Filter로 넘기기.
- [ ] LITE1103: W1 이후는 W0 뒤 승인. 목표 구조·통과 기준: `docs/camera-package-architecture.md` "LITE1103 목표 구조". W0 결과로 3-14 순위를 다시 쓰고, 효과 없는 항목은 뺍니다.
- [ ] 번들 ID를 출시 뒤 다시 정하기(지금 `com.taption.shotguide`, 11/8 결정).

LUT 이름(LUTNOCN1031)
- [ ] LOOKMATCH1114: 이름 Otaru는 임시로 정한 것이라 확정 필요(`shotguide-otaru_snow`).
- [ ] CLOUDY1111: 이름 Nice는 사용자 확인 전.
- [ ] PRINT1111·NIGHT1111: 이름 Naples·Tromso는 사용자 확인 전.

촬영·화면 동작
- [ ] GRIDHIER1111: 맨 위 `Off`와 `Turn built-in grid off` 합치기는 제안만 했습니다.
- [ ] 호라이즌 비동기화 H5, 세그먼트 교체 H10 (ver/S2-HWPATH.md:16-17,70,78)
- [ ] dualCapture 선두 검정 처리안 (test.md:1179)
- [ ] 런타임 오류 복구가 Photo/후면 전환·Horizon 해제·멀티캠 미지원 폴백을 설정에 영구 저장함: 세션 한정으로 바꿀지. serious부터 안정화 단계를 낮추는 것이 CRITFL1005와 맞는지 (docs/review-2026-11-01/EDGE1101.md:92,234,236)
- [ ] limited UX, 마이크 거부 설정 이동, `.addOnly` (docs/review-2026-11-01/EDGE1101.md:26-27,239)
- [ ] 단일 카메라 readback 공백 1초 한도 (ver/S3-STRUCT.md:48)
- [ ] Release 빌드 설정 명시: `SWIFT_COMPILATION_MODE=wholemodule`(ver/S3-STRUCT.md:32), 최적화 수준, dSYM 형식, 동시성 검사.
- [ ] UXOPT04 사유 불일치: 모드 전환 때 편집 해제 사유가 iPhone 18은 `waveform_unsupported`, 11은 `waveform_disabled`. `supportsAudioWaveform`에 멀티캠 조건을 넣으면 맞지만 dualCapture에서 웨이브폼 UI가 사라짐(화면 변화라 승인 필요). UXOPT08 주 동작 하단·44pt·인접 8pt 배치 변경 승인.
- [ ] 포맷 메뉴 고정값 표시 (dv:2096)
- [ ] `timeLapse.interval` 복원 의도 (test.md:164)
- [ ] `audio_group_drag_ended` 유지 (test.md:100-101)
- [ ] 영상 Light를 켠 촬영에서 손떨림 보정을 고정할지(11/14 QA).
- [ ] Light 효과 정할 것(GLOW1114): ① 인물 사진은 효과 뒤에 배경 흐림이 돌아 배경 쪽 빛줄기도 흐려집니다(효과를 맨 끝에 두면 날짜 스탬프에도 빛줄기가 생김). ② Live Photo는 사진에만 들어가고 움직임(영상)에는 없습니다. ③ 녹화 중 사진(영상 모드)에는 넣지 않았습니다. ④ Multi Photo 패널은 참고 사진으로 보여 줍니다. ⑤ 대기열 화면에 Light 단계 표시가 없습니다.

## 5. 출시

- [ ] BOKKI Chart 심사 진행 여부 확인, BOKKI CAM 1.0.3 재제출 시점. 11/16에 1.0.3에 빌드 131(REVIEW1116 수정 포함)을 연결하고 심사 메모를 131로 바꾸며 음성 따라가기(5번)·131 수정(6번) 항목을 넣음(상태 PREPARE_FOR_SUBMISSION). 홈페이지 CAM 문구·개인정보처리방침은 사이트 `b2145db`로 미리보기 배포(preview.bokkiyaw.pages.dev), 실제 배포는 대표 승인 뒤. 승인되면 사이트 표기를 Available on the App Store와 링크로 바꾼다. 음성 따라가기는 iPhone 18 Pro Max에서 메인 스레드 수정(7646956) 뒤 실제 목소리로 다시 확인할 것. 새 빌드를 올리면 연결과 메모의 빌드 번호를 다시 바꾼다.
- [ ] SUBMIT1115: 가격은 11/16에 미국 $9.99로 변경(경쟁 앱 비교 후 결정, Kino·Moment II와 같은 가격대. 한국 17,000원, 일본 1,500엔, 영국 £9.99 자동 환산). 유료 앱 계약·세금·은행 정보 상태는 App Store Connect 웹에서 확인 [손].
- [ ] 사업자등록 [손]: 11/15 결정 — 유료 유지, 출시 전후(판매 시작 20일 안)에 대표님이 직접 등록. 업종·과세 유형(간이/일반)·영세율은 세무서·세무사 확인.
- [ ] EU 판매 [손]: 꺼진 27곳은 EU 27개국 전부(상태 `CANNOT_SELL`, DSA 거래자 신고 없음으로 추정). 사업자등록 뒤 거래자 신고 여부를 정한다. 신고하면 주소·전화·메일이 EU 스토어에 공개된다.
- [ ] 심사 메모는 로컬 네트워크 권한을 BOKKI Chart(미출시) 보정용으로 설명함. Chart가 심사 전에 공개되지 않으면 심사자가 확인할 수 없다.
- [ ] REVIEW1111: HUD 지도 타일 요청(타일 좌표·IP가 `tiles.openfreemap.org`로 감): App Store Connect 개인정보 답변 입력 [손]. 앱 안 선언은 LISTURL1116으로 정리됨.
- [ ] App Store Connect의 영어·한국어 스크린샷 순서와 문구, 8개 언어 설명 번역(원어민 검수 없음) [손].
- [ ] 방침에 AirPods WAV·화면 녹화 반영, 시행일 갱신 (docs/app-support-privacy.md:14)
- [ ] QAREL1114: 홈페이지(`bokkiyaw-site`, 별도 저장소): 지원·제품 페이지의 "Not yet on the App Store · In internal testing", 처리방침의 "not yet available"·가격 문구를 출시에 맞게. 처리방침에 AirPods 녹음·화면 녹화 설명 추가.
- [ ] WAV 보존 정책, LUT 가져오기 크기 상한 (deliverables/gstack/pre-launch-check-bokki-cam-2026-10-24.md:58-59)

## 6. 불확실(재현 먼저)

저장·녹화
- 불확실 PAIDQA1120 0.5x 보정 끔에서 "셔터가 안 눌림": iPhone 11 Pro Photo 0.5x·Multi Photo에서 재현 안 됨(옛 방식·새 방식 모두 3회 정상). 사용자도 어느 상황이었는지 기억하지 못함(11/20). 다시 보이면 About의 버전과 시각을 남길 것(0.5x 영상, 메뉴에서 끈 직후, Dual Aspect·Multi Camera 미확인). 독립 프로브(`DistortionVariantProbeSession`)의 "Cannot Record"는 그 프로브가 자기 세션을 돌리며 값을 바꾸는 방식이라 앱 촬영 경로와 다르고, 오류 코드를 버려 원인 구분이 안 됨.
- 불확실 REVIEW1111: Horizon·공유 writer 정지에서 파일을 닫은 뒤 throw하는 경로(저장 검증 실패, 인코더 대기 12프레임 초과)가 A2·A4 뒤에도 임시 폴더에 파일을 남기는지 재확인. `HorizonLockRecorder.swift`
- 불확실 CODEREV1107 G1-7·G1-8: 사진 PiP 화면 캡처의 idle/blank 프레임과 cadence 검사가 정적 장면 녹화를 실패시키는지(`screen_capture_invalid_frame`·`screen_capture_cadence_mismatch`) [18].
- 불확실 CODEREV1107 G2-24: 9:16 사진 크롭의 세로/가로 반전: 세로로 16:9·9:16을 찍어 픽셀 크기·EXIF 방향 비교.
- 불확실 CODEREV1107 G2-40: 멀티캠 화면 녹화 중 제어 센터로 시스템 녹화를 끊은 뒤 다음 시작이 "Another screen recording is in progress"로 막히는지.
- 불확실 CODEREV1107 G3-12: 성능 프로브를 2회 이상 돌려 반복마다 `processing_job_id`가 다른지.
- 불확실 CODEREV1107 G5-3: 멀티캠 렌즈 전환 반복 시 액터 안 `stopRunning`/`queue.sync` 지연(signpost).
- 불확실 CODEREV1107 G5-4: 공유 센서 경로가 출력 픽셀 포맷을 설정하지 않음: 독립 HDR → 공유 SDR 전환 뒤 `multicam_video_output_pixel_format`과 실제 버퍼 비교.
- 불확실 실기기 사진: GPS 반올림 수정 [18] (ver/SAVEHW1101.md:11)
- 불확실 실기기 사진: 24MP+LUT 경로 [18] (hist/2026-10-26-device-verify-107-iphone11pro.md:130)
- 불확실 실기기 영상·저장: Multi Camera HUD role 검사에서 프로브 정지 [11] (ver/IP11NIGHT1101.md:39)
- 불확실 실기기 영상·저장: 4K120 긴 테이크·발열 (dv:2087; test.md:3292-3293)
- 불확실 실기기 영상·저장: Creator 4K60 cadence (docs/review-2026-10-05/pending-validation.md:9)
- 불확실 실기기 영상·저장: 저장 계약: AVC 원본, DualAspect 606×1080, MultiPhoto 순차 (docs/review-2026-10-05/pending-validation.md:12)
- 불확실 실기기 영상·저장: [18] 밤샘 때 건너뛴 Speaker/Split·Portrait·MultiPhoto·Video 30회·조합 6개 (test.md:759,903)
- 불확실 실기기 영상·저장: [18] 스모크 녹화 단계 `CancellationError` (ver/S2-HWPATH.md:93)
- 불확실 실기기 수평·오디오: 손 회전 Auto/0°, 인물 실루엣, HUD/PIP 저장 배치 [손] (docs/review-2026-10-05/pending-validation.md:13)
- 불확실 실기기 수평·오디오: 무음 셔터 실제 청취, GPS 이동, continued task 만료·재개 (docs/review-2026-10-05/pending-validation.md:15-16)
- 불확실 실기기 UI: [18] 망원 4·8배, 인물 전면·2배 튕김, 시네마틱 전면 렌즈 (test.md:976,1013,1032,1085-1086)
- 불확실 실기기 UI: 포맷 메뉴 화면 확인 (dv:2040,2056,2069,2087)
- 불확실 실기기 UI: QR→브라우저, 조리개 간격, Cinematic 앨범 (docs/review-2026-10-05/pending-validation.md:8)
- 불확실 실기기 UI: 사진 화면비 UI 테스트 (hist/2026-10-26-device-verify-107-iphone11pro.md:117-123)
- 불확실 실기기 안정성: LAT6025 재측정, 60fps+Action (test.md:1164)

알려진 버그(재현 전)
- 불확실 버그: 액션 1920x1440에서 HEVC 없어 녹화 실패 (test.md:1100-1103)
- 불확실 버그: 멀티포토 해상도 선택 무시, 인물 회전 시 프리뷰 깨짐 (test.md:1058)
- 불확실 버그: 사진 연사 경로가 UI에서 안 닿음, 연사 지연 (test.md:548)
- 불확실 버그: 큐 대기 중 발열 해제 시 재개 없음, 사진 커밋 Task에 백그라운드 task 없음 (docs/review-2026-11-01/EDGE1101.md:30,33,35)
- 불확실 버그: PRVCRS1003 간헐 실패 (test.md:18)
- 불확실 버그: 프로브 `Missing or reused Photos assets`, 원본 role 검사 실패 (test.md:196; ver/S3-STRUCT.md:56)
- 불확실 버그: `audio 1 sample PTS` readback 실패 1회 (ver/S3-STRUCT.md:37,61)
- 불확실 버그: 디노이즈 사본 8비트 읽기, 비트레이트 키 없음 (ver/S2-HWPATH.md:85)
- 불확실 버그: 멀티캠 런타임 오류 -11800/-16401, 수정 경로 미실행 (docs/review-2026-10-16/overnight-summary.md:26)
- 불확실 버그: AirPods 위젯 "신호 대기" (test.md:822)
- 불확실 버그: 11 Pro 명시 4K+4K 4/10, 4K+FHD 17/20 (test.md:787-789)

계획·결정·출시
- 불확실 계획: 11/5 결정 저장·성능 항목 구현 여부 확인: 미리보기 표시 크기 상한(A10), 합성본만 저장(D9), 작은 창 카메라 낮은 해상도(D11, 사용자가 고를 때만), 얼굴 처리 마스크 작게(A5), ProRes 전용 저장소(E7). 화면 변경 없는 Apple 기능은 `apple-camera-apis.md` "UI 없이 적용할 만한 항목".
- 불확실 계획: LUT+스탬프 단일 렌더 (ver/SAVEHW1101.md:102)
- 불확실 결정: 라이트 모드 크롬 고정, 액센트 시안, 사이트 재생성 시점 (docs/product-plan-review-2026-10-24.md:78-80)
- 불확실 결정: 액션+1920x1440 처리 (test.md:1103)
- 불확실 결정: 연사: 제스처 연결, 전용 컨트롤, 제거 (hist/2026-10-26-device-verify-107-iphone11pro.md:95-97)
- 불확실 출시: 게시본에 옛 이름·심박수 문구 잔존 (docs/app-support-privacy.md:104)
- 불확실 출시: 블루투스 UID 평문 저장, 확장 타깃 개인정보 매니페스트 미감사 (docs/review-2026-10-19/release-readiness.md:15)

검토·점검하지 못한 범위
- 불확실 2026-09-29, 10-16 audit, 10-19 리뷰의 후보는 재검증하지 않았습니다. `git show 1903d9a:docs/review-2026-10-19/photo-deferred.md`처럼 봅니다.
- REVIEW1111 검토하지 못한 범위: `BackgroundCompositionCoordinator.swift`, `DeferredPhotoProcessing` 뒷부분, `CameraControlsView`·`OverlayGridEditorView`(패턴 검색만), `SensorEngine/`, `MultiPhotoModeKit/`, Multi Photo 미리보기 순환부, `PiPScreenCaptureFallback.swift`.
- 불확실 AUDIT1113 점검하지 못한 것: 작은 화면·글자 크기 확대, 4~6 GB 기종 메모리, 2.5·3·5배 망원 기종, iPad 호환 모드, 탭 초점 좌표 변환, 격자·수평계 회전, 모드 상태 전환과 해상도·fps·HDR·손떨림 조합, 발열·저전력 종료, Metal·Core Image 렌더러, `@unchecked Sendable` 약 40개.

## 7. PAIDQA1120 유료 판정표 (2026-11-20)

기준: "걸맞음" = 실패·중단·강제 종료에서도 결과물이 남고 사용자가 상태를 안다. "부족" = 동작하지만 알려진 빈틈이 있다. "미확보" = 코드나 기기에서 확인되지 않았거나 유실 경로가 있다. 근거는 11/20 정적 리뷰(영역 5개)와 위 1절의 실행 결과이며, 화질·사용감은 판정하지 않았습니다. "수정됨"은 코드와 단위 테스트까지이고 기기 확인은 2-1에 있습니다.

| 기능 | 판정 | 근거 |
|---|---|---|
| 사진(룩 없음) | 걸맞음 | 셔터가 풀리기 전에 디스크 기록·저널, 커밋 재시도, 다음 실행 복구 |
| 사진 + 룩·크롭·스탬프 | 부족 | 대기열에 들어간 뒤는 안전. 처리 중 앱 이탈·그래프 교체 시 룩 없이 저장되거나 끊김(A3) |
| 녹화 중 사진 | 부족(수정됨) | 기본 설정에서 저장이 안 되던 버그 수정(A1), 기기 확인 전 |
| 영상 녹화·정지·강제 종료 복구 | 걸맞음 | 마커 후 이동, tmp 입양, 정지 시간 초과·중단 경합 처리 |
| 영상이 AVFoundation 오류로 끝남 | 부족(수정됨) | 파일을 지우던 두 곳을 복구로 넘김(A2), 실제 오류로 확인 전 |
| 저장 공간 부족 | 녹화 걸맞음 · 사진 부족 | 녹화는 시작 거부·자동 정지. 사진은 검사 없음(A6), 시스템 종료 테이크 문구(A4) |
| 사진·마이크 권한 거부 | 걸맞음 | 버려지는 것 없음, 허용 뒤 재개 |
| 전화·Siri·백그라운드 중 녹화 | 걸맞음 | 마감·저장·백그라운드 작업 유지. 2렌즈 Dual Aspect는 수정됨(B1) |
| 중단 상태 표시 | 부족 | 화면에 표시 없음(B3) |
| 발열·메모리 critical | 걸맞음 | 모든 모드에 2초 감시, 파일 마감 뒤 정지 |
| 모드 전환 | 걸맞음 | 멈춘 상태 없음, 마지막 요청이 적용. 바쁜 동안 바꾼 설정은 한 칸만 보류 |
| 런타임 오류 복구 | 부족 | 복구는 되나 Photo/후면·Horizon 끔이 영구 저장 |
| Multi Camera "HW only" | 부족(수정됨) | 한쪽 실패·강제 종료·용량은 처리. 녹화기 미시작을 정지 때까지 모르던 것 수정(C1). critical 때 모서리 자르기 남음 |
| Multi Camera "SW + HW"·PiP | 걸맞음(저장) | 원본 먼저, 실패 합성은 2회 뒤 보류. 합성 화질은 미판정 |
| Dual Aspect | 미확보 | 2렌즈 정지 실패·내보내기 복구 경로 미추적, 같은 렌즈 두 칸의 검은 16:9 칸 |
| Multi Photo | 부족 | 부분 결과 저장·−11819 재시도 있음, 3렌즈 합성 요청은 끔(C4). 무응답 delegate가 모드를 막음(C5) |
| Horizon Lock 영상 | 걸맞음(빈틈 1) | 원본 보존·알림 후 정지. 보정 안 된 프레임 섞임(D4), 테이크 중 오디오 형식 변경 |
| Horizon Lock 사진 | 걸맞음 | 보정 실패해도 사진 저장 |
| 실시간 LUT 녹화 | 걸맞음 | 프레임별 Core Image 대체, 누락 집계·알림, 이중 그레이딩 없음 |
| 정지 후 LUT 그레이딩 | 부족 | "Processed only"에서 반복 실패 시 원본 저장 여부 미확인 |
| 0.5x 왜곡 보정 스위치 | 부족 | 재구성 경로로 변경, 두 기기 Photo·Multi Photo 확인. 보고된 셔터 증상은 재현 못 함, 영상·Multi Camera·Dual Aspect 미확인 |
| 인터벌 영상(타임랩스) | 부족(수정됨) | 간격 무시(E1)·중간 실패 미감지(E2)·자동 잠금 종료(E3) 수정, 기기 확인 전 |
| 인터벌 사진 | 부족 | 장별 저장은 안전. 장수 표시·반복 종료 조건(E7) |
| 사진 타이머 | 부족 | 카운트다운 취소 불가(기존 항목) |
| 연사 | 미확보 | 버튼에서 닿는 경로 없음 |
| Portrait·Cinematic·Creator | 미확보 | 이번 리뷰에서 표본만 확인 |
| 오류 보고(PostHog) | 걸맞음 | 두 기기 수신 확인, 누락 이벤트 추가, 오류 문장 차단(E5), 출시 스크립트가 토큰을 요구. Release 빌드 수신은 미확인 |
