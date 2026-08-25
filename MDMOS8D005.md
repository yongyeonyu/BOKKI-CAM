# MDMOS8D005 — iOS MDM 카메라 제한 비공식 경로 조사

- 조사일: 2026-08-25
- 대상: ShotGuide `com.taption.shotguide`, iOS/iPadOS 26 이상 감독 기기
- 질문: MDM `allowCamera=false`를 유지한 상태에서 일반 iOS 앱이 내장 카메라 센서 프레임을 받을 수 있는가

## 결론

GitHub, Apple 보안 업데이트, CVE/NVD, Project Zero, Citizen Lab, 공개 MDM 구현을 교차검증했지만, **현재 iOS 26의 감독 기기에서 TestFlight/App Store 앱이 `allowCamera=false`를 우회해 실제 카메라 센서 프레임을 받는 재현 가능한 공개 방법은 확인되지 않았다.**

공개된 주장은 다음 네 범주뿐이다.

1. AVFoundation과 같은 정상 공개 API: MDM 제한을 그대로 적용받는다.
2. 구형 iOS 권한·표시 버그: 제한된 정보 노출 사례이며 MDM 카메라 정책 우회 증거가 아니다.
3. 탈옥·커널 장악·서명 위조: 기기 보안 모델 자체를 무너뜨리는 공격으로 TestFlight 앱 기능이 될 수 없다.
4. MDM 프로파일 제거·백업 변조: 카메라 API 우회가 아니라 관리 상태를 제거하는 별도 행위이며 최신 iOS 26/ADE 환경에서 검증되지 않았다.

따라서 ShotGuide에 적용 가능한 해법은 Apple이 iOS/iPadOS 26에 추가한 관리자 승인 예외 `allowedCameraRestrictionBundleIDs`뿐이다.

## 경로별 판정

| 후보 | 실제 동작 | `allowCamera=false` 우회 증거 | iOS 26 | TestFlight/App Store |
|---|---|---:|---:|---:|
| AVFoundation / `AVCaptureSession` | 공개 카메라 입력 경로 | 없음 | 차단 | 가능하지만 제한 적용 |
| WebRTC | 내부적으로 AVFoundation 카메라 캡처 사용 | 없음 | 차단 | 가능하지만 제한 적용 |
| `UIImagePickerController` | 시스템 카메라 UI 호출 | 없음 | 차단 | 가능하지만 제한 적용 |
| Safari/WKWebView `getUserMedia` | WebKit 권한과 OS 카메라 정책 사용 | 없음 | 차단 | 가능하지만 제한 적용 |
| ReplayKit | 화면·앱 오디오·마이크 캡처 | 센서 프레임을 제공하지 않음 | 목적 불일치 | 가능 |
| 외장 UVC 카메라 | iPadOS의 별도 물리 카메라 입력 | MDM 예외라는 Apple 보장 없음 | 제한 적용 여부 기기 검증 필요 | iPad 대체 입력으로만 검토 가능 |
| Continuity Camera | macOS/tvOS 중심의 호스트 기능 | iOS 앱 우회 경로가 아님 | 목적 불일치 | ShotGuide iPhone에 적용 불가 |
| Private AV/FigCapture API | 비공개 캡처 내부 구현 | TCC·샌드박스·MDM 우회 증거 없음 | 불안정/서명 제한 | 심사·배포 불가 |
| Private TCC entitlement | Apple 시스템 앱용 특권 | 일반 개발자 서명에 부여 불가 | 불가 | 불가 |
| 탈옥/커널 익스플로잇 | OS 정책·서명·샌드박스 자체 변조 가능 | 구형 특정 버전의 완전 장악 사례만 존재 | 공개 검증 없음 | 불가 |
| 백업 변조/MDM 제거 도구 | 기기의 관리 상태 제거 주장 | 실행 중 앱의 카메라 우회가 아님 | 공개 검증 없음 | 앱 기능과 무관 |

## GitHub 조사

### 정상 카메라 라이브러리

- [NextLevel](https://github.com/NextLevel/NextLevel), [Prism](https://github.com/Luminoid/Prism), Apple의 [AVCam](https://developer.apple.com/documentation/avfoundation/avcam-building-a-camera-app)은 모두 `AVCaptureSession`과 공개 AVFoundation 장치를 사용한다.
- 이 라이브러리들은 카메라 UI와 프레임 처리를 쉽게 만들지만 새로운 센서 권한 경로를 만들지 않는다.
- ShotGuide가 이미 사용하는 `AVCaptureVideoDataOutput`도 같은 권한·정책 경계 안에 있다.

### WebRTC

- [react-native-webrtc iOS 문서](https://github.com/react-native-webrtc/react-native-webrtc/blob/master/Documentation/iOSInstallation.md)는 카메라 사용 설명과 iOS 네이티브 캡처 구성을 요구한다.
- WebRTC는 AVFoundation 밖의 별도 드라이버가 아니므로 MDM 제한을 우회하지 않는다.

### ReplayKit

- Apple [ReplayKit](https://developer.apple.com/documentation/replaykit)은 화면과 오디오 캡처 API다.
- [Twilio ReplayKit 예제](https://github.com/twilio/video-quickstart-ios/blob/master/ReplayKitExample/README.md)도 화면 공유와 카메라 캡처를 별도 기능으로 구분한다.
- 카메라 프리뷰가 이미 검은 화면이라면 ReplayKit은 그 검은 화면과 가이드만 기록할 뿐 센서 프레임을 복구하지 못한다.

### Private API와 TCC entitlement

- [blacktop/ipsw-diffs](https://github.com/blacktop/ipsw-diffs)에서는 내부 AV/FigCapture 심볼을 관찰할 수 있지만, 내부 심볼의 존재가 MDM·TCC 우회를 의미하지 않는다.
- [TrollStore 소스](https://github.com/opa334/TrollStore/blob/main/TrollStore/TSAppInfo.m)에 `com.apple.private.tcc.allow`와 카메라 서비스 문자열이 등장하지만, 이는 특권 entitlement 분석용이다.
- 일반 개발자 프로파일에는 Apple private entitlement를 넣을 수 없고, 임의 삽입 앱은 유효한 배포 서명을 만들 수 없다.

### 탈옥·MDM 제거 주장

- [GeraniumCLI](https://github.com/hermeticdev23/GeraniumCLI)는 탈옥·SSH 환경에서 supervision/Screen Time 관련 상태 조작을 주장하지만, MDM 카메라 제한 아래 센서 프레임을 제공하는 구현 증거는 없다.
- [iOS-MDM-Removal](https://github.com/valnoxy/iOS-MDM-Removal)은 구형 iOS 백업의 MDM 관련 데이터를 수정하는 도구이며 README도 ADE/ABM 기기는 초기화 후 관리가 복원될 수 있음을 경고한다.
- [MDMPatcher-Enhanced](https://github.com/fled-dev/MDMPatcher-Enhanced)는 백업/복원 기반 제거를 주장하지만 현재 iOS 26과 `allowCamera=false` 카메라 프레임에 대한 독립 검증이 없다.
- 이 방식들은 ShotGuide가 실행 중 정책을 우회하는 것이 아니라 기기 관리 상태를 제거하려는 행위다. 데이터 손실, 재등록, Activation/ADE 재적용 위험이 있으며 제품 코드에 포함할 수 없다.

## CVE와 보안 연구 판정

| 사례 | 공개 내용 | MDM 카메라 우회 여부 | 현재성 |
|---|---|---|---|
| CVE-2018-4356 | 사용자 승인 전 카메라 뷰의 제한된 정보 노출 | 아님 | iOS 12에서 수정 |
| CVE-2025-43450 | 승인 전 카메라 뷰 정보 노출 가능성 | `allowCamera=false` 센서 프레임 증거 없음 | iOS 18.7.2/26.1에서 수정 |
| CVE-2023-23494 | 카메라 사용 앱 식별 정보 노출 | 프레임 취득 아님 | iOS 16.4에서 수정 |
| CVE-2025-43217 | 카메라/마이크 개인정보 표시가 잘못될 수 있음 | 센서 권한 획득 아님 | iOS 18.6에서 수정 |
| Project Zero 구형 익스플로잇 체인 | 샌드박스·커널 장악 뒤 카메라/마이크 제어 | 일반 앱 우회가 아니라 기기 완전 장악 | 특정 구형 OS에서 수정됨 |
| Pegasus 계열 조사 | 특권 프로세스와 카메라/오디오 프레임워크 접근 | MDM `allowCamera=false` 우회 증거 없음 | 표적형 다단계 공격 |

원문:

- [Apple iOS 12 보안 내용](https://support.apple.com/en-asia/103695)
- [Apple iOS/iPadOS 26.1 보안 내용](https://support.apple.com/en-us/125632)
- [NVD CVE-2025-43450](https://nvd.nist.gov/vuln/detail/CVE-2025-43450)
- [Apple iOS/iPadOS 16.4 보안 내용](https://support.apple.com/en-ca/102880)
- [NVD CVE-2025-43217](https://nvd.nist.gov/vuln/detail/CVE-2025-43217)
- [Project Zero: Remote iPhone Exploitation](https://projectzero.google/2020/01/remote-iphone-exploitation-part-1.html)
- [Project Zero: iOS Zero-Click Radio Proximity Exploit](https://projectzero.google/2020/12/an-ios-zero-click-radio-proximity.html)
- [Citizen Lab: The Great iPwn](https://citizenlab.ca/research/the-great-ipwn-journalists-hacked-with-suspected-nso-group-imessage-zero-click-exploit/)

## Apple MDM 스키마에서 확인된 실제 경계

Apple 공개 스키마 [com.apple.applicationaccess.yaml](https://github.com/apple/device-management/blob/release/mdm/profiles/com.apple.applicationaccess.yaml)의 의미는 다음과 같다.

- `allowCamera=false`: 시스템이 카메라를 비활성화한다.
- `allowedCameraRestrictionBundleIDs`: 지정한 Bundle ID 앱을 `allowCamera` 제한에서 제외한다.
- 적용 대상: iOS/iPadOS 26 이상 감독 기기.
- 예외 등록이 사용자 카메라 Privacy 권한을 자동 승인하지는 않는다.
- 여러 Restrictions payload에 예외 목록이 있으면 교집합으로 결합된다.
- 같은 제한을 서로 다른 payload에서 동시에 관리하면 예기치 않은 결과가 날 수 있다.
- 이 예외는 MDM 디바이스 채널로 설치해야 하며 수동 프로파일 설치용 우회 키가 아니다.

관리자가 기존 Restrictions payload에 넣어야 하는 핵심 값:

```xml
<key>allowCamera</key>
<false/>
<key>allowedCameraRestrictionBundleIDs</key>
<array>
    <string>com.taption.shotguide</string>
</array>
```

이 설정은 전체 카메라 차단을 유지하면서 ShotGuide만 정책 예외로 만드는 관리자 승인 경로다.

## ShotGuide 적용 상태

- 앱 내부에 `AVAuthorizationStatus.restricted`와 `.denied`를 분리해 표시하도록 반영했다.
- MDM 제한 상태에서는 관리자에게 `com.taption.shotguide`를 `allowedCameraRestrictionBundleIDs`에 추가하도록 안내한다.
- 센서 프레임은 기존 시스템 프리뷰 레이어 대신 `AVCaptureVideoDataOutput`으로 받아 직접 렌더링한다.
- TestFlight `1.0.0 (2)` 업로드와 Apple 처리 완료를 확인했다.
- `ShotGuide Internal` 그룹에 빌드 2를 연결했고, 그룹 화면에서 `1명의 테스터 · 2개의 빌드`, `1.0.0 (2) 테스트 중`을 확인했다.

## 남은 실제 기기 검증

1. 감독 기기가 iOS/iPadOS 26 이상인지 확인한다.
2. 기존 Restrictions payload 한 곳에만 위 Bundle ID 예외를 추가한다.
3. MDM 서버에서 기기 정책 동기화 성공을 확인한다.
4. 기기에서 ShotGuide의 일반 카메라 Privacy 권한을 승인한다.
5. TestFlight 빌드 2를 실행해 `.restricted`가 `.authorized`로 바뀌는지 확인한다.
6. 실제 YUV 프레임 수신, 화면 렌더링, 사진 저장을 각각 확인한다.

기기 전체 관리 상태를 제거하거나 private entitlement·탈옥·커널 익스플로잇을 사용하는 방식은 ShotGuide에 적용하지 않았다.
