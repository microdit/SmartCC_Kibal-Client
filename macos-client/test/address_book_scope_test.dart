import 'package:flutter_test/flutter_test.dart';
import 'package:macos_client/src/utils/address_book_cache.dart';

void main() {
  group('AddressBookCache 스코프(오염 잔존 차단)', () {
    test('scopeFor = profile@domain', () {
      expect(AddressBookCache.scopeFor('prd', '192.168.11.2'),
          'prd@192.168.11.2');
      expect(AddressBookCache.scopeFor('', ''), '-@-');
    });

    test('DEV→PRD 전환 시 스코프 불일치 → 캐시 무효(폐기 대상)', () {
      expect(
          AddressBookCache.matchesScope('dev@192.168.11.5', 'prd@192.168.11.2'),
          isFalse);
    });

    test('스코프 없음(구버전 잔존 캐시)도 불일치 처리', () {
      expect(AddressBookCache.matchesScope('', 'prd@192.168.11.2'), isFalse);
      expect(AddressBookCache.matchesScope(null, 'prd@192.168.11.2'), isFalse);
    });

    test('같은 스코프만 유효', () {
      expect(
          AddressBookCache.matchesScope('prd@192.168.11.2', 'prd@192.168.11.2'),
          isTrue);
    });
  });
}
