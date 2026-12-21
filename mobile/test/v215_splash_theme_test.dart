// 119 약물스캔 — v2.15 풀 로고 1초 스플래시 · 다크/라이트 모드 저장·복원 테스트
//  · ThemeStore: darkMode(bool · 기본 false)를 pillscan_theme_settings.json에 저장/복원
//  · 스플래시: 기본 1000ms(1초) · gg_fire_logo_full.png를 흰색 둥근 패드(가로 최대 280px · BoxFit.contain) 위에 크게 표시
//  · 다크 모드에서도 풀 로고 남색 글씨가 선명하도록 패드는 흰색 유지
//  · 저장된 다크 모드는 첫 프레임(스플래시)부터 적용 · 상단 달/해 아이콘으로 바꿀 때마다 즉시 저장
//  · 부록 사용법 · 안내 하단 업데이트 이력(v1.0 ~ v2.15) 카드: 기본 접힘 · 탭하면 전체 목록
//  · 320×568 오버플로 없음 · 이모지 0개

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/core/app_theme.dart';
import '../lib/core/guidelines_data.dart';
import '../lib/core/recent_pills_store.dart';
import '../lib/core/theme_store.dart';
import '../lib/main.dart';
import '../lib/screens/app_shell.dart';
import '../lib/screens/home_screen.dart';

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

/// 스플래시 흰색 둥근 패드(Key('splash-logo'))의 장식과 가로폭을 검사한다.
void _expectSplashLogoPad(WidgetTester tester) {
  final padFinder = find.byKey(const Key('splash-logo'));
  expect(padFinder, findsOneWidget);
  final pad = tester.widget<Container>(padFinder);
  final deco = pad.decoration as BoxDecoration;
  expect(deco.color, Colors.white, reason: '다크 모드에서도 풀 로고 남색 글씨가 선명하도록 흰색 패드 유지');
  expect(deco.borderRadius, BorderRadius.circular(26));

  final size = tester.getSize(padFinder);
  expect(size.width, lessThanOrEqualTo(280), reason: '풀 로고 패드 가로폭은 최대 280px');
  expect(size.width, greaterThanOrEqualTo(260), reason: '풀 로고가 크게 보이도록 가로 260~280px');

  final logoFinder = find.byKey(const Key('splash-logo-full'));
  expect(logoFinder, findsOneWidget);
  final logo = tester.widget<Image>(logoFinder);
  expect(logo.image, isA<AssetImage>());
  expect((logo.image as AssetImage).assetName, 'assets/gg_fire_logo_full.png');
  expect(logo.fit, BoxFit.contain);

  // 작은 심볼(gg_fire_symbol.png)은 스플래시에서 더 이상 쓰지 않는다
  expect(
    find.byWidgetPredicate(
      (w) => w is Image && w.image is AssetImage && (w.image as AssetImage).assetName == 'assets/gg_fire_symbol.png',
    ),
    findsNothing,
  );
}

void main() {
  // ───────────────────────────── ThemeStore 단위 테스트 ─────────────────────────────

  group('v2.15 ThemeStore — 다크/라이트 모드 저장·복원 (pillscan_theme_settings.json)', () {
    test('파일 이름 · 기본값 라이트(false) · 파일이 없어도 안전', () {
      expect(themeSettingsFileName, 'pillscan_theme_settings.json');
      expect(defaultThemeSettingsFile().path.endsWith('pillscan_theme_settings.json'), isTrue);
      expect(defaultThemeSettingsFile().parent.path, Directory.systemTemp.path);

      final dir = Directory.systemTemp.createTempSync('pillscan_theme_none_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}/pillscan_theme_settings.json');

      final store = ThemeStore(file: file);
      expect(store.file, file);
      expect(store.darkMode, isFalse);
      expect(store.isLoaded, isFalse);
      store.loadSync();
      expect(store.isLoaded, isTrue);
      expect(store.darkMode, isFalse);
    });

    test('save(true) 즉시 JSON 저장 · 새 저장소 load/loadSync로 복원 · save(false) 갱신', () async {
      final dir = Directory.systemTemp.createTempSync('pillscan_theme_save_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}/pillscan_theme_settings.json');

      final store = ThemeStore(file: file);
      store.loadSync();
      await store.save(true);
      expect(store.darkMode, isTrue);
      expect(file.existsSync(), isTrue, reason: '저장 즉시 로컬 JSON 파일이 만들어진다');
      final saved = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
      expect(saved['dark_mode'], isTrue);

      // 앱 재시작 — 첫 프레임 전 동기 로드(loadSync)로 그대로 복원
      final reopened = ThemeStore(file: file);
      reopened.loadSync();
      expect(reopened.darkMode, isTrue);

      // 비동기 load() 경로도 동일하게 복원
      final reopenedAsync = ThemeStore(file: file);
      await reopenedAsync.load();
      expect(reopenedAsync.isLoaded, isTrue);
      expect(reopenedAsync.darkMode, isTrue);

      // 라이트로 되돌리면 파일도 false로 갱신
      await reopened.save(false);
      final savedLight = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
      expect(savedLight['dark_mode'], isFalse);
      final reopenedLight = ThemeStore(file: file)..loadSync();
      expect(reopenedLight.darkMode, isFalse);
    });

    test('메모리 저장소 · 깨진 파일/잘못된 JSON 안전 · darkMode 키 호환', () {
      final mem = ThemeStore.memory();
      expect(mem.file, isNull);
      expect(mem.darkMode, isFalse);
      mem.save(true);
      expect(mem.darkMode, isTrue);
      mem.save(false);
      expect(mem.darkMode, isFalse);

      final dir = Directory.systemTemp.createTempSync('pillscan_theme_bad_');
      addTearDown(() => dir.deleteSync(recursive: true));

      final broken = File('${dir.path}/broken.json')..writeAsStringSync('{not json');
      final brokenStore = ThemeStore(file: broken);
      expect(() => brokenStore.loadSync(), returnsNormally);
      expect(brokenStore.darkMode, isFalse, reason: '깨진 파일이어도 기본 라이트로 정상 동작');

      final notMap = File('${dir.path}/list.json')..writeAsStringSync('[true]');
      final notMapStore = ThemeStore(file: notMap)..loadSync();
      expect(notMapStore.darkMode, isFalse);

      final camel = File('${dir.path}/camel.json')..writeAsStringSync(jsonEncode({'darkMode': true}));
      final camelStore = ThemeStore(file: camel)..loadSync();
      expect(camelStore.darkMode, isTrue);
    });
  });

  // ───────────────────────────── 1초 풀 로고 스플래시 ─────────────────────────────

  testWidgets('v2.15 스플래시 기본 1000ms — 풀 로고(흰 둥근 패드 · 가로 최대 280px · BoxFit.contain) 표시 후 HOME 진입', (tester) async {
    tester.view.physicalSize = const Size(412, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    // splashDuration을 넘기지 않아 기본값(1000ms)을 확인한다
    await tester.pumpWidget(PillScanApp(
      recentStore: RecentPillsStore.memory(),
      themeStore: ThemeStore.memory(),
    ));
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.byKey(const Key('splash-screen')), findsOneWidget);
    expect(find.byKey(const Key('splash-title')), findsOneWidget);
    expect(find.text('119 약물스캔'), findsOneWidget);
    expect(find.textContaining('v2.15'), findsOneWidget);
    _expectSplashLogoPad(tester);
    expect(find.byType(HomeScreen), findsNothing, reason: '스플래시 동안에는 홈이 아직 보이지 않는다');

    // 950ms까지는 스플래시 유지 (700ms → 1초로 늘어난 대기 시간)
    await tester.pump(const Duration(milliseconds: 700));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byKey(const Key('splash-screen')), findsOneWidget);
    expect(find.byType(HomeScreen), findsNothing);

    // 1000ms 경과 → 스플래시 종료 후 HOME
    await tester.pump(const Duration(milliseconds: 60));
    await _waitFor(tester, find.byType(HomeScreen));
    expect(find.byType(HomeScreen), findsOneWidget);
    expect(find.byKey(const Key('splash-screen')), findsNothing);
    expect(tester.takeException(), isNull);
    _expectNoEmoji(tester, '스플래시 이후 HOME');
  });

  testWidgets('v2.15 스플래시 — 저장된 다크 모드(true)면 첫 프레임(스플래시)부터 다크 테마 · 흰 패드 유지', (tester) async {
    tester.view.physicalSize = const Size(412, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final dir = Directory.systemTemp.createTempSync('pillscan_theme_splash_dark_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/pillscan_theme_settings.json');
    await ThemeStore(file: file).save(true);

    // 새 저장소 — PillScanApp이 첫 프레임 전에 파일에서 다크 모드를 복원한다
    final store = ThemeStore(file: file);
    await tester.pumpWidget(PillScanApp(
      recentStore: RecentPillsStore.memory(),
      themeStore: store,
    ));
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.byKey(const Key('splash-screen')), findsOneWidget);
    final splashCtx = tester.element(find.byKey(const Key('splash-screen')));
    expect(Theme.of(splashCtx).brightness, Brightness.dark, reason: '스플래시부터 저장된 다크 테마로 바로 시작');
    expect(AppPalette.of(splashCtx).isDark, isTrue);
    expect(AppPalette.of(splashCtx).canvas, AppPalette.dark.canvas);
    _expectSplashLogoPad(tester);
    _expectNoEmoji(tester, '다크 스플래시');

    await tester.pump(const Duration(milliseconds: 1000));
    await _waitFor(tester, find.byType(HomeScreen));
    expect(find.byType(HomeScreen), findsOneWidget);
    expect(Theme.of(tester.element(find.byType(HomeScreen))).brightness, Brightness.dark);
    expect(tester.takeException(), isNull);
  });

  testWidgets('v2.15 테마 저장·복원 — 상단 달/해 아이콘 변경 즉시 저장 · 재구동 시 스플래시부터 다크 복원', (tester) async {
    tester.view.physicalSize = const Size(412, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final dir = Directory.systemTemp.createTempSync('pillscan_theme_flow_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/pillscan_theme_settings.json');

    // 1회차 구동 — 기본 라이트
    final store1 = ThemeStore(file: file);
    await tester.pumpWidget(PillScanApp(
      splashDuration: Duration.zero,
      recentStore: RecentPillsStore.memory(),
      themeStore: store1,
    ));
    await _waitFor(tester, find.byType(HomeScreen));
    expect(Theme.of(tester.element(find.byType(HomeScreen))).brightness, Brightness.light);

    // APP 진입 → 상단 달 아이콘 탭 → 다크 전환 + 즉시 파일 저장
    await tester.tap(find.byKey(const Key('home-card-single')));
    await _settle(tester);
    expect(find.byType(AppShell), findsOneWidget);
    await tester.tap(find.byKey(const Key('app-dark-toggle')));
    await _settle(tester);
    expect(Theme.of(tester.element(find.byType(AppShell))).brightness, Brightness.dark);
    expect(file.existsSync(), isTrue, reason: '테마를 바꾸면 즉시 로컬 JSON 파일에 저장');
    expect((jsonDecode(file.readAsStringSync()) as Map<String, dynamic>)['dark_mode'], isTrue);

    // 앱 종료 후 새 저장소로 재구동 → 스플래시 첫 프레임부터 다크 복원
    await tester.pumpWidget(const SizedBox.shrink());
    await _settle(tester, 120);
    final store2 = ThemeStore(file: file);
    await tester.pumpWidget(PillScanApp(
      recentStore: RecentPillsStore.memory(),
      themeStore: store2,
    ));
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.byKey(const Key('splash-screen')), findsOneWidget);
    expect(Theme.of(tester.element(find.byKey(const Key('splash-screen')))).brightness, Brightness.dark);
    _expectSplashLogoPad(tester);

    await tester.pump(const Duration(milliseconds: 1000));
    await _waitFor(tester, find.byType(HomeScreen));
    expect(Theme.of(tester.element(find.byType(HomeScreen))).brightness, Brightness.dark);

    // 다시 APP 진입 → 상단 해 아이콘 탭 → 라이트 복귀 + 즉시 false 저장
    await tester.tap(find.byKey(const Key('home-card-single')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('app-dark-toggle')));
    await _settle(tester);
    expect(Theme.of(tester.element(find.byType(AppShell))).brightness, Brightness.light);
    expect((jsonDecode(file.readAsStringSync()) as Map<String, dynamic>)['dark_mode'], isFalse);

    // HOME 스위치로 바꿔도 즉시 저장된다
    await tester.tap(find.byKey(const Key('app-home-button')));
    await _settle(tester);
    expect(find.byType(HomeScreen), findsOneWidget);
    await tester.tap(find.byKey(const Key('home-dark-switch')));
    await _settle(tester);
    expect(Theme.of(tester.element(find.byType(HomeScreen))).brightness, Brightness.dark);
    expect((jsonDecode(file.readAsStringSync()) as Map<String, dynamic>)['dark_mode'], isTrue);
    _expectNoEmoji(tester, '테마 저장 흐름 HOME');
    expect(tester.takeException(), isNull);
  });

  // ───────────────────────────── 부록 업데이트 이력 (v1.0 ~ v2.15) ─────────────────────────────

  test('v2.15 appChangelog — v2.15부터 v1.0까지 10개 버전 · 최신순 · 모든 항목 요약 있음', () {
    expect(appChangelog.length, 10);
    expect(appChangelog.first.version, 'v2.15');
    expect(appChangelog.last.version, 'v1.0');
    final versions = appChangelog.map((e) => e.version).toList();
    expect(versions, [
      'v2.15', 'v2.14', 'v2.13', 'v2.12', 'v2.11',
      'v2.10', 'v2.0 ~ v2.9', 'v1.4-T', 'v1.1 ~ v1.3', 'v1.0',
    ]);
    for (final e in appChangelog) {
      expect(e.summary.trim(), isNotEmpty, reason: '${e.version} 요약이 비어 있으면 안 된다');
    }
    expect(appChangelog.first.summary, contains('공식 일러스트레이터'));
    expect(appChangelog.first.summary, contains('다크/라이트 모드 마지막 설정'));
    expect(appChangelog.first.summary, contains('업데이트 이력'));
    expect(appChangelog[1].summary, contains('무테두리 상용 앱 스타일 UI'));
    expect(appChangelog[5].summary, contains('하이브리드'));
    expect(appChangelog[6].summary, contains('4탭 좌우 스와이프'));
    expect(appChangelog[7].summary, contains('4대 기능 선택형 홈'));
    expect(appChangelog[8].summary, contains('개인정보 상단 마스킹'));
    expect(appChangelog.last.summary, contains('25,551건 약물 DB 검색 및 5대 고위험 경보 최초 구현'));
  });

  testWidgets('v2.15 부록 사용법 · 안내 — 업데이트 이력 카드 기본 접힘 · 탭하면 v1.0 ~ v2.15 전체 표시', (tester) async {
    tester.view.physicalSize = const Size(412, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(PillScanApp(
      splashDuration: Duration.zero,
      recentStore: RecentPillsStore.memory(),
      themeStore: ThemeStore.memory(),
    ));
    await _waitFor(tester, find.byType(HomeScreen));
    await _tapVisible(tester, find.byKey(const Key('home-card-appendix')));
    expect(find.byType(AppShell), findsOneWidget);

    // 사용법 · 안내 세그먼트로 전환
    await _tapVisible(tester, find.byKey(const Key('guideline-seg-guide')));
    await tester.ensureVisible(find.byKey(const Key('guide-changelog')));
    await _settle(tester);

    // 카드가 기존 안내 카드들 아래(맨 아래)에 있다
    expect(find.byKey(const Key('guide-changelog')), findsOneWidget);
    expect(find.text('업데이트 이력 (v1.0 ~ v2.15)'), findsOneWidget);
    expect(
      tester.getRect(find.byKey(const Key('guide-changelog'))).top,
      greaterThan(tester.getRect(find.byKey(const Key('guide-privacy-notice'))).bottom),
      reason: '업데이트 이력 카드는 사용법 · 안내 맨 아래에 있다',
    );

    // 기본 접힘 — 목록이 보이지 않는다
    expect(find.byKey(const Key('guide-changelog-list')), findsNothing);
    expect(find.text('v1.0'), findsNothing);
    expect(find.text('v1.0 ~ v2.15 주요 변경사항'), findsOneWidget);
    expect(find.text('10개 버전 · 눌러서 펼치기'), findsOneWidget);
    _expectNoEmoji(tester, '업데이트 이력 접힘');

    // 탭하면 펼쳐져 10개 버전이 모두 보인다
    await _tapVisible(tester, find.byKey(const Key('guide-changelog-toggle')));
    expect(find.byKey(const Key('guide-changelog-list')), findsOneWidget);
    for (final v in ['v2.15', 'v2.14', 'v2.13', 'v2.12', 'v2.11', 'v2.10', 'v2.0~v2.9', 'v1.4-T', 'v1.1~v1.3', 'v1.0']) {
      expect(find.byKey(Key('changelog-version-$v')), findsOneWidget, reason: '$v 항목이 표시되어야 한다');
    }
    expect(find.textContaining('25,551건 약물 DB 검색 및 5대 고위험 경보 최초 구현'), findsOneWidget);
    expect(find.textContaining('공식 일러스트레이터(ㄱㄱㄷ 경기도소방재난본부) 풀 로고 1초 표시'), findsOneWidget);
    expect(find.textContaining('약포지 낱알 총 개수 1줄 스테퍼'), findsOneWidget);
    expect(tester.takeException(), isNull);
    _expectNoEmoji(tester, '업데이트 이력 펼침');

    // 다시 탭하면 접힌다
    await _tapVisible(tester, find.byKey(const Key('guide-changelog-toggle')));
    expect(find.byKey(const Key('guide-changelog-list')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('v2.15 320×568 — 부록 업데이트 이력 라이트/다크 펼침 오버플로 없음', (tester) async {
    for (final dark in [false, true]) {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final store = ThemeStore.memory();
      if (dark) await store.save(true);
      await tester.pumpWidget(PillScanApp(
        splashDuration: Duration.zero,
        recentStore: RecentPillsStore.memory(),
        themeStore: store,
      ));
      await _waitFor(tester, find.byType(HomeScreen));
      await _tapVisible(tester, find.byKey(const Key('home-card-appendix')));
      await _tapVisible(tester, find.byKey(const Key('guideline-seg-guide')));
      await _tapVisible(tester, find.byKey(const Key('guide-changelog-toggle')));
      expect(find.byKey(const Key('guide-changelog-list')), findsOneWidget);
      expect(tester.takeException(), isNull, reason: '320×568 업데이트 이력 펼침 오버플로 없음 (${dark ? '다크' : '라이트'})');

      // 맨 아래 v1.0 항목까지 스크롤해도 오버플로 없음
      await tester.ensureVisible(find.byKey(const Key('changelog-version-v1.0')));
      await tester.pump(const Duration(milliseconds: 150));
      expect(tester.takeException(), isNull);
      _expectNoEmoji(tester, '320×568 업데이트 이력 (${dark ? '다크' : '라이트'})');

      await tester.pumpWidget(const SizedBox.shrink());
      await _settle(tester, 60);
    }
  });

  testWidgets('v2.15 320×568 — 풀 로고 1초 스플래시 라이트/다크 오버플로 없음', (tester) async {
    for (final dark in [false, true]) {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final store = ThemeStore.memory();
      if (dark) await store.save(true);
      await tester.pumpWidget(PillScanApp(
        recentStore: RecentPillsStore.memory(),
        themeStore: store,
      ));
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.byKey(const Key('splash-screen')), findsOneWidget);
      _expectSplashLogoPad(tester);
      expect(tester.takeException(), isNull, reason: '320×568 스플래시 오버플로 없음 (${dark ? '다크' : '라이트'})');
      _expectNoEmoji(tester, '320×568 스플래시 (${dark ? '다크' : '라이트'})');

      await tester.pump(const Duration(milliseconds: 1000));
      await _waitFor(tester, find.byType(HomeScreen));
      expect(find.byType(HomeScreen), findsOneWidget);
      expect(tester.takeException(), isNull, reason: '320×568 스플래시 이후 HOME 오버플로 없음 (${dark ? '다크' : '라이트'})');

      await tester.pumpWidget(const SizedBox.shrink());
      await _settle(tester, 60);
    }
  });
}
