// 119 약물스캔 — v2.10 출동 세션 약물 북마크 · 위험도별 실제 모터 진동 · 직전 세션 복구 배너 테스트
//  · BookmarkStore 단위: 추가/해제/삭제/전체 비우기 · 중복 방지(itemSeq 우선) · 백업 파일 · 복구 제안
//  · 카드 별 버튼: 상세 시트로 넘어가지 않고 토글, FAB 배지 실시간 갱신 · 탭 간 동기화
//  · 상세 시트 별 버튼 · 북마크 시트(목록/상세 이동/개별 해제/전체 비우기/빈 상태)
//  · 앱 새로 구동 시 활성 0건 + 직전 세션 복구 배너(불러오기 / 삭제)
//  · 고위험(danger) 약 상세 시트 진동(v8: vibration 패키지 — MethodChannel('vibration') 모킹으로 hasVibrator → vibrate(pattern [0,180,90,220]) 검증)
//  · v2.10: danger는 패턴 2회 · danger 없이 warning(주의)만 있으면 Vibration.vibrate(duration: 140) 1회 ·
//    info(참고)만 있거나 규칙이 없으면 미호출 · hasVibrator false 미호출 · 채널 예외에도 안전
//  · 320×568 오버플로 없음 · 이모지 0개(화면 + lib/test 소스 스캔)

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/core/app_theme.dart';
import '../lib/core/bookmark_store.dart';
import '../lib/core/guidelines_data.dart';
import '../lib/core/pill_engine.dart';
import '../lib/core/recent_pills_store.dart';
import '../lib/core/theme_store.dart';
import '../lib/main.dart';
import '../lib/screens/app_shell.dart';
import '../lib/screens/home_screen.dart';
import '../lib/screens/pill_detail_sheet.dart';
import '../lib/widgets/bookmark_button.dart';
import '../lib/widgets/bookmark_sheet.dart';
import '../lib/widgets/common.dart';

PillItem _item({
  String name = '타이레놀정500밀리그램',
  String front = 'TYL',
  String back = '',
  String seq = '',
  String className = '해열진통제',
}) {
  return PillItem.fromJson({
    'ITEM_SEQ': seq,
    'ITEM_NAME': name,
    'PRINT_FRONT': front,
    'PRINT_BACK': back,
    'COLOR_CLASS1': '하양',
    'COLOR_CLASS2': '',
    'CLASS_NAME': className,
    'DRUG_SHAPE': '원형',
    'CHART': '흰색 원형 정제',
    'FORM_CODE_NAME': '정제',
    'ITEM_IMAGE': '',
    'LINE_FRONT': '',
    'LINE_BACK': '',
  });
}

File _defaultBackupFile() =>
    File('${Directory.systemTemp.path}${Platform.pathSeparator}$bookmarkBackupFileName');

void _deleteIfExists(File f) {
  try {
    if (f.existsSync()) f.deleteSync();
  } catch (_) {}
}

void _writeDefaultBackup(List<Map<String, String>> items) {
  final f = _defaultBackupFile();
  f.writeAsStringSync(jsonEncode({'version': 1, 'items': items}), flush: true);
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
  expect(find.byType(HomeScreen), findsOneWidget);
}

Future<void> _tapVisible(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pump(const Duration(milliseconds: 120));
  await tester.tap(finder);
  await _settle(tester);
}

Finder _starIn(Key cardKey) =>
    find.descendant(of: find.byKey(cardKey), matching: find.byType(BookmarkButton));

Finder _filledStar(Finder starButton) =>
    find.descendant(of: starButton, matching: find.byIcon(Icons.star_rounded));

Finder _outlineStar(Finder starButton) =>
    find.descendant(of: starButton, matching: find.byIcon(Icons.star_outline_rounded));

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

/// 낱알 1정 탭에서 각인 '75' 검색 (후보 다수 → 카드 여러 장)
Future<void> _searchImprint75(WidgetTester tester) async {
  await _tapVisible(tester, find.byKey(const Key('home-card-single')));
  expect(find.byType(AppShell), findsOneWidget);
  await tester.enterText(find.byKey(const Key('search-front-field')), '75');
  // 입력 직후 포커스된 TextField가 커서를 보이려고 스크롤을 되돌리는 프레임을 먼저 흘려보낸다.
  await _settle(tester, 300);
  await _tapVisible(tester, find.byKey(const Key('search-submit')));
  // 320×568처럼 작은 화면에서는 결과 카드가 접힌 아래쪽이라 ListView가 아직 만들지 않았을 수 있다.
  var scrolls = 0;
  while (find.byKey(const Key('imprint-result-0')).evaluate().isEmpty && scrolls < 14) {
    await tester.dragFrom(const Offset(160, 380), const Offset(0, -260));
    await _settle(tester, 250);
    scrolls++;
  }
  expect(find.byKey(const Key('imprint-result-0')), findsOneWidget);
  expect(find.byKey(const Key('imprint-result-1')), findsOneWidget);
}

void main() {
  setUp(() => _deleteIfExists(_defaultBackupFile()));
  tearDown(() => _deleteIfExists(_defaultBackupFile()));

  group('BookmarkStore 단위 테스트', () {
    test('추가 · 해제 · 삭제 · 전체 비우기 · 알림', () {
      final dir = Directory.systemTemp.createTempSync('pillscan_bm_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final store = BookmarkStore(backupFile: File('${dir.path}/last.json'));
      var notified = 0;
      store.addListener(() => notified++);

      final a = _item(name: '타이레놀정500밀리그램', front: 'TYL');
      final b = _item(name: '플라빅스정75밀리그램', front: '75', back: '없음');

      expect(store.isEmpty, isTrue);
      expect(store.count, 0);
      expect(store.items, isEmpty);
      expect(store.isBookmarked(a), isFalse);

      expect(store.toggle(a), isTrue, reason: '처음 누르면 북마크 추가');
      expect(store.count, 1);
      expect(store.isBookmarked(a), isTrue);
      expect(store.items.single.itemName, a.itemName);
      expect(notified, 1);

      expect(store.toggle(a), isFalse, reason: '다시 누르면 북마크 해제');
      expect(store.count, 0);
      expect(notified, 2);

      expect(store.toggle(a), isTrue);
      expect(store.toggle(b), isTrue);
      expect(store.count, 2);
      expect(store.items.map((e) => e.itemName).toList(), [a.itemName, b.itemName],
          reason: '추가한 순서를 유지한다');
      expect(() => store.items.add(a), throwsUnsupportedError, reason: 'items는 수정 불가 뷰');

      store.remove(b);
      expect(store.count, 1);
      expect(store.isBookmarked(b), isFalse);
      store.remove(b);
      expect(store.count, 1, reason: '없는 약을 지워도 변화 없음');

      final before = notified;
      store.clear();
      expect(store.count, 0);
      expect(store.isEmpty, isTrue);
      expect(notified, before + 1);
      store.clear();
      expect(notified, before + 1, reason: '이미 비었으면 알리지 않는다');
    });

    test('중복 방지 — 같은 약품명 + 앞·뒤 각인은 하나로 묶는다', () {
      final store = BookmarkStore(backupFile: File('${Directory.systemTemp.path}/unused_bm_test.json'));
      final a1 = _item(name: '이무테라정', front: 'CLP014', back: '');
      final a2 = _item(name: '이무테라정', front: 'CLP014', back: '');

      expect(pillBookmarkKey(a1), 'sig:이무테라정|CLP014|');
      expect(pillBookmarkKey(a1), pillBookmarkKey(a2));

      expect(store.toggle(a1), isTrue);
      expect(store.isBookmarked(a2), isTrue, reason: '다른 인스턴스라도 같은 약이면 북마크 상태');
      expect(store.count, 1);
      expect(store.toggle(a2), isFalse, reason: '같은 약을 다시 누르면 해제');
      expect(store.count, 0);
      expect(store.backupFile!.existsSync(), isFalse);
    });

    test('itemSeq가 있으면 itemSeq를 우선해 중복 판정한다', () {
      final store = BookmarkStore(backupFile: File('${Directory.systemTemp.path}/unused_bm_test2.json'));
      final x = _item(seq: '200101234', name: '약A', front: 'A');
      final sameSeq = _item(seq: '200101234', name: '약A(다른표기)', front: 'B');
      final otherSeq = _item(seq: '200109999', name: '약A', front: 'A');

      expect(pillBookmarkKey(x), 'seq:200101234');
      expect(store.toggle(x), isTrue);
      expect(store.isBookmarked(sameSeq), isTrue, reason: 'itemSeq가 같으면 같은 약');
      expect(store.isBookmarked(otherSeq), isFalse, reason: 'itemSeq가 다르면 다른 약');
      expect(store.toggle(otherSeq), isTrue);
      expect(store.count, 2);
      store.clear();
    });

    test('백업 파일 — 활성 북마크가 바뀔 때마다 갱신 · 비면 파일 삭제 · 전체 비우기는 파일도 삭제', () {
      final dir = Directory.systemTemp.createTempSync('pillscan_bm_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}/last.json');
      final store = BookmarkStore(backupFile: file);
      final a = _item(name: '타이레놀정500밀리그램', front: 'TYL', back: '500');
      final b = _item(name: '플라빅스정75밀리그램', front: '75', back: '1171');

      expect(file.existsSync(), isFalse, reason: '처음에는 백업 파일이 없다');
      store.toggle(a);
      expect(file.existsSync(), isTrue, reason: '북마크를 추가하면 백업 파일이 생긴다');
      var saved = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
      var items = saved['items'] as List;
      expect(items.length, 1);
      expect((items.first as Map)['itemName'], a.itemName);
      expect((items.first as Map)['printFront'], 'TYL');
      expect((items.first as Map)['printBack'], '500');

      // 추가할 때마다 최신 활성 목록으로 덮어쓴다
      store.toggle(b);
      saved = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
      items = saved['items'] as List;
      expect(items.length, 2);

      // 하나 해제 → 1건으로 갱신
      store.toggle(b);
      saved = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
      expect((saved['items'] as List).length, 1);

      // 마지막 하나를 해제해 0건이 되면 파일도 지운다
      store.toggle(a);
      expect(store.count, 0);
      expect(file.existsSync(), isFalse);

      // 다시 추가 후 전체 비우기 → 활성 + 백업 파일 모두 삭제
      store.toggle(a);
      expect(file.existsSync(), isTrue);
      store.clear();
      expect(store.count, 0);
      expect(file.existsSync(), isFalse, reason: '전체 비우기는 백업 파일도 지운다');
    });

    test('복구 제안 — 새 저장소는 활성 0건으로 시작하고, loadRecovery가 직전 세션 약을 제안한다', () {
      final dir = Directory.systemTemp.createTempSync('pillscan_bm_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}/last.json');
      final a = _item(name: '타이레놀정500밀리그램', front: 'TYL', back: '500');
      final b = _item(name: '플라빅스정75밀리그램', front: '75', back: '1171');
      final db = [a, b, _item(name: '다른약정', front: 'ZZ', back: '')];

      final prev = BookmarkStore(backupFile: file);
      prev.toggle(a);
      prev.toggle(b);

      // 앱 재구동: 활성 북마크는 빈 상태, 복구 후보만 올라온다
      final next = BookmarkStore(backupFile: file);
      expect(next.count, 0, reason: '새 출동에는 이전 환자 약이 섞이지 않는다');
      expect(next.hasRecovery, isFalse);
      next.loadRecovery(db);
      expect(next.count, 0, reason: '불러오기 전까지는 활성 북마크가 비어 있다');
      expect(next.recoverableCount, 2);
      expect(next.recoverableItems.map((e) => e.itemName).toList(), [a.itemName, b.itemName]);
      expect(next.isBookmarked(a), isFalse);

      // 불러오기 → 활성 북마크로 복원, 복구 배너 제거
      next.restoreRecovery();
      expect(next.count, 2);
      expect(next.hasRecovery, isFalse);
      expect(next.isBookmarked(a), isTrue);
      expect(file.existsSync(), isTrue, reason: '복원한 목록이 다음 구동의 백업이 된다');
      expect(jsonDecode(file.readAsStringSync())['items'].length, 2);

      // 삭제 → 활성은 그대로, 백업 파일과 복구 후보만 버린다
      final next2 = BookmarkStore(backupFile: file);
      next2.loadRecovery(db);
      expect(next2.recoverableCount, 2);
      next2.dismissRecovery();
      expect(next2.recoverableCount, 0);
      expect(next2.count, 0);
      expect(file.existsSync(), isFalse, reason: '삭제하면 백업 파일도 버린다');

      // 다시 구동해도 복구 배너가 뜨지 않는다
      final next3 = BookmarkStore(backupFile: file);
      next3.loadRecovery(db);
      expect(next3.hasRecovery, isFalse);
    });

    test('복구 제안 — 활성 북마크를 새로 바꾸면 직전 세션 제안은 사라지고 · itemSeq 우선 · 깨진 파일 안전', () {
      final dir = Directory.systemTemp.createTempSync('pillscan_bm_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}/last.json');
      final a = _item(name: '타이레놀정500밀리그램', front: 'TYL', back: '500');
      final b = _item(name: '플라빅스정75밀리그램', front: '75', back: '1171');
      final seqItem = _item(seq: '200101234', name: '약A', front: 'A', back: '');
      final db = [a, b, seqItem];

      final prev = BookmarkStore(backupFile: file);
      prev.toggle(a);
      prev.toggle(b);

      final store = BookmarkStore(backupFile: file);
      store.loadRecovery(db);
      expect(store.recoverableCount, 2);
      // 새 출동에서 새 약을 북마크하면 백업이 새 목록으로 덮어써지고 복구 제안은 끝난다
      store.toggle(seqItem);
      expect(store.hasRecovery, isFalse);
      expect(store.count, 1);
      final saved = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
      final items = saved['items'] as List;
      expect(items.length, 1);
      expect((items.first as Map)['itemSeq'], '200101234');

      // itemSeq로 복구
      final next = BookmarkStore(backupFile: file);
      next.loadRecovery(db);
      expect(next.recoverableCount, 1);
      expect(next.recoverableItems.single.itemSeq, '200101234');
      expect(next.recoverableItems.single.itemName, '약A');
      // loadRecovery는 한 번만 — 이후 다시 불러도 중복되지 않는다
      next.loadRecovery(db);
      expect(next.recoverableCount, 1);

      // 깨진 파일은 조용히 무시
      file.writeAsStringSync('{not-json');
      final broken = BookmarkStore(backupFile: file);
      expect(() => broken.loadRecovery(db), returnsNormally);
      expect(broken.hasRecovery, isFalse);
      expect(broken.count, 0);
    });

    test('v2.13 startNewDispatch — 신규 출동을 골라도 활성은 빈 상태 유지 · 복구 제안과 백업 파일은 그대로', () {
      final dir = Directory.systemTemp.createTempSync('pillscan_bm_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}/last.json');
      final a = _item(name: '타이레놀정500밀리그램', front: 'TYL', back: '500');
      final prev = BookmarkStore(backupFile: file);
      prev.toggle(a);

      final next = BookmarkStore(backupFile: file);
      next.loadRecovery([a]);
      expect(next.hasRecovery, isTrue);
      var notified = 0;
      next.addListener(() => notified++);
      next.startNewDispatch();
      expect(next.count, 0, reason: '신규 출동은 빈 북마크로 시작');
      expect(next.isEmpty, isTrue);
      expect(next.hasRecovery, isTrue, reason: '복구 배너(불러오기/삭제)는 그대로 남는다');
      expect(next.recoverableCount, 1);
      expect(file.existsSync(), isTrue, reason: '실수로 신규 출동을 눌러도 백업은 유지');
      // 언제든 복구 가능
      next.restoreRecovery();
      expect(next.count, 1);
      expect(next.hasRecovery, isFalse);
      expect(notified, greaterThanOrEqualTo(2));
    });
  });

  testWidgets('카드 별 버튼 — 상세 시트로 넘어가지 않고 토글 · FAB 배지 실시간 갱신', (tester) async {
    await _pumpHome(tester);
    await _searchImprint75(tester);

    // 처음에는 0건 → 배지 숨김, FAB(별 버튼)은 우측 아래에 떠 있다
    expect(find.byType(BookmarkFab), findsOneWidget);
    expect(find.byKey(const Key('bookmark-fab')), findsOneWidget);
    expect(find.byKey(const Key('bookmark-fab-badge')), findsNothing);

    final star0 = _starIn(const Key('imprint-result-0'));
    final star1 = _starIn(const Key('imprint-result-1'));
    expect(star0, findsOneWidget);
    expect(_outlineStar(star0), findsOneWidget);
    expect(_filledStar(star0), findsNothing);

    // 카드 별 토글 → 상세 시트는 열리지 않고 북마크만 추가된다
    await _tapVisible(tester, star0);
    expect(find.byType(PillDetailSheet), findsNothing, reason: '별 버튼 탭은 카드 탭(상세 시트)과 분리된다');
    expect(_filledStar(star0), findsOneWidget);
    expect(find.byKey(const Key('bookmark-fab-badge')), findsOneWidget);
    expect(find.byKey(const Key('bookmark-fab-count')), findsOneWidget);
    expect(tester.widget<Text>(find.byKey(const Key('bookmark-fab-count'))).data, '1');

    // 두 번째 카드도 북마크 → 배지 2
    await _tapVisible(tester, star1);
    expect(tester.widget<Text>(find.byKey(const Key('bookmark-fab-count'))).data, '2');
    expect(_filledStar(star1), findsOneWidget);
    expect(find.byType(PillDetailSheet), findsNothing);

    // 다시 누르면 해제 → 배지 1
    await _tapVisible(tester, star1);
    expect(_outlineStar(star1), findsOneWidget);
    expect(tester.widget<Text>(find.byKey(const Key('bookmark-fab-count'))).data, '1');

    // 다른 탭으로 이동해도 FAB 배지가 그대로 유지된다
    await tester.tap(find.byKey(const Key('tab-multi')));
    await _settle(tester);
    expect(find.byKey(const Key('bookmark-fab-badge')), findsOneWidget);
    expect(tester.widget<Text>(find.byKey(const Key('bookmark-fab-count'))).data, '1');
    await tester.tap(find.byKey(const Key('tab-appendix')));
    await _settle(tester);
    expect(tester.widget<Text>(find.byKey(const Key('bookmark-fab-count'))).data, '1');
  });

  testWidgets('상세 시트 별 버튼 — 상세에서 북마크/해제 · 목록 카드와 FAB에 즉시 반영', (tester) async {
    await _pumpHome(tester);
    await _tapVisible(tester, find.byKey(const Key('home-card-single')));

    // 약품명 검색 '비아그라'
    await _tapVisible(tester, find.byKey(const Key('search-mode-name')));
    await tester.enterText(find.byKey(const Key('search-name-field')), '비아그라');
    await _settle(tester);
    expect(find.byKey(const Key('name-result-0')), findsOneWidget);

    // 상세 시트 열기
    await _tapVisible(tester, find.byKey(const Key('name-result-0')));
    await _settle(tester, 550);
    expect(find.byType(PillDetailSheet), findsOneWidget);

    final detailStar = find.byKey(const Key('detail-bookmark-button'));
    expect(detailStar, findsOneWidget);
    expect(_outlineStar(detailStar), findsOneWidget);

    // 상세 시트에서 북마크 → 시트는 그대로, 별이 골드로 채워지고 배지 1
    await _tapVisible(tester, detailStar);
    expect(find.byType(PillDetailSheet), findsOneWidget);
    expect(_filledStar(detailStar), findsOneWidget);
    expect(tester.widget<Text>(find.byKey(const Key('bookmark-fab-count'))).data, '1');

    // 상세 시트 닫기 → 뒤의 목록 카드 별도 이미 채워져 있다
    await tester.tap(find.text('닫기'));
    await _settle(tester, 550);
    expect(find.byType(PillDetailSheet), findsNothing);
    expect(_filledStar(_starIn(const Key('name-result-0'))), findsOneWidget);

    // 상세 시트에서 다시 해제 → 배지 숨김
    await _tapVisible(tester, find.byKey(const Key('name-result-0')));
    await _settle(tester, 550);
    await _tapVisible(tester, find.byKey(const Key('detail-bookmark-button')));
    expect(_outlineStar(find.byKey(const Key('detail-bookmark-button'))), findsOneWidget);
    expect(find.byKey(const Key('bookmark-fab-badge')), findsNothing);
    await tester.tap(find.text('닫기'));
    await _settle(tester, 550);
    expect(_outlineStar(_starIn(const Key('name-result-0'))), findsOneWidget);
  });

  testWidgets('탭 간 실시간 동기화 — 낱알 1정에서 북마크 → 다중 스캔 같은 약 카드에 반영 · 다중에서 해제', (tester) async {
    await _pumpHome(tester);
    await _tapVisible(tester, find.byKey(const Key('home-card-single')));
    await _tapVisible(tester, find.byKey(const Key('search-mode-name')));
    await tester.enterText(find.byKey(const Key('search-name-field')), '타이레놀');
    await _settle(tester);
    final name0 = _starIn(const Key('name-result-0'));
    expect(_outlineStar(name0), findsOneWidget);
    await _tapVisible(tester, name0);
    expect(_filledStar(name0), findsOneWidget);
    expect(tester.widget<Text>(find.byKey(const Key('bookmark-fab-count'))).data, '1');

    // 다중 스캔 탭에서 같은 약 검색
    await tester.tap(find.byKey(const Key('tab-multi')));
    await _settle(tester);
    await tester.enterText(find.byKey(const Key('multi-search-field')), '타이레놀');
    await _settle(tester);
    final multi0 = _starIn(const Key('multi-result-0'));
    expect(multi0, findsOneWidget);
    expect(_filledStar(multi0), findsOneWidget, reason: '다른 탭 카드도 북마크 상태를 실시간으로 공유한다');

    // 다중 스캔 카드에서 해제 → 1정 탭 카드도 해제 상태
    await _tapVisible(tester, multi0);
    expect(_outlineStar(multi0), findsOneWidget);
    expect(find.byKey(const Key('bookmark-fab-badge')), findsNothing);

    await tester.tap(find.byKey(const Key('tab-single')));
    await _settle(tester);
    expect(_outlineStar(_starIn(const Key('name-result-0'))), findsOneWidget);
  });

  testWidgets('북마크 시트 — 목록 · 카드 탭 상세 · 개별 해제 · 전체 비우기 · 빈 상태', (tester) async {
    await _pumpHome(tester);
    await _searchImprint75(tester);

    // 두 개 북마크
    await _tapVisible(tester, _starIn(const Key('imprint-result-0')));
    await _tapVisible(tester, _starIn(const Key('imprint-result-1')));
    expect(tester.widget<Text>(find.byKey(const Key('bookmark-fab-count'))).data, '2');

    // FAB → 북마크 시트
    await _tapVisible(tester, find.byKey(const Key('bookmark-fab')));
    await _settle(tester, 550);
    expect(find.byType(BookmarkSheet), findsOneWidget);
    expect(find.text('북마크한 약물 (2건)'), findsOneWidget);
    expect(find.text('앱을 새로 시작하면 자동으로 초기화됩니다'), findsOneWidget);
    expect(find.byKey(const Key('bookmark-clear-all')), findsOneWidget);
    expect(find.text('전체 비우기'), findsOneWidget);
    expect(find.byKey(const Key('bookmark-result-0')), findsOneWidget);
    expect(find.byKey(const Key('bookmark-result-1')), findsOneWidget);
    expect(
      find.descendant(of: find.byKey(const Key('bookmark-result-0')), matching: find.byType(PillThumb)),
      findsOneWidget,
    );
    expect(_filledStar(_starIn(const Key('bookmark-result-0'))), findsOneWidget);
    _expectNoEmoji(tester, '북마크 시트');

    // 시트 안의 카드 탭 → 상세 시트가 위에 열린다
    final sheetCard = find.byKey(const Key('bookmark-result-0'));
    await tester.ensureVisible(sheetCard);
    await tester.pump(const Duration(milliseconds: 120));
    await tester.tapAt(tester.getCenter(sheetCard) + const Offset(0, 20));
    await _settle(tester, 550);
    expect(find.byType(PillDetailSheet), findsOneWidget);
    expect(find.byKey(const Key('detail-bookmark-button')), findsOneWidget);
    expect(find.text('약품 정보 복사'), findsOneWidget);
    await tester.tap(find.text('닫기'));
    await _settle(tester, 550);
    expect(find.byType(PillDetailSheet), findsNothing);
    expect(find.byType(BookmarkSheet), findsOneWidget, reason: '상세를 닫으면 북마크 시트로 돌아온다');
    expect(find.text('북마크한 약물 (2건)'), findsOneWidget);

    // 시트 안 카드의 별로 하나 해제 → 제목·목록·FAB 배지가 즉시 갱신
    await _tapVisible(tester, _starIn(const Key('bookmark-result-0')));
    expect(find.text('북마크한 약물 (1건)'), findsOneWidget);
    expect(find.byKey(const Key('bookmark-result-1')), findsNothing);
    expect(find.byKey(const Key('bookmark-result-0')), findsOneWidget);
    expect(tester.widget<Text>(find.byKey(const Key('bookmark-fab-count'))).data, '1');

    // 전체 비우기 → 빈 상태 + 백업 파일도 삭제
    await _tapVisible(tester, find.byKey(const Key('bookmark-clear-all')));
    expect(find.text('북마크한 약물 (0건)'), findsOneWidget);
    expect(find.byKey(const Key('bookmark-clear-all')), findsNothing);
    expect(find.byKey(const Key('bookmark-empty-state')), findsOneWidget);
    expect(find.text('북마크한 약물이 없습니다'), findsOneWidget);
    expect(
      find.descendant(of: find.byType(BookmarkSheet), matching: find.byType(PillResultCard)),
      findsNothing,
      reason: '시트 안에는 북마크 카드가 남아 있지 않다 (뒤 검색 화면 카드는 그대로)',
    );
    expect(find.byKey(const Key('bookmark-fab-badge')), findsNothing);
    expect(_defaultBackupFile().existsSync(), isFalse, reason: '전체 비우기는 백업 파일도 지운다');
    expect(find.byKey(const Key('bookmark-recovery-banner-sheet')), findsNothing);

    // 시트 닫기(배리어 탭) → 다시 FAB로 열면 0건 빈 상태
    await tester.tapAt(const Offset(8, 8));
    await _settle(tester, 550);
    expect(find.byType(BookmarkSheet), findsNothing);
    await _tapVisible(tester, find.byKey(const Key('bookmark-fab')));
    await _settle(tester, 550);
    expect(find.text('북마크한 약물 (0건)'), findsOneWidget);
    expect(find.byKey(const Key('bookmark-empty-state')), findsOneWidget);
    expect(find.byKey(const Key('bookmark-clear-all')), findsNothing);
  });

  testWidgets('앱 새로 구동 시 — 활성 북마크는 0건으로 초기화, 직전 세션은 복구 배너로 제안', (tester) async {
    await _pumpHome(tester);
    await _searchImprint75(tester);
    await _tapVisible(tester, _starIn(const Key('imprint-result-0')));
    expect(tester.widget<Text>(find.byKey(const Key('bookmark-fab-count'))).data, '1');
    expect(_defaultBackupFile().existsSync(), isTrue, reason: '세션 중 북마크는 백업 파일에 기록된다');

    // 앱 완전 종료 후 재구동과 같은 상황: 새 위젯 트리로 PillScanApp을 다시 시작
    await tester.pumpWidget(const SizedBox.shrink());
    await _settle(tester, 120);
    await _pumpHome(tester);
    await _settle(tester);

    // v2.13 — 직전 출동 북마크가 있으면 최초 구동 선택창(기존 출동 / 신규 출동)이 먼저 뜬다
    expect(find.byKey(const Key('launch-bookmark-dialog')), findsOneWidget);
    expect(find.text('이전 출동 메모가 있습니다'), findsOneWidget);
    expect(find.textContaining('직전 출동 약물 1건이 남아 있습니다.'), findsOneWidget);
    // [신규 출동]을 고르면 이전처럼 빈 북마크 + 복구 배너로 제안한다
    await _tapVisible(tester, find.byKey(const Key('launch-new-dispatch')));
    expect(find.byKey(const Key('launch-bookmark-dialog')), findsNothing);

    await _tapVisible(tester, find.byKey(const Key('home-card-single')));
    expect(find.byType(AppShell), findsOneWidget);
    // 활성 북마크는 비어 있어 새 출동에 이전 환자 약이 섞이지 않는다
    expect(find.byKey(const Key('bookmark-fab-badge')), findsNothing, reason: '새로 구동하면 활성 0건으로 초기화');
    // 대신 직전 세션 복구 배너가 조용히 제안한다
    expect(find.byKey(const Key('bookmark-recovery-banner-shell')), findsOneWidget);
    expect(find.text('이전 출동 북마크 1건이 있습니다'), findsOneWidget);

    await _tapVisible(tester, find.byKey(const Key('bookmark-fab')));
    await _settle(tester, 550);
    expect(find.text('북마크한 약물 (0건)'), findsOneWidget);
    expect(find.byKey(const Key('bookmark-empty-state')), findsOneWidget);
    expect(find.byKey(const Key('bookmark-recovery-banner-sheet')), findsOneWidget);

    // 불러오기 → 이전 세션 북마크가 활성 북마크로 복원되고 배너가 사라진다
    await _tapVisible(tester, find.byKey(const Key('bookmark-recovery-restore-sheet')));
    expect(find.text('북마크한 약물 (1건)'), findsOneWidget);
    expect(find.byKey(const Key('bookmark-result-0')), findsOneWidget);
    expect(find.byKey(const Key('bookmark-empty-state')), findsNothing);
    expect(find.byKey(const Key('bookmark-recovery-banner-sheet')), findsNothing);
    expect(find.byKey(const Key('bookmark-recovery-banner-shell')), findsNothing);
    expect(tester.widget<Text>(find.byKey(const Key('bookmark-fab-count'))).data, '1');
  });

  testWidgets('복구 배너 — 불러오기로 복원 · 전체 비우기로 백업까지 삭제', (tester) async {
    _writeDefaultBackup([
      {
        'itemSeq': '',
        'itemName': '플라빅스정75밀리그램(클로피도그렐황산염)',
        'printFront': '75',
        'printBack': '1171',
      },
      {
        'itemSeq': '',
        'itemName': '타이레놀정500밀리그람(아세트아미노펜)',
        'printFront': 'TYLENOL',
        'printBack': '500',
      },
    ]);
    await _pumpHome(tester);
    await _settle(tester);
    // v2.13 — 최초 구동 선택창에서 [신규 출동]을 고르면 복구 배너가 그대로 남는다
    expect(find.byKey(const Key('launch-bookmark-dialog')), findsOneWidget);
    await _tapVisible(tester, find.byKey(const Key('launch-new-dispatch')));
    await _tapVisible(tester, find.byKey(const Key('home-card-single')));

    // 활성 0건 + 복구 배너 2건 (FAB 배지는 숨김)
    expect(find.byKey(const Key('bookmark-fab-badge')), findsNothing);
    expect(find.byKey(const Key('bookmark-recovery-banner-shell')), findsOneWidget);
    expect(find.text('이전 출동 북마크 2건이 있습니다'), findsOneWidget);
    _expectNoEmoji(tester, '복구 배너 (셸)');

    // 시트에도 같은 배너 + 빈 상태
    await _tapVisible(tester, find.byKey(const Key('bookmark-fab')));
    await _settle(tester, 550);
    expect(find.text('북마크한 약물 (0건)'), findsOneWidget);
    expect(find.byKey(const Key('bookmark-recovery-banner-sheet')), findsOneWidget);
    expect(find.byKey(const Key('bookmark-empty-state')), findsOneWidget);
    _expectNoEmoji(tester, '복구 배너 (시트)');

    // 불러오기 → 2건 복원, 배너·빈 상태 사라짐, 백업은 유지
    await _tapVisible(tester, find.byKey(const Key('bookmark-recovery-restore-sheet')));
    expect(find.text('북마크한 약물 (2건)'), findsOneWidget);
    expect(find.byKey(const Key('bookmark-result-0')), findsOneWidget);
    expect(find.byKey(const Key('bookmark-result-1')), findsOneWidget);
    expect(find.byKey(const Key('bookmark-recovery-banner-sheet')), findsNothing);
    expect(find.byKey(const Key('bookmark-recovery-banner-shell')), findsNothing);
    expect(find.byKey(const Key('bookmark-empty-state')), findsNothing);
    expect(tester.widget<Text>(find.byKey(const Key('bookmark-fab-count'))).data, '2');
    expect(_defaultBackupFile().existsSync(), isTrue, reason: '복원한 북마크는 다음 구동의 백업으로 유지된다');
    expect(find.textContaining('플라빅스정75밀리그램'), findsWidgets);

    // 전체 비우기 → 활성 0건 + 백업 파일 삭제 + 복구 배너 없음
    await _tapVisible(tester, find.byKey(const Key('bookmark-clear-all')));
    expect(find.text('북마크한 약물 (0건)'), findsOneWidget);
    expect(find.byKey(const Key('bookmark-empty-state')), findsOneWidget);
    expect(find.byKey(const Key('bookmark-recovery-banner-sheet')), findsNothing);
    expect(_defaultBackupFile().existsSync(), isFalse, reason: '전체 비우기로 백업 파일까지 지운다');
  });

  testWidgets('복구 배너 — 삭제하면 제안과 백업 파일을 버리고 다시 구동해도 뜨지 않는다', (tester) async {
    _writeDefaultBackup([
      {
        'itemSeq': '',
        'itemName': '플라빅스정75밀리그램(클로피도그렐황산염)',
        'printFront': '75',
        'printBack': '1171',
      },
    ]);
    await _pumpHome(tester);
    await _settle(tester);
    expect(find.byKey(const Key('launch-bookmark-dialog')), findsOneWidget);
    await _tapVisible(tester, find.byKey(const Key('launch-new-dispatch')));
    await _tapVisible(tester, find.byKey(const Key('home-card-single')));
    expect(find.byKey(const Key('bookmark-recovery-banner-shell')), findsOneWidget);
    expect(find.text('이전 출동 북마크 1건이 있습니다'), findsOneWidget);

    // 셸 배너에서 삭제
    await _tapVisible(tester, find.byKey(const Key('bookmark-recovery-dismiss-shell')));
    expect(find.byKey(const Key('bookmark-recovery-banner-shell')), findsNothing);
    expect(find.byKey(const Key('bookmark-fab-badge')), findsNothing);
    expect(_defaultBackupFile().existsSync(), isFalse, reason: '삭제하면 백업 파일도 버린다');

    // 시트에도 배너가 없고 빈 상태만
    await _tapVisible(tester, find.byKey(const Key('bookmark-fab')));
    await _settle(tester, 550);
    expect(find.text('북마크한 약물 (0건)'), findsOneWidget);
    expect(find.byKey(const Key('bookmark-recovery-banner-sheet')), findsNothing);
    expect(find.byKey(const Key('bookmark-empty-state')), findsOneWidget);
    await tester.tapAt(const Offset(8, 8));
    await _settle(tester, 550);

    // 재구동해도 복구 배너 없음
    await tester.pumpWidget(const SizedBox.shrink());
    await _settle(tester, 120);
    await _pumpHome(tester);
    await _tapVisible(tester, find.byKey(const Key('home-card-single')));
    expect(find.byKey(const Key('bookmark-recovery-banner-shell')), findsNothing);
    expect(find.byKey(const Key('bookmark-fab-badge')), findsNothing);
  });

  testWidgets('고위험(danger) 약 상세 진동(v8) — 비아그라 상세 열기 시 Vibration.hasVibrator → vibrate(pattern [0,180,90,220]) 1회 · HapticFeedback 미사용', (tester) async {
    final vibrationCalls = <MethodCall>[];
    final hapticCalls = <String>[];
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(const MethodChannel('vibration'), (MethodCall call) async {
      vibrationCalls.add(call);
      if (call.method == 'hasVibrator') return true;
      return null;
    });
    messenger.setMockMethodCallHandler(SystemChannels.platform, (MethodCall call) async {
      if (call.method == 'HapticFeedback.vibrate') {
        hapticCalls.add('${call.arguments}');
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(const MethodChannel('vibration'), null));
    addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));

    await _pumpHome(tester);
    await _tapVisible(tester, find.byKey(const Key('home-card-single')));
    await _tapVisible(tester, find.byKey(const Key('search-mode-name')));
    await tester.enterText(find.byKey(const Key('search-name-field')), '비아그라');
    await _settle(tester);

    await _tapVisible(tester, find.byKey(const Key('name-result-0')));
    await _settle(tester, 550);
    expect(find.byType(PillDetailSheet), findsOneWidget);
    expect(tester.takeException(), isNull);
    final banner = tester.widget<RiskBanner>(find.byType(RiskBanner));
    expect(banner.rule.severity, 'danger', reason: '비아그라는 danger(NTG 금기) 경고 대상');

    final methods = vibrationCalls.map((c) => c.method).toList();
    expect(methods, ['hasVibrator', 'vibrate'],
        reason: 'v8: hasVibrator()로 확인한 뒤 vibrate()를 1회 호출한다');
    final vibrate = vibrationCalls.firstWhere((c) => c.method == 'vibrate');
    final args = Map<String, dynamic>.from(vibrate.arguments as Map);
    expect(args['pattern'], [0, 180, 90, 220], reason: '180ms 진동 → 90ms 쉼 → 220ms 진동 패턴');
    expect(hapticCalls, isEmpty, reason: 'v8: HapticFeedback은 더 이상 사용하지 않는다');
    await tester.tap(find.text('닫기'));
    await _settle(tester, 550);
  });

  testWidgets('고위험 진동 패턴(v8) — Vibration.vibrate(pattern: [0, 180, 90, 220]) 1회만 호출되고 반복되지 않는다', (tester) async {
    final vibrationCalls = <MethodCall>[];
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(const MethodChannel('vibration'), (MethodCall call) async {
      vibrationCalls.add(call);
      if (call.method == 'hasVibrator') return true;
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(const MethodChannel('vibration'), null));

    final item = _item(name: '비아그라정50밀리그램', front: 'VGR', back: 'PFIZER');
    final rules = matchRedflagsForItems([item], limit: 1);
    expect(rules, isNotEmpty);
    expect(rules.first.severity, 'danger');

    final backup = File(
      '${Directory.systemTemp.path}${Platform.pathSeparator}pillscan_haptic_timing_${DateTime.now().microsecondsSinceEpoch}.json',
    );
    addTearDown(() => _deleteIfExists(backup));
    await tester.pumpWidget(
      BookmarkScope(
        store: BookmarkStore(backupFile: backup),
        child: MaterialApp(
          theme: buildAppTheme(Brightness.light),
          home: Scaffold(body: PillDetailSheet(item: item, rules: rules)),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));

    final vibrates = vibrationCalls.where((c) => c.method == 'vibrate').toList();
    expect(vibrates.length, 1, reason: '진동은 한 번의 패턴 호출로 끝난다');
    final args = Map<String, dynamic>.from(vibrates.single.arguments as Map);
    expect(args['pattern'], [0, 180, 90, 220]);
    expect(vibrationCalls.map((c) => c.method).toList(), ['hasVibrator', 'vibrate'],
        reason: '진동 가능 여부를 먼저 확인한다');

    // 시간이 지나도 추가 진동 호출이 없다 (v7의 110ms 간격 연타 방식 제거)
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();
    expect(vibrationCalls.where((c) => c.method == 'vibrate').length, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('주의(warning) 약 상세 진동(v2.10) — 타이레놀(주의 경고)은 hasVibrator → vibrate(duration: 140) 1회 · 패턴 없음', (tester) async {
    final vibrationCalls = <MethodCall>[];
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(const MethodChannel('vibration'), (MethodCall call) async {
      vibrationCalls.add(call);
      if (call.method == 'hasVibrator') return true;
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(const MethodChannel('vibration'), null));

    await _pumpHome(tester);
    await _tapVisible(tester, find.byKey(const Key('home-card-single')));
    await _tapVisible(tester, find.byKey(const Key('search-mode-name')));
    await tester.enterText(find.byKey(const Key('search-name-field')), '타이레놀');
    await _settle(tester);

    await _tapVisible(tester, find.byKey(const Key('name-result-0')));
    await _settle(tester, 550);
    expect(find.byType(PillDetailSheet), findsOneWidget);
    final banners = tester.widgetList<RiskBanner>(find.byType(RiskBanner)).toList();
    expect(banners, isNotEmpty);
    expect(banners.any((b) => b.rule.severity == 'danger'), isFalse, reason: '타이레놀은 danger 경고가 아니다');
    expect(banners.any((b) => b.rule.severity == 'warning'), isTrue, reason: '타이레놀은 주의(warning) 경고 대상');

    expect(vibrationCalls.map((c) => c.method).toList(), ['hasVibrator', 'vibrate'],
        reason: 'v2.10: 주의 경고는 hasVibrator() 확인 후 vibrate()를 1회 호출한다');
    final args = Map<String, dynamic>.from(vibrationCalls.firstWhere((c) => c.method == 'vibrate').arguments as Map);
    expect(args['duration'], 140, reason: '주의(warning)는 140ms 짧은 진동 1회');
    expect(args['pattern'], isEmpty, reason: '주의(warning)는 반복 패턴을 쓰지 않는다');
    expect(args['repeat'], -1);

    // 시간이 지나도 추가 진동 호출이 없다 (1회만)
    await tester.pump(const Duration(milliseconds: 400));
    expect(vibrationCalls.where((c) => c.method == 'vibrate').length, 1);
    await tester.tap(find.text('닫기'));
    await _settle(tester, 550);
  });

  testWidgets('주의(warning) 전용 약물 — warning 규칙만 있으면 vibrate(duration: 140) 1회만 호출된다', (tester) async {
    final vibrationCalls = <MethodCall>[];
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(const MethodChannel('vibration'), (MethodCall call) async {
      vibrationCalls.add(call);
      if (call.method == 'hasVibrator') return true;
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(const MethodChannel('vibration'), null));

    final warningRule = redflagRules.firstWhere((r) => r.severity == 'warning');
    final item = _item(name: '아마릴정1밀리그램', front: 'AMR', back: '');
    final backup = File(
      '${Directory.systemTemp.path}${Platform.pathSeparator}pillscan_warning_haptic_${DateTime.now().microsecondsSinceEpoch}.json',
    );
    addTearDown(() => _deleteIfExists(backup));
    await tester.pumpWidget(
      BookmarkScope(
        store: BookmarkStore(backupFile: backup),
        child: MaterialApp(
          theme: buildAppTheme(Brightness.light),
          home: Scaffold(body: PillDetailSheet(item: item, rules: [warningRule])),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));

    expect(vibrationCalls.map((c) => c.method).toList(), ['hasVibrator', 'vibrate']);
    final vibrates = vibrationCalls.where((c) => c.method == 'vibrate').toList();
    expect(vibrates.length, 1, reason: '주의 경고는 1회만 울린다');
    final args = Map<String, dynamic>.from(vibrates.single.arguments as Map);
    expect(args['duration'], 140);
    expect(args['pattern'], isEmpty);

    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();
    expect(vibrationCalls.where((c) => c.method == 'vibrate').length, 1, reason: '시간이 지나도 반복되지 않는다');
    expect(tester.takeException(), isNull);
  });

  testWidgets('참고(info)만 있는 약 상세는 진동 없음 (노바스크 = 참고 경고)', (tester) async {
    final vibrationCalls = <MethodCall>[];
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(const MethodChannel('vibration'), (MethodCall call) async {
      vibrationCalls.add(call);
      if (call.method == 'hasVibrator') return true;
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(const MethodChannel('vibration'), null));

    await _pumpHome(tester);
    await _tapVisible(tester, find.byKey(const Key('home-card-single')));
    await _tapVisible(tester, find.byKey(const Key('search-mode-name')));
    await tester.enterText(find.byKey(const Key('search-name-field')), '노바스크');
    await _settle(tester);

    await _tapVisible(tester, find.byKey(const Key('name-result-0')));
    await _settle(tester, 550);
    expect(find.byType(PillDetailSheet), findsOneWidget);
    final banners = tester.widgetList<RiskBanner>(find.byType(RiskBanner)).toList();
    expect(banners, isNotEmpty);
    expect(banners.every((b) => b.rule.severity == 'info'), isTrue, reason: '노바스크는 참고(info) 경고만 있다');
    expect(vibrationCalls, isEmpty, reason: 'v2.10: info만 있으면 진동 채널을 아예 호출하지 않는다');
    await tester.tap(find.text('닫기'));
    await _settle(tester, 550);
  });

  testWidgets('규칙 없음 → 진동 없음 · danger와 warning이 함께 있으면 danger 패턴 [0,180,90,220] 우선', (tester) async {
    final vibrationCalls = <MethodCall>[];
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(const MethodChannel('vibration'), (MethodCall call) async {
      vibrationCalls.add(call);
      if (call.method == 'hasVibrator') return true;
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(const MethodChannel('vibration'), null));

    final item = _item(name: '규칙없는정', front: 'NONE', back: '');
    final backup = File(
      '${Directory.systemTemp.path}${Platform.pathSeparator}pillscan_rule_mix_${DateTime.now().microsecondsSinceEpoch}.json',
    );
    addTearDown(() => _deleteIfExists(backup));
    final scope = BookmarkScope(
      store: BookmarkStore(backupFile: backup),
      child: MaterialApp(
        theme: buildAppTheme(Brightness.light),
        home: Scaffold(body: PillDetailSheet(item: item, rules: const [])),
      ),
    );
    await tester.pumpWidget(scope);
    await tester.pump(const Duration(milliseconds: 20));
    expect(vibrationCalls, isEmpty, reason: '경고 규칙이 없으면 진동을 호출하지 않는다');

    final dangerRule = redflagRules.firstWhere((r) => r.severity == 'danger');
    final warningRule = redflagRules.firstWhere((r) => r.severity == 'warning');
    await tester.pumpWidget(
      BookmarkScope(
        store: BookmarkStore(backupFile: backup),
        child: MaterialApp(
          key: UniqueKey(), // 새 상세 시트 상태로 initState(진동)를 다시 실행
          theme: buildAppTheme(Brightness.light),
          home: Scaffold(body: PillDetailSheet(item: item, rules: [warningRule, dangerRule])),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    final vibrates = vibrationCalls.where((c) => c.method == 'vibrate').toList();
    expect(vibrates.length, 1, reason: 'danger 패턴 1회');
    final args = Map<String, dynamic>.from(vibrates.single.arguments as Map);
    expect(args['pattern'], [0, 180, 90, 220], reason: 'danger가 있으면 warning이 섞여 있어도 danger 패턴이 우선한다');
    expect(args['duration'], 500, reason: '패턴 호출은 기본 duration(500)을 쓴다');
    expect(tester.takeException(), isNull);
  });

  testWidgets('고위험 진동 — 진동 채널이 예외를 던져도 상세 시트는 정상 표시된다', (tester) async {
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(const MethodChannel('vibration'), (MethodCall call) async {
      throw PlatformException(code: 'no-vibrator', message: 'vibration unavailable');
    });
    addTearDown(() => messenger.setMockMethodCallHandler(const MethodChannel('vibration'), null));

    await _pumpHome(tester);
    await _tapVisible(tester, find.byKey(const Key('home-card-single')));
    await _tapVisible(tester, find.byKey(const Key('search-mode-name')));
    await tester.enterText(find.byKey(const Key('search-name-field')), '비아그라');
    await _settle(tester);

    await _tapVisible(tester, find.byKey(const Key('name-result-0')));
    await _settle(tester, 550);
    expect(find.byType(PillDetailSheet), findsOneWidget);
    expect(tester.takeException(), isNull, reason: '진동 채널 예외는 내부에서 삼킨다');
    expect(find.text('약품 정보 복사'), findsOneWidget);
    await tester.tap(find.text('닫기'));
    await _settle(tester, 550);
  });

  testWidgets('고위험 진동 — hasVibrator()가 false이면 vibrate()를 호출하지 않는다', (tester) async {
    final vibrationCalls = <MethodCall>[];
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(const MethodChannel('vibration'), (MethodCall call) async {
      vibrationCalls.add(call);
      if (call.method == 'hasVibrator') return false;
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(const MethodChannel('vibration'), null));

    final item = _item(name: '비아그라정50밀리그램', front: 'VGR', back: 'PFIZER');
    final rules = matchRedflagsForItems([item], limit: 1);
    expect(rules.first.severity, 'danger');

    final backup = File(
      '${Directory.systemTemp.path}${Platform.pathSeparator}pillscan_novibrator_${DateTime.now().microsecondsSinceEpoch}.json',
    );
    addTearDown(() => _deleteIfExists(backup));
    await tester.pumpWidget(
      BookmarkScope(
        store: BookmarkStore(backupFile: backup),
        child: MaterialApp(
          theme: buildAppTheme(Brightness.light),
          home: Scaffold(body: PillDetailSheet(item: item, rules: rules)),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));

    expect(vibrationCalls.map((c) => c.method).toList(), ['hasVibrator'],
        reason: '진동 기능이 없는 기기에서는 vibrate()를 호출하지 않는다');
    expect(tester.takeException(), isNull);
    expect(find.byType(PillDetailSheet), findsOneWidget);
  });

  Future<void> verifyAt320(WidgetTester tester, {required bool dark}) async {
    await _pumpHome(tester, size: const Size(320, 568));
    if (dark) {
      await tester.tap(find.byKey(const Key('home-dark-switch')));
      await _settle(tester);
    }
    await _searchImprint75(tester);
    expect(tester.takeException(), isNull, reason: '320×568 검색 결과 + FAB 오버플로 없음');

    // 카드 3장 북마크 → 배지 3
    for (var i = 0; i < 3; i++) {
      await _tapVisible(tester, _starIn(Key('imprint-result-$i')));
      expect(tester.takeException(), isNull, reason: '320×568 카드 ${i + 1} 북마크 오버플로 없음');
    }
    expect(tester.widget<Text>(find.byKey(const Key('bookmark-fab-count'))).data, '3');

    // 북마크 시트 열기
    await _tapVisible(tester, find.byKey(const Key('bookmark-fab')));
    await _settle(tester, 550);
    expect(find.byType(BookmarkSheet), findsOneWidget);
    expect(find.text('북마크한 약물 (3건)'), findsOneWidget);
    expect(tester.takeException(), isNull, reason: '320×568 북마크 시트 오버플로 없음');
    _expectNoEmoji(tester, '북마크 시트 (${dark ? '다크' : '라이트'}) 320×568');

    // 시트 안 카드 → 상세 시트
    final card = find.byKey(const Key('bookmark-result-0'));
    await tester.ensureVisible(card);
    await tester.pump(const Duration(milliseconds: 120));
    await tester.tapAt(tester.getCenter(card) + const Offset(0, 20));
    await _settle(tester, 550);
    expect(find.byType(PillDetailSheet), findsOneWidget);
    expect(tester.takeException(), isNull, reason: '320×568 상세 시트 오버플로 없음');
    _expectNoEmoji(tester, '상세 시트 (${dark ? '다크' : '라이트'}) 320×568');

    // 상세에서 별 해제 → 2건
    await _tapVisible(tester, find.byKey(const Key('detail-bookmark-button')));
    expect(tester.takeException(), isNull, reason: '320×568 상세 별 토글 오버플로 없음');
    await tester.tap(find.text('닫기'));
    await _settle(tester, 550);
    expect(find.text('북마크한 약물 (2건)'), findsOneWidget);

    // 시트 닫기 → FAB가 다시 보이고 오버플로 없음
    await tester.tapAt(const Offset(8, 8));
    await _settle(tester, 550);
    expect(find.byType(BookmarkSheet), findsNothing);
    expect(find.byKey(const Key('bookmark-fab')), findsOneWidget);
    expect(tester.takeException(), isNull);
  }

  testWidgets('320×568 작은 화면 — 카드 별 · FAB · 북마크 시트 · 상세 시트 오버플로 없음 (라이트)', (tester) async {
    await verifyAt320(tester, dark: false);
  });

  testWidgets('320×568 작은 화면 — 카드 별 · FAB · 북마크 시트 · 상세 시트 오버플로 없음 (다크)', (tester) async {
    await verifyAt320(tester, dark: true);
  });

  Future<void> verifyRecoveryBannerAt320(WidgetTester tester, {required bool dark}) async {
    _writeDefaultBackup([
      {
        'itemSeq': '',
        'itemName': '플라빅스정75밀리그램(클로피도그렐황산염)',
        'printFront': '75',
        'printBack': '1171',
      },
      {
        'itemSeq': '',
        'itemName': '타이레놀정500밀리그람(아세트아미노펜)',
        'printFront': 'TYLENOL',
        'printBack': '500',
      },
    ]);
    await _pumpHome(tester, size: const Size(320, 568));
    await _settle(tester);
    // v2.13 — 최초 구동 선택창(320×568 오버플로 없음) → [신규 출동] → 복구 배너 확인
    expect(find.byKey(const Key('launch-bookmark-dialog')), findsOneWidget);
    expect(tester.takeException(), isNull, reason: '320×568 최초 구동 선택창 오버플로 없음');
    await _tapVisible(tester, find.byKey(const Key('launch-new-dispatch')));
    if (dark) {
      await tester.tap(find.byKey(const Key('home-dark-switch')));
      await _settle(tester);
    }
    await _tapVisible(tester, find.byKey(const Key('home-card-single')));
    expect(find.byKey(const Key('bookmark-recovery-banner-shell')), findsOneWidget);
    expect(tester.takeException(), isNull, reason: '320×568 셸 복구 배너 오버플로 없음');
    _expectNoEmoji(tester, '셸 복구 배너 (${dark ? '다크' : '라이트'})');

    await _tapVisible(tester, find.byKey(const Key('bookmark-fab')));
    await _settle(tester, 550);
    expect(find.byKey(const Key('bookmark-recovery-banner-sheet')), findsOneWidget);
    expect(tester.takeException(), isNull, reason: '320×568 시트 복구 배너 오버플로 없음');
    _expectNoEmoji(tester, '시트 복구 배너 (${dark ? '다크' : '라이트'})');

    await _tapVisible(tester, find.byKey(const Key('bookmark-recovery-restore-sheet')));
    expect(find.text('북마크한 약물 (2건)'), findsOneWidget);
    expect(tester.takeException(), isNull);
  }

  testWidgets('320×568 복구 배너 오버플로 없음 (라이트)', (tester) async {
    await verifyRecoveryBannerAt320(tester, dark: false);
  });

  testWidgets('320×568 복구 배너 오버플로 없음 (다크)', (tester) async {
    await verifyRecoveryBannerAt320(tester, dark: true);
  });

  // ───────────────────────────── v2.13 최초 구동 기존/신규 출동 선택 · 뒤로가기 종료 확인 ─────────────────────────────

  testWidgets('v2.13 최초 구동 — 직전 북마크 2건이면 선택창을 한 번 띄우고 · [기존 출동]은 그대로 복원·유지', (tester) async {
    _writeDefaultBackup([
      {
        'itemSeq': '',
        'itemName': '플라빅스정75밀리그램(클로피도그렐황산염)',
        'printFront': '75',
        'printBack': '1171',
      },
      {
        'itemSeq': '',
        'itemName': '타이레놀정500밀리그람(아세트아미노펜)',
        'printFront': 'TYLENOL',
        'printBack': '500',
      },
    ]);
    await _pumpHome(tester);
    await _settle(tester);

    expect(find.byKey(const Key('launch-bookmark-dialog')), findsOneWidget);
    expect(find.text('이전 출동 메모가 있습니다'), findsOneWidget);
    expect(find.textContaining('직전 출동 약물 2건이 남아 있습니다.'), findsOneWidget);
    expect(find.byKey(const Key('launch-existing-dispatch')), findsOneWidget);
    expect(find.text('기존 출동'), findsOneWidget);
    expect(find.byKey(const Key('launch-new-dispatch')), findsOneWidget);
    expect(find.text('신규 출동'), findsOneWidget);
    _expectNoEmoji(tester, '최초 구동 선택창');

    // barrierDismissible: false — 바깥을 눌러도 닫히지 않는다
    await tester.tapAt(const Offset(4, 4));
    await _settle(tester, 200);
    expect(find.byKey(const Key('launch-bookmark-dialog')), findsOneWidget);

    // [기존 출동] → 직전 북마크 2건이 현재 북마크로 유지 · 복구 배너 불필요
    await _tapVisible(tester, find.byKey(const Key('launch-existing-dispatch')));
    expect(find.byKey(const Key('launch-bookmark-dialog')), findsNothing);
    await _tapVisible(tester, find.byKey(const Key('home-card-single')));
    expect(find.byType(AppShell), findsOneWidget);
    expect(tester.widget<Text>(find.byKey(const Key('bookmark-fab-count'))).data, '2');
    expect(find.byKey(const Key('bookmark-fab-badge')), findsOneWidget);
    expect(find.byKey(const Key('bookmark-recovery-banner-shell')), findsNothing, reason: '기존 출동은 이미 복원됐으니 배너 없음');
    expect(_defaultBackupFile().existsSync(), isTrue, reason: '다음 구동을 위한 백업은 유지된다');
    _expectNoEmoji(tester, '기존 출동 시작 후 셸');

    // 홈으로 돌아가도 선택창은 다시 뜨지 않는다
    await _tapVisible(tester, find.byKey(const Key('app-home-button')));
    await _settle(tester);
    expect(find.byType(HomeScreen), findsOneWidget);
    expect(find.byKey(const Key('launch-bookmark-dialog')), findsNothing);
  });

  testWidgets('v2.13 최초 구동 — [신규 출동]은 빈 북마크로 시작하되 복구 배너(불러오기/삭제) 유지 · 선택창은 한 번만', (tester) async {
    _writeDefaultBackup([
      {
        'itemSeq': '',
        'itemName': '플라빅스정75밀리그램(클로피도그렐황산염)',
        'printFront': '75',
        'printBack': '1171',
      },
    ]);
    await _pumpHome(tester);
    await _settle(tester);
    expect(find.byKey(const Key('launch-bookmark-dialog')), findsOneWidget);

    await _tapVisible(tester, find.byKey(const Key('launch-new-dispatch')));
    expect(find.byKey(const Key('launch-bookmark-dialog')), findsNothing);
    await _tapVisible(tester, find.byKey(const Key('home-card-single')));
    expect(find.byKey(const Key('bookmark-fab-badge')), findsNothing, reason: '신규 출동 → 활성 0건');
    expect(find.byKey(const Key('bookmark-recovery-banner-shell')), findsOneWidget, reason: '실수로 신규 출동을 눌러도 복구 배너 유지');
    expect(find.text('이전 출동 북마크 1건이 있습니다'), findsOneWidget);
    expect(_defaultBackupFile().existsSync(), isTrue, reason: '신규 출동은 백업을 지우지 않는다');

    // 홈으로 돌아가도 선택창은 다시 뜨지 않는다
    await _tapVisible(tester, find.byKey(const Key('app-home-button')));
    await _settle(tester);
    expect(find.byType(HomeScreen), findsOneWidget);
    expect(find.byKey(const Key('launch-bookmark-dialog')), findsNothing);
    // 다시 앱 화면으로 들어가도 복구 배너는 그대로 — [불러오기]로 언제든 복구 가능
    await _tapVisible(tester, find.byKey(const Key('home-card-single')));
    expect(find.byKey(const Key('bookmark-recovery-banner-shell')), findsOneWidget);
    await _tapVisible(tester, find.byKey(const Key('bookmark-recovery-restore-shell')));
    expect(find.byKey(const Key('bookmark-recovery-banner-shell')), findsNothing);
    expect(tester.widget<Text>(find.byKey(const Key('bookmark-fab-count'))).data, '1');
  });

  testWidgets('v2.13 최초 구동 — 직전 북마크 0건이면 선택창 없이 바로 시작', (tester) async {
    await _pumpHome(tester);
    await _settle(tester);
    expect(find.byKey(const Key('launch-bookmark-dialog')), findsNothing);
    await _tapVisible(tester, find.byKey(const Key('home-card-single')));
    expect(find.byType(AppShell), findsOneWidget);
    expect(find.byKey(const Key('bookmark-recovery-banner-shell')), findsNothing);
    expect(find.byKey(const Key('bookmark-fab-badge')), findsNothing);
  });

  testWidgets('v2.13 뒤로가기 — APP 탭 화면에서는 HOME으로 먼저 · HOME(마지막 화면)에서는 종료 확인창(취소/종료)', (tester) async {
    final platformCalls = <MethodCall>[];
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (MethodCall call) async {
      platformCalls.add(call);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));

    await _pumpHome(tester);
    await _tapVisible(tester, find.byKey(const Key('home-card-single')));
    expect(find.byType(AppShell), findsOneWidget);

    // 1) APP 화면에서 시스템 뒤로가기 → HOME으로 돌아가고 종료 확인창·종료 호출 없음
    await tester.binding.handlePopRoute();
    await _settle(tester, 300);
    expect(find.byType(AppShell), findsNothing);
    expect(find.byType(HomeScreen), findsOneWidget);
    expect(find.byKey(const Key('exit-confirm-dialog')), findsNothing);
    expect(platformCalls.where((c) => c.method == 'SystemNavigator.pop'), isEmpty);

    // 2) HOME(마지막 화면)에서 시스템 뒤로가기 → '앱을 종료할까요?' 확인창
    await tester.binding.handlePopRoute();
    await _settle(tester, 300);
    expect(find.byKey(const Key('exit-confirm-dialog')), findsOneWidget);
    expect(find.text('앱을 종료할까요?'), findsOneWidget);
    expect(find.byKey(const Key('exit-confirm-cancel')), findsOneWidget);
    expect(find.text('취소'), findsOneWidget);
    expect(find.byKey(const Key('exit-confirm-exit')), findsOneWidget);
    expect(find.text('종료'), findsOneWidget);
    _expectNoEmoji(tester, '앱 종료 확인창');

    // 3) [취소] → 창만 닫히고 HOME 화면 유지 · SystemNavigator.pop 미호출
    await tester.tap(find.byKey(const Key('exit-confirm-cancel')));
    await _settle(tester, 300);
    expect(find.byKey(const Key('exit-confirm-dialog')), findsNothing);
    expect(find.byType(HomeScreen), findsOneWidget);
    expect(platformCalls.where((c) => c.method == 'SystemNavigator.pop'), isEmpty);

    // 4) 다시 뒤로가기 → 확인창 → [종료] → SystemNavigator.pop() 1회
    await tester.binding.handlePopRoute();
    await _settle(tester, 300);
    expect(find.byKey(const Key('exit-confirm-dialog')), findsOneWidget);
    await tester.tap(find.byKey(const Key('exit-confirm-exit')));
    await _settle(tester, 300);
    expect(find.byKey(const Key('exit-confirm-dialog')), findsNothing);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await tester.pump();
    expect(platformCalls.where((c) => c.method == 'SystemNavigator.pop').length, 1);
    expect(tester.takeException(), isNull);
  });

  test('lib/ · test/ 전체 Dart 소스에 이모지 0개', () {
    final files = <File>[];
    for (final dir in ['lib', 'test']) {
      final d = Directory(dir);
      expect(d.existsSync(), isTrue, reason: '$dir 디렉터리가 있어야 합니다 (프로젝트 루트에서 실행)');
      for (final e in d.listSync(recursive: true)) {
        if (e is File && e.path.endsWith('.dart')) files.add(e);
      }
    }
    expect(files, isNotEmpty);
    final bad = <String>[];
    for (final f in files) {
      final lines = f.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        for (final r in lines[i].runes) {
          if (_containsEmojiRune(r)) {
            bad.add('${f.path}:${i + 1} U+${r.toRadixString(16).toUpperCase()}');
            break;
          }
        }
      }
    }
    expect(bad, isEmpty, reason: '이모지가 남아 있음: $bad');
  });
}
