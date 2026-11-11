# 사용자 결정 (2026-11-07)

객관식 질문으로 받은 결정입니다. 구현하면 이 목록에서 지웁니다. 이전 결정은 `docs/decisions-1105.md`에 있습니다.

## 구현할 것
3. **Horizon 저장 해상도:** 원인 확인 끝(±15° 크롭 후 4:3 → 1514×2018). 11/8 결정: ±15° 그대로 둡니다. 할 일 없음.
4. **Multi Camera 실시간 합성:** iPhone 15 Pro 이상으로 넓힘(LIVECOMP1107, `DeviceFeatureTable`, 문서 `docs/device-feature-table.md`). 15 Pro~17 실기기 발열·프레임 누락 확인이 남았습니다.
5. **번들 ID:** 11/8 결정: 출시 뒤에 다시 정합니다. 지금은 `com.taption.shotguide` 유지(기존 레코드 6804921457, 10/26 되돌림 기록 `docs/verification-history/2026-10-26-tfrev1026a-bundle-id-revert.md`).
8. **16:9·손떨림 보정 즉시 전환:** iPhone 18에서만, 출력 2개를 써서 촬영 중에도 바로 바뀌게 합니다.

## 이번 작업 다음 순서
- iPhone 18 전체 점검(IP18ALL1107)을 계속합니다.
- 11/8 Dual Aspect 방향·Multi Camera 10분 재측정, 11/10 TestFlight 124, 11/11 iPhone 18 밤샘 점검과 TestFlight 125(간격 촬영 수정 포함, `34cd9c2`)까지 끝났습니다.

## 유지
- **Dual Aspect 전면 미러:** 11/8 결정. 전면 칸은 기본으로 화면과 저장 모두 미러입니다. 고급 설정의 칸별 미러를 끄면 그 선택을 유지합니다(FRMIR1108).
- **Video의 LUT ↔ 액션:** 11/8 결정. 액션을 켜면 LUT를 끄고, LUT를 고르면 액션을 끕니다. 손떨림 On은 LUT와 공존하며, 실제 보정이 되는 형식에서만 미리보기 LUT가 빠집니다(LUTON1108).
- **Multi Photo 플래시:** 11/8 결정. On이면 3장을 다 찍을 때까지 LED를 켭니다(MPTORCH1108). Auto에서는 켜지 않습니다.
- **iPhone 18 Dual Aspect 후면 회전:** 11/8 결정. 저장돼 있던 270°를 Auto로 되돌렸습니다.
- 실시간 LUT는 11/5 결정대로 둡니다(iPhone 12~17은 4K30까지). iPhone 14 실측 항목은 닫습니다.
- night_glow LUT 이름은 Bangkok으로 확정합니다.

## 사용자가 직접
- iPhone 11의 테스트 영상·사진 약 15GB는 사진 앱에서 직접 지웁니다.
