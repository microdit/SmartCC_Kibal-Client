import 'package:flutter_test/flutter_test.dart';
import 'package:macos_client/src/utils/contact_connect_policy.dart';

void main() {
  group('ContactConnectPolicy (dial-out 규약)', () {
    test('연결은 절대 상대 비밀번호를 요구하지 않는다(불변식)', () {
      expect(ContactConnectPolicy.requiresPeerPassword, isFalse);
    });

    test('미인증 → needAuth', () {
      expect(
        ContactConnectPolicy.decide(
            authenticated: false, boundRegistered: false, inCall: false),
        ContactConnectAction.needAuth,
      );
    });

    test('bound 등록+비통화 → dialOut(상대 로그인/비번 없이 발신)', () {
      expect(
        ContactConnectPolicy.decide(
            authenticated: true, boundRegistered: true, inCall: false),
        ContactConnectAction.dialOut,
      );
    });

    test('bound 미등록 → ensureBoundThenDial(자기 회선만 등록)', () {
      expect(
        ContactConnectPolicy.decide(
            authenticated: true, boundRegistered: false, inCall: false),
        ContactConnectAction.ensureBoundThenDial,
      );
    });

    test('통화 중 → blockedInCall', () {
      expect(
        ContactConnectPolicy.decide(
            authenticated: true, boundRegistered: true, inCall: true),
        ContactConnectAction.blockedInCall,
      );
    });

    test('라우팅: 회의실= /conference, 일반= /call', () {
      expect(ContactConnectPolicy.routeFor(true), '/conference');
      expect(ContactConnectPolicy.routeFor(false), '/call');
    });
  });
}
