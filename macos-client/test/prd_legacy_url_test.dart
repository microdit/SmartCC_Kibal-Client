import 'package:flutter_test/flutter_test.dart';
import 'package:macos_client/src/utils/remote_log_settings.dart';
import 'package:macos_client/src/utils/server_config.dart';

void main() {
  group('RemoteLogSettings.sanitizeUrl', () {
    test('PRD maps legacy .3 and DEV .5 to .2', () {
      expect(
        RemoteLogSettings.sanitizeUrl(
          'http://192.168.11.3:8091/api/client-logs',
          prd: true,
        ),
        'http://192.168.11.2:8091/api/client-logs',
      );
      expect(
        RemoteLogSettings.sanitizeUrl(
          'http://192.168.11.5:8091/api/client-logs',
          prd: true,
        ),
        'http://192.168.11.2:8091/api/client-logs',
      );
    });

    test('non-PRD keeps DEV .5', () {
      expect(
        RemoteLogSettings.sanitizeUrl(
          'http://192.168.11.5:8091/api/client-logs',
          prd: false,
        ),
        'http://192.168.11.5:8091/api/client-logs',
      );
    });

    test('does not rewrite .50', () {
      expect(
        RemoteLogSettings.sanitizeUrl(
          'http://192.168.11.50:8091/api/client-logs',
          prd: true,
        ),
        'http://192.168.11.50:8091/api/client-logs',
      );
    });
  });

  group('ConnectionProfileStore PRD sanitize', () {
    test('migrates .3 and .5 hosts to .2', () {
      final out = ConnectionProfileStore.sanitizePrdMapForTest({
        'sipDomain': '192.168.11.5',
        'wsServer': 'ws://192.168.11.5:8088/ws',
        'opsBaseUrl': 'http://192.168.11.3:8091',
        'clientLogUrl': 'http://192.168.11.5:8091/api/client-logs',
      });
      expect(out['sipDomain'], '192.168.11.2');
      expect(out['wsServer'], 'ws://192.168.11.2:8088/ws');
      expect(out['opsBaseUrl'], 'http://192.168.11.2:8091');
      expect(out['clientLogUrl'], 'http://192.168.11.2:8091/api/client-logs');
    });

    test('does not rewrite .50', () {
      final out = ConnectionProfileStore.sanitizePrdMapForTest({
        'sipDomain': '192.168.11.50',
        'wsServer': 'ws://192.168.11.50:8088/ws',
        'opsBaseUrl': 'http://192.168.11.50:8091',
        'clientLogUrl': 'http://192.168.11.50:8091/api/client-logs',
      });
      expect(out['sipDomain'], '192.168.11.50');
      expect(out['clientLogUrl'], 'http://192.168.11.50:8091/api/client-logs');
    });
  });
}
