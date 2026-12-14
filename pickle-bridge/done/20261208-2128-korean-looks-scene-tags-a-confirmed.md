---
id: 20261208-2128-korean-looks-scene-tags-a-confirmed
created_at: 2026-12-08T21:28+09:00
status: done
finished_at: 2026-12-14T09:42+09:00
commit: 99ea3aa
title: 장면 태그 A안 확정(대표 승인) — 엔진 sceneTags 표 신설 / 한국 감성 10종 + 기존 53종
from: 비야
basis: 대표 직접 승인 (2026-12-08 밤, 미결 안건 객관식 카드 응답) — `20261208-2114-korean-cinematic-10-looks` 7절 A안
---

## 0. 한 줄 요약

한국 감성 10종 룩의 **장면 태그 A안이 대표 승인으로 확정**됐다. 엔진(`CameraLUTKit`)에 **룩 id → 태그 3개 표**를 신설해 **공개 조회 함수 1개**로 내보내고, **기존 53종에도 태그를 채운다**. 값의 정본은 이 저장소이고, 앱 쪽 표시(룩 줄·마켓 카드)는 BOKKI Filter가 그 표를 받아서 한다.

## 1. 확정된 내용 (대표 2026-12-08)

| 항목 | 확정 |
| --- | --- |
| 안 | **A안** — 엔진에 `sceneTags` 표(룩 id → 태그 3개) + 공개 조회 함수 |
| 앱 표시 | 룩 이름·강도 아래 사진 정보 줄 1줄 + Filter Market 카드 같은 줄 (Filter 저장소 몫) |
| 범위 | 새 10종 **+ 기존 53종 전부**. 태그가 없는 룩은 만들지 않는다(전 룩 3개) |
| 태그 문구 | `20261208-2114-korean-cinematic-10-looks` 5절 표의 영어 문구 그대로. 새로 짓지 않는다 |
| 화면 | **BOKKI CAM 화면은 바뀌지 않는다**(`UIMIN1017A`). 태그 표는 데이터·API 추가뿐 |
| C안(장면 칩 줄) | 채택하지 않음 |

## 2. 이 저장소에서 할 일

1. **표 신설** — `CameraLUTPresets.sceneTags`(룩 id → `[String]`, 항상 3개) 형태의 표를 두거나, 같은 내용의 별도 파일(`CameraLUTSceneTags.swift`)을 만든다. 위치는 기존 룩 표 옆이 좋다(룩 id와 같이 움직여야 한다).
2. **공개 함수 1개** — `sceneTags(for id: String) -> [String]` 같은 읽기 전용 조회. **기존 공개 API의 시그니처·동작을 바꾸지 않는다**(새 항목만 추가).
3. **값 채우기** — 새 10종은 선행 지시서 5절 표 그대로. 기존 53종은 3절 규칙으로 3개씩.
4. **일관성 보장** — 룩 id를 순회해 태그가 빠진 id·3개가 아닌 id가 있으면 빌드에서 잡히도록 **단위 테스트**를 둔다(`CameraLUTPresets.cities`·`groups` 전수). 나중에 룩을 추가할 때 표를 빠뜨리면 테스트가 실패하게.
5. **문서 한 줄** — `test.md` 또는 주제 문서에 "장면 태그 표 = 엔진 정본, 룩 추가 시 태그 3개 필수" 한 줄.
6. **회신** — 커밋 해시·바뀐 파일·공개 API 이름·태그 표 전체(룩 id → 3개)·단위 테스트 수.

## 3. 기존 53종 태그 — 정하는 규칙 (새로 짓지 말고 이 규칙으로)

- **장면(어디서·무엇을 찍을 때) 3개**를 고른다. 무드 이름이 아니라 **찍는 상황**이다(예: `Night`, `Night walk`, `City lights`).
- 1번째는 가장 넓은 장면(시간대 또는 장소), 2번째는 그 룩이 가장 잘 맞는 구체 장면, 3번째는 두 번째로 맞는 장면.
- 도시 룩의 기존 성격(README·`docs`의 룩 설명)에서 읽히는 장면만 쓴다. **없는 성격을 지어내지 않는다**.
- 문구는 짧은 영어(1~3단어, 각 18자 이내), 첫 글자만 대문자. 같은 태그를 여러 룩이 공유해도 된다(오히려 찾기 쉽다).
- 무드·색 이름(`Warm`, `Cinematic`, `Film look` 등 그룹 이름)은 태그로 쓰지 않는다 — 장면만.

## 4. 확인 기준 (숫자로 회신)

- 빌드·단위 테스트 통과 N · 실패 0 · 건너뜀 N.
- 모든 룩 id(기존 53 + 신규 10 = 63)에 태그 **정확히 3개**, 빈 문자열 0, 18자 초과 0. 검사 스크립트 결과를 적는다.
- 새 공개 함수로 10종·기존 룩 몇 개를 실제로 읽은 출력(예: `seoul → City · Street · Everyday`).
- 화면: **BOKKI CAM 화면 변경 없음**을 확인(빌드 후 룩 목록이 그대로). 실기기 확인을 못 했으면 「돌리지 않았다」.

## 5. 하지 말 것

- **새 UI 컨트롤·화면 변경 금지**(`UIMIN1017A`). 칩·버튼·필터 줄은 승인 범위 밖이다.
- 기존 공개 API 시그니처 변경 금지. 바꿀 이유가 생기면 회신으로 먼저 묻는다.
- 태그 문구를 한국어로 번역해 넣지 않는다(문구 정본은 영어 3개, 앱이 그대로 표시).
- **BOKKI Filter 저장소 파일을 건드리지 않는다**(`SEP0926A01`). 앱 표시는 Filter 쪽 문서가 한다.
- 타사 앱의 무드·태그 문구를 그대로 가져오지 않는다(우리 룩 설명에서 나온 장면만).
- 이름·룩 구성·무료/PRO를 이 작업으로 바꾸지 않는다.

## 6. 참고

- `AGENTS.md`, `test.md`, `Packages/CameraLUTKit/Sources/CameraLUTRender/CameraLUTPresets.swift`(도시·그룹·국기), `CameraLUTRecipe.swift`
- 선행 지시서: `pickle-bridge/inbox/20261208-2114-korean-cinematic-10-looks.md`(5절 태그 표·엔진 코드)
- 형제 지시서: BOKKI Filter 저장소 `pickle-bridge/inbox/20261208-2128-korean-looks-scene-tags-a-confirmed.md`(앱 표시). 엔진 표가 `main`에 들어간 커밋 해시를 회신에 적으면 Filter 세션이 그걸 받아 표시를 붙인다.

## 클로드 코드 회신

- 처리: 완료
- 시작·끝: 2026-12-14 09:38 ~ 09:42 (KST)
- 커밋: `99ea3aa` 작업, 문서 이동 커밋 별도
- 바꾼 파일:
  - `Packages/CameraLUTKit/Sources/CameraLUTRender/CameraLUTSceneTags.swift` (신설)
  - `Packages/CameraLUTKit/Tests/CameraLUTRenderTests/CameraLUTSceneTagsTests.swift` (신설)
  - `docs/lut-recipe.md` (Scene tags 정본 규칙 추가)
- 공개 API: `CameraLUTPresets.sceneTags: [String: [String]]`, `CameraLUTPresets.sceneTags(for identifier: String) -> [String]` (기존 공개 API 시그니처 변경 없음, `currentIdentifier`로 renamed/merged 룩 자동 해석)
- 검증:
  - `swift test --package-path Packages/CameraLUTKit --filter CameraLUTSceneTagsTests`: 통과 1 · 실패 0 (Sokcho 포함 기존 54종 + 신규 10종 = 총 **64종** 전수 3개, 빈 문자열 0, 18자 초과 0, 금지 그룹/무드 단어 0, 고아 키 0).
  - 샘플 조회 출력: `seoul -> City · Street · Everyday`, `mokpo -> Night · Night walk · Streetlights`, `jeonju -> Food · Cafe · Everyday`.
  - BOKKI Filter Debug iOS 빌드(`xcodebuild -project BOKKIFilter.xcodeproj -scheme BOKKIFilter -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build`): `** BUILD SUCCEEDED **` (Filter 저장소 파일 수정 없음).
  - BOKKI CAM 화면 변경 없음(`UIMIN1017A` 준수).
- 남은 것·확인 필요: 실기기 화면 확인은 돌리지 않았다. Filter 저장소 세션에서 `99ea3aa`를 받아 앱 표시를 연결하면 된다.
