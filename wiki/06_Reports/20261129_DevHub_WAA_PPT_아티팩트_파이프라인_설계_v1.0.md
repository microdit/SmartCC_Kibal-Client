# DevHub WAA-PPT-아티팩트 파이프라인 설계

- 버전: v1.0
- 작성일: 2026-11-29

## 1. 흐름

1. **WAA**: 변경 분석 -> `slides.json`/md 초안 생성 -> `POST /api/events` (`event_type=waa-doc-generated`, `result=ok|skip|fail`)
2. **PPT Builder(독립 Docker)**: `slides.json` 입력 -> python-pptx로 `.pptx` 생성 -> `docs/wiki/` 저장
3. **DevHub**: `POST /api/artifacts`로 산출물 등록, `/api/docs`로 열람/다운로드

## 2. slides.json 스키마(초안)

```json
{
  "title": "산출물 제목",
  "version": "v1.0",
  "date": "2026-11-29",
  "project_id": "smartcc-devhub",
  "slides": [
    {"type":"title","title":"...","subtitle":"..."},
    {"type":"bullets","title":"...","items":["..."]},
    {"type":"table","title":"...","columns":["A"],"rows":[["..."]]}
  ],
  "sources": [{"path":"wiki/...","commit":"..."}]
}
```

## 3. 이벤트/아티팩트 규칙

- 이벤트: `waa-run`, `waa-doc-generated`, `ppt-build`, `artifact-registered`
- idempotency: `project_id + commit_hash + doc_type + version`
- 상태: `draft` -> `review` -> `approved`
- 비밀값 payload 금지

## 4. NAS 성능 최적화

- PPT 빌드는 DevHub 서비스 컨테이너와 분리된 별도 Docker 실행
- WAA/Qdrant/Ollama는 off-peak 스케줄, 저우선순위(`nice/ionice`), 배치 제한
- 임베딩은 변경 파일만 증분 처리(`scripts/wiki_ingest.py`)
