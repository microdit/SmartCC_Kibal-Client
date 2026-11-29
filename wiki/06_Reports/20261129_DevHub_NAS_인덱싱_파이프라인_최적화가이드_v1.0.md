# DevHub NAS 인덱싱 파이프라인 최적화 가이드

- 버전: v1.0
- 작성일: 2026-11-29
- 대상: Synology NAS (apollolake, 4core, 8GB) PRD 운영

## 1. 원칙

- **증분 처리**: 파일 SHA-256 변경분만 재인덱싱
- **저우선순위**: `nice -n 15 ionice -c3`로 서비스 영향 최소화
- **배치 제한**: 작은 batch, sleep, max-files로 CPU/RAM 스파이크 방지
- **기본 경량**: NAS에서는 `hashing` 백엔드 기본, Ollama 임베딩은 off-peak/개발머신에서 선택
- **락/중복방지**: lockfile로 동시 실행 방지

## 2. DevHub 증분 인덱싱

```bash
cd /volume1/docker/smartcc-devhub
/usr/local/bin/docker exec -i smartcc-devhub python /app/scripts/wiki_ingest.py \
  --root /app/docs/wiki --db /data/wiki_rag.sqlite3 --backend hashing --batch-size 8 --sleep-ms 100 --max-files 50
```

NAS 호스트에서 직접(저우선순위):
```bash
cd /volume1/docker/smartcc-devhub
nice -n 15 ionice -c3 python3 scripts/wiki_ingest.py --root docs/wiki --db .devhub/wiki_rag.sqlite3 --backend hashing
```

## 3. Ollama 임베딩 운영

- NAS 8GB에서 Ollama 임베딩은 가능하지만 swap/CPU 경합 주의.
- 권장: 개발머신/별도 빌드머신에서 `--backend ollama`로 인덱싱 후 `wiki_rag.sqlite3`를 NAS에 동기화.
- NAS에서 실행 시: 야간, `--batch-size 8~16`, `--sleep-ms 100~200`, `--max-files` 제한.

## 4. Qdrant 사용 시

- Docker 메모리 제한 필수: `mem_limit: 512m`~`1g`
- 컬렉션은 프로젝트/문서타입별 분리, payload에 path/commit/date 저장
- NAS에서는 Qdrant 상시 운영보다 필요 시 기동 + 배치 ingest 후 저부하 유지 권장

## 5. 자동화

- Synology Task Scheduler: 매시간 또는 야간 1회 실행
- git-sync 후: 변경 감지된 경우에만 ingest 트리거
- 실패 시 이벤트 보고: `event_type=wiki-rag-index`, `result=fail`, payload에 오류 요약(비밀값 제외)
