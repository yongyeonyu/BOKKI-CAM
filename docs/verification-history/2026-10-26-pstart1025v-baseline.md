# PSTART1025V 기준선 — 모드 전환 지연 (2026-10-26)

2026-10-26 등록. 이 파일의 수치는 **모드 전환 회귀 판정 기준**이다. 이후 모드 전환·프리뷰 바인딩·
세션 그래프를 건드리는 변경은 여기 표와 비교해 판정한다. 출처는
`build/validation/PSTART1025V/README.md` ⑥⑦(비커밋, `build/`는 gitignore).

## PSTART1025V #8 — 버려질 프리뷰 바인딩이 actor를 잡던 문제

- **문제**: 모드 전환이 1.5–2.1초. `AVCaptureVideoPreviewLayer.session` 대입이
  `lifecycleLock` 아래 `CameraCaptureService` actor 안에서 일어나는데, 그래프 커밋 직후에 걸면
  `apply_ms`가 135–141 ms → **1017–1831 ms**로 벌어지고 그 시간 동안 actor를 놓지 않는다.
  `bind2`에서 `superseded` 커밋 36건(median 1016 ms)이 전부 낭비였고, 모드 연타 구간에서는
  바인딩이 한 번도 붙지 않았다.
- **수정**: `06d3833`. 요청을 메인 큐에서 150 ms 미룬 뒤(`bindingSettleDelay`) 실행 직전
  `pendingBindingSession`을 재검증하고, 그 사이 모드가 바뀌면 `cancelPendingBinding()`으로
  **커밋을 시작조차 하지 않는다.** `PRVCRS1003`(메인 스레드 바인딩 SIGABRT) 보호는 그대로다 —
  커밋은 여전히 actor 안 `lifecycleLock` 아래이고 시작 시각만 이동했다.

### 기준선 (18 Pro Max, Debug, 같은 하네스·같은 계획)

| 지표 | 수정 전 `bind2` | 수정 후 `settle2/4/5/7`·`token1` | 판정 기준 |
|---|---|---|---|
| `superseded` 커밋 | 36건 (median 1016 ms) | **0 / 0 / 0 / 0 / 0** | 1건이라도 나오면 회귀 |
| 전이 median (요청→준비) | 1279 ms | **709 / 1057 / 883 / 860 / 760** | +150 ms 초과 시 회귀 |
| 전이 max | 1791 ms | 1365 / 1333 / 1340 / 1371 / 1427 | 1791 ms 초과 시 회귀 |
| 1.5 s 초과 전이 | **2/9** | **0/9 (5회 모두)** | 1건이라도 나오면 회귀 |
| `attached` / `detached` | 5 / 36 | 5/9, 5/8, 5/8, 5/8, 1/6 | `attached` 감소만으로 회귀 판정하지 않는다 |
| `creator` | 1706 ms | 532 / 740 / 779 / 735 / 515 | |
| `dualCapture` | 1791 ms | 509 / 729 / 742 / 714 / 726 | |
| `multiPhoto` | 1450 ms | 410 / 480 / 481 / 472 / 444 | |
| `photo` (대조군) | 895–1290 ms | 전·후 겹침 | 재바인딩이 없어 개선이 나타나지 않는 것이 정상 |

- `photo` 전이는 같은 세션을 써서 재바인딩이 없다. **개선은 바인딩이 있는 전이에만** 나타나는 것이
  정상이며, 이 항목이 좋아지면 오히려 측정이 다른 것을 재고 있다는 신호다.
- `settle5`·`settle7`은 `thermal=serious`에서 나왔다. 더 뜨거운 상태에서도 `superseded` 0, 초과 0.
  **열 상태를 함께 기록하지 않은 수치는 이 표와 비교하지 않는다**(같은 Release 빌드가 냉각 3298 ms ↔
  가열 4413 ms로 25% 움직인 전례).
- `token1`의 `attached=1`은 회귀가 아니다. 정착 창이 150 ms 안에 시작된 요청을 취소하므로 전이가
  빠를수록 살아남는 요청이 줄어든다(`single_preview_binding_requested` 5 → 1). 측정 구조는 동일하다
  (83개, `mode_stable_preview` 4건, `saved_asset` 15). **이 값을 "바인딩 횟수"로 읽으면 오진한다.**

### 콜드 스타트 비용 — 이 수정의 대가

| 실행 | `camera_start_ready` | 바인딩 요청 오프셋 | 준비→프리뷰 | 커밋 |
|---|---|---|---|---|
| `bind2` (전) | 1.077 s | **+3 ms** | 526 ms | 519 ms |
| `settle2/4/5/7` (후) | 0.650–1.034 s | **+158±2 ms** | 654–692 ms | 493–532 ms |

- 준비→바인딩 요청 오프셋이 `+3 ms` → `+158±2 ms`(정착 150 + 디스패치 ~8)로 갈린다. 커밋 자체는
  불변이다. 즉 **정착 창이 LGTIP1015A의 `+150 ms` 예산을 콜드 스타트 경로에서 사실상 다 쓴다.**
- 실행 전체(요청→attached)는 −295…+124 ms로 부호가 뒤집히기도 한다. 준비 시점이 실행마다 흔들리는
  몫이므로 이 값으로 판정하지 않는다.
- **후속 변경이 이 +158 ms를 되돌리려면 launch 바인딩이 전이와 겹치는지 먼저 측정해야 한다**
  (PSTART1025V #2, 미착수).

### Release 기준선 (2026-10-26, `thermal=nominal`)

출시 구성에서 같은 수정이 같은 방식으로 동작하는지 확인했다(상세: `README.md` ⑧).

| 실행 | launch | 전이 median | 전이 max | 1.5 s 초과 | `superseded` | requested / attached / detached |
|---|---|---|---|---|---|---|
| `settle8-18pm-release` | 1062 ms | 1015 ms | 1837 ms | 1/9 | **0** | 5 / 5 / 8 |
| `settle9-18pm-release` | 608 ms | 769 ms | 1962 ms | 1/9 | **0** | 5 / 5 / 8 |

- **수정은 Release에서도 유지된다.** `superseded` 0, 취소 0, 요청 5 → attached 5. Debug
  `settle2/4/5/7`·`token1`과 구조가 같다.
- **남은 1.5 s 초과 1건은 #8이 아니다.** 두 실행 모두 6번째 전이(`creator`→`photo`)에서만
  넘었고, 그 전이는 재바인딩이 없다(`no rebind: same session`). 무이벤트 구간은
  `single_session_start_running_requested`→`..._completed` 1126.7 / 1199.7 ms로, 같은 실행의
  다른 `photo` 전이(546–555 ms)의 2.2배다. **AVFoundation의 `startRunning()` 비용**이며
  이 저장소의 코드 구간은 수십 ms다.
- **Release와 Debug는 서로 비교하지 않는다.** 이 표 위의 Debug 표본은 `fair`/`serious`에서
  나왔고 빌드 구성도 다르다.

### launch 머리 귀속 (2026-10-26, `settle8`)

`app_launch`(`launch_uptime`) 기준 분해. `camera_start_requested`→`camera_start_ready`
1062.1 ms 중 **986.7 ms(93%)가 첫 세션 `startRunning()`**이다.

| 시각 | 이벤트 | 구간 |
|---|---|---|
| +0 ms | 앱 기동 | |
| +200.3 ms | `app_did_become_active` | 200.3 ms |
| +312.7 ms | `camera_controller_initialized` | 112.4 ms |
| +379.9 ms | `camera_start_requested` | 67.2 ms |
| +421.8 ms | `single_session_start_running_requested` | 41.9 ms |
| +1408.5 ms | `single_session_start_running_completed` | 986.7 ms |
| +1442.0 ms | `camera_start_ready` | 33.5 ms |

`app_launch`의 `log_host_seconds`는 `launch_uptime`보다 73 ms 늦다(진단 라이터 초기화 전).
**귀속에는 `launch_uptime`을 쓴다.**

### 판정 규율

- 비교는 `camera_start_requested` → `camera_start_ready`로 한다.
  **`camera_start_to_valid_preview`는 실행 간 비교에 쓰지 않는다** — 앱 기동·진단 세션 시작 구간이
  섞여 오염된다(1604 → 1714–2169).
- 실행 후 판별 3조건: ① readback `run_id`가 `full_camera_matrix`, ② 자산 15개(HEIC 10 + MOV 5),
  ③ 실행 창의 모든 런이 xcresult 첨부의 `run_id` 집합에 속함.
- **기기 하나에 세션 하나.** 이 항목의 표본 3건이 동시 실행으로 오염됐다(`settle3`는 남의 런을 읽고
  조용히 통과, `settle6`은 23/83에서 잘린 채 남의 실패 런을 읽음). 하네스 가드는 `9de3d6f`.
- Debug 빌드의 `ShotGuide.app/ShotGuide`는 92 KB 스텁이고 실제 코드는
  `ShotGuide.debug.dylib`(86 MB)에 있다.
- Release 재현은 2026-10-26에 두 번 했다(위 표). **모드 전환 판정은 여전히 Debug 표를 기준으로
  하고, Release는 Release끼리 비교한다.**
