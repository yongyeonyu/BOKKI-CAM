# 테스트 현황

통과한 기록과 완료된 작업 기록은 지웠습니다. 남은 검증은 [docs/backlog.md](docs/backlog.md) 한 곳에 있습니다.

지운 이력 보기:

```bash
git show 5a5ab11:test.md
git show 1903d9a:test.md
```

- `5a5ab11`: 2026-11-02~11-12 기록(TestFlight 123~126, IP18NIGHT1111, BATCH1110, REVIEW1111, 그리드·LUT 작업 등)
- `1903d9a`: 그 이전 기록

## 현재 상태 (2026-11-12)

- 최신 TestFlight: 1.0.3(126), `processingState=VALID`, BOKKI CAM Internal 목록에 있음. 커밋 `9be382d`. 영수증 `build/testflight/20261111T160147Z/verification.json`.
- 패키지 테스트: 2026-11-12 병합 뒤 CameraLUTKit 전체, CameraQualityKit 보정 테스트(21개, 건너뜀 1) 통과. 실패하는 패키지 테스트는 없습니다. 전체 명령은 [docs/development-validation.md](docs/development-validation.md)의 "패키지 테스트 전체"입니다.
- iOS 단위 테스트(`ShotGuideTests`): iPhone 11에서 2건이 `c00087c` 이전부터 실패합니다(backlog 4절). look 목록 테스트(47개로 수정)는 아직 돌리지 않았습니다.
- `CameraEngineKit`, `CameraPreviewKit`은 테스트가 0건입니다. UI 테스트는 돌리지 않았습니다.
