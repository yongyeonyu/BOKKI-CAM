# 현재 남은 실기기 수락 — 2026-10-05

원인·해결·검증 기준은 temp.md의 요청 ID로 찾습니다. 이전 요청 원문은 [2026-10-03 목록](../review-2026-10-03/pending-validation.md), 실행 근거는 test.md와 [2026-10-04까지 이력](../verification-history/through-2026-10-04.md)에 있습니다. 구현·빌드·TestFlight 배포를 실제 기능 수락으로 대신하지 않습니다.

| 우선 | ID/범위 | 다음 판정 |
|---|---|---|
| 1 | LOG11O1005 | 두 기기의 memory-only MultiPhoto 3take/9JPEG·cache miss1/hit2는 확인. 남은 Portrait Vision·Metal 보유·실제 Photos 저장·전후 처리 시간과 Release 장시간 성능을 검증 |
| 2 | SOAK301005 저장 계약 | Video 요청HEVC와AVC original, DualAspect606×1080/상하 여백, MultiPhoto 순차99raw·동시합성 불가 사례. 원본과 요청/실제 값을 보존해 Release로 재현 |
| 3 | PRVCRS1003 / ROTAUT1005 / PORGRD1005 / HUDINT1004 | 18 beta preview crash 스트레스와 두 기기 실제 손 회전, Auto/0°, 인물 silhouette·HUD/PIP 저장 배치 대조 |
| 4 | PORALB1004 / PORQLT1004 / PORMAT1003 / PORFIX1003 | 실제 인물의 조명별 새 Photos와 원본, 피부·머리·경계·암부·배경 검수 |
| 5 | AIR18T1004 / A18MIC1005 / SHMUTE1005 | AirPods 착용 실제 말소리·트랙/route 일치. 무음지원 false는 실제 무음 성공이 아니며 공개API 지원 기기에서 청취 필요 |
| 6 | CRTPVW1005 / Creator·프롬프터 / 큐·GPU / 버블·지도 | Creator 확대 화면은18 UI에서 확인.11 UI는 자동화 활성화 timeout/본문0이며 준비 상태 변경 후 검사. 손조작·GPS 이동·OS continued task 실제 delivery/만료·재개, 중앙 일회0.5초 진동 |

발열 fair/serious·저전력·memory warning에서 선택한 기능과 품질은 유지합니다. actual unsupported/permission/IO 오류는 성공으로 기록하지 않습니다. 사용자 원본·큐·설정·실패 자료는 보존합니다. SOAK 시험자산244개의 삭제 완료는 test.md와 RELPKG1005/cleanup11-third.json에 따로 남겼습니다. 새 시뮬레이터는 만들지 않습니다.
