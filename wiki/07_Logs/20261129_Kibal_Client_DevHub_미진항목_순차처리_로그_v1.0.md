# Kibal/Client/DevHub 미진 항목 순차 처리 로그

- 일시: 2026-11-29
- 범위: Kibal Client PRD 통합 마무리, WAA/보고, PPT/PDF, MD 뷰어, NAS 스케줄

## 처리 결과
1. **Kibal Client PRD 통합(코드)**: `SmartCC_Kibal-Client-prd-clean` `prd-fix-integration`에 per-profile auth 분리/강제, 프로파일 전환 시 SIP 재연결 검증 강화, SIP connect/register 대상 로그 강화 반영 (`c3a31977`). 실기 검증(DEV 승격/단말 재현)은 물리 환경 필요.
2. **WAA 실제 보고 가동 준비**: `waa_agent.py`/`git-sync.sh`에 `.env`의 `DEVHUB_*` 로드 추가 (`SmartCC_Kibal` `0ad6316`). NAS `/volume1/docker/smartcc-kibal/deploy/prd/.env`에 `DEVHUB_URL/API_KEY/PROJECT_ID` 추가. 실제 보고는 실행원이 해당 env로 실행되어야 함.
3. **Git/Env 자동 보고 준비**: git-sync env 로드 추가 완료. NAS `prd` 브랜치의 git-sync.sh에는 DevHub 보고 코드가 없어 별도 동기화/반영 필요(운영 브랜치 정책 확인 후 적용).
4. **PPTX→PDF 자동화**: `scripts/convert_pptx_to_pdf.sh` 추가, NAS `minidocks/libreoffice`로 변환 가능 확인 (`SmartCC_DevHub` `4ea5a29`). DevHub 문서 뷰어는 PDF sibling 우선 표시 + 원본 다운로드 제공.
5. **MD 기본 문서 뷰어**: 문서형 흰 배경 렌더링 + `인쇄/PDF` 버튼/print CSS 추가 (`4ea5a29`). 서버측 자동 PDF/JPG 생성 파이프라인은 후속(무거운 렌더러 필요).
6. **NAS ingest 스케줄 등록**: `/volume1/docker/smartcc-devhub/scripts/run_wiki_ingest_nas.sh` 준비 완료. DSM Task Scheduler/root 권한 필요로 자동 등록은 차단.

## 차단/후속
- DSM Task Scheduler 등록 권한
- Kibal NAS `prd` 브랜치에 DevHub 보고 코드 동기화 정책 결정
- 실기: MacBook/MacBookAir/단말 프로파일 전환, 6700/6000/6100, 로그 동기화 검증
