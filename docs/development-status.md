# ShotGuide / YYY CAM 개발 현황 — 2026-10-02

## CLNINS1002 — main 반영·아이폰11/18 개발앱 설치 (2026-10-02)
- 아래 지도 HUD/프롬프터 작업을 소스 커밋 `5a571ac`으로 main에 commit·push. Debug BUILD SUCCEEDED 후 동일앱을 아이폰11 Pro/18 Pro Max에 설치·일반 실행하고 앱목록 readback 확인. 이전 섹션의 “미커밋 로컬 개발본” 표기는 해당 작업 완료 시점 기록이며 현재는 main반영 완료.
- 설치앱은 개발용1.0.2(11). TestFlight/심사의 기존1.0.2(11)과 소스가 다르며 이번 요청으로 TestFlight 업로드는 하지 않음. 앱데이터 삭제 없이 업데이트 설치.
- 18 대본 재배치 처리시간은124,000자 기준21.843→9.430ms 중앙값(56.8%감소), 초기준비21.714→21.732ms로거의동일. 동일기기 Debug/7회측정/thermal0. UI자동화는활성화시간초과로본문0건, 18전체기능통과주장없음.
- 명령·설치/실행JSON·앱binary hash: `/private/tmp/SG2801-devlogs/CLNINS1002/`. 벤치마크 원자료/한계는 test.md PRMBEN1002 및 `/private/tmp/SG2801-devlogs/PRMBEN1002/benchmark-comparison.json`.


## 로컬 개발본 — PRMBEN1002 5줄 프롬프터·재생 중 스와이프 (2026-10-02)
- 현재 줄을 중앙 3번째 칸으로 강조하고 앞뒤 2줄씩 표시. 재생 중 위/아래 스와이프 시 재생 유지, 정지 중 이동 시 정지 유지. 처음/끝의 빈 칸은 유지. 가독성을 위해 읽기 영역 55%로 확대하고 수평계·격자는 카메라 영역 안에 배치.
- 대본 문장 분해 캐시 및 줄 경계에서만 깨우는 재생 예약 적용. 패키지 16/16, iPhone11 세 방향 5줄/스와이프 및 기존 제어 UI 2/2, 최종 화면 보정 후 UI 1/1 PASS. 명령/로그/캡처: `test.md` PRMBEN1002, `/private/tmp/SG2801-devlogs/PRMBEN1002/`.
- iPhone18 전후 단위 벤치마크 각각1/1 PASS(재배치56.8%감소). UI 자동화 활성화 시간초과로 UI 전후비교 미완료. 물리 회전 센서·녹화 저장 검증 및 배포와 구분. 이 개발본은 미커밋이며 TestFlight/심사 1.0.2(11)에 미포함.


## 로컬 개발본 — PRMCEN1002 중앙 문장 프롬프터 (2026-10-02)
- 현재 읽을 구간을 중앙에 강조, 긴 문장은 화면 길이에 맞춰 분할. 설정 속도 자동 진행·리허설·일시정지·이전/다음·처음부터·진행 번호·편집 진입. 마지막 구간 중앙 정지. 기존 대본/설정 및 가로 하단 배치 유지.
- 문장/재생 정책은 CameraOverlayCore, 화면은 CreatorTeleprompterReader로 분리. 패키지13/13, iPhone11 새 UI/배치 회귀2/2와 최종 읽기UI1/1 PASS. 세로/가로양방향·큰 글꼴·외부 메뉴 터치 확인. 세부 명령/실패 이력/미리보기: test.md PRMCEN1002, `/private/tmp/SG2801-devlogs/PRMCEN1002/commands.txt`.
- 실제 녹화 중 조작/저장본 및18 검증은 별도. MAPNEO1002/PRMBTM1002와 함께 미커밋 로컬 Debug 개발본이며 TestFlight/심사1.0.2(11)에 미포함.


## 로컬 개발본 — PRMBTM1002 가로 프롬프터 하단 (2026-10-02)
- Creator 가로 양방향은 보는 방향의 하단35%를 프롬프터에 배치하고 카메라 영역을 분리. 세로 top/bottom/side 저장 설정 유지. CameraOverlayCore 정책으로 계산하며 기존 콘텐츠 회전과 연동.
- 패키지8/8·아이폰11 UI1/1(4배치) PASS, 양쪽 가로 screenshot 확인. 기기 UI 테스트의 방향 override 사용; 실제 손 회전 센서/녹화 저장/키보드 회전 검증과 구분. 명령·artifact: test.md PRMBTM1002, `/private/tmp/SG2801-devlogs/PRMBTM1002/commands.txt`.
- MAPNEO1002와 함께 미커밋 로컬 Debug 개발본. TestFlight/심사 1.0.2(11)에 미포함.


## 로컬 개발본 — MAPNEO1002 네온 지도·HUD 정렬 (2026-10-02)
- 지도 스타일 로드 플래그 때문에 GPS center가 0,0에 머물던 경로 수정. 실제 OpenFreeMap 도로18개 확인, 파란 네온 도로/건물/지명 적용, 기존 전체 폭·상단 투명 fade 유지. 저장 snapshot 캐시에 스타일 해시 반영.
- CameraUI 정책으로 위젯 중심이 화면 중앙 이하이면 왼쪽, 초과하면 오른쪽 정렬. live/export 제목·강조선·수치에 공통 적용. HUD 이동 중 resize handle 재판정으로 드래그가 멈추던 결함도 수정.
- iPhone11 Pro 단위/통합14/14, 저장 HUD 픽셀15조건, 최종 실제 카메라 UI1/1 PASS. 실제 미리보기 `/private/tmp/SG2801-devlogs/MAPNEO1002/preview-iphone11.png`. 서울 시청 GPS/속도 fixture + 실제 지도 타일이며 실제 GPS 이동·Photos 저장 영상 검증은 아님.
- 첫 테스트가 기존 HUD 저장 배치를 초기화하는 부작용 발생(원래 배치 백업 없음). fixture 저장 차단 수정 후 최종 전후 전체 설정 변경0 확인. 상세 이력·명령은 test.md MAPNEO1002 및 같은 artifact 디렉터리의 commands.txt/preferences-readback.json.
- 이번 변경은 미커밋 로컬 Debug 개발본. 아래 배포 완료된 TestFlight/심사 1.0.2(11)에는 미포함.


## 현재 App Review / TestFlight — TF1021002A (2026-10-02 17:40 KST)

- **1.0.2(11) 재심사 제출 완료, WAITING_FOR_REVIEW**. 제출 `ddbe7a1d-2908-455f-8bcd-626e7a56b4a8`, 앱/버전/빌드 API와 웹 표시 일치. 기존1.0.1(10) 심사 대기 제출은 사용자 요청으로 회수하고 기존 빈 IOS 초안을 재사용했다. 승인 후 자동 출시(AFTER_APPROVAL)는 유지한다.
- 배포 소스 main `6bf811b`: MODBEN1002 전환 최적화·공유 Dual Aspect 렌즈 판정과 버전1.0.2(11)를 commit/push. 최종 기록은 후속 main 커밋이며 test.md TF1021002A/final-readback.json으로 최종 clean을 확인한다.
- TestFlight 빌드 `e5aeff31-df3e-4360-b970-464a57f42362` VALID/IN_BETA_TESTING. ShotGuide Internal API·웹 빌드 목록 테스트 중, 테스터 화면 설치됨1.0.2(11) 확인. 각 기기 실촬영/저장본 검증과 구분한다.
- HealthKit/심박수 제거를 심사 Notes에 명시하고 정확한 GET·웹 확인. 앱·확장 archive/IPA 건강 API/권한/링크/entitlement0, iPhone 전용/Watch 없음/배포 서명 정상. 배포 입력317파일 drift0. 한·영 설명/스크린샷6개씩/연락처/로그인 정보 보존. whatsNew는 ASC 상태상 수정 불가하여 TestFlight 테스트 설명·심사 Notes에 반영했다.
- MODBEN1002 아이폰11 Pro 대상30테스트와126회 모드 전환/연속9회 성공 소스와 일치. 저장 촬영·장시간 테스트·앱 시작 시간·18 전환 성능은 추가 검증으로 남는다. 실행 명령과 artifact는 test.md TF1021002A 및 `/private/tmp/SG2801-devlogs/TF1021002A/commands.txt` 참조.

## iPhone 11 모드 전환 검증 — MODBEN1002 (2026-10-02)
- 개발본에 공유 Dual Aspect의 잘못된 warm 렌즈/표시 그래프 수정, 같은 물리 single 세션 재사용, warm 프레임/출력 구성 합치기 반영. 전환/행렬 정책은 CameraInteractionKit, 실제 멀티캠 포맷 재사용 판정은 MultiCameraModeRuntime에 분리. HW only 기본 유지.
- 7엔진 모드42방향×3회=126회와 연속 요청9회 통과, 기준9건의 단일/공유 렌즈 불일치→0. 실제 UI6표시 모드·메뉴/부분 실패 복구/Video 재진입3/3, 앱 단위5/5, 패키지21/21. 최종 진단에서 멀티캠 구성 재사용3회(준비 전환 포함), 실패/timeout0.
- 실측 중앙값: 전체892→836ms, Multi Camera→Creator1295→642ms, Dual Aspect→Photo1161→865ms. p951291→1163ms. 같은 계열 전체 중앙값은544→674ms로 증가한 조합도 있으며, 렌즈 오류 수정·상이한 발열 분포를 고려해 모든 전환 속도 개선으로 일반화하지 않는다. 350/600ms 목표는 일부 미달. native 첫 화면 시간/저장 촬영/18/앱 시작 시간은 이번 검증 범위 밖.
- Debug 개발본을 아이폰11에 설치·검증 후 일반 실행. 검증된 소스는 후속 TF1021002A에서 main6bf811b 및 TestFlight1.0.2(11)에 포함했다. 아래 TestFlight10 기록은 이전 배포 이력이다. 근거·전체 명령: test.md MODBEN1002 및 `/private/tmp/SG2801-devlogs/MODBEN1002/comparison.csv`, `commands.txt`, `verified11-matrix.xcresult`, `verified11-ui.xcresult`.

## 이전 App Review / TestFlight — TFRVW1002A (2026-10-02)
- **1.0.1(10) 재심사 제출 완료, WAITING_FOR_REVIEW**. 기존 제출694162e0-4fc7-4130-aba3-fac5d0e42440의 거절 항목을 resolved 처리하고2026-10-02 14:13 KST 재제출. API와 웹의 제출 항목1.0.1(10)·심사 대기 표시 일치. 승인 후 자동 출시(AFTER_APPROVAL)는 유지했고 별도 메시지 회신은 전송하지 않았다.
- TestFlight 신규 빌드 `2bdddfc4-0962-48d5-940c-301924d8d854` VALID / IN_BETA_TESTING. ShotGuide Internal 연결204·API 그룹 목록·웹 빌드1.0.1(10) 테스트 중·테스터 화면의 설치됨1.0.1(10) 표시 확인. 두 iPhone 각각의 다운로드/촬영 통과를 의미하지 않는다.
- 배포 소스 main `ad68ab4`: 검증된 심박수·HealthKit 제거 및 빌드10을 알려진22파일만 커밋·정상 push. 앱/Controls/Capture 버전1.0.1(10), iPhone family=[1], Watch 미포함, 배포 서명 유효. 최종 archive와 IPA의 HealthKit/CareKit 링크·건강 API·사용 권한 키·서명 HealthKit entitlement0, 앱 binary/dSYM UUID 일치. 소스297파일 해시 drift0.
- 심사 Notes는 HealthKit/심박 기능 제거·남은 Core Location/Core Motion HUD 설명으로 교체해 정확한 GET 및 웹 readback. 한·영 앱 설명의 HUD 범위도 정정. 심박142BPM/Apple Watch가 있는 이전 HUD 스크린샷은 원본 PNG/manifest를 보존한 뒤 각 언어 갤러리에서 제외(7→6), 다른 이미지 ID/순서 보존. 연락처·로그인 필요 여부·출시 설정은 변경하지 않았다.
- App Store의 whatsNew 수정은409 STATE_ERROR로 적용 불가. 변경 내역과 검증 한계는 TestFlight 테스트 설명에 저장/GET 확인했다. 별도 심사 취소·새 빈 초안 생성·기존 빌드 만료 처리는 하지 않았다.
- HKDEL1002A의 계약44/44·iPhone18 unit14/14·카메라 제한/합성 GPS UI1/1 근거를 재사용. 새 TestFlight10의 실제 GPS 수신·장시간 촬영·저장본 기능 검증은 별도 대기. 완료 배포 항목만 temp.md에서 정리하고 기록 문서를 후속 main 커밋·push한다.
- 명령/산출물: test.md TFRVW1002A, `/private/tmp/SG2801-devlogs/TFRVW1002A/commands.txt`, archive/export/IPA, HealthKit 검사 JSON, group-builds/group-testers UI 기록, review-submitted-readback.json 및 review-submitted.jpg. 최종 Git SHA/clean 확인은 final-readback.json을 따른다.

## HealthKit 제거 구현·검증 — HKDEL1002A (2026-10-02)
- 심박수 provider·Apple HealthKit 권한/entitlement/컴파일 조건·대시보드 위젯·영상 렌더링·telemetry 심박 필드 제거. GPS·지도·속도·고도·거리·기울기·가속도와 카메라 자원 진단 모듈은 유지.
- 이전 layout의 폐기 widget ID를 건너뛰어 다른 위치/크기 설정을 복원하고, 이전 처리 journal은 심박 필드를 무시하여 작업/원본 경로를 유지한다. HUD journal 백업 제외는 GPS HUD 전체에 적용해 이전 보호를 유지한다. 기존 원본/저장 영상 파일은 변경하지 않는다.
- 계약44/44·iPhone18 unit14/14·UI1/1 PASS, Release BUILD SUCCEEDED. 앱/두 확장의 Debug·Release HealthKit/CareKit 링크·건강 API 심볼·권한 문구·서명 HealthKit entitlement 모두0, codesign 유효. 18 제거 Release 개발본 설치/일반 실행 성공. UI는 카메라 제한 + 합성 GPS fixture이며 실촬영/실제 GPS 검증과 구분. 최신 로그 복사는 소켓 종료로 실패해 ready 판정에 사용하지 않았다.
- HKDEL1002A 구현 완료 당시에는 미커밋/미배포였고, 이후 TFRVW1002A에서 main commit/push·TestFlight10·심사 빌드 교체/재제출 완료. 기존 TestFlight9와 새 제거본10을 구분한다. 구현 명령·근거: test.md HKDEL1002A, /private/tmp/SG2801-devlogs/HKDEL1002A/commands.txt 및 final-readback.json.

## 이전 TestFlight — TFBUP1001E (2026-10-01)
- **1.0.1(9)** Release archive/export/upload 성공. ASC 신규 빌드 `f16f2b4a-582c-4344-a690-d8d5746e44e8` VALID / IN_BETA_TESTING, ShotGuide Internal 연결 POST204 및 API 그룹 목록·기존 테스터1명 확인.
- 배포 소스 `dd49d23`: 파노라마 제거·초기 프레임 준비/Photo Horizon 수정·상단 팝업·모서리 버튼·지도 HUD 폭/fade 포함. 앱/Controls/Capture 버전9, iPhone 전용·Watch 미포함·배포 서명 유효. 앱 dSYM과 binary UUID 일치. 기존 개발본 기능 검증과 새 TestFlight 실사용 확인은 구분한다.
- 테스트 내용 저장/readback 완료. 2026-10-02 재로그인 후 그룹 빌드1.0.1(9) 테스트 중·그룹 테스터 설치됨1.0.1(9) 웹 화면 확인. TFINT82901 배포 검증 완료, TFBUP1001E를 temp.md에서 제거. 두 iPhone 각각의 다운로드/기능 통과는 이 집계 표시와 구분한다.
- 명령/산출물: test.md TFBUP1001E, /private/tmp/SG2801-devlogs/TFBUP1001E/commands.txt, archive/IPA 및 ASC readback JSON.

## Git 정리 이력 — MAINPS1001 (2026-10-01)
- 구현 커밋 `ec40ba9`: 기존 미커밋 ShotGuide 변경 28개 파일을 main에 반영하고 `git push origin main` 성공. HEAD·origin/main·원격 refs/heads/main 일치 및 작업 트리 clean 확인. 이 문서 변경은 후속 결과 기록 커밋으로 반영한다.
- 포함: 파노라마 제거, iCloud 로그 기반 초기 프레임 준비·Photo Horizon 전환 수정, 세션 output 수명 보호, 상단 팝업·미리보기 모서리 버튼·지도 HUD 전체 폭/fade 및 관련 테스트/기록. 검증 소스 해시 일치, 계약42/42·iOS 회귀9/9·아이폰18 UI3/3·기기 Debug 빌드 성공 근거 재사용.
- MAINPS1001 완료 당시 TestFlight는 기존 1.0.1(8)이었으며 배포 후 지도/모서리 버튼/파노라마 제거/iCloud 수정은 아직 업로드하지 않았다. 이후 빌드9 배포는 TFBUP1001E 기록을 따른다. 장기 크래시·촬영 저장본 검증 대기는 유지한다.
- 최종 Git readback/명령: test.md MAINPS1001, /private/tmp/SG2801-devlogs/MAINPS1001/final-readback.json 및 commands.txt. 사용자 자료·설정·기존 미완료 temp.md 기록 보존.

## TestFlight 배포 상태 — TFBUP1001D (2026-10-01)
- TestFlight **1.0.1(8)**: Release archive/export/upload 성공, ASC VALID / IN_BETA_TESTING. ShotGuide Internal 그룹에 추가했으며 API·웹 그룹 빌드 목록·테스터 접근 화면 확인 완료. 팝업/시작 시간/반복 모드 전환 테스트 내용 저장 완료. 근거: `test.md` TFBUP1001D, `/private/tmp/SG2801-devlogs/TFBUP1001D/`.
- 포함 변경: 검은 반투명 공통 팝업(POPDES1001), 상단 메뉴 바 아래 배치(TOPPOS1001), 보관함 복구/조회 대기를 프리뷰 ready 이후로 이동(BOOTSPD001), 세션마다 capture output 새 생성 및 이전 output 유지(CRASH1001A).
- 배포 소스: main `81ea036` 위 당시 미커밋 변경. 앱/확장 빌드 번호 8, source.patch/source-manifest.json으로 배포 입력 보존. TFBUP1001D 당시 커밋·push는 수행하지 않았으며, 후속 Git 정리는 MAINPS1001 기록을 따른다.
- iPhone 전용 UIDeviceFamily=[1], Watch 미포함, 앱/Capture/Controls 1.0.1(8) 및 배포 서명 확인. App Review 제출 상태는 이번 작업에서 변경하지 않았다.
- 검증 한계: UI simulator 2/2 및 11 Pro Debug 설치·시작 측정 근거는 해당 ID 기록 참조. 테스터의 기존 설치 표시는 1.0.1(7); 두 폰의 TestFlight(8) 다운로드·팝업 손조작·iOS27.2 크래시 반복 재검증은 미확인.
- 배포 이후 로컬 수정 MAPHUD1001: 지도 HUD 기본 폭100%, 상단40% 완만한 alpha fade, 지도를 수치 HUD 뒤로 배치. unit10/10·UI2/2·기기 Debug 빌드/11 설치·실행 확인. 실제 카메라/저장 영상은 별도 대기이며 현재 TestFlight8에 이 수정은 없다. 근거 `test.md` MAPHUD1001.

## PANDEL1001 / ICDBG1001A — 파노라마 제거·iCloud 로그 수정 (2026-10-01)
- 파노라마 모드/기능 제거: 목록·기기 지원 판정·직접 설정 차단, 이전 pano 시작값은 Photo로 복원. 앱 엔진·타이머·guide·셔터 상태 및 PanoramaModeKit 앱 의존성 제거. 기존 사진과 legacy 설정 decoding은 보존한다. 기기 바이너리의 PanoramaCaptureEngine/Guide/OpenCVBridge 심볼0개 확인.
- 최신 iCloud21:31/21:32 로그에서 Photo 시작 시 LUT 로드 이후 프레임 요구가 바뀌어5초 기다리고 fallback하는 결함 확인. 저장 LUT 선택값으로 프레임 수요를 먼저 결정하고 준비 판정 전에 sink를 동기화했다. Photo Horizon 전환도 정지 후 구성하며 준비 중 프레임 정지를 영구 native fallback으로 남기지 않는다.
- 계약42/42·iOS 회귀9/9·아이폰18 실기기 UI3/3 PASS. 제공 모드7개 cinematic/video/dualCapture/multiPhoto/creator/photo/portrait 순회, Photo Horizon3회 ON/OFF, legacy pano→Photo3회 재실행 확인. 일반 실행 성공. 최종 진단6세션에서 first-frame timeout/runtime error/Photo fallback0건, Horizon 정지 후 구성6회 확인. 이전 pano→Photo3회 시작 요청→ready355~365ms(중앙값359ms), 일반 실행325ms. OS 전체 launch/Release 전후 비교와 구분한다.
- 미디어 서비스 -11819는 업로드 로그에서 복구 성공했으며 새 SIGABRT 스택은 없다. 장기 크래시 소멸·저장 사진/영상 검증과 단기 UI 회귀를 구분한다. 현재 TestFlight1.0.1(8)에 이 수정은 없다. PANDEL1001/ICDBG1001A 완료 시점에는 commit/push/배포 미실행이었으며, 후속 Git 정리는 MAINPS1001 기록을 따른다.
- 명령/근거: test.md PANDEL1001/ICDBG1001A, /private/tmp/SG2801-devlogs/ICDBG1001A/ 및 PANDEL1001/.

## FLTCRN1001 — 미리보기 모서리 설정 버튼 / iPhone18 실기기 검증 (2026-10-01)
- 로컬 수정: 영상 경계 안쪽4pt/44pt 설정 버튼. 단일 모드·멀티캠·Dual Aspect·멀티사진 공통 적용, 위아래 분할의 하단 영상은 오른쪽 위 모서리. 멀티사진은 영상 내부로 이동하고 HUD 활성화 중 터치 우선순위를 보완. Creator canvas 위치/safe-area 원점을 실제 native pane와 맞췄다.
- iPhone18 Pro Max(iOS27.2beta) Wi-Fi 연결 및 실제 XCUITest 본문 실행. 8개 제공 모드 cinematic/video/dualCapture/multiPhoto/creator/photo/portrait/pano의 총12회 순회에서 graph idle·메뉴 열기/닫기·foreground PASS. 멀티사진4레이아웃×3영상 버튼 위치/터치/설정 PASS, Dual Aspect 두 live preview/해상도 메뉴 PASS. Creator 최종 앞/뒤 native pane 기준4pt 위치·메뉴 PASS. 최신 Debug 설치 및 일반 실행 성공.
- 회귀: simulator 전체11개 유지 pipeline 모드의 촬영 컨트롤/렌즈 rail·단일 미리보기 버튼, Dual Aspect 경계, 멀티사진4레이아웃, Photo90° 회전 PASS. 멀티캠5레이아웃/각2개 센서 버튼·센서 선택도 Health sheet/안내 alert를 끝낸 조건에서 PASS. 관련 simulator5항목 각각PASS이며 Creator native pane은 실기기 전용으로 구분. 세부 결과/실패 이력은 test.md FLTCRN1001을 따른다.
- 진단 참고: 18 Debug UI 순회 request→ready12표본 중앙값713.65ms, 범위387.63–3070.25ms. 기존 성능 개선이나 저장 기능/장기 크래시 재현 통과와 구분한다. 실제 촬영 저장본은 이번 UI 검증에서 생성하지 않았다.
- 근거/실행 명령: test.md FLTCRN1001, /private/tmp/SG2801-devlogs/FLTCRN1001/. 현재18은 로컬 Debug 개발본이며 TestFlight1.0.1(8)에 FLTCRN1001/MAPHUD1001은 미포함. FLTCRN1001 완료 시점에는 commit/push/배포 미실행이었으며, 후속 Git 정리는 MAINPS1001 기록을 따른다.

## 이전 배포 상태 — TFBUP1001A (2026-10-01 당시)
- 배포 소스 커밋 `49e0dba`: FIXRV3001A 리뷰 수정 4건, 회귀 테스트, 빌드 번호 1.0.1(5) 반영. 정상 push 완료. 기존 Kiro 모델 설정 변경도 보존하여 커밋했다.
- App Review: 1.0.1(4), WAITING_FOR_REVIEW(API 확인). 이전 1.0.1(2)는 거절되었으며 HealthKit 심사 대응은 HKRETRY3001 기록을 따른다.
- 1.0.1(5): Release 업로드·ASC VALID·ShotGuide Internal 그룹 빌드 목록 및 테스터 화면 노출 확인 완료. 두 iPhone에는 Release 개발본(5) 설치, 11 실행 확인, 18 실행은 잠금 해제 대기. TestFlight 앱 다운로드와 실사용 기능 통과는 별도 확인한다. 근거: `test.md` TFBUP1001A.
- FIXRV3001A: 패키지 7/7, 시뮬레이터 4/4, iPhone 11 Pro 4/4 통과. 실제 Apple Watch 심박/화면 수평계/기존 journal 마이그레이션은 별도 검증 대기.
- 아래 2026-09-29 섹션은 당시 이력이다. 현재 Git·배포 상태로 사용하지 않는다.

## 출시 (2026-09-29 당시)
- App Store 1.0.1(2): 2026-09-28 16:53 KST 심사 제출, 승인 후 자동 출시. 앱 6804921457. 상태는 ASC에서 다시 확인한다.
- 제출 소스는 `731f90f`(= origin/main). 이후 개발분은 제출본에 없다.
- 다음 TestFlight: 1.0.1(3). pbxproj `CURRENT_PROJECT_VERSION = 3`(8곳 동일). ASC에 3이 이미 있으면 다음 번호로.

## Git (2026-09-29 16:50 기준)
- 로컬 main `8b6bc1b`, origin/main `731f90f`보다 7커밋 앞섬. 원격 반영 안 됨(Kiro 세션은 main push가 정책상 불가).
- 미커밋: `ShotGuide/CameraCaptureController.swift`(CHNHNG2901), `ShotGuideCameraKit/Sources/PanoramaModeKit/PanoramaCaptureEngine.swift`, `ShotGuideCameraKit/Tests/PanoramaModeKitTests/PanoramaCaptureEngineTests.swift`(PANOFX2801), `docs/` 갱신분. 커밋·push는 인계받은 쪽이 한다([chatgpt-handoff-prompt.md](chatgpt-handoff-prompt.md)).
- 과거 문서(검증표·리뷰)는 `git show 4b5e4f6:docs/<파일>`.

## 2026-09-28~29 오전 작업 (커밋됨, 실기기 확인은 test.md 기준)
- 야간(저조도) 전 모드(NGHTHZ2801), 버블 햅틱(BUBHAP2801), 사진 부분 LUT(LUTPHT2801)
- 조리개 HW/SW 전 모드(APRALL2801), 렌즈 자동 정렬(APRLNS2801), 전 범위·연속·OFF=Auto(APRFIN2801), 상단 HW/SW 배지(APRBDG2801)
- 시네마틱 피사체 갱신 분리(FOCMNU2801), AirPods 마이크 카드(AIRWGT2801), 처리 큐 자동 재시도·삭제(QRETRY2801)
- 렌즈·배율 표시 전 모드(ZMRDBK2801), 망원 물리 판정(ZMPHYS2801, **실기기 확인 완료**)
- 사진 수평고정↔Live Photo 상호 배타(PHHZLV2801), 수평 출력 해상도 라벨(PHRES2801), 수평 Video 1:1(VID11R2801), 상단 메뉴 균등 간격(TOPBAR2801)
- 공간 비디오: 모드 목록에서만 제거(SPTDEL2801 1단계), 소스 약 51곳 잔존

## 2026-09-29 오후 작업
- 커밋됨(`8b6bc1b`): 모드 전환 속도 1·2차(MODSPD2901: 사라질 멀티캠 프리뷰 재연결 제거, 취소된 전환 재시작 방지, 수평고정 준비 전 프리뷰 표시·녹화 시작은 준비 대기), 비동기 진단 로그(전용 큐, 백그라운드 진입 시 flush), 수평계 단일 publish, 컨트롤러 `@Observable` 전환, 마이크 위젯 개별 레벨(MICWGT2901), 노이즈 제거 어두운 원본 오판 수정(DNZBLK2901), AirPods 경로 진단(AIRSID2901), 리뷰 7건 수정(REVCOD2901), 테스트 기대값 3건 갱신.
- 미커밋: CHNHNG2901 — 11 Pro(공유 렌즈) Dual Aspect의 그래프 패밀리가 `.single`인데 `finishStartup`이 `.dualAspect`를 요구해 준비 완료가 조용히 취소, 전환 잠금이 풀리지 않던 기존 버그. 11 Pro 스트레스 40회에서 멀티캠→Dual Aspect 3/3 정상.
- 미커밋: PANOFX2801 — OpenCV 브리지는 BGRA·8bit NV12만 받아 그 외 포맷(10bit·압축)은 모든 프레임을 조용히 거부. 그 외 포맷은 BGRA로 변환 후 전달, 형식 코드 기록. 18 Pro Max의 실제 원인인지는 재촬영 로그로 확정 필요.

## 검증 현황 (2026-09-29)
- 호스트 패키지 테스트 통과(CameraContracts, ShotGuideCameraKit, PanoramaModeKitTests 9/9).
- 11 Pro 단위 테스트: 기대값 갱신 후 재실행 203건 통과. UI 테스트는 기기 "UI 자동화 허용" 미승인으로 0건 실행.
- 11 Pro 모드 전환 스트레스(앱 내장, 30·30·60·40회): 크래시 0.
- 18 Pro Max: 11:00 이후 빌드 미설치(CoreDevice 4016, 기기 미연결).

## 코드 리뷰 (미커밋 3파일, 2026-09-29 16:50)
- 차단 사유 없음. `publishedPlan == plan` 비교가 함께 있어 `.single` 허용이 다른 모드를 잘못 통과시키지 않는다. 독립 렌즈 Dual Aspect 판정(`dualAspectIndependentGraphActive`)은 그대로 `.dualAspect`만 인정한다.
- 낮음: CHNHNG2901 보정은 알려진 경로만 고친다. 다른 이유로 준비 완료가 조용히 취소되면 전환 잠금이 또 남을 수 있다(`camera_startup_cancelled_while_current`로 관측만 함). 잠금 해제 워치독은 미구현.
- 낮음: 파노라마 변환은 sRGB로 렌더해 10bit HDR 프레임의 톤이 미리보기와 다를 수 있다. 변환은 추가 후보 프레임에서만 일어나 풀 없이 할당해도 최대 18장 수준.

## 다음 후보
- 모드 전환 남은 과제: 멀티↔단일 콜드 재구성(카메라 동시 점유 불가로 선준비 불가), 전환 시간 재측정(11 Pro).
- 백그라운드 처리 큐(BGQUEU2901): 큐 화면 1초 폴링 제거 → BGContinuedProcessingTask(CPU 경로).
- 파노라마 재촬영으로 PANOFX2801 확정, 공간 비디오 소스 정리.
- 상세 리뷰: `docs/review-2026-09-29/`.

## 대표님 결정 대기
- STBAPP2801 손떨림 "적용 · Off" 표시, HZRSP2801 반응 속도 옵션, 설정의 노출 메뉴 위치, AIRSID2901(18에서 L/R 로그 비교 후 표시 방식).

## 문서
- 시작점: [README.md](README.md). 규칙: [engineering-rules.md](engineering-rules.md). 명령: [development-validation.md](development-validation.md).
