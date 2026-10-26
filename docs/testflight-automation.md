# TestFlight 자동 빌드업 (TFCFG1024A)

"테스트플라이트 연결해서 빌드업해" 한 마디로 빌드 번호 증가 → Release archive → IPA export →
업로드 → App Store Connect 처리 대기 → 내부 그룹 노출 확인까지 수행하는 구성이다.
기존 규칙 `TFINT82901`(완료 빌드는 항상 `BOKKI CAM Internal`에 추가·readback)을 실행하는 절차이기도 하다.

## 구성 파일

| 파일 | 역할 |
|---|---|
| `Scripts/testflight.env` | Issuer ID·Key ID·Team ID·번들·그룹 등 **비밀값 없는 설정 한 곳** |
| `Scripts/testflight/asc.py` | App Store Connect REST 헬퍼(JWT 직접 서명, 외부 패키지 없음). `signing` 하위 명령이 App ID·프로파일을 멱등하게 보장한다 |
| `Scripts/testflight/adopt-app.sh` | 새 앱 레코드에 파이프라인을 연결한다 — `TF_APP_ID` 해석, 내부 그룹 재사용/생성, `testflight.env`에 두 값 기록 |
| `Scripts/testflight_release.sh` | 오케스트레이터(preflight → 빌드번호 → archive → export → upload → 검증) |
| `.workbuddy-ai/skills/testflight-buildup/SKILL.md` | 요청 문구 → 실행 절차 트리거 |
| `build/testflight/<stamp>/` | 실행 로그·IPA·`verification.json` (git 무시) |

## 인증 정보

| 항목 | 값 | 비밀 여부 |
|---|---|---|
| Issuer ID | `229c124e-7477-462c-b3f0-3180eb81ff25` | 식별자(비밀 아님) |
| Key ID | `AGB82JKGT3` | 식별자(비밀 아님) |
| Team ID | `4FWG8XXYM7` | 식별자(비밀 아님) |
| 서명 키 | `~/.appstoreconnect/private_keys/AuthKey_AGB82JKGT3.p8` | **비밀** — 저장소 밖에만 둔다 |

- 키 파일 이름은 반드시 `AuthKey_<KEY_ID>.p8`이어야 한다. 이름이 다르면 `altool`이 찾지 못한다.
- 스크립트는 키가 저장소 안에 있으면 **거부**한다. 권장 권한은 `600`.
- Issuer ID/Key ID는 `Scripts/testflight.env`에서 오고, 같은 이름의 환경변수로 덮어쓸 수 있다
  (`TF_ISSUER_ID`, `TF_KEY_ID`, `TF_TEAM_ID`, `TF_BUNDLE_ID`, `TF_APP_ID`, `TF_KEY_DIR`,
  `TF_DERIVED_DATA`, `TF_VALID_TIMEOUT`, `TF_SIGNING_CERT_ID`).
- 키 회전 시: 새 키를 같은 디렉터리에 두고 `Scripts/testflight.env`의 `TF_KEY_ID`만 바꾼다.
- **배포 서명 인증서**는 `TF_SIGNING_CERT_ID`로 고정한다(비우면 계정의 첫 `DISTRIBUTION` 인증서).
  현재 사용: `VB6BC8HL7Y` = `Apple Distribution: Yongyeon Yu (4FWG8XXYM7)`.
  프로파일은 이 인증서로만 만들고 재사용하므로, 인증서가 만료되면 새 인증서 ID를 넣고
  한 번 다시 실행하면 프로파일이 새로 만들어진다.

## 트리거 흐름

```
사용자: "테스트플라이트 연결해서 빌드업해"
   │
   ├─ 스킬 testflight-buildup 로드 (AGENTS.md TFCFG1024A)
   ├─ ./Scripts/testflight_release.sh --check
   │     └─ FAIL이면 여기서 멈추고 사유만 보고 (빌드 시작 안 함)
   └─ ./Scripts/testflight_release.sh
         1. 빌드 번호 +1 (8개 구성 전부, 치환 검증)
         2. xcodebuild archive (Release, generic/platform=iOS)
         3. archive의 번들 ID·빌드 번호 재확인 (불일치 시 중단)
         4. asc.py signing --ensure  (아카이브의 번들 → App ID·App Store 프로파일 보장·설치)
         5. xcodebuild -exportArchive (destination: export, manual 서명 고정)
         6. xcrun altool --upload-app
         7. asc.py wait-valid  (processingState == VALID)
         8. asc.py assign + group-builds readback
         9. verification.json 기록
```

## 실행 옵션

```bash
./Scripts/testflight_release.sh --check      # 점검만, 빌드 안 함
./Scripts/testflight_release.sh --dry-run    # 실행할 명령만 출력
./Scripts/testflight_release.sh              # 전체 실행
./Scripts/testflight_release.sh --build 50   # 빌드 번호 직접 지정
./Scripts/testflight_release.sh --build-only # archive·export까지만, 업로드 안 함
./Scripts/testflight_release.sh --keep       # 성공 후에도 .xcarchive 보존
```

`--build-only`는 업로드 이전 단계에서 멈추는 진단용 경로다. 앱 레코드가 없어 업로드가 불가능한
상태에서 "서명·export가 되는지"만 따로 확인할 때 쓴다. **이 옵션의 성공은 완료가 아니다**
(위 네 가지 검증을 하나도 충족하지 않는다).

## 검증 절차 — 네 가지가 모두 있어야 완료

| # | 판정 | 근거 파일 |
|---|---|---|
| 1 | `UPLOAD SUCCEEDED` + Delivery UUID | `upload.log` |
| 2 | ASC `processingState == VALID` | `wait-valid.log` |
| 3 | 내부 그룹 빌드 목록에 해당 빌드 번호 존재 | `group-builds.txt` |
| 4 | 영수증 생성 | `verification.json` |

`verification.json` 필드: `bundle_id`, `marketing_version`, `previous_build`, `build`,
`app_store_connect_app_id`, `asc_build_id`, `delivery_uuid`, `ipa`, `archive`, `beta_group_id`,
`group_assign`, `processing_state`, `group_readback`, `git_head`, `git_dirty_paths`.

`delivery_uuid`는 `upload.log`의 `Delivery UUID:` 값을 그대로 옮긴다. 이 값은 ASC가 그 업로드에
부여한 식별자로, 실제로는 `asc_build_id`와 같은 UUID가 나온다. 두 필드가 다르면 `upload.log`
원문을 먼저 확인한다(아래 함정의 오염 사례 참고).

**`BUILD SUCCEEDED`·archive 성공·export 성공은 완료가 아니다.** 업로드와 처리 대기, 그룹 노출까지
확인한 경우에만 완료로 보고한다.

## ASC 앱 레코드 — **해결됨 (TFREV1026A, 2026-10-26)**

`MIGRATE1024A`가 번들 ID를 `com.bokkiyaw.cam`으로 옮기면서 파이프라인이 끊겼다. 계정의 앱
레코드는 `6804921457` 하나뿐이고, **앱 레코드의 번들 ID는 읽기 전용**이라(아래 90055) 새
번들로는 그 레코드에 붙지 않는다. 두 갈래 중 **번들 ID를 기존 레코드에 맞추는 쪽**을 택했다 —
새 레코드를 만들면 TestFlight 빌드 168개·테스터 그룹·1.0.3 심사 트레인을 버려야 한다.

| 항목 | 값 |
|---|---|
| 앱 레코드 | `6804921457` (`BOKKI CAM`, SKU `COM_TAPTION_SHOTGUIDE_2026`) |
| 번들 ID | `com.taption.shotguide` (+ `.capture`·`.controls`·`.watchkitapp`·`.tests`·`.uitests`) |
| iCloud 컨테이너 | `iCloud.com.taption.shotguide` |
| 내부 그룹 | `BOKKI CAM Internal` (`6a07ae25-…`, 이 레코드 소유) |
| 최초 업로드 | 1.0.3 (105) · 2026-10-26 · `88b027b8-cd7f-4183-80fc-9d9359543a68` |

`--check`는 이제 `[PASS] app record for com.taption.shotguide is 6804921457`로 나온다.

### 왜 레코드 쪽을 못 고치나 — 애플이 거부한다 (코드 90055)

기존 레코드 `6804921457`은 **이름이 이미 `BOKKI CAM`**이고 번들 ID만 `com.taption.shotguide`다.
그래서 "새로 만들지 말고 이걸 고치면 되지 않나"가 자연스러운 질문인데, **불가능하다**:

- `apps` 리소스에 `bundleId` 관계가 없다. `PATCH /v1/apps/<id>`에 `relationships.bundleId`를 넣으면
  `409 … 'bundleId' is not a relationship on the resource 'apps'`. 즉 번들 ID는 생성 시 고정되는
  **읽기 전용 속성**이다(빈 attributes PATCH는 200이므로 UPDATE 권한 문제가 아니다).
- 기존 레코드를 직접 지정해 업로드를 검증하면(`altool --validate-app --apple-id 6804921457`)
  애플 서버가 이렇게 답한다:
  ```
  This bundle is invalid. The bundle identifier cannot be changed from the current value,
  'com.taption.shotguide'. If you want to change your bundle identifier, you will need to
  create a new application in App Store Connect. (90055)
  ```
- 즉 웹 UI에서도 번들 ID는 바꿀 수 없고, 애플이 안내하는 유일한 경로가 **새 애플리케이션 생성**이다.

### 되돌릴 때 번들 ID만 바꾸면 안 된다 — 컨테이너가 함께 움직인다

프로파일은 **구 App ID로** 발급되고, 그 App ID에는 `iCloud.com.bokkiyaw.cam` 컨테이너가 붙어
있지 않다. entitlements가 새 컨테이너를 요구하면 export 서명에서 막히므로, 컨테이너도 함께
되돌린다. `TFREV1026A`가 손댄 곳(전부 `com.taption.shotguide` 기준으로 복원):

- `BOKKI CAM.xcodeproj/project.pbxproj` — `PRODUCT_BUNDLE_IDENTIFIER` 6종과 `WK_COMPANION_APP_BUNDLE_IDENTIFIER`
- `ShotGuide/ShotGuide.entitlements` — iCloud/ubiquity 컨테이너
- `ShotGuide/Info.plist` — `NSUbiquitousContainers` 키
- `ShotGuide/CameraDiagnostics.swift` — `containerIdentifier` (entitlements와 어긋나면 로그가 안 쌓인다)
- BGTask 식별자 2개, 컨트롤 kind, `ci/ExportOptions-AppStore-Manual.plist`,
  `Scripts/run_shotguide_ui_reliability.sh`, `Scripts/testflight.env`

**빌드 번호 하한**: 이 레코드의 1.0.3 트레인은 이미 104까지 올라가 있다. 같은 트레인에
낮은 번호를 올리면 애플이 거부하므로 105부터 시작한다.

### 새 레코드를 만드는 쪽을 택한다면 (지금은 쓰지 않음)

새 번들(`com.bokkiyaw.cam`)로 가려면 레코드 생성이 필요하고, 그건 API로 불가능하다(403
`The resource 'apps' does not allow 'CREATE'`). 웹 UI 절차는 이렇다:

0. (이름이 거부될 때만) 기존 `6804921457` 레코드 이름을 `BOKKI CAM Legacy`로 바꾼다 —
   앱 이름은 플랫폼 내 유일하므로 같은 이름으로는 새 레코드가 만들어지지 않는다.
1. App Store Connect ▸ Apps ▸ `+` ▸ New App
2. 플랫폼 iOS, 번들 ID `com.bokkiyaw.cam` 선택, 이름 `BOKKI CAM`, 기본 언어, SKU
   (예: `COM_BOKKIYAW_CAM_2026`) 입력
3. `./Scripts/testflight/adopt-app.sh` — 레코드를 찾아 `TF_APP_ID`를 쓰고, 내부 그룹이 없으면
   만들고 있으면 재사용해 `TF_BETA_GROUP_ID`를 갱신한다. 레코드가 아직 없으면 exit 3으로
   아무것도 바꾸지 않는다.
4. `./Scripts/testflight_release.sh --check`가 모두 `[PASS]`인지 확인

**베타 그룹은 앱 레코드에 종속된다.** `BOKKI CAM Internal`(`6a07ae25-…`)은 `6804921457`
소유라서 새 레코드의 빌드에 붙일 수 없다. 새 레코드를 만들면 3번이 그 앱의 내부 그룹을
새로 만들고 `TF_BETA_GROUP_ID`를 바꾼다.

### 두 번째 차단 요인 — Xcode에 Apple ID 미로그인 → **해결됨(프로파일 고정 서명)**

아래 오류문의 번들은 2026-10-24 당시 값(`com.bokkiyaw.cam*`)이다. 지금은 `com.taption.shotguide*`이며,
원인과 해결 방식은 번들과 무관하게 그대로다.

앱 레코드와 무관하게, archive는 성공하지만 export가 실패하는 것이 실측으로 확인됐다
(`--build-only`, 9분 10초, exit 70):

```
error: exportArchive No Accounts
  Add a new account in Accounts settings.

error: exportArchive No profiles for 'com.bokkiyaw.cam' were found
error: exportArchive No profiles for 'com.bokkiyaw.cam.controls' were found
error: exportArchive No profiles for 'com.bokkiyaw.cam.capture' were found

** EXPORT FAILED **
```

- 원인: `xcodebuild -exportArchive`는 `altool`과 **다른 자격 증명 경로**를 쓴다. `altool`은
  API 키(`AuthKey_*.p8`)로 인증되지만, export 단계는 **Xcode에 로그인된 Apple ID 계정**을 요구한다.
  `defaults read com.apple.dt.Xcode DVTDeveloperAccountManagerAppleIDLists`가 빈 배열이었다.
- **더 깊은 원인**: 확장 앱 ID `com.bokkiyaw.cam.controls` / `.capture`가 개발자 포털에
  **아예 등록돼 있지 않았다**. 자동 서명은 Xcode 계정이 있어야 이걸 만들어 주므로,
  계정이 없으면 프로파일을 만들 방법 자체가 없었다.
- 해결: **Xcode에 계정을 만들지 않고**, API 키로 App Store 프로파일을 직접 생성해 고정 서명한다.
  - App ID 등록(`POST /v1/bundleIds`)과 프로파일 생성(`POST /v1/profiles`)은 API 키로 가능하다
    (403이 아니라 409 검증 오류가 돌아오는 것으로 권한 확인). 앱 레코드 CREATE만 403으로 막힌다.
  - `asc.py signing --ensure`가 **아카이브에 실제로 들어 있는 번들**을 읽어 App ID·프로파일을
    보장하고, 내려받아 로컬 프로파일 디렉터리에 설치한다. 멱등이라 재실행해도 기존 것을 재사용한다.
  - export는 `signingStyle: manual` + `provisioningProfiles` 매핑으로 고정한다.
    `-allowProvisioningUpdates`는 export에서 뺀다(계정이 없으므로 시도할 대상이 없다).
- 실측 결과(수정 후): `** EXPORT SUCCEEDED **`, IPA 22MB.
  - `Authority=Apple Distribution: Yongyeon Yu (4FWG8XXYM7)`, `TeamIdentifier=4FWG8XXYM7`
  - 앱·확장 2개 모두 동일 인증서, 각자 `embedded.mobileprovision` = 해당 App Store 프로파일
  - `get-task-allow=false`(배포 서명), `beta-reports-active=true`(TestFlight 활성)
  - iCloud 컨테이너 환경 `Production`, GPU 지속처리 entitlement 보존
- 서명을 우회하는 방법은 쓰지 않는다. `CODE_SIGNING_ALLOWED=NO` 같은 무서명 IPA는
  TestFlight가 받지 않으므로, "빌드가 됐다"는 착시만 만든다.

**정리: 계정 레벨 작업은 남아 있지 않다.** 레코드(`6804921457`)·내부 그룹·서명 프로파일이 모두
같은 번들(`com.taption.shotguide`)로 맞춰져 있고, 2026-10-26에 1.0.3(105)를 그 레코드에 올려
VALID·그룹 노출까지 확인했다. 새 번들로 갈 경우에만 앱 레코드 CREATE(웹 UI 전용, API는
`403 … 'apps' does not allow 'CREATE'`)가 다시 필요하다.
서명 쪽은 위 방식으로 이미 해결되어 **Xcode 계정 로그인이 필요 없다.**

## 번들 ID는 이제 저장소에 고정되어 있다 (TFREV1026A, 2026-10-26)

2026-10-24에는 새 레코드를 만들 수 없어서 **빌드 산출물에만** 구 번들을 입히고 저장소는 새
번들을 유지하는 방식으로 build 100~104를 올렸다(업로드 후 백업으로 복원). 그 우회는 폐기했다.
지금은 저장소 자체가 `com.taption.shotguide`이고, 그것이 앱 레코드 `6804921457`과 일치한다.
따라서 업로드 전에 번들 ID를 바꾸는 단계가 없고, 백업·복원 절차도 필요 없다.

남는 제약은 하나다:

- **iCloud 컨테이너는 번들에 종속**이다. 구 App ID는 `iCloud.com.taption.shotguide`만 인정하므로
  entitlements·Info.plist·`CameraDiagnostics`가 같은 값을 써야 한다. 컨테이너 연결은 공개
  API로 바꿀 수 없다(`bundleIdCapabilities`는 `GET_COLLECTION`이 막혀 있고 settings에도
  컨테이너가 없다). 새 컨테이너를 쓰려면 포털에서 구 App ID에 그 컨테이너를 붙여야 한다.
- 빌드 번호는 **레코드의 같은 트레인 최대값보다 커야** 한다. 1.0.3 트레인의 최대값은 104였고,
  105가 그 다음이다. `--check`는 저장소의 `CURRENT_PROJECT_VERSION`만 보므로 ASC 쪽 최대값은
  `asc.py builds --app 6804921457`로 따로 확인한다.

## 알려진 함정

- **`grep … | head -1`을 `pipefail`과 함께 쓰지 않는다.** `head`가 먼저 끝나면 `grep`이 SIGPIPE(141)로
  죽고, 파이프라인 상태가 실패가 되어 `set -e`가 스크립트를 종료한다. 실제로 첫 업로드가 성공한 직후
  검증 단계가 통째로 누락된 원인이었다. `grep -m1 … || true`를 쓴다.
- **`ASC="python3 $SCRIPT_DIR/asc.py"`처럼 명령을 문자열로 만들지 않는다.** 이 저장소 경로에 공백이
  있어(`BOKKI CAM`) 단어가 쪼개지고 스크립트가 조용히 실행되지 않는다. 함수로 감싼다.
- **`destination: upload`를 쓰지 않는다.** `xcodebuild -exportArchive`의 upload 경로는 헤드리스에서
  Xcode XPC 서비스가 없어 `No Accounts with App Store Connect Access` / `Connection init failed (error 3)`로
  실패한다. `ci/ExportOptions-AppStore.plist`가 이 설정이라 그대로 쓰면 안 된다.
  스크립트는 `destination: export` + `altool` 조합을 쓴다.
- **자동 서명(`signingStyle: automatic`)으로 export하지 않는다.** 자동 서명은 Xcode에 로그인된
  Apple ID를 요구하고, 없으면 `No Accounts`로 죽는다. 게다가 확장 앱 ID가 포털에 없으면
  프로파일을 만들 방법 자체가 없다. 스크립트는 **API로 만든 App Store 프로파일을 고정 매핑**한다
  (`signingStyle: manual`). 이 방식은 Xcode 계정 없이 동작하고, 매 실행이 같은 서명을 재현한다.
- **낡은 수동 프로파일 plist를 쓰지 않는다.** `ci/ExportOptions-AppStore-Manual.plist`의
  프로파일 UUID 4개는 현재 계정에 존재하지 않는다. 스크립트는 매 실행 시 아카이브 내용을 읽어
  ExportOptions를 새로 만든다.
- **`GET /v1/profiles`에는 `include=bundleId,certificates`가 필요하다.** 없으면 응답에 관계가
  빠져서 "프로파일이 없다"고 잘못 판정한다(실제로 이 함정에 걸려 한 번 오판했다).
- **`method: app-store`는 폐기됐다.** Xcode가 `app-store-connect`로 바꿔야 한다고 경고한다.
  스크립트는 처음부터 `app-store-connect`를 쓴다.
- **빌드 번호 중복은 거부된다.** 스크립트가 현재 값+1로 올리고, 치환 후 새 값 개수와 잔여 옛 값
  개수를 검사해 8개 구성 전체에 적용됐는지 확인한다.
- **JWT는 raw r||s 서명이어야 한다.** openssl은 DER을 내보내고, DER 토큰은 자격 증명이 모두 맞아도
  `401 NOT_AUTHORIZED`가 된다. `asc.py`가 DER을 raw로 변환한다.
  `xcrun altool --generate-jwt`가 만든 토큰은 REST에서 거부되므로 쓰지 않는다.
- **스코프가 좁은 키**는 `/v1/builds` 같은 전역 라우트에서 404가 날 수 있다.
  `asc.py`는 `/v1/apps/<id>/builds`만 쓰고 버전 필터는 클라이언트에서 한다
  (이 라우트는 `filter[version]`·`sort`를 400으로 거부한다).
- **내부 그룹이 모든 빌드를 보는 경우**(`hasAccessToAllBuilds=true`) 할당 POST는 422가 난다.
  실패가 아니라 이미 노출된 상태이므로, 그룹 빌드 목록 readback으로 확인한다.
- **공유 DerivedData**는 `/private/tmp/HZBLK92301-device-derived` 하나만 쓴다.
  다른 `xcodebuild`가 돌고 있으면 preflight가 막는다.
- **매크로 플러그인**: 이 Mac은 `OTHER_SWIFT_FLAGS='$(inherited) -disable-sandbox'`가 없으면
  매크로 확장이 깨져 수백 개 오류가 난다. 스크립트에 포함되어 있다.
- **`Delivery UUID`는 라벨에 앵커해서 뽑는다.** `upload.log` 1행은 altool 명령줄이라
  `--apiIssuer <uuid>`가 들어 있다. 맨 UUID 정규식으로 첫 매칭을 잡으면 **API issuer ID**를
  Delivery UUID로 기록한다. 2026-10-25 이전 스크립트가 그랬고, **빌드 101–104의
  `verification.json`은 `delivery_uuid`가 `229c124e-…`(issuer)로 오염**되어 있다.
  해당 artifact의 완료 근거는 `asc_build_id`와 `upload.log`의 `Delivery UUID:` 줄로 판정한다.
  수정 후 코드는 `Delivery UUID: *<uuid>`로 매칭한 뒤 `${VAR##*: }`로 접두를 제거한다.
- **번들 ID 복원 카운트는 occurrence 기준으로 센다.** `grep -c`는 *줄* 수라 pbxproj가 14로
  나오지만 실제 치환 대상은 16개다(한 줄에 두 번 나오는 항목이 있다). `grep -o … | wc -l`로
  세야 하며, entitlements는 2개다. 복원 검증은 `16 / 2`가 정상값이다.
