import 'package:flutter_test/flutter_test.dart';
import 'package:macos_client/src/utils/app_run_location.dart';

void main() {
  group('AppRunLocation (DMG 실행 감지)', () {
    test('/Volumes 경로는 마운트 실행으로 감지', () {
      expect(
          AppRunLocation.isRunningFromMountedVolume(
              '/Volumes/SmartCC Kibal macOS Client v0.0.70/SmartCC_Kibal_PRD.app/Contents/MacOS/SmartCC_Kibal_PRD'),
          isTrue);
    });

    test('/Applications 설치 실행은 정상(감지 안 됨)', () {
      expect(
          AppRunLocation.isRunningFromMountedVolume(
              '/Applications/SmartCC_Kibal_PRD.app/Contents/MacOS/SmartCC_Kibal_PRD'),
          isFalse);
    });

    test('마운트 실행이면 안내 문자, 설치 실행이면 빈 문자', () {
      expect(AppRunLocation.guidance('/Volumes/X/App/Contents/MacOS/App'), contains('경고'));
      expect(AppRunLocation.guidance('/Applications/App.app/Contents/MacOS/App'), isEmpty);
    });
  });
}
