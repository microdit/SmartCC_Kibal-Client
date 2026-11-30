/// 연락처 "연결" 행위를 결정하는 순수 로직 (dial-out 규약 고정·UI/장치 없이 검증).
///
/// 재설계 규칙: 단말은 **바인딩 회선 1개만 등록**하고, 연락처/회의 "연결"은
/// 그 등록된 세션으로 target에 INVITE를 건다(dial-out). 따라서 **상대(연락처)의
/// SIP 비밀번호를 절대 요구하지 않는다.** 상대 로그인은 규약 이탈로 제거.
enum ContactConnectAction {
  /// bound 세션이 이미 등록됨 → 바로 target로 발신(ROUTING /call 또는 /conference)
  dialOut,
  /// bound 미등록 → 먼저 자기 회선 등록 후 발신(상대 비번 불요)
  ensureBoundThenDial,
  /// 통화 중 → 새 발신 보류(사용자 안내)
  blockedInCall,
  /// 인증 자체가 안 됨 → 설정 화면 유도
  needAuth,
}

class ContactConnectPolicy {
  /// 상대 내선으로 로그인하지 않으므로 대상 비밀번호는 항상 불필요 — 불변식.
  static const bool requiresPeerPassword = false;

  static ContactConnectAction decide({
    required bool authenticated,
    required bool boundRegistered,
    required bool inCall,
  }) {
    if (!authenticated) return ContactConnectAction.needAuth;
    if (inCall) return ContactConnectAction.blockedInCall;
    return boundRegistered
        ? ContactConnectAction.dialOut
        : ContactConnectAction.ensureBoundThenDial;
  }

  /// 회의실 여부로 목적지 라우팅 결정(/conference vs /call).
  static String routeFor(bool isRoom) => isRoom ? '/conference' : '/call';
}
