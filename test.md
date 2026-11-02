# 테스트 현황

통과한 기록은 지웠습니다. 이력은 `git show 1903d9a:test.md`로 봅니다. 남은 검증은 [docs/backlog.md](docs/backlog.md)에 있습니다.

현재 실패하는 패키지 테스트는 없습니다. 명령은 [docs/development-validation.md](docs/development-validation.md)의 "패키지 테스트 전체"입니다.

`CameraEngineKit`, `CameraPreviewKit`은 테스트가 0건입니다. iOS 전용 `ShotGuideTests`와 UI 테스트는 돌리지 않았습니다.

## 2026-11-02 iPhone 18 Pro Max

결과: `build/validation/IP11NIGHT1101/p18*`, `build/validation/LUTRECIPE1102/ip18-*.json`. 저장 규칙과 레시피 4K30 실시간은 통과, 일반 영상 20초의 기기 검증 실패는 남았습니다(`docs/backlog.md`).
