# IP11OPT001: iPhone 실기기 성능 검증

ShotGuide 전용이다. UI 테스트는 실제 카메라·마이크와 사진 보관함을 사용한다. 테스트 촬영물은 사진 보관함에 남기며 사용자 자료를 삭제하지 않는다. `-ShotGuideUITestNoPreferencePersistence`로 촬영 설정 변경은 저장하지 않는다.

## 실행

11 Pro는 `00008030-001628201AD2802E`, 18 Pro Max는 연결 상태 확인 후 해당 UDID를 지정한다. 잠금 해제·개발자 모드·카메라/마이크/사진 권한이 필요하다. 이전 ShotGuide 디버거가 앱 실행을 잡고 있으면 해당 디버그 세션만 종료한다. 다른 프로젝트의 Xcode 세션은 건드리지 않는다.

```sh
DESTINATION='platform=iOS,id=00008030-001628201AD2802E' \
SHOTGUIDE_RUN_PERFORMANCE=1 \
SHOTGUIDE_PERFORMANCE_RESULT_BUNDLE="$PWD/build/validation/IP11OPT001/baseline-a.xcresult" \
Scripts/run_shotguide_ui_reliability.sh
```

고정 `build/dd-device`를 재사용한다. 결과 경로는 매번 새 이름으로 지정하며 기존 `.xcresult`를 덮어쓰지 않는다. 스크립트는 빌드·기기 테스트를 직렬 실행하고 summary, attachments, 해당 실행의 기기 보고서/사진 보관함 원본 사본을 수집한다. 테스트 실패·skip·보고서 누락은 성공이 아니다.

## 해석

- 시작 테스트: 프로세스 재실행 10회. 앱 초기화부터 native preview layer의 실제 previewing까지, 내장 LUT 사용 가능까지를 앱의 단조 시각으로 측정한다. 프로세스 생성 이전 로더 시간은 제외된다. XCUITest의 host 시간은 실행/권한 처리까지 포함하므로 별도 값이다.
- 전체 테스트: 시작 1회, 지원 모드 전환 20회, 물리 렌즈 전환 20회, 일반/수평고정 프리뷰 각 60초, 사진 10회, 10초 동영상 5회(일반/수평고정 교대). 파노라마는 물리 이동이 필요한 별도 검증으로 남기며 자동 반복에서 제외한다.
- 전환 시간은 카메라 ready 판정까지다. 실제 물리 회전과 눈으로 보는 수평 반응은 추가 확인이 필요하다.
- 프레임 간격은 기존 video data output이 실제 전달한 버퍼의 PTS에서 측정한다. native preview가 data output을 쓰지 않아 0이면 `unavailable`이며 native 표시 FPS로 간주하지 않는다. 측정 때문에 새 data output을 강제로 켜거나 촬영 설정을 낮추지 않는다.
- 프레임 누락은 실제 전달 PTS 간격과 적용 FPS에서 추정하며 `estimated_missing_frames_from_pts`로 구분한다. 표시 레이어의 확정 누락 수는 아니다.
- CPU는 프로세스 CPU 시간, 메모리는 peak RSS 바이트다. 실시간 footprint나 GPU 시간을 대체하지 않는다. 열 상태·실제 포맷·기종·OS·빌드 구성·전원 상태가 다른 전후 실행은 합치지 않는다. 테스트 옵션이 켜진 동안만 배터리 상태를 읽고 종료 시 모니터링 설정을 복원한다.
- 저장 검증은 이 실행 이후 촬영된 자산 중 저장 transaction이 확인된 ID만 읽는다. PhotoKit 원본 resource를 그대로 복사하며, 동영상 전체 프레임 디코드·격자 luma·오디오 sample·크기/FPS/길이/transform을 기록한다. 어두운 장면 자체와 렌더 실패를 혼동하지 않도록 같은 밝은 장면을 사용한다.
- A13 passthrough의 원본 전달 수와 렌더 수는 분리한다. native 전달 성공은 수평 보정 적용 성공을 의미하지 않는다.

완전한 전후 묶음은 `Scripts/compare_shotguide_performance.py BEFORE_REPORTS AFTER_REPORTS --target METRIC`으로 비교한다. 20% 개선 목표와 10% 악화 게이트는 동일 조건의 두 묶음에서 재현해야 한다. 부족한 측정은 미검증으로 남긴다.

## 현재 발견과 근거

- 최초 자동 실행 지연: 이전 ShotGuide `lldb-rpc-server` 연결을 해제한 뒤 실행 정상화. 앱 성능 개선과 구분한다.
- `baseline-r2.xcresult`: iOS 26.7 모드 반복 중 캡처 세션 해제 SIGABRT. `ShotGuide-201318.ips`의 AVFoundation detach/dealloc 스택. 기존 iOS 27 세션 격리를 재현된 26.7까지 확장했다. 격리 세션의 수명은 프로세스 단위이며 메모리 관찰이 필요하다.
- `guarded-camera-r1.xcresult`: 모드/렌즈 각 20회는 진행했지만 Horizon ready 시간 초과. 실제 원본 전달 중에도 rendered count만 확인해 실패하는 것을 로그로 확인했다. valid native passthrough count를 별도로 준비 판정에 반영한다.
- `horizon-readiness-tests-r3.xcresult`: 실제 11 Pro 집중 테스트 2/2 통과. 기존 단위 테스트의 빠진 닫는 괄호와 shared scheme의 누락된 unit-test target을 복구해야 실행 가능했다.
- `all-processes.trace` 및 `profile-summary.json`: 시작 구간 ShotGuide CPU sample 약 22%가 내장 cube LUT 파싱에 포함됐다. ASCII RGB 행 경로를 시험했으나 시작 시간 개선이 두 묶음에서 재현되지 않아 최종 코드에서는 제외했다. 후보 patch와 비교 결과는 검증 디렉터리에 보존했다.

모든 산출물은 `build/validation/IP11OPT001/`에 있다. 이 문서의 발견 기록만으로 전체 최적화·기종 호환성 완료를 선언하지 않는다.

## 시작 전후 비교 (후보 제외)

동일 Debug·iPhone12,3·iOS 26.7·nominal 열 상태·4032×3024@30, 각 10회다. 측정은 첫 native preview와 LUT 사용 가능 시점을 뜻하며 전체 프로세스 로딩 시간을 포함하지 않는다.

| 지표(중앙값 ms) | 기준 A → 후보 A | 기준 B → 후보 B |
| --- | --- | --- |
| 첫 native preview | 1565.3 → 1582.1 (+1.1%) | 1568.5 → 1614.1 (+2.9%) |
| LUT 사용 가능 | 1597.0 → 1591.5 (-0.3%) | 1599.0 → 1627.1 (+1.8%) |

`launch-comparison-a.json`, `launch-comparison-b.json`: 20% 개선 목표 미달, 측정된 시작 지표에서 10% 이상 악화 없음. `--launch-only` 비교는 전체 카메라 검증 통과를 의미하지 않는다. 후보 LUT 변경을 제외했으므로 이 수치를 최종 앱의 개선 수치로 사용하지 않는다.

## 영상 저장 중 메모리 부족 재현

`optimized-full-a.xcresult`는 실패다. 모드/렌즈 각 20회, 프리뷰 각 60초, 사진 10회 이후 첫 일반 영상의 노이즈 제거가 완료되지 않았으며 OS Jetsam으로 앱과 러너가 종료됐다. `jetsam-partial-report/measurements.json`, `after-jetsam-camera.jsonl`, `JetsamEvent-204440.ips`가 근거다. 렌더 루프의 프레임 임시 객체를 autoreleasepool로 해제하며 동일한 temporal filter와 인코딩 설정을 유지한다. 이 공통 경로는 18 Pro Max 회귀 대상이다. 세션 격리의 장기 메모리 영향도 별도 확인한다.

`final-full-a.xcresult`는 iOS 자동화 모드 초기화 시간 초과로 시나리오 시작 전 실패했다. 11 Pro 재시동·잠금 해제 후 전체 재실행이 필요하다. 원본 저장본 검증과 메모리 수정의 실기기 효과는 아직 완료되지 않았다. UI 테스트의 실행 성공도 native 표시 FPS 및 수동 회전 검증을 대체하지 않는다.

최종 앱 빌드는 `final-app-build.log`의 BUILD SUCCEEDED, 집중 실기기 테스트는 `final-focused-tests.xcresult` 2/2와 `session-retirement-host-tests.xcresult` 1/1이다. 당시에는 전체 실기기 재검증 대기로 커밋을 보류했다. 아래 재개 결과가 최신 상태다.

## 재개 진단

UI 자동화 모드 실패(`final-full-b.xcresult`)는 기기 연결·잠금 해제만으로 복구되지 않았다. 직접 앱 실행은 동일 opt-in 내부 시나리오의 진단 자료이며 XCUITest PASS를 대신하지 않는다. `-ShotGuideUITestPerformanceVideoOnly`는 영상 한 건만 재현하는 진단 옵션이다. 전체 비교 도구는 부족한 측정 수를 거절한다.

영상은 DeferredCaptureProcessing의 작업 ID와 PhotoKit 최종 자산 확인으로 완료를 판정한다. 초기 촬영 응답은 처리 중 savedToPhotos=false일 수 있으며 원본 선저장만으로 최종 처리 완료를 판정하지 않는다.

`video-linked-assets/measurements.json`: 4032×3024/30.0145fps/10.3283초, 310개 전체 프레임 정상 디코드·모두 nonblack, 오디오 495680 samples. 직접 녹화 진단 한 건 성공이며 전체 기종·성능 목표 통과가 아니다.

이전 신규 계측의 #if DEBUG 표기는 이 프로젝트에 DEBUG 조건이 없어 부정확했다. 현재는 번들 CONFIGURATION 치환값을 사용한다. 빌드·전원 정보가 없거나 서로 다른 묶음은 비교 도구에서 거절한다.

## 현재 전체 실행의 한계

`direct-verified-full-reports/A951F791-7E72-4903-807E-10015792F937/measurements.json`은 실패다. 모드20·렌즈20·프리뷰2·사진10과 영상2 저장까지 진행했고, 3번째 영상은 serious 열 상태의 `waiting_for_resources`로 180초 시간 초과됐다. 최고 RSS는 375,308,288B이며 해당 실행에서 Jetsam 종료는 관측되지 않았다. 열 관리 정책을 우회하거나 화질을 낮추지 않았다.

남은 게이트는 UI 러너 복구, 연속5영상 및 모든 카메라롤 저장본 판독, 같은 조건의 20% 개선 재현 2회, 18 Pro Max 연결 후 회귀 및 수동 회전이다. 현재 기록으로 최적화 전체 완료를 선언하지 않는다.

최신 집중 실기기 회귀는 `retry-final-focused.xcresult` 3/3 PASS이며, 앱 빌드는 `deferred-probe-build.log`의 BUILD SUCCEEDED다. 검증된 코드와 계측은 커밋하되 전체 최적화 요청은 temp.md에서 열어 둔다. 이전 시작 비교 JSON은 당시 도구로 만든 기록이며, 현재 도구는 빌드·전원 메타데이터가 없는 이전 보고서를 거절한다.

직접 진단 재현 명령(앱 빌드·설치 후, XCUITest PASS 대체 아님):

```sh
xcrun devicectl device process launch --device 00008030-001628201AD2802E \
  --terminate-existing com.taption.shotguide -- -ShotGuideInitialMode photo \
  -ShotGuideUITestPerformance -ShotGuideUITestPerformanceVideoOnly \
  -ShotGuideUITestNoPreferencePersistence -ShotGuideUITestCaptureReliability
```

전체 내부 시나리오는 VideoOnly 옵션을 뺀다. 결과는 앱 컨테이너 Documents/IP11OPT001/<run-id>에 기록되며 `devicectl device copy from`으로 읽는다.
