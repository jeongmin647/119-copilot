// 119 약물스캔 — 오프라인 엔진 단위 테스트 (실제 내장 DB 25,551건 사용)

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../lib/core/pill_engine.dart';

void main() {
  late List<PillItem> db;

  setUpAll(() {
    db = decodePillDbGz(File('assets/pills_db.json.gz').readAsBytesSync());
  });

  test('내장 식약처 낱알 DB 25,551건 로드', () {
    expect(db.length, 25551);
  });

  test('각인 단독 DWLXN → amber(외형/뒷면 확인 필요)', () {
    final res = searchLocalPillDb(db, frontTxt: 'DWLXN');
    expect(res.totalCount, 1);
    final conf = calcPillConfidence(
      res.items,
      res.totalCount,
      frontClean: 'DWLXN',
      backClean: '',
      isStrictMatch: res.isStrictMatch,
    );
    expect(conf.level, 'amber');
    expect(conf.text, contains('조건 일치 1건'));
  });

  test('유사문자 보정 DW1XN → amber(DWLXN과 동일 후보)', () {
    final plain = searchLocalPillDb(db, frontTxt: 'DWLXN');
    final sim = searchLocalPillDb(db, frontTxt: 'DW1XN');
    expect(sim.totalCount, plain.totalCount);
    expect(sim.items.first.itemName, plain.items.first.itemName);
    final conf = calcPillConfidence(
      sim.items,
      sim.totalCount,
      frontClean: 'DW1XN',
      backClean: '',
      isStrictMatch: sim.isStrictMatch,
    );
    expect(conf.level, 'amber');
    expect(conf.text, contains('유사문자 보정 일치 1건'));
  });

  test('양면 각인 75/1171 → green 확정에 가까움 (플라빅스)', () {
    final res = searchLocalPillDb(db, frontTxt: '75', backTxt: '1171');
    expect(res.totalCount, 1);
    expect(res.items.first.itemName, contains('플라빅스'));
    final conf = calcPillConfidence(
      res.items,
      res.totalCount,
      frontClean: '75',
      backClean: '1171',
      isStrictMatch: res.isStrictMatch,
    );
    expect(conf.level, 'green');
  });

  test('한쪽 각인 75 단독 → red 불확실 (후보 501건)', () {
    final res = searchLocalPillDb(db, frontTxt: '75');
    expect(res.totalCount, 501);
    final conf = calcPillConfidence(
      res.items,
      res.totalCount,
      frontClean: '75',
      backClean: '',
      isStrictMatch: res.isStrictMatch,
    );
    expect(conf.level, 'red');
    expect(conf.text, contains('501건'));
  });

  test('없는 각인 QAONLYZZ999 → red 일치 후보 없음', () {
    final res = searchLocalPillDb(db, frontTxt: 'QAONLYZZ999');
    expect(res.totalCount, 0);
    final conf = calcPillConfidence(
      res.items,
      res.totalCount,
      frontClean: 'QAONLYZZ999',
      backClean: '',
      isStrictMatch: res.isStrictMatch,
    );
    expect(conf.level, 'red');
    expect(conf.text, contains('일치 후보 없음'));
  });

  test('DWLXN + 분홍 → green / DWLXN + 분할선 없음 → amber(분할선 불일치)', () {
    final pink = searchLocalPillDb(db, frontTxt: 'DWLXN', color: '분홍');
    final pinkConf = calcPillConfidence(
      pink.items,
      pink.totalCount,
      frontClean: 'DWLXN',
      backClean: '',
      color: '분홍',
      isStrictMatch: pink.isStrictMatch,
    );
    expect(pinkConf.level, 'green');

    final noLine = searchLocalPillDb(db, frontTxt: 'DWLXN', line: '없음');
    final noLineConf = calcPillConfidence(
      noLine.items,
      noLine.totalCount,
      frontClean: 'DWLXN',
      backClean: '',
      line: '없음',
      isStrictMatch: noLine.isStrictMatch,
    );
    expect(noLineConf.level, 'amber');
    expect(noLineConf.text, contains('분할선 불일치'));
  });

  test('약품명 즉시 검색 — 타이레놀/비아그라/플라빅스', () {
    final tylenol = searchDrugByName(db, '타이레놀', limit: 40);
    expect(tylenol.totalCount, greaterThan(0));
    expect(tylenol.items.first.itemName, contains('타이레놀'));

    final viagra = searchDrugByName(db, '비아그라', limit: 40);
    expect(viagra.totalCount, greaterThan(0));
    expect(viagra.items.first.itemName, contains('비아그라'));

    final plavix = searchDrugByName(db, '플라빅스', limit: 40);
    expect(plavix.totalCount, greaterThan(0));
    expect(plavix.items.first.itemName, contains('플라빅스'));
  });

  test('개별 약 1정의 고위험 규칙 — 각 약은 자기 규칙만 가진다', () {
    final tylenol = searchDrugByName(db, '타이레놀', limit: 40).items.first;
    expect(matchRedflagsForItems([tylenol], limit: 1).map((r) => r.id).toList(), ['intoxication_sedation']);

    final viagra = searchDrugByName(db, '비아그라', limit: 40).items.first;
    expect(matchRedflagsForItems([viagra], limit: 1).map((r) => r.id).toList(), ['ntg_contra']);

    final plavix = searchDrugByName(db, '플라빅스', limit: 40).items.first;
    expect(matchRedflagsForItems([plavix], limit: 1).map((r) => r.id).toList(), ['bleeding_risk']);

    final novasc = searchDrugByName(db, '노바스크', limit: 40).items.first;
    expect(matchRedflagsForItems([novasc], limit: 1).map((r) => r.id).toList(), ['cardio_hypotension']);
  });

  test('부분 각인 75 후보 501건에는 여러 고위험군이 섞이지만, 개별 약은 각자 규칙만 매칭', () {
    final res = searchLocalPillDb(db, frontTxt: '75');
    expect(res.totalCount, 501);
    // 목록 전체를 한꺼번에 판정하면 5대 고위험군이 모두 나온다 (이제 목록에서는 이 집계를 쓰지 않음)
    expect(matchRedflagsForItems(res.items, limit: 300).length, 5);
    // 개별 약 카드 배지용 판정은 각 약에서 최대 자기 규칙들만 나온다
    var flagged = 0;
    for (final it in res.items) {
      final rules = matchRedflagsForItems([it], limit: 1);
      expect(rules.length, lessThanOrEqualTo(1));
      if (rules.isNotEmpty) flagged++;
    }
    expect(flagged, greaterThan(0));
    expect(flagged, lessThan(res.items.length));
  });

  test('부분 약품명 검색은 다수 후보를 반환하고, 개별 약만 배지가 붙는다', () {
    final res = searchDrugByName(db, '타', limit: 40);
    expect(res.totalCount, greaterThan(1000));
    expect(res.items.length, 40);
    var flagged = 0;
    for (final it in res.items) {
      final rules = matchRedflagsForItems([it], limit: 1);
      expect(rules.length, lessThanOrEqualTo(1));
      if (rules.isNotEmpty) flagged++;
    }
    expect(flagged, lessThan(res.items.length));
  });
}
