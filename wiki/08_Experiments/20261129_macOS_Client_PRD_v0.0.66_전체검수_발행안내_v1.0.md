# macOS Client PRD v0.0.66+67 전체 검수 보고

- 일시: 2026-11-29
- 브랜치/커밋: `SmartCC_Kibal-Client-prd-clean` `prd-fix-integration` @ `5385a5cb`
- 빌드: `APP_ENV=prd`, `release`, `v0.0.66 (build 67)`
- DMG SHA256: `d0ebaf4ae5523e02557fd84d1e9b51237d1fdf1782cb7be2d39d508ce080ccfb`

## 사용자 보고 이슈 처리

| 이슈 | 원인 | 조치 | 상태 |
|---|---|---|---|
| 로그 서버 경로 `http://192.168.11.3:8091/api/client-logs` 연결 안 됨 | 레거시 PRD 주소 `192.168.11.3`이 remote log 설정/로그인 URL에 남을 수 있음. 이전 배포 DMG에는 sanitize 수정이 미포함된 빌드가 있었음. | `RemoteLogSettings.load/apply/start`, `RemoteLogForwarder.onLogin/applySettings`에서 `192.168.11.3 -> 192.168.11.2` sanitize 및 저장. `ServerConfig`/`ConnectionProfileStore` PRD sanitize 유지. | 코드 수정/재빌드 완료 |
| 설정 저장 후 다시 리셋됨 | 백그라운드 `refresh()`가 서버 응답으로 `source=saved` 사용자 설정을 덮어쓸 수 있었음. | `ServerConfigService.refresh()`에서 `source=saved`인 프로파일은 주소 필드 유지, `manifest/turn/publicHost/clientKey`만 병합. `refreshSmart()` DEV 자동전환에 `AppEnvConfig.isAllowed` 가드 추가. | 코드 수정/재빌드 완료 |
| 1분 자동전송 설정이 5분으로 바뀜 | 코드 경로상 `setAutoSend(minutes)` 저장/로드/설정화면 복사 모두 minutes 보존. 이전 빌드/오래된 설정 파일 영향 가능성 점검. | `RemoteLogSettings.load()` 방어적 파싱/`clampMinutes(1~60)`, sanitize 시 저장, `applySettings/_applyLogUrl`가 `autoSend/autoSendMinutes` 복사 유지. LogSendDialog 드롭다운은 forwarder settings 값 사용. | 코드 점검/방어 강화 완료, GUI 실동작 확인 권장 |

## 전체 코드 검수 요약

- **PRD 전용**: `AppEnvConfig` 기본 `APP_ENV=prd`, `allowedProfiles()` PRD만. 설정 드롭다운 `AppEnvConfig.allowedProfiles()` 사용.
- **외부망 자동전환**: `probeConfig()/refreshSmart()` 외부망 전환에 `isAllowed(ConnectionProfile.external)` 가드. DEV 자동전환에도 `isAllowed(ConnectionProfile.dev)` 가드.
- **Manifest 반영**: `refreshProfileManifest`/`probeProfile`/`refresh` PRD 응답 오염(TEST/DEV) 거부 가드. 설정 화면 manifest 상태 표시.
- **로그 경로**: PRD 기본 `http://192.168.11.2:8091/api/client-logs`. 레거시 11.3 sanitize.
- **설정 저장**: 연결 저장 시 `source='saved'`, `ServerConfigService.setCurrent + cfg.save + ConnectionProfileStore.save + setSelected`. 백그라운드 refresh는 saved 설정 주소 덮어쓰기 금지.
- **원격 로그 설정**: `remote-log-settings.json`에 mode/url/key/levels/domains/includeStats/urlOverridden/autoSend/autoSendMinutes 저장. minutes 1~60 clamp.

## 산출물

- `/Users/microdit/Downloads/dev/SmartCC_Kibal-Client-prd-clean/SmartCC_Kibal_PRD_v0.0.66.dmg`
- `/Volumes/NetBackup/보관함/개발/Live_Log/macOS_Client_v0.0.66.dmg`
- SHA256: `d0ebaf4ae5523e02557fd84d1e9b51237d1fdf1782cb7be2d39d508ce080ccfb`

## 남은 수동 검증

- 설치 후 설정 화면 프로파일이 PRD만 노출되는지
- 연결 설정 저장 → 앱 재시작/화면 이동 후 값 유지
- 로그보내기에서 1분 설정 후 저장/재시작/연결설정 저장 뒤에도 1분 유지
- PRD OPS `http://192.168.11.2:8091/api/client-logs` 실제 수신 확인
