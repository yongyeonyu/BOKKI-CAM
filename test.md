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
- 2026-11-12(GRIDNIGHT1112, iPhone 18): 패키지 테스트 전체 통과(ShotGuideCameraKit 176, CameraContracts 29, CameraLUTKit 3, CameraOverlayKit 19, CameraQualityKit 124·건너뜀 5, 호스트 하네스 10). `ShotGuideTests` 전체를 카메라 제한 호스트로 실행(`Scripts/run_device_unit_tests.sh <UDID>`): 842건 통과·5건 실패·앱 종료 0회, 그 5건과 PRVCRS1003은 수정 뒤 개별 실행에서 통과. iPhone 11 Pro 전체 실행(커밋 320a775): 841건 통과·1건 실패(iPhone 18 기준으로 쓴 조건, 수정 뒤 통과)·앱 종료 0회. 처음 실패하던 22건의 원인: 호스트 앱이 카메라를 잡음, 테스트 세션을 "주인 없는 세션"으로 멈춤(수정), 4:3 Video 손떨림 리드백이 없는 출력을 읽음(수정), PiP 내보내기 색 태그 예외(WRITERCOLOR1112, 수정), 나머지는 제품이 바뀐 뒤 기준이 낡은 테스트(각 테스트 주석에 커밋 표기).
- 그리드 화면 매트릭스(GRIDNIGHT1112): 사진 19종×세로·가로 양쪽 57장, 다른 모드·멀티캠 5개 레이아웃 189장. `-ShotGuideUITestMultiCameraLayout` 인자로 레이아웃을 바꿈([development-validation.md](docs/development-validation.md)).
- `CameraEngineKit`(62건), `CameraPreviewKit`(55건)은 자체 패키지로 테스트가 있고 11/12에 정책 테스트 72건을 더했습니다(PKGTEST1112). UI 테스트는 돌리지 않았습니다.
