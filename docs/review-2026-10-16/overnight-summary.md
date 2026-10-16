# NGT1016A — 2026-10-16 야간 작업 요약

대표님 취침 중 진행한 점검·수정·실측의 요약입니다. 측정하지 않은 항목은 효과로 보고하지 않았고, 모든 변경은 **미커밋** 상태입니다(커밋·push·TestFlight는 요청 전까지 하지 않음).

## 1. 코드 변경 (작업 폴더, 컴파일 확인: acceptance r8 TEST BUILD SUCCEEDED, 정식 Release archive 검증 PASS)
| ID | 변경 | 파일 | 근거/검증 |
|---|---|---|---|
| MODSW1015A | 곧 폐기될 단일 세션의 video-data/depth 출력을 떼는 session commit 생략(`advanceVideoFrameSinkGeneration(detachesOutputs:)`) | CameraCaptureService.swift, CameraCaptureController.swift | 아이폰18 벤치 3회: 모드전환 중앙 790→706~727ms, p95 2808→1408~1460ms, max 3143→1515~1618ms. 아이폰11: 중앙 790ms/p95 1069ms/max 1197ms(이전 11 기록 중앙 1851ms) |
| MODSW1015A | 단계별 시간 진단 이벤트(single_reconfigure/graph/warm/reset/binding timing) | 위와 동일 | 병목 분석용, 동작 불변 |
| HORIZON F1 | 수평 고정 Metal 렌더러에서 CVMetalTexture를 GPU 완료까지 보존 | HorizonLockMetalRenderer.swift | 코드·SDK 문서 근거. 기기 회귀 검사는 대기 |
| AIRPODS H1 | AirPods 녹음기 시작 실패 시 일반 마이크로 녹화 계속(권한 거부·취소는 기존대로 오류) | CameraCaptureController.swift | 컴파일 확인만. AirPods 실기 확인 대기 |
| NIGHT | 촬영별 `photo_native_capture_telemetry`(ISO·노출·우선순위·ZSL 등) | CameraCaptureService.swift | 아이폰11 사진 촬영에서 이벤트 생성 여부는 다음 실행에서 확인 |
| UIPOL1016A | 팝업 메뉴 glass 표면·선택 행 강조, 설정 패널 glass·행 윤곽, 온도(자원 상태) 패널 상태 카드/아이콘 행/그래프. 크기·위치·버튼 불변 | CameraSettingsPopoverViews.swift, CameraControlsView.swift, CameraResourceStatusPanel.swift | 온도 패널은 아이폰11 실기기 화면 확인(스크린샷). 팝업·설정 패널은 화면 미확인 |
| UIPOL1016A | 수락 전용 `-ShotGuideUITestShowResourceStatus` 실행 인자 | ShotGuideCameraView.swift | `#if DEBUG \|\| SHOTGUIDE_RECORDING_ACCEPTANCE` 안, 정식 앱에는 없음 |

`CameraAdvancedSettingsView`(ShotGuideCameraView.swift)는 어디서도 표시되지 않는 코드이며, 실제 설정 메뉴는 톱니바퀴로 펼쳐지는 컨트롤 패널입니다.

## 2. 실측 요약 (원자료: /private/tmp/SG2801-devlogs/{MODSW1015A,NGT1016A,PERFV1015A})
- 아이폰11 Pro (iOS 27.0.1): 모드 전환 126건 PASS, 앱시작→프리뷰 1373ms, 사진 12MP 셔터→저장 0.74~1.08s, 프리뷰 프레임 지연 94ms, 4K60 Video/Creator PASS, Cinematic 4K60 미지원.
- 아이폰18 Pro Max (iOS 27.2): 사진 48MP 셔터→저장 2.76~3.34s, 모드 전환 위 표.
- 열: 아이폰11 로그의 열 상태 정상 44% / fair 43% / serious 13%(벤치 세션 위주라 일상 발열로 일반화 불가).
- 녹화(아이폰11 FHD30, 5초): 파일 디코드 정상(156프레임, 30.01fps, 오디오 포함). stop→idle 1.93s, 전체 저장 4.49s. 어두운 방이라 probe의 검은 장면 판정이 failed로 표시됨(환경 요인, 파일 결함 아님).

## 3. 알려진 문제 / 후속 (보고서: 이 폴더의 4개 audit)
1. **HUD 멀티카메라 녹화는 ReplayKit 시스템 화면녹화(whole_application)** — 촬영마다 시스템 허용창이 필요하고, 해당 촬영만 processing mode가 hardwareOnly→softwareAndHardware로 바뀜(MCOPT82901 충돌). 무인 시험에서는 시작 시간초과. 허용창이 화면에 남으면 다른 시험이 가려짐.
2. 멀티카메라 런타임 오류(-11800/-16401): 아이폰18 dualCapture→단일 모드 전환 0.2초 뒤, 모드 전환 수정 빌드 2/3 실행에서 발생(복구는 되나 사진 모드로 떨어짐). 원인 미확정.
3. 4K 멀티카메라: writer 시작 지연(15.4s 락), back-pressure 1회로 take 실패, 자동 4K+4K(hardwareCost 1.0), 크래시 복구 없음 — multicam-hud-audit.md.
4. 수평 고정: 켤 때 세션 재시작 0.45~0.80s, 프레임 복사·GPU 동기 대기, 고정 ±30° 크롭(출력 약 43%) — horizon-lock-audit.md.
5. 야간/인물/시네마틱/LUT: 야간 모드 공개 API 없음(우선순위 .quality 이미 요청), 인물은 깊이 가능 카메라 강제 필요, 시네마틱은 아이폰11 미지원 추정, LUT 미리보기 CPU 복사·녹화 후처리 — image-quality-audit.md.
6. AirPods: 로그상 성공 사례 없음(11건 모두 no_bluetooth_route_evidence), 중단 처리·고음질 옵션 미요청 — airpods-audit.md.
7. 가로 화면 검사: 물리 회전 필요(미실시). 세로 화면은 확인.

## 4. 대표님이 해 주실 것
- 아이폰11 화면에 남은 "'BOKKI CAM'에서 화면 기록을 허용하겠습니까?" 창에서 **허용 안 함**을 눌러 주세요(제 시험이 띄운 창입니다).
- 아이폰11에서 AirPods를 연결하고 airpods-audit.md의 확인 절차 10단계를 수행하면 결과를 로그로 판정할 수 있습니다.
- 가로 화면: 폰을 가로로 돌린 뒤 앱 화면을 한 장 보여 주시면 확인하겠습니다.
- 아이폰18의 BOKKI CAM은 개발 서명 1.0.3(26)입니다(원래 27). TestFlight 27을 다시 받으면 원상태입니다.

## 5. 아이폰11 녹화 시험 결과 (n3, 2026-10-16 07:15, HUD 끔, 허용창 해소 후)
| 시험 | 결과 |
|---|---|
| 4K30 단일 영상 5초 | 저장 파일 정상(3840x2160→2160x2880 크롭, 164프레임, 30.01fps, 오디오 포함, A/V 시작 차이 0). 시작 반응 353ms. **정지→다시 촬영 가능 3.6s, 원본 저장 4.0s, 전체 저장 9.7s** |
| 멀티카메라 FHD(HW only) 2회 | 완료. 시작 1.2~1.95s, 정지→idle 1.3s, 원본 저장 1.8s, 전체 저장 3.1~3.4s |
| 멀티카메라 4K(HW only) 1회 | 완료. 시작 0.58s, 정지→idle 0.61s, 원본 저장 1.37s, 전체 저장 12.6s. 열 상태 nominal. 이전 로그의 4K 멀티카메라 실패 패턴은 이번 빌드에서 재현되지 않음(1회 표본) |

- probe가 4K 단일 영상을 failed로 표시한 것은 파일 결함이 아니라 시작 직후 약 0.5초(16프레임)의 어두운 프레임 때문입니다(원본·처리본 동일, 이후 정상 밝기). 시험이 카메라 시작 0.35초 뒤에 녹화를 시작한 영향으로 추정(미확정). 실제 사용에서는 미리보기가 안정된 뒤 녹화하므로 재현 가능성은 낮음.
- **가장 큰 저장 지연 원인(확정, 로그): 4K 영상 정지 후 `video_aspect_crop_applied` 2,993ms** — 4:3 크롭을 AVAssetExportSession(HEVC 재인코딩)으로 전체 영상에 적용하고 그동안 `recording_capture_rearmed`가 대기합니다(CameraCaptureService.swift `applyVideoAspectCropIfNeeded`, 호출 5곳). 녹화 길이에 비례(30초면 약 18초 추정)하고 2세대 재인코딩이라 화질에도 불리합니다. 이후 노이즈 제거 5.2s는 이미 백그라운드입니다. engineering-rules RECSP1015A(다음 촬영 가능 시점과 후처리 구분)에 어긋납니다.
  - 권장: (1) 정지 직후 즉시 rearm하고 크롭을 지연 처리 단계로 이동(작업 저널·복구 흐름 영향 → 기기 검증 필수), 또는 (2) 4:3 센서 포맷이 있는 기기에서는 처음부터 4:3으로 녹화해 크롭 제거. 예상 효과(추정): 정지→촬영 가능 3.6s → 약 0.6s.
- 설정 패널(컨트롤 펼침)의 새 스타일을 실기기 화면으로 확인했습니다(유리 컨테이너·둥근 행·윤곽선). 팝업 메뉴는 화면 미확인.

## 6. 오전 추가 반영 (대표님 결정, 미커밋·기기 검증 대기)
| ID | 결정/증거 | 변경 |
|---|---|---|
| NATIVE43 | 4:3 영상의 크롭 재인코딩(4K 정지 후 2,993ms, 2세대 HEVC)을 없앰. 아이폰11 Pro는 4032×3024@30 네이티브 4:3 포맷 지원(광각·망원·초광각·전면) | 4:3일 때 `VideoCombinationFormatPolicy.options`가 네이티브 4:3만 표시·선택, 저장된 16:9 해상도는 4:3 선택 시 최적 네이티브 조합으로 교체+안내, 4:3 포맷이 없는 렌즈는 4:3 항목 비활성. 16:9·1:1 불변. 기본 비율이 4:3이라 기본 상태에서는 4K 60fps가 숨겨지고 16:9 선택 시 사용 가능 |
| HUDLIVE1016A | 아이폰18 로그: PIP+HUD ReplayKit 녹화가 정지 시 2/2 "오디오/비디오 믹싱 실패". RTPIPH1006(10/06)에서 실시간 GPU 합성+VideoToolbox 하드웨어 인코딩이 아이폰11 Pro FHD(330/330/330프레임, 검증 PASS)·아이폰18 FHD/4K에서 성공 | `AppScreenRecordingPolicy.usesSystemRecording`이 기본 false(ReplayKit는 명시 선택 시만). HUD 켠 멀티카메라는 실시간 하드웨어 합성 → 실패 시 녹화 후 하드웨어 합성으로 대체, 허용창 없음. 단위 테스트 갱신 |
| MPFASTAF1016A | 아이폰18 멀티포토: 셔터→촬영 완료 5.2s/2.5s, 초점·노출 안정 대기 4.0s/1.4s가 70~80%, 실제 촬영 0.2s | 사용자가 초점을 맞춘 센서는 안정(선명)될 때까지, 나머지는 자동으로 최대 0.5s 후 촬영. 순서: 초점 맞춘 센서→나머지→망원 마지막. `MultiPhotoCaptureSettlingPolicy`/`MultiPhotoCapturePriorityPolicy`에 선택 인자·새 순서 함수 추가(기존 기본 동작/테스트 불변), 서비스에서 사용자 초점 센서 기록 |
| UIPOL1016A | 설정 패널 아래 가장자리에 다음 행 윗부분이 걸려 보임(캡처 확인) | 패널 내용을 같은 둥근 모양으로 클립하고 아래쪽 12pt 페이드 |

검증 대기열(공용 Xcode 잠금 대기): 빌드 r9+정식 n2 → 아이폰11 화면 캡처(n4) → 단위 테스트(n5: CameraFeatureModelsTests) → 멀티포토 타이밍(n6) → HUD 켠 멀티카메라 FHD/4K(n7) + 패키지 테스트(AppScreenRecording·MultiPhoto 정책).

## 7. n8/n9 후속 (아이폰11, 2026-10-16 오후)
- 호스트 정책 테스트(멀티포토 대기·우선순위, 화면녹화 정책) 통과: XCTest 15개 실패 0, Swift Testing 통과(`NGT1016A/hosttest.out`).
- 앱 타깃 `VideoCombinationFormatPolicyTests` 전체 통과(아이폰11, acceptance r10, n9). 수정한 4:3 기본값 대응 테스트 포함.
- 멀티포토 2회차 멈춤(8.8s, `-11819/-11873`, 순차 촬영 폴백 16.2s)과 n9 재현: 런타임 오류 직전에 `capture_session_interrupted reason=3`(videoDeviceNotAvailableWithMultipleForegroundApps)가 반복 기록됨(`n9-diag.jsonl`, 기존 로그에도 같은 패턴, underlying `-12785`). XCTest 호스트(러너가 앞에 있는 상태)에서 주로 발생하므로 하네스 영향 가능성이 높으나 미확정. 새 초점 정책과는 무관(멈춤은 초점 대기 이전 단계).
- 미해결: 실사용에서 reason=3(분할 화면 등) 시 그래프 시작 지연 감시(watchdog) 필요 여부는 일반 실행(비 XCTest) 반복 측정 후 결정.
- 속도 개선 주장 보류: 정상 회차 2.75s/3.33s는 10/05 기준 2.35s보다 빠르지 않음. n9 타이밍은 테스트 내부 리포트가 복원 시 삭제되어 총 16.5s(3회)만 확보.

## 8. 멀티포토 셔터 지연 일반 실행 측정 (아이폰11, n11, acceptance r11, XCTest 없음)
- 프로브: 기존 장시간 사진 경로 + `-ShotGuideUITestShutterOnly`(acceptance 전용, 후처리 대기 생략). 10장 모두 완료, 런타임 오류·멈춤 없음. 환경설정·기존 파일 불변, 일반 앱 복원 확인.
- 셔터→원본 저장 결과: 중앙 2,614ms, 최대 2,678ms, 최소 1,757ms(1회). 셔터→다시 촬영 가능 +약 50ms. (촬영 대상 센서는 망원 1개, 기본 선호 센서)
- 1회 타임라인(셔터 후): 프리뷰→촬영 그래프 전환 0.67s → 초점·노출 안정 대기 0.52s(자동 상한 0.5s 동작) → 사진 요청~델리게이트 1.18s → 원본 저장 0.16s → 프리뷰 복원 약 +0.45s.
- 결론: XCTest에서 보이던 8.8s 멈춤/런타임 오류는 일반 실행 10장에서 재현되지 않음(XCTest 호스트의 reason=3 영향 가능성 강화). 다음 단축 후보: 그래프 전환 0.67s(프리뷰 세션 재구성), 실제 촬영 1.18s(품질 우선순위 balanced).
