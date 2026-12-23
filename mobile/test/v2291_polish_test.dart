// 119 약물스캔 — v2.29.1 제미나이 재검사 마이크로 버그 마무리 테스트
//  · 같은 길이 각인 1글자 치환(NVR ↔ HVR) 유사도 4점 · 다중 스캔 유사도 정합
//  · 스킴 없는 사설 IP(`192.168.0.10:11434`)도 http:// 평문 API 키 경고
//  · 처방전 가림 JPEG 변환 bytesOffset 명시
//  · 초저용량 mcg 정밀도(0.25mcg ↔ 0.3mcg 반올림 충돌 방지)
//  · 로컬 AI 요청 max_tokens 4096 · 추론 태그 제거 파싱
//  · AI 설정 저장 전 서버 주소·모델명 사전 검증

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/core/ai_db_match.dart';
import '../lib/core/ai_settings_store.dart';
import '../lib/core/ai_vision_client.dart';
import '../lib/core/pill_engine.dart';
import '../lib/widgets/ai_settings_sheet.dart';

String _thinkBlock(String inner) => '<' + 'think>' + inner + '<' + '/think>';

Future<void> _pumpSheet(WidgetTester tester, AiSettingsStore store) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: ElevatedButton(
              key: const Key('open-ai-settings'),
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => Scaffold(body: AiSettingsSheet(store: store)),
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.byKey(const Key('open-ai-settings')));
  await tester.pumpAndSettle();
  expect(find.byKey(const Key('ai-settings-sheet')), findsOneWidget);
}

Future<void> _tapSave(WidgetTester tester) async {
  final save = find.byKey(const Key('ai-settings-save'));
  await tester.ensureVisible(save);
  await tester.pump();
  await tester.tap(save);
  await tester.pumpAndSettle();
}

AiSettingsStore _tempStore(String name) {
  final dir = Directory.systemTemp.createTempSync('v2291_ai_');
  addTearDown(() {
    try {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    } catch (_) {}
  });
  return AiSettingsStore(file: File('${dir.path}/$name.json'));
}

void main() {
  group('v2.29.1 각인 유사도 — 같은 길이 1글자 치환 4점', () {
    test('NVR vs HVR = 4점 · 같은 길이 2글자 차이 = 0점 · 길이 차 1 투포인터 4점', () {
      expect(imprintAlignmentSimilarityForTest('NVR', 'HVR'), 4);
      expect(imprintAlignmentSimilarityForTest('nvr', 'hvr'), 4, reason: '대소문자 정규화');
      expect(imprintAlignmentSimilarityForTest('NVR', 'NVR'), 10);
      expect(imprintAlignmentSimilarityForTest('NVR', 'NVRA'), 5, reason: '포함 관계');
      expect(imprintAlignmentSimilarityForTest('HVR', 'HXVR'), 4, reason: '길이 차 1 · 삽입 1글자');
      expect(imprintAlignmentSimilarityForTest('NVR', 'HVRR'), 0, reason: '1글자 초과 차이');
      expect(imprintAlignmentSimilarityForTest('NVR', 'XXR'), 0, reason: '같은 길이 2글자 차이');
    });

    test('mergeMultiReadings — NVR/HVR 1글자 치환 알약을 유사도로 짝지어 다수결한다', () {
      const a = AiPillGuess(frontImprint: 'NVR', color: '분홍', shape: '원형', form: '정제', name: 'A');
      const b = AiPillGuess(frontImprint: 'ZZ99', color: '분홍', shape: '원형', form: '정제', name: 'A');
      const c = AiPillGuess(frontImprint: 'HVR', color: '분홍', shape: '원형', form: '정제', name: 'A');
      final merged = mergeMultiReadings(const [
        AiMultiPillResult(pills: [a, b]),
        AiMultiPillResult(pills: [b, c]),
        AiMultiPillResult(pills: [c, b]),
      ]);
      expect(merged.pills.length, 2);
      expect(merged.pills[0].frontImprint, 'HVR', reason: 'NVR·HVR을 한 알약으로 묶어 HVR 2표');
      expect(merged.pills[1].frontImprint, 'ZZ99');
    });

    test('findAutoCorrectedImprintMatch — 최종 후보 재검색(헛스캔) 제거', () {
      final src = File('lib/core/ai_db_match.dart').readAsStringSync();
      expect(src, isNot(contains('final finalRes = searchLocalPillDb(')));
      expect(src, contains('return best;'));
    });
  });

  group('v2.29.1 평문 HTTP API 키 경고 — 스킴 없는 사설 IP도 차단', () {
    test('AiSettings.localApiKeyOverPlainHttp — normalizeLocalChatUrl 기준 판정', () {
      const schemeless = AiSettings(
        provider: AiProvider.localOpenAi,
        localUrl: '192.168.0.10:11434',
        localModel: 'qwen2.5-vl',
        localApiKey: 'LOCAL_SECRET',
      );
      expect(normalizeLocalChatUrl(schemeless.localUrl).toLowerCase(), startsWith('http://'));
      expect(schemeless.localApiKeyOverPlainHttp, isTrue, reason: 'http://가 자동 보정되어 평문 전송');
      expect(schemeless.cardStatusLine, contains('경고: http 평문으로 API 키 전송'));

      const externalSchemeless = AiSettings(
        provider: AiProvider.localOpenAi,
        localUrl: 'ai.example.com/v1',
        localModel: 'qwen2.5-vl',
        localApiKey: 'LOCAL_SECRET',
      );
      expect(normalizeLocalChatUrl(externalSchemeless.localUrl).toLowerCase(), startsWith('https://'));
      expect(externalSchemeless.localApiKeyOverPlainHttp, isFalse);

      const secure = AiSettings(
        provider: AiProvider.localOpenAi,
        localUrl: 'https://ai.internal/v1',
        localModel: 'qwen2.5-vl',
        localApiKey: 'LOCAL_SECRET',
      );
      expect(secure.localApiKeyOverPlainHttp, isFalse);
    });

    testWidgets('설정 시트 — 192.168.0.10:11434 + API 키 입력 시 평문 경고 문구 노출', (tester) async {
      final store = _tempStore('plain_warning');
      await _pumpSheet(tester, store);
      await tester.tap(find.byKey(const Key('ai-mode-local')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('ai-local-url')), '192.168.0.10:11434');
      await tester.enterText(find.byKey(const Key('ai-local-key')), 'LOCAL_SECRET');
      await tester.pump();
      expect(find.byKey(const Key('ai-local-key-http-warning')), findsOneWidget);

      await tester.enterText(find.byKey(const Key('ai-local-url')), 'https://ai.internal/v1');
      await tester.pump();
      expect(find.byKey(const Key('ai-local-key-http-warning')), findsNothing);
    });
  });

  group('v2.29.1 가림 JPEG 변환 bytesOffset · mcg 정밀도', () {
    test('_encodeRgbaToJpeg — img.Image.fromBytes에 bytesOffset: rgba.offsetInBytes 명시', () {
      final src = File('lib/screens/scan_tab.dart').readAsStringSync();
      final start = src.indexOf('Uint8List _encodeRgbaToJpeg(');
      expect(start, greaterThan(0));
      final block = src.substring(start, start + 400);
      expect(block, contains('bytesOffset: rgba.offsetInBytes'));
    });

    test('doseTokensOf — 0.25mcg와 0.3mcg가 반올림으로 충돌하지 않는다', () {
      final a = doseTokensOf('0.25mcg');
      final b = doseTokensOf('0.3mcg');
      expect(a, ['0.00025mg']);
      expect(b, ['0.0003mg']);
      expect(a, isNot(equals(b)));
    });

    test('doseTokensOf — 500mcg == 0.5mg · 1g == 1000mg 단위 정규화 유지', () {
      expect(doseTokensOf('500mcg'), doseTokensOf('0.5mg'));
      expect(doseTokensOf('500mcg'), ['0.5mg']);
      expect(doseTokensOf('1g'), doseTokensOf('1000mg'));
      expect(doseTokensOf('1g'), ['1000mg']);
    });
  });

  group('v2.29.1 다른 VLM 호환 — max_tokens 4096 · 추론 태그 제거', () {
    test('buildLocalChatRequestBody — max_tokens 4096 · stream false 유지', () {
      final body = buildLocalChatRequestBody(
        'qwen2.5-vl',
        'prompt',
        Uint8List.fromList([1, 2, 3]),
        'image/jpeg',
      );
      expect(body['max_tokens'], 4096);
      expect(body['stream'], isFalse);
      expect(body['model'], 'qwen2.5-vl');
    });

    test('extractAiJsonPayload — 추론 태그 블록을 제거하고 JSON 본문을 돌려준다', () {
      final raw = _thinkBlock('thinking {not json} 123') + '\n{"front_imprint":"75","back_imprint":"1171"}';
      expect(extractAiJsonPayload(raw), '{"front_imprint":"75","back_imprint":"1171"}');

      final fenced = _thinkBlock('reason') + '\n```json\n{"front_imprint":"NVR"}\n```';
      expect(extractAiJsonPayload(fenced), '{"front_imprint":"NVR"}');

      final upper = '<' + 'THINK>hidden<' + '/THINK>' + '{"a":1}';
      expect(extractAiJsonPayload(upper), '{"a":1}');

      final decoded = decodeAiJsonPayload(raw) as Map<String, dynamic>;
      expect(decoded['front_imprint'], '75');
    });

    test('buildLocalChatRequestBody — JSON 직렬화 가능 · max_tokens가 문자열에 반영', () {
      final body = buildLocalChatRequestBody('m', 'p', Uint8List.fromList([1]), 'image/jpeg');
      final encoded = jsonEncode(body);
      expect(encoded, contains('"max_tokens":4096'));
    });
  });

  group('v2.29.1 AI 설정 저장 전 사전 검증', () {
    testWidgets('로컬 모드 — 허용되지 않는 주소(http 외부 도메인 · ftp)는 저장을 막고 오류를 표시한다', (tester) async {
      final store = _tempStore('validate_local');
      await _pumpSheet(tester, store);
      await tester.tap(find.byKey(const Key('ai-mode-local')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('ai-local-url')), 'http://example.com/v1');
      await tester.enterText(find.byKey(const Key('ai-local-model')), 'qwen2.5-vl');
      await tester.pump();
      await _tapSave(tester);

      expect(find.byKey(const Key('ai-settings-sheet')), findsOneWidget, reason: '잘못된 주소면 시트가 닫히지 않는다');
      expect(find.byKey(const Key('ai-settings-error')), findsOneWidget);
      expect(find.textContaining('로컬 AI 서버 주소가 올바르지 않습니다'), findsOneWidget);
      expect(store.settings.provider, AiProvider.gemini, reason: '저장되지 않는다');

      await tester.enterText(find.byKey(const Key('ai-local-url')), 'ftp://192.168.0.10/v1');
      await tester.pump();
      await _tapSave(tester);
      expect(find.byKey(const Key('ai-settings-sheet')), findsOneWidget);
      expect(store.settings.provider, AiProvider.gemini);

      // 스킴 없는 사설 IP는 허용되어 저장된다
      await tester.enterText(find.byKey(const Key('ai-local-url')), '192.168.0.10:11434');
      await tester.pump();
      await _tapSave(tester);
      expect(find.byKey(const Key('ai-settings-sheet')), findsNothing);
      expect(store.settings.provider, AiProvider.localOpenAi);
      expect(store.settings.localUrl, '192.168.0.10:11434');
      expect(store.settings.localModel, 'qwen2.5-vl');
    });

    testWidgets('Gemini 모드 — 잘못된 모델명(경로 조작 문자)은 저장을 막고 오류를 표시한다', (tester) async {
      final store = _tempStore('validate_gemini');
      await _pumpSheet(tester, store);
      await tester.enterText(find.byKey(const Key('ai-gemini-key')), 'AIza-TEST-KEY');
      await tester.enterText(find.byKey(const Key('ai-gemini-model')), 'gemini/../evil?x=1');
      await tester.pump();
      await _tapSave(tester);

      expect(find.byKey(const Key('ai-settings-sheet')), findsOneWidget);
      expect(find.byKey(const Key('ai-settings-error')), findsOneWidget);
      expect(find.textContaining('모델명에 사용할 수 없는 문자가 있습니다'), findsOneWidget);
      expect(store.settings.geminiApiKey, isEmpty, reason: '저장되지 않는다');

      await tester.enterText(find.byKey(const Key('ai-gemini-model')), 'gemini-2.5-pro');
      await tester.pump();
      await _tapSave(tester);
      expect(find.byKey(const Key('ai-settings-sheet')), findsNothing);
      expect(store.settings.geminiApiKey, 'AIza-TEST-KEY');
      expect(store.settings.geminiModel, 'gemini-2.5-pro');
    });
  });

  group('v2.29.1 버전 · 릴리스 노트', () {
    test('pubspec.yaml — version 2.30.1+232 · description (v2.30.1)', () {
      final pubspec = File('pubspec.yaml').readAsStringSync();
      expect(pubspec, contains('version: 2.30.1+232'));
      expect(pubspec, contains('(v2.30.1)'));
    });
  });
}
