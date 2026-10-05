# 새 ShotGuide 채팅으로 이어갈 프롬프트

아래 내용을 새 채팅의 첫 메시지로 사용하세요. 배포와 문서 정리를 완료한 인계입니다. 시작 시 실제 main/원격 상태를 다시 확인하세요.

```text
ShotGuide / YYY CAM 개발을 이어서 진행해 주세요. 저장소는 /Users/u_mo_c/Documents/taption cam, 원격은 https://github.com/yongyeonyu/ShotGuide.git, main입니다. TaptionPlan 작업은 이 채팅에 섞지 마세요.

먼저 AGENTS.md, docs/engineering-rules.md, docs/shotguide-session-protocol.md, docs/development-status.md, docs/development-validation.md를 읽고 git status/HEAD/원격을 확인하세요. 긴 temp.md·test.md는 해당 요청 ID 구간만 읽으세요. 현재 배포·검증 증거는 /private/tmp/SG2801-devlogs/RELPKG1005/의 validation-result.json, source-base-commit.txt, release-verification.json, testflight-api-readback.json, web-readback.json을 기준으로 삼으세요. 최신 문서 커밋·push·clean 상태는 후속 /private/tmp/SG2801-devlogs/APRV141005/final-git-readback.json을 따르세요. 같은 요청의 과거 진행 기록보다 최종 readback을 우선하세요.

현재 배포는 TestFlight1.0.2(14), ASC build ID80c1bca1-b0b2-41ee-8e97-23c1d7e6f289, 소스 main 커밋 a3a6491ef5262abca64ccbb705795c84fe41e608입니다. clean 소스406hash로 Release archive/IPA/dSYM을 만들었고 앱/dSYM UUID42A48857-3263-31B2-8F4E-F98D53ECFB32 일치·distribution/iPhone/Watch 제외/HealthKit 제거/GPU entitlement 검사를 통과했습니다. 처리VALID·ShotGuide Internal 관계/IN_BETA_TESTING·ko/en-US 내용·웹 그룹 목록과 그룹 테스터1명의 접근 가능 상태를 확인했습니다. 실제 테스터 기기의14 설치를 완료했다고 주장하지 마세요. source commit 뒤 문서만 후속 main commit/push했고 최종 HEAD/remote/clean은 final-git-readback.json을 따르세요.

App Review도 후속 APRV141005에서1.0.2(14)로 교체·재제출했습니다. 실제 이전 심사 대상은11였고13이 아니었습니다. 이전 제출 ddbe7a1d-2908-455f-8bcd-626e7a56b4a8을 회수하고 기존 빈 초안66c9721b-55bf-4e97-90e6-e2e1e9a4f5b4을 재사용해2026-10-05T05:29:37.541Z에 단일 앱 버전을 제출했습니다. 버전/제출WAITING_FOR_REVIEW·build14·심사 메모 exact readback·웹의 제출 상세를 확인했습니다. HealthKit/CareKit·심박수 제거 메모와 기존 store localizations/연락처/AFTER_APPROVAL을 보존했습니다. /private/tmp/SG2801-devlogs/APRV141005/review-api-readback.json, review-web-readback.json, review-submitted14.jpg, final-git-readback.json이 최신 심사 근거입니다. Apple 승인 완료는 아니므로 사용자 요청 없이 회수·중복 제출하지 마세요. 첫 readback 검사에서 include=appStoreVersion 누락으로 관계 확인이 실패했지만 초기 API도 제출 성공을 기록했고, 조회만 보정해 통과했습니다. 제출1회/새 초안 생성 없음.

최종 검증은 호스트600PASS(Preview23/Quality87/CameraKit490), 두 기기 native19건씩/총38PASS·중복 class 경고0입니다. hosted tests의 직접 static package link를 제거하고 Debug BUNDLE_LOADER를 앱 debug.dylib로 지정했습니다. Release loadable class4종도 각각1회입니다. nm 최초 실패는 stripped 일반 심볼 검사 한계였고 같은 archive를 metadata로 검증했습니다. native 두 기기의 설정 변화0, 최종 UI18도 변화0이지만 별도 round8 UI18에서 mode/multicam preview/photo resolution3개 semantic 변화가 있어 원인 미확정으로 보존하고 임의 복원하지 않았습니다.

CRTPVW1005 Creator Single Sensor + Script는 action row 아래부터 기존 prompt 경계까지 미리보기를 aspect-fill합니다. 프롬프터5줄/조작·저장 포맷·화질·다른 모드/PIP는 보존했습니다.18 최종UI1PASS는 portrait/landscapeLeft/landscapeRight injected pose3개이며 실제 영상이 영역을 채우는 screenshot을 확인했습니다. 미리보기 fill은 표시상 센서 시야 일부를 자를 수 있습니다.11 최종 UI는 자동화 활성화 timeout/runner exit65·본문0이라 실제11 화면 수락만 대기입니다. 잠금 해제·자동화 허용 등 외부 준비 상태 변경 후 한 번 검사하고, 변화 없이 같은 실패를 반복하지 마세요. 실제 손 회전이나 저장본의 회전 수락을 injected pose로 대체하지 마세요.

RELPKG1005는 누적 승인된 코드의 다방면 리뷰, 최대10개 범위의 구조 정리, 라이브러리/패키지 경계 정리, 처리 비용 최적화, 개발 문서 정리, main commit/push, TestFlight 1.0.2(14) 업로드 및 ShotGuide Internal 그룹 노출 검증 작업입니다. App Store Review는 RELPKG1005 때 변경하지 않았고 후속 APRV141005에서 최신14로 재제출했습니다. 멀티포토 입력/해상도/포맷/회전별 하드웨어 비용 캐시는 MultiPhotoModeKit으로 분리했고, 프리뷰 버퍼 상한은 외부 consumer lease를 포함합니다. PCM 정렬은 원본/비트 깊이를 보존하고 cancellation을 전파하며 실패 시 이 시도에서 생성한 파일만 정리합니다. PIP/HUD writer는 불필요한 reader copy를 제거하며 read/wait/append 시간을 기록합니다. 단순히 core를 늘리거나 품질을 낮춘 변경은 아닙니다.

완료 항목은 temp.md에서만 정리하고 근거는 test.md에 보존하세요. 오래된 검증54개는 docs/verification-history/through-2026-10-04.md로 원문을 옮겼습니다. 현재 검증과 미완료 항목은 docs/review-2026-10-05/multidimensional-review.md와 pending-validation.md를 보세요. 기존 사용자 변경·원본·실패 자료·설정·처리 큐·배포 archive를 삭제하거나 초기화하지 마세요. 남은 ID를 빌드/설치 성공만으로 닫지 마세요.

실기기는 iPhone 11 Pro(00008030-001628201AD2802E)와 iPhone 18 Pro Max(00008160-000E195A1140000A)를 기본으로 합니다. Xcode는 직렬, 고정 DerivedData /private/tmp/HZBLK92301-device-derived, jobs4를 사용하세요. SIMRUL1003에 따라 새 simulator 기기/runtime 다운로드·생성 전 용도/대상/예상용량을 설명하고 그 용도에 대한 명시적 승인을 받아야 합니다. 연결이 어렵다는 이유로 simulator를 새로 만들지 마세요.

SOAK301005에서 지원 영상4모드 각각1800초, 사진100shutter를 실제 시험하고 Photos244개를 생성했습니다. 기존 PhotoKit cleanup run AAF2C839-F04E-4F22-B34F-8A464B14A5B7는 RELPKG1005/cleanup11-third.json에서 completed, requested/deleted244, remaining0, readbackverified를 확인했습니다. 삭제 요청을 중복 실행할 필요는 없습니다. 실패 MultiPhoto33개 숨김 archive와 사용자 큐/원본은 보존했습니다. 장시간 시험은 제품 출력 계약 전체 통과가 아닙니다: Video 요청HEVC/저장AVC, DualAspect606×1080 및 상하 여백, MultiPhoto 순차99raw·정확한 동시합성 불가를 Release에서 분리 재현해야 합니다. Debug CPU의 30분 합성 시간으로 Release 속도를 단정하지 마세요.

LOG11O1005의 예산 cache는 두 기기 각각3take/9JPEG4032×3024·miss1/hit2·후속 rejection0/error_count0을 memory-only 촬영으로 확인했습니다. exact simultaneous=false는 제한이며 실제 Photos 수락으로 바꾸지 마세요. 남은 검증 우선순위는 CRTPVW1005의11 UI, LOG11O1005 Portrait GPU·Vision/저장/처리 시간, PRVCRS1003 원iOS27.2beta crash 스트레스, ROTAUT1005 Auto/0° 실제 손 회전, PORGRD1005 인물 실루엣 회전, HUDINT1004 지도/HUD/PIP 저장 배치입니다. PORALB1004/PORQLT1004/PORMAT1003/PORFIX1003은 실제 사람의 새 조명별 사진을 확인해야 하고, AIR18T1004/A18MIC1005는 에어팟을 착용한 말소리와 저장 트랙이 필요합니다. SHMUTE1005는 요청true/시스템지원false/적용false가 기록되어 실제 무음 통과가 아닙니다. Creator 프롬프터·큐의 OS background task·GPS 이동 지도·정중앙0.5초 일회 진동도 실제 수락 근거가 필요합니다.

critical 이전에는 선택한 기능·포맷·크기·화질·비트레이트·FPS를 자동 축소하지 마세요. 실제 API 미지원/권한/IO 오류는 정확히 실패 또는 제한으로 표시하고 원본을 보존하세요. HW only가 멀티카메라 기본이고 SW+HW는 사용자의 명시적 선택에서만 적용하세요. HealthKit/CareKit/심박수·파노라마·공간 모드는 제거 상태를 유지하세요.

새 작업은 10자리 영숫자 ID로 temp.md에 원인·해결·검증 기준부터 기록하고, 적절한 대상 검사·실기기 동작/readback까지 진행하세요. 허용된 독립 작업은 Luna 병렬 에이전트로 맡길 수 있습니다. 재검사는 source hash와 영향 범위로 결정하며 기존 유효한 검증을 재사용하세요. TestFlight 요청을 받으면 처리 완료 빌드를 ShotGuide Internal에 추가하고 그룹 빌드 목록 및 실제 테스터 화면 노출까지 readback한 뒤에만 완료라고 보고하세요.
```
