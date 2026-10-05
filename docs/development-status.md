# ShotGuide 개발 상태 — 2026-10-05

RELPKG1005의 리뷰·패키지 정리·비용 개선·문서 갱신과 TestFlight 1.0.2(14) 배포를 완료했습니다. 배포 소스는 main 커밋 a3a6491ef5262abca64ccbb705795c84fe41e608이며, App Store Connect 빌드 ID는80c1bca1-b0b2-41ee-8e97-23c1d7e6f289입니다. 처리 상태VALID, ShotGuide Internal 그룹의 IN_BETA_TESTING, 그룹 빌드 목록과 그룹 테스터1명의 접근 가능 표시를 API·웹 양쪽에서 확인했습니다. 테스터의 기기 설치 완료를 뜻하지는 않습니다. 최종 문서 커밋·push·clean 근거는 /private/tmp/SG2801-devlogs/RELPKG1005/final-git-readback.json에 기록합니다.

이후 APRV141005 요청으로 App Review도1.0.2(14)로 교체해 재제출했습니다. 실제 이전 심사 build11의 제출을 회수하고, 기존 빈 초안을 재사용해2026-10-05 14:29:37KST에 단일 앱 버전을 제출했습니다. 제출 ID66c9721b-55bf-4e97-90e6-e2e1e9a4f5b4, 버전/제출 상태WAITING_FOR_REVIEW를 API·웹에서 확인했습니다. HealthKit/CareKit·심박수 제거와 이번 변경이 심사 메모에 반영됐습니다. 기존 스토어 정보·심사 연락처·승인 후 자동 출시 옵션을 보존했습니다. 현재 심사 대기이며 Apple 승인 상태가 아닙니다. 근거는 /private/tmp/SG2801-devlogs/APRV141005/의 review-api-readback.json·review-web-readback.json·review-submitted14.jpg이며, 후속 문서 커밋·push·clean 상태는 같은 폴더의 final-git-readback.json을 따릅니다.

## 구현과 검토

MultiPhoto 순수 예산 정책을 기존 패키지로 분리했습니다. 정확한 graph key/FIFO16 cache로 동일 hardware-cost 실패를 되풀이하지 않습니다. consumer lease를 포함한 Preview bounded pool, reader copy 제거, PCM 청크 버퍼 재사용·취소 전달·실패 임시 파일 정리, HUD/인물 guide geometry와 셔터 지원 설정을 공유합니다. 새 외부 라이브러리·시뮬레이터를 추가하지 않았습니다. noncritical에서 기능·포맷·크기·FPS·HDR·화질·비트레이트는 유지합니다.

캡처/프리뷰·미디어/오디오·패키지·문서의 독립 리뷰와 수정은 [현재 리뷰](review-2026-10-05/multidimensional-review.md)에 기록했습니다. 원문 리뷰·오탐·실패·재검증을 artifact에 보존합니다. 이전 CameraPreview SIGABRT, Portrait 조명/마스크, AirPods·WAV 종료 정렬·PIP/Auto 회전·HUD 위치/페이드·critical 자원 정책의 승인 WIP도 이번 소스에 포함합니다.

## 검증과 제한

호스트600PASS(Preview23,Quality87,ShotGuideCameraKit490), 패키지 경계7manifest/cycle0/금지import0, 최종 앱의 두 기기 native19건씩/총38PASS·중복 class 경고0을 확인했습니다. round9 TEST BUILD SUCCEEDED22.239초이며 round8과 앱 executable SHA가 같습니다(UI harness만 변경). 최초18 `session_not_running` 실패와 이후 실제 rotation90→0 cache miss, 링크 실패는 artifact에 보존했습니다. 최종 explicit90 fixture에서 두 기기 각각3take/9JPEG4032×3024·cache miss1/hit2·추가budget rejection0을 확인했으며 memory-only 검사이므로 Photos 품질 수락은 아닙니다.

CRTPVW1005 Creator single preview는 action row 바로 아래부터 기존 prompt 경계까지 채웁니다. source-fit guide는 fill 화면에서 부정확하므로 해당 표시만 제외하고 포커스 converter·저장 포맷/화질은 보존했습니다.18 최종UI1PASS/3injected pose 및 실제 화면을 확인했습니다.11 UI 최종 재시도는 자동화 모드 활성화 timeout으로 runner exit65/본문0이며, 제품 기능 실패나 통과로 처리하지 않았습니다. injected pose를 실제 손 회전 수락으로 쓰지 않습니다. native 설정은11/18 차이0, 최종18 UI도 차이0입니다. 별도 round8 UI의18 설정3개 semantic 변화는 원인 미확정이고 최신 값을 임의 복원하지 않았습니다.

아이폰11 SOAK301005는 네 영상 모드 각각1800초 녹화/합성과100회 실제 사진 촬영을 완료했으나 모든 제품 계약을 통과한 시험은 아닙니다. Video 요청HEVC/저장AVC, DualAspect606×1080/상하 여백, MultiPhoto 순차99raw·정확한 동시합성 불가를 대기로 유지합니다. 생성한244개 시험Photos의 기존 삭제는 최신 readback에서 completed 및 requested/deleted244·remaining0·readbackverified로 완료를 확인했습니다. 사용자 큐·실패 원본/archive는 보존합니다. 삭제 차단은 해제됐으며 제품 계약의 남은 검증은 유지합니다.

인물 조명별 실제 새Photos 품질, 두 기기의 실제 손 회전·UI,18 beta preview 스트레스, AirPods 착용 녹음·route와 실제 무음 지원/청취는 별도 대기입니다. 아이폰18의 무음 지원false는 실제 무음 성공이 아닙니다. 전체 성능 개선률과 Release30분 인코딩 시간은 새 측정 전 주장하지 않습니다. [남은 검사](review-2026-10-05/pending-validation.md)를 따릅니다.

## 배포와 기록

main의 clean 소스로 Release archive(113.010초)·IPA(20,560,439bytes)·dSYM을 만들고 업로드했습니다. 앱과 두 확장1.0.2(14), iPhone family·Watch 제외·distribution 서명, HealthKit/CareKit API/문구/usage/entitlement 제거 및 앱의 GPU entitlement와 profile 일치를 검사했습니다. 앱/dSYM UUID는42A48857-3263-31B2-8F4E-F98D53ECFB32로 일치합니다. 이전 중복 class4종은 Release의 loadable Objective-C metadata에서도 각각1회만 포함됩니다. 처음 nm 검사는 stripped 일반 심볼 때문에0으로 실패했으며 같은 archive를 metadata 기준으로 확인한 근거를 보존합니다.

업로드 Delivery UUID와 ASC build ID가 일치하며 처리VALID·내부 그룹 추가·한국어/영어 테스트 내용 readback·웹 그룹의 테스트 중 표시·해당 그룹 테스터의 접근 가능 상태까지 완료했습니다. release-verification.json, archive-runtime-ownership.json, testflight-api-readback.json, web-readback.json 및 testflight-internal14.jpg가 근거입니다. RELPKG1005 단계에서는 App Review를 변경하지 않았고, 후속 APRV141005에서 위와 같이14로 재제출했습니다. 문서만 후속 커밋하므로 앱 소스406개의 archive hash 검증을 재사용합니다.

test.md는2026-10-05 이후 근거만 유지하고 이전54개 섹션을 [2026-10-04까지 이력](verification-history/through-2026-10-04.md)에 원문 보관했습니다. 미완료 temp ID는 통과 근거 없이 삭제하지 않습니다. 과거 review/제안/스토어 자료는 실행 당시 기록입니다. [문서 목록](README.md), [새 채팅 프롬프트](chatgpt-handoff-prompt.md)를 이용하세요.
