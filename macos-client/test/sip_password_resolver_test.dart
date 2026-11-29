import 'package:flutter_test/flutter_test.dart';
import 'package:macos_client/src/utils/sip_password_resolver.dart';

void main() {
  const devQuick = {'1101': 'devpw1101', '1104': 'devpw1104'};

  group('SipPasswordResolver', () {
    test('PRD: 수동 입력이 최우선', () {
      expect(
        SipPasswordResolver.resolve(
            env: 'prd',
            manualSipPassword: 'manual123',
            directorySipPassword: 'dirpw',
            extension: '1104',
            devQuickAccounts: devQuick),
        'manual123',
      );
    });

    test('PRD: 수동 없으면 OPS 주소록 비번 사용', () {
      expect(
        SipPasswordResolver.resolve(
            env: 'prd',
            manualSipPassword: '',
            directorySipPassword: 'dirpw',
            extension: '1104',
            devQuickAccounts: devQuick),
        'dirpw',
      );
    });

    test('PRD: 수동/주소록 없으면 devQuick 금지 → null(명시 실패로 401 방지)', () {
      expect(
        SipPasswordResolver.resolve(
            env: 'prd',
            manualSipPassword: '',
            directorySipPassword: '',
            extension: '1104',
            devQuickAccounts: devQuick),
        isNull,
      );
    });

    test('DEV: 수동/주소록 없으면 devQuick 폴백 허용', () {
      expect(
        SipPasswordResolver.resolve(
            env: 'dev',
            manualSipPassword: '',
            directorySipPassword: '',
            extension: '1104',
            devQuickAccounts: devQuick),
        'devpw1104',
      );
    });

    test('DEV: devQuick에도 없으면 null', () {
      expect(
        SipPasswordResolver.resolve(
            env: 'dev',
            manualSipPassword: '',
            directorySipPassword: '',
            extension: '9999',
            devQuickAccounts: devQuick),
        isNull,
      );
    });

    test('공백/트림 처리', () {
      expect(
        SipPasswordResolver.resolve(
            env: 'prd', manualSipPassword: '   ', directorySipPassword: '  pw  '),
        'pw',
      );
    });

    test('OPS clientKey는 SIP 비밀번호 소스로 사용되지 않음(시그니처에 없음)', () {
      // resolve에는 clientKey 파라미터가 구조적으로 존재하지 않는다.
      final out = SipPasswordResolver.resolve(
          env: 'prd', manualSipPassword: '', directorySipPassword: '', extension: '1102');
      expect(out, isNull);
    });
  });
}
