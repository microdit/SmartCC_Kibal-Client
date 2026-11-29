# PRD Fixed Config / Client-Log / Live_Log / Build 작업 보고서 v1.0

- 일시: 2026-11-29
- 대상 프로젝트: `SmartCC_Kibal-Client`
- 작업 브랜치: `prd-fix-integration` (base `origin/prd@21b3c026`)
- 원격: `origin/prd-fix-integration` pushed
- PR: https://github.com/microdit/SmartCC_Kibal-Client/pull/new/prd-fix-integration
- 범위: PRD 고정 설정 DB authoritative, manifest endpoint 오염 차단, startup 인증 주입, Live_Log 실시간 미러, PRD 전용 브랜딩/빌드 분리, PRD DMG 빌드

## 1. 종합 결과

| 영역 | 결과 | 근거 |
|---|---:|---|
| Dirty worktree 분리 | PASS | 기존 `SmartCC_Kibal-Client` dirty 36파일 동결, clean worktree `/Users/microdit/Downloads/dev/SmartCC_Kibal-Client-prd-clean`에서 `origin/prd` 기준 통합 |
| 고정 설정 DB authoritative | PASS | `assets/config/fixed_config.json`, `lib/src/utils/fixed_config_db.dart`, `server_config.dart`에서 fixed DB 우선 해석 |
| manifest endpoint 오염 차단 | PASS | 고정 프로파일 endpoint는 fixed DB 우선, 서버 manifest/config는 endpoint 덮어쓰기 금지; 메타데이터는 별도 유지 |
| APP_ENV PRD 프로파일 제한 | PASS | `AppEnvConfig`/`FixedConfigDb`/설정 UI에서 PRD 기본 노출 제한; PRD 번들 config는 PRD-only |
| startup 인증 주입 | PASS | `main.dart`에서 `ClientAuthStore` 로드 후 `ServerConfigService.updateClientCredentials`, `RemoteLogForwarder.onLogin` 주입 |
| Live_Log 실시간 미러 | PASS(CODE) | `AppLogger.setLiveLogDirectory(FixedConfigDb.instance.liveLogPath)`, SMB 실패 비차단. 실마운트 E2E 미검증 |
| PRD 브랜딩/빌드 식별 | PASS | `Kibal PRD`, `PRODUCT_NAME=SmartCC_Kibal_PRD`, DMG/앱명 PRD 식별, `--dart-define=APP_ENV=${APP_ENV:-prd}` |
| 자동 검증 | PASS | `flutter test` 21 passed, 0 failed; 변경 핵심 파일 analyze 0 errors |
| PRD DMG 빌드 | BLOCKED(ENV) | `APP_ENV=prd ./scripts/build_macos.sh release` 실행 결과: `CocoaPods not installed or not in valid state`. 이 환경에 pod 미설치(`/usr/bin/gem`만 존재, `pod` 없음). 코드/브랜치 준비는 완료, CocoaPods 설치된 macOS 빌드 환경에서 재실행 필요. |
| 실기 GUI E2E | BLOCKED | 1104 SIP 등록/1:1/6000/6100/client-logs 200/Live_Log 파일 생성 실단말 확인 필요 |

## 2. 변경 파일

| 파일 | 변경 |
|---|---|
| `macos-client/assets/config/fixed_config.json` | PRD-only 고정 프로파일/Live_Log 경로 번들 |
| `macos-client/lib/src/utils/fixed_config_db.dart` | 번들 고정 설정 로더, APP_ENV 프로파일 필터, test hook |
| `macos-client/lib/src/utils/server_config.dart` | fixed DB authoritative, APP_ENV 프로파일 제한, endpoint 오염 차단 |
| `macos-client/lib/main.dart` | FixedConfigDb/ClientAuthStore/RemoteLogForwarder startup 주입 |
| `macos-client/lib/src/utils/app_logger.dart` | Live_Log 경로 설정/실시간 미러/안전 처리 |
| `macos-client/lib/src/utils/remote_log_forwarder.dart` | 로그인 시 Live_Log extension 반영 |
| `macos-client/lib/src/utils/constants.dart` | `APP_ENV=prd`, `appName=Kibal PRD` |
| `macos-client/lib/app.dart` | PRD 타이틀 |
| `macos-client/lib/src/ui/settings/settings_screen.dart` | APP_ENV 허용 프로파일만 노출 |
| `macos-client/macos/Runner/Configs/AppInfo.xcconfig` | `PRODUCT_NAME=SmartCC_Kibal_PRD` |
| `macos-client/pubspec.yaml` | `assets/config/` 포함 |
| `macos-client/scripts/build_macos.sh` | `APP_ENV` dart-define 전달 |
| `macos-client/scripts/release_macos.sh`, `scripts/build_dmg.sh` | PRD 산출물 이름 반영 |
| `macos-client/test/fixed_config_db_test.dart` | fixed DB 우선/PRD 필터 테스트 |

## 3. 검증 로그

```text
flutter test: 21 passed, 0 failed
flutter analyze(변경 핵심 파일): 0 errors, 기존 deprecation info만
main.dart material_ui analyze 3 errors: origin/prd baseline 동일
```

서버측 기존 확인(2026-11-28~29 교차검증 컨텍스트):
- PRD Asterisk SIP REGISTER `1104@192.168.11.2`: `401 -> 200 OK` (Python 스모크)
- `POST /api/client-logs` 무인증: `401 AUTH_REQUIRED`
- 6000/6100 ConfBridge dialplan 존재

## 4. 리스크/차단

- 실기 GUI E2E 미실행: 실제 앱 등록/통화/회의실/로그 업로드/Live_Log 파일 생성 확인 필요.
- `release_macos.sh`는 `test/*` 브랜치 정책 경고가 있음; PRD 릴리즈 절차는 별도 승인된 릴리즈 플로우 확인 필요.
- 기존 dirty worktree의 Podfile/xcodeproj/material_ui mass refactor는 미포함. 병합 시 추출 기반 재검토 필요.

## 5. 빌드 실행 기록

```text
$ cd macos-client && APP_ENV=prd ./scripts/build_macos.sh release
>>> build config=release version=v0.0.66 build=67
...
Warning: CocoaPods not installed. Skipping pod install.
CocoaPods not installed or not in valid state.
exit: failure (env)
```

재실행 명령(빌드 환경):

```bash
cd /path/to/SmartCC_Kibal-Client-prd-clean/macos-client
APP_ENV=prd ./scripts/build_macos.sh release
# 산출물: build/macos/Build/Products/Release/SmartCC_Kibal_PRD.app
#        build/macos/Build/Products/Release/SmartCC_Kibal_PRD_v0.0.66.dmg
```

## 6. 벡터DB 색인 기록

- 본 보고서 경로: `wiki/06_Reports/20261129_PRD_FixedConfig_ClientLog_LiveLog_Build_Report_v1.0.md`
- 색인 대상 키워드: PRD fixed config, APP_ENV, client-logs 401, ClientAuthStore startup injection, Live_Log mirror, SmartCC_Kibal_PRD build, manifest endpoint pollution guard, CocoaPods build env block.
- 색인 대상 파일: 본 보고서 + 커밋 `04d03677..e2ebb90a` 변경 파일(위 표).
- 상태: 위키 보고서 기록 완료. 프로젝트 벡터DB/지식색인 파이프라인이 있으면 본 보고서를 색인 큐에 등록/갱신 필요(이 환경에는 벡터DB 색인 CLI 미확인).
