// 119 약물스캔 — v2.27 '약품명 검색' 탭 통합 매칭 테스트
//  · 수동 '약품명 검색'(searchDrugNameMatch · searchLocalDrugByName)이 처방전(searchRxDrugName)과
//    같은 규칙(영문 약자↔한글 발음 표기 · 용량(mg) 우선 정렬 · 정확 일치 0건일 때만 유사 이름 보정)을 쓰는지 검증
//  · pms → 피엠에스 31건 · PMS리스페리돈 · pms 0.5mg · sk/jw/hk · 기존 일반 영문/한글 검색 회귀 없음
//  · 한글 음절 초성·중성·종성 분해 — 모든 자음의 모음(중성) 오독 1자 보정 + 기존 편집거리 1 유지
//  · 유사 이름 결과는 UI에서 '유사 이름 · 확인 필요' 주황 표시 (절대 '이름 일치' 아님)

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/core/ai_db_match.dart';
import '../lib/core/app_theme.dart';
import '../lib/core/bookmark_store.dart';
import '../lib/core/confirmed_pill_store.dart';
import '../lib/core/guidelines_data.dart';
import '../lib/core/pill_engine.dart';
import '../lib/screens/pill_detail_sheet.dart';
import '../lib/screens/search_tab.dart';

PillItem _pill({
  required String name,
  String front = '',
  String back = '',
  String color = '하양',
  String shape = '원형',
  String form = '필름코팅정',
}) {
  return PillItem.fromJson({
    'ITEM_SEQ': name,
    'ITEM_NAME': name,
    'PRINT_FRONT': front,
    'PRINT_BACK': back,
    'COLOR_CLASS1': color,
    'COLOR_CLASS2': '',
    'CLASS_NAME': '기타',
    'DRUG_SHAPE': shape,
    'CHART': '$color $shape',
    'FORM_CODE_NAME': form,
    'ITEM_IMAGE': '',
    'LINE_FRONT': '',
    'LINE_BACK': '',
  });
}

final List<File> _tmpFiles = [];

File _tmpFile(String tag) {
  final f = File(
    '${Directory.systemTemp.path}${Platform.pathSeparator}pillscan_v227_${tag}_${DateTime.now().microsecondsSinceEpoch}.json',
  );
  _tmpFiles.add(f);
  return f;
}

Future<void> _settle(WidgetTester tester, [int ms = 300]) async {
  await tester.pump();
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
  await tester.pump(Duration(milliseconds: ms));
  await tester.pump(const Duration(milliseconds: 60));
}

Future<void> _pumpNameTab(WidgetTester tester, List<PillItem> db) async {
  tester.view.physicalSize = const Size(412, 1400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    BookmarkScope(
      store: BookmarkStore(backupFile: _tmpFile('bm_backup')),
      child: ConfirmedPillsScope(
        store: ConfirmedPillStore.memory(),
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: buildAppTheme(Brightness.light),
          home: Scaffold(
            body: PillSearchTab(db: db, initialMode: 0),
          ),
        ),
      ),
    ),
  );
  await _settle(tester);
  expect(find.byKey(const Key('search-name-field')), findsOneWidget);
}

void main() {
  late List<PillItem> _db;

  setUpAll(() {
    _db = decodePillDbGz(File('assets/pills_db.json.gz').readAsBytesSync());
  });

  tearDownAll(() {
    for (final f in _tmpFiles) {
      try {
        if (f.existsSync()) f.deleteSync();
      } catch (_) {}
    }
    _tmpFiles.clear();
  });

  group('v2.27 약품명 검색 — 영문 약자 ↔ 한글 발음 표기', () {
    test('pms → 피엠에스 약품 31건 · 처방전과 1순위 동일 · similarName 아님', () {
      final res = searchDrugNameMatch(_db, 'pms', limit: 40);
      expect(res.similarName, isFalse);
      expect(res.totalCount, 31);
      expect(res.items.length, 31);
      for (final it in res.items) {
        expect(it.itemName, contains('피엠에스'), reason: 'pms 검색 결과는 모두 피엠에스 약품이어야 한다');
      }
      final rx = searchRxDrugName(_db, 'pms');
      expect(res.items.first.itemName, rx.items.first.itemName);
      expect(res.totalCount, rx.totalCount);
    });

    test('searchLocalDrugByName(db, pms/PMS) → 피엠에스 약품 반환 (하위 호환 시그니처)', () {
      for (final q in ['pms', 'PMS']) {
        final local = searchLocalDrugByName(_db, q);
        expect(local.length, 4, reason: '$q 기본 4건 반환');
        for (final it in local) {
          expect(it.itemName, contains('피엠에스'), reason: q);
        }
      }
    });

    test('PMS리스페리돈 → 피엠에스리스페리돈정 포함 · totalCount 4 · 처방전과 동일', () {
      final res = searchDrugNameMatch(_db, 'PMS리스페리돈', limit: 40);
      expect(res.similarName, isFalse);
      expect(res.totalCount, 4);
      expect(res.items.any((e) => e.itemName.contains('피엠에스리스페리돈정')), isTrue);
      final rx = searchRxDrugName(_db, 'PMS리스페리돈');
      expect(res.items.first.itemName, rx.items.first.itemName);

      final local = searchLocalDrugByName(_db, 'PMS리스페리돈');
      expect(local.any((e) => e.itemName.contains('피엠에스리스페리돈정')), isTrue);
    });

    test('피엠에스(한글) → 기존 일반 검색과 동일한 31건·순서 유지', () {
      final res = searchDrugNameMatch(_db, '피엠에스', limit: 40);
      final plain = searchDrugByName(_db, '피엠에스', limit: 40);
      expect(res.similarName, isFalse);
      expect(res.totalCount, 31);
      expect(res.totalCount, plain.totalCount);
      expect(res.items.map((e) => e.itemName).toList(), plain.items.map((e) => e.itemName).toList());
    });

    test('PMS리스페리돈정 0.5mg / pms 리스페리돈정 0.5mg → 0.5밀리그램 1건 정확 일치', () {
      for (final q in ['PMS리스페리돈정 0.5mg', 'pms 리스페리돈정 0.5mg']) {
        final res = searchDrugNameMatch(_db, q, limit: 40);
        expect(res.similarName, isFalse, reason: q);
        expect(res.totalCount, 1, reason: q);
        expect(res.items.first.itemName, '피엠에스리스페리돈정0.5밀리그램(리스페리돈)', reason: q);
        final rx = searchRxDrugName(_db, q);
        expect(res.items.first.itemName, rx.items.first.itemName, reason: q);
        expect(res.similarName, rx.similarName, reason: q);
      }
    });

    test('pms 0.5mg → 0.5밀리그램(리스페리돈·프라미펙솔)이 먼저, 나머지 피엠에스 31건 · 처방전과 1순위 동일', () {
      final res = searchDrugNameMatch(_db, 'pms 0.5mg', limit: 40);
      expect(res.similarName, isFalse);
      expect(res.totalCount, 31);
      expect(res.items.first.itemName, '피엠에스리스페리돈정0.5밀리그램(리스페리돈)');
      expect(res.items[1].itemName, contains('0.5밀리그램'));
      final rx = searchRxDrugName(_db, 'pms 0.5mg');
      expect(res.items.first.itemName, rx.items.first.itemName);
    });

    test('jw · sk · hk — 처방전과 1순위·similarName 동일 (기존 영문 포함 성분명 결과도 합집합 유지)', () {
      for (final q in ['jw', 'sk', 'hk']) {
        final res = searchDrugNameMatch(_db, q, limit: 40);
        final rx = searchRxDrugName(_db, q);
        expect(res.similarName, rx.similarName, reason: q);
        expect(res.totalCount >= rx.totalCount, isTrue, reason: '$q 합집합은 처방전 결과를 포함한다');
        if (rx.items.isNotEmpty) {
          expect(res.items, isNotEmpty, reason: q);
          expect(res.items.first.itemName, rx.items.first.itemName, reason: '$q 1순위 동일');
          for (final it in rx.items) {
            expect(res.items.any((e) => e.itemName == it.itemName), isTrue, reason: '$q 처방전 후보 포함');
          }
        }
      }
      expect(searchDrugNameMatch(_db, 'jw').totalCount, 15);
      final sk = searchDrugNameMatch(_db, 'sk');
      expect(sk.items.first.itemName, contains('에스케이'));
      // 기존 일반 검색에서 영문 'sk'가 이름 안에 들어 있던 약도 마지막에 유지된다
      expect(sk.items.any((e) => e.itemName.contains('KoruskeradinCap')), isTrue);
      expect(searchRxDrugName(_db, 'hk').totalCount, 0, reason: 'DB에 에이치케이 표기 약품 없음 → 둘 다 0건');
      expect(searchDrugNameMatch(_db, 'hk').totalCount, 0);
    });

    test('기존 일반 영문 성분/제품명 검색 회귀 없음 (amoxicillin · VITAMIN · 합성 DB의 Tylenol)', () {
      final amox = searchDrugNameMatch(_db, 'amoxicillin', limit: 40);
      expect(amox.totalCount, greaterThan(0));
      expect(amox.similarName, isFalse);
      expect(amox.items.any((e) => e.itemName.toLowerCase().contains('amoxicillin')), isTrue);

      final vit = searchDrugNameMatch(_db, 'VITAMIN', limit: 40);
      expect(vit.totalCount, greaterThan(0));
      expect(vit.items.any((e) => e.itemName.contains('VITAMIN')), isTrue);

      final synth = [_pill(name: '테스트Tylenol정10밀리그램(아세트아미노펜)')];
      final t = searchDrugNameMatch(synth, 'tylenol', limit: 40);
      expect(t.totalCount, 1);
      expect(t.items.first.itemName, '테스트Tylenol정10밀리그램(아세트아미노펜)');
      expect(t.similarName, isFalse);
    });
  });

  group('v2.27 처방전 ↔ 약품명 검색 동일 매칭 (4종)', () {
    test('pms · PMS리스페리돈정 0.5mg · 피엠에스리스페라돈정 0.5mg · 피마솔로정 30mg', () {
      for (final q in [
        'pms',
        'PMS리스페리돈정 0.5mg',
        '피엠에스리스페라돈정 0.5mg',
        '피마솔로정 30mg',
      ]) {
        final rx = searchRxDrugName(_db, q);
        final manual = searchDrugNameMatch(_db, q, limit: 40);
        expect(rx.items, isNotEmpty, reason: q);
        expect(manual.items, isNotEmpty, reason: q);
        expect(manual.items.first.itemName, rx.items.first.itemName, reason: '$q 1순위 동일');
        expect(manual.similarName, rx.similarName, reason: '$q similarName 동일');
        for (final it in rx.items) {
          expect(manual.items.any((e) => e.itemName == it.itemName), isTrue, reason: '$q 처방전 후보 포함');
        }
      }
      expect(searchDrugNameMatch(_db, 'pms').totalCount, 31);
      expect(searchDrugNameMatch(_db, 'PMS리스페리돈정 0.5mg').items.first.itemName,
          '피엠에스리스페리돈정0.5밀리그램(리스페리돈)');
      final fuzzy = searchDrugNameMatch(_db, '피엠에스리스페라돈정 0.5mg');
      expect(fuzzy.similarName, isTrue);
      expect(fuzzy.items.first.itemName, '피엠에스리스페리돈정0.5밀리그램(리스페리돈)');
      final dose = searchDrugNameMatch(_db, '피마솔로정 30mg');
      expect(dose.similarName, isFalse);
      expect(dose.items.first.itemName, contains('피마솔로정30밀리그램'));
    });
  });

  group('v2.27 용량(mg) 우선 정렬 · 기존 검색 유지', () {
    test('피마솔로정 30mg → 피마솔로정30밀리그램이 맨 위 (60밀리그램은 뒤)', () {
      final res = searchDrugNameMatch(_db, '피마솔로정 30mg', limit: 40);
      expect(res.similarName, isFalse);
      expect(res.items.first.itemName, contains('피마솔로정30밀리그램'));
      final i30 = res.items.indexWhere((e) => e.itemName.contains('피마솔로정30밀리그램'));
      final i60 = res.items.indexWhere((e) => e.itemName.contains('피마솔로정60밀리그램'));
      expect(i30, 0);
      if (i60 >= 0) expect(i30, lessThan(i60));
      // 기존 일반 검색 결과(60·30 둘 다)도 합집합으로 유지된다
      expect(res.totalCount, 2);
    });

    test('피마솔로정(용량 없음) → 기존 일반 검색과 동일한 순서 유지', () {
      final res = searchDrugNameMatch(_db, '피마솔로정', limit: 40);
      final plain = searchDrugByName(_db, '피마솔로정', limit: 40);
      expect(res.items.map((e) => e.itemName).toList(), plain.items.map((e) => e.itemName).toList());
      expect(res.totalCount, plain.totalCount);
    });

    test('정 · 타 같은 짧은 한글 검색 — 기존 건수 유지 (정 20,328건 · 타 3,877건)', () {
      final jeong = searchDrugNameMatch(_db, '정', limit: 40);
      expect(jeong.totalCount, 20328);
      expect(jeong.items.length, 40);
      expect(jeong.similarName, isFalse);
      final ta = searchDrugNameMatch(_db, '타', limit: 40);
      expect(ta.totalCount, 3877);
      expect(ta.items.length, 40);
      expect(ta.similarName, isFalse);
    });
  });

  group('v2.27 유사 이름 1글자 보정 — 정확 일치 0건일 때만', () {
    test('피엠에스리스페라돈정 0.5mg → 피엠에스리스페리돈정0.5밀리그램 (similarName=true, 딱 1건)', () {
      final res = searchDrugNameMatch(_db, '피엠에스리스페라돈정 0.5mg', limit: 40);
      expect(res.similarName, isTrue);
      expect(res.totalCount, 1);
      expect(res.items.first.itemName, '피엠에스리스페리돈정0.5밀리그램(리스페리돈)');
    });

    test('PMS리스페라돈정 0.5mg · PMS리스페라돈 0.5mg(정 누락) → 같은 0.5밀리그램 (similarName=true)', () {
      for (final q in ['PMS리스페라돈정 0.5mg', 'PMS리스페라돈 0.5mg']) {
        final res = searchDrugNameMatch(_db, q, limit: 40);
        expect(res.similarName, isTrue, reason: q);
        expect(res.totalCount, 1, reason: q);
        expect(res.items.first.itemName, '피엠에스리스페리돈정0.5밀리그램(리스페리돈)', reason: q);
        final rx = searchRxDrugName(_db, q);
        expect(rx.similarName, isTrue, reason: q);
        expect(rx.items.first.itemName, res.items.first.itemName, reason: q);
      }
    });

    test('피엠에스리스페라돈(용량 없음) → 피엠에스리스페리돈정 4개 용량 (similarName=true)', () {
      final res = searchDrugNameMatch(_db, '피엠에스리스페라돈', limit: 40);
      expect(res.similarName, isTrue);
      expect(res.totalCount, 4);
      expect(res.items.any((e) => e.itemName == '피엠에스리스페리돈정0.5밀리그램(리스페리돈)'), isTrue);
      for (final it in res.items) {
        expect(it.itemName, contains('피엠에스리스페리돈정'));
      }
    });

    test('유사 이름 보정은 정확 일치 0건일 때만 — 없는 약/짧은 이름은 비슷한 약으로 채우지 않는다', () {
      final none = searchDrugNameMatch(_db, '존재하지않는약품정', limit: 40);
      expect(none.totalCount, 0);
      expect(none.similarName, isFalse);
      final short = searchDrugNameMatch(_db, '피마정', limit: 40);
      expect(short.similarName, isFalse);
      expect(short.totalCount, 58, reason: '기존 일반 검색(피마정 58건) 그대로');
    });
  });

  group('v2.27 한글 모음(중성) 오독 보정 — 초성·중성·종성 분해', () {
    test('ㅣ↔ㅏ (리스페라돈→리스페리돈) · ㅓ↔ㅣ (리스페러돈) · ㅗ↔ㅏ (리스페리단) · ㅗ↔ㅣ (리스페리딘)', () {
      for (final q in [
        '피엠에스리스페라돈정 0.5mg', // ㅏ↔ㅣ
        '피엠에스리스페러돈정 0.5mg', // ㅓ↔ㅣ
        '피엠에스리스페리단정 0.5mg', // ㅏ↔ㅗ
        '피엠에스리스페리딘정 0.5mg', // ㅣ↔ㅗ
      ]) {
        final res = searchDrugNameMatch(_db, q, limit: 40);
        expect(res.similarName, isTrue, reason: q);
        expect(res.items.first.itemName, '피엠에스리스페리돈정0.5밀리그램(리스페리돈)', reason: q);
        final rx = searchRxDrugName(_db, q);
        expect(rx.similarName, isTrue, reason: q);
        expect(rx.items.first.itemName, '피엠에스리스페리돈정0.5밀리그램(리스페리돈)', reason: q);
      }
    });

    test('기존 편집거리 1(종성 1글자 차이) 유지 — 리스페리동정 → 리스페리돈정', () {
      final res = searchDrugNameMatch(_db, '피엠에스리스페리동정 0.5mg', limit: 40);
      expect(res.similarName, isTrue);
      expect(res.items.first.itemName, '피엠에스리스페리돈정0.5밀리그램(리스페리돈)');
    });

    test('모든 자음에서 모음(중성)만 다른 1자 치환 보정 (합성 DB · ㄱ/ㄹ 등 자음 무관)', () {
      final synth = [
        _pill(name: '가나다라정10밀리그램(성분)'),
        _pill(name: '고두세포정20밀리그램(성분)'),
        _pill(name: '하루비타정5밀리그램(성분)'),
      ];
      // ㄱ + ㅓ ↔ ㄱ + ㅏ
      final a = searchDrugNameMatch(synth, '거나다라정 10mg');
      expect(a.similarName, isTrue);
      expect(a.items.first.itemName, '가나다라정10밀리그램(성분)');
      // ㄱ + ㅜ ↔ ㄱ + ㅗ
      final b = searchDrugNameMatch(synth, '구두세포정 20mg');
      expect(b.similarName, isTrue);
      expect(b.items.first.itemName, '고두세포정20밀리그램(성분)');
      // ㄹ + ㅓ ↔ ㄹ + ㅜ (혼동 그룹 밖 모음 쌍도 기존 편집거리 1로 보정)
      final c = searchDrugNameMatch(synth, '하러비타정 5mg');
      expect(c.similarName, isTrue);
      expect(c.items.first.itemName, '하루비타정5밀리그램(성분)');
      // 정확 일치가 있으면 유사 보정을 쓰지 않는다
      final exact = searchDrugNameMatch(synth, '가나다라정 10mg');
      expect(exact.similarName, isFalse);
      expect(exact.items.first.itemName, '가나다라정10밀리그램(성분)');
    });
  });

  group('v2.27 약품명 검색 화면 — pms 결과 · 유사 이름 주황 경고', () {
    testWidgets('pms 입력 → 피엠에스 31건 · 이름 일치 31건 · 크래시 없음', (tester) async {
      await _pumpNameTab(tester, _db);
      await tester.enterText(find.byKey(const Key('search-name-field')), 'pms');
      await _settle(tester);
      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('name-similar-warning')), findsNothing);
      expect(find.textContaining('이름 일치 31건'), findsOneWidget);
      expect(find.byKey(const Key('name-result-0')), findsOneWidget);
      final card = tester.widget<PillResultCard>(find.byKey(const Key('name-result-0')));
      expect(card.item.itemName, contains('피엠에스'));
      expect(card.pathLabels, isEmpty);
      expect(tester.takeException(), isNull);
    });

    testWidgets('피엠에스리스페라돈정 0.5mg → 유사 이름 · 확인 필요 주황 경고 · 이름 일치 미표시', (tester) async {
      await _pumpNameTab(tester, _db);
      await tester.enterText(find.byKey(const Key('search-name-field')), '피엠에스리스페라돈정 0.5mg');
      await _settle(tester);
      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('name-similar-warning')), findsOneWidget);
      expect(find.text(rxPathSimilarName), findsWidgets);
      expect(find.textContaining('유사 이름 후보 1건'), findsOneWidget);
      expect(find.textContaining('이름 일치'), findsNothing, reason: '유사 이름 보정 결과는 절대 이름 일치로 표시하지 않는다');
      expect(find.byKey(const Key('name-result-0')), findsOneWidget);
      final card = tester.widget<PillResultCard>(find.byKey(const Key('name-result-0')));
      expect(card.item.itemName, '피엠에스리스페리돈정0.5밀리그램(리스페리돈)');
      expect(card.pathLabels, contains(rxPathSimilarName));
      expect(tester.takeException(), isNull);
    });

    testWidgets('피마솔로정 30mg → 30밀리그램이 첫 카드 · 경고 없음', (tester) async {
      await _pumpNameTab(tester, _db);
      await tester.enterText(find.byKey(const Key('search-name-field')), '피마솔로정 30mg');
      await _settle(tester);
      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('name-similar-warning')), findsNothing);
      expect(find.textContaining('이름 일치 2건'), findsOneWidget);
      final card = tester.widget<PillResultCard>(find.byKey(const Key('name-result-0')));
      expect(card.item.itemName, contains('피마솔로정30밀리그램'));
      expect(tester.takeException(), isNull);
    });

    testWidgets('PMS리스페리돈정 0.5mg → 0.5밀리그램 1건 · 유사 경고 없음', (tester) async {
      await _pumpNameTab(tester, _db);
      await tester.enterText(find.byKey(const Key('search-name-field')), 'PMS리스페리돈정 0.5mg');
      await _settle(tester);
      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('name-similar-warning')), findsNothing);
      expect(find.textContaining('이름 일치 1건'), findsOneWidget);
      final card = tester.widget<PillResultCard>(find.byKey(const Key('name-result-0')));
      expect(card.item.itemName, '피엠에스리스페리돈정0.5밀리그램(리스페리돈)');
      expect(tester.takeException(), isNull);
    });
  });

  group('v2.28 버전 · 릴리스 노트', () {
    test('pubspec.yaml — version 2.29.1+230 · description (v2.29.1)', () {
      final pubspec = File('pubspec.yaml').readAsStringSync();
      expect(pubspec, contains('version: 2.29.1+230'));
      expect(pubspec, contains('(v2.29.1)'));
    });

    test('appVersion v2.29.1 · changelog 41개 · 최상단 v2.29.1 요약', () {
      expect(appVersion, 'v2.29.1');
      expect(appChangelog.length, 41);
      expect(appChangelog.first.version, 'v2.29.1');
      expect(
        appChangelog.first.summary,
        contains('제미나이 재검사 마이크로 버그 마무리'),
      );
      final byVersion = {for (final e in appChangelog) e.version: e.summary};
      expect(byVersion['v2.27'], contains('약품명 검색 탭에도 영문 약자(A~Z)·한글 표기 자동 변환 적용 — pms 검색 시 피엠에스 조회'));
    });
  });
}
