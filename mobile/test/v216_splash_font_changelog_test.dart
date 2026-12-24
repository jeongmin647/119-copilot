// 119 약물스캔 — v2.19 상단 AI 설정 숨김(로고 10회 터치) · v2.18 영구 저장소 이전 · v2.17 업데이트 이력 세분화 · v2.16 C안 스플래시 · Gmarket Sans 번들 폰트 · 다크/라이트 테마 테스트
//  · v2.19: 상단 AI 설정 버튼 숨김(로고 10회 터치 시 열림) · 이력 30개 버전
//  · v2.18: 영구 저장소(path_provider) 이전 — 설정·API 키·테마·북마크·최근 본 약 유지
//  · v2.17: 부록 업데이트 이력(v1.0 ~ v2.17) 28개 버전 — 초기 프로토타입(v1.0)부터 v1.4-T, 네이티브 전 버전까지 세분화
//  · Gmarket Sans: assets/fonts/GmarketSansMedium.ttf(500) · GmarketSansBold.ttf(700) 번들 + pubspec 등록 + 전역 fontFamily
//  · 스플래시 C안: 기본 2000ms(2초) 고정 · 350ms 페이드 전환(AnimatedSwitcher) · 진입 페이드 500ms
//      중앙 무테두리 둥근 카드(radius 28 · 라이트 #FFFFFF / 다크 #1E293B + 은은한 그림자) 안에
//      흰색 둥근 패드(radius 18) 풀 로고 + '119 약물스캔'(Bold 29px)만 · 하단(카드 밖 · bottom 24px)
//      '오프라인 DB 25,551건 · v2.18' (12.5px · p.ink2) 분리 표기
//  · ThemeStore: darkMode(bool · 기본 false)를 pillscan_theme_settings.json에 저장/복원 (v2.15)
//  · 부록 사용법 · 안내 하단 업데이트 이력(v1.0 ~ v2.18) 카드: 기본 접힘 · 탭하면 29개 버전 전체 목록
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

/// 스플래시 → 홈 350ms 페이드 전환이 끝날 때까지 기다린 뒤 HOME 진입을 확인한다.
Future<void> _waitForHome(WidgetTester tester) async {
  await _waitFor(tester, find.byType(HomeScreen));
  await tester.pump(const Duration(milliseconds: 400));
  expect(find.byType(HomeScreen), findsOneWidget);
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

/// v2.18 C안 스플래시 레이아웃을 검사한다.
///  · 중앙 무테두리 둥근 카드(radius 28 · p.surface + 은은한 그림자) 안에
///    흰색 둥근 패드(radius 18) 풀 로고 + '119 약물스캔'(Bold 29px)만
///  · 카드 밖 화면 맨 아래(bottom 24px) '오프라인 DB 25,551건 · v2.18' (12.5px · p.ink2)
void _expectSplashC(WidgetTester tester, {required bool dark}) {
  final p = dark ? AppPalette.dark : AppPalette.light;

  final cardFinder = find.byKey(const Key('splash-card'));
  expect(cardFinder, findsOneWidget);
  final card = tester.widget<Container>(cardFinder);
  final deco = card.decoration as BoxDecoration;
  expect(deco.color, dark ? AppColors.darkSurface : AppColors.surface,
      reason: '다크 #1E293B / 라이트 #FFFFFF 카드');
  expect(deco.color, p.surface);
  expect(deco.borderRadius, BorderRadius.circular(28));
  expect(deco.border, isNull, reason: '무테두리 카드');
  expect(deco.boxShadow, isNotNull);
  expect(deco.boxShadow!, isNotEmpty, reason: '은은한 그림자');
  expect(find.byType(DecoratedBox), findsWidgets);

  // 카드 내부 상단 — 흰색 둥근 패드(radius 18) 안에 공식 풀 로고
  final padFinder = find.byKey(const Key('splash-logo'));
  expect(padFinder, findsOneWidget);
  expect(find.descendant(of: cardFinder, matching: padFinder), findsOneWidget,
      reason: '흰색 패드는 카드 안에 있다');
  final pad = tester.widget<Container>(padFinder);
  final padDeco = pad.decoration as BoxDecoration;
  expect(padDeco.color, Colors.white, reason: '다크 모드에서도 풀 로고 남색 글씨가 선명하도록 흰색 유지');
  expect(padDeco.borderRadius, BorderRadius.circular(18));

  final logoFinder = find.byKey(const Key('splash-logo-full'));
  expect(logoFinder, findsOneWidget);
  expect(find.descendant(of: padFinder, matching: logoFinder), findsOneWidget);
  final logo = tester.widget<Image>(logoFinder);
  expect(logo.image, isA<AssetImage>());
  expect((logo.image as AssetImage).assetName, 'assets/gg_fire_logo_full.png');
  expect(logo.fit, BoxFit.contain);
  expect(
    find.byWidgetPredicate(
      (w) => w is Image && w.image is AssetImage && (w.image as AssetImage).assetName == 'assets/gg_fire_symbol.png',
    ),
    findsNothing,
  );

  // 카드 내부 하단 — '119 약물스캔' Bold 29px 하나만 (카드 안에는 다른 문구 없음)
  final titleFinder = find.byKey(const Key('splash-title'));
  expect(titleFinder, findsOneWidget);
  expect(find.descendant(of: cardFinder, matching: titleFinder), findsOneWidget);
  final title = tester.widget<Text>(titleFinder);
  expect(title.data, '119 약물스캔');
  expect(title.style?.fontSize, 29);
  expect(title.style?.fontWeight, FontWeight.w700);
  expect(find.descendant(of: cardFinder, matching: find.byType(Text)), findsOneWidget,
      reason: '카드 안에는 로고와 119 약물스캔 제목만 있다');
  expect(find.text('현장용 약물 식별 · v2.23'), findsNothing);

  // 하단 표기 — 카드 밖 · SafeArea bottom 24px · 12.5px · p.ink2
  final footerFinder = find.byKey(const Key('splash-footer'));
  expect(footerFinder, findsOneWidget);
  expect(find.descendant(of: cardFinder, matching: footerFinder), findsNothing,
      reason: '하단 표기는 카드 밖에 분리되어 있다');
  final footer = tester.widget<Text>(footerFinder);
  expect(footer.data, '오프라인 DB 25,551건 · v2.30.2');
  expect(footer.style?.fontSize, 12.5);
  expect(footer.style?.color, p.ink2);

  final screenSize = tester.getSize(find.byKey(const Key('splash-screen')));
  final footerRect = tester.getRect(footerFinder);
  final cardRect = tester.getRect(cardFinder);
  expect(footerRect.top, greaterThan(cardRect.bottom), reason: '하단 표기는 카드 아래에 있다');
  expect(screenSize.height - footerRect.bottom, closeTo(24, 1.0),
      reason: '하단 표기는 SafeArea bottom 24px에 붙어 있다');
  expect(cardRect.center.dx, closeTo(screenSize.width / 2, 1.0), reason: '카드는 가로 중앙');
  expect((cardRect.center.dy - screenSize.height / 2).abs(), lessThan(40),
      reason: '카드는 화면 중앙 부근');
}

void main() {
  // ───────────────────────────── ThemeStore 단위 테스트 ─────────────────────────────

  group('v2.16 ThemeStore — 다크/라이트 모드 저장·복원 (pillscan_theme_settings.json)', () {
    test('파일 이름 · 기본값 라이트(false) · 파일이 없어도 안전', () {
      expect(themeSettingsFileName, 'pillscan_theme_settings.json');
      expect(legacyThemeSettingsFile().path.endsWith('pillscan_theme_settings.json'), isTrue);
      expect(legacyThemeSettingsFile().parent.path, Directory.systemTemp.path);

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

  // ───────────────────────────── Gmarket Sans 번들 폰트 ─────────────────────────────

  group('v2.16 Gmarket Sans 폰트 번들 적용', () {
    test('pubspec.yaml — GmarketSans(Medium 500 · Bold 700) 등록 · 버전 2.30.2+233 · 폰트 파일 존재', () {
      final pubspec = File('pubspec.yaml').readAsStringSync();
      expect(pubspec, contains('version: 2.30.2+233'));
      expect(pubspec, contains('family: GmarketSans'));
      expect(pubspec, contains('asset: assets/fonts/GmarketSansMedium.ttf'));
      expect(pubspec, contains('asset: assets/fonts/GmarketSansBold.ttf'));

      final medium = File('assets/fonts/GmarketSansMedium.ttf');
      final bold = File('assets/fonts/GmarketSansBold.ttf');
      expect(medium.existsSync(), isTrue, reason: 'GmarketSansMedium.ttf 번들 필요');
      expect(bold.existsSync(), isTrue, reason: 'GmarketSansBold.ttf 번들 필요');
      expect(medium.lengthSync(), greaterThan(1000000));
      expect(bold.lengthSync(), greaterThan(1000000));

      // TrueType 폰트 매직 넘버 (00 01 00 00)
      for (final f in [medium, bold]) {
        final raf = f.openSync(mode: FileMode.read);
        final header = raf.readSync(4);
        raf.closeSync();
        expect(header, [0x00, 0x01, 0x00, 0x00], reason: '${f.path}는 올바른 TTF 파일이어야 한다');
      }
    });

    test('buildAppTheme 라이트/다크 — Material 3 테마 전체에 fontFamily GmarketSans 적용', () {
      for (final brightness in [Brightness.light, Brightness.dark]) {
        final theme = buildAppTheme(brightness);
        expect(theme.textTheme.headlineSmall?.fontFamily, 'GmarketSans');
        expect(theme.textTheme.titleLarge?.fontFamily, 'GmarketSans');
        expect(theme.textTheme.bodyMedium?.fontFamily, 'GmarketSans');
        expect(theme.textTheme.labelLarge?.fontFamily, 'GmarketSans');
        expect(theme.primaryTextTheme.bodyMedium?.fontFamily, 'GmarketSans');
        expect(theme.textTheme.bodyMedium?.fontSize, 14, reason: '기존 본문 크기는 유지');
      }
    });

    testWidgets('스플래시 · 홈 화면 텍스트가 GmarketSans를 상속한다', (tester) async {
      await tester.pumpWidget(PillScanApp(
        splashDuration: const Duration(milliseconds: 2000),
        recentStore: RecentPillsStore.memory(),
        themeStore: ThemeStore.memory(),
      ));
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.byKey(const Key('splash-screen')), findsOneWidget);
      expect(
        DefaultTextStyle.of(tester.element(find.byKey(const Key('splash-title')))).style.fontFamily,
        'GmarketSans',
      );
      expect(
        DefaultTextStyle.of(tester.element(find.byKey(const Key('splash-footer')))).style.fontFamily,
        'GmarketSans',
      );

      await tester.pumpWidget(const SizedBox.shrink());
      await _settle(tester, 60);

      await tester.pumpWidget(PillScanApp(
        splashDuration: Duration.zero,
        recentStore: RecentPillsStore.memory(),
        themeStore: ThemeStore.memory(),
      ));
      await _waitForHome(tester);
      expect(
        DefaultTextStyle.of(tester.element(find.byKey(const Key('home-card-single')))).style.fontFamily,
        'GmarketSans',
      );
      expect(Theme.of(tester.element(find.byType(HomeScreen))).textTheme.bodyMedium?.fontFamily, 'GmarketSans');
      expect(tester.takeException(), isNull);
    });
  });

  // ───────────────────────────── C안 스플래시 (2초 고정 · 350ms 페이드) ─────────────────────────────

  testWidgets('v2.16 스플래시 기본 2000ms — C안 카드·하단 표기 표시 후 350ms 페이드로 HOME 진입', (tester) async {
    tester.view.physicalSize = const Size(412, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    // splashDuration을 넘기지 않아 기본값(2000ms)을 확인한다
    await tester.pumpWidget(PillScanApp(
      recentStore: RecentPillsStore.memory(),
      themeStore: ThemeStore.memory(),
    ));
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.byKey(const Key('splash-screen')), findsOneWidget);
    expect(find.byType(HomeScreen), findsNothing, reason: '스플래시 동안에는 홈이 아직 보이지 않는다');

    // 진입 페이드 500ms · 스위치 전환 350ms
    final fade = tester.widget<TweenAnimationBuilder<double>>(
      find.descendant(
        of: find.byKey(const Key('splash-screen')),
        matching: find.byType(TweenAnimationBuilder<double>),
      ),
    );
    expect(fade.duration, const Duration(milliseconds: 500));
    final switcher = tester.widget<AnimatedSwitcher>(
      find.ancestor(
        of: find.byKey(const Key('splash-screen')),
        matching: find.byType(AnimatedSwitcher),
      ),
    );
    expect(switcher.duration, const Duration(milliseconds: 350));

    // DB 로드는 실제 시간(runAsync)으로 끝내 두고, 가짜 시계는 2000ms 경계를 그대로 잰다.
    for (var i = 0; i < 8; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump(Duration.zero);
    }
    // 진입 페이드 완료 후 레이아웃 검사
    await tester.pump(const Duration(milliseconds: 550));
    expect(find.byKey(const Key('splash-screen')), findsOneWidget);
    _expectSplashC(tester, dark: false);
    _expectNoEmoji(tester, 'C안 스플래시 라이트');

    // 1950ms까지는 스플래시 유지 (2초 고정)
    await tester.pump(const Duration(milliseconds: 1350));
    expect(find.byKey(const Key('splash-screen')), findsOneWidget);
    expect(find.byType(HomeScreen), findsNothing);

    // 2000ms 경과 → AnimatedSwitcher 페이드 시작: 홈이 나타나고 스플래시는 아직 페이드 아웃 중
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump();
    for (var i = 0; i < 15 && find.byType(HomeScreen).evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump(Duration.zero);
    }
    expect(find.byType(HomeScreen), findsOneWidget);
    expect(find.byKey(const Key('splash-screen')), findsOneWidget,
        reason: '350ms 페이드가 진행되는 동안 스플래시가 함께 남아 있다');

    // 페이드 도중(200ms)에는 아직 스플래시가 남아 있다
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byKey(const Key('splash-screen')), findsOneWidget);

    // 350ms 경과 → 스플래시 완전히 사라짐
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byKey(const Key('splash-screen')), findsNothing);
    expect(find.byType(HomeScreen), findsOneWidget);
    expect(tester.takeException(), isNull);
    _expectNoEmoji(tester, '스플래시 이후 HOME');
  });

  testWidgets('v2.16 스플래시 — 저장된 다크 모드(true)면 첫 프레임부터 다크 카드(#1E293B) · 흰 패드 유지', (tester) async {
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

    await tester.pump(const Duration(milliseconds: 550));
    _expectSplashC(tester, dark: true);
    _expectNoEmoji(tester, '다크 스플래시');
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    await _settle(tester, 60);
  });

  testWidgets('v2.16 테마 저장·복원 — 상단 달/해 아이콘 변경 즉시 저장 · 재구동 시 스플래시부터 다크 복원', (tester) async {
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
    await _waitForHome(tester);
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
    await tester.pump(const Duration(milliseconds: 550));
    _expectSplashC(tester, dark: true);

    // 남은 스플래시 시간(2000ms) 경과 → 홈 진입
    await tester.pump(const Duration(milliseconds: 1450));
    await _waitForHome(tester);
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

  // ───────────────────────────── 부록 업데이트 이력 (v1.0 ~ v2.30.2) ─────────────────────────────

  test('v2.30.2 appChangelog — v2.30.2부터 v1.0까지 44개 버전 · 최신순 · 실제 개발 흐름 세분화 요약', () {
    expect(appVersion, 'v2.30.2');
    expect(appChangelog.length, 44);
    expect(appChangelog.first.version, 'v2.30.2');
    expect(appChangelog.last.version, 'v1.0');
    final versions = appChangelog.map((e) => e.version).toList();
    expect(versions, [
      'v2.30.2', 'v2.30.1', 'v2.30', 'v2.29.1', 'v2.29', 'v2.28', 'v2.27', 'v2.26', 'v2.25', 'v2.24', 'v2.23', 'v2.22', 'v2.21', 'v2.20', 'v2.19', 'v2.18', 'v2.17', 'v2.16', 'v2.15', 'v2.14', 'v2.13', 'v2.12', 'v2.11', 'v2.10',
      'v2.0 ~ v2.9', 'v1.4-T', 'v1.4', 'v1.32', 'v1.31', 'v1.3',
      'v1.22', 'v1.21', 'v1.2', 'v1.12', 'v1.11', 'v1.1',
      'v1.07', 'v1.06', 'v1.05', 'v1.04', 'v1.03', 'v1.02', 'v1.01', 'v1.0',
    ]);
    for (final e in appChangelog) {
      expect(e.summary.trim(), isNotEmpty, reason: '${e.version} 요약이 비어 있으면 안 된다');
      expect(e.summary.contains('`'), isFalse, reason: '${e.version} 요약에 마크다운 백틱이 남으면 안 된다');
    }

    final byVersion = {for (final e in appChangelog) e.version: e.summary};
    // v2.30.2
    expect(byVersion['v2.30.2'], contains('실전 오독 안전장치 보강'));
    expect(byVersion['v2.30.2'], contains('뒤집어서 반대면(뒷면) 촬영 안내 배지'));
    // v2.30.1
    expect(byVersion['v2.30.1'], contains('v2.30 실행 크래시 긴급 복구'));
    expect(byVersion['v2.30.1'], contains('isMinifyEnabled·isShrinkResources'));
    // v2.30
    expect(byVersion['v2.30'], contains('안드로이드 네이티브 보안 강화'));
    expect(byVersion['v2.30'], contains('R8 코드 축소'));
    // v2.29.1
    expect(byVersion['v2.29.1'], contains('제미나이 재검사 마이크로 버그 마무리'));
    expect(byVersion['v2.29.1'], contains('max_tokens 4096'));
    // v2.29
    expect(byVersion['v2.29'], contains('제미나이 코드 진단 전수 패치'));
    expect(byVersion['v2.29'], contains('x-goog-api-key'));
    // v2.28
    expect(byVersion['v2.28'], contains('모든 검색창·입력창 평소 테두리 가시성 개선'));
    expect(byVersion['v2.28'], contains('슬레이트 테두리(#64748B · 1.3px)'));
    // v2.27
    expect(byVersion['v2.27'], contains('약품명 검색 탭에도 영문 약자(A~Z)·한글 표기 자동 변환 적용 — pms 검색 시 피엠에스 조회'));
    expect(byVersion['v2.27'], contains('유사 이름 · 확인 필요'));
    // v2.26
    expect(byVersion['v2.26'], contains('보안성검토 조치'));
    expect(byVersion['v2.26'], contains('처방전 영문 약자↔한글 표기 자동 변환'));
    expect(byVersion['v2.26'], contains('유사 이름 1글자 오독 보정'));
    expect(byVersion['v2.26'], contains('용량(mg) 우선 정렬'));
    // v2.25
    expect(byVersion['v2.25'], contains('온디바이스 OCR 교차검증'));
    expect(byVersion['v2.25'], contains('주황 경고'));
    // v2.24
    expect(byVersion['v2.24'], contains('후보 2열 그리드·상태 라벨 3종'));
    expect(byVersion['v2.24'], contains('처방전 약봉투 4중 대조'));
    expect(byVersion['v2.24'], contains('부분점수 소프트 매칭'));
    // v2.23
    expect(byVersion['v2.23'], contains('AI 판독 프롬프트 안전 규칙(분할선·두 줄·곡선·회전 자동 판독)'));
    expect(byVersion['v2.23'], contains('사진 화질 보강(1600px·품질 85·대비·선명도·EXIF 회전)'));
    expect(byVersion['v2.23'], contains('저신뢰 시 자동 재판독(최대 3회 다수결)'));
    expect(byVersion['v2.23'], contains('혼동 이웃 1탭 칩 상시 표시(6↔9·M↔W 포함)'));
    expect(byVersion['v2.23'], contains('오인식 신고 버튼·로컬 기록(사진 미저장)'));
    // v2.22
    expect(byVersion['v2.22'], contains('처방전 탭 사진 바로 아래 실시간 상단 가림 비율 슬라이더·주황 점선 가림막 적용'));
    expect(byVersion['v2.22'], contains('가린 사진으로 AI 스캔'));
    // v2.21
    expect(byVersion['v2.21'], contains('AI 각인 오인식(H↔N·O↔0 등) DB 0건 시 자동 보정 매칭 및 유사 각인 1탭 칩 확장'));
    expect(byVersion['v2.21'], contains('분할선'));
    // v2.20
    expect(byVersion['v2.20'], contains('다중 스캔 앞면·뒷면 2장 동시 AI 판독(약포지 좌우 대칭 앞·뒤 각인 매칭)'));
    expect(byVersion['v2.20'], contains('낱알 1정 뒷면 사진 선택 첨부'));
    // v2.19
    expect(byVersion['v2.19'], '상단 AI 설정 버튼 숨김(로고 10회 터치 시 열림) 및 영구 저장소 덮어쓰기 업데이트 검증');
    // v2.18
    expect(byVersion['v2.18'], contains('설정·API 키·테마·북마크 저장소를 Android 영구 폴더(path_provider)로 이전해 업데이트 시 데이터 유지'));
    // v2.17
    expect(byVersion['v2.17'], contains('부록 업데이트 이력을 초기 프로토타입(v1.0)부터 v1.4-T, 네이티브 전 버전까지 세분화 수록'));
    // v2.16
    expect(byVersion['v2.16'], contains('C안 통합 카드 스플래시(2초 고정·페이드 전환)'));
    expect(byVersion['v2.16'], contains('Gmarket Sans 폰트 적용'));
    expect(byVersion['v2.16'], contains('하단 DB·버전 표기 분리'));
    expect(byVersion['v2.16'], contains('고정 서명 키 적용'));
    // v2.15
    expect(byVersion['v2.15'], contains('공식 일러스트레이터(ㄱㄱㄷ 경기도소방재난본부) 풀 로고 스플래시'));
    expect(byVersion['v2.15'], contains('다크/라이트 모드 마지막 설정 영구 저장'));
    expect(byVersion['v2.15'], contains('부록 업데이트 이력 신설'));
    // v2.14
    expect(byVersion['v2.14'], contains('무테두리 상용 앱 스타일 UI 리디자인(하단 4탭 바·여백·버튼 강약)'));
    expect(byVersion['v2.14'], contains('AI 대기 단계별 진행 표시'));
    expect(byVersion['v2.14'], contains('약 사진 핀치 줌 확대'));
    expect(byVersion['v2.14'], contains('최근 본 약 바로가기'));
    // v2.13
    expect(byVersion['v2.13'], contains('자동 서버 워밍업(/health)'));
    expect(byVersion['v2.13'], contains('1024px 압축 최적화'));
    expect(byVersion['v2.13'], contains('기존/신규 출동'));
    expect(byVersion['v2.13'], contains('뒤로가기 종료 확인창'));
    // v2.12
    expect(byVersion['v2.12'], contains('처방전 상단 큰 박스 제거'));
    expect(byVersion['v2.12'], contains('약학정보원 바로가기 외부 브라우저 연결'));
    expect(byVersion['v2.12'], contains('502/503 자동 1회 재시도'));
    // v2.11
    expect(byVersion['v2.11'], contains('업로드 사진 미리보기 썸네일'));
    expect(byVersion['v2.11'], contains('처방전 도움말 접이식 정리'));
    expect(byVersion['v2.11'], contains('사용법·안내 탭 신설'));
    expect(byVersion['v2.11'], contains('gemini-3.5-flash-lite'));
    // v2.10
    expect(byVersion['v2.10'], contains('AI 카메라·사진첩 스캔'));
    expect(byVersion['v2.10'], contains('외부 Gemini / 내부망 로컬 AI 교체형'));
    expect(byVersion['v2.10'], contains('공식 ㄱㄱㄷ 앱 아이콘 적용'));
    // v2.0 ~ v2.9
    expect(byVersion['v2.0 ~ v2.9'], contains('Flutter 네이티브 앱 전환'));
    expect(byVersion['v2.0 ~ v2.9'], contains('4탭 좌우 스와이프'));
    expect(byVersion['v2.0 ~ v2.9'], contains('고위험(2회)·주의(1회) 실진동'));
    expect(byVersion['v2.0 ~ v2.9'], contains('유사 각인 1탭 보정'));
    expect(byVersion['v2.0 ~ v2.9'], contains('약포지 낱알 총 개수 1줄 스테퍼'));
    // 웹앱 v1.4-T ~ v1.0
    expect(byVersion['v1.4-T'], startsWith('(웹앱)'));
    expect(byVersion['v1.4-T'], contains('다크모드 스위치·칩 그라데이션·부록 고대비·툴팁 가독성 보완'));
    expect(byVersion['v1.4-T'], contains('1.4-T 웹앱 완성'));
    expect(byVersion['v1.4'], startsWith('(웹앱)'));
    expect(byVersion['v1.4'], contains('6모듈 구조 분리'));
    expect(byVersion['v1.4'], contains('판독 불가 시 안전 차단'));
    expect(byVersion['v1.4'], contains('처방전 2단계 전송 가드'));
    expect(byVersion['v1.32'], startsWith('(웹앱)'));
    expect(byVersion['v1.32'], contains('다중 스캔 가로 2열 개편'));
    expect(byVersion['v1.32'], contains('세 탭 공통 AI 판독 결과 카드 통일'));
    expect(byVersion['v1.32'], contains('맨 위로 다크 글래스 버튼'));
    expect(byVersion['v1.31'], startsWith('(웹앱)'));
    expect(byVersion['v1.31'], contains('개발 배경·목적'));
    expect(byVersion['v1.31'], contains('원클릭 샘플 사진 판독 시연'));
    expect(byVersion['v1.3'], startsWith('(웹앱)'));
    expect(byVersion['v1.3'], contains('4대 기능 선택형 첫 화면 개편'));
    expect(byVersion['v1.3'], contains('접이식 부록 도입'));
    expect(byVersion['v1.22'], startsWith('(웹앱)'));
    expect(byVersion['v1.22'], contains('119 AI 구급 코파일럿에서 119 약물스캔으로 개명'));
    expect(byVersion['v1.22'], contains('약품명 즉시 검색·하이라이트·2색 캡슐 추가'));
    expect(byVersion['v1.21'], startsWith('(웹앱)'));
    expect(byVersion['v1.21'], contains('노인 다빈용 약 13,182건 전수 검증'));
    expect(byVersion['v1.21'], contains('3사 AI 교차 검증'));
    expect(byVersion['v1.2'], startsWith('(웹앱)'));
    expect(byVersion['v1.2'], contains('다중 스캔(약포지) 도입'));
    expect(byVersion['v1.2'], contains('첫 화면 카드형 UI 개편'));
    expect(byVersion['v1.12'], startsWith('(웹앱)'));
    expect(byVersion['v1.12'], contains('개인정보(성명·주민번호) 자동 마스킹 슬라이더 미리보기'));
    expect(byVersion['v1.11'], startsWith('(웹앱)'));
    expect(byVersion['v1.11'], contains('119 표준지침 5대 고위험 약물군 경보'));
    expect(byVersion['v1.11'], contains('증상별 응급처치 부록'));
    expect(byVersion['v1.1'], startsWith('(웹앱)'));
    expect(byVersion['v1.1'], contains('25,551건 내장 DB 탑재'));
    expect(byVersion['v1.1'], contains('오프라인 0.06초 즉시 검색'));
    // 제미나이 웹앱 v1.07 ~ v1.0
    expect(byVersion['v1.07'], startsWith('(제미나이 웹앱)'));
    expect(byVersion['v1.07'], contains('2개 탭 분리'));
    expect(byVersion['v1.06'], startsWith('(제미나이 웹앱)'));
    expect(byVersion['v1.06'], contains('식약처 API 버전(03·02·01) 자동 호환'));
    expect(byVersion['v1.06'], contains('약학정보원 통합검색 연결'));
    expect(byVersion['v1.05'], startsWith('(제미나이 웹앱)'));
    expect(byVersion['v1.05'], contains('실시간 스트리밍 출력'));
    expect(byVersion['v1.05'], contains('약품명 꼬리표(서방정·장용정 등) 자동 제거'));
    expect(byVersion['v1.04'], startsWith('(제미나이 웹앱)'));
    expect(byVersion['v1.04'], contains('직접 수정·재검색 입력창'));
    expect(byVersion['v1.03'], startsWith('(제미나이 웹앱)'));
    expect(byVersion['v1.03'], contains('gemini-3.5-flash-lite 전환'));
    expect(byVersion['v1.02'], startsWith('(제미나이 웹앱)'));
    expect(byVersion['v1.02'], contains('Streamlit Cloud 배포 경로·설정(TOML) 오류 해결'));
    expect(byVersion['v1.01'], startsWith('(제미나이 웹앱)'));
    expect(byVersion['v1.01'], contains('낱알식별정보 API 전용 코드 전환'));
    expect(byVersion['v1.0'], startsWith('(제미나이 웹앱)'));
    expect(byVersion['v1.0'], contains('Gemini 비전 + 식약처 e약은요 API 연동 Streamlit 최초 프로토타입'));
  });

  testWidgets('v2.30.2 부록 사용법 · 안내 — 업데이트 이력 카드 기본 접힘 · 탭하면 v1.0 ~ v2.30.2 44개 전체 표시', (tester) async {
    tester.view.physicalSize = const Size(412, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(PillScanApp(
      splashDuration: Duration.zero,
      recentStore: RecentPillsStore.memory(),
      themeStore: ThemeStore.memory(),
    ));
    await _waitForHome(tester);
    await _tapVisible(tester, find.byKey(const Key('home-card-appendix')));
    expect(find.byType(AppShell), findsOneWidget);

    // 사용법 · 안내 세그먼트로 전환
    await _tapVisible(tester, find.byKey(const Key('guideline-seg-guide')));
    await tester.ensureVisible(find.byKey(const Key('guide-changelog')));
    await _settle(tester);

    // 카드가 기존 안내 카드들 아래(맨 아래)에 있다
    expect(find.byKey(const Key('guide-changelog')), findsOneWidget);
    expect(find.text('업데이트 이력 (v1.0 ~ v2.30.2)'), findsOneWidget);
    expect(
      tester.getRect(find.byKey(const Key('guide-changelog'))).top,
      greaterThan(tester.getRect(find.byKey(const Key('guide-privacy-notice'))).bottom),
      reason: '업데이트 이력 카드는 사용법 · 안내 맨 아래에 있다',
    );

    // 기본 접힘 — 목록이 보이지 않는다
    expect(find.byKey(const Key('guide-changelog-list')), findsNothing);
    expect(find.text('v1.0'), findsNothing);
    expect(find.text('v1.0 ~ v2.30.2 주요 변경사항'), findsOneWidget);
    expect(find.text('44개 버전 · 눌러서 펼치기'), findsOneWidget);
    _expectNoEmoji(tester, '업데이트 이력 접힘');

    // 탭하면 펼쳐져 44개 버전이 모두 보인다
    await _tapVisible(tester, find.byKey(const Key('guide-changelog-toggle')));
    expect(find.byKey(const Key('guide-changelog-list')), findsOneWidget);
    for (final v in [
      'v2.30.2', 'v2.30.1', 'v2.30', 'v2.29.1', 'v2.29', 'v2.28', 'v2.27', 'v2.26', 'v2.25', 'v2.24', 'v2.23', 'v2.22', 'v2.21', 'v2.20', 'v2.19', 'v2.18', 'v2.17', 'v2.16', 'v2.15', 'v2.14', 'v2.13', 'v2.12', 'v2.11', 'v2.10',
      'v2.0~v2.9', 'v1.4-T', 'v1.4', 'v1.32', 'v1.31', 'v1.3',
      'v1.22', 'v1.21', 'v1.2', 'v1.12', 'v1.11', 'v1.1',
      'v1.07', 'v1.06', 'v1.05', 'v1.04', 'v1.03', 'v1.02', 'v1.01', 'v1.0',
    ]) {
      expect(find.byKey(Key('changelog-version-$v')), findsOneWidget, reason: '$v 항목이 표시되어야 한다');
    }
    expect(find.textContaining('처방전 탭 사진 바로 아래 실시간 상단 가림 비율 슬라이더·주황 점선 가림막 적용'), findsOneWidget);
    expect(find.textContaining('상단 AI 설정 버튼 숨김(로고 10회 터치 시 열림) 및 영구 저장소 덮어쓰기 업데이트 검증'), findsOneWidget);
    expect(find.textContaining('AI 각인 오인식(H↔N·O↔0 등) DB 0건 시 자동 보정 매칭 및 유사 각인 1탭 칩 확장'), findsOneWidget);
    expect(find.textContaining('다중 스캔 앞면·뒷면 2장 동시 AI 판독(약포지 좌우 대칭 앞·뒤 각인 매칭)'), findsOneWidget);
    expect(find.textContaining('설정·API 키·테마·북마크 저장소를 Android 영구 폴더(path_provider)로 이전해 업데이트 시 데이터 유지'), findsOneWidget);
    expect(find.textContaining('초기 프로토타입(v1.0)부터 v1.4-T, 네이티브 전 버전까지 세분화 수록'), findsOneWidget);
    expect(find.textContaining('고정 서명 키 적용'), findsOneWidget);
    expect(find.textContaining('약포지 낱알 총 개수 1줄 스테퍼'), findsOneWidget);
    expect(find.textContaining('(제미나이 웹앱) Gemini 비전 + 식약처 e약은요 API 연동 Streamlit 최초 프로토타입'), findsOneWidget);
    expect(tester.takeException(), isNull);
    _expectNoEmoji(tester, '업데이트 이력 펼침');

    // 다시 탭하면 접힌다
    await _tapVisible(tester, find.byKey(const Key('guide-changelog-toggle')));
    expect(find.byKey(const Key('guide-changelog-list')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('v2.18 320×568 — 부록 업데이트 이력 라이트/다크 펼침 오버플로 없음', (tester) async {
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
      await _waitForHome(tester);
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

  testWidgets('v2.16 320×568 — C안 스플래시 라이트/다크 오버플로 없음 · 하단 표기 유지', (tester) async {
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
      await tester.pump(const Duration(milliseconds: 550));
      expect(find.byKey(const Key('splash-screen')), findsOneWidget);
      _expectSplashC(tester, dark: dark);
      expect(tester.takeException(), isNull, reason: '320×568 스플래시 오버플로 없음 (${dark ? '다크' : '라이트'})');
      _expectNoEmoji(tester, '320×568 스플래시 (${dark ? '다크' : '라이트'})');

      await tester.pumpWidget(const SizedBox.shrink());
      await _settle(tester, 60);
    }
  });
}
