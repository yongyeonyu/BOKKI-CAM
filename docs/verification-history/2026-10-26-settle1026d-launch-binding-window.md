# SETTLE1026D — 첫 바인딩 정착 면제는 하지 않는다 (2026-10-26)

`PSTART1025V #2`(미착수)의 결정. 정착 창(`bindingSettleDelay` 150 ms)이 콜드 스타트에서
`+158 ms`를 쓰는 것은 알려져 있었고, 남은 질문은 **launch 바인딩만 면제할지**였다.

**결론: 면제하지 않는다.** 면제는 150 ms를 되찾지만, launch 직후 모드 전환이 오면 그 창이
막으려던 바로 그 비용(1 초)을 되살린다. 측정으로 확인했고, 그 측정을 코드 주석에 남겼다.

---

## 1. 왜 "측정이 이미 있다"로는 부족했나

`docs/verification-history/2026-10-26-pstart1025v-baseline.md`의 launch 머리 귀속은
`camera_start_ready` → 바인딩 요청 오프셋이 `+158 ms`라는 **비용**만 보여 준다. 면제 여부를
정하려면 반대쪽, 즉 **창이 무엇을 막고 있는지**를 같은 조건에서 봐야 한다.

창은 두 가지를 막는다.

1. 15–19 ms 뒤에 도착하는 모드 전환이 **방금 시작한 커밋을 버리는** 것(PSTART1025V #8).
2. 그 버려지는 커밋이 `lifecycleLock`을 쥔 채 1 초를 쓰는 동안 **다음 전환이 actor를 못 잡는** 것.

## 2. 비용 팔 — 창을 0으로 두면

`-camera.previewBindingSettleDelayMs`는 이미 실행 인자로 있었다. 한 바이너리에서 두 팔을
돌릴 수 있으므로 열 상태를 고정한 채 비교할 수 있다(같은 빌드, `thermal=fair`).

```
DEV=00008160-000E195A1140000A
xcrun devicectl device process launch --device $DEV --terminate-existing com.taption.shotguide \
  -- -ShotGuideInitialMode photo -camera.previewBindingSettleDelayMs 0     # 0ms 팔
xcrun devicectl device process launch --device $DEV --terminate-existing com.taption.shotguide \
  -- -ShotGuideInitialMode photo                                          # 150ms 팔
```

| 팔 | 실행 | 요청 오프셋 | 커밋 | attach | superseded |
|---|---|---|---|---|---|
| 0 ms | 5 | **5.7 / 5.8 / 5.9 / 5.9 / 6.0 ms** | 492–521 ms | 1186–1312 ms | **0** |
| 150 ms | 5 | **155.8 / 156.4 / 160.5 / 160.7 / 165.4 ms** | 497–542 ms | 1359–1408 ms | **0** |

- 창은 **약 154 ms**를 쓰고, attach도 **약 150 ms** 늦어진다(평균 1234 → 1384 ms). 커밋
  시간은 양쪽이 같다 — 예상대로 창은 커밋을 늘리지 않고 **시작 시각만** 옮긴다.
- 10회 전부 `superseded` 0, attach 전에 시작된 전환 0.

여기까지만 보면 면제가 공짜처럼 보인다. **아니다.** 이 10회는 모드를 바꾸지 않았기 때문에
창이 막는 대상이 애초에 나타나지 않았다. 조용한 실행은 창의 값을 보여 줄 수 없다.

## 3. 편익 팔 — launch 직후 전환을 몰아 보면

`-ShotGuideUITestSessionChurn`으로 launch 직후 실제 `setMode`를 발생시켰다(UI 자동화 불필요).
면제를 넣은 빌드에서:

```
camera_start_ready                  generation=1 mode=photo
single_preview_binding_settle       launch=true delay_ms=0 window_ms=150
camera_mode_change_requested        photo -> portrait
single_preview_binding_applied      outcome=superseded
single_preview_binding_round_trip   round_trip_ms=1014.8 outcome=superseded
...
single_preview_binding_settle       launch=false delay_ms=150 window_ms=150
single_preview_binding_applied      outcome=attached
single_preview_binding_round_trip   round_trip_ms=559.5 outcome=attached
```

**면제된 launch 바인딩이 `superseded`로 1014.8 ms를 태웠다.** PSTART1025V #8이 기록한
`1017–1831 ms`와 같은 구간이고, 그동안 actor를 놓지 않으므로 portrait 전환이 그 뒤에 줄을
섰다. 150 ms 창이 있었다면 요청이 취소되어 **커밋을 시작조차 하지 않았을** 자리다.

## 4. 결정

**창은 launch 바인딩에도 그대로 적용한다.** 150 ms를 내주고 전환 뒤 1 초를 사지 않는다.
프로필 복원이 새 그래프를 필요로 할 때 launch 직후 전환이 실제로 발생하므로, 이 맞교환은
가상의 위험이 아니다.

코드에는 판단 근거를 주석으로 넣었다(`CameraNativePreview.swift`, `bindingSettleMilliseconds`
위). 같은 질문이 다시 오면 두 표를 다시 재지 않아도 되도록.

## 5. 남긴 것 — 창 값을 로그에 적는다

리뷰(`docs/review-2026-10-26/preview-latency-branch.md` R4)가 "창 값을 진단에 남기는 것이
다음 사람에게 유용하다"고 적었다. 실제로 이번 조사에서 창 값은 로그에 없었고, 오프셋에서
역산해야 했다. 요청마다 남긴다.

```
single_preview_binding_settle  launch=true delay_ms=150 window_ms=150 generation=1
```

`launch`는 이 요청이 그 뷰의 첫 요청인지를 뜻한다. **면제 여부를 바꾸지 않는다** — 라벨일
뿐이고, launch 바인딩도 같은 창을 기다린다.

## 6. 이 문서가 증명하지 않는 것

- **Release 빌드에서 재지 않았다.** 위 수치는 Debug(테스트 호스트가 설치한 빌드)이고
  `thermal=fair`다. `pstart1025v-baseline.md`의 Release 표와 **직접 비교하지 않는다**.
- 측정은 `-ShotGuideInitialMode photo` 한 모드에서 했다. 모드별로 launch 경로가 다르므로
  (멀티캠 복원은 애초에 `single_preview_binding_*`을 쓰지 않는다) 다른 모드의 값은 다르다.
- 0 ms 팔에서 전환이 겹치지 않은 10회는 **"면제가 안전하다"는 증거가 아니다.** 그 10회가
  바로 창의 필요를 보여 주지 못하는 조건이었다.
- 아이폰 11 Pro에서는 재지 않았다. `+150 ms` 예산의 기준 기기이므로, 이 결정을 그 기기에서
  다시 볼 여지는 남아 있다.
