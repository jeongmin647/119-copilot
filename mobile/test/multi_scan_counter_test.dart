// 119 약물스캔 — v2.10 다중 스캔 단일 1줄 낱알 총 개수 스테퍼 · 검색 예시 읽기 전용 테스트
//  · 화면 상단(빠른 약품명 검색 위) 「약포지의 낱알 총 개수」 카드 — 한 줄 배치
//      왼쪽: 라벨 '약포지의 낱알 총 개수' / 오른쪽: [-] {count}정 [+] 수동 스테퍼
//  · 기본 4정 · 범위 1 ~ 20정 (1정에서 [-] 비활성 · 20정에서 [+] 비활성)
//  · v8의 목표 칩 3 / 4 / 5 / 6+ 와 '확인 X / Y' 상태 박스(multi-pill-status-box) · 초록 완료 강조는 제거됨
//  · BookmarkStore(별 북마크)와 완전히 분리된 다중 스캔 탭 독립 스테퍼
//  · isAnalyzing == true(2단계 AI 사진 판독 중 · 기본값 false)일 때만
//    개수 오른쪽 작은 회색 원형 로딩 스피너(15px · strokeWidth 2.2)
//  · 약품명 검색 예시(타이레놀 · 플라빅스 · 노바스크)는 search_tab과 같은 읽기 전용 ExampleChip
//  · 320×568 라이트/다크 · 이모지 0개

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/core/app_nav.dart';
import '../lib/core/app_theme.dart';
import '../lib/core/bookmark_store.dart';
import '../lib/core/guidelines_data.dart';
import '../lib/core/pill_engine.dart';
import '../lib/screens/app_shell.dart';
import '../lib/screens/multi_scan_tab.dart';

late List<PillItem> _db;

PillItem _dummy(int n) {
  return PillItem.fromJson({
    'ITEM_SEQ': '',
    'ITEM_NAME': '테스트정${n}밀리그램',
    'PRINT_FRONT': 'T$n',
    'PRINT_BACK': '',
    'COLOR_CLASS1': '하양',
    'COLOR_CLASS2': '',
    'CLASS_NAME': '해열진통제',
    'DRUG_SHAPE': '원형',
    'CHART': '흰색 원형 정제',
    'FORM_CODE_NAME': '정제',
    'ITEM_IMAGE': '',
    'LINE_FRONT': '',
    'LINE_BACK': '',
  });
}

void _deleteIfExists(File f) {
  try {
    if (f.existsSync()) f.deleteSync();
  } catch (_) {}
}

Future<void> _settle(WidgetTester tester, [int ms = 450]) async {
  await tester.pump();
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
  await tester.pump(Duration(milliseconds: ms));
  await tester.pump(const Duration(milliseconds: 60));
}

/// 다중 스캔 탭을 바로 여는 테스트용 셸 (북마크 저장소를 직접 조작할 수 있다).
Future<BookmarkStore> _pumpShell(
  WidgetTester tester, {
  Size size = const Size(412, 1400),
  bool dark = false,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final backup = File(
    '${Directory.systemTemp.path}${Platform.pathSeparator}pillscan_ms_test_${DateTime.now().microsecondsSinceEpoch}.json',
  );
  addTearDown(() => _deleteIfExists(backup));
  final store = BookmarkStore(backupFile: backup);
  await tester.pumpWidget(
    BookmarkScope(
      store: store,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: buildAppTheme(dark ? Brightness.dark : Brightness.light),
        home: AppShell(
          db: _db,
          initialTab: AppTab.multiScan,
          isDark: dark,
          onToggleDark: (_) {},
          onGoHome: () {},
        ),
      ),
    ),
  );
  await _settle(tester, 500);
  expect(find.byKey(const Key('multi-pill-counter-card')), findsOneWidget);
  return store;
}

String _counterText(WidgetTester tester) =>
    tester.widget<Text>(find.byKey(const Key('multi-pill-counter-text'))).data ?? '';

TextStyle _counterStyle(WidgetTester tester) =>
    tester.widget<Text>(find.byKey(const Key('multi-pill-counter-text'))).style!;

InkWell _stepInk(WidgetTester tester, String key) => tester.widget<InkWell>(
      find.descendant(of: find.byKey(Key(key)), matching: find.byType(InkWell)),
    );

bool _minusEnabled(WidgetTester tester) => _stepInk(tester, 'multi-pill-minus').onTap != null;
bool _plusEnabled(WidgetTester tester) => _stepInk(tester, 'multi-pill-plus').onTap != null;

Future<void> _tapKey(WidgetTester tester, String key, {int times = 1}) async {
  final f = find.byKey(Key(key));
  await tester.ensureVisible(f);
  await tester.pump(const Duration(milliseconds: 120));
  for (var i = 0; i < times; i++) {
    await tester.tap(f);
    await tester.pump();
  }
  await _settle(tester, 120);
}

Future<void> _tapPlus(WidgetTester tester, [int times = 1]) =>
    _tapKey(tester, 'multi-pill-plus', times: times);

Future<void> _tapMinus(WidgetTester tester, [int times = 1]) =>
    _tapKey(tester, 'multi-pill-minus', times: times);

bool _containsEmojiRune(int r) {
  if (r >= 0x1F000) return true;
  if (r >= 0x2600 && r <= 0x27BF) return true;
  return r == 0x2B50 || r == 0x2705 || r == 0x274C || r == 0x2757 || r == 0x2753 || r == 0x2794 || r == 0xFE0F;
}

void _expectNoEmoji(WidgetTester tester, String where) {
  for (final w in tester.widgetList<Text>(find.byType(Text))) {
    final data = w.data ?? w.textSpan?.toPlainText() ?? '';
    final has = data.runes.any(_containsEmojiRune);
    expect(has, isFalse, reason: '$where 화면에 이모지가 남아 있음: "$data"');
  }
}

/// 검색 예시 3개가 누를 수 없는 읽기 전용 ExampleChip인지 검증한다.
Future<void> _expectReadonlyExamples(WidgetTester tester) async {
  expect(find.byKey(const Key('multi-example-label')), findsOneWidget);
  expect(find.byType(ActionChip), findsNothing, reason: 'v8: 눌러 검색하던 ActionChip은 제거됐다');
  for (final w in ['타이레놀', '플라빅스', '노바스크']) {
    final chip = find.byKey(Key('multi-example-$w'));
    expect(chip, findsOneWidget, reason: '예시 $w');
    expect(find.descendant(of: chip, matching: find.text(w)), findsOneWidget);
    expect(find.descendant(of: chip, matching: find.byType(InkWell)), findsNothing,
        reason: '예시 $w에는 탭 콜백(InkWell)이 없다');
    expect(find.descendant(of: chip, matching: find.byType(GestureDetector)), findsNothing,
        reason: '예시 $w에는 제스처 처리가 없다');
  }

  // 예시 칩을 눌러도 아무 동작도 하지 않는다 (입력·검색 실행 안 됨)
  final example = find.byKey(const Key('multi-example-타이레놀'));
  await tester.ensureVisible(example);
  await tester.pump(const Duration(milliseconds: 120));
  await tester.tap(example);
  await _settle(tester);
  expect(
    tester.widget<TextField>(find.byKey(const Key('multi-search-field'))).controller!.text,
    isEmpty,
    reason: '예시를 눌러도 입력창이 채워지지 않는다',
  );
  expect(find.textContaining('이름 일치'), findsNothing, reason: '예시를 눌러도 검색이 실행되지 않는다');
  expect(find.byKey(const Key('multi-result-0')), findsNothing);
  expect(find.text('약봉투·약포지의 약품명으로 바로 찾으세요'), findsOneWidget,
      reason: '예시를 눌러도 초기 안내 카드가 그대로 남는다');
}

void main() {
  setUpAll(() {
    _db = decodePillDbGz(File('assets/pills_db.json.gz').readAsBytesSync());
  });

  testWidgets('다중 스캔 상단 — 단일 1줄 「약포지의 낱알 총 개수 [-] 4정 [+]」 카드 · 기본 4정 · 스피너 없음 · 읽기 전용 예시', (tester) async {
    await _pumpShell(tester);

    // v2.29 버전 표기
    expect(appVersion, 'v2.29.1');
    expect(find.byKey(const Key('bottom-nav-bar')), findsOneWidget);

    // 카드가 화면 상단 — 빠른 약품명 검색 위에 있다
    final cardFinder = find.byKey(const Key('multi-pill-counter-card'));
    expect(cardFinder, findsOneWidget);
    expect(find.text('약포지의 낱알 총 개수'), findsOneWidget);
    expect(find.byKey(const Key('multi-pill-counter-label')), findsOneWidget);
    expect(
      tester.getTopLeft(cardFinder).dy,
      lessThan(tester.getTopLeft(find.byKey(const Key('multi-search-field'))).dy),
      reason: '카운터 카드는 빠른 약품명 검색 위(화면 상단)에 배치된다',
    );
    // 기존 구성 요소 유지
    expect(find.text('비권장 기능 (보조용)'), findsOneWidget);
    expect(find.text('약품명 즉시 검색 (지금 바로 사용)'), findsOneWidget);

    // v7·v8의 큰 카드 요소(체크 동그라미 · 연결선 · 초기화 · 목표 칩 · 확인 상태 박스 · 완료 강조)는 제거됐다
    expect(find.text('약포지 알약 개수 체크'), findsNothing);
    expect(find.byKey(const Key('multi-pill-node-0')), findsNothing);
    expect(find.byKey(const Key('multi-pill-connector-0')), findsNothing);
    expect(find.byKey(const Key('multi-pill-reset')), findsNothing);
    expect(find.byKey(const Key('multi-pill-subtitle')), findsNothing);
    expect(find.byKey(const Key('multi-pill-complete-icon')), findsNothing);
    expect(find.byKey(const Key('multi-pill-status-box')), findsNothing,
        reason: 'v9: 확인 X / Y 중복 박스(multi-pill-status-box)는 제거됐다');
    for (final t in [3, 4, 5, 6]) {
      expect(find.byKey(Key('multi-pill-chip-$t')), findsNothing,
          reason: 'v9: 목표 칩 $t 은 제거됐다');
    }
    expect(find.textContaining('확인 '), findsNothing, reason: 'v9: 확인 X / Y 문구는 더 이상 표시하지 않는다');

    // 단일 카드 — 기본 4정 · 진행 표시(초록 체크 등) 없음
    expect(find.text('4정'), findsOneWidget);
    expect(_counterText(tester), '4정');
    expect(_counterStyle(tester).color, AppPalette.light.ink);
    expect(find.byKey(const Key('multi-pill-spinner')), findsNothing,
        reason: 'v9: isAnalyzing == false(기본값)이면 스피너를 표시하지 않는다');
    expect(
      find.descendant(of: cardFinder, matching: find.byType(CircularProgressIndicator)),
      findsNothing,
      reason: '평소(1단계 대기 · 수동 스테퍼)에는 카드 안에 스피너가 없다',
    );

    // 1줄 배치: 라벨(왼쪽) → [-] → 4정 → [+] (오른쪽) · 모두 같은 줄(세로 중심 일치)
    expect(find.byKey(const Key('multi-pill-minus')), findsOneWidget);
    expect(find.byKey(const Key('multi-pill-plus')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const Key('multi-pill-minus')), matching: find.byIcon(Icons.remove_rounded)),
        findsOneWidget);
    expect(find.descendant(of: find.byKey(const Key('multi-pill-plus')), matching: find.byIcon(Icons.add_rounded)),
        findsOneWidget);
    final labelRect = tester.getRect(find.byKey(const Key('multi-pill-counter-label')));
    final minusRect = tester.getRect(find.byKey(const Key('multi-pill-minus')));
    final textRect = tester.getRect(find.byKey(const Key('multi-pill-counter-text')));
    final plusRect = tester.getRect(find.byKey(const Key('multi-pill-plus')));
    final cardRect = tester.getRect(cardFinder);
    expect(labelRect.right, lessThanOrEqualTo(minusRect.left), reason: '라벨은 [-] 버튼 왼쪽');
    expect(minusRect.right, lessThanOrEqualTo(textRect.left), reason: '[-] 는 개수 텍스트 왼쪽');
    expect(textRect.right, lessThanOrEqualTo(plusRect.left), reason: '[+] 는 개수 텍스트 오른쪽');
    expect(labelRect.center.dy, closeTo(minusRect.center.dy, 2), reason: '라벨과 버튼이 한 줄이다');
    expect(textRect.center.dy, closeTo(minusRect.center.dy, 2), reason: '개수 텍스트와 버튼이 한 줄이다');
    expect(cardRect.height, lessThan(80), reason: 'v9: 카드는 1줄 스테퍼로 컴팩트하다');

    // 기본 4정 — 4 > 1 이므로 [-] 활성 · 4 < 20 이므로 [+] 활성
    expect(_minusEnabled(tester), isTrue, reason: '4정에서는 빼기 활성');
    expect(_plusEnabled(tester), isTrue, reason: '4정에서는 더하기 활성');

    // 검색 예시 — 누를 수 없는 읽기 전용 칩 3개 (search_tab과 같은 ExampleChip)
    await _expectReadonlyExamples(tester);

    _expectNoEmoji(tester, '다중 스캔 (4정)');
  });

  testWidgets('수동 스테퍼 — [-] / [+] 로 증감 · 1 ~ 20정 범위 고정 · 경계에서 비활성', (tester) async {
    await _pumpShell(tester);
    expect(_counterText(tester), '4정');
    expect(_minusEnabled(tester), isTrue);
    expect(_plusEnabled(tester), isTrue);

    // [+] → 5정
    await _tapPlus(tester);
    expect(_counterText(tester), '5정');
    expect(find.text('5정'), findsOneWidget);
    expect(find.byKey(const Key('multi-pill-spinner')), findsNothing,
        reason: '수동 스테퍼 중에는 스피너가 돌지 않는다');
    expect(_counterStyle(tester).color, AppPalette.light.ink);

    // [-] 4회 → 1정 (1 - 4 = -3 → 1정에서 고정)
    await _tapMinus(tester, 4);
    expect(_counterText(tester), '1정');
    expect(_minusEnabled(tester), isFalse, reason: '1정에서는 빼기 비활성');
    expect(_plusEnabled(tester), isTrue);

    // 1정에서 [-]를 더 눌러도 1정 아래로 내려가지 않는다
    await _tapMinus(tester, 2);
    expect(_counterText(tester), '1정', reason: '최소 1정');

    // [+] 19회 → 20정 (1 + 19 = 20)
    await _tapPlus(tester, 19);
    expect(_counterText(tester), '20정');
    expect(find.text('20정'), findsOneWidget);
    expect(_plusEnabled(tester), isFalse, reason: '20정에서는 더하기 비활성');
    expect(_minusEnabled(tester), isTrue);

    // 20정에서 [+]를 더 눌러도 20정을 넘지 않는다
    await _tapPlus(tester, 2);
    expect(_counterText(tester), '20정', reason: '최대 20정');

    // [-] 1회 → 19정 · [+] 다시 활성
    await _tapMinus(tester);
    expect(_counterText(tester), '19정');
    expect(_plusEnabled(tester), isTrue);
    expect(_minusEnabled(tester), isTrue);

    _expectNoEmoji(tester, '다중 스캔 (스테퍼)');
  });

  testWidgets('BookmarkStore 완전 분리 — 별(북마크)을 눌러도 낱알 총 개수는 그대로 · [+]/[-]는 북마크를 바꾸지 않는다', (tester) async {
    final store = await _pumpShell(tester);
    expect(_counterText(tester), '4정');
    expect(store.count, 0);

    // 북마크 저장소에 4건을 추가해도 다중 스캔 카운터는 그대로 4정
    for (var i = 1; i <= 4; i++) {
      store.toggle(_dummy(i));
    }
    await _settle(tester, 500);
    expect(store.count, 4);
    expect(_counterText(tester), '4정',
        reason: 'v9: BookmarkScope와 분리 — 북마크 개수는 낱알 총 개수 스테퍼에 반영되지 않는다');
    expect(find.byKey(const Key('multi-pill-spinner')), findsNothing);

    // [+]로 6정을 만들어도 북마크 저장소는 그대로
    await _tapPlus(tester, 2);
    expect(_counterText(tester), '6정');
    expect(store.count, 4, reason: '다중 스캔 스테퍼는 북마크를 추가/해제하지 않는다');

    // 북마크를 모두 비워도 다중 스캔 스테퍼는 그대로 유지된다
    store.clear();
    await _settle(tester, 500);
    expect(store.count, 0);
    expect(_counterText(tester), '6정',
        reason: '북마크 저장소 변화와 무관하게 다중 스캔 독립 스테퍼는 유지된다');
    _expectNoEmoji(tester, '다중 스캔 (북마크 분리)');
  });

  testWidgets('320×568 작은 화면 — 1줄 스테퍼 카드 오버플로 없음 (라이트) · 1정 / 20정 경계', (tester) async {
    await _verifySmall(tester, dark: false);
  });

  testWidgets('320×568 작은 화면 — 1줄 스테퍼 카드 오버플로 없음 (다크) · 1정 / 20정 경계', (tester) async {
    await _verifySmall(tester, dark: true);
  });

  testWidgets('v9 스피너 — isAnalyzing == true(AI 사진 판독 중)일 때만 개수 텍스트 우측에 회색 스피너가 표시', (tester) async {
    // 기본 false — 스피너 없음
    await _pumpCard(tester, count: 4, isAnalyzing: false);
    expect(_counterText(tester), '4정');
    expect(find.byKey(const Key('multi-pill-spinner')), findsNothing);
    expect(
      find.descendant(of: find.byKey(const Key('multi-pill-counter-card')), matching: find.byType(CircularProgressIndicator)),
      findsNothing,
    );

    // AI 판독 중(isAnalyzing == true) — 스피너 표시
    await _pumpCard(tester, count: 4, isAnalyzing: true);
    final spinnerFinder = find.byKey(const Key('multi-pill-spinner'));
    expect(spinnerFinder, findsOneWidget, reason: 'isAnalyzing == true이면 스피너가 표시된다');
    final spinnerBox = tester.widget<SizedBox>(spinnerFinder);
    expect(spinnerBox.width, 15);
    expect(spinnerBox.height, 15);
    final cpi = tester.widget<CircularProgressIndicator>(
      find.descendant(of: spinnerFinder, matching: find.byType(CircularProgressIndicator)),
    );
    expect(cpi.strokeWidth, 2.2);
    expect(cpi.color, AppPalette.light.ink3, reason: '작은 회색 스피너');

    // 스피너는 개수 텍스트 오른쪽 · 버튼과 같은 줄에 붙어 있다
    final textRect = tester.getRect(find.byKey(const Key('multi-pill-counter-text')));
    final spinRect = tester.getRect(spinnerFinder);
    final plusRect = tester.getRect(find.byKey(const Key('multi-pill-plus')));
    expect(spinRect.left, greaterThanOrEqualTo(textRect.right));
    expect(spinRect.left - textRect.right, lessThanOrEqualTo(18),
        reason: '스피너는 개수 텍스트 바로 오른쪽에 배치된다');
    expect((spinRect.center.dy - textRect.center.dy).abs(), lessThanOrEqualTo(4));
    expect(spinRect.right, lessThanOrEqualTo(plusRect.left + 1), reason: '스피너는 [+] 버튼 오른쪽에 붙는다');

    // 20정 + isAnalyzing == true → 스피너 유지
    await _pumpCard(tester, count: 20, isAnalyzing: true);
    expect(_counterText(tester), '20정');
    expect(find.byKey(const Key('multi-pill-spinner')), findsOneWidget);
    expect(_plusEnabled(tester), isFalse);

    // isAnalyzing == true이지만 평소 false로 다시 빌드하면 스피너 없음
    await _pumpCard(tester, count: 4, isAnalyzing: false);
    expect(find.byKey(const Key('multi-pill-spinner')), findsNothing);
  });

  testWidgets('v9 스피너 — 다크 모드 · 320×568 작은 화면에서도 isAnalyzing == true일 때만 표시되고 오버플로 없음', (tester) async {
    await _pumpCard(tester, count: 20, isAnalyzing: true, dark: true, size: const Size(320, 568));
    expect(tester.takeException(), isNull, reason: '320×568 AI 판독 중 스피너 표시 오버플로 없음');
    expect(_counterText(tester), '20정');
    final spinnerFinder = find.byKey(const Key('multi-pill-spinner'));
    expect(spinnerFinder, findsOneWidget);
    final cpi = tester.widget<CircularProgressIndicator>(
      find.descendant(of: spinnerFinder, matching: find.byType(CircularProgressIndicator)),
    );
    expect(cpi.color, AppPalette.dark.ink3, reason: '다크 모드 회색 스피너');

    // 같은 크기 · 다크 모드에서 isAnalyzing == false → 스피너 숨김
    await _pumpCard(tester, count: 20, isAnalyzing: false, dark: true, size: const Size(320, 568));
    expect(find.byKey(const Key('multi-pill-spinner')), findsNothing);
    expect(tester.takeException(), isNull);
    _expectNoEmoji(tester, 'v9 스피너 카드');
  });

  testWidgets('v9 스피너 — MultiScanTab.isAnalyzing 기본값 false(스피너 숨김) · true로 빌드하면 스피너 표시', (tester) async {
    Future<void> pumpTab({required bool? isAnalyzing}) async {
      tester.view.physicalSize = const Size(412, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final backup = File(
        '${Directory.systemTemp.path}${Platform.pathSeparator}pillscan_ms_analyzing_${DateTime.now().microsecondsSinceEpoch}.json',
      );
      addTearDown(() => _deleteIfExists(backup));
      await tester.pumpWidget(
        BookmarkScope(
          store: BookmarkStore(backupFile: backup),
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: buildAppTheme(Brightness.light),
            home: Scaffold(
              body: isAnalyzing == null
                  ? MultiScanTab(db: _db)
                  : MultiScanTab(db: _db, isAnalyzing: isAnalyzing),
            ),
          ),
        ),
      );
      await _settle(tester, 500);
    }

    // 기본값(false) — 1단계 대기 상태에서는 스피너 숨김
    await pumpTab(isAnalyzing: null);
    expect(find.text('4정'), findsOneWidget);
    expect(find.byKey(const Key('multi-pill-spinner')), findsNothing,
        reason: 'MultiScanTab.isAnalyzing 기본값은 false');

    // isAnalyzing == true — 2단계 AI 사진 판독 중에만 스피너 표시
    await pumpTab(isAnalyzing: true);
    expect(find.text('4정'), findsOneWidget);
    expect(find.byKey(const Key('multi-pill-spinner')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

/// 「약포지의 낱알 총 개수」 카드만 단독으로 띄워 isAnalyzing 상태별 스피너를 검증한다.
Future<void> _pumpCard(
  WidgetTester tester, {
  required int count,
  required bool isAnalyzing,
  bool dark = false,
  Size size = const Size(412, 700),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: buildAppTheme(dark ? Brightness.dark : Brightness.light),
      home: Scaffold(
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: PillCountCheckCard(
            count: count,
            isAnalyzing: isAnalyzing,
            onCountChanged: (_) {},
          ),
        ),
      ),
    ),
  );
  await tester.pump(const Duration(milliseconds: 500));
}

Future<void> _verifySmall(WidgetTester tester, {required bool dark}) async {
  final p = dark ? AppPalette.dark : AppPalette.light;
  await _pumpShell(tester, size: const Size(320, 568), dark: dark);
  expect(tester.takeException(), isNull, reason: '320×568 다중 스캔 진입 시 오버플로 없음');

  // 라벨 + [-] 4정 [+] 한 줄 · 스피너 없음
  expect(find.text('약포지의 낱알 총 개수'), findsOneWidget);
  expect(_counterText(tester), '4정');
  expect(_counterStyle(tester).color, p.ink);
  expect(find.byKey(const Key('multi-pill-spinner')), findsNothing,
      reason: 'isAnalyzing == false이면 320×568에서도 스피너를 표시하지 않는다');
  expect(tester.takeException(), isNull, reason: '320 폭에서 1줄 스테퍼 오버플로 없음');

  // 1줄 배치 유지
  final labelRect = tester.getRect(find.byKey(const Key('multi-pill-counter-label')));
  final minusRect = tester.getRect(find.byKey(const Key('multi-pill-minus')));
  final textRect = tester.getRect(find.byKey(const Key('multi-pill-counter-text')));
  final plusRect = tester.getRect(find.byKey(const Key('multi-pill-plus')));
  expect(labelRect.right, lessThanOrEqualTo(minusRect.left));
  expect(minusRect.right, lessThanOrEqualTo(textRect.left));
  expect(textRect.right, lessThanOrEqualTo(plusRect.left));
  expect(labelRect.center.dy, closeTo(minusRect.center.dy, 2));
  expect(plusRect.right, lessThanOrEqualTo(320));

  // [-] 비활성? 4정에서는 활성 · [+] 활성 → 1정까지 내려 빼기 비활성
  expect(_minusEnabled(tester), isTrue);
  expect(_plusEnabled(tester), isTrue);
  await _tapMinus(tester, 3);
  expect(tester.takeException(), isNull, reason: '320×568 1정 상태에서 오버플로 없음');
  expect(_counterText(tester), '1정');
  expect(_minusEnabled(tester), isFalse);
  expect(_plusEnabled(tester), isTrue);

  // 1정 → [+] 19회로 20정 · 320 폭에서 20정/라벨도 오버플로 없음
  await _tapPlus(tester, 19);
  expect(tester.takeException(), isNull, reason: '320×568 20정 상태에서 오버플로 없음');
  expect(_counterText(tester), '20정');
  expect(_plusEnabled(tester), isFalse);
  expect(_minusEnabled(tester), isTrue);
  expect(find.byKey(const Key('multi-pill-spinner')), findsNothing);

  // [-]로 19정 복귀
  await _tapMinus(tester);
  expect(_counterText(tester), '19정');
  expect(_plusEnabled(tester), isTrue);

  // 검색 예시 읽기 전용 칩 3개 — 320 폭에서도 오버플로 없음
  for (final w in ['타이레놀', '플라빅스', '노바스크']) {
    expect(find.byKey(Key('multi-example-$w')), findsOneWidget);
  }
  expect(find.text('검색 예시'), findsOneWidget);
  expect(tester.takeException(), isNull);

  _expectNoEmoji(tester, '다중 스캔 320×568 (${dark ? '다크' : '라이트'})');
}
