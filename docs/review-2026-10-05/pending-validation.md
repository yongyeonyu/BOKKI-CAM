# 현재 남은 실기기 수락 — 2026-10-06

원인·해결·검증 기준은 temp.md의 요청 ID로 찾습니다. 이전 요청 원문은 [2026-10-03 목록](../review-2026-10-03/pending-validation.md), 실행 근거는 test.md와 [2026-10-04까지 이력](../verification-history/through-2026-10-04.md)에 있습니다. 구현·빌드·TestFlight 배포를 실제 기능 수락으로 대신하지 않습니다.

| 우선 | ID/범위 | 다음 판정 |
|---|---|---|
| 1 | RELAPP1006 / ACTLAT1006 | 아이폰18 사용자 연결 불가로15 설치 대기.11 최종15 지연 native/영상은 통과.18 최종Action5와 화면 표시·고해상도 조건은 미검증 |
| 2 | QRPHOTO106 / CRLAYT1006 / APRDET1006 / CINALB1006 | 실제 앱 버튼·간격/조리개·Cine 앨범·QR 링크→브라우저 수락. generated/native fixture와 구분 |
| 1 | CRTFPS1006 |18 native4K60 반복에서actual약53~56/30fps. sensor/encoder 설정60과 실제cadence를 구분하며 raw 전달·노출·movie PTS 원인을 확정하고 동일 밝기/포맷 반복·Photos에서60fps 검증. 노출 상한 후보는 제거. CRTSAV1005 FHD30 저장 개선과 분리 |
| 1 | CRTMCH1006 |11 Creator 자동 최대 듀얼은4K30 pair preflight0.540812→출력 연결 후cost1.1911111로 시작 실패. 전체 graph 비용 차이를 조사하고 선택 포맷/품질 보존·일반 Auto 실제 시작/녹화/Photos 검증. CRTPOS1006의 명시FHD30 UI 통과와 구분 |
| 1 | LOG11O1005 | 기존 두 기기 memory-only MultiPhoto 3take/9JPEG·cache miss1/hit2와 후속 MPFAST1005의 native12MP 촬영·각3Photos 저장/재출력은 확인. 남은 Portrait Vision·Metal 보유·HEIF 처리본/합성·전후 처리 시간과 Release 장시간 성능을 검증 |
| 2 | SOAK301005 저장 계약 | Video 요청HEVC와AVC original, DualAspect606×1080/상하 여백, MultiPhoto 순차99raw·동시합성 불가 사례. 원본과 요청/실제 값을 보존해 Release로 재현 |
| 3 | PRVCRS1003 / ROTAUT1005 / PORGRD1005 / HUDINT1004 | 18 beta preview crash 스트레스와 두 기기 실제 손 회전, Auto/0°, 인물 silhouette·HUD/PIP 저장 배치 대조 |
| 4 | PORALB1004 / PORQLT1004 / PORMAT1003 / PORFIX1003 | 실제 인물의 조명별 새 Photos와 원본, 피부·머리·경계·암부·배경 검수 |
| 5 | AIR18T1004 / A18MIC1005 / SHMUTE1005 | AirPods 착용 실제 말소리·트랙/route 일치. 무음지원 false는 실제 무음 성공이 아니며 공개API 지원 기기에서 청취 필요 |
| 6 | CRTPVW1005 / Creator·프롬프터 / 큐·GPU / 버블·지도 | 과거11 setup timeout은 당시 결과. 후속CRTPOS1006은 두 기기 실제 배치/디밍 터치·싱글/듀얼 명시FHD30 각UI1PASS로 완료. 모든 손 회전·키보드/읽기·녹화 조건의 수락과 GPS 이동·OS continued task 실제 delivery/만료·재개·중앙 일회0.5초 진동은 별도 |

발열 fair/serious·저전력·memory warning에서 선택한 기능과 품질은 유지합니다. actual unsupported/permission/IO 오류는 성공으로 기록하지 않습니다. 사용자 원본·큐·설정·실패 자료는 보존합니다. SOAK 시험자산244개의 삭제 완료는 test.md와 RELPKG1005/cleanup11-third.json에 따로 남겼습니다. 새 시뮬레이터는 만들지 않습니다.
