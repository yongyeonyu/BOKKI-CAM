# 기기별 기능 표 (HWGATE1105)

코드: `ShotGuideCameraKit/Sources/DeviceHealthKit/DeviceFeatureTable.swift`. 사양 원본과 출처: `docs/device-specs/`. 카메라 지원 여부는 앱이 실행 중에 AVFoundation으로 다시 확인합니다.

## 규칙

- 같은 칩·메모리는 같은 기능을 씁니다(사용자 결정). 몸체가 크게 다른 Duo는 따로 둡니다.
- 실제로 측정한 기기는 iPhone 11 Pro(`iPhone12,3`), iPhone 18 Pro Max(`iPhone19,7`) 두 대뿐입니다. 나머지 근거는 추론입니다.
- 고사양 LUT(LUTPIXEL1111·LUTTONE1111, 사용자 결정 2026-11-11)는 iPhone 18 Pro·Pro Max(`iPhone19,2`, `19,3`, `19,7`)에서만 켭니다. 공식 필터를 픽셀마다 계산하고 로컬 톤을 더하며, LUT 목록에 CPU 아이콘이 붙습니다. `DeviceFeatures.gradesFormulaPerPixel`.
- 표에 없는 iPhone(이 표보다 새 기종)은 영상 LUT를 30 fps까지 실시간으로 하고 실시간 합성은 하지 않습니다(UNLISTED1114, 사용자 결정 2026-11-14). iPad는 꺼짐입니다. 앱은 iPhone 전용 빌드(`TARGETED_DEVICE_FAMILY = 1`)라 iPad에서는 호환 모드로 돕니다.
- A13 iPhone 11·11 Pro·11 Pro Max는 실시간 LUT를 60 fps까지 켜되, 번짐(bloom·halation·glow)이 있는 룩은 30 fps까지입니다. iPhone 11 Pro 4K60에서 번짐 룩은 약 3,660프레임 중 131~663 누락, 번짐 없는 룩은 13 이하였습니다. 4K30은 발열 2에서 시작한 10분에서도 누락 3~5로 통과했습니다. 같은 기종들은 Multi Camera + Horizon을 끕니다(30 fps 유지 불가, 저장된 Horizon 선택을 Multi Camera로 가져가지 않음). SE(2nd)는 실시간 LUT가 꺼져 있습니다.
- iPhone 12~17의 실시간 LUT는 4K30까지(11/5 결정, iPhone 14 실측 항목은 닫음). 실시간 합성은 iPhone 15 Pro 이상으로 넓혔고 15 Pro~17 실기기 발열·누락은 미확인입니다(LIVECOMP1107).
- iPhone 18 전용: 16:9·손떨림 보정을 출력 2개로 촬영 중에도 바로 바꾸는 것(11/7 결정). Dual Aspect 후면 회전은 Auto(저장돼 있던 270°를 되돌림, 11/8).
- REALTIME1116: Multi Camera에서 실시간 합성을 못 한 테이크(발열·Horizon 외 거절)의 "Finish?" 질문은 A20 Pro(iPhone 18 Pro·Pro Max)에서만 묻지 않고 바로 합성해 저장합니다. 나머지 기종은 묻습니다. `DeviceFeatures.finishesMultiCameraWithoutAsking`. iPhone 18 Pro Max 1080p30 2회: 정지→원본 2개+PiP 합성본 사진 앱 저장 3.4~3.7초(`-ShotGuideUITestForceDeferredPiP`로 실시간 합성 거절을 재현). 4K30 60초×3: 묻지 않은 합성 저장 27.2~27.3초, 실시간 합성 저장 2.3초(원본 1.2초), 4K30 10분 실시간 합성 26.0초(원본 6.3초), 발열 1 유지. Multi Camera는 4K30까지입니다. 4K60을 요청하면 30 fps로 내려가고 `front_frame_rate_fallback`·`back_frame_rate_fallback`을 남깁니다(카메라별 fps를 60으로 준 재측정 2회, 실시간 2.3~2.5초·묻지 않은 합성 27.3~28.4초).
- REALTIME1116 Video GPS HUD(사용자 결정 11/16: Video 화면의 지도 버튼, 기본 꺼짐): 실시간 LUT가 되는 기종·fps에서는 녹화 중 프레임에 HUD를 그려 파일 1개로 저장합니다(HUD 없는 원본은 남기지 않음, 사용자 결정 2026-11-17; `hudBakedLive`, `DeviceFeatures.drawsVideoHUDLive`). A13은 30 fps까지(`liveHUDMaxFrameRate`, 사용자 결정 2026-11-17: 30 fps 제한 유지). 그 밖(그 fps를 넘는 촬영, Horizon·ProRes·영역 LUT·소프트웨어 조리개, 실시간 LUT가 꺼진 기종)은 원본을 저장한 뒤 HUD 사본을 묻지 않고 만듭니다. iPhone 11 Pro Debug 60초×3: 1080p30 HUD 누락 0·저장 0.6~1.5초, 4K30 HUD 누락 7/5,410·저장 0.8~1.5초, 4K30 LUT+HUD 누락 233/5,415(약 4%)·저장 1.9~2.1초(같은 조건 LUT만은 누락 0), 4K60 LUT+HUD는 약 절반 누락이라 정지 후 합성으로 돌림. 정지 후 HUD 사본 4K30은 44.5~55.4초.
- REALTIME1116 실시간 Voice Clear: 녹화 중 마이크 샘플을 `AUSoundIsolation`에 통과시켜 두 번째 오디오 파일에 씁니다(`LiveVoiceIsolationWriter`). 모든 iPhone(A13 이상, 표에 없는 새 기종 포함)에서 켭니다(`DeviceFeatures.isolatesVoiceLive`, 사용자 결정 2026-11-17). iPad는 꺼짐. `-camera.audio.liveVoiceClear NO`로 끌 수 있습니다. iPhone 11 Pro 60초×3, 마이크 Back(전후 마이크 쌍): 정지→저장 1080p30 6.1~6.6초 → 1.4~1.6초, 4K30 7.3~7.4초 → 2.3~2.7초, 음성 처리 시간은 오디오 길이의 약 24%(4K30 LUT+HUD와 함께일 때 13~14%), 무음 대체 0, 영상 누락 증가 없음. 음성과 화면의 실제 싱크는 귀로 확인하지 않았습니다.
- LUT 선택 화면은 아직 기종별 fps 제한을 보여 주지 않습니다(backlog).
- Multi Photo 합성은 iPhone 11, 11 Pro, 11 Pro Max, SE(2nd)에서 끕니다(MPCOMP1106). 합성은 세 장이 50 ms 안에 찍혀야 하는데, iPhone 11 Pro에서는 측정한 34장 모두 식은 상태에서도 이 기준을 넘었습니다(2026-11-06 직접 촬영 969 ms). 끄면 렌즈별 사진만 저장되고 큐에 남지 않습니다. iPhone 18 Pro Max는 켠 채로 둡니다.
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

모두 실시간 LUT와 실시간 합성이 꺼져 있습니다. 측정한 iPad가 없습니다.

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
