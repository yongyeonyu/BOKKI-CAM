# CODERV2701 — ShotGuide 다방면 코드 리뷰

2026-09-27. main의 기존 미커밋 변경을 포함한 현재 워크트리를 검토했습니다. 네 Luna 에이전트가 독립 영역을 검토하고 주 에이전트가 근거·수정·재검증을 통합했습니다. 이 보고서는 모든 하드웨어 기능의 통과 선언이 아닙니다.

## 범위와 방식

- 촬영·동시성: CameraCaptureController/Service, Horizon 렌더·기록기·모션, Cinematic 원본/보정본, 프리뷰·방향 정책.
- 저장·복원: DeferredPhoto/DeferredCapture 큐, Photos 식별자·재시도·파일 수명, 모드 JSON, 잠금 화면 가져오기, 진단 로그.
- 멀티카메라·화면: MultiPhoto/MultiCamera/Dual Aspect 런타임, 센서 선택·초점·포맷·비용 폴백, 메뉴·배율·프리뷰 배치.
- 나머지 경계: Packages와 ShotGuideCameraKit, HUD/GPS/지도, LUT, Watch/Controls/Capture extension, 검증 스크립트.
- 소스 인벤토리: `build/validation/CODERV2701/source-inventory.txt`. 외부 바이너리 프레임워크와 생성물/캐시는 코드 리뷰 대상에서 제외했습니다. 정적 검토는 주요 실행·오류 경로를 중심으로 했으며 모든 줄이나 모든 상태 조합의 무결성을 보증하지 않습니다.

## 수정한 결함

| 항목 | 문제와 영향 | 수정·근거 |
| --- | --- | --- |
| 설정 복원 | 중첩 JSON 필드가 추가/누락되면 얕은 기본값 병합이 디코딩을 실패시켜 전체 프로필 복원을 중단 | 기본값 재귀 병합. 명시 null/배열/사용자 값 보존. 중첩 LUT·CGRect·설정 회귀 통과 |
| 사진 작업 호환성 | 미래 schema의 manifest를 구버전 워커가 처리·재기록하면 알 수 없는 필드를 잃음 | 지원 범위보다 높은 schema 거부. 원본 파일 보존, 재시도 불가 사유 표시. pending/list/retry 및 bytes 불변 회귀 통과 |
| Cinematic Horizon 지원 | 실제 렌더 경로는 켜졌으나 지원 검사는 Video만 처리해 Cinematic을 Off로 통과시킴 | Cinematic 전용 포맷·전용 FPS 범위·모션·HDR·코덱·처리 예산 검사. 일반 Video 포맷 선택으로 대체하지 않음 |
| Cinematic 실패 복구 | 서비스가 보낸 처리 실패를 컨트롤러가 무시하고, 복구 시 과거 Video 해상도/FPS가 Cinematic에 적용될 수 있음 | 수신·후속 복구에 Cinematic 포함. Video 전용 복원값은 Video에만 적용. 지원 검사 및 FPS 보존 회귀 통과 |
| Cinematic 직접 저장 | 컨트롤러 deferred 경로와 달리 서비스의 직접 Photos 저장은 paired 파일을 저장하지 않음 | 직접 호출도 원본과 보정본을 각각 저장하고 두 결과를 집계. 실제 두 Photos 자산 검증은 18 Pro Max 대기 |
| HDR 정책 중복 | Cinematic HDR 제한이 앱의 별도 분기에 있고 패키지 정책과 불일치 | 기존 VideoModes/HorizonLockHDRPolicy로 통합, 앱 중복 제거. Cinematic/Video/Photo 회귀 |
| GPS 공백 | 두 GPS 샘플 사이 간격이 길면 이전 위치가 10초 제한 없이 계속 반환됨 | 내부 공백도 마지막 샘플의 10초 유효기간 적용. 경계·공백·다음 샘플 도달 회귀 통과 |
| 성능 검증 | 측정 총량만 맞추면 반복 번호 중복 또는 일반/수평 프리뷰 누락을 정상 처리 | 반복 번호 누락/중복/범위·필수 식별자·두 프리뷰 조합 검사. 최소 반례와 Python 회귀 6건 |
| 패키지 감사 | 캐시 안의 Package.swift를 실제 패키지로 셀 수 있음 | .build/.git/build 탐색 제외. 실제 7 manifests, 순환 0, 경계 위반 0 |

기존 CameraCore의 수평 알고리즘과 VideoModes 정책 경계를 재사용했습니다. 추가 공개 API·백업 포맷·App Group 경로 변경이나 대규모 파일 이동은 하지 않았습니다.

## 검증

- ShotGuideCameraKit 호스트 테스트 406건 통과.
- 로컬 의존 패키지 6개 149건 통과: Contracts 32, Engine 20, LUT 13, Overlay 7, Preview 20, Quality 57. 합계 555건. macOS에서 조건부 제외되는 iOS 런타임 코드는 이 숫자에 포함되지 않습니다.
- 11 Pro (`00008030-001628201AD2802E`) 집중 테스트: 총 218건 중 217 통과, 1 skip, 실패 0. skip은 Simulator demo 전용 Photo LUT 취소 테스트입니다.
- 앱타깃 Debug 빌드 `BUILD SUCCEEDED`. `git diff --check` 통과.
- 첫 실행의 CameraModesKit 2건은 이전 Cinematic 미지원 기대값이어서 승인된 지원 정책으로 갱신했습니다.
- 첫 실기기 실행은 설정 테스트의 잘못된 CGRect JSON fixture와 이전 15° 전환 폭을 가정한 회전 테스트 때문에 실패했습니다. fixture는 JSONEncoder 표현으로 수정했습니다. 회전 알고리즘은 유지하고 `f=x*g(t)`, `|g|≤1`, `|g'|≤1.5`, fade 폭 7.5°로부터 `|f'|≤10`을 유도하여 전체 360° sweep과 경계 연속성 검사를 유지했습니다. 재실행 결과가 위 217 pass입니다.

## 실행 명령과 산출물

루트 디렉터리에서 실행했습니다. 모든 로그·xcresult는 `build/validation/CODERV2701/`에 있습니다.

```sh
swift test --package-path ShotGuideCameraKit --jobs 2
# Packages/CameraContracts, CameraEngineKit, CameraLUTKit,
# CameraOverlayKit, CameraPreviewKit, CameraQualityKit 각각 같은 swift test 실행
zsh Scripts/audit_camera_package_boundaries.sh
python3 -m unittest Scripts.tests.test_performance_comparison -v
xcodebuild test -project ShotGuide.xcodeproj -scheme ShotGuide \
  -destination 'platform=iOS,id=00008030-001628201AD2802E' \
  -derivedDataPath build/dd-device -skipPackagePluginValidation -skipMacroValidation \
  'OTHER_SWIFT_FLAGS=$(inherited) -Xfrontend -disable-sandbox' \
  -only-testing:ShotGuideTests/CameraFeatureModelsTests \
  -only-testing:ShotGuideTests/CameraModeSettingsStoreTests \
  -only-testing:ShotGuideTests/DeferredPhotoProcessingTests \
  -only-testing:ShotGuideTests/HorizonLockRecorderTests \
  -parallel-testing-enabled NO \
  -resultBundlePath build/validation/CODERV2701/focused-device-r2.xcresult
xcodebuild build -project ShotGuide.xcodeproj -scheme ShotGuide \
  -destination 'generic/platform=iOS' -derivedDataPath build/dd-device \
  -skipPackagePluginValidation -skipMacroValidation \
  'OTHER_SWIFT_FLAGS=$(inherited) -Xfrontend -disable-sandbox'
```

주요 근거: `package-tests-fixed.log`, `package-counts.json`, `dependency-test-results.json`, `package-audit.log`, `performance-comparison-tests.log`, `focused-device-r2.xcresult`, `focused-device-r2-summary.json`, `app-build.log`. 이전 실패 로그도 원인 추적용으로 보존했습니다.

## 남은 검증과 확정하지 않은 위험

- 사용자가 18 Pro Max를 외출 중 소지하고 있어 실기기 연결 대기. 11 Pro는 native Cinematic 미지원입니다. Cinematic 원본의 초점·심도 편집 정보, 별도 보정본의 오디오·방향·검은 프레임·Photos 두 자산은 아직 통과 처리하지 않았습니다.
- Cinematic preview의 자동 오디오 세션이 녹화 전 `.videoRecording`을 보장하는지 확인해야 합니다. 실제 실패 근거 없이 세션 소유권을 바꾸지 않았고, 실패 로그에 모드/오디오 필요 여부/소유 상태를 추가했습니다.
- Stop과 실행 중인 Horizon callback의 경합으로 마지막 프레임 append가 finish 이후 도착할 가능성은 정적 후보입니다. 실제 누락량·종료 시각 일치가 미검증이므로 확정 장애나 수정 완료로 표기하지 않습니다.
- 성능 결과에는 기기의 전체 지원 mode/lens 실행 계획이 없으므로, 양쪽 묶음에서 같은 모드를 누락한 경우를 완전히 입증·거부하지 못합니다. 임의의 최소 모드 수를 요구하지 않았습니다. IP11OPT001의 전체 성능 완료 게이트는 계속 유효합니다.
- 멀티카메라·잠금 화면 extension에 관한 확정 P1/P2를 이번 정적 검토에서 찾지 못했다는 것은 실기기 기능 통과를 뜻하지 않습니다. 기존 temp.md의 실기기 미완료 항목은 유지합니다.
