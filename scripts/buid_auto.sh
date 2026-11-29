#!/bin/bash
# macOS 클라이언트 자동 빌드 스크립트 (release + DMG)
# - 사용 가능한 Xcode를 자동 탐지하여 DEVELOPER_DIR 설정
# - 기존 scripts/build_dmg.sh --auto 를 호출
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

# 이미 xcodebuild가 동작하면 그대로 사용, 아니면 설치된 Xcode 탐색
find_xcode_dev_dir() {
  # 우선순위: /Applications, 그 외 mdfind 결과
  local candidates=(
    "/Applications/Xcode.app/Contents/Developer"
    "/Applications/Xcode-beta.app/Contents/Developer"
  )

  if command -v mdfind >/dev/null 2>&1; then
    while IFS= read -r app; do
      [ -n "$app" ] && candidates+=("$app/Contents/Developer")
    done < <(mdfind "kMDItemCFBundleIdentifier == 'com.apple.dt.Xcode'" 2>/dev/null || true)
  fi

  # 사용자가 Downloads 등에 둔 경우를 위해 알려진 경로도 확인
  candidates+=(
    "$HOME/Downloads/_유틸리티/Xcode.app/Contents/Developer"
    "$HOME/Downloads/_유틸리티/Xcode 2.app/Contents/Developer"
  )

  local dev
  for dev in "${candidates[@]}"; do
    if [ -x "$dev/usr/bin/xcodebuild" ]; then
      if DEVELOPER_DIR="$dev" "$dev/usr/bin/xcodebuild" -version >/dev/null 2>&1; then
        echo "$dev"
        return 0
      fi
    fi
  done
  return 1
}

if ! xcodebuild -version >/dev/null 2>&1; then
  if DEV_DIR="$(find_xcode_dev_dir)"; then
    export DEVELOPER_DIR="$DEV_DIR"
    echo ">>> DEVELOPER_DIR 자동 설정: $DEVELOPER_DIR"
    "$DEVELOPER_DIR/usr/bin/xcodebuild" -version | head -2 || true
  else
    echo "ERROR: 사용 가능한 Xcode를 찾지 못했습니다." >&2
    echo "  - 전체 Xcode 설치 필요: https://developer.apple.com/xcode/" >&2
    echo "  - 설치 후: sudo xcode-select --switch /Applications/Xcode.app/Contents/Developer" >&2
    echo "  - 설치 후: sudo xcodebuild -runFirstLaunch" >&2
    exit 1
  fi
fi

# CocoaPods 미설치 환경에서 레거시 CocoaPods 통합이 남아 있으면 제거
# (Flutter 3.x SPM 전환 상태에서 Podfile/Pods 참조가 있으면 빌드 실패할 수 있음)
if ! command -v pod >/dev/null 2>&1 && [ -f "$ROOT_DIR/macos-client/macos/Podfile" ]; then
  echo ">>> CocoaPods 미설치 + Podfile 감지: macOS CocoaPods 통합 정리"
  python3 - "$ROOT_DIR/macos-client/macos" <<'PYTHON'
import re, os, sys
macos_dir = sys.argv[1]
os.chdir(macos_dir)

for path in ['Flutter/Flutter-Debug.xcconfig', 'Flutter/Flutter-Release.xcconfig']:
    if os.path.exists(path):
        with open(path) as f:
            lines = f.readlines()
        new = [l for l in lines if 'Pods/Target Support Files/Pods-Runner' not in l]
        with open(path, 'w') as f:
            f.writelines(new)

path = 'Runner.xcworkspace/contents.xcworkspacedata'
if os.path.exists(path):
    with open(path) as f:
        s = f.read()
    s2 = re.sub(r'\s*<FileRef\s+location = "group:Pods/Pods\.xcodeproj">\s*</FileRef>', '', s)
    with open(path, 'w') as f:
        f.write(s2)

path = 'Runner.xcodeproj/project.pbxproj'
if os.path.exists(path):
    with open(path) as f:
        text = f.read()
    remove_ids = [
        '3026075BD3AD323FB80A6640','A834C74D3327AC0303010C10','16DA2E81652E09EBD5D43116',
        '62F4CACE5EF6615317AF7BEA','6ABF19692EA4F589276CE713','8669DC1FF1A0C654C0CD9728',
        '86E55D27F0EB770D74B8F6C6','98A714AD8065E5DF15C41673','ECCC5A859BA2C6983203794F',
        'FA8E8A628593B5CBC1F77895','90026A5FD94AF5BDD42B8205','5DB8D4AE3B0B88FFD38E7107',
        '71383284BA54CB656BBFC036',
    ]
    text2 = text
    for bid in ['5DB8D4AE3B0B88FFD38E7107', '71383284BA54CB656BBFC036']:
        pattern = r'\n\t\t' + re.escape(bid) + r' /\* \[CP\] Check Pods Manifest\.lock \*/ = \{.*?\n\t\t\};'
        text2, _ = re.subn(pattern, '', text2, flags=re.DOTALL)
    pattern = r'\n\t\t90026A5FD94AF5BDD42B8205 /\* Pods \*/ = \{.*?\n\t\t\};'
    text2, _ = re.subn(pattern, '', text2, flags=re.DOTALL)
    lines = text2.splitlines(keepends=True)
    new_lines = [l for l in lines if not any(rid in l for rid in remove_ids)]
    with open(path, 'w') as f:
        f.write(''.join(new_lines))

for p in ['Podfile', 'Podfile.lock']:
    if os.path.exists(p):
        os.remove(p)
print('>>> CocoaPods 통합 정리 완료')
PYTHON
fi

exec "$ROOT_DIR/scripts/build_dmg.sh" --auto "$@"
