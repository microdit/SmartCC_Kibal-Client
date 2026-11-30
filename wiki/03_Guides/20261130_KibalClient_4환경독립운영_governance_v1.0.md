# Kibal Client 4환경 완전 독립(A안) 운영 규칙 v1.0

- 작성일: 2026-11-30 · 상태: 세팅 완료/운영 개시 · 배경: 오염 빌드·드리프트로 버그 탐색 지연 → 환경별 격리 검증

## 1. 모델

- **4개 완전 독립 repo**: PRD/DEV/TEST/EXT. 코드·브랜치·시크릿·릴리스를 각자 운영. 다른 env를 강제 동기화하지 않는다(격리 검증 목적).
- 대가: shared fix는 4곳에 반영 필요 → 아래 안전망(병렬패치·드리프트)으로 완화.

## 2. 자산 매핑

| ENV | 로컬 경로 | GitHub(비공개) | NAS bare | 기본 APP_ENV | 릴리스 브랜치 |
|---|---|---|---|---|---|
| PRD | SmartCC_Kibal-Client_PRD | SmartCC_Kibal-Client-PRD | SmartCC_Kibal-Client-PRD.git | prd | main |
| DEV | SmartCC_Kibal-Client_DEV | SmartCC_Kibal-Client-DEV | SmartCC_Kibal-Client_dev.git | dev | main |
| TEST | SmartCC_Kibal-Client_TEST | SmartCC_Kibal-Client-TEST | SmartCC_Kibal-Client_test.git | test | main |
| EXT | SmartCC_Kibal-Client_EXT | SmartCC_Kibal-Client-EXT | SmartCC_Kibal-Client_ext.git | ext | main |

- 각 repo remote: `origin`=GitHub, `nas`=NAS bare. 시드=canonical clean 스냅샷(추적 1907파일, node_modules/build/미디어/__pycache__ 제외, v0.0.74+75).
- legacy: 기존 `SmartCC_Kibal-Client(_prd).git`(공유 히스토리)는 보존. PRD 독립은 신규 `SmartCC_Kibal-Client-PRD.git`.

## 3. 운영 규칙

- 빌드: `--dart-define=APP_ENV=<env>`, 시크릿은 `.env.<env>`(gitignore, 평문 커밋 금지).
- 검수 전 변경은 `test/*`, 릴리스는 `main`. 버전 단조 증가(라벨 재사용 금지).
- shared 버그fix: `scripts/kibal_client_patch_all.sh <commit>`로 4곳 병렬 cherry-pick(충돌 리포트) → 각 repo push.
- 주기 드리프트: `scripts/kibal_client_env_drift.sh`(HEAD/version/tree 비교). 의도 차이(ENV.md/.env) 외 tree≠는 미반영 경고.
- 데이터/연락처 오염 검증은 각 env `run_dbcheck.sh`+`addrbook_audit.sh`(OPS가 정본)로.

## 4. 정화(cleanup)

- canonical `web/node_modules` 15,388 추적 해제(→1,928)·`.gitignore` 보강. 4 env는 그 깨끗한 상태로 시드 → 더러움 미계승.

## 5. 잔여

- GitHub env repo 첫 tag/릴리스 규칙. EXT는 외부망 DDNS/TLS 값.
- 필요 시 각 env README에 "이 repo는 독립, shared는 patch_all" 공지(ENV.md에 반영).

## 6. 서버↔클라이언트 쌍 운영 (2026-11-30)

- 서버도 A안 4독립으로 분리/클론 완료: `SmartCC_Kibal_{PRD,DEV,TEST,EXT}` ← GitHub `Smart_Kibal-{PRD,DEV,TEST,EXTERNAL}`(비파괴, env 브랜치).
- **쌍**: env마다 서버 repo ↔ 이 클라 repo를 함께 개발·검증·배포.
  - PRD: `SmartCC_Kibal_PRD` ↔ `SmartCC_Kibal-Client_PRD`
  - DEV/TEST/EXT 동일.
- pair 도구(서버 레포 `SmartCC_Kibal/scripts/`): `kibal_pair_drift.sh`, `kibal_pair_patch.sh <ENV> <git-args>`.
- 검증 게이트(env별): `addrbook_audit.sh`+`run_dbcheck.sh`(서버) ↔ 클라 `flutter test`+빌드 실기.
