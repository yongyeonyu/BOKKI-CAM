# 기기별 기능 표 (HWGATE1105)

코드: `ShotGuideCameraKit/Sources/DeviceHealthKit/DeviceFeatureTable.swift`. 사양 원본과 출처: `docs/device-specs/`. 카메라 지원 여부는 앱이 실행 중에 AVFoundation으로 다시 확인합니다.

## 규칙

- 같은 칩·메모리는 같은 기능을 씁니다(사용자 결정). 몸체가 크게 다른 Duo는 따로 둡니다.
- 실제로 측정한 기기는 iPhone 11 Pro(`iPhone12,3`), iPhone 18 Pro Max(`iPhone19,7`) 두 대뿐입니다. 나머지 근거는 추론입니다.
- 고사양 LUT(LUTPIXEL1111·LUTTONE1111, 사용자 결정 2026-11-11)는 iPhone 18 Pro·Pro Max(`iPhone19,2`, `19,3`, `19,7`)에서만 켭니다. 공식 필터를 픽셀마다 계산하고 로컬 톤을 더하며, LUT 목록에 CPU 아이콘이 붙습니다. `DeviceFeatures.gradesFormulaPerPixel`.
- 표에 없는 iPhone(이 표보다 새 기종)은 영상 LUT를 30 fps까지 실시간으로 하고 실시간 합성은 하지 않습니다(UNLISTED1114, 사용자 결정 2026-11-14). iPad는 꺼짐입니다.
- IPADMAC1206(12/6 사용자 결정): 앱은 iPhone·iPad 빌드(`TARGETED_DEVICE_FAMILY = "1,2"`)이고 iPad 지원은 유지합니다(12/9 결정, App Store에 한 번 나가면 iPad를 뺄 수 없음). Mac Catalyst 빌드도 되지만 Mac 앱은 필요 없어 실행·출시하지 않습니다(12/8 결정). iPad는 세로 전체 화면만(`UIRequiresFullScreen`), 위 막대와 아래 렌즈·모드 줄은 폭 480pt로 가운데(`CameraControlsView.maxControlsWidth`). Mac도 표에 없는 기기라 iPad처럼 실시간 LUT·합성·Voice Clear가 꺼집니다. 카메라 화면은 모든 기기에서 세로 캔버스입니다(`AppOrientationGate.fixesPortraitCanvas`).
- Mac에 없는 것(MACCAT1206, 코드에서 `targetEnvironment(macCatalyst)`로 막음): HUD 지도(MapLibre에 Catalyst 슬라이스 없음, 레이더 화면으로 대체), 잠금화면 카메라 확장, 백그라운드 계속 처리(창이 열린 동안 바로 합성, 작업 핸들러도 등록하지 않음 — FIRSTGAP1209), 지연 사진 전달, Bluetooth 고음질 녹음, `.lowLatency` 손떨림 보정, Intel Mac(x86_64 제외, Float16). 미리보기 각도는 세로 계산 대신 시스템 각도(`RotationCoordinator`, 없으면 0°)를 씁니다(FIRSTGAP1209, 실행 확인 안 함).
- Duo는 12/6 결정으로 펼쳐도 iPhone 폭 세로 열(양옆 검은 띠)로 둡니다. 전체 화면으로 하면 화면이 몸체와 따로 돌아 아이콘이 90° 돌아가므로, 실기기가 생긴 뒤 회전 계산(`cameraContentRotationDegrees`)부터 다시 봅니다.
- A13 iPhone 11·11 Pro·11 Pro Max는 실시간 LUT를 60 fps까지 켜되, 번짐(bloom·halation·glow)이 있는 룩은 30 fps까지입니다(4K60 번짐 룩은 프레임 누락이 커서 막음). 같은 기종들은 Multi Camera + Horizon을 끕니다(30 fps 유지 불가, 저장된 Horizon 선택을 Multi Camera로 가져가지 않음). SE(2nd)는 실시간 LUT가 꺼져 있습니다.
- iPhone 12~17의 실시간 LUT는 4K30까지(11/5 결정). 실시간 합성은 iPhone 15 Pro 이상으로 넓혔고(LIVECOMP1107) 15 Pro~17은 미측정 추론입니다.
- iPhone 18 전용: 16:9·손떨림 보정을 출력 2개로 촬영 중에도 바로 바꾸는 것(11/7 결정). Dual Aspect 후면 회전은 Auto(저장돼 있던 270°를 되돌림, 11/8).
- REALTIME1116: Multi Camera에서 실시간 합성을 못 한 테이크(발열·Horizon 외 거절)의 "Finish?" 질문은 A20 Pro(iPhone 18 Pro·Pro Max)에서만 묻지 않고 바로 합성해 저장합니다. 나머지 기종은 묻습니다(`DeviceFeatures.finishesMultiCameraWithoutAsking`, 거절 재현은 `-ShotGuideUITestForceDeferredPiP`). Multi Camera는 4K30까지입니다. 4K60을 요청하면 30 fps로 내려가고 `front_frame_rate_fallback`·`back_frame_rate_fallback`을 남깁니다.
- REALTIME1116 Video GPS HUD(사용자 결정 11/16: Video 화면의 지도 버튼, 기본 꺼짐): 실시간 LUT가 되는 기종·fps에서는 녹화 중 프레임에 HUD를 그려 파일 1개로 저장합니다(HUD 없는 원본은 남기지 않음, 사용자 결정 11/17; `hudBakedLive`, `DeviceFeatures.drawsVideoHUDLive`). A13은 30 fps까지(`liveHUDMaxFrameRate`, 11/17: 30 fps 제한 유지). 그 밖(그 fps를 넘는 촬영, Horizon·ProRes·영역 LUT·소프트웨어 조리개, 실시간 LUT가 꺼진 기종)은 원본을 저장한 뒤 HUD 사본을 묻지 않고 만듭니다(4K60 LUT+HUD는 누락이 커서 정지 후 합성).
- CINEMA60FPS1122(11/22, 사용자 결정: iPhone 14 Pro부터): 영상 Light(Glow·Starlight)와 시네마 기법은 Video 30 fps까지 그리고, A16 이상(iPhone 14 Pro·Pro Max, 15 계열 이후 전부, 표에 없는 새 iPhone 포함)에서 60 fps까지 그립니다(`videoEffectMaxFrameRate`). 실측은 iPhone 18 Pro Max뿐입니다(4K60 프레임당 7.0~9.5 ms, 못 그린 프레임 0). 나머지는 칩 등급 근거이며 미측정입니다. 실시간 LUT가 30 fps까지인 기종은 60 fps에서 룩을 함께 켜면 효과가 그려지지 않습니다. iPhone 11 Pro는 30 fps에서 17.5~26.5 ms라 30 유지.
- NEXT1128 시네마 사진(11/29): RAM 5 GiB 미만 기기(4 GB급 이하)는 번짐·광원 층을 긴 변 2016에서 계산하고 색과 사진의 세부는 전체 해상도로 둡니다(`MultiPhotoProductionResultPolicy.cinemaStillLayerLongEdge`, Single·Multi Photo 공통). 12 MP 전체 해상도에서는 iPhone 11 Pro의 Multi Photo가 메모리 부족으로 종료됐습니다.
- NEXT1126 시네마 영상 1080p 상한(12/14 사용자 결정): A13 기종(`iPhone12,1`, `12,3`, `12,5`, `12,8`)은 4K30 시네마가 프레임 예산(33 ms)의 약 2배(60.8 ms)라 실시간 시네마 영상 상한을 짧은 변 1080p(`DeviceFeatures.cinemaVideoMaxShortSide = 1_080`)로 제한합니다.
- REALTIME1116 실시간 Voice Clear: 녹화 중 마이크 샘플을 `AUSoundIsolation`에 통과시켜 두 번째 오디오 파일에 씁니다(`LiveVoiceIsolationWriter`). 모든 iPhone(A13 이상, 표에 없는 새 기종 포함)에서 켭니다(`DeviceFeatures.isolatesVoiceLive`, 사용자 결정 11/17). iPad는 꺼짐. `-camera.audio.liveVoiceClear NO`로 끌 수 있습니다.
- Multi Photo 합성(Merge)은 숨겨져 있습니다(MERGEOFF1120). 코드에는 iPhone 11, 11 Pro, 11 Pro Max, SE(2nd)에서 끄는 게이트가 남아 있습니다(MPCOMP1106: 세 장이 50 ms 안에 찍혀야 하는데 iPhone 11 Pro는 그 기준을 넘음). 기능을 다시 열 때 이 게이트를 먼저 확인합니다.
- 시뮬레이터로는 성능을 확인할 수 없습니다. 실제 카메라, 하드웨어 인코더, 발열이 없습니다.

## iPhone

| 기종 | 식별자 | 칩 | 메모리 | 후면 | 전면 | 실시간 LUT | 실시간 합성 | 근거 |
|---|---|---|---|---|---|---|---|---|
| iPhone 11 | iPhone12,1 | A13 Bionic | 4 GB | 12/12 MP | 12 MP | 60 fps까지(번짐 룩 30) | 끔 | 같은 칩·메모리 |
| iPhone 11 Pro | iPhone12,3 | A13 Bionic | 4 GB | 12/12/12 MP | 12 MP | 60 fps까지(번짐 룩 30) | 끔 | 측정 |
| iPhone 11 Pro Max | iPhone12,5 | A13 Bionic | 4 GB | 12/12/12 MP | 12 MP | 60 fps까지(번짐 룩 30) | 끔 | 같은 칩·메모리 |
| iPhone SE (2nd generation) | iPhone12,8 | A13 Bionic | 3 GB | 12 MP | 7 MP | 끔 | 끔 | 같은 칩, 메모리 적음, 미측정 |
| iPhone 12 mini | iPhone13,1 | A14 Bionic | 4 GB | 12/12 MP | 12 MP | 30 fps까지 | 끔 | 측정 기기보다 새 칩, 미측정 |
| iPhone 12 | iPhone13,2 | A14 Bionic | 4 GB | 12/12 MP | 12 MP | 30 fps까지 | 끔 | 측정 기기보다 새 칩, 미측정 |
| iPhone 12 Pro | iPhone13,3 | A14 Bionic | 6 GB | 12/12/12 MP | 12 MP | 30 fps까지 | 끔 | 측정 기기보다 새 칩, 미측정 |
| iPhone 12 Pro Max | iPhone13,4 | A14 Bionic | 6 GB | 12/12/12 MP | 12 MP | 30 fps까지 | 끔 | 측정 기기보다 새 칩, 미측정 |
| iPhone 13 mini | iPhone14,4 | A15 Bionic | 4 GB | 12/12 MP | 12 MP | 30 fps까지 | 끔 | 측정 기기보다 새 칩, 미측정 |
| iPhone 13 | iPhone14,5 | A15 Bionic | 4 GB | 12/12 MP | 12 MP | 30 fps까지 | 끔 | 측정 기기보다 새 칩, 미측정 |
| iPhone 13 Pro | iPhone14,2 | A15 Bionic | 6 GB | 12/12/12 MP | 12 MP | 30 fps까지 | 끔 | 측정 기기보다 새 칩, 미측정 |
| iPhone 13 Pro Max | iPhone14,3 | A15 Bionic | 6 GB | 12/12/12 MP | 12 MP | 30 fps까지 | 끔 | 측정 기기보다 새 칩, 미측정 |
| iPhone SE (3rd generation) | iPhone14,6 | A15 Bionic | 4 GB | 12 MP | 7 MP | 30 fps까지 | 끔 | 측정 기기보다 새 칩, 미측정 |
| iPhone 14 | iPhone14,7 | A15 Bionic | 6 GB | 12/12 MP | 12 MP | 30 fps까지 | 끔 | 측정 기기보다 새 칩, 미측정 |
| iPhone 14 Plus | iPhone14,8 | A15 Bionic | 6 GB | 12/12 MP | 12 MP | 30 fps까지 | 끔 | 측정 기기보다 새 칩, 미측정 |
| iPhone 14 Pro | iPhone15,2 | A16 Bionic | 6 GB | 48/12/12/12 MP | 12 MP | 30 fps까지 | 끔 | 측정 기기보다 새 칩, 미측정 |
| iPhone 14 Pro Max | iPhone15,3 | A16 Bionic | 6 GB | 48/12/12/12 MP | 12 MP | 30 fps까지 | 끔 | 측정 기기보다 새 칩, 미측정 |
| iPhone 15 | iPhone15,4 | A16 Bionic | 6 GB | 48/12/12 MP | 12 MP | 30 fps까지 | 끔 | 측정 기기보다 새 칩, 미측정 |
| iPhone 15 Plus | iPhone15,5 | A16 Bionic | 6 GB | 48/12/12 MP | 12 MP | 30 fps까지 | 끔 | 측정 기기보다 새 칩, 미측정 |
| iPhone 15 Pro | iPhone16,1 | A17 Pro | 8 GB | 48/12/12/12 MP | 12 MP | 30 fps까지 | 켬 (미측정, LIVECOMP1107) | 측정 기기보다 새 칩, 미측정 |
| iPhone 15 Pro Max | iPhone16,2 | A17 Pro | 8 GB | 48/12/12/12 MP | 12 MP | 30 fps까지 | 켬 (미측정, LIVECOMP1107) | 측정 기기보다 새 칩, 미측정 |
| iPhone 16 | iPhone17,3 | A18 | 8 GB | 48/12/12 MP | 12 MP | 30 fps까지 | 켬 (미측정, LIVECOMP1107) | 측정 기기보다 새 칩, 미측정 |
| iPhone 16 Plus | iPhone17,4 | A18 | 8 GB | 48/12/12 MP | 12 MP | 30 fps까지 | 켬 (미측정, LIVECOMP1107) | 측정 기기보다 새 칩, 미측정 |
| iPhone 16 Pro | iPhone17,1 | A18 Pro | 8 GB | 48/12/48/12 MP | 12 MP | 30 fps까지 | 켬 (미측정, LIVECOMP1107) | 측정 기기보다 새 칩, 미측정 |
| iPhone 16 Pro Max | iPhone17,2 | A18 Pro | 8 GB | 48/12/48/12 MP | 12 MP | 30 fps까지 | 켬 (미측정, LIVECOMP1107) | 측정 기기보다 새 칩, 미측정 |
| iPhone 16e | iPhone17,5 | A18 | 8 GB | 48/12 MP | 12 MP | 30 fps까지 | 켬 (미측정, LIVECOMP1107) | 측정 기기보다 새 칩, 미측정 |
| iPhone 17 | iPhone18,3 | A19 | 8 GB | 48/12/48 MP | 18 MP | 30 fps까지 | 켬 (미측정, LIVECOMP1107) | 측정 기기보다 새 칩, 미측정 |
| iPhone 17 Pro | iPhone18,1 | A19 Pro | 12 GB | 48/12/48/48/12 MP | 18 MP | 30 fps까지 | 켬 (미측정, LIVECOMP1107) | 측정 기기보다 새 칩, 미측정 |
| iPhone 17 Pro Max | iPhone18,2 | A19 Pro | 12 GB | 48/12/48/48/12 MP | 18 MP | 30 fps까지 | 켬 (미측정, LIVECOMP1107) | 측정 기기보다 새 칩, 미측정 |
| iPhone Air | iPhone18,4 | A19 Pro | 12 GB | 48/12 MP | 18 MP | 30 fps까지 | 켬 (미측정, LIVECOMP1107) | 측정 기기보다 새 칩, 미측정 |
| iPhone 17e | iPhone18,5 | A19 | 8 GB | 48/12 MP | 12 MP | 30 fps까지 | 켬 (미측정, LIVECOMP1107) | 측정 기기보다 새 칩, 미측정 |
| iPhone 18 Pro | iPhone19,2 | A20 Pro | 12 GB | 48/12/48/48/12 MP | 18 MP | 4K60까지 | 켬 | 같은 칩·메모리 |
| iPhone 18 Pro Max | iPhone19,3, iPhone19,7 | A20 Pro | 12 GB | 48/12/48/48/12 MP | 18 MP | 4K60까지 | 켬 | 측정 |
| iPhone Duo | iPhone19,4 | A20 Pro | 12 GB | 48/12/48 MP | 12 MP | 30 fps까지 | 끔 | 같은 칩, 접이식 몸체, 미측정 |

`iPhone 18`, `18e`는 아직 없습니다. 메모리 일부는 단일 출처입니다(`iphone.json`의 `confidence`).

## iPad

모두 실시간 LUT와 실시간 합성이 꺼져 있습니다. 성능을 측정한 iPad는 없습니다(12/8 iPad Pro 12.9" 6세대 M2에서 화면·촬영 저장·단위 테스트만 확인).

| 기종 | 식별자 | 칩 | 메모리 | 후면 카메라 수 | 후면 최대 |
|---|---|---|---|---|---|
| iPad (8th generation) | iPad11,6, iPad11,7 | A12 Bionic | 3 GB | 1 | 1080p |
| iPad (9th generation) | iPad12,1, iPad12,2 | A13 Bionic | 3 GB | 1 | 1080p |
| iPad (10th generation) | iPad13,18, iPad13,19 | A14 Bionic | 4 GB | 1 | 4K |
| iPad (A16) | iPad15,7, iPad15,8 | A16 | 6 GB | 1 | 4K |
| iPad mini (5th generation) | iPad11,1, iPad11,2 | A12 Bionic | 3 GB | 1 | 1080p |
| iPad mini (6th generation) | iPad14,1, iPad14,2 | A15 Bionic | 4 GB | 1 | 4K |
| iPad mini (A17 Pro) | iPad16,1, iPad16,2 | A17 Pro | 8 GB | 1 | 4K |
| iPad mini (A20 Pro) | iPad19,1, iPad19,2 | A20 Pro | 12 GB | 1 | 4K |
| iPad Air (3rd generation) | iPad11,3, iPad11,4 | A12 Bionic | 3 GB | 1 | 1080p |
| iPad Air (4th generation) | iPad13,1, iPad13,2 | A14 Bionic | 4 GB | 1 | 4K |
| iPad Air (5th generation) | iPad13,16, iPad13,17 | Apple M1 | 8 GB | 1 | 4K |
| iPad Air 11-inch (M2) | iPad14,8, iPad14,9 | Apple M2 | 8 GB | 1 | 4K |
| iPad Air 13-inch (M2) | iPad14,10, iPad14,11 | Apple M2 | 8 GB | 1 | 4K |
| iPad Air 11-inch (M3) | iPad15,3, iPad15,4 | Apple M3 | 8 GB | 1 | 4K |
| iPad Air 13-inch (M3) | iPad15,5, iPad15,6 | Apple M3 | 8 GB | 1 | 4K |
| iPad Air 11-inch (M4) | iPad16,8, iPad16,9 | Apple M4 | 12 GB | 1 | 4K |
| iPad Air 13-inch (M4) | iPad16,10, iPad16,11 | Apple M4 | 12 GB | 1 | 4K |
| iPad Pro 11-inch (1st generation) | iPad8,1, iPad8,2, iPad8,3, iPad8,4 | A12X Bionic | [4, 6] GB | 1 | 4K |
| iPad Pro 11-inch (2nd generation) | iPad8,9, iPad8,10 | A12Z Bionic | 6 GB | 2 | 4K |
| iPad Pro 11-inch (3rd generation) | iPad13,4, iPad13,5, iPad13,6, iPad13,7 | Apple M1 | [8, 16] GB | 2 | 4K |
| iPad Pro 11-inch (4th generation) | iPad14,3, iPad14,4 | Apple M2 | [8, 16] GB | 2 | 4K |
| iPad Pro 12.9-inch (3rd generation) | iPad8,5, iPad8,6, iPad8,7, iPad8,8 | A12X Bionic | [4, 6] GB | 1 | 4K |
| iPad Pro 12.9-inch (4th generation) | iPad8,11, iPad8,12 | A12Z Bionic | 6 GB | 2 | 4K |
| iPad Pro 12.9-inch (5th generation) | iPad13,8, iPad13,9, iPad13,10, iPad13,11 | Apple M1 | [8, 16] GB | 2 | 4K |
| iPad Pro 12.9-inch (6th generation) | iPad14,5, iPad14,6 | Apple M2 | [8, 16] GB | 2 | 4K |
| iPad Pro 11-inch (M4) | iPad16,3, iPad16,4 | Apple M4 | [8, 16] GB | 1 | 4K |
| iPad Pro 13-inch (M4) | iPad16,5, iPad16,6 | Apple M4 | [8, 16] GB | 1 | 4K |
| iPad Pro 11-inch (M5) | iPad17,1, iPad17,2 | Apple M5 | [12, 16] GB | 1 | 4K |
| iPad Pro 13-inch (M5) | iPad17,3, iPad17,4 | Apple M5 | [12, 16] GB | 1 | 4K |

iPad mini (A20 Pro)는 iPadOS 27부터입니다. 식별자 일부는 출처가 엇갈립니다(`ipad.json`).
