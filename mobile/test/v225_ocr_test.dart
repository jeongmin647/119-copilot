// 119 약물스캔 — v2.25 온디바이스 OCR 교차검증 버전 · 릴리스 노트 · 로컬 처리 단위 테스트

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../lib/core/guidelines_data.dart';
import '../lib/core/imprint_ocr.dart';

void main() {
  group('v2.25 버전 · 의존성 · 릴리스 노트', () {
    test('pubspec.yaml — version 2.27.0+227 · google_mlkit_text_recognition ^1.0.3', () {
      final pubspec = File('pubspec.yaml').readAsStringSync();
      expect(pubspec, contains('version: 2.27.0+227'));
      expect(pubspec, contains('(v2.27)'));
      expect(pubspec, contains('google_mlkit_text_recognition: ^1.0.3'));
    });

    test('appVersion v2.27 · changelog 최상단 v2.27 · v2.25 항목에 OCR 내용 유지 · v2.24는 OCR을 주장하지 않는다', () {
      expect(appVersion, 'v2.27');
      expect(appChangelog.length, 38);
      expect(appChangelog.first.version, 'v2.27');
      expect(appChangelog.first.summary, contains('약품명 검색 탭에도 영문 약자(A~Z)·한글 표기 자동 변환 적용 — pms 검색 시 피엠에스 조회'));

      final byVersion = {for (final e in appChangelog) e.version: e.summary};
      expect(byVersion['v2.25'], contains('온디바이스 OCR 교차검증'));
      expect(byVersion['v2.25'], contains('주황 경고'));
      expect(byVersion['v2.25'], contains('기기 밖으로 보내지 않음'));
      expect(byVersion['v2.24'], isNot(contains('OCR')));
      expect(byVersion['v2.24'], contains('후보 2열 그리드·상태 라벨 3종'));
    });

    test('ProGuard 규칙 파일 존재 · build.gradle.kts가 참조', () {
      final proguard = File('android/app/proguard-rules.pro');
      expect(proguard.existsSync(), isTrue);
      final rules = proguard.readAsStringSync();
      expect(rules, contains('com.google.mlkit.vision.text.chinese'));
      expect(rules, contains('com.google.mlkit.vision.text.korean'));
      final gradle = File('android/app/build.gradle.kts').readAsStringSync();
      expect(gradle, contains('proguard-rules.pro'));
    });
  });

  group('v2.25 온디바이스 OCR 교차검증 로직', () {
    test('crossCheckImprintOcr — 다르면 경고 문구 · 같으면 통과 · 비면 null', () {
      final mismatch = crossCheckImprintOcr(ocrText: 'NVR', aiFrontImprint: 'HVR');
      expect(mismatch, isNotNull);
      expect(mismatch!.mismatch, isTrue);
      expect(mismatch.deviceImprint, 'NVR');
      expect(mismatch.aiImprint, 'HVR');
      expect(mismatch.warning, '기기 판독: NVR / AI 판독: HVR');

      final same = crossCheckImprintOcr(ocrText: 'HVR', aiFrontImprint: 'HVR');
      expect(same, isNotNull);
      expect(same!.mismatch, isFalse);

      final backMatch = crossCheckImprintOcr(ocrText: '1171', aiFrontImprint: '75', aiBackImprint: '1171');
      expect(backMatch!.mismatch, isFalse);

      expect(crossCheckImprintOcr(ocrText: 'HVR', aiFrontImprint: ''), isNull);
      expect(crossCheckImprintOcr(ocrText: '', aiFrontImprint: 'HVR'), isNull);
    });

    test('ocrImprintTokens — 한국어·기호 제외 · 영숫자 토큰만 · 글자+숫자 혼합 우선', () {
      expect(ocrImprintTokens('119 약물 HVR 1171'), containsAll(['119', 'HVR', '1171']));
      expect(ocrImprintTokens('약물 각인 HVR'), isNot(contains('약물')));
      final tokens = ocrImprintTokens('AB 12 H3 1234');
      expect(tokens.first, 'H3');
      expect(tokens, isNot(contains('A')));
      expect(ocrImprintTokens('  , . '), isEmpty);
    });

    test('imprint_ocr.dart — ML Kit 라틴 문자만 사용 · 네트워크/서버 클라이언트 import 없음 (사진은 기기 안에서만)', () {
      final src = File('lib/core/imprint_ocr.dart').readAsStringSync();
      expect(src, contains('TextRecognitionScript.latin'));
      expect(src, isNot(contains('package:http')));
      expect(src, isNot(contains('ai_vision_client.dart')));
      expect(src, contains('await tmp.delete()'), reason: '임시 파일은 처리 후 삭제');
    });
  });
}
