# Apple Dual Capture API 조사 (2026-11-05)

**결론: 공개 API에 Dual Capture 전용 API는 없습니다.** 앱에서 쓸 수 있는 공개 경로는 `AVCaptureMultiCamSession`입니다.

| 확인한 곳 | 결과 |
|---|---|
| iPhoneOS27.2 SDK 공개 헤더 전체 (`*.h`, `*.swiftinterface`) | "dual capture" 없음 |
| AVFoundation 공개 헤더 | `AVCaptureMultiCamSession`, `isMultiCamSupported`, `hardwareCost`, `systemPressureCost`, `supportedMultiCamDeviceSets` |
| `AVFoundation.tbd` (링크 심볼, 문서 아님) | `AVCaptureMultiCamClientCompositingData`, `AVCaptureMultiCamClientCompositingMetadataCompositionPictureInPictureRectKey`. 공개 헤더에 없어 비공개로 취급 |
| WWDC19 249, AVMultiCamPiP 샘플 | 합성은 앱이 직접 (별도 data output + Metal) |
| WWDC26 303 | Dual Capture 언급 없음, `hardwareCost`만 |
| 개발자 문서 페이지 | 본문을 받지 못해 확인 못 함. 헤더로 대신 확인 |

- 비공개 심볼은 쓰지 않습니다. App Store 거부 위험이 있습니다(`idea.md`).
- Apple 카메라 앱이 어떤 경로를 쓰는지는 공개되지 않았습니다. 위 심볼 이름은 Apple 내부 합성 경로가 있을 가능성을 보여 줄 뿐, 증거는 아닙니다.
- "어떤 iPhone도 4K를 멀티캠 포맷으로 보고하지 않는다"는 외부 블로그 주장은 우리 측정과 맞지 않습니다. iPhone 11 Pro와 18 Pro Max 모두 `AVCaptureMultiCamSession`으로 3840×2160 두 파일을 저장했습니다.
- 앱에서 4K30 Dolby Vision이 되는지는 iPhone 18에서 포맷 목록을 읽어 확인해야 합니다.
