# SENRD8D010 — iOS 이미지 센서 값 대체 접근 경로 조사

## 결론

MDM의 `allowCamera=false`로 카메라가 제한된 감독 iPhone에서 일반 서명·TestFlight 앱이 **내장 이미지 센서의 픽셀, Bayer RAW, IR, TrueDepth 또는 LiDAR 프레임을 읽는 별도 경로는 확인되지 않았다.** 이름과 프레임 형식이 달라도 공개 API는 최종적으로 AVFoundation 카메라 장치 또는 ARKit 카메라 세션을 사용하며, 앱이 프레임을 받기 전에 운영체제의 카메라 제한이 적용된다.

현재 ShotGuide의 `AVCaptureVideoDataOutput` 직접 렌더링은 시스템 프리뷰 레이어를 우회하는 것이 아니라, **허용된 카메라 세션의 프레임 표시 방식을 앱이 직접 제어하는 구조**다. 따라서 MDM 제한을 우회하지 못하는 것이 정상이다.

## 경로별 판정

| 후보 | 실제 데이터 경로 | MDM 제한 아래 판정 | 근거 |
|---|---|---|---|
| Bayer RAW / Apple ProRAW | `AVCaptureSession` → 카메라 `AVCaptureDeviceInput` → `AVCapturePhotoOutput` | 불가 | RAW도 세션에 연결된 비디오 소스가 있어야 사용 가능 |
| `AVCaptureVideoDataOutput` / `CVPixelBuffer` | 카메라 장치가 생성한 YUV/BGRA 프레임 | 불가 | 후처리 형식만 다르며 프레임 생성 전 카메라 정책 적용 |
| Metal / Core Image / IOSurface | 이미 획득한 픽셀 버퍼를 GPU에서 처리 | 불가 | 센서 또는 카메라 드라이버를 여는 API가 아님 |
| Vision / Core ML | 입력 이미지·픽셀 버퍼 분석 | 불가 | 카메라 입력을 생성하지 않음 |
| ARKit / RealityKit / RoomPlan | AR 세션이 장치 카메라를 사용 | 불가 | 카메라 권한이 없으면 AR 세션이 실패 |
| VisionKit DataScanner | 시스템 스캐너 UI와 카메라 | 불가 | 제한이 있으면 `cameraRestricted`, `isAvailable=false` |
| TrueDepth RGB / IR / depth | `AVCaptureDevice` + `AVCaptureDepthDataOutput` 또는 ARKit face tracking | 불가 | 독립 공개 센서 파일이 아니라 카메라 캡처 장치로 노출 |
| LiDAR depth | `builtInLiDARDepthCamera` 또는 ARKit scene depth | 불가 | AVFoundation/ARKit 카메라 세션의 출력이며 독립 IOKit 장치로 공개되지 않음 |
| Face ID / LocalAuthentication | Secure Enclave이 판정 결과만 반환 | 불가 | 앱은 원본 얼굴·IR·깊이 생체 데이터를 받지 못함 |
| ReplayKit / 화면 캡처 | 화면과 앱 오디오 | 불가 | 카메라 센서 데이터가 아님 |
| WKWebView / Safari / WebRTC | WebKit 또는 WebRTC가 OS 카메라 캡처 API 사용 | 불가 | 다른 UI일 뿐 동일한 시스템 카메라 제한 적용 |
| private `FigCapture` / `AVFCapture` 심볼 | Apple 내부 카메라 스택 | TestFlight 불가 | 심볼 발견은 호출 권한을 뜻하지 않으며 private entitlement·sandbox·서명 경계 존재 |
| 직접 IOKit 드라이버 | 커널/DriverKit 장치 접근 | 불가 | 일반 iOS 앱에 내장 카메라 센서 드라이버 작성·로딩 경로가 없음 |
| USB UVC 외장 카메라 | iPadOS 17+ USB-C iPad에서 `AVCaptureDeviceInput` | 우회로 검증 안 됨 | iPhone 입력 경로가 아니며 외장 카메라도 AVFoundation 장치로 취급됨. `allowCamera=false` 예외라는 Apple 근거 없음 |

## 센서별 세부 확인

### 1. RAW와 ISP 이전 데이터

Apple의 RAW/ProRAW 캡처 절차도 `AVCaptureSession`, `AVCaptureDeviceInput`, `AVCapturePhotoOutput`을 사용한다. `availableRawPhotoPixelFormatTypes`는 사진 출력이 비디오 소스가 있는 캡처 세션에 연결되지 않으면 비어 있다. 따라서 RAW는 가공 정도가 낮은 출력일 뿐, 센서를 여는 별도 권한 경로가 아니다.

- [Apple — Capturing photos in RAW and Apple ProRAW formats](https://developer.apple.com/documentation/avfoundation/capturing-photos-in-raw-and-apple-proraw-formats)
- [Apple — availableRawPhotoPixelFormatTypes](https://developer.apple.com/documentation/avfoundation/avcapturephotooutput/availablerawphotopixelformattypes-5fatm)

공개 API는 ISP 이전의 임의 레지스터, MIPI CSI-2 스트림 또는 센서 I2C 값을 일반 앱에 노출하지 않는다.

### 2. ARKit 계열

ARKit은 자체 렌더링·추적 API를 제공하지만 입력은 장치 카메라다. 세션 시작 시 카메라 권한을 요청하며 권한이 없으면 `cameraUnauthorized` 오류가 난다. RealityKit과 RoomPlan도 입력 계층을 바꾸지 않는다.

- [Apple — Verifying device support and user permission](https://developer.apple.com/documentation/arkit/verifying_device_support_and_user_permission)
- [Apple — ARError.cameraUnauthorized](https://developer.apple.com/documentation/arkit/arerror/cameraunauthorized)

### 3. VisionKit 시스템 스캐너

`DataScannerViewController`는 `NSCameraUsageDescription`과 카메라 권한이 필요하다. Apple은 제한 상태를 `ScanningUnavailable.cameraRestricted`로 별도 정의하고, 접근 거부 또는 제한 시 스캐너를 사용할 수 없다고 문서화한다. 시스템 UI를 호출해도 정책 경계는 유지된다.

- [Apple — DataScannerViewController](https://developer.apple.com/documentation/visionkit/datascannerviewcontroller)
- [Apple — cameraRestricted](https://developer.apple.com/documentation/visionkit/datascannerviewcontroller/scanningunavailable/camerarestricted)

### 4. TrueDepth와 Face ID

TrueDepth의 공개 RGB/깊이 캡처는 AVFoundation의 `AVCaptureDevice`와 `AVCaptureDepthDataOutput` 또는 ARKit face tracking을 사용한다. Face ID의 LocalAuthentication은 인증 성공·실패만 전달하며 원본 생체 정보를 앱에 제공하지 않는다. 그러므로 Face ID를 통해 IR 영상이나 depth map을 읽는 경로는 없다.

- [Apple — Cameras and Media Capture](https://developer.apple.com/library/archive/documentation/DeviceInformation/Reference/iOSDeviceCompatibility/Cameras/Cameras.html)
- [Apple — AVCaptureDepthDataOutput](https://developer.apple.com/documentation/avfoundation/avcapturedepthdataoutput)
- [Apple — LocalAuthentication](https://developer.apple.com/documentation/localauthentication)

### 5. LiDAR

LiDAR depth는 AVFoundation의 `builtInLiDARDepthCamera` 또는 ARKit의 scene-depth frame semantics로 공개된다. 두 경우 모두 캡처 세션과 카메라 장치 수명주기를 사용한다. LiDAR를 카메라 정책과 분리된 일반 거리 센서처럼 여는 공개 API는 확인되지 않았다.

- [Apple — Capturing depth using the LiDAR camera](https://developer.apple.com/documentation/avfoundation/capturing-depth-using-the-lidar-camera)
- [Apple — ARFrameSemantics.sceneDepth](https://developer.apple.com/documentation/arkit/arconfiguration/framesemantics-swift.struct/scenedepth)
- [GitHub — orestislef/lidar](https://github.com/orestislef/lidar)
- [GitHub — TokyoYoshida/ExampleOfiOSLiDAR](https://github.com/TokyoYoshida/ExampleOfiOSLiDAR)
- [GitHub — thapakazi/macha_ko_data_capture](https://github.com/thapakazi/macha_ko_data_capture)

GitHub 예제도 각각 ARKit 또는 AVFoundation 카메라 세션으로 depth를 저장할 뿐, 제한된 장치에서 센서를 여는 독립 경로를 제시하지 않는다.

### 6. private framework와 내부 드라이버

iOS 바이너리 분석 자료에는 `AVCaptureFigVideoDevice` 같은 내부 심볼이 보인다. 그러나 내부 클래스 이름의 존재는 앱이 이를 호출할 entitlement, sandbox extension 또는 드라이버 연결 권한이 있다는 의미가 아니다. 이런 호출은 공개 SDK 계약이 아니며 TestFlight/App Store 서명에서 재현 가능한 카메라 제한 우회 증거도 확인되지 않았다.

- [GitHub — blacktop/ipsw-diffs AVFCapture symbols](https://github.com/blacktop/ipsw-diffs/blob/main/18_4_22E5216h__vs_18_4_22E5222f/DYLIBS/AVFCapture.md)

탈옥·커널 취약점·서명 우회는 관리 정책과 플랫폼 보안 경계를 무력화하는 별도 공격이며, 제품 기능이나 TestFlight 앱에 적용 가능한 센서 접근 방식이 아니다.

## 카메라 제한과 무관하게 읽을 수 있는 값

다음 공개 데이터는 사용할 수 있지만 이미지 센서 값은 아니다.

- Core Motion: 가속도계, 자이로스코프, 자력계, 장치 자세
- Core Location: 위치, 속도, 방향
- Core Altimeter: 상대 고도와 기압
- 근접 상태: 지원되는 범위의 근접 여부

이 값으로 카메라의 픽셀, 색, 피사체 또는 실시간 영상을 복원할 수 없다. iPhone 주변광 센서의 원시 lux 값을 일반 앱이 읽는 공개 API도 없다.

## 실제로 가능한 대체 입력

1. **사진 보관함 입력**: 사용자가 기존 사진·동영상을 선택해 가이드를 겹칠 수 있다. 실시간 센서 영상은 아니다.
2. **다른 기기의 네트워크 카메라**: 관리되지 않은 다른 iPhone·카메라가 WebRTC/SRT/RTSP 등으로 송출하고 ShotGuide가 네트워크 영상만 수신한다. 로컬 카메라 센서를 열지 않으므로 현재 조건에서 가능한 유일한 실시간 영상 대안이다. 네트워크·앱 설치 정책은 별도 확인이 필요하다.
3. **USB UVC 카메라**: Apple이 공식 지원하는 범위는 iPadOS 17 이상의 USB-C iPad다. 외장 장치도 `AVCaptureDevice`이므로 MDM `allowCamera=false` 아래 동작한다고 단정할 수 없으며, 감독 iPad와 실제 프로파일로 별도 검증해야 한다. iPhone용 대안으로 볼 수 없다.

- [Apple WWDC23 — Meet device selection for external cameras](https://developer.apple.com/videos/play/wwdc2023/10106/)

## ShotGuide 적용 판단

- 내장 센서 직접 접근을 위한 추가 코드 변경: **적용 대상 없음**
- 현재 `.restricted` 감지와 MDM 관리자 안내: **유지**
- MDM을 수정할 수 없는 동일 iPhone에서 실시간 영상이 반드시 필요할 때: **별도 송신 기기의 네트워크 영상 수신 기능을 신규 요구사항으로 설계**
- 관리자가 협조 가능한 경우: iOS/iPadOS 26 이상 감독 기기에서 `allowedCameraRestrictionBundleIDs`에 `com.taption.shotguide`를 허용하는 것이 유일한 공식 내장 카메라 경로

## 판정 기준

“대체 경로”로 인정하려면 iOS 26 감독 기기, `allowCamera=false`, 일반 TestFlight 서명 상태에서 `AVAuthorizationStatus.restricted`임에도 내장 센서 프레임을 반복 획득하는 공개 재현 코드가 있어야 한다. Apple 문서와 조사한 GitHub 구현에서 이 조건을 만족하는 사례는 확인되지 않았다.

