# 2026-10-07 최신 배포 — 1.0.3(16), 심사 대기 중

사용자 요청으로 최신 main07dbd08 기능 소스를1.0.3(16) Release로 archive/export/upload했습니다. TestFlight build`56f658a3-8354-4bb3-8cbc-bf37b6a17450` VALID, ShotGuide Internal 그룹/테스터1명 노출을 API와 Chrome에서 확인했습니다. 그룹 빌드“테스트 중”과 상세“ShotGuide Internal 내부1”을 확인했으며 테스터 기기에16을 설치했다고 보고하지 않습니다.

출시 version ID`1b13ffbd-7e29-4a09-a338-6057e63c680b`를1.0.3/build16으로 변경했습니다. 기존15 심사를 취소하고 새 submission`c19ada72-8388-4165-8692-d4630b77ba36`으로 재제출, API/Chrome WAITING_FOR_REVIEW입니다. 기존 ko/en-US 메타데이터·review 연락처·HealthKit 삭제 메모·AFTER_APPROVAL 자동 출시 설정 유지. Apple 승인/공개 완료와 구분하세요.

배포 근거 `/private/tmp/SG2801-devlogs/RELAPP1007/release-verification.json`·internal-readback.json·web-readback.json·store-final.json·review-final.json·commands.txt/api-commands.jsonl·store-1.0.3-review.png 및 archive/IPA입니다. 최종 main commit/push·clean은 git-final.json. 실제 Auto popup/UI와 아이폰18 검증은 여전히 미완료이며18 제외 지시 유지. 이번 실기기 설치/기능 검사0, 설정/앨범/큐 변경0. 아래 이전1.0.2(15) 배포 기록은 과거 기록입니다.

# 2026-10-07 최신 — 아이폰11 다중 그래프 조리개 native3개 완료

APRREV1007/APRGRP1007은 실제 iPhone11 native3개 PASS로 완료했습니다. r1 Dual Aspect1PASS/나머지2FAIL 후 검사 오류(stop→테스트 소유 graph reset, 조합별 전면 Wide/TrueDepth를 실제 입력 역할로 대조)를 수정했고 r2 실패2개 재실행2PASS/0FAIL입니다. 앱 소스는 직전 리뷰 수정 그대로, 테스트1파일만 보완·signed build5.769초·codesign/source483 drift0입니다. wide1.8/ultra2.4/front2.2 실제 SDK값·렌즈 교체/정지 nil을 확인했습니다. Multi Photo capturePlan.strategy=unavailable이므로 preview readback 통과를 실제 촬영/저장 통과로 확대하지 않습니다.

사용자는 “내가 밖이라 몰라 그냥 기존 작업 무시하고 해”라고 현재 작업 미확인 상태에서도 검사 재시작을 명시 지시했습니다. 따라서 아래 과거의 PID15223 보호/idle 답변 대기 조건은 해제됐습니다. idle 확인을 받았다고 쓰지 말고 같은 검사 진행에 다시 질문하지 마세요. 설정/앨범/큐 삭제·초기화는 하지 않습니다.18 제외 지시는 유지합니다. r1/r2 후 prefs/보호 메타데이터/tmp30미디어 변경0·새67 job/mode SHA 동일입니다.

완료 APRREV/APRGRP만 temp에서 제거했습니다. APRAUT의 실제 Auto↔수동 popup·상단 아이콘 화면과18 HW/Cine는 미완료입니다. 같은11 UI automation timeout을 조건 변화 없이 반복하지 마세요. 기존 run-native labels r1/r2는 이미 실행했으므로 덮어쓰지 마세요. 최종 근거 `/private/tmp/SG2801-devlogs/APRREV1007/validation-native.json`·commands.txt·11-native-r1/r2.xcresult/attachments·11-after-native-r2-preservation.json, test.md 최신 APRREV/APRGRP 항목입니다.

# 2026-10-07 APRREV1007 최신 — 조리개 코드리뷰 2건 수정·실기기 대기

Auto 조리개와 다중 그래프 native 검사를 리뷰했습니다. MultiCam warm reuse에서 과거 requested ID와 현재 명시 선택을 비교해 정상 입력도 nil이 되는 결함을 현재 front/back input.device.uniqueID 비교로 고쳤습니다. APRGRP 다른 물리 rear 선택 검사에 stop/all-graph nil을 추가했고 front 불일치도 검증합니다. 원본 함수 데이터 fixture7PASS/1FAIL→수정8PASS/0FAIL, signed build15.879초·codesign PASS, source483 drift0, 앱1/테스트1만 변경했습니다. native3개 실제 본문 실행0입니다.

11 PID15223이 계속 유지되고 미러링은 연결 timeout입니다. 현재 녹화/저장/처리/삭제 상태 확인 답변은 아직 없으며 앱을 종료/설치/launch하지 않았습니다.18 제외 지시 유지. 다음 기기 실행은 실제 작업 없음 근거와 fresh 보존 확인 후 진행하세요. 새 source는 APRREV1007/source-build-r1.json과 일치해야 합니다. 이전 APRGRP의 native-r2 driver는 구소스용이므로 그대로 실행하지 말고 최신 APRREV1007의 대기 `run-native.py 11-native-r1`과 snapshot/check-preservation을 사용하세요. driver는 아직 실행하지 않았으며 idle-confirmed 파일도 만들지 않았습니다.

근거 `/private/tmp/SG2801-devlogs/APRREV1007/review.md`·review-fixes.patch·predicate-regression.json·compiled-r1.json·validation-result.json·commands.txt 및 test.md APRREV1007. 아래 APRGRP/APRAUT 기록은 당시 결과이며 현재 실기기 통과를 뜻하지 않습니다.

# 2026-10-07 APRGRP1007 최신 — 다중 그래프 native 준비·11 현재 작업 확인 대기

다음 요청으로 multiCam/dualAspect/multiPhoto 실제 조리개 라우팅 native 검사3개를 추가했습니다. 앱/패키지/project bytes는 APRAUT r3와 동일하고 ApertureControlRenderTests.swift만 변경했습니다. r2 signed build8.360초·codesign PASS·native3개 MachO 포함·source483 drift0입니다. 기존6 native/패키지7개 결과는 동일 범위에서 재사용합니다. 새3개 본문 실행0·기기 설치/launch/종료0이며 native PASS로 집계하지 마세요.

현재11 앱 PID15223이 유지되고 현재 녹화/저장/처리/삭제 상태를 확인하지 못해 사용자에게 async 작업 유무를 질문한 상태입니다. 답변 없이 종료·재설치하지 마세요.11 새 before/final prefs/보호 메타데이터 변경0·67 job/mode JSON SHA동일·tmp 영상29/오디오1 메타데이터 동일이며18 조회/검사0입니다. 같은11 UI 초기화 timeout 재시도는 하지 않았습니다. QT 입력 목록만 확인했고 기기 선택/기록 시작0·0KB 확인창만 닫아 기존 영상을 보존했습니다.

사용자가 작업 없음을 확인하면 fresh snapshot/보존 기준을 다시 확인하여 APRGRP1007/11-idle-confirmed.json에 그 응답 근거를 기록하고 `snapshot-small.py 11 ready`→`check-preservation.py ready`→`run-native.py 11-native-r2` 순서로 대상3개를 실행하세요. 같은 label이 이미 실행됐는지와 source483 hash를 먼저 확인합니다. CameraRestricted+NoPreferencePersistence+RecordingRepeat+ApertureGraphs로 실제 native service만 시작/정지하며 capture/recording/Photos를 호출하지 않습니다.18은 사용자 범위 확대 전까지 제외하고 APP 실제 UI/광학 품질은 별도입니다. 근거: `/private/tmp/SG2801-devlogs/APRGRP1007/commands.txt`·validation-result.json·compiled-r2·native-graph-tests.patch·각 build/source/preservation·RESUME1007/11-aprgrp-before-journal-check.json, test.md와 docs/development-validation.md APRGRP1007입니다.

# 2026-10-07 APRAUT1007 최신 — Auto 조리개 실제 값 반영, 아이폰11만 검증

사용자 요청으로 비시네마 조리개 OFF를 Auto로 표시하고 실제 센서 f값에 상단 iris·접근성 값·팝업을 연동했습니다. 별도 leaf View가 기존 single/multiCam/dualAspect/multiPhoto 소유 actor/queue를 최대4Hz로 읽으며 Auto readback을 수동 설정에 쓰지 않습니다. 모드/렌즈/scene/graph·취소 후 오래된 응답을 거부합니다. HW/Cinematic은 실제 적용값, SW 수동은 요청값을 사용합니다. r3 signed build14.292초·codesign PASS, 앱1.0.2(15),source483 drift0·패키지 감사7PASS. r2→r3는 새 native live test 및 패널 들여쓰기뿐입니다. 아래 APUIFX의 원본 앱/Off 결과는 그 시점 기록이며 현재 Auto 변경 수락으로 간주하지 마세요.

아이폰11 r2 native5PASS/0FAIL/0SKIP(21.583초), r3 live actor1PASS/0FAIL/0SKIP(34.681초): Photo/Video/singleCreator wide f1.8, Photo ultra f2.4/front f2.2 실제 읽기·각3회250ms 갱신·이전 요청 거부·stop nil·수동 f8 유지. r2 UI는 이전 preview 해제/native 성공 후 한 번 시도했지만 automation mode timeout67.910초·본문0입니다. 새 원인 없이 재시도하지 마세요. 실제 상단/팝업 Auto↔수동 화면 및18 HW/Cine/multi-graph live/UI는 미완료입니다. native fixture/읽기 성공을 실제 UI 수락으로 보고하지 마세요.

18 CoreDevice4016 후 사용자가 **지금은 아이폰11만 검증**하도록 지정했습니다. 본인 소유18 read-only worker를 중단했고 이후18 조회/설치/검사0입니다. 사용자 답변 없이18 검사를 다시 시작하지 마세요.11 검사 전후 prefs 변경0·보호 삭제/추가/메타데이터 변경0·67 job/mode SHA동일·tmp 영상29+오디오1 메타데이터 동일. Photos 촬영/쓰기/삭제0·원본 미디어 전체 bytes 재복사0·Git/배포/심사/시뮬레이터 변경0입니다. 최종 새 앱 PID15223은 소유/목적을 추정하여 종료하지 않았습니다. 다음 기기 mutation 전에 새 상태와 보존 기준을 확인하세요.

APRAUT1007은 temp.md에 남습니다. 근거·명령은 `/private/tmp/SG2801-devlogs/APRAUT1007/commands.txt`·validation-result.json·aperture-request-final.patch·각 build/source/sdk/package/xcresult/attachments/preservation 및 RESUME1007/11-apraut-{before,after-r3}-journal-check.json입니다. 자세한 결과는 test.md APRAUT1007, 재현 명령은 docs/development-validation.md APRAUT1007입니다. 사용자 설정·앨범·기존 큐와 다른 WIP를 보존하세요.

# 2026-10-07 APUIFX1007 최신 조리개 UI 검증·대기 상태

ShotGuide의 다음 작업으로 APRDET1006 실제 터치를 검사했습니다. 최종 앱/패키지 소스는 작업 전 bytes 동일하고 새 opt-in 조리개 UI 테스트4개/helper만 남았습니다. draft/release commit(r3)과 UIKit chrome 반복 대입 방지(r6)는 실패를 해결하지 못해 이번 변경만 SHA guard로 원복했습니다. source481 drift0·r5 전체 소스와 동일, r7 signed build14.182초·codesign PASS.18에 복원 앱을 재설치하고1.0.2(15) 설치 readback을 확인했으며 이후 앱을 실행해 큐를 처리하지 않았습니다.11 기존 앱 프로세스와 사용자 WIP를 유지했습니다. Git/배포/심사 상태 변경은 없습니다.

원본 r4의18 Photo/Creator는 요청값 양끝·±0.01·ON/OFF·재열기와 iris 큰/작은 화면을 통과했습니다. Portrait/Cine 상한은 실패했습니다. r6는 Creator/공용 팝업2PASS·Photo 토글/Portrait/Cine3FAIL입니다. Cine는 f16 요청 자체가 생성되지 않았고 마지막 요청/적용5.82로 일치하므로 SDK의 상한 거부나 물리 렌즈 결함으로 확정하지 마세요. r3의 Portrait PASS는 원복한 실험 소스의 결과이며 최종 앱 수락으로 합산하지 마세요. nan HW 취소 콜백을 유효 적용 완료로 집계하지 마세요. UI 요청값/iris 성공과 Applied 값 정착·광학 품질은 별도입니다.

11은 fresh 잠금 해제 상태에서 FPS UI를 실행했지만 automation mode 초기화 timeout으로 본문0입니다. 같은 실패를 조건 변화 없이 반복하지 마세요.11 camera 로그 복사2건은 CoreDevice 오류로20MB에서 잘렸으므로 유효 readback으로 쓰지 마세요. 작은 readback의 설정 변경0·기존파일삭제0·67개 JSON SHA동일·tmp 영상29+오디오1 메타데이터 동일이고18의28개를 합한 기존95개 JSON은 보존됐습니다. 원본 미디어 전체 bytes는 이번에 재복사하지 않았습니다.

APUIFX1007/APRDET1006은 계속 temp.md에 남습니다. Photo 토글 반복 안정성, Portrait/Cine 끝값/미세 조절/재열기,11 실제 UI, 모든 HW 끝값 정착은 미완료입니다. 다음은 실제 손 조작이나 자동화 입력 중단에 관한 새 근거를 확보한 뒤 새 label로 검증하세요. 사용자는 현재 자동 검사만 요청했으므로 손 회전·근원거리 배치·AirPods 수락을 자동 PASS로 처리하지 마세요. FPS/접사18의 유효 기존 결과는 아래 UINEXT1007 기록을 재사용하세요.

명령과 산출물은 `/private/tmp/SG2801-devlogs/APUIFX1007/commands.txt`·validation-result.json·각 xcresult/summary/attachments·final-ui-evidence-index-r6.json·r4-finite-hardware-readback.json·r6-targeted-diagnostic-evidence.json·chrome-rollback-result.json·source-final-readback-r7.json·preservation JSON·18-install-r7.json·18-installed-app-r7.json 및 RESUME1007/의 apuifx-* snapshot/95 JSON SHA입니다. 자세한 결과는 test.md APUIFX1007, 실행 범위는 docs/development-validation.md APUIFX1007을 따르세요.

# 2026-10-07 UINEXT1007 최신 완료·대기 상태
아이폰18 USB 연결 후 UI 자동화가 복구됐습니다. 최종 r5 UI2PASS/0FAIL(238.521초): Video/singleCreator/Cinematic60 선택·하단정확60·Selected60유지; Macro7구성(video/dualCapture/multiPhoto/dualAspect/creator/photo/portrait)의실제mode·On/Off/On·Off유지·왼쪽/isHittable·album/shutter비겹침PASS. Cine currentWide/Physical sensor/format은제어불가입니다. source481중View/UITest2파일변경,backend/native정책은그대로라기존native51PASS/3SKIP근거를재사용합니다. 최종r5signedbuild101.529초·서명/경계PASS·source drift0·HEAD54df1ec·ownXcode없음.
추가실제UI결함인Creator 꽃/앨범겹침을기존대본geometry.camera와bottomControlsTop안으로제한했습니다. 대본/배치값은변경하지않습니다. 최종On/Off스크린샷에서 live카메라부왼쪽아래로이동하고대본/앨범을가리지않음을확인했습니다.
18 freshbefore대비prefs변경0·기존삭제0·newfiles0·size/mtime변경Diagnostics만·job/mode28 SHA동일입니다.11fresh설정동일·job/mode67 SHA동일이나현재재조회passcodeRequired=true로새UI실행0,사용자잠금해제응답대기입니다.18케이블은유지하도록요청했습니다. 답변또는현재잠금해제근거없이11UI를실행하지마세요.재개시fresh상태를읽고run-ui-final.py 11을새실행label검증으로진행할수있습니다.같은18성공대상은현재소스에반복하지마세요.
초기r2의FPS3840기준오류(crop실제하단2160×2880·60),macro legacy2행Photo전환의오수락, r3DualAspect UI그룹명검사오류를보존/정정했습니다.r4는빌드만했으며최종r5는전체실기기PASS입니다. 실제근원거리초점·회전·AirPods/장시간FPS품질 등은여전히별도수락입니다. UINEXT1007/FPSSEL1007/MACROF1007을temp에유지했습니다. 실기기검증용Debug1.0.2(15)이며새배포/심사작업은없습니다. 정상앱무조건launch는기존큐를재개할수있으니현재상태확인과보존이먼저입니다.
근거/명령: /private/tmp/SG2801-devlogs/UINEXT1007/readback.json·preservation-final.json·source-final-readback.json·18-ui-final-r5.xcresult·summary.json·attachments/manifest.json·final-ui-evidence-index.json·commands.txt와test.md/docs/development-validation.md. 미러링은Apple카메라미지원이라닫았습니다. CoreDevice transport는localNetwork표시여서USB개발터널이라고단정하지않습니다.QuickTime은촬영/기능수락에사용하지않았습니다.

---

# 2026-10-07 최신 후속 — UINEXT1007
사용자 다음 지시로 FPS/꽃 UI 검증 경로를 재확인했습니다. 미러링 설정을 읽어 대상11 Pro를 확인했고 설정값을 변경하지 않았습니다. 사용자가11 화면잠금을완료했습니다. 이후 CUA의미러링창읽기/getApp이timeoutReached(-10005),kernel reset후surface목록만읽히고창선택은같은오류입니다. 앱 PID713 readonly sample main runloop대기이며앱hang으로단정하지않습니다.현재runtime의listWindows/computer.launch_app은미지원.사용자에게Mac미러링앱만종료후다시열기를요청했고응답대기입니다. ShotGuide종료/설치/launch/촬영/설정변경0.새11-ui-next-before preferences/files 복사는기기locked/notrecentlyunlocked로실패했으므로fresh보존PASS로사용하지마세요.연결복구후새snapshot label로기준을읽고NoPreferencePersistence+RecordingRepeat 격리옵션으로UI검사를진행하세요.동일XCTestblind반복금지.근거UINEXT1007/readback.json·commands.txt·미러링sample와test.md/temp.md입니다.

---

# 2026-10-07 최신 자동검증 종료 — RESUME1007
사용자가두기기작업없음을확인하여현재서명빌드로대상검사를마쳤습니다.최종native고유11 24PASS/3SKIP·18 27PASS/0SKIP입니다.11 Video/Creator 및18 Video/Creator/Cine HEVC4K60local저장PASS,18macro SDK UW/dualwide/triple on/off/on·fallback보존PASS.18 Cinecallbackmedian약120ms·4K30저장,Action양기기지연회귀PASS.기존Photos재생11 20PASS/1Cine샘플SKIP·18 21PASS/nativeCineready54.3ms/frame decode.양기기UI는automation mode init timeout·본문0이며동일blind재시도금지.미러링도iPhone사용중/잠금필요상태입니다.실제메뉴/하단FPS/꽃UI/근원거리초점/회전/AirPods 등은미완료입니다.
18FPS최초검사는02:13:28에앱이내려가실패했으나사용자가직접앱을열고모드를바꿨다고확인했습니다.이후정상앱실행의설정·3photo/1dual journal갱신을복원하지않고18-before-r2에현재기준으로보존했으며FPS r2는전체PASS입니다.최종11최초기준/18새기준prefs변경0·기존파일삭제0·size/mtime변경Diagnostics만,기존job93+mode2 SHA95모두동일입니다.소스481 drift0/HEAD54df1ec/ownXcode없음.새Photos생성삭제다운로드/Git/배포/시뮬레이터0.기기는현재Debug1.0.2(15)검증앱이며배포빌드와구분합니다.정상앱을무조건launch하면원래큐가재개될수있으므로현재작업을확인하고사용자설정/현재큐를보존하세요.
근거와명령은/private/tmp/SG2801-devlogs/RESUME1007/validation-result.json,preservation-final.json,commands.txt,각xcresult/attachments와test.md/docs/development-validation.md에있습니다.이전재시동전tmp근거는사라졌고문서의당시기록만남아있습니다.완료된실기기대상검사를같은소스에반복하지않고실제남은수락조건에맞춰다음작업을선택하세요.

---

# 2026-10-07 재시동 후 재개 — RESUME1007
사용자가 재개를 지시했습니다. 이전 /private/tmp/SG2801-devlogs와 고정 DerivedData는 없어졌습니다. 과거 근거는 문서 기록만 남아 직접 재확인할 수 없습니다. RESUME1007에서 signed build-for-testing/서명/경계PASS, source481 drift0와 두 기기 fresh 설정/JSON backup을 새로 생성했습니다. 기본 HUD 테스트 기대를 synchronizedHUD로 수정하고 saveSettings의 기본 보호를 유지하며 테스트용 arguments 주입을 추가했습니다. 마이크 저장/저장억제 테스트를 함께 보완했습니다. 실기기 실행0이며 두 기기 앱 프로세스가 남아 current idle 확인을 비동기로 요청했습니다.11 마지막 로그는 interrupted multicam recording입니다. 확인 전 설치/종료 금지. 새 runner는 /private/tmp/SG2801-devlogs/RESUME1007/run-targets.py이며 idle-confirmed.json과 성공 backup/source SHA/build를 요구합니다. 다음 native 대상은 기존실패2건+ALLVAL FPS/macro2건, 이후 실제지원근거 UI capabilities JSON과 UI시험을 순차 수행합니다. test.md/validation-result.json/commands.txt 참조. Git/배포/삭제는 하지 않았습니다.

---

# 2026-10-07 맥북 재시동 전 최신 체크포인트 — ALLVAL1007

사용자가 "남은 항목 모두 실행"을요청해자동검증을시작했지만이후 "맥북 재시동 한단다 마무리"로중단했습니다. **사용자가재개하기전실기기검사/launch/촬영을다시실행하지마세요.**

- 최신배포기록1.0.2(15)/HEAD54df1ec 유지. 배포·Git작업은이번에하지않았습니다. 큰미커밋변경과사용자설정/앨범/기존큐를보존하세요.
- FPSSEL1007·MACROF1007 구현완료/호스트8PASS·3PASS,ALLVAL1007 signed build r2 22.901초PASS/경계PASS/source491 drift0입니다. 새native/UI 실제수락테스트도컴파일됐지만중단전에실행하지못했습니다. 고정DD는 /private/tmp/HZBLK92301-device-derived입니다.
-11전체native중부분로그292PASS/2FAIL/1SKIP입니다. 전체suite는중단됐고exit75입니다. 실패2개는 CameraFeatureModelsTests.testDefaultCaptureSettingsAreSafeAndPreviewOnly(HUD기본값 synchronizedHUD vs originalsOnly),testEnhancedMicrophonePreferenceDefaultsOffAndRoundTrips(NoPreferencePersistence가별도suite save도억제)입니다. 테스트기대/격리계약을먼저확인하세요. 아직제품이나테스트를고치지않았습니다.
- 사용자확인:11/18모두홈화면/작업없음,실물회전·근거리피사체·AirPods없이자동검사만가능했습니다. 재개시과거idle증거를재사용하지말고fresh확인하세요.
- 중단시own xcodebuild PID28203에만SIGINT,device ownedtesthost14255없음확인.18native/UI실행0.11prefs변경0/mode JSON동일/기존파일삭제0/journal metadata변경0. 전체afterSHA는미복사라완전보존PASS로보고하지마세요.
- baseline두기기queue217 JSON복사(실제jobjournal93)·최신preferences/mode/파일metadata를 ALLVAL1007에보존했습니다. 과거18차이는manual설정이벤트와3blocked사진구성/1faileddual journal변경으로좁혔지만주체/모든원인을단정하거나예전설정으로복원하지않았습니다.
- 재개: temp.md ALLVAL1007과 /private/tmp/SG2801-devlogs/ALLVAL1007/validation-result.json·interrupted-test-readback.json·preservation-stop-readback.json·commands.txt를읽으세요. source-build-r2.json/sourceSHA·실기기최신idle/큐를확인한후실패2개조사,대상native검사→18검사→UI검사를순차진행하세요. run-tests.py는기존산출물덮어쓰기를거부하므로새label/필요한새freeze를사용하세요. UI단계는 native결과의실제지원근거로 phone-ui-capability-environment.json을먼저만들어야합니다.

---

# 새 ShotGuide 채팅으로 이어갈 프롬프트

아래 내용을 새 채팅에 그대로 붙여넣고 이어서 진행해 주세요.

프로젝트는 `/Users/u_mo_c/Documents/taption cam`의 ShotGuide / YYY CAM 전용입니다. TaptionPlan 작업은 하지 마세요. AGENTS.md와 docs/engineering-rules.md·shotguide-session-protocol.md를 먼저 필요한 범위만 읽으세요. 한국어는 존댓말로 답하고, 요청10자리ID를 temp.md에 원인·해결·검증 기준과 함께 기록하며 근거는 test.md에 남기세요. 완료된 ID만 지우고 사용자 설정·Photos·원본·기존 처리 큐·실패 자료는 보존하세요.

최신 배포는 **1.0.2(15)**입니다. clean main의 앱 소스 커밋은 `c2278d71fed86e55cae016f2d27b5975a9c85714`이고 GitHub 원격은 https://github.com/yongyeonyu/ShotGuide.git 입니다. 마지막 문서 커밋 뒤 clean/push readback은 `/private/tmp/SG2801-devlogs/RELAPP1006/main-final-readback.json`을 확인하세요. TestFlight build ID `3aece73b-aa7a-4768-bec1-0007a921dc45`, ShotGuide Internal 그룹 `6a07ae25-4122-4f8d-b215-16874a39683b`에 추가되어 IN_BETA_TESTING이고 그룹 빌드·테스터 접근을 API/web 모두 확인했습니다. 심사는14를 취소하고15로 재제출했으며 submission `ced77b76-53b7-47e2-bb91-d71d5290ba79`, 상태 `WAITING_FOR_REVIEW`입니다. HealthKit/CareKit/심박수 제거를 심사 메모에 명시했고 앱/확장 바이너리·서명·usage도 검사했습니다. 제출 완료와 Apple 승인 완료는 구분하세요.

아이폰11 Pro에는15를 설치하고 정상 앱으로 복귀했습니다. 아이폰18 Pro Max는 사용자가 현재 연결이 어렵다고 답해 설치하지 못했습니다. RELAPP1006은 남은18 설치만 이어가면 됩니다. 새 연결 가능 답변 없이18 연결을 반복 시도하지 마세요. 기능 테스트는 현재 지시인11 위주로 진행하고18의 검사는 다시 연결 가능할 때 수행하세요. 시뮬레이터 기기 생성/runtime 다운로드·설치는 용도·예상 용량을 먼저 설명하고 명시 승인받은 그 용도에만 사용한 후 폐기하세요. 실기기/배포 archive와 공유 자원은 보존하세요.

이번 빌드에는 듀얼 실시간 PIP/HUD 하드웨어 인코딩·preview queue, Creator single 저장/프롬프터 배치/디밍, MultiPhoto 시차·submission gate, 고해상도 사진 lossless metadata/저장, 지도 방향 버튼, 정밀 조리개/iris, Creator 마이크/플로팅/상단 간격, 앨범 local-first 상태, 사진 QR 링크를 포함합니다. 디테일은 각 요청 ID의 test.md와 artifact를 보세요. 배포만으로 전 기능을 통과로 표시하지 마세요.

RELAPP1006 호스트690PASS/0FAIL과 수정 뒤 CameraKit552PASS·package audit 통과입니다. ActionPreviewOutputRuntime은 SingleCameraModeRuntime이 세션 graph를 담당하고 VideoModeRuntime이 안정화 적용을 담당하게 정리했습니다. 최종15 아이폰11 native1PASS: Video/Creator/Enhanced capture→callback 약1.58초→77ms, High 녹화3/표시standard1, 시험 HEVC1080p 영상3개 decode/audio1·비검정 프레임, 설정 변화0/Photos 생성삭제0입니다. 화면 presentation/실제 손 흔들림 비교가 아니고11은 해당 format Action5를 지원하지 않습니다. QRPHOTO106 r3의 소스는 동일하여 native QR9PASS·앨범6PASS/2SKIP 근거를 재사용했습니다.

다음 우선 작업은 사용자가 새로 지정하는 문제와 temp.md의 미완료 수락입니다. 구체적으로18 설치·ACTLAT1006 최종Action5/실제 표시, QRPHOTO106 실제 앨범 QR 버튼→브라우저/cloud-only 원본, CRLAYT1006 실제 UI 간격, APRDET1006 실제 정밀 조절, CINALB1006 실제 Cine→앨범 재생을 확인하세요. RTPIPH1006은18 FHD 후면 원본 첫검은 프레임1로 전체 validator FAIL을 유지합니다. 화면 캡처 대안은 rasterBelowSelection 거부/deferred 저장까지만 확인됐고 OS picker/stream 성공을 주장하지 마세요. CRTMCH1006의11 Creator 자동최대 듀얼 graph 비용1.1911111 및 CRTFPS1006의18 4K60 실제53~56/30fps, Portrait 조명별 새Photos 품질, AirPods 착용 route/소리, 손 회전/실제 GPS·백그라운드 재개도 별도 대기입니다. 같은 UI automation 본문0 timeout 접근을 근거 없이 반복하지 마세요.

검증은 기존 source SHA·실행 명령·xcresult·Photos 내보내기 근거가 유효하면 재사용하고 새로운 변경/실패에 필요한 범위만 실행하세요. 새 label을 쓰고 before snapshot/완료 산출물을 덮어쓰지 마세요. 녹화·저장 작업의 terminal readback을 확인하기 전 앱을 재설치/종료하지 마세요. noncritical 열/메모리/저전력에서 선택 기능·포맷·FPS·HDR·화질·bitrate를 낮추지 말고 실제 미지원·권한/IO 오류를 구분하세요. HW only가 멀티카메라 기본입니다. 새 외부 라이브러리보다 기존 패키지 책임 분리를 우선하고 독립 읽기 리뷰만 병렬로 맡기세요. Xcode는 한 번에 하나, jobs4와 `/private/tmp/HZBLK92301-device-derived`만 재사용하세요.

배포·심사 근거/명령은 `/private/tmp/SG2801-devlogs/RELAPP1006/`의 release-verification.json, ipa-health-check.json, archive-runtime-ownership.json, install11-readback.json, testflight-api-readback.json, web-readback.json, review-api-readback.json, commands.txt/api-commands.jsonl입니다. 기존 기능 근거는 docs/development-validation.md 및 temp.md의 ID로 찾고 긴 기록/캐시·DerivedData·archive를 재귀 검색하지 마세요. TestFlight 후속 요청도 처리된 빌드를 ShotGuide Internal에 넣고 그룹/테스터 노출까지 readback하세요. 메인 commit/push·외부 제출은 현재 사용자 요청 범위만 수행하세요.
