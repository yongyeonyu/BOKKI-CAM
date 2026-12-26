# 고객지원·개인정보처리방침 문안 (통합 보관)

별도 정적 사이트 저장소(`yyy-cam-support/`)는 사라졌고(원격 저장소도 없었음) **이 문서가 고객지원 FAQ와 개인정보처리방침 문안의 유일한 사본**이다. 사이트를 다시 게시하려면 이 문서를 기준으로 정적 페이지를 새로 만들고 아이콘(1024×1024 PNG)은 앱 아이콘에서 다시 내보낸다. 문안은 앱 이름 `BOKKI CAM`과 문의 주소 `support@bokkiyaw.com` 기준 배포용 최종본이다. 개인정보처리방침 URL은 이미 운영 중인 자체 사이트를 쓰며(App Store Connect에 등록·게시 완료) 이 문서의 문안을 그 사이트와 일치시키는 것이 목적이다.

## 1. 사이트 구성(참고)

정적 두 페이지: 고객지원(`index.html`: 한국어 FAQ 5문항 + 영어 요약 5절 + 이메일 문의 카드 + 푸터의 개인정보 링크)과 개인정보처리방침(`privacy/index.html`: 한국어·영어 각 7항목, 현재 시행일 2026-12-21). 스타일은 라이트 배경 `#f6f8fc`, 본문색 `#11151d`, 강조 `#1253d6`, 상단 다크 헤더 `#101217`, 본문 최대 폭 1120px, 지원 페이지는 본문 + 문의 카드 2단(`minmax(0,1fr) 290px`).

## 2. 고객지원 FAQ (한국어)

제목 태그 `BOKKI CAM — 고객지원 / Support`, 브랜드·eyebrow `BOKKI CAM` / `BOKKI CAM / SUPPORT`. 표제 "촬영에 관한 도움이 필요하신가요?" / 안내 "권한 설정부터 저장 문제까지. 아래 도움말을 확인하거나 이메일로 문의해 주세요." 푸터 `BOKKI CAM · 개인정보처리방침 / Privacy Policy`.

1. **카메라나 마이크가 작동하지 않아요.**
   iPhone 설정 → 개인정보 보호 및 보안에서 BOKKI CAM의 카메라·마이크 권한을 확인해 주세요. 회사나 학교에서 관리하는 기기는 관리자 정책에 따라 접근이 제한될 수 있습니다.
2. **촬영한 사진이나 영상이 보이지 않아요.**
   사진 앱의 최근 항목과 BOKKI CAM의 저장 상태를 확인해 주세요. 사진 접근 권한과 기기 저장 공간도 확인해 주세요. 처리 중이거나 저장에 실패한 항목이 있으면 앱의 Current Status에서 상태를 확인하고 제공되는 재시도를 사용해 주세요. 아직 저장되지 않은 항목이 있다면 앱을 삭제하지 마세요.
3. **멀티카메라나 일부 촬영 옵션이 없어요.**
   렌즈 조합, 해상도, 프레임률 및 멀티카메라 기능은 기기와 선택한 촬영 모드에 따라 달라집니다. 앱에서 지원되는 조합을 선택해 주세요.
4. **오류가 나면 따로 로그를 보내야 하나요?**
   아니요. 앱에서 오류가 발생하면 문제 해결을 위해 오류 정보(카메라/세션 설정, 오류 코드, Support code, 직전의 앱 진단 기록 등)가 PostHog(미국)로 자동 전송됩니다. 영상, 파일명, 개인정보는 포함되지 않습니다. 문의하실 때는 오류 화면에 표시되는 Support code를 함께 알려 주세요.
5. **구매 및 환불은 어디서 확인하나요?**
   App Store 구매는 Apple이 처리합니다. 구매 내역 및 환불 요청은 [Apple 문제 신고](https://reportaproblem.apple.com/)에서 확인하실 수 있습니다. 환불 가능 여부는 Apple이 결정합니다.

문의 카드: "이메일 문의 — support@bokkiyaw.com / 기기 모델, iOS 버전, 앱 버전과 문제가 발생한 순서를 함께 알려주시면 확인에 도움이 됩니다. [문의 작성하기] 비밀번호나 민감한 사진은 보내지 마세요." 버튼 링크는 `mailto:support@bokkiyaw.com?subject=BOKKI%20CAM%20Support`(공백은 `%20`, 대문자 유지).

## 3. 고객지원 (영어)

**Help with BOKKI CAM**

- **Camera and microphone access** — Check BOKKI CAM permissions in Settings → Privacy & Security. Managed devices may restrict access through an administrator policy.
- **Photos and videos** — Check the Photos app, available storage, photo permissions, and the app's save status. For pending or failed processing, check Current Status and use available retry controls. Do not delete the app while unsaved captures remain.
- **Supported capture options** — Available lenses, resolutions, frame rates, and multi-camera combinations depend on your device and capture mode.
- **Diagnostics and purchases** — When an error occurs, error information (camera and session settings, error codes, the support code and the app's recent diagnostic events) is sent automatically to PostHog (USA) so the problem can be fixed. Videos, photos, file names and personal information are not included. When you contact support, include the Support code shown with the error. Apple handles App Store billing and refund requests.
- **Contact us** — Email support@bokkiyaw.com with your device model, iOS version, app version, and the steps that led to the issue. Please do not include passwords or sensitive photos.

## 4. 개인정보처리방침 (한국어, 시행일 2026-12-21)

제목 태그 `BOKKI CAM — 개인정보처리방침 / Privacy Policy`, eyebrow `BOKKI CAM / PRIVACY`, 푸터 `BOKKI CAM · 고객지원 / Support`.

이 방침은 BOKKI CAM 앱과 고객지원 웹사이트의 정보 처리에 적용됩니다. 개인정보 관련 문의는 BOKKI CAM 운영팀(support@bokkiyaw.com)으로 보내 주세요.

**1. 촬영과 기기 내 처리** — 앱은 카메라와 마이크 권한을 사용하여 사진·영상·오디오를 촬영하고, 사진 권한을 사용하여 보관함에 저장하거나 미디어를 표시합니다. 촬영 및 영상 처리는 기기에서 이루어집니다. 촬영물을 개발자 서버로 자동 전송하는 기능은 없습니다. 사진 보관함과 기기 백업의 동기화는 사용자의 Apple 및 iCloud 설정에 따라 이루어질 수 있습니다.

**2. 선택 기능과 권한**
- **위치:** 허용한 경우 촬영 화면의 위치·속도·지도 표시 등에 사용합니다. 위치 태그는 처음에 켜져 있으며 앱 설정에서 끌 수 있습니다. 켜져 있으면 촬영물에 위치 정보가 포함될 수 있으며, 해당 파일을 공유하면 위치 정보도 함께 전달될 수 있습니다.
- **동작 센서:** 기울기, 수평 및 촬영 화면의 동작 표시를 위해 사용합니다.

권한은 iOS 설정에서 변경할 수 있습니다. 권한을 거부하면 해당 권한이 필요한 기능이 제한될 수 있습니다.

**3. 지도와 외부 서비스** — 지도 기능은 OpenFreeMap 등 앱에 포함된 지도 소스를 요청할 수 있습니다. 요청에는 지도 영역을 나타내는 타일 주소와 일반적인 네트워크 정보(IP 주소 등)가 서비스 제공자에게 전달될 수 있습니다. 자세한 내용은 [OpenFreeMap 개인정보처리방침](https://openfreemap.org/privacy/)을 참고하세요. Apple의 사진·iCloud·App Store 서비스에는 [Apple 개인정보처리방침](https://www.apple.com/legal/privacy/)이 적용됩니다.

**4. 진단 로그, 오류 정보와 사용 기록** — 앱은 문제 진단을 위해 기기 모델, 운영체제·앱 버전, 촬영 설정, 성능 수치, 오류 및 이벤트 시각 등의 로그를 기기에 저장하며, 로그는 용량에 따라 순환 관리됩니다. 앱에서 오류가 발생하면 문제 해결을 위해 오류 정보(카메라/세션 설정, 오류 코드, Support code, 직전의 앱 진단 기록 등)가 PostHog(미국)로 자동 전송됩니다. 또한 익명 사용 기록(앱 실행, 연 화면, 촬영 설정과 결과 — 모드·코덱·해상도·프레임 레이트·길이 구간 — 그리고 저장에 걸린 시간)을 PostHog로 보냅니다. 영상, 사진, 파일명, 위치, 필터 이름, 개인정보는 포함되지 않습니다. 전송되는 정보는 사용자와 연결되지 않으며 추적이나 광고에 쓰이지 않습니다. 오류 정보와 사용 기록은 [PostHog 개인정보처리방침](https://posthog.com/privacy)에 따라 처리됩니다.

**5. 고객지원과 웹사이트** — 이메일 문의 시 발신 이메일 주소, 문의 내용과 사용자가 첨부한 파일을 문의 처리에 사용합니다. 문의는 공식 문의 주소(support@bokkiyaw.com)로 접수되며, 해당 메일 서비스 제공자를 통해 처리됩니다. 웹사이트에는 광고 추적기나 별도 방문 분석 스크립트를 넣지 않았습니다. 호스팅 및 이메일 서비스 제공자는 요청 처리와 보안을 위해 IP 주소, 접속 시각 및 메시지 전송 정보를 처리할 수 있습니다.

**6. 보관·삭제 및 선택권** — 앱 내부의 임시 파일과 로그는 앱의 저장 관리와 iOS의 관리 대상입니다. 앱을 삭제해도 이미 사진 보관함이나 파일 앱에 저장한 파일은 남을 수 있으므로 각 앱에서 직접 관리해 주세요. 지원팀에 보낸 이메일이나 첨부파일의 열람·정정·삭제 요청은 문의처로 보내실 수 있습니다. 지원 기록은 문의 해결 및 필요한 후속 대응 기간 동안 보관하며, 법적 보관 의무가 있는 경우를 제외하고 더 이상 필요하지 않으면 삭제합니다.

**선택적 BYOA 연결 (2026-12-21 개정)** — 이 기능을 지원하는 버전에서 연결을 선택한 경우에만 적용됩니다. 삼분할 격자 제안과 승인 결과를 작업 식별자와 함께 처리합니다. 이 요청에 사진이나 영상은 포함되지 않습니다. 기기에는 중복 실행 방지 기록이 남을 수 있습니다. 기기 인증 정보와 연결 권한, 요청 및 처리 상태를 공용 허브에서 관리합니다. 선택한 AI는 허용한 작업 정보와 승인한 결과를 받을 수 있습니다. 서버에서 AI 연결 해제를 처리하면 해당 권한과 재연결 정보, 관련 요청·결과·상태 기록 및 남은 결과 파일을 삭제합니다. 앱 등록을 해제하면 해당 등록의 관리 정보와 푸시 토큰·발송 상태도 삭제합니다. 로그아웃이나 권한 만료만으로는 연결이 해제되지 않습니다. [BOKKI BYOA 개인정보처리방침](https://bokkiyaw.com/ko/privacy/byoa/) · 파일 다운로드 기한, 삭제 예외 및 복구 이력

**7. 제공·보호 및 변경** — 개인정보를 판매하거나 광고 프로파일링에 사용하지 않습니다. 사용자가 선택한 공유, 요청한 고객지원 처리, 서비스 제공에 필요한 처리 또는 법률상 요구되는 경우를 제외하고 개인정보를 제3자에게 제공하지 않습니다. 처리 방식이 바뀌면 이 페이지의 방침과 시행일을 갱신합니다. 문의 및 권리 행사: support@bokkiyaw.com.

## 5. Privacy Policy (English, effective 2026-12-21)

This policy covers the BOKKI CAM app and its support website. Contact the BOKKI CAM team at support@bokkiyaw.com about privacy.

- **Capture and on-device processing** — Camera and microphone access enable capture. Photo-library access enables saving and browsing media. Capture and image processing take place on your device; the app does not automatically upload captures to a developer server. Apple Photos, iCloud and device backups may sync files according to your settings.
- **Optional permissions** — Location may power the capture HUD, speed, maps and capture geotags. Location Tagging is on by default and can be turned off in the app's settings. Shared geotagged files can reveal location. Motion sensors support orientation and horizon features. Manage permissions in iOS Settings; disabling a permission may limit the associated feature.
- **Maps and service providers** — Map features may request tiles from sources including OpenFreeMap. Tile requests can disclose the requested map area and ordinary connection information, including your IP address, to the provider. See the OpenFreeMap policy. Apple services are governed by Apple's privacy policy.
- **Diagnostics and usage** — The app stores diagnostic logs on your device (device model, OS and app versions, capture settings, performance, errors and event times); they rotate based on size. When an error occurs, error information (camera and session settings, error codes, the support code and the app's recent diagnostic events) is sent automatically to PostHog (USA) so the problem can be fixed. The app also sends anonymous usage records to PostHog: app launch, which screens are opened, the capture settings and outcome of a take (mode, codec, resolution, frame rate, length range), and how long saving takes. Videos, photos, file names, locations, filter names and personal information are not included. This information is not linked to you and is not used for tracking or advertising; PostHog processes it under its privacy policy.
- **Support and this website** — Email support uses your sender address, message and any files you choose to attach to handle your request. Support mail is received at our official address (support@bokkiyaw.com) and processed by the email service provider. This website has no added advertising trackers or analytics scripts. Hosting and email providers may process connection and security information such as IP addresses, timestamps and message delivery data.
- **Retention and your choices** — Local temporary files and logs are managed by the app and iOS. Deleting the app may leave saved files in Photos or Files; manage those files there. You may request access, correction or deletion of support messages and attachments by emailing us. We retain support correspondence while needed to resolve your request and related follow-up, and delete it when no longer needed unless retention is required by law.
- **Optional BYOA connection (revised December 21, 2026)** — Only applies if you opt in on a supported version. Grid suggestions and approval results use task IDs. These requests do not include photos or videos. Local receipts may remain to prevent duplicate actions. The shared hub manages device verification, permissions, requests and status. Your chosen AI can receive permitted task details and approved results. When the server processes an AI disconnection, it deletes that grant, reconnection details, associated requests, results, status records and remaining result files. Removing an app registration also deletes its management data, push token and delivery status. Signing out or letting a grant expire does not disconnect it. [BOKKI BYOA Privacy Policy](https://bokkiyaw.com/privacy/byoa/) · File expiry, deletion exceptions and recovery history
- **Sharing and changes** — We do not sell personal information or use it for advertising profiling. Information is shared only through your chosen sharing actions, requested support, necessary service processing, or legal requirements. We update this page and its effective date when practices change. Contact: support@bokkiyaw.com.

## 6. 갱신 규칙

- 방침 처리 내용을 바꾸면 시행일(현재 2026-12-21)을 갱신한다. 표기만 바꾸는 변경(이름·메일 주소)은 시행일을 유지한다.
- 본문이 말하는 기능(Current Status, 진단 정보 전송, 멀티카메라, 위치·속도·지도 HUD, 구매 안내)은 앱의 실제 동작과 일치해야 한다. 기능을 제거하면 방침에서도 뺀다. 앱에는 HealthKit·심박수 기능이 없으므로 건강 정보 문구를 넣지 않는다(`DeviceHealthKit`은 카메라 자원 상태 모듈이다).
- 메일 서비스 제공자 이름(Gmail 등)은 쓰지 않고 "공식 문의 주소"와 "메일 서비스 제공자"로만 적는다.
- 문의 주소는 `support@bokkiyaw.com`이고 mailto 제목은 `?subject=BOKKI%20CAM%20Support`다. 주소가 나오는 곳: §2 문의 카드(표시·mailto), §3 Contact us, §4 도입부·5항·7항, §5 도입부·Support and this website·Sharing and changes.
- 기존 사이트의 `<meta name="description">`과 제목·푸터에 옛 이름 `YYY CAM`이나 심박수 문구가 남아 있으면 이 문서 기준으로 바꾼다.
