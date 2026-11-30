import 'package:flutter_test/flutter_test.dart';
import 'package:macos_client/src/utils/ops_directory.dart';

void main() {
  group('OpsDirectory.boundSipPassword (자기 내선만, 최소권한)', () {
    final dir = OpsDirectory(contacts: [
      OpsContact(extension: '1101', displayName: '나', sipPassword: 'pw1101'),
      OpsContact(extension: '1102', displayName: '다른단말', sipPassword: ''),
      OpsContact(extension: '1104', displayName: 'PRD 1104', sipPassword: null),
    ]);

    test('바인딩 내선의 비번만 반환', () {
      expect(dir.boundSipPassword('1101'), 'pw1101');
    });

    test('비번이 빈/존재하지 않는 내선은 null(다른 내선 비번 회수 금지)', () {
      expect(dir.boundSipPassword('1102'), isNull);
      expect(dir.boundSipPassword('1104'), isNull);
      expect(dir.boundSipPassword('9999'), isNull);
    });

    test('빈 extension은 null', () {
      expect(dir.boundSipPassword('  '), isNull);
    });
  });
}
