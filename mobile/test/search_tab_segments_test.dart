// 119 약물스캔 — v2.10 낱알 1정 탭 테스트
//  · 기존 2칸 세그먼트 유지 — 각인 · 외형 검색(왼쪽, 1번 · 기본 선택) | 약품명 검색(오른쪽, 2번)
//  · '각인 · 외형 검색' 탭 상단(각인 입력창 바로 위)의 'AI 사진 스캔' 카드 (v2.10 2단계: 실제 동작)
//    — [카메라 찍기] · [사진첩] · [AI 설정] 버튼 · AI 현재 설정 요약 1줄
//  · '약품명 검색' 탭: 약품명/성분명 입력창 + '검색 예시' 5개(읽기 전용 · 누를 수 없는 예시 표시) (AI 카드는 없음)
//  · 320×568 라이트/다크 오버플로 없음 · 이모지 0개

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/core/app_theme.dart';
import '../lib/core/recent_pills_store.dart';
import '../lib/core/theme_store.dart';
import '../lib/main.dart';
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
    final has = data.runes.any(_containsEmojiRune);
    expect(has, isFalse, reason: '$where 화면에 이모지가 남아 있음: "$data"');
  }
}

void main() {
  testWidgets('낱알 1정 — 2칸 세그먼트 순서(왼쪽 각인 · 외형 검색 | 오른쪽 약품명 검색) · 기본 각인·외형 탭 · AI 사진 스캔 카드가 각인 입력창 바로 위', (tester) async {
    await _pumpHome(tester);
    await _tapVisible(tester, find.byKey(const Key('home-card-single')));

    // 상단 세그먼트는 2칸 (v6: 왼쪽 각인 · 외형 검색 | 오른쪽 약품명 검색)
    final segmentKeys = find.byWidgetPredicate((w) {
      final k = w.key;
      return k is ValueKey<String> && k.value.startsWith('search-mode-');
    });
    expect(segmentKeys, findsNWidgets(2), reason: '세그먼트는 2칸 유지');
    expect(find.byKey(const Key('search-mode-name')), findsOneWidget);
    expect(find.byKey(const Key('search-mode-imprint')), findsOneWidget);
    expect(find.text('약품명 검색'), findsOneWidget);
    expect(find.text('각인 · 외형 검색'), findsOneWidget);

    // v6: 세그먼트 좌우 순서 — 왼쪽(1번)이 각인 · 외형 검색, 오른쪽(2번)이 약품명 검색
    final imprintRect = tester.getRect(find.byKey(const Key('search-mode-imprint')));
    final nameRect = tester.getRect(find.byKey(const Key('search-mode-name')));
    final imprintTextRect = tester.getRect(find.text('각인 · 외형 검색'));
    final nameTextRect = tester.getRect(find.text('약품명 검색'));
    expect(imprintRect.center.dx, lessThan(nameRect.center.dx), reason: '각인 · 외형 검색 버튼이 왼쪽에 있어야 한다');
    expect(imprintRect.right, lessThanOrEqualTo(nameRect.left + 1), reason: '두 세그먼트가 겹치지 않고 좌우로 나란히 있다');
    expect(imprintTextRect.center.dx, lessThan(nameTextRect.center.dx), reason: '왼쪽 라벨은 각인 · 외형 검색, 오른쪽 라벨은 약품명 검색');
    expect(imprintTextRect.center.dx, lessThan(nameRect.center.dx), reason: '각인 · 외형 라벨이 왼쪽 절반에 있다');
    expect(nameTextRect.center.dx, greaterThan(imprintRect.center.dx), reason: '약품명 라벨이 오른쪽 절반에 있다');
    expect(imprintRect.top, moreOrLessEquals(nameRect.top, epsilon: 0.5), reason: '두 세그먼트가 같은 줄에 있다');

    // 1단계 기본 선택 = 각인 · 외형 검색 (왼쪽 1번 · 기본 활성)
    expect(find.byKey(const Key('search-front-field')), findsOneWidget);
    expect(find.byKey(const Key('search-front-field')), findsOneWidget);
    expect(find.byKey(const Key('search-back-field')), findsOneWidget);
    expect(find.byKey(const Key('search-name-field')), findsNothing);

    // v2.10: AI 사진 스캔 카드 — 각인 입력창 바로 위에 한 장, [카메라 찍기] · [사진첩] (v2.19: [AI 설정] 링크 숨김)
    final aiCard = find.byKey(const Key('search-ai-scan-card'));
    expect(aiCard, findsOneWidget);
    expect(find.text('AI 사진 스캔'), findsOneWidget);
    expect(find.textContaining('2단계 예정'), findsNothing, reason: 'v2.10: 안내만 하던 카드가 실제 동작 카드로 바뀌었다');
    expect(find.descendant(of: aiCard, matching: find.byIcon(Icons.photo_camera_outlined)), findsNWidgets(2),
        reason: '카드 제목 아이콘 + [카메라 찍기] 버튼 아이콘');
    expect(find.descendant(of: aiCard, matching: find.byKey(const Key('search-ai-camera'))), findsOneWidget);
    expect(find.descendant(of: aiCard, matching: find.byKey(const Key('search-ai-gallery'))), findsOneWidget);
    expect(find.descendant(of: aiCard, matching: find.byKey(const Key('search-ai-settings'))), findsNothing);
    expect(find.text('카메라 찍기'), findsOneWidget);
    expect(find.text('사진첩'), findsOneWidget);
    expect(find.text('AI 설정'), findsNothing, reason: 'v2.19: 카드 우상단 AI 설정 링크 숨김(로고 10회 터치로 열림)');
    expect(find.textContaining('AI가 앞·뒤 각인과 모양·색상·제형을 읽어'), findsOneWidget);
    expect(find.byKey(const Key('search-ai-status')), findsOneWidget, reason: '현재 AI 설정 요약 1줄');
    expect(find.byKey(const Key('search-ai-error')), findsNothing);

    final aiRect = tester.getRect(aiCard);
    final frontRect = tester.getRect(find.byKey(const Key('search-front-field')));
    final toggleRect = tester.getRect(find.byKey(const Key('search-mode-imprint')));
    expect(aiRect.top, greaterThan(toggleRect.bottom), reason: '세그먼트 아래에 있다');
    expect(aiRect.bottom, lessThanOrEqualTo(frontRect.top), reason: '각인 입력창 바로 위에 있다');
    expect(frontRect.top - aiRect.bottom, lessThanOrEqualTo(80), reason: '각인 입력창에 바로 붙어 있다');

    // 기존 각인·외형 검색 기능은 그대로 유지
    for (final k in ['filter-shape', 'filter-color', 'filter-color2', 'filter-form', 'filter-line', 'search-submit', 'search-reset']) {
      expect(find.byKey(Key(k)), findsOneWidget);
    }
    // 하단 중복 안내 카드는 정리되어 AI 카드는 화면에 1장만 있다
    expect(find.textContaining('AI 사진 스캔'), findsOneWidget);
    _expectNoEmoji(tester, '낱알 1정 각인·외형');
  });

  testWidgets('약품명 검색 탭 전환 — AI 카드 없음 · 약품명 입력창 + 검색 예시 5개(읽기 전용 · 클릭 불가) · 직접 입력 검색', (tester) async {
    await _pumpHome(tester);
    await _tapVisible(tester, find.byKey(const Key('home-card-single')));
    await _tapVisible(tester, find.byKey(const Key('search-mode-name')));

    expect(find.byKey(const Key('search-name-field')), findsOneWidget);
    expect(find.byKey(const Key('search-front-field')), findsNothing);
    expect(find.byKey(const Key('search-ai-scan-card')), findsNothing, reason: 'AI 카드는 각인·외형 탭 상단에만 있다');

    // v7: 라벨은 '검색 예시' — 누를 수 있는 ActionChip은 남아 있지 않다
    expect(find.text('검색 예시'), findsOneWidget);
    expect(find.text('빠른 예시'), findsNothing);
    expect(find.byType(ActionChip), findsNothing, reason: 'v7: 예시 약물은 누를 수 없는 읽기 전용 표시');
    for (final w in ['타이레놀', '플라빅스', '노바스크', '비아그라', '아스피린']) {
      final chip = find.byKey(Key('search-example-$w'));
      expect(chip, findsOneWidget, reason: '검색 예시 $w');
      expect(find.descendant(of: chip, matching: find.text(w)), findsOneWidget);
      expect(find.descendant(of: chip, matching: find.byType(InkWell)), findsNothing,
          reason: '예시 $w에는 탭 콜백(InkWell)이 없다');
      expect(find.descendant(of: chip, matching: find.byType(GestureDetector)), findsNothing,
          reason: '예시 $w에는 제스처 처리가 없다');
    }

    // 예시 칩을 눌러도 아무 동작도 하지 않는다 (입력·검색 실행 안 됨)
    final example = find.byKey(const Key('search-example-타이레놀'));
    await tester.ensureVisible(example);
    await tester.pump(const Duration(milliseconds: 120));
    await tester.tap(example);
    await _settle(tester);
    expect(tester.widget<TextField>(find.byKey(const Key('search-name-field'))).controller!.text, isEmpty,
        reason: '예시를 눌러도 입력창이 채워지지 않는다');
    expect(find.textContaining('이름 일치'), findsNothing, reason: '예시를 눌러도 검색이 실행되지 않는다');
    expect(find.byKey(const Key('name-result-0')), findsNothing);
    expect(find.text('약품명 일부만 입력해도 바로 찾습니다'), findsOneWidget,
        reason: '예시를 눌러도 초기 안내 카드가 그대로 남는다');

    // 직접 입력(TextField) → 즉시 검색
    await tester.enterText(find.byKey(const Key('search-name-field')), '타이레놀');
    await _settle(tester);
    expect(tester.widget<TextField>(find.byKey(const Key('search-name-field'))).controller!.text, '타이레놀');
    expect(find.textContaining('이름 일치 4건'), findsOneWidget);
    expect(find.byKey(const Key('name-result-0')), findsOneWidget);

    // 다시 각인·외형 검색 탭으로 → AI 카드 복귀
    await _tapVisible(tester, find.byKey(const Key('search-mode-imprint')));
    expect(find.byKey(const Key('search-ai-scan-card')), findsOneWidget);
    expect(find.byKey(const Key('search-front-field')), findsOneWidget);
    _expectNoEmoji(tester, '낱알 1정 약품명');
  });

  testWidgets('320×568 작은 화면 — AI 사진 스캔 카드 · 2칸 세그먼트 오버플로 없음 (라이트)', (tester) async {
    await _verifySmall(tester, dark: false);
  });

  testWidgets('320×568 작은 화면 — AI 사진 스캔 카드 · 2칸 세그먼트 오버플로 없음 (다크)', (tester) async {
    await _verifySmall(tester, dark: true);
  });
}

Future<void> _verifySmall(WidgetTester tester, {required bool dark}) async {
  final p = dark ? AppPalette.dark : AppPalette.light;
  await _pumpHome(tester, size: const Size(320, 568));
  if (dark) {
    await tester.tap(find.byKey(const Key('home-dark-switch')));
    await _settle(tester);
  }
  await _tapVisible(tester, find.byKey(const Key('home-card-single')));
  expect(tester.takeException(), isNull);

  final card = tester.widget<Container>(find.byKey(const Key('search-ai-scan-card')));
  final deco = card.decoration! as BoxDecoration;
  expect(deco.color, p.surface, reason: 'v2.14 A안: 무테두리 카드는 면 색감(p.surface)으로 구분한다');
  expect(deco.border, isNull, reason: 'v2.14 A안: 중첩 테두리 제거');
  expect(find.text('AI 사진 스캔'), findsOneWidget);
  expect(find.byKey(const Key('search-ai-camera')), findsOneWidget);
  expect(find.byKey(const Key('search-ai-gallery')), findsOneWidget);
  expect(find.byKey(const Key('search-ai-settings')), findsNothing);
  expect(find.byKey(const Key('search-front-field')), findsOneWidget);
  expect(tester.takeException(), isNull, reason: '320×568 AI 사진 스캔 카드 오버플로 없음');

  // 약품명 검색 탭도 오버플로 없음
  await _tapVisible(tester, find.byKey(const Key('search-mode-name')));
  expect(find.byKey(const Key('search-name-field')), findsOneWidget);
  expect(find.byKey(const Key('search-ai-scan-card')), findsNothing);
  expect(tester.takeException(), isNull, reason: '320×568 약품명 탭 오버플로 없음');
  _expectNoEmoji(tester, '낱알 1정 320×568 (${dark ? '다크' : '라이트'})');
}
