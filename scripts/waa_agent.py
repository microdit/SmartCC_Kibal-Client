#!/usr/bin/env python3
from __future__ import annotations
"""Wiki AI Agent CLI (waa) — Phase 3: Agent CLI + Git Hook + Validation Pipeline.

Usage:
  waa --auto                         Full automation pipeline
  waa --auto --skip-push             No push
  waa --analyze                      Analysis only
  waa --analyze --path src/          Specific path
  waa --analyze --verbose            Detailed output
  waa --generate [type]              Generate specific doc type
  waa --generate log --dry-run       Preview only
  waa --validate                     Validate all wiki docs
  waa --validate wiki/07_Logs/*.md   Validate specific
  waa --ingest                       Re-index Qdrant
  waa --status                       Agent status
"""

import json, os, re, subprocess, sys
from datetime import date, datetime
from pathlib import Path
from typing import Any

sys.stdout.reconfigure(encoding="utf-8")
sys.stderr.reconfigure(encoding="utf-8")

# Ensure scripts/ is in path
SCRIPTS = Path(__file__).resolve().parent
if str(SCRIPTS) not in sys.path:
    sys.path.insert(0, str(SCRIPTS))

import wiki_agent as wa


def root() -> Path:
    return Path(__file__).resolve().parent.parent


def cmd_auto(skip_push: bool = False, model: str | None = None):
    """Full automation pipeline: detect -> analyze -> generate -> save -> push."""
    if model:
        wa.LLM_MODEL = model

    if not wa.acquire_pid_lock():
        print("[waa] Another instance running, exiting", file=sys.stderr)
        sys.exit(1)

    try:
        # 0. Pre-check Qdrant + Ollama connectivity (graceful skip)
        qdrant_ok = _check_qdrant().get("online", False)
        ollama_ok = _check_ollama().get("online", False)
        if not qdrant_ok or not ollama_ok:
            print("[waa] Qdrant or Ollama unreachable — skipping wiki agent", file=sys.stderr)
            return

        # 1. Change detection
        staged = _get_changed_files()
        if not staged:
            print("[waa] No changes detected", file=sys.stderr)
            return

        # Skip if ONLY wiki/docs changed — prevents self-generation loop
        only_wiki = all(f.startswith(("wiki/", "docs/", "AGENTS.md")) for f in staged)
        if only_wiki:
            print("[waa] Only wiki/docs changes, skipping auto-generation", file=sys.stderr)
            return

        # 2. Diff analysis
        context = _analyze_diff(staged)
        if not context:
            print("[waa] Unable to analyze diff", file=sys.stderr)
            return

        # 3. Run wiki_agent analyze + generate
        result = wa.analyze_and_generate(staged, context)
        if result.get("doc_path"):
            print(f"[waa] Document generated: {result['doc_path']}", file=sys.stderr)
        else:
            print(f"[waa] No document generated (type={result.get('doc_type', '?')})", file=sys.stderr)

        # 4. Git sync (unless --skip-push)
        if not skip_push:
            _git_sync(staged)

    finally:
        wa.release_pid_lock()


def cmd_analyze(path: str = ".", verbose: bool = False):
    """Analysis only mode."""
    repo = root()
    os.chdir(repo)

    staged = _get_changed_files()
    if not staged:
        print(json.dumps({"status": "no_changes", "files": []}, ensure_ascii=False))
        return

    context = _analyze_diff(staged)
    result = {
        "status": "ok",
        "files_count": len(staged),
        "files": staged,
        "analysis": context,
    }
    if verbose:
        # RAG search
        rag = wa.qdrant_search(" ".join(staged[:3]), top_k=3)
        result["rag_results"] = [
            {"score": r["score"], "source": r.get("source", "")} for r in rag
        ]
    print(json.dumps(result, ensure_ascii=False, indent=2))


def cmd_generate(doc_type: str, dry_run: bool = False):
    """Generate a specific document type."""
    staged = _get_changed_files()
    if not staged:
        print("[waa] No staged changes, using git log", file=sys.stderr)
        staged = _recent_files()

    context = _analyze_diff(staged)
    rag = wa.qdrant_search(" ".join(staged[:3]), top_k=3)
    rag_context = wa.build_rag_context(rag)

    diff_summary = f"Type: manual | Files: {len(staged)}"
    template_vars = {
        "date": date.today().isoformat(),
        "time": datetime.now().strftime("%H:%M"),
        "change_type": "manual",
        "additions": 0, "deletions": 0, "files_changed": len(staged),
    }

    content = wa.generate_templated_doc(
        doc_type, template_vars, rag_context, diff_summary, staged
    )
    if not content:
        print("[waa] Generation failed", file=sys.stderr)
        return

    if dry_run:
        print(content)
    else:
        doc_path = wa.save_wiki_doc(content, doc_type, staged)
        if doc_path:
            print(f"[waa] Generated: {doc_path}", file=sys.stderr)


def cmd_validate(targets: list[str] | None = None):
    """Validate wiki documents."""
    if targets:
        paths = []
        base = root()
        for t in targets:
            p = Path(t)
            if not p.is_absolute():
                p = base / p
            if p.is_dir():
                paths.extend(list(p.rglob("*.md")))
            elif p.exists():
                paths.append(p)
    else:
        wiki_dir = root() / "wiki"
        paths = list(wiki_dir.rglob("*.md")) if wiki_dir.exists() else []

    results = []
    for p in paths:
        if not p.exists():
            results.append({"file": str(p), "error": "not found"})
            continue
        try:
            content = p.read_text(encoding="utf-8")
            doc_type = "knowledge"
            if "07_Logs" in str(p):
                doc_type = "log"
            elif "template" in str(p):
                doc_type = "design"
            issues = wa.validate_document(content, doc_type, strict=True, current_path=str(p))
            try:
                rel = str(p.relative_to(root()))
            except ValueError:
                rel = str(p)
            results.append({
                "file": rel,
                "issues": issues,
                "valid": len(issues) == 0,
                "size": len(content),
            })
        except Exception as e:
            rel = str(p)
            try:
                rel = str(p.relative_to(root()))
            except ValueError:
                pass
            results.append({"file": rel, "error": str(e)})

    print(json.dumps(results, ensure_ascii=False, indent=2))
    return results


def cmd_ingest():
    """Re-index wiki to Qdrant."""
    ingest_script = SCRIPTS / "ingest_wiki.py"
    if not ingest_script.exists():
        print("[waa] ingest_wiki.py not found", file=sys.stderr)
        return
    result = subprocess.run(
        [sys.executable, str(ingest_script)],
        capture_output=False, cwd=root(),
    )
    sys.exit(result.returncode)


def cmd_status():
    """Show agent status."""
    repo = root()
    status = {
        "version": "4.0",
        "phase": "Phase 4: Agent Framework + Context Composer 6-tier",
        "date": date.today().isoformat(),
        "time": datetime.now().strftime("%H:%M:%S"),
        "ollama": _check_ollama(),
        "llm_runtime": _llm_runtime(),
        "qdrant": _check_qdrant(),
        "templates": _list_dir(repo / "wiki" / "templates"),
        "prompts": _list_dir(repo / "wiki" / "prompts"),
        "git_branch": _git_cmd("rev-parse --abbrev-ref HEAD"),
        "last_commit": _git_cmd("log --oneline -1"),
    }
    print(json.dumps(status, ensure_ascii=False, indent=2))


# ── helpers ─────────────────────────────────────────────────────────

def _get_changed_files() -> list[str]:
    """Get staged + unstaged changed files."""
    enc = "utf-8"
    r = root()
    result = subprocess.run(
        ["git", "-c", "core.quotepath=false", "diff", "--name-only", "--cached"],
        capture_output=True, text=False, cwd=r,
    )
    stdout = result.stdout.decode(enc, errors="replace") if result.stdout else ""
    staged = [f.strip() for f in stdout.split("\n") if f.strip()]

    result2 = subprocess.run(
        ["git", "-c", "core.quotepath=false", "diff", "--name-only"],
        capture_output=True, text=False, cwd=r,
    )
    stdout2 = result2.stdout.decode(enc, errors="replace") if result2.stdout else ""
    unstaged = [f.strip() for f in stdout2.split("\n") if f.strip()]

    all_files = list(dict.fromkeys(staged + unstaged))
    return all_files


def _analyze_diff(staged: list[str]) -> dict | None:
    """Analyze staged changes, return context dict."""
    r = root()
    if not staged:
        return None

    stat = subprocess.run(
        ["git", "-c", "core.quotepath=false", "diff", "--cached", "--stat"],
        capture_output=True, text=False, cwd=r,
    )
    stdout = stat.stdout.decode("utf-8", errors="replace") if stat.stdout else ""
    additions = 0
    deletions = 0
    for line in stdout.split("\n"):
        m = re.search(r"(\d+) insertion", line)
        if m:
            additions += int(m.group(1))
        m = re.search(r"(\d+) deletion", line)
        if m:
            deletions += int(m.group(1))

    code_files = [f for f in staged if not f.startswith(("wiki/", "docs/", "AGENTS.md"))]
    context = {
        "type": "feat" if code_files else "docs",
        "files_changed": len(staged),
        "additions": additions,
        "deletions": deletions,
    }
    return context


def _recent_files(count: int = 5) -> list[str]:
    """Get files from most recent commit."""
    r = root()
    result = subprocess.run(
        ["git", "-c", "core.quotepath=false", "diff", "--name-only", "HEAD~1", "HEAD"],
        capture_output=True, text=False, cwd=r,
    )
    stdout = result.stdout.decode("utf-8", errors="replace") if result.stdout else ""
    files = [f.strip() for f in stdout.split("\n") if f.strip()]
    return files[:count]


def _git_sync(staged: list[str]):
    """Auto git add + commit + push."""
    r = root()
    if not staged:
        return

    # git add if not already staged
    subprocess.run(["git", "add", "-A"], capture_output=True, cwd=r)

    # Generate commit message
    msg_script = SCRIPTS / "generate-commit-msg.py"
    if msg_script.exists():
        subprocess.run([sys.executable, str(msg_script)], capture_output=False, cwd=r)


def _check_ollama() -> dict:
    """Check Ollama connectivity and model status."""
    try:
        import urllib.request, json
        req = urllib.request.Request(f"{wa.OLLAMA_URL}/api/tags")
        with urllib.request.urlopen(req, timeout=5) as resp:
            data = json.loads(resp.read())
            models = [m["name"] for m in data.get("models", [])]
            return {"online": True, "models": models, "active": wa.LLM_MODEL in models}
    except Exception as e:
        return {"online": False, "models": [], "error": str(e)}


def _llm_runtime() -> dict:
    """Report resolved LLM placement so misconfig is visible.

    WAA_NUM_GPU unset falls back to Ollama's full-GPU default. On hosts whose
    Vulkan backend corrupts logits this yields HTTP 500 or silently garbled
    output, so the resolved value is surfaced in --status.
    """
    return {
        "model": wa.LLM_MODEL,
        "num_gpu": wa.LLM_NUM_GPU,
        "placement": "cpu" if wa.LLM_NUM_GPU == 0 else (
            "gpu-partial" if wa.LLM_NUM_GPU else "gpu-full(default)"
        ),
    }


def _check_qdrant() -> dict:
    """Check Qdrant connectivity and collection info."""
    try:
        import urllib.request, json
        req = urllib.request.Request(f"{wa.QDRANT_URL}/collections/{wa.COLLECTION}")
        with urllib.request.urlopen(req, timeout=5) as resp:
            data = json.loads(resp.read())
            points = data.get("result", {}).get("points_count", 0)
            return {"online": True, "collection": wa.COLLECTION, "points": points}
    except Exception as e:
        return {"online": False, "error": str(e)}


def _list_dir(path: Path) -> list[str]:
    """List files in a directory."""
    if path.exists():
        return sorted(f.name for f in path.iterdir() if f.is_file())
    return []


def cmd_smart_scan(project_id: str = "", path: str = "", drift: bool = False):
    """Run semantic smart scan + optional drift detection."""
    import time
    sys.path.insert(0, str(root() / "src"))
    from backend.services.project_cache import project_cache, _detect_language, _collect_project_files
    from backend.services.semantic_analyzer import create_analyzer
    from backend.services.knowledge_graph import knowledge_graph

    target_path = path or str(root())
    pid = project_id or Path(target_path).name
    t0 = time.time()

    print(f"[waa] Smart scanning project '{pid}' at {target_path} ...")
    files = _collect_project_files(target_path)
    stats = {"total": len(files), "scanned": 0, "skipped": 0, "deleted": 0}

    for f in files:
        if project_cache.is_hit(pid, f["rel_path"], f["hash"]):
            stats["skipped"] += 1
            continue
        analyzer = create_analyzer(f["path"], f["content"])
        if analyzer is None:
            stats["skipped"] += 1
            continue
        result = analyzer.analyze()
        lang = _detect_language(f["path"])
        project_cache.store_file(pid, f["rel_path"], f["hash"], lang,
                                 symbol_count=len(result.get("classes", [])) + len(result.get("functions", [])),
                                 line_count=f["content"].count("\n") + 1)
        project_cache.store_symbols(pid, f["rel_path"], result.get("classes", []) + result.get("functions", []))
        project_cache.store_dependencies(pid, f["rel_path"], result.get("dependencies", []))
        stats["scanned"] += 1

    existing = {f["rel_path"] for f in files}
    project_cache.cleanup_deleted(pid, existing)
    duration_ms = int((time.time() - t0) * 1000)
    project_cache.log_scan(pid, stats["total"], stats["scanned"], stats["skipped"], stats["deleted"], duration_ms)
    summary = project_cache.get_project_summary(pid)

    print(f"[waa] Smart scan complete: {stats['scanned']} scanned, {stats['skipped']} skipped, {duration_ms}ms")
    print(f"[waa] Summary: {json.dumps(summary, indent=2)}")

    if drift:
        symbols = project_cache.get_symbols(pid)
        knowledge_graph.build_mappings(pid, symbols)
        drifts = knowledge_graph.detect_drift(pid)
        print(f"[waa] Drift detection: {len(drifts)} issues found")
        for d in drifts:
            print(f"  [{d['severity']}] {d['entity_name']}: {d['reason']}")


def _git_cmd(cmd: str) -> str:
    """Run a git command and return stdout."""
    r = root()
    result = subprocess.run(
        ["git", "-c", "core.quotepath=false"] + cmd.split(),
        capture_output=True, text=False, cwd=r,
    )
    stdout = result.stdout.decode("utf-8", errors="replace") if result.stdout else ""
    return stdout.strip()


def main():
    import argparse
    parser = argparse.ArgumentParser(description="Wiki AI Agent (waa)")
    parser.add_argument("--auto", action="store_true", help="Full automation pipeline")
    parser.add_argument("--analyze", action="store_true", help="Analysis only")
    parser.add_argument("--generate", type=str, help="Generate document type (log/knowledge/design)")
    parser.add_argument("--validate", nargs="*", help="Validate wiki documents")
    parser.add_argument("--ingest", action="store_true", help="Re-index Qdrant")
    parser.add_argument("--status", action="store_true", help="Agent status")
    parser.add_argument("--skip-push", action="store_true", help="Skip git push")
    parser.add_argument("--dry-run", action="store_true", help="Preview without saving")
    parser.add_argument("--verbose", action="store_true", help="Detailed output")
    parser.add_argument("--path", type=str, default=".", help="Target path")
    parser.add_argument("--model", type=str, help="LLM model override")
    parser.add_argument("--project-id", type=str, default="", help="Project ID for smart-scan")
    parser.add_argument("--smart-scan", action="store_true", help="Run semantic smart scan on project")
    parser.add_argument("--drift", action="store_true", help="Detect wiki-code drift after smart scan")
    args = parser.parse_args()

    if args.smart_scan:
        cmd_smart_scan(project_id=args.project_id or "", path=args.path, drift=args.drift)
    elif args.auto:
        cmd_auto(skip_push=args.skip_push, model=args.model)
    elif args.analyze:
        cmd_analyze(path=args.path, verbose=args.verbose)
    elif args.generate:
        cmd_generate(args.generate, dry_run=args.dry_run)
    elif args.validate is not None:
        cmd_validate(args.validate if args.validate else None)
    elif args.ingest:
        cmd_ingest()
    elif args.status:
        cmd_status()
    else:
        parser.print_help()


if __name__ == "__main__":
    _start = time.time() if 'time' in dir() else 0
    main()
    try:
        import subprocess, time
        log_script = SCRIPTS / "log.py"
        if log_script.exists():
            subprocess.run(
                [sys.executable, str(log_script), "waa-agent", "PASSED",
                 str(round(time.time() - (_start or time.time()), 1))],
                capture_output=True, timeout=10,
            )
    except Exception:
        pass
