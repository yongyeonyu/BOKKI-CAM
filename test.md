# 테스트 현황

통과한 기록은 지웠습니다. 이력은 `git show 1903d9a:test.md`로 봅니다. 남은 검증은 [docs/backlog.md](docs/backlog.md)에 있습니다.

현재 실패하는 패키지 테스트는 없습니다. 명령은 [docs/development-validation.md](docs/development-validation.md)의 "패키지 테스트 전체"입니다.

`CameraEngineKit`, `CameraPreviewKit`은 테스트가 0건입니다. iOS 전용 `ShotGuideTests`와 UI 테스트는 돌리지 않았습니다.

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

## 2026-11-05~06 iPhone 18 Pro Max

색 비교 860건(HLG 평균 ΔE 최대 0.55), 실제 4K60 촬영 8개 LUT 저장, Horizon·Multi Camera 회귀 통과. Dual Aspect + Berlin 저장 56.6초 원인 미확인. 빌드 122: VALID, BOKKI CAM Internal 그룹 확인(테스터 화면 미확인), `build/validation/HOTFIX122/`.

## 2026-11-03 iPhone 18 Pro Max, 멀티카메라 LUT+HUD

결과: `build/validation/MULTILUT1103/HANDOVER.md`, `build/validation/IP11NIGHT1101/m18*`. 10분 4K30 실시간 합성 유지, 정지→저장 10.7초, 저장본 3개 3840×2160 HEVC 약 27.4 Mbps, 약 18,000프레임. Release 빌드와 직접 조작은 미확인. 실행한 테스트: CameraCore, `RealtimeVideoPairingPolicyTests`, ClearScene, CameraLUTKit 레시피·스타일. 전체 패키지 테스트와 `ShotGuideTests`는 이 변경에 돌리지 않았습니다.

## 2026-11-02 iPhone 18 Pro Max

결과: `build/validation/IP11NIGHT1101/p18*`, `build/validation/LUTRECIPE1102/ip18-*.json`. 저장 규칙과 레시피 4K30 실시간은 통과, 일반 영상 20초의 기기 검증 실패는 남았습니다(`docs/backlog.md`).
