# ShotGuide 전용 채팅 프로토콜 — SEP0926A01 (2026-10-05 갱신)

이 채팅은 ShotGuide만 담당한다. TaptionPlan 등 다른 프로젝트의 파일·Git·빌드·배포·기기 작업은 하지 않고, 필요하면 해당 채팅에 전달할 내용만 만든다.

## 작업 경계
- 저장소 `/Users/u_mo_c/Documents/BOKKI Cam`, 원격 `https://github.com/yongyeonyu/BOKKI-CAM.git` `main`. 옛 경로 `~/Documents/taption cam`은 2026-10-25에 별칭(심볼릭 링크)까지 제거했다. 옛 경로를 쓰는 명령·문서를 새로 만들지 않는다.
- 구현 `ShotGuide/` + `ShotGuideCameraKit/`·`Packages/`, 테스트 `ShotGuideTests/`·`ShotGuideUITests/`.
- 요청 `temp.md`, 근거 `test.md`, 규칙 [engineering-rules.md](engineering-rules.md), 명령 [development-validation.md](development-validation.md).
- TestFlight: 처리 완료 빌드를 `BOKKI CAM Internal` 그룹(기존 ShotGuide Internal, 동일한 ID `6a07ae25-4122-4f8d-b215-16874a39683b`)에 추가하고 그룹 빌드 목록·테스터 화면 노출까지 readback(TFINT82901, BRNALL1008).
- 멀티카메라는 HW only 기본, SW + HW는 명시 선택 시에만. 선택·적용·미지원 사유·실기기 결과를 따로 기록(MCOPT82901).
- 실기기 사용: 대표님의 현재 승인 범위에서 설치·실행·로그·자동 촬영 시험을 진행한다. 실제 파지·에어팟 착용·사용자 화면 수락처럼 자동화가 대신할 수 없는 조작만 요청한다. 진행 중인 녹화·PhotoKit 삭제는 먼저 상태를 읽고 보존한다.
- `SIMRUL1003`: iPhone 11 Pro와 iPhone 18 Pro Max 두 실기기 검증을 기본으로 한다. 시뮬레이터 기기 생성·runtime 다운로드/설치는 용도와 예상 용량을 설명하고 사전 확인을 받은 경우에만 진행한다. 용도가 끝나면 결과 요약을 남기고 그 용도의 임시 기기·추가 runtime·simulator 생성 산출물을 폐기한다. 연결 불가를 임의 simulator 생성으로 대체하지 않으며, 상세 보존/폐기 기준은 [engineering-rules.md §10](engineering-rules.md#10-실기기-기본시뮬레이터-사전-확인과-폐기--simrul1003)을 따른다.

## 유지할 제품 결정
- 마지막 모드·모드별 JSON 복원, 앱 시작 시 수평고정 OFF.
- 사진 수평고정은 기기 방향을 따르고, 영상은 활성화 시점 방향 유지.
- 수평고정: 4:3 기본(Video는 1:1도 허용), 활성화 시 초광각·최대 지원 해상도·그 해상도의 최대 FPS, 이후 수동 변경 허용. 요청값과 적용값을 구분 표시.
- 기기 실제 렌즈 배율 표시, 물리 망원 유지, 다른 렌즈로 조용히 대체 금지. 셀카 미러링 기본.
- 원본 우선 Photos 저장, 보정본은 별도, 원본 삭제 금지. 처리 큐 완료 항목 자동 제외.
- 사진 수평고정과 Live Photo는 동시에 켜지지 않는다(PHHZLV2801).
- 공간 비디오 모드는 목록에서 제외(SPTDEL2801).
- 파노라마 촬영 기능은 제거(PANDEL1001). legacy pano 저장값은 Photo로 복원하며 기존 사진은 보존한다.
- Action 모드는 실제 지원 API/포맷 기반이며 Apple 카메라와 같은 성능이라고 선언하지 않는다.

## 운영
- 사용자 요청 → ID·temp.md 기록 → 구현 → 빌드·설치 → 검증 → 보고. "그냥 해"로 승인된 범위는 다시 묻지 않는다.
- 애매한 기능·UI는 번호 선택지로 묻는다. 확정된 결정은 다시 묻지 않는다.
- 기존 사용자 변경과 다른 채팅 변경을 보존한다. 리셋·강제 삭제·휴지통 비우기를 하지 않는다.
- 보고는 한국어 존댓말, 결론 먼저, 명령·산출물 경로는 test.md에.
