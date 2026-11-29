import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'app_logger.dart';
import 'constants.dart';
import 'fixed_config_db.dart';

enum ConnectionProfile { dev, prd, external, test }

class AppEnvConfig {
  static const String env =
      String.fromEnvironment('APP_ENV', defaultValue: 'prd');

  static List<ConnectionProfile> allowedProfiles() {
    switch (env.toLowerCase()) {
      case 'dev':
        return const [ConnectionProfile.dev, ConnectionProfile.external];
      case 'test':
        return const [ConnectionProfile.test, ConnectionProfile.external];
      case 'prd':
      default:
        return const [ConnectionProfile.prd];
    }
  }

  static bool isAllowed(ConnectionProfile p) => allowedProfiles().contains(p);
}

extension ConnectionProfileX on ConnectionProfile {
  String get label {
    switch (this) {
      case ConnectionProfile.dev:
        return 'DEV';
      case ConnectionProfile.prd:
        return 'PRD';
      case ConnectionProfile.external:
        return '외부망';
      case ConnectionProfile.test:
        return 'TEST';
    }
  }

  ServerConfig defaultConfig() {
    switch (this) {
      case ConnectionProfile.dev:
        return ServerConfig(
          sipDomain: '192.168.11.5',
          sipPort: 5060,
          wsServer: 'ws://192.168.11.5:8088/ws',
          opsBaseUrl: 'http://192.168.11.5:8091',
          clientLogUrl: AppConstants.opsLogUrl('192.168.11.5'),
          source: 'profile',
        );
      case ConnectionProfile.prd:
        return ServerConfig(
          sipDomain: '192.168.11.2',
          sipPort: 5060,
          wsServer: 'ws://192.168.11.2:8088/ws',
          opsBaseUrl: 'http://192.168.11.2:8091',
          clientLogUrl: AppConstants.opsLogUrl('192.168.11.2'),
          source: 'profile',
        );
      case ConnectionProfile.external:
        // 외부망(DDNS): 동일 DDNS로 접근하되 기본값은 DEV 외부 포트.
        // TEST/PRD 외부 접속은 해당 프로파일의 manifest/수동 설정으로 분리한다.
        return ServerConfig(
          sipDomain: 'appletreeda.synology.me',
          sipPort: 8089,
          wsServer: 'wss://appletreeda.synology.me:8089/ws',
          opsBaseUrl: 'http://appletreeda.synology.me:8091',
          clientLogUrl:
              'http://appletreeda.synology.me:${AppConstants.opsPort}/api/client-logs',
          secure: false,
          source: 'profile',
        );
      case ConnectionProfile.test:
        return ServerConfig(
          sipDomain: '192.168.11.5',
          sipPort: 15060,
          wsServer: 'ws://192.168.11.5:18088/ws',
          opsBaseUrl: 'http://192.168.11.5:18091',
          clientLogUrl: 'http://192.168.11.5:18091/api/client-logs',
          source: 'profile',
        );
    }
  }

  List<String> get candidates {
    switch (this) {
      case ConnectionProfile.dev:
        return const [
          'http://192.168.11.5:8091',
          'http://MacPro.local:8091',
        ];
      case ConnectionProfile.prd:
        return const [
          'http://192.168.11.2:8091',
          'http://nas2:8091',
        ];
      case ConnectionProfile.external:
        return const [
          'http://appletreeda.synology.me:8091',
          'http://appletreeda.synology.me:18091',
        ];
      case ConnectionProfile.test:
        return const [
          'http://192.168.11.5:18091',
          'http://127.0.0.1:18091',
          'http://192.168.11.5:8091',
        ];
    }
  }
}

class ProfileManifest {
  ProfileManifest({required this.version, required this.generatedAt, required this.defaultProfile, required this.profiles});
  final String version;
  final String? generatedAt;
  final String defaultProfile;
  final Map<String, ProfileManifestEntry> profiles;

  static String get filePath => '${AppLogger.logDirectory}/profile-manifest.json';

  static ProfileManifest? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    final m = Map<String, dynamic>.from(raw);
    final psRaw = m['profiles'];
    if (psRaw is! Map) return null;
    final profiles = <String, ProfileManifestEntry>{};
    psRaw.forEach((k, v) {
      final e = ProfileManifestEntry.fromJson(k.toString(), v);
      if (e != null) profiles[k.toString()] = e;
    });
    if (profiles.isEmpty) return null;
    return ProfileManifest(
      version: (m['version'] ?? '').toString(),
      generatedAt: m['generated_at']?.toString(),
      defaultProfile: (m['default_profile'] ?? 'dev').toString(),
      profiles: profiles,
    );
  }

  Map<String, dynamic> toJson() => {
        'version': version,
        'generated_at': generatedAt,
        'default_profile': defaultProfile,
        'profiles': {for (final e in profiles.entries) e.key: e.value.toJson()},
      };

  ProfileManifestEntry? entryFor(ConnectionProfile profile) => profiles[profile.name];

  static ProfileManifest? load() {
    try {
      final f = File(filePath);
      if (!f.existsSync()) return null;
      return fromJson(jsonDecode(f.readAsStringSync()));
    } catch (_) {
      return null;
    }
  }

  void save() {
    try {
      File(filePath).writeAsStringSync(jsonEncode(toJson()));
    } catch (e) {
      AppLogger.instance.w('프로파일 manifest 저장 실패: $e');
    }
  }
}

class ProfileManifestEntry {
  ProfileManifestEntry({required this.name, required this.label, required this.opsCandidates, required this.config});
  final String name;
  final String label;
  final List<String> opsCandidates;
  final ServerConfig config;

  static ProfileManifestEntry? fromJson(String name, dynamic raw) {
    if (raw is! Map) return null;
    final m = Map<String, dynamic>.from(raw);
    final cfgRaw = m['config'];
    final cfg = cfgRaw is Map ? ServerConfig._fromJson(Map<String, dynamic>.from(cfgRaw), 'manifest') : null;
    if (cfg == null) return null;
    final cands = <String>[];
    final rc = m['ops_candidates'] ?? m['opsCandidates'];
    if (rc is List) {
      for (final c in rc) {
        final s = c.toString().trim();
        if (s.isNotEmpty) cands.add(s);
      }
    }
    if (cands.isEmpty) cands.add(cfg.opsBaseUrl);
    return ProfileManifestEntry(name: name, label: (m['label'] ?? name).toString(), opsCandidates: cands, config: cfg);
  }

  Map<String, dynamic> toJson() => {
        'name': name,
        'label': label,
        'ops_candidates': opsCandidates,
        'config': config.toJson(),
      };
}

class ConnectionProfileStore {
  ConnectionProfileStore._();

  static final ConnectionProfileStore instance = ConnectionProfileStore._();

  static String get path =>
      '${AppLogger.logDirectory}/connection-profiles.json';

  Map<String, dynamic> _data = {};
  bool _loaded = false;

  Future<void> load() async {
    _loadSync();
  }

  void _loadSync() {
    if (_loaded) return;
    try {
      final file = File(path);
      if (!file.existsSync()) {
        _data = {};
        _loaded = true;
        return;
      }
      final decoded = jsonDecode(file.readAsStringSync());
      if (decoded is Map<String, dynamic>) {
        _data = decoded;
      } else {
        _data = {};
      }
    } catch (_) {
      _data = {};
    }
    _loaded = true;
    _migrateLegacyPrdDefaults();
  }

  void _migrateLegacyPrdDefaults() {
    final raw = _data[ConnectionProfile.prd.name];
    if (raw is! Map) return;
    final m = Map<String, dynamic>.from(raw);
    final sipDomain = (m['sipDomain'] ?? '').toString().trim();
    final wsServer = (m['wsServer'] ?? '').toString().trim();
    final opsBaseUrl = (m['opsBaseUrl'] ?? '').toString().trim();
    final clientLogUrl = (m['clientLogUrl'] ?? '').toString().trim();
    const legacyHosts = ['192.168.11.3', '192.168.11.5'];
    const newHost = '192.168.11.2';
    final hasLegacy = legacyHosts.any((h) =>
        sipDomain == h ||
        wsServer.contains(h) ||
        opsBaseUrl.contains(h) ||
        clientLogUrl.contains(h));
    if (!hasLegacy) return;
    String fix(String v) {
      var out = v;
      for (final h in legacyHosts) {
        out = out.replaceAll(h, newHost);
      }
      return out;
    }
    m['sipDomain'] = fix(sipDomain);
    m['wsServer'] = fix(wsServer);
    m['opsBaseUrl'] = fix(opsBaseUrl);
    m['clientLogUrl'] = fix(clientLogUrl);
    _data[ConnectionProfile.prd.name] = m;
    try {
      _save();
      AppLogger.instance
          .i('PRD 프로파일 레거시 주소 마이그레이션: ${legacyHosts.join(",")} -> $newHost');
    } catch (_) {}
  }

  void _ensureLoaded() {
    if (!_loaded) _loadSync();
  }

  ConnectionProfile get selected {
    _ensureLoaded();
    final allowed = AppEnvConfig.allowedProfiles();
    final name = _data['selected'] as String?;
    final found = ConnectionProfile.values.firstWhere(
      (p) => p.name == name,
      orElse: () => allowed.first,
    );
    return allowed.contains(found) ? found : allowed.first;
  }

  void setSelected(ConnectionProfile profile) {
    _ensureLoaded();
    final allowed = AppEnvConfig.allowedProfiles();
    final next = allowed.contains(profile) ? profile : allowed.first;
    _data['selected'] = next.name;
    _save();
  }

  static Map<String, dynamic> _sanitizePrdMap(Map<String, dynamic> m) {
    if (m.isEmpty) return m;
    const legacyHosts = ['192.168.11.3', '192.168.11.5'];
    const prd = '192.168.11.2';
    String s(String k) => (m[k] ?? '').toString();
    String fix(String v) {
      var out = v;
      for (final h in legacyHosts) {
        out = out.replaceAll(h, prd);
      }
      return out;
    }
    final sip = s('sipDomain');
    final ws = s('wsServer');
    final ops = s('opsBaseUrl');
    final log = s('clientLogUrl');
    final hasLegacy = legacyHosts.any((h) =>
        sip == h || ws.contains(h) || ops.contains(h) || log.contains(h));
    if (hasLegacy) {
      return {
        ...m,
        'sipDomain': fix(sip),
        'wsServer': fix(ws),
        'opsBaseUrl': fix(ops),
        'clientLogUrl': fix(log),
      };
    }
    return m;
  }

  static ServerConfig _sanitizePrdConfig(ServerConfig cfg) {
    const legacyHosts = ['192.168.11.3', '192.168.11.5'];
    const prd = '192.168.11.2';
    bool hasLegacy(String v) => legacyHosts.any((h) => v == h || v.contains(h));
    String fix(String v) {
      var out = v;
      for (final h in legacyHosts) {
        out = out.replaceAll(h, prd);
      }
      return out;
    }
    final hit = hasLegacy(cfg.sipDomain) ||
        hasLegacy(cfg.wsServer) ||
        hasLegacy(cfg.opsBaseUrl) ||
        hasLegacy(cfg.clientLogUrl);
    if (!hit) return cfg;
    return cfg.copyWith(
      sipDomain: fix(cfg.sipDomain),
      wsServer: fix(cfg.wsServer),
      opsBaseUrl: fix(cfg.opsBaseUrl),
      clientLogUrl: fix(cfg.clientLogUrl),
    );
  }

  ServerConfig? configFor(ConnectionProfile profile) {
    _ensureLoaded();
    final raw = _data[profile.name];
    if (raw is! Map<String, dynamic>) return null;
    var map = raw;
    if (profile == ConnectionProfile.prd) {
      final sanitized = _sanitizePrdMap(Map<String, dynamic>.from(raw));
      if (!identical(sanitized, raw) && sanitized.toString() != raw.toString()) {
        _data[profile.name] = sanitized;
        _save();
        AppLogger.instance.i('PRD 프로파일 192.168.11.3→192.168.11.2 교정 저장');
      }
      map = sanitized;
    }
    return ServerConfig._fromJson(map, 'profile');
  }

  void save(ConnectionProfile profile, ServerConfig config) {
    _ensureLoaded();
    var cfg = config;
    if (profile == ConnectionProfile.prd) {
      cfg = _sanitizePrdConfig(config);
    }
    final map = <String, dynamic>{
      'sipDomain': cfg.sipDomain,
      'sipPort': cfg.sipPort,
      'wsServer': cfg.wsServer,
      'opsBaseUrl': cfg.opsBaseUrl,
      'clientLogUrl': cfg.clientLogUrl,
      'secure': cfg.secure,
    };
    _data[profile.name] = map;
    _save();
  }

  void _save() {
    try {
      final file = File(path);
      file.parent.createSync(recursive: true);
      file.writeAsStringSync(jsonEncode(_data));
    } catch (e) {
      AppLogger.instance.w('연결 프로필 저장 실패: $e');
    }
  }
}

/// 서버 환경설정(SIP 도메인·WS·OPS 주소) — OPS `/api/client/config`에서 자동 갱신.
///
/// 서버(Docker 호스트) IP가 유선/무선 전환 등으로 바뀌어도:
/// 1) 마지막으로 성공한 OPS 주소, 2) mDNS 호스트명(MacPro.local 등), 3) 기본 도메인
/// 순으로 OPS에 접속해 최신 주소를 받아 저장한다.
/// 파일: `<logs>/server-config.json`
class ServerConfig {
  ServerConfig({
    required this.sipDomain,
    required this.sipPort,
    required this.wsServer,
    required this.opsBaseUrl,
    required this.clientLogUrl,
    this.publicHost,
    this.updatedAt,
    this.source = 'default',
    this.clientKey = '',
    this.clientExtension = '',
    this.secure = false,
    this.manifest,
    this.turn,
  });

  final String sipDomain;
  final int sipPort;
  final String wsServer;
  final String opsBaseUrl;
  final String clientLogUrl;

  /// 서버 mDNS 호스트명(IP 변경에도 유지되는 부트스트랩 주소)
  final String? publicHost;
  final String? updatedAt;

  /// default | saved | ops
  final String source;

  /// 내선별 클라이언트 키(사용자 수동 입력, ADR-006) — 비어있으면 전역키 fallback
  final String clientKey;
  final String clientExtension;

  final bool secure;

  /// 서버 manifest(D1): config_version, latest/min_supported, update flags 등
  final Map<String, dynamic>? manifest;

  final Map<String, dynamic>? turn;

  static String get filePath => '${AppLogger.logDirectory}/server-config.json';

  /// mDNS 기본 부트스트랩 호스트(빌드 시 --dart-define=OPS_BOOTSTRAP_HOST=... 로 변경 가능)
  static const String bootstrapHost = String.fromEnvironment(
      'OPS_BOOTSTRAP_HOST',
      defaultValue: 'MacPro.local');

  factory ServerConfig.defaults() => ServerConfig(
        sipDomain: '192.168.11.2',
        sipPort: 5060,
        wsServer: 'ws://192.168.11.2:8088/ws',
        opsBaseUrl: 'http://192.168.11.2:8091',
        clientLogUrl: AppConstants.opsLogUrl('192.168.11.2'),
        publicHost: 'nas2.local',
        source: 'default',
      );

  Map<String, dynamic> toJson({bool includeSecrets = false}) => {
        'sipDomain': sipDomain,
        'sipPort': sipPort,
        'wsServer': wsServer,
        'opsBaseUrl': opsBaseUrl,
        'clientLogUrl': clientLogUrl,
        'publicHost': publicHost,
        'updatedAt': updatedAt,
        'secure': secure,
        // TURN 자격증명은 만료 시간제(HMAC)라 캐시에 저장해도 무방. 앱 재시작 시
        // autoRegister가 TURN 없이 ICE를 구성해 외부망 RTP가 끊기는 문제 방지.
        if (turn != null) 'turn': turn,
        // 보안: Ops 클라이언트 키/인증내선은 기본적으로 평문 설정파일에 저장하지 않음(보안 저장소 사용)
        if (includeSecrets) 'clientKey': clientKey,
        if (includeSecrets) 'clientExtension': clientExtension,
        'manifest': manifest,
      };

  static ServerConfig? _fromJson(Map<String, dynamic> j, String source) {
    final domain = (j['sipDomain'] ?? j['sip_domain']) as String?;
    final ws = (j['wsServer'] ?? j['ws_server']) as String?;
    if (domain == null || domain.isEmpty || ws == null || ws.isEmpty) {
      return null;
    }
    // OPS는 HTTP-only. 저장된 https:// URL은 http://로 정규화.
    var ops = (j['opsBaseUrl'] ?? j['ops_base_url']) as String? ??
        'http://$domain:${AppConstants.opsPort}';
    ops = ops.replaceFirst(RegExp(r'^https://', caseSensitive: false), 'http://');
    final man = j['manifest'];
    final secureValue = j['secure'] ?? j['use_tls'] ?? j['tls'];
    final secure = secureValue is bool
        ? secureValue
        : secureValue is String
            ? secureValue.toLowerCase() == 'true' || secureValue == '1'
            : secureValue == 1;
    final cfg = ServerConfig(
      sipDomain: domain,
      sipPort: ((j['sipPort'] ?? j['sip_port']) as num?)?.toInt() ??
          AppConstants.defaultSipPort,
      wsServer: ws,
      opsBaseUrl: ops,
      clientLogUrl: ((j['clientLogUrl'] ?? j['client_log_url']) as String? ??
              '$ops/api/client-logs')
          .replaceFirst(RegExp(r'^https://', caseSensitive: false), 'http://'),
      publicHost: (j['publicHost'] ?? j['public_host']) as String?,
      updatedAt: (j['updatedAt'] ?? j['updated_at']) as String?,
      source: source,
      clientKey: (j['clientKey'] as String?) ?? '',
      clientExtension: (j['clientExtension'] as String?) ?? '',
      secure: secure,
      turn: j['turn'] is Map<String, dynamic>
          ? Map<String, dynamic>.from(j['turn'] as Map<String, dynamic>)
          : (j['turn'] is Map
              ? Map<String, dynamic>.from(j['turn'] as Map)
              : null),
      manifest: man is Map<String, dynamic>
          ? man
          : (man is Map ? Map<String, dynamic>.from(man) : null),
    );
    return cfg;
  }

  static ServerConfig load() {
    try {
      final f = File(filePath);
      if (f.existsSync()) {
        final cfg = _fromJson(
            jsonDecode(f.readAsStringSync()) as Map<String, dynamic>, 'saved');
        if (cfg != null) return cfg;
      }
    } catch (_) {}
    return ServerConfig.defaults();
  }

  void save() {
    try {
      File(filePath)
          .writeAsStringSync(jsonEncode(toJson(includeSecrets: false)));
    } catch (e) {
      AppLogger.instance.w('서버 설정 저장 실패: $e');
    }
  }

  bool sameAddressAs(ServerConfig other) =>
      sipDomain == other.sipDomain && wsServer == other.wsServer;

  String? get configVersion => manifest?['config_version'] as String?;
  String? get latestVersion => manifest?['latest_version'] as String?;
  String? get minSupportedVersion =>
      manifest?['min_supported_version'] as String?;
  bool get updateRequired => manifest?['update_required'] == true;
  bool get updateRecommended => manifest?['update_recommended'] == true;
  String get releaseNotes => (manifest?['release_notes'] as String?) ?? '';

  /// DEV 보안통신 전환 지원: http<->https, ws<->wss 베이스 전환 헬퍼(명시 설정 우선)
  ServerConfig withScheme({required bool secure}) {
    String toSecureHttp(String u) =>
        u.startsWith('http://') ? 'https://${u.substring(7)}' : u;
    String toPlainHttp(String u) =>
        u.startsWith('https://') ? 'http://${u.substring(8)}' : u;
    String toSecureWs(String u) =>
        u.startsWith('ws://') ? 'wss://${u.substring(5)}' : u;
    String toPlainWs(String u) =>
        u.startsWith('wss://') ? 'ws://${u.substring(6)}' : u;
    if (secure) {
      return copyWith(
        opsBaseUrl: toSecureHttp(opsBaseUrl),
        clientLogUrl: toSecureHttp(clientLogUrl),
        wsServer: toSecureWs(wsServer),
      );
    }
    return copyWith(
      opsBaseUrl: toPlainHttp(opsBaseUrl),
      clientLogUrl: toPlainHttp(clientLogUrl),
      wsServer: toPlainWs(wsServer),
    );
  }

  ServerConfig copyWith({
    String? sipDomain,
    int? sipPort,
    String? wsServer,
    String? opsBaseUrl,
    String? clientLogUrl,
    String? publicHost,
    String? updatedAt,
    String? source,
    String? clientKey,
    String? clientExtension,
    bool? secure,
    Map<String, dynamic>? manifest,
    Map<String, dynamic>? turn,
  }) =>
      ServerConfig(
        sipDomain: sipDomain ?? this.sipDomain,
        sipPort: sipPort ?? this.sipPort,
        wsServer: wsServer ?? this.wsServer,
        opsBaseUrl: opsBaseUrl ?? this.opsBaseUrl,
        clientLogUrl: clientLogUrl ?? this.clientLogUrl,
        publicHost: publicHost ?? this.publicHost,
        updatedAt: updatedAt ?? this.updatedAt,
        source: source ?? this.source,
        clientKey: clientKey ?? this.clientKey,
        clientExtension: clientExtension ?? this.clientExtension,
        secure: secure ?? this.secure,
        manifest: manifest ?? this.manifest,
        turn: turn ?? this.turn,
      );

  @override
  String toString() =>
      'ServerConfig(domain=$sipDomain ws=$wsServer ops=$opsBaseUrl src=$source)';
}

/// OPS에서 서버 설정을 탐색·갱신
class ServerConfigService {
  ServerConfigService._();
  static final ServerConfigService instance = ServerConfigService._();

  static const Duration perCandidateTimeout = Duration(seconds: 8);

  ServerConfig _current = ServerConfig.load();
  ServerConfig get current => _current;

  void setCurrent(ServerConfig cfg) {
    _current = cfg;
  }

  ProfileManifest? _profileManifest = ProfileManifest.load();
  ProfileManifest? get profileManifest => _profileManifest;

  void setProfileManifest(ProfileManifest? manifest) {
    _profileManifest = manifest;
    manifest?.save();
  }

  ProfileManifestEntry? _manifestEntry(ConnectionProfile profile) =>
      _profileManifest?.entryFor(profile);

  ServerConfig? _fixedProfileConfig(ConnectionProfile profile) {
    final m = FixedConfigDb.instance.profileMap(profile.name);
    if (m == null) return null;
    final sipDomain = (m['sipDomain'] ?? '').toString().trim();
    final wsServer = (m['wsServer'] ?? '').toString().trim();
    final opsBaseUrl = (m['opsBaseUrl'] ?? '').toString().trim();
    final clientLogUrl = (m['clientLogUrl'] ?? '').toString().trim();
    if (sipDomain.isEmpty || wsServer.isEmpty || opsBaseUrl.isEmpty) return null;
    final secureValue = m['secure'];
    final secure = secureValue is bool ? secureValue : secureValue.toString() == 'true';
    return ServerConfig(
      sipDomain: sipDomain,
      sipPort: (m['sipPort'] as num?)?.toInt() ?? profile.defaultConfig().sipPort,
      wsServer: wsServer,
      opsBaseUrl: opsBaseUrl,
      clientLogUrl: clientLogUrl.isNotEmpty ? clientLogUrl : '$opsBaseUrl/api/client-logs',
      secure: secure,
      source: 'fixed-db',
      clientKey: _current.clientKey,
      clientExtension: _current.clientExtension,
    );
  }

  ServerConfig resolvedProfileConfig(ConnectionProfile profile) {
    final fixed = _fixedProfileConfig(profile);
    if (fixed != null) return fixed;
    final saved = ConnectionProfileStore.instance.configFor(profile);
    if (saved != null) {
      return profile == ConnectionProfile.prd
          ? ConnectionProfileStore._sanitizePrdConfig(saved)
          : saved;
    }
    final fromManifest = _manifestEntry(profile)?.config;
    if (fromManifest != null) {
      final cfg = fromManifest.copyWith(source: 'manifest');
      return profile == ConnectionProfile.prd
          ? ConnectionProfileStore._sanitizePrdConfig(cfg)
          : cfg;
    }
    final def = profile.defaultConfig();
    return profile == ConnectionProfile.prd
        ? ConnectionProfileStore._sanitizePrdConfig(def)
        : def;
  }

  List<String> profileCandidates(ConnectionProfile profile, {bool skipInternal = false}) {
    final manifestCandidates = _manifestEntry(profile)?.opsCandidates ?? const <String>[];
    final base = <String>[...manifestCandidates, ...profile.candidates];
    // EXTERNAL(DDNS) 프로파일은 동일 DDNS를 쓰므로, 사용자가 선택한 환경 포트 힌트를 우선한다.
    if (profile == ConnectionProfile.external) {
      final c = _current;
      final looksTest = c.opsBaseUrl.contains(':18091') || c.wsServer.contains(':18088') || c.sipPort == 15060;
      final looksPrd = c.sipDomain == '192.168.11.2' ||
          c.opsBaseUrl.contains('192.168.11.2') ||
          c.sipDomain == '192.168.11.3' ||
          c.opsBaseUrl.contains('192.168.11.3');
      if (looksTest) {
        base.insertAll(0, const ['http://appletreeda.synology.me:18091', 'http://appletreeda.synology.me:8091']);
      } else if (looksPrd) {
        base.insertAll(0, const ['http://appletreeda.synology.me:8091']);
      }
    }
    return _normalizeCandidates(base, skipInternal: skipInternal);
  }

  List<String> manifestDiscoveryCandidates({bool skipInternal = false, ConnectionProfile? profile}) {
    final selected = profile ?? ConnectionProfileStore.instance.selected;
    final allowed = AppEnvConfig.allowedProfiles();
    final base = <String>[];
    // 선택된 프로파일 후보를 최우선으로 둔다(TEST 선택 시 DEV 8091 오염 방지).
    base.addAll(profileCandidates(selected, skipInternal: skipInternal));
    final pm = _profileManifest;
    if (pm != null) {
      final selectedEntry = pm.entryFor(selected);
      if (selectedEntry != null) {
        base.addAll(selectedEntry.opsCandidates);
        base.add(selectedEntry.config.opsBaseUrl);
      }
      // PRD-only 빌드에서는 허용된 프로파일 manifest만 포함
      for (final e in pm.profiles.values) {
        final p = ConnectionProfile.values.where((x) => x.name == e.name).cast<ConnectionProfile?>().firstWhere((_) => true, orElse: () => null);
        if (p != null && !allowed.contains(p)) continue;
        base.addAll(e.opsCandidates);
        base.add(e.config.opsBaseUrl);
      }
    }
    for (final p in ConnectionProfile.values) {
      if (p == selected) continue;
      if (!allowed.contains(p)) continue;
      base.addAll(p.candidates);
      base.add(p.defaultConfig().opsBaseUrl);
    }
    base.add(_current.opsBaseUrl);
    return _normalizeCandidates(base, skipInternal: skipInternal);
  }

  /// PRD-only 빌드에서는 DEV/TEST 잔존 후보(.3/.5 호스트, 18088/18091/15060 포트, nas2)를
  /// discovery candidate에서 원천 배제한다. PRD가 DEV/TEST 서버로 drifted 되어
  /// "No route to host(.5:18088)" 같은 반복 실패를 방지한다.
  static final RegExp _prdNoiseHosts = RegExp(r'192\.168\.11\.(?:3|5)(?!\d)');

  @visibleForTesting
  static bool prdNoiseCandidate(String u, {bool prdOnly = true}) =>
      prdOnly &&
      (_prdNoiseHosts.hasMatch(u) ||
          u.contains(':18088') ||
          u.contains(':18091') ||
          u.contains(':15060') ||
          u.contains('://nas2:') ||
          u.contains('://nas2/'));

  List<String> _normalizeCandidates(List<String> base, {bool skipInternal = false}) {
    String toHttp(String u) => u.replaceFirst(RegExp(r'^https://', caseSensitive: false), 'http://');
    bool isInternal(String u) => u.contains('192.168.') || u.contains('10.0.') || u.contains('MacPro.local') || u.contains('localhost') || u.startsWith('http://127.0.0.1');
    final prdOnly = AppEnvConfig.env.toLowerCase() == 'prd';
    bool isLegacyPrdNoise(String u) => prdNoiseCandidate(u, prdOnly: prdOnly);
    final seen = <String>{};
    return [
      for (final u in base.map(toHttp))
        if (u.isNotEmpty && !isLegacyPrdNoise(u) && (!skipInternal || !isInternal(u)) && seen.add(u)) u
    ];
  }

  Future<ProfileManifest?> refreshProfileManifest({String? clientKey, String? extension, bool skipInternal = false, ConnectionProfile? profile}) async {
    final selected = profile ?? ConnectionProfileStore.instance.selected;
    final key = (clientKey ?? _current.clientKey).trim().isNotEmpty
        ? (clientKey ?? _current.clientKey).trim()
        : AppConstants.opsClientKey;
    final candidates = manifestDiscoveryCandidates(skipInternal: skipInternal, profile: selected);
    for (final base in candidates) {
      final cfg = await _fetch(base, key, extension: extension ?? _current.clientExtension);
      if (cfg != null && _profileManifest != null) {
        final manifestData = cfg.manifest ?? const <String, dynamic>{};
        final env = (manifestData['environment'] ?? manifestData['env'] ?? '').toString().toLowerCase();
        final looksTest = env == 'test' || cfg.opsBaseUrl.contains(':18091') || cfg.wsServer.contains(':18088') || cfg.sipPort == 15060;
        if (selected == ConnectionProfile.test && !looksTest) {
          AppLogger.instance.w('TEST manifest 갱신 거부(비TEST 응답): via=$base env=$env');
          continue;
        }
        if (selected == ConnectionProfile.prd && looksTest) {
          AppLogger.instance.w('PRD manifest 갱신 거부(TEST 응답): via=$base env=$env');
          continue;
        }
        AppLogger.instance.i('프로파일 manifest 갱신 via=$base ver=${_profileManifest?.version} selected=${selected.name}');
        return _profileManifest;
      }
    }
    return _profileManifest;
  }

  /// 현재 네트워크가 내부망(LAN)인지 판별.
  /// 알려진 내부 OPS 후보에 2초 내 응답하면 LAN으로 판단.
  Future<bool> isOnLan() async {
    final selected = ConnectionProfileStore.instance.selected;
    final probes = <String>{
      resolvedProfileConfig(selected).opsBaseUrl,
      'http://192.168.11.5:${AppConstants.opsPort}',
      'http://192.168.11.2:${AppConstants.opsPort}',
    }.where((u) {
      final host = Uri.tryParse(u)?.host ?? '';
      return host.startsWith('192.168.') ||
          host.startsWith('10.') ||
          host.startsWith('172.') ||
          host.endsWith('.local') ||
          host == 'localhost';
    }).toList();
    for (final base in probes) {
      try {
        final client = HttpClient()
          ..connectionTimeout = const Duration(seconds: 2);
        final req = await client
            .getUrl(Uri.parse('$base/health'))
            .timeout(const Duration(seconds: 2));
        final res = await req.close().timeout(const Duration(seconds: 2));
        await res.drain<void>();
        client.close(force: true);
        if (res.statusCode == 200) return true;
      } catch (_) {}
    }
    return false;
  }

  Future<ServerConfig?> probeProfile(
    ConnectionProfile profile, {
    String? clientKey,
    String? extension,
  }) async {
    final key = (clientKey ?? _current.clientKey).trim().isNotEmpty
        ? (clientKey ?? _current.clientKey).trim()
        : AppConstants.opsClientKey;
    await refreshProfileManifest(clientKey: key, extension: extension, profile: profile);
    for (final base in profileCandidates(profile)) {
      final cfg = await _fetch(
        base,
        key,
        extension: extension ?? _current.clientExtension,
      );
      if (cfg != null) {
        if (profile == ConnectionProfile.prd) {
          final manifestData = cfg.manifest ?? const <String, dynamic>{};
          final env = (manifestData['environment'] ?? manifestData['env'] ?? '').toString().toLowerCase();
          final looksTest = env == 'test' || cfg.opsBaseUrl.contains(':18091') || cfg.wsServer.contains(':18088') || cfg.sipPort == 15060;
          final looksDev = env == 'dev' || (cfg.sipDomain == '192.168.11.5' && cfg.sipPort == 5060 && cfg.opsBaseUrl.contains(':8091'));
          if (looksTest || looksDev) {
            AppLogger.instance.w('PRD 프로파일 probe 거부(비PRD 응답): via=$base env=$env');
            continue;
          }
        }
        final fixed = _fixedProfileConfig(profile);
        final resolved = fixed != null
            ? fixed.copyWith(
                clientKey: cfg.clientKey.isNotEmpty ? cfg.clientKey : _current.clientKey,
                clientExtension: cfg.clientExtension.isNotEmpty
                    ? cfg.clientExtension
                    : _current.clientExtension,
                publicHost: cfg.publicHost,
                updatedAt: cfg.updatedAt,
                source: 'fixed-db',
                manifest: cfg.manifest,
                turn: cfg.turn,
              )
            : () {
                final manifestEntry = _manifestEntry(profile);
                var r = (manifestEntry?.config ?? cfg).copyWith(
                  clientKey: cfg.clientKey,
                  clientExtension: cfg.clientExtension,
                  publicHost: cfg.publicHost ?? manifestEntry?.config.publicHost,
                  updatedAt: cfg.updatedAt,
                  source: cfg.source,
                  manifest: cfg.manifest,
                  turn: cfg.turn ?? manifestEntry?.config.turn,
                );
                if (profile == ConnectionProfile.prd) {
                  r = ConnectionProfileStore._sanitizePrdConfig(r);
                }
                return r;
              }();
        _current = resolved;
        resolved.save();
        if (fixed == null) {
          ConnectionProfileStore.instance.save(profile, resolved);
        } else {
          AppLogger.instance
              .i('고정 프로파일 연결정보는 DB 유지, 서버 메타데이터만 반영: ${profile.name}');
        }
        AppLogger.instance.i(
            '연결 프로필 자동설정 성공 profile=${profile.name} via=$base manifest=${_profileManifest?.version ?? '-'}');
        return resolved;
      }
    }
    AppLogger.instance.w('연결 프로필 자동설정 실패 profile=${profile.name}');
    return null;
  }

  /// 탐색 후보 OPS 주소(순서대로 시도)
  /// 내부망이 아닐 때 내부 IP 후보를 건너뛰어 타임아웃 방지.
  List<String> candidates({String? hintDomain, bool skipInternal = false, ConnectionProfile? profile}) {
    final selected = profile ?? ConnectionProfileStore.instance.selected;
    final manifestEntry = _manifestEntry(selected);
    final profileCfg = manifestEntry?.config ?? resolvedProfileConfig(selected);
    final base = <String>[
      profileCfg.opsBaseUrl,
      ...profileCandidates(selected, skipInternal: skipInternal),
      _current.opsBaseUrl,
      if (hintDomain != null && hintDomain.isNotEmpty && selected != ConnectionProfile.test)
        'http://$hintDomain:${AppConstants.opsPort}',
      if ((_current.publicHost ?? '').isNotEmpty) 'http://${_current.publicHost}:${AppConstants.opsPort}',
      if ((profileCfg.publicHost ?? '').isNotEmpty) 'http://${profileCfg.publicHost}:${AppConstants.opsPort}',
      if (!skipInternal && selected != ConnectionProfile.test)
        'http://${ServerConfig.bootstrapHost}:${AppConstants.opsPort}',
      if (selected != ConnectionProfile.test)
        'http://${AppConstants.defaultDomain}:${AppConstants.opsPort}',
    ];
    return _normalizeCandidates(base, skipInternal: skipInternal);
  }

  /// OPS에 접속해 최신 설정을 받는다. 성공 시 저장 후 반환, 모두 실패 시 null.
  Future<ServerConfig?> refresh(
      {String? hintDomain, String? clientKey, String? extension, bool skipInternal = false}) async {
    final key = clientKey ??
        (_current.clientKey.trim().isNotEmpty
            ? _current.clientKey.trim()
            : AppConstants.opsClientKey);
    final selected = ConnectionProfileStore.instance.selected;
    // 서버 profile manifest 먼저 동기화: 연결/테스트/갱신 시 오래된 프로파일 후보를 최신 서버 정보로 교체
    await refreshProfileManifest(clientKey: key, extension: extension, skipInternal: skipInternal, profile: selected);
    for (final base in candidates(hintDomain: hintDomain, skipInternal: skipInternal, profile: selected)) {
      final cfg = await _fetch(base, key,
          extension: extension ?? _current.clientExtension);
      if (cfg != null) {
        if (skipInternal && _looksInternalConfig(cfg)) {
          AppLogger.instance.w(
              '서버 설정 갱신 거부(외부망 내부주소 오염): via=$base domain=${cfg.sipDomain} ws=${cfg.wsServer}');
          continue;
        }
        // 명시적 TEST 선택 시 DEV/다른 프로파일 응답으로 top-level을 오염시키지 않는다.
        if (selected == ConnectionProfile.test) {
          final manifestData = cfg.manifest ?? const <String, dynamic>{};
          final env = (manifestData['environment'] ?? manifestData['env'] ?? '')
              .toString()
              .toLowerCase();
          final looksTest = env == 'test' ||
              cfg.opsBaseUrl.contains(':18091') ||
              cfg.wsServer.contains(':18088') ||
              cfg.sipPort == 15060;
          if (!looksTest) {
            AppLogger.instance.w('TEST 프로파일 설정 갱신 거부(비TEST 응답): via=$base env=$env ws=${cfg.wsServer} ops=${cfg.opsBaseUrl}');
            continue;
          }
        }
        // PRD 선택 시 TEST/DEV 오염 응답 거부
        if (selected == ConnectionProfile.prd) {
          final manifestData = cfg.manifest ?? const <String, dynamic>{};
          final env = (manifestData['environment'] ?? manifestData['env'] ?? '')
              .toString()
              .toLowerCase();
          final looksTest = env == 'test' ||
              cfg.opsBaseUrl.contains(':18091') ||
              cfg.wsServer.contains(':18088') ||
              cfg.sipPort == 15060;
          final looksDev = env == 'dev' ||
              (cfg.sipDomain == '192.168.11.5' && cfg.sipPort == 5060 && cfg.opsBaseUrl.contains(':8091'));
          if (looksTest || looksDev) {
            AppLogger.instance.w('PRD 프로파일 설정 갱신 거부(비PRD 응답): via=$base env=$env ws=${cfg.wsServer} ops=${cfg.opsBaseUrl}');
            continue;
          }
        }
        final manifestCfg = resolvedProfileConfig(selected);
        var resolved = manifestCfg.copyWith(
          clientKey: cfg.clientKey,
          clientExtension: cfg.clientExtension,
          publicHost: cfg.publicHost ?? manifestCfg.publicHost,
          updatedAt: cfg.updatedAt,
          source: cfg.source,
          manifest: cfg.manifest,
          turn: cfg.turn ?? manifestCfg.turn,
        );
        if (selected == ConnectionProfile.prd) {
          resolved = ConnectionProfileStore._sanitizePrdConfig(resolved);
        }
        // 사용자가 직접 저장한 설정(source=saved)은 백그라운드/자동 갱신으로 덮어쓰지 않는다.
        final existingSaved = ConnectionProfileStore.instance.configFor(selected);
        if (existingSaved != null && existingSaved.source == 'saved') {
          final kept = existingSaved.copyWith(
            clientKey: resolved.clientKey.isNotEmpty ? resolved.clientKey : existingSaved.clientKey,
            clientExtension: resolved.clientExtension.isNotEmpty ? resolved.clientExtension : existingSaved.clientExtension,
            publicHost: resolved.publicHost ?? existingSaved.publicHost,
            updatedAt: resolved.updatedAt,
            manifest: resolved.manifest ?? existingSaved.manifest,
            turn: resolved.turn ?? existingSaved.turn,
          );
          _current = kept;
          kept.save();
          ConnectionProfileStore.instance.save(selected, kept);
          AppLogger.instance.i('서버 설정 갱신: saved 설정 유지, manifest/turn만 반영 via=$base domain=${kept.sipDomain}');
          return kept;
        }
        final changed = !resolved.sameAddressAs(_current) ||
            resolved.configVersion != _current.configVersion;
        _current = resolved;
        resolved.save();
        ConnectionProfileStore.instance.save(selected, resolved);
        AppLogger.instance.i('서버 설정 갱신 via=$base '
            'domain=${resolved.sipDomain} ws=${resolved.wsServer} changed=$changed ver=${resolved.configVersion} manifest=${_profileManifest?.version ?? '-'}');
        return resolved;
      }
      AppLogger.instance.w('서버 설정 갱신 실패 via=$base (응답 없음/비정상)');
    }
    AppLogger.instance.w('서버 설정 갱신 실패: OPS 응답 없음 (후보 '
        '${candidates(hintDomain: hintDomain, skipInternal: skipInternal, profile: selected).join(', ')})');
    return null;
  }

  /// 네트워크 변경 감지 + 자동 프로필 전환.
  /// 내부망에서 외부망으로 전환 시 자동으로 외부 프로필로 전환.
  Future<ServerConfig?> refreshSmart({String? clientKey, String? extension}) async {
    final onLan = await isOnLan();
    final selected = ConnectionProfileStore.instance.selected;
    AppLogger.instance.i('네트워크 감지: onLan=$onLan, currentProfile=${_current.sipDomain} selected=${selected.name}');
    // 명시적으로 선택된 TEST 프로파일은 외부망 감지로 EXTERNAL로 자동 전환하지 않는다.
    // TEST는 내부 검수 전용 프로파일이며, 외부망 전환은 사용자가 명시 선택한다.
    if (selected == ConnectionProfile.test) {
      final refreshed = await refresh(
        clientKey: clientKey,
        extension: extension,
        skipInternal: false,
      );
      return refreshed ?? _current;
    }
    // 내부망인데 외부 프로필이면 DEV로 전환 (빌드에서 허용된 경우만)
    if (onLan &&
        _current.sipDomain == 'appletreeda.synology.me' &&
        AppEnvConfig.isAllowed(ConnectionProfile.dev)) {
      AppLogger.instance.i('내부망 감지 → DEV 프로필로 자동 전환');
      final cfg = ConnectionProfile.dev.defaultConfig();
      _current = cfg;
      cfg.save();
      ConnectionProfileStore.instance.save(ConnectionProfile.dev, cfg);
      ConnectionProfileStore.instance.setSelected(ConnectionProfile.dev);
      return cfg;
    }
    // 외부망인데 내부 프로필이면 external로 전환 (TEST 제외, PRD 전용 빌드 제외)
    if (!onLan &&
        AppEnvConfig.isAllowed(ConnectionProfile.external) &&
        (_current.sipDomain == '192.168.11.5' ||
            _current.sipDomain == '192.168.11.3' ||
            _current.sipDomain == '192.168.11.2')) {
      AppLogger.instance.i('외부망 감지 → 외부 프로필로 자동 전환');
      final cfg = ConnectionProfile.external.defaultConfig();
      _current = cfg;
      cfg.save();
      ConnectionProfileStore.instance.save(ConnectionProfile.external, cfg);
      ConnectionProfileStore.instance.setSelected(ConnectionProfile.external);
      return cfg;
    }
    // 프로필 전환 없이 refresh
    return refresh(
      clientKey: clientKey,
      extension: extension,
      skipInternal: !onLan,
    );
  }

  bool _looksInternalConfig(ServerConfig cfg) {
    bool internalHost(String raw) {
      final uri = Uri.tryParse(raw.contains('://') ? raw : 'http://$raw');
      final host = (uri?.host ?? raw).toLowerCase();
      if (host.isEmpty) return false;
      if (host == 'localhost' || host == '127.0.0.1' || host.endsWith('.local')) return true;
      final m = RegExp(r'^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$').firstMatch(host);
      if (m == null) return false;
      final a = int.parse(m.group(1)!);
      final b = int.parse(m.group(2)!);
      if (a == 10 || a == 127) return true;
      if (a == 192 && b == 168) return true;
      if (a == 172 && b >= 16 && b <= 31) return true;
      return false;
    }

    return internalHost(cfg.sipDomain) ||
        internalHost(cfg.wsServer) ||
        internalHost(cfg.opsBaseUrl) ||
        internalHost(cfg.clientLogUrl);
  }

  void updateClientCredentials({String? clientKey, String? clientExtension}) {
    _current = _current.copyWith(
      clientKey: clientKey ?? _current.clientKey,
      clientExtension: clientExtension ?? _current.clientExtension,
    );
    _current.save();
  }

  Future<ServerConfig?> _fetch(String base, String key,
      {String? extension}) async {
    final client = HttpClient()..connectionTimeout = perCandidateTimeout;
    try {
      client.badCertificateCallback =
          (cert, host, port) => true; // DEV self-signed
      final req = await client
          .getUrl(Uri.parse('$base/api/client/config'))
          .timeout(perCandidateTimeout);
      final useExt = (extension ?? _current.clientExtension).trim();
      final useKey = key.isNotEmpty
          ? key
          : (_current.clientKey.trim().isNotEmpty
              ? _current.clientKey.trim()
              : AppConstants.opsClientKey);
      if (useKey.isNotEmpty) req.headers.add('X-Client-Key', useKey);
      if (useExt.isNotEmpty && useKey.isNotEmpty) {
        req.headers.add('X-Client-Extension', useExt);
      }
      final res = await req.close().timeout(perCandidateTimeout);
      final body = await res.transform(utf8.decoder).join();
      AppLogger.instance.i('OPS _fetch url=$base/api/client/config status=${res.statusCode} body=${body.length>120?body.substring(0,120):body}');
      if (res.statusCode != 200) return null;
      final json = jsonDecode(body) as Map<String, dynamic>;
      final data = json['data'];
      if (data is! Map<String, dynamic>) return null;
      final fetched = ServerConfig._fromJson(data, 'ops');
      if (fetched == null) return null;
      final pm = ProfileManifest.fromJson(data['profile_manifest'] ?? data['profileManifest']);
      if (pm != null) setProfileManifest(pm);
      final turnRaw = data['turn'];
      final turn = turnRaw is Map<String, dynamic>
          ? Map<String, dynamic>.from(turnRaw)
          : null;
      // 로컬 인증 입력값 유지
      return fetched.copyWith(
        clientKey: _current.clientKey,
        clientExtension: _current.clientExtension,
        turn: turn,
      );
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }
}
