---
name: testflight-buildup
description: BOKKI CAM TestFlight 빌드업을 끝까지 수행한다(빌드 번호 → archive → export → 업로드 → ASC VALID → BOKKI CAM Internal 추가·readback → verification.json). "빌드업", "TF 빌드업", "테스트플라이트 올려", "N 빌드업" 요청에서만 쓴다. 사용자가 요청하지 않으면 실행하지 않는다.
---

# TestFlight 빌드업 (TFCFG1024A / TFINT82901)

상세·함정은 `docs/testflight-automation.md`. 여기는 실행 순서만.

## 순서
1. 요청에서 빌드 번호 N을 읽는다(없으면 스크립트가 현재+1). ASC 최대 번호와 어긋난 적이 있으니 `(set -a; . Scripts/testflight.env; set +a; python3 Scripts/testflight/asc.py builds --app 6804921457)`로 확인하고(번호순 아님, 옛 트레인 번호 9094x는 무시), 번호가 다르면 `--build N`으로 명시한다.
2. 외장 이미지 마운트: `hdiutil attach "/Volumes/외장형HDD/dev-scratch/BOKKI-Cam/BOKKICamWork.sparseimage"` (`/Volumes/BOKKICamWork` 없으면). 이미 있으면 그대로 쓴다.
3. 깨끗한 worktree에서 만든다(다른 세션의 미커밋 파일이 들어가면 안 됨):
   ```bash
   git -C "$PWD" worktree add /Volumes/BOKKICamWork/tmp/TF<N> HEAD   # 요청ID 폴더, 끝나면 worktree remove
   cp Config/PostHog.local.xcconfig /Volumes/BOKKICamWork/tmp/TF<N>/Config/   # git 무시 파일, 없으면 PostHog 키가 빠짐
   cd /Volumes/BOKKICamWork/tmp/TF<N>
   ./Scripts/testflight_release.sh --check    # FAIL이면 사유만 보고하고 멈춘다
   ./Scripts/testflight_release.sh --build <N> # 오래 걸리면 run_in_background, 완료는 Monitor(until 루프)로 기다린다(긴 sleep 금지)
   ```
4. 스크립트가 처리 직후 멈추면 `asc.py assign`과 `group-builds`로 이어서 확인하고, `verification.json`이 없으면 그 사실을 보고한다.
5. 영수증 `build/testflight/<stamp>/verification.json`은 worktree 안에 있으니 worktree를 지우기 전에 메인 체크아웃 `build/validation/TF<N>/`으로 복사한다.

## 완료 판정 (네 가지 모두)
`UPLOAD SUCCEEDED` + Delivery UUID, ASC `processingState=VALID`, `BOKKI CAM Internal`(ID `6a07ae25-4122-4f8d-b215-16874a39683b`) 빌드 목록 readback, `verification.json`. archive/export 성공만으로 완료라 하지 않는다. 테스터 화면 노출은 따로 확인하지 못하면 "미확인"으로 적는다.

## 끝낸 뒤
- 빌드 번호 기록 커밋(`CURRENT_PROJECT_VERSION` 8곳, 메시지 `Build N (TestFlight): build number A to N`)은 사용자가 요청할 때만, 해당 파일(`BOKKI CAM.xcodeproj/project.pbxproj`)만 경로로 add해서 별도 커밋한다.
- worktree·`/Volumes/BOKKICamWork/tmp/TF<N>`을 지운다(`git worktree remove`; 빌드 번호 변경 때문에 거부되면 `git status`로 그것과 로그뿐인지 확인하고 `--force`). 공용 `dd`·`spm`은 지우지 않는다.
- 보고: `1.0.3(N) — VALID, BOKKI CAM Internal 확인` + Delivery UUID, ASC build id, 영수증 경로, 확인하지 못한 범위.
