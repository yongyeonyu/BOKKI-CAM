# ShotGuide 전용 채팅 프로토콜 — SEP0926A01

이 채팅은 ShotGuide만 담당한다. TaptionPlan은 별도 채팅에서 담당하며, 이번 분리 문서 작성 이후 여기서 TaptionPlan 구현·빌드·정리·커밋·push·배포를 실행하지 않는다.

## 작업 경계
- 저장소: `/Users/u_mo_c/Documents/taption cam`
- 구현: `ShotGuide/`, 관련 패키지. 테스트: `ShotGuideTests/`, 필요 시 `ShotGuideUITests/`.
- 요청: `temp.md`; 증거: `test.md`; 검증 지침: `docs/development-validation.md`.
- 원격: `https://github.com/yongyeonyu/ShotGuide.git`, 브랜치 `main`.
- TestFlight 그룹: `ShotGuide Internal`. 업로드·처리 후 그룹 추가, 그룹 빌드 및 테스터 화면 노출 readback까지 확인한다.
- 멀티카메라는 HW only 기본. SW + HW 명시 선택·적용·미지원 이유·실기기 결과를 구분 기록한다.

## 확인된 기준점
2026-09-26 정리 완료 시 main `9c87e5f`를 push했고 서버 main 일치 및 워크트리 clean을 확인했다. 본 문서 작성으로 문서 변경이 추가된다. 신규 작업 시 상태를 다시 확인한다.
앱타깃 Debug 빌드 통과: `build/validation/GIT0926P01/build-final.log`; 원격 대조: 같은 폴더 `git-readback.txt`.

```sh
xcodebuild build -project ShotGuide.xcodeproj -scheme ShotGuide -configuration Debug -destination 'generic/platform=iOS' -derivedDataPath build/dd-device -skipPackagePluginValidation COMPILER_INDEX_STORE_ENABLE=NO OTHER_SWIFT_FLAGS='$(inherited) -Xfrontend -disable-sandbox'
```

## 이어갈 항목
- WHTSCR926B, VIDBLK926C, HZLROT926A, HZFMT926D, DEVLOG926A: 11 Pro 실기기 검증 대기. 냉시작 프리뷰, 가로 방향, Wide/해상도, 저장 영상 및 반응 지연을 구분한다.
- 실제 카메라롤 저장 MOV 픽셀과 방향을 판독하고 iCloud 로그의 device_model 및 관련 이벤트와 교차검증한다. 프리뷰 녹화나 설치 성공으로 대체하지 않는다.
- A13 native passthrough는 수평 렌더를 생략하는 폴백이므로 유효 영상 저장과 수평 보정 적용을 별도로 판정한다.
- Metal 동기화 누락은 현재 확정 원인이 아니다. temp.md의 과거 추정과 이전 인계의 기각 내용이 불일치하므로 코드와 근거부터 확인한다. 필요 시 source/destination luma 계측으로 진단하며 blind 수정하지 않는다.
- SESCMT925 rollback, VIDTLAP924/VIDSLOW924 개편은 최신 코드·요청 대조 및 필요한 사용자 결정·실기기 검증 범위를 확인한 뒤 진행한다.
- 하드크래시 원인 확정에는 OS .ips 리포트를 사용한다.

## 운영 규칙
- 이 문서는 작업 인계와 범위 구분을 위한 기준이다. 현재 사용자의 지시와 해당 프로젝트 AGENTS.md를 우선한다. 오래된 인계 문서의 push 대기·빌드 불가 주장을 현재 사실로 사용하지 않는다.
- 새 요청에는 영문·숫자 10자리 ID를 부여하고 해당 저장소 temp.md에 원인·해결방안·검증 기준을 먼저 기록한다. 완료 근거는 test.md에 남기고 완료 항목만 temp.md에서 제거한다. 기존 요청 ID는 추적을 위해 유지한다.
- 요청을 모아 우선순위를 정리하고, 사용자가 ㄱㄱ/전체진행을 요청하면 계획을 정리한 뒤 승인된 범위를 실행한다. 애매한 기능·UI 선택은 예시와 번호 선택지로 확인한다. 이미 확정된 결정은 다시 묻지 않는다.
- UI/UX를 임의로 바꾸지 않는다. 임시 브랜치를 만들지 않으며, 기존 사용자 변경과 다른 채팅의 진행 중 변경을 보존한다. 다른 채팅의 문서 변경을 임의로 완료 처리하지 않는다.
- 하위 에이전트 SOL 모델 및 고속 사용 금지. 요청 범위 밖의 삭제·초기화·외부 전송을 하지 않는다. 휴지통 전체 비우기는 작업 정리로 간주하지 않는다.
- 코드 변경은 앱타깃 BUILD SUCCEEDED와 필요한 회귀 검증 후 커밋한다. parse/build/install만으로 실기기 기능을 통과 처리하지 않는다.
- 고정 DerivedData를 재사용하고 디스크 여유를 먼저 확인한다. 실패 시 관련 오류 근처만 읽고, 기록·캐시·DerivedData·보관 산출물을 재귀 검색하지 않는다. 유효한 기존 검증은 재사용한다.
- 빌드와 실기기 검증, Git push, TestFlight 배포를 구분한다. 2026-09-26 정리·push 요청은 완료되었으며 이 문서 자체가 새 배포 요청은 아니다.
- 다른 프로젝트의 파일·Git·기기 설치·배포·로그를 이 채팅에서 조작하지 않는다. 교차 프로젝트 작업이 필요하면 사용자에게 해당 프로젝트 채팅으로 전달할 내용을 제공한다.
- 한국어는 존댓말로, 완료 보고는 결론을 간결하게 쓰고 명령·산출물·제한은 검증 기록에 남긴다.
