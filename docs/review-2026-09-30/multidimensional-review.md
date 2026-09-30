# ShotGuide 다방면 코드 리뷰 — REVHK3001A

2026-09-30, 기준 커밋 `9fe8d84`. 결과: **P1 1건, P2 3건**. 제품 코드 수정·커밋·push·심사 변경은 수행하지 않았습니다.

범위는 HealthKit 활성화·고지 변경 `f675110..9fe8d84`와 그 실행 경로, 최근 성능/관찰 변경 `8b6bc1b`, Dual Aspect·파노라마 수정 `a936e80`의 관련 경로입니다. 저장소 전체를 전수 검증한 결과는 아닙니다. 활성화 전부터 존재하던 HealthKit 구현의 문제도 현재 Release에서 실행되므로 포함했습니다.

## 발견 사항

### F1 [P1] 건강 데이터가 들어간 처리 저널을 백업에서 제외해야 합니다

- 후속 ID: `HKBKP3001A`.
- 위치: `ShotGuide/DeferredCaptureProcessing.swift:2641`; 연결 경로 `CameraCaptureController.swift:8590`, `MultiCamCaptureService.swift:3652`, `CameraFeatureModels.swift:1502`.
- 조건: Dashboard에서 실제 Watch 심박수를 수신하고 ‘원본 2개 + HUD 영상’을 선택해 녹화한 뒤, 파생 영상 처리/저장이 대기 또는 실패 상태로 남습니다.
- `RideTelemetryState.heartRateBPM` → timeline → `DeferredCaptureHUD` → `DeferredCaptureJob.hud`가 `Library/Application Support/ShotGuide/DualCaptures/.../deferred-processing.json`에 직렬화됩니다. 디렉터리와 저널에는 파일 보호 설정만 있고 백업 제외 설정은 없습니다. 앱/패키지 소스 검색에서도 `isExcludedFromBackup`/`NSURLIsExcludedFromBackupKey` 설정을 찾지 못했습니다.
- Apple 문서상 Application Support는 기본 백업 대상입니다. 따라서 해당 건강 표본이 앱 iCloud 백업에 포함될 수 있는 경로가 열려 있습니다. 실제 사용자의 iCloud 백업·전송을 실행하거나 관찰한 것은 아닙니다. Apple의 개인 건강 정보 iCloud 저장 제한을 고려하면 심사 전 우선 해결할 위험입니다.
- 권고: 건강 데이터가 포함될 수 있는 저널/스테이징 디렉터리를 쓰기 전에 백업에서 제외하고 기존 대기분도 적용 여부를 확인합니다. 복구용 원본을 삭제하거나 재생성 가능한 Caches로 단순 이동하지 않습니다. HUD 영상의 Photos/iCloud Photos 보관 정책도 별도로 확인합니다.
- 검증: 현재 모델을 그대로 추출해 합성 BPM 140을 직렬화했고 `heartRateBPM` 필드가 JSON에 포함됨을 확인했습니다. 실제 iOS 파일의 백업 제외 속성 readback은 후속 검증 사항입니다.
- 근거: [Apple 파일 저장·백업 규칙](https://developer.apple.com/library/archive/documentation/FileManagement/Conceptual/FileSystemProgrammingGuide/FileSystemOverview/FileSystemOverview.html), [App Review 5.1.3](https://developer.apple.com/app-store/review/guidelines/#health-and-health-research).

### F2 [P2] 증분 갱신을 전체 표본처럼 처리하여 유효한 심박수가 사라지거나 과거 값으로 돌아갑니다

- 후속 ID: `HKDEL3001A`.
- 위치: `ShotGuide/RideHeartRateProvider.swift:117` (선택·덮어쓰기 `:103–126`).
- `HKAnchoredObjectQuery.updateHandler`는 추가/삭제된 객체의 증분을 전달합니다. 현재 구현은 이번 배치에서만 최신 Watch 표본을 고르고, 유효 표본이 없으면 기존 값을 즉시 nil로 지웁니다. 이전 `latestSampleDate`와 비교하지 않고 유효 표본을 덮어쓰기도 합니다.
- 재현 A: 1초 전 Watch 140 BPM을 받은 후, 다른 출처의 새 표본이 추가되면 10초 만료 전인데도 nil이 됩니다. 관련 없는 삭제/빈 배치에도 같은 문제가 있습니다.
- 재현 B: Watch 155 BPM(1초 전) 뒤 늦게 동기화된 100 BPM(5초 전)이 추가되면 과거 100으로 돌아갑니다.
- 권고: 현재 표본 UUID·시간·값을 유지하고 더 최신 표본만 채택합니다. 빈/비대상 증분은 현재 값을 유지하며 현재 표본 삭제와 실제 만료를 별도로 처리합니다.
- 검증: 원본 provider/policy 코드를 그대로 사용한 가짜 HealthKit 백엔드에서 A `nil`, B `100`을 재현했습니다. 실기기 HealthKit 동기화 재현은 하지 않았습니다.
- 근거: [Apple updateHandler 계약](https://developer.apple.com/documentation/healthkit/hkanchoredobjectquery/updatehandler).

### F3 [P2] 중지된 HealthKit 조회의 콜백이 다시 켠 HUD에 반영됩니다

- 후속 ID: `HKGEN3001A`.
- 위치: `ShotGuide/RideHeartRateProvider.swift:82` (두 콜백 `:82–90`, 상태 검사 `:97`).
- 콜백에서 query 식별자를 버리고 MainActor Task를 예약합니다. HUD Off → On 또는 모드/수명주기 왕복 후에는 `isActive`가 다시 true이므로, 이전 조회에서 이미 예약된 콜백도 현재 데이터로 받아들입니다. `store.stop`과 task 취소는 이미 별도로 예약된 소비 Task의 출처를 검증하지 않습니다.
- 재현: 새 조회에서 160 BPM을 받은 뒤 이전 조회의 지연 콜백 175 BPM을 전달하면 175로 바뀝니다. 이전 조회 오류 콜백도 새 값을 지울 수 있습니다.
- 권고: 활성화마다 세대 토큰을 증가시키고 권한 요청 후, 오류 처리, 조회 콜백, 만료 작업에서 동일 세대를 검증합니다. 현재 query identity도 확인합니다.
- 검증: 원본 provider에 중지된 조회의 지연 콜백을 주입해 잘못된 175 반영을 확인했습니다. 이는 콜백 순서에 대한 결정적 검증이며 OS의 실제 콜백 지연 빈도를 측정한 결과는 아닙니다.

### F4 [P2] 수평계의 느린 기울기를 화면에 알리지 않습니다

- 후속 ID: `LVNOT3001A`.
- 위치: `ShotGuide/CameraCaptureController.swift:13902`; 표시 소비자 `ShotGuideCameraView.swift:5292`.
- `visibleChange`는 직전 센서 값과 비교하지만 `angle`, `bubbleX`, `bubbleY`는 알림을 보내지 않은 프레임에서도 갱신합니다. 한 프레임 변화가 임계값보다 작은 느린 움직임은 누적 각도가 커져도 알림이 없습니다. alignment/centered가 그대로이고 다른 UI 갱신이 없다면 수평계 화면이 멈춰 보입니다.
- 재현: 프레임당 0.01°로 300개 표본(30Hz 기준 10초)을 넣어 5° → 8°로 기울였습니다. 내부 각도는 8°이지만 이후 `objectWillChange`는 **0회**였습니다. 동일 색상 구간에서 재현하여 alignment 변경의 별도 알림을 배제했습니다.
- 권고: 마지막으로 화면에 발행한 값과 비교하거나 시간 기준으로 주기를 제한하면서 최신 값을 발행합니다. 프레임 처리용 실제 값과 UI 발행 기준값을 분리합니다.
- 검증: 원본 `CameraLevelMonitor`를 그대로 추출하고 가짜 모션 입력/실제 Combine 구독으로 0회 알림을 확인했습니다. 실기기 화면의 정지 현상은 별도 확인해야 합니다.

## 나머지 검토 결과와 한계

| 관점 | 확인 결과 |
|---|---|
| 권한 | HealthKit 쓰기 요청은 `toShare: []`, 읽기는 heartRate만 요청합니다. 실제 권한 거절·철회·Apple Watch 동기화는 미검증입니다. |
| 저장 선택 | `.originalsOnly`에서 Deferred HUD는 nil입니다. F1은 HUD 파생 영상 저장을 선택한 경로입니다. |
| 고지·한국어 | 저장 안내의 삼항 `Text`가 String으로 해석될 가능성을 조사했으나 실제 컴파일 AST는 `LocalizedStringKey`를 선택했습니다. 해당 결함 가설은 제외했습니다. en/ko 키를 확인했습니다. |
| Dual Aspect | shared-lens single family를 인정하는 helper 외에도 plan 일치, mode, generation, readiness 검사가 유지됩니다. 두 렌즈 경로는 기존 dualAspect family를 사용합니다. 이번 정적 추적에서 새 오탐은 찾지 못했습니다. |
| 파노라마 | BGRA/8-bit NV12는 무변환이고 다른 포맷은 BGRA로 변환합니다. 변환 할당 실패는 기록 후 nil입니다. 기존 테스트는 프레임 수락을 확인하며 10-bit HDR 색감·실제 스티칭 결과·A13 비용까지 입증하지 않습니다. |
| 전환·구조 | 프리뷰 재연결 gate, 취소된 멀티캠 재시작 grace, 수평고정 준비 감시 취소/processor identity, Observation 저장·Watch 전달 경로를 검토했습니다. 추가 결함으로 확정한 사항은 없습니다. |
| 성능 | 기존 PERF2901A0 측정에서 같은 그래프 중앙값 479.5ms, 교차 713.7ms로 목표 350/600ms보다 큽니다. 전체 성능 테스트는 kill로 미완료였고 실행 시간 실험은 중앙값 개선 없이 되돌렸습니다. 이번 리뷰는 재벤치마킹이나 성능 개선 완료가 아닙니다. |
| 배포 | 기존 최종 IPA를 다시 읽어 1.0.1(4), iPhone family=[1], HealthKit entitlement=true, 두 Health usage 문구, Watch 디렉터리 없음 확인. 현재 심사 상태를 다시 조회하거나 제출을 변경하지 않았습니다. |
| 테스트 | 기존 고지 fixture 1/1 PASS 및 Release archive/export 성공 로그를 재사용했습니다. 고지 fixture는 실제 provider를 비활성화하므로 F1–F3의 통과 증거가 아닙니다. |

## 실행 증거

artifact 디렉터리: `/private/tmp/SG2801-devlogs/REVHK3001A/`.

원본 provider와 level monitor를 추출한 파일·SHA256을 보관했습니다. 원본 동작은 수정하지 않았으며 HealthKit/모션 백엔드만 테스트용으로 대체했습니다. 합성 데이터만 사용했고 건강 데이터의 외부 전송은 하지 않았습니다.

```sh
git diff f675110..9fe8d84 -- ShotGuide.xcodeproj/project.pbxproj ShotGuide/Info.plist ShotGuide/ShotGuide.entitlements ShotGuide/Localizable.xcstrings ShotGuide/ShotGuideCameraView.swift ShotGuideUITests/ShotGuideUITests.swift
git show 8b6bc1b -- ShotGuide/CameraCaptureService.swift ShotGuide/MultiCamCaptureService.swift ShotGuide/CameraPreview.swift ShotGuide/CameraDenoisedVideoProcessor.swift ShotGuide/CameraDiagnostics.swift
python3 /private/tmp/SG2801-devlogs/REVHK3001A/make_provider_harness.py
xcrun swiftc -parse-as-library -D SHOTGUIDE_HEALTHKIT /private/tmp/SG2801-devlogs/REVHK3001A/provider-harness.swift -o /private/tmp/SG2801-devlogs/REVHK3001A/provider-harness
/private/tmp/SG2801-devlogs/REVHK3001A/provider-harness
python3 /private/tmp/SG2801-devlogs/REVHK3001A/make_level_harness.py
xcrun swiftc -parse-as-library /private/tmp/SG2801-devlogs/REVHK3001A/level-harness.swift -o /private/tmp/SG2801-devlogs/REVHK3001A/level-harness
/private/tmp/SG2801-devlogs/REVHK3001A/level-harness
python3 /private/tmp/SG2801-devlogs/REVHK3001A/make_storage_harness.py
xcrun swiftc /private/tmp/SG2801-devlogs/REVHK3001A/storage-harness.swift -o /private/tmp/SG2801-devlogs/REVHK3001A/storage-harness
/private/tmp/SG2801-devlogs/REVHK3001A/storage-harness
xcrun swiftc -typecheck -dump-ast /private/tmp/SG2801-devlogs/REVHK3001A/localization-overload.swift
git diff --check
```

- `provider-harness.log`: A/B/C 재현 결과.
- `level-harness.log`: D 300표본·0회 알림.
- `storage-harness.log`, `encoded-timeline.json`: E 실제 Codable에 합성 심박수 포함.
- `localization-overload.ast`: 삼항 식과 Text 생성자가 LocalizedStringKey를 선택.
- `release-readback.json`: 기존 최종 IPA 재확인 결과.
- 재사용 로그: `/private/tmp/SG2801-devlogs/HKRETRY3001-ui-test-final.log`, `HKRETRY3001-archive-r2.log`, `HKRETRY3001-export-r2.log`.

우선순위는 F1의 건강 데이터 저장/백업 경로, F2·F3의 조회 상태 모델, F4의 UI 발행 기준 순입니다. 이후 실제 Watch·iPhone의 권한 허용/거절/철회, 빠른 Off/On, 느린 회전, 원본/HUD 저장 선택과 저장본을 검증해야 합니다.

## 후속 수정 — FIXRV3001A (2026-10-01)

대표님의 수정 요청으로 F1–F4를 구현했습니다. 위 발견 사항은 `9fe8d84` 시점의 리뷰 이력입니다.

- F1: 건강 표본이 포함된 HUD 작업 디렉터리를 저널 쓰기 전에 백업에서 제외하고, 원자적 파일 교체 뒤에도 저널의 제외 속성을 적용합니다. 이전 저널은 실제 현재 경로에서 로딩·시작 시 보호합니다. 원본은 보존합니다.
- F2: `CameraContracts.RideHeartRateSamples`에서 UUID별 최근 Watch 표본을 병합하고, 삭제·만료·시계 변경을 반영합니다. 관련 없는 증분은 기존 값을 유지하며 과거 표본은 최신 값을 덮어쓰지 않습니다.
- F3: 활성화 세대와 query identity를 확인합니다. 지연된 권한 오류·조회 값/오류·만료 작업이 새 세션을 변경하지 않습니다.
- F4: 마지막 UI 발행값과 비교하는 패키지 정책을 적용하고 일반 갱신을 최대 10Hz로 제한했습니다. 원본 모니터 합성 검증에서 느린 5→8° 회전의 알림은 0→77회로 개선됐습니다.

검증: 패키지 테스트 7/7, iOS 시뮬레이터 4/4, iPhone 11 Pro 4/4, 원본 provider 기반 합성 시나리오 6/6, 기기용 Debug 빌드 및 diff 검사 통과. 실제 iPhone 파일 속성·원본 바이트 보존을 확인했습니다. iPhone 11/18에 개발용 수정본 1.0.1(3)을 설치·실행했습니다. 실제 Watch 동기화/권한 왕복, 느린 회전 화면, 기존 사용자 대기분의 최종 저장은 별도 확인이 필요합니다. 새 TestFlight 업로드·App Review 변경·커밋·push는 하지 않았습니다.

실행 명령과 근거는 `test.md`의 FIXRV3001A, artifact는 `/private/tmp/SG2801-devlogs/FIXRV3001A/`에 있습니다.
