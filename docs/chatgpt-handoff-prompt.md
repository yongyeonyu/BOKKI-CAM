## TFDOC1015A — 2026-10-15 현재 변경·검증·배포 준비 정리
- 배포 대상: BOKKI CAM 1.0.3(24). build23 이후 로컬 변경을 main에 반영하고 새 TestFlight 빌드로 올립니다. 기존 심사 선택은 이번 요청에서 변경하지 않습니다.
- 구현 반영: 애플 사진 앱 스타일 앨범(썸네일·그리드·정보/읽기 전용), 미리보기 노란 외곽선 제거·배율 간격, HUD와 같은 단계/비율의 마이크 위젯. 옴니는 NR 호출을 주석 보존·비활성화하고 모든 유효 입력의 시간 정렬/단일 믹스만 활성화했습니다. 자이로 이동 보정은 비활성화하되 손 아이콘과 하드웨어 EIS On/Off·roll leveling은 유지했습니다.
- 촬영/저장: 시작·종료/취소 우선·마감 중 재촬영 1회 예약·썸네일 대기 분리·writer callback deadline/복구 파일 참조 보존. 새 LUT 촬영은 최종 처리본만 Photos에 공개하며 로컬 원본/기존 저널은 보존합니다. composition이 있으면 합성 최종본만 공개하고 정상 최종본 큐 표시는 12초 유예합니다. PIP+HUD 촬영은 ReplayKit 화면 캡처 경로와 촬영 후 preview 선택 복원을 적용했습니다.
- 리뷰 적용: 보호된 큐 reorder, Photos/장치 ID 진단 redaction, 마이크 pane bounds, 분석 worker 1 + latest pending 1, 비활성 상태 자동 retry 중지, 영상 버퍼 byte/frame 상한과 필수 audio/append 실패 전달·복구 bytes 보존, ReplayKit 촬영별 delegate/중단 복구 inbox·Apple 복구 미리보기 UI를 반영했습니다.
- 유효 검증 재사용: RVWAP host60 PASS/0FAIL(실제 H264/AAC writer fixtures 포함), Release acceptance r4/native·UI 컴파일 및 normal r3 archive/서명 PASS. 현재 610 source SHA 동일 확인 후 버전 metadata만 23→24 변경했습니다. ALLPD Python25 PASS 및 source boundary 증거도 별도 보존하며 full dependency graph CLI/실기기 수락과 구분합니다.
- 미완료: 이번 최신 소스의 native/UI 실제 기기 실행·Photos 저장본/첫 프레임/시작·마감 지연·메모리/CPU/GPU/발열·75분 A/B 성능·실제 ReplayKit 중단/복구 저장. 물리 회전/초점/흔들림/육성/GPS는 사용자의 자동 검사 우선 결정에 따라 대기합니다. 화면 정지+오디오 지속 증상은 실제 사용자 영상의 원인 미확정입니다.
- 기기 상태 이력: 양 기기 작업 없음 확인은 받았습니다. DVREV r1은 Wi-Fi에서 preferences copy90초 timeout으로 설치 전 중단했습니다. 이후 18 wired/connected 확인, r2는 공용 foreign lock 대기 중 중단·owned process0/started marker 없음. 설치·촬영·기존 큐/Photos 변경0. 11은 USB 연결 대기이며 이전 완료 ID를 재실행하거나 자료를 초기화하지 않습니다.
- 근거: /private/tmp/SG2801-devlogs/TFDOC1015A/commands.txt·validation-reuse.json·배포 readback. 구현/기기 원문 근거: RVWAP1015A·ALLPD1015A·DVREV1015A·RECSP1015A·MICWZ1015A·STBOF1015A·OMNMX1015A·PRVZM1015A·ALBUI1014A artifact. temp.md는 기존 Git ignore를 유지하는 로컬 미완료 기록입니다.
- 현재 배포 상태: 소스 `096f078` main push/clean, build24 archive·export·upload 성공, Apple VALID·접수 ID/빌드 ID `902f78f8-b2dc-4fe5-8f43-8c6ef4564265` 일치, BOKKI CAM Internal 140빌드/테스터1명 IN_BETA_TESTING·기존 구성/심사21 보존 PASS. 새로고침에서 브라우저 세션이 만료돼 TFINT82901의 실제 빌드·테스터 화면 readback은 로그인 대기이며 전체 완료로 보고하지 않습니다. /private/tmp/SG2801-devlogs/TFDOC1015A/verification-api-ready.json 및 docs/app-store/TFDOC1015A/verification.json 참조.
- 배포 진행: main commit/push·clean 확인 후 정상 Release archive/export/upload 및 Apple VALID·BOKKI CAM Internal 그룹/테스터 화면 검증을 수행합니다. 이 문단은 최종 근거로 갱신합니다.

## PIPSC1015A (2026-10-15) PIP+HUD 화면 녹화 현재 변경
- 사용자 요청은 멀티카메라 PIP+HUD의 별도 인코딩 대신 화면 캡처입니다. Multi Camera(dualCapture)+PIP+HUD 조합에서만 ReplayKit 시스템 movie API를 선택합니다. 현재는 앱 전체 화면(UI 포함)이며, 센서 원본 writer·PIP/HUD compositor encoder·RecordingCompositionSession/후처리 timeline 누적을 실행하지 않습니다. 화면에 보이는 효과를 재적용하지 않고 한 파일을 save-only journal로 Photos에 저장합니다. 다른 모드/레이아웃은 기존 경로입니다.
- start 동의창과 시스템 품질을 알려 센서4K/FPS/HDR/코덱을 export 적용값으로 오인시키지 않습니다. 시스템 마이크만 사용하며 옴니/WAV·화면에 없는 SW 심도/영역 LUT post-only 효과는 미지원으로 알리고 설정을 바꾸지 않습니다. iOS26 SDK availability 확인; iOS27 deprecated API의 사용 가능 여부도 확인했습니다.
- 시작 취소/late permission/timeout에서도 소유권을 유지하고 자기 output만 마감합니다. duplicate stop 공유, foreign recording 보호, stop timeout 후 실제 callback까지 새 start 거부. 실패 파일/partial preview discard0. Objective-C delegate는 nonisolated→MainActor hop; 입장 중 interruption은 start 취소, recording 중이면 stop. live 거리/페이스 계산과 critical 안전 종료는 유지합니다.
- host19개/4 suite PASS(10.085초/원본 drift0). r1/r2/r3 정상 Release 각201.222/213.010/163.496초·604 source drift0·strict signature PASS. r1 actor 경고를 r2에서 수정, 최종 r3 신규 source 경고0/instrumentation OFF/testability NO/XCTest0/현재 SHA 일치. 이후 앱만 변경하여 Core/test 동일 SHA host 결과 재사용. 최신 정상 앱 `/private/tmp/SG2801-devlogs/PIPSC1015A/normal-release-r3-sealed/ShotGuide.app`, archive `BOKKI-CAM-PIP-System-Screen-r3-1.0.3-23.xcarchive`, version1.0.3(23). 이전 성공 archive와 기존 dirty 소스 보존.
- 근거 `/private/tmp/SG2801-devlogs/PIPSC1015A/commands.txt`·verification.json·test.md. 이전 RECSP source 대비 변경3/추가3/삭제0·598 기존입력 SHA 보존. 기기 설치·실행·촬영·Photos 쓰기·Git/push/배포·새 simulator0입니다.
- 미완료: 전체 화면/촬영 영역 선호와 두 기기 현재 작업 유무 질문 미답변. 현재는 사용자 요청의 별도 인코딩 없음에 따라 전체 화면 경로입니다. 기기 idle/unlock와 설정/큐/앨범 baseline을 확인한 뒤 실제 두 카메라 native surface가 검게 녹화되지 않는지, HUD/LUT pixels/음성/권한/회전/Photos 식별자·개수1/stop→rearm·재촬영/성능을 검사합니다. 컴파일/호스트 결과로 실기기 수락을 주장하거나 pending ID를 지우지 않습니다. 완료 helper/label 재실행·artifact 덮어쓰기 금지. 새 촬영 영역 crop 요청이면 시스템 whole-app export와 같은 것으로 취급하지 말고 1회 crop 인코딩의 별도 계약을 확인합니다.

## RECSP1015A (2026-10-15) 현재 작업
- 사용자 요청: 모든 녹화 모드의 빠른 시작/종료·앨범 저장·재촬영, 멀티카메라 버튼 지연/종료 불가 수정. Core 입력 정책·UI 상태·writer callback owner를 반영했습니다. 시작 취소/종료는 busy gate보다 우선, 마감 중 명시 재촬영 1회만 정상 마감/현재 lifecycle 후 실행. Creator 강제 3초 제거, 비디오 사진 LongPress 제외, native PIP 실패 시 암묵적 화면 캡처 준비를 기다리지 않고 기존 native 소스/PIP·HUD 후처리 계획을 유지합니다.
- Core 단일 completion gate와 HardwareKit RecordingWriterFinishOwner: sample/input 마감 후만 사용, 정상 callback에서는 timer/closure release; 30초 callback 오류 때 복구 참조를 만들 수 있는 경우에만 writer cancellation, 기존 자료 삭제 없음. 오류 후 graph 없는 경우 preview 복구. Optional native PIP에는 15초 deadline을 적용하며 원본으로 재합성합니다.
- r3 host 10개 PASS/3.488초/drift0, iOS Release101.823초 실패(AVAssetWriter non-Sendable), r4 host 11개/3 suite PASS, 정상 Release688.853초/601 source drift0/strict signature PASS. 이후 종료 전에 기다리던 썸네일을 별도 utility Task로 분리(재촬영/사진 촬영 시 취소·현재 결과/활성 상태 guard)했고 WAV recovery extension도 보존했습니다. 최종 r5 host 12개/3 suite PASS, 정상 Release227.877초/601 source drift0/strict signature PASS, instrumentation OFF/testability NO/XCTest0. 현재 SHA 일치. 정상 앱 normal-release-r5-sealed/ShotGuide.app, verification.json 근거. 최초 r1 compile/r2 fixture 실패와 중복 r2 helper 실행은 verification-attempts.json에 사실대로 기록. 최신 성공 앱은 최종 RECSP1015A normal-release-r5-sealed/ShotGuide.app입니다. 이전 r4 archive/signature도 보존합니다. 어떤 수정본도 실기기 설치하지 않았습니다.
- fresh18 로그 복사 성공하지만 관련 녹화는 10월11일/build20(29,960,298bytes),11 copyCoreDevice7000/socket60. 이번 버전 원인/성능 재현으로 올리지 않습니다. 사용자에게 발생 기기/현재 촬영·저장·처리 유무를 질문했고 미답변. device mutation/queued script/Git/배포/새 simulator/기존 미디어 삭제0; 이전 UI/NR/EIS/앨범 변경·미완료 ID 보존.
- 근거 `/private/tmp/SG2801-devlogs/RECSP1015A/commands.txt`·test.md. 실기기 지원 모드별 첫 기록 프레임/stop→rearm/Photos 완료, 반복 재촬영·오류복구·기존 설정/큐 보존을 확인하기 전 UI/성능 수락을 완료로 보고하지 않습니다.

## LGTIP1015A (2026-10-15) 제품 성능 목표
- 사용자 목표: 아이폰11에서 아주 가볍고 부드럽게 구동되는 앱. 이후 기능 추가·리팩토링은 기본 미리보기/조작/전환/녹화·저장 안정성을 우선하고, 미사용 효과·분석·위젯 갱신의 연산을 중지합니다. 기존 설정·선택 품질·앨범·큐는 보존합니다.
- engineering-rules §4에 판단 기준과 아이폰11 전후 비교 지표를 명시했습니다. 아이폰18 지원 검증도 유지합니다. 이번 변경은 문서 반영이며 실행 성능 개선이나 실기기 벤치마크 완료를 의미하지 않습니다.

## MICWZ1015A (2026-10-15) 현재 변경
- 마이크 위젯의 크기를 HUD 비지도 위젯과 동일한 Size 0~21, scale 0.55~1.60, 단계당 0.05로 조절합니다. 핀치/노란 핸들/접근성 ±1, 편집 중 현재 Size 표시, 균등 비율, 편집 종료 후 크기 유지. 기존 per-route 저장키/저장값과 오디오 동작은 보존합니다.
- 여러 마이크는 공통 최대 scale 기준으로 간격 확보, portrait 하단 조작부 여유 확보, 크기에 따라 floating menu leading 여유 반영. 화면에 맞출 때 내부 글자·미터까지 함께 축소하여 잘림을 방지합니다.
- 최초 host 9개·정상 Release 229.470초/595 source drift0/strict signature PASS. 최종 보완본 r2도 host 9개 PASS(3.665초), 정상 Release 372.360초/595 source drift0/strict signature PASS. 현재 소스 SHA 일치. 최종 앱 normal-release-r2-sealed/ShotGuide.app, verification.json. source-scope-r2.json은 이전 STBOF 대비 UI 2개 변경/순수 helper·test 2개 추가/삭제0을 확인합니다. 근거 `/private/tmp/SG2801-devlogs/MICWZ1015A/commands.txt`·test.md. 실제 터치/회전/편집 종료 UI 수락은 대기이며 install/launch/Git/배포/새 simulator/삭제 0. 이전 미완료 항목을 보존합니다.

## STBOF1015A (2026-10-15) 현재 변경
- 최종사용자정정: hand아이콘/HW EIS 유지·메뉴 EIS On/Off,gyro shake만disable. 수평유지/하드웨어EIS/설정코드보존. `HorizonLockFrameProcessor`의translation=false 및stabilizer.offset호출주석보존,single/front/back도false. 기존EIS와gyro알고리즘/설정6파일HEAD SHA동일.
- host22PASS·정상Release396.469초/593source drift0/strict signature/XCTest0/instrumentation OFF,1.0.3(23). `/private/tmp/SG2801-devlogs/STBOF1015A/normal-release-r1-sealed/ShotGuide.app`에는이전OMN/ALB/PRV변경도포함. `verification.json`·`commands.txt`근거.
- 기기설치/실행/새nativepixel회귀0,Git/push/TF0. 이전중단검사는자동재개하지않았음. 실기기EIS hand UI·실제connection/native pixel·roll수락은새현재상태/idle·설정/큐보존gate후검사. pendingID삭제하지않음.
- 재활성시주석의원래offset호출·constructor translation요청·single/multi요청을함께복구하고실제흔들림/망원/30·60FPS/회전/지연/저장규격·오디오/큐보존을검증한뒤다음개선판릴리즈. 기존원본/기존큐를소급처리하지않음. 완료한일회성script/log/snapshot을재실행/덮어쓰지말고새label사용.

## PRVZM1015A — 미리보기 외곽선 제거·배율 겹침 수정 / 아이폰18 설치 (2026-10-15)
- 원인: single preview의전체canvasaspect-fit 하단과별도offset zoomrail이독립배치되어4:3화면에서교차했습니다. zoomrail을6pt 아래로옮기고동일SensorPreviewMenuLayout좌표계의실제rail CGRect.minY를source GeometryProxy원점으로변환해preview하단에8pt여유를확보했습니다.
- 새CameraUI순수geometry는원래fit크기를유지해overlap만상향이동하고세로공간자체가부족할때만동일ratio로재fit합니다. 저장raster/해상도/FPS/카메라설정은변경하지않습니다. Creator의기존전체배경계약은유지합니다. single/portrait/RAW/LivePhoto/PhotoHorizon/multicam saved-area Rectangle5개의yellowstroke만clear fill로바꿔AXbounds/출력치와mask는유지,중앙focus/level/HUD편집선은보존했습니다.
- host실제source/test body SHA동일한독립package에서5PASS/0FAIL. Full sensor375×812,portrait/landscape4canvas×5ratio,safeorigin,9:16공간부족,stale/unmeasured rail 사례를검사했습니다. 최초CoreGraphics명시import누락컴파일오류를수정하고r2에서통과했습니다. SwiftPM native build-system deprecated warning은기록했습니다.
- 정상Release archive343.129초/591source drift0·strict signature/XCTest0/acceptance macro off·testabilityNO PASS. 앱에기존ALBUI1014A앨범UI변경도포함됩니다. 새source가추가되어이전ALBUI sealed acceptance/plan은전체current source검사에서막히며후속native/UI검사는current source로새build/plan이필요합니다.
- fresh11 CoreDevice lockState45초timeout→설치/실행0.18조회 unlocked·앱/캡처확장0을확인하고설치직전다시process0·prefs/mode/Support/tmp baseline과3초stability를확인했습니다.18설치4.892초/1.0.3(23) readback PASS,prefs/mode bytes동일·기존support/tmp size/mtime·추가/변경/삭제0. 일반실행은기존큐자동재개와분리해미수행,실제화면/터치/PreviewFrame비교는미수행입니다.
- 명령/근거: `/private/tmp/SG2801-devlogs/PRVZM1015A/commands.txt`·verification.json·host-tests-r1/r2.log·host-source-r2.json·normal-release-r1-result/source/log·normal-app-r1.json·18-install-r1-verification.json·각snapshot/기기조회입니다. 정상앱 normal-release-r1-sealed/ShotGuide.app, archive BOKKI-CAM-Preview-1.0.3-23.xcarchive. 예약된device mutation없음,기존앨범/큐미완료temp는유지합니다.
- commit/push/TestFlight/심사변경·새simulator/runtime0. 현재수정본은로컬개발용23이며기존TestFlight23과소스가다릅니다. 이ID는11/18화면수락전temp에서지우지않습니다.

## ALBUI1014A — 애플 사진 앱 스타일 앨범 UI 구현·컴파일 / 실기기 수락 대기 (2026-10-14)
- 현재worktree의신규앨범UI는미커밋이며기존TestFlight23과다릅니다. 날짜/시간·원형back/picker헤더,선택표시·자동센터링하는lazy썸네일strip,전체사진그리드(영상길이),읽기전용정보패널을추가했습니다. 사진tap으로controls표시를전환하며영상의native controls를보존했습니다.
- 원본aspectFit와기존최근Cine처리본identity추적/페이지3개한정/prefetch/local-first·iCloud명시동의·QR·권한거부독립시스템picker를유지합니다. grid/info중영상은pause/비활성화하고thumbnail은current/fast/local-only≤512px이며재요청/화면이탈generation·cancel로늦은다른asset콜백을배제합니다. 새Photos 쓰기/삭제·처리큐 기능은추가하지않았습니다.
- 컴파일: Release native/test build r2 327.240초(589source drift0),touch UI test compile r3 194.054초(589 drift0),normal developer Release archive r4 350.116초(589 drift0),strict signature/XCTest0/acceptance macro off·testabilityNO PASS. r2이후차이는새UItest한파일뿐이며앱/native testsource는동일합니다. 공용foreign lock대기는소유자변경/삭제없이기다렸고동시build/test/install0입니다.
- 새자동검사: local-only/current·cloud미재시도,asset교체late callback무시,disappear image release/callback취소3건;실제라이브러리preview/grid/info읽기전용snapshot1건;grid/info/선택/닫기실터치1건을작성·컴파일했습니다. 실행0이므로PASS로보고하지않습니다. 기존loader/cinematic/paging runtime도이번에는재실행0입니다.
- fresh기기조회:11 잠금/passcodeRequired true·실행중main1;18 CoreDevice4016. 두기기연결/잠금해제/현재작업없음질문을제출했고미답변으로설치·재실행·설정/큐/앨범쓰기0을유지했습니다. native/UI plan준비만했고queued device mutation script0입니다. normal앱이준비됐지만일반실행은기존큐자동재개와분리합니다.
- 명령/근거: `/private/tmp/SG2801-devlogs/ALBUI1014A/commands.txt`·verification.json·각build-result/source/log·prepared-plans.json·11/18-precheck*.json/log. 정상앱normal-release-r4-sealed/ShotGuide.app·normal-app-r4.json,archive BOKKI-CAM-Album-1.0.3-23.xcarchive,검사용release-acceptance-r3-sealed/ShotGuide.app·ui-runner-r3/ShotGuideUITests-Runner.app를보존합니다.
- 재개는fresh사용자작업없음확인을device-work-confirmation.json에기록하고run-device-stage.py의11/18 native→ui를한건씩실행합니다. 각단계fresh lock/baseline/stability/서명·source→test→보존readback→normal app restore를수행합니다. XCTest암호안내는사용자직접입력이필요하며수집/우회금지. 완료한build label은재실행하지않고실패/중단시새label로helper를복사합니다. temp ID는실기기수락전유지합니다.
- 디자인참고: https://support.apple.com/guide/iphone/view-photos-and-videos-iph3d267610/ios . commit/push/TestFlight/심사변경·새simulator/runtime0입니다.

## TFMAIN1014 — main 반영·양 아이폰 설치·TestFlight1.0.3(23) 완료 (2026-10-14)
- 승인된 녹화/처리 개선·리팩토링과 build23을 main 소스commit `5ec1fd716bae0fa7e3b4172303fdb749a6f81e37`으로push했습니다. 대기기록0215957 이후 이번완료증거만 추가push하며 최종main/remoteSHA·clean은artifact final-git-complete.json을 기준으로 합니다.
- 사용자 두기기 작업없음/ASC로그인완료 확인 후 fresh lock·설정/기존파일baseline·설치직전stability 비교·archive source/signature/profile 확인을 수행했습니다.11 설치4.603초/18 설치1.953초 exit0, 양기기 BOKKI CAM1.0.3(23) readback PASS입니다.
- 양기기 prefs/mode-settings 원문SHA 동일.11 support1219/tmp440,18 support1206/tmp619 기존파일 size/mtime 동일·추가변경삭제0. 앱제거/초기화/큐삭제/촬영0. 설치후실행중main app각0이며기존큐자동재개보호로ordinary launch를하지않았습니다. 설치수락을기능검사통과로확대하지않습니다.
- r15b source587 SHA일치 확인후build번호만 변경, native23PASS/7local+2Photos영상decode/126mode-lens/54fresh preview 근거재사용. Release archive137.424초/export32.013초/upload75.643초 성공·배포입력537 drift0·메인/두확장 서명/버전/dSYM·HealthKit없음/Notice PASS. 최초helper의Capture Extensions경로누락을수정한검증으로성공archive를재사용,업로드1회. normal acceptance macro off/XCTest0.
- AppleVALID·upload접수/buildID `c9143d44-b250-46e3-b73a-b57f4d77d950` 일치. BOKKI CAM Internal139빌드/1테스터 IN_BETA_TESTING, ko/en-US 안내등록·기존138빌드/테스터ID/그룹속성/심사선택21 보존.
- 웹로그인복구 후실제그룹23 “테스트 중”·139빌드/1테스터·테스터화면의23설치표시를확인했습니다. 테스터설치표시는기능검사를대신하지않습니다. 기본viewport폭0으로첫캡처실패/좁은fullpage가있어임시1200×900에서readable증거를저장하고viewport를reset했습니다. 테스터연락처원문은artifact에만보존합니다.
- 명령/근거: `/private/tmp/SG2801-devlogs/TFMAIN1014/commands.txt`·api-commands.jsonl·verification.json·web-readback.json·11/18-delivery-result.json·final-git-complete.json. 요약정본 `docs/app-store/TFMAIN1014/verification.json`.
- 산출물: 같은root `BOKKI-CAM-1.0.3-23.xcarchive`, `export/BOKKI CAM.ipa`, `internal-builds-readable.jpg`, `internal-testers-readable.jpg`. 완료upload/group/install helper재실행금지. 별도 OISAU/IP11/RFTOP/ordinary startup·전체UI·latency 미완료는유지하고TFMAIN1014만temp에서제거합니다.

## 최신 후속 상태 — OISAU1014A / IP11V1013A (2026-10-14)

현재 아이폰11 설치본은 일반 developer Release **1.0.3(22) r15b**입니다. 587source는acceptance14와동일,acceptance macro/testability off,stale XCTest bundle제거/기존Authority·Team서명strict PASS. 최종설치11.825초·version readback·설정/mode/기존파일보존PASS,실행중ShotGuide0. 기본실행이기존사용자큐를자동재개할수있어ordinary launch는미수행했습니다. 예약된late install/mutation scripts 없습니다.

핵심수정: shared high-rate/full-sensor writer의일반오디오/Auto실제FPS/이중회전/encoder초기제출분리,외부오디오source-clock 전달,Horizon bounded pool 및B-frame 재정렬오판. native23PASS,실촬영5구성60/60/30/30/30FPS,로컬7영상전체decodePASS. 사진동시촬영의공백은held/unique로분리기록하며고유센서FPS로확대하지않습니다. Full 포맷일반Auto HWactive0,4Kactive1이므로모든포맷HW효과통과주장금지.

실제Photos: corrected 일반3024×4032/Horizon1972×2628 각10초영상1개·30FPS·PTS역행0/audio1·최대간격33.33ms. 기기full decode와host ffmpeg두사본PASS. device RPC timeout으로monitor만중단했던standard검사는읽기전용조회복구후completed 결과회수,timeout을저장실패로오인하지않음. 이후126모드전환/lens불일치0·fresh54/54·latest request burst9/9 PASS. 이전DualAspect0프레임이번미재현,근본원인해결확정아님. graph median1851.854ms는목표미달이며다른fixture와비교금지.

**남은작업은전체UI검사와ordinary startup·latency목표입니다.** r10d/core·r11/smoke는automation mode60초timeout/0실행,기기화면에XCTest용암호안내확인. 사용자가기기에서직접입력해야하며암호수집/보안우회금지. 연결/idle/설정·파일기준을새로확인후acceptance14를임시설치하고 OISAU1014A/ui-r14.xctestrun·run-ui-r14.py를새label로사용. runner12의UI source는14와동일,normal15b에는fixture가없어대체불가. 먼저smoke1건으로인증복구를확인한뒤FPS/LUT5/HUD/지원설정전체행렬을수행하고normal15b로돌려놓습니다. 공용owner lock·고정DD/jobs2 유지,타작업잠금해제금지.

OIS: 일반사진/영상에독립On/Off 공개API없음. explicit lensStabilizationEnabled는bracket photo전용이며현재앱에bracket촬영이없어기존메뉴추가0. 11현재Photo포맷Wide/Tele bracket지원,UltraWide/전면Wide/TrueDepth미지원. 조회를actuator검증으로확대하지마십시오.

캐시10곳·구형product9곳정리/free약5.995GB,delivery사본stale XCTest1개제거. source/리소스/검증media/백업/archive보존. 초기r1 manifest35개mtime변경은별도기록했고원문baseline이없어초기내용동등성확정불가. fixture격리/동일bytes재기록방지를적용,after-normal-final-r15b까지추가설정/mode/기존파일변경0입니다. 사용자는자동검사·11만지정했고장면이어두워실물흔들림/초점/화질/육성비교통과로사용하지않습니다. 전체완료로temp IDs를지우지마십시오.

근거 OISAU1014A/progress.json·coverage-status.json·commands.txt·native-r14-summary.json·native-r14-movie-decode.json·photos-r14-movie-decode.json·mode-pair-r14-summary.json·normal-final-r15b-delivery-result.json, IP11V1013A/commands.txt·after-normal-final-r15b-preservation.json 및test.md. 일반앱 /private/tmp/SG2801-devlogs/IP11V1013A/release-delivery-r15b-sealed/ShotGuide.app, UI용app release-acceptance-r14-sealed/ShotGuide.app.

## 최신 TestFlight — TFBLD1013A (2026-10-13)
- BOKKI CAM **1.0.3(22)** 업로드/Apple VALID/내부 배포 완료. build ID `e3ad1424-0c5d-4bfa-95cc-2d53dd96ddf3`는 업로드 접수 UUID와 일치합니다.
- BOKKI CAM Internal 같은 그룹의138빌드·1테스터,22 IN_BETA_TESTING. 실제 웹 빌드 목록의 “테스트 중” 및 테스터 화면을 확인했습니다. 테스트 안내 ko/en-US를22에 등록했고 기존 그룹/테스터/137빌드는 보존했습니다.
- 소스는 main `4b5f8b6` 위 RFTOP1013A 미커밋 리팩토링과 build22 번호입니다. commit/push0이며 App Store 심사 선택은21 그대로 확인했습니다. 아래 TFREL1012A는 이전 배포/심사 이력입니다.
- 호스트17/Debug 컴파일을 소스 동등성으로 재사용, Release archive174.825초/export32.379초/upload71.851초/536입력 drift0·서명/dSYM PASS. capture 확장 검증 경로만 바로잡아 성공 archive를 재사용했고 업로드1회입니다.
- 기기 설치/실행/기능검사는 이번에 하지 않았습니다. 테스터 웹의22 설치 표시는 물리 기능검사를 대신하지 않습니다. RFTOP 및 기존 실기기/저장본 수락 대기는 temp.md에 남아 있습니다.
- 명령/근거: `/private/tmp/SG2801-devlogs/TFBLD1013A/commands.txt`·`verification.json`, `docs/app-store/TFBLD1013A/verification.json`, test.md TFBLD1013A. archive/IPA/스크린샷은 같은 artifact root에 보존합니다. 성공 upload/group helper 재실행 금지.

## 최신 로컬 개발 — RFTOP1013A (2026-10-13)
- 사용자 요청한 상위 10개 리팩토링 구현 완료: queue retry/cache·Omni cadence 3개 상태를 CameraCore로 추출하고 CameraProcessing의 7개 렌더링 책임을 별도 파일로 분리했습니다. 작업트리에 있으며 기준 main은 `4b5f8b6`입니다.
- 실제 호스트 테스트17 PASS, iOS Debug build-for-testing r3/strict codesign PASS. render 본문7개/타입54개/Omni field58개 보존. 최초 두 import 오류와 원인 확인·수정 후 최종 성공 근거를 보존했습니다.
- 실기기 실행·설치는 아직 없음: 11 잠금(`passcodeRequired=true`), 18 미연결. stale 11 로그로 현재 idle를 추정하지 않았습니다. 기존 설정/큐/미디어 보존, native renderer·저장본 수락은 temp.md RFTOP1013A에 남아 있습니다.
- 명령·산출물: `/private/tmp/SG2801-devlogs/RFTOP1013A/commands.txt`, `verification.json`, `build-r3-sources.json`, `build-product.json`. RFTOP의 로컬 Debug 앱은21이며, 후속 TFBLD1013A에서 같은 리팩토링을 Release22로 배포했습니다. App Store 심사 선택은21입니다. 다음 실행은 새 label과 fresh source/device 확인을 사용합니다.

## 이전 배포·현재 심사 선택 이력 — TFREL1012A (2026-10-12)
- 소스 main `70edc300237dc121a136de98cf7cc8ccc85b5918` 커밋·푸시 후 BOKKI CAM1.0.3(21) 서명 archive/export/upload 및 Apple VALID를 확인했습니다. 최종 문서 커밋/원격 SHA·clean은 `/private/tmp/SG2801-devlogs/TFREL1012A/final-git.json` 기준입니다.
- TestFlight: BOKKI CAM Internal 동일group ID의137빌드·1테스터,21 IN_BETA_TESTING. 실제 웹의21 “테스트 중” 및 테스터 노출 PASS. 이전19/20 웹 대기도 해소했습니다.21 클라이언트 설치는 별도 미실행이며 직전 개발 설치는 STBAUT1011의20입니다.
- App Store: 미승인/심사 대기18을21로 교체·재제출했습니다. 새submission `3936fbf6-7754-4e2c-b751-a26dcb58d9c1`, 제출 2026-10-12 01:08:45 KST, 선택build `7f9eda58-d46c-4453-ae60-96305d0aad37`. API/web 모두 WAITING_FOR_REVIEW, AFTER_APPROVAL 유지. 아직 승인·공개가 아닙니다.10locale/20사진·연락처/demo·식별자를 보존했고 notes의 새21 안내 및 HealthKit 삭제 메모를 확인했습니다.
- source551 중build번호 외550동일로 기존 호스트43/18 native21고유/22실행/4K30저장3건을 재사용했습니다. 실제 손흔들림·전체 화면 지연·11/장시간/LUT 정책 미완료는 temp.md에 유지합니다. 이번 기기/Photos/큐 작업0이며21 TestFlight 업로드를 기기 설치로 보고하지 않습니다.
- 결과/명령: `test.md` TFREL1012A·`docs/app-store/TFREL1012A/verification.json` 및 `/private/tmp/SG2801-devlogs/TFREL1012A/commands.txt`. Archive `BOKKI-CAM-1.0.3-21.xcarchive`, IPA `export/BOKKI CAM.ipa`를 보존합니다. 완료한 upload/cancel/submit helper를 다시 실행하거나 같은 IPA를 재업로드하지 않습니다. 아래 이전 기록은 당시 상태입니다.

## 최신 작업 — STBAUT1011 (2026-10-12)
- 사용자 요청: 손떨림 Auto 지연 수정·제어 통합·오픈소스 적용. Off/On UI, native lowLatency→standard, Horizon gyro One Euro/시간 보간 구현. 아이폰18 실제 프레임 도착1.57초→65~69ms,4K30 저장3개 PASS.
- 호스트43·18 native21고유/22실행 PASS. 최종 Release167.041초/551source drift0/서명 PASS, 아이폰18 설치·args=[] 일반 실행 PID48752·카메라 화면 확인 및 설정 의미/mode bytes/기존 파일 내용 metadata 변경삭제0입니다. MediaPipe Apache 고지는 Release bundle에 포함됐습니다.
- **최신 설치본**: `/private/tmp/SG2801-devlogs/STBAUT1011/release-delivery/ShotGuide.app`,1.0.3(20), binary SHA `e3ddaef4def6eedef426eb8bfbcb9f4b7908a93749053f2ff74a6151a2a75f87`. 고정 DerivedData도 현재 STBAUT1011 소스입니다. 아래 이전 PERF 기준 앱을 최신 수정본으로 설치하지 않습니다.
- 남은 것은 실제 손으로 흔든 장면/화면 전체 지연 수락입니다.11은 이번18 재개 범위 밖입니다. `temp.md`/`test.md` STBAUT1011 및 `/private/tmp/SG2801-devlogs/STBAUT1011/verification.json`·`commands.txt`가 기준입니다. 이전 PERF/LUT 제안·사용자 데이터·부분 장시간 원본은 보존했으며 새75분/Git/배포 작업은 없습니다. 대표님의 장면 재고정·앱 유지 답변을 받았고 현재 실내 피사체를 확인했습니다.

# LUTFST1011 — 다음 저장 방식 변경안

대표님이 LUT 적용 시 최종본만 저장하고 별도 원본 및 대기열을 줄이는 방향을 제안했습니다. 현재 사진의 기본 deferred 처리·시네마 originalAndProcessed 강제·원본우선 migration을 확인하고 temp.md에 변경안/수락 기준을 기록했습니다. 런타임 코드는 아직 변경하지 않았습니다. PERF1011A1 장면 재배치 답변은 받았으며 장시간 검사는 재시작하지 않았습니다. 다음 실행 시 저장 정책과 STBAUT1011 변경을 포함한 비교 조건을 대조하며 기존 사용자 자료/큐에는 새 정책을 소급 적용하지 않습니다.

# 2026-10-11 23:19 KST 당시 기록 — 아이폰18 설정 복구·Release 설치, 장면 재배치 대기

PERF1011A1은 아이폰18만 검증합니다. 대표님은22:20 앱 종료/재실행을 직접 했다고 확인했습니다. 첫75분 검사는49분7초에서 중단됐으며 통과가 아닙니다.8.31GB 원본/133MB 부분crop과 기존 사용자 원본·큐는 보존합니다. 장시간 종료 시 full crop이 durable stage보다 먼저 수행되어 background 만료 전에 큐에 들어가지 못한 점도 별도 미완료 제한입니다. 기존 recover helper로 해당 unjournaled tmp를 자동복구할 수 없으며 임의 삭제·가짜job 생성은 금지합니다.

CameraLaunchJournal 격리 호스트5/40assertion 및18 native10 PASS. 별도 native 복구1 PASS로 기록된 현재값과 일치할 때만 preference4키와 원래mode file을 복구했습니다.75분 검사 시작 전 설정 의미/mode bytes와 일치하며 기존 파일 metadata 변경삭제0입니다. 일회 fixture는 exact SHA 대조 후 제거했고 현재547소스는 최신 봉인 Release와 일치합니다. Release99.068초/binary e6cf9cf0…를 설치했으며30초 `18-optimized-video-pilot-r4`는 원본+LUT2Photos/2880×2160·30fps·오디오 coverage99.9503%/전후 설정·기존 원본·큐 보존 PASS입니다.

현재 문제는 촬영 장면입니다. 저장본12샘플 nonblack이지만 대표 원본/LUT 및 실제 미리보기는 피사체를 식별할 수 없는 흐린 표면입니다. 후면 카메라 앞을 비우고 선명한 장면으로 다시 고정·BOKKI CAM foreground 유지 요청에 답변을 기다립니다. 새75분 촬영은 시작하지 않았습니다. 충전80%/nominal/여유238.8GB는 사전 상태이며 장시간/화질/성능/전력 PASS가 아닙니다. 검사 인자 없는 일반 실행 PID48594 복귀 및 전후 설정/mode bytes/기존 파일 보존 PASS입니다. 최신 `final-readback-r2.json`과 `18-normal-after-journal-r1-transaction.json`을 사용하십시오.

비교용539소스는 기존 exact baseline을 별도 디렉터리에 복사하고 검사 격리만 수정한 Release281.903초/서명·source drift0로 봉인했습니다. PCM·preview·앨범·HUD 성능 코드는 기준선 그대로이며 기기 설치0입니다. **고정 DerivedData Release 산출물은 기준 앱**입니다. 수정본 설치는 `launch-journal-preservation/optimized-release-journal/ShotGuide.app`와 같은 폴더의 seal manifest를 사용하십시오. 기준 앱은 `baseline-safety/baseline-safe-release/ShotGuide.app`/SHA fb7c6057…입니다. 기존 e17c7591… 기준 앱에는 검사 설정보호가 없으므로 재사용하지 않습니다.

모든 증거·명령은 /private/tmp/SG2801-devlogs/PERF1011A1/device18-20261011-200516에 있습니다. 시작 전 최신 상태·설정/큐·촬영 중 여부를 확인하고, 사용자 답변/선명한 화면으로 장면 조건을 충족한 뒤 짧은 A/B3회와75분 전후각1회/MultiCam10분/Cine10분을 이어갑니다. Video/Cine HUD는 지원되지 않으며 실제HUD는MultiCam만 검증합니다.11·Git/배포/Store·새simulator는 이번 대상이 아닙니다. source가 같은 유효 검증은 재사용합니다.

# 2026-10-10 최신 — 시네마틱 앨범 준비 안내·LUT 처리본 선택 수정 및 양 기기 설치

CINALB1006: 대표님의 “수정해” 및 “두 기기 모두 작업 없음” 확인으로 local-only progress를 preparing으로 유지하고, PhotoLibraryView에 camera.recentResult를 전달했다. 시네마틱 원본에서 처리본 Photos ID가 도착하면 자동 연결하며 사용자의 수동 페이지/시스템 선택은 보존한다. 촬영·원본·저장 품질과 기존 Omni 변경은 유지했다.

호스트 14 PASS, 아이폰18 native 24 PASS, 아이폰11 공통 앨범 native 22 PASS, 모두 FAIL/SKIP 0이다. 11은 현재 Cine 메뉴가 없어 전용 두 검사를 대상에서 제외했다. 18 실제 SwiftUI 앨범에서 기존 신고 영상의 원본→LUT 처리본 선택 및 로컬 재생 ready 0.8577s를 확인했고 양 Photos 각 3개와 별도 native Cine 픽셀을 decode했다. 이 검사는 완료 ID 발행만 모사했으며 새 촬영부터 전체 앨범 UI 수락은 아직 남아 있다.

최종 signed Debug BOKKI CAM 1.0.3(20), 소스 537개 drift 0, strict signature PASS, binary SHA `1e42354bfa9d2e4ce4e671e326b6e7bb17e5398425307a182bc6e4a2ea83fcba`. 양 기기에 설치·앱 정보 readback·테스트 인자 없는 일반 실행을 완료했다. 고정 DerivedData와 owner.pid가 있는 공용 잠금만 사용했다. 재빌드/이미 통과한 native/Photos를 반복하지 않는다.

아이폰11 일반 실행 후 Video 수평 잠금 값만 360_lock→off로 바뀌었다. 이를 보존 실패로 기록하고 다른 설정·큐가 같음을 확인한 뒤 소유한 PID 22344를 종료, 원본 모드 프로필과 해당 preference 한 키만 복원했다. 복원 직후 및 후속 조회에서 설정 의미·모드 bytes·기존 support/tmp 내용 metadata 변경/삭제 0이다. 복원 뒤 새 PID 22361이 감지되어 마지막 app-closed guard는 exit 1이었으며 새 실행을 보존했다. 출처와 Horizon Lock 값 변경의 실제 원인은 미확인이다. 일반 실행 최신 로그 세 복사는 정확히 20,000,000bytes의 CoreDevice 7000/POSIX 60 실패라 진단 근거로 사용하지 않는다. 다음에 조사할 때 새 실행/현재 작업 상태와 유효한 로그부터 확인한다.

남은 CINALB1006 수락은 새 짧은 Cine+LUT→앨범의 전체 화면 흐름, 실제 cloud-only UI, 11 수평 잠금 변경/새 실행 원인 확인이다. 기존 청감/HUD/11 버튼/TF 그룹 웹 로그인 대기는 유지한다. 이번 Git/배포/Store·심사·새 simulator/runtime 변경 0이며 TestFlight 20은 이번 앨범 수정과 직전 Recorder 프레임 수정을 포함하지 않는다.

근거: `/private/tmp/SG2801-devlogs/CINALB1006/fix-20261010-213403/commands.txt`, final-readback.json, verification.json, 양 xcresult/실제 Photos 첨부·handoff·source manifest·pre/post snapshot/preservation·11 복원 readback 및 test.md CINALB1006. 기존 사용자 자료와 봉인된 배포 산출물을 보존한다.

# 2026-10-10 최신 — 옴니 프레임 수정·양 실기기 자동검증/설치 완료

OMNFR1010A는자동실기기완료근거를test.md에기록하고temp.md에서제거했다. 영상보다약1.6초앞선오디오를같은lock에서전부쓰던경로를 실시간최대4chunk flush로수정했고pause/finish는전량drain한다. 샘플/FIFO/채널/timestamp/선택해상도/codec/FPS/버퍼상한을유지하며새async queue/의존성을추가하지않았다. 임시측정코드는제거했고선행오디오끝부분회귀가양기기에서통과했다.

signed Debug BOKKI CAM1.0.3(20),source536 drift0/strict signature PASS,binary SHA `44e443c92c3405cd46ceb2107d724a85ded0686e739ff9ece15ab6eedd2ce4fa`.11/18 native각14PASS/0FAIL/0SKIP·FHD/4K×Omni On/Off 각각4take PASS다. On의FHD/4K FPS는11 29.918700/30.276722,18 30.016138/30.190678이며Off는모두30.0이다. 세로4:3 1080×1440/2160×2880·On3route/AAC2ch·Off system/mono1ch·8clip 독립decode/AAC finite/끝부분·정렬PTS 최대11 41.667ms/18 33.334ms·50ms초과gap0를확인했다. 강제portrait capture API/saveToPhotos=false 검사다.

통제잡음AAC -14.225058dB·3입력10ms Debug p95는11 3.588375ms/18 1.415083ms다. 같은noise core의host16/합성말소리 SNR+4.845dB 증거는재사용했다. 양개발앱설치/readback BOKKI CAM1.0.3(20) 및test 인자없는일반실행·검사직후PID11 22004/18 45541·전후설정/mode bytes/기존원본·큐·tmp 내용metadata 변경·삭제0를확인했다. 신규tmp와OS containermanagerd의검사파일보호attribute 변경은별도로기록했다. 전체Photos/원본bytes hash검증이나실제청감/Photos저장수락으로확대하지않는다.

대표님의작업없음/“검사기다려” 답변으로공용Xcode를3220.416초기다렸으며외부owner/process를변경하지않았다.11 native14후18 CoreDevice4016으로중단한원report와11 mode-settings60초timeout 부분snapshot을보존했다.11 새r2 copy120초로설치/일반실행까지완료했다. 이후 “아이폰18 연결·잠금 해제 완료” 답변과fresh baseline으로18 미실행단계만재개해완료했으며이번에11 통과검사를반복하지않았다. 현재우리별도runner/공유잠금소유는없다.

배포경계:현재TestFlight20과noise core는같고Recorder/해당검사2파일은새로달라 이번프레임수정은업로드20 IPA에없다. 새Git/배포/Store·심사변경/새simulator/runtime/설정복원/기기초기화/삭제0이다. 남은OMNNS1010A 실제주변소리·말소리청감/Photos,TF19/20 그룹웹로그인·HUD/11 실제버튼등기존pending을유지한다. 다음작업은live worktree/temp ID를확인하고완료된build/native/actualtake/설치를반복하지않는다.

명령/근거: `/private/tmp/SG2801-devlogs/OMNFR1010A/commands.txt`·final-readback-r1.json·verification.json·final-regression-18-transaction-r1-result.json·final-install-11-transaction-r2-result.json·원인측정·source manifest·양xcresult/8clips/media-readback·각snapshot/preservation 및test.md OMNFR1010A. 이전실패/보호중단/부분snapshot·sealed archive/IPA·기존사용자자료를보존한다.

# 2026-10-10 최신 — 옴니 양 native 통과·18 실제녹화/설치 완료, 11 초반FPS 재검 진행

OMNNS1010A device-resume-r1:대표님이두기기모두작업없음이라고답해현재두연결/잠금·설정/기존원본/큐baseline을새로확보했다.고정DerivedData에서signed Debug BOKKI CAM1.0.3(20) build-for-testing5.631초/source536 drift0/codesign PASS다.536source가TFOMNI1010 sealed 배포manifest와모두일치해host16PASS/합성말소리결과는재사용한다.이번production/버전변경·Git commit/push·새TestFlight/Store/review·simulator0이다.

양EnhancedMicrophoneRecorderTests 각각13PASS/0FAIL/0SKIP, 통제잡음AAC RMS비0.194423(-14.225dB)·stereo288,000samples 및기존ratio/입력누락/clock/실패회귀PASS다.3route10ms block의Debug p95는11 3.570ms/18 1.407ms다.18 실제FHD/4K×Omni On/Off4take portrait4:3 1080×1440/2160×2880·30±0.5fps·audio/decode PASS,On3route/stereo2ch와Off system/mono1ch를확인했다.API로portrait을지정했고Photos 쓰기0이며실물회전/실제말소리·야외청감수락으로보고하지않는다.

18 최종개발앱1.0.3(20) 설치readback·인자없는normal launch exit0/main44963 및최종설정/기존큐/원본보존PASS다.양native/실제take후prefs 의미/mode-settings bytes 동일·기존사진/큐/원본/tmp 내용metadata 변경·삭제0, support media/queue 추가0이다.새tmp는우리검사clip/UUID/profraw뿐이다.18 설치의검사생성파일OS 보호attribute5개는별도기록했다.앨범쓰기/초기화/옛설정복원0이다.

11 physical r1은On FHD28.371843/4K29.27614fps로30±0.5 검사2FAIL(Off30.0/30.015966)이다.4clip 비율/audio/decode는정상이며정렬PTS 누락은첫0.335초안에집중했다.비중단assert 이후첨부row의state=PASS를case성공으로인용하지않는다.원인은미확정이고다른공용Xcode와겹친환경을제거해재검한다.최초runner의owner.pid 누락을바로잡았고다른작업lock/process를건드리지않았다.최초cleanup owner.json 부재/실패xcresult와Debug build 뒤19/20 guard 불일치보완기록은보존한다.

11 r2는새main PID21042로xctestrun/case 전에보호중단했고최신로그27.9MB 복사는30초timeout/0bytes로invalid다.대표님이직접열지않았고작업없음이라고추가답한뒤11-pre-physical-r3 설정/원본/큐동일을확인했다.공용Xcode 작업종료를기다리며확인된idle PID만graceful stop→새physical r3→fresh snapshot→11 최종개발앱설치/일반실행/보존을이어간다.다른작업/잠금종료·삭제나old idle복사·guard제거는금지한다.양native와18 유효검사를반복하지않는다.실제voice/noise 청감/Photos·기존11 모드버튼/HUD 및TestFlight19/20 웹인증대기는유지한다.

명령/근거:`/private/tmp/SG2801-devlogs/OMNNS1010A/device-resume-r1/commands.txt`·verification.json·native-readback.json·18-physical-r1-readback.json·11-physical-r1-failure-audit.json·11-physical-r2-refusal.json·11-physical-retry-idle-confirmation-r1.json·pre/post snapshots/preservation·각native/physical xcresult/clip·source-reuse-readback.json·strict signature/Debug guard repair 및test.md OMNNS1010A.App:`/private/tmp/HZBLK92301-device-derived/Build/Products/Debug-iphoneos/ShotGuide.app`.부모phase/TF20 sealed archive/IPA·기존pending은유지한다.

# 2026-10-10 앞선 기록 — TestFlight1.0.3(20) 업로드/내부 그룹 API 확인, 웹 최종 확인 대기

TFOMNI1010: 대표님의 TestFlight 빌드업 요청으로 OMNNS1010A 옴니 주변 소음 개선을 BOKKI CAM1.0.3(20)에 포함했다. 현재 main기준5adc808 위 코드/테스트와 build20/문서는 미커밋이며 이번 Git commit/push0이다. 앱·확장·Watch8설정의 build19→20만 추가 변경했고 직전 검증 source536 중535동일, host16PASS·합성 말소리 SNR+4.845dB/noise-only -13.211dB를 재사용했다. 실제 AAC·A13 성능·물리 mic·청감·Photos는 여전히 대기다.

Release archive135.233초/export15.620초/upload70.262초 exit0, source536/archive inputs563 drift0. 앱·확장3개 모두 BOKKI CAM1.0.3(20), strict signature/dSYM UUID와 제거된 HealthKit 계약 PASS, Watch archive 제외. UUID 일치 dSYM에 새 reducer30symbols가 있어 링크를 확인했다. IPA21,546,962bytes/sha256 `e7484d211f6ece587f85f35720795d6615d2d9843bb92da8d49b9971bd080260`. 정확한 새 build ID `bc11739b-496b-4072-8399-49fd7ae3ee6d`가 VALID이며 BOKKI CAM Internal 동일 ID6a07ae25-4122-4f8d-b215-16874a39683b에 포함/IN_BETA_TESTING이다. 그룹136빌드·1테스터, 이전135빌드/테스터 ID/그룹 속성 보존 및ko/en-US 설명 readback PASS다. 기존 심사1.0.3(18)는 WAITING_FOR_REVIEW·선택build18·AFTER_APPROVAL을 보존했다.

실제 Chrome TestFlight페이지를 다시 열어도 로그인 화면으로 돌아가 그룹 Builds/테스터 화면은 미확인이다. 기존 로그인/2단계 인증 요청은 미답변이다. 로그인 완료 후 정확한 BOKKI CAM Internal에서20 테스트 중·테스터 노출을 readback하고, 같은 목록의19도 확인해 TFMAIN1010 대기를 함께 정리한다. API를 웹/클라이언트 설치 완료로 대신하거나 IPA를 재업로드하지 않는다. 이번 기기 종료/설치/실행·Photos/설정/앨범/기존 큐 쓰기·simulator/runtime·Store/review 변경0이다. 기존 OMNNS1010A fresh idle/AAC/CPU/청감과11 실제 버튼/Photos/HUD 등 대기를 유지한다.

후속native는 현재 project build20과 기존 OMNNS1010A Debug19의 번호 차이를 먼저 source/버전으로 대조한다. 이전 runner의 source guard를 제거하지 않으며, 필요하면 고정 DerivedData에서 새 signed Debug20 artifact와 manifest/runner를 준비한다. TestFlight20 업로드를 실기기 설치로 보고하지 않는다.

명령/근거: `/private/tmp/SG2801-devlogs/TFOMNI1010/commands.txt`·verification.json·internal-readback.json·store-preservation-readback.json·web-readback.json 및test.md TFOMNI1010. source-state.json·release-source.patch·new-source/에 배포 소스를 보존했다. Archive: `/private/tmp/SG2801-devlogs/TFOMNI1010/BOKKI-CAM-1.0.3-20.xcarchive`; IPA: `/private/tmp/SG2801-devlogs/TFOMNI1010/export/BOKKI CAM.ipa`. 다음 작업은 live worktree와 해당 ID의temp.md만 확인하고 source hash가 같은 유효 검증을 재사용한다.

# 2026-10-10 앞선 기록 — 옴니 주변 소음 보완, 실기기 적용/청감 대기

OMNNS1010A: 대표님이 옴니의 주변 소음이 너무 크다고 확인했다. 기존160Hz 저역 중심 감쇠와 최대28% 환경음 합성의 한계를 동일 광대역 PCM으로 재현했다. CameraQualityCore에 linked-stereo7대역 stationary noise reducer를 추가하고 감지한 주기성/급격한 시작·조용한 신호를 보호하며, 강한 음성 anchor의 다른 환경음 비중을5%로 제한했다. 샘플 수·스테레오·bypass·외부/최대3입력·영상 설정을 유지한다. production은 ClearSceneSelectiveFusionEngine.swift·새 ClearSceneStationaryNoiseReducer.swift다. core7새검사+기존9검사16PASS, 통제 잡음 -13.256dB/음성 대역 신호97.1%. 동일 합성 말소리+잡음 fixture는 SNR+4.845dB·speech projected gain90.65%·noise-only -13.211dB·finite/clipping0다. 이 수치를 실제 야외 소리/청감 수락으로 확대하지 않는다.

signed Debug test build45.617초/source536 drift0/codesign PASS, BOKKI CAM1.0.3(19). Native class에 AAC 소음 감쇠/기존 스테레오·비율·실패 회귀와3입력10ms CPU 검사를 컴파일했다. 현재11 available/unlocked이나 기존 main PID20628이 실행 중이고 작업 유무 질문은 미답변,18은 unavailable다.11-readonly-r1 snapshot만 확보했으며 앱 종료/설치/실행·촬영·Photos/큐 쓰기0. fresh idle 확인과 새 pre-native snapshot 후 `/private/tmp/SG2801-devlogs/OMNNS1010A/run-device.py <11|18> native r1`를 순차 실행하고 설치·정상 실행·전후 설정/기존 원본/큐 보존·실제 소리 수락을 이어간다. 준비한 runner가 기존 활동 확인을 요구하므로 답변 없이 guard를 제거하거나 옛 확인을 복사하지 않는다. A13 실제 처리 시간과 AAC/물리 mic/청감은 아직 미확인이다.

이 수정은 main5adc808 위 미커밋 로컬 변경이며 이번 Git/새 TestFlight 배포0이다. 서버1.0.3(19)는 TFMAIN1010의9acd4fe 소스이므로 새 소음 처리가 포함됐다고 보고하지 않는다. 기존 OMNASP1009·TFMAIN1010·다른 pending/사용자 데이터와 sealed artifact를 유지한다. 근거: `/private/tmp/SG2801-devlogs/OMNNS1010A/commands.txt`·verification.json·host-final1-result.json·speech-quality.json/reuse·built-app.json·source-build-r1.json·devices-before.json·11-readonly-r1/ 및test.md OMNNS1010A. 현재 Debug App은 고정 DerivedData의ShotGuide.app이다.

# 2026-10-10 앞선 기록 — main 반영·TestFlight 1.0.3(19) 내부 그룹 API 확인, 웹 노출 확인 대기

TFMAIN1010: IP11MD1010 구현·테스트와 build19를 main `9acd4fe8127aace79c3ce95ea3c6e88be83ff0fe`에 커밋/push했고 원격 SHA 일치·clean을 확인했다. 결과 문서는 후속 main 커밋/push로 반영하며 최종 상태는 `/private/tmp/SG2801-devlogs/TFMAIN1010/final-git.json` 기준이다. 앱/확장/Watch8설정 build18→19 외 source 변화0이므로 기존 host5PASS·11/18 native 각2PASS·18 실제12버튼 전환1PASS를 재사용한다.11 실제 버튼/이전 실물 수락은 계속 pending이다.

Release archive100.347초·export16.461초·upload65.943초 exit0, 각 source534 drift0. 서명 앱/확장3개 모두 BOKKI CAM1.0.3(19), dSYM UUID 일치 PASS, Watch archive 제외. IPA는 `/private/tmp/SG2801-devlogs/TFMAIN1010/export/BOKKI CAM.ipa`이며 sha256 `c2390205a15efcc836f0742cbf115c5af026e899f32659616d56013f81fcf904`. 정확한 새 build ID `30428d18-427f-4594-92e1-ca5f7c66ad19`가 VALID이고 BOKKI CAM Internal 동일 그룹 ID `6a07ae25-4122-4f8d-b215-16874a39683b`에 포함/IN_BETA_TESTING이다. 그룹135빌드·1테스터이며 이전 빌드·테스터 ID·속성 보존, 새 빌드 ko/en-US 설명 readback PASS다.

남은 단계는 Chrome 로그인 만료로 확인하지 못한 실제 그룹 Builds 목록의19 테스트 중 표시와 테스터 화면 노출이다. 대표님께 로그인·필요한2단계 인증 완료를 요청했고 답변 전이다. 인증을 우회하거나 업로드를 반복하지 않는다. 로그인 완료 후 정확한 BOKKI CAM Internal에서 두 화면을 readback해 web-readback.json·internal-readback.json·verification.json과 test.md를 갱신하고 완료된 TFMAIN1010만 temp.md에서 지운 뒤 결과 문서를 main에 커밋/push한다. API 확인을 웹/클라이언트 설치 완료로 대신하지 않는다.

기존 심사1.0.3(18)는 WAITING_FOR_REVIEW·선택 build18·AFTER_APPROVAL을 다시 확인해 보존했다. 이번 기기 설치/실행·촬영·Photos/기존 큐 변경·심사 재제출·simulator/runtime 작업0이다. 명령·검증·Git·심사 보존 근거는 `/private/tmp/SG2801-devlogs/TFMAIN1010/commands.txt`·api-commands.jsonl·verification.json·final-git.json·store-preservation-readback.json 및test.md TFMAIN1010이다. 기존 사진·설정·큐·sealed artifact와 이전 수락 대기를 유지한다.

# 2026-10-10 최신 — 아이폰11 영상 전환 수정·양 native/18 UI 통과, 11 버튼 확인 대기

IP11MD1010: main8a525f6 위 미커밋 수정이다.11 Multi Camera/Creator4K30의 Auto 적용 뒤 hardware cost0.540812→1.1911111로 시작 실패/Photo fallback이 반복됐다. Auto만 실제 지원 알고리즘/한도1로 해결하고 scan/cache/retained/final 비용 검사에 포함했다. 명시 선택·선택 센서·해상도·FPS·HDR를 보존하며 미지원은 Off로 숨기지 않는다. production 변경은 MultiCamCaptureService와 VideoModes policy다.

host5PASS, native11-r1/18-r2 각각2PASS. 실제4K30 Auto cold/warm·동일 센서/fallback=false:11 requested Auto·preferred/active2·cost1.0,18 native Auto(-1)·active3/5·cost0.5.18-ui-r6 실제12모드 버튼 전환·target ready/idle/양 native pane 접근1PASS. AX hittable=false는 실제 중심 터치가 성공한 오탐으로 분리했다.44pt/zIndex production 실험은 효과가 없어 모두 원복했고 최종 production source는 native 통과본과 동일하다. 유효 결과를 다시 실행하지 않는다.

최종 signed build35.301초/source534 drift0/codesignPASS, binary `d2cda2d0396107857576abdc9b4902f38fa6b3dfd1305cf9e6fa690d4326910f`. BOKKI CAM1.0.3(18)/com.taption.shotguide를11/18 최종 설치/readback하고 test 인자 없는 normal launch exit0를 확인했다.11 일반 Photo/single ready·busy=false(00:38:15UTC),18 main process readback이다. 양 최종 prefs 의미/mode-settings bytes 동일·기존 사진/큐/원본/tmp metadata 변경·삭제0,media/queue 추가0. 새 tmp는 XCTest profraw/UUID 경로뿐이다. 최초 설치의 OS 보호 attribute 추가는 별도 증거로 보존한다. 앱 제거·Photos쓰기/삭제·촬영/녹화·큐/설정 복원0이다.

남은 필수 수락은11 실제 사진→멀티카메라→Video→사진 버튼 전환이다.11 UI r1/r2는 iOS automation 초기화 timeout으로 case 미시작이며 버튼 기능 PASS로 보고하지 않는다. 현재 수정 앱을 일반 실행한 뒤 대표님께 직접 전환 확인을 요청했고 답변은 아직 없다. 답변/현재 로그로 확인하거나 automation 초기화 원인을 해결한 뒤 fresh idle/unlock을 확인해 필요한 범위만 검사한다. 미러링 잠금은 background camera 차단을 유발했으므로 실제 카메라 검사에 반복 사용하지 않는다. 일반 앱은 현재 실행 중이므로 작업 중인지 확인하지 않고 재시작하지 않는다.

18 normal 최신 대용량 로그2복사는 CoreDevice7000/socket closed·20,000,000bytes/stale/incomplete로 invalid 처리했다. camera-ready tail은 미확인이다. 작은 최종 snapshot은18-after-normal-final-r2로 완전하게 재확인하여 보존PASS이며18 native/12회 UI 통과와 normal camera-ready 미확인을 구분한다. 실패/부분 복사와 sealed 결과를 덮어쓰지 않는다.

근거: /private/tmp/SG2801-devlogs/IP11MD1010/commands.txt·verification.json·preservation.json·native-final-reuse.json·11-native-r1/18-native-r2/18-ui-r6.xcresult·각 native/UI readback·최종 install/normal launch result·initial-install-evidence/·test.md IP11MD1010. 고정 App: /private/tmp/HZBLK92301-device-derived/Build/Products/Debug-iphoneos/ShotGuide.app. 이번 Git commit/push·Store/TestFlight·simulator/runtime 작업0. 기존 PHAPQ01010/MP4FOC1009/HUD/Photos 대기는 유지한다. 사용자 자료·원본·앨범·실패 큐·설정을 초기화/옛 상태 복원하지 않는다.

# 2026-10-10 앞선 기록 — 메인 커밋·푸시 및 두 아이폰 설치 완료

MAINIP1010: 누적177파일을 main `bea3272b90aa33b65b4d5710a4762a743084569e`에 커밋/push하고 원격 SHA와 clean을 확인했다. 코드532파일은 PHAPQ01010 signed artifact와 동일해 재빌드/반복 시험 없이 사용했다. BOKKI CAM1.0.3(18)/com.taption.shotguide를11 Pro와18 Pro Max에 설치하고 이름·버전·build readback과 normal launch exit0를 모두 확인했다. 설치 후 문서만 추가 commit/push하며 최종 main SHA/clean은 `/private/tmp/SG2801-devlogs/MAINIP1010/final-git.json` 기준으로 확인한다.

설치 구간의 양 기기 설정값/mode-settings bytes와 기존 사진·큐·원본 metadata는 동일했고 삭제0이다. 직전 기록 이후11에 추가된 multiPhoto2건은 각각 원본3개 저장/PTS 실패 blocked로 설치 후에도 보존됐다. normal launch 이후18에02:58:09KST singlePhoto1건 completed(원본1·처리본1, stackfalse)와 f/1.48→f/1.4 설정 변경을 관찰했다. 실행 주체는 아직 확인되지 않았으며 사용자 확인을 요청했다. 현재 상태를 이전 snapshot으로 되돌리지 않는다. 정상 실행과 이 journal readback을 일반 UI/실물 SW aperture 수락으로 대신하지 않는다.

PHAPQ01010/MP4FOC1009와 기존 HUD/Photos 시각·실물 대기는 temp.md에 유지한다. Store/TestFlight·새 simulator/runtime 작업0. 후속은 현재 main/dirty 상태와 최신 기기 작업을 다시 확인하며 같은 source의 유효 검증을 재사용한다. 명령/검증/보존: `/private/tmp/SG2801-devlogs/MAINIP1010/commands.txt`·verification.json·preservation.json, test.md MAINIP1010. App: `/private/tmp/HZBLK92301-device-derived/Build/Products/Debug-iphoneos/ShotGuide.app`.

# 2026-10-10 앞선 기록 — 일반 포토·SW 조리개·큐 수정, 두 실기기 설치/자동 검사 완료

PHAPQ01010: 일반 Photo는 자동3-frame focus stack 대신native1회. SW aperture는 유효 depth/matte/foreground instance mask로 피사체를 보호하고 배경만 blur한다. 피사체를 구분하지 못하면 sharp bytes 그대로(subject_unavailable/SW·피사체 찾는 중)이며 전체 blur fallback 금지. LUT 사람 영역은 유지하고 preview CPU mask 검증은 cadence를 따른 worker에서만 한다. foreground pending wake는 coalesce/serial priority→composition이고 critical/촬영 중은 대기한다. measured_pts_delta_exceeded_50ms만 immutable failure로 정확히분류해 실패/noncompleted/재촬영 안내는 유지하면서 Start/Retry/자동 dispatch를 막는다. 다른 IO/Photos실패 retry와original/checkpoint를 보존한다.

host32PASS.11 Pro iOS27.0.1/18 Pro Max iOS27.2 최초native 각18PASS(실제UW Photo native1회/recommended1/stackfalse4032×3024;Photos쓰기0). 실제 기존 desk photo18 reprocess1PASS: Vision 분리 피사체 없음→sourcebytes/SHA256 동일sharp fallback. encodedvalid matte는foregroundcontrast 유지/background blur/원래dimensions 통과. 마지막 queue18=10PASS/0FAIL/1SKIP,11=9PASS/0FAIL/0SKIP. SKIP은 사용자가 삭제한 기존7failed job readback이며 Photos의 정확한원본21ID는21/21존재를별도PASS했다.

사용자가02:08:25KST에7failed composition queue jobs를 직접삭제했다고확인했다. 로그7delete events와42경로삭제가일치하며 복원/재생성금지다. native fixture own UUID 삭제1event와 구분한다. 현재visiblephoto manifests11=33completed,18=29completed. mode-settings bytes동일·prefs 설정값동일(JSON Data3키씩normal launch재직렬화순서만변경),agent Photos쓰기/삭제0. 실패한23MB camera log partial/stale는.invalid.json으로제외하고 native1MiBtail export의2026-10-09T17:23:08Z현재이벤트를사용했다.

finalsignedDebug BOKKI CAM1.0.3(18), source532/drift0/codesignPASS. binary202e459efba19d10965999987ecf0514a8a04023c557952e4ce96ef94a79f550.11/18둘다최종설치/이름·version·build·bundle IDreadback 및normal launch exit0. 이전 MP4FOC1009 코드도포함돼설치됐지만4배 실제선택→첫센서 UI·근원거리선명도/손떨림·Photos수락은여전히대기다. 아래 “설치0” 기록은과거상태다.

남은PHAPQ수락: 일반mainUI셔터→새Photos의원본+처리본화면,실물피사체SW조리개foreground경계/초점/background blur. 기존원본+처리본설정을유지하므로촬영1회와앨범2결과를혼동하지마세요. build/native/install을화면/새Photos수락으로대신하지말고temp.md의ID를유지합니다. 다른HUD/Omni/rotation/광학대기도그대로입니다. Git/Store/TestFlight/simulator 작업0. 현재source/WIP/사용자설정/앨범/삭제/큐를초기화·옛상태복원·임의정리하지마세요.

근거 /private/tmp/SG2801-devlogs/PHAPQ01010/verification.json·preservation.json·review.json·change.patch·commands.txt·source-build.json·native-validation-reuse-final.json·host로그·18-native-r1/r3/r4/r5.xcresult·11-native-r1/r3.xcresult·18-native-reprocess-r3/·18-photos-original-readback.json·18-queue-readback.json·user-queue-deletion-confirmation.json 및test.md/temp.md. 고정app /private/tmp/HZBLK92301-device-derived/Build/Products/Debug-iphoneos/ShotGuide.app. 실패artifact/잠금guard/partial복사도보존합니다.

# 2026-10-10 최신 — 멀티포토4배 우선 촬영·초점 수정, 실기기 대기

MP4FOC1009: 실제 sensor 선택/focus/LOCK 역할을 shutter 시점에 고정하여 해당 phase와 그룹 내 요청을 먼저 제출합니다. 동시 그룹/물리 센서·해상도·balanced 화질·cache/이미 촬영한 역할 제외·AE/AF LOCK·기존 prefs/큐를 보존합니다. capture graph의 AF/AE·렌즈 이동이150ms 안정된 뒤 요청하고 약2초 미수렴은 실패/재시도 안내입니다. activeFormat이 동일하면 재설정하지 않고 변경 시 터치 AF/AE 위치를복원합니다. 광각 digital 대체를허용하지않습니다(MPTELE0001).

host17PASS·최종signed Debug BOKKI CAM1.0.3(18) source526/drift0/codesignPASS. binary7c36e18074335615354d029042f79d293968069d3f7cc195af1adea77feaebd3. 현재 수정 앱의 설치/실기기 검사는0입니다.11 locked/mainPID19429,18 unlocked/mainPID42514이나 camera-latest 마지막은10/09 14:39:55UTC여서 현재 작업 여부 질문 대기입니다. §11 때문에 현재 process를 유지했습니다.18 설정두파일 bytes·app support/tmp metadata 변화0. 미러링 대상은11,QuickTime USB 확인은noWindowsAvailable로18 현재 화면을 확보하지 못했습니다. 이를idle/기능PASS로오인하지마세요.

10/09UTC13:49~13:50의 옛 일반session에서는물리망원minimumFocusDistance1160mm·근접한계2회/초점수렴timeout1회가있었습니다. 이는현재피사체의거리측정/수정후기능근거가아닙니다. native opt-in fixture는Tele 첫요청·터치point·AF/AE·원본EXIF를검사하고Photos없이ownDocuments폴더에근거를남깁니다.컴파일만됐고실행하지않았습니다. idle readback+fresh snapshot/새revision 후 guarded run-device.py로양기기native/실제선택UI·설치/readback을이어가고근원거리선명도/손떨림·Photos를따로수락하세요. MP4FOC1009/MPTELE0001과기존HUDLAN/HUDSIZ등미완료항목을유지합니다.

근거 /private/tmp/SG2801-devlogs/MP4FOC1009/verification.json·commands.txt·activity-guard.json·preservation.json·review.json·change.patch·historical-focus-and-order.json·host.log/host-source.json·build.log/build-result.json/source-build.json·signature.log 및test.md/temp.md. app은 /private/tmp/HZBLK92301-device-derived/Build/Products/Debug-iphoneos/ShotGuide.app. 이전 실패/성공artifact를덮어쓰거나현재설정/원본/큐를복원/삭제하지마세요. Git/Store/TestFlight/simulator변경0입니다.

# 2026-10-09 23:50 KST 앞선 기록 — 멀티카메라 가로 HUD 배치

HUDLAN1009: 양 가로 방향에서 PiP/HUD 플로팅 메뉴를 영상 상단 중앙, 정보7위젯을 왼쪽, 지도를 오른쪽 세로형 영역으로 배치했습니다. CameraUI의 upright canvas/영역 정책과 live/저장 renderer가 같은 경계를 사용합니다. menu/HUD safe-area 좌표를 통일했고 단순 회전으로 저장 위치/크기/지도 방향/배경을 재작성하지 않습니다. 새 journal optional landscapePresentation은 물리 가로 UI와 실제 main-pane 가로 출력일 때만 true이며 기존 journal은 false입니다.

최종 source520/drift0·새 변경 라인 경고0·signed Debug BOKKI CAM1.0.3(18) 아이폰18 설치/readback 완료. host13/native-r2 11PASS(동일 source 재사용), 최종 가로 UI-r4 1PASS(양 방향) 및 동일 production/portrait fixture의 UI-r3 크기1PASS입니다. 실제 카메라+방향/GPS metadata 주입으로 menu 중심 오차1pt·왼쪽7카드 비충돌·오른쪽195.33×440pt 지도·0/1/9 크기 단계/영상 폭 경계를 확인했습니다. 손으로 돌린 센서 전이·새 Photos 저장본·다른 MultiCam 배치의 직접 UI 수락은 이 결과로 대신하지 않습니다.

11은 마지막 snapshot도 locked라 검사/설치0, 기존 mainPID19429 유지. 초기18 snapshot 이후 자동 검사 전에 기존 일반 session에서 추가된13사진 manifest와 설정6키/Settings JSON 변경은 현재 값으로 보존했습니다. 첫 UI r1의 map press가 기존 Equal Split의 셔터에 걸려 Take-3B50D048-6219-49E7-AF21-CFA1B68BBD23을 생성했고 teardown 때문에 MOV2개가 미완결이며 WAV3.611초입니다. 기기 파일/정확한 복사본을 ui-r1-capture-preserved에 보존했고 Photos save-completed는 관찰되지 않았습니다. 이후 PiP/SkipPhotoSave로 보완했고 after-ui-r1→최종 설정 의미 변화0·원본/큐 추가/변경/삭제0(진단 로그 제외)입니다. 과거 설정 복원/파일 정리/초기화하지 않습니다.

남은 HUDLAN1009는11 잠금 해제 후 현재 작업 guard·최신 source/fresh snapshot/새 revision으로 native/UI·설치, 실물 가로 양 방향/세로 복귀 화면 및 새 HUD Photos 시각 수락입니다. MCROTA/HUDSIZ/옴니 등 기존 temp 항목의 남은 기준은 그대로 유지합니다. 유효한 native/portrait UI는 hash 대조 후 재사용하며 같은 xcresult/snapshot을 덮어쓰지 않습니다. Git/Store/TestFlight/simulator 작업0입니다.

근거 /private/tmp/SG2801-devlogs/HUDLAN1009/verification.json·commands.txt·review.json·preservation.json·task.patch·source-build.json·native-validation-reuse.json·portrait-validation-reuse.json·18-native-r2.xcresult·18-ui-r3/r4.xcresult·양 방향 layout/menu PNG·18-final-relevant-events.json·ui-r1-capture-preserved/ 및 test.md HUDLAN1009. app은 /private/tmp/HZBLK92301-device-derived/Build/Products/Debug-iphoneos/ShotGuide.app 입니다.

# 2026-10-09 22:42 KST 앞선 기록 — HUD 위젯 크기 단계 표시·지도 폭 제한

HUDSIZ1009: 크기 조절 중 현재 크기를 최소0부터1씩 늘어나는 정수 단계로 표시합니다. CameraUI의 공유 정책을 pinch/handle/VoiceOver와 badge가 사용하며 일반0~21, 지도0~9입니다. 실제 최소 배율0.55에서0단계,1단계당0.05, 지도9단계가 영상 전체폭입니다. 지도preview/compass/drag와 저장renderer/snapshot도킹에 같은 폭cap을 적용합니다. 기존 연속·oversized저장값을 로드 중 재작성하지 않고 새resize만 정수로 저장합니다. badge 글자/손잡이44pt touch target은 축소해도 유지됩니다.

최종 source517/drift0·새경고0·signedDebug BOKKI CAM1.0.3(18) 아이폰18 설치/readback완료. host8PASS/native-r2 8PASS/UI-r2 1PASS. 실제preview에서9→확대9→최소0→손잡이1→확대9의 정수표시/지도폭비율/영상내bounds를 확인했고 commit로그도9/0/1/9입니다. 첫 UI 실패는 최소손잡이13.2pt target을44pt로 보완했고 native OCR0/O는 실제캡처 확인 후 숫자token만 정규화했습니다. 최초 실패 evidence를 보존합니다.

양 설정/mode-settings 의미변화0·기존media/queue metadata변화0·삭제0, Photos쓰기/삭제/열거0.11은 freshlocked guard로 검사시작전중단·설치0, 기존 mainPID19429 유지.18 main/testhost는 종료됐습니다. **HUDSIZ1009 남은 범위는11 잠금해제 후 같은native/UI/설치입니다.** 새Photos저장본·실물Auto회전·옴니청감과 이전 수락기준은 별도로 그대로 남아있습니다. 새simulator/Git/Store/TestFlight작업0입니다.

현재 근거는 /private/tmp/SG2801-devlogs/HUDSIZ1009/verification.json·commands.txt·preservation.json·review.json·task.patch·source-build.json·host-source-parity.json·18-native-r2.xcresult·18-ui-r2.xcresult·0/1/9 PNG·18-final-widget-events.json 및 test.md HUDSIZ1009입니다. 후속 검사는 최신source확인·freshsnapshot·새revision·소유lock을 사용하고 같은 유효결과를 반복하지 않습니다.

# 2026-10-09 22:00 KST 앞선 기록 — 멀티카메라 Auto 가로 미리보기 수정

MCROTA1009: 세로 고정 UI에서 Auto capture의 가로 각도를 preview에도 적용한 불일치를 수정했습니다. per-sensor SDK mount map/physical observer는 정상이었고 rear 수동0도는 portrait logical90이라 정상 표시됐습니다. Auto preview를 portrait canvas90으로 센서별 변환하고 capture는 기존 물리 각도를 유지합니다. PiP rectangle display aspect도 같은 정책을 적용합니다. manual pane 우선·전역 lock/Horizon 기존 basis를 보존합니다.

최종 source515/drift0·signed Debug BOKKI CAM1.0.3(18), 아이폰18 설치/readback 완료. host3PASS/native-r1 6PASS·240sensor matrix, metadata report MainActor 경고만 수정 후 해당 actual-capture fixture-r2 1PASS·최종 실제 카메라8MOV decode8PASS입니다. 가로 Auto좌/우1920×1080, Auto세로/수동0도1080×1920·30fps. 실제 phone pose는 faceUp이고 requested pose metadata matrix라 손 회전이나 Photos/UI 통과가 아닙니다.11은 locked guard에서 검사 전 중단하고 기존 앱을 종료·설치하지 않았습니다. 양 설정/mode-settings 의미 변화0·기존 원본/큐 metadata 변경0·삭제0, Photos 쓰기/삭제0.

남은 MCROTA1009 기준은11 잠금/기존 작업 guard 확인 후 최신 source/새 snapshot을 이용한 native·설치,18의 실물 Auto 가로 양방향 화면과 Photos/UI 수락입니다. 손 회전 비동기 질문 응답은 아직 없습니다. 이전 HUDOVL1009/OMNASP1009의11 실제 입력·음질/Photos 수락도 그대로 남습니다. /private/tmp/SG2801-devlogs/MCROTA1009/verification.json·commands.txt·preservation.json·review.json·source-build.json·18-native-r1/r2.xcresult·matrix/final8MOV·test.md MCROTA1009가 현재 근거입니다. 새 simulator/Git/Store 작업은 없습니다.

# 2026-10-09 21:25 KST 최신 — 옴니 실제 카메라·마이크 동작 확인

OMNCHK1009: 대표님의 "옴니 마이크 제대로 동작하냐" 문의에 실제 아이폰18 촬영으로 확인했습니다. HUDOVL1009 final source513/drift0/signed binary 동일, production 수정·재빌드0. 실제 CameraCaptureService의 Video/물리 Wide·세로4:3·HEVC30·HDR/Horizon Off, FHD/4K × 옴니 On/Off의4take가 native1PASS/0FAIL/0SKIP 안에서 전부 통과했습니다. Front/Rear/Omni 세 SDK 입력 live·외부 입력false·mix lag0, 세로1080×1440와2160×2880·약30fps·비디오 decode/audio track을 readback했습니다. 옴니48kHz stereo AAC, Off는 이번 설정의 system mono AAC입니다. 실제 audio decode finite/nonzero·clipping0·연속 exact무음0, 480sample phase 지표는 옴니1.20/1.17입니다. 다른 시점의 주변 소리4take이므로 잡음 제거율/음성 선명도의 통제 A/B 수락은 아닙니다.

검사전 일반 앱 로그에서도 최근 옴니2take의3입력 live와3840×2160 요청→2160×3840 encoder 적용을 확인했습니다. 실행 주체는 추정하지 않습니다. actual native의 video_drops32/30은 before_recording_epoch warm-up이며 accepted recording gap0; 총 drop을 녹화 중 손실로 보고하지 않습니다.11은 새 physical2 잠금 guard로 실행 전 중단했습니다. 양 설정·mode-settings 의미 변화0·기존 큐/원본 metadata 변화0·삭제0,18 진단 로그와 검사 생성 tmp영상4/profraw만 추가·변경,11 기존 appfiles 변화0입니다. Photos쓰기·삭제·열거/초기화/Git/Store 작업0.18 test host는 종료됐으며 현재 사용자 설정을 복원하거나 초기화하지 않았습니다.

확인 문의와18 실제 입력/저장 검증은 test.md OMNCHK1009에 기록했습니다. **남은11 actual 촬영·같은 음원/환경의 음성/야외 잡음·Photos와 HUD UI 수락은 기존 OMNASP1009/HUDOVL1009에 유지합니다.** 아래 설치 직후 "실제18 촬영 대기"는 당시 상태이며 이번4take 근거로 갱신됐습니다. /private/tmp/SG2801-devlogs/OMNCHK1009/verification.json·commands.txt·preservation.json·18-native-physical2.xcresult·18-physical2-relevant-events.json·18-actual-media-analysis.json·18-native-physical2-OMNASP1009-actual-camera-microphone-readback.txt와4MOV가 최신 근거입니다. 후속은 최신 source guard/소유 lock/새 stage로 진행하고 현재 유효한 검사를 무조건 반복하지 않습니다.

# 2026-10-09 21:08 KST 앞선 기록 — 아이폰18 옴니/HUD 수정본 설치 완료

IP18OM1009: 대표님의 "아이폰18 다운" 요청에 따라 연결/잠금 해제된 아이폰18 Pro Max에 최신 BOKKI CAM1.0.3(18) 수정본을 설치했습니다. CoreDevice 설치7.651초/exit0과 앱 이름·버전·build18·com.taption.shotguide readbackPASS. 이전4016 설치 대기는 해소됐습니다. HUDOVL1009 final source513/drift0 및 signed executable SHA b2c90b6191d77ddc874fee6822b4c8df4d017c49fb4d8ed3edaec8ee8d4716a7이 같아 재빌드/반복 검사0입니다.

이번 fresh before/after는18 preferences/mode-settings 의미 변화0, 현재 Application Support JSON125개 및 기존 큐/원본 존재·size/mtime 변화0·삭제0입니다. 앱 실행 요청/Photos쓰기·삭제·열거/Git/Store 작업0. 설치 요청은 완료했고 temp에서 IP18OM1009만 제거했습니다. **실제 옴니 On/Off camera/mic·야외 소리/Photos와 HUD UI 수락은 여전히 OMNASP1009/HUDOVL1009에 남아 있습니다.** 아래 이전 기록의18 설치/사후 보존 미확인은 당시 경계이며 이번 현재 설치 보존과 구분합니다. 사용자 설정·앨범·기존 처리 큐를 초기화하지 않습니다.

근거 /private/tmp/SG2801-devlogs/IP18OM1009/verification.json·commands.txt·preservation.json·18-install-result.json·18-apps.json 및 전후 snapshot. 앱 artifact /private/tmp/HZBLK92301-device-derived/Build/Products/Debug-iphoneos/ShotGuide.app. 후속 실제 검사는 현재 source guard/소유 lock/새 stage로 진행하며 통과한 source의 검사 결과는 재사용합니다.

# 2026-10-09 앞선 기록 — 위젯 겹침·옴니 영상 비율/합성 잡음

HUDOVL1009: 실촬영 화면에서 Pace·Altitude·Speed·Acceleration이 겹친 제보를 처리했습니다. 새 CameraUI/HUDWidgetCollisionLayout이 기존 비충돌 카드·크기를 보존하고 충돌한 카드를 영상 내부의 유효 위치로 옮깁니다. 표시/저장/이동·확대가 공통 정책을 사용하며 지도는 배경 계층입니다. 표시 보정은 메모리에서만 적용하고 사용자 편집 때만 기존 저장 경로로 반영합니다. 긴485'24" Pace의 한 줄 축소와 실제 제보 순서/작은 화면·회전·최대 확대·idempotence를 검사했습니다.

OMNASP1009: 대표님이 "옴니를 끄면 정상 비율"이라고 확인했습니다. 제공 MOV는 회전 metadata 없는 가로2880×2160이고 당시 로그는 unrotated3840×2160 fallback을 세로 pixel buffer에 적용했습니다. EnhancedMicrophoneRecorder가 요청 크기 쌍과 일치하는 실제 buffer 크기로 encoder를 구성하게 수정했습니다. 해상도·codec·bitrate를 낮추지 않습니다. 오디오는 설정된 마이크가 공통 PCM을 전달한 지점까지만 합성하고 미도착 입력 대기는1초로 제한/진단합니다. route weight와 잡음 감쇠 gain의10ms block 경계 변경을 sample별 ramp로 바꿨습니다. 원본 audio는 clipping0과10ms 경계 derivative5.01배, 실제 엔진의 통제 재현은 수정 전0.004182099→후0.000049619935로 통과했습니다. 이 수치를 야외 전체 노이즈 감소율로 보고하지 않습니다.

최종 호스트15PASS/source byte parity, 아이폰11 native r2의11PASS/0FAIL/0SKIP. 세로120×160 codec 저장과 원형shape, AAC callback 순서 비교24576sample/RMSE0, stereo/resample·외부 입력·pause·기존 파일·누락 오디오 보호와 long Pace saved renderer를 확인했습니다. r1의 AVAssetReader fixture 실패는 reader/track에 같은 asset을 쓰도록 고쳤고 실패 산출물을 유지합니다. 이후 production source는 그대로이며 실제 camera/mic 촬영 독립 테스트만 추가했습니다. final signed source513/drift0/diff-checkPASS/new-line warning0, 아이폰11 BOKKI CAM1.0.3(18) 로컬 설치/readback. 마지막 독립 테스트 warning 보정 후 재빌드된 signed binary도 다시 설치/readback 완료했습니다. 아이폰11 설정 의미 변화0·기존 큐/원본 존재/size/mtime 변화0·삭제0. 검사 생성 tmp 영상/profraw와 진단 로그만 추가/변경됐습니다. Photos 쓰기·삭제·열거0, Git/Store 작업0.

**현재 미완료:** 아이폰11 UI r1/r2는 runner 초기화의 com.apple.sharing.authentication12 실패로 요청 UI 실행0. 실제 옴니 On/Off camera/mic native 테스트도 컴파일만 됐고 physical1은11 잠금 guard에서 실행 전 중단했습니다. 아이폰18은 마지막 CoreDevice4016/unavailable로 이번 설치/native/UI/사후 보존 비교가 미확인입니다. 두 기기 잠금/연결 질문은 미답변이며 같은 재시도를 반복하지 않습니다. 해소되면 최신 source guard/소유 lock/새 전후 stage로 physical2·UI r3 등 미실행 범위를 순차 진행하고, 실제 야외 소리·새 Photos 저장본·대표님 HUD 배치 수락을 별도 확인합니다. 이미 유효한15/11 결과는 hash 대조 후 재사용하며 옛 전체11회귀 대기를 이번 fixture로 완료 처리하지 않습니다.

근거: /private/tmp/SG2801-devlogs/HUDOVL1009/verification.json·review.json·scope-audit.json·incremental.patch·commands.txt·preservation.json·validation-reuse.json·11-native-r2.xcresult와 PNG/MOV 첨부. 원본 분석은 /private/tmp/SG2801-devlogs/OMNASP1009/user-video-metadata.json·original-raster-evidence.json·user-audio-analysis.json·user-frame.jpg. 남은 기준은 temp.md, 완료된 구현/검사 범위는 test.md입니다. 사용자 원본·설정·앨범·기존 처리 큐는 보존합니다.

# 2026-10-09 앞선 기록 — 녹화 구간 거리·평균 페이스 및 HUD 위치/터치

HUDREC1009: 녹화 요청에서 거리/경과시간을0으로 시작하고 Pace는 녹화 경과시간÷거리의 평균으로 계산합니다. 미리보기 이동 제외, stop후 동결/새 녹화 초기화/취소·GPS갭·역순 보호. 녹화 전 및 유효 이동 없음은0.00/--, Speed·Grade는 기존 실시간 값입니다. 값은 preview/실시간·지연 saved HUD에 동일하게 전달하고 기존 journal은 새 optional recordingMetrics가 없으면 기존 순간 Pace를 유지합니다. 평균 기준 및 위치의 GPS/HUD 대상 질문은 미답변이라 평균과 확정 HUD 배치 문제를 먼저 처리했습니다.

Dashboard 전체 화면 좌표를 실제 영상 좌표로 맞췄고 저장된 위젯 위치·크기는 초기화하지 않았습니다. 하단 지도보다 camera controls를 위에 배치하고 빈 영역·정보행은 HUD 편집 터치를 통과시켜 셔터와 지도 편집을 함께 복구했습니다. signed source509 drift0, host3/양 기기 native고유9·UI고유3PASS, 양 BOKKI CAM1.0.3(18) 로컬 install/readbackPASS. 실제 카메라/고정 GPS fixture의8위젯 video containment, actual Equal Split/PiP 선택, 각2회 녹화 완료·재시작, 지도 길게 누르기·Speed/Grade 독립 편집을 확인했습니다. Photos save는 껐으며 실제 이동 GPS 검사는 아닙니다. 초기 OCR/터치/접근성 assertion 실패와 source SHA 재사용 근거는 보존했습니다.

양 prefs/mode-settings 내용 변화0·설정 JSON raw SHA도 동일,18 설정 JSON mtime만 변경. 기존 큐·원본 존재/size/mtime 변화0·삭제0(설정 JSON 제외), Photos쓰기/삭제0.11은 이번에 해제돼 최신 scoped native/UI도 완료했습니다. 이전 지도 디밍 등 과거의 전체11검사/Photos·실제 이동 수락은 개별 temp 항목을 유지합니다. 이번 ID의 남은 실제 GPS 위치/이동·거리/평균 페이스·새 Photos 저장본·대표님 화면 수락만 이어가며 이미 통과한 scoped 검사를 무조건 반복하지 않습니다. /private/tmp/SG2801-devlogs/HUDREC1009/verification.json·commands.txt·preservation-interpretation.json·runtime-recording-readback.json·validation-reuse.json·review.json 및 test.md/temp.md가 최신 근거입니다. 새 검사는 새 전후 stage·source guard·소유 lock으로 수행하고 현재 사용자 설정·앨범·큐를 보존합니다.

# 2026-10-09 최신 — Dashboard Speed 유지 + Grade 추가

HUDGRD1009: Speed와 Grade(경사도 %)를 함께 표시/독립 편집한다. Speed rawgrade/사용자 위치·크기는 유지하고 새 Grade rawgradient를 오른쪽(.84,.40)에 추가했다. preview/저장 renderer 모두 기존 telemetry.gradePercent를 정수 %/nil--로 표시한다. 새 export8위젯, 기존 journal에 gradient 없으면 새 Grade를 그리지 않으며 현재 mapBackgroundEnabled/direction·큐를 보존한다. 새 timer/observer/Published0, xcstrings Grade en/ko1줄만 추가.

signed build(source507 drift0/signaturePASS),18 native고유8PASS(r1 7PASS/위젯중첩 fixture1FAIL→대상 Y.80 분리 r2 failed-only1PASS/production동일·inverseSHA검증),18 UI2PASS/0FAIL/0SKIP. 실제 camera+GPS fixture2.58m/s의9.3KM/H·5.8MPH와 Grade3% 동시 표시, Grade이동·크기1→1.12/Speed배치불변을 검증했다. Grade3/-12% saved raster 및 옛 journal 불변도 확인. 화면4/텍스트2·저장대표이미지는 HUDGRD1009 root에 있다. 양 기기 BOKKI CAM1.0.3(18) 로컬 설치/readback·양 설정/mode-settings 의미변화0·기존 원본/큐 metadata/삭제변화0. 이번 검사 기준은 이전 HUDSPD1009의 Grade부재 UI 조건을 대체한다.

iPhone11은 여전히 잠겨 native/UI0, 해제 후 최신 source guard/새 전후stage로 동일 검사 대기. 실제 이동GPS/Grade·새촬영/Photos·대표님 화면 수락은 별도다. 과거 세션 설정의 실행주체 질문은 기존 기록에 유지하며 현재값을 초기화/복원하지 않는다. `/private/tmp/SG2801-devlogs/HUDGRD1009/verification.json`·commands.txt·test.md/temp.md가 최신 근거다. Git/스토어 수정0.

# 2026-10-09 최신 — Dashboard Grade를 Speed로 교체

HUDSPD1009: Grade(경사도%) 슬롯을 Speed(속도)로 교체했다. 기존 GPS telemetry와 km/h/mph 변환을 사용하고 preview/저장 renderer가 CameraUI HUDSpeedText를 공유한다. nil/음수/비유한값--,정지0.0,100미만1소수/이상정수. Swift case는 speed지만 raw persisted/accessibility ID grade를 유지해 기존 위치·크기·journal/큐를 초기화하지 않는다. 새 프레임 observer/timer/Published 없음. 오래된 dashboardLayout 없는 journal의 fallback renderer는 당시 배치를 유지한다.

host2/native고유7/UI2PASS, 실제 두단위 카메라 화면4장과 저장 crop2장을 확인했다. 고정GPS fixture2.58m/s→9.3 KM/H·5.8 MPH 및 Speed longpress/edit/Grade 부재를 검사했으며 실제 이동GPS나 새촬영/Photos 수락은 별도다. native r1의6PASS/1FAIL은 OCR이Latin KM을Cyrillic КМ으로 읽은 harness 비교 문제이고, 두lookalike만 정규화한 r2 failed-only1PASS. production source동일 및 test assertion 역변환SHA 일치로 기존6PASS를 재사용했으며 r1실패/원본 근거는 보존한다. signed build/source507 drift0/signaturePASS, 양 기기 BOKKI CAM1.0.3(18) 로컬 설치/readback 완료. Git/Store 작업0.

보존:11 prefs/mode-settings 변화0,여전히 잠겨native/UI 미실행.18은 자동UI 종료10:37:17 이후10:38:08~46의 별도 session84F65E0C-F895-4E31-92F8-D86F195EE0F5에서 Speed(rawgrade) 이동/배경Off/Video↔Cine가 기록돼 prefs15키·mode-settings가 바뀌었다. 실행주체를 비동기 확인 중이고 사용자라고 단정하지 않는다. 현재gradeY0.4476987/mapBackgroundEnabled=false등 최신값 유지·복원/종료0. 원본/큐 metadata는 Settings 이외 변화0·삭제0; Photos 쓰기/삭제0이며 전체미디어 bytes/앨범열거는 하지 않았다. raw preservation.json을 의미 변화0으로 바꾸지 말고 preservation-interpretation.json을 함께 읽는다. 이전09:45 사용자 변경 질문도 별도 미답변 상태이다.

11 해제 후 새stage snapshot·현재source/ownerlock 기준 HUDSPD1009 `run-device.py 11 native r1`·`11 ui r1`을 순차 실행한다. 기존 MAPBGO/HUDTAL 등의11 대기는 이전source runner를 그대로 실행하지 말고 현재source로 selector를 구성한다. 실제이동GPS/새촬영·Photos/대표님 화면과18 후속실행주체 확인은 temp에 유지. 최신화면 `/private/tmp/SG2801-devlogs/HUDSPD1009/18-HUDSPD1009-en_KR-speed-preview.png`·en_US-speed-edit.png, 최신근거 `/private/tmp/SG2801-devlogs/HUDSPD1009/verification.json`·validation-reuse.json·preservation.json·preservation-interpretation.json·commands.txt 및 test.md이다.

# 2026-10-09 최신 — 지도 배경 On/Off 메뉴

MAPBGO1009: 상단 GPS HUD 메뉴의 Dashboard에 Map Background On/Off(한국어 지도 배경 켬/끔)를 추가했다. Off는 사방 디밍·지도 fill·저장 raster의 도킹 띠를 숨기고 도로/경로/marker/방향/출처를 유지한다. UI 레이아웃/녹화 snapshot에 저장하고 실시간 PIP 및 지연 map build/검증/재사용 모두 기록값을 사용한다. 이전 설정/journal 기본On, cache version11/defaultOn signature는 유지하고 Off signature만 구분한다. 녹화/countdown/편집 중에는 배경 변경을 막으며 현재 설정/큐를 초기화하지 않는다.

signed build r2/source505 drift0/signaturePASS,18 native10/UI2PASS 및 actual menu/preview screenshot8장. 실제 Off map 도로3814pixel/빈 영역38715of44030pixel 투명, preview/saved alpha·2px export strip 제거·실제 MapLibre view/tiles 재사용·기존 On 저장 도킹48조합을 확인했다. 두 기기 BOKKI CAM1.0.3(18) 로컬 개발 빌드 설치/readback 완료. 이번 fresh before/after는 두 기기 prefs/mode-settings 의미 변화0, 기존 큐/미디어 존재·size/mtime 변화0·삭제0이며 촬영/Photos 쓰기·삭제0이다. 아래 HUDTAL1009의 이전 지도 변경 attribution 질문은 미답변이며 현재 값을 유지한다. 이번 보존을 과거 차이의 원인 확인으로 확대하지 않는다. Git/Store 작업0이다.

11은 fresh before/after에서 계속 잠겨 native/UI 미실행. 잠금 해제 후 새 stage snapshot·최신 source guard/lock 기준 MAPBGO1009 `run-device.py 11 native r1`·`run-device.py 11 ui r1`을 순차 수행한다. 이전 HUDTAL/HUDSOF/HUDDIM/HUDVPT의11 대기도 현재 공통 렌더링 기준으로 추가 검증한다. 새녹화/Photos 저장본·대표님 화면/실물 회전 수락은 별도이다. native saved 경로 근거는 실제 snapshot/cache와 production raster이며 Photos 새 영상은 아니다. 새화면 `/private/tmp/SG2801-devlogs/MAPBGO1009/18-MAPBGO1009-portrait-menu-on-selected.png`·portrait-preview-off.png·portrait-preview-on.png. `/private/tmp/SG2801-devlogs/MAPBGO1009/verification.json`·commands.txt·preservation.json 및 test.md가 최신 근거이다. 이전 source의 runner/보존 snapshot을 그대로 실행하지 않는다.

# 2026-10-09 최신 — 빨간 선까지 희미한 디밍 구간 확대

HUDTAL1009: 디밍 배경만 Gaussian falloff와 투명 외곽 taper64분할로 변경하고 좌우75%/상하250% 범위를 사용한다. 기존 full-opacity 위치core+0.8H와 지도 tile/route viewport1.5W×2.5H·위치/크기/방향·floating/도킹/clipping은 유지했다. preview/export 공통 mask와 cache version11. 실제 저장 PNG의1~10% tail65→159px(2.45배), 사용자 빨간 선 추정 거리1.3H에서 alpha0.8→6.7%. host10/native15/UI r3의2PASS 및 screenshot12장. r1/r2 UI 실패를 보존하고 검사 목적 좌표 고정·직접 손잡이 시작/0.25초 press/편집 유지 assertion을 적용했다. production/native/host source는 이후 변경0이라 host/native 통과를 재사용했다. 최종 source505 drift0/signaturePASS, 두 기기 BOKKI CAM1.0.3(18) 로컬 설치/readback 완료. Git/Store 변경0.

보존:11 설정 변화0,18 mode-settings 의미 변화0.18 지도 설정3키는09:45:12~35 별도 실행의 이동/pinch 로그와 일치해 현재 값(x0.5, scale0.982448)을 유지했고 과거 복원0이다. 직접 조작 여부를 비동기로 확인 중이며 답이 오면 attribution만 보완한다. Settings JSON 재직렬화 이외 기존 원본/큐 metadata 변화0·삭제0. raw preservation.json과 preservation-interpretation.json을 구분한다. iPhone11은 계속 잠겨 UI/native 미실행: 해제 후 최신 HUDTAL1009 source/snapshot 기준으로 검사하며 이전 HUDSOF/HUDDIM/HUDVPT의11 대기도 이 공통 검사로 확인한다. 현재 값 초기화/과거 값 복원/큐 삭제 금지. 가로 검사는 portrait UI 안의 landscape video이며 실물 회전·새촬영/Photos 수락은 별도다. `/private/tmp/SG2801-devlogs/HUDTAL1009/verification.json`·commands.txt·fade-comparison.json·test.md가 현재 기준이다.

## 2026-10-09 앞선 기록 — 디밍 경계 완화·범위 추가 확대

HUDSOF1009: 디밍 외곽을 좌우50%/상하150%로 두 배 확대하고32분할 quintic smootherstep으로 본체/외곽 연결을 완만하게 했다. 실제 map tile/route viewport는 이전 좌우25%/상하75%의 크기·배율을 유지한다. SwiftUI와 저장 composite의 배경/feature 범위를 분리했고 cache version10을 사용한다. host9PASS, iPhone18 native15PASS(양 경로 alpha 일치/실제 MapLibre5속도 투영/저장 도킹48조합), 실제 세로·가로 영상의 좁은 지도 UI2PASS/스크린샷12장. 이전 mask와의 fade-comparison.json에서 외곽2배와 본체 접합 기울기 완화를 확인했다. signed source505 drift0/signaturePASS, 두 기기에 BOKKI CAM1.0.3(18) 로컬 개발 빌드 설치/readback 완료. 설정/mode-settings 의미 변화0 및 기존 JSON11=173/18=124·원본/큐 metadata/삭제 변화0. Git/Store 변경0.

iPhone11은 계속 잠겨 UI/native 미실행. 최신 HUDSOF1009 source/현재 snapshot에 맞춰 해당 검사를 이어가며 이전 HUDDIM/HUDVPT의11 대기도 최신 공통 검사로 확인한다. 사용자 현재 값 초기화/과거 값 복원/큐 삭제 금지. 사용자 연결감 수락 및 HUDEDG1008의 새촬영/Photos 저장본 화면 수락은 별도다. 가로 검사는 portrait UI 안의 가로 영상이며 실물 폰 회전은 미실행이다. `/private/tmp/SG2801-devlogs/HUDSOF1009/verification.json`·commands.txt·fade-comparison.json·test.md가 현재 기준이다.

## 2026-10-09 앞선 기록 — 지도 축소 시 사방 디밍 확대

HUDDIM1009: 지도 render overscan을 좌우25%/상하75%로 넓히고 preview/export의 alpha mask를 양축으로 곱했다. 축소 map 양옆과 모서리 fade가 화면에 보이며 도킹 면은 영상에 flush다. floating road-only·기존 위치/크기/방향/opacity·큐를 유지했고 cache version9로 구분한다. host8PASS, iPhone18 native14PASS(r1에서13개 통과+r2에서 옛 probe 수정1개 통과 재사용), 저장 도킹48조합 PASS, 실제 카메라 세로/가로 영상 UI2PASS/스크린샷12장. signed source505 drift0/signaturePASS 및 양 기기 BOKKI CAM1.0.3(18) 로컬 개발 빌드 설치·readback 완료. preferences/mode-settings 의미 변화0, 기존 JSON11=173/18=124 및 원본·큐 metadata/삭제 변화0, Git/스토어 변경0.

iPhone11은 계속 잠겨 UI/native 실행0이다. temp.md HUDDIM1009/HUDVPT1009의 해당 검사를 잠금 해제 후 이어가며 새촬영/Photos 화면 수락은 기존 HUDEDG1008과 별도다. 현재 검증은 portrait UI 안의 세로/가로 영상이며 실물 폰 회전은 미실행이다. 초기 HUDDIM native r1의 실패는 옛 검사에서 영상 밖1002행을 읽은 test host crash였고 production source는 그대로다. 실패 자료를 보존하고 수정한 검사만 재실행했다. `/private/tmp/SG2801-devlogs/HUDDIM1009/verification.json`·commands.txt·test.md가 기준이다. 사용자 현재 값 초기화/과거 값 복원/큐 삭제를 하지 않는다.

## 2026-10-09 앞선 기록 — 촬영 HUD 경계 수정/아이폰18 실제 UI 통과

HUDVPT1009: live 지도 HUD가 실제 native 영상의 top/bottom에 붙고 영상 밖으로 이동하지 않도록 수정했다. host7PASS, iPhone18 실제 카메라 세로/가로 영상 UI2PASS(드래그/resize/screenshot10), native2PASS(저장 경계48조합), signed Debug build/source505 drift0/signaturePASS. 양 기기 BOKKI CAM1.0.3(18) 로컬 개발 빌드 설치/readback 완료. 사용자 설정/mode-settings 의미 변화0, 기존 JSON11=173/18=124 및 원본/큐 metadata/삭제 변화0. Git/스토어 변경0.

iPhone11은 잠겨 UI/native 실행0, 잠금 해제 후 동일 검사 대기라 temp.md HUDVPT1009 유지. 실제 phone rotation 및 기존 HUDEDG1008의 새 촬영/Photos 화면 수락은 별도다. `/private/tmp/SG2801-devlogs/HUDVPT1009/verification.json`·commands.txt·test.md가 기준이다. 초기18 UI 실패는 저장된 back rotation270의 가로 영상을 세로로 기대한 검사 조건 문제였으며 실패 증거를 보존했다. 사용자 현재 회전/HUD 설정을 초기화하거나 과거 snapshot으로 복원하지 않는다.

## 2026-10-09 앞선 기록 — 아이폰18 저장 HUD 수정 빌드 설치

IP18DL1009: 아이폰18에 HUD 수정 포함 BOKKI CAM1.0.3(18) 로컬 개발 빌드를 재설치하고 CoreDevice3.813초/exit0 및 앱 이름·버전 readback을 확인했다. HUDEDG1008의 source505 drift0/signature/native-r6 검증을 재사용해 재빌드/반복 검사0. 현재 설정·기존 JSON124개·원본 metadata/삭제 변화0. 설치만 수행했고 앱 실행/Photos/스토어/Git 작업은0이다. `/private/tmp/SG2801-devlogs/IP18DL1009/verification.json`·commands.txt 및 test.md가 근거다. IP18DL1009는 완료, 아래 HUDEDG1008의 실제 촬영/Photos 화면 수락은 유지한다.

## 2026-10-08 19:42 KST HUD 자동 회귀 기록

HUDEDG1008: 저장 영상 HUD의6pt 도킹 여백 및 지도 bitmap 확대의 투명 가장자리 틈을 수정했다. signed Debug build/source505 drift0, host5PASS, iPhone 11 Pro/18 Pro Max 각각 native4PASS 및48가지 FHD/4K/세로/가로/scale/도킹/opacity raster 조합 PASS. 두 기기1.0.3(18) 로컬 개발 빌드 설치·readback 완료. 실제 새 촬영/Photos 저장본의 화면 수락은 별도이므로 temp.md ID 유지. test.md와 `/private/tmp/SG2801-devlogs/HUDEDG1008/verification.json`·commands.txt가 기준이다.

기존 큐/JSON/원본 변화0.18의18:49:08 map drag로 위치Y0.799→0.097이 바뀐2설정은 현재값 그대로 유지했고 에이전트 UI gesture는0이다. 일반 앱 실행 주체를 추측하거나 기존 설정을 복원하지 않는다. 이 수정의 Git push/스토어 업로드는0이며 기존 제출 archive를 보존했다. 스토어 마지막 확인은 아래18:29 기록이므로 배포 후속 작업 전 현재 상태를 새로 읽는다.

## 2026-10-08 18:29:17 KST 배포 확인 기록 — BOKKI CAM 1.0.3(18)

BRNALL1008 스토어/배포 완료. 현재 build **e2c37aae-6d88-4686-b6be-da7ce20bd4a5**, version1.0.3/build18 VALID, review **1dcd4968-91ba-49cd-9f55-62bade63ce92**, 2026-10-08T09:11:05.544Z 제출, version/review **WAITING_FOR_REVIEW**. 새작업전현재ASC상태를읽습니다. 숫자app6804921457·com.taption.shotguide·SKU/확장식별자·기존기기데이터는유지했습니다. HealthKit메모·연락처·AFTER_APPROVAL유지, 메모는현재18에맞게갱신했습니다. 승인/공개완료아닙니다.

ko/en-US사진12장도이전YYY CAM→BOKKI CAM교체완료. 원본UI/사진/기능설명/고지/순서보존·브랜드영역밖pixel동일, 다른8언어사진8장의ID/MD5보존. 전체10locale/20PNG COMPLETE/MD5/순서/OCR·이전브랜드0. 제목·설명/URL등10locale은이미새브랜드이며현재값/ID까지보존했습니다. Developer App ID4표시명·앱/확장CFBundleName·권한/배경안내6값·Photos/iCloud안내·photo/videoSoftware도BOKKI CAM에반영했습니다. 실제앱ID/모듈·기존저장파일/앨범/설정/큐ID는호환을위해그대로입니다.

기본Internal그룹표시명은이제 **BOKKI CAM Internal**, 기존그룹과동일ID **6a07ae25-4122-4f8d-b215-16874a39683b**입니다. 새그룹을만들지않습니다. 18추가/IN_BETA_TESTING·실제그룹18/17 “테스트 중”·테스터1명화면확인. 기존133build모두보존·현재134. 이전RELNAM1008의17브라우저노출pending은완료했습니다. 테스터화면설치보고는17이며18클라이언트설치나11/18실기기기능통과를뜻하지않습니다.

현재MACAUT1008/APRICO1008소스가새18에포함됩니다. 이전단락의“submitted17미포함”은당시상태입니다. 이두ID와BNM8C2R5D7의실물/브랜드UI·11수락/설정·기존큐차이원인대기는temp에유지합니다. 이번기기도구/데이터변경0·Gitcommit/push0·새simulator/runtime0·source262drift0. 워크트리변경분을보존합니다.

명령/결과 `docs/app-store/BRNALL1008/README.md`·commands.txt·verification.json·asset-manifest.json·screenshots/12PNG·실제ASC화면3JPG 및 `/private/tmp/SG2801-devlogs/BRNALL1008/`. archive BOKKI-CAM-1.0.3-18.xcarchive·export/ShotGuide.ipa 보존. 이미완료한upload/asset교체/그룹추가/심사mutation을재실행하지않습니다. 아래는이전작업당시기록입니다.

# 2026-10-08 16:03 KST 최신 — BOKKI CAM 1.0.3(17),8언어 현지화 후 심사 대기

LOC10C1008 완료. 영어권은사용자지시대로기존en-US공통이며새영어locale추가없음. 일본/중국본토/대만/홍콩/인도네시아/말레이시아/베트남/태국/인도/싱가포르10개국·지역 대상으로ja,zh-Hans,zh-Hant,id,ms,vi,th,hi 제목·부제·설명·키워드·promo와대표사진1장씩8장을추가했습니다. 전체10locale/사진20장. 신규사진원본UIpixel차이0·1242×2688 RGB·서버COMPLETE/MD5일치. 기존ko/en-US정보와사진12장은ID/순서/checksum까지보존했고기존사진의YYY CAM문구는남아있습니다. 앱UI번역/새binary배포는아닙니다.

대기submission e1367317-e1bf-477e-aa4f-d396dde63c38은심사전상태확인후회수/COMPLETE. 현재submission **4ce3e64e-f73e-4b0e-91fe-56f548b03cb0**,2026-10-08T07:03:30.818Z제출. 독립GET으로version/review **WAITING_FOR_REVIEW**,samebuild17/4b3ded30-7ff2-4701-9f4f-8f860983461a VALID. review메모/AFTER_APPROVAL/primaryen-US유지. 대상10지역판매설정true지만미출시이므로공개PASS가아닙니다. 가격/지역mutation0.

자료 `docs/app-store/LOC10C1008/README.md`·verification.json·commands.txt·metadata.json·screenshots/8PNG·readback-gallery.jpg와 `/private/tmp/SG2801-devlogs/LOC10C1008/`. 이미완료한metadata/screenshot/review mutation을재실행하지않습니다. 새작업시fresh심사상태/새label을사용합니다. 이번앱소스/기기/Git/TestFlight작업0. 이전MACAUT1008/APRICO1008개발소스는submitted17에미포함이며실기기차이/11수락대기는그대로입니다. 이전배포기록은당시상태입니다.

# 2026-10-08 최신 — BOKKI CAM 1.0.3(17), 심사 대기 중

사용자 요청 “APP이름 BOKKI CAM으로 변경해서 올려”에 따라 앱/확장 표시명과 권한·설정·지원 링크가 새 이름인 바이너리를 업로드했습니다. build`4b3ded30-7ff2-4701-9f4f-8f860983461a` VALID, ShotGuide Internal API IN_BETA_TESTING 및 테스터1명 연결 확인. 브라우저 로그인 만료로 그룹 빌드·테스터 화면 readback은 pending입니다. 새 로그인 후 화면만 검증하며 업로드/심사 mutation을 반복하지 않습니다.

기존16 심사를 취소하고 같은 출시1.0.3을build17로 교체, submission`e1367317-e1bf-477e-aa4f-d396dde63c38` WAITING_FOR_REVIEW. 스토어 한국어/영어 BOKKI CAM·새 bokkiyaw.com URL/지원 메일·AFTER_APPROVAL 유지. Apple 승인/공개 완료가 아닙니다. main HEAD64c653e 위의 이름/문서/마케팅 변경 및 build17은 아직 미커밋이며 commit/push하지 않았습니다. 원본/앨범/큐/기존 변경분을 보존했습니다.

명령·증거 `/private/tmp/SG2801-devlogs/RELNAM1008/` 및 `docs/app-store/RELNAM1008/release-verification.json`, test.md RELNAM1008. Release archive/export/upload PASS, 실제main/Controls/Lock Screen capture3bundle 새 이름/서명 PASS. 현재11 disconnected; 실기기 이름/설정 링크 UI 및 기존 Auto/광학 수락은 pending. 아래 이전 배포/검증 기록은 당시 상태입니다.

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


### MACAUT1008 — 2026-10-08 자동 접사·꽃 UI 제거
접사 수동 꽃 버튼 삭제·legacy Off 기본설정 키 읽기/쓰기 중단·모든 live 경로 SDK 기본 자동 설정을 구현했습니다. legacy Codable 필드는 profile/기존 큐 호환을 위해 유지합니다. signed build71.488초·아이폰18 SDK3센서/대상1 PASS·actual ready 8모드 UI/대상1 PASS. 원본 삭제0·원본 미디어 size/mtime 차이0·source505 drift0. Preferences3 raw 변화는 semantic동일, 큐3 raw 변화는 dictionary 순서/컨테이너 경로 재배치로 semantic동일, Video profile은 lens UW→Wide/zoom0.5→1/SW aperture true→false입니다. UI 종료13:57:21 후 새 앱 PID34594(실행 주체 미확인)와13:57:30 profile 갱신이 있어 사용자 직접 조작 여부 질문은 대기합니다. 현재 설정과 새 처리 산출물은 보존하고 무단 복원/삭제/새 PID 종료하지 않습니다. 사용자 명시 restart override로 검사했으며 idle 확인으로 보고하지 않습니다.11 disconnected·근원거리 실제 초점/handoff 미검증. 기존 배포1.0.3(17) archive/IPA/심사에는 이번 개발 변경이 포함되지 않으며 새 업로드하지 않았습니다. 세부 명령·실행·차이는 MACAUT1008/commands.txt·validation-result.json·preservation.json 및 test.md 해당 ID를 좁게 읽습니다.


### APRICO1008 — 2026-10-08 조리개 Auto 배지 제거
상단 iris 위 Auto 문자/사각 배지만 제거했습니다. 자동 조리개/f값 읽기/iris/접근성/popup/HW·SW 수동 배지 유지. 단일 View 표시 변경·다른 source504 SHA동일·signed build14.148초/codesign PASS·505 drift0·18 기존 UI 대상1 PASS(69.750초)/지원8모드 ready. Video/Photo PNG에서 Auto 배지 부재와 iris 유지 확인.11 disconnected·TestFlight 미반영.

보존 대조는 별도 미완료: 검사 종료14:28:07 후 새 앱 PID34823/profile mtime14:29:05에서 Video→dualCapture/HW only→SW+HW 등 실제 prefs12개 및 mode-settings가 바뀌었습니다. 기존 blocked MultiPhoto3·LUT 실패 Dual1 take의 큐/staging이 사라져 before JSON127→after122(121 SHA동일+mode-settings1 변경/누락JSON5)입니다. 이전 원본 Photos 저장 ID11개는 JSON에 있지만 live asset 존재는 재조회하지 않았습니다. 직접 설정 변경/처리 목록 삭제 여부 질문은 대기이며 현재 값/파일을 무단 복원·추가 삭제/새 PID 종료하지 않습니다. 이 UI 검사는 앱 launch/terminate·ready 검사·screenshot뿐이며 촬영/Photos 쓰기·삭제/처리 목록 삭제를 호출하지 않았습니다. 현재 차이를 보존 PASS·완료 정리로 단정하지 않습니다. source 반영과 데이터 차이 조사를 분리하며 새 실행 전 APRICO1008/preservation.json·test.md 해당 ID를 좁게 읽으세요. 명령/증거는 APRICO1008/commands.txt·validation-result.json·18-ui-r1.xcresult·ui-readback.json·aperture-button.patch.
