// 119 약물스캔 — 화면 흐름 위젯 테스트 (v3: 이모지 없는 벡터 UI · 4탭 좌우 스와이프)
//  · HOME(경기도소방재난본부 로고 · 4개 선택 카드) → APP(심볼 배지 · 4탭) → 처음으로
//  · 부분 검색 시 전체 고위험 경고 배너(5개)가 목록에 뜨지 않는지
//  · 고위험 약 선택 시 상세 시트에 그 약의 경고만 뜨는지
//  · 결과 카드 약 이미지 썸네일 · 다크모드 토글 · 다중 스캔 · 처방전 · 부록
//  · PageView 좌우 스와이프 + 입력 상태 유지 · PillShapeIcon / ColorSwatchDot 렌더링

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/core/app_theme.dart';
import '../lib/core/recent_pills_store.dart';
import '../lib/core/theme_store.dart';
import '../lib/main.dart';
import '../lib/screens/app_shell.dart';
import '../lib/screens/home_screen.dart';
import '../lib/screens/pill_detail_sheet.dart';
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

/// 고정 시간만큼만 pump한다 (CircularProgressIndicator 같은 무한 애니메이션이 있어도 멈추지 않음).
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
  // v2.16 — 스플래시 → 홈 350ms 페이드 전환(AnimatedSwitcher)이 끝날 때까지 기다린다.
  await tester.pump(const Duration(milliseconds: 400));
  expect(find.byType(HomeScreen), findsOneWidget);
}

Future<void> _tapVisible(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pump(const Duration(milliseconds: 120));
  await tester.tap(finder);
  await _settle(tester);
}

bool _containsEmoji(String s) {
  for (final r in s.runes) {
    if (r >= 0x1F000) return true;
    if (r >= 0x2600 && r <= 0x27BF) return true;
    if (r == 0x2B50 || r == 0x2705 || r == 0x274C || r == 0x2757 || r == 0x2794 || r == 0xFE0F) {
      return true;
    }
  }
  return false;
}

void _expectNoEmoji(WidgetTester tester, String where) {
  for (final w in tester.widgetList<Text>(find.byType(Text))) {
    final data = w.data ?? w.textSpan?.toPlainText() ?? '';
    expect(_containsEmoji(data), isFalse, reason: '$where 화면에 이모지가 남아 있음: "$data"');
  }
}

/// v2.14 — 하단 4탭 네비게이션 바의 선택 표시(라벨 색)를 읽는다 (선택: 메인 블루 · 비선택: 연한 회색)
Color _tabLabelColor(WidgetTester tester, String key) {
  final text = tester.widget<Text>(
    find.descendant(of: find.byKey(Key('tab-$key')), matching: find.byType(Text)),
  );
  return text.style!.color!;
}

Future<void> _verifyVectorFilterChips(WidgetTester tester, {required bool dark}) async {
  await _pumpHome(tester, size: const Size(320, 568));
  if (dark) {
    await tester.tap(find.byKey(const Key('home-dark-switch')));
    await _settle(tester);
  }
  await _tapVisible(tester, find.byKey(const Key('home-card-single')));
  expect(tester.takeException(), isNull);

  // 모양 선택 시트: 11개 옵션 중 10개가 PillShapeIcon(기타는 more_horiz 아이콘)
  await _tapVisible(tester, find.byKey(const Key('filter-shape')));
  expect(find.byType(PillShapeIcon).evaluate().length, greaterThanOrEqualTo(10));
  expect(tester.takeException(), isNull);
  await tester.ensureVisible(find.text('팔각형'));
  await tester.pump(const Duration(milliseconds: 120));
  await tester.tap(find.text('팔각형'));
  await _settle(tester);
  expect(tester.takeException(), isNull, reason: '모양 선택 후 오버플로/예외 없음');

  // 색상 선택 시트: 16개 ColorSwatchDot
  await _tapVisible(tester, find.byKey(const Key('filter-color')));
  expect(find.byType(ColorSwatchDot).evaluate().length, greaterThanOrEqualTo(16));
  expect(tester.takeException(), isNull);
  await tester.ensureVisible(find.text('분홍'));
  await tester.pump(const Duration(milliseconds: 120));
  await tester.tap(find.text('분홍'));
  await _settle(tester);
  expect(tester.takeException(), isNull, reason: '색상 선택 후 오버플로/예외 없음');

  // 선택된 필터 칩 안에 벡터 비주얼이 들어간다
  expect(
    find.descendant(of: find.byKey(const Key('filter-shape')), matching: find.byType(PillShapeIcon)),
    findsOneWidget,
  );
  expect(
    find.descendant(of: find.byKey(const Key('filter-color')), matching: find.byType(ColorSwatchDot)),
    findsOneWidget,
  );
  expect(find.text('팔각형'), findsOneWidget);
  expect(find.text('분홍'), findsOneWidget);
  _expectNoEmoji(tester, '필터 칩 (${dark ? '다크' : '라이트'})');
}

void main() {
  testWidgets('HOME 첫 화면 — 경기도소방재난본부 로고 · 4개 선택 카드 · 다크모드 스위치', (tester) async {
    await _pumpHome(tester);

    expect(find.byType(HomeScreen), findsOneWidget);
    expect(find.byType(AppShell), findsNothing);
    expect(find.byKey(const Key('home-logo-full')), findsOneWidget);
    expect(find.text('119 약물스캔'), findsOneWidget);
    expect(find.textContaining('식약처 DB 25,551건 · 2023 표준지침'), findsOneWidget);
    expect(find.byKey(const Key('home-dark-switch')), findsOneWidget);

    for (final k in ['single', 'multi', 'rx', 'appendix']) {
      expect(find.byKey(Key('home-card-$k')), findsOneWidget);
    }
    expect(find.text('낱알 1정'), findsOneWidget);
    expect(find.text('다중 스캔'), findsOneWidget);
    expect(find.text('처방전 · 약봉투'), findsOneWidget);
    expect(find.text('부록 · 표준지침'), findsOneWidget);
  });

  testWidgets('부분 각인 75 검색 — 전체 경고 배너 없음 · 개별 배지/썸네일 · 비아그라 상세는 자기 경고만', (tester) async {
    await _pumpHome(tester);

    await tester.tap(find.byKey(const Key('home-card-single')));
    await _settle(tester);

    expect(find.byType(AppShell), findsOneWidget);
    expect(find.byKey(const Key('app-logo-symbol')), findsOneWidget);
    expect(find.byKey(const Key('app-dark-toggle')), findsOneWidget);
    expect(find.byKey(const Key('app-home-button')), findsOneWidget);
    for (final k in ['single', 'multi', 'rx', 'appendix']) {
      expect(find.byKey(Key('tab-$k')), findsOneWidget);
    }
    // 낱알 1정 기본 화면은 각인·외형 검색
    expect(find.byKey(const Key('search-front-field')), findsOneWidget);

    // 부분 각인 75 → 후보 501건 (예전에는 5대 고위험 배너가 모두 떴던 케이스)
    await tester.enterText(find.byKey(const Key('search-front-field')), '75');
    await tester.tap(find.byKey(const Key('search-submit')));
    await _settle(tester);

    expect(find.textContaining('후보 501건'), findsOneWidget);
    expect(find.byType(RiskBanner), findsNothing, reason: '목록 화면에는 전체 고위험 경고 배너가 뜨지 않아야 한다');
    expect(find.textContaining('현장 필독 경고'), findsNothing);
    expect(find.byType(RiskBadge), findsWidgets, reason: '실제로 고위험인 카드에만 작은 배지가 붙는다');
    expect(find.byKey(const Key('imprint-result-0')), findsOneWidget);
    expect(
      find.descendant(of: find.byKey(const Key('imprint-result-0')), matching: find.byType(PillThumb)),
      findsOneWidget,
      reason: '결과 카드마다 약 이미지 썸네일을 보여 준다',
    );

    // 초기화 → 약품명 검색 전환
    await _tapVisible(tester, find.byKey(const Key('search-reset')));
    await _tapVisible(tester, find.byKey(const Key('search-mode-name')));
    expect(find.byKey(const Key('search-name-field')), findsOneWidget);

    // 부분 약품명 '정' — 20,328건 매칭, 목록 화면에 경고 배너 없음
    await tester.enterText(find.byKey(const Key('search-name-field')), '정');
    await _settle(tester);
    expect(find.textContaining('이름 일치 20328건'), findsOneWidget);
    expect(find.byType(RiskBanner), findsNothing);
    expect(find.byType(PillResultCard), findsWidgets);

    // 고위험 약(비아그라) 검색
    await tester.enterText(find.byKey(const Key('search-name-field')), '비아그라');
    await _settle(tester);
    expect(find.byType(RiskBanner), findsNothing, reason: '목록에서는 전체 배너 대신 카드 배지만 사용');
    expect(find.byType(RiskBadge), findsWidgets);
    expect(find.byKey(const Key('name-result-0')), findsOneWidget);
    expect(
      find.descendant(of: find.byKey(const Key('name-result-0')), matching: find.byType(PillThumb)),
      findsOneWidget,
    );

    // 카드 탭 → 상세 시트에서 그 약의 경고(NTG 금기)만 전체 배너로 표시
    await tester.tap(find.byKey(const Key('name-result-0')));
    await _settle(tester, 550);
    expect(find.byType(RiskBanner), findsOneWidget);
    final banner = tester.widget<RiskBanner>(find.byType(RiskBanner));
    expect(banner.rule.id, 'ntg_contra');
    expect(find.text('약품 정보 복사'), findsOneWidget);

    // 상세 시트 닫기
    await tester.tap(find.text('닫기'));
    await _settle(tester, 450);
    expect(find.byType(RiskBanner), findsNothing);

    // 처음으로 → HOME
    await tester.tap(find.byKey(const Key('app-home-button')));
    await _settle(tester);
    expect(find.byType(HomeScreen), findsOneWidget);
    expect(find.byType(AppShell), findsNothing);
  });

  testWidgets('다크모드 토글 — HOME 스위치로 다크 전환(로고 카드는 흰색 유지) · APP 상단 토글 연동', (tester) async {
    await _pumpHome(tester);

    final lightCtx = tester.element(find.byType(HomeScreen));
    expect(Theme.of(lightCtx).brightness, Brightness.light);
    expect(AppPalette.of(lightCtx).isDark, isFalse);

    await tester.tap(find.byKey(const Key('home-dark-switch')));
    await _settle(tester);

    final darkCtx = tester.element(find.byType(HomeScreen));
    expect(Theme.of(darkCtx).brightness, Brightness.dark);
    final darkPalette = AppPalette.of(darkCtx);
    expect(darkPalette.isDark, isTrue);
    expect(darkPalette.canvas, AppPalette.dark.canvas);
    expect(darkPalette.ink, AppPalette.dark.ink);

    // 다크모드에서도 로고 카드 배경은 흰색 유지 (남색 로고 글자가 보이도록)
    final logoCard = tester.widget<Container>(find.byKey(const Key('home-logo-card')));
    final deco = logoCard.decoration! as BoxDecoration;
    expect(deco.color, Colors.white);

    // 다크 상태로 APP 진입 → 상단 토글로 라이트 복귀
    await tester.tap(find.byKey(const Key('home-card-appendix')));
    await _settle(tester);
    expect(find.byType(AppShell), findsOneWidget);
    expect(Theme.of(tester.element(find.byType(AppShell))).brightness, Brightness.dark);

    await tester.tap(find.byKey(const Key('app-dark-toggle')));
    await _settle(tester);
    expect(Theme.of(tester.element(find.byType(AppShell))).brightness, Brightness.light);
  });

  testWidgets('다중 스캔 탭 — 비권장 안내 · 약품명 즉시 검색 · 낱알 1정 이동', (tester) async {
    await _pumpHome(tester);
    await tester.tap(find.byKey(const Key('home-card-multi')));
    await _settle(tester);

    expect(find.text('비권장 기능 (보조용)'), findsOneWidget);
    expect(find.byKey(const Key('multi-search-field')), findsOneWidget);

    await tester.enterText(find.byKey(const Key('multi-search-field')), '타이레놀');
    await _settle(tester);
    expect(find.byType(RiskBanner), findsNothing);
    expect(find.byType(RiskBadge), findsWidgets);
    expect(find.byKey(const Key('multi-result-0')), findsOneWidget);
    expect(
      find.descendant(of: find.byKey(const Key('multi-result-0')), matching: find.byType(PillThumb)),
      findsOneWidget,
    );

    await _tapVisible(tester, find.byKey(const Key('multi-go-single')));
    expect(find.byKey(const Key('search-front-field')), findsOneWidget);
  });

  testWidgets('처방전 탭 — 개인정보 가림 슬라이더 · 접이식 도움말 · 부록 탭 — 표준지침 검색/접기', (tester) async {
    await _pumpHome(tester);
    await tester.tap(find.byKey(const Key('home-card-rx')));
    await _settle(tester);

    // v2.11: 상단 가림 비율 슬라이더 · AI 카드 · 개인정보 안내는 항상 표시
    expect(find.text('상단 가림 비율'), findsOneWidget);
    expect(find.byKey(const Key('rx-mask-card')), findsOneWidget);
    expect(find.byKey(const Key('rx-ai-scan-card')), findsOneWidget,
        reason: 'v2.10: 처방전 탭에 AI 판독 카드([카메라 찍기] · [사진첩] · [AI 설정])가 있다');
    expect(find.byKey(const Key('rx-privacy-notice')), findsOneWidget,
        reason: '개인정보를 저장하지 않고 판독에만 사용함을 안내한다');
    expect(find.text('20%'), findsOneWidget);

    // v2.11: '웹앱에서도 사용할 수 있어요' 카드/문구 완전 삭제
    expect(find.textContaining('웹앱'), findsNothing);
    expect(find.textContaining('streamlit'), findsNothing);

    await tester.drag(find.byType(Slider), const Offset(300, 0));
    await _settle(tester, 250);
    expect(find.text('60%'), findsOneWidget, reason: 'v2.22: 슬라이더 범위 0~60%');

    // v2.11: '이렇게 동작해요' + '개인정보 가림 안내' 는 기본 접힘 → (?) 토글로 펼침/접힘
    final helpToggle = find.byKey(const Key('rx-help-toggle'));
    expect(helpToggle, findsOneWidget);
    expect(find.descendant(of: helpToggle, matching: find.byIcon(Icons.help_outline_rounded)), findsOneWidget);
    expect(find.text('동작 방식 · 개인정보 가림 안내'), findsOneWidget);
    expect(find.text('이렇게 동작해요'), findsNothing, reason: 'v2.11: 도움말은 기본 접힘 상태');
    expect(find.text('개인정보 가림 안내'), findsNothing, reason: 'v2.11: 도움말은 기본 접힘 상태');

    await tester.ensureVisible(helpToggle);
    await tester.pump(const Duration(milliseconds: 120));
    await tester.tap(helpToggle);
    await _settle(tester, 500);
    expect(find.text('이렇게 동작해요'), findsOneWidget, reason: 'v2.11: 토글을 누르면 도움말이 펼쳐진다');
    expect(find.text('개인정보 가림 안내'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.ensureVisible(helpToggle);
    await tester.pump(const Duration(milliseconds: 120));
    await tester.tap(helpToggle);
    await _settle(tester, 500);
    expect(find.text('이렇게 동작해요'), findsNothing, reason: 'v2.11: 다시 누르면 도움말이 접힌다');
    expect(find.text('개인정보 가림 안내'), findsNothing);

    // 부록 탭으로 전환
    await tester.tap(find.byKey(const Key('tab-appendix')));
    await _settle(tester);
    expect(find.byKey(const Key('guideline-search-field')), findsOneWidget);

    await tester.enterText(find.byKey(const Key('guideline-search-field')), '저혈당');
    await _settle(tester);
    expect(find.textContaining('5대 고위험 약물군 · 1개'), findsOneWidget);
    expect(find.textContaining('증상별 현장처치 · 2개'), findsOneWidget);

    await tester.tap(find.textContaining('급성 저혈당 쇼크 주의'));
    await _settle(tester);
    expect(find.textContaining('예시 ·'), findsOneWidget);
  });

  testWidgets('v2.12 부록 4번째 세그먼트 — 사용법 · 안내 카드 3종 · 약학정보원 바로가기 · 320×568 오버플로 없음', (tester) async {
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const launcherChannel = MethodChannel('plugins.flutter.io/url_launcher');
    MethodCall? launched;
    messenger.setMockMethodCallHandler(launcherChannel, (call) async {
      if (call.method == 'launch') {
        launched = call;
        return true;
      }
      return false;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(launcherChannel, null));

    await _pumpHome(tester, size: const Size(320, 568));
    await _tapVisible(tester, find.byKey(const Key('home-card-appendix')));
    expect(tester.takeException(), isNull);

    // 4개 세그먼트 칩 (전체 · 5대 고위험 · 증상별 처치 · 사용법 · 안내)
    for (final k in ['all', 'redflag', 'symptom', 'guide']) {
      expect(find.byKey(Key('guideline-seg-$k')), findsOneWidget);
    }
    expect(find.text('사용법 · 안내'), findsOneWidget);

    // 기본(전체)에서는 사용법 카드가 없고 검색창·지침 목록이 보인다
    expect(find.byKey(const Key('guide-quick-start')), findsNothing);
    expect(find.byKey(const Key('guideline-search-field')), findsOneWidget);

    // 4번째 세그먼트로 전환
    await tester.ensureVisible(find.byKey(const Key('guideline-seg-guide')));
    await tester.pump(const Duration(milliseconds: 120));
    await tester.tap(find.byKey(const Key('guideline-seg-guide')));
    await _settle(tester);
    expect(find.byKey(const Key('guide-quick-start')), findsOneWidget);
    expect(find.byKey(const Key('guide-unidentifiable')), findsOneWidget);
    expect(find.byKey(const Key('guide-privacy-notice')), findsOneWidget);
    expect(find.byKey(const Key('guideline-search-field')), findsNothing, reason: '사용법·안내에서는 검색창을 숨긴다');

    // 카드 1 — 현장 빠른 사용법
    expect(find.textContaining('유사문자 1탭 보정'), findsOneWidget);
    expect(find.textContaining('0↔O · 1↔I↔L · 8↔B · 5↔S · 2↔Z'), findsOneWidget);
    expect(find.textContaining('고위험(danger) 2회 강진동'), findsOneWidget);
    expect(find.textContaining('주의(warning) 1회 짧은 진동'), findsOneWidget);
    expect(find.textContaining('출동 메모 북마크'), findsOneWidget);
    expect(find.textContaining('처방전 상단 개인정보 실시간 가림'), findsOneWidget);
    // 카드 2 — 식별 불가 약물 & 약학정보원
    expect(find.textContaining('시럽 · 연고 · 점안액 · 흡입제 · 파스'), findsOneWidget);
    expect(find.textContaining('https://www.health.kr/searchIdentity/search.asp'), findsOneWidget);
    // v2.12: '링크 복사' 버튼 대신 '약학정보원 바로가기' 외부 브라우저 버튼
    expect(find.byKey(const Key('guide-healthkr-copy')), findsNothing, reason: 'v2.12: 링크 복사 버튼 삭제');
    expect(find.textContaining('주소 복사'), findsNothing);
    final openBtn = find.byKey(const Key('guide-healthkr-open'));
    expect(openBtn, findsOneWidget);
    expect(find.text('약학정보원 바로가기'), findsOneWidget);
    expect(find.descendant(of: openBtn, matching: find.byIcon(Icons.open_in_new_rounded)), findsOneWidget);
    await tester.ensureVisible(openBtn);
    await tester.pump(const Duration(milliseconds: 120));
    await tester.tap(openBtn);
    await _settle(tester);
    expect(launched, isNotNull, reason: 'v2.12: 버튼을 누르면 url_launcher 채널로 바로가기를 요청한다');
    expect(launched!.method, 'launch');
    final args = Map<String, Object?>.from(launched!.arguments as Map);
    expect(args['url'], 'https://www.health.kr/searchIdentity/search.asp');
    expect(args['useWebView'], isFalse, reason: '외부 브라우저(LaunchMode.externalApplication)로 연다');
    expect(args['useSafariVC'], isFalse);
    expect(find.textContaining('브라우저를 열지 못했습니다'), findsNothing, reason: '성공 시 오류 스냅바 없음');
    // 카드 3 — 개인정보 · 오프라인 DB · 면책
    expect(find.textContaining('서버나 기기에 저장되지 않습니다'), findsOneWidget);
    expect(find.textContaining('25,551건'), findsWidgets);
    expect(find.textContaining('참고 보조도구'), findsWidgets);
    expect(tester.takeException(), isNull, reason: '320×568 사용법·안내 오버플로 없음');
    _expectNoEmoji(tester, '부록 사용법 · 안내');

    // 아래 카드까지 스크롤해도 오버플로 없음
    await tester.ensureVisible(find.byKey(const Key('guide-privacy-notice')));
    await tester.pump(const Duration(milliseconds: 150));
    expect(tester.takeException(), isNull);

    // 전체 세그먼트로 복귀하면 지침 목록 + 검색창
    await tester.ensureVisible(find.byKey(const Key('guideline-seg-all')));
    await tester.pump(const Duration(milliseconds: 120));
    await tester.tap(find.byKey(const Key('guideline-seg-all')));
    await _settle(tester);
    expect(find.byKey(const Key('guide-quick-start')), findsNothing);
    expect(find.byKey(const Key('guideline-search-field')), findsOneWidget);
    expect(find.textContaining('5대 고위험 약물군 · '), findsOneWidget);
    expect(find.textContaining('증상별 현장처치 · '), findsOneWidget);
  });

  testWidgets('v3 이모지 없음 — HOME·4탭 모두 벡터 아이콘/텍스트만 사용, 좌우 스와이프로 전환 + 입력 유지', (tester) async {
    await _pumpHome(tester);
    _expectNoEmoji(tester, 'HOME');

    await tester.tap(find.byKey(const Key('home-card-single')));
    await _settle(tester);
    _expectNoEmoji(tester, '낱알 1정');
    expect(find.byType(PageView), findsOneWidget);
    expect(find.byKey(const Key('app-page-view')), findsOneWidget);
    for (final k in ['single', 'multi', 'rx', 'appendix']) {
      expect(find.descendant(of: find.byKey(Key('tab-$k')), matching: find.byType(Icon)), findsOneWidget,
          reason: '탭마다 이모지 대신 벡터 아이콘이 붙는다');
    }

    // 각인 입력 후 왼쪽 스와이프 → 2번째 칸(다중 스캔)
    await tester.enterText(find.byKey(const Key('search-front-field')), '75');
    await _settle(tester, 150);
    final pvRect = tester.getRect(find.byKey(const Key('app-page-view')));
    await tester.dragFrom(
      Offset(pvRect.right - 30, pvRect.top + 24),
      Offset(-(pvRect.width * 0.7), 0),
    );
    await _settle(tester, 500);
    expect(find.byKey(const Key('multi-search-field')), findsOneWidget);
    expect(_tabLabelColor(tester, 'multi'), AppPalette.light.primary,
        reason: '스와이프 후 2번째 탭이 즉시 활성화된다');
    expect(_tabLabelColor(tester, 'single'), AppPalette.light.ink3);
    _expectNoEmoji(tester, '다중 스캔');

    // 오른쪽 스와이프로 1번째 칸 복귀 → 입력값 유지(keep-alive)
    await tester.dragFrom(
      Offset(pvRect.left + 30, pvRect.top + 24),
      Offset(pvRect.width * 0.7, 0),
    );
    await _settle(tester, 500);
    expect(find.byKey(const Key('search-front-field')), findsOneWidget);
    final frontField = tester.widget<TextField>(find.byKey(const Key('search-front-field')));
    expect(frontField.controller!.text, '75', reason: '탭을 스와이프해 떠났다 돌아와도 입력한 각인이 유지된다');
    expect(_tabLabelColor(tester, 'single'), AppPalette.light.primary);

    // 나머지 탭도 이모지 없이
    for (final k in ['rx', 'appendix']) {
      await tester.tap(find.byKey(Key('tab-$k')));
      await _settle(tester);
      _expectNoEmoji(tester, k);
    }
  });

  testWidgets('v3 필터 칩 — PillShapeIcon · ColorSwatchDot 렌더링 (라이트 · 320×568)', (tester) async {
    await _verifyVectorFilterChips(tester, dark: false);
  });

  testWidgets('v3 필터 칩 — PillShapeIcon · ColorSwatchDot 렌더링 (다크 · 320×568)', (tester) async {
    await _verifyVectorFilterChips(tester, dark: true);
  });

  testWidgets('320×568 작은 화면 — HOME(4개 카드) · APP(4탭) 오버플로 없음', (tester) async {
    await _pumpHome(tester, size: const Size(320, 568));
    expect(tester.takeException(), isNull);

    for (final card in ['single', 'multi', 'rx', 'appendix']) {
      final cardFinder = find.byKey(Key('home-card-$card'));
      await tester.ensureVisible(cardFinder);
      await tester.pump(const Duration(milliseconds: 150));
      await tester.tap(cardFinder);
      await _settle(tester);
      expect(tester.takeException(), isNull, reason: 'HOME→APP($card) 진입 시 오버플로 없음');

      // APP 상단 · 4탭 모두 확인
      for (final tab in ['single', 'multi', 'rx', 'appendix']) {
        await tester.tap(find.byKey(Key('tab-$tab')));
        await _settle(tester, 250);
        expect(tester.takeException(), isNull, reason: '$card→$tab 탭 전환 시 오버플로 없음');
      }

      await tester.tap(find.byKey(const Key('app-home-button')));
      await _settle(tester);
      expect(find.byType(HomeScreen), findsOneWidget);
      expect(tester.takeException(), isNull, reason: '$card→HOME 복귀 시 오버플로 없음');
    }
  });
}
