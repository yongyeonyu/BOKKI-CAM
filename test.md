# 테스트 현황

통과한 기록과 완료된 작업 기록은 지웠습니다. 남은 검증은 [docs/backlog.md](docs/backlog.md) 한 곳에 있습니다.

지운 이력 보기:

```bash
git show 5a5ab11:test.md
git show 1903d9a:test.md
```

- `5a5ab11`: 2026-11-02~11-12 기록(TestFlight 123~126, IP18NIGHT1111, BATCH1110, REVIEW1111, 그리드·LUT 작업 등)
- `1903d9a`: 그 이전 기록

## 현재 상태 (2026-11-17)

- 2026-11-17(HZSYNC1117 프레임별 촬영 시각 롤 + 싱크 측정, 커밋 `540033f`; HZFULL1117 Leveling Full, `42cf318`): ShotGuideCameraKit 187건 0 실패. iPhone 11 Pro `ShotGuideTests` Horizon 관련 클래스 89/0(`/Volumes/BOKKICamWork/logs/hzsync-unit4/unit.log`), Full 추가 뒤 103/0(`hzfull-unit1/unit.log`). 실기기: 11 Pro 정지 녹화로 싱크 측정 976회 실패 0·`capture_offset 8.08 ms`, Full 녹화 `crop_scale 2.04`·302프레임 누락 0(`hzfull-live3/log-tail.jsonl`). iPhone 18 Pro Max 손 흔들기 결과는 backlog HZSYNC1117. 로그는 외장 이미지라 보관 안 됨.
- 최신 TestFlight: 1.0.3(135), `processingState=VALID`, BOKKI CAM Internal, `internalBuildState=IN_BETA_TESTING`. 커밋 `7e479cf`. 134(`dcd94f8`)는 HZSYNC1117만 포함.

- 2026-11-17(REALTIME1116 Video HUD·실시간 Voice Clear): ShotGuideCameraKit 185건, CameraMediaProcessing `LiveVoiceIsolationWriterTests` 4건·`VoiceIsolationProcessorTests` 2건 호스트 통과. iPhone 11 Pro Debug 측정(`-ShotGuideUITestRecordingRepeat -ShotGuideUITestRecordingLongRun -ShotGuideUITestPerformanceSoak -ShotGuideUITestRecordingMode video -ShotGuideUITestRecordingVideoHUD`, 60초×3, 13회 모두 completed, 발열 0~1) 결과는 [device-feature-table.md](docs/device-feature-table.md) REALTIME1116 항목. 저장 HUD 썸네일에서 세로 화면 기준으로 바로 그려진 것 확인. 원본 결과 `/Volumes/BOKKICamWork/logs/hud1116/dev*`(외장 이미지라 보관 안 됨).

- 2026-11-16(REALTIME1116, 커밋 `b021309` 앱을 나가도 처리 계속, `abb887c` A20 Pro Multi Camera "Finish?" 생략): iPhone 11 Pro `ShotGuideTests` 일부 실행 2회 — 처리 큐·저널·사진 처리 60/0(`/Volumes/BOKKICamWork/logs/realtime1116a/unit.log`), 저장 계획·녹화 단계 포함 69/0(`realtime1116d/unit.log`). ShotGuideCameraKit `RecordedTakeSavePlanTests`·`DeviceFeatureTableTests` 호스트 통과. iPhone 18 Pro Max 실측(Debug, `-ShotGuideUITestRecordingRepeat -ShotGuideUITestRecordingLongRun -ShotGuideUITestPerformanceSoak -ShotGuideUITestMinimumFreeBytes 15000000000 -ShotGuideUITestRecordingResolution uhd4K -ShotGuideUITestRecordingAspect 16:9`, 60초×3, 모두 completed, 발열 0~1): Multi Camera 실시간 PiP 정지→전체 저장 2.3초, 실시간 합성 거절(`-ShotGuideUITestForceDeferredPiP`) 뒤 묻지 않고 합성 저장 27.2~27.3초(질문 없음 `awaits_finish_approval=false`), 10분 실시간 PiP 26.0초. Video + LUT(Summer Platform) 실시간 4K30 저장 0.9~1.0초·누락 6/1823, 4K60 1.0초·누락 22/3641(시작 1초 안의 끊김). Multi Camera 4K60 재측정(`-ShotGuideUITestRecordingDualFPS 60` 추가, 첫 측정은 카메라별 fps가 프로브 기본 30이라 실제로는 4K30): 기기가 30 fps로 내리고 사유를 남김, 실시간 2.3~2.5초·묻지 않은 합성 27.3~28.4초(`realtime1116c/night60/`). 결과 JSON은 `/Volumes/BOKKICamWork/logs/realtime1116c/night/`(외장 이미지라 보관 안 됨). 측정 영상이 iPhone 18 사진 앱에 약 36 GB 남음.


- 2026-11-16(REVIEW1116, 6개 영역 리뷰 수정 + COLORREF1118 + REFACTOR1116 병합 `092f2f1` 이후): iPhone 11 Pro `ShotGuideTests` 881 통과·0 실패(`Scripts/run_device_unit_tests.sh`, 로그 `/Volumes/BOKKICamWork/logs/unit-final/unit.log`, 외장 이미지라 보관 안 됨). 같은 날 병합 전 실행에서 `MultiCamRotationTests.testMCROTA1009…` 1건 간헐 실패(backlog REVIEW1116). 패키지 호스트 테스트: CameraContracts 125, CameraEngineKit 43, CameraPreviewKit 29, CameraOverlayKit 19+Swift Testing(정렬기 14), CameraLUTKit 103·건너뜀 7, CameraQualityKit 148·건너뜀 5 모두 0 실패. ShotGuideCameraKit 멀티캠 필터 22건 통과. iPhone 18은 사용자 보유로 미실행.

- 패키지 테스트: 2026-11-12 병합 뒤 CameraLUTKit 전체, CameraQualityKit 보정 테스트(21개, 건너뜀 1) 통과. 실패하는 패키지 테스트는 없습니다. 전체 명령은 [docs/development-validation.md](docs/development-validation.md)의 "패키지 테스트 전체"입니다.
- iOS 단위 테스트(`ShotGuideTests`): iPhone 11에서 2건이 `c00087c` 이전부터 실패합니다(backlog 4절). look 목록 테스트(47개로 수정)는 아직 돌리지 않았습니다.
- 2026-11-12(GRIDNIGHT1112, iPhone 18): 패키지 테스트 전체 통과(ShotGuideCameraKit 176, CameraContracts 29, CameraLUTKit 3, CameraOverlayKit 19, CameraQualityKit 124·건너뜀 5, 호스트 하네스 10). `ShotGuideTests` 전체를 카메라 제한 호스트로 실행(`Scripts/run_device_unit_tests.sh <UDID>`): 842건 통과·5건 실패·앱 종료 0회, 그 5건과 PRVCRS1003은 수정 뒤 개별 실행에서 통과. iPhone 11 Pro 전체 실행(커밋 320a775): 841건 통과·1건 실패(iPhone 18 기준으로 쓴 조건, 수정 뒤 통과)·앱 종료 0회. 처음 실패하던 22건의 원인: 호스트 앱이 카메라를 잡음, 테스트 세션을 "주인 없는 세션"으로 멈춤(수정), 4:3 Video 손떨림 리드백이 없는 출력을 읽음(수정), PiP 내보내기 색 태그 예외(WRITERCOLOR1112, 수정), 나머지는 제품이 바뀐 뒤 기준이 낡은 테스트(각 테스트 주석에 커밋 표기).
- 그리드 화면 매트릭스(GRIDNIGHT1112): 사진 19종×세로·가로 양쪽 57장, 다른 모드·멀티캠 5개 레이아웃 189장. `-ShotGuideUITestMultiCameraLayout` 인자로 레이아웃을 바꿈([development-validation.md](docs/development-validation.md)).
- 2026-11-16(VOICEFOLLOW1116, 음성 따라가기 정렬기 `TeleprompterVoiceAligner`, 커밋 `40598aa`): CameraOverlayKit 전체 통과(Swift Testing 37, XCTest 19), 정렬기 테스트 13건 포함. 실기기 Release 측정은 정렬기만 넣은 별도 벤치 앱(`com.taption.shotguide.alignerbench`, 측정 뒤 삭제)으로 했고, 대본은 약 2만 자(한국어·영어)와 1.1만 자(일본어), 5회 반복, 발열 nominal. 업데이트 1회의 CPU 시간 중앙값/최악: iPhone 11 Pro(iOS 27.2) 4.7–24.3 µs / 80 µs, iPhone 18 Pro Max(iOS 27.3) 3.1–9.2 µs / 42 µs. 가장 비싼 경우는 매칭 실패(즉흥 발화)입니다. 정렬기 생성(대본이 바뀔 때 1회)은 11 Pro 한국어 9.7 ms, 18 Pro Max 4.3 ms라 메인 스레드 밖에서 만드는 것이 좋습니다. 세 언어 모두 대본 끝까지 따라갔습니다. 이 수치는 정렬기만의 시간이고, 음성 인식과 녹화를 함께 돌린 부하는 재지 않았습니다. iPhone 11 Pro는 SpeechTranscriber 언어 모델이 없어 앱에서는 정해진 속도로 넘어갑니다(커밋 메시지). 원본 결과: 세션 노트 `voice-aligner-iphone11pro-bench-1116.txt`, `voice-aligner-iphone18promax-bench-1116.txt`.
- `CameraEngineKit`(62건), `CameraPreviewKit`(55건)은 자체 패키지로 테스트가 있고 11/12에 정책 테스트 72건을 더했습니다(PKGTEST1112). UI 테스트는 돌리지 않았습니다.
