import 'package:flutter_test/flutter_test.dart';
import 'package:macos_client/src/utils/client_auth_state.dart';

void main() {
  group('ClientAuthStore.normalizeClientKey (sentinel/오염 키 차단)', () {
    test('OPS 키(kck_)만 유효로 인정', () {
      expect(ClientAuthStore.looksLikeOpsClientKey('kck_1104_4KtXyz'), isTrue);
      expect(ClientAuthStore.normalizeClientKey('kck_1104_4KtXyz'),
          'kck_1104_4KtXyz');
    });

    test('sip-local sentinel은 빈 값(미바인딩)으로 정규화 → 401 루프 원천 차단', () {
      expect(ClientAuthStore.looksLikeOpsClientKey('sip-local'), isFalse);
      expect(ClientAuthStore.normalizeClientKey('sip-local'), '');
    });

    test('빈/null은 빈 값', () {
      expect(ClientAuthStore.normalizeClientKey(''), '');
      expect(ClientAuthStore.normalizeClientKey(null), '');
    });

    test('평문/임의 문자열은 무효화(자가복구)', () {
      expect(ClientAuthStore.normalizeClientKey('hunter2'), '');
      expect(ClientAuthStore.normalizeClientKey('  '), '');
    });
  });
}
