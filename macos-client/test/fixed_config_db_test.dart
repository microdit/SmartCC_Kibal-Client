import 'package:flutter_test/flutter_test.dart';
import 'package:macos_client/src/utils/fixed_config_db.dart';
import 'package:macos_client/src/utils/server_config.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('FixedConfigDb returns fixed profile map', () {
    FixedConfigDb.instance.setForTest({
      'live_log_path': '/tmp/live-log',
      'profiles': {
        'prd': {
          'sipDomain': '192.168.11.2',
          'sipPort': 5060,
          'wsServer': 'ws://192.168.11.2:8088/ws',
          'opsBaseUrl': 'http://192.168.11.2:8091',
          'clientLogUrl': 'http://192.168.11.2:8091/api/client-logs',
          'secure': false,
        }
      }
    });
    expect(FixedConfigDb.instance.liveLogPath, '/tmp/live-log');
    expect(FixedConfigDb.instance.hasProfile('prd'), isTrue);
    expect(FixedConfigDb.instance.profileMap('prd')!['sipDomain'], '192.168.11.2');
  });

  test('PRD build filters non-PRD profiles from fixed DB', () {
    FixedConfigDb.instance.setForTest({
      'profiles': {
        'prd': {'sipDomain': '192.168.11.2', 'wsServer': 'ws://192.168.11.2:8088/ws', 'opsBaseUrl': 'http://192.168.11.2:8091'},
        'dev': {'sipDomain': '192.168.11.5', 'wsServer': 'ws://192.168.11.5:8088/ws', 'opsBaseUrl': 'http://192.168.11.5:8091'},
        'test': {'sipDomain': '192.168.11.5', 'wsServer': 'ws://192.168.11.5:18088/ws', 'opsBaseUrl': 'http://192.168.11.5:18091'},
      }
    });
    expect(FixedConfigDb.instance.hasProfile('prd'), isTrue);
    expect(FixedConfigDb.instance.hasProfile('dev'), isFalse);
    expect(FixedConfigDb.instance.hasProfile('test'), isFalse);
  });

  test('APP_ENV prd limits allowed profiles to PRD only', () {
    // Default APP_ENV is prd
    expect(AppEnvConfig.allowedProfiles(), [ConnectionProfile.prd]);
    expect(AppEnvConfig.isAllowed(ConnectionProfile.prd), isTrue);
    expect(AppEnvConfig.isAllowed(ConnectionProfile.dev), isFalse);
  });

  test('resolvedProfileConfig prefers fixed DB over defaults', () {
    FixedConfigDb.instance.setForTest({
      'profiles': {
        'prd': {
          'sipDomain': '192.168.11.2',
          'sipPort': 5060,
          'wsServer': 'ws://192.168.11.2:8088/ws',
          'opsBaseUrl': 'http://192.168.11.2:8091',
          'clientLogUrl': 'http://192.168.11.2:8091/api/client-logs',
          'secure': false,
        }
      }
    });
    final cfg = ServerConfigService.instance.resolvedProfileConfig(ConnectionProfile.prd);
    expect(cfg.sipDomain, '192.168.11.2');
    expect(cfg.opsBaseUrl, 'http://192.168.11.2:8091');
    expect(cfg.source, 'fixed-db');
  });
}
