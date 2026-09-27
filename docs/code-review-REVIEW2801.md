# REVIEW2801 — 촬영·저장·설정·크롭 표시 재리뷰

2026-09-28. ALLTMP0003 r31 인계 소스를 기준으로 현재 미커밋 변경과 인접 호출 경로를 검토했습니다. 독립 Luna 리뷰 3개(저장·복구, 촬영·동시성, 설정 복원)와 주 에이전트의 프리뷰·픽셀 기하 검토를 합쳤습니다. 기존 사용자 변경과 브랜딩은 보존했습니다.

## 확인하고 수정한 결함

### P1 — 보조 동기화 파일 실패가 완료된 촬영의 원본 전달을 중단

`DualAspectLensCaptureService.stopRecording(deferPostProcessing: true)`는 실제 writer 종료 후 `sync.json` 저장을 시도했습니다. 이 쓰기가 실패하면 원본 URL을 반환하지 못해 controller의 저장 큐 등록에 도달하지 않았고, controller는 아직 backend가 종료되지 않은 것으로 판단했습니다. 멀티카메라와 기존 Dual Aspect 경로에도 같은 보조파일 쓰기 의존성이 있었습니다.

`DualCaptureSyncManifest.writeSidecar(in:)`로 세 경로를 묶었습니다. 보조파일 인코딩·쓰기 실패는 진단으로 남기되 메모리의 manifest와 촬영 파일 URL을 반환해 원본 저장을 계속하도록 했습니다. 미디어 writer 종료 실패 및 명시적 미디어 readback 실패는 계속 오류로 처리합니다. 새 저장 포맷이나 경로 변경은 없습니다.

회귀 테스트는 실제 생성한 두 영상과 WAV에 대해 `sync.json`을 디렉터리로 막아 쓰기 오류를 발생시킵니다. 오류 반환 후 파일 바이트와 오디오·타이밍 정보를 보존하는지, 장애물을 제거한 뒤 저장된 JSON의 타이밍·프레임·오디오 정보를 읽고 경로가 기존 개인정보 정책대로 가려지는지 검사합니다. 이 테스트는 실제 카메라 촬영·Photos 큐 전체의 장애 주입 시험을 대체하지 않습니다.

### P2 — 사진 크롭 박스에 수평 보정 회전을 중복 적용

사진·멀티포토에서 크롭 박스가 영상과 같은 ZStack 안에 있어 `PhotoHorizonPreviewLevel`이 둘을 함께 회전했습니다. 저장은 이미지를 회전한 뒤 축에 정렬된 사각형으로 자르므로 기울어진 박스가 실제 저장 경계를 표시하지 못했습니다.

크롭 박스를 영상의 수평 보정 뒤에 그리도록 순서를 수정했습니다. 공통 `PhotoHorizonCropOverlay`를 사용하며 `CameraLevelMonitor`를 직접 관찰해 박스 갱신이 부모 화면의 우연한 재평가에 의존하지 않게 했습니다. 전체 화면을 센서 갱신마다 다시 구성하는 구독은 추가하지 않았습니다. 영상 자체의 회전, 원본 크기, 저장 크롭 계산 및 기기 방향에 따른 최종 회전 정책은 유지했습니다.

## 추가 검토 결과

- 멀티카메라 reset/stop 경합 후보: controller가 pendingRecordingFinalization을 기다리고 CaptureSessionCoordinator가 녹화 중 그래프 변형을 차단하므로 현재 호출 경로에서 재현되는 결함으로 확인하지 못했습니다. 변경하지 않았습니다.
- 공통 writer epoch와 Horizon 영상·오디오 PTS 정렬, 콜백 차단 후 큐 drain 순서에서 추가 확정 결함을 찾지 못했습니다.
- 모드 JSON은 원자적 파일 쓰기 후 메모리 갱신, 미래 스키마 보존, 손상 파일 백업, 모드별 복원 순서를 확인했습니다. 추가 수정하지 않았습니다.
- iOS 18 이전 Action 안내 후보는 원본 최소 iOS 26/배포 최소 iOS 27에서 도달하지 않으므로 현재 제품 결함으로 계산하지 않았습니다.

## 검증과 한계

최신 집중 회귀 22건 PASS(첫 실행 21 PASS/1 FAIL, 개인정보 가림 정책 기대를 수정한 실패 테스트 재실행 1 PASS), Debug 앱·테스트 컴파일 및 Release 앱타깃 BUILD SUCCEEDED/exit0, git diff --check PASS입니다. 검증 명령·실행 결과는 `test.md`의 REVIEW2801과 `build/validation/REVIEW2801/`에 기록합니다. 기준 소스 대비 패치와 SHA256은 `review-final.patch`, `source-manifest-final.json`입니다. 현재 변경 파일은 MultiCamCaptureService, ShotGuideCameraView, MultiPhotoPreview 및 CameraProcessingTests 네 개입니다.

이 보고서는 전체 앱·실기기 기능 통과 선언이 아닙니다. 사진/멀티포토 물리 회전 및 실제 저장본과 박스 비교, Dual Aspect Photos 네 자산과 재촬영 가드, 11 Pro 통신 복구, Action/IP11 성능과 기존 ALLTMP0003 열린 게이트는 별도로 남습니다. 최종 push/TestFlight 완료로 처리하지 않습니다.

## 빌드 경고 추가 검토

Debug XCTest 실행에서 MultiCameraRuntime.DualCaptureRecordingCoordinator가 app debug dylib와 테스트용 PackageProduct framework에 함께 들어가는 경고를 확인했습니다. 현재 Release는 해당 framework를 동봉하지 않고 실행파일에만 심볼이 있습니다. 직접 확인은 `package-link-readback.json`에 보존했습니다. 테스트 링크 구성을 별도 추적하며, 이 증거만으로 제품 패키지 링크 방식을 변경하지 않았습니다. MDB_MAP_FULL도 로그에서 관찰됐지만 발생 주체·사용자 기능 영향은 미확정입니다. 캐시나 사용자 자료를 삭제하지 않았습니다.
