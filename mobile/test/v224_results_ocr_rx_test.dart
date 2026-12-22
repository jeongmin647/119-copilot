// 119 약물스캔 — v2.24 후보 2열 그리드·상태 라벨 3종·촬영 가이드·각인 없음 amber·모름 행·
//   부분점수 소프트 매칭·동점 정렬 보정·온디바이스 OCR 교차검증·처방전 4중 대조·문구 다이어트 테스트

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
import '../lib/core/confirmed_pill_store.dart';
import '../lib/core/guidelines_data.dart';
import '../lib/core/imprint_ocr.dart';
import '../lib/core/pill_engine.dart';
import '../lib/core/recent_pills_store.dart';
import '../lib/core/theme_store.dart';
import '../lib/main.dart';
import '../lib/screens/app_shell.dart';
import '../lib/screens/home_screen.dart';
import '../lib/screens/pill_detail_sheet.dart';
import '../lib/widgets/ai_scan_card.dart';
import '../lib/widgets/common.dart';

late List<PillItem> _db;

const String _whitePng16B64 =
    'iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAIAAACQkWg2AAAAGUlEQVR4nGP8//8/AymAiSTVoxpGNQwpDQBVbQMdPVIhQwAAAABJRU5ErkJggg==';
Uint8List _whitePng16() => Uint8List.fromList(base64Decode(_whitePng16B64));

PillItem _pill({
  required String name,
  String front = '',
  String back = '',
  String color = '하양',
  String color2 = '',
  String shape = '원형',
  String form = '필름코팅정',
  String lineFront = '',
  String lineBack = '',
}) {
  return PillItem.fromJson({
    'ITEM_SEQ': name,
    'ITEM_NAME': name,
    'PRINT_FRONT': front,
    'PRINT_BACK': back,
    'COLOR_CLASS1': color,
    'COLOR_CLASS2': color2,
    'CLASS_NAME': '기타',
    'DRUG_SHAPE': shape,
    'CHART': '$color $color2 $shape',
    'FORM_CODE_NAME': form,
    'ITEM_IMAGE': '',
    'LINE_FRONT': lineFront,
    'LINE_BACK': lineBack,
  });
}

List<PillItem> _rxDb() => [
  _pill(name: '플라빅스정75밀리그램(클로피도그렐황산염)', front: '75', back: '1171', color: '분홍', shape: '원형', form: '정제'),
  _pill(name: '타이레놀정500밀리그램(아세트아미노펜)', front: 'TYL', back: '500', color: '하양', shape: '장방형', form: '정제'),
  _pill(name: '노바스크정5밀리그램(암로디핀베실산염)', front: 'AML', back: '5', color: '하양', shape: '팔각형', form: '정제'),
];

class _FakeClient implements AiVisionClient {
  int singleCalls = 0;
  int multiCalls = 0;
  int rxCalls = 0;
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
    rxCalls++;
    return rxResult;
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

class _FakeOcrReader implements ImprintOcrReader {
  String text;
  int calls = 0;
  _FakeOcrReader(this.text);

  @override
  Future<ImprintOcrResult?> readImprint(Uint8List imageBytes) async {
    calls++;
    return ImprintOcrResult(text: text, imprint: ocrImprintTokens(text).join(' '));
  }
}

final List<File> _tmpFiles = [];

File _tmpFile(String tag) {
  final f = File(
    '${Directory.systemTemp.path}${Platform.pathSeparator}pillscan_v224_${tag}_${DateTime.now().microsecondsSinceEpoch}.json',
  );
  _tmpFiles.add(f);
  return f;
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

Future<void> _pumpUntil(WidgetTester tester, bool Function() ready, {int tries = 160}) async {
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

Future<ConfirmedPillStore> _pumpShell(
  WidgetTester tester, {
  required List<PillItem> db,
  required AiVisionClient client,
  required ScanImagePicker picker,
  ImprintOcrReader? ocrReader,
  AppTab tab = AppTab.singlePill,
  Size size = const Size(412, 1800),
  bool dark = false,
  ConfirmedPillStore? confirmedStore,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final store = AiSettingsStore(file: _tmpFile('ai_settings'));
  await store.save(const AiSettings(geminiApiKey: 'TEST_KEY'));
  final backup = _tmpFile('bm_backup');
  final cstore = confirmedStore ?? ConfirmedPillStore.memory();
  await tester.pumpWidget(
    AiScope(
      store: store,
      client: client,
      picker: picker,
      ocrReader: ocrReader,
      child: BookmarkScope(
        store: BookmarkStore(backupFile: backup),
        child: ConfirmedPillsScope(
          store: cstore,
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
    ),
  );
  await _settle(tester, 500);
  return cstore;
}

Future<ConfirmedPillStore> _pumpHome(
  WidgetTester tester, {
  Size size = const Size(412, 1500),
  ConfirmedPillStore? confirmedStore,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final cstore = confirmedStore ?? ConfirmedPillStore.memory();
  await tester.pumpWidget(PillScanApp(
    splashDuration: Duration.zero,
    recentStore: RecentPillsStore.memory(),
    themeStore: ThemeStore.memory(),
    confirmedStore: cstore,
  ));
  await _waitFor(tester, find.byType(HomeScreen));
  await _tap(tester, find.byKey(const Key('home-card-single')));
  return cstore;
}

void main() {
  setUpAll(() {
    _db = decodePillDbGz(File('assets/pills_db.json.gz').readAsBytesSync());
  });

  tearDownAll(() {
    for (final f in _tmpFiles) {
      try {
        if (f.existsSync()) f.deleteSync();
      } catch (_) {}
    }
    _tmpFiles.clear();
  });

  // ───────────────────────────── 부분점수 · 동점 정렬 (단위) ─────────────────────────────

  group('v2.24 부분점수(소프트 매칭) · 동점 정렬 보정', () {
    test('calcSoftMatchScore — 색·모양·제형 각 1점 + AI 확신도 가산(0.85↑ +2 · 0.60↑ +1)', () {
      expect(calcSoftMatchScore(visualHits: 0, aiConfidence: null), 0);
      expect(calcSoftMatchScore(visualHits: 2, aiConfidence: 0.4), 2);
      expect(calcSoftMatchScore(visualHits: 2, aiConfidence: 0.65), 3);
      expect(calcSoftMatchScore(visualHits: 2, aiConfidence: 0.9), 4);
      expect(calcSoftMatchScore(visualHits: 1, aiConfidence: 1.0), 3);
    });

    test('엄격 일치 실패 시 외형 항목이 더 맞는 후보(부분점수 높음)가 1순위', () {
      final db = [
        _pill(name: '가나다정', front: 'XYZ1', color: '하양', shape: '원형', form: '정제'),
        _pill(name: '라마바정', front: 'XYZ1', color: '하양', shape: '타원형', form: '정제'),
      ];
      // 분홍(둘 다 불일치) → 엄격 일치 0건. 라마바정: 모양+제형 2점, 가나다정: 제형 1점.
      final res = searchLocalPillDb(db, frontTxt: 'XYZ1', color: '분홍', shape: '타원형', form: '정제');
      expect(res.isStrictMatch, isFalse);
      expect(res.items.first.itemName, '라마바정');

      // AI 확신도 가산은 순위를 뒤집지 않고 같은 순서를 유지한다.
      final resHigh = searchLocalPillDb(
        db,
        frontTxt: 'XYZ1',
        color: '분홍',
        shape: '타원형',
        form: '정제',
        aiConfidence: 0.92,
      );
      expect(resHigh.items.first.itemName, '라마바정');
    });

    test('동점 정렬 보정 — 각인 일치 rank가 이름 유사도(nameHint)보다 위', () {
      final db = [
        _pill(name: '가나다라정', front: 'AB12', shape: '원형'), // 완전 일치 rank 0
        _pill(name: '테스트비정', front: 'AB1234', shape: '타원형'), // 접두 일치 rank 1 + 이름 힌트 일치
      ];
      final res = searchLocalPillDb(db, frontTxt: 'AB12', nameHint: '테스트비정');
      expect(res.items.first.itemName, '가나다라정', reason: '각인 완전 일치가 이름 힌트 일치보다 위');
    });

    test('동점 정렬 보정 — nameLen(짧은 이름 우선) 제거로 DB 순서를 유지', () {
      final db = [
        _pill(name: '아주아주긴이름의약품정', front: 'QQ1', shape: '원형'),
        _pill(name: '짧은정', front: 'QQ1', shape: '원형'),
      ];
      final res = searchLocalPillDb(db, frontTxt: 'QQ1');
      expect(res.items.first.itemName, '아주아주긴이름의약품정', reason: '이름 길이가 아니라 DB 순서');
    });
  });

  // ───────────────────────────── 각인 없음 amber · 상태 라벨 ─────────────────────────────

  group('v2.24 각인 없음 amber · 상태 라벨 3종', () {
    test('calcPillConfidence — 각인 없이 외형만 맞으면 amber + estimateOnly + 실물 대조 필수', () {
      final items = [_pill(name: '하양원형정', front: '', color: '하양', shape: '원형', form: '정제')];
      final conf = calcPillConfidence(
        items,
        1,
        frontClean: '',
        backClean: '',
        color: '하양',
        shape: '원형',
        form: '정제',
        isStrictMatch: true,
      );
      expect(conf.level, 'amber', reason: '각인을 못 읽었으면 green 금지');
      expect(conf.estimateOnly, isTrue);
      expect(conf.text, contains('모양·색만 추정'));
      expect(conf.text, contains('실물 대조 필수'));

      // 6건 이상이어도 red가 아니라 amber 추정 배지
      final many = [for (var i = 0; i < 8; i++) _pill(name: '하양원형정$i', front: '', color: '하양')];
      final confMany = calcPillConfidence(
        many,
        8,
        frontClean: '',
        backClean: '',
        color: '하양',
        isStrictMatch: true,
      );
      expect(confMany.level, 'amber');
      expect(confMany.estimateOnly, isTrue);
      expect(confMany.text, contains('모양·색만 추정'));
    });

    test('pillResultStatusLabel — 3종 라벨 문구', () {
      expect(pillResultStatusLabel(PillResultStatus.beforeSelect, candidateCount: 12), '후보 선택 전 12건');
      expect(pillResultStatusLabel(PillResultStatus.confirmed), '확인 완료');
      expect(pillResultStatusLabel(PillResultStatus.readFailed), '인식 실패 · 다시 촬영');
    });

    testWidgets('각인 없이 외형만 검색 → amber 추정 배지 · 상태 라벨은 후보 선택 전 N건', (tester) async {
      final db = [
        for (var i = 0; i < 6; i++)
          _pill(name: '하양원형정$i', front: 'K$i', color: '하양', shape: '원형', form: '정제'),
      ];
      final client = _FakeClient();
      final picker = _FakePicker();
      await _pumpShell(tester, db: db, client: client, picker: picker);

      // 색상 필터 → 하양 선택 (각인 없이 외형만)
      await _tap(tester, find.byKey(const Key('filter-color')));
      await _tap(tester, find.text('하양').last);
      await _tap(tester, find.byKey(const Key('search-submit')));

      final badge = tester.widget<ConfidenceBadge>(find.byType(ConfidenceBadge));
      expect(badge.confidence.level, 'amber');
      expect(badge.confidence.estimateOnly, isTrue);
      expect(find.textContaining('모양·색만 추정'), findsWidgets);
      expect(find.textContaining('실물 대조 필수'), findsWidgets);
      final status = tester.widget<Text>(
        find.descendant(of: find.byKey(const Key('result-status-label')), matching: find.byType(Text)),
      );
      expect(status.data, '후보 선택 전 6건');
      expect(tester.takeException(), isNull);
    });

    testWidgets('인식 실패(DB 0건) → 상태 라벨 인식 실패 · 다시 촬영', (tester) async {
      await _pumpHome(tester, size: const Size(412, 1600));
      await tester.enterText(find.byKey(const Key('search-front-field')), 'QAONLYZZ999');
      await _settle(tester, 150);
      await _tap(tester, find.byKey(const Key('search-submit')));

      final status = tester.widget<Text>(
        find.descendant(of: find.byKey(const Key('result-status-label')), matching: find.byType(Text)),
      );
      expect(status.data, '인식 실패 · 다시 촬영');
      expect(tester.takeException(), isNull);
    });

    testWidgets('AI가 각인을 못 읽으면 AI 카드 아래 상태 라벨 인식 실패 · 다시 촬영', (tester) async {
      final client = _FakeClient()..singleResult = const AiSinglePillResult(note: '각인 흐림');
      final picker = _FakePicker()..cameraImage = ScanImage(bytes: _whitePng16(), mimeType: 'image/png');
      await _pumpShell(
        tester,
        db: [_pill(name: '하양원형정', front: 'K1', color: '하양')],
        client: client,
        picker: picker,
      );
      await _tap(tester, find.byKey(const Key('search-ai-camera')));
      await _pumpUntil(tester, () => find.byKey(const Key('search-ai-status-label')).evaluate().isNotEmpty);
      await _settle(tester);
      final label = find.descendant(
        of: find.byKey(const Key('search-ai-status-label')),
        matching: find.byType(Text),
      );
      expect(tester.widget<Text>(label).data, '인식 실패 · 다시 촬영');
      expect(tester.takeException(), isNull);
    });
  });

  // ───────────────────────────── 후보 2열 그리드 · 확인 완료 ─────────────────────────────

  group('v2.24 후보 2열 그리드 · 확인 완료 로컬 기록', () {
    testWidgets('검색 결과가 2열 그리드(같은 줄에 카드 2개)로 표시되고 카드 정보는 사진·이름·짧은 칩', (tester) async {
      await _pumpHome(tester, size: const Size(412, 1600));
      await tester.enterText(find.byKey(const Key('search-front-field')), '75');
      await _settle(tester, 150);
      await _tap(tester, find.byKey(const Key('search-submit')));
      await _settle(tester, 300);

      final c0 = find.byKey(const Key('imprint-result-0'));
      final c1 = find.byKey(const Key('imprint-result-1'));
      expect(c0, findsOneWidget);
      expect(c1, findsOneWidget);
      final r0 = tester.getRect(c0);
      final r1 = tester.getRect(c1);
      expect(r0.top, moreOrLessEquals(r1.top, epsilon: 1.0), reason: '같은 줄(2열)');
      expect(r0.right, lessThanOrEqualTo(r1.left + 0.5), reason: '왼쪽·오른쪽 카드가 나란히');
      expect(tester.widget<PillResultCard>(c0).grid, isTrue);
      expect(find.byKey(const Key('imprint-result-grid')), findsOneWidget);
      // 카드 안에는 반복 라벨 없이 칩만
      expect(find.descendant(of: c0, matching: find.textContaining('자세히 보기')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('상태 라벨 전환 — 후보 선택 전 N건 → 상세 [이 약이 맞아요] → 확인 완료 · 로컬 JSON 기록', (tester) async {
      final file = _tmpFile('confirmed');
      final store = ConfirmedPillStore(file: file);
      await _pumpHome(tester, size: const Size(412, 1600), confirmedStore: store);
      await tester.enterText(find.byKey(const Key('search-front-field')), '75');
      await _settle(tester, 150);
      await _tap(tester, find.byKey(const Key('search-submit')));
      await _settle(tester, 300);

      final statusBefore = tester.widget<Text>(
        find.descendant(of: find.byKey(const Key('result-status-label')), matching: find.byType(Text)),
      );
      expect(statusBefore.data, startsWith('후보 선택 전 '));
      expect(statusBefore.data, endsWith('건'));

      await _tap(tester, find.byKey(const Key('imprint-result-0')));
      expect(find.byType(PillDetailSheet), findsOneWidget);
      final confirmBtn = find.byKey(const Key('detail-confirm-button'));
      expect(confirmBtn, findsOneWidget);
      expect(find.descendant(of: confirmBtn, matching: find.text('이 약이 맞아요')), findsOneWidget);
      await _tap(tester, confirmBtn);
      expect(find.descendant(of: confirmBtn, matching: find.text('확인 완료')), findsOneWidget);
      expect(store.count, 1);
      expect(store.items.first.confirmedAt, isNotEmpty);

      // 로컬 JSON 기록 — 사진 없음 · 항목 저장
      final decoded = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
      expect(decoded['photo_saved'], isFalse);
      final records = decoded['records'] as List;
      expect(records.length, 1);
      expect((records.first as Map)['item']['ITEM_NAME'], isNotEmpty);

      // 시트를 닫으면 결과 화면 상태 라벨이 '확인 완료'
      await tester.tap(find.text('닫기'));
      await _settle(tester, 300);
      final statusAfter = tester.widget<Text>(
        find.descendant(of: find.byKey(const Key('result-status-label')), matching: find.byType(Text)),
      );
      expect(statusAfter.data, '확인 완료');
      expect(tester.takeException(), isNull);
    });

    test('ConfirmedPillStore — 신규 순 · 중복 맨 앞 이동 · 재로드 유지', () async {
      final file = _tmpFile('confirmed_unit');
      final store = ConfirmedPillStore(file: file);
      final a = _pill(name: '가정', front: 'A1');
      final b = _pill(name: '나정', front: 'B2');
      store.confirm(a, source: 'detail');
      store.confirm(b, source: 'detail');
      expect(store.isConfirmed(a), isTrue);
      expect(store.count, 2);
      expect(store.items.first.item.itemName, '나정');
      store.confirm(a);
      expect(store.items.first.item.itemName, '가정');
      final reloaded = ConfirmedPillStore(file: file);
      await reloaded.load();
      expect(reloaded.count, 2);
      expect(reloaded.isConfirmed(b), isTrue);
    });
  });

  // ───────────────────────────── 촬영 가이드 오버레이 ─────────────────────────────

  group('v2.24 촬영 가이드 오버레이', () {
    testWidgets('사진 선택 전 점선 가이드 원·프레임 + 1줄 안내 · 사진을 고르면 가이드 사라짐', (tester) async {
      final client = _FakeClient()
        ..singleResult = const AiSinglePillResult(
          frontImprint: '75',
          backImprint: '1171',
          shape: '원형',
          color: '분홍',
          form: '정제',
          line: '없음',
        );
      final picker = _FakePicker()..cameraImage = ScanImage(bytes: _whitePng16(), mimeType: 'image/png');
      await _pumpShell(
        tester,
        db: [_pill(name: '플라빅스정75밀리그램', front: '75', back: '1171', color: '분홍', shape: '원형', form: '정제')],
        client: client,
        picker: picker,
      );
      expect(find.byKey(const Key('search-ai-guide')), findsOneWidget);
      expect(find.byKey(const Key('search-ai-guide-frame')), findsOneWidget);
      expect(find.byKey(const Key('search-ai-guide-circle')), findsOneWidget);
      expect(find.text(aiPhotoTipLine), findsOneWidget);
      expect(aiPhotoTipLine, contains('가로 절반 이상'));
      expect(aiPhotoTipLine, contains('각인에 초점'));

      // 다중 스캔 탭에도 같은 가이드
      await _tap(tester, find.byKey(const Key('tab-multi')));
      expect(find.byKey(const Key('multi-ai-guide')), findsOneWidget);
      expect(find.byKey(const Key('multi-ai-guide-circle')), findsOneWidget);

      // 낱알 탭으로 돌아와 사진 촬영 → 가이드 숨김
      await _tap(tester, find.byKey(const Key('tab-single')));
      await _tap(tester, find.byKey(const Key('search-ai-camera')));
      await _pumpUntil(tester, () => find.byKey(const Key('search-ai-result')).evaluate().isNotEmpty);
      await _settle(tester);
      expect(find.byKey(const Key('search-ai-guide')), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  // ───────────────────────────── 온디바이스 OCR 교차검증 ─────────────────────────────

  group('v2.25 온디바이스 OCR 교차검증', () {
    test('crossCheckImprintOcr — 다르면 경고 문구 · 같으면 통과 · 비면 null', () {
      final mismatch = crossCheckImprintOcr(ocrText: 'NVR', aiFrontImprint: 'HVR');
      expect(mismatch, isNotNull);
      expect(mismatch!.mismatch, isTrue);
      expect(mismatch.warning, '기기 판독: NVR / AI 판독: HVR');

      final same = crossCheckImprintOcr(ocrText: 'HVR', aiFrontImprint: 'HVR');
      expect(same, isNotNull);
      expect(same!.mismatch, isFalse);

      final backMatch = crossCheckImprintOcr(ocrText: '1171', aiFrontImprint: '75', aiBackImprint: '1171');
      expect(backMatch!.mismatch, isFalse);

      expect(crossCheckImprintOcr(ocrText: 'HVR', aiFrontImprint: ''), isNull);
      expect(crossCheckImprintOcr(ocrText: '', aiFrontImprint: 'HVR'), isNull);
      expect(ocrImprintTokens('119 약물 HVR 1171'), containsAll(['HVR', '1171']));
    });

    testWidgets('AI 판독과 기기 판독이 다르면 amber 경고(기기 판독: NVR / AI 판독: HVR) · 검색 조건은 AI 값 유지', (tester) async {
      final db = [
        _pill(name: '에이치브이알정', front: 'HVR', back: '10', color: '하양', shape: '원형', form: '정제'),
        _pill(name: '엔브이알정', front: 'NVR', back: '10', color: '하양', shape: '원형', form: '정제'),
      ];
      final client = _FakeClient()
        ..singleResult = const AiSinglePillResult(
          frontImprint: 'HVR',
          backImprint: '10',
          shape: '원형',
          color: '하양',
          form: '정제',
          line: '없음',
          confidence: 0.9,
        );
      final picker = _FakePicker()..cameraImage = ScanImage(bytes: _whitePng16(), mimeType: 'image/png');
      final ocr = _FakeOcrReader('NVR');
      await _pumpShell(tester, db: db, client: client, picker: picker, ocrReader: ocr);

      await _tap(tester, find.byKey(const Key('search-ai-camera')));
      await _pumpUntil(tester, () => find.byKey(const Key('search-ai-result')).evaluate().isNotEmpty);
      await _settle(tester);

      expect(ocr.calls, 1);
      expect(find.byKey(const Key('search-ai-ocr-warning')), findsOneWidget);
      expect(find.text('기기 판독: NVR / AI 판독: HVR'), findsOneWidget);
      // OCR 결과로 후보를 좁히지 않는다 — AI가 읽은 HVR 후보가 그대로 나온다
      final card = tester.widget<PillResultCard>(find.byKey(const Key('imprint-result-0')));
      expect(card.item.itemName, '에이치브이알정');
      expect(tester.takeException(), isNull);
    });

    testWidgets('AI 판독과 기기 판독이 같으면 경고 표시 없음', (tester) async {
      final db = [_pill(name: '에이치브이알정', front: 'HVR', back: '10', color: '하양', shape: '원형', form: '정제')];
      final client = _FakeClient()
        ..singleResult = const AiSinglePillResult(
          frontImprint: 'HVR',
          backImprint: '10',
          shape: '원형',
          color: '하양',
          form: '정제',
          line: '없음',
        );
      final picker = _FakePicker()..cameraImage = ScanImage(bytes: _whitePng16(), mimeType: 'image/png');
      final ocr = _FakeOcrReader('HVR');
      await _pumpShell(tester, db: db, client: client, picker: picker, ocrReader: ocr);

      await _tap(tester, find.byKey(const Key('search-ai-camera')));
      await _pumpUntil(tester, () => find.byKey(const Key('search-ai-result')).evaluate().isNotEmpty);
      await _settle(tester);

      expect(ocr.calls, 1);
      expect(find.byKey(const Key('search-ai-ocr-warning')), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  // ───────────────────────────── 처방전 · 약봉투 4중 대조 ─────────────────────────────

  group('v2.24 약봉투·조제내역서 4중 대조', () {
    test('parseRxAiResponse — rows(구조화) · 모름 행 유지 · 9자리 EDI 코드만 인정 · barcode', () {
      final res = parseRxAiResponse('''
{
  "drug_names": ["타이레놀정500밀리그램"],
  "rows": [
    {"name": "타이레놀정500밀리그램", "edi_code": "123-456789", "ingredient": "아세트아미노펜", "strength": "500mg"},
    {"name": "모름"},
    {"name": "", "edi_code": "12"}
  ],
  "barcode": "8801234567890",
  "note": "3줄 판독"
}
''');
      expect(res.rows.length, 3);
      expect(res.rows[0].name, '타이레놀정500밀리그램');
      expect(res.rows[0].ediCode, '123456789');
      expect(res.rows[0].ingredient, '아세트아미노펜');
      expect(res.rows[0].strength, '500mg');
      expect(res.rows[1].isUnknown, isTrue);
      expect(res.rows[1].name, '모름');
      expect(res.rows[2].isUnknown, isTrue);
      expect(res.rows[2].ediCode, isEmpty, reason: '9자리가 아닌 코드는 버린다');
      expect(res.barcode, '8801234567890');
      expect(res.drugNames, ['타이레놀정500밀리그램']);

      // 이전 형식(drug_names만) 호환
      final legacy = parseRxAiResponse('{"drug_names":["노바스크정5밀리그램","모름"]}');
      expect(legacy.effectiveRows.length, 2);
      expect(legacy.effectiveRows[1].isUnknown, isTrue);
    });

    test('matchRxRows — 이름·성분(성분명+함량) 대조 · 경로 칩 · 모름 행은 대조하지 않음', () {
      final db = _rxDb();
      final res = AiRxResult(
        drugNames: const ['타이레놀정500밀리그램', '플라빅스정75밀리그램'],
        rows: const [
          RxRow(name: '타이레놀정500밀리그램', ingredient: '아세트아미노펜', strength: '500mg'),
          RxRow(name: '모름'),
          RxRow(name: '플라빅스정75밀리그램', ingredient: '아세트아미노펜', strength: '500mg', ediCode: '123456789'),
        ],
      );
      final matches = matchRxRows(db, res);
      expect(matches.length, 3);

      // ① 이름·성분 같은 후보 → 확인 필요 없음 · 두 경로 칩
      final m0 = matches[0];
      expect(m0.needsConfirmation, isFalse);
      expect(m0.best!.itemName, contains('타이레놀'));
      expect(m0.candidates.first.paths, containsAll(['이름 일치', '성분 일치']));

      // ② 모름 행 — 비슷한 이름으로 채우지 않고 빈 후보
      final m1 = matches[1];
      expect(m1.isUnknownRow, isTrue);
      expect(m1.candidates, isEmpty);
      expect(m1.best, isNull);

      // ③ 이름(플라빅스) vs 성분(아세트아미노펜→타이레놀) 불일치 → 둘 다 후보 · 확인 필요
      final m2 = matches[2];
      expect(m2.needsConfirmation, isTrue);
      expect(m2.candidates.length, greaterThanOrEqualTo(2));
      expect(m2.candidates[0].item.itemName, contains('플라빅스'));
      expect(m2.candidates[0].paths, [rxPathName]);
      expect(m2.candidates[1].item.itemName, contains('타이레놀'));
      expect(m2.candidates[1].paths, [rxPathIngredient]);
      expect(m2.row.ediCode, '123456789');
    });

    test('searchRxByIngredient — 함량이 다르면 성분이 같아도 맞지 않는다', () {
      final db = _rxDb();
      final ok = searchRxByIngredient(db, '아세트아미노펜', '500mg');
      expect(ok.items.map((e) => e.itemName).join(), contains('타이레놀'));
      final wrongDose = searchRxByIngredient(db, '아세트아미노펜', '250mg');
      expect(wrongDose.totalCount, 0);
      // 염 형태(베실산염)도 핵심 성분으로 맞춘다
      final salt = searchRxByIngredient(db, '암로디핀', '5밀리그램');
      expect(salt.items.map((e) => e.itemName).join(), contains('노바스크'));
    });

    testWidgets('처방전 결과 — 모름 행 · 코드/바코드 표시 · 경로 칩 · 확인 필요 둘 다 표시 · [AI로 스캔] 버튼', (tester) async {
      final client = _FakeClient()
        ..rxResult = const AiRxResult(
          drugNames: ['플라빅스정75밀리그램'],
          barcode: '8801234567890',
          rows: [
            RxRow(name: '플라빅스정75밀리그램', ingredient: '아세트아미노펜', strength: '500mg', ediCode: '123456789'),
            RxRow(name: '모름', isUnknown: true),
          ],
        );
      final picker = _FakePicker()..galleryImage = ScanImage(bytes: _whitePng16(), mimeType: 'image/png');
      await _pumpShell(tester, db: _rxDb(), client: client, picker: picker, tab: AppTab.prescription);

      // 문구 다이어트 — 버튼은 'AI로 스캔'
      await _tap(tester, find.byKey(const Key('rx-ai-gallery')));
      await _pumpUntil(tester, () => find.byKey(const Key('rx-live-preview')).evaluate().isNotEmpty);
      expect(find.text('AI로 스캔'), findsOneWidget);
      expect(find.text('가린 사진으로 AI 스캔'), findsNothing);

      await _tap(tester, find.byKey(const Key('rx-ai-run')));
      await _pumpUntil(tester, () => find.byKey(const Key('rx-ai-result-card')).evaluate().isNotEmpty);
      await _settle(tester);

      // 타이틀 · 바코드(미대조) · 상태 라벨
      expect(find.byKey(const Key('rx-ai-result-title')), findsOneWidget);
      expect(find.textContaining('약봉투 판독 · 2줄 · 일치 1 · 모름 1'), findsOneWidget);
      expect(find.byKey(const Key('rx-barcode-chip')), findsOneWidget);
      expect(find.textContaining('읽힌 코드: 8801234567890 (미대조)'), findsOneWidget);
      expect(find.byKey(const Key('rx-result-status-label')), findsOneWidget);

      // 첫 줄: 코드 인식 · 확인 필요 · 후보 2건(이름 일치 / 성분 일치) 모두 표시
      expect(find.textContaining('코드 123456789 (미대조)'), findsOneWidget);
      expect(find.byKey(const Key('rx-needs-confirm-0')), findsOneWidget);
      expect(find.text('확인 필요'), findsOneWidget);
      expect(find.byKey(const Key('rx-result-0')), findsOneWidget);
      expect(find.byKey(const Key('rx-cand-0-1')), findsOneWidget);
      final card0 = tester.widget<PillResultCard>(find.byKey(const Key('rx-result-0')));
      final card1 = tester.widget<PillResultCard>(find.byKey(const Key('rx-cand-0-1')));
      expect(card0.pathLabels, contains('이름 일치'));
      expect(card1.pathLabels, contains('성분 일치'));
      expect(card0.item.itemName, contains('플라빅스'));
      expect(card1.item.itemName, contains('타이레놀'));

      // 둘째 줄: 모름 행 — 비슷한 이름으로 채우지 않는다
      expect(find.byKey(const Key('rx-unknown-row-1')), findsOneWidget);
      expect(find.text('모름'), findsOneWidget);
      expect(find.byKey(const Key('rx-nomatch-1')), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  // ───────────────────────────── 문구 다이어트 · 360×800 첫 화면 ─────────────────────────────

  group('v2.24 문구 다이어트 · 360×800 첫 화면', () {
    testWidgets('360×800 라이트 — 첫 화면에 사진 버튼·검색 결과 카드가 스크롤 없이 보인다', (tester) async {
      await _pumpHome(tester, size: const Size(360, 800));
      expect(find.byKey(const Key('search-ai-camera')), findsOneWidget);
      expect(tester.getRect(find.byKey(const Key('search-ai-camera'))).bottom, lessThan(800));

      await tester.enterText(find.byKey(const Key('search-front-field')), '75');
      await _settle(tester, 150);
      await tester.ensureVisible(find.byKey(const Key('search-submit')));
      await _tap(tester, find.byKey(const Key('search-submit')));
      await _settle(tester, 350);

      // 결과 카드가 첫 화면(800px) 안에 보인다 — ensureVisible 스크롤에 기대지 않는다
      final firstCard = tester.getRect(find.byKey(const Key('imprint-result-0')));
      expect(firstCard.top, lessThan(800));
      expect(find.byKey(const Key('result-condition-info')), findsOneWidget);
      expect(find.text(resultDisclaimer), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('360×800 다크 — 처방전 탭·다중 스캔 탭 오버플로 없음 · 짧은 버튼 문구', (tester) async {
      final client = _FakeClient();
      final picker = _FakePicker()..galleryImage = ScanImage(bytes: _whitePng16(), mimeType: 'image/png');
      await _pumpShell(tester, db: _rxDb(), client: client, picker: picker, size: const Size(360, 800), dark: true);
      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('search-ai-guide')), findsOneWidget);

      await _tap(tester, find.byKey(const Key('tab-multi')));
      expect(find.byKey(const Key('multi-ai-guide-circle')), findsOneWidget);
      expect(find.text('비권장 기능 (보조용)'), findsOneWidget);
      expect(find.text('반사·겹침 있으면 낱알 1정으로'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await _tap(tester, find.byKey(const Key('tab-rx')));
      await _tap(tester, find.byKey(const Key('rx-ai-gallery')));
      await _pumpUntil(tester, () => find.byKey(const Key('rx-live-preview')).evaluate().isNotEmpty);
      expect(find.text('AI로 스캔'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('v2.26 360×800 다크 — prefix별 촬영 가이드 문구·아이콘 · 카드 전체 너비 가운데 정렬', (tester) async {
      final client = _FakeClient();
      final picker = _FakePicker()..galleryImage = ScanImage(bytes: _whitePng16(), mimeType: 'image/png');
      await _pumpShell(tester, db: _rxDb(), client: client, picker: picker, size: const Size(360, 800), dark: true);
      expect(tester.takeException(), isNull);

      // 낱알 1정 — 알약 아이콘 · 알약 문구 · 가운데 정렬
      expect(find.byKey(const Key('search-ai-guide')), findsOneWidget);
      expect(find.text(aiPhotoTipLine), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const Key('search-ai-guide-circle')),
          matching: find.byIcon(Icons.medication_rounded),
        ),
        findsOneWidget,
      );
      double dx(String cardKey, String innerKey) =>
          (tester.getCenter(find.byKey(Key(innerKey))).dx - tester.getCenter(find.byKey(Key(cardKey))).dx).abs();
      expect(dx('search-ai-scan-card', 'search-ai-guide-circle'), lessThan(1.0));
      expect(dx('search-ai-scan-card', 'search-ai-guide'), lessThan(1.0));

      // 다중 스캔 — 알약 아이콘 · 약포지 문구 · 가운데 정렬
      await _tap(tester, find.byKey(const Key('tab-multi')));
      expect(find.byKey(const Key('multi-ai-guide')), findsOneWidget);
      expect(find.text(aiMultiPhotoTipLine), findsOneWidget);
      expect(find.text(aiPhotoTipLine), findsNothing);
      expect(
        find.descendant(
          of: find.byKey(const Key('multi-ai-guide-circle')),
          matching: find.byIcon(Icons.medication_rounded),
        ),
        findsOneWidget,
      );
      expect(dx('multi-ai-scan-card', 'multi-ai-guide-circle'), lessThan(1.0));
      expect(dx('multi-ai-scan-card', 'multi-ai-guide'), lessThan(1.0));

      // 처방전 — 영수증 아이콘 · 처방전 문구 · 가운데 정렬
      await _tap(tester, find.byKey(const Key('tab-rx')));
      expect(find.byKey(const Key('rx-ai-guide')), findsOneWidget);
      expect(find.byKey(const Key('rx-ai-guide-frame')), findsOneWidget);
      expect(find.byKey(const Key('rx-ai-guide-circle')), findsOneWidget);
      expect(find.text(aiRxPhotoTipLine), findsOneWidget);
      expect(find.text(aiPhotoTipLine), findsNothing);
      expect(
        find.descendant(
          of: find.byKey(const Key('rx-ai-guide-circle')),
          matching: find.byIcon(Icons.receipt_long_rounded),
        ),
        findsOneWidget,
      );
      expect(dx('rx-ai-scan-card', 'rx-ai-guide-circle'), lessThan(1.0));
      expect(dx('rx-ai-scan-card', 'rx-ai-guide'), lessThan(1.0));

      // AI 스캔을 실행해 전송 사진 미리보기가 생기면 compact 안내도 처방전 문구 유지 · 가운데 정렬
      await _tap(tester, find.byKey(const Key('rx-ai-gallery')));
      await _pumpUntil(tester, () => find.byKey(const Key('rx-live-preview')).evaluate().isNotEmpty);
      await _tap(tester, find.byKey(const Key('rx-ai-run')));
      await _pumpUntil(tester, () => find.byKey(const Key('rx-ai-photo-tip')).evaluate().isNotEmpty);
      await _settle(tester);
      expect(find.byKey(const Key('rx-ai-guide')), findsNothing);
      expect(find.byKey(const Key('rx-ai-photo-tip')), findsOneWidget);
      expect(find.text(aiRxPhotoTipLine), findsOneWidget);
      expect(find.text(aiPhotoTipLine), findsNothing);
      expect(dx('rx-ai-scan-card', 'rx-ai-photo-tip'), lessThan(1.0));
      expect(tester.takeException(), isNull);
    });

    testWidgets('v2.26 320×568 — 3개 탭 촬영 가이드 1줄 · 오버플로 없음', (tester) async {
      final client = _FakeClient();
      final picker = _FakePicker();
      await _pumpShell(tester, db: _rxDb(), client: client, picker: picker, size: const Size(320, 568), dark: true);
      expect(find.text(aiPhotoTipLine), findsOneWidget);
      expect(tester.takeException(), isNull);

      await _tap(tester, find.byKey(const Key('tab-multi')));
      expect(find.text(aiMultiPhotoTipLine), findsOneWidget);
      expect(tester.takeException(), isNull);

      await _tap(tester, find.byKey(const Key('tab-rx')));
      expect(find.text(aiRxPhotoTipLine), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    test('resultDisclaimer — 하단 1줄 회색 고지로 축약', () {
      expect(resultDisclaimer, '참고용 · 최종 확인은 포장·처방전·성분 표기로');
    });
  });
}
