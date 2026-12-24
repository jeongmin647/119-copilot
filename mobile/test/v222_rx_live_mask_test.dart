// 119 약물스캔 — v2.22 처방전 실시간 상단 가림 슬라이더 · 가림막 미리보기 테스트
//  · 사진 선택(카메라/사진첩) 직후에는 AI를 호출하지 않고 사진 미리보기 + 실시간 가림막 카드(rx-mask-card)를 표시
//  · A안 실시간 가림 오버레이: 사진 상단 maskRatio% 반투명 검정 가림막(rx-live-mask-overlay)
//    + 하단 주황색(#F59E0B) 점선 경계선(rx-live-mask-boundary)
//    + '개인정보 가림 영역 (AI 미전송)' 배지(rx-live-mask-badge · Icons.lock_outline_rounded)
//  · 사진 바로 아래 같은 카드 안의 '상단 가림 비율' 라벨 + 퍼센트 + 슬라이더(0%~60% · 5% 단위)를
//    드래그하면 가림막 높이가 즉시 움직인다
//  · [가린 사진으로 AI 스캔](rx-ai-run)을 누르면 현재 비율만큼 실제로 상단을 검게 마스킹한 이미지 바이트를 전송
//    (0%면 가림 없이 원본 형식 그대로 전송)
//  · 320×568 다크·라이트 무오버플로 · 이모지 없음

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/core/ai_settings_store.dart';
import '../lib/core/ai_vision_client.dart';
import '../lib/core/app_nav.dart';
import '../lib/core/app_theme.dart';
import '../lib/core/bookmark_store.dart';
import '../lib/core/guidelines_data.dart';
import '../lib/core/pill_engine.dart';
import '../lib/screens/app_shell.dart';
import '../lib/screens/scan_tab.dart';

late List<PillItem> _db;

/// 16x16 흰색 PNG (가림 처리 · 픽셀 검증 · 위젯 테스트용)
const String _whitePng16B64 =
    'iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAIAAACQkWg2AAAAGUlEQVR4nGP8//8/AymAiSTVoxpGNQwpDQBVbQMdPVIhQwAAAABJRU5ErkJggg==';

Uint8List _whitePng16() => Uint8List.fromList(base64Decode(_whitePng16B64));

class _FakeAiClient implements AiVisionClient {
  int singleCalls = 0;
  int multiCalls = 0;
  int rxCalls = 0;
  int warmUpCalls = 0;
  Uint8List? lastBytes;
  String? lastMime;
  AiSettings? lastSettings;
  Completer<void>? gate;

  AiRxResult rxResult = const AiRxResult(drugNames: []);

  @override
  Future<void> warmUpServer(AiSettings settings) async {
    warmUpCalls++;
  }

  Future<T> _finish<T>(T value) async {
    final g = gate;
    if (g != null) await g.future;
    return value;
  }

  @override
  Future<AiSinglePillResult> analyzeSinglePill(
    AiSettings settings,
    Uint8List imageBytes, {
    String mimeType = 'image/jpeg',
    Uint8List? backImageBytes,
    String? backMimeType,
  }) {
    singleCalls++;
    lastSettings = settings;
    lastBytes = imageBytes;
    lastMime = mimeType;
    return _finish(const AiSinglePillResult());
  }

  @override
  Future<AiMultiPillResult> analyzeMultiplePills(
    AiSettings settings,
    Uint8List imageBytes, {
    String mimeType = 'image/jpeg',
    Uint8List? backImageBytes,
    String? backMimeType,
  }) {
    multiCalls++;
    lastSettings = settings;
    lastBytes = imageBytes;
    lastMime = mimeType;
    return _finish(const AiMultiPillResult(pills: []));
  }

  @override
  Future<AiRxResult> analyzePrescription(
    AiSettings settings,
    Uint8List imageBytes, {
    String mimeType = 'image/jpeg',
  }) {
    rxCalls++;
    lastSettings = settings;
    lastBytes = imageBytes;
    lastMime = mimeType;
    return _finish(rxResult);
  }
}

class _FakePicker implements ScanImagePicker {
  int cameraCalls = 0;
  int galleryCalls = 0;
  ScanImage? cameraImage;
  ScanImage? galleryImage;
  Object? error;

  Future<ScanImage?> _pick(bool camera) async {
    if (camera) {
      cameraCalls++;
    } else {
      galleryCalls++;
    }
    final e = error;
    if (e != null) throw e;
    return camera ? cameraImage : galleryImage;
  }

  @override
  Future<ScanImage?> captureFromCamera() => _pick(true);

  @override
  Future<ScanImage?> pickFromGallery() => _pick(false);
}

final List<File> _tmpFiles = [];

File _tmpFile(String tag) {
  final f = File(
    '${Directory.systemTemp.path}${Platform.pathSeparator}pillscan_v222_${tag}_${DateTime.now().microsecondsSinceEpoch}.json',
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

Future<void> _settle(WidgetTester tester, [int ms = 450]) async {
  await tester.pump();
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
  await tester.pump(Duration(milliseconds: ms));
  await tester.pump(const Duration(milliseconds: 60));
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

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pump(const Duration(milliseconds: 120));
  await tester.tap(finder);
  await _settle(tester);
}

Future<void> _scrollTo(WidgetTester tester, Finder finder, {int maxScrolls = 18}) async {
  var n = 0;
  while (finder.evaluate().isEmpty && n < maxScrolls) {
    await tester.dragFrom(const Offset(200, 420), const Offset(0, -280));
    await _settle(tester, 200);
    n++;
  }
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

Uint8List _imageBytesOf(WidgetTester tester, String key) {
  final img = tester.widget<Image>(find.byKey(Key(key)));
  final provider = img.image as MemoryImage;
  return provider.bytes;
}

Future<AiSettingsStore> _pumpShell(
  WidgetTester tester, {
  required _FakeAiClient client,
  required _FakePicker picker,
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
            db: _db,
            initialTab: AppTab.prescription,
            isDark: dark,
            onToggleDark: (_) {},
            onGoHome: () {},
          ),
        ),
      ),
    ),
  );
  await _settle(tester, 500);
  return store;
}

/// 흰색 16x16 PNG의 (x, y) 픽셀 RGB를 돌려준다 (가림=검정 · 원본=흰색)
/// · v2.29: maskTopPortion 결과가 JPEG(손실 압축)이므로 검정/흰색은 허용 오차로 판정한다.
bool _isNearBlack(int rgb) {
  return ((rgb >> 16) & 0xFF) < 48 && ((rgb >> 8) & 0xFF) < 48 && (rgb & 0xFF) < 48;
}

bool _isNearWhite(int rgb) {
  return ((rgb >> 16) & 0xFF) > 207 && ((rgb >> 8) & 0xFF) > 207 && (rgb & 0xFF) > 207;
}

Future<List<int>> _rgbRowsOf(Uint8List png) async {
  final codec = await ui.instantiateImageCodec(png);
  final frame = await codec.getNextFrame();
  final im = frame.image;
  try {
    final data = await im.toByteData(format: ui.ImageByteFormat.rawRgba);
    final b = data!.buffer.asUint8List();
    final rows = <int>[];
    for (var y = 0; y < im.height; y++) {
      final i = (y * im.width + 8) * 4;
      rows.add((b[i] << 16) | (b[i + 1] << 8) | b[i + 2]);
    }
    return rows;
  } finally {
    im.dispose();
    codec.dispose();
  }
}

void main() {
  setUpAll(() {
    _db = decodePillDbGz(File('assets/pills_db.json.gz').readAsBytesSync());
  });

  tearDown(_deleteTmpFiles);

  group('v2.22 처방전 실시간 상단 가림 슬라이더 · 가림막 미리보기', () {
    testWidgets('사진 선택 → AI 호출 없이 미리보기 + 실시간 가림막 카드 · 기본 20% · 슬라이더 0~60%(5% 단위) · 주황 점선 · 잠금 배지', (tester) async {
      final client = _FakeAiClient();
      final original = _whitePng16();
      final picker = _FakePicker()..cameraImage = ScanImage(bytes: original, mimeType: 'image/jpeg', name: 'rx.jpg');
      await _pumpShell(tester, client: client, picker: picker);

      // 사진 선택 전 — 가림 비율 카드와 슬라이더만 있고 미리보기·전송 버튼은 없다
      expect(find.byKey(const Key('rx-mask-card')), findsOneWidget);
      expect(find.text('상단 가림 비율'), findsOneWidget);
      expect(find.byKey(const Key('rx-mask-percent')), findsOneWidget);
      expect(find.text('20%'), findsOneWidget);
      final sliderBefore = tester.widget<Slider>(find.byKey(const Key('rx-mask-slider')));
      expect(sliderBefore.min, 0);
      expect(sliderBefore.max, 60);
      expect(sliderBefore.divisions, 12, reason: 'v2.22: 0~60% · 5% 단위');
      expect(sliderBefore.value, 20, reason: 'v2.22: 기본 가림 비율 20%');
      expect(find.byKey(const Key('rx-live-preview')), findsNothing);
      expect(find.byKey(const Key('rx-ai-run')), findsNothing);

      // 카메라 찍기 → AI 호출 없이 실시간 가림막 카드 표시
      await _tap(tester, find.byKey(const Key('rx-ai-camera')));
      await _pumpUntil(tester, () => find.byKey(const Key('rx-live-preview-image')).evaluate().isNotEmpty);
      await _settle(tester);
      expect(picker.cameraCalls, 1);
      expect(client.rxCalls, 0, reason: '사진을 고른 직후에는 AI를 호출하지 않는다');
      expect(find.byKey(const Key('rx-live-preview')), findsOneWidget);
      expect(_imageBytesOf(tester, 'rx-live-preview-image'), original);

      // 반투명 검정 가림막 — 미리보기 높이의 20%
      final previewSize = tester.getSize(find.byKey(const Key('rx-live-preview-image')));
      final overlaySize = tester.getSize(find.byKey(const Key('rx-live-mask-overlay')));
      expect(overlaySize.height, closeTo(previewSize.height * 0.20, 1.0), reason: '기본 20% 만큼 상단을 가린다');
      final overlayBox = tester.widget<ColoredBox>(find.byKey(const Key('rx-live-mask-overlay')));
      expect(overlayBox.color.a, lessThan(1.0), reason: '반투명 가림막');
      expect(overlayBox.color.a, greaterThan(0.3));

      // 하단 주황색(#F59E0B) 점선 경계선 — 가림막 하단에 붙는다
      expect(find.byKey(const Key('rx-live-mask-boundary')), findsOneWidget);
      final previewTopLeft = tester.getTopLeft(find.byKey(const Key('rx-live-preview-image')));
      final boundaryTopLeft = tester.getTopLeft(find.byKey(const Key('rx-live-mask-boundary')));
      expect(boundaryTopLeft.dy - previewTopLeft.dy, closeTo(previewSize.height * 0.20, 2.0));
      final painter = tester.widget<CustomPaint>(find.byKey(const Key('rx-live-mask-boundary'))).painter;
      expect(painter, isNotNull);
      expect(rxMaskBoundaryColor, const Color(0xFFF59E0B));

      // 배지 — '개인정보 가림 영역 (AI 미전송)' + Icons.lock_outline_rounded (이모지 금지)
      final badge = find.byKey(const Key('rx-live-mask-badge'));
      expect(badge, findsOneWidget);
      expect(find.descendant(of: badge, matching: find.text('개인정보 가림 영역 (AI 미전송)')), findsOneWidget);
      expect(find.descendant(of: badge, matching: find.byIcon(Icons.lock_outline_rounded)), findsOneWidget);
      expect(find.byKey(const Key('rx-live-mask-none')), findsNothing);

      // 슬라이더·전송 버튼은 같은 카드 안에 있다
      expect(find.byKey(const Key('rx-ai-run')), findsOneWidget);
      expect(find.descendant(of: find.byKey(const Key('rx-mask-card')), matching: find.byKey(const Key('rx-mask-slider'))), findsOneWidget);
      expect(find.descendant(of: find.byKey(const Key('rx-mask-card')), matching: find.byKey(const Key('rx-ai-run'))), findsOneWidget);
      expect(find.text('AI로 스캔'), findsOneWidget);
      _expectNoEmoji(tester, 'v2.22 실시간 가림막 카드');
    });

    testWidgets('슬라이더 조절 → 가림막 높이·경계선·퍼센트 즉시 연동 (45% → 0% → 60%)', (tester) async {
      final client = _FakeAiClient();
      final picker = _FakePicker()..galleryImage = ScanImage(bytes: _whitePng16(), mimeType: 'image/png');
      await _pumpShell(tester, client: client, picker: picker);
      await _tap(tester, find.byKey(const Key('rx-ai-gallery')));
      await _pumpUntil(tester, () => find.byKey(const Key('rx-live-preview-image')).evaluate().isNotEmpty);
      await _settle(tester);

      final h = tester.getSize(find.byKey(const Key('rx-live-preview-image'))).height;

      // 45%
      var slider = tester.widget<Slider>(find.byKey(const Key('rx-mask-slider')));
      slider.onChanged!(45);
      await _settle(tester, 150);
      expect(find.text('45%'), findsOneWidget);
      expect(tester.getSize(find.byKey(const Key('rx-live-mask-overlay'))).height, closeTo(h * 0.45, 1.0));
      final previewTop = tester.getTopLeft(find.byKey(const Key('rx-live-preview-image'))).dy;
      expect(tester.getTopLeft(find.byKey(const Key('rx-live-mask-boundary'))).dy - previewTop, closeTo(h * 0.45, 2.0));
      expect(find.textContaining('전송 시 위쪽 45% 가림'), findsOneWidget);

      // 0% — 가림막·경계선·잠금 배지가 사라지고 '가림 없음' 안내
      slider = tester.widget<Slider>(find.byKey(const Key('rx-mask-slider')));
      slider.onChanged!(0);
      await _settle(tester, 150);
      expect(find.text('0%'), findsOneWidget);
      expect(find.byKey(const Key('rx-live-mask-overlay')), findsNothing);
      expect(find.byKey(const Key('rx-live-mask-boundary')), findsNothing);
      expect(find.byKey(const Key('rx-live-mask-badge')), findsNothing);
      expect(find.byKey(const Key('rx-live-mask-none')), findsOneWidget);
      expect(find.text('가림 없음 · 사진 전체 전송'), findsOneWidget);
      expect(find.textContaining('가림 없음 — 원본 전송'), findsOneWidget);
      expect(find.textContaining('가림 0% · 원본 전송'), findsOneWidget);

      // 60% — 최대치까지 다시 가림막 표시
      slider = tester.widget<Slider>(find.byKey(const Key('rx-mask-slider')));
      slider.onChanged!(60);
      await _settle(tester, 150);
      expect(find.text('60%'), findsOneWidget);
      expect(tester.getSize(find.byKey(const Key('rx-live-mask-overlay'))).height, closeTo(h * 0.60, 1.0));
      expect(find.byKey(const Key('rx-live-mask-badge')), findsOneWidget);
      expect(client.rxCalls, 0, reason: '슬라이더 조절만으로는 AI를 호출하지 않는다');
      expect(tester.takeException(), isNull);
    });

    testWidgets('가린 사진으로 AI 스캔 → 현재 30% 비율로 실제 마스킹한 JPEG 전송 · 상단 검정/하단 흰색 · 결과 카드', (tester) async {
      final client = _FakeAiClient()
        ..rxResult = const AiRxResult(drugNames: ['타이레놀정500밀리그램', '플라빅스정75밀리그램'], note: '2개 판독');
      final original = _whitePng16();
      final picker = _FakePicker()..cameraImage = ScanImage(bytes: original, mimeType: 'image/jpeg', name: 'rx.jpg');
      await _pumpShell(tester, client: client, picker: picker);

      await _tap(tester, find.byKey(const Key('rx-ai-camera')));
      await _pumpUntil(tester, () => find.byKey(const Key('rx-live-preview-image')).evaluate().isNotEmpty);
      await _settle(tester);

      // 슬라이더를 30%로 맞춘 뒤 [가린 사진으로 AI 스캔]
      final slider = tester.widget<Slider>(find.byKey(const Key('rx-mask-slider')));
      slider.onChanged!(30);
      await _settle(tester, 150);
      expect(find.text('30%'), findsOneWidget);
      expect(client.rxCalls, 0);

      await _tap(tester, find.byKey(const Key('rx-ai-run')));
      await _pumpUntil(tester, () => client.rxCalls == 1);
      await _pumpUntil(tester, () => find.byKey(const Key('rx-ai-result-card')).evaluate().isNotEmpty);
      await _settle(tester);

      // 전송 바이트 — 원본이 아니라 30%가 실제로 검게 마스킹된 JPEG(v2.29 압축)
      expect(client.rxCalls, 1);
      expect(client.lastMime, 'image/jpeg', reason: 'v2.29: 가림 처리 후 JPEG로 압축해 전송');
      expect(client.lastBytes, isNot(equals(original)));

      final rows = (await tester.runAsync(() => _rgbRowsOf(client.lastBytes!)))!;
      expect(rows.length, 16);
      // 16px * 30% = 4.8px → 위쪽 0~3행은 검정, 6행 이후는 원본(흰색)
      for (var y = 0; y <= 3; y++) {
        expect(_isNearBlack(rows[y]), isTrue, reason: '위쪽 30%($y행)는 검게 가림');
      }
      for (var y = 6; y < 16; y++) {
        expect(_isNearWhite(rows[y]), isTrue, reason: '가림 아래쪽($y행)은 원본 유지');
      }

      // 카드 미리보기·결과 카드·개인정보 안내 모두 30% 기준
      expect(find.text('전송 사진 · 위쪽 30% 가림'), findsOneWidget);
      expect(find.textContaining('약봉투 판독 · 2줄 · 일치 2'), findsOneWidget);
      expect(find.textContaining('위쪽 30% 가림'), findsWidgets);
      await _scrollTo(tester, find.byKey(const Key('rx-privacy-notice')));
      expect(find.textContaining('위쪽 30% 가림 전송'), findsOneWidget);
      _expectNoEmoji(tester, 'v2.22 30% 가림 전송 결과');
    });

    testWidgets('0% 선택 후 가린 사진으로 AI 스캔 → 1회 확인 다이얼로그 후 마스킹 없이 원본 JPEG 바이트 그대로 전송', (tester) async {
      final client = _FakeAiClient()..rxResult = const AiRxResult(drugNames: ['타이레놀정500밀리그램']);
      final rawJpeg = Uint8List.fromList([1, 2, 3, 4, 5, 6, 7, 8]);
      final picker = _FakePicker()..galleryImage = ScanImage(bytes: rawJpeg, mimeType: 'image/jpeg', name: 'rx.jpg');
      await _pumpShell(tester, client: client, picker: picker);

      final slider = tester.widget<Slider>(find.byKey(const Key('rx-mask-slider')));
      slider.onChanged!(0);
      await _settle(tester, 150);

      await _tap(tester, find.byKey(const Key('rx-ai-gallery')));
      await _pumpUntil(tester, () => find.byKey(const Key('rx-live-preview')).evaluate().isNotEmpty);
      await _settle(tester);
      expect(find.byKey(const Key('rx-live-mask-none')), findsOneWidget);

      await _tap(tester, find.byKey(const Key('rx-ai-run')));
      // v2.29 — 가림 0% 전송은 1회 확인 다이얼로그를 거친다
      await _settle(tester, 200);
      expect(find.byKey(const Key('rx-mask-zero-confirm-dialog')), findsOneWidget);
      expect(client.rxCalls, 0, reason: '확인 전에는 전송하지 않는다');
      await _tap(tester, find.byKey(const Key('rx-mask-zero-confirm')));
      await _pumpUntil(tester, () => find.byKey(const Key('rx-ai-result-card')).evaluate().isNotEmpty);
      await _settle(tester);
      expect(client.rxCalls, 1);
      expect(client.lastMime, 'image/jpeg', reason: '0%면 가림 처리 없이 원본 형식 그대로');
      expect(client.lastBytes, equals(rawJpeg));
      expect(find.text('전송 사진 · 가림 없음'), findsOneWidget);
      expect(find.textContaining('약봉투 판독 · 1줄 · 일치 1'), findsOneWidget);
    });

    testWidgets('0% 전송 확인 다이얼로그에서 취소 → AI 전송하지 않음', (tester) async {
      final client = _FakeAiClient()..rxResult = const AiRxResult(drugNames: ['타이레놀정500밀리그램']);
      final picker = _FakePicker()..galleryImage = ScanImage(bytes: _whitePng16(), mimeType: 'image/png');
      await _pumpShell(tester, client: client, picker: picker);
      tester.widget<Slider>(find.byKey(const Key('rx-mask-slider'))).onChanged!(0);
      await _settle(tester, 150);
      await _tap(tester, find.byKey(const Key('rx-ai-gallery')));
      await _pumpUntil(tester, () => find.byKey(const Key('rx-live-preview')).evaluate().isNotEmpty);
      await _settle(tester);
      await _tap(tester, find.byKey(const Key('rx-ai-run')));
      await _settle(tester, 200);
      expect(find.byKey(const Key('rx-mask-zero-confirm-dialog')), findsOneWidget);
      await _tap(tester, find.byKey(const Key('rx-mask-zero-cancel')));
      await _settle(tester, 200);
      expect(client.rxCalls, 0, reason: '취소하면 전송하지 않는다');
      expect(find.byKey(const Key('rx-ai-result-card')), findsNothing);
    });

    testWidgets('가림 처리 실패(손상 사진) → 전송하지 않고 안내 배너 · 다시 사진을 고르면 오류가 지워진다', (tester) async {
      final client = _FakeAiClient();
      final badPicker = _FakePicker()..cameraImage = ScanImage(bytes: Uint8List.fromList([9, 9, 9]), mimeType: 'image/jpeg');
      await _pumpShell(tester, client: client, picker: badPicker);

      await _tap(tester, find.byKey(const Key('rx-ai-camera')));
      await _pumpUntil(tester, () => find.byKey(const Key('rx-live-preview')).evaluate().isNotEmpty);
      await _settle(tester);
      expect(find.byKey(const Key('rx-live-preview')), findsOneWidget, reason: '손상 사진도 미리보기 카드에 표시');

      await _tap(tester, find.byKey(const Key('rx-ai-run')));
      await _pumpUntil(tester, () => find.byKey(const Key('rx-ai-error')).evaluate().isNotEmpty);
      await _settle(tester);
      expect(find.textContaining('처방전 위쪽 가림 처리에 실패해 사진을 전송하지 않았습니다'), findsOneWidget);
      expect(client.rxCalls, 0, reason: '가림에 실패하면 개인정보 보호를 위해 전송하지 않는다');
      expect(find.byKey(const Key('rx-live-preview')), findsOneWidget, reason: '실패 후에도 고른 사진은 유지');

      // 사진첩에서 정상 사진을 다시 고르면 오류가 지워지고 미리보기가 갱신된다
      final good = _whitePng16();
      badPicker.galleryImage = ScanImage(bytes: good, mimeType: 'image/png', name: 'rx2.png');
      await _tap(tester, find.byKey(const Key('rx-ai-gallery')));
      await _pumpUntil(tester, () => find.byKey(const Key('rx-live-preview-image')).evaluate().isNotEmpty);
      await _settle(tester);
      expect(find.byKey(const Key('rx-ai-error')), findsNothing);
      expect(_imageBytesOf(tester, 'rx-live-preview-image'), good);
    });

    testWidgets('새 사진 선택 → 이전 결과 감춤 · 새 미리보기 갱신 · 다시 스캔 시 새 비율(50%) 적용', (tester) async {
      final client = _FakeAiClient()..rxResult = const AiRxResult(drugNames: ['타이레놀정500밀리그램']);
      final original = _whitePng16();
      final picker = _FakePicker()..cameraImage = ScanImage(bytes: original, mimeType: 'image/png', name: 'rx1.png');
      await _pumpShell(tester, client: client, picker: picker);

      await _tap(tester, find.byKey(const Key('rx-ai-camera')));
      await _pumpUntil(tester, () => find.byKey(const Key('rx-live-preview-image')).evaluate().isNotEmpty);
      await _settle(tester);
      await _tap(tester, find.byKey(const Key('rx-ai-run')));
      await _pumpUntil(tester, () => find.byKey(const Key('rx-ai-result-card')).evaluate().isNotEmpty);
      await _settle(tester);
      expect(client.rxCalls, 1);
      final firstSent = client.lastBytes!;

      // 슬라이더 50% + 새 사진 선택
      await _scrollTo(tester, find.byKey(const Key('rx-mask-slider')));
      final slider = tester.widget<Slider>(find.byKey(const Key('rx-mask-slider')));
      slider.onChanged!(50);
      await _settle(tester, 150);
      final second = (await tester.runAsync(() => maskTopPortion(original, 0.5)))!;
      picker.galleryImage = ScanImage(bytes: second, mimeType: 'image/png', name: 'rx2.png');
      await _tap(tester, find.byKey(const Key('rx-ai-gallery')));
      await _pumpUntil(tester, () => find.byKey(const Key('rx-live-preview-image')).evaluate().isNotEmpty);
      await _settle(tester);

      expect(find.byKey(const Key('rx-ai-result-card')), findsNothing, reason: '새 사진을 고르면 이전 결과는 감춘다');
      expect(_imageBytesOf(tester, 'rx-live-preview-image'), second);
      expect(client.rxCalls, 1, reason: '새 사진을 골라도 바로 전송하지 않는다');
      expect(find.text('50%'), findsOneWidget);

      await _tap(tester, find.byKey(const Key('rx-ai-run')));
      await _pumpUntil(tester, () => client.rxCalls == 2);
      await _pumpUntil(tester, () => find.byKey(const Key('rx-ai-result-card')).evaluate().isNotEmpty);
      await _settle(tester);
      expect(client.lastBytes, isNot(equals(firstSent)));

      final rows = (await tester.runAsync(() => _rgbRowsOf(client.lastBytes!)))!;
      for (var y = 0; y <= 6; y++) {
        expect(_isNearBlack(rows[y]), isTrue, reason: '새 비율 50%($y행) 검게 가림');
      }
      for (var y = 9; y < 16; y++) {
        expect(_isNearWhite(rows[y]), isTrue, reason: '가림 아래쪽($y행)은 원본 유지');
      }
      expect(find.textContaining('위쪽 50% 가림'), findsWidgets);
    });

    testWidgets('판독 중에는 슬라이더·전송 버튼 비활성 + 로딩 단계 표시 · 완료 후 다시 활성', (tester) async {
      final client = _FakeAiClient()
        ..gate = Completer<void>()
        ..rxResult = const AiRxResult(drugNames: ['타이레놀정500밀리그램']);
      final picker = _FakePicker()..cameraImage = ScanImage(bytes: _whitePng16(), mimeType: 'image/jpeg');
      await _pumpShell(tester, client: client, picker: picker);

      await _tap(tester, find.byKey(const Key('rx-ai-camera')));
      await _pumpUntil(tester, () => find.byKey(const Key('rx-live-preview-image')).evaluate().isNotEmpty);
      await _settle(tester);

      await _tap(tester, find.byKey(const Key('rx-ai-run')));
      await _pumpUntil(tester, () => client.rxCalls == 1);
      await _settle(tester, 150);
      expect(find.byKey(const Key('rx-ai-loading')), findsOneWidget);
      expect(find.text('AI가 처방전 약품명을 읽는 중…'), findsOneWidget);
      expect(find.text('AI 판독 중…'), findsOneWidget);
      expect(tester.widget<Slider>(find.byKey(const Key('rx-mask-slider'))).onChanged, isNull, reason: '판독 중에는 슬라이더 비활성');
      final ink = tester.widget<InkWell>(find.descendant(of: find.byKey(const Key('rx-ai-run')), matching: find.byType(InkWell)));
      expect(ink.onTap, isNull, reason: '판독 중에는 전송 버튼 비활성');

      client.gate!.complete();
      await _pumpUntil(tester, () => find.byKey(const Key('rx-ai-result-card')).evaluate().isNotEmpty);
      await _settle(tester);
      expect(find.byKey(const Key('rx-ai-loading')), findsNothing);
      expect(tester.widget<Slider>(find.byKey(const Key('rx-mask-slider'))).onChanged, isNotNull);
      expect(find.text('AI로 스캔'), findsOneWidget);
      expect(find.textContaining('위쪽 20% 가림'), findsWidgets);
    });

    testWidgets('도움말 — 가림 미리보기 모형 중복 제거 · 텍스트 단계 안내만 (실시간 가림막 카드와 분리)', (tester) async {
      final client = _FakeAiClient();
      final picker = _FakePicker()..galleryImage = ScanImage(bytes: _whitePng16(), mimeType: 'image/png');
      await _pumpShell(tester, client: client, picker: picker);

      expect(find.text('동작 방식 · 개인정보 가림 안내'), findsOneWidget);
      expect(find.text('이렇게 동작해요'), findsNothing);
      expect(find.byType(Slider), findsOneWidget, reason: '실시간 카드의 슬라이더 1개만');

      await _tap(tester, find.byKey(const Key('rx-help-toggle')));
      await _settle(tester, 500);
      expect(find.text('이렇게 동작해요'), findsOneWidget);
      expect(find.text('상단 가림 비율 조절'), findsOneWidget);
      expect(find.text('AI로 스캔'), findsWidgets);
      expect(find.text('개인정보 가림 안내'), findsOneWidget);
      expect(find.textContaining('환자 성명  홍○○'), findsNothing, reason: 'v2.22: 도움말의 가림 미리보기 모형 삭제');
      expect(find.byType(Slider), findsOneWidget, reason: '도움말에 중복 슬라이더 없음');
      expect(tester.takeException(), isNull);
      _expectNoEmoji(tester, 'v2.22 도움말');
    });

    testWidgets('320×568 다크 — 실시간 가림 미리보기·슬라이더·전송 버튼·도움말 펼침 오버플로 없음', (tester) async {
      final client = _FakeAiClient()..rxResult = const AiRxResult(drugNames: ['타이레놀정500밀리그램']);
      final picker = _FakePicker()..galleryImage = ScanImage(bytes: _whitePng16(), mimeType: 'image/jpeg');
      await _pumpShell(tester, client: client, picker: picker, size: const Size(320, 568), dark: true);
      expect(tester.takeException(), isNull);

      await _tap(tester, find.byKey(const Key('rx-ai-gallery')));
      await _pumpUntil(tester, () => find.byKey(const Key('rx-live-preview-image')).evaluate().isNotEmpty);
      await _settle(tester);
      expect(find.byKey(const Key('rx-live-preview-image')), findsOneWidget);
      expect(find.byKey(const Key('rx-live-mask-badge')), findsOneWidget);
      expect(tester.takeException(), isNull, reason: '320×568 다크 실시간 가림 카드 오버플로 없음');

      // 슬라이더 최대 60%에서도 오버플로 없음
      final slider = tester.widget<Slider>(find.byKey(const Key('rx-mask-slider')));
      slider.onChanged!(60);
      await _settle(tester, 150);
      expect(find.text('60%'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await _tap(tester, find.byKey(const Key('rx-ai-run')));
      await _pumpUntil(tester, () => find.byKey(const Key('rx-ai-result-card')).evaluate().isNotEmpty);
      await _settle(tester);
      expect(tester.takeException(), isNull, reason: '320×568 다크 결과 카드 오버플로 없음');

      await _tap(tester, find.byKey(const Key('rx-help-toggle')));
      await _settle(tester, 500);
      expect(tester.takeException(), isNull, reason: '320×568 다크 도움말 펼침 오버플로 없음');
      _expectNoEmoji(tester, '320×568 다크 v2.22 처방전');
    });

    testWidgets('320×568 라이트 — 실시간 가림 미리보기·슬라이더·전송 버튼·도움말 펼침 오버플로 없음', (tester) async {
      final client = _FakeAiClient()..rxResult = const AiRxResult(drugNames: ['타이레놀정500밀리그램']);
      final picker = _FakePicker()..cameraImage = ScanImage(bytes: _whitePng16(), mimeType: 'image/jpeg');
      await _pumpShell(tester, client: client, picker: picker, size: const Size(320, 568), dark: false);
      expect(tester.takeException(), isNull);

      await _tap(tester, find.byKey(const Key('rx-ai-camera')));
      await _pumpUntil(tester, () => find.byKey(const Key('rx-live-preview-image')).evaluate().isNotEmpty);
      await _settle(tester);
      expect(find.byKey(const Key('rx-live-preview-image')), findsOneWidget);
      expect(find.byKey(const Key('rx-live-mask-badge')), findsOneWidget);
      expect(tester.takeException(), isNull, reason: '320×568 라이트 실시간 가림 카드 오버플로 없음');

      // 0% 상태(가림 없음 배지)도 오버플로 없음
      final slider = tester.widget<Slider>(find.byKey(const Key('rx-mask-slider')));
      slider.onChanged!(0);
      await _settle(tester, 150);
      expect(find.byKey(const Key('rx-live-mask-none')), findsOneWidget);
      expect(tester.takeException(), isNull);

      // 다시 25%로 올려 전송
      tester.widget<Slider>(find.byKey(const Key('rx-mask-slider'))).onChanged!(25);
      await _settle(tester, 150);
      await _tap(tester, find.byKey(const Key('rx-ai-run')));
      await _pumpUntil(tester, () => find.byKey(const Key('rx-ai-result-card')).evaluate().isNotEmpty);
      await _settle(tester);
      expect(find.textContaining('위쪽 25% 가림'), findsWidgets);
      expect(tester.takeException(), isNull, reason: '320×568 라이트 결과 카드 오버플로 없음');

      await _tap(tester, find.byKey(const Key('rx-help-toggle')));
      await _settle(tester, 500);
      expect(tester.takeException(), isNull, reason: '320×568 라이트 도움말 펼침 오버플로 없음');
      _expectNoEmoji(tester, '320×568 라이트 v2.22 처방전');
    });

    test('readImageAspectRatio · maskTopPortion — 사진 비율 읽기와 0% 경계 · v2.29 BoxFit.contain 가림막', () async {
      expect(await readImageAspectRatio(_whitePng16()), closeTo(1.0, 0.001));
      expect(await readImageAspectRatio(Uint8List.fromList([9, 9, 9])), isNull, reason: '손상 사진은 기본 비율로');
      expect(rxMaskMinPct, 0);
      expect(rxMaskMaxPct, 60);
      expect(rxMaskDivisions, 12);
      expect(rxMaskDefaultPct, 20);
      expect(rxMaskBoundaryColor, const Color(0xFFF59E0B));

      // 0% 가림은 원본과 같은 픽셀 (검은 영역 없음)
      final masked0 = await maskTopPortion(_whitePng16(), 0);
      final rows = await _rgbRowsOf(masked0);
      expect(rows.every(_isNearWhite), isTrue, reason: '0%면 가림 없음');
      expect(appVersion, 'v2.30.2');
    });
  });
}
