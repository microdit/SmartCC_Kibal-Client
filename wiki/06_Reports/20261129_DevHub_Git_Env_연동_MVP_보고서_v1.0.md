# DevHub Git/환경 상태 연동 MVP 보고서

- 작성일: 2026-11-29
- 대상: SmartCC_DevHub + SmartCC_Kibal + SmartCC_Kibal-Client

## 구현

- DevHub: `git_status`, `env_status` 테이블/API/UI 추가 (`3a25d52`, PRD `https://192.168.11.2:8095` 배포 완료)
- Kibal: `git-sync.sh`, `git-pull.sh` DevHub 보고 연동 (`1a84a03`)
- Kibal-Client clean: `scripts/git-sync.sh` DevHub 보고 연동 (`d9cd76f7`, `prd-fix-integration`)

## 사용

```bash
export DEVHUB_URL='https://192.168.11.2:8095'
export DEVHUB_API_KEY='<DevHub API Key>'
./scripts/git-sync.sh --auto
```

## 남은 작업

- NAS/PRD 서버 상태 주기 보고(agent/cron)
- git-pull/배포 흐름 DevHub 중심 조정
- build/test/deploy/log 이벤트 스키마 표준화
