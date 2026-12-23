// 119 약물스캔 — 보안성검토 조치 회귀 테스트 (v2.26에 포함 · 이전 v2.25 위 보안 패치)
// · AndroidManifest 최소권한 · allowBackup 차단 · network_security_config 외부 HTTPS 강제
// · Streamlit CORS/XSRF · 에러 상세 숨김 · 사용 통계 전송 차단 · 외부 CDN 제거
// · API 키 · 토큰 마스킹 · 외부 http 주소 차단 · 식약처 이미지 도메인 제한 · AI 응답 크기/길이 제한

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import '../lib/core/ai_settings_store.dart';
import '../lib/core/ai_vision_client.dart';
import '../lib/core/security_utils.dart';

void main() {
  group('보안성검토 — AndroidManifest · network security config · 자동 백업 차단', () {
    test(
        'AndroidManifest.xml — 최소권한(INTERNET·VIBRATE·CAMERA) · allowBackup=false · NSC 적용',
        () {
      final manifest =
          File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
      expect(manifest, contains('android:allowBackup="false"'));
      expect(manifest, contains('android:fullBackupContent="false"'));
      expect(manifest,
          contains('android:dataExtractionRules="@xml/data_extraction_rules"'));
      expect(
          manifest,
          contains(
              'android:networkSecurityConfig="@xml/network_security_config"'));
      expect(manifest, contains('android:usesCleartextTraffic="false"'));
      expect(manifest, isNot(contains('android:usesCleartextTraffic="true"')));

      final perms = RegExp(r'<uses-permission android:name="([^"]+)"')
          .allMatches(manifest)
          .map((m) => m.group(1)!)
          .toList()
        ..sort();
      expect(perms, [
        'android.permission.CAMERA',
        'android.permission.INTERNET',
        'android.permission.VIBRATE',
      ]);
    });

    test('network_security_config.xml — 외부 도메인 평문 금지 · 시스템 신뢰 저장소', () {
      final xml =
          File('android/app/src/main/res/xml/network_security_config.xml')
              .readAsStringSync();
      expect(xml, contains('<network-security-config>'));
      expect(xml, contains('cleartextTrafficPermitted="false"'));
      for (final host in [
        'googleapis.com',
        'onrender.com',
        'streamlit.app',
        'mfds.go.kr',
        'health.kr'
      ]) {
        expect(xml, contains('<domain includeSubdomains="true">$host</domain>'),
            reason: '$host HTTPS 강제');
      }
      expect(xml, contains('<certificates src="system" />'));
    });

    test(
        'data_extraction_rules.xml — cloud-backup · device-transfer 모든 저장 영역 제외',
        () {
      final xml = File('android/app/src/main/res/xml/data_extraction_rules.xml')
          .readAsStringSync();
      expect(xml, contains('<cloud-backup>'));
      expect(xml, contains('<device-transfer>'));
      expect(
          RegExp(r'<exclude domain="file" path="\." />').allMatches(xml).length,
          greaterThanOrEqualTo(2));
    });
  });

  group('보안성검토 — Streamlit 웹앱 설정 · 오류 노출 · 외부 CDN', () {
    test('.streamlit/config.toml — CORS·XSRF 활성 · 에러 상세 숨김 · 사용 통계 전송 차단', () {
      final cfg = File('../.streamlit/config.toml').readAsStringSync();
      expect(cfg, contains('enableCORS = true'));
      expect(cfg, contains('enableXsrfProtection = true'));
      expect(cfg, contains('showErrorDetails = "none"'));
      expect(cfg, contains('gatherUsageStats = false'));
      expect(cfg, isNot(contains('enableCORS = false')));
      expect(cfg, isNot(contains('enableXsrfProtection = false')));
    });

    test('ui_components.py — 외부 CDN 폰트(@import jsdelivr) 제거', () {
      final ui = File('../ui_components.py').readAsStringSync();
      expect(ui, isNot(contains('cdn.jsdelivr.net')));
    });

    test('app.py — 예외 원문({e})을 사용자 화면에 직접 출력하지 않는다', () {
      final app = File('../app.py').readAsStringSync();
      expect(app, isNot(contains('st.error(f"알약 자동 판독 오류: {e}")')));
      expect(app, isNot(contains('st.error(f"약포지 · 여러 알 분리 분석 오류: {e}")')));
      expect(app, isNot(contains('st.error(f"후보 약품 판별 오류: {e}")')));
      expect(app, isNot(contains('st.error(f"처방전 자동 분석 오류: {e}")')));
      expect(app, contains('describe_ai_error(e)'));
    });

    test('requirements.txt — 미사용 requests 제거 · 검증 버전 고정', () {
      final req = File('../requirements.txt').readAsStringSync();
      expect(req, isNot(contains('requests')));
      expect(req, contains('streamlit=='));
      expect(req, contains('google-genai=='));
      expect(req, contains('Pillow=='));
    });
  });

  group('보안성검토 — 비밀값 마스킹 유틸(redactSecrets)', () {
    test('Gemini 키 · Bearer 토큰 · 쿼리 key= · 명시적 비밀값을 ***로 가린다', () {
      final masked = redactSecrets(
        'error: API key AIzaSyABCDEFGH1234567890 not valid '
        'url=https://x.test/v1?key=SECRET_QUERY_999 '
        'Authorization: Bearer LOCAL_TOKEN_123456 '
        'raw=MY_SETTING_SECRET',
        explicitSecrets: const ['MY_SETTING_SECRET'],
      );
      expect(masked, isNot(contains('AIzaSyABCDEFGH1234567890')));
      expect(masked, isNot(contains('SECRET_QUERY_999')));
      expect(masked, isNot(contains('LOCAL_TOKEN_123456')));
      expect(masked, isNot(contains('MY_SETTING_SECRET')));
      expect(masked, contains('***'));
    });

    test('일반 오류 문구 · 한국어 안내는 훼손하지 않는다', () {
      expect(
        redactSecrets('AI 서버가 일시적으로 응답하지 않습니다(HTTP 502). 잠시 후 다시 시도해 주세요.'),
        'AI 서버가 일시적으로 응답하지 않습니다(HTTP 502). 잠시 후 다시 시도해 주세요.',
      );
    });

    test('제어문자 · 과도한 길이를 정리한다', () {
      final out = redactSecrets('a\u0000b\nc${'x' * 500}', max: 40);
      expect(out, isNot(contains('\u0000')));
      expect(out, isNot(contains('\n')));
      expect(out.length, lessThanOrEqualTo(41));
    });
  });

  group('보안성검토 — 외부 통신 주소 검증 (외부 HTTPS 강제 · 사설 IP만 http 예외)', () {
    test('isPrivateOrLocalHost — RFC1918 · 루프백 · 링크로컬 · IPv6 ULA만 허용', () {
      for (final h in [
        '192.168.0.10',
        '10.0.0.5',
        '172.16.0.1',
        '172.31.255.254',
        '127.0.0.1',
        '127.0.0.1.',
        'localhost.',
        'localhost',
        'printer.local',
        '::1',
        'fd00::1'
      ]) {
        expect(isPrivateOrLocalHost(h), isTrue, reason: h);
      }
      for (final h in [
        'example.com',
        '8.8.8.8',
        '172.32.0.1',
        '192.169.0.1',
        '169.254.1.2',
        '169.254.169.254',
        '0.0.0.0',
        'nedrug.mfds.go.kr',
        ''
      ]) {
        expect(isPrivateOrLocalHost(h), isFalse, reason: h);
      }
    });

    test('isAllowedHttpEndpoint — 공인 도메인 http 거부 · https 허용 · 사설 http 허용', () {
      expect(
          isAllowedHttpEndpoint(
              Uri.parse('https://generativelanguage.googleapis.com/v1')),
          isTrue);
      expect(
          isAllowedHttpEndpoint(
              Uri.parse('https://xxxx.onrender.com/v1/chat/completions')),
          isTrue);
      expect(
          isAllowedHttpEndpoint(
              Uri.parse('http://192.168.0.10:11434/v1/chat/completions')),
          isTrue);
      expect(isAllowedHttpEndpoint(Uri.parse('http://10.0.0.5:8000/pills/vl')),
          isTrue);
      expect(
          isAllowedHttpEndpoint(
              Uri.parse('http://example.com/v1/chat/completions')),
          isFalse);
      expect(
          isAllowedHttpEndpoint(
              Uri.parse('http://xxxx.onrender.com/v1/chat/completions')),
          isFalse);
      expect(
          isAllowedHttpEndpoint(Uri.parse('ftp://192.168.0.10/v1')), isFalse);
    });

    test('스킴 없는 외부 도메인은 https로 보정 · 사설 IP는 기존처럼 http로 보정', () {
      expect(normalizeLocalChatUrl('192.168.0.10:11434/v1'),
          'http://192.168.0.10:11434/v1/chat/completions');
      expect(normalizeLocalChatUrl('example.com/v1'),
          'https://example.com/v1/chat/completions');
      expect(buildLocalHealthUrl('192.168.0.10:11434/v1'),
          'http://192.168.0.10:11434/health');
      expect(
          buildLocalHealthUrl('example.com/v1'), 'https://example.com/health');
    });

    test('공인 도메인 http 로컬 서버 주소는 전송 전에 거부 (needsSettings)', () async {
      var sent = 0;
      final client = HttpAiVisionClient(
        httpSender: (uri, body, headers) async {
          sent++;
          return const AiHttpReply(200, '{}');
        },
      );
      const s = AiSettings(
        provider: AiProvider.localOpenAi,
        localUrl: 'http://example.com/v1/chat/completions',
        localModel: 'test-model',
      );
      await expectLater(
        () => client.analyzePrescription(s, Uint8List.fromList([1])),
        throwsA(isA<AiVisionException>()
            .having((e) => e.needsSettings, 'needsSettings', isTrue)),
      );
      expect(sent, 0, reason: '공인 도메인 평문 HTTP는 전송하지 않는다');
    });
  });

  group('보안성검토 — Gemini 모델명 검증 · 식약처 이미지 허용 도메인', () {
    test('buildGeminiEndpoint — 경로 조작 · 쿼리 주입 모델명은 기본 모델로 대체', () {
      final evil = buildGeminiEndpoint(
        const AiSettings(geminiApiKey: 'K', geminiModel: '../../evil?x=1'),
      );
      expect(evil.toString(),
          contains('/models/gemini-3.5-flash-lite:generateContent'));
      expect(evil.toString(), isNot(contains('key=')));
      expect(evil.toString(), isNot(contains('evil')));
      expect(validGeminiModelName('gemini-2.5-pro'), 'gemini-2.5-pro');
      expect(validGeminiModelName('models/gemini-2.5-pro'), 'gemini-2.5-pro');
      expect(validGeminiModelName('gemini-2.5 pro'), isNull);
      expect(validGeminiModelName('gemini/../x'), isNull);
    });

    test('isAllowedPillImageUrl — 식약처 공식 HTTPS 도메인만 허용', () {
      expect(
          isAllowedPillImageUrl(
              'https://nedrug.mfds.go.kr/pbp/cmn/itemImageDownload/123'),
          isTrue);
      expect(
          isAllowedPillImageUrl(
              'http://nedrug.mfds.go.kr/pbp/cmn/itemImageDownload/123'),
          isFalse);
      expect(
          isAllowedPillImageUrl(
              'https://nedrug.mfds.go.kr.evil.example/pill.png'),
          isFalse);
      expect(
          isAllowedPillImageUrl('https://example.invalid/pill.png'), isFalse);
      expect(isAllowedPillImageUrl(''), isFalse);
    });
  });

  group('보안성검토 — AI 응답 크기 · 필드 길이 · 키 노출 차단', () {
    test('2MB 초과 응답은 처리하지 않는다', () async {
      final huge = 'x' * (maxAiResponseBytes + 1);
      final client = HttpAiVisionClient(
        httpSender: (uri, body, headers) async => AiHttpReply(200, huge),
      );
      const s = AiSettings(
        provider: AiProvider.localOpenAi,
        localUrl: 'http://192.168.0.10:11434/v1/chat/completions',
        localModel: 'm',
      );
      await expectLater(
        () => client.analyzePrescription(s, Uint8List.fromList([1])),
        throwsA(isA<AiVisionException>()
            .having((e) => e.message, 'message', contains('너무 커'))),
      );
    });

    test('오류 응답 본문에 섞인 API 키를 화면 메시지에 노출하지 않는다', () async {
      final client = HttpAiVisionClient(
        httpSender: (uri, body, headers) async => const AiHttpReply(
          401,
          '{"error":{"message":"API key AIzaSECRETKEY1234567890 not valid (key=SECRET_QUERY)"}}',
        ),
      );
      await expectLater(
        () => client.analyzeSinglePill(
          const AiSettings(geminiApiKey: 'AIzaSECRETKEY1234567890'),
          Uint8List.fromList([1]),
        ),
        throwsA(isA<AiVisionException>().having(
          (e) => e.message,
          'message',
          allOf(isNot(contains('AIzaSECRETKEY1234567890')),
              isNot(contains('SECRET_QUERY')), contains('***')),
        )),
      );
    });

    test('AI 응답 문자열의 제어문자 제거 · 최대 길이 제한 (200자)', () {
      final longName = '가' * 500;
      final raw = jsonEncode({
        'rows': [
          {
            'name': longName,
            'ingredient': '성분\u0000명',
            'edi_code': '123456789'
          },
        ],
        'barcode': 'B' * 900,
      });
      final res = parseRxAiResponse(raw);
      expect(res.rows.single.name.length, lessThanOrEqualTo(200));
      expect(res.rows.single.ingredient, '성분 명');
      expect(res.rows.single.ediCode, '123456789');
      expect(res.barcode.length, lessThanOrEqualTo(512));
    });
  });
}
