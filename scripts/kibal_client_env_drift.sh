#!/usr/bin/env bash
# 4 독립 env repo 드리프트 리포트: HEAD·version·APP_ENV·PRD base 대비 코드 diff. 읽기전용.
set -uo pipefail
ROOT="${ROOT:-/Users/microdit/Downloads/dev}"
ENVS=(PRD DEV TEST EXT)
printf "%-6s %-10s %-12s %-8s %s\n" ENV HEAD pubver APPENV "diff-vs-PRD(files)"
for E in "${ENVS[@]}"; do
  D="$ROOT/SmartCC_Kibal-Client_${E}"; [ -d "$D/.git" ] || { printf "%-6s MISSING\n" "$E"; continue; }
  H=$(git -C "$D" rev-parse --short HEAD 2>/dev/null)
  V=$(grep -m1 '^version:' "$D/macos-client/pubspec.yaml" 2>/dev/null | awk '{print $2}')
  A=$(grep -m1 '^APP_ENV=' "$D/.env."*.example 2>/dev/null | head -1 | cut -d= -f2)
  if [ "$E" = PRD ]; then DIFF=0; else
    DIFF=$(git -C "$ROOT/SmartCC_Kibal-Client_PRD" diff --name-only "$D" 2>/dev/null | wc -l | tr -d ' ')
    # robust: compare trees via ls-files hash
    a=$(git -C "$ROOT/SmartCC_Kibal-Client_PRD" rev-parse HEAD^{tree}); b=$(git -C "$D" rev-parse HEAD^{tree})
    [ "$a" = "$b" ] && DIFF=0 || DIFF="tree≠"
  fi
  printf "%-6s %-10s %-12s %-8s %s\n" "$E" "$H" "$V" "$A" "$DIFF"
done
echo "참고: tree≠/diff>0 = 코드 드리프트(shared fix 미반영 가능). ENV별 config 차이는 정상."
