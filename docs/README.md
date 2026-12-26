# ShotGuide 문서 안내

남은 작업·실기기 테스트·결정 대기·테스트 현황은 루트 [test.md](../test.md) 한 곳에만 둡니다(DOCTEST1118). 다른 문서는 지금 유효한 규칙·명령·참고 사실만 담고, 끝난 기록은 지웁니다. 꼭 지킬 규칙은 루트 `AGENTS.md`.

| 문서 | 용도 |
|---|---|
| [../test.md](../test.md) | **남은 작업 전체:** 현재 테스트 현황, 실기기 테스트(기기별), 코드 작업, 결정 대기, 출시, 불확실 |
| [engineering-rules.md](engineering-rules.md) | 코드 변경 규칙: 요청 흐름, 작업 기본값·세션 운영, 완료 정의, 성능, 카메라 방향·손전등·오디오 경로, 잡을 수 없는 ObjC 예외 검증, 구조, 빌드·임시 파일·마운트·기기 잠금, 진단 로그, 커밋 |
| [shotguide-session-protocol.md](shotguide-session-protocol.md) | 채팅 경계, 유지할 제품 결정(출시 우선순위 포함), 이름·식별자 |
| [device-feature-table.md](device-feature-table.md) | 칩·메모리·카메라와 기종별 기능 (HWGATE1105) |
| [development-validation.md](development-validation.md) | 빌드·설치·로그·테스트 명령, 테스트 계층과 출시 게이트, 기기 ID, 프로브, 저장본 확인, 함정 |
| [testflight-automation.md](testflight-automation.md) | TestFlight 자동 빌드업 절차(깨끗한 worktree, `--check`, `--build N`, 수동 이어가기)와 함정, 새 버전 만들기, 심사 제출·상태 확인 |
| [camera-package-architecture.md](camera-package-architecture.md) | 패키지·모듈 소유 경계, 캡처 생명주기 불변식, MultiCam 처리 모드 계약, LITE1103 목표 구조 |
| [apple-camera-apis.md](apple-camera-apis.md) | Apple 카메라 API 조사(적용 상태·권고 근거), 손떨림 보정·야간 자동 규칙과 쓰지 않기로 한 API |
| [design-system.md](design-system.md) | UI 규격(색·글꼴·모양 기준. 루트 `DESIGN.md`는 DJI 분석 참고 자료일 뿐 규격이 아님) |
| [lut-recipe.md](lut-recipe.md) | LUT 레시피 구조(`toneCurve` 포함), 수정 권한, 고성능 모드, 얼굴 마감, 스타일, Chart 측정 방법 |
| [lut-research.md](lut-research.md) | LUT 개선 아이디어 조사(구현 전 후보와 출처·라이선스 판정) |
| [calibration/CALIB1101-checker-link.md](calibration/CALIB1101-checker-link.md) | BOKKI CAM과 BOKKI Chart의 프로토콜 기준 |
| [bokki-apps.md](bokki-apps.md) | CAM·Encoder·Filter·Editor·Color 협업 절차와 룩·강도·보정 호환 기준 |
| [calibration/CALIB1102-chart-catalog.md](calibration/CALIB1102-chart-catalog.md) | Chart 목록·사용자 색·LUT별 검증·준비 단계(CALIB1101 확장) |
| [app-support-privacy.md](app-support-privacy.md) | 고객지원 FAQ, 개인정보처리방침 문안(유일한 사본) |
| [privacy-url-next-release.md](privacy-url-next-release.md) | 다음 버전 ASC 개인정보처리방침 URL 작업의 근거. 남은 작업 상태는 `test.md` 6절 |
| [verification/](verification/) | 현재 비교 기준값과 명령: SAVEHW1101, IP11NIGHT1101, BASELINE1101, LITE1103(W0, iPhone 11·18 벤치, 원본 `data/`) |
| [device-specs/](device-specs/) | 기기 사양 원본과 출처(기능 표의 근거) |

프로젝트 스킬(`.claude/skills/`):

| 스킬 | 용도 |
|---|---|
| `testflight-buildup` | TestFlight 빌드업을 끝까지 수행(절차는 [testflight-automation.md](testflight-automation.md)) |
| `device-verify` | 실기기(iPhone 11 Pro·18 Pro Max)에서 프로브·테스트를 잠금·스크린샷 규칙대로 실행 |
| `docs-update` | `test.md`·문서를 DOCTEST1118대로 갱신하고 다음 프롬프트를 작성 |

루트: `AGENTS.md` = 꼭 지킬 규칙, `test.md` = 남은 작업 전체, `temp.md` = 열린 요청 ID와 test.md 위치(git 제외), `idea.md` = 최적안 후보.

지운 이력은 git에 있습니다: `git show <커밋>:<파일>`.

- `bab3e79`: 11/30 정리 전 `test.md`(11/22~11/29 수정별 상세 측정 기록), `idea.md`
- `357e420`: test.md로 합치기 전의 `docs/backlog.md`(파일은 삭제됨)와 `test.md`
- `1903d9a`: 11/2 이전 문서와 `test.md`
- `5a5ab11`: 11/12까지의 `test.md`
- `7b06dca`: 11/21 정리 전 `docs/`(패키지 구조·API 조사·장치 표 등의 상세·날짜별 기록)
- `e3ea6e4`: 11/16에 정리한 리뷰·점검·결정 문서(`code-review-1107.md`, `code-review-1111.md`, `audit-2026-11-13.md`, `qa-release-2026-11-14.md`, `hand-check-127.md`, `decisions-1105.md`, `decisions-1107.md`, `review-2026-10-24/`~`review-2026-11-01/`, `verification-history/`, `testing-plan.md`, `ux-optimization-plan.md`, `lightweight-architecture-plan.md`, `project-identity-migration.md`, `handoff-prompt-2026-11-12.md`, `evidence/`)
