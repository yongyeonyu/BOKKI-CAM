## 2026-09-14 TMPALL914A — 통합 수정·검증·TestFlight 90914 완료 / 실기기 대기

- `VIDEN914A1`: 저장된 Horizon Lock 설정이 현재 포맷에서 지원되지 않아도 Video 진입 전체를 막지 않도록 비동기 preflight를 세대별 취소한다. 미지원 시 잠금만 해제하고 최대 FPS를 복원해 Video로 진입하며, runtime 복구가 Photo로 전환된 뒤 늦은 preflight가 Video를 다시 적용하던 경쟁 조건도 차단했다.
- `CILAG914A1`: Cinematic 인물/배경 LUT는 프레임과 마스크를 동일 timestamp·orientation·색상 계획으로 결합하고, Vision은 one-in-flight + 최신 대기 프레임으로 제한했다. thermal 상태별 마스크 해상도(512/448/384/320/256)와 기존 FPS 보호를 유지해 한 박자 늦은 LUT 추적을 줄였다.
- `HUDED914A1`: HUD 편집 진입/종료를 명시적으로 분리했다. HUD Off에서 Edit를 누르면 HUD를 켜고 편집하며, 선택한 위젯만 이동·크기 조정되고 바깥 탭은 선택만 해제한다. 녹화 중에만 편집을 차단하고 종료는 메뉴의 Done Editing HUD로만 수행한다.
- Creator는 실제 152pt 하단 컨트롤과 prompt/keyboard 상태를 반영해 전체 카메라 영역을 사용한다. 명시적 Dual 해상도/FPS 선택은 실제 format 재구성을 우선하고, 상단에는 requested→applied 값을 표시한다. 기존 원본+LUT 동시 저장, preview/save 색상 계약 및 회전 저장 수정은 보존했다.
- 최종 자동 검증: `models-final.xcresult` **321 실행 / 319 통과 / 2 기존 device-only skip / 0 실패**, 리뷰 보완 후 `unit-r3.xcresult` **189 실행 / 187 통과 / 2 skip / 0 실패**. 영향 UI 7개 시나리오는 최종 재실행 조합(`ui-r2` 6개 + 올바른 시작 모드의 `ui-r3`, runtime 경쟁 수정 후 `ui-r4`)에서 모두 통과했다. `ShotGuideCameraKit` CameraUIContractTests **7/7**, 패키지 경계 감사 **8 manifest / cycle 0 / 금지 위반 0**, `git diff --check` 통과.
- 배포 앱 소스는 `main c30293d29e0eec2a02d8c65bd9e352169962b68a`; 앱·확장·Watch build를 `90914`로 동기화하고 같은 해시를 `/Users/u_mo_c/Library/Developer/Xcode/Archives/2026-09-14/ShotGuide-build90914-TMPALL914A.xcarchive`로 archive했다. archive/codesign/export/upload 모두 성공했다. MapLibre/OpenCV 공급 framework dSYM 누락 경고는 있었으나 upload 성공과 분리한다.
- App Store Connect build `b541d2bf-017d-42eb-8d25-442770cb44ce`: `VALID / READY_FOR_BETA_TESTING`. `ShotGuide Internal`(`6a07ae25-4122-4f8d-b215-16874a39683b`) association POST 204, API에서 **87개 빌드 / 테스터 1명** 확인. Chrome 빌드 화면에서도 **1.0.0 (90914) / 테스트 중 / 90일 후 만료**, 테스터 화면에서 **내부 그룹·1명·87개 빌드**를 직접 확인했다.
- 테스터 화면의 현재 설치 버전은 `1.0.0 (90913)`이고 iPhone 14 Pro·iPad·Watch는 action-time 조회에서 모두 `unavailable`이다. 따라서 90914 TestFlight-client 설치·실행, 실제 Horizon/Core Motion, HUD touch/resize, Cinematic 추적, Creator 해상도·색상·녹화는 아직 실기기 PASS가 아니다. 완료 구현은 `temp.md`에서 모두 제거했다.

## 2026-09-13 TFBLD913A1 — TestFlight 90913 Internal 배포 완료

- MICWF913A1 3마이크 실입력 준비/파형과 ROTMN913A1 단일 영상 모드 Rotation 메뉴 제거를 코드리뷰했다. 회전 하위 메뉴를 연 채 대상 모드로 전환할 때 root로 복귀하도록 잔류 상태를 보완했다. `models-r1.xcresult`: **184 실행 / 2 skip / 0 실패**, `ui-r1.xcresult`: **7 실행 / 0 실패**, 리뷰 보완 후 `ui-r3.xcresult`: 영향 UI **3 실행 / 0 실패**. `git diff --check`와 pbxproj lint 통과.
- 앱 소스 `main d0dd74eb1870854414468b851cf32d352195cd1e`를 origin에 push한 뒤 같은 해시로 `1.0.0 (90913)`을 archive했다. 최종 archive `/Users/u_mo_c/Library/Developer/Xcode/Archives/2026-09-13/ShotGuide-build90913-TFBLD913A1-r3.xcarchive`, codesign verify와 upload 성공. 첫 시도들은 디스크 공간 부족 과정에서 중단됐고, 활성 빌드가 없는 과거 재생성 가능 DerivedData 캐시만 37GB 정리했다. MapLibre/OpenCV 공급 dSYM 경고는 남았지만 export/upload 성공과 분리한다.
- App Store Connect build `fb397ca4-1f18-4771-9618-de071fc68c20`: `VALID / READY_FOR_BETA_TESTING`. `ShotGuide Internal` association POST 204, 그룹 **86개 빌드 / 테스터 1명** API readback 완료. Chrome 그룹 빌드 화면에서 **1.0.0 (90913) / 테스트 중 / 90일 후 만료**, 테스터 화면에서 **내부 그룹·1명·86개 빌드**를 직접 확인했다.
- 테스터 화면의 현재 설치 버전은 `1.0.0 (90912)`다. 따라서 90913 TestFlight-client 설치·실행 및 실제 Front/Rear/Omni 마이크/촬영 검증은 완료로 확대하지 않고 temp.md 통합 실기기 큐에 유지한다.

## 2026-09-13 ROTMN913A1 — 단일 영상 모드 회전 메뉴 제거

- Video, Slow Motion, Time Lapse, Cinematic의 센서 플로팅 메뉴에서 Rotation 항목·선택값 요약을 숨겼다. Photo·Portrait·Multi Camera·Multi Photo·Creator 등 나머지 모드와 실제 preview/저장 방향 계산은 변경하지 않았다.
- `build/validation/ROTMN913A1/ui-r1.xcresult`: 네 대상 모드 Rotation 비노출, Video Resolution/FPS 동작, Photo Rotation 선택·preview aspect 회귀 **3 실행 / 0 실패**, `TEST SUCCEEDED`.
- `build/validation/ROTMN913A1/ui-multicam-r1.xcresult`: Multi Camera의 Front/Rear 독립 Rotation 선택 유지 **1 실행 / 0 실패**, `TEST SUCCEEDED`.
- 최종 `git diff --check` 통과. 이번 요청에는 커밋·push·TestFlight 배포가 포함되지 않아 수행하지 않았다.

## 2026-09-13 MICWF913A1 — Enhanced Video 실제 3마이크 파형·녹화 준비 검증

- 원인: 일반 Video의 Enhanced 모드가 선택 포맷에서 MultiCam audio graph를 만들지 못하면 표준 세션의 단일 Omni만 실제 입력으로 남아 Front/Rear가 `N/A`였다. 동일 신호를 세 카드로 복제하지 않는 기존 안전 정책은 유지했다.
- 수정: Enhanced Video의 포맷 선택을 MultiCam 지원 포맷으로 제한하고, `AVCaptureMultiCamSession`의 Front/Rear/Omni audio port를 각각 별도 output/delegate에 연결한다. 녹화 시작은 세 고유 route의 실제 첫 sample이 모두 1초 freshness 안에 들어온 경우에만 허용하며, 부족하면 입력 수·live 수를 표시하고 녹화를 막는다. 외장 마이크는 기존처럼 Omni 한 route만 사용하고 Off의 전후면 기본 선택은 변경하지 않았다.
- `build/validation/MICWF913A1/models-r2.xcresult`: CameraFeatureModels + EnhancedMicrophoneRecorder **184 실행 / 2 skip / 0 실패**, `TEST SUCCEEDED`. 세 고유 route 판정, 실제 snapshot 3개, AAC writer·external 우선·중복 route·pause 시간축 회귀 포함. 외장 route 전환 지연 보완 후 `focused-r2.xcresult`도 최종 소스 컴파일·1 pass.
- `build/validation/MICWF913A1/fusion-r1.xcresult`: ClearScene 실제 Front/Rear/Omni 3 route 선택·중복 beam 제거 회귀 **2 실행 / 0 실패**, `TEST SUCCEEDED`.
- `build/validation/MICWF913A1/ui-r3.xcresult`: Enhanced Video의 Front/Rear/Omni 카드와 각 `samples=48` live 파형 **1 실행 / 0 실패**, `TEST SUCCEEDED`. PNG `build/validation/MICWF913A1/ui-r3-attachments/2CA88CD9-1550-4FF3-82B5-F579E7317A55.png` 육안 확인.
- `build/validation/MICWF913A1/ui-regression-r1.xcresult`: 일반 Video의 기존 Front/Rear/Unused 파형·세로 배치 **2 실행 / 0 실패**, `TEST SUCCEEDED`. 첫 ui-r2 실패는 제품 결함이 아니라 launch argument가 Bool로 복원되지 않아 일반 fixture가 열린 테스트 구성 문제였고 전용 simulator flag로 수정했다.
- Apple 공개 API의 MultiCam audio port별 `sourceDevicePosition` 계약과 WWDC의 omni/front/back 동시 audio port 설명을 기준으로 구현했다. 다만 Simulator fixture는 표시 경로 검증일 뿐 실제 내장 마이크 증거가 아니다. iPhone14Pro/iPad/Watch가 unavailable이라 고유 물리 port·실파형·저장 파일 청취/A-V sync는 temp.md 통합 실기기 큐에 남겼다.
- 이번 요청에는 커밋·push·TestFlight 배포가 포함되지 않아 수행하지 않았다.

## 2026-09-13 TMPIN913A1 — 승인 계획 구현·자동 검증 완료

- 후속 브라우저 readback 완료: 기존 로그인 오류 URL 대신 대상 그룹에 재접속하여 인증된 화면 확인. ShotGuide Internal 빌드 목록에 `1.0.0 (90912) / 테스트 중 / 90일 후 만료`, 그룹 `1명의 테스터 / 85개의 빌드` 표시. 테스터 탭에도1명 표시되고 설치 버전은90911이다. 따라서90912 배포/그룹/브라우저 게이트는 완료,90912 client 설치와 실촬영은 아직 별도다. temp.md의 완료된 배포 항목을 제거했다.

- 90912 Apple `VALID`, build ID `2ddb3507-e900-4dd4-8f07-5b87419ce974`. ShotGuide Internal association POST 204 후 `IN_BETA_TESTING`, 그룹85개 빌드 중90912 및 테스터1명 API readback 완료. 브라우저 새로고침 시 authResult=FAILED 로그인 화면으로 이동하여 재로그인을 요청했다. 따라서 **브라우저 build/tester 노출은 미완료**, TestFlight-client 설치·실촬영도 미확인이다. API 성공을 브라우저/실기기 완료로 확대하지 않는다.

- 배포 source `e636a051946e99c52586ece151c76228f5eb9bcd`: main/origin 일치·clean 확인 후 `1.0.0 (90912)` archive/서명 검증/export-upload exit 0. 20:02 KST 업로드 성공. 공급 MapLibre/OpenCV dSYM 누락 경고는 남았으나 업로드 실패가 아니다. 근거: `build/validation/TMPIN913A1/archive-source.txt`, `archive90912.log`, `export90912.log`. Apple 처리 및 Internal readback은 아래 최종 기록으로 구분한다.

- 인터뷰 확정: Creator Prompt Top/Bottom/Side 3종, 선택 센서 입력 해상도에서 최대 FPS, main 커밋/푸시 및 TestFlight Internal까지. 원본+LUT 동시 저장과 정상 색감은 유지한다. 이전 Processed Only 강제 초안보다 LUTOK913A1 최신 확인이 우선하며, 사용자가 고른 저장 옵션을 그대로 따른다.
- HZFIX913A1: Core Motion 시작 직후 isDeviceMotionActive 조회를 유효 timestamp 샘플 readiness로 변경. 초기 오류는 Video를 유지하고 잠금만 해제한다. 입력 해상도 유지·지원 최대 FPS를 선택하며 출력은 고정 안전 영역을 짝수 픽셀로 크롭하고 업스케일하지 않는다. preview와 writer는 동일 처리 sampleBuffer를 소비한다.
- MCROT913A1: 독립 DualAspect의 동일 native 프레임에서 previewRotation과 captureRotation이 달랐던 저장 기준을 preview 기준+pane offset으로 통일. 순수 회전 계산은 기존 CameraPreviewKit에 공통화했다. 원본→DualAspect 처리→LUT derivative의 실제 decoded marker 방향 및 LUT 색변화 회귀 추가.
- HUDED913A1: 편집/선택 상태 분리, 선택 위젯만 강조·이동·핀치/handle 크기 조절. 바깥 탭은 선택만 해제하고 메뉴 Done Editing HUD로 종료. 선택·최종 드래그/크기 로그 추가. CRLAY913A1: 기존 CameraOverlayKit에서 prompt/남은 camera rect 함께 계산하고 상단 layout 메뉴에 3종 추가, 설정 기억.
- MultiPhoto 출력 메뉴의 고정 Processed Only 표시를 실제 저장 옵션과 일치시켰다. CIBLK913A1의 효과 없는 regional snapshot 조건 수정과 기존 LUT 사진·영상 픽셀 회귀는 보존했다. 새 패키지·외부 의존성·감마 보정 없음.
- 로그 추가 검토: 90911 09:40:15Z scene phase 변경/capture_session_interrupted 뒤 Creator frame sequence 정지. 이 구간을 별도 영구 렌더링 결함으로 단정하지 않았다.
- CameraPreviewKit swift test 3/3, CameraOverlayKit 7/7 통과. 통합 models-r3: 316 실행 / 314 pass / 2 skip / 0 fail, TEST SUCCEEDED. r1 정수형 변환·r2 NormalizedRect 모듈명 충돌 컴파일 오류는 수정했다. 90912 번호 예약(ASC 최신90911 VALID 확인), 아직 배포하지 않음.
- UI r1 테스트 소스의 줄바꿈 subscript 컴파일 오류 수정. ui-r2: 10 실행 중 7 pass / 3 fail. Creator 키보드 편집창 높이1·가로 화면 밖 frame, HUD resize handle이 위치까지 이동하는 회귀를 실제 재현했으며 수정 중이다. 테스트 기대값을 단순 완화하지 않는다.
- crop 후 source CleanAperture/DisplayDimensions/DisplayMask의 잘못된 geometry attachment 전파를 제외하고 색상 태그는 보존하도록 추가 보완; 다음 최종 모델 재실행 대상이다. 기기 iPhone14Pro/iPad/Watch unavailable로 실촬영은 대기.
- 최종 모델 models-r4: 316 실행 / 314 pass / 2 skip / 0 fail, TEST SUCCEEDED. 크롭 geometry attachment 제거·Rec.709 색상 태그 보존 회귀 포함. ui-r2의 세 가지 결함은 keyboard safe-area 중복 차감 제거, 프롬프트 위치가 아닌 내용만 회전, handle 시작 위치 기반 body drag 제외로 수정했으며 ui-r3 검증 중이다. Creator 배치 3종은 Prompt 메뉴가 아니라 상단 Layout 메뉴에 통합했다.
- ui-r3: 9 pass / 1 fail. HUD 손잡이 조절 시 위치 불변·drag/pinch·재실행 복원, 바깥 선택 해제·메뉴 종료, Creator 키보드와 상단 Layout의 Prompt 3종 선택 통과. 실패는 Simulator 방향 알림이 portrait에 머무른 구간이며 orientation-r4에서도 실제 readback portrait 확인. 같은 시뮬레이터만 재시작 후 방향 정상 수신. orientation-r6의 남은 실패는 화면(0,0,402,874) 대비 prompt x=-5.684341886080802e-14, y242, w402, h121.333으로 부동소수점 경계 오차임을 스크린샷/좌표로 확인해 UI containment 검사에 0.5pt 허용값을 적용했다. 제품 배치 기준은 완화하지 않았다. HUD·Creator PNG 직접 확인(검은 카메라는 Simulator demo).
- orientation-r7: 좌/우 가로 전환·프롬프트 화면 내부 배치 1/1 pass, TEST SUCCEEDED. ui-r3의 나머지9 pass와 합쳐 최종 대상 UI10개 모두 통과했으며, 한 번에 UI10 통과한 결과로 혼동하지 않는다. 실제 센서 방향/색상/Horizon·마이크·장시간 저장은 실기기 연결 후 별도 검증. 소스 검토·diff check·pbx lint 통과, main 커밋/푸시와 90912 배포 진행.

## 2026-09-13 LOGRV913A1 — 추가 iCloud 로그 읽기 분석

- 원본: iCloud ShotGuideLogs/ShotGuideLogs-20260913-164958.jsonl, 13,713 events. 혼합90908~90911 중 최신90911 2,194 events(09:31:03Z~09:49:58Z)만 이번 보고에 사용. iPhone15,2 / Apple A16 기록으로 90911 실행 확인. UI 캡처 시계와 UTC 로그 시간을 같은 시간대로 단정하지 않는다.
- HZFIX913A1: 09:39:49Z Core Motion 지원 오류로 Video 시작이 Photo fallback으로 전환됨. 미동작 경로 확인, 지원 조회가 실패한 근본 원인은 미확정.
- MCROT913A1: 독립 DualAspect 두 차례 녹화에서 physical portrait 대비 vertical landscapeRight / horizontal portraitUpsideDown 기록. 실제 파일 preferredTransform과 픽셀 회전 대조 필요.
- LUT preview 오류76건: render_resources_unavailable50건(최대 연속4), sensor_frame_stalled26건(최대 연속12). 전자는 전환 시 일시 발생일 수 있으며 전부 영구 오류로 판단하지 않는다. 저장 LUT 미적용 증거가 아니다. MultiPhoto runtime -11872 이벤트6건도 있으나 중복 콜백 가능성이 있어 독립 실패6회로 단정하지 않는다.
- HUD 전용 조작 이벤트 없음. 구현·빌드·배포는 하지 않고 관련 temp 분석에 근거만 추가했다. 원본 로그는 수정/삭제하지 않았다.

## 2026-09-13 LUTOK913A1 — 사진·영상 LUT 저장 대표님 확인

- 대표님이 사진에 이어 동영상도 원본과 LUT 적용본이 각각 저장됨을 확인하고, 앞선 미적용 보고를 정정했다. LUTRG913A1 저장 미적용 항목을 종료하고 temp.md에서 제거했다.
- 원본+LUT 저장 방식·정상 색처리 경로는 유지한다. 새로운 오류가 확인된 부분만 최소 수정하며 추측에 따른 renderer 변경은 하지 않는다.
- CIBLK913A1 미리보기 상태 불일치 소스 수정은 별도 유지한다. Creator 배치 CRLAY913A1은 이전 요청대로 선택 답변 대기이며 이번 LUT 확인으로 취소하지 않는다. 설치 빌드나 모든 모드별 검증 완료를 추가로 추정하지 않는다.

## 2026-09-13 LUTRG913A1 / CIBLK913A1 — 재발 조사·미리보기 수정 (아래는 정정 전 이력)

- 대표님 최신 확인: 사진에서 원본과 LUT 적용본이 각각 저장되며 이 방식을 유지하는 것이 맞다. 기존 원본+LUT 출력 선택을 보존하고, 저장 정책 변경·기존 Photos 삭제는 하지 않았다. 이 사진 확인을 영상 전체 PASS로 확대하지 않는다.
- CIBLK913A1 원인: `activeRegionalLUT`가 효과 없는 snapshot까지 반환해 View는 Metal preview를 선택했지만 `selectedLUTRequiresPreviewFrames`는 hasEffect=false로 프레임을 끄는 상태 불일치. 실제 효과가 있는 regional snapshot만 활성화하도록 수정. identity/강도0/미로드 cube는 native preview를 사용하고 유효 LUT는 유지한다.
- `build/validation/LUTRG913A1/models-r1.xcresult`: 308 executed / 306 passed / 2 skipped / 0 failed. `selection-r2.xcresult`: 실제 LUT library를 로드하고 Background 선택·강도0/1·identity·All 전환 검사 1 pass. `photo-r3.xcresult`: 내장5종 LUT를 중간톤 JPEG에 deferred priority 적용한 뒤 encoded JPEG를 다시 읽어 RGB 변화 검사 1 pass.
- 최종 `models-r4.xcresult`: 311 executed / 309 passed / 2 skipped / 0 failed. 내장 Teal Punch를 실제 MOV로 export한 뒤 `AVAssetReader`로 원본/처리본 RGB 차이 검사 통과. 이는 Simulator 처리본 픽셀 검증이며 실기기 센서·Photos 저장/선택 경로 검증을 대신하지 않는다. `git diff --check` 통과.
- 공용 renderer 감마 변환 변경 제안은 검증된 원인으로 채택하지 않았다. `CIColorCubeWithColorSpace`의 지정 working space와 cube 해석을 구분하지 않은 일괄 선형화는 적용하지 않았다. 이번 production 변경은 Controller의 활성 regional snapshot 조건뿐이다.
- 실기기 iPhone/iPad/Watch unavailable. 최신 설치 빌드 미확인; 실제 Cinematic 최초 프레임·지속 preview·녹화 시작/종료 및 영상 LUT 최종 파일 readback은 남아 있다. 커밋·푸시·TestFlight 재배포는 이번 작업에서 하지 않았다.

## 2026-09-13 TMPEX913A1 — 통합 구현·검증·TestFlight 90911 완료 / 실기기 대기

- 배포 source `main b7942de2a0fce1fb7e5486e4849aa2bd07accf59`, origin/main 일치·clean 확인 후 archive. `1.0.0 (90911)` archive/서명/export-upload 모두 exit 0. 18:18 KST 업로드 성공, Apple `VALID / APP_STORE_ELIGIBLE`, Internal 추가 후 `IN_BETA_TESTING` 확인. build ID `2c5179b8-09fe-4c88-bda2-831215d1dd09`.
- `ShotGuide Internal` (`6a07ae25-4122-4f8d-b215-16874a39683b`) POST association 204, 그룹 84개 빌드 중 90911 API readback 및 테스터 1명 확인. Chrome 그룹 빌드 화면에서 **1.0.0 (90911) / 테스트 중 / 90일 후 만료**, 테스터 화면에서 **내부 그룹·1명·84개 빌드** 표시 확인. 테스터 설치 버전은 90910이므로 90911 TestFlight-client 설치·실행·촬영을 완료로 간주하지 않는다.
- 근거: `build/validation/TMPEX913A1/archive-source.txt`, `archive90911.log`, `export90911.log`, `release-readback.json`; archive `/Users/u_mo_c/Library/Developer/Xcode/Archives/2026-09-13/ShotGuide-build90911-TMPEX913A1.xcarchive`. 공급 MapLibre/OpenCV dSYM 누락 경고는 기존과 같이 남았으나 업로드/처리는 성공했다. 실패 로그·xcresult·소스·archive는 보존하고 사용이 끝난 임시 build runner만 제거했다.
- 최종 source 검증 `build/validation/TMPEX913A1/models-r5.xcresult`: 307 executed / 305 passed / 2 skipped / 0 failures, `TEST SUCCEEDED`. 복구 `processedOnly` 보존·정확한 LUT cube migration·없는 snapshot 요청 유지·corrupt snapshot 대체 금지 4개 추가 회귀 모두 통과. UI 9 pass와 합계 314 pass / 2 skip / 0 fail. 최종 `git diff --check` 통과.
- 최종 UI `build/validation/TMPEX913A1/ui-r3.xcresult`: 9 executed / 0 failed / 0 skipped, exit 0. HUD 개별 드래그·핀치·재실행 복원, custom layout 복원/메뉴 터치, Creator 상단 Prompt, MultiPhoto 해상도/선택/설정 통합, Enhanced Mic Video-only, Horizon Video-only, LUT All/Person/Background identity 선택 유지 검증. r1/r2 실패 원인은 HUD `.position` 뒤 전체-canvas hit region과 테스트의 AX element 타입/상속 ID 조회였고 수정 후 전체 재실행했다. HUD/Creator/Horizon PNG를 직접 확인했다(검은 미리보기는 Simulator demo).
- MultiPhoto 최종 `recentResult`/thumbnail도 priority 최종 asset과 연결했다. enqueue 실패는 raw Photos 성공으로 대체하지 않고 legacy staging에 출력 정책·촬영 당시 LUT cube sidecar를 기록한다. migration은 명시된 정책과 cube를 보존하며 corrupt snapshot은 현재 library로 대체하지 않는다. 새 회귀 테스트는 models-r5에서 실행한다.
- 수평잠금/HUD 센서 목적의 `NSMotionUsageDescription` 추가. [Apple Motion usage description](https://developer.apple.com/documentation/bundleresources/information-property-list/nsmotionusagedescription) 확인. 실제 Core Motion/권한 동작은 실기기 검증 전이다.
- `build/validation/TMPEX913A1/models-r4.xcresult`: 303 executed, 2 skipped, 0 failures (301 passed), `TEST EXECUTE SUCCEEDED`. r17 build-for-testing 성공. 실제 LUT 사진 픽셀·인물/배경 분리·journal 멱등성, 영상 LUT 실패 전파, 수평잠금 native 크기·중심/코너·450도 연속 회전·오디오 track·pause 시간축, HUD geometry/persistence·지도 PNG cache 검증 포함.
- 저장 계약: 촬영 당시 LUT/region/output policy를 journal에 보존하고 센서별 최종 처리본을 우선 Photos 저장. Processed Only에서는 원본/중간본을 저장하지 않는다. 실패 시 ungraded 성공 fallback 제거. 녹화 중 사진도 동일 최종 처리 경로를 사용한다.
- 유휴 합성: PIP/HUD/audio는 BGProcessingTask에서 CPU 렌더링. 지도는 foreground에서 job 소유 PNG cache와 atomic manifest를 준비하고 idle export는 캐시만 읽는다. 비활성 전환 시 GPU priority/map task 취소, 다음 foreground/idle에서 journal 재개. iOS GPU 제한 근거: https://developer.apple.com/documentation/metal/preparing-your-metal-app-to-run-in-the-background
- MapLibre cancel은 completion을 보장하지 않으므로 continuation을 한 번만 종료하는 gate를 둔다. 없는 PNG와 손상 PNG를 구분하고 지도 누락을 export 성공으로 처리하지 않는다. Provider cache는 최대600개/64MiB, LUT/region과 별도로 재시도한다.
- OpenCV 배포 binary가 static archive여서 Xcode의 static executable 제거 후 빈 framework가 남는 Simulator 설치 실패를 재현했다. 기존 normalize build phase에서 static resource만 `OpenCVResources.bundle`로 보존하고 잘못된 generated framework를 제거한다. 동적 framework 경로는 기존 서명/최소OS 처리 유지. r8 이후 앱 설치 및 XCTest 실행 성공.
- 실기기: 2026-09-13 devicectl iPhone14Pro/iPad/Watch unavailable. 실제 LUT 미리보기/Photos 색차, Live Photo 재생/metadata, Horizon 회전·발열·실제 FPS, 다중 마이크 청취, 잠금 중 idle 처리·저장시간은 아직 검증되지 않았다. Simulator PASS와 분리한다.
- UI touch/render, main commit/push, 새 TestFlight upload/processed/Internal group/browser readback은 진행 중이며 아래 90910 배포 기록과 구분한다.

## 2026-09-13 LAYMN913A1 / LAYMR913A2 — 상단 레이아웃 메뉴 통합

- `MPLAY913A1`: MultiPhoto의 Three rear cameras / 2 by 2 grid 상단 메뉴에도 동일 통합 요구를 확인했다. 현재 구현은 `multiPhotoLayoutMenu`의 공통 `CameraTopLayoutMenu`에 Custom Layout 동작을 주입하고 기존 플로팅 버튼을 제거하므로 이미 포함된다.
- 사진으로 명확해진 대상은 Overlay/Grid가 아니라 Portrait on Top / Equal Split 상단 바다. 공통 CameraTopLayoutMenu에 Custom·Edit/Done·Reset·Use Preset을 넣었으며 MultiCam/DualAspect/MultiPhoto에 기존 지원 범위로 연결했다. Creator의 기존 custom 미지원은 유지한다.
- 플로팅 진입점, 위치 AppStorage 참조 및 드래그 helper 제거. 기존 저장 레이아웃 데이터는 삭제하지 않았다. 상단 swap 버튼/콜백만 제거하고 하단 flip·지도/HUD·PIP mask는 유지한다. 녹화 중 custom action 잠금도 유지한다.
- 레이아웃 편집 영역보다 상단 메뉴를 위에 표시해 Done 접근을 보존한다. Luna 읽기 전용 검토도 편집 중 Done 접근, 지원 모드, 하단 flip 유지와 기존 플로팅 테스트 교체를 확인 항목으로 제시했다.
- `build/validation/LAYMN913A1/ui-r1.xcresult`: iOS 26.5 simulator 앱 컴파일 및 UI 3 pass / 0 fail / 0 skip, exit 0. MultiPhoto 이동·크기·재실행 복원, MultiCam 편집 메뉴 터치, 상단 통합 진입점/하단 flip 존재 확인. `ui-r1-attachments/FE04FD99-BA05-4107-AB4C-71D986B68BFB.png` 육안 확인: 흰색 custom 항목·프리셋이 하나의 상단 popover에 있으며 상단 swap 없음.
- 최종 z-order 보완과 DualAspect fixture를 포함한 `ui-r2.xcresult`: 3 pass / 0 fail / 0 skip, exit 0. `ui-r2-attachments/6665F264-2B36-401F-BDFF-6105DFBBBD42.png`에서 Portrait on Top 메뉴 통합/상단 swap 제거도 육안 확인했다. 실기기 녹화 잠금·회전·HUD 동시 편집 확인은 남아 있다. 커밋·푸시·TestFlight 미실행.

## 2026-09-13 MODSN913A1 — 모드 스냅 강화

- 기존 release threshold 50% → 28%, 작은 흔들림 10% 미만은 유지. 같은 방향의 짧은 flick 예측은 한 칸으로 제한하고 실제 긴 드래그는 여러 모드 탐색을 유지한다.
- UI 실제 간격 88pt를 resolver에 전달해 기본 70pt와의 불일치를 수정했다. 실제 짧은 드래그 전환 기준은 약 24.64pt. 정착 spring response 0.16 → 0.12초, damping 0.9 → 1. 손을 뗄 때 강하게 정착하며 드래그 중에는 손가락을 직접 따라가는 동작을 보존했다.
- `swift test --package-path ShotGuideCameraKit --filter CameraInteractionReducerTests`: 10 pass / 0 fail / 0 skip, exit 0. 로그 `/tmp/MODSN913A1-tests.log`. 좌우 임계값·잡음·예측 폭주·반대 방향 예측·긴 드래그·끝 경계·88pt 간격 및 기존 reducer/visual state 회귀 통과. `git diff --check` 통과.
- 기존 MICEN913A1 수정 보존. 앱 전체 iOS 빌드·실기기 손맛·UI 테스트·커밋·푸시·TestFlight는 이번 작업에서 미실행.

## 2026-09-13 MICEN913A1 — 일반 Video Enhanced Microphone 구현·자동 검증 완료

- 승인 계약: 기본 Off·마지막 선택 저장, 일반 Video만 영어 메뉴, 녹화 중 변경 잠금. On은 실제 공개 방향별 포트로 실시간 voice-first 합성·주변음 보존, 입력 제한/외장 우선 상태 표시. Off는 실제 전후면 data source 선택.
- main 작업 소스: 단일 영상 센서를 유지하는 MultiCam 세션 및 표준 세션 fallback, native 영상 버퍼/추천 codec 설정, 기본 AAC 합성 트랙. 입력 변경은 실제 currentRoute 확인 후 적용하고 동일 외장 입력의 중복 합성을 막는다. Enhanced에서 기존 사후 denoise를 재실행하지 않는다.
- 최종 `build/validation/MICEN913A1/models-r4.xcresult`: 252 pass / 2 skip / 0 fail, xcodebuild exit 0. `ui-r3.xcresult`: 1 pass / 0 skip / 0 fail, exit 0. iOS 26.5 simulator; 총 253 pass / 2 skip / 0 fail. 기존 실기기 전용 4K60/Photo LUT 건너뜀은 실기기 PASS가 아니다.
- recorder 8개 테스트는 44.1k/48k → stereo AAC·영상 크기 보존, 시작 전 오디오 및 epoch 교차, 3개 입력에서 외장으로 교체, 반대 위상 stereo 디코딩 에너지, 중복 route 및 가용 입력 fallback, 공통 pause offset, 오디오 누락 실패, 취소·기존 파일 보존을 검증했다. 기존 ClearScene 잡음/클리핑/중복/주변음 회귀도 통과했다.
- UI에서 영어 메뉴 On/Off의 값 변화 및 Photo에서 숨김을 검증. `ui-r2-attachments/29CF9A66-277F-4EBA-8365-82F3CCBC53B7.png`를 직접 확인했다. 시뮬레이터 입력은 N/A이며 실마이크 파형으로 표시하지 않는다. 초기 build r1 오류 및 ui-r1의 Toggle 쿼리/상속 identifier 문제는 수정 후 재검증했으며 실패 근거도 보존한다.
- iPhone 14 Pro / iPad / Watch: devicectl unavailable. 실제 조용한 음성·팬 소음·야외 주변음 청취, 외장 연결/해제, 실제 해상도/HDR/FPS·pause/resume 동기·저장 속도는 미검증. 이번 범위는 커밋·푸시·TestFlight 제외, 기존 90910 배포 근거와 분리한다.

## 2026-09-13 TFREL913A1 — TestFlight 90910 Internal 배포·브라우저 확인 완료

- BOTTOM913A·MCFIX913B1·COLPTH913A 통합 수정 및 최종 모델/처리 241 pass·2 skip·0 fail, UI 2 pass·0 fail을 배포 대상으로 확정했다. 앱·확장·Watch의 build 번호를 90910으로 동기화했다.
- 배포 소스 `main b008d6d7c4ea1228f99b4c8776d334b8e9d7ce36` commit/push 후 archive·codesign verify·export/upload 모두 exit 0. archive 앱의 bundle ID `com.taption.shotguide`, build `90910` readback. 원격 main 일치와 단일 worktree clean 확인. 후속 문서 커밋은 앱 소스를 바꾸지 않는다.
- archive: `/Users/u_mo_c/Library/Developer/Xcode/Archives/2026-09-13/ShotGuide-build90910-TFREL913A1.xcarchive`. 로그/API 근거 `build/validation/TFREL913A1/`. MapLibre/OpenCV 공급 프레임워크 dSYM 누락 경고는 남았으나 업로드 성공했다.
- ASC build `3ec0357c-df40-4949-ba6a-1c8abedd6a44`: `VALID`, `READY_FOR_BETA_TESTING`. ShotGuide Internal 연결 POST 204 및 그룹 83개 빌드 중90910 포함 확인. 테스터 API는 1명 `INSTALLED`이지만90910 클라이언트 설치를 뜻하지 않는다.
- 후속 ㄱㄱ에서 Chrome 로그인 복구 확인. ShotGuide Internal 그룹83개 빌드 중 `1.0.0 (90910)`의 `테스트 중 / 90일 후 만료` 표시 및 테스터 탭1명 노출을 직접 readback했다. 테스터 설치 버전은 `1.0.0 (90909)`로 표시되어90910 클라이언트 설치·실행은 미확인이다. 브라우저 로그인 대기 게이트는 해소됐으며 실기기 색상/해상도/전환은 별도로 남긴다.

## 2026-09-13 COLPTH913A — 일반 사진/비디오 색상 경로 공통화

- COLSEP913A를 통합 실행. 일반 LUT preview의 입력 색공간 해석·HDR tone-map/EDR 정책·출력 색공간을 `CameraPreviewDisplayColorPlan`으로 옮겨 일반 Photo/Video와 MultiPhoto/MultiCam/Creator/DualAspect가 공유하도록 했다. 일반 경로의 기존 정책은 유지하고 MultiCam 전용 Rec.709/강제 SDR 분기는 제거했다.
- MultiPhoto와 DualAspect의 SDR Metal target도 `.bgra8Unorm`으로 일치시켜 CI의 Display P3 인코딩 뒤 `_srgb` target에서 다시 gamma 인코딩되던 경로를 제거했다. 분석 오버레이는 범위 밖으로 유지했다. DualAspect는 색상 계획을 프레임과 함께 보관하고, 화면 EDR 지원 변경 전의 프레임을 폐기한다.
- 저장 경로 검토: MultiPhotoImageProcessor 기본 계약은 일반 사진과 같은 `.displayP3SDR`; MultiCam writer는 실제 HDR 적용 시 BT.2020 HLG, SDR 시 Rec.709 태그를 쓴다. 원본 우선 저장·LUT 후처리·유휴 합성 정책, 다중 센서와 레이아웃은 변경하지 않았다. 디스플레이 색공간과 파일 인코딩 색공간의 이름이 다르다는 사실만으로 색상 오류를 판정하지 않는다.
- 최종 `build/validation/COLPATH913A/models-r2.xcresult`: **241 passed / 2 skipped / 0 failed**, xcodebuild exit 0, iOS 26.5 Simulator. 일반/멀티사진 LUT 강도 0·0.5·1의 저장 픽셀 비교, 일반·DualAspect Metal surface의 bitmap 대비 gamma, SDR/HDR/EDR 정책, 기존 처리 회귀 통과. 2 skip은 기존 demo-host PHLUT 및 실기기 4K60 항목이다. 1차 models-r1도 같은 집계로 통과했다.
- 최종 `build/validation/COLPATH913A/ui-r1.xcresult`: **2 passed / 0 skipped / 0 failed**, xcodebuild exit 0. MultiCam 공용 레이아웃·센서 메뉴 및 MultiPhoto 5개 레이아웃의 설정/센서 메뉴 회귀 통과. 최종 합계 **243 passed / 2 skipped / 0 failed**. Luna xHigh 읽기 전용 리뷰에서 추가로 입증된 회귀는 없었다. 완료 구현은 temp.md에서 제거하고 실기기 확인만 유지했다.
- 실기기 동일 장면·같은 LUT/강도·처리본의 preview/save 대조는 별도 검증이다. LUT 미적용 원본과 LUT 처리 preview를 직접 비교해 완료 판정하지 않는다. commit/push/TestFlight는 이번 요청 범위에 없어 수행하지 않았다.

## 2026-09-13 MCFIX913B1 — 해상도/전환/미리보기 색상 로컬 수정 완료

- SDR 미리보기의 이중 gamma 인코딩 재현: `CIContext.render(... colorSpace: DisplayP3)`의 이미 인코딩된 값을 `.bgra8Unorm_srgb` Metal target에 쓰면 회색 64가 137이 된다. 같은 CIImage의 bitmap과 `.bgra8Unorm`은 둘 다 64. 재현 스크립트 `build/validation/MCFIX913B1/color-probe.swift`.
- MultiCam/Creator가 공유하는 LUTCameraPreviewView의 SDR target을 `.bgra8Unorm`으로 바꾸고 Display P3 layer 태그를 유지했다. HDR `.rgba16Float`/EDR 경로는 보존했다. 임의 노출/대비/LUT 강도 보정 없음.
- `color-r1.xcresult`: 실제 Metal texture와 저장용 bitmap의 gray/skin/chromatic 픽셀 비교, display color space, HDR display policy **3 passed / 0 failed / 0 skipped**, xcodebuild exit 0. iOS 26.5 Simulator. 실제 촬영 원본과 화면 비교는 별도 실기기 게이트다.
- Apple API 참고: https://developer.apple.com/documentation/coreimage/cicontext/render(_:to:commandbuffer:bounds:colorspace:) 및 https://developer.apple.com/documentation/metalkit/mtkview/colorspace . 원인 확정 근거는 문서 추정이 아닌 위 GPU readback이다.
- 해상도 재선택: requested=4K/applied=1080 fallback에서 같은4K를 다시 선택해도 기존 applySettings는 설정값 차이가 없어 reconfigure를 생략했다. 명시적 센서 해상도/FPS 선택에서만 실제 format mismatch를 재시도한다. 품질/codec-only fallback은 불필요한 재설정을 유발하지 않는다. 4K upscale이나 보호 정책 우회 없음.
- 녹화용 front/back AVCaptureVideoDataOutput의 자동 preview-size 축소도 비활성화해 activeFormat 크기의 원본 버퍼를 요구했다. 기존 기본값 true는 작은 preview 버퍼를 허용한다(Apple: https://developer.apple.com/documentation/avfoundation/avcapturevideodataoutput/automaticallyconfiguresoutputbufferdimensions). 실제 첨부 영상의 축소 원인 확정과는 구분한다. 출력 진단에 front/back preview-sized 여부를 추가했다.
- 상단은 requested→applied 긴 문자열이 잘려 requested만 보이던 표시를 실제 applied 우선으로 바꿨다. 메뉴 체크도 실제 applied를 유지하고 해상도/FPS 페이지에 기존 Applied/제한 상태 안내를 노출했다.
- 전환: 실행 중 preflight의 후보 activeFormat 프레임이 preview로 전달되는 경로를 차단했다. warm start 전체와 직접 format recovery 검사 중에는 session을 정지하고 video callback queue를 drain한 뒤 최종 포맷에서 재개한다. 기존 graph의 실패/취소 시에도 configured 상태면 재개하여 정지 잔류를 방지한다. 녹화 중 재설정은 거절한다. Luna 리뷰의 취소/실패 정지 우려를 반영했다.
- iCloud에 현재 확인 가능한 마지막 export는 `ShotGuideLogs-20260911-222252.jsonl`; 포함된 warm 재설정 증거는 90902/90903 과거 세션이고 마지막 앱 로그는 90907이다. 이번 첨부 촬영의 runtime fallback 이유를 확정하는 자료로 사용하지 않는다. 현재 소스에서도 같은 live preflight 경로를 확인했다.
- 최종 source model/processing `models-r1.xcresult`: **241 passed / 2 skipped / 0 failed**, exit 0. skip은 demo-host 전용 PHLUT 전환 및 실기기4K60 capability. 실제 iPhone/iPad unavailable. 촬영 원본 영상(화면녹화 제외)을 요청했고 색상/해상도 메타데이터 및 최신 기기 전환 확인은 대기.
- `ui-r1.xcresult`: **2 passed / 0 failed / 0 skipped**, exit 0. 통합 멀티 레이아웃/센서 메뉴 및 해상도 마지막 옵션 선택/유지 회귀. native-output 명시 추가 전 UI source 검증이며 UI source는 이후 변경하지 않았다.
- native-output까지 포함한 최종 source `models-r2.xcresult`: **241 passed / 2 skipped / 0 failed**, exit 0 / TEST SUCCEEDED. UI 포함 총 **243 passed / 2 skipped / 0 failed**(중복 color-r1 제외). `git diff --check` 통과. commit/push/TestFlight는 요청 범위에 없어 수행하지 않았다.

## 2026-09-13 BOTTOM913A — 멀티 모드 하단 메뉴 높이 통일

- 첨부 비교에서 MultiPhoto 하단 rail이 MultiCam보다 33pt 위에 있었다. MultiPhoto는 lensStrip(50pt)+spacing(16pt)을 숨기면서 218pt 컨테이너를 유지해, 152pt를 쓰는 MultiCam과 중앙 정렬 차이가 발생했다.
- CameraControlsView에서 MultiPhoto에도 compact 152pt 높이를 적용하고 ShotGuideCameraView의 하단 메뉴 경계 계산을 동일 조건으로 맞췄다. 촬영/색감/저장 로직은 변경하지 않았다.
- 기존 모드별 geometry 테스트의 simulatorDemoModeIDs가 MultiPhoto를 제외하던 누락을 보완했다. MultiPhoto reliability fixture를 추가하고 다른 모드와 recent/capture/flip의 midX/midY를 1pt 허용 오차로 비교한다. Luna xhigh 읽기 전용 리뷰도 coverage 누락을 확인했다.
- `build/validation/BOTTOM913A/ui-r1.xcresult`: 2 passed / 0 failed / 0 skipped, xcodebuild exit 0. 모드별 하단 좌표 비교 및 MultiPhoto 5개 레이아웃의 설정/센서 메뉴 회귀 통과. iPhone 17 Pro Simulator iOS 26.5.
- 실기기 iPhone/iPad unavailable로 첨부 기기의 재확인은 대기. 이번 요청은 로컬 수정이며 commit/push/TestFlight 배포는 수행하지 않았다.

## 2026-09-12 MCSAV91204 — Multi Camera 저장 지연 수정·리팩토링·리뷰

- 최신 iCloud 90907 로그의 동일 저장 흐름은 `multicam_recording_finished`(05:32:20, append drain 0.026 ms) 뒤 `clearscene_final_mix_rendered`(05:32:41, 664,051 frames)까지 약 21초, 6개 Photos 자산 저장 완료까지 추가 약 2초가 걸렸다. writer append 정리가 아니라 10 ms PCM block마다 파일을 쓰는 ClearScene 동반 오디오 생성과 자산별 PhotoKit 트랜잭션이 주 병목이었다.
- 일반 Multi Camera Equal Split/Custom의 Photos 저장은 원본 영상들을 먼저 저장하고 ClearScene·미사용 마이크 동반 MOV는 기존 durable journal을 통해 저장 완료 UI 뒤 백그라운드 처리한다. Creator/PiP·reliability soak·열/백그라운드 복구 계약은 기존 동기/보존 경로를 유지하며 `HW only` 기본값과 명시적 `SW + HW` 선택은 변경하지 않았다.
- ClearScene 출력은 480-frame 알고리즘 block을 유지하되 24,000-frame(0.5초) 단위로 파일 쓰기를 합쳤다. 위 664,051-frame 사례 기준 write 호출은 약 1,384회에서 28회로 줄며, 정확한 입력 배열의 불필요한 복사도 제거했다. 앞/뒤 독립 영상 finalize는 병렬화하고 단계별 elapsed 진단을 추가했다.
- PhotoKit은 권한 요청·기존 자산 조회를 작업당 한 번 수행하고 video/audio별 batch transaction으로 저장한다. batch 실패 시 자산별 fallback과 매 성공 후 journal 갱신을 유지해 부분 성공·앱 종료·foreground retry에서 원본 유실이나 중복 저장이 생기지 않도록 했다.
- `build/validation/MCSAV91204/focused-r2.xcresult`: Simulator **14 passed / 0 failed / 0 skipped**, xcodebuild exit `0`; 0.6초 ClearScene 입력으로 0.5초 batch 경계와 잔여 frame 보존까지 확인했다.
- `build/validation/MCSAV91204/regression-r1.xcresult`: 모델·미디어 처리 전체 **235 passed / 0 failed / 2 device-only skipped**, result `Passed`. `build-r1.xcresult` 앱 build exit `0`, `git diff --check` 통과. AVFoundation export의 기존 QoS runtime warning 5건은 남아 있다.
- iPhone 14 Pro가 현재 `unavailable`이므로 실제 Multi Camera 녹화 종료→원본 Photos 노출 시간, 백그라운드 동반 자산 완결·중복 없음 및 새 timing iCloud readback은 별도 실기기 게이트다. 이번 요청에는 commit/push와 TestFlight 업로드를 포함하지 않았다.

## 2026-09-12 FLWID91202 — 커스텀 레이아웃 플로팅 위젯

- 원인: 커스텀 레이아웃 변경 버튼이 `Spacer`와 하단 고정 padding으로만 배치돼 드래그 위치 상태가 없었고, 위치 저장·복원 경로도 없었다. 라벨은 명시적 전경색이 없어 영상 위에서 어두운 색으로 보일 수 있었다.
- 수정: 버튼을 전체 카메라 surface 위의 floating overlay로 전환하고, 드래그 좌표를 화면 경계·하단 촬영 컨트롤 위로 제한했다. `@AppStorage`에 normalized X/Y를 저장해 앱 재실행 후 복원하며, 라벨 전경색은 흰색으로 고정했다. 기존 popover 항목·녹화 중 disabled·다른 HUD 동작은 유지했다.
- `build/validation/FLWID91202/widget-tests-r3.xcresult`: Simulator **2 executed / 2 passed / 0 failed / 0 skipped**, xcodebuild exit `0`. 드래그 후 좌표 변경·앱 재실행 위치 복원과 Multi Camera `Reset/Edit/Done/Use Preset` 메뉴 터치를 확인했다.
- iPhone 14 Pro는 현재 `unavailable`이라 실기기 드래그·렌더링 및 TestFlight 설치/실행은 별도 게이트다.

## 2026-09-12 MCT9120102 — MultiCam/Creator preview 색상 추가 튜닝

- 원인: MultiCam/Creator custom LUT preview가 저장 SDR 비디오의 Rec.709/video-range가 아닌 Display-P3/full-range로 출력되고, Metal surface 색공간이 HDR 상태 변경 때만 갱신돼 preview와 저장 결과의 range/gamma 계약이 달랐다. MultiPhoto는 사진 저장 계약인 Display-P3/full-range가 정상 기준이다.
- 수정: MultiCam/Creator의 LUT working/output을 Rec.709/video-range로 맞추고, 렌더 시점의 현재 output `CGColorSpace`를 `CAMetalLayer`와 `CIContext`에 함께 적용했다. HDR 입력 tone-map, MultiPhoto P3/full-range, `HW only` 기본값 및 명시적 `SW + HW` 계약은 유지했다. 임의 밝기·채도 보정은 추가하지 않았다.
- `build/validation/MCT9120102/color-r1.xcresult`: **1 executed / 1 passed / 0 failed / 0 skipped**, xcodebuild exit `0`.
- `build/validation/MCT9120102/color-r2.xcresult`: **4 executed / 4 passed / 0 failed / 0 skipped**, xcodebuild exit `0`. 대상은 LUT Metal 기본 색공간, 실제 LUT 프레임 색상, 저장 derivative 픽셀, 충돌 색공간 태그 우선순위다.
- `build/validation/MCT9120102/color-r3.xcresult`: **1 executed / 1 passed / 0 failed / 0 skipped**, xcodebuild exit `0`; SDR/HDR composite contract 회귀를 재확인했다.
- iPhone 14 Pro는 현재 `unavailable`이다. 실기기 동일 장면 preview·저장 파일·Photos/iCloud 색상 readback, TestFlight 설치·실행·터치·렌더링은 별도 미완료 게이트다. 이번 요청에서 commit/push와 TestFlight 업로드는 하지 않았다.

## 2026-09-12 CRF9120101 — 다방면 코드리뷰·수정

- 리뷰 범위: 색공간/HDR/LUT 입력·출력 계약, preview 렌더 수명주기, 복합 모드 메뉴 hit-test·disabled 상태, HUD 드래그 상태 노출·레이아웃 경계, 패키지 경계와 회귀 테스트를 확인했다.
- 수정: MultiCam/MultiPhoto/Creator custom preview의 Display-P3 SDR 작업·출력 계약과 공통 픽셀 버퍼 색공간 import를 적용했다. 명시된 video profile 태그를 충돌하는 `CGColorSpace` attachment보다 우선하며 HDR tone-map은 유지한다. 복합 메뉴는 bounded popover의 명시적 Button으로 통일하고 녹화 중에만 비활성화했다. HUD 지도 폭·위치 계산과 편집 중 접근성 상태 readback을 보강했다.
- `build/validation/CRF9120101/color-test-r2.xcresult`: **3 executed / 3 passed / 0 failed / 0 skipped**, xcodebuild exit `0`.
- `build/validation/CRF9120101/core-tests-r3.xcresult`: **239 total / 237 passed / 0 failed / 2 skipped**, result `Passed`.
- `build/validation/CRF9120101/ui-focus-r2.xcresult`: **3 executed / 3 passed / 0 failed / 0 skipped**, xcodebuild exit `0`.
- `zsh Scripts/audit_camera_package_boundaries.sh`: **8 manifests resolved / dependency cycles 0 / prohibited ownership-import violations 0**. 모든 독립 Camera 패키지 XCTest도 통과했다.
- TestFlight 제출을 위해 프로젝트 빌드 번호를 `90908`로 올렸다. `90907`은 App Store Connect가 이미 사용된 번호로 거부해 재사용하지 않았다. 실기기 TestFlight 클라이언트 설치·실행·터치·색상/저장 비교 및 현재 iCloud readback은 배포 후 별도 게이트다.
- Source `main@e912cd8125548066c0c7225b234d66b2c6beee22`는 archive 전에 `origin/main`과 일치했고 clean이었다. Release archive `/Users/u_mo_c/Library/Developer/Xcode/Archives/2026-09-12/ShotGuide-build90908-CRF9120101.xcarchive`는 `1.0.0 (90908)`이며 archive 및 `codesign --verify --deep --strict`가 통과했다. 근거: `build/validation/CRF9120101/archive-90908-r2.log`.
- `build/validation/CRF9120101/export-upload-90908.log`: Export/upload exit `0`, `Upload succeeded`. ASC build `e0c5ca52-94b0-40b1-96ca-39ce750ba623`는 `VALID`; `buildBetaDetail.internalBuildState`는 `IN_BETA_TESTING`이다.
- `ShotGuide Internal` association HTTP `204`. `asc-group-builds-90908.json` readback은 **81 builds** 중 90908을 포함하고, `asc-testers-90908.json`은 **1 internal tester / INSTALLED**를 반환했다. 테스터 current-build endpoint는 0건이므로 90908 TestFlight-client 설치를 주장하지 않는다.
- Chrome ASC 탭은 Apple 로그인 페이지에서 패스키 승인 대기 중이고 iPhone 14 Pro는 `unavailable`이다. 따라서 브라우저의 그룹/테스터 화면 readback, 90908 클라이언트 설치·실행·터치·렌더링·실기기 색상/저장 비교 및 현재 iCloud readback은 별도 open gate다.

## 2026-09-12 MNTCH91201 — 복합 모드 레이아웃 메뉴 터치 수정

- 원인: 라이브 카메라 `ZStack` 위에 시스템 `Menu` 팝업을 사용해 복합 모드의 preview/전역 터치 레이어와 팝업 항목 hit-test가 분리되지 않았고, `camera.isBusy`가 올라가는 순간 메뉴 액션까지 disabled 상태를 상속했다.
- 수정: 기존 `CameraBoundedPopoverButton` 경로로 메뉴를 통일해 각 항목에 명시적 SwiftUI `Button`과 44pt hit 영역을 적용하고, 미리보기 커스터마이즈 메뉴는 녹화 중에만 disabled 처리했다. 메뉴 항목 선택 시 즉시 popover도 닫힌다.
- `build/validation/MNTCH91201/ui-after.xcresult`: Simulator `1 executed / 1 passed / 0 failed / 0 skipped`. MultiPhoto 메뉴의 `Reset Layout`, `Edit Layout`, `Done`, `Custom`, `Use Preset` 선택과 편집 상태 복원을 확인했다.
- `build/validation/MNTCH91201/ui-multicam.xcresult`: Simulator `1 executed / 1 passed / 0 failed / 0 skipped`. Multi Camera graph에서 동일 메뉴 항목의 실제 tappable 상태와 동작을 확인했다.
- 실기기에서 복합 모드 메뉴 터치·레이아웃 적용 및 TestFlight 설치/실행은 별도 게이트다.

## 2026-09-12 MCHDR91201 — 복합 모드 미리보기 색상 근본 원인 수정

- 원인: MultiCam/Creator는 저장용 Rec.709/video-range를 LUT 작업공간으로 사용했고, MultiPhoto와 공통 픽셀 버퍼 import가 아니었다. 또한 픽셀 버퍼의 `CGColorSpace` attachment가 비디오 프로파일 태그와 충돌할 때 attachment를 우선해 색공간·감마가 달라졌다.
- 수정: MultiCam/MultiPhoto/Creator의 custom preview를 Display-P3 SDR 작업·출력 계약으로 통일하고, 명시된 primaries/transfer/matrix 프로파일을 픽셀 버퍼 색공간보다 우선하는 공통 import 경로로 변경했다. HDR tone-map, LUT 선택, `HW only` 기본값과 명시적 `SW + HW` 선택은 유지했다.
- `build/validation/MCHDR91201/unit-r1.xcresult`: Simulator `74 executed / 74 passed / 0 failed / 0 skipped`, xcodebuild exit `0`. 복합 모드 공통 계약, 충돌 태그 우선순위, 기존 HDR/색상/LUT 회귀를 확인했다.
- `build/validation/MCHDR91201/release-build.log`: generic iOS Release app build succeeded; xcodebuild build completed with `** BUILD SUCCEEDED **`.
- 실기기에서 동일 장면의 Photo/Video 대 복합 모드 preview·저장 결과 비교와 수정 후 iCloud 색상 readback은 별도 게이트다. 이번 요청에는 TestFlight 업로드를 포함하지 않았다.

## 2026-09-12 HUD9120001 — HUD 위젯 위치 조절 수정

- 원인: 대시보드 지도 HUD 기본 폭이 화면 폭으로 계산돼 좌우 위치가 화면 중앙으로 clamp됐고, 가로 드래그가 실제 위치 변화로 이어지지 않았다.
- 수정: 기본 지도 폭에 18pt 좌우 여백을 보장해 위치 계산 범위를 만들고, 편집 중 위치 상태를 접근성 값으로 노출해 실제 상태 변화를 회귀 검증하도록 했다. 기존 기본 위치·크기·메뉴 경로는 유지했다.
- `build/validation/HUD9120001/ui-r3.xcresult`: Simulator `1 executed / 1 passed / 0 failed / 0 skipped`, xcodebuild exit `0`. `Edit HUD` 진입, 지도 드래그 위치값 변경, 내부 탭 유지, 바깥 탭 종료를 확인했다.
- Simulator 진단 `camera-latest.jsonl`: `hud_layout_changed`, `normalized_x=0.579`, `normalized_y=0.702` 기록.
- 실기기 터치·렌더링 및 TestFlight 설치·실행은 별도 게이트다.

## 2026-09-11 LUTFIX0911 — Apple LUT 복합 모드 미리보기 색상 계약

- 원인: MultiCam/Creator LUT 경로가 `bgra8Unorm_srgb` drawable에 Rec.709를 출력했고, MultiPhoto/복합 LUT 경로는 픽셀버퍼의 실제 `CGColorSpace`를 CI 입력에 명시하지 않아 LUT 입력과 화면 출력 계약이 분리됐다. iCloud의 이전 복합 preview 기록에서도 `source_color_space`와 추론된 `input_gamut` 불일치가 확인됐다.
- 수정: 복합 화면 drawable/output을 SDR Display-P3로 통일하고, HDR 입력은 프로파일의 HDR 색공간으로 tone-map하며, SDR 입력은 픽셀버퍼 색공간을 CI 입력에 명시했다. `HW only` 기본값과 명시적 `SW + HW` 경로는 유지했다.
- `build/validation/LUTFIX0911/fixed.xcresult`: Simulator focused XCTest **5 executed / 5 passed / 0 failed / 0 skipped**, xcodebuild exit **0**. 대상은 MultiCam working/output contract, LUT drawable Display-P3, 픽셀버퍼 color-space import, 기존 tagged preview/LUT 회귀다.
- 실기기에서 동일 장면 preview·저장 결과, TestFlight client 설치/실행/터치와 새 iCloud readback은 별도 게이트로 남아 있다.

## 2026-09-08 ALLRUN0908 — integrated execution

- Development target: 1.0.0 (90801); main integration and direct iPhone install only, no TestFlight upload.
- `build/validation/ALLRUN0908/models-r1.xcresult`: compile failed (exit 65), shared-format candidate type-check complexity; rewritten as typed loops. No executed-test PASS claimed.
- `models-r2.xcresult`: total 213 / passed 210 / failed 1 / skipped 2, exit 65. New asymmetric MOV timeline export and EDGE viewport tests passed. The sole failing test had two reversed letterbox geometry expectations; corrected to width 1080, height 607.5 in the fixed 1080x1920 canvas. Retest pending.
- `models-r3.xcresult`: total 213 / passed 211 / failed 0 / skipped 2, exit 0; corrected geometry and synthetic export regressions pass.
- `device-r1`: UI-test helper compile error (exit 65), no tests executed; corrected optional-coalescing precedence.
- `device-r2.xcresult`: iPhone 14 Pro, total 7 / passed 4 / failed 3 / skipped 0, exit 65. Photo maximum, five LUT selection, aspect LUT selection and surface/sensor menu passed. Normal automatic-device 4K60 menu, five-run recording readback and shared-source settings entry failed. Failure diagnostics and attachments retained; no recording/performance PASS claimed.
- `device-r3` cancelled before tests (exit 75) after identifying a test setup error; `device-r4` reruns the three failures. The re-entry test had toggled already-expanded settings closed; its final mode-rail expectation also used the internal engine name instead of the unified visible mode alias. Corrections retain checks for actual dualAspect capture metadata and both pane menus.
- Automatic Video diagnosis: Triple 4K60 fell back to 30 while physical Wide supported 60. Menu now exposes same-position exact format ranges for automatic Video and the service selects an exact-capability device. MultiCam limits remain independent.
- MultiCam start diagnosis: concurrent video append accepted frames preceding the writer-ready epoch while audio rejected them, producing negative video PTS. Added the same per-segment start cutoff to that video path; audio tolerances and synthesis remain unchanged.
- `device-r4.xcresult`: total 3 / passed 2 / failed 1 / skipped 0, exit 65. Automatic Video 4K60 passed with actual 3840x2160, nominal/measured 60.000 FPS, 317 frames/5.283333s, decoded video and zero AV start skew. Five-run capture passed after epoch cutoff: start median 1.543s / worst 1.715s, stop median 1.555s / worst 1.834s; all five thermal states serious. This is a comparable limited-temperature set, not nominal-temperature performance or a before/after improvement claim. Shared-source save reported true but actual output count metadata was missing; two-output completion remains under investigation.
- `soak-r1.xcresult`: total 1 / passed 0 / failed 1 / skipped 0, exit 65. At 54.2 seconds of recording the app became inactive/background; final XCTest screenshot shows another foreground app. Requested 600 seconds was not completed. Both retained MOVs decoded at 1920x1080, about 29.997 FPS, 54.258s, AV start skew 17.042ms; this does not pass the 600-second duration gate. The failure now preserves staging and diagnostics (`staging_preserved=true`). Device availability clarification is pending; simulator checks continue.
- `models-r4.xcresult` on final integrated model/processing source: total 213 / passed 211 / failed 0 / skipped 2, exit 0. Includes new orientation-timeline export, viewport clipping, denoise pool path, and English waveform assertions.
- `ui-r1.xcresult`: total 10 / passed 9 / failed 1 / skipped 0, exit 65. Layouts, sensor swap/menus, photo FPS hiding, low-resolution disclosure, Creator, overlay editing/save, mode drag and waveform labels passed. HUD failed because its visibility condition excluded the restored dualAspect engine although the unified menu reported it enabled. Expanded HUD visibility and dashboard waveform suppression to both unified engines; the HUD fixture now explicitly restores Portrait on Top. Focused retest pending.
- `ui-r2.xcresult`: total 3 / passed 3 / failed 0 / skipped 0, exit 0. HUD visibility/editing/outside-tap, unified layouts and sensor panel retest pass; all ten targeted UI cases now have a passing latest result. Simulator fixtures are not physical camera/render proof.
- Remaining physical gates: rerun shared-source two-output Photos/re-entry after thermal-path fix, uninterrupted 600s audio/Photos, physical rotations and saved Full/Crop framing/color, nominal-temperature performance, maximum photo/ProRAW files, GPS transition and iPad checks. The device availability question remains unanswered.
- Delivery: source commit `b7d88eadbd4ac37b61edb251145f28a74d0d8f6f` pushed to origin/main. Signed Debug build and strict/deep codesign verification exited 0. `final-build-provenance.json` preserves executable SHA-256 and source SHA. Development install exited 0; device app inventory reads com.taption.shotguide 1.0.0 (90801); normal launch exited 0. Fresh session E3B9EBDC-FCDD-4E90-B87E-0856D06279EC reports MultiPhoto graph ready at 03:05:36 KST, camera/microphone authorized, recovery none, busy false. It later entered background at 03:05:39; no sustained foreground/touch or remaining camera-gate PASS is implied. No TestFlight upload.
- Installation/launch evidence: `final-install.json`, `final-app-readback.json`, `final-launch.json`, `final-launch-device.jsonl` under build/validation/ALLRUN0908. All failed captures, logs and xcresults retained; no additional worktree or unmerged local branch exists. Delivery record is a documentation-only follow-up to the built source commit.
- Re-entry restores the saved unified layout engine; shared format fallback keeps resource limits. Recording orientation uses driver PTS samples and fixed output rasters. Dynamic export fixture includes nonidentity source transform and real decode/readback.
- 600-second soak now requests actual Photos save; new shared-sensor re-entry and five-run timings use explicit physical test gates. MultiCam reliability metadata is populated from track readback and actual image decode, not presumed values.

## 2026-09-08 MCRET0908A — iCloud re-entry failure evidence

- Read latest iCloud `ShotGuideLogs-20260908-013844.jsonl` (last event 16:38:44Z) and copied current device diagnostics to `build/validation/MCRET0908A-before.jsonl` (last 16:40:54Z).
- iCloud contains eight `multicam_configuration_failed` events with shared-sensor MultiCam cost-limit error. At 16:38:11Z dualAspect single graph transitions to dualCapture MultiCam; at 16:38:12Z configuration fails and Photo fallback succeeds. Subsequent retries repeat the failure. dualAspect lifecycle starts at 16:37:24Z and 16:38:07Z were ready; recording track readbacks at 16:36:23/25Z exist. These establish a graph/configuration re-entry failure, not a recording-save failure.
- ALLRUN0908 implements saved layout/engine restoration and FPS-first shared format negotiation with rollback; hardwareCost/systemPressureCost limits remain unchanged. Physical post-recording re-entry validation remains open until the focused retest completes.

## 2026-09-08 MCHDR0908A — Multi Camera washed-out Apple preview investigation

- Fresh device log retained at `build/validation/MCHDR0908A-before.jsonl` (latest 2026-09-07T16:36:34Z). Current session reports `hdr_requested=true`, `hdr_applied=false`, reason `hdr_fallback_unavailable`; recent LUT preview frames report Rec.709 primaries/transfer. Apple identity selected in dualAspect at 16:32:38Z. This does not establish HDR-to-SDR mismatch as the cause of the reported appearance.
- Extended existing dual-aspect 5-second render metrics with actual source primaries/transfer/matrix, output dynamic range and LUT so Apple/no-LUT frames can be correlated per pane. No speculative contrast or tone-map adjustment. Swift parser and diff checks pass; runtime readback of these new fields remains pending installation.

## 2026-09-08 PROUI0908A / CAPMAX0908 — Camera surface and maximum formats

- Simulator UI `PROUI0908A-sim-ui-r1.xcresult`: executed 3 / passed 3 / failed 0 / skipped 0, exit 0. Covers five layouts/shared sensor, current-value sensor menus and resolution maximum FPS selection with Simulator fixtures; not physical capability proof.
- Model layout XCTest `PROUI0908A-models-r1.xcresult`: executed 2 / passed 2 / failed 0 / skipped 0, exit 0.
- Device build signed successfully (codesign verify exit 0, build 90705). UI test launch blocked by locked iPhone (`Unlock iPhone to Continue`). Own waiting xcodebuild was cancelled to free the shared lock; final process exit 143, incomplete xcresult without Info.plist, reader exit 64. No device test PASS or current installation/launch is claimed. Normal-device 4K60 MOV and photo maximum tests remain pending unlock.

- Preserve selected capture ratio and saved framing as the default, consistent with earlier decisions. Asked whether to crop only the preview; no answer yet, so implemented the recommended frame-preserving layout.
- Independent Portrait/Landscape-on-Top panes allocate only the needed 16:9 height to the landscape image; the portrait pane uses the recovered height. Reversed ordering keeps each pane's own dimensions. Shared-sensor crop guides are unchanged.
- Compact layout controls below the top toolbar; hide PiP-only shape control outside PiP; 44pt toolbar buttons. Sensor menus show current values on their root page, 48pt rows, selected accessibility traits, explicit Back navigation. Video resolution choices show each resolution's maximum FPS.
- Fresh device diagnostics `build/validation/CAPMAX0908-before.jsonl`, manual session `C29462E8-C51D-4E52-98FF-4FDDEF9E6857`: ordinary Video uses requested/applied 4032x3024 @ 30 at 16:13:17Z and 16:16:34Z, with no fallback. This larger 4:3 raster differs from UHD 3840x2160 @ 60. Hardware/normal settings audit and verification pending.

## 2026-09-08 MCLUT0908A / MCMAX0908A — Portrait on Top investigation

- Pulled current device diagnostics to `build/validation/MCLUT0908A-before.jsonl`. Session `050BF35D-E006-4507-849A-34320A45E2FB` records 16:00:07Z selection `identity -> identity` in dualAspect; thermal `serious`, not critical. No creative LUT selection in that layout appears in the captured interval. This does not disprove an intermittent user issue.
- Reproduction `build/validation/MCLUT0908A-device-r1.xcresult`: actual iPhone 14 Pro, executed/pass 1, fail/skip 0, exit 0. Selected Golden Years, Night Glow and Apple Default in dualAspect / Portrait on Top. Exported screenshots `EEEC3D2C-21FE-45CB-8161-15B6BD69236C.png` and `438EC230-77D5-439D-B766-1BC71E0D4D57.png` show warm vs cool color changes in both panes. LUT non-update not reproduced; no speculative renderer change.
- Corrected initial resolution diagnosis: original log has both active formats 3840x2160 and horizontal output 2160x1216. This is the real upright crop limit, not a missing sensor format. Native 3840x2160 buffers receive a 90-degree writer transform, creating an upright 2160x3840 display area; a horizontal 16:9 crop then yields 2160x1216 (even encoder dimensions). `DualAspectVideoProcessor.outputSize` clamps against the source crop. The proposed pane-only dimension change was rejected and fully removed because it would overstate available pixels. Landscape physical orientation makes native horizontal 3840x2160 available; simultaneous vertical crop is then smaller.
- Device after-log `build/validation/MCLUT0908A-after.jsonl` confirms both pane configurations received Golden Years and Night Glow at intensity 1.000, then LUT none on identity. No LUT render fix was justified by this reproduction.
- Added 4K cases to existing physical-orientation crop test. `build/validation/MCMAX0908A-models-r1.xcresult`: executed/pass 1, fail/skip 0, exit 0. Normal device launch confirmed by `MCLUT0908A-launch.json`; no production code changes were needed for these checks. Actual landscape MOV readback remains covered by the existing physical recording gate.

## 2026-09-08 LUTSET0908 — Curated five-look library

- Replaced the old Warm/Cool/Contrast channel math with five unmodified 33³ Rec.709 LUTs: Teal Punch, Golden Years, Faded Memories, Night Glow, Emerald Film. Apple Default remains first; user imports and intensity behavior are retained. Removed preset IDs follow the existing identity fallback.
- Source: OpenShot/FreshLUTs, pinned revision `e8ba8ee612de185e744855869a4e4355a728e7a7`. CC0 declaration, individual attribution, original paths and SHA-256 hashes are bundled in `ShotGuide/LUTs/ATTRIBUTION.md` and noted in `OpenSourceNotices.txt`.
- Implementation reuses `CubeLUTParser`, the cached library, thumbnails and shared live/save renderer. No orientation or layout change in this request.
- Simulator: `build/validation/LUTSET0908-models-r1.xcresult`, executed 2 / passed 2 / failed 0 / skipped 0, xcodebuild exit 0. Checks bundled resources and names, distinct rendered swatches, intensity zero, and asymmetric corners across all five LUTs, four target and applied rotations, both mirror states, identity and imported identity.
- Physical UI: `build/validation/LUTSET0908-device-r1.xcresult`, iPhone 14 Pro / iOS 26.6.1, executed 1 / passed 1 / failed 0 / skipped 0, exit 0. Test selects all five looks, checks selection and capture availability, returns to Apple Default. Exported picker/live screenshots show each effect with upright portrait PiP; the phone moved during the sequence, so this is not a controlled saved-color comparison.
- Installed development build 1.0.0 (90705) through XCTest; all five bundled files match source SHA-256. Normal launch after tests succeeded: `build/validation/LUTSET0908-launch.json`. This is not a TestFlight upload/client install.
- Diagnostic attachment `8991D133-D530-40B3-8798-79F320504738.ips` is a CPU-usage microstackshot (bug_type 202), not an app termination: 144s CPU / 157s elapsed, 91% average, `Action taken: none`. Retained as a performance follow-up; no thermal/performance PASS claimed. Saved-media color and sustained multi-camera performance remain physical gates.

# ShotGuide physical-device validation ledger

## 2026-09-08 MCLROT0908 / HUDSHA0908

- Multi Camera now supplies the capture-space target angle to each preview driver. The driver subtracts rotation/mirroring already applied to the delivered buffer; teardown clears the target. LUT Core Image rotation now converts clockwise AVCapture angles to the Y-up coordinate system. The first device screenshot comparison exposed a remaining 180-degree mismatch despite UI test success; that intermediate result is not visual acceptance.
- Final iPhone 14 Pro (iOS 26.6.1) `build/validation/MCLROT0908-device-r2.xcresult`: 1 executed / 1 passed / 0 failed / 0 skipped, exit 0. Apple-before and LUT-on screenshots in `MCLROT0908-device-r2-export` were visually compared: front ceiling lights/vent and rear desk objects retain direction and framing; the former landscape strip/black gaps are absent. Apple-after is retained too. This proves the observed portrait PiP case, not every layout or physical landscape orientation.
- Simulator `MCLROT0908-models-r1.xcresult` and `MCLROT0908-corners-r1.xcresult` each execute/pass 1, fail/skip 0, exit 0. The latter compares asymmetric corners against independent EXIF orientations for four rotations, mirroring, no LUT, built-in LUT and an imported identity cube.
- HUDSHA0908 omits the vector/radar surface while GPS is unavailable, removing its large opaque background; the waiting label and valid-location map are retained. App compilation passes; GPS unavailable-to-available visual transition remains to be checked.
- The final device test installed development build 90705; normal launch afterwards succeeded (`build/validation/MCLROT0908-launch.json`). No new TestFlight upload is included.

## 2026-09-08 IPHXCT907A / PHOTOS907A / VID4K60A01 / HOMEPILL91

- Connected iPhone 14 Pro (iOS 26.6.1) focused UI plan: `build/validation/IPHXCT907A/iphone-ui-focused-r1.xcresult`, **15 executed / 15 passed / 0 failed / 0 skipped**, xcodebuild exit **0**. It covers physical capability, sensor-menu touch, LUT orientation, Photo LUT background/resume followed by mode and zoom touch, fast mode dragging, single/Dual/Dual Aspect recording finalization and audio waveform continuity, denied Photos recovery UI, and Cinematic zoom/recording.
- Actual single-camera `1x Wide` recording readback: **3840×2160**, nominal **60.0 FPS**, measured **60.019 FPS**, duration **5.331667 s**, video samples **320**, one audio track, audio/video start skew **0 ms**, decode valid, error count **0**. Evidence: `build/validation/IPHXCT907A/iphone-ui-focused-r1-export2/AD8ED5EA-806F-4A5E-B75E-9E14A8927003.txt`. Device inventory confirms single rear and front 4K60 support; the active MultiCam-compatible rear inventory exposes 4K30 as its maximum, so Multi Camera must not advertise 4K60 for that graph.
- Physical model verification: `build/validation/IPHXCT907A/iphone-models-r2.xcresult`, **3 / 3 passed**, no failures/skips, exit **0**. It covers Photos pending-journal round trip, maximum FPS selection for a newly selected resolution, and rear-camera 4K60 capability discovery.
- Photos denied-path UI: `build/validation/IPHXCT907A/iphone-photos-r1.xcresult`, **1 / 1 passed**, exit **0**. Device-container readback at `build/validation/IPHXCT907A/iphone-pending-readback-r1` preserves `pending.json` plus a 1,029,753-byte HEIC under `Library/Application Support/ShotGuide/Photos/Pending`; the item is removed only after verified Photos save.
- Simulator focused UI initially passed **3 / 4** and failed one photo-rotation aspect assertion because XCTest read the GeometryReader accessibility container instead of the rendered preview child. The corrected rendered-surface assertion passed **1 / 1** in `build/validation/IPHXCT907A/simulator-ui-photo-r2.xcresult`, exit **0**; the other three passing cases in `simulator-ui-focused-r1.xcresult` cover Photo LUT resume/touch, video FPS/More…, and new-resolution maximum FPS.
- HOMEPILL91 replaces the bottom background's full Capsule with a 42 pt continuous rounded rectangle while preserving the existing 112 pt height, margins and control geometry. `build/validation/HOMEPILL91-ui-r1.xcresult` passed **1 / 1**, and CameraUI contract tests passed **7 / 7**, with no failures. The final signed Debug app built with exit **0**, passed strict codesign verification, installed on the iPhone, read back as **ShotGuide 1.0.0 (90705)**, and launched as PID **8404**; evidence is under `build/validation/IPHXCT907A/device-latest-{install,apps,launch}.json`.
- XCTest does not prove visual preview-versus-saved color identity, every physical sensor orientation/crop, ProRAW DNG output, sustained thermal performance, or the required 600-second recording/Photos-save result. Those physical/manual gates and iPad `DUSET90501` / `XCURE90501` remain open.

## 2026-09-07 REL907TF02 main integration and TestFlight 90702

- Release source `main@5f79a4b6d234e2a09d0619b7c0719f8d2b53aa47` was pushed before archiving. Fresh iPhone 17 Pro Simulator model regressions passed **8 / 8** and UI regressions passed **12 / 12**, each with **0 failed / 0 skipped** and xcodebuild exit **0**; retained results are `build/validation/REL907TF02/models-r1.xcresult` and `ui-r1.xcresult`.
- Release archive `/Users/u_mo_c/Library/Developer/Xcode/Archives/2026-09-07/ShotGuide-build90702-REL907TF02.xcarchive` reads back `ShotGuide 1.0.0 (90702)` and passed deep strict code-sign verification. Export and TestFlight upload succeeded; MapLibre/OpenCV dSYM warnings did not block processing.
- ASC build `c1260dbf-54fc-4f37-b5ad-21813b6f23d9` reached `VALID`. `ShotGuide Internal` association returned HTTP **204**; API readback shows **72** group builds and **1** tester.
- ASC browser readback shows build 90702 as `제출 준비 완료` in the iOS build list and `1.0.0 (90702)` as `테스트 중` in the Internal group build tab. The tester screen exposes the group and one tester, whose installed TestFlight client remains build 90701 on iPhone 14 Pro. Therefore build 90702 client installation/launch and physical sensor, focus, color and saved-output checks remain separate gates.

## 2026-09-07 MPLUT9071B Multi Photo LUT and HDR color parity

- Root cause: Multi Photo read every Metal texture through a fixed Display P3 interpretation, while the single-camera and Dual Aspect paths preserve each frame's primaries, transfer function and HDR range. The LUT was invoked, but HLG/PQ frames could therefore look washed out or weakly graded.
- Multi Photo now reads the pixel-buffer color profile and source color space, explicitly tone-maps HDR input, and renders LUT output through the same Display P3 SDR contract used by saved Multi Photo derivatives. A profile-change diagnostic records the sensor role, input tags, tone-map decision, output contract, LUT and intensity.
- Multi Photo compositions now consume the LUT derivatives under the original asset IDs. If any required rear derivative is missing, composition is skipped with a manifest error instead of mixing LUT and untreated inputs.
- Final focused simulator model/color run passed **7 / 7** with **0 failed / 0 skipped**, xcodebuild exit 0: `build/validation/MPLUT9071B/unit-final-4.xcresult`. It covers SDR/HLG/PQ contracts, preview-versus-saved LUT pixels at 0/50/100% intensity, complete/partial composition inputs and existing LUT color declarations.
- Final simulator UI run passed **3 / 3** with **0 failed / 0 skipped**, xcodebuild exit 0: `build/validation/MPLUT9071B/ui-final-2.xcresult`. LUT selection and Multi Photo sensor menu selection/position persistence passed. Simulator has no physical MultiCam HDR frames, so the iPhone 14 Pro still needs LUT Off/built-in/imported comparison across all rear tiles, saved derivatives and composition, plus `multi_photo_preview_color_contract_changed` readback.

## 2026-09-07 MENUFX9071 selectable preview sensor menu

- Replaced the nested SwiftUI `Menu` with a bounded direct-button popover for Sensor, Resolution, FPS and Rotation; Photo continues to hide FPS and low resolutions remain under `More…`.
- The first combined run reproduced a second failure mode: camera initialization rebuilt the preview after the popover opened and dismissed it before selection. Presentation and page state now live in the stable camera screen, so preview frame updates no longer close the menu.
- Swift parsing and `git diff --check` passed. The final iPhone 17 Pro simulator UI run passed **9 / 9** with **0 failed / 0 skipped**, xcodebuild exit 0: `build/validation/MENUFX9071/ui-final.xcresult`. It directly selects sensor, resolution, FPS and rotation across Video, Photo, Dual, Dual Aspect and Multi Photo.
- The attached iPhone screen is an older installed build because its menu has no Sensor row. The iPhone 14 Pro is currently unavailable, so latest-build installation and physical touch readback remain open.

## 2026-09-07 SENSEL9071 per-preview sensor selection

- Added an English `Sensor` submenu to the lower-right menu of every preview. Single-camera modes switch the active lens, Dual/Creator switch the rear lens while showing the current front sensor, Dual Aspect switches each pane with supported-format filtering, and Multi Photo swaps the selected sensor into the chosen preview position.
- Removed the duplicate Dual/Creator rear-lens strip and the duplicate Dual Aspect lens rows from global settings; Dual Aspect source policy and per-pane mirror controls remain available.
- Swift parsing and `git diff --check` passed. The final iPhone 17 Pro simulator UI run passed **9 / 9** with **0 failed / 0 skipped**, xcodebuild exit 0: `build/validation/SENSEL9071/ui-final.xcresult`. It covers all four sensor-selection paths plus existing resolution disclosure, FPS, independent rotation, Dual Aspect menu, and Multi Photo position-swap regressions.
- Physical-device sensor switching, focus continuity, and saved photo/video sensor metadata remain a separate gate; this request did not include an iPhone installation.

## 2026-09-06 IPHINS9062 developer installation

- Source `main@c1a913a` (SLOORI9061 included), signed Debug build `1.0.0 (90612)`: xcodebuild exit 0 and strict deep codesign verification passed.
- iPhone 14 Pro installation succeeded: `build/validation/IPHINS9062-install.json`. The subsequent installed-app readback disconnected with CoreDevice error 4000; retry and launch both failed with transport timeout (NWError 60).
- Installation is confirmed, but installed-version readback, launch and physical Slow Motion preview verification remain unconfirmed. This is a developer install, not TestFlight.

## 2026-09-06 SLOORI9061 Slow Motion portrait preview

- iCloud export `ShotGuideLogs-20260906-191533.jsonl`, build `90610`, session `E7A43D21-4873-4CCD-BB2F-F56A500AF356`: Slow Motion reconfiguration at `07:41:59Z` and `07:42:02Z` registers `preview_angle=0.0`, `capture_angle=90.0` (sequences 1140 and 1187). This supports the reported portrait/landscape mismatch; the export does not directly record Slow Motion on build `90611`.
- The shared orientation policy previously excluded only Video and Cinematic from horizon-level preview rotation. Slow Motion now also uses the controller's interface-derived rotation for both native and LUT previews. Recording rotation and other modes are unchanged.
- Focused Simulator orientation-policy and interface-angle regressions passed: **2 passed / 0 failed / 0 skipped**, xcodebuild exit 0, `build/validation/SLOORI9061.xcresult`. App compilation and `git diff --check` passed.
- Physical iPhone portrait/landscape preview and recorded-output verification remain open. Developer build `90612` was installed under IPHINS9062, but readback/launch were blocked by transport loss. TestFlight build `90611` does not include this fix.

## 2026-09-06 PRORAW9062 Apple ProRAW capture

- Photo RAW now uses `isAppleProRAWSupported`, enables the ProRAW render pipeline before session start, and selects only an `isAppleProRAWPixelFormat` format. Bayer-only physical-lens and 1× zoom forcing were removed.
- The original DNG save and full-screen review path are reused with Core Image's native ProRAW rendering defaults. Capture readback now requires `appleProRAW=true`, `bayerRAW=false` and nonzero resolved RAW dimensions; the existing 48MP setting is requested only when the active format exposes it through `supportedMaxPhotoDimensions`.
- Swift parse, `git diff --check`, app compilation, focused model regression and LUT-panel UI regression passed: **2 passed / 0 failed / 0 skipped**, xcodebuild exit 0, `Test-ShotGuide-2026.09.06_19-00-16-+0900.xcresult` and `build/validation/PRORAW9062-r1/ui.xcresult`.
- iPhone 14 Pro selection, DNG save, resolved 48MP/12MP dimensions and review UI remain a separate physical-device gate.

## 2026-09-06 RAWREV9062 Bayer DNG linear review — superseded by PRORAW9062

- Sensor RAW capture now keeps the original Bayer DNG unchanged and asynchronously renders a full-screen review with `CIRAWFilter`; baseline exposure, shadow bias, boost, local tone mapping, noise reduction, sharpness, detail, moire reduction and lens correction are disabled, with the display render bounded to 2048 px.
- The review is gated by the delivered result metadata `codec=raw` and `bayerRAW=true`, so Apple ProRAW and processed HEIF/JPEG cannot be mislabeled as the minimally processed Bayer review.
- Swift parse, `git diff --check`, app compilation and the focused Simulator predicate regression passed: **1 passed / 0 failed / 0 skipped**, xcodebuild exit 0, `Test-ShotGuide-2026.09.06_18-27-42-+0900.xcresult`.
- The iPhone 14 Pro runner installed, but CoreDevice never launched it (`PID: 0`); after 567 seconds the run was cancelled and recorded as **0 passed / 1 cancelled** in `build/validation/RAWREV9062-r1/results.xcresult`. This is an XCTest infrastructure block, not a Bayer capture/review PASS. Physical DNG save, automatic review display and close/re-capture remain open gates.

## 2026-09-06 SETUI90611 settings menu visual consistency

- The inline settings panel now shares one style contract: 10pt section spacing, 6pt internal spacing, 12pt horizontal padding, 10pt vertical padding, 44pt minimum rows, 12pt corners and caption semibold primary text.
- Dropdowns now use a single-line title/value layout; adjustment tiles, analysis toggles, Advanced Settings and diagnostics actions use the same density. The advanced `Form` and Dual Aspect controls use the same font/minimum row height, and the prior zero-inset Dual Aspect row now matches the other sections.
- Swift parse, `git diff --check`, and the iPhone 17 Pro Max simulator app build passed (`xcodebuild` exit 0). The expanded Video settings screen was captured from the XCTest recording after the device-status alert was dismissed and visually inspected: row margins, padding, type size and alignment were consistent without clipping.
- The existing `testAdvancedAnalysisControlsShowTextLabelsOnSimulator` did not reach its assertions because it launches with settings already expanded and then taps the settings button, closing the panel; this is an existing test-scenario issue rather than an app build failure. Physical iPhone visual/touch verification remains a separate gate because this request did not include device installation.

## 2026-09-06 PANOSS9061 panorama stabilization

- Historical iPhone logs showed the first accepted panorama frame reporting `14.187 rad/s`, followed by one-frame-only `panorama_cancelled_no_travel`; another session started panorama while video recording was still active.
- The first sample no longer computes velocity without a previous timestamp, sensor frame sequence blocks duplicate-buffer capture, and video recording blocks panorama start. Panorama input now prefers NV12.
- Existing Apache-2.0 OpenCV now uses ORB plus adjacent range matching, 0.3 component confidence, horizontal wave correction and result-mask cropping. Full frames are bounded to 1920 px / 18 frames; preview stitching runs every six accepted frames with a 700 ms floor, and YUV/BGR conversion is performed once per frame.
- Objective-C++ syntax, app compilation and focused Simulator regression passed: **7 passed / 0 failed / 0 skipped**, xcodebuild exit 0, `Test-ShotGuide-2026.09.06_17-49-53-+0900.xcresult`. The saved metadata/diagnostic now distinguishes `opencv_orb_range` from `core_image_strip_fallback`.
- Physical iPhone left/right sweep, low-texture stitching, output inspection and thermal measurement remain a separate gate; this request did not include device installation.

## 2026-09-06 PRCOLR9061 Portrait automatic lighting color adaptation

- Entering or cold-launching into Portrait now clears inherited manual/locked exposure and white balance, then uses continuous automatic exposure and white balance. Explicit controls in other modes are unchanged.
- On HDR-capable Portrait formats, AVFoundation now manages video HDR automatically instead of using the app's fixed HDR switch; this follows Apple's default automatic streaming behavior as scene lighting changes.
- Swift parse, `git diff --check`, app build and focused simulator regression passed: **1 passed / 0 failed / 0 skipped**, xcodebuild exit 0, `build/validation/PRCOLR9061-r2/results.xcresult`.
- Physical-device warm/cool-light preview and captured-photo comparison remain a separate gate; a selected creative LUT still intentionally changes color beyond Apple Camera's native rendering.

## 2026-09-06 CRPRMT9061 Creator landscape teleprompter rotation

- Creator teleprompter now uses the existing physical-device content rotation: portrait remains 0°, landscape-left uses +90°, and landscape-right uses -90°. Camera preview, recording orientation and other controls are unchanged.
- The editing frame swaps width and height for quarter-turn rotations so the rotated editor stays within the portrait-locked canvas instead of clipping horizontally.
- Swift parse and `git diff --check` passed. Focused simulator UI regression passed: **1 passed / 0 failed / 0 skipped**, xcodebuild exit 0, `build/validation/CRPRMT9061-r5/results.xcresult`; it exercises both landscape directions and verifies the prompt surface remains inside the screen.
- Physical iPhone visual/touch verification remains separate; the device is currently available but this request did not include installation.

## 2026-09-06 MICCAM9061 video camera/microphone widget sync

- Single-camera waveform routes now follow the active video input: back uses `single.back` / `후면 마이크` / cyan, while front uses `single.front` / `전면 마이크` / green. An unspecified input retains the shared mint fallback.
- A camera-route change resets the meter generation, and Video rejects snapshots from the previous camera route so stale labels/colors cannot remain during reconfiguration.
- Swift parse and `git diff --check` passed. Focused simulator regression passed: **4 passed / 0 failed / 0 skipped**, xcodebuild exit 0, `build/validation/MICCAM9061-r3/results.xcresult`.
- The iPhone 14 Pro is unavailable, so physical microphone-route and widget color readback remain separate.

## 2026-09-06 RESPOS9061 slow-motion/time-lapse resolution UI

- Removed the rounded pill stroke from the slow-motion/time-lapse resolution ruler while preserving its text, ticks, selection marker, tap/drag behavior and accessibility identifier.
- Raised the ruler by 6pt from its previous position. A 12pt trial overlapped the lens strip and was rejected; the final position is below the zoom/lens strip and above the shutter without moving the album, shutter, camera-flip or mode rail controls.
- Swift parse and `git diff --check` passed. The all-mode simulator geometry UI test passed: **1 passed / 0 failed / 0 skipped**, xcodebuild exit 0, `build/validation/RESPOS9061-r3/results.xcresult`.
- Physical iPhone visual/touch confirmation remains separate because the iPhone 14 Pro is unavailable.

## 2026-09-06 CINORI9061 portrait Cinematic preview rotation

- Extended the verified `VIDORI9061` policy to Cinematic: native and background-LUT previews now keep the controller's resolved portrait angle (`90`) instead of accepting an initial AVFoundation horizon value (`0`). Other modes and capture orientation-lock behavior are unchanged.
- Swift parse, `git diff --check`, and focused simulator regression passed: **3 passed / 0 failed / 0 skipped**, xcodebuild exit 0, `build/validation/CINORI9061-r1/results.xcresult`.
- The iPhone 14 Pro is unavailable, so physical Cinematic preview and saved-video orientation readback remain separate open gates.

## 2026-09-06 VIDORI9061 portrait Video preview rotation

- Root cause: the single-camera Video preview replaced the controller's resolved portrait angle (`90`) with an initial AVFoundation horizon-level snapshot (`0`), so both the native preview and LUT preview could render landscape while the device was portrait.
- Video mode now uses `camera.videoRotationAngle` as the final preview angle in both paths. Other camera modes retain horizon-level preview rotation, and capture orientation-lock behavior is unchanged.
- Swift parse, `git diff --check`, and focused simulator regression passed: **3 passed / 0 failed / 0 skipped**, xcodebuild exit 0, `build/validation/VIDORI9061-r2/results.xcresult`. The focused run covers Video rotation policy, orientation-angle mapping, and the pending Dual Aspect crop regression.
- The iPhone 14 Pro is unavailable, so physical portrait preview and saved-video orientation readback remain separate open gates.

## 2026-09-06 DAFIX90612 DAPRVI9061 layout alignment

- Root cause: `DAPRVI9061` centers the shared-sensor 16:9 guide at normalized Y `0.5`, but `DualAspectPreviewConfiguration.appliedHorizontalCenter` and `DualAspectPreviewLayout.resolve` forced it to Y `0`. That mismatch affected both the on-screen guide and the saved horizontal crop path.
- Restored the shared-sensor effective horizontal center to Y `0.5` and made the layout resolver honor the supplied center. The existing preview, Metal crop and derivative-save paths continue to share that effective coordinate; independent-sensor positioning is unchanged.
- Swift parse, `git diff --check`, and focused simulator regression passed: **3 passed / 0 failed / 0 skipped**, xcodebuild exit 0, `build/validation/DAFIX90612-r1/results.xcresult`.
- The connected iPhone 14 Pro is currently unavailable, so physical preview and saved 9:16/16:9 MOV readback remain separate open gates.

## 2026-09-06 RECFRM9061 shared-sensor bottom landscape frame — superseded by DAFIX90612

- Applied the previously missing shared-sensor layout rule: with live source dimensions, the 16:9 guide now anchors to `sourceFrame.maxY`, directly above the bottom controls, while the 9:16 guide keeps its existing full-height/top alignment. The 16:9 exterior remains dimmed at 58%. Independent-sensor portrait top/bottom and landscape left/right splitting is unchanged.
- `DualAspectPreviewConfiguration.appliedHorizontalCenter` preserves the stored horizontal X position but forces shared-sensor Y to 0. Preview layout, Metal crop, independent-lens service input and post-recording derivative processing all consume this same effective center. Shared-mode vertical panning of the landscape guide is disabled; independent-sensor center behavior remains unchanged.
- Simulator `CameraFeatureModelsTests` r8 built the current implementation and recorded **127 passed / 1 failed / 0 skipped**; the only failure was the prior test expecting the landscape guide to move to the source top. The contract was updated to require bottom anchoring. Focused current-source rerun `build/validation/UIFIX90601/RECFRM9061-r9.xcresult`: **3 passed / 0 failed / 0 skipped**, including shared live-source geometry, effective save center and independent split. `git diff --check` passed.
- This is source/model evidence. Physical iPhone preview, touch and saved 9:16/16:9 MOV inspection remain separate open gates, and the iPhone's installed build 90605 predates this change.

## 2026-09-06 MPROT90609 MultiPhoto portrait preview

- Added the user-requested clockwise 90-degree display correction for portrait and portraitUpsideDown at the MultiPhoto preview-angle source. Front-camera mirroring requires an opposite input-angle correction because mirroring follows rotation. Landscape angles and capture/output angles are unchanged.
- Metal texture metadata, JPEG/composition preview and focus inverse mapping share the corrected preview angle. Removed the native-preview registration path's explicit sensor-angle bypass, so initial connection and orientation updates use the same correction. No whole-UI rotation or photo-original rewrite was introduced.
- Simulator app build and `CameraFeatureModelsTests`: **128 passed / 0 failed / 0 skipped**, xcodebuild exit 0, `build/validation/UIFIX90601/MPROT90609-r1.xcresult`. New tests cover four device orientations, mirrored/unmirrored quarter-turn angles, and asymmetric focus-point equivalence after the clockwise display correction. `git diff --check` passed.
- Physical iPhone preview direction, saved-photo readback and installation are not verified by these model tests. The iPhone's previously installed build 90605 predates this change; MPROT90609 remains in the queue for physical verification.

## 2026-09-06 BOTUI90608 unified bottom controls

- Cinematic's conditional zoom-readback text increased the intrinsic height of `lensStrip` inside the fixed-height bottom container, shifting both zoom and capture controls. The shared zoom row now occupies a fixed 50 pt; cinematic readback is an overlay and does not change layout height. Supported lens/zoom values remain capability-driven, with the same numeric presentation for multi-camera lenses.
- Slow-motion/time-lapse format rulers now use the available capture-rail width instead of the shutter's narrow width. Label slots and drag-selection stride are both 96 pt, with 11 pt labels.
- Focused Simulator regression expands the prior three-mode geometry check to all 10 Simulator-supported capture modes, comparing album/shutter/flip centers and zoom-row height/Y, plus ruler width >= 200 pt and no ruler overlap with shutter/zoom. Initial `BOTUI90608-r1.xcresult` failed because cinematic's readback was included in the zoom-row AX bounds (64 pt versus 42 pt), while shutter positions already matched. The zoom-row accessibility container now excludes the separately accessible readback; assertions were not relaxed.
- Final `build/validation/UIFIX90601/BOTUI90608-r2.xcresult`: **1 test passed / 0 failed / 0 skipped**, covering timeLapse, slowMotion, cinematic, video, dualCapture, dualAspect, creator, photo, portrait and pano. Build/test exit 0, `git diff --check` passed. Per-mode screenshots retained in `BOTUI90608-attachments-r2`; cinematic and slow-motion screenshots inspected. MultiPhoto/spatial modes are not supported by this Simulator test and remain physical-device gates.
- This change has not yet been installed on the iPhone; build 90605 predates it. No new physical sensor/save or TestFlight result is claimed.

## 2026-09-06 DEVINS9067 developer installation

- Latest working-tree source (base `97e92e5` plus Bayer-only corrections and existing UI changes) built successfully with CLI `CURRENT_PROJECT_VERSION=90605`; strict deep codesign verification passed. No source edits in this installation request.
- iPhone 14 Pro installation succeeded and installed-app readback confirms `com.taption.shotguide` **1.0.0 (90605)**. Evidence: `build/validation/UIFIX90601/{device-install-r7.log,install-r7.json,apps-r7.json}`. Debug dylib SHA-256: `9178aef55beea53dfea95954bcd135fe0f3afabb0ad134f9f612dda2c9027714`.
- Normal launch was denied because the iPhone was locked (`FBSOpenApplicationErrorDomain` 7), retained in `launch-r7.json`. Installation is complete; launch awaits user unlock. No TestFlight, Bayer photo-save, or Dual Aspect acceptance is claimed.

## 2026-09-06 RAWISP9061 Bayer-only clarification

- The user clarified that Sensor RAW means minimally processed Bayer sensor data, not Apple ProRAW. This supersedes the ProRAW fallback in `97e92e5` / development build 90602; the earlier RAW save test was not proof of Bayer-only output.
- Removed ProRAW activation/fallback. Capability and capture selection now explicitly require `isBayerRAWPixelFormat`. Active-lens capability refresh remains, so the RAW option does not retain a stale lens/mode capability.
- The photo delegate reads the delivered RAW pixel-buffer format, propagates `bayerRAW` in capture metadata and the existing reliability readback, and the physical RAW test requires `bayerRAW=true` as well as original Photos-save completion.
- Build 90603 / `bayer-dual-device-r4.xcresult`: 0 passed, 2 failed, 1 skipped. Bayer selection was disabled on the active virtual camera; the correction now offers physical-lens switching on RAW selection while retaining strict Bayer capture validation. RAW uses the selected physical lens's native zoom: Apple requires hardware zoom 1.0 for Bayer capture, so digital crop is not preserved in RAW.
- The other r4 failure was the source-policy menu item's invalid accessibility hit point; the recorded screen shows the menu visibly onscreen. Added explicit source-option accessibility identifiers/labels and a hittability wait to the test. r4 also exposed horizontal audio content overflowing its narrow parent; the meter may now shrink and the landscape card fits within 180 pt.
- Dual Aspect video-save test was **skipped**, not passed: resource readback reported `thermal_serious` and disallowed expensive processing. Thermal protection remains unchanged.
- Build 90604 `bayer-dual-device-r5.xcresult`: 0 passed / 2 failed / 0 skipped (LUT panel opening and native menu hit testing). `bayer-dual-device-r6.xcresult`: 0 passed / 2 failed / 1 skipped (RAW completion readback missing, source menu frame validation, thermal video skip). These are not Bayer-save or Dual Aspect acceptance evidence.
- Simulator regression `unit-r5.xcresult`: 128 passed / 0 failed / 0 skipped; `audio-r5.xcresult`: portrait and landscape audio 2 passed / 0 failed / 0 skipped.
- Local SDK `AVCapturePhotoOutput.h` Bayer rules require `.speed` photo quality and device/video-connection zoom 1.0. The service now forces `.speed` and native hardware zoom in both configuration and live zoom changes; RAW selection aligns the displayed zoom to the physical lens, and RAW does not request content-aware distortion correction. Build 90605 / `bayer-device-r7` did not start because another project's live build held the shared lock; only this task's waiting shell was stopped. Latest Bayer fixes remain unverified on device and uncommitted, not a completed installation.
- RAW original and display rendering are separate: no creative LUT is baked into the RAW DNG. Apple distinguishes Bayer RAW from demosaiced/partially processed ProRAW: https://developer.apple.com/documentation/avfoundation/avcapturephotooutput/isappleprorawenabled

## 2026-09-06 TXTROT9061 / RECFRM9061 / AUDUI90601 / BARPOS9061 / RAWLUT9061

- TXTROT9061: shutter text rotation now uses the actual fixed portrait controls canvas rather than the scene orientation, which can already be landscape.
- BARPOS9061: the resolution ruler overlays the common capture rail; its presence no longer changes the rail height or album/capture/flip anchors.
- RECFRM9061: shared-sensor guides map independent crop centers into the displayed source image; Core Image crop Y matches the saved video path. Independent-sensor panes stay separate, and shared preview still renders one image.
- AUDUI90601: compact route labels and thin level meters replace the oversized microphone glyphs; RMS/peak/clipping and accessibility readback remain.
- RAWLUT9061: RAW capability refresh includes Apple ProRAW, enables it for RAW selection, and falls back from Bayer RAW to available ProRAW. RAW preserves DNG; creative LUT remains a separate processed-photo choice, not a LUT burned into DNG.
- Simulator source build and focused model/LUT tests: **128 passed / 0 failed / 0 skipped**, `build/validation/UIFIX90601/unit-r2.xcresult`. The initial combined invocation did not execute tests because the app scheme does not include the UI target; UI validation uses the existing `ShotGuideUITests` scheme.
- UI validation: `ui-r2.xcresult` passed portrait/landscape mode-text rotation and video/time-lapse/slow-motion album/capture/flip geometry (2 passed); its audio-width failure was corrected to 42 x 96 pt portrait cards without relaxing the test. `ui-r3.xcresult` passed the audio meter/non-overlap/live-readback test (1 passed, 0 failed/skipped), and its screenshot was visually inspected.
- Signed Debug build exit 0, strict deep codesign verification passed. iPhone 14 Pro devicectl install and launch succeeded, and installed app readback confirms **1.0.0 (90602)**. This is a developer installation, not TestFlight. Evidence: `build/validation/UIFIX90601/{device-r3.log,install-r3.json,apps-r3.json,launch-r3.json}`. CLI build-number override preserves release project settings. Initial device binary SHA-256 (`ShotGuide.debug.dylib`): `8a1a61b86ec0039bfb9a67e6504a8b958a88b8a2421bffb79e2c9d49391c1f7b`.
- Landscape audio orientation regression: `orientation-r3.xcresult`, **1 passed / 0 failed / 0 skipped**. Together with the two rotation/rail tests and the corrected portrait audio test, four focused UI tests pass.
- iPhone 14 Pro RAW gate: `raw-device-r3.xcresult`, **1 passed / 0 failed / 0 skipped**, exit 0. The test selected the enabled Sensor RAW option, confirmed selection, captured a photo, and read back `state=completed;kind=photo`, `savedToPhotos=true`, `nativeOriginalSavedToPhotos=true`, `errorCount=0`. The actual device screenshot shows `RAW 3024 x 4032` and an upright Photo shutter label. Bayer-versus-ProRAW pixel format is not separately asserted by this UI test.
- Saved Dual Aspect crop alignment and physical preview/source controls remain separate gates; focused device tests are queued after the shared build lock.

Updated: 2026-09-05 KST
Source implementation baseline: `main@7369932`
Release artifact: `ShotGuide 1.0.0 (72)` from `main@7369932`

## 2026-09-06 MODFIX9061 mode transition log diagnosis

- iCloud evidence: `ShotGuideLogs-20260906-002150.jsonl`, build 73, session prefix `C9CD049D`. UTC 2026-09-05 15:21:19 `camera_start_ready` (multiCam), 15:21:28 front preview connected, 15:21:37 back preview connected and runtime error, 15:21:38 photo ready. The 18-second post-start preview attachment delay is distinct from capture startup. Current source baseline is newer than the logged build.
- Source defect: native preview connection mutations ran on MainActor while capture configuration ran on the service actor. Attach/detach now serialize on the existing actor and batch both connections; view cancellation chains cleanup before a newer attachment. Layout, recording settings and HW-only policy stay unchanged.
- Removed same-mode restarts and 20ms deferred-control polling. Deferred commands run after busy/transition/recording/panorama state clears; warm exit clears preparation/transition state. Added preview attachment milliseconds and runtime error domain/code. AVFoundation's underlying generic error remains unconfirmed until physical-device readback.
- Validation: simulator app build and `CameraFeatureModelsTests` **125 passed / 0 failed / 0 skipped**, xcodebuild exit 0: `/private/tmp/MODFIX9061-model-tests-r1.xcresult`. Includes current-mode no-op and stopped-graph attach/both-layer detach checks. Mode-navigation UI smoke did not start: another project's full UI suite owns the shared lock; only this task's waiting shell was stopped, without interrupting the lock owner. iPhone 14 Pro readback is `unavailable`; physical-device preview continuity, rapid mode switching and before/after timing remain unverified.

## 2026-09-06 RECFRM9061 Dual Aspect preview layout

- 동일 센서 정책은 센서 화면을 한 번만 렌더링하고 그 위에 중앙 9:16 프레임과 셔터 직전 16:9 프레임을 중첩하며, 16:9 바깥만 디밍한다. 프레임 callback과 Metal 렌더도 하나만 사용한다.
- 독립 센서 정책은 기존 가로/세로별 분리 preview를 유지한다. 상단 메뉴와 하단 촬영 제어 사이의 기존 preview container를 그대로 사용한다.
- iPhone 17 Pro Max iOS 26.5 Simulator에서 최종 `CameraFeatureModelsTests` 123/123 통과, 실패·skip 0: `/private/tmp/RECFRM9061-model-tests-20260906-0040.xcresult`. 최초 clean build와 집중 layout selector도 1/1 통과: `/private/tmp/RECFRM9061-tests-20260906-0032.xcresult`.
- 실기기 센서 영상 정합, crop pan, 방향 전환 및 저장 결과 판독은 별도 물리기기 gate다.

## 2026-09-05 MCSAV90501 / MCSPD90501 performance validation

- 구현: 멀티사진 PhotoKit 저장·checkpoint를 정상 경로에서 한 번으로 통합한다. batch 실패는 항목별 재시도로 분리하고 원본 staging·성공 ID·실패 readback을 유지한다. 이미 저장된 사진은 metadata 처리에서 제외하고, 촬영 시각이 있는 재시도는 해당 시각의 앨범 자산만 조회한다.
- 구현: 동일 format description·크기·방향·FPS의 다중 영상 세그먼트는 passthrough 병합한다. 혼합 형식 또는 passthrough 실패는 재인코딩 경로로 복귀하며 성공 전에 입력 세그먼트를 삭제하지 않는다. 재인코딩 시 고정 60fps 대신 입력의 최대 FPS를 사용해 30fps 원본의 불필요한 프레임 복제를 줄인다.
- 구현: 사진계열 초기 실행의 불필요한 마이크 준비를 생략한다. 합성 CIContext를 재사용하고 reference 평균색 중복 렌더를 제거한다. LUT 후처리의 autorelease 객체는 사진마다 정리한다. 합성 preview의 새 작업을 받지 않은 프레임이 처리 중 결과를 무효화하지 않도록 순서를 수정한다.
- 발열 정책: serious/critical에서 보조 합성 preview 인코딩을 차단한다. 일반 센서 preview의 기존 critical 보호 기준과 촬영 해상도·FPS·`HW only` 기본 설정은 유지한다.
- 패키지 검증: `/private/tmp/MCSAV90501-quality-tests-r2.log` — XCTest 13/13 + Swift Testing 7/7, 실패 0. 공유 processor의 동시 FOV 요청·실제 JPEG decode/크기·source ID 회귀 포함. `/private/tmp/MCSPD90501-engine-tests.log` — DualCameraEngineTests 20/20, 실패 0 (macOS 패키지 검증; iOS 센서 runtime 증거 아님).
- 앱 검증: 공용 잠금 해제 후 Simulator `DFNOUT0903`에서 `ShotGuideTests/CameraProcessingTests`를 실행했으나 새 영상 병합 회귀 테스트가 90초 이상 완료되지 않아 중단했다. `/private/tmp/MCSAV90501-final.xcresult`는 불완전하며 앱 build/test PASS로 판정하지 않는다. 패키지 13/13 및 엔진 20/20은 통과했다.
- 재개: 공용 잠금을 획득한 뒤 `xcodebuild -project ShotGuide.xcodeproj -scheme ShotGuide -destination 'platform=iOS Simulator,id=20EF2A74-FC96-48EA-AE7A-42123ABFD695' -derivedDataPath /private/tmp/XCURE90501-ipad-r11-dd -parallel-testing-enabled NO -jobs 2 -only-testing:ShotGuideTests/CameraProcessingTests -resultBundlePath /private/tmp/MCSAV90501-app-tests.xcresult CODE_SIGNING_ALLOWED=NO COMPILER_INDEX_STORE_ENABLE=NO test`를 실행한다. 기기·Simulator ID는 실행 전에 live 재확인한다. 현재 변경은 앱 검증 전이므로 커밋·푸시하지 않았다.
- 실기기: live readback에서 iPhone 14 Pro `unavailable`, iPad 유선 연결·Developer Mode/DDI 정상이나 `passcodeRequired=true`. 변경 전후 저장 시간·콜드/웜 실행·모드 전환·Photos·MOV/audio·지속 발열 비교는 아직 미검증이며 `temp.md` 항목을 유지한다. 기존 `DUSET90501`/`XCURE90501`도 이 실행으로 완료되지 않았다.

## 2026-09-04 temp queue cleanup

- `RAWBR90401` / `ISPTUNE826` / `CAMQUAL826`: RAW burst의 각 DNG 원본을 기존 저장 정책대로 보존한 뒤, 기존 Vision registration·motion gate·Core Image fusion을 RAW decode 결과에도 적용해 HEIF 계산사진을 추가 저장한다. 정렬 실패 시 마지막 native RAW 결과로 fallback한다. `CameraProcessingTests.testFocusStackMergerAlignsStableEncodedFrames`와 arm64 iPad Simulator 앱 build가 통과했다. 실제 DNG decode, 정지·이동·저조도 chart, 메모리·열·처리시간은 iPhone 실기기 gate로 이동한다.
- `CAMREQ828E`: 원래 묶음의 오버레이 슬롯은 이미 구현·검증됐고 나머지는 독립된 수용 기준이 없는 포괄 문구라 중복 작업을 만들지 않도록 종료했다. 이후 재현 가능한 누락 기능은 새 10자리 번호로 접수한다.

- `DENOI90401` / `DENOI82801`: 일반 단일 영상 녹화 종료 후 기존 `CameraQualityRenderer`의 bounded 2-frame temporal denoise와 기존 `ClearSceneSelectiveFusion.v1` 단일-route 오디오 억제를 적용한 파생 MOV를 만들고 native 원본을 보존한다. 실패 시 native 결과로 fallback하며 serious/critical thermal·background에서는 처리를 건너뛴다. arm64 iPad Simulator 앱 build와 `CameraProcessingTests.testDenoisedVideoProcessorExportsDerivativeAndPreservesOriginal` 1/1이 통과했다. 실제 저조도 움직임·ghosting·오디오 잡음·열·처리시간은 iPhone 실기기 gate로 이동한다.

- `PIPIM90401`: 녹화 시작 시 MultiCam preview 설정을 snapshot하고, front/back 원본과 최종 믹스 오디오를 Core Image custom compositor로 합성해 사각·둥근 사각·원형 PiP 파생 MOV를 생성한다. Creator는 PiP를 기본 미리보기로 하는 결과 허브를 촬영 종료 후 자동 표시하고 PiP·메인/보조 원본·최종 믹스를 역할별 공유하며, 허브 종료 시 로컬 staging만 정리한다. arm64 iPad Simulator 앱 build와 `CameraProcessingTests.testDualCapturePiPProcessorExportsSnapshotLayout` 1/1이 통과했다. 실제 전·후면 동기, 원형 edge, final-mix 오디오, Photos identifiers와 공유는 iPhone 실기기 gate로 이동한다.

- `ALLRM90401` / `TMLAPS8271`: 타임랩스는 기존 고정 cadence와 video-data stabilization 적용을 유지하면서 공개 ISO·최대 ISO·노출시간으로 저조도 상태를 판정하고, low-light boost 지원/활성 및 요청·지원·실제 stabilization 값을 결과 metadata에 기록한다. `TimeLapsePolicyTests` 7/7과 arm64 iPad Simulator 앱 build가 통과했다. 실제 저조도 전환, active stabilization, cadence 및 결과 metadata readback은 iPhone 실기기 gate로 이동한다.

- `ALLIM90421`: `MNU831DRP1`은 Creator·LUT·고급 설정을 camera-safe 단일 overlay로 통합했고, `MIC831ORI1`은 세로 waveform/가로 dB meter와 방향 아이콘·축약 라벨을 적용했다. 사진계열 warm reconfigure는 single preview generation 변경 때 native preview connection을 재결합한다. arm64 iPad Simulator 앱 build와 `/private/tmp/ALLIM90421-ui-r2.xcresult` 관련 UI 테스트 `3/3`이 통과했다. iPhone 14 Pro 세로 시네마틱 세션 `CB34AB8C`는 마이크 입력 준비·인가와 단일 route를 확인했고, 60초 동안 waveform UI `21.1...21.7Hz`, clipping `0`, `thermal=nominal`을 유지했다. 물리 캡처 `/private/tmp/DRVST90401-cinematic-devicehub.png`에서 세로 meter 표시를 확인했으며, 나머지 세 방향과 편집 gesture는 open gate로 유지한다.
- `DAROT82701`·`DACFG82701`·`FLIP827001`·`DUFMT82701`, `ASPLNS8261`·`ASPFIX8271`·`ASPROT8271`·`ASORNT8271`, `GASERO8261`은 현재 소스 감사에서 pane별 capability/orientation/mirror snapshot, 세로·가로 writer/manifest/audio 결과 연결이 확인되어 구현 큐에서 제거했다. 실제 activeFormat, 저장 방향, 동시 Photos 결과 및 열·메모리 검증은 실기기 gate로 유지한다.
- `LUTPIPE826`·`LUTPRV8271`·`LUTLS82701`·`LUTALL8271`·`LUTAD82701`과 `TLTIM82701`은 현재 소스 감사에서 공용 LUT selection/preview/still/video/dual 연결 및 타임랩스 간격 persistence/writer/metadata 연결이 확인되어 구현 큐에서 제거했다. LUT 색 일치·성능과 타임랩스 실제 cadence는 실기기 gate로 유지한다.

- `TMPCL90420`: 소스 구현이 끝나고 물리 검증만 남은 항목을 `temp.md`에서 이 ledger로 이관했다.
- 이관 범위: `CAMUI82905`, `ICL903FIX1`, `CAMUI90301`, `UIAUD90301`, `CAMUI82903`, `CAMUI83101`, `CAMUI82902`, `PWRPREV829`, `CAM91BEN01`, `CAM8290D01`, `MODROT8311`, `GRDPH8311`, `GRDMX8311`, `MUL831ORI1`, `MUL904X002`, `DUA831ENT1`, `DUA831CFG1`, `HUD831MAP1`, `HUD831SPD1`, `HUD831DSH1`, `MICFLK8311`, `ORI31TXT01`, `MOD31ANM01`, `CRE31MIC01`, `CAM30MIC01`, `CAM30FULL1`, `PRIVLG8271`, `TFLOG82801`, `STAB3X8281`, `XCUREL8271`, `DUALAV8261`, `MDMCM8C004`, `SENDRV8B01`, `MODCR82702`, `THERM82801`, `STBW828A01`, `RESCAP8271`, `DEVCAP8271`, `SENMEM8271`, `TLCAL82801`, `CINFOC8261`, `PANFIX8261`, `PORLOC8261`, `CINEFX8261`, `CAM28IPAD1`, `CAM28ERR01`, `HUD28POS01`, `FRM28RES01`, `MPREAR8291`, `MCORNT8291`, `THRSH82901`, `RPOS829001`, `THRPRV8291`, `MPVIEW2901`, `MOD29LOW01`, `THR29STOP1`, `MIC29LAY01`, `MOD29CEN03`, `RES29LST01`, `MOD29EDGE1`, `MIC29ALL03`, `CAM29UITST`, `MCOPT82901`, `ICLOUDLOG1`, `MURG260903`.
- `CRASH90418` / `TFREL90419`: 시네마틱 입력 활성화 전에 필수 metadata type을 설정해 발생한 강제 종료 순서를 수정한 `main@3720714` 기반 build 69가 ASC `VALID`; `ShotGuide Internal` 63개 빌드 중 build 69 노출과 내부 테스터 1명 `INSTALLED`를 API로 readback했다. 브라우저 ASC 본문은 공백 상태여서 UI 화면 readback은 별도다.
- `DRVST90401`: `main@df8a954` 기반 현재 checkout에서 사진 출력 없는 시네마틱 graph의 `0×0 maxPhotoDimensions`, 연결 뒤 `AVCaptureVideoDataOutput.videoSettings` 재설정 예외, 파노라마 4032×3024 BGRA 과다 보관을 수정했다. 시네마틱은 공개 장치별 1×·3×를 전환하고, 파노라마는 1920×1440@30 및 최근 6 frame으로 제한했다. iPhone 14 Pro에서 시네마틱 x1/x3, LUT 방향, 타임랩스·슬로모션 ruler 독립, 파노라마 sensor, 자원 readback, 사진↔인물 전환이 각 `1/1` 통과했다. 세션 `D5A7C816`에서 photo·creator·dualAspect·multiPhoto·dualCapture·video·cinematic·slowMotion, 별도 세션에서 timeLapse·portrait·pano가 모두 `camera_start_ready`였다. 후속 시스템 로그에서 00:29 TestFlight build 61의 scene-update watchdog 강제 종료가 발견되어 `PRVDL90501` 회귀로 추적한다. `thermal=critical`에서는 멀티카메라가 `thermal_critical`로 차단되며 `/private/tmp/DRVST90401-all-modes-r4.xcresult`가 `1 skipped / 0 failures`로 종료되는 보호 동작을 확인했다. 최신 개발 앱 `1.0.0 (61)`을 다시 설치·readback·launch했고 최종 세션 `0361C2D9`가 같은 앱 버전과 photo/single ready를 기록했다.
- `UIALL90402` / `DRVST90401`: 최신 signed Debug `1.0.0 (61)`을 iPhone 14 Pro에 설치·readback·launch한 뒤 `/private/tmp/UIALL90402-device-r2.xcresult`가 셔터 내부 영문 모드명 중앙 정렬과 타임랩스·슬로모션 format ruler/모드 rail 독립 동작을 `2/2` 통과했다. `/private/tmp/DRVST90401-cinematic-ui-r8.xcresult`는 시네마틱 진입 및 1×·3× 실제 렌즈 readback을 `1/1`, `/private/tmp/DRVST90401-all-modes-r9.xcresult`는 전 지원 모드 왕복 순회 후 `idle` 복귀를 `1/1` 통과했다. 해당 자동화 구간은 build `61`, app `1.0.0`, memory pressure `normal`, dropped frame `0`이며 오류 이벤트가 없었지만, 별도 00:29 세션의 preview/session 교착 watchdog은 `PRVDL90501`로 분리했다. 듀얼 저장은 후속 실행 시 `thermal=critical` 보호로 `1 skipped / 0 failures`여서 냉각 후 재검증이 필요하다.
- `DRVST90401`: 현재 변경분 전체 `ShotGuideTests`가 iPad Simulator `DFNOUT0903`에서 `166/166`, 실패·skip `0`으로 통과했다(`/private/tmp/DRVST90401-full-app-r1.xcresult`). 듀얼 저장 실기기 재시도 `/private/tmp/DRVST90401-dual-save-r3.xcresult`는 7분 냉각 뒤에도 기기 상태가 `thermal=critical`이어서 `1 skipped / 0 failures`; 보호 우회 없이 냉각 상태에서 다시 실행한다.
- `MULEN90403` / `MULUI90501` / `MULUI90502` / `MULUI90503`: 멀티사진 canvas를 상단 통합 pill 직후부터 셔터 위까지 확장하고 2pt 내부 간격의 후면 2+1 타일이 전체 영역을 채우도록 수정했다. iPhone Simulator 검증 `/private/tmp/MULUI90502-sim-r1.xcresult`와 현재 소스 재검증 `/private/tmp/MPPAU90501-ui-r2.xcresult`가 각각 `1/1` 통과했고, 402×874 화면에서 타일 영역 `y=116...722`, 셔터 `minY=737`로 간격 `15pt`·비중첩을 확인했다. 최신 signed Debug `1.0.0 (61)`을 iPhone 14 Pro에 설치·readback·launch한 뒤 세션 `AFFCC218-B2C0-4006-97EB-D70A6D012CFF`에서 143초간 세 후면 센서가 약 `14.58...16.50fps`, dropped/repeated/regressed frame과 오류 `0`, `thermal=fair`, `memory=normal`을 유지했다. Xcode Device Hub 물리 screenshot `/private/tmp/MULUI90502-iphone14pro-devicehub.png`(1179×2556, SHA-256 `ced0e7aca3ceec762bd0a0bc49dd88c6283fe51e8022f0e104baf9befe977e79`)에서 세 타일이 상단 메뉴 아래부터 배율 rail을 포함해 셔터 행 직전까지 채우고 겹치지 않는 것을 확인했다. 물리 터치·방향·저장은 아래 open gate로 유지한다.
- `DRVST90401`: iCloud 로그의 기존 시네마틱 실패 구간은 graph output `4` 직후 runtime error였고, 현재 구현은 불필요한 photo/depth output을 제거해 output `3`으로 구성한다. iPhone 14 Pro 직접 실행에서 1920×1080 시네마틱 graph가 ready 후 세션 `CB34AB8C` 동안 60초 이상 waveform을 계속 기록했고 runtime error·camera error·강제 종료가 없었다. Device Hub 물리 화면 `/private/tmp/DRVST90401-cinematic-devicehub.png`(SHA-256 `157819592011499710f8e3f2c76b57189eb65f05bb00eba1cca1d8a2b9ee2ee9`)에서 단일 상단 pill, 실제 시네마틱 preview, 세로 마이크 meter, 1×·3× lens rail 및 셔터 내부 `Cinematic` 표기를 확인했다.
- `DUORI90401` / `DUAUI90402` / `DUCRP90501`: 세로 기기 직접 실행에서 왼쪽 `landscapeRight` 2160×3840, 오른쪽 `portraitUpsideDown` 2160×1216, 30fps independent sensor graph가 ready 상태를 유지했다. 듀얼 설정은 설정 화면으로 이동했고 preview는 상단/하단 컨트롤 사이로 제한했다. 현재 소스의 방향별 9:16·16:9 최대 crop 계산 회귀 테스트도 `/private/tmp/DUCRP90501-audit.xcresult`에서 `1/1` 통과했다. 가로 기기 실제 회전·저장물 판독은 open gate로 유지한다.
- `LUTRW90404`: Photo 전용 `Sensor RAW` 선택이 지원 카메라의 Bayer RAW/DNG codec을 사용하고 창작 LUT를 우회하도록 구현했으며, 미지원 모드·기기는 비활성화한다. 실제 DNG metadata/Photos 결과는 open gate로 유지한다.
- `THRPR90501`: 멀티사진 display link와 세 센서 preview를 15fps로 제한했다. 슬로모션은 대기 preview와 녹화용 high-speed format을 분리했고, 최신 실기기 세션 `3EC85BB0`에서 `phase=preview`, requested high-speed `120fps`, 실제 preview `30fps`, `camera_start_ready`를 확인했다.
- `MPPAU90501`: build 61 물리 로그 세션 `E708AAA4`에서 scene이 inactive인 동안 멀티사진 display metrics가 약 85초간 계속 발생하던 원인을 찾아, `scenePhase`가 active가 아닐 때 display link를 일시 정지하고 복귀 시 측정 window를 초기화하도록 수정했다. `/private/tmp/MPPAU90501-ui-r2.xcresult`의 멀티사진 2+1 레이아웃 회귀가 `1/1` 통과했다. Simulator 세션 `D50CB387-210D-4523-86FA-A6CFFE4DFE15`에서 background `02:04:45Z`부터 active `02:04:47Z` 사이 display metrics가 `0건`이었고, 복귀 뒤 `02:04:48Z`부터 `15.00...15.33fps`로 재개됐다. 모든 항목에 `app_version=1.0.0`, `build_number=61`이 포함됐다.
- `LOGVR90501`: 저장 공간을 확보한 뒤 iPhone의 현재 진단 로그를 `/private/tmp/XCURE90501-iphone-camera-latest-20260905-1043.jsonl`로 다시 읽었다. 최신 세션 `569212AB-1AC3-40DD-BC5B-F7B240AA314C`는 `photo → dualAspect → multiPhoto → video` 네 graph 모두 `camera_start_ready`, 오류·실패·crash·watchdog `0`, dropped frame `0`, `thermal=nominal`, `memory=normal`이며 모든 entry에 `app_version=1.0.0`, `build_number=61`이 포함됐다. 이전 단일 `사용 가능한 카메라가 없습니다` 세션 이후의 후속 세션들은 정상 복구됐다.
- `QAALL90501`: 최신 변경에서 Simulator app focused tests `6/6`, slow-motion 회귀 `4/4`, `DualCameraEngineTests` `20/20`, thermal recovery `1/1`이 통과했다. iPhone arm64 Debug build, strict code-sign, 설치, `1.0.0 (61)` readback도 통과했고 `git diff --check` 및 변경 Swift 전체 parse가 통과했다.
- `XCUBL90501`: 최신 iPhone UI 재검증 5회(`/private/tmp/DRVST90401-device-r4.xcresult`, `/private/tmp/MULUI90501-device-r5.xcresult`, `/private/tmp/MULUI90501-device-r6.xcresult`, `/private/tmp/MULUI90501-device-r8.xcresult`, `/private/tmp/MULUI90501-device-r9.xcresult`)는 모두 test body 전에 `Timed out while enabling automation mode`로 runner 초기화가 실패했다. 앱 자체 failure로 계산하지 않으며, iPhone Mirroring과 네트워크 연결 기기의 `idevicescreenshot`도 화면을 가져오지 못해 물리 화면 screenshot·터치·시네마틱 녹화 버튼 검증은 자동화 서비스 복구 후 재실행한다.
- `CINFR90501` / `PRVDL90501`: cold start에서 실제 적용된 시네마틱 `30fps`로 설정·모드 메모리를 동기화했고 `/private/tmp/CINFR90501-cinematic-30fps-devicehub.png`에서 상단 표기와 실제 로그가 일치한다. preview/session 교착은 frame sink·depth session configuration을 마친 뒤 active graph와 preview generation을 공개하도록 순서를 조정했다. 현재 변경분 전체 `/private/tmp/CINFR90501-tests-r1.xcresult`가 `169/169`, 실패·skip `0`으로 통과했고, 최신 signed Debug `1.0.0 (61)` 설치·readback·launch 및 후속 물리 실행 뒤 00:29의 기존 watchdog 이후 신규 crash report가 없다. 물리 급속 모드 전환 터치는 XCTest automation-mode 초기화 timeout 복구 후 재검증한다.
- `XCURE90501`: iPhone 14 Pro는 잠금 해제·Developer Mode·DDI가 정상이지만 `transportType=localNetwork`에서 `/private/tmp/XCURE90501-device-r1.xcresult`부터 `-r3.xcresult`까지 모두 runner 인증 뒤 automation-mode 활성화가 60초 timeout됐다. 같은 호스트에서 유선 iPad smoke `/private/tmp/XCURE90501-ipad-r1.xcresult`는 `1/1`, 지원 모드 9개 순회 `1/1`, 자원·센서 `2/2`, 듀얼 비율 저장 `1/1`, 사진·영상 저장 `2/2`, UI·LUT·PCM waveform `3/3`, 모드·ruler 제스처 `2/2`가 통과했다. 후속 `/private/tmp/XCURE90501-ipad-dual-controls-r4.xcresult`와 `-r5.xcresult`는 test body 전에 timeout됐고, Xcode 물리 화면 `/private/tmp/XCURE90501-ipad-automation-passcode.png`에서 `Enable UI Automation`용 6자리 기기 암호 입력 대기임을 확인했다. 현재 소스를 다시 빌드·서명한 `/private/tmp/XCURE90501-ipad-r8.xcresult`, 잠금 해제 상태의 `-r9.xcresult`, 유선 연결을 재확인한 `-r10.xcresult`도 같은 초기화 timeout으로 각각 `0 passed / 1 runner failure`였다. 앱 실패로 계산하지 않으며 기기 소유자가 직접 승인한 뒤 재시도한다.
- `DUSET90501` / `XCURE90501`: 기기 승인 후 `/private/tmp/XCURE90501-ipad-r11.xcresult`는 실제 테스트 본문과 듀얼 설정 화면까지 진입했다. 접근성 hierarchy에서 부모 `shotguide.dualAspect.settings`가 소스 정책과 세로·가로 10개 버튼의 고유 identifier를 모두 덮어쓴 것을 확인해 부모 identifier를 제거했다. 수정 빌드는 성공했지만 `/private/tmp/XCURE90501-ipad-r12.xcresult`는 실행 직전 iPad가 잠겨 test body 전에 중단했으며, 잠금 해제 후 같은 selector 재실행이 필요하다.
- `TFREL90513`: `main@a16aa07`을 build 71로 archive했고 `/Users/u_mo_c/Library/Developer/Xcode/Archives/2026-09-05/ShotGuide-build71-TFREL90513.xcarchive`의 `1.0.0 (71)` 및 deep strict code signature를 확인했다. Xcode export/upload가 성공했고 altool readback은 delivery `e203c788-06f5-45b7-bfd2-5f8e93dd66a6`을 `VALID`·`APP_STORE_ELIGIBLE`로 반환했다. ASC REST의 build 상태는 `VALID`, 내부 상태는 `READY_FOR_BETA_TESTING`이다.
- `TFREL90513`: `ShotGuide Internal` 연결 POST가 `204`; REST readback은 65개 그룹 빌드 중 build 71 노출과 내부 테스터 1명 `INSTALLED`를 반환했다. ASC 브라우저도 그룹 요약 `1명의 테스터 · 65개의 빌드`, build 71 `테스트 중`, 테스터 화면 1명을 표시했다. 테스터가 실제 설치한 최신 버전은 build 70으로, build 71 TestFlight-client 설치는 별도 gate다.
- `TFREL90514`: `main@7369932`을 build 72로 archive했고 `/Users/u_mo_c/Library/Developer/Xcode/Archives/2026-09-05/ShotGuide-build72-TFREL90514.xcarchive`의 `1.0.0 (72)` 및 deep strict code signature를 확인했다. Xcode export/upload가 성공했고 altool readback은 delivery `a939050d-6a0b-4768-838c-271d0df8539c`을 `VALID`·`APP_STORE_ELIGIBLE`로 반환했다. ASC REST의 build 상태는 `VALID`, 내부 상태는 `READY_FOR_BETA_TESTING`이다.
- `TFREL90514`: `ShotGuide Internal` 연결 POST가 `204`; REST readback은 66개 그룹 빌드 중 build 72 `VALID` 노출과 내부 테스터 1명 `INSTALLED`를 반환했다. ASC 브라우저도 그룹 요약 `1명의 테스터 · 66개의 빌드`, build 72 `테스트 중`, 테스터 화면 1명을 표시했다. 테스터가 실제 설치한 최신 버전은 build 70으로, build 72 TestFlight-client 설치·터치는 별도 gate다.

## Evidence rules

- `DALUT90401` was implemented on `main@f82177a5ff73e55ee8794506550c12c6bd01d614`: the global LUT item/intensity now feeds both Dual Aspect panes, with a prepared cube cached on selection change and LUT filtering before each pane crop; identity/zero intensity bypasses. The iPad Simulator app build succeeded and `CameraProcessingTests.testAppLUTBridgeUsesSharedPreparedCubeAndIntensity` passed `1/1` in `/private/tmp/DALUT90401-unit.xcresult`. A follow-up UI probe `/private/tmp/DALUT90401-ui.xcresult` reached the test body but the Simulator did not publish `dualAspect` and fell back to photo, so it is not a live color/pane pass; physical iPhone/iPad preview, dual-output color readback, performance, and thermal gates remain open.

- `SENMAX9041` was implemented on `main@4eeaf6713c9be77095d752f6b2286d95028e33be`: `MultiCamCaptureService` now maps each selected sensor's `AVCaptureDevice.Format` inventory into `SensorVideoCapability`, negotiates front/back requests independently, applies the selected format ID and frame duration per input, and retains the existing cost-aware fallback scan when the preferred pair exceeds hardware/system limits. The iPad Simulator app build succeeded for `DFNOUT0903`; `DualCameraEngineTests` passed `20/20`, `CameraFeatureModelsTests` passed `113/113` in `/private/tmp/SENMAX90401-tests-r2.xcresult`, and the full `ShotGuideTests` target passed `153/153` in `/private/tmp/SENMAX90401-full-app.xcresult`. No physical sensor active-format, encoded FPS/PTS, writer bitrate, cost, thermal, or Photos pass is claimed.

- `SIMUI90425` ran the remaining iPad Simulator UI selectors on `DFNOUT0903` from source `main@4eeaf67`: launch surface, ride HUD, fullscreen bottom controls, video audio-setting omission, Advanced Analysis labels, Creator keyboard/safe-area editor, compact Dual Capture labels, and both vertical audio-meter checks passed `9/9` in `/private/tmp/SIMUI90425-r2-ipad.xcresult`. This closes those Simulator-only selectors; physical touch, VoiceOver runtime, sensor, recording, Photos, thermal, and TestFlight gates remain separate.

- `SIMUI90426` ran the complete default `ShotGuideUITests` plan on iPad Simulator `DFNOUT0903` from source `main@4eeaf67`: `59` tests executed, `38` capability/device-gated tests skipped, and `0` failures in `/private/tmp/SIMUI90425-full-ipad.xcresult`. All Simulator-eligible UI selectors, including Creator editor, overlay/grid, mode rail, orientation readback, resource panel, Ride HUD, and format-list scroll, passed; skipped physical sensor, recording, Photos, VoiceOver runtime, thermal, and soak gates remain separate.
- `PIPAUD9041` ran on iPad Simulator `DFNOUT0903` from source `main@3a6b806`: circular PiP safe-bound and square-normalization selectors passed `2/2` with `0` failures in `/private/tmp/PIPAUD9041-ipad.xcresult`. Circular pan/pinch/focus exterior hit-testing and persisted square geometry are covered; common crop-transform/compositor/export and physical black-pixel/touch/save gates remain separate.
- `RESCHK9041` ran the current `CameraFeatureModelsTests` plan on booted iPad Pro 13-inch (M4) Simulator `RUN0903G02` from the source state now committed as `main@3afe4b3`: `116/116 passed`, `0 failed` in `/private/tmp/RESMEM9041-full-ipad.xcresult`. The focused persistence selectors also passed `2/2` in `/private/tmp/RESMEM9041-ipad.xcresult`; this is automated model/contract regression evidence only, so physical sensor active-format, first-frame, encoded output, thermal recovery, and Photos gates remain separate.
- `RESCHK9041` ran four current UI selectors on iPad Simulator `RUN0903G02`: launch smoke `1/1` in `/private/tmp/RESUI9041-smoke-ipad.xcresult`, plus mode navigation, last video-format selection, and compact dual-format summary `3/3` in `/private/tmp/RESCHK9041-ui-ipad.xcresult`. The earlier wrong selector-plan invocation had no test-body evidence and was removed with its exact DerivedData; no failure is claimed from it.
- `ALLCHK9041` ran the complete `ShotGuideTests` app target on iPad Simulator `RUN0903G02`: `156/156` passed with `0` failures in `/tmp/ALLCHK9041-app-ipad.xcresult`, including the current overlay, album paging, iCloud exporter, HUD, audio, panorama, and per-mode format-memory tests.
- `TFREL90410` archived and uploaded `ShotGuide 1.0.0 (63)` from `main@4676c82`; archive `/Users/u_mo_c/Library/Developer/Xcode/Archives/2026-09-03/ShotGuide-build63-RESCHK9041.xcarchive` has version/build `1.0.0 (63)`, valid deep code signature, and Xcode reported upload success. ASC build ID `c62e7acb-4884-4d7e-8631-4ae539163555` is `VALID` and `APP_STORE_ELIGIBLE`; MapLibre/OpenCV dSYM upload warnings remain noted.
- `TFREL90410` `ShotGuide Internal` group readback includes build 63 among `57` builds; beta-tester API readback returns `1` tester in state `INSTALLED`. ASC UI tester screen readback remains separate.
- `TFREL90411` archived, exported, and uploaded `ShotGuide 1.0.0 (64)` from source `main@5fcb065`; archive `/Users/u_mo_c/Library/Developer/Xcode/Archives/2026-09-03/ShotGuide-build64-CAMRV90406.xcarchive` passed deep strict code-sign verification. IPA `/Users/u_mo_c/Library/Developer/Xcode/Archives/2026-09-03/ShotGuide-build64-CAMRV90406-IPA-Export/ShotGuide.ipa` is `1.0.0 (64)`, SHA-256 `1e7c2449657e44bb6367a3f2e089a2b18ba8249951e92fab5f8a2f00015a3f35`; delivery `4f348e3c-39bc-4f54-84d9-173ae6f4a8ec` is `VALID`, `APP_STORE_ELIGIBLE`, and `PROCESSINGSTATE=VALID`.
- `TFREL90411` live ASC REST readback (`GET 200`) found `ShotGuide Internal` (`6a07ae25-4122-4f8d-b215-16874a39683b`); its build relationship has `58` builds and includes build 64, and its related beta-tester endpoint returned `1` tester in state `INSTALLED`. ASC UI tester-screen readback and physical install/touch remain separate.
- `TFREL90412` archived, exported, and uploaded `ShotGuide 1.0.0 (65)` from source `main@2801a60`; archive `/Users/u_mo_c/Library/Developer/Xcode/Archives/2026-09-03/ShotGuide-build65-ALB9041A14.xcarchive` passed strict code-sign verification. IPA `/Users/u_mo_c/Library/Developer/Xcode/Archives/2026-09-03/ShotGuide-build65-ALB9041A14-IPA-Export/ShotGuide.ipa` is `1.0.0 (65)`, SHA-256 `93a49788cc03e4afb16ed580a02b594ba3f32958ad18eddeaa931253475bcad4`; delivery `56e1ad25-3263-4850-8892-858385711009` is `VALID`/`APP_STORE_ELIGIBLE`.
- `TFREL90412` live ASC REST readback (`GET 200`) shows `ShotGuide Internal` with `59` group builds including build 65; the related beta-tester endpoint returns `1` tester in state `INSTALLED`. ASC UI tester-screen readback and physical install/touch remain separate.

- Source/build/package tests, UI XCTest, device install/launch, actual touch, sensor output, saved artifacts, thermal/soak, and TestFlight processing/Internal readback are separate gates.
- A simulator result or semantic accessibility tree does not prove physical VoiceOver, camera sensor, Photos, MOV, iCloud, thermal, or battery behavior.
- A skipped test is recorded as capability-unavailable, not as a pass. A runner initialization failure has no test-body evidence.
- `PKG904X001` ran the seven local Swift packages from current source `main@5d8310a`: CameraContracts 31/31, CameraEngineKit 19/19, CameraLUTKit 10/10, CameraOverlayKit 5/5, CameraPreviewKit 2/2, CameraQualityKit 12/12, and ShotGuideCameraKit 120/120; total 199/199 passed on 2026-09-03 20:51 KST. Package build emitted only existing Core Image kernel deprecation warnings.
- `FIN9041R21` current `main@8fcfc77` targeted regression passed `CameraInteractionKitTests` `9/9` in the local package run. The iPad Simulator mode-rail and Ride dashboard selectors passed `2/2` with `0` failures in `/private/tmp/FIN9041-ui-ipad-r2.xcresult`; the first post-audit run is retained separately at `/tmp/FIN9041-ui-ipad.xcresult` as a one-failure diagnostic for predicted fast-fling overshoot. The mode resolver now uses predicted translation only for short flicks, and the speedometer HUD reads actual location accuracy instead of assuming full accuracy. Physical fling/touch and reduced-accuracy sensor readback remain open.
- `CAMUI9042` ran the complete default `ShotGuideUITests` plan on iPad Simulator `RUN0903G02` from `main@eee8415`: `59` tests executed, `38` capability/device-gated tests skipped, and `0` failures in `/private/tmp/CAMUI9042-all-ipad.xcresult`. This is the latest full Simulator UI baseline before the two small `FIN9041R21` source changes; the focused post-change selectors above cover their affected paths.
- `ALB827A002` current `main@35ca107` ran the complete `ShotGuideTests` app target on iPad Simulator `RUN0903G02`: `156/156` passed with `0` failures in `/private/tmp/ALB827A002-tests.xcresult`. The album open/close UI smoke passed `1/1` in `/private/tmp/ALB827A002-ui.xcresult`; `PhotoLibraryMediaStore` now retains `PHFetchResult` plus count and resolves only requested current/adjacent indices. Large-library RAM, iCloud/PhotosPicker, poster latency, and physical touch/readback remain open.
- `ALB9041A14` current `main@2801a60` replaced PhotosPicker raw `Data` loading with `FileRepresentation` temporary-file transfer and added a fast PhotoKit video poster while AVAsset loading is bounded. Current iPad Simulator `ShotGuideTests` passed `156/156` in `/private/tmp/ALBSPN90414-tests.xcresult`; generic Debug build passed in `/private/tmp/ALBSPN90414-app-derived` and generic Release build passed in `/private/tmp/ALB9041A14-release-derived`, with only existing deprecation warnings. Large-library, iCloud/PhotosPicker cancellation, physical touch/save, and poster latency readback remain open.
- `CAMRV90402` current `main@7e45ae7` added one-shot photo continuation completion for graph reset, task cancellation, and a 30-second timeout; late PhotoKit/AVFoundation callbacks are ignored after completion. The complete `ShotGuideTests` app target passed `156/156` with `0` failures on iPad Pro 13-inch (M4) Simulator `DFNOUT0903` in `/private/tmp/CAMRV90402-tests.xcresult`. Physical interruption, photo save, and camera-session recovery remain open.
- `CAMRV90403` current `main@9d51c15` routes current-session recording interruptions and runtime errors to durable-priority finalization, while cancelling a pending recording start before existing graph recovery. The complete `ShotGuideTests` app target passed `156/156` with `0` failures on iPad Pro 13-inch (M4) Simulator `DFNOUT0903` in `/private/tmp/CAMRV90403-tests.xcresult`. Physical interruption, runtime-error, MOV save, and recovery readback remain open.
- `CAMRV90404` current `main@13cc675` gates single-camera recording state on `AVCaptureFileOutput`'s `didStartRecording` callback, with a 10-second start timeout, cancellation handling, early-finish cleanup, and pending-start discard. The complete `ShotGuideTests` app target passed `156/156` with `0` failures on iPad Pro 13-inch (M4) Simulator `DFNOUT0903` in `/private/tmp/CAMRV90404-tests.xcresult`. Physical failed-start, interruption, MOV save, and recovery readback remain open.
- `CAMRV90405` current `main@0254455` bounds custom focus-lock completion with one-shot callback, cancellation, graph-reset cleanup, and a 3-second timeout; late callbacks are ignored. The complete `ShotGuideTests` app target passed `156/156` with `0` failures on iPad Pro 13-inch (M4) Simulator `DFNOUT0903` in `/private/tmp/CAMRV90405-r3.xcresult`. Physical focus response, photo save, and camera recovery readback remain open.
- `CAMRV90406` current `main@5fcb065` restores the single-camera service lifecycle to `ready` after ordinary burst cancellation or delegate failure, while preserving graph-reset `idle` state and completed partial saves. The complete `ShotGuideTests` app target passed `156/156` with `0` failures on iPad Pro 13-inch (M4) Simulator `DFNOUT0903` in `/private/tmp/CAMRV90406-tests.xcresult`. Physical burst capture/save and recovery readback remain open.
- `CAMUI90407` current-main iPad Simulator full `ShotGuideUITests` invocation was interrupted after `457.689s` during runner launch because Xcode repeatedly reported `IDELaunchParametersSnapshot ... no debugger version`; no test-body selector pass is claimed. The incomplete diagnostic bundle is `/private/tmp/CAMUI9047-full-ipad.xcresult`; task-owned DerivedData was removed.
- `CAMBLD9048` current `main@3bc4c8e` generic iOS `ShotGuide` app build passed with code signing disabled; only existing deprecation warnings were emitted. Its task-owned DerivedData was removed after readback.
- `CLN904X001` removed regenerable historical result bundles and attachments. Any row below marked historical/requires rerun is not current completion evidence; retained result bundles are the only live artifact references.
- `SIM904X003` ran 16 selected UI tests on a dedicated iPad Pro Simulator. The retained result `/private/tmp/SIM904X003-ui.xcresult` reports 11 passed and 5 failed; the simulator and its 6.7GB DerivedData were deleted after inspection. Failures remain open: mode rail swipe returned `pano` instead of `portrait` in two tests, portrait UI rotation was `299.1874` instead of `0`, top-control alignment was `28.4861` instead of `38`, and the 3×2 grid dimension control was not exposed.
- `SIMUI904X1` current-main focused UI rerun closed 4/5 isolated gates: top-control alignment `1/1` in `/private/tmp/SIMUI904X1-r2-ui.xcresult`, and mode drag, N×N grid persistence, and photo mode-picker separation `3/3` in `/private/tmp/SIMUI904X1-r3-ui.xcresult`. The portrait rotation gate remains open: `/private/tmp/SIMUI904X1-r6-orientation.xcresult` still reports XCTest frame `minX=299.1874` versus expected `0` after landscape readback; the accessibility hierarchy remains portrait-fixed. The simulator, task DerivedData, and duplicate export bundles were deleted after inspection.
- `SIMUI904X1` was revalidated after the portrait-canvas fix on `main@ad590c4`: `/private/tmp/SIMUI904X11-focused.xcresult` passed 4/4 (`testTopControlsShareOneAlignedRowOnSimulator`, `testModeDragStartsFromLeftShutterAndRightControlsOnSimulator`, `testOverlayGridSlotEditorPersistsPreviewOnlyDocument`, `testPhotoModePickerSwipeKeepsShutterSeparatedOnSimulatorPreview`) and `/private/tmp/SIMUI904X11-r10-orientation.xcresult` passed 1/1 (`testPortraitUIStaysFixedWhileModeTextTracksPhysicalOrientationOnSimulator`). Portrait-fixed relative geometry, both landscape orientation readbacks, control non-overlap, and mode text tracking passed; combined automated gate is 5/5. The dedicated simulator and DerivedData remain cleanup-only artifacts.
- `ADTXT82701` was validated on `main@0a34dba` with a dedicated iPhone 16 Pro Simulator. `/tmp/ADTXT904X003.xcresult` passed 1/1 and the screenshot attachment confirmed visible text labels for Histogram, Zebra, Focus peaking, Waveform, RGB parade, and Vectorscope in Advanced Settings.
- `CRE831TXT1` was validated on `main@eb084ce` with iPhone 16 Pro Simulator `CRE904X002-iPhone` (`1FFC8542-765E-4A8A-B62B-AF9CFB9DA9E8`, iOS 26.5). `/private/tmp/CRE904X002-r20.xcresult` passed 1/1: real editor tap showed the keyboard, the blue surface read back safe-area width `0…402`, and native `shotguide.creator.keyboardDismiss` removed the keyboard; screenshot attachment `CRE904X002-creator-editor-keyboard-dismiss` retained.
- `CRETXT8271` current-main iPad Simulator retry `/tmp/CRETXT90401-r1.xcresult` reached the test body but failed at the keyboard existence assertion after tapping `shotguide.creator.editor` (`1 failed / 0 passed`, 90.996s); no safe-area/dismiss pass is claimed from this run. The iPhone Simulator result above remains the valid keyboard/safe-area evidence; the iPad failure is retained for environment/app follow-up.
- `CRE904X003` current-main iPhone 17 Pro Simulator retry `/private/tmp/CRETXT90401-iphone.xcresult` reached the test body but failed at the same keyboard existence assertion after tapping `shotguide.creator.editor` (`1 failed / 0 passed`, 95.519s); no safe-area/dismiss pass is claimed from this run. The historical iPhone 16 Pro Simulator pass remains the valid keyboard/safe-area evidence, and both current-device retries remain open for environment/app follow-up.
- `CRE904X004` repeated the same current-main iPhone 17 Pro Simulator selector after a clean simulator boot at `/private/tmp/CRETXT90401-iphone-r2.xcresult`; it again failed at keyboard existence (`1 failed / 0 passed`, 91.545s), so the failure is reproducible and not a one-time boot state. The result bundle is retained and its DerivedData was removed.
- `CRE904X006` reran the Creator editor selector on current `main@00578c6` with iPhone 17 Pro Simulator `RUN0903G01` (iOS 26.5) at `/private/tmp/CRE904X006-iphone.xcresult`; it passed `1/1` in 154.986s. Actual `typeText` input, `shotguide.creator.keyboardDismiss` accessory discovery/tap, accessory dismissal, and editor safe-area width `0…402` all passed. The source fix is the tap-to-focus state synchronization in `CreatorTeleprompterOverlay`; the earlier keyboard-query failures remain retained as historical diagnosis evidence.
- `CRE904X007` reran the same current `main@00578c6` selector on iPad Pro 13-inch (M4) Simulator `DFNOUT0903` (iOS 26.5) at `/private/tmp/CRE904X007-ipad.xcresult`; it passed `1/1` in 157.969s. Actual text input, keyboard-dismiss accessory discovery/tap, dismissal, and safe-area editor width all passed. This closes the current Simulator Creator keyboard/safe-area gate; physical-device keyboard/readback remains separate.
- `IPD904X001` iPad physical UI automation was retried on current `main@34d27fc` three ways: fresh build/test (`/private/tmp/CAMUI90401.xcresult`), second fresh build/test (`/private/tmp/CAMUI90401-r2.xcresult`), and build-reuse test (`/private/tmp/CAMUI90401-r3.xcresult`). All three reached the iPad runner but failed before test body with `Timed out while enabling automation mode` (each 1 failed and 0 passed). Device was connected/unlocked with DDI and tunnel healthy before the attempts; a full device reboot at 14:07 was then requested, but the iPad stayed `unavailable` for the following 60 seconds and DDI became unavailable. No selector is counted as a pass.
- `RESCAP8271` was retried on `main@bb8e45d` with the connected iPad Pro 12.9-inch 6th generation. Capability catalog schema validation passed, but the single physical selector again failed before test body with `Timed out while enabling automation mode`; `/tmp/RESCAP904X001.xcresult` reports 1 failed and 0 passed. Device `available=true` over USB and iPhone remains unavailable; no physical runtime gate is counted as a pass.

- `SIM904X012` began the full `ShotGuideUITests` class on current `main@dcc7320` with iPad Pro 13-inch (M4) Simulator `DFNOUT0903` and was interrupted at `testModeNavigationSmoke` while the system status-alert confirmation tap remained blocked. The partial result `/private/tmp/SIM904X012-ipad.xcresult` reports `8 passed / 16 skipped / 1 canceled` out of 25 started tests; no canceled test is counted as a pass and the remaining selectors require targeted reruns.
- `MIC904X014` was fixed and rerun on iPad Pro 13-inch (M4) Simulator `DFNOUT0903` with current `main@247a8cd`; `/private/tmp/MIC904X014-r8-ipad.xcresult` passed `1/1` in 36.135s. The test kept front/back/unused route waveform containers visible immediately after the cinematic tap and through a 2-second transition, with cinematic mode readback and retained screenshots; simulator camera-demo reconfiguration no longer raised the prior unavailable-camera alert. Physical slow-motion flicker evidence remains open.
- `SIM904X016` exercised the iPad Pro 13-inch (M4) Simulator UI smoke selectors on the source state now carried by `main@b7664e8`; the batch was intentionally interrupted after 13 selectors passed when result finalization stalled, so the batch result is not treated as a single pass. The interrupted bundle `/private/tmp/SIM904X016-ipad.xcresult` records 13 individual passes and 1 canceled selector; the canceled video-format picker passed separately in `/private/tmp/SIM904X017-ipad.xcresult` (`1/1`), and the two selectors not reached by the interruption passed in `/private/tmp/SIM904X018-ipad.xcresult` (`2/2`). Across the three retained bundles, all 16 selected UI smoke selectors passed individually on `DFNOUT0903`; physical touch, sensor, VoiceOver, Photos/MOV, thermal, and TestFlight gates remain separate.
- `SIM904X020` ran `testOverlayGridPhotoPersistsAtHalfOpacitySupportsDrawingAndRemovesPerSlot` on `DFNOUT0903` and passed `1/1`, including the 50% photo state, one drawn path, preview persistence, relaunch, per-slot removal, and cancel readback. `SIM904X021` ran `testPhotoModePickerSwipeKeepsShutterSeparatedOnSimulatorPreview` and passed `1/1`, covering mode-rail geometry, left/right control non-overlap, and photo→portrait swipe/readback. `SIM904X019` was an incomplete retry of the four-selector group: the mode-drag test stalled during repeated launch UI waits and was interrupted with no valid result bundle, so no pass is claimed from it.
- `SIM904X023` passed `testModeNavigationSmoke` `1/1` on `DFNOUT0903` in `/private/tmp/SIM904X023-ipad.xcresult`; `SIM904X024` passed `testResourceStatusPanelShowsCurrentStateAndTrend` `1/1` in `/private/tmp/SIM904X024-ipad.xcresult`. These are iPad Simulator UI evidence only; physical mode/resource, sensor, VoiceOver, thermal, and deployment gates remain separate.

## Device inventory

| Device | CoreDevice | UDID | Live state | Scope |
| --- | --- | --- | --- | --- |
| iPad Pro 12.9-inch 6th generation | `4CEC6BE9-E528-52A1-AB94-654A6CDA7E5E` | `00008112-000964980E45401E` | connected, wired, unlocked | current physical UI, camera, save and resource selectors pass |
| iPhone 14 Pro | `C44AF739-127D-572D-AD83-417C7E879045` | `00008120-00092C3E14F0201E` | available over localNetwork, unlocked, DDI usable | development app launch/log works; XCTest automation mode requires wired/nearby retry |

## Verified physical gates

| ID | Gate | Evidence | Result |
| --- | --- | --- | --- |
| `XCURE90501` | current-source iPad physical automation and all-mode traversal | `/private/tmp/XCURE90501-ipad-r1.xcresult` 1/1; `/private/tmp/XCURE90501-ipad-all-modes-r1.xcresult` 1/1 with `timeLapse,slowMotion,video,dualCapture,dualAspect,creator,photo,portrait,pano` all ready/idle | pass; iPhone localNetwork automation remains separate |
| `IPHDL90401` | latest checkout iPhone development download | current source signed Debug build succeeded; `devicectl` installed `com.taption.shotguide`, read back `1.0.0 (61)`, and launched it on iPhone 14 Pro | build/install/readback/launch pass; TestFlight-client install is separate |
| `IPHIN90401` | iPhone current-checkout development install | signed Debug build succeeded; `devicectl` installed/read back `com.taption.shotguide` version `1.0.0` build `61` and launched it on iPhone 14 Pro | build/install/readback/launch pass; TestFlight-client install and manual touch remain separate |
| `DRVST90401` | iPhone camera graph, cinematic lenses, LUT orientation and resource safeguards | `/private/tmp/DRVST90401-cinematic-r7.xcresult`, `-lut-r3`, `-ruler-r2`, `-sensor-pano-r3`, `-resource-r2`, `-portrait-r1`: each 1/1; diagnostics show every exposed iPhone 14 Pro mode ready across retained sessions | mode-entry/preview and crash-regression pass; spatial modes are hardware-unavailable, long capture/save and cool-state all-mode soak remain separate |
| `UIALL90402` | iPhone full-screen camera controls and centered mode rail | `/private/tmp/UIALL90402-device-r2.xcresult`, 2/2; signed app `1.0.0 (61)` installed/read back/launched | pass: selected English mode title is inside the shutter; time-lapse/slow-motion ruler gestures leave the centered mode rail fixed; manual aesthetic review remains separate |
| `DRVST90401` | iPhone current-checkout cinematic and all-mode traversal | `/private/tmp/DRVST90401-cinematic-ui-r8.xcresult`, 1/1; `/private/tmp/DRVST90401-all-modes-r9.xcresult`, 1/1 | pass: cinematic 1×/3× applied-lens readback and all exposed modes returned ready/idle without crash |
| `UIAUD90301` | iPad mode rail/PiP/Dynamic Type UI audit | `/private/tmp/UIAUD903-final-ui.xcresult`, 4/4; screenshots `/private/tmp/UIAUD903-final-attachments` | pass for inspected UI and semantic tree; actual VoiceOver runtime/read order separate |
| `CAM91BEN01` | iPad exposed-mode traversal and graph idle recovery | `/private/tmp/XCURE90501-ipad-all-modes-r1.xcresult`, 1/1; nine exposed modes all returned ready/idle | pass on current source |
| `DUA831CFG1` | iPad Dual Aspect recording and Photos derivatives | `/private/tmp/XCURE90501-ipad-dual-aspect-save-r1.xcresult`, 1/1 | pass: two role outputs, at least three Photos videos, track/decode, preview restore and zero errors |
| `BTNFIX8311` | iPad ordinary photo shutter and Photos original | `/private/tmp/XCURE90501-ipad-photo-video-save-r1.xcresult`, photo selector 1/1 | pass: native original/data, Photos and preview restore |
| `BTNFIX8311` | iPad ordinary video shutter and MOV/audio/PTS | `/private/tmp/XCURE90501-ipad-photo-video-save-r1.xcresult`, video selector 1/1 | pass: MOV decode, audio/video samples and PTS, Photos and preview restore |
| `GRDMX8311` | iPad overlay shape edit/delete/style/save | `/tmp/GRDCHK9041-overlay-ipad.xcresult`, current Simulator selector pass; combined overlay run `2/2` | simulator gate pass; physical portrait/landscape bounds, burn-in exclusion and iPhone matrix remain |
| `GRDPH8311` | iPad overlay photo fixture/drawing/save/remove/relaunch | `/tmp/GRDCHK9041-overlay-ipad.xcresult`, current Simulator selector pass; combined overlay run `2/2` | simulator gate pass; physical Photos picker source and preview-only capture remain |
| `CAMERR9041` | iPad MultiCam photo policy and background recovery | historical results removed by `CLN904X001` | rerun required |
| `TFREL90410` | build 63 release upload and Internal readback | ASC build `VALID`/`APP_STORE_ELIGIBLE`; group list includes build 63, `57` builds, beta-testers `1` (`INSTALLED`) | historical; build 64 supersedes release artifact |
| `TFREL90411` | build 64 release upload and Internal readback | ASC build `VALID`/`APP_STORE_ELIGIBLE`; group list includes build 64, `58` builds, beta-testers `1` (`INSTALLED`) | historical; build 65 supersedes release artifact |
| `TFREL90412` | build 65 release upload and Internal readback | ASC build `VALID`/`APP_STORE_ELIGIBLE`; group list includes build 65, `59` builds, beta-testers `1` (`INSTALLED`) | pass; ASC UI tester screen and physical install/touch remain separate |
| `TFREL90513` | build 71 release upload and Internal readback | source `main@a16aa07`; ASC/altool `VALID`/`APP_STORE_ELIGIBLE`; group list includes build 71 among `65` builds; beta-testers `1` (`INSTALLED`); browser group/build/tester screens confirmed | pass; tester's installed client remains build 70, so build 71 client install/touch is separate |
| `TFREL90514` | build 72 release upload and Internal readback | source `main@7369932`; ASC/altool `VALID`/`APP_STORE_ELIGIBLE`; group list includes build 72 among `66` builds; beta-testers `1` (`INSTALLED`); browser group/build/tester screens confirmed | pass; tester's installed client remains build 70, so build 72 client install/touch is separate |
| `CAM28IP4K2` | iPad rear format capability probe | historical result and attachments removed by `CLN904X001` | rerun required; prior summary reported standalone rear 4K60 available and rear MultiCam 4K60 unavailable |
| `MODEUP8271` / `MOD29EDGE1` | iPad mode rail drag and time-lapse/slow-motion ruler separation | `/private/tmp/XCURE90501-ipad-mode-gestures-r1.xcresult`, 2/2 | pass on current source; iPhone mode matrix remains separate |
| `UILYT82801` / `GRIDM82801` | responsive layout, selected-pane settings inspector, grid preview geometry | source `main@832a847`; arm64 Simulator Debug build pass | physical iPhone/iPad pane selection, Dynamic Type, crop/rotation and saved-media burn-in 0 readback |
| `OVRBUG8261` | mode-local analysis overlays and denoised focus peaking | source `main@d2b17f9`; arm64 Simulator Debug build pass | physical HDR/RAW focus-edge artifact, preview cost and saved-media overlay 0 readback |
| `RESCAP8271` / `DEVCAP8271` / `SENMEM8271` | iPad resource capability and sensor bootstrap | `/private/tmp/XCURE90501-ipad-resource-sensor-r1.xcresult`, 2/2; `tier=maximum`, buffers 8, cache 796385146 bytes, encoders 2, sensors 6/physical 4, preallocated 1 | pass on current source; cross-device and long-run gates remain separate |
| `UIALL90402` / `LUTRW90404` / `CAM30MIC01` | iPad full-screen UI, LUT orientation and live microphone | `/private/tmp/XCURE90501-ipad-ui-lut-audio-r1.xcresult`, 3/3; retained default/LUT portrait-landscape and centered-shutter screenshots | pass: single top pill, shutter `Photo`, LUT rotation lock and live PCM waveform |
| `PWRPREV829` | iPad idle photo preview thermal baseline | `/private/tmp/IPAD904-next-gates.xcresult`, 1/1; 30-second idle snapshot | baseline pass; integrated duration/thermal governor remains separate |
| `LSTSCR8291` | Simulator video format picker scroll and last-option selection | `/private/tmp/LST904X007-video-format-scroll.xcresult`, 1/1; screenshots exported to `/private/tmp/LST904X007-attachments.eHmkmV` | simulator pass: after swipe, `2160 × 3840 · 9:16` row/checkmark and post-selection value readback; physical iPad last-item touch/readback remains open |
| `ALBSPN8271` | iPad photo-library paging and app/Photos return | source `main@2801a60`: `/private/tmp/ALBSPN90414-tests.xcresult`, app `156/156`; PhotoKit `FileRepresentation` picker transfer and fast video poster implemented | physical 0/1/686/5,000 assets, latency, memory, paging, timeout/retry, limited/denied, offline and PhotosPicker selection/cancel readback |

## Open gates

| ID | Gate | Current evidence | Required next evidence |
| --- | --- | --- | --- |
| `IPH904XCT2` / `XCURE90501` | iPhone/iPad UI Automation authorization and iPhone sensor/save XCTest | iPad approval is complete and r11 entered the test body; iPhone `/private/tmp/XCURE90501-device-r1.xcresult` through `-r3.xcresult` still fail before body on `localNetwork`; r12 compiled the DUSET fix but stopped because the iPad relocked before launch | keep the iPad unlocked and rerun the DUSET selector; connect iPhone by wire, then rerun sensor/whole-mode/LUT/orientation/save matrix |
| `CAMUI90301` | iPhone LUT, orientation, mode rail and shutter interaction | LUT orientation and format-ruler/mode-rail separation passed in `/private/tmp/DRVST90401-lut-r3.xcresult`, `-ruler-r2.xcresult`, and `/private/tmp/UIALL90402-device-r2.xcresult` | manual aesthetic/touch review and remaining saved-media orientation matrix |
| `CAM91BEN01` | iPhone all-mode, AF, lens, quality, thermal/aging | `/private/tmp/DRVST90401-all-modes-r9.xcresult` passed 1/1; cinematic physical 1×/3× and critical-tier protection passed | saved raster/writer validation plus duration, pressure, battery and post-thermal recovery evidence |
| `MIC29ALL03` / `MICLAY9051` | three microphone widgets and orientation-specific left docking | arm64 Simulator build pass; iPhone Simulator `/private/tmp/MICLAY9051-layout-r4.xcresult` 2/2 passes portrait and landscape geometry with three slim, vertically stacked, in-bounds, non-overlapping cards below the top bar | physical iPhone/iPad island/settings/shutter/mode-rail non-overlap and edit gestures |
| `SENMAX8271` | per-sensor front/back video negotiation and MultiCam cost fallback | `main@4eeaf67`; iPad Simulator app build; `DualCameraEngineTests` 20/20; `CameraFeatureModelsTests` 113/113 in `/private/tmp/SENMAX90401-tests-r2.xcresult` | physical activeFormat/frame duration, encoded dimensions/FPS, writer PTS/bitrate, hardware/system cost, thermal and Photos readback |
| `MCOPT82901` | `HW only` and `SW + HW` selection and Metal path | source/package/UI build evidence only | device menu selection, applied mode, preview surface, pressure/thermal/memory readback |
| `ICL903FIX1` / `ICLOUDLOG1` | iCloud Drive log file and sync completion | `/tmp/ICLCHK9041-ipad.xcresult`, exporter status/path focused `2/2`; entitlement pass | device button touch, `ShotGuide/ShotGuideLogs` file existence, ubiquitous state, completion/error events |
| `TFREL90410` | build 63 `ShotGuide Internal` group and tester readback | ASC build `VALID`; REST GET `200`, group list `57` with build 63, beta-testers list `1` (`INSTALLED`) | historical; build 64 supersedes release artifact |
| `TFREL90411` | build 64 `ShotGuide Internal` group and tester readback | ASC build `VALID`; REST GET `200`, group list `58` with build 64, beta-testers list `1` (`INSTALLED`) | ASC UI tester screen readback remains separate |
| `UIAUD90301` | physical VoiceOver runtime/read order | semantic accessibility tree only | VoiceOver enabled runtime focus/order capture |
| `MUL831ORI1` | iPad MultiPhoto four-orientation preview/focus/save matrix | `/private/tmp/XCURE90501-ipad-multiphoto-orientation-r2.xcresult` entered the test body with working automation, then capability-skipped because this iPad does not support the requested rear 3-role graph | run the same matrix on a physical device that exposes three supported rear roles |
| `MULUI90501` / `MULUI90502` / `MULUI90503` / `MPREAR8291` | iPhone rear-three MultiPhoto layout, orientation, capture and save | `/private/tmp/MULUI90502-sim-r1.xcresult` and current `/private/tmp/MPPAU90501-ui-r2.xcresult` geometry/screenshot each `1/1`; 402×874에서 tile `y=116...722`, shutter `minY=737`, gap `15pt`; current signed build 61 install/readback/launch pass; direct physical session `AFFCC218-B2C0-4006-97EB-D70A6D012CFF` kept all three rear sensors live for 143 seconds at 14.58...16.50fps with no dropped/repeated/regressed frames or errors; Device Hub screenshot `/private/tmp/MULUI90502-iphone14pro-devicehub.png` proves the 2+1 canvas fills the requested vertical region | physical touch, orientation, Photos assets and manifest after device automation recovery |
| `LUTRW90404` | Sensor RAW physical capture | capability-based Bayer RAW/DNG source and regression tests pass | supported iPhone에서 DNG capture, Bayer metadata, Photos/file readback and unsupported-camera UI |
| `DUA831CFG1` | independent front/rear and rear/rear output save matrix | current iPad `/private/tmp/XCURE90501-ipad-dual-aspect-save-r1.xcresult` passed 1/1 with two role outputs, at least three Photos videos, valid decode/track and zero Photos failures | verify each pane's saved orientation, mirror, PTS and fallback readback on iPhone portrait and landscape |
| `DUCRP90501` | independent dual crop orientation and saved output | portrait device graph applied 2160×3840 landscape-right left pane and 2160×1216 portrait-upside-down right pane at 30fps | landscape device rotation plus both saved MOV dimensions/orientation readback |
| `STAB3X8281` / `THRPRV8291` | long recording and preview-only thermal/power | MultiPhoto physical session `F3AB0EA6` held three approximately 15fps feeds for 115 seconds with 0 error/failure/crash events, `thermal=nominal`, `memory=normal`, resident memory about 87MB and display deadline/render failure 0; slow-motion idle preview applied 30fps | longer recording phase, pressure, battery and post-pressure recovery evidence |
| `MODROT8311` / `CAM8290D01` / `TLCAL82801` | current orientation logs, cinematic depth/lens and calibration | current iPhone logs and `/private/tmp/DRVST90401-cinematic-r7.xcresult` prove distinct public 1×/3× cinematic devices and LUT orientation stability | saved photo/video orientation plus depth/calibration payload and fallback reason |
| `DALUT82801` / `R3FUS82801` / `TLPAN82801` | dual-aspect LUT and rear-three fusion/telephoto expansion | source paths are implemented through `main@0f43f84`; focused telephoto/image/dual tests 37/37 | iPhone/iPad preview-save color match, physical calibration, three-lens raster/Photos, peak RAM, thermal and fallback provenance readback |

## Release status

- Build 74 from `main@61e2135` archived and uploaded successfully: delivery/build ID `9a76e545-275e-4e38-aa43-7bf38379103c`; altool readback is `BUILD-STATUS: VALID`, `IMPORT-STATUS: VALID`, `APP_STORE_ELIGIBLE`.
- App Store Connect API readback confirms build 74 in `ShotGuide Internal` (`68` builds) and `1` tester in state `INSTALLED`; browser session expired and is waiting for the representative's Touch ID passkey approval before group/tester UI readback.

- Build 73 archive/export/upload completed from commit `99bc683`; archive `/Users/u_mo_c/Library/Developer/Xcode/Archives/2026-09-05/ShotGuide-build73-MCSAV90501.xcarchive`; ASC browser shows `제출 준비 완료` and `90일 후 만료`.
- Build 73 is added to `ShotGuide Internal`; group browser readback shows `67` builds, and tester screen shows `1` internal tester (`axony99@gmail.com`) still installed on build 70.

- Build 72 archive/export/upload and ASC processing are complete: build ID `a939050d-6a0b-4768-838c-271d0df8539c`, `VALID`, `APP_STORE_ELIGIBLE`.
- `ShotGuide Internal` group build list includes build 72 (`66` builds); API and ASC browser show `1` internal tester in state `INSTALLED`, currently on build 70.
- `test.md` is the physical validation ledger; `temp.md` retains `DUSET90501` validation and the device-local UI Automation approval gate `XCURE90501`.
- `TFREL90610` pre-release model gate: `CameraFeatureModelsTests` **128 passed / 0 failed / 0 skipped**, xcodebuild exit 0, `build/validation/TFREL90610-model-r2/results.xcresult`. This confirms the current Dual Aspect, portrait preview rotation, mode geometry, RAW capability, and capture policy contracts on Simulator; physical iPhone capture/render/thermal gates remain separate.
- `TFREL90610` `main@676ba42` Release archive `/Users/u_mo_c/Library/Developer/Xcode/Archives/2026-09-06/ShotGuide-build90610-TFREL90610.xcarchive` contains `1.0.0 (90610)` and passed deep strict code-sign verification. Xcode export/upload completed; ASC build `81ac6547-3af8-478a-b1fc-e2c7e34e99e2` is `VALID`/`APP_STORE_ELIGIBLE`.
- `TFREL90610` `ShotGuide Internal` association returned `204`; ASC REST readback shows the target build in the group (`69` builds) and `1` internal tester (`axony99@gmail.com`) in state `INSTALLED`.
- `TFREL90610` ASC browser readback completed: iOS build list shows `빌드 90610`, status `제출 준비 완료`, and group `ShotGuide Internal`; the group page shows `내부 그룹 · 1명의 테스터 · 69개의 빌드`, with tester `axony99@gmail.com` displayed as `설치됨` on the currently installed build `1.0.0 (74)`. Build 90610 TestFlight-client installation remains a separate gate.

## ALLTMP9061 — superseded queue history (2026-09-06)

The following stale requests were explicitly superseded by ALLTMP9061. This is history preservation, not a new PASS. TFREL90611 is excluded: no TestFlight upload in this batch. DUSET90501 and XCURE90501 remain open.

- `RAWISP9061` [P1, RAWLUT9061 정정] 대표님이 RAW 의미를 ISP 현상 전 Bayer 센서 RAW로 명확화. 원인: root가 ProRAW 지원을 RAW 대체 경로로 넓혀 요구를 잘못 해석했다. 해결: ProRAW fallback/활성화 제거, 실제 Bayer 지원만 capability로 표시, Bayer DNG 원본 저장 재검증. 기존 90602 RAW 저장 PASS는 Bayer 전용 보장의 근거가 아니므로 이 기준으로 완료 판정을 재개한다. 미리보기의 화면 표시용 현상과 저장 원본을 구분한다.

- `DEVINS9067` [P1 실행 승인] 최신 Bayer RAW 수정 포함 소스를 iPhone에 개발 설치. 원인: 최신 수정은 이전 설치본에 포함되지 않았음. 계획: 공용 잠금으로 서명 빌드 → codesign → 연결 기기 설치 → 버전 readback → 정상 실행. 기능 검증 및 TestFlight와 설치 완료를 구분한다.
  - 상태: 최신 소스 Debug 빌드·strict codesign·iPhone 14 Pro 설치 및 `1.0.0 (90605)` readback 완료. 실행은 기기 잠금으로 거절되어 잠금 해제 후 재실행만 남음. RAW 저장 기능 검증은 별도 미완료.

## `DALCHK9061` — [P1, 진단 완료·수정 미승인] Dual Aspect 레이아웃 미반영

- 요청: 20:29 첨부 화면의 세로·가로 미리보기 배치가 변경되지 않은 원인을 확인한다.
- 확인: DAFIX90612는 공통 센서 crop의 가로 중심만 변경했고 독립 센서 배치는 그대로 유지했다(test.md 명시). CameraCaptureController의 secondary driver 유무로 실제 분기가 선택되며 CameraPreview.swift의 독립 분기는 bounds 가로/세로 비교로 반분, 각 pane 내부는 고정 9:16/16:9 aspect-fit 중앙 정렬한다. 첨부의 분리 화면·9:16/16:9 라벨은 독립 센서 경로와 부합한다.
- 한계: 첨부 시각의 신규 iCloud 로그는 아직 없어 실제 bounds와 활성 소스 정책은 직접 readback하지 못했다. 좌우 반분이 선택된 구체적인 bounds 원인은 런타임 확인 필요.
- 해결방안: 공통 센서 crop 수정과 별개로 독립 센서의 요청 배치 계약을 적용하고, 화면 방향 판정에 실제 기기 방향과 preview bounds가 혼동되지 않는지 확인한다. 센서 정책과 저장 crop은 임의 변경하지 않는다.
- 완료 기준: 두 소스 정책에서 세로/가로 실기기 배치·미리보기 영역 readback. 이번 요청은 진단만이며 코드 수정하지 않음.

- `RECFRM9061` [P1 재개] Dual Aspect 요청 반영 재검증·수정. 원인 후보: 설치본과 main 차이 또는 공통 센서 crop 좌표/화면 비율 불일치. 해결: 동일 센서는 한 영상에 세로·가로 crop 가이드 및 가로 바깥 디밍, 독립 센서는 별도 preview. 기존 사용자 참조 이미지/배치 의도 유지.
- 계획: Luna 병렬 작업으로 버튼/배치, Dual Aspect, 오디오 UI를 분리하고 root가 RAW/LUT와 통합 검증 담당. 설치본 버전 숫자만으로 소스 일치 판정하지 않으며 최신 소스 빌드·설치 readback까지 확인.
- 상태: 공통 센서의 9:16은 상단부터 source 높이를 사용하고 16:9는 preview 하단(촬영 버튼 위)에 고정. 가로 바깥 58% 디밍, Metal preview와 저장 crop도 같은 하단 좌표를 사용하며 독립 센서 분할은 유지. 현재 소스 모델 회귀는 r8 127 pass/1 구계약 fail 후 갱신 selector r9 3/3 pass. 물리기기 저장·preview 제어 검증은 계속 대기하며 결과 근거는 test.md.

## `TFREL90611` — [P1, ㄱㄱ 실행 승인] TestFlight 빌드업

- 요청: 현재 clean `main` 소스를 TestFlight에 빌드업한다.
- 원인 분석: `main@dabdc62`의 카메라 UI·파노라마·Apple ProRAW 변경은 iPhone 개발 설치까지만 완료됐고 App Store Connect의 최신 처리 빌드 `90610`에는 포함되지 않았다.
- 해결방안: 동일 커밋에서 build `90611` Release archive/export/upload를 수행하고 App Store Connect 처리 상태를 확인한다. 처리 완료 후 `ShotGuide Internal` 그룹에 추가하며 그룹 내 빌드 목록과 테스터 화면 노출을 API와 브라우저에서 각각 readback한다.
- 완료 기준: 서명/버전/소스 provenance, 업로드 및 `VALID`/`APP_STORE_ELIGIBLE`, Internal 그룹 연결, 그룹 빌드와 테스터 화면 노출, 최종 `main == origin/main` 및 clean. TestFlight 클라이언트 설치·터치는 별도 게이트로 구분한다.


## ALLTMP9061 — 통합 구현 및 검증 (2026-09-06)

- 범위: LUTORI9061/LANDOR9061 잔여 preview 회전, 공통 물리 방향, MultiPhoto GPU LUT/처리본 전용 Photos 저장, 메뉴 popover, Creator 프롬프터, Dual Aspect 전체 영역/crop/order. 캡처 회전은 기존 계약 유지. TestFlight 제외.
- 소스: CameraOrientationResolution.previewRotationDegrees는 전달된 버퍼에서 남은 회전이며 actual connection rotation/mirroring을 차감한다. LUT 변경은 orientation target을 변경하지 않는다. 비동기 segmentation과 MultiPhoto의 이전 epoch 결과를 버린다.
- 모델/실제 CI LUT 변환: `build/validation/ALLTMP9061/models-r6.xcresult` executed 131, passed 131, failed 0, skipped 0, xcodebuild exit 0. 비대칭 모서리 프레임에 LUT 없음/내장/가져온 LUT, target/applied 각도 조합, 양쪽 미러링을 적용하고 캡처 각도 불변을 검증했다. 후속 shared aspect-fill/Panorama 가이드 변경은 별도 재검증 중.
- Simulator UI: `ui-r1.xcresult` 3 passed/1 failed. Creator 가로 프롬프터, 통합 HUD·layout·색상 설정, 해상도 스크롤 선택은 통과. Overlay 실패는 이전 테스트의 절대 좌표 탭에 의한 것으로 식별자 탭으로 교체. `ui-overlay-r2.xcresult`는 실제 삭제·즉시 preview 상태 검증 후 이미 열린 popover를 재탭하는 테스트에서 실패; 조건부 재열기로 수정하고 재실행 중. 이 두 실행 전체를 PASS로 표시하지 않는다.
- 기존 iPhone 14 Pro 개발 빌드 1.0.0 (90612), photo 동일 설정 5회 launch diagnostics: ready [1,4,1,1,1] s, 중앙값 1 s/최악 4 s, thermal serious 5/5. 로그 timestamp 해상도가 1초이므로 millisecond 성능 근거가 아니다. 각 파일은 최신 diagnostics session만 추출했다.
- 실기기 기능/저장·가로 실제 센서 방향·초점·10분 thermal 및 신규 설치 readback은 아직 미완료. `DUSET90501`, `XCURE90501` iPad 게이트 유지. 신규 로그만 완료 근거로 사용한다.

- 최종 모델 재검증: `models-r7.xcresult` passed 131/131, failed 0/skipped 0, exit 0. shared source aspect-fill/crop geometry까지 포함한다.
- Overlay 최종: `ui-r3.xcresult` 해당 selector PASS (91.869 s). Panorama selector는 물리 방향 readback이 portrait에 머물러 실패했고 `ui-pano-r4`에서도 동일; Creator selector와 비교 재현 중.
- iPhone 개발 빌드: CURRENT_PROJECT_VERSION=90613, `device-build-90613.log` TEST BUILD SUCCEEDED, strict/deep codesign 검증 성공. 설치·실행·실기기 기능 판정과 구분한다.
- 기존 90612 장기 thermal 시도는 photo→Creator→Dual Aspect 수동 조작 후 앱 background가 관측되어 동일 설정 10분 비교 근거로 사용하지 않는다. 최초 무선 로그 복사는 socket timeout, 재시도는 성공했다.

- Simulator 방향 최종: 재부팅 후 `ui-orientation-r6.xcresult` executed 2/passed 2/failed 0/skipped 0, exit 0 (Creator 25.343 s, Panorama 22.218 s). 두 가로 방향 readback과 가이드/프롬프터 화면 내부 위치 확인. 앞선 r4/r5는 Simulator 방향 이벤트가 portrait에 정체된 실행으로 보존한다.
- `main@63339bf` push 및 `HEAD...origin/main=0 0`, clean 확인 후 iPhone 14 Pro에 1.0.0 (90613) 설치·app-info readback·실행 완료. app source commits 762b729/00206cc, TestFlight 없음.
- 후보 90613 photo 시작 동일 설정 5회: [1,1,1,1,1] s, 중앙값/최악 1/1 s. thermal nominal 5/5. baseline 90612는 serious 5/5이므로 온도 조건이 다르며 성능 개선이나 발열 개선의 증거로 단정하지 않는다. 원자료 `baseline-summary.json`, `candidate-summary.json`.
- 실기기 `iphone-ui-r1.xcresult`: 2 passed/2 failed/0 skipped. 전체 11모드 timeLapse,slowMotion,cinematic,video,dualCapture,multiPhoto,dualAspect,creator,photo,portrait,pano의 순회·idle 복귀 PASS (78.541 s); MultiPhoto 셔터 복귀 PASS (24.377 s).
- MultiPhoto 최신 세션 DD7B51DD-0A92-4BDE-AE61-E25E84523BF9, take 12C03366-B314-4D69-ABD7-BE5B95ED0904: shotguide-warm intensity=1 preview 변경 readback, 파생본 3개, Photos expected=3/saved=3/failures=0, storage=processedOnly. Pending 디렉터리 기기 readback 0 files로 성공 후 원본 staging 정리 확인. front는 해당 3후면 조합에 포함되지 않아 전면 검증으로 계산하지 않는다. derivative_error_count=1/strategy=unavailable도 기록되어 exact simultaneous/합성 성공으로 확대 해석하지 않는다.
- 신규 방향 로그: 90613, 2026-09-06T13:21:06Z target=90/buffer_applied=90/renderer_remaining=0/epoch=2. MultiPhoto 13:21:47 이후 landscapeLeft에서 3후면 모두 target=0/applied=0/residual=0. 기존 iCloud 로그는 사용하지 않았다.
- 실기기 UI 테스트 정정: DualAspect 실제 영상은 topbar와 겹치지 않으나 outer AX wrapper는 전체 frame을 보고했고, native source Menu는 같은 ID의 숨김(inf/0)·표시 버튼을 동시에 노출했다. screenshot 검증+표시 버튼 선택으로 테스트를 정정했다. LUT/soak은 일반설정이 열린 초기 fixture가 첫 탭을 소비해 목적과 무관한 ControlsExpanded 인자를 제거했다. 앱 production 동작은 변경하지 않았다. 재실행 결과는 아래에 추가한다.

- 큐 완료 정리: MPLUT9061A(진단 및 GPU LUT/Photos 처리본 저장), MPMENU9061(heroPlusThree 메뉴 제외·rearThree 복원), OVRDEL9061(즉시 레이어 제거 및 재실행 보존), HUDMENU901(bounded popover 선택), RESSCR9061(해상도/FPS 스크롤), IPHINS9062(최신 개발 설치)는 temp.md에서 제거했다. 관련 코드·Simulator/실기기 증거는 위에 보존하며 전체 묶음의 잔여 검증은 VALALL9061에서 계속 추적한다.
- `iphone-ui-r3.xcresult`: LUT 방향 selector PASS 45.220 s. Dual Aspect는 숨겨진 메뉴 항목의 hittability 조회에서 XCTest가 실패하여 frame 검사를 먼저 하도록 test-only 정정. `iphone-dual-ui-r4`와 `iphone-focus-matrix`는 iPhone destination unavailable로 테스트 본문 미실행.
- `iphone-soak-600-r2.xcresult`: 1 executed/0 passed/1 failed, requested 600 s, recording 시작 및 30.4/60.7 s foreground heartbeat, 74.4 s에서 recording_stopped_before_deadline. 최종 첨부 E65263C0-065D-475B-ABBF-B78ED93E10A8.png는 앱 전환 화면, 70초 녹화 UI를 표시한다. 이후 CoreDevice unavailable. 발열 때문에 중단됐다고 판정하지 않으며 10분 PASS도 아니다. 재연결 후 해당 세션 최신 diagnostics 회수 필요.

## 2026-09-06 VALALL9061 resumed physical validation

- User approved resuming the disconnected iPhone gate; CoreDevice available and unlocked readback succeeded at 22:43 KST. New LUTTXT9061 / OVRMNU9061 / HUDEDT9061 / DASHBG9061 / MOVTXT9061 requests remain queued separately in temp.md.
- Developer build 90613: `iphone-ui-resume-r1.xcresult` executed 2 tests, Creator settings passed, Dual Aspect native source menu selection failed. The source selector now reuses the existing bounded scroll popover, preserving labels, policy values and handlers. Build 90614 `iphone-ui-resume-r2.xcresult`: **2 passed / 0 failed / 0 skipped**, xcodebuild exit 0 (Dual Aspect shared/independent selection and Creator settings).
- Build 90613 `iphone-focus-resume-r1.xcresult`: **0 passed / 1 failed / 0 skipped**, exit 65. After 20 backWide portrait taps, the next tap produced no newer focus readback. The retained display point (0.8144, 0.3504), 90-degree rotation and device point (0.3504, 0.1856) agree mathematically; this result does not demonstrate a transform mismatch and does not complete the focus gate. Fresh session `ACAD4BE2-4AA3-43C5-A67C-16033C796A46` shows no UI interaction or focus callback after that valid-image-area tap; screen evidence shows no covering HUD/dialog. Frames continue without render failures or stale epochs. The cause of the missing gesture delivery remains unconfirmed; no retries or assertion relaxation were added.
- Recovered previous 74-second soak session `70D3B478-47DB-4F44-BFCF-1F5B7128F177`: first persisted finalization at 22:34:52 precedes scene inactive/background. No upstream stop caller is logged. Post-finalization validation reports unused microphone WAV/video duration mismatch; do not claim that the error caused recording to stop. Staging was preserved; no Photos save is claimed.
- Build 90614 `iphone-soak-resume-600-r1.xcresult`: **0 passed / 1 failed / 0 skipped**. XCTest maintained the requested 600-second recording; fresh session `E3D33437-3AED-415D-8926-EFFFA7A137E0` committed recording at 22:52:37 and began finalizing at 23:02:42. Encoded video ends are 604.931667 s front and 604.915000 s back. Audio ends are 602.202500 s front and 601.282500 s back: **2.729167 s / 3.632500 s short**, exceeding the existing 0.35-second tolerance. Final readback failed; failed staging remains preserved. Photos save and staging cleanup are not passed.
- Soak telemetry: 18,039 front / 18,059 back frames, 36,098 video append attempts, 0 reported append failures, 0 audio append failures, 0 segment transitions. All 154 thermal-bearing samples are serious; resource decisions include 3 dropped_frames_critical and 1 dropped_frames_high. Sustained recording is demonstrated; thermal improvement or drop-free operation is not. The app elapsed counter reports 597.0 seconds, while timestamp and encoded-track evidence exceed 600 seconds; do not use that counter alone as duration proof.
- Fresh evidence: `resume-soak-finishing.jsonl`; no historical iCloud log is used as completion evidence. xcodebuild exited 65; final xcresult summary confirms 0 passed / 1 failed / 0 skipped. Result-bundle assembly reported one unimported Staging directory; the original bundle and staging are preserved. Strict deep codesign validation passed; developer build 1.0.0 (90614) installed successfully, installed-app readback confirmed 90614 and launch succeeded at 23:08 KST. No TestFlight upload.

## CAM906B001 — integrated candidate validation

- Approved scope: direct iPhone developer installation, white MOV black annotations/black MOV white annotations, HD and below behind expandable …, iPad gates retained and no TestFlight. Shared main ownership coordinated with existing audio/focus task.
- CameraUIContractTests: 7 executed / 7 passed / 0 failed / 0 skipped, swift test exit 0; build/validation/CAM906B001/camera-ui-contract.log.
- Developer candidate 90617: app compilation and signing passed in ALLTMP9061/audio-epoch-60-r5; UI runner failed before test execution with automation enabling timeout. This is not audio/focus PASS. Device reported unlocked; local UI Automation response requested once.
- Disk preservation: retained original xcresults, failed takes, finished archives, current Debug products. Removed only duplicate exported iphone-ui-r1/r2 attachments and inactive ShotGuide ArchiveIntermediates after no-handle/no-build checks; completed archives remain available.
- Final Simulator/device functional, LUT performance, 600-second capture, main commit/push/clean and final developer installation gates remain pending.

- Model candidate `models-r1.xcresult`: 135 executed / 133 passed / 2 failed / 0 skipped, exit 65. CameraFeatureModels (131), stop-reject-late-frames and reused processing regression passed. Two MOV tests failed because their expected scan rows missed correctly rendered text; exported white/black frames visually confirmed all three lines and contrast. Corrected only the test scan bands; `mov-r3.xcresult` 2 executed / 2 passed / 0 failed / 0 skipped, exit 0. Audio duration/PCM and background assertions were retained.
- Source review: single native/LUT previews use the same photo viewport and local focus coordinates; LUT inverse projection retains full sensor target rotation. Resolution/ruler disclosure preserves saved low choices, Dual Aspect closes explicitly on selection, pending mode/settings selection stays published, MultiPhoto swaps role order without changing storage identities.
- `ui-r1` did not execute: Xcode build database ran out of disk (exit 73). After confirming no live handles/builds, removed only regenerable ShotGuideCameraKit `.build/artifacts` and `.build/arm64-apple-macosx`; package source/checkouts, Xcode SourcePackages, original xcresults and failed captures were retained. UI retry uses the shared build lock.

- Simulator `ui-r2.xcresult`: 9 executed / 5 passed / 4 failed / 0 skipped, exit 65. Passed all-mode bottom controls, Creator menus, LUT panel, mode drag hit areas and overlay photo edit/save/relaunch/remove. Failures: dual test used the single-camera button ID; native confirmation dialog exposed duplicated parent/child AX buttons; photo representable AX wrapper reported full frame; HUD metric was not hittable. Corrected selectors and actual accessibility/HUD layering; revalidation pending. `ui-r3` compiled no tests because SwiftUI has no accessibilityFrame modifier; removed that attempted modifier and retained the local preview accessibility element.
- LUTCOL9071 follow-up approved in the existing task: preserve saved output processing and align preview LUT working space with recorded color profile. CameraVideoColorProfile reads pixel-buffer attachments through its existing resolver; photo preview retains P3, Metal display explicitly declares SDR P3 or HDR extended-linear P3. Final color regression and real-device confirmation remain pending.

- Final model/color/processing regression `models-r3.xcresult`: **139 executed / 139 passed / 0 failed / 0 skipped**, xcodebuild exit 0. Includes LUT pixel-buffer versus recorded-format color contracts (Rec.709/HLG/PQ, none/built-in/imported), iOS CAMetalLayer display color-space declaration, supported HDR ten-bit selection/fallback, actual SDR LUT derivative export/tags, residual rotation, late-frame rejection and both annotated MOVs.
- `ui-r4`/`models-r2` executed no tests because MTKView.colorspace is unavailable on iOS; changed to its CAMetalLayer.colorspace. `ui-r5` 6 executed / 2 passed / 4 failed / 0 skipped, exit 65: HUD double-tap/inside/outside gestures and MultiPhoto swap/selection passed. Remaining failures traced to empty Simulator dual-format fixture, SwiftUI representable AX wrapper and top-grid popover opening into insufficient space above the top bar. UIKit preview accessibility and downward top-popover placement are corrected; fixture and failed-selector rerun pending.

- `ui-r6` did not execute (Simulator fixture compactMap return type inference); added explicit optional DualCaptureVideoOption return type. `ui-r7`: 4 executed / 2 passed / 2 failed / 0 skipped, exit 65. Dual front/back independent rows and Dual Aspect resolution disclosure/dismissal passed. Overlay edit/draw/undo/redo/save/cancel assertions passed before the offscreen 32×32 menu query failed; native menu requires scrolling.
- `ui-r8`: 2 executed / 0 passed / 2 failed / 0 skipped, exit 65. Photo mode and 3:4 format were correct; UIViewRepresentable AX reported the containing safe-area frame (402×778). The grid test scrolled but its locator depended on the now-offscreen first item; changed to the stable native collection view.
- Photo viewport diagnosis `photo-native-bounds-r9.jsonl`: actual CameraPreviewView bounds **402×536 (3:4)** while its SwiftUI AX proxy reports 402×778. previewLayer uses native bounds. Kept the diagnostic evidence and removed the temporary logger and test-only preview accessibility additions; UI assertions now check photo mode/format, not the invalid AX proxy ratio. This proves Simulator native geometry, not physical photo crop or focus accuracy.

- `ui-r9`: 2 executed / 1 passed / 1 failed / 0 skipped, exit 65. Full overlay vector edit/save/cancel/32×32 selection/relaunch regression passed (146.766 seconds). The only failure was the now-proven-invalid photo AX ratio assertion; native viewport diagnostic above passed independently. Final photo-format/low-resolution selector is rerun after removing temporary diagnostics.
- Developer candidate 90618: Debug build exit 0, deep strict codesign verification passed; install and apps readback confirmed **1.0.0 (90618)**, builtByDeveloper=true on iPhone 14 Pro. Launch success/PID 2417. Evidence under `build/validation/CAM906B001/device-90618/`. The first launch invocation misparsed its application argument as devicectl timeout (exit 64); corrected argument separation and verified actual launch JSON. Candidate uses uncommitted integrated sources; final clean-commit build remains separate.
- Mirroring requested by the representative via the existing task. Live Mac AX/screenshot shows connection timeout because the iPhone is in use and must be physically locked; `build/validation/CAM906B001/mirroring-lock-timeout.png`. No ShotGuide UI or camera frame was available through mirroring. Requested physical lock once; device passcode/UI Automation authorization remains user-operated. Mirroring cannot establish physical capture/color/600-second audio PASS.

### Completed UI requests removed from temp.md

## `OVRDBL9061` — [구현 및 Simulator UI 검증 완료] 오버레이 그리드 편집 중 기존·편집 그리드 이중 표시

- 요청: 오버레이 그리드 편집 화면에서 현재 적용된 그리드와 새로 그리는 그리드가 겹쳐 두 번 표시되는 문제를 수정한다.
- 원인 분석: `ShotGuideCameraView.activeOverlayDocument`는 편집 상태와 무관하게 선택된 저장 문서를 반환하고, `CameraLevelFramingOverlay` 및 모드별 미리보기로 전달된다. 그 위에 `OverlayGridEditorView`가 기존 문서를 initialDocument로 받아 편집 내용을 다시 그린다. 저장된 문서와 편집 중 문서가 동시에 표시될 수 있는 경로가 확인된다.
- 해결방안: 편집 진입 중에는 일반 미리보기의 저장된 사용자 오버레이 그리드 표시를 일시 중지하고 편집기의 작업 문서만 표시한다. 일반·LUT·멀티카메라 경로에 동일하게 적용한다. 취소 시 기존 저장 문서를 복원하고, 저장 시 새 문서만 즉시 다시 그린다. 기존 그리드 데이터는 삭제하지 않으며 수평계 등 별도 가이드는 임의로 제거하지 않는다. OVRMNU9061 및 기존 즉시 다시 그리기 경로와 함께 검증한다.
- 완료 기준: 기존 그리드 수정·새 그리드 작성에서 중복 선이 없고, 이동·삭제·실행 취소 결과가 편집 화면에 한 번만 표시된다. 취소 시 이전 상태, 저장 시 변경 상태가 즉시 반영되며 재진입해도 중복되지 않는다.

## `DUARES9061` — [구현 및 Simulator UI 검증 완료] 전면·후면 해상도 2줄 동시 표시 및 글자 크기 조정

- 요청: 첨부한 Dual Capture 해상도 메뉴를 전면 한 줄·후면 한 줄의 총 2줄로 한 화면에 표시하고, 각 카메라의 해상도를 독립적으로 선택할 수 있게 한다. 텍스트 크기를 조정해 카메라 구분과 해상도 값이 잘리지 않고 읽히게 한다.
- 원인 분석: `CameraControlsView.swift`의 `videoFormatPickerSection(for:)`는 카메라마다 해상도 전체 목록과 FPS 전체 목록을 세로로 나열하므로 양쪽 설정을 동시에 보기 어렵다. 전면·후면 설정값과 `setDualResolution(_:side:)`는 이미 분리되어 있고, 기존 `videoFormatControls`에도 카메라별 행 구성이 있어 이를 재사용할 수 있다.
- 해결방안: 해당 듀얼 포맷 선택 화면에 전면/후면 두 행을 동시에 유지하고 각 행의 해상도 선택기를 독립 연결한다. 기존 FPS 선택 기능도 각 카메라에 맞게 유지한다. 해상도 목록은 기존 화면 제한형 스크롤 팝오버를 재사용한다. 글자 크기·행 간격은 카메라 이름과 해상도·비율 값이 두 행에서 잘리지 않는 수준으로 조정하고, Dynamic Type과 터치 영역을 유지한다. 실제 지원 포맷 제한 및 저장 해상도 처리 정책은 변경하지 않는다.
- 완료 기준: 메뉴 진입 시 전면/후면 두 행 동시 표시, 한쪽 해상도 변경 시 반대쪽 값 유지, 지원 조합의 실제 적용값 readback, 긴 해상도 표기 및 큰 글자 설정에서 잘림 없이 스크롤·선택 가능.

## `DASHBG9061` — [구현 및 Simulator UI 검증 완료] 대시보드 하단 검정 음영 제거

- 요청: 첨부한 대시보드 HUD 하단 GPS 레이더 영역의 넓은 검정 음영을 삭제한다.
- 원인 분석: 대시보드 하단은 `RideMapCard` 및 `CameraHUDMapView.swift`의 지도·레이더 surface로 구성되며 그라데이션 마스크가 적용되어 있다. 검정 영역을 그리는 실제 배경 레이어와 음영을 구분해 확인해야 한다.
- 해결방안: 대시보드 하단의 검정 배경·음영만 제거해 카메라 영상이 보이게 한다. 방향 화살표, GPS 레이더·방위 표시, 주행 수치 및 위젯 위치·크기는 유지한다. 공용 지도·레이더를 사용하는 다른 HUD 스타일에 불필요한 변경을 전파하지 않는다.
- 완료 기준: 하단 검정 음영이 없어지고 영상 위에 기존 HUD 정보가 정상 표시된다. HUDEDT9061 이동·크기 편집 동작과 함께 회귀 확인한다.

## `HUDEDT9061` — [구현 및 Simulator UI 검증 완료] HUD 더블탭 편집·바깥 탭 적용

- 요청: HUD 위젯을 더블탭하면 이동·크기 조정 등의 편집 모드에 진입한다. HUD 위젯 이외의 영역을 탭하면 변경 내용을 적용하고 편집 모드를 종료한다.
- 원인 분석: 현재 `ShotGuideCameraView.swift`는 `isRideHUDEditing`과 GPS HUD 메뉴의 조정 버튼을 통해 편집을 전환하며, HUD의 터치 처리를 편집 중에만 허용하는 경로가 있다. 따라서 비편집 상태의 더블탭 진입과 위젯 바깥 탭 종료를 연결해야 한다.
- 해결방안: 기존 HUD 편집 상태·드래그 이동·핀치 크기 조정·설정 저장을 재사용한다. 비편집 상태에서도 HUD 더블탭을 인식하고, 편집 중 바깥 탭은 현재 위치·크기를 적용한 뒤 편집을 종료한다. 위젯 내부의 이동·크기 조정 제스처는 바깥 탭으로 오인하지 않으며, 종료 탭이 촬영·초점 등 배경 동작까지 동시에 실행하지 않도록 처리한다. 기존 HUD 조정 메뉴는 유지한다.
- 완료 기준: 더블탭 진입 → 이동·크기 조정 → 바깥 탭 적용·종료, 재진입 시 값 유지, 위젯 내부 조작 중 편집 유지 및 배경 제스처 충돌 없음.

## `LUTTXT9061` — [구현 및 Simulator UI 검증 완료] LUT 선택창 제목 삭제

- 요청: 첨부 사진에서 빨간색으로 표시한 큰 `LUT` 제목 텍스트만 삭제한다.
- 원인 분석: `ShotGuide/ShotGuideCameraView.swift`의 LUT 선택창이 `.navigationTitle(cameraUIString("camera.lut.title"))`로 큰 탐색 제목을 표시한다.
- 해결방안: 해당 선택창의 navigation title 지정을 제거한다. 가져오기·완료 버튼, LUT 목록, 강도 조절 및 안내 문구는 유지한다.
- 완료 기준: 선택창 상단에 큰 LUT 제목이 표시되지 않고 가져오기·완료 및 LUT 선택이 정상 동작한다.


- Completion evidence: OVRDBL9061 `ui-r9` edit/cancel/save/relaunch; DUARES9061 `ui-r7` independent rows; HUDEDT9061 `ui-r5` double-tap/inside/outside; DASHBG9061 dashboard-only gradient removal and same HUD regression; LUTTXT9061 `ui-r2` LUT panel regression. Physical camera color/capture/orientation/focus/audio gates remain in temp.md.

## `RESMIN9061` — [구현 및 Simulator UI 검증 완료] HD급 이하 해상도 선택지 숨김

- 요청: HD(720p)급 이하의 낮은 촬영 해상도는 사용자 선택 목록에 표시하지 않는다.
- 원인 분석: 현재 영상 해상도 목록은 실제 카메라 지원 포맷을 `CaptureVideoResolution.sortedUnique`로 정렬해 표시하므로 480×640, 720×1280 같은 저해상도 항목도 노출된다. 단일 카메라·듀얼 전면/후면·Dual Aspect 등 목록 생성 경로가 나뉘어 있어 일관된 필터가 필요하다.
- 해결방안: 영상 해상도 선택 목록에서 HD 1280×720 및 그 이하 등급을 제외한다. 세로 표기 720×1280도 동일하게 처리하고, 640×480/480×640 등도 숨긴다. FHD 1920×1080과 4:3 1440×1080 등 상위 해상도는 실제 지원되는 경우 유지한다. DUARES9061 전면/후면 두 줄 메뉴에도 같은 기준을 적용한다. 내부 센서·분석용 저해상도 포맷은 제거하지 않으며, 저장된 저해상도 설정의 복원 처리와 필터 후 지원 항목이 없는 조합은 구현 전에 확인해 허위 포맷이나 업스케일 fallback 없이 처리한다.
- 완료 기준: 모든 사용자 영상 해상도 선택 경로에서 HD급 이하 항목이 표시되지 않고, 전면/후면 각각 실제 지원되는 상위 해상도를 정상 선택·적용할 수 있다. 기존 사진 해상도 및 내부 preview 처리에 회귀가 없다. ㄱㄱ 승인 후 구현한다.


- RESMIN9061: `ui-r10` 1 executed / 1 passed / 0 failed / 0 skipped, exit 0; Photo 3:4 format and single-video hidden-HD disclosure/selection/dismissal. Dual rows and Dual Aspect use `ui-r7` PASS. Low-resolution saved values remain selectable.

### Physical measurement limits and final handoff

- LUT attempts on 90618: first app-data copy failed with CoreDevice 7000/POSIX 60 while the diagnostics log was growing; stopping the test app allowed the same 7.4 MB file to copy successfully (`lut-stopped-copy.jsonl`). The second attempt therefore used identical 12-second previews, then process termination before readback.
- `lut-runs-r2`: live physical drag gestures changed photo mode during none-1 (6 mode changes), builtin-1 (4), and none-2 (4). Stopped the automatic relaunch loop (exit 143) to avoid interfering with those device interactions. These are **not** five comparable performance runs. `lut-summary-r2.json` retains raw per-segment timings; the imported-photo segment was nominal with 2 heartbeat samples, input-to-completion median 14.885 ms / worst 29.94 ms and sampled GPU median 1.52 ms / worst 1.62 ms. This short segment cannot establish performance improvement or saved-color parity; no speculative optimization was applied.
- Asked for a five-minute unlocked, untouched device window separately from Mirroring's locked-device requirement. Camera capture, 600-second audio/Photos, physical focus, ProRAW and orientation/Creator/Dual Aspect gates remain pending; no tolerances were weakened and previous failed recordings were preserved.
- Final clean-commit artifact/readback location: `build/validation/CAM906B001/device-90619/`. Its `source-commit.txt`, `source-diff-stat.txt`, `build.log`, `codesign.log`, `build-number.txt`, `install.json`, `readback.json`, and `launch.json` are the authoritative completion evidence when present. The directory reference alone is not a PASS. No TestFlight distribution in this batch.

- Final `main@edeb23a` developer readback: clean-source build 90619, strict codesign, iPhone 14 Pro install, `1.0.0 (90619)` app readback, foreground launch PID 2572 and process readback all passed; `device-90619/final-summary.json`. `main...origin/main = 0/0`, tracked worktree clean at this checkpoint.
- iPhone Mirroring on build 90619: ShotGuide camera screen, top bar and LUT picker rendered; the large LUT title was absent and `ShotGuide Warm` showed selected. The live preview and a 5-second Dual Aspect recent result were completely black, confirming the Mirroring camera limitation; this is UI-only evidence and does not pass LUT color, camera capture, Photos save, audio, focus or orientation gates. The test item remains preserved.

## OVRSHAPE71 / BOTLOW9071 / XCTSWP9071 — 2026-09-07

- OVRSHAPE71: 기존 `OverlayVectorPath` 형식에 닫힌 4점 사각형과 닫힌 32점 타원을 추가했다. 자유선·직선·베지어·기존 슬롯 저장 형식은 유지하고 세로 도구막대는 가로 스크롤로 노출한다.
- BOTLOW9071: 공통 하단 컨트롤 오프셋을 22pt에서 56pt로 내려 촬영 rail을 Simulator 안전영역 하단 3pt 안쪽에 배치했다. 앨범·모드·촬영·전환 버튼의 같은 중심선과 hit target을 유지한다.
- `camera-ui-contract-r2.log`: CameraUIContractTests **7 executed / 7 passed / 0 failed / 0 skipped**, exit 0.
- `ui-r11.xcresult`: iPhone 17 Pro Simulator에서 최하단 배치, 앨범·촬영·전환 버튼 시작 모드 스와이프, 사각형·원형 생성/닫힘/undo/redo/저장/재실행 복원/선택/삭제를 **3 executed / 3 passed / 0 failed / 0 skipped**, xcodebuild exit 0으로 확인했다. 스크린샷과 manifest는 `ui-r11-attachments/`에 보존했다.
- `iphone-transition-90620-r1.xcresult`: iPhone 14 Pro용 build·codesign·XCTest Runner 실행 후 automation mode 활성화가 timeout됐다. xcresult는 runner error **0 passed / 1 failed / 0 skipped**, xcodebuild exit 65이며 선택한 `testModeTransitionSupersedesLifecycleRestartOnRealDevice` 본문은 0건 실행이다. `XCURE90501` 및 `XCTSWP9071`은 완료 처리하지 않는다.
- 최종 main 커밋의 build 90620 서명·설치·readback·실행 근거는 `build/validation/CAM906B001/device-90620/`에 보존한다. 각 결과 파일과 `source-commit.txt`가 일치할 때만 설치 완료 근거로 사용한다.
- build 90620 1차 확인: clean-source `00c3065`, `BUILD SUCCEEDED`, strict codesign exit 0, iPhone 14 Pro 설치 성공, 개발 빌드 `ShotGuide 1.0.0 (90620)` readback, foreground launch 및 PID 2678 process readback을 확인했다. 최종 문서 커밋도 같은 번호로 다시 빌드·설치해 `device-90620/source-commit.txt`와 원격 main을 일치시킨다.


## CAMSHIP971 / SENMENU971 / SENUPR0971 / VIEWMAX971 / COLMATCH71 / UIENGL0971 — 2026-09-07

- 인터뷰 확정: 선택 비율과 저장 구도를 보존하는 최대 내접 미리보기, 사진 FPS 숨김, 센서 Rotation Auto/0/90/180/270을 미리보기와 저장 사진·영상에 함께 적용. 세로 기준은 사용자가 알려준 파란 물체 위·노란 물체 아래이며 실제 기기 관찰 검증과 구분한다.
- 구현: 센서 타일별 Resolution/FPS/Rotation 메뉴, HD 이하 … 펼치기, 기존 공용·설정 중복 선택 제거, 센서별 회전 및 MultiPhoto 해상도 저장. 전면 Dual Aspect role 매핑과 Time-lapse 이미 회전된 입력의 writer 잔여 회전을 보정했다. 메뉴는 실제 pane 위치를 따르고 전체 미리보기 구도를 추가 크롭하지 않는다.
- 색상/복구: MultiPhoto texture 입력의 실제 색공간을 사용하고 출력 P3 경로를 맞췄다. 녹화 시작 당시 Photos 저장 의도를 보존하고 지연 Dual Aspect 저장 저널 및 중단 종료 후 preview 복구를 연결했다. 카메라 권한 거부에서 Open Settings 진입을 제공한다.
- `build/validation/CAMSHIP971/models-r3.xcresult`: XCTest **141 실행 / 141 성공 / 0 실패 / 0 건너뜀**, xcodebuild exit **0**. 기존 LUT SDR/HLG/PQ 동일 프레임, 비대칭 방향, MOV 검정/흰 영상, 새 Time-lapse 회전·미러 조합 및 모델 회귀 포함.
- 초기 빌드 r1~r4/models-r1에서 Swift 타입/반환 오류를 수정했다. r3 공용 DerivedData 삭제와 겹친 I/O 오류는 다른 작업과 조율해 repo 내부 `build/validation/CAMSHIP971/DerivedData`로 분리했다. models-r2의 139/140 결과는 구도 최대화 요구 이전 aspect-fill 기대를 aspect-fit으로 갱신 후 models-r3에서 해소했다.
- UI-r1은 경고창 영어화 전 테스트 helper와 Simulator host resource warning 영향으로 중단(exit 73). 최종 xcresult 5건/1 성공/4 실패이며 완주 결과로 사용하지 않는다. Simulator UI 데모는 실제 하드웨어 리소스 판정을 하지 않도록 `.unavailable`을 사용하며 실제 iPhone 보호 로직은 유지한다.
- 실기기 보류: 모든 모드/센서 × 세로·양쪽 가로 × LUT 세 종류의 실제 파랑/노랑 방향과 저장 색상·구도, 센서 교환 후 물리 초점, 동일 온도 5회 성능, 600초 오디오/동기/Photos, ProRAW/Creator/Dual Aspect 잔여 항목은 실제 성공 근거 전까지 temp.md에 남긴다. iPad DUSET90501·XCURE90501 보존, TestFlight 제외.

- UI 회귀: ui-r4는 9 실행/6 성공/3 실패(exit 65), ui-r5는 3 실행/2 성공/1 실패(exit 65)였다. 센서 교환 후 레이아웃 갱신 대기, 실제 좌표 터치 검증, Dual Aspect 메뉴를 waveform/하단 컨트롤 위에 배치해 원인을 수정했다. ui-r6은 Dual Aspect 양쪽 메뉴 및 Rotation 실제 터치 **1 실행/1 성공/0 실패/0 건너뜀, exit 0**. 이전 실패 근거도 보존한다.
- `iphone-r1.xcresult`: iPhone 14 Pro 서명 빌드 후 Xcode preflight가 `Unlock ... iPhone to Continue`로 대기했다. 공유 잠금을 해제해 Simulator 검사를 계속하기 위해 중단했으며 exit **73**, xcresult runner **0 성공/1 실패/0 건너뜀**, 테스트 본문 **0건**이다. 잠금 해제 전 실기기 XCTest 성공으로 판정하지 않는다.
- 최종 Simulator 회귀: `ui-r7.xcresult`는 센서 메뉴·HD 이하 펼치기·센서별 Rotation·MultiPhoto 교환·Dual Aspect 양쪽 메뉴·최하단 컨트롤·오버레이 편집·모드 전환·출력 비율을 **9 실행/9 성공/0 실패/0 건너뜀**, xcodebuild exit **0**으로 확인했다.
- 최종 모델·처리 회귀: Time-lapse가 실제 video-data 연결의 회전·미러 값을 읽은 뒤 writer 잔여 회전을 계산하도록 순서를 수정했다. 중단된 일반 영상도 안정 복사본과 Photos 저장 journal로 재시도한다. `models-r4.xcresult`는 **141 실행/141 성공/0 실패/0 건너뜀**, xcodebuild exit **0**이다.
- `REL907TF01`: 통합 source `main@a927ecf`로 `ShotGuide 1.0.0 (90701)` Release archive를 만들었다. archive `/Users/u_mo_c/Library/Developer/Xcode/Archives/2026-09-07/ShotGuide-build90701-REL907TF01.xcarchive`는 build 번호와 deep strict code signature를 통과했고, Xcode upload/export는 `Upload succeeded` / `EXPORT SUCCEEDED`다. MapLibre/OpenCV dSYM 경고는 남았지만 앱 upload는 성공했다.
- App Store Connect API build `b2dc5d80-291e-4d1c-9cd0-b6e232af426b`는 `VALID`; `ShotGuide Internal` 연결 POST는 **204**였다. API readback은 그룹 **71 builds / 1 tester**, 브라우저는 build `1.0.0 (90701)`을 `테스트 중`으로 표시하고 테스터 화면도 `설치됨 1.0.0 (90701)`로 갱신했다.
- iPhone 14 Pro TestFlight에서 build 90701 설치 버튼을 실행하고 “열기” 전환을 확인했다. `devicectl` 설치 readback은 `ShotGuide 1.0.0 (90701)`, TestFlight 실행 후 앱 process PID **3880**이다. 첫 실행은 Photos 접근 선택 화면까지 진입했으며 개인정보 권한은 임의 승인하지 않았다.
- `iphone-r2.xcresult`: 잠금 해제 후 재시도했지만 UI runner가 ScreenSharingKit 인증 승인 오류로 초기화되지 못했다. **0 성공/1 runner 실패/0 건너뜀**, test body **0건**, xcodebuild exit **65**다. XCTest 뒤 Xcode host app을 제거하고 TestFlight build 90701을 다시 설치해 최종 기기 상태를 복원했다.

## DASPCT9071 / PVCTL9071A — 2026-09-07

- Dual Aspect 독립 센서 화면은 선택된 위·아래 순서에 맞춰 두 영상의 실제 content frame을 중앙 경계에 밀착했다. 각 센서 설정 버튼은 pane의 검정 여백이 아닌 해당 영상 우하단 44pt 영역을 따른다. 보조 센서 준비 전에도 독립 센서 구성이 공용 센서 crop으로 되돌아가지 않도록 source policy를 레이아웃 기준으로 사용한다.
- Multi Photo는 각 타일의 위치/센서 이름, 촬영 선택, 센서 설정을 한 개의 컴팩트 컨트롤 행으로 묶었다. 위쪽 두 타일은 하단 여백, 아래 큰 타일은 좌상단 영역에 놓고 상태 오버레이는 터치를 가로채지 않는다. 사진 모드 메뉴에는 FPS를 숨기며 Resolution·Rotation 하위 선택을 실제 탭으로 확인했다.
- 현재 소스 Simulator XCTest: `ui-daspct-r3.xcresult` **1 실행 / 1 성공 / 0 실패 / 0 건너뜀**, exit **0**. `ui-dual-regression.xcresult` **2 실행 / 2 성공 / 0 실패 / 0 건너뜀**, exit **0**. `ui-r6.xcresult`의 Multi Photo 메뉴 검증은 **1 실행 / 1 성공 / 0 실패 / 0 건너뜀**, exit **0**이다. 통합 전 범위 `ui-final-f1.xcresult`도 **6 실행 / 6 성공 / 0 실패 / 0 건너뜀**, exit **0**이었다.
- `REL907TF02` fresh release-candidate regression: `build/validation/REL907TF02/models-r1.xcresult`는 LUT preview/save 색상·Multi Photo LUT·Dual Aspect layout 모델을 **8 실행 / 8 성공 / 0 실패 / 0 건너뜀**, xcodebuild exit **0**으로 확인했다. `ui-r1.xcresult`는 센서별 메뉴·Resolution/FPS/Rotation·HD 이하 More·Dual Aspect·Multi Photo 위치/센서 선택·LUT picker를 **12 실행 / 12 성공 / 0 실패 / 0 건너뜀**, exit **0**으로 확인했다.
- 모델 XCTest는 Simulator test host 주입 단계의 `testmanagerd` XPC `Operation not permitted`로 테스트 본문이 실행되지 않았다. 일반 앱 실행과 UI XCTest는 정상이며 이 결과를 모델 테스트 성공으로 판정하지 않는다.
- 실기기 잔여 확인: 실제 센서 선택 후 영상·라벨 일치, 촬영 포함 토글, 센서 교환 후 초점 좌표, 세로·양쪽 가로, 저장 사진의 LUT·HDR 색상 및 구도 일치. Simulator에는 물리 MultiCam 센서 capability가 없어 대표님 수동 검증 대상으로 남긴다.


## ALLRUN9072 — 통합 구현·검증 진행 (2026-09-07)

- 확정 범위: Multi Camera 모드 통합/5개 레이아웃, 모든 물리 센서 및 동일 입력 공유, 화면별 회전·저장 포맷, 해상도 우선 최대 FPS, HW only 위 LUT preview, 하단 곡면 여백. 이전 Dual Capture/Dual Aspect 저장값과 내부 엔진 ID는 유지한다.
- 회귀에서 확인한 제품 결함: PiP popover 상단 잘림(화살표 방향 고정), HUD 지도에 가려진 센서 메뉴/프롬프터 터치, 안전 영역 밖 3pt 하단 배치, 실제 센서와 다른 front-slot mirror 가정, main pane 우선순위가 빠진 포맷 캐시, 큐에 남은 종료 직전 오디오 거부. 해당 경로를 수정했다.
- 공유 센서 source는 두 crop의 픽셀 용량을 함께 만족하도록 선택한다. 저장 출력은 실제 source보다 업스케일하지 않으며 독립 FPS를 적용한다. 0.35초 오디오 허용 오차를 유지하고 무음 삽입을 추가하지 않았다.
- 중간 실패 근거: models-r4 203 실행/200 성공/3 실패, models-r6 206 실행/205 성공/1 실패; ui-r1 14 실행/7 성공/7 실패, ui-r2 16 실행/10 성공/6 실패, 각각 exit65. 빌드 실패 r1/r2/r3/r5 및 진단 context 예외 r7도 삭제하지 않는다. 실행 중 또는 재시작 뒤 일부 테스트 성공을 전체 PASS로 판정하지 않는다.
- 테스트 정비: 승인된 영어 메뉴 기대값, 명시적인 그리드 초기화, 프롬프터 더블탭 편집을 반영했다. merge-r1 단계 진단은 production merge 전 오디오 fixture 삽입에서 -12780을 확인했다. 임시 AVURLAsset에서 track만 보관하던 fixture를 asset 수명 보존 방식으로 수정하고 임시 진단 wrapper/추측성 크기·export 변경은 제거했다.
- 실기기 대기(완료 처리 제외): 모든 센서의 세로/양쪽 가로 방향, LUT 세 종류·강도·해제 및 저장 색상, 초점/노출 공유, 저장 구도·최대 포맷, ProRAW DNG·리뷰, 동일 조건 5회 성능 중앙값/최악값, 600초 오디오 길이/동기/Photos, Creator 프롬프터, iPad DUSET90501/XCURE90501.
- 최종 자동 검증 및 배포 판정은 아래에 기록한다. 근거: `build/validation/ALLRUN9072/`.

- `models-r8.xcresult`: **206 실행 / 206 성공 / 0 실패 / 0 건너뜀**, xcodebuild **exit 0**. 동일/상이 포맷 병합 원본 테스트, 실제 AVAssetWriter 세 가지, shared source crop/최대 포맷/cache main pane, 출력 12/24 FPS, 방향·LUT·RAW 리뷰 모델 포함. 마지막 merge fixture 원인은 track의 원본 AVURLAsset 수명이며, production merger·오디오 허용 오차는 변경하지 않았다.

- UI 최종 보완: HUD 지도보다 센서 메뉴 host를 위에 배치했고, CreatorPromptLayout의 편집/비편집 구조 분기를 단일 content 구조로 바꿔 UITextView와 first responder를 보존했다. r4에서 프롬프터 더블탭·키보드 입력/숨김·전체 폭·모드 이동이 통과했다. PiP 비율 재계산으로 이동한 메뉴는 고정 좌표가 아닌 논리 pane ID와 실제 선택 센서 이름으로 판정한다.

- `ui-r3.xcresult`: 16 실행/12 성공/4 실패/0 건너뜀, exit65. `ui-r4.xcresult`: 6 실행/5 성공/1 실패/0 건너뜀, exit65. r4에서 Creator 키보드·레이아웃, 오버레이 사진 50%/저장/복원/제거, 센서 교환, 통합 레이아웃이 통과했고 마지막 도형 그리드 해제의 한국어 `끔` 기대값만 남아 영어 `Off`로 갱신했다. r5에서 이 도형 회귀와 화면별 회전·통합 레이아웃을 최종 확인한다.

- 큐 정리: `DAMAX9071A`의 중복 초안은 `DULMAX9072`에 통합했다. 구현된 요청도 실기기 확인 기준이 남아 있으면 temp.md에서 삭제하지 않는다. `DUSET90501`·`XCURE90501` 및 실패 촬영 원본은 보존한다.

### ALLRUN9072 final automated validation — 2026-09-07

- Models: models-r8.xcresult, executed 206 / passed 206 / failed 0 / skipped 0, exit 0.
- UI: all 16 selected unique regression cases have passing latest observations. ui-r3: 16/12/4/0, exit 65; ui-r4: 6/5/1/0, exit 65; final ui-r5: 3/3/0/0, exit 0. Failed cases were corrected and rerun; intermediate suites are not reported as wholly passing.
- Final rerun covers five unified layouts/shared sensor menus, complete overlay document edit/save/restore/remove, and independent pane rotation. Creator keyboard/input and photo-overlay persistence passed ui-r4.
- Evidence: build/validation/ALLRUN9072/{models-r8,ui-r3,ui-r4,ui-r5}.xcresult and corresponding summary JSON/exit logs.
- Simulator results do not establish physical sensor capability, color, orientation, focus, saved framing, ProRAW DNG, 5-run performance or 600-second audio/Photos acceptance. The 0.35-second tolerance remains unchanged; no silence insertion. Physical and iPad gates remain in temp.md.

## ALLRUN9072 TestFlight 90703 readback — 2026-09-07 KST

- Source: c3eeed68751e12a8491f3d7ccf13b0880e6e331f, pushed main before archive.
- Signed archive: ShotGuide 1.0.0 (90703), com.taption.shotguide. Archive, strict/deep codesign, export/upload each exit 0.
- ASC build: 1600dbb4-ccb7-44f7-9b9d-8adf50b7fd97, VALID / READY_FOR_BETA_TESTING.
- ShotGuide Internal association HTTP 204; API 73 builds including 90703, one tester.
- Browser group /groups/6a07ae25-4122-4f8d-b215-16874a39683b/builds visibly shows 1.0.0 (90703), 테스트 중, iOS.
- Browser group tester page visibly shows one tester and installed 1.0.0 (90702), iPhone 14 Pro and one other device. This is not evidence of 90703 TestFlight-client installation or launch.
- Group URL: https://appstoreconnect.apple.com/teams/229c124e-7477-462c-b3f0-3180eb81ff25/apps/6804921457/testflight/groups/6a07ae25-4122-4f8d-b215-16874a39683b
- Known MapLibre/OpenCV missing dSYM warnings are retained in upload.log; upload and ASC processing succeeded.
- Removed only this run's unused 8.5 GiB DerivedData after no active build/lock/open files. xcresults, logs, release archive, export/distribution evidence and failed recordings retained.
- Physical sensor/crop/color/focus/max-format/ProRAW, five-run performance, 600-second audio/sync/Photos and iPad gates remain in temp.md.

## PHLUT9071A — Photo LUT orientation and blocked controls, 2026-09-07

- iCloud evidence: ShotGuideLogs-20260907-194642.jsonl, build 90702, session 1C0864FB-DB71-4A53-81F2-3B30E3C6112E. Source checked against current main; this is not a new 90703 device trace. Relevant events preserved under build/validation/PHLUT9071A/.
- Rotation: Photo LUT selected portrait 90 degrees while video-data target/buffer/residual were 0/0/0. The sensor registry has no preview layer; its layer-preview compensation angle must not be used for pixels. Single-camera pixel-buffer connection and target now use the capture angle for automatic horizon rotation. Explicit rotation/lock and residual subtraction/mirroring remain intact.
- Blocked controls: an earlier creator-to-photo transition was cancelled by background/stop. The lifecycle generation changed, so the cancelled startup defer could not clear busy. Later ready frames still reported busy=true; received mode gestures were perpetually deferred. Stop/suspend now release only transition-owned busy state, preserving capture/finalization busy ownership. Initial LUT GPU resource warnings recovered and were not a persistent GPU hang.
- Regression harness: Simulator demo startup now waits for pending shutdown, matching the real startup path. The first regression exposed a coordinator race in that harness; it was corrected without bypassing the assertion.
- XCTest models-r1: executed 4 / passed 3 / failed 1 / skipped 0, exit 65. Final models-r2: executed 4 / passed 4 / failed 0 / skipped 0, exit 0. Final ui-r1: executed 1 / passed 1 / failed 0 / skipped 0, exit 0.
- Model coverage: immediate transition stop and background cancellation, restart, LUT selection, zoom and mode acceptance; actual service angle selection with nil/0/90/180/270 overrides and locked orientation; residual transforms, mirrored buffers, asymmetric LUT pixels and focus mapping. Controller lifecycle test runs with -ShotGuideCameraDemo in generated xctestrun TestTargets.CommandLineArguments; without that argument it explicitly skips. No production test hook added.
- UI coverage: warm LUT and identity, home/resume, capture idle, 1x/2x selected state, Photo/Portrait mode readback. Simulator UI does not validate physical sensor pixels or actual lens switching.
- Device follow-up: verify Photo LUT on/off with blue object above/yellow below, portrait/both landscapes, manual rotation, focus and saved photo; background during mode transition then mode/zoom taps. Separate Photos permission failures in the log remain outside this defect. No new TestFlight upload or device installation was performed for this fix.
## PHLUT9071A iPhone developer install — 2026-09-07

- Source `main@a2c4c2046454a0c18e4abe20f600c991f784e3c1` built successfully for iPhone 14 Pro as `ShotGuide 1.0.0 (90704)`.
- Deep/strict code-sign verification, CoreDevice install, installed-app readback and launch all exited 0.
- Device readback: `com.taption.shotguide`, build `90704`, `builtByDeveloper=true`; launched app PID `7097` and controls extension PID `7088`.
- Evidence: `build/validation/PHLUT9071A/device-90704/`. This proves developer installation and launch only; physical LUT orientation, zoom touch, mode switching and saved-photo comparison still require on-device interaction.

## MENPOS0908 — stacked sensor menu placement (2026-09-08)
- Top stacked preview: bottom-right; lower preview: top-right, 4 pt inside visible bounds. MultiCam menu overlay uses the same safe-area extent as its UIKit preview. PiP and overlapping crop menu collision handling are preserved.
- Layout popover opens below its trigger. No capture, format, color, or recording behavior changed.
- Simulator UI r1: executed 2, passed 2, failed 0, skipped 0, exit 0. r2: executed 2, passed 2, failed 0, skipped 0, exit 0; includes five layout selections, downward option positions, and top/bottom menu containment. Results: build/validation/MENPOS0908/ui-r1.xcresult and ui-r2.xcresult. Demo frames do not establish physical camera rendering correctness.
- Delivery: main 3c6ddca pushed; final signed device build exit 0, codesign verification passed, iPhone developer install and launch succeeded. Installed 1.0.0 (90801); evidence: build/validation/MENPOS0908/{device-build-final.log,install.json,apps.json,launch.json}. Physical preview alignment/touch remains user confirmation, not simulator PASS.

## MPHRES0908 — Multi Photo intermediate output resolutions (2026-09-08)
- Native-only resolution menus omitted intermediate output sizes. Added aspect-preserving 1280/1920/2560 long-edge sizes bounded by native dimensions; native maxima remain. Sensor format aspect is preserved (4:3 or 16:9 depending on active format).
- Capture chooses a native size at least as large as the requested output, then ImageIO creates the smaller JPEG/HEIF with orientation and metadata preserved. Native-size output remains byte-identical; no upscale/RAW re-encoding. Existing hardware cost fallback remains and actual output dimensions are recorded. Encoding failure preserves captured data and records an adjustment/error.
- Final model-r4 xcresult: executed 2, passed 2, failed 0, skipped 0, exit 0. Covers native/intermediate list, JPEG+HEIF encoded dimensions, orientation 6, native byte preservation and no upscaling. Earlier model-r1/r2 compile failures were test import errors, corrected in r3/r4.
- Device r1/r2 menu test failed because it expected 4:3 IDs; device actually offered 1280x720,1920x1080,2560x1440,4224x2376. Test updated to verify actual aspect-preserving supported values rather than forcing a ratio. Evidence retained under build/validation/MPHRES0908.
- Final iPhone 14 Pro UI device-r3: executed 1, passed 1, failed 0, skipped 0, exit 0. HD/FHD/2560/native max visible, HD selection readback, photo FPS hidden. This is menu verification; resized file correctness is covered by synthetic JPEG/HEIF processing tests, not a physical photo capture claim.
- Delivery: source main 1862e5b pushed. Normal signed Debug build exit 0 and codesign deep/strict exit 0, developer installation and launch succeeded; installed version 1.0.0 (90801) read back. TestFlight not uploaded. final-build.log/install.json/final-launch.json/final-apps.json retained.

## GPSPOP0908 — GPS HUD popover opens downward
- Changed only GPS HUD popover arrowEdge to top, matching Layout dropdown. Focused simulator UI test checks first GPS option below trigger: executed1/passed1/failed0/skipped0, exit0 (ui-r2.xcresult). Device Debug build and strict codesign passed.
- Existing HUD double-tap fixture regression failed before opening this menu: executed1/passed0/failed1/skipped0, exit65 (ui-r1.xcresult). Tracked HUDREG0908 for separate investigation; not counted as pass. Evidence: build/validation/GPSPOP0908.


## ALLNEW0908 — integrated implementation and validation (2026-09-08)

- Implementation: preview-only persisted Custom geometry and editing for Multi Camera/Multi Photo; Full View and Landscape Source with explicit file/image pixel readback; composition generation invalidation/recovery; bounded filmstrip controls; photo More…; timelapse Interval; Creator keyboard/settings; real-time aperture; six app-defined portrait lighting looks with shared mask/color ordering; panorama accepted-frame accounting and rejection of single-frame fallback. Layout/GPS positions remain; capture bar and zoom move down 6 pt. See docs/development-validation.md for contracts.
- Simulator models-final-2: total 222, passed 220, failed 0, skipped 2, exit 0. Final delivery rerun additionally includes preview/save depth-mask pixel comparison. Full View tests inspect actual encoded output dimensions, asymmetric content and black bars; Landscape Source checks the actual bounded native crop. Older failures retained: prior crop expectation and an incorrect fixture expected size were corrected to the approved Full View/native-pixel contracts.
- Simulator UI initial suite: total 6, passed 5, failed 1, skipped 0, exit 65. Passing: five unified layouts and shared sensor selection, timelapse Interval, Creator keyboard dismissal, downward GPS menu, HUD double-tap editing. Custom fixture initially lacked MultiPhoto demo input and later used a dynamic firstMatch that changed targets after z-order updates; fixed to resolve a stable pane ID. Final custom-ui-final: total 1, passed 1, failed 0, skipped 0, exit 0; drag, pinch, Done, relaunch, restored geometry, preset return. This closes HUDREG0908. Demo UI is not physical sensor/color evidence.
- iPhone 14 Pro (iOS 26.6.1) device.xcresult: total 4, passed 3, failed 1, skipped 0, exit 65. Passed short Video capture validation, MultiPhoto busy-to-idle capture recovery, and short Cinematic recording. Cinematic test intentionally skips Photos save; MultiPhoto recovery alone is not a saved-file-count claim. Resolution menu test used the old More… text rather than the stable accessibility ID; corrected and rerun separately. Initial device lock was resolved before testing.
- Scope limits: actual Creator/portrait LUT color matching, all sensor orientations and focus after Custom movement, physical same-sensor policy crops/rotation, f-value response quality, portrait mask quality, and panorama sweep/stitch quality remain physical acceptance checks. 600-second recording/audio sync, five-run thermal/performance comparison and iPad DUSET90501/XCURE90501 remain pending, excluded from this delivery. No TestFlight upload.
- All xcresult bundles, original failure logs and screenshots retained under build/validation/ALLNEW0908.
- Final models-delivery.xcresult: total 223 / passed 221 / failed 0 / skipped 2, exit 0. Includes shared portrait depth-mask pixel comparison after all production edits. Two environment-dependent tests explicitly skipped; not counted as passes.
- Final physical device-menu-final.xcresult: total 1 / passed 1 / failed 0 / skipped 0, exit 0. Verifies HD under More…, FHD/intermediate/native maximum choices, HD selected readback and restoring the prior resolution. Combined final selected physical checks: four distinct tests passed, zero outstanding failures; initial failed bundle preserved separately.

### ALLNEW0908 developer delivery
- Source main ca8c2ec9dd92508e3a440160428b04e6bbda31a2 pushed before final Debug build; final-build.exit=0, strict/deep codesign exit 0.
- iPhone 14 Pro developer install exit 0; installed-app readback com.taption.shotguide, 1.0.0 (90802), builtByDeveloper=true. Normal launch with no test arguments succeeded, PID 11431. Evidence: build/validation/ALLNEW0908/{install-source.txt,final-build.log,codesign.log,built-app.json,install.json,apps.json,launch.json}.
- Delivery record is a documentation-only follow-up commit; installed executable source remains ca8c2ec. TestFlight not uploaded. Simulator model skips are physical 4K60 capability and a lifecycle test requiring a separate demo-host argument; neither is reported as passed in this run.
- Failed captures, logs, xcresult and validation media preserved. Shared DerivedData retained because it is used by the common build/test workflow; no unrelated files or user Trash removed.

## BOTUI0908A — remove overlapping composition card and lower capture bar
- The bottom-right Live composition card was an additional MultiPhoto software-composition preview, not a fourth physical sensor. Removed its visual overlay and dead card view; composition generation, capture/save and diagnostic state remain unchanged. Custom Layout control remains available.
- Lowered the complete capture/album/mode/flip bar and zoom group by another 8 pt (+14 relative to shared metric, previously +6), preserving relative button positions and touch sizes. Version 1.0.0 (90803).
- Validation: device build and installation evidence in build/validation/BOTUI0908A. This small visual change does not add new XCTest claims; final layout perception on device remains user confirmation.
- Device build exit 0, strict/deep codesign exit 0, developer install exit 0; installed 1.0.0 (90803) read back and normal launch succeeded. No TestFlight upload.

## MCROT0908A — Multi Camera turns when recording starts
- Actual 90803 session CB7FE2AE-EBB2-4C19-B84F-7DE13E3F8719: preview target/buffer/residual 90/0/90 at seq38/40 changed to 0/0/0 at seq87/88 after recording orientation application. Physical orientation stayed portrait. Rebuilt graph cleared pane overrides; startup did not restore persisted pane rotation, while recording preparation did.
- Fix: restore the controller's same orientation contract during MultiCam startup/readiness after graph reconstruction, before accepting preview frames. Existing manual/Auto settings and capture rotation behavior are preserved; stale lifecycle/cancellation checks remain.
- iPhone 14 Pro device.xcresult: total1/passed1/failed0/skipped0, exit0. Short dual recording and waveform/finalization regression passed. New 90804 session AFFC29CB-1044-4065-8353-22549FDD5E96: both panes target/buffer/residual 0/0/0 before and after recording start, independently checked from device log. This proves angle continuity for persisted manual settings, not all possible scene orientations or image quality.
- Evidence and runnable log comparison: build/validation/MCROT0908A/{camera-latest.jsonl,camera-after.jsonl,check_rotation.py,rotation-check.txt,device.xcresult,device-summary.json,device.exit}. No TestFlight.
- Delivery: source 460ed6a pushed, final device build and strict codesign passed; iPhone installed 1.0.0 (90804) read back, normal launch succeeded. install.json/apps.json/launch.json preserved. Documentation-only follow-up commit does not change installed source.

## CUSPOS0908 — Custom Layout control below preview
- Moved the shared Custom Layout menu to the lower-right empty space above camera flip: bottom padding 180→72 pt. Retains existing horizontal margin, label, touch area and Custom editing/storage behavior. No camera pipeline changes.
- Version 1.0.0 (90805); build/install evidence retained in build/validation/CUSPOS0908. This position-only change does not introduce new XCTest claims.
- Device build, strict codesign, install and normal launch succeeded; installed 1.0.0 (90805) read back. On-device visual spacing remains user confirmation.
- Follow-up geometry review identified possible flip touch-target overlap at 72 pt. Final bottom margin is 104 pt (76 pt lower than original), preserving clearance; supersedes interim 90805 placement. Final version 90806.
- Final 90806 device build, strict codesign, install, installed-version readback and normal launch passed; final-*.log/json retained.

## THMPRE0908 — thermal preview workload
- Evidence: prior 90803 physical log (MCROT0908A/camera-latest.jsonl), 220 serious-state LUT samples: GPU median1.19ms/worst2.22ms, CPU encode median0.12ms/worst0.49ms, policy cap15fps, input-to-completion median64.08ms/worst125.76ms. This is not a controlled before/after benchmark. Current fresh log transfer failed with CoreDevice socket timeout; partial before.jsonl is not used as evidence.
- Removed continued generation of the invisible MultiPhoto supplementary composition preview. Sensor previews and captured composition stay active.
- LUT drawable now uses an aspect-preserving pixel budget before rendering: fair1440px/30fps, serious960px/24fps, critical720px/10fps; nominal full display resolution/30fps, low-power1280px/20fps. Export dimensions unchanged. Analysis and segmentation work per second do not increase; critical resource protection and backpressure remain. Reduced display pixel count is the quality tradeoff.
- Regression checks cadence thresholds, drawable aspect ratio and hot pixel-per-second budget. Actual sustained thermal smoothness and battery/temperature comparison require physical measurement; no claim of matching Apple's private camera pipeline or zero thermal slowdown.
- Evidence: build/validation/THMPRE0908.
- Analysis (zebra/focus) overlay also uses the same bounded drawable. Full sensor-buffer copying remains a known cost shared with other consumers; not changed without separate capture-consumer validation.
- Initial model test failed because an older assertion still required fair cadence20fps; updated to the new30fps target. Final models-final.xcresult: total1/passed1/failed0/skipped0, exit0. No sustained thermal performance PASS inferred from this model test.
- Developer delivery: build and strict codesign passed; iPhone installed 1.0.0 (90807) read back. First normal launch was denied because device is locked; launch.json/log retain the failure. Launch confirmation pending unlock.

## APPREF0908 — app refactor, bounded preview and storage recovery (2026-09-08)
- Main source changes: extracted preview cadence/drawable policy; bounded sensor-owned buffer allocations and per-pane GPU submission; generation-owned Photo/Burst/MultiPhoto completion; throwing guide-library updates; idempotent locked-capture import; durable LUT-video Photos retry and native-photo duplicate retry prevention.
- Preserved UI/layout, external package APIs, existing settings/output policy and audio tolerances. MultiPhoto processed-only composition is intentional and was not changed by the storage audit.
- Final simulator model/processing/recorder suite: `build/validation/APPREF0908/final-models.xcresult`, **230 executed / 228 passed / 0 failed / 2 skipped**, exit **0**. Includes saturated pool rejection/release recovery, invalid guide JSON preservation, locked import retry/conflict preservation and partial LUT-video journal recovery. These do not prove physical Photos authorization-failure recovery or thermal performance.
- Earlier pre-integration suite retained at `models.xcresult`: 225 / 223 / 0 / 2, exit 0. Final result above supersedes it for the integrated source.
- Remaining physical gates: warm-device sustained preview measurements, Photos denial/disk-full then foreground retry asset counts, physical capture/rotation and long recording. Preserve existing long-run/iPad queue.
- Initial UI run `ui.xcresult`: 2 executed / 0 passed / 2 failed / 0 skipped, exit 65. Test assumptions were stale: simulator has no physical photo output (`No camera is available`), and removed LUT identifier `shotguide-warm` was still expected. Updated the test to assert failure cleanup on simulator / successful capture on device, and use installed `shotguide-teal_punch`. Original failing evidence is preserved.
- `ui-final.xcresult`: 2 executed / 1 passed / 1 failed / 0 skipped, exit 65. LUT/zoom/mode/background regression passed with the current LUT. Recovery test reached its expected simulator capture failure but selected the first alert action (Save Diagnostics), which opened diagnostics instead of dismissing the error.

- `ui-recovery.xcresult`: 1 / 0 / 1 / 0, exit 65. Exported UI hierarchy confirms the error is the `ShotGuide` alert with `Save Diagnostics` and `OK`; test now explicitly dismisses `OK`. No production behavior was changed to satisfy these UI failures.
- Final recovery UI `ui-confirmed.xcresult`: **1 executed / 1 passed / 0 failed / 0 skipped**, exit **0**. Real capture failure in simulator followed by explicit error dismissal and sensor 90° readback succeeds. LUT/zoom/mode/background test separately passed in `ui-final.xcresult`. Physical successful-capture variant remains distinct.
- Delivery source `9c8d858bc3710c90788ce743608654e7709154f5`: main pushed and remote equality checked. Signed Debug build **1.0.0 (90808)** built with exit 0; `codesign --verify --deep --strict` succeeded. `install.json` and `launch.json` outcome `success`; `apps.json` readback confirms `com.taption.shotguide`, 90808, builtByDeveloper=true. Evidence in `build/validation/APPREF0908/`. This is developer installation, not TestFlight.
- First physical UI `device-ui.xcresult`: 1 / 0 / 1 / 0, exit 65. XCTest log computed shutter hit point `{-1,-1}`; device diagnostics show no capture request and a recent-media presentation instead. Updated test to fix portrait orientation and tap the shutter's center coordinate. Failure does not establish a camera capture failure; retained device log and attachments document the automation hit-test failure.
- Final physical UI `device-ui-confirmed.xcresult`: **1 executed / 1 passed / 0 failed / 0 skipped**, exit **0** on connected iPhone 14 Pro. Actual photo completion readback and subsequent sensor 90° selection/readback passed. `-ShotGuideUITestSkipPhotoSave` isolates capture/rotation, so this test does not close Photos saved-count recovery gates.
- Final cleanup/readback run `device-ui-restored.xcresult`: **1 / 1 / 0 / 0**, exit **0**. Repeated real photo/90° check, restored Auto through the sensor menu and asserted its readback. `final-launch.json` success confirms normal app launch after XCTest teardown. Later commits modify only tests/evidence; app implementation remains the installed 90808 source from `9c8d858`.

## TMPRUN0908 — entire pending queue, short validation (2026-09-08)
- User approved all temp.md work, then explicitly deferred 600-second recording and repeated thermal/performance measurements. These remain pending; no TestFlight requested for this batch.
- Consolidated 57 queue headings into current verification groups, preserving all request IDs and latest policy (Full View/Landscape Source, preview-only Custom, sensor menus). Superseded Auto-only and common-settings drafts are historical, not new implementation work. Original text and ID inventory: `build/validation/TMPRUN0908/temp-before.md`, `request-ids.txt`.
- Simulator menu suite `menus.xcresult`: **6 executed / 6 passed / 0 failed / 0 skipped**, exit **0**. Custom edit/restore, time-lapse interval, Creator menus, GPS downward menu, photo FPS hiding/rotation, overlay document persistence passed.
- Storage audit: current pending-journal tests do not exercise PHPhotoLibrary denial→authorization recovery or disk-full writes. Keep those physical gates open. No new storage defect confirmed. Existing 90808 capture/rotation physical PASS remains separate from saved-asset recovery.
- Current fixes: LUT/analysis/Dual Aspect callbacks reject removed driver generations, including queued histogram/scope publication. MultiPhoto processing uses lifecycle plus task identity: old work continues durable saving but cannot change current progress/result/busy state; pending-job recovery rechecks ownership after suspension. Existing processing task reference is cleared by task identity independently of presentation lifetime.
- Final model/processing suite `models.xcresult`: **232 executed / 230 passed / 0 failed / 2 skipped**, exit **0**. Includes actual queued A→B analysis callback regression and MultiPhoto ownership regression. This does not close physical background-save or color-quality gates.
- First physical short suite `device-short.xcresult`: **2 executed / 1 passed / 1 failed / 0 skipped**, exit **65**. Maximum photo selection passed. Shared-sensor recording readback completed: 3840×2160, measured 30 FPS, 4.233333 seconds, two output roles, decode valid, Photos video count 3, no save errors, preview restored. Reentry automation failed before mode movement because the offscreen Photo button (x=442.3 on a 393pt screen) throws during `isHittable`. Mode-rail helper now checks frame containment before querying hitability, then uses its existing swipe path. Original evidence retained; reentry remains pending until retry.
- `device-reentry.xcresult`: **1 / 0 / 1 / 0**, exit **65**, same XCTest hitability exception before mode movement. The application accessibility frame includes offscreen children, so app-frame containment was insufficient. Restrict the target to the mode rail's actual frame and use its center coordinate for visible enabled buttons; offscreen targets follow the existing drag path. No production UI change.
- Final shared-sensor physical regression `device-reentry-confirmed.xcresult`: **1 executed / 1 passed / 0 failed / 0 skipped**, exit **0**. Recording, two-role file validation/decoding, Photos saving, preview restore, Photo transition and Multi Camera reentry with both sensor menus passed. Does not claim all-sensor orientation/thermal/background-save quality.
- `device-proraw.xcresult`: **1 / 0 / 1 / 0**, exit **65**. Native Apple ProRAW, nonzero RAW dimensions, both Photos save flags and errorCount=0 passed; review lookup restricted to `otherElements` failed. Current-session 90809 log records `sensor_raw_review_ready`, 4032×3024, Core Image RAW rendering. Broaden the accessibility query to any element and retain review hierarchy/screenshot on retry; actual review UI remains unconfirmed until then.
- `device-proraw-review` aborted on host disk exhaustion (`no space left on device` while writing the exit record; orchestration exit 73). No final XCTest verdict is claimed. No xcodebuild/swift-frontend process was active. Removed unused simulator XCBuildData and SourcePackages cache after open-file checks (SourcePackages under shared lock); retained logs, xcresults, failed captures and device DerivedData. Free space recovered to 3.7 GiB before retry.
- Final ProRAW review retry is blocked in destination preflight: `Unlock iPhone to Continue`; no test body or PASS claimed. Prior native ProRAW capture/save readback and renderer-ready event remain valid but do not establish visible review. Device unlock is requested; long recording/performance remain separately deferred.
- Delivery source `411d424cc76386d6a23290b6f6dcc3a5838b7169` pushed to main before final signed build. `final-build.exit=0`; strict/deep codesign succeeded. `install.json` success and `apps.json` readback confirm iPhone 14 Pro developer build **1.0.0 (90809)**, builtByDeveloper=true. `launch.json` failed / exit 1 specifically because iOS returned `Locked`; normal launch is pending unlock, not PASS.
- ProRAW final retry was cancelled during locked-device preflight (command exit 73); no executed test count is claimed for that attempt. Final verified unique physical checks are maximum photo selection and shared-sensor recording/Photos/reentry. Earlier ProRAW native capture/save passed its assertions, but visible review remains pending. No TestFlight or long recording/performance run performed.
- All requested code/evidence changes are committed; delivery record is a documentation-only follow-up. Installed executable is built from the source commit above. Original failed runs, partial disk-full result, device logs and test captures are preserved.

## CUSPOS0909 — Custom Layout button position
- Moved the shared Multi Photo/Multi Camera Custom Layout menu 48pt down by reducing bottom padding from 104pt to 56pt. Trailing margin, hit area and menu actions are unchanged.
- `swiftc -frontend -parse ShotGuide/ShotGuideCameraView.swift` and `git diff --check` passed. No app build or device installation was performed for this position-only change.

## MPHFIX0909 — MultiPhoto focus, resolution and menus
- MPHAF0909A: ordinary tap focus now prefers continuousAutoFocus; explicit lock retains one-shot convergence then lock. Existing preview_focus_started logs include the actual continuous-auto-focus flag.
- MPHRES0909: tile labels use current per-role menu resolution and display orientation, not the previous capture result. The common format header says Per Sensor; actual saved-dimension metadata is preserved.
- MPHZOOM909: hide the common zoom strip only in MultiPhoto.
- MPHMENU909: recreate sensor menu anchors after preset-layout changes; decorative tile stroke does not hit-test and control row is above overlays. Actual report is not yet reproduced on the disconnected iPhone.
- Direct log copy failed because iPhone 14 Pro is unavailable. Latest available iCloud export is 2026-09-08 11:09:33 KST, build 90801; preserved at build/validation/MPHFIX0909/icloud-latest.jsonl. This is older than installed 90809 and is not current-session proof.
- Initial simulator `menus.xcresult`: 1 executed / 0 passed / 1 failed / 0 skipped, exit 65. The new test omitted the existing MultiPhoto demo capability flag and launched Photo fallback; hierarchy confirms Photo selected, so no layout interaction was tested. Added the established ShotGuideUITestMultiPhotoReliability launch flag for retry.
- `menus-confirmed.xcresult`: 1 executed / 0 passed / 1 failed / 0 skipped, exit 65. Grid layout selected successfully; test incorrectly expected a Done sheet button, while the actual gear toggles the expanded controls panel. Updated assertion to the existing expandedPanel ID and closed it via the gear before sensor-menu interaction.
- `menus-final.xcresult`: 1 / 0 / 1 / 0, exit 65. Grid gear and sensor menu passed. At verticalFilmstrip, the indexed XCTest element changed identity after popup presentation: the log tapped backUltraWide but subsequently queried backWide.rotation. Capture the sensor identifier before presenting the popup; this failure is not evidence that the tapped menu failed to open.

- `menus-stable.xcresult`: 1 executed / 0 passed / 1 failed / 0 skipped, exit 65. With a stable sensor identifier, verticalFilmstrip still failed. Failure hierarchy shows Multi Camera selected immediately after tapping the bottom Ultra Wide menu: the sensor control overlapped the common mode rail. Clamp bottom tile controls to the existing sensorPreviewMenuMaximumY boundary, preserving the preview itself.
- Final `menus-inset.xcresult`: **1 executed / 1 passed / 0 failed / 0 skipped**, exit **0**. Simulator tested grid2x2, verticalFilmstrip, horizontalFilmstrip, carousel and rearThree: global settings opens, one visible sensor Rotation submenu opens/selects Auto, and the shared zoom strip is absent after each layout change. This is demo UI coverage, not physical AF or captured-file resolution proof.
- Final device discovery still reports iPhone 14 Pro unavailable. No new developer installation or current iPhone log retrieval completed in this run. Physical autofocus and per-sensor saved-resolution checks remain pending; existing logs/results are retained.

## MCFIX0909A — Multi Camera freeze / LUT / color audit
- MCFRZ0909A / MCLUT0909A: recording replaced the sensor delegates with a delegate whose previewDriver was nil when LUT was off at recording start. SW+HW passthrough and later LUT enablement could therefore receive no frames despite the controller enabling the drivers. Keep both driver references on recording delegates; CameraSensorDriver's existing live enabled flag still returns before buffer copying when disabled. Recording-start diagnostic now uses the full preview policy (including SW+HW), not only LUT presence.
- MCCOL0909A: CameraSensorDriver copies propagate color attachments. MultiCam LUT and Dual Aspect renderers both use tagged video color contracts with Display P3 SDR display targets. Prior logs show Rec.709 SDR frames and successful LUT render submission/completion; this does not establish HDR as the current reported color cause. No speculative gamma/contrast/color-space change was applied.
- iPhone 14 Pro remains unavailable in CoreDevice. Latest available iCloud export is build 90801, 2026-09-08 11:09:33 KST, older than installed 90809; relevant events preserved in build/validation/MCFIX0909A/available-cloud-events.jsonl. Current-phone freeze/color/LUT readback and installation remain pending.
- Final simulator processing XCTest `build/validation/MCFIX0909A/processing.xcresult`: **4 executed / 4 passed / 0 failed / 0 skipped**, xcodebuild exit **0**. Covers retained consumer disable/enable delivery, HW-only LUT renderer selection, synthetic LUT preview/save pixel agreement and asymmetric-frame residual rotation. These checks do not prove live iPhone recording or visual color parity; physical recording delegate continuity and current color report remain open.

## RESOUT0910 — selected versus saved resolution audit
- Normal DualAspect export writes each selected raster: final simulator `build/validation/RESOUT0910/output.xcresult` **4 executed / 4 passed / 0 failed / 0 skipped**, exit **0**. Includes actual two-file export/readback, photo output sizing and exact photo/video setting persistence. This is not all-mode physical capture proof.
- Confirmed shared DualAspect deferred-save defect at audit time: CameraCaptureController's prioritizeDurableSave/deferPhotoLibrarySave branch saved only the source URL, skipped DualAspectVideoProcessor, and PendingDualCapturePhotoSave had no source framing/output-resolution processing plan. The follow-up implementation is recorded under CAM0909B01; current iPhone reproduction remains unestablished.
- Follow-up implementation: persist the recording-start DualAspect configuration, rotation timeline, LUT selection and output storage policy with a staged durable source; foreground retry renders the selected vertical/horizontal outputs before Photos save. The source is not uploaded as if it were the selected processed output.

### RESOUT0910 mode coverage (source audit, not physical PASS)
| Mode | Resolution path / remaining defect |
| --- | --- |
| Photo | Requested dimensions feed native photo selection/maxPhotoDimensions; crop reduces pixels; RAW remains native. |
| Portrait | Depth-capable format fallback may reduce dimensions while the menu still retains the broader capability selection. Needs depth-specific applied-resolution reconciliation. |
| Multi Photo | Per-role requested sizes feed JPEG/HEIF resize; unsupported persisted overrides can be dropped by the service without reconciling the UI. Composition uses a separate global target, not each sensor's target. RAW remains native. |
| Video | Requested format is selected when supported; nearest-format fallback does not reconcile the resolution menu. |
| Cinematic | Cinematic format fallback may change raster; controller reconciles FPS/zoom but not resolution. |
| Slow Motion | High-FPS format selection can change raster; FPS is reconciled, resolution is not. |
| Time Lapse | Writer uses active sample dimensions; inherits video format fallback without requested/applied resolution reconciliation. |
| Panorama | Menu's photoResolution is ignored by preferredPanoramaFormat; final JPEG size derives from stitched canvas. Needs a truthful panorama output-size policy/menu. |
| Spatial Video | First spatial-capable format is selected without requested resolution filtering. Needs capability-scoped requested-format selection. |
| Spatial Photo | Explicitly unsupported, not a capture PASS. |
| Multi Camera PiP/Split/Speaker | Per-side requested/applied configuration reaches writer. Existing physical ALLRUN0908 logs show 1920x1080 / 2160x1216 requested-applied writer sizes matching across five runs. Unsupported format fallback is explicit; not current phone proof. |
| Creator | Uses the same MultiCam per-side negotiation/writer path. |
| Portrait/Landscape on Top | Normal selected-output export passes actual-file test; deferred shared-source save skips output processing (confirmed defect above). |
- No production code edits were made in this audit turn; the later CAM0909B01 source patch is separate. Current iPhone output/readback remains unverified; no claim that every mode's actual device output was verified.
- MultiCam recorder actual-file test `RESOUT0910/multicam.xcresult`: **1 executed / 1 passed / 0 failed / 0 skipped**, exit **0**; selected 80x60 output and no-upscale 160x120 source limit verified. Combined focused runs: 5 executed / 5 passed / 0 failed / 0 skipped. Deferred-save and capability-fallback defects are not covered as passing by these normal-path tests.

## DEVINS0910 — iPhone development install 90810

- Current dirty main based on ff5e8c156991563407dccc84f95d2989d049e7ae; source provenance retained in build/validation/DEVINS0910/source-head.txt and source.patch. No commit/push performed for this install.
- Debug signed build 1.0.0 (90810): xcodebuild exit 0; codesign --verify --deep --strict exit 0.
- Connected iPhone 14 Pro: devicectl install exit 0; installed app readback com.taption.shotguide, version 1.0.0, bundleVersion 90810, builtByDeveloper true; launch exit 0, PID 14910. JSON/log evidence: build/validation/DEVINS0910/.
- Includes implemented MultiPhoto menu/AF/labels and MultiCam preview delivery fixes. At that install point RESOUT0910 audited resolution defects remained unimplemented; CAM0909B01 is the later uncommitted follow-up. Install and process launch do not establish touch/render or real capture validation. No TestFlight upload.
## CODEVIEW0910 — 다방면 코드리뷰

- 안정성/성능 리뷰: MultiCam preview driver 연결, 초점·회전·LUT 동시성에서 추가 확정 결함 없음. `git diff --check` 통과.
- UI/저장 리뷰: MultiPhoto 하단 컨트롤의 고정 높이 회귀 가능성(P1)과 UI 테스트의 실기기 의존성(P2)을 기록. MultiPhoto 해상도 fallback 표시는 후속 수정으로 반영됨.
- `RESOUT0910`의 deferred DualAspect, Panorama 최대 픽셀, Spatial Video 포맷 선택은 `CAM0909B01`에서 구현됐고, 실기기 출력·재진입 readback은 temp.md에 유지.
## MPFIX0909A — MultiPhoto selected resolution and preview color

- Fixed capability enumeration using all eligible MultiCam formats, requested-aspect/native-size selection, and warmed capture graph invalidation when the selected resolution needs a different format. Unsupported persisted selections are reconciled; composition uses its reference sensor's resolution.
- Preview now receives sensor photo dimensions for fitted content/grid/focus geometry. CIImage imports the original pixel buffer with its color attachments and applies the display orientation once; HDR-only tone mapping and existing LUT SDR output remain.
- Focused simulator XCTest: **6 executed / 6 passed / 0 failed / 0 skipped**, exit **0**. Evidence: `build/validation/MPFIX0909A/processing.xcresult`, `processing.log`, `processing.exit`. Covers encoded JPEG/HEIC dimensions and EXIF, no upscale, photo size lists, asymmetric tagged pixel positions/color, and LUT saved-derivative comparison.
- Physical capture test added to select 1920×1440 then 2560×1920 and compare actual Photos asset dimensions. Initial invocation used the model scheme, which excludes UI tests (exit 70); rerun uses ShotGuideUITests. Device outcome is recorded separately below. Synthetic pixels do not prove physical preview/photo visual equivalence.
- iPhone 14 Pro XCTest: **2 executed / 2 passed / 0 failed / 0 skipped**, exit **0** (`device-r2.xcresult`, `device-r2.log`, `device-r2.exit`, `device-summary.json`). The selected 1920×1440 and 2560×1920 both matched actual Photos asset readback; five layouts retained settings/sensor menu interaction. Test configuration is named Simulator Smoke, but xcresult device platform is iOS and model is iPhone 14 Pro, with no demo argument on device. Physical visual color/field-of-view equivalence across all sensors remains pending.
- Current source was installed by the device test run; normal launch without test arguments succeeded afterward (devicectl exit 0, PID 17173, `launch.json`). No commit/push or TestFlight upload in this repair run.

## TFREL0909A — TestFlight Internal 90901

- Source main `2e995be744766e9ac1925606b51f37dae77db3ac` pushed and clean before archive. Existing focused regression: 6 simulator and 2 iPhone tests passed; Luna xHigh review found no confirmed high-severity regression after checking sequential budget fallback.
- Release `1.0.0 (90901)` archive, strict/deep codesign and export/upload all exit **0**. Archive: `/Users/u_mo_c/Library/Developer/Xcode/Archives/2026-09-09/ShotGuide-build90901-TFREL0909A.xcarchive`. Existing MapLibre/OpenCV missing dSYM warnings retained in upload.log.
- ASC build `267c73db-bdfb-4ddf-bcc7-5b5e297c44e0`: **VALID / READY_FOR_BETA_TESTING**. ShotGuide Internal association POST **204**; API readback **74 builds**, including 90901, **1 tester**.
- Browser group page showed **1.0.0 (90901), 테스트 중**; tester page showed one internal tester with installed **90703**. 90901 TestFlight-client installation was not performed. All-sensor physical visual color comparison remains in temp.md.
- Evidence preserved in `build/validation/TFREL0909A/`; archive, prior xcresults, logs and shared DerivedData retained. No unrelated files deleted. Delivery documentation is a separate follow-up commit; binary source remains 2e995be.

## MCCOL0910A — Multi Camera preview/photo color contract

- Cause: video profile HDR output was selected for live preview while still-photo LUT processing uses SDR Display-P3.
- Fix: profile-driven preview now uses the same tagged-input, Display-P3 SDR output contract as still-photo rendering; LUT filtering remains enabled.
- Validation: `build/validation/MCCOL0910A.log` — simulator build succeeded. Physical preview/capture color comparison remains an iPhone gate.

## 2026-09-09 CAM0909B01 — RESOUT implementation and verification

- Current worktree contains an uncommitted five-file source patch: deferred DualAspect processing plans are journaled with a staged source and retried before Photos save; Panorama applies an aspect-preserving selected-pixel ceiling without upscaling; Spatial Video selects a requested-resolution capability format and restores its mode resolution memory.
- Focused Simulator XCTest after the applied-fallback correction: **2 executed / 2 passed / 0 failed / 0 skipped**, exit **0**. Evidence: `build/validation/CAM0909B01/unit-r2.xcresult`; the earlier `unit.xcresult` is retained. It covers the pending DualAspect plan journal round-trip and the existing Panorama processing regression; the app source compiled as part of the run.
- Post-change iPhone test attempt built the source and UI runner, then CoreDevice/Xcode preflight required unlocking the iPhone. The run was canceled safely: the retained result bundle reports **0 product tests executed**, **0 passed**, **1 runner cancellation/error**, **0 skipped**; this is not a physical-device PASS. Evidence: `build/validation/CAM0909B01/physical-after-fix.xcresult`, `physical-after-fix.log`.
- No commit, push or new TestFlight upload was made after the existing 90901 delivery. TestFlight 90901 therefore does not contain this uncommitted patch. Physical output/re-entry, all-sensor framing/color, ProRAW, iPad, and the user-deferred long/thermal gates remain open.

## 2026-09-10 MCLOG0910A — MultiCam preview buffer starvation fix and TestFlight 90902

- Latest iCloud export `build/validation/MCLOG0910A/icloud-latest-20260910-103854.jsonl` was read from `iCloud.com.taption.shotguide`. The relevant 90901 iPhone 14 Pro session `74531F14-744A-4310-B866-3D489DA4B060` recorded `camera_preview_buffer_copy_failed` **1,752** times, while the preview LUT input/render age grew to about **9–12 seconds**. At graph setup the resource plan reported `preferred_buffered_frames=6`, but the dual-camera pools reported `maximum=3;preallocated=1`; command-buffer and drawable errors stayed at zero, and the recording writer later completed its samples. This identifies preview pool starvation, not graph start or writer failure.
- Minimal source fix: `CameraSensorDriver.prepareBufferPool` default maximum increased to **6**; `CameraCaptureController` bounds MultiCam resource pools to **4–8** based on the device plan. The `HW only` default and explicit `SW + HW` selection contract were not changed.
- Regression `build/validation/MCLOG0910A/pool-tests-r2.xcresult`: **3 executed / 3 passed / 0 failed / 0 skipped**, xcodebuild exit **0**. It covers the new five-frame MultiCam software-preview retention case plus existing pool recovery and consumer re-enable cases.
- Source commit `8011c2224a2eecd8c34262e501292698aeefd57b` was pushed to `origin/main`; worktree is clean. Archive `/Users/u_mo_c/Library/Developer/Xcode/Archives/2026-09-10/ShotGuide-build90902-MCLOG0910A.xcarchive` is 1.0.0 (90902), deep/strict code-sign verification passed, and export/upload exit **0**. Existing MapLibre/OpenCV missing dSYM upload warnings remain in `build/validation/MCLOG0910A/export-upload.log`.
- ASC API readback `build/validation/MCLOG0910A/asc-readback-90902.json` reports build `19620731-89bd-4c1b-810b-2c852fbd7ecc` as **VALID / APP_STORE_ELIGIBLE / READY_FOR_BETA_TESTING**. `ShotGuide Internal` contains **75** builds including 90902; its API tester readback reports **1** tester in `INSTALLED` state. Browser group/build/tester screen readback is still open because the Chrome ASC session requires Apple re-authentication; no password or OTP was recorded.
- Connected-device check at delivery time: the iPhone 14 Pro is `unavailable` in `xcrun devicectl list devices`. Therefore 90902 TestFlight-client installation, launch, preview touch/render, current-build iCloud readback, and physical preview continuity are not claimed. The prior locked-device attempt also executed zero product tests. Long recording, five-run performance, sustained thermal, and iPad checks remain user-deferred/open.

## 2026-09-10 MCHDR0910B — MultiCam preview/save HDR color mismatch fix
- User-provided comparison shows the software MultiCam preview washed out versus the saved image; both attachments are sRGB screenshots, so the visual evidence identifies the symptom but not the source HDR metadata.
- Latest iCloud 90901 session `74531F14-744A-4310-B866-3D489DA4B060` reports `hdr_requested=false` and `hdr_applied=false`, while `lut_preview_heartbeat` contains 14 Rec.2020/HLG inputs and 50 Rec.709 inputs. The source `LUTCameraPreviewView` imported pixel buffers without the HDR-to-SDR option before rendering to its SDR Display-P3 drawable; `MultiPhotoPreview` already used the correct tagged-input tone-map path.
- Minimal source fix: MultiCam `LUTCameraPreviewView` now uses `MultiPhotoPreview.previewImage(from:colorProfile:)`, preserving the existing SDR Display-P3 output, `HW only` default, and explicit `SW + HW` selection contract.
- Focused simulator result `build/validation/MCHDR0910B/color-tests.xcresult`: **4 executed / 4 passed / 0 failed / 0 skipped**, xcodebuild exit **0**. Covered the shared HDR/SDR contract, tagged preview import, LUT preview/saved derivative parity, and recorded-format color contract. Physical preview-versus-saved capture and current iCloud readback remain open because the iPhone is unavailable.
- Release `1.0.0 (90903)` archive `/Users/u_mo_c/Library/Developer/Xcode/Archives/2026-09-10/ShotGuide-build90903-MCHDR0910B.xcarchive` passed archive, export/upload, and `codesign --verify --deep --strict` checks. App Store Connect build `389cf2c9-f8b2-4331-8c76-8268e336e72e` is **VALID / APP_STORE_ELIGIBLE / READY_FOR_BETA_TESTING**.
- `ShotGuide Internal` association returned **204**. Correct group endpoint readback returned **76** builds including 90903, and the tester endpoint returned **1** tester in **INSTALLED** state. Chrome page readback remains open because App Store Connect is at Apple re-login; iPhone 14 Pro remains `unavailable`, so TestFlight-client install/launch/touch/render and physical preview-versus-saved comparison are not claimed.

## 2026-09-10 TFUP0910A1 — TestFlight 90904 Internal 배포

- Source `main@354148b` was clean and archived with `CURRENT_PROJECT_VERSION=90904`, `MARKETING_VERSION=1.0.0`. Archive: `/Users/u_mo_c/Library/Developer/Xcode/Archives/2026-09-10/ShotGuide-build90904-TFUP0910A1.xcarchive`; archive and export/upload completed successfully. `codesign --verify --deep --strict` passed. Existing MapLibre/OpenCV missing dSYM upload warnings remain; IPA upload itself succeeded.
- App Store Connect build `a36ebbcc-456d-421b-824b-c4b04b8cd62a` readback: **1.0.0 (90904), VALID / APP_STORE_ELIGIBLE**, uploaded and processing complete.
- `ShotGuide Internal` association returned **204**. Group builds endpoint readback returned **77** builds and includes 90904 as **VALID / APP_STORE_ELIGIBLE**. Group tester endpoint returned **1** tester in **INSTALLED** state.
- Chrome App Store Connect screen readback remains blocked at Apple re-login; the API readback above is retained. iPhone 14 Pro remains unavailable, so this build's TestFlight-client install/launch/touch/render and physical preview-versus-saved color comparison are not claimed.

## 2026-09-10 MCHDR0910D — MultiCam SDR 색상 계약 정렬 및 TestFlight 90905

- 원인: 90904 재촬영의 iCloud 로그는 아직 없고, 최신 동일 세션 90901은 `hdr_requested=false`, `hdr_applied=false`인데 `420f` full-range 버퍼를 선택했다. `SW + HW` software passthrough preview는 Display-P3 SDR 계약으로 렌더링했고 SDR writer에는 색상 태그가 없어, Rec.709/video-range 기반 Photos 저장 영상과 표시 계약이 달랐다.
- 수정: SDR MultiCam 출력은 `420v` video-range를 우선 선택하고 writer에 Rec.709 primaries/transfer/matrix를 명시했다. software preview도 Rec.709 SDR/video-range drawable과 계약을 사용하며, HDR 입력의 기존 tone-map 경로와 `HW only` 기본값·명시적 `SW + HW` 선택 계약은 유지한다.
- Focused Simulator XCTest `build/validation/MCHDR0910D/color-tests.xcresult`: **3 executed / 3 passed / 0 failed / 0 skipped**, xcodebuild exit **0**. 대상은 iOS 26.5 `ASC906A001 iPhone`이며 SDR/HDR 포맷 우선순위, 실제 range 판독, MultiCam preview/output 계약을 확인했다.
- Source `main@633f8eb024bc84333e4c5bfd03957996c422679a`를 push했다. Release archive `/Users/u_mo_c/Library/Developer/Xcode/Archives/2026-09-10/ShotGuide-build90905-MCHDR0910D.xcarchive`는 `1.0.0 (90905)`, archive 및 `codesign --verify --deep --strict` exit **0**. Export/upload도 성공했으며 기존 MapLibre/OpenCV dSYM 누락 경고만 남았다.
- ASC build `4d37b398-90c2-405a-97fd-a7a7f088af63`는 **90905 / VALID / APP_STORE_ELIGIBLE**로 처리 완료됐다. `ShotGuide Internal` association **204**, 그룹 readback **78 builds** 중 90905 노출, tester readback **1명 / INSTALLED**를 확인했다. tester의 current build 설치 여부는 별도 API 응답에 build record가 없어 90905 TestFlight-client 설치로 주장하지 않는다.
- Chrome App Store Connect 화면은 Apple 재로그인에서 막혀 브라우저 화면 readback은 미완료다. iPhone 14 Pro도 `unavailable`이므로 90905 TestFlight-client 설치·실행·터치·렌더링·동일 장면 색상 비교와 현재 iCloud readback은 실기기 게이트로 남긴다.

## 2026-09-10 TFPUSH0910 — TestFlight 90906 Internal 배포

- Source `main@8d62d2275a7c322b63a99d449af6e0c563cc7a14` was already clean and matched `origin/main`; `git push origin main` returned **Everything up-to-date**. No source commit was created because there were no source changes.
- Release archive `/Users/u_mo_c/Library/Developer/Xcode/Archives/2026-09-10/ShotGuide-build90906-TFPUSH0910.xcarchive` is `1.0.0 (90906)`; archive and `codesign --verify --deep --strict` passed. Export/upload succeeded; existing MapLibre/OpenCV missing dSYM upload warnings remain.
- ASC build `04926e88-d917-44b6-8446-ff99e58a0e73` is **90906 / VALID / APP_STORE_ELIGIBLE** after processing. Upload evidence: `build/validation/TFPUSH0910/export-upload.log`; ASC processing response: `build/validation/TFPUSH0910/asc-build-90906.json`.
- `ShotGuide Internal` association returned **204**. Group API readback `build/validation/TFPUSH0910/asc-group-builds-90906.json` shows **79** builds including `90906 VALID / APP_STORE_ELIGIBLE`. Tester API readback `build/validation/TFPUSH0910/asc-testers-90906.json` shows **1** internal tester in `INSTALLED` state; the tester's current-build endpoint returned zero build records, so 90906 TestFlight-client installation is not claimed.
- Chrome App Store Connect was opened at the correct ShotGuide TestFlight URL, but the page remains at Apple sign-in with passkey approval pending; the browser group/build/tester screen readback is therefore still open. The connected iPhone 14 Pro remains unavailable, so 90906 client launch, touch/render, physical color comparison, and current iCloud readback are not claimed.
# CAMTUNE913 — 2026-09-13 구현·Internal 배포 완료 / 실기기 검증 대기

- 승인: 자연스러운 색감/화질, 실제 Photos 원본 파일명 흑백 영상 표시, 원본 우선 저장과 유휴 후처리, 전체 temp.md 검토·테스트·배포. 장시간/열화 검증의 이전 보류는 해제됐다.
- 통합 빌드 r1–r7은 worker/API/타입 추론 오류로 XCTest 본문 전 실패했으며 수정했다. `models-r8.xcresult` 최종 집계는 247건 중 245 성공·2 skip·실패 0이다. 병렬 Simulator clone 실행 오류가 함께 기록돼 r9 단일 실행으로 재검증했다.
- `models-r9.xcresult` / `models-r9.log`: 247건 실행·245 성공·2 skip·실패 0, **exit 0 / TEST SUCCEEDED**. skip은 demo host 인수가 필요한 PHLUT 전환 테스트 1건과 실제 iPhone 4K60 capability 테스트 1건이다. Photos 실제 파일명/한글 문구 흑백 MOV 렌더링, LUT/색상 계약, 원본+LUT 영속 저장, soak 설정 격리 회귀를 포함한다.
- 2026-09-13 기기 조회: iPhone 14 Pro와 iPad Pro 모두 `unavailable`. 센서·동일 프레임 색감·저장 속도·600초/5회·발열·잠금 중 BGProcessingTask 실행·TestFlight-client 검증은 미완료다.
- Chrome App Store Connect는 로그인 화면이며 사용자에게 로그인 요청했다. 새 빌드의 Internal 그룹/테스터 화면은 아직 확인하지 않았다.
- temp.md 감사: UI/모드/센서/Creator 관련 이전 구현은 실기기 게이트를 유지한다. RESOUT0910의 active video resolution/Portrait max-photo readback과 THMPRE0908의 설정 저장 격리는 이번 소스 수정 및 재검증 대상이다.
- 최종 리뷰: single/MultiPhoto가 lifecycle 세대 확인 전에 원본 journal을 저장하도록 변경하고, 취소된 capture task에서도 enqueue를 완료한다. enqueue 실패 시 기존 native Photos pending-store 경로로 원본(단일 Live Photo의 paired video 포함)을 복구한다. 취소 상태에서 원본/LUT 영속 저장 회귀를 추가했다. 이번 승인인 원본 즉시 저장+유휴 처리본 추가 정책이 과거 `processedOnly`보다 우선하며, 로컬/Photos 원본을 삭제하지 않는다.
- UI r1은 5건 중 4 성공·1 실패(exit65): 기존 rail 테스트가 MultiCam에서 의도적으로 숨긴 lensStrip을 요구했다. r2는 3 성공·2 실패: DualAspect의 MultiCam 표시 alias와 직전 테스트에서 복원된 위젯을 같은 목적지로 drag하는 fixture 문제가 추가 확인돼 수정했다. 실제 버튼 좌표 일치와 20pt 이상 이동/재실행 위치 복원 판정은 유지한다. r3 재검증 예정.
- 최종 소스 모델/처리 회귀 `models-r11.xcresult`: **247 실행·245 성공·2 skip·실패 0, exit0**. 원본 복구 시 Live Photo paired video와 Apple photoProxy resource type도 유지한다. 미사용 변수 및 잘못된 EDR API 사용을 정리하고 현재 windowScene의 EDR capability를 사용한다.
- 최종 UI `ui-r3.xcresult`: **5 실행·5 성공·실패/skip 0, exit0**. 모든 demo 모드 하단 버튼 좌표, 통합 레이아웃/센서 메뉴, 플로팅 위젯 이동·재실행 위치 복원, Creator 메뉴, 다섯 MultiPhoto 레이아웃의 센서 메뉴를 확인했다. 앞선 fixture 실패 기록은 보존한다.
- 배포 소스 `19eaf33afb2e53038dd749f6b8070dda4ed993c8` main push/clean 확인 후 archive. `/Users/u_mo_c/Library/Developer/Xcode/Archives/2026-09-13/ShotGuide-build90909-CAMTUNE913.xcarchive`는 **1.0.0 (90909)**이며 BGProcessing 식별자 확인·archive·codesign 검증 모두 성공. `archive90909.log` / `export90909.log`: **ARCHIVE SUCCEEDED / EXPORT SUCCEEDED / exit0**. MapLibre/OpenCV 공급 프레임워크 dSYM 누락 경고는 기존과 동일하게 남는다.
- 6.5GB의 이번 작업 전용 미사용 `/tmp/taption-camfix9137-derived` 캐시는 lsof/프로세스 확인 후 제거했다. 재생성 가능하며 동명의 실패 xcresult, 원본, 다른 프로젝트/공유 캐시 및 archive는 보존했다.
- 최종 ASC build **71bfe8b2-ecef-4b76-8273-b619b9d6cc50 / 90909 / VALID**. `ShotGuide Internal` 추가 **204**, 그룹 API는 **82개 빌드 중 90909 포함**, 테스터 API **1명 / INSTALLED**. 근거는 `asc-build-90909.json`, `asc-association-90909.json`, `asc-group-builds-90909.json`, `asc-testers-90909.json`.
- Chrome 브라우저 readback 완료: ShotGuide Internal **1명의 테스터·82개의 빌드**, 빌드 행 **1.0.0 (90909) / 테스트 중 / 90일 후 만료**를 실제 화면에서 확인했다. 테스터 탭의 1명 행과 기기 표시도 실제 화면에서 확인했으며, 설치 버전은 **90908**이다. 따라서 90909 TestFlight-client 설치/실행은 완료로 표시하지 않는다.
- 최종 자동 검증 합계: **252건 중 250 성공·2 skip·실패 0**. 남은 실기기 게이트: 동일 장면 색감/화질, 저장 지연, Photos 권한·디스크 실패 복구/중복, 잠금 중 유휴 합성/중단 재개, 600초·동일 조건5회·발열, iPad, 90909 client 설치/실행. `temp.md`에서 유지한다.
## 2026-09-14 CRRES914A1 — Creator 해상도 선택·전체 화면 레이아웃

- Creator/MultiCam의 실제 152pt 하단 컨트롤 높이를 레이아웃 계산에 반영해 카메라·프롬프트 캔버스가 하단 컨트롤 직전까지 채워지도록 수정했다. 키보드 높이는 Creator 프롬프트 편집 중에만 적용한다.
- 센서 메뉴는 사용자가 요청한 해상도/FPS를 선택값으로 유지하고, 하드웨어 협상 결과가 다르면 상단에 `요청 → 적용`으로 표시한다. 명시적 선택 시 해상도·프레임 우선 정책으로 재구성한다.
- Simulator UI 2건(해상도 선택 유지, Creator 하단 여백) 0 실패, CameraUI 레이아웃 단위 테스트 1건 0 실패, 기존 최대 FPS 선택 회귀 1건 0 실패. `git diff --check` 통과.
- iPhone 14 Pro가 unavailable이므로 실센서 요청→적용 결과와 저장 파일 픽셀 해상도 readback은 미완료이며 기존 통합 실기기 검증 큐에서 확인한다. 이번 요청에는 커밋·push·TestFlight 배포가 포함되지 않았다.

## 2026-09-14 VIDLOG914A / CREMAX914A / HUDDASH914 / EDMODE914A

- 최신 iCloud 빌드 90914 세션 `7025FF84-ADBE-462A-A233-3548C09D3E7C`에서 Enhanced Microphone이 Omni 1개 경로만 구성된 뒤 요청 해상도 `4032×3024`를 지원하지 못해 Video 시작이 실패하고 Photo로 복구되는 흐름을 확인했다. Video + Enhanced Microphone에서만 정확한 전체 센서 해상도 강제를 해제해 가장 가까운 MultiCam 호환 포맷으로 협상하고, 실제 적용 해상도를 상단 메뉴 상태에 동기화한다. 일반 Video와 다른 모드의 전체 센서 정확도 정책은 유지한다.
- Creator는 카메라·프롬프트 캔버스를 하단 모드 레일까지 확장하고, native/LUT 미리보기 모두 Creator의 각 pane을 aspect-fill하도록 통일했다.
- Dashboard HUD는 편집 전용 터치 레이어가 개별 위젯의 선택·이동·핀치·크기 조절을 담당한다. 바깥 터치는 선택만 해제하며 편집은 유지되고, 메뉴 종료 또는 모드 변경에서 레이아웃을 저장한 뒤 편집을 끝낸다.
- HUD/커스텀 레이아웃 편집 중에는 모드 레일만 입력 가능하다. 모드 선택 시 현재 배치를 동기 저장하고 편집 overlay를 제거한 다음 모드를 전환하며, 외부 모드 변경 observer도 동일한 정리 경로를 사용한다.
- 자동 검증: focused **3/3**, Creator·편집 UI **7/7**, 관련 단위 테스트 **257 passed / 2 skipped / 0 failed**. 근거: `build/validation/VIDLOG914A-CREMAX914A/focused-r2.xcresult`, `ui-r3.xcresult`, `ui-r8.xcresult`, `ui-r9.xcresult`, `unit-classes-r1.xcresult`. `git diff --check` 통과.
- iPhone 14 Pro가 unavailable이므로 수정 소스의 실제 Video 진입·적용 포맷, HUD 실터치 및 Creator 실화면은 물리 기기 검증 대기다. 이번 요청에는 커밋·push·TestFlight 배포가 포함되지 않았다.

## 2026-09-14 VIDREL914B — Video/Horizon Lock review and TestFlight 90915

- 다면 리뷰에서 Video + Enhanced Microphone의 4032×3024 exact-format 강제가 3개 방향성 마이크용 MultiCam 포맷 협상을 막는 진입 결함을 확인했다. 이 조합만 요청 해상도를 유지한 채 가장 가까운 MultiCam 호환 포맷으로 협상하고, 일반 Video 및 다른 모드의 exact-format 정책은 유지했다. 전·후면 자동 기기 선택도 동일한 호환 포맷 조건으로 정렬했다.
- 수평 유지는 Core Motion의 중력 벡터와 capture PTS를 host clock으로 변환한 동일 시간축을 사용한다. 마지막 motion sample을 0.25초까지만 보간하고 0.5초 이상 중단되면 readiness를 failed로 전환한다. 녹화 중 실패는 파일을 안전하게 마감한 뒤, 대기/모드 전환 중 실패는 기존 settings defer queue를 통해 Horizon Lock을 자동 해제하고 Video를 유지하도록 복구했다. 15°/360°의 native fixed crop과 원본 프레임레이트 유지 정책은 변경하지 않았다.
- HUD Dashboard의 개별 위젯 선택·드래그·핀치·VoiceOver 이동/크기 조절, custom/HUD 편집 중 모드 rail 외 입력 차단, 모드 변경 전 동기 저장·편집 종료, Creator full-preview 레이아웃을 함께 회귀 검토하고 보완했다. 지연 사진 처리의 deprecated metadata load 및 비-Sendable export cancellation 캡처도 현재 API로 정리했다.
- 정적 검증: `build/validation/VIDREL914B/analyze-r6.log` **ANALYZE SUCCEEDED**, 앱 코드 warning 0. 카메라 패키지 8개 manifest 해석, dependency cycle 0, prohibited ownership/import 0. `git diff --check` 통과.
- 최종 Simulator XCTest `build/validation/VIDREL914B/unit-r3.xcresult`: **326 실행 / 324 성공 / 2 skip / 0 실패**. 수평 유지 stale-motion 실패, 중력 roll/15°/360° crop·프레임 writer, Enhanced Mic 해상도 fallback, Video 모드 설정 회귀를 포함한다. UI `ui-r2.xcresult`: **9 실행 / 9 성공 / 0 실패**, Video 진입·Horizon/Enhanced 메뉴·3개 파형·HUD/custom 편집 저장·Creator 전체 화면을 확인했다.
- source `main@e807cc4935f1785abaa586a03e4e1e03b0c45ace`를 origin/main에 push했다. archive `/Users/u_mo_c/Library/Developer/Xcode/Archives/2026-09-14/ShotGuide-build90915-VIDREL914B.xcarchive`는 **1.0.0 (90915)**이며 archive, deep/strict codesign, export/upload가 모두 성공했다. 기존 공급 프레임워크 MapLibre/OpenCV dSYM 누락 경고만 남는다.
- ASC build `26686f27-aacf-42ef-a217-5486f5611002`는 **VALID / READY_FOR_BETA_TESTING**. `ShotGuide Internal` 연결 **204**, 그룹 API **88 builds 중 90915 포함**, tester API **1명 / INSTALLED**를 확인했다. TestFlight-client의 90915 설치 여부는 주장하지 않는다.
- iPhone 14 Pro, iPad Pro, Watch가 모두 unavailable이라 실제 Core Motion 가속도/중력 센서, 프레임 유지·crop, 3마이크, 저장 파일 readback은 물리 기기 게이트로 남는다. Chrome App Store Connect도 세션 만료 후 패스키/암호 재인증 대기라 그룹의 실제 빌드·테스터 화면 readback은 아직 완료되지 않았다.

## 2026-09-14 HORIZ914C1·HORIZ914C2 — Sensor-referenced Horizon Lock / 90916

- 인터뷰 확정: 가속도·자이로 융합으로 정방향을 판단하고 녹화 시작 방향을 유지한다. 중력만으로 방향을 정할 수 없는 최초 flat 시작은 현재 화면 방향을 사용한다. 기존 15°/360° 메뉴와 고정 안전 크롭·선택 FPS 정책을 유지한다.
- Core Motion 샘플에 quaternion/gravity/rotationRate/cardinal을 포함하고, 화면 평면 중력 투영이 부족하면 quaternion의 역상대 optical-z twist(필요시 angular velocity)로 연속 추적한다. 중력이 복귀하면 gyro 예측을 유지하면서 0.2초 smoothstep으로 절대 수평에 재결합한다. 네 방향 판정에는 5° 경계 히스테리시스를 적용한다.
- Source-to-output cardinal 기준을 실제 캡처 connection angle과 일치시켰다. 녹화 직전 센서 방향을 확정하고 writer 생성 이후에는 바꾸지 않는다. 센서 정방향이 아직 없는 초기 화면 방향의 늦은 전달은 상대회전을 보존해 rebase하며, 이미 중력 기준을 확보했다면 화면 업데이트로 영점을 바꾸지 않는다.
- 과거 roll 이력은 device 좌표로 저장하고 프레임 시각에 보간 후 현재 출력 좌표로 변환한다. 좌표 기준 변경 이전의 프레임·rebase 이전 센서 샘플을 배제하며, 센서 재시작 전 콜백도 generation으로 차단한다. 기존 45ms 보정각 필터 지연을 제거하고 15° 모드의 한 바퀴 후 0° 복귀를 보완했다.
- 프레임 처리와 writer는 같은 픽셀 버퍼·PTS를 사용한다. `horizon_lock_recording_orientation` / `horizon_lock_frame_metrics`에 센서·프레임 시각, gravity/roll, 기준각, 보정각, 크롭 해상도, 처리 FPS와 평균 렌더 시간을 기록한다. 실기기 성능 측정값으로 오인하지 않는다.
- 오픈소스 검토 완료: Gyroflow `src/core/smoothing/horizon.rs`는 수평잠금 비교 참고이며 GPL 코드는 복사·링크하지 않았다. x-io Fusion(MIT)은 센서 융합 대안으로 검토했으나 이번에는 Core Motion을 사용해 의존성을 추가하지 않았다. https://github.com/gyroflow/gyroflow / https://github.com/xioTechnologies/Fusion .
- 최종 단위 테스트 `build/validation/HORIZ914C1/unit-r4.xcresult`: **338 실행 / 336 성공 / 2 skip / 0 실패**. 네 방향, 비항등 quaternion·부호 동치, flat seed/late seed, pole 회전·중력 복귀, 역순 시각 거부, raw history remap, rebase 이전 샘플 배제, ±180°/360° 연속성, 15° 제한/복귀, crop·렌더·MOV writer와 기존 LUT/카메라 회귀 포함.
- 최종 UI `build/validation/HORIZ914C1/ui-r4.xcresult`: **5 실행 / 5 성공 / 0 실패**. Video/Horizon 메뉴 및 진입, 3마이크 파형, custom layout/HUD Dashboard 편집 저장 후 모드 전환을 확인했다.
- 중간 검증 기록: r1은 metrics dictionary 타입 추론, r2는 테스트의 Double.pi 타입 지정 부족으로 컴파일 실패했다. 수정 후 r3 단위 및 UI 5건이 통과했다. 기존 Text 연결·CVBufferGetAttachment 및 빌드 스크립트 출력 선언 경고는 이번 변경 범위 밖이다.
- 실기기 iPhone/iPad/Watch는 unavailable. 정지 수평 오차 1° 목표, 보행·천장/바닥·한 바퀴 회전의 추종 지연/선택 FPS, 전·후면/미러링 및 저장 결과 일치는 물리 기기 검증 대기다. ASC 브라우저는 패스키 로그인 대기이며 빌드·그룹·테스터 화면 확인이 필요하다.
- 배포 소스 `main@93ad72607411b93ceb1d966ad38abb110fc0a573`를 push한 뒤 `/Users/u_mo_c/Library/Developer/Xcode/Archives/2026-09-14/ShotGuide-build90916-HORIZ914C1.xcarchive`를 생성했다. **1.0.0 (90916)**, archive·deep/strict codesign·export/upload 모두 성공했다. 기존 MapLibre/OpenCV dSYM 누락 경고는 남는다. 근거: `build/validation/HORIZ914C1/release/archive90916.log`, `export90916.log`, `archive-source.txt`.
- ASC build `675311d9-3420-463c-a36a-e7d2df3721ac`는 **90916 / VALID / IN_BETA_TESTING**. `ShotGuide Internal` 연결 **204**, 그룹 API **89개 빌드 중 90916 포함**, 테스터 API **1명**을 확인했다. 근거: `build/validation/HORIZ914C1/release/asc_90916.log` 및 같은 폴더의 ASC JSON. 이는 90916 TestFlight-client 설치·실행 확인이 아니다.
- 배포 후 Chrome 재확인에서도 App Store Connect가 `authResult=FAILED` 로그인 화면에 머물러 있다. 사용자 패스키 로그인 요청 및 탭 handoff를 남겼으며, 그룹 빌드·테스터의 브라우저 화면 readback은 미완료다. 완료된 구현·연구 항목은 temp.md에서 제거하고 브라우저/실기기 게이트만 유지했다.

## 2026-09-14 IPHTST914A — iPhone 재연결 전체 테스트

- iPhone 14 Pro/iOS 26.6.1이 localNetwork paired/connected, Developer Mode enabled, passcodeRequired=false로 확인됐다. 기존 설치 90915에서 90916 개발 테스트 빌드로 갱신했으며 사용자 Preferences는 `build/validation/IPHTST914A/preferences-before`에 백업했다. TestFlight-client 설치 확인으로 취급하지 않는다.
- 실기기 단위 `unit-device-r1.xcresult`: **338 실행 / 328 성공 / 9 실패 / 1 skip**. 실패는 EnhancedMicrophoneRecorder 5건, MultiCamCaptureRecorder 3건의 writer 오류와 LockedCaptureImporter 재시도 1건이다. 인코더 8건은 160×120 합성 fixture의 실기기 호환성 가능성, importer는 `/var`·`/private/var` 상대경로 불일치 가능성을 조사했으며 원인 확정/제품 수정은 아직 하지 않았다.
- 실기기 `ShotGuideUITestsCameraCapability-r1` 및 `ShotGuideUITests-r1`은 테스트 본문 전에 **Timed out while enabling automation mode**로 실패했다. 이어진 WorstCase는 동일 환경 반복을 막기 위해 명시적으로 중단했고, MultiPhoto/Soak는 실행하지 않았다. 사용자에게 잠금 해제 및 자동화 확인 창 승인을 요청했다. 중단은 앱 기능 실패로 집계하지 않는다.
- Simulator `unit-simulator-r1.xcresult`: **338 실행 / 336 성공 / 2 skip / 0 실패**.
- UI 자동화와 별개로 실제 앱을 `-ShotGuideInitialMode video` 및 수평잠금 argument로 실행했다. `horizon360-device-r2.jsonl` 세션 `C354501A-5F3C-4D91-9A0D-FCABF2FBD9E5`: 360_lock 73개 metrics, 출력 **1814×2418**, FPS **26.999–29.999**, 구간 평균 render_ms 최댓값 **4.862ms**. `horizon15-device.jsonl` 세션 `3067C19F-593D-4D90-B370-08B3F95FF7E3`: level_15 31개 metrics, 출력 **2306×3074**, FPS **24.999–29.999**, 구간 평균 render_ms 최댓값 **10.980ms**. 둘 다 `camera_start_ready`/single preview frames=true, 실제 Core Motion 입력을 확인했다. 평평하게 놓인 기기라 sensor_cardinal=unresolved였으며 정방향·물리 회전·수평 오차·녹화 저장 검증은 아니다.
- Enhanced Mic의 Boolean defaults launch argument는 실제 설정으로 반영되지 않아 로그는 enhanced=false다. 세 route 준비 정보가 있어도 동시 3마이크 녹음 성공으로 주장하지 않는다. 시작 시 LUT render_resources_unavailable 2회 뒤 정상 heartbeat가 이어졌으며 실제 시각적 깜빡임 여부는 미확인이다. 진단용 앱 프로세스는 검증 후 종료한다.
- 사용자 재시도 승인 후 `device-video-r2.xcresult`는 실기기 UI 자동화 본문에 정상 진입했다. 15° 모드 녹화·정지는 완료됐으나 `savedToPhotos=true` 기대가 false로 실패했다. `video-r2-device.jsonl`에서 **93/93 영상 프레임, video/audio drop 0, written audio 153**, MOV decode=true·duration 3.611초·오디오 트랙 1개를 확인했다. sensor 방향은 screen_fallback이며 물리 회전 테스트는 아니다.
- 같은 세션에서 thermal_state=serious, 기기 여유 저장 공간 약 4.72GB, `priority_video_processing_failed: low power mode or serious thermal state`와 오류 UI 표시를 확인했다. `DeferredCaptureProcessing.checkPriorityResources`는 serious/critical에서 priority 처리를 거부한다. 즉시 Photos 저장 실패와 추후 journal 재시도를 구분하며 영구 유실은 확인되지 않았다. 수정 여부를 사용자에게 질문했다.
- 재시도 capability r2는 `testCameraFormatCapabilityInventoryWhenExplicitlyRequested` **1건 성공** 후 발열·저장 여유 조건 때문에 중단했다. 후속 4K60 항목의 xcresult 실패는 **Testing was canceled**이며 기능 실패로 합산하지 않는다. WorstCase/MultiPhoto/600초 Soak 및 실기기 전체 UI의 나머지는 냉각 후 재검증 대기다.
- 실기기 테스트 종료 후 실행 중인 ShotGuide 프로세스가 없음을 확인하고 Preferences 백업을 복원했다. 다시 읽은 `preferences-restored.plist`가 백업과 **byte-identical**임을 확인했다. 개발 빌드 90916은 유지한다. `DualCaptures/033D62D3-FBA3-4517-8EA2-6A507C93A37D`에 녹화 MOV **10.9MB**와 `deferred-processing.json` **2KB**가 남아 있음을 실기기 파일 readback으로 확인했으며 삭제하지 않았다.
- 최종 Simulator 전체 UI `ui-simulator-r1.xcresult`: **119 실행 / 57 성공 / 11 실패 / 51 skip**. 실패: `testAdvancedAnalysisControlsShowTextLabelsOnSimulator`, `testALLNEW0908CustomPreviewEditsAndRestores`, `testBOTLOW9071BottomControlsUseLowestSafePlacement`, `testCAM906B001MultiPhotoSensorPositionSwapPreservesSelection`, `testDualFormatSummaryUsesEnglishCameraLabelsOnSimulator`, `testMultiPhotoRearPreviewKeepsThreeTileIdentitiesOnRealDevice`, `testPhotoModePickerSwipeKeepsLabelsClearOfCenteredShutterOnSimulatorPreview`, `testResourceStatusPanelShowsCurrentStateAndTrend`, `testSENSEL9071DualAspectPaneSensorSubmenusStayScopedWhenIndependent`, `testTopControlsShareOneAlignedRowOnSimulator`, `testVIEWMAX971SinglePreviewPreservesOutputAspectRatio`. 메뉴/geometry/기존 dualAspect 모드 노출 가정 등 테스트 계약과 현재 UI를 분리 재검토해야 하며 11개 제품 결함으로 단정하지 않는다.
- `video-r2-journal.json`: storagePolicy=originalAndProcessed, priorityCompleted=false, idleCompleted=false, lastError=resourceConstrained. 당시 Photos 저장 여부를 확인하지 않은 채 보고했으며 아래 IPHFIX914A에서 정정한다. 전체 실기기 검증 완료로 보고하지 않는다. IPHTST914A 최초 검증은 제품 소스 수정·커밋·push·재배포 없이 테스트와 결과 기록만 수행했다.

## IPHFIX914A — 실기기 실패 수정 및 재검증

- 원인 정정: `video-r2-journal.json`의 원본 photoIdentifiers에 `A4E63FC8-78C7-41BA-9741-DA78C6555A90/L0/001`이 이미 기록되어 있었다. 원본은 Photos 저장 후 readback을 거쳤고 후속 denoise가 발열로 대기한 것이다. 기존 controller는 전체 priority 단계가 끝나야 savedToPhotos를 갱신하므로 원본 저장까지 실패한 것처럼 표시했다. 냉각 후 가공본 완료와 Photos 앱 직접 재생은 별도 미검증이다.
- 수정: 원본 저장/식별자 journal 갱신을 후처리와 분리, 원본 저장 완료 즉시 상태 반영. resourceConstrained는 waiting_for_resources로 남기고 fatal 저장 오류를 표시하지 않는다. processedOnly 정책에서는 원본을 Photos에 우회 저장하지 않으며 LUT/denoise 완료로 위장하지 않는다. Photos 권한/실제 저장 오류 처리는 유지한다.
- Luna 병렬 수정: LockedCaptureImporter의 `/var`·`/private/var` 경로 별칭 비교 및 탈출 차단 회귀. 실기기 합성 encoder fixture를 IOSurface-backed·초기화 버퍼로 바꾸고 기존 해상도/오디오 assertion은 유지한다. 제품 encoder 동작은 변경하지 않았다.
- `unit-simulator-fix1.xcresult`: **339 실행 / 337 성공 / 2 skip / 0 실패**. 원본 저장 API가 processedOnly 정책에서 렌더·Photos 요청 없이 반환하고 journal·원본을 보존하는 회귀를 추가했다. 실제 원본+후처리 재시도는 실기기 별도 검증이다.
- `unit-device-fix1.xcresult`: **339 실행 / 338 성공 / 1 skip / 0 실패**, 기존 importer 1건 및 encoder fixture 8건 실패 모두 해소. 이후 원본 저장 progress callback을 같은 processing slot 안에서 전달하도록 보완했고 최신 source는 후속 Simulator 전체 단위 및 실기기 UI로 검증한다.
- 실기기 `device-video-fix1/fix2`는 Enhanced Mic 사용 상태에서 실제 오디오 시간축 검증 오류로 각각 1건 실패했다. `enhanced-fix1.mov`는 107프레임/2160×3840 HEVC 영상 0~3.567초인데 AAC stereo48kHz 트랙은 start 1.578초, duration 3.605초, container 5.183초다. 허용 오차를 완화하지 않았다. IPHAUD914A로 별도 후속 수정 필요. Enhanced 설정은 작업 시작 백업에서도 true였으므로 이 실패를 단위 테스트 설정 오염 탓으로 확정하지 않는다.
- 원본 저장 검증을 분리하기 위해 Enhanced Mic만 일시 off한 `device-video-basic-fix1.xcresult` **1/1 성공**: 15° 영상 81/81, video/audio drop0, 오디오 시작 skew0ms, MOV decode=true·duration3.083초, Photos saved=true 및 errorCount0 검증. 이 실행은 thermal nominal의 기본 마이크 경로이며, serious 상태의 deferred progress callback 또는 Enhanced 3마이크 저장 성공 증거는 아니다.
- 아이폰 Preferences는 작업 시작 `preferences-before-fix1.plist`로 복원 후 `preferences-restored-fix1.plist`와 byte-identical 비교 통과. 실패 MOV·사용자 미디어와 기존 pending journal은 보존했다. commit/push/TestFlight 재배포는 하지 않았다.
- UIANA914A1 검토: 현재 메뉴 문자열/AX 타입/편집 종료/통합 모드와 다른 테스트 5건만 수정. AdvancedAnalysis 메뉴 탐색, bottom-safe 부모 AX frame, multi-photo 64pt 타일·position hit-test, Dual Recording hit-test, 사진 4:3 AX 영역은 추가 검증 대기. UI 배치나 터치 영역을 임의 변경하거나 geometry assertion을 완화하지 않았다.
- 최종 source `unit-simulator-fix2.xcresult`: **339 실행 / 337 성공 / 2 skip / 0 실패**. `ui-simulator-fix1.xcresult`: **5 실행 / 3 성공 / 2 실패**. Custom 편집 복원·통합 mode rail·영문 resource panel은 성공. DualFormatSummary는 AX text 높이10 vs container38, TopControls는 AX text 높이12 vs container38 기대에서 실패한다. 레이블/element type 문제는 해소됐으나 geometry 기준 확인이 남아 있으며 실패를 삭제·skip 처리하지 않았다.
- 최종 실기기 프로세스 readback `processes-final-fix1.json`에 실행 중인 ShotGuide 없음. 원래 설정 복원에 사용한 백업·readback·실패 MOV·xcresult는 증거로 보존했고 일시 마이크 off 설정 사본만 삭제했다. 전체 실기기 PASS 또는 배포 완료로 보고하지 않는다.

## IPHAUD914A — Enhanced Mic 독립 시계 정렬

- 원인: Enhanced audio output 3개와 video output의 PTS가 서로 다른 장치 시계 원점을 사용했지만 recorder가 첫 video PTS를 audio에도 공통 원점으로 빼서, 실제 MOV audio가 약 1.58초 뒤에서 시작하고 영상 종료 뒤까지 이어졌다.
- 수정: 첫 audio PTS를 별도 원점으로 잡아 당시 video output PTS에 정렬한다. pause/resume도 video/audio 각각의 source end와 pause offset을 사용한다. 세 route 사이의 기존 PTS 차이는 유지해 fusion 정렬을 보존한다. `enhanced_microphone_clock_aligned`에 두 원점과 출력 시작점을 기록한다.
- `unit-simulator-focused-r3.xcresult`: EnhancedMicrophoneRecorder **9/9 성공**. video100초/audio101.5초의 독립 epoch와 video0초/audio10초의 pause 회귀를 포함한다.
- `unit-device-focused-r1.xcresult`: iPhone 14 Pro EnhancedMicrophoneRecorder **9/9 성공**. 제품 검증 허용 오차는 변경하지 않았다.
- 실제 촬영 `device-video-enhanced-r1/r2.xcresult`는 두 번 모두 테스트 본문 전에 `Timed out while enabling automation mode`로 중단됐다. 실제 3마이크 MOV/Photos 저장 성공 근거가 아니며 최종 UI build에서 재시도한다. 종료 후 `processes-after-r2.json`에 실행 중인 ShotGuide 프로세스가 없음을 확인했다.

## UIANA914A1 — 잔여 UI 터치 영역 및 전체 회귀

- 잔여 실패의 원인은 제품 화면과 다른 AX container 좌표를 비교하거나, 현재 메뉴 계층·편집 상태와 맞지 않는 테스트 탐색 경로를 사용한 것이었다. 실제 렌더 영역과 동일한 preview/tile AX leaf를 제공하고, HUD 활성 중 카메라 컨트롤 계층·Creator 키보드 닫기 버튼·분석 메뉴 식별자를 현재 UI 동작에 맞췄다. 제품 레이아웃이나 geometry 허용 범위를 임의로 완화하지 않았다.
- 잔여 8건은 `residual-r2/r3/r5.xcresult`에서 개별 성공을 확인했다. 최종 Simulator 전체 UI `build/validation/UIANA914A1/full-simulator-r2.xcresult`: **119 실행 / 67 성공 / 52 실기기 전용 skip / 0 실패**.
- 최신 source 전체 단위 `build/validation/IPHTST914A/unit-simulator-r3.xcresult`: **340 실행 / 338 성공 / 2 skip / 0 실패**. Enhanced Mic 독립 시계 정렬 9건과 기존 카메라·LUT·수평잠금·저장 회귀를 포함한다.

## VIDREL916A — 녹화 타임라인·프레임레이트 결합 수정 및 TestFlight 90917 내부 배포

- 녹화 타임라인: arm 시각 이전에 전달된 프레임을 폐기해 시작 프리롤(~1.6 s)이 span 을 부풀리지 않게 했고, 정지 시 파이프라인을 drain 한 뒤 recorder 를 분리해 이미 촬영된 후반 ~0.8 s 가 유실되지 않게 했다. 세션 video clock 을 마이크 레코더에 넘겨 비디오·오디오를 한 타임라인에 배치했다.
- 판정 지표: 기존 `video_source_span` / `video_host_span` 은 폐기되는 프리롤 프레임을 기점으로 삼아, 수정이 옳아도 실제보다 크게 나온다. 실제로 파일에 들어가는 첫 프레임을 기점으로 하는 `video_timeline_source_span` / `video_timeline_host_span` 을 추가했다(계측 전용, 행위 변경 없음).
- 포맷 선택: 사용자가 선택한 프레임레이트를 tie-breaker 가 아닌 하드 조건으로 처리해 "4K 60" 이 4K 30 으로 기록되던 문제를 막았다. 도달 불가 시 shortfall 을 기록한다.
- Dual Aspect: 지연 처리 경로에서도 pane role 을 보고하도록 수정했고(기존 `dualAspectRoleCount` 0), `.automatic` 에 `.zero` 를 대입해 Auto pane 이 기기 회전을 따르지 않던 문제를 고쳤다.
- Media track readback 은 overrun 을 거부하고 짧은 오디오는 허용한다.
- 배포 앱 소스는 `main 8287fbe87eea0c5657a2ac870af45b3919519ee0`. 앱·확장·Watch build 를 `90917`로 동기화했고 `build/ShotGuide-90917.xcarchive` 로 archive, codesign/export/upload 모두 성공했다(IPA 30,934,293 bytes).
- App Store Connect build `45d5f921-14cc-4af5-9729-d951f9eedb68`: `VALID`. `ShotGuide Internal`(`6a07ae25-4122-4f8d-b215-16874a39683b`) association POST 204, 그룹 내 **90개 빌드** 확인.
- 미해결 반입: P1-F(`CameraOrientationResolution` 복사 중 `swift_retain` 크래시 — 선행 결함), P1-B/P1-E, 6-2(4K60 + HDR 정책 결정 대기). 실기기 6-1 검증은 iPhone `00008120-00092C3E14F0201E` 가 `unavailable` 로 미실시.

## VIDREL916B — 90917 회귀(Horizon Lock 녹화 불가) 수정 및 TestFlight 90918 내부 배포

- **90917 회귀**: capture epoch(`epochSourceSeconds = createdAtHostSeconds`)이 모든 레코더가 호스트클럭 타임스탬프를 받는다고 가정했다. `videoClock` 없이 생성된 레코더는 `hostVideoSeconds` 가 raw PTS 초를 그대로 반환하므로 `outputSeconds = source - epoch` 가 음수가 되어 **전 프레임이 프리롤로 폐기**되고 `finish()` 가 `missingVideo` 로 실패했다.
- `HorizonLockRecorder` 가 정확히 이 케이스다 — `videoClock` 을 넘기지 않고 프레임을 `CMTime(seconds: max(0, outputSeconds))` 로 **0부터 시작하는 로컬 타임라인**으로 재타이밍한다. 따라서 **90917 에서 Horizon Lock 녹화는 전면 실패**한다.
- 함께 수정: `audioOriginOutputSeconds` 를 `sourceSeconds - epochSourceSeconds` 로 바꿨던 것도 시간축 혼용을 유발했다. `videoClock == nil` 이면 원래대로 `max(0, lastScheduledVideoPTS ?? 0)` 로 비디오 타임라인에 리베이스한다.
- 두 수정 모두 **`videoClock == nil` 일 때만** 원래 동작으로 복귀한다. 프로덕션 4K60 경로는 `videoClock: session.synchronizationClock` 을 넘기므로 6-1 의 epoch·호스트클럭 정렬이 그대로 유지되며 **영향 없다**.
- 검증: `EnhancedMicrophoneRecorderTests` 6/9 실패 → 수정 후 대상 2건 개별 실행 **모두 PASS**.
- **P1-F 철회**: `CameraOrientationResolution` 메모리 손상으로 보고했던 결함은 존재하지 않는다. `xcodebuild test` 에 `-plugin-path` 를 누락해 **빌드가 실패(테스트 미실행)** 한 것이었다. 플래그를 넣고 실행하니 `testLUTPreviewUsesCaptureAngleWhenVideoDataHasNoPreviewLayer` 는 **0.017초에 통과**. 손상된 바이너리가 `0x3f800008`(float 1.0)·`-2.3e+77` 같은 메모리 손상 징후를 재현한 것이다. 단위 전체는 **344 통과 / 6 실패**(6건 전부 위 회귀).
- 배포 앱 소스는 `main 1cafa93`. 앱·확장·Watch build 를 `90918`로 동기화했고 `build/ShotGuide-90918.xcarchive` 로 archive, export/upload 모두 성공(IPA 30,935,219 bytes).
- App Store Connect build `fdda2492-fd46-4395-a915-9ad58ac42399`: `VALID`. `ShotGuide Internal` association POST 204, 그룹 내 **91개 빌드** 확인. **90917 은 Horizon Lock 회귀가 있으므로 테스트에 사용하지 말 것.**

## VIDREL916B — TestFlight 90919 내부 배포 (워크트리 정리 및 main 정합 후)

- 배포 소스는 `main a83a13c`(`b31261f` 이후 유일한 미추적 파일이던 `ShotGuideCameraKit/Package.resolved` 를 커밋). 워크트리는 메인 트리 1개만 남도록 정리 완료(`git worktree list` 확인).
- 앱·확장·Watch build 를 `90919`로 동기화. `build/ShotGuide-90919.xcarchive` 로 archive 성공(`** ARCHIVE SUCCEEDED **`, error 0), `build/export-90919/ShotGuide.ipa` 로 export 성공(IPA 30,942,070 bytes). `xcrun altool --upload-app` 업로드 성공(Delivery UUID `01465ba1-40f2-4a27-a8ab-480f6d6b2de7`).
- App Store Connect build `01465ba1-40f2-4a27-a8ab-480f6d6b2de7`: `processingState = VALID`. `minOsVersion 26.0`, `buildAudienceType APP_STORE_ELIGIBLE`, 만료 `2026-12-16`.
- `ShotGuide Internal`(`6a07ae25-4122-4f8d-b215-16874a39683b`) 은 `hasAccessToAllBuilds = false` 이므로 명시 association 을 수행 → POST 204. 그룹 빌드 목록 readback 에서 **90919 가 최상단** 확인, 그룹 내 **92개 빌드**.
- 테스터 화면 노출 readback: 테스터 `axony99@gmail.com` 이 `ShotGuide Internal` 소속(내부 그룹, `isInternalGroup = true`)임을 양방향으로 확인(그룹→테스터, 테스터→그룹). `betaAppReviewSubmission = null` 이므로 베타 리뷰 게이트 없이 즉시 노출. 참고: `GET /v1/betaTesters/<id>/builds` 는 **개별 할당** 빌드만 반환하므로 그룹 부여 빌드는 빈 배열로 나온다 — 노출 판정 근거로 쓰면 안 됨(함정 16).
- 90919 반입 상태: `b31261f` 의 설정 정리·세션 teardown 수정 포함. 다만 `testAllAvailableCameraModesRemainReadyOnRealDevice` 실기기 크래시는 **선행 결함**임을 A/B/A 로 확정(베이스라인 `31ce242` 와 HEAD `b31261f` 의 13프레임 스택이 바이트 단위로 동일). 크래시 객체는 enhanced-mic 용 `AVCaptureMultiCamSession` 으로 국착(`wantsDirectional = false` 강제 시 2/2 PASS, 활성 시 0/8). **수정은 제품 결정 필요**(멀티캠 미사용 / 액터 경유 직렬화 / 단일 큐 구성)로 미결.
- 미실시: `devlong` 8개 게이트 차단 테스트(Soak 1/5/20분, 4K60, capability probe, Performance×5, WorstCase). 게이트 오픈 워크트리가 필요하며 20분 soak 포함 약 1시간 소요.

## 90920 TestFlight Internal 배포 (2026-09-18) — 완료

- 빌드 번호 90919 → 90920 (`7fdc5fd`). 포함: Metal 직렌더(옵트인 OFF, `d48e87f`),
  세션 정리 직렬화(`638c05f`), 밝기 타일·Diagnostics/미러링 제거(`4f693a0`),
  HUD 이동·리사이즈 수정(`4451e0d`), 기동 기본값(`3ba41d4`), HD 미만 삭제(`ef20c4c`), 30° 락(`536f5d8`).
- archive/export/upload 전부 성공. IPA 30,963,194 bytes. Delivery UUID `bb523851-c56f-42d2-8cd6-b04066769479`.
- ASC `processingState=VALID`. Internal 그룹(`hasAccessToAllBuilds=False`)에 POST → **204**.
- 재독: 그룹 빌드 **93개**, 최상단 **90920 VALID**. 테스터 `axony99@gmail.com` `INSTALLED`, 그룹 소속 확인.
  `betaAppReviewSubmission: null` → 심사 게이트 없음.
- 신규 ASC 함정: `/v1/builds`(단독)·`/v1/apps/<id>` 는 이 키로 **404**. 빌드 조회는 `/v1/apps/<id>/builds`(limit=200).
  이 경로에서는 `filter[version]`·`sort` **사용 불가**(400) → 전체 수령 후 `version` 으로 직접 탐색.
  `GET /v1/betaTesters/<id>/groups` 는 **빈 결과**(함정 16 계열). 테스터 가시성은 그룹 측에서만 판정.
- 미결: ② 세션 직렬화·Metal 경로 모두 **기기 검증 대기**(iPhone 14 Pro 미연결).

## 남은 작업 — 기기 검증 대기 (90920 배포 후)

검증 못 한 변경 2건. 기기 iPhone 14 Pro `00008120-00092C3E14F0201E` 가 `devicectl` 에서
계속 `unavailable` 이라 실기기 확인 불가. 시뮬레이터로는 판정할 수 없다.

- **② 세션 접근 직렬화(`638c05f`)**: 재연결 후
  `testAllAvailableCameraModesRemainReadyOnRealDevice` 를 **수회** 실행해 판정.
  기준선은 수정 전 0/8 전부 실패, `wantsDirectional=false` 고정 시 2/2 통과.
  실패 형태가 실행마다 갈리므로(crash / app-not-running / 8분 행) 1회 통과로 판정 금지.
- **Metal 직렌더(`d48e87f`)**: **기기 검증 전까지 기본 OFF 유지.**
  `com.taption.shotguide.horizonlock.metalRenderer` 로 켜서 CoreImage 프레임과 대조 후 전환.
  OFF 상태에서는 제품 동작에 영향 없음(옵트인).
- 기타 미결: 파노라마 2b(사용자 보류), `devlong` 8개 게이트 차단 테스트,
  프리뷰 버퍼 복사 실패 4.1%(의도된 백프레셔, 슬롯 상향 검토 가치).
