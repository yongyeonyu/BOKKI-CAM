#!/bin/zsh
# MENUSWEEP1121: 모든 모드·레이아웃의 컨트롤을 실기기에서 눌러 보고(접근성 활성화), 위 레이어가 터치를 가리는지 판정한다.
#
# 사용:
#   Scripts/menu_sweep_ip11.sh [기기 UDID] [시나리오 접두어,쉼표로] [--no-build]
#   기본 기기는 iPhone 11 Pro. 시나리오를 비우면 전부(약 15~20분). 예: Scripts/menu_sweep_ip11.sh "" creator,photo
# 결과: build/validation/MENUSWEEP1121/<시각>/sweep.json, 화면 캡처(*.jpg), summary.txt
# 판정: summary.txt의 blocked(가려짐)·no_change(눌러도 변화 없음) 목록. no_change는 사람이 캡처를 보고 판정한다
#       (이미 선택된 항목을 다시 누른 경우 등은 정상).
# 설정: 스윕은 모든 버튼을 누르므로 설정이 바뀐다. 앱이 시작할 때의 환경설정(UserDefaults)과 모드별 설정 파일을
#       끝날 때 되돌리고 스스로 종료한다. 중간에 앱을 죽이면 되돌리지 못한다.
# 한계: 손가락 터치를 합성하지 않는다. 가림은 화면이 등록한 레이어(UISweepRegistry) 기준 판정이고,
#       드래그·핀치·길게 누르기, 시스템 메뉴 안쪽은 보지 못한다. 폰은 잠금 해제·화면 켠 상태여야 한다.
set -euo pipefail
device="${1:-00008030-001628201AD2802E}"; [[ -z "$device" ]] && device=00008030-001628201AD2802E
scenarios="${2:-}"
build=1; [[ "${3:-}" == "--no-build" ]] && build=0
root="$(cd "$(dirname "$0")/.." && pwd)"
stamp="$(date +%Y%m%dT%H%M%S)"
out="$root/build/validation/MENUSWEEP1121/$stamp"
work=/Volumes/BOKKICamWork/tmp/MENUSWEEP1121
[[ -d /Volumes/BOKKICamWork ]] || { echo "먼저 /Volumes/BOKKICamWork 이미지를 마운트하세요(AGENTS.md SCRATCH1116)." >&2; exit 1; }
mkdir -p "$out" "$work"
cd "$root"
if (( build )); then
  lockf -t 900 /tmp/bokki-build.lock xcodebuild -project "BOKKI CAM.xcodeproj" -scheme "BOKKI CAM" \
    -destination "id=$device" -configuration Debug -derivedDataPath /Volumes/BOKKICamWork/dd \
    -clonedSourcePackagesDirPath /Volumes/BOKKICamWork/spm -skipPackagePluginValidation -skipMacroValidation \
    -allowProvisioningUpdates 'OTHER_SWIFT_FLAGS=$(inherited) -Xfrontend -disable-sandbox' build > "$out/build.log" 2>&1 \
    || { grep -E " error:|BUILD FAILED" "$out/build.log" | sort -u | tail -20; exit 1; }
fi
# UI-S05: shared phone lock (BOKKI_DEVICE_LOCK override, released on Ctrl-C/TERM too; see Scripts/device_lock.sh).
. "$root/Scripts/device_lock.sh"
device_lock_acquire "$device" || exit 1
trap device_lock_release EXIT; trap 'exit 130' INT; trap 'exit 143' TERM
xcrun devicectl device install app --device "$device" /Volumes/BOKKICamWork/dd/Build/Products/Debug-iphoneos/ShotGuide.app > "$out/install.log" 2>&1
args=(-ShotGuideUITestPerformance -ShotGuideUITestMenuSweep -ShotGuideUITestRunToken "$stamp")
[[ -n "$scenarios" ]] && args+=(-ShotGuideUITestMenuSweepScenarios "$scenarios")
xcrun devicectl device process launch --device "$device" --terminate-existing com.taption.shotguide -- "${args[@]}" > "$out/launch.log" 2>&1
remote="Documents/MENUSWEEP1121/$stamp"
copy() { xcrun devicectl device copy from --device "$device" --domain-type appDataContainer \
  --domain-identifier com.taption.shotguide --source "$1" --destination "$2" > /dev/null 2>&1; }
for _ in $(seq 1 120); do   # 최대 40분
  sleep 20
  copy "$remote/sweep.json" "$out/sweep.json" || true
  grep -q '"status" : "completed"' "$out/sweep.json" 2>/dev/null && break
done
copy "$remote" "$work/$stamp" && cp "$work/$stamp"/*.jpg "$out/" 2>/dev/null || true
rm -rf "$work/$stamp"
python3 - "$out/sweep.json" > "$out/summary.txt" <<'PY'
import json, sys, collections
d = json.load(open(sys.argv[1]))
print("status", d["status"], d["summary"])
for s in d["scenarios"]:
    print("scenario", {k: v for k, v in s.items() if k != "layers"})
print(collections.Counter(r["result"] for r in d["rows"]))
for key, title in (("blocked", "BLOCKED (a layer above takes the touch)"), ("no_change", "NO CHANGE (pressed, nothing changed)")):
    print("\n" + title)
    for r in d["rows"]:
        hit = bool(r["blocked_by"]) if key == "blocked" else r["result"] == "no_change"
        if hit:
            print(" ", r["scenario"], "|", r["id"], "|", r["label"][:40], "|", r.get("blocked_by"))
PY
cat "$out/summary.txt"
echo "결과: $out"
