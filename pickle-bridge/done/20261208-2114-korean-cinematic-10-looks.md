---
id: 20261208-2114-korean-cinematic-10-looks
created_at: 2026-12-08T21:14+09:00
status: done
finished_at: 2026-12-14T09:38+09:00
commit: 5c4639f
title: 엔진에 한국 감성 시네마틱 10종 룩 추가 (수식 레시피 + 마감)
from: 비야
basis: 대표 직접 지시 (2026-12-08 21:12) — Boori LUT 팩 링크를 보내며 「이거처럼 필터 만들게 bokki filter에 브릿지로 얼려」. 이 문서는 그 지시를 엔진(ENGSHARE1102 원본)에서 처리하는 쪽이다.
---

## 0. 한 줄 요약

BOKKI Filter·BOKKI CAM이 함께 쓰는 엔진(`CameraLUTKit`)에 **한국 감성 10종**을 **수식 레시피**(큐브 파일 없음, `replacesCube: true`)로 넣는다. 색은 전부 이 저장소에서 처음부터 설계한 값이고, **타사 LUT 파일·수치를 사거나 열어 보거나 옮기지 않는다**. 앱 쪽 배치(그룹·무료/PRO·장면 태그·문서)는 BOKKI Filter 저장소 브릿지 `20261208-2114-korean-cinematic-10-looks-benchmark`가 맡는다 — **이 저장소의 Filter 파일은 건드리지 않는다**(`SEP0926A01`).

## 1. 근거와 경계

- 근거: 2026-12-08 대표 직접 지시. 벤치마크는 공개 상품 소개 문구에서 읽은 **무드 방향**까지다(야경·쿨톤 도시·필름 회상·음식·낮 인물·여행·청춘·노을·새벽·빈티지 골목).
- `LUTNOCN1031`: 이름은 모두 도시 이름, 중국 도시 없음. 아래 10개는 아직 앱에 없는 한국 도시다.
- `ENGSHARE1102`: 엔진 원본은 이 저장소. 작업이 끝나면 Filter 저장소 세션이 받아 갈 수 있게 커밋 해시와 바뀐 파일을 회신에 적는다.
- **이름은 대표 결정 사항**이지만 여기서 기다리지 않는다. `CameraLUTPresets.renamed`가 있으니 나중에 이름을 바꿔도 저장된 선택·프로필이 따라온다. 지금은 아래 이름으로 넣고, 회신에 "이름은 대표 확인 대기(바꾸면 `renamed`에)"라고 적는다.
- 새 UI 컨트롤은 만들지 않는다(`UIMIN1017A`). 룩 목록은 늘어나지만 그건 콘텐츠다. BOKKI CAM 화면에서 룩 목록이 넘칠 때의 스크롤만 확인한다.

## 2. 넣을 10종 (도시 · 파일 이름 · 무드)

| 도시 | 파일(식별자) | 그룹 | 무드 한 줄 |
| --- | --- | --- | --- |
| Mokpo | `mokpo_moonlit` | Cinematic | 조용한 밤 — 네온 없이 가로등의 따뜻한 빛만, 하늘·그늘은 가라앉고 옅어짐 |
| Chuncheon | `chuncheon_calm` | Cool | 맑고 차분한 쿨톤 — 파랑 캐스트 없이 채도만 낮춘 담백 |
| Gyeongju | `gyeongju_film` | Cinematic | 잔잔한 필름·회상 — 색은 그대로, 암부 들고 하이라이트 눌린 밀키 톤 + halation |
| Jeonju | `jeonju_table` | Clean | 깨끗한 데일리·음식 — 음식의 빨강·주황·초록만 정확히, 접시와 그림자는 중립 |
| Gangneung | `gangneung_airy` | Clean | 밝고 화사한 낮 — 옅은 하늘, 밝고 따뜻한 피부, 부드러운 상단 |
| Geoje | `geoje_warmth` | Warm | 따뜻한 낮 — 초록이 살짝 금색, 피부 채도 유지, 과하지 않은 온기 |
| Yeosu | `yeosu_youth` | Cinematic | 청량한 쿨톤 청춘영화 — 청록 그림자 + 따뜻한 피부, 여름 바다 |
| Suncheon | `suncheon_sunset` | Warm | 해가 낮은 온기 — 하이라이트 온기, 피부 우선, 약한 halation |
| Pohang | `pohang_dawn` | Cool | 블루아워·안개 — 저대비, 암부 들어 올린 푸른 아침 |
| Gunsan | `gunsan_vintage` | Cinematic | 오래된 골목 — 채도 낮춤, 차가운 그늘 + 바랜 온기, 비네트 |

그룹은 느낌별(`LUTGROUP1101`) 그대로다. 새 그룹을 만들지 않는다.

## 3. 코드 — `CameraLUTRecipe.table`에 붙일 것

`Packages/CameraLUTKit/Sources/CameraLUTRender/CameraLUTRecipe.swift`의 `table`에서 해당 그룹 주석 자리(아래 표시)에 넣는다. 아래 값은 **시작값**이다. 측정(6절)으로 다듬되, 방향(무엇을 살리고 무엇을 죽이는가)은 바꾸지 않는다.

```swift
        // MARK: Korean 10 (비야 브리지 20261208-2114) — 열 가지 한국 감성. 타사 파일·수치 없이 처음부터 설계한 값.
        // Clean
        // Jeonju — 하루: 깨끗한 데일리·음식. 음식의 빨강·주황·초록만 정확히 살리고(chromaCeiling으로 과채도 방지),
        // 접시·그림자는 중립. 하이라이트를 눌러 반짝이는 기름이 날아가지 않게 한다.
        "shotguide-jeonju_table": CameraLUTRecipe(
            bands: [
                Band(hue: 25, full: 18, fade: 34, chromaLow: 0.05, chroma: 1.14, lightness: 0.01, chromaCeiling: 0.24),
                Band(hue: 45, full: 16, fade: 32, chromaLow: 0.05, chroma: 1.10, chromaCeiling: 0.24),
                Band(hue: 100, full: 20, fade: 40, hueShift: -4, chroma: 1.06),
                Band(hue: 62, full: 22, fade: 42, chromaHigh: 0.05, chroma: 1.02),
                Band(hue: 215, full: 20, fade: 40, chroma: 0.94)
            ],
            baseChroma: 1.02, warmth: 0.004, highlightWarmth: 0.008,
            contrast: 0.06, shadows: 0.03, highlights: -0.02,
            skinProtection: 0.9, replacesCube: true),
        // Gangneung — 희: 밝고 화사한 낮. 노출은 조금만, 흰색은 살짝 쿨, 하늘은 옅게, 피부는 밝고 따뜻하게.
        // 눈 장면 룩(Otaru, +0.86)과 달리 흰색을 살린다(highlights +).
        "shotguide-gangneung_airy": CameraLUTRecipe(
            bands: [
                Band(hue: 62, full: 24, fade: 44, chroma: 1.06, lightness: 0.03),
                Band(hue: 245, full: 28, fade: 52, chroma: 0.80, lightness: 0.04),
                Band(hue: 135, full: 24, fade: 46, chroma: 0.90, lightness: 0.02)
            ],
            baseChroma: 0.94, warmth: 0.004, shadowWarmth: 0.006, highlightWarmth: -0.014,
            contrast: -0.04, shadows: 0.10, highlights: 0.05,
            skinProtection: 0.85, replacesCube: true, exposure: 0.18),
        // Warm
        // Geoje — 조은: 따뜻한 낮. 골드가 아니라 낮의 온기 — 초록이 살짝 금색으로 기울고 피부는 채도를 지킨다.
        "shotguide-geoje_warmth": CameraLUTRecipe(
            bands: [
                Band(hue: 40, full: 20, fade: 40, hueShift: -5, chroma: 1.12),
                Band(hue: 100, full: 22, fade: 44, hueShift: -12, chroma: 0.95),
                Band(hue: 62, full: 24, fade: 44, chroma: 1.08, lightness: 0.02),
                Band(hue: 245, full: 26, fade: 50, chroma: 0.92, lightness: 0.01)
            ],
            baseChroma: 1.0, warmth: 0.012, shadowWarmth: 0.008, highlightWarmth: 0.014,
            contrast: 0.08, shadows: 0.03, highlights: -0.03, highlightTint: 0.006,
            skinProtection: 0.85, replacesCube: true),
        // Suncheon — 노을빛: 해가 낮은 장면의 인물·브이로그. 하이라이트에 온기를 넣고 피부를 먼저 본다.
        // Geoje(여행 낮)와의 차이는 온기의 자리(하이라이트)와 약한 halation.
        "shotguide-suncheon_sunset": CameraLUTRecipe(
            bands: [
                Band(hue: 35, full: 22, fade: 42, hueShift: -4, chroma: 1.10),
                Band(hue: 62, full: 24, fade: 44, chroma: 1.10, lightness: 0.02),
                Band(hue: 145, full: 26, fade: 48, hueShift: -8, chroma: 0.88),
                Band(hue: 250, full: 26, fade: 50, chroma: 0.85, lightness: -0.01)
            ],
            baseChroma: 1.0, warmth: 0.014, shadowWarmth: 0.006, highlightWarmth: 0.020,
            contrast: 0.12, shadows: 0.03, highlights: -0.06, highlightTint: 0.010,
            skinProtection: 0.85, replacesCube: true),
        // Cinematic
        // Mokpo — 달빛: 조용한 밤. 네온을 만들지 않고 나트륨 가로등만 따뜻하게, 하이라이트를 낮춰 어둠이 검게
        // 뭉개지지 않게. 밤하늘과 그늘은 가라앉고 옅어진다.
        "shotguide-mokpo_moonlit": CameraLUTRecipe(
            bands: [
                Band(hue: 35, full: 26, fade: 48, chromaLow: 0.05, chroma: 1.22, lightness: 0.02),
                Band(hue: 62, full: 24, fade: 44, chromaHigh: 0.04, chroma: 1.45, lightness: 0.04),
                Band(hue: 245, full: 30, fade: 56, chroma: 0.72, lightness: -0.03)
            ],
            baseChroma: 0.82, warmth: -0.006, shadowWarmth: -0.018, highlightWarmth: 0.004,
            contrast: 0.22, shadows: -0.02, highlights: -0.08, shadowTint: 0.016,
            skinProtection: 0.7, replacesCube: true),
        // Gyeongju — 구름: 잔잔한 필름·회상. 색을 돌리지 않고 대비·암부·halation만으로 필름처럼.
        // Copenhagen(분홍·라일락)·Jeju(선명한 초록·빨강)와 정반대 방향.
        "shotguide-gyeongju_film": CameraLUTRecipe(
            bands: [
                Band(hue: 60, full: 22, fade: 44, chroma: 1.06, lightness: 0.02),
                Band(hue: 145, full: 28, fade: 52, hueShift: 8, chroma: 0.86),
                Band(hue: 250, full: 28, fade: 52, chroma: 0.92, lightness: 0.02),
                Band(hue: 25, full: 18, fade: 36, hueShift: 6, chroma: 0.92, lightness: 0.03)
            ],
            baseChroma: 0.86, warmth: 0.006, shadowWarmth: 0.012, highlightWarmth: 0.006,
            contrast: -0.14, shadows: 0.13, highlights: -0.05, shadowTint: 0.012, highlightTint: 0.006,
            skinProtection: 0.85, replacesCube: true),
        // Yeosu — 네온: 청량한 쿨톤 청춘영화. 전기 네온이 아니라 청록 그림자 + 따뜻한 피부, 여름 바다.
        "shotguide-yeosu_youth": CameraLUTRecipe(
            bands: [
                Band(hue: 190, full: 26, fade: 52, hueShift: 8, chroma: 1.20, lightness: 0.02),
                Band(hue: 250, full: 26, fade: 50, chroma: 1.02),
                Band(hue: 135, full: 26, fade: 48, hueShift: 14, chroma: 0.86),
                Band(hue: 62, full: 24, fade: 44, chroma: 1.12, lightness: 0.02),
                Band(hue: 25, full: 16, fade: 32, chroma: 1.04)
            ],
            baseChroma: 0.92, shadowWarmth: -0.018, highlightWarmth: 0.006,
            contrast: 0.12, shadows: 0.04, highlights: -0.05, shadowTint: -0.018,
            skinProtection: 0.8, replacesCube: true),
        // Gunsan — 여운: 오래된 골목. 스타일(필름·세피아·디지카) 없이 채도만 낮추고 차가운 그늘 + 바랜 온기.
        "shotguide-gunsan_vintage": CameraLUTRecipe(
            bands: [
                Band(hue: 35, full: 20, fade: 40, hueShift: 5, chroma: 0.85, lightness: 0.03),
                Band(hue: 100, full: 24, fade: 46, hueShift: -16, chroma: 0.70),
                Band(hue: 245, full: 26, fade: 50, chroma: 0.75, lightness: -0.02),
                Band(hue: 62, full: 22, fade: 42, chroma: 0.90, lightness: 0.02)
            ],
            baseChroma: 0.8, warmth: 0.008, shadowWarmth: -0.008, highlightWarmth: 0.016,
            contrast: -0.02, shadows: 0.10, highlights: -0.10, shadowTint: -0.012, chromaDensity: 0.3,
            skinProtection: 0.55, replacesCube: true, exposure: -0.04),
        // Cool
        // Chuncheon — 감성: 맑고 차분한 쿨톤. Helsinki처럼 파랑을 밀지 않고(blue 1.8) 채도만 낮춘 담백.
        "shotguide-chuncheon_calm": CameraLUTRecipe(
            bands: [
                Band(hue: 200, full: 26, fade: 52, chroma: 1.08, lightness: -0.01),
                Band(hue: 250, full: 24, fade: 50, chroma: 0.90, lightness: -0.02),
                Band(hue: 135, full: 26, fade: 48, hueShift: 6, chroma: 0.82, lightness: 0.01),
                Band(hue: 55, full: 22, fade: 42, hueShift: 3, chroma: 0.92)
            ],
            baseChroma: 0.9, warmth: -0.012, shadowWarmth: -0.010, highlightWarmth: -0.006,
            contrast: 0.06, shadows: 0.03, highlights: -0.03, shadowTint: -0.008,
            skinProtection: 0.8, replacesCube: true),
        // Pohang — 새벽: 블루아워·안개. 대비를 낮추고 암부를 들어 올린다. Helsinki(파랑 강조)·Tromso(낮을 밤으로)와 반대.
        "shotguide-pohang_dawn": CameraLUTRecipe(
            bands: [
                Band(hue: 240, full: 30, fade: 56, chroma: 1.15, lightness: -0.02),
                Band(hue: 200, full: 22, fade: 46, chroma: 1.0),
                Band(hue: 62, full: 22, fade: 42, chroma: 0.95, lightness: 0.02),
                Band(hue: 135, full: 26, fade: 48, chroma: 0.80)
            ],
            baseChroma: 0.82, warmth: -0.014, shadowWarmth: -0.020, highlightWarmth: -0.008,
            contrast: -0.06, shadows: 0.12, highlights: -0.08, shadowTint: -0.020, highlightTint: -0.008,
            skinProtection: 0.6, replacesCube: true),
```

## 4. 코드 — `CameraLUTFinish.table`에 붙일 것

`Packages/CameraLUTKit/Sources/CameraLUTRender/CameraLUTFinish.swift`:

```swift
        // Korean 10 (비야 브리지 20261208-2114): 위치에 따라 달라지는 부분만. 그레인은 넣지 않는다(영상에서 얼룩으로 읽힘).
        "shotguide-mokpo_moonlit": CameraLUTFinish(vignette: 0.28, bloom: 0.18),        // Mokpo — 밤, 가로등 번짐
        "shotguide-chuncheon_calm": CameraLUTFinish(bloom: 0.08),                        // Chuncheon — 맑은 공기
        "shotguide-gyeongju_film": CameraLUTFinish(vignette: 0.06, bloom: 0.10, halation: 0.40), // Gyeongju — 필름
        "shotguide-jeonju_table": CameraLUTFinish(bloom: 0.05),                          // Jeonju — 접시 광택만
        "shotguide-gangneung_airy": CameraLUTFinish(bloom: 0.12),                        // Gangneung — 화사함
        "shotguide-geoje_warmth": CameraLUTFinish(bloom: 0.10),                          // Geoje — 여행 낮
        "shotguide-yeosu_youth": CameraLUTFinish(bloom: 0.08, halation: 0.25),           // Yeosu — 청춘영화
        "shotguide-suncheon_sunset": CameraLUTFinish(bloom: 0.15, halation: 0.15),       // Suncheon — 낮은 해
        "shotguide-pohang_dawn": CameraLUTFinish(vignette: 0.10, bloom: 0.12),           // Pohang — 안개
        "shotguide-gunsan_vintage": CameraLUTFinish(vignette: 0.30, halation: 0.15),     // Gunsan — 오래된 골목
```

## 5. 코드 — `CameraLUTPresets.swift`

1. `cities` 목록에서 각 그룹 블록 끝에 한 줄씩(순서 유지, `LUTORDER1031` Seoul first 그대로):
   - Clean 끝(`night_glow` 뒤): `("jeonju_table", "Jeonju"),` · `("gangneung_airy", "Gangneung"),`
   - Warm 끝(`marrakech_desert` 뒤): `("geoje_warmth", "Geoje"),` · `("suncheon_sunset", "Suncheon"),`
   - Cinematic 끝(`sydney_print` 뒤): `("mokpo_moonlit", "Mokpo"),` · `("gyeongju_film", "Gyeongju"),` · `("yeosu_youth", "Yeosu"),` · `("gunsan_vintage", "Gunsan"),`
   - Cool 끝(`tromso_night` 뒤): `("chuncheon_calm", "Chuncheon"),` · `("pohang_dawn", "Pohang"),`
2. `flags`에 `"🇰🇷"` 10개.
3. `groups`의 해당 배열 끝에 같은 파일 이름 10개.
4. `photoOnly`에 넣지 않는다(10종 모두 영상 사용). 큐브 파일은 만들지 않는다(`replacesCube: true`라 `load`가 identity 자리표시자를 만든다).

## 6. 측정·확인 기준 (숫자로 회신)

1. 빌드·기존 단위 테스트: 통과·실패·건너뜀 수.
2. 10종 각각: `isIdentity == false`, bands ≤ 6(`maximumBands`), 레시피 디코드·인코드 왕복 동일.
3. **구별**: 같은 그룹의 기존 룩과 **평균 OKLab 거리 ×100**을 재서 적는다. 기준 **≥ 3.0**(엔진 관례: Otaru 대 Santorini 1.71 / 5.97). 미달이면 값을 다듬거나, 그래도 안 되면 "병합 후보"로 보고한다. 특히 **Jeonju 대 Seoul**.
4. **피부**: 인물 사진(얼굴 있는 것)에서 얼굴 영역 hue 이동 ≤ 8°, 채도 ≤ 1.15배. 10종 각각 수치.
5. **사진**: 미리보기와 저장 결과 픽셀 동일, 12MP 저장 시간 증가 ≤ 10%.
6. **영상**: 4K 30초 1편에 10종 각각 — 미리보기·녹화·저장 성공, 저장 시간, 오디오 유지. 사진 전용으로 빠지지 않았는지.
7. **기기**: iPhone 11 Pro에서 룩 줄 스크롤·선택·슬라이더 조작이 끊기지 않는지(프레임 수치), 메모리 증가 ≤ 50MB. iPhone 18 Pro Max에서도 같은 확인.
8. **BOKKI CAM 화면**: 룩 목록에서 그룹별로 제자리에 보이고 썸네일이 그려지는지, `test.md`의 실기기 확인 목록에 10종 항목을 넣는지.
9. 돌리지 않은 것은 "돌리지 않았다"고 적는다.

## 7. 하지 말 것

- **타사 LUT 파일 구매·다운로드·열람·역공학·수치 복제 금지.** 위 값은 이 저장소에서 처음부터 설계한 시작값이다.
- 타사 무드 이름(달빛·감성·구름·하루·희·조은·네온·노을빛·새벽·여운)을 룩 이름·앱 문구로 쓰지 않는다.
- 새 그룹("Korea")을 만들지 않는다. 새 UI 컨트롤을 만들지 않는다(`UIMIN1017A`).
- **BOKKI Filter 저장소 파일을 건드리지 않는다**(`SEP0926A01`). Filter 쪽 배치는 다른 문서가 한다.
- 가격·경쟁사 이름을 앱 문구에 쓰지 않는다.
- 커밋·푸시는 이 브릿지 규약(요청 ID 접두어, `[비야 브리지]` 문서 이동 커밋)대로만.
- 엔진 공개 API를 바꾸지 않는다(표에 항목만 추가). 바꿀 이유가 생기면 회신으로 먼저 묻는다.

## 8. 참고

- `AGENTS.md`, `test.md`, `Packages/CameraLUTKit/Sources/CameraLUTRender/CameraLUTPresets.swift`(도시·그룹·국기), `CameraLUTRecipe.swift`(레시피 표·Band), `CameraLUTFinish.swift`(마감), `Scripts/generate_world_luts.py`(큐브로 만들 때의 선례), `Scripts/lut_skin_guard.py`(피부 보호 선례)
- Filter 쪽 문서: BOKKI Filter 저장소 `pickle-bridge/inbox/20261208-2114-korean-cinematic-10-looks-benchmark.md`
- 같은 10종을 만드는 다른 지시서가 인박스에 보이면 **중복**이다. 이 문서를 처리하고 그 문서에는 "중복"이라고만 회신한다.

## 클로드 코드 회신

- 처리: 완료 (호스트 검증·수치 측정 완료, 실기기 4K 30초·스크롤 FPS 측정은 미실행)
- 시작·끝: 2026-12-14 09:31 ~ 09:38 (KST)
- 커밋: `5c4639f` 작업, 문서 이동 커밋 별도
- 바꾼 파일:
  - `Packages/CameraLUTKit/Sources/CameraLUTRender/CameraLUTRecipe.swift`
  - `Packages/CameraLUTKit/Sources/CameraLUTRender/CameraLUTFinish.swift`
  - `Packages/CameraLUTKit/Sources/CameraLUTRender/CameraLUTPresets.swift`
  - `Packages/CameraLUTKit/Tests/CameraLUTRenderTests/Korean10LooksTests.swift`
- 이름 확정: 10개 한국 도시 이름(Jeonju·Gangneung·Geoje·Suncheon·Mokpo·Gyeongju·Yeosu·Gunsan·Chuncheon·Pohang) 대표 확정 완료(2026-12-14).
- 검증(`swift test --package-path Packages/CameraLUTKit --disable-index-store`, 실패 0):
  - 10종 모두 `isIdentity == false`, `bands <= 6`, `replacesCube == true`, `photoOnly == false`, Codable 왕복 일치, 국기 🇰🇷, 그룹 소속 확인.
  - 피부 보호(기준 hue <= 8°, 채도 <= 1.15×): Jeonju 0.58°/1.021×, Gangneung 0.54°/1.053×, Geoje 0.27°/1.019×, Suncheon 0.33°/1.024×, Mokpo 1.93°/1.085×, Gyeongju 0.80°/1.031×, Yeosu 0.36°/1.011×, Gunsan 6.06°/1.057×, Chuncheon 1.54°/0.948×, Pohang 3.70°/0.875×.
  - 같은 그룹 최소 OKLab 거리×100(기준 >= 3.0): Jeonju 5.79(vs Seoul), Gangneung 4.32(vs Seoul), Geoje 6.59(vs Suncheon), Suncheon 6.59(vs Geoje), Mokpo 5.84(vs Yeosu), Gyeongju 6.16(vs Mokpo), Yeosu 5.84(vs Mokpo), Gunsan 7.34(vs Gyeongju), Chuncheon 4.14(vs Pohang), Pohang 4.14(vs Chuncheon).
  - `CameraLUTRecipeTests` 34/0 통과(전 도시 수식 구별도 > 0.06, 밝은 피부 < 0.035, 중국 도시 금지 통과).
- 남은 것·확인 필요: 실기기(iPhone 11 Pro · iPhone 18 Pro Max) 12MP 저장 시간 증가(<=10%), 4K 30초 10종 녹화·오디오, 룩 줄 스크롤 FPS·메모리(<=50MB), 썸네일 눈 확인은 돌리지 않았다. BOKKI Filter 빌드는 이어지는 `2128` 작업과 함께 확인한다.
