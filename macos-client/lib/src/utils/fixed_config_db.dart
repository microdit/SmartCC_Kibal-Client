import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;

import 'app_logger.dart';

/// 번들 내장 고정 설정 DB(assets/config/fixed_config.json).
/// 서버 manifest/원격 설정이 연결 프로파일을 오염시키지 않도록
/// 프로파일/로그 경로의 권위 있는 소스는 이 DB로 고정한다.
class FixedConfigDb {
  FixedConfigDb._();
  static final FixedConfigDb instance = FixedConfigDb._();

  bool _loaded = false;
  Map<String, dynamic> _data = const {};

  bool get loaded => _loaded;

  /// 테스트 전용: 번들 없이 고정 설정 주입
  void setForTest(Map<String, dynamic> data) {
    _data = data;
    _loaded = true;
  }
  String get liveLogPath =>
      (_data['live_log_path'] as String?)?.trim().isNotEmpty == true
          ? (_data['live_log_path'] as String).trim()
          : '/Volumes/NetBackup/보관함/개발/Live_Log';

  Future<void> load() async {
    if (_loaded) return;
    try {
      final raw = await rootBundle.loadString('assets/config/fixed_config.json');
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        _data = decoded;
      }
      _loaded = true;
      AppLogger.instance
          .i('FixedConfigDb 로드 완료 profiles=${profiles.length} liveLogPath=$liveLogPath');
    } catch (e) {
      _loaded = true;
      _data = const {};
      AppLogger.instance.w('FixedConfigDb 로드 실패(기본값 사용): $e');
    }
  }

  static const String _appEnv =
      String.fromEnvironment('APP_ENV', defaultValue: 'prd');

  static Set<String> get _allowedProfileNames {
    switch (_appEnv.toLowerCase()) {
      case 'dev':
        return const {'dev', 'external'};
      case 'test':
        return const {'test', 'external'};
      case 'prd':
      default:
        return const {'prd'};
    }
  }

  Map<String, Map<String, dynamic>> get profiles {
    final raw = _data['profiles'];
    if (raw is! Map) return const {};
    final out = <String, Map<String, dynamic>>{};
    raw.forEach((k, v) {
      if (v is Map) {
        final name = k.toString();
        if (_allowedProfileNames.contains(name)) {
          out[name] = Map<String, dynamic>.from(v);
        }
      }
    });
    return out;
  }

  Map<String, dynamic>? profileMap(String profileName) => profiles[profileName];
  bool hasProfile(String profileName) => profiles.containsKey(profileName);
}
