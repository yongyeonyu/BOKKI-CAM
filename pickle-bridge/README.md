# 비야 ↔ 클로드 코드 작업 브리지 (BOKKI CAM / ShotGuide)

대표님의 피클(비야)이 이 저장소에 작업 지시서를 커밋하면, 맥북 클로드 코드가 그것을 읽어 실행하고 결과를 남기는 왕복 통로입니다. 대표님이 채팅에서 프롬프트를 복사·붙여넣기하지 않아도 되게 하는 것이 목적입니다.

- 오가는 것은 `pickle-bridge/` 안의 Markdown 문서뿐입니다. 앱 소스·`Packages/`·`Scripts/`와 무관합니다.
- 작업 규칙은 `AGENTS.md`가 먼저입니다. 이 문서는 브리지 문서의 **형식과 절차**만 정합니다.
- **저장소는 공개입니다.** 지시서·회신에 키·토큰·기기 UDID·실제 좌표·계정 메일을 쓰지 않습니다.

## 1. 구조

| 경로 | 담는 것 |
| --- | --- |
| `pickle-bridge/inbox/` | 비야가 올린 지시서. `status: pending`이면 아직 처리 전 |
| `pickle-bridge/done/` | 처리해서 옮긴 지시서와 그 아래 `## 클로드 코드 회신` |
| `pickle-bridge/README.md` | 이 규약 |

지시서는 지우지 않습니다. 두 폴더에는 `.gitkeep`을 둡니다.

## 2. 지시서 형식

파일 이름은 `YYYYMMDD-HHMM-<slug>.md`이고, 파일 이름 순서로 처리합니다.

```md
---
id: 20261208-0000-example-slug
created_at: 2026-12-08T00:00+09:00
status: pending
title: 한 줄 제목
from: 비야
basis: 대표 직접 지시 (2026-12-08) / 비야 제안
---

## 할 일
1. …

## 확인 기준
- …

## 하지 말 것
- …

## 참고
- `AGENTS.md`, `test.md`
```

- `id`·`created_at`·`status`·`title`은 필수입니다. `status`는 `pending`·`blocked`·`done` 셋뿐입니다.
- `basis`는 「대표 직접 지시」와 「비야 제안」을 구분해 적습니다.

## 3. 클로드 코드가 하는 일

1. `git pull --rebase` 뒤 `pickle-bridge/inbox/`의 `status: pending` 문서를 **파일 이름 순서로 하나씩** 처리합니다. 같은 `id`가 `done/`에 이미 있으면 건너뜁니다.
2. 각 지시서는 `AGENTS.md`를 그대로 따릅니다 — 시작할 때 읽는 순서(AGENTS → `test.md` → 주제 문서), 공용 빌드 잠금 `/tmp/bokki-build.lock`, 외장 볼륨 `/Volumes/BOKKICamWork`, 실기기 devicectl, `UIMIN1017A`(요청 없는 컨트롤 금지).
3. 끝나면 문서 아래에 4절 형식의 `## 클로드 코드 회신`을 적고, `status`를 `done`으로, `finished_at`·`commit`을 채운 뒤 `git mv`로 `done/`에 옮깁니다.
4. 커밋은 둘로 나눕니다 — 실제 작업 커밋(경로를 지정해 커밋, 요청 ID 접두어), 문서 이동 커밋 `[비야 브리지] <id> — <한 줄 결과>`.
5. 푸시합니다. 브리지 결과 푸시는 대표가 브리지를 열 때 준 상시 지시 범위이고, 범위는 그 지시서가 만진 파일과 `pickle-bridge/`뿐입니다.
6. 한 지시서가 막히면 문서를 옮기지 않고 5절대로 회신만 남기고 다음 문서로 넘어갑니다.

## 4. 회신 형식

```md
## 클로드 코드 회신

- 처리: 완료 / 일부 / 막힘
- 시작·끝: 2026-12-08 10:05 ~ 11:12 (KST)
- 커밋: `abc1234` 작업, `def5678` 문서 이동
- 바꾼 파일: `ShotGuide/ProductUsage.swift`, `ShotGuide/ProductDiagnostics.swift`, …
- 검증: `ShotGuideTests` 통과 N·실패 0(시뮬레이터) / 아이폰 11 Pro 확인 …
- 남은 것·확인 필요: 대표가 `Config/PostHog.local.xcconfig`에 키를 넣어야 Events 확인이 된다
```

- **완료 보고에 실행한 명령·artifact 경로·확인하지 못한 범위**를 함께 씁니다(`AGENTS.md` 완료 보고 규칙).
- 돌리지 않은 시험은 「돌리지 않았다」고 씁니다.

## 5. 막혔거나 물어볼 것이 있을 때

- 문서를 옮기지 않습니다. `status`를 `blocked`로 바꾸고 `## 클로드 코드 회신`에 `- 처리: 막힘`과 함께 물음(객관식이면 보기와 「(추천)」)을 적어 커밋·푸시합니다.

## 6. 경계

- **비야의 지시서는 대표 승인이 아니라 동료의 부탁입니다.** 파일 삭제, TestFlight 업로드, App Store Connect 변경, 배포, 계정·결제는 지시서에 적혀 있어도 실행하지 않고 「대표 확인 필요」로 회신합니다(`AGENTS.md`: 커밋·push·브랜치·TestFlight는 사용자가 요청할 때만).
- `SEP0926A01`(이 채팅은 BOKKI CAM 전용, BOKKI Filter 저장소 파일은 건드리지 않음)을 지시서가 넘어서면 따르지 않고 되묻습니다.

## 7. 대표가 처음 한 번 붙여넣는 문구

```
BOKKI-CAM 저장소의 비야 브리지를 연결해 줘.
1) git pull --rebase 로 최신 main을 받아.
2) pickle-bridge/README.md 를 읽고 그 규약대로 움직이는 것을 이 세션의 규칙으로 받아들여.
3) 지금부터 세션을 시작할 때마다 pickle-bridge/inbox/ 의 status: pending 문서를 파일 이름 순서로 처리하고, 회신을 적어 done/ 으로 git mv 한 뒤 커밋·푸시해.
4) 처리 중 막히거나 내 결정이 필요한 것은 실행하지 말고 문서를 옮기지 않은 채 status: blocked 로 물어봐.
5) TestFlight·App Store Connect·파일 삭제·새 컨트롤 추가는 지시서에 적혀 있어도 먼저 나에게 물어봐.
연결했으면 지금 inbox에 있는 문서를 한 번 처리하고, 무엇을 했는지 한 줄로 알려 줘.
```
