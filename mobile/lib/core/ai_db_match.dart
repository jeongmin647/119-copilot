// 119 약물스캔 — AI가 읽은 값(각인·외형·약품명)을 오프라인 식약처 DB(25,551건)와 대조하는 도우미 (v2.23)
// · v2.23: AI 응답의 분할선(line)·보조색상(color2)까지 대조 조건에 반영, 저신뢰 자동 재판독(다수결) 도우미 추가.
// · AI는 "읽기"만 맡고, 최종 후보 매칭은 0.06초 오프라인 내장 DB가 처리한다.
// · AI가 돌려준 모양·주색상·제형 문자열은 앱 필터 선택지(shapeOptions · colorOptions · formOptions)에
//   맞춰 정규화한 뒤 대조한다. 선택지에 맞출 수 없으면 그 조건은 빼고 각인으로만 찾는다.
// · v2.21: AI 각인 오인식 자동 보정 — 원래 AI 각인으로 정확/부분 매칭이 0건이고 각인이 2글자 이상이면
//   혼동 그룹(H↔N↔M · O↔0 · I↔1↔L · B↔8 · 5↔S · 2↔Z · E↔F · C↔G · U↔V · P↔R)으로 1글자씩 치환한
//   후보 각인으로 DB를 자동 재검색한다. 모양·색상 조건은 searchLocalPillDb가 엄격 일치 우선으로 가중치 반영.

import 'ai_vision_client.dart';
import 'guidelines_data.dart';
import 'pill_engine.dart';

/// v2.23 — 저신뢰 판독 시 같은 사진을 추가로 읽는 횟수 (1차 + 2회 추가 = 최대 3회 다수결)
const int aiRereadExtraCount = 2;
const int aiRereadMaxReadings = 3;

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

  /// v2.23 — 정규화된 보조색상 · 분할선 (모름/미기재면 null)
  final String? color2;
  final String? line;

  /// 외형 조건을 빼고 각인만으로 다시 찾았는지 (또는 약품명으로 대체했는지)
  final bool relaxed;

  /// 약품명으로 대체 대조했는지
  final bool matchedByName;

  /// v2.21 — AI 각인 오인식 자동 보정 정보 (자동 보정으로 찾은 경우에만 non-null)
  final ImprintAutoCorrection? autoCorrection;

  const AiDbMatch({
    required this.guess,
    required this.result,
    this.shape,
    this.color,
    this.form,
    this.color2,
    this.line,
    this.relaxed = false,
    this.matchedByName = false,
    this.autoCorrection,
  });

  PillItem? get best => result.items.isEmpty ? null : result.items.first;

  /// v2.21 — 오인식 자동 보정으로 찾았는지
  bool get autoCorrected => autoCorrection != null;

  /// v2.21 — 배지 표시용 보정 문구 (예: 'NVR → HVR', 없으면 null)
  String? get autoCorrectionLabel => autoCorrection?.label;
}

/// v2.21 — AI가 읽은 각인을 혼동 문자(H↔N↔M · O↔0 · I↔1↔L · B↔8 · 5↔S · 2↔Z · E↔F · C↔G · U↔V · P↔R)로
/// 1글자씩 치환해 자동 재검색한 결과
class ImprintAutoCorrection {
  /// 보정 전 각인 (정규화: 공백·기호 제거 · 대문자 · '분할선' 제거)
  final String fromFront;
  final String fromBack;

  /// 보정 후 각인 (후보 각인)
  final String toFront;
  final String toBack;

  /// 보정 후보로 다시 검색한 오프라인 DB 결과
  final PillSearchResult result;

  const ImprintAutoCorrection({
    required this.fromFront,
    required this.fromBack,
    required this.toFront,
    required this.toBack,
    required this.result,
  });

  /// 화면 배지용 보정 표기 — 예: 'NVR → HVR' (양쪽이면 '앞 … → … · 뒤 … → …')
  String get label {
    final frontChanged = toFront != fromFront;
    final backChanged = toBack != fromBack;
    if (frontChanged && backChanged) {
      return '앞 $fromFront → $toFront · 뒤 $fromBack → $toBack';
    }
    if (frontChanged) return '$fromFront → $toFront';
    return '$fromBack → $toBack';
  }
}

/// 결과 후보 중 양쪽(또는 한쪽) 각인이 후보 각인과 완전히 같은 항목이 있는지
bool _hasExactFullImprintMatch(PillSearchResult res, String front, String back) {
  for (final it in res.items) {
    final pf = it.pfNorm;
    final pb = it.pbNorm;
    if (front.isNotEmpty && back.isNotEmpty) {
      if ((pf == front && pb == back) || (pf == back && pb == front)) return true;
    } else if (front.isNotEmpty) {
      if (pf == front || pb == front) return true;
    } else if (back.isNotEmpty) {
      if (pf == back || pb == back) return true;
    }
  }
  return false;
}

/// v2.21 — 원래 각인으로 DB 매칭이 0건이고 각인이 2글자 이상일 때,
/// 혼동 그룹 문자로 1글자씩 치환한 후보 각인으로 오프라인 DB를 자동 재검색한다.
/// · 후보는 앞면/뒷면 중 길이 2글자 이상인 쪽을 한 글자씩 바꾼 변형이다 (한쪽 변형 먼저, 남으면 양쪽 동시 변형).
/// · 모양·색상·제형·분할선·보조색상 조건은 searchLocalPillDb가 엄격 일치 우선으로 가중치 반영한다.
/// · 여러 후보가 걸리면 ① 양쪽 각인 완전 일치 ② 외형 조건 엄격 일치 ③ 결과 건수가 적은 후보 순으로 고른다.
ImprintAutoCorrection? findAutoCorrectedImprintMatch(
  List<PillItem> db, {
  String frontTxt = '',
  String backTxt = '',
  String? shape,
  String? color,
  String? form,
  String? line,
  String? color2,
  String nameHint = '',
  int maxCandidates = 48,
}) {
  if (db.isEmpty) return null;
  final fNorm = cleanImprintKey(frontTxt);
  final bNorm = cleanImprintKey(backTxt);
  if (fNorm.isEmpty && bNorm.isEmpty) return null;
  if (fNorm.length < 2 && bNorm.length < 2) return null;

  final fVars = fNorm.length >= 2 ? singleCharConfusableVariants(fNorm) : const <String>[];
  final bVars = bNorm.length >= 2 ? singleCharConfusableVariants(bNorm) : const <String>[];

  // 후보 (앞, 뒤) 목록 — 한쪽만 1글자 치환한 후보를 먼저, 남는 자리는 양쪽 동시 1글자 치환으로 채운다.
  final candidates = <List<String>>[];
  final seen = <String>{};
  void add(String f, String b) {
    if (candidates.length >= maxCandidates) return;
    if (f == fNorm && b == bNorm) return;
    if (seen.add('$f/$b')) candidates.add(<String>[f, b]);
  }

  for (final v in fVars) {
    add(v, bNorm);
  }
  for (final v in bVars) {
    add(fNorm, v);
  }
  for (final fv in fVars) {
    for (final bv in bVars) {
      add(fv, bv);
    }
  }
  if (candidates.isEmpty) return null;

  ImprintAutoCorrection? best;
  var bestExactFull = false;
  var bestStrict = false;
  var bestCount = 0;

  for (final c in candidates) {
    final cf = c[0];
    final cb = c[1];
    final res = searchLocalPillDb(
      db,
      frontTxt: cf,
      backTxt: cb,
      shape: shape,
      color: color,
      form: form,
      line: line,
      color2: color2,
      nameHint: nameHint,
      allowSimilar: false,
    );
    if (res.totalCount == 0) continue;
    final exactFull = _hasExactFullImprintMatch(res, cf, cb);
    final strict = res.isStrictMatch;
    final bool better;
    if (best == null) {
      better = true;
    } else if (exactFull != bestExactFull) {
      better = exactFull;
    } else if (strict != bestStrict) {
      better = strict;
    } else {
      better = res.totalCount < bestCount;
    }
    if (better) {
      best = ImprintAutoCorrection(
        fromFront: fNorm,
        fromBack: bNorm,
        toFront: cf,
        toBack: cb,
        result: res,
      );
      bestExactFull = exactFull;
      bestStrict = strict;
      bestCount = res.totalCount;
    }
  }
  if (best == null) return null;

  // 후보 탐색 중 공유 PillItem.matchedNote가 덮어써졌을 수 있으므로, 최종 후보로 한 번 더 검색해 메모를 복원한다.
  final finalRes = searchLocalPillDb(
    db,
    frontTxt: best.toFront,
    backTxt: best.toBack,
    shape: shape,
    color: color,
    form: form,
    line: line,
    color2: color2,
    nameHint: nameHint,
    allowSimilar: false,
  );
  return ImprintAutoCorrection(
    fromFront: best.fromFront,
    fromBack: best.fromBack,
    toFront: best.toFront,
    toBack: best.toBack,
    result: finalRes,
  );
}

/// AI가 읽은 알약 1개를 오프라인 DB와 대조한다.
/// 1) 앞·뒤 각인 + (맞춰진) 모양·주색상·보조색상·제형·분할선으로 정확/부분 매칭 (v2.21: 유사문자 자동 fallback 제외)
/// 2) 0건이면 외형 조건을 빼고 각인만으로 재검색
/// 3) 앞·뒤 둘 다 있어도 0건이면 앞 각인만으로 재검색
/// 4) v2.21: 그래도 0건이고 각인이 2글자 이상이면 혼동 그룹 1글자 치환 후보로 자동 재검색
/// 5) 각인을 못 읽었거나 그래도 0건이면 AI가 읽은 약품명으로 대조
AiDbMatch matchAiPillGuess(List<PillItem> db, AiPillGuess guess) {
  final shape = matchAiOptionValue(guess.shape, shapeOptions);
  final color = matchAiOptionValue(guess.color, colorOptions);
  final color2 = matchAiOptionValue(guess.color2, colorOptions);
  final form = matchAiOptionValue(guess.form, formOptions);
  final lineNorm = normalizeLineValue(guess.line);
  final line = (lineNorm != null && lineNorm != lineUnknown) ? lineNorm : null;
  final front = guess.frontImprint.trim();
  final back = guess.backImprint.trim();
  final name = guess.name.trim();

  var res = const PillSearchResult(items: [], isStrictMatch: false, totalCount: 0);
  var relaxed = false;
  var matchedByName = false;
  ImprintAutoCorrection? autoCorrection;

  if (front.isNotEmpty || back.isNotEmpty) {
    res = searchLocalPillDb(
      db,
      frontTxt: front,
      backTxt: back,
      shape: shape,
      color: color,
      color2: color2,
      form: form,
      line: line,
      nameHint: name,
      allowSimilar: false,
    );
    if (res.totalCount > 0 && (shape != null || color != null || color2 != null || form != null) && !res.isStrictMatch) {
      // 외형 조건을 모두 만족하는 결과가 없어 각인만으로 대조한 fallback 결과를 쓰는 중
      relaxed = true;
    }
    if (res.totalCount == 0 && (shape != null || color != null || color2 != null || form != null || line != null)) {
      relaxed = true;
      res = searchLocalPillDb(db, frontTxt: front, backTxt: back, nameHint: name, allowSimilar: false);
    }
    if (res.totalCount == 0 && front.isNotEmpty && back.isNotEmpty) {
      relaxed = true;
      res = searchLocalPillDb(db, frontTxt: front, nameHint: name, allowSimilar: false);
    }
    if (res.totalCount == 0) {
      // v2.21 — 오인식 자동 보정: 원래 각인으로 0건 + 각인 2글자 이상 → 혼동 그룹 1글자 치환 후보로 재검색
      final corrected = findAutoCorrectedImprintMatch(
        db,
        frontTxt: front,
        backTxt: back,
        shape: shape,
        color: color,
        form: form,
        line: line,
        color2: color2,
        nameHint: name,
      );
      if (corrected != null) {
        res = corrected.result;
        autoCorrection = corrected;
        relaxed = false; // 자동 보정 결과는 '외형 조건을 빼고' 문구 대신 보정 배지로 안내한다
      }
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
    color2: color2,
    line: line,
    relaxed: relaxed,
    matchedByName: matchedByName,
    autoCorrection: autoCorrection,
  );
}

/// v2.23 — 낱알 1정 AI 판독 1건을 현재 선택 조건 없이 DB와 대조해 본 결과 (저신뢰 자동 재판독 판단용)
class AiDbProbe {
  final PillSearchResult result;
  final String? shape;
  final String? color;
  final String? color2;
  final String? form;
  final String? line;
  final String frontTxt;
  final String backTxt;

  const AiDbProbe({
    required this.result,
    this.shape,
    this.color,
    this.color2,
    this.form,
    this.line,
    required this.frontTxt,
    required this.backTxt,
  });

  int get totalCount => result.totalCount;
  List<PillItem> get items => result.items;

  /// v2.23 — 이 1차 판독이 불확실해 자동 재판독이 필요한지
  bool get isLowConfidence => isLowConfidenceAiReading(
        frontImprint: frontTxt,
        backImprint: backTxt,
        line: line,
        color: color,
        shape: shape,
        form: form,
        dbTotal: result.totalCount,
        dbItems: result.items,
      );
}

/// v2.23 — AI 판독 1건(낱알 1정)을 DB와 대조해 본다 (검색 실행과 별개의 저신뢰 판단용 probe)
AiDbProbe probeAiSingleReading(List<PillItem> db, AiSinglePillResult r) {
  final inputs = normalizeImprintInputs(r.frontImprint, r.backImprint, r.line);
  final lineNorm = normalizeLineValue(inputs.effectiveLine);
  final lineForCond = (lineNorm != null && lineNorm != lineUnknown) ? lineNorm : null;
  final shape = matchAiOptionValue(r.shape, shapeOptions);
  final color = matchAiOptionValue(r.color, colorOptions);
  final color2 = matchAiOptionValue(r.color2, colorOptions);
  final form = matchAiOptionValue(r.form, formOptions);
  final res = searchLocalPillDb(
    db,
    frontTxt: inputs.front,
    backTxt: inputs.back,
    shape: shape,
    color: color,
    color2: color2,
    form: form,
    line: lineForCond,
    allowSimilar: false,
  );
  return AiDbProbe(
    result: res,
    shape: shape,
    color: color,
    color2: color2,
    form: form,
    line: lineNorm,
    frontTxt: inputs.front,
    backTxt: inputs.back,
  );
}

/// v2.23 — 다중 스캔 AI 대조 결과 1건이 저신뢰인지 (각인 없음 · 분할선 모름 · 외형 모두 모름 · DB 0건 · 후보 6건 이상 + 이름 불일치)
bool isLowConfidenceAiMatch(AiDbMatch m) => isLowConfidenceAiReading(
      frontImprint: m.guess.frontImprint,
      backImprint: m.guess.backImprint,
      line: m.line ?? m.guess.line,
      color: m.color,
      shape: m.shape,
      form: m.form,
      dbTotal: m.result.totalCount,
      dbItems: m.result.items,
      nameHint: m.guess.name,
    );

/// v2.23 — 다중 스캔 1차 판독 결과 전체가 저신뢰인지 (비어 있거나 한 알이라도 저신뢰면 true)
bool isLowConfidenceMultiResult(AiMultiPillResult res, List<AiDbMatch> matches) {
  if (res.pills.isEmpty || matches.isEmpty) return true;
  return matches.any(isLowConfidenceAiMatch);
}

/// v2.23 — 낱알 1정 1~3회 판독을 필드별 다수결로 합친다 (웹앱 app.py 다수결 이식)
/// · 분할선은 과반이 없으면 '모름'으로 둔다. 나머지 필드는 과반이 없으면 1차 판독값.
AiSinglePillResult mergeSingleReadings(List<AiSinglePillResult> readings) {
  if (readings.isEmpty) return const AiSinglePillResult();
  if (readings.length == 1) return readings.first;
  final first = readings.first;
  return AiSinglePillResult(
    frontImprint: majorityPick([for (final r in readings) r.frontImprint], first.frontImprint),
    backImprint: majorityPick([for (final r in readings) r.backImprint], first.backImprint),
    shape: majorityPick([for (final r in readings) r.shape], first.shape),
    color: majorityPick([for (final r in readings) r.color], first.color),
    color2: majorityPick([for (final r in readings) r.color2], first.color2),
    form: majorityPick([for (final r in readings) r.form], first.form),
    line: majorityPick([for (final r in readings) r.line], lineUnknown),
    confidence: first.confidence,
    note: first.note,
  );
}

/// v2.23 — 다중 스캔 1~3회 판독을 알약 순서별로 필드별 다수결 합치기
AiMultiPillResult mergeMultiReadings(List<AiMultiPillResult> readings) {
  if (readings.isEmpty) return const AiMultiPillResult(pills: []);
  if (readings.length == 1) return readings.first;
  var maxCount = 0;
  for (final r in readings) {
    if (r.pills.length > maxCount) maxCount = r.pills.length;
  }
  final merged = <AiPillGuess>[];
  for (var i = 0; i < maxCount; i++) {
    final present = <AiPillGuess>[];
    for (final r in readings) {
      if (i < r.pills.length) present.add(r.pills[i]);
    }
    if (present.isEmpty) continue;
    final first = present.first;
    merged.add(AiPillGuess(
      name: majorityPick([for (final g in present) g.name], first.name),
      frontImprint: majorityPick([for (final g in present) g.frontImprint], first.frontImprint),
      backImprint: majorityPick([for (final g in present) g.backImprint], first.backImprint),
      shape: majorityPick([for (final g in present) g.shape], first.shape),
      color: majorityPick([for (final g in present) g.color], first.color),
      color2: majorityPick([for (final g in present) g.color2], first.color2),
      form: majorityPick([for (final g in present) g.form], first.form),
      line: majorityPick([for (final g in present) g.line], lineUnknown),
      confidence: first.confidence,
      note: first.note,
    ));
  }
  return AiMultiPillResult(pills: merged, note: readings.first.note);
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
