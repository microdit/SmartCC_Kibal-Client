# DevHub PPT 산출물 PRD 독립환경 구축 가이드

- 버전: v1.0
- 작성일: 2026-11-29
- 대상: DevHub PRD 산출물(PPTX/PDF) 생성
- 참조: `SmartCC_Kibal/wiki/03_Guides/20261116_요구사항정의_PPT_환경구축_및_제작_가이드_v1.0.md`

## 1. 목적

DevHub 산출물 PPT 생성을 운영 서비스(DevHub 웹)와 분리된 **독립 빌드 환경**으로 구성한다. PRD NAS에서 Docker로 재현 가능하게 하여, 개발 PC 환경 차이에 영향받지 않도록 한다.

## 2. 구성

경로: `SmartCC_DevHub/tools/ppt-builder/`

| 파일 | 역할 |
|---|---|
| `Dockerfile` | python-pptx + Noto CJK + LibreOffice(선택 PDF 변환) |
| `requirements.txt` | python-pptx/lxml/Pillow |
| `build_devhub_ppt.py` | 편집 가능한 PPTX 생성 스크립트 |
| `output/` | 산출물 출력(볼륨 마운트) |

## 3. PRD NAS 독립 실행

```bash
# PRD NAS
cd /volume1/docker/smartcc-devhub/tools/ppt-builder
/usr/local/bin/docker build -t devhub-ppt-builder .
/usr/local/bin/docker run --rm -v "$PWD/output:/work/output" devhub-ppt-builder \
  python build_devhub_ppt.py --out output/20261129_DevHub_PRD_산출물_v1.0.pptx
```

PDF 변환(선택):
```bash
/usr/local/bin/docker run --rm -v "$PWD/output:/work/output" --entrypoint soffice devhub-ppt-builder \
  --headless --convert-to pdf --outdir /work/output /work/output/20261129_DevHub_PRD_산출물_v1.0.pptx
```

## 4. 운영 규칙

- DevHub 서비스 컨테이너와 분리된 별도 이미지/실행으로 운영.
- 산출물은 `docs/wiki/`에 반영 후 git commit/push, PRD DevHub 재배포 시 문서 패널에서 조회.
- 비밀값/내부 토큰을 PPT 스크립트/산출물에 포함하지 않음.
- 텍스트를 이미지로 변환해 넣지 않음(편집 가능 객체 유지).

## 5. Kibal 가이드와의 차이

| 항목 | Kibal 가이드 | DevHub PRD 독립환경 |
|---|---|---|
| 실행 위치 | 로컬 venv_kibal | PRD NAS Docker (독립) |
| 의존성 | 로컬 pip/brew | Dockerfile로 고정 |
| 변환 | 로컬 soffice | 컨테이너 soffice(선택) |
| 산출물 반영 | docs/산출물 | docs/wiki + DevHub 문서 패널 |
