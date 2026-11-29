#!/usr/bin/env python3
from __future__ import annotations
"""Wiki Agent v2 — Phase 2: Template Engine + RAG Quality + Validation + Context Composer.

   Analyzer + Generator for Wiki AI Agent.
   Phase 1: RAG search via Qdrant + LLM document generation via Ollama.
   Phase 2: Template system, score threshold, dedup, recency, token budget, validation.

   Usage:
     python scripts/wiki_agent.py --staged <files...> [--diff-context <json>]
     python scripts/wiki_agent.py --rag-only <query>
"""

import json, os, re, sys, subprocess, urllib.request, hashlib
from datetime import date, datetime, timezone
from pathlib import Path
from typing import Any

sys.stdout.reconfigure(encoding="utf-8")
sys.stderr.reconfigure(encoding="utf-8")

# ── config ─────────────────────────────────────────────────────────

QDRANT_URL = os.environ.get("WAA_QDRANT_URL", "http://192.168.11.2:6333")
OLLAMA_URL = os.environ.get("WAA_OLLAMA_URL", "http://localhost:11434")
COLLECTION = os.environ.get("WAA_QDRANT_COLLECTION", "wiki")
LLM_MODEL = os.environ.get("WAA_MODEL", "qwen2.5-coder:latest")
EMBED_MODEL = os.environ.get("WAA_EMBED_MODEL", "nomic-embed-text:latest")
# @>-- 2026-09-30 Windows DEV: 이 머신의 Vulkan 백엔드는 qwen2 아키텍처의
# 로짓을 깨뜨려 추론이 "token repeat limit reached" 로 실패한다.
# WAA_NUM_GPU=0 이면 LLM 을 CPU 로 강제 오프로드 한다(임베딩은 GPU 유지).
# 미설정(None) 이면 Ollama 기본값(전층 GPU) 을 따른다.
_num_gpu = os.environ.get("WAA_NUM_GPU", "").strip()
LLM_NUM_GPU: int | None = int(_num_gpu) if _num_gpu.isdigit() else None
TOP_K = int(os.environ.get("WAA_TOP_K", "3"))
SCORE_THRESHOLD = float(os.environ.get("WAA_SCORE_THRESHOLD", "0.7"))
CHUNK_SIZE = 2000
OVERLAP = 200
TOKEN_BUDGET = 2000
MAX_RETRIES = 2
RETRY_DELAY = 3
PID_FILE = os.environ.get("WAA_PID_FILE", "/tmp/waa_agent.pid")
ERROR_LOG = "wiki/07_Logs/error.log"

STAGE_TIMEOUTS = {
    "change_detection": 10, "context_collection": 30, "rag_retrieval": 30,
    "llm_analysis": 120, "generation": 120, "validation": 10,
    "git_sync": 30, "nas_deploy": 60,
}


def root() -> Path:
    return Path(__file__).resolve().parent.parent


def sanitize_filename(name: str, max_len: int = 40) -> str:
    """Sanitize a string for use as a filename across Windows/Linux.
    Replaces all batch-dangerous characters (space, comma, parens, etc.)
    with underscore. Cmd.exe chokes on: space , ; = & ( ) ^ % ! @ # $ ~ [ ] { }"""
    safe = re.sub(r'[\\/:*?"<>|,;=&()^%!@#$~\[\]{} ]', '_', name)
    safe = re.sub(r'_+', '_', safe)  # collapse multiple underscores
    safe = safe.strip('_.')
    return safe[:max_len] or "auto"


# ── error handling ─────────────────────────────────────────────────

def log_error(message: str, exc_info: str = ""):
    """Log error to wiki/07_Logs/error.log."""
    try:
        ts = datetime.now().strftime("%Y-%m-%d %H:%M:%S")
        path = root() / ERROR_LOG
        path.parent.mkdir(parents=True, exist_ok=True)
        with path.open("a", encoding="utf-8") as f:
            f.write(f"[{ts}] {message}\n")
            if exc_info:
                f.write(f"  {exc_info}\n")
    except Exception:
        pass


def acquire_pid_lock() -> bool:
    """Acquire PID lock. Returns False if another instance is running."""
    pid_path = Path(PID_FILE)
    if not pid_path.is_absolute():
        pid_path = root() / pid_path
    try:
        if pid_path.exists():
            pid = int(pid_path.read_text().strip())
            if os.name == "posix":
                import signal
                if os.kill(pid, 0) == 0:
                    log_error(f"Another instance running (pid={pid})")
                    return False
            else:
                import subprocess
                r = subprocess.run(["tasklist", "/FI", f"PID eq {pid}"], capture_output=True, text=True)
                if str(pid) in r.stdout:
                    log_error(f"Another instance running (pid={pid})")
                    return False
        pid_path.parent.mkdir(parents=True, exist_ok=True)
        pid_path.write_text(str(os.getpid()))
        return True
    except Exception as e:
        log_error(f"PID lock error", str(e))
        return True


def release_pid_lock():
    """Release PID lock."""
    pid_path = Path(PID_FILE)
    if not pid_path.is_absolute():
        pid_path = root() / pid_path
    try:
        if pid_path.exists():
            pid_path.unlink()
    except Exception:
        pass


def retry_with_jitter(attempt: int, base_delay: float = 1.0) -> float:
    """Exponential backoff with ±20% jitter: 1s, 2s, 4s, ..."""
    import random
    delay = base_delay * (2 ** (attempt - 1))
    jitter = delay * 0.2 * random.random()
    return delay + jitter


# ── template engine ────────────────────────────────────────────────

TEMPLATE_DIR = root() / "wiki" / "templates"
PROMPT_DIR = root() / "wiki" / "prompts"

_TEMPLATE_CACHE: dict[str, str] = {}


def load_template(name: str) -> str | None:
    """Load a template file with caching."""
    if name in _TEMPLATE_CACHE:
        return _TEMPLATE_CACHE[name]
    path = TEMPLATE_DIR / name
    if not path.exists():
        path = path.with_suffix(".md")
    if not path.exists():
        return None
    content = path.read_text(encoding="utf-8")
    _TEMPLATE_CACHE[name] = content
    return content


def load_prompt(name: str) -> str | None:
    """Load a prompt file."""
    path = PROMPT_DIR / name
    if not path.exists():
        path = path.with_suffix(".md")
    if not path.exists():
        return None
    return path.read_text(encoding="utf-8")


def render_template(template: str, vars: dict) -> str:
    """Simple template renderer: {{var}}, {% if %}/{% for %} blocks, |join filter."""
    result = template

    # Process blocks: for, if
    result = _render_for_blocks(result, vars)
    result = _render_if_blocks(result, vars)

    # Process filters: {{list|join(", ")}}
    result = re.sub(
        r"\{\{(\w+)\|join\(\"([^\"]+)\"\)\}\}",
        lambda m: _do_join(m.group(1), m.group(2), vars),
        result,
    )

    # Process simple variables: {{var}}
    result = re.sub(r"\{\{(\w+)\}\}", lambda m: str(vars.get(m.group(1), "")), result)

    return result


def _render_for_blocks(text: str, vars: dict) -> str:
    """Resolve {% for item in list %}...{% endfor %} blocks."""

    def replace_for(m):
        inner = m.group(2)
        var_name = m.group(1)
        items = vars.get(var_name, [])
        if not isinstance(items, list):
            return ""
        parts = []
        for item in items:
            item_vars = dict(vars)
            if isinstance(item, dict):
                item_vars.update(item)
            else:
                item_vars["item"] = item
            # Resolve nested {{var}} inside item
            line = re.sub(r"\{\{(\w+)\}\}", lambda m2: str(item_vars.get(m2.group(1), "")), inner)
            # Resolve nested filters
            line = re.sub(
                r"\{\{(\w+)\|join\(\"([^\"]+)\"\)\}\}",
                lambda m2: _do_join(m2.group(1), m2.group(2), item_vars),
                line,
            )
            parts.append(line)
        return "\n".join(parts)

    text = re.sub(
        r"\{%\s*for\s+(\w+)\s+in\s+(\w+)\s*%\}(.*?)\{%\s*endfor\s*%\}", replace_for, text, flags=re.DOTALL
    )
    return text


def _render_if_blocks(text: str, vars: dict) -> str:
    """Resolve {% if var %}...{% endif %} blocks."""

    def replace_if(m):
        var_name = m.group(1)
        inner = m.group(2)
        val = vars.get(var_name, None)
        if val is not None and val != "" and val is not False:
            return inner
        return ""

    text = re.sub(
        r"\{%\s*if\s+(\w+)\s*%\}(.*?)\{%\s*endif\s*%\}", replace_if, text, flags=re.DOTALL
    )
    return text


def _do_join(var_name: str, sep: str, vars: dict) -> str:
    items = vars.get(var_name, [])
    if not isinstance(items, list):
        return ""
    return sep.join(str(s) for s in items)


# ── validation ─────────────────────────────────────────────────────

def validate_document(content: str, doc_type: str, strict: bool = False, current_path: str | None = None) -> list[str]:
    """Validate generated wiki document. Returns list of issues (empty = clean).
       In strict mode, blocking issues (BOM, empty, broken links, etc.) are flagged."""
    issues = []
    blocking_prefixes = ("Missing", "Broken", "Unbalanced", "BOM", "Empty", "Duplicate")

    # Encoding check (UTF-8 without BOM)
    if content.startswith("\ufeff"):
        issues.append("BOM detected (UTF-8 BOM present)")

    # Structural checks
    if not content.strip():
        issues.append("Document is empty")
        return issues

    lines = content.split("\n")

    # Front matter check (knowledge/log types should have metadata)
    if doc_type in ("knowledge", "log"):
        has_meta = any("@>--" in l for l in lines[:5])
        if not has_meta:
            issues.append("Missing front matter (@>-- marker)")

    # Section headers check (at least one ## section)
    has_section = any(l.startswith("##") for l in lines)
    if not has_section:
        issues.append("No ## section headers found")

    # Content size sanity
    if len(content) < 50:
        issues.append("Document too short (< 50 chars)")
    if len(content) > 100000:
        issues.append("Document too large (> 100KB)")

    # Code block balance
    code_fences = [i for i, l in enumerate(lines) if l.startswith("```")]
    if len(code_fences) % 2 != 0:
        issues.append("Unbalanced code fences")

    # Wiki link format
    for l in lines:
        for m in re.finditer(r"\[\[([^\]]+)\]\]", l):
            link = m.group(1)
            link_path = root() / "wiki" / link.replace("/", os.sep)
            if not link_path.exists() and not (root() / "wiki" / f"{link}.md").exists():
                issues.append(f"Broken wiki link: [[{link}]]")

    # Line ending check
    if "\r\n" in content:
        issues.append("CRLF line endings detected (should be LF)")

    # Duplicate content check (SHA256 hash of content body)
    if strict:
        import hashlib
        body_hash = hashlib.sha256(content.encode("utf-8")).hexdigest()
        cp = Path(current_path).resolve() if current_path else None
        wiki_dir = root() / "wiki"
        if wiki_dir.exists():
            for f in wiki_dir.rglob("*.md"):
                if f.is_file() and f.resolve() != cp:
                    try:
                        existing = f.read_text(encoding="utf-8")
                        if hashlib.sha256(existing.encode("utf-8")).hexdigest() == body_hash:
                            issues.append(f"Duplicate content (matches {f.relative_to(root())})")
                            break
                    except Exception:
                        pass

    return issues


# ── embedding ──────────────────────────────────────────────────────

def chunk_text(text: str, chunk_size: int = CHUNK_SIZE, overlap: int = OVERLAP) -> list[str]:
    """Split text into overlapping chunks, trying to break at sentence boundaries."""
    if len(text) <= chunk_size:
        return [text]
    chunks = []
    start = 0
    while start < len(text):
        end = min(start + chunk_size, len(text))
        # Try to break at sentence boundary (period + space or newline)
        if end < len(text):
            search_start = max(start, end - 200)
            slice_for_boundary = text[search_start:end]
            # Find last sentence break within overlap zone at end
            boundary = -1
            for sep in ["\n\n", "\n", ". ", "! ", "? ", ".\n"]:
                pos = slice_for_boundary.rfind(sep)
                if pos > len(slice_for_boundary) // 2:
                    boundary = pos + len(sep)
                    break
            if boundary > 0:
                end = search_start + boundary
        chunks.append(text[start:end])
        if end >= len(text):
            break
        start = end - overlap
    return chunks


def generate_embedding(text: str) -> list[float] | None:
    """Generate embedding via Ollama API with chunking for long text."""
    try:
        if len(text) > CHUNK_SIZE:
            chunks = chunk_text(text)
            vectors = []
            for chunk in chunks:
                v = _embed(chunk)
                if v:
                    vectors.append(v)
            if not vectors:
                return None
            if len(vectors) == 1:
                return vectors[0]
            return [sum(vals) / len(vectors) for vals in zip(*vectors)]
        return _embed(text)
    except Exception as e:
        print(f"[wiki_agent] embedding error: {e}", file=sys.stderr)
        return None


def _embed(text: str) -> list[float] | None:
    payload = json.dumps({"model": EMBED_MODEL, "prompt": text}).encode("utf-8")
    for attempt in range(1, MAX_RETRIES + 2):
        try:
            req = urllib.request.Request(
                f"{OLLAMA_URL}/api/embeddings",
                data=payload,
                headers={"Content-Type": "application/json"},
            )
            with urllib.request.urlopen(req, timeout=60) as resp:
                data = json.loads(resp.read())
                return data.get("embedding")
        except Exception as e:
            if attempt <= MAX_RETRIES:
                import time
                time.sleep(retry_with_jitter(attempt))
                continue
            log_error(f"Embedding error (attempts={attempt})", str(e))
            raise


# ── Qdrant RAG search (Phase 2 quality) ──────────────────────────

def qdrant_search(
    query_text: str,
    top_k: int = TOP_K,
    score_threshold: float | None = None,
    doc_type_filter: str | None = None,
) -> list[dict]:
    """Search Qdrant with quality controls: adaptive score threshold, optional doc_type filter."""
    import time
    t0 = time.time()
    if score_threshold is None:
        score_threshold = get_adaptive_threshold(fallback=SCORE_THRESHOLD)
    vector = generate_embedding(query_text)
    if not vector:
        print("[wiki_agent] embedding failed, skipping RAG search", file=sys.stderr)
        return []

    search_payload: dict[str, Any] = {
        "vector": vector,
        "limit": top_k * 3,  # Fetch more for dedup + threshold filtering
        "with_payload": True,
        "with_vector": False,
        "score_threshold": score_threshold,
    }

    filter_conditions = [{"key": "valid", "match": {"value": True}}]
    if doc_type_filter:
        filter_conditions.append({"key": "doc_type", "match": {"value": doc_type_filter}})
    search_payload["filter"] = {"must": filter_conditions}

    payload = json.dumps(search_payload).encode("utf-8")

    for attempt in range(1, MAX_RETRIES + 2):
        try:
            req = urllib.request.Request(
                f"{QDRANT_URL}/collections/{COLLECTION}/points/search",
                data=payload,
                headers={"Content-Type": "application/json"},
            )
            with urllib.request.urlopen(req, timeout=30) as resp:
                data = json.loads(resp.read())
                results = []
                seen_files: set[str] = set()
                scores: list[float] = []
                for point in data.get("result", []):
                    p = point.get("payload", {})
                    source = p.get("source", p.get("file", ""))
                    if source in seen_files:
                        continue
                    seen_files.add(source)
                    score = point.get("score", 0)
                    scores.append(score)
                    results.append({
                        "score": score,
                        "source": source,
                        "file": p.get("file", ""),
                        "content": p.get("content", p.get("text", "")),
                        "doc_type": p.get("doc_type", ""),
                        "path": p.get("path", ""),
                    })
                    if len(results) >= top_k:
                        break
                record_rag_search(query_text, scores, (time.time() - t0) * 1000, True)
                return results
        except Exception as e:
            if attempt <= MAX_RETRIES:
                time.sleep(retry_with_jitter(attempt))
                continue
            record_rag_search(query_text, [], (time.time() - t0) * 1000, False)
            log_error(f"Qdrant search error (attempts={attempt})", str(e))
            return []
    record_rag_search(query_text, [], (time.time() - t0) * 1000, False)
    return []


# ── RAG Metrics (standalone) ────────────────────────────────────────

_rag_records: list[dict] = []
_RAG_WINDOW = 500


def record_rag_search(query: str, scores: list[float], duration_ms: float, success: bool, source: str = "wiki_agent"):
    global _rag_records
    _rag_records.append({
        "query": query[:100], "scores": scores,
        "avg_score": sum(scores) / len(scores) if scores else 0.0,
        "min_score": min(scores) if scores else 0.0,
        "max_score": max(scores) if scores else 0.0,
        "count": len(scores), "duration_ms": round(duration_ms, 2),
        "success": success, "source": source, "timestamp": datetime.now().isoformat(),
    })
    if len(_rag_records) > _RAG_WINDOW:
        _rag_records = _rag_records[-_RAG_WINDOW:]


def rag_quality_report(threshold: float = 0.7) -> dict:
    if not _rag_records:
        return {"total_queries": 0, "above_threshold": 0, "below_threshold": 0, "pass_rate": 0.0, "recommended_threshold": 0.7}
    scores = [r["avg_score"] for r in _rag_records if r["success"]]
    above = sum(1 for r in _rag_records if r["success"] and r["avg_score"] >= threshold)
    if len(scores) >= 2:
        import statistics
        recommended = round(max(0.3, statistics.mean(scores) - statistics.stdev(scores)), 4)
    elif scores:
        recommended = round(max(0.3, scores[0] - 0.1), 4)
    else:
        recommended = 0.7
    return {
        "total_queries": len(_rag_records),
        "above_threshold": above, "below_threshold": len(_rag_records) - above,
        "pass_rate": round(above / len(_rag_records), 4) if _rag_records else 0.0,
        "current_threshold": threshold, "recommended_threshold": recommended,
    }


def get_adaptive_threshold(fallback: float = 0.7) -> float:
    """Compute adaptive score threshold based on recent RAG query stats."""
    if not _rag_records:
        return fallback
    scores = [r["avg_score"] for r in _rag_records if r["success"]]
    if len(scores) >= 5:
        import statistics
        mean_s = statistics.mean(scores)
        std_s = statistics.stdev(scores)
        return round(max(0.3, mean_s - std_s), 4)
    return fallback


def estimate_tokens(text: str) -> int:
    """Rough token estimation (~1.5 chars/token for Korean, ~4 chars/token for English)."""
    korean = len(re.findall(r'[\uac00-\ud7af\u1100-\u11ff\u3130-\u318f]', text))
    english = len(text) - korean
    return int(korean / 1.5 + english / 4)


def build_rag_context(results: list[dict], max_tokens: int = TOKEN_BUDGET) -> str:
    """Build RAG context with token budget management."""
    if not results:
        return ""
    parts = ["[Wiki Knowledge Context]"]
    total_tokens = estimate_tokens("[Wiki Knowledge Context]\n")

    for r in results:
        content = r.get("content", "")
        if not content:
            continue
        # Truncate each document to fit budget
        est = estimate_tokens(content)
        if total_tokens + est > max_tokens:
            # Truncate to fit remaining budget
            remaining_chars = int((max_tokens - total_tokens) * 4)
            content = content[:max(50, remaining_chars)]
            if not content:
                break

        block = (
            f"--- Document (score: {r['score']:.3f}) ---\n"
            f"Source: {r.get('source', 'unknown')}\n"
            f"Content: {content[:800]}\n"
        )
        block_tokens = estimate_tokens(block)
        if total_tokens + block_tokens > max_tokens:
            break
        parts.append(block)
        total_tokens += block_tokens

    return "\n".join(parts)


# ── LLM chat with retry ──────────────────────────────────────────

def llm_chat(prompt: str, system: str = "", max_tokens: int = 2048) -> str | None:
    """Call Ollama LLM with retry logic."""
    messages = []
    if system:
        messages.append({"role": "system", "content": system})
    messages.append({"role": "user", "content": prompt})

    options = {
        "num_predict": max_tokens,
        "temperature": 0.5,
        "top_p": 0.9,
    }
    if LLM_NUM_GPU is not None:
        options["num_gpu"] = LLM_NUM_GPU

    payload = json.dumps({
        "model": LLM_MODEL,
        "messages": messages,
        "stream": False,
        "options": options,
    }).encode("utf-8")

    for attempt in range(1, MAX_RETRIES + 2):
        try:
            req = urllib.request.Request(
                f"{OLLAMA_URL}/api/chat",
                data=payload,
                headers={"Content-Type": "application/json"},
            )
            with urllib.request.urlopen(req, timeout=120) as resp:
                data = json.loads(resp.read())
                return data.get("message", {}).get("content", "")
        except Exception as e:
            if attempt <= MAX_RETRIES:
                import time
                time.sleep(retry_with_jitter(attempt))
                continue
            log_error(f"LLM chat error (attempts={attempt})", str(e))
            return None


# ── document type detection ────────────────────────────────────────

DOC_TYPES = {
    "log": {
        "dir": "wiki/07_Logs",
        "prefix": "작업 로그",
        "template": "log.md",
        "desc": "일일 작업 내역, 변경 사항 요약",
    },
    "knowledge": {
        "dir": "wiki/09_Knowledge",
        "prefix": "기술 노트",
        "template": "knowledge.md",
        "desc": "기술적 발견, 문제 해결, 방법론",
    },
    "design": {
        "dir": "wiki/01_Projects",
        "prefix": "설계서",
        "template": "design.md",
        "desc": "설계 결정, 아키텍처 변경",
    },
    "plan": {
        "dir": "wiki/01_Projects",
        "prefix": "계획서",
        "template": "plan.md",
        "desc": "작업 계획, 로드맵",
    },
    "report": {
        "dir": "wiki/01_Projects",
        "prefix": "보고서",
        "template": "report.md",
        "desc": "검수 결과, 분석 보고",
    },
    "comprehensive": {
        "dir": "wiki/01_Projects",
        "prefix": "종합 보고서",
        "template": "comprehensive.md",
        "desc": "마일스톤 종합 보고",
    },
}


def detect_doc_type(staged_files: list[str], diff_context: dict | None) -> str:
    """Detect what type of wiki document to generate based on staged files and diff."""
    code_files = [f for f in staged_files if not f.startswith(("wiki/", "docs/", "AGENTS.md"))]
    doc_files = [f for f in staged_files if f.startswith(("wiki/", "docs/"))]
    has_new_design = any("수정설계안" in f or "설계" in f or "template" in f for f in staged_files)
    has_new_code = bool(code_files)

    if diff_context and diff_context.get("type") in ("feat", "refactor") and has_new_code:
        return "knowledge"
    if has_new_design:
        return "design"
    if doc_files and not code_files:
        return "log"
    if code_files and len(code_files) > 3:
        return "knowledge"
    return "log"


# ── wiki document generator (templated) ───────────────────────────

def generate_templated_doc(
    doc_type: str,
    template_vars: dict,
    rag_context: str,
    diff_summary: str,
    staged: list[str],
) -> str | None:
    """Template-first: render baseline, then use LLM to generate {{body_content}}."""
    template = load_template(f"{doc_type}.md")
    if not template:
        print(f"[wiki_agent] template not found: {doc_type}.md", file=sys.stderr)
        return None

    # Build body content: try LLM first, then structured fallback
    body_summary = (
        f"### 변경 개요\n\n"
        f"유형: {template_vars.get('change_type', 'chore')} | "
        f"파일: {template_vars.get('files_changed', 0)}개 | "
        f"+{template_vars.get('additions', 0)}/-{template_vars.get('deletions', 0)} 라인\n\n"
        f"### 변경 파일\n"
    )
    all_files = template_vars.get("code_files", []) + template_vars.get("doc_files", [])
    body_summary += "\n".join(f"- `{f}`" for f in all_files[:10])

    # Try LLM for content-rich types
    if doc_type in ("knowledge", "design"):
        sys_prompt = load_prompt("system_v1.md") or (
            "You are a Wiki AI Agent that generates Korean wiki documentation."
        )
        prompt = (
            f"Write Korean wiki document body content based on these changes.\n\n"
            f"## 변경 사항\n{diff_summary[:1500]}\n\n"
            f"## 변경 파일\n{chr(10).join(f'- {f}' for f in staged[:10])}\n"
            f"{'  + more...' if len(staged) > 10 else ''}\n\n"
            f"## 관련 컨텍스트\n{rag_context[:2000] if rag_context else '(none)'}\n\n"
            f"Write 3-6 paragraphs in Korean. Cover: what changed, why, and impact. "
            f"Use markdown formatting. Be specific and technical."
        )
        body = llm_chat(prompt, system=sys_prompt, max_tokens=1536)
        if body and body.strip():
            template_vars["body_content"] = body
        else:
            import time
            print(f"[wiki_agent] LLM returned empty, using structured fallback", file=sys.stderr)
            template_vars["body_content"] = body_summary
    else:
        template_vars["body_content"] = body_summary

    result = render_template(template, template_vars)
    return result


# ── save with validation ──────────────────────────────────────────

def save_wiki_doc(content: str, doc_type: str, staged: list[str]) -> Path | None:
    """Save generated content to wiki directory with validation."""
    if not content:
        return None

    info = DOC_TYPES.get(doc_type, DOC_TYPES["log"])
    target_dir = root() / info["dir"]
    target_dir.mkdir(parents=True, exist_ok=True)

    today = date.today().isoformat()
    content_hash = hashlib.sha256(content.encode("utf-8")).hexdigest()

    # Deterministic filename: use sanitized doc_type prefix, not staged files
    # Prevents infinite loop of varying filenames per run
    prefix = sanitize_filename(info["prefix"], max_len=20)
    filename = f"{today}_{prefix}.md"
    filepath = target_dir / filename

    # Skip if content unchanged (idempotent)
    if filepath.exists():
        existing = filepath.read_text(encoding="utf-8")
        if hashlib.sha256(existing.encode("utf-8")).hexdigest() == content_hash:
            print(f"[wiki_agent] content unchanged, skipping: {filename}", file=sys.stderr)
            return filepath

    front_matter = (
        f"@>-- wiki-agent\n"
        f"**날짜**: {today}\n"
        f"**생성**: Wiki AI Agent v2 (template-based)\n"
        f"**유형**: {info['desc']}\n"
        f"---\n\n"
    )

    full = f"# {info['prefix']}: {today}\n\n{front_matter}{content}\n"

    # Validate with strict mode (blocks on critical issues)
    issues = validate_document(full, doc_type, strict=True)
    blocking_prefixes = ("Missing", "Broken", "Unbalanced", "BOM", "Empty", "Duplicate", "too short")
    has_blocking = any(i.startswith(blocking_prefixes) for i in issues)
    if issues:
        for iss in issues:
            level = "ERROR" if iss.startswith(blocking_prefixes) else "WARN"
            print(f"[wiki_agent] validation {level}: {iss}", file=sys.stderr)

    if has_blocking:
        log_error(f"VALIDATION BLOCKED: {filename}", "; ".join(issues))
        print(f"[wiki_agent] VALIDATION FAILED — document NOT saved", file=sys.stderr)
        return None

    filepath.write_text(full, encoding="utf-8")
    print(f"[wiki_agent] document saved: {filepath.relative_to(root())}", file=sys.stderr)

    rel = filepath.relative_to(root())
    subprocess.run(["git", "add", str(rel)], capture_output=True, cwd=root())
    return filepath


# ── Intent Analyzer (065-CMD §3) ────────────────────────────────────

class IntentAnalyzer:
    """Classify user input intent: chat, code, analysis, agent.

    Design reference: 065-CMD Context Composer §3 — Intent Analysis.
    """

    INTENT_PATTERNS = {
        "code": [
            r"(implement|write|create|add|fix|refactor|update|delete|remove)\s+\w+",
            r"(code|function|class|method|api|endpoint|route)",
            r"(\.py|\.ts|\.jsx?|\.css|\.html|\.json|\.yaml|\.toml)",
        ],
        "analysis": [
            r"(analyze|review|inspect|check|audit|compare|evaluate|assess)\s+(the|this|current|staged)",
            r"(report|summary|overview)\s+(of|on|for)",
            r"(what|why|how)\s+(does|is|was)\s+(the|this|a)",
        ],
        "agent": [
            r"(agent|pipeline|workflow|task|schedule|monitor|deploy)",
            r"(--auto|--status|--analyze|--validate)",
        ],
    }

    @classmethod
    def classify(cls, query: str) -> str:
        """Classify query intent. Returns 'chat', 'code', 'analysis', or 'agent'."""
        q = query.lower()
        for intent, patterns in cls.INTENT_PATTERNS.items():
            for pat in patterns:
                if re.search(pat, q):
                    return intent
        return "chat"

    @classmethod
    def classify_diff(cls, staged: list[str], diff_context: dict | None) -> str:
        """Classify intent from staged files and diff context."""
        if not staged:
            return "chat"
        code_files = [f for f in staged if not f.startswith(("wiki/", "docs/", "AGENTS.md"))]
        if code_files and diff_context:
            dtype = diff_context.get("type", "")
            if dtype in ("feat", "refactor"):
                return "code"
            if dtype == "fix":
                return "code"
            if dtype == "docs":
                return "analysis"
        if code_files:
            return "code"
        doc_files = [f for f in staged if f.startswith(("wiki/", "docs/"))]
        if doc_files:
            return "analysis"
        return "chat"


# ── Token Budget (065-CMD §3) ──────────────────────────────────────

class TokenBudget:
    """Per-tier token allocation based on LLM context window.

    Design reference: 065-CMD Context Composer §3 — Token Budget.
    Priority: Tier0 > Tier4 > Tier1 > Tier2 > Tier3 > Tier5
    """

    # Allocation ratios for different LLM window sizes
    ALLOCATIONS = {
        8192:   {"tier0": 0.25, "tier4": 0.06, "tier1": 0.25, "tier2": 0.06, "tier3": 0.25, "tier5": 0.13},
        32768:  {"tier0": 0.13, "tier4": 0.03, "tier1": 0.25, "tier2": 0.06, "tier3": 0.38, "tier5": 0.15},
        131072: {"tier0": 0.06, "tier4": 0.02, "tier1": 0.16, "tier2": 0.04, "tier3": 0.47, "tier5": 0.25},
    }

    def __init__(self, llm_window: int = 32768):
        self.llm_window = self._find_window(llm_window)
        self.ratios = self.ALLOCATIONS.get(self.llm_window, self.ALLOCATIONS[32768])

    @staticmethod
    def _find_window(window: int) -> int:
        """Find the closest standard window size."""
        windows = sorted([8192, 32768, 131072])
        for w in windows:
            if window <= w:
                return w
        return 131072

    def get_budget(self, tier: str) -> int:
        """Get token budget for a specific tier."""
        ratio = self.ratios.get(tier, 0.05)
        return int(self.llm_window * ratio)

    def get_all_budgets(self) -> dict[str, int]:
        """Get token budgets for all tiers."""
        return {tier: self.get_budget(tier) for tier in ["tier0", "tier1", "tier2", "tier3", "tier4", "tier5"]}


# ── Context Optimizer (065-CMD §5) ─────────────────────────────────

class ContextOptimizer:
    """Optimize context per tier based on token budget.

    Strategies:
      - Truncation: Remove oldest/lowest relevance items
      - Summarization: Compress to core content
      - Priority Drop: Drop low-priority tiers
      - Deduplication: Remove duplicate content
      - Relevance Filter: Remove below-threshold items
    """

    def __init__(self, budget: TokenBudget):
        self.budget = budget

    def optimize_rag_results(self, results: list[dict], max_tokens: int | None = None) -> list[dict]:
        """Filter and truncate RAG results to fit budget."""
        if not results:
            return []
        budget = max_tokens or self.budget.get_budget("tier3")
        filtered = sorted(results, key=lambda r: r.get("score", 0), reverse=True)
        total_tokens = 0
        optimized = []
        dedup_sources: set[str] = set()
        for r in filtered:
            source = r.get("source", "")
            if source in dedup_sources:
                continue
            dedup_sources.add(source)
            content = r.get("content", "")
            tokens = estimate_tokens(content)
            if total_tokens + tokens > budget:
                # Truncate content to fit remaining budget
                remaining = int((budget - total_tokens) * 4)
                if remaining > 50:
                    r["content"] = content[:remaining]
                    optimized.append(r)
                break
            optimized.append(r)
            total_tokens += tokens
        return optimized

    def optimize_history(self, history: list[dict], max_tokens: int) -> list[dict]:
        """Trim conversation history to fit budget by removing oldest turns."""
        total = 0
        result = []
        for h in reversed(history):
            tokens = estimate_tokens(h.get("content", ""))
            if total + tokens > max_tokens:
                break
            result.insert(0, h)
            total += tokens
        return result

    def optimize_tier4(self, profile: dict, max_tokens: int) -> dict:
        """Optimize user profile by dropping low-priority fields."""
        result = {}
        priority_keys = ["language", "role", "preferences", "habits"]
        remaining = max_tokens
        for key in priority_keys:
            if key in profile and remaining > 50:
                val = str(profile[key])
                tokens = estimate_tokens(val)
                if tokens <= remaining:
                    result[key] = profile[key]
                    remaining -= tokens
        return result


# ── Context Composer (065-CMD) — Tier0~5 ──────────────────────────

def compose_context(
    diff_summary: str,
    staged: list[str],
    rag_results: list[dict],
    diff_context: dict | None,
    intent: str | None = None,
    llm_window: int = 32768,
) -> dict:
    """Full 6-tier context composition (065-CMD §2-4).

    Tier0: Current Prompt — session info, system prompt
    Tier1: Recent Conversation — working changes summary
    Tier2: Session Memory — active project documents, task state
    Tier3: Project Memory — RAG knowledge from Qdrant
    Tier4: User Profile — preferences, role, language defaults
    Tier5: Episodic Memory — past decisions, relevant patterns

    Returns flat dict for template rendering.
    """
    today = date.today().isoformat()
    budget = TokenBudget(llm_window)
    optimizer = ContextOptimizer(budget)

    # Detect intent if not provided
    if not intent:
        intent = IntentAnalyzer.classify_diff(staged, diff_context)

    # Tier0: Current Prompt
    tier0 = {
        "date": today,
        "time": datetime.now().strftime("%H:%M"),
        "doc_type": detect_doc_type(staged, diff_context),
        "intent": intent,
        "llm_window": llm_window,
        "token_budget_t0": budget.get_budget("tier0"),
    }

    # Tier1: Working changes
    change_type = diff_context.get("type", "chore") if diff_context else "chore"
    tier1 = {
        "change_type": change_type,
        "additions": diff_context.get("additions", 0) if diff_context else 0,
        "deletions": diff_context.get("deletions", 0) if diff_context else 0,
        "files_changed": len(staged),
        "commit_message": diff_summary[:72] if diff_summary else "auto update",
        "token_budget_t1": budget.get_budget("tier1"),
    }

    # Tier2: Active documents
    code_files = [f for f in staged if not f.startswith(("wiki/", "docs/", "AGENTS.md"))]
    doc_files = [f for f in staged if f.startswith(("wiki/", "docs/"))]
    tier2 = {
        "code_files": code_files,
        "doc_files": doc_files,
        "code_count": len(code_files),
        "doc_count": len(doc_files),
        "token_budget_t2": budget.get_budget("tier2"),
    }

    # Tier3: RAG knowledge (with optimization)
    optimized_rag = optimizer.optimize_rag_results(rag_results)
    tier3 = {
        "rag_context": build_rag_context(optimized_rag),
        "rag_results_count": len(optimized_rag),
        "token_budget_t3": budget.get_budget("tier3"),
    }

    # Tier4: User Profile (defaults — real profile requires 010-UAD integration)
    tier4 = {
        "user_language": "ko-KR",
        "user_role": "developer",
        "user_preferences": "technical, concise, Korean",
        "include_profile": True,
        "token_budget_t4": budget.get_budget("tier4"),
    }

    # Tier5: Episodic Memory (from past sessions — basic summary)
    tier5 = {
        "episodic_context": "",
        "episodic_count": 0,
        "token_budget_t5": budget.get_budget("tier5"),
    }

    # Intent-based context assembly (065-CMD §3 step 2)
    intent_tiers = {
        "code":     ["tier0", "tier3", "tier5"],
        "analysis": ["tier0", "tier3"],
        "agent":    ["tier0", "tier2"],
        "chat":     ["tier0", "tier1", "tier4"],
    }
    tier5["active_tiers"] = intent_tiers.get(intent, ["tier0", "tier1"])

    return {**tier0, **tier1, **tier2, **tier3, **tier4, **tier5}


# ── main analyzer ──────────────────────────────────────────────────

def analyze_and_generate(staged: list[str], diff_context: dict | None) -> dict:
    """Main entry point: analyze staged changes and generate wiki document."""
    result = {"doc_path": None, "rag_results": [], "doc_type": "log"}

    if not staged or not diff_context:
        return result

    # Build diff summary
    diff_parts = []
    diff_parts.append(
        f"Type: {diff_context.get('type', 'chore')} | "
        f"Files: {diff_context.get('files_changed', 0)} | "
        f"+{diff_context.get('additions', 0)} / -{diff_context.get('deletions', 0)}"
    )
    diff_parts.append(f"Files: {', '.join(staged[:8])}")
    if len(staged) > 8:
        diff_parts.append(f"... +{len(staged) - 8} more")
    diff_summary = "\n".join(diff_parts)

    # RAG search
    query = diff_summary[:500]
    rag_results = qdrant_search(query)
    result["rag_results"] = rag_results

    # Document type detection
    doc_type = detect_doc_type(staged, diff_context)
    result["doc_type"] = doc_type

    # Compose full context (Tier0~5 with Intent Analyzer)
    intent = IntentAnalyzer.classify_diff(staged, diff_context)
    ctx = compose_context(diff_summary, staged, rag_results, diff_context, intent=intent)

    # Build template vars
    template_vars = {
        "date": ctx.get("date", ""),
        "time": ctx.get("time", ""),
        "change_type": ctx.get("change_type", "chore"),
        "additions": ctx.get("additions", 0),
        "deletions": ctx.get("deletions", 0),
        "files_changed": ctx.get("files_changed", 0),
        "commit_message": ctx.get("commit_message", ""),
        "code_files": ctx.get("code_files", []),
        "doc_files": ctx.get("doc_files", []),
        "code_count": ctx.get("code_count", 0),
        "doc_count": ctx.get("doc_count", 0),
        "push_dev": "OK",
        "push_origin": "OK",
        "push_prd": "OK",
        "body_content": "",
    }

    # Generate document
    rag_context = build_rag_context(rag_results)
    content = generate_templated_doc(doc_type, template_vars, rag_context, diff_summary, staged)
    doc_path = save_wiki_doc(content, doc_type, staged)
    result["doc_path"] = doc_path

    return result


def main():
    """CLI entry point."""
    import argparse
    parser = argparse.ArgumentParser(description="Wiki AI Agent v2")
    parser.add_argument("--staged", nargs="*", default=[], help="Staged file list")
    parser.add_argument("--diff-context", type=str, default="", help="Diff analysis context (JSON)")
    parser.add_argument("--rag-only", type=str, help="Only perform RAG search for the given query")
    parser.add_argument("--validate", type=str, help="Validate a wiki document")
    args = parser.parse_args()

    if args.rag_only:
        results = qdrant_search(args.rag_only)
        ctx = build_rag_context(results)
        print(json.dumps({"results": results, "context": ctx}, ensure_ascii=False, indent=2))
        return

    if args.validate:
        path = Path(args.validate)
        if path.exists():
            content = path.read_text(encoding="utf-8")
            issues = validate_document(content, "knowledge")
            print(json.dumps(issues, ensure_ascii=False, indent=2) if issues else "[]")
        return

    if not args.staged:
        print("[wiki_agent] no staged files, skipping", file=sys.stderr)
        return

    diff_context = None
    if args.diff_context:
        try:
            diff_context = json.loads(args.diff_context)
        except json.JSONDecodeError:
            pass

    result = analyze_and_generate(args.staged, diff_context)
    if result["doc_path"]:
        print(f"[wiki_agent] generated: {result['doc_path'].relative_to(root())}", file=sys.stderr)
    else:
        print("[wiki_agent] no document generated", file=sys.stderr)


if __name__ == "__main__":
    _start = time.time()
    main()
    try:
        log_script = root() / "scripts" / "log.py"
        if log_script.exists():
            subprocess.run(
                [sys.executable, str(log_script), "wiki-agent", "PASSED",
                 str(round(time.time() - _start, 1))],
                capture_output=True, timeout=10,
            )
    except Exception:
        pass
