# ShotGuide 현재 상태 — 2026-10-06 / RELAPP1006

YYY CAM **1.0.2(15)**를 TestFlight에 업로드했고 **ShotGuide Internal** 그룹의 빌드 목록과 테스터 접근 화면까지 확인했습니다. App Store 심사도 이전 빌드14에서15로 교체하고 다시 제출했습니다. 실제 상태는 **WAITING_FOR_REVIEW**, 제출 ID는 `ced77b76-53b7-47e2-bb91-d71d5290ba79`입니다. Apple 승인 완료를 뜻하지 않습니다.

아이폰11 Pro는15 설치·일반 실행을 확인했습니다. 아이폰18 Pro Max는 사용자의 현재 연결 불가 답변에 따라 설치 대기입니다. 두 기기의 모든 기능 수락을 완료로 표시하지 않습니다.

## Git 및 배포 근거

누적 사용자 변경을 보존해 main에 커밋·푸시했고 clean 소스로 배포했습니다. 앱 소스 기준 커밋은 `c2278d71fed86e55cae016f2d27b5975a9c85714`이며 이후 문서만 갱신합니다. 최종 원격 동기화·clean 여부는 `/private/tmp/SG2801-devlogs/RELAPP1006/main-final-readback.json`을 따릅니다. 앱/두 확장1.0.2(15), iPhone family·distribution 서명·Watch 미포함·HealthKit/CareKit API/연결/usage/entitlement 제거를 확인했습니다. 앱의 continued-processing GPU entitlement와 서명 profile도 일치합니다. dSYM UUID는 `16C7BBCC-5426-36E4-B1B0-DBF78F63C641`입니다.

artifact는 `/private/tmp/SG2801-devlogs/RELAPP1006/`입니다. release-verification.json·archive-runtime-ownership.json·ipa-health-check.json·testflight-api-readback.json·web-readback.json·review-api-readback.json·install11-readback.json과 commands.txt/api-commands.jsonl에 검증과 실행 근거를 남겼습니다. 기존 스토어 설명·언어별 정보·심사 연락처·출시 방식은 보존하고 테스트 내용과 심사 메모를 갱신했습니다.

## 구현 및 검증

이번 빌드에는 앞선 로컬 수정의 듀얼 PIP/HUD 저장·하드웨어 인코딩·미리보기 전달, Creator 프롬프터 배치/디밍과 저장, MultiPhoto 제출 시차, 고해상도 사진 metadata/저장, 지도 방향 버튼, 조리개 정밀 조절·iris, 마이크/플로팅/상단 간격, 로컬 앨범 준비 상태, 사진 QR 인식·링크 열기를 포함합니다. HealthKit와 심박수는 제거한 상태를 유지합니다. panorama/spatial 모드는 사용하지 않습니다.

배포 전 호스트 **690 PASS/0FAIL**(Contracts47·Quality91·CameraKit552), 구조 수정 후 CameraKit552 재통과 및 패키지 경계/diff 검사를 확인했습니다. 액션 미리보기 출력을 세션 그래프 담당 SingleCameraModeRuntime으로 옮겼고 안정화 적용은 기존 VideoModeRuntime에 위임합니다. 기존 모듈만 활용하며 외부 의존성/새 package/product/시뮬레이터를 추가하지 않았습니다.

아이폰11의 최종15 native 회귀1PASS에서 Video·Creator·Enhanced 미리보기의 capture→callback 중앙값은 약1.58초→77ms이며 High recording3/preview standard1입니다. 실제 시험 HEVC1920×1080 영상3개 전체 decode와 오디오1트랙, 비검정 프레임을 확인했습니다. GPU 화면 표시 지연이나 애플 액션 모드와 같은 움직임의 품질 비교 결과가 아닙니다. 아이폰11 해당 format은 Action5를 미지원합니다. 시험 전후 설정/모드 의미 변화0·Photos 생성/삭제0·일반 앱 복귀입니다.

QR 관련 소스는 QRPHOTO106 r3와 동일하여 호스트 정책3PASS·아이폰11 QR native9PASS 및 앨범 회귀6PASS/2 opt-in SKIP를 소스 대조 후 재사용했습니다. 실제 앨범 QR 버튼→브라우저와 cloud-only 원본 재검사는 사용자 수락 대기입니다. 자동 URL 열기는 없으며 QR 텍스트는 단말에서 분석합니다.

## 남은 수락

우선 아이폰18 연결 후15 설치와 최종 액션5/미리보기 검사를 진행합니다. 그 밖에18 PIP FHD 원본의 검은 첫 프레임, 화면 캡처 OS 동의/실제 stream, Creator 자동 듀얼 graph 비용·4K60 실제 cadence, 조명별 실제 Portrait Photos 품질, AirPods 착용 녹음/route·무음 청취, 손 회전·UI·실제 GPS 지도·백그라운드 처리 재개는 해당 temp ID로 이어갑니다. 사용자 원본·기존 큐·설정·실패 자료를 보존합니다. 강제 종료 이후 계속 실행을 보장하지 않습니다.

[temp.md](../temp.md)와 [test.md](../test.md), [남은 검사](review-2026-10-05/pending-validation.md), [검증 명령](development-validation.md), [새 채팅 프롬프트](chatgpt-handoff-prompt.md)를 기준으로 진행합니다. 완료 근거 없는 ID는 지우지 않습니다. 과거 날짜별 review/verification-history는 당시 기록입니다.
