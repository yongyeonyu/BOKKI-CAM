# ShotGuide 검증 명령 — 2026-10-06 기준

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
- 처리 완료 빌드는 `ShotGuide Internal`에 연결하고 API 관계 + 웹 그룹 목록 + 테스터 화면 최신 빌드 노출을 모두 readback합니다. 진행 중인 심사 제출은 별도 사용자 요청 없이 변경하지 않습니다.
- ASC 빌드 선택은 build number만으로 확정하지 않습니다. altool Delivery UUID와 build ID, preReleaseVersion(앱 버전), uploadedDate를 함께 대조한 뒤 안내·그룹을 변경합니다. 같은 번호의 과거 버전이 조회될 수 있습니다. FINREV1003은1.0.2(12)/`64a0410a-a506-40aa-bc0d-2505baac4673`로 대조 완료했습니다.

## 기기
| 기기 | CoreDevice ID | 비고 |
|---|---|---|
| iPhone 11 Pro (A13, iPhone12,3) | `00008030-001628201AD2802E` | 성능 기준기 |
| iPhone 18 Pro Max | `00008160-000E195A1140000A` | 가변 조리개(f/1.48–4.0), iOS 27 |

ID가 바뀌었으면 `xcrun devicectl list devices`로 다시 확인한다.

## 앱 빌드 (Debug, 기기용)
```sh
cd "/Users/u_mo_c/Documents/taption cam"
pgrep -fl "xcodebuild.*HZBLK92301"   # 비어 있어야 함
xcodebuild -project ShotGuide.xcodeproj -scheme ShotGuide \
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
xcrun devicectl device process launch --device <ID> com.taption.shotguide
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
xcodebuild -project ShotGuide.xcodeproj -scheme ShotGuideUITests \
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
