# BOKKI CAM 새 채팅 인계 — 2026-10-15

아래 상태를 확인하고 사용자가 요청하는 다음 ShotGuide 작업을 이어가 주세요. 완료된 업로드·심사 제출·촬영 스크립트를 다시 실행하지 마세요.

## 프로젝트와 우선 원칙

- 저장소: `/Users/u_mo_c/Documents/taption cam`, 앱 BOKKI CAM, bundle `com.taption.shotguide`, App Store ID `6804921457`.
- 먼저 `AGENTS.md`, `docs/engineering-rules.md`, `docs/shotguide-session-protocol.md`를 읽으세요. 명령은 `docs/development-validation.md`, 열린 요청은 `temp.md`, 결과는 `test.md`에서 해당 ID 부분만 찾으세요.
- 목표는 iPhone 11 Pro에서 가볍고 부드러운 실행, 즉각적인 촬영 버튼 반응과 안정적인 저장입니다. 사용자 설정·기존 앨범·처리 큐·원본을 보존하세요. 다른 프로젝트/TaptionPlan은 건드리지 마세요.
- 새 작업에는 영숫자 10자리 ID와 원인·해결·검증 기준을 temp.md에 먼저 남기고 완료 근거는 test.md에 기록하세요. 완료되지 않은 수락 조건은 삭제하지 마세요.
- 커밋·푸시·배포는 새 사용자 요청에 따르세요. 이번 정리와 Creator/EIS 수정은 TFREL1015D의 main commit6468ba9에 반영됐습니다.

## 최신 추가 작업 — CRTFX1015A Creator 진입 오류

- 사용자 신고 최신 로그는 iPhone18/iOS27.2/1.0.3(26), 19:51:18 iCloud export입니다. Photo→Creator 싱글 UltraWide4K60 전환6회 모두 준비완료 후26~39ms에 AVFoundation -11800/AudioUnit -10868로 Photo 복구됐습니다.
- Creator 수정7파일: 오디오 토폴로지 변경은 기존 세션 정지 후 구성/재시작, audio data output은 deferred start에서 제외, 복구 로그에 원래 NSError 보존. Creator 버튼/프롬프터/렌즈·FPS·녹음 설정을 임의 축소하지 않았습니다.
- 호스트4PASS. 아이폰11 광각·초광각 각Photo↔Creator3회/정지12회/실제음성/녹화2개 native1PASS/0FAIL. 전체ffmpeg decode0오류, HEVC2160×2880 crop/60fps+AAC48kHz mono. 기존 설정·파일보존, Photos검사/UI터치검사와 구분합니다.
- 후속: 사용자가 아이폰18을 연결하고 작업 없음/검사를 승인했습니다. EISON1015A에서 iOS27.2 실제 Photo↔Creator 광각·초광각 각3회, 오디오 수신·저장2건 및 EIS readback 통과. 기존 -11800/-10868 재현 없음. 상단 UI는 iOS automation mode 초기화timeout으로본문0·대기이며 Creator 메뉴 직접 터치 수락과 구분합니다.
- 일반수정본은 archive/서명완료. 설치는 다른프로젝트의 활성공용잠금600초대기 후 설치전종료하여 현재11은일반25복원상태입니다. 대기중설치프로세스는없습니다. 잠금해제후새label/현재상태·보존검사로이어가세요. 최종 상태는 test.md CRTFX1015A와 `/private/tmp/SG2801-devlogs/CRTFX1015A/`의 normal-release-r1-result.json/iphone11-r1/11-fixed-normal-r1-result.json에서 확인하세요. 이 작업은 아직 커밋·푸시·TestFlight업로드하지 않았습니다. 심사중26은 이 수정 전 소스입니다.
- 증거: 같은 artifact폴더 log-findings.json/review.md/native-review.json/saved-movie-verification.json/iphone11-r1/11-native-r1.xcresult/commands.txt. 재시작·설치는 상태 확인 및 설정/기존파일 보존 검사를 통과한 경우에만 진행하세요.

## Git 및 이번 정리

- 정리 시작 HEAD: `2b43a2bb0587f871c3bc958581bd1417fd2a33e7`, main과 origin/main 동기화 상태였습니다. 앱 소스·26번 준비 커밋은 `80a80509a5514bbf5988eb9fe8d9770e56def502`입니다.
- 정리 전부터 test.md에 REV261015A 심사 재제출 증거가 미커밋 상태였고 이를 보존했습니다. 현재 워크트리에는 비코드 파일 삭제, 이 인계 문서 및 문서 갱신이 남아 있습니다. 시작 시 git status를 다시 확인하세요.
- CLNNC1015A: 과거 루트 계획/인계, docs/app-store·marketing의 홍보 자료, 옛 인계·제안, 프로젝트 내부 build/패키지 .build/Python cache/Xcode 사용자 캐시 202파일(103,528,637바이트)을 삭제했습니다. 소스·리소스·빌드 설정 624파일 SHA 동일입니다.
- 코드 리뷰·미완료 검증 원문, temp.md/test.md, 개발 규칙과 명령은 유지했습니다. `.git`, 별도 저장소 `yyy-cam-support`, 공유 DerivedData, 실기기 자료, 배포 archive/IPA/dSYM은 삭제하지 않았습니다.
- 삭제된 과거 경로가 test.md 등에 나오면 실행 당시 역사적 참조입니다. 필요 시 `git show 2b43a2b:<상대경로>`로 읽고, 현재 파일로 일괄 복원하지 마세요.
- 정리 증거: `/private/tmp/SG2801-devlogs/CLNNC1015A/{cleanup.py,deletion-manifest.json,source-before.json,verification.json,commands.txt}`.
- DOCS1024A(2026-10-24): 위에서 보존했던 별도 저장소 `yyy-cam-support`는 사용자 요청으로 정리했습니다. 지원 FAQ·개인정보처리방침 문안은 `docs/app-support-privacy.md`로 통합했고, 폴더는 휴지통으로 이동한 뒤 휴지통이 비워져 원본은 복구 불가입니다(문서가 유일한 문안 사본, 사이트 아이콘 PNG도 소실). NAMEFIX1024A로 문안의 옛 이름 YYY CAM은 앱 이름 BOKKI CAM으로 치환했고, POLICY1024A로 방침의 심박수·건강 정보 항목을 삭제했습니다(앱에 HealthKit·심박 코드 없음, 시행일 2026-09-27 유지). MAILFIX1024A로 문의 메일 주소를 `support@bokkiyaw.com`으로 교체했습니다. 배포용 정적 사이트는 아직 재생성하지 않았고, 기존 운영 사이트를 이 문안 기준으로 갱신해야 합니다.

## 최신 배포와 심사 — 아래는 마지막 확인 시점의 결과

- 최신 업로드: **1.0.3(26)**, Apple VALID, build ID `663b1d96-fcad-41b1-97d5-105c39006b5c`.
- TFREL1015C: BOKKI CAM Internal 그룹(ID `6a07ae25-4122-4f8d-b215-16874a39683b`)에 추가 완료. 실제 웹에서 26번 ‘테스트 중’, 142빌드·1테스터 노출 확인했습니다. 테스터 설치 표시는 당시25였으며26 실기기 설치를 뜻하지 않습니다.
- REV261015A: 기존 1.0.3(21) 심사를 취소하고26으로 교체해 **2026-10-15 19:32 KST 재제출**, API와 웹에서 **WAITING_FOR_REVIEW / 심사 대기 중** 확인했습니다. 이후 상태는 다시 조회해야 합니다.
- 새 심사 제출 ID `2a6bcaaa-b3e8-4b77-be86-9cbfec3a8213`, 버전 ID `1b13ffbd-7e29-4a09-a338-6057e63c680b`.
- 심사 URL: https://appstoreconnect.apple.com/apps/6804921457/distribution/reviewsubmissions/details/2a6bcaaa-b3e8-4b77-be86-9cbfec3a8213
- 승인 후 자동 출시(AFTER_APPROVAL) 유지. 10개 locale 메타데이터·스크린샷·심사 연락처 보존. HealthKit/CareKit 제거 안내 유지.
- API 제출항목 POST가 두 차례 timeout이었으나 매번 GET으로 항목0 확인 후 동일 초안을 웹으로 제출했습니다. 최종 항목1개이며 재실행할 필요 없습니다.
- 배포 근거: `/private/tmp/SG2801-devlogs/TFREL1015C/`의 commands.txt, api-commands.jsonl, final-readback.json, archive-verification.json, `BOKKI-CAM-1.0.3-26.xcarchive`, `export/BOKKI CAM.ipa`.
- 심사 근거: `/private/tmp/SG2801-devlogs/REV261015A/`의 verification.json, review-web-final.json, version-web-final.json, build-web-final.json, review-submitted.jpg, commands.txt, api-commands.jsonl.
- API 인증은 기존 환경/키를 이용하되 값과 개인정보는 출력하거나 문서에 기록하지 마세요. 배포 스크립트는 참조용이며 완료된 mutation을 재실행하지 마세요.

## 최근 코드 수정과 확인된 결과

- MCTIM1015A: 멀티카메라 High 보정 3초 녹화가 약2.05초로 저장되던 원인은 지연된 첫 오디오가 공통 시작점을 약1초 뒤로 밀어 앞 영상이 버려지는 것이었습니다.
- `ShotGuideCameraKit/Sources/MultiCameraRuntime/DualCaptureRecordingCoordinator.swift`: 시작 epoch 후보에서 오디오를 제외하고 보존한 전후면 영상과 요청 시작을 사용합니다. 오디오 PTS/offset은 유지하며 앞당기지 않습니다.
- 회귀: `EnhancedMicrophoneRecorderTests/testMCTIM1015ALateAudioDoesNotTrimStabilizedVideoHead`.
- iPhone11 native 실제 녹화 검사: FHD30 HEVC/High active3, 양쪽 영상 **3.066667초**, 2 tests/0 failure, 두 MOV 전체 ffmpeg 디코딩 오류0. 설정·기존 파일 보존, 일반 수정본25 설치 확인. Photos/UI/물리 손떨림 품질의 전체 수락은 별개입니다.
- 근거: `/private/tmp/SG2801-devlogs/MCTIM1015A/`의 before-timeline-evidence.json, iphone11-r1/11-native-r1.xcresult, native-attachments, saved-movie-decode.json, normal-release-r2-result.json, commands.txt.
- 현재 기능 정책: 손 모양 아이콘은 지원되는 하드웨어 EIS On/Off. 소프트웨어 자이로 보정은 비활성. Omni 노이즈 감소는 비활성이고 시간 정렬 마이크 믹스만 활성. 멀티카메라 HW only 기본을 유지하세요.

## 남은 작업과 검증 제한

1. **iPhone11 UI 자동화 차단 해소 후 UI 검사**: Device Hub로 설정→개발자에서 ‘UI 자동화 활성화’가 Off인 것을 18:49에 확인했습니다. 초기화60초 timeout으로 UI 테스트 본문은 실행되지 않았습니다. 사용자 활성화/기기 승인 답변은 아직 없었습니다. 상태 변화 없이 같은 실패를 반복하지 마세요.
2. 대기 UI 범위: 앨범 grid/info/selection, 줌 텍스트·미리보기 겹침/테두리, 마이크 위젯 크기 단계, PIP/HUD 회전·경계·메뉴, Photo→Video 전환, Photo/Portrait/Creator 조리개 슬라이더와 Auto 편집성.
3. iPhone18은 마지막 검증 때 연결 불가였습니다.26 설치와 지원 기능 검사 미완료입니다. 실제 연결 상태를 먼저 확인하세요.
4. 실제 회전·근거리/원거리 초점·흔들림 품질·마이크 목소리/주변 소음 비교는 사용자 물리 조작이 필요합니다. 마지막 선택은 ‘자동 검사만’이었습니다. 호스트/native 성공으로 이 항목을 통과 처리하지 마세요.
5. ALLPD1015B 및 기존 temp.md의 Photos/처리 큐/장시간 성능 등 미완료 기준은 유지되어 있습니다. 완료 하위단계는 `docs/verification-history/2026-10-15-completed-substeps.md`, 열린 요청 탐색은 같은 폴더의 `2026-10-15-pending-execution-index.md`를 이용하되 최신 temp/test를 우선하세요. 모든 과거 작업이 완료된 상태는 아닙니다.

## 실기기 및 실행 주의

- iPhone11 Pro: UDID `00008030-001628201AD2802E`, CoreDevice `4534A5BC-2465-5C55-8564-31AFE28ECB53`.
- iPhone18 Pro Max: UDID `00008160-000E195A1140000A`.
- 카메라 검사는 Device Hub를 사용하세요. iPhone 미러링으로 화면을 잠그면 카메라 사용이 막혔던 이력이 있습니다.
- 재시작/설치 직전 현재 작업 유무를 확인하고 설정·모드·기존 큐/파일을 보존하세요. 이전 ‘작업 없음’을 새 촬영 중단 허가로 무기한 해석하지 마세요.
- DerivedData는 `/private/tmp/HZBLK92301-device-derived` 재사용, 기존 빌드·`/tmp/.taption-build.lock` 소유자를 확인하고 빌드를 중복 실행하지 마세요.
- 시뮬레이터 생성/runtime 설치는 용도·용량 설명 후 명시적 승인이 필요합니다. 별도 프로젝트 빌드·기기·자료는 정리하지 마세요.
- 이번 정리에서는 빌드/설치/기기 조작/심사 변경을 하지 않았습니다. 삭제와 인계 문서만 검증했습니다.

## EISON1015A 후속 변경 (2026-10-15)
- 사용자 요청: EIS 항상 On, 상단 손 메뉴 제거·남은 아이콘 균등 정렬, Action 알고리즘 주석 보존.
- effectiveVideoStabilizationChoice는 `.auto` 고정이며 저장된 기존 Off/강도 필드는 보존. Action enhanced 선택은 주석 처리하고 automatic으로 연결. 기존 gyro shake 비활성, Horizon Lock의 하드웨어 중복 보정 방지 예외 유지.
- 실제 구현: CameraFeatureModels.swift, CameraControlsView.swift, VideoModes/VideoStabilizationPolicy.swift. 호스트24개 PASS. 정상 Release archive·검증 앱 build-for-testing PASS. 제품 소스 동일, 정상 archive 후 변경은 테스트2파일뿐.
- 사용자 아이폰18 연결·작업 없음 확인 후 Creator 전환/EIS 실제 readback 검사 진행. 정확한 최종 결과는 test.md의 EISON1015A 및 `/private/tmp/SG2801-devlogs/EISON1015A/iphone18-r1/` 참조. 커밋·push·TestFlight 변경 없음.

- EISON1015A 최종: 아이폰18에 일반 수정앱 설치 완료. native2PASS·호스트24PASS·저장MOV2개전체decode0오류. 상단 UI는 automation mode 초기화timeout으로 미실행. 설정/기존Support/tmp보존. 시험MOV2개는 새로생성해보존. 검증 도구 백그라운드 실행 없음. temp ID는 UI/11수락 대기로 유지. 상세 실행명령·증거는 test.md와 EISON1015A/verification.json 참조.

## TFREL1015D — TestFlight27 배포 완료
- 사용자 요청에 따라 현재 수정·승인정리·인계문서를 main commit/push하고 build27 업로드 진행. 원격최신26 VALID 확인. 최종결과는 test.md TFREL1015D 및 /private/tmp/SG2801-devlogs/TFREL1015D/ 참조. 기존 실기기/UI 미완료는 temp.md에 유지.

- TFREL1015D 완료:1.0.3(27) VALID·내부그룹143빌드/테스터1명 및 실제 웹27Testing/테스터 화면확인. source main6468ba9·배포후문서추가커밋. 심사선택26유지. 앞선 미커밋/업로드진행 기록은 당시 이력이며 현재배포상태는 이 항목을 우선합니다. 실제소스/배포서명/Apple/API/웹/최종Git 증거는 /private/tmp/SG2801-devlogs/TFREL1015D/ 참조.
