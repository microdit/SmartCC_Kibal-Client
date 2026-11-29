# macOS Client v0.0.66+67 빌드 로그

- 일시: 2026-11-29 17:49 KST
- 브랜치: `SmartCC_Kibal-Client-prd-clean` `prd-fix-integration`
- 커밋: `a7cdcb55` (build(macos): add buid_auto.sh, fix material_ui import, drop CocoaPods integration)

## 빌드
- 스크립트: `scripts/buid_auto.sh --release` (Xcode 자동탐지, CocoaPods 미설치 시 Podfile/SPM 정리 후 `build_dmg.sh --auto` 호출)
- Flutter: `/Users/microdit/development/flutter/bin/flutter`
- 결과: **성공**

## 산출물 (양쪽 생성)
- 프로젝트 루트: `/Users/microdit/Downloads/dev/SmartCC_Kibal-Client-prd-clean/SmartCC_Kibal_PRD_v0.0.66.dmg`
- NetBackup: `/Volumes/NetBackup/보관함/개발/Live_Log/macOS_Client_v0.0.66.dmg`
- SHA256: `ea71795f9062b547e606cfa235da3bfbb4eb96eab52d33c15a08a567a67123ed`
- 크기: 37MB

## 이슈/조치
- 초기 실패 원인: `macos-client/lib/main.dart`의 `package:material_ui/material_ui.dart` import 오류(실패 패키지). `package:flutter/material.dart`로 수정.
- CocoaPods 미설치: buid_auto.sh의 Podfile/SPM 정리 로직으로 우회, CocoaPods 설치 불필요 확인.
- 최신 코드 포함: `c3a31977` (per-profile auth 분리/SIP reinit 로그 강화) 포함 빌드.
