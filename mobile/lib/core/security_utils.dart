// 119 약물스캔 — 보안 유틸 (v2.25 보안성검토 조치 · 버전 유지)
// · API 키 · 토큰 마스킹: 오류 메시지 · 화면 · 로그로 비밀값이 새지 않게 원천 차단
// · 외부 통신 주소 검증: 외부 도메인은 HTTPS만 허용, 사용자가 직접 입력한 내부망/로컬 AI 사설 IP만 HTTP 예외
// · 식약처 낱알 이미지 허용 호스트 검증: 비인가 외부 서버로 이미지 요청(비콘) 차단
// · Gemini 모델명 형식 검증: URL 경로 조작(../ · ? · # 등) 방지
// · AI 응답 문자열 정제: 제어문자 제거 · 최대 길이 제한

/// 마스킹된 비밀값 자리표시자
const String redactedPlaceholder = '***';

final RegExp _aiZaKey = RegExp(r'AIza[0-9A-Za-z_\-]{8,}');
final RegExp _bearerToken =
    RegExp(r'Bearer\s+[^\s,;"\x27<>]{4,}', caseSensitive: false);
final RegExp _querySecret = RegExp(
    r'([?&](?:key|api_key|apikey|access_token|token)=)[^&\s"\x27<>]+',
    caseSensitive: false);
final RegExp _kvSecret = RegExp(
  r'((?:api[_-]?key|key|token|secret|password|passwd|authorization)\b\s*[:=]\s*["\x27]?)[^\s"\x27,;}{]+',
  caseSensitive: false,
);
final RegExp _prefixedToken = RegExp(
    r'\b(?:sk|pk|ghp|gho|ghu|ghs|ghr|glpat|xoxb|xoxp)[-_][A-Za-z0-9_\-]{8,}\b');
final RegExp _controlChars = RegExp(r'[\x00-\x1F\x7F]');
final RegExp _whitespaceRun = RegExp(r'\s+');

/// 화면 · 로그에 넣을 문자열을 한 줄로 정리하고 최대 길이로 자른다.
String sanitizeInline(String text, {int max = 200}) {
  var s = text
      .replaceAll(_controlChars, ' ')
      .replaceAll(_whitespaceRun, ' ')
      .trim();
  if (s.length > max) s = '${s.substring(0, max)}…';
  return s;
}

/// 오류 메시지 · 로그에 남은 API 키 · 토큰 · 비밀번호를 `***`로 가린다.
/// · [explicitSecrets]에 현재 설정의 키 값을 넘기면 형태와 무관하게 정확히 그 값도 가린다.
String redactSecrets(String text,
    {Iterable<String> explicitSecrets = const [], int max = 220}) {
  var s = text;
  for (final secret in explicitSecrets) {
    final t = secret.trim();
    if (t.length < 3) continue;
    s = s.replaceAll(t, redactedPlaceholder);
    final encoded = Uri.encodeQueryComponent(t);
    if (encoded != t) s = s.replaceAll(encoded, redactedPlaceholder);
  }
  s = s.replaceAllMapped(_bearerToken, (_) => 'Bearer $redactedPlaceholder');
  s = s.replaceAllMapped(
      _querySecret, (m) => '${m.group(1)}$redactedPlaceholder');
  s = s.replaceAllMapped(_kvSecret, (m) => '${m.group(1)}$redactedPlaceholder');
  s = s.replaceAll(_aiZaKey, redactedPlaceholder);
  s = s.replaceAll(_prefixedToken, redactedPlaceholder);
  return sanitizeInline(s, max: max);
}

/// 사설 · 로컬 호스트인지 판정한다 (RFC1918 사설 IPv4 · 루프백 · IPv6 ULA/링크로컬 · localhost).
/// · 사용자가 직접 입력하는 내부망 · 로컬 AI 서버만 평문 HTTP를 허용하기 위한 기준.
/// · v2.29: 클라우드 메타데이터 대역(169.254.0.0/16) · 0.0.0.0 · 끝점 호스트(127.0.0.1. 등)를 안전하게 처리.
bool isPrivateOrLocalHost(String rawHost) {
  var host = rawHost.trim().toLowerCase();
  if (host.startsWith('[') && host.endsWith(']')) {
    host = host.substring(1, host.length - 1);
  }
  // 끝점(FQDN) 표기 — '127.0.0.1.'·'localhost.' 같은 형태도 같은 호스트로 정규화한다.
  while (host.endsWith('.')) {
    host = host.substring(0, host.length - 1);
  }
  if (host.isEmpty) return false;
  if (host == 'localhost' ||
      host.endsWith('.localhost') ||
      host.endsWith('.local')) {
    return true;
  }
  if (host.contains(':')) {
    // IPv6
    if (host == '::1') return true;
    if (host == '::') return false;
    if (host.startsWith('::ffff:')) {
      return isPrivateOrLocalHost(host.substring(7));
    }
    // fc00::/7 (ULA) · fe80::/10 (link-local)
    if (host.startsWith('fc') || host.startsWith('fd')) return true;
    if (host.startsWith('fe8') ||
        host.startsWith('fe9') ||
        host.startsWith('fea') ||
        host.startsWith('feb')) {
      return true;
    }
    return false;
  }
  final parts = host.split('.');
  if (parts.length != 4) return false;
  final octets = <int>[];
  for (final p in parts) {
    if (p.isEmpty || !RegExp(r'^\d{1,3}$').hasMatch(p)) return false;
    final n = int.parse(p);
    if (n < 0 || n > 255) return false;
    octets.add(n);
  }
  // v2.29 — 0.0.0.0/8은 로컬 서버 주소로 보지 않는다.
  if (octets[0] == 0) return false;
  // v2.29 — 169.254.0.0/16(클라우드 메타데이터 대역)은 내부망 AI 서버로 허용하지 않는다.
  if (octets[0] == 169 && octets[1] == 254) return false;
  if (octets[0] == 127) return true; // 127.0.0.0/8 루프백
  if (octets[0] == 10) return true; // 10.0.0.0/8
  if (octets[0] == 172 && octets[1] >= 16 && octets[1] <= 31) {
    return true; // 172.16.0.0/12
  }
  if (octets[0] == 192 && octets[1] == 168) return true; // 192.168.0.0/16
  return false;
}

/// 외부 AI 서버로 허용할 수 있는 주소인지 검증한다.
/// · HTTPS: 허용 (TLS)
/// · HTTP: 사설 · 로컬 호스트만 허용 (사용자가 직접 입력한 내부망/로컬 AI 서버 예외)
bool isAllowedHttpEndpoint(Uri uri) {
  if (uri.host.trim().isEmpty) return false;
  if (uri.isScheme('https')) return true;
  if (uri.isScheme('http')) return isPrivateOrLocalHost(uri.host);
  return false;
}

/// 스킴이 없는 사용자 입력 주소에 붙일 기본 스킴을 고른다.
/// · 사설 · 로컬 호스트는 http, 외부 도메인은 https.
String inferSchemeForLocalHost(String raw) {
  final probe = Uri.tryParse('http://${raw.trim()}');
  final host = probe?.host ?? '';
  return isPrivateOrLocalHost(host) ? 'http' : 'https';
}

/// 식약처(MFDS) 공식 낱알 이미지 도메인만 네트워크 이미지로 허용한다.
/// · 로컬 DB · 저장 파일이 변조돼도 임의 외부 서버로 요청(비콘)이 나가지 않게 한다.
bool isAllowedPillImageUrl(String rawUrl) {
  final uri = Uri.tryParse(rawUrl.trim());
  if (uri == null) return false;
  return uri.isScheme('https') && uri.host.toLowerCase() == 'nedrug.mfds.go.kr';
}

/// Gemini 모델명으로 안전한 형식인지 검사한다. 부적절하면 null.
/// · `models/` 접두사는 허용하고, 영문 · 숫자 · `.` · `_` · `-`만 허용 (경로 조작 · 쿼리 주입 차단).
String? validGeminiModelName(String raw) {
  var m = raw.trim();
  if (m.startsWith('models/')) m = m.substring('models/'.length);
  if (m.isEmpty || m.length > 64) return null;
  return RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]*$').hasMatch(m) ? m : null;
}
