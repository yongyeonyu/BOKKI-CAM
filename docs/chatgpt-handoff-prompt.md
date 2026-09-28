# ChatGPT 인계 프롬프트 — 2026-09-29

아래 블록을 ChatGPT(Codex)에 그대로 보낸다.

```text
GitHub 저장소 https://github.com/yongyeonyu/ShotGuide (브랜치 main) 의 iOS 카메라 앱 ShotGuide(앱 표시 이름 YYY CAM) 작업을 이어받아 주세요. 사용자는 "대표님"이며 한국어 존댓말로 보고합니다.

## 먼저 읽을 것
AGENTS.md → docs/README.md → docs/development-status.md → docs/engineering-rules.md → docs/development-validation.md. 이 문서의 규칙(완료 정의, 빌드 동시 실행 금지, 요청 밖 UI 변경 금지, SDK 헤더로 API 확인)을 따르세요.

## 현재 상태
- 로컬 main 최신 커밋에 2026-09-28~29 작업이 모두 들어 있습니다. 인계 시점에 origin/main(731f90f)보다 3커밋 앞서 있고 원격 반영 전일 수 있습니다. 시작 시 `git status --short`(비어 있어야 함), `git log -5 --oneline`, `git fetch && git status -sb`로 확인하세요. GitHub에 "Camera refinements: aperture HW/SW…" 커밋이 안 보이면 대표님 Mac의 로컬 main을 먼저 원격에 올려야 합니다.
- App Store 1.0.1(2)는 심사 제출됨(승인 후 자동 출시). 이번 main은 그 이후 개발분입니다. 심사 취소·중복 제출 금지.
- MARKETING_VERSION 1.0.1, 빌드 번호는 커밋 4b5e4f6에서 3으로 올려 두었습니다. App Store Connect에 3이 이미 올라가 있으면 다음 번호로 올리세요(앱·확장·Watch 타깃 번호를 모두 같게).
- temp.md(열린 요청 목록)는 .gitignore 대상이라 GitHub에 없습니다. 열린 항목 전체 분류표(ID별 상태·다음 행동·자동/실기기 구분, 자동 실행 가능한 검증 명령)는 docs/review-2026-09-29/open-items-triage.md를 기준으로 하세요.

## 할 일
1. 워크트리 클린 확인 → 필요한 수정이 있으면 main에 커밋 → `git push origin main`. force push 금지.
2. Release 빌드·아카이브 → App Store Connect 업로드 → 처리 완료 대기 → TestFlight 내부 그룹 "ShotGuide Internal"에 빌드 추가 → 그룹의 빌드 목록과 테스터 화면에 노출되는 것까지 확인(readback)한 뒤에만 완료 보고. (AGENTS.md TFINT82901)
3. 업로드용 빌드는 iPhone 전용이어야 하며, 1.0.1(2) 때처럼 Watch companion이 Release 빌드에 끼어 심사/업로드 검사에 걸리지 않는지 확인하세요(커밋 731f90f 참고).
4. 보고: 커밋 해시, 빌드 번호, 업로드/처리 상태, 그룹 readback 결과를 구분해서.

## 이번 빌드에 들어간 기능 (실기기 확인 상태)
- 실기기 확인 완료: 망원 4x 물리 센서 표시(ZMPHYS2801).
- 빌드·설치만 됨(대표님 기기 확인 필요): 야간 저조도 전 모드, 수평계 버블 진동, 사진 부분 LUT, 조리개 HW(iPhone 18 가변 조리개)/SW 전 모드·연속 조절·OFF=자동·상단 HW/SW 배지·렌즈 자동 정렬, 시네마틱 메뉴 반응성, AirPods 마이크 카드, 처리 큐 자동 재시도·삭제, 전 모드 렌즈/배율 표시, 사진 수평고정↔Live Photo 상호 배타, 수평 출력 해상도 라벨, 수평 Video 1:1, 상단 메뉴 균등 간격, 공간 비디오 모드 목록에서 제거.
- 미해결: 파노라마 — 엔진이 모든 프레임을 거부(진단 이벤트 `panorama_engine_rejections` 추가됨, 원인 미수정). 공간 비디오 소스 코드 약 51곳은 남아 있음(모드 목록에서만 제거).

## 다음 개발 후보 (대표님 지시 후 착수)
- 2026-09-29 읽기 전용 리뷰 결과: docs/review-2026-09-29/capture-services.md(모드 전환 지연·정확성·모듈화), docs/review-2026-09-29/background-queue.md(처리 큐 구조·버그·SDK로 확인한 백그라운드 설계), docs/review-2026-09-29/ui-performance-architecture.md(화면 재계산·로그 IO·패키지 정리 순서). 핵심: 멀티↔단일 전환은 항상 콜드 재구성(CameraCaptureController `canWarmReconfigureCapture`), MultiCam start가 세션을 두 번 재시작, 수평고정 준비 대기 폴링(최대 2s), 처리 큐는 유휴 시에만 백그라운드 실행(BGProcessingTask)이고 큐 화면이 1초마다 디스크 전체를 다시 읽음. 백그라운드 GPU 처리는 continued-processing GPU 권한이 필요. 화면: 컨트롤러 하나가 @Published 104개를 가져 어떤 값이 바뀌어도 카메라 화면 전체가 다시 계산되고, 수평계 모션이 30Hz로 메인에서 갱신됨. 진단 로그는 이벤트마다 파일을 열고 닫는 동기 IO(일부는 프레임 스레드). Packages/와 ShotGuideCameraKit/의 같은 이름 모듈은 중복이 아니라 재노출 래퍼.
- 모드 전환 속도(iPhone 11 Pro 중앙값: 단일↔단일 0.51s, 단일→멀티 0.87s, 멀티→단일 0.91s, 멀티→멀티 0.96s). 멀티→단일에서 곧 없어질 MultiCam 세션에 프리뷰 연결을 다시 붙이는 약 250ms(ShotGuide/CameraPreview.swift, `multicam_preview_connection_added`)와 멀티→멀티의 세션 전체 재구성이 주요 후보.
- 백그라운드 처리 큐: 앱이 백그라운드여도 계속 처리(iOS 26 BGContinuedProcessingTask 검토, SDK 헤더로 계약 확인), 촬영 중 양보.
- 대표님 결정 대기: 손떨림 "적용 · Off" 표시(비활성 사유 표시 vs 동시 허용), 수평 반응 속도 Slow/Medium/Fast(롤 스무딩 연결 vs 제거), 설정의 노출 메뉴(상단 EV로 이동 / 수동 노출 제거 / 유지).

## 금지
- 요청 없는 UI/UX 변경, 원본 사진 삭제, force push, 심사 취소, 비밀키·토큰을 커밋/대화에 노출.
- 빌드 성공이나 업로드 성공을 실기기 기능 통과로 보고하지 않기.
```
