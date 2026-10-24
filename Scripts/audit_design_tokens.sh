#!/bin/zsh
# DS1024B — 디자인 토큰 사용 현황 ratchet.
#
# 목적: 디자인 시스템(docs/design-system.md)으로 옮겨가는 동안
#       화면 코드에 새 색·글꼴·반경 리터럴이 다시 늘어나는 것을 막는다.
#
# 동작:
#   - 현재 리터럴 개수를 세어 기준선(Scripts/design-token-baseline.txt)과 비교한다.
#   - 기준선보다 많으면 exit 1, 같거나 적으면 exit 0.
#   - 값이 줄었으면 기준선을 낮추라고 알려준다(ratchet은 내려가기만 한다).
#
# 사용:
#   Scripts/audit_design_tokens.sh            # 검사
#   Scripts/audit_design_tokens.sh --update   # 현재 값으로 기준선 갱신(줄었을 때만)
#
# 범위: ShotGuide/ (앱 화면 코드). ShotGuideCameraKit은 토큰 정의 위치이므로 제외한다.

set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
app_dir="$root/ShotGuide"
baseline_file="$root/Scripts/design-token-baseline.txt"
update=0
[[ "${1:-}" == "--update" ]] && update=1

if [[ ! -d "$app_dir" ]]; then
  echo "오류: 앱 소스 디렉터리가 없습니다: $app_dir" >&2
  exit 2
fi

# count <정규식> : 파일별 합계
count() {
  local pattern="$1"
  local n
  n=$(grep -rhoE "$pattern" --include='*.swift' "$app_dir" 2>/dev/null | wc -l | tr -d ' ')
  echo "${n:-0}"
}

declare -A current
# 값이 변수여도 세어야 한다(예: system(size: scale * 12)). 숫자만 세면 누락된다.
current[white_opacity]=$(count '\.white\.opacity\(')
current[black_opacity]=$(count '\.black\.opacity\(')
current[system_font_size]=$(count 'system\(size:')
current[corner_radius]=$(count 'cornerRadius:')
current[color_rgb_literal]=$(count 'Color\(red:')

keys=(white_opacity black_opacity system_font_size corner_radius color_rgb_literal)
labels=(
  ".white.opacity(...)"
  ".black.opacity(...)"
  ".system(size: ...)"
  "cornerRadius: ..."
  "Color(red: ...)"
)

declare -A baseline
if [[ -f "$baseline_file" ]]; then
  while IFS='=' read -r k v; do
    [[ -z "$k" || "$k" == \#* ]] && continue
    baseline[$k]="$v"
  done < "$baseline_file"
fi

printf '%-22s %10s %10s   %s\n' "항목" "현재" "기준선" "판정"
failed=0
shrunk=0
for i in {1..${#keys[@]}}; do
  key="${keys[$i]}"
  cur="${current[$key]}"
  base="${baseline[$key]:-0}"
  if (( cur > base )); then
    verdict="회귀 (+$((cur - base)))"
    failed=1
  elif (( cur < base )); then
    verdict="감소 (-$((base - cur)))"
    shrunk=1
  else
    verdict="유지"
  fi
  printf '%-22s %10s %10s   %s\n' "${labels[$i]}" "$cur" "$base" "$verdict"
done

if (( update )); then
  if (( failed )); then
    echo "" >&2
    echo "기준선 갱신 거부: 현재 값이 기준선보다 많습니다. 먼저 리터럴을 줄이세요." >&2
    exit 1
  fi
  {
    echo "# DS1024B 디자인 토큰 기준선 — 값은 내려가기만 한다."
    echo "# 갱신: Scripts/audit_design_tokens.sh --update"
    for i in {1..${#keys[@]}}; do
      echo "${keys[$i]}=${current[${keys[$i]}]}"
    done
  } > "$baseline_file"
  echo ""
  echo "기준선 갱신 완료: $baseline_file"
  exit 0
fi

echo ""
if (( failed )); then
  echo "실패: 새 리터럴이 추가되었습니다. BokkiColors / BokkiTextStyle / BokkiRadius 토큰을 쓰세요." >&2
  echo "규격: docs/design-system.md §9" >&2
  exit 1
fi

if (( shrunk )); then
  echo "통과. 값이 줄었습니다 → Scripts/audit_design_tokens.sh --update 로 기준선을 낮추세요."
else
  echo "통과. 리터럴 수가 기준선과 같습니다."
fi
exit 0
