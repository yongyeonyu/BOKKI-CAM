#!/usr/bin/env bash
#
# 새 ASC 앱 레코드에 이 파이프라인을 붙인다 (TFCFG1024A).
#
#   ./Scripts/testflight/adopt-app.sh            # 레코드·그룹 확인 후 설정에 반영
#   ./Scripts/testflight/adopt-app.sh --check    # 반영하지 않고 현재 상태만 확인
#
# 왜 필요한가: 앱 레코드의 번들 ID는 생성 시 고정되고(애플 오류 90055), 레코드 생성만
# API로 불가능하다(403). 그래서 레코드는 웹 UI에서 한 번 만들고, 그 이후의 연결
# (TF_APP_ID·내부 그룹 생성·TF_BETA_GROUP_ID)은 이 스크립트가 처리한다.
#
# 종료 코드: 0 반영 완료, 3 레코드 아직 없음, 1 오류.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
cd "$REPO_ROOT"

CHECK_ONLY=0
case "${1:-}" in
    --check) CHECK_ONLY=1 ;;
    "") ;;
    -h|--help) sed -n '2,12p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "unknown option: $1" >&2; exit 2 ;;
esac

# TF_ENV_FILE lets a dry test run against a throwaway copy of the config.
ENV_FILE="${TF_ENV_FILE:-$SCRIPT_DIR/../testflight.env}"
# shellcheck disable=SC1090
set -a; . "$ENV_FILE"; set +a

# A function, not a command string: this repo path contains a space, and
# unquoted expansion would split it into bogus arguments.
asc() { python3 "$SCRIPT_DIR/asc.py" "$@"; }

echo "== adopt app record ============================================"
echo "bundle : $TF_BUNDLE_ID"
echo "group  : $TF_BETA_GROUP_NAME"
echo "================================================================"

# 1. app record
APP_ID="$(asc resolve-app --bundle "$TF_BUNDLE_ID" 2>/dev/null || true)"
if [ -z "$APP_ID" ]; then
    echo "no App Store Connect app record for $TF_BUNDLE_ID yet." >&2
    echo "Create it in App Store Connect ▸ Apps ▸ + ▸ New App, then re-run." >&2
    exit 3
fi
echo "  app record: $APP_ID"

# 2. internal beta group on that record (reuse if the name already exists)
GROUP_ID=""
GROUP_ID="$(asc groups --app "$APP_ID" 2>/dev/null \
    | awk -F'\t' -v want="$TF_BETA_GROUP_NAME" '$2 == want { print $1; exit }')"
if [ -n "$GROUP_ID" ]; then
    echo "  beta group: $GROUP_ID (existing, reused)"
elif [ "$CHECK_ONLY" -eq 1 ]; then
    echo "  beta group: would be created"
else
    GROUP_ID="$(asc create-group --app "$APP_ID" --name "$TF_BETA_GROUP_NAME")"
    echo "  beta group: $GROUP_ID (created)"
fi

if [ "$CHECK_ONLY" -eq 1 ]; then
    echo
    echo "check only — testflight.env was not modified."
    exit 0
fi

if [ -z "$GROUP_ID" ]; then
    echo "could not resolve a beta group id — stopping" >&2
    exit 1
fi

# 3. write the two values back into the single config surface
python3 - "$ENV_FILE" "$APP_ID" "$GROUP_ID" <<'PY'
import re
import sys

path, app_id, group_id = sys.argv[1], sys.argv[2], sys.argv[3]
text = open(path, encoding="utf-8").read()
for key, value in (("TF_APP_ID", app_id), ("TF_BETA_GROUP_ID", group_id)):
    pattern = re.compile(r'^' + key + r'="[^"]*"', re.MULTILINE)
    text, count = pattern.subn(f'{key}="{value}"', text)
    if count != 1:
        sys.exit(f"expected exactly one {key} line in {path}, found {count}")
open(path, "w", encoding="utf-8").write(text)
print(f"  wrote TF_APP_ID={app_id} TF_BETA_GROUP_ID={group_id} into {path}")
PY

echo
echo "== adopted: $TF_BUNDLE_ID -> app $APP_ID, group $GROUP_ID =="
echo "next: ./Scripts/testflight_release.sh --check"
