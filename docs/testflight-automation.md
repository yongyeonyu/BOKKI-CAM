# TestFlight 자동 빌드업 (TFCFG1024A)

"테스트플라이트 연결해서 빌드업해" 한 마디로 빌드 번호 증가 → Release archive → IPA export → 업로드 → App Store Connect(ASC) 처리 대기 → `BOKKI CAM Internal` 그룹 추가·노출 확인까지 수행한다. `TFINT82901`(완료 빌드는 항상 `BOKKI CAM Internal`에 추가하고 readback)을 실행하는 절차다. 요청 문구 → 절차 트리거는 프로젝트 스킬 `testflight-buildup`(`.claude/skills/`). 커밋·TestFlight는 사용자가 요청할 때만 한다.

## BYOA 운영 주소 검사

`--check`는 ShotGuide Release의 `CAM_BYOA_HOST`와 원본 Info.plist의 변수 연결을 확인한다. archive 직후와 업로드 직전에는 주 앱의 `CameraBYOAHost`가 승인된 호스트와 정확히 일치해야 한다. 주소 변경 시 Xcode 프로젝트와 `Scripts/testflight/check_byoa.py`의 허용값을 함께 검토한다.

## 구성 파일

| 파일 | 역할 |
|---|---|
| `Scripts/testflight.env` | Issuer ID·Key ID·Team ID·번들·그룹 등 **비밀값 없는 설정 한 곳** |
| `Scripts/testflight/asc.py` | ASC REST 헬퍼(JWT 직접 서명, 외부 패키지 없음). 하위 명령: `signing`, `apps`, `resolve-app`, `create-app`, `create-group`, `builds`, `wait-valid`, `group`, `group-builds`, `groups`, `assign` |
| `Scripts/testflight/adopt-app.sh` | 새 앱 레코드에 파이프라인을 연결(`TF_APP_ID` 해석, 내부 그룹 재사용/생성, `testflight.env` 갱신) |
| `Scripts/testflight_release.sh` | 오케스트레이터(preflight → 빌드 번호 → archive → export → upload → 검증) |
| `build/testflight/<stamp>/` | 실행 로그·IPA·`verification.json` (git 무시) |

## 인증·서명 값

| 항목 | 값 |
|---|---|
| Issuer ID | `229c124e-7477-462c-b3f0-3180eb81ff25` (식별자) |
| Key ID | `AGB82JKGT3` (식별자) |
| Team ID | `4FWG8XXYM7` (식별자) |
| 서명 키 | `~/.appstoreconnect/private_keys/AuthKey_AGB82JKGT3.p8` — **비밀**, 저장소 밖에만 둔다. 파일 이름은 `AuthKey_<KEY_ID>.p8`이어야 하고(`altool`이 찾는 이름) 권한 `600`. 스크립트는 저장소 안의 키를 거부한다 |
| 배포 인증서 | `TF_SIGNING_CERT_ID`. 지정한 ID가 계정에 없거나 만료면 실패하고 계정의 인증서 목록을 보여 준다. 비우면 만료되지 않은 `DISTRIBUTION` 인증서 중 이 Mac 키체인에 개인 키가 있는 것, 그다음 만료가 가장 늦은 것(REVIEW1130). 프로파일은 이 인증서로만 만든다. 만료되면 새 ID를 넣고 한 번 다시 실행 |
| ASC 앱 레코드 | `6804921457`(`BOKKI CAM`, 번들 `com.taption.shotguide`, 1.0.3 트레인). `TF_APP_ID`는 비워 두면 번들 ID로 조회 |
| 내부 그룹 | `BOKKI CAM Internal` `6a07ae25-4122-4f8d-b215-16874a39683b`(이 레코드 소유) |

같은 이름의 환경변수가 `testflight.env`를 덮어쓴다: `TF_ISSUER_ID`, `TF_KEY_ID`, `TF_TEAM_ID`, `TF_BUNDLE_ID`, `TF_APP_ID`, `TF_KEY_DIR`, `TF_DERIVED_DATA`, `TF_VALID_TIMEOUT`, `TF_SIGNING_CERT_ID`, `TF_POSTHOG_XCCONFIG`, `TF_ALLOW_NO_ERROR_REPORTS`. 키 회전은 새 키를 같은 폴더에 두고 `TF_KEY_ID`만 바꾼다.

## 실행 절차

릴리스 빌드는 **깨끗한 git worktree**에서 만든다(다른 세션이 작업 중인 체크아웃에서 만들지 않는다, [engineering-rules.md §6](engineering-rules.md)). 업로드 전에 워킹트리를 clean으로 만든다(변경 중인 문서도 커밋하거나 저장소 밖으로 뺀다).

```bash
git worktree add <scratch>/tmp/<요청ID>/release HEAD      # 서명 빌드는 /Volumes/BOKKICamWork 안에서
cd <그 worktree>
./Scripts/testflight_release.sh --check                    # 인증·앱 레코드·서명 자산·그룹·PostHog 판정. FAIL이면 여기서 멈춤
./Scripts/testflight_release.sh --build N                  # N = 현재 빌드 번호 + 1 이상
```

- **PostHog 토큰**: 토큰은 git 무시 파일 `Config/PostHog.local.xcconfig`에만 있어 깨끗한 worktree에는 없다(없으면 오류 보고가 꺼진 빌드가 조용히 나간다). 스크립트가 메인 체크아웃(또는 `TF_POSTHOG_XCCONFIG`)의 파일을 worktree로 복사하고, 없으면 `--check`가 FAIL한다. archive의 `Info.plist`에 `POSTHOG_API_KEY`(`phc_…`)가 없으면 중단한다(PAIDQA1120). 수동으로 먼저 복사해도 된다. 일부러 끄려면 `TF_ALLOW_NO_ERROR_REPORTS=1`.
- 빌드 번호는 레코드의 같은 트레인 최대값보다 커야 한다. `--check`는 저장소의 `CURRENT_PROJECT_VERSION`만 보므로 ASC 쪽 최대값은 `python3 Scripts/testflight/asc.py builds --app 6804921457`로 따로 본다.
- DerivedData: `/Volumes/BOKKICamWork`가 마운트돼 있으면 `/Volumes/BOKKICamWork/tf-derived`, 없으면 `/private/tmp/HZBLK92301-device-derived`(`TF_DERIVED_DATA`로 바꿈). 서명 빌드는 HFS+ 이미지가 필요하다([engineering-rules.md §6](engineering-rules.md)).
- 처리가 끝나면 스크립트가 빌드를 `BOKKI CAM Internal`에 할당하고 그룹 목록을 읽어 확인한 뒤 `verification.json`을 쓴다. **처리 대기 뒤에 스크립트가 멈추면**(타임아웃 등) 이어서 수동으로 한다:
  ```bash
  python3 Scripts/testflight/asc.py wait-valid --app 6804921457 --version N
  python3 Scripts/testflight/asc.py assign --group 6a07ae25-4122-4f8d-b215-16874a39683b --build <asc_build_id>
  python3 Scripts/testflight/asc.py group-builds --group 6a07ae25-4122-4f8d-b215-16874a39683b --limit 10
  ```
- 빌드 번호 올림은 별도 커밋 `Build N (TestFlight)`이다(`docs/engineering-rules.md` §12). 번호 기록 커밋은 사용자가 요청할 때만 한다.
- 스크립트의 exit 2는 사용 오류(옵션·설정 누락, 빌드 번호가 현재 이하)다. archive 삭제를 안전 검사가 막은 경우도 실패가 아니다.

| 옵션 | 동작 |
|---|---|
| `--check` | 점검만, 빌드 안 함 |
| `--dry-run` | 실행할 명령만 출력 |
| `--build N` | 빌드 번호 직접 지정(현재 값 이하면 거부) |
| `--build-only` | archive·export까지만. 업로드 안 함. **성공이어도 완료가 아니다** |
| `--keep` | 성공 뒤에도 `.xcarchive` 보존 |

## 순서

1. 빌드 번호 +1(`project.pbxproj`의 모든 `CURRENT_PROJECT_VERSION`, 개수 검증)
2. `xcodebuild archive`(Release, `generic/platform=iOS`) → archive의 번들 ID·빌드 번호·PostHog 토큰 재확인
3. `asc.py signing --archive … --ensure`(아카이브의 번들마다 App ID·App Store 프로파일 보장·설치)
4. `xcodebuild -exportArchive`(`destination: export`, `signingStyle: manual`, 프로파일 고정 매핑. ExportOptions는 매 실행 새로 만든다)
5. `xcrun altool --upload-app`
6. `asc.py wait-valid` → `asc.py assign` + `group-builds` readback → `verification.json`

## 완료 판정 — 네 가지가 모두 있어야 한다

| # | 판정 | 근거 파일 |
|---|---|---|
| 1 | `UPLOAD SUCCEEDED` + Delivery UUID | `upload.log` |
| 2 | ASC `processingState == VALID` | `wait-valid.log` |
| 3 | 내부 그룹 빌드 목록에 해당 빌드 번호 존재 | `group-builds.txt` |
| 4 | 영수증 생성 | `verification.json` |

`verification.json` 필드: `bundle_id`, `marketing_version`, `previous_build`, `build`, `app_store_connect_app_id`, `asc_build_id`, `delivery_uuid`, `ipa`, `archive`, `beta_group_id`, `beta_group_name`, `group_assign`, `processing_state`, `group_readback`, `git_head`, `git_dirty_paths`. `delivery_uuid`는 `asc_build_id`와 같은 UUID가 나온다. 다르면 `upload.log` 원문을 먼저 본다. `BUILD SUCCEEDED`·archive·export 성공은 완료가 아니다.

## 심사 제출 (사용자가 요청할 때만)

`release_setup.py build`는 연결 빌드와 심사 메모까지만 바꾼다. 제출은 App Store Connect API로 한다. `set -a; . Scripts/testflight.env; set +a` 뒤 Python에서 `asc.api("GET", path)`를 부른다(`asc.py`에 `api` 하위 명령은 없다).

1. 읽기: 버전이 `PREPARE_FOR_SUBMISSION`, 연결 빌드·심사 메모·가격, `GET /v1/reviewSubmissions?filter[app]=6804921457`에 `COMPLETE`가 아닌 제출이 없는지.
2. `POST /v1/reviewSubmissions`(platform `IOS`) → `POST /v1/reviewSubmissionItems`(그 제출 + 버전) → `PATCH /v1/reviewSubmissions/<id>` `submitted: true`.
3. 다시 읽어 제출·버전이 `WAITING_FOR_REVIEW`인지 확인한다. 상태 확인만 할 때는 `GET /v1/reviewSubmissions/<id>`와 `GET /v1/appStoreVersions/<버전 id>`.

항목 추가가 409 `ENTITY_STATE_INVALID`면 응답의 `meta.associatedErrors`를 읽는다. 11/29에는 중국 본토 규정 준수 2건(보안 평가, AI 생성·합성 콘텐츠) 미작성이었고, 웹의 앱 ▸ 앱 규정 준수에서 답했다. 법적 신고라 답은 사용자가 정한다. 항목 추가가 실패해도 빈 제출(`READY_FOR_REVIEW`)이 남으므로 새로 만들지 말고 그 제출에 항목을 넣는다.

## 새 버전 만들기 (사용자가 요청할 때만)

- `POST /v1/appStoreVersions`로 만든다. 현재 버전이 심사 대기 중이면 409 "You cannot create a new version of the App in the current state."로 거부되고 아무것도 바뀌지 않는다(12/2, 1.0.3 `WAITING_FOR_REVIEW`). 심사를 벗어난 뒤 다시 한다.
- 버전에는 `MARKETING_VERSION`이 같은 빌드만 연결된다. 새 버전이면 버전 값을 올린 빌드를 따로 올린다.

## 번들·레코드 제약

- 앱 레코드의 번들 ID는 읽기 전용이다(애플 코드 90055). 새 번들로 가려면 새 앱 레코드가 필요하고 레코드 생성은 API로 불가능(403)해 웹 UI(ASC ▸ Apps ▸ `+`)로만 만든다. 만든 뒤 `./Scripts/testflight/adopt-app.sh`로 연결한다. 베타 그룹은 앱 레코드에 종속이라 새 레코드면 그룹도 새로 만든다.
- 번들 ID를 바꾸면 iCloud 컨테이너(`iCloud.com.taption.shotguide`)·BGTask 식별자·컨트롤 kind·`CameraDiagnostics.containerIdentifier`가 함께 움직인다([shotguide-session-protocol.md](shotguide-session-protocol.md) 이름·식별자). 구 App ID의 컨테이너는 공개 API로 바꿀 수 없다.
- 서명은 Xcode 계정 로그인에 의존하지 않는다: `xcodebuild -exportArchive`는 API 키로 인증되지 않아 `No Accounts`로 죽으므로, API 키로 만든 App Store 프로파일을 고정 매핑한다. 무서명 IPA(`CODE_SIGNING_ALLOWED=NO`)는 TestFlight가 받지 않는다.

## 알려진 함정

- `asc.py`는 `testflight.env`를 먼저 읽어야 한다. 안 읽으면 `TF_ISSUER_ID is not set`으로 멈춘다.
- `asc.py builds` 출력은 번호순이 아니고 옛 트레인 번호(9094x 등)도 섞인다. 맨 위나 최댓값이 아니라 현재 트레인 번호와 비교한다.
- 빌드가 끝난 worktree에는 빌드 번호 변경이 남아 `git worktree remove`가 거부된다. 영수증을 `build/validation/TF<N>/`에 복사하고 `git status`로 번호 변경·로그뿐인지 확인한 뒤 `--force`로 지운다.
- `grep … | head -1`을 `pipefail`과 함께 쓰지 않는다(SIGPIPE 141로 `set -e` 종료). `grep -m1 … || true`를 쓴다.
- 명령을 문자열 변수로 만들지 않는다. 저장소 경로에 공백이 있어(`BOKKI CAM`) 쪼개진다. 함수로 감싼다.
- `destination: upload`·`signingStyle: automatic`으로 export하지 않는다(헤드리스에서 Xcode XPC·계정이 없어 실패). `ci/ExportOptions-AppStore.plist`·`ci/ExportOptions-AppStore-Manual.plist`는 낡았으니 그대로 쓰지 않는다.
- `method: app-store`는 폐기됐다. `app-store-connect`를 쓴다.
- `GET /v1/profiles`에는 `include=bundleId,certificates`가 필요하다. 없으면 "프로파일 없음"으로 오판한다.
- JWT는 raw r||s ES256이어야 한다(openssl DER 서명과 `altool --generate-jwt` 토큰은 REST에서 401). `asc.py`가 변환한다.
- 범위가 좁은 키는 `/v1/builds`가 404일 수 있다. `asc.py`는 `/v1/apps/<id>/builds`만 쓰고 버전 필터는 클라이언트에서 한다.
- 내부 그룹이 모든 빌드를 보는 경우(`hasAccessToAllBuilds=true`) 할당 POST는 422다. 실패가 아니라 이미 노출된 상태이므로 그룹 목록 readback으로 확인한다.
- 공유 DerivedData(`HZBLK92301`)를 쓰는 다른 `xcodebuild`가 있으면 preflight가 막는다.
- 이 Mac은 `OTHER_SWIFT_FLAGS='$(inherited) -disable-sandbox'`가 없으면 매크로 확장이 깨진다(스크립트에 포함).
- `Delivery UUID`는 `Delivery UUID:` 라벨에 앵커해 뽑는다(`upload.log` 1행은 altool 명령줄이라 맨 UUID 정규식은 `--apiIssuer` 값을 잡는다). 빌드 101–104의 `verification.json` `delivery_uuid`는 issuer ID로 오염돼 있다. 그 artifact는 `asc_build_id`와 `upload.log`로 판정한다.
- `sed -i`는 PATH의 toybox sed에서 쓰지 않는다. 치환은 python3로 한다.
