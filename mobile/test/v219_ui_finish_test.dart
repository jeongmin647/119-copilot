// 119 약물스캔 — v2.19 UI 마무리 테스트
//  · 상단 헤더 AI 설정 톱니바퀴 숨김 · AI 스캔 카드 [AI 설정] 링크 숨김
//  · 상단/홈 ㄱㄱㄷ 로고 10회 연속 터치(간격 2초 이내)로 숨겨진 AI 설정 시트 열기
//  · 이스터에그: 1~3회 1.0배 유지 · 4~9회 누를 때마다 0.08씩 확대(최대 1.48배 · 140ms) ·
//              10회째 카운터 초기화와 함께 1.0배 복귀 후 시트 열림 · 2초 무입력 시 리셋

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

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

Future<void> _tapLogo(WidgetTester tester, Finder logo, {int times = 1}) async {
  for (var i = 0; i < times; i++) {
    await tester.tap(logo);
    await tester.pump(const Duration(milliseconds: 60));
  }
}

double _scaleOf(WidgetTester tester, Finder logo) {
  final scale = tester.widget<AnimatedScale>(
    find.descendant(of: logo, matching: find.byType(AnimatedScale)),
  );
  expect(scale.duration, const Duration(milliseconds: 140), reason: '로고 확대 애니메이션 140ms');
  return scale.scale;
}

void main() {
  testWidgets('v2.19 HOME 로고 10회 연속 터치 — 1~3회 1.0배 · 4~9회 점점 확대(최대 1.48배) · 10회째 시트 열림 + 1.0배 복귀', (tester) async {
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

    // 일반 화면에는 AI 설정 톱니바퀴가 없다
    expect(find.byKey(const Key('ai-settings-button')), findsNothing);
    expect(find.byIcon(Icons.settings_outlined), findsNothing);

    final logo = find.byKey(const Key('home-logo-secret-tap'));
    expect(logo, findsOneWidget);
    expect(find.byKey(const Key('home-logo-card')), findsOneWidget);
    expect(_scaleOf(tester, logo), 1.0, reason: '초기 크기 1.0배');

    // 1~3회 — 크기 그대로 (1.0배)
    for (var i = 1; i <= 3; i++) {
      await _tapLogo(tester, logo);
      expect(_scaleOf(tester, logo), 1.0, reason: '$i회 탭: 아직 1.0배');
      expect(find.byKey(const Key('ai-settings-sheet')), findsNothing);
    }

    // 4~9회 — 누를 때마다 0.08씩 확대 (4회 1.08 → 9회 1.48)
    for (var i = 4; i <= 9; i++) {
      await _tapLogo(tester, logo);
      expect(_scaleOf(tester, logo), closeTo(1.0 + (i - 3) * 0.08, 0.0001), reason: '$i회 탭 확대');
      expect(find.byKey(const Key('ai-settings-sheet')), findsNothing, reason: '$i회탭까지는 시트가 닫혀 있다');
    }
    expect(_scaleOf(tester, logo), closeTo(1.48, 0.0001), reason: '9회 탭 최대 약 1.48배');

    // 10회째 — 카운터 초기화 + 크기 1.0배 복귀 + AI 설정 시트 열림
    await _tapLogo(tester, logo);
    await _settle(tester);
    expect(find.byKey(const Key('ai-settings-sheet')), findsOneWidget, reason: '10회째 탭에 AI 설정 시트가 열린다');
    expect(_scaleOf(tester, logo), 1.0, reason: '10회째 카운터 초기화와 함께 1.0배 복귀');
    expect(tester.takeException(), isNull);

    await _tapVisible(tester, find.byKey(const Key('ai-settings-close')));
    expect(find.byKey(const Key('ai-settings-sheet')), findsNothing);
    expect(_scaleOf(tester, logo), 1.0);
  });

  testWidgets('v2.19 HOME 로고 — 2초 동안 안 누르면 카운터·크기 리셋 · 다음 10회째에 시트 열림', (tester) async {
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

    final logo = find.byKey(const Key('home-logo-secret-tap'));
    expect(logo, findsOneWidget);

    // 9회 탭 → 1.48배 · 시트는 아직 안 열림
    await _tapLogo(tester, logo, times: 9);
    expect(_scaleOf(tester, logo), closeTo(1.48, 0.0001));
    expect(find.byKey(const Key('ai-settings-sheet')), findsNothing);

    // 2초 무입력 → 타이머가 카운터·크기 리셋
    await tester.pump(const Duration(milliseconds: 2100));
    await tester.pump(const Duration(milliseconds: 200));
    expect(_scaleOf(tester, logo), 1.0, reason: '2초 무입력 리셋으로 1.0배 복구');

    // 리셋 뒤 1회 탭으로는 열리지 않는다 (카운터가 0부터 다시 시작)
    await _tapLogo(tester, logo);
    expect(find.byKey(const Key('ai-settings-sheet')), findsNothing);
    expect(_scaleOf(tester, logo), 1.0);

    // 이어서 9회 더(총 10회) → 시트 열림 · 크기 복귀
    await _tapLogo(tester, logo, times: 9);
    await _settle(tester);
    expect(find.byKey(const Key('ai-settings-sheet')), findsOneWidget);
    expect(_scaleOf(tester, logo), 1.0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('v2.19 APP 상단 헤더 — 톱니바퀴·카드 [AI 설정] 링크 숨김 · 로고 10회 연속 터치로 AI 설정 시트 열림', (tester) async {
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
    await _tapVisible(tester, find.byKey(const Key('home-card-single')));
    expect(find.byType(AppShell), findsOneWidget);

    // 상단 헤더: 다크/라이트 + 홈 버튼만 · 톱니바퀴 없음 · 카드 우상단 AI 설정 링크 없음
    expect(find.byKey(const Key('app-dark-toggle')), findsOneWidget);
    expect(find.byKey(const Key('app-home-button')), findsOneWidget);
    expect(find.byKey(const Key('ai-settings-button')), findsNothing);
    expect(find.byIcon(Icons.settings_outlined), findsNothing);
    expect(find.byKey(const Key('search-ai-settings')), findsNothing);
    expect(find.text('AI 설정'), findsNothing);
    expect(find.byKey(const Key('search-ai-scan-card')), findsOneWidget);
    expect(find.byKey(const Key('search-ai-camera')), findsOneWidget);
    expect(find.byKey(const Key('search-ai-gallery')), findsOneWidget);

    final headerLogo = find.byKey(const Key('header-logo-secret-tap'));
    expect(headerLogo, findsOneWidget);
    expect(find.byKey(const Key('app-logo-symbol')), findsOneWidget);
    expect(_scaleOf(tester, headerLogo), 1.0);

    // 1~3회 1.0배 · 4~9회 확대 · 아직 시트 닫힘
    await _tapLogo(tester, headerLogo, times: 3);
    expect(_scaleOf(tester, headerLogo), 1.0);
    for (var i = 4; i <= 9; i++) {
      await _tapLogo(tester, headerLogo);
      expect(_scaleOf(tester, headerLogo), closeTo(1.0 + (i - 3) * 0.08, 0.0001));
      expect(find.byKey(const Key('ai-settings-sheet')), findsNothing);
    }

    // 10회째 → 시트 열림 · 1.0배 복귀
    await _tapLogo(tester, headerLogo);
    await _settle(tester);
    expect(find.byKey(const Key('ai-settings-sheet')), findsOneWidget);
    expect(find.byKey(const Key('ai-gemini-key')), findsOneWidget);
    expect(_scaleOf(tester, headerLogo), 1.0);
    expect(tester.takeException(), isNull);

    await _tapVisible(tester, find.byKey(const Key('ai-settings-close-icon')));
    expect(find.byKey(const Key('ai-settings-sheet')), findsNothing);
    expect(appVersion, 'v2.30.2');
  });
}
