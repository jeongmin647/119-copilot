// 119 약물스캔 — v2.23 AI 판독 프롬프트 안전 규칙 · 분할선/보조색상 필드 · 사진 화질·전처리 ·
//   저신뢰 자동 재판독(최대 3회 다수결, M1) · 혼동 이웃 1탭 칩 상시 표시+그룹 보강(H7) · 오인식 신고(H9) 테스트

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';

import '../lib/core/ai_db_match.dart';
import '../lib/core/ai_settings_store.dart';
import '../lib/core/ai_vision_client.dart';
import '../lib/core/app_nav.dart';
import '../lib/core/app_theme.dart';
import '../lib/core/bookmark_store.dart';
import '../lib/core/guidelines_data.dart';
import '../lib/core/misread_report_store.dart';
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

/// 16x16 흰색 PNG (위젯 테스트용 유효 이미지)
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

/// 판독 순서대로 다른 결과를 돌려주는 가짜 AI 클라이언트 (다수결 테스트용)
class _SeqClient implements AiVisionClient {
  List<AiSinglePillResult> singleQueue;
  List<AiMultiPillResult> multiQueue;
  int singleCalls = 0;
  int multiCalls = 0;
  int multiBackCalls = 0;

  _SeqClient({
    this.singleQueue = const [],
    this.multiQueue = const [],
  });

  @override
  Future<AiSinglePillResult> analyzeSinglePill(
    AiSettings settings,
    Uint8List imageBytes, {
    String mimeType = 'image/jpeg',
    Uint8List? backImageBytes,
    String? backMimeType,
  }) async {
    final i = singleCalls;
    singleCalls++;
    if (singleQueue.isEmpty) return const AiSinglePillResult();
    return i < singleQueue.length ? singleQueue[i] : singleQueue.last;
  }

  @override
  Future<AiMultiPillResult> analyzeMultiplePills(
    AiSettings settings,
    Uint8List imageBytes, {
    String mimeType = 'image/jpeg',
    Uint8List? backImageBytes,
    String? backMimeType,
  }) async {
    final i = multiCalls;
    multiCalls++;
    if (backImageBytes != null) multiBackCalls++;
    if (multiQueue.isEmpty) return const AiMultiPillResult(pills: []);
    return i < multiQueue.length ? multiQueue[i] : multiQueue.last;
  }

  @override
  Future<AiRxResult> analyzePrescription(
    AiSettings settings,
    Uint8List imageBytes, {
    String mimeType = 'image/jpeg',
  }) async =>
      const AiRxResult(drugNames: []);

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
    '${Directory.systemTemp.path}${Platform.pathSeparator}pillscan_v223_${tag}_${DateTime.now().microsecondsSinceEpoch}.json',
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

/// AppShell + AI 설정/가짜 클라이언트/가짜 사진 선택기/오인식 신고 저장소 주입 (합성 DB 사용)
Future<MisreadReportStore> _pumpShell(
  WidgetTester tester, {
  required List<PillItem> db,
  required AiVisionClient client,
  required ScanImagePicker picker,
  AppTab tab = AppTab.singlePill,
  Size size = const Size(412, 1800),
  bool dark = false,
  MisreadReportStore? misreadStore,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final store = AiSettingsStore(file: _tmpFile('ai_settings'));
  await store.save(const AiSettings(geminiApiKey: 'TEST_KEY'));
  final backup = _tmpFile('bm_backup');
  final mstore = misreadStore ?? MisreadReportStore.memory();
  await tester.pumpWidget(
    AiScope(
      store: store,
      client: client,
      picker: picker,
      child: BookmarkScope(
        store: BookmarkStore(backupFile: backup),
        child: MisreadReportScope(
          store: mstore,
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
  return mstore;
}

/// 실제 내장 DB + PillScanApp 홈에서 낱알 1정 각인 검색 화면까지 진입
Future<void> _pumpHome(WidgetTester tester, {Size size = const Size(412, 1500), MisreadReportStore? misreadStore}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(PillScanApp(
    splashDuration: Duration.zero,
    recentStore: RecentPillsStore.memory(),
    themeStore: ThemeStore.memory(),
    misreadStore: misreadStore ?? MisreadReportStore.memory(),
  ));
  await _waitFor(tester, find.byType(HomeScreen));
  await _tap(tester, find.byKey(const Key('home-card-single')));
}

/// JPEG 바이트에 EXIF Orientation 태그(APP1)를 끼워 넣는다 (카메라 회전 사진 재현용)
Uint8List _withExifOrientation(Uint8List jpg, int orientation) {
  final exifPayload = <int>[
    0x45, 0x78, 0x69, 0x66, 0x00, 0x00, // Exif\0\0
    0x49, 0x49, 0x2A, 0x00, 0x08, 0x00, 0x00, 0x00, // II, 42, IFD offset 8
    0x01, 0x00, // 1 IFD entry
    0x12, 0x01, 0x03, 0x00, 0x01, 0x00, 0x00, 0x00, orientation & 0xFF, 0x00, 0x00, 0x00,
    0x00, 0x00, 0x00, 0x00,
  ];
  final segLen = exifPayload.length + 2;
  final out = BytesBuilder();
  out.add(jpg.sublist(0, 2));
  out.add([0xFF, 0xE1, (segLen >> 8) & 0xFF, segLen & 0xFF]);
  out.add(exifPayload);
  out.add(jpg.sublist(2));
  return out.toBytes();
}

/// 200×100 흰 바탕 + 왼쪽 위 빨간 사각형 이미지에 EXIF 회전(6: 시계 90°)을 입힌 JPEG
Uint8List _rotatedCameraJpeg({int width = 200, int height = 100, int orientation = 6}) {
  final im = img.Image(width: width, height: height);
  img.fill(im, color: img.ColorRgb8(255, 255, 255));
  img.fillRect(im, x1: 0, y1: 0, x2: (width * 0.2).round(), y2: (height * 0.4).round(),
      color: img.ColorRgb8(255, 0, 0));
  final jpg = img.encodeJpg(im, quality: 92);
  return orientation == 1 ? jpg : _withExifOrientation(jpg, orientation);
}

class _ReturningPicker extends ImagePicker {
  Uint8List? bytes;
  String name = 'pill.jpg';
  ImageSource? lastSource;
  double? lastMaxWidth;
  double? lastMaxHeight;
  int? lastImageQuality;

  @override
  Future<XFile?> pickImage({
    required ImageSource source,
    double? maxWidth,
    double? maxHeight,
    int? imageQuality,
    CameraDevice preferredCameraDevice = CameraDevice.rear,
    bool requestFullMetadata = true,
  }) async {
    lastSource = source;
    lastMaxWidth = maxWidth;
    lastMaxHeight = maxHeight;
    lastImageQuality = imageQuality;
    final b = bytes;
    if (b == null) return null;
    return XFile.fromData(b, path: name, mimeType: 'image/jpeg');
  }
}

void main() {
  setUpAll(() {
    _db = decodePillDbGz(File('assets/pills_db.json.gz').readAsBytesSync());
  });

  tearDown(_deleteTmpFiles);

  // ───────────────────────────── H1 — 프롬프트 안전 규칙 ─────────────────────────────

  group('v2.23 AI 프롬프트 안전 규칙 이식 (H1)', () {
    test('단일·다중 · 1장·2장 프롬프트 모두 분할선·두 줄·곡선·무지·회전·보이지 않는 면 규칙을 포함한다', () {
      final prompts = [
        buildAiSinglePillPrompt(),
        buildAiSinglePillPrompt(withBack: true),
        buildAiMultiPillPrompt(),
        buildAiMultiPillPrompt(withBack: true),
      ];
      for (final p in prompts) {
        expect(p, contains('음각 분할선'), reason: '분할선 규칙');
        expect(p, contains("'1', 'I', 'L', 'T'"), reason: '분할선을 1·I·T 같은 글자로 읽지 말 것');
        expect(p, contains('위→아래'), reason: '두 줄 각인 위→아래 합치기');
        expect(p, contains('DWLXN'), reason: '두 줄 각인 예시 D·W / LXN → DWLXN');
        expect(p, contains('12시'), reason: '원형 테두리 곡선 각인은 12시부터');
        expect(p, contains('AML5'), reason: '곡선 각인 예시');
        expect(p, contains('무지 면'), reason: '무지 면은 빈값');
        expect(p, contains('90°·180°·270°'), reason: '회전된 사진도 글자 방향대로 바로 읽기');
        expect(p, contains('보이지 않는'), reason: '보이지 않는 면 추측 금지');
        expect(p, contains('추측하지'), reason: '추측 금지');
      }
    });

    test('line · color2 필드와 색·모양 선택지 짧은 설명이 프롬프트에 들어 있다', () {
      for (final p in [
        buildAiSinglePillPrompt(),
        buildAiSinglePillPrompt(withBack: true),
        buildAiMultiPillPrompt(),
        buildAiMultiPillPrompt(withBack: true),
      ]) {
        expect(p, contains('"line"'));
        expect(p, contains('"color2"'));
        expect(p, contains('없음|+형|-형|기타|모름'));
        expect(p, contains('장방형(캡슐처럼 긴 네모)'), reason: '모양 선택지 짧은 설명');
        expect(p, contains('하양(흰색)'), reason: '색상 선택지 짧은 설명');
        expect(p, contains('괄호 설명은 참고용'));
      }
      expect(shapeOptionHints['장방형'], '캡슐처럼 긴 네모');
      expect(colorOptionHints['하양'], '흰색');
      expect(colorOptionHints.length, colorOptions.length);
      expect(shapeOptionHints.keys.toSet(), shapeOptions.toSet());
    });

    test('처방전 프롬프트에도 회전 사진 글자 방향 판독 규칙이 들어 있다', () {
      final rx = buildAiRxPrompt();
      expect(rx, contains('90°·180°·270°'));
      expect(rx, contains('글자 방향'));
    });
  });

  // ───────────────────────────── H2 — line · color2 파싱 ─────────────────────────────

  group('v2.23 AI 응답 line · color2 파싱 (H2)', () {
    test('single_pill — line·color2 파싱 · 누락/별칭 키 처리', () {
      final r = parseSinglePillAiResponse('''{
        "front_imprint": "DWLXN", "back_imprint": "",
        "shape": "장방형", "color": "하양", "color2": "노랑", "form": "경질",
        "line": "-형", "confidence": 0.88, "note": ""
      }''');
      expect(r.frontImprint, 'DWLXN');
      expect(r.color2, '노랑');
      expect(r.line, '-형');

      final alt = parseSinglePillAiResponse('''{
        "front_imprint": "75", "color": "분홍", "color_class2": "", "split_line": "모름"
      }''');
      expect(alt.color2, '');
      expect(alt.line, '모름');

      final missing = parseSinglePillAiResponse('{"front_imprint": "75"}');
      expect(missing.line, '');
      expect(missing.color2, '');
    });

    test('multi_pill — 알약별 line·color2 파싱', () {
      final r = parseMultiPillAiResponse('''{
        "pills": [
          {"front_imprint": "75", "back_imprint": "1171", "shape": "원형", "color": "분홍", "color2": "", "form": "정제", "line": "없음"},
          {"front_imprint": "AB12", "back_imprint": "CD", "shape": "장방형", "color": "하양", "color2": "파랑", "form": "경질", "line": "+형"}
        ]
      }''');
      expect(r.pills.length, 2);
      expect(r.pills[0].line, '없음');
      expect(r.pills[0].color2, '');
      expect(r.pills[1].color2, '파랑');
      expect(r.pills[1].line, '+형');
    });

    test('formatAiSingleReading · formatAiPillGuessReading — 보조색·분할선 포함', () {
      const r = AiSinglePillResult(
        frontImprint: 'AB12',
        shape: '장방형',
        color: '하양',
        color2: '파랑',
        form: '경질',
        line: '+형',
      );
      final s = formatAiSingleReading(r);
      expect(s, contains('앞 AB12'));
      expect(s, contains('보조색 파랑'));
      expect(s, contains('분할선 +형'));
      const g = AiPillGuess(name: '테스트캡슐', frontImprint: 'AB12', color2: '파랑', line: '-형');
      final gs = formatAiPillGuessReading(g);
      expect(gs, contains('약품명 테스트캡슐'));
      expect(gs, contains('보조색 파랑'));
      expect(gs, contains('분할선 -형'));
    });
  });

  // ───────────────────────────── H2 — 매칭 반영 ─────────────────────────────

  group('v2.23 line · color2 매칭 반영 (H2)', () {
    test('matchAiPillGuess — 보조색상(color2)까지 대조해 2색 캡슐 후보를 구분한다', () {
      final db = [
        _pill(name: '테스트파랑캡슐', front: 'AB12', back: 'CD34', color: '하양', color2: '파랑', shape: '장방형', form: '경질캡슐'),
        _pill(name: '테스트노랑캡슐', front: 'AB12', back: 'CD34', color: '하양', color2: '노랑', shape: '장방형', form: '경질캡슐'),
      ];
      final m = matchAiPillGuess(
        db,
        const AiPillGuess(
          frontImprint: 'AB12',
          backImprint: 'CD34',
          shape: '장방형',
          color: '하양',
          color2: '파랑',
          form: '경질',
          line: '없음',
        ),
      );
      expect(m.color2, '파랑');
      expect(m.result.isStrictMatch, isTrue);
      expect(m.best!.itemName, '테스트파랑캡슐');
      // color2가 없으면 두 후보 모두 엄격 일치 후보가 된다
      final without = matchAiPillGuess(
        db,
        const AiPillGuess(frontImprint: 'AB12', backImprint: 'CD34', shape: '장방형', color: '하양', form: '경질', line: '없음'),
      );
      expect(without.result.totalCount, 2);
    });

    test('matchAiPillGuess — 분할선(line) 조건이 후보 순위에 반영된다', () {
      final db = [
        _pill(name: '테스트분할선정', front: 'ZXQ9', color: '하양', shape: '원형', lineFront: '-', lineBack: '-'),
        _pill(name: '테스트무분할정', front: 'ZXQ9', color: '하양', shape: '원형'),
      ];
      final withLine = matchAiPillGuess(
        db,
        const AiPillGuess(frontImprint: 'ZXQ9', shape: '원형', color: '하양', form: '정제', line: '-형'),
      );
      expect(withLine.line, '-형');
      expect(withLine.best!.itemName, '테스트분할선정');

      final noLine = matchAiPillGuess(
        db,
        const AiPillGuess(frontImprint: 'ZXQ9', shape: '원형', color: '하양', form: '정제', line: '없음'),
      );
      expect(noLine.best!.itemName, '테스트무분할정');

      // 분할선 '모름'은 조건에서 빠진다 (line null)
      final unknown = matchAiPillGuess(
        db,
        const AiPillGuess(frontImprint: 'ZXQ9', shape: '원형', color: '하양', form: '정제', line: '모름'),
      );
      expect(unknown.line, isNull);
    });

    testWidgets('낱알 1정 — AI 응답의 color2·line이 보조색상·분할선 필터 칩에 반영된다', (tester) async {
      final db = [
        _pill(name: '테스트파랑캡슐', front: 'AB12', back: 'CD34', color: '하양', color2: '파랑', shape: '장방형', form: '경질캡슐', lineFront: '+'),
      ];
      final client = _SeqClient(singleQueue: const [
        AiSinglePillResult(
          frontImprint: 'AB12',
          backImprint: 'CD34',
          shape: '장방형',
          color: '하양',
          color2: '파랑',
          form: '경질',
          line: '+형',
          confidence: 0.9,
        ),
      ]);
      final picker = _FakePicker()..cameraImage = ScanImage(bytes: _whitePng16(), mimeType: 'image/png');
      await _pumpShell(tester, db: db, client: client, picker: picker);

      await _tap(tester, find.byKey(const Key('search-ai-camera')));
      await _pumpUntil(tester, () => find.byKey(const Key('search-ai-result')).evaluate().isNotEmpty);
      await _settle(tester);
      expect(client.singleCalls, 1, reason: 'DB 엄격 일치 1건 → 고신뢰 → 1회만 호출');
      expect(find.descendant(of: find.byKey(const Key('filter-color2')), matching: find.text('파랑')), findsOneWidget);
      expect(find.descendant(of: find.byKey(const Key('filter-line')), matching: find.text('+형')), findsOneWidget);
      expect(find.textContaining('AI 판독: 앞 AB12 · 뒤 CD34 · 장방형 · 하양 · 파랑 · 경질'), findsOneWidget);
      expect(find.textContaining('분할선 +형'), findsWidgets);
      final card = tester.widget<PillResultCard>(find.byKey(const Key('imprint-result-0')));
      expect(card.item.itemName, '테스트파랑캡슐');
    });
  });

  // ───────────────────────────── H3/M2 — 사진 화질·전처리 ─────────────────────────────

  group('v2.23 사진 화질·전처리 보강 (H3/M2)', () {
    test('화질 상수 — 1600px · 품질 85 · 대비 1.35 · 선명도 1.6 · 처방전 1024px · 품질 78', () {
      expect(scanImageMaxEdge, 1600);
      expect(scanImageQuality, 85);
      expect(scanImageContrast, 1.35);
      expect(scanImageSharpness, 1.6);
      expect(rxScanImageMaxEdge, 1024);
      expect(rxScanImageQuality, 78);
    });

    test('preprocessScanImage — 긴 변 1600px로 축소하고 JPEG로 다시 인코딩한다', () {
      final src = img.Image(width: 3200, height: 1600);
      img.fill(src, color: img.ColorRgb8(200, 200, 200));
      final raw = img.encodeJpg(src, quality: 90);
      final out = preprocessScanImage(raw);
      expect(out, isNotNull);
      expect(out!.length, greaterThan(2));
      expect(out[0], 0xFF);
      expect(out[1], 0xD8, reason: 'JPEG SOI');
      final dec = img.decodeImage(out)!;
      expect(dec.width, 1600);
      expect(dec.height, 800);
    });

    test('preprocessScanImage — 대비 1.35 보정이 명암 차이를 키운다 (보정 없음과 다른 바이트)', () {
      final src = img.Image(width: 64, height: 64);
      img.fillRect(src, x1: 0, y1: 0, x2: 32, y2: 64, color: img.ColorRgb8(105, 105, 105));
      img.fillRect(src, x1: 32, y1: 0, x2: 64, y2: 64, color: img.ColorRgb8(150, 150, 150));
      final raw = img.encodeJpg(src, quality: 95);

      final plain = preprocessScanImage(raw, contrast: 1.0, sharpness: 1.0)!;
      final enhanced = preprocessScanImage(raw)!; // 기본: 대비 1.35 · 선명도 1.6
      expect(enhanced, isNot(equals(plain)), reason: '대비·선명도 보정으로 다시 칠해진 바이트');

      double contrastOf(Uint8List jpgBytes) {
        final d = img.decodeImage(jpgBytes)!;
        var l = 0.0, r = 0.0;
        for (var y = 8; y < 56; y++) {
          for (var x = 4; x < 28; x++) {
            l += d.getPixel(x, y).luminance;
          }
          for (var x = 36; x < 60; x++) {
            r += d.getPixel(x, y).luminance;
          }
        }
        return r - l;
      }

      final plainDiff = contrastOf(plain);
      final enhancedDiff = contrastOf(enhanced);
      expect(enhancedDiff, greaterThan(plainDiff + 5), reason: '대비 1.35 → 두 톤의 차이가 벌어진다');
    });

    test('preprocessScanImage — 선명도 1.6 보정이 경계 픽셀을 날카롭게 만든다', () {
      final src = img.Image(width: 64, height: 64);
      img.fill(src, color: img.ColorRgb8(60, 60, 60));
      img.fillRect(src, x1: 32, y1: 0, x2: 64, y2: 64, color: img.ColorRgb8(200, 200, 200));
      final raw = img.encodeJpg(src, quality: 95);

      final contrastOnly = preprocessScanImage(raw, contrast: 1.35, sharpness: 1.0)!;
      final sharp = preprocessScanImage(raw, contrast: 1.35, sharpness: 1.6)!;
      expect(sharp, isNot(equals(contrastOnly)));

      // 경계 바로 옆 픽셀의 밝기 차이(경사)가 더 커진다
      double edgeDelta(Uint8List jpgBytes) {
        final d = img.decodeImage(jpgBytes)!;
        final a = d.getPixel(31, 32).luminance;
        final b = d.getPixel(32, 32).luminance;
        final c = d.getPixel(30, 32).luminance;
        final e = d.getPixel(33, 32).luminance;
        return ((a - c).abs() + (e - b).abs()).toDouble();
      }

      expect(edgeDelta(sharp), greaterThan(edgeDelta(contrastOnly)));
    });

    test('preprocessScanImage — EXIF 회전(90°)을 반영해 세로 사진으로 물리 회전한다', () {
      final raw = _rotatedCameraJpeg(width: 200, height: 100, orientation: 6);
      // 원본 JPEG 디코드: 200×100 (image 패키지 디코더가 EXIF 회전을 반영해 100×200으로 이미 돌려 준다)
      final out = preprocessScanImage(raw)!;
      final dec = img.decodeImage(out)!;
      expect(dec.width, 100);
      expect(dec.height, 200, reason: '90° 회전 반영 → 세로 100×200');
      // 왼쪽 위 빨간 사각형이 시계 90° 회전해 오른쪽 위로 이동한다
      final red = dec.getPixel(80, 20);
      expect(red.r, greaterThan(180));
      expect(red.g, lessThan(90));
      expect(red.b, lessThan(90));
      final white = dec.getPixel(20, 20);
      expect(white.r, greaterThan(200));
      expect(white.g, greaterThan(200));
    });

    test('preprocessScanImageAsync — 낱알은 1600px·보정, 처방전은 1024px·보정 없음 + EXIF 회전', () async {
      final raw = _rotatedCameraJpeg(width: 2400, height: 1200, orientation: 6); // 회전 후 1200×2400
      final single = await preprocessScanImageAsync(raw, useIsolate: false);
      expect(single, isNotNull);
      final sd = img.decodeImage(single!)!;
      expect(sd.width > sd.height, isFalse, reason: '세로 사진 유지');
      expect(sd.height, 1600, reason: '긴 변 1600px');
      expect(sd.width, 800);

      final rx = await preprocessScanImageAsync(raw, prescription: true, useIsolate: false);
      expect(rx, isNotNull);
      final rd = img.decodeImage(rx!)!;
      expect(rd.height, 1024, reason: '처방전은 기존 1024px 유지');
      expect(rd.width, 512);

      // 손상 바이트 → null (호출부가 원본 유지)
      expect(await preprocessScanImageAsync(Uint8List.fromList([1, 2, 3]), useIsolate: false), isNull);
      expect(preprocessScanImage(Uint8List.fromList([9, 8, 7])), isNull);
    });

    test('ImagePickerAdapter — 실제 사진을 전처리해 JPEG로 반환 (낱알 1600/85 · 처방전 1024/78)', () async {
      final rec = _ReturningPicker();
      final adapter = ImagePickerAdapter(picker: rec, useIsolate: false);

      // 낱알: 2400×1200 + EXIF 90° → 800×1600 JPEG
      rec.bytes = _rotatedCameraJpeg(width: 2400, height: 1200, orientation: 6);
      final single = await adapter.captureFromCamera();
      expect(single, isNotNull);
      expect(single!.mimeType, 'image/jpeg');
      expect(rec.lastMaxWidth, 1600);
      expect(rec.lastImageQuality, 85);
      final sd = img.decodeImage(single.bytes)!;
      expect(sd.height, 1600);
      expect(sd.width, 800);

      // 처방전: 같은 사진 → 512×1024 JPEG · 요청 옵션은 1024/78
      rec.bytes = _rotatedCameraJpeg(width: 2400, height: 1200, orientation: 6);
      final rx = await adapter.pickPrescriptionFromGallery();
      expect(rx, isNotNull);
      expect(rx!.mimeType, 'image/jpeg');
      expect(rec.lastSource, ImageSource.gallery);
      expect(rec.lastMaxWidth, 1024);
      expect(rec.lastMaxHeight, 1024);
      expect(rec.lastImageQuality, 78);
      final rd = img.decodeImage(rx.bytes)!;
      expect(rd.height, 1024);
      expect(rd.width, 512);

      // v2.29 — 디코드 불가 바이트(손상 사진)는 EXIF/GPS가 포함될 수 있는 원본을 그대로 보내지 않고 차단한다
      rec.bytes = Uint8List.fromList([9, 8, 7]);
      rec.name = 'broken.png';
      await expectLater(
        () => adapter.captureFromCamera(),
        throwsA(isA<AiVisionException>()),
        reason: '전처리 실패 시 원본 바이트를 무방비로 전송하지 않는다',
      );
    });

    testWidgets('AI 스캔 카드에 촬영 안내 1줄(알약이 화면 가로 절반 이상 차게, 그림자 없이, 각인에 초점)이 표시된다', (tester) async {
      final client = _SeqClient();
      final picker = _FakePicker();
      await _pumpShell(tester, db: _db.take(0).toList(), client: client, picker: picker);
      expect(find.byKey(const Key('search-ai-photo-tip')), findsOneWidget);
      expect(find.text(aiPhotoTipLine), findsOneWidget);
      expect(aiPhotoTipLine, '알약을 가로 절반 이상 차게 · 각인에 초점');

      await _tap(tester, find.byKey(const Key('tab-multi')));
      expect(find.byKey(const Key('multi-ai-photo-tip')), findsOneWidget);
      expect(find.text(aiMultiPhotoTipLine), findsOneWidget);
    });
  });

  // ───────────────────────────── M1 — 저신뢰 자동 재판독 ─────────────────────────────

  group('v2.23 저신뢰 자동 재판독 · 다수결 (M1)', () {
    test('isLowConfidenceAiReading — 각인 없음 · 분할선 모름 · 외형 모름 · DB 0건 · 후보 6건 이상+이름 불일치', () {
      bool check({
        String front = '75',
        String back = '1171',
        String? line = '없음',
        String? color = '분홍',
        String? shape = '원형',
        String? form = '정제',
        int? dbTotal = 1,
        List<PillItem>? dbItems,
        String nameHint = '',
      }) =>
          isLowConfidenceAiReading(
            frontImprint: front,
            backImprint: back,
            line: line,
            color: color,
            shape: shape,
            form: form,
            dbTotal: dbTotal,
            dbItems: dbItems,
            nameHint: nameHint,
          );

      // 고신뢰
      expect(check(), isFalse);
      // 각인 없음
      expect(check(front: '', back: ''), isTrue);
      // 분할선 미기재/모름
      expect(check(line: ''), isTrue);
      expect(check(line: '모름'), isTrue);
      expect(check(line: null), isTrue);
      // 색·모양·제형 모두 모름
      expect(check(color: null, shape: null, form: null), isTrue);
      expect(check(color: null, shape: null, form: null, line: '모름'), isTrue);
      // DB 0건
      expect(check(dbTotal: 0), isTrue);
      // DB 6건 이상 + 약품명 불일치 → 저신뢰 / 일치하면 고신뢰
      final items = [
        _pill(name: '타이레놀정500밀리그램', front: '75'),
        _pill(name: '아스피린정', front: '75'),
      ];
      expect(check(dbTotal: 6, dbItems: items), isTrue);
      expect(check(dbTotal: 6, dbItems: items, nameHint: '타이레놀'), isFalse);
      // DB 5건 이하는 고신뢰
      expect(check(dbTotal: 5, dbItems: items), isFalse);
    });

    test('majorityPick — 과반(2표 이상) 값 · 과반 없으면 tieFallback', () {
      expect(majorityPick(['A', 'A', 'B'], 'X'), 'A');
      expect(majorityPick(['A', 'B', 'A'], 'X'), 'A');
      expect(majorityPick(['A', 'B', 'B'], 'X'), 'B');
      expect(majorityPick(['A', 'B', 'C'], 'X'), 'X');
      expect(majorityPick(<String>[], 'X'), 'X');
      expect(majorityPick([1, 1, 2], 9), 1);
    });

    test('mergeSingleReadings — 필드별 다수결 · 분할선 과반 없으면 모름', () {
      final merged = mergeSingleReadings(const [
        AiSinglePillResult(
            frontImprint: '75', backImprint: '1171', shape: '원형', color: '분홍', form: '정제', line: '모름', confidence: 0.7),
        AiSinglePillResult(
            frontImprint: '75', backImprint: '1171', shape: '원형', color: '분홍', form: '정제', line: '없음', confidence: 0.8),
        AiSinglePillResult(
            frontImprint: '7S', backImprint: '1171', shape: '원형', color: '분홍', form: '정제', line: '없음', confidence: 0.9),
      ]);
      expect(merged.frontImprint, '75', reason: '2:1 다수결');
      expect(merged.line, '없음', reason: '2표 다수결');
      expect(merged.color, '분홍');

      final tie = mergeSingleReadings(const [
        AiSinglePillResult(frontImprint: 'ABC', line: '없음', color: '하양'),
        AiSinglePillResult(frontImprint: 'ABC', line: '+형', color: '노랑'),
        AiSinglePillResult(frontImprint: 'ABC', line: '-형', color: '하양'),
      ]);
      expect(tie.line, '모름', reason: '분할선은 과반이 없으면 모름');
      expect(tie.frontImprint, 'ABC');
      expect(tie.color, '하양');
    });

    test('mergeMultiReadings — 알약 순서별 필드 다수결', () {
      final merged = mergeMultiReadings(const [
        AiMultiPillResult(pills: [
          AiPillGuess(frontImprint: '75', backImprint: '1171', color: '분홍', line: '모름'),
          AiPillGuess(frontImprint: 'AB12', color: '하양', line: '없음'),
        ]),
        AiMultiPillResult(pills: [
          AiPillGuess(frontImprint: '75', backImprint: '1171', color: '분홍', line: '없음'),
          AiPillGuess(frontImprint: 'AB12', color: '하양', line: '없음'),
        ]),
        AiMultiPillResult(pills: [
          AiPillGuess(frontImprint: '7S', backImprint: '1171', color: '분홍', line: '없음'),
          AiPillGuess(frontImprint: 'AB12', color: '하양', line: '+형'),
        ]),
      ]);
      expect(merged.pills.length, 2);
      expect(merged.pills[0].frontImprint, '75');
      expect(merged.pills[0].line, '없음');
      expect(merged.pills[1].line, '없음');
    });

    testWidgets('낱알 1정 — 저신뢰(분할선 모름)면 같은 사진을 2회 더 읽어 다수결 · 안내 1줄 표시', (tester) async {
      final client = _SeqClient(singleQueue: const [
        AiSinglePillResult(
            frontImprint: '75', backImprint: '1171', shape: '원형', color: '분홍', form: '정제', line: '모름', confidence: 0.6, note: '흐림'),
        AiSinglePillResult(
            frontImprint: '75', backImprint: '1171', shape: '원형', color: '분홍', form: '정제', line: '없음', confidence: 0.8),
        AiSinglePillResult(
            frontImprint: '75', backImprint: '1171', shape: '원형', color: '분홍', form: '정제', line: '없음', confidence: 0.9),
      ]);
      final picker = _FakePicker()..cameraImage = ScanImage(bytes: _whitePng16(), mimeType: 'image/png');
      await _pumpShell(tester, db: _db, client: client, picker: picker, size: const Size(412, 2200));

      await _tap(tester, find.byKey(const Key('search-ai-camera')));
      await _pumpUntil(tester, () => client.singleCalls == 3);
      await _pumpUntil(tester, () => find.byKey(const Key('search-ai-result')).evaluate().isNotEmpty);
      await _settle(tester);

      expect(client.singleCalls, 3, reason: '저신뢰 → 1차 + 2회 추가(최대 3회)');
      expect(find.byKey(const Key('search-ai-reread')), findsOneWidget);
      expect(find.text('확신도가 낮아 다시 읽었어요'), findsOneWidget);
      expect(find.text('같은 사진을 3회 판독해 항목별 다수결로 합쳤습니다.'), findsOneWidget);
      // 다수결(2표)로 분할선 '없음'이 선택된다
      expect(find.descendant(of: find.byKey(const Key('filter-line')), matching: find.text('없음')), findsOneWidget);
      final card = tester.widget<PillResultCard>(find.byKey(const Key('imprint-result-0')));
      expect(card.item.itemName, contains('플라빅스'));
      expect(tester.takeException(), isNull);
    });

    testWidgets('낱알 1정 — 고신뢰면 1회만 판독하고 다시 읽지 않는다', (tester) async {
      final client = _SeqClient(singleQueue: const [
        AiSinglePillResult(
            frontImprint: '75', backImprint: '1171', shape: '원형', color: '분홍', form: '정제', line: '없음', confidence: 0.95),
      ]);
      final picker = _FakePicker()..cameraImage = ScanImage(bytes: _whitePng16(), mimeType: 'image/png');
      await _pumpShell(tester, db: _db, client: client, picker: picker, size: const Size(412, 2200));

      await _tap(tester, find.byKey(const Key('search-ai-camera')));
      await _pumpUntil(tester, () => find.byKey(const Key('search-ai-result')).evaluate().isNotEmpty);
      await _settle(tester);

      expect(client.singleCalls, 1, reason: '고신뢰 → 평소처럼 1회만 호출');
      expect(find.byKey(const Key('search-ai-reread')), findsNothing);
      expect(find.text('확신도가 낮아 다시 읽었어요'), findsNothing);
      expect(find.byKey(const Key('imprint-result-0')), findsOneWidget);
    });

    testWidgets('낱알 1정 — DB 0건이면 저신뢰로 보고 3회 판독한다', (tester) async {
      final client = _SeqClient(singleQueue: const [
        AiSinglePillResult(
            frontImprint: 'QAONLYZZ999', shape: '원형', color: '하양', form: '정제', line: '없음', confidence: 0.5),
      ]);
      final picker = _FakePicker()..cameraImage = ScanImage(bytes: _whitePng16(), mimeType: 'image/png');
      await _pumpShell(tester, db: _db, client: client, picker: picker, size: const Size(412, 2200));

      await _tap(tester, find.byKey(const Key('search-ai-camera')));
      await _pumpUntil(tester, () => find.byKey(const Key('search-ai-result')).evaluate().isNotEmpty);
      await _settle(tester);

      expect(client.singleCalls, 3, reason: 'DB 0건 → 저신뢰 → 재판독 2회 추가');
      expect(find.byKey(const Key('search-ai-reread')), findsOneWidget);
    });

    testWidgets('다중 스캔 — 저신뢰 판독이면 3회 호출·다수결 · 안내 배지 표시', (tester) async {
      final client = _SeqClient(multiQueue: const [
        AiMultiPillResult(pills: [
          AiPillGuess(frontImprint: '75', backImprint: '1171', shape: '원형', color: '분홍', form: '정제', line: '모름', confidence: 0.6),
        ]),
        AiMultiPillResult(pills: [
          AiPillGuess(frontImprint: '75', backImprint: '1171', shape: '원형', color: '분홍', form: '정제', line: '없음', confidence: 0.8),
        ]),
        AiMultiPillResult(pills: [
          AiPillGuess(frontImprint: '75', backImprint: '1171', shape: '원형', color: '분홍', form: '정제', line: '없음', confidence: 0.9),
        ]),
      ]);
      final picker = _FakePicker()..cameraImage = ScanImage(bytes: _whitePng16(), mimeType: 'image/png');
      await _pumpShell(tester, db: _db, client: client, picker: picker, tab: AppTab.multiScan, size: const Size(412, 2400));

      await _tap(tester, find.byKey(const Key('multi-ai-front-camera')));
      await _tap(tester, find.byKey(const Key('multi-ai-run')));
      await _pumpUntil(tester, () => client.multiCalls == 3);
      await _pumpUntil(tester, () => find.byKey(const Key('multi-ai-result-card')).evaluate().isNotEmpty);
      await _settle(tester);

      expect(client.multiCalls, 3, reason: '저신뢰 → 1차 + 2회 추가');
      expect(find.byKey(const Key('multi-ai-reread')), findsOneWidget);
      expect(find.text('확신도가 낮아 다시 읽었어요'), findsOneWidget);
      final card = tester.widget<PillResultCard>(find.byKey(const Key('multi-ai-result-0-0')));
      expect(card.item.itemName, contains('플라빅스'));
    });

    testWidgets('다중 스캔 — 고신뢰면 1회만 호출하고 재판독 배지가 없다', (tester) async {
      final client = _SeqClient(multiQueue: const [
        AiMultiPillResult(pills: [
          AiPillGuess(frontImprint: '75', backImprint: '1171', shape: '원형', color: '분홍', form: '정제', line: '없음', confidence: 0.93),
        ]),
      ]);
      final picker = _FakePicker()..cameraImage = ScanImage(bytes: _whitePng16(), mimeType: 'image/png');
      await _pumpShell(tester, db: _db, client: client, picker: picker, tab: AppTab.multiScan, size: const Size(412, 2400));

      await _tap(tester, find.byKey(const Key('multi-ai-front-camera')));
      await _tap(tester, find.byKey(const Key('multi-ai-run')));
      await _pumpUntil(tester, () => find.byKey(const Key('multi-ai-result-card')).evaluate().isNotEmpty);
      await _settle(tester);

      expect(client.multiCalls, 1);
      expect(find.byKey(const Key('multi-ai-reread')), findsNothing);
      expect(find.text('확신도가 낮아 다시 읽었어요'), findsNothing);
    });
  });

  // ───────────────────────────── H7 — 혼동 그룹 보강 · 혼동 이웃 칩 상시 ─────────────────────────────

  group('v2.23 혼동 그룹 보강 · 혼동 이웃 1탭 칩 상시 표시 (H7)', () {
    test('confusableCharGroups — 6↔9 · M↔W 추가 · 1글자 변형에 반영', () {
      expect(confusableCharGroups['6'], contains('9'));
      expect(confusableCharGroups['9'], contains('6'));
      expect(confusableCharGroups['M'], contains('W'));
      expect(confusableCharGroups['W'], contains('M'));
      expect(confusableLegend, contains('6↔9'));
      expect(confusableLegend, contains('M↔W'));

      expect(singleCharConfusableVariants('MR3'), containsAll(['HR3', 'NR3', 'WR3']));
      expect(singleCharConfusableVariants('VDT'), contains('UDT'));
      expect(singleCharConfusableVariants('G6'), contains('G9'));
      expect(singleCharConfusableVariants('M2W'), containsAll(['W2W', 'M2M']));
    });

    test('실제 DB — MR3(정확 일치 있음)에도 HR3 혼동 이웃 제안 · G6→G9(6↔9) 제안', () {
      final exact = searchLocalPillDb(_db, frontTxt: 'MR3', allowSimilar: false);
      expect(exact.totalCount, greaterThan(0), reason: 'MR3 정확 일치가 이미 있는 각인');
      final s = suggestConfusableImprints(_db, frontTxt: 'MR3', limit: 3);
      expect(s.map((e) => e.front), contains('HR3'));
      expect(s.first.front, 'HR3');

      final g = suggestConfusableImprints(_db, frontTxt: 'G6', limit: 3);
      expect(g.map((e) => e.front), contains('G9'));
    });

    testWidgets('MR3 검색 — 정확 일치 1건이 있어도 "혹시 이 각인인가요?" HR3 칩 표시 · 탭하면 HR3로 재검색', (tester) async {
      await _pumpHome(tester, size: const Size(412, 1800));
      await tester.enterText(find.byKey(const Key('search-front-field')), 'MR3');
      await _settle(tester, 250);
      await _tap(tester, find.byKey(const Key('search-submit')));
      await _settle(tester, 500);

      // 정확 일치 결과가 이미 표시된다
      expect(find.byKey(const Key('imprint-result-0')), findsOneWidget);
      final before = tester.widget<PillResultCard>(find.byKey(const Key('imprint-result-0')));
      expect(before.item.itemName, contains('아모르탄알'));

      // 그래도 혼동 이웃 칩이 상시 표시된다
      expect(find.byKey(const Key('imprint-suggestion-box')), findsOneWidget);
      expect(find.textContaining('혹시 이 각인인가요'), findsOneWidget);
      final hr3Chip = find.ancestor(
        of: find.textContaining('HR3'),
        matching: find.byKey(const Key('imprint-suggestion-0')),
      );
      expect(hr3Chip, findsOneWidget);
      expect(find.descendant(of: find.byKey(const Key('imprint-suggestion-box')), matching: find.textContaining('HR3 (11건)')),
          findsOneWidget);

      // 칩 탭 → 입력이 HR3로 바뀌고 바로 재검색
      await _tap(tester, find.byKey(const Key('imprint-suggestion-0')));
      expect(tester.widget<TextField>(find.byKey(const Key('search-front-field'))).controller!.text, 'HR3');
      final after = tester.widget<PillResultCard>(find.byKey(const Key('imprint-result-0')));
      expect(after.item.itemName, contains('하이로텐정'));
      expect(tester.takeException(), isNull);
    });
  });

  // ───────────────────────────── H9 — 오인식 신고 + 로컬 기록 ─────────────────────────────

  group('v2.23 오인식 신고 버튼 · 로컬 기록 (H9)', () {
    test('MisreadReportStore — JSON 저장 · 재로드 유지 · 사진은 저장하지 않는다 · 텍스트 내보내기', () async {
      final file = _tmpFile('misread');
      final store = MisreadReportStore(file: file);
      final r = store.add(
        source: 'single',
        aiReading: '앞 75 · 뒤 1171 · 원형 · 분홍 · 정제 · 분할선 없음',
        selectedDrug: '플라빅스정75밀리그램(클로피도그렐황산염)',
        model: 'gemini-3.5-flash-lite',
        userAnswer: '실제로는 아스피린정',
        now: DateTime(2026, 12, 22, 9, 30, 15),
      );
      expect(store.count, 1);
      expect(r.createdAt, '2026-12-22T09:30:15.000');
      expect(file.existsSync(), isTrue);

      final raw = file.readAsStringSync();
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      expect(decoded['photo_saved'], isFalse);
      final reports = decoded['reports'] as List;
      expect(reports.length, 1);
      final rep = reports.first as Map<String, dynamic>;
      expect(rep['ai_reading'], contains('앞 75'));
      expect(rep['selected_drug'], contains('플라빅스'));
      expect(rep['model'], 'gemini-3.5-flash-lite');
      expect(rep['user_answer'], '실제로는 아스피린정');
      expect(rep['source'], 'single');
      expect(rep.containsKey('image'), isFalse);
      expect(rep.containsKey('photo'), isFalse);
      expect(rep.containsKey('base64'), isFalse);
      expect(raw.toLowerCase(), isNot(contains('base64')));

      // 새 저장소로 다시 읽어도 유지
      final reloaded = MisreadReportStore(file: file);
      await reloaded.load();
      expect(reloaded.count, 1);
      expect(reloaded.items.first.selectedDrug, contains('플라빅스'));
      expect(reloaded.items.first.userAnswer, '실제로는 아스피린정');

      // 텍스트 내보내기
      final text = formatMisreadReportsText(reloaded.items);
      expect(text, contains('오인식 신고 기록 1건'));
      expect(text, contains('AI: 앞 75'));
      expect(text, contains('최종: 플라빅스'));
      expect(text, contains('모델: gemini-3.5-flash-lite'));
      expect(text, contains('정답: 실제로는 아스피린정'));
      expect(formatMisreadReportsText(const []), contains('없습니다'));
    });

    test('MisreadReportStore.memory — 최대 200건 보관', () {
      final store = MisreadReportStore.memory();
      for (var i = 0; i < 205; i++) {
        store.add(aiReading: 'reading $i', selectedDrug: 'drug $i', model: 'm');
      }
      expect(store.count, misreadReportsMax);
      expect(store.items.first.aiReading, 'reading 204', reason: '최신 순');
    });

    testWidgets('낱알 1정 — [이 결과가 틀려요] → 정답 입력 → 저장 → JSON 기록(사진 없음) · 안내 문구', (tester) async {
      final file = _tmpFile('misread_flow');
      final store = MisreadReportStore(file: file);
      final client = _SeqClient(singleQueue: const [
        AiSinglePillResult(
            frontImprint: '75', backImprint: '1171', shape: '원형', color: '분홍', form: '정제', line: '없음', confidence: 0.93),
      ]);
      final picker = _FakePicker()..cameraImage = ScanImage(bytes: _whitePng16(), mimeType: 'image/png');
      await _pumpShell(
        tester,
        db: _db,
        client: client,
        picker: picker,
        size: const Size(412, 2400),
        misreadStore: store,
      );

      await _tap(tester, find.byKey(const Key('search-ai-camera')));
      await _pumpUntil(tester, () => find.byKey(const Key('imprint-result-0')).evaluate().isNotEmpty);
      await _settle(tester);

      // 결과 카드 아래 신고 버튼 (벡터 아이콘 · 이모지 없음)
      final reportBtn = find.byKey(const Key('misread-report-0'));
      expect(reportBtn, findsOneWidget);
      expect(find.descendant(of: reportBtn, matching: find.byIcon(Icons.flag_outlined)), findsOneWidget);
      _expectNoEmoji(tester, '신고 버튼');

      await _tap(tester, reportBtn);
      expect(find.byKey(const Key('misread-report-sheet')), findsOneWidget);
      expect(find.text('오인식 신고'), findsOneWidget);
      expect(find.textContaining('앞 75 · 뒤 1171'), findsWidgets, reason: 'AI 판독값 표시');
      expect(find.textContaining('플라빅스정'), findsWidgets, reason: '최종 선택 약 표시');
      expect(find.textContaining('gemini-3.5-flash-lite'), findsWidgets, reason: '모델명 표시');
      expect(find.byKey(const Key('misread-no-photo-note')), findsOneWidget);
      expect(find.textContaining('사진은 저장하지 않아요'), findsOneWidget);

      await tester.enterText(find.byKey(const Key('misread-answer-field')), '실제로는 아스피린정');
      await _tap(tester, find.byKey(const Key('misread-save')));

      expect(store.count, 1);
      expect(find.byKey(const Key('misread-report-sheet')), findsNothing);
      expect(find.textContaining('신고 기록을 저장했어요'), findsOneWidget);
      expect(find.textContaining('사진은 저장하지 않았어요'), findsOneWidget);

      final decoded = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
      expect(decoded['photo_saved'], isFalse);
      final rep = (decoded['reports'] as List).first as Map<String, dynamic>;
      expect(rep['source'], 'single');
      expect(rep['ai_reading'], contains('앞 75'));
      expect(rep['selected_drug'], contains('플라빅스정'));
      expect(rep['model'], 'gemini-3.5-flash-lite');
      expect(rep['user_answer'], '실제로는 아스피린정');
      expect(rep['created_at'], isNotEmpty);
      // 사진 바이트·경로가 저장되지 않는다
      expect(file.readAsStringSync().contains('base64'), isFalse);
      expect(file.readAsStringSync().contains('"photo"'), isFalse);
      _expectNoEmoji(tester, '신고 저장 후');
      expect(tester.takeException(), isNull);
    });

    testWidgets('저장된 신고 기록 보기 · 텍스트 복사(클립보드)', (tester) async {
      final store = MisreadReportStore.memory();
      store.add(
        source: 'single',
        aiReading: '앞 75 · 뒤 1171 · 원형 · 분홍 · 정제',
        selectedDrug: '플라빅스정75밀리그램(클로피도그렐황산염)',
        model: 'gemini-3.5-flash-lite',
        userAnswer: '정답 메모',
      );
      final client = _SeqClient(singleQueue: const [
        AiSinglePillResult(frontImprint: '75', backImprint: '1171', shape: '원형', color: '분홍', form: '정제', line: '없음'),
      ]);
      final picker = _FakePicker()..cameraImage = ScanImage(bytes: _whitePng16(), mimeType: 'image/png');
      await _pumpShell(
        tester,
        db: _db,
        client: client,
        picker: picker,
        size: const Size(412, 2400),
        misreadStore: store,
      );

      final clipCalls = <MethodCall>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') clipCalls.add(call);
        return null;
      });
      addTearDown(() {
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null);
      });

      await _tap(tester, find.byKey(const Key('search-ai-camera')));
      await _pumpUntil(tester, () => find.byKey(const Key('misread-report-0')).evaluate().isNotEmpty);
      await _settle(tester);
      await _tap(tester, find.byKey(const Key('misread-report-0')));
      expect(find.textContaining('저장된 기록 1건 보기'), findsOneWidget);
      await _tap(tester, find.byKey(const Key('misread-view-records')));
      expect(find.byKey(const Key('misread-records-sheet')), findsOneWidget);
      expect(find.text('오인식 신고 기록 1건'), findsOneWidget);
      expect(find.byKey(const Key('misread-record-0')), findsOneWidget);
      expect(find.textContaining('최종: 플라빅스정'), findsWidgets);
      expect(find.textContaining('정답: 정답 메모'), findsWidgets);

      await _tap(tester, find.byKey(const Key('misread-copy-all')));
      expect(clipCalls.length, 1);
      final args = clipCalls.first.arguments as Map;
      final copied = '${args['text']}';
      expect(copied, contains('오인식 신고 기록 1건'));
      expect(copied, contains('AI: 앞 75'));
      expect(copied, contains('정답: 정답 메모'));
      expect(find.textContaining('신고 기록 텍스트를 복사했어요'), findsOneWidget);

      await _tap(tester, find.byKey(const Key('misread-records-close')));
      expect(find.byKey(const Key('misread-records-sheet')), findsNothing);
      expect(tester.takeException(), isNull);
      _expectNoEmoji(tester, '신고 기록 보기');
    });

    testWidgets('다중 스캔 — 알약별 [이 결과가 틀려요] → source multi로 저장', (tester) async {
      final store = MisreadReportStore.memory();
      final client = _SeqClient(multiQueue: const [
        AiMultiPillResult(pills: [
          AiPillGuess(frontImprint: '75', backImprint: '1171', shape: '원형', color: '분홍', form: '정제', line: '없음', confidence: 0.9),
        ]),
      ]);
      final picker = _FakePicker()..cameraImage = ScanImage(bytes: _whitePng16(), mimeType: 'image/png');
      await _pumpShell(
        tester,
        db: _db,
        client: client,
        picker: picker,
        tab: AppTab.multiScan,
        size: const Size(412, 2400),
        misreadStore: store,
      );

      await _tap(tester, find.byKey(const Key('multi-ai-front-camera')));
      await _tap(tester, find.byKey(const Key('multi-ai-run')));
      await _pumpUntil(tester, () => find.byKey(const Key('multi-ai-result-card')).evaluate().isNotEmpty);
      await _settle(tester);

      final btn = find.byKey(const Key('multi-misread-report-0'));
      expect(btn, findsOneWidget);
      await _tap(tester, btn);
      expect(find.byKey(const Key('misread-report-sheet')), findsOneWidget);
      expect(find.textContaining('앞 75 · 뒤 1171'), findsWidgets);
      await tester.enterText(find.byKey(const Key('misread-answer-field')), '다른 약');
      await _tap(tester, find.byKey(const Key('misread-save')));

      expect(store.count, 1);
      expect(store.items.first.source, 'multi');
      expect(store.items.first.aiReading, contains('앞 75'));
      expect(store.items.first.selectedDrug, contains('플라빅스'));
      expect(store.items.first.userAnswer, '다른 약');
      expect(tester.takeException(), isNull);
    });

    testWidgets('320×568 다크·라이트 — 저신뢰 재판독 배지·신고 버튼·촬영 안내 오버플로 없음 · 이모지 없음', (tester) async {
      for (final dark in [true, false]) {
        final client = _SeqClient(singleQueue: const [
          AiSinglePillResult(frontImprint: '75', backImprint: '1171', shape: '원형', color: '분홍', form: '정제', line: '모름'),
          AiSinglePillResult(frontImprint: '75', backImprint: '1171', shape: '원형', color: '분홍', form: '정제', line: '없음'),
          AiSinglePillResult(frontImprint: '75', backImprint: '1171', shape: '원형', color: '분홍', form: '정제', line: '없음'),
        ]);
        final picker = _FakePicker()..cameraImage = ScanImage(bytes: _whitePng16(), mimeType: 'image/png');
        await _pumpShell(
          tester,
          db: _db,
          client: client,
          picker: picker,
          size: const Size(320, 568),
          dark: dark,
          misreadStore: MisreadReportStore.memory(),
        );
        expect(tester.takeException(), isNull, reason: '320×568 초기 화면 오버플로 없음 (dark=$dark)');

        await _tap(tester, find.byKey(const Key('search-ai-camera')));
        await _pumpUntil(tester, () => find.byKey(const Key('search-ai-result')).evaluate().isNotEmpty);
        await _settle(tester);
        expect(tester.takeException(), isNull, reason: '320×568 재판독 결과 오버플로 없음 (dark=$dark)');
        expect(find.byKey(const Key('search-ai-photo-tip')), findsOneWidget);
        expect(find.byKey(const Key('search-ai-reread')), findsOneWidget);
        _expectNoEmoji(tester, '320×568 dark=$dark 낱알 1정');

        // 결과 영역 끝까지 스크롤해 신고 버튼 확인
        var scrolls = 0;
        while (find.byKey(const Key('misread-report-0')).evaluate().isEmpty && scrolls < 16) {
          await tester.dragFrom(const Offset(160, 380), const Offset(0, -240));
          await _settle(tester, 200);
          scrolls++;
        }
        expect(find.byKey(const Key('misread-report-0')), findsOneWidget);
        await _tap(tester, find.byKey(const Key('misread-report-0')));
        expect(tester.takeException(), isNull, reason: '320×568 신고 시트 오버플로 없음 (dark=$dark)');
        expect(find.byKey(const Key('misread-report-sheet')), findsOneWidget);
        _expectNoEmoji(tester, '320×568 dark=$dark 신고 시트');
        await _tap(tester, find.byKey(const Key('misread-cancel')));
        expect(find.byKey(const Key('misread-report-sheet')), findsNothing);
      }
    });
  });
}
