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
  double? aiConfidence,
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
      aiConfidence: aiConfidence,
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
    aiConfidence: aiConfidence,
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
      aiConfidence: guess.confidence,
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
        aiConfidence: guess.confidence,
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
    aiConfidence: r.confidence,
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

/// 처방전에서 AI가 읽은 약품명 1개와 오프라인 DB 대조 결과 (v2.24: 경로별 후보 · 모름 행 확장)
class RxDrugMatch {
  final String aiName;
  final NameSearchResult result;

  /// v2.24 — 원본 판독 줄 (EDI 코드 · 성분명 · 함량)
  final RxRow row;

  /// v2.24 — 경로별로 합친 후보 목록 (이름 일치 · 성분 일치 등)
  final List<RxMatchCandidate> candidates;

  /// v2.24 — 이름 대조와 성분 대조의 1순위가 서로 다르면 true (임의 선택 금지 · 확인 필요)
  final bool needsConfirmation;

  /// v2.24 — 사진에서 읽지 못한 '모름' 행인지
  final bool isUnknownRow;

  /// v2.26 — 1순위 후보의 대조 경로 구분 (exact_name · similar_name · ingredient · mixed · none)
  final String matchSource;

  const RxDrugMatch({
    required this.aiName,
    required this.result,
    this.row = const RxRow(),
    this.candidates = const [],
    this.needsConfirmation = false,
    this.isUnknownRow = false,
    this.matchSource = rxMatchSourceNone,
  });

  PillItem? get best => result.items.isEmpty ? null : result.items.first;

  /// v2.26 — 유사 이름(1글자 오독 보정)으로 맞은 행인지 (절대 '이름 일치'로 표시하지 않는다)
  bool get similarNameUsed => matchSource == rxMatchSourceSimilar;
}

/// v2.24 — 경로별 대조로 맞은 후보 1건 (어떤 경로로 맞았는지 칩으로 표시)
class RxMatchCandidate {
  final PillItem item;
  final List<String> paths;

  /// v2.26 — 이 후보의 대조 경로 구분 (exact_name · similar_name · ingredient · mixed · none)
  final String matchSource;

  /// v2.26 — 처방전 약품명의 용량과 DB 품목 용량을 비교했는지
  final bool doseChecked;

  /// v2.26 — 용량이 일치하는지 (doseChecked=true일 때만 의미)
  final bool doseMatched;

  const RxMatchCandidate({
    required this.item,
    required this.paths,
    this.matchSource = rxMatchSourceNone,
    this.doseChecked = false,
    this.doseMatched = false,
  });

  bool hasPath(String path) => paths.contains(path);

  /// v2.26 — 화면 배지용 용량 라벨 ('용량 일치' · '용량 불일치' · 비교 안 함이면 null)
  String? get doseLabel => !doseChecked ? null : (doseMatched ? rxDoseMatch : rxDoseMismatch);
}

const String rxPathName = '이름 일치';
const String rxPathSimilarName = '유사 이름 · 확인 필요';
const String rxPathIngredient = '성분 일치';
const String rxPathCode = '코드 일치';

/// v2.26 — 처방전 약품명 용량 비교 배지
const String rxDoseMatch = '용량 일치';
const String rxDoseMismatch = '용량 불일치';

/// v2.26 — 대조 경로 구분 (matchSource)
const String rxMatchSourceExact = 'exact_name';
const String rxMatchSourceSimilar = 'similar_name';
const String rxMatchSourceIngredient = 'ingredient';
const String rxMatchSourceMixed = 'mixed';
const String rxMatchSourceNone = 'none';

String _rxItemKey(PillItem item) {
  final seq = item.itemSeq.trim();
  if (seq.isNotEmpty) return 'seq:$seq';
  return 'sig:${item.itemName.trim()}|${item.printFront.trim()}|${item.printBack.trim()}';
}

/// 한글·영문·괄호를 정리해 성분 비교용 문자열로 만든다.
String normalizeIngredientText(String s) =>
    s.replaceAll(RegExp(r'[\s\-·•,()（）]'), '').toLowerCase();

const List<String> _saltSuffixes = [
  '타르타르산염', '시트르산염', '말레산염', '베실산염', '메실산염', '푸마르산염', '숙신산염', '아세트산염',
  '포스페이트', '에탄올아민', '디에탄올아민', '글리시네이트', '에스실레이트', '황산염', '염산염', '브롬화물',
  '염화물', '질산염', '인산염', '수화물', '이수화물', '삼수화물', '칼슘', '나트륨', '마그네슘', '칼륨', '염',
];

/// 염·수화물 접미사를 뗀 성분 핵심 (예: '클로피도그렐황산염' → '클로피도그렐')
String coreIngredient(String s) {
  var x = normalizeIngredientText(s);
  var changed = true;
  while (changed) {
    changed = false;
    for (final suf in _saltSuffixes) {
      if (x.length > suf.length + 1 && x.endsWith(suf)) {
        x = x.substring(0, x.length - suf.length);
        changed = true;
      }
    }
  }
  return x;
}

/// ITEM_NAME 괄호 안 성분명 추출 (예: '페라트라정2.5밀리그램(레트로졸)' → '레트로졸')
String extractIngredientFromItemName(String itemName) {
  final m = RegExp(r'[\(（]([^\)）]+)[\)）]').firstMatch(itemName);
  final raw = m == null ? '' : m.group(1)!.trim();
  // 괄호 안에 '10밀리그램'만 있거나 영문만인 경우도 그대로 돌려준다.
  return raw;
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

/// 문자열에 적힌 함량 토큰을 정규화한다 (예: '500mg' → '500mg', '16/12.5밀리그램' → ['16mg','12.5mg'])
List<String> doseTokensOf(String text) {
  final out = <String>[];
  final re = RegExp(
    r'(\d+(?:\.\d+)?)\s*(?:/\s*)?(\d+(?:\.\d+)?)?\s*(밀리그램|밀리그람|마이크로그램|마이크로그람|그램|그람|밀리리터|mg|mcg|㎍|㎎|㎖|g|ml|%)',
    caseSensitive: false,
  );
  for (final m in re.allMatches(text)) {
    final unit = _doseUnitClass(m.group(3) ?? '');
    final n1 = _canonicalNum(m.group(1)!);
    final tok1 = '$n1$unit';
    if (!out.contains(tok1)) out.add(tok1);
    final g2 = m.group(2);
    if (g2 != null && g2.isNotEmpty) {
      final n2 = _canonicalNum(g2);
      final tok2 = '$n2$unit';
      if (!out.contains(tok2)) out.add(tok2);
    }
  }
  return out;
}

/// 성분명으로 후보 약을 찾는다 (DB에 별도 성분 필드가 없어 ITEM_NAME 괄호 성분명·함량 표기를 이용).
/// · [strength]가 있으면 정규화 함량 토큰이 ITEM_NAME 표기와 모두 맞는 약만 남긴다 (추측으로 채우지 않음).
NameSearchResult searchRxByIngredient(
  List<PillItem> db,
  String ingredient,
  String strength, {
  int limit = 5,
}) {
  final q = normalizeIngredientText(ingredient);
  if (q.isEmpty) return const NameSearchResult(items: [], totalCount: 0);
  final qCore = coreIngredient(q);
  final qDoses = doseTokensOf(strength);
  final scored = <List<Object>>[];
  for (var i = 0; i < db.length; i++) {
    final item = db[i];
    final paren = extractIngredientFromItemName(item.itemName);
    final ing = normalizeIngredientText(paren);
    final nameNorm = normalizeIngredientText(item.itemName);
    int ingScore = 9;
    if (ing.isNotEmpty) {
      final ingCore = coreIngredient(ing);
      if (ing == q) {
        ingScore = 0;
      } else if (q.length >= 2 && ing.contains(q)) {
        ingScore = 1;
      } else if (ing.length >= 2 && q.contains(ing)) {
        ingScore = 2;
      } else if (qCore.length >= 2 && ingCore == qCore) {
        ingScore = 3;
      } else if (qCore.length >= 2 && (ingCore.contains(qCore) || qCore.contains(ingCore))) {
        ingScore = 4;
      }
    }
    if (ingScore == 9 && qCore.length >= 2 && nameNorm.contains(qCore)) {
      ingScore = 5;
    }
    if (ingScore == 9) continue;
    if (qDoses.isNotEmpty) {
      final itemDoses = doseTokensOf(item.itemName);
      if (itemDoses.isEmpty) continue;
      final allPresent = qDoses.every(itemDoses.contains);
      if (!allPresent) continue;
    }
    scored.add([item, ingScore * 100000 + i]);
  }
  scored.sort((a, b) => (a[1] as int).compareTo(b[1] as int));
  return NameSearchResult(
    items: scored.take(limit).map((e) => e[0] as PillItem).toList(),
    totalCount: scored.length,
  );
}

/// v2.24 — 약봉투·조제내역서의 한 줄을 4중 대조 순서로 DB와 맞춘다.
/// ① 약봉투 바코드/QR 값은 DB에 대조표(필드)가 없어 표시만 한다 (scan_tab에서 표시).
/// ② 9자리 EDI 코드는 인식 표시만 하고 대조하지 않는다 (DB에 EDI 필드 없음).
/// ③ 약품명 정규화 대조 (이름 일치)
/// ④ 성분명+함량 대조 (성분 일치 — ITEM_NAME 괄호 성분명·함량 표기에서 추출)
/// ③·④의 1순위가 서로 다르면 임의 선택하지 않고 둘 다 후보로 두며 needsConfirmation=true.
RxDrugMatch matchRxRow(List<PillItem> db, RxRow row) {
  if (row.isUnknown || isRxUnknownName(row.name)) {
    return RxDrugMatch(
      aiName: '모름',
      result: const NameSearchResult(items: [], totalCount: 0),
      row: row,
      isUnknownRow: true,
    );
  }
  final byName = row.name.trim().isEmpty
      ? const NameSearchResult(items: [], totalCount: 0)
      : searchRxDrugName(db, row.name, limit: 5);
  final byIng = row.ingredient.trim().isEmpty
      ? const NameSearchResult(items: [], totalCount: 0)
      : searchRxByIngredient(db, row.ingredient, row.strength, limit: 5);

  // v2.26 — 유사 이름(1글자 오독 보정) 결과는 '이름 일치'가 아니라 '유사 이름 · 확인 필요' 경로로 표시한다.
  final namePath = byName.similarName ? rxPathSimilarName : rxPathName;

  // 경로별 후보 병합 (중복 제거 · 순서 유지)
  final merged = <String, List<Object>>{};
  void addItem(PillItem item, String path) {
    final key = _rxItemKey(item);
    final entry = merged.putIfAbsent(key, () => [item, <String>[]]);
    final paths = entry[1] as List<String>;
    if (!paths.contains(path)) paths.add(path);
  }

  for (final it in byIng.items) {
    addItem(it, rxPathIngredient);
  }
  for (final it in byName.items) {
    addItem(it, namePath);
  }

  final nameTop = byName.items.isEmpty ? null : byName.items.first;
  final ingTop = byIng.items.isEmpty ? null : byIng.items.first;
  final needsConfirmation = nameTop != null &&
      ingTop != null &&
      _rxItemKey(nameTop) != _rxItemKey(ingTop);

  // v2.26 — 처방전 약품명에 적힌 용량(예: 30mg · 0.5mg)과 DB 품목 용량을 비교한다.
  final nameDoses = doseTokensOf(row.name);
  final qDoses = nameDoses.isNotEmpty ? nameDoses : doseTokensOf(row.strength);

  final rawCandidates = merged.values
      .map((e) => RxMatchCandidate(item: e[0] as PillItem, paths: List<String>.from(e[1] as List)))
      .toList();
  final checked = <RxMatchCandidate>[];
  for (final c in rawCandidates) {
    final itemDoses = doseTokensOf(c.item.itemName);
    final doseChecked = qDoses.isNotEmpty && itemDoses.isNotEmpty;
    final doseMatched = doseChecked && qDoses.every(itemDoses.contains);
    checked.add(RxMatchCandidate(
      item: c.item,
      paths: c.paths,
      matchSource: _rxMatchSourceOfPaths(c.paths),
      doseChecked: doseChecked,
      doseMatched: doseMatched,
    ));
  }

  // v2.26 — 용량 일치 후보 우선 → 두 경로 모두 맞은 후보 → 이름 일치 → 유사 이름 → 성분 일치 순
  int pathRank(RxMatchCandidate c) {
    if (c.hasPath(rxPathName)) return 0;
    if (c.hasPath(rxPathSimilarName)) return 1;
    if (c.hasPath(rxPathIngredient)) return 2;
    return 3;
  }
  checked.sort((a, b) {
    if (qDoses.isNotEmpty) {
      final aDose = a.doseMatched ? 0 : 1;
      final bDose = b.doseMatched ? 0 : 1;
      if (aDose != bDose) return aDose.compareTo(bDose);
    }
    final aBoth = a.paths.length > 1 ? 0 : 1;
    final bBoth = b.paths.length > 1 ? 0 : 1;
    if (aBoth != bBoth) return aBoth.compareTo(bBoth);
    return pathRank(a).compareTo(pathRank(b));
  });
  var ordered = checked;
  if (ordered.length > 8) ordered = ordered.sublist(0, 8);
  final items = ordered.map((c) => c.item).toList();
  final topSource = ordered.isEmpty ? rxMatchSourceNone : ordered.first.matchSource;
  return RxDrugMatch(
    aiName: row.name,
    result: NameSearchResult(items: items, totalCount: items.length),
    row: row,
    candidates: ordered,
    needsConfirmation: needsConfirmation,
    matchSource: topSource,
  );
}

/// v2.26 — 후보의 대조 경로 목록을 matchSource 코드로 요약
String _rxMatchSourceOfPaths(List<String> paths) {
  if (paths.contains(rxPathSimilarName)) return rxMatchSourceSimilar;
  if (paths.contains(rxPathName)) {
    return paths.length > 1 ? rxMatchSourceMixed : rxMatchSourceExact;
  }
  if (paths.contains(rxPathIngredient)) return rxMatchSourceIngredient;
  return rxMatchSourceNone;
}

/// v2.24 — rx 판독 결과 전체를 줄 단위 4중 대조 (모름 행 포함 · 순서 유지)
List<RxDrugMatch> matchRxRows(List<PillItem> db, AiRxResult res) =>
    [for (final row in res.effectiveRows) matchRxRow(db, row)];

// ───────────────────────── v2.26 처방전 약품명 정규화 · 영문 약자 · 유사 이름 보정 ─────────────────────────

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

/// v2.26 — DB 목록별 정규 키 캐시 (25,551건을 매번 변환하지 않는다)
final Expando<List<String>> _rxCanonicalKeyCache = Expando<List<String>>('rxCanonicalKeys');

List<String> _rxCanonicalKeysOf(List<PillItem> db) {
  final cached = _rxCanonicalKeyCache[db];
  if (cached != null) return cached;
  final keys = [for (final it in db) rxCanonicalNameKey(it.itemName)];
  _rxCanonicalKeyCache[db] = keys;
  return keys;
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
  final int distance;
  final int lengthPenalty;
  final int order;
  const _RxFuzzyHit(this.item, this.distance, this.lengthPenalty, this.order);
}

/// v2.26 — 영문↔한글 약자·용량 단위·괄호 차이까지 정규 키로 맞추는 이름 대조
NameSearchResult _searchRxByNameCanonical(List<PillItem> db, String query, {int limit = 40}) {
  final qKey = rxCanonicalNameKey(query);
  if (qKey.isEmpty) return const NameSearchResult(items: [], totalCount: 0);
  final keys = _rxCanonicalKeysOf(db);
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

/// v2.26 — 한글 음절인지 (한글 1자 오독만 보정하기 위한 검사)
bool _isHangulSyllable(String ch) {
  if (ch.length != 1) return false;
  final c = ch.codeUnitAt(0);
  return c >= 0xAC00 && c <= 0xD7A3;
}

/// v2.26 — 편집거리가 1 이하인지 (한글 1자 치환·삽입·삭제만 허용, 숫자·영문 차이는 보정하지 않는다)
/// 같으면 0, 한글 1자 차이면 1, 그 밖에는 -1.
int _rxEditDistanceWithinOne(String a, String b) {
  if (a == b) return 0;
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
    if (diff < 0) return 0;
    if (!(_isHangulSyllable(a[diff]) && _isHangulSyllable(b[diff]))) return -1;
    return 1;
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
/// · 보수적 조건: 약품명 핵심 길이 4자 이상, 편집거리 1 이하(한글 1자), 용량 토큰 일치, 괄호 성분명 제외.
/// · 결과는 항상 similarName=true → 호출부에서 '유사 이름 · 확인 필요'로 표시(절대 '이름 일치'로 표시하지 않음).
NameSearchResult _searchRxDrugNameFuzzy(List<PillItem> db, String raw, {int limit = 5}) {
  final qKey = rxCanonicalNameKey(raw);
  final qCoreKey = rxCanonicalNameKey(stripRxDose(raw));
  // 보수적 조건 — 용량을 뗀 제품명 핵심이 4자 이상이어야 한다.
  if (qCoreKey.length < 4 || qKey.length < 4) return const NameSearchResult(items: [], totalCount: 0);
  final keys = _rxCanonicalKeysOf(db);
  final hits = <_RxFuzzyHit>[];
  for (var i = 0; i < db.length; i++) {
    final item = db[i];
    final k = keys[i];
    if (k.length < 4) continue;
    if ((k.length - qKey.length).abs() > 1) continue;
    if (!_rxDoseMatchesForFuzzy(raw, item)) continue;
    final dist = _rxEditDistanceWithinOne(qKey, k);
    if (dist != 1) continue; // 0이면 정확 일치 단계에서 이미 찾는다
    hits.add(_RxFuzzyHit(item, dist, k.length == qKey.length ? 0 : 1, i));
  }
  if (hits.isEmpty) return const NameSearchResult(items: [], totalCount: 0);
  hits.sort((a, b) {
    if (a.distance != b.distance) return a.distance.compareTo(b.distance);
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
NameSearchResult? _rxSearchOne(List<PillItem> db, String query, int scanLimit) {
  if (query.isEmpty) return null;
  var res = searchDrugByName(db, query, limit: scanLimit);
  if (res.totalCount > 0) return res;
  res = _searchRxByNameCanonical(db, query, limit: scanLimit);
  if (res.totalCount > 0) return res;
  return null;
}

/// 처방전 약품명 1개를 오프라인 DB에서 찾는다.
/// AI가 용량 표기를 다르게 적거나(500mg ↔ 500밀리그램 ↔ 500밀리그람) 제형 접미사가 붙어도 찾도록
/// 단계적으로 줄여 재시도하고, 후보는 AI가 읽은 이름과 가장 비슷한 순으로 고른다.
/// v2.26 — ① 영문 약자 ↔ 한글 발음 표기 정규화(PMS↔피엠에스) ② 용량 우선 정렬
///        ③ 정확 일치 0건일 때만 한글 1글자 오독 유사 이름 보정(similarName=true → '유사 이름 · 확인 필요')
NameSearchResult searchRxDrugName(List<PillItem> db, String aiName, {int limit = 5}) {
  final raw = aiName.trim();
  if (raw.isEmpty) return const NameSearchResult(items: [], totalCount: 0);
  const scanLimit = 40;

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
      return _rerankRxCandidates(raw, res, limit);
    }
  }

  // v2.26 — 정확(정규화) 일치가 0건일 때만 유사 이름 1글자 오독 보정 (항상 similarName=true)
  return _searchRxDrugNameFuzzy(db, raw, limit: limit);
}

/// 처방전 약품명 목록을 한꺼번에 DB와 대조한다 (순서 유지)
List<RxDrugMatch> matchRxDrugNames(List<PillItem> db, List<String> drugNames) {
  final out = <RxDrugMatch>[];
  for (final name in drugNames) {
    final trimmed = name.trim();
    if (trimmed.isEmpty) continue;
    final res = searchRxDrugName(db, trimmed);
    out.add(RxDrugMatch(
      aiName: trimmed,
      result: res,
      matchSource: res.similarName
          ? rxMatchSourceSimilar
          : (res.totalCount > 0 ? rxMatchSourceExact : rxMatchSourceNone),
    ));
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
