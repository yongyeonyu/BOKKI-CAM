# ShotGuide 보관 인계 기록 — TFBLD913A1 (2026-09-13)

> 이 파일의 배포 상태는 2026-09-13 기록이며 현재 상태가 아닙니다. 현재 작업·미완료 항목은 `temp.md`, 실기기 증거는 `test.md`, package 구조와 최신 검증은 `docs/camera-package-architecture.md` 및 `docs/development-validation.md`에서 확인하세요.

> **HZOPT916A1 이어가기**: Horizon Lock 360° 보정 결함(T13) 수정 작업의 재개 절차·함정·환경은
> `HZOPT916A1_CONTINUATION.md` 를 읽으세요(커밋 `b72b57b`, 단위 348통과, 남은 건 T12/LUT 육안·E5/회전 정지 제품결정).

## 2026-09-13 TFBLD913A1 최신 배포

- 앱 소스 `main d0dd74eb1870854414468b851cf32d352195cd1e`를 origin에 push하고 같은 해시로 `1.0.0 (90913)` archive·서명·upload 완료. Apple build `fb397ca4-1f18-4771-9618-de071fc68c20`은 `VALID / READY_FOR_BETA_TESTING`이며 `ShotGuide Internal` association POST 204 후 그룹 86개 빌드·테스터 1명 API 확인.
- Chrome에서 90913 `테스트 중 / 90일 후 만료`, Internal 86개 빌드·테스터 1명 화면을 직접 확인했다. 테스터 설치 버전은 90912이므로 90913 client 설치·실행·실촬영은 아직 별도다.
- 배포 전 모델 184 실행/2 skip/0 fail, UI 7/0 및 리뷰 보완 후 영향 UI 3/0 통과. 회전 하위 메뉴를 연 채 대상 영상 모드로 바꿀 때 root로 복귀하도록 보완했다. 상세 근거는 `test.md`와 `build/validation/TFBLD913A1/`에 있다.

## 2026-09-13 ROTMN913A1 최신 변경

- Video·Slow Motion·Time Lapse·Cinematic의 센서 플로팅 메뉴에서 Rotation 항목만 제거했다. Photo·Portrait·Multi Camera·Multi Photo·Creator의 Rotation과 preview/저장 방향 알고리즘은 유지했다.
- Simulator UI 검증은 대상 모드+Photo 3 pass, Multi Camera 독립 Rotation 1 pass, 실패 0. 근거는 `build/validation/ROTMN913A1/`이며 상세는 `test.md`다. 이번 변경은 미커밋이고 배포 요청은 없었다.

## 2026-09-13 MICWF913A1 최신 변경

- 일반 Video Enhanced가 Front/Rear/Omni 실제 3개의 MultiCam audio port와 첫 live sample을 모두 확보한 경우에만 녹화를 시작하도록 수정했다. 없는 입력을 복제하지 않으며 미지원 포맷/입력은 명시적으로 막는다. 외장·Off 정책은 유지했다.
- 자동 검증: models-r2 184 실행/2 skip/0 fail, 최종 외장 route 보완 focused-r2 1 pass, fusion-r1 2 pass, ui-r3 1 pass, 기존 파형 ui-regression-r1 2 pass. 세 live 카드 PNG는 `build/validation/MICWF913A1/ui-r3-attachments/`에 있다.
- Simulator는 실제 마이크 증거가 아니다. temp.md의 MICEN913A1/MICWF913A1 통합 실기기 청취·route/PTS·A/V sync 게이트를 유지한다. 이번 변경은 미커밋이며 배포 요청은 없었다.

## 2026-09-13 TMPIN913A1 최신 우선 계약

- 후속 완료: 브라우저 인증 복구 후90912 `테스트 중`·Internal85빌드/테스터1명 및 테스터 화면 직접 확인. 아래 로그인 대기는 해소됐다. 테스터 설치 표시는90911이므로90912 client 설치/실촬영은 미확인. 배포 재실행 없이 temp.md의 남은 실기기 검증만 진행한다.

- 배포 최신: source `e636a051946e99c52586ece151c76228f5eb9bcd` main push, 90912 archive/upload/VALID 및 ShotGuide Internal POST204/IN_BETA_TESTING 완료. build `2ddb3507-e900-4dd4-8f07-5b87419ce974`, 그룹85빌드·테스터1명 API 확인. **브라우저 세션 만료로 로그인 요청 중**이므로 재로그인 후 그룹 build/tester 화면 readback만 이어서 수행한다. 같은 소스를 재배포하지 않는다. 실기기 unavailable이며 client 설치/실촬영은 별도다.

- 대표님이 사진·영상 원본+LUT 저장을 모두 확인하고 유지 승인했다. 아래 과거 Processed Only 강제 문구는 폐기하며, 실제 선택된 저장 옵션을 보존한다. 색감 일괄 변경 금지.
- 승인 실행: 수평잠금 readiness/업스케일 없는 자동 출력 crop/선택 입력 해상도 최대 FPS, 독립 DualAspect 저장 회전, HUD 선택 편집, Creator Prompt Top/Bottom/Side. 기존6개 패키지 재사용, 새 의존성 없음. main 단일 builder·Luna xHigh 병렬, 임시 브랜치 없음.
- 90912 소스 검증 완료: models-r4 314 pass/2 skip/0 fail, CameraPreviewKit3/CameraOverlayKit7 pass. ui-r3의9 pass + orientation-r7의 좌/우 가로1 pass로 대상 UI10개 검증 완료. Creator keyboard/회전/HUD handle 결함 수정 및 Simulator 방향 stale 재시작·AX 경계 오차0.5pt 처리를 test.md에 구분 기록했다. 다음은 main push 및 TestFlight ShotGuide Internal API/브라우저 build/tester readback이다.
- iPhone14Pro/iPad/Watch unavailable. 자동 PASS와 Core Motion·센서·Photos/TestFlight-client 실촬영 PASS를 구분한다.

## 아래는 이전 배포 이력 — 최신 계약을 대체하지 않음

## 2026-09-13 통합 실행 최신 상태

- 대표님 인터뷰·전체 실행 승인에 따라 LUT 최종본 저장/유휴 합성, Portrait/Cinematic 인물·배경 독립 LUT, Video Horizon Lock, HUD 개별 편집, Creator Prompt·TXT/MD, MultiPhoto 해상도 통합을 구현했다. 아래 과거 원본 우선 저장 계약은 이번 `Processed Only` 최종본 계약으로 대체된다. 기존 Photos 항목은 삭제하지 않는다.
- main 단일 checkout, Luna xHigh 병렬 검토. 기존 MICEN/MODSN/LAYMN 변경도 보존해 배포했다. **source b7942de / TestFlight 1.0.0 (90911)** archive·서명·업로드·VALID·ShotGuide Internal 연결 완료. 후속 문서 커밋이 있으므로 HEAD는 직접 확인한다. 동일 source를 재배포하지 않는다.
- `build/validation/TMPEX913A1/models-r4.xcresult`: 303 실행 / 2 skip / 0 실패. Photo 실제 LUT 픽셀·region·멱등성, Horizon native 크기/450도/오디오/pause 시간축, HUD 저장 배치·지도 cache 검증 포함. 지도는 foreground에서 준비·영속화하고 background에서는 CPU만 사용한다.
- 최종 `models-r5.xcresult`: 307 실행 / 305 pass / 2 skip / 0 fail. `ui-r3.xcresult`: 9 pass / 0 fail. HUD `.position` 뒤 전체 화면 hit region을 제거하고 global drag delta 적용 후 개별 드래그/핀치/재실행 복원 통과. 멀티포토 최종 recentResult 및 fallback의 출력 정책·정확한 LUT cube snapshot 보존도 수정·검증했다. 실패 이력과 최종 스크린샷을 보존한다.
- iPhone 14 Pro/iPad/Watch unavailable. 실제 센서 LUT·HDR/SDR 색감, 프레임/마이크/저장 시간, Core Motion 수평잠금, TestFlight-client 설치는 별도 기기 검증으로 남긴다.
- build ID `2c5179b8-09fe-4c88-bda2-831215d1dd09`, Internal group `6a07ae25-4122-4f8d-b215-16874a39683b`. API `IN_BETA_TESTING`, 브라우저 **90911 테스트 중 / 90일 후 만료**, 그룹 84개 빌드·1명 확인 완료. 테스터 설치는 90910으로 90911 client 설치/촬영 검증은 별도다. 다음 단계는 기기 연결 후 temp.md의 물리 검증이며 추가 배포는 요청 없이 수행하지 않는다.

## 이전 LAYMN913A1 / LAYMR913A2 기록

## 2026-09-13 상단 레이아웃 통합 최신 상태

- `MPLAY913A1`: MultiPhoto의 Three rear cameras 등 레이아웃 메뉴에도 Custom Layout 통합 완료. 첨부 화면의 별도 플로팅 버튼은 최신 로컬 소스에서 제거됐다.
- Custom Layout을 Portrait on Top / Equal Split 등의 상단 레이아웃 메뉴에 통합했다(Overlay/Grid 메뉴 아님). 플로팅 버튼·위치/드래그 코드와 상단 swap만 제거, 사용자 레이아웃·하단 flip·지도/HUD·PIP mask 보존.
- MultiCam/DualAspect/MultiPhoto, 기존 custom 편집·완료·리셋·프리셋 복귀 연결 및 메뉴 z-order 보완. 최종 `build/validation/LAYMN913A1/ui-r2.xcresult`: 앱 컴파일·UI 3 pass / 0 fail / 0 skip, exit 0, screenshot 육안 확인. 실기기/배포 미실행.
- MICEN/MODSN 기존 변경 포함 main 작업 트리에 미커밋 상태. 이번 iOS 컴파일에는 MODSN도 포함되나 스냅 손맛 실기기 검증은 별도다.

## 2026-09-13 MODSN913A1 최신 상태

- 모드 스냅 threshold 28%, touch jitter 10% 제외, 짧은 flick 한 칸 제한, 긴 드래그 유지, 실제 rail 88pt 전달, spring 0.12초/damping 1 적용. 패키지 interaction 테스트 10 pass / 0 fail / 0 skip, exit 0; 상세 test.md.
- 기존 MICEN 변경과 함께 main 미커밋 상태. iOS 앱 빌드·실기기 손맛·배포 미실행. temp.md에는 물리 검증만 남겼다.

## 2026-09-13 MICEN913A1 최신 상태

- 일반 Video 전용 `Enhanced Microphone Mode` 구현 완료. 기본 Off·선택 저장·녹화 중 잠금, Front/Rear/Omni 가용 입력 위젯, 실시간 voice-first stereo AAC 기본 트랙, 외장 입력 우선·중복 방지, Off의 실제 전후면 microphone data source 선택을 반영했다.
- 같은 영상 센서를 사용하는 MultiCam 오디오 그래프이며 선택 영상 포맷이 지원되지 않거나 리소스가 부족하면 표준 세션의 단일 입력으로 내려간다. 영상 해상도/FPS를 다중 마이크 때문에 낮추지 않는다. native video buffers 및 추천 codec 설정을 사용하고 기존 LUT/원본 저장 흐름은 유지하되 Enhanced 사후 denoise는 중복 실행하지 않는다.
- `models-r4.xcresult`: 252 pass / 2 skip / 0 fail. `ui-r3.xcresult`: 1 pass / 0 skip / 0 fail. 모두 exit 0, 근거 `build/validation/MICEN913A1/`, 상세 test.md. iPhone/iPad unavailable로 실기기 청취·방향·HDR/FPS·저장 시간·외장 재연결은 temp.md에 남겼다.
- 현재 main HEAD `183fb3e`; MICEN 변경은 커밋하지 않은 작업 트리에 있다. 이번 승인에는 커밋·푸시·TestFlight가 없어서 수행하지 않았다. 기존 90910은 이 기능을 포함하지 않는다. 아래 TFREL913A1은 이전 배포 기록이다.

# 이전 인계 — TFREL913A1

갱신: 2026-09-13 KST. 이 절이 아래 9/10 보관 기록보다 우선한다.

- 사용자 승인: 원본 우선 저장, 촬영 시점 LUT/레이아웃 snapshot, 유휴 BGProcessingTask 후처리, 실제 Photos 원본 파일명 흑백 MOV 표시, 자연스러운 색상 계약, temp.md 전체 실행·리뷰·main push·TestFlight. 600초/5회/발열 검증의 과거 보류는 해제됐다.
- 원본 journal을 UI 세대 정리보다 먼저 저장하며, 취소된 촬영 작업에서도 원본 저장을 마친다. 큐 저장 실패는 기존 native Photos pending-store 경로로 복구한다. 배터리 유휴 처리는 허용하고 저전력/심한 발열은 보류한다. 실행 시점은 iOS가 정한다.
- 배포 소스 **main b008d6d**, **TestFlight 1.0.0 (90910)** 업로드·처리 완료 및 ShotGuide Internal API 연결/readback 완료. build ID `3ec0357c-df40-4949-ba6a-1c8abedd6a44`, `VALID / READY_FOR_BETA_TESTING`, 그룹83개 빌드/1명. 후속 문서 커밋이 있으므로 최종 HEAD는 직접 확인한다. 같은 소스를 중복 배포하지 않는다.
- BOTTOM913A 하단 위치, MCFIX913B1 실제 해상도·재선택·native-size 출력·preflight 전환, COLPTH913A 일반/멀티 공통 색상 경로·중복 gamma 제거 포함. 최종 `build/validation/COLPATH913A/models-r2.xcresult` 241pass/2skip/0fail 및 ui-r1 2pass/0fail, 모두 exit0. 배포 근거는 `build/validation/TFREL913A1/`.
- `build/validation/CAMTUNE913/models-r11.xcresult`: 247건 중 245 성공·2 skip·실패 0, exit0. 취소 상태 원본/LUT 저장 회귀 포함. `ui-r3.xcresult`는 5/5 성공, exit0. 합계 250 성공·2 skip·실패0.
- iPhone14Pro/iPadPro unavailable: 실기기 색감·저장 시간·Photos 복구·잠금 중 유휴 합성·600초/5회/발열·TestFlight-client 검증은 남아 있다. 모델 테스트로 이를 완료 처리하지 않는다.
- 후속 ㄱㄱ에서 Chrome 로그인 복구 및 **90910 그룹 빌드 `테스트 중 / 90일 후 만료`, 그룹83개 빌드·테스터1명 화면 readback 완료**. 테스터 설치 버전은90909이므로90910 client 설치·실행 및 실기기 동작은 별도 확인한다. 최종 기록은 `test.md`.
- main 단일 워크트리, Luna 병렬, SOL 금지, 공유 `/tmp/.taption-build.lock` 준수. 원본/실패 staging/검증 로그/xcresult/archive 보존. 미완료 항목은 `temp.md`, 검증 이력은 `test.md`.

---

## 2026-09-10 보관 기록 — HAND0910A1 (현재 상태 아님)

갱신: 2026-09-10 KST. 아래 내용을 새 채팅에 전달하세요.

---

`/Users/u_mo_c/Documents/taption cam`의 ShotGuide 작업을 이어가세요. 먼저 `AGENTS.md`, `NEXT_CHAT_PROMPT.md`, `temp.md`, `test.md`, `docs/development-validation.md`를 읽고 Git·기기 상태를 확인하세요. 이 인계만으로 temp.md 전체 실행이나 추가 배포를 시작하지 말고, 다음 사용자 요청 범위에 맞춰 진행하세요.

## 현재 완료 상태

- 마지막 배포 소스 커밋: `8011c2224a2eecd8c34262e501292698aeefd57b` — MultiCam preview pool starvation 수정과 `CAM0909B01` 출력 수정, 빌드 90902.
- 배포 기록 커밋: `23360c6da85e81e6ec71bb774be3aa3ee6ceacc7`. 이후 인계 문서 커밋이 있으므로 최종 HEAD는 직접 읽으세요.
- main 단일 워크트리. 인계 전 main push 및 원격 일치·clean 확인. 새 채팅에서도 `git status --short --branch`, `git rev-parse HEAD origin/main`, `git worktree list`, 필요 시 fetch로 재확인하세요.
- TestFlight **1.0.0 (90902)**: 업로드 완료, API **VALID / APP_STORE_ELIGIBLE / READY_FOR_BETA_TESTING**, `ShotGuide Internal` 연결 완료.
- ASC app `6804921457`, build `19620731-89bd-4c1b-810b-2c852fbd7ecc`, internal group `6a07ae25-4122-4f8d-b215-16874a39683b`.
- API readback은 그룹 75개 빌드 중 90902 포함, 내부 테스터 1명 `INSTALLED`입니다. 브라우저 그룹/테스터 화면 readback은 Apple 재로그인 필요로 미완료이며, 90902 TestFlight-client 설치·실행·터치/렌더도 아직 확인하지 않았습니다.
- archive: `/Users/u_mo_c/Library/Developer/Xcode/Archives/2026-09-10/ShotGuide-build90902-MCLOG0910A.xcarchive`.
- 배포 근거: `build/validation/MCLOG0910A/`. archive·서명·upload 종료 코드 모두 0. MapLibre/OpenCV 공급 프레임워크 dSYM 누락 경고는 로그에 보존.

## 직전 MultiPhoto 수정 MPFIX0909A

- 활성 미리보기 포맷만 보던 해상도 목록을 지원 MultiCam 포맷 기준으로 수정.
- 요청 크기와 비율을 만족하는 촬영 포맷 선택, 이전 촬영 그래프 재사용 시 새 해상도 지원 여부 확인.
- 유효하지 않은 저장 설정 보정, 합성 출력은 기준 센서의 선택 해상도 사용.
- 센서별 선택 비율을 미리보기·그리드·초점 영역에 전달. 같은 비율에서 픽셀 수만 바뀌면 구도가 같은 것은 정상.
- 원본 CVPixelBuffer의 색상 태그로 Core Image 입력 구성, 불필요한 추가 flip 제거. HDR이 실제 원인이라고 확정하지 않음.
- XCTest: 시뮬레이터 **6 실행/6 성공/0 실패/0 건너뜀**, iPhone 14 Pro **2 실행/2 성공/0 실패/0 건너뜀**, 각각 종료 코드 0.
- 실기기에서 1920×1440 및 2560×1920 선택 후 Photos 실제 픽셀 일치, 다섯 레이아웃의 설정/센서 메뉴 검증 통과.
- 근거 `build/validation/MPFIX0909A/processing.xcresult`, `device-r2.xcresult`. 첫 UI 실행은 잘못된 모델 scheme으로 exit 70; 올바른 ShotGuideUITests scheme 재실행이 최종 결과.
- 실기기 테스트로 개발 빌드 설치 후 일반 실행 PID 17173 확인. 이는 TestFlight 90901 설치 증거가 아님.
- Luna xHigh 리뷰: 예산 초과는 순차 촬영 fallback으로 재시도함을 확인. 확정 고심각도 회귀 없음. 최대 해상도 동시 촬영 가능성을 보장하지 않음.

## 이번 배포에 포함된 CAM0909B01 및 MCLOG0910A

- RESOUT0910 구현: 백그라운드/thermal deferred DualAspect 저장이 원본만 재저장하지 않도록 녹화 설정·회전·LUT·저장 정책을 journal에 보존하고, foreground retry에서 세로/가로 처리본을 만든 뒤 Photos에 저장합니다.
- Panorama는 선택 사진 해상도를 최대 픽셀 제한으로 적용하고 업스케일하지 않습니다. Spatial Video는 요청 해상도에 맞는 지원 포맷을 선택하며 모드별 해상도 설정을 복원합니다.
- iCloud 최신 세션 `74531F14-744A-4310-B866-3D489DA4B060`에서 `camera_preview_buffer_copy_failed` 1,752회, pool `maximum=3/preallocated=1`, preferred buffered frames 6, LUT 입력 지연 약 9–12초를 확인했습니다. 녹화 writer 샘플은 정상 완료되어 graph/writer가 아닌 preview buffer starvation으로 확정했습니다.
- 수정: `CameraSensorDriver` 기본 bounded pool 최대 6, MultiCam 리소스 계획은 기기 권장값을 반영해 최소 4·최대 8로 제한. HW-only 기본 정책과 명시적 SW+HW 분기는 변경하지 않았습니다.
- 회귀 XCTest `build/validation/MCLOG0910A/pool-tests-r2.xcresult`: **3 실행 / 3 성공 / 0 실패 / 0 건너뜀**, exit 0. iPhone은 현재 `devicectl` 상태가 `unavailable`이라 수정 빌드의 실기기 preview/touch/render는 미완료입니다.

## 남은 우선 항목

1. `MPFIX0909A` / `COLMATCH71`: 모든 센서에서 실제 미리보기·저장 구도/색상, Apple 기본 및 LUT 선택·강도·해제 비교. 합성 픽셀 테스트를 육안 실기기 PASS로 대체하지 마세요.
2. `RESOUT0910` / `MCLOG0910A`: 구현·main push·90902 업로드·API Internal 연결은 완료됐지만, 실기기 출력·재진입 readback과 browser group/tester 화면 readback은 남아 있습니다. fallback/사진·영상 적용값은 source audit와 physical output evidence를 분리하세요. MultiPhoto의 이전 설정 불일치/합성 크기는 MPFIX0909A에서 수정됐습니다.
3. 촬영 후 재진입/백그라운드 복귀, MultiPhoto 실제 연속 AF, Multi Camera 프레임 유지/LUT 녹화 전후, ProRAW 리뷰, Photos 권한 거절 후 복구 등은 temp.md와 test.md의 개별 근거를 대조하세요.
4. temp.md의 과거 “아이폰 연결 대기”는 당시 상태입니다. 최신 2개 테스트가 닫은 범위와 남은 범위를 구분하세요. 다섯 레이아웃 메뉴 및 두 해상도 실제 저장은 완료입니다.
5. **600초 녹화·동일 조건 성능 5회·장시간 발열 측정은 사용자가 보류**했습니다. 임의 재개하지 마세요. iPad `DUSET90501`/`XCURE90501`도 유지하세요.

## 사용자 계약과 작업 규칙

- 대표님으로 호칭하고 간단한 한국어로 보고. 요청 ID는 영문+숫자 10자리.
- 새 요청은 temp.md에 원인/해결안을 기록. ㄱㄱ 또는 전체 진행 시 해당 범위를 실행하고, 실질적 모호함만 객관식 인터뷰. 완료 항목만 제거하고 test.md에 근거 보존.
- 추가 브랜치·워크트리 금지. dirty 변경과 다른 작업 소유권을 먼저 확인. 공유 파일은 순차 통합.
- 병렬 작업이 필요하면 Luna xHigh, SOL/고속 모델 금지. 커밋·push는 주 담당자만.
- 빌드/XCTest/기기 사용은 `/tmp/.taption-build.lock` 아래 직렬 실행. 기존 helper: `/Users/u_mo_c/Documents/taption studio/ios/Scripts/build_lock.sh`. 살아 있는 owner를 중단하거나 lock을 삭제하지 마세요.
- 사진 FPS 숨김, 낮은 해상도 More…, 영어 메뉴, 센서 메뉴 실제 적용값, 미리보기 저장 구도 보존.
- Custom 레이아웃은 미리보기 전용이며 저장 구도를 바꾸지 않음. 동일 센서 정책은 Full View / Landscape Source; 과거 Auto-only 초안보다 최신 계약 우선.
- 녹화 시작 파일 크기 고정, 방향 보정과 필요한 검은 여백 허용. 작은 crop 확대를 네이티브 4K로 표시하지 않음. 오디오 0.35초 허용 오차 완화/무음 삽입 금지.
- 외부 API와 불필요한 UI를 임의 변경하지 마세요. 확인되지 않은 색상 문제를 임의 대비/채도 보정으로 숨기지 마세요.
- 실패 촬영 원본·로그·xcresult·archive는 보존. 공유 DerivedData와 다른 작업 파일을 정리 대상으로 삼지 마세요.
- 배포 시 새 앱 소스가 있을 때 main push 후 해당 커밋 archive/upload. 완료된 동일 소스를 중복 빌드하지 마세요. TestFlight는 처리 완료 + ShotGuide Internal 연결 + API/브라우저 빌드/테스터 노출을 확인.
- 개발 설치, TestFlight 그룹 공개, TestFlight 클라이언트 설치, 일반 실행, 실제 촬영 품질은 각각 별도 완료 기준.
- 자격증명은 기존 환경에서 재사용하되 값 출력/문서 기록 금지.

## 재개 명령 참고

```sh
git status --short --branch
git rev-parse HEAD origin/main
git worktree list
xcrun devicectl list devices
```

기기 ID/잠금/버전은 새로 읽으세요. Simulator 모델 테스트 scheme은 ShotGuide, UI 테스트 scheme은 ShotGuideUITests입니다. 최종 xcresult의 실행/성공/실패/건너뜀 수와 종료 코드로 판정하세요.
