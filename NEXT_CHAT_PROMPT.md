# ShotGuide 새 채팅 인계 — HAND0909A1

갱신: 2026-09-09 KST. 아래 내용을 새 채팅에 전달하세요.

---

`/Users/u_mo_c/Documents/taption cam`의 ShotGuide 작업을 이어가세요. 먼저 `AGENTS.md`, `NEXT_CHAT_PROMPT.md`, `temp.md`, `test.md`, `docs/development-validation.md`를 읽고 Git·기기 상태를 확인하세요. 이 인계만으로 temp.md 전체 실행이나 추가 배포를 시작하지 말고, 다음 사용자 요청 범위에 맞춰 진행하세요.

## 현재 완료 상태

- 마지막 배포 소스 커밋: `2e995be744766e9ac1925606b51f37dae77db3ac` — MultiPhoto 해상도/색상 수정, 빌드 90901. 이후 `CAM0909B01`의 5개 소스 파일이 현재 워크트리에 미커밋 상태입니다.
- 배포 기록 커밋: `23360c6da85e81e6ec71bb774be3aa3ee6ceacc7`. 이후 인계 문서 커밋이 있으므로 최종 HEAD는 직접 읽으세요.
- main 단일 워크트리. 인계 전 main push 및 원격 일치·clean 확인. 새 채팅에서도 `git status --short --branch`, `git rev-parse HEAD origin/main`, `git worktree list`, 필요 시 fetch로 재확인하세요.
- TestFlight **1.0.0 (90901)**: 업로드/처리 완료, 최신 API 재확인 **VALID / IN_BETA_TESTING**, `ShotGuide Internal` 연결 완료.
- ASC app `6804921457`, build `267c73db-bdfb-4ddf-bcc7-5b5e297c44e0`, internal group `6a07ae25-4122-4f8d-b215-16874a39683b`.
- API와 브라우저에서 그룹 74개 빌드 중 90901 `테스트 중`, 내부 테스터 1명 확인. 테스터 화면의 설치 버전은 당시 **90703**. 90901의 아이폰 TestFlight 설치/실행은 아직 확인하지 않았습니다.
- archive: `/Users/u_mo_c/Library/Developer/Xcode/Archives/2026-09-09/ShotGuide-build90901-TFREL0909A.xcarchive`.
- 배포 근거: `build/validation/TFREL0909A/`. archive·서명·upload 종료 코드 모두 0. MapLibre/OpenCV 공급 프레임워크 dSYM 누락 경고는 로그에 보존.

## 직전 MultiPhoto 수정 MPFIX0909A

- 활성 미리보기 포맷만 보던 해상도 목록을 지원 MultiCam 포맷 기준으로 수정.
- 요청 크기와 비율을 만족하는 촬영 포맷 선택, 이전 촬영 그래프 재사용 시 새 해상도 지원 여부 확인.
- 유효하지 않은 저장 설정 보정, 합성 출력은 기준 센서의 선택 해상도 사용.
- 센서별 선택 비율을 미리보기·그리드·초점 영역에 전달. 같은 비율에서 픽셀 수만 바뀌면 구도가 같은 것은 정상.
- 원본 CVPixelBuffer의 색상 태그로 Core Image 입력 구성, 불필요한 추가 flip 제거. HDR이 실제 원인이라고 확정하지 않음.
- XCTest: 시뮬레이터 **6 실행/6 성공/0 실패/0 건너뜀**, iPhone 14 Pro **2 실행/2 성공/0 실패/0 건너뜀**, 각각 종료 코드 0.
- 실기기에서 1920×1440 및 2560×1920 선택 후 Photos 실제 픽셀 일치, 다섯 레이아웃의 설정/센서 메뉴 검증 통과.
- 근거 `build/validation/MPFIX0909A/processing.xcresult`, `device-r2.xcresult`. 첫 UI 실행은 잘못된 모델 scheme으로 exit 70; 올바른 ShotGuideUITests scheme 재실행이 최종 결과.
- 실기기 테스트로 개발 빌드 설치 후 일반 실행 PID 17173 확인. 이는 TestFlight 90901 설치 증거가 아님.
- Luna xHigh 리뷰: 예산 초과는 순차 촬영 fallback으로 재시도함을 확인. 확정 고심각도 회귀 없음. 최대 해상도 동시 촬영 가능성을 보장하지 않음.

## 현재 미커밋 후속 작업 — CAM0909B01

- RESOUT0910 후속 구현: 백그라운드/thermal deferred DualAspect 저장이 원본만 재저장하지 않도록 녹화 설정·회전·LUT·저장 정책을 journal에 보존하고, foreground retry에서 세로/가로 처리본을 만든 뒤 Photos에 저장합니다.
- Panorama는 선택 사진 해상도를 최대 픽셀 제한으로 적용하고 업스케일하지 않습니다. Spatial Video는 요청 해상도에 맞는 지원 포맷을 선택하며 모드별 해상도 설정을 복원합니다.
- Simulator XCTest `build/validation/CAM0909B01/unit-r2.xcresult`: **2 실행 / 2 성공 / 0 실패 / 0 건너뜀**, exit 0. iPhone 후속 테스트는 Xcode preflight의 잠금 해제로 중단되어 제품 테스트 **0 실행**이며 physical PASS가 아닙니다(`physical-after-fix.xcresult`).
- 이 후속 소스는 아직 commit/push/archive/upload하지 않았습니다. 따라서 TestFlight 90901은 마지막 배포 소스이고 이 수정은 포함하지 않습니다.

## 남은 우선 항목

1. `MPFIX0909A` / `COLMATCH71`: 모든 센서에서 실제 미리보기·저장 구도/색상, Apple 기본 및 LUT 선택·강도·해제 비교. 합성 픽셀 테스트를 육안 실기기 PASS로 대체하지 마세요.
2. `RESOUT0910`: deferred DualAspect 변환 계획, Panorama 최대 픽셀, Spatial Video 포맷 선택 구현은 `CAM0909B01`에서 완료됐지만 아직 미커밋이며, 실기기 출력·재진입 readback은 남아 있습니다. fallback/사진·영상 적용값은 source audit와 physical output evidence를 분리하세요. MultiPhoto의 이전 설정 불일치/합성 크기는 MPFIX0909A에서 수정됐습니다.
3. 촬영 후 재진입/백그라운드 복귀, MultiPhoto 실제 연속 AF, Multi Camera 프레임 유지/LUT 녹화 전후, ProRAW 리뷰, Photos 권한 거절 후 복구 등은 temp.md와 test.md의 개별 근거를 대조하세요.
4. temp.md의 과거 “아이폰 연결 대기”는 당시 상태입니다. 최신 2개 테스트가 닫은 범위와 남은 범위를 구분하세요. 다섯 레이아웃 메뉴 및 두 해상도 실제 저장은 완료입니다.
5. **600초 녹화·동일 조건 성능 5회·장시간 발열 측정은 사용자가 보류**했습니다. 임의 재개하지 마세요. iPad `DUSET90501`/`XCURE90501`도 유지하세요.

## 사용자 계약과 작업 규칙

- 대표님으로 호칭하고 간단한 한국어로 보고. 요청 ID는 영문+숫자 10자리.
- 새 요청은 temp.md에 원인/해결안을 기록. ㄱㄱ 또는 전체 진행 시 해당 범위를 실행하고, 실질적 모호함만 객관식 인터뷰. 완료 항목만 제거하고 test.md에 근거 보존.
- 추가 브랜치·워크트리 금지. dirty 변경과 다른 작업 소유권을 먼저 확인. 공유 파일은 순차 통합.
- 병렬 작업이 필요하면 Luna xHigh, SOL/고속 모델 금지. 커밋·push는 주 담당자만.
- 빌드/XCTest/기기 사용은 `/tmp/.taption-build.lock` 아래 직렬 실행. 기존 helper: `/Users/u_mo_c/Documents/taption studio/ios/Scripts/build_lock.sh`. 살아 있는 owner를 중단하거나 lock을 삭제하지 마세요.
- 사진 FPS 숨김, 낮은 해상도 More…, 영어 메뉴, 센서 메뉴 실제 적용값, 미리보기 저장 구도 보존.
- Custom 레이아웃은 미리보기 전용이며 저장 구도를 바꾸지 않음. 동일 센서 정책은 Full View / Landscape Source; 과거 Auto-only 초안보다 최신 계약 우선.
- 녹화 시작 파일 크기 고정, 방향 보정과 필요한 검은 여백 허용. 작은 crop 확대를 네이티브 4K로 표시하지 않음. 오디오 0.35초 허용 오차 완화/무음 삽입 금지.
- 외부 API와 불필요한 UI를 임의 변경하지 마세요. 확인되지 않은 색상 문제를 임의 대비/채도 보정으로 숨기지 마세요.
- 실패 촬영 원본·로그·xcresult·archive는 보존. 공유 DerivedData와 다른 작업 파일을 정리 대상으로 삼지 마세요.
- 배포 시 새 앱 소스가 있을 때 main push 후 해당 커밋 archive/upload. 완료된 동일 소스를 중복 빌드하지 마세요. TestFlight는 처리 완료 + ShotGuide Internal 연결 + API/브라우저 빌드/테스터 노출을 확인.
- 개발 설치, TestFlight 그룹 공개, TestFlight 클라이언트 설치, 일반 실행, 실제 촬영 품질은 각각 별도 완료 기준.
- 자격증명은 기존 환경에서 재사용하되 값 출력/문서 기록 금지.

## 재개 명령 참고

```sh
git status --short --branch
git rev-parse HEAD origin/main
git worktree list
xcrun devicectl list devices
```

기기 ID/잠금/버전은 새로 읽으세요. Simulator 모델 테스트 scheme은 ShotGuide, UI 테스트 scheme은 ShotGuideUITests입니다. 최종 xcresult의 실행/성공/실패/건너뜀 수와 종료 코드로 판정하세요.
