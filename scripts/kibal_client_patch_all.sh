#!/usr/bin/env bash
# shared fix를 4 env repo에 병렬 cherry-pick. 인자: <commit-or-ref> [baseBranch=main]
set -uo pipefail
[ $# -ge 1 ] || { echo "usage: kibal_client_patch_all.sh <commit> [main]"; exit 2; }
REF="$1"; BASE="${2:-main}"; ROOT="${ROOT:-/Users/microdit/Downloads/dev}"
for E in PRD DEV TEST EXT; do
  D="$ROOT/SmartCC_Kibal-Client_${E}"; [ -d "$D/.git" ] || { echo "$E skip"; continue; }
  echo "== $E =="; ( cd "$D" && git fetch -q origin 2>/dev/null; git checkout -q "$BASE" 2>/dev/null && git pull -q --ff-only 2>/dev/null
    if git cherry-pick -x "$REF" >/dev/null 2>&1; then echo "  cherry-pick OK"; else echo "  CONFLICT(수동해결 필요)"; git cherry-pick --abort 2>/dev/null; fi )
done
echo "완료: 각 repo push는 `git -C <dir> push origin <BASE>` 로 개별 확인 후 실행."
