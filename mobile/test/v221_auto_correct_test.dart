// 119 약물스캔 — v2.21 AI 각인 오인식 자동 보정 매칭 · 유사 각인 1탭 칩 확장 · 분할선 정규화/정렬 순위 테스트
//  · 혼동 그룹 확장: H↔N↔M · E↔F · C↔G · U↔V · P↔R (기존 O↔0 · I↔1↔L · B↔8 · 5↔S · 2↔Z 유지)
//  · AI 판독 DB 0건 + 각인 2글자 이상 → 혼동 그룹 1글자 치환 후보로 자동 재검색 (NVR → HVR, HVP → NVP)
//    → 결과 배지 '오인식 자동 보정: NVR → HVR' (낱알 1정 · 다중 스캔)
//  · 낱알 1정 1탭 보정 칩: H↔N↔M 새 그룹 동작 (NVE → MVE, 합성 DB NVR → HVR)
//  · 분할선: DB 각인 'H분할선3' ↔ 입력 'H3' 정규화 매칭 + 분할선 유무에 따른 정렬 우선순위
//    - 분할선 -형/+형 선택 → 분할선 포함 약(H분할선3) 상위 · 분할선 없는 H3 하위
//    - 분할선 없음/미선택 → 순수 각인 일치(H3) 상위 · 분할선 제거 보정 일치(H분할선3) 하위

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/core/ai_db_match.dart';
import '../lib/core/ai_settings_store.dart';
import '../lib/core/ai_vision_client.dart';
import '../lib/core/app_nav.dart';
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
import '../lib/widgets/common.dart';

late List<PillItem> _db;

/// 16x16 흰색 PNG (위젯 테스트용 유효 이미지)
const String _whitePng16B64 =
    'iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAIAAACQkWg2AAAAGUlEQVR4nGP8//8/AymAiSTVoxpGNQwpDQBVbQMdPVIhQwAAAABJRU5ErkJggg==';

Uint8List _whitePng16() => Uint8List.fromList(base64Decode(_whitePng16B64));

/// 합성 알약 1정 (PillItem 생성자는 비공개 → fromJson 사용)
PillItem _pill({
  required String name,
  String front = '',
  String back = '',
  String color = '하양',
  String shape = '원형',
  String form = '필름코팅정',
  String chart = '',
  String lineFront = '',
  String lineBack = '',
  String seq = '',
}) {
  return PillItem.fromJson({
    'ITEM_SEQ': seq,
    'ITEM_NAME': name,
    'PRINT_FRONT': front,
    'PRINT_BACK': back,
    'COLOR_CLASS1': color,
    'COLOR_CLASS2': '',
    'CLASS_NAME': '기타',
    'DRUG_SHAPE': shape,
    'CHART': chart.isEmpty ? '$color $shape' : chart,
    'FORM_CODE_NAME': form,
    'ITEM_IMAGE': '',
    'LINE_FRONT': lineFront,
    'LINE_BACK': lineBack,
  });
}

/// 합성 DB — 앞면 HVR(하양·원형) / HVR(빨강·삼각형) 두 정
List<PillItem> _hvrDb() => [
      _pill(
        name: '테스트에이치정',
        front: 'HVR',
        back: '10',
        color: '하양',
        shape: '원형',
        form: '필름코팅정',
        lineFront: '-',
        lineBack: '-',
      ),
      _pill(
        name: '테스트에이치레드정',
        front: 'HVR',
        back: '20',
        color: '빨강',
        shape: '삼각형',
        form: '필름코팅정',
      ),
      // 앞면 'H' 한 글자짜리 (길이 1글자 → 자동 보정 대상 아님)
      _pill(name: '테스트에이치원정', front: 'H', back: '55', color: '하양', shape: '원형'),
    ];

class _FakeClient implements AiVisionClient {
  int singleCalls = 0;
  int multiCalls = 0;
  AiSinglePillResult singleResult = const AiSinglePillResult();
  AiMultiPillResult multiResult = const AiMultiPillResult(pills: []);
  AiRxResult rxResult = const AiRxResult(drugNames: []);

  @override
  Future<AiSinglePillResult> analyzeSinglePill(
    AiSettings settings,
    Uint8List imageBytes, {
    String mimeType = 'image/jpeg',
    Uint8List? backImageBytes,
    String? backMimeType,
  }) async {
    singleCalls++;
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
    multiCalls++;
    return multiResult;
  }

  @override
  Future<AiRxResult> analyzePrescription(
    AiSettings settings,
    Uint8List imageBytes, {
    String mimeType = 'image/jpeg',
  }) async {
    return rxResult;
  }

  @override
  Future<void> warmUpServer(AiSettings settings) async {}
}

class _FakePicker implements ScanImagePicker {
  int cameraCalls = 0;
  int galleryCalls = 0;
  ScanImage? cameraImage;
  ScanImage? galleryImage;

  @override
  Future<ScanImage?> captureFromCamera() async {
    cameraCalls++;
    return cameraImage;
  }

  @override
  Future<ScanImage?> pickFromGallery() async {
    galleryCalls++;
    return galleryImage;
  }
}

final List<File> _tmpFiles = [];

File _tmpFile(String tag) {
  final f = File(
    '${Directory.systemTemp.path}${Platform.pathSeparator}pillscan_v221_${tag}_${DateTime.now().microsecondsSinceEpoch}.json',
  );
  _tmpFiles.add(f);
  return f;
}

void _deleteTmpFiles() {
  for (final f in _tmpFiles) {
    try {
      if (f.existsSync()) f.deleteSync();
    } catch (_) {}
  }
  _tmpFiles.clear();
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
}

Future<void> _settle(WidgetTester tester, [int ms = 450]) async {
  await tester.pump();
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
  await tester.pump(Duration(milliseconds: ms));
  await tester.pump(const Duration(milliseconds: 60));
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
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

/// AppShell + AI 설정/가짜 클라이언트/가짜 사진 선택기 주입 (합성 DB 사용)
Future<void> _pumpShell(
  WidgetTester tester, {
  required List<PillItem> db,
  required _FakeClient client,
  required _FakePicker picker,
  AppTab tab = AppTab.singlePill,
  Size size = const Size(412, 1500),
  bool dark = false,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final store = AiSettingsStore(file: _tmpFile('ai_settings'));
  await store.save(const AiSettings(geminiApiKey: 'TEST_KEY'));
  final backup = _tmpFile('bm_backup');
  await tester.pumpWidget(
    AiScope(
      store: store,
      client: client,
      picker: picker,
      child: BookmarkScope(
        store: BookmarkStore(backupFile: backup),
        child: MaterialApp(
          key: UniqueKey(),
          debugShowCheckedModeBanner: false,
          theme: buildAppTheme(dark ? Brightness.dark : Brightness.light),
          home: AppShell(
            db: db,
            initialTab: tab,
            isDark: dark,
            onToggleDark: (_) {},
            onGoHome: () {},
          ),
        ),
      ),
    ),
  );
  await _settle(tester, 500);
}

/// 실제 내장 DB + PillScanApp 홈에서 낱알 1정 각인 검색 화면까지 진입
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
  await _tap(tester, find.byKey(const Key('home-card-single')));
}

void main() {
  setUpAll(() {
    _db = decodePillDbGz(File('assets/pills_db.json.gz').readAsBytesSync());
  });

  tearDown(_deleteTmpFiles);

  // ───────────────────────────── 혼동 그룹 확장 단위 테스트 ─────────────────────────────

  group('v2.21 혼동 문자 그룹 확장', () {
    test('confusableCharGroups — H↔N↔M · E↔F · C↔G · U↔V · P↔R 그룹 추가 (기존 그룹 유지)', () {
      expect(confusableCharGroups['H'], containsAll(['N', 'M']));
      expect(confusableCharGroups['N'], containsAll(['H', 'M']));
      expect(confusableCharGroups['M'], containsAll(['H', 'N']));
      expect(confusableCharGroups['E'], ['F']);
      expect(confusableCharGroups['F'], ['E']);
      expect(confusableCharGroups['C'], ['G']);
      expect(confusableCharGroups['G'], ['C']);
      expect(confusableCharGroups['U'], ['V']);
      expect(confusableCharGroups['V'], ['U']);
      expect(confusableCharGroups['P'], ['R']);
      expect(confusableCharGroups['R'], ['P']);
      // 기존 그룹 유지
      expect(confusableCharGroups['0'], ['O']);
      expect(confusableCharGroups['O'], ['0']);
      expect(confusableCharGroups['1'], containsAll(['I', 'L']));
      expect(confusableCharGroups['8'], ['B']);
      expect(confusableCharGroups['5'], ['S']);
      expect(confusableCharGroups['2'], ['Z']);
    });

    test('toSimilarImprint — 새 그룹이 같은 대표 문자로 정규화된다', () {
      expect(toSimilarImprint('HVR'), toSimilarImprint('NVR'));
      expect(toSimilarImprint('HVR'), toSimilarImprint('MVR'));
      expect(toSimilarImprint('ECF'), toSimilarImprint('ECE'));
      expect(toSimilarImprint('C1G'), toSimilarImprint('G1C'));
      expect(toSimilarImprint('UVP'), toSimilarImprint('VUR'));
      expect(toSimilarImprint('NVR'), 'HUP');
      // 기존 규칙 유지
      expect(toSimilarImprint('DW1XN'), 'DWIXH');
      expect(toSimilarImprint('SJ2'), 'SJZ');
      expect(toSimilarImprint('0O8B5S'), 'OOBBSS');
    });

    test('singleCharConfusableVariants — NVR 1글자 치환 후보 (HVR · MVR · NUR · NVP)', () {
      final v = singleCharConfusableVariants('NVR');
      expect(v, containsAll(['HVR', 'MVR', 'NUR', 'NVP']));
      expect(v, isNot(contains('NVR')));
      expect(singleCharConfusableVariants('HVR'), containsAll(['NVR', 'MVR', 'HUR', 'HVP']));
      expect(singleCharConfusableVariants(''), isEmpty);
      expect(singleCharConfusableVariants('12'), containsAll(['I2', 'L2', '1Z']));
    });

    test('분할선 정규화 — cleanImprintKey(H분할선3) = H3 · cleanImprintKey(B분할선M) = BM', () {
      expect(cleanImprintKey('H분할선3'), 'H3');
      expect(cleanImprintKey('B분할선M'), 'BM');
      expect(cleanImprintKey('h분할선3'), 'H3');
      expect(cleanImprintKey('H3'), 'H3');
      expect(toSimilarImprint('H분할선3'), toSimilarImprint('H3'));
      expect(toSimilarImprint('B분할선M'), toSimilarImprint('BM'));
    });
  });

  // ───────────────────────────── H↔N↔M 1탭 보정 칩 ─────────────────────────────

  group('v2.21 유사 각인 1탭 보정 칩 — H↔N↔M 새 그룹', () {
    test('합성 DB — NVR 입력 시 1탭 보정 칩으로 HVR 제안 (H↔N)', () {
      final s = suggestConfusableImprints(_hvrDb(), frontTxt: 'NVR');
      expect(s, isNotEmpty);
      expect(s.first.front, 'HVR');
      expect(s.first.back, '');
      expect(s.first.label, 'HVR');
      expect(s.first.totalCount, 2, reason: '합성 DB의 HVR 두 정과 일치');
    });

    test('실제 DB — NVE 입력 시 1탭 보정 칩으로 MVE 제안 (N↔M)', () {
      final s = suggestConfusableImprints(_db, frontTxt: 'NVE');
      expect(s, isNotEmpty);
      expect(s.first.front, 'MVE');
      expect(s.first.totalCount, searchLocalPillDb(_db, frontTxt: 'MVE').totalCount);
      expect(s.first.totalCount, greaterThanOrEqualTo(1));
    });

    test('실제 DB — HVP 입력 시 1탭 보정 칩 후보에 NVP(H↔N) 포함', () {
      final s = suggestConfusableImprints(_db, frontTxt: 'HVP');
      expect(s.map((e) => e.front), contains('NVP'));
    });

    testWidgets('실제 앱 — NVE 입력 → \"유사 각인 보정: MVE (1건)\" 칩 → 탭하면 MVE로 바뀌고 정확 일치', (tester) async {
      await _pumpHome(tester);
      expect(find.byKey(const Key('search-front-field')), findsOneWidget);
      await tester.enterText(find.byKey(const Key('search-front-field')), 'NVE');
      await _settle(tester, 250);
      await _tap(tester, find.byKey(const Key('search-submit')));
      await _settle(tester, 450);

      expect(find.byKey(const Key('imprint-suggestion-box')), findsOneWidget);
      final chip = find.byKey(const Key('imprint-suggestion-0'));
      expect(chip, findsOneWidget);
      expect(find.text('유사 각인 보정: MVE (1건)'), findsOneWidget);
      _expectNoEmoji(tester, 'H↔N↔M 1탭 보정 칩');

      await _tap(tester, chip);
      final frontField = tester.widget<TextField>(find.byKey(const Key('search-front-field')));
      expect(frontField.controller!.text, 'MVE');
      expect(find.text('유사 각인 보정: MVE (1건)'), findsNothing, reason: '누른 칩은 사라진다');
      // v2.23 H7 — 정확 일치가 나와도 혼동 이웃(MVE↔WUE)이 DB에 있으면 1탭 칩을 계속 보여 준다
      expect(find.byKey(const Key('imprint-suggestion-box')), findsOneWidget,
          reason: 'v2.23: 정확 일치 후에도 혼동 이웃(WUE) 칩 상시 표시');
      expect(find.byKey(const Key('imprint-result-0')), findsOneWidget);
      final card = tester.widget<PillResultCard>(find.byKey(const Key('imprint-result-0')));
      expect(card.item.itemName, contains('메가브이골드'));
      expect(tester.takeException(), isNull);
    });
  });

  // ───────────────────────────── AI 오인식 자동 보정 단위 테스트 ─────────────────────────────

  group('v2.21 AI 오인식 자동 보정 매칭 (NVR → HVR · HVP → NVP)', () {
    test('NVR → HVR — 합성 DB에서 1글자 치환 자동 보정으로 일치 · 보정 라벨', () {
      final db = _hvrDb();
      final m = matchAiPillGuess(
        db,
        const AiPillGuess(
          frontImprint: 'NVR',
          backImprint: '10',
          shape: '원형',
          color: '하양',
          form: '정제',
        ),
      );
      expect(m.best, isNotNull);
      expect(m.best!.itemName, '테스트에이치정');
      expect(m.autoCorrected, isTrue);
      expect(m.autoCorrectionLabel, 'NVR → HVR');
      expect(m.autoCorrection!.fromFront, 'NVR');
      expect(m.autoCorrection!.toFront, 'HVR');
      expect(m.autoCorrection!.toBack, '10');
      expect(m.result.isStrictMatch, isTrue, reason: '모양·색상·제형 조건이 모두 맞는 후보를 우선한다');
      expect(m.relaxed, isFalse);
      expect(m.matchedByName, isFalse);
    });

    test('모양·색상 가중치 — HVR 후보가 둘이면 AI가 읽은 색·모양과 맞는 후보를 1순위로', () {
      final db = _hvrDb();
      final m = matchAiPillGuess(
        db,
        const AiPillGuess(frontImprint: 'NVR', shape: '원형', color: '하양', form: '정제'),
      );
      expect(m.best!.itemName, '테스트에이치정', reason: '하양·원형 조건이 일치하는 후보가 1순위');
      expect(m.autoCorrectionLabel, 'NVR → HVR');
      expect(m.result.isStrictMatch, isTrue);
    });

    test('양쪽 모두 오인식 — 앞 NVR · 뒤 I0 → HVR · 10 보정 라벨', () {
      final m = matchAiPillGuess(
        _hvrDb(),
        const AiPillGuess(frontImprint: 'NVR', backImprint: 'I0'),
      );
      expect(m.best!.itemName, '테스트에이치정');
      expect(m.autoCorrected, isTrue);
      expect(m.autoCorrectionLabel, '앞 NVR → HVR · 뒤 I0 → 10');
    });

    test('실제 DB — HVP → NVP (H→N) · 원형/분홍/정제 가중치로 글리자누큐정 매칭', () {
      final m = matchAiPillGuess(
        _db,
        const AiPillGuess(frontImprint: 'HVP', shape: '원형', color: '분홍', form: '정제'),
      );
      expect(m.best, isNotNull);
      expect(m.autoCorrected, isTrue);
      expect(m.autoCorrectionLabel, 'HVP → NVP');
      expect(m.best!.itemName, contains('글리자누큐정'));
      expect(m.result.isStrictMatch, isTrue);
      expect(m.best!.matchedNote, contains('식약처 조건 일치'));
    });

    test('원래 각인으로 일치하는 경우 자동 보정하지 않는다 (75/1171 → 플라빅스)', () {
      final m = matchAiPillGuess(
        _db,
        const AiPillGuess(frontImprint: '75', backImprint: '1171', shape: '원형', color: '분홍', form: '정제'),
      );
      expect(m.best!.itemName, contains('플라빅스'));
      expect(m.autoCorrected, isFalse);
      expect(m.autoCorrection, isNull);
    });

    test('각인 길이 1글자는 자동 보정하지 않는다 (N → H)', () {
      final m = matchAiPillGuess(
        _hvrDb(),
        const AiPillGuess(frontImprint: 'N'),
      );
      expect(m.best, isNull);
      expect(m.autoCorrected, isFalse);
    });

    test('분할선 제거 보정 — AI가 H3로 읽어도 DB H분할선3(딜라트렌정12.5mg)과 일치', () {
      final m = matchAiPillGuess(
        _db,
        const AiPillGuess(frontImprint: 'H3', backImprint: 'BM', shape: '원형', form: '정제'),
      );
      expect(m.best, isNotNull);
      expect(m.best!.itemName, contains('딜라트렌정12.5'));
      expect(m.autoCorrected, isFalse, reason: '분할선 제거 정규화 매칭은 오인식 자동 보정이 아니다');
    });
  });

  // ───────────────────────────── 분할선 정규화 · 정렬 순위 단위 테스트 ─────────────────────────────

  group('v2.21 분할선 정규화 매칭 · 분할선 유무 정렬 우선순위', () {
    test('H3 + 분할선 -형 → 딜라트렌정12.5mg(H분할선3)이 결과에 포함되고 최상위', () {
      final res = searchLocalPillDb(_db, frontTxt: 'H3', line: '-형');
      expect(res.totalCount, greaterThan(0));
      final idx = res.items.indexWhere((it) => it.itemName.contains('딜라트렌정12.5'));
      expect(idx, greaterThanOrEqualTo(0), reason: 'H3로 H분할선3 약이 검색되어야 한다');
      expect(res.items[idx].printFront, 'B분할선M');
      expect(res.items[idx].printBack, 'H분할선3');
      expect(res.items[idx].matchedNote, contains('분할선 일치'));
      expect(idx, 0, reason: '분할선 -형 선택 시 분할선 포함 약이 최상위');
    });

    test('분할선 있음 선택(-형) → DB 각인에 분할선 포함 약이 순수 H3보다 상위', () {
      final res = searchLocalPillDb(_db, frontTxt: 'H3', line: '-형');
      final dilated = res.items.indexWhere((it) => it.itemName.contains('딜라트렌정12.5'));
      final pureH3 = res.items.indexWhere((it) => it.itemName.contains('듀카엘비정60/5'));
      expect(dilated, greaterThanOrEqualTo(0));
      expect(pureH3, greaterThanOrEqualTo(0));
      expect(dilated, lessThan(pureH3), reason: '분할선 -형 조건에서는 H분할선3이 순수 H3보다 위');

      // +형 선택도 동일 규칙: 분할선 포함 약이 먼저
      final plus = searchLocalPillDb(_db, frontTxt: 'H3', line: '+형');
      expect(plus.items.firstWhere((it) => it.itemName.contains('딜라트렌정12.5')).itemName,
          contains('딜라트렌정12.5'));
      final dIdx = plus.items.indexWhere((it) => it.itemName.contains('딜라트렌정12.5'));
      final pureIdx = plus.items.indexWhere((it) => it.itemName.contains('듀카엘비정60/5'));
      if (pureIdx >= 0) {
        expect(dIdx, lessThan(pureIdx), reason: '분할선 +형 조건에서도 분할선 포함 약이 상위');
      }
    });

    test('분할선 미선택 → 순수 각인 일치(H3)가 분할선 제거 보정 일치(H분할선3)보다 상위', () {
      final res = searchLocalPillDb(_db, frontTxt: 'H3');
      final dilated = res.items.indexWhere((it) => it.itemName.contains('딜라트렌정12.5'));
      final pureH3 = res.items.indexWhere((it) => it.itemName.contains('듀카엘비정60/5'));
      expect(dilated, greaterThanOrEqualTo(0), reason: '미선택에서도 H분할선3은 결과에 포함(하위 순위)');
      expect(pureH3, greaterThanOrEqualTo(0));
      expect(pureH3, lessThan(dilated), reason: '미선택에서는 순수 H3이 H분할선3보다 위');
    });

    test('분할선 없음 → 순수 각인 일치(H3)가 분할선 제거 보정 일치(H분할선3)보다 상위', () {
      final res = searchLocalPillDb(_db, frontTxt: 'H3', line: '없음');
      final dilated = res.items.indexWhere((it) => it.itemName.contains('딜라트렌정12.5'));
      final pureH3 = res.items.indexWhere((it) => it.itemName.contains('듀카엘비정60/5'));
      expect(dilated, greaterThanOrEqualTo(0));
      expect(pureH3, greaterThanOrEqualTo(0));
      expect(pureH3, lessThan(dilated), reason: '분할선 없음에서는 순수 H3이 H분할선3보다 위');
    });

    test('앞 H3 + 뒤 BM + 분할선 -형 → 딜라트렌정12.5mg이 1순위', () {
      final res = searchLocalPillDb(_db, frontTxt: 'H3', backTxt: 'BM', line: '-형');
      expect(res.items, isNotEmpty);
      expect(res.items.first.itemName, contains('딜라트렌정12.5'));
      expect(res.items.first.printFront, 'B분할선M');
      expect(res.items.first.printBack, 'H분할선3');
    });
  });

  // ───────────────────────────── 낱알 1정 AI 자동 보정 위젯 ─────────────────────────────

  group('v2.21 낱알 1정 — AI 오인식 자동 보정 배지', () {
    testWidgets('AI가 NVR로 읽어도 합성 DB의 HVR을 자동 보정 매칭 → 결과 상단 배지 · amber 확신도', (tester) async {
      final client = _FakeClient()
        ..singleResult = const AiSinglePillResult(
          frontImprint: 'NVR',
          backImprint: '10',
          shape: '원형',
          color: '하양',
          form: '정제',
          confidence: 0.88,
          note: '각인 흐림',
        );
      final picker = _FakePicker()..cameraImage = ScanImage(bytes: _whitePng16(), mimeType: 'image/png');
      await _pumpShell(tester, db: _hvrDb(), client: client, picker: picker, size: const Size(412, 2400));

      await _tap(tester, find.byKey(const Key('search-ai-camera')));
      await _pumpUntil(tester, () => find.byKey(const Key('search-ai-result')).evaluate().isNotEmpty);
      await _settle(tester);

      expect(client.singleCalls, 3, reason: 'v2.23: 합성 DB에 원래 각인 0건(저신뢰) → 자동 재판독 2회 추가(최대 3회 다수결)');
      // 입력칸에는 AI가 읽은 원래 각인이 그대로 남는다
      expect(tester.widget<TextField>(find.byKey(const Key('search-front-field'))).controller!.text, 'NVR');
      expect(tester.widget<TextField>(find.byKey(const Key('search-back-field'))).controller!.text, '10');

      // 결과 상단 자동 보정 배지
      final banner = find.byKey(const Key('search-ai-auto-correct'));
      expect(banner, findsOneWidget);
      expect(find.text('오인식 자동 보정: NVR → HVR'), findsOneWidget);
      expect(find.descendant(of: banner, matching: find.byIcon(Icons.manage_search_rounded)), findsOneWidget);
      // AI 카드 요약에도 보정 안내
      expect(find.textContaining('오인식 자동 보정: NVR → HVR'), findsWidgets);
      // 1탭 유사 각인 칩 박스는 자동 보정 결과에서는 표시하지 않는다
      expect(find.byKey(const Key('imprint-suggestion-box')), findsNothing);
      // 자동 보정 결과는 확정(green)이 아닌 amber
      expect(find.textContaining('오인식 자동 보정 일치 1건'), findsOneWidget);

      await tester.ensureVisible(find.byKey(const Key('imprint-result-0')));
      await _settle(tester, 250);
      final card = tester.widget<PillResultCard>(find.byKey(const Key('imprint-result-0')));
      expect(card.item.itemName, '테스트에이치정');
      expect(card.item.printFront, 'HVR');
      expect(card.item.printBack, '10');
      _expectNoEmoji(tester, '낱알 1정 자동 보정 배지');
      expect(tester.takeException(), isNull);
    });

    testWidgets('320×568 다크 — 자동 보정 배지 오버플로 없음', (tester) async {
      final client = _FakeClient()
        ..singleResult = const AiSinglePillResult(
          frontImprint: 'NVR',
          backImprint: '10',
          shape: '원형',
          color: '하양',
          form: '정제',
        );
      final picker = _FakePicker()..cameraImage = ScanImage(bytes: _whitePng16(), mimeType: 'image/png');
      await _pumpShell(
        tester,
        db: _hvrDb(),
        client: client,
        picker: picker,
        size: const Size(320, 568),
        dark: true,
      );

      await _tap(tester, find.byKey(const Key('search-ai-camera')));
      await _pumpUntil(tester, () => find.byKey(const Key('search-ai-result')).evaluate().isNotEmpty);
      await _settle(tester);
      expect(tester.takeException(), isNull, reason: '320×568 자동 보정 배지 오버플로 없음');

      var scrolls = 0;
      while (find.byKey(const Key('search-ai-auto-correct')).evaluate().isEmpty && scrolls < 14) {
        await tester.dragFrom(const Offset(160, 380), const Offset(0, -260));
        await _settle(tester, 250);
        scrolls++;
      }
      expect(find.byKey(const Key('search-ai-auto-correct')), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const Key('search-ai-auto-correct')),
          matching: find.text('오인식 자동 보정: NVR → HVR'),
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      _expectNoEmoji(tester, '낱알 1정 자동 보정 320 다크');
    });
  });

  // ───────────────────────────── 다중 스캔 AI 자동 보정 위젯 ─────────────────────────────

  group('v2.21 다중 스캔 — AI 오인식 자동 보정 배지', () {
    testWidgets('AI가 NVR로 읽은 알약 → 자동 보정 HVR 매칭 · 결과 카드 배지 · 1순위 안내', (tester) async {
      final client = _FakeClient()
        ..multiResult = const AiMultiPillResult(
          pills: [
            AiPillGuess(
              frontImprint: 'NVR',
              backImprint: '10',
              shape: '원형',
              color: '하양',
              form: '정제',
              confidence: 0.9,
            ),
          ],
          note: '1정 확인',
        );
      final picker = _FakePicker()..cameraImage = ScanImage(bytes: _whitePng16(), mimeType: 'image/png');
      await _pumpShell(
        tester,
        db: _hvrDb(),
        client: client,
        picker: picker,
        tab: AppTab.multiScan,
        size: const Size(412, 2200),
      );

      await _tap(tester, find.byKey(const Key('multi-ai-front-camera')));
      await _tap(tester, find.byKey(const Key('multi-ai-run')));
      await _pumpUntil(tester, () => find.byKey(const Key('multi-ai-result-card')).evaluate().isNotEmpty);
      await _settle(tester);

      expect(client.multiCalls, 3, reason: 'v2.23: 합성 DB에 원래 각인 0건(저신뢰) → 자동 재판독 2회 추가(최대 3회 다수결)');
      expect(find.byKey(const Key('multi-ai-result-card')), findsOneWidget);
      final banner = find.byKey(const Key('multi-ai-auto-correct-0'));
      expect(banner, findsOneWidget);
      expect(find.text('오인식 자동 보정: NVR → HVR'), findsOneWidget);
      expect(find.textContaining('자동 보정 NVR → HVR'), findsOneWidget);
      final card = tester.widget<PillResultCard>(find.byKey(const Key('multi-ai-result-0-0')));
      expect(card.item.itemName, '테스트에이치정');
      expect(card.item.printFront, 'HVR');
      _expectNoEmoji(tester, '다중 스캔 자동 보정 배지');
      expect(tester.takeException(), isNull);
    });

    testWidgets('320×568 다크 — 다중 스캔 자동 보정 배지 오버플로 없음', (tester) async {
      final client = _FakeClient()
        ..multiResult = const AiMultiPillResult(
          pills: [
            AiPillGuess(frontImprint: 'NVR', backImprint: '10', shape: '원형', color: '하양', form: '정제'),
          ],
        );
      final picker = _FakePicker()..cameraImage = ScanImage(bytes: _whitePng16(), mimeType: 'image/png');
      await _pumpShell(
        tester,
        db: _hvrDb(),
        client: client,
        picker: picker,
        tab: AppTab.multiScan,
        size: const Size(320, 568),
        dark: true,
      );

      await _tap(tester, find.byKey(const Key('multi-ai-front-camera')));
      await _tap(tester, find.byKey(const Key('multi-ai-run')));
      await _pumpUntil(tester, () => find.byKey(const Key('multi-ai-result-card')).evaluate().isNotEmpty);
      await _settle(tester);

      var scrolls = 0;
      while (find.byKey(const Key('multi-ai-auto-correct-0')).evaluate().isEmpty && scrolls < 14) {
        await tester.dragFrom(const Offset(160, 380), const Offset(0, -260));
        await _settle(tester, 250);
        scrolls++;
      }
      expect(find.byKey(const Key('multi-ai-auto-correct-0')), findsOneWidget);
      expect(find.text('오인식 자동 보정: NVR → HVR'), findsOneWidget);
      expect(tester.takeException(), isNull);
      _expectNoEmoji(tester, '다중 스캔 자동 보정 320 다크');
    });
  });

  // ───────────────────────────── 실제 앱 위젯 — H3 + 분할선 -형 ─────────────────────────────

  group('v2.21 실제 앱 — H3 + 분할선 -형 검색', () {
    testWidgets('H3 입력 + 분할선 -형 선택 → 딜라트렌정 12.5mg(H분할선3)이 결과에 포함·최상위', (tester) async {
      await _pumpHome(tester, size: const Size(412, 1500));
      await tester.enterText(find.byKey(const Key('search-front-field')), 'H3');
      await _settle(tester, 250);

      // 분할선 필터 → '-형' 선택
      await _tap(tester, find.byKey(const Key('filter-line')));
      final minusOption = find.descendant(of: find.byType(BottomSheet), matching: find.text('-형'));
      expect(minusOption, findsOneWidget);
      await tester.ensureVisible(minusOption);
      await tester.pump(const Duration(milliseconds: 120));
      await tester.tap(minusOption);
      await _settle(tester, 500);

      expect(
        find.descendant(of: find.byKey(const Key('filter-line')), matching: find.text('-형')),
        findsOneWidget,
      );

      await _tap(tester, find.byKey(const Key('search-submit')));
      await _settle(tester, 600);

      // v2.24 — 대조 조건 요약은 (?) 툴팁으로 이동했다.
      final summaryTip = tester.widget<Tooltip>(find.byKey(const Key('result-condition-info')));
      expect(summaryTip.message, contains('앞 각인 H3'));
      expect(summaryTip.message, contains('분할선 -형'));
      // 결과 첫 카드가 딜라트렌정 12.5mg
      await tester.ensureVisible(find.byKey(const Key('imprint-result-0')));
      final firstCard = tester.widget<PillResultCard>(find.byKey(const Key('imprint-result-0')));
      expect(firstCard.item.itemName, contains('딜라트렌정12.5'));
      expect(firstCard.item.printFront, 'B분할선M');
      expect(firstCard.item.printBack, 'H분할선3');

      // 스크롤하며 결과 목록 전체에 딜라트렌정 12.5mg이 포함되었는지 확인
      var found = false;
      for (var s = 0; s < 6; s++) {
        for (final c in tester.widgetList<PillResultCard>(find.byType(PillResultCard))) {
          if (c.item.itemName.contains('딜라트렌정12.5')) found = true;
        }
        if (found) break;
        await tester.dragFrom(const Offset(200, 600), const Offset(0, -600));
        await _settle(tester, 250);
      }
      expect(found, isTrue);
      _expectNoEmoji(tester, 'H3 + 분할선 -형 결과');
      expect(tester.takeException(), isNull);
    });

    testWidgets('실제 앱 — 분할선 미선택 H3 검색에서는 순수 H3(듀카엘비정)이 딜라트렌(H분할선3)보다 위', (tester) async {
      await _pumpHome(tester, size: const Size(412, 1500));
      await tester.enterText(find.byKey(const Key('search-front-field')), 'H3');
      await _settle(tester, 250);
      await _tap(tester, find.byKey(const Key('search-submit')));
      await _settle(tester, 600);

      // v2.24 — nameLen(짧은 이름 우선) 제거로 순수 H3 중 DB 순서(세비듀오에이치씨티정, 뒤면 H3)가 맨 앞에 온다.
      // 의도: '분할선 제거 보정 일치(H분할선3)'보다 순수 H3 일치가 항상 위에 온다.
      final firstCard = tester.widget<PillResultCard>(find.byKey(const Key('imprint-result-0')));
      expect(
        firstCard.item.printFront == 'H3' || firstCard.item.printBack == 'H3',
        isTrue,
        reason: '분할선 미선택에서는 순수 H3 일치가 먼저',
      );
      final cards = tester.widgetList<PillResultCard>(find.byType(PillResultCard)).toList();
      final pureIdx = cards.indexWhere((c) => c.item.itemName.contains('듀카엘비정60/5'));
      final dilatedIdx = cards.indexWhere((c) => c.item.itemName.contains('딜라트렌정12.5'));
      expect(pureIdx, greaterThanOrEqualTo(0));
      expect(dilatedIdx, greaterThan(pureIdx), reason: '순수 H3(듀카엘비)이 H분할선3(딜라트렌)보다 위');
      expect(tester.takeException(), isNull);
    });
  });
}
