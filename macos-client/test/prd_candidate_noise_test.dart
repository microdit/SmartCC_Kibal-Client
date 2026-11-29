import 'package:flutter_test/flutter_test.dart';
import 'package:macos_client/src/utils/server_config.dart';

void main() {
  group('ServerConfigService.prdNoiseCandidate (PRD-only DEV/TEST 배제)', () {
    test('PRD에서 .5 DEV 호스트는 noise', () {
      expect(
          ServerConfigService.prdNoiseCandidate(
              'http://192.168.11.5:8091/api/client-logs'),
          isTrue);
    });

    test('PRD에서 TEST 포트(18088/18091)와 sipPort 15060은 noise', () {
      expect(ServerConfigService.prdNoiseCandidate('ws://192.168.11.5:18088/ws'),
          isTrue);
      expect(ServerConfigService.prdNoiseCandidate('http://192.168.11.2:18091'),
          isTrue);
      expect(ServerConfigService.prdNoiseCandidate('http://x:15060'), isTrue);
    });

    test('PRD 정상 호스트(.2)는 noise 아님', () {
      expect(
          ServerConfigService.prdNoiseCandidate('http://192.168.11.2:8091'),
          isFalse);
      expect(ServerConfigService.prdNoiseCandidate('ws://192.168.11.2:8088/ws'),
          isFalse);
    });

    test('.50/.30 오배치 없음(정규식 바운더리)', () {
      expect(
          ServerConfigService.prdNoiseCandidate('http://192.168.11.50:8091'),
          isFalse);
      expect(
          ServerConfigService.prdNoiseCandidate('http://192.168.11.30:8091'),
          isFalse);
    });

    test('PRD가 아니면 폴백 후보 유지(prdOnly=false)', () {
      expect(
          ServerConfigService.prdNoiseCandidate('http://192.168.11.5:8091',
              prdOnly: false),
          isFalse);
    });
  });
}
