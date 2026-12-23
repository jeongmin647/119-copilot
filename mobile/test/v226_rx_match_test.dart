// 119 약물스캔 — v2.26 처방전 약품명 매칭 개선 테스트
//  · 영문 약자 ↔ 한글 표기 자동 변환 정규화 (PMS ↔ 피엠에스 · SK ↔ 에스케이 · KT&G ↔ 케이티앤지 등)
//  · 유사 이름 1글자 오독 보정 (정확 일치 0건일 때만 · 항상 '유사 이름 · 확인 필요' · 절대 '이름 일치' 아님)
//  · 용량(mg) 우선 정렬 · 용량 일치/불일치 구분
//  · v2.26 버전 · 릴리스 노트 · AI 처방전 프롬프트 영문 약자 판독 지침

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
import '../lib/core/pill_engine.dart';
import '../lib/screens/app_shell.dart';
import '../lib/screens/pill_detail_sheet.dart';

const String _whitePng16B64 =
    'iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAIAAACQkWg2AAAAGUlEQVR4nGP8//8/AymAiSTVoxpGNQwpDQBVbQMdPVIhQwAAAABJRU5ErkJggg==';
Uint8List _whitePng16() => Uint8List.fromList(base64Decode(_whitePng16B64));

class _FakeClient implements AiVisionClient {
  int rxCalls = 0;
  AiRxResult rxResult = const AiRxResult(drugNames: []);

  @override
  Future<AiSinglePillResult> analyzeSinglePill(
    AiSettings settings,
    Uint8List imageBytes, {
    String mimeType = 'image/jpeg',
    Uint8List? backImageBytes,
    String? backMimeType,
  }) async =>
      const AiSinglePillResult();

  @override
  Future<AiMultiPillResult> analyzeMultiplePills(
    AiSettings settings,
    Uint8List imageBytes, {
    String mimeType = 'image/jpeg',
    Uint8List? backImageBytes,
    String? backMimeType,
  }) async =>
      const AiMultiPillResult(pills: []);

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

final List<File> _tmpFiles = [];

File _tmpFile(String tag) {
  final f = File(
    '${Directory.systemTemp.path}${Platform.pathSeparator}pillscan_v226_${tag}_${DateTime.now().microsecondsSinceEpoch}.json',
  );
  _tmpFiles.add(f);
  return f;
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

Future<void> _pumpRxShell(
  WidgetTester tester, {
  required List<PillItem> db,
  required AiVisionClient client,
  required ScanImagePicker picker,
}) async {
  tester.view.physicalSize = const Size(412, 1800);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final store = AiSettingsStore(file: _tmpFile('ai_settings'));
  await store.save(const AiSettings(geminiApiKey: 'TEST_KEY'));
  await tester.pumpWidget(
    AiScope(
      store: store,
      client: client,
      picker: picker,
      child: BookmarkScope(
        store: BookmarkStore(backupFile: _tmpFile('bm_backup')),
        child: ConfirmedPillsScope(
          store: ConfirmedPillStore.memory(),
          child: MaterialApp(
            key: UniqueKey(),
            debugShowCheckedModeBanner: false,
            theme: buildAppTheme(Brightness.light),
            home: AppShell(
              db: db,
              initialTab: AppTab.prescription,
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
}

Future<void> _runRx(WidgetTester tester, _FakeClient client, _FakePicker picker) async {
  await _tap(tester, find.byKey(const Key('rx-ai-gallery')));
  await _pumpUntil(tester, () => find.byKey(const Key('rx-live-preview')).evaluate().isNotEmpty);
  await _tap(tester, find.byKey(const Key('rx-ai-run')));
  await _pumpUntil(tester, () => find.byKey(const Key('rx-ai-result-card')).evaluate().isNotEmpty);
  await _settle(tester);
  expect(client.rxCalls, 1);
  expect(picker.galleryImage, isNotNull);
}


late List<PillItem> _db;

PillItem _pill({
  required String name,
  String front = '',
  String back = '',
  String color = '하양',
  String shape = '원형',
  String form = '필름코팅정',
}) {
  return PillItem.fromJson({
    'ITEM_SEQ': name,
    'ITEM_NAME': name,
    'PRINT_FRONT': front,
    'PRINT_BACK': back,
    'COLOR_CLASS1': color,
    'COLOR_CLASS2': '',
    'CLASS_NAME': '기타',
    'DRUG_SHAPE': shape,
    'CHART': '$color $shape',
    'FORM_CODE_NAME': form,
    'ITEM_IMAGE': '',
    'LINE_FRONT': '',
    'LINE_BACK': '',
  });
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

  group('v2.26 영문 약자 ↔ 한글 표기 자동 변환 정규화', () {
    test('normalizeRxDrugName — 제약사 영문 이니셜을 한글 발음 표기로 변환한다', () {
      expect(normalizeRxDrugName('PMS리스페리돈정 0.5mg'), '피엠에스리스페리돈정0.5밀리그램');
      expect(normalizeRxDrugName('pms 리스페리돈정 0.5mg'), '피엠에스리스페리돈정0.5밀리그램');
      expect(normalizeRxDrugName('SK정5mg'), '에스케이정5밀리그램');
      expect(normalizeRxDrugName('JW정10mg'), '제이더블유정10밀리그램');
      expect(normalizeRxDrugName('HK정10mg'), '에이치케이정10밀리그램');
      expect(normalizeRxDrugName('LG정10mg'), '엘지정10밀리그램');
      expect(normalizeRxDrugName('GC정10mg'), '지씨정10밀리그램');
      expect(normalizeRxDrugName('CJ정10mg'), '씨제이정10밀리그램');
      expect(normalizeRxDrugName('GS정10mg'), '지에스정10밀리그램');
      expect(normalizeRxDrugName('KR정10mg'), '케이알정10밀리그램');
      expect(normalizeRxDrugName('DR정10mg'), '디알정10밀리그램');
      expect(normalizeRxDrugName('CKD정10mg'), '씨케이디정10밀리그램');
      expect(normalizeRxDrugName('KTG정10mg'), '케이티앤지정10밀리그램');
      expect(normalizeRxDrugName('KT&G정10mg'), '케이티앤지정10밀리그램');
      expect(normalizeRxDrugName('HD정10mg'), '에이치디정10밀리그램');
      expect(normalizeRxDrugName('DB정10mg'), '디비정10밀리그램');
      expect(normalizeRxDrugName('BN정10mg'), '비엔정10밀리그램');
      expect(normalizeRxDrugName('MS정10mg'), '엠에스정10밀리그램');
      expect(normalizeRxDrugName('CM정10mg'), '씨엠정10밀리그램');
    });

    test('rxCanonicalNameKey — 영문/한글 표기가 달라도 같은 정규 키가 된다', () {
      final k1 = rxCanonicalNameKey('PMS리스페리돈정 0.5mg');
      final k2 = rxCanonicalNameKey('pms 리스페리돈정 0.5mg');
      final k3 = rxCanonicalNameKey('피엠에스리스페리돈정0.5밀리그램');
      expect(k1, k2);
      expect(k1, k3);
      expect(rxCanonicalNameKey('KT&G정10mg'), rxCanonicalNameKey('케이티앤지정10밀리그램'));
      expect(rxCanonicalNameKey('에스케이정5mg'), rxCanonicalNameKey('SK정5mg'));
    });

    test('searchRxDrugName — PMS리스페리돈정 0.5mg / pms 리스페리돈정 0.5mg 정확 일치', () {
      for (final q in ['PMS리스페리돈정 0.5mg', 'pms 리스페리돈정 0.5mg']) {
        final res = searchRxDrugName(_db, q);
        expect(res.similarName, isFalse, reason: '$q 는 정확 일치여야 한다');
        expect(res.items, isNotEmpty, reason: q);
        expect(res.items.first.itemName, '피엠에스리스페리돈정0.5밀리그램(리스페리돈)', reason: q);
      }
    });

    test('AI 처방전 프롬프트에 영문 약자 정확 판독 지침이 들어 있다', () {
      final rx = buildAiRxPrompt();
      expect(rx, contains('영문 약자'));
      expect(rx, contains('PMS, JW, SK'));
      expect(rx, contains('한글/영문 혼용'));
    });
  });

  group('v2.26 유사 이름 1글자 오독 보정 (Fuzzy fallback)', () {
    test('피엠에스리스페라돈정 0.5mg → 피엠에스리스페리돈정0.5밀리그램 · 유사 이름 · 확인 필요', () {
      final row = const RxRow(name: '피엠에스리스페라돈정 0.5mg');
      final m = matchRxRow(_db, row);
      expect(m.best, isNotNull);
      expect(m.best!.itemName, '피엠에스리스페리돈정0.5밀리그램(리스페리돈)');
      expect(m.similarNameUsed, isTrue);
      expect(m.matchSource, rxMatchSourceSimilar);
      expect(m.candidates.first.paths, contains(rxPathSimilarName));
      expect(m.candidates.first.paths, isNot(contains(rxPathName)),
          reason: '유사 이름 보정 결과는 절대 이름 일치로 표시하지 않는다');
      expect(m.candidates.first.doseMatched, isTrue);
      expect(m.candidates.first.doseLabel, rxDoseMatch);
    });

    test('PMS리스페라돈정 0.5mg → 피엠에스리스페리돈정0.5밀리그램 · 유사 이름 · 확인 필요', () {
      final row = const RxRow(name: 'PMS리스페라돈정 0.5mg');
      final m = matchRxRow(_db, row);
      expect(m.best, isNotNull);
      expect(m.best!.itemName, '피엠에스리스페리돈정0.5밀리그램(리스페리돈)');
      expect(m.similarNameUsed, isTrue);
      expect(m.matchSource, rxMatchSourceSimilar);
      expect(m.candidates.first.paths, contains(rxPathSimilarName));
      expect(m.candidates.first.paths, isNot(contains(rxPathName)));
      // 3mg·2mg·1mg보다 0.5밀리그램이 최우선
      expect(m.result.items.first.itemName, contains('0.5밀리그램'));
      for (final it in m.result.items) {
        if (it.itemName.contains('밀리그램') && !it.itemName.contains('0.5밀리그램')) {
          fail('0.5mg 처방에 다른 용량(${it.itemName})이 후보로 나오면 안 된다');
        }
      }
    });

    test('유사 이름 보정은 정확 일치 0건일 때만 동작한다 — DB에 없는 이름은 비슷한 약으로 채우지 않는다', () {
      final res = searchRxDrugName(_db, '존재하지않는약품정');
      expect(res.totalCount, 0);
      expect(res.similarName, isFalse);
      final m = matchRxRow(_db, const RxRow(name: '존재하지않는약품정'));
      expect(m.best, isNull);
      expect(m.candidates, isEmpty);
      expect(m.similarNameUsed, isFalse);
    });

    test('길이 4자 미만 짧은 이름은 유사 이름 보정을 하지 않는다', () {
      // 3자 이하 이름은 보수적 조건(길이 4자 이상)으로 제외
      final res = searchRxDrugName(_db, '피마정');
      expect(res.similarName, isFalse);
    });
  });

  group('v2.26 용량(mg / mcg / g / %) 우선 정렬 · 강조', () {
    test('피마솔로정 30mg → 피마솔로정30밀리그램이 60밀리그램보다 우선(단독 또는 맨 앞)', () {
      final res = searchRxDrugName(_db, '피마솔로정 30mg');
      expect(res.items, isNotEmpty);
      expect(res.items.first.itemName, contains('피마솔로정30밀리그램'));
      final idx30 = res.items.indexWhere((e) => e.itemName.contains('피마솔로정30밀리그램'));
      final idx60 = res.items.indexWhere((e) => e.itemName.contains('피마솔로정60밀리그램'));
      expect(idx30, 0);
      if (idx60 >= 0) {
        expect(idx30, lessThan(idx60), reason: '60밀리그램은 30밀리그램 뒤에만 올 수 있다');
      }

      final m = matchRxRow(_db, const RxRow(name: '피마솔로정 30mg'));
      expect(m.best!.itemName, contains('피마솔로정30밀리그램'));
      expect(m.candidates.first.doseMatched, isTrue);
      expect(m.candidates.first.doseLabel, rxDoseMatch);
      expect(m.similarNameUsed, isFalse);
    });

    test('용량 불일치 후보는 뒤로 밀리고 용량 불일치 배지로 구분된다', () {
      // 이름 줄에는 30mg, 성분 줄에는 60mg이 적힌 경우 → 이름(30) 1순위 · 성분(60)은 용량 불일치
      const row = RxRow(
        name: '피마솔로정 30mg',
        ingredient: '피마사르탄칼륨삼수화물',
        strength: '60mg',
      );
      final m = matchRxRow(_db, row);
      expect(m.candidates.length, greaterThanOrEqualTo(2));
      expect(m.candidates.first.item.itemName, contains('피마솔로정30밀리그램'));
      expect(m.candidates.first.doseLabel, rxDoseMatch);
      final sixty = m.candidates.where((c) => c.item.itemName.contains('피마솔로정60밀리그램')).toList();
      expect(sixty, isNotEmpty);
      expect(sixty.first.doseMatched, isFalse);
      expect(sixty.first.doseLabel, rxDoseMismatch);
    });

    test('합성 DB에서도 용량 일치 후보가 맨 앞 · 용량 불일치 후보는 뒤', () {
      final db = [
        _pill(name: '테스트정60밀리그램(성분)'),
        _pill(name: '테스트정30밀리그램(성분)'),
      ];
      final m = matchRxRow(db, const RxRow(name: '테스트정 30mg'));
      expect(m.best!.itemName, contains('30밀리그램'));
      expect(m.candidates.first.doseLabel, rxDoseMatch);
    });
  });

  group('v2.26 처방전 결과 화면 — 유사 이름 경고 배지 · 용량 배지', () {
    testWidgets('유사 이름 보정 결과 — 주황 경고 배지 · 이름 일치 미표시 · 일치 0 · 유사 1', (tester) async {
      final db = [_pill(name: '피엠에스리스페리돈정0.5밀리그램(리스페리돈)')];
      final client = _FakeClient()
        ..rxResult = const AiRxResult(
          drugNames: ['피엠에스리스페라돈정 0.5mg'],
          rows: [RxRow(name: '피엠에스리스페라돈정 0.5mg')],
        );
      final picker = _FakePicker()..galleryImage = ScanImage(bytes: _whitePng16(), mimeType: 'image/png');
      await _pumpRxShell(tester, db: db, client: client, picker: picker);
      await _runRx(tester, client, picker);

      expect(find.byKey(const Key('rx-similar-warning-0')), findsOneWidget);
      expect(find.text(rxPathSimilarName), findsWidgets);
      expect(find.textContaining('약봉투 판독 · 1줄 · 일치 0 · 유사 1'), findsOneWidget);
      expect(find.textContaining('유사 이름 후보 1건 · 확인 필요'), findsOneWidget);
      expect(find.textContaining('DB 일치'), findsNothing);

      final card = tester.widget<PillResultCard>(find.byKey(const Key('rx-result-0')));
      expect(card.item.itemName, contains('피엠에스리스페리돈정0.5밀리그램'));
      expect(card.pathLabels, contains(rxPathSimilarName));
      expect(card.pathLabels, isNot(contains(rxPathName)), reason: '유사 이름 결과에 이름 일치 배지를 붙이지 않는다');
      expect(card.doseLabel, rxDoseMatch);
      expect(tester.takeException(), isNull);
    });

    testWidgets('영문 약자 정확 일치 결과 — 이름 일치 · 용량 일치 배지', (tester) async {
      final db = [_pill(name: '피엠에스리스페리돈정0.5밀리그램(리스페리돈)')];
      final client = _FakeClient()
        ..rxResult = const AiRxResult(
          drugNames: ['PMS리스페리돈정 0.5mg'],
          rows: [RxRow(name: 'PMS리스페리돈정 0.5mg')],
        );
      final picker = _FakePicker()..galleryImage = ScanImage(bytes: _whitePng16(), mimeType: 'image/png');
      await _pumpRxShell(tester, db: db, client: client, picker: picker);
      await _runRx(tester, client, picker);

      expect(find.byKey(const Key('rx-similar-warning-0')), findsNothing);
      expect(find.textContaining('약봉투 판독 · 1줄 · 일치 1'), findsOneWidget);
      final card = tester.widget<PillResultCard>(find.byKey(const Key('rx-result-0')));
      expect(card.pathLabels, contains(rxPathName));
      expect(card.pathLabels, isNot(contains(rxPathSimilarName)));
      expect(card.doseLabel, rxDoseMatch);
      expect(tester.takeException(), isNull);
    });
  });

  group('v2.26 버전 · 릴리스 노트', () {
    test('pubspec.yaml — version 2.29.1+230 · description (v2.29.1)', () {
      final pubspec = File('pubspec.yaml').readAsStringSync();
      expect(pubspec, contains('version: 2.29.1+230'));
      expect(pubspec, contains('(v2.29.1)'));
    });

    test('appVersion v2.29.1 · changelog 41개 · 최상단 v2.29.1 요약 (v2.28·v2.27·v2.26 요약 유지)', () {
      expect(appVersion, 'v2.29.1');
      expect(appChangelog.length, 41);
      expect(appChangelog.first.version, 'v2.29.1');
      final s = appChangelog.first.summary;
      expect(s, contains('제미나이 재검사 마이크로 버그 마무리'));
      final byVersion = {for (final e in appChangelog) e.version: e.summary};
      expect(byVersion['v2.28'], contains('모든 검색창·입력창 평소 테두리 가시성 개선'));
      expect(byVersion['v2.27'], contains('약품명 검색 탭에도 영문 약자(A~Z)·한글 표기 자동 변환 적용 — pms 검색 시 피엠에스 조회'));
      final s26 = byVersion['v2.26']!;
      expect(s26, contains('보안성검토 조치'));
      expect(s26, contains('처방전 영문 약자↔한글 표기 자동 변환'));
      expect(s26, contains('유사 이름 1글자 오독 보정'));
      expect(s26, contains('유사 이름 · 확인 필요'));
      expect(s26, contains('용량(mg) 우선 정렬'));
    });
  });
}
