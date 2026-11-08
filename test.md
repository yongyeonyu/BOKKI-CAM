# 테스트 현황

통과한 기록은 지웠습니다. 이력은 `git show 1903d9a:test.md`로 봅니다. 남은 검증은 [docs/backlog.md](docs/backlog.md)에 있습니다.

현재 실패하는 패키지 테스트는 없습니다. 명령은 [docs/development-validation.md](docs/development-validation.md)의 "패키지 테스트 전체"입니다.

`CameraEngineKit`, `CameraPreviewKit`은 테스트가 0건입니다. iOS 전용 `ShotGuideTests`와 UI 테스트는 돌리지 않았습니다.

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
- 미확인: iPhone 11 가로 촬영 파일과 최종 빌드 세로 촬영 파일, 전면 미러 저장본 육안(iPhone 18은 사용자 확인), 칸 탭 초점 위치, Horizon 켠 Dual Aspect.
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
