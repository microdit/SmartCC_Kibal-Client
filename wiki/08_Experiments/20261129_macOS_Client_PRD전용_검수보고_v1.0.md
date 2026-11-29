# macOS Client v0.0.66+67 PRD 전용 검수 보고

- 일시: 2026-11-29
- 빌드 커밋: `9eb96ffe` (SmartCC_Kibal-Client prd-fix-integration)
- DMG SHA256: `5fbc722017f89d451eca7fcbcc9aa2a58c28cbf0fa55395ca67d0e0cf765fe33`
- 배포: 프로젝트 루트 + NetBackup 동일 SHA 확인

## 검수 항목
| 항목 | 결과 | 근거 |
|---|---|---|
| APP_ENV 기본값 PRD | PASS | `server_config.dart` `String.fromEnvironment('APP_ENV', defaultValue: 'prd')` |
| PRD 허용 프로파일 | PASS | `allowedProfiles()` PRD일 때 `[ConnectionProfile.prd]`만 반환 |
| 외부망 자동전환 가드 | PASS | `probeConfig()`에 `AppEnvConfig.isAllowed(ConnectionProfile.external)` 가드 추가 |
| PRD manifest/refresh 오염 차단 | PASS | `refreshProfileManifest`, `probeProfile`, `refresh`에 PRD 시 TEST/DEV 응답 거부 가드 추가 |
| 프로파일 드롭다운 제한 | PASS(코드) | 설정 화면 `AppEnvConfig.allowedProfiles()`만 표시 |
| Manifest 반영 상태 표시 | PASS(코드) | 설정 화면에 Manifest 버전/생성시각/profiles 표시 |
| DMG 양쪽 동일성 | PASS | 루트/NetBackup SHA256 동일 |
| 앱 실행 | PASS(기동) | 빌드 앱 실행 프로세스 확인됨; GUI 프로파일 표시 수동 확인 필요 |

## 잔여 수동 확인
- 설치 후 설정 화면에서 프로파일 드롭다운이 PRD만 노출되는지 확인
- Manifest 수신 시 버전/생성시각 표시 확인
- 외부망/LAN 환경에서 PRD 설정이 external로 덮어써지지 않는지 확인
