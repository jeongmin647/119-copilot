// 119 약물스캔 — v2.28 낱알 1정 상단 세그먼트 토글 바 테두리 · 선택 구분 강화 테스트
//  · '각인 · 외형 검색 | 약품명 검색' 외곽 컨테이너: 슬레이트 테두리 #64748B · 1.3px (입력창과 통일)
//  · 선택 탭(active): 메인 블루 강조 알약 + 1.3px p.primary 테두리 + 흰 글씨/아이콘
//  · 비선택 탭: 투명 + 차분한 p.ink2 글씨/아이콘 → 누르기 전·후가 한눈에 구분
//  · 라이트/다크 모두 WCAG 대비 확인 · 탭 전환 시 선택 상태 스왑
//  · AI 설정 2칸 세그먼트도 같은 기준(외곽 #64748B 1.3px) 적용 · 버전은 v2.28 유지

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/core/app_theme.dart';
import '../lib/core/guidelines_data.dart';
import '../lib/core/recent_pills_store.dart';
import '../lib/core/theme_store.dart';
import '../lib/main.dart';
import '../lib/screens/home_screen.dart';

double _contrastRatio(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  final hi = la > lb ? la : lb;
  final lo = la > lb ? lb : la;
  return (hi + 0.05) / (lo + 0.05);
}

Future<void> _waitFor(WidgetTester tester, Finder finder,
    {int tries = 160}) async {
  for (var i = 0; i < tries; i++) {
    if (finder.evaluate().isNotEmpty) {
      await tester.pump(const Duration(milliseconds: 40));
      return;
    }
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump(const Duration(milliseconds: 20));
  }
  fail('시간 안에 화면을 찾지 못했습니다: $finder');
}

Future<void> _settle(WidgetTester tester, [int ms = 450]) async {
  await tester.pump();
  await tester
      .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
  await tester.pump(Duration(milliseconds: ms));
  await tester.pump(const Duration(milliseconds: 60));
}

Future<void> _openSingleTab(WidgetTester tester, {required bool dark}) async {
  tester.view.physicalSize = const Size(412, 1500);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(PillScanApp(
    splashDuration: Duration.zero,
    recentStore: RecentPillsStore.memory(),
    themeStore: ThemeStore.memory(),
  ));
  await _waitFor(tester, find.byType(HomeScreen));
  if (dark) {
    await tester.tap(find.byKey(const Key('home-dark-switch')));
    await _settle(tester);
  }
  final card = find.byKey(const Key('home-card-single'));
  await tester.ensureVisible(card);
  await tester.pump(const Duration(milliseconds: 120));
  await tester.tap(card);
  await _settle(tester);
}

BoxDecoration _pillDecoration(WidgetTester tester, String key) {
  final pill = tester.widget<AnimatedContainer>(
    find
        .descendant(
            of: find.byKey(Key(key)), matching: find.byType(AnimatedContainer))
        .first,
  );
  return pill.decoration! as BoxDecoration;
}

Color? _segmentTextColor(WidgetTester tester, String key, String label) {
  final text = tester.widget<Text>(
    find.descendant(of: find.byKey(Key(key)), matching: find.text(label)),
  );
  return text.style?.color;
}

void _expectPillActive(
    WidgetTester tester, AppPalette p, String key, String label) {
  final deco = _pillDecoration(tester, key);
  expect(deco.color, p.primary, reason: '선택 탭 $key — 메인 블루 강조 알약');
  final border = deco.border! as Border;
  expect(border.top.style, BorderStyle.solid);
  expect(border.top.width, appInputBorderWidth);
  expect(border.top.color, p.primary, reason: '선택 탭 $key — 1.3px 파란 강조 테두리');
  expect(_segmentTextColor(tester, key, label), Colors.white,
      reason: '선택 탭 $key — 선명한 흰 글씨');
}

void _expectPillInactive(
    WidgetTester tester, AppPalette p, String key, String label) {
  final deco = _pillDecoration(tester, key);
  expect(deco.color, Colors.transparent, reason: '비선택 탭 $key — 배경 없음');
  final border = deco.border! as Border;
  expect(border.top.color, Colors.transparent,
      reason: '비선택 탭 $key — 테두리는 자리만 유지(투명)');
  expect(_segmentTextColor(tester, key, label), p.ink2,
      reason: '비선택 탭 $key — 차분한 잉크2 글씨');
}

void main() {
  for (final dark in [false, true]) {
    final p = dark ? AppPalette.dark : AppPalette.light;
    final label = dark ? '다크' : '라이트';

    testWidgets('$label — 상단 세그먼트 바 외곽 #64748B 1.3px · 선택 탭 파란 알약 · 탭 전환 스왑',
        (tester) async {
      await _openSingleTab(tester, dark: dark);

      final toggle =
          tester.widget<Container>(find.byKey(const Key('search-toggle-bar')));
      final deco = toggle.decoration! as BoxDecoration;
      expect(deco.color, p.track);
      expect(deco.borderRadius, BorderRadius.circular(14));
      final border = deco.border! as Border;
      expect(border.top.style, BorderStyle.solid, reason: '외곽 실선 테두리');
      expect(border.top.width, 1.3, reason: '외곽 테두리 두께 1.3px');
      expect(border.top.color, const Color(0xFF64748B),
          reason: '외곽 테두리 색 #64748B (v2.28 입력창과 통일)');
      expect(border.top.color, p.inputBorder);

      // 기본 선택 = 각인 · 외형 검색(왼쪽), 비선택 = 약품명 검색(오른쪽)
      _expectPillActive(tester, p, 'search-mode-imprint', '각인 · 외형 검색');
      _expectPillInactive(tester, p, 'search-mode-name', '약품명 검색');

      // 약품명 검색 탭을 누르면 선택 상태가 반대가 된다
      await tester.tap(find.byKey(const Key('search-mode-name')));
      await _settle(tester);
      _expectPillInactive(tester, p, 'search-mode-imprint', '각인 · 외형 검색');
      _expectPillActive(tester, p, 'search-mode-name', '약품명 검색');

      // 다시 각인 · 외형 검색 탭을 누르면 원복
      await tester.tap(find.byKey(const Key('search-mode-imprint')));
      await _settle(tester);
      _expectPillActive(tester, p, 'search-mode-imprint', '각인 · 외형 검색');
    });

    test('$label WCAG 대비 — 강조 알약 vs 트랙 3:1 · 흰 글씨 vs 알약 3:1 · 비선택 글씨 4.5:1',
        () {
      final pillVsTrack = _contrastRatio(p.primary, p.track);
      final whiteVsPill = _contrastRatio(Colors.white, p.primary);
      final inactiveText = _contrastRatio(p.ink2, p.track);
      // ignore: avoid_print
      print(
          '[$label] primary vs track = ${pillVsTrack.toStringAsFixed(2)}:1, white vs primary = ${whiteVsPill.toStringAsFixed(2)}:1, ink2 vs track = ${inactiveText.toStringAsFixed(2)}:1');
      expect(pillVsTrack, greaterThanOrEqualTo(3.0),
          reason: '$label 선택 알약이 트랙 배경과 3:1 이상');
      expect(whiteVsPill, greaterThanOrEqualTo(3.0),
          reason: '$label 선택 알약 위 흰 글씨 3:1 이상');
      expect(inactiveText, greaterThanOrEqualTo(4.5),
          reason: '$label 비선택 글씨 4.5:1 이상');
      expect(_contrastRatio(p.inputBorder, p.canvas), greaterThanOrEqualTo(3.0),
          reason: '$label 외곽 테두리 vs 바탕');
      expect(
          _contrastRatio(p.inputBorder, p.surface), greaterThanOrEqualTo(3.0),
          reason: '$label 외곽 테두리 vs 카드');
    });
  }

  test('소스 점검 — 세그먼트 바 외곽 테두리·선택/비선택 색상·AI 설정 세그먼트 통일', () {
    final search = File('lib/screens/search_tab.dart').readAsStringSync();
    expect(search.contains("Key('search-toggle-bar')"), isTrue);
    expect(
        search.contains(
            'border: Border.all(color: p.inputBorder, width: appInputBorderWidth)'),
        isTrue,
        reason: '낱알 1정 세그먼트 외곽은 #64748B · 1.3px');
    final segmentStart = search.indexOf('class _SegmentButton');
    final segmentBlock = search.substring(
        segmentStart, search.indexOf('class _FilterChipButton', segmentStart));
    expect(
        segmentBlock.contains('color: active ? p.primary : Colors.transparent'),
        isTrue);
    expect(
        segmentBlock.contains(
            'border: Border.all(color: active ? p.primary : Colors.transparent, width: appInputBorderWidth)'),
        isTrue);
    expect(segmentBlock.contains('final fg = active ? Colors.white : p.ink2;'),
        isTrue);

    final ai = File('lib/widgets/ai_settings_sheet.dart').readAsStringSync();
    expect(ai.contains("Key('ai-mode-toggle')"), isTrue);
    expect(
        ai.contains(
            'border: Border.all(color: p.inputBorder, width: appInputBorderWidth)'),
        isTrue,
        reason: 'AI 설정 2칸 세그먼트도 같은 슬레이트 테두리');
    final providerStart = ai.indexOf('class _ProviderButton');
    final providerBlock = ai.substring(providerStart);
    expect(
        providerBlock.contains(
            'border: Border.all(color: selected ? p.primary : Colors.transparent, width: appInputBorderWidth)'),
        isTrue);
  });

  test('버전 v2.29 · pubspec · 변경 이력에 세그먼트 강조 문구', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    expect(pubspec, contains('version: 2.30.2+233'));
    expect(appVersion, 'v2.30.2');
    expect(appChangelog.length, 44);
    expect(appChangelog.first.version, 'v2.30.2');
    final byVersion = {for (final e in appChangelog) e.version: e.summary};
    expect(byVersion['v2.28'], contains('모든 검색창·입력창 평소 테두리 가시성 개선'));
    expect(byVersion['v2.28'], contains('슬레이트 테두리(#64748B · 1.3px)'));
    expect(byVersion['v2.28'], contains('상단 세그먼트 바'));
    expect(appChangelog[1].version, 'v2.30.1');
    expect(appChangelog[2].version, 'v2.30');
    expect(appChangelog[3].version, 'v2.29.1');
    expect(appChangelog[4].version, 'v2.29');
    expect(appChangelog[5].version, 'v2.28');
    final guideline = File('lib/screens/guideline_tab.dart').readAsStringSync();
    expect(guideline, contains('업데이트 이력 (v1.0 ~ \$appVersion)'));
  });
}
