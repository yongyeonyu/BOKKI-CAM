# ShotGuide 현재 검증 기록

## CRLAYT1006 — 마이크·카메라 플로팅·상단 그룹 배치 (2026-10-06)

- 결과/원인: 마이크 dock 상단의 기존63pt와 모드 메뉴52pt 차이11pt를 제거. Creator 싱글 전체 화면 preview의 하단 모서리가 flip과 겹치던 위치를 프롬프터/조작부를 제외한 camera pane으로 제한. codec/status/gear의 서로 다른 intrinsic width·개별 padding을 동일 슬롯과 대칭 inset으로 교체.
- 구현: CameraUI 공통52pt 기준선·세로 마이크42pt·좁은 세로 메뉴 leading53pt. 오디오 샘플 도착 전 공간 예약으로 메뉴의 늦은 가로 이동 방지. 새 CameraPreviewMenuPlacement가 실제 preview∩available camera frame 안에44pt control/4pt inset을 계산하고 메뉴 popover trigger와 hit shape도 같은 점 사용. Creator 싱글 overlay/independent에 공통 적용하며 top/side prompt에서는 해당 빈 camera pane을 선택. codec/status/gear는38pt씩·간격6pt·좌우8pt, 그룹142pt. 편집 normalized 좌표/scale·촬영/저장 포맷·화질은 변경하지 않음.
- 호스트: CameraPreviewMenuPlacementTests **3PASS/0FAIL**, 네 canvas × 세 prompt layout × 세 physical pose **36조합** 및 일반 preview/교집합/작은 pane. CameraUIContractTests **7PASS/0FAIL**. 기존 placement/test/layout 계약의 유효 근거를 재사용하며 새 capsule/예약 metrics는 최종 native에서 검사. 최초 OR filter의 본문0건은 성공 집계 제외.
- 최종r7: iOS build-for-testing **성공23.620초**, source416 SHA drift0. iPhone11 Pro(iOS27.0.1)와 iPhone18 Pro Max(iOS27.2 beta)의 CameraChromeLayoutTests 각각 **4PASS/0FAIL/0SKIP**, 실행 wall time14.204s/11.453s. production mode row·마이크·상단 그룹을 UIWindow에 실제 렌더하고 픽셀로 확인. 플로팅 검사는 production overlay 안의 대표44pt 버튼이며 sensor menu 기능을 조작하지 않음. 마이크 데이터도 fixture로 hardware 녹음 검사가 아님.
- 픽셀 readback: 11 메뉴bounds=(53,52,314,48),18=(75,52,335,48); 마이크 safeTop46 fixture에서bounds=(3,98,42,96). 플로팅 clear camera=(0,140,350,280), 버튼=(302,372,44,44)로 우측/하단4pt. capsule은11 x225/18 x290·폭142·높이38·화면 우측8pt; HEVC/H264와 status/gear의 glyph 중심 간격44pt 부근 및 좌우 내부 inset 검사. exported PNG도 직접 열어 확인. 별도 fixture 사이의 safeTop이 다르므로 원시 y값52/98을 서로 비교하여 오류로 판정하지 않음.
- 보존: 최종r7 native 전후 및 정상 앱 실행 후 양 기기 설정/모드 semantic 변화0. 11 초기 startup pending=true는 안정화 후false. 기존18 합성 큐는 r3 최초부터 r7 정상 실행까지 컨테이너 경로와 dictionary key 정규화 후 변화0. 더 이른18 r3→r6의 설정14키/모드2키 변화(dualCapture→Creator single 포함)는 중간 after-r3 snapshot이 없어 원인을 확정하지 못함; 현재 선택을 보존하고 임의 복원/초기화하지 않음. 최종0변화와 구분한 전체 관찰을 final-preservation.json에 기록. 이번 fixture는 새 촬영·Photos write/delete/download를 수행하지 않음.
- 실패/제외: r1/r2/r4의 test wiring/타입/함수 shadow 컴파일 오류는 수정 후 r7 통과. r3의 public accessibility enumeration은 빈 결과로6assertion 실패하여 실기기 픽셀 렌더로 교체, 실패 근거를 보존. 기존 UI automation enabling 실패 접근은 재실행하지 않음. 11 diagnostics copy는 처음과 올바른 camera-latest 재시도 모두 error7000·20,000,000바이트 partial이므로 유효 로그로 사용하지 않음; 잘못된 diagnostics.jsonl 경로 시도도 별도 실패 기록. native UI 픽셀 검사는 로그의 완전 수집과 구분.
- 리뷰/남은 수락: 독립 readonly 리뷰에서 지적한 375pt 마이크/모드 메뉴 충돌 위험을 leading53pt+native 픽셀로 처리. 상단 prompt에서 '무조건 prompt 위'로 이동하지 않고 빈 camera pane을 사용하여 하단 flip과 분리. 실제 Creator 전체 촬영 화면에서 세 배치와 터치는 사용자 확인 대기이며 설치/native fixture 성공으로 대체하지 않음. temp ID 유지. 다른 요청/WIP 보존, 시뮬레이터/Git commit/push/TestFlight 없음.
- 실행: `swift test --package-path ShotGuideCameraKit --jobs 4 --filter CameraPreviewMenuPlacementTests`; `swift test --package-path ShotGuideCameraKit --jobs 4 --filter CameraUIContractTests`; `python3 /private/tmp/SG2801-devlogs/CRLAYT1006/run-validation.py build r7`; `python3 /private/tmp/SG2801-devlogs/CRLAYT1006/run-validation.py native 18 final-r7 r7`; `python3 /private/tmp/SG2801-devlogs/CRLAYT1006/run-validation.py native 11 final-r7 r7`; `python3 /private/tmp/SG2801-devlogs/CRLAYT1006/return-normal.py r7 final-r7`; `python3 /private/tmp/SG2801-devlogs/CRLAYT1006/export-results.py final-r7`. 전체 literal argv는 commands.txt.
- 산출물: `/private/tmp/SG2801-devlogs/CRLAYT1006/validation-result.json`, `final-preservation.json`, `final-source-readback.json`, `review-resolution.json`, `request-source-changes.json`, `request.own.patch`, `source-build-r7.json`, `11-/18-final-r7.xcresult`, 각각 attachments/manifest.json·PNG·pixels-readback.txt, `layout-review.md`, `host-placement-r2.log`, `host-contract-r3.log`, `build-r7.log`.

## CINALB1006 — 앨범의 iCloud 오표시·로컬 재생 준비 (2026-10-06)
- 원인 확정: local-only (`networkAccessAllowed=false`) 요청도 공통 progress view가 무조건 Loading from iCloud로 안내. 동일 asset의 준비 중 load 재호출은 기존 poster/video 요청을 취소·재시작. requestAVAsset의 audioMix도 버리고 새 AVPlayerItem을 생성하던 코드 확인. 실제 사용자의 느린 episode에 중복 호출이 발생했는지는 기존 로그에 elapsed 이벤트가 없어 단정하지 않음.
- 변경: CameraCore PhotoLibraryLoadPhase로 local preparing / 실제 Photos download progress / cloud-only를 분리. cloud-only 결과에서만 Download 버튼. `.current` + `.highQualityFormat` requestPlayerItem으로 Photos의 편집·오디오 믹스 포함 item을 그대로 사용. in-flight/ready 재사용, stale generation 차단, ready/failed KVO, parent page가 stop 소유, poster는 local-only. Photos fetch를 main actor 밖으로 옮기고 page는 asset ID로 유지. 이미지 prefetch는 load 옵션 일치·이웃 차분 start/stop·viewport/종료 처리. 앱 자체 transcode/file copy/화질 축소 없음. openPhotoLibrary()는 원래 camera.stop() 후 열어 camera lifecycle은 변경하지 않음.
- 공통 검증: host PhotoLibraryLoadPhaseTests **3 PASS / 0 FAIL**. iPhone11 Pro (iOS27.0.1) native **7 PASS / 0 FAIL / 0 SKIP**; iPhone18 Pro Max (iOS27.2 beta) native도 **7 PASS / 0 FAIL / 0 SKIP**. 각 6건은 중복·cloud-only·로컬 실패·취소·교체·failed KVO 회귀이고, 별도 1건은 기존 ShotGuide Photos 영상3개씩 current/high quality 재생과 AVPlayerItemVideoOutput 실제 frame을 확인. 새 촬영/Photos write/delete/iCloud 다운로드 없음.
- 시네마틱 추가 검증: 최근96개 video 이내의 ShotGuide 리소스만 read-only로 확인. 식별 시 `.original` metadata만 읽고 실제 재생은 `.current` 고화질을 사용. 18 Pro Max에서는 51번째 후보가 **native Cinematic**이며 **1 PASS / 0 FAIL / 0 SKIP**, request→ready **0.0635s**, 실제 decode1080×1440 (Photos raster와 일치). 요청/다운로드/출력 format을 바꾸거나 프레임 캡처를 새 영상으로 저장하지 않음. 11 Pro는 해당 bounded window에 샘플이 없어 추가 1건 **SKIP**이며 성공에 포함하지 않음. 합계 native는 11 **7 PASS+1 SKIP**, 18 **8 PASS+0 SKIP**. 18 frame은 렌즈가 흐릿한 장면이라 시네마틱 시각적 효과의 강도/정확성 비교 근거로 쓰지 않음.
- 성능: 일반/dual 샘플의 request→ready 중앙값은 11 새0.1111s / 기존AVAsset0.1647s, 18 새0.0977s / 기존0.0700s. 순서를 교차했지만 cold/cache 영향이 있으므로 보편적인 속도 향상 비율을 주장하지 않음. 최적화는 중복 준비 취소 제거·main DB fetch 분리·prefetch 재사용이며, 느리다고 신고한 바로 그 시네마틱 clip의 UI 시간은 사용자 확인 필요. 시네마틱0.0635s도 metadata 식별 후 측정한 해당 샘플 수치임.
- 최종 빌드/재사용: r4 test build 성공(4.60s), source413 hash drift0. r3는 test-only enum `.unadjusted` 오기 컴파일 오류이고 SDK video version `.original`로 고쳐 r4 통과. r2→r4 변경은 추가 시네마틱 test 한 개뿐; 이를 제거하면 r2 test-file SHA가 정확히 복원되어 기존 host3/native7 per phone 재사용 근거 확인. 앱/패키지 source 동일. 두 기기 정상 앱 실행, 설정/모드 프로필 의미 변화0, 18 기존 듀얼 큐도 변화0. 이전 11 startup pending transient는 안정화 후 False 확인.
- 남은 화면 수락: 18 수정 앱에서 시네마틱 짧게 촬영→앨범 열기 사용자가 직접 확인 요청. 이전 양 기기의 UI automation enabling 타임아웃 접근은 반복하지 않음. real iCloud-only 다운로드는 실행하지 않았고 adapter 회귀로 분리 검증. 해당 사용자 clip/전체 UI 수락 미완료로 temp ID 유지. 시뮬레이터·Git commit/push·TestFlight 없음.
- 리뷰: independent Photos API 리뷰에서 찾은 progress heartbeat timeout 위험은 r2에서 lastActivity 갱신 순서로 수정, failed KVO 검사 추가. 테스트 로그 MapLibre MDB_MAP_FULL/Watch 미설치 경고는 별도 관찰이고 Photos 검사 실패와 혼동하지 않음.
- 실행: `swift test --package-path ShotGuideCameraKit --jobs 2 --disable-sandbox --filter PhotoLibraryLoadPhaseTests`; `python3 /private/tmp/SG2801-devlogs/CINALB1006/run-validation.py build r4`; `run-validation.py native 11 final-r2 r2` / `native 18 final-r2 r2`; `native 18 cinematic-r4 r4 testPhysicalCinematicPhotosPlayback` / `native 11 cinematic-r4 r4 testPhysicalCinematicPhotosPlayback`; `return-normal.py r4 cinematic-r4`. literal argv와 install/summary/export 명령은 commands.txt.
- 산출물: `/private/tmp/SG2801-devlogs/CINALB1006/validation-result.json`, `r4-validation-reuse.json`, `11-/18-benchmark-summary.json`, `*-final-r2.xcresult`, `*-cinematic-r4.xcresult`, 각 attachments/manifest.json, `album-api-review.md`, `source-build-r4.json`, `cinematic-r4-normal-state-readback.json`, `cinematic-r4-queue-preservation.json`, 각 요청 파일 *.own.patch. 프레임은 실제 디코딩 track raster이며 full album UI 수락을 대체하지 않음.

## APRDET1006 — 조리개 정밀 조절·iris 표시 (2026-10-06)

- 구현: 상단 조리개 팝업의 중복 `f f/`·고정 아이콘을 제거했습니다. 소수 둘째 자리 표시, 0.01 f-number 단위의 ± 버튼(44pt·길게 누르면 반복), 전체 범위 슬라이더와 범위 끝값 표시를 기존 CameraUI 모듈에 공용화했습니다. 작은 f값에서 iris 구멍이 크게 열리고 큰 f값에서 닫히며, 상단 메뉴·인물·시네마틱에서도 같은 컴포넌트를 사용합니다. OFF/녹화 중 제한과 기기의 HW/SW 선택·실제 조절 범위는 유지합니다.
- readback: 화면의 주 값은 현재 요청값입니다. 실제 적용값이 다르면 `Applied f/…`를 별도로 표시합니다. 하드웨어 setter 뒤 150ms 간격 최대 두 번의 상태 재확인과 await 전/후 최신 mode/lens/position/f/enabled 검사를 추가해 이전 요청이 새 상태를 덮지 않게 했습니다. 물리 조리개의 실제값은 SDK 계약상 요청값과 정확히 같지 않을 수 있으며, 수동 노출 조합 미지원과 정확한 물리 효과 검사는 별도입니다.
- 검증: 최종 r4 build-for-testing 성공(20.850초, 410 source SHA drift0). r4는 기존 popup UI 시험의 높이 기대값만260pt로 갱신했으며 앱/패키지/native fixture 소스는 r3와 같아 r3의 실제 기기 근거를 재사용합니다 (`r4-native-validation-reuse.json`). CameraUI 순수 정책 실제3PASS/0FAIL(끝값·두 자리 정밀도·역수 iris 크기·비정상/고정 범위). iPhone11 Pro iOS27.0.1 / iPhone18 Pro Max iOS27.2 beta native fixture 각3PASS/0FAIL/0SKIP. 각 기기에서 1.4…16과 1.48…4 범위의 open/middle/closed iris 픽셀을 비교했으며 켜진 blade 픽셀은 `[3976,7072,7168]` / `[3976,6760,7168]`로 구멍이 닫힘을 확인했습니다. 패키지 정책 SHA가 같아 host 검증은 재사용했습니다.
- 제한: 위 native는 실제 기기에서 공용 SwiftUI 그림·텍스트·패널 크기를 렌더링하는 fixture입니다. ImageRenderer의 UIKit Slider는 placeholder로 그려져 실제 팝업/슬라이더 화면 근거로 사용하지 않습니다. 두 기기의 XCUITest는 `Timed out while enabling automation mode`로 초기화 실패해 조리개 버튼 검사 본문 실행0건입니다. 실제 터치·팝업 배치·지속적 물리 readback·인물/시네마틱 기능 수락을 통과 처리하지 않았으며 사용자가 아이폰18에서 확인하겠다고 응답했으며, 실제 확인 결과는 아직 받지 않았습니다.
- 사용자 확인 중 추가 readback: 아이폰18 Creator 실제 조리개 로그의 범위1.48…4.0, 요청4.0→실제4.0052376의 유효 completion 1건을 확인했습니다 (`manual18-aperture-observations.json`). 빠른 슬라이더 이동의 `sync_seconds=nan` callback은 적용 성공으로 합산하지 않았습니다. ±0.01 버튼/그림의 사용자 확인 결과는 아직 대기이며 physical f-number 동일값으로 통과 처리하지 않았습니다.
- 보존: 두 기기 r3 설치와 일반 앱 실행, 설정·mode profile semantic 변화0, 기존18 처리 큐 semantic 변화0(컨테이너 경로만 정규화). 정상 실행 초기18 `camera.launch.startPending`은 잠시true였다가false로 복귀했고 JSON 문자열3개의 key 순서 변경은 내용이 동일했습니다. 사용자 사진/영상·대기 원본을 삭제하지 않았습니다.
- 근거: `/private/tmp/SG2801-devlogs/APRDET1006/validation-result.json`, `final-preservation.json`, `commands.txt`, `source-build-r4.json`, `request-source-changes.json`, 각 기기의 `*-final-r3.xcresult`와 `*-native-images/manifest.json`, `host-policy-swiftpm.log`, `aperture-runtime-review.md`. 이번 요청 파일만 baseline과 대조한 patch도 같은 폴더에 보관했습니다. host XCTest 독립 실행 시도2회는 framework/discovery 방식 오류로 폐기 판정하고, 실제 SwiftPM 실행3건을 최종 근거로 사용했습니다.
- 실행: `swift test --package-path ShotGuideCameraKit --jobs 2 --disable-sandbox --filter ApertureControlScaleTests`; `python3 /private/tmp/SG2801-devlogs/APRDET1006/run-validation.py build r4`; `install.py r3 11` / `install.py r3 18`; `run-validation.py native 11 final-r3 r3` / `native 18 final-r3 r3`; `return-normal.py r3 final-r3`. 전체 literal argv와 UI 초기화 실패 명령은 artifact의 commands.txt를 따릅니다.

## RTPIPH1006 — 공식 하드웨어 PIP·HUD 실시간 저장 (2026-10-06)

- 결과: 공개 AVFoundation MultiCam 입력→Metal/Core Image 합성→VideoToolbox 하드웨어 인코더→압축 sample MOV 저장을 실제11/18에서 확인했습니다. 녹화 중 PIP와HUD를 함께 인코딩하며 종료 후 영상 전체를 다시 합성·인코딩하지 않습니다. 하드웨어 사용은 요청 플래그만이 아니라 실제 encoder readback으로 판정합니다. Apple 기본 Camera의17 계열 Dual Capture와 공개 API를 구분하고 기종명이 아닌 runtime 능력을 읽습니다. 근거: [Apple MultiCam PiP](https://developer.apple.com/documentation/avfoundation/avmulticampip-capturing-from-multiple-cameras), [VideoToolbox hardware requirement](https://developer.apple.com/documentation/videotoolbox/kvtvideoencoderspecification_requirehardwareacceleratedvideoencoder).
- 수정: production HUD의 지도 누락을 초기 MapLibre 준비와 map/telemetry 동시 게시로 연결했습니다. 실제11의 대기 PCM 미전달은 raw writer의accepted/queued 샘플을 같은 공통 epoch로 전달하여 해결했습니다. 실제18 4K의 첫 프레임 뒤side2 포화는 BGRA 추정 대신 실제 NV12 byte 예약을 callback→pair queue→pending pair까지 보존하는 입력 예산으로 고쳤습니다. 예산64–192MiB/side12 안전 한도를 유지하며 마지막 main frame은 lookahead 없는 종료 flush로 보존합니다. 압력이 예산을 넘거나 필수 효과/색/지도/레이아웃 계약이 불가능하면 원본을 보존하고 명확한 deferred 사유를 남깁니다.

| 최종r12 실제10초 hold | PIP·HUD 저장 | GPU/하드웨어 encoder | 합성·인코딩·Photos decode 프레임 | 종료→전체3개 Photos | 전체 saved-media validator |
|---|---|---|---:|---:|---|
| iPhone11 Pro FHD,1080×1920/약30fps | live completed | A13/true | 330/330/330 | 13.689초 | PASS,3개 모두검은 frame0 |
| iPhone18 Pro Max FHD,1920×1080/30fps | live completed | A20 Pro/true | 351/351/351 | 6.365초 | FAIL:후면 원본 첫검은 frame1. 합성본은0 |
| iPhone18 Pro Max4K,3840×2160/30fps | live completed | A20 Pro/true | 351/351/351 | 5.621초 | PASS,3개 모두검은 frame0 |

- 선택/적용: 모든 최종take는 HW only·HEVC·high·HDR off·Horizon/LUT off이며 입력 포맷 fallback0입니다. FHD target bitrate6,842,880bps,4K27,371,520bps를 유지했습니다. 이것은 encoder 설정률이며 정지 장면의 실제 VBR 파일 평균과 구분합니다. 원본2개+PIP/HUD1개가 Photos에 저장됐고 각 resource의 전체 AVAssetReader decode·오디오1·PTS 역행0·decoded/encoded output PTS 일치를 확인했습니다.11 FHD와18 4K는 전체 검사까지 통과했지만18 FHD의 원본 실패를 합성본 성공으로 덮지 않습니다. 원본11 각331frames/18 FHD352·353/18 4K각352이며 live 합성본은 공통 epoch 이후의330·351·351frames입니다.
- 비용/종료 지연: 입력 peak는11 56,064,960/64MiB·18 FHD37,376,640/188,650,752bytes·18 4K74,701,440/188,650,752bytes이고 finish 후 예약0입니다. steady 약30fps에서100ms 초과 도착 지연·owned copy failure·pressure drain0이며 최대 front/back callback은11 5.84/4.55ms·18 FHD2.77/1.19ms·18 4K3.76/4.28ms입니다. 선택된3마이크 ClearScene 최종 mix는5.975/2.115/2.161초, 압축 영상 passthrough mux는0.227/0.156/0.088초였습니다. live 영상 재인코딩 제거를 즉시0초 Photos 저장으로 표현하지 않습니다.18 4K probe는serious에서297.239초 시작 전 cooldown 뒤fair에서 실행됐으며 제품의noncritical 해상도/품질 축소가 아닙니다. 한 take씩의 관찰이며 일반적인 개선률/장시간 성능으로 확대하지 않습니다.
- 실제 저장 화면:11 PIP Photos 사본12,701,734bytes와18 사본12,989,630bytes를 정확한 크기로 복사해 host에서도HEVC330/351frames·오디오1을 확인했습니다. 각각4초 frame에서 양 카메라, PIP 사각형/원형, 날짜/지표, 하단 fade/위치 화살표·지도 attribution을 직접 확인했습니다. 실내 정지/어두운 근접 장면이며 밝은 움직임·실제 GPS 주행 도로·지도 방향 변경·전체 화면 화질 수락은 별도입니다.18 FHD 후면 첫 encoded frame의 limited-range YAVG17.001/YMAX19, 이후YAVG43 이상을 확인했으므로 이 실패를 단순한 빈 edit segment나 검사 오탐으로 재분류하지 않았습니다. 첫 source frame의 원인은 아직 미확정이며 임의 trim/검사 완화 없음.
- 회귀 검사: 최종r12 TEST BUILD SUCCEEDED21.448초·405source SHA drift0, 두 기기 각각6PASS/0FAIL/0SKIP, 총12PASS입니다. 실제 H264/HEVC8frame main/PIP 픽셀·마지막 프레임·늦은 retry 뒤 파일 보존, queued PCM/raw 공통 epoch, 실제4K planar 비대칭3frame 도착·finish 예약0, MapLibre validGPS snapshot/GPS waiting 전환, 지도 누락의 명확한 fallback 및 기존 realtime/bad synchronization 검사를 실행했습니다.11의4K3frame fixture는 실제4K 카메라 촬영 수락이 아닙니다. 호스트 pairing9+screen quality4, 총13PASS는r5–r12의 동일 정책/테스트 SHA로 재사용합니다. 관계없는 SwiftPM target의 실행0건은 이13건에 더하지 않습니다. native PCM proof는35200samples/RMS5641.159·audible start0.016646초로 기대1/60초와 맞습니다. compressed AAC packet의음수PTS-0.027354는 priming skip2112/MOV edit를 반영해야 하며 최초 host packet-only assertion은 거부하고 실제 audible timeline으로 재검증했습니다.
- 화면 캡처 대안: iOS27 공식 ScreenCaptureKit current-app picker/stream adapter와usage description을 추가했습니다([Apple 문서](https://developer.apple.com/documentation/screencapturekit/capturing-screen-content-on-ios)). Native crop 해상도/비율/SDR 색/FPS/whole-take coverage/선택 mic를 지키고 upscaling으로 성공을 만들지 않습니다.18 r11 FHD의강제 GPU preflight 실패에서는 native preview 크기가 선택 raster보다 작아`rasterBelowSelection`으로 screen 대안이 거부됐습니다. 원본2+deferred 합성1을8.309초에 저장했으나 그take의 전체 validator는검은 source로failed입니다. OS picker/SCStream 실제 성공은 미실행이며 성공으로 기록하지 않습니다. r12의변경은 GPU recorder/test뿐이고 screen adapter/surface/service/quality policy SHA가 같아 이 admission rejection만 재사용합니다. HDR/60fps/외부 오디오·effects/장시간·강제 종료/ScreenCaptureKit 성공의 새로운 수락은 없습니다.
- 이전 실패 보존:11 r9는 초기PCM/side4 포화로live0frames→deferred였고,18 r11 4K는side2 포화로rendered1/encoded0→deferred였습니다. r9·r11 FHD의검은 원본 실패와r5–r8/r10 compiler 오류를 artifact에 보존했습니다. 전체 요청에서9take/27개 시험Photos를 생성했으며 원본·사진·큐를 삭제하지 않았습니다. r12 일반 실행 복귀 뒤 두 기기prefs/mode 의미 변화0, 기존18 failed job0BDF…의container path 이외 의미 변화0을 확인했습니다. 새 Git/Release/TestFlight/심사 작업은 없으며 제출된1.0.2(14) Release와 다른 로컬 Debug 소스입니다. 미수락 기준이 있어temp ID를 남깁니다.

실행 명령은 아래와 [development-validation.md](docs/development-validation.md)의 RTPIPH1006에 기록합니다. build/install/native/실제take는 순차 실행했고 기존 검사의 before snapshot/xcresult를 덮어쓰지 않았습니다.

```sh
swift test --package-path ShotGuideCameraKit --jobs 4 --filter 'RealtimeVideoPairingPolicyTests|ScreenPiPQualityPolicyTests'
python3 /private/tmp/SG2801-devlogs/RTPIPH1006/run-validation.py build r12
python3 /private/tmp/SG2801-devlogs/RTPIPH1006/run-validation.py native 11 final-r12 r12
python3 /private/tmp/SG2801-devlogs/RTPIPH1006/run-validation.py native 18 final-r12 r12
xcrun xcresulttool get test-results summary --path /private/tmp/SG2801-devlogs/RTPIPH1006/11-final-r12.xcresult --format json
xcrun xcresulttool get test-results summary --path /private/tmp/SG2801-devlogs/RTPIPH1006/18-final-r12.xcresult --format json
python3 /private/tmp/SG2801-devlogs/RTPIPH1006/record-realtime.py launch 18 final-4k-hw-r12 r12
python3 /private/tmp/SG2801-devlogs/RTPIPH1006/record-realtime.py launch 11 final-hw-r12 r12
python3 /private/tmp/SG2801-devlogs/RTPIPH1006/record-realtime.py launch 18 final-hw-r12 r12
python3 /private/tmp/SG2801-devlogs/RTPIPH1006/return-normal.py r12 final-r12
python3 /private/tmp/SG2801-devlogs/RTPIPH1006/analyze-results.py
git diff --check
```

근거: `/private/tmp/SG2801-devlogs/RTPIPH1006/validation-result.json`·commands.txt·execution.jsonl·request-source-r12.patch·source-before/source-build-r12/source-after-r12.json·host-policy-source-reuse.json·host-policy-tests.log·11/18-final-r12.xcresult/summary/attachments·native-r12-media-readback.json·native-r12-audio-priming-correction.json·각r9/r11/r12 report/readback/resources·final-r12-normal-state-readback.json·final-r12-queue-preservation.json·visual-readback11-r12/pip-hud-frame-4s.jpg·visual-readback18-r12/pip-hud-frame-4s.jpg/rear-first-six-signalstats.txt 및 독립 읽기 전용 API/동기/소유권/화면 캡처/오디오/byte budget 리뷰입니다. 최초 resource copy에서10MB 이상을 생략한 목록은 장치 전체 decode가 없다는 의미가 아니며 최종FHD PIP 두 파일은 위 정확한 byte readback으로 추가 복사했습니다.18 4K 큰resource3개는 장치 전체 decode로 확인했습니다.

## MCPREV1006 — 두 카메라 녹화 중 미리보기 프레임 대기 제거 (2026-10-06)

- 결과: writer 초기화/append가 센서 콜백을 막던 경로를 센서별 owned-pixel FIFO로 분리했습니다. HW only 기본을 유지하고 SW+HW는 명시 선택으로 검사했습니다. 아래 수치는 같은 FHD30/HEVC/HDR off/high·no fallback의 **카메라 콜백/도착 간격**이며 실제 화면의 모든 표시 프레임을 증명하는 수치는 아닙니다.

| 기기·센서 | 최대 callback 이전→r4(ms) | 최대 도착 간격 이전→r4(ms) | 100ms 초과 이전→r4 |
|---|---:|---:|---:|
| iPhone11 Pro 전면 | 118.47→8.33 | 118.64→40.93 | 1→0 |
| iPhone11 Pro 후면 | 132.68→4.74 | 134.08→39.91 | 1→0 |
| iPhone18 Pro Max 전면 | 46.43→3.02 | 46.64→47.64 | 0→0 |
| iPhone18 Pro Max 후면 | 49.54→1.65 | 51.04→37.90 | 0→0 |

- 구현: MultiCameraModeRuntime 패키지에 `MultiCameraRecordingFrameQueue`를 추가했습니다. 카메라 소유 픽셀을 동일 포맷/크기·원래 timing/색·attachment로 앱 pool에 복사한 뒤 일반 preview를 즉시 보내고 raw writer/PIP/Horizon을 센서별 FIFO로 처리합니다. SW preview driver는 해당 owned marker의 이중 복사를 생략합니다. padding stride를 확인하고 pool의 재사용 attachment를 지웁니다. camera callbacks→FIFO drain→recorder admission 종료를 지켜 stop 직전 수락 프레임을 보존합니다. HDR/포맷/FPS/bitrate 설정이나 native late-frame 정책은 이 수정으로 낮추지 않았습니다.
- 버퍼/제한: 기본 pending12·pool24개 이하이고 physical memory 기반96–384MiB의 **센서별** 예산에서 실제 source 크기로 capacity를 제한합니다. 예산 전체를 선할당하지 않습니다. queue/pool 포화 시 preview를 먼저 보내고 FIFO sync drain을 사용해 수락 프레임을 조용히 버리지 않습니다. 이 예외 경로는 capture callback을 다시 대기시킬 수 있습니다. 실제 r4 take 모두 copy failure0·pressure drain0·stop 후 pending0·maximum pending1–4였습니다. 무한 인코더 부하에서도 무조건 끊김0이라는 통과로 확대하지 않습니다.
- 검사: 실제 iPhone11 Pro/iOS27.0.1과 iPhone18 Pro Max/iOS27.2 beta 각각3PASS/0FAIL/0SKIP, 총6PASS입니다. blocked writer 중 preview 신속 전달/카메라 픽셀 독립 소유, 포화 시 순서·stop drain,8/10-bit 포맷·색·timing/attachment 보존을 확인했습니다. r3 native11은 exit0이었으나 새 파일이 PBX Sources에 없어 **0건 실행**됐습니다. 해당 결과를 거부하고 등록 후r4 xcresult summary의 actual total3/기기까지 확인했습니다. 이전 사용자 안내의0건 통과 오판도 정정했습니다.
- 실제 녹화: r4 각10초 hold의6take/18Photos(11 HW/SW,18 HW/SW/4K30/4K60요청)를 수행했습니다. FHD30 HW/SW 및18 4K30 입력은 약30fps·100ms 초과 도착 지연0·high/format fallback0입니다.18 4K30 최대 callback은 front3.83/back9.30ms·도착 간격39.14/38.66ms이며 thermal fair였습니다. SW steady(첫 실제 센서 frame+1초→stop 요청 전 마지막 cadence sample)의 GPU completion은11 front/back29.97/28.95fps·18 30.01/29.37fps, 입력 age 최대31.3/29.1ms·21.4/16.2ms, completion age48.6/31.8ms·50.8/63.5ms, command error/drawable nil/steady render failure0입니다. GPU completion과 실제 화면 presentation은 구분합니다.
- 저장 수락 제한: 원본2+PIP/HUD1이 매번 Photos에 생성되고 resource 전체 decode·audio track1·PTS 역행0·실제 약30fps를 읽었습니다. 그러나11 후면 및18 전면 등의 실제 검은 frame 때문에 **모든 full media probe는failed**입니다. baseline2take/6Photos와중간r3 1take/3Photos에도 같은 어두운 source 현상이 있어 총9take/27Photos를 보존했습니다.4초 추출 frame을 직접 확인했으며11 rear/18 front·rear 장면은 매우 어두웠습니다. 촬영 환경/렌즈 가림을 원인으로 단정하거나 validator 기대치를 낮추지 않았습니다. 밝고 움직이는 scene의 화면·전체 화질 수락 질문을 유지합니다.
- 품질/실시간 범위: 실제 encoding plan은 FHD 각6,842,880bps·4K 각27,371,520bps, constrained=false/aggregate limit none입니다. 복사 가능한 FHD 원본의 ffprobe는HEVC/BT.709/AAC·실제 약6.5–6.9Mbps를 확인했습니다.18 4K60요청은 front/back input max30·format fallback으로 적용/실제30fps였으므로 **60fps 수락에서 제외**했습니다. 새 프레임 큐가 이 fallback을 도입한 것은 아니며 선택 포맷 정책을 변경하지 않았습니다. realtime PIP 시작 시dashboard map snapshot unavailable로 deferred PIP/HUD 합성이 수행됐으므로 실시간 PIP/HUD 부하 검증으로 보고하지 않습니다. SW 시작/stop 주변 source stall과 Horizon enabled의 새 실기기 수락은 별도입니다.
- 빌드/보존: r4 TEST BUILD SUCCEEDED5.837초·399source SHA drift0. 이전 WIP의 다른 source hash는 유지하고 이번6수정/2신규 파일만 바뀌었습니다. 두 기기 r4 설치·일반 실행 복귀 후 prefs/mode JSON 의미 변화0, 기존18 failed job `0BDFBF52-DF4D-4A57-A317-1CCE74941607`은 container URL 정규화 외 변화0입니다. 원본/Photos/기존 큐·설정을 삭제하거나 과거 설정으로 복원하지 않았습니다. simulator/Git/배포 mutation은 없습니다. 밝은 scene/사용자 실제 화면 gate가 남아 temp ID는 유지합니다.

실행 명령(고정 DD/jobs4, Xcode·설치·촬영 직렬; 실제 argv/실패는 commands.txt·execution.jsonl):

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

- 산출물·근거: [validation-result.json](/private/tmp/SG2801-devlogs/MCPREV1006/validation-result.json), [commands.txt](/private/tmp/SG2801-devlogs/MCPREV1006/commands.txt), [recorder-readonly-review.md](/private/tmp/SG2801-devlogs/MCPREV1006/recorder-readonly-review.md), source-before/source-build-r4.json·build/native logs·11/18-final-r4.xcresult/summary.json·baseline/final reports/readback·normal-state/queue-preservation·frame-4s.jpg/ffprobe.json. Apple의 [TN2445](https://developer.apple.com/library/archive/technotes/tn2445/_index.html)는 느린 callback/카메라 buffer 장기 보유가 preview를 포함한 다른 output을 막을 수 있어 앱 소유 복사를 권장합니다. 우리 측 원인은 source 의존 관계와 실제 callback 측정으로 좁혔으며 TN 자체를 실기기 성공 증거로 쓰지 않습니다.

## SHUSIL1006 / PORTEN1006 — 사진 셔터음 비교와 인물 상태 영어 표시 (2026-10-06)

- 결과: 일반 Photo와 Portrait는 같은 native 셔터·같은 요청별 무음 지원 확인을 사용합니다. High-key Mono는 native 촬영 뒤의 효과 처리이며 별도의 무음 flag를 켜지 않습니다. 누락된 일반 사진 설정 호출은 발견하지 않았습니다. 현재 두 실기기의 configured output과 실제 Photo/Natural Portrait/High-key Mono 요청 모두 supported=false/enabled=false였습니다. **현재 기기에서 일반 사진 무음 성공은 아닙니다.** 사용자가 들은 인물사진의 무음 차이는 청취/당시 Live Photo 상태가 없어 원인을 확정하지 않았습니다.
- 구현: 기존 지원 시 무음 자동 적용은 유지하며 무음 미지원에 강제로true를 넣지 않습니다. 최대 해상도·코덱·quality·깊이/RAW/Live Photo와 저장 경로를 바꾸지 않았습니다. SHUSIL1006으로 실제 요청의 supported/enabled·Live Photo 요청/활성·인물 조명·native 요청 크기/quality를 CaptureResult에 기록하고 동일 촬영 진단에 위치/Live Photo/조명을 추가했습니다. 무음 차이를 조사하기 위한 값이며 소리를 측정한 값이 아닙니다.
- PORTEN1006: `Portrait · effects ready`의 한국어 값 한 줄을 기존 영어와 같은 `Portrait · effects ready`로 변경했습니다. xcstrings는 부분 텍스트 편집했으며 오류/피사체 탐색 상태와 다른 한국어 문구는 유지했습니다. 최종 compiled ko.lproj/Localizable.strings와 두 실기기의 실제 앱 Korean Bundle 조회가 영어 값을 반환합니다. CameraPreview의 하단 UILabel은 그 동일한 key를 사용합니다. 실제 사람을 인식해 ready 배지가 나타난 화면의 PNG/주관적 화면 수락을 새로 검사한 것은 아닙니다.
- 실제 촬영: iPhone11 Pro/iOS27.0.1과 iPhone18 Pro Max/iOS27.2 beta 각각 전면 Photo·Portrait Natural·Portrait High-key Mono native3셔터. 요청/실제4032×3024 HEIF·quality3, configured session_running=true, Live Photo 요청/활성=false, suppression supported/enabled=false를 확인했습니다. 원본 전체 decode/픽셀 정보는 attachment에 기록했습니다. 이 비교는 실제 native 셔터 이후의 portrait 렌더링을 defersPortraitEffects로 넘기고 saveToPhotos=false를 사용합니다. 새 Photos0·삭제0이며 High-key 효과의 최종 저장 화질/실제 무음 청취를 통과 처리하지 않습니다.
- 검사·재사용: 두 기기 각각3PASS/0FAIL/0SKIP(위 configured native 비교+한국어 상태 리소스, 기존 HEIF/JPEG 무음 안전 설정과 미지원 재사용 설정 해제). 후면 최대 Photo는 native 설정/공통 helper/Photos writer가 그대로인 PHFAST1006 r6의 기기당5실촬영/정확한 Photos readback을 영향 분석 후 재사용했습니다.11 4032×3024/18 8064×6048 모두 지원값false였으며 이번 source-before3파일이 그 유효한 manifest와 일치합니다. 언어 리소스와 진단 metadata만 추가했고 새 저해상도 preview 사진 경로를 만들지 않았습니다.
- 빌드·보존: r1 TEST BUILD SUCCEEDED18.835초·397source SHA drift0, 두 기기 설치 후 일반 실행 복귀. 시험 후 prefs/mode JSON 의미 변화0, 정상 실행4초 시점18 startup flag만 일시true였고 settled에서는 양쪽false/전체 의미 차이0입니다. 기존18 failed job `0BDFBF52-DF4D-4A57-A317-1CCE74941607`은 컨테이너 경로 정규화 외 차이0입니다. 원본·앨범·옛 큐·설정·승인 WIP를 보존했습니다. simulator/Git/TestFlight/심사 작업은 없습니다.
- 근거·제한: 읽기 전용 독립 리뷰로 두 모드 공통 경로/후처리 위치를 확인했습니다. SDK와 Apple 문서는 지원=false일 때 무음true 요청에 NSInvalidArgumentException이 발생한다고 명시합니다. 따라서 강제 요청으로 촬영 crash를 만들지 않습니다. Live Photo의 별도 시스템 셔터 처리 가능성은 당시 설정을 모르는 가설이며 무음용으로 자동 활성화하거나 최대 사진/인물 효과 조건을 바꾸지 않았습니다. 영어 문구 변경은 기록을 남겨 완료하고, 무음 미지원/차이 원인 관찰은 SHUSIL1006·기존 SHMUTE1005에 남깁니다.

실행 명령(고정 DD/jobs4·실기기 순차; 전체 명령은 commands.txt):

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

- 산출물: [validation-result.json](/private/tmp/SG2801-devlogs/SHUSIL1006/validation-result.json), [commands.txt](/private/tmp/SG2801-devlogs/SHUSIL1006/commands.txt), source-before/·source-build-r1.json·request.diff·build-r1.log,11/18-final-r1.xcresult·summary.json·attachments/manifest.json·shutter-readback.json, photo-evidence-reuse.json·shutter-path-review.md·sdk-shutter-contract.txt·Apple API .md 사본, final-r1-normal-state-readback.json·final-r1-normal-settled-preservation.json·final-r1-queue-preservation.json은 `/private/tmp/SG2801-devlogs/SHUSIL1006/`에 있습니다. 공식 [지원값 문서](https://developer.apple.com/documentation/avfoundation/avcapturephotooutput/isshuttersoundsuppressionsupported)와 [요청 설정 문서](https://developer.apple.com/documentation/avfoundation/avcapturephotosettings/isshuttersoundsuppressionenabled)를 확인했습니다. web의 text/markdown 미지원은 공식 .md 직접 읽기로 보완했으며 API 내용을 임의로 추정하지 않았습니다.

## PHFAST1006 — 최대 해상도·고화질 사진 저장 최적화 (2026-10-06)

- 결과: 선택 최대 해상도·HEIF·`.quality`를 유지하고 메타정보 추가의 중복 재압축, Photos용 전체 파일 재복사, 원본/처리본의 별도 저장 트랜잭션을 줄였습니다. 실제 최대 사진은 iPhone11 Pro 4032×3024, iPhone18 Pro Max 8064×6048이며 최종 각5회 모두 요청 최대 크기로 전달됐습니다. 두 기기에 최종 로컬 개발 앱을 설치하고 일반 실행으로 복귀했습니다.
- 확정 원인·구조: 종전 `CGImageDestinationAddImageFromSource`+Finalize 메타정보 저장은 native HEIF 픽셀을 재인코딩했습니다. 기존 `CameraMediaProcessing.EncodedPhotoMetadataWriter`로 완전한 메타정보를 복제한 뒤 `CGImageDestinationCopyImageSource`를 사용하며 이미 인코딩된 카메라 원본을 재활용합니다. RAW는 기존 원본을 유지하고 안전한 lossless 복사가 불가능한 형식/메타정보는 기존 writer로 돌아갑니다. 기존 패키지 모듈을 사용하며 외부 의존성을 추가하지 않았습니다. 앱은 AVFoundation·Photos·원본 보관 journal을 계속 담당합니다.
- 저장·복구: durable 파일 URL을 Photos에 전달해 파일→전체 Data 재복사를 없앴습니다(`shouldMoveFile=false`). 원본+처리본은 서로 다른 Photos asset으로 한 트랜잭션에 저장하며, 실패하면 같은 journal ID로 개별 저장을 재시도합니다. 정확한 Photos ID 확인 뒤에만 own journal/payload를 정리합니다. actor 재진입에도 import를 직렬화하고 최근 성공 ID를 FIFO256 범위에서 기억해 동시 재시도가 같은 asset을 재사용합니다. 배치 실패 시 두 파일 보존·유효 원본 개별 저장·실패 파일 보관/복구·동시 replay 중복0을 두 실기기에서 검사했습니다.
- 측정: baseline r0와 최종 r6 각각 기기당 실제 셔터5회(최대 4:3 3회, 16:9 2회). 아래는 **메타정보 추가 시작→필요한 모든 Photos asset 저장/ID 확인**의 평균입니다. 센서 촬영·선택 렌더링/크롭 시간은 이 구간에 포함하지 않습니다. 같은 최대 크기/품질/코덱/저장 정책을 사용했지만 장면·압축 크기·네이티브 노출/합성 시간은 통제되지 않았습니다.

| 기기·출력 | 이전 저장 구간 | 최종 저장 구간 | 감소 |
|---|---:|---:|---:|
| iPhone11 Pro 최대 4:3 | 0.455초 | 0.263초 | 42.2% |
| iPhone11 Pro 16:9 + 최대 원본 | 0.627초 | 0.239초 | 61.9% |
| iPhone18 Pro Max 최대 4:3 | 0.534초 | 0.353초 | 33.9% |
| iPhone18 Pro Max 16:9 + 최대 원본 | 0.754초 | 0.380초 | 49.5% |

- 전체 셔터→Photos 관찰 평균은11 최대4:3 1.683→0.847초/16:9 1.969→1.048초,18 최대4:3 3.225→2.969초/16:9 3.639→3.150초입니다. 센서 시간과 장면이 달라 전체 감소를 저장 코드 단독 효과로 주장하지 않습니다.18 최종 native 촬영은 약2.38~2.97초로48MP 고화질 센서 처리 시간이 남습니다. 메타정보 추가만의 평균은11 최대4:3 184.360→44.641ms,18 199.191→101.820ms입니다. 소프트웨어 재압축을 제거한 경로이며 코어 수 증가/새 GPU 권한/품질 축소에 따른 수치가 아닙니다.
- 화질·실제 저장본: 최종 기기당 최대4:3 3Photos·16:9 원본/처리본4Photos를 정확한 신규 ID로 읽었습니다. 최대4:3 native→최종의 decoded pixel SHA256, 16:9 최대 원본의 native→Photos pixel SHA256, 최종 encoded payload→Photos resource SHA256이 모두 일치합니다. 전체 HEIF decode·크기·코덱·방향·색공간/비트 깊이·TIFF/EXIF 카메라/시각/comment·GPS UTC 날짜/시각/좌표·asset 생성 시각/위치를 확인했습니다. GPS는 합성 location fixture이며 실제 이동 시험이 아닙니다. recovery fixture2Photos도 기기당 보관하므로 최종 수락 asset은 총18개이며 baseline/중간/실패 Photos도 삭제하지 않았습니다.
- 검사·빌드: host `EncodedPhotoMetadataWriterTests` 4PASS/0FAIL(HEIF/JPEG DisplayP3 픽셀·방향·카메라 메타정보, UTC GPS, 실제 disparity/auxiliary XMP 보존, Unicode comment fallback). 최종 r6 두 실기기 각각3PASS/0FAIL/0SKIP(최대 셔터/Photos, 배치 실패/동시 replay, JPEG 메타정보/RAW 불변). TEST BUILD SUCCEEDED 9.151초·397개 Swift/pbxproj/xcstrings SHA drift0·`git diff --check` 통과입니다. 호스트 검사는 실제 인물/Live Photo/LUT/Horizon/RAW/멀티포토 최대 성능을 새로 수락한 것이 아닙니다.
- 리뷰·수정 근거: 독립 read-only 리뷰의 actor 재진입과 auxiliary metadata 누락 우려를 gate+exact-ID cache·auxiliary XMP readback으로 보완했습니다. native EXIF의 Brightness/Aperture/ShutterSpeed/FNumber 유리수 표현만 절대1e-7 허용하고 업데이트한 값/나머지 필드는 엄격 비교합니다. 해당 정밀도 차이를 픽셀 변형 허용으로 사용하지 않으며 최종 실제 픽셀은 동일합니다. r1 unlinked module/r2 ambiguous type 빌드 실패, r3/r4a 픽셀/중복 replay 실패, host r4 auxiliary 객체 identity 오판,18 r5 EXIF 유리수 fallback 실패는 최종 통과와 구분하여 보존합니다. 최종 r6 native 메타정보 fallback은0회입니다.
- 별도 관찰 `PHMAXA1006`:18 r5의 최초 cold 셔터 한 번은48MP를 요청했으나 native가12MP를 전달했습니다. source와 Photos 크기는 같고 앱 resize는 없었습니다. 그 결과는48MP 성능 통과에 포함하지 않았습니다. 최종 r6 fixture는 세션 초기화 뒤1초 안정화(측정 구간 밖)를 두고 실제48MP 전달을 강제해5회 모두 통과했습니다. 즉시 cold 셔터의 항상48MP 전달 보장은 별도 미해결로 temp에 남깁니다.
- 보존: 최신 직전 snapshot 대비 시험 후 두 기기의 prefs/mode JSON 의미 변화0. 일반 실행4초 시점11의 `camera.launch.startPending`만false→true였고, 이후 settled readback에서false·전체 의미 변화0을 확인했습니다(세 Data 설정의 JSON 순서 차이는 raw bytes 비교와 구분).18 일반 실행 후도 변화0입니다. 기존18 failed job `0BDFBF52-DF4D-4A57-A317-1CCE74941607`은 컨테이너 UUID 경로 정규화 외 의미 변화0입니다. 기존 사용자 설정/앨범/실패 큐/WIP를 덮어쓰지 않았으며 simulator·Git·TestFlight·심사 변경은 없습니다. 로컬 Debug14와 기존 배포/심사 Release14 archive는 별도입니다.

실행 명령(고정 DerivedData·jobs4·실기기 순차; 전체 명령은 commands.txt):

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

- 산출물: [validation-result.json](/private/tmp/SG2801-devlogs/PHFAST1006/validation-result.json), [commands.txt](/private/tmp/SG2801-devlogs/PHFAST1006/commands.txt), source-build-r6.json/build-r6.log/host-r6.log,11/18-baseline.xcresult·11/18-final-r6.xcresult·summary.json·attachments/manifest.json, baseline/final-r6 measurements/phase-measurements/diagnostics, final-r6-normal-state-readback.json·final-r6-normal-settled-preservation.json·final-r6-queue-preservation.json, final-review.md·review-gate-resolution.md·review-final-resolution.md와 실패 native probe는 `/private/tmp/SG2801-devlogs/PHFAST1006/`에 있습니다. 동일 xcresult의 summary/export는 순차 수행했고 report 스크립트의 Path 괄호 오류는11 완료 snapshot을 보존하여 이어 실행했습니다. 완료한PHFAST1006만 temp에서 제거합니다.

## CRTPOS1006 — 프롬프터 겹치기·별도 영역 선택과 디밍 (2026-10-06)

- 결과: Creator의 Prompt 왼쪽에44pt 배치 버튼을 추가했습니다. 겹치기는 영상 위에 프롬프터를 표시하고 배경에만0~100% 검정 디밍을 적용합니다(기본50%). 별도 영역은 카메라와 reader를 자동 분할하고 디밍을 비활성화합니다. 별도로 전환해도 선택한 디밍값은 보관되며 겹치기로 돌아오면 복원됩니다. 표시 설정의 segmented 선택도 같은 상태를 사용하고 녹화/카운트다운에는 배치 변경을 막습니다.
- 구조: 기존 CameraUI의 `CreatorPromptPresentation`에 raw 선택·옛 싱글overlay/듀얼independent 기본값·geometry/색 alpha 판단을 분리했습니다. 앱은 AppStorage 저장·실제 화면 조립을 담당합니다. NoPreferencePersistence에서는 새 선택/디밍을 메모리 override로 격리합니다. 기존 촬영/저장 경로·대본·읽기 cursor는 이 요청의 변경 대상이 아닙니다.
- 최종 검증: host 정책3PASS/0FAIL(기본값 호환·선택 유지·alpha 경계·keyboard/가로세로 영역 분할). 최종r11 두 실기기 각각 실제 UI1PASS/0FAIL/0SKIP, 화면 각8장/총16장입니다. 실제 배치 버튼44pt·터치, 싱글 visible preview/reader 비중첩, 싱글→두 카메라 실제 메뉴 선택, 별도에서 디밍 비활성화,100%→별도(값 유지)→겹치기(활성/값 복원)를 검사했습니다. UI1건 안에 두 센서 레이아웃이 포함되며16장을16개 테스트로 세지 않습니다.
- 조건·실제 화면: 최종 UI는 명시FHD1920×1080/30fps·HDR/HUD/horizon/enhanced mic off·NoPreferencePersistence입니다.11 진단에서 요청/적용FHD30와 양쪽FHD30 session 성공을 확인했습니다.18도 실제 두 센서 미리보기·FHD30 표시와 UI 조작을 확인했습니다.18 최신 전체 진단 복사는 CoreDevice7000/socket closed로 실패하여 부분 파일을 근거에서 제외했습니다. 추가r9의18 자동4K30 UI1PASS는 유효하지만 최종FHD fixture나 실제60fps/녹화 수락을 대신하지 않습니다. earlier18 six capture의 pose 주입과 host orientation 검사는 실제 손 회전 수락과 구분합니다.
- 빌드·재사용: finalr11 TEST BUILD SUCCEEDED29.138초·395source SHA drift0·두 기기 설치 성공. 정책/host test는r1 이후 hash가 같아3PASS를 재사용했고 최종 UI는 두 기기에서 새로 실행했습니다. 로컬Debug1.0.2(14)는 이미 제출된Release14 archive와 다릅니다.
- 보존:11 초기 snapshot→검사 후→일반 앱 복귀의 prefs/mode JSON 의미 변화0.18은 작업 시작00:18 snapshot 대비15preferences/2mode JSON top-level 차이가 있고 중간 일반 세션의 여러 모드 변경 로그를 확인했습니다. 이전 값을 덮어쓰지 않고 최신 snapshot 직전→r11 UI 후→일반 실행 후 차이0을 새로 확인했습니다. 모든 과거 비교도 artifact에 보존했습니다. 기존18 job `0BDFBF52-DF4D-4A57-A317-1CCE74941607`은 컨테이너 UUID 경로(key/value) rebase 외 계획/오류/체크포인트/Photos IDs 변화0입니다. 이 UI workflow는 셔터를 누르거나 Photos를 생성·삭제하지 않았습니다. 두 기기는 no-args 일반 실행으로 복귀했습니다.
- 수정·실패 구분:11 미러링의 카메라 제한/좌표 입력 실패와 잠금 인증/body0는 UI 통과가 아닙니다. 실제17pt 버튼은 contentShape로, clipped native preview의 full-canvas AX bounds는 Creator clipped parent 그룹으로 수정했습니다. r4 unsupported SwiftUI accessibilityFrame 빌드 실패와 cached r3 설치는 최종 근거에서 제외합니다. lazy Form의 offscreen opacity row assertion만 제거하고 실제 보이는 디밍 검사를 유지했습니다. 이 프로젝트 Debug에는 DEBUG 대신 SHOTGUIDE_RECORDING_ACCEPTANCE가 있어r8/r9 fixture 초기화가 제외됐던 점을 compiler 로그로 확정했으며, 기존 Debug-only acceptance 조건+NoPreferencePersistence+명시 field guard로 고쳤습니다. global automatic sentinel은 raw로 보존하고 FPS 인자 읽기는 double 변환을 사용합니다. 일반 실행/Release 포맷은 변경하지 않습니다.
- 별도 미해결 `CRTMCH1006`:11 자동 최대 듀얼은4K30 pair preflight0.540812로 허용돼도 출력 추가 뒤 committed cost1.1911111로 시작 실패·Photo fallback합니다(r6/r7/r9). 기존 HUDSAV 관찰과 같은 한도이며 FHD30 UI 통과를 이 문제의 해결로 쓰지 않습니다. 선택 포맷/품질을 보존하는 전체 graph 비용 조사와 일반 Auto 녹화/Photos 검증을 temp/pending에 남겼습니다. 녹화/카운트다운 disabled guard는 소스 검토이며 이번 UI 요청에서 녹화·실제 손 회전·Photos 저장/오디오 품질을 새로 통과 처리하지 않습니다.

실행 명령(고정 DerivedData·한 번에 한 Xcode 작업; 상세 명령은 artifact의 commands.txt):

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

- 산출물: [validation-result.json](/private/tmp/SG2801-devlogs/CRTPOS1006/validation-result.json), [commands.txt](/private/tmp/SG2801-devlogs/CRTPOS1006/commands.txt), source-build-r11.json/build-r11.log,11/18-ui-final-r11.xcresult·summary.json, ui11/18-r11-attachments/manifest.json과16 PNG, validation-reuse-r11.json, review-resolution.json, visual-review.json, failure-history.json, normal-state-readback.json, preservation18-fresh-ui-r11.json, queue-preservation-readback.json, ui11-r9/r11-diagnostic-evidence.json 및 settings18-intervening-events.json은 `/private/tmp/SG2801-devlogs/CRTPOS1006/`에 있습니다.11 xcresult 동시 read/export의 초기 DB 변환 충돌은 순차 export로 회복했고 실패 로그도 보존했습니다. simulator/Git/TestFlight/AppReview 작업은 없으며 완료한CRTPOS1006만 temp에서 제거합니다.

## CRTSAV1005 — Creator 싱글 녹화 종료→앨범 저장 지연 수정 (2026-10-05~06)

- 결과: 카메라 한 대+대본인 Creator에서 새로 생성하는 자동 denoise 파생본을 제외했습니다. native ISP 원본과 선택한 LUT/지역 LUT·조리개·HUD·AirPods 처리 계획은 유지하며, 이미 저장된 job의 denoise 계획은 바꾸지 않습니다. 일반 Video·Creator Dual의 저장 정책도 유지합니다. 새 순수 판단은 기존 CameraModesKit의 `SingleCameraVideoSavePolicy`에 두었습니다.
- 확정 원인: 단일 Creator도 종료 뒤 temporal video denoise→ClearScene 오디오 처리·mux→Photos 추가 저장을 수행했습니다. 동일 FHD30·4:3 baseline에서 일반 Video/Creator는11 3.783/3.445초,18 1.485/1.531초로 native 카메라 경로 자체의 차이는 재현되지 않았습니다. 사용 중인18 Creator 설정은4K60·4:3으로 일반 Video 설정30fps와 달랐습니다. 구도 변환 exporter가 선택HEVC도 H.264로 바꾸는 문제는 HEVCHighestQuality로 고쳤고 ProRes422 입력은 SDK의 AppleProRes422LPCM을 선택합니다. 선택4:3 구도를 만드는 필요한 export는 유지합니다.
- 측정 조건: 실제 mounted controller, 후면 한 센서·HEVC/SDR·FHD1920×1080/30fps·4:3·3초, Horizon/LUT/aperture/HUD/enhanced microphone off. 종료 요청→선택 출력 전체가 Photos에 저장된 시각을 측정합니다. 기기별 baseline1회와 최종2회이며 장시간/주관적 화질 수락으로 확장하지 않습니다.

| 기기 | 변경 전 저장 완료 | 최종2회 저장 완료 | 최종 평균 | 감소 |
|---|---:|---:|---:|---:|
| iPhone11 Pro / iOS27.0.1 | 3.445초 | 2.104 / 1.656초 | 1.880초 | 45.4% |
| iPhone18 Pro Max / iOS27.2 beta | 1.531초 | 0.870 / 0.803초 | 0.836초 | 45.4% |

- 최종 저장본: r7 Creator 각2회/총4Photos, r7 Video 각2회/총8Photos. FHD4:3 출력1080×1440 HEVC·실제30fps·오디오 트랙·길이·전체 영상/오디오 decode·검은 프레임0·선행 공백0·PTS regression0 확인. Creator4개는 native staging 파일과 Photos original resource SHA256도 동일합니다. 일반 Video의 자동 denoise는2회씩 실행됩니다. 선택 `shotguide-teal_punch` LUT는 변경 없는r4의 두 기기 각2회/원본+LUT 총8Photos를 재사용했으며, 네 쌍의 픽셀 차이와 별도 Photos ID를 확인했습니다. 수락된 출력은20개, baseline/중간/실패 원본까지 이번 요청의 기록된 Photos52개는 보존·삭제0입니다.
- 검사: host 저장 정책2PASS. r4 기기 native각2PASS/0FAIL/0SKIP: H264 SDR·HEVC SDR·HEVC Main10 HLG crop의 codec/FPS/transfer-function/바른 방향과 선택 효과·옛 journal roundtrip. r4→r7은 서비스의 센서/encoder/actualFPS 진단과 Debug opt-in benchmark의 idleTimer 수명만 다르고 policy/controller/crop/processor/test hash가 같아 native·LUT 검사를 영향 분석으로 재사용합니다. r7은 두 기기 실제 Creator/Video 녹화로 새로 검증했습니다. ProRes preset은 SDK 확인/컴파일만 했고 실촬영 수락은 아닙니다. AirPods/조리개/HUD는 계획 보존 검사이며 이번 요청에서 새 실촬영하지 않았습니다.
- 최종 빌드·상태: `final-r7` TEST BUILD SUCCEEDED38.693초, 소스393 SHA drift0, 두 기기 설치 후 일반 앱 실행 복귀. prefs와 mode-settings JSON의 시험 전/녹화 후/정상 실행 후 의미 변화0. 기존18 job `0BDFBF52-DF4D-4A57-A317-1CCE74941607`은 이전 MPFAST readback과 컨테이너 경로 rebase 외 계획/Photos 식별자/오류/체크포인트 동일합니다. 독립 리뷰의 ProRes codec 우려는 preset 분기로 보완했습니다. source14 Debug는 기존 TestFlight/심사14 Release archive와 다릅니다.
- 별도 미해결 `CRTFPS1006`:18 native4K60/10초에서 baseline55.06fps, r4 crop56.82/29.995fps, crop 없는16:9도55.74/29.995fps입니다. r5 sensor min/max60·autoFPS false·lowLightBoost false·encoder expected60이어도 actual53.48/29.995였습니다. 설정값60을 실제cadence 통과로 쓰지 않으며4K60의13.124→평균5.394초를 속도 개선 통과에 포함하지 않습니다. 시험한 노출 상한 후보도52.77fps여서 제거했고 최종r7에 해당 제약은 없습니다. 원인/60fps 수락은 temp와 pending-validation에 남겼습니다.
- 실패 근거 보존: r1 Debug/r2 async XCTest 컴파일, r3 HDR fixture 입력·SDR tag 검사 실패는 수정 뒤 통과한 검사와 구분합니다. r5 초기 probe의 native-only 기대 개수 오류와 r6b 두 번째 시작 중 background cancellation은 성공으로 쓰지 않습니다.11 r7 Video 최초 CoreDevice10004는 새 probe 생성 전 실패였고 no-process/마지막 Creator terminal readback 뒤 r7b가 완료됐습니다. 부분/큰 CoreDevice 복사 파일은 host decode 근거에서 제외합니다. simulator·Git·TestFlight·심사 작업은 이번 요청에 없습니다.
- 실행 명령: `python3 /private/tmp/SG2801-devlogs/CRTSAV1005/run-validation.py build final-r7`; `run-validation.py native 11 final-r4 final-r4` / `native 18 final-r4 final-r4`의 native 증거를 재사용했습니다. 실제 녹화는 `run-recording.py 11 creator final-creator-r7 final-r7`,18 동일, Video는11 `video final-video-r7b final-r7`,18 `video final-video-r7 final-r7`. `read-recording.py`, `inspect-media.py`, `compare-native-photos.py`와 `return-normal.py final-r7 final-video-r7 final-video-r7b` 및 `analyze-results.py`로 판정했습니다. 정확한 전체 명령은 [commands.txt](/private/tmp/SG2801-devlogs/CRTSAV1005/commands.txt).
- 산출물: [validation-result.json](/private/tmp/SG2801-devlogs/CRTSAV1005/validation-result.json), `source-build-final-r7.json`, `build-final-r7.log`, `11-final-r4.xcresult`/`18-final-r4.xcresult`, `validation-reuse-r7.json`, `recording11/18-final-creator-r7-report.json`, `media*-final-creator-r7.json`, `*-native-photos-identity.json`, `stages*.json`, `selected-lut-pixel-readback.json`, `normal-state-readback.json`, `queue-preservation-readback.json`, `high-fps-observations.json`, `review-resolution.json`은 `/private/tmp/SG2801-devlogs/CRTSAV1005/`에 있습니다.

## MPFAST1005 — 멀티포토 세 센서 촬영 시차·속도 개선 (2026-10-05)

- 수정: native 사진 요청을 한 묶음으로 제출하고 사진용 입력의 최대 스트림 예약을 기존 MultiPhoto preview와 같은15fps로 지정했습니다. 영상 녹화 FPS/사진 해상도 축소가 아니며 native 크기·`.balanced`·codec·전체 role을 유지합니다. committed cost≤1·취소 gate·delegate 종료/배수는 유지합니다. 예산을 넘는 그룹은3→2+1→개별로 나누고 exact-key/FIFO16 cache를 재사용합니다. `threeSimultaneous`/`twoPlusOne` 그룹 전략과 native timestamp50ms exact 판정을 분리하며 timestamp 누락도 exact를 차단합니다.
- 측정: 각 기기 변경 전후3회, 후면 UW/Wide/Tele·native JPEG4032×3024/12MP·balanced·rotation90·128MiB staging. 촬영 시간은 preview 준비 후 요청→메모리 원본3장 완료이며 Photos 저장 시간은 제외합니다. 사진 간 시차는 `AVCapturePhoto.timestamp`이며 처리 callback/요청 제출 시각과 구분합니다.

| 기기 | 촬영 완료 중앙값: 이전→최종 | native 촬영 시차 중앙값: 이전→최종 | 최종3센서 committed cost |
|---|---|---|---|
| iPhone11 Pro | 2.943→2.362초(19.75% 감소) | 1959.72→893.77ms(54.39% 감소) | 0.5316667 |
| iPhone18 Pro Max | 1.960→2.018초(전체 시간 개선 주장 없음) | 1264.39→823.87ms(34.84% 감소) | 0.28263158 |

- 실기기: 최종 각각3take/9native 원본 full decode·role/dimensions/UTI 검사와 마지막 take의 각3장/총6개 Photos 저장·resource 재출력·full decode PASS. JPEG coding payload 및 ICC/Adobe 색 정보 segment는 원본과 동일합니다. PhotoKit EXIF/APP 재작성으로 전체 SHA는 달라져 pixel data와 구분합니다. `11-final-r5-readback/`·`18-final-r5-readback/`에 실제 사본이 있습니다. 요청 제출 간격은11에서2.44~4.86ms,18에서0.70~0.94ms지만 최종6take의 실제 노출 시차는50ms를 넘으므로 exact=false이며 고시차 합성을 허용하지 않습니다.
- 회귀/빌드: host21PASS/0FAIL,11 native journal checkpoint·stale task·예산 회귀3PASS/0FAIL. 최종 두 기기 촬영 fixture 각각1PASS/0FAIL/0SKIP. 최종 `TEST BUILD SUCCEEDED`26.066초·391파일SHA drift0.18 baseline은 초기 r0의 native 서비스 SHA와 동일하며 측정 harness/전략 명칭만 최신입니다. 비교를 위한 서비스 임시 교체 후 정확한 최적화 bytes 복구를 확인했습니다. SDK `AVCaptureInput.h`의 입력 추가 시 override 초기화/최대 FPS 예약과 `AVCapturePhotoOutput.h`의 timestamp 계약을 확인했습니다.

실행 명령(전체 build/baseline/readback/회귀 명령은 artifact의 commands.txt):

```sh
swift test --package-path ShotGuideCameraKit --jobs 4 --filter 'MultiPhotoCaptureTimingPolicyTests|MultiPhotoCaptureSubmissionGateTests|MultiPhotoHardwareBudgetPolicyTests|MultiPhotoProductionResultPolicyTests'
python3 /private/tmp/SG2801-devlogs/MPFAST1005/run-validation.py native 11 final-r5 r5a
python3 /private/tmp/SG2801-devlogs/MPFAST1005/run-validation.py build final-r5a
python3 /private/tmp/SG2801-devlogs/MPFAST1005/run-validation.py native 18 final-r5 final-r5a
python3 /private/tmp/SG2801-devlogs/MPFAST1005/return-normal.py
python3 /private/tmp/SG2801-devlogs/MPFAST1005/analyze-results.py
```

- 근거: `/private/tmp/SG2801-devlogs/MPFAST1005/validation-result.json`, commands.txt, host-r5a.log, build-final-r5a.log,11/18-final-r5.xcresult, journal-regression11.xcresult, normal-state-readback.json, queue-preservation-readback.json. 초기30fps 예약은11 cost1.031로 순차였고, preview 사진 예열은 format의4:3 native 크기 미지원으로 제거했습니다. 준비 완료를 모두 기다린 실험은11 중앙값7.728초로 악화돼 제거했습니다. 초기 전체 JPEG SHA assertion 실패와 prototype continuation/test literal 빌드 오류를 통과로 재분류하지 않았습니다. 이후 최종 coding payload/ICC 및 host/native 검사는 위와 같이 통과했습니다.
- 범위/제한: 읽기 전용 독립 리뷰는 역할 완전성·유한 fallback·취소/lock·delegate 수명·exact3 gate에서 차단 결함을 발견하지 않았습니다. fallback은 첫 N−1 조합을 사용하며 다른 pair 전체 탐색/강제 physical over-budget 시험은 아닙니다. OS가 timestamp를 누락하면 기존 공개 asset의 phase-start fallback은 남지만 exact는 차단합니다(최종18개에는 누락 없음).3회 정지 장면의 제한된 측정이며 실제 손 동작·전체 UI shutter·HEIF 처리본/합성·장시간 수락은 별도입니다. 일반 no-args 실행 복귀·설정 의미 변화0·기존18 job/error/checkpoint/Photos IDs 변화0을 확인했습니다. 사용자 원본/큐/archive와 이번 시험 사진15개(최종6+이전 실험9)를 보존했습니다. simulator·Git/TestFlight/AppReview 작업은 없습니다. 완료한 MPFAST1005만 temp.md에서 제거합니다.

## HUDSAV1005 — 멀티카메라 HUD 저장 정책·실제 Photos 합성 저장 (2026-10-05)

- 확정 원인: 기존 기본값 `originalsOnly`와 HUD 활성화가 분리되어, 화면에 HUD가 있어도 `DeferredCaptureHUD`와 저장 합성 요청이 없었습니다.11 readback은 HUD=true/originalsOnly,18은 originalsOnly였으며 mode JSON 복원도 이 값을 재적용했습니다.
- 수정: CameraCore/RideHUDRecordingOutputPolicy로 raw/Codable 호환 정책을 분리했습니다. 새 기본값은 synchronizedHUD, HUD off→on은 원본2개+PIP/HUD1개 저장을 선택합니다. 활성 HUD의 옛 marker 없는 originalsOnly는 defaults/last-profile/mode 재진입에서 이동하며, 새 명시적 원본 전용 선택은 mode별 marker로 보존합니다. HUD off의 옛 선택·codec/해상도/FPS/저장 품질은 유지합니다. 앱 helper/UI/복원과 opt-in recording probe가 같은 활성화 함수를 씁니다.
- 자동 검사: host 정책5PASS/0FAIL. r2 native는 두 실기기 각각6PASS/0FAIL/0SKIP(설정3+합성3)입니다. validGPS Dashboard 지도 준비→durable queue→PIP+HUD→Photos→원본 resource 재수출에서320×480/HEVC/30fps, 네온 도로·방향 전환·HUD/PIP 픽셀, progress1·재처리 중복 없음·원본 bytes 보존을 확인했습니다. 공개 좌표의1초 시험 영상이며 실제 GPS 이동/터치 검사는 아닙니다.
- 최종 r4 TEST BUILD SUCCEEDED, source334 SHA drift0. r2 이후 변경은 opt-in CameraRecordingRepeatProbe 한 파일뿐이며 production 정책/복원/합성/native test는 동일합니다. 유효한 host/native를 validation-reuse-r4.json으로 재사용하고 실제 r4 앱의 반복 녹화를 새로 실행했습니다.

| 실기기 | 실제 r4 촬영·저장 | Photos 사본 검수 | 중지→모든 출력 저장 |
|---|---|---|---|
| iPhone11 Pro / iOS27.0.1 | MultiCamera 두 회 / 매회 원본2+PIP/HUD1, 총6개 | HEVC1920×1080/30fps, 표시1080×1920, 전체AV decode6/6·오디오 모두 있음·PTS 역행/실제 검은 프레임0 | 13.329초 / 12.803초 |
| iPhone18 Pro Max / iOS27.2beta | MultiCamera 두 회 / 매회 원본2+PIP/HUD1, 총6개 | HEVC1920×1080/30fps(전면 명목29.989), 전체AV decode6/6·오디오 모두 있음·PTS 역행/실제 검은 프레임0 | 6.331초 / 6.011초 |

- actual mounted controller로 shutter/start/stop/worker/PhotoKit 경로를 실행했습니다. 두 회 각각의 앨범 resource와0.5초/3초 추출 영상에서 날짜·HUD 위젯·PIP 픽셀을 확인했습니다.18 r3에서 추가 실제4K30 두 회/원본4+PIPHUD2도 device AV decode/audio/PTS를 통과했고, 합성 사본 두 개는 Mac에서 재확인했습니다. 실제 UI 자동 터치·움직이는 GPS·나침반 버튼 조작·앱 강제 종료 후 처리 검증을 뜻하지 않습니다. 실내 정지 장면의 지도 도로선은 확인하지 못했으며, validGPS native fixture의 도로 렌더와 MapLibre MDB_MAP_FULL 경고를 분리 기록합니다.
- 실패/정정 근거: 최초18은 실제3개 Photos가 유효했지만3초 hold 전에 buffered source-PTS 초기화1.60초가 있어 기존4초 상한만 초과했습니다.11 첫 시도와 r3은 mode format memory가 자동4K를 재적용해 실제 hardware cost1.19로 시작 실패했습니다. Soak fhd30 우회는600초 전용 readback으로3초 저장을 거부했습니다. 이를 성공으로 재분류하지 않고 reports/diagnostics를 보존했습니다. r4는 전체 명시 계획+mode를 단일 apply로 전달하고 관찰 writer-ready 지연만 길이 상한에 포함합니다. 일반 앱의 품질·자동 최대 선택·render 경로는 바꾸지 않았습니다.
- 보존/복귀: 검사기간11/18 prefs·mode JSON 의미 변화0, 기존18 Take596 queue도 동일했습니다. terminal completed/자기 큐0을 readback 후 두 기기를 no-args 일반 앱으로 복귀했습니다.11은 의도한 HUD 저장 정책의 global/multiPhoto profile1필드만 originalsOnly→synchronizedHUD,18은 의미 변화0입니다. JSON bytes의 key 순서 차이는 의미 변화가 아닙니다.18 옛 queue는 정상 복구로 container URL prefix만 rebasing됐고 job/checkpoint/error와 기존 Photos 원본2ID는 동일합니다.
- 제한:18 기존 Take596(job0BDFBF52…)은 serialized HUD가 없고 software aperture f/4.5의 별도 LUT/mask priority 실패가 있습니다. 이번 정책 수정으로 당시 HUD 이력을 재구성하거나 그 인물 렌더 오류를 고쳤다고 주장하지 않습니다. 기존 원본·큐와 시험 Photos는 삭제하지 않았습니다. 새 simulator·Git/배포/심사 변경 없음. 기본 HUD 합성 저장의 실기기 기준은 충족하여 이 ID만 temp에서 제거합니다.
- 근거/artifacts: `/private/tmp/SG2801-devlogs/HUDSAV1005/validation-result.json`, source-build-r4.json, validation-reuse-r4.json, build-r4.log, host-output-policy.log, native11/18-r2.xcresult와 attachments, recording11/18-r4-report.json·*-r4-readback/·*-r4-media.json·pixel-review.json, preservation-after-r4.json, normal-readback-summary.json, deferred-review.md, commands.txt. r4 run11=3E876AB6-BABD-4E4E-BB80-00BCB2BA12D8, run18=A37DDF5B-8362-4EFC-A5FD-8EA86ADDA153.

실행했던 명령(같은 근거를 재검사 없이 재사용):

```sh
swift test --package-path ShotGuideCameraKit --jobs 4 --filter RideHUDRecordingOutputPolicyTests
zsh /private/tmp/SG2801-devlogs/HUDSAV1005/build-r4.sh
zsh /private/tmp/SG2801-devlogs/HUDSAV1005/run-native18-r2.sh
zsh /private/tmp/SG2801-devlogs/HUDSAV1005/run-native11-r2.sh
python3 /private/tmp/SG2801-devlogs/HUDSAV1005/install-r4.py
python3 /private/tmp/SG2801-devlogs/HUDSAV1005/run-recording-r4.py 11
python3 /private/tmp/SG2801-devlogs/HUDSAV1005/run-recording-r4.py 18
python3 /private/tmp/SG2801-devlogs/HUDSAV1005/read-recording.py 11 r4
python3 /private/tmp/SG2801-devlogs/HUDSAV1005/read-recording.py 18 r4
python3 /private/tmp/SG2801-devlogs/HUDSAV1005/inspect-media.py 11
python3 /private/tmp/SG2801-devlogs/HUDSAV1005/inspect-media.py 18
python3 /private/tmp/SG2801-devlogs/HUDSAV1005/return-normal.py
```

## MAPDIR1005 — 대시보드 지도 나침반·북쪽/진행 방향 전환 (2026-10-05)

- 구현: 지도 우측 상단에 scale과 독립적인44×44pt 검정 원형 나침반 버튼. 흰 N은 북쪽 고정, 노란 ↑는 진행 방향 고정. 속도0.35m/s 초과에서는 유효 GPS course 우선, 정지/저속에서는 유효 device heading 우선. 없는 방향은 다른 센서→북쪽 순으로 fallback. 기존 북쪽 기본값·속도 zoom·배치/페이드·출처·위젯 편집 동작을 보존. 일반 실행의 layout 선택 저장은 기존 guard를 따르며 NoPreferencePersistence에서는 쓰지 않음.
- 구조: CameraCore/RideHUDMapDirectionPolicy의 순수 선택/각도/route 회전·compass freshness·RideHUDMapDirectionTimeline을 live vector/radar, marker/north indicator, snapshot renderer가 공유. CoreLocation compass는 active HUD+courseUp+기존 위치 권한일 때 시작하며 callbacks 최대5Hz. 방향 이력(max108000)은 GPS 이력(max21600)과 분리되어 속도 필터/거리/route/위치 존재 TTL을 갱신하지 않음. GPS가 없거나 만료돼도 mode tap 시각은 방향 이력에 남고 map state는 원래 GPS 유효성 gate를 통과해야 함. 기존 journal optional decode/north default 보존. snapshot manifest8/방향 cache key, regular grid≤600+명시 mode transition 시각을 병합해 off-grid 전환을 늦추지 않음.

| 최종 검사 | 결과 | 근거 |
|---|---|---|
| 호스트 Direction12+기존 CameraPolicy11 |23PASS/0FAIL|host-direction-final.log|
| 기기용 Debug r4 |TEST BUILD SUCCEEDED,330파일 SHA drift0|build-for-testing-r4.log,source-build-r4.json|
| iPhone11 Pro / iOS27.0.1 |native18PASS/0FAIL/0SKIP; 실제 compass321.540° 수신|native11-r4.log·xcresult|
| iPhone18 Pro Max / iOS27.2 beta |native18PASS/0FAIL/0SKIP; 실제 compass339.453° 수신|native18-r4.log·xcresult|
| UI 터치 / 두 기기 |runner automation mode 초기화 timeout/본문0|ui11-r3.log·xcresult,ui18-r3.log·xcresult|

- native는 실제 MapLibre 인스턴스에서 north0→moving course90→north0→stationary heading270 적용·center/zoom/instance identity 유지와 radar 투영 픽셀 일치를 확인. 기존 viewport 회귀도 통과. 실제 센서 수신 외 위치/이동값은 public Seoul fixture이며 실제 이동/손 회전이라고 기록하지 않음. 실제 snapshotter로 만든 전환 전·후 네온 지도 PNG와 cache readback, 전환 시각·정지 footer·marker/north 회전, 옛 layout/telemetry decode, 격리 defaults roundtrip, 방향 tick이 GPS TTL을 연장하지 않는 검사가 포함됨. Photos 동영상 저장 검사와 구분.
- 리뷰: sampling grid 전환 지연·중복좌표 route 소비·정지 footer 원시 course 불일치를 보완. 추가 GPS fresh guard 뒤 mode event 누락은 r4에서 GPS와 독립적인 기록으로 수정. NoPreference 저장 위반과600 전체-timeline truncation 주장은 오탐으로 철회. realtime dashboard는 기존 mapImage 미제공 시 해당 실시간 derivative를 거부하고 원본/데이터 보존 후 deferred snapshot 경로로 처리; 이번 변경에서 화면 캡처/GPU raster 경로를 새로 만들지 않음. native MapLibre MDB_MAP_FULL cache-write 경고11 40/18 38을 별도 보존했으며 도로 PNG 렌더는 성공. 캐시·Photos·큐 삭제로 숨기지 않음.
- 실행: `swift test --package-path ShotGuideCameraKit --jobs 4 --filter 'RideHUDMapDirectionPolicyTests|RideHUDMapCameraPolicyTests'`; 동일 고정 DerivedData의 `xcodebuild ... build-for-testing`; `bash /private/tmp/SG2801-devlogs/MAPDIR1005/run-native18-r4.sh` 및 `run-native11-r4.sh`; UI 두 시도는 run-ui*-r3.sh. 전체 명령은 `/private/tmp/SG2801-devlogs/MAPDIR1005/commands.txt`, 결과는 validation-result.json, 독립 리뷰는 review-direction.md, 렌더 첨부는 native11-r4-attachments/·native18-r4-attachments/와 xcresult. 개발 앱1.0.2(14)와 제출된 TestFlight14 archive는 다른 소스이며 Git/push/TestFlight/App Review 변경 없음.
- 최종 readback: r4 소스330파일 SHA 일치·drift0, `git diff --check` 통과. 두 기기 테스트 전후 preferences key/value 변경0이며 사용자 설정·Photos·원본·큐를 보존. 두 기기 모두 검사 인자 없이 정상 launch(arguments=[]/activatedWhenStarted=true)를 확인. 근거 validation-result.json·preferences11-readback.json·preferences18-readback.json·normal-launch11.json·normal-launch18.json.
- 추가 RECICL11 readback: 기존 run이 terminal failed이고 첫 원본 Photos 저장·decode는 유효하나 processingState originals_saved 처리본 대기로 probe timeout. MAPDIR 검사 전에 완료 readback gate를 충족했으며 기존 원본·큐를 보존. `/private/tmp/SG2801-devlogs/MAPDIR1005/recicl11-readback/F5ACF674-5BBD-421D-AF6C-9CCBF6F20AB8/measurements.json`. RECICL11 두 회 반복/처리본 성공으로 올리지 않음.

## RECICL1005 — 녹화 시작 슬롯 해제·시네마틱 오디오 준비 수정 (2026-10-05)

- 사용자 저장 로그: Mac iCloud 동기화 폴더는10/1까지였으므로 기기 Diagnostics/Exports의 `ShotGuideLogs-20261005-152641.jsonl`을 복사해 대조.30,324,434bytes/JSON 깨진 행0. Cinematic runtime AVFoundation-11800/underlyingOSStatus-73197 이후 generation23→25, 취소된 시작 작업이 이전 generation 조건 때문에 포인터를 남겨 이후 ready Cine/Video 입력을 `start_already_pending`으로 거부한 결함을 확인했다. 원본 로그의 최초-73197 원인은 확정하지 않았다.
- 구현: CameraSessionRuntime의 `CaptureTaskOwnership` UUID 소유권과 controller terminal defer로 성공·실패·취소에서 자신의 시작 슬롯만 해제한다. 기존 lifecycle guard는 UI 보호에 유지하며 두 runtime recovery 분기 모두 pending start 종료를 기다린 후 reset한다. 새 readback은 `pendingRecordingStart`, terminal 이벤트는 `recording_start_task_released`다.
- 추가 재현/수정: standalone native Cine4K30/f16 두 take는 성공했으나 mounted app의 r3 controller 실행은 오디오 탐색 뒤 `session.isRunning=false`/notConfigured로 실제 첫 녹화 시작 실패했다. 이전 코드는 BT input이 보이지 않아도 ownership을 넘기고 SpatialCapture→VideoRecording/HFP→복원했다. CameraContracts의 Bluetooth discovery 정책은 가용·활성BT input 또는 활성BT output(A2DP/HFP/LE)의 증거가 없으면 이 전환을 생략한다. r4 prepare에는 BuiltIn input/Speaker output, `no_bluetooth_route_evidence`/`capture_audio_unchanged=true`가 기록되며 같은 Cine 경로가 성공했다. 최초 OSStatus-73197의 직접 원인 증명 또는 모든 BT route 상태의 성공으로 일반화하지 않는다.

| 최종 mounted controller 검사 | 녹화·저장 결과 | 실제 Photos 사본 |
|---|---|---|
|18 Cine, 후면, f16, HEVC4K30|2회 시작/종료·원본/처리본 저장, 시작334.7/250.5ms|4개, 표시2160×3840/30fps,3.132~3.167초, 원본AAC+APAC/처리본AAC|
|18 Video, 후면, native4:3, HEVC30|2회 시작/종료·원본/처리본 저장, 시작894.2/84.6ms|4개, 표시3024×4032/약29.95~30fps,3.132~3.138초, AAC|
|11 Video|r4 설치·probe launch 후 CoreDevice 파일/lock 응답 timeout|결과·Photos 미확인; 시작한 작업 보존|

- iPhone18 각 실행은 실제 앱 화면에 장착된 controller에서 Creator Single3초 countdown 중 **명시적 synthetic** runtime notification을 넣어 generation 변경·pending 해제를 확인한 뒤 요청 모드 두 cycle을 진행했다. 이는 실제-73197의 발생 조건을 재현했다는 뜻은 아니다. 총8개는 PhotoKit original resource를 다시 export하여 모든 video frame/audio를 decode, output PTS 일치·PTS regression0·검은 프레임0·leading gap none 확인. ffprobe로 HEVC/실제 raster/30fps/AAC 및 Cine 원본 공간 오디오/metadata를 확인하고1초 프레임을 열었다. 밝은 근접면이 흐리게 촬영된 장면으로 인물·액션 화질 수락은 아니다. Video probe 초기FHD 선택은 기존 native framing 정규화로4032×3024에 적용됐으므로 FHD 저장 통과로 기록하지 않는다.
- 보조 검사: 소유권3+세션 coordinator20=23 PASS/0 FAIL. Bluetooth discovery XCTest3와 기존 AudioRoutingPolicy Swift Testing8=11 PASS/0 FAIL. native18 standalone Cine test1PASS/0FAIL/0SKIP(두 take,10.887초)은 앱 controller/Photos 통과와 별도다. 최종 r4 TEST BUILD SUCCEEDED33.925초,411source SHA; 새 외부 dependency/simulator 없음.
- 제한/보존:18 UI test는 automation 활성화 timeout/exit65로 본문0. Mirroring도 iPhone 사용 중 timeout 상태로 Connect/기기 lock/재시도하지 않았다. 실제 터치 검증으로 controller probe를 표시하지 않는다.11 기존244개 시험 Photos 삭제 completed/remaining0 gate readback 후에만 설치했으며, 이후 응답 없음은 새 녹화 실패/성공으로 분류하지 않는다. 종료·재설치·중복 probe/임의 삭제 없이 결과 조회 대기.18 인자 없는 정상 앱으로 복귀했다. r4 전후 JSON/data decode 포함 설정 의미 변화0; 요청 최초 snapshot과는 정상 launch recovery bookkeeping3키만 추가됐고 사용자 구성 의미 변화0. 이번에 생성한8개 시험 Photos 및 기존 사용자 원본·큐·WIP·archive를 보존했다. 최종 source와 배포1.0.2(14) Release는 서로 다르며 Git/TestFlight/심사 변경 없음.
- 독립 읽기 전용 리뷰: controller leak, Native Cine API, task ownership/recovery 순서, audio discovery·guard. guard는 current route 밖의 연결 장치를 열거하지 않으므로 AirPods가 input/output 양쪽 모두 숨겨지는 실제 상태는 추가 실기기 검증이 필요하다. 같은 실패 조건의 UI 재시도 없음.
- 명령·산출물: `/private/tmp/SG2801-devlogs/RECICL1005/commands.txt`·`execution.jsonl`, `source-built.json`·`build-provenance.json`, `controller18-validation-summary-r2.json`, `photos18-cinematic-r2/`·`photos18-video-r2/`의 원본 report/diagnostics/MOV, `photos18-cinematic-media-r2.json`, `preferences18-controller-readback-r2.json`, `host-ownership.log`·`host-bluetooth.log`, `native18-r1.xcresult`·`ui18-r1.xcresult`,5개 review MD,11 timeout/cleanup gate가 증거다.

```sh
swift test --package-path ShotGuideCameraKit --jobs 4 --filter 'CaptureTaskOwnershipTests|CaptureSessionCoordinatorTests'
swift test --package-path Packages/CameraContracts --jobs 4 --filter 'BluetoothInputDiscoveryPolicyTests|AudioRoutingPolicyTests'
python3 /private/tmp/SG2801-devlogs/RECICL1005/run-validation.py build
python3 /private/tmp/SG2801-devlogs/RECICL1005/run-native.py 18
python3 /private/tmp/SG2801-devlogs/RECICL1005/run-ui.py 18
python3 /private/tmp/SG2801-devlogs/RECICL1005/run-controller.py 18 cinematic r2
python3 /private/tmp/SG2801-devlogs/RECICL1005/run-controller.py 11 video r2
python3 /private/tmp/SG2801-devlogs/RECICL1005/run-controller.py 18 video r2
```

2026-10-05 이후 실행 근거를 유지합니다. 이전 기록은 [2026-10-04까지](docs/verification-history/through-2026-10-04.md), [2026-10-02까지](docs/verification-history/through-2026-10-02.md)에 보관했습니다. 원문·실패 증거를 지우지 않았으며, 미완료 요청은 temp.md에 남아 있습니다.

## CRTDUA1005 — Creator 듀얼 미리보기 자동 분할 · 2026-10-05

- **요청/구현:** 사용자 선택은 “두 카메라 화면도 겹치지 않게 자동 분할”입니다. Creator prompt/camera 상보 geometry를 편집·키보드 상태에서도 유지하고, 남은 camera bounds를 두 사각형으로 자동 분할합니다. PIP 입력은 표시에서50:50, Speaker는70:30 비중을 유지하며 넓은 영역은 좌우, 긴 영역은 상하로 채웁니다. 앱 화면은 조립만 하고 공통 분할 계산을 기존 `CameraUI/DualPreviewTilingGeometry`로 분리했습니다. 새 의존 패키지는 없습니다.
- **표시/설정 계약:** Creator의 presentation flag만 사용하며 원래 `configuration.mode`/PIP 위치·크기·mask·저장 레이아웃을 덮어쓰지 않습니다. 원래 모드로 돌아오면 기존 PIP가 복구됩니다. tile 상태에서는 원형 확대/둥근 mask·PIP pan/pinch를 적용하지 않고 각 실제 pane으로 focus hit를 처리합니다. native/LUT/Horizon 모두 Creator pane을 aspect-fill하며 Horizon crop guide도 현재 pane에 맞춥니다. CRTOVR1005 싱글 전체 화면/50% 배경 디밍과 reader5줄·저장 해상도/FPS/codec/bitrate 경로는 유지합니다. 미리보기 fill은 센서 시야 일부를 자를 수 있습니다.
- **호스트/빌드:** `DualPreviewTilingGeometryTests` **3PASS/0FAIL**,15.284초. 상/하/옆 prompt와 세로/양쪽 가로, 키보드로 줄어든 available,50/70% 비중·offset/tiny/gap·invalid 값의 비중첩/전체 영역 채움을 검사했습니다. 최종 Debug **TEST BUILD SUCCEEDED**,10.101초, 고정 DD/jobs4·소스408SHA/drift0. r1의 CGRect 문자열 API 이름과 r2의 테스트 coordinator 타입 이름 컴파일 오류는 보완했고 해당 실패 로그는 보존했습니다. 생산 소스 빌드 r3는26.877초이며 r4는 네이티브 검사만 강화했습니다.
- **아이폰11:** iOS27.0.1에 최종 개발1.0.2(14) 설치, native **5PASS/0FAIL/0SKIP**(10.745초), 새 회귀0.140초. 전·후방 main 각각×3layout×Horizon on/off×2bounds의24배치/48pane을 실제 UIKit/MTK view에서 검사하고, 주입 source의 corrected image 네 가장자리 hit mapping 및 PIP 복귀/capture setting callback0을 확인했습니다. 이 unit 검사 자체에는 hardware capture session을 붙이지 않았습니다. 별도 실제 카메라 PNG8장으로 prompt top/bottom/side, injected Left/Right, 싱글 overlay, 정상 MultiCamera PIP를 육안 검수했습니다. r4에서 app source 차이0이므로 r3 캡처를 재사용합니다. 최종 인자 없는 정상 실행 복귀,99→99설정/JSON decode 후 의미 변경0(3키는 바이트 key 순서만 변화). 기존 Photos 삭제 완료244/remaining0 gate를 읽고 설치했으며 추가 Photos 촬영/삭제는 하지 않았습니다.
- **검증 제한/관찰:**11 UI automation은 이전 동일 조건에서 enable timeout/본문0이므로 재시도하지 않았습니다. 직접 캡처를 menu/키보드/reader 조작·실제 손 회전·녹화/저장 수락으로 확대하지 않습니다.18은 CoreDevice4016로 install/실행 미지원 상태입니다. `dual-horizon` launch 요청은 기존 launch reset 규칙에 따라 실제 off이므로 production Horizon on 화면 근거가 아니며 native on 검사와 구분합니다. 세로 Side prompt는 기존 좁은 reader 폭 때문에 약1글자씩 줄바꿈되어 가독성 수락이 남습니다. native log의 MDB_MAP_FULL framework cache 메시지는 보존하며 tests5PASS/xcresult runtimeWarnings0과 구분합니다. diagnostics 파일 전송2회는20,000,000bytes에서7000/POSIX60 실패해 부분 파일을 최신 production readback으로 사용하지 않습니다. 첫 정상 PIP fixture의 잘못된 mode raw `multiCam`은 제외하고 `dualCapture`로 다시 캡처했습니다.
- **근거:** [최종 판정](/private/tmp/SG2801-devlogs/CRTDUA1005/verification-result.json), [실제 듀얼 화면](/private/tmp/SG2801-devlogs/CRTDUA1005/preview11-dual-bottom.png), [화면 검수](/private/tmp/SG2801-devlogs/CRTDUA1005/screen-review.json), [native 결과](/private/tmp/SG2801-devlogs/CRTDUA1005/native11-summary.json), [독립 리뷰](/private/tmp/SG2801-devlogs/CRTDUA1005/code-review.md), [실행 명령](/private/tmp/SG2801-devlogs/CRTDUA1005/commands.txt). 동일 폴더의 execution.jsonl·source-built.json·source-built-r3.json·screenshot-source-reuse.json·build-provenance.json·request.diff·native11.xcresult·preferences11-final-delta.json을 보존했습니다. 새 simulator/Git/버전 변경/배포/심사는 없으며 제출14 archive와 로컬 변경을 구분합니다. 실제 수락 대기 항목이 있어 temp ID는 유지합니다.

```sh
python3 /private/tmp/SG2801-devlogs/CRTDUA1005/run-validation.py host
python3 /private/tmp/SG2801-devlogs/CRTDUA1005/run-validation.py build
python3 /private/tmp/SG2801-devlogs/CRTDUA1005/run-native.py 11
# 직접 capture wrapper는 PNG8장 생성/일반실행 복귀 후 diagnostics 전송 실패(exit1)를 분리 판정
python3 /private/tmp/SG2801-devlogs/CRTDUA1005/capture-preview.py 11
python3 /private/tmp/SG2801-devlogs/CRTDUA1005/capture-normal-pip.py 11
```

## PORGRD1005 — 인물사진 가로 실루엣 · 2026-10-05

- **구현/검증:** 최종 r2 기기용 native/UI 빌드 성공. 아이폰11 native **3PASS/0FAIL/0SKIP**. production 가이드의 4physical×4interface **16조합** 픽셀에서 눈높이·머리·어깨와 viewport 경계를 검사했고, photo preview 고정 좌표 및 Photo/Portrait 설정 격리 회귀도 통과했습니다. 통제된 입력의 native 렌더 검사이며 실제 손 회전16회를 의미하지 않습니다.
- **원인/수정:** `singleCameraPreview`의 `PortraitCompositionGuide()`는 물리적 기기/화면 방향 차이를 전달받지 않아 세로 좌표를 계속 사용했습니다. 기존 `cameraContentRotationDegrees`를 연결하고 가이드를 `CameraUI`로 이동했습니다. quarter turn에서 viewer 축 교환→기존 upright 비율 aspect-fit→중앙 회전. 세로 그림은 그대로이며 가로에서 머리를 옆으로 늘리거나 어깨를 자르지 않습니다. 앱은 UI 조립만 합니다. 사진/일반 grid/인물 조명/저장 방향 경로 변경 없음. CameraUI는 자동 source 탐색 target이므로 Package.swift/pbxproj source 추가 불필요.
- **실패/보완:** r1 native2PASS/1FAIL은 가로 점선 어깨 끝을 좁은 ROI로 검사해2pixels만 검출한 assertion 실패입니다. PNG에서 잘림은 없었으며 r2에 점선 ROI와 upright 실루엣 비율을 보완했습니다. 첫 실패 결과·PNG를 보존했습니다. 최종16PNG의 head width/height **0.8947~0.9035**이며 모두 허용 범위 통과. 독립 읽기 전용 리뷰에서 방향 부호·중복 회전·clip 회귀 없음.
- **제한:** 아이폰11 actual landscape UI test는 runner `Timed out while enabling automation mode`로 초기화 실패해 **본문0건**입니다. 사용자 실제 가로 UI 확인을 비동기로 요청했고 답변 대기입니다. 현재 사용자 가용성11만가능에 따라18 설치/검증 미실행. 실제 미리보기/사용자 화면 확인을 완료로 확대하지 않고 temp ID 유지. 오버레이만 바뀌어 새 촬영·Photos 저장 검사는 하지 않았습니다.
- **최종 실행:** iPhone11 Pro/iOS27.0.1에 Debug1.0.2(13) 설치/readback·인자 없는 정상 실행 **PID6305**. preference99→99keys/실제 변경0. source410SHA 일치·이번 변경5개파일·diff check PASS. 기존 WIP·사용자 설정/원본/Photos/큐를 보존했고 simulator·Git·버전·TestFlight 작업 없음.
- **명령/산출물:** `/private/tmp/SG2801-devlogs/PORGRD1005/commands.txt`, `request.diff`, `source-built-current.json`, `source-delta-r2.json`, `accepted-results-r2.json`, `verification-status.md`, `portrait-guide-native11-r2.xcresult`, `portrait-guide-ui11-r2.xcresult`, `rasters11-r2/`, `raster-head-proportions-r2.json`, `preview.html`, `preference-comparison11.json`. preview는 native ImageRenderer 결과로 실제 촬영 화면과 구분합니다.

```sh
# fixed DD /private/tmp/HZBLK92301-device-derived, jobs4, Xcode/install 직렬
xcodebuild -project ShotGuide.xcodeproj -scheme ShotGuide -configuration Debug -destination 'generic/platform=iOS' -derivedDataPath /private/tmp/HZBLK92301-device-derived -jobs 4 -parallel-testing-enabled NO -skipPackagePluginValidation -skipMacroValidation -allowProvisioningUpdates 'OTHER_SWIFT_FLAGS=$(inherited) -Xfrontend -disable-sandbox' build-for-testing
python3 /private/tmp/SG2801-devlogs/PORGRD1005/run-guide.py native
python3 /private/tmp/SG2801-devlogs/PORGRD1005/run-guide.py ui-build
python3 /private/tmp/SG2801-devlogs/PORGRD1005/run-guide.py ui
# UI 실행 실패와 정상 launch/prefs 명령은 commands.txt 및 execution.jsonl 참조
git diff --check
```

# ShotGuide 검증 근거

## ROTAUT1005 — 멀티카메라·크리에이터 PIP Auto/0° 회전 (2026-10-05)

- 결과: 공통 PIP 경로의 Auto를 물리 cardinal 방향 추적, 0°를 portrait 기준 고정으로 수정했다. 사용자가 Creator는 두 카메라 PIP라고 확인했다. final r6 Debug build 성공·11/18 native 각6PASS/총12·0FAIL/0SKIP. final r6 아이폰11 실제 녹화4회/Photos12개 전부 media PASS. 아이폰18 final r6 밝은 환경 저장본과 두 기기 손 회전 UI 수락은 대기이며, 설치·metadata pose matrix를 전체 UI 완료로 확대하지 않는다.
- 원인/구현: enum의 Auto=`auto`/nil, 0°=`0`/legacy angle90 등 ID와 title 매핑은 정상이다. Auto driver target에 이전 gravity capture snapshot을 사용하고 manual raw 각도를 기기별 센서에 직접 적용하던 경로를 기존 SensorOrientationRegistry의 SDK 상대 회전으로 통일했다. Auto는 controller가 commit한 cardinal, manual은 이미 pane/role fallback이 해결된 선택값을 사용한다. driver target을 native/SW preview의 raw menu angle보다 우선해 센서 mounting 차이를 보존한다. 녹화 시작 후 방향 고정과 graph/preview 수명주기는 유지했다.
- PIP 비율 보완: `dualPaneOutputSize`는 canonical format1920×1080이며 native mounting angle을 비율 계산에 사용하면 아이폰18 front의 Auto 가로가9:16, 0° 세로가16:9로 반전된다. r5 negative test에서 native angle 검사는 통과하고 실제 rectangle frame ratio40개가 실패했다(6methods 중5PASS/1FAIL). r6에서 연결/이미지 각도는 mount-aware target, 프레임 비율은 pane manual 또는 공통 logical canvas angle로 분리했다. 독립 review의 초기 aspect 권고는 실제 Photos presentation을 대조한 뒤 정정됐다.
- 검증 범위: 실제 front/back 입력에5선택(Auto/0/90/180/270)×4요청 pose×2센서=40행/기기. expected는 production registry 재호출이 아니라 SDK RotationCoordinator.videoRotationAngleRelative를 직접 사용하며 차이0이다. 두 presentation(Multi Camera/Creator)의 실제 enabled preview connection84개(비대칭 front Auto/back90 포함)·직사각형 PIP 비율40개/기기 PASS. native 실제 UIDevice pose는 두 기기 모두3(landscapeLeft)이며4방향 pose 입력은 metadata matrix다. 기존 enum persistence·interface orientation mapping·stopped graph attachment 거절·LUT focus transform4회귀도 포함했다. HW only를 사용했고 Single Sensor Creator/모든 Horizon Lock·SW+HW 실촬영 범위를 포함하지 않는다.

| 실제 저장 근거 | 선택 / sensor front·back | 실제 presentation | 결과 |
|---|---|---|---|
| final r6 / iPhone11 Pro / 두 모드 각1take | Auto / 180·0 | 원본2+PIP1 모두1920×1080 | 2take/6Photos PASS |
| final r6 / iPhone11 Pro / 두 모드 각1take | 0° / 90·90 | 원본2+PIP1 모두1080×1920 | 2take/6Photos PASS |
| r4 / iPhone18 Pro Max / 두 모드 각1take | Auto / 90·0 | 원본2+PIP1 모두1920×1080 | 2take/6Photos PASS·최종 PIP geometry 수정 전 |
| r4 / iPhone18 Pro Max / 두 모드 각1take | 0° / 0·90 | 원본2+PIP1 모두1080×1920 | 2take/6Photos PASS·최종 PIP geometry 수정 전 |

- 미디어: 약1초 take·HEVC/FHD30/HDR off/high·원본2+processed1. 실제 PhotoKit resource를 export한 뒤 native decode와host ffprobe로 role/job/graph·presentation geometry·FPS·PTS 단조/정합·leading gap·검은 frame·audio1/길이를 확인했다. final11 프레임에서 Auto 가로 room/직사각 PIP/HUD와0° 고정 portrait output을 확인했다. 앞선 r4 양 기기8take/24Photos PASS는 보존하며 r6 성공 수로 합산하지 않는다. r4→r6 source delta는 CameraPreview와추가 test뿐이나 아이폰18의 최신 geometry 포함 실촬영 완료로 확대하지 않는다. 지도 주행/장시간 stress는 이번 수락 범위가 아니다.
- 실패/조건 기록: 초기18 baseline은 SDK mapping22/40 불일치·2methods 중1PASS/1FAIL, final 수락에서 제외했다. r4 첫18 실행은 잠금 preflight로 본문 미실행/exit75이며 잠금 해제 뒤6PASS. r4 11 Creator 첫 CLI launch는 PID 획득 실패로 종료됐고 해당 시점 새 crash log는 없었다; 유휴 확인 후1회 재시도와저장 PASS. r6 어두운 상태의11 두 take·18 한 take는 실제3Photos씩 저장됐으나 original near-black/leading-gap 검사가 실패했다. front/back0.4초 frame을 열어 거의 검은 영상임을 확인했고 11 원본 ffmpeg blackdetect는 약0.97초의 낮은 luma도 기록했다. 조명/가림과 캡처 결함을 이 자료만으로 단정하지 않는다. 사용자11 밝은 곳 준비 후같은 r6의4take/12Photos 전부 PASS.18은 사용자가지금11만가능이라고해 추가 촬영을하지 않는다. 실패3take를 성공으로 계산하거나 사진/로그를 삭제하지 않았다.
- 보존/종료: final r6 소스409SHA 일치·task baseline 대비앱4파일·test1·프로젝트 등록1/총6파일만 변화, `git diff --check` PASS. 개발앱1.0.2(13)을 두 기기에 설치했고 일반 실행args=[]·11PID6140/18PID19328 executable/liveness readback을 남겼다.11은99keys 실제 값 차이0·JSON3개 저장 순서만 변화.18은106→107keys/13keys 실제 차이가 최신 확인에서 관찰됐다(mode/position/format/PIP/waveform 관련); 이전 중간 확인은position·aperture2keys였고 시점/원인은 미확정이다. 현재 값을 보존했으며18 설정 변화0을 주장하지 않는다. rotation 선택 key는 변경 목록에 없다. 기존WIP·Photos/원본·queue/DB/cache 보존, simulator/Git mutation/Release/TestFlight 없음.
- 실행: `python3 /private/tmp/SG2801-devlogs/ROTAUT1005/run-rotation.py build r6`; `run-rotation.py native 11 r6` 및`native 18 r6`; `run-saved-r6.py 11|18`(실패), `run-saved-r6-retry11.py 11`(실패), `run-saved-r6-bright.py 11`(4take PASS), `restore-r6-final.py`, `restore-r6-bright11-final.py`, `run-rotation.py check`. 모두python3 실행이며 실제 Xcode/devicectl/ffprobe argv·exit·시간은 루트와saved의commands.txt·execution.jsonl에 있다. 고정DD·jobs4·Xcode/install 직렬이다.
- artifact: `/private/tmp/SG2801-devlogs/ROTAUT1005/verification-status.md`·`accepted-results-r6.json`·`source-before.json`·`source-built-current.json`·`independent-review.md`, rotation-build-r6.log·rotation-native11/18-r6.xcresult/summary·sensor-matrix11/18-r6.json. `saved-r6-bright/{auto,0}/`의11 report/media-validation/Photos export/host-media·frames11-r6-bright, `saved/{auto,0}/`의r4 양 기기 자료·frames18, `saved-r6/`·`saved-r6-retry11/`의비수락 자료, ordinary-final-r6/bright11-summary.json·preferences snapshots. 남은 수락은temp.md ROTAUT1005에 유지한다.

## CRITFL1005 — critical 이전 기능·선택 품질 유지 (2026-10-05)

- 결과: noncritical thermal/저전력/메모리 warning/높은 부하/저장소 추정 경고로 기능을 제외하거나 선택 해상도·FPS·HDR·encoding quality·bitrate target을 선제 축소하던 경로를 제거했다. final r5 host57PASS, 양 실기기 native 각8PASS/총16·0FAIL/0SKIP, 실제 마지막 두 take의6Photos 전부 media PASS. 실제 하드웨어/API 미지원·권한·파일 IO 오류는 별도 실패로 기록하며 모든 환경의 성공률100%를 주장하지 않는다.
- 원인/구현: 이전 fair 상태의high→balanced fallback, serious에서 PIP/SW preview/다중 촬영 처리 제한, sticky memory warning, GPU LUT의 고정256MiB 중단을 보정했다. DeviceHealthKit에 실제 available/physical memory의 공통 경계(<5% critical, <15% warning, 그 외normal)를 두고 앱에서 fresh 값을 사용한다. warning에서는 작업 순서·동시 수·buffer/cache만 조절하며 미디어 결과를 유지한다. critical의 녹화 보존/안전 종료·작업 대기·native fallback은 유지했다. 이번 source delta는 production13파일+tests8파일이며 정책/비트레이트/스토리지 제어는 패키지에서 관리한다.
- 추가 발견/수정: 고정30Mbps 합산 상한은 듀얼HEVC4K30 high의 요청 target27,371,520bps/stream을15,000,000으로 낮췄다. default aggregate cap을 없애고 명시된 cap만 opt-in으로 유지했다. 초기1MiB write의70% 추정 budget은 advisory이며 direct/PIP writer를 제한하지 않는다. storage controller는 noncritical에서 최대bandwidthWarning/observe에 머물며, 감소 단계는 fresh thermal/memory critical일 때만 허용하고 critical 해제 시 다음 관찰에서 즉시 정책 상태를 복구한다. direct/PIP 요청·적용 target과constrained를 각각 기록한다.
- host/native 범위: final host는 DeviceHealth9·DualCameraEngine18·FocusStack4·MultiCameraResourceTier7·ResourceCost3·Encoding7·Storage6의XCTest54개와CameraQualityCore SwiftTesting3개다. nominal/fair/serious 및warning/lowPower/high load의 모든 requested quality/media field, critical thermal/memory 보존, 4K30/60·HEVC/H264·비대칭·explicit cap 및storage pressure 반복/복귀를 확인했다. native에는 실제 coordinator를1byte/s라는 낮은 추정 storage budget으로 실행해 FHD high 요청/적용 target6,842,880bps가 동일하고 advisory가 기록되는 검사도 포함된다. serious/critical 경계는 정책에 값을 주입한 검증이며 기기를 강제로 과열/메모리 고갈시키지 않았다.

| 최종 actual r5, 각약1초 take | thermal / 요청·적용 | 실제 Photos | 중지→전체 저장 |
|---|---|---|---:|
| iPhone11 Pro / iOS27.0.1(24A446) | fair / high→high, fallback 없음 | 원본2+PIP/HUD1, HEVC1080×1920·30FPS·각audio1 | 5.019s |
| iPhone18 Pro Max / iOS27.2 beta(24B5089g) | nominal / high→high, fallback 없음 | 원본2+PIP/HUD1, HEVC1920×1080·30FPS·각audio1 | 2.540s |

- 실제 readback: HW only/PIP/Dashboard/FHD30/HEVC/HDR off/high 요청과 적용을 분리 확인했다. direct front/back과PIP의 bitrate target 모두6,842,880bps, aggregate_limit=none/constrained=false/advisory=true다. 실제 variable bitrate 값 자체가 target과 항상 같다는 주장이 아니다. 모든 실제 PhotoKit MOV에 대해 역할·동일job·multiCam graph/렌즈 매핑·duration/FPS·native decode/host ffprobe·PTS 단조/정합·실제 검은 프레임0·오디오를 확인했다. 저장 frame의PIP·날짜·HUD도 열어 확인했다.11은 map snapshot unavailable로 deferred 합성해 완료했고18은 realtime PIP였다.18 최종 take에는GPS sample이 없어서5종 HUD 값이`--`이고지도/마커도 없었다. 지도 시각 검수·실제 주행·모든 모드 장시간 stress·물리4K60을 이번 결과로 통과 처리하지 않는다. 단일 Debug 짧은 take의 시간이며 중앙값/개선율이 아니다.
- A18MIC1005 보완: 초기 r2 actual18은 nominal/high에서도AirPods+iPhone dualRoute 상태에서 raw2개audio0을 재현했다. 독립 take와processed named2tracks는 존재해 원본 저장 연결 누락을 확인했다. 무음 원본에만 실제 독립 take를passthrough 연결한 Photos 사본을 준비하고 원본 URL 기반filename/creationDate/ID/checkpoint를 유지했다. video-only stage 재사용도 무효화했다. 양 기기의실제 PhotoKit fixture readback에서 원본 압축 영상packet/raw bytes 동일·iPhone/AirPods named2tracks·기존 native audio 보존·동시 저장 및ID 유실 후중복 복구를 통과했다. 최종실녹화에서는 AirPods unavailable여서외부 연결 상태의 재녹음은A18MIC1005에 대기한다. 기존 무음Photos를 자동 변경하지 않았으며 단일 역할만 유효한 take의 계약/알림 경계는review에 유지한다.
- 복원/보존: 양 기기1.0.2(13) Debug 최종수정 설치·일반 실행 arguments=[]·live PID11=5781/18=18728을readback했다. baseline→final preferences11 99개/18 106개 의미값 변경0, 기존source/WIP/PIP·HUD·Photos·queue/DB/cache 보존. 추가 live diagnostics11 복사는socket closed로2번 실패해 해당 로그/부분 산출물을 보존했으며, 검사에 사용한frozen per-take diagnostics와전체Photos 사본은정상이다. simulator 생성·Git mutation·TestFlight 작업 없음.
- 명령/산출물: `python3 /private/tmp/SG2801-devlogs/CRITFL1005/run-critical.py build r5`, 같은runner의`prepare|native|saved 11|18`, host final 두 `swift test --package-path ... --jobs 4 --filter ...`, `restore-ordinary-r5.py`와source check를 실행했다. 전체실제argv·exit·시간은`commands.txt`·`execution.jsonl`. `/private/tmp/SG2801-devlogs/CRITFL1005/accepted-results-r5.json`·`source-built-current.json`·`final-source-readback-r5.json`(408SHA)·`stage-changed-source-r5.json`, final host logs·`critical-native11/18-r5.xcresult`/summary·`saved-r5/` report/media-validation/device-output/host-media/saved-hud-frames·`short-recording-benchmarks-r5.json`·normal/apps/processes/preferences readback 및독립review들을 보존한다. 이전r2/r3/r4와18 초기실패5Photos·전후성공take도유지한다. 완료된CRITFL1005만temp.md에서제거하며A18MIC1005/HUDINT1004 대기는유지한다.

## HUDGAP1004 — 가로 저장 HUD 단위 간격·지도 종횡비 검증 (2026-10-05)

- 결과: iPhone11 Pro/iOS27.0.1(24A446), iPhone18 Pro Max/iOS27.2 beta(24B5089g) native 각8PASS/총16·0FAIL/0SKIP/runtimeWarnings0, host geometry4PASS. 실제 양 기기 가로 저장1920×1080 PIP+HUD와 원본 front/back, 성공 take당3개/총6Photos MOV의 오디오·30FPS·PTS·전체 decode·검은 프레임·role/job/graph 검사를 통과했다. build/install을 저장 기능 근거로 사용하지 않았다. 아이폰18 첫 실패 take의5Photos는 별도 보존했다.
- 원인/구현: live metric은 value/unit의 같은 기준선 HStack인데 저장 renderer는 unit을 카드 하단 별도 행에 그렸다.18 보존 layout에서 다음 accent와 약−11/−7px 간격이 생겼다. CameraUI의 `HUDMetricRowLayout`로 accent/title/value-row 및 좌우 value/unit 공통 기준선 geometry를 분리하고, renderer가 측정한 글자 크기에 맞춰 fit하도록 했다. 기존 normalized 위치·scale·opacity/PIP와 지도 속도 곡선·북쪽 고정·fade 정책을 변경하지 않았다.
- native 범위:540×960/1920×1080에서 centerX .25/.75·scale .55/1/1.6의 실제 `88 M` 세 glyph와 같은 기준선(획 하단 차이0~1px), 낮은 옛 unit band의 잔상 없음, no-fix 날짜/5종--, 좌우 date·밝은 배경 shadow·opacity·persistence roundtrip·fused/deferred fixture timing/audio/source bytes를 확인했다. 첫11 r1은7PASS/1FAIL(12assertions): bitmap top/bottom 비교 오류였다. red-bottom/blue-top 대조를 넣고 테스트만 수정한r2로 통과했으며 r1→r2 production delta는0이다. snapshot test의 잘못된 SwiftUI subview hierarchy warning도 올바른 부모 controller containment로 수정했다.
- actual UI: 사용자 수동 회전 후11 방향 테스트1PASS. ready/commit 모두 `landscapeLeft|90|landscapeRight|portrait|90;xcui=3`, map long press·바깥 종료·위치 유지 확인.18 두 시도는 activation preflight 본문0으로65초 후 중단(각81.157초/exit−15), 불완전 xcresult summary/attachment export64.18 현재 UI를 PASS로 계산하지 않는다. 양 기기 Photos의 가로 presentation은 별도로 확인했으며 앱 interface는portrait다.
- 지도 비교: runtime screen에서 만든 **대표** portrait canvas11=375×812/18=440×956를 hosted production surface에 전달했다. 실제 측정 viewport11=375×264/18=440×310, media production FHD viewport=1920×350. 공용 source-free fixture에서0/10/25/50/100km/h 각각 live/snapshot의 자기 viewport corners와 예측 span ratio가 일치했다(출력 precision에서 corner delta0.00000m). 서로 다른 종횡비의 양축 지리 범위 동일성 또는 실제 사용자 GPS/주행 검증은 아니다. 기존 곡선을 임의로 바꾸지 않았다.

| 속도 | 대표 preview11 지리 범위 (가로×세로) | FHD 가로 media 지리 범위 (가로×세로) |
|---|---:|---:|
| 0km/h | 76.83×54.09m | 231.80×42.25m |
| 10km/h | 106.55×75.01m | 281.26×51.27m |
| 25km/h | 210.95×148.51m | 421.28×76.80m |
| 50km/h | 463.09×326.01m | 670.75×122.27m |
| 100km/h | 1146.90×807.42m | 1146.90×209.07m |

- 실제 프레임: 양 기기0.15/.8초 PNG를 열어 날짜/5종 숫자·단위의 같은 행과 다음 accent 여유를 확인했다.11 natural GPS1에서 map/marker/compass/footer가 보이고 날짜00:05:33→34;18 재촬영은GPS0으로 stale map/marker/footer 없이 날짜/5종--와00:22:18→19 진행을 확인했다. 현재 stationary blue roads와 전체 사용자 배치 수락은 별도 pending이다.
- 요청/적용 품질: 두 기기 모두 HW only/PIP·HEVC FHD30/HDR off·quality high를 요청했지만 실제는 thermal fair→balanced/fallback(`resource_thermal_fair`)다. 이번 단위/미디어 검사 PASS를 high/no-fallback PASS로 쓰지 않는다. 성공1초 Debug 단일 take의 중지→전체 저장11=5.207s/18=2.784s이며 중앙값·개선율·장시간 stress 주장이 아니다.
- 보존/종료: Debug YYY CAM1.0.2(13) r2 일반실행args=[]·PID11=5591/18=18580 executable/liveness,408source SHA 불변·`git diff --check` PASS. HUD/PIP/layout 변경0,18 전체106keys 차이0.11은94→99keys/13keys(마지막 mode·recovery·pane rotation·video-profile·waveform) 차이가 after-tests부터 있으며 원인/시점을 확정하지 않았다. 현재 기기 값을 보존하고 전후 snapshot을 남겼으며 전체 preference 변화0으로 보고하지 않는다. Photos/원본/queue/DB/cache·다른 WIP 보존, simulator/Git mutation/TestFlight 없음.
- 실행: `swift test --package-path ShotGuideCameraKit --jobs 4 --filter HUDMetricRowLayoutTests`; `python3 /private/tmp/SG2801-devlogs/HUDGAP1004/run-hudgap.py build r1|r2`; `run-native-gap.py <11|18> r2`; physical UI runner `orientation 11 landscape` 및18 같은 selector 두 시도; `run-save-r2.py 11|18`, `verify-resumed18.py`, `continue-cool18.py`, `restore-ordinary-r2.py`, `final-stable-r2.py`, `finalize-hudgap-v2.py`를 python3로 실행했다. 실제argv·exit·시간은 루트 및 saved 디렉터리의 `commands.txt`·`execution.jsonl`에 있다.
- artifact: `/private/tmp/SG2801-devlogs/HUDGAP1004/verification-status.md`·`accepted-results.json`·`source-bounded-reuse-r2.json`·`final-source-readback-r2.json`, native11/18-r2 xcresult/summary/attachments·cross-aspect TXT, actual UI11 xcresult/pose TXT와18 중단 로그, `saved-r2/`·`saved-resume-r2/`·`saved-cool-r2/`의 report·media-validation·host-media·frames·metadata, `saved-frame-review-r2.json`·`short-recording-benchmarks-r2.json`·`ordinary-and-preferences-readback-r2.json`·`preference-differences-observed-r2.json`·read-only review들. 전체 HUD/실제 주행은 HUDINT1004에, 새 원본 오디오 실패는 아래 A18MIC1005에 유지한다.

## A18MIC1005 — 아이폰18 첫 가로 촬영 원본 오디오 손실 관찰 (2026-10-05)

- 후속(CRITFL1005): nominal/high·AirPods dualRoute에서도 재현해 독립 take의 원본 Photos 연결 누락을 수정했다. video-only stage 재생성과 raw/압축packet/Photos identity 보존은 양 실기기 native PhotoKit 검사 PASS. 최종 built-in route 실제 두 take도6Photos audio1 PASS이지만 AirPods 입력이 unavailable여서외부 연결 후 재녹음은대기다. 상세구현/근거는위CRITFL1005와`/private/tmp/SG2801-devlogs/CRITFL1005/accepted-results-r5.json`·`audio-recovery-review-r4.md`에 있다.
- 확인: 첫 actual18 launch는 report 없이 대기했고 명시적 process resume 후1초 take를 수행했다.5Photos 저장 후 `IP11OPT001.missingAudio`로 실패했다. native diagnostics의 camera original 두 MOV가 audio track/sample0이며 host로 복사한 첫 MOV도 ffprobe audio0이다. coordinator가750ms grace 뒤 front/back route를 제외하고 unspecified PCM만 수신한 근거가 있다. 최종 mix가 한 route로 처리됐다는 사실은 원본 방향별 오디오 계약을 충족하지 않는다.
- 재촬영: 녹화/저장 종료 후 테스트 preview를 중단하고 새 process로 한 take를 수행했다.3Photos 모두 audio1·A/V timing/PTS/full decode/role/job 검사 PASS. 다만 thermal은여전히fair·quality balanced이고 첫 손실의 원인/해결로 확대하지 않는다. 이전 동일 route 성공, 첫 실패, 새 성공을 함께 보존했다. 두 카메라 audio callback의 admission 시점/수신 경로를 더 좁혀야 하며 오디오 검사 기대치를 낮추지 않았다.
- 근거/명령: `/private/tmp/SG2801-devlogs/HUDGAP1004/saved-resume-r2/`·`saved-cool-r2/` report/diagnostics/native resource readback/host-media, `failed18-asset0-ffprobe.log`·`audio18-readonly-review.md`. `verify-resumed18.py`·`continue-cool18.py`의 실제 실행은 해당 `commands.txt`·`execution.jsonl`. 첫 실패5개와 새 성공3개 Photos 및 작업 큐를 유지했다. 정상 온도/foreground resume에서의 원인·수정 검증은 pending이다.

## SOAK301005 — 2026-10-05 아이폰11 장시간 실촬영 시작 근거

- 요청: 영상지원모드별실30분녹화/합성·사진총100회 후 이번run생성Photos만삭제. 아직실촬영전체완료아님.
- 기기: iPhone11Pro/iPhone12,3, iOS27.0.1(24A446); preflight available_modes Video/DualCapture/MultiPhoto/DualAspect/Creator/Photo/Portrait. 충전95%, free198246400000bytes, thermal1(fair).
- 준비: 고정DD `/private/tmp/HZBLK92301-device-derived` Debug1.0.2(13) build-for-testing최종r4 PASS·source411파일freeze. 신규Debugopt-inlongrun만; distributionguard비활성. first build helper SDK typo와 Optional string 변환오류는수정후재빌드.
- native safety: `cleanup-safety-native11-r1.xcresult`,2PASS/0FAIL/0SKIP; 빈/중복/없는exactID삭제거부후Photos개수불변·원본/처리job소유ID분리. native는장시간실촬영통과를대신하지않음.
- 실행: `python3 /private/tmp/SG2801-devlogs/SOAK301005/run-all.py`; 영상Video/DualAspect/MultiCameraPIP/CreatorPIP 각1800초, HEVC FHD30fps, requested/appliedformat별도. 사진Photo34/Portrait33/MultiPhoto33(합계100shutter), 현재효과보존·native direct-save/identity및durablejob구분. 사용자시뮬레이터/다른기기미요청,11만.
- 근거: `/private/tmp/SG2801-devlogs/SOAK301005/` commands.txt/execution.jsonl/run-plan.json/host-state.json/source-built-current.json/request.diff/preflight/measurements.json/preferences11-before.plist. fullmovie/photos원본Macexport없음;exactPhotoKit原資源streaming+boundedthumbnails. 실패미완료소스/자산은보존;allcompleted+IDreadback전에는삭제하지않음.

- 1차 Video 실30분: original run `903A9A50-7100-41FE-8ACD-17809F0D9678` native duration1800.235s/54016video frames/audio start0,end1800.235. stop gate120s가4:3 re-export를못기다려probe만failed; 실패원본report/diag보존. same job의native촬영시각·session·continuous60heartbeat 연결→r7 recovered run `11F8E781-65EC-48A1-B164-DA366289BF6C`, 재촬영없음. source-before→r4/r7 각각411manifest보존. 개발앱update의container이동으로r6파일guardfailed후r7존재검사만같은UUID상대경로로이동, priorcanonicalpath의Photoshashfilename은그대로검증.
- Video Photos2개actual1800.2367s/54016samples/30.0049fps/1440×1080/오디오span1800.235s/gap<1e-12s/fallback0/streamdecode6샘플씩PASS. 12JPEGcontact-sheet 눈검수:원본/denoise모두밝은책상·방향정상,검은/빈샘플없음. 원본codecavc1(14.2468Mbps) vs요청HEVC,processedhvc1(5.2990Mbps):실제포맷차이를기록하며codec보존통과로확대하지않음. stop→crop약253s, denoise비디오render843.664s;오디오/최종save별정확시간추가readback대기. integrity는화질향상/전체프레임육안검수를뜻하지않음.
- 2차 DualAspect 실제1800초촬영진행. 첫take원본/Photos/denoise자료보존, 전체영상4모드/사진100회완료전삭제하지않음. 명령 `python3 /private/tmp/SG2801-devlogs/SOAK301005/run-all.py`는accepted-runs ledger로완료Video를건너뜀. bounded썸네일만12개복사(fullmedia Mac copy없음). 근거 `video-video-recovered-r7/measurements.json`, `thumbnails/contact-sheet.jpg`, `accepted-runs.json`, `first-take-journal-r4.json`, `first-longrun-r4-owned-through-finalizer.jsonl`, `longrun-build-r7.log`.


### SOAK301005 — 장시간 중간 readback 및 재시도 원인

- 장시간 진행 갱신: Video의 동일 실제30분 take 원본/denoise Photos2개 구조 및 12 bounded JPEG 확인 완료. 원본avc1 vs 요청HEVC 차이는 별도 기록. MultiCamera 실제1803.0초/60 heartbeat, 앞뒤 원본+PIP/HUD 합성 Photos3개 약1800.13~.15초/HEVC/1080×1920/약30FPS/audio1 구조 검사 완료. PIP6표본은 유지되나 지도 화살표가 초기표본 이후 없어 HUD timeline 1개와 stale 정책 원인 조사 중; 전체 HUD 지속 표시 통과로 확대하지 않음.
- DualAspect 1차: native1800.248333초·54002frames·HEVC1920×1080@30 원본3,083,293,094B를 Mac exact backup/ffprobe/hash로 보존. generic4:3 crop480MB가 정체되어 staging/job/Photos 전에 finalization 미완료, 비수락. shared DualAspect는 이미 durable 두 role crop을 수행하므로 CameraCaptureService generic crop에서 제외하는 좁은 수정 적용(readback 완료). 현재 r7 촬영/사진 작업 중에는 build/install을 하지 않고, 모두 정착 후 r8 실30분 재시도 예정.
- 호스트 파일 접근: Documents 소스 __open 대기가 길어 임시폴더에서 동일 설치 r7의 binarySHA/manifest/기기 executable path를 확인해 독립모드 촬영만 이어갔다. 접근 재개 후 pending patch 실제 적용을 확인했고 원인(iCloud/TCC 등)은 미확정. 관련 실패자료 보존. CreatorPIP 실제30분 촬영 진행 중, 다음 Photo34/Portrait33/MultiPhoto33. 전체 미완료이므로 Photos 삭제 없음.
- 명령/산출물: `python3 -S /private/tmp/SG2801-devlogs/SOAK301005/run-installed-r7.py`, `status.py`, `collect-thumbnails.py video-dualCapture-r7`; `video-dualCapture-r7/measurements.json`, `video-dualCapture-r7/thumbnails/contact-sheet.jpg`, `multicam-longrun-review-r7.md`, `dual-aspect-crop-review.md`, `dual-aspect-r7-failed-finalization-original.mov`, `dual-aspect-r7-original-backup-ffprobe.json`, `dual-aspect-r7-original-backup.sha256`, `installed-r7-provenance.json`, `host-observations.jsonl`. MultiCamera 중지→idle 37.056초, 중지→원본 Photos 38.661초, 중지→모든 출력 2189.218초, 전체 cycle 4064.152초(저장본 읽기 검증 포함). thermal serious2에서 품질 축소·생략 없음, 완료시 peakRSS173.1MB.

- HUD 추가 원인 확인: exact MultiCamera job의 HUD timeline은 실제 GPS state 1개이며 commonStart보다2.9525초 앞선 sample. 마지막 입력 뒤10초 stale 정책으로 media 약7.05초부터 지도 state가nil, map snapshot/renderer가 지도·방향 화살표만 숨기며 날짜/거리 HUD는 계속 렌더한다. 6개 표본과 일치하여 compositor 손상으로 단정하지 않는다. 실제 위치 callback/수락 sample이 이후 들어오지 않은 이유는 per-location diagnostic 부재로 미확정. 이동 중 지속GPS/지도 품질 검증은 이번 정지 실촬영으로 통과 처리하지 않음. 근거 `video-dualCapture-r7/hud-persistence-cause-r7.md`, `visual-review-status.json`.

- CreatorPIP 실제30분 촬영 종료: r7 run `88B699DD-41D4-45CF-98CD-83EC42F2FBE4`, heartbeat60/마지막1806.1초(시작 countdown·writer 지연 포함; actual 저장본 duration은 완료 후 별도 검증). exact job `3503F802-8F68-452B-9C8A-F13A49BFC393`는 Take-61B2E1AE-482C-4C8E-8BC6-182DE6BC5843 journal로 readback 일치. 중지→idle103.734초/중지→원본Photos106.952초, original PHID2개 저장. PIP 요청·bitrate6842880/foreground-completiontrue/background-enabletrue/HUDnil. 합성·최종 Photos 검증 아직 진행중으로 전체 모드 통과나 삭제를 수행하지 않음. 근거 `video-creator-r7/latest.json`, `creator-own-journal-r7.json`, `creator-own-output-files-r7-1.json` (ClearScene WAV139,396,096B/00:04:25Z metadata; 이는 유효 오디오 검증이 아닌 처리 관찰).

- HUD 정지 cadence 검토(읽기 전용): rideHUD 위치 profile은 bestForNavigation·distanceFilter1m·fitness·automatic pause false. 녹화 telemetry append는 CLLocation callback과 시작시1회뿐이며 주기 refresh는 없다. 정지 중 callback 지연과10초 만료 정책이 충돌할 구조적 가능성은 기록하되 실제 callback 미발생 원인으로 확정하지 않음. 소스/기기/설정 변경 없음; `video-dualCapture-r7/hud-persistence-cause-r7.md` 추가 절 참조.

- 성능 측정 조건: r7 실제 SwiftDriver 컴파일 명령의 `-Onone` 및 개발용 Debug probe 실행을 확인했다. 장시간 합성 소요 시간은 이 Debug 조건의 실기기 측정값이며 TestFlight Release 성능과 동일시하지 않는다. 증거 `benchmark-build-condition-r7.json`, `longrun-build-r7.log`. Creator ClearScene WAV는139,396,096B(00:04:25Z)→336,580,096B(00:11:48Z)로 증가했고00:25:45Z audio-finalMix.mov518,524,538B 생성, 이어서 큐 합성 진행률 .22→.59 증가. 파일 크기/완료 관찰을 최종 Photos 오디오 검증으로 확대하지 않음.

### SOAK301005 — Creator30분 완료·사진 단계 시작

- Creator actual run `88B699DD-41D4-45CF-98CD-83EC42F2FBE4`, job `3503F802-8F68-452B-9C8A-F13A49BFC393`: front/PIP/back Photos3개가 모두 HEVC·1080×1920·약30FPS·1800.23~1800.26초, audio track1·coverage99.999% 이상·PTS/DTS regression0·bounded nonblack decode6개씩. exactPHIDs는 accepted-runs 및 원 report 보존. Creator 실제 HUD configuration nil, PIP만의 검증임.
- start6.027초(3초 Creator countdown 포함), stop→idle103.734초, stop→originalPhotos106.952초, stop→all outputs3508.419초(58분28초), 전체cycle5501.084초(91분41초; 최종 파일 readback 포함). 성능은 Debug/-Onone 실촬영 조건으로 기록하며 Release/TestFlight 속도로 일반화하지 않음.
- 실제 ≤320px JPEG18개(각 영상6개)를 확인: PIP6개 모두 유지, 표본의 명백한 검은 프레임 없음. 고정된 책상 장면은 샘플 전체에서 옆으로 보이며 실제 손 회전 교정/사람 인물 화질/모든 영상 프레임/오디오 청취를 통과한 것으로 보지 않음.
- Photo34회 완료·원본/보정HEIC68개(4032×3024) 구조 PASS; stop→saved2.726~6.519초. Portrait33회 완료·HEIC66개(4032×3024) 구조 PASS; stop→saved4.797~7.485초. MultiPhoto33회는 진행 중. 전체 완료 전 Photos 삭제 없음.
- 실행: `python3 -S run-installed-r7.py`, `python3 -S collect-thumbnails.py video-creator-r7`, `python3 -S collect-thumbnails.py photo-photo-r7`, `python3 -S status.py`. 산출물 `/private/tmp/SG2801-devlogs/SOAK301005/video-creator-r7/measurements.json`, `thumbnails/contact-sheet.jpg`, `visual-review-status.json`, `photo-photo-r7/measurements.json`, `photo-portrait-r7/measurements.json`.

### SOAK301005 — 사진67회 실제 저장 검수·멀티포토 합성 미지원 사례

- Photo34→68 IDs, Portrait33→66 IDs: 촬영별 원본/보정본 job·asset ID set이 report/saved_asset/thumbnail manifest/accepted-runs 사이에서 일치. 중복·누락0, 전부4032×3024 HEIC/public.heic. ≤320px 표본134개 contact sheet 확인, 명백한 공백/검정 이미지 없음. 정지 책상·거치대 장면이며 사람 인물 조명/마스크 화질 검증 아님. 독립 검토 `photo100-ownership-review-r7.md`.
- MultiPhoto r7 첫 실제 셔터 take `F76F8F37-6D8A-432A-8F46-AAE035EB808A`: 후면3원본은 Photos에 저장됐지만 각 singleton phase로 capture PTS spread2.054108833초. kind=sequential/isExactSimultaneous=false/strategy=unavailable이며 calibratedUltraWide 정확동시 합성은 blocked. 이 strict guard를 완화하거나 동시 촬영 성공으로 이름만 바꾸지 않음. 원 report는600초 합성 gate timeout failed, measurements는 최초 timing row 전이므로 빈 배열.
- 좁은 Debug 검사 보완: preserved failed phase0/33요청/0완료/1 UUID job/3 exactID + same durable journal·실제 PHAsset 읽기로 그 첫 셔터 원본을 검증하고 새 셔터32회만 이어서 총100 실제 시도를 유지. requested_contract_completed=false 및 photo_composition_unavailable를 별도 기록; test plan completed는 모든 요청 합성 통과의 의미 아님. 기능/UI/원설정/동시성 guard 변경 없음.
- 최종 삭제 전 이번 report의 false-contract job만 exact verified ID와 per-take lock으로 대조하고 `.SOAK301005-<id>` 숨김 디렉터리에 이동하여 원본/manifest는 보존. 자동 재시도가 삭제한 Photos를 다시 만들지 않도록 test-owned queue만 격리하며 사용자 큐는 유지.
- 근거 `/private/tmp/SG2801-devlogs/SOAK301005/multiphoto-own-manifest-r7-2.json`, `multiphoto-block-cause-review-r7.md`, `photo-multiPhoto-r7/measurements.json`, `r7-multiphoto-failure-preserved.json`, `before-r8/`, `continue-photos-dual-r8.py`. 이번 r8은 Debug/-Onone·실기기용 직렬 build/install 후 사진32회와 DualAspect 실제30분을 진행한다. 전체 완료 전 Photos 삭제 없음.

### SOAK301005 — 사진100회 완료·마지막 DualAspect30분 재검증

- 실제 셔터 합계100(Photo34/Portrait33/MultiPhoto33), Photos 사진233개. MultiPhoto r8 report `41F064CC-CCA0-4988-873E-C805AB4A2EBB`는 새 셔터32회+기존 r7 첫 셔터1회 재조회이며 추가 재촬영 아님. 후면3원본×33=99개가 실제4032×3024 JPEG/public.jpeg로 읽혔고 validation99/99. 사진 코덱 선호 HEIF가 센서 원본을 HEIC로 저장했다고 해석하지 않음.
- MultiPhoto 정확동시 합성33건 모두 requested_contract_completed=false, full_photo_contract_completions=0, unavailable_photo_compositions=33. 이 photo test plan의 완료는 전체 합성기능 성공이 아니라100실제시도 및 저장 원본 검사의 완료이다. 기존 first-shutter raw failedreport/manifest와 capturedAt/phase timings/정확PHIDs 보존.
- MultiPhoto 새32셔터 stop→saved min3.238/median3.544/max3.685초; 기존 첫 셔터 재검사 시간은 촬영 벤치마크에서 제외. 최종 peakRSS157.7MB·thermalfair. 전체Photo/Portrait 원본+보정134개와MultiPhoto 원본99개가 중복없는allowlist로 묶임.
- r8 직렬 Debug build-for-testing29.93초 성공·install/실제 이어촬영. production 변경은 DualAspect genericcrop 제외, 나머지 변경은 Debug 명시opt-in 검사/소유검증·실패원본 보존archive. 현재 DualAspect actual1800초 새 녹화 진행, 전체테스트미완료이므로 Photos 삭제 없음.
- 산출물 `/private/tmp/SG2801-devlogs/SOAK301005/photo-multiPhoto-r8/measurements.json`, `installed-r8-provenance.json`, `source-built-r8.json`, `longrun-build-r8.log`, `photo-continuation-guard-review-r8.md`, `benchmark-summary.json`. `python3 -S continue-photos-dual-r8.py`, `python3 -S collect-thumbnails.py photo-multiPhoto-r8`, `python3 -S summarize-measurements.py`.

### SOAK301005 — 모드별 30분·사진100회 최종 검수와 삭제 대기

- iPhone 11 Pro/iOS 27.0.1, Debug 1.0.2(13)/Swift -Onone 기준. 지원 영상 4모드(Video, MultiCamera PIP/HUD, Creator PIP, Dual Aspect)의 실제 1800초 촬영·저장본 검사를 수행했고, 사진은 Photo34/Portrait33/MultiPhoto33의 실제 셔터 총100회다. 시험계획 7개 완료와 제품 출력 계약 전체 통과는 구분한다. 사진233개·영상11개, 고유 Photos 자산244개. 원본/합성 영상66개 대표 프레임과 사진233개 축소 저장본, 총299개 bounded image를 확인했다. 전체 프레임·원해상도 화질·청취 품질·실제 사람 인물 효과·이동 GPS는 통과 범위에 포함하지 않는다.
- r8 Dual Aspect run D8472E31-09F7-43D9-853A-F7A54E892A8C/job133F0F51-7340-4C93-9A74-0B7148446541: 1801.2초 마지막 recording heartbeat, 실제 저장 원본1800.381667초·가로1800.383333초·세로1800.381667초. 세 자산 모두 HEVC/hvc1·약29.997fps·54,006 video samples·오디오1·A/V coverage 약100%·DTS/PTS 역행0·6/6 decode/nonblack. 원본과 가로1920×1080; 세로606×1080. fullView 세로 출력은 모든6표본에 상하 검정 여백이 있으므로 요청1080×1920 해상도 유지 또는 세로 꽉찬 화면 통과로 확대하지 않는다. outputSize의 source displayRect 최대 높이1080 제한과 일치하며 별도 제품 수정은 하지 않았다.
- Dual Aspect 중지→idle12.990초, 중지→원본 Photos13.346초, 명시적 큐 실행597.073초, 중지→모든 출력611.095초(10분11초), cycle2472.770초(저장본 검사 포함). peakRSS270.2MB·완료 시 thermal serious2. generic aspect crop을 이 모드에서 제외한 production 수정 후, 이전처럼 staging 전에 멈추지 않고 실제30분 재시험에서 두 파생 출력과 원본 Photos3개 저장을 확인했다. 실패한 r7 원본3GB/해시·ffprobe는 보존했다.

| 영상 모드 | 실제 30분 저장 자산 | 중지→모든 출력 | 결과·제한 |
| --- | ---: | ---: | --- |
| Video | 2 | 전체 시간 미확정; crop 약253초, denoise render843.664초 별도 | 같은 r4 실제 take를 r7에서 재촬영 없이 readback. 원본AVC/보정HEVC로 코덱 유지 통과 아님 |
| MultiCamera PIP/HUD | 3 | 2189.218초 (36분29초) | PIP6/6 유지. GPS timeline1개가 TTL10초 후 만료되어 약7.05초 뒤 지도/화살표 누락 |
| Creator PIP | 3 | 3508.419초 (58분28초) | PIP6/6 유지, HUD plan 없음. 정지 장면의 옆으로 보이는 방향을 실제 손 회전 수락으로 확대하지 않음 |
| Dual Aspect | 3 | 611.095초 (10분11초) | 원본/가로1920×1080, 세로606×1080·fullView 여백. 자동 파생 저장이 아니라 실제 명시 큐 실행도 포함 |

- Photo34→68HEIC, Portrait33→66HEIC, MultiPhoto33→99JPEG. MultiPhoto는 순차 rear3 singleton 구성에서 정확동시 합성33/33 unavailable/full contract0; 이를 성공으로 바꾸거나 실제 동시 촬영으로 위장하지 않았다. 첫 r7 셔터 원본3개는 journal·실패 phase·정확 assetID로 r8에서 재조회하고, 새32셔터만 진행했다. 첫 실패 report에는 shutter timing row가 없어 첫 촬영 소요 시간은 벤치마크에 포함하지 않았다.
- 삭제 시작 전 final-review-gate.json에서7개 runID, actual100shutters,244고유자산 및299 bounded image 검수 근거를 대조했다. cleanup manifest는 완료 report 경로만 담고 native 쪽에서 job→validated Photos ID를 재검증한다. native는 테스트 소유 blocked MultiPhoto33건을 .SOAK301005-<UUID> 숨김 archive로 이동해 원본/manifest를 보존하고, 이후 삭제한 사진을 자동 재생성하지 않게 했다. 사용자 큐는 격리/삭제 대상이 아니다.
- 현재 정확244개 PHAsset 삭제 요청이 performChanges 응답을 기다리고 있다. iOS 확인창 여부를 기기에서 확인하도록 요청했다. deleted_count/remaining_count readback 전에는 삭제 완료가 아니며, 일반 앱 복귀·설정99keys 비교도 삭제 후 실행한다. 최근 삭제된 항목의 영구 제거 및 용량 회복은 수행/검증하지 않았다.
- 실행: artifact 작업폴더에서 python3 -S continue-photos-dual-r8.py, collect-thumbnails.py video-dualAspect-r8, make-contact-sheets.py video-dualAspect-r8(번들 Python/Pillow), summarize-measurements.py, cleanup-completed-soak.py. 전체 argv/exit/duration은 commands.txt와 execution.jsonl. 산출물 /private/tmp/SG2801-devlogs/SOAK301005/의 accepted-runs.json, benchmark-summary.json, final-review-gate.json, video-dualAspect-r8/measurements.json 및 thumbnails/contact-sheet.jpg, cleanup-manifest.json, cleanup-exact-asset-allowlist.json, cleanup-test-failure-archives.json. 소스/사용자 WIP 및 실기기 실패 증거 보존; simulator/Git/TestFlight 작업 없음.

- 삭제 대기 중 Mac iPhone 미러링(com.apple.ScreenContinuity)을 실제 확인했다. 대상은 iPhone 11 Pro이지만 화면에 “iPhone 카메라 사용 중 / iPhone 카메라가 더 이상 사용되지 않을 때 iPhone 미러링이 연결됩니다.”가 표시되어 원격 시스템 확인창 접근이 불가했다. 실제 기기 삭제 확인창 텍스트 자체는 관찰하지 못했으므로 prompt가 보였다고 단정하지 않는다. native는 deleting_verified_test_assets에서 performChanges 응답 대기이며 삭제 완료 metric 없음. cleanup native run AAF2C839-F04E-4F22-B34F-8A464B14A5B7의 기존 report를 먼저 조회한 뒤 이어간다. 호스트900초timeout은 PhotoKit 요청 취소/실패 증거가 아니며, 기존 요청이 완료됐는지 확인하기 전 새 delete를 요청하지 않는다. pending-photos-delete.json에 exact244개·기존run/path·복귀 미완료를 남겼다.

### SOAK301005 — 2026-10-05 RELPKG1005에서 삭제 완료 readback

- 기존 PhotoKit 작업을 중단하거나 새 삭제를 요청하지 않고 `Documents/SOAK301005/AAF2C839-F04E-4F22-B34F-8A464B14A5B7/measurements.json`을 재조회했습니다. 최신 상태는 `completed/cleanup_completed/failure=none`이며 `verified_test_assets_deleted`에 requested244/deleted244/remaining0/readbackverified가 확인됐습니다. 기존 사용자 큐·원본·실패 archive는 보존했습니다. 최근 삭제된 항목 영구 제거는 하지 않았습니다.
- 실행: `xcrun devicectl device copy from --device 00008030-001628201AD2802E --domain-type appDataContainer --domain-identifier com.taption.shotguide --source Documents/SOAK301005/AAF2C839-F04E-4F22-B34F-8A464B14A5B7/measurements.json --destination /private/tmp/SG2801-devlogs/RELPKG1005/cleanup11-third.json --timeout 30`. 삭제 완료에 따라 후속 native 검사를 진행할 수 있습니다. Video 코덱·DualAspect 크기/여백·MultiPhoto 정확한 동시합성 등 제품 계약 검증은 별도로 남깁니다.

## SHMUTE1005 — 사진 셔터 무음 설정과 시스템 지원값 검증 (2026-10-05)

- 요청·범위: 사진 셔터 무음. 일반 Photo/Portrait/초점 스택이 공유하는 `CameraCaptureService.makePhotoSettings`와 MultiPhoto의 준비/실제 촬영 설정에 적용했다. 저장소의 실제 `capturePhoto(with:delegate:)` 두 호출 모두 공통 설정을 통과함을 검색·리뷰했다.
- 원인·구현: AVCapturePhotoSettings의 무음 기본값은 false였고 기존 코드에 설정이 없었다. CameraHardwareKit/PhotoShutterSoundConfiguration이 요청마다 해당 output의 `isShutterSoundSuppressionSupported`를 읽어 지원 시만 `isShutterSoundSuppressionEnabled=true`로 설정한다. 요청/지원/적용/미지원 사유를 단일 사진의 `photo_shutter_sound_configured`, 멀티포토의 `photo_settings_prepared`/`photo_request_begin`에 기록한다. 출력 객체를 바꿨을 때도 이전 준비값을 믿지 않는다.
- SDK·공식 문서: iOS18/macOS15부터 제공되며 프로젝트 최소OS26보다 이전 API다. 지원=false일 때 enabled=true로 capture하면 NSInvalidArgumentException을 던진다는 SDK 계약을 근거로 강제 활성화를 하지 않았다. `sdk-shutter-sound-contract.txt`와 Apple 공식 `isshuttersoundsuppressionenabled.md`/`isshuttersoundsuppressionsupported.md` 사본 보관. 공식 링크: https://developer.apple.com/documentation/avfoundation/avcapturephotooutput/isshuttersoundsuppressionsupported 및 https://developer.apple.com/documentation/avfoundation/avcapturephotosettings/isshuttersoundsuppressionenabled .
- 빌드: `python3 -S /private/tmp/SG2801-devlogs/SHMUTE1005/run-validation.py build` → 고정 DerivedData, jobs4, Debug, generic/platform=iOS `build-for-testing`; **TEST BUILD SUCCEEDED**, 37.206초. 빌드 전후 412소스 hash 일치. Debug1.0.2(13), 실행 파일 hash/전체 소스 근거는 build-provenance.json/source-built-all.json. TestFlight 업로드 근거가 아니다.
- host: 같은 스크립트 `host` → 실제 AVFoundation 객체에서 HEIF/JPEG 두 코덱 설정 확인. macOS의 미지원 output에 미리 켜진 무음을 안전하게 false로 지웠고 uniqueID/format/4032×3024/quality 유지. 컴파일/실행 exit0. iPhone 지원이나 실제 무음의 대체 근거로 사용하지 않는다.
- 아이폰18 Pro Max: 같은 스크립트 `native18` → iOS27.2(24B5089g), native XCTest **2PASS/0FAIL/0SKIP**, 7.618초. HEIF(hvc1)/JPEG 모두 requested=true/supported=false/enabled=false/reason=system_not_supported. 설정된 capture session 없이 만든 실제 OS의 AVCapturePhotoOutput/PhotoSettings readback이며 4032×3024/quality3/flash 설정·uniqueID·format 보존을 확인했다. 새로운 실촬영/Photos 저장/청취 시험은 수행하지 않았고 **현재 기기에서 무음 성공은 아님**.
- 설치·사용자 설정: 같은 빌드 설치, native 시험 후 인자 없는 일반 앱 실행 복귀 확인. preferences18-before/after107keys이며 changed_keys=[]; 사용자 설정 덮어쓰기 없음. native 로그에서 기존 MapLibre `MDB_MAP_FULL` 및 Watch앱 미설치 메시지도 관찰했으며 셔터 설정 테스트의 실패나 앱 전체 기능 통과로 해석하지 않았다.
- 아이폰11: 기존 SOAK301005 cleanup UUID AAF2C839-F04E-4F22-B34F-8A464B14A5B7을 정확한 경로에서 재조회했다. 호스트900초 대기 만료 후에도 native running/deleting_verified_test_assets, verified_test_assets_deleted0행. 진행 중인 PhotoKit 요청을 보존하기 위해 앱 종료/새 빌드 설치/이번 native시험을 하지 않았다. 중복 삭제 없음; 이전244개 삭제 완료나 일반 앱 복귀를 주장하지 않는다.
- 코드 리뷰·한계: 별도 읽기 전용 리뷰로 두 capture/준비 경로와 미지원 예외 회피 확인. 초기 availability 우려는 iOS/macOS26 최소 플랫폼 선언과 API18/15 근거로 closed. 공통 설정을 넣은 코드/검증은 완료했으나 시스템 미지원인 현재18의 실제 무음과11 촬영 검증은 미완료로 temp.md에 유지했다. simulator 생성/다운로드, Git 정리·커밋·push, 배포 없음.
- 산출물: `/private/tmp/SG2801-devlogs/SHMUTE1005/`의 commands.txt, execution.jsonl, request.diff, source-before.json/source-built-all.json, device-build-for-testing.log, native18.xcresult/native18-summary.json, settings18-readback.json, host-readback.json, preferences18-delta.json, code-review.md, validation-result.json. 두 native 테스트 이름과 전체 명령은 commands.txt, 실행 수치는 execution.jsonl에 있다.


## LOG11O1005 — 아이폰11 로그 기반 수정·최적화, 실기기 재검증 대기 (2026-10-05)

- 결과: 오류 원인별 수정7파일·독립 리뷰·host3PASS·최종 기기용 TEST BUILD SUCCEEDED. 아이폰11 실제 실행/저장/성능 개선은 아직 확인하지 않았으므로 요청 ID는 temp.md에 유지한다. 사용자 WIP·설정·기존 Photos·큐·대기 삭제 보존; simulator/Git/배포 없음.
- 기기 로그: iPhone11Pro/iPhone12,3/iOS27.0.1의 camera11-before.jsonl 21,654,728bytes/40,198행/깨진행0, UTC2026-10-04T18:59:04Z~2026-10-05T02:41:40Z. MultiPhoto33회 동일 hardwareCost2.0626862 초과 및 AVFoundationErrorDomain -11872 runtime66건. 이 수를 startRunning 두 번 호출 증거로 확대하지 않는다. Portrait1128×1504 NV12에서 pool_allocation158개 sampled log·누계750 failures; old 로그에 CVReturn이 없어 threshold 초과인지 다른 allocation 실패인지는 미확정.
- MultiPhoto 수정: 실제 multi-role committed graph hardwareCost>1만 최대16개의 service-local queue-confined cache에 기억. roles/deviceIDs·global/role별 요청 dimensions/maxPixels·선택 format순번/video subtype/크기/fps ranges/30fps·rotation·지원/선택 photo dimensions를 exact key로 구분. 이후 동일 구성은 single-role 순차 원본 촬영으로 보내며 transient pressure/timeout은 기억하지 않는다. partial success 이후 예산 초과도 남은 역할을 순차 처리. capture configure의 reduceHardwareCost 호출을 제거하여 자동 format/원본 크기 저하 방지; single-role 실제 한도 초과는 오류로 유지. 순차 결과는 exact simultaneous가 아니므로 rear3 정확동시 합성 미지원 문제 자체가 해결된 것은 아니다.
- Preview 수정: CameraPreviewCore에 history와 consumer 보유분을 합친 bounded pool 정책을 분리. 기존 history6/warm1/다음copy1의8개에 LUT/Vision/GPU consumer allowance5를 포함하여13개 상한; warm preallocation1은 유지. analysis consumer2도 별도 등록·제거하고 임계값만 갱신해 live pool/history를 재생성하지 않는다. CVReturn·threshold 여부·상한/consumer allowance 실패 진단 추가. host3개는 bounds/default/portrait 여유 검증이며 실제 Vision/GPU 보유 흐름의 통과 증거는 아니다. pool 생성 실패 시 기존 direct allocation fallback은 이번 변경 범위 밖이고 보존했다.
- 합성 수정: CompositedVideoWriter의 immutable video/audio reader sample에 alwaysCopiesSampleData=false를 읽기 시작 전 적용. codec/canvas/FPS/HDR/color/bitrate/audio passthrough 설정은 그대로 유지. 완료 이벤트에 cumulative sample read/writer wait/append/elapsed seconds를 넣어 실제 병목을 구분. 기존 software CPU 경로와 audio_back_pressure899건만으로 전체 지연의 기여율이나 전후 개선률을 확정하지 않는다.
- 리뷰: writer-change-review.md/preview-change-review.md/multiphoto-change-review.md에서 새 동작의 차단 결함 없음. fixture가 XCTest assertion 실패에도 completed JSON을 쓸 수 있다는 지적은 execution_finished로 수정, xcresult가 통과 여부를 결정하도록 명시. pool threshold 회복·여러 renderer 동시 보유·실제 cache 반복 성능은 native 실행이 필요하다.
- 검증 명령: `swift test --package-path Packages/CameraPreviewKit --jobs 4 --filter previewPool` →3PASS/0FAIL. `python3 /private/tmp/SG2801-devlogs/LOG11O1005/run-validation.py build` →r1 explicit self 누락으로7.344초/code65 실패 보존·수정, r2 TEST BUILD SUCCEEDED38.528초, fixture status 보완 후 r3 TEST BUILD SUCCEEDED6.552초, root가 실제 cache 상한 누락을 확인해 FIFO16과20-key 회귀 테스트를 추가한 최종 r4 TEST BUILD SUCCEEDED24.305초. 공통 실제 Xcode 명령은 아래와 같으며 `commands.txt`/`execution.jsonl`에도 기록. `git diff --check` PASS. 최종 Debug1.0.2(13), frozen compiled/resources/tests414 inputs drift0, binary hash는 build-provenance.json.

```sh
xcodebuild -project ShotGuide.xcodeproj -scheme ShotGuide -configuration Debug   -destination 'generic/platform=iOS' -derivedDataPath /private/tmp/HZBLK92301-device-derived   -jobs 4 -parallel-testing-enabled NO -skipPackagePluginValidation -skipMacroValidation   -allowProvisioningUpdates 'OTHER_SWIFT_FLAGS=$(inherited) -Xfrontend -disable-sandbox' build-for-testing
```

- 실기기 제한: 11은 SOAK301005 exact244자산 PhotoKit 삭제 run AAF2C839-F04E-4F22-B34F-8A464B14A5B7가 running/deleting_verified_test_assets/삭제 readback0행. confirmation extension process는 관찰했으나 삭제창 픽셀은 미관찰. 사용자 조작 질문 대기; 중복 삭제·11 앱 종료·설치 없음. 18은 r2 설치 성공 후 당시11개 보조 native 테스트의 잠금 preflight만169.845초, 본문0. 해당 Xcode만 SIGINT 중단(code75), 일반 앱 launch도 잠금으로 실패. 최종 r4도 설치·apps readback 완료, 설정107→107keys/차이0·덮어쓰기 없음. native 통과·실제 촬영·사진 삭제 완료로 보고하지 않는다.
- 재개 명령: 11의 기존 PhotoKit deleted244/remaining0 응답과 일반 앱 복귀가 먼저 확인되어야 `python3 /private/tmp/SG2801-devlogs/LOG11O1005/run-validation.py native11` 허용(스크립트에 pending guard). 18 잠금 해제 후 보존된 잠금 실패 xcresult/log를 별도 이름으로 옮기고 native18 재실행. native-test-identifiers.json의최종12개는 cache FIFO16/20-key 수명 상한 및 MultiPhoto key/overage 정책·memory-only rear3 반복 촬영, pool/copy/recovery, HEVC Main10 HLG, CPU/GPU720p PIP+HUD benchmark, codec/layout/progress/cancel, portrait/landscape raster 및 delayed AAC 포함. 예정 목록이며 실제 실행0.
- 산출물: `/private/tmp/SG2801-devlogs/LOG11O1005/`의 before/(요청 전414개), source-before.json, camera11-before.jsonl, log-summary-before.json, preview-failures.json, portrait-preview-session.json, processes11.json, cleanup11-before-native.json, request.diff/changed-files, source-built-all.json, build-provenance.json, preview-policy-host.log, device-build-for-testing-r1-failed.log/r2-success.log/r3-success.log 및 최종 device-build-for-testing.log, native18.xctestrun/xcresult/native18-tests.log/preflight-stop.json, install18-final.json/apps18-final.json/preferences18-delta.json, 세 change-review.md, run-validation.py, commands.txt/execution.jsonl, validation-result.json. 전후 실기기 benchmark·최종 기능 통과는 대기.


## RELPKG1005 — 다방면 리뷰·패키지·비용 정리 및1.0.2(14) 배포 — 2026-10-05

- 승인 범위: 누적 WIP 보존, 최대10개 구조 변경(이번 정리8책임), 독립 캡처/미디어/패키지/문서 리뷰·확정 결함 수정, 개발 문서 갱신·완료 항목 정리, main commit/push·clean archive·TestFlight/Internal·웹 확인·인계 프롬프트. App Review 재제출은 변경하지 않음.
- 변경: MultiPhoto finite hardware-cost/정확한 role·device·format·photo·FPS·rotation key/FIFO16를 기존 MultiPhotoModeKit으로 분리. PCM cancellation 전달·한8192frame buffer 재사용·후속 stem 실패 시 이 시도 생성 파일만 삭제. writer Sendable owner로 접근 통일. 제거된 Panorama 활성import audit 정리. 기존 bounded Preview consumer lease·reader copy 제거·HUD geometry·MediaWallClock·셔터 support 정책 통합. hosted test의 직접 package 사본 link를 제거하고 Debug loader를 실제 앱 debug.dylib로 지정하여 중복 class 소유를 없앰.
- 호스트: Preview23·Quality75XCTest+12SwiftTesting·CameraKit490 =600PASS/0FAIL. budget5테스트의 rotation 구분 assertion 추가 후5PASS, PCM cancellation/prefix2PASS. `run-host.py`, `budget-host-final.log`, `audio-cancellation-host.log`, `host-counts.json`. 패키지 audit는 zsh 실행/7manifest·cycle0·금지import0. wrong bash caller 실패도 원문 보존.
- 최종 실기기: round8 iPhone11 Pro/iOS27.0.1 native19PASS·18 Pro Max/iOS27.2beta native19PASS, 각각 중복class경고0·일반실행 복귀·설정 key 차이0. round9는 UI harness만 바뀌었고 앱 SHA가 동일(`c7eb35a9e03b51cafe95a813e2bcca2de229a1b841f136d7bfb44848ef289e53`), native 근거 재사용. 각3take/9JPEG4032×3024·첫 budget rejection1/cache miss1·다음2take cache hit2/추가rejection0·memory-only/Photos 미작성. exact simultaneous는false이며 지원불가를 성공한 동시합성으로 보고하지 않음.
- 실패 보존: 최초18 session_not_running19건중1FAIL은 instrumentation 후 재현 안 됐으나 recovery 결함 수정으로 단정하지 않음. round3 rotation90→0 실제 변경에 따른 legitimate key miss로 cache assertion 실패; fixture의 physical portrait/angle90만 명시하고 production key 보존. round5 app stub loader link 실패→실제 debug dylib loader/직접 사본 제거. round7 UI11 automation mode enable timeout/본문0. round8 UI18 landscapeRight 버튼 hittability1FAIL·세로/Left 화면 확보; reader text 먼저 나타나는 시점 뒤 실제 hittability 최대5초 대기하되 원 assertion·크기·동작 조건 유지한 round9 UI18 1PASS/3pose.
- 보존: 기존 SOAK Photos cleanup은 requested/deleted244·remaining0·verified/completed 확인 후 기기 검사 진행. 사용자 원본/큐/실패 archive 보존. round8 UI18 설정 semantic3개(mode/multicam preview/photo resolution) 차이는 원인 미확정이고 임의 덮어쓰기 안 함; 이후 native/최종UI의 설정 baseline 차이0과 구분. 새 simulator/runtime 없음.
- 범위 제한: synthetic media/native export·GPU foreground·memory-only 실제 캡처는 실제 인물 새Photos/착용 AirPods/GPS주행/손회전/Home·lock OS GPU delivery/Release30분 처리 속도와 별도. 남은 temp ID·pending-validation을 유지함.
- 명령·산출물: `/private/tmp/SG2801-devlogs/RELPKG1005/commands.txt`, `round8/run-validation.py native11|native18`, `round9/run-validation.py build`, `round9/run-ui.py 18|11`, native/UI `.xcresult`, `validation-result.json`, 원 리뷰 및 source snapshot. `zsh Scripts/audit_camera_package_boundaries.sh`, `git diff --check`. Release/Git/Internal 최종 readback은 아래 완료 기록과 동일 artifact를 따름.

- Release·배포 완료: clean main 소스 a3a6491ef5262abca64ccbb705795c84fe41e608/406hash 일치. archive113.010초·export17.530초·upload78.833초/exit0. 앱 및 두 확장1.0.2(14)·iPhone family·Watch 제외·distribution 서명·HealthKit/CareKit 제거·앱 GPU entitlement/profile 일치 PASS. IPA20,560,439bytes, 앱/dSYM UUID42A48857-3263-31B2-8F4E-F98D53ECFB32 일치. Release loadable class4종 각각1회 PASS. stripped 일반 symbol의 nm 최초 검증 실패를 보존하고 같은 archive를 Objective-C metadata 기준으로 재검증했으며 소스 재빌드나 변경 없음.
- TestFlight 완료: Delivery UUID/ASC build ID80c1bca1-b0b2-41ee-8e97-23c1d7e6f289 일치·처리VALID·ShotGuide Internal 관계 포함/IN_BETA_TESTING·ko/en-US 테스트 내용 exact readback. 웹 그룹 목록에서1.0.2(14) 테스트 중, 빌드14 상세에서 내부 그룹/테스터1명 및 모든 그룹 테스터의 접근 가능 설명 확인. 실제 기기14 설치는 검증하지 않음. App Review 제출 변경 없음.
- 최종 UI11 제한: round9 재시도67.724초/runner exit65, 자동화 모드 활성화 timeout/테스트 본문0. 설정99→99·변화0·일반 앱 복귀. 준비 상태 변경 응답이 없어 같은 검사를 반복하지 않음.18 UI1PASS와 native 총38PASS를11 UI 수락으로 대신하지 않음.
- 최종 명령·산출물: python3 /private/tmp/SG2801-devlogs/RELPKG1005/run-release.py, resume-release.py, poll-processing.py, finish-internal-release.py; 정확한 argv는 release-runs.json(인증 값 마스킹). release-verification.json, archive-runtime-ownership.json, upload.log, testflight-api-readback.json, web-readback.json, testflight-internal14.jpg, ShotGuide-1.0.2-14.xcarchive, export/ShotGuide.ipa. 소스 커밋/push 후 문서만 후속 커밋하며 최종 원격 일치·clean은 final-git-readback.json에 기록.

## CRTPVW1005 — Creator 카메라 미리보기 상단 확대 — 2026-10-05

- 원인: Creator prompt geometry가 이미 만든 작은 상단 pane에 저장 영상 비율의 aspect-fit을 다시 적용해 중앙 미리보기가 축소됨. pane만 넓힌 round7 실제 화면은 saved crop 옵션에서 fillsBounds=false라 영상 좌우 여백·상단 빈 공간이 남아 미완료로 판정.
- 수정: single Creator viewport는 전체 pane, camera minY는 action row38pt+4pt 아래로 확대·기존 maxY/prompt 경계 보존. native/LUT 두 경로에서 명시적 aspect-fill. source-fit crop guide는 이 fill 화면에서만 제외; capture resolution/FPS/codec/bitrate·prompt5rows/버튼·다른 모드/PIP/편집pane 유지.38+22의 toolbar 치수는 공유 상수로 기존 값 그대로 사용.
- 실제 화면: iPhone18 round9 UI1PASS, portrait/landscapeLeft/landscapeRight의 영상이 가용 camera pane을 채우며 prompt 경계·조작을 유지함.18 세로 스크린샷에서 상단 메뉴 아래~prompt 위까지 실제 영상/프리뷰 모서리 설정 버튼 확인. iPhone11 최종 UI 검사는 자동화 활성화 timeout/runner exit65·본문0으로 미실행.11 화면 수락만 대기로 남김. injected pose라 실제 손 회전 저장본 수락은 아님.
- 산출물·명령: `/private/tmp/SG2801-devlogs/RELPKG1005/creator-preview18.png`, `creator-preview-screenshots.json`, `creator-preview-review.md`, `round9/ui18.xcresult` 및attachments, `python3 .../round9/run-ui.py 18`. source `ShotGuideCameraView.swift`, `CameraControlsView.swift`, `CameraUIModels.swift`.1.0.2(14) 배포 및 ShotGuide Internal 접근 readback 완료. 확대를 위해 화면 표시만 aspect-fill하므로 센서 시야 일부는 미리보기 경계에서 잘릴 수 있고 저장 해상도/화질은 유지.

## APRV141005 — 앱 심사 빌드1.0.2(14) 교체·재제출 — 2026-10-05

- 요청/원인: 사용자 최신 요청에 따라 심사 대상도 현재 TestFlight1.0.2(14)로 변경. 실제 이전 심사 대상은1.0.2(11)/build ID e5aeff31-df3e-4360-b970-464a57f42362, 심사 제출 ddbe7a1d-2908-455f-8bcd-626e7a56b4a8/WAITING_FOR_REVIEW였음.13으로 가정하지 않고 API·웹에서 확인.
- 수행: 기존 심사 제출을 사용자 승인 범위에서 회수(UI 제출 취소/확인), API COMPLETE와 버전 DEVELOPER_REJECTED 확인. 버전 ID1b13ffbd-7e29-4a09-a338-6057e63c680b의 build 관계를80c1bca1-b0b2-41ee-8e97-23c1d7e6f289로 변경. preReleaseVersion1.0.2/build14/앱6804921457/VALID·expiredfalse·usesNonExemptEncryptionfalse를 대조. 심사 메모1552문자에 Guideline2.5.1 HealthKit/CareKit·심박수 제거, CoreLocation/CoreMotion HUD 설명과 Creator 확대/오디오·MultiPhoto 개선을 반영.
- 보존: 모든 ko/en-US localization attributes, 심사 연락처/demo-account attributes, copyright·releaseTypeAFTER_APPROVAL·플랫폼·버전 정보의 exact before/after 비교 PASS. 영어 화면의 기존 스크린샷6개 유지. 기존 빈 초안1개를 재사용하고 다른 빈 초안은 보존. 앱 소스·배포 archive·Photos·기기·시뮬레이터 변경 없음.
- 최종 제출: 기존 초안66c9721b-55bf-4e97-90e6-e2e1e9a4f5b4에 버전1.0.2(14) 단일 항목 추가 후 UI 심사를 위해 제출1회. submittedDate2026-10-05T05:29:37.541Z(14:29:37KST). API 버전/제출 모두 WAITING_FOR_REVIEW, itemCount1·정확한 버전 관계 및 build14 확인. 웹 receipt의1개 항목 제출됨, 재조회한 제출 상세1.0.2(14)/심사 대기 중/동일submissionID·날짜 확인. Apple 승인 완료는 아님.
- 검증기 보정: 첫 readback의 items GET에서 include=appStoreVersion을 생략해 응답에 관계data가 없었고 matching assertion 실패. 같은 초기 응답에도 버전·제출WAITING_FOR_REVIEW/제출 날짜/항목1개가 기록됨. 초기 근거를 보존하고 include를 지정한 읽기 요청으로만 재검증 PASS; 최종 제출을 반복하지 않음.
- 문서 검증: python3 /private/tmp/SG2801-devlogs/APRV141005/verify-documents.py 및 git diff --check PASS. 현재 개발 문서10개의 로컬 링크 누락0, 배포 소스406개의 archive hash 차이0. 문서만 변경했으므로 기존 Release 검증을 재사용.
- 실행/근거: python3 /private/tmp/SG2801-devlogs/APRV141005/replace-build.py, readback.py; commands.txt와 api-commands.jsonl에 API·UI 순서/HTTP 상태 기록(인증 비노출). review-api-readback.json, review-web-readback.json, review-submitted14.jpg, review-notes.txt, initial-readback/ 및 final-git-readback.json. 완료 APRV141005만 temp.md에서 제거하고 기존 실기기 수락 대기는 보존.

## CRTOVR1005 — Creator 싱글 전체 화면·프롬프터 오버레이 — 2026-10-05

- 요청/원인: 싱글 Creator는 전체 화면을 카메라 미리보기로 쓰고 프롬프터를 겹치며 파란 배경에50% 디밍 추가. 기존 camera pane은 reader와 분할되어 reader 뒤·toolbar/하단 조작부 뒤에 live 영상이 없었음.
- 구현: ShotGuideCameraView의 싱글 camera frame을 safe-area 포함 전체 화면으로 확장. 기존 native/processed preview의 공통 aspect-fill 유지. 기존 프롬프터 위치·5줄·타이머/seek·편집/keyboard·level/grid pane 보존. 배경 tint 위/reader·editor 콘텐츠 아래에 Color.black.opacity(0.5), hit testing disabled를 추가. PIP는 기존 frame/배경을 유지하고 capture/encoding/export 설정은 변경하지 않음.
- 빌드/설치: python3 /private/tmp/SG2801-devlogs/CRTOVR1005/run-validation.py build, generic iOS/고정 DerivedData/jobs4/Debug build-for-testing 두 번 TEST BUILD SUCCEEDED(46.262s/23.162s; 두 번째는 센서 메뉴 접근성 UI assertion 추가). 소스406hash 기록.11 개발 앱1.0.2(14) 설치/readback 및 일반 실행 성공. 제출된14 archive와 다른 로컬 개발 소스임.
- UI 검사 한계: run-validation.py ui11은 runner의 automation 활성화 timeout/exit65·실제 test body0. xcresult summary의 실패1은 runner 초기화 오류이며 제품 테스트 실패1로 쓰지 않음. 재시도하지 않음.18은 잠금(passcodeRequiredtrue) 후 연결4000/usage assertion4016, 설치·UI 미실행. 사용자 준비 질문은 남겼고 임의 simulator 생성 없음.
- 실제 화면: devicectl capture screenshot으로11의 preview11-portrait.png, preview11-landscapeLeft.png, preview11-landscapeRight.png, preview11-pip.png 확인. 세 single 화면 모두 live 영상이 screen 가장자리·toolbar/하단 촬영부·reader 뒤를 채우고 파란 배경에서 camera가 비침. 메뉴 버튼도 하단 오른쪽에 노출됨. PIP는 기존 분할 camera pane/파란 바탕 유지. root 및 독립 Luna 읽기 전용 검토가 같은 화면 결과를 확인함. 가로는 injected pose이며 실제 손 회전 증거가 아님. 화면만으로 touch·keyboard·녹화/저장 통과를 주장하지 않음.
- 보존: ui11 뒤 preference raw delta0. 직접 화면4장 뒤3개 JSON 값의 키 순서만 byte delta(camera.dualAspect.previewConfiguration/camera.lut.regions.multiPhoto/camera.multicam.previewConfiguration), decode 후 semantic delta0. 사용자 설정을 덮어쓰거나 복원하지 않았고 인자 없는 정상 실행으로 복귀. 이전 SOAK PhotoKit 삭제244/remaining0/completed exact gate를 확인한 뒤 검사 시작. Photos·원본·Release·다른 소스 보존.
- 명령/산출물: run-validation.py build/ui11, capture-preview.py11 및 commands.txt·execution.jsonl, build-for-testing.log, build-provenance.json/source-built.json, ui11.xcresult/ui11-summary.json/ui11-readback.json, native preview PNG4장·screen/launch JSON, preferences11-screens-semantic-delta.json, review-notes.md, verification-result.json. 모두 /private/tmp/SG2801-devlogs/CRTOVR1005/. 구현/11 화면 확인과 조작/18 수락 대기를 구분하여 temp ID 유지. 새 커밋·TestFlight·App Review 변경 없음.

## ACTPER1005 — Video·MultiCamera 안정화 적용 및 저장 경계 보완 — 2026-10-05

- 요청/원인: Apple 기본 카메라 Action보다 약하다는 Video·MultiCamera 보고를 조사. Creator Single에서 정규화된 Video 대신 Creator mode를 안정화 정책에 전달하고, MultiCam 출력에 요청을 연결하지 않던 경로를 확인. 안정화 프레임의 single preview route/demand, native preview 모드와 capture 모드의 별도 지원 상태, async startup의 오래된 readback도 보완.
- 구현/구조: 기존 VideoModes/VideoModeRuntime 및 CameraModesKit의 공통 정책·runtime을 사용. Off/Low/Medium/High/Action/Auto 요청과 실제 active를 구분. native preview는 별도 Auto 지원을 읽고 HW only를 기본으로 유지하며, SW + HW는 사용자 명시 선택만 적용. 새 외부 의존성 없이 기존 패키지 안에서 정책·포맷/cache·timeline 책임을 정리.
- 포맷 보존: 같은 선택 센서·출력 치수/FPS/HDR에서 요청 안정화를 지원하는 포맷을 우선. warm retain에도 호환 포맷 존재를 검사하고 plan cache key에 mode raw 값을 포함. 공유 입력도 기존 협상 출력 계약을 유지. 지원 렌즈 자동 교체·해상도/FPS/HDR/화질/bitrate 선제 축소 없음. warm 취소 시 requested/preferred/active 전체를 복원하는 회귀 통과.
- 지연 timestamp 결함: 18 r7 High 짧은 MultiCam 녹화가 첫 저장 프레임 미수신으로 실패. 첫 callback 후 writer-ready clock을 epoch로 삼아 안정화로 늦게 도착한 source PTS를 거르는 경로를 확인. source capture epoch와 bounded audio retention(최대 1024 packet·6초)으로 수정. 실제 AVAssetWriter에 현재 host clock보다 2초 이전 PTS를 넣는 host 재현은 수정 후 통과. 최초 epoch와 writer 준비·전달 지연은 별도 진단값.
- 종료 보완: stop source timestamp 이후 marker까지 양 센서 tail을 대기하며 raw/PIP/Horizon이 같은 atomic video admission 결과를 사용. ignored audio는 Horizon에도 전달하지 않음. 취소 중 sleep spin 방지. 최대 6초/critical 중단을 기록하고 noncritical timeout은 원본·sidecar 보존 후 명시 실패. 마지막 한 audio packet의 경계 교차와 파생 트랙 최종 정렬은 별도 수락 범위.
- lifecycle 보완: isFinishingRecording으로 종료 중 start/record/format/Horizon/rotation을 보호. stop/reset 전체 pending teardown lease는 finalizer waiter 해제 후에도 resetGraph 완료까지 유지하고 새 start가 기다림. 마지막 native fixture는 종료 중 reconfiguration 거부, concurrent reset, reset 뒤 restart session running을 검사. 읽기 전용 독립 리뷰에서 남았던 좁은 경쟁과 중첩 reset→stop deadlock 우려를 재검토해 추가 확정 결함 없음.
- 호스트: 정책/preview route·demand 22 PASS, mode별 format cache 5 PASS, 실제 writer/source timestamp·stop boundary 7 PASS, 총 34 PASS/0 FAIL. 각각 `host-preview-stabilization.log`(13.654초), `host-format-cache.log`(13.010초), `host-timeline-r3.log`(16.493초). 변경 없는 검사는 영향 분석으로 재사용. 처음 timeline 검사 compile 오류와 중간 r2 성공 자료는 보존.
- 최종 빌드: `python3 /private/tmp/SG2801-devlogs/ACTPER1005/run-validation-r12.py build`는 고정 DerivedData/jobs 4/Debug `TEST BUILD SUCCEEDED`, 40.189초. 소스 408 SHA drift 0. 로컬 앱 1.0.2(14)는 앞서 배포·제출한 Release 14 archive와 다른 WIP 소스.
- 최종 실기기: `run-native-r9.py 18`과 `run-native-r9.py 11`을 직렬 실행. 각 2 PASS/0 FAIL/0 SKIP, Xcode 실행 33.960초/25.698초. 요청별 적용·HW only native preview·warm format 유지와 취소/종료/restart 및 실제 raw front/back HEVC 파일을 확인. XCTest runtimeWarnings 0은 기존 MDB_MAP_FULL/SFsymbol/WC console warning 제거를 뜻하지 않음.
- 전환 probe: Off→Low→High→Auto→Action→Off 1회씩의 native 구성·readback 총 시간은 11 약 1255/1479/1451/187/1421/193ms, 18 약 1077/1828/1917/759/805/833ms. 첫 preview 연결·필수 150ms settle·capability 조회까지 포함하므로 production 요청→ready latency나 개선률로 쓰지 않음. 원값·실제 앞/뒤 active·HW cost는 `stabilization-transition-benchmarks.json`에 보존.
- 실제 MultiCam 파일: 11 High 앞·뒤 active 3, HEVC 1920×1080/30fps, video 3.133333/3.100000초(94/93 frame). 18 High 앞·뒤 active 3, 동일 계약/video 3.133333/3.100000초(94/93 frame). 18 명시 선택 UltraWide front+rear Action은 active 5·sensor ID/출력 계약 보존, 동일 HEVC 1080p30/video 각각 2.700000초(81 frame), asset 약 2.710937/2.700000초. 3초 요청에 ±0.35초 native 검사는 통과했으나 정확한 3초 시작·끝 또는 무손실 동기화를 주장하지 않음. 실제 VBR은 장면에 따라 약 7Mbps로 다르며 encoder 정책 보존과 byte-identical bitrate를 구분. AAC 트랙 존재는 확인했지만 청취·AirPods 녹음 수락은 아님.
- 지원 구분: 18의 전면 TrueDepth/Wide에는 enhanced 1080p30 MultiCam 포맷이 없고 UltraWide에는 8개. Action fixture만 명시적으로 UltraWide를 선택했으며 production의 사용자 렌즈를 자동 교체하지 않음. 기본 선택 front Action 미지원/후면 active 5는 기기 전체 미지원과 다름. 11에는 이 조건의 Action 호환 front가 없어 명시 미지원, High raw 저장을 통과.
- single 재사용: 11 `native11-r5` Video·Creator High 실제 파일은 HEVC 1920×1080/약 29.97fps/약 3.10~3.17초, 18 `native18-r6` Action 파일은 HEVC 1920×1080/약 30fps/약 3.04~3.07초. 이 경로의 CameraCaptureService/Controller/FeatureModels·preview 정책 및 기존 mode mapping은 후속 MultiCam 수정의 영향이 없어 `validation-reuse.json`으로 재사용. 18 r5 background/session interruption 실패는 보존하고 사용자 전경 유지 후 같은 source r6 PASS로 분리. 초기 r4 두 기기 각 5 PASS는 당시 정책/preview·Creator/Horizon 회귀 근거이며 최신 MultiCam 저장은 r9 자료를 사용.
- 픽셀/체감 제한: 최종 앞·뒤 파일 6개에서 1초 프레임을 추출해 실제 장면/black frame 아님을 확인. 18 Action의 큰 움직임 프레임에는 강한 블러가 보여 Apple 동등 성능·화질 통과·흔들림 감소율을 주장하지 않음. Apple Camera Action과 같은 밝은 장면·동작의 handheld 대조 촬영은 미응답/미측정. Horizon roll-only/HW off 기존 정책은 그대로이며 live PIP/HUD 합성·오디오 tail/Photos·UI·실제 손 회전은 raw 파일 계약과 별도.
- 보존/readback: 최종 fresh preference 11은 99→99, 18은 107→107, raw/JSON 의미 변경 0. r4~r8 fresh 검사도 변화 0이나 별도 18 r2→r3 이전 baseline delta 9개는 원인 미확정으로 보존. Photos 추가·삭제 0, SOAK 기존 삭제 완료 gate 확인 후 설치, 두 기기 인자 없는 일반 앱으로 복귀. 11 UI automation 기존 timeout 및 20MB/POSIX60 진단 부분 파일은 같은 조건으로 반복하지 않음. simulator 생성·Git·TestFlight·App Review 변경 없음.
- 명령/근거: 위 실행과 세 host `swift test --package-path ShotGuideCameraKit --jobs 4 --filter ...`의 정확한 명령은 `commands.txt`, 시간은 `execution.jsonl`. `analyze-native-evidence.py 18 9`/`11 9`로 xcresult export·ffprobe·frame·preferences를 정리. `verification-result.json`, `host-test-counts.json`, `source-built.json`, `build-provenance.json`, `validation-reuse.json`, `native11-r9.xcresult`/`native18-r9.xcresult`, 두 `*-evidence.json`·attachment MOV/JSON 및 `frame-review.json`, `analysis-review.md`/`preview-review.md`/`format-review.md`/`timeline-review.md`가 모두 `/private/tmp/SG2801-devlogs/ACTPER1005/`에 있음. 완료된 구현·native 계약을 기록하고 실제 Apple 비교 수락은 temp ACTPER1005에 유지.


## ACTLAT1006 — 액션/High 미리보기 지연 최적화 — 2026-10-06

- 결과: 최종r5 iPhone11 Pro(iPhone12,3/iOS27.0.1 24A446) 실제 카메라 benchmark1PASS+MultiCam 전환1PASS/FAIL0/SKIP0. 사용자 출근 지시 이후 검증은11만 진행. source417 SHA drift0·기기용 TEST BUILD SUCCEEDED40.635초·host VideoStabilizationPolicyTests11PASS. 변경 없는 초기11PASS는r5 정책 추가 후 재실행으로 대체.
- 원인: single Video/Creator stabilized data preview에 녹화용 High3/Action5 lookahead가 걸림. 자동 output dimensions만으로는 Video preview-sized가 보장되지 않는 SDK 조건도 확인. r4의11은 preview-sized=true여도 해당format이4/6을 미지원하여 data3 및 약1.596초 지연 유지. 같은 실패 경로를 반복하지 않고 지원standard1을 독립preview에만 적용하는 정책으로 변경.
- 구현/구조: VideoModes에 recording-independent fast preference4→6→1 순서와 shared recording sample 보호. VideoModeRuntime에 ActionPreviewOutputRuntime(추가 의존성/새product 없음). 일반 Video/Creator single은 display-only main proxy·Enhanced는 native-size 녹화 main3/5+별도 proxy/queue. High/Action 녹화 선택·encoder/HDR/raster/FPS/bitrate 정책은 바꾸지 않음. LUT/software aperture renderer의 CameraSensorDriver 소비 경로 유지. actual format/connection support·preferred/active·hardware cost·rejection은 분리 확인.
- 순서/복구: graph transaction 시작에 old proxy detach→main port 재연결→proxy 구성. r2의 Enhanced 재구성 때 main data connection nil/녹화 거부 회귀를 해결. reset/renew/deinit/세대 전환에서 proxy sink nil, preview binding revision/generation 및 capture host time cutoff로 오래된 표시만 제한. recorder append는 cutoff 밖. 수동connection→output 역순 cleanup. optional proxy commit 실패면 invalid graph를 retire하고 같은 settings/session family/consumer를 보존하여 proxy만 제외해1회 재구성, 기존 Enhanced single-input fallback 전에 판단. 강제 실패 경로는 정적 리뷰만 수행했고 실기기 fault injection을 PASS로 주장하지 않음.
- 실제 비교: 동일1920×1080/30fps/HEVC/SDR/High 선택에서 capture timestamp→CameraSensorDriver callback entry 중앙값/최적화p95를 측정. Video1580.322→77.749ms/p95 81.438ms(95.080% 감소,60sample), Creator single1579.058→77.797ms/p95 80.808ms(95.073%,60sample), Enhanced1581.328→77.683ms/p95 90.838ms(95.087%,63sample). preview active1, recording active3 유지. hardware cost 일반/Creator0.5061111·Enhanced0.5. latency probe baseline은 해당 preview 연결만3으로 되돌려2초 settle+2초 실제 frame window를 읽으며 recording output의3을 바꾸지 않음.
- 실제 파일: 세 경로 각3초 녹화 후 실제 local HEVC1920×1080파일 및 audio track1, 전체 ffmpeg decode exit0/stderr없음. Video/Creator 약29.984fps·video3.068333초, Enhanced track probe29.665fps·video3.135초(native asset duration3.153333초)로 기록. 각1초 frame은 실제 책상 장면·black frame 아님을 시각 확인. codec/raster/FPS 계약 검사는30±0.5fps, duration>2초. bitstream VBR 약일반7.81Mbps·Enhanced5.81Mbps는 장면/경로에 따른 실제값이며 비트레이트 정책 보존과 byte-identical bitrate를 구분. 오디오 존재는 청취/AirPods 검증이 아님. Photos 생성/삭제0·로컬파일을 Photos 수락으로 대체하지 않음.
- lifecycle/멀티카메라: Enhanced generation1007 staged reconfigure 뒤 main active3+preview active1, Enhanced 해제 뒤 optional proxy 제거/movie3+display1 유지. MultiCam HW only에서 Off→Low→High→Auto→Action→Off, 양 센서format/1920×1080/30fps/output계약 보존.11 High양측active3, Action양측format미지원/active0/appliedfalse. native preview connection은 stabilization supportfalse/active0이며 이 결과를 fast native preview 보정 성공으로 해석하지 않음. dual SW+HW recording data sample 경로의 지연 개선은 주장하지 않음.
- 지원/한계:11 선택format은Action5·preview4·lowLatency6 미지원으로 High/previewstandard1만 실기기 통과.18 중간r2에서 Enhanced 전용preview4 약42.735ms는 관찰했으나 main recording connection nil로1FAIL·부분 결과였고 일반Video/Creator는data5 약1.58초 유지. 최종r5의18검사/설치는 사용자 지시에 따라 수행하지 않음.4K/60fps/HDR·live GPU 화면 presentation·실제 이동/손떨림/화각 체감 및 Apple 기본 카메라 동등 성능은 별도 수락. temp ACTLAT1006은 해당 미완료 수락만 유지.
- 실패/리뷰 보존: r1 build는DEBUG조건 때문에 probe메서드가 테스트에서 보이지 않아65→기존 runtime opt-in guard로 수정. r3 build는 staged reconfigure argument label65→실제 signature로 수정.18r2/11r4 기능 실패와 부분attachment를 덮어쓰지 않음. 독립 읽기 전용 review-r5는 확정 결함 없음, 최대한번의 preview-only binding 경쟁 가능성을 기록(녹화 영향 없음). 기존 MDB_MAP_FULL/WC console경고는 제거한 것으로 보고하지 않음.
- 보존/일반실행:11의r4/r5/nativeMultiCam 각각fresh before와 최종normal의preferences/mode-settings 의미 변화0, 전체417source hash변화0. 검증 종료 후 테스트 인자 없는11 일반 앱 실행 success. 기존 사용자자료/Photos/WIP·배포archive 보존. 추가simulator/runtime·Git/commit/push/TestFlight/App Review변경0.18추가검사/설치0.
- 명령: `swift test --package-path ShotGuideCameraKit --jobs 4 --filter VideoStabilizationPolicyTests`; `python3 /private/tmp/SG2801-devlogs/ACTLAT1006/run-validation.py build r5`; `run-validation.py native 11 benchmark-r5 r5`; `export-results.py benchmark-r5 11`; `analyze-results.py 11 benchmark-r5`; `run-validation.py native 11 multicam-r5 r5 testACTPER1005MultiCameraAppliesChoicesAndKeepsFormatsOnWarmReuse`; `export-results.py multicam-r5 11`; `return-normal.py r5 multicam-r5 11`; `git diff --check`. 완료label은 재실행하지 않고 새label로 이전 terminal 결과를 확인. 정확한 argv/ffprobe/ffmpeg 명령은commands.txt.
- 근거: `/private/tmp/SG2801-devlogs/ACTLAT1006/validation-result.json`, `final-preservation.json`, `11-benchmark-r5-evidence.json`, `source-build-r5.json`, `implementation-r5.patch`, `commands.txt`, `execution.jsonl`, `host-stabilization-r5.log`, `11-benchmark-r5.xcresult`, `11-multicam-r5.xcresult`·attachmentJSON/MOV/1초frame,`review-r5.md` 및 초기리뷰/실패로그. 실행 절차는docs/development-validation.md ACTLAT1006.

## QRPHOTO106 — 사진 QR 인식·웹 링크 열기 (2026-10-06)

- 요청/범위: 사진으로 QR을 읽어 링크 연결. 사용자 최신 기기 지시에 따라 iPhone11 Pro만 검증했다. 앨범의 현재 선택/로드 완료 사진과 시스템 사진 선택기 이미지에 같은 생산 컴포넌트 적용. 촬영 모드/카메라 graph/사진 저장 경로를 바꾸지 않는다.
- 구현: CameraCore.PhotoQRCodePayload에 HTTP(S)/www 웹 URL 정규화·중복 제거, 비웹 내용은 읽기/복사만. 기존 ImagePipeline product의 actor scanner는 Vision QR-only, EXIF 8방향/encoded data/file/CIImage, 읽기 순서와 단일 worker, Task 취소→VNRequest.cancel 연결. 앱 모델은 사진 이동/닫기 시 generation+Photos request+deadline+task 취소, 늦은 결과를 무시한다. 선택 이미지 자동 인식은 이웃 prefetch에서 실행하지 않으며, QR 버튼의 원본 재검사도 current/local-first이고 cloud-only이면 다운로드 버튼을 명시적으로 눌러야 한다. 한 웹 QR은 링크 열기·상세/복사, 여러 QR은 목록에서 선택, 텍스트 QR은 내용/복사. 사진 로딩/원본 파일·Photos 품질은 유지.
- 최종 소스/빌드: r3 422source SHA drift0, TEST BUILD SUCCEEDED(18.086s). r1은 legacy CameraImageKit가 앱에 링크되지 않아 모듈 dependency 실패65; 이미 링크된 ImagePipeline으로 옮겨 r2 성공51.316s, 중간 취소 보완 후 r3 성공. 실패 로그를 보존하고 product/dependency 계층을 추가하지 않았다. URL host 테스트3PASS/FAIL0이며 해당 policy source는 host 실행 당시 r1과 r3 SHA 동일.
- 실기기: iPhone11 Pro, iOS27.0.1(24A446). 최종 QR native9PASS/0FAIL/0SKIP, Xcode14.264s. 생성한 QR을 실제 Vision으로 EXIF8방향, JPEG 복수QR2개, encoded file, 무코드, WIFI 텍스트, 취소/이전 사진, 원본 local-first/명시적 network/late Photos callback 회귀 검사. Photos 원본/cloud 검사는 controlled request adapter이며 실제 cloud 다운로드 성공 근거가 아니다. 이미 취소된 native 요청은 결과를 만들지 않고 다음 사진을 읽는 것까지 확인했으나 큰 원본의 수행 중 취소 반응 시간은 측정하지 않았다.
- 화면/속도: production PhotoQRCodeImageView를 기기 UIWindow에 mount한 PNG에서 QR 링크 열기·example.com·상세 보기·하단 capsule을 시각 검수. fixture 도중 OpenURLAction 호출0으로 인식만으로 외부 사이트를 열지 않는 것을 확인. 700×700 생성 QR의 8회 warm scan 중앙14.211ms,13.783~19.018ms이며 실제 인쇄물/촬영/고해상도 및 사진 로딩 시간을 포함한 종단 성능으로 확대하지 않는다. 실제 앨범 선택/QR 버튼 터치→브라우저는 사용자 UI 수락 대기.
- 앨범 회귀: 같은 r3 PhotoLibraryPlaybackTests6PASS/0FAIL/2SKIP, Xcode9.529s. in-flight 재사용, cloud 안내, local error, stopped/replaced stale result, failed AVPlayerItem 회귀 통과. 기존 실제 Photos 영상 opt-in2개는 비활성화하여 미실행이며 성공에 합산하지 않는다.
- 리뷰/보존: 독립 review-r1의 worker 취소 우려를 VNRequest.cancel로 보완, review-r3 정적 확정 결함 없음. 기기 QR/앨범 각 before 및 최종 normal의 preferences/mode-settings 의미 변경0; Photos 생성0/삭제0, 외부 URL 실행0. 테스트 종료 후11 일반 실행 success/인자 없음. 새 simulator/runtime·18 검사/설치·Git/배포 없음. 기존 MapLibre MDB_MAP_FULL/WC 경고는 QR 결함이나 해결로 계산하지 않는다.
- 명령: `swift test --package-path ShotGuideCameraKit --jobs 4 --filter PhotoQRCodePayloadTests`; `python3 /private/tmp/SG2801-devlogs/QRPHOTO106/run-validation.py build r3`; 같은 helper의 `native 11 qr-r3 r3`, `native 11 album-r3 r3 PhotoLibraryPlaybackTests`; `export-results.py qr-r3 11`/`album-r3 11`; `return-normal.py r3 album-r3 11`; `git diff --check`. 정확한 argv는 commands.txt, 과거 완료 label을 덮어쓰거나 재실행하지 않는다.
- 근거: `/private/tmp/SG2801-devlogs/QRPHOTO106/validation-result.json`, `source-build-r3.json`, `implementation-r3.patch`, `commands.txt`, `execution.jsonl`, `host-url-policy-r1.log`, `11-qr-r3.xcresult`/`11-album-r3.xcresult`와 summary/attachments, `album-r3-normal-state-readback.json`, `review-r1.md`/`review-r3.md`. 화면: `11-qr-r3-attachments/CC75C1DD-AB67-48C5-B1A4-F9BEA6B2169E.png`. 실제 앨범 UI 수락 전까지 temp의 ID를 유지한다.

## RELAPP1006 — 메인 정리·빌드15 배포 검증 (2026-10-06, 진행 중)

- 요청/범위: 승인된 누적 변경 보존·clean main 커밋/푸시, 아이폰11/18 설치, 1.0.2 최신 TestFlight/Internal 및 심사 재제출, 인계 프롬프트. 아이폰18은 사용자 연결 불가 답변으로 설치 대기이며 임의 재시도/시뮬레이터 생성 없음.
- 호스트: CameraContracts47, CameraQualityKit91, ShotGuideCameraKit552 = 690 PASS/실패0. 명령은 `swift test --package-path <각 경로> --jobs 4`. 최초 audit는 ActionPreviewOutputRuntime의 VideoModeRuntime 배치 때문에 실패했으며 실패 로그 보존. 이를 SingleCameraModeRuntime으로 이동하고 세션 그래프와 안정화 적용 책임을 나눴습니다. 수정 후 CameraKit552 PASS, `zsh Scripts/audit_camera_package_boundaries.sh` 및 `git diff --check` exit0. 앱은 두 모듈을 이미 import하고 있으며 새 package/product/외부 의존성 없음.
- 빌드: ASC1.0.2 최대14 확인 후 앱/확장 구성8곳의 CURRENT_PROJECT_VERSION만15로 올림. 마케팅 버전1.0.2 유지. 소스 커밋/기기 검사/archive/업로드/그룹/심사 상태는 아직 진행 중이며 성공으로 처리하지 않음.
- artifact: `/private/tmp/SG2801-devlogs/RELAPP1006/host-results.json`, host-counts.json, module-validation-results.json, package-boundaries.log(최초 실패), package-boundaries-final.log, release-gate-review.md, release-plan.json, install18-status.json. 실행 명령·최종 readback은 같은 디렉터리에 남깁니다. 기존 세부 기능 근거는 각 요청의 validation-result와 test.md를 재사용하며 설치만으로 수락을 확대하지 않습니다.

### RELAPP1006 최종 배포·재제출 readback (2026-10-06T01:11:11.384085+00:00)

- Git: 사용자 WIP101파일을9d4fab3에 보존, 새 source2개의 EOF blank를c2278d7에서 정리. staged diff check가 처음 두 untracked source의 EOF를 발견했고 누적 diff check도 수정 뒤 통과했습니다. clean/main=origin 앱 소스 `c2278d71fed86e55cae016f2d27b5975a9c85714`, source429SHA archive 기준. 이후 문서만 수정하며 최종 main-final-readback을 남깁니다.
- 기기: Debug test build31.469초/422sourceSHA,11 native action-release15 1PASS/0FAIL/0SKIP80.621초. Video/Creator/Enhanced callback 중앙77.390/77.425/77.017ms·P95 약80.65/80.95/80.98ms, 각 baseline 약1.58초. recording3/preview1·Action5미지원. 실제HEVC1920×1080 시험3파일 전체decode0·audio1·비검정 scene 확인. native 종료→11 정상15 실행/설정 의미변화0·Photos 생성삭제0. devicectl 앱 readback version1.0.2/bundleVersion15 확인(초기 buildVersion 키조회 실패는 실제 bundleVersion으로 보완).18 미연결 사용자 응답으로 설치 대기.
- QR 소스 대조: 이전QRPHOTO106 r3 422파일과 현422파일 차이는 build번호·package 책임 이동·두 EOF뿐. QRnative9PASS·앨범회귀6PASS/2SKIP 기존 근거 재사용이며 실제앨범 링크 버튼/cloud-only는 미수락.
- Release: archive·export·upload 각 exit0. IPA bytes21162891,binary/dSYMUUID16C7BBCC-5426-36E4-B1B0-DBF78F63C641, 앱/확장15·iPhone·Watch미포함·서명/HealthKit·CareKit제거·GPUentitlement/profile일치·loadable class4종 각각1회. processingVALID deliveryuuid일치, buildID3aece73b-aa7a-4768-bec1-0007a921dc45. 자세한 시간은release-runs.json.
- TestFlight: ShotGuide Internal/6a07ae25-4122-4f8d-b215-16874a39683b build15 관계·IN_BETA_TESTING·테스터1명, ko/en-US 테스트내용 exactreadback. 웹 그룹 빌드목록 및 테스터 접근 화면까지 확인하고 스크린샷 보존. 아이폰18 실제 설치와 구분.
- 심사: 기존14 submission66c9721b-55bf-4e97-90e6-e2e1e9a4f5b4를 취소한 뒤15로 교체. HealthKit삭제·최신기능/QR검사경로를 메모에 명시, 연락처/demo/모든localized store attributes/AFTER_APPROVAL출시 유지. 기존빈draft에 버전1개만 추가해 제출IDced77b76-53b7-47e2-bb91-d71d5290ba79·submittedDate2026-10-06T01:09:52.247Z·version/submissionWAITING_FOR_REVIEW/WAITING_FOR_REVIEW API/web확인. 승인 완료를 주장하지 않음.
- 근거/명령: `/private/tmp/SG2801-devlogs/RELAPP1006/commands.txt`, api-commands.jsonl, source/prior-validation-source-reuse, module-placement-review, install11-readback, release-verification, testflight-api-readback, web-readback, review-api-readback, main-final-readback 및 최종 스크린샷. test.md·status·README·validation·architecture·pending·새handoff 문서 갱신. 완료없는temp ID/사용자자료·기존큐·18Take596 보존, simulator/다른프로젝트변경 없음.
- 심사 취소의 첫 웹 조작은 dialog까지 적용됐으나 확인 조작은 시간 초과로 서버 상태가 그대로였습니다. 공식 API의 canceled 요청은 CANCELING으로 접수됐고 종료를 즉시 기대한 helper assert가 실패했습니다. 재요청 없이 GET poll로 COMPLETE/DEVELOPER_REJECTED 확인 후15를 연결했으며 빈 draft에 한 항목을 추가/제출했습니다. 최초 상태/예외·cancel-state-poll·공식 schema 자료를 artifact에 보존했습니다. 최종 전체 페이지 증거는 `review-submitted15-full.jpg`이며 WAITING_FOR_REVIEW/15/제출 ID를 함께 확인합니다.
