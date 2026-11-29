#!/bin/bash
# Kibal (SmartCC IP-PBX) Git Sync
# Commit + Push All Remotes + Auto Log
# Version: 2.0 (macOS/Linux/NAS)
set -uo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

# Python path
PYTHON=$(command -v python3 2>/dev/null || command -v python 2>/dev/null)
if [ -z "$PYTHON" ]; then echo "ERROR: no python found"; exit 1; fi

AUTO=0
STATUS=0
INTERACTIVE=0
COMMIT_MSG=""
# PRD(NAS) 배포 모드: ask(대화형 확인) | yes(--deploy 자동) | no(--no-deploy 생략)
DEPLOY_MODE="ask"
# Wiki AI Agent(WAA): 0=off, 1=auto (WAA_AUTO=1 env로도 활성화)
WIKI_AGENT="${WAA_AUTO:-1}"
# Wiki RAG(SQLite+Ollama) auto index: 0=off, 1=auto
WIKI_RAG_INDEX="${WIKI_RAG_AUTO:-1}"
# Wiki Auto-Doc (LLM work-history docs): 0=off, 1=auto
WIKI_AUTO_DOC="${WIKI_AUTO_DOC:-1}"
# DevHub 연동
DEVHUB_URL="${DEVHUB_URL:-https://192.168.11.2:8095}"
DEVHUB_API_KEY="${DEVHUB_API_KEY:-}"
DEVHUB_PROJECT_ID="${DEVHUB_PROJECT_ID:-smartcc-kibal-client}"
DEVHUB_REPORT="${DEVHUB_REPORT:-1}"

# ── Functions ──

log_result() {
    local status="$1" rc="$2"
    local log_script="$ROOT_DIR/scripts/log.py"
    if [ -f "$log_script" ]; then
        "$PYTHON" "$log_script" "git-sync" "$status" "0" --desc "branch=$BRANCH rc=$rc" 2>/dev/null || true
    fi
}

devhub_post() {
    [ "$DEVHUB_REPORT" = "1" ] || return 0
    [ -n "$DEVHUB_API_KEY" ] || return 0
    local endpoint="$1" payload="$2"
    curl -sk --max-time 5 -X POST "$DEVHUB_URL$endpoint" \
        -H "Content-Type: application/json" \
        -H "Authorization: Bearer $DEVHUB_API_KEY" \
        -d "$payload" >/dev/null 2>&1 || true
}

report_to_devhub() {
    [ "$DEVHUB_REPORT" = "1" ] || return 0
    [ -n "$DEVHUB_API_KEY" ] || return 0
    local head_sha head_msg dirty ahead behind remotes_json machine_id now_iso
    head_sha=$(git rev-parse --short HEAD 2>/dev/null || echo "")
    head_msg=$(git log -1 --pretty=%s 2>/dev/null | head -c 200 || echo "")
    dirty=$(git status --short 2>/dev/null | wc -l | tr -d ' ')
    counts=$(git rev-list --left-right --count "origin/$BRANCH...HEAD" 2>/dev/null || echo "0 0")
    behind=$(echo "$counts" | awk '{print $1}'); ahead=$(echo "$counts" | awk '{print $2}')
    remotes_json=$(git remote -v 2>/dev/null | awk '{print $1" "$2" "$3}' | "$PYTHON" -c 'import sys,json; print(json.dumps([l.strip() for l in sys.stdin if l.strip()]))' 2>/dev/null || echo '[]')
    machine_id=$(hostname -s 2>/dev/null || hostname 2>/dev/null || echo "unknown")
    now_iso=$(date '+%Y-%m-%dT%H:%M:%S%z')
    local status_payload evt_payload
    status_payload=$("$PYTHON" -c "import json,sys; print(json.dumps({'project_id':sys.argv[1],'machine_id':sys.argv[2],'branch':sys.argv[3],'head':sys.argv[4],'head_message':sys.argv[5],'dirty':int(sys.argv[6]),'ahead':int(sys.argv[7]),'behind':int(sys.argv[8]),'remotes':json.loads(sys.argv[9]),'last_sync_at':sys.argv[10]}))" \
        "$DEVHUB_PROJECT_ID" "$machine_id" "$BRANCH" "$head_sha" "$head_msg" "$dirty" "$ahead" "$behind" "$remotes_json" "$now_iso" 2>/dev/null) || return 0
    devhub_post "/api/git-status" "$status_payload"
    evt_payload=$("$PYTHON" -c "import json,sys; print(json.dumps({'project_id':sys.argv[1],'machine_id':sys.argv[2],'event_type':'git-sync','result':sys.argv[3],'branch':sys.argv[4],'commit_hash':sys.argv[5],'message':sys.argv[6]}))" \
        "$DEVHUB_PROJECT_ID" "$machine_id" "$1" "$BRANCH" "$head_sha" "$2" 2>/dev/null) || return 0
    devhub_post "/api/events" "$evt_payload"
}

report() {
    echo
    echo "[4/4] Sync Status Report"
    echo "-----------------------------------------------"
    echo "  HEAD: $(git rev-parse --short HEAD 2>/dev/null || echo 'N/A')"
    echo
    echo "  Recent commits:"
    git --no-pager log --oneline -5 2>/dev/null || echo "  (none)"
    echo
    echo "  Remotes:"
    git remote -v 2>/dev/null || true
    echo
    echo "  [Remote Sync]"
    for r in $(git remote 2>/dev/null); do
        counts=$(git rev-list --left-right --count "$r/$BRANCH...HEAD" 2>/dev/null || echo "0 0")
        behind=$(echo "$counts" | awk '{print $1}')
        ahead=$(echo "$counts" | awk '{print $2}')
        if [ "$behind" = "0" ] && [ "$ahead" = "0" ]; then
            echo "    $r: in sync"
        elif [ "$behind" != "0" ]; then
            echo "    $r: behind=$behind ahead=$ahead"
        else
            echo "    $r: ahead=$ahead"
        fi
    done
    echo "-----------------------------------------------"
    if [ "$RC" = "0" ]; then echo "  RESULT: All OK"
    elif [ "$RC" = "2" ]; then echo "  RESULT: Nothing to commit"
    else echo "  RESULT: FAILED - see errors above"
    fi
    echo "================================================"
}

push_remote() {
    local remote="$1" branch="$2"
    echo "    Pushing to $remote/$branch..."
    # SSH 원격(NAS) 접근 불가 시 즉시 건너뜀(서버 IP 대역 변경 시 nas2 미도달 → push 무한 대기 방지)
    local url host port
    url=$(git remote get-url --push "$remote" 2>/dev/null)
    if [[ "$url" == ssh://* ]]; then
        host=$(echo "$url" | sed -E 's#ssh://([^@]*@)?([^:/]+).*#\2#')
        port=$(echo "$url" | sed -nE 's#ssh://([^@]*@)?[^:/]+:([0-9]+)/.*#\2#p'); port=${port:-22}
        # @>-- 2026-11-17 microdit: SSH alias(~/.ssh/config) 해석 — nc는 alias를 DNS로 찾아 오탐
        cfg=$(ssh -G "$host" 2>/dev/null || true)
        resolved_host=$(echo "$cfg" | awk '$1=="hostname"{print $2; exit}')
        resolved_port=$(echo "$cfg" | awk '$1=="port"{print $2; exit}')
        [ -n "$resolved_host" ] && host="$resolved_host"
        [ -n "$resolved_port" ] && port="$resolved_port"
        if ! nc -z -G 3 "$host" "$port" >/dev/null 2>&1; then
            echo "    SKIP: $remote 접근 경로 없음($host:$port) — 현재 네트워크 대역에서 NAS 미도달"
            return 1
        fi
    fi
    _push_err=$(mktemp)
    if GIT_SSH_COMMAND="ssh -o ConnectTimeout=5 -o BatchMode=yes" git push "$remote" "$branch" 2>"$_push_err"; then
        echo "    $remote: OK"
        return 0
    else
        echo "    WARN: $remote push failed (offline or misconfigured)"
        [ -s "$_push_err" ] && sed 's/^/      /' "$_push_err" | tail -5
        rm -f "$_push_err"
        return 1
    fi
    rm -f "$_push_err"
}

# ── Argument parsing ──

for arg in "$@"; do
    case "$arg" in
        --auto) AUTO=1 ;;
        --status) STATUS=1 ;;
        --interactive) INTERACTIVE=1 ;;
        --deploy) DEPLOY_MODE="yes" ;;
        --no-deploy) DEPLOY_MODE="no" ;;
        --wiki-agent) WIKI_AGENT=1 ;;
        --no-wiki-agent) WIKI_AGENT=0 ;;
        --wiki-rag) WIKI_RAG_INDEX=1 ;;
        --no-wiki-rag) WIKI_RAG_INDEX=0 ;;
        --help|-h)
            echo "Usage: $0 \"commit message\""
            echo "       $0 --auto                  (auto-generate from log)"
            echo "       $0 --interactive           (interactive: branch select/create, confirm push)"
            echo "       $0 --auto --interactive    (interactive branch/menu + auto commit message)"
            echo "       $0 --auto --deploy         (sync + PRD 배포 자동)"
            echo "       $0 --auto --no-deploy      (sync, 배포 묻지 않음)"
            echo "       $0 --auto --wiki-agent     (sync + WAA wiki 문서 자동 생성)"
            echo "       $0 --auto --no-wiki-rag    (wiki RAG 자동색인 끄기, 기본: 켬)"
            echo "       $0 --status                (show sync status)"
            exit 0 ;;
    esac
done

# Remove flags from COMMIT_MSG
for arg in "$@"; do
    case "$arg" in
        --*) ;;
        *) COMMIT_MSG="${COMMIT_MSG:-}$arg " ;;
    esac
done
COMMIT_MSG="${COMMIT_MSG% }"

BRANCH=$(git rev-parse --abbrev-ref HEAD 2>/dev/null || echo "main")

# ── Interactive branch menu ──
if [ "$INTERACTIVE" = "1" ]; then
    if [ ! -t 0 ]; then
        echo "  (비대화형 실행 환경 — --interactive 무시, 현재 브랜치 사용: $BRANCH)"
    else
        echo "================================================"
        echo "  Interactive Git Sync"
        echo "================================================"
        echo "  Current branch: $BRANCH"
        echo
        echo "  Branches:"
        branches=()
        while IFS= read -r b; do
            [ -n "$b" ] && branches+=("$b")
        done < <(git for-each-ref --format='%(refname:short)' refs/heads 2>/dev/null)
        if [ ${#branches[@]} -eq 0 ]; then
            branches+=("$BRANCH")
        fi
        for i in "${!branches[@]}"; do
            idx=$((i + 1))
            marker=""
            if [ "${branches[$i]}" = "$BRANCH" ]; then marker=" (current)"; fi
            echo "    $idx) ${branches[$i]}$marker"
        done
        echo "    n) 새 브랜치 생성"
        echo "    q) 취소"
        echo
        read -r -p "  선택 (번호=전환, n=생성, Enter=현재 유지): " _bsel
        case "${_bsel}" in
            q|Q)
                echo "  취소됨."; exit 0 ;;
            n|N)
                read -r -p "  새 브랜치 이름: " _newb
                _newb="${_newb## }"; _newb="${_newb%% }"
                if [ -z "$_newb" ]; then
                    echo "  브랜치 이름이 비어 있습니다."; exit 1
                fi
                echo "  Creating & switching to: $_newb"
                git switch -c "$_newb" 2>/dev/null || git checkout -b "$_newb" || { echo "  FAILED: branch create/switch"; exit 1; }
                BRANCH=$(git rev-parse --abbrev-ref HEAD 2>/dev/null || echo "$_newb")
                echo "  Current branch: $BRANCH"
                ;;
            "")
                echo "  Keeping branch: $BRANCH"
                ;;
            *)
                if [[ "$_bsel" =~ ^[0-9]+$ ]] && [ "$_bsel" -ge 1 ] && [ "$_bsel" -le "${#branches[@]}" ]; then
                    _target="${branches[$((_bsel - 1))]}"
                    if [ "$_target" != "$BRANCH" ]; then
                        echo "  Switching to: $_target"
                        git switch "$_target" 2>/dev/null || git checkout "$_target" || { echo "  FAILED: branch switch"; exit 1; }
                        BRANCH=$(git rev-parse --abbrev-ref HEAD 2>/dev/null || echo "$_target")
                    else
                        echo "  Keeping branch: $BRANCH"
                    fi
                else
                    echo "  잘못된 선택 — 현재 브랜치 유지: $BRANCH"
                fi
                ;;
        esac
        echo
    fi
fi

# ── Status mode ──
if [ "$STATUS" = "1" ]; then
    HASH=$(git rev-parse --short HEAD 2>/dev/null || echo "?")
    DIRTY=$(git status --short 2>/dev/null | wc -l | tr -d ' ')
    echo "================================================"
    echo "  SmartCC_Kibal (Kibal IP-PBX) Git Status"
    echo "  $(date)"
    echo "================================================"
    echo
    echo "  Branch: $BRANCH"
    echo "  HEAD:   $HASH"
    echo
    if [ "$DIRTY" = "0" ]; then echo "  Tree: clean"; else echo "  Tree: $DIRTY pending"; fi
    echo
    echo "  [Remote Sync]"
    for r in $(git remote 2>/dev/null); do
        counts=$(git rev-list --left-right --count "$r/$BRANCH...HEAD" 2>/dev/null || echo "0 0")
        behind=$(echo "$counts" | awk '{print $1}')
        ahead=$(echo "$counts" | awk '{print $2}')
        if [ "$behind" = "0" ] && [ "$ahead" = "0" ]; then
            echo "    $r: in sync"
        elif [ "$behind" != "0" ]; then
            echo "    $r: behind=$behind ahead=$ahead"
        else
            echo "    $r: ahead=$ahead"
        fi
    done
    echo
    echo "  [Recent Commits]"
    git --no-pager log --oneline -5 2>/dev/null || echo "  (none)"
    echo
    echo "  [Quick Actions]"
    if [ "$DIRTY" != "0" ]; then echo "    -> bash scripts/git-sync.sh --auto"; fi
    echo "================================================"
    exit 0
fi

# ── Usage check ──
if [ "$AUTO" = "0" ] && [ -z "$COMMIT_MSG" ]; then
    if [ "$INTERACTIVE" = "1" ] && [ -t 0 ]; then
        read -r -p "  Commit message (비우면 --auto): " _imsg
        _imsg="${_imsg## }"; _imsg="${_imsg%% }"
        if [ -n "$_imsg" ]; then
            COMMIT_MSG="$_imsg"
        else
            AUTO=1
            echo "  -> auto commit message 사용"
        fi
        echo
    else
        echo "Usage: $0 \"commit message\""
        echo "       $0 --auto                  (auto-generate from log)"
        echo "       $0 --interactive           (interactive: branch select/create, confirm push)"
        echo "       $0 --auto --interactive    (interactive branch/menu + auto commit message)"
        echo "       $0 --auto --deploy         (sync + PRD 배포 자동)"
        echo "       $0 --auto --no-deploy      (sync, 배포 묻지 않음)"
        echo "       $0 --status                (show sync status)"
        exit 1
    fi
fi

RC=0

REMOTES=$(git remote 2>/dev/null | tr '\n' ' ')
echo "================================================"
echo "  SmartCC_Kibal (Kibal IP-PBX) Git Sync"
echo "  Branch: $BRANCH"
echo "  Remotes: $REMOTES"
echo "================================================"
echo

echo "[1/4] Staging all changes..."
git add -A || { echo "FAILED: git add"; exit 1; }
echo "  ok"
echo

# ── [1.5] Wiki AI Agent (WAA) optional auto-generate ──
if [ "$WIKI_AGENT" = "1" ]; then
    echo "[1.5] Wiki AI Agent (WAA) auto-generate..."
    WAA_SCRIPT="$ROOT_DIR/scripts/waa_agent.py"
    if [ -f "$WAA_SCRIPT" ]; then
        if "$PYTHON" "$WAA_SCRIPT" --auto --skip-push 2>&1 | sed 's/^/    /'; then
            git add -A wiki/ AGENTS.md docs/ 2>/dev/null || true
            echo "  WAA: done"
        else
            echo "  WARN: WAA failed (non-fatal, continuing sync)"
        fi
    else
        echo "  WARN: scripts/waa_agent.py not found"
    fi
    echo
fi

# ── [1.6] Wiki RAG auto-index (SQLite+Ollama) ──
if [ "$WIKI_RAG_INDEX" = "1" ]; then
    RAG_SCRIPT="$ROOT_DIR/scripts/wiki_rag.py"
    if [ -f "$RAG_SCRIPT" ] && [ -d "$ROOT_DIR/wiki" ]; then
        echo "[1.6] Wiki RAG auto-index..."
        mkdir -p "$ROOT_DIR/.rag"
        RAG_DB="$ROOT_DIR/.rag/wiki.sqlite3"
        RAG_LOG="$ROOT_DIR/.rag/wiki-index.log"
        RAG_BACKEND="${WIKI_RAG_BACKEND:-ollama}"
        RAG_MODEL="${OLLAMA_EMBED_MODEL:-nomic-embed-text}"
        if [ "${WIKI_RAG_BACKGROUND:-1}" = "1" ]; then
            nohup "$PYTHON" "$RAG_SCRIPT" index --root "$ROOT_DIR/wiki" --db "$RAG_DB" --backend "$RAG_BACKEND" --ollama-model "$RAG_MODEL" >"$RAG_LOG" 2>&1 &
            echo "  RAG: background index started (pid=$!, log=$RAG_LOG, backend=$RAG_BACKEND)"
        else
            if "$PYTHON" "$RAG_SCRIPT" index --root "$ROOT_DIR/wiki" --db "$RAG_DB" --backend "$RAG_BACKEND" --ollama-model "$RAG_MODEL" 2>&1 | tail -5 | sed 's/^/    /'; then
                echo "  RAG: indexed"
            else
                echo "  WARN: RAG index failed (non-fatal)"
            fi
        fi
    fi
    echo
fi

if [ "$AUTO" = "1" ]; then
    echo "[2/4] Generating commit message..."
    if [ -f "$ROOT_DIR/scripts/generate-commit-msg.py" ]; then
        rm -f ".git/AUTO_COMMIT_MSG"
        "$PYTHON" "$ROOT_DIR/scripts/generate-commit-msg.py" || echo "  WARN: auto-generator had issues"
    fi
    if [ -f ".git/AUTO_COMMIT_MSG" ]; then
        FIRST_LINE=$(head -1 ".git/AUTO_COMMIT_MSG")
        echo "  Title: $FIRST_LINE"
        git commit -F ".git/AUTO_COMMIT_MSG" || {
            EXIT_CODE=$?
            if [ $EXIT_CODE -eq 1 ]; then echo "  Nothing to commit - all clean."; RC=2
            else echo "FAILED: git commit"; exit 1; fi
        }
    else
        echo "  Auto-generator not available. Using date-based message."
        git commit -m "chore: $(date '+%Y-%m-%d %H:%M') sync" || {
            EXIT_CODE=$?
            if [ $EXIT_CODE -eq 1 ]; then echo "  Nothing to commit - all clean."; RC=2
            else echo "FAILED: git commit"; exit 1; fi
        }
    fi
else
    echo "[2/4] Committing: $COMMIT_MSG"
    git commit -m "$COMMIT_MSG" || {
        EXIT_CODE=$?
        if [ $EXIT_CODE -eq 1 ]; then echo "  Nothing to commit - all clean."; RC=2
        else echo "FAILED: git commit"; exit 1; fi
    }
fi
echo

if [ "$RC" = "0" ] || [ "$RC" = "2" ]; then
    _do_push=1
    if [ "$INTERACTIVE" = "1" ] && [ -t 0 ]; then
        echo "  Target remotes: $(git remote 2>/dev/null | tr '\n' ' ')"
        read -r -p "  Push '$BRANCH' to all remotes? [Y/n] " _pans
        case "$_pans" in
            n|N|no|NO) _do_push=0 ;;
        esac
    fi
    if [ "$_do_push" = "1" ]; then
        echo "[3/4] Pushing to all remotes..."
        PUSH_OK=0
        PUSH_FAIL=0
        for r in $(git remote 2>/dev/null); do
            if push_remote "$r" "$BRANCH"; then
                PUSH_OK=$((PUSH_OK + 1))
            else
                PUSH_FAIL=$((PUSH_FAIL + 1))
            fi
        done
        echo "  Push complete: $PUSH_OK OK, $PUSH_FAIL failed"
    else
        echo "[3/4] Push skipped (interactive)."
        echo "  -> git push <remote> $BRANCH"
    fi
    echo
fi

report

# ── [5/5] PRD(NAS) 배포 (선택) ──
# DEPLOY_MODE: ask(대화형 확인) / yes(--deploy 자동) / no(--no-deploy 생략)
# - 동기화 실패(RC 0/2 아님)면 배포 생략
# - 비대화형 실행(터미널 없음) 시 기본 생략, --deploy로 강제
deploy_to_prd() {
    echo
    echo "[5/5] PRD(NAS) 배포"
    echo "-----------------------------------------------"
    if [ -f "$ROOT_DIR/deploy_to_nas_v2.sh" ]; then
        bash "$ROOT_DIR/deploy_to_nas_v2.sh"
        return $?
    fi
    echo "  ERROR: deploy_to_nas_v2.sh not found"
    return 1
}

DEPLOY_RC=""
case "$DEPLOY_MODE" in
    no)
        : # --no-deploy: 배포 생략
        ;;
    yes)
        if [ "$RC" = "0" ] || [ "$RC" = "2" ]; then
            deploy_to_prd
            DEPLOY_RC=$?
        else
            echo "  --deploy 요청됐으나 동기화 실패(RC=$RC)로 배포 건너뜀"
        fi
        ;;
    ask)
        if [ "$RC" != "0" ] && [ "$RC" != "2" ]; then
            echo "  (동기화 실패 — 배포 건너뜀)"
        elif [ ! -t 0 ]; then
            echo "  (비대화형 실행 — 배포 생략. 배포하려면 --deploy 추가)"
        else
            if [ "$RC" = "2" ]; then echo "  (커밋할 변경 없음 — 현재 로컬 상태 기준 배포 가능)"; fi
            echo
            read -r -p "  PRD(NAS)에 배포하시겠습니까? [y/N] " _deploy_ans
            case "$_deploy_ans" in
                [yY]|[yY][eE][sS])
                    deploy_to_prd
                    DEPLOY_RC=$?
                    ;;
                *)
                    echo "  배포 생략."
                    ;;
            esac
        fi
        ;;
esac

# ── [6] Wiki Auto-Doc (work history -> wiki docs) ──
if [ "$WIKI_AUTO_DOC" = "1" ] && { [ "$RC" = "0" ] || [ "$RC" = "2" ]; }; then
    AUTO_DOC_SCRIPT="$ROOT_DIR/scripts/wiki_auto_doc.py"
    if [ -f "$AUTO_DOC_SCRIPT" ]; then
        mkdir -p "$ROOT_DIR/.rag"
        nohup "$PYTHON" "$AUTO_DOC_SCRIPT" run --days 1 >"$ROOT_DIR/.rag/wiki-auto-doc.log" 2>&1 &
        echo "  Wiki Auto-Doc: background started (pid=$!, log=.rag/wiki-auto-doc.log)"
    fi
fi

_dh_result="ok"; [ "$RC" = "0" ] || [ "$RC" = "2" ] || _dh_result="fail"
_dh_msg="git-sync rc=$RC branch=$BRANCH"
report_to_devhub "$_dh_result" "$_dh_msg" || true

log_result "PASSED" "$RC"
[ "$RC" != "0" ] && log_result "FAILED" "$RC"

if [ -n "$DEPLOY_RC" ] && [ "$DEPLOY_RC" != "0" ]; then
    echo "  WARN: 배포 실패 (rc=$DEPLOY_RC) — 동기화는 정상 완료, 원격 수동 점검 필요"
fi

exit $RC
