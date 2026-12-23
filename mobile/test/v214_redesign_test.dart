// 119 약물스캔 — v2.14 A안 리디자인 · 단계별 진행 표시 · 사진 확대 · 스플래시 · 최근 본 약 테스트
//  · A안: 슬림 상단 바 + 하단 4탭 네비게이션 바(PageView 양방향 동기화 · FAB 비겹침) + 무테두리 팔레트
//      라이트 #F2F4F7 / #FFFFFF · 다크 #0F172A / #1E293B / 입력칸 #111827
//      AI 사진 스캔 카드: [카메라 찍기] 메인 블루 1개 + [사진첩] 고스트 버튼
//  · 단계별 진행 표시: 사진 전송 중(0s) -> AI 각인·외형 분석 중(1.5s) -> 25,551건 DB 대조 중(3.5s)
//  · 고화질 약 사진 확대: InteractiveViewer(핀치 줌 · 더블탭 · 닫기)
//  · 스플래시(약 700ms · ㄱㄱㄷ 로고 + 119 약물스캔) + 최근 본 약(RecentPillsStore · 로컬 JSON · 최대 6건 · 가로 칩)
//  · 320×568 라이트/다크 오버플로 없음 · 이모지 0개

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/core/ai_settings_store.dart';
import '../lib/core/ai_vision_client.dart';
import '../lib/core/app_nav.dart';
import '../lib/core/app_theme.dart';
import '../lib/core/bookmark_store.dart';
import '../lib/core/pill_engine.dart';
import '../lib/core/recent_pills_store.dart';
import '../lib/core/theme_store.dart';
import '../lib/main.dart';
import '../lib/screens/app_shell.dart';
import '../lib/screens/home_screen.dart';
import '../lib/screens/pill_detail_sheet.dart';
import '../lib/widgets/ai_scan_card.dart';
import '../lib/widgets/image_zoom_viewer.dart';

late List<PillItem> _db;

/// 16x16 흰색 PNG (사진 미리보기 · 확대 뷰어 테스트용)
const String _whitePng16B64 =
    'iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAIAAACQkWg2AAAAGUlEQVR4nGP8//8/AymAiSTVoxpGNQwpDQBVbQMdPVIhQwAAAABJRU5ErkJggg==';

Uint8List _whitePng16() => Uint8List.fromList(base64Decode(_whitePng16B64));

PillItem _item(int n, {String image = ''}) {
  return PillItem.fromJson({
    'ITEM_SEQ': '',
    'ITEM_NAME': '테스트정$n밀리그램',
    'PRINT_FRONT': 'T$n',
    'PRINT_BACK': '',
    'COLOR_CLASS1': '하양',
    'COLOR_CLASS2': '',
    'CLASS_NAME': '해열진통제',
    'DRUG_SHAPE': '원형',
    'CHART': '흰색 원형 정제',
    'FORM_CODE_NAME': '정제',
    'ITEM_IMAGE': image,
    'LINE_FRONT': '',
    'LINE_BACK': '',
  });
}

class _FakeAiClient implements AiVisionClient {
  int singleCalls = 0;
  Completer<void>? gate;

  AiSinglePillResult singleResult = const AiSinglePillResult(
    frontImprint: '75',
    backImprint: '1171',
    shape: '원형',
    color: '분홍',
    form: '정제',
    line: '없음',
    confidence: 0.95,
  );

  @override
  Future<AiSinglePillResult> analyzeSinglePill(
    AiSettings settings,
    Uint8List imageBytes, {
    String mimeType = 'image/jpeg',
    Uint8List? backImageBytes,
    String? backMimeType,
  }) async {
    singleCalls++;
    final g = gate;
    if (g != null) await g.future;
    return singleResult;
  }

  @override
  Future<AiMultiPillResult> analyzeMultiplePills(
    AiSettings settings,
    Uint8List imageBytes, {
    String mimeType = 'image/jpeg',
    Uint8List? backImageBytes,
    String? backMimeType,
  }) async {
    return const AiMultiPillResult(pills: []);
  }

  @override
  Future<AiRxResult> analyzePrescription(
    AiSettings settings,
    Uint8List imageBytes, {
    String mimeType = 'image/jpeg',
  }) async {
    return const AiRxResult(drugNames: []);
  }

  @override
  Future<void> warmUpServer(AiSettings settings) async {}
}

class _FakePicker implements ScanImagePicker {
  ScanImage? cameraImage;
  ScanImage? galleryImage;

  @override
  Future<ScanImage?> captureFromCamera() async => cameraImage;

  @override
  Future<ScanImage?> pickFromGallery() async => galleryImage;
}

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

Future<void> _pumpUntil(WidgetTester tester, bool Function() ready, {int tries = 120}) async {
  for (var i = 0; i < tries; i++) {
    if (ready()) {
      await tester.pump(const Duration(milliseconds: 60));
      return;
    }
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
    await tester.pump(const Duration(milliseconds: 25));
  }
  fail('조건이 시간 안에 충족되지 않았습니다');
}

/// 고정 시간만큼만 pump한다 (CircularProgressIndicator 같은 무한 애니메이션이 있어도 멈추지 않음).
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

Future<void> _pumpApp(
  WidgetTester tester, {
  Size size = const Size(412, 1200),
  Duration splashDuration = Duration.zero,
  RecentPillsStore? recentStore,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(PillScanApp(
    splashDuration: splashDuration,
    recentStore: recentStore ?? RecentPillsStore.memory(),
    themeStore: ThemeStore.memory(),
  ));
  await _waitFor(tester, find.byType(HomeScreen));
  // v2.16 — 스플래시 → 홈 350ms 페이드 전환이 끝날 때까지 기다린다.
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
    final has = data.runes.any(_containsEmojiRune);
    expect(has, isFalse, reason: '$where 화면에 이모지가 남아 있음: "$data"');
  }
}

Color _tabLabelColor(WidgetTester tester, String key) {
  final text = tester.widget<Text>(
    find.descendant(of: find.byKey(Key('tab-$key')), matching: find.byType(Text)),
  );
  return text.style!.color!;
}

void main() {
  setUpAll(() {
    _db = decodePillDbGz(File('assets/pills_db.json.gz').readAsBytesSync());
  });

  // ───────────────────────────── RecentPillsStore 단위 테스트 ─────────────────────────────

  group('v2.14 RecentPillsStore — 최근 본 약 (로컬 JSON · 최대 6건)', () {
    test('최신 순 기록 · 중복 맨 앞 이동 · 최대 6건 · JSON 파일 저장 · 다시 불러오기', () {
      final dir = Directory.systemTemp.createTempSync('pillscan_recent_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}/recent.json');

      final store = RecentPillsStore(file: file);
      expect(store.file, file);
      store.load();
      expect(store.isEmpty, isTrue);
      expect(store.count, 0);

      // 1..8 추가 → 최신 순 6건만 남는다
      for (var i = 1; i <= 8; i++) {
        store.add(_item(i));
      }
      expect(store.count, recentPillsMax);
      expect(store.count, 6);
      expect(store.items.map((e) => e.itemName).toList(), [
        '테스트정8밀리그램',
        '테스트정7밀리그램',
        '테스트정6밀리그램',
        '테스트정5밀리그램',
        '테스트정4밀리그램',
        '테스트정3밀리그램',
      ]);
      expect(file.existsSync(), isTrue, reason: '로컬 JSON 파일에 저장된다');
      final saved = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
      expect((saved['items'] as List).length, 6);

      // 이미 있는 약을 다시 보면 맨 앞으로 이동 · 중복 없음 · 여전히 6건
      store.add(_item(5));
      expect(store.count, 6);
      expect(store.items.first.itemName, '테스트정5밀리그램');
      expect(store.items.where((e) => e.itemName == '테스트정5밀리그램').length, 1);

      // 새 저장소가 파일에서 그대로 복원
      final reopened = RecentPillsStore(file: file);
      reopened.load();
      expect(reopened.count, 6);
      expect(reopened.items.first.itemName, '테스트정5밀리그램');
      expect(reopened.items.first.printFront, 'T5');
      expect(reopened.items.first.drugShape, '원형');
      expect(reopened.items.first.colorClass1, '하양');

      // 한 건 삭제
      reopened.remove(_item(6));
      expect(reopened.count, 5);
      expect(reopened.items.any((e) => e.itemName == '테스트정6밀리그램'), isFalse);

      // 전체 비우기 → 파일도 빈 목록
      reopened.clear();
      expect(reopened.isEmpty, isTrue);
      final afterClear = RecentPillsStore(file: file)..load();
      expect(afterClear.isEmpty, isTrue);
    });

    test('메모리 전용 저장소 · 깨진 파일 안전', () {
      final mem = RecentPillsStore.memory();
      expect(mem.file, isNull);
      mem.add(_item(1));
      mem.add(_item(2));
      expect(mem.count, 2);
      expect(mem.items.first.itemName, '테스트정2밀리그램');
      expect(mem.items.last.itemName, '테스트정1밀리그램');

      final dir = Directory.systemTemp.createTempSync('pillscan_recent_bad_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final broken = File('${dir.path}/broken.json')..writeAsStringSync('{not json');
      final store = RecentPillsStore(file: broken);
      expect(() => store.load(), returnsNormally);
      expect(store.isEmpty, isTrue, reason: '깨진 파일이어도 빈 목록으로 정상 동작');
    });
  });

  // ───────────────────────────── 스플래시 ─────────────────────────────

  testWidgets('v2.14 스플래시 — 지정한 시간(700ms) 동안 로고 + 119 약물스캔 표시 후 HomeScreen 진입', (tester) async {
    tester.view.physicalSize = const Size(412, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(PillScanApp(
      splashDuration: const Duration(milliseconds: 700),
      recentStore: RecentPillsStore.memory(),
      themeStore: ThemeStore.memory(),
    ));
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.byKey(const Key('splash-screen')), findsOneWidget);
    expect(find.byKey(const Key('splash-logo')), findsOneWidget);
    expect(find.byKey(const Key('splash-title')), findsOneWidget);
    expect(find.text('119 약물스캔'), findsOneWidget);
    expect(find.textContaining('v2.30'), findsOneWidget);
    expect(find.byType(HomeScreen), findsNothing, reason: '스플래시 동안에는 홈이 아직 보이지 않는다');

    // 700ms 경과 → 스플래시 종료 (v2.16 — AnimatedSwitcher 350ms 페이드 후 완전히 사라진다)
    await tester.pump(const Duration(milliseconds: 700));
    await _waitFor(tester, find.byType(HomeScreen));
    expect(find.byType(HomeScreen), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const Key('splash-screen')), findsNothing);
    expect(tester.takeException(), isNull);
    _expectNoEmoji(tester, '스플래시 이후 HOME');
  });

  testWidgets('v2.14 스플래시 — splashDuration: Duration.zero 이면 스플래시를 건너뛰고 바로 HOME', (tester) async {
    await _pumpApp(tester);
    expect(find.byType(HomeScreen), findsOneWidget);
    expect(find.byKey(const Key('splash-screen')), findsNothing);
  });

  // ───────────────────────────── A안 UI 리디자인 ─────────────────────────────

  testWidgets('v2.14 A안 — 슬림 상단 바 + 하단 4탭 네비게이션 바 + FAB 비겹침 · PageView 양방향 동기화', (tester) async {
    await _pumpApp(tester, size: const Size(412, 900));
    await _tapVisible(tester, find.byKey(const Key('home-card-single')));
    expect(find.byType(AppShell), findsOneWidget);

    // 상단 바: ㄱㄱㄷ 심볼 + 제목 + 우측 아이콘 2개 (v2.19 — AI 설정 톱니바퀴 숨김)
    expect(find.byKey(const Key('app-logo-symbol')), findsOneWidget);
    expect(find.byKey(const Key('header-logo-secret-tap')), findsOneWidget);
    expect(find.byKey(const Key('app-dark-toggle')), findsOneWidget);
    expect(find.byKey(const Key('ai-settings-button')), findsNothing);
    expect(find.byIcon(Icons.settings_outlined), findsNothing);
    expect(find.byKey(const Key('app-home-button')), findsOneWidget);
    expect(find.text('119 약물스캔'), findsOneWidget);

    // 하단 4탭 네비게이션 바
    final navBar = find.byKey(const Key('bottom-nav-bar'));
    expect(navBar, findsOneWidget);
    for (final k in ['single', 'multi', 'rx', 'appendix']) {
      expect(find.byKey(Key('nav-$k')), findsOneWidget);
      expect(find.byKey(Key('tab-$k')), findsOneWidget);
    }
    final navRect = tester.getRect(navBar);
    expect(navRect.top, greaterThan(900 * 0.7), reason: '탭 바는 화면 아래쪽에 있다');
    for (final k in ['single', 'multi', 'rx', 'appendix']) {
      final tabRect = tester.getRect(find.byKey(Key('tab-$k')));
      expect(tabRect.bottom, lessThanOrEqualTo(navRect.bottom + 1));
      expect(tabRect.top, greaterThanOrEqualTo(navRect.top - 1));
    }

    // PageView가 하단 바 위까지 차지하고, 북마크 FAB는 하단 바와 겹치지 않는다
    final pvRect = tester.getRect(find.byKey(const Key('app-page-view')));
    expect(pvRect.bottom, lessThanOrEqualTo(navRect.top + 1));
    final fabRect = tester.getRect(find.byKey(const Key('bookmark-fab')));
    expect(fabRect.bottom, lessThanOrEqualTo(navRect.top + 1), reason: 'FAB는 하단 바 위로 떠 있다');

    // 기본 선택은 낱알 1정
    expect(_tabLabelColor(tester, 'single'), AppPalette.light.primary);
    expect(_tabLabelColor(tester, 'multi'), AppPalette.light.ink3);

    // 하단 탭을 누르면 해당 화면으로 전환
    await _tapVisible(tester, find.byKey(const Key('tab-multi')));
    expect(find.byKey(const Key('multi-search-field')), findsOneWidget);
    expect(_tabLabelColor(tester, 'multi'), AppPalette.light.primary);
    expect(_tabLabelColor(tester, 'single'), AppPalette.light.ink3);
    await _tapVisible(tester, find.byKey(const Key('tab-rx')));
    expect(find.byKey(const Key('rx-ai-scan-card')), findsOneWidget);
    await _tapVisible(tester, find.byKey(const Key('tab-appendix')));
    expect(find.byKey(const Key('guideline-search-field')), findsOneWidget);
    await _tapVisible(tester, find.byKey(const Key('tab-single')));
    expect(find.byKey(const Key('search-front-field')), findsOneWidget);

    // 좌우 스와이프 ↔ 하단 탭 양방향 동기화 + 입력 유지
    await tester.enterText(find.byKey(const Key('search-front-field')), '75');
    await _settle(tester, 120);
    await tester.dragFrom(
      Offset(pvRect.right - 24, pvRect.top + 40),
      Offset(-(pvRect.width * 0.7), 0),
    );
    await _settle(tester, 500);
    expect(find.byKey(const Key('multi-search-field')), findsOneWidget);
    expect(_tabLabelColor(tester, 'multi'), AppPalette.light.primary);
    expect(_tabLabelColor(tester, 'single'), AppPalette.light.ink3);

    await tester.dragFrom(
      Offset(pvRect.left + 24, pvRect.top + 40),
      Offset(pvRect.width * 0.7, 0),
    );
    await _settle(tester, 500);
    expect(tester.widget<TextField>(find.byKey(const Key('search-front-field'))).controller!.text, '75');
    expect(_tabLabelColor(tester, 'single'), AppPalette.light.primary);
    _expectNoEmoji(tester, 'v2.14 A안 셸');
  });

  testWidgets('v2.14 A안 팔레트 — 라이트 #F2F4F7/#FFFFFF · 다크 #0F172A/#1E293B/#111827 · 무테두리 카드 · 카메라/사진첩 버튼 강약', (tester) async {
    // 정적 토큰 값
    expect(AppPalette.light.canvas, const Color(0xFFF2F4F7));
    expect(AppPalette.light.surface, const Color(0xFFFFFFFF));
    expect(AppPalette.light.inputFill, const Color(0xFFF2F4F7));
    expect(AppPalette.dark.canvas, const Color(0xFF0F172A));
    expect(AppPalette.dark.surface, const Color(0xFF1E293B));
    expect(AppPalette.dark.inputFill, const Color(0xFF111827));

    await _pumpApp(tester);
    await _tapVisible(tester, find.byKey(const Key('home-card-single')));

    // 라이트 무테두리 카드 (면 색 p.surface + 테두리 없음)
    final lightCard = tester.widget<Container>(find.byKey(const Key('search-ai-scan-card')));
    final lightDeco = lightCard.decoration! as BoxDecoration;
    expect(lightDeco.color, const Color(0xFFFFFFFF));
    expect(lightDeco.border, isNull);
    expect(lightDeco.boxShadow, isNotNull, reason: '라이트 모드 무테두리 카드는 은은한 그림자로 띄운다');

    // [카메라 찍기] 1개만 메인 블루 · [사진첩]은 투명 고스트
    final camButton = tester.widget<AiActionButton>(find.byKey(const Key('search-ai-camera')));
    final galButton = tester.widget<AiActionButton>(find.byKey(const Key('search-ai-gallery')));
    expect(camButton.primary, isTrue);
    expect(galButton.primary, isFalse);
    final camMat = tester.widget<Material>(
      find.descendant(of: find.byKey(const Key('search-ai-camera')), matching: find.byType(Material)).first,
    );
    final galMat = tester.widget<Material>(
      find.descendant(of: find.byKey(const Key('search-ai-gallery')), matching: find.byType(Material)).first,
    );
    expect(camMat.color, AppPalette.light.primary);
    expect(galMat.color, Colors.transparent);

    // 다크 모드 전환 → 팔레트/카드 색 확인
    await tester.tap(find.byKey(const Key('app-dark-toggle')));
    await _settle(tester);
    final ctx = tester.element(find.byType(AppShell));
    expect(Theme.of(ctx).brightness, Brightness.dark);
    final dp = AppPalette.of(ctx);
    expect(dp.canvas, const Color(0xFF0F172A));
    expect(dp.surface, const Color(0xFF1E293B));
    expect(dp.inputFill, const Color(0xFF111827));
    final darkCard = tester.widget<Container>(find.byKey(const Key('search-ai-scan-card')));
    final darkDeco = darkCard.decoration! as BoxDecoration;
    expect(darkDeco.color, const Color(0xFF1E293B));
    expect(darkDeco.border, isNull);
    expect(darkDeco.boxShadow, isEmpty, reason: '다크 모드는 면 색으로만 구분한다');
    _expectNoEmoji(tester, 'v2.14 A안 다크');
  });

  testWidgets('v2.14 320×568 라이트·다크 — A안 셸 · 하단 4탭 · 오버플로 없음 · 이모지 0개', (tester) async {
    for (final dark in [false, true]) {
      await _pumpApp(tester, size: const Size(320, 568));
      if (dark) {
        await tester.tap(find.byKey(const Key('home-dark-switch')));
        await _settle(tester);
      }
      await _tapVisible(tester, find.byKey(const Key('home-card-single')));
      expect(tester.takeException(), isNull, reason: '320×568 A안 셸 진입 오버플로 없음 (${dark ? '다크' : '라이트'})');
      expect(find.byKey(const Key('bottom-nav-bar')), findsOneWidget);
      for (final k in ['single', 'multi', 'rx', 'appendix']) {
        await _tapVisible(tester, find.byKey(Key('tab-$k')));
        expect(tester.takeException(), isNull, reason: '320×568 $k 탭 오버플로 없음 (${dark ? '다크' : '라이트'})');
      }
      _expectNoEmoji(tester, '320×568 A안 (${dark ? '다크' : '라이트'})');
      await tester.pumpWidget(const SizedBox.shrink());
      await _settle(tester, 60);
    }
  });

  // ───────────────────────────── AI 단계별 진행 표시 · 확대 ─────────────────────────────

  testWidgets('v2.14 AI 분석 중 단계별 진행 표시 — 사진 전송(0s) -> AI 각인·외형 분석(1.5s) -> 25,551건 DB 대조(3.5s) · 미리보기 탭 확대', (tester) async {
    tester.view.physicalSize = const Size(412, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final dir = Directory.systemTemp.createTempSync('pillscan_v214_ai_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final aiStore = AiSettingsStore(file: File('${dir.path}/ai_settings.json'));
    await aiStore.save(const AiSettings(geminiApiKey: 'TEST_KEY'));
    final client = _FakeAiClient()..gate = Completer<void>();
    final picker = _FakePicker()..cameraImage = ScanImage(bytes: _whitePng16(), mimeType: 'image/png');

    await tester.pumpWidget(
      AiScope(
        store: aiStore,
        client: client,
        picker: picker,
        child: BookmarkScope(
          store: BookmarkStore(backupFile: File('${dir.path}/bm.json')),
          child: RecentPillsScope(
            store: RecentPillsStore.memory(),
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: buildAppTheme(Brightness.light),
              home: AppShell(
                db: _db,
                initialTab: AppTab.singlePill,
                isDark: false,
                onToggleDark: (_) {},
                onGoHome: () {},
              ),
            ),
          ),
        ),
      ),
    );
    await _settle(tester, 500);

    await _tapVisible(tester, find.byKey(const Key('search-ai-camera')));
    expect(client.singleCalls, 1);

    // 0s 단계: 사진 전송 중
    expect(find.byKey(const Key('search-ai-loading')), findsOneWidget);
    expect(find.text('사진 전송 중'), findsOneWidget);
    expect(find.text('1 / 3'), findsOneWidget);
    expect(find.byKey(const Key('search-ai-stage')), findsOneWidget);
    expect(find.text('AI가 각인을 읽는 중…'), findsOneWidget, reason: '기존 진행 문구도 유지');

    // 1.5s 경과 → AI 각인·외형 분석 중
    await tester.pump(const Duration(milliseconds: 1200));
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.widget<Text>(find.byKey(const Key('search-ai-stage'))).data, 'AI 각인·외형 분석 중');
    expect(find.text('2 / 3'), findsOneWidget);

    // 3.5s 경과 → 25,551건 DB 대조 중
    await tester.pump(const Duration(milliseconds: 2000));
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.widget<Text>(find.byKey(const Key('search-ai-stage'))).data, '25,551건 DB 대조 중');
    expect(find.text('3 / 3'), findsOneWidget);

    // 미리보기 썸네일을 탭하면 InteractiveViewer 확대 뷰어가 열린다
    await tester.ensureVisible(find.byKey(const Key('search-ai-preview-zoom')));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.byKey(const Key('search-ai-preview-zoom')));
    await _settle(tester, 300);
    expect(find.byType(PillImageZoomDialog), findsOneWidget);
    final viewer = tester.widget<InteractiveViewer>(find.byKey(const Key('pill-image-zoom-viewer')));
    expect(viewer.scaleEnabled, isTrue);
    expect(viewer.panEnabled, isTrue);
    expect(viewer.minScale, 1.0);
    expect(viewer.maxScale, 5.0);
    expect(find.byKey(const Key('zoom-image')), findsOneWidget);
    expect(find.text('두 손가락으로 확대 · 드래그 이동 · 더블탭 초기화'), findsOneWidget);
    await tester.tap(find.byKey(const Key('zoom-close-button')));
    await _settle(tester, 300);
    expect(find.byType(PillImageZoomDialog), findsNothing);

    // 분석 완료 → 단계 표시 사라지고 결과 표시
    client.gate!.complete();
    await _pumpUntil(tester, () => find.byKey(const Key('search-ai-result')).evaluate().isNotEmpty);
    expect(find.byKey(const Key('search-ai-loading')), findsNothing);
    expect(tester.widget<TextField>(find.byKey(const Key('search-front-field'))).controller!.text, '75');
    expect(tester.takeException(), isNull);
  });

  testWidgets('v2.14 약 사진 확대 뷰어 — 상세 시트 낱알 사진 탭 → InteractiveViewer 핀치 줌 · 더블탭 · 닫기', (tester) async {
    tester.view.physicalSize = const Size(412, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final item = _item(1, image: 'https://example.invalid/pill.png');
    await tester.pumpWidget(
      BookmarkScope(
        store: BookmarkStore(backupFile: File('${Directory.systemTemp.path}/pillscan_unused_zoom_bm.json')),
        child: RecentPillsScope(
          store: RecentPillsStore.memory(),
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: buildAppTheme(Brightness.light),
            home: Scaffold(body: PillDetailSheet(item: item, rules: const [])),
          ),
        ),
      ),
    );
    await _settle(tester, 400);
    final zoomTrigger = find.byKey(const Key('detail-image-zoom'));
    expect(zoomTrigger, findsOneWidget);
    await tester.ensureVisible(zoomTrigger);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(zoomTrigger);
    await _settle(tester, 400);

    expect(find.byType(PillImageZoomDialog), findsOneWidget);
    expect(find.byKey(const Key('pill-image-zoom-viewer')), findsOneWidget);
    expect(find.byType(InteractiveViewer), findsOneWidget);
    expect(find.byKey(const Key('zoom-image')), findsOneWidget);
    expect(find.text('테스트정1밀리그램'), findsWidgets);

    // 두 손가락 확대 제스처에서 예외 없이 동작한다
    final center = tester.getCenter(find.byKey(const Key('pill-image-zoom-viewer')));
    final g1 = await tester.startGesture(center - const Offset(24, 0));
    final g2 = await tester.startGesture(center + const Offset(24, 0));
    await g1.moveBy(const Offset(-48, 0));
    await g2.moveBy(const Offset(48, 0));
    await tester.pump(const Duration(milliseconds: 120));
    await g1.up();
    await g2.up();
    await tester.pump(const Duration(milliseconds: 120));
    expect(tester.takeException(), isNull);

    await tester.tap(find.byKey(const Key('zoom-close-button')));
    await _settle(tester, 300);
    expect(find.byType(PillImageZoomDialog), findsNothing);
    expect(find.byType(PillDetailSheet), findsOneWidget);
  });

  // ───────────────────────────── 최근 본 약 ─────────────────────────────

  testWidgets('v2.14 최근 본 약 — 상세 시트를 열면 기록 · 낱알 1정 가로 칩 표시 · 탭하면 바로 상세 시트', (tester) async {
    final recent = RecentPillsStore.memory();
    await _pumpApp(tester, size: const Size(412, 1500), recentStore: recent);
    await _tapVisible(tester, find.byKey(const Key('home-card-single')));

    // 처음에는 최근 본 약 섹션이 없다
    expect(find.byKey(const Key('recent-pills-section')), findsNothing);
    expect(find.text('최근 본 약'), findsNothing);

    // 약품명 검색 → 결과 카드 → 상세 시트 열기
    await _tapVisible(tester, find.byKey(const Key('search-mode-name')));
    await tester.enterText(find.byKey(const Key('search-name-field')), '타이레놀');
    await _settle(tester);
    expect(find.byKey(const Key('name-result-0')), findsOneWidget);
    await _tapVisible(tester, find.byKey(const Key('name-result-0')));
    await _settle(tester, 500);
    expect(find.byType(PillDetailSheet), findsOneWidget);
    expect(recent.count, 1, reason: '상세 시트를 열면 최근 본 약에 기록된다');
    expect(recent.items.first.itemName, contains('타이레놀'));

    // 상세 시트 닫기 → 약품명 검색 상단에 최근 본 약 섹션
    await tester.tap(find.text('닫기'));
    await _settle(tester, 500);
    expect(find.byType(PillDetailSheet), findsNothing);
    expect(find.byKey(const Key('recent-pills-section')), findsOneWidget);
    expect(find.text('최근 본 약'), findsOneWidget);
    expect(find.byKey(const Key('recent-pill-0')), findsOneWidget);
    expect(
      find.descendant(of: find.byKey(const Key('recent-pill-0')), matching: find.textContaining('타이레놀')),
      findsOneWidget,
    );
    expect(
      tester.getRect(find.byKey(const Key('recent-pills-section'))).top,
      lessThan(tester.getRect(find.byKey(const Key('search-name-field'))).top),
      reason: '약품명 검색에서는 입력창 위(상단)에 배치',
    );

    // 각인·외형 검색으로 전환 → AI 스캔 카드 아래 · 각인 입력 카드 위에 배치
    await _tapVisible(tester, find.byKey(const Key('search-mode-imprint')));
    expect(find.byKey(const Key('recent-pills-section')), findsOneWidget);
    expect(
      tester.getRect(find.byKey(const Key('recent-pills-section'))).top,
      greaterThanOrEqualTo(tester.getRect(find.byKey(const Key('search-ai-scan-card'))).bottom),
      reason: '최근 본 약은 AI 스캔 카드 아래에 있다',
    );
    expect(
      tester.getRect(find.byKey(const Key('recent-pills-section'))).bottom,
      lessThanOrEqualTo(tester.getRect(find.byKey(const Key('search-front-field'))).top),
      reason: '최근 본 약은 각인 입력창 위에 있다',
    );

    // 최근 본 약 칩을 탭하면 바로 상세 시트가 열린다
    final chip = find.byKey(const Key('recent-pill-0'));
    await tester.ensureVisible(chip);
    await tester.pump(const Duration(milliseconds: 120));
    await tester.tap(chip);
    await _settle(tester, 500);
    expect(find.byType(PillDetailSheet), findsOneWidget);
    await tester.tap(find.text('닫기'));
    await _settle(tester, 450);
    expect(find.byType(PillDetailSheet), findsNothing);
    expect(tester.takeException(), isNull);
    _expectNoEmoji(tester, '최근 본 약');
  });
}
