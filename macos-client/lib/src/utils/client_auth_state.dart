import 'dart:convert';

import 'app_logger.dart';
import 'secure_store.dart';

enum ClientAuthStatus { unauthenticated, verifying, verified, localVerified }

class ClientAuthState {
  ClientAuthState({
    required this.authExtension,
    required this.clientKey,
    required this.sipPassword,
    required this.status,
    required this.failCount,
    this.lastVerifiedAt,
    this.lastError,
  });

  final String authExtension;
  final String clientKey; // 민감
  final String sipPassword; // 민감, SIP REGISTER용
  final ClientAuthStatus status;
  final int failCount;
  final String? lastVerifiedAt;
  final String? lastError;

  static const maxFailCount = 10;

  bool get isVerified =>
      status == ClientAuthStatus.verified ||
      status == ClientAuthStatus.localVerified;
  bool get isOfflineVerified => status == ClientAuthStatus.localVerified;
  bool get isLockedOut => failCount >= maxFailCount && !isVerified;

  ClientAuthState copyWith({
    String? authExtension,
    String? clientKey,
    String? sipPassword,
    ClientAuthStatus? status,
    int? failCount,
    String? lastVerifiedAt,
    String? lastError,
    bool clearError = false,
  }) =>
      ClientAuthState(
        authExtension: authExtension ?? this.authExtension,
        clientKey: clientKey ?? this.clientKey,
        sipPassword: sipPassword ?? this.sipPassword,
        status: status ?? this.status,
        failCount: failCount ?? this.failCount,
        lastVerifiedAt: lastVerifiedAt ?? this.lastVerifiedAt,
        lastError: clearError ? null : (lastError ?? this.lastError),
      );

  static ClientAuthState empty() => ClientAuthState(
        authExtension: '',
        clientKey: '',
        sipPassword: '',
        status: ClientAuthStatus.unauthenticated,
        failCount: 0,
      );

  Map<String, dynamic> toPublicJson() => {
        'authExtension': authExtension,
        'hasKey': clientKey.isNotEmpty,
        'hasSipPassword': sipPassword.isNotEmpty,
        'status': status.name,
        'failCount': failCount,
        'lastVerifiedAt': lastVerifiedAt,
      };
}

class ClientAuthStore {
  ClientAuthStore._(this._secure);
  static ClientAuthStore? _instance;
  final SecureStore _secure;

  String _profile = 'dev';
  String get activeProfile => _profile;

  String _kExt([String? p]) => 'client.auth.${p ?? _profile}.extension';
  String _kKey([String? p]) => 'client.auth.${p ?? _profile}.key';
  String _kSip([String? p]) => 'client.auth.${p ?? _profile}.sip_password';
  String _kState([String? p]) => 'client.auth.${p ?? _profile}.state';

  ClientAuthState _state = ClientAuthState.empty();
  ClientAuthState get state => _state;

  static ClientAuthStore instance() {
    _instance ??= ClientAuthStore._(FileSecureStore.instance());
    return _instance!;
  }

  Future<void> setActiveProfile(String profile) async {
    final p = profile.trim().isEmpty ? 'dev' : profile.trim();
    if (_profile == p) return;
    _profile = p;
    await load(profile: p);
  }

  /// OPS 발급 clientKey는 `kck_<ext>_<rand>` 형식. sentinel/평문/오염값을 걸러낸다.
  static bool looksLikeOpsClientKey(String k) => k.trim().startsWith('kck_');

  /// 저장/수신된 clientKey를 정규화: 유효한 OPS 키가 아니면 빈 값(미바인딩)으로 처리.
  /// 'sip-local' 같은 sentinel을 실제 키로 오용해 OPS 401 루프에 빠지는 것을 원천 차단하고,
  /// 과거에 오염 저장된 단말도 다음 기동 시 자가복구한다.
  static String normalizeClientKey(String? raw) =>
      looksLikeOpsClientKey(raw ?? '') ? raw!.trim() : '';

  Future<ClientAuthState> load({String? profile}) async {
    final p = profile ?? _profile;
    _profile = p;
    try {
      var ext = await _secure.read(_kExt(p));
      var key = await _secure.read(_kKey(p));
      var sipPw = await _secure.read(_kSip(p));
      var metaRaw = await _secure.read(_kState(p));
      // migrate legacy global keys once (dev only)
      if (ext == null && key == null && metaRaw == null && p == 'dev') {
        ext = await _secure.read('client.auth.extension');
        key = await _secure.read('client.auth.key');
        sipPw = await _secure.read('client.auth.sip_password');
        metaRaw = await _secure.read('client.auth.state');
        if (ext != null || key != null || metaRaw != null || sipPw != null) {
          await _secure.write(_kExt(p), ext ?? '');
          if (key != null && key.isNotEmpty) await _secure.write(_kKey(p), key);
          if (sipPw != null && sipPw.isNotEmpty) await _secure.write(_kSip(p), sipPw);
          if (metaRaw != null) await _secure.write(_kState(p), metaRaw);
        }
      }
      ext ??= '';
      key = normalizeClientKey(key);
      sipPw ??= '';
      ClientAuthStatus status = ClientAuthStatus.unauthenticated;
      int fail = 0;
      String? lastVerifiedAt;
      if (metaRaw != null && metaRaw.isNotEmpty) {
        final meta = jsonDecode(metaRaw) as Map<String, dynamic>;
        status = ClientAuthStatus.values.firstWhere(
          (e) => e.name == (meta['status'] as String?),
          orElse: () => ClientAuthStatus.unauthenticated,
        );
        fail = (meta['failCount'] as num?)?.toInt() ?? 0;
        lastVerifiedAt = meta['lastVerifiedAt'] as String?;
      }
      if (ext.isEmpty || key.isEmpty) {
        status = ClientAuthStatus.unauthenticated;
      }
      if (fail >= ClientAuthState.maxFailCount &&
          status != ClientAuthStatus.verified) {
        status = ClientAuthStatus.unauthenticated;
      }
      _state = ClientAuthState(
        authExtension: ext,
        clientKey: key,
        sipPassword: sipPw,
        status: status,
        failCount: fail.clamp(0, ClientAuthState.maxFailCount),
        lastVerifiedAt: lastVerifiedAt,
      );
    } catch (e) {
      AppLogger.instance.w('ClientAuthStore load 실패(profile=$p): $e');
      _state = ClientAuthState.empty();
    }
    return _state;
  }

  Future<void> _persist() async {
    await _secure.write(_kExt(), _state.authExtension);
    if (_state.clientKey.isEmpty) {
      await _secure.delete(_kKey());
    } else {
      await _secure.write(_kKey(), _state.clientKey);
    }
    if (_state.sipPassword.isEmpty) {
      await _secure.delete(_kSip());
    } else {
      await _secure.write(_kSip(), _state.sipPassword);
    }
    await _secure.write(
      _kState(),
      jsonEncode({
        'status': _state.status.name,
        'failCount': _state.failCount,
        'lastVerifiedAt': _state.lastVerifiedAt,
      }),
    );
  }

  /// 새 입력 적용(Enter 검증 전): 값 교체 + 미검증 상태 전환
  Future<ClientAuthState> applyInput({
    required String extension,
    required String clientKey,
    String? sipPassword,
  }) async {
    _state = _state.copyWith(
      authExtension: extension.trim(),
      clientKey: clientKey.trim(),
      sipPassword: (sipPassword ?? _state.sipPassword).trim(),
      status: ClientAuthStatus.verifying,
      clearError: true,
    );
    await _persist();
    return _state;
  }

  Future<ClientAuthState> markVerifying() async {
    _state =
        _state.copyWith(status: ClientAuthStatus.verifying, clearError: true);
    await _persist();
    return _state;
  }

  Future<ClientAuthState> markVerified() async {
    _state = _state.copyWith(
      status: ClientAuthStatus.verified,
      failCount: 0,
      lastVerifiedAt: DateTime.now().toUtc().toIso8601String(),
      clearError: true,
    );
    await _persist();
    AppLogger.instance
        .i('OPS client auth verified ext=${_state.authExtension}');
    return _state;
  }

  /// 인증된 contacts fetch로 얻은 바인딩 내선의 SIP 비밀번호를 secure store에 영속.
  /// 상태(verified 등)는 유지하고 값만 갱신한다. 빈 값이면 무시(다른 내선 비번은 대상 아님).
  Future<ClientAuthState> setSipPassword(String? value) async {
    final v = (value ?? '').trim();
    if (v.isEmpty || v == _state.sipPassword) return _state;
    _state = _state.copyWith(sipPassword: v);
    await _persist();
    AppLogger.instance.i('SIP 비밀번호 동기화 저장 ext=${_state.authExtension}');
    return _state;
  }

  Future<ClientAuthState> markLocalVerified({String? reason}) async {
    _state = _state.copyWith(
      status: ClientAuthStatus.localVerified,
      failCount: 0,
      lastVerifiedAt: DateTime.now().toUtc().toIso8601String(),
      lastError: reason,
    );
    await _persist();
    AppLogger.instance
        .i('OPS client auth local-verified (offline) ext=${_state.authExtension}');
    return _state;
  }

  /// 검증 실패: 횟수 증가, 10회 도달 시 로컬 인증정보(키/내선) 초기화
  Future<ClientAuthState> markFailed({String? reason}) async {
    final nextFail =
        (_state.failCount + 1).clamp(0, ClientAuthState.maxFailCount);
    if (nextFail >= ClientAuthState.maxFailCount) {
      _state = ClientAuthState(
        authExtension: _state.authExtension,
        clientKey: _state.clientKey,
        sipPassword: _state.sipPassword,
        status: ClientAuthStatus.unauthenticated,
        failCount: ClientAuthState.maxFailCount,
        lastError: reason ?? '인증 실패가 반복되었습니다. 키/내선/SIP 비밀번호는 유지됩니다.',
      );
      await _persist();
      AppLogger.instance.w('OPS client auth locked (credentials kept)');
      return _state;
    }
    _state = _state.copyWith(
      status: ClientAuthStatus.unauthenticated,
      failCount: nextFail,
      lastError: reason,
    );
    await _persist();
    AppLogger.instance.w('OPS client auth failed count=$nextFail');
    return _state;
  }

  /// 정책 초기화: 인증 내선·OPS 키·SIP 비밀번호 초기화(서버 무변경)
  Future<ClientAuthState> resetAuth({String? reason}) async {
    final keepFailNote =
        reason?.contains('10회') == true ? ClientAuthState.maxFailCount : 0;
    _state = ClientAuthState(
      authExtension: '',
      clientKey: '',
      sipPassword: '',
      status: ClientAuthStatus.unauthenticated,
      failCount: 0,
      lastError: reason,
    );
    if (keepFailNote == ClientAuthState.maxFailCount) {
      _state = _state.copyWith(failCount: ClientAuthState.maxFailCount);
    }
    await _persist();
    AppLogger.instance.i('OPS client auth locally reset (key/extension/sip-password)');
    return _state;
  }
}
