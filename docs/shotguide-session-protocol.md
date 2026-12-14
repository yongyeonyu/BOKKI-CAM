# ShotGuide 전용 채팅 프로토콜 — SEP0926A01

이 채팅은 ShotGuide만 담당한다. TaptionPlan 등 다른 프로젝트의 파일·Git·빌드·배포·기기 작업은 하지 않고, 필요하면 해당 채팅에 전달할 내용만 만든다.

## 작업 경계
- 저장소 `/Users/u_mo_c/Documents/BOKKI Cam`, 원격 `https://github.com/yongyeonyu/BOKKI-CAM.git` `main`. 옛 경로 `~/Documents/taption cam`은 제거됐다. 옛 경로를 쓰는 명령·문서를 새로 만들지 않는다.
- 구현 `ShotGuide/` + `ShotGuideCameraKit/`·`Packages/`, 테스트 `ShotGuideTests/`·`ShotGuideUITests/`.
- 요청 ID 목록 `temp.md`(git 제외), 남은 작업·실기기 테스트·테스트 현황 [test.md](../test.md), 규칙 [engineering-rules.md](engineering-rules.md), 명령 [development-validation.md](development-validation.md).
- TestFlight: 처리 완료 빌드를 `BOKKI CAM Internal` 그룹(ID `6a07ae25-4122-4f8d-b215-16874a39683b`)에 추가하고 그룹 빌드 목록·테스터 화면 노출까지 readback(TFINT82901, BRNALL1008). 절차는 [testflight-automation.md](testflight-automation.md).
- 세션 운영: 여러 Claude 세션이 같은 체크아웃에서 일하고 세션별 브랜치는 없다. 다른 세션의 파일은 stage·커밋하지 않고 자기 파일만 경로로 커밋한다([engineering-rules.md §12](engineering-rules.md)).
- 멀티카메라는 HW only 기본, SW + HW는 명시 선택 시에만. 선택·적용·미지원 사유·실기기 결과를 따로 기록(MCOPT82901).
- 실기기 사용: 대표님의 현재 승인 범위에서 설치·실행·로그·자동 촬영 시험을 진행한다. 실제 파지·에어팟 착용·사용자 화면 수락처럼 자동화가 대신할 수 없는 조작만 요청한다. 진행 중인 녹화·PhotoKit 삭제는 먼저 상태를 읽고 보존한다.
- `SIMRUL1003`: 두 실기기 검증이 기본, 시뮬레이터는 사전 확인 뒤에만. 기준은 [engineering-rules.md §10](engineering-rules.md#10-실기기-기본시뮬레이터-사전-확인과-폐기--simrul1003).

## 유지할 제품 결정
- 출시 우선순위(11/4): Stop 직후 사진·영상 저장이 먼저다(30분 Multi Camera도). 그걸 못 지키는 기능은 끈다. 기능 순위 1 Multi Camera, 2 Horizon, 3 Action, 4 LUT, 5 HUD, 6 Enhanced Mic(AirPods 녹음은 따로 높음). 기능이 부딪히면 높은 순위를 지키고 낮은 쪽을 끄자고 제안한다. 해상도·FPS를 스스로 낮추지 않는다(CRITFL1005). 기기 기준은 iPhone 11 Pro가 최소, iPhone 18 Pro Max가 최대 사양(기종별 규칙은 [device-feature-table.md](device-feature-table.md)). 방향: 카메라는 원본과 설정 데이터를 남기고 사후 처리는 BOKKI Filter로 옮긴다.
- 판매 방식(RELPAID1128, 11/28): App Store 유료 다운로드 US$4.99. 무료 체험·인앱 구입·앱 안 구매 화면·접근 잠금은 없다(PAY1120 폐기).
- 마지막 모드·모드별 JSON 복원, 앱 시작 시 수평고정 OFF.
- 사진 수평고정은 기기 방향을 따르고, 영상은 활성화 시점 방향 유지.
- 수평고정: 4:3 기본(Video는 1:1도 허용), 활성화 시 초광각·최대 지원 해상도·그 해상도의 최대 FPS, 이후 수동 변경 허용. 요청값과 적용값을 구분 표시.
- 기기 실제 렌즈 배율 표시, 물리 망원 유지, 다른 렌즈로 조용히 대체 금지. 셀카 미러링 기본.
- 원본 우선 Photos 저장, 보정본은 별도, 원본 삭제 금지. 처리 큐 완료 항목 자동 제외.
- 사진 수평고정과 Live Photo는 동시에 켜지지 않는다(PHHZLV2801).
- 공간 비디오 모드는 목록에서 제외(SPTDEL2801).
- 파노라마 촬영 기능은 제거(PANDEL1001). legacy pano 저장값은 Photo로 복원하며 기존 사진은 보존한다.
- Action 모드는 실제 지원 API/포맷 기반이며 Apple 카메라와 같은 성능이라고 선언하지 않는다.
- Video의 LUT ↔ Action은 함께 켜지지 않는다: Action을 켜면 LUT를 끄고, LUT를 고르면 Action을 끈다. 손떨림 On은 LUT와 공존하고, 실제 보정이 되는 형식에서만 미리보기 LUT가 빠진다(LUTON1108).
- 영상 LUT는 실시간 그레이딩만 고를 수 있다(VIDLIVE1112). 예외는 그림 효과 8개(Brussels·Florence·Mumbai·Rio·Mexico City·Montreal·Cape Town·New York): 일반 Video에서 원본으로 녹화한 뒤 정지 후 그레이딩한다. Naples는 사진 전용. 실시간 LUT 촬영은 LUT 전 원본을 남기지 않는다.
- night_glow LUT 이름은 Bangkok.
- LUT 이름(11/26): Otaru·Nice·Naples·Tromso를 확정한다. 이름은 BOKKI Filter와 같게 유지한다(11/26 두 앱의 id·이름 53개 일치).
- LUT 이름 예외(11/24, DECIDE1124): Maldives·Bali·Santorini·Jeju는 도시 이름이 아니어도 그대로 둔다(LUTNOCN1031의 중국 도시 금지는 그대로).
- RAW·Log(11/24, IMPL1124): Natural 하이라이트 부스트 0.3(실측 뒤 재조정 가능), Bayer RAW 없는 렌즈는 1x 광각으로 자동 전환하고 알림, 휘도 NR은 저장 형식 메뉴의 `Noise Reduction` Off/Low/Medium/High(0/0.05/0.1/0.2), DNG는 별도 Photos 자산. 스택은 UI 없이 런치 인자만, 스택이면 자체 엔진 현상, DNG는 기준 프레임 1장, 레시피는 Exif UserComment. 자체 Bayer 엔진은 선택 UI 없이 기본 Apple 엔진(노이즈 제거·음영 보정 전까지), 48MP는 타일 처리. Apple Log는 UI 없이, Log 원본 모니터링 예외(VIDLIVE1112) 유지, Log 굽기는 라이브(4:2:2 그레이딩), 구운 Log 색역 Display P3.
- Light 효과 순서(11/26): 인물 사진은 효과 뒤에 배경 흐림을 적용하는 지금 순서를 유지한다.
- Light 미리보기(11/27, LIGHTPREV1127): Photo·Portrait 뷰파인더도 저장 사진에 넣을 Light(시네마 포함)를 보여 준다. RAW와 Multi Photo는 보여 주지 않는다.
- Light 효과 범위(11/28): Live Photo 움직임 영상에는 넣지 않고, 녹화 중 찍는 사진에도 넣지 않는다. Multi Photo 패널의 Light 그림은 참고 사진이며, 처리 대기열에 Light 단계를 따로 표시하지 않는다.
- 연사(11/28): 1.0.4에서 사진 모드 셔터 길게 누르기를 연사로 바꾼다(사진 모드 Quick Take는 없앤다).
- 영상 HDR(11/29): 1.0.3은 녹화 영상이 HDR이 아니므로 공개 문구에서 영상 HDR 표현을 뺀다. 실제 HDR 저장은 1.0.4.
- Horizon 저장 해상도는 ±15° 크롭 뒤 4:3(1514×2018) 그대로 둔다.
- Dual Aspect 전면 칸은 기본으로 화면·저장 모두 미러, 칸별 미러를 끄면 그 선택을 유지한다(FRMIR1108).
- Multi Photo: 망원 없는 기종은 있는 후면 렌즈 2개로 연다(TWOLENS1114). Multi Photo Merge(합성)는 숨겼다(MERGEOFF1120, `MultiPhotoMergeMode.isOffered = false`). 코드는 남아 있어 `true`로 되돌리면 다시 열리지만 제공 기능으로 설명하지 않는다. 합성이 켜졌을 때 Processed + 합성 촬영은 합성본 + 역할별 사진 3장 모두 결과물이다(MPOUT1112).
- 런타임 오류 복구(RECSESS1126, 11/26): Photo·후면·비율·Live Photo 폴백은 이번 실행에만 적용하고 다음 실행은 사용자가 고른 설정으로 연다. 사용자가 복구 화면에서 모드·카메라를 직접 바꾸면 그 선택을 저장한다.
- 저장 공간: 남은 공간 500 MB 미만이면 녹화를 시작하지 않고, 녹화 중 200 MB 아래면 멈추고 저장한다. 안내는 OK 버튼 있는 알림창(STORAGE1114).
- 위치 태그는 기본 켜짐, 설정의 `Location Tagging`으로 끌 수 있다. HUD 지도는 유지하고 수집 데이터로 선언하지 않는다(타일 요청은 처리방침 본문에 설명, LISTURL1116). 법적 고지는 설정 맨 아래 About 한 줄. "Calibrate with BOKKI Chart" 메뉴는 그대로 둔다(11/14).
- PostHog 수집(PHG1208A01, 12/8 대표 지시, 11/16 POSTHOG1116·11/26 ERRSEND1126의 "오류만"을 대체): 오류·크래시 Logs는 그대로 두고, 익명 사용 Events를 닫힌 목록으로만 보낸다(`ShotGuide/ProductUsage.swift`가 원본). `app_open`(launch_ms·is_first_open·entry) / `screen_view`(camera·settings·gallery·calibration·creator_prompt·about, from_screen·stay_ms) / `feature_used`(mode select, record start·stop·cancel+mode·codec·resolution·fps·duration_bucket·dropped_frames_bucket, photo capture, lut select·clear+`lut_kind`, quality resolution·fps·codec, camera_setting wb·stabilization·grid·horizon·aperture, calibration start·grid_received·result_shown, save photos, timer) / `perf`(first_preview·record_start·save_photo·save_video). 모두 `app: bokki-cam`·`schema: 1`·build_channel, 사람 프로필·GeoIP 끔. 보내지 않는 것: 사진·영상, 파일 이름·경로·URL, 위치, 입력 글, 기기 이름, LUT 이름(종류만), 세션 리플레이·자동 화면·생명주기·요소 상호작용. 키를 걸러 내는 규칙은 `ProductDiagnosticsRedactor` 하나. 앱에 없는 것: 고급 설정 화면(설정 패널에 합쳐짐), Files·공유 저장 동작(그래서 `save files·share`는 안 나감). 고지는 앱 About·`docs/app-support-privacy.md`·`PrivacyInfo.xcprivacy`, App Store 개인정보 라벨은 대표가 입력.
- 하지 않음(11/5): ProRes RAW, 사진 브라케팅, 스마트 프레이밍 추천, Edge Light, 시네마틱 사후 초점 편집, 외부 USB-C 카메라, 음악 틀고 녹화, HDR 저장 중 SDR 뷰파인더, Multi Camera 녹화 중 LUT 미리보기 끄기.
- 2026-12-14 확정 결정(`KR102114`·`W3CLEAN1214`·`GRILLDEC1214`): 한국 감성 10종 도시 룩(Jeonju·Gangneung·Geoje·Suncheon·Mokpo·Gyeongju·Yeosu·Gunsan·Chuncheon·Pohang)과 64종 장면 태그 공개 API(`CameraLUTPresets.sceneTags(for:)`) 확정. 실험용 `CaptureEngine` V2는 은퇴하고 프로덕션 서비스를 점진 개선한다. LUT 저널 형식은 `packedValues` 단독 유지(옛 `values` 중복 기록 안 함). Creator `Presentation` 전환은 Prompter 빠른 메뉴(`CameraDualPreviewLayoutBar`)만 남기고 Display settings에서 제거한다(`UIMIN1017A`). A13 이하는 시네마 영상을 1080p로 제한한다(`NEXT1126`). `PROVIDSTOR1124`는 새 설정 버튼을 추가하지 않고 4:2:0 포맷에서 ProRes→HEVC 폴백 시 상태 배너(`.cameraUserNotice`)만 표시한다. `dualCapture` 비디오 writer는 첫 ready 프레임 시점에 `startSession(atSourceTime:)`을 시작해 선두 ~100 ms 검정을 방지한다.

## 이름·식별자
- 번들 ID는 `com.taption.shotguide`(ASC 레코드 `6804921457`, 1.0.3 트레인)로 유지하고 출시 뒤 다시 정한다(TFREV1026A, 11/8 결정). 레코드의 번들 ID는 바꿀 수 없고(애플 90055), 새 레코드는 API로 못 만든다. iCloud 컨테이너 `iCloud.com.taption.shotguide`, BGTask 식별자, 컨트롤 kind도 이 번들과 한 묶음이다(`CameraDiagnostics.containerIdentifier`는 entitlements와 같아야 한다).
- 바꾸지 않는 내부 이름: 타깃·모듈 `ShotGuide`(테스트의 `@testable import`·`TEST_HOST`가 깨짐), 메타데이터 키 `mdta/com.taption.shotguide.capture`, `UserDefaults` 키(바꾸면 사용자 설정 초기화), 사진 파일명 `ShotGuide-…`(중복 저장 방지·복구가 이 이름으로 찾음), iCloud 로그 폴더 `ShotGuideLogs`. 사용자에게 보이는 이름은 `CFBundleDisplayName = BOKKI CAM`, 앨범 "BOKKI CAM".
- 폴더·프로젝트(`BOKKI CAM.xcodeproj`)·GitHub 저장소 이름은 BOKKI로 바꿨다. 옛 YYY CAM 소스는 `archive/YYY-CAM-legacy/`(병합하지 않음), 지원 사이트는 `site/`.

## 운영
- 사용자 요청 → ID·temp.md 기록 → 구현 → 빌드·설치 → 검증 → 보고. "그냥 해"로 승인된 범위는 다시 묻지 않는다.
- 애매한 기능·UI는 번호 선택지로 묻는다. 확정된 결정은 다시 묻지 않는다.
- 기존 사용자 변경과 다른 채팅 변경을 보존한다. 리셋·강제 삭제·휴지통 비우기를 하지 않는다.
- 보고는 한국어 존댓말, 결론 먼저, 실행 명령과 산출물 경로를 함께 남긴다.
