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

## 2026-11-05~06 iPhone 18 Pro Max

색 비교 860건(HLG 평균 ΔE 최대 0.55), 실제 4K60 촬영 8개 LUT 저장, Horizon·Multi Camera 회귀 통과. Dual Aspect + Berlin 저장 56.6초 원인 미확인. 빌드 122: VALID, BOKKI CAM Internal 그룹 확인(테스터 화면 미확인), `build/validation/HOTFIX122/`.

## 2026-11-03 iPhone 18 Pro Max, 멀티카메라 LUT+HUD

결과: `build/validation/MULTILUT1103/HANDOVER.md`, `build/validation/IP11NIGHT1101/m18*`. 10분 4K30 실시간 합성 유지, 정지→저장 10.7초, 저장본 3개 3840×2160 HEVC 약 27.4 Mbps, 약 18,000프레임. Release 빌드와 직접 조작은 미확인. 실행한 테스트: CameraCore, `RealtimeVideoPairingPolicyTests`, ClearScene, CameraLUTKit 레시피·스타일. 전체 패키지 테스트와 `ShotGuideTests`는 이 변경에 돌리지 않았습니다.

## 2026-11-02 iPhone 18 Pro Max

결과: `build/validation/IP11NIGHT1101/p18*`, `build/validation/LUTRECIPE1102/ip18-*.json`. 저장 규칙과 레시피 4K30 실시간은 통과, 일반 영상 20초의 기기 검증 실패는 남았습니다(`docs/backlog.md`).
