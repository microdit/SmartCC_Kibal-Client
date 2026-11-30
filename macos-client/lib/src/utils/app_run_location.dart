/// 앱 실행 위치 감지.
///
/// DMG 마운트(`/Volumes/...`)에서 직접 실행되면, 볼륨이 언마운트/이젝트될 때
/// 실행 코드 페이지의 backing store가 사라져 `EXC_BAD_ACCESS (SIGBUS) /
/// KERN_MEMORY_ERROR(no mapping for user instruction read)` 크래시가 발생한다.
/// 이런 "앱이 갑자기 죽음/입실 중 튕김"을 막으려면 /Applications 설치가 필요하고,
/// 앱은 기동 시 이를 감지해 사용자에게 안내한다.
class AppRunLocation {
  /// 실행 파일 경로가 마운트 볼륨(DMG 등) 아래인지 판정.
  /// 예: `/Volumes/SmartCC Kibal macOS Client v0.0.70/SmartCC_Kibal_PRD.app/Contents/MacOS/...`
  static bool isRunningFromMountedVolume(String executablePath) =>
      executablePath.startsWith('/Volumes/');

  /// 사용자에게 보여줄 설치 안내 문구.
  static String guidance(String executablePath) => isRunningFromMountedVolume(executablePath)
      ? '경고: 앱이 DMG/마운트 볼륨에서 실행 중입니다($executablePath). '
          '볼륨이 분리되면 앱이 강제 종료(SIGBUS)될 수 있습니다. '
          'DMG에서 SmartCC_Kibal_PRD.app을 /Applications로 드래그해 설치한 뒤 /Applications에서 실행하세요.'
      : '';
}
