// 119 약물스캔 — v2.30.2 실전 오독 안전장치 보강 회귀 테스트
//  · 케이스 1 (#3 AG → AC): 소량 매칭(AC 2건) + 한쪽 면만 판독/신뢰도 70% → similarImprintAlternatives에
//    AG 치환 후보(디스텍정 · 애니틴서방정)가 잡히고, 1순위 결과(아넥신정)는 그대로 유지된다.
//  · 케이스 2 (#2 펠루비정 마크 → 5, 832건): 대량 일치(≥100) + 신뢰도 50% + 불확실 메모 → isAmbiguousOverbroadMatch == true,
//    단일/다중 스캔 UI에서 1순위 카드가 기본 숨김되고 경고 문구 + '참고 후보 보기 (신뢰 낮음)' 접힘이 표시된다.
//  · 케이스 3 (정상 정확 매칭 비간섭): 플라빅스(75/1171, 95%) · 디스텍정(AG/ASL, 90%)은 경고·혼동 후보 없음.
//  · 케이스 4 (프롬프트 규칙): 로고→숫자 억지 판독 금지 · 반쪽/180° 회전 · 조명 색상 주의 규칙이 단일·다중 프롬프트에 포함.
//  · 케이스 5 (슈다페드정 DB 검색): 실제 각인(마크분할선SD분할선마크분할선SD)이 검색 가능.
//  · 추가 (마크 감지 → 뒤집어서 반대면 촬영 안내): 마크 + 반대면 공란 케이스에서 '반대면(뒷면)' 안내 배지 노출.
//  · 보안: 공개 저장소이므로 실제 약봉지 사진·개인정보는 쓰지 않고 약품명·각인 문자열만 사용한다.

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
import '../lib/core/imprint_ocr.dart';
import '../lib/core/pill_engine.dart';
import '../lib/screens/app_shell.dart';
import '../lib/screens/pill_detail_sheet.dart';

late List<PillItem> _db;

/// 16x16 흰색 PNG (위젯 테스트용 유효 이미지)
const String _whitePng16B64 =
    'iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAIAAACQkWg2AAAAGUlEQVR4nGP8//8/AymAiSTVoxpGNQwpDQBVbQMdPVIhQwAAAABJRU5ErkJggg==';

Uint8List _whitePng16() => Uint8List.fromList(base64Decode(_whitePng16B64));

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
  }) async =>
      rxResult;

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
    '${Directory.systemTemp.path}${Platform.pathSeparator}pillscan_v2302_${tag}_${DateTime.now().microsecondsSinceEpoch}.json',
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

Future<void> _pumpUntil(WidgetTester tester, bool Function() ready, {int tries = 160}) async {
  for (var i = 0; i < tries; i++) {
    if (ready()) {
      await tester.pump(const Duration(milliseconds: 60));
      return;
    }
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
    await tester.pump(const Duration(milliseconds: 25));
  }
  fail('시간 안에 조건을 만족하지 못했습니다');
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

Future<void> _pumpShell(
  WidgetTester tester, {
  required _FakeClient client,
  required _FakePicker picker,
  ImprintOcrReader? ocrReader,
  AppTab tab = AppTab.singlePill,
  Size size = const Size(412, 2400),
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
      ocrReader: ocrReader,
      picker: picker,
      child: BookmarkScope(
        store: BookmarkStore(backupFile: backup),
        child: MaterialApp(
          key: UniqueKey(),
          debugShowCheckedModeBanner: false,
          theme: buildAppTheme(dark ? Brightness.dark : Brightness.light),
          home: AppShell(
            db: _db,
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

void main() {
  setUpAll(() {
    _db = decodePillDbGz(File('assets/pills_db.json.gz').readAsBytesSync());
  });

  tearDown(_deleteTmpFiles);

  // ───────────────────────────── 케이스 1: #3 AG → AC 소량 매칭 혼동 보조 후보 ─────────────────────────────

  group('v2.30.2 #3 AG → AC — 소량 매칭 시 혼동 글자 보조 후보', () {
    test('실제 DB — AC(타원형·연두·정제) 2건 매칭 + 신뢰도 70% + 한쪽 면만 → similarImprintAlternatives에 AG(디스텍정·애니틴서방정)', () {
      final m = matchAiPillGuess(
        _db,
        const AiPillGuess(
          frontImprint: 'AC',
          backImprint: '',
          shape: '타원형',
          color: '연두',
          form: '정제',
          confidence: 0.70,
          note: '뒷면 미판독',
        ),
      );
      // 1순위 결과(AC 매칭)는 그대로 유지된다
      expect(m.result.totalCount, 2, reason: 'AC + 타원형 + 연두 + 정제 → 아넥신정 · 클로리드정 2건');
      expect(m.best!.itemName, '아넥신정');
      expect(m.autoCorrected, isFalse);
      // 보조 후보로 AG 치환(디스텍정 · 애니틴서방정)이 함께 잡힌다
      expect(m.similarImprintAlternatives, isNotEmpty);
      final alt = m.similarImprintAlternatives.first;
      expect(alt.label, 'AC → AG');
      expect(alt.totalCount, 2);
      final names = alt.result.items.map((e) => e.itemName).toList();
      expect(names.any((n) => n.contains('디스텍정')), isTrue);
      expect(names.any((n) => n.contains('애니틴서방정')), isTrue);
      expect(alt.result.items.length, lessThanOrEqualTo(similarAltMaxItemsPerGroup));
      expect(m.similarImprintAlternatives.length, lessThanOrEqualTo(similarAltMaxGroups));
      expect(m.result.isStrictMatch, isTrue);
    });

    test('조건 판정 — shouldSearchSimilarImprintAlternatives (소량 1~5건 · 2글자 이상 · 한쪽 면/저신뢰/불확실 메모)', () {
      expect(
        shouldSearchSimilarImprintAlternatives(
          totalCount: 2,
          frontTxt: 'AC',
          backTxt: '',
          aiConfidence: 0.9,
          note: '',
        ),
        isTrue,
        reason: '한쪽 면만 판독',
      );
      expect(
        shouldSearchSimilarImprintAlternatives(
          totalCount: 2,
          frontTxt: 'AC',
          backTxt: 'GC',
          aiConfidence: 0.70,
          note: '',
        ),
        isTrue,
        reason: '신뢰도 70% ≤ 75%',
      );
      expect(
        shouldSearchSimilarImprintAlternatives(
          totalCount: 2,
          frontTxt: 'AC',
          backTxt: 'GC',
          aiConfidence: 0.92,
          note: '각인이 흐려 확실하지 않음',
        ),
        isTrue,
        reason: '메모에 불확실 키워드',
      );
      expect(
        shouldSearchSimilarImprintAlternatives(
          totalCount: 2,
          frontTxt: 'AC',
          backTxt: 'GC',
          aiConfidence: 0.92,
          note: '',
        ),
        isFalse,
        reason: '양면 각인 + 고신뢰 → 보조 후보 불필요',
      );
      expect(
        shouldSearchSimilarImprintAlternatives(
          totalCount: 6,
          frontTxt: 'AC',
          backTxt: '',
          aiConfidence: 0.4,
          note: '',
        ),
        isFalse,
        reason: '소량 매칭(1~5) 범위 밖',
      );
      expect(
        shouldSearchSimilarImprintAlternatives(
          totalCount: 1,
          frontTxt: 'A',
          backTxt: '',
          aiConfidence: 0.5,
          note: '',
        ),
        isFalse,
        reason: '각인 2글자 미만',
      );
    });

    test('외형 호환 치환만 남긴다 — AC(팔각형·분홍)에는 AG 치환 후보가 잡히지 않는다', () {
      final alts = findSimilarImprintAlternatives(
        _db,
        frontTxt: 'AC',
        backTxt: '',
        shape: '팔각형',
        color: '분홍',
        form: '정제',
        aiConfidence: 0.70,
        primaryTotalCount: 2,
      );
      expect(alts, isEmpty, reason: '외형(모양·색상)이 호환되는 AG 후보가 없으면 노출하지 않는다');
    });

    test('최대 3그룹 · 그룹당 상위 3품목 제한', () {
      final alts = findSimilarImprintAlternatives(
        _db,
        frontTxt: 'AG',
        backTxt: '',
        shape: '타원형',
        color: '연두',
        form: '정제',
        aiConfidence: 0.70,
        primaryTotalCount: 2,
      );
      expect(alts.length, lessThanOrEqualTo(similarAltMaxGroups));
      for (final a in alts) {
        expect(a.result.items.length, lessThanOrEqualTo(similarAltMaxItemsPerGroup));
      }
    });
  });

  // ───────────────────────────── 케이스 2: #2 펠루비정 마크 → 5 (대량 일치 과신 차단) ─────────────────────────────

  group('v2.30.2 #2 펠루비정 마크→5 — 저신뢰·불확실·대량 일치 과신 차단', () {
    test('실제 DB — 5(원형·하양·정제) 대량 일치 + 신뢰도 50% + 소용돌이 메모 → isAmbiguousOverbroadMatch == true', () {
      final m = matchAiPillGuess(
        _db,
        const AiPillGuess(
          frontImprint: '5',
          backImprint: '',
          shape: '원형',
          color: '하양',
          form: '정제',
          confidence: 0.50,
          note: '각인이 소용돌이/숫자처럼 보여 확실하지 않음',
        ),
      );
      expect(m.result.totalCount, greaterThanOrEqualTo(100), reason: '한 글자 각인 5 + 원형·하양 → 대량 일치');
      expect(m.best, isNotNull);
      expect(m.best!.itemName, contains('산도스올란자핀정5밀리그램'));
      expect(isAmbiguousOverbroadMatch(m), isTrue);
      expect(m.ambiguousOverbroad, isTrue);
      // 마크(소용돌이) + 반대면 공란 → 뒤집어서 반대면 촬영 안내 대상
      expect(m.markDetected, isTrue);
      // 대량 일치에서는 혼동 보조 후보(1~5건 전용)를 만들지 않는다
      expect(m.similarImprintAlternatives, isEmpty);
    });

    test('isAmbiguousOverbroadGuess 판정 기준 — 100건 이상 AND (신뢰도 ≤55% · 불확실 키워드 · 1글자 한쪽 각인)', () {
      expect(isAmbiguousOverbroadGuess(totalCount: 99, confidence: 0.5, note: '흐림', frontImprint: '5'), isFalse);
      expect(
        isAmbiguousOverbroadGuess(totalCount: 100, confidence: 0.56, note: '', frontImprint: 'AB', backImprint: 'CD'),
        isFalse,
        reason: '고신뢰 · 양면 · 키워드 없음 → 정상 결과',
      );
      expect(
        isAmbiguousOverbroadGuess(totalCount: 100, confidence: 0.55, note: '', frontImprint: 'AB', backImprint: 'CD'),
        isTrue,
        reason: '신뢰도 55% 이하',
      );
      expect(
        isAmbiguousOverbroadGuess(totalCount: 100, confidence: 0.92, note: '각인이 흐려 불확실', frontImprint: 'AB', backImprint: 'CD'),
        isTrue,
        reason: '메모에 불확실 키워드',
      );
      expect(
        isAmbiguousOverbroadGuess(totalCount: 100, confidence: 0.92, note: '', frontImprint: '5', backImprint: ''),
        isTrue,
        reason: '1글자 한쪽 각인',
      );
      expect(
        isAmbiguousOverbroadGuess(totalCount: 100, confidence: 0.92, note: '', frontImprint: 'AB', backImprint: ''),
        isFalse,
        reason: '2글자 각인은 대량 일치여도 과신 차단 대상이 아니다',
      );
      expect(
        isAmbiguousOverbroadGuess(totalCount: 100, confidence: 0.92, note: '', frontImprint: '마크', backImprint: ''),
        isTrue,
        reason: '한글 마크만 있는 한쪽 각인 = 알파벳/숫자 0자',
      );
    });
  });

  // ───────────────────────────── 케이스 3: 정상 정확 매칭 비간섭 ─────────────────────────────

  group('v2.30.2 케이스 3 — 정상 정확 매칭에는 경고·혼동 후보가 끼어들지 않는다', () {
    test('플라빅스(75/1171 · 원형 · 분홍 · 정제 · 신뢰도 95%) — 경고 없음 · 혼동 후보 없음', () {
      final m = matchAiPillGuess(
        _db,
        const AiPillGuess(
          frontImprint: '75',
          backImprint: '1171',
          shape: '원형',
          color: '분홍',
          form: '정제',
          confidence: 0.95,
        ),
      );
      expect(m.best!.itemName, contains('플라빅스'));
      expect(m.result.totalCount, 1);
      expect(isAmbiguousOverbroadMatch(m), isFalse);
      expect(m.similarImprintAlternatives, isEmpty);
      expect(m.markDetected, isFalse);
    });

    test('디스텍정(AG/ASL 양면 · 타원형 · 연두 · 정제 · 신뢰도 90%) — 경고 없음 · 혼동 후보 없음', () {
      final m = matchAiPillGuess(
        _db,
        const AiPillGuess(
          frontImprint: 'AG',
          backImprint: 'ASL',
          shape: '타원형',
          color: '연두',
          form: '정제',
          confidence: 0.90,
        ),
      );
      expect(m.best!.itemName, contains('디스텍정'));
      expect(m.result.totalCount, 1);
      expect(isAmbiguousOverbroadMatch(m), isFalse);
      expect(m.similarImprintAlternatives, isEmpty);
      expect(m.guess.note, isEmpty);
    });
  });

  // ───────────────────────────── 케이스 4: 프롬프트 규칙 ─────────────────────────────

  group('v2.30.2 #1 판독 프롬프트 보강 — 로고·반쪽/180° 회전·조명 색상 주의', () {
    test('단일·다중 1장/2장 프롬프트 모두 로고→숫자 억지 판독 금지 · 180° 회전 · 조명 색상 주의를 포함한다', () {
      for (final p in [
        buildAiSinglePillPrompt(),
        buildAiSinglePillPrompt(withBack: true),
        buildAiMultiPillPrompt(),
        buildAiMultiPillPrompt(withBack: true),
      ]) {
        expect(p, contains('로고'));
        expect(p, contains('소용돌이'));
        expect(p, contains('억지로 추측하지 마세요'));
        expect(p, contains('마크/로고 보임'));
        expect(p, contains('180° 거꾸로'));
        expect(p, contains('SD가 거꾸로 50처럼 보임'));
        expect(p, contains('반쪽/회전 가능'));
        expect(p, contains('펠루비정'));
        expect(p, contains('연두가 초록으로'));
      }
    });
  });

  // ───────────────────────────── 케이스 5: 슈다페드정 DB 검색 ─────────────────────────────

  group('v2.30.2 슈다페드정 DB 검색', () {
    test('실제 각인(마크분할선SD분할선마크분할선SD)이 검색 가능하다', () {
      final found = _db.where((p) => p.itemName.contains('슈다페드정')).toList();
      expect(found, isNotEmpty);
      final sudafed = found.first;
      expect(sudafed.printFront, '마크분할선SD분할선마크분할선SD');
      expect(sudafed.printBack, '마크분할선SD분할선마크분할선SD');
      expect(cleanImprintKey(sudafed.printFront), '마크SD마크SD');

      // 반쪽/180° 회전으로 'SD'만 보인 경우 + 원형·하양·정제 조건으로도 후보에 포함된다
      final res = searchLocalPillDb(
        _db,
        frontTxt: 'SD',
        shape: '원형',
        color: '하양',
        form: '정제',
        allowSimilar: false,
      );
      expect(res.totalCount, greaterThan(0));
      expect(res.items.any((it) => it.itemName.contains('슈다페드정')), isTrue);

      // 전체 각인 문자열 그대로 검색해도 슈다페드정이 잡힌다
      final exact = searchLocalPillDb(_db, frontTxt: '마크SD마크SD', allowSimilar: false);
      expect(exact.totalCount, greaterThanOrEqualTo(1));
      expect(exact.items.any((it) => it.itemName.contains('슈다페드정')), isTrue);
    });
  });

  // ───────────────────────────── 마크 감지 → 뒤집어서 반대면 촬영 안내 ─────────────────────────────

  group('v2.30.2 마크/로고 감지 — 뒤집어서 반대면(뒷면) 촬영 안내 배지', () {
    test('isMarkDetectedGuess — 마크 각인/메모 + 반대면 공란에서만 true', () {
      expect(isMarkDetectedGuess(frontImprint: '마크', backImprint: '', note: ''), isTrue);
      expect(isMarkDetectedGuess(frontImprint: '', backImprint: '마크', note: ''), isTrue);
      expect(isMarkDetectedGuess(frontImprint: 'LOGO', backImprint: '', note: ''), isTrue);
      expect(isMarkDetectedGuess(frontImprint: '', backImprint: '', note: '마크/로고 보임'), isTrue);
      expect(isMarkDetectedGuess(frontImprint: '5', backImprint: '', note: '각인이 소용돌이처럼 보임'), isTrue);
      expect(isMarkDetectedGuess(frontImprint: '', backImprint: '', note: '각인이 흐림'), isFalse);
      expect(isMarkDetectedGuess(frontImprint: '마크', backImprint: 'SD', note: ''), isFalse,
          reason: '반대면 각인이 이미 읽혔으면 안내하지 않는다');
      expect(
        isMarkDetectedGuess(frontImprint: 'AC', backImprint: '', note: '뒷면 미판독'),
        isFalse,
      );
    });

    test('markFlipGuideText — 반대면/뒷면 안내 문구', () {
      expect(markFlipGuideText, contains('마크 감지됨'));
      expect(markFlipGuideText, contains('반대면'));
      expect(markFlipGuideText, contains('뒷면'));
      expect(markFlipGuideText, contains('55%'));
    });

    testWidgets('낱알 1정 — 마크 + 반대면 공란 → 결과 카드에 뒤집어서 반대면(뒷면) 촬영 안내 배지 + 뒷면 사진 추가 버튼', (tester) async {
      final client = _FakeClient()
        ..singleResult = const AiSinglePillResult(
          frontImprint: '마크',
          backImprint: '',
          shape: '원형',
          color: '하양',
          form: '정제',
          confidence: 0.60,
          note: '마크/로고 보임',
        );
      final picker = _FakePicker()..cameraImage = ScanImage(bytes: _whitePng16(), mimeType: 'image/png');
      await _pumpShell(tester, client: client, picker: picker, size: const Size(412, 2400));

      await _tap(tester, find.byKey(const Key('search-ai-camera')));
      await _pumpUntil(tester, () => find.byKey(const Key('search-ai-result')).evaluate().isNotEmpty);
      await _settle(tester);

      final banner = find.byKey(const Key('search-mark-flip-banner'));
      expect(banner, findsOneWidget);
      expect(
        find.descendant(of: banner, matching: find.textContaining('반대면(뒷면)')),
        findsOneWidget,
      );
      expect(find.textContaining('마크 감지됨'), findsOneWidget);
      // 안내 버튼은 기존 단일 스캔의 '뒷면 사진 추가' 옵션을 연다
      await _tap(tester, find.text('뒷면 사진 추가'));
      expect(find.byKey(const Key('search-ai-back-options')), findsOneWidget);
      _expectNoEmoji(tester, '마크 반대면 촬영 안내 배지');
      expect(tester.takeException(), isNull);
    });

    testWidgets('다중 스캔 — 마크 + 반대면 공란 → 결과 블록에 반대면/뒷면 촬영 안내 배지 노출', (tester) async {
      final client = _FakeClient()
        ..multiResult = const AiMultiPillResult(
          pills: [
            AiPillGuess(
              frontImprint: '마크',
              backImprint: '',
              shape: '원형',
              color: '하양',
              form: '정제',
              confidence: 0.60,
              note: '마크/로고 보임',
            ),
          ],
        );
      final picker = _FakePicker()..cameraImage = ScanImage(bytes: _whitePng16(), mimeType: 'image/png');
      await _pumpShell(
        tester,
        client: client,
        picker: picker,
        tab: AppTab.multiScan,
        size: const Size(412, 2400),
      );

      await _tap(tester, find.byKey(const Key('multi-ai-front-camera')));
      await _tap(tester, find.byKey(const Key('multi-ai-run')));
      await _pumpUntil(tester, () => find.byKey(const Key('multi-ai-result-card')).evaluate().isNotEmpty);
      await _settle(tester);

      final banner = find.byKey(const Key('multi-mark-flip-banner-0'));
      await tester.ensureVisible(banner);
      expect(banner, findsOneWidget);
      expect(find.descendant(of: banner, matching: find.textContaining('반대면(뒷면)')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  // ───────────────────────────── 위젯: 낱알 1정 — AC → AG 보조 후보 + 펠루비 과신 차단 ─────────────────────────────

  group('v2.30.2 낱알 1정 위젯 — AG→AC 보조 후보 섹션', () {
    testWidgets('AC 판독(연두·타원형·정제·70%) → 1순위 아넥신정 유지 + "혹시 이 각인인가요? (유사 글자 보정)"에 AC → AG · 디스텍정 등 2건', (tester) async {
      final client = _FakeClient()
        ..singleResult = const AiSinglePillResult(
          frontImprint: 'AC',
          backImprint: '',
          shape: '타원형',
          color: '연두',
          form: '정제',
          confidence: 0.70,
          note: '뒷면 미판독',
        );
      final picker = _FakePicker()..cameraImage = ScanImage(bytes: _whitePng16(), mimeType: 'image/png');
      await _pumpShell(tester, client: client, picker: picker, size: const Size(412, 2600));

      await _tap(tester, find.byKey(const Key('search-ai-camera')));
      await _pumpUntil(tester, () => find.byKey(const Key('search-ai-result')).evaluate().isNotEmpty);
      await _settle(tester);

      // 기존 1순위 결과는 그대로 노출
      expect(find.byKey(const Key('imprint-result-0')), findsOneWidget);
      final firstCard = tester.widget<PillResultCard>(find.byKey(const Key('imprint-result-0')));
      expect(firstCard.item.itemName, '아넥신정');
      // 경고·마크 배지는 없다
      expect(find.byKey(const Key('search-ambiguous-overbroad')), findsNothing);
      expect(find.byKey(const Key('search-mark-flip-banner')), findsNothing);
      // 보조 후보 섹션
      final box = find.byKey(const Key('search-similar-alt-box'));
      expect(box, findsOneWidget);
      expect(find.text('혹시 이 각인인가요? (유사 글자 보정)'), findsOneWidget);
      expect(find.text('AC → AG · 디스텍정 등 2건'), findsOneWidget);
      // 기존 1탭 칩 박스는 중복해서 띄우지 않는다
      expect(find.byKey(const Key('imprint-suggestion-box')), findsNothing);

      // 칩을 탭하면 후보 목록(디스텍정 · 애니틴서방정)이 펼쳐지고, 탭하면 상세 시트로 연결된다
      await _tap(tester, find.byKey(const Key('search-similar-alt-chip-0')));
      expect(find.byKey(const Key('search-similar-alt-0-item-0')), findsOneWidget);
      expect(find.byKey(const Key('search-similar-alt-0-item-1')), findsOneWidget);
      expect(find.textContaining('디스텍정'), findsWidgets);
      expect(find.textContaining('애니틴서방정'), findsWidgets);

      await _tap(tester, find.byKey(const Key('search-similar-alt-0-item-0')));
      expect(find.byType(PillDetailSheet), findsOneWidget);
      _expectNoEmoji(tester, 'AG→AC 보조 후보 섹션');
      expect(tester.takeException(), isNull);
    });

    testWidgets('보조 후보 "이 각인(AG)으로 검색" → 입력칸이 AG로 바뀌고 1순위가 디스텍정', (tester) async {
      final client = _FakeClient()
        ..singleResult = const AiSinglePillResult(
          frontImprint: 'AC',
          backImprint: '',
          shape: '타원형',
          color: '연두',
          form: '정제',
          confidence: 0.70,
          note: '뒷면 미판독',
        );
      final picker = _FakePicker()..cameraImage = ScanImage(bytes: _whitePng16(), mimeType: 'image/png');
      await _pumpShell(tester, client: client, picker: picker, size: const Size(412, 2600));

      await _tap(tester, find.byKey(const Key('search-ai-camera')));
      await _pumpUntil(tester, () => find.byKey(const Key('search-ai-result')).evaluate().isNotEmpty);
      await _settle(tester);

      await _tap(tester, find.byKey(const Key('search-similar-alt-chip-0')));
      await _tap(tester, find.byKey(const Key('search-similar-alt-apply-0')));
      final frontField = tester.widget<TextField>(find.byKey(const Key('search-front-field')));
      expect(frontField.controller!.text, 'AG');
      final card = tester.widget<PillResultCard>(find.byKey(const Key('imprint-result-0')));
      expect(card.item.itemName, contains('디스텍정'));
      expect(tester.takeException(), isNull);
    });
  });

  group('v2.30.2 낱알 1정 위젯 — 펠루비정 과신 차단', () {
    testWidgets('5 판독(원형·하양·정제·50%·소용돌이 메모) → 1순위 카드 기본 숨김 · 경고 + 마크 반대면 안내 + 참고 후보 접힘', (tester) async {
      final client = _FakeClient()
        ..singleResult = const AiSinglePillResult(
          frontImprint: '5',
          backImprint: '',
          shape: '원형',
          color: '하양',
          form: '정제',
          confidence: 0.50,
          note: '각인이 소용돌이/숫자처럼 보여 확실하지 않음',
        );
      final picker = _FakePicker()..cameraImage = ScanImage(bytes: _whitePng16(), mimeType: 'image/png');
      await _pumpShell(tester, client: client, picker: picker, size: const Size(412, 2400));

      await _tap(tester, find.byKey(const Key('search-ai-camera')));
      await _pumpUntil(tester, () => find.byKey(const Key('search-ai-result')).evaluate().isNotEmpty);
      await _settle(tester);

      // 경고 박스 + 마크 반대면 촬영 안내가 한 화면에 함께 보인다
      final warning = find.byKey(const Key('search-ambiguous-overbroad'));
      expect(warning, findsOneWidget);
      expect(find.descendant(of: warning, matching: find.textContaining('각인이 불확실하고 일치 후보가 너무 많아요')), findsOneWidget);
      expect(find.descendant(of: warning, matching: find.textContaining('1순위를 자동으로 확정하지 않습니다')), findsOneWidget);
      expect(find.byKey(const Key('search-mark-flip-banner')), findsOneWidget);
      expect(find.textContaining('뒤집어서 반대면(뒷면)을 찍어 주세요'), findsOneWidget);

      // 1순위 확정 카드(산도스올란자핀정5밀리그램)는 기본으로 보이지 않는다
      expect(find.byKey(const Key('imprint-result-0')), findsNothing);
      expect(find.byType(PillResultCard), findsNothing);

      // 참고 후보 보기 (신뢰 낮음) 접힘 → 탭하면 기존 후보 목록이 나온다
      final toggle = find.byKey(const Key('search-lowconf-toggle'));
      expect(toggle, findsOneWidget);
      expect(find.descendant(of: toggle, matching: find.textContaining('참고 후보 보기 (신뢰 낮음)')), findsOneWidget);
      await _tap(tester, toggle);
      expect(find.byKey(const Key('imprint-result-0')), findsOneWidget);
      final card = tester.widget<PillResultCard>(find.byKey(const Key('imprint-result-0')));
      expect(card.item.itemName, contains('산도스올란자핀정5밀리그램'));
      _expectNoEmoji(tester, '펠루비 과신 차단');
      expect(tester.takeException(), isNull);
    });
  });

  // ───────────────────────────── 위젯: 다중 스캔 — 보조 후보 + 과신 차단 ─────────────────────────────

  group('v2.30.2 다중 스캔 위젯', () {
    testWidgets('AC 판독(70%) → 1순위 아넥신정 + 보조 후보 섹션(AC → AG · 디스텍정 등 2건) → 탭하면 후보·상세 시트', (tester) async {
      final client = _FakeClient()
        ..multiResult = const AiMultiPillResult(
          pills: [
            AiPillGuess(
              frontImprint: 'AC',
              backImprint: '',
              shape: '타원형',
              color: '연두',
              form: '정제',
              confidence: 0.70,
              note: '뒷면 미판독',
            ),
          ],
          note: '1정 확인',
        );
      final picker = _FakePicker()..cameraImage = ScanImage(bytes: _whitePng16(), mimeType: 'image/png');
      await _pumpShell(
        tester,
        client: client,
        picker: picker,
        tab: AppTab.multiScan,
        size: const Size(412, 2800),
      );

      await _tap(tester, find.byKey(const Key('multi-ai-front-camera')));
      await _tap(tester, find.byKey(const Key('multi-ai-run')));
      await _pumpUntil(tester, () => find.byKey(const Key('multi-ai-result-card')).evaluate().isNotEmpty);
      await _settle(tester);

      // 1순위 카드 유지
      final primary = find.byKey(const Key('multi-ai-result-0-0'));
      await tester.ensureVisible(primary);
      expect(primary, findsOneWidget);
      expect(tester.widget<PillResultCard>(primary).item.itemName, '아넥신정');
      expect(find.byKey(const Key('multi-ai-ambiguous-0')), findsNothing);

      // 보조 후보 섹션
      final box = find.byKey(const Key('multi-ai-similar-alt-0-box'));
      await tester.ensureVisible(box);
      expect(box, findsOneWidget);
      expect(find.text('혹시 이 각인인가요? (유사 글자 보정)'), findsOneWidget);
      expect(find.text('AC → AG · 디스텍정 등 2건'), findsOneWidget);

      await _tap(tester, find.byKey(const Key('multi-ai-similar-alt-0-chip-0')));
      expect(find.byKey(const Key('multi-ai-similar-alt-0-0-item-0')), findsOneWidget);
      expect(find.byKey(const Key('multi-ai-similar-alt-0-0-item-1')), findsOneWidget);
      await _tap(tester, find.byKey(const Key('multi-ai-similar-alt-0-0-item-0')));
      expect(find.byType(PillDetailSheet), findsOneWidget);
      _expectNoEmoji(tester, '다중 스캔 보조 후보 섹션');
      expect(tester.takeException(), isNull);
    });

    testWidgets('5 판독(50%·소용돌이) → 1순위 카드 기본 숨김 · 경고 + 마크 반대면 안내 · 탭하면 참고 후보 표시', (tester) async {
      final client = _FakeClient()
        ..multiResult = const AiMultiPillResult(
          pills: [
            AiPillGuess(
              frontImprint: '5',
              backImprint: '',
              shape: '원형',
              color: '하양',
              form: '정제',
              confidence: 0.50,
              note: '각인이 소용돌이/숫자처럼 보여 확실하지 않음',
            ),
          ],
          note: '1정 확인',
        );
      final picker = _FakePicker()..cameraImage = ScanImage(bytes: _whitePng16(), mimeType: 'image/png');
      await _pumpShell(
        tester,
        client: client,
        picker: picker,
        tab: AppTab.multiScan,
        size: const Size(412, 2600),
      );

      await _tap(tester, find.byKey(const Key('multi-ai-front-camera')));
      await _tap(tester, find.byKey(const Key('multi-ai-run')));
      await _pumpUntil(tester, () => find.byKey(const Key('multi-ai-result-card')).evaluate().isNotEmpty);
      await _settle(tester);

      final warning = find.byKey(const Key('multi-ai-ambiguous-0'));
      await tester.ensureVisible(warning);
      expect(warning, findsOneWidget);
      expect(find.descendant(of: warning, matching: find.textContaining('각인이 불확실하고 일치 후보가 너무 많아요')), findsOneWidget);
      final markBanner = find.byKey(const Key('multi-mark-flip-banner-0'));
      expect(markBanner, findsOneWidget);
      expect(find.descendant(of: markBanner, matching: find.textContaining('반대면(뒷면)')), findsOneWidget);
      // 이전의 초록 "DB 일치 N건 · 1순위" 표기는 나오지 않는다
      expect(find.textContaining('· 1순위'), findsNothing);
      // 1순위 카드 기본 숨김
      expect(find.byKey(const Key('multi-ai-result-0-0')), findsNothing);

      final toggle = find.byKey(const Key('multi-ai-lowconf-0-toggle'));
      await tester.ensureVisible(toggle);
      expect(toggle, findsOneWidget);
      expect(find.descendant(of: toggle, matching: find.textContaining('참고 후보 보기 (신뢰 낮음)')), findsOneWidget);
      await _tap(tester, toggle);
      final card = find.byKey(const Key('multi-ai-result-0-0'));
      expect(card, findsOneWidget);
      expect(tester.widget<PillResultCard>(card).item.itemName, contains('산도스올란자핀정5밀리그램'));
      _expectNoEmoji(tester, '다중 스캔 과신 차단');
      expect(tester.takeException(), isNull);
    });
  });

  // ───────────────────────────── 2세트 추가: A · V 1글자 대량 일치 차단 ─────────────────────────────

  group('v2.30.2 2세트 — 1글자 각인 대량 일치 과신 차단 (A·V)', () {
    test('실제 DB — 앞 A(원형·하양·정제·50%) → 대량 일치(≥100) 알키록산정(항암제) · isAmbiguousOverbroadMatch == true', () {
      final m = matchAiPillGuess(
        _db,
        const AiPillGuess(
          frontImprint: 'A',
          backImprint: '',
          shape: '원형',
          color: '하양',
          form: '정제',
          confidence: 0.50,
          note: '각인이 잘 안 보임',
        ),
      );
      expect(m.result.totalCount, greaterThanOrEqualTo(100));
      expect(m.best!.itemName, contains('알키록산정'));
      expect(isAmbiguousOverbroadMatch(m), isTrue);
      expect(m.markDetected, isFalse, reason: '메모에 마크/불확실 키워드가 없어도 1글자 한쪽 각인이면 차단');
    });

    test('실제 DB — 앞 V(원형·하양·정제·40%) → 대량 일치(≥100) 비브락스정 · isAmbiguousOverbroadMatch == true', () {
      final m = matchAiPillGuess(
        _db,
        const AiPillGuess(
          frontImprint: 'V',
          backImprint: '',
          shape: '원형',
          color: '하양',
          form: '정제',
          confidence: 0.40,
        ),
      );
      expect(m.result.totalCount, greaterThanOrEqualTo(100));
      expect(m.best!.itemName, contains('비브락스정'));
      expect(isAmbiguousOverbroadMatch(m), isTrue);
    });
  });

  // ───────────────────────────── 2세트 추가: 아클라오정 → 가이콜캡슐 오답 방지 ─────────────────────────────

  group('v2.30.2 2세트 — AIC → 가이콜캡슐(경질캡슐) 오답 방지 · 기기 OCR 보조 후보', () {
    test('앞 AIC(타원형·하양·정제·55%) → 가이콜캡슐(KAI COL) 제형 불일치 · 약한 내부 부분 각인 매칭으로 가드된다', () {
      final m = matchAiPillGuess(
        _db,
        const AiPillGuess(
          frontImprint: 'AIC',
          backImprint: '',
          shape: '타원형',
          color: '하양',
          form: '정제',
          confidence: 0.55,
          note: '흰색 타원정, 각인 AIC(A/C 가능)',
        ),
      );
      expect(m.best, isNotNull);
      expect(m.best!.itemName, contains('가이콜캡슐'));
      // AI=정제 vs DB=경질캡슐 → 정반대 제형
      expect(m.formConflict, isTrue);
      expect(m.guardedMismatch, isTrue);
      // AIC → KAI COL : 공백을 뗀 KAICOL 중간에 걸린 약한 부분 일치
      expect(m.weakImprintMismatch, isTrue);
      expect(isOppositeDosageForm(aiForm: '정제', item: m.best!), isTrue);
      expect(isWeakSubstringImprintMatch(item: m.best!, frontTxt: 'AIC'), isTrue);
    });

    test('deviceOcrHint: AC 전달 시 기기 OCR 후보로 아클라오정625밀리그램(AC A625)이 보조 후보에 잡힌다', () {
      final m = matchAiPillGuess(
        _db,
        const AiPillGuess(
          frontImprint: 'AIC',
          backImprint: '',
          shape: '타원형',
          color: '하양',
          form: '정제',
          confidence: 0.55,
          note: '흰색 타원정, 각인 AIC(A/C 가능)',
        ),
        deviceOcrHint: 'AC',
      );
      final ocrAlt = m.similarImprintAlternatives.where((a) => a.label == '기기 OCR 후보: AC').toList();
      expect(ocrAlt, isNotEmpty, reason: '기기 OCR이 읽은 2글자 이상 각인 AC가 보조 후보로 검색되어야 한다');
      expect(ocrAlt.first.result.isStrictMatch, isTrue, reason: '타원형·하양·정제 외형 조건이 맞는 후보만 남는다');
      expect(ocrAlt.first.result.totalCount, 16);
      expect(ocrAlt.first.result.items.any((it) => it.itemName.contains('아클라오정625밀리그램')), isTrue);
      expect(ocrAlt.first.result.items.length, lessThanOrEqualTo(similarAltExternalMaxItemsPerGroup));
    });

    test('메모 괄호 후보(A/C 가능 → AC)만으로도 기기 OCR 없이 보조 후보가 잡힌다', () {
      final m = matchAiPillGuess(
        _db,
        const AiPillGuess(
          frontImprint: 'AIC',
          backImprint: '',
          shape: '타원형',
          color: '하양',
          form: '정제',
          confidence: 0.55,
          note: '흰색 타원정, 각인 AIC(A/C 가능)',
        ),
      );
      final noteAlt = m.similarImprintAlternatives.where((a) => a.label == '메모 후보: AC').toList();
      expect(noteAlt, isNotEmpty);
      expect(noteAlt.first.result.items.any((it) => it.itemName.contains('아클라오정625밀리그램')), isTrue);
    });

    test('제형 정반대 처리 — 같은 제형 후보가 있으면 정반대 제형을 뒤로 내리고, 정반대뿐이면 formConflict', () {
      PillItem pill(String name, String form) => PillItem.fromJson({
            'ITEM_SEQ': name,
            'ITEM_NAME': name,
            'PRINT_FRONT': 'XQ9',
            'PRINT_BACK': '',
            'COLOR_CLASS1': '하양',
            'COLOR_CLASS2': '',
            'CLASS_NAME': '기타',
            'DRUG_SHAPE': '타원형',
            'CHART': '하양 타원형 $form',
            'FORM_CODE_NAME': form,
            'ITEM_IMAGE': '',
          });
      final capsule = pill('테스트캡슐', '경질캡슐제, 산제');
      final tablet = pill('테스트정', '필름코팅정');
      // 정반대 제형뿐이면 formConflict
      final onlyOpp = adjustOppositeDosageFormCandidates(
        PillSearchResult(items: [capsule], isStrictMatch: false, totalCount: 1),
        '정제',
      );
      expect(onlyOpp.formConflict, isTrue);
      // 같은 제형 후보가 있으면 정제를 앞으로, 캡슐을 뒤로
      final both = adjustOppositeDosageFormCandidates(
        PillSearchResult(items: [capsule, tablet], isStrictMatch: false, totalCount: 2),
        '정제',
      );
      expect(both.formConflict, isFalse);
      expect(both.reordered, isTrue);
      expect(both.result.items.first.itemName, '테스트정');
      expect(both.result.items.last.itemName, '테스트캡슐');
      // AI가 캡슐(경질)로 읽으면 반대로 정제가 정반대
      expect(isOppositeDosageForm(aiForm: '경질', item: tablet), isTrue);
      expect(isOppositeDosageForm(aiForm: '경질', item: capsule), isFalse);
      expect(isOppositeDosageForm(aiForm: null, item: capsule), isFalse);
    });

    test('약한 부분 각인 매칭 — AIC(3자) → KAI COL 내부는 약한 매칭, 토큰 일치·접두·2자 이하는 아님', () {
      PillItem pill(String front, String back) => PillItem.fromJson({
            'ITEM_SEQ': '$front/$back',
            'ITEM_NAME': '테스트$front',
            'PRINT_FRONT': front,
            'PRINT_BACK': back,
            'COLOR_CLASS1': '하양',
            'COLOR_CLASS2': '',
            'CLASS_NAME': '기타',
            'DRUG_SHAPE': '원형',
            'CHART': '하양 원형 정제',
            'FORM_CODE_NAME': '필름코팅정',
            'ITEM_IMAGE': '',
          });
      final glicol = pill('KAI COL', '');
      expect(isWeakSubstringImprintMatch(item: glicol, frontTxt: 'AIC'), isTrue);
      expect(isWeakSubstringImprintMatch(item: glicol, frontTxt: 'KAI'), isFalse, reason: '단어 경계(토큰 접두) 일치');
      expect(isWeakSubstringImprintMatch(item: glicol, frontTxt: 'KAIC'), isTrue, reason: 'KAI·COL 두 토큰에 걸친 공백 뗀 접두');
      final aclao = pill('AC A625', '');
      expect(isWeakSubstringImprintMatch(item: aclao, frontTxt: 'A625'), isFalse, reason: '토큰 경계 일치');
      expect(isWeakSubstringImprintMatch(item: aclao, frontTxt: 'AC'), isFalse, reason: '2자 이하는 약한 매칭으로 보지 않는다');
      expect(isWeakSubstringImprintMatch(item: aclao, frontTxt: 'CA6'), isTrue, reason: 'ACA625 내부 중간 매칭');
    });

    test('extractAlternativeImprintHints — 기기 OCR 2글자 이상 토큰 · 메모 괄호 슬래시 후보만 추출', () {
      final h1 = extractAlternativeImprintHints(deviceOcrHint: 'AC');
      expect(h1.map((e) => e.imprint), contains('AC'));
      expect(h1.first.source, 'ocr');
      expect(h1.first.label, '기기 OCR 후보: AC');
      final h2 = extractAlternativeImprintHints(note: '흰색 타원정, 각인 AIC(A/C 가능)');
      expect(h2.map((e) => e.imprint), contains('AC'));
      expect(h2.first.source, 'note');
      expect(h2.first.label, '메모 후보: AC');
      expect(extractAlternativeImprintHints(note: '함량(0.5mg) 추정'), isEmpty);
      expect(extractAlternativeImprintHints(deviceOcrHint: 'A'), isEmpty, reason: '1글자 OCR 토큰은 보조 후보로 쓰지 않는다');
    });

    testWidgets('낱말 1정 — AIC(55%) + 기기 OCR AC → 제형 불일치 경고 · 1순위 카드 숨김 · "기기 OCR 후보: AC" 칩으로 아클라오정625', (tester) async {
      final client = _FakeClient()
        ..singleResult = const AiSinglePillResult(
          frontImprint: 'AIC',
          backImprint: '',
          shape: '타원형',
          color: '하양',
          form: '정제',
          confidence: 0.55,
          note: '흰색 타원정, 각인 AIC(A/C 가능)',
        );
      final picker = _FakePicker()..cameraImage = ScanImage(bytes: _whitePng16(), mimeType: 'image/png');
      final ocr = _FakeOcrReader('AC');
      await _pumpShell(tester, client: client, picker: picker, ocrReader: ocr, size: const Size(412, 2800));

      await _tap(tester, find.byKey(const Key('search-ai-camera')));
      await _pumpUntil(tester, () => find.byKey(const Key('search-ai-result')).evaluate().isNotEmpty);
      await _settle(tester);

      // 기존 기기 OCR 경고는 그대로 유지 (기기 판독: AC / AI 판독: AIC)
      expect(ocr.calls, 1);
      expect(find.byKey(const Key('search-ai-ocr-warning')), findsOneWidget);
      // 제형 불일치 · 약한 부분 각인 경고
      final warning = find.byKey(const Key('search-mismatch-warning'));
      expect(warning, findsOneWidget);
      expect(find.descendant(of: warning, matching: find.textContaining('각인·제형 불일치 가능')), findsOneWidget);
      expect(find.descendant(of: warning, matching: find.textContaining('제형 불일치')), findsOneWidget);
      // 1순위 확정 카드(가이콜캡슐)는 기본 숨김
      expect(find.byKey(const Key('imprint-result-0')), findsNothing);
      // 기기 OCR 후보 칩이 바로 보인다
      expect(find.textContaining('기기 OCR 후보: AC'), findsOneWidget);
      // 칩을 탭하면 후보 목록(상위 6건)이 펼쳐지고, 아클라오정625밀리그램이 포함된다 · 상세 시트로 연결
      await _tap(tester, find.byKey(const Key('search-similar-alt-chip-0')));
      expect(find.byKey(const Key('search-similar-alt-0-item-0')), findsOneWidget);
      expect(find.textContaining('아클라오정625밀리그램'), findsWidgets);
      final aclaoIdx = find.byKey(const Key('search-similar-alt-0-item-5'));
      expect(aclaoIdx, findsOneWidget);
      await _tap(tester, aclaoIdx);
      expect(find.byType(PillDetailSheet), findsOneWidget);
      expect(find.textContaining('아클라오정625밀리그램'), findsWidgets);
      _expectNoEmoji(tester, 'AIC → 기기 OCR 보조 후보');
      expect(tester.takeException(), isNull);
    });
  });
}
