# BOKKI CAM(ShotGuide) 새 채팅 인계 프롬프트 (2026-10-20)

너는 BOKKI CAM(ShotGuide) 전용 채팅이다. 저장소 `/Users/u_mo_c/Documents/taption cam`, 브랜치 `main`, HEAD는 `git log -1`로 확인. 먼저 `AGENTS.md`, `docs/engineering-rules.md`, `docs/development-validation.md`(맨 아래 항목들)를 읽고 규칙(UIMIN1017A 메뉴 무추가, SIMRUL1003 시뮬레이터 무단 생성 금지, SEP0926A01 TaptionPlan 작업 금지, TFINT82901 TestFlight→BOKKI CAM Internal 그룹+readback)을 따른다. 사용자는 한국어 사용, 질문은 객관식으로.

## 현재 상태
- main 최신 = 빌드 39 커밋(`112ad91`). 워크트리 클린. TestFlight 1.0.3(39) VALID, Internal 그룹 `6a07ae25-4122-4f8d-b215-16874a39683b` 추가·확인(API).
- App Store Connect 앱 ID 6804921457, 버전 1.0.3: 빌드 39로 재제출, 상태 WAITING_FOR_REVIEW(10/20). 이전 제출(빌드 34, 10/18)은 취소했으므로 대기열 순번이 초기화됨. 심사 메모/설명은 갱신 완료(Enhanced Microphone 문구 제거, Auto/All·AirPods WAV 설명). 심사 결과(승인/거절/추가 질문)를 확인하고 거절 시 사유 대응.
- ASC 호출: `~/SG2801-devlogs/TF39/asc.py`(`api(method,path,json=...)`), 환경변수 `ASC_API_KEY/ASC_API_ISSUER`는 `~/.zprofile`에 있음(값 출력 금지). 빌드 선택은 build number + 트레인 1.0.3 + Delivery UUID로 함께 확인.

## 이번 세션에서 한 일(요약)
- 컨트롤러·서비스 대형 파일 분할(상위 10개), 액션 미리보기(ACTLAT1006) 코드 제거, 멀티캠 `finish()` 스냅샷 수정, 알려진 테스트 실패 9건 정리.
- 마이크: Enhanced Microphone 제거 → Mic Auto/All. All=스테레오(소스 Stereo 극성 패턴 선택), Auto=카메라 방향 내장 마이크(cardioid 없으면 subcardioid). AirPods 연결 시 영상과 같은 이름의 WAV를 `Documents/AirPods Audio`에 별도 저장(파일 앱 노출).
- 실기기(iPhone 11 Pro) 검증: 일반 `ShotGuideTests` 819건 실패 0(액션 미리보기 제거 시점), MICRES1020(Auto 1ch/All 2ch, 1080p·4K 해상도 동일), 멀티캠 세그먼트 회전 보류 시간 최대 17ms(합성 1080p).

## 남은 일 / 미검증
1. 사용자가 직접: AirPods 연결 녹음의 WAV 싱크·파일명, 실제 청취 품질, 녹화 정지 후 재시작 체감 지연.
2. `RestartTimingUITests`는 폰의 UI 자동화(설정>개발자>UI 자동화) 미승인으로 한 번도 실행 못 함. 승인되면 `xcodebuild test -only-testing:ShotGuideUITests/RestartTimingUITests`.
3. 멀티캠: 프레임 1장 거부 시 해당 테이크 실패 처리(유지 결정). 4K·실카메라·오디오 동반 세그먼트 회전 시간은 미측정(`multicam_segment_rotation_wait` 로그가 0.25초 초과 시 남음).
4. 옵트인 프로브 `testACTPER1005MultiCameraRecords…`는 멀티캠 시스템 압력으로 실패(하드웨어 한계로 판단). 실행 인자가 필요한 프로브는 `args.xctestrun`의 CommandLineArguments(`-ShotGuideUITestPerformance`, `…ManualStart`, `…NoPreferencePersistence`, `…PerformanceStabilization`)로 실행.
5. 앱 커넥트: 심사 진행 모니터링. 거절되면 `docs/review-2026-10-19/`와 이전 심사 메모 참고.

## 실기기·환경 주의
- 실기기 기본: iPhone 11 Pro `00008030-001628201AD2802E`, iPhone 18 Pro Max `00008160-000E195A1140000A`. 다른 Claude 세션과 공유하므로 `/tmp/device-queue.md`에 사용 줄을 쓰고 끝나면 완료로 바꾼다. 호스트 앱이 시작 때 자체 카메라 세션을 열어 첫 카메라 테스트가 `cameraUnavailable`일 수 있음(재시도·대기).
- 로그·빌드 산출물은 `~/SG2801-devlogs/`(`/private/tmp`는 지워짐). 디스크가 부족했으니 큰 DerivedData(`~/SG2801-devlogs/REF10/ddd` 약 5.6GB)와 `TF35` 아카이브(5.3GB)는 필요 없을 때 정리 가능(소스·배포 아카이브 보존 규칙 확인 후).
- 커밋 trailer: `Co-Authored-By: Claude Sonnet 5.5 <noreply@anthropic.com>`.
