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
