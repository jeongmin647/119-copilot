// 119 약물스캔 — AI가 읽은 값(각인·외형·약품명)을 오프라인 식약처 DB(25,551건)와 대조하는 도우미 (v2.10)
// · AI는 "읽기"만 맡고, 최종 후보 매칭은 0.06초 오프라인 내장 DB가 처리한다.
// · AI가 돌려준 모양·주색상·제형 문자열은 앱 필터 선택지(shapeOptions · colorOptions · formOptions)에
//   맞춰 정규화한 뒤 대조한다. 선택지에 맞출 수 없으면 그 조건은 빼고 각인으로만 찾는다.

import 'ai_vision_client.dart';
import 'guidelines_data.dart';
import 'pill_engine.dart';

/// 모양·제형에서 자주 나오는 다른 표현 → 앱 선택지
const Map<String, String> _shapeAliases = {
  '둥근': '원형',
  '동그란': '원형',
  'circle': '원형',
  'round': '원형',
  '타원': '타원형',
  '계란형': '타원형',
  'oval': '타원형',
  'ellipse': '타원형',
  '반달': '반원형',
  '삼각': '삼각형',
  'triangle': '삼각형',
  '네모': '사각형',
  '정사각형': '사각형',
  'square': '사각형',
  '직사각형': '장방형',
  '캡슐': '장방형',
  'capsule': '장방형',
  'oblong': '장방형',
  '마름모꼴': '마름모',
  'diamond': '마름모',
  '오각': '오각형',
  '육각': '육각형',
  '팔각': '팔각형',
};

const Map<String, String> _colorAliases = {
  '흰색': '하양',
  '흰': '하양',
  '백': '하양',
  'white': '하양',
  '검은색': '검정',
  '검': '검정',
  'black': '검정',
  '빨간색': '빨강',
  '빨간': '빨강',
  'red': '빨강',
  '노란색': '노랑',
  '노란': '노랑',
  'yellow': '노랑',
  '파란색': '파랑',
  '파란': '파랑',
  'blue': '파랑',
  '초록색': '초록',
  'green': '초록',
  '분홍색': '분홍',
  'pink': '분홍',
  '주황색': '주황',
  'orange': '주황',
  '보라색': '보라',
  'purple': '보라',
  '회': '회색',
  'gray': '회색',
  'grey': '회색',
  'brown': '갈색',
};

const Map<String, String> _formAliases = {
  '알약': '정제',
  'tablet': '정제',
  '필름코팅정': '정제',
  '경질캡슐': '경질',
  'hard capsule': '경질',
  '연질캡슐': '연질',
  'soft capsule': '연질',
  'softgel': '연질',
};

/// AI가 돌려준 외형 문자열(모양·주색상·제형)을 앱 필터 선택지에 맞춘다. 못 맞추면 null.
String? matchAiOptionValue(String raw, List<String> options) {
  final s = raw.trim();
  if (s.isEmpty) return null;
  if (options.contains(s)) return s;
  final lower = s.toLowerCase();
  for (final o in options) {
    if (o.toLowerCase() == lower) return o;
  }
  // 다른 표현(동의어) 보정
  final alias = _shapeAliases[lower] ?? _colorAliases[lower] ?? _formAliases[lower];
  if (alias != null && options.contains(alias)) return alias;
  // 식약처 색상 동의어(백색→하양, 적색→빨강 등)
  for (final entry in colorSynonymMap.entries) {
    if (!options.contains(entry.key)) continue;
    for (final syn in entry.value) {
      if (lower == syn.toLowerCase()) return entry.key;
    }
  }
  // 문자열 안에 선택지가 들어 있거나(예: '흰색 원형' → 원형) 그 반대인 경우 — 긴 선택지부터
  final sorted = [...options]..sort((a, b) => b.length.compareTo(a.length));
  for (final o in sorted) {
    if (s.contains(o)) return o;
  }
  for (final o in sorted) {
    if (o.contains(s) && s.length >= 2) return o;
  }
  // 별칭이 문장 안에 들어 있는 경우(예: '흰색 계열' → 하양)
  for (final entry in _colorAliases.entries) {
    if (entry.key.length >= 2 && s.contains(entry.key) && options.contains(entry.value)) {
      return entry.value;
    }
  }
  return null;
}

/// AI 판독 1개(각인·외형·약품명)를 오프라인 DB와 대조한 결과
class AiDbMatch {
  final AiPillGuess guess;

  /// 오프라인 DB 대조 결과 (1순위 = items.first)
  final PillSearchResult result;

  /// 실제로 대조에 쓴 모양 · 주색상 · 제형 (정규화된 선택지, 못 맞추면 null)
  final String? shape;
  final String? color;
  final String? form;

  /// 외형 조건을 빼고 각인만으로 다시 찾았는지 (또는 약품명으로 대체했는지)
  final bool relaxed;

  /// 약품명으로 대체 대조했는지
  final bool matchedByName;

  const AiDbMatch({
    required this.guess,
    required this.result,
    this.shape,
    this.color,
    this.form,
    this.relaxed = false,
    this.matchedByName = false,
  });

  PillItem? get best => result.items.isEmpty ? null : result.items.first;
}

/// AI가 읽은 알약 1개를 오프라인 DB와 대조한다.
/// 1) 앞·뒤 각인 + (맞춰진) 모양·주색상·제형으로 검색
/// 2) 0건이면 외형 조건을 빼고 각인만으로 재검색
/// 3) 앞·뒤 둘 다 있어도 0건이면 앞 각인만으로 재검색
/// 4) 각인을 못 읽었거나 그래도 0건이면 AI가 읽은 약품명으로 대조
AiDbMatch matchAiPillGuess(List<PillItem> db, AiPillGuess guess) {
  final shape = matchAiOptionValue(guess.shape, shapeOptions);
  final color = matchAiOptionValue(guess.color, colorOptions);
  final form = matchAiOptionValue(guess.form, formOptions);
  final front = guess.frontImprint.trim();
  final back = guess.backImprint.trim();
  final name = guess.name.trim();

  var res = const PillSearchResult(items: [], isStrictMatch: false, totalCount: 0);
  var relaxed = false;
  var matchedByName = false;

  if (front.isNotEmpty || back.isNotEmpty) {
    res = searchLocalPillDb(
      db,
      frontTxt: front,
      backTxt: back,
      shape: shape,
      color: color,
      form: form,
      nameHint: name,
    );
    if (res.totalCount > 0 && (shape != null || color != null || form != null) && !res.isStrictMatch) {
      // 외형 조건을 모두 만족하는 결과가 없어 각인만으로 대조한 fallback 결과를 쓰는 중
      relaxed = true;
    }
    if (res.totalCount == 0 && (shape != null || color != null || form != null)) {
      relaxed = true;
      res = searchLocalPillDb(db, frontTxt: front, backTxt: back, nameHint: name);
    }
    if (res.totalCount == 0 && front.isNotEmpty && back.isNotEmpty) {
      relaxed = true;
      res = searchLocalPillDb(db, frontTxt: front, nameHint: name);
    }
  }

  if (res.totalCount == 0 && name.isNotEmpty) {
    final byName = searchDrugByName(db, name, limit: 5);
    if (byName.totalCount > 0) {
      relaxed = true;
      matchedByName = true;
      res = PillSearchResult(items: byName.items, isStrictMatch: false, totalCount: byName.totalCount);
    }
  }

  return AiDbMatch(
    guess: guess,
    result: res,
    shape: shape,
    color: color,
    form: form,
    relaxed: relaxed,
    matchedByName: matchedByName,
  );
}

/// 처방전에서 AI가 읽은 약품명 1개와 오프라인 DB 대조 결과
class RxDrugMatch {
  final String aiName;
  final NameSearchResult result;

  const RxDrugMatch({required this.aiName, required this.result});

  PillItem? get best => result.items.isEmpty ? null : result.items.first;
}

/// 약품명 비교용 정규화: 괄호 성분명 제거 · 공백 제거 · 소문자 · 용량 단위 통일(밀리그람→밀리그램, mg→밀리그램)
String normalizeRxDrugName(String s) {
  var x = s.split('(').first.trim().toLowerCase();
  x = x.replaceAll(RegExp(r'\s+'), '');
  x = x.replaceAll('밀리그람', '밀리그램');
  x = x.replaceAll('마이크로그람', '마이크로그램');
  // dart의 replaceAll은 $1 그룹 치환을 하지 않으므로 replaceAllMapped로 바꾼다.
  x = x.replaceAllMapped(RegExp(r'([0-9.]+)(mg|㎎)'), (m) => '${m[1]}밀리그램');
  x = x.replaceAllMapped(RegExp(r'([0-9.]+)(mcg|㎍)'), (m) => '${m[1]}마이크로그램');
  x = x.replaceAllMapped(RegExp(r'([0-9.]+)(ml|㎖)'), (m) => '${m[1]}밀리리터');
  x = x.replaceAllMapped(RegExp(r'([0-9.]+)g$'), (m) => '${m[1]}그램');
  return x;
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

/// 후보 목록을 AI가 읽은 이름과의 유사도 순으로 다시 정렬한다.
/// (예: '타이레놀정500밀리그램' → '타이레놀정500밀리그람(아세트아미노펜)'이 '타이레놀콜드-에스정'보다 앞서게)
NameSearchResult _rerankRxCandidates(String raw, NameSearchResult res, int limit) {
  if (res.items.length <= 1) {
    return NameSearchResult(items: res.items.take(limit).toList(), totalCount: res.totalCount);
  }
  final target = normalizeRxDrugName(raw);
  final targetStripped = _stripFormWords(target);
  final scored = <List<Object>>[];
  for (var i = 0; i < res.items.length; i++) {
    final it = res.items[i];
    final name = normalizeRxDrugName(it.itemName);
    final nameStripped = _stripFormWords(name);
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
    scored.add([it, score * 1000 + i]);
  }
  scored.sort((a, b) => (a[1] as int).compareTo(b[1] as int));
  return NameSearchResult(
    items: scored.take(limit).map((e) => e[0] as PillItem).toList(),
    totalCount: res.totalCount,
  );
}

/// 처방전 약품명 1개를 오프라인 DB에서 찾는다.
/// AI가 용량 표기를 다르게 적거나(500mg ↔ 500밀리그램 ↔ 500밀리그람) 제형 접미사가 붙어도 찾도록
/// 단계적으로 줄여 재시도하고, 후보는 AI가 읽은 이름과 가장 비슷한 순으로 고른다.
NameSearchResult searchRxDrugName(List<PillItem> db, String aiName, {int limit = 5}) {
  final raw = aiName.trim();
  if (raw.isEmpty) return const NameSearchResult(items: [], totalCount: 0);
  const scanLimit = 40;

  // 1) 원문 그대로
  var res = searchDrugByName(db, raw, limit: scanLimit);
  if (res.totalCount > 0) return _rerankRxCandidates(raw, res, limit);

  // 2) 공백 제거
  final noSpace = raw.replaceAll(RegExp(r'\s+'), '');
  if (noSpace != raw) {
    res = searchDrugByName(db, noSpace, limit: scanLimit);
    if (res.totalCount > 0) return _rerankRxCandidates(raw, res, limit);
  }

  // 3) 용량 단위를 통일한 이름 (밀리그램 ↔ 밀리그람, mg → 밀리그램)
  final norm = normalizeRxDrugName(raw);
  if (norm.isNotEmpty && norm != raw.toLowerCase()) {
    res = searchDrugByName(db, norm, limit: scanLimit);
    if (res.totalCount > 0) return _rerankRxCandidates(raw, res, limit);
  }

  // 4) 용량 표기를 떼고 제형까지 붙인 이름 (예: '노바스크정')
  final doseStripped = stripRxDose(raw);
  if (doseStripped.isNotEmpty && doseStripped != raw) {
    res = searchDrugByName(db, doseStripped, limit: scanLimit);
    if (res.totalCount > 0) return _rerankRxCandidates(raw, res, limit);
  }

  // 5) 제형 접미사를 더 떼고 성분·제품 이름만 (예: '타이레놀')
  final short = simplifyDrugKeyword(raw);
  if (short.isNotEmpty && short != raw) {
    res = searchDrugByName(db, short, limit: scanLimit);
    if (res.totalCount > 0) return _rerankRxCandidates(raw, res, limit);
  }

  // 6) 첫 단어 · 괄호 앞 원형 이름
  final firstToken = raw.split(RegExp(r'\s+')).first;
  if (firstToken.isNotEmpty && firstToken != raw && firstToken != short) {
    res = searchDrugByName(db, firstToken, limit: scanLimit);
    if (res.totalCount > 0) return _rerankRxCandidates(raw, res, limit);
  }
  final beforeParen = raw.split('(').first.trim();
  if (beforeParen.isNotEmpty && beforeParen != raw) {
    res = searchDrugByName(db, beforeParen, limit: scanLimit);
    if (res.totalCount > 0) return _rerankRxCandidates(raw, res, limit);
  }

  return const NameSearchResult(items: [], totalCount: 0);
}

/// 처방전 약품명 목록을 한꺼번에 DB와 대조한다 (순서 유지)
List<RxDrugMatch> matchRxDrugNames(List<PillItem> db, List<String> drugNames) {
  final out = <RxDrugMatch>[];
  for (final name in drugNames) {
    final trimmed = name.trim();
    if (trimmed.isEmpty) continue;
    out.add(RxDrugMatch(aiName: trimmed, result: searchRxDrugName(db, trimmed)));
  }
  return out;
}

/// 대조된 약품들에서 나온 고위험·주의·참고 규칙을 위험도 순(danger → warning → info)으로 모은다.
List<RedflagRule> collectRiskRules(List<PillItem> items) {
  if (items.isEmpty) return const [];
  final rules = matchRedflagsForItems(items, limit: items.length);
  const order = {'danger': 0, 'warning': 1, 'info': 2};
  final list = [...rules]..sort((a, b) => (order[a.severity] ?? 9).compareTo(order[b.severity] ?? 9));
  return list;
}
