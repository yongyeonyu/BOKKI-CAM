# 테스트 현황

통과한 기록은 지웠습니다. 이력은 `git show 1903d9a:test.md`로 봅니다. 남은 검증은 [docs/backlog.md](docs/backlog.md)에 있습니다.

현재 실패하는 패키지 테스트는 없습니다. 명령은 [docs/development-validation.md](docs/development-validation.md)의 "패키지 테스트 전체"입니다.

`CameraEngineKit`, `CameraPreviewKit`은 테스트가 0건입니다. iOS 전용 `ShotGuideTests`와 UI 테스트는 돌리지 않았습니다.

## 2026-11-03 iPhone 18 Pro Max, 멀티카메라 LUT+HUD

결과: `build/validation/MULTILUT1103/HANDOVER.md`, `build/validation/IP11NIGHT1101/m18*`. 10분 4K30 실시간 합성 유지, 정지→저장 10.7초, 저장본 3개 3840×2160 HEVC 약 27.4 Mbps, 약 18,000프레임. Release 빌드와 직접 조작은 미확인. 실행한 테스트: CameraCore, `RealtimeVideoPairingPolicyTests`, ClearScene, CameraLUTKit 레시피·스타일. 전체 패키지 테스트와 `ShotGuideTests`는 이 변경에 돌리지 않았습니다.

## 2026-11-02 iPhone 18 Pro Max

결과: `build/validation/IP11NIGHT1101/p18*`, `build/validation/LUTRECIPE1102/ip18-*.json`. 저장 규칙과 레시피 4K30 실시간은 통과, 일반 영상 20초의 기기 검증 실패는 남았습니다(`docs/backlog.md`).
