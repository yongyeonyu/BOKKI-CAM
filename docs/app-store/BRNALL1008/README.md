# BRNALL1008 — BOKKI CAM 전체 표시 브랜드 정리

사용자 요청: “BOKKI CAM으로 전부 변경. 사진 설명 앱 아이디 등등”. 변경 가능한 스토어/앱 브랜드 표시와 Developer App ID의 이름을 반영했습니다.

최종 서버 확인: **2026-10-08 18:29:17 KST**, **1.0.3(18)**, 버전 `WAITING_FOR_REVIEW` · 심사 `WAITING_FOR_REVIEW`. 제출 18:11:05 KST, review `1dcd4968-91ba-49cd-9f55-62bade63ce92`, build `e2c37aae-6d88-4686-b6be-da7ce20bd4a5`. 승인/공개 완료는 아닙니다. 기존 AFTER_APPROVAL 설정을 유지했습니다.

## 반영한 내용

- 한국어/영어 사진 12장의 상단 YYY CAM을 BOKKI CAM으로 교체. 사진·실제 앱 UI·기능 설명·AI 예시 사진/시뮬레이터 수치 고지·원래 순서는 보존했습니다.
- 다른 8개 언어 사진은 이미 BOKKI CAM이므로 ID/MD5까지 그대로 유지. 전체 20장 서버 COMPLETE/MD5/순서/1242×2688 확인, Vision OCR에서 모든 이미지의 BOKKI 표기와 이전 브랜드 부재 확인.
- 전체 10개 언어의 제목·부제·설명·프로모션·지원/마케팅/개인정보 URL은 이미 BOKKI CAM입니다. 현재 값/ID를 그대로 보존하고 이전 브랜드 부재를 다시 검증했습니다. 영어권은 en-US를 공통으로 사용합니다.
- Developer App ID 4개의 표시 이름을 BOKKI CAM / BOKKI CAM Controls / BOKKI CAM Camera / BOKKI CAM Watch로 변경. 실제 bundle identifier와 App ID resource ID, 기능/권한은 보존했습니다.
- 기존 Internal 그룹을 **BOKKI CAM Internal**로 이름만 변경. 동일한 ID `6a07ae25-4122-4f8d-b215-16874a39683b`, 기존 빌드133개와 테스터1명 보존. 현재134개이며 새18과 이전17이 그룹 화면에서 “테스트 중”입니다. 새18의 TestFlight 클라이언트 설치를 확인한 것은 아닙니다. 테스터 화면의 설치 보고는17이었습니다.
- 앱 권한/백그라운드 처리 번역의 ShotGuide 6곳, Photos 접근 안내, iCloud 안내, 사진·영상 Software 정보, 앱/확장 CFBundleName을 BOKKI CAM으로 수정. 기존 localizable lookup key·타깃/모듈·앨범/저장파일·큐/설정 식별자는 데이터 호환을 위해 유지했습니다.
- 현재 승인된 개발 소스의 자동 접사/꽃 아이콘 제거와 Auto 배지 제거도 새18에 포함했습니다. 해당 실기기 미완료 수락은 temp.md MACAUT1008/APRICO1008/BNM8C2R5D7에 계속 남아 있습니다.

| Locale | App Store 이름 | 사진 |
| --- | --- | --- |
| ko | BOKKI CAM | 6 |
| ms | BOKKI CAM: Kamera Multi | 1 |
| vi | BOKKI CAM: Máy ảnh đa camera | 1 |
| hi | BOKKI CAM: कैमरा | 1 |
| zh-Hant | BOKKI CAM - 多鏡頭相機 | 1 |
| ja | BOKKI CAM - マルチカメラ | 1 |
| id | BOKKI CAM: Kamera Multi | 1 |
| zh-Hans | BOKKI CAM - 多摄像头相机 | 1 |
| th | BOKKI CAM: กล้องหลายตัว | 1 |
| en-US | BOKKI CAM | 6 |

## 앱 식별자

숫자 App Store ID **6804921457**, bundle ID **com.taption.shotguide**, SKU **COM_TAPTION_SHOTGUIDE_2026**는 그대로입니다. Apple은 앱 등록 후 SKU/숫자 ID, 첫 빌드 업로드 후 bundle ID 변경을 허용하지 않습니다. 새 앱을 등록하거나 기존 업데이트/데이터 연결을 바꾸지 않았습니다.

- [Apple App information](https://developer.apple.com/help/app-store-connect/reference/app-information/app-information)
- [App ID 표시 이름 수정 API](https://developer.apple.com/documentation/appstoreconnectapi/patch-v1-bundleids-_id_)

## 빌드/검증

Release archive102.420초 · export15.509초 · upload91.050초, 모두 exit0. 실제 포함된 앱/Controls/Lock Screen capture 3bundle의 1.0.3(18), BOKKI CAM 표시명/CFBundleName, strict deep codesign, HealthKit/CareKit 링크/entitlement/usage 부재 확인. Watch는 소스와 Developer App ID 표시 이름만 점검했고 archive에 포함되어 있지 않습니다.

컴파일된 en332/ko336 안내 값에 이전 브랜드0, 소스262파일 freeze/drift0, git diff --check PASS. 디바이스 도구 작업/설치/촬영/Photos 삭제0, 새 simulator/runtime0, Git commit/push0. 사용자의 변경분·설정/앨범/기존 큐·과거 archive/IPA·실행 당시 증거를 보존했습니다. 실기기 화면/저장 Software 태그의 동작 검증은 이번 범위에서 실행하지 않았습니다.

심사 연락처/로그인 설정과 출시 방식은 동일합니다. HealthKit 삭제 메모를 유지하고 빌드18의 현재 설명으로 갱신했습니다. 대기 중이던4ce3 제출을 회수한 뒤 동일한1.0.3 버전에18을 선택하여 위의 새review에 제출했습니다.

## 명령/산출물

- `commands.txt`, `api-commands.jsonl`: 실제 실행 명령/메타데이터 mutation 기록. 비밀키/서명 URL/개인 심사 연락처는 포함하지 않습니다. **이미 실행한 업로드·교체·심사 제출을 반복하지 않습니다.**
- `verification.json`, `store-brand-verification.json`, `asset-manifest.json`, `compiled-brand-verification.json`, `archive-verification.json`, `ipa-verification.json`, `preservation.json`: 서버/원본 pixel/바이너리 검증.
- `screenshots/` 교체PNG12개, `source-screenshots/` 비교용 원본12개. 다른8개 최종PNG는 `../LOC10C1008/screenshots/`에 있습니다.
- `preview.html`와 `serve_preview.py`: localhost8876에서 네이티브 canvas 브랜드 텍스트 편집/내보내기. 원본 래스터를 AI로 다시 생성하지 않았습니다. 변경 영역은 `(154,88,420,72)`이고 그 밖의 픽셀은 모두 동일합니다.
- 실제 App Store Connect 화면 `store-summary.jpg`, `testflight-builds.jpg`, `testflight-testers.jpg`. 개인정보가 있는 계정 헤더/테스터 행은 crop에서 제외했습니다.
- `/private/tmp/SG2801-devlogs/BRNALL1008/`: secure helper, before/after/private readback, OCR 결과, 실행 로그. 새로운 작업에서는 현재 상태/소스를 다시 읽고 새 ID를 사용합니다.
- archive `/private/tmp/SG2801-devlogs/BRNALL1008/BOKKI-CAM-1.0.3-18.xcarchive`
- IPA `/private/tmp/SG2801-devlogs/BRNALL1008/export/ShotGuide.ipa` (내부 product filename 보존), SHA256 `69dd3dfccfc71f9c37bca6269cd7d84843e18c3f63211b8fd006910b3a70e52e`.

기존 조회 목록의 순서 변화는 ID별 비교로 처리했습니다. COMPLETE 직후 체크섬/크기가 아직0인 응답은 전체 readback이 준비될 때까지 기다린 뒤 원본을 교체했습니다. 과거1.0.0(18)은 버전까지 대조하여 제외했습니다. 빌드 교체 후 자동으로 바뀐 PREPARE_FOR_SUBMISSION 상태는 회수/선택 영수증을 대조하고 제출했습니다. 중복 upload/새 앱 등록/기존 원본 손실은 없습니다.
