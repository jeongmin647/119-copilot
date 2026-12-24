// 119 약물스캔 — v2.13 2단계 하이브리드 AI · 카메라/사진첩 · AI 설정 · 사진 미리보기 · 502/503 대응 · 자동 워밍업 · 사진 전송 최적화 테스트
//  · v2.13: 앱 실행 시 자동 서버 워밍업(warmUpServer — localOpenAi {root}/health GET · 35초 타임아웃 · 실패 조용히 무시) ·
//    AI 설정 저장 완료 시 재워밍업 · 사진 선택 maxWidth/maxHeight 1024 · imageQuality 78
//  · AI 설정 저장소: 기본값(Gemini · gemini-3.5-flash-lite) · 파일 저장/재실행 유지 · 기존 파일 미덮어쓰기 · 깨진 파일 안전
//  · AI 응답 JSON 파싱: single_pill · multi_pill · rx — 마크다운 코드블록(```json)이 섞여도 안전
//  · 요청 조립: Gemini 엔드포인트(generativelanguage.googleapis.com/v1beta/models/{model}:generateContent?key=)
//              · OpenAI 호환 로컬 서버 URL 보정 · 본문 · 응답 텍스트 추출
//  · AI ↔ 오프라인 DB 대조: 동의어 보정 · 각인/외형 대조 · 외형이 틀리면 각인만으로 재대조 · 처방전 약품명 일괄 대조
//  · 가짜 AI 클라이언트 · 가짜 사진 선택기 주입(AiScope)으로
//      - 낱알 1정: 로딩 → 앞·뒤 각인·모양·주색상·제형 자동 입력 → 즉시 오프라인 DB 검색 결과 표시
//      - 다중 스캔: 분석 중 isAnalyzing 회색 스피너 회전 → 완료 시 결과 카드 · 고위험/주의 경고 · 낱알 총 개수 반영
//      - 처방전: 위쪽 가림(maskTopPortion) 후 전송 → 약품명 DB 일괄 대조 · 결과 카드 · 개인정보 안내
//      - 오류/미설정: 친절한 안내 배너 + [설정 열기]
//  · v2.19: APP 상단 바 AI 설정 톱니바퀴·카드 [AI 설정] 링크 숨김 — 상단 ㄱㄱㄷ 로고(Key('header-logo-secret-tap')) 10회 연속 터치로 설정 시트 열기
//  · 설정 시트: Gemini ↔ 로컬 모드 전환 · 저장 · 유지
//  · v2.11 사진 미리보기 썸네일(Key('ai-scan-preview-image')): 분석 중 + 완료 후 표시 · 새 사진 선택 시 갱신 · [초기화] 시 제거
//    · 처방전 탭은 위쪽 가림(maskTopPortion)이 적용된 실제 전송 이미지 그대로를 미리보기로 보여 준다

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';

import '../lib/core/ai_db_match.dart';
import '../lib/core/ai_settings_store.dart';
import '../lib/core/ai_vision_client.dart';
import '../lib/core/app_nav.dart';
import '../lib/core/app_theme.dart';
import '../lib/core/bookmark_store.dart';
import '../lib/core/guidelines_data.dart';
import '../lib/core/pill_engine.dart';
import '../lib/screens/app_shell.dart';
import '../lib/screens/pill_detail_sheet.dart';
import '../lib/screens/scan_tab.dart';
import '../lib/widgets/common.dart';

late List<PillItem> _db;

/// 16x16 흰색 PNG (처방전 가림 처리 · 위젯 테스트용)
const String _whitePng16B64 =
    'iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAIAAACQkWg2AAAAGUlEQVR4nGP8//8/AymAiSTVoxpGNQwpDQBVbQMdPVIhQwAAAABJRU5ErkJggg==';

Uint8List _whitePng16() => Uint8List.fromList(base64Decode(_whitePng16B64));

/// v2.29 — 가림 이미지가 JPEG(손실 압축)이므로 R/G/B 각 성분이 기준색과 ±40 이내인지 확인한다.
bool _nearRgb(int rgb, int expected) {
  int ch(int v, int shift) => (v >> shift) & 0xFF;
  for (final shift in [16, 8, 0]) {
    if ((ch(rgb, shift) - ch(expected, shift)).abs() > 40) return false;
  }
  return true;
}

class _FakeAiClient implements AiVisionClient {
  int singleCalls = 0;
  int multiCalls = 0;
  int rxCalls = 0;
  int warmUpCalls = 0;
  int singleBackCalls = 0;
  int multiBackCalls = 0;
  Uint8List? lastBytes;
  String? lastMime;
  Uint8List? lastBackBytes;
  String? lastBackMime;
  AiSettings? lastSettings;
  AiSettings? lastWarmUpSettings;
  Completer<void>? gate;

  AiSinglePillResult singleResult = const AiSinglePillResult();
  AiMultiPillResult multiResult = const AiMultiPillResult(pills: []);
  AiRxResult rxResult = const AiRxResult(drugNames: []);
  Object? error;

  @override
  Future<void> warmUpServer(AiSettings settings) async {
    warmUpCalls++;
    lastWarmUpSettings = settings;
  }

  Future<T> _finish<T>(T value) async {
    final g = gate;
    if (g != null) await g.future;
    final e = error;
    if (e != null) throw e;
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
    if (backImageBytes != null) singleBackCalls++;
    lastSettings = settings;
    lastBytes = imageBytes;
    lastMime = mimeType;
    lastBackBytes = backImageBytes;
    lastBackMime = backMimeType;
    return _finish(singleResult);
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
    if (backImageBytes != null) multiBackCalls++;
    lastSettings = settings;
    lastBytes = imageBytes;
    lastMime = mimeType;
    lastBackBytes = backImageBytes;
    lastBackMime = backMimeType;
    return _finish(multiResult);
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

/// v2.13 — image_picker에 실제로 넘기는 maxWidth/maxHeight/imageQuality를 기록하는 가짜 ImagePicker
class _RecordingImagePicker extends ImagePicker {
  ImageSource? lastSource;
  double? lastMaxWidth;
  double? lastMaxHeight;
  int? lastImageQuality;
  int calls = 0;

  @override
  Future<XFile?> pickImage({
    required ImageSource source,
    double? maxWidth,
    double? maxHeight,
    int? imageQuality,
    CameraDevice preferredCameraDevice = CameraDevice.rear,
    bool requestFullMetadata = true,
  }) async {
    calls++;
    lastSource = source;
    lastMaxWidth = maxWidth;
    lastMaxHeight = maxHeight;
    lastImageQuality = imageQuality;
    return null;
  }
}

final List<File> _tmpFiles = [];

File _tmpFile(String tag) {
  final f = File(
    '${Directory.systemTemp.path}${Platform.pathSeparator}pillscan_${tag}_${DateTime.now().microsecondsSinceEpoch}.json',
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

/// v2.19 — 숨겨진 AI 설정 시트 열기: 상단 ㄱㄱㄷ 로고를 10번 연속 터치(각 간격 2초 이내)
Future<void> _tapLogoSecret(WidgetTester tester, {Finder? target}) async {
  final logo = target ?? find.byKey(const Key('header-logo-secret-tap'));
  expect(logo, findsOneWidget);
  for (var i = 0; i < 10; i++) {
    await tester.tap(logo);
    await tester.pump(const Duration(milliseconds: 60));
  }
  await _settle(tester);
}

/// 결과 카드가 화면에 보일 때까지 아래로 스크롤한다.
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

/// v2.20 — 지정한 키의 Image.memory 바이트를 꺼낸다 (다중 스캔 슬롯 미리보기 검증)
Uint8List _imageBytesOf(WidgetTester tester, String key) {
  final img = tester.widget<Image>(find.byKey(Key(key)));
  final provider = img.image as MemoryImage;
  return provider.bytes;
}

/// v2.20 — 다중 스캔 [AI 스캔] 버튼 활성화 여부
bool _multiRunEnabled(WidgetTester tester) {
  final ink = tester.widget<InkWell>(
    find.descendant(of: find.byKey(const Key('multi-ai-run')), matching: find.byType(InkWell)),
  );
  return ink.onTap != null;
}

/// APP 셸을 가짜 AI 클라이언트 · 가짜 사진 선택기 · 임시 설정 저장소와 함께 띄운다.
Future<AiSettingsStore> _pumpShell(
  WidgetTester tester, {
  required _FakeAiClient client,
  required _FakePicker picker,
  AiSettings? initial = const AiSettings(geminiApiKey: 'TEST_KEY'),
  AppTab tab = AppTab.singlePill,
  Size size = const Size(412, 1500),
  bool dark = false,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final store = AiSettingsStore(file: _tmpFile('ai_settings'));
  if (initial != null) {
    await store.save(initial);
  }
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
  return store;
}

void main() {
  setUpAll(() {
    _db = decodePillDbGz(File('assets/pills_db.json.gz').readAsBytesSync());
  });

  tearDown(_deleteTmpFiles);

  // ───────────────────────────── AI 설정 저장소 ─────────────────────────────

  group('AI 설정 저장소 (AiSettingsStore)', () {
    test('기본값 — 외부망 Gemini · 모델 gemini-3.5-flash-lite · 미설정', () {
      const s = AiSettings();
      expect(s.provider, AiProvider.gemini);
      expect(s.isGemini, isTrue);
      expect(s.effectiveGeminiModel, 'gemini-3.5-flash-lite');
      expect(AiSettings.geminiDefaultModel, 'gemini-3.5-flash-lite');
      expect(s.isConfigured, isFalse);
      expect(s.missingHint, contains('Gemini API 키'));
      expect(s.summaryLine, contains('외부망 · Gemini API'));
      // 빈 모델명은 기본 모델로 동작
      expect(const AiSettings(geminiApiKey: 'K', geminiModel: '  ').effectiveGeminiModel, 'gemini-3.5-flash-lite');
      // 로컬 모드는 주소 + 모델명이 있어야 설정 완료
      expect(const AiSettings(provider: AiProvider.localOpenAi, localUrl: 'http://192.168.0.10:11434/v1/chat/completions').isConfigured, isFalse);
      expect(
        const AiSettings(
          provider: AiProvider.localOpenAi,
          localUrl: 'http://192.168.0.10:11434/v1/chat/completions',
          localModel: 'qwen2.5-vl',
        ).isConfigured,
        isTrue,
      );
    });

    test('저장 → 파일 → 새 저장소 load()로 재실행 유지 (Gemini ↔ 로컬 모드 전환)', () async {
      final file = _tmpFile('store_persist');
      final store = AiSettingsStore(file: file);
      await store.load();
      expect(store.settings.isConfigured, isFalse, reason: '파일이 없으면 기본 설정');

      // 모드 2: 내부망 로컬 서버로 저장
      await store.save(const AiSettings(
        provider: AiProvider.localOpenAi,
        localUrl: 'http://192.168.0.10:11434/v1/chat/completions',
        localModel: 'qwen2.5-vl',
        localApiKey: 'LOCAL_KEY',
      ));
      expect(file.existsSync(), isTrue);
      final saved = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
      expect(saved['provider'], 'local');
      expect(saved['local_url'], 'http://192.168.0.10:11434/v1/chat/completions');
      expect(saved['local_model'], 'qwen2.5-vl');

      // 재실행 — 새 저장소가 파일에서 그대로 읽는다
      final reopened = AiSettingsStore(file: file);
      await reopened.load();
      expect(reopened.settings.provider, AiProvider.localOpenAi);
      expect(reopened.settings.localUrl, 'http://192.168.0.10:11434/v1/chat/completions');
      expect(reopened.settings.localModel, 'qwen2.5-vl');
      expect(reopened.settings.localApiKey, 'LOCAL_KEY');
      expect(reopened.settings.isConfigured, isTrue);

      // 모드 1 Gemini로 다시 전환 저장
      await reopened.save(const AiSettings(
        provider: AiProvider.gemini,
        geminiApiKey: 'AIza-test',
        geminiModel: 'gemini-2.5-pro',
      ));
      final back = AiSettingsStore(file: file);
      await back.load();
      expect(back.settings.provider, AiProvider.gemini);
      expect(back.settings.geminiApiKey, 'AIza-test');
      expect(back.settings.geminiModel, 'gemini-2.5-pro');
      expect(back.settings.effectiveGeminiModel, 'gemini-2.5-pro');
    });

    test('기존 저장된 설정 파일은 덮어쓰지 않는다 — 저장된 모델명 유지 · 읽기만 하면 파일 그대로', () async {
      final file = _tmpFile('store_existing');
      file.writeAsStringSync(jsonEncode({
        'version': 1,
        'provider': 'gemini',
        'gemini_api_key': 'OLD_KEY',
        'gemini_model': 'gemini-2.5-flash',
        'local_url': '',
        'local_model': '',
        'local_api_key': '',
      }));
      final before = file.readAsStringSync();
      final store = AiSettingsStore(file: file);
      await store.load();
      expect(store.settings.geminiModel, 'gemini-2.5-flash', reason: '저장된 모델명은 새 기본값으로 바뀌지 않는다');
      expect(store.settings.effectiveGeminiModel, 'gemini-2.5-flash');
      expect(file.readAsStringSync(), before, reason: 'load()는 기존 설정 파일을 다시 쓰지 않는다');

      // 모델명이 비어 저장된 옛 파일은 비어 있는 동안 새 기본 모델을 쓴다(파일은 그대로)
      file.writeAsStringSync(jsonEncode({'version': 1, 'provider': 'gemini', 'gemini_api_key': 'K', 'gemini_model': ''}));
      final legacy = file.readAsStringSync();
      final store2 = AiSettingsStore(file: file);
      await store2.load();
      expect(store2.settings.effectiveGeminiModel, 'gemini-3.5-flash-lite');
      expect(file.readAsStringSync(), legacy);
    });

    test('깨진 파일 · 저장 실패에도 예외 없이 안전', () async {
      final bad = _tmpFile('store_corrupt');
      bad.writeAsStringSync('{ this is not json');
      final store = AiSettingsStore(file: bad);
      await store.load();
      expect(store.settings.provider, AiProvider.gemini);
      expect(store.settings.isConfigured, isFalse);
      expect(store.isLoaded, isTrue);

      // 저장 위치가 파일이 아닌 디렉터리여도 예외 없이 메모리 설정으로 동작
      final dir = Directory.systemTemp.createTempSync('pillscan_ai_dir_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final broken = AiSettingsStore(file: File(dir.path));
      await broken.save(const AiSettings(geminiApiKey: 'KEY_IN_MEMORY'));
      expect(broken.settings.geminiApiKey, 'KEY_IN_MEMORY');
      await broken.load();
      expect(broken.settings.geminiApiKey, 'KEY_IN_MEMORY', reason: '읽기 실패 시 기본 설정으로 되돌아가지 않고 안전하게 유지');
    });
  });

  // ───────────────────────────── JSON 파싱 ─────────────────────────────

  group('AI 응답 JSON 파싱 (마크다운 코드블록 안전 파싱)', () {
    test('single_pill — ```json 코드블록 · 앞뒤 설명 문장이 섞여도 파싱', () {
      const raw = '''사진을 판독했습니다.
```json
{
  "front_imprint": "VGR 50",
  "back_imprint": "PFIZER",
  "shape": "마름모",
  "color": "파랑",
  "form": "정제",
  "confidence": 0.92,
  "note": "각인이 선명함"
}
```
참고용입니다.''';
      final r = parseSinglePillAiResponse(raw);
      expect(r.frontImprint, 'VGR 50');
      expect(r.backImprint, 'PFIZER');
      expect(r.shape, '마름모');
      expect(r.color, '파랑');
      expect(r.form, '정제');
      expect(r.confidence, closeTo(0.92, 0.0001));
      expect(r.note, '각인이 선명함');
      expect(r.hasImprint, isTrue);
    });

    test('multi_pill — pills 배열 · confidence 문자열/퍼센트 보정', () {
      const raw = '''```json
{
  "pills": [
    {"name": "플라빅스정", "front_imprint": "75", "back_imprint": "1171", "shape": "원형", "color": "분홍", "form": "정제", "confidence": "90%", "note": "선명"},
    {"front_imprint": "", "back_imprint": "", "shape": "원형", "color": "하양", "form": "", "confidence": 0.4, "note": "가려짐"}
  ],
  "note": "2정 확인"
}
```''';
      final r = parseMultiPillAiResponse(raw);
      expect(r.pills.length, 2);
      expect(r.pills[0].name, '플라빅스정');
      expect(r.pills[0].frontImprint, '75');
      expect(r.pills[0].backImprint, '1171');
      expect(r.pills[0].confidence, closeTo(0.9, 0.0001), reason: '"90%" → 0.9');
      expect(r.pills[1].hasImprint, isFalse);
      expect(r.pills[1].confidence, closeTo(0.4, 0.0001));
      expect(r.note, '2정 확인');
    });

    test('rx — drug_names 중복 제거 · 순서 유지 · 공백 정리', () {
      const raw = '''{
  "drug_names": ["플라빅스정75밀리그램", " 타이레놀정500밀리그램 ", "플라빅스정75밀리그램", "", "노바스크정5밀리그램"],
  "note": "3개 판독"
}''';
      final r = parseRxAiResponse(raw);
      expect(r.drugNames, ['플라빅스정75밀리그램', '타이레놀정500밀리그램', '노바스크정5밀리그램']);
      expect(r.note, '3개 판독');
    });

    test('깨진 응답 · 형식이 다른 응답은 AiVisionException', () {
      expect(() => parseSinglePillAiResponse('판독 불가'), throwsA(isA<AiVisionException>()));
      expect(() => parseMultiPillAiResponse('{"pills": 3}'), throwsA(isA<AiVisionException>()));
      expect(() => parseRxAiResponse('{"note": "없음"}'), throwsA(isA<AiVisionException>()));
      expect(() => parseRxAiResponse(''), throwsA(isA<AiVisionException>()));
    });

    test('프롬프트에 JSON 스키마 키와 개인정보 금지 지시가 들어 있다', () {
      final single = buildAiSinglePillPrompt();
      for (final k in ['front_imprint', 'back_imprint', 'shape', 'color', 'form', 'confidence', 'note']) {
        expect(single, contains(k), reason: 'single_pill 스키마 키 $k');
      }
      final multi = buildAiMultiPillPrompt();
      expect(multi, contains('"pills"'));
      expect(multi, contains('front_imprint'));
      final rx = buildAiRxPrompt();
      expect(rx, contains('"drug_names"'));
      expect(rx, contains('개인정보'));
      expect(rx, contains('주민등록번호'));
      expect(single, contains('JSON만'));
    });
  });

  // ───────────────────────────── 요청 조립 ─────────────────────────────

  group('하이브리드 요청 조립 (Gemini · OpenAI 호환 로컬)', () {
    test('Gemini 엔드포인트 · 요청 본문 (inline_data base64 · JSON 응답 강제 · v2.29 키 헤더 이전)', () {
      const s = AiSettings(geminiApiKey: 'TEST_KEY');
      final uri = buildGeminiEndpoint(s);
      // v2.29 — API 키를 URL 쿼리에서 제거하고 x-goog-api-key 헤더로만 보낸다.
      expect(
        uri.toString(),
        'https://generativelanguage.googleapis.com/v1beta/models/gemini-3.5-flash-lite:generateContent',
      );
      expect(uri.toString(), isNot(contains('key=')));
      expect(uri.queryParameters.containsKey('key'), isFalse);
      // 모델명 수정 가능
      final custom = buildGeminiEndpoint(const AiSettings(geminiApiKey: 'K', geminiModel: 'gemini-2.5-pro'));
      expect(custom.toString(), contains('/v1beta/models/gemini-2.5-pro:generateContent'));
      expect(custom.toString(), isNot(contains('key=K')));

      final bytes = Uint8List.fromList([1, 2, 3, 4]);
      final body = buildGeminiRequestBody('프롬프트', bytes, 'image/jpeg');
      final contents = body['contents'] as List;
      final parts = (contents.first as Map)['parts'] as List;
      expect((parts[0] as Map)['text'], '프롬프트');
      final inline = (parts[1] as Map)['inline_data'] as Map;
      expect(inline['mime_type'], 'image/jpeg');
      expect(inline['data'], base64Encode(bytes));
      final cfg = body['generationConfig'] as Map;
      expect(cfg['responseMimeType'], 'application/json');
      // v2.29 — 죽은 옵션 temperature 제거 · maxOutputTokens 2048 상한
      expect(cfg.containsKey('temperature'), isFalse);
      expect(cfg['maxOutputTokens'], 2048);
      expect(geminiMaxOutputTokens, 2048);
    });

    test('로컬 서버 URL 보정 · OpenAI 호환 요청 본문 (image_url data URL)', () {
      expect(
        normalizeLocalChatUrl('http://192.168.0.10:11434/v1/chat/completions'),
        'http://192.168.0.10:11434/v1/chat/completions',
      );
      expect(normalizeLocalChatUrl('192.168.0.10:11434/v1'), 'http://192.168.0.10:11434/v1/chat/completions');
      expect(normalizeLocalChatUrl('http://192.168.0.10:11434'), 'http://192.168.0.10:11434/v1/chat/completions');
      expect(normalizeLocalChatUrl('http://192.168.0.10:11434/v1/'), 'http://192.168.0.10:11434/v1/chat/completions');
      expect(normalizeLocalChatUrl('http://10.0.0.5:8000/pills/vl'), 'http://10.0.0.5:8000/pills/vl');
      expect(normalizeLocalChatUrl('  '), '');

      final bytes = Uint8List.fromList([9, 8, 7]);
      final body = buildLocalChatRequestBody('qwen2.5-vl', '프롬프트', bytes, 'image/png');
      expect(body['model'], 'qwen2.5-vl');
      expect(body['stream'], false);
      final messages = body['messages'] as List;
      expect((messages[0] as Map)['role'], 'system');
      expect('${(messages[0] as Map)['content']}', contains('JSON'));
      final userContent = (messages[1] as Map)['content'] as List;
      expect((userContent[0] as Map)['text'], '프롬프트');
      final imageUrl = ((userContent[1] as Map)['image_url'] as Map)['url'] as String;
      expect(imageUrl, 'data:image/png;base64,${base64Encode(bytes)}');
    });

    test('응답 텍스트 추출 — Gemini candidates · OpenAI choices · 차단/오류 처리', () {
      const geminiOk = '{"candidates":[{"content":{"parts":[{"text":"{\\"front_imprint\\":\\"75\\"}"}]},"finishReason":"STOP"}]}';
      expect(extractGeminiText(geminiOk), '{"front_imprint":"75"}');
      expect(
        () => extractGeminiText('{"promptFeedback":{"blockReason":"SAFETY"}}'),
        throwsA(isA<AiVisionException>()),
      );
      expect(() => extractGeminiText('{"candidates":[]}'), throwsA(isA<AiVisionException>()));

      const localOk = '{"choices":[{"message":{"role":"assistant","content":"```json\\n{\\"pills\\":[]}\\n```"}}]}';
      expect(extractLocalChatText(localOk), contains('"pills"'));
      expect(
        () => extractLocalChatText('{"error":{"message":"model not found"}}'),
        throwsA(isA<AiVisionException>()),
      );
      expect(() => extractLocalChatText('not json'), throwsA(isA<AiVisionException>()));
    });

    test('HttpAiVisionClient — 설정 미비 시 네트워크 호출 없이 needsSettings 예외', () async {
      final client = HttpAiVisionClient();
      await expectLater(
        () => client.analyzeSinglePill(const AiSettings(), Uint8List.fromList([1])),
        throwsA(isA<AiVisionException>().having((e) => e.needsSettings, 'needsSettings', isTrue)),
      );
      await expectLater(
        () => client.analyzePrescription(
          const AiSettings(provider: AiProvider.localOpenAi, localUrl: 'http://192.168.0.10:11434/v1/chat/completions'),
          Uint8List.fromList([1]),
        ),
        throwsA(isA<AiVisionException>().having((e) => e.needsSettings, 'needsSettings', isTrue)),
      );
    });
  });

  // ───────────────────────────── AI ↔ 오프라인 DB 대조 ─────────────────────────────

  group('AI 판독값 ↔ 오프라인 DB 대조', () {
    test('matchAiOptionValue — 색·모양·제형 동의어 보정 · 모르면 null', () {
      expect(matchAiOptionValue('하양', colorOptions), '하양');
      expect(matchAiOptionValue('백색', colorOptions), '하양');
      expect(matchAiOptionValue('흰색', colorOptions), '하양');
      expect(matchAiOptionValue('분홍색', colorOptions), '분홍');
      expect(matchAiOptionValue('타원', shapeOptions), '타원형');
      expect(matchAiOptionValue('마름모형', shapeOptions), '마름모');
      expect(matchAiOptionValue('장방형', shapeOptions), '장방형');
      expect(matchAiOptionValue('필름코팅정', formOptions), '정제');
      expect(matchAiOptionValue('연질캡슐', formOptions), '연질');
      expect(matchAiOptionValue('모름', colorOptions), isNull);
      expect(matchAiOptionValue('', shapeOptions), isNull);
    });

    test('matchAiPillGuess — 각인·외형으로 실약 대조 (플라빅스 75/1171 원형 · 분홍 · 정제)', () {
      const g = AiPillGuess(
        frontImprint: '75',
        backImprint: '1171',
        shape: '원형',
        color: '분홍',
        form: '정제',
        confidence: 0.9,
      );
      final m = matchAiPillGuess(_db, g);
      expect(m.best, isNotNull);
      expect(m.best!.itemName, contains('플라빅스'));
      expect(m.best!.printFront, '75');
      expect(m.best!.printBack, '1171');
      expect(m.shape, '원형');
      expect(m.color, '분홍');
      expect(m.form, '정제');
      expect(m.result.isStrictMatch, isTrue, reason: '각인 + 외형 조건이 모두 일치하는 엄격 일치');
      expect(m.relaxed, isFalse);
      expect(m.matchedByName, isFalse);
    });

    test('matchAiPillGuess — 외형 조건이 틀리면 외형을 빼고 각인만으로 재대조(relaxed)', () {
      const g = AiPillGuess(frontImprint: '75', backImprint: '1171', color: '노랑', shape: '삼각형');
      final m = matchAiPillGuess(_db, g);
      expect(m.best, isNotNull);
      expect(m.best!.itemName, contains('플라빅스'));
      expect(m.relaxed, isTrue, reason: '외형이 맞지 않아 외형 조건을 빼고 각인만으로 다시 찾았다');
      expect(m.result.isStrictMatch, isFalse);
    });

    test('matchAiPillGuess — 각인을 못 읽으면 AI 약품명으로 대체 대조', () {
      const g = AiPillGuess(name: '노바스크정5밀리그램', shape: '팔각형', color: '하양');
      final m = matchAiPillGuess(_db, g);
      expect(m.best, isNotNull);
      expect(m.best!.itemName, contains('노바스크'));
      expect(m.matchedByName, isTrue);
    });

    test('matchRxDrugNames — 처방전 약품명 일괄 대조 (용량 표기 차이 · 공백 · 없는 약)', () {
      final matches = matchRxDrugNames(_db, const [
        '플라빅스정75밀리그램',
        '타이레놀 500mg',
        '노바스크정5밀리그램',
        '존재하지않는약품정',
      ]);
      expect(matches.length, 4);
      expect(matches[0].best, isNotNull);
      expect(matches[0].best!.itemName, contains('플라빅스'));
      expect(matches[1].best, isNotNull, reason: '"타이레놀 500mg" → 용량 표기를 줄여 재시도');
      expect(matches[1].best!.itemName, contains('타이레놀정500'), reason: '비슷한 다른 제품(타이레놀콜드 등)보다 용량까지 맞는 제품을 고른다');
      expect(matches[2].best, isNotNull);
      expect(matches[2].best!.itemName, contains('노바스크정5'), reason: '노바스크 3개 용량 중 5밀리그램 제품을 고른다');
      expect(matches[3].best, isNull, reason: 'DB에 없는 약품명');
    });

    test('collectRiskRules — danger → warning → info 순서로 모은다', () {
      final matched = <PillItem>[];
      for (final name in ['플라빅스정75밀리그램', '타이레놀정500밀리그램', '노바스크정5밀리그램']) {
        final best = searchRxDrugName(_db, name).items.first;
        matched.add(best);
      }
      final rules = collectRiskRules(matched);
      expect(rules.map((r) => r.severity).toList(), ['danger', 'warning', 'info']);
      expect(rules.first.id, 'bleeding_risk');
      expect(rules[1].id, 'intoxication_sedation');
      expect(rules[2].id, 'cardio_hypotension');
    });
  });

  // ───────────────────────────── 설정 시트 · 상단 톱니바퀴 ─────────────────────────────

  group('v2.19 상단 AI 설정 숨김(로고 10회 터치) · 설정 시트', () {
    testWidgets('v2.19 상단 톱니바퀴 숨김 · 로고 10회 터치 → 설정 시트 → 로컬 모드 전환 · 입력 · 저장 → 파일 저장 · 재열기 시 유지', (tester) async {
      final client = _FakeAiClient();
      final picker = _FakePicker();
      final store = await _pumpShell(tester, client: client, picker: picker);

      // v2.19: 상단 톱니바퀴는 숨기고 다크모드 토글 오른쪽에 처음으로 버튼만 같은 줄에 남는다
      expect(find.byKey(const Key('ai-settings-button')), findsNothing);
      expect(find.byIcon(Icons.settings_outlined), findsNothing);
      final darkRect = tester.getRect(find.byKey(const Key('app-dark-toggle')));
      final homeRect = tester.getRect(find.byKey(const Key('app-home-button')));
      expect(homeRect.left, greaterThanOrEqualTo(darkRect.right), reason: '다크모드 버튼 오른쪽에 처음으로 버튼');
      expect(homeRect.center.dy, closeTo(darkRect.center.dy, 2), reason: '다크모드 버튼과 같은 줄');

      // 상단 ㄱㄱㄷ 로고 10회 연속 터치로 숨겨진 설정 시트 열기 — 기본은 모드 1(Gemini) · 기본 모델 gemini-3.5-flash-lite
      expect(find.byKey(const Key('header-logo-secret-tap')), findsOneWidget);
      expect(find.byKey(const Key('ai-settings-sheet')), findsNothing);
      await _tapLogoSecret(tester);
      expect(find.byKey(const Key('ai-settings-sheet')), findsOneWidget);
      expect(find.byKey(const Key('ai-mode-gemini')), findsOneWidget);
      expect(find.byKey(const Key('ai-mode-local')), findsOneWidget);
      expect(find.byKey(const Key('ai-gemini-key')), findsOneWidget);
      expect(tester.widget<TextField>(find.byKey(const Key('ai-gemini-model'))).controller!.text, 'gemini-3.5-flash-lite');
      expect(find.byKey(const Key('ai-local-url')), findsNothing, reason: 'Gemini 모드에서는 로컬 서버 입력칸이 숨겨진다');
      expect(find.textContaining('저장된 설정: 외부망 · Gemini API · gemini-3.5-flash-lite · 키 설정됨'), findsOneWidget);
      expect(find.textContaining('기본값 gemini-3.5-flash-lite'), findsOneWidget);

      // 모드 2(내부망 로컬 AI 서버)로 전환
      await _tap(tester, find.byKey(const Key('ai-mode-local')));
      expect(find.byKey(const Key('ai-local-url')), findsOneWidget);
      expect(find.byKey(const Key('ai-local-model')), findsOneWidget);
      expect(find.byKey(const Key('ai-local-key')), findsOneWidget);
      expect(find.byKey(const Key('ai-gemini-key')), findsNothing, reason: '로컬 모드에서는 Gemini 입력칸이 숨겨진다');

      await tester.enterText(find.byKey(const Key('ai-local-url')), 'http://192.168.0.10:11434/v1/chat/completions');
      await tester.enterText(find.byKey(const Key('ai-local-model')), 'qwen2.5-vl');
      await tester.enterText(find.byKey(const Key('ai-local-key')), 'LOCAL_TOKEN');
      await _settle(tester, 200);
      await _tap(tester, find.byKey(const Key('ai-settings-save')));

      // 저장 → 시트 닫힘 · 스낵바 · 저장소/파일 갱신
      expect(find.byKey(const Key('ai-settings-sheet')), findsNothing);
      expect(store.settings.provider, AiProvider.localOpenAi);
      expect(store.settings.localUrl, 'http://192.168.0.10:11434/v1/chat/completions');
      expect(store.settings.localModel, 'qwen2.5-vl');
      expect(store.settings.localApiKey, 'LOCAL_TOKEN');
      expect(store.file!.existsSync(), isTrue);
      final savedJson = jsonDecode(store.file!.readAsStringSync()) as Map<String, dynamic>;
      expect(savedJson['provider'], 'local');
      expect(savedJson['local_url'], 'http://192.168.0.10:11434/v1/chat/completions');
      expect(savedJson['local_model'], 'qwen2.5-vl');
      expect(find.textContaining('AI 설정을 저장했습니다'), findsWidgets);

      // 낱알 1정 카드의 AI 상태 1줄에도 새 모드가 반영된다
      expect(find.textContaining('AI: 내부망 · 로컬 AI 서버 · qwen2.5-vl'), findsOneWidget);

      // 다시 열면 저장된 값이 그대로 채워져 있다
      await _tapLogoSecret(tester);
      expect(tester.widget<TextField>(find.byKey(const Key('ai-local-url'))).controller!.text,
          'http://192.168.0.10:11434/v1/chat/completions');
      expect(tester.widget<TextField>(find.byKey(const Key('ai-local-model'))).controller!.text, 'qwen2.5-vl');

      // Gemini 모드로 되돌아가 키 · 모델명 수정 저장
      await _tap(tester, find.byKey(const Key('ai-mode-gemini')));
      await tester.enterText(find.byKey(const Key('ai-gemini-key')), 'AIza-NEW-KEY');
      await tester.enterText(find.byKey(const Key('ai-gemini-model')), 'gemini-2.5-pro');
      await _settle(tester, 200);
      await _tap(tester, find.byKey(const Key('ai-settings-save')));
      expect(store.settings.provider, AiProvider.gemini);
      expect(store.settings.geminiApiKey, 'AIza-NEW-KEY');
      expect(store.settings.geminiModel, 'gemini-2.5-pro');
      expect(find.textContaining('AI: 외부망 · Gemini API · gemini-2.5-pro · 키 설정됨'), findsOneWidget);

      // 재실행 시뮬레이션 — 같은 파일에서 새 저장소가 읽어 유지
      final again = AiSettingsStore(file: store.file);
      await again.load();
      expect(again.settings.geminiModel, 'gemini-2.5-pro');
      expect(again.settings.geminiApiKey, 'AIza-NEW-KEY');
      _expectNoEmoji(tester, '설정 저장 후 낱알 1정');
    });

    testWidgets('v2.19 320×568 다크 모드 — 카드 [AI 설정] 링크 숨김 · 로고 10회 터치로 설정 시트 열림 · 오버플로 없음', (tester) async {
      final client = _FakeAiClient();
      final picker = _FakePicker();
      await _pumpShell(tester, client: client, picker: picker, size: const Size(320, 568), dark: true);
      expect(tester.takeException(), isNull);
      expect(appVersion, 'v2.30.2');
      expect(find.byType(AppShell), findsOneWidget);

      // v2.19: 낱알 1정 카드의 [AI 설정] 링크는 숨김
      expect(find.byKey(const Key('search-ai-settings')), findsNothing);
      expect(find.text('AI 설정'), findsNothing);

      // 상단 ㄱㄱㄷ 로고 10회 연속 터치로 설정 시트 열기
      await _tapLogoSecret(tester);
      expect(find.byKey(const Key('ai-settings-sheet')), findsOneWidget);
      expect(tester.takeException(), isNull, reason: '320×568 다크 설정 시트 오버플로 없음');
      _expectNoEmoji(tester, 'AI 설정 시트 320 다크');
      // 로컬 모드 입력칸도 320 폭에서 오버플로 없음
      await _tap(tester, find.byKey(const Key('ai-mode-local')));
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(find.byKey(const Key('ai-settings-save')));
      await tester.pump(const Duration(milliseconds: 120));
      expect(tester.takeException(), isNull);
      await _tap(tester, find.byKey(const Key('ai-settings-close')));
      expect(find.byKey(const Key('ai-settings-sheet')), findsNothing);
      expect(tester.takeException(), isNull);

      // v2.19: 다중 스캔 · 처방전 카드의 [AI 설정] 링크도 숨김
      await _tap(tester, find.byKey(const Key('tab-multi')));
      expect(find.byKey(const Key('multi-ai-settings')), findsNothing);
      expect(find.text('AI 설정'), findsNothing);
      await _tap(tester, find.byKey(const Key('tab-rx')));
      expect(find.byKey(const Key('rx-ai-settings')), findsNothing);
      expect(find.text('AI 설정'), findsNothing);
      expect(tester.takeException(), isNull);
      _expectNoEmoji(tester, '처방전 탭 320 다크');
    });

    testWidgets('미설정 상태 — [카메라 찍기] → 친절한 안내 배너 + [설정 열기] → 설정 시트 · 사진/AI 호출 없음', (tester) async {
      final client = _FakeAiClient();
      final picker = _FakePicker()..cameraImage = ScanImage(bytes: Uint8List.fromList([1, 2, 3]));
      await _pumpShell(tester, client: client, picker: picker, initial: null);

      expect(find.textContaining('AI: 외부망 · Gemini API · 미설정'), findsOneWidget);
      await _tap(tester, find.byKey(const Key('search-ai-camera')));
      expect(find.byKey(const Key('search-ai-error')), findsOneWidget);
      expect(find.textContaining('AI 설정을 먼저 완료해 주세요'), findsOneWidget);
      expect(
        find.descendant(of: find.byKey(const Key('search-ai-error')), matching: find.textContaining('Gemini API 키를 입력해 주세요')),
        findsOneWidget,
      );
      expect(picker.cameraCalls, 0, reason: '설정이 없으면 사진을 가져오지 않는다');
      expect(client.singleCalls, 0, reason: '설정이 없으면 AI를 호출하지 않는다');

      expect(find.byKey(const Key('search-ai-error-settings')), findsOneWidget);
      await _tap(tester, find.byKey(const Key('search-ai-error-settings')));
      expect(find.byKey(const Key('ai-settings-sheet')), findsOneWidget, reason: '[설정 열기]로 바로 설정 시트를 연다');
      await _tap(tester, find.byKey(const Key('ai-settings-close')));
      expect(find.byKey(const Key('ai-settings-sheet')), findsNothing);
      expect(find.byKey(const Key('search-ai-error')), findsOneWidget, reason: '배너는 설정을 저장할 때까지 유지');
    });
  });

  // ───────────────────────────── 낱알 1정 AI 자동 입력 ─────────────────────────────

  group('낱알 1정 — AI 사진 스캔 자동 입력 + 즉시 오프라인 DB 검색', () {
    testWidgets('카메라 찍기 → 로딩 → 앞·뒤 각인·모양·주색상·제형 자동 입력 → 즉시 DB 검색 결과 표시', (tester) async {
      final client = _FakeAiClient()
        ..gate = Completer<void>()
        ..singleResult = const AiSinglePillResult(
          frontImprint: '75',
          backImprint: '1171',
          shape: '원형',
          color: '분홍',
          form: '정제',
          line: '없음',
          confidence: 0.91,
          note: '각인이 선명함',
        );
      final picker = _FakePicker()
        ..cameraImage = ScanImage(bytes: Uint8List.fromList([1, 2, 3, 4]), mimeType: 'image/jpeg', name: 'pill.jpg');
      await _pumpShell(tester, client: client, picker: picker);

      await _tap(tester, find.byKey(const Key('search-ai-camera')));
      // AI 호출 중 — 로딩 표시 · 버튼 비활성
      expect(client.singleCalls, 1);
      expect(picker.cameraCalls, 1);
      expect(picker.galleryCalls, 0);
      expect(client.lastMime, 'image/jpeg');
      expect(client.lastBytes, [1, 2, 3, 4]);
      expect(client.lastSettings!.geminiApiKey, 'TEST_KEY');
      expect(find.byKey(const Key('search-ai-loading')), findsOneWidget);
      expect(find.text('AI가 각인을 읽는 중…'), findsOneWidget);
      expect(find.byKey(const Key('search-ai-result')), findsNothing);

      // AI 응답 도착
      client.gate!.complete();
      await _pumpUntil(tester, () => find.byKey(const Key('search-ai-result')).evaluate().isNotEmpty);
      await _settle(tester);
      expect(find.byKey(const Key('search-ai-loading')), findsNothing);
      expect(find.byKey(const Key('search-ai-error')), findsNothing);

      // 아래 입력칸 · 외형 조건 칩 자동 입력
      expect(tester.widget<TextField>(find.byKey(const Key('search-front-field'))).controller!.text, '75');
      expect(tester.widget<TextField>(find.byKey(const Key('search-back-field'))).controller!.text, '1171');
      expect(find.descendant(of: find.byKey(const Key('filter-shape')), matching: find.text('원형')), findsOneWidget);
      expect(find.descendant(of: find.byKey(const Key('filter-color')), matching: find.text('분홍')), findsOneWidget);
      expect(find.descendant(of: find.byKey(const Key('filter-form')), matching: find.text('정제')), findsOneWidget);

      // AI 결과 요약 배너
      expect(find.textContaining('AI 판독: 앞 75 · 뒤 1171 · 원형 · 분홍 · 정제'), findsOneWidget);
      expect(find.textContaining('판독 확신도 91%'), findsOneWidget);

      // 즉시 실행된 오프라인 DB 검색 결과 — 플라빅스
      await _scrollTo(tester, find.byKey(const Key('imprint-result-0')));
      expect(find.byKey(const Key('imprint-result-0')), findsOneWidget, reason: 'AI 자동 입력 후 즉시 _runImprintSearch 실행');
      final card = tester.widget<PillResultCard>(find.byKey(const Key('imprint-result-0')));
      expect(card.item.itemName, contains('플라빅스'));
      expect(card.item.printFront, '75');
      expect(card.item.printBack, '1171');
      expect(find.byType(ConfidenceBadge), findsOneWidget);
      _expectNoEmoji(tester, '낱알 AI 스캔 결과');
    });

    testWidgets('사진첩 선택 — 취소하면 아무 일 없음 · 선택하면 같은 자동 입력 동작 (카메라 미호출)', (tester) async {
      final client = _FakeAiClient()
        ..singleResult = const AiSinglePillResult(
          frontImprint: 'TYLENOL',
          backImprint: '500',
          shape: '장방형',
          color: '하양',
          form: '정제',
          line: '없음',
        );
      final picker = _FakePicker();
      await _pumpShell(tester, client: client, picker: picker);

      // 취소(null) → 오류도 결과도 없음
      await _tap(tester, find.byKey(const Key('search-ai-gallery')));
      expect(picker.galleryCalls, 1);
      expect(client.singleCalls, 0);
      expect(find.byKey(const Key('search-ai-error')), findsNothing);
      expect(find.byKey(const Key('search-ai-result')), findsNothing);

      // 사진첩에서 선택
      picker.galleryImage = ScanImage(bytes: Uint8List.fromList([7, 7]), mimeType: 'image/png', name: 'shot.png');
      await _tap(tester, find.byKey(const Key('search-ai-gallery')));
      await _pumpUntil(tester, () => find.byKey(const Key('search-ai-result')).evaluate().isNotEmpty);
      await _settle(tester);
      expect(picker.cameraCalls, 0, reason: '사진첩 버튼은 카메라를 호출하지 않는다');
      expect(client.lastMime, 'image/png');
      expect(tester.widget<TextField>(find.byKey(const Key('search-front-field'))).controller!.text, 'TYLENOL');
      expect(tester.widget<TextField>(find.byKey(const Key('search-back-field'))).controller!.text, '500');
      await _scrollTo(tester, find.byKey(const Key('imprint-result-0')));
      final card = tester.widget<PillResultCard>(find.byKey(const Key('imprint-result-0')));
      expect(card.item.itemName, contains('타이레놀'));
    });

    testWidgets('각인을 못 읽으면 안내 배너 · 자동 검색 없음 (외형만 반영)', (tester) async {
      final client = _FakeAiClient()
        ..singleResult = const AiSinglePillResult(shape: '원형', color: '하양', note: '사진이 흐립니다');
      final picker = _FakePicker()..cameraImage = ScanImage(bytes: Uint8List.fromList([5]));
      await _pumpShell(tester, client: client, picker: picker);

      await _tap(tester, find.byKey(const Key('search-ai-camera')));
      await _pumpUntil(tester, () => find.byKey(const Key('search-ai-error')).evaluate().isNotEmpty);
      await _settle(tester);
      expect(find.textContaining('사진에서 각인을 읽지 못했습니다'), findsOneWidget);
      expect(find.textContaining('사진이 흐립니다'), findsOneWidget);
      expect(find.byKey(const Key('search-ai-result')), findsNothing);
      expect(find.byKey(const Key('imprint-result-0')), findsNothing, reason: '각인을 못 읽으면 자동 검색하지 않는다');
      expect(tester.widget<TextField>(find.byKey(const Key('search-front-field'))).controller!.text, isEmpty);
      expect(find.descendant(of: find.byKey(const Key('filter-shape')), matching: find.text('원형')), findsOneWidget);
    });

    testWidgets('AI 오류 배너 + 설정 열기 · 오류가 나도 기존 수동 검색은 그대로 동작', (tester) async {
      final client = _FakeAiClient();
      final picker = _FakePicker()..cameraImage = ScanImage(bytes: Uint8List.fromList([1, 2]));
      await _pumpShell(tester, client: client, picker: picker);

      // 서버 오류 — 설정 열기 버튼 없음
      client.error = const AiVisionException('AI 서버 오류 (HTTP 500): 점검 중');
      await _tap(tester, find.byKey(const Key('search-ai-camera')));
      await _pumpUntil(tester, () => find.byKey(const Key('search-ai-error')).evaluate().isNotEmpty);
      await _settle(tester);
      expect(find.textContaining('HTTP 500'), findsOneWidget);
      expect(find.byKey(const Key('search-ai-error-settings')), findsNothing);

      // 수동 각인 검색은 100% 그대로 동작
      await tester.enterText(find.byKey(const Key('search-front-field')), '75');
      await _settle(tester, 200);
      await _tap(tester, find.byKey(const Key('search-submit')));
      await _scrollTo(tester, find.byKey(const Key('imprint-result-0')));
      expect(find.byKey(const Key('imprint-result-0')), findsOneWidget, reason: '기존 수동 검색 유지');

      // 설정 문제(401) — 설정 열기 버튼 표시
      client.error = const AiVisionException('AI 설정을 확인해 주세요 (HTTP 401): API key not valid', needsSettings: true);
      await _scrollTo(tester, find.byKey(const Key('search-ai-camera')), maxScrolls: 1);
      await tester.dragFrom(const Offset(200, 300), const Offset(0, 900));
      await _settle(tester, 200);
      await _tap(tester, find.byKey(const Key('search-ai-camera')));
      await _pumpUntil(tester, () => find.byKey(const Key('search-ai-error-settings')).evaluate().isNotEmpty);
      await _settle(tester);
      expect(find.textContaining('HTTP 401'), findsOneWidget);
      expect(find.byKey(const Key('search-ai-error-settings')), findsOneWidget);
      await _tap(tester, find.byKey(const Key('search-ai-error-settings')));
      expect(find.byKey(const Key('ai-settings-sheet')), findsOneWidget);
    });
  });

  // ───────────────────────────── 다중 스캔 AI 여러 알 스캔 ─────────────────────────────

  group('다중 스캔 — AI 여러 알 스캔 · 분석 중 스피너 · DB 대조 결과', () {
    testWidgets('분석 중 isAnalyzing 회색 스피너 회전 → 완료 시 결과 카드 · 고위험/주의 경고 · 낱알 총 개수 반영', (tester) async {
      final client = _FakeAiClient()
        ..gate = Completer<void>()
        ..multiResult = const AiMultiPillResult(
          pills: [
            AiPillGuess(frontImprint: '75', backImprint: '1171', shape: '원형', color: '분홍', form: '정제', line: '없음', confidence: 0.9),
            AiPillGuess(frontImprint: 'TYLENOL', backImprint: '500', shape: '장방형', color: '하양', form: '정제', line: '없음', confidence: 0.8),
          ],
          note: '2정 확인',
        );
      final picker = _FakePicker()
        ..cameraImage = ScanImage(bytes: Uint8List.fromList([1, 2, 3]), mimeType: 'image/jpeg');
      await _pumpShell(tester, client: client, picker: picker, tab: AppTab.multiScan);

      // v2.20: PHASE 2 준비 카드가 사라지고 앞면·뒷면 2슬롯 'AI 여러 알 스캔' 카드
      expect(find.textContaining('PHASE 2'), findsNothing);
      expect(find.textContaining('2단계에서 열립니다'), findsNothing);
      expect(find.byKey(const Key('multi-ai-scan-card')), findsOneWidget);
      expect(find.text('AI 여러 알 스캔'), findsOneWidget);
      expect(find.byKey(const Key('multi-ai-slot-front')), findsOneWidget);
      expect(find.byKey(const Key('multi-ai-slot-back')), findsOneWidget);
      expect(find.byKey(const Key('multi-ai-front-label')), findsOneWidget);
      expect(find.byKey(const Key('multi-ai-back-label')), findsOneWidget);
      expect(find.text('앞면 사진'), findsOneWidget);
      expect(find.text('뒷면 사진'), findsOneWidget);
      expect(find.byKey(const Key('multi-ai-front-camera')), findsOneWidget);
      expect(find.byKey(const Key('multi-ai-front-gallery')), findsOneWidget);
      expect(find.byKey(const Key('multi-ai-back-camera')), findsOneWidget);
      expect(find.byKey(const Key('multi-ai-back-gallery')), findsOneWidget);
      expect(find.byKey(const Key('multi-ai-run')), findsOneWidget);
      expect(find.byKey(const Key('multi-ai-settings')), findsNothing);
      expect(find.byKey(const Key('multi-ai-result-card')), findsNothing);
      expect(find.text('앞면 + 뒷면 2장으로 정확도 높여서 판독합니다'), findsNothing);
      expect(tester.widget<Text>(find.byKey(const Key('multi-pill-counter-text'))).data, '4정');
      expect(find.byKey(const Key('multi-pill-spinner')), findsNothing, reason: '분석 전에는 스피너 없음');
      expect(_multiRunEnabled(tester), isFalse, reason: '사진을 올리기 전에는 [AI 스캔] 비활성');

      // 앞면 사진을 고르면 — AI 호출 없이 슬롯에 담기고 1장만으로 [AI 스캔] 활성화
      await _tap(tester, find.byKey(const Key('multi-ai-front-camera')));
      expect(picker.cameraCalls, 1);
      expect(client.multiCalls, 0, reason: '사진 선택만으로는 AI를 호출하지 않는다');
      expect(find.byKey(const Key('multi-ai-front-image')), findsOneWidget);
      expect(_multiRunEnabled(tester), isTrue, reason: '1장만 올려도 [AI 스캔] 활성화');

      // [AI 스캔] → 1장만 있으므로 기존처럼 1장 판독 · 분석 중: 개수 오른쪽 isAnalyzing 회색 스피너가 실제로 회전
      await _tap(tester, find.byKey(const Key('multi-ai-run')));
      expect(client.multiCalls, 1);
      expect(client.lastBytes, Uint8List.fromList([1, 2, 3]));
      expect(client.lastBackBytes, isNull, reason: '1장만 있으면 기존 1장 판독(하위 호환)');
      expect(client.multiBackCalls, 0);
      expect(find.byKey(const Key('multi-pill-spinner')), findsOneWidget, reason: 'AI 사진 분석 중에는 스피너가 표시된다');
      expect(
        find.descendant(of: find.byKey(const Key('multi-pill-counter-card')), matching: find.byType(CircularProgressIndicator)),
        findsOneWidget,
      );
      expect(find.byKey(const Key('multi-ai-loading')), findsOneWidget);
      expect(find.text('AI가 여러 알을 읽는 중…'), findsOneWidget);

      // 완료 → 스피너 꺼짐 · 결과 카드 · 카운터 반영
      client.gate!.complete();
      await _pumpUntil(tester, () => find.byKey(const Key('multi-ai-result-card')).evaluate().isNotEmpty);
      await _settle(tester);
      expect(find.byKey(const Key('multi-pill-spinner')), findsNothing);
      expect(tester.widget<Text>(find.byKey(const Key('multi-pill-counter-text'))).data, '2정',
          reason: 'AI 인식 2정을 낱알 총 개수에 반영');
      expect(find.text('AI 판독 결과 · 2정'), findsOneWidget);
      expect(find.textContaining('2정 확인'), findsWidgets);

      // 고위험(danger) · 주의(warning) 경고 배너 — 위험도 순
      final resultCard = find.byKey(const Key('multi-ai-result-card'));
      final banners = tester.widgetList<RiskBanner>(find.descendant(of: resultCard, matching: find.byType(RiskBanner))).toList();
      expect(banners.map((b) => b.rule.severity).toList(), ['danger', 'warning']);
      expect(find.byKey(const Key('multi-ai-risk-bleeding_risk')), findsOneWidget);
      expect(find.byKey(const Key('multi-ai-risk-intoxication_sedation')), findsOneWidget);

      // DB 대조 결과 카드 — 플라빅스 · 타이레놀
      await _scrollTo(tester, find.byKey(const Key('multi-ai-result-1-0')));
      expect(find.byKey(const Key('multi-ai-guess-0')), findsOneWidget);
      final card0 = tester.widget<PillResultCard>(find.byKey(const Key('multi-ai-result-0-0')));
      expect(card0.item.itemName, contains('플라빅스'));
      final card1 = tester.widget<PillResultCard>(find.byKey(const Key('multi-ai-result-1-0')));
      expect(card1.item.itemName, contains('타이레놀'));
      _expectNoEmoji(tester, '다중 스캔 AI 결과');
    });

    testWidgets('AI가 알약을 못 찾으면(빈 배열) → 안내 배너 · 카운터 유지 · 스피너 꺼짐', (tester) async {
      final client = _FakeAiClient()..multiResult = const AiMultiPillResult(pills: [], note: '알약이 보이지 않음');
      final picker = _FakePicker()..galleryImage = ScanImage(bytes: Uint8List.fromList([1]));
      await _pumpShell(tester, client: client, picker: picker, tab: AppTab.multiScan);

      await _tap(tester, find.byKey(const Key('multi-ai-front-gallery')));
      expect(picker.galleryCalls, 1);
      expect(client.multiCalls, 0);
      await _tap(tester, find.byKey(const Key('multi-ai-run')));
      await _pumpUntil(tester, () => find.byKey(const Key('multi-ai-error')).evaluate().isNotEmpty);
      await _settle(tester);
      expect(client.multiCalls, 3, reason: 'v2.23: 알약 0정(저신뢰) → 자동 재판독 2회 추가(최대 3회 다수결)');
      expect(find.textContaining('사진에서 알약을 찾지 못했습니다'), findsOneWidget);
      expect(find.textContaining('알약이 보이지 않음'), findsOneWidget);
      expect(find.byKey(const Key('multi-ai-result-card')), findsNothing);
      expect(find.byKey(const Key('multi-pill-spinner')), findsNothing);
      expect(tester.widget<Text>(find.byKey(const Key('multi-pill-counter-text'))).data, '4정', reason: '카운터 유지');
      expect(find.textContaining('AI: 외부망 · Gemini API'), findsOneWidget);
    });

    testWidgets('다중 스캔 미설정 — [앞면 카메라] → 안내 배너 + [설정 열기] · AI/사진 미호출', (tester) async {
      final client = _FakeAiClient();
      final picker = _FakePicker()..cameraImage = ScanImage(bytes: Uint8List.fromList([1]));
      await _pumpShell(tester, client: client, picker: picker, initial: null, tab: AppTab.multiScan);

      await _tap(tester, find.byKey(const Key('multi-ai-front-camera')));
      expect(find.byKey(const Key('multi-ai-error')), findsOneWidget);
      expect(find.byKey(const Key('multi-ai-error-settings')), findsOneWidget);
      expect(client.multiCalls, 0);
      expect(picker.cameraCalls, 0);
      await _tap(tester, find.byKey(const Key('multi-ai-error-settings')));
      expect(find.byKey(const Key('ai-settings-sheet')), findsOneWidget);
    });
  });

  // ───────────────────────────── 처방전 AI 판독 ─────────────────────────────

  group('처방전 — 위쪽 가림 후 AI 약품명 판독 · 오프라인 DB 일괄 대조', () {
    testWidgets('카메라 찍기 → 위쪽 20% 가림 JPEG 전송 → 약품명 DB 일괄 대조 · 고위험/주의 경고 · 결과 카드 · 개인정보 안내', (tester) async {
      final client = _FakeAiClient()
        ..gate = Completer<void>()
        ..rxResult = const AiRxResult(
          drugNames: ['플라빅스정75밀리그램', '타이레놀정500밀리그램', '노바스크정5밀리그램', '존재하지않는약품정'],
          note: '4개 판독',
        );
      final original = _whitePng16();
      final picker = _FakePicker()..cameraImage = ScanImage(bytes: original, mimeType: 'image/jpeg', name: 'rx.jpg');
      await _pumpShell(tester, client: client, picker: picker, tab: AppTab.prescription);

      expect(find.byKey(const Key('rx-ai-scan-card')), findsOneWidget);
      expect(find.text('AI 처방전 판독'), findsOneWidget);
      expect(find.byKey(const Key('rx-ai-camera')), findsOneWidget);
      expect(find.byKey(const Key('rx-ai-gallery')), findsOneWidget);
      expect(find.byKey(const Key('rx-ai-settings')), findsNothing);
      expect(find.byKey(const Key('rx-privacy-notice')), findsOneWidget);
      expect(find.textContaining('개인정보·사진은 저장하지 않아요'), findsOneWidget);
      expect(find.text('20%'), findsOneWidget, reason: '기본 가림 비율 20%');

      await _tap(tester, find.byKey(const Key('rx-ai-camera')));
      await _pumpUntil(tester, () => find.byKey(const Key('rx-live-preview-image')).evaluate().isNotEmpty);
      await _settle(tester);
      expect(picker.cameraCalls, 1);
      expect(client.rxCalls, 0, reason: 'v2.22: 사진을 고른 직후에는 바로 AI를 호출하지 않는다');
      expect(find.byKey(const Key('rx-live-preview-image')), findsOneWidget);
      expect(find.byKey(const Key('rx-live-mask-overlay')), findsOneWidget);
      expect(find.byKey(const Key('rx-live-mask-boundary')), findsOneWidget);
      expect(find.text('개인정보 가림 영역 (AI 미전송)'), findsOneWidget);
      expect(find.byKey(const Key('rx-ai-loading')), findsNothing);

      await _tap(tester, find.byKey(const Key('rx-ai-run')));
      await _pumpUntil(tester, () => client.rxCalls == 1);
      await _settle(tester, 150);
      expect(find.byKey(const Key('rx-ai-loading')), findsOneWidget);
      expect(find.text('AI가 처방전 약품명을 읽는 중…'), findsOneWidget);
      // 가림 처리된 JPEG가 전송됐다 (원본과 다른 바이트 · mime image/jpeg)
      expect(client.lastMime, 'image/jpeg', reason: 'v2.29: 가림 처리 후 JPEG로 압축해 전송');
      expect(client.lastBytes, isNot(equals(original)), reason: '원본 그대로가 아니라 위쪽을 가린 이미지를 보낸다');
      expect(client.lastBytes!.length, greaterThan(8));

      client.gate!.complete();
      await _pumpUntil(tester, () => find.byKey(const Key('rx-ai-result-card')).evaluate().isNotEmpty);
      await _settle(tester);
      expect(find.byKey(const Key('rx-ai-loading')), findsNothing);

      // 결과 카드 — AI 판독 약품명 · DB 일괄 대조
      expect(find.text('약봉투 판독 · 4줄 · 일치 3 · 위쪽 20% 가림'), findsOneWidget, reason: '4줄 중 3줄이 DB에서 일치');
      expect(find.textContaining('플라빅스정75밀리그램, 타이레놀정500밀리그램, 노바스크정5밀리그램, 존재하지않는약품정'), findsOneWidget);
      expect(find.textContaining('위쪽 20% 가림'), findsWidgets);

      // 고위험(danger) · 주의(warning) 경고 배너 + 참고(info) 안내
      expect(find.byKey(const Key('rx-risk-bleeding_risk')), findsOneWidget);
      expect(find.byKey(const Key('rx-risk-intoxication_sedation')), findsOneWidget);
      expect(find.textContaining('참고:'), findsOneWidget);
      final banners = tester.widgetList<RiskBanner>(find.byType(RiskBanner)).toList();
      expect(banners.map((b) => b.rule.severity).toList(), ['danger', 'warning']);

      // 약품별 결과 카드
      await _scrollTo(tester, find.byKey(const Key('rx-nomatch-3')));
      final r0 = tester.widget<PillResultCard>(find.byKey(const Key('rx-result-0')));
      expect(r0.item.itemName, contains('플라빅스'));
      final r1 = tester.widget<PillResultCard>(find.byKey(const Key('rx-result-1')));
      expect(r1.item.itemName, contains('타이레놀정500'));
      final r2 = tester.widget<PillResultCard>(find.byKey(const Key('rx-result-2')));
      expect(r2.item.itemName, contains('노바스크정5'));
      expect(find.byKey(const Key('rx-nomatch-3')), findsOneWidget, reason: 'DB에 없는 약품명은 안내 카드로');

      // 개인정보 안내 — 이번 판독은 20% 가림 후 전송했음을 표시
      await _scrollTo(tester, find.byKey(const Key('rx-privacy-notice')));
      expect(find.textContaining('위쪽 20% 가림 전송'), findsOneWidget);
      _expectNoEmoji(tester, '처방전 AI 판독 결과');
    });

    testWidgets('가림 0% — 원본 그대로 전송 · 가림 처리 실패 시에는 전송하지 않고 안내', (tester) async {
      final client = _FakeAiClient()
        ..rxResult = const AiRxResult(drugNames: ['타이레놀정500밀리그램'], note: '');
      final rawJpeg = Uint8List.fromList([1, 2, 3, 4, 5, 6, 7, 8]);
      final picker = _FakePicker()..galleryImage = ScanImage(bytes: rawJpeg, mimeType: 'image/jpeg', name: 'rx.jpg');
      await _pumpShell(tester, client: client, picker: picker, tab: AppTab.prescription);

      // 슬라이더를 0%로 (가림 없음)
      final slider = tester.widget<Slider>(find.byKey(const Key('rx-mask-slider')));
      slider.onChanged!(0);
      await _settle(tester, 200);
      expect(find.text('0%'), findsOneWidget);
      expect(find.textContaining('가림 0% · 원본 전송'), findsOneWidget);

      await _tap(tester, find.byKey(const Key('rx-ai-gallery')));
      await _pumpUntil(tester, () => find.byKey(const Key('rx-live-preview-image')).evaluate().isNotEmpty);
      await _settle(tester);
      expect(find.byKey(const Key('rx-live-mask-overlay')), findsNothing, reason: '0%면 가림막을 그리지 않는다');
      await _tap(tester, find.byKey(const Key('rx-ai-run')));
      // v2.29 — 가림 0% 전송은 1회 확인 다이얼로그를 거친다
      await _settle(tester, 200);
      expect(find.byKey(const Key('rx-mask-zero-confirm-dialog')), findsOneWidget);
      await _tap(tester, find.byKey(const Key('rx-mask-zero-confirm')));
      await _pumpUntil(tester, () => find.byKey(const Key('rx-ai-result-card')).evaluate().isNotEmpty);
      await _settle(tester);
      expect(client.lastMime, 'image/jpeg', reason: '0%면 가림 처리 없이 원본 형식 그대로');
      expect(client.lastBytes, equals(rawJpeg));
      expect(find.textContaining('약봉투 판독 · 1줄 · 일치 1'), findsOneWidget);

      // 가림 20% + 유효하지 않은 이미지 → 가림 처리 실패 → 전송하지 않고 안내 배너
      final badPicker = _FakePicker()..cameraImage = ScanImage(bytes: Uint8List.fromList([9, 9, 9]), mimeType: 'image/jpeg');
      final client2 = _FakeAiClient();
      await _pumpShell(tester, client: client2, picker: badPicker, tab: AppTab.prescription);
      await _tap(tester, find.byKey(const Key('rx-ai-camera')));
      await _pumpUntil(tester, () => find.byKey(const Key('rx-live-preview-image')).evaluate().isNotEmpty);
      await _settle(tester);
      await _tap(tester, find.byKey(const Key('rx-ai-run')));
      await _pumpUntil(tester, () => find.byKey(const Key('rx-ai-error')).evaluate().isNotEmpty);
      await _settle(tester);
      expect(find.textContaining('처방전 위쪽 가림 처리에 실패해 사진을 전송하지 않았습니다'), findsOneWidget);
      expect(client2.rxCalls, 0, reason: '가림에 실패하면 개인정보 보호를 위해 전송하지 않는다');
    });

    testWidgets('처방전 AI 오류 · 미설정 → 친절한 안내 배너 (+설정 열기)', (tester) async {
      final client = _FakeAiClient();
      final picker = _FakePicker()..cameraImage = ScanImage(bytes: _whitePng16(), mimeType: 'image/jpeg');
      await _pumpShell(tester, client: client, picker: picker, tab: AppTab.prescription);

      client.error = const AiVisionException('AI 서버 응답이 없습니다(시간 초과). 네트워크와 서버 상태를 확인해 주세요.');
      await _tap(tester, find.byKey(const Key('rx-ai-camera')));
      await _pumpUntil(tester, () => find.byKey(const Key('rx-live-preview-image')).evaluate().isNotEmpty);
      await _settle(tester);
      await _tap(tester, find.byKey(const Key('rx-ai-run')));
      await _pumpUntil(tester, () => find.byKey(const Key('rx-ai-error')).evaluate().isNotEmpty);
      await _settle(tester);
      expect(find.textContaining('시간 초과'), findsOneWidget);
      expect(find.byKey(const Key('rx-ai-result-card')), findsNothing);

      // 미설정 상태에서 [사진첩]
      final client2 = _FakeAiClient();
      final picker2 = _FakePicker()..galleryImage = ScanImage(bytes: _whitePng16());
      await _pumpShell(tester, client: client2, picker: picker2, initial: null, tab: AppTab.prescription);
      await _tap(tester, find.byKey(const Key('rx-ai-gallery')));
      expect(find.byKey(const Key('rx-ai-error')), findsOneWidget);
      expect(find.byKey(const Key('rx-ai-error-settings')), findsOneWidget);
      expect(client2.rxCalls, 0);
      expect(picker2.galleryCalls, 0);
      await _tap(tester, find.byKey(const Key('rx-ai-error-settings')));
      expect(find.byKey(const Key('ai-settings-sheet')), findsOneWidget);
    });
  });

  // ───────────────────────────── v2.11 사진 미리보기 썸네일 ─────────────────────────────

  group('v2.11 사진 미리보기 썸네일 (ai-scan-preview-image) · 처방전 접이식 도움말', () {
    Uint8List previewBytesOf(WidgetTester tester) {
      final img = tester.widget<Image>(find.byKey(const Key('ai-scan-preview-image')));
      final provider = img.image as MemoryImage;
      return provider.bytes;
    }

    testWidgets('낱알 1정 — 분석 중 + 완료 후 미리보기 표시 · 새 사진 선택 시 갱신 · [초기화] 시 제거', (tester) async {
      final imgA = _whitePng16();
      final imgB = await tester.runAsync(() => maskTopPortion(imgA, 0.5));
      expect(imgB, isNotNull);
      final client = _FakeAiClient()
        ..gate = Completer<void>()
        ..singleResult = const AiSinglePillResult(
          frontImprint: '75',
          backImprint: '1171',
          shape: '원형',
          color: '분홍',
          form: '정제',
          line: '없음',
        );
      final picker = _FakePicker()..cameraImage = ScanImage(bytes: imgA, mimeType: 'image/png', name: 'pill.png');
      await _pumpShell(tester, client: client, picker: picker);
      expect(find.byKey(const Key('ai-scan-preview-image')), findsNothing, reason: '사진을 고르기 전에는 미리보기가 없다');

      await _tap(tester, find.byKey(const Key('search-ai-camera')));
      // 분석 중 — 카드 안에 둥근 썸네일 미리보기 (전송한 사진 바이트 그대로)
      expect(find.byKey(const Key('search-ai-loading')), findsOneWidget);
      expect(
        find.descendant(of: find.byKey(const Key('search-ai-scan-card')), matching: find.byKey(const Key('ai-scan-preview-image'))),
        findsOneWidget,
        reason: '미리보기는 AI 스캔 카드 내부에 표시된다',
      );
      expect(previewBytesOf(tester), imgA);
      expect(find.byKey(const Key('search-ai-preview')), findsOneWidget);
      expect(find.text('AI로 전송한 사진'), findsOneWidget);
      final img = tester.widget<Image>(find.byKey(const Key('ai-scan-preview-image')));
      expect(img.fit, BoxFit.cover, reason: '썸네일은 BoxFit.cover로 채운다');

      client.gate!.complete();
      await _pumpUntil(tester, () => find.byKey(const Key('search-ai-result')).evaluate().isNotEmpty);
      await _settle(tester);
      // 분석 완료 후에도 미리보기 유지
      expect(find.byKey(const Key('search-ai-result')), findsOneWidget);
      expect(find.byKey(const Key('ai-scan-preview-image')), findsOneWidget);
      expect(previewBytesOf(tester), imgA);
      expect(tester.takeException(), isNull);

      // 새 사진 선택 — 새 바이트로 갱신 · 이전 결과 배너는 감춤
      client.gate = Completer<void>();
      picker.cameraImage = ScanImage(bytes: imgB!, mimeType: 'image/png', name: 'pill2.png');
      await _tap(tester, find.byKey(const Key('search-ai-camera')));
      expect(previewBytesOf(tester), imgB, reason: '새 사진을 고르면 미리보기가 새 이미지로 바뀐다');
      expect(find.byKey(const Key('search-ai-result')), findsNothing);
      client.gate!.complete();
      await _pumpUntil(tester, () => find.byKey(const Key('search-ai-result')).evaluate().isNotEmpty);
      await _settle(tester);
      expect(previewBytesOf(tester), imgB);

      // [초기화] → 미리보기 · AI 결과 · 오류 상태를 깔끔히 초기화
      await _tap(tester, find.byKey(const Key('search-reset')));
      expect(find.byKey(const Key('ai-scan-preview-image')), findsNothing, reason: '[초기화]를 누르면 미리보기도 사라진다');
      expect(find.byKey(const Key('search-ai-preview')), findsNothing);
      expect(find.byKey(const Key('search-ai-result')), findsNothing);
      expect(find.byKey(const Key('search-ai-error')), findsNothing);
      expect(tester.widget<TextField>(find.byKey(const Key('search-front-field'))).controller!.text, isEmpty);

      // 초기화 후 새 사진을 다시 고르면 미리보기가 다시 나타난다
      client.gate = null;
      picker.galleryImage = ScanImage(bytes: imgB, mimeType: 'image/png', name: 'pill3.png');
      await _tap(tester, find.byKey(const Key('search-ai-gallery')));
      await _pumpUntil(tester, () => find.byKey(const Key('ai-scan-preview-image')).evaluate().isNotEmpty);
      expect(previewBytesOf(tester), imgB);
    });

    testWidgets('다중 스캔(2슬롯 카드) — 앞면 사진 선택 → 미리보기 · 새 사진 선택 시 갱신', (tester) async {
      final imgA = _whitePng16();
      final client = _FakeAiClient()
        ..gate = Completer<void>()
        ..multiResult = const AiMultiPillResult(pills: [
          AiPillGuess(frontImprint: '75', backImprint: '1171', shape: '원형', color: '분홍', form: '정제', line: '없음'),
        ]);
      final picker = _FakePicker()..cameraImage = ScanImage(bytes: imgA, mimeType: 'image/png');
      await _pumpShell(tester, client: client, picker: picker, tab: AppTab.multiScan);
      expect(find.byKey(const Key('multi-ai-front-image')), findsNothing);
      expect(find.byKey(const Key('multi-ai-back-image')), findsNothing);

      await _tap(tester, find.byKey(const Key('multi-ai-front-camera')));
      expect(find.byKey(const Key('multi-ai-loading')), findsNothing, reason: '사진 선택 직후에는 아직 판독 전');
      expect(
        find.descendant(of: find.byKey(const Key('multi-ai-scan-card')), matching: find.byKey(const Key('multi-ai-front-image'))),
        findsOneWidget,
      );
      expect(_imageBytesOf(tester, 'multi-ai-front-image'), imgA);

      await _tap(tester, find.byKey(const Key('multi-ai-run')));
      expect(find.byKey(const Key('multi-ai-loading')), findsOneWidget);
      expect(_imageBytesOf(tester, 'multi-ai-front-image'), imgA);

      client.gate!.complete();
      await _pumpUntil(tester, () => find.byKey(const Key('multi-ai-result-card')).evaluate().isNotEmpty);
      await _settle(tester);
      expect(find.byKey(const Key('multi-ai-front-image')), findsOneWidget);
      expect(_imageBytesOf(tester, 'multi-ai-front-image'), imgA);
      expect(tester.takeException(), isNull);

      final imgB = await tester.runAsync(() => maskTopPortion(imgA, 0.5));
      client.gate = Completer<void>();
      picker.galleryImage = ScanImage(bytes: imgB!, mimeType: 'image/png');
      await _tap(tester, find.byKey(const Key('multi-ai-front-gallery')));
      expect(_imageBytesOf(tester, 'multi-ai-front-image'), imgB);
      await _tap(tester, find.byKey(const Key('multi-ai-run')));
      client.gate!.complete();
      await _pumpUntil(tester, () => find.byKey(const Key('multi-ai-result-card')).evaluate().isNotEmpty);
      await _settle(tester);
      expect(_imageBytesOf(tester, 'multi-ai-front-image'), imgB);
    });

    testWidgets('처방전 — maskTopPortion 이 적용된 실제 전송 이미지가 미리보기로 표시 · 새 사진 선택 시 갱신', (tester) async {
      final original = _whitePng16();
      final client = _FakeAiClient()
        ..gate = Completer<void>()
        ..rxResult = const AiRxResult(drugNames: ['타이레놀정500밀리그램'], note: '1개 판독');
      final picker = _FakePicker()..cameraImage = ScanImage(bytes: original, mimeType: 'image/jpeg', name: 'rx.jpg');
      await _pumpShell(tester, client: client, picker: picker, tab: AppTab.prescription);
      expect(find.byKey(const Key('ai-scan-preview-image')), findsNothing);

      await _tap(tester, find.byKey(const Key('rx-ai-camera')));
      await _pumpUntil(tester, () => find.byKey(const Key('rx-live-preview-image')).evaluate().isNotEmpty);
      await _settle(tester);
      expect(client.rxCalls, 0, reason: 'v2.22: 사진 선택만으로는 AI를 호출하지 않는다');
      expect(_imageBytesOf(tester, 'rx-live-preview-image'), original);
      expect(find.byKey(const Key('rx-ai-run')), findsOneWidget);
      await _tap(tester, find.byKey(const Key('rx-ai-run')));
      await _pumpUntil(tester, () => client.rxCalls == 1);
      await _settle(tester, 150);
      // 분석 중 — 미리보기는 원본이 아니라 가림 처리 후 실제 전송한 PNG 와 같은 바이트
      expect(find.byKey(const Key('rx-ai-loading')), findsOneWidget);
      expect(
        find.descendant(of: find.byKey(const Key('rx-ai-scan-card')), matching: find.byKey(const Key('ai-scan-preview-image'))),
        findsOneWidget,
      );
      expect(client.lastMime, 'image/jpeg');
      final sent = client.lastBytes!;
      expect(previewBytesOf(tester), sent, reason: '미리보기 = 가림 처리 후 실제 전송한 이미지');
      expect(previewBytesOf(tester), isNot(equals(original)));
      expect(find.text('전송 사진 · 위쪽 20% 가림'), findsOneWidget);

      // 미리보기 바이트의 위쪽 20%는 검게, 아래쪽은 원본(흰색) 그대로인지 픽셀로 확인
      final previewSnapshot = previewBytesOf(tester);
      await tester.runAsync(() async {
        final codec = await ui.instantiateImageCodec(previewSnapshot);
        final frame = await codec.getNextFrame();
        final im = frame.image;
        try {
          final data = await im.toByteData(format: ui.ImageByteFormat.rawRgba);
          final b = data!.buffer.asUint8List();
          int rgbAt(int x, int y) {
            final i = (y * im.width + x) * 4;
            return (b[i] << 16) | (b[i + 1] << 8) | b[i + 2];
          }
          expect(_nearRgb(rgbAt(8, 0), 0x000000), isTrue, reason: '미리보기 맨 위는 검게 가림');
          expect(_nearRgb(rgbAt(8, 2), 0x000000), isTrue, reason: '위쪽 20%(16*0.2≈3px)까지 가림');
          expect(_nearRgb(rgbAt(8, 12), 0xFFFFFF), isTrue, reason: '가림 아래쪽은 원본 유지');
        } finally {
          im.dispose();
          codec.dispose();
        }
      });

      client.gate!.complete();
      await _pumpUntil(tester, () => find.byKey(const Key('rx-ai-result-card')).evaluate().isNotEmpty);
      await _settle(tester);
      expect(find.byKey(const Key('rx-ai-result-card')), findsOneWidget);
      expect(find.byKey(const Key('ai-scan-preview-image')), findsOneWidget);
      expect(previewBytesOf(tester), sent, reason: '완료 후에도 전송한 가림 이미지 미리보기 유지');
      expect(find.textContaining('약봉투 판독 · 1줄 · 일치 1'), findsOneWidget);
      expect(find.textContaining('위쪽 20% 가림'), findsWidgets);
      expect(tester.takeException(), isNull);

      // 새 사진(사진첩) 선택 → 미리보기 갱신 (새 사진도 가림 처리된 이미지)
      final second = await tester.runAsync(() => maskTopPortion(original, 0.5));
      client.gate = Completer<void>();
      picker.galleryImage = ScanImage(bytes: second!, mimeType: 'image/png', name: 'rx2.png');
      await _tap(tester, find.byKey(const Key('rx-ai-gallery')));
      await _pumpUntil(tester, () => find.byKey(const Key('rx-live-preview-image')).evaluate().isNotEmpty);
      await _settle(tester);
      expect(find.byKey(const Key('rx-ai-result-card')), findsNothing, reason: '새 사진을 고르면 이전 결과는 감춘다');
      expect(_imageBytesOf(tester, 'rx-live-preview-image'), second);
      await _tap(tester, find.byKey(const Key('rx-ai-run')));
      await _pumpUntil(tester, () => client.rxCalls == 2);
      await _settle(tester, 150);
      expect(previewBytesOf(tester), client.lastBytes);
      expect(previewBytesOf(tester), isNot(equals(sent)));
      client.gate!.complete();
      await _pumpUntil(tester, () => find.byKey(const Key('rx-ai-result-card')).evaluate().isNotEmpty);
      await _settle(tester);
      expect(previewBytesOf(tester), client.lastBytes);

      // 가림 0%로 새 사진 → 가리지 않은 원본이 그대로 미리보기로
      await _scrollTo(tester, find.byKey(const Key('rx-mask-slider')));
      final slider = tester.widget<Slider>(find.byType(Slider));
      slider.onChanged!(0);
      await _settle(tester, 200);
      final third = await tester.runAsync(() => maskTopPortion(original, 0.5));
      client.gate = Completer<void>();
      picker.galleryImage = ScanImage(bytes: third!, mimeType: 'image/png', name: 'rx3.png');
      await _tap(tester, find.byKey(const Key('rx-ai-gallery')));
      await _pumpUntil(tester, () => find.byKey(const Key('rx-live-preview-image')).evaluate().isNotEmpty);
      await _settle(tester);
      await _tap(tester, find.byKey(const Key('rx-ai-run')));
      // v2.29 — 가림 0% 전송은 1회 확인 다이얼로그를 거친다
      await _settle(tester, 200);
      expect(find.byKey(const Key('rx-mask-zero-confirm-dialog')), findsOneWidget);
      await _tap(tester, find.byKey(const Key('rx-mask-zero-confirm')));
      await _pumpUntil(tester, () => client.rxCalls == 3);
      await _settle(tester, 150);
      expect(previewBytesOf(tester), client.lastBytes);
      expect(previewBytesOf(tester), third, reason: '가림 0%면 원본 바이트 그대로 전송·미리보기');
      expect(find.text('전송 사진 · 가림 없음'), findsOneWidget);
      client.gate!.complete();
      await _pumpUntil(tester, () => find.byKey(const Key('rx-ai-result-card')).evaluate().isNotEmpty);
      await _settle(tester);
    });

    testWidgets('처방전 v2.11 UI — 웹앱 안내 삭제 · 도움말 기본 접힘 · (?) 토글 펼침/접힘 · 상단 가림 슬라이더·privacy notice 유지', (tester) async {
      final client = _FakeAiClient();
      final picker = _FakePicker();
      await _pumpShell(tester, client: client, picker: picker, tab: AppTab.prescription);

      // 웹앱 안내 카드/문구 완전 삭제
      expect(find.textContaining('웹앱'), findsNothing);
      expect(find.textContaining('streamlit'), findsNothing);
      expect(find.textContaining('웹앱 주소'), findsNothing);

      // 상단 가림 비율 슬라이더 · 개인정보 안내 · AI 카드는 항상 표시
      expect(find.byKey(const Key('rx-mask-card')), findsOneWidget);
      expect(find.text('상단 가림 비율'), findsOneWidget);
      expect(find.byKey(const Key('rx-mask-percent')), findsOneWidget);
      expect(find.byType(Slider), findsOneWidget);
      expect(find.byKey(const Key('rx-privacy-notice')), findsOneWidget);
      expect(find.byKey(const Key('rx-ai-scan-card')), findsOneWidget);
      expect(find.byKey(const Key('rx-ai-run')), findsNothing, reason: 'v2.22: 사진을 고르기 전에는 전송 버튼이 없다');

      // 도움말 토글 — 기본 접힘 (_showHelp = false)
      final toggle = find.byKey(const Key('rx-help-toggle'));
      expect(toggle, findsOneWidget);
      expect(find.descendant(of: toggle, matching: find.byIcon(Icons.help_outline_rounded)), findsOneWidget);
      expect(find.text('동작 방식 · 개인정보 가림 안내'), findsOneWidget);
      expect(find.text('이렇게 동작해요'), findsNothing, reason: '기본 접힘 — 펼치기 전에는 도움말 내용이 없다');
      expect(find.text('개인정보 가림 안내'), findsNothing);

      // 탭 → 부드럽게 펼침
      await _tap(tester, toggle);
      await _settle(tester, 500);
      expect(find.text('이렇게 동작해요'), findsOneWidget);
      expect(find.text('개인정보 가림 안내'), findsOneWidget);
      expect(find.textContaining('처방전 · 약봉투 촬영'), findsOneWidget);
      expect(find.text('상단 가림 비율 조절'), findsOneWidget);
      expect(find.textContaining('환자 성명  홍○○'), findsNothing, reason: 'v2.22: 도움말의 가림 미리보기 모형은 실시간 가림막과 중복되어 정리');
      expect(tester.takeException(), isNull);

      // 다시 탭 → 접힘
      await tester.ensureVisible(toggle);
      await tester.pump(const Duration(milliseconds: 120));
      await tester.tap(toggle);
      await _settle(tester, 500);
      expect(find.text('이렇게 동작해요'), findsNothing);
      expect(find.text('개인정보 가림 안내'), findsNothing);
      expect(find.byKey(const Key('rx-mask-card')), findsOneWidget, reason: '접어도 가림 슬라이더는 그대로');
      expect(tester.takeException(), isNull);
      _expectNoEmoji(tester, '처방전 도움말 토글');
    });

    testWidgets('320×568 다크 — 미리보기 썸네일 · 처방전 도움말 펼침 오버플로 없음', (tester) async {
      final img = _whitePng16();
      final client = _FakeAiClient()..singleResult = const AiSinglePillResult();
      final picker = _FakePicker()
        ..cameraImage = ScanImage(bytes: img, mimeType: 'image/png')
        ..galleryImage = ScanImage(bytes: img, mimeType: 'image/png');
      await _pumpShell(tester, client: client, picker: picker, size: const Size(320, 568), dark: true);

      await _tap(tester, find.byKey(const Key('search-ai-camera')));
      await _pumpUntil(tester, () => find.byKey(const Key('ai-scan-preview-image')).evaluate().isNotEmpty);
      await _settle(tester);
      expect(find.byKey(const Key('ai-scan-preview-image')), findsOneWidget);
      expect(tester.takeException(), isNull, reason: '320×568 낱알 1정 미리보기 오버플로 없음');

      await _tap(tester, find.byKey(const Key('tab-multi')));
      await _tap(tester, find.byKey(const Key('multi-ai-front-camera')));
      await _pumpUntil(tester, () => find.byKey(const Key('multi-ai-front-image')).evaluate().isNotEmpty);
      await _settle(tester);
      expect(find.byKey(const Key('multi-ai-front-image')), findsOneWidget);
      expect(tester.takeException(), isNull, reason: '320×568 다중 스캔 미리보기 오버플로 없음');

      await _tap(tester, find.byKey(const Key('tab-rx')));
      await _tap(tester, find.byKey(const Key('rx-ai-gallery')));
      await _pumpUntil(tester, () => find.byKey(const Key('rx-live-preview-image')).evaluate().isNotEmpty);
      await _settle(tester);
      expect(find.byKey(const Key('rx-live-preview-image')), findsOneWidget);
      expect(find.byKey(const Key('rx-ai-run')), findsOneWidget);
      expect(tester.takeException(), isNull, reason: '320×568 처방전 실시간 가림 미리보기 오버플로 없음');
      await _tap(tester, find.byKey(const Key('rx-help-toggle')));
      await _settle(tester, 500);
      expect(tester.takeException(), isNull, reason: '320×568 처방전 도움말 펼침 오버플로 없음');
      _expectNoEmoji(tester, '320 다크 미리보기 · 처방전 도움말');
    });
  });

  // ───────────────────────────── v2.12 처방전 히어로 제거 · 중계 서버 502/503 대응 ─────────────────────────────

  group('v2.12 처방전 탭 히어로 박스 제거', () {
    testWidgets('큰 파란 히어로 박스 삭제 — ScreenHeader 바로 아래 AI 처방전 판독 카드부터 시작', (tester) async {
      final client = _FakeAiClient();
      final picker = _FakePicker();
      await _pumpShell(tester, client: client, picker: picker, tab: AppTab.prescription);

      // 히어로 박스 문구·배지·아이콘 완전 삭제
      expect(find.text('처방전 · 약봉투 AI 판독'), findsNothing, reason: 'v2.12: 큰 파란 히어로 박스 텍스트 제거');
      expect(find.text('약품명을 읽어 오프라인 DB 25,551건과 일괄 대조합니다'), findsNothing, reason: 'v2.12: 히어로 박스 부제 제거');
      expect(find.text('AI 스캔'), findsNothing, reason: 'v2.12: 히어로 박스의 AI 스캔 배지 제거');
      expect(find.byIcon(Icons.receipt_long_rounded), findsOneWidget, reason: 'v2.26: 히어로 박스는 제거되고 아이콘은 촬영 가이드(처방전)에만 남는다');

      // ScreenHeader 바로 아래에 AI 처방전 판독 카드 (중간에 히어로 박스 없음)
      final header = find.byType(ScreenHeader);
      final card = find.byKey(const Key('rx-ai-scan-card'));
      expect(header, findsOneWidget);
      expect(card, findsOneWidget);
      final headerRect = tester.getRect(header);
      final cardRect = tester.getRect(card);
      expect(cardRect.top - headerRect.bottom, lessThan(40), reason: 'ScreenHeader 아래 패딩(10px) 만큼만 떨어지고 바로 AI 카드');
      expect(cardRect.top - headerRect.bottom, greaterThanOrEqualTo(0));

      // AI 카드 본문·가림 슬라이더·도움말 토글은 그대로
      expect(find.text('AI 처방전 판독'), findsOneWidget);
      expect(find.byKey(const Key('rx-ai-camera')), findsOneWidget);
      expect(find.byKey(const Key('rx-ai-gallery')), findsOneWidget);
      expect(find.byKey(const Key('rx-mask-card')), findsOneWidget);
      expect(find.byKey(const Key('rx-help-toggle')), findsOneWidget);
      expect(tester.takeException(), isNull);
      _expectNoEmoji(tester, 'v2.12 처방전 탭');
    });
  });

  group('v2.12 — Render 중계 서버 502/503/504 · HTML 응답 자동 1회 재시도 + 친절 안내', () {
    test('기본 재시도 대기 3초 · 타임아웃 45s/30s · 게이트웨이 상태/HTML 판별 · 안내 문구', () {
      expect(HttpAiVisionClient().gatewayRetryDelay, const Duration(seconds: 3));
      // v2.29 — 60+3+60=123초 대기 완화 (1차 45초 · 재시도 30초)
      expect(HttpAiVisionClient().timeout, const Duration(seconds: 45));
      expect(HttpAiVisionClient().retryTimeout, const Duration(seconds: 30));
      expect(isGatewayErrorStatus(502), isTrue);
      expect(isGatewayErrorStatus(503), isTrue);
      expect(isGatewayErrorStatus(504), isTrue);
      expect(isGatewayErrorStatus(500), isFalse);
      expect(isGatewayErrorStatus(200), isFalse);
      expect(looksLikeHtmlResponse('<!DOCTYPE html><html><body>Bad Gateway</body></html>'), isTrue);
      expect(looksLikeHtmlResponse('  \n<!doctype html>'), isTrue);
      expect(looksLikeHtmlResponse('<html lang="ko">'), isTrue);
      expect(looksLikeHtmlResponse('{"error":{"message":"x"}}'), isFalse);
      expect(
        relayUnavailableMessage(502),
        '중계 서버가 깨어나는 중이거나 일시 응답 지연입니다(HTTP 502/503). 10초 뒤 다시 시도해 주세요.',
      );
      expect(
        relayUnavailableMessage(503),
        '중계 서버가 깨어나는 중이거나 일시 응답 지연입니다(HTTP 502/503). 10초 뒤 다시 시도해 주세요.',
      );
      expect(relayUnavailableMessage(504), contains('(HTTP 504)'));
      expect(aiGatewayErrorMessage(502), contains('HTTP 502'));
    });

    const local = AiSettings(
      provider: AiProvider.localOpenAi,
      localUrl: 'http://10.0.0.5:8000/pills/vl',
      localModel: 'test-model',
    );

    test('로컬/중계 모드 — 첫 502 뒤 gatewayRetryDelay(기본 3초) 대기 후 자동 1회 재시도 → 성공하면 결과 반환', () async {
      final okBody = jsonEncode({
        'choices': [
          {
            'message': {'role': 'assistant', 'content': '{"drug_names":["타이레놀정500밀리그램"]}'},
          },
        ],
      });
      var calls = 0;
      final urls = <Uri>[];
      final client = HttpAiVisionClient(
        gatewayRetryDelay: const Duration(milliseconds: 20),
        httpSender: (uri, body, headers) async {
          calls++;
          urls.add(uri);
          if (calls == 1) {
            return const AiHttpReply(502, '<!DOCTYPE html><html><body>Bad Gateway</body></html>');
          }
          return AiHttpReply(200, okBody);
        },
      );
      final sw = Stopwatch()..start();
      final res = await client.analyzePrescription(local, Uint8List.fromList([1, 2, 3]));
      sw.stop();
      expect(calls, 2, reason: '502 첫 응답 → 자동 재시도 1회');
      expect(urls.first.toString(), 'http://10.0.0.5:8000/pills/vl', reason: '설정한 중계 서버 주소로 요청');
      expect(res.drugNames, ['타이레놀정500밀리그램']);
      expect(sw.elapsedMilliseconds, greaterThanOrEqualTo(18), reason: '재시도 전에 gatewayRetryDelay 만큼 대기');
    });

    test('로컬/중계 모드 — 502 두 번이면 재시도 1회 뒤 친절 메시지 · 원시 HTML 미노출', () async {
      const html = '<!DOCTYPE html><html><head><title>Render</title></head><body>Application failed to respond</body></html>';
      var calls = 0;
      final client = HttpAiVisionClient(
        gatewayRetryDelay: Duration.zero,
        httpSender: (uri, body, headers) async {
          calls++;
          return const AiHttpReply(502, html);
        },
      );
      Object? caught;
      try {
        await client.analyzePrescription(local, Uint8List.fromList([1]));
      } catch (e) {
        caught = e;
      }
      expect(caught, isA<AiVisionException>());
      final msg = (caught! as AiVisionException).message;
      expect(msg, '중계 서버가 깨어나는 중이거나 일시 응답 지연입니다(HTTP 502/503). 10초 뒤 다시 시도해 주세요.');
      expect(msg, isNot(contains('<')));
      expect(msg, isNot(contains('DOCTYPE')));
      expect(calls, 2, reason: '자동 재시도는 딱 1회');
    });

    test('로컬/중계 모드 — 503 HTML 두 번 → 같은 친절 메시지 · 재시도 1회', () async {
      const html = '<!doctype html><html><body>Service Unavailable</body></html>';
      var calls = 0;
      final client = HttpAiVisionClient(
        gatewayRetryDelay: Duration.zero,
        httpSender: (uri, body, headers) async {
          calls++;
          return const AiHttpReply(503, html);
        },
      );
      await expectLater(
        () => client.analyzeSinglePill(local, Uint8List.fromList([1])),
        throwsA(isA<AiVisionException>().having(
          (e) => e.message,
          'message',
          '중계 서버가 깨어나는 중이거나 일시 응답 지연입니다(HTTP 502/503). 10초 뒤 다시 시도해 주세요.',
        )),
      );
      expect(calls, 2);
    });

    test('로컬/중계 모드 — 504 HTML 은 자동 재시도 없이 깔끔한 504 안내', () async {
      var calls = 0;
      final client = HttpAiVisionClient(
        gatewayRetryDelay: Duration.zero,
        httpSender: (uri, body, headers) async {
          calls++;
          return const AiHttpReply(504, '<!DOCTYPE html><html><body>Gateway Timeout</body></html>');
        },
      );
      await expectLater(
        () => client.analyzePrescription(local, Uint8List.fromList([1])),
        throwsA(isA<AiVisionException>().having(
          (e) => e.message,
          'message',
          '중계 서버가 깨어나는 중이거나 일시 응답 지연입니다(HTTP 504). 10초 뒤 다시 시도해 주세요.',
        )),
      );
      expect(calls, 1, reason: '504는 자동 재시도 대상(첫 502/503)이 아니다');
    });

    test('로컬/중계 모드 — 200 이어도 <!DOCTYPE html> 본문이면 원시 HTML 대신 친절 메시지', () async {
      const html = '\n<!DOCTYPE html>\n<html><body>Render proxy page</body></html>';
      var calls = 0;
      final client = HttpAiVisionClient(
        gatewayRetryDelay: Duration.zero,
        httpSender: (uri, body, headers) async {
          calls++;
          return const AiHttpReply(200, html);
        },
      );
      Object? caught;
      try {
        await client.analyzePrescription(local, Uint8List.fromList([1]));
      } catch (e) {
        caught = e;
      }
      expect(caught, isA<AiVisionException>());
      final msg = (caught! as AiVisionException).message;
      expect(msg, startsWith('중계 서버가 깨어나는 중이거나 일시 응답 지연입니다'));
      expect(msg, isNot(contains('<')));
      expect(msg, isNot(contains('DOCTYPE')));
      expect(calls, 2, reason: 'v2.29: HTML 안내 페이지도 자동 재시도 1회 대상');
    });

    test('Gemini 모드 — 502 HTML 이면 재시도 없이 깔끔한 안내(원시 HTML 미노출)', () async {
      var calls = 0;
      final client = HttpAiVisionClient(
        gatewayRetryDelay: Duration.zero,
        httpSender: (uri, body, headers) async {
          calls++;
          return const AiHttpReply(502, '<!DOCTYPE html><html><body>Bad Gateway</body></html>');
        },
      );
      await expectLater(
        () => client.analyzeSinglePill(
          const AiSettings(geminiApiKey: 'TEST_KEY'),
          Uint8List.fromList([1]),
        ),
        throwsA(isA<AiVisionException>().having(
          (e) => e.message,
          'message',
          'AI 서버가 일시적으로 응답하지 않습니다(HTTP 502). 잠시 후 다시 시도해 주세요.',
        )),
      );
      expect(calls, 1, reason: 'Gemini 모드는 중계 서버 자동 재시도 대상이 아니다');
    });
  });

  group('v2.13 — 앱 실행 자동 서버 워밍업 · 사진 전송 최적화', () {
    const local = AiSettings(
      provider: AiProvider.localOpenAi,
      localUrl: 'https://xxxx.onrender.com/v1/chat/completions',
      localModel: 'test-model',
    );

    test('buildLocalHealthUrl — 끝의 /chat/completions · /v1 · / 를 정리해 {root}/health', () {
      expect(buildLocalHealthUrl('https://xxxx.onrender.com/v1/chat/completions'), 'https://xxxx.onrender.com/health');
      expect(buildLocalHealthUrl('https://xxxx.onrender.com/v1'), 'https://xxxx.onrender.com/health');
      expect(buildLocalHealthUrl('https://xxxx.onrender.com/v1/'), 'https://xxxx.onrender.com/health');
      expect(buildLocalHealthUrl('https://xxxx.onrender.com/'), 'https://xxxx.onrender.com/health');
      expect(buildLocalHealthUrl('https://xxxx.onrender.com'), 'https://xxxx.onrender.com/health');
      expect(buildLocalHealthUrl('http://192.168.0.10:11434'), 'http://192.168.0.10:11434/health');
      expect(buildLocalHealthUrl('192.168.0.10:11434/v1'), 'http://192.168.0.10:11434/health');
      expect(buildLocalHealthUrl('   '), '');
    });

    test('기본 타임아웃 35초 · 사진 전송 최적화 상수(v2.23: 1600px · 품질 85 · 처방전 1024px · 품질 78)', () {
      expect(HttpAiVisionClient().warmUpTimeout, const Duration(seconds: 35));
      expect(scanImageMaxEdge, 1600);
      expect(scanImageQuality, 85);
      expect(scanImageContrast, 1.35);
      expect(scanImageSharpness, 1.6);
      expect(rxScanImageMaxEdge, 1024);
      expect(rxScanImageQuality, 78);
    });

    test('warmUpServer — localOpenAi 모드 + 주소 있음 → {root}/health 로 GET 1회 (httpGetSender)', () async {
      final uris = <Uri>[];
      final headers = <Map<String, String>>[];
      final client = HttpAiVisionClient(
        httpGetSender: (uri, h) async {
          uris.add(uri);
          headers.add(h);
          return const AiHttpReply(200, '{"status":"ok"}');
        },
      );
      await client.warmUpServer(local);
      expect(uris.length, 1, reason: '워밍업은 1회');
      expect(uris.single.toString(), 'https://xxxx.onrender.com/health');
      expect(headers.single.values, contains('application/json'));
    });

    test('warmUpServer — 기존 httpSender 주입 구조 호환: 빈 본문으로 /health 전송 1회', () async {
      final uris = <Uri>[];
      final bodies = <String>[];
      final client = HttpAiVisionClient(
        httpSender: (uri, body, headers) async {
          uris.add(uri);
          bodies.add(body);
          return const AiHttpReply(200, 'ok');
        },
      );
      await client.warmUpServer(local);
      expect(uris.length, 1);
      expect(uris.single.path, '/health');
      expect(uris.single.host, 'xxxx.onrender.com');
      expect(bodies.single, isEmpty, reason: 'GET 워밍업은 본문을 보내지 않는다');
    });

    test('warmUpServer — Gemini 모드 · 빈 URL · 로컬 모드 아님 → 미호출', () async {
      var calls = 0;
      final client = HttpAiVisionClient(
        httpGetSender: (uri, headers) async {
          calls++;
          return const AiHttpReply(200, 'ok');
        },
      );
      await client.warmUpServer(const AiSettings(geminiApiKey: 'TEST_KEY'));
      await client.warmUpServer(const AiSettings(geminiApiKey: 'TEST_KEY', localUrl: 'https://xxxx.onrender.com/v1'));
      await client.warmUpServer(const AiSettings(provider: AiProvider.localOpenAi, localUrl: '', localModel: 'm'));
      await client.warmUpServer(const AiSettings(provider: AiProvider.localOpenAi, localUrl: '   ', localModel: 'm'));
      expect(calls, 0, reason: 'localOpenAi + 주소가 있을 때만 실행');
    });

    test('warmUpServer — 타임아웃 · 네트워크 오류 · 502/503 모두 throw 없이 조용히 삼킨다', () async {
      final socketFail = HttpAiVisionClient(
        httpGetSender: (uri, headers) async => throw const SocketException('offline'),
      );
      await expectLater(socketFail.warmUpServer(local), completes);

      final timeout = HttpAiVisionClient(
        warmUpTimeout: const Duration(milliseconds: 20),
        httpGetSender: (uri, headers) => Completer<AiHttpReply>().future,
      );
      await expectLater(timeout.warmUpServer(local), completes);

      final gateway = HttpAiVisionClient(
        httpGetSender: (uri, headers) async => const AiHttpReply(503, '<!DOCTYPE html><html>Service Unavailable</html>'),
      );
      await expectLater(gateway.warmUpServer(local), completes);

      final unexpected = HttpAiVisionClient(
        httpGetSender: (uri, headers) async => throw StateError('boom'),
      );
      await expectLater(unexpected.warmUpServer(local), completes);
    });

    test('ImagePickerAdapter — 낱알·다중 1600px · 품질 85 / 처방전 1024px · 품질 78', () async {
      final rec = _RecordingImagePicker();
      final adapter = ImagePickerAdapter(picker: rec);
      expect(await adapter.captureFromCamera(), isNull, reason: '취소(null)면 null 반환');
      expect(rec.calls, 1);
      expect(rec.lastSource, ImageSource.camera);
      expect(rec.lastMaxWidth, 1600);
      expect(rec.lastMaxHeight, 1600);
      expect(rec.lastImageQuality, 85);
      expect(await adapter.pickFromGallery(), isNull);
      expect(rec.calls, 2);
      expect(rec.lastSource, ImageSource.gallery);
      expect(rec.lastMaxWidth, 1600);
      expect(rec.lastMaxHeight, 1600);
      expect(rec.lastImageQuality, 85);
      // v2.23 — 처방전 전용은 기존 1024px · 품질 78 유지
      expect(await adapter.capturePrescriptionFromCamera(), isNull);
      expect(rec.calls, 3);
      expect(rec.lastSource, ImageSource.camera);
      expect(rec.lastMaxWidth, 1024);
      expect(rec.lastMaxHeight, 1024);
      expect(rec.lastImageQuality, 78);
      expect(await adapter.pickPrescriptionFromGallery(), isNull);
      expect(rec.calls, 4);
      expect(rec.lastSource, ImageSource.gallery);
      expect(rec.lastMaxWidth, 1024);
      expect(rec.lastMaxHeight, 1024);
      expect(rec.lastImageQuality, 78);
    });

    testWidgets('AppShell initState — 저장된 localOpenAi 설정으로 warmUpServer를 1회 자동 실행 (unawaited · 오류 없음)', (tester) async {
      final client = _FakeAiClient();
      final picker = _FakePicker();
      final store = await _pumpShell(tester, client: client, picker: picker, initial: local);
      expect(client.warmUpCalls, 1, reason: 'initState에서 unawaited로 1회');
      expect(client.lastWarmUpSettings?.provider, AiProvider.localOpenAi);
      expect(client.lastWarmUpSettings?.localUrl, 'https://xxxx.onrender.com/v1/chat/completions');
      expect(store.settings.localModel, 'test-model');
      expect(tester.takeException(), isNull);
      await _settle(tester, 200);
      expect(client.warmUpCalls, 1, reason: 'rebuild되어도 다시 호출되지 않는다');
      _expectNoEmoji(tester, 'v2.13 자동 워밍업 후 낱알 1정');
    });

    testWidgets('AI 설정 저장 완료 시에도 warmUpServer를 1회 추가 호출', (tester) async {
      final client = _FakeAiClient();
      final picker = _FakePicker();
      await _pumpShell(tester, client: client, picker: picker);
      expect(client.warmUpCalls, 1, reason: '앱 실행 시 1회 (기본 Gemini 설정)');

      await _tapLogoSecret(tester);
      await _tap(tester, find.byKey(const Key('ai-mode-local')));
      await tester.enterText(find.byKey(const Key('ai-local-url')), 'https://xxxx.onrender.com/v1');
      await tester.enterText(find.byKey(const Key('ai-local-model')), 'test-model');
      await _settle(tester, 200);
      await _tap(tester, find.byKey(const Key('ai-settings-save')));

      expect(client.warmUpCalls, 2, reason: '저장 완료 시 1회 추가 호출');
      expect(client.lastWarmUpSettings?.provider, AiProvider.localOpenAi);
      expect(client.lastWarmUpSettings?.localUrl, 'https://xxxx.onrender.com/v1');
      expect(client.lastWarmUpSettings?.localModel, 'test-model');
      expect(find.byKey(const Key('ai-settings-sheet')), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  // ───────────────────────────── 처방전 가림 처리 (dart:ui) ─────────────────────────────

  testWidgets('maskTopPortion — 위쪽 비율만큼 검게 가린 JPEG를 돌려준다 (추가 패키지 없음)', (tester) async {
    await tester.runAsync(() async {
      final src = _whitePng16();
      final masked = await maskTopPortion(src, 0.25);
      expect(masked, isNot(equals(src)));
      final codec = await ui.instantiateImageCodec(masked);
      final frame = await codec.getNextFrame();
      final img = frame.image;
      try {
        expect(img.width, 16);
        expect(img.height, 16);
        final data = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
        final bytes = data!.buffer.asUint8List();
        int rgbAt(int x, int y) {
          final i = (y * 16 + x) * 4;
          return (bytes[i] << 16) | (bytes[i + 1] << 8) | bytes[i + 2];
        }
        expect(rgbAt(8, 0), 0x000000, reason: '맨 위는 검게 가림');
        expect(rgbAt(8, 3), 0x000000, reason: '위쪽 25%(16*0.25=4px)까지 가림');
        expect(rgbAt(8, 5), 0xFFFFFF, reason: '가림 아래쪽은 원본(흰색) 유지');
        expect(rgbAt(8, 15), 0xFFFFFF);
      } finally {
        img.dispose();
        codec.dispose();
      }
    });
  });
}

