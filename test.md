# 남은 작업·실기기 테스트 (2026-12-02 기준)

남은 작업, 실기기 검증, 결정 대기, 테스트 현황은 이 파일 한 곳에만 둡니다(DOCTEST1118). 끝나고 검증된 항목은 지우고 이력은 git으로 봅니다(`git log -- test.md`, 11/30 정리 전 전체 판은 `git show bab3e79:test.md`).

## 0. 사용법·표기

- 기기: [11] iPhone 11 Pro(`00008030-001628201AD2802E`), [18] iPhone 18 Pro Max(`00008160-000E195A1140000A`), [손] 대표님 직접 조작 필요. 라벨 없으면 둘 다. 줄 앞 ID는 출처 작업·리뷰, `(확인 필요)`는 끝났는지 확정 못 한 항목.
- 소스 줄 번호는 낡았으니 함수·타입 이름으로 찾습니다. 옛 근거: `357e420`(옛 `docs/backlog.md`+test.md), `1903d9a`(11/2 이전), `5a5ab11`(11/12까지), `26a3176`(11/12~17 측정), `e3ea6e4`(11/16에 지운 리뷰·점검·결정 문서), `fced24f`(Merge 세부), `bab3e79`(11/30 정리 전 test.md: 11/22~11/29 수정별 상세 측정 기록).
- 줄임말: `dv`=`docs/development-validation.md`, `ver/`=`docs/verification/`. 실기기 실행은 `/tmp/bokki-device-<UDID>.lock`(mkdir) 잠금, 임시 파일은 `/Volumes/BOKKICamWork/tmp/<요청ID>/`(이미지 `/Volumes/외장형HDD/dev-scratch/BOKKI-Cam/BOKKICamWork.sparseimage`). 저장소의 `build`는 외장 `/Volumes/외장형HDD/dev-scratch/BOKKI-Cam/build`를 가리키는 링크라 외장 디스크가 없으면 검증 결과를 읽거나 쓸 수 없습니다.
- 기기 공통: 실행은 `xcrun devicectl device process launch`(DEVCTL1030), 결과는 `devicectl device copy from`, 긴 로그는 `-ShotGuideUITestLogTail`, 화면은 `devicectl device capture screenshot`. 코드·단위 테스트까지만 끝난 실패 경로는 실패를 일부러 만들어야 확인됩니다.

## 1. 현재 상태·테스트 현황 (2026-12-02)

- main = `origin/main`(12/2 `b383497`, 앱 빌드 번호 159). 157 뒤에 들어간 것: LUTSOKCHO1130, SPEED11130, REVIEW1130, CHARTLINK1130(PR #4), REMAIN1201 진단, DESIGNDJI1130, ENGFILTER1202. 남은 worktree `/Volumes/BOKKICamWork/tmp/LUTBUSAN1130/wt`에는 커밋 안 된 변경 12파일이 있음(다른 세션 작업, 건드리지 않음, 쓸지 확인 필요).
- CHARTLINK1130(11/30, BOKKI Chart 연동): 규격 문서 `33da5ad`(CALIB1102 LUT별 검증·준비 단계, CALIB1101 재촬영 기준 6 %·노출 변경 시 중단) main에 push. QR 토큰을 초대에 실어 보내기·버전 확인 순서·초대 실패 재시도·새 QR 안내는 PR #4로 main에 병합됨(`378a337`). 12/1 호스트 CameraQualityKit 171개 실패 0(`CameraCalibrationTests` 포함), 실기기(iPhone+Chart iPad) 미확인. BOKKI Chart 쪽은 Chart main에 반영(`a99a2da`까지, Mac 빌드 미확인).
- 판매(RELPAID1128, `ceea514`): 유료 다운로드 US$4.99, 체험·인앱 구입·구매 화면 없음. ASC 가격·175개 지역·18개 언어 문구·앱 개인정보 답변 게시.
- 심사: 1.0.3 **빌드 156** 11/29 13:33 KST 제출(submission `240773d6-ba1e-44f4-a9a7-e0a2a5345681`, 버전 `1b13ffbd-7e29-4a09-a338-6057e63c680b`), 마지막 확인 12/2 22:07 KST `WAITING_FOR_REVIEW`(연결 빌드 156), 승인되면 자동 출시. 1.0.4 버전은 1.0.3 심사 중이라 만들 수 없음(12/2 시도 409). 확인 명령은 `docs/testflight-automation.md` "심사 제출".
- TestFlight 최신 **빌드 159**(`2348191`, 12/2, 158 + ENGFILTER1202 병합, build id `ed81c42d-ebe5-4621-abf3-4a2efb5bf36c`, `VALID`, BOKKI CAM Internal 포함, 영수증 `build/validation/TF159/verification.json`). 설치본 기기 확인 안 함, 테스터 화면 노출 미확인. 심사 연결은 156 그대로. ENGFILTER1202 병합 뒤 BOKKI Filter Debug 빌드 성공(`build/validation/TF159/filter-build.log`, Filter 미커밋 변경 포함 상태).
- 단위 테스트(`Scripts/run_device_unit_tests.sh <UDID>`, 폰을 쓰는 중이면 카메라 테스트가 실패): 11/30 SPEED11130 [11] 988개 944 통과·42 건너뜀·2 실패(`MultiCamRotationTests` 7절 첫 녹화 실패, `RideHUDLayoutTests` 지도 축척 간헐; 둘 다 바뀐 코드 밖, 재실행 안 함; `build/validation/SPEED11130/`). 11/29 MIC1129 [18] 982개 건너뜀 36·실패 0(`MIC1129/applied/unit18b`). 12/1 REVIEW1130 [11] 992개 949 통과·42 건너뜀·1 실패(`MultiCamRotationTests`, 7절), [18] origin/main `1b94e04` 992개 955 통과·37 건너뜀·실패 0(`build/validation/REVIEW1130/unit11.log`·`unit18.log`, LUTSOKCHO1130 포함).
- 12/2 ENGFILTER1202(main 병합 `2348191`, 아래는 병합 전 브랜치 결과, 병합 뒤는 VERIFY159): 호스트 CameraLUTKit 314개 실패 0(건너뜀 24)+3/0+Swift Testing 7, CameraQualityKit 171/0(건너뜀 5)+19, [18] `PhotoLightEffectTests` 12/0.
- 12/2 VERIFY159(main `51351c4`, 빌드 159와 앱 코드 같은 Debug, `build/validation/VERIFY159/`): [18] 993개 957 통과·36 건너뜀·실패 0. [11] 993개 950 통과·41 건너뜀·2 실패(7절). 촬영·저장(`IP11NIGHT1101/VERIFY159-ip11`·`-ip18`): [11] 7개 중 6개 completed, Video 실패 / [18] Video·Multi Camera·Dual Aspect·Portrait completed, Creator 실패, Photo `photo_dimensions_mismatch`(4-R PHOTO48FIRST1126), Multi Photo는 사용자 지시로 중단. 화면 [11] 메인·라이드 HUD·White Balance 정상 표시(뷰파인더는 거의 검정). 호스트 패키지 7개 모두 실패 0. TestFlight 설치본은 두 기기에 없음(둘 다 개발용 159).
- 12/2 DESIGN1202 [18] main `d40fcef`(DESIGNDJI1130 포함) 992개 956 통과·36 건너뜀·실패 0(`build/validation/DESIGN1202/unit18-full.log`).
- 호스트 12/1 REMAIN1201(`build/validation/REMAIN1201/host-*.log`): CameraContracts 141/0+45, CameraQualityKit 171/0(건너뜀 5)+19, ShotGuideCameraKit 188 중 실패 1(`TimeLapseMovieFragmentsTests.testAUDIT1113AbandonedTimeLapsePlaysUpToItsLastFragment` 3.33 s < 3.53 s, 기기 프로브 3개와 동시 실행 중, 단독 3회 재실행 2 통과·1 실패(11 s 걸린 회차), 3-9). ShotGuideCameraKit 호스트 빌드는 인덱스 저장을 켜면 37 GB를 써서 `--disable-index-store`로 7 GB.
- 호스트: 12/1 CameraLUTKit 310개 실패 0(건너뜀 23)+3/0(LUTSOKCHO1130 리뷰 수정 뒤), CameraQualityKit 테스트 포함 빌드 성공, 앱 서명 없는 빌드 성공. 11/23 ShotGuideCameraKit 실패 0, CameraContracts 156/0+42, CameraOverlayKit 19/0+47, CameraQualityKit 164/0(건너뜀 5).
- 메뉴 스윕(`Scripts/menu_sweep_ip11.sh`): 11/28 [11] 17개 시나리오·552개·가려짐 0·무반응 0(`MENUSWEEP1121/20261128T203139/`, 스윕 시작이 실행 45분 뒤라 스크립트 시간 초과, 지연 원인 미확인). [18] 11/26 544개·가려짐 0.
- 모드별 촬영·저장(11/28 RELPAID1128 Debug): [11]·[18] Video·Multi Camera·Dual Aspect·Creator·Photo·Portrait·Multi Photo `completed`·사진 앱 저장(`IP11NIGHT1101/RELPAID1128-ip11`·`-ip18`). [18] Photo 장시간 프로브만 `photo_dimensions_mismatch`(4-R PHOTO48FIRST1126).
- SPEED11130 [11] Release 전후(표본 1개씩): 1080p berlin 영상 정지→보관함 1,244→553 ms, 사진 셔터→보관함 3.9~4.2 s 변화 없음, 메타데이터 재인코딩 4→0건(`IP11NIGHT1101/SPEED11130-{base,after}-ip11*`). 리뷰 원문·보류 목록 `build/validation/SPEED11130/HANDOVER.md`.
- UI 테스트(`ShotGuideUITests`)는 안 돌림(DEVCTL1030). PostHog: Debug 수신 확인(`-ShotGuideDebugDiagnosticsSelfTest <tag>`), Release(`production`) 수신 미확인.

## 2. 다음 프롬프트 (Next prompt)

새 Claude Code 세션에 그대로 붙여 넣습니다.

```text
BOKKI CAM(ShotGuide, iOS 26 유료 카메라 앱, 번들 com.taption.shotguide, 저장소 /Users/u_mo_c/Documents/BOKKI Cam, main) 작업을 이어 간다. 한국어로 답한다. AGENTS.md → 루트 test.md 순서로 읽고, 주제 문서는 docs/README.md 표에서 고른다. temp.md는 요청 ID 목록일 뿐 남은 일은 모두 test.md에 있다.

현재 상태(2026-12-02): main = origin/main(git log -1로 확인). 1.0.3 빌드 156 심사 제출(11/29), 12/2 22:07 KST까지 WAITING_FOR_REVIEW, 승인되면 자동 출시. TestFlight 최신 159(`2348191`, 12/2): LUTSOKCHO1130·SPEED11130·REVIEW1130·CHARTLINK1130·DESIGNDJI1130·ENGFILTER1202 포함, 설치본 기기 확인 안 함. 1.0.4 버전 레코드는 1.0.3 심사 중이라 ASC가 거부(409 "cannot create a new version of the App in the current state") — 1.0.3이 승인·출시되거나 거절된 뒤 만들고, 그때 `MARKETING_VERSION` 1.0.4 빌드가 따로 필요(1.0.3 빌드는 1.0.4에 연결 불가).
마지막 테스트: [11] 12/1 REVIEW1130 992개 1 실패(7절 Multi Camera 첫 녹화). [18] 12/2 `d40fcef` 992개 실패 0. [11] 12/2 VERIFY159 993개 2 실패(7절), [18] 993개 실패 0, 호스트 패키지 7개 실패 0. 호스트 CameraLUTKit 12/2 314개 실패 0(건너뜀 24), ShotGuideCameraKit 12/1 188개 중 1 실패(타임랩스 간헐, 3-9).

우선순위(test.md 2-1 표):
(1) 심사 상태 확인. 거절이면 사유를 그대로 보고하고 대응안을 객관식으로 묻는다. 승인·출시되면 홈페이지 App Store 링크와 6절 [손] 항목을 알린다.
(2) TestFlight 159 설치본 확인(4-8), VERIFY159 실패 2건과 HUDTEST1203 [18] 확인(7절), ENGFILTER1202(3-1)·LUTSOKCHO1130(4-R) 기기 확인.
(3) SPEED11130 남은 확인(3-5)과 MIC1129 남은 확인(7절).
(4) PHOTO48FIRST1126 24 MP 첫 장 12 MP 원인(4-R, 진단 필드 커밋됨, 다시 나오면 판정).
(5) A14 CHARTLINK1130 ①(PR #4는 병합됨, iPhone+Chart iPad 실기기 확인).
(6) 2-1 표의 나머지. [손] 작업은 대신하지 말고 상태만 묻는다. 5절 결정 대기는 내가 정할 때까지 구현하지 않는다.

지킬 것: 심사 취소·재제출·연결 빌드 교체·ASC 답변 변경, 커밋·push·브랜치·TestFlight는 내가 말할 때만. UIMIN1017A(요청 없이 메뉴·설정·컨트롤 추가 금지), 앱 UI 문구는 영어만, LUT 이름은 도시(중국 도시 제외). 실기기는 xcrun devicectl로 직접 실행(DEVCTL1030), 잠금 /tmp/bokki-device-<UDID>.lock은 mkdir로 잡고 남의 잠금은 지우지 않는다, 시험 전 남은 ShotGuide 프로세스를 정리한다. 임시 파일은 /Volumes/BOKKICamWork/tmp/<요청ID>/ 아래, 끝나면 그 폴더만 삭제. build/install만으로 기기 기능을 통과시키지 않는다. 엔진(Packages/CameraLUTKit) 공개 API를 바꾸면 BOKKI Filter 빌드도 확인한다(Filter 파일은 고치지 않는다).

끝낼 때: 확인된 항목은 test.md에서 지우고 남은 것만 갱신한다(docs-update 스킬). 완료 보고는 결론 먼저, 실행 명령, artifact 경로, 통과/실패/건너뜀 수, 확인하지 못한 범위.
```

## 2-1. 액션 아이템 (우선순위 순, 11/30 정리)

끝나면 이 표와 해당 절에서 함께 지운다.

| # | 할 일 | 누가·어디 | 절 |
|---|---|---|---|
| A1 | 1.0.3 심사 결과 확인·대응, 출시 뒤 홈페이지 App Store 링크 | 대기·[손] | 6 |
| A2 | LUTSOKCHO1130 기기 확인(뷰파인더 프레임률·발열, 역광 인물 경계, [11] 24·48 MP 저장, [18] 둘째 장 저장 실패 재확인, 영상에서 빠지는지), ENGFILTER1202 기기 측정·영상 눈 확인 | [11][18] | 4-R, 3-1 |
| A3 | SPEED11130·REVIEW1130 남은 기기 확인, 타임랩스 호스트 테스트 간헐 실패(3-9), 결정 2건(LUT 저장 형식 하위 호환, K3) | [11]·호스트·결정 | 3-5, 5 |
| A4 | MIC1129 남은 확인: [18] 4K·긴 녹화, 저장본 재생·소리, 설정 전환 지연 원인 | [18][손] | 7 |
| A5 | PHOTO48FIRST1126 24 MP 첫 장 12 MP 원인·수정, LIGHTPREV1127 남은 확인 | [18] | 4-R |
| A6 | 스토어 등록 화면(18개 언어 문구·스크린샷 6장·미리보기 영상) 사람 눈 확인. 합성 `Scripts/store_shots_cam.py`, 업로드 `Scripts/testflight/screenshots_upload.py`·`preview_upload.py`, 소스 `/Volumes/BOKKICamWork/tmp/STORESHOT1124/` | [손] | 6 |
| A7 | 손 확인 묶음: Portrait 심도 슬라이더 빠르게 끌기, AirPods 녹음 중 일시정지·재개·정지, 인터벌 링 회전·00시 촬영·Enter 버튼, Portrait 연속 촬영 때 조절 화면 흐름 | [손][11] | 4-R |
| A8 | Multi Camera: 늦은 시작 복구(멈춤 재현 방법 필요), Speaker·Split 프롬프터 후 레이아웃 유지, 4초 시작 제한 | [11][18] | 4-R |
| A9 | Multi Photo+Cinema 실제 12 MP 촬영본 눈 확인, 저장 실패 경로(writer 실패 부분 저장, 처리 포기 원본 게시, 은퇴 표식), Apple Feedback 제출 | [11][손] | 4-R |
| A10 | [18] 시네마 4K 테이크·24·48 MP 시네마 사진 눈 확인, 음성 따라가기 실제 목소리 | [18][손] | 4-R |
| A11 | 1.0.4: 사진 셔터 길게 누르기를 연사로, 영상 HDR 실제 저장 | 코드 | 3-0 |
| A12 | BOKKI Filter 채팅에 넘길 것 | Filter 채팅 | 3-1 |
| A13 | 5절 결정 대기 | 사용자 결정 | 5 |
| A14 | CHARTLINK1130 BOKKI Chart 연동(11/30 대표님 결정, 순서대로): ① PR #4(병합됨 `378a337`, 호스트 테스트 통과) 실기기(iPhone+Chart iPad: QR 연결, 다른 토큰 거절, 끊긴 뒤 새 QR 안내) ② 보정·레시피 측정의 "Colour list" 단계를 Chart `describe`로(화면 변경 없음, 옛 Chart는 지금 방식) ③ 영상 프레임 추출 측정. QR 확인 창·차트 선택 메뉴는 넣지 않음(11/30 결정) | [11][18]+Chart iPad | 3-4, 3-10 |

## 3. 해야 할 일 — 코드

### 3-0. 1.0.4 (출시 뒤, 결정됨)
- [ ] A15 사진 모드 셔터 길게 누르기를 연사로(11/28 결정): `captureBurst(count:)` 호출자 없음, 지금 길게 누르기는 Quick Take(`CameraControlsView+ModePickerAndPanels.swift`). 사진 모드 Quick Take 제거.
- [ ] [18] 영상 HDR 실제 저장(11/29 결정): HDR 녹화 파일이 Rec.709(11/28 `NEXT1128B-ip18`, 4K30 4:3 HEVC·ProRes). 로그는 `hdr_requested true`·`hdr_active true`인데 고른 포맷 색공간이 sRGB(0)뿐. `isVideoHDRSupported` 포맷을 고를 때 HLG 지원을 안 보는 것으로 추정(미확인, 4K30 4:3만 확인). ProRes+HDR 파일의 실제 HDR 메타데이터 유지 여부(RELFIX1122)도 함께.

### 3-1. BOKKI Filter 연동 (Filter 채팅에서 처리, 이 채팅은 엔진 쪽만)
- [ ] Filter에 알릴 것: `BOKKIFilterTests/VideoPreviewTests.swift`가 옛 LUT id `shotguide-hong_kong_street`를 찾음(새 id `shotguide-tokyo_street`, CAM은 `CameraLUTPresets.currentIdentifier`의 `renamed`로 이어 줌). `RawDevelopRecipe` 읽기·쓰기, `RawDevelopHandover.kind`로 DNG와 결과 구분, `stackBayerBurst` 연결은 Filter에 아직 없음(11/30 Filter 코드 검색). `RawDevelopEngine`·`toneCurve`·`CameraLightStreak`·`CameraStarlight`는 Filter가 이미 씀.
- [ ] LIGHT1120: 앱 영상 Metal 경로가 `tint`·`hue`를 그리지만 앱은 필드를 노출하지 않음, 기기 영상 육안 미확인, 실제 사진 튜닝·48MP 실측 없음. ENGFILTER1202(12/2): 영상 셰이더가 색 섞기를 감마 값에서 해서 사진과 달랐음(tint 0.6에서 파랑 대비 빨강 0.27 vs 사진 0.59) → 선형 빛에서 섞도록 고침, 사진·영상 색 방향 차이 0.054 이하(`testVideoTrailColourMatchesThePhotoTrailForTintAndHue`, [18] `PhotoLightEffectTests` 12/0). 녹화 영상 육안은 미확인.
- [ ] ENGFILTER1202(12/2, main 병합 `2348191`) Filter에 알릴 것: 렌즈 플레어는 `CameraLensFlare.light(in:canvas:)`로 빛을 한 번 읽고 `apply(to:canvas:light:)`에 넘기면 슬라이더 한 칸에서 GPU 대기 두 번이 빠짐(같은 사진·같은 `center`일 때 결과 동일, Mac 1440×1920 34.6→21.8 ms). Filter `LightPlacement.swift`의 손으로 둔 플레어도 `light:`를 넘기면 한 번 빠짐. 보케는 Filter 변경 없이 빨라짐(256탭 두 커널을 퍼짐 24 px 이상이면 반 크기에서, 모양 밖 탭 생략: 커널 시간 공 22.8→9.4 ms, 배경 흐림 12.3→4.4 ms; 전체 크기와 차이 평균 0.06 % 이하, 4×4 칸 최대 2.7 %). `CameraLUTRenderer.prepare` 65³ 첫 준비 8.1→2.8 ms(값→바이트 12.9→0.26 ms). 실기기 측정 없음. 병합 뒤 Filter Debug 빌드는 성공(실행·테스트 안 함). 기록 `build/validation/ENGFILTER1202/`.

### 3-2. 저장·유실
- [ ] 영상 저장 검증은 파일 범위까지만 확인, 비트 손상은 못 잡음(`MediaTrackReadback.swift` `sampleTableTimeline`). 고도가 정수 m로 저장돼도 통과(`EncodedPhotoMetadataWriter.swift` `gpsCoordinateTolerance`).
- [ ] REVIEW1117 의심(미확인): RAW+지역 LUT+Processed only `.blocked` 영구 미저장 / 단일 Horizon 수평본 이동 실패 시 look 손실 / enqueue 뒤 미리보기 복원 오류가 "녹화 실패"로 표시(`RecordingSession.swift`) / 정지 처리 중 모드 전환 시 aperture 등을 현재 값으로 읽음 / `publishOriginalIfRetriesExhausted`가 `.originalAndProcessed`로 강제 / 사진 접근 limited일 때 삭제 판정 오판.
- [ ] REVIEW1111 촬영 유실: Multi Camera 한쪽 파일이 없으면 "실패" 알림(남은 쪽은 다음 실행에 거둠), 부분 결과 알림(2초)이 곧 이은 "saved"에 덮임, 무응답 사진 delegate가 Multi Photo를 막음(`MultiPhotoCaptureService.swift`).
- [ ] PAIDQA1120 A3 후속: 30초 시간 초과 뒤 도착한 사진은 저장되나 룩·크롭·스탬프·위치 없음. 처리 중 사진이 앱 이탈·그래프 교체(`reset()`)로 끊기면 룩 없는 사진만 남거나 유실 가능(`CameraCaptureService+Completion.swift`, `+PreviewAndCalibration.swift`).
- [ ] PAIDQA1120 D4: Horizon 렌더 실패·동작 센서 공백 때 보정 안 된 원본 크기 프레임이 보정본 크기 writer에 그대로 들어감(알림 없음, `HorizonLockFrameProcessor.swift`, `CameraVideoDataMultiplexer.swift`).
- [ ] AUDIT1113: "Processed" 저장 설정이면 원본이 처리 성공 전까지 보관함에 안 감(`DeferredCaptureProcessing+Stages.swift`). 저장 공간 정리가 실행마다 27개를 "삭제 대상"으로 판정하고 0바이트를 지우는 이유 미확인.
- [ ] CODEREV1107: G7-7 손상 `deferred-processing.json`이 앱 활성화마다 재예약·자동 정리 없음 / G5-16 미디어 없는 잠금 촬영 세션이 매 실행 다시 들어옴 / G5-18 nominalFrameRate 0 소스가 1 fps 파생본 / G8-8 읽을 수 없는 레거시 `staging.json`이 대기열에서 빠짐 / Dual Aspect 두 소스 내보내기 실패 시 부분 출력 폴더 잔존.
- [ ] EDGE1101: 사진 stage 실패 시 소실·pending 저널 누락 영구 잔존, Photos 거부에도 "It will retry"·영상 보류 알림 없음(`git show e3ea6e4:docs/review-2026-11-01/EDGE1101.md`).
- [ ] CINEMACOLOR1123 P3: 처리 포기 원본 게시가 플래그를 먼저 저장해 사진 앱 저장이 실패하면 수동 Retry까지 다시 안 함(`publishOriginalsIfProcessingGaveUp`), 렌더 전 실패(LUT 손상)에는 포기 게시가 안 돎, 읽을 수 없는 은퇴 표식이 무작위 jobID라 바쁜 작업 검사와 안 맞음·영상 은퇴 표식 쓰기 실패 시 중복 가능(RELREVIEW1124 영역2).
- [ ] 저장 큐(iPhone 14 제보): 멈춤 없는 경우의 재시작(발열 critical, 메모리 critical, 앱 이탈, 프리셋 대체 경로).
- [ ] REVIEW1111: Horizon·공유 writer 정지에서 파일을 닫은 뒤 throw하는 경로가 임시 폴더에 파일을 남기는지(`HorizonLockRecorder.swift`, 불확실).

### 3-3. 오디오
- [ ] REVIEW1111 AirPods(`AirPodsTrackRecorder.swift` 등): 경로 변경 뒤 엔진 재시작 1회 실패 시 끝까지 무음, `openTracks` 잠금 없는 두 스레드 접근·`installTap` ObjC 예외 미처리, 3채널 입력의 "AirPods 양쪽 채널" 변환 미동작(`AudioChannelRemap.swift`), 촬영 중 오디오 형식 변경이 Horizon writer 실패(`HorizonLockRecorder.swift`). 정지·일시정지·재개는 RELREVIEW1123에서 메인 밖으로 옮김(기기 확인은 A7).
- [ ] CODEREV1107 G8-4: AirPods 탭 콜백이 writeLock을 잡은 채 약 1초마다 저널 JSON 인코딩·원자 교체.

### 3-4. 화질·색·LUT
- [ ] COLORREF1118: 입력 보정이 룩 기준이라 Multi Photo 초광각·망원에도 광각 매트릭스(렌즈별 보정 미구현). REVIEW1116: 손상·누락 기본 LUT 큐브를 `lastSkippedCubes`에만 남기고 앱(`CameraLUTLibrary.swift`)이 진단으로 안 알림. REVIEW1117: SDR P3 sRGB 밖 색 보존(`72532cd`)으로 SDR P3 스냅샷 기대값이 달라질 수 있음.
- [ ] REVIEW1111(`CameraLUTPreview.swift` 등): Custom·가져온 LUT 편집 시 뷰파인더가 이전 bake를 그림(저장본 정상) / 히스토그램·파형·벡터스코프가 10비트를 8비트로 읽음(`CameraAnalysisPreview.swift`) / 재인코딩 경로가 Display P3를 sRGB로 자르고 Multi Photo 축소 저장이 HDR gain map·P3를 버림 / 배경 LUT 사진이 EXIF를 잃음(`CinematicBackgroundLUTRenderer.swift`) / 세로 Multi Photo 합성이 가로 캔버스 / 노이즈 제거 영상은 0초부터·오디오는 원본 시각(`CameraDenoisedVideoProcessor.swift`) / 발열·메모리 critical 해상도 축소가 좌하단 1/4 자르기(`DualCaptureRecordingCoordinator.swift`) / 간격 촬영 풀 복사가 attachment를 안 옮김.
- [ ] CODEREV1107: G2-23 Portrait 1:1·16:9가 깊이·매트를 4:3 기하로 늘려 경계가 어긋남 / G5-5 고정 조리개 포맷에서 이전 custom 노출이 auto로 안 돌아감 / G8-6 LUT 없이 소프트웨어 조리개만 켜고 1:1·수평 보정이면 크롭·레벨링 전 원본에 블러.
- [ ] CHARTLINK1130 영상 색 측정(11/30 결정: 영상 프레임 추출, A14 ③): 녹화 중 링크로 단색·격자를 차례로 띄우고 `shown`~`captured` 구간 가운데 프레임을 `AVAssetImageGenerator`(허용 오차 0)로 뽑아 `CameraCalibrationAnalysis`로 측정, 결과 `video_p3`(룩·코덱·HDR/Log별). 위험: 10비트·HLG·Log·색공간, 프레임 시각. 한 타깃 15초 미만이면 Chart 경고 없음(Chart 대기 45초). 같은 줄의 남은 것: 10비트 사후 처리 비트레이트가 원본의 71%(8.7→6.2 Mbps) 원인 미상. LUT가 저장본에서 센서 직후가 아님·스코프 pre-LUT·HDR 값 클램프(`git show 1903d9a:test.md`, 확인 필요).

### 3-5. 성능 (iPhone 11 측정과 함께)
- [ ] SPEED11130 남은 것(`build/validation/SPEED11130/HANDOVER.md`·`review/perf-hotspots.md`): (1) [11] S4 앨범 버튼 썸네일 방향·표시 눈 확인, K1 Dual Aspect 시작 시간 회귀, K4 Multi Camera 세그먼트 교체 중 녹음, 미리보기·시작 시간(`Scripts/lite_w0_measure.py`, 발열로 중단), S4~K4 포함 빌드의 사진 저장 시간. (2) 측정 프로브 문제(수정 전에도 있음): `-ShotGuideUITestLUTShots` 6장 중 4번째에서 `PHPhotosErrorDomain -1`, ModeBenchmark `CancellationError`. (3)·(4)는 REVIEW1130에서 고침. (5) 보류: R2~R4, K3(Multi Camera 프레임 드롭 허용오차 — 바꾸면 저장 프레임 수가 달라져 실기기 비교 뒤 결정), CAP-02~05(앱 파일), LK-01·02, TS-01~06, 시작 단축 후보, S5와 같은 옛 스냅샷 전체 쓰기가 남은 렌더 단계 checkpoint·AirPods 루프, 스크립트 기본 경로 `/private/tmp/HZBLK…`·`bokki-lens-tune`(UI-S06 나머지). (6) REVIEW1130(12/1, `1b94e04`): S5 성공 경로 3곳·S6·G8-7·CompactCubeLUT 크기 선검사·HUD 백업 제외 순서·썸네일 continuation 1회 resume·K2·K5·`CaptureClock` 비유한 값·QK-02·03·04·06·Dual Aspect 멈춤 가드·스크립트(미리보기 `--replace` 업로드 뒤 삭제, 빌드 잠금 통일, 기기 잠금 `Scripts/device_lock.sh`, 인증서 선택, `testflight_release.sh` env 우선·실패 시 readback·영수증 JSON, 일시 오류 재시도). [11] 기기 단위 992개 949 통과·42 건너뜀·실패는 `MultiCamRotationTests`(7절 REVIEW1116) 1개, [18] 992개 955 통과·37 건너뜀·실패 0, ShotGuideCameraKit 패키지 테스트는 12/1 188개 중 1 실패(3-9). S7은 버그 아님(배열 스냅샷 삭제). (7) 새 LUT 저장 형식(`packedValues`)은 빌드 ≤157이 못 읽음 — 새 빌드에서 처리 대기 테이크를 남긴 채 App Store 1.0.3으로 내려가면 재업그레이드 전까지 처리 안 됨(파일은 남음). 한 버전 동안 `values`도 함께 쓸지 결정.
- [ ] LITE1103 C4 작업 기록 큐브: SPEED11130이 저널의 33³ LUT를 LE Float32 base64(`CompactCubeLUT`)로 줄였으나 큐브 전체는 여전히 저장(이전 Berlin 약 1.7 MB, 기록 쓰는 곳 31곳). 더 줄일지·기기 기록 시간 측정(확인 필요).
- [ ] LUT: 레시피만 쓰는 LUT도 큐브 파싱·해시·저널 저장(`CameraLUTRender.swift` `prepare`) / Core Image가 프레임마다 `CIColorCubeWithColorSpace`를 새로 만듦 / LUT·강도 변경마다 안 쓰는 CPU 테이블 bake가 전 코어 / Multi Camera 실시간 LUT가 첫 프레임에서 bake / 뷰파인더 grader 재생성 때 얼굴 보정이 잠깐 빠짐. LUT 라이브러리 로드는 지금 25~41 ms.
- [ ] UI·상주: REVIEW1117 GPS HUD 텔레메트리·Multi Photo 썸네일·포커스 데이터가 `GuideEditorView+Surface.swift` 전체를 다시 그림. 센서 폴링 2 Hz·렌즈값 폴링 1초가 LUT 꺼져도·화면 비활성에도 돎, DEVCAL이 초점마다 렌즈 저장값을 다시 씀(한 실행 3번).
- [ ] Multi Camera: "HW only" 녹화가 프레임을 평면 단위로 복사(4K30 양쪽 약 0.75 GB/s 계산값, `MultiCameraRecordingFrameQueue.swift`) / 세그먼트 교체가 콜백을 최대 5초 막음(`DualCaptureRecordingCoordinator.swift`) / HUD 지도 스냅샷 시간 제한 없음(약한 통신에서 녹화 시작 지연, `RideHUDMapSnapshotProvider.swift`).
- [ ] 기타: 고른 사진을 메인에서 원본 크기 디코드, 프레임당 소액 할당·`CVMetalTextureCache` 미정리, G2-32 콜드 런치 장치 목록 비면 `Thread.sleep` 최대 1초, G3-14 `CameraDiagnostics.shared` 첫 접근 1 MB 동기 쓰기, G8-15 Horizon 원본 풀 생성 실패 시 매 프레임 재시도. `PanoramaCaptureEngine.swift`(PanoramaModeKit) 사본 약 100 MB: 파노라마는 PANDEL1001로 기능이 제거됐는데 엔진 코드는 남음(지울지는 죽은 코드 정리와 함께).
- [ ] REVIEW1117 PERF1117 미조사: `DeviceCapabilityCatalog.bundled()` 디코드, `ProductDiagnostics.start()`, 선택 큐브만 지연 로딩, 바이너리 크기, 연사 저장 직렬화 10.8 s. xctrace [11]은 "Timed out waiting for device to boot".
- [ ] UXOPT01·LITE1103 C5 콜드 스타트 [11]: 프로세스→프리뷰 1.58~2.01초(예산 1.2초), 병목은 첫 로그 이전. 오버레이·가이드 저장소 로드를 첫 프레임 뒤로. 모드 전환 목표(같은 그래프 ≤0.60s, 교차 ≤1.00s)까지: `multiPhoto→creator` 1.961s, `creator→photo` `startRunning()` 1.1~1.2초(PSTART1025V).

### 3-6. UI·접근성
- [ ] REVIEW1117 [11]: 렌즈 막대 `.disabled`를 완전히 빼면 `bottomControls`의 `View.opacity`에서 EXC_BAD_ACCESS(원인 미상, `.disabled(isRecording && 전 프리셋 잠김)`으로 우회). 접근성 identifier 없음: Codec·Audio Files·Performance Policy·Encoding Quality·Encoder Topology 메뉴, Front Screen Light 토글, `customPreviewLayoutMenu` 버튼.
- [ ] AUDIT1113: LUT 선택 화면이 기종별 fps 제한을 안 보이고 조용히 뺌(D3) / 사진 타이머 카운트다운 취소 불가 / Pro→일반 기종 복원 시 저장된 Multi Photo 모드가 "사용 불가"와 내부 토큰 노출 / 용어·철자 혼재(Multi Camera/MultiCam, Colour/Color), VoiceOver가 내부 값을 읽음 / 빈 실행 화면·온보딩 없음·5배 기종 줌 칩에 4와 5 나란히 / 메모리 부족 알림이 녹화 중 아닐 때도 뜸.
- [ ] CODEREV1107: G2-35 지도 경로 마지막 구간 1초 스로틀 / G3-9 접근성 readback Text가 슬롯마다 생겨 VoiceOver가 의미 없는 항목 3개 / G4-10 저장 가이드 `try?`가 손상 파일을 "No Saved Guides"로 숨김 / G6-10 처리 큐 위/아래 연타 시 첫 이동이 되돌아감 / G1-13 iCloud 진행률이 뒤로 갈 수 있음 / G4-14 최근 사진 썸네일이 늦은 요청에 덮임 / G6-11 "Originals Awaiting Save" 수에 로컬 전용 항목 포함.
- [ ] RELREVIEW1124 영역4·7: 멀티포토 미리보기 코디네이터 `disconnect`가 남의 handler까지 지움(토큰 필요, 로그 `multi_photo_ui_preview_appeared/disappeared` 순서) / 오버레이 편집기 점 탭 시 손가락 위치로 점이 튐(`OverlayGridEditorView`) / readback Text 5개 VoiceOver 노출 / 개발자 말투 문구 2곳(`GuideEditorView+Previews.swift`, `GuideEditorView+Handlers.swift`).
- [ ] RELQA1121 UI(코드 읽기로만 확인): 오버레이 프롬프트 프레임 최소 크기(140×96)에서 Restart·설정·연필이 잘림, 세로에서 정한 프레임을 가로에서 그대로 씀(`CreatorPromptFrameEditor.swift`) / 빈 대본으로 녹화하면 안내 문구 "Tap to enter teleprompter script."가 대본처럼 재생, 공백만 있는 대본은 빈 칸 / Multi Camera 자유 PiP를 상단바·셔터 밑에 넣으면 다시 못 잡을 수 있음(캔버스를 상단바 아래~하단 컨트롤 위로 제한) / 깊이 모니터·스코프·마이크 위젯을 셔터·앨범 위로 끌면 가림(11/21 [11] 캡처에서 마이크 위젯이 Creator 앨범 버튼과 겹침) / [18] Video에서 HUD를 켜면 나침반 "Waiting for GPS"·N이 줌 버튼 1·2 위에 겹침(`MENUSWEEP1121/20261121T182357/`·`video--shotguide.camera.zoom.0.5--no_change.jpg`) / 개발자 문구 "writer back-pressure"(`CameraResourceStatusPanel.swift`), "Background PIP + HUD composition", 보이지 않는 `Text("overlay photo state")`, 흐려진 컨트롤 이유가 VoiceOver 힌트에만(Live Photo·Stabilization·Mic·Horizon).
- [ ] 호출자 없는 코드: `setOrientationLock`·`setMultiPhotoCompositionFOV`, `DualAspectLensPickerBar`(FIX1126 뒤 쓰는 곳 확인 필요). `captureBurst`는 3-0 A15에서 연결.
- [ ] RELQA1121 크래시 후보(잡을 수 없는 ObjC 예외): `MultiCameraCaptureGraphRuntime.swift`의 HDR 전환(패키지 안이라 `SGRunCatchingObjCException`을 쓸 수 없음).
- [ ] 디자인 토큰 점검 실패(`Scripts/audit_design_tokens.sh`, 12/2 DESIGNDJI1130 뒤 `system(size:)` 83/기준 74·`cornerRadius` 61/58, 토큰과 값이 같은 곳은 모두 옮김; 나머지는 값이 바뀌어 화면별 결정 필요, `cornerRadius`는 토큰을 써도 세어짐; 출시 뒤 정리, `docs/design-system.md` 2·3단계). UXOPT06 상단 크롬을 `BokkiColors`·`BokkiTextStyle`·`BokkiSpacing`으로(수치 유지, 전후 스크린샷), UXOPT07 프리뷰 위 텍스트는 스크림 위·최소 10pt, UXOPT10 2탭 넘는 설정·중복 조작 감사(감사까지만), UXOPT05 모드 레일·줌 스트립 사유 문장 12개 검수, UXOPT03 정지 이벤트에 `recording_elapsed_seconds` 상시 기록.

### 3-7. 동시성·상태·안정성
- [ ] 보류 설정 칸이 하나라 바쁜 동안 바꾼 두 번째 변경이 첫 번째를 덮음(AUDIT1113), 카메라 시작 중 EV 변경 유실, `flipCamera`가 busy 중 조용히 무시, 볼륨 버튼·카메라 컨트롤 셔터가 바쁜 동안 꺼짐, `MultiPhotoCaptureService` 일부 상태를 큐 밖에서 읽고 씀, 녹화 중 보류된 프리뷰 바인딩 미재시도.
- [ ] REVIEW1117 의심: `recordingStartTask = nil`로 소유권 무효화 시 `clearRecordingStartSnapshots`·`rideTelemetryReducer.cancelRecording` 건너뜀, 일부 Task 핸들이 deinit·`stopCaptureSession`에서 취소 안 됨, BGProcessingTask 패스가 우선 복구 패스와 겹침.
- [ ] CODEREV1107 G2-16(높음): `configureSessionGraphPreservingRecording`이 주석과 달리 1회 재시도 없이 선택적 프리뷰 브랜치 실패가 녹화 준비 전체를 throw. AUDIT1113 D9: 패키지의 `commitConfiguration()` 약 30곳에 ObjC 예외 방어 없음(`prepareCalibrationRAW` 포함). 알 수 없는 버전 설정 파일이 영구 읽기 전용+손상 사본 누적. G2-27 Horizon 재구성 실패를 `try?`로 삼킴. G4-5 LUT 미리보기 실패 래치가 이후 고장을 안 알림. RELREVIEW1124 영역3 `workAllowsGPUByJobID` 읽는 곳 없음(죽은 상태). 영역8 CaptureEngine v2(`-CaptureEngineV2` 프로브 전용) `stopRecording` 영구 대기.
- [ ] `MultiCamCaptureService`가 `startRunning()`을 직접 호출, 메인 세션 읽기 잔존(`git show 1903d9a:docs/verification-history/2026-10-26-hang1026b-main-thread-session-lock.md`).

### 3-8. Multi Camera·Dual Aspect
- [ ] REVIEW1116 #3: 세그먼트 교체가 finishWriting을 최대 5초 기다리는 동안 공용 오디오 콜백 정지(다음 writer를 먼저 띄우면 인코더 3개 겹침, [11] 확인 필요라 보류). #5: 세그먼트 병합이 `AVAssetExportPresetHighestQuality` 재인코딩으로 HEVC·비트레이트·HDR 손실, 시간 공백 제거, 병합 메타데이터 누락.
- [ ] REVIEW1117 `selectMaximumCombinationFormat` 실패 경로가 LUT를 지움. AUDIT1113: 4 GB A14/A15(12·13·SE 3)에 Multi Camera 자동 해상도 제한 없음(`MultiCameraAutomaticResolutionPolicy.swift`). G4-2 MultiCam 미리보기 `graphNotReady` 시 같은 세대로 재연결 없음·진단 없음. G5-2 자원 압박 복구 Task 중복 실행·`reset()` 뒤 상태 재충전.
- [ ] dualCapture 후면 앞 100 ms 검정 [11]: 자동 판정 수단 없음. 단서: 두 writer 시작 시각을 늦은 쪽 첫 프레임에 맞추고 직후 `input_not_ready`로 버린 프레임이 앞 빈 구간이 됨(`DualCaptureRecordingCoordinator.swift`). 처리안은 5절.

### 3-9. 진단·로그·테스트·도구
- [ ] 호스트 `TimeLapseMovieFragmentsTests.testAUDIT1113AbandonedTimeLapsePlaysUpToItsLastFragment`가 부하 중 간헐 실패(12/1 REMAIN1201: 전체 실행 1회·단독 3회 중 1회, 버려진 타임랩스 길이 3.33 s < 3.53 s, 실패 회차는 11 s). 코드는 PAIDQA1120 뒤 바뀌지 않음. 시간 기준을 조각 수로 바꿀지 확인 필요.
- [ ] 진단: G5-12 정렬 거부 버스트도 `ghostingRejected=true` / G6-8·G8-14 Horizon 진단 회계 불일치 / G6-9 롱런 검증이 검은 영상도 `validation_passed=true` / G8-12 메타데이터 삽입 실패를 기록 없이 원본 대체 / EDGE1101 렌즈·포맷 없을 때 fps·해상도 대체를 `fallback_reason`에만 기록 / 중단 사유가 숫자만 기록 / REALTIME1116 Multi Camera fps 사유 중복(`front_frame_rate_fallback`).
- [ ] ONELENS1114: 렌즈 3개 미만 Multi Photo가 합성을 요청 안 하는 것의 자동 테스트 추가(프로브로만 확인).
- [ ] PAIDQA1120: `-ShotGuideUITestRecordingRepeat` 단독에서 `-ShotGuideUITestRecordingLens ultraWide` 미적용(11/20 [11], 화각 67°). `Scripts/testflight_release.sh`의 PostHog 토큰 점검(preflight 10번)은 문법 검사만 함: 다음 빌드업 `--check`에서 확인.
- [ ] [18] 일반 영상 검증 도구가 -11832로 실패(같은 파일 Mac 607프레임 디코딩, 사진 앱 재생 정상). 단서: 썸네일 6장 시각을 자산 전체 길이(오디오 포함)로 잡아 마지막 요청이 마지막 프레임 밖(`CameraLongRunAssetValidation.swift`). 요청별 실패 시각·트랙 범위 로그 추가로 확정.
- [ ] 기존 실패 테스트 14건 원인 미조사(`git show dd17ca6^:docs/verification/S2-HWPATH.md`, 확인 필요), LOG11O1005 호스트 크래시·PORMAT 경로 불일치·MP4 트랙 이름 손실(확인 필요), 영상 프로브 `-ShotGuideUITestRecordingLook shotguide-porto`가 11/13 `Color-effect acceptance requires an installed 3D LUT`로 실패(미확인).
- [ ] UI 테스트 정리: `ShotGuideUITests` Overlay 테스트가 GRIDHIER1111 이전 동작을 기대, OVLSEG1111 삭제 버튼 UI 테스트 2개 점검, 확장 패널 셔터 후보·Horizon·DualAspect·MultiPhoto 재실행.
- [ ] `Scripts/compare_shotguide_performance.py` 회귀 비교: IP11OPT001 측정 묶음(기준·후보 `measurements.json`)이 체크아웃에 없어 못 돌림.

### 3-10. 보안·개인정보·정리
- [ ] REVIEW1111: 화면의 보정 QR이 확인 없이 보정을 시작(대표님 11/30: 확인 창 넣지 않음), QR 토큰을 초대에 실어 보내는 수정은 PR #4(CHARTLINK1130) 실기기 확인 대기, 패치 수 상한 없음(`CameraCalibrationLink.swift`). TestFlight 빌드가 `-disable-sandbox`, `/Volumes/BOKKICamWork`가 없으면 `/private/tmp` 고정 경로(`Scripts/testflight_release.sh` `DEFAULT_DERIVED`), `testflight_release.sh`·`asc.py`가 저장소 안 `./private_keys`를 키 후보로 봄(TFCFG1024A는 저장소 밖만 허용). AUDIT1113: OpenCV를 제3자 재패키징 저장소에서 받음(내용·라이선스 미검증). 블루투스 UID 평문 저장·확장 타깃 개인정보 매니페스트 미감사. RELREVIEW1124 영역9: `NSScreenCaptureUsageDescription`·`NSSpeechRecognitionUsageDescription`(RELREVIEW1123 3차에서 기기 내 인식이라 불필요로 판단)·3B52.1 필요 여부.
- [ ] 죽은 코드: `retimedVideoResult` `1/15` 분기(G2-17), `cameraStatusView` `onOpenSettings` 분기(G3-8), `meetsMinimumVideoResolution`(G5-8), `CameraControlsView` 미사용 `@State` 2개. AUDIT1113 D7: 개발용 문구("The MultiCam graph must be stopped…", `Output Pending · Capture orientation readback`, `MultiPhotoPreview`·`GuideEditorView+Previews`), 쓰지 않는 설정(Watch 연결, 권한 문구 키 둘). 스탬프 카메라 줄이 `IPHONE12,3`으로 찍힘. PKGTEST1112 의심(`PreviewNormalizedRect` 디코딩 범위 무제한, `SensorEngine.swift` 줌 범위 뒤집힘, `ResourceFeatureGate` 규칙이 CRITFL1005와 어긋나나 앱에서 안 읽음). RELPAID1128로 지운 구매·체험 코드의 잔재(`ShotGuideCameraContextPublisher`의 구매 게시 등)가 남았는지(확인 필요).

### 3-11. 구조 (LITE1103 W1–W4, 패키지)
목표 구조·통과 기준: `docs/camera-package-architecture.md` "LITE1103 목표 구조". W1 이후 착수는 5절 승인 대기.
- [ ] W1 S1 필요할 때만 실행(모션 33 Hz·발열 타이머 2초·오디오 미터는 해당 기능이 켜졌을 때만, 프레임마다 도는 로그 문자열·잠금 제거, Release 로그 711곳). S2 선택 LUT만 읽기·Metal 커널 소스 컴파일·서비스 생성을 첫 프레임 뒤로(`.cubebin` [11] 미측정, `CameraLUTPresets`는 Filter 빌드 확인). S3 `GuideEditorView`(속성 약 230개)·`CameraControlsView`(입력 62개)를 작은 뷰로(모양 유지). S4 `CaptureEngine`(V2)을 W3에서 쓸지 지울지 보고.
- [ ] W2 S5 프레임 경로(위험 가장 큼): Video 소프트웨어 미리보기 프레임마다 전체 복사(약 18 MB), 스코프 전체 복사, 얼굴 마스크 요청 매 프레임 생성(A5), Horizon·실시간 LUT `waitUntilCompleted`→완료 콜백(`LiveLUTMetalGrader` 대기 p50 16.9 ms). S6 `CIContext`·커맨드 큐·픽셀 풀 합치기(`MTLCreateSystemDefaultDevice` 12곳, `CIContext(` 60곳).
- [ ] W3 세션 소유자 교체(Photo→Video→Dual Aspect→Multi Photo→Multi Camera→Creator, 옛 코드 삭제; 엔진 V2 P3~P5·`engine_v2_unapplied_settings` 포함). W4 녹화기를 `MovieWriter` 하나로(`AVAssetWriter` 12곳), 전체 저장 매트릭스 재검증.
- [ ] Swift 6 준비(앱 `SWIFT_VERSION = 5.0`): ①`SWIFT_STRICT_CONCURRENCY = complete` Debug로 경고 집계 ②transitive import·중복 모델 정리 ③락 기반 클래스를 `Mutex`/actor로 ④`CameraCaptureService`의 `nonisolated var session` 제거 ⑤`Task.detached` ⑥앱 `@unchecked Sendable`(약 40개) ⑦앱 6.0.
- [ ] ARCH1101: 앱이 product 없이 직접 import하는 모듈(`CameraMediaProcessing`·`CameraQualityCore`·`CameraQualityRender`·`CameraLUTRender`·`MultiCameraRecordingPolicy`)을 product/파사드로. RELPKG1005: 앱·패키지 중복 타입(`CameraLens`, `CameraLensKind`, `CaptureCapability`, `CaptureResult`, `CinematicFocusCommand`, `CaptureMetadataSnapshot`, `CameraLUTRenderer`, `NormalizedRect`, `CompletionGate`) 통합. 앱에 남은 순수 정책(`VideoCombinationFormatPolicy`·`CameraCaptureColorSpacePolicy`·`CameraQualityPolicy`·`PiPRecordingPolicy`·`CameraFeaturePolicy`·`CameraFeatureModels.swift`)을 패키지로, `CameraCore` 분할·`sources:` 목록 제거. C10 녹화 시작 commit 잔여·리팩토링 3건·경고 3건(`git show e3ea6e4:docs/review-2026-10-27/code-review-refactor-top5.md`).
- [ ] PAIDQA1120 리팩토링 후보(동작 변화 없음): ①끝난 영상 파일 지울지·복구할지·저장할지 판정 네 곳 → `CameraCore` 순수 정책 ②`needsReconfiguration`·`modeFormatChanged`를 패키지 순수 함수+표 테스트 ③`saveToPhotos` 뜻 분리 ④`observeSessionNotifications` 판정을 `CameraSessionRuntime`으로 ⑤`suspendForBackground`·`stopCaptureSession` 중복 25줄 ⑥타이머 카운트다운 3벌(취소 가능하게) ⑦픽셀 버퍼 풀 생성 3벌 ⑧큰 파일(`CameraCaptureController+RecordingLifecycle.swift`, `CameraCaptureService+HorizonAndRecordingStart.swift`, `DualCaptureRecordingCoordinator.swift` 각 약 1,800~2,000줄).

### 3-12. 미구현·계획 (사용자가 시작을 정할 때까지 보류)
- [ ] 기능 후보: Filter가 촬영 설정(LUT·PiP·HUD)을 읽기(`ride-hud.json`은 앱 안에만), H9 Horizon on/off 전환 세션 stop/start를 출력 교체로(기기 A/B), Seoul 얼굴 뽀샤시 Metal 실시간화(VIDLIVE1112부터 영상 불가), 녹화 후 재인코딩 축소(LUT+HUD·DualAspect·진단 이벤트), 스탬프가 촬영을 막지 않게·압축 저널, 얼굴 보정 미연결 경로·Portrait·Cinematic finish 생략, ACTFMT1027 3번(초광각+잘라 쓰는 Action: `isVideoStabilizationModeSupported` 표 덤프 → 2배 디지털 확대 화질 A/B → 결정), 후면 깊이(듀얼 광각), 오프라인 안정화·자이로+광학흐름 융합, 오디오 후보(AUAudioMix·RNNoise, DeepFilterNet은 라이선스 미확인), LUT 레시피 전 도시 확대·조건부 적용(ISO·색온도), 골든 스파이럴 그리드 개선, 판화·스탬프 필터 검토, CLOUDY1111 보정본 잔여(HDR 팝·거친 그레인 로파이), 시네마가 33 ms를 못 맞출 때 단계적 감소.
- [ ] 11/5 결정 새 기능(코드에 없음): Center Stage, 전면 비율 전환, 렌즈 얼룩 알림(LITE1103 E6), 시네마틱 조건 경고, 공간 촬영 경고, 카메라 컨트롤에 LUT·렌즈(`docs/apple-camera-apis.md`). Apple Log는 LOGFILM1122로 들어감(Log 2는 확인 필요). 11/7 결정: [18] 전용 16:9·손떨림 보정 즉시 전환 구현 여부 확인.

## 4. 해야 할 검증 — 실기기

### 4-R. 최근 수정(11/22~11/30)의 남은 기기 확인
- [ ] [손] DESIGNDJI1130(`f557be7..d40fcef`, 참고 `DESIGN.md`·`docs/design-system.md`): LUT 목록 썸네일·아이콘 칸 직각·행 8pt, 앨범 필름스트립 직각·영상 배지 4pt 눈 확인(devicectl로 열 방법 없음, XCUITest는 automation mode 시간 초과). 나머지는 확인됨: [11] RideHUD 69/0·HUD 미리보기·저장 영상·White Balance 메뉴·Mac CameraUITests 38/0, [18] 12/2 HUD 미리보기(블루 구분선·경로·외곽선)·White Balance 선택 행 8pt·노란 체크·HUD 저장 영상(경로·빛번짐·화살표·구분선 블루) (`build/validation/DESIGN1202/*.png`).
- [ ] [11][18] LUTSOKCHO1130(`4054489`, 리뷰 수정 커밋 뒤): 새 룩 Sokcho(`shotguide-sokcho_backlight`, Clean, Jeju 다음, 🇰🇷). 색 표 둘(`sokcho_backlight` 피사체, `sokcho_backlight_back` 배경, `CameraLUTSplit`), 엔진이 초점+어두움으로 나눔(긴 변 960에서 계산, 짧은 변 0.25% 흐림). 사진 전용(`CameraLUTPresets.photoOnly`), 뷰파인더는 격자 빠른 경로를 건너뛰고 프레임마다 Core Image(`drawViewfinderLUT`). 확인: 뷰파인더 프레임률·발열([11]), 역광 인물에서 사람·배경 경계, 24·48 MP 저장 시간·메모리, Portrait·Multi Photo, 영상 모드에서 룩이 빠지는지. Filter는 같은 표를 쓰고 자체 Vision 마스크로 나눔(`division: .off`). 12/1 [18] Release(REMAIN1201): Sokcho 24·48 MP 첫 장 원본+처리본 저장, 셔터→보관함 6.3 s·5.9 s, 최대 RSS 742·777 MB. 둘째 장은 `PHPhotosErrorDomain -1`(사용자가 기기를 쓰던 중이라 앱이 백그라운드로 내려간 것으로 봄, 확인 필요). [11] 측정은 다른 세션(BOKKI Editor)의 사진 삭제 확인 창이 화면을 가려 카메라가 안 켜져 무효.
- [ ] [11][18][손] PHOTO48FIRST1126(`4c8dae0`, `syncPhotoBakesEffects`, 로그 `photo_bake_switch_applied`·`photo_shutter_configuration`): 48 MP 효과 전환 뒤 8064 저장·셔터 재구성 0은 [18] 확인. **24 MP Glow 첫 장이 12 MP**(`photo_native_capture_telemetry resolved_width 4032`)로 나오는 일이 남음: 지금까지 모두 첫 장, `capture_ms` 514~581(정상 24 MP 첫 장 1748 이상), ISO 무관. 11/28~29 비교(`PHOTO24A-ip18`·`PHOTO24B-ip18`) 첫 셔터 1초 지연 0/38 대 지연 없음 7/83(우연 가능성 약 7%, 확정 아님), 제로 셔터 랙·반응형 촬영 끔은 필요 조건 아님. 12/1 REMAIN1201: 11/28~29 로그 111회 중 12 MP 4회는 모두 셔터 요청 폭 5712(`photo_width`)인데 AVFoundation `resolvedSettings`가 4032, 셔터 재구성 없음(`rebuild=false`), 세 번째 prepare 완료 1~14 ms 뒤 셔터(같은 조건 20회 중 4회, 더 늦은 66회 중 0회) — 다만 재구성 뒤 경과 시간(약 220 ms)으로는 갈리지 않아 원인 미확정. 진단 필드(`fe2086b`): `photo_native_capture_telemetry`의 `requested_dimensions`·`output_max_dimensions`·`prepared_dimensions`·`ms_since_prepare_started/finished`. [18] Release(main `cb98afb`+진단 필드) 12/2 54회(`IP11NIGHT1101/REMAIN1201-ip18` 14회·`REMAIN1201B-ip18` 40회 모두 completed) 첫 장 모두 5712, 재현 0. 이번 빌드에서는 prepare 완료 뒤 셔터까지 최소 52~71 ms라 11/28 12 MP 장의 조건(1~14 ms)이 한 번도 생기지 않음 — 빌드(153·155 Debug → Release)나 시작 순서가 바뀐 영향일 수 있음. 실제 사용·다음 측정에서 12 MP가 나오면 그 필드로 판정. 원인 확정·수정 필요. 프로브: 룩·시네마 사진 `-ShotGuideUITestLUTShots <id|identity>`(+`-ShotGuideUITestShutterBurst N`, 녹화 뒤 첫 장 `-ShotGuideUITestShotAfterTake <룩>`), 비교 인자 `-ShotGuideUITestNoZeroShutterLag`·`-ShotGuideUITestFirstShutterDelayMs 1000`, 시네마는 저장값이 이기므로 `-camera.photo.cinema x -camera.photo.cinema.preset neoNoir`; 장시간 사진 프로브는 `-ShotGuideUITestRecordingColorEffect`를 적용하지 않음. 그 밖에 남은 것: 효과를 고를 때 뷰파인더 끊김 [손], 룩 메뉴에서 직접 고른 직후 촬영 [손], 실행 직후 Action 버튼 촬영, 버스트 뒤 첫 장, Light Off 첫 장(지연 전달 `proxy`)의 사진 앱 최종 크기 [손](장시간 프로브 `photo_dimensions_mismatch`: 원본 8064, 저장 직후 PHAsset 4032×3024, [18] 연속 재현; PHOTODIM1111과 같은 현상, proxy delegate에서 `photoDimensions`·`deferredPhotoProxyDimensions` 기록하면 판정). PHOTO24B의 실패 3회(`CancellationError` 1, 보고서 없는 시간 초과 2) 원인 미확인.
- [ ] [11][18][손] LIGHTPREV1127(`5f4ef4d`, `viewfinderLightEffect(for:)`, 켜면 `preview_frame_delivery_policy single_enabled true`, 끄면 `native_layer`): 두 기기 화면 표시·촬영 확인됨. 남은 것: 저장본과 모양 비교, 밤 점광원, 가로·전면(미러라 기울인 Glow 각도), 패널에서 켜고 끌 때 끊김, HDR 미리보기(rgba16Float면 안 그림), 발열·프레임률, Portrait Glow 광원 있는 장면.
- [ ] [11][손] Multi Photo+Cinema(`5987461` 메모리, `4de3b70` 재시도 2회 `MediaServicesResetPolicy.multiPhotoRetryLimit`): [11] 8장 연속 모두 저장·앱 최대 618 MB. 남은 것: 실제 12 MP 촬영본 눈 확인(4 GB 미만 기기 번짐·광원 층 긴 변 2016 `cinemaStillLayerLongEdge`), 두 번째 재시도 기기 발생 미확인. iOS `cameracaptured` 종료(애플 NR `BWUBNRFProcessorController`·`nrfp_addFrame`, Cinema를 꺼도 발생, `speed`로도 안 없어짐)는 iOS 결함으로 추정: Apple Feedback 제출 [손](`IP11NIGHT1101/NEXT1129A-ip11/crash/`).
- [ ] [18][손] REVIEW1128(`c104bbd`): Quick Take 뒤 첫 사진(`syncPhotoBakesEffects`, `photo_shutter_configuration rebuild=false` 기대). 가져온 LUT id가 PostHog에서 `user-lut`, 오류 복구 카메라 중 고른 해상도·fps·화면비 다음 실행 유지, 겹친 사전 동기화는 마지막만 적용: 단위 테스트·코드만.
- [ ] [11][18] RELFIX1122(`15e40f8`): Multi Camera Speaker·Split → 프롬프터 On·Off 후 레이아웃 유지(11/29 [11] 프롬프터 없는 녹화만 확인, `NEXT1128D-ip11`), Multi Camera 프롬프터는 두 센서로 열림, 노출 상한 4곳 `CMTime` clamp, 보정 복원 `formats.contains`.
- [ ] [11][18] RELFIX1123(`b1a7cb6`)·NEXT1126: 4K 시네마 테이크 눈 확인(디테일·디오프터·스텝 프린팅 고스트·아나모픽 가장자리; [11] 4K30은 프레임당 60.8 ms라 움직임도, 5절), 24·48 MP 시네마 사진 눈 확인·장시간 발열([18] 메모리·시간은 11/29 측정: 24 MP 최대 1209~1256 MB·셔터→저장 2.9~4.2초, 48 MP 1347~1398 MB·4.3~5.1초, `NEXT1129C/D-ip18`), writer 실패 부분 저장(파편 MOV가 `isCompleteMovie`를 통과하는지, `keepFailedWriterPartial`), 처리 실패 원본 게시(`publishOriginalsIfProcessingGaveUp`), 은퇴 표식(`take-retired.json`), Multi Cam 시작 4초 제한(`startSessionBounded`, `multicam_session_start_watchdog_fired`)·늦은 시작 복구(`MultiCamStartAttempt`, `multicam_session_start_recovered`, `clearWedge`; 실제 멈춤을 만들 방법 없음), 녹화 중 메모리 경고 때 시네마 GPU 풀(`CameraCinemaGPU.purge`).
- [ ] [11][18] FIX1126: HUD 투명도 체크 표시·일시정지 연타 [손], 보정 촬영 예외·녹화기 설정 거절(재현 방법 없음).
- [ ] [11][18] NEXT1126(단위 테스트만): 런타임 오류 복구 뒤 재실행에서 고른 설정이 돌아오는지(오류를 만들 방법 필요), 촬영 뒤 저장 전에 MOV·PNG 설정을 바꿔도 촬영 때 형식으로 저장, 경고창이 겹칠 때 순서, `photo_request_rejected`(재현 방법 없음).
- [ ] RELFIX1125: 시네마가 건너뛴 사진은 `cinemaEffect` 없음, 대기 작업의 옛 LUT id가 새 id로 쓰임(둘 다 단위 테스트만), [11] `camera_system_pressure_changed`, [손] 잠금 화면 캡처 저장 실패 때 "Capture Not Saved" 알림.
- [ ] [11][18] ERRSEND1126(`c7e1484`): 실제 카메라 중단(전화·다른 앱, reason 1 이외)이 기기에서 전송되는지, Release(`production`) 수신, About 화면 문구.
- [ ] [11][18][손] INTRING1123·INTKEY1123·DECIDE1124·RELREVIEW1124 V3/V4: 인터벌 촬영 중 셔터 링 회전·00시 일치(`photoIntervalRing`, `startPhotoInterval`, `systemUptime` 기준), Enter 키보드 버튼이 팝오버 안에서 보이는지(`SensorIntervalEditor`), 인터벌 1 s에서 처리가 느린 사진(Portrait·LUT)일 때 `photo_interval_skipped_turns`와 상태 문구, 기기 시계를 바꿔도 링·촬영이 안 멈추는지. 비디오 진입 스택 오버플로(`ExposureStatusHost`로 분리)가 Release에도 있었는지(위험 낮음).
- [ ] [18][손] VOICELANG1123·VOICESYNC1123(`CreatorVoiceFollower.recognitionLocale(forScript:)`, `TeleprompterVoiceLead`): 실제 마이크·사람 목소리(빠르게·느리게·멈춤), 영어 대본, 한국어 모델 첫 다운로드. [11]은 모델 없음(`creator_voice_unavailable reason=locale_unsupported` 뒤 시간 속도 진행, 정상). 파일 입력 `-ShotGuideUITestVoiceFollowFile`(녹화 프로브 10초 제한).
- [ ] [11][18] RELREVIEW1124: F1 사진 앱 readback 지연 때 중복 사본이 안 생기는지(재현 어려움, 단위 테스트만), Horizon 켠 실제 촬영의 시작 지연 단축 폭(`CoreMotionHorizonLockSource.isAdoptable`), 전면 Portrait인데 줌 막대에 1·2·4·8이 보였던 것(정책 `LensStripPolicy`는 [1], 전환 중 잠깐인지), V1 AAC 표본율 대체를 기기(iOS 26)에서.
- [ ] [11] Horizon 켠 사진 저장본 수평 눈 확인(11/28 `NEXT1128D-ip11` −2.18°/−2.08° 적용, 처리본 2308×3076).
- [ ] [11][18][손] VIDPROMPT1122: Video 보조 줄 프롬프트 아이콘 On → Creator 단일 센서(렌즈·줌 유지, `pendingCreatorSingleSensor`), Off → 켠 곳으로 복귀(`camera.creator.enteredFromVideo`), 녹화·저장, 인터벌 영상에서의 동작, [11].
- [ ] [18] PRORESREC1122(재현 `-ShotGuideUITestPerformance -ShotGuideUITestRecordingRepeat -ShotGuideUITestNoPreferencePersistence -ShotGuideUITestRecordingMode video -ShotGuideUITestRecordingCodec proRes422 -ShotGuideUITestRecordingResolution uhd4K -ShotGuideUITestRecordingFPS 60|30 -ShotGuideUITestRecordingAspect 16:9|4:3 [-ShotGuideDebugHorizon]`): 저장 파일의 실제 코덱(사진 앱 정보로 ProRes 422인지), 4:2:0 8-bit 원본에서 만든 ProRes의 색, 긴 촬영(쓰기 지연), 손으로 Video에서 ProRes 골라 찍기.
- [ ] [18][손] PROVIDSTOR1124(`applyProVideoStorage`, `ProVideoStorageGate`, 로그 `pro_video_storage_applied`): 설정 앱에서 Pro Video Storage 용량을 정한 뒤 실제 ProRes 저장(파일 위치·사진 앱 저장·용량 소진 시 동작). 재현 `-ShotGuideUITestPerformance -ShotGuideUITestRecordingRepeat -ShotGuideUITestRecordingLongRun -ShotGuideUITestNoPreferencePersistence -ShotGuideUITestRecordingMode video -ShotGuideUITestRecordingSeconds 6 -ShotGuideUITestRecordingResolution uhd4K -ShotGuideUITestRecordingFPS 30 -ShotGuideUITestRecordingAspect 16:9 -ShotGuideUITestRecordingCodec proRes422 [-camera.video.appleLog YES]`. 룩 경로의 709/709/601 태그(카메라 프레임이 601 행렬)가 편집 앱에서 영상 출력 경로와 같은 색인지(확인 필요).
- [ ] [손] PRVBLACK1125: 실제 사용 경로(실행 직후 하드웨어 셔터·Action 버튼·잠금 화면 캡처)에서 녹화 뒤 뷰파인더가 다시 붙는지(`single_preview_binding_retry_scheduled`→`attached`; 녹화 중 검은 것은 RECSTART1030 의도).

### 4-0. 출시 전 검증 매트릭스 (RELQA1121) · 상태 전이 [손]

한 번에 도는 자동 검증 [11] (모두 `devicectl`, 폰 잠금 해제 상태):

| 검증 | 명령 | 통과 기준 |
|---|---|---|
| 메뉴 스윕: 17개 시나리오의 모든 버튼이 연결·도달 | `Scripts/menu_sweep_ip11.sh` (`dv` "메뉴 스윕") | `blocked` 0, `no_change`는 캡처로 판정(현재 선택값 다시 누르기만 허용) |
| 모드 전환 반복 | `-ShotGuideUITestSessionChurn -ShotGuideUITestSessionChurnIterations 40` | `session_churn_stress_finished`, 크래시 로그 없음 |
| 모드별 3초 촬영·저장 | `-ShotGuideUITestPerformance -ShotGuideUITestRecordingRepeat -ShotGuideUITestRecordingMode <모드>` | `measurements.json` `status=completed` |
| 단위 테스트 전체 | `Scripts/run_device_unit_tests.sh <UDID>` | 실패 0 |

- [ ] 메뉴 스윕이 못 보는 것: 녹화 중 상태, 가로 방향, 수동 WB·초점 켠 상태, HUD 켠 상태, 위젯을 끌어다 놓은 위치, 열린 패널 안쪽 버튼(2단계), 시스템 메뉴 안쪽. 시나리오 추가는 `ShotGuide/CameraMenuSweep.swift`의 `scenarios`. [18] Creator 단일 센서+Overlay+빈 대본에서 센서 설정 버튼 손가락 터치 [손].
- [ ] [11][18] 눌러 보기(RELQA1121 코드 수정, 빌드만): Portrait 상단 조리개 슬라이더가 `PortraitModeBar`·"Portrait effects" 값과 같이 움직이는지(`softwareApertureBinding`), 모드 전환 직후 고른 영상 비율·프레이밍·멀티캠 센서가 적용되는지(`setVideoAspectRatio`·`setVideoCaptureFraming`·`setDualSensor`, `applySettings`가 미룸; Multi Photo 레이아웃은 미수정).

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

### 4-0b. NATRAW1121 Natural 사진
- [ ] [11][손] 메뉴로 `Natural`·`Keep DNG` 켜고 끄기, 캡슐 `HEIC N`, Live Photo를 켜면 Natural이 꺼지는지, RAW 선택 중 비활성, `Noise Reduction` 표시·선택, 0.5x를 눌렀을 때 알림 문구(`Natural uses the 1x camera`), 전환 직전 셔터 한 장이 표준으로 찍히는 틈.
- [ ] [11][18] NATBRIGHT1121 밝기(`NaturalRAWDevelopSettings.boostAmount` 0.3, `NaturalBrightnessMatch` -2~+1 EV): 한 장면뿐이라 야외·역광·야간·인물, 원본 해상도 눈 확인, 부스트 0.3 재측정(250 이상 픽셀 비율 다시), [18], 기기 전체 단위 테스트.
- [ ] [11] 룩·Horizon·화면비 크롭·스탬프·타이머·플래시와 Natural 조합(프로브의 룩 인자가 사진에 적용되지 않아 못 봄), 0.5x·2x 렌즈, 전면(좌우 반전), 연속 촬영 간격(현상 1.6~2.2초 직렬 처리)·발열·메모리.
- [ ] [18] 가상(다중 렌즈) 카메라에서 `Natural is not available on this lens` 알림과 표준 폴백(`resolveDevice` virtual → 광각), 48MP에서 RAW 단독 요청(`maxPhotoDimensions`), 망원(2·4·8x)의 Bayer 유무(초광각은 11/24 Bayer 있음 확인). 현상 실패 경로(DNG만 저장·오류 표시)는 재현 수단 없음.

### 4-0c. BAYERZERO1121 자체 Bayer 현상 엔진
실행: `-ShotGuideUITestPerformance -ShotGuideUITestRecordingRepeat -ShotGuideUITestRecordingLongRun -ShotGuideUITestNoPreferencePersistence -ShotGuideUITestRecordingMode photo -ShotGuideUITestLongRunPhotoCount 2 -ShotGuideUITestNaturalPhoto DNG -ShotGuideNaturalEngine zero`, 로그 `natural_photo_finished`의 `engine`·`engine_fallback`·`cfa_pattern`·`rolloff`. 호스트 비교: `BOKKI_SAMPLE_DNG=<dng> BOKKI_SAMPLE_OUT=<폴더> swift test --package-path Packages/CameraLUTKit --filter testRealDNGSample`. [11] 최적화 빌드 현상 0.72~1.00초.
- [ ] [11] 원본 해상도 눈 확인: 노이즈 제거·렌즈 음영 보정(DNG `OpcodeList` GainMap)·왜곡 보정 없음, 100% 크롭에서 Apple보다 거칠고 어두운 부분 점 무늬(`sample-zero-crop.jpg` 대 `sample-apple-crop.jpg`), HEIC 23 MB. 야외·역광·야간 하이라이트 숄더(0.5)와 밝기 보정(0~+2 EV). 0.5x·2x·전면·가로(방향 태그 6만 확인).
- [ ] [18] 48MP 설정에서도 Bayer RAW는 4032×3024로 와서 타일 현상은 기기에서 안 탐(호스트 테스트만). 자체 엔진 휘도 NR은 `luminance_nr=unsupported`. ForwardMatrix 유무. 실행 `-ShotGuideUITestPhotoResolution megapixels48 -ShotGuideNaturalEngine zero -ShotGuideUITestNaturalPhoto YES`. 48MP Bayer를 받을 방법 조사 여부는 5절.

### 4-0d. LOGFILM1122 10-bit·Apple Log
[18] Apple Log 지원 포맷 11개(1920×1080·1920×1440·3840×2160 `x422` 30/60/120, 4224×2240·4224×3024 `btp2`, `camera_apple_log_inventory`). Video 기본 포맷 `420v`라 키만으로는 Log가 안 걸림. `-camera.video.appleLog YES -ShotGuideUITestRecordingCodec proRes422`면 `x422` 1080p Apple Log ProRes 저장 확인.
- [ ] [18] Log 파일을 Final Cut/Resolve가 Apple Log로 인식하는지, 4K·60·120fps `x422`, HEVC+Log(`btp2` 4224) 경로.
- [ ] [18] 프로브 `-ShotGuideUITestRecordingCodec proRes422`(1080p 요청)가 4032×3024 `420v`에서 `Invalid video codec type - available: hvc1, avc1, jpeg`로 시작 실패: Log 키 없이 재현 필요.
- [ ] [18] Log 모니터링·굽기 뷰파인더: Metal 뷰파인더는 10-bit 소스를 안 받음(`!plan.sixteenBit`), Core Image 경로는 Log 태그를 못 읽음. 굽기 중 뷰파인더에 룩이 보이는지(11/24 화면은 회색에 가까움), 긴 테이크 발열, 원본 Log 전송 함수 태그가 빈 것(`lut_live_grader_prepared transfer=untagged`)이 색에 영향 없는지. 실행: `-ShotGuideUITestPerformance -ShotGuideUITestRecordingRepeat -ShotGuideUITestRecordingLongRun -ShotGuideUITestPerformanceSoak -ShotGuideUITestMinimumFreeBytes 4000000000 -ShotGuideUITestNoPreferencePersistence -ShotGuideUITestRecordingMode video -ShotGuideUITestRecordingSeconds 15 -ShotGuideUITestRecordingResolution uhd4K -ShotGuideUITestRecordingFPS 60 -ShotGuideUITestRecordingAspect 16:9 -ShotGuideUITestRecordingCodec proRes422 -ShotGuideUITestRecordingColorEffect -camera.video.appleLog YES -camera.video.logLook baked`(룩 선택은 `PerformanceSoak`가 있어야 하고 저장 예산 인자가 없으면 시작 전에 실패).
- [ ] [11][18] 프리뷰 가드: `-camera.preview.effectGuardThermal 2`로 할레이션 룩(Porto·Miami) 글로우가 뷰파인더에서만 빠지고 저장 파일에는 남는지(`preview_effect_level_changed`; Core Image 스타일 룩 경로엔 가드 없음). 시네마만 켠 thermal 2 테이크에서 이 로그가 한 번도 안 남음: 가드가 시네마 뷰파인더 경로에 닿는지 코드 확인.
- [ ] [18] 4K60 10-bit 라이브 그레이딩 중 메모리 피크와 `live_lut_pool_threshold_reached`(상한에 닿으면 그 프레임은 룩 없이 저장되고 `missed`).

### 4-0e. RAWSTACK1122 멀티프레임 스태킹 · 레시피
실행: 4-0c 명령에 `-ShotGuideNaturalStack uniform3`(또는 `hdr3`). 로그 `natural_photo_configured`의 `stack_mode`·`bracket_biases`, `natural_photo_finished`의 `stack_frames`·`stack_merged`·`stack_stops`·`stack_offsets`·`stack_ms`·`stack_fallback`. 벤치: `BOKKI_BENCH=1 BOKKI_SAMPLE_DNG=<dng> swift test -c release --package-path Packages/CameraLUTKit --filter CameraLUTEngineBenchmarkTests/testStack`.
- [ ] [11] 손에 들고 찍기(실측은 거치뿐이라 정렬 값 0): `stack_offsets`, 회전·시차에서 움직임 판정이 넓어지지 않는지. 움직이는 피사체 고스트, 역광 hdr3 하이라이트, 1장 대비 노이즈 100% 비교. 메모리 피크·`stackFrameBudget`(`stack_frames` 대 `stack_merged`). 0.5x·2x·전면, 플래시 켬(1장으로), 저조도 +1 EV 흔들림.
- [ ] [18] 48MP에서 3장(프레임당 384 MB라 예산이 1장으로 줄일 가능성), 브래킷 지원 장수.
- [ ] 레시피 Exif UserComment가 스탬프·LUT 굽기 재인코딩을 지나 Photos까지 남는지. 뒤에서 굽는 LUT은 레시피에 없음. 무한대 값 프레임은 정렬이 틀어져 통째로 빠짐(외부 프레임 넣을 때 주의).

### 4-0f. CINEMAVID1122 시네마 영상 경로
코드: 저장 `LiveCinemaFrameRenderer`·`LiveLUTFrameGrader.cinema`·영상 Light 패널 Step Printing/Shutter Angle 행, 뷰파인더 `LUTCameraPreviewView.cinemaFrame`. 프레임률 상한 `DeviceFeatures.videoEffectMaxFrameRate`(기본 30, A16 이후 60). 프로브 주의: `-ShotGuideUITestRecordingCycles 1` 필요, `-ShotGuideUITestLogTail`은 프로브를 돌리지 않음, 저장된 `camera.photo.cinema` JSON이 프리셋보다 먼저라 `-camera.photo.cinema "x"`로 무시. 기준 로그 `cinema_video_take_finished`의 `mean_ms`·`undrawn`(`build/validation/CINEMA4K1122/`, `CINEMA60FPS1122/`).
- [ ] [11][18] 저장 영상의 시간축 효과 눈 확인(움직이는 피사체에서 스텝 프린팅 잔상·셔터 앵글 블러), 뷰파인더에 시네마가 보이는지·큐 지연·녹화 중 프리뷰 부하. [11] 4K 시네마 시간.
- [ ] [18] 60fps 영상 효과: 1분 이상·발열 상태의 드롭, 저장 영상 눈 확인, 60fps 뷰파인더 부하. iPhone 14 Pro~17·18 Pro는 실측 없이 칩 등급 근거. 실시간 LUT가 30fps까지인 기종은 60fps에서 룩과 함께 켜면 효과가 빠짐. A13~A15는 60fps를 고르면 효과 없이 저장되고 안내 없음(안내 방식은 5절).
- [ ] 사진 시네마 7종 저장 결과·패널 조작을 기기에서.

### 4-1. 저장·유실 (코드·단위 테스트만 통과)
- [ ] [11][18] PAIDQA1120 A1 녹화 중 사진: 룩 없이 Save to Photos 켠 기본에서 녹화 중 찍은 사진이 사진 앱에 들어가는지 [손].
- [ ] [11][18] PAIDQA1120: C1 Multi Camera 녹화기 미시작·양쪽 실패 → 2초 감시 `recording_stopped_writer_failed`(`testPAIDQA1120HealthReportsARecorderThatWritesNothing`). E2 인터벌 writer 중간 실패 `recording_writer_failed_mid_take writer=interval`. A2 영화 출력(Cinematic·Slow Motion) 오류 종료 시 256 KB 이상 파일 유지 `recording_failed_staging_kept_for_recovery`, 문구 "Recording was ended by the system. The video is kept in the app." C2 Multi Camera 정지 실패 뒤 `multicam_take_preserved_after_stop_failed`. B1 2렌즈 Dual Aspect 녹화 중 전화·Siri에 마감·저장. REMAIN1120 A4(복사 실패 알림·다음 실행 복구), A5, A6(사진 셔터 용량 검사, 200 MB는 추정값), B2, B3(중단 표시), B4·E7(인터벌 성공 횟수·연속 3회 실패 종료·카운트다운 정지), C5, C6, D5, 백그라운드 GPU 검사(false일 때 Core Image 대체 여부), E8, PostHog `multi_photo_service_…` 이벤트 `reason` 키 이름.
- [ ] [11][18] C3(AUDIT1113 D5): Multi Photo 저장 직후 복구(약 1초) 중 빠른 두 번 누르기에 오류 알림이 안 뜨고 `multi_photo_capture_ignored reason=preview_restore_in_flight`.
- [ ] [11][18] REVIEW1116: 잠금 화면·제어 센터 카메라 촬영이 사진 앱에 들어감(`locked_capture_saved`), 권한 없을 때 다음 실행에 재저장 / writer 실패 시 부분 저장(`recordingEndedEarlyByWriterFailure`), Horizon 수평본 실패 시 원본 테이크(`horizonCopyError`), 늦은 finish 저장 / 색 보정 LUT 연사가 프레임마다 사진 앱에 들어감(이름에 테이크 태그 8자리), 큐 쓰기 실패·렌더 3회 실패 시 원본 저장.
- [ ] [11][18] REVIEW1111(수정 19건)·11/2 리뷰(보정본 실패 시 원본 저장, 앱 이탈 후 CPU 재시작, 실시간 LUT 실패 프레임 대체)의 기기 동작(실패를 만들어야 함). REVIEW1117-SAVE Q1(`e285905`, `MultiCamCaptureService+Recording.swift`) 수정 전 실패 미확인. LATEAUDIO1114 소리가 늦게 시작된 촬영 저장(`recording_audio_started_late`).
- [ ] [11][18][손] E3 자동 잠금 30초에서 인터벌 사진 3분이 안 끊기는지. E1 영상 인터벌 3·15·45초, [11], 재실행 뒤 값 유지(4초는 [18] 확인). D1 0.5x 보정 스위치를 메뉴에서 끈/켠 직후 Video·Multi Camera·Dual Aspect 촬영(`-ShotGuideUITestUltraWideCorrectionToggle`, Photo·Multi Photo는 확인됨).
- [ ] [18][손] STORAGE1114: 실제로 가득 찬 폰에서 시작 거부·자동 정지, Multi Camera·타임랩스·Dual Aspect 정지 후 저장. SYSEND1114: 가득 찬 폰에서 Cinematic. FIRSTFRAME1114: 일반 영상 5초 첫 프레임 검은 화면 없음(사진 앱).
- [ ] [11][18] 저장 계열 잔여(`ver/` 근거): 프리셋 대체 경로·정지 경로 화면비 크롭(SAVEHW1101), GPU→CPU 재시작·저널 캐시, Dual Aspect Both 재실행·Multi Photo Processed 파일명(IP11NIGHT1101), 저장본 이름·개수(Cinematic+LUT, HZORIG, MP4/PNG/RAW), 처리 큐 진행 막대·일시정지·재개·발열, readback 변경·멀티캠 반복·저장본 동등성(`git show dd17ca6^:docs/verification/S3-STRUCT.md`), 75분 소크(최대 30분까지), 배터리·멀티캠 PiP 효과·Release 수치, 사후 내보내기 실시간 모드(`CompositedVideoWriter.swift`). PROBEDRV1110: 처리본이 계획된 촬영에서 반복 녹화 프로브 `derivedOutputPlanned`. FMTARG1110: 16:9 인자 미적용 8회 중 1회, 재현되면 `capture_format_request_applied`.
- [ ] [18][손] FINISH1105: 질문 창·진행 화면·합성본 직접 확인, Dual Aspect+Berlin 저장 56.6초 원인. iPhone 18 정리: 사진 앱 측정 영상(11/16 약 36 GB)·PRORESINT1121 시험 영상 직접 삭제, 대기열의 측정 촬영 항목, 설정 복구(타임랩스 10초·해상도·LUT·MP4).
- [ ] [18] STORCLR1106 앱 내부 파일 자동 삭제(사진 작업 폴더·Dual Aspect·AirPods 녹음), STORCLR1104 삭제 메뉴 화면·실제 삭제.

### 4-2. 영상·녹화·성능
- [ ] [11][18] PRORESINT1121: [18] Video+인터벌+ProRes422 저장 확인, 같은 실행의 `video_aspect_crop_export_source_quality_failed`(합성 인코더가 메인 카메라 코덱 미지원) 원인·영향, [11]. WBGAIN1121 [18] 앱 시작 `temperatureAndTintValues` 예외 재현 방법 못 찾음.
- [ ] [11] LITE1103: Horizon+실시간 LUT 저장본에 LUT 적용 여부(Horizon 1514×2018은 결정대로 유지). Metal 대 Core Image CPU 재측정, ALL11BENCH1106 남은 것(HDR 실적용, Multi Camera·Dual Aspect 레이아웃은 설정 JSON 프로브 인자 필요, Horizon+Action 최대 간격 267 ms 원인). 4K60 실시간 LUT 룩별 재확인(Berlin 7회 통과, Hanoi 약 15% 프레임 부족, 규칙은 `DeviceFeatureTable`).
- [ ] [11] 저장 큐(iPhone 14 제보): QUEUEHOLD1102 일시정지를 [11] 중첩 촬영으로(4K30 LUT는 실시간이라 내보내기가 안 생겨 측정 못 함). 얼굴 있는 프레임 미리보기 지연: Seoul GPU 38.6 ms·1192 중 982 버림, 다른 얼굴 LUT 미측정.
- [ ] [11] IP11NIGHT1101(`ver/IP11NIGHT1101.md`, `ver/LITE1103-IP11-BENCH.md`): 2초 hold 전후 비교, Multi Photo serious 발열 2장째 시간 초과 원인, 콜드 스타트(프로브가 세션 재시작으로 대신), DALAND1108(독립 렌즈 가로 칸 탭 초점 선명도, 세로 촬영 파일, 전면 미러 육안), MCHZROT1108 Multi Camera+Horizon 가로(회전 잠금 해제로 재시도), 식은 상태 롱테이크·포맷 허용, After-Stop 쿨 값, 10비트·HLG 색, 소스 비트레이트 경로(SAVEHW1101), 바인딩 정착 창 A/B(SETTLE1026D), GRIDNIGHT1112 Dual Aspect 검은 미리보기 [11]·11/8 `pool_unavailable`과 같은 원인인지.
- [ ] [18] 저장본 비트레이트(밝은 장면 Video+Berlin 6.6 Mbps, 어두운 장면 1.0 Mbps, [11] 22.6 Mbps)와 Horizon 해상도 1230×922 원인(회전된 2160×3840에 30° crop 뒤 4:3 crop을 한 번 더 한 값과 일치, `HorizonLockRecorder.swift`, `horizon_lock_frame_metrics`).
- [ ] [18] Dual Aspect+LUT 저장 중 강제 종료 복구(다음 실행 복구 0건, DAHANG1105 동시 내보내기 정지 원인), 미리보기 Dual Aspect+Berlin 2·3회차가 카메라 없이 측정된 원인, 65³ 격자의 색 구간·피부 경계 둔화와 굽기 시간, IP18NIGHT1111 저장본 방향(밤이라 판정 못 함).
- [ ] [18] MULTILUT1103: 4K60 Multi Camera 실시간(60 요청이 `front/back_frame_rate_fallback`으로 30, 포맷 탐색 하드웨어 비용 예산 탈락·HW only 프레임 복사가 후보), 10분 후반 `serious` 유지·더 긴 촬영 `critical` 여부, 큐 패널·HUD 내용·두 번 연속 촬영·앱 이탈 중 저장 [손], 큐에 안 뜨던 증상이 12초 숨김 규칙 탓인지 [손]. 기준 `build/validation/MULTILUT1103/HANDOVER.md`.
- [ ] [18] LITE1103 W0 나머지(재개는 `ver/LITE1103-W0.md`), MPCOMP1106 3렌즈 합성 `composition=on`(`-ShotGuideSelectAllMultiPhotoRoles`; 합성은 PAIDQA1120 C4에서 끔, 확인 필요), HUD·Dual Aspect 비트레이트 직접 촬영 후 로그 [손], REALTIME1116 Video HUD 버튼·지도 직접 촬영 [손], 라이브 그레이드 없는 10분 테이크 발열, 엔진 V2([18] 미실행, 같은 빌드 V1 A/B, `git show dd17ca6^:docs/verification/S1-ENGV2.md`), 4K 속도가 해상도에 비례하지 않는 원인. LITE1103 [18] 후보: 최대 사양 30분 저장, A9 수평계 디스플레이 링크 120→60 Hz(끈 차이 60초당 CPU 0.2초), D2 PiP 파일 원본 유지(`ver/LITE1103-IP18-BENCH.md`).
- [ ] [18] WRITERCOLOR1112: 다른 녹화 경로, Apple Log 2 원본(`composited_export_color_properties_omitted`). CORRUPT1105: 실시간 LUT NaN 수정을 어두운 장면·ISO 로그로([11] ISO 3074 통과), 파일 크기를 Apple 카메라와 비교, LUT final 센서 필드 재촬영.

### 4-3. Multi Camera·Dual Aspect·Multi Photo
- [ ] [11][18] CODEREV1107: G4-1 같은 렌즈를 두 칸에 고른 Dual Aspect(공유 센서)에서 16:9 칸이 검게 남음, 퀵테이크 해제가 `isCaptureDisabled`를 확인해 비활성 중 손을 떼면 녹화가 안 멈출 수 있음. TORCHDA1109·TORCHKEEP1108 독립 렌즈 Dual Aspect의 손전등 값 표시·렌즈 전환 중 LED.
- [ ] [18][손] MPFLASH1110 Multi Photo 플래시 탭 순환 Off↔On, STABFMT1110 렌즈·fps별 판정. MPOUT1112 Processed+합성 Multi Photo 결과 묶음(합성은 꺼져 있어 확인 필요).
- [ ] [손] IP11NIGHT1101: Dual Aspect 실제 첫 진입(렌즈 미선택) 화면.
- [ ] [11][18][손] AUDIT1113-B2(`AudioWriterSettingsResolver`, 실패하면 그 오디오 트랙 없이 기록): 블루투스 HFP(16/24 kHz 모노)·USB/유선 외장 마이크(3채널 이상)·AirPods로 Multi Camera·PiP 녹화 → `multicam_audio_writer_settings_resolved`·`writer_audio_settings_resolved`의 `choice/sample_rate/channels/bit_rate`와 저장본 오디오 트랙. A4 부분 실패 −11819·30초 시간 초과는 일으킬 방법 없음(실제 발생 때 로그).
- [ ] 다른 기종(보유 기기 없음): TWOLENS1114 실제 2렌즈 기종의 Multi Photo(두 칸 배치에서 광각 칸이 납작하게 잘림), 다른 A13 이하 기기·scratch 제거 readback.

### 4-4. Horizon·Action
- [ ] [11][18] 수평 고정을 실제로 기울여: 영상·전면·멀티·각도·Auto fit·크롭 일치. 명시적 방향 잠금에서 수평계 이중 회전(`singlePreviewDisplayRotation`, 코드 판단만). Action 배제 3경로 탭과 알림.
- [ ] [손][11][18] HZSYNC1117 센서·프레임 싱크: Video+Horizon Lock 30·60·120fps에서 세게 기울이며 녹화 → `-ShotGuideUITestLogTail`로 `horizon_sync_report`·`horizon_sync_estimate`. 비교 `residual_applied_deg_rms` 대 `residual_presentation_deg_rms`·`residual_best_deg_rms`. `confident=true`일 때만 `measured_base_ms` 적용·저장(`camera.video.horizonSyncBase.<deviceType>.<position>.<W>x<H>@<fps>`). 가상 기기는 렌즈가 바뀌어도 키가 같아 렌즈별 값이 다른지 보고 키를 나눌지 정함. [18] 약한 흔들기 `measured_base_ms 6.52` 확인, 남은 것: 60·120fps, 세게 흔들 때 쓸 정합. Multi Camera는 미적용.
- [ ] [18][손] HZFULL1117 Leveling Full(180): 30° 넘게 세게 흔든 저장본 수평, 사진·Multi Photo에서 Full 저장 크기와 미리보기 크롭 일치.
- [ ] [11][18] ACTFMT1027: 4:3·30fps로 Action 켜면 `action_stabilizable_format_selected`·`stabilization_resolved resolved≠off`이고 실제 보정, 끄면 원래 해상도 복귀, Video 16:9가 16:9 래스터를 골라 재실행 뒤 유지, [11] 모드 3 포맷 선택. ACTMODE1024: 발열 가드 강등·복귀(`stabilization_thermal_band*`, 10~20분 연속 필요), Horizon+Action 충돌 표시(Horizon 컨트롤 탭, 접근성 프레임 23.7×11.7 의심), 손떨림 화질·지터 RMS·롤 [손], 시작 지연 +150 ms 이하(LGTIP1015A), 모드 5의 4K.
- [ ] [11][18] NIGHTAUTO1027: 약 5 lux 1.5초 뒤 `night_scene_mode_changed is_night=true`, 밝은 곳 false, 저장본 밝기·노이즈, 가로등 아래 패닝에서 반복 전환 없음, `.quality` 셔터 지연, 30/60fps 유지. Multi Camera `multicam_night_scene_mode_changed` 앞·뒤, `multicam_low_light_video_noise_reduction`의 `back_supported`/`back_enabled`. 임계값 10/20 lux 조정 가능.
- [ ] [11][18] CROPDIM1120: 9:16·4:3, 가로 두 방향, Horizon Lock 켠 상태, 비디오 모드의 음영(`-camera.photo.aspectRatio 16:9|1:1`). [11] 9:16·4:3 저장본과 음영 비교 안 함.

### 4-5. 오디오
- [ ] [11][18][손] AUDIT1113-C3(`RecordingMicrophonePolicy`): 설정에서 마이크를 끄고 Video(Horizon·LUT·4K60·슬로모션)·Cinematic·Multi Camera·Dual Aspect·Creator 녹화 → 저장본 오디오 트랙 없음, 알림 "Recording without sound. Allow the microphone in Settings." 한 번, `recording_audio_plan`. 다시 켜고 소리 있는 녹화. (QAREL1114 새 설치 항목과 같이 하면 권한 초기화가 쉬움, 4-8.)
- [ ] [18] VOICELEAD1120: 시작 직후 첫 1~2구절은 속도를 모르는 동안 최대 약 1.5초 늦음. REVIEW1116: 모델 미설치 첫 테이크는 시간 속도, 다음 테이크부터 듣기, AirPods 연결·해제 중에도 따라가기, 이전 줄로 옮긴 뒤 되돌아가지 않음. 진단 인자 `-ShotGuideUITestRecordingMode creator -shotguide.creator.script "..." -shotguide.creator.followsVoice YES -ShotGuideUITestVoiceFollowLocale ko_KR`.
- [ ] [11][18] EXTMIC1104: 수신기 없는 Multi Camera 저장본 소리, AirPods+수신기 동시 연결 [11], 송신기 2개가 1채널에 합쳐지는지, AirPods 단독 경로, 큰 소리 최대 약 −40 dB가 낮은 이유·미터 기준음(`build/validation/EXTMIC1104/`). 2채널·`Ext 2CH`는 [18]에서만. AirPods 없는 일반 경로 회귀, Voice Isolation 정상 테이크, 전면 writer 채널.
- [ ] [손] AIRSTALL1108: AirPods 입력 중 녹화 시작 메인 멈춤 재측정(`airpods_recording_start_timing`, 수정 전 약 2초), AIRQUEUE1109 AirPods 경로, 실제 청취·WAV 싱크·파일명. REALTIME1116 실시간 Voice Clear 싱크를 귀로(SPEED11130 QK-01 일시정지 구간 제외 포함). VOICEISO1027: 처리 큐 "Isolate voice", 말소리 유지·소음 감소·싱크, `OriginalAudio/` 원본 m4a, 10분 넘는 테이크, 끄는 방법은 5절. VOICEOFF1108: 끈 채 녹음 청취·재실행 뒤 끔 유지, KVCSIZE1107 동영상 정보 크기 줄.

### 4-6. LUT·색·Light
- [ ] [11][18] 실제 HLG 파일(지금 BT.709 10비트 기록, 3-0 영상 HDR), HLG 프로브 28/30 정지, 강도 50% ΔE 1.33, HDR gain map(LUT·16:9·Horizon 후 보존) [18], 센서 보정 실제 텅스텐·고ISO, 스탬프·얼굴 보정 실촬영, 도시 룩 실카메라·저장 체감, LUT 메뉴 썸네일·상단 아이콘·국기, Multi Photo 스탬프·실제 얼굴 미리보기 속도, 사진 수평 % 값과 저장 크기, 인물(토글·저장 모드 복원·심도 슬라이더·LUT 경계·발열), 48MP proxy +2초 교체·`all_saved_ms` 의미(SAVEHW1101).
- [ ] [18] HDRCUBE1116(`72532cd`, 단위 테스트만): 실제 HLG 영상·게인맵 사진에 서울 룩 적용 시 하이라이트 눌림 없음. HDRGLOW1117(`9b09ad5`) halation·bloom 1.0 위 유지: [18]에서 `-ShotGuideUITestLiveLUTParity` 재실행, HLG 녹화 가능해지면 실녹화.
- [ ] [11][18] GLOW1114·STAR1114 사진 Light(`camera.photo.light.*`, 로그 `light_effect_applied` `render_ms`): Off/Glow/Starlight 저장본, 세로·가로(좌/우)·앞카메라에서 Glow 0°/90°가 보는 방향, Starlight 6갈래 정립, 효과 끈 사진은 메타데이터에 `lightEffect` 없음, 룩 없음/있음·HEIC/JPEG·원본 보관 정책·인물·연사·Live Photo·Multi Photo 렌즈별, [18] 48MP 저장 시간·피크 메모리. 패널 [손]: 열 때마다 새 정지 화면, 기본 미리보기 한 장 최대 2초, Off로 닫은 뒤 기본 미리보기 복귀, 가로 각도. 명령은 `dv` "Light 효과".
- [ ] [11][18] LIGHTVID1114 영상 Light: 작은 불빛 밤 장면 세기·길이, 가는 네온 Starlight 잔존, 가로, HDR 화면, 미리보기 프레임률, 화면과 저장본 한 프레임 일치, LUT 병용·10bit HDR·전면·60fps(`-camera.video.light.maxFrameRate`)·장시간 발열. 범위 밖 촬영(Horizon Lock·타임랩스·ProRes·Multi Cam·PiP·Dual Aspect·Cinematic·촬영 후 LUT)에서 Light 항목이 꺼져 보이는지. 절차 `dv` "영상 Light".
- [ ] [11][18] LOOKMATCH1114 Otaru(`shotguide-otaru_snow`): 눈 없는 장면·인물·밝은 장면(+0.86스톱)·영상(`CameraLookMatchTests`, `build/validation/LOOKMATCH1114/`). 새 필터 실기기 미리보기·저장·영상·실제 얼굴 [손]: London·Seville·Marseille(LUTSTEP1111), Nice(맑은 날), Naples(사진 전용)·Tromso, Sapporo, Jeju. LUTPIXEL1111·LUTTONE1111 고사양 LUT: 10비트·HLG 일치(`-ShotGuideUITestLiveLUTParity x420`), 10분 발열, 프로브가 정상 녹화를 `failed`로 적는 원인.
- [ ] [18][손] Chart 측정과 Berlin·Dublin·Helsinki·Zurich 튜닝(DUBLIN1111·CLOUDY1111 Helsinki 피부 보존 0.75, 절차 `docs/lut-recipe.md`), Custom·가져온 LUT 튜닝·실제 얼굴 색, Seoul 얼굴 뽀샤시·주름 완화·LUT 목록 얼굴+반짝이 아이콘, 실제 인물 조명별 사진, LIVECOLOR1105 실시간·후처리 색 비교.
- [ ] [손] VIDGRAIN1112·VIDSTYLE1112: Porto·Manila·Seoul 실시간, 그림 효과 8개는 원본 녹화 뒤 정지 후 그레이딩. 남은 것: 저장본 눈 확인, Manila·Seoul 녹화, 색 일치(`-ShotGuideUITestLiveLUTParity`), 4K·긴 영상 후처리 시간, 후처리 진행 표시. VIDLIVE1112: 영상 모드 목록에서 실시간 불가 look 흐림, [11], Multi Camera 실시간 PiP+LUT, Action(LUT 고르면 꺼짐).

### 4-7. UI (대부분 [손])
- [ ] [11][18] REVIEW1117 UI: 녹화 중 줌 프리셋은 같은 렌즈 허용·다른 물리 렌즈만 잠금, 백그라운드 복귀 resume 가드, 모드 스와이프, 오버레이 슬롯 갱신, 녹화 중 메뉴 잠금, 녹화 시작 시 보류 컨트롤 폐기. QAREL1114 TOPFMT1115: HEIC 알약 겹침 [11](노치)·Video(MOV/MP4) 위치·탭.
- [ ] [손] 화면 수락: UXOPT03 녹화 시간 표시, UXOPT05 녹화 중 상단 행 0.38 어두움, UXOPT09 모드 전환 진행 표시(레일 아래 2pt). 가로 마이크 세트·지도 독·하단 독 HUD 저장본, PiP 전 화면 이동·스냅·녹화본 가장자리, 상단바·서브 위젯 탭·Creator 탭·프롬프터, 앨범 재생 1초 멈춤 수정·정보 오버레이, 분석 위젯(전면·가로·모드별·드래그·제브라·수평 연동), 타이머 지연 시작·모드 간 값·인터벌 촬영·공통 알림, Dynamic Type·VoiceOver·다크/라이트(`docs/design-system.md`), 깊이 모니터 `none` 패널, 멀티캠 팬 폭 재현 캡처, `RestartTimingUITests` 탭 기준 재촬영 체감(미실행).
- [ ] [손] 그리드·오버레이(위치·방향은 [18] GRIDNIGHT1112에서 확인, 남은 것은 손 조작·[11]): GRIDHIER1111 그리드 메뉴 2단계, GRIDADD1112·GRIDROT1112·GRIDICON1112·OVLOFF1112(메뉴 아래쪽 음식·SNS 행·방향 선택), OVLPROP1112(칸 위쪽 약 9pt가 도구줄에 가림, 새로 저장한 9:16 오버레이), GRIDPLACE1112(편집기 선 겹침·미리보기 터치로 편집기 열기·가로·Creator·저장 영역 가이드), COMPGRID1112, GRIDSLOW1111·GRIDINVIEW1112(밖 눌러 닫기·사진 선택기·가로·Release), OVLTAP1111·OVLTAPOUT1112·OVLSEG1111(+/삭제·선 이동), 오버레이 편집기. POPINVIEW1112 `cameraInViewMenu` 10곳: [11] 여는 시간, 밖 눌러 닫기·가로·메뉴 안의 메뉴·설정 패널 메뉴·센서 메뉴.
- [ ] [18] 사진 화면비 UI 테스트와 포맷 메뉴 화면(`dv`), 망원 4·8배·인물 전면·2배 튕김·시네마틱 전면 렌즈(확인 필요).

### 4-8. 출시 (빌드)
- [ ] [11][18][손] RELPAID1128: TestFlight 156 이후 새 설치와 구매 화면 빌드(154 이하)에서 업데이트(11/29 설치 확인은 어느 쪽인지 미기록), 잠금화면 카메라·Controls 위젯이 첫 실행 전후에 열리고 저장됨. 빌드 159 설치본 확인, 테스터 화면 노출 확인.
- [ ] [손] QAREL1114·AUDIT1113(Debug 삭제 후 TestFlight 새 설치로 권한 초기화): 마이크 거부 영상 10초(4-5 C3와 함께), 사진 권한 거부 후 허용(A3 찍어 둔 사진 들어감·"It will retry"), 처리 중 2회 강제 종료→Failed+Retry(B1), 사진 연속 촬영 직후 강제 종료·재실행 2회 저장, 위치 권한 문구. Location Tagging 끈 사진에 위치 없음, About의 Privacy Policy·Open-Source Notices·메일 링크, 녹화 중 자동 정지 알림, 출력 크기 문구·앨범 이름("BOKKI CAM")·"Support code".

## 5. 결정 대기

정해진 결정은 `docs/shotguide-session-protocol.md`. 물을 때는 질문 도구로 객관식.

- [ ] SPEED11130·REVIEW1130: (a) 새 LUT 저장 형식(`packedValues`)을 빌드 ≤157이 못 읽음 — 한 버전 동안 옛 `values`도 함께 쓸지(3-5 (7)). (b) K3 Multi Camera 프레임 드롭 허용오차를 바꿀지(실기기 프레임 수 비교 뒤). (c) 렌더 단계 checkpoint·AirPods 루프에 남은 옛 스냅샷 전체 쓰기를 고칠지.
- [ ] NEXT1126 [11] 4K30 시네마(neoNoir)가 프레임 예산의 두 배(60.8 ms): 그대로 / iPhone 11급은 4K에서 시네마를 막거나 30 fps 상한을 1080p로 / 번짐 레이어를 더 낮춤. 11/26 사용자 선택: 눈 확인 먼저(4-R RELFIX1123), 그 뒤 정함.
- [ ] LITE1103: 최적안 후보(`idea.md`: 1순위 Dual Aspect 실시간 LUT, 2순위 Video+LUT 설정을 Filter로) 구현 여부. W1 이후 착수 승인(3-11). 11/5 저장·성능 결정 A10(표시 크기 상한)·D9(합성본만 저장)·D11(작은 창 카메라 낮은 해상도)·A5(얼굴 마스크)의 구현 여부(확인 필요). 번들 ID 출시 뒤 재결정(지금 `com.taption.shotguide`).
- [ ] 화면·동작: UXOPT04 사유 불일치(모드 전환 편집 해제 사유가 [18] `waveform_unsupported`·[11] `waveform_disabled`; `supportsAudioWaveform`에 멀티캠 조건을 넣으면 dualCapture 웨이브폼 UI가 사라짐). 포맷 메뉴 고정값 표시, `timeLapse.interval` 복원 의도, `audio_group_drag_ended` 유지. Portrait에서 조리개 버튼 숨김(`apertureControlSupported`의 `mode == .portrait`, APRPOR1017B)은 항상 거짓 — 숨기면 Portrait를 끌 토글이 없어져 그대로 둠, 맞는지. Presentation이 Prompter 메뉴(`CameraDualPreviewLayoutBar.swift`)와 Display settings(`CameraCreatorPromptSettingsView.swift`) 두 곳(UIMIN1017A 중복, 어느 쪽을 남길지). 호출자 없는 `setOrientationLock`·`setMultiPhotoCompositionFOV`·`DualAspectLensPickerBar`를 지울지. Portrait 연속 촬영 때 매 장 조절 화면이 뜨고 카메라가 멈췄다 켜지는 흐름이 맞는지(NIGHT1123, A7 손 확인 뒤).
- [ ] 동작: dualCapture 선두 검정 처리안(3-8). 호라이즌 비동기화 H5·세그먼트 교체 H10(`git show dd17ca6^:docs/verification/S2-HWPATH.md`). limited UX·`.addOnly`. 단일 카메라 readback 공백 1초 한도. A13~A15에서 60fps를 고르면 영상 효과가 빠지는데 안내할지(4-0f). Pro Video Storage 설정 화면 열기(`AVProVideoStorage.openSettings`, 새 UI)를 둘지, ProRes를 골랐는데 4:2:0 포맷이라 HEVC로 조용히 녹화되는 것을 알릴지(PROVIDSTOR1124). 48MP Bayer를 받을 방법(ProRAW만 48MP인지) 조사할지(BAYERZERO). MIC1129 4K SW+HW 시작 드롭(준비 안 됨 0~26프레임)을 남길지 줄일지(7절).
- [ ] 라이트 모드 크롬 고정·사이트 재생성 시점(액센트는 DESIGNDJI1130에서 블루로 정함).
- [ ] 출시 후 검토(11/28 결정): GRIDHIER1111 맨 위 `Off`와 `Turn built-in grid off` 합치기, UXOPT08 주 동작 하단·44pt·8pt 배치(화면 변경, 승인 필요), serious부터 안정화 단계를 낮추는 것(EDGE1101, CRITFL1005), 마이크 거부 설정 이동, 영상 Light 중 손떨림 보정 고정, 16:9 해상도 손실(HZFULL1117 940×528, 지금 유지), VOICEISO1027을 끄는 컨트롤(UIMIN1017A상 제안만).

## 6. 출시·손 작업

- [ ] 1.0.3 심사 결과 대기(빌드 156, `WAITING_FOR_REVIEW`, 승인 후 자동 출시). 제출 때 중국 본토 신고 2개(보안 평가, AI 생성·합성 콘텐츠)는 '아니요'(11/29 결정; AI 기능을 추가하면 다시 확인). 쓰지 않는 인앱 상품 2개(`unlock`·`trial7`, READY_TO_SUBMIT)는 심사에 넣지 않고 남겨 둠(11/28 결정).
- [ ] 1.0.4 버전 준비(12/2 요청): 1.0.3이 심사 중이라 ASC가 409로 거부. 1.0.3이 심사를 벗어난 뒤 버전을 만들고 `MARKETING_VERSION` 1.0.4 빌드를 올려 연결(1.0.3 빌드는 연결 불가). 제출은 사용자가 말할 때만.
- [ ] 홈페이지(`~/Documents/bokkiyaw-site`, 별도 세션): 출시 후 App Store 링크. CAM 페이지 404 페이지 차이 미확인.
- [ ] 사업자등록 [손]: 11/15 결정(판매 시작 20일 안에 직접 등록, 업종·과세 유형은 세무서·세무사).
- [ ] [손] ASC·처리방침: HUD 지도 타일 요청(타일 좌표·IP가 `tiles.openfreemap.org`)을 개인정보 답변에 반영할지 확인, 영어·한국어 스크린샷 순서·문구, 언어별 설명 번역(원어민 검수 없음). 방침(`docs/app-support-privacy.md`, 게시본 `bokkiyaw-site`)에 AirPods WAV·화면 녹화·ERRSEND1126 전송 내용(오류 코드, Support code, 직전 진단 기록, PostHog 미국)이 맞는지, 게시본에 옛 이름·심박수 문구 잔존, WAV 보존 정책·LUT 가져오기 크기 상한.

## 7. 불확실 (재현·확인 먼저)

- [ ] HUDTEST1203 [18] `CameraProcessingTests.testRideHUDVideoProcessorUsesCaptureEpochAndPreservesSourceMovie`: 색 판정을 새 블루 `#3D9CFF` 기준(`accentBluePixelCount`)으로 고친 뒤 실행 필요(12/3 폰 잠금으로 못 함). [11]은 5회 모두 통과(224픽셀, 원본 0, `build/validation/HUDTEST1203/unit11`).
- [ ] VERIFY159 저장 영상이 검정: [11] Video `blackOrUndecodableMovie`, [18] Creator 첫 3프레임 검정. [11]은 뷰파인더도 거의 검정(렌즈 가림·어두운 곳으로 추정, 미확정). 밝은 곳에서 렌즈를 트고 다시.
- [ ] VERIFY159 [11] `MultiCamRotationTests.testMCROTA1009…`: 전체 실행에서 아래 첫 프레임 실패 1회, 단독 5회 중 1회는 영상 길이 약 0.43초(기준 0.5초 초과, 새 증상).
- [ ] [11][18] REVIEW1116·MIC1129 Multi Camera 첫 녹화의 드문 실패: `MultiCamRotationTests.testMCROTA1009ActualCaptureKeepsItsRasterIndependentOfPreview`가 카메라를 켜고 약 22 ms 뒤 시작해 1.4초 만에 정지한 첫 녹화에서 "The first frames from both multi-camera sides were not received."(11/29 `MIC1129/applied/unit11`, 11/30 SPEED11130 [11]에서도). 마이크가 정지 전까지 안 온 것으로 추정(도착 시각 로그 없음).
- [ ] [11][18][손] MIC1129(`07d69a0`) 남은 확인: (1) [18] 4K·긴 녹화·발열 드롭(여유 공간 약 5.9 GB라 4K는 짧게). (2) 저장본 재생·소리 [손], 미리보기 지연 눈 확인. (3) 켜진 세션의 설정 전환이 11/29 03:41부터 느려진 이유(`MIC1129/run1~run4`). [11] 11/30 측정(`MIC1129/long11/`, `compare11-4ksw/`): 7개 테이크 completed·마이크 시작 실패 0·`dropped_frames` 0, writer 준비 안 됨 버림(`input_not_ready_tolerated`)은 4K30 HW 0~1, 4K30 SW+HW 0~26(시작 약 0.33초 안, `writer_back_pressure` 경고 약 2초 뒤 해제; 수정 전에도 있어 MIC1129가 만든 것 아님), 1080p30 600초 1. 재실행: `-ShotGuideUITestPerformance -ShotGuideUITestRecordingRepeat -ShotGuideUITestRecordingLongRun -ShotGuideUITestNoPreferencePersistence -ShotGuideUITestRecordingMode dualCapture -ShotGuideUITestRecordingPreviewCadence -ShotGuideUITestRecordingResolution uhd4K|hd1080 -ShotGuideUITestRecordingFPS 30 -ShotGuideUITestRecordingCycles N -ShotGuideUITestRecordingSeconds S`(SW는 `-ShotGuideUITestRecordingSoftwarePreview` 추가, 보고서 `Documents/MCPREV1006/`, 여유 공간만 볼 때 `-ShotGuideUITestLongRunInspectOnly`는 `Documents/SOAK301005/`).
- `RideHUDLayoutTests` 지도 축척 간헐 실패(11/26·27·30): 앱이 앞에 없으면 `foregroundMapPrecomputeRequired`로 추정, 원인 미확인.
- 메뉴 스윕 시작이 실행 45분 뒤로 밀린 원인(11/28 [11]) 미확인.
- [18] NEXT1129 첫 `star24`가 1장 뒤 전면 카메라(12 MP)로 바뀜(화면 조작 가능성, 다시 돌려 정상). [18] Photo 장시간 프로브 `photo_dimensions_mismatch`는 4-R PHOTO48FIRST1126.
- 0.5x 보정 끔 "셔터가 안 눌림": [11] 재현 안 됨. 다시 보이면 About 버전과 시각(0.5x 영상·메뉴에서 끈 직후·Dual Aspect·Multi Camera 미확인). `DistortionVariantProbeSession`의 "Cannot Record"는 오류 코드를 버려 원인 불명. [11] GDC 켬/끔 프로브 네 변형 화각이 모두 105.2(이전 켬 106.3·끔 107.8) 원인 미확인.
- CODEREV1107: G1-7·G1-8 사진 PiP 화면 캡처 idle/blank·cadence 검사가 정적 장면을 실패시키는지(`screen_capture_invalid_frame`·`screen_capture_cadence_mismatch`) [18] / G2-24 9:16 사진 크롭 세로·가로 반전 / G2-40 멀티캠 화면 녹화 중 제어 센터로 시스템 녹화를 끊은 뒤 다음 시작이 막히는지 / G3-12 성능 프로브 2회 이상 시 `processing_job_id`가 다른지 / G5-3 멀티캠 렌즈 전환 반복 `stopRunning`/`queue.sync` 지연 / G5-4 독립 HDR→공유 SDR 전환 뒤 `multicam_video_output_pixel_format`과 실제 버퍼.
- 오래된 기기 확인 후보(근거 `ver/`·`git show 1903d9a`): GPS 반올림 수정 [18], 24MP+LUT 경로 [18], Multi Camera HUD role 프로브 정지 [11], 4K120 긴 테이크·발열, Creator 4K60 cadence, 저장 계약(AVC 원본·DualAspect 606×1080·MultiPhoto 순차), [18] 밤샘 때 건너뛴 Speaker/Split·Portrait·MultiPhoto·Video 30회·조합 6개, 스모크 녹화 `CancellationError`, 손 회전 Auto/0°·인물 실루엣·HUD/PIP 저장 배치 [손], 무음 셔터 청취·GPS 이동·continued task 만료·재개, QR→브라우저·조리개 간격·Cinematic 앨범, LAT6025 재측정·60fps+Action.
- 알려진 버그(재현 전): 멀티포토 해상도 선택 무시·인물 회전 시 프리뷰 깨짐, 연사 지연, 큐 대기 중 발열 해제 시 재개 없음·사진 커밋 Task에 백그라운드 task 없음(EDGE1101), PRVCRS1003 간헐 실패, 프로브 `Missing or reused Photos assets`·원본 role 검사 실패, `audio 1 sample PTS` readback 실패 1회, 디노이즈 사본 8비트 읽기·비트레이트 키 없음, 멀티캠 런타임 오류 -11800/-16401 수정 경로 미실행, AirPods 위젯 "신호 대기", [11] 명시 4K+4K 4/10·4K+FHD 17/20. 근거 `git show 1903d9a:test.md`, `5a5ab11`.
- 검토하지 못한 범위: 2026-09-29·10-16 audit·10-19 리뷰 후보 미재검증(`git show 1903d9a:docs/review-2026-10-19/photo-deferred.md`). REVIEW1111 미검토: `BackgroundCompositionCoordinator.swift`, `DeferredPhotoProcessing` 뒷부분, `CameraControlsView`·`OverlayGridEditorView`(패턴 검색만), `SensorEngine/`, `MultiPhotoModeKit/`, Multi Photo 미리보기 순환부, `PiPScreenCaptureFallback.swift`. AUDIT1113 미점검: 작은 화면·글자 확대, 4~6 GB 기종 메모리, 2.5·3·5배 망원 기종, iPad 호환 모드, 탭 초점 좌표 변환, 격자·수평계 회전, 모드 상태·해상도·fps·HDR·손떨림 조합, 발열·저전력 종료, Metal·Core Image 렌더러. PAIDQA1120: Portrait·Cinematic·Creator 고유 경로·사진 LUT·Light·연사는 깊이 못 봄, "Processed only" 정지 후 그레이딩 반복 실패 시 원본 저장.

## 8. 휴면 기능: Merge (MERGEOFF1120)

- 상태: Multi Photo "Merge"(Wide+Ultra Wide를 이어 붙인 큰 사진 한 장)는 11/20 사용자 결정으로 메뉴에서 숨김. `MultiPhotoMergeMode.isOffered = false`이면 저장값·런치 인자도 무시하고 항상 off. 코드·Adjust·미리보기 정렬 파일은 남아 있고 스위치를 `true`로 바꾸면 되살아남. 근거(PHOTORES1119): 광각+초광각 동시 촬영은 두 기종 모두 최대 12MP, [18] 단독 렌즈만 48MP.
- 되살릴 때 남은 일: 이음새(깊이 차이), Adjust 세분화·버튼 44pt, 목표 원 캘리브레이션, 0.5x 보정 끔 연동, 미해결 실기기 확인([18] 배율·MERGEBLK1119), 렌즈 시차(MERGESYNC1113). 기기 확인 기준(코드는 있음):
  - DEVCAL1113 기기 자체 렌즈 보정값을 기본값으로(`DeviceLensGeometry`, `lensGeometrySnapshot()`; 비율은 live→stored→모델 표→FOV→2.0, 중심 오프셋 적용은 `camera.multiPhoto.deviceCentreOffset YES`일 때만): `multi_photo_device_lens_defaults_read`에 기기 비율, `wide_extended_composition_completed`의 `zoom_ratio`가 `device_zoom_ratio`×`adjust_scale`와 일치, `wide_extended_device_check`의 `measured_offset_*` 대 `device_offset_*`로 회전 항 부호 확정(먼 피사체, `used_registration=true`). [11][18] 각각.
  - MERGEHZ1113 Horizon 보정 쌍의 배치·왜곡(자산별 `horizonLeveling`): Horizon 켜고 기울여 찍은 Merge에서 `horizon_roll_degrees`·`horizon_source_long_side` 기록, `used_registration=true`일 때 `shift_x/shift_y`가 수평 촬영과 같은 수준, `measured_offset_*`가 비보정 촬영과 같은 값대.
- 세부 기록: `git show fced24f:test.md`(Merge 절)에 측정·로그 이름·인자(`merge_preview_alignment`, `-ShotGuideUITestMergeAdjustPanel`, `BOKKI_TUNE_ZOOM`, `./Scripts/tune_lens_pair_device.sh` 등). 되살리기 전에 읽는다.
