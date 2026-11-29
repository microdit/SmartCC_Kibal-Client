#!/usr/bin/env python3
"""Wiki Auto-Doc Generator

Automatically generates/updates wiki documents from git work history.
Uses Ollama local LLM for generation and optional wiki_rag DB for context.

Doc types -> wiki folders:
  report       -> wiki/06_Reports/
  design       -> wiki/02_Design/
  api          -> wiki/02_Design/
  architecture -> wiki/02_Design/
  dataflow     -> wiki/02_Design/
  structure    -> wiki/02_Design/
  test         -> wiki/03_Guides/
  plan         -> wiki/01_Projects/

Usage:
  python3 scripts/wiki_auto_doc.py run --days 1
  python3 scripts/wiki_auto_doc.py run --since 2026-11-29
  python3 scripts/wiki_auto_doc.py run --dry-run
  python3 scripts/wiki_auto_doc.py status
  python3 scripts/wiki_auto_doc.py install-launchd --interval-minutes 60
"""
from __future__ import annotations

import argparse
import json
import os
import re
import subprocess
import sys
from datetime import datetime, timedelta, timezone
from pathlib import Path
from typing import Dict, List, Optional

ROOT = Path(__file__).resolve().parent.parent
STATE_PATH = ROOT / ".rag" / "wiki_auto_doc_state.json"
DEFAULT_MODEL = os.environ.get("WAA_MODEL", "qwen2.5-coder:latest")
OLLAMA_HOST = os.environ.get("OLLAMA_HOST", "http://127.0.0.1:11434").rstrip("/")
RAG_DB = ROOT / ".rag" / "wiki.sqlite3"

DOC_TYPES = {
    "report": {"dir": "wiki/06_Reports", "label": "작업 보고서"},
    "design": {"dir": "wiki/02_Design", "label": "설계서"},
    "api": {"dir": "wiki/02_Design", "label": "API 문서"},
    "architecture": {"dir": "wiki/02_Design", "label": "아키텍처 문서"},
    "dataflow": {"dir": "wiki/02_Design", "label": "데이터 흐름 문서"},
    "structure": {"dir": "wiki/02_Design", "label": "구조 설명 문서"},
    "test": {"dir": "wiki/03_Guides", "label": "테스트 문서"},
    "plan": {"dir": "wiki/01_Projects", "label": "기획 문서"},
}

MANAGED_MARK = "wiki-auto-doc:managed"


def sh(cmd: List[str], cwd: Path = ROOT) -> str:
    r = subprocess.run(cmd, cwd=str(cwd), capture_output=True, text=True)
    return (r.stdout or "") + ("\n" + r.stderr if r.returncode != 0 and r.stderr else "")


def git_log_since(since_iso: str) -> str:
    return sh(["git", "log", f"--since={since_iso}", "--date=iso", "--pretty=format:%h %ad %an %s", "--name-status"])


def git_recent_log(days: int) -> str:
    since = (datetime.now() - timedelta(days=days)).strftime("%Y-%m-%d")
    return git_log_since(since)


def git_diff_stat(days: int) -> str:
    since = (datetime.now() - timedelta(days=days)).strftime("%Y-%m-%d")
    # approximate: diff from commits since; use log --stat for simplicity
    return sh(["git", "log", f"--since={since}", "--stat", "--pretty=format:--- %h %ad %s", "--date=short"])


def load_state() -> Dict:
    if STATE_PATH.exists():
        try:
            return json.loads(STATE_PATH.read_text(encoding="utf-8"))
        except Exception:
            return {}
    return {}


def save_state(state: Dict) -> None:
    STATE_PATH.parent.mkdir(parents=True, exist_ok=True)
    STATE_PATH.write_text(json.dumps(state, ensure_ascii=False, indent=2), encoding="utf-8")


def ollama_chat(prompt: str, system: str = "", model: str = DEFAULT_MODEL, timeout: int = 180) -> str:
    import urllib.request, urllib.error
    payload = {
        "model": model,
        "messages": ([{"role": "system", "content": system}] if system else []) + [{"role": "user", "content": prompt}],
        "stream": False,
        "options": {"temperature": 0.2, "num_predict": 2048},
    }
    data = json.dumps(payload).encode("utf-8")
    req = urllib.request.Request(f"{OLLAMA_HOST}/api/chat", data=data, headers={"Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            d = json.loads(resp.read().decode("utf-8"))
            return ((d.get("message") or {}).get("content") or "").strip()
    except Exception as e:
        return f"[OLLAMA_ERROR] {e}"


def rag_search(query: str, top_k: int = 4) -> List[Dict]:
    script = ROOT / "scripts" / "wiki_rag.py"
    if not script.exists() or not RAG_DB.exists():
        return []
    try:
        r = subprocess.run([sys.executable, str(script), "search", "--db", str(RAG_DB), "--query", query, "--top-k", str(top_k)], cwd=str(ROOT), capture_output=True, text=True, timeout=120)
        if r.returncode != 0:
            return []
        d = json.loads(r.stdout)
        return d.get("results", [])
    except Exception:
        return []


def detect_doc_types(changed_text: str) -> List[str]:
    t = changed_text.lower()
    types = {"report"}  # always produce a work report
    if any(k in t for k in ["api", "endpoint", "route", "openapi", "swagger", "/api/"]):
        types.add("api")
    if any(k in t for k in ["design", "설계", "hld", "lld", "ui", "schema"]):
        types.add("design")
    if any(k in t for k in ["architecture", "아키텍처", "component", "service", "module"]):
        types.add("architecture")
    if any(k in t for k in ["dataflow", "데이터 흐름", "flow", "pipeline", "queue", "sync"]):
        types.add("dataflow")
    if any(k in t for k in ["structure", "구조", "directory", "tree", "layout"]):
        types.add("structure")
    if any(k in t for k in ["test", "pytest", "flutter test", "검증", "e2e"]):
        types.add("test")
    if any(k in t for k in ["plan", "기획", "roadmap", "milestone", "작업계획"]):
        types.add("plan")
    return [x for x in DOC_TYPES.keys() if x in types]


def managed_path(doc_type: str, date_str: str) -> Path:
    info = DOC_TYPES[doc_type]
    d = ROOT / info["dir"]
    d.mkdir(parents=True, exist_ok=True)
    name = f"{date_str}_AUTO_{doc_type.upper()}_작업이력기반_v1.0.md"
    return d / name


def render_header(doc_type: str, date_str: str, model: str, since: str) -> str:
    info = DOC_TYPES[doc_type]
    return (
        f"<!-- {MANAGED_MARK} type={doc_type} date={date_str} -->\n"
        f"# AUTO {info['label']} (작업 이력 기반) v1.0\n\n"
        f"- 생성일: {date_str}\n"
        f"- 문서 유형: {info['label']} (`{doc_type}`)\n"
        f"- 기준 기간: {since} ~ {date_str}\n"
        f"- 생성 엔진: Ollama `{model}` + git history" + (" + wiki_rag" if RAG_DB.exists() else "") + "\n"
        f"- 관리 방식: 자동 생성/갱신 (managed marker)\n\n"
    )


def build_prompt(doc_type: str, work_log: str, diff_stat: str, rag_ctx: str) -> str:
    info = DOC_TYPES[doc_type]
    return f"""당신은 소프트웨어 프로젝트 Wiki 문서 작성자입니다.
아래 git 작업 이력을 바탕으로 '{info['label']}'를 한국어 Markdown으로 작성하세요.

## 필수 규칙
- 사실 기반: 제공된 작업 이력/변경 통계에 없는 내용은 추정하지 말고 '확인 필요'로 표시.
- 섹션은 명확한 ## 제목 사용.
- 파일 경로, 커밋 해시, 명령어는 코드블록/백틱 사용.
- 마지막에 '## 미확인/후속 작업' 섹션 포함.
- 문서 유형에 맞게 구성:
  - report: 요약, 변경사항, 검증, 리스크, 후속작업
  - design: 목적, 범위, 컴포넌트/모듈, 인터페이스, 제약, 후속작업
  - api: 목적, 엔드포인트/인터페이스, 요청/응답/에러, 인증/보안, 후속작업
  - architecture: 목적, 구성요소, 의존관계, 배포/운영 관점, 후속작업
  - dataflow: 목적, 데이터 소스/싱크, 흐름 단계, 저장/전달, 후속작업
  - structure: 목적, 디렉터리/모듈 구조, 책임, 변경 영향, 후속작업
  - test: 목적, 테스트 범위, 실행 명령, 결과/미실행, 후속작업
  - plan: 목적, 범위, 작업 항목, 일정/우선순위, 리스크, 후속작업

## Git 작업 이력
```text
{work_log[:12000]}
```

## Git 변경 통계
```text
{diff_stat[:8000]}
```

## Wiki RAG 참고 컨텍스트
```text
{rag_ctx[:6000]}
```
"""


def rag_context(query: str) -> str:
    results = rag_search(query, top_k=4)
    if not results:
        return "(RAG 컨텍스트 없음)"
    lines = []
    for r in results:
        lines.append(f"- [{r.get('score')}] {r.get('path')} :: {r.get('heading')}\n  {r.get('snippet','')}")
    return "\n".join(lines)


def upsert_managed_doc(path: Path, content: str) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(content, encoding="utf-8")


def cmd_run(args: argparse.Namespace) -> int:
    days = args.days
    since_dt = datetime.now() - timedelta(days=days)
    if args.since:
        try:
            since_dt = datetime.fromisoformat(args.since)
        except Exception:
            since_dt = datetime.now() - timedelta(days=days)
    since_iso = since_dt.strftime("%Y-%m-%d")
    date_str = datetime.now().strftime("%Y%m%d")

    work_log = git_recent_log(days) if not args.since else git_log_since(since_iso)
    diff_stat = git_diff_stat(days)
    if not work_log.strip():
        print(json.dumps({"ok": True, "skipped": "no_work_log", "since": since_iso}, ensure_ascii=False))
        return 0

    doc_types = args.types.split(",") if args.types else detect_doc_types(work_log + "\n" + diff_stat)
    doc_types = [t.strip() for t in doc_types if t.strip() in DOC_TYPES]
    if not doc_types:
        doc_types = ["report"]

    generated = []
    for dt in doc_types:
        query = f"{DOC_TYPES[dt]['label']} {work_log[:300]}"
        ctx = rag_context(query)
        prompt = build_prompt(dt, work_log, diff_stat, ctx)
        system = "정확하고 간결한 한국어 기술 문서를 작성한다. 추정 금지."
        body = ollama_chat(prompt, system=system, model=args.model)
        if body.startswith("[OLLAMA_ERROR]"):
            generated.append({"type": dt, "ok": False, "error": body})
            continue
        content = render_header(dt, date_str, args.model, since_iso) + body.strip() + "\n"
        out = managed_path(dt, date_str)
        if args.dry_run:
            generated.append({"type": dt, "ok": True, "dry_run": True, "path": str(out), "chars": len(content)})
        else:
            upsert_managed_doc(out, content)
            generated.append({"type": dt, "ok": True, "path": str(out.relative_to(ROOT)), "chars": len(content)})

    state = load_state()
    state["last_run"] = datetime.now().isoformat(timespec="seconds")
    state["last_since"] = since_iso
    state["last_types"] = doc_types
    state["last_results"] = generated
    if not args.dry_run:
        save_state(state)

    print(json.dumps({"ok": True, "since": since_iso, "date": date_str, "generated": generated}, ensure_ascii=False, indent=2))
    return 0


def cmd_status(_: argparse.Namespace) -> int:
    state = load_state()
    print(json.dumps({"ok": True, "state_path": str(STATE_PATH), "state": state}, ensure_ascii=False, indent=2))
    return 0


def cmd_install_launchd(args: argparse.Namespace) -> int:
    label = args.label
    interval = max(5, args.interval_minutes) * 60
    plist = Path.home() / "Library" / "LaunchAgents" / f"{label}.plist"
    log_dir = ROOT / ".rag"
    log_dir.mkdir(parents=True, exist_ok=True)
    program = ["/usr/bin/python3", str(ROOT / "scripts" / "wiki_auto_doc.py"), "run", "--days", str(args.days)]
    plist_content = f"""<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>{label}</string>
  <key>ProgramArguments</key><array>{''.join(f'<string>{x}</string>' for x in program)}</array>
  <key>WorkingDirectory</key><string>{ROOT}</string>
  <key>StartInterval</key><integer>{interval}</integer>
  <key>StandardOutPath</key><string>{log_dir / 'wiki-auto-doc.out.log'}</string>
  <key>StandardErrorPath</key><string>{log_dir / 'wiki-auto-doc.err.log'}</string>
  <key>RunAtLoad</key><true/>
</dict></plist>
"""
    if args.dry_run:
        print(plist_content)
        print(f"# dry-run: would write {plist}")
        return 0
    plist.parent.mkdir(parents=True, exist_ok=True)
    plist.write_text(plist_content, encoding="utf-8")
    # load launchd
    uid = os.getuid()
    subprocess.run(["launchctl", "bootout", f"gui/{uid}", str(plist)], capture_output=True)
    r = subprocess.run(["launchctl", "bootstrap", f"gui/{uid}", str(plist)], capture_output=True, text=True)
    ok = r.returncode == 0
    print(json.dumps({"ok": ok, "plist": str(plist), "interval_seconds": interval, "stdout": r.stdout, "stderr": r.stderr}, ensure_ascii=False, indent=2))
    return 0 if ok else 1


def main() -> int:
    p = argparse.ArgumentParser(description="Wiki Auto-Doc Generator")
    sub = p.add_subparsers(dest="cmd", required=True)

    pr = sub.add_parser("run", help="Generate/update docs from recent git history")
    pr.add_argument("--days", type=int, default=1)
    pr.add_argument("--since", help="YYYY-MM-DD or ISO date")
    pr.add_argument("--types", help="Comma-separated: report,design,api,architecture,dataflow,structure,test,plan")
    pr.add_argument("--model", default=DEFAULT_MODEL)
    pr.add_argument("--dry-run", action="store_true")
    pr.set_defaults(func=cmd_run)

    ps = sub.add_parser("status", help="Show last run state")
    ps.set_defaults(func=cmd_status)

    pl = sub.add_parser("install-launchd", help="Install macOS launchd periodic job")
    pl.add_argument("--label", default="com.microdit.kibal.wiki-auto-doc")
    pl.add_argument("--interval-minutes", type=int, default=60)
    pl.add_argument("--days", type=int, default=1)
    pl.add_argument("--dry-run", action="store_true")
    pl.set_defaults(func=cmd_install_launchd)

    args = p.parse_args()
    return args.func(args)


if __name__ == "__main__":
    raise SystemExit(main())
