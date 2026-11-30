import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'app.dart';
import 'src/providers/sip_provider.dart';
import 'src/providers/media_provider.dart';
import 'src/utils/app_logger.dart';
import 'src/utils/app_run_location.dart';
import 'src/utils/client_auth_state.dart';
import 'src/utils/fixed_config_db.dart';
import 'src/utils/remote_log_forwarder.dart';
import 'src/utils/server_config.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await AppLogger.instance.init();
  AppLogger.instance.hookGlobalErrors();
  // DMG/마운트 볼륨 실행 감지: 볼륨 분리 시 SIGBUS 크래시를 예방하기 위해 설치 안내.
  final guidance = AppRunLocation.guidance(Platform.resolvedExecutable);
  if (guidance.isNotEmpty) {
    AppLogger.instance.w(guidance);
  }
  await FixedConfigDb.instance.load();
  AppLogger.setLiveLogDirectory(FixedConfigDb.instance.liveLogPath);
  await ConnectionProfileStore.instance.load();
  final selectedProfile = ConnectionProfileStore.instance.selected.name;
  await ClientAuthStore.instance().setActiveProfile(selectedProfile);
  final auth = await ClientAuthStore.instance().load(profile: selectedProfile);
  if (auth.authExtension.isNotEmpty || auth.clientKey.isNotEmpty) {
    ServerConfigService.instance.updateClientCredentials(
      clientKey: auth.clientKey,
      clientExtension: auth.authExtension,
    );
  }

  // 로그 자동 수집: 로컬 app.log와 동일한 라인을 OPS 콘솔로 실시간 배출.
  // 로그인 성공 시 내선 번호(extension)와 도메인이 갱신된다.
  // 사용자 설정(remote-log-settings.json)의 모드/서버 주소를 따른다.
  unawaited(RemoteLogForwarder.instance.start());
  if (auth.authExtension.isNotEmpty) {
    RemoteLogForwarder.instance.onLogin(
      extension: auth.authExtension,
      domain: ServerConfigService.instance.current.sipDomain,
    );
  }

  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => SipProvider()),
        ChangeNotifierProvider(create: (_) => MediaProvider()),
      ],
      child: const KibalApp(),
    ),
  );
}
