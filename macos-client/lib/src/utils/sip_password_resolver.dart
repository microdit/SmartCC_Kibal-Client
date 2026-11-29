/// PRD/DEV SIP 비밀번호 결정 규칙을 UI 없이 검증 가능하도록 분리한 순수 함수.
///
/// 우선순위: 설정 수동 입력 > OPS 주소록 sipPassword > DEV devQuickAccounts(PRD 제외).
/// PRD에서는 devQuickAccounts를 절대 쓰지 않고, OPS clientKey를 SIP 비밀번호로
/// 사용하지 않는다(33639cc7). 모든 소스가 비면 null을 반환해 호출부가 명시적
/// 실패(SIP 비밀번호 미동기화)로 처리하게 한다 — 잘못된 비번으로 401을 내지 않는다.
class SipPasswordResolver {
  /// env: 'prd'/'dev'/'test' 등. devQuick 폴백은 PRD가 아닐 때만 허용.
  /// devQuickAccounts: DEV 전용 확장→비번 매핑(PRD에서는 무시).
  static String? resolve({
    required String env,
    required String manualSipPassword,
    String? directorySipPassword,
    String? extension,
    Map<String, String>? devQuickAccounts,
  }) {
    final manual = manualSipPassword.trim();
    if (manual.isNotEmpty) return manual;

    final dir = (directorySipPassword ?? '').trim();
    if (dir.isNotEmpty) return dir;

    if (env.toLowerCase() != 'prd') {
      final quick = devQuickAccounts?[extension] ?? '';
      return quick.isEmpty ? null : quick;
    }
    return null; // PRD: devQuick/clientKey 폴백 금지
  }
}
