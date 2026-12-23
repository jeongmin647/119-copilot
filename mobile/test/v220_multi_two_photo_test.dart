// 119 약물스캔 — v2.20 앞면·뒷면 2장 동시 AI 판독 테스트
//  · 다중 스캔: '앞면 사진' / '뒷면 사진' 2슬롯(카메라·사진첩 · 썸네일 · 개별 삭제/재촬영)
//    - 1장만 올려도 [AI 스캔] 활성화 · 2장 모두 올리면 '앞면 + 뒷면 2장으로 정확도 높여서 판독합니다' 안내
//    - 2장이면 한 번의 멀티모달 요청(앞면 = 첫 번째, 뒷면 = 두 번째)으로 약포지 좌우 대칭 짝짓기 판독
//  · 낱알 1정: 기본 1장(앞면) 그대로 + '+ 뒷면 사진 추가 (선택)'으로 원할 때만 뒷면 1장 첨부 → 2장 판독
//  · 프롬프트: 첫 번째 사진은 앞면 · 두 번째 사진은 좌우로 뒤집은 뒷면 · 대칭 위치와 모양·색상 기준으로
//              각 알약의 print_front(앞면 각인)와 print_back(뒷면 각인)을 하나로 묶어 반환
//  · 요청 본문: 로컬(OpenAI 호환) messages content 배열 image_url 2장 · Gemini inline_data 2장
//  · 파서: front_imprint/back_imprint 및 print_front/print_back 별칭 · 오프라인 DB 앞·뒤 짝 매칭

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
import '../lib/screens/app_shell.dart';
import '../lib/screens/pill_detail_sheet.dart';
import '../lib/screens/scan_tab.dart';
import '../lib/widgets/common.dart';

late List<PillItem> _db;

/// 16x16 흰색 PNG (위젯 테스트용 유효 이미지)
const String _whitePng16B64 =
    'iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAIAAACQkWg2AAAAGUlEQVR4nGP8//8/AymAiSTVoxpGNQwpDQBVbQMdPVIhQwAAAABJRU5ErkJggg==';

Uint8List _whitePng16() => Uint8List.fromList(base64Decode(_whitePng16B64));

class _FakeClient implements AiVisionClient {
  int singleCalls = 0;
  int multiCalls = 0;
  int singleBackCalls = 0;
  int multiBackCalls = 0;
  Uint8List? lastBytes;
  String? lastMime;
  Uint8List? lastBackBytes;
  String? lastBackMime;
  Completer<void>? gate;

  AiSinglePillResult singleResult = const AiSinglePillResult();
  AiMultiPillResult multiResult = const AiMultiPillResult(pills: []);
  AiRxResult rxResult = const AiRxResult(drugNames: []);
  Object? error;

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
    lastBytes = imageBytes;
    lastMime = mimeType;
    return _finish(rxResult);
  }

  @override
  Future<void> warmUpServer(AiSettings settings) async {}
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
    '${Directory.systemTemp.path}${Platform.pathSeparator}pillscan_v220_${tag}_${DateTime.now().microsecondsSinceEpoch}.json',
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

Uint8List _imageBytesOf(WidgetTester tester, String key) {
  final img = tester.widget<Image>(find.byKey(Key(key)));
  return (img.image as MemoryImage).bytes;
}

bool _multiRunEnabled(WidgetTester tester) {
  final ink = tester.widget<InkWell>(
    find.descendant(of: find.byKey(const Key('multi-ai-run')), matching: find.byType(InkWell)),
  );
  return ink.onTap != null;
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
}

void main() {
  setUpAll(() {
    _db = decodePillDbGz(File('assets/pills_db.json.gz').readAsBytesSync());
  });

  tearDown(_deleteTmpFiles);

  // ───────────────────────────── 프롬프트 · 요청 본문 · 파서 ─────────────────────────────

  group('v2.20 2장 판독 프롬프트 · 요청 본문 · 파서', () {
    test('buildAiMultiPillPrompt(withBack: true) — 첫 번째 사진 앞면 · 두 번째 사진 좌우로 뒤집은 뒷면 · 대칭 위치와 모양·색상 · print_front/print_back 묶음 지시', () {
      final p = buildAiMultiPillPrompt(withBack: true);
      for (final s in [
        '첫 번째 사진은 약포지 앞면',
        '두 번째 사진은 약포지를 좌우로 뒤집은 뒷면',
        '대칭 위치와 모양·색상을 기준으로',
        'print_front',
        'print_back',
        '하나의 항목으로 묶어',
        '좌우로 뒤집으면 위치가 반대',
      ]) {
        expect(p, contains(s), reason: '2장 프롬프트에 "$s" 지시가 있어야 한다');
      }
      // 1장 프롬프트(기본)는 기존 그대로 — 2장 지시가 섞이지 않는다
      final one = buildAiMultiPillPrompt();
      expect(one, contains('"pills"'));
      expect(one, isNot(contains('첫 번째 사진은 약포지 앞면')));
      expect(one, isNot(contains('print_front')));
    });

    test('buildAiSinglePillPrompt(withBack: true) — 첫 번째 사진 앞면 · 두 번째 사진 뒤집은 뒷면 · 좌우 반전 고려', () {
      final p = buildAiSinglePillPrompt(withBack: true);
      expect(p, contains('첫 번째 사진은 알약 앞면'));
      expect(p, contains('두 번째 사진은 같은 알약을 뒤집은 뒷면'));
      expect(p, contains('좌우가 반전'));
      expect(p, contains('front_imprint'));
      expect(p, contains('back_imprint'));
      final one = buildAiSinglePillPrompt();
      expect(one, contains('"front_imprint"'));
      expect(one, isNot(contains('첫 번째 사진은 알약 앞면')));
    });

    test('로컬 요청 본문 — messages content 배열에 image_url 2장(앞면·뒷면) + 앞뒤 짝짓기 프롬프트', () {
      final front = Uint8List.fromList([1, 2, 3]);
      final back = Uint8List.fromList([4, 5, 6, 7]);
      final body = buildLocalChatRequestBody(
        'qwen2.5-vl',
        buildAiMultiPillPrompt(withBack: true),
        front,
        'image/jpeg',
        secondImageBytes: back,
        secondMimeType: 'image/png',
      );
      final messages = body['messages'] as List;
      final userContent = (messages[1] as Map)['content'] as List;
      expect(userContent, hasLength(3), reason: 'text 1개 + image_url 2장');
      expect((userContent[0] as Map)['type'], 'text');
      expect((userContent[0] as Map)['text'], contains('첫 번째 사진은 약포지 앞면'));
      expect((userContent[1] as Map)['type'], 'image_url');
      expect(((userContent[1] as Map)['image_url'] as Map)['url'], 'data:image/jpeg;base64,${base64Encode(front)}');
      expect((userContent[2] as Map)['type'], 'image_url');
      expect(((userContent[2] as Map)['image_url'] as Map)['url'], 'data:image/png;base64,${base64Encode(back)}');

      // 2번째 인자 없이 호출하면 기존처럼 image_url 1장 (하위 호환)
      final one = buildLocalChatRequestBody('qwen2.5-vl', '프롬프트', front, 'image/jpeg');
      final oneContent = ((one['messages'] as List)[1] as Map)['content'] as List;
      expect(oneContent, hasLength(2));
    });

    test('Gemini 요청 본문 — inline_data 파트 2장(앞면·뒷면)을 한 요청에 담는다', () {
      final front = Uint8List.fromList([1, 2]);
      final back = Uint8List.fromList([3, 4, 5]);
      final body = buildGeminiRequestBody(
        buildAiMultiPillPrompt(withBack: true),
        front,
        'image/jpeg',
        secondImageBytes: back,
        secondMimeType: 'image/png',
      );
      final parts = ((body['contents'] as List).first as Map)['parts'] as List;
      expect(parts, hasLength(3), reason: 'text 1개 + inline_data 2장');
      expect((parts[0] as Map)['text'], contains('print_front'));
      expect(((parts[1] as Map)['inline_data'] as Map)['mime_type'], 'image/jpeg');
      expect(((parts[1] as Map)['inline_data'] as Map)['data'], base64Encode(front));
      expect(((parts[2] as Map)['inline_data'] as Map)['mime_type'], 'image/png');
      expect(((parts[2] as Map)['inline_data'] as Map)['data'], base64Encode(back));

      // 2번째 이미지 없이 호출하면 기존처럼 2파트(text + inline_data 1장)
      final one = buildGeminiRequestBody('프롬프트', front, 'image/jpeg');
      expect(((one['contents'] as List).first as Map)['parts'] as List, hasLength(2));
    });

    test('multi_pill 파서 — print_front/print_back 별칭도 한 알약(front_imprint·back_imprint)으로 묶는다', () {
      final raw = jsonEncode({
        'pills': [
          {'print_front': '75', 'print_back': '1171', 'shape': '원형', 'color': '분홍', 'form': '정제', 'confidence': 0.91},
        ],
        'note': '앞뒤 짝짓기 완료',
      });
      final res = parseMultiPillAiResponse(raw);
      expect(res.pills, hasLength(1), reason: '앞면·뒷면이 한 알약 항목으로 묶여야 한다');
      expect(res.pills.first.frontImprint, '75');
      expect(res.pills.first.backImprint, '1171');
      expect(res.note, '앞뒤 짝짓기 완료');
    });

    test('앞·뒤 짝지은 추측(front 75 + back 1171)은 오프라인 DB에서 한 번에 플라빅스로 매칭', () {
      final m = matchAiPillGuess(
        _db,
        const AiPillGuess(frontImprint: '75', backImprint: '1171', shape: '원형', color: '분홍', form: '정제'),
      );
      expect(m.best, isNotNull);
      expect(m.best!.itemName, contains('플라빅스'));
    });
  });

  // ───────────────────────────── HttpAiVisionClient 2장 전송 ─────────────────────────────

  group('v2.20 HttpAiVisionClient — 2장 멀티모달 요청 · 1장 하위 호환', () {
    const local = AiSettings(
      provider: AiProvider.localOpenAi,
      localUrl: 'http://10.0.0.5:8000/pills/vl',
      localModel: 'test-model',
    );

    test('로컬 모드 · 다중 스캔 — 2장을 한 번의 요청(messages content image_url 2장)으로 보내 짝지은 결과를 받는다', () async {
      final front = Uint8List.fromList([1, 2, 3]);
      final back = Uint8List.fromList([4, 5, 6]);
      Map<String, dynamic>? sentBody;
      var requests = 0;
      final client = HttpAiVisionClient(
        httpSender: (uri, body, headers) async {
          requests++;
          sentBody = jsonDecode(body) as Map<String, dynamic>;
          return AiHttpReply(
            200,
            jsonEncode({
              'choices': [
                {
                  'message': {
                    'role': 'assistant',
                    'content': jsonEncode({
                      'pills': [
                        {'front_imprint': '75', 'back_imprint': '1171', 'shape': '원형', 'color': '분홍', 'form': '정제'},
                      ],
                      'note': '앞뒤 짝짓기 완료',
                    }),
                  },
                },
              ],
            }),
          );
        },
      );
      final res = await client.analyzeMultiplePills(
        local,
        front,
        mimeType: 'image/jpeg',
        backImageBytes: back,
        backMimeType: 'image/png',
      );
      expect(requests, 1, reason: '두 이미지를 한 번의 요청으로 보낸다');
      expect(res.pills, hasLength(1));
      expect(res.pills.first.frontImprint, '75');
      expect(res.pills.first.backImprint, '1171');

      final content = ((sentBody!['messages'] as List)[1] as Map)['content'] as List;
      expect(content, hasLength(3), reason: 'text + image_url 2장');
      final prompt = (content[0] as Map)['text'] as String;
      expect(prompt, contains('첫 번째 사진은 약포지 앞면'));
      expect(prompt, contains('두 번째 사진은 약포지를 좌우로 뒤집은 뒷면'));
      expect(prompt, contains('print_front'));
      expect(prompt, contains('print_back'));
      expect(((content[1] as Map)['image_url'] as Map)['url'], 'data:image/jpeg;base64,${base64Encode(front)}');
      expect(((content[2] as Map)['image_url'] as Map)['url'], 'data:image/png;base64,${base64Encode(back)}');
    });

    test('로컬 모드 · 다중 스캔 1장만 — 기존 1장 프롬프트 · image_url 1장 (하위 호환)', () async {
      Map<String, dynamic>? sentBody;
      final client = HttpAiVisionClient(
        httpSender: (uri, body, headers) async {
          sentBody = jsonDecode(body) as Map<String, dynamic>;
          return AiHttpReply(
            200,
            jsonEncode({
              'choices': [
                {
                  'message': {'role': 'assistant', 'content': '{"pills":[]}'},
                },
              ],
            }),
          );
        },
      );
      await client.analyzeMultiplePills(local, Uint8List.fromList([1]));
      final content = ((sentBody!['messages'] as List)[1] as Map)['content'] as List;
      expect(content, hasLength(2), reason: '기존처럼 text + image_url 1장');
      expect((content[0] as Map)['text'], isNot(contains('두 번째 사진은 약포지를 좌우로 뒤집은 뒷면')));
    });

    test('로컬 모드 · 낱알 1정 2장 — 앞면(첫 번째) + 뒷면(두 번째) 1회 요청 · 짝지은 각인 반환', () async {
      final front = Uint8List.fromList([9, 8]);
      final back = Uint8List.fromList([7, 6, 5]);
      Map<String, dynamic>? sentBody;
      var requests = 0;
      final client = HttpAiVisionClient(
        httpSender: (uri, body, headers) async {
          requests++;
          sentBody = jsonDecode(body) as Map<String, dynamic>;
          return AiHttpReply(
            200,
            jsonEncode({
              'choices': [
                {
                  'message': {
                    'role': 'assistant',
                    'content': jsonEncode({
                      'front_imprint': '75',
                      'back_imprint': '1171',
                      'shape': '원형',
                      'color': '분홍',
                      'form': '정제',
                    }),
                  },
                },
              ],
            }),
          );
        },
      );
      final res = await client.analyzeSinglePill(
        local,
        front,
        mimeType: 'image/jpeg',
        backImageBytes: back,
        backMimeType: 'image/png',
      );
      expect(requests, 1);
      expect(res.frontImprint, '75');
      expect(res.backImprint, '1171');
      final content = ((sentBody!['messages'] as List)[1] as Map)['content'] as List;
      expect(content, hasLength(3));
      expect((content[0] as Map)['text'], contains('첫 번째 사진은 알약 앞면'));
      expect((content[0] as Map)['text'], contains('두 번째 사진은 같은 알약을 뒤집은 뒷면'));
      expect(((content[1] as Map)['image_url'] as Map)['url'], 'data:image/jpeg;base64,${base64Encode(front)}');
      expect(((content[2] as Map)['image_url'] as Map)['url'], 'data:image/png;base64,${base64Encode(back)}');
    });
  });

  // ───────────────────────────── 다중 스캔 2슬롯 UI ─────────────────────────────

  group('v2.20 다중 스캔 — 앞면·뒷면 2슬롯 UI · 2장 동시 판독', () {
    testWidgets('앞면·뒷면 2슬롯 · 1장만으로 [AI 스캔] · 2장 안내 · 2장 동시 전송 · 개별 삭제 · 1장 복귀', (tester) async {
      final frontImg = _whitePng16();
      final backImg = (await tester.runAsync(() => maskTopPortion(frontImg, 0.5)))!;
      expect(backImg, isNot(equals(frontImg)));
      final client = _FakeClient()
        ..multiResult = const AiMultiPillResult(
          pills: [
            AiPillGuess(frontImprint: '75', backImprint: '1171', shape: '원형', color: '분홍', form: '정제', line: '없음', confidence: 0.93),
            AiPillGuess(frontImprint: 'TYLENOL', backImprint: '500', shape: '장방형', color: '하양', form: '정제', line: '없음', confidence: 0.85),
          ],
          note: '앞뒤 2장 짝짓기 완료',
        );
      final picker = _FakePicker();
      await _pumpShell(tester, client: client, picker: picker, tab: AppTab.multiScan, size: const Size(412, 2600));

      // 초기: 앞면·뒷면 2슬롯 · 사진 없음 · [AI 스캔] 비활성 · 2장 안내 없음
      expect(find.byKey(const Key('multi-ai-slot-front')), findsOneWidget);
      expect(find.byKey(const Key('multi-ai-slot-back')), findsOneWidget);
      expect(find.text('앞면 사진'), findsOneWidget);
      expect(find.text('뒷면 사진'), findsOneWidget);
      expect(find.byKey(const Key('multi-ai-front-camera')), findsOneWidget);
      expect(find.byKey(const Key('multi-ai-front-gallery')), findsOneWidget);
      expect(find.byKey(const Key('multi-ai-back-camera')), findsOneWidget);
      expect(find.byKey(const Key('multi-ai-back-gallery')), findsOneWidget);
      expect(find.byKey(const Key('multi-ai-front-image')), findsNothing);
      expect(find.byKey(const Key('multi-ai-back-image')), findsNothing);
      expect(find.text('앞면 + 뒷면 2장으로 정확도 높여서 판독합니다'), findsNothing);
      expect(_multiRunEnabled(tester), isFalse, reason: '사진 없이는 [AI 스캔] 비활성');

      // 앞면 사진만 선택 → 썸네일 · 1장만으로 [AI 스캔] 활성화 · 아직 AI 호출 없음
      picker.cameraImage = ScanImage(bytes: frontImg, mimeType: 'image/png');
      await _tap(tester, find.byKey(const Key('multi-ai-front-camera')));
      expect(picker.cameraCalls, 1);
      expect(client.multiCalls, 0, reason: '사진 선택만으로는 AI를 호출하지 않는다');
      expect(find.byKey(const Key('multi-ai-front-image')), findsOneWidget);
      expect(_imageBytesOf(tester, 'multi-ai-front-image'), frontImg);
      expect(find.byKey(const Key('multi-ai-back-image')), findsNothing);
      expect(find.text('앞면 + 뒷면 2장으로 정확도 높여서 판독합니다'), findsNothing);
      expect(_multiRunEnabled(tester), isTrue, reason: '1장만 올려도 [AI 스캔] 활성화');

      // 뒷면 사진 추가 → 2장 안내 표시
      picker.galleryImage = ScanImage(bytes: backImg, mimeType: 'image/png');
      await _tap(tester, find.byKey(const Key('multi-ai-back-gallery')));
      expect(picker.galleryCalls, 1);
      expect(find.byKey(const Key('multi-ai-back-image')), findsOneWidget);
      expect(_imageBytesOf(tester, 'multi-ai-back-image'), backImg);
      expect(find.text('앞면 + 뒷면 2장으로 정확도 높여서 판독합니다'), findsOneWidget);
      expect(find.byKey(const Key('multi-ai-two-hint')), findsOneWidget);
      expect(client.multiCalls, 0);

      // [AI 스캔] → 앞면(첫 번째) + 뒷면(두 번째)을 한 번의 요청으로 전송
      client.gate = Completer<void>();
      await _tap(tester, find.byKey(const Key('multi-ai-run')));
      expect(find.byKey(const Key('multi-ai-loading')), findsOneWidget);
      client.gate!.complete();
      await _pumpUntil(tester, () => find.byKey(const Key('multi-ai-result-card')).evaluate().isNotEmpty);
      await _settle(tester);
      client.gate = null;
      expect(client.multiCalls, 1);
      expect(client.multiBackCalls, 1, reason: '앞면+뒷면 2장을 한 번의 멀티모달 요청으로 보낸다');
      expect(client.lastBytes, frontImg, reason: '첫 번째 이미지 = 앞면 사진');
      expect(client.lastMime, 'image/png');
      expect(client.lastBackBytes, backImg, reason: '두 번째 이미지 = 뒷면 사진');
      expect(client.lastBackMime, 'image/png');
      expect(find.text('AI 판독 결과 · 2정'), findsOneWidget);
      expect(find.textContaining('앞뒤 2장 짝짓기 완료'), findsWidgets);

      // 짝지은 앞·뒤 각인이 한 항목으로 표시되고 오프라인 DB에서 플라빅스·타이레놀로 매칭
      expect(find.byKey(const Key('multi-ai-guess-0')), findsOneWidget);
      expect(find.textContaining('앞 75 · 뒤 1171'), findsOneWidget);
      final card0 = tester.widget<PillResultCard>(find.byKey(const Key('multi-ai-result-0-0')));
      expect(card0.item.itemName, contains('플라빅스'));
      final card1 = tester.widget<PillResultCard>(find.byKey(const Key('multi-ai-result-1-0')));
      expect(card1.item.itemName, contains('타이레놀'));

      // 뒷면 개별 삭제 → 안내 사라짐 · 앞면만 남아 [AI 스캔] 유지
      await _tap(tester, find.byKey(const Key('multi-ai-back-remove')));
      expect(find.byKey(const Key('multi-ai-back-image')), findsNothing);
      expect(find.byKey(const Key('multi-ai-front-image')), findsOneWidget);
      expect(find.text('앞면 + 뒷면 2장으로 정확도 높여서 판독합니다'), findsNothing);
      expect(_multiRunEnabled(tester), isTrue);

      // 1장만 남은 상태에서 [AI 스캔] → 기존 1장 판독 (뒷면 없음)
      await _tap(tester, find.byKey(const Key('multi-ai-run')));
      await _pumpUntil(tester, () => client.multiCalls == 2);
      await _settle(tester);
      expect(client.multiCalls, 2);
      expect(client.multiBackCalls, 1, reason: '뒷면이 없을 때는 2장으로 보내지 않는다');
      expect(client.lastBytes, frontImg);
      expect(client.lastBackBytes, isNull);

      // 앞면 개별 삭제 → 사진이 없어 [AI 스캔] 다시 비활성
      await _tap(tester, find.byKey(const Key('multi-ai-front-remove')));
      expect(find.byKey(const Key('multi-ai-front-image')), findsNothing);
      expect(_multiRunEnabled(tester), isFalse);
      _expectNoEmoji(tester, '다중 스캔 2슬롯');
      expect(tester.takeException(), isNull);
    });

    testWidgets('320×568 다크 — 앞면·뒷면 2슬롯 + 2장 안내 오버플로 없음 · 2장 전송', (tester) async {
      final frontImg = _whitePng16();
      final backImg = (await tester.runAsync(() => maskTopPortion(frontImg, 0.5)))!;
      final client = _FakeClient()
        ..multiResult = const AiMultiPillResult(
          pills: [AiPillGuess(frontImprint: '75', backImprint: '1171', shape: '원형', color: '분홍', form: '정제', line: '없음')],
        );
      final picker = _FakePicker()
        ..cameraImage = ScanImage(bytes: frontImg, mimeType: 'image/png')
        ..galleryImage = ScanImage(bytes: backImg, mimeType: 'image/png');
      await _pumpShell(
        tester,
        client: client,
        picker: picker,
        tab: AppTab.multiScan,
        size: const Size(320, 568),
        dark: true,
      );
      expect(tester.takeException(), isNull, reason: '320×568 2슬롯 카드 오버플로 없음');

      await _tap(tester, find.byKey(const Key('multi-ai-front-camera')));
      expect(tester.takeException(), isNull, reason: '320×568 앞면 선택 후 오버플로 없음');
      await _tap(tester, find.byKey(const Key('multi-ai-back-gallery')));
      expect(tester.takeException(), isNull, reason: '320×568 뒷면 선택 후 오버플로 없음');
      expect(find.byKey(const Key('multi-ai-front-image')), findsOneWidget);
      expect(find.byKey(const Key('multi-ai-back-image')), findsOneWidget);
      expect(find.text('앞면 + 뒷면 2장으로 정확도 높여서 판독합니다'), findsOneWidget);

      // 버튼이 320 폭 안에 들어온다
      final runRect = tester.getRect(find.byKey(const Key('multi-ai-run')));
      expect(runRect.left, greaterThanOrEqualTo(0));
      expect(runRect.right, lessThanOrEqualTo(320));

      await _tap(tester, find.byKey(const Key('multi-ai-run')));
      await _pumpUntil(tester, () => client.multiCalls == 1);
      await _settle(tester);
      expect(client.multiBackCalls, 1);
      expect(tester.takeException(), isNull, reason: '320×568 결과 표시 오버플로 없음');
      _expectNoEmoji(tester, '다중 스캔 320 다크');
    });

    testWidgets('미설정 — [앞면 카메라] → 안내 배너 + [설정 열기] · 사진/AI 미호출', (tester) async {
      final client = _FakeClient();
      final picker = _FakePicker()..cameraImage = ScanImage(bytes: _whitePng16(), mimeType: 'image/png');
      await _pumpShell(tester, client: client, picker: picker, initial: null, tab: AppTab.multiScan);

      await _tap(tester, find.byKey(const Key('multi-ai-front-camera')));
      expect(find.byKey(const Key('multi-ai-error')), findsOneWidget);
      expect(find.byKey(const Key('multi-ai-error-settings')), findsOneWidget);
      expect(picker.cameraCalls, 0);
      expect(client.multiCalls, 0);
      expect(find.byKey(const Key('multi-ai-front-image')), findsNothing);
      await _tap(tester, find.byKey(const Key('multi-ai-error-settings')));
      expect(find.byKey(const Key('ai-settings-sheet')), findsOneWidget);
    });
  });

  // ───────────────────────────── 낱알 1정 선택 뒷면 사진 ─────────────────────────────

  group('v2.20 낱알 1정 — 기본 1장 + 선택 뒷면 사진 추가(2장 판독)', () {
    testWidgets('기본 1장 유지 → "+ 뒷면 사진 추가 (선택)" 펼침 → 뒷면 선택 시 2장 판독 → 뒷면 삭제 시 1장 복귀', (tester) async {
      final frontImg = _whitePng16();
      final backImg = (await tester.runAsync(() => maskTopPortion(frontImg, 0.5)))!;
      final client = _FakeClient()
        ..singleResult = const AiSinglePillResult(
          frontImprint: '75',
          backImprint: '1171',
          shape: '원형',
          color: '분홍',
          form: '정제',
          line: '없음',
          confidence: 0.94,
          note: '앞뒤 짝짓기',
        );
      final picker = _FakePicker()
        ..cameraImage = ScanImage(bytes: frontImg, mimeType: 'image/png')
        ..galleryImage = ScanImage(bytes: backImg, mimeType: 'image/png');
      await _pumpShell(tester, client: client, picker: picker, size: const Size(412, 2200));

      // 기본: 1장(앞면) 그대로 — 뒷면 추가 버튼만 있고 뒷면 미리보기/2장 안내는 없다
      expect(find.byKey(const Key('search-ai-add-back')), findsOneWidget);
      expect(find.text('+ 뒷면 사진 추가 (선택)'), findsOneWidget);
      expect(find.byKey(const Key('search-ai-back-options')), findsNothing);
      expect(find.byKey(const Key('search-ai-back-preview')), findsNothing);
      expect(find.byKey(const Key('search-ai-back-image')), findsNothing);
      expect(find.text('앞면 + 뒷면 2장으로 정확도 높여서 판독합니다'), findsNothing);

      // 기존처럼 앞면 1장 촬영 → 바로 1장 판독 (back 없음 · 하위 호환)
      await _tap(tester, find.byKey(const Key('search-ai-camera')));
      await _pumpUntil(tester, () => find.byKey(const Key('search-ai-result')).evaluate().isNotEmpty);
      await _settle(tester);
      expect(client.singleCalls, 1);
      expect(client.singleBackCalls, 0, reason: '기본은 기존 1장 판독 그대로');
      expect(client.lastBytes, frontImg);
      expect(client.lastBackBytes, isNull);
      expect(find.byKey(const Key('ai-scan-preview-image')), findsOneWidget);
      expect(tester.widget<TextField>(find.byKey(const Key('search-front-field'))).controller!.text, '75');
      expect(tester.widget<TextField>(find.byKey(const Key('search-back-field'))).controller!.text, '1171');

      // '+ 뒷면 사진 추가 (선택)' → 카메라·사진첩 선택 펼침
      await _tap(tester, find.byKey(const Key('search-ai-add-back')));
      expect(find.byKey(const Key('search-ai-back-options')), findsOneWidget);
      expect(find.byKey(const Key('search-ai-back-camera')), findsOneWidget);
      expect(find.byKey(const Key('search-ai-back-gallery')), findsOneWidget);

      // 뒷면 사진첩 선택 → 앞면이 이미 있으므로 앞면+뒷면 2장으로 바로 다시 판독
      await _tap(tester, find.byKey(const Key('search-ai-back-gallery')));
      await _pumpUntil(tester, () => client.singleCalls == 2);
      await _settle(tester);
      expect(picker.galleryCalls, 1);
      expect(client.singleCalls, 2);
      expect(client.singleBackCalls, 1, reason: '앞면+뒷면 2장을 한 번의 요청으로 보낸다');
      expect(client.lastBytes, frontImg, reason: '첫 번째 이미지 = 앞면');
      expect(client.lastBackBytes, backImg, reason: '두 번째 이미지 = 뒷면');
      expect(client.lastBackMime, 'image/png');
      expect(find.byKey(const Key('search-ai-back-preview')), findsOneWidget);
      expect(_imageBytesOf(tester, 'search-ai-back-image'), backImg);
      expect(find.byKey(const Key('search-ai-add-back')), findsNothing);
      expect(find.text('앞면 + 뒷면 2장으로 정확도 높여서 판독합니다'), findsOneWidget);
      expect(find.byKey(const Key('search-ai-two-hint')), findsOneWidget);
      expect(find.byKey(const Key('ai-scan-preview-image')), findsOneWidget, reason: '앞면 미리보기 유지');

      // 뒷면 삭제 → 2장 안내·뒷면 미리보기 사라지고 다시 추가 버튼 · 앞면 미리보기 유지
      await _tap(tester, find.byKey(const Key('search-ai-back-remove')));
      expect(find.byKey(const Key('search-ai-back-preview')), findsNothing);
      expect(find.byKey(const Key('search-ai-back-image')), findsNothing);
      expect(find.text('앞면 + 뒷면 2장으로 정확도 높여서 판독합니다'), findsNothing);
      expect(find.byKey(const Key('search-ai-add-back')), findsOneWidget);
      expect(find.byKey(const Key('ai-scan-preview-image')), findsOneWidget, reason: '앞면 미리보기는 유지');
      expect(client.singleCalls, 2, reason: '삭제는 AI를 다시 호출하지 않는다');
      _expectNoEmoji(tester, '낱알 1정 2장 판독');
      expect(tester.takeException(), isNull);
    });

    testWidgets('뒷면을 먼저 첨부해도 앞면을 찍으면 앞면+뒷면 2장으로 판독', (tester) async {
      final frontImg = _whitePng16();
      final backImg = (await tester.runAsync(() => maskTopPortion(frontImg, 0.5)))!;
      final client = _FakeClient()
        ..singleResult = const AiSinglePillResult(frontImprint: '75', backImprint: '1171', shape: '원형', color: '분홍', form: '정제', line: '없음');
      final picker = _FakePicker()
        ..cameraImage = ScanImage(bytes: frontImg, mimeType: 'image/png')
        ..galleryImage = ScanImage(bytes: backImg, mimeType: 'image/png');
      await _pumpShell(tester, client: client, picker: picker, size: const Size(412, 2200));

      await _tap(tester, find.byKey(const Key('search-ai-add-back')));
      await _tap(tester, find.byKey(const Key('search-ai-back-gallery')));
      expect(client.singleCalls, 0, reason: '앞면이 없을 때는 아직 판독하지 않는다');
      expect(find.byKey(const Key('search-ai-back-image')), findsOneWidget);
      expect(find.byKey(const Key('ai-scan-preview-image')), findsNothing);
      expect(find.text('앞면 + 뒷면 2장으로 정확도 높여서 판독합니다'), findsNothing);

      // 이제 앞면 촬영 → 앞면(첫 번째)+뒷면(두 번째) 2장 전송
      await _tap(tester, find.byKey(const Key('search-ai-camera')));
      await _pumpUntil(tester, () => client.singleCalls == 1);
      await _settle(tester);
      expect(client.singleBackCalls, 1);
      expect(client.lastBytes, frontImg);
      expect(client.lastBackBytes, backImg);
      expect(find.byKey(const Key('ai-scan-preview-image')), findsOneWidget);
      expect(find.byKey(const Key('search-ai-back-image')), findsOneWidget);
      expect(find.text('앞면 + 뒷면 2장으로 정확도 높여서 판독합니다'), findsOneWidget);
      expect(tester.widget<TextField>(find.byKey(const Key('search-front-field'))).controller!.text, '75');
      expect(tester.widget<TextField>(find.byKey(const Key('search-back-field'))).controller!.text, '1171');
      expect(tester.takeException(), isNull);
    });

    testWidgets('320×568 다크 — 뒷면 사진 선택 첨부(2장 안내) 오버플로 없음', (tester) async {
      final frontImg = _whitePng16();
      final backImg = (await tester.runAsync(() => maskTopPortion(frontImg, 0.5)))!;
      final client = _FakeClient()
        ..singleResult = const AiSinglePillResult(frontImprint: '75', backImprint: '1171', shape: '원형', color: '분홍', form: '정제', line: '없음');
      final picker = _FakePicker()
        ..cameraImage = ScanImage(bytes: frontImg, mimeType: 'image/png')
        ..galleryImage = ScanImage(bytes: backImg, mimeType: 'image/png');
      await _pumpShell(
        tester,
        client: client,
        picker: picker,
        size: const Size(320, 568),
        dark: true,
      );
      expect(tester.takeException(), isNull);

      await _tap(tester, find.byKey(const Key('search-ai-add-back')));
      expect(tester.takeException(), isNull, reason: '320×568 뒷면 선택 펼침 오버플로 없음');
      await _tap(tester, find.byKey(const Key('search-ai-back-gallery')));
      expect(tester.takeException(), isNull, reason: '320×568 뒷면 미리보기 오버플로 없음');
      expect(find.byKey(const Key('search-ai-back-image')), findsOneWidget);

      await _tap(tester, find.byKey(const Key('search-ai-camera')));
      await _pumpUntil(tester, () => client.singleCalls == 1);
      await _settle(tester);
      expect(client.singleBackCalls, 1);
      expect(find.text('앞면 + 뒷면 2장으로 정확도 높여서 판독합니다'), findsOneWidget);
      expect(tester.takeException(), isNull, reason: '320×568 2장 판독 결과 오버플로 없음');

      final cardRect = tester.getRect(find.byKey(const Key('search-ai-scan-card')));
      expect(cardRect.right, lessThanOrEqualTo(320));
      _expectNoEmoji(tester, '낱알 1정 320 다크 뒷면 추가');
    });

    testWidgets('초기화 버튼 — 앞면·뒷면 사진과 2장 안내 모두 초기화', (tester) async {
      final frontImg = _whitePng16();
      final backImg = (await tester.runAsync(() => maskTopPortion(frontImg, 0.5)))!;
      final client = _FakeClient()
        ..singleResult = const AiSinglePillResult(frontImprint: '75', backImprint: '1171', shape: '원형', color: '분홍', form: '정제', line: '없음');
      final picker = _FakePicker()
        ..cameraImage = ScanImage(bytes: frontImg, mimeType: 'image/png')
        ..galleryImage = ScanImage(bytes: backImg, mimeType: 'image/png');
      await _pumpShell(tester, client: client, picker: picker, size: const Size(412, 2200));

      await _tap(tester, find.byKey(const Key('search-ai-add-back')));
      await _tap(tester, find.byKey(const Key('search-ai-back-gallery')));
      await _tap(tester, find.byKey(const Key('search-ai-camera')));
      await _pumpUntil(tester, () => client.singleCalls == 1);
      await _settle(tester);
      expect(find.byKey(const Key('ai-scan-preview-image')), findsOneWidget);
      expect(find.byKey(const Key('search-ai-back-image')), findsOneWidget);

      // [초기화] — 앞면·뒷면 미리보기·2장 안내가 모두 사라진다
      final reset = find.text('초기화');
      expect(reset, findsWidgets);
      await _tap(tester, reset.first);
      expect(find.byKey(const Key('ai-scan-preview-image')), findsNothing);
      expect(find.byKey(const Key('search-ai-back-image')), findsNothing);
      expect(find.byKey(const Key('search-ai-back-preview')), findsNothing);
      expect(find.text('앞면 + 뒷면 2장으로 정확도 높여서 판독합니다'), findsNothing);
      expect(find.byKey(const Key('search-ai-add-back')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
