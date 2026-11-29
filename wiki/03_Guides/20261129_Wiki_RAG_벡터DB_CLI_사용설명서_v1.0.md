# Wiki RAG 벡터DB CLI 사용설명서 v1.0

- 작성일: 2026-11-29
- 대상: `SmartCC_Kibal-Client` 저장소
- 스크립트: `scripts/wiki_rag.py`
- 기본 임베딩: **Ollama local LLM** (`nomic-embed-text`, `http://127.0.0.1:11434`)
- DB 기본 경로: `.rag/wiki.sqlite3` (gitignored)

## 1. 목적

`wiki/` 문서를 로컬 SQLite 벡터 DB로 색인하고, CLI로 검색/상태 확인을 수행하는 경량 RAG 파이프라인입니다. 외부 Python 패키지 없이 stdlib만으로 동작합니다.

## 2. 사전 요구사항

- Python 3.9+ (`python3`)
- Ollama 설치/실행: `ollama serve` (기본 `http://127.0.0.1:11434`)
- 임베딩 모델 pull: `ollama pull nomic-embed-text`
- 추가 pip 패키지 불필요(stdlib `urllib`로 Ollama API 호출)
- 색인 대상: 기본적으로 `.md`, `.markdown`, `.txt`
- 제외: `.git`, `.rag`, `node_modules`

환경변수(선택):
- `OLLAMA_HOST` (기본 `http://127.0.0.1:11434`)
- `OLLAMA_EMBED_MODEL` (기본 `nomic-embed-text`)
- `RAG_EMBED_BACKEND` (`ollama` 기본, `hashing` fallback)

## 3. 명령어

저장소 루트(`/Users/microdit/Downloads/dev/SmartCC_Kibal-Client-prd-clean` 또는 실제 클론 경로)에서 실행합니다.

### 3.1 색인 생성/갱신

```bash
python3 scripts/wiki_rag.py index --root wiki --db .rag/wiki.sqlite3 --backend ollama --ollama-model nomic-embed-text
```

Hashing fallback(오프라인/모델 없음):

```bash
python3 scripts/wiki_rag.py index --root wiki --db .rag/wiki.sqlite3 --backend hashing
```

출력 예시:

```json
{
  "ok": true,
  "db": ".../.rag/wiki.sqlite3",
  "root": ".../wiki",
  "backend": "ollama:nomic-embed-text",
  "dim": 768,
  "files": 203,
  "inserted": 2521,
  "updated": 0,
  "deleted": 0,
  "total_chunks": 2521
}
```

- 같은 DB에 같은 root를 다시 색인하면 변경분이 반영됩니다.
- root 내에서 삭제된 파일/청크는 해당 root 범위에서 stale 삭제됩니다.

### 3.2 검색

```bash
python3 scripts/wiki_rag.py search --db .rag/wiki.sqlite3 --query "PRD fixed config client-logs 401 Live_Log" --top-k 5
```

출력에는 `score`, `path`, `heading`, `chunk_index`, `snippet`가 포함됩니다.

### 3.3 상태 확인

```bash
python3 scripts/wiki_rag.py status --db .rag/wiki.sqlite3
```

DB 메타(root/backend/dim/files), 총 chunk 수, 최근 갱신 chunk 샘플을 출력합니다.

## 4. 권장 운영

- Wiki 문서 추가/수정 후: `index` 재실행.
- PRD/빌드/장애 보고서 작성 후: `index` 재실행 후 주요 키워드로 `search` 스모크 확인.
- `.rag/`는 로컬 캐시이므로 커밋하지 않습니다(`.gitignore`에 등록됨).

## 5. 임베딩/제한사항

- 기본 백엔드: `ollama` (`ollama:<model>`)
  - Ollama `/api/embed`(배치) 사용, 404 시 `/api/embeddings` fallback
  - cosine similarity 검색, DB meta에 backend/model/host/dim 저장
  - 검색 시 DB meta의 backend/model을 사용(동일 임베딩 공간 유지)
- Fallback 백엔드: `hashing-bow-v1`
  - 384차원 결정적 해시 bag-of-words + bigram
  - 오프라인/모델 없음 시 사용
- 제한:
  - Ollama 모델 품질/속도에 따라 검색 품질과 색인 시간이 달라짐.
  - 대형 wiki 전체 재색인은 모델 호출이 많으므로 배치 크기(`--batch-size`, 기본 32)와 모델 선택을 조정.
- 확장 시: `scripts/wiki_rag.py`에 추가 embedder 백엔드를 구현하고 `--backend` 옵션을 확장.

## 6. 문제 해결

| 증상 | 원인 | 조치 |
|---|---|---|
| `db not found` | 검색/상태 전에 색인 미생성 | `index` 먼저 실행 |
| 검색 결과가 오래됨 | 문서 변경 후 재색인 안 함 | `index` 재실행 |
| `Ollama 연결 실패` | ollama 미실행/호스트 오류 | `ollama serve`, `OLLAMA_HOST` 확인 |
| `model not found`/404 | 임베딩 모델 미설치 | `ollama pull nomic-embed-text` |
| 결과가 부정확 | 모델/청크 한계 | 쿼리 구체화, 재색인, 모델 변경 후 재색인 |
| DB가 커짐 | 누적 색인/대형 문서 | `.rag/wiki.sqlite3` 삭제 후 재색인 |

## 7. 벡터DB 색인 기록 절차

작업 보고서/위키 문서 작성 시 아래를 권장합니다.

1. 문서 저장 (`wiki/...md`)
2. `python3 scripts/wiki_rag.py index --root wiki --db .rag/wiki.sqlite3`
3. `python3 scripts/wiki_rag.py search --db .rag/wiki.sqlite3 --query "<핵심 키워드>" --top-k 3`
4. 작업 보고서에 "벡터DB 색인 기록" 섹션에 문서 경로/키워드/색인 결과를 남김
