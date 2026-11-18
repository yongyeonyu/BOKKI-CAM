# 테스트 현황

이 파일에는 지금 상태만 둡니다. 남은 검증은 [docs/backlog.md](docs/backlog.md) 한 곳에 있고, 지난 기록은 git에 있습니다.

```bash
git show 26a3176:test.md
git show 5a5ab11:test.md
git show 1903d9a:test.md
```

- `26a3176`: 11/12~11/17 기록(REVIEW1116 881/0, REALTIME1116 실측, VOICEFOLLOW1116 정렬기 벤치, GRIDNIGHT1112)
- `5a5ab11`: 11/2~11/12 기록(TestFlight 123~126, IP18NIGHT1111, BATCH1110, REVIEW1111, 그리드·LUT 작업 등)
- `1903d9a`: 그 이전 기록

## 현재 상태 (2026-11-18)

- 최신 TestFlight: 1.0.3(135), `processingState=VALID`, BOKKI CAM Internal, `internalBuildState=IN_BETA_TESTING`. 커밋 `7e479cf`. 1.0.3 심사에 연결된 빌드는 11/16 기록상 131.
- 최신 변경(HZSYNC1117 `540033f`, HZFULL1117 `42cf318`): ShotGuideCameraKit 187건 0 실패. iPhone 11 Pro `ShotGuideTests` Horizon 관련 클래스 103/0. 실기기 결과와 남은 확인은 backlog의 HZSYNC1117·HZFULL1117.
- REVIEW1118(11/18, 싱크 오프셋을 카메라별로 저장): iPhone 11 Pro `HorizonLockSyncMonitorTests`·`HorizonLockTests` 56/0(`build/validation/UNIT-20261118T194847/unit.log`). 패키지 코드는 바뀌지 않음.
- iOS 단위 테스트 전체(`ShotGuideTests`, `Scripts/run_device_unit_tests.sh <UDID>`):
  - iPhone 11 Pro: 11/16 881 통과·0 실패(REVIEW1116 병합 뒤). 그 뒤 변경(REVIEW1117·PERF1117·REFACTOR1117·HZSYNC1117·HZFULL1117·REVIEW1118)을 넣은 전체 실행 기록은 test.md에 없습니다.
  - iPhone 18 Pro Max: 11/14 18건 실패 → 재실행 통과(11/12는 842 통과·5 실패, 수정 뒤 개별 통과). 한 번에 전부 통과한 기록은 없습니다(backlog).
- 패키지 테스트: 11/16 CameraContracts 125, CameraEngineKit 43, CameraPreviewKit 29, CameraOverlayKit 19 + Swift Testing, CameraLUTKit 103(건너뜀 7), CameraQualityKit 148(건너뜀 5) 모두 0 실패. 실패하는 패키지 테스트는 없습니다. 명령은 [docs/development-validation.md](docs/development-validation.md)의 "패키지 테스트 전체".
- UI 테스트(`ShotGuideUITests`)는 돌리지 않았습니다(DEVCTL1030).
