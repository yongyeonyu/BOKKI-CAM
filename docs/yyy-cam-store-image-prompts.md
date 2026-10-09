# BOKKI CAM 판매 이미지 생성 프롬프트

작성일: 2026-09-28 · 최종 반영: STORE28012

BRNALL1008 (2026-10-08): 재생성용 문안의 브랜드를 BOKKI CAM으로 변경했습니다. 아래 STORE28012 원본 경로와 제작 당시 증거는 보존합니다.

## 기록 범위

사진은 ChatGPT Image Gen으로 생성하고, 앱 UI는 실제 시뮬레이터 캡처로 제작했습니다. 현재 보관된 `image-provenance.json`에는 생성 도구와 파일 정보만 있고 당시 도구에 전달한 프롬프트 전문은 없습니다. **아래 사진 프롬프트는 결과물과 사용자 수정 지시를 바탕으로 재구성한 재생성용 문안이며, 당시 입력 원문이 아닙니다.** 동일한 결과가 필요하면 기존 PNG를 원본으로 사용하세요.

자산 폴더: `build/validation/STORE28002/`
렌더러: `build/validation/STORE28002/render-v2.cjs`
최종 문구: `build/validation/STORE28002/content-v2.json`

## 공통 사진 생성 지시

```text
Create a photorealistic camera sample photograph for the BOKKI CAM App Store marketing images. Generate only the photographic scene. No app UI, phone frame, typography, logos, watermarks, dashboard, guides, or recording controls. Those elements will come from actual app simulator captures. Use natural light, realistic anatomy and photographic detail. Preserve enough space around important subjects so the face, helmet, and pose are not cut off when composed into a preview.
```

## 1. 수평 고정 — 바다 풍경

파일: `coast-scene.png`
용도: 수평 고정 화면의 카메라 사진과 판매 이미지 배경.

```text
A photorealistic coastal sunset in Jeju, Korea. Dark volcanic basalt rocks in the foreground, textured ocean waves, a small distant lighthouse, and warm orange-pink light beneath layered evening clouds. The sea horizon must be straight and level. Vertical photographic composition with ample sky and sea. No people, no phone, no interface, no lettering.
```

최종 구성 지시: 바다 배경 앞에 실제 앱 UI가 담긴 폰을 약 -12도로 기울여 배치합니다. 폰 화면 속 바다 수평선은 폰 화면의 가로축과 평행하게 보이게 합니다. 수평 유지 아이콘은 노란색 활성 모습으로 표시합니다. 하단 설명을 폰이 가리지 않게 충분한 간격을 둡니다.

활성 아이콘은 캡처 전용 시뮬레이터의 `-StoreHorizonActiveUI` 표시 fixture로 실제 `level.fill` 아이콘을 렌더한 것입니다. 모션 센서나 실기기 수평 보정이 검증됐다는 의미는 아닙니다.

## 2. 자전거 — 핸들 위에서 앞을 보는 풍경

파일: `cycling-forward.png`
용도: 멀티카메라 후면 화면, 자전거 속도·고도 대시보드.

```text
Photorealistic forward-facing bicycle camera view from just above the handlebars, riding along a riverside cycling path in Seoul at golden hour. Show part of the handlebars naturally along the lower edge. The clear path stretches forward, with river, trees, and a distant city skyline. No cyclist ahead and no rear view of another rider. The viewpoint belongs to the person riding this bicycle. Natural perspective and realistic light. No dashboard, phone, text, or app UI.
```

사용자 핵심 수정: 뒤에서 자전거 타는 사람을 따라가는 사진이 아니라, 핸들 위에서 전방 풍경을 촬영하는 시점입니다. 실제 속도계·고도 대시보드 UI를 함께 사용합니다.

## 3. 멀티카메라 — 자전거 주행자 셀카

파일: `cyclist-selfie.png`
용도: 실제 멀티캠 전면 PiP 및 개별 저장 셀카 영상 카드.

```text
A photorealistic front-facing selfie camera photograph of an adult Korean woman cycling beside a river in Seoul. She wears a bicycle helmet and an olive green cycling jersey. Natural, relaxed expression, realistic skin and proportions, warm outdoor light. Include her entire helmet, face, shoulders, and upper torso with space around her head. The background is a riverside cycling route. No phone, interface, lettering, or watermark.
```

최종 구성 지시: 전면 셀카 PiP를 툴바 아래로 내려 얼굴이 가려지지 않게 합니다. 하단에는 셀카 영상과 풍경 영상을 별도 카드로 제시해 **동시 촬영, 두 영상 개별 저장**을 강조합니다. 셀카 카드는 `object-fit: contain`으로 원본 전체를 표시해 얼굴과 헬멧이 잘리지 않게 합니다.

## 4. 직접 그린 가이드 — 첫 촬영

파일: `portrait-scene.png`
용도: 첫 번째 가이드 촬영, 프롬프터·마이크·LUT 예시 사진.

```text
A photorealistic portrait of an adult Korean woman wearing a cream-colored shirt, seated at an outdoor riverside cafe. A relaxed pose with one hand near her cheek, natural expression, soft daylight, realistic skin texture and anatomy. Include her head, shoulders, arms, and upper torso with comfortable framing. Background shows the cafe and river. No guide outline, app UI, phone, text, or watermark.
```

## 5. 직접 그린 가이드 — 다른 날, 다른 장소

파일: `portrait-garden.png`
참조 이미지: `portrait-scene.png`
실제 캡처 파일명: `capture-guides-blue.png` (이름은 blue이지만 최종 사진은 garden 버전).

```text
Use the reference portrait to preserve the same woman's identity. Photograph her on a different day in a different location: a garden cafe with greenery instead of the original riverside cafe. Change her outfit to a blue shirt. Keep a similar overall framing and hand-near-cheek pose, but do not duplicate the exact pose: vary her head angle, hand position, and expression slightly, as a real repeat photo would. Natural photographic lighting and anatomy. No red outline, interface, text, or watermark.
```

최종 구성 지시: 두 사진은 다른 옷과 다른 배경, 비슷하지만 완전히 같지 않은 자세로 표현합니다. 동일한 빨간 인물 윤곽 가이드를 실제 앱의 OverlayVectorDocument로 표시합니다. 두 실제 UI 캡처를 겹쳐 배치해 직접 그린 가이드로 비슷한 구도를 반복 촬영한다는 의미를 전달합니다. 빨간 선을 Image Gen으로 그리지 않습니다.

## 사용하지 않는 이전 시안

- `cycling-scene.png`: 자전거 주행자를 뒤에서 따라가는 이전 원본. 최종 전방 풍경에는 `cycling-forward.png`를 사용합니다. 앱 번들 안의 같은 이름 파일은 전방 사진으로 교체된 적이 있으므로 자산 폴더 원본 기준으로 확인합니다.
- `portrait-blue.png`: 옷 색만 바뀌고 자세·배경이 같은 이전 시안. 최종 반복 촬영 비교에는 `portrait-garden.png`를 사용합니다.

## 실제 UI 및 합성 규칙

- 앱 UI를 Image Gen으로 그리지 않습니다. 캡처 전용 시뮬레이터에서 실제 SwiftUI/UIKit 화면을 사용합니다.
- 카메라 사진만 생성 이미지로 주입합니다. UI의 수치·센서 상태는 시뮬레이터 예시입니다.
- 프롬프터 문구는 “대본을 보면서 촬영”을 사용합니다.
- 마이크는 실제 입력 파형 위젯을 사용합니다. 출시 후보에 포함되지 않은 독립 오디오 두 트랙이나 미검증 AirPods 음질 향상을 홍보하지 않습니다.
- 멀티카메라의 두 개 **영상** 개별 저장과 독립 **오디오** 두 트랙은 서로 다른 기능입니다.
- 결과물은 한국어·영어 각각 7장, 1242 × 2688 PNG입니다.
- 현재 이미지 제작 기록은 App Store 업로드 또는 심사 제출 완료를 뜻하지 않습니다.

## 최종 한영 문구

### HORIZON LOCK

- 한국어: 폰은 기울어도, / 화면 속 바다는 수평.
- 설명: 바다 수평선은 화면의 가로선에 맞춰 반듯하게.
- English: Tilt your phone. / Keep the sea level.
- Description: Keep the sea horizon aligned with your screen.

### MULTI CAMERA

- 한국어: 셀카와 풍경, 동시에. / 영상은 각각 저장.
- 설명: 전·후면을 동시에 촬영하고 두 개의 영상으로 개별 저장하세요.
- English: Selfie and scenery. / Two separate videos.
- Description: Record front and rear cameras together. Save each as its own video.

### TELEPROMPTER

- 한국어: 대본을 보면서 / 촬영
- 설명: 내 스크립트를 촬영 화면에서 바로 확인하세요.
- English: Film while reading / your script.
- Description: Keep your own script in view while recording.

### CUSTOM GUIDES

- 한국어: 다른 날, 다른 장소. / 내 구도는 비슷하게.
- 설명: 내가 그린 가이드에 맞춰 비슷한 구도와 자세로 촬영하세요.
- English: New day. New place. / A familiar frame.
- Description: Use your own outline guide to recreate a similar pose and composition.

### RIDE DASHBOARD

- 한국어: 달리는 풍경 위에, / 속도·고도 대시보드.
- 설명: 자전거 주행 정보를 촬영 화면의 대시보드로 확인하세요.
- English: Your ride. Your speed. / Your elevation.
- Description: See cycling speed and elevation on your camera dashboard.

### ENHANCED MICROPHONE

- 한국어: 소리의 흐름을 / 눈으로 확인하다.
- 설명: 실제 마이크 위젯에서 입력 파형을 확인하세요.
- English: See your sound. / As you record.
- Description: Monitor input waveforms in the microphone widget.

### LUT COLOR

- 한국어: 내 장면에 / 나만의 색을.
- 설명: LUT와 강도 조절로 원하는 색감을 찾으세요.
- English: Your scene. / Your color.
- Description: Find your look with LUTs and intensity controls.

## 다시 렌더하기

프로젝트 루트에서 실행합니다. 기존 원본 UI 캡처와 생성 사진을 사용하며 새 Image Gen 호출은 하지 않습니다.

```sh
/Users/u_mo_c/.cache/codex-runtimes/codex-primary-runtime/dependencies/node/bin/node build/validation/STORE28002/render-v2.cjs
```

출력: `ko-01-horizon.png`부터 `ko-07-lut.png`, 해당 영문 이미지 및 `ko-contact-sheet.png`, `en-contact-sheet.png`.
