# 고객지원·개인정보처리방침 문안 (통합 보관)

DOCS1024A (2026-10-24): 별도 정적 사이트 저장소 `yyy-cam-support/`를 정리하며, 그 안에만 있던 고객지원 FAQ와 개인정보처리방침 문안을 이 문서로 옮겼습니다. 원본 폴더는 휴지통으로 이동했고, 그 뒤 휴지통이 비워져 **원본은 복구할 수 없습니다**(원격 저장소도 없었습니다). 따라서 **이 문서가 문안의 유일한 사본**이며, 사이트를 다시 게시하려면 이 문서를 기준으로 정적 페이지를 새로 만들어야 합니다. 사이트 아이콘 이미지(1024×1024 PNG)는 함께 사라졌으므로 앱 아이콘에서 다시 내보내야 합니다.

NAMEFIX1024A (2026-10-24, 사용자 결정): 원본 사이트의 제목·본문·mailto 제목은 모두 옛 이름 `YYY CAM`이었고, 앱 이름은 `BOKKI CAM`입니다. 사용자가 **`BOKKI CAM`으로 치환**하기로 결정했으므로, 이 문서의 문안은 치환을 반영한 배포용 최종본입니다. 원본 표기와의 차이는 §6에 정리했습니다.

MAILFIX1024A (2026-10-24, 사용자 요청): 문의 메일 주소를 이전 개인 주소에서 **`support@bokkiyaw.com`**으로 전면 교체했습니다(문서 내 7곳, mailto 링크 포함). 방침 5항·영어 Support 절의 "Gmail" 표기도 공식 주소 기준 문구로 바꿨습니다. 교체 위치는 §8에 정리했습니다.

## 1. 원본 사이트 구성

| 경로 | 내용 |
|---|---|
| `dist/index.html` | 고객지원 페이지. 한국어 FAQ 5문항 + 영어 요약 5절, 이메일 문의 카드, 푸터의 개인정보 링크 |
| `dist/privacy/index.html` | 개인정보처리방침. 한국어 7개 항목 + 영어 7개 항목, 시행일 2026-09-27 |
| `dist/style.css` | 공통 스타일. 라이트 배경 `#f6f8fc`, 본문색 `#11151d`, 강조 `#1253d6`, 상단 다크 헤더 `#101217`, 본문 최대 폭 1120px, 지원 페이지는 본문+문의 카드 2단(`minmax(0,1fr) 290px`) |
| `dist/icon.png` | 1024×1024 사이트 아이콘(990,431바이트). 현재 앱 `AppIcon.png`와 동일 파일은 아님 |
| `.openai/hosting.json` | 정적 배포 설정. `"static": {"directory": "dist"}`, `project_id` `appgprj_6ab9294761908191979af86a7bc27ea7` |

- Git: 로컬 저장소, 원격 없음. HEAD `95a8cf1` "Update Site source". 정리 시점 미커밋 변경 3건 = 아이콘 교체, 두 HTML의 `icon.png?v=reflection` 캐시 갱신(본문 문구 변경 없음).
- 문의처·시행일: 이전 개인 주소 → 현재 **`support@bokkiyaw.com`**(MAILFIX1024A). 시행일 2026-09-27.

## 2. 고객지원 FAQ (한국어)

제목 태그 `BOKKI CAM — 고객지원 / Support`, 브랜드·eyebrow `BOKKI CAM` / `BOKKI CAM / SUPPORT`. 표제 "촬영에 관한 도움이 필요하신가요?" / 안내 "권한 설정부터 저장 문제까지. 아래 도움말을 확인하거나 이메일로 문의해 주세요." 푸터 `BOKKI CAM · 개인정보처리방침 / Privacy Policy`.

1. **카메라나 마이크가 작동하지 않아요.**
   iPhone 설정 → 개인정보 보호 및 보안에서 BOKKI CAM의 카메라·마이크 권한을 확인해 주세요. 회사나 학교에서 관리하는 기기는 관리자 정책에 따라 접근이 제한될 수 있습니다.
2. **촬영한 사진이나 영상이 보이지 않아요.**
   사진 앱의 최근 항목과 BOKKI CAM의 저장 상태를 확인해 주세요. 사진 접근 권한과 기기 저장 공간도 확인해 주세요. 처리 중이거나 저장에 실패한 항목이 있으면 앱의 Current Status에서 상태를 확인하고 제공되는 재시도를 사용해 주세요. 아직 저장되지 않은 항목이 있다면 앱을 삭제하지 마세요.
3. **멀티카메라나 일부 촬영 옵션이 없어요.**
   렌즈 조합, 해상도, 프레임률 및 멀티카메라 기능은 기기와 선택한 촬영 모드에 따라 달라집니다. 앱에서 지원되는 조합을 선택해 주세요.
4. **오류가 나면 따로 로그를 보내야 하나요?**
   아니요. 앱에서 오류가 발생하면 문제 해결을 위해 오류 정보(카메라/세션 설정, 오류 코드 등)가 PostHog(미국)로 자동 전송됩니다. 영상, 파일명, 개인정보는 포함되지 않습니다. 문의하실 때는 오류 화면에 표시되는 Support code를 함께 알려 주세요.
5. **구매 및 환불은 어디서 확인하나요?**
   App Store 구매는 Apple이 처리합니다. 구매 내역 및 환불 요청은 [Apple 문제 신고](https://reportaproblem.apple.com/)에서 확인하실 수 있습니다. 환불 가능 여부는 Apple이 결정합니다.

문의 카드: "이메일 문의 — support@bokkiyaw.com / 기기 모델, iOS 버전, 앱 버전과 문제가 발생한 순서를 함께 알려주시면 확인에 도움이 됩니다. [문의 작성하기] 비밀번호나 민감한 사진은 보내지 마세요." 버튼 링크는 `mailto:support@bokkiyaw.com?subject=BOKKI%20CAM%20Support`(공백은 `%20`, 대문자 유지).

## 3. 고객지원 (영어)

**Help with BOKKI CAM**

- **Camera and microphone access** — Check BOKKI CAM permissions in Settings → Privacy & Security. Managed devices may restrict access through an administrator policy.
- **Photos and videos** — Check the Photos app, available storage, photo permissions, and the app's save status. For pending or failed processing, check Current Status and use available retry controls. Do not delete the app while unsaved captures remain.
- **Supported capture options** — Available lenses, resolutions, frame rates, and multi-camera combinations depend on your device and capture mode.
- **Diagnostics and purchases** — When an error occurs, error information (camera and session settings, error codes) is sent automatically to PostHog (USA) so the problem can be fixed. Videos, photos, file names and personal information are not included. When you contact support, include the Support code shown with the error. Apple handles App Store billing and refund requests.
- **Contact us** — Email support@bokkiyaw.com with your device model, iOS version, app version, and the steps that led to the issue. Please do not include passwords or sensitive photos.

## 4. 개인정보처리방침 (한국어, 시행일 2026-11-14)

제목 태그 `BOKKI CAM — 개인정보처리방침 / Privacy Policy`, eyebrow `BOKKI CAM / PRIVACY`, 푸터 `BOKKI CAM · 고객지원 / Support`.

이 방침은 BOKKI CAM 앱과 고객지원 웹사이트의 정보 처리에 적용됩니다. 개인정보 관련 문의는 BOKKI CAM 운영팀(support@bokkiyaw.com)으로 보내 주세요.

**1. 촬영과 기기 내 처리** — 앱은 카메라와 마이크 권한을 사용하여 사진·영상·오디오를 촬영하고, 사진 권한을 사용하여 보관함에 저장하거나 미디어를 표시합니다. 촬영 및 영상 처리는 기기에서 이루어집니다. 촬영물을 개발자 서버로 자동 전송하는 기능은 없습니다. 사진 보관함과 기기 백업의 동기화는 사용자의 Apple 및 iCloud 설정에 따라 이루어질 수 있습니다.

**2. 선택 기능과 권한**
- **위치:** 허용한 경우 촬영 화면의 위치·속도·지도 표시 등에 사용합니다. 위치 태그는 처음에 켜져 있으며 앱 설정에서 끌 수 있습니다. 켜져 있으면 촬영물에 위치 정보가 포함될 수 있으며, 해당 파일을 공유하면 위치 정보도 함께 전달될 수 있습니다.
- **동작 센서:** 기울기, 수평 및 촬영 화면의 동작 표시를 위해 사용합니다.

권한은 iOS 설정에서 변경할 수 있습니다. 권한을 거부하면 해당 권한이 필요한 기능이 제한될 수 있습니다.

**3. 지도와 외부 서비스** — 지도 기능은 OpenFreeMap 등 앱에 포함된 지도 소스를 요청할 수 있습니다. 요청에는 지도 영역을 나타내는 타일 주소와 일반적인 네트워크 정보(IP 주소 등)가 서비스 제공자에게 전달될 수 있습니다. 자세한 내용은 [OpenFreeMap 개인정보처리방침](https://openfreemap.org/privacy/)을 참고하세요. Apple의 사진·iCloud·App Store 서비스에는 [Apple 개인정보처리방침](https://www.apple.com/legal/privacy/)이 적용됩니다.

**4. 진단 로그와 오류 정보** — 앱은 문제 진단을 위해 기기 모델, 운영체제·앱 버전, 촬영 설정, 성능 수치, 오류 및 이벤트 시각 등의 로그를 기기에 저장하며, 로그는 용량에 따라 순환 관리됩니다. 앱에서 오류가 발생하면 문제 해결을 위해 오류 정보(카메라/세션 설정, 오류 코드 등)가 PostHog(미국)로 자동 전송됩니다. 영상, 파일명, 개인정보는 포함되지 않습니다. 전송되는 정보는 사용자와 연결되지 않으며 추적이나 광고에 쓰이지 않습니다. 오류 정보는 [PostHog 개인정보처리방침](https://posthog.com/privacy)에 따라 처리됩니다.

**5. 고객지원과 웹사이트** — 이메일 문의 시 발신 이메일 주소, 문의 내용과 사용자가 첨부한 파일을 문의 처리에 사용합니다. 문의는 공식 문의 주소(support@bokkiyaw.com)로 접수되며, 해당 메일 서비스 제공자를 통해 처리됩니다. 웹사이트에는 광고 추적기나 별도 방문 분석 스크립트를 넣지 않았습니다. 호스팅 및 이메일 서비스 제공자는 요청 처리와 보안을 위해 IP 주소, 접속 시각 및 메시지 전송 정보를 처리할 수 있습니다.

**6. 보관·삭제 및 선택권** — 앱 내부의 임시 파일과 로그는 앱의 저장 관리와 iOS의 관리 대상입니다. 앱을 삭제해도 이미 사진 보관함이나 파일 앱에 저장한 파일은 남을 수 있으므로 각 앱에서 직접 관리해 주세요. 지원팀에 보낸 이메일이나 첨부파일의 열람·정정·삭제 요청은 문의처로 보내실 수 있습니다. 지원 기록은 문의 해결 및 필요한 후속 대응 기간 동안 보관하며, 법적 보관 의무가 있는 경우를 제외하고 더 이상 필요하지 않으면 삭제합니다.

**7. 제공·보호 및 변경** — 개인정보를 판매하거나 광고 프로파일링에 사용하지 않습니다. 사용자가 선택한 공유, 요청한 고객지원 처리, 서비스 제공에 필요한 처리 또는 법률상 요구되는 경우를 제외하고 개인정보를 제3자에게 제공하지 않습니다. 처리 방식이 바뀌면 이 페이지의 방침과 시행일을 갱신합니다. 문의 및 권리 행사: support@bokkiyaw.com.

## 5. Privacy Policy (English, effective 2026-11-14)

This policy covers the BOKKI CAM app and its support website. Contact the BOKKI CAM team at support@bokkiyaw.com about privacy.

- **Capture and on-device processing** — Camera and microphone access enable capture. Photo-library access enables saving and browsing media. Capture and image processing take place on your device; the app does not automatically upload captures to a developer server. Apple Photos, iCloud and device backups may sync files according to your settings.
- **Optional permissions** — Location may power the capture HUD, speed, maps and capture geotags. Location Tagging is on by default and can be turned off in the app's settings. Shared geotagged files can reveal location. Motion sensors support orientation and horizon features. Manage permissions in iOS Settings; disabling a permission may limit the associated feature.
- **Maps and service providers** — Map features may request tiles from sources including OpenFreeMap. Tile requests can disclose the requested map area and ordinary connection information, including your IP address, to the provider. See the OpenFreeMap policy. Apple services are governed by Apple's privacy policy.
- **Diagnostics** — The app stores diagnostic logs on your device (device model, OS and app versions, capture settings, performance, errors and event times); they rotate based on size. When an error occurs, error information (camera and session settings, error codes) is sent automatically to PostHog (USA) so the problem can be fixed. Videos, photos, file names and personal information are not included. This information is not linked to you and is not used for tracking or advertising; PostHog processes it under its privacy policy.
- **Support and this website** — Email support uses your sender address, message and any files you choose to attach to handle your request. Support mail is received at our official address (support@bokkiyaw.com) and processed by the email service provider. This website has no added advertising trackers or analytics scripts. Hosting and email providers may process connection and security information such as IP addresses, timestamps and message delivery data.
- **Retention and your choices** — Local temporary files and logs are managed by the app and iOS. Deleting the app may leave saved files in Photos or Files; manage those files there. You may request access, correction or deletion of support messages and attachments by emailing us. We retain support correspondence while needed to resolve your request and related follow-up, and delete it when no longer needed unless retention is required by law.
- **Sharing and changes** — We do not sell personal information or use it for advertising profiling. Information is shared only through your chosen sharing actions, requested support, necessary service processing, or legal requirements. We update this page and its effective date when practices change. Contact: support@bokkiyaw.com.

## 6. 이름 치환 기록과 기존 사이트 갱신 시 확인할 것

NAMEFIX1024A로 옛 이름 `YYY CAM`을 `BOKKI CAM`으로 바꿨습니다. 원본 사이트에서 치환한 위치는 다음과 같고, 그 밖의 문구는 원문 그대로입니다.

| 위치 | 원본 | 현재 |
|---|---|---|
| `index.html` `<title>` | `YYY CAM — 고객지원 / Support` | `BOKKI CAM — 고객지원 / Support` |
| `index.html` 브랜드·eyebrow·아이콘 alt | `YYY CAM`, `YYY CAM / SUPPORT`, `YYY CAM 앱 아이콘` | `BOKKI CAM`, `BOKKI CAM / SUPPORT`, `BOKKI CAM 앱 아이콘` |
| `index.html` FAQ 1·2번 본문 | `YYY CAM의 카메라·마이크 권한`, `YYY CAM의 저장 상태` | `BOKKI CAM의 …` |
| `index.html` 영어 절 제목·본문 | `Help with YYY CAM`, `Check YYY CAM permissions` | `Help with BOKKI CAM`, `Check BOKKI CAM permissions` |
| `index.html` mailto 제목 | `?subject=YYY%20CAM%20Support` | `?subject=BOKKI%20CAM%20Support` |
| `index.html` 푸터 | `YYY CAM · 개인정보처리방침 / Privacy Policy` | `BOKKI CAM · …` |
| `privacy/index.html` `<title>`·eyebrow·푸터 | `YYY CAM — 개인정보처리방침 / Privacy Policy`, `YYY CAM / PRIVACY`, `YYY CAM · 고객지원 / Support` | `BOKKI CAM …` |
| `privacy/index.html` 도입부·영어 도입부 | `YYY CAM 앱`, `YYY CAM 운영팀`, `the YYY CAM app`, `the YYY CAM team` | `BOKKI CAM 앱`, `BOKKI CAM 운영팀`, `the BOKKI CAM app`, `the BOKKI CAM team` |

- `<meta name="description">`에도 `YYY CAM`이 들어 있었으므로 기존 사이트 갱신 시 함께 `BOKKI CAM`으로 바꿉니다.
- 방침 문구를 바꾸면 시행일(현재 2026-09-27)을 갱신해야 합니다. 이름 표기만 바꾼 이번 치환은 처리 내용 변경이 아니므로 시행일을 유지합니다.
- 본문이 말하는 기능(Current Status, 진단 내보내기, 멀티카메라, 위치·속도·지도 HUD)은 앱의 실제 동작과 일치해야 합니다. 기능을 제거하면 방침에서도 빼야 합니다.
- 개인정보처리방침 URL은 **이미 운영 중인 자체 사이트**를 그대로 씁니다(App Store Connect에 등록·게시 완료). 새 정적 페이지를 만들 필요는 없고, 이 문서의 문안을 기존 사이트에 반영해 문구를 일치시키는 것이 목적입니다.
- 기존 사이트가 이 폴더(`project_id` `appgprj_6ab9294761908191979af86a7bc27ea7`)에서 배포된 것이라면, 현재 게시본에는 옛 이름 `YYY CAM`과 심박수 문구가 남아 있을 수 있습니다. 이 문서 기준으로 기존 사이트를 갱신해야 스토어 표기·방침과 일치합니다.

## 7. 심박수(건강 정보) 항목 삭제 — POLICY1024A (2026-10-24)

사용자 요청으로 **심박수·건강 정보 항목을 방침에서 삭제**했습니다. 원본 사이트에 있던 아래 문구가 대상입니다.

- 한국어 2항목 세 번째 불릿: "**건강 정보:** 해당 기능을 지원하는 앱 버전과 기기에서 사용자가 허용한 경우 최근 심박수를 촬영 대시보드에 표시할 수 있습니다. 건강 정보는 광고나 마케팅에 사용하지 않습니다."
- 영어 Optional permissions 중 두 문장: "On supported versions and devices, with your permission, recent heart-rate information may appear in the capture dashboard. Health information is not used for advertising or marketing."

삭제 근거(소스 확인): 현재 `ShotGuide/`·`ShotGuideCameraKit/`에 Apple HealthKit·`HKHealthStore`·심박 관련 코드와 `NSHealth*UsageDescription` 키가 없습니다. `DeviceHealthKit`은 앱 자체의 카메라 자원(열·배터리) 상태 모듈로 Apple 건강 정보와 무관합니다. 즉 심박수 기능은 앱에 없으므로 방침에 남아 있으면 실제 동작과 어긋납니다.

- 삭제 후 남은 선택 권한은 **위치·동작 센서** 두 가지이며, 두 항목의 문구는 원문 그대로입니다.
- 없던 기능을 빼는 정정이므로 시행일 2026-09-27은 유지합니다. 이후 방침의 처리 내용 자체를 바꾸면 시행일을 갱신합니다.
- 원본 폴더는 이미 사라졌으므로(휴지통 비움) 옛 문구가 되살아날 경로는 없습니다. 사이트를 다시 만들 때는 이 문서만 기준으로 하세요.

## 8. 메일 주소 교체 — MAILFIX1024A (2026-10-24)

문의 메일 주소를 이전 개인 주소 → **`support@bokkiyaw.com`** 으로 바꿨습니다. 문서 안에서 주소가 나오던 곳은 모두 교체했습니다.

| 위치 | 내용 |
|---|---|
| §1 원본 사이트 구성 | 문의처 `support@bokkiyaw.com` |
| §2 고객지원 FAQ 문의 카드 | 표시 주소 + 버튼 링크 `mailto:support@bokkiyaw.com?subject=BOKKI%20CAM%20Support` |
| §3 영어 Contact us | `Email support@bokkiyaw.com` |
| §4 방침 도입부 | `BOKKI CAM 운영팀(support@bokkiyaw.com)` |
| §4 방침 7항 | `문의 및 권리 행사: support@bokkiyaw.com` |
| §5 영어 방침 도입부 | `Contact the BOKKI CAM team at support@bokkiyaw.com` |
| §5 영어 Sharing and changes | `Contact: support@bokkiyaw.com` |
| §4 방침 5항 | `문의는 공식 문의 주소(support@bokkiyaw.com)로 접수되며, 해당 메일 서비스 제공자를 통해 처리됩니다` |
| §5 영어 Support and this website | `Support mail is received at our official address (support@bokkiyaw.com) and processed by the email service provider` |

**Gmail 문구 처리(2026-10-24 사용자 결정):** 방침 5항과 영어 Support 절의 "이메일은 Gmail을 통해 처리됩니다 / Email is processed through Gmail"을 **공식 주소 기준 문구로 교체**했습니다. 새 주소가 Google Workspace인지 확인되지 않았으므로 제공자 이름(Gmail)을 쓰지 않고, 공식 문의 주소와 "메일 서비스 제공자"로만 표기했습니다. 이 표기는 어느 메일 호스팅에서도 사실과 어긋나지 않습니다.

주소만 바꾼 이번 변경은 처리 내용 변경이 아니므로 시행일 2026-09-27은 유지합니다.


