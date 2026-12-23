// 119 약물스캔 — v2.29 제미나이 코드 진단 전수 패치 테스트
//  · 현장 안전: ConfirmedPillStore 세션 격리·확인 해제 토글, False Green 차단(totalN>1 green 금지·lineConflict), mergeMultiReadings 빈 문자열 차단·유사도 정합, allowSimilar:false 유지
//  · 개인정보·보안: x-goog-api-key 헤더 이전(URL ?key= 제거), maxOutputTokens 2048, temperature 제거, 전처리 실패 차단, buildLocalHealthUrl 쿼리 제거, 169.254/0.0.0.0/끝점 호스트 차단
//  · 버그·성능·UX: (수출용) 성분 추출, 0.5mg==500mcg·1g==1000mg 단위 정규화, BoxFit.contain 가림막 원본 비율 일치, 중계 재시도 45s/30s, 처방전 다중 후보 확인 완료 판정

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import '../lib/core/ai_db_match.dart';
import '../lib/core/ai_settings_store.dart';
import '../lib/core/ai_vision_client.dart';
import '../lib/core/app_nav.dart';
import '../lib/core/app_theme.dart';
import '../lib/core/bookmark_store.dart';
import '../lib/core/confirmed_pill_store.dart';
import '../lib/core/guidelines_data.dart';
import '../lib/core/pill_engine.dart';
import '../lib/core/security_utils.dart';
import '../lib/screens/app_shell.dart';
import '../lib/screens/pill_detail_sheet.dart';
import '../lib/screens/scan_tab.dart';

const String _whitePng16B64 =
    'iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAIAAACQkWg2AAAAGUlEQVR4nGP8//8/AymAiSTVoxpGNQwpDQBVbQMdPVIhQwAAAABJRU5ErkJggg==';

Uint8List _whitePng16() => Uint8List.fromList(base64Decode(_whitePng16B64));

PillItem _pill({String name = '테스트정', String front = 'A1', String back = ''}) => PillItem.fromJson({
      'ITEM_NAME': name,
      'PRINT_FRONT': front,
      'PRINT_BACK': back,
      'COLOR_CLASS1': '하양',
      'DRUG_SHAPE': '원형',
      'FORM_CODE_NAME': '정제',
    });

class _FakeAiClient implements AiVisionClient {
  int singleCalls = 0;
  int rxCalls = 0;
  Uint8List? lastBytes;
  String? lastMime;
  Map<String, String>? lastHeaders;
  Uri? lastUri;
  AiRxResult rxResult = const AiRxResult(drugNames: []);

  @override
  Future<void> warmUpServer(AiSettings settings) async {}

  @override
  Future<AiSinglePillResult> analyzeSinglePill(
    AiSettings settings,
    Uint8List imageBytes, {
    String mimeType = 'image/jpeg',
    Uint8List? backImageBytes,
    String? backMimeType,
  }) async {
    singleCalls++;
    return const AiSinglePillResult();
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
    rxCalls++;
    lastBytes = imageBytes;
    lastMime = mimeType;
    return rxResult;
  }
}

class _FakePicker implements ScanImagePicker {
  ScanImage? image;

  @override
  Future<ScanImage?> captureFromCamera() async => image;

  @override
  Future<ScanImage?> pickFromGallery() async => image;
}

Future<void> _settle(WidgetTester tester, [int ms = 400]) async {
  await tester.pump();
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
  await tester.pump(Duration(milliseconds: ms));
  await tester.pump(const Duration(milliseconds: 60));
}

Future<void> _pumpUntil(WidgetTester tester, bool Function() ready, {int tries = 120}) async {
  for (var i = 0; i < tries; i++) {
    if (ready()) {
      await tester.pump(const Duration(milliseconds: 60));
      return;
    }
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump(const Duration(milliseconds: 20));
  }
}

void main() {
  late List<PillItem> db;

  setUpAll(() {
    db = decodePillDbGz(File('assets/pills_db.json.gz').readAsBytesSync());
  });

  group('v2.29 현장 안전 — ConfirmedPill 세션 격리 · 확인 해제 토글', () {
    test('ConfirmedPillStore 기본 생성자는 세션(메모리) 전용 — 새 인스턴스·재시작 시 초기화', () async {
      final a = _pill(name: '가정', front: 'G1');
      final store = ConfirmedPillStore();
      store.confirm(a, source: 'detail');
      expect(store.isConfirmed(a), isTrue);
      expect(store.count, 1);

      // 앱 재시작/신규 출동을 가정한 새 기본 store — 이전 확인 상태가 따라오지 않는다.
      final restarted = ConfirmedPillStore();
      await restarted.load();
      expect(restarted.count, 0);
      expect(restarted.isConfirmed(a), isFalse);

      // 확인 해제
      store.unconfirm(a);
      expect(store.isConfirmed(a), isFalse);
    });

    test('ConfirmedPillStore(file:) 명시 생성자는 기존 파일 기록 동작 유지 (단위 테스트·이관 호환)', () async {
      final file = File(
        '${Directory.systemTemp.path}${Platform.pathSeparator}pillscan_v229_confirmed_${DateTime.now().microsecondsSinceEpoch}.json',
      );
      addTearDown(() {
        try {
          if (file.existsSync()) file.deleteSync();
        } catch (_) {}
      });
      final store = ConfirmedPillStore(file: file);
      final a = _pill(name: '가정', front: 'G1');
      store.confirm(a, source: 'detail');
      final reloaded = ConfirmedPillStore(file: file);
      await reloaded.load();
      expect(reloaded.isConfirmed(a), isTrue);
    });

    testWidgets('상세 시트 [이 약이 맞아요] 토글 — 확인 완료 → 다시 누르면 확인 해제', (tester) async {
      final store = ConfirmedPillStore();
      final item = _pill(name: '플라빅스정75밀리그램', front: '75', back: '1171');
      await tester.pumpWidget(
        ConfirmedPillsScope(
          store: store,
          child: BookmarkScope(
            store: BookmarkStore(
              backupFile: File('${Directory.systemTemp.path}/pillscan_v229_bm_toggle.json'),
            ),
            child: MaterialApp(
              theme: buildAppTheme(Brightness.light),
              home: Scaffold(body: PillDetailSheet(item: item, rules: const [])),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));
      final btn = find.byKey(const Key('detail-confirm-button'));
      expect(btn, findsOneWidget);
      expect(find.descendant(of: btn, matching: find.text('이 약이 맞아요')), findsOneWidget);

      await tester.tap(btn);
      await tester.pump(const Duration(milliseconds: 80));
      expect(store.isConfirmed(item), isTrue);
      expect(find.descendant(of: btn, matching: find.text('확인 완료')), findsOneWidget);
      expect(find.byKey(const Key('detail-confirm-toggle-hint')), findsOneWidget);

      // 토글 — 다시 누르면 확인 해제
      await tester.tap(btn);
      await tester.pump(const Duration(milliseconds: 80));
      expect(store.isConfirmed(item), isFalse);
      expect(find.descendant(of: btn, matching: find.text('이 약이 맞아요')), findsOneWidget);
      expect(find.byKey(const Key('detail-confirm-toggle-hint')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('처방전 한 줄 후보 2건 이상 — 2번째 후보를 확인해도 상태 라벨이 확인 완료', (tester) async {
      const row = RxRow(name: '피마솔로정');
      final match = matchRxRow(db, row);
      expect(match.candidates.length, greaterThanOrEqualTo(2), reason: '한 줄에 후보 2건 이상');
      final confirmedItem = match.candidates[1].item; // 2번째 후보
      final store = ConfirmedPillStore()..confirm(confirmedItem, source: 'detail');

      final client = _FakeAiClient()
        ..rxResult = const AiRxResult(
          drugNames: ['피마솔로정'],
          rows: [RxRow(name: '피마솔로정')],
        );
      final picker = _FakePicker()
        ..image = ScanImage(bytes: _whitePng16(), mimeType: 'image/png', name: 'rx.png');
      final settingsStore = AiSettingsStore(
        file: File('${Directory.systemTemp.path}/pillscan_v229_ai_settings_${DateTime.now().microsecondsSinceEpoch}.json'),
      );
      await settingsStore.save(const AiSettings(geminiApiKey: 'TEST_KEY'));

      tester.view.physicalSize = const Size(412, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        ConfirmedPillsScope(
          store: store,
          child: AiScope(
            store: settingsStore,
            client: client,
            picker: picker,
            child: BookmarkScope(
              store: BookmarkStore(backupFile: File('${Directory.systemTemp.path}/v229_bm.json')),
              child: MaterialApp(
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
      await _settle(tester, 300);

      await tester.ensureVisible(find.byKey(const Key('rx-ai-gallery')));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(find.byKey(const Key('rx-ai-gallery')));
      await _pumpUntil(tester, () => find.byKey(const Key('rx-live-preview-image')).evaluate().isNotEmpty);
      await _settle(tester, 200);

      await tester.ensureVisible(find.byKey(const Key('rx-ai-run')));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(find.byKey(const Key('rx-ai-run')));
      await _pumpUntil(tester, () => find.byKey(const Key('rx-ai-result-card')).evaluate().isNotEmpty);
      await _settle(tester, 300);

      expect(client.rxCalls, 1);
      final statusText = tester
          .widget<Text>(
            find.descendant(
              of: find.byKey(const Key('rx-result-status-label')),
              matching: find.byType(Text),
            ),
          )
          .data;
      expect(statusText, '확인 완료', reason: '2번째 후보를 확인해도 확인 완료로 표시');
      expect(tester.takeException(), isNull);
    });
  });

  group('v2.29 현장 안전 — False Green 차단 (calcPillConfidence)', () {
    test('후보 2건 이상이면 추정 약품명이 1순위와 일치해도 green 금지 → amber + 용량·실물 대조 안내', () {
      final res = searchLocalPillDb(db, frontTxt: '75', nameHint: '플라빅스');
      expect(res.totalCount, greaterThan(1));
      expect(res.items.first.matchedNote, contains('추정 약품명 일치'));
      final conf = calcPillConfidence(
        res.items,
        res.totalCount,
        frontClean: '75',
        backClean: '',
        isStrictMatch: res.isStrictMatch,
      );
      expect(conf.level, isNot('green'), reason: 'totalN > 1 이면 원칙적으로 green 금지');
      expect(conf.level, 'amber');
      expect(conf.text, contains('용량·실물 대조'));
    });

    test('totalN == 1 이어도 분할선 불일치(lineConflict)면 green 금지', () {
      final res = searchLocalPillDb(db, frontTxt: '75', backTxt: '1171');
      expect(res.totalCount, 1);
      final conf = calcPillConfidence(
        res.items,
        res.totalCount,
        frontClean: '75',
        backClean: '1171',
        line: '+형', // DB 품목에는 '+' 분할선이 없다 → lineConflict
        isStrictMatch: res.isStrictMatch,
      );
      expect(conf.level, 'amber');
      expect(conf.text, contains('분할선 불일치'));
    });

    test('양면 각인 1건 · 분할선 불일치 없음 → 기존처럼 green', () {
      final res = searchLocalPillDb(db, frontTxt: '75', backTxt: '1171');
      final conf = calcPillConfidence(
        res.items,
        res.totalCount,
        frontClean: '75',
        backClean: '1171',
        isStrictMatch: res.isStrictMatch,
      );
      expect(conf.level, 'green');
    });

    test('searchLocalPillDb는 공유 DB 항목의 matchedNote를 덮어쓰지 않는다 (결과별 방어 복사)', () {
      final first = searchLocalPillDb(db, frontTxt: '75', color: '분홍');
      final noteOfFirst = first.items.first.matchedNote;
      expect(noteOfFirst, isNotEmpty);

      // 다른 검색을 실행해도 이전 결과 항목의 메모는 그대로다.
      searchLocalPillDb(db, frontTxt: '75', color: '파랑');
      expect(first.items.first.matchedNote, noteOfFirst);

      // DB 원본 항목은 메모가 비어 있다 (아무 검색도 원본을 더럽히지 않는다).
      final raw = db.firstWhere((it) => it.itemName == first.items.first.itemName);
      expect(raw.matchedNote, isEmpty);
      expect(identical(raw, first.items.first), isFalse);
    });
  });

  group('v2.29 현장 안전 — mergeMultiReadings 빈 문자열 차단 · 유사도 정합', () {
    test('majorityPick — 빈 문자열·공백은 투표에서 제외되고 실제 판독값을 덮어쓰지 않는다', () {
      expect(majorityPick(['', 'HVR', ''], ''), 'HVR');
      expect(majorityPick(['   ', 'HVR', ' hvr '], ''), 'HVR');
      expect(majorityPick(['HVR', ' hvr ', ''], ''), 'HVR');
      expect(majorityPick(['', '', ''], 'X'), 'X');
      expect(majorityPick(['A', 'B', 'C'], 'X'), 'X');
    });

    test('mergeMultiReadings — 한 판독의 빈 문자열이 실제 각인을 지우지 않는다', () {
      final merged = mergeMultiReadings(const [
        AiMultiPillResult(pills: [
          AiPillGuess(frontImprint: '', backImprint: '1171', color: '분홍', shape: '원형', line: '모름'),
        ]),
        AiMultiPillResult(pills: [
          AiPillGuess(frontImprint: '75', backImprint: '1171', color: '분홍', shape: '원형', line: '없음'),
        ]),
        AiMultiPillResult(pills: [
          AiPillGuess(frontImprint: '75', backImprint: '1171', color: '분홍', shape: '원형', line: '없음'),
        ]),
      ]);
      expect(merged.pills.length, 1);
      expect(merged.pills.single.frontImprint, '75', reason: '빈 문자열이 실제 판독값을 덮어쓰지 않는다');
      expect(merged.pills.single.line, '없음');
    });

    test('mergeMultiReadings — 단순 인덱스가 아니라 각인·외형 유사도로 같은 알약을 짝짓는다', () {
      final merged = mergeMultiReadings(const [
        AiMultiPillResult(pills: [
          AiPillGuess(frontImprint: '75', backImprint: '1171', color: '분홍', shape: '원형'),
          AiPillGuess(frontImprint: 'AB12', color: '하양', shape: '타원형'),
        ]),
        // 두 번째 판독은 순서가 뒤바뀜
        AiMultiPillResult(pills: [
          AiPillGuess(frontImprint: 'AB12', color: '하양', shape: '타원형'),
          AiPillGuess(frontImprint: '75', backImprint: '1171', color: '분홍', shape: '원형'),
        ]),
      ]);
      expect(merged.pills.length, 2);
      expect(merged.pills[0].frontImprint, '75');
      expect(merged.pills[0].backImprint, '1171');
      expect(merged.pills[1].frontImprint, 'AB12');
    });

    test('majorityPick — 공백/대소문자 정규화 비교', () {
      expect(majorityPick(['HVR', ' hvr ', 'Hvr'], 'X'), 'HVR');
      expect(majorityPick(['흰색', ' 흰색 ', '하양'], 'X'), '흰색');
    });
  });

  group('v2.29 현장 안전 — allowSimilar:false 유지', () {
    test('엔진 — allowSimilar:false 면 유사문자 보정에만 의존하는 후보를 돌려주지 않는다', () {
      final plain = searchLocalPillDb(db, frontTxt: 'DWLXN');
      final exactOnly = searchLocalPillDb(db, frontTxt: 'DW1XN', allowSimilar: false);
      expect(plain.totalCount, greaterThan(0));
      expect(exactOnly.totalCount, 0, reason: '유사문자 보정 금지 시 0건');
    });

    test('v2.29.1 search_tab은 제안 칩 탐색 뒤 같은 검색을 다시 돌리지 않는다 (헛스캔 제거)', () {
      final src = File('lib/screens/search_tab.dart').readAsStringSync();
      final start = src.indexOf('if (suggestions.isNotEmpty)');
      expect(start, -1, reason: 'v2.29.1: matchedNote 격리로 복원 재검색 블록이 사라져야 한다');
      expect(src, contains('final result = autoCorr?.result ?? rawResult;'));
      expect(src, isNot(contains('allowSimilar: !tryAutoCorrect')));
    });
  });

  group('v2.29 개인정보·보안 — API 키 헤더 이전 · 요청 상한 · 전처리 실패 차단', () {
    test('buildGeminiEndpoint — URL에 key 쿼리가 없다', () {
      final uri = buildGeminiEndpoint(const AiSettings(geminiApiKey: 'SECRET_KEY'));
      expect(uri.toString(), isNot(contains('SECRET_KEY')));
      expect(uri.toString(), isNot(contains('key=')));
      expect(uri.query, isEmpty);
    });

    test('buildGeminiRequestBody — temperature 제거 · maxOutputTokens 2048 상한', () {
      final body = buildGeminiRequestBody('p', Uint8List.fromList([1, 2]), 'image/jpeg');
      final cfg = body['generationConfig'] as Map<String, dynamic>;
      expect(cfg.containsKey('temperature'), isFalse);
      expect(cfg['maxOutputTokens'], 2048);
      expect(cfg['responseMimeType'], 'application/json');
    });

    test('HttpAiVisionClient — Gemini 요청이 x-goog-api-key 헤더로 키를 보내고 URL에 키가 없다', () async {
      Uri? sentUri;
      Map<String, String>? sentHeaders;
      String? sentBody;
      final client = HttpAiVisionClient(
        httpSender: (uri, body, headers) async {
          sentUri = uri;
          sentHeaders = Map<String, String>.from(headers);
          sentBody = body;
          return AiHttpReply(
            200,
            jsonEncode({
              'candidates': [
                {
                  'content': {
                    'parts': [
                      {
                        'text': '{"front_imprint":"75","back_imprint":"1171","shape":"원형","color":"분홍","form":"정제","line":"없음","confidence":0.9,"note":""}',
                      },
                    ],
                  },
                },
              ],
            }),
          );
        },
      );
      await client.analyzeSinglePill(
        const AiSettings(geminiApiKey: 'TEST_KEY_999'),
        Uint8List.fromList([1, 2, 3]),
      );
      expect(sentUri, isNotNull);
      expect(sentUri.toString(), isNot(contains('key=')));
      expect(sentUri.toString(), isNot(contains('TEST_KEY_999')));
      expect(sentHeaders?['x-goog-api-key'], 'TEST_KEY_999');
      expect(sentHeaders?.containsKey(geminiApiKeyHeader), isTrue);
      final bodyJson = jsonDecode(sentBody!) as Map<String, dynamic>;
      final cfg = bodyJson['generationConfig'] as Map<String, dynamic>;
      expect(cfg.containsKey('temperature'), isFalse);
      expect(cfg['maxOutputTokens'], 2048);
    });

    test('전처리 실패(null) 시 원본 바이트를 전송하지 않고 명시적 AiVisionException으로 차단', () {
      expect(() => requirePreprocessedScanImage(null), throwsA(isA<AiVisionException>()));
      expect(() => requirePreprocessedScanImage(Uint8List(0)), throwsA(isA<AiVisionException>()));
      final ok = Uint8List.fromList([1, 2, 3]);
      expect(requirePreprocessedScanImage(ok), ok);
      // 손상된 바이트는 전처리 자체가 null
      expect(preprocessScanImage(Uint8List.fromList([9, 9, 9, 9])), isNull);
      // 실제 사진 선택기 코드도 requirePreprocessedScanImage로 차단한다
      final src = File('lib/core/ai_vision_client.dart').readAsStringSync();
      expect(src, contains('requirePreprocessedScanImage(processed)'));
      expect(src, contains('request.followRedirects = false'));
    });

    test('buildLocalHealthUrl — 쿼리(?)/해시(#) 제거 후 /health 부착', () {
      expect(
        buildLocalHealthUrl('https://xxxx.onrender.com/v1/chat/completions?api_key=abc#frag'),
        'https://xxxx.onrender.com/health',
      );
      expect(
        buildLocalHealthUrl('https://xxxx.onrender.com/v1?token=1'),
        'https://xxxx.onrender.com/health',
      );
      expect(
        buildLocalHealthUrl('http://192.168.0.10:11434/v1?x=1#y'),
        'http://192.168.0.10:11434/health',
      );
    });

    test('isPrivateOrLocalHost — 169.254 메타데이터 대역 · 0.0.0.0 · 끝점 호스트 안전 처리', () {
      expect(isPrivateOrLocalHost('169.254.169.254'), isFalse);
      expect(isPrivateOrLocalHost('169.254.1.2'), isFalse);
      expect(isPrivateOrLocalHost('0.0.0.0'), isFalse);
      expect(isPrivateOrLocalHost('127.0.0.1.'), isTrue);
      expect(isPrivateOrLocalHost('localhost.'), isTrue);
      expect(isPrivateOrLocalHost('127.0.0.1'), isTrue);
    });

    test('localApiKey + http:// 평문 전송 시 UI 경고 문구 노출', () {
      const plain = AiSettings(
        provider: AiProvider.localOpenAi,
        localUrl: 'http://192.168.0.10:11434/v1',
        localModel: 'qwen2.5-vl',
        localApiKey: 'LOCAL_SECRET',
      );
      expect(plain.localApiKeyOverPlainHttp, isTrue);
      expect(plain.cardStatusLine, contains('경고: http 평문으로 API 키 전송'));
      const secure = AiSettings(
        provider: AiProvider.localOpenAi,
        localUrl: 'https://ai.internal/v1',
        localModel: 'qwen2.5-vl',
        localApiKey: 'LOCAL_SECRET',
      );
      expect(secure.localApiKeyOverPlainHttp, isFalse);
      expect(secure.cardStatusLine, isNot(contains('경고')));
      const noKey = AiSettings(
        provider: AiProvider.localOpenAi,
        localUrl: 'http://192.168.0.10:11434/v1',
        localModel: 'qwen2.5-vl',
      );
      expect(noKey.localApiKeyOverPlainHttp, isFalse);
    });

    test('buildAiRxPrompt — 미대조 barcode/QR 원문 추출 항목 제거', () {
      final rx = buildAiRxPrompt();
      expect(rx, isNot(contains('"barcode"')));
      expect(rx, isNot(contains('바코드·QR이 보이면 그 값 전체')));
      expect(rx, contains('바코드·QR 원문 등 개인정보는 절대 출력하지 않습니다'));
      expect(rx, contains('"drug_names"'));
    });
  });

  group('v2.29 버그·성능·UX — 성분 추출 · 단위 환산 · 재시도 완화', () {
    test('extractIngredientFromItemName — (수출용) 앞쪽 태그 괄호를 건너뛰고 실제 성분 괄호 추출', () {
      expect(
        extractIngredientFromItemName('타이레놀정500밀리그램(수출용)(아세트아미노펜)'),
        '아세트아미노펜',
      );
      expect(
        extractIngredientFromItemName('가나다정10밀리그램(수출용/내수용)(성분명)'),
        '성분명',
      );
      expect(extractIngredientFromItemName('페라트라정2.5밀리그램(레트로졸)'), '레트로졸');
      expect(extractIngredientFromItemName('성분없음정10밀리그램'), '');
      expect(extractIngredientFromItemName('이름정10밀리그램(10밀리그램)'), '10밀리그램');
    });

    test('doseTokensOf — 0.5mg == 500mcg · 1g == 1000mg 기본 단위 환산', () {
      expect(doseTokensOf('0.5mg'), doseTokensOf('500mcg'));
      expect(doseTokensOf('0.5mg'), contains('0.5mg'));
      expect(doseTokensOf('500mcg'), contains('0.5mg'));
      expect(doseTokensOf('1g'), doseTokensOf('1000mg'));
      expect(doseTokensOf('1g'), contains('1000mg'));
      expect(doseTokensOf('16/12.5밀리그램'), ['16mg', '12.5mg']);
      // 처방전·DB 이름 대조에도 같은 기준 적용
      final synth = [_pill(name: '테스트정0.5밀리그램(성분)')];
      final byMicro = searchDrugNameMatch(synth, '테스트정 500mcg');
      expect(byMicro.totalCount, 1);
      expect(byMicro.items.first.itemName, '테스트정0.5밀리그램(성분)');
    });

    test('중계 서버 재시도 타임아웃 완화 — 1차 45s · 재시도 30s · HTML 안내 페이지도 재시도', () async {
      final c = HttpAiVisionClient();
      expect(c.timeout, const Duration(seconds: 45));
      expect(c.retryTimeout, const Duration(seconds: 30));
      expect(c.timeout + c.retryTimeout + c.gatewayRetryDelay, lessThan(const Duration(seconds: 123)));

      // 200 HTML 안내 페이지도 1회 재시도
      var calls = 0;
      final retried = HttpAiVisionClient(
        gatewayRetryDelay: Duration.zero,
        httpSender: (uri, body, headers) async {
          calls++;
          if (calls == 1) return const AiHttpReply(200, '<!DOCTYPE html><html><body>waking up</body></html>');
          return AiHttpReply(
            200,
            jsonEncode({
              'choices': [
                {
                  'message': {'role': 'assistant', 'content': '{"drug_names":["타이레놀정500밀리그램"]}'},
                },
              ],
            }),
          );
        },
      );
      const local = AiSettings(
        provider: AiProvider.localOpenAi,
        localUrl: 'http://10.0.0.5:8000/v1',
        localModel: 'test-model',
      );
      final res = await retried.analyzePrescription(local, Uint8List.fromList([1]));
      expect(calls, 2);
      expect(res.drugNames, ['타이레놀정500밀리그램']);

      // 504 HTML 은 재시도 없이 안내
      var calls504 = 0;
      final noRetry = HttpAiVisionClient(
        gatewayRetryDelay: Duration.zero,
        httpSender: (uri, body, headers) async {
          calls504++;
          return const AiHttpReply(504, '<!DOCTYPE html><html><body>Gateway Timeout</body></html>');
        },
      );
      await expectLater(
        () => noRetry.analyzePrescription(local, Uint8List.fromList([1])),
        throwsA(isA<AiVisionException>()),
      );
      expect(calls504, 1);
    });

    test('extractIngredientFromItemName · AppPalette.lerp 정상 보간', () {
      final mid = AppPalette.light.lerp(AppPalette.dark, 0.5);
      expect(mid, isA<AppPalette>());
      final lightInk = AppPalette.light.ink;
      final darkInk = AppPalette.dark.ink;
      final expected = Color.lerp(lightInk, darkInk, 0.5);
      expect(mid.ink, expected, reason: 'Color.lerp 정상 보간 (단계 전환 아님)');
    });

    test('guideline_tab 변경 이력 제목 appVersion 연동 · home_screen 준비 문구 정리', () {
      final guideline = File('lib/screens/guideline_tab.dart').readAsStringSync();
      expect(guideline, contains(r'업데이트 이력 (v1.0 ~ $appVersion)'));
      expect(guideline, contains(r"'v1.0 ~ $appVersion 주요 변경사항'"));
      final home = File('lib/screens/home_screen.dart').readAsStringSync();
      expect(home, isNot(contains('AI 사진 스캔 준비')));
      expect(home, isNot(contains('처방전 분석 준비')));
      expect(home, contains('AI 사진 스캔'));
      expect(home, contains('AI 처방전 판독'));
    });
  });

  group('v2.29 처방전 가림 미리보기 — BoxFit.contain 원본 비율 일치', () {
    testWidgets('가로로 매우 긴 사진(5:1)도 비율을 자르지 않고 BoxFit.contain으로 표시 · 가림 경계 일치', (tester) async {
      // 500x100 PNG (비율 5.0 — 기존 clamp 상한 2.4였다면 잘려 보였음)
      final wide = img.Image(width: 500, height: 100);
      img.fill(wide, color: img.ColorRgb8(255, 255, 255));
      final widePng = Uint8List.fromList(img.encodePng(wide));

      final client = _FakeAiClient();
      final picker = _FakePicker()..image = ScanImage(bytes: widePng, mimeType: 'image/png', name: 'wide.png');
      final settingsStore = AiSettingsStore(
        file: File('${Directory.systemTemp.path}/pillscan_v229_ai_settings2_${DateTime.now().microsecondsSinceEpoch}.json'),
      );
      await settingsStore.save(const AiSettings(geminiApiKey: 'TEST_KEY'));

      tester.view.physicalSize = const Size(412, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        AiScope(
          store: settingsStore,
          client: client,
          picker: picker,
          child: BookmarkScope(
            store: BookmarkStore(backupFile: File('${Directory.systemTemp.path}/v229_bm2.json')),
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: buildAppTheme(Brightness.light),
              home: AppShell(
                db: const <PillItem>[],
                initialTab: AppTab.prescription,
                isDark: false,
                onToggleDark: (_) {},
                onGoHome: () {},
              ),
            ),
          ),
        ),
      );
      await _settle(tester, 300);

      await tester.ensureVisible(find.byKey(const Key('rx-ai-gallery')));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(find.byKey(const Key('rx-ai-gallery')));
      await _pumpUntil(tester, () => find.byKey(const Key('rx-live-preview-image')).evaluate().isNotEmpty);
      await _settle(tester, 200);

      final imgWidget = tester.widget<Image>(find.byKey(const Key('rx-live-preview-image')));
      expect(imgWidget.fit, BoxFit.contain, reason: 'v2.29: BoxFit.cover 제거 → 원본 전체 비율 표시');
      final aspectWidget = tester.widget<AspectRatio>(
        find.ancestor(of: find.byKey(const Key('rx-live-preview-image')), matching: find.byType(AspectRatio)).first,
      );
      expect(aspectWidget.aspectRatio, closeTo(5.0, 0.01), reason: 'clamp(0.45, 2.4)로 비율을 자르지 않는다');

      final previewSize = tester.getSize(find.byKey(const Key('rx-live-preview-image')));
      expect(previewSize.width / previewSize.height, closeTo(5.0, 0.05));
      final overlaySize = tester.getSize(find.byKey(const Key('rx-live-mask-overlay')));
      expect(overlaySize.height, closeTo(previewSize.height * 0.20, 1.0));
      final previewTopLeft = tester.getTopLeft(find.byKey(const Key('rx-live-preview-image')));
      final boundaryTopLeft = tester.getTopLeft(find.byKey(const Key('rx-live-mask-boundary')));
      expect(boundaryTopLeft.dy - previewTopLeft.dy, closeTo(previewSize.height * 0.20, 2.0));
      expect(tester.takeException(), isNull);
    });

    test('scan_tab 소스 — BoxFit.cover 제거 · BoxFit.contain · clamp 제거', () {
      final src = File('lib/screens/scan_tab.dart').readAsStringSync();
      expect(src, contains('fit: BoxFit.contain'));
      expect(src, isNot(contains('fit: BoxFit.cover')));
      expect(src, isNot(contains('.clamp(0.45, 2.4)')));
      expect(src, contains("mime = 'image/jpeg'"));
      expect(src, contains('rx-mask-zero-confirm-dialog'));
    });
  });
}
