// 119 약물스캔 — v4.0 유사 각인 1탭 보정 제안 테스트
//  · 단위: DW1XN → DWLXN (1건) · SJ2 → SJZ (2↔Z, 3건) · 정확한 각인은 제안 없음
//  · 위젯: DW1XN 검색 → '유사 각인 보정: DWLXN (1건)' 칩 → 탭하면 입력이 DWLXN으로 바뀌고
//          바로 재검색되어 정확(amber → 분홍까지 고르면 green) 일치를 찾는다 · 320×568 오버플로 없음

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/core/pill_engine.dart';
import '../lib/core/recent_pills_store.dart';
import '../lib/core/theme_store.dart';
import '../lib/main.dart';
import '../lib/screens/app_shell.dart';
import '../lib/screens/home_screen.dart';
import '../lib/widgets/common.dart';

Future<void> _waitFor(WidgetTester tester, Finder finder, {int tries = 160}) async {
  for (var i = 0; i < tries; i++) {
    if (finder.evaluate().isNotEmpty) {
      await tester.pump(const Duration(milliseconds: 40));
      return;
    }
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump(const Duration(milliseconds: 20));
  }
  fail('시간 안에 화면을 찾지 못했습니다: $finder');
}

Future<void> _settle(WidgetTester tester, [int ms = 450]) async {
  await tester.pump();
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
  await tester.pump(Duration(milliseconds: ms));
  await tester.pump(const Duration(milliseconds: 60));
}

Future<void> _pumpHome(WidgetTester tester, {Size size = const Size(412, 1500)}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(PillScanApp(
    splashDuration: Duration.zero,
    recentStore: RecentPillsStore.memory(),
    themeStore: ThemeStore.memory(),
  ));
  await _waitFor(tester, find.byType(HomeScreen));
  expect(find.byType(HomeScreen), findsOneWidget);
}

Future<void> _tapVisible(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pump(const Duration(milliseconds: 120));
  await tester.tap(finder);
  await _settle(tester);
}

bool _containsEmojiRune(int r) {
  if (r >= 0x1F000) return true;
  if (r >= 0x2600 && r <= 0x27BF) return true;
  return r == 0x2B50 || r == 0x2705 || r == 0x274C || r == 0x2757 || r == 0x2753 || r == 0x2794 || r == 0xFE0F;
}

void _expectNoEmoji(WidgetTester tester, String where) {
  for (final w in tester.widgetList<Text>(find.byType(Text))) {
    final data = w.data ?? w.textSpan?.toPlainText() ?? '';
    expect(data.runes.any(_containsEmojiRune), isFalse, reason: '$where 화면에 이모지가 남아 있음: "$data"');
  }
}

/// DW1XN 검색 화면까지 진입 (각인·외형 검색 기본 모드)
Future<void> _searchDw1xn(WidgetTester tester) async {
  await _tapVisible(tester, find.byKey(const Key('home-card-single')));
  expect(find.byType(AppShell), findsOneWidget);
  expect(find.byKey(const Key('search-front-field')), findsOneWidget);
  await tester.enterText(find.byKey(const Key('search-front-field')), 'DW1XN');
  await _settle(tester, 300);
  await _tapVisible(tester, find.byKey(const Key('search-submit')));
  await _settle(tester, 450);
}

void main() {
  late List<PillItem> db;

  setUpAll(() {
    db = decodePillDbGz(File('assets/pills_db.json.gz').readAsBytesSync());
  });

  group('suggestConfusableImprints 단위 테스트', () {
    test('DW1XN → DWLXN (1건) 1탭 보정 제안', () {
      final s = suggestConfusableImprints(db, frontTxt: 'DW1XN');
      expect(s, isNotEmpty);
      expect(s.first.front, 'DWLXN');
      expect(s.first.back, '');
      expect(s.first.label, 'DWLXN');
      expect(s.first.totalCount, 1);
    });

    test('2↔Z — SJ2 → SJZ (3건) 제안', () {
      final s = suggestConfusableImprints(db, frontTxt: 'SJ2');
      expect(s, isNotEmpty);
      expect(s.first.front, 'SJZ');
      // 칩의 건수는 실제로 탭한 뒤 재검색한 결과 건수와 같아야 한다 (정확 일치 + 유사문자 보정 포함)
      expect(s.first.totalCount, searchLocalPillDb(db, frontTxt: 'SJZ').totalCount);
      expect(s.first.totalCount, greaterThanOrEqualTo(3));
    });

    test('이미 정확한 각인 DWLXN은 제안 없음 · 유사문자 없는 입력도 제안 없음', () {
      expect(suggestConfusableImprints(db, frontTxt: 'DWLXN'), isEmpty);
      expect(suggestConfusableImprints(db, frontTxt: 'QAONLYZZ999'), isEmpty);
      expect(suggestConfusableImprints(db, frontTxt: ''), isEmpty);
    });

    test('외형 조건(분홍)을 함께 적용한 건수를 담는다', () {
      final s = suggestConfusableImprints(db, frontTxt: 'DW1XN', color: '분홍');
      expect(s, isNotEmpty);
      expect(s.first.front, 'DWLXN');
      expect(s.first.totalCount, 1);
      expect(s.first.totalCount, searchLocalPillDb(db, frontTxt: 'DWLXN', color: '분홍').totalCount);
    });
  });

  testWidgets('DW1XN 입력 → DWLXN 1탭 칩 표시 → 탭하면 입력 갱신 + 즉시 재검색(정확 일치)', (tester) async {
    await _pumpHome(tester);
    await _searchDw1xn(tester);

    // 유사문자 보정에만 의존한 결과 → amber 확신도 + 1탭 보정 칩
    expect(find.textContaining('유사문자 보정 일치 1건'), findsOneWidget);
    expect(find.byKey(const Key('imprint-suggestion-box')), findsOneWidget);

    final chip = find.byKey(const Key('imprint-suggestion-0'));
    expect(chip, findsOneWidget);
    expect(find.text('유사 각인 보정: DWLXN (1건)'), findsOneWidget);
    expect(
      find.descendant(of: find.byKey(const Key('imprint-suggestion-box')), matching: find.byIcon(Icons.auto_fix_high_outlined)),
      findsOneWidget,
    );
    expect(
      find.descendant(of: chip, matching: find.byIcon(Icons.search_rounded)),
      findsOneWidget,
    );
    _expectNoEmoji(tester, '유사 각인 보정 칩');

    // 칩 탭 → 입력 컨트롤러가 DWLXN으로 바뀌고 바로 재검색
    await _tapVisible(tester, chip);
    final frontField = tester.widget<TextField>(find.byKey(const Key('search-front-field')));
    expect(frontField.controller!.text, 'DWLXN', reason: '칩을 누르면 입력 각인이 제안 각인으로 바뀐다');

    expect(find.byKey(const Key('imprint-suggestion-box')), findsNothing, reason: '정확 일치가 나오면 제안 칩이 사라진다');
    expect(find.textContaining('유사문자 보정 일치'), findsNothing);
    expect(find.textContaining('조건 일치 1건'), findsOneWidget, reason: '이제 정확 일치(amber)');
    expect(find.byKey(const Key('imprint-result-0')), findsOneWidget);
    expect(find.textContaining('동화록소닌정'), findsOneWidget);

    // 색상 '분홍'까지 고르면 green 확정에 가까움
    await _tapVisible(tester, find.byKey(const Key('filter-color')));
    expect(find.byType(ColorSwatchDot), findsWidgets);
    // 결과 카드의 '색 분홍' 칩과 구분하기 위해 옵션 시트 안의 '분홍'만 고른다
    final pinkOption = find.descendant(of: find.byType(BottomSheet), matching: find.text('분홍'));
    expect(pinkOption, findsOneWidget);
    await tester.ensureVisible(pinkOption);
    await tester.pump(const Duration(milliseconds: 120));
    await tester.tap(pinkOption);
    await _settle(tester, 500);
    expect(find.textContaining('확정에 가까움 · DB 1건 일치'), findsOneWidget);
    expect(find.byKey(const Key('imprint-suggestion-box')), findsNothing);
  });

  testWidgets('320×568 작은 화면 — 유사 각인 보정 칩 표시·탭 오버플로 없음', (tester) async {
    await _pumpHome(tester, size: const Size(320, 568));
    await _searchDw1xn(tester);
    expect(tester.takeException(), isNull);

    var scrolls = 0;
    while (find.byKey(const Key('imprint-suggestion-box')).evaluate().isEmpty && scrolls < 14) {
      await tester.dragFrom(const Offset(160, 380), const Offset(0, -260));
      await _settle(tester, 250);
      scrolls++;
    }
    expect(find.byKey(const Key('imprint-suggestion-box')), findsOneWidget);
    expect(find.text('유사 각인 보정: DWLXN (1건)'), findsOneWidget);
    expect(tester.takeException(), isNull, reason: '320×568 유사 각인 보정 칩 오버플로 없음');
    _expectNoEmoji(tester, '유사 각인 보정 칩 320×568');

    await _tapVisible(tester, find.byKey(const Key('imprint-suggestion-0')));
    final frontField = tester.widget<TextField>(find.byKey(const Key('search-front-field')));
    expect(frontField.controller!.text, 'DWLXN');
    expect(find.byKey(const Key('imprint-suggestion-box')), findsNothing);
    expect(tester.takeException(), isNull, reason: '320×568 칩 탭 후 오버플로 없음');
  });
}
