# FINREV1003 — 다방면 코드 리뷰 및 구조 정리 (2026-10-03)

검토 기준은 main `414080d` 뒤 누적 변경과 이번 구조 변경입니다. 이 문서의 코드 검토는 자동 테스트나 실촬영 통과를 대신하지 않습니다. 최신 실행 결과·배포 상태는 [test.md](../../test.md)의 FINREV1003, 남은 조작은 [development-status.md](../development-status.md)를 따릅니다.

## 결과

현재 검토한 경로에서 배포를 막는 확정 결함은 발견하지 못했습니다. 누적 변경의 실제 기능·데이터 계약을 네 영역으로 나누어 검토했고, 독립 에이전트는 미디어·프롬프터 및 최종 추출물을 읽기 전용으로 대조했습니다. 추가 에이전트 생성은 채팅 thread limit에 막혀 카메라·HUD 검토는 부모가 담당했습니다.

검증 중 확인한 두 항목을 수정했습니다.

- 새 `RealtimeVideoPairingPolicy.swift`가 CameraCore의 명시적 소스 목록에서 누락되어 호스트 테스트가 컴파일되지 않았습니다. Package.swift에 등록하고 재검증했습니다.
- 기존 `testRacingHUDMapZoomPullsBackAsSpeedIncreases`가 이전 정지 줌16.2를 기대했습니다. 사용자 승인된 속도 감응 지도 기준18.6 및 단조 감소 계약으로 기대값을 갱신했습니다. 앱 동작을 이전 기준으로 되돌리지 않았습니다.

## 검토 범위와 계약

| 영역 | 확인한 경로·계약 | 남은 확인 |
|---|---|---|
| 카메라·전환·인물 | preview 해제는 capture service actor에서 세션 작업과 직렬 처리. UI는 목표 모드의 surface/geometry를 즉시 선택. 인물 효과는 RAW/Live/프록시 경로를 제외하고 저장 담당을 한 파이프라인으로 정함. 조리개/조명 설정은 모드별 격리, AF/AE 변경은 기존 device lock 아래 적용. | 실제 전환 중 화면, 렌즈별 인물 효과·피사체/경계·저장 원본과 보정본, 18 독립 렌즈 |
| 미디어·큐·백그라운드 | 원본은 실시간 합성 실패와 독립적으로 보존. 첫 오디오 형식 대기 동안 정확한 첫 video pair를 유지. 직렬 예약·수동 시작·취소·사진별 잠금과 Photos checkpoint로 중복 실행/저장 방지. 지도 준비 후 OS task 요청; 등록 실패/만료 시 journal 유지·복구. 선택된 main의 canvas/codec/FPS/bitrate/HDR 태그 및 압축 오디오 유지. | OS task 실제 GPU delivery/만료/재실행, 장시간·HDR 픽셀/오디오 저장본 readback |
| 프롬프터·녹화 수명 | Unicode grapheme·공백 반속도·source cursor 재흐름 복원, 단조 시계와 passage 경계 scheduling. 카운트다운 시작 전 예약, lifecycle/cancel 재확인 후 녹화. 처음/끝 버튼은 이동 후 정지, 줄별 화살표는 그 줄 재생. | 카메라 부하 중 육안 타이밍, 실제3/2/1 및 녹화 시작/중단, VoiceOver |
| HUD·PiP·버블·UI | 실시간/저장 지도는 공유 북쪽 고정·속도 줌·GPS 유효성/누락 정책. fade/PiP geometry는 공통 계산. 날짜/타이틀 좌우 정렬과 long press edit/outside save, settings outside hit 영역 검토. 버블은 중앙 진입0.5초만, jitter latch와 촬영 마이크 조건 유지. | 실제 이동 GPS·지도, 위치/크기/날짜 저장본, 진동 체감·녹음 간섭, 화면 손조작 |

## 추가 리팩토링 4개 (최대10개 범위)

1. `CreatorRecordingCountdown`의 시계·취소 정책을 `CameraOverlayCore.TeleprompterRecordingCountdown`으로 추출. 앱은 호환 이름만 유지합니다. fake-clock/lifecycle 테스트4개는 패키지로 이동하고 실제3초 통합 테스트는 앱에 남깁니다.
2. `RealtimeVideoPairingPolicy`를 CameraCore로 추출. timestamp 선택·느린 카메라 cadence 허용·lookahead·future/stale 판정을 값으로 반환하고, capture adapter는 sample buffer 저장과 writer/audio backpressure를 담당합니다. 매 프레임 timestamp 배열을 새로 만들지 않습니다.
3. `CompositedVideoWriter`를 CameraMediaProcessing 라이브러리로 추출. AV reader/writer 인코딩·HDR 태그·압축 오디오 passthrough·progress/cancel을 한 곳에 둡니다. 앱은 HUD/레이아웃 조립과 출력 정리·기존 CaptureError 변환을 담당합니다.
4. 프롬프터의 좌/우 previous/next 버튼 구현을 한 함수로 통합. 접근성 ID, 경계,44pt 터치 영역, 재생·진단 action을 보존합니다.

기존 패키지 경계를 재사용했습니다. 누적 WIP에는 이미 portrait renderer/muxer/resource/order/map/geometry 정책 추출이 있으므로 새 최상위 패키지나 간접 래퍼를 더 만들지 않았습니다. `DeviceHealthKit`은 로컬 CPU/메모리/발열 모듈 이름이며 Apple HealthKit API·권한·심박수와 무관합니다. 배포 바이너리에서 Apple 건강 framework/entitlement/usage/API 부재는 별도로 확인합니다.

## 낮은 위험 및 실기기 게이트

- 실시간 후보의 startup buffer는 camera side당2프레임·오디오8샘플로 제한됩니다. 오디오 지연·writer 부하가 한도를 넘으면 raw를 보존하고 durable 합성으로 전환합니다. 실제18에서 fallback 빈도는 아직 측정하지 못했습니다.
- Background task의 `.gpu`는 사용자 권한 팝업이 아니라 OS advertised resource와 signed entitlement가 결정합니다. 미지원 기기의 CPU 경로와 재시작 복구는 유지합니다. 사용자가 강제 종료하면 iOS가 계속 실행할 것을 보장할 수 없으며 journal로 복구합니다.
- 소스 검토·합성 fixture 테스트로 실제 피부/경계 품질이나 긴 HDR 영상의 색/음질 동등성을 확정하지 않습니다. 원본 삭제와 기기 촬영 자동 조작은 하지 않습니다.

독립 상세 감사와 명령·xcresult·서명 검사는 `/private/tmp/SG2801-devlogs/FINREV1003/`에 보존합니다. 개인정보가 포함될 수 있는 ASC readback/테스터 화면은 Git에 넣지 않습니다.
