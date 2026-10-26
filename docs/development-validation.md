## MIGRATE1024A — 프로젝트·번들 ID를 BOKKI CAM으로 이전 (2026-10-24)
- 요청: `taption cam`·`YYY CAM`·`YYY-CAM-support`를 `BOKKI Cam`으로 통합, 앱 ID·Xcode 프로젝트를 BOKKI CAM으로 변경, GitHub `BOKKI-CAM`으로 이름 변경 후 main 커밋·푸시.
- 변경: 작업 폴더 `~/Documents/BOKKI Cam`, 프로젝트 `BOKKI CAM.xcodeproj`, 스킴 `BOKKI CAM`, 번들 ID `com.bokkiyaw.cam`(+`.capture`·`.controls`·`.watchkitapp`·`.tests`·`.uitests`), iCloud 컨테이너 `iCloud.com.bokkiyaw.cam`, BGTask 식별자·컨트롤 kind·ExportOptions·xcscheme 5개·xctestplan 7개·Scripts 2개 갱신. 상세 표와 유지 항목은 `docs/project-identity-migration.md`.
- 검증: `xcodebuild -list -project "BOKKI CAM.xcodeproj"` → 스킴 `BOKKI CAM` 확인. `xcodebuild -project "BOKKI CAM.xcodeproj" -scheme "BOKKI CAM" -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO OTHER_SWIFT_FLAGS='$(inherited) -disable-sandbox' -derivedDataPath /private/tmp/bokki-cam-build build` → **BUILD SUCCEEDED**(3m50s, 오류 0, 경고 172). 산출물 `ShotGuide.app`: `com.bokkiyaw.cam` / `BOKKI CAM` / 1.0.3(42).
- 한계: 서명 없는 컴파일 검증만 했다. 실기기 설치·실행·iCloud 내보내기는 포털에 새 App ID 6개와 iCloud 컨테이너가 생긴 뒤에만 가능하다. UI 테스트 미실행.
- 필수 후속: developer.apple.com App ID·iCloud 컨테이너·프로비저닝 등록, App Store Connect 새 앱 레코드(기존 `6804921457`과 승계 없음), TestFlight 그룹 재구성.

## SENSINIT1021 — 아이폰11 시작 시 미리보기 검은 화면 · 세션 시작 유예·재시도 (2026-10-21)
- 증상·원인: 01:18 KST 아이폰 11 Pro 로그에서 앱 시작 직후 `startRunning` 순간 세션이 끊김(reason 1 비활성/백그라운드, 전체 로그 reason 3 다른 클라이언트 점유 557건). `CameraCaptureService.start`가 `isRunning`만 보고 즉시 `cameraUnavailable` → 사진 대체도 실패 → "No camera is available." 표시, 2초 뒤 scene active의 lifecycle 재시작으로만 복구. 네이티브 미리보기 ready 판정도 `isRunning`만 봐서 끊긴 세션을 통과시킴. 센서 발견·노출·초점은 정상이었음. devicectl 스크린샷은 아이패드(`ipad-launch1.png`)에서는 미리보기를 정상으로 담으므로, 아이폰11의 검은 캡처는 실제 검은 화면이었음.
- 변경: `ShotGuideCameraKit/Sources/CameraModesKit/SingleCameraStartReadinessPolicy.swift`(분류 running/interrupted/not_running, 유예 3초·50ms 폴링, 재시도 0.5/1/2초·최대 3회) + `Tests/CameraModesKitTests/SingleCameraStartReadinessPolicyTests.swift`; `CaptureLifecycleTaskCoordinator`에 `startupRetryAttempts/startupRetryTask/cancelStartupRetry`; `CameraCaptureService.start/reconfigure`는 `waitForRunningSession`으로 유예 대기(`single_session_start_readiness_wait`/`..._running_timeout`); `CameraCaptureController`는 네이티브 ready = running && !interrupted(`camera_native_preview_readiness_timeout`), `cameraUnavailable` 시작 실패를 사진 대체 전에 같은 설정으로 백오프 재시도(`camera_start_retry_scheduled/started/skipped/exhausted`), 성공·stop·suspend·수동 재시도에서 정리.
- 검증: 호스트 `swift test --package-path ~/SG2801-devlogs/SENSINIT1021/host --jobs 2 --disable-sandbox` 8 PASS(기존 readback 4 + 신규 4). 기기 Debug `build-r1.log` BUILD SUCCEEDED(변경 코드 경고 0). 아이폰 11 Pro 설치 후 일반 실행 `camera-r1.jsonl`: 요청→`camera_start_ready` 1초 내, readback 250/1000/3000ms 모두 `previewing`. Apple 카메라 실행 직후 전환(`camera-r2.jsonl`)은 iOS가 카메라를 먼저 넘겨 유예·재시도 미발동(정상 시작). **유예·재시도 경로는 실기기에서 아직 발동 사례 없음** — 잠금 화면/비활성 상태 실행 재현은 사용자 확인 필요. 전체 `ShotGuideTests` 재실행은 두 번 모두 사용자 화면 확인을 위해 중단(`test-r1/r2.log`, 완료 아님).
- 실물 결론(사용자 육안, 01:47·01:57 KST): 수정 빌드 설치 후에도 BOKKI CAM·**Apple 기본 카메라 모두 검음**, BOKKI CAM 사진은 **초록 단색**(같은 순간 telemetry iso 168·1/60, readback previewing). 재부팅하면 정상(ready 0.91s, 육안 확인) → 아이폰11에서 `ShotGuideTests` 전체 실행(4분간 reason 3 끊김 34회) → 테스트 프로세스 종료 후에도 Apple 카메라 다시 검음. 즉 검은 화면의 원인은 앱 코드가 아니라 카메라 경쟁 테스트 뒤 깨진 채 남는 기기 카메라 스택(열 상태 serious 지속)이며 재부팅으로만 복구. 이번 코드 변경은 01:18 로그의 비활성 시작 실패에 대한 별개 보강임.
- 산출물: `~/SG2801-devlogs/SENSINIT1021/`(syslog2.txt, camera-latest.jsonl 원본, camera-r1/r2.jsonl, launch1.png, build-r1.log, test-r1.log, host/).

## MCLOCK1019B — 멀티캠 마감 시 세그먼트 스냅샷 재확인 (2026-10-20)
- `DualCaptureRecordingCoordinator.finish()`가 진행 중인 append를 비우기 전에 라이터·입력·세그먼트 URL을 잡아서, 그 사이 세그먼트가 교체되면 새 라이터가 마감되지 않고 세그먼트가 결과에서 빠질 수 있었습니다. 영상 drain 뒤에 다시 읽도록 고쳤습니다.
- 검증: 컴파일 통과, 아이폰 11 Pro에서 멀티캠 회전·프레임 큐·PiP·설정 관련 7개 클래스 279개 실행, 실패 3개(모두 기존: 한국어 라벨 카탈로그, 파형 타이밍, PiP preroll). 세그먼트 교체 중 마감을 강제하는 새 테스트는 없음(미검증 범위).
- 남은 항목: 영상 프레임 거부 시 녹화 실패 정책(RVWAP1015A, 결정 필요), 세그먼트 교체 락 대기(로그만 추가), 향상된 마이크 제거로 도달할 수 없게 된 액션 미리보기 코드(ACTLAT1006) 정리.

## REMOVE1019 — 향상된 마이크 제거 · 한글 오류 문구 영어화 · 빌드 37 (2026-10-20)
- 향상된 마이크(Enhanced Microphone)를 앱·패키지·테스트에서 제거했습니다(3개 파일과 관련 테스트 삭제). 설정의 옛 "켬" 값은 무시합니다. Auto/All 마이크 설정만 남습니다.
- 한글 오류·상태·라벨 문구 약 456개를 영어로 바꿨습니다. 이를 검사하던 테스트 문구도 함께 갱신했습니다.
- 파이프라인 측정 중 확인된 것: 실패 로그에서 영상 프레임 하나의 거부는 여전히 녹화를 실패시킵니다(RVWAP1015A 정책 유지, 결정 사항으로 남김). 외부 요인으로 끝난 영상은 보존하고 사진 앱에 저장합니다(UNSOL1019).
- 검증: 아이폰 11 Pro에서 ShotGuideTests 819개 실행, 실패 11개. 이 중 `testQueuedMicrophonePrerollUsesRawEpoch…`는 원본 74d961f에서도 같은 4개 단언으로 실패함(기존 실패). `testACTPER1005MultiCameraRecords…`와 `testRESOPT1002…`는 단독 실행 시 두 번 모두 통과(기기 부하로 인한 간헐 실패). 나머지는 이전 기준선과 같은 항목입니다.
- 명령/증거: /Users/u_mo_c/SG2801-devlogs/REMOVE1019/(full3.log, rr1.log, rr2.log, base74/r.log). 완료한 스크립트 재실행 금지.
- TestFlight 1.0.3(37): main c3e7ebf(빌드 번호 37). Release archive→export→upload 성공(delivery 8f5ff100)→Apple VALID(빌드 ID 8f5ff100-a89a-4bc7-8212-e19c4a688cc4, 1.0.3 train 확인)→BOKKI CAM Internal 그룹 153빌드, internalBuildState=IN_BETA_TESTING(API). 웹 TestFlight 화면 readback은 미실행.

## TFREL1019B — TestFlight 1.0.3(36) 완료 (2026-10-19)
- main 508144e(향상된 마이크 제거와 Mic Auto/All, AirPods WAV, 멀티캠 경로 변경 오류 수정, 리뷰 수정, 개인정보 매니페스트 디스크 용량 선언). 정상 Release archive→export→upload 성공(delivery 2cd1be6f)→Apple VALID(빌드 ID 2cd1be6f-f53c-4d25-953a-996fc2c07d25, 1.0.3 train 확인)→BOKKI CAM Internal 그룹 152빌드, internalBuildState=IN_BETA_TESTING, 테스터 1명(API). 웹 TestFlight 화면 readback은 미실행.
- 검증: 아이폰 11 Pro 유닛 274개 중 기존 실패 2개(한국어 라벨 카탈로그, 파형 타이밍)만 실패. 멀티캠 녹화 프로브는 아이폰 18에서 2회 성공(수정 전 `-11800` 재현 로그 확인). 아이폰 18 테스트 중 다른 세션의 기기 사용과 겹쳐 멀티캠 테스트 8개가 시스템 압력으로 시작하지 못했고, 아이폰 11 Pro에서 재실행해 통과. 실기기에서의 녹음 품질·WAV 싱크·해상도 유지는 사용자 확인 대기.
- 실수 기록: 빌드 번호만으로 조회해 8월의 옛 "빌드 36"(다른 train)을 새 빌드로 오인하고 Internal 그룹에 추가 요청함. 그 항목은 이미 그룹에 있었고 개수 변화 없음. 이후 version+train(1.0.3)으로 새 빌드를 확인해 추가.
- 미수정(리뷰 보고서 docs/review-2026-10-19): 외부 요인으로 녹화가 끝날 때 영상 삭제, 멀티캠 append 거부 정책(RVWAP1015A), 세그먼트 교체 락 대기, 향상된 마이크 죽은 코드, 한글 CaptureError 문구 약 60개, WAV 파일명이 사진 앱 표시와 다름.
- 명령/증거: /Users/u_mo_c/SG2801-devlogs/TF36/(archive.log·export.log·upload.log·asc.py). 완료한 스크립트 재실행 금지.

## TFREL1019A — TestFlight 1.0.3(35) 완료 (2026-10-19)
- main dcbf169(녹화 버튼 Restart/Restart queued/Starting 영어 라벨, 메뉴 라벨 영어화, 후면 깊이 모니터 버튼을 현재 센서 기준으로 비활성화해 아이폰 11에서 후면 깊이를 켜지 못하게 함, 정지 후 비디오 크롭 지연 ASPCDEF1, RESTART1019A UI 테스트 추가) + 04ab15e(빌드 35). 정상 Release archive→export→upload 성공→Apple VALID(빌드 ID 4e52161d-cd95-4b29-806c-d4078e68b234)→BOKKI CAM Internal 그룹 빌드 목록 readback, internalBuildState=IN_BETA_TESTING, 테스터 1명(API). 사용자가 TestFlight에서 빌드 35를 내려받아 정상 설치를 확인(2026-10-19, 테스터 화면 노출 확인). 웹 화면 캡처 readback은 미실행.
- 검증: 지연 크롭 단위 테스트 2개 아이폰 11 Pro 통과. 10초 2사이클 A/B(같은 바이너리): 정지→유휴 인라인 393/306ms vs 지연 355/300ms, 정지→전체 저장 1117/926 vs 1290/905ms로 측정 가능한 개선 없음 — 지연 크롭의 성능 효과는 미검증이며 기록상 개선으로 주장하지 않음. 측정 중 앱이 멈춘 원인은 기기 화면 잠금(자동 잠금)으로 보이며 자동 잠금 해제 후 정상 완료. 진단 로그상 재장전(stop_to_rearm)은 0.27~0.34초.
- 미검증: 탭 기준 재촬영 지연(UI 테스트 RESTART1019A는 기기 UI 자동화 승인이 없어 시작 실패, 사용자 승인 필요), 아이폰 11 실사용에서 영어 라벨·후면 깊이 버튼 비활성, AirPods 음질·연속 녹화 안정성, 아이폰 18 Portrait 4032×4032 저장, 공정한 노이즈 비교.
- 명령/증거: /Users/u_mo_c/SG2801-devlogs/TF35/(archive.log·export.log·upload.log·asc.py), CROPDEF3/(baseline-pull1·deferred-check), RESTART1019A/. 완료한 스크립트 재실행 금지. 아이폰 11 Pro에는 같은 소스 74d961f의 build 34 Release가 설치돼 있음(35 아님).

## AIRENH1018A — 향상된 마이크(Enhanced Microphone) + 에어팟 (2026-10-18)
- 향상된 마이크 ON이면 오디오 세션 소유 조건에서 제외되어 에어팟이 앱에 보이지 않던 것을 제거(`wantsOwnedBluetoothAudioSession`에서 enhanced 조건 삭제). 향상된 마이크는 외부 입력을 한 번만 섞는 기존 구조("External microphone · Voice priority")를 유지하며, 녹화 시작에 에어팟이 연결돼 있으면 기존 규칙대로 에어팟 take가 우선하고 해당 녹화의 향상된 마이크는 꺼짐.
- 검증(아이폰 18, 에어팟 연결, `-camera.audio.enhancedMicrophoneEnabled YES`): 연속 녹화 2회 모두 성공 — enhanced 라우트 3개 구성(complete), 옵션 524300 소유, `airpods_recording_selected sources=AirPods,iPhone`, `single_video_save_plan airpods_audio=true`, 종료 후 BluetoothHFP 복귀(1~5초). enhanced 라우트 재구성 순간 약 2초 route 흔들림(524296→524300 재적용) 1회 관찰. 아이폰 11 Pro 단위 테스트 통과. 아이폰 18·11 개발 서명 n32 설치.

## AIRSTABLE1018A / AIRDROP1018A — 녹화 후 에어팟이 끊기던 문제와 두 번째 녹화 오류 (2026-10-18)
- 사용자 로그(빌드 33, 아이폰 18)·기기 로그 분석: (1) 캡처 세션이 녹화 시작/종료마다 오디오 카테고리 옵션을 `524296`(HFP 없음) 또는 `8`로 되돌려 출력이 에어팟→아이폰 스피커로 떨어지고, 앱이 재적용하면 약 4초 뒤 복귀(10:38:19, 10:40:32) → "한 번 녹음 후 에어팟이 끊김". (2) 두 번째 녹화(10:40:10)에서 route 흔들림으로 입력이 빈 순간 에어팟 트랙 기록기가 프레임을 못 받아 `Independent microphone recording failed: 저장된 오디오 프레임이 없어 take를 완료할 수 없습니다` 오류(원본 영상 자체는 저장됨).
- 수정: (1) 비디오(오디오 포함, 향상된 마이크·Horizon 아님)에서 앱이 오디오 세션을 소유(`automaticallyConfiguresApplicationAudioSession=false`)하고 옵션 고정(defaultToSpeaker+allowBluetoothHFP+bluetoothHighQualityRecording, 모드 default), 다른 모드·조건이면 캡처에 반환. 에어팟 take 종료 후에도 소유 유지, 종료 직후 Bluetooth 입력을 다시 선택(`ensureBluetoothCapableAudioSession`+`refreshMicrophoneDirection`). (2) 실패한 에어팟 독립 녹음은 영상 처리 오류로 올리지 않고 `airpods_audio_skipped`만 기록(영상은 자체 캡처 오디오 유지).
- 검증(아이폰 18, 에어팟 연결, 향상된 마이크 꺼짐): 연속 녹화 2회 모두 옵션 524300 유지(리셋 없음), 녹화 종료 후 1초 안에 BluetoothHFP 복귀(이전 4초~30초 스피커). 첫 실행 1건은 시작 idle 미도달로 실패(녹화 이전 단계). 참고: 향상된 마이크(Enhanced Microphone)가 켜져 있으면 에어팟이 앱에 보이지 않는 기존 경로(`airpods_recording_unavailable`) — 이번 범위 아님, 설정으로 켜 둔 경우 에어팟 미지원. 아이폰 18·11 개발 서명 n31 설치. TestFlight 미업로드(33에는 미포함).

## TFREL1018D — TestFlight 1.0.3(33) 완료 (2026-10-18)
- main 655ec81(AirPods 마이크를 영상 양쪽 채널에 동일 저장 AIRMONO1018A, 32의 에어팟 인식·크래시 수정·위젯·Portrait 해상도 비율 포함). 정상 Release archive 169s/export 58s/upload 70s 성공→Apple VALID→BOKKI CAM Internal IN_BETA_TESTING, ko/en-US 노트, 기존 빌드·테스터·심사 빌드 보존(API readback). 웹 화면 readback 미실행. 첫 시도는 디스크 부족(/tmp/.taption-build.lock 생성 실패)으로 중단, 재생성 가능한 산출물 정리 후 재실행.
- 명령/증거: /private/tmp/SG2801-devlogs/TFREL1018D/(commands.txt·api-commands.jsonl·upload.log·internal-readback.json). 완료한 스크립트 재실행 금지.

## AIRMONO1018A — 에어팟 녹화 영상 오디오를 에어팟 양쪽 채널로 저장 (2026-10-18)
- 분석(아이폰 18, 에어팟 연결, 1 kHz 톤): 에어팟 연결 시 `airpods_recording_selected sources=AirPods,iPhone audio_route=dualRoute`로 이중 경로가 되어 영상 오디오가 2채널(왼쪽 아이폰 내장 마이크 -33 dB·톤 강함, 오른쪽 에어팟 -64 dB·거의 무음)로 갈라 저장됨. 에어팟 마이크는 음성 격리로 일정한 톤을 걸러 톤 테스트로는 에어팟 채널 평가 불가.
- 수정: 이중 경로 take 동안 공유 writer로 들어가는 오디오 버퍼에서 에어팟 채널(`AirPodsTrackRecorder.airPodsChannelIndex`)을 양쪽 채널에 복제(`AudioChannelRemap.duplicating`), 아이폰 마이크 소리는 영상에서 제외. 아이폰·에어팟 개별 트랙은 기존 AirPods track recorder가 계속 기록.
- 검증: 같은 조건(에어팟 연결, 맥에서 음성 재생) 녹화본 두 채널 최대 차이 0.0(동일, 이전은 0.037), 둘 다 -55.3 dB. 단위 테스트 `testAIRMONO1018AAirPodsChannelIsCopiedToBothChannels` 아이폰 11 Pro 통과. 제약: MovieFileOutput 경로(공유 writer를 쓰지 않는 설정)에서는 채널 복제 불가(기존 동작 유지), 에어팟 마이크는 1채널이라 좌우 귀 분리 불가.

## TFREL1018C — TestFlight 1.0.3(32) 완료 (2026-10-18)
- main 036c480(에어팟 인식·자동 전환·위젯, 에어팟 연결 녹화 크래시 수정, 비디오 후면 LiDAR 깊이, PiP 인셋 메뉴, 미리보기 QR 칩, Portrait 선택 해상도 비율 저장). 정상 Release archive/export 30s/upload 82s 성공→Apple VALID→BOKKI CAM Internal IN_BETA_TESTING, ko/en-US 노트, 기존 빌드·테스터·심사 빌드 보존(API readback). 웹 화면 readback 미실행.
- 명령/증거: /private/tmp/SG2801-devlogs/TFREL1018C/(commands.txt·api-commands.jsonl·upload.log·internal-readback.json). 완료한 스크립트 재실행 금지. 미검증: 에어팟 녹음 소스, Portrait 정사각 저장 실기기(아이폰 18 잠금).

## VERIF1018A / APRPOR1018E — 남은 항목 실기기 검증과 Portrait 해상도 비율 정정 (2026-10-18)
- 아이폰 11 Pro XCUITest(r53): `testQRLIVE1018CPreviewQRChipOpensItsLink` 통과(가짜 QR 고정 장치, 칩 존재·hittable, 탭하면 앱이 포그라운드를 떠나 링크가 열림), `testPIPMENU1018APictureInPictureMenusDoNotOverlap` 통과(front 메뉴 (327,99), back 메뉴 (327,691), 겹침 없음; 작은 화면 메뉴가 오른쪽 상단으로 이동).
- APRPOR1018E 정정: 사용자는 화면 비율 설정이 아니라 센서 메뉴 해상도(4032×4032)로 1:1을 선택했는데, APRPOR1018A는 별도 화면 비율 설정(기본 4:3)을 따라가 여전히 4:3으로 저장됨(그 설정을 바꾸는 UI는 현재 없음; `topLeftFormatPopover`는 호출처 없는 코드). 이제 Portrait는 선택한 `photoResolution`의 긴변/짧은변 비율로 미리보기·저장(정사각 해상도는 정사각, 4:3은 4:3, 소스가 다르면 중앙 크롭). 단위 테스트 `testAPRPOR1018EPortraitTargetRatioFollowsSelectedResolution` 아이폰 11 Pro 통과. 실기기 저장 검증 `testAPRPOR1018DPortraitSavesSelectedSquareAspect`는 아이폰 11 Pro에 정사각 해상도 옵션이 없어 건너뜀, 아이폰 18은 잠금 상태(passcodeRequired)라 러너가 시작되지 못함 → 미검증.
- 미실행: 에어팟 녹음 소스 분석 테스트(`testAIRSRC1018ARecordAndAttachOriginalForAudioSourceAnalysis`, 아이폰 18 잠금), 인물 진입 지연(측정상 0.6~0.8s, 세션 구성·LiDAR 전환 비용, 변경 없음).

## AIRCRASH1018B — 에어팟 연결 상태 녹화 검증 (2026-10-18)
- 아이폰 18에 에어팟 연결 상태로 `testAIRAUTO1018AVideoStillRecordsAudioWithBluetoothCapableSession`(r52) 통과: 앱 시작 2초 뒤 입력이 BluetoothHFP로 자동 전환(옵션 524300), 녹화 시작 순간 입력이 내장+에어팟 2개(채널 2, 옵션 524292)로 바뀌며 시스템 권장 AAC 설정이 무효 → `writer_audio_settings_resolved choice=fallback`(48k/2ch/192k)로 대체, 크래시 없음, 오디오 5.317s=영상 5.322s. 이전 코드는 무효 설정으로 예외 → 크래시였음(확정).
- AIRLR1018C: 이때 두 채널은 좌우 귀가 아니라 서로 다른 장치(아이폰 마이크, 에어팟)라 L/R 표시가 오해를 줌 → 현재 경로의 입력 포트가 2개 이상이면 채널 분리 표시를 끔(`setReportsChannelBreakdown`). 에어팟 마이크 자체는 1채널(`channels: 1:AirPods Pro`)이라 좌우 분리·어느 쪽 이어폰 활성 여부는 iOS가 제공하지 않음. 아이폰 18·11 개발 서명 n29 설치. TestFlight 미업로드.

## AIRCRASH1018A — 에어팟 연결 중 녹화 시작 크래시 수정 (2026-10-18)
- 크래시 리포트(ShotGuide-2026-10-18-170251/170301.ips, 빌드 n27): `HorizonLockRecorder.startWriter` → `AVAssetWriterInput initWithMediaType:outputSettings:sourceFormatHint:`에서 ObjC 예외(SIGABRT). 에어팟이 입력일 때 오디오 AAC 설정이 부적합해 예외 발생. 기기 로그: 에어팟(AirPods Pro)이 목록에 나타나 입력이 자동으로 BluetoothHFP로 전환(수정 AIRAUTO1018A 성공), 마이크는 1채널(모노), 출력 2채널. 녹화 시작 때 캡처 세션이 카테고리 옵션을 8로 되돌려 에어팟이 잠깐 사라졌다가(524300 재적용) 돌아오는 경로 흔들림이 있어 설정이 흔들린 형식 기준으로 계산된 것으로 추정.
- 수정: 오디오 writer 입력 생성 전에 `AVAssetWriter.canApply`로 검증하는 `SafeAudioWriterSettings`(요청값→기본값→세션 샘플레이트/채널→48k 모노→44.1k 모노)를 HorizonLockRecorder에 적용, 선택 결과를 `writer_audio_settings_resolved`로 기록.
- 검증: 아이폰 18(에어팟 미연결 상태) 녹화 테스트 통과(오디오 5.06s=영상 5.08s, 요청 설정 채택). 미검증: 에어팟 연결 상태에서 녹화(연결이 끊겨 재현 불가). 남은 위험: 녹화 시작 순간의 경로 흔들림, EnhancedMicrophoneRecorder·DualCapture 등 다른 오디오 writer는 고정 설정이라 미적용.

## AIRAUTO1018A — 에어팟이 앱에 보이지 않던 원인 수정 (2026-10-18)
- 사용자 로그(빌드 30)와 기기 진단으로 확인: 비디오 녹화 시작 때 오디오 세션이 `playAndRecord` 옵션 8(defaultToSpeaker)만 가져 입력은 내장 마이크만, 출력은 Speaker만 나열(`airpods_recording_unavailable: no_bluetooth_route_evidence`). playAndRecord는 allowBluetooth 옵션이 없으면 연결된 에어팟의 입력·출력을 앱에 숨기므로, 자동 마이크 전환·에어팟 위젯·에어팟 트랙 녹화가 모두 시작조차 못 했음.
- 수정: 비디오 모드(오디오 포함, 캡처 세션이 오디오 세션을 소유하는 경로)에서 기존 카테고리에 HFP와(모드가 default일 때) iOS 26 `bluetoothHighQualityRecording`을 추가(`ensureBluetoothCapableAudioSession`, 10초 3회 제한). 기기: 옵션 524300(8+4+524288) 적용, 입력 목록·출력 변화 없음(에어팟 미연결 상태), 재적용 루프 없음. 라이브 입력이 블루투스면 메인 마이크 위젯이 AirPods(아이콘·L/R)로 바뀌고 별도 "Ready" 카드는 숨김. 경로 변경마다 `audio_route_snapshot` 기록.
- 검증: XCUITest `testAIRAUTO1018AVideoStillRecordsAudioWithBluetoothCapableSession` 아이폰 18 통과(오디오 트랙 1개, 오디오 4.99s=영상 4.99s). 미검증: 실제 에어팟 연결 시 입력 자동 전환·위젯·에어팟 트랙 녹화(이 세션에서 에어팟 연결 불가). 아이폰 18·11 개발 서명 1.0.3(30) n27 설치. TestFlight 미업로드.

## TFREL1018B — TestFlight 1.0.3(31) 완료 (2026-10-18)
- main 7c09a1c(깊이 모니터 전·후면 사진·비디오, 비디오 LiDAR 복원, 설정 패널 정리·노출/인터벌 이동, 디노이즈 사본 중단, 인물 비율 저장·HW 조리개, 미리보기 QR, AirPods 라이브 위젯·좌우 레벨, PiP 인셋 메뉴 이동). 정상 Release archive/export 32s/upload 79s 성공→Apple VALID(빌드 ID 84970ac5-5c78-4509-9457-4ca1143becf2)→BOKKI CAM Internal 147빌드/테스터1명 IN_BETA_TESTING, ko/en-US 노트, 기존 빌드·테스터·심사 빌드 보존(API readback). 웹 화면 readback 미실행.
- 명령/증거: /private/tmp/SG2801-devlogs/TFREL1018B/(commands.txt·api-commands.jsonl·upload.log·internal-readback.json). 완료한 스크립트 재실행 금지. 미검증: 실제 AirPods 연결, PiP 메뉴 위치, 아이폰 18 최신 빌드 설치(연결 해제 상태였음).

## AIRLR1018A / PIPMENU1018A — 에어팟 라이브 위젯·좌우 레벨 / PiP 보조 메뉴 위치 (2026-10-18)
- PIPMENU1018A: PiP에서 작은(인셋) 화면의 센서 메뉴 버튼을 그 화면 오른쪽 상단으로 이동해 메인 화면 오른쪽 하단 메뉴와 겹치지 않게 함(`atTop`). 기기 확인은 미실행(사용자 확인 필요).
- AIRLR1018A: (1) 비디오에서 블루투스 마이크(AirPods)가 라이브 입력이면 위젯이 즉시 "AirPods …"(별도 ID `single.airpods.mic`, 위치·크기 설정 유지)로 교체. (2) 오디오 버퍼의 채널 수가 2일 때 좌/우 RMS를 따로 측정해 `channelDecibels`로 전달, 카드에 좌우 미터를 나란히 표시. (3) 카드에 AirPods 아이콘과 L/R 배지(채널에 신호가 있을 때 점등; 모노면 공유 상태 표시). (4) 경로 변경마다 `airpods_route_probe` 진단(채널 수, 데이터 소스, HQ 녹음 지원)을 기록해 실제 에어팟의 채널 구성을 로그로 확인.
- 검증: 기기 단위 테스트(아이폰 11 Pro) `testAIRLR1018AStereoInputReportsLeftAndRightLevels`(왼쪽만 큰 스테레오 → L>-15dB, R≤-75dB, 모노는 빈 값)·기존 미터 테스트 통과. 가짜 스테레오 카드(`-ShotGuideUITestFakeAirPodsStereo`) 화면 캡처로 아이콘·L 점등·R 소등·좌우 미터 표시 확인(아이폰 11 Pro).
- 미검증/제약: 실제 AirPods 연결 기기 검증 없음(이 세션에서 연결 불가). iOS는 AirPods 마이크를 보통 1채널(두 버드 혼합)로 제공하고 "어느 버드가 켜졌는지"를 공개 API로 알려 주지 않음 → 스테레오 입력이 올 때만 좌우 분리 표시, 모노면 "둘 다" 표시. 양쪽 귀 동시 스테레오 녹음은 route probe 로그(채널 수)로 가능 여부 확인 후 결정. 아이폰 18은 연결 해제 상태라 n26은 아이폰 11 Pro에만 설치.
- 명령/증거: NGT1016A/unit-r44.xctestrun·unit-r44-ip11.log·ip11-airpods-card2.png. 완료한 스크립트 재실행 금지.

## DPTMON1018G / VIDNR1018B — 비디오 깊이 모니터 XCUITest 실측·노이즈 가설 정정 (2026-10-18)
- XCUITest `testDPTMON1018GVideoDepthMonitorFrontAndBack`(아이폰 18, r42): 후면 비디오 LiDAR 깊이 라이브 — 1920×1080 31fps, 3840×2160 30fps, 3024×4032 29fps(깊이 240×320), 전면 TrueDepth 30fps(480×640). 영화 파일 출력(MovieFileOutput) 그대로에서 깊이가 옴 → 공유 writer 경로 불필요(DPTMON1018E 결론은 오진, 이미 제거). 비디오 LiDAR 교체를 복원(요청 포맷이 LiDAR 장치에 있을 때만, 녹화는 네이티브 경로 유지).
- 노이즈 A/B `testVIDNR1018AVideoOriginalNoiseWithMonitorOffAndOn`: 같은 장면 4K30 원본, 모니터 OFF(와이드) 평탄 영역 표준편차 1.40 vs ON(LiDAR 카메라) 1.50 → 차이 미미. LiDAR 경로는 노이즈 원인 아님.
- 정정: 앞서 보고한 "앱 원본이 애플 카메라보다 9배 노이즈"(5.93 vs 0.67)는 단일 64px 패치 표준편차가 장면 질감·톤(HLG vs SDR)·크롭 위치에 좌우돼 신뢰 불가. 시간축 노이즈 지표도 HEVC 압축에서 정적 영역 차이가 0이라 측정 불가. 현재 확인된 사실: 앱 8-bit SDR BT.709 9.9 Mbps(2160×2880 30fps) vs 애플 10-bit HLG BT.2020 22 Mbps(4K60), 앱 어두운 클립 평균 밝기 29.6 vs 애플 14.8(앱이 더 밝게 노출됨). 공정 비교는 같은 어두운 장면을 앱/애플 SDR로 촬영한 쌍이 필요.
- 디노이즈 사본 중단은 유지(DNOFF1018A). 양 기기 개발 서명 1.0.3(30) n24 설치. TestFlight 미업로드.

## DNOFF1018A / VIDNR1018A — 디노이즈 사본 중단·비디오 네이티브 경로 유지 (2026-10-18)
- 비교 측정(Mac 재현, 앱 파이프라인 동일 파라미터): 애플 기본 카메라 4K60 HLG 클립 평탄 노이즈 0.67→0.55(17%), 앱 원본(2160×2880, LiDAR 깊이 카메라+공유 writer 경로, 8-bit SDR BT.709, 9.9 Mbps) 5.93→5.44(8%), 기기 디노이즈본 6.11. 결론: 자동 디노이즈 사본 중단(`permitsAutomaticDenoiseCopy` 항상 false, 테스트 갱신). 모든 모드 원본만 저장.
- 노이즈 격차 원인 후보: (1) 깊이 모니터 ON 시 비디오가 LiDAR 깊이 카메라 + CoreImage 재인코딩 writer로 녹화됨(DPTMON1018B/E) → 되돌림: 비디오 모드는 와이드 카메라·MovieFileOutput 네이티브 경로 유지, 후면 비디오 깊이 모니터는 사유 표시("Back video records on the wide camera…"). (2) 앱은 8-bit SDR BT.709, 애플은 10-bit HLG BT.2020(별도 과제). (3) 측정이 HLG 톤커브 vs SDR이라 1:1 비교 아님. 같은 장면을 모니터 OFF 상태 앱 4K30으로 재촬영해 재측정 필요.
- 양 기기 개발 서명 1.0.3(30) n23 설치. TestFlight 미업로드. 비교 도구: scratchpad/denoise-compare.swift, vmeta.swift.

## DPTMON1018C~F·UIPAN1018A·UIMIN1018B — 깊이 모니터 후속·설정 패널 정리 (2026-10-18)
- DPTMON1018C: 비디오 콜드 스타트가 preflight 장치 경로를 타서 LiDAR 교체 규칙을 건너뛰던 문제 수정(모든 경로 뒤에 교체 적용, preflight 포맷 폐기). DPTMON1018D: 비디오 모드의 프레임 소비 드라이버가 깊이 델리게이트가 되어 화면이 보는 저장소와 달랐던 문제 → `DepthMonitorStore.shared` 공유. DPTMON1018E: AVCaptureMovieFileOutput이 붙으면 depth data output이 프레임을 전달하지 않음(기기 로그: 연결 활성인데 첫 프레임 0) → 모니터가 켜진 plain Video는 공유 video-data writer로 녹화(영화 출력 미부착). DPTMON1018F: 4K 16:9(3840×2160)는 깊이 포맷(320×180)이 목록에 있어도 프레임이 오지 않음(iOS 동작) → 3초 후 모니터에 "No depth frames at … · try 1080p or 4:3" 표시. 1080p·3024×4032는 정상(depth_frame_first high).
- DPTMOV1018B: 핀치는 히트맵만 확대(0.7~3.0배), 텍스트는 상단 EV와 같은 12pt 고정.
- UIMIN1018B: 설정 패널의 Portrait Lighting·Lighting Intensity·Background blur 상태 제거, 조명 강도는 모드 줄 인물 팝오버(조명이 Natural이 아닐 때)로 이동.
- UIPAN1018A: 설정 패널 최대 높이 300→460(가로 100→160), 타일 값 2줄 줄바꿈, 멀티카메라 3열 타일을 세로 1열로. 상단 스트립과 겹치는 항목은 노출·인터벌·인물 조명 제거로 정리 완료, 남은 항목(저장 출력·코덱·스코프·전면 조명·멀티캠 처리 옵션·모드별 항목)은 스트립에 없음.
- 검증: 아이폰 18 기기 로그(로그 리셋 후 복사) 비디오 1080p·3024×4032 depth_frame_first=high, 4K 미전달 확인. 양 기기 개발 서명 1.0.3(30) n22 설치. TestFlight 미업로드. 제약: 멀티캠 세션·시네마틱 미지원(모니터에 사유 표시).

## DPTMON1018B — 깊이 모니터 이동/크기 조절·후면 LiDAR 장치 선택 확대·불가 사유 표시 (2026-10-18)
- 모니터를 드래그로 이동, 핀치로 크기 조절(0.7~2.2배), 위치·배율은 UserDefaults(`camera.depthMonitor.x/y/scale`) 저장.
- 후면 깊이는 `builtInLiDARDepthCamera` 장치에서만 나오므로, 모니터가 켜져 있고 후면·와이드(1x) 프레이밍·단일 카메라 세션이면 사진 모드(photo·portrait)와 영상 모드(video·timeLapse·single Creator 등)에서 LiDAR 깊이 카메라를 선택(영상은 요청 포맷이 그 장치에 있을 때만). 시네마틱·공간 영상·슬로모션·파노라마·멀티캠은 제외.
- 깊이 출력이 붙지 않으면 모니터에 사유 표시(장치에 깊이 센서 없음 / 포맷·fps에 깊이 없음 / 멀티카메라 세션).
- 검증: 아이폰 18 Video 후면 3024×4032·30에서 LiDAR 240×320 29 fps 라이브(ip18-depth-video.png). 사진 모드 후면은 코드 경로만 동일(미캡처). 양 기기 개발 서명 1.0.3(30) n14 설치. TestFlight 미업로드.
- 제약: 멀티카메라 세션(Multi Camera·Multi Photo·듀얼 Creator)은 AVCaptureMultiCamSession이 depth data output을 지원하지 않아 미지원. 시네마틱은 시네마틱 포맷에 깊이 포맷이 없어 미지원(모니터에 사유 표시).

## OVLFIX1018A — 수동 포커스/화이트밸런스 슬라이더와 보조 메뉴 겹침 수정 (2026-10-18)
- 상단 스트립 아래 수동 슬라이더 행(포커스·WB, 각 44pt)이 보일 때 인물 모드 바·센서 메뉴 행·깊이 모니터를 그 높이만큼 아래로 이동. 아이폰 18 인물+수동 포커스 화면 캡처로 비겹침 확인(NGT1016A/ip18-focus-overlap.png). 양 기기 개발 서명 1.0.3(30) n11 설치.

## DPTMON1018A — 깊이 센서(LiDAR·TrueDepth) 라이브 모니터 (2026-10-18)
- 상단 스트립에 Depth monitor 토글(`shotguide.camera.depthMonitor`, 설정 `camera.depthMonitor` 저장). 켜면 단일 카메라 모든 모드에서 왼쪽 상단에 히트맵(가까움=노랑, 멂=파랑)·거리 범위(min/mid/max m)·깊이 맵 크기·품질·fps·소스("LiDAR · wide lens"/"TrueDepth · front" 등) 표시. 멀티캠 세션은 미지원(비활성).
- 발견·수정: 하드웨어 조리개 전환 후 인물 미리보기가 네이티브 전용이 되면 깊이 출력이 세션에 붙지 않아(비디오 프레임 싱크 없음) 미리보기 중 깊이 측정이 전혀 없었음. 깊이 출력 델리게이트를 orientation 드라이버로 대체 연결하고(`previewOrientationDriver`), 모니터 발행을 프레임 전달 게이트 앞으로 옮김. 마스크용 깊이 프레임 경로는 기존 게이트 유지.
- 검증: r36 XCUITest 아이폰 18 `testAPRPOR1017B…` 통과, readback `depthMonitor=high 27fps live=true`, 스크린샷 LiDAR 240×320 0.58–1.09 m 30 fps. 전면 TrueDepth·비디오 모드 표시는 코드 경로만 동일(미실행). 양 기기 개발 서명 1.0.3(30) n10 설치. TestFlight 미업로드.
- 명령/증거: /private/tmp/SG2801-devlogs/NGT1016A/(ui-r36-ip18.log·r36-attach/). 완료한 스크립트 재실행 금지.

## UIMIN1018A — 노출 모드를 EV 컨트롤로 통합·인터벌 편집기·QR 칩 탭 (2026-10-18)
- 설정 패널에서 Exposure(Auto/Manual) 메뉴와 수동 ISO/셔터 블록, Interval 타일 삭제. 상단 EV 컨트롤 팝오버에 Auto/Manual 세그먼트, Manual일 때 ISO 슬라이더·셔터 메뉴, Auto일 때 보정 슬라이더. 센서 메뉴 Interval 페이지는 토글 + 1~60 s 슬라이더 + 숫자 입력(Set)으로 교체, "30fps playback · no audio" 문구 제거(안내: 무음 30fps 클립). 값 적용은 드래그 종료·Set 시점(세션 재구성 비용).
- QRLIVE1018B: 미리보기 QR 칩이 탭-초점 제스처에 가려 눌리지 않던 문제를 컨트롤 레이어로 이동해 수정, `live_qr_open_requested/result` 진단 추가.
- 검증: r32 XCUITest 아이폰 18 `testUIMIN1018AIntervalEditorInSensorMenu` 통과, r30 `testPOPUNI1001TopPopoversFitContentAndApplySelections`(EV 팝오버에 모드 피커 확인)·`testAPRPOR1017B…` 통과. `testALLTMP0001VideoFramingAndIntervalMenu`는 가로 프레이밍 기대(뷰포트가 세로여야 함)가 앱 동작(뷰포트가 가로 저장 영역에 맞춤)과 어긋나 인터벌 전 단계에서 실패 — 다른 세션이 오늘 추가한 기대값으로 보여 미수정. 양 기기 개발 서명 1.0.3(30) n9 설치. TestFlight 미업로드.
- 조사: 인물 모드 진입은 통상 0.6~0.8 s(세션 구성 0.6~0.74 s, 깊이 출력+LiDAR 전환)이며 콜드 런치 복구 직후에만 2.7~2.9 s(finish_startup 1.8~2.1 s). 영상 2개 저장은 Video 모드의 자동 디노이즈 사본(`automatic_denoise_copy=true`, CameraDenoisedVideoProcessor)으로 원본+디노이즈본이 저장되는 설계.
- 명령/증거: /private/tmp/SG2801-devlogs/NGT1016A/(ui-r30-ip18.log·ui-r32-ip18.log). 완료한 스크립트 재실행 금지.

## QRLIVE1018A / APRPOR1018A / CLDSTR1018A — 미리보기 QR·인물 비율 설정 존중·영어 UI·콜드 런치 보강 (2026-10-18)
- QRLIVE1018A: QR 인식을 앨범에서 제거하고 사진 모드 미리보기에서 인식(AVCaptureMetadataOutput .qr, 시네마틱 모니터가 QR 문자열 스트림 전달). 미리보기 하단 칩 "Open QR Link"(단일 링크는 바로 열기, 복수는 목록 시트). 앨범의 QR 모델·뷰·관련 단위 테스트 삭제, 스캐너 테스트 3건 유지. 기기 로그 `live_qr_metadata_configured` qr_available=true(photo·portrait, 아이폰 18). 실제 QR 인식은 기기에서 QR을 비춰 확인 필요(미실행).
- APRPOR1018A: 인물 모드는 선택한 비율(4:3·1:1·16:9)대로 미리보기·저장. 정사각 0.5x 소스+4:3은 4:3 크롭, 1:1 설정이면 정사각 그대로. 사용자 보고(1:1 설정에 3024×4032 저장) 수정. 메타데이터 `shotguidePortraitAspectCrop`.
- 영어 UI: Localizable.xcstrings의 ko 번역 344건 + CameraUI 2건 제거(메뉴 이름 영어 통일).
- CLDSTR1018A: 사용자 build 30 로그(02:35Z) 콜드 런치에서 기기 검색 결과가 비어 "No camera is available"→리셋→재시작. 검색이 비면 0.25s 간격 최대 4회 재시도(`device_discovery_retried`).
- 검증: r28 XCUITest 아이폰 18 2/2(r27: 아이폰 18 2/2, 아이폰 11 2/2). 기기 로그로 1x 탭→LiDAR 선택·HW 활성(f/1.67, 2.80) 확인. 양 기기 개발 서명 1.0.3(30) n7 설치. TestFlight 미업로드.
- 명령/증거: /private/tmp/SG2801-devlogs/NGT1016A/(ui-r27-ip18.log·ui-r27-ip11.log·ui-r28-ip18.log), ~/…/ShotGuideLogs/ShotGuideLogs-20261018-120217.jsonl. 완료한 스크립트 재실행 금지.

## TFREL1018A — TestFlight 1.0.3(30) 완료 (2026-10-18)
- main 9378e0d(APRPOR1017B/C: 인물 조리개 단일 컨트롤·HW 실시간 구동·스톱 편집·f/16 경로 유지·0.5x 4:3, LiDAR 깊이 카메라 우선, Creator 프롬프트 꾹 눌러 편집, 앨범 첫 이미지). 정상 Release archive/export 36s/upload 86s 성공→Apple VALID(빌드 ID b2d7fc2a-e2a3-4a8a-892c-5835512c6237)→BOKKI CAM Internal 146빌드/테스터1명 IN_BETA_TESTING, ko/en-US 노트, 기존 빌드·테스터·심사 빌드 보존(API readback). 웹 화면 readback 미실행.
- 명령/증거: /private/tmp/SG2801-devlogs/TFREL1018A/(commands.txt·api-commands.jsonl·upload.log·internal-readback.json). 완료한 스크립트 재실행 금지. 실기기에는 같은 소스의 개발 서명 1.0.3(29) n6가 설치돼 있음(빌드 번호만 다름).

## APRPOR1017C — 인물 하드웨어 조리개 실시간 적용·f/16 검은 화면·스텝 편집 (2026-10-18)
- 원인(아이폰 18 기기 로그 camera-latest.jsonl 16:53Z): Creator의 0.5x 렌즈가 인물 모드로 이어져 소프트웨어 블러 경로였고, f/16에서 `effectiveApertureFNumber`가 nil이 되어 미리보기 전달 경로(소프트웨어 프레임→네이티브)가 전환되며 약 5초 검은 화면, 이후 블러 미복귀. 인물 칩 변경은 렌즈에 실시간 적용되지 않았고(세션 재구성 때만), 하드웨어 조리개 위에 소프트웨어 블러가 겹쳤음.
- 수정: f/16도 값 유지(블러 0)로 경로 전환 제거; 가변 조리개 지원 시 인물 소프트웨어 블러(미리보기·촬영·지연 처리) 비활성; 인물 블러 값 변경을 `setHardwareAperture`로 실시간 적용; 편집기가 렌즈 추천 스톱(4개) 단위로 이동·스냅; 아이리스 아이콘 로그 스케일. 메타데이터 `portraitApertureSource`=lens|software 추가.
- 검증: CameraQualityKit PortraitEffectsRendererTests 12/12, ApertureControlScaleTests 4/4(호스트). XCUITest `testAPRPOR1017B…`·`testPORTRA1003…` r24: 아이폰 18 2/2(2회차; 1회차는 설정 패널 5초 대기 초과 플레이크), 아이폰 11 2/2(2회차; 1회차는 초기 idle 45초 초과 플레이크). 아이폰 18 readback chip=f/2.80 hardwareBadge=true, 아이폰 11 false. 양 기기 개발 서명 1.0.3(29) n6 설치.
- 미확인: 슬라이더 조작 중 실제 보케 변화·렌즈 readback(hardware_aperture_applied mode=portrait)은 사용자 확인 필요. 0.5x(소프트웨어 경로) 블러 토글 on/off 시 경로 전환 지연은 남아 있음. TestFlight 미업로드.
- 명령/증거: /private/tmp/SG2801-devlogs/NGT1016A/(ui-r24.xctestrun·ui-r24*-ip18.log·ui-r24*-ip11.log·r24b-*-attach/·ip18-lib/ShotGuide/Diagnostics/camera-latest.jsonl). 완료한 스크립트 재실행 금지.

## APRPOR1017B — 인물 조리개 단일화·HW 구동·0.5배 4:3 실기기 검증 (2026-10-18)
- main eb6215f+92ea3fc. XCUITest `testAPRPOR1017BPortraitSingleApertureControlAndFourByThreeHalfX`·`testPORTRA1003PortraitControlsAndPhotoIsolation` 아이폰 18 Pro Max(r22) 2/2 통과, 아이폰 11 Pro(r22) 2/2 통과. `testCreatorOverlayPromptPressAndHoldMovesAndResizes` 아이폰 18(r21) 통과. 아이폰 18 readback: chip=f/2.80 hardwareBadge=true(LiDAR 깊이 카메라 선택, 1x 출력 4284×5712), 0.5x 뷰포트 1x와 동일 3:4.
- 양 기기에 같은 소스의 개발 서명 Release(1.0.3(29), NGT1016A n5) 설치. 미확인: 0.5배 저장 사진의 4:3 크롭 결과, HW 조리개 변경 시 실제 렌즈 readback(hardware_aperture_applied 로그), 0.5배 상태 라벨 '4284×5712' 표기 정확성.
- 명령/증거: /private/tmp/SG2801-devlogs/NGT1016A/(ui-r22.xctestrun·ui-r22-ip18.log·ui-r22-ip11.log·ui-r21-ip18.log·r21-attach/). 완료한 스크립트 재실행 금지.

## TFREL1017B — TestFlight 1.0.3(29) 완료 (2026-10-17)
- main d53cf23(인물 모드 동률 포맷 중 가변 조리개 우선+선택 진단, Creator 오버레이 프롬프트 꾹 눌러 이동·크기 조절(위치 메뉴 삭제), Creator 분리 모드 전체 프레임 프리뷰, 앨범 첫 이미지 즉시 표시+로딩 진단, 테스트 인자 역할 override). 정상 Release archive 179s/export 34s/upload 성공(Delivery d041514d-f55e-48ac-b767-cf85be5d3b0d)→Apple VALID→BOKKI CAM Internal 145빌드/테스터1명 IN_BETA_TESTING, ko/en-US 노트, 기존 빌드·테스터·심사 빌드(26) 보존(API readback). 웹 화면 readback 미실행.
- 아이폰 18 Pro Max에 같은 소스의 개발 서명 Release(1.0.3(29), NGT1016A n4) 설치. 인물 모드 HW 조리개 표시·Creator 프롬프트 이동·앨범 로딩 실사용 검증은 미실행(iCloud 로그 photo_format_aperture_selection 확인 필요).
- 명령/증거: /private/tmp/SG2801-devlogs/TFREL1017B/(commands.txt·api-commands.jsonl·upload.log·internal-readback.json), NGT1016A/install-ip18-n4.log. 완료한 스크립트 재실행 금지.

## TFREL1017A — TestFlight 1.0.3(28) 완료 (2026-10-17)
- main e558e6f(네이티브 4:3 영상, 앱 합성 HUD 멀티카메라, 멀티포토 초점 우선, UI 다듬기). 정상 Release archive 417s/export/upload 성공→Apple VALID(빌드 ID cd5c9baf-b9c2-46aa-a4cc-7e0e55c0b357)→BOKKI CAM Internal 144빌드/테스터1명 IN_BETA_TESTING, ko/en-US 노트, 기존 빌드·테스터·심사 빌드(26) 보존. 웹 그룹 Builds 목록에 28 '테스트 중', 테스터 화면 노출 확인(테스터 기기는 27 설치 상태).
- 명령/증거: /private/tmp/SG2801-devlogs/TFREL1017A/(commands.txt·api-commands.jsonl·internal-readback.json). 완료한 스크립트 재실행 금지. 아이폰18 설치·실사용 검증과 TestFlight-client 설치는 미실행.

## TFREL1015D — TestFlight1.0.3(27) 완료 (2026-10-15)
- main6468ba9의 Creator/EIS 수정 및 승인정리 포함. 정상Release archive/export/upload→Apple VALID→BOKKI CAM Internal143빌드/테스터1명 API·실제 웹 확인. 심사26유지.
- 명령/증거는 /private/tmp/SG2801-devlogs/TFREL1015D/commands.txt·api-commands.jsonl·verification files. 완료한 일회성 release/poll/finish 스크립트를 재실행하지 않습니다. UI 미수락은 temp.md에 남깁니다.

## TFDOC1015A — 2026-10-15 현재 변경·검증·배포 준비 정리
- 배포 대상: BOKKI CAM 1.0.3(24). build23 이후 로컬 변경을 main에 반영하고 새 TestFlight 빌드로 올립니다. 기존 심사 선택은 이번 요청에서 변경하지 않습니다.
- 구현 반영: 애플 사진 앱 스타일 앨범(썸네일·그리드·정보/읽기 전용), 미리보기 노란 외곽선 제거·배율 간격, HUD와 같은 단계/비율의 마이크 위젯. 옴니는 NR 호출을 주석 보존·비활성화하고 모든 유효 입력의 시간 정렬/단일 믹스만 활성화했습니다. 자이로 이동 보정은 비활성화하되 손 아이콘과 하드웨어 EIS On/Off·roll leveling은 유지했습니다.
- 촬영/저장: 시작·종료/취소 우선·마감 중 재촬영 1회 예약·썸네일 대기 분리·writer callback deadline/복구 파일 참조 보존. 새 LUT 촬영은 최종 처리본만 Photos에 공개하며 로컬 원본/기존 저널은 보존합니다. composition이 있으면 합성 최종본만 공개하고 정상 최종본 큐 표시는 12초 유예합니다. PIP+HUD 촬영은 ReplayKit 화면 캡처 경로와 촬영 후 preview 선택 복원을 적용했습니다.
- 리뷰 적용: 보호된 큐 reorder, Photos/장치 ID 진단 redaction, 마이크 pane bounds, 분석 worker 1 + latest pending 1, 비활성 상태 자동 retry 중지, 영상 버퍼 byte/frame 상한과 필수 audio/append 실패 전달·복구 bytes 보존, ReplayKit 촬영별 delegate/중단 복구 inbox·Apple 복구 미리보기 UI를 반영했습니다.
- 유효 검증 재사용: RVWAP host60 PASS/0FAIL(실제 H264/AAC writer fixtures 포함), Release acceptance r4/native·UI 컴파일 및 normal r3 archive/서명 PASS. 현재 610 source SHA 동일 확인 후 버전 metadata만 23→24 변경했습니다. ALLPD Python25 PASS 및 source boundary 증거도 별도 보존하며 full dependency graph CLI/실기기 수락과 구분합니다.
- 미완료: 이번 최신 소스의 native/UI 실제 기기 실행·Photos 저장본/첫 프레임/시작·마감 지연·메모리/CPU/GPU/발열·75분 A/B 성능·실제 ReplayKit 중단/복구 저장. 물리 회전/초점/흔들림/육성/GPS는 사용자의 자동 검사 우선 결정에 따라 대기합니다. 화면 정지+오디오 지속 증상은 실제 사용자 영상의 원인 미확정입니다.
- 기기 상태 이력: 양 기기 작업 없음 확인은 받았습니다. DVREV r1은 Wi-Fi에서 preferences copy90초 timeout으로 설치 전 중단했습니다. 이후 18 wired/connected 확인, r2는 공용 foreign lock 대기 중 중단·owned process0/started marker 없음. 설치·촬영·기존 큐/Photos 변경0. 11은 USB 연결 대기이며 이전 완료 ID를 재실행하거나 자료를 초기화하지 않습니다.
- 근거: /private/tmp/SG2801-devlogs/TFDOC1015A/commands.txt·validation-reuse.json·배포 readback. 구현/기기 원문 근거: RVWAP1015A·ALLPD1015A·DVREV1015A·RECSP1015A·MICWZ1015A·STBOF1015A·OMNMX1015A·PRVZM1015A·ALBUI1014A artifact. temp.md는 기존 Git ignore를 유지하는 로컬 미완료 기록입니다.
- 현재 배포 상태: 소스 `096f078` main push/clean, build24 archive·export·upload 성공, Apple VALID·접수 ID/빌드 ID `902f78f8-b2dc-4fe5-8f43-8c6ef4564265` 일치, BOKKI CAM Internal 140빌드/테스터1명 IN_BETA_TESTING·기존 구성/심사21 보존 PASS. 새로고침에서 브라우저 세션이 만료돼 TFINT82901의 실제 빌드·테스터 화면 readback은 로그인 대기이며 전체 완료로 보고하지 않습니다. /private/tmp/SG2801-devlogs/TFDOC1015A/verification-api-ready.json 및 docs/app-store/TFDOC1015A/verification.json 참조.
- 배포 진행: main commit/push·clean 확인 후 정상 Release archive/export/upload 및 Apple VALID·BOKKI CAM Internal 그룹/테스터 화면 검증을 수행합니다. 이 문단은 최종 근거로 갱신합니다.

## ALLPD1015A — 전체 미완료 실행 현재 기준 (2026-10-15)
- 실행: `/private/tmp/SG2801-devlogs/ALLPD1015A/commands.txt`; 현재 결과는 execution-results-current.md/verification-r2.json, 226-ID base와slash aliases supplementary inventory. 완료helper는재실행시새label을사용합니다.
- host actualsource subset44PASS/Python25PASS/staticboundaryPASS. fullSwiftPMgraphdownload미완료와cachedXcodegraph컴파일은구분합니다. 정상Release2+acceptance4:608source drift0/서명PASS. 정상앱에는test instrumentation/XCTest가없습니다.
- prepared-device-plans-r4.json/native-r4.xctestrun/ui-r4.xctestrun은미실행. 새작업/잠금/피사체확인→sourceSHA/현재sealedapp확인→preferences+mode settings+jobs/Photos before/after 기준→직렬native/UI→보존검증→normal-r2복원 순서를따릅니다. device proof없으면temp ID제거금지. 장시간benchmark는별도계획/시간제한을사용합니다.
- NoPreferencePersistence가microphone 위치/크기도메모리에서격리합니다. UI runner TCC가아닌app-ownedpermissionReadback을읽고, 권한허용후route실패는skip하지않습니다. 실제프로덕션저장값은Snapshot으로독립비교하며test UI상태복구를실제영구설정수락으로과장하지않습니다.

## RECSP1015A — 녹화 입력·마감·재촬영
- 명령/산출물: `/private/tmp/SG2801-devlogs/RECSP1015A/commands.txt`. Host는 실제 CameraCore 입력/deadline source 및 CameraHardwareKit writer owner를 symlink하며, controlled missing/late callback와 실제 64×64 MOV writer를 분리 검사합니다. 공용 build/test lock을 직렬 사용하고 정상 Release는 고정 DerivedData·jobs2·instrumentation OFF입니다.
- 실기기 기준: 두 아이폰의 지원 녹화 모드별 시작/종료/즉시 재촬영, 시작 중 취소, 마감 중 1회 재촬영 예약, 앱 비활성화와 오류 후 preview 복구, PIP/HUD/LUT/옴니/일반 입력, native 저장본의 영상·음성·선택 품질/효과·Photos 식별자 확인. 촬영 전 사용자 설정/앨범/기존 큐 baseline, 검증 후 보존 readback을 확보합니다.
- 지연 측정: capture_pressed/recording_start_requested → recording_start_committed(입장), 실제 첫 기록 프레임/PTS(녹화), recording_stop_requested → recording_capture_rearmed(다음 촬영 가능), Photos 실제 transaction 완료를 각각 구분합니다. 입장 완료만으로 첫 프레임 녹화·앨범 저장 완료를 주장하지 않습니다.
- 최종 보완본 r5 host 12개/3 suite PASS. 직전 r4 실제 writer 포함 정상 Release688.853초/601 source drift0/strict 서명 PASS. 썸네일 분리/WAV 복구 보완 뒤 r5 정상 Release227.877초/601 source drift0/strict signature PASS. verification.json 및 normal-release-r5-sealed/ShotGuide.app 기준으로 재사용합니다. 아이폰18 로그는 이전 build20/10월11일 녹화, 아이폰11 복사는 연결 오류로 최신 증상 재현/속도/실기기 UI 수락은 대기입니다. 현재 사용자 작업 확인 전 device mutation script를 예약하지 않습니다.

## MICWZ1015A — 마이크 위젯 크기·비율
- 실행 명령: `/private/tmp/SG2801-devlogs/MICWZ1015A/commands.txt`. 실제 CameraUI 원본과 기존 HUD 테스트를 symlink한 host에서 크기 단계·비율·저장키·경계·혼합 크기 dock 간격을 검사합니다.
- 재현/실기기 수락 기준: 위젯 편집 → 노란 핸들/핀치로 Size 0~21 조절 → 가로·세로 균등 배율 → 편집 종료 후 크기 유지 → 세로/가로 전환 → 여러 마이크 카드의 간격과 메뉴 확인. 기존 위치/scale key 및 오디오 입력은 보존합니다.
- 최종 r2 host 9개·정상 Release 372.360초/595 source drift0/strict 서명 통과. verification.json 및 normal-release-r2-sealed/ShotGuide.app을 기준으로 재사용합니다. 이전 중단 실기기 검사는 자동 재개하지 않았으며 install/launch/UI 수락은 0입니다.

## STBOF1015A — 자이로 비활성·EIS On/Off
- 최종사용자범위는gyro만비활성,손아이콘/HW EIS/설정/roll유지. `/private/tmp/SG2801-devlogs/STBOF1015A/commands.txt`에실행명령을남깁니다.
- `swift test --package-path /private/tmp/SG2801-devlogs/STBOF1015A/host --build-system native --jobs 2`는실제Core/VideoModes source·기존test symlink를사용합니다. 최종원본SHA는host-sources-r2.json(HorizonLockAlgorithm원본추가). 원본gyro알고리즘테스트PASS가앱gyro활성이라는뜻은아닙니다.
- 새native픽셀회귀: `ShotGuideTests/HorizonLockTests/testSTBOF1015AGyroRequestCannotShiftCoreImageOrMetalFrames`; 요청true/effectivefalse·rotationrate입력시에도visiblepixels동일/roll유지. 실기기실행전새idle/잠금해제·보존gate가필요하며이전중단검사는자동재개하지않습니다.
- 정상Release는고정DerivedData·ownerlock·jobs2/source drift/서명/XCTest0검사. 일회성verify-build-r1/r2·wait-verify-r1/r2완료후재실행하지말고새label을사용합니다.

## OMNMX1015A — 옴니 NR 비활성·동기화 믹스 검증
- 실행명령: `/private/tmp/SG2801-devlogs/OMNMX1015A/commands.txt`.
- 호스트 실제패키지source/test symlink: `swift test --package-path /private/tmp/SG2801-devlogs/OMNMX1015A/host --build-system native --jobs 2`. subset SHA는host-r2-sources.json. 보존NR알고리즘테스트와활성sync-all믹스테스트는구분.
- Release비교: `swift run --package-path /private/tmp/SG2801-devlogs/OMNMX1015A/host --build-system native --jobs 2 -c release MixBenchmark`;Mac호스트측정만.
- 검증용/정상앱은고정DerivedData·ownerlock·jobs2·전체source drift검사·서명검사. 정상앱에는acceptance instrumentation/XCTest가없어야함.
- 기기native검사는fresh idle·unlock·설정/큐/파일stable snapshot후격리된테스트만. 사용자앨범/기존큐를자동재개하는일반launch는수락에포함하지않음. 실제마이크육성/주변소음청감은별도수락이며syntheticPCM영화검사로통과처리하지않음.
- 일회성pipeline-r1/r2는완료후재실행하지않고새label사용. 과거iCloud14/내부로그20과새검사23로그구분.

## PRVZM1015A — 미리보기 외곽선 제거·배율 겹침 수정 / 아이폰18 설치 (2026-10-15)
- 원인: single preview의전체canvasaspect-fit 하단과별도offset zoomrail이독립배치되어4:3화면에서교차했습니다. zoomrail을6pt 아래로옮기고동일SensorPreviewMenuLayout좌표계의실제rail CGRect.minY를source GeometryProxy원점으로변환해preview하단에8pt여유를확보했습니다.
- 새CameraUI순수geometry는원래fit크기를유지해overlap만상향이동하고세로공간자체가부족할때만동일ratio로재fit합니다. 저장raster/해상도/FPS/카메라설정은변경하지않습니다. Creator의기존전체배경계약은유지합니다. single/portrait/RAW/LivePhoto/PhotoHorizon/multicam saved-area Rectangle5개의yellowstroke만clear fill로바꿔AXbounds/출력치와mask는유지,중앙focus/level/HUD편집선은보존했습니다.
- host실제source/test body SHA동일한독립package에서5PASS/0FAIL. Full sensor375×812,portrait/landscape4canvas×5ratio,safeorigin,9:16공간부족,stale/unmeasured rail 사례를검사했습니다. 최초CoreGraphics명시import누락컴파일오류를수정하고r2에서통과했습니다. SwiftPM native build-system deprecated warning은기록했습니다.
- 정상Release archive343.129초/591source drift0·strict signature/XCTest0/acceptance macro off·testabilityNO PASS. 앱에기존ALBUI1014A앨범UI변경도포함됩니다. 새source가추가되어이전ALBUI sealed acceptance/plan은전체current source검사에서막히며후속native/UI검사는current source로새build/plan이필요합니다.
- fresh11 CoreDevice lockState45초timeout→설치/실행0.18조회 unlocked·앱/캡처확장0을확인하고설치직전다시process0·prefs/mode/Support/tmp baseline과3초stability를확인했습니다.18설치4.892초/1.0.3(23) readback PASS,prefs/mode bytes동일·기존support/tmp size/mtime·추가/변경/삭제0. 일반실행은기존큐자동재개와분리해미수행,실제화면/터치/PreviewFrame비교는미수행입니다.
- 명령/근거: `/private/tmp/SG2801-devlogs/PRVZM1015A/commands.txt`·verification.json·host-tests-r1/r2.log·host-source-r2.json·normal-release-r1-result/source/log·normal-app-r1.json·18-install-r1-verification.json·각snapshot/기기조회입니다. 정상앱 normal-release-r1-sealed/ShotGuide.app, archive BOKKI-CAM-Preview-1.0.3-23.xcarchive. 예약된device mutation없음,기존앨범/큐미완료temp는유지합니다.
- commit/push/TestFlight/심사변경·새simulator/runtime0. 현재수정본은로컬개발용23이며기존TestFlight23과소스가다릅니다. 이ID는11/18화면수락전temp에서지우지않습니다.

## ALBUI1014A — 애플 사진 앱 스타일 앨범 UI 구현·컴파일 / 실기기 수락 대기 (2026-10-14)
- 현재worktree의신규앨범UI는미커밋이며기존TestFlight23과다릅니다. 날짜/시간·원형back/picker헤더,선택표시·자동센터링하는lazy썸네일strip,전체사진그리드(영상길이),읽기전용정보패널을추가했습니다. 사진tap으로controls표시를전환하며영상의native controls를보존했습니다.
- 원본aspectFit와기존최근Cine처리본identity추적/페이지3개한정/prefetch/local-first·iCloud명시동의·QR·권한거부독립시스템picker를유지합니다. grid/info중영상은pause/비활성화하고thumbnail은current/fast/local-only≤512px이며재요청/화면이탈generation·cancel로늦은다른asset콜백을배제합니다. 새Photos 쓰기/삭제·처리큐 기능은추가하지않았습니다.
- 컴파일: Release native/test build r2 327.240초(589source drift0),touch UI test compile r3 194.054초(589 drift0),normal developer Release archive r4 350.116초(589 drift0),strict signature/XCTest0/acceptance macro off·testabilityNO PASS. r2이후차이는새UItest한파일뿐이며앱/native testsource는동일합니다. 공용foreign lock대기는소유자변경/삭제없이기다렸고동시build/test/install0입니다.
- 새자동검사: local-only/current·cloud미재시도,asset교체late callback무시,disappear image release/callback취소3건;실제라이브러리preview/grid/info읽기전용snapshot1건;grid/info/선택/닫기실터치1건을작성·컴파일했습니다. 실행0이므로PASS로보고하지않습니다. 기존loader/cinematic/paging runtime도이번에는재실행0입니다.
- fresh기기조회:11 잠금/passcodeRequired true·실행중main1;18 CoreDevice4016. 두기기연결/잠금해제/현재작업없음질문을제출했고미답변으로설치·재실행·설정/큐/앨범쓰기0을유지했습니다. native/UI plan준비만했고queued device mutation script0입니다. normal앱이준비됐지만일반실행은기존큐자동재개와분리합니다.
- 명령/근거: `/private/tmp/SG2801-devlogs/ALBUI1014A/commands.txt`·verification.json·각build-result/source/log·prepared-plans.json·11/18-precheck*.json/log. 정상앱normal-release-r4-sealed/ShotGuide.app·normal-app-r4.json,archive BOKKI-CAM-Album-1.0.3-23.xcarchive,검사용release-acceptance-r3-sealed/ShotGuide.app·ui-runner-r3/ShotGuideUITests-Runner.app를보존합니다.
- 재개는fresh사용자작업없음확인을device-work-confirmation.json에기록하고run-device-stage.py의11/18 native→ui를한건씩실행합니다. 각단계fresh lock/baseline/stability/서명·source→test→보존readback→normal app restore를수행합니다. XCTest암호안내는사용자직접입력이필요하며수집/우회금지. 완료한build label은재실행하지않고실패/중단시새label로helper를복사합니다. temp ID는실기기수락전유지합니다.
- 디자인참고: https://support.apple.com/guide/iphone/view-photos-and-videos-iph3d267610/ios . commit/push/TestFlight/심사변경·새simulator/runtime0입니다.

## TFMAIN1014 — main 반영·양 아이폰 설치·TestFlight1.0.3(23) 완료 (2026-10-14)
- 승인된 녹화/처리 개선·리팩토링과 build23을 main 소스commit `5ec1fd716bae0fa7e3b4172303fdb749a6f81e37`으로push했습니다. 대기기록0215957 이후 이번완료증거만 추가push하며 최종main/remoteSHA·clean은artifact final-git-complete.json을 기준으로 합니다.
- 사용자 두기기 작업없음/ASC로그인완료 확인 후 fresh lock·설정/기존파일baseline·설치직전stability 비교·archive source/signature/profile 확인을 수행했습니다.11 설치4.603초/18 설치1.953초 exit0, 양기기 BOKKI CAM1.0.3(23) readback PASS입니다.
- 양기기 prefs/mode-settings 원문SHA 동일.11 support1219/tmp440,18 support1206/tmp619 기존파일 size/mtime 동일·추가변경삭제0. 앱제거/초기화/큐삭제/촬영0. 설치후실행중main app각0이며기존큐자동재개보호로ordinary launch를하지않았습니다. 설치수락을기능검사통과로확대하지않습니다.
- r15b source587 SHA일치 확인후build번호만 변경, native23PASS/7local+2Photos영상decode/126mode-lens/54fresh preview 근거재사용. Release archive137.424초/export32.013초/upload75.643초 성공·배포입력537 drift0·메인/두확장 서명/버전/dSYM·HealthKit없음/Notice PASS. 최초helper의Capture Extensions경로누락을수정한검증으로성공archive를재사용,업로드1회. normal acceptance macro off/XCTest0.
- AppleVALID·upload접수/buildID `c9143d44-b250-46e3-b73a-b57f4d77d950` 일치. BOKKI CAM Internal139빌드/1테스터 IN_BETA_TESTING, ko/en-US 안내등록·기존138빌드/테스터ID/그룹속성/심사선택21 보존.
- 웹로그인복구 후실제그룹23 “테스트 중”·139빌드/1테스터·테스터화면의23설치표시를확인했습니다. 테스터설치표시는기능검사를대신하지않습니다. 기본viewport폭0으로첫캡처실패/좁은fullpage가있어임시1200×900에서readable증거를저장하고viewport를reset했습니다. 테스터연락처원문은artifact에만보존합니다.
- 명령/근거: `/private/tmp/SG2801-devlogs/TFMAIN1014/commands.txt`·api-commands.jsonl·verification.json·web-readback.json·11/18-delivery-result.json·final-git-complete.json. 요약정본 `docs/app-store/TFMAIN1014/verification.json`.
- 산출물: 같은root `BOKKI-CAM-1.0.3-23.xcarchive`, `export/BOKKI CAM.ipa`, `internal-builds-readable.jpg`, `internal-testers-readable.jpg`. 완료upload/group/install helper재실행금지. 별도 OISAU/IP11/RFTOP/ordinary startup·전체UI·latency 미완료는유지하고TFMAIN1014만temp에서제거합니다.

## OISAU1014A 아이폰11 자동 검증 재개 (2026-10-14)

- 일반r15b Release 최종설치/strict signature/version1.0.3(22)/기존prefs·mode·파일보존/실행중app0 PASS. acceptance14 native23/로컬7영상을검사했고actual Photos10초일반·Horizon2사본30FPS/PTS0/audio1/full decode PASS. mode126/fresh54/burst9 PASS,median1851.854ms 목표미달. ordinary startup은기존큐자동재개보호로미수행.
- 새UI는사용자가XCTest/Enable UI Automation 안내에기기암호를직접완료해야재개가능. r10d/core·r11/smoke0실행. fresh 현재작업/설정·파일기준을확인하고acceptance14 임시설치후 `python3 /private/tmp/SG2801-devlogs/OISAU1014A/run-ui-r14.py <새label> <testMethod...>` 사용. runner12 UI source동일;normal15b는fixture가없어대체사용금지.
- 먼저smoke1건으로환경복구를확인한뒤FPS/LUT5/HUD/지원메뉴행렬순차검사. NoPreferencePersistence/IsolatePendingWork 필수,queue삭제/기존queue순서변경fixture금지. demo touch routing/restricted capture-disabled UX는실제카메라동작과분리.
- 끝나면일반복귀앱 /private/tmp/SG2801-devlogs/IP11V1013A/release-delivery-r15b-sealed/ShotGuide.app의current SHA·idle·보존을확인후재설치. 완료한restore-normal-final-r15b.py를그대로재실행하지말고새label/새baseline을준비합니다. build/install만으로ordinary startup/기능통과처리금지.
- 실기기RPC가timeout되면앱을재시작하지않고읽기전용결과부터회수. 이번standard는재귀목록3회실패후monitor만취소했고나중에no-recurse+baseline차분으로새run을식별해completed 결과회수했습니다. 기본complete label/로그·mutation helper를덮어쓰거나재실행하지않습니다.
- 정본명령 OISAU1014A/commands.txt·IP11V1013A/commands.txt,진행/범위progress.json·coverage-status.json/test.md. 대상11만,수동조작/18/simulator/Git/외부배포제외. 공용owner-aware lock/고정DD/jobs2 유지.

## TFBLD1013A TestFlight22 내부 배포 완료 (2026-10-13)

- 실행·결과: `/private/tmp/SG2801-devlogs/TFBLD1013A/commands.txt`, `api-commands.jsonl`, `verification.json`, `test.md` TFBLD1013A 및 `docs/app-store/TFBLD1013A/verification.json`을 기준으로 합니다. 완료 helper는 재실행하지 않습니다.
- 공유 owner lock/고정 DerivedData/jobs2, Release archive174.825초/export32.379초/upload71.851초, 배포 입력536 drift0·메인/두 확장 서명/버전/dSYM PASS. capture 확장 경로는 `Extensions/`, Controls는 `PlugIns/`이며 둘 다 검사합니다. 최초 helper 경로 오류 후 성공 archive를 재사용했습니다.
- 1.0.3(22) `VALID`/`IN_BETA_TESTING`, 동일 내부 그룹138빌드/1테스터와 실제 웹의22 “테스트 중”·테스터 화면 PASS. 한국어/영어 테스트 안내 등록, 기존 빌드/테스터/그룹 속성·심사21 보존. 실제 기기 설치/기능검사는 수행하지 않았습니다.
- 산출물: `BOKKI-CAM-1.0.3-22.xcarchive`, `export/BOKKI CAM.ipa`, `internal-builds-final.jpg`, `internal-testers-final.jpg`. 비밀값과 테스터 연락처 원문은 Git 문서에 넣지 않습니다. RFTOP의 실기기 대기는 계속 유지합니다.

## RFTOP1013A 코드 리팩토링 상위 10개 검증 (2026-10-13)

- 결과: 호스트 정책 17 PASS, iOS Debug build-for-testing r3 PASS, strict codesign PASS. render 7개 body SHA/타입54/Omni field58 유지; 프로젝트 설정/버전/외부 의존 변경 없음. 실기기 테스트 실행/설치 0: 11 잠금, 18 미연결.
- 호스트: `swift test --package-path /private/tmp/SG2801-devlogs/RFTOP1013A/host --jobs 2`. 실제 source symlink + `ShotGuideTests/ProcessingStateRefactorTests.swift`를 함께 사용합니다.
- native: `python3 /private/tmp/SG2801-devlogs/RFTOP1013A/build.py <새-label>`는 `/tmp/.taption-build.lock`을 소유한 실행만 고정 DerivedData에서 jobs2로 build-for-testing하며 소스 hash drift를 확인합니다. 다른 owner lock은 해제하지 않습니다.
- 실기기 재개: fresh unlock/idle와 사용자 진행 작업을 확인한 뒤 선호 설정·기존 queue/미디어를 보존하고 대상 테스트만 실행합니다. r3은 일반 Debug 빌드이므로 기존 큐를 막는 test isolation flags의 실제 지원 여부를 확인하고 검사 준비를 해야 합니다. 설치/컴파일만으로 renderer·저장본 통과 처리하지 않습니다.
- 근거: `/private/tmp/SG2801-devlogs/RFTOP1013A/commands.txt`, `verification.json`, `host-test.log`, `build-r3.log`, `build-product.json`; 전체 수락·제한은 test.md RFTOP1013A. 기존 성공 산출물/로그를 덮어쓰지 않습니다.

## TFREL1012A main·TestFlight21·심사 교체 완료 (2026-10-12)

- 실제 명령은 `/private/tmp/SG2801-devlogs/TFREL1012A/commands.txt`·`api-commands.jsonl`, 결과는 `test.md` TFREL1012A 및 `docs/app-store/TFREL1012A/verification.json`에 있습니다. 완료된 mutation helper는 재실행하지 않습니다.
- 실행 순서: `asc.py`/`store-snapshot.py before`→source SHA·build21 변경→main commit/push→`release-pipeline.py`의 archive/export/upload→`poll-build.py`→`finish-internal.py`→실제 내부 그룹/테스터 화면 확인→`update-review.py`→실제1.0.3(21) 심사 대기 화면→`finalize.py`→문서 commit/push·final-git readback.
- 빌드는 고정 DerivedData/owner.pid+owner.json 공용 lock/jobs2를 사용했고551source/580archive inputs drift0·서명/버전/dSYM PASS입니다. 키·토큰은 로그에 남기지 않았습니다. API/웹에21 VALID/IN_BETA_TESTING·137빌드/1테스터·새 WAITING_FOR_REVIEW를 확인했습니다.10locale/20사진과contact/demo/AFTER_APPROVAL 보존을 별도로 비교했습니다.
- 파일: `BOKKI-CAM-1.0.3-21.xcarchive`, `export/BOKKI CAM.ipa`, `internal-builds-final.jpg`, `internal-testers-final.jpg`, `store-review-final.jpg`, `store-metadata-preservation-after.json`, `final-git.json`. 연락처가 보이는 웹 원문은 artifact에만 두며 Git에는 넣지 않습니다.21 TestFlight-client 설치·기기/Photos/큐 작업은 미실행입니다.

## STBAUT1011 손떨림 방지 통합 검증 (2026-10-12)

- 실행/소스/기기 증거: `/private/tmp/SG2801-devlogs/STBAUT1011/commands.txt`, `assessment.json`, `18-latency-recording-readback.json`, `test.md` STBAUT1011.
- 호스트: `swift test --package-path /private/tmp/SG2801-devlogs/STBAUT1011/HostStabilization --jobs 2 --disable-sandbox` (복사한 source SHA는 `host-source.json`과 대조).
- native: `CameraProcessingTests/testSTBAUT1011UnifiedAutoLatencyAndRecordingPreservation`, `VideoCombinationFormatPolicyTests`, `HorizonLockMetalRendererTests`, `HorizonLockTests/testSTBAUT1011GyroTranslationReachesCoreImageAndMetalWithoutExtraCrop`, `HorizonLockTests/testSTBAUT1011GyroHistoryUsesFrameTimeAndRejectsMotionGaps`.
- 물리 카메라 검사는 NoPreferencePersistence / ManualProcessingQueue / SkipPhotoSave / PerformanceStabilization flags와 현재 idle·설정/파일 전후 보존 근거가 필요합니다. 기존 Auto는 opt-in probe에서만 복원하고 시험 후 저지연 설정으로 복귀합니다. native expected modes는 활성1/6이며 legacy High/Action도 통합 On으로 해석합니다.
- 공유 owner lock과 고정 DerivedData를 사용합니다. 프레임 전달 시각은 실제 디스플레이 지연과 구분하고, 합성 gyro 수치로 손으로 흔든 결과를 통과 처리하지 않습니다.
- 최종 결과: host43·18 native21고유/22실행 PASS,3개의4K30 HEVC/AAC 저장본 전체 decode PASS. `18-native-motion-summary.json`, `verification.json`, `delivery-result.json`, `18-initial-to-after-release-normal-preservation.json` 참조.
- 최종 단계 실행: `python3 /private/tmp/SG2801-devlogs/STBAUT1011/final-delivery.py`로 native motion3→보존 확인→Release→봉인/설치→일반 실행을 순차 수행했습니다. 이 helper는 기존 산출물 덮어쓰기를 막으므로 재실행 시 새 label과 새 idle/설정 기준을 준비해야 합니다. 설치 앱은 `/private/tmp/SG2801-devlogs/STBAUT1011/release-delivery/ShotGuide.app`입니다.

# PERF1011A1 — 아이폰18 Release pilot·설정 보존 추가검증 (2026-10-11)

충전/피사체 고정 사용자 답변 후 최신 Release 설치와10초 Video/MultiCam/Cine 파일 검증을 진행했습니다. Cine 검사에서 regional LUT 한키 저장 누락을 발견해 controller의 임시 모드별 상태로 수정했고 native6PASS·원래 설정 bytes 복구를 확인했습니다. 이때만 사용한 복구 test extension은 정확한SHA로 제거했으며 원문은 artifact에 보존했습니다. 이후 서명 Release110.292s·547source drift0·새 binary43b6c9f4bd97b5e42fcde11af11d84fbe1bb2a76365a5ccbc4625adac191fcfe를 봉인·설치했습니다. 옛 source-identical 앱과 구분합니다. 시각/장시간 결과는 test.md와 각 report를 확인합니다. 아래는 수행 이력이며 완료 label을 다시 실행하지 않습니다.

```sh
python3 /private/tmp/SG2801-devlogs/PERF1011A1/device18-20261011-200516/prepare-release-preflight-r4.py
python3 /private/tmp/SG2801-devlogs/PERF1011A1/device18-20261011-200516/start-recording-run.py /private/tmp/SG2801-devlogs/PERF1011A1/device18-20261011-200516/18-optimized-multicam-pilot-r2-config.json
python3 /private/tmp/SG2801-devlogs/PERF1011A1/device18-20261011-200516/start-recording-run.py /private/tmp/SG2801-devlogs/PERF1011A1/device18-20261011-200516/18-optimized-cine-pilot-r1-config.json
python3 /private/tmp/SG2801-devlogs/PERF1011A1/device18-20261011-200516/native-lut-guard-transaction.py
python3 /private/tmp/SG2801-devlogs/PERF1011A1/device18-20261011-200516/regional-lut-preservation/build-seal-release.py
python3 /private/tmp/SG2801-devlogs/PERF1011A1/device18-20261011-200516/start-recording-run.py /private/tmp/SG2801-devlogs/PERF1011A1/device18-20261011-200516/18-optimized-video-pilot-r3-config.json
```

정확한 devicectl/XCTest/codesign/복구 readback 명령은 위 root 및 regional-lut-preservation/commands.txt에 보존했습니다. `xcrun devicectl device capture screenshot --device <UDID> --destination <new.png>`는 미러링 연결 없이 촬영 화면을 읽을 수 있습니다. 완료 report가 생기면 read-recording-run.py의 같은 label을 다시 쓰지 말고, 새 stage/label로 상태와 설정/파일 목록을 비교하십시오. 기존 큐/원본·실패 artifact를 삭제하지 않습니다.

# PERF1011A1 — 아이폰18 실기기 재개 (2026-10-11)

“아이폰18 검증 ㄱㄱ”로18에 한해 실기기 제외를 해제했습니다.11은 이번 대상이 아닙니다. 아래는 실행한 기록이며 같은 source hash의 통과 검사를 반복하지 않습니다. 실패/중단 label과 xcresult를 보존하고 새 시도는 새 label을 사용합니다.

```sh
python3 /private/tmp/SG2801-devlogs/PERF1011A1/device18-20261011-200516/native-transaction.py
python3 /private/tmp/SG2801-devlogs/PERF1011A1/device18-20261011-200516/physical-transaction.py
python3 /private/tmp/SG2801-devlogs/PERF1011A1/device18-20261011-200516/partial-media-readback.py 18
python3 /private/tmp/SG2801-devlogs/PERF1011A1/device18-20261011-200516/physical-transaction-r2.py
python3 /private/tmp/SG2801-devlogs/PERF1011A1/device18-20261011-200516/prepare-release-preflight.py
```

실제 하위 devicectl/XCTest/xcresulttool/ffmpeg 명령은 위 artifact의 `commands.txt`에 있습니다. 동일547소스/signed Debug를 재사용했고15native 및4actual take(r2)가 통과했습니다. r1의 마지막 take는 사용자 직접 화면 전환에 따른 실패로 확인해 그대로 보존합니다. 실제 영상4개는30fps·세로4:3·On AAC2ch/Off1ch이며 decode·PTS·오디오 끝부분을 확인했습니다. 이 단계는 Photos 저장을 끈 임시 파일 검사이고75분/청감/전력 수락은 포함하지 않습니다.

# PERF1011A1 — 실기기 제외 PCM 후속 검증 이력 (2026-10-11)

아래는 직전 host-only 단계의 실행 기록입니다. 당시에는 실기기 제외 지시였고 이후18만 재개했습니다. label별 빌드·benchmark 산출물을 덮어쓰지 말고 source-identical 성공 결과를 재사용하십시오.

```sh
swift test --package-path /private/tmp/SG2801-devlogs/PERF1011A1/host-pcm-20261011-192546/HostAudio --jobs 2 --disable-sandbox
/private/tmp/SG2801-devlogs/PERF1011A1/host-pcm-20261011-192546/pcm-differential
/private/tmp/SG2801-devlogs/PERF1011A1/host-pcm-20261011-192546/mix-equivalence-r3
python3 /private/tmp/SG2801-devlogs/PERF1011A1/host-pcm-20261011-192546/benchmark-ab.py
python3 /private/tmp/SG2801-devlogs/PERF1011A1/host-pcm-20261011-192546/build.py pcm-debug Debug
python3 /private/tmp/SG2801-devlogs/PERF1011A1/host-pcm-20261011-192546/build.py pcm-release Release
```

24개 호스트 회귀·8,000회 PCM 비교·5개 합성 시나리오·Debug/Release PASS의 원문/명령은 해당 artifact의 commands.txt와 test.md에 있습니다. 기존 DSP가 동일 입력에서 Float 합산의 미세한 차이를 보이므로 PCM 입력 SHA/시간축은 완전 일치, DSP 출력은 기존 코드 대조군 오차를 별도 기록했습니다. host PCM fixture 개선을 실제 촬영·전력 개선으로 확대하지 않습니다. 아래 최초 구현 단계의 잠금/실기기 설명은 당시 실행 이력이며 최신18 재개 결과는 위 항목을 기준으로 합니다.

# PERF1011A1 — 성능 최적화 계측·호스트 검증 (2026-10-11)

```sh
swift test --package-path /private/tmp/SG2801-devlogs/PERF1011A1/implementation-20261011-171355/HostPerformance --jobs 2 --disable-sandbox
swift run --package-path /private/tmp/SG2801-devlogs/PERF1011A1/implementation-20261011-171355/AlbumStoreRegression --configuration release --jobs 2 --disable-sandbox
python3 -m unittest discover -s scripts/tests -p test_performance_comparison.py
zsh /private/tmp/SG2801-devlogs/PERF1011A1/implementation-20261011-171355/audit-source-boundaries.sh
python3 /private/tmp/SG2801-devlogs/PERF1011A1/implementation-20261011-171355/build.py optimized Release
python3 /private/tmp/SG2801-devlogs/PERF1011A1/implementation-20261011-171355/build.py final Debug
git diff --check
```

수행 기록입니다. sealed source/build/result를 덮어쓰지 말고 source-identical 결과를 재사용합니다. baseline/optimized Release는 모두 `-D SHOTGUIDE_RECORDING_ACCEPTANCE`의 같은 최적화 설정으로 봉인했습니다. 일반 Debug와 Release 성능을 직접 비교하지 않습니다. 공용 lock의 다른 owner는 변경하지 않습니다.

75분 검사에는 `-ShotGuideUITestPerformance -ShotGuideUITestRecordingRepeat -ShotGuideUITestRecordingLongRun -ShotGuideUITestPerformanceSoak -ShotGuideUITestNoPreferencePersistence`, 명시적 mode/cycles/seconds/resolution과 `-ShotGuideUITestRecordingOmni -ShotGuideUITestRecordingColorEffect`를 사용합니다. HUD 기본 켜짐을 유지하고 `-ShotGuideUITestRecordingWithoutHUD`를 주지 않습니다. 실행 전에 같은 품질 pilot의 실제 원본/파생본 크기에 복사·임시 여유를 더한 `-ShotGuideUITestMinimumFreeBytes <bytes>`를 계산하고 fresh free bytes를 비교합니다. 부족하면 녹화를 시작하지 않으며 사용자 원본 삭제나 화질 축소로 대신하지 않습니다. 실행 중 JSON의 요청/적용값·열/충전·현재 footprint를 확인합니다. 새 report의 `diagnostics-manifest.json`에 나열한 모든 segment를 수집합니다.

양 기기 잠금으로 physical 실행은0이며18 설치전 guard도locked로중단했습니다. 잠금 해제 후 새 상태/설정/큐 snapshot, 짧은 pilot,75분 A/B 순서로 진행합니다.11은 Cinematic 미지원, Horizon Lock 설정 drift는 원인 확인 전입니다. 자동 native·저장본과 실제 화면/청감·USB 분리 전력 검증을 구분합니다. 상세 수치와 정확한 명령은 test.md PERF1011A1 및 `/private/tmp/SG2801-devlogs/PERF1011A1/implementation-20261011-171355/commands.txt`에 있습니다.

# CINALB1006 — 시네마틱 앨범 안내·LUT 처리본 선택 수정 (2026-10-10)

```sh
swift test --package-path /private/tmp/SG2801-devlogs/CINALB1006/fix-20261010-213403/HostAlbum --jobs 2 --disable-sandbox
python3 /private/tmp/SG2801-devlogs/CINALB1006/fix-20261010-213403/build.py final1
python3 /private/tmp/SG2801-devlogs/CINALB1006/fix-20261010-213403/operation.py 18 album-r2
python3 /private/tmp/SG2801-devlogs/CINALB1006/fix-20261010-213403/operation.py 11 album-r2
python3 /private/tmp/SG2801-devlogs/CINALB1006/fix-20261010-213403/install-operation.py 18 r1
python3 /private/tmp/SG2801-devlogs/CINALB1006/fix-20261010-213403/install-operation-r2.py 11 r2
python3 /private/tmp/SG2801-devlogs/CINALB1006/fix-20261010-213403/restore-own-launch-side-effect.py
git diff --check
```

실행 당시 명령이며 기존 출력이 있으면 helper가 재실행을 차단한다. source-identical 결과를 재사용하고 필요할 때만 새 artifact/tag로 검사한다. 각 Xcode·설치/복원 transaction은 공용 owner.pid/owner.json을 지키며 다른 owner를 변경하지 않는다. 정확한 child argv는 같은 경로의 commands.txt에 있다.

호스트 14, 18 native 24, 11 native 22 PASS. 아이폰11은 Cine 전용 두 검사를 대상에서 제외한다. 18 실제 PhotoLibraryView/기존 Photos 원본·LUT 처리본 handoff는 완료 결과 ID 발행만 모사하고 새 촬영·Photos 쓰기/삭제·cloud 다운로드를 하지 않는다. source 537 drift 0/signed Debug BOKKI CAM 1.0.3(20)을 양 기기에 설치했다. 실제 새 촬영→앨범 UI 수락은 별도 대기다.

11 일반 실행에서 Video horizonLockMode 한 항목이 바뀌어 원본 모드 파일과 해당 preference 키만 복원했다. 복원 스크립트의 마지막 app-closed guard는 새 PID 22361 때문에 실패했다. 쓰기 결과와 후속 두 보존 조회는 통과했으며 새 실행은 종료하지 않았다. 이 출처와 Horizon Lock 원인은 미확인이다. 정확히 20,000,000bytes인 일반 실행 로그 세 건은 invalid이며 원인 분석에 재사용하지 않는다. 최종 판단은 final-readback.json, verification.json, 11-preservation-repair-r1-readback.json 및 test.md를 따른다. 전체 Photos/원본 byte hash나 새 촬영 UI 성공으로 확대하지 않는다.

# OMNFR1010A — 옴니 초기 영상 콜백 지연 수정 (2026-10-10, 양 실기기 자동검증·설치 완료)

```sh
python3 /private/tmp/SG2801-devlogs/OMNNS1010A/device-resume-r1/run-11-retry-transaction.py
python3 /private/tmp/SG2801-devlogs/OMNFR1010A/diagnostic-transaction.py diagnostic1
python3 /private/tmp/SG2801-devlogs/OMNFR1010A/diagnostic-transaction.py diagnostic2
python3 /private/tmp/SG2801-devlogs/OMNFR1010A/diagnostic-transaction.py diagnostic3
python3 /private/tmp/SG2801-devlogs/OMNFR1010A/diagnostic-transaction.py diagnostic4
python3 /private/tmp/SG2801-devlogs/OMNFR1010A/diagnostic-transaction.py fix1
python3 /private/tmp/SG2801-devlogs/OMNFR1010A/diagnostic-transaction.py fix2
python3 /private/tmp/SG2801-devlogs/OMNFR1010A/diagnostic-transaction.py final1
python3 /private/tmp/SG2801-devlogs/OMNFR1010A/media-readback.py 11
SHOTGUIDE_OMNFR_QUEUE_WAIT_SECONDS=7200 python3 /private/tmp/SG2801-devlogs/OMNFR1010A/final-regression-transaction.py
python3 /private/tmp/SG2801-devlogs/OMNFR1010A/final-install-11-transaction-r1.py
python3 /private/tmp/SG2801-devlogs/OMNFR1010A/final-install-11-transaction-r2.py
git diff --check
```

위는 수행/대기 이력이며 같은label·결과를 재실행하거나 덮어쓰지 않는다. diagnostic1/3은 새 main을 발견해 기기 쓰기 전에 보호 중단했고, diagnostic2는 camera case PASS지만 DEBUG 조건 부재로 시간 측정 invalid다. 조건을 바로잡은diagnostic4는4K29.37063fps FAIL/콜백98.052ms로 원인을 측정했다. fix1은 signed build PASS/다른Xcode 발견으로 실제case NOT_RUN이다. 동일artifact를 재사용한fix2는4take PASS·4K callback16.787ms다. 임시 측정을 제거하고 빌드한final1은source536 drift0/codesign PASS,11 FHD29.919/4K30.277fps·4take portrait4:3/audio/decode PASS 및독립decode/정렬PTS 최대41.667ms다. 이번 소스는 업로드20과 noise core가 같고 Recorder·회귀검사2파일만 다르며 추가배포0이다.

대표님의 “검사기다려” 답변에따라공용Xcode를3220.416초기다렸고외부작업/owner를변경하지않았다.11 native14후18 CoreDevice4016으로원transaction이중단됐고11 최종설치를독립완료했다.11 설치전mode-settings60초timeout 부분snapshot은invalid로보존하며새r2 copy120초에서12.928초만에전체상태확보·설치/일반실행/보존까지PASS다. 이후대표님의 “아이폰18 연결·잠금 해제 완료” 답변과fresh baseline으로18 미실행단계만재개했다.11 완료검사를이번에반복하지않았다.

양 native각14PASS/0FAIL/0SKIP·실제FHD/4K×Omni On/Off8take·독립8clip decode/AAC finite/끝부분·최종개발앱설치/readback1.0.3(20)·test 인자없는일반실행·설정/기존원본·큐 metadata 보존PASS다. 실제On FHD/4K FPS는11 29.918700/30.276722,18 30.016138/30.190678이고Off는모두30.0이다. 세로4:3·정렬PTS 최대11 41.667ms/18 33.334ms·50ms초과gap0이며saveToPhotos=false다. 통제잡음 AAC -14.225058dB·3입력10ms Debug p95는11 3.588375ms/18 1.415083ms다. source536/binary SHA최종대조도drift0이다. 실제청감/Photos·기존웹/HUD/버튼대기는유지하고새Git/배포/Store·심사변경/새simulator/runtime/설정복원/초기화/삭제0이다.

완료한18 명령(같은label/result를다시실행하지않는다):

```sh
SHOTGUIDE_OMNFR_QUEUE_WAIT_SECONDS=7200 python3 /private/tmp/SG2801-devlogs/OMNFR1010A/final-regression-18-transaction-r1.py
```

근거: `/private/tmp/SG2801-devlogs/OMNFR1010A/commands.txt`·final-readback-r1.json·verification.json·양native/physical xcresult·8clips/media-readback·final-regression-18-transaction-r1-result.json·final-install-11-transaction-r2-result.json·각snapshot/preservation 및test.md OMNFR1010A. 이전failed transaction/부분snapshot/invalid측정·기존sealed archive/IPA를보존한다. OMNFR1010A는완료근거를test.md에남기고temp.md에서제거했으며다른pending은보존했다.

# OMNNS1010A — Debug20 실기기 검증 재개 (2026-10-10, 11 FPS 재검 진행)

```sh
python3 /private/tmp/SG2801-devlogs/OMNNS1010A/device-resume-r1/build.py r1
python3 /private/tmp/SG2801-devlogs/OMNNS1010A/device-resume-r1/run-device.py 11 native r1
python3 /private/tmp/SG2801-devlogs/OMNNS1010A/device-resume-r1/run-device.py 18 native r1
python3 /private/tmp/SG2801-devlogs/OMNNS1010A/device-resume-r1/run-physical.py 11 physical r1
python3 /private/tmp/SG2801-devlogs/OMNNS1010A/device-resume-r1/run-physical.py 18 physical r1
python3 /private/tmp/SG2801-devlogs/OMNNS1010A/device-resume-r1/run-physical.py 11 physical r2
python3 /private/tmp/SG2801-devlogs/OMNNS1010A/device-resume-r1/install-final.py 18
python3 /private/tmp/SG2801-devlogs/OMNNS1010A/device-resume-r1/normal-final-launch.py 18
python3 /private/tmp/SG2801-devlogs/OMNNS1010A/device-resume-r1/snapshot.py 11 pre-physical-r3
git diff --check
```

위는완료/실패/보호중단을포함한수행이력이며같은label/결과를재실행하거나덮어쓰지않는다.고정DerivedData의signed Debug20/source536이TF20 배포와모두동일하다.양native13PASS·AAC 통제잡음 -14.225dB·3route10ms p95 11 3.570ms/18 1.407ms다.18 실제4take portrait4:3/30fps/audio/decode 및최종설치/일반실행/보존PASS다.11 On FHD28.372/4K29.276fps로case FAIL이며첫0.335초안에누락했다.실제말소리/청감·Photos 수락과별개다.

Debug 빌드성공후복사한post-build guard의19/20 불일치는기존artifact direct Info/codesign/source/hash 검증으로보완했고재빌드하지않았다.11 physical r1 cleanup은owner.json 부재였으며공용owner.pid 형식누락을runner에서수정했다.이후11 r2는새main PID21042로case전에중단했다.대표님이직접열지않았고작업없음을새로확인했고11 pre-physical-r3 보존을readback했다.공용Xcode 종료뒤prepare-11-retry.py→새physical r3(새confirmation 명시)→fresh post snapshot→최종설치/일반실행/보존을진행한다.다른작업프로세스/lock을종료·삭제하거나guard를제거하지않는다.

명령/근거:`/private/tmp/SG2801-devlogs/OMNNS1010A/device-resume-r1/commands.txt`·verification.json·native-readback.json·source-reuse-readback.json·built-app.json·source-build-r1.json·build-r1-verification-repair.json·각xcresult/attachments·11 physical failure/refusal·fresh idle확인·pre/post snapshot/preservation 및test.md OMNNS1010A.최초부모phase와TF20 archive/IPA는보존한다.

# TFOMNI1010 — 옴니 소음 개선 포함 TestFlight1.0.3(20) (2026-10-10, 웹 최종 확인 대기)

```sh
python3 /private/tmp/SG2801-devlogs/TFOMNI1010/asc.py
python3 /private/tmp/SG2801-devlogs/TFOMNI1010/preflight.py
python3 /private/tmp/SG2801-devlogs/TFOMNI1010/preflight-r2.py
python3 /private/tmp/SG2801-devlogs/TFOMNI1010/release.py archive
python3 /private/tmp/SG2801-devlogs/TFOMNI1010/release.py export
python3 /private/tmp/SG2801-devlogs/TFOMNI1010/release.py upload
python3 /private/tmp/SG2801-devlogs/TFOMNI1010/poll-build.py
python3 /private/tmp/SG2801-devlogs/TFOMNI1010/finish-internal.py
python3 /private/tmp/SG2801-devlogs/TFOMNI1010/store-preservation.py
python3 /private/tmp/SG2801-devlogs/TFOMNI1010/finalize.py
git diff --check
```

위는 수행 이력이다. 최초preflight는 과거1.0.0(20)와의 잘못된 중복 판정으로 변경 전에 중단됐고, app/marketing1.0.3/build20 조건의r2가 통과했다. 완료된archive/export/upload 및서버 결과를 덮어쓰거나 재실행하지 않는다. 번호 외535/536SHA 동일로 기존 core16PASS와합성 말소리 결과를 재사용했다. 새 Release archive135.233초/export15.620초/upload70.262초 exit0, source536/archive inputs563 drift0. 서명/버전/dSYM/HealthKit 제거와 새 reducer링크 PASS다. Apple VALID/정확한app1.0.3(20), BOKKI CAM Internal136빌드·1테스터·IN_BETA_TESTING, 기존 빌드/테스터/그룹과심사build18 보존을 독립 API로 확인했다.

Chrome 로그인 화면을 직접 재확인해 그룹 Builds/테스터 웹 화면은 미확인이다. 기존 로그인 질문은 미답변으로 유지하며 로그인 후20과19 목록·테스터를 함께 readback한다. TestFlight-client 설치와11/18 AAC·CPU·실제청감/Photos는 별개로 미실행이다. 이번 Git commit/push·기기 설치/종료/실행·Photos/설정/앨범/큐 쓰기·새simulator/runtime·심사 재제출0이다. 배포 소스는 main5adc808 기반 미커밋 수정과 build20이며 private source-state/patch/new-source에 보존했다.

후속native는 현재 project build20과 기존 OMNNS1010A Debug19의 번호 차이를 먼저 source/버전으로 대조한다. 이전 runner의 source guard를 제거하지 않으며, 필요하면 고정 DerivedData에서 새 signed Debug20 artifact와 manifest/runner를 준비한다. TestFlight20 업로드를 실기기 설치로 보고하지 않는다.

근거: `/private/tmp/SG2801-devlogs/TFOMNI1010/commands.txt`·verification.json·source-before-archive.json·archive-inputs.json·validation-reuse.json·omni-linkage-verification.json·archive/export/upload log/result·archive-verification.json·ipa-verification.json·upload-receipt.json·processing-readback.json·internal-readback.json·store-preservation-readback.json·web-readback.json 및test.md TFOMNI1010. Archive: `/private/tmp/SG2801-devlogs/TFOMNI1010/BOKKI-CAM-1.0.3-20.xcarchive`; IPA: `/private/tmp/SG2801-devlogs/TFOMNI1010/export/BOKKI CAM.ipa`.

# OMNNS1010A — 옴니 stationary noise 처리 (2026-10-10, 실기기 적용/청감 대기)

```sh
python3 /private/tmp/SG2801-devlogs/OMNNS1010A/run-host.py before
python3 /private/tmp/SG2801-devlogs/OMNNS1010A/run-host.py after1
python3 /private/tmp/SG2801-devlogs/OMNNS1010A/voice-analysis.py
python3 /private/tmp/SG2801-devlogs/OMNNS1010A/run-host.py final1
python3 /private/tmp/SG2801-devlogs/OMNNS1010A/snapshot.py 11 readonly-r1
python3 /private/tmp/SG2801-devlogs/OMNNS1010A/build.py r1
git diff --check
```

위는 수행 이력이며 같은 label/result를 덮어쓰지 않는다. 기존 코드의 광대역 잡음 RMS비1.0013/새 요구2FAIL을 보존했고 최종 core16PASS·잡음 -13.256dB/음성 대역 시험신호97.1%를 확인했다. 같은 합성 말소리/잡음 PCM에서는 speech SNR+4.845dB·projected gain90.65%·noise-only -13.211dB·clipping0다. 주석 공백1개 변경만 역SHA 비교해 말소리 결과를 재사용했다. signed Debug build45.617초/source536 drift0/codesign PASS, BOKKI CAM1.0.3(19)이며 release/TestFlight의19 source와 구분한다.

11은 unlocked/available·기존 main PID20628 실행 중으로 현재 작업 유무 질문 응답을 기다리며18은 unavailable다. read-only snapshot만 수행했고 앱 종료/실행/설치·Photos/큐 쓰기0이다. 준비한 native runner는 fresh idle-confirmation과 새 `<device>-pre-native-<revision>` snapshot을 요구한다. 확인 후 실제 AAC 저장과 기존 EnhancedMicrophoneRecorderTests 회귀/A13의3route10ms CPU 검사를 두 기기에 순차 실행하고 설정·기존 원본/큐 보존·설치/normal launch 및 실제 주변소리 청감을 따로 readback한다. 새 simulator/runtime·Git/추가 TestFlight 작업0이다.

명령/산출물: `/private/tmp/SG2801-devlogs/OMNNS1010A/commands.txt`·verification.json·host-final1-result.json·speech-quality.json·speech-quality-reuse.json·build-r1-result.json·built-app.json·source-build-r1.json·signature.log·devices-before.json·11-readonly-r1/. App: `/private/tmp/HZBLK92301-device-derived/Build/Products/Debug-iphoneos/ShotGuide.app`. test.md OMNNS1010A와temp.md의 미완료 기준을 유지한다.

# TFMAIN1010 — main 반영·TestFlight 1.0.3(19) 내부 그룹 API 확인 (2026-10-10, 웹 노출 확인 대기)

소스 커밋 `9acd4fe8127aace79c3ce95ea3c6e88be83ff0fe`를 main에 push하고 당시 원격 SHA·clean을 확인했다. 결과 문서 반영 후 최종 main·원격 SHA·clean은 `/private/tmp/SG2801-devlogs/TFMAIN1010/final-git.json`에 남긴다. project build18→19 외 source533 SHA 동일로 IP11MD1010 host5PASS·11/18 native 각2PASS·18 실제12버튼 전환1PASS를 재사용한다.11 실제 버튼 및 이전 실물 수락은 temp.md에 유지한다.

owner-aware `/tmp/.taption-build.lock`·고정 `/private/tmp/HZBLK92301-device-derived`·jobs4를 사용한 Release archive100.347초/export16.461초/upload65.943초 모두 exit0, source534 drift0다. 앱/확장3개 BOKKI CAM1.0.3(19)·strict signature·binary/dSYM UUID 일치 PASS, Watch archive 제외. IPA21,538,873bytes의 SHA256은 `c2390205a15efcc836f0742cbf115c5af026e899f32659616d56013f81fcf904`. receipt와 build ID `30428d18-427f-4594-92e1-ca5f7c66ad19` 일치·정확한 앱/version/build19/VALID를 조회했다.

BOKKI CAM Internal 그룹(`6a07ae25-4122-4f8d-b215-16874a39683b`)에19를 연결한 뒤 독립 API 조회로 포함/IN_BETA_TESTING·135빌드/1테스터·기존134빌드/테스터ID/속성 보존·ko/en-US 테스트 설명을 확인했다. App Store 심사 WAITING_FOR_REVIEW·선택 build18·AFTER_APPROVAL도 동일하다. 웹 로그인 만료로 실제 그룹 Builds 목록의19 테스트 중 표시와 테스터 화면 노출은 대기이며 전체 TestFlight 완료로 보고하지 않는다. 로그인 요청은 이미 했으므로 인증을 우회하거나 같은 IPA를 다시 올리지 않는다.

명령/검증: `/private/tmp/SG2801-devlogs/TFMAIN1010/commands.txt`·api-commands.jsonl·verification.json·validation-reuse.json·archive-verification.json·ipa-verification.json·upload-receipt.json·processing-readback.json·internal-readback.json·web-readback.json·store-preservation-readback.json. Archive: `/private/tmp/SG2801-devlogs/TFMAIN1010/BOKKI-CAM-1.0.3-19.xcarchive`; IPA: `/private/tmp/SG2801-devlogs/TFMAIN1010/export/BOKKI CAM.ipa`. 인증값은 명령/로그에서 마스킹하고 테스터 연락처를 tracked 문서에 넣지 않았다. 이번 기기 실행/설치·촬영·Photos/큐 변경·심사 재제출·새 simulator/runtime 작업0.

# IP11MD1010 — 아이폰11 영상 전환 (2026-10-10)

Auto 적용 후 실제 hardware cost 초과→Photo fallback을 수정했다. exact-source host5PASS, physical native11-r1/18-r2 각각2PASS,18-ui-r6 실제 버튼12회 전환1PASS다.11-ui-r1/r2는 automation mode 초기화 timeout으로 case 미시작이며 실제11 버튼 전환만 수락 대기로 유지한다. 동일 초기화 실패를 단순 반복하지 않는다.

최종 owner-aware build35.301초·source534 drift0·strict codesignPASS. 고정 DerivedData/jobs4를 사용했고 다른 작업의 lock을 기다렸다. native 통과본과 production/test source가 같고 UI fixture만 최종 변경되어 native-final-reuse.json으로 기존 검증을 재사용했다. BOKKI CAM1.0.3(18)를 양 기기에 최종 설치/readback하고 test arguments 없는 normal launch exit0를 확인했다.11 Photo/single ready·busy=false를 읽었고18은 main process readback이다. 양 최종 prefs 의미/mode-settings bytes·기존 media/queue/tmp metadata 보존PASS,새 tmp는 coverage profraw뿐이다.

정확한 실행 이력은 `/private/tmp/SG2801-devlogs/IP11MD1010/commands.txt`, 결과는 verification.json·preservation.json·test.md IP11MD1010이다. 최종 app/source는 installed-source.json·source-build.json, 초기 설치 기록은 initial-install-evidence/다. build.py·run-device.py·snapshot.py·install.py·normal-final-launch.py·preservation-stage.py·finalize-evidence.py가 source/idle/unlock/owner lock 및 결과를 기록한다. 완료 artifact를 덮어쓰지 않고 후속은 새 revision/stage를 사용한다.

아래는 이미 실행한 대표 명령이며 현재 source가 같으면 반복하지 않는다. UI는 NoPreferencePersistence/ManualProcessingQueue/SkipPhotoSave로 실제 버튼→ready/idle을 확인하며 셔터/Photos/기존 큐 조작을 하지 않았다.

```sh
swift test --package-path /private/tmp/SG2801-devlogs/IP11MD1010/host --jobs 4
python3 /private/tmp/SG2801-devlogs/IP11MD1010/run-device.py 11 native r1
python3 /private/tmp/SG2801-devlogs/IP11MD1010/run-device.py 18 native r2
python3 /private/tmp/SG2801-devlogs/IP11MD1010/run-device.py 18 ui r6
python3 /private/tmp/SG2801-devlogs/IP11MD1010/run-device.py 11 ui r2
python3 /private/tmp/SG2801-devlogs/IP11MD1010/install.py 11 18
python3 /private/tmp/SG2801-devlogs/IP11MD1010/normal-final-launch.py
```

18 normal 최신 로그2복사는 CoreDevice7000/socket closed로20,000,000bytes에서 잘려 invalid.json으로 제외했다. camera-ready tail 미확인과 앞선 native/실제12버튼 전환PASS를 구분한다. 최종 작은 snapshot은18-after-normal-final-r2로 완전하게 재검증했다.11-after-normal-final-r1은 완전하고 정상 카메라 준비 로그도 유효하다. 남은11 직접 전환 확인 답변 또는 정상 physical UI automation readback을 받아 temp.md 기준을 닫는다. 현재 normal 앱/사용자 설정을 과거 값으로 복원하거나 작업 중 여부를 확인하지 않고 재시작하지 않는다.

# MAINIP1010 — main commit/push 및 양 아이폰 설치 (2026-10-10)

main 코드 commit `bea3272b90aa33b65b4d5710a4762a743084569e`/원격 SHA 일치/clean 확인 후 양 기기에 BOKKI CAM1.0.3(18)을 설치했다. 현재 source532와 PHAPQ01010 서명 app hash가 동일하여 유효한 host/native 결과와 빌드를 재사용했다. installer는 source/codesign 및 owner-aware `/tmp/.taption-build.lock`을 확인하며 앱 제거 없이 업데이트한다.11/18 설치 결과와 name/version/build/bundle readback·normal launch exit0를 별도 저장했다.

정확한 Git/기기/복사 명령은 `/private/tmp/SG2801-devlogs/MAINIP1010/commands.txt`, 실행 helper는 install.py·snapshot.py·finalize-evidence.py, 결과는 verification.json·preservation.json·final-git.json을 따른다. 완료된 snapshot/artifact를 덮어쓰지 않고 후속 실행은 fresh stage로 한다. before→after-install 보존과 normal launch 이후18 새 사진/조리개 변경을 구분하며 현재 값을 복원하거나 삭제하지 않는다. 설치 완료는 기존 PHAPQ01010/MP4FOC1009/HUD/Photos 실물 수락과 별도다. 이번 source 변경/재빌드/새 시험·Store/TestFlight·simulator/runtime 작업0.

# PHAPQ01010 — 일반 포토·SW 조리개·큐 (2026-10-10)

두 실기기 native/설치·readback 완료.32고유host PASS, 최초11/18 native 각각18PASS·기존 실제 책상 reprocess1PASS, 마지막 queue18=10PASS/1SKIP·11=9PASS. SKIP은 대표님이 직접 삭제한 기존7합성 job이며 원본21 PhotoKit ID는 별도PASS다. Photos쓰기/삭제0·새 simulator0. 일반 main UI/새 Photos 및 실물 SW 조리개 경계 수락은 temp.md PHAPQ01010에 남아 있다.

명령/정확한 options와 기기별 source/lock guard는 /private/tmp/SG2801-devlogs/PHAPQ01010/commands.txt, build.py, run-device.py, run-reprocess.py, run-retake.py, run-retake-photos.py, snapshot.py, install.py를 따른다. build는 owner-aware /tmp/.taption-build.lock, 고정 /private/tmp/HZBLK92301-device-derived, jobs4, serial native, opt-in NoPreferencePersistence/ManualProcessingQueue/PerformanceManualStart 격리다. 새 revision/현재 unlocked+idle readback을 확인하고 시작하며 source hash가 같은 유효 결과는 재사용한다. 실패/부분 복사와 유효 결과를 섞거나 source/원본/기존 큐/사용자 삭제를 되돌리지 않는다.

```sh
swift test --package-path /private/tmp/SG2801-devlogs/PHAPQ01010/host --jobs 4
swift test --package-path Packages/CameraQualityKit --jobs 4 --filter CameraSubjectMaskRendererTests
swift test --package-path Packages/CameraContracts --filter DeferredPhotoFailurePolicyTests
python3 /private/tmp/SG2801-devlogs/PHAPQ01010/build.py
python3 /private/tmp/SG2801-devlogs/PHAPQ01010/run-device.py 18 native NEW_REVISION
python3 /private/tmp/SG2801-devlogs/PHAPQ01010/run-reprocess.py 18 native NEW_REVISION
python3 /private/tmp/SG2801-devlogs/PHAPQ01010/run-retake-photos.py 18 native NEW_REVISION
python3 /private/tmp/SG2801-devlogs/PHAPQ01010/run-retake-photos.py 11 native NEW_REVISION
python3 /private/tmp/SG2801-devlogs/PHAPQ01010/install.py 18 11
git diff --check
```

verification.json·preservation.json·review.json·change.patch와test.md PHAPQ01010에서 재사용 범위/실패/남은 수락을 확인한다. MP4FOC1009 구현도 이 빌드에 포함되어 양기기 설치 완료지만 별도의4배 광학/첫센서 수락은 미완료다.

# HUDLAN1009 — 멀티카메라 가로 HUD 배치 (2026-10-09 23:50 KST)

host13PASS/native11PASS와 아이폰18 양 가로 UI1PASS + 세로 크기 UI1PASS, signed build/설치/readback 완료. 가로 UI는 실제 카메라에 방향/GPS metadata를 주입한 PiP 검사입니다. 손 회전·Photos·아이폰11 수락은 temp.md에 남습니다. 아래는 실행 이력입니다. 완료된 snapshot/xcresult label을 재실행하거나 덮어쓰지 않습니다.

```sh
swift test --package-path /private/tmp/SG2801-devlogs/HUDLAN1009/host --jobs 4
python3 /private/tmp/SG2801-devlogs/HUDLAN1009/build.py
python3 /private/tmp/SG2801-devlogs/HUDLAN1009/run-device.py 18 native r1
# fractional full-width ClosedRange 보완 후 build/native r2
python3 /private/tmp/SG2801-devlogs/HUDLAN1009/run-device.py 18 native r2
python3 /private/tmp/SG2801-devlogs/HUDLAN1009/collect-results.py 18-native-r2
python3 /private/tmp/SG2801-devlogs/HUDLAN1009/run-device.py 18 ui r1
# 식별자/PiP fixture 보완, safe-area 좌표 보완 후 각 build/UI
python3 /private/tmp/SG2801-devlogs/HUDLAN1009/run-device.py 18 ui r2
python3 /private/tmp/SG2801-devlogs/HUDLAN1009/run-device.py 18 ui r3
# 모호한 popover 종료 tap 제거, 화면 캡처 순서 보완 후 최종 build
python3 /private/tmp/SG2801-devlogs/HUDLAN1009/build.py
python3 /private/tmp/SG2801-devlogs/HUDLAN1009/run-device.py 18 ui r4 landscape
python3 /private/tmp/SG2801-devlogs/HUDLAN1009/collect-results.py 18-ui-r4
python3 /private/tmp/SG2801-devlogs/HUDLAN1009/install.py 18
python3 /private/tmp/SG2801-devlogs/HUDLAN1009/snapshot.py 18 after
python3 /private/tmp/SG2801-devlogs/HUDLAN1009/snapshot.py 11 after
python3 /private/tmp/SG2801-devlogs/HUDLAN1009/verify-preservation.py
git diff --check
```

native r2와 최종 renderer/model/policy/test source는 같고, portrait UI r3와 최종 production source/portrait fixture도 같습니다. native-validation-reuse.json·portrait-validation-reuse.json에 재사용 근거를 남겼습니다. 전체 실제 기기/Xcode/서명/복사 인자는 commands.txt에 있습니다. 고정 DerivedData·jobs4·소유 lock을 사용했으며 새 simulator/runtime은 없습니다.11은 locked로 검사/설치를 요청하지 않았습니다.

최초 snapshot부터 최종까지의 비교에는 자동 검사 전 일반 실행의 사진/설정 변경과 UI r1의 오터치 Take가 포함됩니다. preservation.json의 전체 비교와 after-ui-r1 이후 자동 검사 구간을 구분합니다. 현재 설정·모든 기존 파일 및 미완결 테스트 Take를 보존했고 과거 값으로 복원하거나 삭제하지 않았습니다. 검증 기준/실패/화면/제한은 test.md HUDLAN1009와 verification.json에 있습니다.

# HUDSIZ1009 — 위젯 크기 단계·지도 폭 제한 (2026-10-09 22:42 KST)

최종 host8/native8/UI1PASS 및 아이폰18 설치/readback 완료. 일반 위젯0~21, 지도0~9(1배=영상 가로 폭). 기존 저장 크기/설정을 자동 재작성하지 않으며 표시/renderer만 지도 폭을 제한합니다.11은 잠금 guard에서 검사 전 중단·설치0입니다. 아래는 수행 이력이며 기존 snapshot/xcresult를 덮어쓰지 않습니다. 새 실행은 새 revision·fresh snapshot·source freeze·소유 lock을 사용합니다.

```sh
swift test --package-path /private/tmp/SG2801-devlogs/HUDSIZ1009/host --jobs 4
python3 /private/tmp/SG2801-devlogs/HUDSIZ1009/build.py
python3 /private/tmp/SG2801-devlogs/HUDSIZ1009/run-device.py 18 native r1
python3 /private/tmp/SG2801-devlogs/HUDSIZ1009/collect-results.py 18-native-r1
python3 /private/tmp/SG2801-devlogs/HUDSIZ1009/run-device.py 18 ui r1
python3 /private/tmp/SG2801-devlogs/HUDSIZ1009/collect-results.py 18-ui-r1
python3 /private/tmp/SG2801-devlogs/HUDSIZ1009/run-device.py 11 native r1
# 최소 크기 손잡이 touch target 및 OCR 숫자 token 보완 후 최종 build
python3 /private/tmp/SG2801-devlogs/HUDSIZ1009/build.py
python3 /private/tmp/SG2801-devlogs/HUDSIZ1009/run-device.py 18 ui r2
python3 /private/tmp/SG2801-devlogs/HUDSIZ1009/collect-results.py 18-ui-r2
python3 /private/tmp/SG2801-devlogs/HUDSIZ1009/run-device.py 18 native r2
python3 /private/tmp/SG2801-devlogs/HUDSIZ1009/collect-results.py 18-native-r2
python3 /private/tmp/SG2801-devlogs/HUDSIZ1009/install.py 18
python3 /private/tmp/SG2801-devlogs/HUDSIZ1009/snapshot.py 18 after
python3 /private/tmp/SG2801-devlogs/HUDSIZ1009/snapshot.py 11 after
python3 /private/tmp/SG2801-devlogs/HUDSIZ1009/verify-preservation.py
git diff --check
```

모든 실제 인자/추가 read-only 명령은 commands.txt, 결과는 verification.json·preservation.json·review.json·18-native-r2/UI-r2 xcresult와0/1/9 PNG에 있습니다. 실제 UI touch/readout·export geometry 검증이며 새 Photos 녹화본이나 손 회전/옴니 수락은 미실행입니다.

# MCROTA1009 — Auto preview/capture 분리 검증 (2026-10-09 22:00 KST)

아이폰18은 host3/native6PASS(240sensor rows)·최종capture fixture1PASS·실제8MOV decode8PASS·signed build/install/readback 완료입니다. 요청 방향은 metadata matrix이며 실물 손 회전·Photos/UI 수락을 대신하지 않습니다.11은 잠금 guard로 테스트 전 중단/설치0입니다. 새 실행은 기존 결과와 snapshot을 덮어쓰지 않고 새 revision/fresh snapshot·source freeze·owner lock을 사용합니다.

```sh
swift test --package-path Packages/CameraPreviewKit --filter MultiCamPreviewRotationPolicyTests
python3 /private/tmp/SG2801-devlogs/MCROTA1009/build.py
python3 /private/tmp/SG2801-devlogs/MCROTA1009/run-device.py 18 native r1
python3 /private/tmp/SG2801-devlogs/MCROTA1009/collect-results.py 18-native-r1
python3 /private/tmp/SG2801-devlogs/MCROTA1009/run-device.py 11 native r1
python3 /private/tmp/SG2801-devlogs/MCROTA1009/run-device.py 18 native r2
python3 /private/tmp/SG2801-devlogs/MCROTA1009/collect-results.py 18-native-r2
python3 /private/tmp/SG2801-devlogs/MCROTA1009/analyze-media.py r2
python3 /private/tmp/SG2801-devlogs/MCROTA1009/install.py 18
python3 /private/tmp/SG2801-devlogs/MCROTA1009/snapshot.py 18 after-final
python3 /private/tmp/SG2801-devlogs/MCROTA1009/snapshot.py 11 after
python3 /private/tmp/SG2801-devlogs/MCROTA1009/verify-preservation.py
```

전체 실행 인자/순서는 /private/tmp/SG2801-devlogs/MCROTA1009/commands.txt, 결과는 verification.json·preservation.json·review.json·18-native-r1/r2.xcresult와 final8MOV에 있습니다.

# ShotGuide 검증 명령 — 2026-10-06 기준

## OMNCHK1009 실제 옴니 On/Off 카메라·마이크 확인 (2026-10-09 21:25 KST)

```sh
python3 /private/tmp/SG2801-devlogs/OMNCHK1009/snapshot.py 18 before
python3 /private/tmp/SG2801-devlogs/OMNCHK1009/snapshot.py 11 before
python3 /private/tmp/SG2801-devlogs/OMNCHK1009/run-device.py 18 native physical2
python3 /private/tmp/SG2801-devlogs/OMNCHK1009/collect-results.py 18-native-physical2
python3 /private/tmp/SG2801-devlogs/OMNCHK1009/run-device.py 11 native physical2
python3 /private/tmp/SG2801-devlogs/OMNCHK1009/analyze-audio.py
python3 /private/tmp/SG2801-devlogs/OMNCHK1009/snapshot.py 18 after
python3 /private/tmp/SG2801-devlogs/OMNCHK1009/snapshot.py 11 after
python3 /private/tmp/SG2801-devlogs/OMNCHK1009/verify-preservation.py
git diff --check
```

수행 이력입니다. source513/hash가 HUDOVL1009 final과 같아 기존 signed build를 재사용했습니다.18 actual native1PASS/0FAIL/0SKIP 안에서4take(FHD/4K × 옴니 On/Off)가 PASS. 세 입력 live와1080×1440/2160×2880·약30fps·AAC decode를 확인했습니다. 옴니48kHz stereo, 실제 음원 finite/nonzero·clipping0·exact 연속무음0. 녹화 전 epoch warm-up drop32/30은 이유를 별도 확인했고 accepted recording gap0과 혼동하지 않습니다.11은 잠금 guard에서 실행 전 중단. Photos save Off·NoPreferencePersistence/ManualStart로 검사했고 양 preferences/mode-settings 의미 변화0·기존 큐/원본 존재/size/mtime 변화0·삭제0입니다. 서로 다른 시간의 주변 소리4take를 음성/야외 소음의 통제 A/B로 해석하지 않습니다. limits·verification.json·preservation.json·18-actual-media-analysis.json·commands.txt/test.md 참조. 기존 label/xcresult를 덮어쓰지 않습니다.

## IP18OM1009 아이폰18 최신 옴니/HUD 수정본 설치 (2026-10-09 21:08 KST)

```sh
python3 /private/tmp/SG2801-devlogs/IP18OM1009/snapshot.py 18 before
python3 /private/tmp/SG2801-devlogs/IP18OM1009/install.py 18
python3 /private/tmp/SG2801-devlogs/IP18OM1009/snapshot.py 18 after
python3 /private/tmp/SG2801-devlogs/IP18OM1009/verify-preservation.py
git diff --check
```

수행 이력이며 기존 stage를 덮어쓰지 않습니다. HUDOVL1009 최종 signed source513/hash와 executable SHA가 동일해 재빌드·반복 검사 없이 재사용했습니다. 아이폰18 연결/잠금 해제 확인, 설치7.651초/exit0 및 BOKKI CAM1.0.3(18)/com.taption.shotguide readbackPASS. 현재 전후 preferences/mode-settings 의미 변화0, 기존 Application Support JSON125개와 큐/원본 존재·size/mtime 변화0·삭제0. Photos 쓰기/삭제/열거 및 앱 실행 요청0. 실제 옴니 On/Off 촬영·소리/Photos·HUD UI 수락은 OMNASP1009/HUDOVL1009에서 별도 대기입니다. commands.txt·verification.json·preservation.json 및 test.md가 근거입니다. 앱 artifact는 /private/tmp/HZBLK92301-device-derived/Build/Products/Debug-iphoneos/ShotGuide.app입니다.

## HUDOVL1009 / OMNASP1009 위젯 충돌·옴니 비율/합성 오디오 (2026-10-09)

```sh
swift test --package-path /private/tmp/SG2801-devlogs/HUDOVL1009/host --jobs 4
python3 /private/tmp/SG2801-devlogs/HUDOVL1009/build.py
python3 /private/tmp/SG2801-devlogs/HUDOVL1009/run-device.py 11 native r1
python3 /private/tmp/SG2801-devlogs/HUDOVL1009/run-device.py 11 native r2
python3 /private/tmp/SG2801-devlogs/HUDOVL1009/run-device.py 11 ui r1
python3 /private/tmp/SG2801-devlogs/HUDOVL1009/run-device.py 11 ui r2
python3 /private/tmp/SG2801-devlogs/HUDOVL1009/run-device.py 11 native physical1
python3 /private/tmp/SG2801-devlogs/HUDOVL1009/install.py
python3 /private/tmp/SG2801-devlogs/HUDOVL1009/snapshot.py 11 after
# 최종 독립 테스트의 warning 보정 후 다시 build.py, 최종 binary만 11에 설치
python3 /private/tmp/SG2801-devlogs/HUDOVL1009/install.py 11
python3 /private/tmp/SG2801-devlogs/HUDOVL1009/snapshot.py 11 after-r2
python3 /private/tmp/SG2801-devlogs/HUDOVL1009/verify-preservation.py
python3 /private/tmp/SG2801-devlogs/HUDOVL1009/final-audit.py
git diff --check
```

위는 수행 이력입니다. 기존 stage/xcresult를 덮어쓰지 않습니다. 순서 보존까지 반영한 최종 호스트15PASS와 정확한 source parity, 아이폰11 native r2의11PASS/0FAIL/0SKIP을 재사용합니다. native r1의 AVAssetReader fixture 실패는 같은 AVURLAsset을 reader/track에 사용하도록 고쳤고 원래 실패를 보존했습니다. 이후 production 변경은 없고 실제 촬영 전용 독립 테스트만 추가해 컴파일했습니다. UI r1/r2는 runner 인증12 초기화 실패로 요청된 테스트 실행0, physical1은 잠금 guard에서 실행 전 중단됐습니다. 최종 signed source513/drift0, 아이폰11 BOKKI CAM1.0.3(18) 로컬 설치/readback. 아이폰18은 CoreDevice4016/unavailable로 설치/현재 native/UI/사후 snapshot이 대기입니다. 아이폰11 설정 의미 변화0·기존 큐/원본 존재/size/mtime 변화0·삭제0. Photos 쓰기/삭제/열거0이며 통제 입력 영상·렌더 검사는 실제 camera/mic·야외 소리·Photos 수락과 구분합니다. verification.json·review.json·preservation.json·validation-reuse.json·commands.txt/test.md 참조.

후속은 두 기기 잠금/연결 상태를 먼저 확인한 뒤 **새 label/stage**로 `run-device.py <11 또는 18> native physical2` 및 `ui r3`의 미실행 범위를 순차 진행합니다. 현재 source hash가 바뀌면 build/selector를 갱신하고 소유 lock을 사용합니다. 아이폰18 재설치는 현재 binary/source guard와 전후 보존 snapshot을 먼저 확보합니다. 실제 촬영 테스트는 Photos 저장을 꺼 원본·앨범을 보호하며, 새 Photos 저장본 수락은 별도입니다.

## HUDREC1009 녹화 구간 거리·평균 페이스/영상 좌표 및 터치 검증 (2026-10-09)

```sh
swift test --package-path /private/tmp/SG2801-devlogs/HUDREC1009/host --jobs 4
python3 /private/tmp/SG2801-devlogs/HUDREC1009/build.py
python3 /private/tmp/SG2801-devlogs/HUDREC1009/run-device.py 18 native r2
python3 /private/tmp/SG2801-devlogs/HUDREC1009/run-device.py 18 native r3
python3 /private/tmp/SG2801-devlogs/HUDREC1009/snapshot.py 11 before-r2
python3 /private/tmp/SG2801-devlogs/HUDREC1009/run-device.py 11 native r1
python3 /private/tmp/SG2801-devlogs/HUDREC1009/run-device.py 11 native r2
python3 /private/tmp/SG2801-devlogs/HUDREC1009/run-device.py 11 ui r1
python3 /private/tmp/SG2801-devlogs/HUDREC1009/run-device.py 18 ui r5
python3 /private/tmp/SG2801-devlogs/HUDREC1009/install.py
python3 /private/tmp/SG2801-devlogs/HUDREC1009/snapshot.py 11 after
python3 /private/tmp/SG2801-devlogs/HUDREC1009/snapshot.py 18 after
python3 /private/tmp/SG2801-devlogs/HUDREC1009/verify-preservation.py
python3 /private/tmp/SG2801-devlogs/HUDREC1009/final-audit.py
git diff --check
```

위 명령은 **수행 이력**입니다. 기존 stage/xcresult를 덮어쓰지 않으며 후속 검사는 새 stage/label/source guard를 사용합니다. host3PASS·18/11 native고유9PASS·UI고유3PASS, 각 실제 녹화2회 완료/재시작·8위젯 실제 video bounds containment·PiP 실제 UI선택/지도 편집·Speed/Grade 독립 편집을 확인했습니다.18 초기 OCR와 UI터치/접근성 assertion,11 OCR 실패는 보존하고 변경 없는 production/계산/저장 source의 유효 검사를 SHA/역변환 확인 후 재사용했습니다(validation-reuse.json). 최종 source509 drift0/strict signaturePASS·로컬 BOKKI CAM1.0.3(18) 양 설치/readbackPASS. 양 설정 내용/JSON raw SHA 동일,18 설정 mtime만 변경·기존 큐/원본 metadata 변화0·삭제0(설정 JSON 제외). 실제 GPS 위치·이동·새 Photos 저장본/대표님 배치 수락은 별도이며 pending은 temp.md에 유지합니다. verification.json·runtime-recording-readback.json·preservation-interpretation.json·commands.txt/test.md가 근거입니다.


## HUDGRD1009 Dashboard Speed + Grade 검증 (2026-10-09)

```sh
python3 /private/tmp/SG2801-devlogs/HUDGRD1009/snapshot.py 18 before
python3 /private/tmp/SG2801-devlogs/HUDGRD1009/snapshot.py 11 before
python3 /private/tmp/SG2801-devlogs/HUDGRD1009/build.py
python3 /private/tmp/SG2801-devlogs/HUDGRD1009/run-device.py 18 native r1
# r1 accent fixture 중첩만 보정 후 build.py, 실패1개 r2 재실행. production SHA 동일/기존7PASS 재사용.
python3 /private/tmp/SG2801-devlogs/HUDGRD1009/run-device.py 18 native r2
python3 /private/tmp/SG2801-devlogs/HUDGRD1009/run-device.py 18 ui r1
python3 /private/tmp/SG2801-devlogs/HUDGRD1009/install.py
python3 /private/tmp/SG2801-devlogs/HUDGRD1009/snapshot.py 18 after
python3 /private/tmp/SG2801-devlogs/HUDGRD1009/snapshot.py 11 after
python3 /private/tmp/SG2801-devlogs/HUDGRD1009/verify-preservation.py
git diff --check
```

위 명령은 수행 기록이며 **기존 stage/결과를 덮어쓰지 않습니다**. Source507 drift0/signaturePASS,18 native고유8PASS/UI2PASS/0FAIL/0SKIP. Speed9.3KM/H·5.8MPH와 Grade3% 동시 표시·Grade이동/resize·Speed불변·legacy journal 렌더/설정 보존을 검사합니다. 실제 카메라 UI와 고정 GPS fixture, 저장 raster 근거는 실제 이동/새촬영·Photos 수락과 구분합니다. 양 기기 로컬1.0.3(18) 설치/readback 및 설정/mode-settings/기존 원본·큐 metadata변화0/삭제0.11은 잠겨 native/UI 대기입니다. 해제 후 최신 source guard와 새 전후 stage로 동일 scoped 검사를 이어가며 과거 결과를 보존합니다. 이전 HUDSPD1009의 Grade부재 UI 기준은 이번 Speed+Grade 동시 표시로 대체되었습니다. HUDGRD1009/commands.txt·verification.json·preservation.json·validation-reuse.json 및 test.md/temp.md가 최신 근거입니다.

## HUDSPD1009 Dashboard 속도 위젯 검증 (2026-10-09)

```sh
python3 /private/tmp/SG2801-devlogs/HUDSPD1009/snapshot.py 18 before
python3 /private/tmp/SG2801-devlogs/HUDSPD1009/snapshot.py 11 before
swift test --package-path /private/tmp/SG2801-devlogs/HUDSPD1009/host --jobs 4
python3 /private/tmp/SG2801-devlogs/HUDSPD1009/build.py
python3 /private/tmp/SG2801-devlogs/HUDSPD1009/run-device.py 18 native r1
# r1 OCR만 보정해 build.py 후 실패1개 재실행. 기존6PASS/production SHA는 동일합니다.
python3 /private/tmp/SG2801-devlogs/HUDSPD1009/run-device.py 18 native r2
python3 /private/tmp/SG2801-devlogs/HUDSPD1009/run-device.py 18 ui r1
python3 /private/tmp/SG2801-devlogs/HUDSPD1009/install.py
python3 /private/tmp/SG2801-devlogs/HUDSPD1009/snapshot.py 18 after
python3 /private/tmp/SG2801-devlogs/HUDSPD1009/snapshot.py 11 after
python3 /private/tmp/SG2801-devlogs/HUDSPD1009/verify-preservation.py
git diff --check
```

Grade→Speed, 기존 rawgrade ID/위치·크기·schema 유지. host2PASS,18 native고유7PASS(r1 6PASS/단위OCR1FAIL→r2 failed-only1PASS), actual camera+GPS fixture2.58m/s UI2PASS/화면4장. preview/저장에9.3 KM/H·5.8 MPH와 edit 표시, nil/zero 차이를 확인한다. 새촬영/Photos나 실제 이동GPS 측정과 구분한다. signed source507 drift0/signaturePASS, 양 기기 BOKKI CAM1.0.3(18) 설치/readback.11 설정 변화0/잠금으로 native/UI 대기.18은 검사 종료 이후 별도10:38:08~46 실행의 widget/배경/모드 변경과 prefs15키·mode-settings 변화가 일치하며 실행주체 질문 중, 현재값 유지/복원0이다. 원본·큐의 Settings 이외 metadata변화/삭제0. raw preservation와interpretation, verification.json·commands.txt·test.md 참조.11 해제 후 **새 stage** snapshot/현재 source 기준 `run-device.py 11 native r1`·`11 ui r1` 순차 수행; 이전 결과를 덮어쓰지 않는다.

## MAPBGO1009 지도 배경 On/Off 검증 (2026-10-09)

```sh
python3 /private/tmp/SG2801-devlogs/MAPBGO1009/snapshot.py 18 before
python3 /private/tmp/SG2801-devlogs/MAPBGO1009/snapshot.py 11 before
python3 /private/tmp/SG2801-devlogs/MAPBGO1009/build.py
python3 /private/tmp/SG2801-devlogs/MAPBGO1009/run-device.py 18 native r1
python3 /private/tmp/SG2801-devlogs/MAPBGO1009/run-device.py 18 ui r1
python3 /private/tmp/SG2801-devlogs/MAPBGO1009/install.py
python3 /private/tmp/SG2801-devlogs/MAPBGO1009/snapshot.py 18 after
python3 /private/tmp/SG2801-devlogs/MAPBGO1009/snapshot.py 11 after
python3 /private/tmp/SG2801-devlogs/MAPBGO1009/verify-preservation.py
git diff --check
```

signed build r2 PASS/source505 drift0/signaturePASS,18 native10PASS/UI2PASS 및 메뉴/미리보기8스크린샷. 기본On의 이전 cache11 signature·기존 설정/journal을 그대로 읽고 Off cache를 구분한다. Off에서도 실제 도로·경로·marker/출처를 유지하며 양 dock/floating/preview/saved alpha 및 export 띠 제거를 확인했다. real Off snapshot road3814pixel/clear38715of44030pixel. 양 기기 BOKKI CAM1.0.3(18) 로컬 설치/readback·설정/mode-settings 의미 변화0·기존 큐/미디어 존재·size/mtime 변화0·삭제0. Photos 쓰기/삭제0이며 native 저장 raster 근거는 새 Photos 영상 수락과 구분한다.11은 계속 잠겨 native/UI 대기이다. 해제 후 **새 stage** snapshot/최신 source guard로 `run-device.py 11 native r1`·`run-device.py 11 ui r1`을 순차 수행하며 기존 결과를 덮어쓰지 않는다. 대표님 화면/새촬영·Photos/실물 회전 수락은 별도다. MAPBGO1009/commands.txt·verification.json·preservation.json·test.md가 근거이다.

## HUDTAL1009 희미한 디밍 구간 확대 검증 (2026-10-09)

```sh
python3 /private/tmp/SG2801-devlogs/HUDTAL1009/snapshot.py 18 before
python3 /private/tmp/SG2801-devlogs/HUDTAL1009/snapshot.py 11 before
swift test --package-path /private/tmp/SG2801-devlogs/HUDTAL1009/host --jobs 4
python3 /private/tmp/SG2801-devlogs/HUDTAL1009/build.py
python3 /private/tmp/SG2801-devlogs/HUDTAL1009/run-device.py 18 native
python3 /private/tmp/SG2801-devlogs/HUDTAL1009/run-device.py 18 ui
# UI fixture 보정 후 각각 build.py 및 아래 검사를 실행했다. 초기 build/source/log는 r1/r2 파일로 보존했다.
python3 /private/tmp/SG2801-devlogs/HUDTAL1009/run-device.py 18 ui r2
python3 /private/tmp/SG2801-devlogs/HUDTAL1009/run-device.py 18 ui r3
python3 /private/tmp/SG2801-devlogs/HUDTAL1009/install.py
python3 /private/tmp/SG2801-devlogs/HUDTAL1009/snapshot.py 18 after
python3 /private/tmp/SG2801-devlogs/HUDTAL1009/snapshot.py 11 after
python3 /private/tmp/SG2801-devlogs/HUDTAL1009/verify-preservation.py
/Users/u_mo_c/.cache/codex-runtimes/codex-primary-runtime/dependencies/python/bin/python3 /private/tmp/SG2801-devlogs/HUDTAL1009/compare-fade.py
git diff --check
```

host10/native15/UI r3의2PASS. 실제 저장 PNG의1~10% tail65→159px, 빨간 선 추정 거리1.3H alpha0.8→6.7%. 양 경로 alpha 일치/실제 MapLibre5속도 viewport 유지/저장 도킹48조합 및 실제 카메라 세로·가로 영상의 좁은 map drag/resize/screenshot12장을 확인했다. UI r1/r2의 실패를 보존하고 화면 기준 목적 좌표·손잡이 직접 시작/0.25초 press/편집 유지 assertion으로 검사 보정 후 r3 통과. production/native/host source는 이후 변경0이며 재사용 근거는 validation-reuse.json이다.

두 기기 BOKKI CAM1.0.3(18) signed 로컬 설치/readback 완료.11 설정 변화0,18 mode-settings 의미 변화0.18 지도 설정3키는09:45:12~35의 별도 실행 이동/pinch 로그와 일치하며 현재 값 유지/복원0이고 직접 조작 여부는 비동기 확인 중이다. Settings JSON 재직렬화 이외 기존 원본/큐 metadata 변화0·삭제0. raw preservation.json과 preservation-interpretation.json을 함께 읽는다.11은 계속 잠겨 UI/native 대기: 해제 후 새 stage의 snapshot을 만들고 현재 source hash/lock을 확인하여 `run-device.py 11 native r1`·`run-device.py 11 ui r1`을 순차 실행한다. 이전 HUDSOF/HUDDIM/HUDVPT의11 대기는 최신 공통 검사로 확인하며 stale source의 이전 script를 바로 실행하지 않는다. 실제 Photos/실물 회전/사용자 연결감 수락은 별도다. 명령·근거는 HUDTAL1009/commands.txt·verification.json·test.md다.

## HUDSOF1009 디밍 경계 완화·확대 검증 (2026-10-09)

```sh
swift test --package-path /private/tmp/SG2801-devlogs/HUDSOF1009/host --jobs 4
python3 /private/tmp/SG2801-devlogs/HUDSOF1009/build.py
python3 /private/tmp/SG2801-devlogs/HUDSOF1009/run-device.py 18 native
python3 /private/tmp/SG2801-devlogs/HUDSOF1009/run-device.py 18 ui
python3 /private/tmp/SG2801-devlogs/HUDSOF1009/install.py
python3 /private/tmp/SG2801-devlogs/HUDSOF1009/verify-preservation.py
git diff --check
```

host9/native15/UI2PASS. iPhone18의 production SwiftUI·저장 composite alpha, 실제 MapLibre5속도 투영/지도 viewport 유지, 저장 도킹48조합 및 실제 세로·가로 영상의 좁은 map drag/resize/screenshot12장을 확인했다. fade-comparison.json은 이전 HUDDIM1009 저장 mask와 현재 mask를 동일 core에 맞춰 비교한 수치다. signed source505 drift0/signaturePASS, 두 기기 BOKKI CAM1.0.3(18) 로컬 설치/readback 및 설정/원본/큐 보존. iPhone11은 잠겨 UI/native 대기: 해제 후 최신 source hash/lock/current snapshot을 대조하고 `run-device.py 11 native r1`·`run-device.py 11 ui r1`을 순서대로 실행한다. 이전 HUDDIM/HUDVPT의11 검사는 최신 공통 검사를 우선하며 stale source로 이전 script를 바로 실행하지 않는다. 원본 xcresult의 UI 테스트 이름은 재사용한 HUDDIM1009이며 새 source에서 실행한 결과는 HUDSOF1009 폴더에 있다. 실제 Photos/실물 회전/사용자 연결감 수락은 별도다. 명령/근거는 HUDSOF1009/commands.txt·verification.json·test.md.

## HUDDIM1009 지도 축소·양축 디밍 검증 (2026-10-09)

```sh
swift test --package-path /private/tmp/SG2801-devlogs/HUDDIM1009/host --jobs 4
python3 /private/tmp/SG2801-devlogs/HUDDIM1009/build.py
python3 /private/tmp/SG2801-devlogs/HUDDIM1009/run-device.py 18 native
python3 /private/tmp/SG2801-devlogs/HUDDIM1009/run-device.py 18 native r2
python3 /private/tmp/SG2801-devlogs/HUDDIM1009/run-device.py 18 ui
python3 /private/tmp/SG2801-devlogs/HUDDIM1009/install.py
python3 /private/tmp/SG2801-devlogs/HUDDIM1009/verify-preservation.py
git diff --check
```

host8PASS, iPhone18 native14PASS(r1의13개+옛 경계 probe를 고친 r2의1개 재사용)/저장 도킹48조합, 실제 카메라 세로·가로 영상의 좁은 지도 UI2PASS/스크린샷12장. 두 렌더링 경로의 좌우·모서리·상하 fade alpha는4/255 이내로 일치한다. signed source505 drift0/signaturePASS, 양 기기 로컬 BOKKI CAM1.0.3(18) 설치/readback 및 설정·원본·큐 metadata 보존. 실제 Photos 저장본과 실물 폰 회전은 별도다. iPhone11은 잠겨 UI/native 대기이며 새 source hash·lock·현재 snapshot을 확인한 뒤 `run-device.py 11 native r1` 및 `run-device.py 11 ui r1`을 순서대로 실행한다. 기존 result bundle/실패 근거를 덮어쓰지 않는다. 실제 명령/근거는 HUDDIM1009/commands.txt·verification.json·test.md다.

## HUDVPT1009 촬영 HUD 실제 영상 경계 검증 (2026-10-09)

```sh
swift test --package-path /private/tmp/SG2801-devlogs/HUDVPT1009/host
python3 /private/tmp/SG2801-devlogs/HUDVPT1009/build.py
python3 /private/tmp/SG2801-devlogs/HUDVPT1009/run-device.py 18 ui r2
python3 /private/tmp/SG2801-devlogs/HUDVPT1009/run-device.py 18 native
python3 /private/tmp/SG2801-devlogs/HUDVPT1009/install.py
python3 /private/tmp/SG2801-devlogs/HUDVPT1009/verify-preservation.py
git diff --check
```

host7/native2/UI2PASS, iPhone18 실제 카메라 + GPS fixture 세로/가로 영상에서 native 영상 bounds와 map의 top/bottom/drag/resize 비교·screenshot10장. NoPreferencePersistence/RecordingRepeat로 기존 설정·큐를 격리하며 녹화/Photos 쓰기는 요청하지 않는다. signed source505 drift0, 양 기기 로컬1.0.3(18) 설치·readback·설정/원본/큐 metadata 보존. iPhone11은 잠겨 UI/native 대기. 잠금 해제 후 `run-device.py 11 ui r1` 및 `run-device.py 11 native r1`을 순서대로 실행하되 live source hash/lock/새 snapshot을 먼저 대조한다. 이미 존재하는 result bundle 이름을 덮어쓰지 않는다. commands.txt/verification.json/test.md를 기준으로 현재 진행 범위를 구분한다.


## RFC0161006 모드 시작·종료 Task와 lifecycle 세대 검증

기존 CameraSessionRuntime의 CaptureLifecycleTaskCoordinator가 Int generation/ignored startup slot/observed shutdown Task를 단일 소유합니다. 부모3 getter/setter bridge와 deinit route 외 전체 본문은 byte 동일하며4 startup/6 shutdown Task도 body/SHA 동일합니다. 기존 Int/default0·expected generation adopt3·wrapping increment4·모든 current guard·weak-self/상속 actor·cold/warm/stop/suspend/recovery와 value-await drain 순서를 보존합니다. nonisolated startup snapshot/cancel은 Mutex lock 밖에서 Task.cancel합니다. shutdown과 recording-finalization의 완료/대기 수명은 유지합니다.

```sh
swift test --package-path /private/tmp/SG2801-devlogs/RFC0161006/HostCaptureLifecycle --jobs 4
xcodebuild -project ShotGuide.xcodeproj -scheme ShotGuide -configuration Debug -destination generic/platform=iOS -derivedDataPath /private/tmp/HZBLK92301-device-derived -jobs 4 -parallel-testing-enabled NO -skipPackagePluginValidation -skipMacroValidation CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO COMPILER_INDEX_STORE_ENABLE=NO 'OTHER_SWIFT_FLAGS=$(inherited) -Xfrontend -disable-sandbox' build-for-testing
git diff --check
```

같은 실제 owner/native source의7개 테스트가 Task/Observation/Mutex/actor/XCTest로 관찰/ignored·live generation 변경·취소 handler 재진입/detached/반복·교체/미취소·nil snapshot value drain·shutdown chain 순서·deinit startup 취소/shutdown 지속·완료 후 owner 해제를 검증해7PASS/0FAIL/warning0입니다. adapter/stub/sleep polling0. SDK 계약은 이전 동일 SHA readback을 재사용했습니다. iOS 새 runtime/test2파일 SwiftCompile/warning0·변경 bridge/deinit warning0·native test7개 binary 포함을 확인했으며 기기 테스트 실행은0입니다.

iPhone11 capture/save/process/delete terminal 미확인·iPhone18 연결 불가로 설치/실행/종료/촬영/Photos 쓰기0입니다. 두 실기기의 mode/cold/warm/stop/suspend/recovery/late callback·parent UI Observation/프리뷰/저장 수락과 이전 미완료를 유지합니다. 설정/앨범/원본/기존 큐 및 기존 capture/recording-start/finalization owner를 보존했습니다. 성공한 이번 host .build만 제거하고 source/recipe/SHA/log 및 고정 native cache를 유지했습니다. 검증 재실행으로 생성되는 host cache도 성공 후 이 요청의 것만 정리합니다.

명령/결과/정리·source SHA는 /private/tmp/SG2801-devlogs/RFC0161006/commands.txt 및 validation-result.json·contract-comparison-r1.json·observation-contract.json·host-result.json·sdk-readback.json·compiled-native-r1.json·preservation-final.json·temporary-cleanup.json·documentation-preservation.json에 기록합니다.

## RFC0151006 녹화 시작 Task·UUID 수명 검증

녹화 시작 Task와 UUID를 기존 CameraSessionRuntime의 RecordingStartTaskCoordinator 한 객체로 옮겼고 원본 CaptureTaskOwnership은 그대로 재사용합니다. 부모 전체는 선언한7 라우팅 외 동일하며 원본 startRecording/Task와 Creator·오디오·LUT/HUD/저장 본문은5 라우팅 외 동일합니다. install 직접 대입/nil token 무효화, cancel-only의 slot/identity 유지, graph-generation 독립 current finish의 slot 해제/반복 false·stale completion 보호를 유지합니다. 기존 activity 알림은 같은 순서/조건이며 mode/startup/stop/suspend/recovery drain·finalization은 보존합니다.

```sh
swift test --package-path /private/tmp/SG2801-devlogs/RFC0151006/HostRecordingStartLifetime --jobs 4
xcodebuild -project ShotGuide.xcodeproj -scheme ShotGuide -configuration Debug -destination generic/platform=iOS -derivedDataPath /private/tmp/HZBLK92301-device-derived -jobs 4 -parallel-testing-enabled NO -skipPackagePluginValidation -skipMacroValidation CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO COMPILER_INDEX_STORE_ENABLE=NO 'OTHER_SWIFT_FLAGS=$(inherited) -Xfrontend -disable-sandbox' build-for-testing
git diff --check
```

같은 실제 owner/UUID 정책/native test 소스로8개를 호스트에서 실행해8PASS/0FAIL/warning0입니다. 취소 handler slot 재진입/반복·late completion 교체 보호·nil/미취소·snapshot value drain·current finish·detached/deinit·Task가 붙잡은 owner의 완료 후 해제를 실제 Task/Mutex/actor/XCTest로 확인했습니다. adapter/stub/sleep polling0. SDK 계약은 이전 동일 SHA readback을 재사용했습니다. native runtime/test2파일 compile·warning0 및8 test method binary 포함을 확인했으나 기기 테스트 실행은0입니다.

iPhone11 기존 capture/save/process/delete terminal 미확인·iPhone18 연결 불가로 설치/실행/종료/촬영/Photos 쓰기0입니다. 실제 녹화 시작/중단/stop/suspend/recovery·busy/activity·Creator/오디오/LUT/HUD·저장 수락은 두 실기기에서 확인해야 하며 설정/앨범/원본/기존 큐와 이전 미완료를 유지합니다. 성공한 이번 host .build만 삭제하고 source/recipe/SHA/log 및 고정 native cache를 보존했습니다. 검증 재실행은 host cache를 다시 생성하므로 성공 후 이 요청의 cache만 정리합니다.

명령/결과/정리·source SHA는 /private/tmp/SG2801-devlogs/RFC0151006/commands.txt 및 validation-result.json·contract-comparison-r1.json·activity-callback-equivalence.json·host-result.json·sdk-readback.json·compiled-native-r1.json·preservation-final.json·temporary-cleanup.json·documentation-preservation.json에 기록합니다.

## RFC0141006 사진·멀티사진·버스트 Task 수명 검증

CameraCaptureController의 공유 Task/UInt64 generation을 기존 CameraSessionRuntime의 CaptureTaskCoordinator 한 객체로 옮겼습니다. 원래3 촬영 Task closure·6 완료 guard·나머지 부모 본문은 선언한31 라우팅 외 동일합니다. generation은 관찰 가능하고 slot은 관찰 제외입니다. install 직접 대입, invalidate의 증가→취소→nil, 현재 세대 반복 finish=true, 이전 세대=false, deinit/stop/suspend·busy/UI 정리 순서를 유지합니다. nonisolated slot/cancel은 Mutex snapshot 뒤 잠금 밖에서 Task.cancel합니다.

```sh
swift test --package-path /private/tmp/SG2801-devlogs/RFC0141006/HostCaptureTaskLifecycle --jobs 4
xcodebuild -project ShotGuide.xcodeproj -scheme ShotGuide -configuration Debug -destination generic/platform=iOS -derivedDataPath /private/tmp/HZBLK92301-device-derived -jobs 4 -parallel-testing-enabled NO -skipPackagePluginValidation -skipMacroValidation CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO COMPILER_INDEX_STORE_ENABLE=NO 'OTHER_SWIFT_FLAGS=$(inherited) -Xfrontend -disable-sandbox' build-for-testing
git diff --check
```

원본 runtime/native test를 byte 그대로 사용한7개 테스트는 실제 Task/취소 handler 재진입·늦은 완료/교체·세대/반복 완료·detached cancel·install·Observation·owner 해제를 실행해7PASS/0FAIL/warning0입니다. 최초7PASS의 weak var 경고 gate 실패를 보존했고 weak let으로 수정했습니다. 실제 iOS SDK의 Mutex 계약/배포 범위도 readback했습니다. iOS에서는 새 runtime/test2파일 SwiftCompile/warning0·native test7개 binary 포함을 확인했으며 기기 테스트 실행은0입니다.

iPhone11 기존 capture/save/process/delete terminal 미확인·iPhone18 연결 불가로 설치/실행/종료/촬영/Photos 쓰기0입니다. 두 실기기의 실제 사진·멀티사진·버스트/중단/복귀/late result·orientation/haptics·busy/UI·저장 수락과 기존 미완료를 유지합니다. 사용자 설정/앨범/원본/기존 큐를 보존합니다. 이번 성공 host .build만 제거하고 source/recipe/SHA/log·실패 및 고정 native cache를 보존했습니다. 검증을 재실행할 때 host cache는 다시 생성되므로 성공 후 이 요청의 cache만 정리합니다.

명령/결과/실패/정리와 소스 SHA는 /private/tmp/SG2801-devlogs/RFC0141006/commands.txt 및 validation-result.json·contract-comparison-r2.json·host-result.json·host-r1-warning-gate.json·host-warning-correction.json·sdk-readback.json·compiled-native-r1.json·preservation-final.json·temporary-cleanup.json·documentation-preservation.json에 기록합니다.

## RFC0131006 native·LUT/Metal·analysis 프리뷰 분리 검증

CameraPreview6781→4248줄, native507/LUT1331/analysis782줄의3 app 파일을 등록했습니다. renderer 전체 본문은 byte/SHA 동일하고 기존 driver·공유 drawing helper·dual/multicam 모델/표시·frame sink는 세 block 제거 외 byte 동일합니다. 접근/actor/algorithm/queue/Task/state/버퍼/registry 소유자 변경0이며 LUT consumer5/analysis2·pool budget·generation reject/취소·disconnect/deinit·color/geometry/기능을 유지합니다.

```sh
xcodebuild -project ShotGuide.xcodeproj -scheme ShotGuide -configuration Debug -destination generic/platform=iOS -derivedDataPath /private/tmp/HZBLK92301-device-derived -jobs 4 -parallel-testing-enabled NO -skipPackagePluginValidation -skipMacroValidation CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO COMPILER_INDEX_STORE_ENABLE=NO 'OTHER_SWIFT_FLAGS=$(inherited) -Xfrontend -disable-sandbox' build-for-testing
git diff --check
```

이번 unsigned iOS build에서 새3파일 SwiftCompile/warning0, 기존 관련 native test20개 binary 포함을 확인했습니다. test 실행0이며 native/Metal presentation·GPU frame lease/pool·pixels·저장/지연 성공 근거가 아닙니다. app1.0.2(15)·source474 drift0/기존469 SHA 동일·Xcode source 등록 외 resources/settings/version/dependency 변화0입니다. 원본 source ownership/import 검사 본문과7 unchanged manifest parse는 이번 실행 PASS/위반0이며 동일 declared-cycle 근거를 재사용하고 actual resolver는 native build로 확인합니다.

LOG11O1005의 정책/test/manifest SHA와 original host log footer가 동일함을 readback해 기존 bounded pool arithmetic3PASS/0FAIL을 재사용합니다. 이번 swift test/새 테스트/stub/host compiler cache/fixture 생성0입니다. default bound8·consumer13·extreme33/2 순수 계산은 보조 근거이며 renderer가 실제 Vision/GPU consumer를 안전하게 유지하는 수락을 대신하지 않습니다.

첫 선언 감사 스크립트의 leading whitespace가 빈 줄까지 캡처한 집계 오류는 제품 source 변경 없이 정규화/horizontal whitespace로 수정했습니다. whole body는 처음부터 byte 동일했고 r2 감사에서 type/attribute/lock/Task/generation/consumer/teardown을 확인했습니다. 원래 checker/실패 요약·raw whitespace differences·수정 proof를 보존합니다. 완료된 일회성 refactor/check/register/build/finalize script·before/log/snapshot을 덮어쓰거나 재실행하지 말고 필요하면 새 실행 label을 사용합니다.

기기 실행 전 iPhone11 기존 녹화/저장/처리/삭제 terminal readback과 iPhone18 연결·설정/앨범/원본/큐 before 근거를 확보합니다. 두 기기의 native binding/세대 전환/취소/teardown·LUT native↔Metal route/회전/미러/HDR·analysis driver 교체와 선택 overlay·동시 consumer/pool recovery·프리뷰 복귀/저장본/표시 지연·화질을 확인합니다. source 동일성/compile/정책 host PASS를 실기기 기능/화면/저장 성공으로 올리지 않으며 RFC0131006은 temp.md에 유지합니다.

명령/범위/보존/compile/host reuse/실패 수정/정리 readback: /private/tmp/SG2801-devlogs/RFC0131006/commands.txt·validation-result.json·contract-comparison-r2.json·consumer-registration-readback.json·declaration-audit-correction.json·compiled-native-r1.json·preservation-final.json·temporary-cleanup-readback.json 및 test.md RFC0131006.

## RFC0121006 메인 카메라 RAW·LUT·그리드 경로 화면 분리 검증

ShotGuideCameraView5368→4059줄, RAW review/LUT picker·private thumbnail actor/grid path editor3개 파일을 앱에 등록했습니다. 부모 호출/Binding/단일 controller owner·수명·촬영/store/import/설정 mutation은 byte 동일합니다. 새3파일에서 부모-facing View3개의 internal 선언만 private로 복원하면 원래 전체 본문과 동일하며 상태/AppStorage/Binding86개·접근성 식별자63개를 유지합니다. 새로운 정책/의존 계층/소유자0입니다.

```sh
xcodebuild -project ShotGuide.xcodeproj -scheme ShotGuide -configuration Debug -destination generic/platform=iOS -derivedDataPath /private/tmp/HZBLK92301-device-derived -jobs 4 -parallel-testing-enabled NO -skipPackagePluginValidation -skipMacroValidation CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO COMPILER_INDEX_STORE_ENABLE=NO 'OTHER_SWIFT_FLAGS=$(inherited) -Xfrontend -disable-sandbox' build-for-testing
git diff --check
```

이번 unsigned native build에서 새3파일 SwiftCompile/warning0과 기존 RAW/LUT/grid 관련 test9개 binary 포함을 확인했습니다. native test 실행0이며 app version1.0.2(15)·source471 drift0/기존466 SHA 동일입니다. 원본 source ownership/import 검사 본문과7 unchanged manifest parse는 이번 실행 PASS/위반0, 동일 declared dependency cycle 근거는 재사용하고 actual resolver는 native build로 확인합니다. Xcode source 등록 외 resources/settings/version/dependency 변경0입니다.

RFC0111006의 원본 CameraUI 모델/테스트 및 host 사본/test body·CameraContracts 입력 SHA가 같음을 readback해 기존 host6PASS/0FAIL/warning0 근거를 재사용합니다. 이번 swift test 실행/새 테스트/host compiler cache/fixture 생성0입니다. 범위는 실제 Foundation/CoreGraphics layout/accessibility/grid geometry/additive migration/clamp/Codable style이며 UI/정책 stub이 없습니다. 신규 View의 실제 RAW 이미지·LUT pixels/가져오기·Binding/tap·그리드 gesture/저장 수락은 별도입니다. 동일 소스의 검증을 반복하거나 이미 완료된 일회성 refactor/check/register/build/finalize script·before/log/snapshot을 덮어쓰지 말고, 필요할 때 새 실행 label을 사용합니다.

기기 실행 전 iPhone11의 기존 녹화/저장/처리/삭제 terminal readback과 iPhone18 연결·설정/앨범/원본/큐 before 근거를 확보합니다. RAW 지원/미지원/DNG 표시/닫기·프리뷰 복귀, LUT 선택/강도/import/취소/recording guard/thumbnail, grid/path tool/point/move/shape/snap/style/history/취소·오류·저장·재열기와 원본/기존 큐 보존을 두 기기에서 실제 확인합니다. build/compile/기존 host PASS를 화면·RAW/LUT pixels·저장 수락으로 올리지 않습니다. RFC0121006은 temp.md에 유지합니다.

명령·범위·보존·compile·host reuse·정리 readback: /private/tmp/SG2801-devlogs/RFC0121006/commands.txt·validation-result.json·contract-comparison-r1.json·host-reuse-readback.json·compiled-native-r1.json·preservation-final.json·temporary-cleanup-readback.json 및 test.md RFC0121006.

## RFC0111006 CameraControls 설정 패널 책임 분리 검증

호스트6PASS/0FAIL/warning0은 기존 실제 CameraUI layout/accessibility/grid/migration/clamp/Codable 계약의 보조 근거입니다. 원본 CameraUIModels 전체와 기존 CameraContracts 및 원본6개 테스트 body를 사용하며 UI/정책 stub이 없습니다. SwiftUI renderer를 요구하는 기존1개 메서드는 호스트에서 제외했습니다. 신규 View의 실제 화면·Binding/tap·카메라/Photos 수락은 두 실기기에서 수행합니다.

```sh
swift test --package-path /private/tmp/SG2801-devlogs/RFC0111006/HostControlsContracts --jobs 4
zsh /private/tmp/SG2801-devlogs/RFC0111006/audit-source-boundaries.sh
xcodebuild -project ShotGuide.xcodeproj -scheme ShotGuide -configuration Debug -destination generic/platform=iOS -derivedDataPath /private/tmp/HZBLK92301-device-derived -jobs 4 -parallel-testing-enabled NO -skipPackagePluginValidation -skipMacroValidation CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO COMPILER_INDEX_STORE_ENABLE=NO 'OTHER_SWIFT_FLAGS=$(inherited) -Xfrontend -disable-sandbox' build-for-testing
git diff --check
```

CameraControls4082→3395줄, format/aperture/stabilization/grid4패널과 공용 popover chrome5파일을 등록했습니다. 부모 state/gesture/capture/notify/설정 setter 소유권과 원본 state wrapper26개·접근성 식별자79개를 유지합니다. 기존 selection/action/guard/닫기 순서/하드웨어 readback·PhotosPicker current encoding·mode/FPS 정책을 byte 대조하고 click-time mode/settings/isRecording은 부모 Binding으로 전달합니다. source468 drift0/기존461 SHA 동일·Xcode 파일 등록 외 resource/settings/version/dependency 변경0입니다.

첫 iOS r1에서 bounded menu에 필요한 private button style이 원래 파일에 남은 접근 오류를 확인했습니다. style과 문서를 유일한 호출 파일로 옮겨 private/body를 그대로 유지한 r2에서 TEST BUILD SUCCEEDED·새5파일 SwiftCompile/warning0을 확인했습니다. 기존 format/FPS/grid/mode/label native test8개 binary 포함은 compile 근거이며 실행 통과가 아닙니다. 7 unchanged manifest/source-boundary audit는 원본 검사 본문과 SHA를 readback해 재사용했고 actual resolver는 native build로 확인했습니다. app version1.0.2(15), 배포 변경0입니다.

이번 성공 host .build는 제거했으므로 swift test 재실행 시 compiler cache가 재생성됩니다. 완료된 일회성 prepare/refactor/register/check/build/finalize script와 source-before/log/recipe/snapshot을 재실행하거나 덮어쓰지 말고 새 실행 label을 사용합니다. 기존 source/test SHA와 native 제품이 같으면 검증 근거를 재사용합니다. source/recipe/log/hash/실패·수정 근거 및 고정 native cache는 보존합니다.

기기 실행 전 iPhone11의 기존 녹화/저장/처리/삭제 terminal readback과 iPhone18 연결, 사용자 설정/앨범/원본/기존 큐 before 근거를 확보합니다. 두 기기에서 메뉴 위치/스크롤/외부 탭/VoiceOver·설정 변경/메뉴 재열기·녹화 중 차단·mode/FPS/저해상도·하드웨어/SW 조리개·안정화/Horizon·그리드/N×N/overlay photo 선택/취소를 확인합니다. 기존 자료와 큐를 보존하고 build/host PASS를 실제 UI/저장 기능 수락으로 올리지 않습니다. 실기기 수락 전 RFC0111006은 temp.md에 유지합니다.

실행 명령/범위/보존/실패/수정/native compile/host cleanup 근거: /private/tmp/SG2801-devlogs/RFC0111006/commands.txt·validation-result.json·contract-comparison-r2.json·style-boundary-correction.json·compiled-native-r2.json·preservation-final.json·temporary-cleanup.json 및 test.md RFC0111006.

## RFC0101006 앨범 책임·시스템 선택 복사 파일 수명 검증

고유 host18PASS/최종FAIL0: picker9개의 actual Foundation/AVPlayer URL working-file 수명과 기존 phase/activity7·paging2. UIKit import/UIImage만 macOS AppKit/NSImage로 변환한 원본 owner/test를 실행합니다. movie test는 URL 소유권을 위한 PNG fixture이며 동영상 decode/재생 통과를 뜻하지 않습니다. 실제 Photos/iCloud/permission/QR/gesture/UI는 실기기 수락 범위입니다.

```sh
swift test --package-path /private/tmp/SG2801-devlogs/RFC0101006/HostPhotoLibraryOwnership --jobs 4
swift test --package-path /private/tmp/SG2801-devlogs/RFC0101006/HostPhotoLibraryOwnership --jobs 4 --filter PhotoLibraryPickerSelectionTests
zsh /private/tmp/SG2801-devlogs/RFC0101006/audit-source-boundaries.sh
xcodebuild -project ShotGuide.xcodeproj -scheme ShotGuide -configuration Debug -destination generic/platform=iOS -derivedDataPath /private/tmp/HZBLK92301-device-derived -jobs 4 -parallel-testing-enabled NO -skipPackagePluginValidation -skipMacroValidation CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO COMPILER_INDEX_STORE_ENABLE=NO 'OTHER_SWIFT_FLAGS=$(inherited) -Xfrontend -disable-sandbox' build-for-testing
git diff --check
```

store/image/video/playback 전체 본문·generation/취소/요청 옵션·inactivity/KVO·bounded pages/prefetch는 byte 동일입니다. 순수 paging은 기존 CameraCore에 source만 등록했고 enum/static 함수3개만 public입니다. View의 StateObject store/page/playback·item State·권한/QR/gesture 조립은 유지하고 시스템 선택 결과·Task·working copy만 한 StateObject owner에 둡니다. 내부 copied-file operation seam은 provider 원본이 아닌 이번 working copy만 반환합니다. 이를 통해 transfer를 무시하고 늦게 돌아오는 취소/교체/해제 결과도 정리합니다.

RVWFIX1006 controlled regression은 source chunk5개 SHA 일치 후 재사용합니다. denied 포함 picker13분기·progress 뒤15초 초과 정상 완료·정체 timeout/late result reject·ready 이후 failed 정리·stop/교체 후 reject를 확인한 당시 SDK adapter probe이며 실제 Photos/iCloud 수락과 구분합니다. host-r1의 SwiftUI cross-import 누락과 r2의 테스트 weak var 경고2개는 원인·수정 전 source/manifest/log를 보존했습니다. r2에서18PASS, weak let 변경 후 r3에서 picker9PASS/warning0; 변경 없는 정책9개는 SHA readback으로 재사용합니다.

최종 source463 drift0/기존453 SHA 동일. Xcode4 app+1 native source 등록과 CameraCore source1개 등록 외 build settings/resources/version/dependency graph 변경0. package source boundary7manifest/위반0, 동일 선언 cycle 근거 재사용·actual resolver 및 새6파일 SwiftCompile는 unsigned native build에서 확인했습니다. 관련 native test method21개가 binary에 포함됐으며 실기기 실행0입니다. CLEAN71006 당시 없던 Debug/compiler/dependency cache는 이번 native build로 고정 경로에 재생성됐습니다. host .build만 성공 후 삭제했으므로 위 swift test는 compiler 캐시를 다시 생성합니다. 새 실행 label로 검증하고 완료한 일회성 refactor/prepare/check/register/build/finalize script·before/log/snapshot은 재실행하거나 덮어쓰지 않습니다.

기기 실행 전 iPhone11의 기존 녹화/저장/처리/삭제 terminal readback과 iPhone18 연결, 설정/앨범/원본/기존 큐의 before 근거를 확보합니다. 두 기기에서 denied/restricted/limited/authorized 및 시스템 선택 사진/영상·취소/교체/화면 종료, 실제 iCloud 진행/정체/재시도, ready 이후 실패 정리/재시도, 페이지 전환/연속 재생, QR/zoom/drag를 확인합니다. 사용자 원본/설정/Photos/기존 큐는 fixture 정리 대상이 아닙니다. build/host PASS를 실제 화면/Photos 기능 수락으로 올리지 않으며 RFC0101006은 temp.md에 유지합니다.

실행 명령·보존 SHA·범위·실패/수정·native compile·호스트 cleanup 근거는 /private/tmp/SG2801-devlogs/RFC0101006/commands.txt·validation-result.json·compiled-native-r1.json·preservation-final.json·host-source-manifest.json·temporary-cleanup.json 및 test.md RFC0101006에 있습니다.

## CLEAN71006 재생성 파일 정리 후 검증 안내

2026-10-06 리팩토링 후 재생성된 ShotGuide 전용 compiler/debug/dependency cache7곳과 workspace package .build metadata7곳을 삭제했습니다. 삭제14경로 부재·source457 SHA·Git/WIP/HEAD 동일·보호25경로를 readback했습니다. 이전 RFC0091006의 동일 source 검증48 host PASS/unsigned iOS compile을 재사용했으며 정리 검사로 새 build/test를 실행하지 않았습니다.

```sh
python3 /private/tmp/SG2801-devlogs/CLEAN71006/inventory-cleanup.py
python3 /private/tmp/SG2801-devlogs/CLEAN71006/delete-generated.py
python3 /private/tmp/SG2801-devlogs/CLEAN71006/finalize-cleanup.py
git diff --check
```

위 정리 script는 완료된 일회성 실행 기록이며 재실행하지 않습니다. 삭제 목록/부재 근거는 delete-manifest.json·deletions.jsonl·validation-result.json, 보존 비교는 source-before/final.json·protected-before/readback.json입니다. source/recipe/log/실패 및 실기기 근거·archive/IPA/dSYM·기존 미완료 요청은 유지했습니다. 사용자 설정·앨범·원본·기존 처리 큐 및 다른 프로젝트/SDK/runtime/전역 cache는 변경하지 않았습니다.

과거 compile/test 결과는 당시 source/binary SHA와 log에 대한 근거입니다. Debug app/test binary와 package download/cache는 현재 없습니다. 다음 필요 검증에서 새 label로 고정 /private/tmp/HZBLK92301-device-derived의 build-for-testing 및 대상 host package를 재생성합니다. resolved pins는 보존했고 네트워크 의존성을 재다운로드할 수 있습니다. .xctestrun 기록의 binary 경로는 먼저 재빌드해야 유효합니다. 기존 iPhone11 작업 terminal 미확인·iPhone18 연결 불가·실기기 수락 대기는 정리로 완료 처리하지 않습니다.

## RFC0091006 Creator/HUD 독립 화면 분리 검증

기존 정책/geometry와 native persistence/export method로 host48PASS/0FAIL. 실제 CameraContracts/CameraOverlayCore package 및 CameraUI source6개, 원본 Ride HUD layout/model/geometry와 기존 native method8개를 사용합니다. 새 테스트/UI mock을 추가하지 않았으며 UI pixels·키보드 focus·실제 gesture·MapLibre 렌더·카메라 session·저장본은 host PASS 범위에 포함하지 않습니다.

```sh
swift test --package-path /private/tmp/SG2801-devlogs/RFC0091006/HostCameraLeafPolicies --jobs 4
zsh /private/tmp/SG2801-devlogs/RFC0091006/audit-source-boundaries.sh
xcodebuild -project ShotGuide.xcodeproj -scheme ShotGuide -configuration Debug -destination generic/platform=iOS -derivedDataPath /private/tmp/HZBLK92301-device-derived -jobs 4 -parallel-testing-enabled NO -skipPackagePluginValidation -skipMacroValidation CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO COMPILER_INDEX_STORE_ENABLE=NO 'OTHER_SWIFT_FLAGS=$(inherited) -Xfrontend -disable-sandbox' build-for-testing
git diff --check
```

GuideEditorView/단일 StateObject controller owner·화면 조립/상태/지속 설정/큐는 기존 본문 그대로입니다. 이전 source453 중451 SHA 동일, 이동 대상과 app source4개 등록 외 변경0·최종 source457 drift0. 이동된 전체 view 본문은8개 private 선언의 cross-file access 변경만 되돌려 byte 대조합니다. 원래7 manifest가 변경되지 않았음을 확인하고 source ownership/import 검사 본문을 그대로 사용했으며 이전 동일 declared dependency cycle 근거를 재사용했습니다. 실제 resolver는 이번 native build로 확인합니다.

host-r1의 subset 누락은 실제 원본 지도 policy/timeline source2개를 포함해 수정했습니다. Swift6.4의3개 runner를 마지막 결과 하나로 보던 집계 assertion은8/0/16 XCTest와0/24/0 Swift Testing을 합산한 readback으로 바로잡았습니다. 성공한 host-r2 테스트를 재실행하지 않았고 원래 실패·recipe·source hash·실행 log를 보존했습니다. 성공한 이번 host .build만 삭제했고 위 swift test는 이를 재생성합니다. 완료된 refactor/register/prepare/build/finalize 일회성 script·before/log/snapshot은 덮어쓰거나 재실행하지 않습니다.

실기기 실행 전 iPhone11 기존 녹화/저장/처리/삭제 terminal 및 iPhone18 연결과 설정/앨범/원본/기존 큐 before 근거를 확보합니다. 두 기기에서 Creator prompt overlay/independent·single/dual·top/bottom/side·회전/키보드 높이·dimming/색/opacity·recording 편집 guard·TXT1MiB/UTF8/UTF16/교체 확인/취소·cursor/reflow, HUD speedometer/dashboard·지도 compass/opacity·long press/drag/pinch/resize handle·VoiceOver move/resize·편집 종료/레이아웃 persistence·live/export portrait/landscape geometry와 저장본을 수락합니다. controller/session 단일 소유권·기존 capture 기능/품질도 확인합니다. 설치/build/host PASS를 실제 화면/저장 기능 수락으로 바꾸지 않으며 RFC0091006은 실기기 완료 전 유지합니다. 기존 Auto/cadence/검은 frame 항목은 별도 미완료입니다.

## RFC0081006 MultiCamCaptureService 모델·mapper·Dual Aspect adapter 검증

host13PASS/0FAIL: 새 native configuration mapper fixture5·기존 native method8. 실제 macOS AVFoundation/CoreMedia/Foundation/CameraContracts와 원본 model/runtime DTO·method body를 사용합니다. host 사본에서는 unused iOS sessionPreset getter만 iOS conditional로 감쌌으며 native actor/graph/encoder·session preset/UI/실제 저장·진단 IO는 host 범위에 포함되지 않습니다. 기존 native8 method와 새 native5 source를 byte 그대로 재사용했습니다.

```sh
swift test --package-path /private/tmp/SG2801-devlogs/RFC0081006/HostDualCaptureAdapters --jobs 4
zsh /private/tmp/SG2801-devlogs/RFC0081006/audit-source-boundaries.sh
xcodebuild -project ShotGuide.xcodeproj -scheme ShotGuide -configuration Debug -destination generic/platform=iOS -derivedDataPath /private/tmp/HZBLK92301-device-derived -jobs 4 -parallel-testing-enabled NO -skipPackagePluginValidation -skipMacroValidation CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO COMPILER_INDEX_STORE_ENABLE=NO 'OTHER_SWIFT_FLAGS=$(inherited) -Xfrontend -disable-sandbox' build-for-testing
git diff --check
```

기존7 unchanged manifest는 dump-package로 parse하고 원래 source ownership/import 검사 본문을 유지했습니다. 과거 동일 declared graph cycle 근거와 이번 native resolver/build를 함께 확인하며 OpenCV binary 중복 다운로드를 만드는 describe/show-dependencies는 반복하지 않습니다. SourcePolicy host 누락/파일별 import·iOS-only getter 경계 수정은 source-import-repair.json·host-native-only-getter.json에 기록했습니다. 최종 source/recipe는 보존하며 성공한 이번 host .build만 삭제했습니다. 위 swift test는 compiler 출력을 재생성합니다. 완료된 refactor/register/prepare/check/build/finalize 일회성 script와 before/log/snapshot은 재실행·덮어쓰지 않습니다.

실기기 실행 전 iPhone11 기존 작업 terminal readback·iPhone18 연결 상태와 설정/앨범/원본/기존 큐 before 근거를 확보합니다. 새5 fixture와 기존 필요한 multicamera/DualAspect 회귀를 새 label로 실행하고, 두 기기 native 지원/committed graph cost·HW only 기본/명시 SW + HW의 요청/적용/미지원 사유·선택 format/FPS/HDR/bitrate·공통 epoch·원본/오디오·recording start/stop/finishing/admission/teardown/FIFO/callback drain·다음 take/preview 복원·Photos 저장본을 수락합니다. 기존 Auto/cadence/검은 frame 미완료를 리팩토링 통과로 올리지 않습니다. 기존 사용자 작업은 초기화/삭제하지 않고 native compile/host PASS로 RFC0081006을 실기기 완료 처리하지 않습니다.

## RFC0071006 MultiPhotoCaptureService 작업·결과·graph 준비 검증

최종 host38PASS/0FAIL: production operation/coordinator fixture11, graph8, photo delegate5, 기존 제출 gate2/timing5/budget7. 실제 Foundation/CoreMedia/CameraContracts와 production 본문을 사용하되 runtime iOS guard/AVFoundation import를 host SDK-shape adapter로 치환했습니다. graph·photo bytes는 제어된 fixture이며 native 셔터/format 지원/화질/Photos 수락은 별도입니다. 새 native11개 fixture의 host source는 byte 동일하며 카메라 session·Photos 접근이 없습니다.

```sh
swift test --package-path /private/tmp/SG2801-devlogs/RFC0071006/HostMultiPhotoCapture --jobs 4
zsh /private/tmp/SG2801-devlogs/RFC0071006/audit-source-boundaries.sh
xcodebuild -project ShotGuide.xcodeproj -scheme ShotGuide -configuration Debug -destination generic/platform=iOS -derivedDataPath /private/tmp/HZBLK92301-device-derived -jobs 4 -parallel-testing-enabled NO -skipPackagePluginValidation -skipMacroValidation CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO COMPILER_INDEX_STORE_ENABLE=NO 'OTHER_SWIFT_FLAGS=$(inherited) -Xfrontend -disable-sandbox' build-for-testing
git diff --check
```

패키지 검사는 기존7 unchanged manifest dump-package와 원래 source ownership/import 검사 본문을 사용했습니다. 동일 dependency 선언의 과거 cycle 근거와 이번 native resolver/build를 함께 확인하며 describe/show-dependencies binary 중복 다운로드를 반복하지 않습니다. 수정한 adapter 최소 platform/import/fixture 초기화와 source 추출기의 첫 boundary 실패는 RFC0071006에 보존합니다. 성공한 host .build만 정리했고 위 swift test는 source/recipe로 compiler 출력만 재생성합니다. 완료된 refactor/register/prepare/check/build/finalize 일회성 script와 before/log/snapshot을 재실행·덮어쓰지 않습니다.

실기기 실행 전 iPhone11 기존 capture/save/process/delete terminal readback, iPhone18 연결 가능 여부와 사용자 원본/설정/앨범/기존 큐 before 근거를 확보합니다. 새11개 native unit fixture와 기존 opt-in MultiPhotoCaptureTimingTests를 필요한 범위에서 새 label로 실행하고, 두 기기 native supported graph/committed cost·동시 셔터와 timestamp·operation 취소/late callback·역할별 최대 해상도·preview 역할 복원·Photos 저장본/원본 보존을 수락합니다. 기존 물리 timing test의 생성/저장은 explicit opt-in에 한하며 기존 사용자 자료를 지우지 않습니다. generic compile 또는 host PASS로 RFC0071006을 실기기 완료 처리하지 않습니다.

## RFC0061006 DeferredPhotoProcessing manifest·파일·Photos adapter 검증

CameraContracts의 순수 파일/LUT 정책6·production manifest/IO8·주입 Photos writer6의 최종20PASS입니다. store/writer와 native test는 module/root adapter 외 동일합니다. host filesystem 원본/paired는 합성 Data bytes, optional app metadata는 nil fixture의 controlled Codable DTO, live Photos API는 실행 시 실패하는 API-shape stand-in입니다. tests는 주입된 callbacks만 사용하므로 실제 Photos·기기 큐·HEIF/MOV/Live Photo 수락이 아닙니다. macOS에서는 iOS file protection을 실행하지 않았습니다. generic iOS app/native compile과14개 추가/16개 기존 method binary 포함은 실행 PASS와 별도입니다.

```sh
swift test --package-path Packages/CameraContracts --jobs 4 --filter DeferredPhotoFilePolicyTests
swift test --package-path /private/tmp/SG2801-devlogs/RFC0061006/HostPhotoAdapters --jobs 4 --filter 'DeferredPhotoJobStoreTests|DeferredPhotoLibraryWriterTests'
zsh /private/tmp/SG2801-devlogs/RFC0061006/audit-source-boundaries.sh
xcodebuild -project ShotGuide.xcodeproj -scheme ShotGuide -configuration Debug -destination generic/platform=iOS -derivedDataPath /private/tmp/HZBLK92301-device-derived -jobs 4 -parallel-testing-enabled NO -skipPackagePluginValidation -skipMacroValidation CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO COMPILER_INDEX_STORE_ENABLE=NO 'OTHER_SWIFT_FLAGS=$(inherited) -Xfrontend -disable-sandbox' build-for-testing
git diff --check
```

원래 scripts/audit_camera_package_boundaries.sh의 source ownership/import 검사 본문을 유지하고 unchanged7 manifest는 dump-package로 parse했습니다. 과거 동일 dependency 선언 그래프 근거와 이번 native resolver/build를 함께 확인하며 중복 binary download를 만드는 describe/show-dependencies 실행은 반복하지 않습니다. package-audit-result.json과 footer는 실제 parse/소스 검사 범위만 표시합니다.

현재 host/package test .build와 빈 fixture를 정리했고 source/recipe·SHA/log/report·고정 iOS build 제품/의존성은 유지했습니다. 다시 검증할 때 위 swift test를 새 label로 실행하면 compiler 산출물만 재생성됩니다. 완료된 prepare/check/refactor/register/build/finalize 일회성 script와 before/log/snapshot을 재실행·덮어쓰지 않습니다. 첫 checker 분기 extraction 오류는 production 변경 없이 비교 경계만 고쳤고 contract-check-r1-failure.json에 보존합니다.

iPhone11 기존 촬영/저장/삭제 terminal readback과18 연결 가능 확인 뒤 사용자 설정/원본/앨범/기존 큐 before snapshot을 보존하고, 추가14개 native fixture와 기존 DeferredPhotoProcessingTests의 필요한 회귀를 새 label로 실행합니다. 실제 native single/multi-photo 원본/파생·LUT/portrait/합성·Live Photo 식별자/still-image-time/paired video·EXIF/HDR/depth·asset readback/중복 방지·재시도/active 삭제·iOS file protection과 noncritical 선택 품질은 두 기기에서 별도 수락합니다. fixture의 생성 경로만 정리하고 기존 job/원본/실패 자료를 삭제하거나 초기화하지 않습니다. RFC0061006을 실기기 완료로 제거하지 않습니다.

근거는 `/private/tmp/SG2801-devlogs/RFC0061006/commands.txt`, validation-result.json, preservation-final.json, compiled-native-r1.json, contract-comparison.json, source-before/build-r1/final.json, temporary-cleanup.json 및 test.md RFC0061006에 있습니다.


## RFC0051006 DeferredCaptureProcessing journal·단계/경로 정책 검증

기존 CameraContracts의 순수 단계4·경로6 및 격리 root의 실제 journal IO5가 최종15PASS입니다. 호스트 store/schema와 native test는 module/root adapter 외 동일하고, render/telemetry의 일부 nested DTO는 제어된 Codable adapter입니다. macOS 검사에서는 iOS file protection·실제 Photos·앱 처리 큐를 실행하지 않았습니다. generic iOS app/native test compile은 성공했으며 native5개 test method의 binary 포함은 실행 통과와 별도입니다.

```sh
swift test --package-path Packages/CameraContracts --jobs 4 --filter 'DeferredCaptureStagePlanTests|DeferredCaptureJournalPathPolicyTests'
swift test --package-path /private/tmp/SG2801-devlogs/RFC0051006/HostJournals --jobs 4 --filter DeferredCaptureJournalStoreTests
zsh /private/tmp/SG2801-devlogs/RFC0051006/audit-source-boundaries.sh
xcodebuild -project ShotGuide.xcodeproj -scheme ShotGuide -configuration Debug -destination generic/platform=iOS -derivedDataPath /private/tmp/HZBLK92301-device-derived -jobs 4 -parallel-testing-enabled NO -skipPackagePluginValidation -skipMacroValidation CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO COMPILER_INDEX_STORE_ENABLE=NO 'OTHER_SWIFT_FLAGS=$(inherited) -Xfrontend -disable-sandbox' build-for-testing
git diff --check
```

이번 source ownership/import 검사 본문은 원래 scripts/audit_camera_package_boundaries.sh와 같고, unchanged7 manifest를 dump-package로 parse해 중복 binary download를 피했습니다. 기존 dependency 선언 그래프 근거와 이번 native resolver/build를 함께 사용합니다. 전체 감사 스크립트의 describe/show-dependencies를 반복하여 별도 package .build에 대용량 binary를 다시 내려받지 않습니다. package-audit-result.json에 실제 범위를 기록했고 이번 footer도 parse/소스 검사 범위만 표시합니다.

호스트 재검증은 위 package 경로의 swift test를 새 label로 실행합니다. 완료된 prepare/check/build/finalize 일회성 script를 재실행하지 않습니다. native test는 fixture 생성 뒤 standardizedFileURL을 적용하며 파일 탐색은 반환 경로의 원래 정렬과 표준화된 파일 목록/depth를 별도로 확인합니다. macOS alias로 실패했던 r3~r5와 수정 전 bridge compile 실패 r1/r2도 보존합니다. 현재 host/package .build와 empty fixture는 정리되어 compiler 산출물만 재생성하며 host source/recipe·log/SHA는 유지했습니다. 고정 iOS build 제품과 dependency는 유지합니다.

iPhone11 기존 촬영/저장/삭제 terminal readback 및18 연결 가능 확인 뒤, 설정/기존 job/checkpoint/Photos before snapshot을 보존한 상태에서 native DeferredCaptureJournalStoreTests와 기존 DeferredCapture* recovery/backup 경계를 필요한 범위로 새 label에 실행합니다. 실제 original/derived Photos resource·중복 원본 방지·컨테이너/legacy 복구·재시도/active 삭제 보호·파일 보호/HUD backup·noncritical 선택 기능/품질 수락은 두 기기에서 별도 확인해야 합니다. 테스트 fixture는 이번 생성 경로만 삭제하며 사용자 원본/기존 큐를 정리 대상으로 삼지 않습니다. 구현/보조 검증으로 RFC0051006을 완료 제거하지 않습니다.

명령·검증·보존 증거는 `/private/tmp/SG2801-devlogs/RFC0051006/commands.txt`, validation-result.json, preservation-final.json, compiled-native-r1.json, source-before/build-r4/final.json, contract-comparison.json 및 test.md RFC0051006을 따릅니다.


## RFC0041006 CameraProcessing audio/DSP·LUT 책임 분리 검증

기존 CameraQualityCore에 pure stereo fusion을 두고 AVFoundation companion movie·LUT library adapter를 별도 파일로 분리했습니다. 실제 source 공개 API DSP8·host-isolated AVFoundation4/LUT4가 통과했으며 iOS generic build-for-testing도 성공했습니다. host LUT는 원본 cube와 실제 parser/IO/cache를 사용하지만 library root/resource bundle을 새 fixture에 연결하고, audio host는 device identity/diagnostics만 adapter를 사용합니다. 기기 Photos·마이크·UI/저장 수락은 별도입니다.

```sh
swift test --package-path Packages/CameraQualityKit --jobs 4 --filter ClearSceneSelectiveFusionEngineTests
swift test --package-path /private/tmp/SG2801-devlogs/RFC0041006/HostAdapters --jobs 4 --filter AdapterTests
zsh /private/tmp/SG2801-devlogs/RFC0041006/audit-source-boundaries.sh
xcodebuild -project ShotGuide.xcodeproj -scheme ShotGuide -configuration Debug -destination generic/platform=iOS -derivedDataPath /private/tmp/HZBLK92301-device-derived -jobs 4 -parallel-testing-enabled NO -skipPackagePluginValidation -skipMacroValidation CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO 'OTHER_SWIFT_FLAGS=$(inherited) -Xfrontend -disable-sandbox' build-for-testing
git diff --check
```

대상7 manifest와 dependency 선언은 원본 SHA를 보존합니다. r2 audit는 dump-package parse와 원본 source 경계 검사를 실행하며 이전 cycle 근거와 이번 iOS resolver/build를 함께 확인합니다. 기존 full audit는 show-dependencies에서 대용량 binary artifact를 별도 package .build에 재다운로드하므로 이번에는 중복 resolver만 중단했습니다. 실제 범위는 audit-scope.json/audit-result-r2.json을 따르고 원래 footer를 새 dependency-resolution 결과로 해석하지 않습니다.

명령·로그·source SHA·추가 파일과 Xcode 등록 대조는 `/private/tmp/SG2801-devlogs/RFC0041006/commands.txt`, contract-comparison.json, source-before/build-r1/final.json, validation-result.json 및 test.md RFC0041006에 있습니다. 완료 로그/snapshot 이름과 일회성 generator/finalizer는 재사용하지 않습니다. 성공 후 host/package 임시 .build와 합성 fixture는 제거했으므로 host 재검증 시 compiler 산출물만 다시 생성됩니다. source/resource/재현 recipe는 보존했고 고정 iOS DerivedData는 유지합니다.

iPhone11 기존 작업 terminal readback과18 연결 가능 확인 전 앱 종료/설치/실행을 하지 않습니다. 이후 native 기존 ClearScene/unused/final-mix·metadata/취소·LUT 회귀를 새 label로 실행하고, 실제 사용자 선택과 동일 route/PCM/PTS/metadata·preview/저장·import/relaunch를 두 기기에서 별도 수락해야 합니다. 이전 설정·Photos·원본·journal·큐를 유지하며 현재 build/install 단계만으로 RFC0041006을 닫지 않습니다.


## CLEAN61006 재생성 파일 정리 이후 검증 안내

2026-10-06 정리에서 package/host .build와 ShotGuide 고정 DerivedData의 compiler/download/debug 캐시, 정확히 일치한 IPA 압축 해제 사본·source가 있는 host 실행파일·Python bytecode·합성 fixture·stale module을 제거했습니다. source428개·기존 변경/HEAD·배포 archive/IPA/dSYM·실기기/실패 증거·검증 source/log/report는 보존했습니다. 일부 과거 binary/unpacked 경로는 이제 존재하지 않으며 삭제 목록은 `/private/tmp/SG2801-devlogs/CLEAN61006/delete-manifest-phase1.json` 및 delete-manifest-phase2.json에 있습니다.

이전 PASS 기록은 당시 SHA·로그에 대한 근거입니다. 다시 실행할 때는 새 label로 host 실행파일/패키지 및 고정 `/private/tmp/HZBLK92301-device-derived`의 build-for-testing을 생성합니다. package download cache도 지워 pinned dependencies를 다시 내려받을 수 있습니다. 완료된 r1/r2 builder/finalizer와 snapshot/log 이름을 재사용하지 않습니다. 파일 정리 검사에서는 캐시를 다시 만드는 build/test를 실행하지 않고 source SHA·133경로 부재·보호 archive/IPA/dSYM·HEAD/Git·disk readback을 확인했습니다.

build11 중간 Release app/extension3개는 archive와 실행 UUID가 일치하지 않아 dSYM과 함께 남겼습니다. test-run configuration·ProfileData·실기기 원본/xcresult·미완료 before snapshot은 캐시로 취급하지 않았습니다. 실기기 설정/앨범/처리 큐와 기존 미완료 항목은 유지합니다. 정리 명령은 `/private/tmp/SG2801-devlogs/CLEAN61006/commands.txt`, 결과는 validation-result.json 및 test.md CLEAN61006에 있습니다.

## RFC1231006 권장 상위 1~3번 첫 책임 분리 검증

설정 observation/debounce 조정자, Photos import/대기 저장소, 오디오 producer/UI를 분리했습니다. 기존 profile serialize/restore·pending schema/경로·직렬 gate/cache·renderer 본문을 대조하고 최근 RVWFIX1006 수정5개를 SHA로 보존했습니다. 호스트 PASS는 coordinator4·기존 audio8·제어된 Photos6의 총18건입니다. Photos/metadata는 host stand-in, root는 이 요청의 새 fixture이며 실제 앨범·iCloud·기기 수락은 별도입니다.

실제 실행은 `/private/tmp/SG2801-devlogs/RFC1231006/commands.txt`와 execution.jsonl에 있습니다. 아래는 최신 source의 범위별 재검증 명령입니다. 완료 로그/snapshot을 덮어쓰거나 r1/r2 builder/finalizer를 재실행하지 말고 새 실행 label을 사용합니다.

```sh
swift test --package-path /private/tmp/SG2801-devlogs/RFC1231006/HostRefactor --jobs 4 --filter 'CameraModePreferencesCoordinatorTests|ExistingAudioWaveformTests'
swift test --package-path /private/tmp/SG2801-devlogs/RFC1231006/HostRefactor --jobs 4 --filter PhotoLibraryImportOwnershipTests
zsh Scripts/audit_camera_package_boundaries.sh
xcodebuild -project ShotGuide.xcodeproj -scheme ShotGuide -configuration Debug -destination generic/platform=iOS -derivedDataPath /private/tmp/HZBLK92301-device-derived -jobs 4 -parallel-testing-enabled NO -skipPackagePluginValidation -skipMacroValidation CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO 'OTHER_SWIFT_FLAGS=$(inherited) -Xfrontend -disable-sandbox' build-for-testing
git diff --check
```

audit r1은7manifest·cycle0·금지 ownership/import0이며 source가 같아 재사용합니다. unsigned native r1/r2의 TEST BUILD SUCCEEDED, 최신 binary의 추가4 method 포함, 새6파일 경고0과 source drift0을 기준으로 합니다. observation/audio r1의12PASS와 Photos r2의6PASS 이후 새 test weak-reference 스타일 정리만 하여 observation r2의4PASS 및 native r2로 다시 확인했습니다. Photos r1의 async assertion 컴파일 오류는 fixture에서 수정했고 생산 본문은 바꾸지 않았습니다. 기기 실행/설치0·새 배포0입니다.

iPhone 11 terminal 상태 미확인·18 연결 불가로 실기기 수락은 대기합니다. 기존 처리/촬영/삭제가 끝났다는 readback 후 설정 저장/복원·모드 전환, native/paired/processed photo와 영상 Photos 저장·실패 복구/중복 방지·큐 보존, audio mode/route/reset 및 실제 표시를 두 기기의 로그/저장본/UI로 확인합니다. 모든 source가 같은 기존 순수 정책 검증은 재사용하고, 기존 실패/미완료 ID를 이 구조 변경으로 PASS 처리하지 않습니다. 근거는 test.md RFC1231006 및 `/private/tmp/SG2801-devlogs/RFC1231006/validation-result.json`입니다.

## RVWFIX1006 리뷰 지적 4건 수정 — 2026-10-06

호스트 대상 회귀16PASS/0FAIL(앨범 phase/activity7·DeviceHealth9)와 생산 함수/분기 어댑터 회귀를 확인했습니다. 저전력/nominal·fair·serious/메모리 normal·warning12조합은 합성 완료, thermal/memory critical3조합은 대기입니다. 시스템 선택 항목 우선 표시13분기, ready→failed 정리/stop 이후 늦은 실패 차단, 실제 타이머에서16.764초 진행 후 사진 완료·정체15.114초 timeout/late callback 차단을 확인했습니다. 제어된 renderer/Photos/player 어댑터이며 실제 이미지 품질·iCloud·Photos·기기 기능 수락은 아닙니다.

```sh
swift test --package-path ShotGuideCameraKit --jobs 4 --filter 'PhotoLibraryLoadPhaseTests|DeviceHealthKitTests'
python3 /private/tmp/SG2801-devlogs/RVWFIX1006/make-regressions.py
python3 /private/tmp/SG2801-devlogs/RVWFIX1006/build-device.py
python3 /private/tmp/SG2801-devlogs/RVWFIX1006/finalize-fix.py
git diff --check
```

r1의 package audit7manifest·cycle0·금지 ownership/import0, 고정 DerivedData/단일 Xcode/jobs4 build-for-testing의 `TEST BUILD SUCCEEDED`와 source drift0이 기준입니다. 수정한 source5개 외 기존417개 SHA는 동일합니다. 앱·추가 native 회귀4건은 **unsigned 컴파일만** 확인했고 실제 기기 실행은0입니다. 새 순수 활동 정책은 CameraCore의 기존 PhotoLibraryLoadPhase.swift에 두어 새 package/타깃/의존성을 추가하지 않았습니다. 완료 r1 로그/probe/snapshot은 덮어쓰지 않고 새 실행이 필요하면 새 label을 사용합니다.

아이폰11 녹화·저장 terminal 상태가 확인되지 않았고18은 연결 불가이므로 설치/종료/새 native 검사를 하지 않았습니다. terminal readback을 확보한 다음 같은 source의 서명 빌드와 두 기기의 실제 picker 권한·iCloud 진행·재생 오류·합성/Photos 수락을 별도로 확인해야 합니다. 기존 사용자 설정·앨범·처리 큐·배포15/심사 기록은 유지합니다. 근거는 test.md RVWFIX1006 및 `/private/tmp/SG2801-devlogs/RVWFIX1006/validation-result.json`, album-result-r1.json, composition-result-r1.json, host-counts-r1.json, compiled-native-r1.json, source-build-r1.json, commands.txt/execution.jsonl입니다.

## RELAPP1006 최신 소스 배포 검증 — 2026-10-06

아이폰18은 사용자 연결 불가로 설치를 대기합니다. 최종 아이폰11 native 지연/녹화 회귀1PASS, HEVC1080p 시험3파일 전체 decode/audio, 설정 의미 변화0을 확인했습니다. clean main 소스의 archive/서명/HealthKit 제거·IPA·처리VALID·Internal 그룹/테스터·심사15 WAITING_FOR_REVIEW까지 API/web readback했습니다. 설치/빌드와 다른 기능의 수락은 구분합니다. 아래는 이번에 실행한 명령이며 완료 label/xcresult/before snapshot은 재실행하거나 덮어쓰지 않습니다. 추가 검사는 새 label로 진행합니다.

```sh
python3 /private/tmp/SG2801-devlogs/RELAPP1006/run-module-validation.py
python3 /private/tmp/SG2801-devlogs/RELAPP1006/run-validation.py build release15
python3 /private/tmp/SG2801-devlogs/RELAPP1006/run-validation.py native 11 action-release15 release15
python3 /private/tmp/SG2801-devlogs/RELAPP1006/export-results.py action-release15 11
python3 /private/tmp/SG2801-devlogs/RELAPP1006/return-normal.py release15 action-release15 11
python3 /private/tmp/SG2801-devlogs/RELAPP1006/run-release.py
python3 /private/tmp/SG2801-devlogs/RELAPP1006/poll-processing.py
python3 /private/tmp/SG2801-devlogs/RELAPP1006/finish-internal-release.py
python3 /private/tmp/SG2801-devlogs/RELAPP1006/cancel-old-review.py
python3 /private/tmp/SG2801-devlogs/RELAPP1006/poll-cancellation.py
python3 /private/tmp/SG2801-devlogs/RELAPP1006/replace-build.py
python3 /private/tmp/SG2801-devlogs/RELAPP1006/submit-latest-review.py
python3 /private/tmp/SG2801-devlogs/RELAPP1006/review-readback.py
```

archive helper는 기존 ASC credential을 사용하며 명령 기록에는 값을 마스킹합니다. 최종 API/web 결과와 수행된 label은 `test.md` RELAPP1006 및 해당 artifact JSON을 기준으로 판단합니다. 생성된15 앱과 archive의 source hash가 같아야 하며 이후 문서만 수정하는 커밋은 소스 검증을 재사용합니다.

## QRPHOTO106 사진 QR 링크 — 2026-10-06

아이폰11만 대상으로 최종r3 QR native9PASS/FAIL0/SKIP0, 기존 앨범 회귀6PASS/2SKIP(실제 Photos 영상 opt-in 검사 미실행), URL 정책 host3PASS입니다. native QR 검사에는 실제 Vision으로 생성 QR 이미지의 8방향·JPEG/파일·복수 QR·텍스트/무코드·취소/이전 사진 결과를 확인합니다. 원본 Photos 요청의 local-first/current·명시적 다운로드·늦은 callback 취소는 request adapter 회귀이며 실제 iCloud 전송 성공이 아닙니다. 생산 SwiftUI 사진 화면의 링크 버튼은 기기 mounted fixture PNG로 확인하고, 실제 앨범 사진 선택/버튼 터치→브라우저는 사용자 수락을 분리합니다. 사진을 인식하는 것만으로 URL을 열거나 Photos에 새 사진을 쓰지 않습니다.

```sh
swift test --package-path ShotGuideCameraKit --jobs 4 --filter PhotoQRCodePayloadTests
python3 /private/tmp/SG2801-devlogs/QRPHOTO106/run-validation.py build r3
python3 /private/tmp/SG2801-devlogs/QRPHOTO106/run-validation.py native 11 qr-r3 r3
python3 /private/tmp/SG2801-devlogs/QRPHOTO106/export-results.py qr-r3 11
python3 /private/tmp/SG2801-devlogs/QRPHOTO106/run-validation.py native 11 album-r3 r3 PhotoLibraryPlaybackTests
python3 /private/tmp/SG2801-devlogs/QRPHOTO106/export-results.py album-r3 11
python3 /private/tmp/SG2801-devlogs/QRPHOTO106/return-normal.py r3 album-r3 11
git diff --check
```

기존 완료 label/snapshot/xcresult를 덮어쓰지 않습니다. 위 helper는 native 테스트 host의 카메라·처리 큐 시작과 설정 저장을 격리하며 같은 DerivedData/단일 Xcode만 사용합니다. 자동 검사는 합성 이미지/가짜 Photos callback이며 실제 QR 인쇄물 촬영 성공이나 외부 링크 수락으로 확대하지 않습니다. 명령·소스 SHA·기기 픽셀·리뷰는 `/private/tmp/SG2801-devlogs/QRPHOTO106/`와 `test.md`.

## ACTLAT1006 액션/High 미리보기 지연 — 2026-10-06

최종r5 source417 SHA drift0, host11PASS 및 iPhone11 실제 카메라 benchmark1PASS+MultiCam 전환1PASS/FAIL0/SKIP0입니다.11은 선택format의 Action5·preview4·lowLatency6을 지원하지 않으므로 preview standard1/recording High3을 별도로 확인합니다. 일반Video/Creator single/Enhanced의 capture→callback 중앙값 약1.58초→77.7ms(약95.08% 감소), 실제HEVC1080p3파일 전체decode 및 generation 재구성/전용proxy 제거 시 main recording connection 유지입니다. 사용자 출근 지시 이후11만 검증했으며18 중간r2 실패/부분 결과는 최종Action5 통과 근거가 아닙니다. GPU 화면 presentation·실제 사용자 체감/화각,4K/60fps/HDR·dual SW+HW 및 강제 optional commit-failure 복구는 별도 수락입니다.

```sh
swift test --package-path ShotGuideCameraKit --jobs 4 --filter VideoStabilizationPolicyTests
python3 /private/tmp/SG2801-devlogs/ACTLAT1006/run-validation.py build r5
python3 /private/tmp/SG2801-devlogs/ACTLAT1006/run-validation.py native 11 benchmark-r5 r5
python3 /private/tmp/SG2801-devlogs/ACTLAT1006/export-results.py benchmark-r5 11
python3 /private/tmp/SG2801-devlogs/ACTLAT1006/analyze-results.py 11 benchmark-r5
python3 /private/tmp/SG2801-devlogs/ACTLAT1006/run-validation.py native 11 multicam-r5 r5 testACTPER1005MultiCameraAppliesChoicesAndKeepsFormatsOnWarmReuse
python3 /private/tmp/SG2801-devlogs/ACTLAT1006/export-results.py multicam-r5 11
python3 /private/tmp/SG2801-devlogs/ACTLAT1006/return-normal.py r5 multicam-r5 11
git diff --check
```

이미 완료된 label/before snapshot/xcresult는 재실행하거나 덮어쓰지 않습니다. 추가 검사 전 terminal readback과 사용자 기기 범위 지시를 확인하고 새label을 씁니다. native는 CameraRestricted/NoPreferencePersistence/PerformanceManualStart/ProcessingQueueManualStart/PerformanceStabilization로 기존 UI 카메라/처리 큐·설정과 격리하며 Photos 저장을 끕니다. 기준은 source-build-r5.json, validation-result.json, final-preservation.json, commands.txt·review-r5.md이며 편의상 빌드 성공이나 preferred 요청값만으로 실제 fast preview 적용을 인정하지 않습니다.11이 지원하는 standard1을 표시 전용 연결에 적용하며 녹화는 High3/Action5 선택 정책을 유지합니다.

## APRDET1006 조리개 정밀 조절·iris — 2026-10-06

최종 r4 source410 SHA drift0·host 정책3PASS·11/18 native fixture각3PASS입니다. native fixture는 SwiftUI iris 픽셀/텍스트/크기 검사이며 실제 앱 터치/물리 렌즈 효과 검증과 다릅니다. ImageRenderer의 UIKit Slider placeholder를 실제 UI로 사용하지 않습니다. 두 XCUITest runner의 automation 초기화 timeout은 본문0건이며 기능 PASS가 아닙니다. 같은 실패를 재시도하기 전에 OS 자동화 상태/사용자 실UI 확인을 확보합니다. r4는 이전 popup 높이 기대값만 변경되었으며 앱/패키지/native fixture는 동일한 r3 실행 결과를 재사용합니다. temp.md의 APRDET1006 수락 항목을 유지합니다.

```sh
swift test --package-path ShotGuideCameraKit --jobs 2 --disable-sandbox --filter ApertureControlScaleTests
python3 /private/tmp/SG2801-devlogs/APRDET1006/run-validation.py build r4
python3 /private/tmp/SG2801-devlogs/APRDET1006/install.py r3 11
python3 /private/tmp/SG2801-devlogs/APRDET1006/run-validation.py native 11 final-r3 r3
python3 /private/tmp/SG2801-devlogs/APRDET1006/install.py r3 18
python3 /private/tmp/SG2801-devlogs/APRDET1006/run-validation.py native 18 final-r3 r3
python3 /private/tmp/SG2801-devlogs/APRDET1006/return-normal.py r3 final-r3
```

실행 전에 기존 label의 완료 readback을 확인합니다. 같은 xcresult/before snapshot을 덮어쓰지 않고 재검사시 새label을 쓰며 한 기기/빌드씩 진행합니다. 전체 명령·fixture 화면·설정/큐 보존은 `/private/tmp/SG2801-devlogs/APRDET1006/commands.txt`·`validation-result.json`·`final-preservation.json`을 따릅니다.


과거 날짜별 검증 기록은 `git show 4b5e4f6:docs/development-validation.md`로 본다. 과거 성공을 현재 소스의 성공으로 쓰지 않는다. 규칙은 [engineering-rules.md](engineering-rules.md).

## 실행 기본 — SIMRUL1003

- 앱 검증은 아래 iPhone 11 Pro·iPhone 18 Pro Max 두 실기기를 기본으로 하고 기기별 결과를 기록한다. 한 기기의 연결/잠금 문제는 미실행으로 남기며 자동으로 시뮬레이터를 만들지 않는다.
- simulator 기기 생성·runtime 다운로드/설치 **전에** 용도·대상·예상 추가 용량·정리 범위를 설명하고 사용자 확인을 받는다. 과거 승인이나 이 문서의 명령 예시 자체는 새 생성의 승인이 아니다.
- 사용한 용도가 끝나면 결과 요약을 보존하고 임시 기기·이번에 추가한 runtime/다운로드·그 용도의 simulator build/cache/runner/xcresult/첨부/로그를 폐기한다. 실기기 산출물·배포 파일·소스·사용자 원본·다른 작업의 공유 자원은 보존한다. 삭제 범위·종료 시점·정리 readback은 [engineering-rules.md §10](engineering-rules.md#10-실기기-기본시뮬레이터-사전-확인과-폐기--simrul1003)을 따른다.

## RTPIPH1006 공식 하드웨어 live PIP/HUD 및 화면 캡처 대안 — 2026-10-06

최종r12 source405개를 빌드/설치/native/실제 녹화 사이에 SHA256으로 비교합니다. 빌드21.448초, 두 기기 native각6PASS/0FAIL/0SKIP이며 xcresult 실제 건수를 확인합니다. 호스트 pairing9+screen quality4 정책 검사는 해당 정책의 변경 없는 hash로 재사용합니다. 실제 take의 live/deferred 사유, 하드웨어 encoder/GPU, 요청/적용 포맷, Photos 전체 decode/audio/PTS와 종합 saved-media 수락은 각각 기록하며 하나의 성공으로 합치지 않습니다. 최신 실제 결과와 미실행 범위는 [test.md](../test.md)의 RTPIPH1006과 artifact validation-result.json을 따릅니다.

```sh
swift test --package-path ShotGuideCameraKit --jobs 4 --filter 'RealtimeVideoPairingPolicyTests|ScreenPiPQualityPolicyTests'
python3 /private/tmp/SG2801-devlogs/RTPIPH1006/run-validation.py build r12
python3 /private/tmp/SG2801-devlogs/RTPIPH1006/install.py r12 11
python3 /private/tmp/SG2801-devlogs/RTPIPH1006/run-validation.py native 11 final-r12 r12
python3 /private/tmp/SG2801-devlogs/RTPIPH1006/install.py r12 18
python3 /private/tmp/SG2801-devlogs/RTPIPH1006/run-validation.py native 18 final-r12 r12
xcrun xcresulttool get test-results summary --path /private/tmp/SG2801-devlogs/RTPIPH1006/11-final-r12.xcresult --format json
xcrun xcresulttool get test-results summary --path /private/tmp/SG2801-devlogs/RTPIPH1006/18-final-r12.xcresult --format json
python3 /private/tmp/SG2801-devlogs/RTPIPH1006/record-realtime.py launch 18 final-4k-hw-r12 r12
python3 /private/tmp/SG2801-devlogs/RTPIPH1006/record-realtime.py read 18 final-4k-hw-r12 r12
python3 /private/tmp/SG2801-devlogs/RTPIPH1006/record-realtime.py launch 11 final-hw-r12 r12
python3 /private/tmp/SG2801-devlogs/RTPIPH1006/record-realtime.py read 11 final-hw-r12 r12
python3 /private/tmp/SG2801-devlogs/RTPIPH1006/record-realtime.py launch 18 final-hw-r12 r12
python3 /private/tmp/SG2801-devlogs/RTPIPH1006/record-realtime.py read 18 final-hw-r12 r12
python3 /private/tmp/SG2801-devlogs/RTPIPH1006/return-normal.py r12 final-r12
git diff --check
```

위 명령은 검증 범위의 목록이다. 재실행 전 저장된run의 terminal readback을 확인하고 새label을 사용하며 기존 before snapshot/xcresult를 덮어쓰지 않는다. native는 CameraRestricted/NoPreferencePersistence/PerformanceManualStart/ProcessingQueueManualStart로 실제 카메라와 옛 큐를 격리하며 H264/HEVC 마지막 프레임, raw 공통 epoch/대기 PCM, 실제4K planar 비대칭 도착·byte budget 반환, validGPS MapLibre 픽셀/누락 지도 fallback을 검사한다. 실제 녹화는 HW only·high·선택 bitrate·HDR off·효과 off의10초 hold이며 serious에서 시작 전 온도 대기하는 짧은 probe 조건을 제품의 noncritical 품질 축소로 해석하지 않는다.

ScreenCaptureKit은 iOS27 API/사용자 OS picker를 따르고 선택 raster보다 작은 native preview를 upscaling하지 않는다. r11의18 강제 screen 대안은 rasterBelowSelection으로 원본+deferred 저장됐으며 picker/SCStream 성공 검사는 아니다. r12는 screen adapter/policy가 그대로여서 source 영향 근거로 이 rejection을 재사용한다. AAC packet의 음수 priming PTS는 skip samples/MOV edit와 audible timeline으로 판정한다. 기기에서 Photos resource 전체를 AVAssetReader로 읽으며10MB 이상 파일의 호스트 복사 생략은 장치 decode 생략을 뜻하지 않는다. 검은 원본 프레임, 실제 화면/동적 GPS,60fps/HDR·effects 및 완전한 screen 캡처는 별도 수락이다. 원본·옛 큐·사용자 설정을 보존하고 검증 종료 뒤 일반 앱 실행과 의미 값 readback을 남긴다.

## MCPREV1006 두 카메라 녹화 중 preview cadence — 2026-10-06

근거는 `/private/tmp/SG2801-devlogs/MCPREV1006/validation-result.json`·commands.txt입니다. 최종r4 build5.837초/399source SHA drift0·두 기기 actual native각3PASS/0FAIL/0SKIP입니다. exit0이었던r3 native 실행0건은 거부하고 새 PBX Sources 등록 후 실행 건수까지 확인했습니다. FHD30 HW/SW 각기기·18 4K30 실제 녹화의100ms 초과 도착 지연0/copy failure0/pressure drain0이며 steady SW GPU completion 약29–30fps입니다. callback/KVO/GPU completion과 실제 화면 presentation을 구분합니다.

```sh
python3 /private/tmp/SG2801-devlogs/MCPREV1006/run-validation.py build r4
python3 /private/tmp/SG2801-devlogs/MCPREV1006/run-validation.py native 11 final-r4 r4
python3 /private/tmp/SG2801-devlogs/MCPREV1006/run-validation.py native 18 final-r4 r4
xcrun xcresulttool get test-results summary --path /private/tmp/SG2801-devlogs/MCPREV1006/11-final-r4.xcresult --format json
xcrun xcresulttool get test-results summary --path /private/tmp/SG2801-devlogs/MCPREV1006/18-final-r4.xcresult --format json
python3 /private/tmp/SG2801-devlogs/MCPREV1006/run-actual-series.py 11 final-hw-r4 final-sw-r4
python3 /private/tmp/SG2801-devlogs/MCPREV1006/run-actual-series.py 18 final-hw-r4 final-sw-r4 final-4k-hw-r4
python3 /private/tmp/SG2801-devlogs/MCPREV1006/record-preview.py launch 18 final-4k60-hw-r4 r4
python3 /private/tmp/SG2801-devlogs/MCPREV1006/record-preview.py read 18 final-4k60-hw-r4 r4
python3 /private/tmp/SG2801-devlogs/MCPREV1006/return-normal.py r4 final-r4
python3 /private/tmp/SG2801-devlogs/MCPREV1006/analyze-results.py
git diff --check
```

native는 CameraRestricted/NoPreferencePersistence/PerformanceManualStart/ProcessingQueueManualStart로 실제 카메라·옛 큐를 격리하고 blocked writer/ordered pressure/8·10-bit 보존을 검사합니다. 실제10초 recording probe는 `SHOTGUIDE_RECORDING_ACCEPTANCE`의 opt-in `-ShotGuideUITestRecordingPreviewCadence`와NoPreferencePersistence를 사용하고 HW only 기본/SW 명시 선택을 구분합니다. 해당 source/profile의 유효한 검사를 중복 실행하지 않습니다. r4 총6take/18Photos가 생성됐으나 실제 검은 frame 때문에 full saved-media validator는 모두failed이며 밝은 scene/사용자 화면 수락은 대기입니다.18 4K60요청은 적용/실제30fps fallback으로60수락에서 제외했습니다. realtime PIP는map snapshot unavailable로deferred 합성을 수행했고 start/stop source stall/Horizon enabled의 새 수락과 구분합니다. 두 기기 일반 실행 복귀 후 prefs/mode 의미 변화0·기존18 failed queue 의미 변화0입니다. Photos/기존 원본을 삭제하지 않았으며 simulator/Git/배포 mutation은 없습니다.

## SHUSIL1006 / PORTEN1006 셔터음 비교·한국어 상태 리소스 — 2026-10-06

근거는 `/private/tmp/SG2801-devlogs/SHUSIL1006/validation-result.json`·commands.txt입니다. configured native 비교는 실제 전면 Photo/Portrait Natural/High-key Mono를 기기당3회 촬영하고 full HEIF decode·요청/실제4032×3024·quality3·Live Photo=false·무음 지원/적용값을 읽습니다. portrait rendering은 deferred로 넘기고 Photos 저장을 끄므로 실제 효과 최종 저장/청취 통과가 아니며 기존 앨범에 무효과 인물 fixture를 넣지 않습니다. 두 기기 모두 suppression supported/enabled=false입니다. 기존 후면 최대 사진·Photos 근거는 변경 없는 경로의 PHFAST1006 r6 기록을 재사용합니다.

```sh
python3 /private/tmp/SG2801-devlogs/SHUSIL1006/run-validation.py build r1
python3 /private/tmp/SG2801-devlogs/SHUSIL1006/install.py r1
python3 /private/tmp/SG2801-devlogs/SHUSIL1006/run-validation.py native 11 final-r1 r1
python3 /private/tmp/SG2801-devlogs/SHUSIL1006/read-results.py 11 final-r1
python3 /private/tmp/SG2801-devlogs/SHUSIL1006/run-validation.py native 18 final-r1 r1
python3 /private/tmp/SG2801-devlogs/SHUSIL1006/read-results.py 18 final-r1
python3 /private/tmp/SG2801-devlogs/SHUSIL1006/return-normal.py r1 final-r1
git diff --check
```

native opt-in은 `SHOTGUIDE_TEST_NATIVE_SHUTTER_READBACK=1`, CameraRestricted·NoPreferencePersistence·PerformanceManualStart·ProcessingQueueManualStart입니다. 해당 비교와 기존 HEIF/JPEG 안전 설정/미지원 재사용 설정 해제 테스트를 각3PASS/0FAIL/0SKIP으로 확인했습니다. 최종 r1 build18.835초·397source SHA drift0·두 기기 일반 실행 복귀·settled 설정 차이0·옛18 failed queue 의미 차이0입니다. 앱의 실제 Korean Bundle에서도 ready 상태가 `Portrait · effects ready`로 조회됐으며 실제 사람 ready 배지 PNG/소리 측정은 미실행입니다. 미지원 강제 무음은 SDK exception 조건이므로 수행하지 않았고 SHUSIL1006·SHMUTE1005에 제한을 유지합니다. simulator·앨범 생성/삭제·Git/배포 작업은 없습니다.

## PHFAST1006 최대 고화질 사진 저장 — 2026-10-06

근거는 `/private/tmp/SG2801-devlogs/PHFAST1006/validation-result.json`·commands.txt입니다. r0 baseline와r6 final은 기기당5실제 셔터(최대4:3 3회/16:9 2회)이며 저장 구간은 메타정보 추가 시작→필요한 모든 Photos ID 확인입니다. 최종11 actual4032×3024·18 actual8064×6048, HEIF·quality3·각7Photos exact resource/full decode·픽셀/파일 SHA·방향/색/EXIF/GPS를 확인했습니다.48MP native 촬영/장면 변화는 저장 코드만의 개선으로 합산하지 않습니다. host4PASS와 native각3PASS/0FAIL/0SKIP·r6 build9.151초/397source SHA drift0입니다.

```sh
swift test --package-path Packages/CameraQualityKit --jobs 4 --filter EncodedPhotoMetadataWriterTests
python3 /private/tmp/SG2801-devlogs/PHFAST1006/run-validation.py build r6
python3 /private/tmp/SG2801-devlogs/PHFAST1006/install.py r6
python3 /private/tmp/SG2801-devlogs/PHFAST1006/run-validation.py native 18 final-r6 r6
python3 /private/tmp/SG2801-devlogs/PHFAST1006/read-results.py 18 final-r6
python3 /private/tmp/SG2801-devlogs/PHFAST1006/run-validation.py native 11 final-r6 r6
python3 /private/tmp/SG2801-devlogs/PHFAST1006/read-results.py 11 final-r6
python3 /private/tmp/SG2801-devlogs/PHFAST1006/return-normal.py r6 final-r6
python3 /private/tmp/SG2801-devlogs/PHFAST1006/analyze-results.py r6
git diff --check
```

`run-validation.py`는 source manifest를 전후 비교하고 동시 Xcode 작업을 막으며 고정DD/jobs4를 사용합니다. 실기기 fixture는 `-ShotGuideUITestNoPreferencePersistence`·CameraRestricted·PerformanceManualStart·ProcessingQueueManualStart와 `SHOTGUIDE_TEST_MAX_PHOTO_SAVE=1`/`SHOTGUIDE_TEST_PHOTO_BATCH_RECOVERY=1`/`SHOTGUIDE_TEST_PHOTO_LOSSLESS_EXPECTED=1`을 요구합니다. production `.quality`/최대 사진과 같은 조건으로 세션 초기화 뒤1초를 측정 구간 밖에 두고 매번 실제 최대 크기를 강제합니다.18 r5 cold12MP 결과는48MP 통과에서 제외하고 PHMAXA1006에 기록했습니다. 새 fixture 실행은 신규 Photos를 생성하므로 유효한 기존 검증을 재사용하며 사용자 삭제 지시 없이 시험 Photos를 지우지 않습니다.

batch failure/replay는 명시 opt-in의 own synthetic2Photos로 실패·journal 유지·개별 저장·동시 replay 동일 ID를 검증합니다. 옛 처리 큐는 자동 시작하지 않습니다. 최종 두 기기의 시험 후 prefs/mode JSON 변화0·일반 실행 복귀를 확인했습니다.11의4초 시점 startup flag만 이후 `final-r6-normal-settled-preservation.json`에서false/의미 변화0을 확인했고,18 옛 failed job은 URL 컨테이너 정규화 외 변화0입니다. RAW/Live Photo/Portrait/LUT/Horizon/MultiPhoto의 최대 성능은 이 plain-photo 통과에 포함하지 않습니다. simulator 생성/배포 archive 갱신은 없으며 동일 xcresult의 summary/export는 순차 수행합니다.

## CRTPOS1006 프롬프터 배치·디밍 — 2026-10-06

근거는 `/private/tmp/SG2801-devlogs/CRTPOS1006/validation-result.json`·commands.txt입니다. host3PASS는 정책/test hash가 같아 재사용했고 최종r11의 실제 UI를 두 기기 각각1PASS/0FAIL/0SKIP(싱글/듀얼 두 레이아웃,44pt/비중첩/디밍 값 복원)로 새로 검사했습니다.16 PNG는 `ui11/18-r11-attachments/`에 있습니다. 명시FHD30 fixture이며 일반11 자동 최대 듀얼 비용 실패의 해결 검사는 아닙니다(CRTMCH1006).

```sh
swift test --package-path ShotGuideCameraKit --jobs 4 --filter CreatorPromptPresentationTests
python3 /private/tmp/SG2801-devlogs/CRTPOS1006/run-validation.py build r11
python3 /private/tmp/SG2801-devlogs/CRTPOS1006/install.py r11
python3 /private/tmp/SG2801-devlogs/CRTPOS1006/run-validation.py native 11 ui-final-r11 r11
python3 /private/tmp/SG2801-devlogs/CRTPOS1006/return-normal.py r11
python3 /private/tmp/SG2801-devlogs/CRTPOS1006/run-validation.py native 18 ui-final-r11 r11
python3 /private/tmp/SG2801-devlogs/CRTPOS1006/finish-preservation.py
python3 /private/tmp/SG2801-devlogs/CRTPOS1006/analyze-results.py
```

기기용 빌드29.138초/395source SHA drift0·두 기기 설치/일반 실행 복귀를 확인했습니다.11 초기 기준·18 최신 UI 직전 기준의 prefs/mode JSON 변화0, 기존18 failed job도 URL 컨테이너 rebase 외 변화0입니다.18 초기00:18 기록의15/2차이는 중간 일반 세션의 모드 변경과 함께 보존했고 임의 복원하지 않았습니다.18 최신 full log 전송 실패 부분 파일은 수락에 쓰지 않습니다. 새 셔터/Photos 시험은 없으며 pose 주입과 실제 손 회전 수락을 구분합니다. 동일 xcresult의 summary/export는 내부 DB 변환 때문에 직렬 실행합니다. Debug fixture는 프로젝트의 실제 SHOTGUIDE_RECORDING_ACCEPTANCE 조건도 사용하며 일반 실행/Release에는 적용되지 않습니다.

## CRTSAV1005 Creator 싱글 저장 — 2026-10-05~06

근거는 `/private/tmp/SG2801-devlogs/CRTSAV1005/validation-result.json`·`commands.txt`·`validation-reuse-r7.json`입니다. host 정책2PASS와 변경 없는r4 native각2PASS(H264/HEVC/HLG crop·선택 효과/옛 job)를 재사용하고 final-r7의 실제 Creator/Video FHD30 녹화는 두 기기각2회 새로 검사했습니다. 선택LUT8Photos도 소스/영향 검사 후 재사용합니다. 기기용 빌드는 직렬·고정DD·jobs4이며 source393 SHA drift0입니다.

```sh
python3 /private/tmp/SG2801-devlogs/CRTSAV1005/run-validation.py build final-r7
python3 /private/tmp/SG2801-devlogs/CRTSAV1005/run-recording.py 11 creator final-creator-r7 final-r7
python3 /private/tmp/SG2801-devlogs/CRTSAV1005/run-recording.py 18 creator final-creator-r7 final-r7
python3 /private/tmp/SG2801-devlogs/CRTSAV1005/read-recording.py 11 final-creator-r7
python3 /private/tmp/SG2801-devlogs/CRTSAV1005/inspect-media.py 11 final-creator-r7
python3 /private/tmp/SG2801-devlogs/CRTSAV1005/compare-native-photos.py 11 final-creator-r7
python3 /private/tmp/SG2801-devlogs/CRTSAV1005/return-normal.py final-r7 final-video-r7 final-video-r7b
python3 /private/tmp/SG2801-devlogs/CRTSAV1005/analyze-results.py
```

위 명령은 실행 근거이며 사용자의 현재 촬영을 중단하는 재실행 지시가 아닙니다. 후속 시작은 기존 probe terminal/own queue empty·busy/recording false와 기기 잠금 상태를 확인한 뒤 진행합니다. final Video label은11 `final-video-r7b`,18 `final-video-r7`입니다. 정밀 판정은 Photos 원본 전체AVdecode/codec/raster/실제FPS/오디오/길이·검은 프레임·PTS 및 선택 효과와 옛 큐 보존입니다.4K60 cadence 불일치는 CRTFPS1006에 남으며 해당 결과를60fps 저장 속도 개선으로 쓰지 않습니다. 노출 상한 후보는 제거됐습니다. Debug14 개발 앱과 기존 배포14 archive를 구분합니다.

## MPFAST1005 멀티포토 세 센서 native 촬영·시차 — 2026-10-05

`/private/tmp/SG2801-devlogs/MPFAST1005/validation-result.json`·commands.txt·source-build-final-r5a.json이 최종 근거입니다. host21PASS, journal native3PASS, 두 기기 final-r5 native 각각1PASS/각9native12MP decode·마지막3Photos 저장/재출력·JPEG coding payload/ICC 동일입니다. 최종 기기용 빌드는26.066초/391SHA drift0입니다. 이전 native 서비스와 같은 명시12MP 설정으로 각3회 비교했으며 native timestamp와 callback/request 시각, 메모리 원본 완료와 Photos 저장 시간을 구분합니다.11 촬영 중앙값2.943→2.362초·시차1.960→0.894초,18 촬영1.960→2.018초·시차1.264→0.824초입니다.18 전체 촬영 속도 개선과 완전 동시 노출은 주장하지 않습니다.

```sh
swift test --package-path ShotGuideCameraKit --jobs 4 --filter 'MultiPhotoCaptureTimingPolicyTests|MultiPhotoCaptureSubmissionGateTests|MultiPhotoHardwareBudgetPolicyTests|MultiPhotoProductionResultPolicyTests'
python3 /private/tmp/SG2801-devlogs/MPFAST1005/run-validation.py build final-r5a
python3 /private/tmp/SG2801-devlogs/MPFAST1005/run-validation.py native 18 final-r5 final-r5a
python3 /private/tmp/SG2801-devlogs/MPFAST1005/analyze-results.py
```

native fixture는 명시 `SHOTGUIDE_MULTIPHOTO_TIMING_RUN`이 없으면 skip하며 CameraRestricted/NoPreferencePersistence/Performance/ManualStart로 기존 큐/설정을 격리합니다. SAVE=1은 마지막3native 사진을 실제 Photos에 추가하므로 유효한 검사를 불필요하게 반복하지 않습니다. 새 측정은 고유 label/xcresult 경로를 사용하고 fresh 잠금·기존 Camera/Photos 권한을 확인합니다. 일반 no-args 복귀·설정 의미 변화0·기존18 queue 변화0입니다. 실제 UI/손 동작·HEIF 처리본/합성·장시간은 별도 수락입니다. 시험 Photos는 보존하며 SOAK244 삭제 승인을 재사용하지 않습니다. baseline을 위한 소스 임시 교체/복구 hash와 실패한 실험도 같은 폴더와 test.md에 있습니다.

## HUDSAV1005 HUD 저장 정책·실촬영 Photos 검증 — 2026-10-05

최종 `/private/tmp/SG2801-devlogs/HUDSAV1005/validation-result.json`·source-build-r4.json·commands.txt가 기준입니다. r4 기기용 빌드/source334 drift0, host5PASS와 r2 두 기기 native각6PASS를 재사용했습니다. native 이후에는 명시 opt-in repeat probe만 변경(validation-reuse-r4.json), 실제 r4 두 기기 각각2회/Photos6개를 새로 검사했습니다. 같은 조건의 성공 검사를 다시 실행하지 않습니다. 정확한 Xcode 명령은 build-r4.sh와 run-native*-r2.sh에 있습니다.

```sh
swift test --package-path ShotGuideCameraKit --jobs 4 --filter RideHUDRecordingOutputPolicyTests
zsh /private/tmp/SG2801-devlogs/HUDSAV1005/build-r4.sh
python3 /private/tmp/SG2801-devlogs/HUDSAV1005/install-r4.py
python3 /private/tmp/SG2801-devlogs/HUDSAV1005/run-recording-r4.py 11
python3 /private/tmp/SG2801-devlogs/HUDSAV1005/run-recording-r4.py 18
python3 /private/tmp/SG2801-devlogs/HUDSAV1005/read-recording.py 11 r4
python3 /private/tmp/SG2801-devlogs/HUDSAV1005/read-recording.py 18 r4
python3 /private/tmp/SG2801-devlogs/HUDSAV1005/inspect-media.py 11
python3 /private/tmp/SG2801-devlogs/HUDSAV1005/inspect-media.py 18
```

read-recording.py는 최신 report의 terminal 상태를 먼저 확인하고 정확한 run의 작은 resource만 복사합니다. CoreDevice의10MB 이상 파일 전송 실패가 관찰돼 큰 actual4K 원본의 전체 복사는 반복하지 않았습니다. 작은 PIP 사본과 device-side 전체 AV decode/audio/PTS를 구분합니다. 실패한 초기 report를 통과로 재분류하지 않았습니다. 사용자 설정/큐를 보존한 NoPreferencePersistence + RecordingRepeat 격리와 source hash gate를 쓰고, 작업 완료 후 no-args 복귀를 확인했습니다. UI 실제 터치·움직이는 GPS/compass·앱 강제 종료 뒤 처리/전체 품질 수락은 별도입니다.

## ACTPER1005 안정화 후속 검증 — 2026-10-05

현재 로컬 개발본의 근거는 `/private/tmp/SG2801-devlogs/ACTPER1005/verification-result.json`, `host-test-counts.json`, `validation-reuse.json`, `native11-r9-evidence.json`, `native18-r9-evidence.json`입니다. 실행했던 명령은 다음과 같으며 같은 소스·조건의 유효한 검사를 다시 실행할 필요는 없습니다.

```sh
swift test --package-path ShotGuideCameraKit --jobs 4 --filter 'VideoStabilizationPolicyTests|SingleCameraPreview(Route|FrameDelivery)PolicyTests'
swift test --package-path ShotGuideCameraKit --jobs 4 --filter MultiCamFormatPlanCacheTests
swift test --package-path ShotGuideCameraKit --jobs 4 --filter MultiCamCaptureRecorderTests
python3 /private/tmp/SG2801-devlogs/ACTPER1005/run-validation-r12.py build
python3 /private/tmp/SG2801-devlogs/ACTPER1005/run-native-r9.py 18
python3 /private/tmp/SG2801-devlogs/ACTPER1005/run-native-r9.py 11
```

호스트 34 PASS와 최종 native 각 2 PASS는 actual stabilization/원본 파일·timestamp·취소·종료/재시작 경계의 근거입니다. 검사 중 전경 유지가 필요하며 잠금·연결/진행 중 Photos 삭제를 확인한 뒤 한 기기씩 수행합니다. 파일은 attachment로 보존하고 Photos에 쓰지 않습니다. 서로 다른 source manifest/resultBundlePath를 섞거나 기존 xcresult를 덮어쓰지 않습니다. 추출 프레임과 ffprobe는 `analyze-native-evidence.py`로 정리했습니다. same-scene Apple Action 화질 비교와 실제 PIP/HUD/오디오·Photos/UI 수락은 별도입니다. 로컬 Debug 1.0.2(14)는 제출된 Release 14 archive와 다른 소스입니다.

## RELPKG1005 배포 당시 검증 — 2026-10-05

명령·실패·최종 결과는 `/private/tmp/SG2801-devlogs/RELPKG1005/commands.txt`, `execution.jsonl`, `host-counts.json`, `validation-result.json`, `release-verification.json`, `testflight-api-readback.json`, `final-git-readback.json`으로 확인합니다. 파일 생성 전 상태를 완료로 간주하지 않습니다. 최신 버전/빌드 선택은 `chosen-build.json`, 이전 배포는 아래 역사 섹션을 따릅니다.

```sh
python3 /private/tmp/SG2801-devlogs/RELPKG1005/run-host.py
python3 /private/tmp/SG2801-devlogs/RELPKG1005/run-validation.py build
python3 /private/tmp/SG2801-devlogs/RELPKG1005/run-validation.py native18
# native11은 SOAK301005 exact244 삭제 완료 readback이 선행해야 합니다.
python3 /private/tmp/SG2801-devlogs/RELPKG1005/run-release.py
python3 /private/tmp/SG2801-devlogs/RELPKG1005/poll-processing.py
python3 /private/tmp/SG2801-devlogs/RELPKG1005/finish-internal-release.py
```

native 검사는 `CameraRestricted/NoPreferencePersistence/Performance/ManualStart` 인자로 격리하고 실행 전후 preference를 비교합니다. 파일 fixture 인코딩·CoreVideo/Metal 검사는 실제 촬영과 구분하며, 실제 MultiPhoto 시험은 메모리 원본만 사용해 Photos에 추가하지 않습니다. XCTest 결과와 별도 JSON readback을 함께 판정합니다. TFINT82901은 API relation·상태·설명뿐 아니라 내부 그룹/테스터 화면의 최신 빌드 노출 확인까지 필요합니다.

## FINREV1003 과거 회귀·배포 근거 — 2026-10-03

- 고정 DerivedData는 아래와 같이 하나만 사용하고 Xcode 작업은 직렬 실행합니다. 호스트 SwiftPM 테스트는 `--jobs 4`로 제한했습니다.
- 최근 명령·테스트·빌드·서명·ASC readback: `/private/tmp/SG2801-devlogs/FINREV1003/commands.txt`와 같은 디렉터리의 `verification-status.md`.
- 호스트: `swift test --package-path <Packages/CameraContracts | Packages/CameraOverlayKit | Packages/CameraQualityKit | ShotGuideCameraKit> --jobs 4`. macOS 제외 테스트와 iOS 실행을 구분합니다.
- 과거 Simulator 검증: 당시 ShotGuide scheme `build-for-testing` 뒤 생성된 `.xctestrun`으로 `test-without-building`했습니다. 2026-10-03 `SIMDEL1003` 정리로 과거 simulator xcresult·스크린샷·runner·로그는 삭제했으며, 결과·명령 요약은 `/private/tmp/SG2801-devlogs/SIMDEL1003/retained-verification-evidence.json`·`metadata-classification.json`·`additional-retained-evidence.json`에 보존했습니다. 새 source 목록을 추가할 때 Package.swift의 명시적 `sources`를 확인합니다. 이 과거 이력은 simulator 재생성/재실행 승인이 아닙니다.
- 기기: native 테스트는 synthetic media/queue/clock 범위입니다. 촬영 버튼 손조작·저장본의 실제 품질은 대표님 실기기 확인 게이트를 유지합니다.
- Release archive: `ci/ExportOptions-AppStore.plist`는 upload destination입니다. 검증용 IPA export가 필요하면 artifact 디렉터리에 export destination의 옵션 사본을 만들고, 서명된 앱·확장 HealthKit 부재/GPU entitlement/버전·iPhone family·Watch 제외와 dSYM UUID를 검사한 뒤 업로드합니다. 인증값은 실행 argv로만 전달하고 명령 기록에는 마스킹합니다.
- 처리 완료 빌드는 `BOKKI CAM Internal`(기존 ShotGuide Internal, 동일 그룹 ID)에 연결하고 API 관계 + 웹 그룹 목록 + 테스터 화면 최신 빌드 노출을 모두 readback합니다. 진행 중인 심사 제출은 별도 사용자 요청 없이 변경하지 않습니다.
- ASC 빌드 선택은 build number만으로 확정하지 않습니다. altool Delivery UUID와 build ID, preReleaseVersion(앱 버전), uploadedDate를 함께 대조한 뒤 안내·그룹을 변경합니다. 같은 번호의 과거 버전이 조회될 수 있습니다. FINREV1003은1.0.2(12)/`64a0410a-a506-40aa-bc0d-2505baac4673`로 대조 완료했습니다.

## 기기
| 기기 | CoreDevice ID | 비고 |
|---|---|---|
| iPhone 11 Pro (A13, iPhone12,3) | `00008030-001628201AD2802E` | 성능 기준기 |
| iPhone 18 Pro Max | `00008160-000E195A1140000A` | 가변 조리개(f/1.48–4.0), iOS 27 |

ID가 바뀌었으면 `xcrun devicectl list devices`로 다시 확인한다.

## 앱 빌드 (Debug, 기기용)
```sh
cd "/Users/u_mo_c/Documents/BOKKI Cam"
pgrep -fl "xcodebuild.*HZBLK92301"   # 비어 있어야 함
xcodebuild -project "BOKKI CAM.xcodeproj" -scheme "BOKKI CAM" \
  -destination 'generic/platform=iOS' -configuration Debug \
  -derivedDataPath /private/tmp/HZBLK92301-device-derived \
  -skipPackagePluginValidation -skipMacroValidation -allowProvisioningUpdates \
  'OTHER_SWIFT_FLAGS=$(inherited) -Xfrontend -disable-sandbox' \
  build > /private/tmp/SG2801-devlogs/<name>.log 2>&1
grep -E "BUILD (SUCCEEDED|FAILED)| error:" /private/tmp/SG2801-devlogs/<name>.log | sort -u
```
Release 확인은 같은 명령에서 `-configuration Release`만 바꾼다.

## 설치·실행
```sh
APP=/private/tmp/HZBLK92301-device-derived/Build/Products/Debug-iphoneos/ShotGuide.app
xcrun devicectl device install app --device <ID> "$APP"
xcrun devicectl device process launch --device <ID> com.bokkiyaw.cam
```
`BSErrorCodeDescription = Locked`면 설치는 됐고 기기 잠금 때문에 실행만 실패한 것이다.

## 진단 로그
복사·파싱은 [engineering-rules.md §8](engineering-rules.md). 모드 전환 시간은 `camera_mode_change_requested`(fields `from`/`to`) → 다음 `camera_start_ready` 또는 `camera_warm_reconfiguration_ready`/`multicam_warm_reconfiguration_ready`의 `log_host_seconds` 차이.

## 호스트 테스트

MAPDIR1005 지도 방향 검사: `swift test --package-path ShotGuideCameraKit --jobs 4 --filter 'RideHUDMapDirectionPolicyTests|RideHUDMapCameraPolicyTests'`. 앱 통합 테스트 목록과 두 실기기 native 실행 명령은 `/private/tmp/SG2801-devlogs/MAPDIR1005/native-test-identifiers.json`과 run-native*-r4.sh를 따른다. 일반 native host에는 CameraRestricted/NoPreferencePersistence/ManualProcessingQueue를 적용해 원본·기존 큐를 보존한다. 실제 compass 센서 검사는 기존 위치 권한일 때만 실행하고 새 권한을 요청하지 않는다. 위치/course fixture, 실제 sensor readback, UI 터치, Photos 저장 영상을 각각 분리 판정한다. UI automation 초기화 실패는 본문0이며 같은 실패를 반복하지 않는다.
```sh
swift test --package-path Packages/CameraContracts --jobs 4
swift test --package-path ShotGuideCameraKit --jobs 4 # iOS 전용 테스트는 macOS에서 제외됨
```
iOS 전용 로직은 기본적으로 앱의 실기기 native 테스트로 확인합니다. 아래 시뮬레이터 명령은 사전 승인된 용도가 있을 때만 쓰는 예시입니다. `SIMDEL1003` 정리 직후 simulator 기기·런타임은 0개였으며, 새 runtime/device 준비 전에 반드시 SIMRUL1003에 따라 사용자 확인을 받아야 합니다. 용도 종료 후 기기·추가 runtime·그 용도의 생성 산출물을 폐기합니다.
```sh
cd ShotGuideCameraKit
xcodebuild -scheme ShotGuideCameraKit-Package \
  -destination 'platform=iOS Simulator,name=<시뮬레이터>' \
  -derivedDataPath /private/tmp/HZBLK92301-device-derived -parallel-testing-enabled NO test
```

## 실기기 UI 테스트
기기 잠금 해제와 UI Automation 허용이 필요하다. 암호/허용 화면에서 멈추면 "테스트 본문 0건 실행"으로 기록한다.
```sh
xcodebuild -project "BOKKI CAM.xcodeproj" -scheme ShotGuideUITests \
  -destination "platform=iOS,id=<ID>" -derivedDataPath /private/tmp/HZBLK92301-device-derived \
  -allowProvisioningUpdates -skipPackagePluginValidation -skipMacroValidation \
  'OTHER_SWIFT_FLAGS=$(inherited) -Xfrontend -disable-sandbox' build-for-testing
```

## 저장본 판정
Photos 사본을 받아 방향·해상도·FPS·길이·오디오 트랙·검은 프레임을 확인한다(`ffprobe`/AVFoundation). 증거는 `/private/tmp/SG2801-devlogs/` 또는 `build/validation/<ID>/`에 두고 `test.md`에 경로를 남긴다.

## 녹화 시작 오류 복구 — RECICL1005

RECICL1005 대상 host 명령은 `swift test --package-path ShotGuideCameraKit --jobs 4 --filter 'CaptureTaskOwnershipTests|CaptureSessionCoordinatorTests'`와 CameraContracts의 `BluetoothInputDiscoveryPolicyTests|AudioRoutingPolicyTests`다. Debug recording acceptance의 `-ShotGuideUITestRecordingStartRecovery`는 mounted controller의 Creator countdown 중 synthetic runtime notification을 넣어 generation 변경 후 `pendingRecordingStart=false`를 확인한 뒤 실제 녹화/Photos 반복 검사를 진행한다. `-ShotGuideUITestRecordingResolution <width>x<height>`는 명시 요청이며 기존 framing 정규화 후 적용값·Photos raster를 별도로 대조한다. `-ShotGuideUITestNoPreferencePersistence`를 포함하고 기존 PhotoKit 처리 완료 gate를 확인한다. UI automation 없이 진행할 수 있으나 터치 검증으로 기록하지 않는다. 명령과 최종18 Cine/Video Photos 사본은 `/private/tmp/SG2801-devlogs/RECICL1005/`에 있다.11은 기존 `Documents/RECICL1005/` run의 완료 파일 readback 전 재설치·종료·중복 실행하지 않는다.

## Hosted test class 소유 — RELPKG1005

ShotGuideTests는 앱과 같은 Swift package product를 정적으로 다시 링크하지 않습니다. Debug `BUNDLE_LOADER`는 실제 앱 구현이 있는 `$(BUILT_PRODUCTS_DIR)/ShotGuide.app/ShotGuide.debug.dylib`이며 `TEST_HOST`는 실행 파일입니다. Debug dylib를 끄거나 test target에 직접 package product를 되붙이면 이 계약을 다시 검증합니다. package 소스 테스트는 기존 호스트 명령으로, 앱 통합은 두 실기기의 native test로 검사합니다. 실제 로드 로그의 `implemented in both` 경고0과 앱/test symbol 소유를 함께 확인합니다.

CRTPVW1005는 UI 화면에서 미리보기 영상 자체가 상단 공간을 채우는지 확인합니다. 테두리·accessibility frame만 커진 결과를 완료로 판정하지 않습니다. UI의 injected landscape pose는 실제 손 회전의 증거가 아니며 저장 해상도/품질을 변경하지 않습니다. 최신 실행 명령·xcresult·스크린샷은 `/private/tmp/SG2801-devlogs/RELPKG1005/round8/`에 있습니다.

## CINALB1006 — Photos 앨범 재생·로컬/cloud 안내
- 보조 정책: `swift test --package-path ShotGuideCameraKit --jobs 2 --disable-sandbox --filter PhotoLibraryLoadPhaseTests`.
- 실기기 대상: `ShotGuideTests/PhotoLibraryPlaybackTests`. 실제 Photos 검사에는 `SHOTGUIDE_TEST_ALBUM_PLAYBACK=1`을 명시. 이미 부여된 readWrite/limited 권한만 사용하고 접근 권한을 새로 요청하거나 촬영/저장/삭제/다운로드하지 않는다. 카메라/처리 큐가 자동 시작하지 않는 기존 native-test launch flags를 사용한다.
- 6개 요청/KVO 회귀와 1개 기존 ShotGuide 영상3개 playback 검사를 각각 집계한다. 추가 `testPhysicalCinematicPhotosPlayback`은 최근96 video의 ShotGuide 리소스/원본 metadata를 local-only로 식별한 뒤 current 고화질 재생을 확인한다. 샘플 없음은 SKIP이며 성공으로 집계하지 않는다. 0 test/skip/setup 실패는 통과가 아니다. Photos request→item ready와 실제 decode 프레임을 분리 확인하고 새 player-item 경로/기존 AVAsset 경로의 실행 순서·cache 영향도 기록한다.
- 샘플의 `native_cinematic`, `capture_mode`를 확인한다. 일반/dual 영상 성공을 해당 사용자 시네마틱 효과 또는 전체 앨범 UI 수락으로 보고하지 않는다. 실제 cloud-only/download UI는 real asset 또는 명확히 분리한 request adapter 회귀로 기록한다.
- artifact: `/private/tmp/SG2801-devlogs/CINALB1006/`. 이전 UI 자동화 enabling timeout과 기기 잠금 대기는 별도 상태로 보존한다.

## CRLAYT1006 — Creator chrome 배치

- 순수 geometry: `swift test --package-path ShotGuideCameraKit --jobs 4 --filter CameraPreviewMenuPlacementTests`; 기존 layout 계약은 `--filter CameraUIContractTests`. OR filter의 본문0건은 통과로 기록하지 않는다.
- 기기용 빌드: `python3 /private/tmp/SG2801-devlogs/CRLAYT1006/run-validation.py build r7`. 같은 helper의 `native 18 final-r7 r7` / `native 11 final-r7 r7`로 `ShotGuideTests/CameraChromeLayoutTests`만 실행. 새 실행 label을 사용하고 이전 xcresult/snapshot을 덮어쓰지 않는다. source SHA·Xcode 단일 작업·잠금 상태 gate와 카메라 restricted/처리 큐 manual start/설정 persistence disabled 플래그를 사용한다.
- native 검사는 production SwiftUI 컴포넌트를 UIWindow에 mount해 capsule 간격/여백·마이크 윗선·좁은 메뉴 leading·플로팅 위치의 실제 픽셀을 확인한다. 마이크 샘플과 플로팅 버튼 visual은 fixture이며 실제 카메라/녹음/메뉴 터치/손 회전 또는 통합 화면 수락의 증거가 아니다. public accessibility enumeration은 빈 결과로 실패했으므로 반복하지 않는다.
- 정상 복귀: `python3 /private/tmp/SG2801-devlogs/CRLAYT1006/return-normal.py r7 final-r7`, export는 `export-results.py final-r7`. 최종 run 전후 설정/모드·기존 큐를 readback하고 startup pending transient는 안정화 후 대조한다. 더 이른 snapshot 차이는 원인 근거 없이 테스트/사용자 탓으로 단정하거나 임의 복원하지 않는다.
- 완료에는 Creator 실제 앱 화면의 마이크/모드 메뉴 윗선·빈 preview 영역의 버튼·상단 gear 여백을 추가 수락한다. artifact `/private/tmp/SG2801-devlogs/CRLAYT1006/`; 명령·결과·제한은 test.md와 validation-result.json. 시뮬레이터 없음.

## CINLAT1006 — Cine 미리보기 지연·전환 검증

원본 로그의 timestamp는UTC이며 간격/구간은fields.log_host_seconds를 사용합니다. video_delivery_lag의 음수 staleness_ms를 반전한 값이 촬영→callback 지연이고 lut_preview_heartbeat의last_input_to_completion_ms/GPU 시간은 수신 후 렌더 단계입니다. 실제 화면 presentation은 별도입니다. 기존1.0.2(14) 로그의 Video Auto→Cine1.62초와 Off→Cine84~93ms 관찰을 수정 후 성능으로 사용하지 않습니다.

이번 실행 명령은 다음과 같습니다. 완료 label/원본 로그·실패를 덮어쓰지 말고 다음 실행은 새 request/label의 source freeze와 terminal gate를 먼저 남깁니다.

```sh
python3 /private/tmp/SG2801-devlogs/CINLAT1006/analyze-log.py
python3 /private/tmp/SG2801-devlogs/CINLAT1006/run-policy-tests.py baseline
python3 /private/tmp/SG2801-devlogs/CINLAT1006/run-policy-tests.py fixed
python3 /private/tmp/SG2801-devlogs/CINLAT1006/prepare-validation.py
python3 /private/tmp/SG2801-devlogs/CINLAT1006/build-device.py
python3 /private/tmp/SG2801-devlogs/CINLAT1006/prepare-validation.py r2
python3 /private/tmp/SG2801-devlogs/CINLAT1006/build-device.py r2
python3 /private/tmp/SG2801-devlogs/CINLAT1006/native-readback.py r2
python3 /private/tmp/SG2801-devlogs/CINLAT1006/cleanup-host-cache.py
git diff --check
```

호스트는 실제VideoStabilizationPolicy.swift/VideoStabilizationPolicyTests.swift를 byte 그대로 복사하고 실제CameraContracts 로컬 패키지를 사용합니다. baseline은 컴파일 성공 후2기능FAIL,수정본은15PASS/0FAIL/경고0입니다. 추가 dependency·대체 CameraMode·adapter/stub는 없습니다. native 고정DerivedData/jobs4의unsigned build-for-testing 최종r2 성공·새 변경 행 경고0·480source drift0·실기기 실행0이며 실제 정책/XCTest text symbol을확인합니다. 정책/패키지 검증은 같은SHA로 재사용합니다.

실기기에서는 기존 녹화/Photos/처리/삭제 terminal을 읽고 before설정·큐 snapshot을 보존한 다음 서명 빌드/테스트 호스트를 준비합니다. 현재18연결 불가/11terminal미확인에서는 종료/설치/실행하지 않습니다. 대상은 `ShotGuideTests/CameraProcessingTests/testCINLAT1006CinematicWarmPreviewLatencyAndRecordingPreservation`; opt-in launch 인자는 `-ShotGuideUITestPerformance`, `-ShotGuideUITestPerformanceStabilization`, `-ShotGuideUITestNoPreferencePersistence`이며 현재 카메라 권한과 실제 Cine 지원이 필수입니다. 지원되지 않으면SKIP이며 기능PASS가 아닙니다. Auto/Off/High→Cine를 반복해 실제callback>20/중앙값<250ms/preview active1·4·6/movie active3/4K30/f16·HEVC로컬 녹화의raster/FPS/duration을 확인하고 latency JSON/MOV를 export합니다. Photos 저장·라이브Metal presentation·지역LUT/수평고정/HDR·인물/이동 장면 수락은 별도 실제UI/저장본 검증으로 남깁니다. 사용자 설정·앨범·기존 큐를 보존하고 해당 수락 전CINLAT1006을temp에 유지합니다.

로그 분석·정책/host원본manifest·SDK발췌·native symbol/readback·보존/삭제 확보량·실행 명령은 `/private/tmp/SG2801-devlogs/CINLAT1006/`의validation-result.json/commands.txt/log-analysis.json/host-* /sdk-contract.json/native-readback.json/preservation-r2.json/host-cache-cleanup.json에 기록했습니다. 실패symbol lookup과 r1새try경고도 보존합니다. 성공 요청 소유host cache만 폐기했고 native cache·사용자/기기/배포 산출물은 보존합니다.


## RFC0171006 — 녹화 종료 Task·백그라운드 실행권 소유권

CameraSessionRuntime의 RecordingFinalizationTaskCoordinator와 앱의 실제 UIBackgroundTaskIdentifier/.invalid 연결을 검증합니다. pending Task의 직접 관찰/교체/nil·취소 없는 snapshot drain, 실행권의 중복/invalid/reentrant 순서 및 Task/소유자 수명이 대상입니다. 부모의 실제 stopRecording 본문 1,453줄과 그 외 변경하지 않은 byte, UIKit API/이름/expiration 진단, CINLAT1006 4파일 SHA를 보존합니다.

이번 실행 명령은 다음과 같습니다. 성공/실패 log와 frozen source를 덮어쓰지 말고 새 실행은 새 label·source freeze를 준비합니다.

```sh
python3 /private/tmp/SG2801-devlogs/RFC0171006/register-sources.py
python3 /private/tmp/SG2801-devlogs/RFC0171006/prepare-validation.py
python3 /private/tmp/SG2801-devlogs/RFC0171006/run-host.py
python3 /private/tmp/SG2801-devlogs/RFC0171006/build-device.py r1
python3 /private/tmp/SG2801-devlogs/RFC0171006/native-readback.py
python3 /private/tmp/SG2801-devlogs/RFC0171006/cleanup-host-cache.py
python3 /private/tmp/SG2801-devlogs/RFC0171006/finalize-documents.py
git diff --check
```

호스트는 실제 runtime/test 파일을 byte 그대로 복사한 얇은 SwiftPM recipe입니다. 실제 generic Int 계약·Task·Observation·Synchronization·continuation을 사용하고 UIKit 대체 타입이나 부모 알고리즘 복제를 넣지 않습니다. 결과는 7PASS/0FAIL/경고0입니다. 단일 고정 `/private/tmp/HZBLK92301-device-derived`, jobs4, generic/platform=iOS의 unsigned build-for-testing은 81.488초 성공·native 7개 compiled/실행0·새 변경 행 경고0입니다. 앱에 실제 generic UIKit ID/API가 컴파일됐고 7개 native 메서드 서명을 전체 Swift symbol demangle로 확인했습니다. 기존 경고/잘못된 raw-symbol lookup 근거를 보존합니다. 7개 manifest가 같아 기존 dependency-cycle 검증을 재사용했고 현재 source/import 경계 감사 위반0입니다. 기존 CINLAT1006 정책/검사 SHA가 같아 15PASS를 재실행하지 않습니다.

실기기는 기존 녹화/Photos/처리/삭제 terminal을 읽고 설정·큐 snapshot을 보존한 뒤 서명 빌드/검사를 준비합니다. 현재 11 전체 terminal 미확인과 18 연결 불가 상태에서는 앱 종료/설치/실행하지 않습니다. native 대상은 `ShotGuideTests/RecordingFinalizationTaskCoordinatorTests`이며 실제 OS의 background allowance/expiration 수락과는 별도입니다. 두 기본 실기기에서 기존 녹화 stop/중복 stop·background drain·runtime 오류/복구·finalizing UI·durable staging/실제 저장본과 시네마틱 지연을 확인하고 사용자 설정·앨범·원본·기존 큐를 보존합니다. build/install만으로 기능 PASS로 보고하지 않으며 두 기기 수락 전 temp ID를 유지합니다. simulator 생성/runtime 설치는 하지 않았습니다.

artifact는 `/private/tmp/SG2801-devlogs/RFC0171006/`입니다. commands.txt/validation-result.json/contract-comparison.json/host-source-manifest.json/build-result-r1.json/native-readback.json/source-final.json/documentation-preservation.json을 기준으로 source·보존·결과를 대조합니다. 성공 요청 소유 host cache 95,879,168bytes만 폐기·부재 확인했으며 실제 source/recipe/log/실패·고정 native cache·사용자/배포 자료는 보존합니다.


## RFC0181006 — 네이티브 사진·영상 delegate 파일 경계

CameraCaptureService의 PhotoCaptureDelegate/MovieRecordingDelegate를 앱 내 별도 파일로 이동합니다. 최상위 파일 private 제거와 Xcode 소스2개 등록 외 동작 변경은 없습니다. 두 delegate의 멤버 byte 및 actor 전체7,995줄, EOF 빈 줄1개 제거 외 나머지 service byte, internal private 상태·capture/lifetime·continuation/timeout/취소·RAW/깊이/matte/보정/Live Photo/proxy·영상 startPTS/완료 전달을 대조합니다. 순수 파일 이동을 복제하는 새 테스트는 추가하지 않습니다.

이번 실행 명령은 다음과 같습니다. 성공 산출물/원본 recipe를 덮어쓰지 말고 재검증은 새 request/label 및 source freeze를 준비합니다.

```sh
python3 /private/tmp/SG2801-devlogs/RFC0181006/extract-delegates.py
python3 /private/tmp/SG2801-devlogs/RFC0181006/register-sources.py
python3 /private/tmp/SG2801-devlogs/RFC0181006/prepare-validation.py
python3 /private/tmp/SG2801-devlogs/RFC0181006/build-device.py
python3 /private/tmp/SG2801-devlogs/RFC0181006/native-readback.py
python3 /private/tmp/SG2801-devlogs/RFC0181006/build-device-r2.py
python3 /private/tmp/SG2801-devlogs/RFC0181006/native-readback.py r2
python3 /private/tmp/SG2801-devlogs/RFC0181006/finalize-documents.py
python3 /private/tmp/SG2801-devlogs/RFC0181006/final-readback.py
git diff --check
```

빌드는 단일 고정 `/private/tmp/HZBLK92301-device-derived`·jobs4·generic/platform=iOS·unsigned build-for-testing으로 r1 308.713초·최종r2 17.743초 성공입니다. 새 파일 경고0·실제 앱의 delegate2/Swift 콜백6 서명, 기존 녹화 종료7 native 메서드/Cine probe를 demangle readback했습니다. source484 drift0/기존480SHA 동일·project 등록 역변환 byte 동일·7manifest 보존·현재 source/import 경계 위반0입니다. r2는 EOF 빈 줄1개 정리이며 actor/delegate 본문과 나머지 SHA가 같아 기존15PASS/7PASS·패키지 감사·r1 새 delegate compile 근거를 재사용했습니다. 현재 호스트/실기기 실행0이며 기존 테스트의 범위를 이번 delegate 기능 수락으로 넓히지 않습니다.

실기기는 기존 녹화/Photos/처리/삭제 terminal과 설정/큐 snapshot을 읽은 뒤 진행합니다. 현재11 전체 terminal 미확인과18연결불가에서는 종료/설치/실행·18재연결을 시도하지 않습니다. 두 기본 실기기에서 기존 Photo/Portrait/RAW·Live Photo/지원 proxy·cancel/timeout·영상 start/finish와 저장본 방향/해상도/FPS/오디오를 확인하며 사용자 설정·앨범·원본·기존 큐를 보존합니다. 지원되지 않은 조건은 별도이며 build/install만으로 기능 PASS로 보고하지 않습니다. 실제 수락 전 temp ID를 유지합니다.

artifact는 `/private/tmp/SG2801-devlogs/RFC0181006/`입니다. commands.txt/validation-result.json/contract-comparison.json/extraction-manifest.json/implementation.patch/reused-validation.json/build-result-r1.json/native-readback.json/documentation-preservation.json을 대조합니다. 새 host cache/fixture·simulator/runtime 생성0·삭제0이며 이전 증거·기존 native cache·기기/배포 산출물을 보존합니다.


## RFC0191006 — 프리뷰·녹화 프레임 전달 파일 경계

CameraVideoDataMultiplexer의 기존 멤버171줄과 전체 actor7,995줄 및 나머지 service byte를 보존합니다. 타입 이름·기존 @unchecked Sendable/NSLock·capture/action_preview 인스턴스·sink 세대/revision/earliest·clock 변환·horizon/Enhanced/타임랩스 전달 순서·detach/retain·30frame/240 진단 기준이 동일해야 합니다. 파일 private 제거와 앱 소스1개 등록 외 API/로직/큐/포맷/기능 변경은 없습니다.

이번 실행 명령은 아래와 같습니다. 재검증은 새 request/label과 source freeze를 준비하고 원본/성공/실패 산출물을 덮어쓰지 않습니다.

```sh
python3 /private/tmp/SG2801-devlogs/RFC0191006/prepare-change.py
python3 /private/tmp/SG2801-devlogs/RFC0191006/build-device.py
python3 /private/tmp/SG2801-devlogs/RFC0191006/validate-and-record.py
git diff --check
```

단일 고정 `/private/tmp/HZBLK92301-device-derived`·jobs4·generic/platform=iOS의 unsigned build-for-testing 109.526초 성공, 새 파일 경고0·앱 frame callback1/호출 메서드9·기존 사진/영상 callback6·녹화 종료 native7/Cine probe 포함을 확인합니다. nm의 Swift text symbol을 전체 demangle하여 서명을 대조합니다. source485 drift0/기존482SHA 동일·등록 역변환 byte 동일·7manifest/HEAD 보존·source/import 경계 위반0입니다. 같은 SHA인 기존15PASS/7PASS와 dependency-cycle 근거를 재사용했고 새 host/native 검사 실행0입니다. 순수 파일 이동을 복제하는 테스트는 추가하지 않습니다.

11 Photos/처리큐 전체 terminal 미확인과18연결불가에서는 앱 종료/설치/실행·새 촬영·Photos 변경·18재연결을 하지 않습니다. 기존 작업 terminal readback 및 설정/큐 snapshot 보존 후 두 기본 실기기의 preview 전환/retired sample·수평고정/Enhanced/타임랩스·실제 Cine presentation/지연·녹화/저장본 방향/해상도/FPS/오디오를 수락합니다. 사용자 설정·앨범·원본·기존 큐와 배포/실패 자료를 유지하며 build/install만으로 기능 PASS로 처리하지 않습니다. 실기기 수락 전 temp ID를 유지합니다.

artifact `/private/tmp/SG2801-devlogs/RFC0191006/`의 commands.txt/validation-result.json/contract-comparison.json/implementation.patch/source-final.json/build-result-r1.json/native-readback.json/documentation-preservation.json/final-readback.json을 대조합니다. host cache/fixture·simulator/runtime 생성0·삭제0이며 기존 native cache·기기/배포 자료를 보존합니다.


## RFC0201007 / PRVREG1007 / PHYSRF1007 — 서명 빌드·두 실기기 회귀

기존actor/member byte·source488/7manifest/HEAD를고정했습니다. delegate3개이동의signed build63.767초,기존test2개보정의signed build13.715초성공·새범위경고0입니다. 아래는이번에실행한명령기록이며, **18설정/큐변경원인이미확인인현재native/launch를재실행하지않습니다.** 원본before/성공/실패를덮어쓰지않습니다.

```sh
python3 /private/tmp/SG2801-devlogs/PHYSRF1007/snapshot.py before
python3 /private/tmp/SG2801-devlogs/PHYSRF1007/queue-snapshot.py before
python3 /private/tmp/SG2801-devlogs/RFC0201007/build-device.py
python3 /private/tmp/SG2801-devlogs/PHYSRF1007/native-validation.py 18 refactor-r1
python3 /private/tmp/SG2801-devlogs/PHYSRF1007/native-validation.py 11 refactor-r1
python3 /private/tmp/SG2801-devlogs/RFC0201007/build-device.py r2
python3 /private/tmp/SG2801-devlogs/PHYSRF1007/native-validation.py 18 refactor-r2 r2 repair-only
python3 /private/tmp/SG2801-devlogs/PHYSRF1007/native-validation.py 11 refactor-r2 r2 repair-only
git diff --check
```

단일고정DerivedData/jobs4/Debug SHOTGUIDE_RECORDING_ACCEPTANCE·CameraRestricted/PerformanceManualStart·NoPreferencePersistence·PerformanceStabilization을사용합니다. ProcessingQueueManualStart는미구현이므로사용하지않습니다. 실제후면SDK Cine format count를먼저확인해unsupported만SKIP하고supported실패는FAIL로남깁니다. preview1/4/6과movie3/5를분리검사하고Auto/프레임전진/raster/FPS를유지합니다.

최종고유결과11 41PASS/1SKIP·18 42PASS는최초42개와보정2개를합친결과입니다. 변경되지않은40사례는첫실행을재사용하고전체r2재실행으로표현하지않습니다.18 Cine callback120~122ms/p95약124ms·HEVC4K30 local MOV3.065초는통과했으나LCD/Metal·Photos저장·Enhanced/외부route는별도수락입니다.

첫검사뒤journal93개SHA·설정·기존파일metadata는동일했습니다.18최종snapshot에서설정5개/mode JSON·기존journal4개갱신이확인됐고그시각은두번째native전입니다. 원인을단정하거나새사용자설정/큐를원본으로덮어쓰지않습니다.11active PID도완료test host와달라재실행을차단했습니다. 재검증은매실행직전fresh terminal/process/설정·큐snapshot과새label이필수이며18차이원인해소전재설치/launch/복원을하지않습니다. 20Mbyte부분로그는실패로보존하고수락에서제외합니다.

정확한argv/근거는RFC0201007/commands.txt·native-readback-r2.json·validation-result.json,PRVREG1007/validation-result.json,PHYSRF1007/commands.txt·native-test-summary.json·cinematic-readback.json·preservation-readback.json·validation-result.json과test.md의같은ID를참조합니다. 중단후새기기동작0·simulator/runtime/배포/Git변경0입니다.

## FPSSEL1007 — FPS 선택 및 프리뷰 적용 검증

실제 VideoModes 정책/기존 테스트 소스를 host-source.json의 SHA로 고정한 한정 host target을 사용합니다. 시뮬레이터를 생성하지 않습니다.

```sh
swift test --package-path /private/tmp/SG2801-devlogs/FPSSEL1007/HostFPS --jobs 4 --disable-sandbox --disable-index-store --filter VideoModeSelectionPolicyTests
python3 /private/tmp/SG2801-devlogs/FPSSEL1007/build-device.py r1
python3 /private/tmp/SG2801-devlogs/FPSSEL1007/snapshot.py readonly
git diff --check
```

위 명령은 이번 실행 근거입니다. script는 산출물 덮어쓰기를 거부하므로 재검증 시 새 label과 fresh source freeze를 사용합니다. build는 고정 DerivedData/jobs4/단일 signed build-for-testing이며 native 해상도 선택 회귀는 컴파일만 했습니다. 호스트8PASS는 실제 두 기기 FPS 수락을 대신하지 않습니다.

실기기 수락: PHYSRF1007의 설정/큐 차이 원인을 먼저 확인하고 각 동작 직전 fresh process/recording/busy/Photos·처리·삭제 terminal과 최신 설정/큐 snapshot을 확보합니다. 지원 렌즈/해상도/HDR별 최대표시와 FPS목록, portrait4K60 선택, preview/recording actualFPS, 로컬 녹화 저장본FPS를11/18별로 구분합니다. 미지원Cine는 SDK 미지원으로 기록하고 사용자 설정/앨범/기존큐를 복원하거나 삭제하지 않습니다. 이번 install/launch/terminate/촬영은0이며 FPSSEL1007은 대기입니다. 자세한 argv와 결과는 FPSSEL1007/commands.txt 및 validation-result.json입니다.

## MACROF1007 — 접사 제어·광각 초점

```sh
swift test --package-path /private/tmp/SG2801-devlogs/MACROF1007/HostMacro --jobs 4 --disable-sandbox --disable-index-store --filter CameraMacroFocusPolicyTests
python3 /private/tmp/SG2801-devlogs/MACROF1007/build-device.py r3
python3 /private/tmp/SG2801-devlogs/MACROF1007/snapshot.py readonly
git diff --check
```

이번 실행근거이며 산출물덮어쓰기/빌드중source drift는script가거부합니다. 재실행시새label/source freeze를사용합니다. 순수 정책3PASS와 signed iOS build는 실제초점/UI수락을대신하지 않습니다. 기존 PHYSRF1007 차이원인과fresh recording/busy/Photos·처리·삭제terminal을 먼저확인하며 기존설정/앨범/큐를복원하지 않습니다.

두 기기별로 지원센서의 왼쪽하단 꽃 위치/터치/On·Off readback, 모든지원모드와렌즈전환·재실행 뒤꺼짐유지, 가까운/먼피사체 continuous/tapAF, macro off의virtual ultra-wide fallback 제외 및 telephoto-wide 유지, physical0.5x 선택보존을확인합니다. MultiPhoto순환센서와 독립/shared DualAspect도구분합니다. fixed-focus/SDK제어미지원은unsupported로기록하고 제어PASS로처리하지 않습니다. camera_macro_focus_applied의enabled/focus_range/switching_behavior와실제active lens·저장본을대조합니다. 이번실기기동작은readonly뿐이며 종료/설치/launch/촬영0입니다. 상세argv/근거는MACROF1007/commands.txt·validation-result.json과test.md입니다.

## ALLVAL1007 — 재시동 중단 checkpoint

실행명령은 /private/tmp/SG2801-devlogs/ALLVAL1007/commands.txt입니다. signed build r2가현재source freeze이며11전체unit실행은사용자중단(SIGINT/exit75)으로partial입니다. 사용자재개전새검사를실행하지않습니다.

```sh
python3 /private/tmp/SG2801-devlogs/ALLVAL1007/build-device.py r2
python3 /private/tmp/SG2801-devlogs/ALLVAL1007/run-tests.py 11 native-r1
python3 /private/tmp/SG2801-devlogs/ALLVAL1007/snapshot.py stopped 11
```

재개시같은label을재사용하지말고source SHA와fresh lock/process/recording/busy/큐snapshot을확인합니다. NoPreferencePersistence·CameraRestricted/PerformanceManualStart(또는UI RecordingRepeat)로기존큐를격리합니다. UI단계는native지원근거를읽어새phone-ui-capability-environment.json을준비해야합니다. test.md ALLVAL1007과handoff prompt에실패2개·미실행·중단후보존제한을기록했습니다.

## RESUME1007 — 재시동 후 검증 복구
현재 /private/tmp 이전 검증 자료가 없어 새 baseline과 고정 DerivedData 서명 빌드를 생성합니다. 기존 기기 큐/설정은 read-only copy로 보존하고 현재 idle 확인 후 대상 테스트만 실행합니다.
```sh
python3 /private/tmp/SG2801-devlogs/RESUME1007/snapshot.py 11 before
python3 /private/tmp/SG2801-devlogs/RESUME1007/snapshot.py 18 before
python3 /private/tmp/SG2801-devlogs/RESUME1007/backup-json.py 11
python3 /private/tmp/SG2801-devlogs/RESUME1007/backup-json.py 18
```
빌드의 실제 전체 명령은 RESUME1007/commands.txt, 로그는 build-r1.log이며 fixed DD/jobs4를 사용합니다. run-targets.py는 current idle-confirmed.json, 전체 JSON 복사 성공, TEST BUILD SUCCEEDED, source SHA 동등을 요구합니다. 과거 아티팩트를 새 결과로 대체하지 않습니다.

RESUME1007 실제 수행 대상(각 실행의 전체 명령은commands.txt):
```sh
python3 /private/tmp/SG2801-devlogs/RESUME1007/run-targets.py 11 native-r2
python3 /private/tmp/SG2801-devlogs/RESUME1007/run-targets.py 18 native-r1
python3 /private/tmp/SG2801-devlogs/RESUME1007/run-targets.py 18 native-fps-r2
python3 /private/tmp/SG2801-devlogs/RESUME1007/run-targets.py 11 ui-r1
python3 /private/tmp/SG2801-devlogs/RESUME1007/run-targets.py 18 ui-r1
python3 /private/tmp/SG2801-devlogs/RESUME1007/run-targets.py 18 native-latency-r1
python3 /private/tmp/SG2801-devlogs/RESUME1007/run-targets.py 11 native-latency-r1
python3 /private/tmp/SG2801-devlogs/RESUME1007/run-targets.py 11 native-album-r1
python3 /private/tmp/SG2801-devlogs/RESUME1007/run-targets.py 18 native-album-r1
python3 /private/tmp/SG2801-devlogs/RESUME1007/check-journals.py 11 final
python3 /private/tmp/SG2801-devlogs/RESUME1007/check-journals.py 18 final
```
완료 label은재실행하지않습니다. 두UI는automation mode init timeout·본문0이므로동일blind재시도금지.새검사는fresh상태/설정/큐를보존한새label로실행합니다.18before-r2는사용자직접조작뒤현재설정과큐를새기준으로복사한것이며oldbaseline으로복원하지않습니다.

## UINEXT1007 — USB 연결 및 실제 FPS·접사 UI
미러링의 Apple 카메라 미지원 경고 후 사용자 아이폰18 USB 연결·잠금 해제를 확인했습니다. SPUSBHostDataType의 식별은18과 일치하며 CoreDevice는 localNetwork 표시입니다. 기존 상태/설정/큐를 보존한 새label로 검사합니다.
```sh
system_profiler SPUSBHostDataType -json
python3 /private/tmp/SG2801-devlogs/RESUME1007/snapshot.py 18 ui-usb-before
python3 /private/tmp/SG2801-devlogs/RESUME1007/check-journals.py 18 ui-usb-before
python3 /private/tmp/SG2801-devlogs/RESUME1007/run-targets.py 18 ui-r2-usb
python3 /private/tmp/SG2801-devlogs/RESUME1007/snapshot.py 18 ui-usb-after-r2
python3 /private/tmp/SG2801-devlogs/RESUME1007/check-journals.py 18 ui-usb-after-r2
python3 /private/tmp/SG2801-devlogs/UINEXT1007/run-ui-r3.py
python3 /private/tmp/SG2801-devlogs/RESUME1007/snapshot.py 18 ui-after-r3
python3 /private/tmp/SG2801-devlogs/RESUME1007/check-journals.py 18 ui-after-r3
python3 /private/tmp/SG2801-devlogs/RESUME1007/snapshot.py 11 ui-final-before
python3 /private/tmp/SG2801-devlogs/RESUME1007/check-journals.py 11 ui-final-before
python3 /private/tmp/SG2801-devlogs/UINEXT1007/run-ui-final.py 18
zsh Scripts/audit_camera_package_boundaries.sh
```
r2는 UI초기화 성공·본문2건, 실제 하단60이나 crop에도3840을 요구한 FPS테스트 오류입니다. macro9행 중legacy2행은Photo로 전환하여 제외하고7구성만유효합니다. r3FPS3모드PASS, Macro의DualAspect는UI표시용dualCapture와실제캡처모드가달라기준을capabilityReadback으로수정했습니다. r4는이기준까지빌드만확인했고실기기실행0입니다. 추가로Creator 실제꽃/앨범겹침이확인되어View의위치를기존Creator 대본geometry camera영역과bottomControlsTop안으로제한했습니다. r5는최종View/UITest2파일변경후FPS/Macro2건대상검증입니다. 빌드 전체명령·source SHA·서명·xcresult/export 명령은UINEXT1007/commands.txt·build-r5-command.json·readback.json. capture backend/native 정책은같아유효근거를재사용하고원본r2/r3실패근거를보존합니다.11은잠금해제확인전UI를실행하지않습니다.

UINEXT1007 최종18 r5 UI2PASS/0FAIL: FPS3모드·Macro7지원구성. 후검증:
```sh
python3 /private/tmp/SG2801-devlogs/RESUME1007/snapshot.py 18 ui-final-after-r5
python3 /private/tmp/SG2801-devlogs/RESUME1007/check-journals.py 18 ui-final-after-r5
```
설정변경0·기존삭제0·newfile0·journalmode28 SHA동일, source481 drift0.11은암호잠금상태로UI를실행하지않았고잠금해제를요청했습니다. 실제근원거리초점·회전·외부마이크 및기존수락은별도로남습니다. 최종readback/preservation/xcresult/screenshots는UINEXT1007 디렉터리에있으며초기실패근거는보존합니다.

## APUIFX1007 — 조리개 팝업 실제 터치 검증

Photo/Portrait/Creator/Cinematic의 실제 범위·±0.01·한계 버튼·ON/OFF·닫기/재열기 값 유지·iris 화면을 검사합니다. `NoPreferencePersistence` + `RecordingRepeat`로 설정·기존 큐를 격리하며 셔터/Photos 쓰기·삭제는 사용하지 않습니다. 완료된 CRTPOS1006 발표/디밍 및 변경 없는 촬영 backend/native 정책 검증은 재사용합니다.

```sh
python3 /private/tmp/SG2801-devlogs/APUIFX1007/build.py r1
python3 /private/tmp/SG2801-devlogs/RESUME1007/snapshot.py 18 apuifx-before
python3 /private/tmp/SG2801-devlogs/RESUME1007/check-journals.py 18 apuifx-before
python3 /private/tmp/SG2801-devlogs/APUIFX1007/run-ui.py r1
python3 /private/tmp/SG2801-devlogs/RESUME1007/snapshot.py 18 apuifx-after-r1
python3 /private/tmp/SG2801-devlogs/RESUME1007/check-journals.py 18 apuifx-after-r1
python3 /private/tmp/SG2801-devlogs/APUIFX1007/build.py r2
python3 /private/tmp/SG2801-devlogs/RESUME1007/snapshot.py 18 apuifx-ready-r2
python3 /private/tmp/SG2801-devlogs/APUIFX1007/preflight.py r2
python3 /private/tmp/SG2801-devlogs/APUIFX1007/run-ui.py r2
python3 /private/tmp/SG2801-devlogs/RESUME1007/snapshot.py 18 apuifx-after-r2
python3 /private/tmp/SG2801-devlogs/RESUME1007/check-journals.py 18 apuifx-after-r2
python3 /private/tmp/SG2801-devlogs/APUIFX1007/build.py r3
```

실행 결과는 test.md의 APUIFX1007 표를 따릅니다. 원본 앱 r4 Photo/Creator PASS, Portrait/Cine 상한 FAIL. r5 준비 완료/느린 입력도 실패했고 r6는 Creator/공용 팝업2PASS·Photo 토글/Portrait/Cine3FAIL입니다. draft(r3)·UIKit chrome(r6) 실험은 원복했으며 최종 앱 소스는 작업 전 bytes 동일, UI 테스트만 추가됐습니다. Cine 요청16 미생성은 자동화 입력 실패 근거이며 SDK 거부/물리 품질 실패로 확정하지 않습니다. finite HW 완료와 nan 취소 콜백을 분리합니다.

최종 복원과 추가 readback의 실행 명령은 아래와 같습니다. 이미 완료된 label은 다시 실행하거나 덮어쓰지 않습니다. 같은 실패를 반복하려면 새 원인/입력 조건 근거와 별도 label이 필요합니다.

```sh
python3 /private/tmp/SG2801-devlogs/APUIFX1007/build.py r6
python3 /private/tmp/SG2801-devlogs/RESUME1007/snapshot.py 18 apuifx-ready-r6
python3 /private/tmp/SG2801-devlogs/APUIFX1007/preflight.py r6
python3 /private/tmp/SG2801-devlogs/APUIFX1007/run-ui.py r6
python3 /private/tmp/SG2801-devlogs/APUIFX1007/export.py r6
python3 /private/tmp/SG2801-devlogs/RESUME1007/snapshot.py 18 apuifx-after-r6
python3 /private/tmp/SG2801-devlogs/RESUME1007/check-journals.py 18 apuifx-after-r6
python3 /private/tmp/SG2801-devlogs/APUIFX1007/preservation.py r6
python3 /private/tmp/SG2801-devlogs/APUIFX1007/rollback-chrome.py
python3 /private/tmp/SG2801-devlogs/APUIFX1007/build.py r7
python3 /private/tmp/SG2801-devlogs/RESUME1007/snapshot.py 18 apuifx-ready-r7
python3 /private/tmp/SG2801-devlogs/APUIFX1007/preflight.py r7
python3 /private/tmp/SG2801-devlogs/APUIFX1007/install-original-app.py
python3 /private/tmp/SG2801-devlogs/RESUME1007/snapshot.py 18 apuifx-after-r7
python3 /private/tmp/SG2801-devlogs/RESUME1007/check-journals.py 18 apuifx-after-r7
python3 /private/tmp/SG2801-devlogs/APUIFX1007/preservation.py r7
python3 /private/tmp/SG2801-devlogs/APUIFX1007/snapshot11-small.py ready
python3 /private/tmp/SG2801-devlogs/APUIFX1007/run-ui11-fps.py
python3 /private/tmp/SG2801-devlogs/APUIFX1007/snapshot11-small.py after
python3 /private/tmp/SG2801-devlogs/RESUME1007/check-journals.py 11 apuifx-after-ui
```

r7 signed build14.182초·원복 앱18 재설치/1.0.2(15) readback은 기능 PASS가 아닙니다.11은 잠금 해제 상태에서도 automation mode 초기화 timeout/본문0건입니다. 큰 camera 로그 복사2건은20MB에서 잘렸으므로 재사용하지 않으며, 작은 설정/파일/tmp 메타데이터와67개 JSON SHA readback을 사용했습니다.18의28개를 합한95개 기존 job/mode JSON은 동일합니다. 전체 argv·실패 원본·첨부·원복 SHA·설정 보존은 APUIFX1007와 RESUME1007의 apuifx-* snapshot을 따릅니다. 광학 품질과 미완료 실제 UI 수락은 별도로 유지합니다.

## APRGRP1007 — 다중 그래프 Auto 조리개 native 준비

현재는 signed build/등록 검증까지만 수행했고 새 native3개 본문은 실행하지 않았습니다. 아이폰11 현재 앱 작업 유무를 사용자에게 질문한 상태이며, 현재 앱을 종료/재설치하지 않습니다. 사용자가 작업 없음을 확인하면 그 실제 응답을 `APRGRP1007/11-idle-confirmed.json`에 기록하고 fresh 보존 snapshot을 확인한 뒤 아래 대기 driver를 실행합니다. 답변을 임의로 생성하지 않습니다. 아이폰18 및 동일 UI 초기화 실패 재시도는 제외합니다.

완료된 명령:

```sh
python3 /private/tmp/SG2801-devlogs/APRGRP1007/snapshot-small.py 11 before
python3 /private/tmp/SG2801-devlogs/APRGRP1007/build.py r1
python3 /private/tmp/SG2801-devlogs/APRGRP1007/build.py r2
python3 /private/tmp/SG2801-devlogs/RESUME1007/check-journals.py 11 aprgrp-before
python3 /private/tmp/SG2801-devlogs/APRGRP1007/check-preservation.py before
python3 /private/tmp/SG2801-devlogs/APRGRP1007/snapshot-small.py 11 final
python3 /private/tmp/SG2801-devlogs/APRGRP1007/check-preservation.py final
git diff --check
```

대기 중인 실기기 명령(현재 미실행):

```sh
python3 /private/tmp/SG2801-devlogs/APRGRP1007/snapshot-small.py 11 ready
python3 /private/tmp/SG2801-devlogs/APRGRP1007/check-preservation.py ready
python3 /private/tmp/SG2801-devlogs/APRGRP1007/run-native.py 11-native-r2
```

대상은 `ApertureControlRenderTests/testAPRGRP1007MultiCamUsesCurrentRearLensAndRejectsOldSelection`·`testAPRGRP1007DualAspectTracksVerticalPrimaryWhenPanesSwap`·`testAPRGRP1007MultiPhotoTracksWideAndFrontPreviewPrimary`입니다. `CameraRestricted`+`NoPreferencePersistence`+`RecordingRepeat`+`ApertureGraphs`를 설정하고 `Performance`를 켜지 않습니다. 각 backend의 실제 주 입력을4회250ms 읽어 native SDK 값과 비교하고 graph stop 후 nil을 확인합니다. 지원되는 다른 rear pair·역할별 실제 입력·strategy/all-live는 분리 기록하며 촬영/녹화/Photos를 호출하지 않습니다. 새 권한 프롬프트를 피하도록 현재 권한/SDK 미지원은 SKIP으로 분리합니다.

r1 optional strategy 진단 문자열 컴파일 오류4.892초 후 r2 signed build8.360초·codesign PASS·native3개 실제 MachO 포함·source483 drift0입니다. 테스트 파일1개 외 앱/패키지/project bytes는 APRAUT r3와 동일합니다. 새 native0이며 과거6PASS와 합산하지 않습니다. 새11 prefs/보호 파일 변경0·67 job/mode SHA동일·임시 영상29/오디오1 메타데이터 동일, 설치/launch/종료0입니다. 명령·미실행 구분·source patch·compiled/preservation 근거는 `/private/tmp/SG2801-devlogs/APRGRP1007/commands.txt`·validation-result.json 및 test.md APRGRP1007을 따릅니다.

## APRAUT1007 — Auto 조리개 실제 읽기·상단 iris

사용자 지정으로 아이폰11만 검사했습니다. 기존 큐/설정을 격리하는 `NoPreferencePersistence`+`RecordingRepeat`를 사용하며 native host에는 `CameraRestricted`를 추가합니다. 실제 세션 검사는 별도 service를 직접 시작/정지하고 촬영·녹화·Photos 저장/삭제를 하지 않습니다. `Performance`는 켜지 않아 자동 녹화 probe가 실행되지 않습니다. `ApertureControlRenderTests/testAPRAUT1007LiveReadbackTracksModeAndLensAndRejectsOldSelection`은 `-ShotGuideUITestApertureReadback`을 추가해야 실행됩니다.

아래는 완료된 실행 driver 기록입니다. 기존 label/xcresult/source manifest를 덮어쓰거나 동일 실패를 재시도하지 않습니다. 재실행은 새 상태·보존 기준과 별도 label이 필요하며18은 사용자 범위 확대 전까지 검사하지 않습니다. 단일 고정 DerivedData `/private/tmp/HZBLK92301-device-derived`,jobs4,병렬 검사NO를 사용합니다. 전체 실제 argv는 commands.txt와 각 xctestrun에 있습니다.

```sh
python3 /private/tmp/SG2801-devlogs/APRAUT1007/build.py r2
python3 /private/tmp/SG2801-devlogs/APRAUT1007/snapshot-small.py 11 before
python3 /private/tmp/SG2801-devlogs/RESUME1007/check-journals.py 11 apraut-before
python3 /private/tmp/SG2801-devlogs/APRAUT1007/snapshot-small.py 11 ready-r2
python3 /private/tmp/SG2801-devlogs/APRAUT1007/check-small.py ready-r2
python3 /private/tmp/SG2801-devlogs/APRAUT1007/run-tests.py native-r2
python3 /private/tmp/SG2801-devlogs/APRAUT1007/snapshot-small.py 11 after-native-r2
python3 /private/tmp/SG2801-devlogs/APRAUT1007/check-small.py after-native-r2
python3 /private/tmp/SG2801-devlogs/APRAUT1007/run-tests.py ui-r2
python3 /private/tmp/SG2801-devlogs/APRAUT1007/build.py r3
python3 /private/tmp/SG2801-devlogs/APRAUT1007/snapshot-small.py 11 ready-r3
python3 /private/tmp/SG2801-devlogs/APRAUT1007/check-small.py ready-r3
python3 /private/tmp/SG2801-devlogs/APRAUT1007/run-tests.py native-live-r3
python3 /private/tmp/SG2801-devlogs/APRAUT1007/snapshot-small.py 11 final-r3
python3 /private/tmp/SG2801-devlogs/APRAUT1007/check-small.py final-r3
python3 /private/tmp/SG2801-devlogs/RESUME1007/check-journals.py 11 apraut-after-r3
python3 /private/tmp/SG2801-devlogs/APRAUT1007/snapshot-small.py 11 final-readback
python3 /private/tmp/SG2801-devlogs/APRAUT1007/check-small.py final-readback
zsh Scripts/audit_camera_package_boundaries.sh
git diff --check
```

실제 결과: native r2 5PASS/0FAIL/0SKIP21.583초, live r3 1PASS/0FAIL/0SKIP34.681초. Photo/Video/singleCreator wide f1.8·Photo ultra f2.4/front f2.2,각3회250ms 읽기·이전 선택 거부·stop nil·수동 f8 유지. r2 UI는 preview 해제/native 성공 뒤 한 번 실행했지만 automation mode 초기화 timeout67.910초·본문0이므로 화면 수락 대기입니다. r2/r3 signed build65.316/14.292초·codesign PASS·source483 drift0,1.0.2(15),패키지7/위반0입니다.11 기존67 job/mode SHA동일·prefs/보호 메타데이터 변경0·기존 임시 영상29+오디오1 동일. 미디어 전체 bytes·실제 UI·18 HW/Cine·multi-graph live는 별도이며 APRAUT1007을 temp.md에 유지합니다. 실패/원본 로그·SDK 헤더·대상 source patch·xcresult/첨부·preservation·설치 readback은 `/private/tmp/SG2801-devlogs/APRAUT1007/`와 RESUME1007의 해당 journal-check에 있습니다.


## APRREV1007 — Auto 조리개 코드리뷰·실제 입력 ID 비교 보완

원본 `apertureReading` 본문을 추출한 최소 데이터 fixture 비교에서 기본→명시 선택만 원본 실패(7PASS/1FAIL), 수정본8PASS/0FAIL입니다. 실제 AVCaptureSession 검증이 아니며 native3개는 서명 컴파일/등록만 확인했습니다. 물리 센서 교체 검사에 stop을 추가하고 같은 센서 warm reuse는 유지했습니다. source483 중 앱1/테스트1 변경, 나머지 동일입니다.

```sh
python3 /private/tmp/SG2801-devlogs/APRREV1007/verify-readback.py
python3 /private/tmp/SG2801-devlogs/APRREV1007/build.py r1
codesign --verify --deep --strict --verbose=2 /private/tmp/HZBLK92301-device-derived/Build/Products/Debug-iphoneos/ShotGuide.app
python3 /private/tmp/SG2801-devlogs/RESUME1007/check-journals.py 11 aprrev-final
python3 /private/tmp/SG2801-devlogs/APRREV1007/snapshot-small.py 11 final
python3 /private/tmp/SG2801-devlogs/APRREV1007/check-preservation.py final
git diff --check
```

빌드·snapshot label은 실행 기록이며 덮어쓰지 않습니다. 새 실행은 새 label로 진행하세요. APRGRP1007의 이전 run-native r2는 source가 바뀌어 더 이상 현재 제품과 일치하지 않습니다. APRREV1007에 최신 build-r1/source manifest를 검사하는 `run-native.py 11-native-r1`을 준비했지만 실행하지 않았습니다. 현재 작업 없음이 확인된 후 그 실제 근거를 `11-idle-confirmed.json`에 기록하고 fresh journal/보존 readback·ready snapshot을 확인한 뒤 실행합니다. 확인 파일을 추정으로 만들지 않습니다. 아이폰18은 계속 제외합니다. 상세 리뷰/수정 diff/실행 범위는 `APRREV1007/review.md`·`validation-result.json`·`commands.txt`에 남깁니다.


## APRREV1007 후속 — 실기기 native3개 수락 완료

사용자 명시 override로 아이폰11 검사 재시작. idle 미확인 사실을 보존했고 설정/큐 초기화 없이 진행했습니다. r1 1PASS/2FAIL→테스트 계약 보완 후 실패2개만 r2 2PASS/0FAIL, 최종 고유3PASS입니다. MultiCam 센서 교체 전 reset, Multi Photo 조합별 front Wide/TrueDepth 실제 입력 역할 대조로 수정했습니다. 아래는 이미 실행한 명령 기록이며 같은 label을 다시 실행하지 않습니다.

```sh
python3 /private/tmp/SG2801-devlogs/APRREV1007/snapshot-small.py 11 ready
python3 /private/tmp/SG2801-devlogs/APRREV1007/check-preservation.py ready
python3 /private/tmp/SG2801-devlogs/APRREV1007/run-native.py 11-native-r1
python3 /private/tmp/SG2801-devlogs/APRREV1007/build.py r2
python3 /private/tmp/SG2801-devlogs/RESUME1007/check-journals.py 11 aprrev-native-r1
python3 /private/tmp/SG2801-devlogs/APRREV1007/check-preservation-native.py after-native-r1 aprrev-native-r1
python3 /private/tmp/SG2801-devlogs/APRREV1007/run-native-r2.py 11-native-r2
python3 /private/tmp/SG2801-devlogs/RESUME1007/check-journals.py 11 aprrev-native-r2
python3 /private/tmp/SG2801-devlogs/APRREV1007/snapshot-small.py 11 after-native-r2
python3 /private/tmp/SG2801-devlogs/APRREV1007/check-preservation-native.py after-native-r2 aprrev-native-r2
```

xcresulttool summary/attachment export 명령과 실제 xcodebuild argv는 APRREV1007/commands.txt에 기록합니다. validation-native.json·11-native-r1/r2.xcresult/attachments와 새67 SHA를 근거로 APRREV/APRGRP는 완료, 실제 UI/18은 APRAUT에서 계속 추적합니다.


## RELAPP1007 — 1.0.3(16) TestFlight·출시 심사 재제출

```sh
python3 /private/tmp/SG2801-devlogs/RELAPP1007/asc.py
python3 /private/tmp/SG2801-devlogs/RELAPP1007/archive.py
python3 /private/tmp/SG2801-devlogs/RELAPP1007/export.py
python3 /private/tmp/SG2801-devlogs/RELAPP1007/upload.py
python3 /private/tmp/SG2801-devlogs/RELAPP1007/poll-build.py processing-04
python3 /private/tmp/SG2801-devlogs/RELAPP1007/finish-internal.py
python3 /private/tmp/SG2801-devlogs/RELAPP1007/cancel-review.py
python3 /private/tmp/SG2801-devlogs/RELAPP1007/update-store-version.py
python3 /private/tmp/SG2801-devlogs/RELAPP1007/submit-review.py
python3 /private/tmp/SG2801-devlogs/RELAPP1007/final-readback.py
```

실행 완료 기록입니다. archive/upload/심사 mutation helper를 다시 실행하지 마세요. 신규 변경은 새 build/label로 처리합니다. 키는 ASC_API_KEY/ASC_API_ISSUER와 기존 private_keys에서 프로세스 내부로만 읽고 명령 기록은 값을 마스킹합니다.1.0.3(16) VALID→ShotGuide Internal 그룹/테스터 노출 및 새 심사 WAITING_FOR_REVIEW를 API/Chrome에서 확인했습니다. Release 검증과 실기기/화면 미완료 수락은 분리합니다. 상세 결과는 test.md RELAPP1007과 artifact release-verification.json입니다.

## BIM8F4K2Q6 — English marketing image export

기능별 생성 프롬프트: `docs/marketing/BIM8F4K2Q6/prompts.json`. 실행한 export/규격 검사 명령: `docs/marketing/BIM8F4K2Q6/commands.txt`. 결과·출처·제한: 같은 폴더 README.md/manifest.json 및 test.md/BIM8F4K2Q6. 앱 실행/빌드 없이 시안 2장만 생성.

## BNM8C2R5D7 — 표시명·홈페이지 연동 검증

실행 명령: `/private/tmp/SG2801-devlogs/BNM8C2R5D7/build-command.txt` 및 메타데이터 변경 `update_metadata.py`(이미 실행됨, 재실행 금지). 최종 결과 `build-final.log`; 별도 GET 결과 `store-verification.json`. 검증은 plist 비교·JSON parse·codesign --verify --deep --strict 및 git diff --check. 제공한 4개 홈페이지 URL을 HTTPS GET으로 확인. 앱 코드/문구 상세와 홈페이지 수정 권고: `docs/app-store/BNM8C2R5D7/website-review.md`. 실기기 disconnected로 설치/UI 미실행.

## BNMIMG1008 — 기능 이미지 브랜드 표기 수정

Imagegen 편집 프롬프트 및 sips export/크기·알파 readback: `docs/marketing/BIM8F4K2Q6/uppercase-v2/prompts.json`, `commands.txt`, `verification.json`. 원본과 앱 소스140파일 SHA 보존.

## RELNAM1008 — BOKKI CAM 1.0.3(17) 배포

실행한 archive/export/upload/내부 그룹/심사 mutation 전체 명령은 `/private/tmp/SG2801-devlogs/RELNAM1008/commands.txt`와 `api-commands.jsonl` 참조. 이미 실행됐으므로 재업로드·중복 제출하지 않습니다. 종료코드·실제 bundle3·서명·IPA·기존 메타데이터 보존·새 심사 상태는 `docs/app-store/RELNAM1008/release-verification.json`, 상세 근거 test.md RELNAM1008. TestFlight 브라우저 로그인 만료로 화면 readback만 대기.


## MACAUT1008 — 자동 접사·꽃 UI 제거 (2026-10-08)

기존 서명 Debug build 1.0.3(17)을 자동 접사 코드로 다시 빌드합니다. 기존 배포 archive/IPA 및 제출 build17은 변경하지 않습니다. 두 실기기 중 18만 연결/잠금 해제 상태여서 대상 native/UI 검사를 실행했습니다. 새 simulator/runtime은 생성하지 않았습니다. 기존 작업 여부를 모르는 상태에서도 검사를 진행하라는 사용자의 명시 지시를 restart-authority.json에 기록하며, idle 확인으로 바꾸지 않습니다.

```zsh
python3 /private/tmp/SG2801-devlogs/MACAUT1008/build.py
python3 /private/tmp/SG2801-devlogs/MACAUT1008/snapshot.py before
python3 /private/tmp/SG2801-devlogs/MACAUT1008/run-target.py native
python3 /private/tmp/SG2801-devlogs/MACAUT1008/run-target.py ui
python3 /private/tmp/SG2801-devlogs/MACAUT1008/snapshot.py after
python3 /private/tmp/SG2801-devlogs/MACAUT1008/verify.py
zsh Scripts/audit_camera_package_boundaries.sh
git diff --check
```

- native 대상: CameraProcessingTests/testALLVAL1007MacroSDKToggleRestoresFullFocusAndPreservesOtherFallback (SDK의 기본 자동 인자 → legacy Off → 기본 자동 복구).
- UI 대상: ShotGuideUITests/testMACAUT1008AutomaticMacroHasNoControlsAcrossPhysicalModes (legacy camera.autoMacro=NO, 실제 advertised mode 및 ready 확인, 꽃 UI 부재·앨범/셔터 존재).
- 전체 실행 명령: /private/tmp/SG2801-devlogs/MACAUT1008/commands.txt. Xcode는 동일 DerivedData·jobs4·순차 실행, 새 시뮬레이터 없음.
- 근거: build-result.json·18-native/18-ui-r1.xcresult·native-readback.json·ui-readback.json·preservation.json·validation-result.json 및 UI PNG8개. 설치/ready와 실제 근원거리 광학 초점·거리별 센서 전환은 별개입니다.
- 보존 대조는 실제 설정 값과 JSON encoding 순서/앱 컨테이너 경로 재배치를 구분합니다. 테스트 종료 후 새 앱 PID에서 Video profile의 lens/zoom/SW aperture 변경을 발견해 현재 값은 보존하고 사용자 직접 조작 여부를 질문했습니다. 원본 미디어는 size/mtime만 대조하고 전체 bytes는 재복사하지 않았습니다.


## APRICO1008 — 조리개 Auto 배지 제거 (2026-10-08)

```zsh
python3 /private/tmp/SG2801-devlogs/APRICO1008/build.py
python3 /private/tmp/SG2801-devlogs/APRICO1008/snapshot.py before
python3 /private/tmp/SG2801-devlogs/APRICO1008/run-target.py ui
python3 /private/tmp/SG2801-devlogs/APRICO1008/snapshot.py after
python3 /private/tmp/SG2801-devlogs/APRICO1008/verify.py
git diff --check
```

기존 physical UI testMACAUT1008AutomaticMacroHasNoControlsAcrossPhysicalModes를 현재 빌드에서 재사용했습니다. native/카메라 정책 소스는 이번에 바꾸지 않아 SDK 테스트를 반복하지 않습니다. Auto 배지 자체는 Video/Photo 실제 PNG와 단일 View diff로 확인하며 f값/iris 계산·읽기·접근성은 유지합니다. source505 freeze, fixed DerivedData·jobs4·순차 Xcode·서명 확인입니다. 새 simulator/runtime 생성 없음. 단순 표시 변경에 새 테스트를 추가하지 않았습니다.

실행된 xcodebuild/기기/xcresult/codesign 명령 전체와 결과는 /private/tmp/SG2801-devlogs/APRICO1008/commands.txt·validation-result.json·18-ui-r1.xcresult·ui-readback.json. 복사 hash는 exact fresh 기기 metadata가 같은 앞선 유효 검증을 재사용합니다. 검사 뒤 새 앱 실행의 설정·큐/staging 차이는 preservation.json에 별도로 남겼습니다. 사용자 직접 변경·삭제 여부가 미확인인 현재 상태를 무단 복원하거나 누락 파일을 정상 완료로 처리하지 않습니다. 이 helper는 이미 실행된 label이며 같은 결과 경로로 재실행하지 않습니다. 소스 변경을 TestFlight17에 업로드하지 않았습니다.


## LOC10C1008 — App Store 현지화·심사 재제출

메타데이터/사진 작업의 실행 근거는 `docs/app-store/LOC10C1008/commands.txt`와 `/private/tmp/SG2801-devlogs/LOC10C1008/api-commands.jsonl`입니다. secure ASC helper가 GET/PATCH/POST를 수행했고 uploadOperations의 method/header/offset/length로 PNG를 업로드한 뒤 MD5 commit과독립GET COMPLETE를 확인했습니다. native canvas 템플릿을 Chrome CUA의 실제 버튼으로 내보냈으며 bundled Python/Pillow는 규격·alpha·원본UI 영역 pixel equality의 읽기 전용 분석에 사용했습니다.

```zsh
python3 docs/app-store/LOC10C1008/serve_preview.py '/Users/u_mo_c/Documents/taption cam/docs/app-store/LOC10C1008'
# Chrome CUA: localhost8876/preview.html → Save all 8 PNGs locally
# 이미 실행한 mutation 기록이며 완료된 요청에서 아래 helper를 재실행하지 않습니다.
python3 /private/tmp/SG2801-devlogs/LOC10C1008/apply-localizations.py
python3 /private/tmp/SG2801-devlogs/LOC10C1008/verify-localizations.py
python3 /private/tmp/SG2801-devlogs/LOC10C1008/resubmit-review.py
git diff --check
```

version1.0.3/build17 VALID·최종 WAITING_FOR_REVIEW,8신규 locale/8asset COMPLETE·MD5일치,기존2locale/12asset보존,대상10개국·지역 availability=true 및미출시상태입니다. 입력/산출물/최종서버 readback은 같은 docs/app-store/LOC10C1008 아래보존합니다. 새조회/수정이필요하면 현재심사상태를 다시읽고 별도label로근거를저장하며 과거before/final파일을덮어쓰지않습니다. 앱/기기/Git/TestFlight 변경은이번범위에서0입니다.


## BRNALL1008 — 전체 표시 브랜드·1.0.3(18) 배포/심사

실행 명령은 `docs/app-store/BRNALL1008/commands.txt`, API 실제 요청은 같은 폴더의 `api-commands.jsonl`입니다. helper/전체 로그는 `/private/tmp/SG2801-devlogs/BRNALL1008/`에 있습니다. 네이티브canvas의 브랜드영역만 수정하여 원본밖pixel동일/Pillow읽기전용분석과Vision OCR, 서버20asset COMPLETE/MD5/순서 및10locale보존,4AppID이름/실제식별자보존,compiled locale값·3bundle서명·sourcefreeze를검증했습니다. 새빌드18VALID·동일Internal그룹을BOKKI CAM Internal로이름만변경·18/17테스트중·테스터1명실제Chrome확인,HealthKit메모/연락처/AFTER_APPROVAL보존 후심사재제출 1dcd4968-91ba-49cd-9f55-62bade63ce92/WAITING_FOR_REVIEW(2026-10-08 18:29:17 KST)입니다.

이미실행한archive/export/upload·사진12교체·그룹·심사mutation을다시실행하지않습니다. 과거1.0.0(18)과현재1.0.3(18)은preReleaseVersion+build ID까지대조합니다. assetCOMPLETE후에도MD5/실제크기가준비될때까지원본삭제를미룹니다. 새로운작업에서는현재상태와소스를읽고새ID/label을사용합니다. 기기·Photos·Git·simulator작업0이며실기기기능/18클라이언트설치미확인입니다.
## HUDEDG1008 HUD 상·하단 도킹·픽셀 경계 검증 — 2026-10-08

최종 `/private/tmp/SG2801-devlogs/HUDEDG1008/verification.json`·preservation.json·commands.txt와 native-r6.xcresult가 기준입니다. build/source505 drift0·strict signature·host5PASS·11/18 각각 native4PASS·각48 raster 조합을 확인했습니다. 같은 소스의 유효한 검사를 반복하지 않습니다. 새 camera/Photos 저장본의 시각 수락은 별도입니다.

```sh
swift test --package-path /private/tmp/SG2801-devlogs/HUDEDG1008/host --jobs 4
python3 /private/tmp/SG2801-devlogs/HUDEDG1008/build.py
python3 /private/tmp/SG2801-devlogs/HUDEDG1008/run-native.py 11
python3 /private/tmp/SG2801-devlogs/HUDEDG1008/run-native.py 18
python3 /private/tmp/SG2801-devlogs/HUDEDG1008/verify-preservation.py
```

host fixture는 실제 HUDMapFadeLayout.swift와 원본 HUDMapFadeLayoutTests.swift의 SHA가 동일하며 CameraHardwareKit의 기존 macOS 미지원 API 실패를 우회한 검증 범위입니다. native 실행은 owner-aware build lock·고정 DerivedData·NoPreferencePersistence/CameraRestricted/PerformanceManualStart로 사용자 큐와 설정을 격리합니다. run-native.py의 sealed r6 결과 경로는 재사용하거나 덮어쓰지 말고, 소스 변경으로 새 검증이 필요할 때 새 실행 라벨을 부여합니다. 초기 실패와 실제 opacity35% 하한에 맞춘 assertion 수정은 test.md에 별도 기록했습니다.
## IP18DL1009 아이폰18 설치·보존 readback — 2026-10-09

HUDEDG1008 signed Debug/source505/native-r6가 동일해 재빌드·테스트 반복 없이 사용했습니다. 설치 명령은3.813초/exit0, 앱 readback은 BOKKI CAM1.0.3(18)이며 설정·기존 JSON124·원본 metadata/삭제 변화0입니다. `/private/tmp/SG2801-devlogs/IP18DL1009/verification.json`·preservation.json·commands.txt가 기준입니다.

```sh
python3 /private/tmp/SG2801-devlogs/IP18DL1009/install.py
python3 /private/tmp/SG2801-devlogs/IP18DL1009/verify-preservation.py
```

완료된 설치를 재실행할 필요는 없습니다. 새로운 설치 요청에는 새 실행 ID/현재 소스 SHA/설치 직전 현재 상태를 사용하며 기존 설정을 과거 snapshot으로 복원하지 않습니다. 이 검사는 설치/readback 범위이고 실제 카메라·Photos/HUD 화면 수락을 대신하지 않습니다.


## MP4FOC1009 — 멀티포토 선택 센서 우선·촬영 전 AF/AE 준비

```sh
swift test --package-path /private/tmp/SG2801-devlogs/MP4FOC1009/host --jobs 4
python3 /private/tmp/SG2801-devlogs/MP4FOC1009/build.py
codesign --verify --deep --strict /private/tmp/HZBLK92301-device-derived/Build/Products/Debug-iphoneos/ShotGuide.app
```

host17PASS 및 signed source526/drift0/PASS입니다. host는 실제 CameraContracts package와 MultiPhotoModeKit 정책/테스트 파일을복사하고 host-source.json SHA를대조합니다. build.py는기존 owner lock·고정 DerivedData·jobs4를사용합니다. 이미유효한검증은SHA를대조해재사용하고 build.log/source-build/실패근거를덮어쓰지않습니다. command line의authentication값은기록에서redacted입니다.

native는현재미실행입니다.11은locked,18은현재촬영/처리상태확인대기라app을종료/설치하지않았습니다.사용자idle답변또는현재UI/terminal완료readback이확보되면fresh snapshot을새stage로저장합니다.

```sh
python3 /private/tmp/SG2801-devlogs/MP4FOC1009/snapshot.py 18 pre-native-r1
python3 /private/tmp/SG2801-devlogs/MP4FOC1009/run-device.py 18 native r1
```

run-device.py는18-idle-confirmation.json의activity=idle·evidence_kind=user_reply또는visible_ui_and_terminal_log·snapshot_stage=18-pre-native-r1과현재unlock/source를요구합니다.확인되지않은기기에confirmation을만들지않습니다.11도동일규칙으로새label/snapshot을사용합니다.대상은MultiPhotoCaptureTimingTests/testMP4FOC1009TelephotoFirstAndSettledOriginals및기존MultiPhotoCaptureOwnershipTests입니다.기존prefs/큐는NoPreferencePersistence·ManualProcessingQueue·CameraRestricted/manual-start로격리하고물리촬영test만SHOTGUIDE_MULTIPHOTO_PRIORITY_RUN=1로opt-in합니다.Photos저장/삭제없이ownDocuments원본과report를보존하고최초baseline→현재값을대조합니다.실제UI선택전달·설치/readback·근원거리/손떨림·Photos수락은별도이며native기계적settling을광학선명도성공으로보고하지않습니다.상세실행·미완료는test.md/temp.md와MP4FOC1009/verification.json·commands.txt를참조합니다.


## PERF1011A1 — 검사 중단 후 설정 복구·장면 확인 (2026-10-11)

작업 경로: `/private/tmp/SG2801-devlogs/PERF1011A1/device18-20261011-200516`. 아래는 실행 증거용 명령이며, 복구 fixture는 제거했으므로 재실행하지 않습니다. ID별 결과와 SHA가 같은 유효 검증을 재사용합니다.

```sh
python3 native-owned-journal-repair-transaction.py
python3 prepare-release-journal-preflight-r3.py
python3 start-recording-run.py 18-optimized-video-pilot-r4-config.json
python3 monitor-recording-run.py 18-optimized-video-pilot-r4
python3 collect-recording-run.py 18-optimized-video-pilot-r4
python3 snapshot.py 18 after-18-optimized-video-pilot-r4
python3 preservation.py 18 pre-18-optimized-video-pilot-r4 after-18-optimized-video-pilot-r4
python3 prepare-safe-baseline.py
python3 baseline-safety/build.py baseline-safe-release Release
python3 baseline-safety/seal.py
```

복구는 실제 현재값이 기록된 검사 변경값/원래 값과 일치할 때만 preference4키와 mode file을 쓰고 다른 설정·기존 원본/큐를 보존합니다. 최신 Release와 비교용 기준 앱은 동일한 검사 격리를 사용하되 성능 대상 코드는 분리합니다. 30초 pilot 저장2건은 검증됐지만 피사체가 흐려 장시간 비교는 장면 재배치 확인 대기입니다. 다음 시작 시 현재 실행·작업·설정/큐·저장 공간을 새로 확인하고 완료된 회귀를 반복하지 않습니다.

### IP11V1013A 후속 검증 대기 (2026-10-14)

- 승인한 중복 product11개 정리 완료. 정확한 범위/확보량/최신앱 SHA는 `/private/tmp/SG2801-devlogs/IP11V1013A/cleanup-result.json`.
- 현재 사용자 직접 변경은 `before-resume-r7` 기준으로 보존. 최초 r1 manifest35개 mtime drift는 별도 유지.
- r7 build/install/test는 공용 owner lock15분 대기 초과로 시작하지 못했습니다. 자체 기기 예약은 취소했으며 타 owner는 건드리지 않았습니다.
- 소유자가 해제한 뒤 fresh idle/보존을 먼저 확인하고 순차 실행: `python3 /private/tmp/SG2801-devlogs/IP11V1013A/build-r7.py`, 성공·source hash/서명 확인 후 `python3 /private/tmp/SG2801-devlogs/IP11V1013A/resume-native-r7.py`. 기존 시도 label/결과가 있으면 그대로 재실행하지 말고 새 label로 보존합니다.
- Native plan은 공유4K60/Auto·소비자탈착·native still·일반AAC/timeline과 no-preview4K60·Horizon writer 회귀를 포함합니다. 통과 후 full decode/Photos/UI FPS·LUT5·HUD bounds 및 남은 benchmark를 진행합니다.
- 현 상태는 `progress-after-cleanup-r7.json`이며 전체 수락/최종 일반 앱 설치 완료가 아닙니다.
## PIPSC1015A — PIP+HUD 시스템 화면 녹화 검증
- 대상은 Multi Camera(dualCapture) + Picture in Picture + HUD 활성 조합입니다. Creator/타일/PIP 단독/HUD 단독/다른 모드는 기존 native 경로입니다. ReplayKit startRecording → stopRecording(withOutput:)를 사용하고 sample capture/AVAssetWriter/센서 원본/PIP·HUD 후처리 인코더를 생성하지 않습니다.
- 앱 전체 화면(UI 포함)·시스템 품질 계약입니다. 센서의 해상도/FPS/HDR/코덱 선택을 export 품질이라고 보고하지 않습니다. iOS 녹화 동의/권한 거부·시스템 마이크/옴니와 WAV 미지원·interruption을 확인합니다. 촬영 영역만 원하는 경우 추가 crop 인코딩 없이 같은 결과라고 주장하지 않습니다. Apple ReplayKit SDK 헤더/iOS26 availability와 [공식 API](https://developer.apple.com/documentation/replaykit/rpscreenrecorder)를 대조했습니다.
- 호스트는 순수 예약/마감 소유권(중복 stop 1회, 시작 취소·늦은 permission, timeout 후 미완료 소유권 유지, 다른 녹화 보호)과 기존 RECSP 입력/deadline/실제 Mac MOV 회귀를 검사합니다. 실제 ReplayKit·카메라 픽셀·음성·권한 UI·Photos 기능 또는 아이폰11 성능을 대신하지 않습니다.
- 실기기: 현재 idle/unlock·기존 설정/앨범/큐 baseline 후 두 기기의 PIP+HUD UI, 실제 두 카메라/HUD 픽셀·원본 개수1·음성·portrait/landscape·stop→rearm·즉시 재촬영·Photos 식별자와 파일 실제 크기/FPS를 확인합니다. 화면 캡처에서 native camera surface가 검게 저장되는지 반드시 검사하고 미확인 시 통과 보고/배포하지 않습니다. 현재 기기 작업 유무 답변은 대기입니다.
- 명령과 산출물: `/private/tmp/SG2801-devlogs/PIPSC1015A/commands.txt`, host-sources-r1.json, host-r1.log/result, api-contract.txt, source-scope-preflight.json, normal-release-r1.log/result/sources. 완료된 일회성 label은 재실행하거나 덮어쓰지 않습니다.
- 최종 정상 Release r3 163.496초/604 source drift0/strict signature PASS·신규 source 경고0, host19개/원본 SHA 동일 재사용. 최종 정상 앱 normal-release-r3-sealed/ShotGuide.app·verification.json을 사용합니다. 현재 설치/실행/촬영은0이며 실기기 수락은 위 기준대로 대기합니다.

## TFREL1018E — TestFlight 34 및 App Review 재제출 (2026-10-18)

- 빌드 34(`75687493-1c3e-4796-9b5c-e57217931fde`) 업로드·처리 VALID, `BOKKI CAM Internal` 그룹 추가 및 테스터 노출 readback 완료.
- App Review: 버전 1.0.3 유지, 기존 제출(`2a6bcaaa-b3e8-4b77-be86-9cbfec3a8213`, build 26) 취소 후 build 34 선택, 심사 메모를 Build 34 기준으로 갱신(QR은 앨범이 아닌 라이브 미리보기, 탭 시 링크 열기), 신규 제출 `24b2f691-6bbc-4bc8-bc2e-ca33477cf5b0` → WAITING_FOR_REVIEW, 출시 방식 AFTER_APPROVAL 유지.
- Artifact: `/private/tmp/SG2801-devlogs/TFREL1018E/` (resubmit.py, api-commands.jsonl, review-final.json, version-final.json).
- 미검증: 실사용 AirPods 음질·연속 녹화 안정성, iPhone 18 Portrait 4032×4032 저장, PiP/QR 사용자 실기기 확인.

## REF10-1020: 상위 10개 소스 분할 (동작 변경 없음)
- 이동만 수행: CameraPreview(2)·ShotGuideCameraView(2)·CameraFeatureModels(2)·MultiPhotoCaptureService·MultiPhotoPreview·CameraControlsView·DeferredPhotoProcessing에서 독립 타입 묶음 10개를 새 파일로 분리(`MultiCamPreviewModels`, `DualAspectPreviewModels`, `CameraAdvancedSettingsViews`, `CameraFramingOverlays`, `CaptureResolutionModels`, `VideoCombinationFormatPolicy`, `MultiPhotoCaptureServiceModels`, `MultiPhotoPreviewSupportViews`, `CameraExposureStatusControl`, `DeferredPhotoProcessingSupport`). 파일 간 접근을 위해 `private`→internal 확대(`MultiPhotoPreviewSurfaceCoordinator` 포함).
- 검증: `xcodebuild -scheme ShotGuide -destination generic/platform=iOS build` 및 `build-for-testing` 성공(`~/SG2801-devlogs/REF10/dd`). 실기기 테스트는 미실행(아이폰11 점유 중) — 성능·동작 통과 주장 없음.
- 실기기(iPhone 11 Pro) `ShotGuideTests` 전체: 819건 중 알려진 실패만 남음(AudioWaveformMeter·Korean labels·ACTPER1005×4·OMNMX1015A·QueuedMicrophonePreroll·IP11V1013A). RESOPT1002·TMPEX913B4는 첫 실행에서 실패(LMDB MAP_FULL 환경 로그 동반)했으나 단독 재실행 통과. 로그 `~/SG2801-devlogs/REF10/test.log`.

## KNOWNFAIL1020: 알려진 실패 9건 정리 (테스트 수정, 앱 동작 변경 없음)
- 앱 정책이 바뀐 뒤 낡은 기대값을 현재 정책(근거 ID)에 맞춤: `testAudioWaveformMeterCapsRouteCardinality`(OMNMX1015A 0.1s 발행 간격), `testQueuedMicrophonePrerollUsesRawEpoch…`(MCTIM1015A 영상 첫 샘플 epoch), `testACTPER1005VideoAndCreator…`(EISON1015A: 효과 선택은 항상 auto), `testACTPER1005MultiCamera…`(Action→automatic).
- `testOMNMX1015A…`: 페이로드 없는 마커 샘플을 건너뜀. `testIP11V1013A…`: 컴파일 플래그 대신 앱의 `CameraPerformanceProbe.recordingAcceptanceCompiled`와 비교.
- `testKoreanDualCameraResolutionLabelsAreCompact` 삭제(앱은 영어 전용). `testACTPER1005Records…`·`…StabilizedPreview…`는 옵트인 인자 `-ShotGuideUITestPerformanceStabilization`이 없으면 skip.
- 아이폰11 실기기: 대상 8개 테스트 통과(2건 skip). 첫 시도는 다른 세션의 카메라 사용(cameraUnavailable·system pressure)으로 실패해 비는 시간에 재실행. 로그 `~/SG2801-devlogs/REF10/fix*.log`.

## REM1020: 액션 미리보기 코드 제거 + 멀티캠 세그먼트 회전 측정
- 도달 불가였던 ACTLAT1006 전용 미리보기 그래프(`ActionPreviewOutputRuntime`, 재구성·싱크 경로)를 `CameraCaptureService`에서 제거. `videoDataMultiplexer` 싱크 바인딩은 그대로 유지.
- 아이폰11 Pro `ShotGuideTests` 전체: 819건, 41 skip, 실패 0.
- MCROT1020(합성 1080p30 두 카메라 10초, HEVC): appendVideo 호출 p50 2.5ms / p99 5.0ms / max 17.2ms, 33ms 초과 0건, `multicam_segment_rotation_wait`(>0.25s) 이벤트 0건 → 락 구조 변경 불필요. 4K·실카메라·오디오 동반 조건은 미측정.

## TFREL1020A: TestFlight 1.0.3 (38)
- 소스 `140342a`(5152211 + 빌드 번호 38). `xcodebuild archive`(Release, generic iOS) → `-exportArchive`(app-store-connect, 팀 4FWG8XXYM7) → `xcrun altool --upload-app`, Delivery UUID `fa6ed74c-af2a-483a-852f-84adae82a4d5`. 산출물 `~/SG2801-devlogs/TF38/`.
- 빌드 선택은 번호와 트레인 모두 확인: build ID = Delivery UUID, version 38, preReleaseVersion 1.0.3, processingState VALID.
- BOKKI CAM Internal 그룹(`6a07ae25-4122-4f8d-b215-16874a39683b`)에 추가(204). 그룹 빌드 목록 최상단에 38 노출, 그룹 테스터 1명, buildBetaDetail `internalBuildState=IN_BETA_TESTING`. 테스터 앱 화면 노출은 API로만 확인(웹/앱 화면 미확인).
- 포함: 파일 분할 리팩토링, 테스트 정렬, 액션 미리보기 코드 제거, 멀티캠 `finish()` 스냅샷 수정(534b484).

## MICRES1020: 마이크 Auto/All 실녹화 해상도 확인 (아이폰11 Pro 실기기)
- `testMICRES1020…`: 1080p·4K × Auto·All, 후면 HEVC 30fps, 3초 녹화. **영상 해상도 4건 모두 요청값과 동일**(1920x1080, 3840x2160), 오디오 트랙 1개씩 존재.
- 진단 로그: All → `applied=stereo, audio_zoom=true, wind_noise_removal=false`(아이폰11 Pro는 바람소리 제거 미지원, 스테레오 지원=true). Auto → 후면 내장 마이크 데이터 소스 선택.
- **수정(MICSTEREO1020):** All에서 stereo 모드만으로는 채널이 1개였음(마이크 소스 극성 패턴이 Omnidirectional). `All`일 때 소스가 `Stereo` 극성 패턴을 지원하면 그것을 선택하도록 수정 → 연결 채널 2, 저장 파일 오디오 2채널. `Auto`는 cardioid가 없는 기기(iPhone 11 Pro)에서 `Subcardioid`를 선택하고 All의 stereo 패턴을 해제하도록 수정(수정 전: 한 번 All을 쓰면 Auto도 stereo가 유지됨). 실기기 결과: Auto 1ch, All 2ch, 1080p·4K 해상도 동일.
- 실행 요령: 호스트 앱이 시작 때 자체 카메라 세션을 열어 첫 테스트가 `cameraUnavailable`이 될 수 있어 재시도(3초×4)·대기를 넣음. 프로브 테스트는 xctestrun의 `CommandLineArguments`(`-ShotGuideUITestPerformance`, `…ManualStart`, `…NoPreferencePersistence`, `…PerformanceStabilization`)로 실행: `testACTPER1005Records…`·`…StabilizedPreview…` 통과.
- `RestartTimingUITests`는 여전히 "Timed out while enabling automation mode"(UI 자동화 승인 필요)로 미실행.

- 실행 인자(`-ShotGuideUITestPerformance*`)를 켠 전체 실행(820건): 추가로 켜지는 옵트인 프로브 중 `testACTPER1005MultiCameraRecords…`는 `The MultiCam session did not start. Hardware cost 0.5, system pressure 0.17`(하드웨어 한계), `testOMNASP1009…`는 제거된 Omni 가정 때문에 실패 → 후자는 단정문 수정. 인자 없는 일반 실행은 819건 실패 0건(액션 미리보기 제거 시점).

## TFREL1020B + ASC1020: TestFlight 1.0.3 (39)와 App Review 재제출
- 다방면 리뷰 수정: 스테레오 극성 패턴이 Video 밖(앰비소닉 모드)으로 새는 문제 → `CaptureMicrophoneConfiguration.clearStereoPattern()`을 비 Video 오디오 설정 3곳에서 호출. 실기기(iPhone 11 Pro) MICRES1020: Auto 1ch / All 2ch, 1080p·4K 해상도 동일, `CameraFeatureModelsTests` 통과.
- 소스 `112ad91`(빌드 39). Delivery UUID/build ID `95148203-9a70-41e2-98ad-594dd3807cc9`, 1.0.3 트레인, VALID. BOKKI CAM Internal 그룹 추가(204), 그룹 목록 최상단·`IN_BETA_TESTING` 확인(API 기준). 산출물 `~/SG2801-devlogs/TF39/`.
- App Store Connect 1.0.3: 대기 중이던 제출(빌드 34, 10/18 제출)을 취소(`canceled`→`COMPLETE`) 후 빌드 39로 교체, 전 로케일 설명에서 제거된 Enhanced Microphone 문구를 Auto/All·AirPods WAV로 교체(ko·en-US 상세 재작성), 프로모션 문구(ko·en-US) 갱신, 심사 메모(UIFileSharingEnabled·DiskSpace API 사유 포함) 갱신, 새 reviewSubmission 생성·제출 → `WAITING_FOR_REVIEW`. whatsNew는 첫 릴리스라 ASC가 편집을 거부(STATE_ERROR)해 입력하지 않음.
- 주의: 취소·재제출로 10/18부터의 대기열 순번은 초기화됨.

## MCROT1020B: 4K30 + 오디오 멀티캠 세그먼트 회전 보류 측정 (아이폰11 Pro, 합성 프레임)
- `testMCROT1020B4KSegmentRotationHoldWithAudio`: 3840x2160 HEVC 30fps 두 카메라 + 공유 PCM 마이크 10초(세그먼트 3초 단위 회전). 콜백 호출 900회: p50 0.6ms / p99 6.7ms / max 85.6ms, 33ms 초과 1회, `multicam_segment_rotation_wait`(>0.25s) 이벤트 없음 → 락 구조 변경 불필요(단발 85ms 보류는 센서 버퍼 깊이 안). 1080p는 최대 19ms. 실카메라 하드웨어 부하·열 상태는 미반영.
- 결정(사용자 선택): 멀티캠 프레임 1장 거부 시 테이크 실패 정책 유지. TestFlight 빌드 39의 '테스트할 내용'(ko·en-US) 입력, ddd 빌드 폴더 삭제.

## RESTART1020: 정지 → 다음 촬영 수락 시간 (서비스 레벨, 아이폰11 Pro 실카메라)
- UI 자동화(`RestartTimingUITests`)는 이번에도 "Timed out while enabling automation mode"로 못 돌려, 같은 서비스 경로를 직접 호출하는 `testRESTART1020StopToNextTakeAcceptedTiming`로 대체(후면 HEVC 30fps, 10초 테이크 3회, `deferPostProcessing: true`).
- 1080p: stopRecording 358~418ms, 다음 startRecording 수락 44~59ms. 4K: stopRecording 396~433ms, 수락 34~61ms. 정지 후 약 0.4초에 다음 촬영이 가능(후처리는 뒤로 미룸).
- 한계: 화면 탭 지연·UI 갱신 시간은 포함하지 않으며(UI 측정은 자동화 승인 필요), 후처리 완료 시간·열 상태는 별개.

## UIPAN1020A: 설정 패널 통합 (모드별 항목을 섹션으로 한곳에)
- 사용자 결정: 섹션으로 전부 표시(해당 모드가 아니면 흐리게·비활성), 상단에 이미 있는 조작은 패널에서 제외(플래시·타이머·라이브·포커스·화이트밸런스·EV·마이크·수평고정·LUT·깊이·조리개는 이미 제외, 코덱만 설정 유지 — 상단 포맷 칩은 표시 전용), 기존 순서·영문 이름 유지.
- 구성: General(Output storage) · Video(Codec) · Multi-Camera(Audio files, Background composition, 성능·품질·인코더·처리 방식) · Dual Aspect(Dual Recording) · Creator(Creator Prompter) · Multi Photo(Composition FOV) · Cinematic(상태·포커스) · Analysis(분석 토글·마이크 위젯·전면 화면 조명) · 진단·버전. 새 컨트롤 추가 없음, 접근성 식별자 유지.
- 검증: iPhone 11 Pro `ShotGuideTests` 822건, 42 skip, 실패 0. 화면 배치·비활성 표시는 UI 자동화 불가로 육안 확인 전(사용자 확인 필요).

## VFMT1020: Video 해상도/프레임 목록 비교 (이전 빌드 vs 현재)
- `testVFMT1020VideoOptionsPerLens`: 렌즈·화면 비율(16:9/4:3)·HDR별 `VideoCombinationFormatPolicy.options` 목록을 출력.
- iPhone 11 Pro에서 `74d961f`(세션 시작)와 현재(`1f0961d`+프로브)를 비교: 32줄 **완전 동일**. 마이크 모드(Auto/All)는 목록 계산에 관여하지 않음(코드·실측 모두 확인).
- 목록이 달라 보이는 조건: ① 4:3은 센서 4:3 포맷만(빌드 28, NATIVE43), ② 가상 렌즈(Triple/Dual/Dual Wide)는 아이폰11 Pro에서 4K 30fps·1080p/720p 60fps까지만, 물리 렌즈는 4K 60·1080p 120/240까지, ③ 수평 고정은 하드웨어 예산 초과 조합 제외.
- iPhone 18 Pro Max에서는 가상 렌즈도 4K 60fps까지 나오고 1080p/720p 120/240은 물리 렌즈에서만 나옴.

## UIFMT1020A: 4:3에서도 전체 Video 포맷 표시 (사용자 결정)
- 변경: 4:3 선택 시 센서 4:3 포맷만 보이던 제한(NATIVE43)과 자동 4:3 래스터 치환·4:3 비활성 처리를 제거. 모든 화면 비율에서 같은 해상도·프레임 목록을 표시하고, 비네이티브 비율은 녹화 후 크롭(`applyVideoAspectCropIfNeeded`)으로 처리.
- 검증(아이폰11 Pro): `ShotGuideTests` 822건, 42 skip, 실패 0. `testASPECT1020…`: 3840x2160 선택 + 4:3 → 출력 2880x2160(4:3), 3초 클립 stop 대기 2.30초(크롭 재인코딩 비용). 네이티브 4:3 래스터(예: 4032x3024)는 크롭이 없어 정지가 빠름.
- 비용: 비네이티브 4:3은 정지 후 크롭 재인코딩(4K 약 2~3초, HEVC 재인코딩 1회) 발생.

## UIFMT1020B: Video 포맷 목록을 기기가 지원하는 전체로 (4K 120 등)
- 원인: 후면 기본 렌즈는 여러 렌즈를 묶은 합친 카메라(Triple 등)라 4K 120/1080p 120·240 포맷이 AVFoundation에 없고, 1x 렌즈 하나(Back Camera)에만 있음. 시스템 카메라는 이를 모두 보여주지만 우리 목록은 현재 렌즈 기준이라 120이 빠졌음(iPhone 18 Pro Max 실측: Back Camera 4K 최대 120fps, 합친 카메라 4K 60).
- 변경: 해상도·프레임 목록 = 현재 카메라 면(후면/전면)의 전 렌즈 포맷 합집합(`unionOptions`). 현재 렌즈가 못 하는 조합을 고르면 그것을 지원하는 단일 렌즈로 자동 전환(`lensSupporting`: 단일 렌즈 우선, 1x에 가까운 순) 하고, 렌즈만 바뀌는 변경은 선택한 해상도·프레임이 새 렌즈에서 유효하면 그대로 유지(`selectMaximumCombinationFormat(keepingValidSelection:)`). 해상도 탭의 기본 프레임은 현재 렌즈의 최고값, 그 해상도를 현재 렌즈가 지원하지 않으면 전체 최고값.
- 검증: `testUnionOptionsListFormatsFromEveryLensAndPickTheLensThatRecordsThem`(유닛), `testHFR1020…`(iPhone 18 Pro Max 실녹화: Back Camera, 4K@120 요청 → 저장 3840x2160@120.0, 가로·세로는 촬영 방향에 따라 2160x3840), iPhone 11 Pro `ShotGuideTests` 826건·43 skip·실패 0(다른 세션과 기기 사용이 겹친 첫 실행은 지도·카메라 테스트가 대량 실패해 단독으로 재실행). 화면 탭 동작은 UI 자동화 불가로 육안 확인 전.
- 부수 효과: 줌 프리셋 탭처럼 렌즈만 바뀌는 변경도 유효한 해상도·프레임을 유지(이전엔 매번 최대값으로 재설정).

## IP18T1020: 아이폰18 Pro Max 전체 테스트 실패 11건 분류
- 전체 실행(823건) 11건 실패 → 같은 테스트만 단독 재실행: 조리개(APRAUT1007)·햅틱+마이크(2)·후면 3카메라 캡처(LOG11O1005)·ACTPER1005 영상/크리에이터는 단독 통과(전체 실행 중 기기 사용 경쟁/첫 카메라 세션 경쟁으로 판단), 멀티캠 안정화 기록(`…MultiCameraRecords…`)은 멀티캠 시스템 압력.
- 18에서 일관된 실패 2건은 테스트 가정 문제로 수정: `testHUDREC1009…`(Vision이 선행 0을 영문 O로 읽음 → O를 0으로 보고 숫자 토큰 탐색), `testACTPER1005MultiCameraApplies…`(새 기기가 Auto 요청을 해석된 모드로 읽어 줌 → Auto 기대값은 Off가 아님으로 판정). 두 건 모두 18·11에서 통과.
- 참고: 11에서 `ACTPER1005MultiCameraApplies…`가 기기를 막 쓴 직후 1회 포맷 선택이 60fps로 달라져 실패했으나 단독 재실행 2회 통과(기기 상태 의존 플레이크).

## UIFMT1020C~E: 센서 카탈로그 · 멀티캠 실제 센서만 · 모드별 기본값 · 비율/해상도/프레임 연동 필터
- **센서 카탈로그(C):** `SensorCapabilityCatalog`/`SensorCatalogStore` — 처음 실제 카메라를 발견할 때 단일 렌즈 센서(합친 Dual/Triple 제외)의 포맷(해상도·프레임 범위·멀티캠 지원·색공간·안정화)을 `Application Support/ShotGuide/sensor-catalog.json`에 저장, 기기 모델·iOS 빌드가 바뀔 때만 다시 조사. Video 목록(`unionOptions`)은 저장본에서 읽고(없으면 라이브의 단일 렌즈 포맷), 컨트롤러 `capability`의 `didSet`이 조사를 트리거. 실기기: iPhone 11 Pro(센서 4개, 포맷 188), iPhone 18 Pro Max(센서 5개 — Front Ultra Wide 포함, 포맷 334) 모두 합친 카메라 없음.
- **멀티캠:** 쌍 선택(`discoverCameraPair`)과 `supportedBackCameraIDs`에서 가상(합친) 기기와 그것을 포함한 세트를 제외 → 후면 Back Camera / Telephoto / Ultra Wide만. 멀티캠 프레임 목록의 허수 `1`fps 제거(24 미만 경계값 제외). 실기기 확인: 두 기기 모두 `supportedBackCameraIDs = Back Camera, Back Telephoto, Back Ultra Wide`, 앱 목록 1080p@[24,25,30,60]·1920x1440@[24,25,30,60]·4K@[24,25,30].
- **1080 미만 접기(D):** 짧은 변 ≥1080인 해상도는 메인 목록, 1280x720 이하는 'Lower Resolutions ▸'(2개 이상일 때만 접고 1개면 그대로 표시).
- **기본값(D):** 화면 비율에 맞는 래스터 중 최대 해상도 → 그 해상도의 최고 프레임(`selectMaximumCombinationFormat`, `preferredDefaultVideoFormat`, `highestResolutionFormat`). 이 업데이트 후 첫 실행에 모드별 기억 포맷을 한 번 초기화(`camera.formatDefaultsVersion` 2).
- **연동 필터(E):** `VideoFormatTable` — 비율·해상도·프레임 중 누른 값을 고정(pin)하고 나머지 두 목록은 센서에 실제 있는 조합만 표시(안 맞는 것은 숨김), 고정값을 다시 누르면 해제. 고르면 나머지가 가능한 조합으로 자동 보정(비율→최대 해상도/최고 프레임, 해상도→프레임 유지 또는 최고, 프레임→해당 프레임 가능한 래스터). 네이티브가 없는 비율(예: 후면 1:1)은 현재 래스터를 크롭. 화면 탭 동작은 UI 자동화 불가로 육안 확인 전.
- **검증:** iPhone 11 Pro `ShotGuideTests` 831건·43 skip·실패 0(최종 소스). iPhone 18 Pro Max: 새 유닛(표 필터·카탈로그·기본값 등) 통과, HFR(4K@120)·4:3 크롭 실녹화 통과. 18에서 오디오를 켠 녹화 프로브(MICRES·RESTART)는 테스트 중 호스트 앱이 멀티카메라를 열어 카메라를 빼앗는 경쟁으로 불안정(앞선 18 실행에서는 통과) — 제품 결함이 아닌 테스트 환경 경쟁으로 판단하나 이번 최종 소스에서는 18 오디오 녹화 프로브 재통과를 확인하지 못함.

## UIFMT1020F: 네이티브 비율만 표시 + TestFlight 1.0.3 (40)
- 비율 목록은 이 카메라가 크롭 없이 기록하는(네이티브 래스터가 있는) 비율만 표시(`VideoFormatTable.aspects(pins:)`), 해상도/프레임을 고정하면 그에 맞는 네이티브 비율로 더 좁아짐. 네이티브가 없는 비율(후면 1:1 등)은 표시하지 않고, 저장된 비율이 목록에 없으면 메뉴를 열 때 가장 가까운 네이티브 비율로 이동(`normalizeVideoAspectToNative`). 수평 고정 중에는 기존 제한 목록 유지.
- 검증: iPhone 11 Pro `VideoCombinationFormatPolicyTests`·`CameraFeatureModelsTests` 261건 통과(`testPRVCRS1003…` 1회 일시 실패, 단독 재실행 통과).
- TestFlight 1.0.3(40): 소스 `9e1262d`(빌드 번호 40), Delivery UUID/build ID `853da213-b9ff-4a4a-9c2e-54607d309d6d`, 트레인 1.0.3 VALID, BOKKI CAM Internal 그룹(`6a07ae25-…`) 추가 204·그룹 빌드 목록 최상단·`IN_BETA_TESTING`(API 기준), '테스트할 내용' ko/en-US 입력. 산출물 `~/SG2801-devlogs/TF40/`. 빌드 40에는 설정 패널 통합·4:3 전체 포맷→연동 필터·4K 120·센서 카탈로그·멀티캠 실제 센서·모드별 기본값이 포함되고, **네이티브 비율만 표시(F)는 40 이후 커밋**(다음 빌드).
- App Review: 제출은 여전히 빌드 39(WAITING_FOR_REVIEW) — 40으로 교체하려면 제출 취소 후 재제출(대기열 초기화)이 필요해 사용자 결정 대기.

## IP18FINAL1020: 아이폰18 Pro Max(iOS 27.2) 전 기능 최종 점검 (소스 `0922468`)
- `ShotGuideTests` 전체: 831건, 40 skip, 6 실패(예상 밖 2). 실패는 모두 단독/조용한 조건에서 재확인: 햅틱+마이크 2건(앞선 테스트가 남긴 오디오 세션 상태 때문에 순서 의존, 단독 통과 이력), `testMCROTA1009…`(프레임레이트 25 vs 30 / 첫 프레임 쌍 실패가 간헐, 재실행 통과), `testHFR1020…`(다른 카메라 세션과 겹치면 `Horizon video writer backlog…`/`cameraUnavailable`).
- 호스트 앱이 자체 카메라 세션을 열지 않는 조용한 조건(`-ShotGuideUITestPerformanceManualStart` 등)에서 전부 통과: 
  - 4K@120 실녹화(Back Camera, 3초 3/3, **20초 2/2** — 길이 20.0초·120fps, 쓰기 백로그 없음).
  - 마이크: Auto → Subcardioid 1채널, All → Stereo 2채널, 1080p·4K 해상도 동일(`wind_noise_supported=true`).
  - 정지→다음 촬영 수락: 1080p stop 223~250ms·수락 22~53ms, 4K stop 319~332ms·수락 28~33ms.
  - 4K 16:9 포맷 + 4:3 → 2880x2160(크롭, stop 1.46초).
  - 멀티캠 센서: `supportedBackCameraIDs = Back Camera, Telephoto, Ultra Wide`(합친 카메라 제외), 앱 목록 1080p@[24,25,30,60]·1920x1440@[24,25,30,60]·4K@[24,25,30].
  - 센서 카탈로그: iPhone19,7 / iOS 27.2 빌드로 센서 5개(전면 Front Ultra Wide 포함)·포맷 334건 저장.
- 한계: 4K 120은 쓰기 경로가 무거워 다른 카메라 작업과 겹치면 실패할 수 있음(조용한 조건 20초까지 확인, 더 긴 테이크·열 상태 미확인). 화면 탭 동작(설정 패널 통합, 연동 필터, 낮은 해상도 접기)은 UI 자동화 불가로 육안 확인 전.

## REVIEW1020B: 코드 리뷰(3방향) 반영 — SensorCatalog·멀티캠·포맷 메뉴 (소스 `c0c1eaa` 이후)
- 리뷰 방식: 정확성·회귀 / 동시성·저장·성능 / UI·UX·테스트 품질을 서로 독립된 읽기 전용 리뷰어 3명이 `112ad91..HEAD` diff로 수행, 코드로 확인된 지적만 반영.
- **높음** 멀티캠: 이전 빌드에서 저장한 합친(Dual/Triple) 후면 카메라 선택이 남아 있으면 쌍 선택이 nil이 되어 시작 불가 → `discoverCameraPair`가 실제 센서가 아닌 저장 ID는 무시.
- **중간** 포맷 메뉴 열기만으로 설정·렌즈가 바뀔 수 있음 → 열 때 비율 정리는 렌즈를 바꾸지 않음. 수평 고정 중 해상도·프레임 탭이 비율을 바꾸던 문제 → 수평 고정 중에는 비율 유지. 프레임 탭 후 비네이티브 비율이 남던 문제 → 래스터의 네이티브 비율로 정리.
- **중간** UI 테스트 데모 렌즈(`demo-*`)가 실제 기기의 센서 카탈로그로 저장되던 문제 → 데모 캡처는 저장 안 함. 일부 센서가 빠졌거나 라이브 센서가 더 많은 포맷을 가지면 재조사. 포맷 변환 결과를 센서 집합별로 캐시, 카탈로그 파일은 백업 제외.
- **낮음~중간** 렌즈만 바뀔 때 비율에 맞지 않는 래스터를 유지해 크롭이 다시 생기던 문제 → 네이티브 래스터만 유지. 일회성 포맷 초기화가 전면 카메라 사용자를 후면으로 옮기던 문제 → 전면은 유지.
- 테스트: `SensorCatalogStore` 주입(`store:`)으로 유닛 테스트가 기기 저장본에 의존하지 않게 하고, 카탈로그 프로브는 격리 폴더를 사용, 데모 렌즈·누락 센서 갱신 테스트 추가, `testRESTART1020`에 시간 상한(정지 5초·수락 2초) 추가, 빈 `photoCameraControls` 제거.
- 제안만(미구현): 고정(pin)한 값을 화면에서 구분하는 표시 — UIMIN1017A에 따라 사용자 결정.
- 검증(소스 동일): iPhone 18 Pro Max 조용한 조건 전체 833건·41 skip·실패 2(`testAPRAUT1007…` 조리개 값 nil — 단독 통과 이력 있음, `testHFR1020…` 전체 실행 중 호스트 앱과 겹칠 때만 실패). 4K@120 20초 녹화를 **라이브 프리뷰를 붙인 채** 2회: 모두 통과(길이 20.04/20.07초, 120fps, 프리뷰 프레임 2620/2744). 같은 소스의 iPhone 11 Pro 전체 실행은 다른 세션과 기기 사용이 겹쳐 무효(82건 실패, 지도·카메라 경쟁) — 단독 재실행 미완.

## TFREL1020C: TestFlight 1.0.3 (41)
- 소스 `52e6d76`(`546705e` 리뷰 반영 + 빌드 번호 41). `xcodebuild archive`(Release, generic iOS) → `-exportArchive`(app-store-connect, 팀 4FWG8XXYM7) → `xcrun altool --upload-app`, Delivery UUID/build ID `34791732-ae67-4444-81b8-d68256a1d151`, 1.0.3 트레인 VALID. 산출물 `~/SG2801-devlogs/TF41/`.
- BOKKI CAM Internal 그룹(`6a07ae25-4122-4f8d-b215-16874a39683b`) 추가 204, 그룹 빌드 목록 최상단·`IN_BETA_TESTING`(API 기준, 테스터 앱 화면은 미확인), '테스트할 내용' ko/en-US 입력.
- 빌드 41 = 빌드 40 + 네이티브 비율만 표시 + 코드 리뷰 반영(멀티캠 저장 선택 무시, 포맷 메뉴·카탈로그 보강).
- App Review: 제출은 여전히 빌드 39(WAITING_FOR_REVIEW). 41로 교체하려면 제출 취소 후 재제출(대기열 초기화) 필요 — 사용자 결정 대기.

## TFREL1026A: TestFlight 1.0.3 (106)
- 소스 `dafcf77`(+빌드 번호 106). `Scripts/testflight_release.sh` 전체 흐름: archive(Release, generic iOS) → `-exportArchive`(app-store-connect, 팀 4FWG8XXYM7) → `altool --upload-app`. Delivery UUID/build ID `83325d37-e509-4217-ac93-b351d7bd42e2`, 22,197,495 bytes, 1.0.3 트레인 **VALID**. ASC 확인: 1.0.3 최대값 105 → 106.
- BOKKI CAM Internal(`6a07ae25-4122-4f8d-b215-16874a39683b`)에 `assign: assigned`, 그룹 빌드 목록 최상단 106 확인(`group_builds=10`). 테스터 앱 화면의 '테스트할 내용'은 이번에 입력하지 않았다.
- 106 = 105 + **TFIX1026A**(24MP가 애플 지연 사진 전달에 들어가 LUT·크롭·수평·인물 조명이 무효화되던 문제 — `StillPhotoBakedEffectPolicy`가 세션 트랜잭션 전에 판단, 값이 바뀌면 재구성) + **TFIX1026B**(버스트가 원본을 그대로 저장하던 문제 — 프레임마다 `enqueueSinglePhoto`로 보정, 네이티브 발행 차단) + **UIMIN1017A**(사진 종횡비 선택 복구: `photoAspectRatio` 분리·`camera.photo.aspectRatio` 저장·센서 메뉴 `Aspect Ratio` 행, 해상도 목록은 표준 비율만) + `photo_resolution_inventory` 진단.
- 미검증: 이 세 빌드에 실린 수정은 **전부 기기 실행 전**이다. 11 Pro·18 Pro Max가 이 Mac에 붙지 않아 확인하지 못했고, 검증 근거는 소스·호스트 테스트(StillModes 64, 스토어 3은 컴파일만)·빌드 성공뿐이다. 기기 확인 항목은 `docs/verification-history/2026-10-26-uimin1017a-photo-aspect.md` §6-2와 `2026-10-26-tfix1026a-lut-resolution-bypass.md` §5.

## FSTALL1026A: TestFlight 1.0.3 (107)
- 소스 `28faa60`(+빌드 번호 107). Delivery/build ID `8dcdb303-ed7b-4dd4-ae55-bca2d16a82b9`, 1.0.3 트레인 **VALID**. BOKKI CAM Internal 그룹 목록 최상단 107 확인.
- 107 = 106 + **세션 시작 watchdog**. `AVCaptureSession.startRunning()`이 반환되지 않아 앱이 영구히 얼던 10-26 프리즈(로그 `E2EFECC1…`, 마지막 이벤트 `camera_preview_buffer_policy`)를, 락 밖 전용 큐 + 4초 상한 + wedge 세션 격리로 바꿨다. 타임아웃은 `sessionStartTimedOut`으로 올라가 컨트롤러의 기존 콜드 폴백이 새 세션으로 재시작한다.
- 진단에서 가설 하나 폐기: 런타임 에러 후 세션은 **이미 새로 만들어져 있었다**(`single_session_recreated_after_reset`, quarantine 0). 그래서 강제 교체·backoff는 넣지 않았다.
- 미검증: 기기 실행 없음. 정상 시작 지연(4초 상한이 정상 경로를 방해하지 않는지), 재현 조건에서 `camera_session_start_watchdog_fired` → 콜드 폴백 복귀, 정상 로그에 watchdog 오탐이 없는지를 107에서 확인해야 한다. `docs/verification-history/2026-10-26-fstall1026a-session-start-watchdog.md` §4.
