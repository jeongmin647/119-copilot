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

// v2.27 — 처방전·약품명 검색이 같이 쓰는 이름 정규화·유사 이름 보정 도우미는 pill_engine.dart 로 이전했다.
//         (순환 import 방지 · 기존에 ai_db_match.dart 만 import 하던 코드 호환용 재수출)
export 'pill_engine.dart'
    show
        normalizeRxDrugName,
        rxCanonicalNameKey,
        rxLatinLetterToKorean,
        rxKoreanLetterToLatin,
        stripRxDose,
        doseTokensOf;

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

  // v2.29.1 — PillItem.matchedNote가 결과별 복사본으로 격리되어(v2.29) 후보 탐색이 메모를 덮어쓰지 않는다.
  // 같은 검색을 한 번 더 돌리던 헛스캔을 제거하고 best.result를 그대로 쓴다.
  return best;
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

String _normGuessField(String s) => s.trim().toLowerCase().replaceAll(RegExp(r'\s+'), '');

/// v2.29.1 — 각인 유사도 (같음 10 · 포함 5 · 1글자 차이 4 · 무관 0)
/// · 같은 길이는 자리별 1글자 치환만 센다 (v2.29 버그: NVR ↔ HVR 같은 치환에서 i를 올리지 않아 0점으로 떨어졌다).
/// · 길이 차가 1일 때만 투포인터 삽입/삭제 로직을 탄다.
int _imprintAlignmentSimilarity(String a, String b) {
  final x = _normGuessField(a);
  final y = _normGuessField(b);
  if (x.isEmpty || y.isEmpty) return 0;
  if (x == y) return 10;
  if (x.length >= 2 && y.length >= 2 && (x.contains(y) || y.contains(x))) return 5;
  final lenDiff = (x.length - y.length).abs();
  if (lenDiff == 0) {
    var diff = 0;
    for (var i = 0; i < x.length; i++) {
      if (x[i] != y[i]) {
        diff += 1;
        if (diff > 1) break;
      }
    }
    if (diff <= 1) return 4;
  } else if (lenDiff == 1) {
    final longer = x.length > y.length ? x : y;
    final shorter = x.length > y.length ? y : x;
    var i = 0;
    var j = 0;
    var diff = 0;
    while (i < shorter.length && j < longer.length) {
      if (shorter[i] == longer[j]) {
        i += 1;
        j += 1;
      } else {
        diff += 1;
        j += 1;
        if (diff > 1) break;
      }
    }
    diff += longer.length - j;
    if (diff <= 1) return 4;
  }
  return 0;
}

/// v2.29.1 — 테스트에서 각인 유사도 점수(같음 10 · 포함 5 · 1글자 차이 4 · 무관 0)를 검증하기 위한 공개 래퍼
int imprintAlignmentSimilarityForTest(String a, String b) => _imprintAlignmentSimilarity(a, b);

/// v2.29 — 다중 스캔 재판독 결과의 같은 알약끼리 맞추기 위한 유사도 점수 (각인 · 외형 · 약품명)
int _guessAlignmentScore(AiPillGuess a, AiPillGuess b) {
  var score = _imprintAlignmentSimilarity(a.frontImprint, b.frontImprint) +
      _imprintAlignmentSimilarity(a.backImprint, b.backImprint);
  final aShape = _normGuessField(a.shape);
  final bShape = _normGuessField(b.shape);
  if (aShape.isNotEmpty && aShape == bShape) score += 2;
  final aColor = _normGuessField(a.color);
  final bColor = _normGuessField(b.color);
  if (aColor.isNotEmpty && aColor == bColor) score += 2;
  final aColor2 = _normGuessField(a.color2);
  final bColor2 = _normGuessField(b.color2);
  if (aColor2.isNotEmpty && aColor2 == bColor2) score += 1;
  final aForm = _normGuessField(a.form);
  final bForm = _normGuessField(b.form);
  if (aForm.isNotEmpty && aForm == bForm) score += 1;
  final aName = _normGuessField(a.name);
  final bName = _normGuessField(b.name);
  if (aName.isNotEmpty && aName == bName) score += 3;
  return score;
}

/// v2.23 — 다중 스캔 1~3회 판독을 알약 순서별로 필드별 다수결 합치기
/// · v2.29: 단순 인덱스가 아니라 각인/외형 유사도로 같은 알약을 짝지어 합친다.
///   빈 문자열·공백만 있는 값은 majorityPick이 투표에서 제외해 실제 판독값을 덮어쓰지 않는다.
AiMultiPillResult mergeMultiReadings(List<AiMultiPillResult> readings) {
  if (readings.isEmpty) return const AiMultiPillResult(pills: []);
  if (readings.length == 1) return readings.first;
  final clusters = <List<AiPillGuess>>[];
  final firstPills = readings.first.pills;
  for (var i = 0; i < firstPills.length; i++) {
    clusters.add(<AiPillGuess>[firstPills[i]]);
  }
  final baseCount = firstPills.length;

  for (var r = 1; r < readings.length; r++) {
    final pills = readings[r].pills;
    if (pills.isEmpty) continue;
    // (클러스터, 알약, 점수) 쌍을 점수 높은 순으로 1:1 배정
    final pairs = <List<int>>[];
    for (var ci = 0; ci < clusters.length; ci++) {
      final anchor = clusters[ci].first;
      for (var pi = 0; pi < pills.length; pi++) {
        pairs.add([ci, pi, _guessAlignmentScore(anchor, pills[pi])]);
      }
    }
    pairs.sort((a, b) {
      final s = b[2].compareTo(a[2]);
      if (s != 0) return s;
      final ad = (a[0] - a[1]).abs();
      final bd = (b[0] - b[1]).abs();
      if (ad != bd) return ad.compareTo(bd);
      if (a[0] != b[0]) return a[0].compareTo(b[0]);
      return a[1].compareTo(b[1]);
    });
    final usedClusters = <int>{};
    final usedPills = <int>{};
    for (final p in pairs) {
      final ci = p[0];
      final pi = p[1];
      if (p[2] <= 0) continue;
      if (usedClusters.contains(ci) || usedPills.contains(pi)) continue;
      clusters[ci].add(pills[pi]);
      usedClusters.add(ci);
      usedPills.add(pi);
    }
    // 유사도가 0인 남은 알약은 같은 순번의 빈 클러스터에 배정한다(기존 인덱스 정합성 유지).
    for (var pi = 0; pi < pills.length; pi++) {
      if (usedPills.contains(pi)) continue;
      if (pi < baseCount && !usedClusters.contains(pi)) {
        clusters[pi].add(pills[pi]);
        usedClusters.add(pi);
        usedPills.add(pi);
      }
    }
    // 그래도 남는 알약(인식 개수가 늘어난 경우)은 새 항목으로 보존한다.
    for (var pi = 0; pi < pills.length; pi++) {
      if (usedPills.contains(pi)) continue;
      clusters.add(<AiPillGuess>[pills[pi]]);
    }
  }

  final merged = <AiPillGuess>[];
  for (final present in clusters) {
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
/// · v2.29: `(수출용)`·`(내수용)` 같은 앞쪽 태그 괄호와 함량만 적힌 괄호는 건너뛰고 실제 성분 괄호를 뽑는다.
///   예: '타이레놀정500밀리그램(수출용)(아세트아미노펜)' → '아세트아미노펜'
String extractIngredientFromItemName(String itemName) {
  final matches = RegExp(r'[\(（]([^\)）]+)[\)）]').allMatches(itemName);
  if (matches.isEmpty) return '';
  String? firstRaw;
  String? firstNonTag;
  for (final m in matches) {
    final raw = (m.group(1) ?? '').trim();
    if (raw.isEmpty) continue;
    firstRaw ??= raw;
    if (_isIngredientTagParen(raw)) continue;
    firstNonTag ??= raw;
  }
  // 괄호 안에 '10밀리그램'만 있거나 영문만 있으면서 태그가 아니면 그대로 돌려준다(기존 동작 유지).
  return firstNonTag ?? firstRaw ?? '';
}

/// 성분명이 아니라 앞쪽에 붙는 분류·수출 태그 괄호인지 (예: '수출용', '내수용', '수출용/내수용', '원료약', '완제품')
bool _isIngredientTagParen(String s) {
  final t = s.replaceAll(RegExp(r'\s+'), '');
  if (t.isEmpty) return false;
  if (t.contains('수출') || t.contains('내수')) return true;
  if (const {'원료약', '완제품', '전문의약품', '일반의약품', '처방의약품', '비급여', '급여'}.contains(t)) {
    return true;
  }
  // 함량만 적힌 괄호(예: '10밀리그램', '500mg')는 성분명이 아니다.
  if (RegExp(r'^[0-9.]+\s*(밀리그램|밀리그람|그램|그람|마이크로그램|마이크로그람|밀리리터|mg|mcg|g|ml|%)(?:/[0-9.]+\s*[a-zA-Z가-힣]+)?$', caseSensitive: false)
      .hasMatch(t)) {
    return true;
  }
  return false;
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

/// v2.27 — 처방전 약품명 1개를 오프라인 DB에서 대조한다.
/// 실제 매칭 규칙(영문 약자↔한글·용량 단위 통일·용량 우선 정렬·정확 일치 0건일 때만 유사 이름 보정)은
/// pill_engine.dart 의 [searchDrugNameByRules] 에 있으며, 수동 '약품명 검색' 탭([searchDrugNameMatch])과 같은 규칙을 쓴다.
NameSearchResult searchRxDrugName(List<PillItem> db, String aiName, {int limit = 5}) =>
    searchDrugNameByRules(db, aiName, limit: limit);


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
