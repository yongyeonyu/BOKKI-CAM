# 남은 작업·실기기 테스트 (2026-11-24 기준)

남은 작업, 실기기 검증, 결정 대기, 테스트 현황은 이 파일 한 곳에만 둡니다(DOCTEST1118). 끝나고 검증된 항목은 지우고 이력은 git으로 봅니다.

## 0. 사용법·표기

- 기기: [11] iPhone 11 Pro, [18] iPhone 18 Pro Max, [손] 대표님 직접 조작 필요. 라벨 없으면 둘 다. 줄 앞 ID는 출처 작업·리뷰, `(확인 필요)`는 끝났는지 이번 정리에서 확정 못 한 항목.
- 소스 줄 번호는 파일 분리로 바뀌었으니 함수·타입 이름으로 찾습니다. 옛 `파일:줄` 근거는 `git show <커밋>:<파일>`: `git log -- test.md`로 이력을 보고, 핵심은 `357e420`(옛 backlog.md+test.md), `1903d9a`(11/2 이전), `5a5ab11`(11/12까지), `26a3176`(11/12~17 측정 기록), `e3ea6e4`(11/16에 지운 리뷰·점검·결정 문서). 정해진 제품 결정은 `docs/shotguide-session-protocol.md`, 기종별 규칙은 `docs/device-feature-table.md`.
- 줄임말: `dv`=`docs/development-validation.md`, `ver/`=`docs/verification/`. 실기기 실행은 `/tmp/bokki-device-<UDID>.lock`(mkdir) 잠금, 임시 파일은 `/Volumes/BOKKICamWork/tmp/<요청ID>/`(서명 빌드는 이미지 마운트 필요: `/Volumes/외장형HDD/dev-scratch/BOKKI-Cam/BOKKICamWork.sparseimage`).

## 1. 현재 상태 (2026-11-24)

- main: `a5a7b60` DOCUPD1124, `c7ccf46`·`1793089` STORESHOT1124(6.7"·6.5" 스크린샷·미리보기 18개 언어), `27f1a21` RELREVIEW1124, `383ab8f` LISTING1124(18개 언어 문구), `fe309e0` Build 148. push 완료, 작업 트리 깨끗.
- TestFlight: 1.0.3 **빌드 148**(`4399c8d` 기준, 147 이후 CINEMACOLOR1123·LUTOIL1123·`cinema_still_report` 진단 포함) 업로드, Delivery `203d0ccd-7e4a-4be2-8d30-cdf1d3f3023e`, ASC `processingState=VALID`, `BOKKI CAM Internal` 빌드 목록에 포함(영수증 `build/validation/TF148/verification.json`). 테스터 화면 노출은 미확인. 1.0.3 심사에 연결된 빌드는 11/24 ASC 조회로 132(148로 교체 필요, A2).
- 기기: [11]·[18] 둘 다 11/24 `devicectl`에서 `unavailable`(RELREVIEW1124 기기 단위 테스트를 못 돌린 이유). 연결·잠금 해제 뒤 `Scripts/run_device_unit_tests.sh <UDID>`부터. [18] 전용 확인은 돌아온 뒤.
- 단위 테스트(기기 전체, `Scripts/run_device_unit_tests.sh <UDID>`): 11/23 밤샘 [11] 962/0(건너뜀 42), [18] 962/0(건너뜀 36) — 그 뒤 RELREVIEW1123 수정분은 기기 단위 테스트 미실행.
- 호스트(11/23): ShotGuideCameraKit 실패 0, CameraLUTKit 297/0(건너뜀 22)+3/0, CameraContracts 156/0+42, CameraOverlayKit 19/0+47. CameraQualityKit 164/0(건너뜀 5). RELREVIEW1123 2차 수정 뒤 ShotGuideCameraKit·CameraQualityKit 실패 0, 앱 Debug 빌드 성공(기기 설치·실행 안 함).
- 밤샘 결과(NIGHT1123): `build/validation/NIGHT1123/`, `build/validation/IP11NIGHT1101/NIGHT1123-*.results.jsonl`, 메뉴 스윕 `build/validation/MENUSWEEP1121/2026112*`.
- UI 테스트(`ShotGuideUITests`)는 안 돌림(DEVCTL1030). PostHog: Debug 수신 확인, Release(`production`) 수신 미확인.

- NATRAW1121(11/21, `1197c73`): Photo 저장 형식 메뉴의 `Natural`·`Keep DNG`. Bayer RAW 한 장을 `.speed`·RAW 단독으로 받아 `NaturalRAWDeveloper`(`CIRAWFilter`, 샤프닝 0, 휘도 NR 0.05, 색 NR 0.35, 로컬 톤맵 0)로 HEIC/JPG를 만들고 기존 파이프라인(수평·크롭·스탬프·룩·저장)에 넘긴다. 정책 `NaturalPhotoPlan`(StillModes), 호스트 테스트 8/0. [11] 1x 3장: Bayer `rgg4`, 3024×4032, 현상 1.6~2.2초, DNG 별도 자산 저장 확인(`build/validation/NATRAW1121/`). 손으로 고른 사진 포맷에는 Bayer RAW가 없어 Natural일 때는 세션의 photo 프리셋 포맷을 쓴다.
- BAYERZERO1121(11/22): 엔진(`Packages/CameraLUTKit/Sources/CameraLUTRender`)에 자체 Bayer 현상 추가. `BayerRawMetadata`·`BayerRawImage`(DNG 태그·무손실 JPEG 타일을 직접 읽음), `CameraBayerDebayer`(Metal 컴퓨트 `bayerDebayerKernel`: 블랙·화이트 정규화, Malvar-He-Cutler 5×5, AsShotNeutral 게인, ColorMatrix → 확장 선형 sRGB), `CameraFilmRolloff`(하이라이트 숄더 0~1), `RawDevelopEngine`(`.appleCIRAW`·`.bokkiMetalZero`). 기존 공개 API 변경 없음(추가만). 앱은 `NaturalRAWDeveloper.develop(engine:)`, 기본은 Apple, `-ShotGuideNaturalEngine zero`로만 새 엔진(UI 없음). 호스트 `swift test --package-path Packages/CameraLUTKit` 240개 실패 0(새 테스트 15, 그중 1개는 `BOKKI_SAMPLE_DNG` 없으면 건너뜀). [11] Natural 2장을 새 엔진으로 현상·저장(3024×4032, +0.90 EV, Debug 6.4~8.1초). 같은 DNG를 Mac에서 두 엔진으로 현상해 색 비율 1% 안 일치(`build/validation/BAYERZERO1121/`). BOKKI Filter 연결·빌드는 Filter 채팅 몫(미확인).
- LOGFILM1122(11/22): 10-bit·Log 영상용 필름 룩 기반. 엔진 `CameraAppleLog`(Apple Log ↔ 선형)·`CameraLogFilmLook`(Log → 선형 → 숄더 → LUT → 할레이션·그레인)·`CameraFilmLookOptions`. 색 정책 `CameraVideoColorProfilePolicy.recordingPlan`(원본 Log + 뷰파인더 모니터링 / 룩 굽기, 파일 태그 3종), `CompositedVideoWriter.writerColorProperties(sourceExtensions:tagging:)`·`export(fileTagging:)`. `VideoLookPolicy`에 `sourceIsLog`·`logLookBaked`·`monitorsLog`. 프리뷰 가드 `PreviewEffectLoadGuard`(serious: 글로우 끔, critical: 색만, 연속 드롭 3회마다 한 단계, 120프레임 정상이면 한 단계 복귀)를 뷰파인더 그레이더에만 연결(테이크 그레이더는 별도 객체). 라이브 그레이딩 풀에 할당 상한(`liveGradeAllocationThreshold`, 약 384 MB). 숨은 키 `-camera.video.appleLog YES`·`-camera.video.logLook baked`·`-camera.preview.effectGuardThermal 0...3`(UI 없음). **[18] 확인 결과 Apple Log는 `x422`(ProRes 전용) 포맷 11개에만 있고 앱은 그 포맷을 고르지 않아 Log 촬영은 아직 동작하지 않는다**(4-0d).
- RAWSTACK1122·RAWRECIPE1122(11/22): 멀티프레임 Bayer RAW 스태킹과 현상 레시피. 엔진 `CameraRawBurstStacker`·`RawBurstStackMode`(off / uniform3 / hdrBracket3 = 0·−2·+1 EV)가 16비트 선형 프레임 2~4장을 첫 프레임에 맞춰 합친다(블록 매칭 정렬 3단계, 1/4 크기 프로브로 움직임 판정, 움직인 곳은 기준 프레임만, 클리핑된 값 제외, 기준이 날아간 곳은 어두운 프레임). 진입점 `MultiPhotoCompositionProcessor.stackBayerBurst`(남은 메모리에 맞춰 프레임 수를 줄임). 앱: Natural + `-ShotGuideNaturalStack uniform3|hdr3`이면 `AVCapturePhotoBracketSettings`로 RAW 3장을 받아 합친다(플래시가 켜져 있거나 브래킷 불가면 1장). 규격 `CameraContracts`의 `RawDevelopRecipe`·`RawDevelopHandover`(결과 파일 Exif UserComment에 레시피, DNG와는 촬영 시각 키로 짝). 호스트: CameraLUTKit 285/0(건너뜀 22), CameraContracts 148/0, CameraQualityKit 163/0(건너뜀 5) + Swift Testing 18/0. [11] 최적화 빌드 실측(`build/validation/RAWSTACK1122/`): 1장 0.72~1.00초, uniform3 1.85~2.27초, hdr3 1.86~2.25초(실측 노출 0·−2.00·+0.91 EV), 3장 모두 합쳐짐, 메모리 종료 없음. Debug 빌드는 31초라 30초 타임아웃에 걸린다(사진은 늦게 저장됨). Mac 벤치(`mac-bench.txt`): 12MP 3장 정렬+병합 536 ms(병합만 124 ms), 피크 779 MB(프레임 외 457 MB). 남은 것 4-0e.
- RELQA1121(11/21, `d3b9dc0`): 메뉴 스윕 하네스(`Scripts/menu_sweep_ip11.sh`, `ShotGuide/CameraMenuSweep.swift`, `UISweepOcclusion`)와 리뷰 수정. [11] 전체 스윕 `build/validation/MENUSWEEP1121/20261121T182357/`: 17개 시나리오, 컨트롤 544개, 가려짐 0, 눌러도 변화 없음 3(Portrait 줌 1x는 현재값, 4x·8x는 3-6에 기록). [11] 단위 테스트 전체 918/0(`build/validation/RELQA1121/unit11/unit.log`, 11/16 881/0 이후 첫 전체 실행). 호스트: `UISweepOcclusionTests` 6/0, CameraQualityKit 152/0(건너뜀 5).
  - 고친 것(코드 확인 + 빌드, 기기에서 직접 눌러 본 것은 PRMHIT·PRMKBD뿐): PRMHIT1121 Separate 프롬프트의 탭·설정·연필과 Creator PiP의 센서 메뉴·레이아웃 바가 미리보기에 가려짐(사용자 확인: 탭은 됨) / PRMKBD1121 편집기 진입·종료 때 화면 전체 재배치(느림 개선은 사용자 미확인) / WRITERKEY1121 ProRes에 프레임 재정렬 키(`HorizonLockRecorder`, `+HorizonAndRecordingStart`)·H.264 HDR 원본에 HEVC Main10 프로파일(`CompositedVideoWriter`)·0×0 크기 → `canApply` 검사와 코덱별 키 / EXPCLAMP1121 수동 노출 시간을 CMTime 기준으로 범위 안에 / 멀티캠 일시정지 버튼 숨김·독립 렌즈 Dual Aspect 일시정지 오류 알림 제거 / Multi Photo flip 버튼 비활성 / 녹화 중 레이아웃 메뉴 비활성 / 인터벌 사진 중 Quick Take 차단 / 결제 화면: 로딩 중에도 체험·복원 버튼, 재시도 성공 뒤 오류 문구 제거, 잠금화면 촬영분 가져오기가 체험 종료 뒤에도 동작 / 프롬프터: Restart 뒤 음성 위치 재동기화, 녹화 일시정지 때 타이머 프롬프터 정지, 프레임 편집기가 카운트다운·모드 전환에 닫힘 / Front Screen Light·마이크 위젯 편집 줄을 꺼지는 Analysis 섹션 밖으로.
  - RELQA1122(11/22) [18] 결과: 메뉴 스윕 `build/validation/MENUSWEEP1121/20261122T195354/` 17개 시나리오, 컨트롤 545개, 가려짐 1(3-6에 기록), 눌러도 변화 없음 2(Video 0.5x·대본 "Go to First Line" 모두 현재값, 결함 아님). Portrait 줌 0.5~8x는 [18]에서 모두 바뀜. 스윕 시작 때 남아 있던 "Retry previous mode" 배너를 치우게 함(누르면 카메라 재시작으로 스윕이 취소됨, `CameraMenuSweep.swift`). WRITERKEY1121: ProRes + 4K60·4:3·Horizon Lock 세 촬영 모두 죽지 않음. 녹화가 시작되지 않던 것은 PRORESREC1122로 고쳐 [18]에서 세 촬영 모두 저장 확인(4-0). 코드만 고치고 빌드까지 한 것(기기에서 눌러 보지 않음): Portrait 조리개 슬라이더, 바쁜 순간의 비율·프레이밍·센서 선택 유지, `CameraControlsView`의 호출 없는 콜백 6개 제거, `capturePhoto`·AirPods `installTap` 예외 보호, LIGHTOFF1122(Light 패널이 Off / Glow / Starlight / Cinema 네 칸, Off는 Cinema까지 끄고 아래 줄을 모두 숨김, Glow·Starlight를 고르면 Cinema가 꺼짐). [손] 미확인: 4-0 표의 상태 전이 전부.
  - 11/21 스윕 초기 실행 3회가 [11]의 앱 설정(그리드 등)을 바꿈. 지금 스윕은 끝날 때 설정을 되돌림.

## 2. 다음 프롬프트 (Next prompt)

새 Claude Code 세션에 그대로 붙여 넣습니다.

```text
BOKKI CAM(ShotGuide) 작업을 이어 간다. 먼저 AGENTS.md를 읽고 그다음 루트 test.md를 읽어라. 필요한 주제 문서는 docs/README.md 목록에서 고른다.

현재 상태(2026-11-24): main HEAD는 test.md 1절(RELREVIEW1124·스토어 스크린샷·미리보기 18개 언어까지 push), TestFlight는 1절의 최신 빌드 148. 두 iPhone 모두 devicectl unavailable이라 RELREVIEW1124 기기 단위 테스트를 못 돌렸다(연결되면 가장 먼저). 마지막 테스트: 호스트 ShotGuideCameraKit·CameraQualityKit 실패 0, [11] Multi Camera 녹화 3/3·모드 전환 40회·Portrait 5/5·Multi Photo 3/3.

우선순위: test.md 2-1 액션 아이템 표 순서. 사용자 손 작업([손], A1–A3)은 대신하지 말고 상태만 묻는다. 코드·기기 작업은 A6(스윕 연속 실행 막힘)부터. 5절 결정 대기는 내가 정할 때까지 구현하지 않는다.

지킬 것: UIMIN1017A(요청 없이 메뉴·설정·컨트롤 추가 금지, 중복 UI 금지, 필요해 보이면 보고에서 제안), 앱 UI 문구는 영어만, LUT 이름은 도시(중국 도시 제외), 커밋·push·브랜치·TestFlight는 내가 요청할 때만, 실기기는 xcrun devicectl로 직접 실행(DEVCTL1030)하고 잠금 /tmp/bokki-device-<UDID>.lock은 mkdir로 잡고 남의 잠금은 지우지 않는다, 시험 전 기기에 남은 ShotGuide 프로세스를 정리한다(두 프로세스가 겹치면 메모리 측정이 무효), 임시 파일은 /Volumes/BOKKICamWork/tmp/<요청ID>/ 아래에 만들고 끝나면 그 폴더만 지운다, build/install만으로 실기기 기능을 통과시키지 않는다, 필터 엔진(Packages/CameraLUTKit) 공개 API를 바꾸면 BOKKI Filter 빌드도 확인한다.

끝낼 때: 확인된 항목은 test.md에서 지우고 남은 것만 갱신한다(DOCTEST1118). 완료 보고에는 실행 명령, artifact 경로, 확인하지 못한 범위를 적는다.
```

## 2-1. 액션 아이템 (우선순위 순, 11/23 정리)

자세한 근거는 괄호 안 절. 끝나면 이 표와 해당 절에서 함께 지운다.

| # | 할 일 | 누가·어디 | 절 |
|---|---|---|---|
| A1 | ASC에 체험 상품 `com.taption.shotguide.trial7`(비소모성 0원)과 해제 상품 `com.taption.shotguide.unlock` 등록, 계약·세금·은행 확인 | [손] | 3-0, 6 |
| A2 | 1.0.3 버전의 빌드를 132에서 최신 TestFlight 빌드(148)로 교체(API `PATCH`로 가능, 사용자 요청 시), 심사 메모 빌드 번호 교체, 테스터 화면 노출 확인 | [손] | 6, 4-8 |
| A2b | 스토어 등록 남은 것(11/24 문구·스크린샷 6장(iPhone 6.7")·미리보기 영상 18초(886x1920)를 18개 언어에 올림, 전부 COMPLETE; 소스는 11랩스 사진·영상, 합성 `Scripts/store_shots_cam.py`·업로드 `Scripts/testflight/screenshots_upload.py`·`preview_upload.py`; 영상 SAR 1:1 아니면 ASC가 ASSET_FAILED; 6.5" 스크린샷 6장·영상도 18개 언어에 올림(COMPLETE); iPad는 iPhone 전용 앱이라 불필요; Duo 세트(`APP_IPHONE_DUO`)는 다른 앱 이미지라 10개 언어에서 삭제함(11/24); 11/24 점검: 1.0.3에 연결된 빌드는 132(148로 교체 필요), 인앱 상품 0개, 심사 연락처·메모는 채워짐, 앱 개인정보 답변은 API로 못 읽어 미확인; 실제 사람이 본 화면 확인은 남음): 인앱 구입 상품 `com.taption.shotguide.unlock`·`trial7` 등록과 상품 이름·설명 18개 언어(상품이 없어 못 올림), 심사 메모·연령 등급·앱 개인정보 답변 확인 | [손]+코드 | 6 |
| A3 | 손 확인: Portrait 심도 슬라이더 빠르게 끌기, AirPods 녹음 중 일시정지·재개·정지, 결제 화면 Privacy 링크 탭, 인터벌 링 회전·00시 촬영, 인터벌 Enter 버튼, Portrait 연속 촬영 때 조절 화면 흐름 | [손][11] | 3-0 |
| A6 | 메뉴 스윕 한 번에 전부 돌리면 첫 시나리오 뒤 모드 전환이 막힘(원인 미확인): 로그에 첫 시나리오의 최근 촬영 썸네일 누름 → `photo_library_video_requested`·`camera_controller_stopped_cleanly` 뒤 카메라 재시작이 보임. 사진 앱에 시험 사진이 많이 쌓인 영향 가능. 시나리오 하나씩 도는 것은 정상 | 코드 [11] | 3-0 |
| A7 | 결제 기기 확인: 시계 늦은 기기·구매 제한 기기·StoreKit 샌드박스 0원 체험 구매·복원·재설치, 만료 뒤 촬영 거절 | [11][손] | 3-0 |
| A8 | Multi Camera: 늦은 시작 복구(멈춤 재현 방법 필요), Speaker·Split 프롬프터 후 레이아웃 유지, 4초 시작 제한 | [11][18] | 3-0 |
| A9 | 저장 경로 기기 확인: writer 실패 부분 저장, 처리 포기 원본 게시, 은퇴 표식, Horizon 켠 사진·Multi Photo 메모리 | [11] | 3-0 |
| A10 | [18] 돌아오면: 시네마 4K 테이크 눈 확인, 24·48 MP 시네마 사진, ProRes+HDR 메타데이터, 음성 따라가기 실제 목소리, [18] 메뉴 스윕·단위 테스트 | [18] | 3-0, 4 |
| A11 | 남은 P2 코드: 녹화 종료 뒤 시네마 GPU 풀 정리, 드문 시네마 실패 메타데이터, 대기 영상 작업의 옛 LUT id, `systemPressureState` 관찰, 늦게 온 사진 위치·날짜, 잠금화면 캡처 실패 알림, `OpenSourceNotices.txt` LUT 크레딧 | 코드 | 3-0 |
| A12 | 남은 P3 코드: Multi Photo `capturePhoto` 예외 보호, `recentResult` payload 해제, 숨은 키 Release 차단 | 코드 | 3-0 |
| A13 | BOKKI Filter 후속: 옛 LUT id(`Shared/base-looks.json`, `VideoPreviewTests.swift`), 엔진 추가분 빌드 확인 | Filter 채팅 | 3-0, 3-1 |
| A14 | 결정: 결제 화면 요약에 가격 표기, 도시가 아닌 LUT 이름(Maldives·Bali·Santorini·Jeju), 5절 항목 | 사용자 결정 | 3-0, 5 |

## 3. 해야 할 일 — 코드

### 3-0. RELREVIEW1122 출시 전 전체 코드 리뷰 (11/22, 읽기 전용 8영역) · RELFIX1122 수정 (11/23)

확정 P0 없음. 호스트 테스트 7패키지 전부 통과(ShotGuideCameraKit 1096+35, CameraLUTKit 288+7, CameraQualityKit 211(건너뜀 5), CameraContracts 148+42, CameraEngineKit 43+19, CameraOverlayKit 19+47, CameraPreviewKit 29+34). (확인) = 코드를 직접 다시 읽어 확인, 나머지는 리뷰 보고만.
- RELFIX1122(11/23, `15e40f8`) 코드 확인된 P1 9건 수정. [18]에서 확인: ProRes 4K30+HDR 녹화 저장(`video_originals_saved`), HEVC 4K30+HDR 저장, 16:9 Glow만 켠 사진이 4032×2268(게인맵 2016×1134)로 크롭 유지, 룩(Kyoto) 사진이 세워 저장(6048×8064, 방향 1, TIFF 방향 1)되고 게인맵도 3024×4032로 함께 회전. 단위 테스트: `AccessPolicyTests`(시계 앞당긴 체험) · `CameraAuxiliaryImageDataTests`(게인맵 회전) 추가, CameraContracts 149/0, CameraQualityKit 163/0(건너뜀 5), `CameraAuxiliaryImageDataTests` 2/0(기존 게인맵 유지 테스트 포함). Debug·Release 빌드 성공. artifact `build/validation/RELFIX1122/`.
- [ ] RELFIX1122 기기 미확인: 체험 시계 우회 차단(`AccessPolicy.resolve`의 `deviceClock`, 시작보다 1시간 넘게 이른 기기 시계면 만료), 만료 뒤 새 촬영 거절(`CameraAccessGate`, 로그 `capture_rejected` reason `access_ended`), Multi Camera Speaker·Split → 프롬프터 On·Off 후 레이아웃 유지, Multi Camera 프롬프터는 두 센서로 열림, 노출 상한 4곳 `CMTime` clamp, 보정 복원 `formats.contains`. ProRes+HDR 파일의 실제 HDR 메타데이터 유지 여부.
- RELFIX1123(11/23, `b1a7cb6`) 남은 리뷰 반영. 결정: 체험은 0원 IAP, About에 체험 중 Unlock 버튼, 시네마 영상은 번짐 레이어만 저해상도, LUT 식별자 이름 변경+이전. 호스트: CameraContracts 156/0(+swift-testing 42), CameraLUTKit 실패 0(건너뜀 22, 시네마 축소 경로 11개 포함), CameraQualityKit 164/0(건너뜀 5). 앱 Debug·Release(서명 없음) 빌드 성공. [18] 시네마 영상(새 경로) `cinema_video_take_finished`: 4K30 neoNoir 20.6 ms·243프레임·미처리 0, 4K60 nightStepPrinting 13.5 ms·484·0(이전 9.5 ms), 1080p60 cyberAnamorphic 12.5 ms·481·0(이전 8.7 ms). 로그 `build/validation/RELFIX1123/`.
  - 결제: 체험 상품 `com.taption.shotguide.trial7`(비소모성 0원)을 구매해 그 `purchaseDate`를 체험 시작으로 씀, 상품이 없으면(ASC 미등록·오프라인) 기존 키체인 체험. `AccessPolicy.entitlements`(가장 이른 날짜, 철회 무시, 체험은 해제 아님). 키체인 읽기 오류는 미시작으로 보지 않음(`addIfAbsent`). `loadProducts` 로딩 표시, `buyUnlock`은 다시 불러온 뒤 구매 계속. PostHog 로그에서 distinctId·sessionId 제거. `Products.storekit`에 체험 상품 추가.
  - 세션·예외: Multi Cam 시작 4초 제한(`startSessionBounded`, 멈추면 `multicam_session_start_watchdog_fired` 후 이 실행 동안 Multi Camera 끔), `setPreparedPhotoSettingsArray`·자동 미러 해제·마이크 입력 재추가 `canAddInput`·토치/줌/초점 NaN 가드.
  - 저장: 처리본만 영상이 재시도 3회 소진·영구 실패면 원본을 사진 앱에 한 번 게시(`publishOriginalsIfProcessingGaveUp`), 녹화 중 writer 실패 부분 파일을 이번 실행에 저장 큐로(`keepFailedWriterPartial`, 타임랩스 `endedEarlyMetadataKey`, 컨트롤러가 `.recovered.mov` 사본), 끝난 테이크 폴더에 `take-retired.json`을 남겨 다음 실행 입양 제외·정리 시 삭제, 시작 취소된 녹화 파일 삭제. 새 테스트 `ShotGuideTests/RELFIX1123VideoSaveTests.swift`(타깃 등록), `TimeLapseWriterFailureTakeTests`.
  - 엔진: 시네마는 색(Print)·원본 디테일을 전체 해상도로, 번짐·시간 레이어만 긴 변 1440(사진 24·48 MP는 4032)에서 그려 합성(`CameraCinemaCompositeKernel`). 24·48 MP 사진도 시네마 적용. `CameraCinemaProcessor` 잠금, 사진 뒤 텍스처 풀 정리, 메모리 경고 때 `LiveCinemaFrameRenderer.releaseGPUMemory()`(공용 텍스처 캐시 포함), 시네마 렌더러 `GPUForegroundGate` 검사, Core Image 대체 경로가 같은 큐브·마감·센서로 그리고 GPU 게이트가 닫히면 건너뜀.
  - LUT: `hong_kong_street`→`tokyo_street`, `hong_kong_90s`→`hanoi_90s`(큐브 TITLE도 Hanoi), 옛 id는 `CameraLUTPresets.currentIdentifier`의 `renamed`로 이어짐(선택·모드 프로필·지역·대기 작업), `ATTRIBUTION.md`는 번들 밖 `ShotGuide/LUTs-ATTRIBUTION.md`.
  - 기타: VoiceOver 실행 취소·다시 실행 라벨, 노출 버튼 라벨/값 정리, 시험 보고서 정리 블록을 `SHOTGUIDE_RECORDING_ACCEPTANCE`로.
- [ ] 사용자 작업(ASC): 인앱 구입 Non-Consumable `com.taption.shotguide.trial7`, Reference Name `7-Day Trial`, 가격 Free, 표시 이름 "7-Day Trial", 심사 스크린샷 넣고 다음 버전과 함께 제출. 등록 전에는 키체인 체험으로 동작.
- [ ] RELFIX1123 기기 미확인: [11] 시네마 영상 속도(11/23 기기 발열 serious로 프로브가 `cycle_0_thermal_cooldown`에서 대기, 측정 못 함; 이전 설계 1080p30 17.5–26.5 ms, 에이전트 예상 +2~4 ms라 33 ms 예산 빠듯, 4K30은 넘을 수 있음), [18]·[11] 4K 시네마 테이크 눈 확인(디테일·디오프터·스텝 프린팅 고스트·아나모픽 가장자리), 24·48 MP 시네마 사진 메모리·시간, StoreKit 샌드박스 0원 체험 구매·복원·재설치, About의 Unlock 버튼, writer 실패 부분 저장(파편 MOV가 `isCompleteMovie`를 통과하는지), 처리 실패 원본 게시, 은퇴 표식, Multi Cam 시작 제한, `ShotGuideTests` 전체(`RELFIX1123VideoSaveTests` 포함).
- [ ] 남은 P2: 녹화 종료 뒤 시네마 GPU 풀 정리(`CameraCaptureService+RecordingStop.swift`에서 `LiveCinemaFrameRenderer.releaseGPUMemory()`), 드문 시네마 실패(no Metal 등) 때도 메타데이터 기록, 업데이트 전 대기 영상 작업의 메타데이터에 옛 LUT id, AirPods 녹음 정지가 메인 스레드 동기 대기, 저장 형식이 저장 시점 설정을 따름, `systemPressureState` 미관찰, 늦게 온 사진이 위치·날짜 없이 저장, 잠금화면 캡처 실패가 조용히 사라짐, `NSSpeechRecognitionUsageDescription` 필요 여부, Release에서도 읽히는 숨은 `camera.*` 키(App Store 빌드는 런치 인자를 못 받아 위험 낮음), 경고창 여러 개 충돌, 결제 재시도 진행 표시, `OpenSourceNotices.txt`에 빠진 LUT(Maldives Teal Punch·London Emerald Film) 크레딧 남음, 지명이 도시가 아닌 LUT(Maldives·Bali·Santorini·Jeju). BOKKI Filter 후속: `Shared/base-looks.json` 89·95행과 `VideoPreviewTests.swift` 11행의 옛 LUT id, 시네마 축소 경로는 Metal CIContext 필요(Filter 빌드 미확인).
- [ ] INTRING1123·INTKEY1123·STACKFIX1123(11/23, 사용자 요청, `b1a7cb6`): (1) Photo에서 인터벌이 켜져 있으면 셔터 안 "Photo" 밑에 간격("1s")을 표시하고, 인터벌 촬영 중에는 셔터 테두리의 빨간 호가 간격마다 한 바퀴 돈다. 촬영은 시작 시각(`photoIntervalStartedAt`) + n×간격에 맞춰 링이 00시로 돌아올 때 찍는다(`CameraControlsView+ModePickerAndPanels.swift` `photoIntervalRing`, `startPhotoInterval`). (2) 인터벌 숫자 키보드에 "Enter" 키보드 툴바 버튼(값 적용+키보드 닫힘, `SensorIntervalEditor`). (3) Debug 빌드에서 비디오 모드 진입 시 스택 오버플로 크래시(`CameraControlsView.exposureStatus.getter`, 빌드 143·145 동일, 이번 변경과 무관): 노출 버튼을 `ExposureStatusHost`로 분리. [18]에서 대기 화면 "Photo / 1s" 표시와 수정 빌드로 비디오 진입(새 크래시 로그 없음) 확인. 미확인: 촬영 중 링 회전·00시 일치, Enter 키보드 버튼이 팝오버 안에서 보이는지, Release에서 같은 크래시가 있었는지(Release 빌드는 최적화돼 위험 낮음).
- [ ] VOICELANG1123·VOICESYNC1123(11/23, 사용자 보고·요청, `b1a7cb6`): (1) Follow Voice가 안 따라감 — 아이폰 언어(en_US) 모델이 한국어 낭독을 영어로 들어 대본과 0개 일치. 대본의 주 언어로 인식(`CreatorVoiceFollower.recognitionLocale(forScript:)`, 확신도 0.6 이상, 프롬프터가 열릴 때 그 언어 모델 선행 설치). (2) 인식 위치는 실제 말한 위치와 0.5초 안으로 맞는데 화면 줄이 1.3~2.6초 앞서 감 → `TeleprompterVoiceLead` 앞당김을 latency 0.8→0.3 s, 연장 1.0→0.6 s, 앞 줄 2→1로 줄임. [18] 한국어 TTS(6.4자/s) 파일 입력으로 locale ko_KR, 화면 위치가 인식 위치보다 2~6자 앞(이전 5~16자), 말한 위치와 ±3자 확인(`-ShotGuideUITestVoiceFollowFile`, 녹화 프로브 10초 제한이라 10초 구간만). 미확인: 실제 마이크·사람 목소리(빠르게·느리게·멈춤), 영어 대본, 한국어 모델 첫 다운로드, iPhone 11 Pro는 모델 없음 그대로.
- LUTOIL1123 정리(11/23 22시): 식은 [11]에서 Mexico City 유화 4.7 s·Florence 스케치 4.2 s·Rio 3.7 s·Brussels 4.1 s(셔터→사진 앱, `build/validation/IP11NIGHT1101/LUTOIL1123-oil-ip11/`)로 정상. 전체 28개 연속은 40분 제한 안에 41컷(styles 포함)에서 끝나 끝까지는 못 봄(`LUTOIL1123-cool-ip11/`, 평균 5.3 s, 발열 2). 밤샘 실패는 뜨거운 상태 탓으로 보고 닫음.
- RELREVIEW1123(11/23 오전, 사용자 요청 "다방면 상세 코드 리뷰 및 수정", `b1a7cb6`): 그때 변경 전체를 4영역(촬영·녹화·저장 / LUT·시네마 엔진 / UI·Creator / 결제·앱)으로 읽기 전용 리뷰, P1 없음. 코드로 확인하고 고친 것: (1) 결제 — 기기 시계가 1시간 넘게 늦으면 스토어 체험 시작일이 "미래"로 읽혀 바로 만료되던 것(`adoptTrialStart`가 `min(스토어 날짜, 기기 시계)`), 키체인에 더 이른 시작이 있어도 이번 실행에 빠지던 것, 구매가 막힌 기기(스크린 타임·Apple 계정 없음, `AppStore.canMakePayments`)는 키체인 체험으로. (2) 센서 설정 버튼 — 대본 칸이 카메라 칸 아래 끝까지 닿지 않아도 버튼 자리를 덮으면 버튼을 위로(`CameraPreviewMenuPlacement.area`, 테스트 추가 6/0). (3) MPMEM1123(밤샘에서 [11] Multi Photo 세 렌즈 연속 촬영 중 메모리 종료 `vm-pageshortage`, 사용자 선택 A): 4 GB 이하 기기(`MultiPhotoProductionResultPolicy.holdsShutterUntilProcessed`)는 앞 장 처리·저장이 끝날 때까지 셔터를 바쁨으로 두고(최대 30초, 진행 표시 `.processing`, 로그 `multi_photo_shutter_held_for_processing`), [11] 세 렌즈 5장 통과·메모리 종료 없음(09:28, 셔터→저장 6.9–10.7 s, 장 간격 7.3–16.9 s, `build/validation/IP11NIGHT1101/NIGHT1123-mpmem-ip11/`). 09:09 첫 재실행은 이전 시험 앱이 백그라운드에 남아(779 MB) 두 프로세스가 겹친 상태에서 종료돼 무효 처리. (4) 메모리 경고 때 시네마 GPU 출력 풀은 비우기만 하고 유지(녹화 중 새 풀이 생겨 잡힌 메모리가 두 배가 되던 것, `CameraCinemaGPU.purge`). (5) Multi Camera 시작이 4초를 넘겨 "멈춤"으로 표시된 뒤 늦게 돌아오면 세션을 멈추고 표시를 풀어 다시 열 수 있게(`MultiCamStartAttempt`, `multicam_session_start_recovered`). (6) 프로브가 옛 LUT id(`hong_kong_*`)를 새 id로 바꿔 찾음. 호스트: CameraLUTKit 297/0(건너뜀 22)+3/0, `MultiPhotoProductionResultPolicyTests` 8/0, `CameraPreviewMenuPlacementTests` 6/0. 앱 Debug 빌드 성공. 기기 미확인: (1)(5) 전부, (4)는 녹화 중 메모리 경고 상황.
- RELREVIEW1123 결정 반영(11/23 낮, 사용자 객관식, `38ffd89`): (1) 결제 화면 Restore 아래 "Privacy Policy" 링크(About과 같은 `PrivacyPolicyPage` 시트) — [11] `-ShotGuideAccess expired` 화면에 표시 확인(탭해서 여는 것은 미확인). (2) 인터벌 "Set"과 키보드 "Enter"는 둘 다 유지. (3) 사진 시네마 색: 색 공간 없는 사진 입력을 sRGB로 읽는 선택 인자 `untaggedSpace`(엔진 `CameraCinemaProcessor.process`·`CameraCinemaStack.apply`, 기본값 nil이라 기존 호출 그대로)를 추가하고 사진 Light 경로(`CameraLightEffect.apply`)만 sRGB를 넘김. Mac에서 [11] 실사진(HEIC)에 Mist만: 색 공간 붙은 입력 0.524→0.524(변화 없음), 색 공간 없는 입력은 예전 방식 0.73(크게 밝아짐) → 수정 0.525. 호스트 CameraLUTKit 298/0(건너뜀 22, 새 테스트 `testAnUntaggedStillReadAsSRGBMatchesTheTaggedPictureOnBothPaths`), CameraQualityKit 164/0(건너뜀 5).
- RELREVIEW1123 2차(11/23 오후, 사용자 요청 "다방면 코드리뷰 진행 및 수정", `0b818a3`): 4영역(오늘 수정분 / 4 GB 메모리 / 크래시·예외 / App Store 준수) 읽기 전용 리뷰, P1 없음. 코드로 확인하고 고친 것: (1) PostHog로 남은 용량 `free_bytes`를 보내던 것(DiskSpace 사유 E174.1 위반, Release 3곳) → `ProductDiagnosticsRedactor`가 키를 버림. (2) Multi Camera 멈춤이 풀릴 때 건너뛴 정리(미리보기 연결·그래프·델리게이트)를 `reset()`으로 다시 함(`clearWedge`). (3) 4 GB 셔터 보류 중 모드 전환·백그라운드면 "Processing" 표시가 남던 것. (4) 색 공간 없는 시네마 사진 입력을 sRGB 대신 확장 sRGB로 읽음(P3 색·1 넘는 밝기가 잘리지 않게). (5) Horizon 수평 맞춤이 사진마다 새 CIContext(캐시 포함)를 만들던 것 → 캐시 없는 공유 컨텍스트. (6) Portrait 심도 리뷰 슬라이더가 취소되지 않는 렌더를 계속 쌓던 것 → 한 번에 하나, 끝나면 최신 값으로 한 번 더. (7) AirPods 녹음 일시정지·재개·정지를 메인 스레드 밖에서(시작과 같은 방식, AIRSTALL1108). [11] 회귀 확인(14:18–14:41, `build/validation/IP11NIGHT1101/RELREVIEW1123B-ip11*`): Multi Camera 녹화 3/3(정지→원본 저장 1.7–2.0 s), 모드 전환 40회(보고서 없는 항목, 10분 대기 끝까지 크래시·메모리 종료 기록 없음), Portrait 5/5, Multi Photo 세 렌즈 3/3(셔터→저장 6.0–6.9 s, 메모리 종료 없음). 기기 미확인: Multi Camera 멈춤 복구(실제 멈춤을 만들 수 없음), Portrait 심도 슬라이더 빠르게 끌기·AirPods 녹음 일시정지/정지([손]), Horizon 켠 사진.
- [ ] RELREVIEW1123 2차 남은 P3: Multi Photo `capturePhoto`가 ObjC 예외 보호 없음(패키지 안이라 앱 브리지 못 씀, 확인~제출 사이 세션 중단 때만) / `recentResult`가 사진 payload를 다음 촬영까지 유지(5–12 MB) / 숨은 키 `ShotGuideNaturalEngine`·`camera.multiPhoto.calibrationProbe`가 Release에도 읽힘(런치 인자로만 닿음). 제안(구현 안 함): 결제 화면 요약 문구에 가격 표기.
- RELREVIEW1123 3차(11/23 밤, "남은 작업 진행", 미커밋): 고친 것 — 공유 CIContext(`AuxiliaryImageGeometry`)가 중간 결과를 캐시하던 것 `cacheIntermediates: false`, Portrait 심도 리뷰의 `PortraitDepthPreviewSource`를 첫 표시 때 한 번만 만듦, 시네마 사진 진단 로그 `cinema_still_report` 추가. 확인해 닫은 것 — `NSSpeechRecognitionUsageDescription`은 `SpeechAnalyzer`/`SpeechTranscriber`(기기 내)라 필요 없음, 공유 `CameraGPUResources` 컨텍스트는 이미 캐시 안 함. [11] 확인: 기기 단위 테스트 920/0(건너뜀 42, `build/validation/UNIT-20261123T225757/`), 호스트 ShotGuideCameraKit 실패 0, Debug 빌드 성공, 메뉴 스윕 시나리오를 하나씩 17개(Photo·Portrait·Video·Multi Photo·Multi Camera 3·Dual Aspect 2·Creator 8) 모두 적용·가려짐 0·눌러도 변화 없음 0(`build/validation/RELREVIEW1123C/sweep-each.log`).
- CINEMACOLOR1123 정리(11/23): [11] "Mist만 켠 사진이 어둡다"는 렌더링 결함이 아니었다. 런치 인자 `-camera.photo.cinema '{...}'`는 기기에서 문자열로 읽히지 않아(JSON이 plist로 해석) 앱에 남아 있던 옛 프리셋(셔터 180°·Print 0.55·bleach 0.8)이 적용된 것이었다(새 로그 `cinema_still_report`의 `steps=print`, `cinema_shutter`로 확인). 인자를 `'<string>{...}</string>'`로 주면 `steps=blackProMist`가 되고 Mist만 켠 사진 평균 밝기는 원본과 같다(0.6475 대 0.6476, `build/validation/IP11NIGHT1101/CINEMACOLOR1123-diag3-ip11*`). 앞서 넣은 `untaggedSpace`는 색 공간 없는 입력 읽기를 바로잡는 별개의 수정으로 유지. `cinema_still_report`(시네마 사진이 실제로 쓴 단계·부하·건너뜀 사유)는 진단용으로 남김. 남은 P3: 처리 포기 원본 게시가 플래그를 먼저 저장해 사진 앱 저장이 실패하면 수동 Retry까지 다시 안 함(`publishOriginalsIfProcessingGaveUp`), 읽을 수 없는 은퇴 표식이 무작위 jobID라 바쁜 작업 검사와 안 맞음(30초 나이 검사로 실제 영향 낮음), Debug 빌드는 일반 실행마다 시험 보고서 폴더 삭제(`ShotGuideApp.swift`, 의도), 프롬프터 언어 감지가 대본 길이 바뀔 때마다 다시 돎.
- [ ] NIGHT1123(11/23 밤, 사용자 요청 "밤새 테스트·검증·벤치마킹, 이상한 기능 수정", `b1a7cb6`): 두 기기 메뉴 스윕(02:07) 결과로 두 가지 수정. (1) [11] Portrait 줌 줄의 4x·8x가 눌러도 무반응(깊이 전달로 2x까지 제한, 화면 "Limited") → Portrait는 활성 카메라가 닿는 배율만 표시(`LensStripPolicy.presets`). (2) [18] Creator 단일 센서·Overlay·빈 대본에서 대본 칸(zIndex 6, y 551.6)이 카메라 칸의 센서 설정 버튼(546–590)을 덮어 실제 탭이 대본 편집으로 감 → 버튼을 대본 칸 위로(`CameraPreviewMenuPlacement.area(_:clearOf:)`). 호스트 `LensStripPolicyTests`·`CameraPreviewMenuPlacementTests` 17개 통과. (3) [18] 밤샘 `portrait-x5`가 두 번째 사진에서 `CancellationError`: Portrait 사진마다 심도 조절 화면(ADJ1030)이 전체 화면으로 뜨고 `onAppear`에서 `camera.stop()`을 불러 실행 중인 프로브까지 취소 → 자동 촬영 프로브(`-ShotGuideUITestRecordingRepeat`) 중에는 그 화면을 띄우지 않음(acceptance 빌드 전용, 사용자 동작 변화 없음). [18] RAW×5도 같은 원인(RAW 검토 화면 `SensorRAWReview`가 카메라를 멈춤)이라 같은 처리. 재실행(07:32, 수정 빌드): [18] Portrait×5 통과. [11] Portrait×5는 네 번째 장에서 `missingJob` — 앱이 끝난 작업 폴더를 정리(`removeFinishedJobs`, 사진은 사진 앱에 저장됨)한 뒤 프로브가 읽어 생긴 경합 → 프로브가 촬영 결과의 사진 앱 ID로 확인하도록 수정(Multi Photo 제외). 재검증(08:4x–08:55, 수정 빌드): [18] Portrait×5·RAW×5·Multi Photo×5 통과, [11] Portrait×5 통과(5/5, 셔터→저장 2.2–4.1 s; 이번엔 정리 경합이 안 나 새 확인 경로는 실행되지 않음). Portrait+Creator 메뉴 재스윕: [11] 309개 가림 0·무반응 0(Portrait 4x·8x가 이제 "Telephoto · 4x/8x · Digital"로 적용), [18] 304개 가림 0(Creator 센서 버튼 수정 확인)·무반응 1(이미 선택된 1x, 정상) — `build/validation/MENUSWEEP1121/20261123T084024`·`20261123T084721`. 제안(결정 필요): 사용자가 Portrait를 연속으로 찍으면 매 장마다 조절 화면이 뜨고 카메라가 멈췄다 다시 켜짐 — 연속 촬영 흐름에 맞는지 [손] 확인. 밤샘 결과: `build/validation/NIGHT1123/{ip11,ip18}/`(chain.txt, night.log, unit/), 항목별 `build/validation/IP11NIGHT1101/NIGHT1123-{ip11,ip18}.results.jsonl`. 남은 것: 수정 빌드로 전체 메뉴 스윕(07:3x 시도는 기기 발열로 모든 시나리오가 건너뛰어짐, 수정한 Portrait·Creator만 재스윕함). [18] 밤샘 결과(01:55–05:09): 메뉴 스윕 545개 중 가림 1(수정)·무반응 4(이미 선택된 항목, 정상), 프로브 36개 중 33 통과·2 실패(Portrait×5·RAW×5, 프로브와 검토 화면 충돌, 수정)·1 대기형(세션 반복 40회, 새 크래시 없음), 15분 1080p 연속 녹화 통과, 기기 단위 테스트 962개(36 건너뜀) 실패 0. [11] 밤샘 결과(01:55–07:29): 메뉴 스윕 551개 중 가림 0·무반응 3(Portrait 4x·8x, 수정; 1x는 이미 선택), 프로브 31개 중 28 통과·Multi Photo×5 메모리 종료(MPMEM1123)·전체 LUT 사진 Mexico City 저장 시간 초과(LUTOIL1123)·1 대기형(세션 반복 40회, 새 크래시 없음), 15분 1080p 연속 녹화 통과, 2회차 녹화 모드 전부 통과, 기기 단위 테스트 962개(42 건너뜀) 실패 0. 모드 빠른 확인(01:4x): [18] 전 모드 촬영·저장 통과, [11] Photo·Portrait 통과, 영상 모드는 발열(serious) 대기로 미완. Slow Motion·Time Lapse는 별도 모드가 아님(Video 옵션)이라 unsupported가 정상.

- [ ] RELREVIEW1124(11/24, 사용자 리뷰 프롬프트, 코드 확인+호스트 테스트까지, 기기 단위 테스트는 [11]·[18] 모두 `unavailable`이라 못 돌림): F1 사진 저장 readback 실패 항목을 150 ms×3 재시도+촬영 시각 조회 뒤 "만들어졌지만 확인 못 함"으로 돌려주고 호출부·`savePhoto`가 그 자산을 채택(새로 안 만듦), "Photo saved"는 전부 저장됐을 때만(일부면 "· 2 of 3") / F2 시네마 스틸 진단이 `lastReport` 대신 호출 스레드의 `CameraCinemaReportCapture`(새 `processWithReport`)로 자기 사진 리포트를 기록 / F3 appContext를 `ShotGuideCameraContextPublisher` 한 곳에서 직렬·코얼레싱으로 쓰고 구매 게시는 쓰기 성공 뒤에만 "게시됨" 처리 / V2 Portrait 심도 화면 `onDisappear`에서 대기 렌더 취소 / V3 `photo_interval_skipped_turns` 로그 / V4 인터벌 스케줄·링을 `systemUptime`으로 / 영역 점검에서 확정해 고친 것: Merge 구성 실패 때 원본이 사진 앱에 안 올라가던 것(`DeferredPhotoProcessing+Pipeline`), Quick Take가 만료 뒤에도 시작되던 것(`startQuickTake` 게이트), 화면 PiP 폴백 빈 배열 `removeFirst` 크래시(acceptance 전용), PostHog에 실리던 `log_host_seconds`(35F9.1), Photos 권한 문구, 선 두께 슬라이더 라벨·인터벌 Set 버튼 identifier.
  - 기기 확인 남음: [11] `-camera.photo.cinema '<string>{...}</string>'`로 Mist만·Glow만 사진 각 1장 → `cinema_still_report`의 `steps`가 서로 다른지 / [11] `-ShotGuideAccess expired` → Unlock 구매 → 잠금화면 카메라가 열리는지(A7과 함께) / 인터벌 1 s에서 처리가 느린 사진(Portrait·LUT)일 때 `photo_interval_skipped_turns` 기록, 기기 시계를 바꿔도 링·촬영이 안 멈추는지 / 사진 앱 readback 지연 때 중복 사본이 안 생기는지(재현 어려움, 단위 테스트로만 확인) / `ShotGuideTests` 전체 기기 실행.
  - V1(AAC 표본율 대체 후보)은 결함 아님: 호스트 실제 `AVAssetWriter`에서 44.1↔48 kHz AAC·PCM 모두 `append` 4/4·완료(`testFallbackRateCandidatesAcceptBuffersAtAnotherSampleRate`), 96/192 kHz→48 kHz AAC도 기존 매트릭스 통과. 기기(iOS 26)에서는 미실행.
  - 정독 영역 중 고치지 않고 남긴 것(코드 확인됨, 사용자 결정·기기 확인 필요): 영역1 B2 녹화 중 사진이 만료 뒤에도 가능(게이트 정의와 어긋남, 진행 중 촬영의 일부로 볼지 결정) · 환불 뒤 체험 버튼 재노출 · `refreshEntitlements` 동시 호출 순서 / 영역2 파킹된 잡의 원본 저장 실패 뒤 자동 재시도 없음·포기 게시가 렌더 전 실패(LUT 손상)에는 안 돎·영상 은퇴 표식 쓰기 실패 시 중복 가능 / 영역3 `workAllowsGPUByJobID` 읽는 곳 없음(죽은 상태) / 영역4 멀티포토 미리보기 코디네이터 `disconnect`가 남의 handler까지 지움(토큰 필요, 검증 로그 `multi_photo_ui_preview_appeared/disappeared` 순서) / 영역6 프리페치한 Core Motion을 `start()`가 먼저 `stop()`해 못 씀(`HorizonLockFrameProcessor.swift:432`, Horizon 시작 지연 실측 필요) / 영역7 오버레이 편집기 점 탭 시 손가락 위치로 점이 튐(`OverlayGridEditorView.swift:857`)·readback Text 5개 VoiceOver 노출·개발자 말투 문구 2곳(`GuideEditorView+Previews.swift:204`, `+Handlers.swift:409`) / 영역8 CaptureEngine v2(`-CaptureEngineV2` 프로브 전용) `stopRecording` 영구 대기 / 영역9 `NSScreenCaptureUsageDescription`·`NSSpeechRecognitionUsageDescription` 필요 여부·3B52.1 필요 여부 미확인.

### 3-1. 기록·정리
- [ ] CURVE1120 → ENGSHARE1102: `CameraLUTRecipe.toneCurve`(밝기 7값) 추가 뒤 BOKKI Filter 빌드 확인(`~/Documents/BOKKI Filter`, Filter 내부 작업은 Filter 채팅). GLOW1114·STAR1114의 `CameraLightStreak`·`CameraStarlight`도 Filter 미반영·빌드 미확인.
- [ ] LIGHT1120: 앱 영상 Metal 경로가 새 `tint`·`hue`를 그리지만 앱은 필드를 노출하지 않음, 기기 영상 육안 미확인, 실제 사진 튜닝·48MP 실측 없음.

### 3-2. 저장·유실
- [ ] 영상 저장 검증은 파일 범위까지만 확인, 비트 손상은 못 잡음(`MediaTrackReadback.swift` `sampleTableTimeline`). 고도가 정수 m로 저장돼도 통과(`EncodedPhotoMetadataWriter.swift` `gpsCoordinateTolerance`).
- [ ] REVIEW1117 의심(미확인): RAW+지역 LUT+Processed only `.blocked` 영구 미저장 / 단일 Horizon 수평본 이동 실패 시 look 손실 / enqueue 뒤 미리보기 복원 오류가 "녹화 실패"로 표시(`RecordingSession.swift`) / 정지 처리 중 모드 전환 시 aperture 등을 현재 값으로 읽음 / `publishOriginalIfRetriesExhausted`가 `.originalAndProcessed`로 강제 / 사진 접근 limited일 때 삭제 판정 오판.
- [ ] REVIEW1111 촬영 유실: Multi Camera 한쪽 파일이 없으면 "실패" 알림(남은 쪽은 다음 실행에 거둠), 부분 결과 알림(2초)이 곧 이은 "saved"에 덮임, Merge 렌즈 누락이 대기열에 실패로 보일 수 있음(Merge 휴면이라 낮음), 무응답 사진 delegate가 Multi Photo를 막음(`MultiPhotoCaptureService.swift`).
- [ ] PAIDQA1120 A3 후속: 30초 시간 초과 뒤 도착한 사진은 이제 저장되나 룩·크롭·스탬프·위치 없음. 처리 중 사진이 앱 이탈·그래프 교체(`reset()`)로 끊기면 룩 없는 사진만 남거나 유실 가능(`CameraCaptureService+Completion.swift`, `+PreviewAndCalibration.swift`).
- [ ] AUDIT1113: "Processed" 저장 설정이면 원본이 처리 성공 전까지 보관함에 안 감(`DeferredCaptureProcessing+Stages.swift`). 저장 공간 정리가 실행마다 27개를 "삭제 대상"으로 판정하고 0바이트를 지우는 이유 미확인.
- [ ] CODEREV1107: G7-7 손상 `deferred-processing.json`이 앱 활성화마다 백그라운드 처리를 재예약·자동 정리 없음 / G5-16 미디어 없는 잠금 촬영 세션이 매 실행 다시 들어옴 / G5-18 nominalFrameRate 0 소스가 1 fps 파생본 / G8-7 `processPending`이 take 락 없이 stage를 써 `processPriority`와 덮음 / G8-8 읽을 수 없는 레거시 `staging.json`이 대기열에서 빠짐 / Dual Aspect 두 소스 내보내기 실패 시 부분 출력 폴더 잔존.
- [ ] EDGE1101: 사진 stage 실패 시 소실·pending 저널 누락 영구 잔존, Photos 거부에도 "It will retry"·영상 보류 알림 없음(`git show e3ea6e4:docs/review-2026-11-01/EDGE1101.md`).
- [ ] 저장 큐(iPhone 14 제보): 멈춤 없는 경우의 재시작(발열 critical, 메모리 critical, 앱 이탈, 프리셋 대체 경로)이 남음.
- [ ] PAIDQA1120 D4: Horizon 렌더 실패·동작 센서 공백 때 보정 안 된 원본 크기 프레임이 보정본 크기 writer에 그대로 들어가 테이크 중간에 섞임(알림 없음). `HorizonLockFrameProcessor.swift`, `CameraVideoDataMultiplexer.swift`.
- [ ] REVIEW1111: Horizon·공유 writer 정지에서 파일을 닫은 뒤 throw하는 경로가 임시 폴더에 파일을 남기는지 재확인(`HorizonLockRecorder.swift`, 불확실).

### 3-3. 오디오
- [ ] REVIEW1111 AirPods(`AirPodsTrackRecorder.swift` 등, 기기 확인 필요): 정지·일시정지·재개가 메인에서 `AVAudioSession` 대기+메인 액터 직접 읽기 3곳(AIRQUEUE1109 뒤 재확인), 경로 변경 뒤 엔진 재시작 1회 실패 시 끝까지 무음, `openTracks` 잠금 없는 두 스레드 접근·`installTap` ObjC 예외 미처리, 3채널 입력의 "AirPods 양쪽 채널" 변환 미동작(`AudioChannelRemap.swift`), 촬영 중 오디오 형식 변경이 Horizon writer 실패(`HorizonLockRecorder.swift`).
- [ ] CODEREV1107 G8-4: AirPods 탭 콜백이 writeLock을 잡은 채 약 1초마다 저널 JSON 인코딩·원자 교체. G1-5: 일시정지 연타 시 두 번째 `pause()`가 `notRecording`을 던져 오류 배너.

### 3-4. 화질·색·LUT
- [ ] COLORREF1118: 입력 보정이 룩 기준이라 Multi Photo 초광각·망원에도 광각 매트릭스 적용(렌즈별 보정 미구현). REVIEW1116: 손상·누락 기본 LUT 큐브를 `lastSkippedCubes`에만 남기고 앱(`CameraLUTLibrary.swift`)이 진단으로 안 알림. REVIEW1117: SDR P3 sRGB 밖 색 보존(`72532cd`)으로 SDR P3 스냅샷 기대값이 달라질 수 있음.
- [ ] REVIEW1111(`CameraLUTPreview.swift` 등): Custom·가져온 LUT 편집 시 뷰파인더가 이전 bake를 그림(저장본 정상, 고치면 틱마다 재bake라 [11] 측정과 함께) / 히스토그램·파형·벡터스코프가 10비트를 8비트로 읽음(`CameraAnalysisPreview.swift`) / 재인코딩 경로가 Display P3를 sRGB로 자르고 Multi Photo 축소 저장이 HDR gain map·P3를 버림 / 배경 LUT 사진이 EXIF를 잃음(`CinematicBackgroundLUTRenderer.swift`) / 세로 Multi Photo 합성이 가로 캔버스 / 노이즈 제거 영상은 0초부터·오디오는 원본 시각이라 어긋날 수 있음(`CameraDenoisedVideoProcessor.swift`) / 발열·메모리 critical 해상도 축소가 좌하단 1/4 자르기(`DualCaptureRecordingCoordinator.swift`) / 간격 촬영 풀 복사가 attachment를 안 옮김 / `.cube` 가져오기가 크기 128 초과·0…1 밖 DOMAIN을 받고 못 그림(파서 변경은 Filter에도, ENGSHARE1102).
- [ ] CODEREV1107: G2-23 Portrait 1:1·16:9가 깊이·매트를 4:3 기하로 늘려 경계가 어긋남 / G5-5 고정 조리개 포맷에서 이전 custom 노출이 auto로 안 돌아감 / G8-6 LUT 없이 소프트웨어 조리개만 켜고 1:1·수평 보정이면 크롭·레벨링 전 원본에 블러.
- [ ] 영상 프레임 색 측정 방법 정하기(Chart 도구는 사진만). 10비트 사후 처리 비트레이트가 원본의 71%(8.7→6.2 Mbps) 원인 미상. LUT가 저장본에서 센서 직후가 아님·스코프 pre-LUT·HDR 값 클램프(`git show 1903d9a:test.md` 81~83행 근방, 확인 필요).

### 3-5. 성능 (iPhone 11 측정과 함께)
- [ ] LUT: 레시피만 쓰는 LUT도 큐브 파싱·해시·저널 저장(`CameraLUTRender.swift` `prepare`) / Core Image가 프레임마다 `CIColorCubeWithColorSpace`를 새로 만듦 / LUT·강도 변경마다 안 쓰는 CPU 테이블 bake가 전 코어 / Multi Camera 실시간 LUT가 첫 프레임에서 bake / 뷰파인더 grader 재생성 때 얼굴 보정이 잠깐 빠짐.
- [ ] UI·상주: REVIEW1117 GPS HUD 텔레메트리·Multi Photo 썸네일·포커스 데이터가 `GuideEditorView+Surface.swift` 전체를 다시 그림(RecordingDurationLabel처럼 분리). 센서 폴링 2 Hz·렌즈값 폴링 1초가 LUT 꺼져도·화면 비활성에도 돎, DEVCAL이 초점마다 렌즈 저장값을 다시 씀(한 실행 3번).
- [ ] Multi Camera: "HW only" 녹화가 프레임을 평면 단위로 복사(4K30 양쪽 약 0.75 GB/s 계산값, 4K60 불가 후보, `MultiCameraRecordingFrameQueue.swift`) / 세그먼트 교체가 콜백을 최대 5초 막음(`DualCaptureRecordingCoordinator.swift`) / HUD 지도 스냅샷 시간 제한 없음(약한 통신·비행기 모드에서 녹화 시작 지연, `RideHUDMapSnapshotProvider.swift`).
- [ ] 기타: 파노라마 사본 약 100 MB 추가(`PanoramaCaptureEngine.swift`), 고른 사진을 메인에서 원본 크기 디코드, 프레임당 소액 할당·`CVMetalTextureCache` 미정리, G2-32 콜드 런치 장치 목록 비면 `Thread.sleep` 최대 1초, G3-14 `CameraDiagnostics.shared` 첫 접근 1 MB 동기 쓰기, G8-15 Horizon 원본 풀 생성 실패 시 매 프레임 재시도.
- [ ] REVIEW1117 PERF1117 미조사: `DeviceCapabilityCatalog.bundled()` 디코드, `ProductDiagnostics.start()`, 선택 큐브만 지연 로딩, 바이너리 크기, 연사 저장 직렬화 10.8 s. xctrace [11]은 "Timed out waiting for device to boot".
- [ ] UXOPT01 콜드 스타트 [11]: 프로세스→프리뷰 1.58~2.01초(예산 1.2초, APPOPT1116 뒤 1.6~2.1초), 병목은 첫 로그 이전. 오버레이·가이드 저장소 로드를 첫 프레임 뒤로(로드 실패 시 파일은 지우지 않음). 모드 전환 목표(같은 그래프 ≤0.60s, 교차 ≤1.00s)까지: `multiPhoto→creator` 1.961s, 시네마틱↔포토 세션 재사용(`creator→photo` `startRunning()` 1.1~1.2초, PSTART1025V).

### 3-6. UI·접근성
- [ ] REVIEW1117 [11]: 렌즈 막대 `.disabled`를 완전히 빼면 `bottomControls`의 `View.opacity`에서 EXC_BAD_ACCESS(원인 미상, `.disabled(isRecording && 전 프리셋 잠김)`으로 우회, 로그 `/Volumes/BOKKICamWork/logs/review1117-ui-keep/`는 외장 이미지라 없을 수 있음). 접근성 identifier 없음: Codec·Audio Files·Performance Policy·Encoding Quality·Encoder Topology 메뉴, Front Screen Light 토글, `customPreviewLayoutMenu` 버튼.
- [ ] AUDIT1113: LUT 선택 화면이 기종별 fps 제한을 안 보이고 조용히 뺌(D3) / 사진 타이머 카운트다운 취소 불가 / Pro→일반 기종 복원 시 저장된 Multi Photo 모드가 "사용 불가"와 내부 토큰 노출 / 용어·철자 혼재(Multi Camera/MultiCam, Colour/Color), VoiceOver가 내부 값을 읽음 / 빈 실행 화면·온보딩 없음·5배 기종 줌 칩에 4와 5 나란히 / 메모리 부족 알림이 녹화 중 아닐 때도 뜸.
- [ ] CODEREV1107: G7-2 HUD 투명도 메뉴가 45% 선택해도 100%에 체크(`CameraDualPreviewLayoutBar.swift`) / G2-35 지도 경로 마지막 구간 1초 스로틀 / G3-9 접근성 readback Text가 슬롯마다 생겨 VoiceOver가 의미 없는 항목 3개 / G4-10 저장 가이드 `try?`가 손상 파일을 "No Saved Guides"로 숨김 / G6-10 처리 큐 위/아래 연타 시 첫 이동이 되돌아감 / G1-13 iCloud 진행률이 뒤로 갈 수 있음 / G4-14 최근 사진 썸네일이 늦은 요청에 덮임 / G6-11 "Originals Awaiting Save" 수에 로컬 전용 항목 포함.
- [ ] 디자인 토큰 점검 실패(기준선 +68곳, 25개 파일, 출시 뒤 정리, `docs/design-system.md:199-203`의 2·3단계). UXOPT06 상단 크롬을 `BokkiColors`·`BokkiTextStyle`·`BokkiSpacing`으로(수치 유지, 전후 스크린샷), UXOPT07 프리뷰 위 텍스트는 스크림 위·최소 10pt, UXOPT10 2탭 넘는 설정·중복 조작 감사(감사까지만), UXOPT05 모드 레일·줌 스트립 적용 여부·사유 문장 12개 검수, UXOPT03 정지 이벤트에 `recording_elapsed_seconds` 상시 기록.

- [ ] RELQA1121 리뷰에서 나온 것 중 고치지 않은 UI 항목(코드 읽기로만 확인):
  - [11][18] 눌러 보기(11/22 코드 수정, 빌드만): Portrait 상단 조리개 슬라이더가 `PortraitModeBar`·"Portrait effects" 값과 같이 움직이는지(`softwareApertureBinding`이 `settings.mode`를 읽음). `apertureControlSupported`의 `mode == .portrait`(Portrait에서 조리개 버튼 숨김, APRPOR1017B)는 여전히 항상 거짓 — 숨기면 Portrait를 끌 토글이 없어져 그대로 둠(결정 필요).
  - 죽은 UI 남은 것: `showingDualRecordingSettings`·`showingAdvancedSettings`와 `DualAspectRecordingSettingsView` 분기(`ShotGuideCameraView.swift`, `GuideEditorView+Previews.swift`)는 켜는 곳이 없음. 연결하지 말고 제거(UIMIN1017A). `captureBurst`·`setOrientationLock`·`setMultiPhotoCompositionFOV`는 UI 호출자가 없어짐(지울지 확인).
  - Presentation이 Prompter 메뉴(`CameraDualPreviewLayoutBar.swift`)와 Display settings(`CameraCreatorPromptSettingsView.swift`) 두 곳에 있음(UIMIN1017A 중복, 어느 쪽을 남길지 결정 필요).
  - 오버레이 프롬프트 프레임 최소 크기(140×96)에서 Restart·설정·연필이 잘림, 세로에서 정한 프레임을 가로에서 그대로 씀(`CreatorPromptFrameEditor.swift`).
  - 빈 대본으로 녹화하면 안내 문구 "Tap to enter teleprompter script."가 대본처럼 재생됨, 공백만 있는 대본은 안내 없이 빈 칸.
  - [11][18] 눌러 보기(11/22 코드 수정, 빌드만): 모드 전환 직후에 고른 영상 비율·프레이밍·멀티캠 센서가 버려지지 않고 적용되는지(`setVideoAspectRatio`·`setVideoCaptureFraming`·`setDualSensor`의 busy guard 제거, `applySettings`가 미룸). Multi Photo 레이아웃은 미수정.
  - Multi Camera 자유 PiP를 상단바·셔터 밑에 넣으면 다시 못 잡을 수 있음(캔버스가 화면 전체, Creator처럼 상단바 아래~하단 컨트롤 위로 제한).
  - 깊이 모니터·스코프·마이크 위젯을 셔터·앨범 위로 끌면 그 버튼을 가림(위젯 바닥을 하단 컨트롤 위로 제한). 11/21 [11] 스윕 캡처에서 마이크 위젯이 Creator의 앨범 버튼과 겹쳐 보임.
  - [11] 전용: Portrait에서 줌 4x·8x 버튼을 눌러도 설정이 바뀌지 않음(2x는 readback "Auto · 1x · Limited"). [18]에서는 0.5~8x 모두 바뀜(11/22 스윕). 의도(깊이 포맷의 줌 한계)면 버튼을 흐리게, 아니면 연결. 근거 `build/validation/MENUSWEEP1121/20261121T182357/sweep.json`.
  - [18] 11/22 스윕: Creator 단일 센서 + Overlay + 빈 대본에서 센서 설정 버튼(화면 오른쪽, 프롬프트 위쪽 경계)이 프롬프트 터치 영역 안(`blocked_by=creatorPrompt`). 접근성 호출로는 열림, 손가락 터치는 [손] 확인. Video에서 HUD를 켜면 나침반의 "Waiting for GPS"·N 표시가 줌 버튼 1·2 위에 겹침(`video--shotguide.camera.zoom.0.5--no_change.jpg`).
  - 개발자 문구: "writer back-pressure"(`CameraResourceStatusPanel.swift`), "Background PIP + HUD composition", VoiceOver가 읽는 보이지 않는 `Text("overlay photo state")`. 흐려진 컨트롤의 이유가 VoiceOver 힌트에만 있음(Live Photo·Stabilization·Mic·Horizon).
- [ ] RELQA1121 결제(코드 읽기로 확인, 정책 결정 필요): 기기 시계를 뒤로 돌리면 체험이 끝나지 않음(`TimeFloor.advance`가 저장된 시각만 돌려줌, 권장: 저장 시각보다 1시간 넘게 과거면 만료로 판정) / 만료 뒤 촬영 진입점에 접근 검사가 없음(`allowsUse`를 촬영·녹화 시작에서 확인) / 체험 만료된 구매자는 콜드 스타트마다 StoreKit 응답까지 검은 화면(마지막 `unlocked`를 키체인에 저장) / 잠금화면 카메라용 접근 날짜를 두 Task가 따로 읽고 써서 덮어쓸 수 있음(`ShotGuideCameraIntent.swift`·`+SavingAndStatus.swift`) / 녹화 유예 중 0.25초마다 키체인 읽기·쓰기.
- [ ] RELQA1121 크래시 후보(잡을 수 없는 ObjC 예외) 남은 것: `MultiCameraCaptureGraphRuntime.swift`의 HDR 전환(패키지 안이라 `SGRunCatchingObjCException`을 쓸 수 없음, 주석에 "일부 포맷은 예외"), 보정용 `capturePhoto` 2곳(`+PreviewAndCalibration.swift`). `DualCaptureRecordingCoordinator`의 영상 writer 입력 6곳은 코덱이 h264/hevc로 고정이라 알려진 원인은 없으나 `canApply` 검사 없음. `activeMaxExposureDuration` 설정 4곳도 CMTime 기준 clamp로 바꿀 것. 11/22에 감싼 것(빌드만, 예외 재현은 못 함): 사진 `capturePhoto(with:)`(`photo_capture_exception`), `AirPodsTrackRecorder`의 `installTap`.

### 3-7. 동시성·상태·안정성
- [ ] 보류 설정 칸이 하나라 바쁜 동안 바꾼 두 번째 변경이 첫 번째를 덮음(AUDIT1113), 카메라 시작 중 EV 변경 유실, `flipCamera`가 busy 중 조용히 무시됨, 볼륨 버튼·카메라 컨트롤 셔터가 바쁜 동안 꺼짐, `MultiPhotoCaptureService` 일부 상태를 큐 밖에서 읽고 씀, 녹화 중 보류된 프리뷰 바인딩 미재시도.
- [ ] REVIEW1117 의심(미확인): `recordingStartTask = nil`로 소유권 무효화 시 `clearRecordingStartSnapshots`·`rideTelemetryReducer.cancelRecording` 건너뜀, 일부 Task 핸들이 deinit·`stopCaptureSession`에서 취소 안 됨, BGProcessingTask 패스가 우선 복구 패스와 겹침.
- [ ] CODEREV1107 G2-16(높음): `configureSessionGraphPreservingRecording`이 주석과 달리 1회 재시도 없이, 선택적 프리뷰 브랜치 실패가 녹화 준비 전체를 throw. AUDIT1113 D9: 패키지의 `commitConfiguration()` 약 30곳에 ObjC 예외 방어 없음(`prepareCalibrationRAW` 포함). 알 수 없는 버전 설정 파일이 영구 읽기 전용+손상 사본 누적. G2-27 Horizon 재구성 실패를 `try?`로 삼킴. G4-5 LUT 미리보기 실패 래치가 이후 실제 고장을 안 알림.
- [ ] `MultiCamCaptureService`가 `startRunning()`을 직접 호출, 메인 세션 읽기 잔존(`git show 1903d9a:docs/verification-history/2026-10-26-hang1026b-main-thread-session-lock.md`).

### 3-8. Multi Camera·Dual Aspect
- [ ] REVIEW1116 #3: 세그먼트 교체가 finishWriting을 최대 5초 기다리는 동안 공용 오디오 콜백 정지(다음 writer를 먼저 띄우면 인코더 3개 겹침, [11] 확인 필요라 보류). #5: 세그먼트 병합이 `AVAssetExportPresetHighestQuality` 재인코딩으로 HEVC·비트레이트·HDR 손실, 시간 공백 제거, 병합 메타데이터 누락.
- [ ] REVIEW1117 `selectMaximumCombinationFormat` 실패 경로가 LUT를 지움. AUDIT1113: 4 GB A14/A15(12·13·SE 3)에 Multi Camera 자동 해상도 제한 없음(`MultiCameraAutomaticResolutionPolicy.swift`). G4-2 MultiCam 미리보기 `graphNotReady` 시 같은 세대로 재연결 없음·진단 없음. G5-2 자원 압박 복구 Task 중복 실행·`reset()` 뒤 상태 재충전.
- [ ] dualCapture 후면 앞 100 ms 검정 [11]: 자동 판정 수단 없음(readback에 검은 프레임 필드 없음, 원본은 저장 뒤 삭제). 단서: 두 writer 시작 시각을 늦은 쪽 첫 프레임에 맞추고 직후 `input_not_ready`로 버린 프레임이 앞 빈 구간이 됨(`DualCaptureRecordingCoordinator.swift`). 처리안은 5절.

### 3-9. 진단·로그·테스트·도구
- [ ] 진단: G5-12 정렬 거부 버스트도 `ghostingRejected=true` / G6-8·G8-14 Horizon 진단 회계 불일치 / G6-9 롱런 검증이 검은 영상도 `validation_passed=true` / G8-12 메타데이터 삽입 실패를 기록 없이 원본 대체 / EDGE1101 렌즈·포맷 없을 때 fps·해상도 대체를 `fallback_reason`에만 기록 / 중단 사유가 숫자만 기록 / REALTIME1116 Multi Camera fps 사유 중복(`front_frame_rate_fallback`).
- [ ] ONELENS1114: 렌즈 3개 미만 Multi Photo가 합성을 요청 안 하는 것의 자동 테스트 추가(프로브로만 확인).
- [ ] PAIDQA1120: `-ShotGuideUITestRecordingRepeat` 단독에서 `-ShotGuideUITestRecordingLens ultraWide` 미적용(11/20 [11], 화각 67°로 녹화, 0.5x 영상 검증에 필요). `Scripts/testflight_release.sh`의 PostHog 토큰 점검(preflight 10번)은 문법 검사만 함: 다음 빌드업 `--check`에서 확인.
- [ ] 기존 실패 테스트 14건 원인 미조사(`ver/S2-HWPATH.md`, 확인 필요), LOG11O1005 호스트 크래시·PORMAT 경로 불일치·MP4 트랙 이름 손실(확인 필요), 영상 프로브 `-ShotGuideUITestRecordingLook shotguide-porto`가 11/13 `Color-effect acceptance requires an installed 3D LUT`로 실패(LUT ID 또는 로드 시점, 미확인).
- [ ] UI 테스트 정리: `ShotGuideUITests` Overlay 테스트가 GRIDHIER1111 이전 동작을 기대, OVLSEG1111 삭제 버튼 UI 테스트 2개 점검, 확장 패널 셔터 후보·Horizon·DualAspect·MultiPhoto 재실행.

### 3-10. 보안·개인정보·정리
- [ ] REVIEW1111: 화면의 보정 QR이 확인 없이 보정을 시작하고 QR 토큰만으로 신뢰, 패치 수 상한 없음(`CameraCalibrationLink.swift`). TestFlight 빌드가 `-disable-sandbox`, `/Volumes/BOKKICamWork`가 없으면 `/private/tmp` 고정 경로(`Scripts/testflight_release.sh` `DEFAULT_DERIVED`), `testflight_release.sh`·`asc.py`가 저장소 안 `./private_keys`를 키 후보로 봄(TFCFG1024A는 저장소 밖만 허용). AUDIT1113: OpenCV를 제3자 재패키징 저장소에서 받음(내용·라이선스 미검증).
- [ ] 죽은 코드: `retimedVideoResult` `1/15` 분기(G2-17), `cameraStatusView` `onOpenSettings` 분기(G3-8), `meetsMinimumVideoResolution`(G5-8), `CameraControlsView` 미사용 `@State` 2개. AUDIT1113 D7: 개발용 문구("The MultiCam graph must be stopped…", `Output Pending · Capture orientation readback`, `MultiPhotoPreview`·`GuideEditorView+Previews`), 쓰지 않는 설정(Watch 연결, 권한 문구 키 둘). 스탬프 카메라 줄이 `IPHONE12,3`으로 찍힘. PKGTEST1112 의심(`PreviewNormalizedRect` 디코딩 범위 무제한, `SensorEngine.swift` 줌 범위 뒤집힘, `ResourceFeatureGate` 규칙이 CRITFL1005와 어긋나나 앱에서 안 읽음). 사진 파일명 `ShotGuide-…`·`ShotGuideLogs`는 유지 결정.

### 3-11. 구조 (LITE1103 W1–W4, 패키지, 엔진 공유)
목표 구조·통과 기준: `docs/camera-package-architecture.md` "LITE1103 목표 구조". W1 이후 착수는 5절 승인 대기.
- [ ] W1 S1 필요할 때만 실행(모션 33 Hz·발열 타이머 2초·오디오 미터는 해당 기능이 켜졌을 때만, 프레임마다 도는 로그 문자열·잠금 제거, Release 로그 711곳). S2 선택 LUT만 읽기·Metal 커널 소스 컴파일·서비스 생성을 첫 프레임 뒤로(`.cubebin`은 PERF1117에서 적용, [11] 미측정, `CameraLUTPresets`는 Filter 빌드 확인). S3 `GuideEditorView`(컨트롤러 속성 약 230개)·`CameraControlsView`(입력 62개)를 작은 뷰로 분리(모양 유지, UIMIN1017A). S4 `CaptureEngine`(V2)을 W3에서 쓸지 지울지 보고.
- [ ] W2 S5 프레임 경로(위험 가장 큼): Video 소프트웨어 미리보기 프레임마다 전체 복사(약 18 MB), 스코프 전체 복사, 얼굴 마스크 요청 매 프레임 생성(A5), Horizon·실시간 LUT `waitUntilCompleted`→완료 콜백(`LiveLUTMetalGrader` 대기 p50 16.9 ms가 녹화 중 최대 병목). S6 `CIContext`·커맨드 큐·픽셀 풀 합치기(`MTLCreateSystemDefaultDevice` 12곳, `CIContext(` 60곳, S5와 파일 담당 먼저 정함).
- [ ] W3 세션 소유자 교체(Photo→Video→Dual Aspect→Multi Photo→Multi Camera→Creator, 옛 코드 삭제; 엔진 V2 P3~P5·`engine_v2_unapplied_settings`·단일/멀티캠 중복 합침 포함). W4 녹화기를 `MovieWriter` 하나로(`AVAssetWriter` 12곳), 전체 저장 매트릭스 재검증.
- [ ] Swift 6 준비(앱 `SWIFT_VERSION = 5.0`): ①`SWIFT_STRICT_CONCURRENCY = complete` Debug로 경고 집계 ②transitive import·중복 모델 정리 ③락 기반 클래스를 `Mutex`/actor로 ④`CameraCaptureService`의 `nonisolated var session` 제거 ⑤`Task.detached` ⑥앱 `@unchecked Sendable`(약 40개) ⑦앱 6.0.
- [ ] ARCH1101: 앱이 product 없이 직접 import하는 모듈(`CameraMediaProcessing`·`CameraQualityCore`·`CameraQualityRender`·`CameraLUTRender`·`MultiCameraRecordingPolicy`)을 product/파사드로. RELPKG1005: 앱·패키지 중복 타입(`CameraLens`, `CameraLensKind`, `CaptureCapability`, `CaptureResult`, `CinematicFocusCommand`, `CaptureMetadataSnapshot`, `CameraLUTRenderer`, `NormalizedRect`, `CompletionGate`) 통합. 앱에 남은 순수 정책(`VideoCombinationFormatPolicy`·`CameraCaptureColorSpacePolicy`·`CameraQualityPolicy`·`PiPRecordingPolicy`·`CameraFeaturePolicy`·`CameraFeatureModels.swift`)을 패키지로, `CameraCore` 분할·`sources:` 목록 제거. C10 녹화 시작 commit 잔여·리팩토링 3건·경고 3건(`git show e3ea6e4:docs/review-2026-10-27/code-review-refactor-top5.md`).
- [ ] PAIDQA1120 리팩토링 후보(동작 변화 없음): ①끝난 영상 파일 지울지·복구할지·저장할지 판정 네 곳 → `CameraCore` 순수 정책 ②`needsReconfiguration`·`modeFormatChanged`를 패키지 순수 함수+표 테스트 ③`saveToPhotos` 뜻 분리 ④`observeSessionNotifications` 판정을 `CameraSessionRuntime`으로 ⑤`suspendForBackground`·`stopCaptureSession` 중복 25줄 ⑥타이머 카운트다운 3벌(취소 가능하게) ⑦픽셀 버퍼 풀 생성 3벌 ⑧큰 파일: `CameraCaptureController+RecordingLifecycle.swift` 1,868줄, `CameraCaptureService+HorizonAndRecordingStart.swift` 1,834, `DualCaptureRecordingCoordinator.swift` 1,998.

### 3-12. 미구현·계획 (사용자가 시작을 정할 때까지 보류)
- [ ] 기능 후보: Filter가 촬영 설정(LUT·PiP·HUD)을 읽기(`ride-hud.json`은 앱 안에만), H9 Horizon on/off 전환 세션 stop/start를 출력 교체로(기기 A/B), Seoul 얼굴 뽀샤시 Metal 실시간화(VIDLIVE1112부터 영상 불가), 녹화 후 재인코딩 축소(LUT+HUD·DualAspect·진단 이벤트), 스탬프가 촬영을 막지 않게·압축 저널, 얼굴 보정 미연결 경로·Portrait·Cinematic finish 생략, ACTFMT1027 3번(초광각+잘라 쓰는 Action: `isVideoStabilizationModeSupported` 표 덤프 → 2배 디지털 확대 화질 A/B → 결정), 후면 깊이(듀얼 광각), 오프라인 안정화·자이로+광학흐름 융합, 오디오 후보(AUAudioMix·RNNoise, DeepFilterNet은 라이선스 미확인), LUT 레시피 전 도시 확대·조건부 적용(ISO·색온도), 골든 스파이럴 그리드 개선, 판화·스탬프 필터 검토(레시피만으로는 불가), CLOUDY1111 보정본 잔여(HDR 팝·거친 그레인 로파이; 하늘·바다 교체는 생성이라 불가).
- [ ] 11/5 결정 새 기능(코드에 없음): Apple Log/Log 2, Center Stage, 전면 비율 전환, 렌즈 얼룩 알림, 시네마틱 조건 경고, 공간 촬영 경고, 카메라 컨트롤에 LUT·렌즈(`docs/apple-camera-apis.md`). 11/7 결정: [18] 전용 16:9·손떨림 보정 즉시 전환 구현 여부 확인. 11/5 결정 저장·성능(A10 미리보기 상한, D9 합성본만 저장, D11 작은 창 낮은 해상도, A5, E7 ProRes 전용 저장소)의 구현 여부 확인 필요.

## 4. 해야 할 검증 — 실기기

공통: 실행은 `xcrun devicectl device process launch`(DEVCTL1030), 결과는 `devicectl device copy from`, 긴 로그는 `-ShotGuideUITestLogTail`, 화면은 `devicectl device capture screenshot`. 코드·단위 테스트까지만 끝난 것은 실제 실패를 일부러 만들어야 확인됩니다.

### 4-0. RELQA1121 출시 전 검증 매트릭스 (11/21)

한 번에 도는 자동 검증 [11] (모두 `devicectl`, 폰 잠금 해제 상태):

| 검증 | 명령 | 통과 기준 |
|---|---|---|
| 메뉴 스윕: 17개 시나리오의 모든 버튼이 연결·도달 | `Scripts/menu_sweep_ip11.sh` (`dv` "메뉴 스윕") | `blocked` 0, `no_change`는 캡처로 판정(현재 선택값 다시 누르기만 허용) |
| 모드 전환 반복 | `-ShotGuideUITestSessionChurn -ShotGuideUITestSessionChurnIterations 40` | `session_churn_stress_finished`, 크래시 로그 없음 |
| 모드별 3초 촬영·저장 | `-ShotGuideUITestPerformance -ShotGuideUITestRecordingRepeat -ShotGuideUITestRecordingMode <모드>` | `measurements.json` `status=completed` |
| 결제 4상태 화면 | `-ShotGuideAccess notStarted|trial|expired|unlocked` + 캡처 | 버튼이 스크롤 없이 보임 |
| 단위 테스트 전체 | `Scripts/run_device_unit_tests.sh <UDID>` | 실패 0 |

- [ ] `build/`는 11/22부터 외장 SSD(`/Volumes/외장형HDD/dev-scratch/BOKKI-Cam/build`)에 있고 저장소의 `build`는 그곳을 가리키는 링크다(볼륨이 없으면 검증 결과를 읽거나 쓸 수 없음).
- [ ] [11][18] VIDPROMPT1122(11/22): Video의 보조 줄(Cinematic·HUD 옆)에 프롬프트 아이콘. On → Creator가 단일 센서로 열림(Video의 렌즈·줌 유지, `pendingCreatorSingleSensor`), Creator에서 Off → 켠 곳(Video 또는 Multi Camera)으로(`setPrompter(on:)`, 기본값 키 `camera.creator.enteredFromVideo`). [18] 스윕 `build/validation/MENUSWEEP1121/20261122T220725/`: 아이콘이 HUD 오른쪽에 있고 누르면 Prompter On/Off 메뉴가 열림, 가려짐 0. 미확인([손]): On을 눌러 Creator 단일 센서로 넘어가는지, 렌즈·줌 유지, Off로 Video 복귀, 녹화·저장, 인터벌 영상에서의 동작, [11].
- [ ] 메뉴 스윕 11/21 [11] 결과는 1절. 스윕이 못 보는 것: 녹화 중 상태, 가로 방향, 수동 WB·초점 켠 상태, HUD 켠 상태, 위젯을 끌어다 놓은 위치(깊이 모니터·스코프·마이크 위젯이 셔터·앨범 위에 오면 가림), 열린 패널 안쪽 버튼(2단계), 시스템 메뉴 안쪽. 시나리오 추가는 `ShotGuide/CameraMenuSweep.swift`의 `scenarios`.
- [ ] [18] PRORESREC1122(11/22): ProRes 촬영이 writer 경로에서 모두 "Capture failed"로 끝나던 것 수정. 원인: 데이터 출력은 4:2:2 카메라 포맷에서만 ProRes 추천 설정을 주고 4:2:0 포맷에서는 예외(`recommended_video_settings_exception`, codec `apcn`). 수정: ProRes가 writer용 코덱 목록에 없으면 코덱·크기만 넣은 설정으로 녹화(`recommendedWriterVideoSettings`가 nil, `prores_writer_settings_plain`). [18] 재실행: 4K60 16:9 / 4K30 4:3 / 4K30 Horizon Lock 모두 `recording_start_committed` → `video_originals_saved`(asset 1), 크래시·오류 없음(수정 전 `build/validation/RELQA1122/prores-ip18.jsonl`, 수정 후 `prores-ip18-fixed.jsonl`). 재현 명령: `-ShotGuideUITestPerformance -ShotGuideUITestRecordingRepeat -ShotGuideUITestNoPreferencePersistence -ShotGuideUITestRecordingMode video -ShotGuideUITestRecordingCodec proRes422 -ShotGuideUITestRecordingResolution uhd4K -ShotGuideUITestRecordingFPS 60|30 -ShotGuideUITestRecordingAspect 16:9|4:3 [-ShotGuideDebugHorizon]`. 남은 확인: 저장된 파일의 실제 코덱·화질(사진 앱 정보로 ProRes 422인지), 4:2:0 8-bit 원본에서 만든 ProRes의 색, 긴 촬영(쓰기 지연), HDR + ProRes, 손으로 Video에서 ProRes를 골라 찍기.

상태 전이 코너 케이스([손], 스윕·프로브로 못 만드는 것). 각 칸에서 볼 것: 버튼이 먹는지, 알림이 맞는지, 저장되는지, 화면이 멈추지 않는지.

| 상태 | 이때 해 볼 것 |
|---|---|
| 녹화 중(Video, Multi Camera, Dual Aspect, Creator PiP/Single) | 모드 레일 스와이프, 설정(톱니)·LUT·레이아웃·센서 메뉴 열기, 일시정지(멀티캠에는 버튼이 없어야 함), 녹화 중 사진, 홈으로 나갔다 오기, 전화·Siri, 폰 회전, 화면 잠금 |
| 카운트다운 중(타이머, Creator) | 프롬프트 편집·프레임 편집 열기, 볼륨 버튼 셔터, 모드 전환 |
| Creator | Overlay/Separate × PiP/Single × 빈 대본/긴 대본: 대본 탭 → 편집 → 키보드 내림, 설정, 연필(Edit/Open File), PiP 드래그·핀치, 길게 눌러 프레임 편집, 녹화 중 일시정지 때 프롬프터가 멈추는지(Single), 음성 따라가기에서 Restart [18] |
| Multi Camera | 자유 PiP를 상단바·셔터 위로 끌었다가 다시 잡기, 레이아웃 Custom 편집, 녹화 중 레이아웃 메뉴가 꺼져 있는지 |
| Photo | 인터벌 사진 도중 셔터 길게 누르기(Quick Take가 시작되지 않아야 함), Portrait 켜고 끄기(조리개 패널의 Portrait effects), 깊이 모니터·스코프를 셔터 위로 끌기 |
| 권한 | 카메라·마이크·사진·위치 각각 거부한 채 모든 모드 진입, 사진 "제한된 접근" |
| 자원 | 저장 공간 부족(시작 거부·자동 정지), 발열 serious, 메모리 압박 중 Multi Photo |
| 결제 | 비행기 모드로 첫 실행(체험·복원 버튼이 바로 보여야 함), 체험 만료 순간 녹화 중, 만료 뒤 잠금화면 카메라·Controls 위젯, 환불 뒤 실행 |

### 4-0b. NATRAW1121 Natural 사진 (11/21)

- [ ] [11][손] 화면 메뉴로 `Natural`·`Keep DNG` 켜고 끄기, 캡슐 표시 `HEIC N`, Live Photo를 켜면 Natural이 꺼지는지, RAW 선택 중에는 비활성인지.
- [ ] [11][18] NATBRIGHT1121 밝기(11/21 `1197c73`): 현상 부스트 0.5(`NaturalRAWDevelopSettings.boostAmount`) + RAW 안의 Apple 썸네일에 중간 밝기를 맞추는 노출 보정(`NaturalBrightnessMatch`, -2~+1 EV). iPhone 11 Pro 같은 장면에서 중간 밝기 0.154 대 표준 0.161, 250 이상 픽셀 4.1% 대 0.9%(이전 16%), 보정 -0.07 EV, 현상 1.9~2.3초(`build/validation/NATRAW1121/nat-matched-vs-std.png`, 썸네일 비교). 남은 확인: 한 장면뿐이라 야외·역광·야간·인물, 원본 해상도 눈 확인, [18], 변경 뒤 기기 전체 단위 테스트.
- [ ] [11] 룩(LUT)·Horizon·화면비 크롭·스탬프·타이머·플래시와 Natural 조합(프로브의 룩 인자가 사진에 적용되지 않아 못 봄). 0.5x·2x 렌즈, 전면 카메라(좌우 반전 방향).
- [ ] [11] 연속 촬영 간격: 현상이 1.6~2.2초라 셔터 해제는 노출 직후지만 직렬 처리(IP11NIGHT1101) 때문에 다음 장이 기다리는지, 발열·메모리.
- [ ] [18] 전부 미확인: 가상(다중 렌즈) 카메라에서 `Natural is not available on this lens` 알림과 표준 폴백, 48MP 설정에서 RAW 단독 요청이 받아들여지는지(`maxPhotoDimensions`), Bayer 해상도.
- [ ] 현상 실패 경로(DNG만 저장하고 오류 표시)는 재현 수단이 없어 코드로만 있음.

### 4-0c. BAYERZERO1121 자체 Bayer 현상 엔진 (11/22)

[11] 최적화 빌드 현상 시간 0.72~1.00초(11/22, `build/validation/RAWSTACK1122/ip11-opt-single.jsonl`). Debug는 6.4~8.1초.

실행: `-ShotGuideUITestPerformance -ShotGuideUITestRecordingRepeat -ShotGuideUITestRecordingLongRun -ShotGuideUITestNoPreferencePersistence -ShotGuideUITestRecordingMode photo -ShotGuideUITestLongRunPhotoCount 2 -ShotGuideUITestNaturalPhoto DNG -ShotGuideNaturalEngine zero`, 로그 `natural_photo_finished`의 `engine`·`engine_fallback`·`cfa_pattern`·`rolloff`. 호스트 비교: `BOKKI_SAMPLE_DNG=<dng> BOKKI_SAMPLE_OUT=<폴더> swift test --package-path Packages/CameraLUTKit --filter testRealDNGSample`.

- [ ] [11] 원본 해상도 눈 확인: 노이즈 제거·렌즈 음영 보정(DNG `OpcodeList` GainMap)·왜곡 보정이 없다. 100% 크롭에서 Apple보다 거칠고 어두운 부분에 점 무늬가 보임(`sample-zero-crop.jpg` 대 `sample-apple-crop.jpg`). 주변부 어두워짐·색 치우침은 실내 한 장면이라 판단 못 함. HEIC 크기 23 MB(노이즈 때문).
- [ ] [11] 야외·역광·야간에서 하이라이트 숄더(0.5)와 밝기 보정(0~+2 EV, 내리지 않음) 결과. 0.5x·2x 렌즈, 전면, 가로 방향(방향 태그 6만 확인).
- [ ] [18] 전부 미확인: Bayer 해상도·CFA 배열, 48MP 메모리(샘플 배열 + 64비트 half 버퍼 약 480 MB 예상), ForwardMatrix 유무.
- [ ] BOKKI Filter: `RawDevelopEngine` 선택 연결과 `xcodebuild`(Filter 채팅).

### 4-0d. LOGFILM1122 10-bit·Apple Log 필름 룩 (11/22)

[18] 실측(`camera_apple_log_inventory`): Apple Log 지원 포맷 11개 = 1920×1080·1920×1440·3840×2160 `x422` 30/60/120, 4224×2240·4224×3024 `btp2`. Video 기본 포맷은 `420v`(색공간 sRGB만)라 키를 켜도 Log가 적용되지 않음.

- Log 촬영 자체는 [18]에서 확인(CINEMAVID1122): `-camera.video.appleLog YES -ShotGuideUITestRecordingCodec proRes422`이면 `x422` 1080p가 선택돼 색공간 Apple Log(`active_color_space=3`)로 ProRes 422가 저장됨(10-bit 4:2:2, BT.2020 태그, 프레임이 납작한 Log 화면). 남은 것: Log 전송 함수 태그를 Final Cut/Resolve가 Apple Log로 인식하는지, 4K·60fps·120fps `x422`, HEVC+Log(`btp2` 4224) 경로, 모니터링·룩 굽기는 아래 항목.
- [ ] [18] 프로브 `-ShotGuideUITestRecordingCodec proRes422`(1080p 요청)가 4032×3024 `420v`에서 `Invalid video codec type - available: hvc1, avc1, jpeg` 오류로 시작 실패. 이번 변경과 무관한지 미확인(Log 키 없이 재현 필요).
- [ ] [18] Log 모니터링 뷰파인더: Metal 뷰파인더 경로는 10-bit 소스를 받지 않고(`!plan.sixteenBit`) `LiveLUTMetalGrader.plan(for:)`에 4:2:2가 없다. 그레이더의 Log 격자 굽기 코드는 넣었지만 실행된 적 없음. Core Image 경로는 Log 태그를 읽지 못한다.
- [ ] [18] Log 룩 굽기: ProRes는 라이브 그레이딩 제외(`VideoLookPolicy.gradesLive`)라 지금은 굽기 모드에서 룩이 적용되지 않는다. 구우려면 4:2:2 그레이딩 + 출력 태그 교체(정책은 `recordingPlan`에 있음)가 필요.
- [ ] [11][18] 프리뷰 가드 실기기: `-camera.preview.effectGuardThermal 2`로 할레이션 룩(Porto·Miami)의 글로우가 뷰파인더에서만 빠지고 저장 파일에는 남는지, 로그 `preview_effect_level_changed`. Core Image 뷰파인더 경로(스타일 룩)에는 가드가 없다.
- [ ] [18] 4K 60 10-bit 라이브 그레이딩 중 메모리 피크와 `live_lut_pool_threshold_reached` 발생 여부(상한에 닿으면 그 프레임은 룩 없이 저장되고 `missed`로 센다).

### 4-0e. RAWSTACK1122 멀티프레임 스태킹 · RAWRECIPE1122 레시피 (11/22)

실행: 4-0c의 명령에 `-ShotGuideNaturalStack uniform3`(또는 `hdr3`)을 더한다. 로그 `natural_photo_configured`의 `stack_mode`·`bracket_biases`, `natural_photo_finished`의 `stack_frames`·`stack_merged`·`stack_stops`·`stack_offsets`·`stack_ms`·`stack_fallback`. 벤치: `BOKKI_BENCH=1 BOKKI_SAMPLE_DNG=<dng> swift test -c release --package-path Packages/CameraLUTKit --filter CameraLUTEngineBenchmarkTests/testStack`.

- [ ] [11] 손에 들고 찍기: 실측은 거치 상태뿐이라 정렬 값이 전부 0이었다. 손떨림에서 `stack_offsets`가 잡히는지, 회전·시차가 있을 때 움직임 판정이 넓게 걸려 효과가 사라지지 않는지.
- [ ] [11] 움직이는 피사체(사람·차) 고스트 눈 확인, 역광에서 hdr3의 하이라이트 복원과 숄더 결과. 합친 결과와 1장 결과의 노이즈 100% 비교(파일 크기는 23.3 → 19.9 MB로 줄었다).
- [ ] [11] 메모리: 실측에서 종료는 없었지만 피크는 재지 않았다. 연속 촬영·다른 앱이 떠 있을 때 `stackFrameBudget`이 프레임 수를 줄이는지(`stack_frames` 대 `stack_merged`).
- [ ] [11] 0.5x·2x·전면 렌즈, 플래시 켬(1장으로 내려가야 함), 저조도에서 +1 EV 프레임의 흔들림.
- [ ] [18] 전부 미확인: 48MP에서 3장(프레임당 384 MB라 예산이 1장으로 줄일 가능성), 브래킷 지원 장수.
- [ ] 레시피: 결과 HEIC의 Exif UserComment가 사진 저장 파이프라인(스탬프·LUT 굽기 재인코딩)을 지나 Photos까지 남는지 미확인. 뒤에서 굽는 LUT은 레시피에 들어가지 않는다.
- [ ] 무한대 값이 든 프레임은 정렬이 틀어져 통째로 빠진다(결과는 기준 프레임, 값은 유한). 자체 현상은 유한 값만 내므로 실제 경로에서는 나오지 않지만 외부 프레임을 넣을 때는 주의.
- [ ] `Scripts/compare_shotguide_performance.py` 회귀 비교는 못 돌렸다: IP11OPT001 측정 묶음(기준·후보 `measurements.json`)이 이 체크아웃에 없다. 스택은 기본 꺼짐이라 기존 경로 시간은 바뀌지 않는다(1장 Natural 0.72~1.00초).
- [ ] BOKKI Filter: `RawDevelopRecipe` 읽기·쓰기, `RawDevelopHandover.kind`로 DNG와 결과 구분, `stackBayerBurst` 연결과 `xcodebuild`(Filter 채팅).

### 4-1. 저장·유실 (코드·단위 테스트만 통과)
- [ ] [11][18] PAIDQA1120 A1 녹화 중 사진: 룩 없이 Save to Photos 켠 기본에서 녹화 중 찍은 사진이 사진 앱에 들어가는지 [손: 녹화 중 사진 버튼].
- [ ] [11][18] C1 Multi Camera 녹화기 미시작·양쪽 실패 → 2초 감시가 `recording_stopped_writer_failed`로 종료(늦은 마이크 0.75초, 한쪽 5초 무프레임; `testPAIDQA1120HealthReportsARecorderThatWritesNothing`). E2 인터벌 writer 중간 실패 → `recording_writer_failed_mid_take writer=interval`. A2 영화 출력(Cinematic·Slow Motion) 오류 종료 시 256 KB 이상 파일 유지 `recording_failed_staging_kept_for_recovery`, 문구 "Recording was ended by the system. The video is kept in the app." C2 Multi Camera 정지 실패 뒤 `multicam_take_preserved_after_stop_failed`·정리에서 안 지워짐. B1 2렌즈 Dual Aspect 녹화 중 전화·Siri에 마감·저장.
- [ ] [11][18] PAIDQA1120 REMAIN1120 코드 완료·기기 미확인: A4(복사 실패 알림·다음 실행 복구), A5, A6(사진 셔터 용량 검사, 200 MB는 추정값), B2, B3(중단 표시), B4·E7(인터벌 성공 횟수·연속 3회 실패 종료·카운트다운 정지), C5, C6, D5, 백그라운드 GPU 검사(false일 때 Core Image 대체 여부), E8, PostHog `multi_photo_service_…` 이벤트의 `reason` 키 이름.
- [ ] [11][18] C3(AUDIT1113 D5): Multi Photo 저장 직후 복구(약 1초) 중 빠른 두 번 누르기에 오류 알림이 안 뜨고 `multi_photo_capture_ignored reason=preview_restore_in_flight`.
- [ ] [11][18] REVIEW1116: 잠금 화면·제어 센터 카메라 촬영이 사진 앱에 들어감(`locked_capture_saved`), 권한 없을 때 다음 실행에 재저장 / writer 실패 시 부분 저장(`recordingEndedEarlyByWriterFailure`), Horizon 수평본 실패 시 원본 테이크(`horizonCopyError`), 늦은 finish 저장 / 색 보정 LUT 연사가 프레임마다 사진 앱에 들어감(이름에 테이크 태그 8자리), 큐 쓰기 실패·렌더 3회 실패 시 원본 저장.
- [ ] [11][18] REVIEW1111(수정 19건)·11/2 리뷰(보정본 실패 시 원본 저장, 앱 이탈 후 CPU 재시작, 실시간 LUT 실패 프레임 대체)의 기기 동작 확인(일부러 실패를 만들어야 함). REVIEW1117-SAVE Q1(`e285905`, `MultiCamCaptureService+Recording.swift`) 수정 전 실패 미확인.
- [ ] [11][18] LATEAUDIO1114: 소리가 늦게 시작된 촬영 저장(`recording_audio_started_late`).
- [ ] [11][18][손] E3 자동 잠금 30초에서 인터벌 사진 3분이 안 끊기는지. E1 영상 인터벌 3·15·45초, [11], 재실행 뒤 값 유지(4초는 [18] 확인됨). D1 0.5x 보정 스위치를 메뉴에서 끈/켠 직후 Video·Multi Camera·Dual Aspect 촬영(Photo·Multi Photo는 두 기기 확인됨, `-ShotGuideUITestUltraWideCorrectionToggle`).
- [ ] [18][손] STORAGE1114: 실제로 가득 찬 폰에서 시작 거부·자동 정지, Multi Camera·타임랩스·Dual Aspect 정지 후 저장. SYSEND1114: 가득 찬 폰에서 Cinematic. FIRSTFRAME1114: 일반 영상 5초 첫 프레임에 검은 화면 없음(사진 앱, 프로브는 첫 PTS 0.0).
- [ ] [11][18] 저장 계열 잔여(`ver/` 근거): 프리셋 대체 경로·정지 경로 화면비 크롭(SAVEHW1101), GPU→CPU 재시작·저널 캐시, Dual Aspect Both 재실행·Multi Photo Processed 파일명(IP11NIGHT1101), 저장본 이름·개수(Cinematic+LUT, HZORIG, MP4/PNG/RAW), 처리 큐 진행 막대·일시정지·재개·발열, readback 변경·멀티캠 반복·저장본 동등성(S3-STRUCT), 75분 소크(최대 30분까지), 배터리·멀티캠 PiP 효과·Release 수치, 11/2 사후 내보내기 실시간 모드(`CompositedVideoWriter.swift` 인터리빙·버퍼). PROBEDRV1110: 처리본이 계획된 촬영에서 반복 녹화 프로브 `derivedOutputPlanned` 재실행. FMTARG1110: 16:9 인자 미적용 8회 중 1회, 재현되면 `capture_format_request_applied`.
- [ ] [18] FINISH1105 [손]: 질문 창·진행 화면·합성본 직접 확인, Dual Aspect+Berlin 저장 56.6초 원인. iPhone 18 정리 [손]: 사진 앱 측정 영상 약 36 GB(11/16, 사용자가 직접 삭제), 대기열의 측정 촬영 항목, 설정 복구(타임랩스 10초·해상도·LUT·MP4). 11/21 PRORESINT1121 시험 영상 1개도 사진 앱에서 직접 삭제.
- [ ] [18] STORCLR1106 앱 내부 파일 자동 삭제(사진 작업 폴더·Dual Aspect·AirPods 녹음), STORCLR1104 삭제 메뉴 화면·실제 삭제.

### 4-2. 영상·녹화·성능
- [ ] [11][18] PRORESINT1121: 수정 빌드로 Video+인터벌+ProRes422 [18] 확인됨(`video_originals_saved`, 새 크래시 없음). 같은 실행의 `video_aspect_crop_export_source_quality_failed`(합성 인코더가 메인 카메라 코덱 미지원) 원인·영향 미확인. [11] 확인 안 함. WBGAIN1121 [18] 앱 시작 `temperatureAndTintValues` 예외: 재현 방법 못 찾음(같은 실행 반복 시 재현 없음만 확인).
- [ ] [11] LITE1103: Horizon 저장본 1514×2018(4K 요청) 원인, Horizon+실시간 LUT 저장본에 LUT 적용 여부. Metal 대 Core Image CPU 재측정, ALL11BENCH1106 남은 것(HDR 실적용, Multi Camera·Dual Aspect 레이아웃은 설정 JSON 프로브 인자 필요, Horizon+Action 최대 간격 267 ms 원인). 4K60 실시간 LUT 룩별 재확인(Berlin 7회 통과, Hanoi 약 15% 프레임 부족, 규칙은 `DeviceFeatureTable`).
- [ ] [11] 저장 큐(iPhone 14 제보): QUEUEHOLD1102 일시정지를 [11] 중첩 촬영으로(4K30 LUT는 실시간이라 내보내기가 안 생기고 4K60 16:9 인자가 3024×4032 30 fps로 바뀌어 측정 못 함). 얼굴 있는 프레임 미리보기 지연: Seoul GPU 38.6 ms·1192 중 982 버림, 다른 얼굴 LUT 미측정.
- [ ] [11] IP11NIGHT1101(`ver/IP11NIGHT1101.md`, 기록 `docs/verification/LITE1103-IP11-BENCH.md`): 2초 hold 전후 비교, Multi Photo serious 발열 2장째 시간 초과 원인, 콜드 스타트(프로브가 세션 재시작으로 대신), DALAND1108(독립 렌즈 가로 칸 탭 초점 화면 선명도, 세로 촬영 파일, 전면 미러 육안), MCHZROT1108 Multi Camera+Horizon 가로(회전 잠금 해제 상태로 재시도). 식은 상태 롱테이크·포맷 허용, After-Stop 쿨 값, 10비트·HLG 색, 소스 비트레이트 경로(SAVEHW1101), 바인딩 정착 창 A/B(SETTLE1026D), GRIDNIGHT1112 Dual Aspect 검은 미리보기는 [18] 30회 정상·stray 정지 0 확인, [11] 확인과 11/8 `pool_unavailable`이 같은 원인인지 남음.
- [ ] [18] 일반 영상 검증 도구가 -11832로 실패(같은 파일 Mac 607프레임 디코딩, 사진 앱 재생 정상). 단서: 썸네일 6장 시각을 자산 전체 길이(오디오 포함)로 잡아 마지막 요청이 마지막 프레임 밖에 걸릴 수 있음(`CameraLongRunAssetValidation.swift`). 요청별 실패 시각·트랙 범위 로그 추가로 확정.
- [ ] [18] 저장본 비트레이트(밝은 장면 Video+Berlin 6.6 Mbps, 어두운 장면 1.0 Mbps, [11] 22.6 Mbps)와 Horizon 해상도(1230×922) 원인. Horizon 단서: 회전된 2160×3840에 30° crop 뒤 4:3 crop을 한 번 더 한 값과 일치, 회전 전에 자르면 1640×1230(`HorizonLockRecorder.swift`, `horizon_lock_frame_metrics`).
- [ ] [18] Dual Aspect+LUT 저장 중 강제 종료 복구(다음 실행 복구 0건, DAHANG1105 동시 내보내기 정지 원인 미확인), 미리보기 Dual Aspect+Berlin 2·3회차 카메라 없이 측정된 원인, PHOTODIM1111 사진 프로브 첫 장 실패(원본 8064×6048 vs PHAsset 4032×3024; proxy delegate에서 `photoDimensions`·`deferredPhotoProxyDimensions` 기록하면 판정), 65³ 격자의 색 구간·피부 경계 둔화와 굽기 시간, IP18NIGHT1111 저장본 방향(밤이라 판정 못 함).
- [ ] [18] MULTILUT1103: 4K60 Multi Camera 실시간(60 요청이 `front/back_frame_rate_fallback`으로 30 적용, 포맷 탐색 하드웨어 비용 예산 탈락 `MultiCamCaptureService+VideoConfiguration.swift`·HW only 프레임 복사가 후보), 10분 후반 `serious` 유지·더 긴 촬영 `critical` 여부, 큐 패널·HUD 내용·두 번 연속 촬영·앱 이탈 중 저장 [손], 큐에 안 뜨던 증상이 12초 숨김 규칙 탓인지 [손]. 기준: 4K30 PiP+HUD+Berlin 10분 정지→전체 저장 271.8초→10.7초, 누락 0(`build/validation/MULTILUT1103/HANDOVER.md`).
- [ ] [18] LITE1103 W0 나머지(전체·모드 전환·트레이스, 재개는 `docs/verification/LITE1103-W0.md`), MPCOMP1106 3렌즈 합성 `composition=on` 확인(`-ShotGuideSelectAllMultiPhotoRoles`, 큐 `IP11NIGHT1101/mpcomp11.json`; Merge는 휴면이나 3렌즈 합성 자체는 PAIDQA1120 C4에서 끔, 확인 필요), HUD·Dual Aspect 비트레이트 직접 촬영 후 로그(`dv`) [손], REALTIME1116 Video HUD 버튼·지도 직접 촬영·18 측정 [손], 라이브 그레이드 없는 10분 테이크 발열, 엔진 V2([18] 미실행, 같은 빌드 V1 A/B, `ver/S1-ENGV2.md`), 4K 속도가 해상도에 비례하지 않는 원인·발열 맞춘 저장 시간(IP11NIGHT1101).
- [ ] [18] WRITERCOLOR1112 남은 것: 다른 녹화 경로 확인, Apple Log 2 원본으로 확인(`composited_export_color_properties_omitted`).
- [ ] [18] CORRUPT1105: 실시간 LUT NaN 수정을 어두운 장면·기기 적용 ISO 로그로 확인([11] ISO 3074 5개 LUT 통과). 파일 크기를 Apple 카메라와 비교, LUT final 센서 필드 재촬영.

### 4-3. Multi Camera·Dual Aspect·Multi Photo
- [ ] [11][18] CODEREV1107: G4-1 같은 렌즈를 두 칸에 고른 Dual Aspect(공유 센서)에서 16:9 칸이 검게 남음, 퀵테이크 해제가 `isCaptureDisabled`를 확인해 비활성 중 손을 떼면 녹화가 안 멈출 수 있음. TORCHDA1109·TORCHKEEP1108 독립 렌즈 Dual Aspect의 손전등 값 표시·렌즈 전환 중 LED.
- [ ] [18][손] MPFLASH1110 Multi Photo 플래시 탭 순환 Off↔On, STABFMT1110 렌즈·fps별 판정. MPOUT1112: Processed+합성 Multi Photo 결과(합성본+역할 3장)가 사진 앱·최근 사진 썸네일에서 이번 촬영으로 묶이는지(합성 요청은 PAIDQA1120 C4로 끄므로 `확인 필요`).
- [ ] [손] IP11NIGHT1101: Dual Aspect 실제 첫 진입(렌즈 미선택) 화면. AUDIT1113 B2 블루투스(16/24 kHz 모노)·3채널 이상 외장 마이크로 Multi Camera·PiP 녹화(A4 부분 실패 −11819·30초 시간 초과는 일으킬 방법 없음, 실제 발생 때 로그).
- [ ] 다른 기종(보유 기기 없음): TWOLENS1114 실제 2렌즈 기종의 Multi Photo(두 칸 배치에서 광각 칸이 납작하게 잘림), 다른 A13 이하 기기·scratch 제거 readback.

### 4-4. Horizon·Action
- [ ] [11][18] 수평 고정을 실제로 기울여 확인: 영상·전면·멀티·각도·Auto fit·크롭 일치. 명시적 방향 잠금에서 수평계 이중 회전(`singlePreviewDisplayRotation`, 11/2 리뷰, 코드 판단만). Action 배제 3경로 탭과 알림.
- [ ] [손][11][18] HZSYNC1117 센서·프레임 싱크: Video+Horizon Lock을 켜고 30·60·120fps에서 세게 좌우로 기울이며 녹화 → `-ShotGuideUITestLogTail`로 `horizon_sync_report`·`horizon_sync_estimate`. 비교는 `residual_applied_deg_rms`(낮을수록 안정) 대 `residual_presentation_deg_rms`(옛 방식)·`residual_best_deg_rms`(최선). `confident=true`일 때만 `measured_base_ms`가 적용·저장(`camera.video.horizonSyncBase.<deviceType>.<position>.<W>x<H>@<fps>`, 카메라·형식별). 가상 기기(듀얼·트리플)는 확대 중 렌즈가 바뀌어도 키가 같음: 렌즈별 `measured_base_ms`가 다른지 보고 키를 나눌지 정함. 1회 약 15.7 ms(Debug, 초당 최대 20회)라 CPU 부담도 봄. [18] 11/17 약한 흔들기 `confident=true`·`measured_base_ms 6.52` 확인, 세게 흔들면 상관 0.35로 정당 거부됨 → 남은 것: 60·120fps, 세게 흔들 때도 쓸 정합(쌍 거르기·더 짧은 간격). Multi Camera에는 미적용.
- [ ] [18][손] HZFULL1117 Leveling Full(180): 30° 넘게 세게 흔든 저장본이 수평인지, 사진·Multi Photo에서 Full의 저장 크기와 미리보기 크롭 일치(Build 135 이후). 16:9 해상도 손실(940×528)은 5절.
- [ ] [11][18] ACTFMT1027: 4:3·30fps로 Action 켜면 `action_stabilizable_format_selected`·`stabilization_resolved resolved≠off`이고 실제 보정, 끄면 원래 해상도 복귀, 설정 Video 16:9가 16:9 래스터(예 3840×2160)를 골라 재실행 뒤 유지, [11] 모드 3 포맷 선택. ACTMODE1024: 발열 가드 강등·복귀(`stabilization_thermal_band*` 0건, 10~20분 연속 필요), Horizon+Action 충돌 표시(Horizon 컨트롤 탭 안 먹음, 접근성 프레임 23.7×11.7 의심), 손떨림 화질·지터 RMS·롤 유지 [손], 시작 지연 +150 ms 이하(LGTIP1015A), 모드 5의 4K [11][18].
- [ ] [11][18] NIGHTAUTO1027: 약 5 lux 1.5초 뒤 `night_scene_mode_changed is_night=true`, 밝은 곳 false, 적용 전후 저장본 밝기·노이즈, 가로등 아래 패닝에서 반복 전환 없음, `.quality` 셔터 지연, 30/60fps 유지. Multi Camera는 `multicam_night_scene_mode_changed` 앞·뒤 각각, `multicam_low_light_video_noise_reduction`의 `back_supported`/`back_enabled`, 런타임 오류 없음. 임계값 10/20 lux는 조정 가능.
- [ ] [11][18] CROPDIM1120 미확인: 9:16·4:3, 가로 두 방향, Horizon Lock 켠 상태, 비디오 모드의 음영(`-camera.photo.aspectRatio 16:9|1:1`). [11] 9:16·4:3은 촬영했으나 저장본과 음영 비교 안 함.

### 4-5. 오디오
- [ ] [18] VOICELEAD1120 후속: 시작 직후 첫 1~2구절은 속도를 모르는 동안 최대 약 1.5초 늦음(수정 뒤 [18] Debug 측정 평균 한국어 −0.4~−0.6초·영어 −0.3~0초, 뒤로 튐 0회). REVIEW1116: 모델 미설치 첫 테이크는 시간 속도 진행, 다음 테이크부터 듣기, AirPods 연결·해제 중에도 따라가기(0.5초 무음 뒤 전환), 이전 줄로 옮긴 뒤 되돌아가지 않음. 진단 인자 `-ShotGuideUITestRecordingMode creator -shotguide.creator.script "..." -shotguide.creator.followsVoice YES -ShotGuideUITestVoiceFollowLocale ko_KR`. 참고: [11]은 `creator_voice_unavailable reason=locale_unsupported` 뒤 `voice_unavailable_timed`로 시간 속도 진행(정상 폴백).
- [ ] [11][18] EXTMIC1104: 수신기 없는 Multi Camera 저장본 소리, AirPods+수신기 동시 연결 [11], 송신기 2개가 1채널에 합쳐지는지, AirPods 단독 경로, 추가 단위 테스트 실행, 큰 소리 최대 약 −40 dB가 낮은 이유·미터 기준음 검증(`build/validation/EXTMIC1104/`, 임시 프로브는 커밋 안 함). 2채널·`Ext 2CH` 표시는 [18]에서만. AirPods 없는 일반 경로 회귀, Voice Isolation 정상 테이크, 전면 writer 채널.
- [ ] [손] AIRSTALL1108: AirPods 입력 중 녹화 시작 메인 스레드 멈춤 재측정(`airpods_recording_start_timing`, 수정 전 약 2초), AIRQUEUE1109 AirPods 경로. REALTIME1116 실시간 Voice Clear 싱크를 귀로, [18]·12~17 측정. AirPods 실제 청취·WAV 싱크·파일명. VOICEISO1027(인핸스드 마이크 Video 자동 적용): 처리 큐 "Isolate voice", 말소리 유지·소음 감소·싱크, `OriginalAudio/` 원본 m4a, 10분 넘는 테이크 시간·메모리·발열, 음악·현장음 삭제 시 끄는 방법(지금 컨트롤 없음, 5절). VOICEOFF1108: 끈 채 녹음 청취·재실행 뒤 끔 유지, KVCSIZE1107 동영상 정보 크기 줄.

### 4-6. LUT·색·Light
- [ ] [11][18] 실제 HLG 파일(지금 BT.709 10비트 기록), HLG 프로브 28/30 정지, 강도 50% ΔE 1.33, HDR gain map(LUT·16:9·Horizon 후 보존) [18], 센서 보정 실제 텅스텐·고ISO, 스탬프·얼굴 보정 실촬영, 도시 룩 실카메라·저장 체감, LUT 메뉴 썸네일·상단 아이콘·국기, Multi Photo 스탬프·실제 얼굴 미리보기 속도·프레임 드롭 설정, 사진 수평 % 값과 저장 크기, 인물(토글·저장 모드 복원·심도 슬라이더·LUT 경계·발열), 48MP proxy +2초 교체·`all_saved_ms` 의미(SAVEHW1101).
- [ ] [18] HDRCUBE1116(퇴근 후): 엔진이 큐브 단계에서 1.0 넘는 하이라이트·sRGB 밖 색을 보존(`72532cd`, 단위 테스트만). ①실제 HLG 영상·게인맵 사진에 서울 룩 적용 시 하이라이트 눌림 없음 ②HDRGLOW1117(`9b09ad5`) halation·bloom 1.0 위 유지: [11]은 합성 HLG 프로브만 통과, [18]에서 `-ShotGuideUITestLiveLUTParity` 재실행, HLG 녹화 가능해지면 실녹화.
- [ ] [11][18] GLOW1114·STAR1114 Light 효과: Off/Glow/Starlight 저장본, 세로·가로(좌/우)·앞카메라에서 Glow 0°/90°가 보는 방향, Starlight 6갈래 정립, 룩 없음/있음·HEIC/JPEG·원본 보관 정책·인물·연사·Live Photo·Multi Photo 렌즈별. 패널 정지 화면 [손]: 열 때마다 새로 잡힘, 기본 미리보기 한 장 받기 최대 2초, 닫은 뒤 `preview_frame_delivery_policy native_preview_only`, 가로 각도. [18] 48MP 저장 시간·메모리(`light_effect_applied` `render_ms`, 피크 메모리). 명령은 `dv` "Light 효과".
- [ ] [11][18] LIGHTVID1114 영상 Light: 작은 불빛 밤 장면 세기·길이, 가는 네온 Starlight 잔존, 가로 방향, HDR 화면, 미리보기 프레임률 영향, 화면과 저장본 한 프레임 일치, LUT 병용·10bit HDR·전면·60fps(`-camera.video.light.maxFrameRate`)·장시간 발열. 범위 밖 촬영(Horizon Lock·타임랩스·ProRes·Multi Cam·PiP·Dual Aspect·Cinematic·촬영 후 LUT)에서 Light 항목이 꺼져 보이는지. 설정 키 `camera.photo.light.*`가 사진·영상 공용. 절차는 `dv` "영상 Light".
- [ ] [11][18] LOOKMATCH1114 Otaru(`shotguide-otaru_snow`): 눈 없는 장면·인물·밝은 장면(+0.86스톱, 날아갈 수 있음)·영상(비교 `CameraLookMatchTests`, `build/validation/LOOKMATCH1114/`). 새 필터 실기기 미리보기·저장 사진·영상·실제 얼굴 [손]: LUTSTEP1111 London·Seville·Marseille(기기 색 일치), CLOUDY1111 Nice(맑은 날), PRINT1111 Naples(사진 전용, 영상 모드에서 빠짐)·NIGHT1111 Tromso, LUTSAPPORO1111 Sapporo, LUTJEJU1111 Jeju. LUTPIXEL1111·LUTTONE1111 고사양 LUT: 10비트·HLG 일치 프로브(`-ShotGuideUITestLiveLUTParity x420`), 10분 발열, iPhone 18 Pro(19,2), 프로브가 정상 녹화를 `failed`로 적는 원인.
- [ ] [18][손] Chart 측정과 Berlin·Dublin·Helsinki·Zurich 튜닝(DUBLIN1111 강화·CLOUDY1111 Helsinki 피부 보존 0.75 기기 미확인, 절차 `docs/lut-recipe.md`), Custom·가져온 LUT 튜닝·실제 얼굴 색, Seoul 얼굴 뽀샤시·주름 완화·LUT 목록 얼굴+반짝이 아이콘, 실제 인물 조명별 사진, LIVECOLOR1105 실시간·후처리 색 비교.
- [ ] [손] VIDGRAIN1112·VIDSTYLE1112: Porto·Manila·Seoul 실시간, 그림 효과 8개(Brussels·Florence·Mumbai·Rio·Mexico City·Montreal·Cape Town·New York)는 일반 Video에서 원본 녹화 뒤 정지 후 그레이딩(Multi Camera·Dual Aspect 미적용은 의도). [11] Porto 1080p30 124프레임 누락 0·Brussels 4초 후처리 12.3초 확인. 남은 것: 저장본 눈 확인, Manila·Seoul 녹화, 색 일치(`-ShotGuideUITestLiveLUTParity`), 4K·긴 영상 후처리 시간, 후처리 진행 표시. VIDLIVE1112: 영상 모드 목록에서 실시간 불가 look 흐림, [11], Multi Camera 실시간 PiP+LUT, Action(LUT 고르면 꺼짐).

### 4-7. UI (대부분 [손])
- [ ] [11][18] REVIEW1117 UI: 녹화 중 줌 프리셋은 같은 렌즈 허용·다른 물리 렌즈만 잠금, 백그라운드 복귀 resume 가드, 모드 스와이프, 오버레이 슬롯 갱신, 녹화 중 메뉴 잠금, 녹화 시작 시 보류 컨트롤 폐기. QAREL1114 TOPFMT1115: HEIC 알약 겹침 수정 [11](노치)·Video(MOV/MP4) 위치·탭(빌드 129 포함, [18] 화면 확인됨).
- [ ] [손] 화면 수락: UXOPT03 녹화 시간 표시, UXOPT05 녹화 중 상단 행 0.38 어두움, UXOPT09 모드 전환 진행 표시(레일 아래 2pt). 가로 마이크 세트·지도 독·하단 독 HUD 저장본, PiP 전 화면 이동·스냅·녹화본 가장자리, 상단바·서브 위젯 탭·Creator 탭·프롬프터, 앨범 재생 1초 멈춤 수정·정보 오버레이, 분석 위젯(전면·가로·모드별·드래그·제브라·수평 연동), 타이머 지연 시작·모드 간 값·인터벌 촬영·공통 알림, Dynamic Type·VoiceOver·다크/라이트(`docs/design-system.md:232`), 깊이 모니터 `none` 패널, 멀티캠 팬 폭 재현 캡처, `RestartTimingUITests` 탭 기준 재촬영 체감(미실행).
- [ ] [손] 그리드·오버레이(대부분 [18] GRIDNIGHT1112 매트릭스에서 화면 위치·방향은 확인됨, 남은 것은 손 조작·[11]): GRIDHIER1111 그리드 메뉴 2단계, GRIDADD1112·GRIDROT1112·GRIDICON1112·OVLOFF1112(메뉴 아래쪽 음식·SNS 행·방향 선택 목록), OVLPROP1112(칸 위쪽 약 9pt가 도구줄에 가림, 새로 저장한 9:16 오버레이), GRIDPLACE1112(편집기 선 겹침·미리보기 터치로 편집기 열기·가로·Creator·저장 영역 가이드), COMPGRID1112, GRIDSLOW1111·GRIDINVIEW1112(밖 눌러 닫기·사진 선택기·가로·Release; [11] Debug 첫 회 291→160 ms), OVLTAP1111·OVLTAPOUT1112(빈 곳 탭 닫기)·OVLSEG1111(+/삭제·선 이동), 오버레이 편집기 손 확인. POPINVIEW1112: 시스템 팝오버 10곳을 `cameraInViewMenu`로 바꿈(색상 휠만 시스템): [11] 여는 시간 측정, 밖 눌러 닫기·가로·메뉴 안의 메뉴·설정 패널 메뉴(위로 열림)·센서 메뉴.
- [ ] [18] 사진 화면비 UI 테스트와 포맷 메뉴 화면(`dv:2040,2056,2069,2087`), 망원 4·8배·인물 전면·2배 튕김·시네마틱 전면 렌즈(확인 필요).

### 4-8. 출시·결제 (PAY1120, 빌드)
- [ ] [손] 빌드 144 테스터 화면 노출과 실기기 동작 확인(144는 ASC VALID·Internal 포함까지만 확인됨).
- [ ] [손] PAY1120 결제: ASC 상품 `com.taption.shotguide.unlock` 등록 뒤 [11][18]에서 가격 표시(첫 화면 "Unlock Unlimited · 가격"), StoreKit(`ShotGuide/Products.storekit` 9.99)·Sandbox 구매·복원(Restore Purchases)·환불. 체험 만료 시 녹화 중이던 촬영 처리, 만료 중 녹화 유지, 잠금화면 캡처 확장(ShotGuideCaptureExtension, `appContext` 읽음 여부)·Controls 위젯이 아직 안 잠김, 정지 직후 250 ms 안 재시작 틈, 사진·Multi Photo·인터벌은 보호 없음, 시계를 돌리면 잠금화면이 열릴 수 있음. 확인됨: [11] Debug(`-ShotGuideAccess notStarted|trial|expired|unlocked`)에서 두 버튼이 스크롤 없이 보임·만료 시 Unlock만 보임(가격은 StoreKit 상품이 없어 "Unlock"만).
- [ ] [손] QAREL1114 AUDIT1113 수정(Debug 삭제 후 TestFlight 새 설치로 권한 초기화): 마이크 거부 영상 10초(C3 소리 없이 저장·알림), 사진 권한 거부 후 허용(A3 찍어 둔 사진 들어감·"It will retry"), 처리 중 2회 강제 종료→Failed+Retry(B1), 사진 연속 촬영 직후 강제 종료·재실행 2회 저장, 위치 권한 문구. 결정 반영: Location Tagging 끈 사진에 위치 없음, About의 Privacy Policy·Open-Source Notices·메일 링크, 녹화 중 자동 정지 알림, 출력 크기 문구·앨범 이름("BOKKI CAM")·"Support code". 문제는 About 버전과 Support code를 남김. 사진 파일명 `ShotGuide-…`은 그대로.

## 5. 결정 대기

정해진 결정은 `docs/shotguide-session-protocol.md`. 추천 기본값이 파일에 있던 것은 `(기본)`으로 표시했고 없는 것은 비워 둡니다.

- [ ] BOKKI Filter(`~/Documents/BOKKI Filter`) 기획: 화면·D-Log·내보내기·`BOKKI Editor` 연결·가격 구조(유료 다운로드는 프로모 코드 버전·플랫폼당 100개, 인앱은 오퍼 코드). LITE1103: 최적안 후보(`idea.md`: 1순위 Dual Aspect 실시간 LUT, 2순위 Video+LUT 설정을 Filter로). W1 이후 승인(W0 결과로 3-11 순위 재작성, 효과 없는 항목 제외). 번들 ID 출시 뒤 재결정(지금 `com.taption.shotguide`, 11/8 결정).
- [ ] LUT 이름 확정: Otaru(LOOKMATCH1114, 임시), Nice(CLOUDY1111), Naples·Tromso(PRINT1111·NIGHT1111). 11/12에 사용자가 London·Seville·Marseille·Nice·Naples·Tromso를 확정한 기록과 어긋나 `확인 필요`.
- [ ] 화면·동작: GRIDHIER1111 맨 위 `Off`와 `Turn built-in grid off` 합치기(제안만). UXOPT04 사유 불일치(모드 전환 편집 해제 사유가 [18] `waveform_unsupported`·[11] `waveform_disabled`; `supportsAudioWaveform`에 멀티캠 조건을 넣으면 dualCapture 웨이브폼 UI가 사라짐) 및 UXOPT08 주 동작 하단·44pt·8pt 배치(화면 변경, 승인 필요). 포맷 메뉴 고정값 표시, `timeLapse.interval` 복원 의도, `audio_group_drag_ended` 유지.
- [ ] 동작: dualCapture 선두 검정 처리안(3-8). 호라이즌 비동기화 H5·세그먼트 교체 H10(`ver/S2-HWPATH.md`). 런타임 오류 복구가 Photo/후면 전환·Horizon 해제·멀티캠 폴백을 설정에 영구 저장하는 것을 세션 한정으로 바꿀지, serious부터 안정화 단계를 낮추는 것이 CRITFL1005와 맞는지(EDGE1101). limited UX·마이크 거부 설정 이동·`.addOnly`. 단일 카메라 readback 공백 1초 한도. Release 빌드 설정 명시(`SWIFT_COMPILATION_MODE=wholemodule`, 최적화 수준, dSYM, 동시성 검사). 영상 Light 촬영 시 손떨림 보정 고정 여부.
- [ ] Light 효과(GLOW1114): ①인물 사진은 효과 뒤 배경 흐림으로 배경 빛줄기도 흐려짐(맨 끝에 두면 날짜 스탬프에도 빛줄기) ②Live Photo 움직임 영상엔 없음 ③녹화 중 사진엔 안 넣음 ④Multi Photo 패널은 참고 사진 ⑤대기열에 Light 단계 표시 없음.
- [ ] 16:9 해상도 손실(HZFULL1117, 현재 동작 유지로 기록), VOICEISO1027을 끄는 컨트롤(UIMIN1017A상 제안만), 라이트 모드 크롬 고정·액센트 시안·사이트 재생성 시점, 액션+1920x1440 처리·연사(제스처 연결·전용 컨트롤·제거).

- RELREVIEW1124 V3: 사진 인터벌에서 촬영·처리가 간격보다 오래 걸리면 한 바퀴를 건너뛰어(1초 설정이 2초마다) 화면 링은 계속 도는데 사용자에게 알리지 않는다. 로그(`photo_interval_skipped_turns`)만 넣었다. (1) 화면에 알릴지 (2) 간격을 자동으로 늘릴지 (3) 그대로 둘지 결정 필요(UIMIN1017A상 구현 안 함).
- RELREVIEW1124 Release 빌드 설정: Release 구성에 `SWIFT_OPTIMIZATION_LEVEL`·`DEBUG_INFORMATION_FORMAT`이 없어 기본값(`-O`/`dwarf-with-dsym`)에 의존한다(`project.pbxproj` 모든 Release 블록). 앱·확장에 명시할지 결정 필요.
- RAWSTACK1122: (1) 스택 모드를 사용자에게 고르게 할지(지금은 런치 인자뿐, UIMIN1017A상 제안만: Natural 옆 Off / 3 frames / HDR 3). (2) 스택이면 Apple 엔진을 골랐어도 자체 엔진으로 현상한다 — 유지할지. (3) 저장하는 DNG는 기준 프레임 1장뿐이다. 3장 모두 남길지. (4) Debug 빌드 타임아웃(30초)을 스택일 때 늘릴지. (5) 레시피를 결과 파일 Exif에 넣는 방식 대 Photos `.adjustmentData`·한 자산 묶음(NATRAW1121 결정 2와 함께).
- LOGFILM1122: (1) Apple Log 켜기와 원본/굽기 선택을 어디에 둘지(지금은 런치 인자뿐). (2) Log 원본 모니터링은 VIDLIVE1112("룩은 저장되는 곳에서만 보인다")의 예외다 — 유지할지. (3) Log 굽기를 라이브(4:2:2 그레이딩 추가)로 할지 촬영 뒤 변환으로 할지. (4) 구운 파일의 색역: Rec.709 / Display P3 / Rec.2020 SDR.
- BAYERZERO1121: (1) 새 엔진을 사용자에게 고르게 할지(지금은 런치 인자뿐, UIMIN1017A상 제안만). (2) 노이즈 제거·렌즈 음영 보정을 엔진에 넣을지, 넣기 전까지 기본을 Apple로 둘지. (3) 48MP는 타일 단위 처리로 바꿀지.
- NATRAW1121: (1) 하이라이트가 아직 표준보다 조금 밝다(4.1% 대 0.9%). 부스트를 0.5에서 더 낮출지. (2) DNG를 지금은 별도 Photos 자산으로 저장한다. 한 자산의 보조 리소스(`.alternatePhoto`)로 묶으려면 저장 저널을 고쳐야 한다. (3) Bayer RAW가 없는 렌즈에서 광각으로 자동 전환할지(지금은 표준으로 찍고 알림). (4) 휘도 NR 0~0.2 사용자 조절 UI(코드는 범위만 지원).

## 6. 출시·손 작업

- [ ] 상품 등록(PAY1120 선행): ASC 앱 내 구입 `com.taption.shotguide.unlock`(비소모성, 참고 가격 $9.99 평생 해제) 등록 [손]. 유료 앱 계약·세금·은행 상태 확인 [손](SUBMIT1115: 11/16 미국 $9.99로 변경, 한국 17,000원·일본 1,500엔·영국 £9.99 자동 환산).
- [ ] 1.0.3 심사: 11/16에 빌드 131을 연결하고 심사 메모를 131로 바꿈(상태 PREPARE_FOR_SUBMISSION). 새 빌드(현재 144)로 바꿀 때 연결·메모의 빌드 번호도 바꿈, 음성 따라가기(5번)·131 수정(6번) 항목 유지. BOKKI Chart 심사 진행 확인. 심사 메모는 로컬 네트워크 권한을 BOKKI Chart(미출시) 보정용으로 설명하므로 Chart가 공개되지 않으면 심사자가 확인 못 함. 음성 따라가기는 [18]에서 실제 목소리로 재확인(메인 스레드 수정 `7646956` 뒤).
- [ ] 사업자등록 [손]: 11/15 결정(유료 유지, 판매 시작 20일 안에 직접 등록, 업종·과세 유형은 세무서·세무사). EU 판매 [손]: EU 27개국 `CANNOT_SELL`(DSA 거래자 신고 없음 추정), 신고하면 주소·전화·메일이 EU 스토어에 공개.
- [ ] REVIEW1111: HUD 지도 타일 요청(타일 좌표·IP가 `tiles.openfreemap.org`)을 ASC 개인정보 답변에 입력 [손]. ASC 영어·한국어 스크린샷 순서·문구, 8개 언어 설명 번역(원어민 검수 없음) [손]. 방침에 AirPods WAV·화면 녹화 반영·시행일 갱신(`docs/app-support-privacy.md`), 게시본에 옛 이름·심박수 문구 잔존 확인, WAV 보존 정책·LUT 가져오기 크기 상한. 블루투스 UID 평문 저장·확장 타깃 개인정보 매니페스트 미감사.
- [ ] 홈페이지(`bokkiyaw-site`, 별도 저장소): "Not yet on the App Store · In internal testing"·처리방침 "not yet available"·가격 문구를 출시에 맞게, 처리방침에 AirPods 녹음·화면 녹화 추가. CAM 문구·방침은 `b2145db`로 preview 배포(preview.bokkiyaw.pages.dev), 실제 배포는 대표 승인 뒤, 승인되면 Available on the App Store와 링크로 표기.

## 7. 불확실 (재현·확인 먼저)

- 0.5x 보정 끔 "셔터가 안 눌림": [11] Photo 0.5x·Multi Photo 재현 안 됨(옛·새 방식 3회 정상, 사용자도 상황 기억 못 함). 다시 보이면 About 버전과 시각을 남김(0.5x 영상·메뉴에서 끈 직후·Dual Aspect·Multi Camera 미확인). 독립 프로브 `DistortionVariantProbeSession`의 "Cannot Record"는 오류 코드를 버려 원인 불명. [11] GDC 켬/끔 4장 프로브는 네 변형 화각이 모두 105.2로 같아 차이가 값으로 안 보임(이전 실행은 켬 106.3·끔 107.8) 원인 미확인.
- REVIEW1116 `MultiCamRotationTests.testMCROTA1009ActualCaptureKeepsItsRasterIndependentOfPreview` 간헐 실패 [11](11/16 한 번, 다음 테이크가 첫 프레임 못 받음, 단독 4/4·전체 881/881 통과로 재현 안 됨).
- CODEREV1107: G1-7·G1-8 사진 PiP 화면 캡처 idle/blank·cadence 검사가 정적 장면을 실패시키는지(`screen_capture_invalid_frame`·`screen_capture_cadence_mismatch`) [18] / G2-24 9:16 사진 크롭 세로·가로 반전(세로로 16:9·9:16 찍어 픽셀 크기·EXIF 방향) / G2-40 멀티캠 화면 녹화 중 제어 센터로 시스템 녹화를 끊은 뒤 다음 시작이 막히는지 / G3-12 성능 프로브 2회 이상 시 `processing_job_id`가 다른지 / G5-3 멀티캠 렌즈 전환 반복 `stopRunning`/`queue.sync` 지연 / G5-4 독립 HDR→공유 SDR 전환 뒤 `multicam_video_output_pixel_format`과 실제 버퍼 비교.
- 오래된 기기 확인 후보(근거 `ver/`·`git show 1903d9a`): GPS 반올림 수정 [18], 24MP+LUT 경로 [18], Multi Camera HUD role 프로브 정지 [11], 4K120 긴 테이크·발열, Creator 4K60 cadence, 저장 계약(AVC 원본·DualAspect 606×1080·MultiPhoto 순차), [18] 밤샘 때 건너뛴 Speaker/Split·Portrait·MultiPhoto·Video 30회·조합 6개, 스모크 녹화 `CancellationError`, 손 회전 Auto/0°·인물 실루엣·HUD/PIP 저장 배치 [손], 무음 셔터 청취·GPS 이동·continued task 만료·재개, QR→브라우저·조리개 간격·Cinematic 앨범, LAT6025 재측정·60fps+Action.
- 알려진 버그(재현 전): 액션 1920x1440 HEVC 없어 녹화 실패(결정은 5절), 멀티포토 해상도 선택 무시·인물 회전 시 프리뷰 깨짐, 연사 경로가 UI에서 안 닿음·연사 지연, 큐 대기 중 발열 해제 시 재개 없음·사진 커밋 Task에 백그라운드 task 없음(EDGE1101), PRVCRS1003 간헐 실패, 프로브 `Missing or reused Photos assets`·원본 role 검사 실패, `audio 1 sample PTS` readback 실패 1회, 디노이즈 사본 8비트 읽기·비트레이트 키 없음, 멀티캠 런타임 오류 -11800/-16401 수정 경로 미실행, AirPods 위젯 "신호 대기", [11] 명시 4K+4K 4/10·4K+FHD 17/20. 근거는 `git show 1903d9a:test.md`, `5a5ab11`.
- 검토하지 못한 범위: 2026-09-29·10-16 audit·10-19 리뷰 후보 미재검증(`git show 1903d9a:docs/review-2026-10-19/photo-deferred.md`). REVIEW1111 미검토: `BackgroundCompositionCoordinator.swift`, `DeferredPhotoProcessing` 뒷부분, `CameraControlsView`·`OverlayGridEditorView`(패턴 검색만), `SensorEngine/`, `MultiPhotoModeKit/`, Multi Photo 미리보기 순환부, `PiPScreenCaptureFallback.swift`. AUDIT1113 미점검: 작은 화면·글자 확대, 4~6 GB 기종 메모리, 2.5·3·5배 망원 기종, iPad 호환 모드, 탭 초점 좌표 변환, 격자·수평계 회전, 모드 상태·해상도·fps·HDR·손떨림 조합, 발열·저전력 종료, Metal·Core Image 렌더러. PAIDQA1120: Portrait·Cinematic·Creator 고유 경로·사진 LUT·Light·연사는 깊이 못 봄, "Processed only" 정지 후 그레이딩 반복 실패 시 원본 저장 확인, 연사(버튼에서 닿는 경로 없음).

## 8. 휴면 기능: Merge (MERGEOFF1120)

- 상태: Multi Photo "Merge"(Wide+Ultra Wide를 이어 붙인 큰 사진 한 장, WIDEBIG1112·MERGE*·MERGEADJ·MERGEZOOM·MERGEAUTO·MERGEPREV·MERGESYNC·DISTTABLE1112·DEVCAL1113 등)는 11/20 사용자 결정(한 번에 찍히는 기능만 유지)으로 메뉴에서 숨김. `MultiPhotoMergeMode.isOffered = false`이면 저장값·런치 인자도 무시하고 항상 off. 코드·Adjust·미리보기 정렬 파일은 그대로 있고 스위치를 `true`로 바꾸면 되살아남. [11][18]에서 Multi Photo 한 번 촬영 시 렌즈별 사진 3장 저장·합성본 없음 확인. 근거(PHOTORES1119): 광각+초광각 동시 촬영은 두 기종 모두 최대 12MP, [18] 단독 렌즈만 48MP.
- 되살릴 때 남은 일: 이음새(깊이 차이), Adjust 세분화·버튼 44pt, 목표 원 캘리브레이션, 0.5x 보정 끔 연동, 미해결 실기기 확인([18] 배율·MERGEBLK1119, 초광각 검은 바깥은 렌더 메모리 예산 수정 후 [11]만 확인), 렌즈 시차(MERGESYNC1113) 등. 이 앱의 휴면 코드에 대한 기기별 확인은 목록에 두지 않음.
- 세부 기록: `git show fced24f:test.md`(이 정리 직전 전체 판, 2-1·2-4 Multi Photo·Merge 절)에 항목별 측정·로그 이름·인자(`wide_extended_composition_completed`, `merge_preview_alignment`, `wide_extended_device_check`, `-ShotGuideUITestMergeAdjustPanel`, `BOKKI_TUNE_ZOOM`, `./Scripts/tune_lens_pair_device.sh` 등)가 있다. 되살리기 전에 그 판을 읽는다. 이 정리 뒤의 판에서는 `git log -- test.md`로 찾는다.

### 4-0f. CINEMAVID1122 시네마 7종 영상 경로 (11/22)

코드: 저장 `LiveCinemaFrameRenderer`(긴 변 1440px)·`LiveLUTFrameGrader.cinema`·영상 Light 패널 Step Printing/Shutter Angle 행. 뷰파인더는 `LUTCameraPreviewView.cinemaFrame`이 별도 큐에서 같은 렌더러로 그린다(미커밋 2파일: `CameraLUTPreview`, `+ExposureAndNight`).
실기기 영상(1080p 30fps 8초, 4개 프리셋 각 1회, 시네마가 든 모든 프레임 처리·드롭 0·30fps): [18] nightStepPrinting 10.0 ms, action45BleachBypass(셔터 45°) 10.4 ms, cyberAnamorphic 10.3 ms, neoNoir 11.4 ms. [11] nightStepPrinting 26.5 ms, 셔터 180°+bleach 17.5 ms. 프로브 주의: `-ShotGuideUITestRecordingCycles 1` 필요, `-ShotGuideUITestLogTail`은 프로브를 돌리지 않음, 저장된 `camera.photo.cinema` JSON이 프리셋보다 먼저라 `-camera.photo.cinema "x"`로 무시시킴.

- [ ] [11][18] 저장된 영상의 시간축 효과를 눈으로: 움직이는 피사체에서 스텝 프린팅 잔상·셔터 앵글 블러(이번 프레임은 정지 장면이라 못 봄. 색 계열 효과가 든 프레임은 확인).
- [ ] [11][18] 뷰파인더에 시네마가 보이는지, 큐 방식 지연(몇 프레임), 녹화 중 프리뷰 부하.
- [18] 4K 30fps neoNoir 8초: 243프레임 모두 처리, 평균 11.2 ms, 드롭 0, 30.000fps(1080p와 같음). 1080p 30fps cyberAnamorphic + `-camera.preview.effectGuardThermal 2`: 10.4 ms, 드롭 0. artifact `build/validation/CINEMA4K1122/`.
- CINEMA60FPS1122(11/22): 영상 Light·시네마의 프레임률 상한을 기종 표로 옮김(`DeviceFeatures.videoEffectMaxFrameRate`: 기본 30, iPhone 14 Pro(A16) 이후 60 — 사용자 결정 11/22, 실측은 [18]뿐 → `LiveLUTPolicy.videoEffectMaxFrameRate` → `videoLightMaximumFrameRate`). 단위 테스트 `DeviceFeatureTableTests` 9/0. [18] 4K60 8초 1회씩, 키 없이 새 빌드: neoNoir 485프레임 8.7 ms 드롭 0, 룩+neoNoir 485프레임 7.0 ms `FrameWasLate` 1, 룩+Glow 487프레임 드롭 0. 키로 측정: nightStepPrinting 9.5 ms, 1080p60 cyberAnamorphic 8.7 ms, Glow 485, Starlight 486 프레임, 모두 못 그린 프레임 0·60.000fps. artifact `build/validation/CINEMA60FPS1122/`.
- [ ] [18] 60fps 영상 효과 남은 확인: 1분 이상 테이크와 발열 상태의 드롭, 저장 영상 눈 확인, 60fps 뷰파인더 부하, iPhone 14 Pro~17 계열과 18 Pro는 실측 없이 칩 등급 근거만 있음(해당 기기에서 `cinema_video_take_finished`의 `mean_ms`·`undrawn`과 드롭 확인 필요). 실시간 LUT가 30fps까지인 기종은 60fps에서 룩과 함께 켜면 효과가 빠짐. iPhone 11~14(A13~A15)는 30fps 그대로(60fps를 고르면 효과 없이 저장되고 화면 안내가 없음, 안내 방식은 결정 대기).
- [ ] 발열 가드: 위 thermal 2 테이크에서 `preview_effect_level_changed`가 한 번도 남지 않음(룩 없이 시네마만 켠 상태). 가드가 시네마 뷰파인더 경로에 닿는지, 로그가 룩 그레이더에서만 남는지 코드 확인 필요. [11] 4K 시네마 시간 미측정.
- [ ] 사진 7종 저장 결과·패널 조작을 기기에서. 33 ms를 못 맞출 때 단계적 감소는 미구현.
