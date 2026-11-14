# ShotGuide 문서 안내

| 문서 | 용도 |
|---|---|
| [backlog.md](backlog.md) | **남은 작업 전체:** 리뷰 결과, 검증 대기, 버그, 계획, 결정 대기, 출시 |
| [engineering-rules.md](engineering-rules.md) | 코드 변경 규칙: 요청 흐름, 완료 정의, 성능, 카메라 방향·손전등·오디오 경로, 구조, 빌드 |
| [device-feature-table.md](device-feature-table.md) | 칩·메모리·카메라와 기종별 기능 (HWGATE1105) |
| [decisions-1105.md](decisions-1105.md) | 2026-11-05 사용자 결정과 남은 구현 |
| [decisions-1107.md](decisions-1107.md) | 2026-11-07·11-08 사용자 결정과 남은 구현 |
| [code-review-1107.md](code-review-1107.md) | 옛 코드 리뷰 140건 중 아직 남은 결함 |
| [code-review-1111.md](code-review-1111.md) | 2026-11-11 전체 리뷰에서 남은 결함·최적화·보안 항목 |
| [qa-release-2026-11-14.md](qa-release-2026-11-14.md) | 2026-11-14 출시 전 QA: 돌린 검사, 새로 찾아 고친 것, 남은 차단 항목 |
| [hand-check-127.md](hand-check-127.md) | TestFlight 1.0.3 (127)에서 손으로 확인할 항목과 기대 결과 |
| [audit-2026-11-13.md](audit-2026-11-13.md) | 2026-11-13 유료 출시 전 전체 점검: 충돌·저장·기기 호환·심사·기능, 고칠 것의 심각도순 목록 |
| [development-validation.md](development-validation.md) | 빌드·설치·로그·테스트 명령, 기기 ID, 프로브, 저장본 확인, 함정 |
| [testing-plan.md](testing-plan.md) | 테스트 계층, 기기 매트릭스, 릴리스 게이트 |
| [testflight-automation.md](testflight-automation.md) | TestFlight 자동 빌드업 절차와 함정 |
| [shotguide-session-protocol.md](shotguide-session-protocol.md) | 채팅 경계, 제품 결정 |
| [camera-package-architecture.md](camera-package-architecture.md) | 패키지·모듈 구조 |
| [lightweight-architecture-plan.md](lightweight-architecture-plan.md) | LITE1103: 앱을 가볍게 바꾸는 구조 전환 계획 |
| [design-system.md](design-system.md) | UI 규격 |
| [ux-optimization-plan.md](ux-optimization-plan.md) | 남은 UXOPT 정의와 회귀선 |
| [lut-recipe.md](lut-recipe.md) | LUT 레시피 구조, 수정 권한, 얼굴 마감, Chart 측정 |
| [calibration/CALIB1101-checker-link.md](calibration/CALIB1101-checker-link.md) | BOKKI CAM과 BOKKI Chart의 프로토콜 기준 |
| [app-support-privacy.md](app-support-privacy.md) | 고객지원 FAQ, 개인정보처리방침 문안 |
| [project-identity-migration.md](project-identity-migration.md) | 번들 ID 이전 결정에 필요한 내용 |
| [verification-history/2026-10-26-tfrev1026a-bundle-id-revert.md](verification-history/2026-10-26-tfrev1026a-bundle-id-revert.md) | 번들을 되돌린 근거 |
| [verification-history/2026-10-26-carryover-decisions.md](verification-history/2026-10-26-carryover-decisions.md) | 남은 판정 근거 |
| [verification/](verification/) | 현재 비교 기준값과 명령: SAVEHW1101, IP11NIGHT1101, BASELINE1101 |
| [review-2026-11-01/](review-2026-11-01/) | 구조 위험, 예외 상황 갭 |
| [review-2026-10-31/ARCHHW1031-structure-and-hw-resources.md](review-2026-10-31/ARCHHW1031-structure-and-hw-resources.md) | 엔진 구조 결정, P3~P5 |
| [review-2026-10-27/](review-2026-10-27/) | 음성 분리, 야간, 액션 구현 설명과 기기 확인 목록 |
| [review-2026-10-24/action-mode-research.md](review-2026-10-24/action-mode-research.md) | 액션 모드 실측 제약 |

루트: `temp.md` = 열린 요청 안내(git 제외), `test.md` = 현재 테스트 현황, `AGENTS.md` = 작업 규칙.

지운 이력은 커밋 `1903d9a`(11/2 이전)와 `5a5ab11`(11/12까지의 `test.md`)에 있습니다: `git show <커밋>:<파일>`.
