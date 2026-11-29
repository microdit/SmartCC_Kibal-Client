#!/usr/bin/env python3
"""Lightweight local Wiki Vector DB / RAG CLI.

No external dependencies required (stdlib only). Default embedding is a
deterministic hashed bag-of-words vector so indexing/search works offline.
Optional backends can be added later (sentence-transformers, OpenAI, etc.).

Usage:
  python3 scripts/wiki_rag.py index --root wiki --db .rag/wiki.sqlite3
  python3 scripts/wiki_rag.py search --db .rag/wiki.sqlite3 --query "client log 401" --top-k 5
  python3 scripts/wiki_rag.py status --db .rag/wiki.sqlite3
"""
from __future__ import annotations

import argparse
import hashlib
import json
import math
import os
import re
import sqlite3
from dataclasses import dataclass
from pathlib import Path
from typing import Iterable, List, Sequence, Tuple

DEFAULT_DIM = 384
CHUNK_CHARS = 1200
CHUNK_OVERLAP = 200


@dataclass
class Chunk:
    path: str
    heading: str
    chunk_index: int
    text: str
    sha1: str


class HashingEmbedder:
    name = "hashing-bow-v1"

    def __init__(self, dim: int = DEFAULT_DIM):
        self.dim = dim

    def embed(self, text: str) -> List[float]:
        vec = [0.0] * self.dim
        tokens = re.findall(r"[A-Za-z0-9_가-힣]+", text.lower())
        if not tokens:
            return vec
        for t in tokens:
            h = int(hashlib.sha1(t.encode("utf-8")).hexdigest(), 16)
            idx = h % self.dim
            sign = 1.0 if (h >> 1) & 1 else -1.0
            vec[idx] += sign
        # add lightweight bigrams for phrase signal
        for a, b in zip(tokens, tokens[1:]):
            t = a + "_" + b
            h = int(hashlib.sha1(t.encode("utf-8")).hexdigest(), 16)
            idx = h % self.dim
            sign = 1.0 if (h >> 1) & 1 else -1.0
            vec[idx] += 0.5 * sign
        norm = math.sqrt(sum(v * v for v in vec)) or 1.0
        return [v / norm for v in vec]


def cosine(a: Sequence[float], b: Sequence[float]) -> float:
    return sum(x * y for x, y in zip(a, b))


def chunk_markdown(path: Path, root: Path) -> List[Chunk]:
    text = path.read_text(encoding="utf-8", errors="ignore")
    rel = str(path.relative_to(root))
    lines = text.splitlines()
    blocks: List[Tuple[str, List[str]]] = []
    heading = rel
    buf: List[str] = []
    for line in lines:
        m = re.match(r"^(#{1,6})\s+(.*)$", line)
        if m:
            if buf:
                blocks.append((heading, buf))
                buf = []
            heading = m.group(2).strip() or heading
            continue
        buf.append(line)
    if buf:
        blocks.append((heading, buf))

    chunks: List[Chunk] = []
    idx = 0
    for hd, blines in blocks:
        block_text = "\n".join(blines).strip()
        if not block_text:
            continue
        # split large blocks with overlap
        start = 0
        while start < len(block_text):
            piece = block_text[start:start + CHUNK_CHARS].strip()
            if piece:
                sha1 = hashlib.sha1(f"{rel}|{hd}|{idx}|{piece}".encode("utf-8")).hexdigest()
                chunks.append(Chunk(rel, hd, idx, piece, sha1))
                idx += 1
            if start + CHUNK_CHARS >= len(block_text):
                break
            start += max(1, CHUNK_CHARS - CHUNK_OVERLAP)
    if not chunks:
        piece = text.strip()[:CHUNK_CHARS]
        if piece:
            sha1 = hashlib.sha1(f"{rel}|{heading}|0|{piece}".encode("utf-8")).hexdigest()
            chunks.append(Chunk(rel, heading, 0, piece, sha1))
    return chunks


def connect(db: Path) -> sqlite3.Connection:
    db.parent.mkdir(parents=True, exist_ok=True)
    conn = sqlite3.connect(str(db))
    conn.execute("PRAGMA journal_mode=WAL")
    conn.execute(
        """
        CREATE TABLE IF NOT EXISTS chunks (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          root TEXT NOT NULL DEFAULT '',
          path TEXT NOT NULL,
          heading TEXT NOT NULL,
          chunk_index INTEGER NOT NULL,
          text TEXT NOT NULL,
          sha1 TEXT NOT NULL UNIQUE,
          embedding TEXT NOT NULL,
          dim INTEGER NOT NULL,
          backend TEXT NOT NULL,
          updated_at TEXT NOT NULL DEFAULT (datetime('now'))
        )
        """
    )
    conn.execute("CREATE INDEX IF NOT EXISTS idx_chunks_path ON chunks(path)")
    conn.execute(
        """
        CREATE TABLE IF NOT EXISTS meta (
          key TEXT PRIMARY KEY,
          value TEXT NOT NULL
        )
        """
    )
    return conn


def iter_files(root: Path) -> Iterable[Path]:
    exts = {".md", ".markdown", ".txt"}
    for p in sorted(root.rglob("*")):
        if not p.is_file():
            continue
        if p.suffix.lower() not in exts:
            continue
        # skip noisy/huge dirs
        parts = set(p.parts)
        if ".git" in parts or ".rag" in parts or "node_modules" in parts:
            continue
        yield p


def cmd_index(args: argparse.Namespace) -> int:
    root = Path(args.root).resolve()
    db = Path(args.db).resolve()
    if not root.exists():
        raise SystemExit(f"root not found: {root}")
    embedder = HashingEmbedder(dim=args.dim)
    conn = connect(db)
    seen = set()
    files = list(iter_files(root))
    inserted = updated = skipped = 0
    for fp in files:
        for ch in chunk_markdown(fp, root):
            seen.add(ch.sha1)
            vec = embedder.embed(ch.heading + "\n" + ch.text)
            row = conn.execute("SELECT id FROM chunks WHERE sha1=?", (ch.sha1,)).fetchone()
            payload = (str(root), ch.path, ch.heading, ch.chunk_index, ch.text, ch.sha1, json.dumps(vec), len(vec), embedder.name)
            if row:
                conn.execute(
                    "UPDATE chunks SET root=?,path=?,heading=?,chunk_index=?,text=?,embedding=?,dim=?,backend=?,updated_at=datetime('now') WHERE sha1=?",
                    (str(root), ch.path, ch.heading, ch.chunk_index, ch.text, json.dumps(vec), len(vec), embedder.name, ch.sha1),
                )
                updated += 1
            else:
                conn.execute(
                    "INSERT INTO chunks(root,path,heading,chunk_index,text,sha1,embedding,dim,backend) VALUES(?,?,?,?,?,?,?,?,?)",
                    payload,
                )
                inserted += 1
    # remove stale chunks for this root only
    scanned_paths = {str(fp.relative_to(root)) for fp in files}
    stale_rows = conn.execute("SELECT id, sha1, path, root FROM chunks WHERE root=?", (str(root),)).fetchall()
    stale_ids = [r[0] for r in stale_rows if r[1] not in seen or r[2] not in scanned_paths]
    for sid in stale_ids:
        conn.execute("DELETE FROM chunks WHERE id=?", (sid,))
    deleted = len(stale_ids)
    conn.execute("REPLACE INTO meta(key,value) VALUES('root',?)", (str(root),))
    conn.execute("REPLACE INTO meta(key,value) VALUES('backend',?)", (embedder.name,))
    conn.execute("REPLACE INTO meta(key,value) VALUES('dim',?)", (str(embedder.dim),))
    conn.execute("REPLACE INTO meta(key,value) VALUES('files',?)", (str(len(files)),))
    conn.commit()
    total = conn.execute("SELECT COUNT(*) FROM chunks").fetchone()[0]
    conn.close()
    print(json.dumps({
        "ok": True,
        "db": str(db),
        "root": str(root),
        "backend": embedder.name,
        "dim": embedder.dim,
        "files": len(files),
        "inserted": inserted,
        "updated": updated,
        "deleted": deleted,
        "total_chunks": total,
    }, ensure_ascii=False, indent=2))
    return 0


def cmd_search(args: argparse.Namespace) -> int:
    db = Path(args.db).resolve()
    if not db.exists():
        raise SystemExit(f"db not found: {db}")
    conn = connect(db)
    row = conn.execute("SELECT value FROM meta WHERE key='backend'").fetchone()
    backend = row[0] if row else HashingEmbedder.name
    dim = int(conn.execute("SELECT value FROM meta WHERE key='dim'").fetchone()[0]) if conn.execute("SELECT value FROM meta WHERE key='dim'").fetchone() else DEFAULT_DIM
    # re-open for dim safely
    dim_row = conn.execute("SELECT value FROM meta WHERE key='dim'").fetchone()
    dim = int(dim_row[0]) if dim_row else DEFAULT_DIM
    embedder = HashingEmbedder(dim=dim)
    qvec = embedder.embed(args.query)
    rows = conn.execute("SELECT path,heading,chunk_index,text,embedding,backend FROM chunks").fetchall()
    scored = []
    for path, heading, chunk_index, text, emb_json, b in rows:
        vec = json.loads(emb_json)
        score = cosine(qvec, vec)
        scored.append((score, path, heading, chunk_index, text, b))
    scored.sort(key=lambda x: x[0], reverse=True)
    top = scored[: args.top_k]
    results = []
    for score, path, heading, chunk_index, text, b in top:
        snippet = re.sub(r"\s+", " ", text).strip()
        if len(snippet) > 240:
            snippet = snippet[:240] + "..."
        results.append({
            "score": round(float(score), 6),
            "path": path,
            "heading": heading,
            "chunk_index": chunk_index,
            "backend": b,
            "snippet": snippet,
        })
    print(json.dumps({"ok": True, "db": str(db), "query": args.query, "backend": backend, "results": results}, ensure_ascii=False, indent=2))
    conn.close()
    return 0


def cmd_status(args: argparse.Namespace) -> int:
    db = Path(args.db).resolve()
    if not db.exists():
        raise SystemExit(f"db not found: {db}")
    conn = connect(db)
    meta = dict(conn.execute("SELECT key,value FROM meta").fetchall())
    total = conn.execute("SELECT COUNT(*) FROM chunks").fetchone()[0]
    files = conn.execute("SELECT COUNT(DISTINCT path) FROM chunks").fetchone()[0]
    sample = conn.execute("SELECT path, heading, chunk_index FROM chunks ORDER BY updated_at DESC LIMIT 5").fetchall()
    conn.close()
    print(json.dumps({
        "ok": True,
        "db": str(db),
        "meta": meta,
        "total_chunks": total,
        "indexed_paths": files,
        "recent": [{"path": p, "heading": h, "chunk_index": i} for p, h, i in sample],
    }, ensure_ascii=False, indent=2))
    return 0


def main() -> int:
    p = argparse.ArgumentParser(description="Local Wiki Vector DB / RAG CLI")
    sub = p.add_subparsers(dest="cmd", required=True)

    pi = sub.add_parser("index", help="Index markdown/text files into SQLite vector DB")
    pi.add_argument("--root", required=True, help="Root directory to index")
    pi.add_argument("--db", required=True, help="SQLite DB path")
    pi.add_argument("--dim", type=int, default=DEFAULT_DIM)
    pi.set_defaults(func=cmd_index)

    ps = sub.add_parser("search", help="Semantic-ish vector search")
    ps.add_argument("--db", required=True)
    ps.add_argument("--query", required=True)
    ps.add_argument("--top-k", type=int, default=5)
    ps.set_defaults(func=cmd_search)

    pst = sub.add_parser("status", help="Show index status")
    pst.add_argument("--db", required=True)
    pst.set_defaults(func=cmd_status)

    args = p.parse_args()
    return args.func(args)


if __name__ == "__main__":
    raise SystemExit(main())
