# 새 채팅 인계 프롬프트 — FINREV1003 / 2026-10-03

개발 문서 정리·다방면 리뷰·추가 리팩토링4개·main 커밋/push·TestFlight 1.0.2(12) 내부 배포를 마쳤습니다. 아래 코드 블록을 그대로 새 Codex 채팅에 보내면 남은 실기기 검증부터 이어갈 수 있습니다.

```text
/Users/u_mo_c/Documents/taption cam의 ShotGuide(YYY CAM) 작업을 이어받아 주세요. 한국어 존댓말로 답하며 AGENTS.md → docs/README.md → docs/development-status.md → docs/engineering-rules.md → docs/development-validation.md 순서로 필요한 부분만 읽으세요.

FINREV1003은 완료된 리뷰·문서·배포 작업입니다. 배포 소스 커밋은 a3b57253499aaddc3852cf70525c523c30747e57이고 최종 배포/인계 문서는 그 뒤 문서 커밋으로 main에 반영했습니다. 처음에는 git status --short --branch, git rev-parse HEAD, git rev-parse origin/main으로 현재 상태를 확인하고 /private/tmp/SG2801-devlogs/FINREV1003/final-git-readback.json과 대조하세요. 상태가 달라졌다면 사용자 변경을 보존하고 무엇이 달라졌는지 보고하세요. 배포를 다시 실행하지 마세요.

TestFlight 완료 상태: 앱6804921457/com.taption.shotguide/YYY CAM, 버전1.0.2(12), build ID64a0410a-a506-40aa-bc0d-2505baac4673. Apple processing VALID·IN_BETA_TESTING, ShotGuide Internal(6a07ae25-4122-4f8d-b215-16874a39683b) 그룹 API 관계·웹 최신 빌드 목록·테스터1명 접근 가능 화면을 확인했고 한국어/영어 안내도 저장/readback했습니다. 테스터 설치 기록은 아직1.0.2(11); 새12 TestFlight 다운로드가 확인된 것으로 보고하지 마세요. 같은 빌드 번호의 과거 버전이 있으므로 추후 ASC 변경은 업로드 Delivery UUID, preReleaseVersion, uploadedDate까지 함께 확인하세요.

Release archive: /private/tmp/SG2801-devlogs/FINREV1003/ShotGuide-1.0.2-12.xcarchive. IPA: 같은 root/export/ShotGuide.ipa. 앱·확장1.0.2(12), iPhone family[1], Watch 미포함, Apple HealthKit framework/API/권한/usage 부재, 배포 profile와 binary GPU entitlement=true, dSYM/binary UUID1208E0D5-E6F1-31B1-A2AF-208448EB81D6 일치. 정확한 실행·서명·API·화면 근거는 commands.txt, release-verification.json, testflight-api-readback.json, testflight-group-12.png 및 testflight-build-12.png입니다. 자료가 없으면 유효한 기록을 먼저 확인하고 광범위 재검색/재검증을 하지 마세요.

자동 검증은 호스트603PASS, 앱 simulator317PASS/7SKIP, simulator UI5PASS/1fixtureSKIP, iPhone11 native26PASS와 별도HDR1PASS(실패0)입니다. 큐 UI 제외는 사전 영상 fixture 변수 없음이며 다른 기능 통과로 대체하지 않습니다. Debug 개발 앱1.0.2(12)를11에 설치·버전 확인·테스트 인자 없이 일반 실행(PID1954)했습니다. native는 synthetic 미디어/queue/clock/haptics 검사이고 실촬영 품질 통과는 아닙니다. simulator QoS·native audio session 경고도 summary에 보존했습니다.18은 사용자가 현재 연결 어렵다고 답했으므로 반복 연결 요청이나 설치/기능 통과 주장을 하지 마세요.

추가 구조 변경4개: CameraOverlayCore의 TeleprompterRecordingCountdown(앱은 호환 alias), CameraCore의 RealtimeVideoPairingPolicy, CameraMediaProcessing의 CompositedVideoWriter, CreatorTeleprompterReader 좌우 줄 버튼 공통 함수. 기존 패키지 경계를 재사용했고 검증/아카이브389개 source/test/resource SHA가 일치합니다. docs/review-2026-10-03/multidimensional-review.md와 docs/camera-package-architecture.md를 참고하세요. DeviceHealthKit은 프로젝트의 CPU/메모리/발열 모듈이며 Apple HealthKit과 무관합니다.

기존 심사 제출1.0.2(11), ddbe7a1d-2908-455f-8bcd-626e7a56b4a8는 WAITING_FOR_REVIEW입니다. 이번 TestFlight 배포와 기존 심사를 구분하고 새 지시 없이 회수/빌드 변경/메시지 전송하지 마세요. 파노라마·공간 카메라·심박수/Apple HealthKit은 제거 상태를 유지하세요.

다음 작업은 temp.md의 열린 ID와 docs/review-2026-10-03/pending-validation.md에 남은 실제 기능 검증입니다. 필요한 항목만 요청ID로 읽고 가능한 준비·독립 검증부터 진행하세요.
1. Creator/PIP/HUD 실제 녹화→종료→자동 앨범 저장, 프롬프터5줄 중앙·글자 시간/공백 반속도·3/2/1 자동 시작·줄 이동·처음/끝 정지·가로·하단 키보드 숨김.
2. 멀티캠 실시간 후보와 fallback 빈도, queue progress/수동 시작/재시도/삭제/순서·작업 설명, original 보존, 최종 codec/raster/FPS/bitrate/HDR·오디오 동기·Photos. 지원 기기의 actual GPU task delivery와11 CPU, Home/lock·만료·재시작 복구를 분리 판정하세요. 사용자의 강제 종료 뒤 OS 실행 지속은 보장하지 말고 journal 재개 근거를 확인하세요.
3. 실제 모드 전환 화면/렌즈·인물 효과·마이크Aux·중앙 진입0.5초 단발, 이동 중 속도별 네온 지도/북쪽 고정/GPS 누락, HUD 편집 위치·좌우 정렬·PiP 크기가 저장본과 일치하는지 확인하세요. HW only 기본 및 SW+HW 명시 선택 규칙을 유지하세요.
촬영 버튼은 대표님이 조작하고 Codex는 설치·로그·저장본 판정을 담당합니다. 빌드/설치/업로드로 기능 통과를 대신하지 마세요. 전환 속도 기준은 MODBEN1002의11 Pro42방향×3회, 전체 중앙값892→836ms·MultiCamera→Creator1295→642ms입니다. 이번 구조 추출의 새 실기기 속도 개선률이나 모든 전환350/600ms 달성을 주장하지 마세요.

원본/Photos/대기 journal과 사용자 설정을 보존하세요. temp.md는 Git 제외 로컬 요청, test.md는 추적 검증 기록입니다. 새 요청은10자리 영숫자ID로 원인/해결/검증 기준을 적고 실제 완료된 ID만 닫으세요. 과거 기록은 docs/verification-history/through-2026-10-02.md에 보존되어 있습니다. 제거 기능과 대체된 접근 진동을 옛 기록만 보고 되살리지 마세요. 재사용 가능한 유효한 검증을 다시 실행하지 마세요.

필요한 수정만 진행하고 새 기능·UI·Git/배포는 사용자가 승인한 범위로 진행합니다. Xcode는 한 번에 하나, DerivedData는 /private/tmp/HZBLK92301-device-derived만 사용합니다. 오래된 standalone Swift 모듈 shadowing은 source 목록·explicit map·mtime/API로 확정한 뒤 해당 산출물만 보존 이동하세요. force push/reset/원본 삭제/비밀키나 개인정보 Git 기록은 금지합니다. 이 채팅은 ShotGuide 전용이며 TaptionPlan 작업은 하지 않습니다.
```
