# LOC10C1008 — BOKKI CAM 스토어 현지화

2026-10-08 16:03:30 KST에 **1.0.3(17)**을 현지화 추가 후 재제출했습니다. 독립 API readback에서 출시 버전과 새 제출 모두 `WAITING_FOR_REVIEW`입니다. 공개 반영은 Apple 승인 후입니다.

사용자 수정 지시대로 영어권은 기존 `en-US` 공통이며 `en-GB`, `en-CA`, `en-AU`를 추가하지 않았습니다. 기본 언어도 `en-US`입니다. 다음 10개국·지역을 대상으로 8개 신규 언어를 추가했습니다.

| Locale | 대상 | 이름 |
|---|---|---|
| ja | 일본 | BOKKI CAM - マルチカメラ |
| zh-Hans | 중국 본토·싱가포르 | BOKKI CAM - 多摄像头相机 |
| zh-Hant | 대만·홍콩 | BOKKI CAM - 多鏡頭相機 |
| id | 인도네시아 | BOKKI CAM: Kamera Multi |
| ms | 말레이시아 | BOKKI CAM: Kamera Multi |
| vi | 베트남 | BOKKI CAM: Máy ảnh đa camera |
| th | 태국 | BOKKI CAM: กล้องหลายตัว |
| hi | 인도 | BOKKI CAM: कैमरा |

각 언어의 제목·부제·설명·키워드·프로모션 문구·지원/개인정보 URL과 수평 고정 대표 사진 **1장씩, 총8장**을 등록했습니다. 기존 한국어·미국 영어 정보 및 사진12장은 ID·순서·체크섬·파일명·규격 그대로 보존했습니다. 따라서 전체 locale은10개, 사진은20장입니다. 기존 한/영 사진에는 이전 `YYY CAM` 마케팅 문구가 남아 있으며, 이번 신규8장은 `BOKKI CAM`입니다.

제목30자·부제30자·키워드100자/100byte·프로모션170자·설명4000자 이내입니다. 새 사진은 모두 `APP_IPHONE_65`, **1242×2688 RGB PNG**, alpha 없음, 서버 `COMPLETE` 및 MD5 일치입니다. 기존 등록 사진에서 실제 앱 화면이 있는 y=660..<2240 영역을 그대로 사용했고8장 모두 원본과 픽셀 차이0입니다. 원본의 AI 작례·시뮬레이터 값·기기/모드별 지원 차이 안내는 현지어로 유지했습니다. 앱 UI 자체의 새8언어 번역을 배포한 것은 아닙니다.

사진의 이름 교체를 built-in imagegen으로 시도한 영어 시안은 UI가 다시 그려져 채택하지 않았습니다. 최종 사진은 원본 화면을 이미지 자산으로 쓰는 편집 가능한 native canvas 템플릿으로 제작했습니다. 원본 파일은 수정하지 않았습니다. 생성 시안은 `/Users/u_mo_c/.codex/generated_images/01a10cd8-3d5d-7e21-bc03-bc7331e18d99/exec-12bc1aba-8d9e-4b92-ac77-180fbfbb80a5.png`이며 스토어에 업로드하지 않았습니다. 시안 prompt는 원본 보존, `YYY CAM`→`BOKKI CAM`, 번호`01/01`, 나머지 영어 문구 유지였습니다.

심사 대기 제출 `e1367317-e1bf-477e-aa4f-d396dde63c38`은 심사 전 상태를 재확인한 뒤 회수했습니다. 현지화/사진 처리를 검증한 후 새 제출 `4ce3e64e-f73e-4b0e-91fe-56f548b03cb0`으로 제출했습니다. 버전ID `1b13ffbd-7e29-4a09-a338-6057e63c680b`, buildID `4b3ded30-7ff2-4701-9f4f-8f860983461a`, build17 `VALID`를 유지했습니다. HealthKit 삭제 메모 등 심사 정보 SHA와 `AFTER_APPROVAL` 출시 설정도 유지했습니다. 대상10개국·지역은 모두 판매 설정 `available=true`이며 미출시 상태입니다. 지역/가격 설정은 변경하지 않았습니다.

처음 일본어 AppInfoLocalization을 생성하자 Apple이 버전 locale의 빈 레코드를 자동 생성했습니다. 이어진 POST의409 duplicate 응답 후 GET으로 빈 필드를 확인해 PATCH했습니다. 기존 자료를 지우거나 동일 locale을 중복 생성하지 않았습니다. mutation helper는 완료 상태에서 재실행하지 마세요.

- [입력 메타데이터](metadata.json) · [사진 manifest](asset-manifest.json) · [서버 검증](verification.json)
- [실행 명령](commands.txt) · [등록 결과 모음](readback-gallery.jpg)
- 대표 사진: `screenshots/bokki-cam-<locale>-01-horizon.png`
- 재생성: 이 폴더를 대상으로 `python3 serve_preview.py <이 폴더의 절대 경로>` 실행 후 localhost8876의 `preview.html`에서 **Save all 8 PNGs locally**. 출력은 대상 폴더 `rendered/`입니다. 원본 참조 `source-screenshots/en-01-horizon.png`를 함께 보존합니다.
- 원본 응답·업로드 근거: `/private/tmp/SG2801-devlogs/LOC10C1008/`. 비밀키/JWT·업로드 서명 URL은 문서에 기록하지 않습니다.

이번 요청의 바이너리 빌드·TestFlight 업로드·실기기 설치·실행·데이터 작업·Git commit/push는0입니다. 기존 미커밋 자동접사/Auto 배지 변경과 실기기 데이터 수락 대기는 계속 별도입니다.

기준: [Apple 지역별 스토어 언어](https://developer.apple.com/help/app-store-connect/reference/app-information/app-store-localizations), [locale shortcode](https://developer.apple.com/documentation/appstoreconnectapi/managing-metadata-in-your-app-by-using-locale-shortcodes), [사진 규격](https://developer.apple.com/help/app-store-connect/reference/app-information/screenshot-specifications), [자산 업로드·처리 검증](https://developer.apple.com/documentation/appstoreconnectapi/uploading-assets-to-app-store-connect), [심사 제출 회수](https://developer.apple.com/help/app-store-connect/manage-submissions-to-app-review/remove-a-submission-from-review).
