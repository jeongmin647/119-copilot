// 119 약물스캔 — 식약처 낱알 DB 검색 · 유사문자 보정 · 외형/분할선 매칭 · 확신도 판정.
// tmp_119/pill_db.py (v2.0)의 순수 로직을 Flutter/Dart로 그대로 이식한 파일입니다.
// v2.21: 혼동 문자 그룹 확장(H↔N↔M · E↔F · C↔G · U↔V · P↔R) · AI 오인식 1글자 치환 자동 보정 지원.
// Flutter 위젯/플러그인 의존성 없음 → `dart test`로 단독 검증 가능.

import 'dart:convert';
import 'dart:io' show gzip;
import 'dart:typed_data';

import 'guidelines_data.dart';

const int pillDbResultMax = 100;
const int pillDbResultPageSize = 20;

class PillItem {
  final String itemSeq; // 식약처 품목기준코드 (내장 DB에는 비어 있음 · 북마크 중복 판정에 사용)
  final String itemName;
  final String colorClass1;
  final String colorClass2;
  final String printFront;
  final String printBack;
  final String className;
  final String drugShape;
  final String chart;
  final String formCodeName;
  final String itemImage;
  final String lineFront;
  final String lineBack;

  // 검색 성능을 위한 사전 계산 필드 (pill_db.py의 _pf_norm 등과 동일)
  final String pfNorm;
  final String pbNorm;
  final String pfSim;
  final String pbSim;
  final String nameNorm;
  final String c1;
  final String c2;
  final String colorAll;
  final String formAll;
  final String lineAll;

  // v2.21 — 각인 원문에 '분할선' 문자가 들어 있는지 (예: 'H분할선3' → true, 'H3' → false)
  // 분할선 유무에 따른 정렬 우선순위 판정에 쓴다.
  final bool pfLineWord;
  final bool pbLineWord;

  // v2.29 — 대조 조건 메모 (예: '식약처 조건 일치 (분홍) · 분할선 일치')
  // · 예전에는 공유 DB 항목에 직접 덮어써 다른 탭·다중 스캔 결과가 섞였다.
  //   v2.29부터는 final + [withMatchedNote] 복사본으로 결과마다 격리한다.
  final String matchedNote;

  PillItem._({
    required this.itemSeq,
    required this.itemName,
    required this.colorClass1,
    required this.colorClass2,
    required this.printFront,
    required this.printBack,
    required this.className,
    required this.drugShape,
    required this.chart,
    required this.formCodeName,
    required this.itemImage,
    required this.lineFront,
    required this.lineBack,
    required this.pfNorm,
    required this.pbNorm,
    required this.pfSim,
    required this.pbSim,
    required this.nameNorm,
    required this.c1,
    required this.c2,
    required this.colorAll,
    required this.formAll,
    required this.lineAll,
    required this.pfLineWord,
    required this.pbLineWord,
    this.matchedNote = '',
  });

  /// v2.29 — 검색 결과 항목마다 대조 메모를 따로 가진 방어 복사본 (원본 DB 항목은 건드리지 않는다).
  PillItem withMatchedNote(String note) => PillItem._(
        itemSeq: itemSeq,
        itemName: itemName,
        colorClass1: colorClass1,
        colorClass2: colorClass2,
        printFront: printFront,
        printBack: printBack,
        className: className,
        drugShape: drugShape,
        chart: chart,
        formCodeName: formCodeName,
        itemImage: itemImage,
        lineFront: lineFront,
        lineBack: lineBack,
        pfNorm: pfNorm,
        pbNorm: pbNorm,
        pfSim: pfSim,
        pbSim: pbSim,
        nameNorm: nameNorm,
        c1: c1,
        c2: c2,
        colorAll: colorAll,
        formAll: formAll,
        lineAll: lineAll,
        pfLineWord: pfLineWord,
        pbLineWord: pbLineWord,
        matchedNote: note,
      );

  factory PillItem.fromJson(Map<String, dynamic> j) {
    final itemName = _asString(j['ITEM_NAME']);
    final printFront = _asString(j['PRINT_FRONT']);
    final printBack = _asString(j['PRINT_BACK']);
    final c1 = _asString(j['COLOR_CLASS1']);
    final c2 = _asString(j['COLOR_CLASS2']);
    final chart = _asString(j['CHART']);
    final formCodeName = _asString(j['FORM_CODE_NAME']);
    final lineFront = _asString(j['LINE_FRONT']);
    final lineBack = _asString(j['LINE_BACK']);
    return PillItem._(
      itemSeq: _asString(j['ITEM_SEQ']),
      itemName: itemName,
      colorClass1: c1,
      colorClass2: c2,
      printFront: printFront,
      printBack: printBack,
      className: _asString(j['CLASS_NAME']),
      drugShape: _asString(j['DRUG_SHAPE']),
      chart: chart,
      formCodeName: formCodeName,
      itemImage: _asString(j['ITEM_IMAGE']),
      lineFront: lineFront,
      lineBack: lineBack,
      pfNorm: cleanImprintKey(printFront),
      pbNorm: cleanImprintKey(printBack),
      pfSim: toSimilarImprint(printFront),
      pbSim: toSimilarImprint(printBack),
      nameNorm: itemName.replaceAll(RegExp(r'\s+'), '').toLowerCase(),
      c1: c1,
      c2: c2,
      colorAll: '$c1 $c2 $chart',
      formAll: '$formCodeName $chart',
      lineAll: '$lineFront $lineBack',
      pfLineWord: printFront.contains('분할선'),
      pbLineWord: printBack.contains('분할선'),
    );
  }
}

String _asString(dynamic v) => v == null ? '' : v.toString();

/// assets/pills_db.json.gz 바이트를 gzip 해제 → JSON 파싱 → PillItem 목록으로 만든다.
/// (Flutter 앱에서는 Isolate.run 안에서 호출해 UI가 멈추지 않는다.)
List<PillItem> decodePillDbGz(Uint8List gzBytes) {
  final jsonStr = utf8.decode(gzip.decode(gzBytes));
  final raw = jsonDecode(jsonStr);
  final out = <PillItem>[];
  if (raw is List) {
    for (final e in raw) {
      if (e is Map<String, dynamic>) {
        out.add(PillItem.fromJson(e));
      } else if (e is Map) {
        out.add(PillItem.fromJson(Map<String, dynamic>.from(e)));
      }
    }
  }
  return out;
}

String cleanImprintKey(String? text) {
  if (text == null || text.isEmpty) return '';
  final s = text.replaceAll('분할선', '');
  return s.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9가-힣]'), '');
}

String toSimilarImprint(String? text) {
  final cleaned = cleanImprintKey(text);
  if (cleaned.isEmpty) return '';
  final buf = StringBuffer();
  for (final r in cleaned.runes) {
    final ch = String.fromCharCode(r);
    switch (ch) {
      case '0':
        buf.write('O');
        break;
      case '1':
        buf.write('I');
        break;
      case 'L':
        buf.write('I');
        break;
      case '5':
        buf.write('S');
        break;
      case '8':
        buf.write('B');
        break;
      case '2':
      case 'Z':
        buf.write('Z');
        break;
      // v2.21 — H↔N↔M · E↔F · C↔G · U↔V · P↔R 혼동 그룹 추가
      // (v2.23 6↔9 · M↔W는 confusableCharGroups 기반 1탭 제안·자동 보정에서만 쓰고, 대표문자 변환은 기존 유지)
      case 'N':
      case 'M':
      case 'H':
        buf.write('H');
        break;
      case 'F':
      case 'E':
        buf.write('E');
        break;
      case 'G':
      case 'C':
        buf.write('C');
        break;
      case 'V':
      case 'U':
        buf.write('U');
        break;
      case 'R':
      case 'P':
        buf.write('P');
        break;
      default:
        buf.write(ch);
    }
  }
  return buf.toString();
}

/// 유사문자 혼동 그룹 (0↔O · 1↔I↔L · 8↔B · 5↔S · 2↔Z · H↔N↔M · E↔F · C↔G · U↔V · P↔R · 6↔9 · M↔W)
const Map<String, List<String>> confusableCharGroups = {
  '0': ['O'],
  'O': ['0'],
  '1': ['I', 'L'],
  'I': ['1', 'L'],
  'L': ['1', 'I'],
  '8': ['B'],
  'B': ['8'],
  '5': ['S'],
  'S': ['5'],
  '2': ['Z'],
  'Z': ['2'],
  // v2.21 — H↔N↔M · E↔F · C↔G · U↔V · P↔R
  // v2.23 — M↔W · 6↔9 추가
  'H': ['N', 'M'],
  'N': ['H', 'M'],
  'M': ['H', 'N', 'W'],
  'W': ['M'],
  '6': ['9'],
  '9': ['6'],
  'E': ['F'],
  'F': ['E'],
  'C': ['G'],
  'G': ['C'],
  'U': ['V'],
  'V': ['U'],
  'P': ['R'],
  'R': ['P'],
};

/// 유사문자 혼동 그룹 표시용 범례 (v2.23 — 6↔9 · M↔W 포함)
const String confusableLegend =
    '0↔O/1↔I↔L/5↔S/8↔B/2↔Z/H↔N↔M/E↔F/C↔G/U↔V/P↔R/6↔9/M↔W';

/// 1탭 유사 각인 보정 제안 한 건 (유사문자를 실제 DB 각인으로 바꾸어 본 유효 변형).
class ImprintSuggestion {
  final String front;
  final String back;
  final int totalCount;
  final bool isStrictMatch;

  const ImprintSuggestion({
    required this.front,
    required this.back,
    required this.totalCount,
    required this.isStrictMatch,
  });

  /// 화면 표시용 각인 (한쪽만 있으면 그 각인, 양쪽이면 '앞 / 뒤')
  String get label {
    if (front.isNotEmpty && back.isNotEmpty) return '$front / $back';
    return front.isNotEmpty ? front : back;
  }
}

/// v2.21 — 한 글자만 혼동 그룹 문자로 바꾼 후보 각인 (원본 제외 · 위치·그룹 순서 유지)
/// · AI가 잘못 읽은 각인을 1글자씩 치환해 자동 재검색할 때 쓴다 (예: NVR → HVR).
List<String> singleCharConfusableVariants(String s, {int maxVariants = 24}) {
  if (s.isEmpty) return const [];
  final out = <String>[];
  final seen = <String>{};
  final chars = s.split('');
  for (var i = 0; i < chars.length; i++) {
    final orig = chars[i];
    for (final alt in confusableCharGroups[orig] ?? const <String>[]) {
      if (alt == orig) continue;
      chars[i] = alt;
      final v = chars.join();
      if (v != s && seen.add(v)) {
        out.add(v);
        if (out.length >= maxVariants) return out;
      }
    }
    chars[i] = orig;
  }
  return out;
}

/// 한쪽 각인에서 유사문자 위치를 바꾸어 만드는 변형 후보 (원본 제외 · 바뀐 글자 수가 적은 순)
List<String> _confusableVariants(String s, {int maxVariants = 24}) {
  if (s.isEmpty) return const [];
  final positions = <int>[];
  for (var i = 0; i < s.length; i++) {
    if (confusableCharGroups.containsKey(s[i])) positions.add(i);
  }
  if (positions.isEmpty) return const [];

  final out = <String>[];
  final seen = <String>{};
  bool dfs(int startPos, int remainingChanges, List<String> chars) {
    if (remainingChanges == 0) {
      final v = chars.join();
      if (v != s && seen.add(v)) out.add(v);
      return out.length >= maxVariants;
    }
    for (var pi = startPos; pi < positions.length; pi++) {
      final idx = positions[pi];
      final orig = chars[idx];
      for (final alt in confusableCharGroups[orig] ?? const <String>[]) {
        if (alt == orig) continue;
        chars[idx] = alt;
        if (dfs(pi + 1, remainingChanges - 1, chars)) {
          chars[idx] = orig;
          return true;
        }
        chars[idx] = orig;
      }
    }
    return false;
  }

  for (var k = 1; k <= positions.length; k++) {
    if (dfs(0, k, s.split(''))) break;
  }
  return out;
}

int _charDiffCount(String a, String b) {
  if (a == b) return 0;
  final n = a.length < b.length ? a.length : b.length;
  var d = (a.length - b.length).abs();
  for (var i = 0; i < n; i++) {
    if (a[i] != b[i]) d++;
  }
  return d;
}

/// 사용자가 입력한 앞·뒤 각인에서 유사문자(0↔O, 1↔I↔L, 8↔B, 5↔S, 2↔Z, H↔N↔M, E↔F, C↔G, U↔V, P↔R)를
/// 실제 DB 각인으로 바꾸어 본 유효한 변형을 최대 [limit]개 찾는다.
///
/// · DB 각인에 '정확히' 들어맞는 변형만 제안한다 (유사문자 보정에만 의존하는 변형 제외).
/// · 현재 선택된 색상·모양·제형·분할선 조건을 함께 적용한 결과 건수를 담는다.
/// · 바뀐 글자 수가 적은 순, 같으면 결과가 적고 구체적인 순으로 정렬한다.
List<ImprintSuggestion> suggestConfusableImprints(
  List<PillItem> db, {
  String frontTxt = '',
  String backTxt = '',
  String? color,
  String? shape,
  String? form,
  String? line,
  String? color2,
  int limit = 3,
}) {
  if (db.isEmpty || limit <= 0) return const [];
  final fNorm = cleanImprintKey(frontTxt);
  final bNorm = cleanImprintKey(backTxt);
  if (fNorm.isEmpty && bNorm.isEmpty) return const [];

  final fList = fNorm.isEmpty
      ? const <String>['']
      : <String>[fNorm, ..._confusableVariants(fNorm)];
  final bList = bNorm.isEmpty
      ? const <String>['']
      : <String>[bNorm, ..._confusableVariants(bNorm)];

  // 원본 제외 · 한쪽만 바꾼 후보를 먼저, 양쪽 동시 변형은 가까운 것만 (최대 60쌍)
  const maxPairs = 60;
  final pairs = <List<String>>[];
  for (var i = 1; i < fList.length && pairs.length < maxPairs; i++) {
    pairs.add(<String>[fList[i], bNorm]);
  }
  for (var j = 1; j < bList.length && pairs.length < maxPairs; j++) {
    pairs.add(<String>[fNorm, bList[j]]);
  }
  for (var i = 1; i < fList.length && pairs.length < maxPairs; i++) {
    for (var j = 1; j < bList.length && pairs.length < maxPairs; j++) {
      pairs.add(<String>[fList[i], bList[j]]);
    }
  }
  if (pairs.isEmpty) return const [];

  // 1차: DB 각인에 정확히 들어맞는 변형만 빠르게 걸러낸다.
  final exactCandidates = <_SuggestionCandidate>[];
  for (final pair in pairs) {
    final vf = pair[0];
    final vb = pair[1];
    final targets = <String>[if (vf.isNotEmpty) vf, if (vb.isNotEmpty) vb];
    var hits = 0;
    for (final item in db) {
      final pf = item.pfNorm;
      final pb = item.pbNorm;
      var ok = true;
      for (final t in targets) {
        final inFront = pf.isNotEmpty && pf.contains(t);
        final inBack = pb.isNotEmpty && pb.contains(t);
        if (!inFront && !inBack) {
          ok = false;
          break;
        }
      }
      if (ok) hits++;
    }
    if (hits == 0) continue;
    exactCandidates.add(_SuggestionCandidate(
      front: vf,
      back: vb,
      exactHits: hits,
      diff: _charDiffCount(fNorm, vf) + _charDiffCount(bNorm, vb),
    ));
  }
  if (exactCandidates.isEmpty) return const [];
  exactCandidates.sort((a, b) {
    if (a.diff != b.diff) return a.diff.compareTo(b.diff);
    if (a.exactHits != b.exactHits) return a.exactHits.compareTo(b.exactHits);
    return 0;
  });

  // 2차: 실제 검색(외형 조건 포함)을 돌려 결과 건수를 채운다.
  final out = <ImprintSuggestion>[];
  for (final cand in exactCandidates) {
    if (out.length >= limit) break;
    final res = searchLocalPillDb(
      db,
      frontTxt: cand.front,
      backTxt: cand.back,
      color: color,
      shape: shape,
      form: form,
      line: line,
      color2: color2,
    );
    if (res.totalCount == 0) continue;
    if (out.any((s) => s.front == cand.front && s.back == cand.back)) continue;
    out.add(ImprintSuggestion(
      front: cand.front,
      back: cand.back,
      totalCount: res.totalCount,
      isStrictMatch: res.isStrictMatch,
    ));
  }
  return out;
}

class _SuggestionCandidate {
  final String front;
  final String back;
  final int exactHits;
  final int diff;

  const _SuggestionCandidate({
    required this.front,
    required this.back,
    required this.exactHits,
    required this.diff,
  });
}

String simplifyDrugKeyword(String name) {
  var s = name.split('(').first.trim();
  s = s
      .replaceAll(
        RegExp(
          r'\s*[0-9.]+\s*(밀리그램|밀리그람|그램|그람|밀리리터|마이크로그램|mg|g|ml|mcg).*$',
          caseSensitive: false,
        ),
        '',
      )
      .trim();
  final shortened = s
      .replaceFirst(
        RegExp(r'(프로텍트정|장용정|이알서방정|서방정|구강붕해정|츄어블정|연질캡슐|경질캡슐|정|캡슐|산|액)$'),
        '',
      )
      .trim();
  return shortened.length >= 2 ? shortened : s;
}

/// 색·모양·제형처럼 필터로 쓰는 조건값을 정규화한다.
/// 빈값 · '모름'/'확인 안 함' 계열 · 선택지에 없는 값은 null(= 필터하지 않음)로 돌려준다.
String? normalizeVisualCondition(String? value, List<String> options) {
  if (value == null) return null;
  final s = value.trim();
  if (s.isEmpty) return null;
  if (unknownStateLabels.contains(s) || unknownStateLabels.contains(s.toLowerCase())) {
    return null;
  }
  if (!options.contains(s)) return null;
  return s;
}

/// 분할선 입력값 정규화. '없음(확인된 홈 없음)'과 '모름(확인 불가)'을 구분한다.
String? normalizeLineValue(String? value) {
  if (value == null) return null;
  final s = value.trim();
  if (s.isEmpty) return null;
  final low = s.toLowerCase();
  if (low == 'none' || low == 'no' || low == 'x') return lineNone;
  if (s.startsWith('없음') ||
      s.startsWith('무지') ||
      s == '무' ||
      s == '민무늬' ||
      s == '각인없음') {
    return lineNone;
  }
  if (s.startsWith('모름') ||
      unknownStateLabels.contains(s) ||
      unknownStateLabels.contains(low)) {
    return lineUnknown;
  }
  if (s == '+형' || s == '+' || s == '십자' || s == '십자분할선' || s == '(+)형' || s == '십자홈') {
    return '+형';
  }
  if (s == '-형' ||
      s == '-' ||
      s == '/' ||
      s == '일자' ||
      s == '일자분할선' ||
      s == '(-)형' ||
      s == '가로분할선' ||
      s == '세로분할선') {
    return '-형';
  }
  if (s == '기타') return '기타';
  if (s == '분할선있음') return '분할선있음';
  if (s.contains('+')) return '+형';
  if (s.contains('-')) return '-형';
  return lineUnknown;
}

/// v2.23 — AI가 추정한 약품명(nameHint)이 이 후보 약 이름과 맞는지 (웹앱 '추정 약품명 일치'와 같은 기준)
bool nameHintMatchesItem(PillItem item, String nameHint) {
  final keys = _hintKeysOf(nameHint);
  if (keys.isEmpty) return false;
  return keys.any(item.nameNorm.contains);
}

/// v2.23 — AI 1차 판독 필드별 다수결 (웹앱 majority_pick 이식 · 최대 3회 재판독 결과 합치기)
/// · v2.29: 빈 문자열·공백만 있는 값은 투표에서 제외해 실제 판독값을 덮어쓰지 못하게 한다.
///   비교는 앞뒤 공백 제거 + 영문 소문자 정규화 기준으로 하고, 표시는 원래 표기를 돌려준다.
/// · 과반(2표 이상)이 있으면 그 값, 과반이 없으면 [tieFallback]을 돌려준다.
///   단, tieFallback이 빈 문자열이고 실제 값이 있으면 실제 값을 돌려준다.
T majorityPick<T>(List<T> values, T tieFallback) {
  final valid = <T>[];
  for (final v in values) {
    if (v == null) continue;
    if (v is String && v.trim().isEmpty) continue;
    valid.add(v);
  }
  if (valid.isEmpty) return tieFallback;
  final counts = <String, int>{};
  final canonical = <String, T>{};
  for (final v in valid) {
    final k = v is String ? v.trim().toLowerCase() : '$v';
    counts[k] = (counts[k] ?? 0) + 1;
    canonical.putIfAbsent(k, () => (v is String ? v.trim() : v) as T);
  }
  var best = 0;
  for (final c in counts.values) {
    if (c > best) best = c;
  }
  if (best >= 2) {
    for (final v in valid) {
      final k = v is String ? v.trim().toLowerCase() : '$v';
      if (counts[k] == best) return canonical[k] as T;
    }
  }
  if (tieFallback is String && tieFallback.trim().isEmpty) return valid.first;
  return tieFallback;
}

/// v2.23 — AI 1차 판독이 불확실해 자동 재판독(2회 추가 · 최대 3회 다수결)이 필요한지 (웹앱 is_low_confidence_reading 이식)
/// 낮은 확신으로 보는 경우:
///   - 앞·뒤 각인이 모두 없음
///   - 분할선이 모름/미기재
///   - 색·모양·제형이 모두 모름(정규화 값이 모두 null)
///   - DB 후보 0건
///   - DB 후보 6건 이상이면서 추정 약품명이 후보와 일치하지 않음
bool isLowConfidenceAiReading({
  required String frontImprint,
  required String backImprint,
  String? line,
  String? color,
  String? shape,
  String? form,
  int? dbTotal,
  List<PillItem>? dbItems,
  String nameHint = '',
}) {
  if (frontImprint.trim().isEmpty && backImprint.trim().isEmpty) return true;
  final ln = normalizeLineValue(line);
  if (ln == null || ln == lineUnknown) return true;
  if (color == null && shape == null && form == null) return true;
  if (dbTotal != null) {
    if (dbTotal == 0) return true;
    if (dbTotal >= 6) {
      final items = (dbItems ?? const <PillItem>[]).take(20).toList();
      final nameMatched = (nameHint.trim().isNotEmpty &&
              items.any((it) => nameHintMatchesItem(it, nameHint))) ||
          items.any((it) => it.matchedNote.contains('추정 약품명 일치'));
      if (!nameMatched) return true;
    }
  }
  return false;
}

class ImprintInputs {
  final String front;
  final String back;
  final String? effectiveLine;

  const ImprintInputs({
    required this.front,
    required this.back,
    required this.effectiveLine,
  });
}

/// 앞·뒤 각인 원문을 정리하고, 각인 대신 '분할선/없음'을 적은 경우 분할선을 추론한다.
ImprintInputs normalizeImprintInputs(
  String? frontRaw,
  String? backRaw,
  String? selectedLine,
) {
  final selectedLineNorm = normalizeLineValue(selectedLine);
  String? inferredLine =
      (selectedLineNorm != null && selectedLineNorm != lineUnknown) ? selectedLineNorm : null;
  final cleaned = <String>[];

  for (final raw in [frontRaw ?? '', backRaw ?? '']) {
    final val = raw.trim();
    if (val.isEmpty) {
      cleaned.add('');
      continue;
    }

    if (val == '분할선' ||
        val == '분할선있음' ||
        val == '분할선 있음' ||
        val == '일자분할선' ||
        val == '일자' ||
        val == '-' ||
        val == '-형' ||
        val == '(-)형' ||
        val == '/') {
      inferredLine ??= (val.contains('분할선') ? '분할선있음' : '-형');
      cleaned.add('');
    } else if (val == '십자분할선' || val == '십자' || val == '+' || val == '+형' || val == '(+)형') {
      inferredLine ??= '+형';
      cleaned.add('');
    } else if (val == '없음' || val == '무' || val == '민무늬' || val == '각인없음') {
      inferredLine ??= '없음';
      cleaned.add('');
    } else {
      if (inferredLine == null) {
        if (val.contains('+')) {
          inferredLine = '+형';
        } else if (val.contains('-') || val.contains('/')) {
          inferredLine = '-형';
        }
      }
      final merged = val.replaceAll(RegExp(r'[\-/·•\s]+'), '').toUpperCase();
      cleaned.add(merged);
    }
  }

  final effectiveLine = inferredLine ?? selectedLineNorm;
  return ImprintInputs(
    front: cleaned[0],
    back: cleaned[1],
    effectiveLine: effectiveLine,
  );
}

/// 뒷면에 '각인 없음'을 직접 입력했는지 (미입력과 구별)
bool isBackMarkedNone(String? backRaw) {
  final v = (backRaw ?? '').trim();
  return v == '없음' || v == '무' || v == '민무늬' || v == '각인없음';
}

bool? calcMfdsLineMatch(PillItem item, String? lineVal) {
  final ln = normalizeLineValue(lineVal);
  if (ln == null || ln == lineUnknown) return null;
  final linesCombined = '${item.lineFront} ${item.lineBack}';
  if (ln == lineNone) {
    return !linesCombined.contains('+') && !linesCombined.contains('-');
  }
  if (ln == '+형') return linesCombined.contains('+');
  if (ln == '-형') return linesCombined.contains('-');
  if (ln == '기타') {
    return linesCombined.trim().isNotEmpty &&
        !linesCombined.contains('+') &&
        !linesCombined.contains('-');
  }
  if (ln == '분할선있음') return linesCombined.contains('+') || linesCombined.contains('-');
  return null;
}

List<String> calcMfdsVisualHits(
  PillItem item,
  String? colorValRaw,
  String? shapeValRaw,
  String? formValRaw,
  String? lineValRaw, {
  String? color2ValRaw,
}) {
  var colorVal = normalizeVisualCondition(colorValRaw, colorOptions);
  var color2Val = normalizeVisualCondition(color2ValRaw, colorOptions);
  if (color2Val != null && color2Val == colorVal) color2Val = null;
  final shapeVal = normalizeVisualCondition(shapeValRaw, shapeOptions);
  final formVal = normalizeVisualCondition(formValRaw, formOptions);
  final lineVal = normalizeLineValue(lineValRaw);

  final hits = <String>[];
  if (colorVal != null) {
    final synonyms = colorSynonymMap[colorVal] ?? [colorVal];
    if (synonyms.any(
      (s) => item.c1.contains(s) || item.c2.contains(s) || item.colorAll.contains(s),
    )) {
      hits.add(colorVal);
    }
  }
  if (color2Val != null) {
    final synonyms2 = colorSynonymMap[color2Val] ?? [color2Val];
    if (synonyms2.any(
      (s) => item.c1.contains(s) || item.c2.contains(s) || item.colorAll.contains(s),
    )) {
      hits.add(color2Val);
    }
  }

  if (shapeVal != null) {
    final itemShape = item.drugShape;
    if (shapeVal == '마름모' && (itemShape == '마름모' || itemShape == '마름모형')) {
      hits.add('마름모');
    } else if (shapeVal == itemShape) {
      hits.add(shapeVal);
    }
  }

  if (formVal != null) {
    final formText = item.formAll;
    if (formVal == '정제' && formText.contains('정') && !formText.contains('캡슐')) {
      hits.add('정제');
    } else if (formVal == '경질' && formText.contains('경질')) {
      hits.add('경질');
    } else if (formVal == '연질' && formText.contains('연질')) {
      hits.add('연질');
    } else if (formVal == '기타' &&
        !formText.contains('정') &&
        !formText.contains('경질') &&
        !formText.contains('연질')) {
      hits.add('기타');
    }
  }

  if (lineVal != null && lineVal != lineUnknown) {
    final linesCombined = item.lineAll;
    if (lineVal == lineNone &&
        !linesCombined.contains('+') &&
        !linesCombined.contains('-')) {
      hits.add('분할선없음');
    } else if (lineVal == '분할선있음' &&
        (linesCombined.contains('+') || linesCombined.contains('-'))) {
      hits.add('분할선');
    } else if (lineVal == '+형' && linesCombined.contains('+')) {
      hits.add('+형');
    } else if (lineVal == '-형' && linesCombined.contains('-')) {
      hits.add('-형');
    } else if (lineVal == '기타' &&
        linesCombined.trim().isNotEmpty &&
        !linesCombined.contains('+') &&
        !linesCombined.contains('-')) {
      hits.add('기타');
    }
  }

  return hits;
}

class PillSearchResult {
  final List<PillItem> items;
  final bool isStrictMatch;
  final int totalCount;

  const PillSearchResult({
    required this.items,
    required this.isStrictMatch,
    required this.totalCount,
  });
}

/// v2.24 — 부분점수(소프트 매칭) 점수 계산.
/// 엄격 일치(색·보조색·모양·제형이 모두 일치) 후보가 하나도 없을 때,
/// 맞은 외형 항목(색·보조색·모양·제형)마다 1점씩 주고 AI 확신도(0~1)를 가산한다.
/// · 확신도 0.85 이상 +2점 · 0.60 이상 +1점 (최대 2점)
/// · AI 확신도는 판독 1건 전체에 대한 값이라 후보 간 순위를 바꾸지는 않지만,
///   부분 일치가 얼마나 믿을 만한지('소프트 점수')를 한 숫자로 모아 정렬·보고에 쓴다.
int calcSoftMatchScore({
  required int visualHits,
  double? aiConfidence,
}) {
  final conf = aiConfidence == null ? 0.0 : aiConfidence.clamp(0.0, 1.0).toDouble();
  final bonus = conf >= 0.85 ? 2 : (conf >= 0.60 ? 1 : 0);
  return visualHits + bonus;
}

class _Scored {
  final PillItem item;
  final int nameBoost;
  final int rank;
  final int lineWordPenalty; // v2.21 — 분할선 유무에 따른 정렬 보정 (0 = 우선, 1 = 후순위)
  final int softScore; // v2.24 — 부분점수 (외형 일치 항목 수 + AI 확신도 가산)
  final int linePenalty;
  final int order;
  // v2.29 — 대조 조건 메모. 공유 PillItem을 건드리지 않고 반환 시점에 복사본에만 채운다.
  final String note;

  const _Scored(this.item, this.nameBoost, this.rank, this.lineWordPenalty, this.softScore,
      this.linePenalty, this.order, this.note);
}

/// v2.24 — 동점 정렬 보정.
///  · 각인 일치 rank(완전 일치 > 접두 > 포함 > 유사문자)를 이름 유사도(nameBoost)보다 위로 올린다.
///  · 엄격 일치가 깨진 결과에서는 부분점수(softScore)가 높은 후보를 위로 올린다.
///  · v2.23까지 동점 시 앞에 두던 nameLen(짧은 이름 우선)은 임상 근거가 없어 제거하고 DB 순서로 돌린다.
int _cmpScored(_Scored a, _Scored b) {
  if (a.rank != b.rank) return a.rank.compareTo(b.rank);
  if (a.softScore != b.softScore) return b.softScore.compareTo(a.softScore);
  if (a.lineWordPenalty != b.lineWordPenalty) return a.lineWordPenalty.compareTo(b.lineWordPenalty);
  if (a.nameBoost != b.nameBoost) return a.nameBoost.compareTo(b.nameBoost);
  if (a.linePenalty != b.linePenalty) return a.linePenalty.compareTo(b.linePenalty);
  return a.order.compareTo(b.order);
}

List<String> _hintKeysOf(String? nameHint) {
  final hintKeys = <String>[];
  final hintRaw = (nameHint ?? '').replaceAll(RegExp(r'\s+'), '').toLowerCase();
  if (hintRaw.isNotEmpty && !const {'없음', 'none', 'null', '-'}.contains(hintRaw)) {
    final hintShort =
        simplifyDrugKeyword(nameHint ?? '').replaceAll(RegExp(r'\s+'), '').toLowerCase();
    for (final hk in [hintShort, hintRaw]) {
      if (hk.isNotEmpty && !const {'없음', 'none', 'null'}.contains(hk) && !hintKeys.contains(hk)) {
        hintKeys.add(hk);
      }
    }
  }
  return hintKeys;
}

int _nameHintBoost(PillItem item, List<String> hintKeys) {
  if (hintKeys.isEmpty) return 1;
  final nm = item.nameNorm;
  return hintKeys.any(nm.contains) ? 0 : 1;
}

/// 식약처 낱알 DB 검색 (pill_db.py search_local_pill_db 이식)
/// · v2.21: 각인 정규화 시 '분할선' 문자를 제거한 형태(예: H분할선3 → H3)로도 매칭하고,
///   분할선 조건에 따라 정렬 우선순위를 조정한다.
///   - 분할선 있음(-형/+형/기타) 선택: 실제 분할선이 있거나 DB 각인에 '분할선'이 포함된 약을 상위로
///   - 분할선 없음/미선택: 순수 각인 일치(H3)를 상위로, '분할선' 제거 보정 일치(H분할선3)는 하위로
PillSearchResult searchLocalPillDb(
  List<PillItem> db, {
  String frontTxt = '',
  String backTxt = '',
  String? color,
  String? shape,
  String? form,
  String? line,
  String nameHint = '',
  String? color2,
  bool allowSimilar = true,
  double? aiConfidence, // v2.24 — 부분점수(소프트 매칭)의 AI 확신도 가산용 (0~1)
}) {
  if (db.isEmpty) {
    return const PillSearchResult(items: [], isStrictMatch: false, totalCount: 0);
  }

  final colorVal = normalizeVisualCondition(color, colorOptions);
  var color2Val = normalizeVisualCondition(color2, colorOptions);
  if (color2Val != null && color2Val == colorVal) color2Val = null;
  final shapeVal = normalizeVisualCondition(shape, shapeOptions);
  final formVal = normalizeVisualCondition(form, formOptions);
  final lineNorm = normalizeLineValue(line);

  final fNorm = cleanImprintKey(frontTxt);
  final bNorm = cleanImprintKey(backTxt);
  final targets = <String>[
    if (fNorm.isNotEmpty) fNorm,
    if (bNorm.isNotEmpty) bNorm,
  ];

  final fSim = toSimilarImprint(frontTxt);
  final bSim = toSimilarImprint(backTxt);
  final simTargets = <String>[
    if (fSim.isNotEmpty) fSim,
    if (bSim.isNotEmpty) bSim,
  ];

  final selectedVisCount = [colorVal, color2Val, shapeVal, formVal].where((x) => x != null).length;
  final hintKeys = _hintKeysOf(nameHint);
  // v2.21 — 분할선 '있음' 계열(-형/+형/기타/분할선있음)을 선택했는지
  final prefersImprintLineWord =
      lineNorm != null && lineNorm != lineUnknown && lineNorm != lineNone;

  final strictMatches = <_Scored>[];
  final fallbackMatches = <_Scored>[];
  var order = 0;

  bool allMatch(List<String> ts, List<String> ss) => ts.every((t) => ss.any((s) => s.contains(t)));

  /// 모든 target이 '분할선' 문자가 없는 원문 각인에서 직접 일치했는지
  /// (true = 순수 각인 일치, false = '분할선' 제거 보정에 의존한 일치)
  bool allPureMatch(List<String> ts, List<String> ss, List<bool> ssLineWord) {
    for (final t in ts) {
      var foundPure = false;
      for (var i = 0; i < ss.length; i++) {
        if (ss[i].contains(t) && !ssLineWord[i]) {
          foundPure = true;
          break;
        }
      }
      if (!foundPure) return false;
    }
    return true;
  }

  for (final item in db) {
    final idx = order++;
    final pf = item.pfNorm;
    final pb = item.pbNorm;
    final sides = <String>[
      if (pf.isNotEmpty) pf,
      if (pb.isNotEmpty) pb,
    ];
    final sideLineWords = <bool>[
      if (pf.isNotEmpty) item.pfLineWord,
      if (pb.isNotEmpty) item.pbLineWord,
    ];
    final pfS = item.pfSim;
    final pbS = item.pbSim;
    final simSides = <String>[
      if (pfS.isNotEmpty) pfS,
      if (pbS.isNotEmpty) pbS,
    ];
    final simSideLineWords = <bool>[
      if (pfS.isNotEmpty) item.pfLineWord,
      if (pbS.isNotEmpty) item.pbLineWord,
    ];

    if (targets.isNotEmpty) {
      final exactSub = allMatch(targets, sides);
      final simSub = allowSimilar && !exactSub && allMatch(simTargets, simSides);
      if (!exactSub && !simSub) continue;
      final pureMatch = exactSub
          ? allPureMatch(targets, sides, sideLineWords)
          : allPureMatch(simTargets, simSides, simSideLineWords);

      int rank;
      if (exactSub) {
        if (fNorm.isNotEmpty &&
            bNorm.isNotEmpty &&
            ((fNorm == pf && bNorm == pb) || (fNorm == pb && bNorm == pf))) {
          rank = 0;
        } else if (targets.length == 1 && sides.contains(targets[0])) {
          rank = 0;
        } else if (targets.every((t) => sides.any((s) => s.startsWith(t)))) {
          rank = 1;
        } else {
          rank = 2;
        }
      } else {
        rank = 3;
      }

      final hits = calcMfdsVisualHits(item, colorVal, shapeVal, formVal, null, color2ValRaw: color2Val);
      final lineHit = calcMfdsLineMatch(item, lineNorm);
      final linePenalty = lineHit == null ? 0 : (lineHit ? 0 : 1);
      final nameBoost = _nameHintBoost(item, hintKeys);
      // v2.21 — 분할선 유무에 따른 정렬 우선순위
      final imprintLineWord = item.pfLineWord || item.pbLineWord;
      final lineWordPenalty = prefersImprintLineWord
          ? ((lineHit == true || imprintLineWord) ? 0 : 1)
          : (pureMatch ? 0 : 1);

      final notes = <String>[];
      if (rank == 3) notes.add('유사문자 보정 일치($confusableLegend)');
      if (hits.isNotEmpty) notes.add('식약처 조건 일치 (${hits.join(', ')})');
      if (lineHit == true) notes.add('분할선 일치');
      if (nameBoost == 0) notes.add('추정 약품명 일치');
      final noteStr = notes.join(' · ');

      final scored = _Scored(
        item,
        nameBoost,
        rank,
        lineWordPenalty,
        calcSoftMatchScore(visualHits: hits.length, aiConfidence: aiConfidence),
        linePenalty,
        idx,
        noteStr,
      );
      if (selectedVisCount > 0 && hits.length == selectedVisCount) {
        strictMatches.add(scored);
      }
      fallbackMatches.add(scored);
    } else {
      if (selectedVisCount == 0) continue;
      final hits = calcMfdsVisualHits(item, colorVal, shapeVal, formVal, null, color2ValRaw: color2Val);
      if (hits.length == selectedVisCount) {
        final lineHit = calcMfdsLineMatch(item, lineNorm);
        final linePenalty = lineHit == null ? 0 : (lineHit ? 0 : 1);
        final nameBoost = _nameHintBoost(item, hintKeys);
        final parts = <String>['식약처 조건 일치 (${hits.join(', ')})'];
        if (lineHit == true) parts.add('분할선 일치');
        if (nameBoost == 0) parts.add('추정 약품명 일치');
        strictMatches.add(_Scored(
          item,
          nameBoost,
          0,
          0,
          calcSoftMatchScore(visualHits: hits.length, aiConfidence: aiConfidence),
          linePenalty,
          idx,
          parts.join(' · '),
        ));
      }
    }
  }

  if (strictMatches.isNotEmpty) {
    strictMatches.sort(_cmpScored);
    final total = strictMatches.length;
    final items = strictMatches
        .take(pillDbResultMax)
        .map((e) => e.item.withMatchedNote(e.note))
        .toList();
    return PillSearchResult(items: items, isStrictMatch: true, totalCount: total);
  }

  fallbackMatches.sort(_cmpScored);
  final total = fallbackMatches.length;
  final items = fallbackMatches
      .take(pillDbResultMax)
      .map((e) => e.item.withMatchedNote(e.note))
      .toList();
  return PillSearchResult(items: items, isStrictMatch: false, totalCount: total);
}

class NameSearchResult {
  final List<PillItem> items;
  final int totalCount;

  /// v2.26 — 정확(정규화) 일치 0건 뒤 유사 이름 1글자 오독 보정으로 찾은 결과인지
  /// (호출부는 이 값이 true면 절대 '이름 일치'로 표시하지 않고 '유사 이름 · 확인 필요'로 표시한다)
  final bool similarName;

  const NameSearchResult({required this.items, required this.totalCount, this.similarName = false});
}

class _NameScored {
  final PillItem item;
  final int rank;
  final int nameLen;
  final int order;

  const _NameScored(this.item, this.rank, this.nameLen, this.order);
}

int _cmpName(_NameScored a, _NameScored b) {
  if (a.rank != b.rank) return a.rank.compareTo(b.rank);
  if (a.nameLen != b.nameLen) return a.nameLen.compareTo(b.nameLen);
  return a.order.compareTo(b.order);
}

/// 약품명·성분명 부분 일치 검색. 반환 개수 상한을 limit으로 조절할 수 있다.
NameSearchResult searchDrugByName(List<PillItem> db, String drugQuery, {int limit = 4}) {
  if (db.isEmpty) {
    return const NameSearchResult(items: [], totalCount: 0);
  }
  final qFull = drugQuery.replaceAll(RegExp(r'\s+'), '').toLowerCase();
  final qShort = simplifyDrugKeyword(drugQuery).replaceAll(RegExp(r'\s+'), '').toLowerCase();
  final keywords = qFull == qShort ? [qFull] : [qFull, qShort];

  final matched = <_NameScored>[];
  var order = 0;
  for (final kw in keywords) {
    if (kw.isEmpty) continue;
    for (final item in db) {
      final nm = item.nameNorm;
      if (nm.contains(kw)) {
        matched.add(_NameScored(item, nm.startsWith(kw) ? 0 : 1, nm.length, order++));
      }
    }
    if (matched.isNotEmpty) break;
  }
  matched.sort(_cmpName);
  return NameSearchResult(
    items: matched.take(limit).map((e) => e.item).toList(),
    totalCount: matched.length,
  );
}

/// v2.27 — 수동 '약품명 검색' 탭 통합 검색.
///   처방전 [searchDrugNameByRules] 와 같은 매칭 규칙(영문 약자 ↔ 한글 발음 표기 · 용량 단위 통일 ·
///   용량 우선 정렬 · 정확 일치 0건일 때만 유사 이름 1글자 보정)을 쓰면서,
///   기존 일반 부분 일치(검색어 그대로 + 제형·용량을 뗀 키워드) 결과도 합집합으로 유지한다.
///   · similarName=true 면 호출부는 절대 '이름 일치'로 표시하지 않고 '유사 이름 · 확인 필요'(주황)로 표시한다.
NameSearchResult searchDrugNameMatch(List<PillItem> db, String query, {int limit = 40}) {
  final raw = query.trim();
  if (raw.isEmpty || db.isEmpty) return const NameSearchResult(items: [], totalCount: 0);
  // 합집합·건수 계산을 정확히 하기 위해 내부 스캔 상한은 DB 전체 크기로 둔다(25,551건 · contains 스캔 수준).
  final scanLimit = db.length < 40 ? 40 : db.length;
  final exact = _searchDrugNameExact(db, raw, scanLimit: scanLimit);
  if (exact == null) {
    // v2.26 — 정확(정규화) 일치가 0건일 때만 유사 이름 1글자 오독 보정 (항상 similarName=true)
    return _searchRxDrugNameFuzzy(db, raw, limit: limit);
  }
  var merged = exact.result.items;
  if (exact.query != raw) {
    // v2.27 — 기존 일반 검색(검색어 그대로 + 제형/용량을 뗀 키워드) 결과를 합집합으로 유지
    final plain = searchDrugByName(db, raw, limit: scanLimit);
    if (plain.items.isNotEmpty) {
      final seen = Set<PillItem>.identity()..addAll(exact.result.items);
      final union = <PillItem>[...exact.result.items];
      for (final it in plain.items) {
        if (seen.add(it)) union.add(it);
      }
      merged = union;
    }
  }
  return _rerankRxCandidates(raw, NameSearchResult(items: merged, totalCount: merged.length), limit);
}

/// Python search_local_drug_by_name과 동일한 기본 4건 반환 래퍼.
/// (하위 호환 시그니처 유지 · v2.27 내부는 처방전과 같은 규칙의 통합 검색 [searchDrugNameMatch])
List<PillItem> searchLocalDrugByName(List<PillItem> db, String drugQuery) =>
    searchDrugNameMatch(db, drugQuery, limit: 4).items;

// ───────────────────────── v2.26 처방전 약품명 정규화 · 영문 약자 · 유사 이름 보정 ─────────────────────────
// v2.27 — ai_db_match.dart 에서 이 파일(pill_engine.dart)로 이전해 처방전·약품명 검색 탭이 같은 규칙을 공유한다.
//         (ai_db_match.dart → pill_engine.dart 단방향 import 유지 · 순환 import 없음)

/// v2.26 — 영문 알파벳 한 글자 → 한글 발음 표기
/// (PMS→피엠에스 · SK→에스케이 · JW→제이더블유 · HK→에이치케이 · LG→엘지 · GC→지씨 · CJ→씨제이 ·
///  GS→지에스 · KR→케이알 · DR→디알 · CKD→씨케이디 · HD→에이치디 · DB→디비 · BN→비엔 · MS→엠에스 · CM→씨엠 등)
const Map<String, String> rxLatinLetterToKorean = {
  'a': '에이', 'b': '비', 'c': '씨', 'd': '디', 'e': '이', 'f': '에프',
  'g': '지', 'h': '에이치', 'i': '아이', 'j': '제이', 'k': '케이', 'l': '엘',
  'm': '엠', 'n': '엔', 'o': '오', 'p': '피', 'q': '큐', 'r': '알', 's': '에스',
  't': '티', 'u': '유', 'v': '브이', 'w': '더블유', 'x': '엑스', 'y': '와이', 'z': '제트',
};

/// v2.26 — 한글 발음 표기 → 영문 알파벳 한 글자 (역변환 · 긴 표기부터 검사)
const Map<String, String> rxKoreanLetterToLatin = {
  '에이': 'a', '비': 'b', '씨': 'c', '디': 'd', '이': 'e', '에프': 'f',
  '지': 'g', '에이치': 'h', '아이': 'i', '제이': 'j', '케이': 'k', '엘': 'l',
  '엠': 'm', '엔': 'n', '오': 'o', '피': 'p', '큐': 'q', '알': 'r', '에스': 's',
  '티': 't', '유': 'u', '브이': 'v', '더블유': 'w', '엑스': 'x', '와이': 'y', '제트': 'z',
};

/// 긴 한글 표기부터 매칭하기 위한 정렬 목록 (에이치 > 에이 > 이)
final List<String> _rxKoreanLetterKeys = rxKoreanLetterToLatin.keys.toList()
  ..sort((a, b) => b.length.compareTo(a.length));

/// v2.26 — 일반 글자 변환으로 표현되지 않는 영문 약자 ↔ 한글 표기 예외
const Map<String, String> _rxSpecialLatinAbbrevToKorean = {
  'ktg': '케이티앤지',
};
const Map<String, String> _rxSpecialKoreanAbbrevToLatin = {
  '케이티앤지': 'ktg',
  '케이티지': 'ktg',
};

/// v2.26 — 괄호 성분명 제거 · 공백 제거 · 소문자 · 기호 제거 · 용량 단위 통일(밀리그람→밀리그램, mg→밀리그램)
String _normalizeRxBase(String s) {
  var x = s.split('(').first.trim().toLowerCase();
  x = x.replaceAll(RegExp(r'\s+'), '');
  x = x.replaceAll('&', ''); // KT&G → ktg
  x = x.replaceAll('밀리그람', '밀리그램');
  x = x.replaceAll('마이크로그람', '마이크로그램');
  // dart의 replaceAll은 $1 그룹 치환을 하지 않으므로 replaceAllMapped로 바꾼다.
  x = x.replaceAllMapped(RegExp(r'([0-9.]+)(mg|㎎)'), (m) => '${m[1]}밀리그램');
  x = x.replaceAllMapped(RegExp(r'([0-9.]+)(mcg|㎍)'), (m) => '${m[1]}마이크로그램');
  x = x.replaceAllMapped(RegExp(r'([0-9.]+)(ml|㎖)'), (m) => '${m[1]}밀리리터');
  x = x.replaceAllMapped(RegExp(r'([0-9.]+)g'), (m) => '${m[1]}그램');
  return x;
}

/// 약품명 비교용 정규화: 괄호 성분명 제거 · 공백 제거 · 소문자 · 용량 단위 통일(밀리그람→밀리그램, mg→밀리그램)
/// v2.26 — 영문 약자(알파벳 연속)를 한글 발음 표기로 자동 변환 (PMS→피엠에스, pms→피엠에스, KT&G→케이티앤지).
String normalizeRxDrugName(String s) {
  var x = _normalizeRxBase(s);
  x = x.replaceAllMapped(RegExp(r'[a-z]+'), (m) {
    final run = m.group(0)!;
    final special = _rxSpecialLatinAbbrevToKorean[run];
    if (special != null) return special;
    final buf = StringBuffer();
    for (var i = 0; i < run.length; i++) {
      final c = run[i];
      buf.write(rxLatinLetterToKorean[c] ?? c);
    }
    return buf.toString();
  });
  return x;
}

/// v2.26 — 영문 약자 ↔ 한글 표기를 같은 기준으로 비교하기 위한 정규 키
/// · 한글 발음 표기 연속 2글자 이상(피엠에스·에스케이·엘지 등)을 영문으로 되돌리고 영문은 소문자로 유지한다.
///   'PMS리스페리돈정 0.5mg' · 'pms 리스페리돈정 0.5mg' · '피엠에스리스페리돈정0.5밀리그램' → 같은 키
String rxCanonicalNameKey(String s) {
  var x = _normalizeRxBase(s);
  _rxSpecialKoreanAbbrevToLatin.forEach((ko, en) {
    if (x.contains(ko)) x = x.replaceAll(ko, en);
  });
  final out = StringBuffer();
  var i = 0;
  while (i < x.length) {
    var j = i;
    final latin = StringBuffer();
    while (j < x.length) {
      String? matched;
      for (final k in _rxKoreanLetterKeys) {
        if (x.startsWith(k, j)) {
          matched = k;
          break;
        }
      }
      if (matched == null) break;
      latin.write(rxKoreanLetterToLatin[matched]);
      j += matched.length;
    }
    if (latin.length >= 2) {
      out.write(latin.toString());
      i = j;
    } else if (j > i) {
      // 1글자짜리 발음 표기는 원문 유지 (에이·에이치 같은 표기를 쪼개지 않는다)
      out.write(x.substring(i, j));
      i = j;
    } else {
      out.write(x[i]);
      i += 1;
    }
  }
  return out.toString();
}

/// v2.27 — 정규 키에서 용량 표기(예: 0.5밀리그램 · 16/12.5밀리그램 · 5%)와 제형 접미사(정·캡슐 등)를 뗀 핵심 키
/// (용량 없이 약품명만 적은 검색어도 유사 이름 보정에서 비교하기 위해)
String _rxCoreMatchKey(String canonicalKey) {
  var x = canonicalKey.replaceAll(
    RegExp(r'\d+(?:\.\d+)?(?:/\d+(?:\.\d+)?)?(?:밀리그램|마이크로그램|밀리리터|그램|%)'),
    '',
  );
  x = _stripFormWords(x);
  return x;
}

/// v2.27 — DB 목록별 정규 키 캐시 (25,551건을 매번 변환하지 않는다)
class _RxNameKeySet {
  final List<String> canonical;
  final List<String> canonicalStripped;
  final List<String> canonicalCore;

  /// v2.29 — 정확 일치 O(1) 조회용: 정규 키 → DB 인덱스 목록
  final Map<String, List<int>> exactByCanonical;

  const _RxNameKeySet(
    this.canonical,
    this.canonicalStripped,
    this.canonicalCore,
    this.exactByCanonical,
  );
}

final Expando<_RxNameKeySet> _rxNameKeyCache = Expando<_RxNameKeySet>('rxNameKeys');

_RxNameKeySet _rxNameKeysOf(List<PillItem> db) {
  final cached = _rxNameKeyCache[db];
  if (cached != null) return cached;
  final canonical = <String>[];
  final stripped = <String>[];
  final core = <String>[];
  final exactByCanonical = <String, List<int>>{};
  for (var i = 0; i < db.length; i++) {
    final k = rxCanonicalNameKey(db[i].itemName);
    canonical.add(k);
    stripped.add(_stripFormWords(k));
    core.add(_rxCoreMatchKey(k));
    if (k.isNotEmpty) {
      exactByCanonical.putIfAbsent(k, () => <int>[]).add(i);
    }
  }
  final set = _RxNameKeySet(canonical, stripped, core, exactByCanonical);
  _rxNameKeyCache[db] = set;
  return set;
}

/// v2.29 — 정규 키가 정확히 같은 약을 전체 스캔 없이 O(1)로 찾는다 (정확 일치 시 불필요한 풀스캔 방지).
List<PillItem> _exactRxCanonicalHits(List<PillItem> db, String query) {
  final qKey = rxCanonicalNameKey(query);
  if (qKey.isEmpty) return const [];
  final idx = _rxNameKeysOf(db).exactByCanonical[qKey];
  if (idx == null || idx.isEmpty) return const [];
  return [for (final i in idx) db[i]];
}

/// v2.27 — 후보 재정렬에서 같은 약의 정규화 이름을 반복 계산하지 않도록 항목별 1회 캐시
final Expando<String> _rxNormNameCache = Expando<String>('rxNormName');
final Expando<String> _rxNormStrippedCache = Expando<String>('rxNormStripped');

String _rxNormNameOf(PillItem item) {
  final cached = _rxNormNameCache[item];
  if (cached != null) return cached;
  final v = normalizeRxDrugName(item.itemName);
  _rxNormNameCache[item] = v;
  return v;
}

String _rxNormStrippedOf(PillItem item) {
  final cached = _rxNormStrippedCache[item];
  if (cached != null) return cached;
  final v = _stripFormWords(_rxNormNameOf(item));
  _rxNormStrippedCache[item] = v;
  return v;
}

class _RxCanonicalHit {
  final PillItem item;
  final int rank;
  final int nameLen;
  final int order;
  const _RxCanonicalHit(this.item, this.rank, this.nameLen, this.order);
}

class _RxFuzzyHit {
  final PillItem item;
  final int tier;
  final int lengthPenalty;
  final int order;
  const _RxFuzzyHit(this.item, this.tier, this.lengthPenalty, this.order);
}

/// v2.26 — 영문↔한글 약자·용량 단위·괄호 차이까지 정규 키로 맞추는 이름 대조
NameSearchResult _searchRxByNameCanonical(List<PillItem> db, String query, {int limit = 40}) {
  final qKey = rxCanonicalNameKey(query);
  if (qKey.isEmpty) return const NameSearchResult(items: [], totalCount: 0);
  final keys = _rxNameKeysOf(db).canonical;
  final matched = <_RxCanonicalHit>[];
  for (var i = 0; i < db.length; i++) {
    final k = keys[i];
    if (!k.contains(qKey)) continue;
    matched.add(_RxCanonicalHit(db[i], k.startsWith(qKey) ? 0 : 1, k.length, i));
  }
  matched.sort((a, b) {
    if (a.rank != b.rank) return a.rank.compareTo(b.rank);
    if (a.nameLen != b.nameLen) return a.nameLen.compareTo(b.nameLen);
    return a.order.compareTo(b.order);
  });
  return NameSearchResult(
    items: matched.take(limit).map((e) => e.item).toList(),
    totalCount: matched.length,
  );
}

// ───────────────────────── v2.27 한글 음절 분해(초성·중성·종성) 모음 오독 보정 ─────────────────────────

const int _hangulSyllableBase = 0xAC00;
const int _hangulSyllableLast = 0xD7A3;

/// 한글 음절인지 (한글 1자 오독만 보정하기 위한 검사)
bool _isHangulSyllable(String ch) {
  if (ch.length != 1) return false;
  final c = ch.codeUnitAt(0);
  return c >= _hangulSyllableBase && c <= _hangulSyllableLast;
}

/// 한글 음절을 초성(0~18) · 중성(0~20) · 종성(0~27)으로 분해한다.
class _HangulParts {
  final int initial;
  final int medial;
  final int finalConsonant;
  const _HangulParts(this.initial, this.medial, this.finalConsonant);
}

_HangulParts? _hangulPartsOf(String ch) {
  if (ch.length != 1) return null;
  final c = ch.codeUnitAt(0);
  if (c < _hangulSyllableBase || c > _hangulSyllableLast) return null;
  final idx = c - _hangulSyllableBase;
  return _HangulParts(idx ~/ 588, (idx % 588) ~/ 28, idx % 28);
}

/// v2.27 — 혼동 모음(중성) 그룹 (ㅣ↔ㅏ↔ㅓ↔ㅕ↔ㅑ · ㅗ↔ㅜ↔ㅛ↔ㅠ · ㅐ↔ㅔ↔ㅒ↔ㅖ · ㅚ↔ㅙ↔ㅞ 등)
/// 중성 인덱스: 0:ㅏ 1:ㅐ 2:ㅑ 3:ㅒ 4:ㅓ 5:ㅔ 6:ㅕ 7:ㅖ 8:ㅗ 9:ㅘ 10:ㅙ 11:ㅚ 12:ㅛ
///              13:ㅜ 14:ㅝ 15:ㅞ 16:ㅟ 17:ㅠ 18:ㅡ 19:ㅢ 20:ㅣ
const List<List<int>> _rxVowelConfusionGroups = [
  [20, 0, 4, 6, 2], // ㅣ ↔ ㅏ ↔ ㅓ ↔ ㅕ ↔ ㅑ
  [8, 13, 12, 17], // ㅗ ↔ ㅜ ↔ ㅛ ↔ ㅠ
  [1, 5, 3, 7], // ㅐ ↔ ㅔ ↔ ㅒ ↔ ㅖ
  [18, 4, 20], // ㅡ ↔ ㅓ ↔ ㅣ
  [11, 10, 15], // ㅚ ↔ ㅙ ↔ ㅞ
  [9, 10, 14, 15], // ㅘ ↔ ㅙ ↔ ㅝ ↔ ㅞ
  [16, 20], // ㅟ ↔ ㅣ
  [19, 20, 1, 5], // ㅢ ↔ ㅣ ↔ ㅐ ↔ ㅔ
];

bool _rxIsConfusedVowelPair(int a, int b) {
  if (a == b) return false;
  for (final g in _rxVowelConfusionGroups) {
    if (g.contains(a) && g.contains(b)) return true;
  }
  return false;
}

/// v2.27 — 유사 이름 보정 티어. 0 = 같은 초성·종성에서 혼동 모음(중성)만 1자 다름(모든 자음 일괄),
/// 1 = 기존 편집거리 1(한글 1글자 치환·삽입·삭제), -1 = 보정 대상 아님.
int _rxFuzzyTier(String a, String b) {
  if (a == b) return -1; // 정확 일치는 정확 일치 단계에서 찾는다
  final la = a.length;
  final lb = b.length;
  if ((la - lb).abs() > 1) return -1;
  if (la == lb) {
    var diff = -1;
    for (var i = 0; i < la; i++) {
      if (a[i] != b[i]) {
        if (diff >= 0) return -1;
        diff = i;
      }
    }
    if (diff < 0) return -1;
    final pa = _hangulPartsOf(a[diff]);
    final pb = _hangulPartsOf(b[diff]);
    if (pa == null || pb == null) return -1;
    if (pa.initial == pb.initial &&
        pa.finalConsonant == pb.finalConsonant &&
        pa.medial != pb.medial) {
      // 같은 초성·종성 · 중성(모음)만 다르면 모든 자음에서 허용 (혼동 모음 그룹은 최우선)
      return _rxIsConfusedVowelPair(pa.medial, pb.medial) ? 0 : 1;
    }
    return 1; // 기존 편집거리 1 (한글 1글자 치환 · 자음/종성 차이 포함)
  }
  final short = la < lb ? a : b;
  final long = la < lb ? b : a;
  var i = 0;
  var j = 0;
  var skipped = false;
  while (i < short.length && j < long.length) {
    if (short[i] == long[j]) {
      i += 1;
      j += 1;
      continue;
    }
    if (skipped) return -1;
    if (!_isHangulSyllable(long[j])) return -1;
    skipped = true;
    j += 1;
  }
  if (!skipped && j < long.length) {
    if (!_isHangulSyllable(long[j])) return -1;
  }
  return 1;
}

/// v2.26 — 유사 이름 보정에서 처방전 약품명 용량과 DB 품목 용량이 맞는지
bool _rxDoseMatchesForFuzzy(String queryRaw, PillItem item) {
  final qDoses = doseTokensOf(queryRaw);
  if (qDoses.isEmpty) return true;
  final itemDoses = doseTokensOf(item.itemName);
  return qDoses.every(itemDoses.contains);
}

/// v2.26 — 정확(정규화) 일치 0건일 때만 실행하는 유사 이름 1글자 오독 보정 (Fuzzy fallback)
/// · 보수적 조건: 약품명 핵심 길이 4자 이상, 편집거리 1 이하(한글 1자 · v2.27 모든 자음의 중성 모음 오독 포함),
///   용량 토큰 일치, 괄호 성분명 제외.
/// · 결과는 항상 similarName=true → 호출부에서 '유사 이름 · 확인 필요'로 표시(절대 '이름 일치'로 표시하지 않음).
NameSearchResult _searchRxDrugNameFuzzy(List<PillItem> db, String raw, {int limit = 5}) {
  final qFullKey = rxCanonicalNameKey(raw);
  final qStrippedKey = _stripFormWords(qFullKey);
  final qCoreKey = _rxCoreMatchKey(qFullKey);
  // 보수적 조건 — 용량·제형을 뗀 제품명 핵심이 4자 이상이어야 한다.
  if (qCoreKey.length < 4 || qFullKey.length < 4) return const NameSearchResult(items: [], totalCount: 0);
  final keys = _rxNameKeysOf(db);
  final hits = <_RxFuzzyHit>[];
  for (var i = 0; i < db.length; i++) {
    final item = db[i];
    if (!_rxDoseMatchesForFuzzy(raw, item)) continue;
    final k = keys.canonical[i];
    if (k.length < 4) continue;
    var tier = _rxFuzzyTier(qFullKey, k);
    if (tier < 0 && qStrippedKey.length >= 4) {
      // 제형 접미사(정 등)가 빠진 검색어 보정 (예: 'PMS리스페라돈 0.5mg' → '...리스페리돈정0.5밀리그램')
      tier = _rxFuzzyTier(qStrippedKey, keys.canonicalStripped[i]);
    }
    if (tier < 0) {
      // 용량 표기가 없는 검색어도 핵심 이름으로 비교 (예: '피엠에스리스페라돈' → '피엠에스리스페리돈정...')
      final kCore = keys.canonicalCore[i];
      if (kCore.length >= 4) tier = _rxFuzzyTier(qCoreKey, kCore);
    }
    if (tier < 0) continue;
    hits.add(_RxFuzzyHit(item, tier, k.length == qFullKey.length ? 0 : 1, i));
  }
  if (hits.isEmpty) return const NameSearchResult(items: [], totalCount: 0);
  hits.sort((a, b) {
    if (a.tier != b.tier) return a.tier.compareTo(b.tier);
    if (a.lengthPenalty != b.lengthPenalty) return a.lengthPenalty.compareTo(b.lengthPenalty);
    return a.order.compareTo(b.order);
  });
  return NameSearchResult(
    items: hits.take(limit).map((e) => e.item).toList(),
    totalCount: hits.length,
    similarName: true,
  );
}

/// 제형 접미사(정 · 캡슐 등)를 떼어 비교하기 위한 정규화: 피임약 '정'이 숫자 앞/끝에 붙은 경우만 제거
String _stripFormWords(String normalized) {
  return normalized.replaceAll(
    RegExp(r'(필름코팅정|당의정|나정|서방정|장용정|구강붕해정|츄어블정|연질캡슐|경질캡슐|정|캡슐|시럽|산|액)(?=[0-9]|$)'),
    '',
  );
}

/// 용량 표기(숫자 + 단위)를 떼어 낸 이름. 예: '타이레놀정500밀리그램' → '타이레놀정', '타이레놀 500mg' → '타이레놀'
String stripRxDose(String raw) {
  final s = raw
      .split('(')
      .first
      .trim()
      .replaceAll(
        RegExp(
          r'\s*[0-9.]+\s*(밀리그램|밀리그람|그램|그람|밀리리터|마이크로그램|마이크로그람|mg|㎎|mcg|㎍|ml|㎖|g)\b.*$',
          caseSensitive: false,
        ),
        '',
      )
      .trim();
  return s;
}

String _doseUnitClass(String unit) {
  final u = unit.toLowerCase();
  if (u == 'mg' || u == '밀리그램' || u == '밀리그람' || u == '㎎') return 'mg';
  if (u == 'mcg' || u == '마이크로그램' || u == '마이크로그람' || u == '㎍') return 'mcg';
  if (u == 'g' || u == '그램' || u == '그람') return 'g';
  if (u == 'ml' || u == '밀리리터' || u == '㎖') return 'ml';
  if (u == '%') return '%';
  return u;
}

String _canonicalNum(String raw) {
  final v = double.tryParse(raw);
  if (v == null) return raw;
  if (v == v.roundToDouble()) return v.round().toString();
  return v.toString();
}

/// v2.29 — 용량 토큰을 기본 단위(mg)로 환산해 정규화한다.
/// · 0.5mg ↔ 500mcg ↔ 0.0005g, 1g ↔ 1000mg 이 같은 토큰이 된다.
String _canonicalDoseToken(String numRaw, String unit) {
  final cls = _doseUnitClass(unit);
  final v = double.tryParse(numRaw);
  if (v == null) return '$numRaw$cls';
  double? mg;
  if (cls == 'mg') {
    mg = v;
  } else if (cls == 'g') {
    mg = v * 1000;
  } else if (cls == 'mcg') {
    mg = v / 1000;
  }
  if (mg != null) {
    // v2.29.1 — 초저용량 mcg 반올림 충돌 방지: 소수 4자리(0.25mcg=0.00025 → 0.0003)에서는 0.3mcg와 같아졌다.
    var s = mg.toStringAsFixed(6);
    if (s.contains('.')) {
      s = s.replaceFirst(RegExp(r'0+$'), '');
      s = s.replaceFirst(RegExp(r'\.$'), '');
    }
    if (s == '-0') s = '0';
    return '${s}mg';
  }
  return '${_canonicalNum(numRaw)}$cls';
}

/// 문자열에 적힌 함량 토큰을 정규화한다 (예: '500mg' → '500mg', '500mcg' → '0.5mg', '16/12.5밀리그램' → ['16mg','12.5mg'])
List<String> doseTokensOf(String text) {
  final out = <String>[];
  final re = RegExp(
    r'(\d+(?:\.\d+)?)\s*(?:/\s*)?(\d+(?:\.\d+)?)?\s*(밀리그램|밀리그람|마이크로그램|마이크로그람|그램|그람|밀리리터|mg|mcg|㎍|㎎|㎖|g|ml|%)',
    caseSensitive: false,
  );
  for (final m in re.allMatches(text)) {
    final unit = m.group(3) ?? '';
    final tok1 = _canonicalDoseToken(m.group(1)!, unit);
    if (!out.contains(tok1)) out.add(tok1);
    final g2 = m.group(2);
    if (g2 != null && g2.isNotEmpty) {
      final tok2 = _canonicalDoseToken(g2, unit);
      if (!out.contains(tok2)) out.add(tok2);
    }
  }
  return out;
}

/// 후보 목록을 AI가 읽은 이름과의 유사도 순으로 다시 정렬한다.
/// (예: '타이레놀정500밀리그램' → '타이레놀정500밀리그람(아세트아미노펜)'이 '타이레놀콜드-에스정'보다 앞서게)
NameSearchResult _rerankRxCandidates(String raw, NameSearchResult res, int limit) {
  if (res.items.length <= 1) {
    return NameSearchResult(
      items: res.items.take(limit).toList(),
      totalCount: res.totalCount,
      similarName: res.similarName,
    );
  }
  final target = normalizeRxDrugName(raw);
  final targetStripped = _stripFormWords(target);
  // v2.26 — 처방전 약품명에 용량이 적혀 있으면 DB 품목 용량과 일치하는 후보를 먼저 놓는다.
  final qDoses = doseTokensOf(raw);
  final scored = <List<Object>>[];
  for (var i = 0; i < res.items.length; i++) {
    final it = res.items[i];
    final name = _rxNormNameOf(it);
    final nameStripped = _rxNormStrippedOf(it);
    int score;
    if (name == target) {
      score = 0;
    } else if (nameStripped == targetStripped) {
      score = 1;
    } else if (name.startsWith(target) || nameStripped.startsWith(targetStripped)) {
      score = 2;
    } else if (name.contains(target) || nameStripped.contains(targetStripped)) {
      score = 3;
    } else if (targetStripped.isNotEmpty && (name.contains(targetStripped) || nameStripped.contains(targetStripped))) {
      score = 4;
    } else {
      score = 5;
    }
    var dosePenalty = 0;
    if (qDoses.isNotEmpty) {
      final itemDoses = doseTokensOf(it.itemName);
      if (!qDoses.every(itemDoses.contains)) dosePenalty = 1;
    }
    scored.add([it, dosePenalty, score, i]);
  }
  scored.sort((a, b) {
    final ad = a[1] as int;
    final bd = b[1] as int;
    if (ad != bd) return ad.compareTo(bd);
    final as = a[2] as int;
    final bs = b[2] as int;
    if (as != bs) return as.compareTo(bs);
    return (a[3] as int).compareTo(b[3] as int);
  });
  return NameSearchResult(
    items: scored.take(limit).map((e) => e[0] as PillItem).toList(),
    totalCount: res.totalCount,
    similarName: res.similarName,
  );
}

/// v2.26 — 한 가지 검색어로 이름 검색(빠른 nameNorm 부분 일치) → 없으면 정규 키(영문↔한글 약자·용량 단위) 대조
/// · v2.29: 정규 키가 정확히 같은 약은 인덱스로 바로 찾아 풀스캔을 생략한다.
NameSearchResult? _rxSearchOne(List<PillItem> db, String query, int scanLimit) {
  if (query.isEmpty) return null;
  final exactKeyHits = _exactRxCanonicalHits(db, query);
  if (exactKeyHits.isNotEmpty) {
    return NameSearchResult(
      items: exactKeyHits.take(scanLimit).toList(),
      totalCount: exactKeyHits.length,
    );
  }
  var res = searchDrugByName(db, query, limit: scanLimit);
  if (res.totalCount > 0) return res;
  res = _searchRxByNameCanonical(db, query, limit: scanLimit);
  if (res.totalCount > 0) return res;
  return null;
}

class _DrugNameExactHit {
  final String query;
  final NameSearchResult result;
  const _DrugNameExactHit(this.query, this.result);
}

/// v2.26 — 처방전 약품명 검색의 정확(정규화) 일치 단계: 후보 검색어를 순서대로 줄여 가며 첫 매칭을 돌려준다.
_DrugNameExactHit? _searchDrugNameExact(List<PillItem> db, String raw, {int scanLimit = 40}) {
  final norm = normalizeRxDrugName(raw);
  final noSpace = raw.replaceAll(RegExp(r'\s+'), '');
  final doseStrippedNorm = stripRxDose(norm);
  final doseStrippedRaw = stripRxDose(raw);
  final shortRaw = simplifyDrugKeyword(raw);
  final shortNorm = normalizeRxDrugName(shortRaw);
  final firstToken = raw.split(RegExp(r'\s+')).first;
  final beforeParen = raw.split('(').first.trim();

  // v2.26 — 정규화(용량 단위 통일 + 영문 약자→한글 표기)를 먼저 시도해
  //   'PMS리스페리돈정 0.5mg' / 'pms 리스페리돈정 0.5mg' → '피엠에스리스페리돈정0.5밀리그램' 정확 일치를 잡는다.
  final queries = <String>[
    norm,
    raw,
    noSpace,
    doseStrippedNorm,
    doseStrippedRaw,
    shortNorm,
    shortRaw,
    firstToken,
    beforeParen,
  ];
  final seen = <String>{};
  for (final q in queries) {
    final qq = q.trim();
    if (qq.isEmpty || !seen.add(qq)) continue;
    final res = _rxSearchOne(db, qq, scanLimit);
    if (res != null && res.totalCount > 0) {
      return _DrugNameExactHit(qq, res);
    }
  }
  return null;
}

/// 처방전 약품명 1개를 오프라인 DB에서 찾는다 (v2.27 — 공용 이름 매칭 핵심).
/// AI가 용량 표기를 다르게 적거나(500mg ↔ 500밀리그램 ↔ 500밀리그람) 제형 접미사가 붙어도 찾도록
/// 단계적으로 줄여 재시도하고, 후보는 AI가 읽은 이름과 가장 비슷한 순으로 고른다.
/// v2.26 — ① 영문 약자 ↔ 한글 발음 표기 정규화(PMS↔피엠에스) ② 용량 우선 정렬
///        ③ 정확 일치 0건일 때만 한글 1글자 오독 유사 이름 보정(similarName=true → '유사 이름 · 확인 필요')
NameSearchResult searchDrugNameByRules(List<PillItem> db, String query, {int limit = 5, int scanLimit = 40}) {
  final raw = query.trim();
  if (raw.isEmpty || db.isEmpty) return const NameSearchResult(items: [], totalCount: 0);
  final exact = _searchDrugNameExact(db, raw, scanLimit: scanLimit);
  if (exact != null) return _rerankRxCandidates(raw, exact.result, limit);
  return _searchRxDrugNameFuzzy(db, raw, limit: limit);
}

List<String> _pillNotes(List<PillItem>? items, {int limit = 50}) {
  if (items == null) return const [];
  return items.take(limit).map((it) => it.matchedNote).toList();
}

/// v2.24 — 결과 화면 상태 라벨 3종
enum PillResultStatus { beforeSelect, confirmed, readFailed }

String pillResultStatusLabel(PillResultStatus status, {int candidateCount = 0}) {
  switch (status) {
    case PillResultStatus.beforeSelect:
      return '후보 선택 전 $candidateCount건';
    case PillResultStatus.confirmed:
      return '확인 완료';
    case PillResultStatus.readFailed:
      return '인식 실패 · 다시 촬영';
  }
}

class PillConfidence {
  final String level; // green | amber | red
  final String text;

  /// v2.24 — 각인을 못 읽어 모양·색만으로 추정한 결과인지 (green 금지 · amber 배지)
  final bool estimateOnly;

  const PillConfidence(this.level, this.text, {this.estimateOnly = false});
}

/// 식약처 낱알 DB 매칭 결과를 실제 대조 조건과 함께 3단계 확신도로 판정한다.
/// v2.0: 한쪽 각인만으로 1건이 맞았거나 유사문자 보정에만 의존한 경우 green(확정에 가까움)을 주지 않는다.
PillConfidence calcPillConfidence(
  List<PillItem> pillItems,
  int totalCount, {
  required String frontClean,
  required String backClean,
  String? color,
  String? shape,
  String? form,
  String? line,
  String? color2,
  bool? isStrictMatch,
  bool backMarkedNone = false,
  bool autoCorrected = false,
}) {
  final items = pillItems;
  final totalN = totalCount > items.length ? totalCount : items.length;
  final hasImprint = frontClean.isNotEmpty || backClean.isNotEmpty;
  final lineNorm = normalizeLineValue(line);
  final hasLine = lineNorm != null && lineNorm != lineUnknown;
  final visSelected = <String>[
    if (color != null) color,
    if (shape != null) shape,
    if (form != null) form,
  ];
  if (color2 != null && color2 != color) visSelected.add(color2);
  final selVisCount = visSelected.length;
  final hasVisual = selVisCount > 0 || hasLine;

  if (!hasImprint && !hasVisual) {
    return const PillConfidence('red', '불확실 · 각인 미입력 — 앞·뒤 각인을 추가하세요');
  }
  if (totalN == 0) {
    return const PillConfidence('red', '불확실 · 일치 후보 없음 — 각인·외형을 다시 확인하세요');
  }
  if (!hasImprint) {
    // v2.24 — 각인을 못 읽었으면 초록(정확)으로 칠하지 않고 '모양·색만 추정' amber + '실물 대조 필수'.
    if (totalN <= 5) {
      return PillConfidence(
        'amber',
        '모양·색만 추정 $totalN건 · 실물 대조 필수',
        estimateOnly: true,
      );
    }
    return PillConfidence(
      'amber',
      '모양·색만 추정 $totalN건 · 실물 대조 필수 — 각인을 추가하세요',
      estimateOnly: true,
    );
  }

  final notes = _pillNotes(items);
  final similarApplied = notes.any((n) => n.contains('유사문자 보정'));
  // v2.29 — nameMatched는 후보 전체가 아니라 실제 1순위(매칭된 항목) 메모를 기준으로 본다.
  final nameMatched = items.isNotEmpty && items.first.matchedNote.contains('추정 약품명 일치');
  var strict = isStrictMatch;
  if (strict == null && selVisCount > 0) {
    final n0 = notes.isNotEmpty ? notes[0] : '';
    strict = n0.contains('식약처 조건 일치') && visSelected.every((v) => n0.contains(v));
  }
  final visualConflict = selVisCount > 0 && strict == false;
  final backNoneConflict =
      backMarkedNone && backClean.isEmpty && items.isNotEmpty && items[0].pbNorm.isNotEmpty;
  var lineConflict = false;
  if (hasLine && items.isNotEmpty) {
    lineConflict = calcMfdsLineMatch(items[0], lineNorm) == false;
  }

  final bothSidesConfirmed = (frontClean.isNotEmpty && backClean.isNotEmpty) ||
      ((frontClean.isNotEmpty || backClean.isNotEmpty) && backMarkedNone && !backNoneConflict);

  // v2.29 — 과신(False Green) 차단:
  // · 후보가 2건 이상이면 원칙적으로 green 금지 (amber + 용량·실물 대조 유도)
  // · 모든 green 분기에서 분할선 불일치(lineConflict)가 없어야 한다
  if (totalN == 1) {
    if (similarApplied) {
      if (nameMatched && !visualConflict && !backNoneConflict && !lineConflict) {
        return const PillConfidence('green', '확정에 가까움 · 유사문자 보정 + 추정 약품명 일치');
      }
      return const PillConfidence('amber', '유사문자 보정 일치 1건 · 원본 각인·외형 확인 필요');
    }
    if (autoCorrected) {
      return const PillConfidence('amber', '오인식 자동 보정 일치 1건 · 원본 각인·외형 확인 필요');
    }
    if (visualConflict) {
      return const PillConfidence('amber', '후보 1건 · 외형 조건 불일치 — 확인 필요');
    }
    if (backNoneConflict) {
      return const PillConfidence('amber', '후보 1건 · 뒷면 각인 불일치 — 확인 필요');
    }
    if (lineConflict) {
      return const PillConfidence('amber', '후보 1건 · 분할선 불일치 — 확인 필요');
    }
    if (bothSidesConfirmed || (selVisCount > 0 && strict == true) || nameMatched) {
      return const PillConfidence('green', '확정에 가까움 · DB 1건 일치');
    }
    return const PillConfidence('amber', '조건 일치 1건 · 외형/뒷면 확인 필요');
  }

  // 후보 2건 이상 — 추정 약품명이 1순위와 일치해도 초록으로 칠하지 않고 용량·실물 대조를 안내한다.
  if (nameMatched && !similarApplied && !visualConflict && !backNoneConflict && !lineConflict) {
    return PillConfidence('amber', '후보 $totalN건 · 추정 약품명 일치 — 용량·실물 대조 필요');
  }
  if (totalN <= 5) {
    return PillConfidence('amber', '후보 $totalN건 · 확인 필요');
  }
  if (backClean.isNotEmpty || (backMarkedNone && !backNoneConflict)) {
    return PillConfidence('red', '불확실 · 후보 $totalN건 — 각인·외형 조건을 추가하세요');
  }
  return PillConfidence('red', '불확실 · 후보 $totalN건 — 뒷면 각인을 추가하세요');
}

/// 결과 화면용 1줄 캡션: 대조한 조건 / 비어 있는 조건 / 유사문자 보정 여부.
String buildPillConditionSummary({
  required String frontClean,
  required String backClean,
  String? color,
  String? shape,
  String? form,
  String? line,
  String? color2,
  List<PillItem>? items,
  bool backMarkedNone = false,
}) {
  final matched = <String>[];
  final missing = <String>[];
  if (frontClean.isNotEmpty) {
    matched.add('앞 각인 $frontClean');
  } else {
    missing.add('앞 각인');
  }
  if (backClean.isNotEmpty) {
    matched.add('뒤 각인 $backClean');
  } else if (backMarkedNone) {
    matched.add('뒤 각인 없음(확인)');
  } else {
    missing.add('뒤 각인');
  }
  if (color != null) {
    matched.add('색상 $color');
  } else {
    missing.add('색상');
  }
  if (color2 != null && color2 != color) {
    matched.add('보조색 $color2');
  }
  if (shape != null) {
    matched.add('모양 $shape');
  } else {
    missing.add('모양');
  }
  if (form != null) {
    matched.add('제형 $form');
  } else {
    missing.add('제형');
  }
  final lineNorm = normalizeLineValue(line);
  if (lineNorm == lineUnknown) {
    missing.add('분할선(모름)');
  } else if (lineNorm != null) {
    matched.add('분할선 $lineNorm');
  } else {
    missing.add('분할선');
  }

  final notes = _pillNotes(items);
  String simTxt;
  if (items != null && items.isNotEmpty) {
    simTxt = notes.any((n) => n.contains('유사문자 보정'))
        ? '적용 ($confusableLegend)'
        : '미적용';
  } else {
    simTxt = '해당 없음 (후보 0건)';
  }
  final matchedTxt = matched.isNotEmpty ? matched.join(' · ') : '없음';
  final missingTxt = missing.isNotEmpty ? missing.join(', ') : '없음';
  return '대조 조건: $matchedTxt · 비어 있음: $missingTxt · 유사문자 보정: $simTxt';
}

/// 5대 고위험 약물군 매칭 (ui_components.py render_redflag_alerts 이식)
List<RedflagRule> matchRedflagsForTexts(Iterable<String> texts) {
  final lower = texts
      .map((e) => e.trim().toLowerCase())
      .where((e) => e.isNotEmpty)
      .toList();
  if (lower.isEmpty) return const [];
  final triggered = <RedflagRule>[];
  for (final rule in redflagRules) {
    for (final txt in lower) {
      if (rule.exclude.any((ex) => txt.contains(ex))) continue;
      if (rule.keywords.any((kw) => txt.contains(kw))) {
        triggered.add(rule);
        break;
      }
    }
  }
  return triggered;
}

List<RedflagRule> matchRedflagsForItems(
  List<PillItem> items, {
  int limit = 300,
  String queryText = '',
}) {
  final texts = <String>[];
  final q = queryText.trim().toLowerCase();
  if (q.isNotEmpty) texts.add(q);
  final n = items.length < limit ? items.length : limit;
  for (var i = 0; i < n; i++) {
    final it = items[i];
    final t = '${it.itemName} ${it.className}'.trim().toLowerCase();
    if (t.isNotEmpty) texts.add(t);
  }
  return matchRedflagsForTexts(texts);
}

/// 상세 시트의 '약품 정보 복사'용 텍스트
String buildPillCopyText(PillItem item, [List<RedflagRule> rules = const []]) {
  final front = item.printFront.isEmpty ? '-' : item.printFront;
  final back = item.printBack.isEmpty ? '-' : item.printBack;
  final colors = item.colorClass2.isEmpty
      ? item.colorClass1
      : '${item.colorClass1} + ${item.colorClass2}';
  final lineFront = item.lineFront.isEmpty ? '없음' : item.lineFront;
  final lineBack = item.lineBack.isEmpty ? '없음' : item.lineBack;
  final buf = StringBuffer()
    ..writeln('[$appTitle] 약품 정보')
    ..writeln('약품명: ${item.itemName}')
    ..writeln('분류: ${item.className.isEmpty ? '-' : item.className}')
    ..writeln('각인: 앞 [$front] / 뒤 [$back]')
    ..writeln('외형: ${item.drugShape} · $colors · ${item.formCodeName} · 분할선 앞 $lineFront / 뒤 $lineBack')
    ..writeln('외형 설명: ${item.chart}');
  for (final r in rules) {
    buf.writeln('${r.title} — ${r.warning}');
  }
  buf.write('※ $resultDisclaimer');
  return buf.toString();
}
