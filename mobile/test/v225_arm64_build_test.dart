// 119 약물스캔 — v2.25 arm64-v8a 전용 경량 빌드 · 버전 · 릴리스 노트 · ABI 필터 단위 테스트

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../lib/core/guidelines_data.dart';

void main() {
  group('v2.25 arm64-v8a 경량 빌드 · 버전 · 릴리스 노트', () {
    test('pubspec.yaml — version 2.27.0+227 · description (v2.27) 유지', () {
      final pubspec = File('pubspec.yaml').readAsStringSync();
      expect(pubspec, contains('version: 2.27.0+227'));
      expect(pubspec, contains('(v2.27)'));
    });

    test('appVersion v2.27 · changelog 38개 · v2.25 항목에 OCR·arm64-v8a 용량 최적화 문구 유지', () {
      expect(appVersion, 'v2.27');
      expect(appChangelog.length, 38);
      expect(appChangelog.first.version, 'v2.27');
      expect(appChangelog.first.summary, contains('약품명 검색 탭에도 영문 약자(A~Z)·한글 표기 자동 변환 적용 — pms 검색 시 피엠에스 조회'));
      final byVersion = {for (final e in appChangelog) e.version: e.summary};
      expect(byVersion['v2.25'], contains('온디바이스 OCR 교차검증'));
      expect(byVersion['v2.25'], contains('arm64-v8a 전용 빌드로 APK 용량 최적화'));
    });
  });

  group('v2.25 Android arm64-v8a 전용 ABI 필터', () {
    test('build.gradle.kts defaultConfig — arm64-v8a만 abiFilters로 지정', () {
      final gradle = File('android/app/build.gradle.kts').readAsStringSync();
      expect(gradle, contains('ndk {'));
      expect(gradle, contains('abiFilters.clear()'), reason: 'Flutter 플러그인의 3-ABI 기본값을 비워야 한다');
      expect(gradle, contains('abiFilters.add("arm64-v8a")'));
      expect(gradle, isNot(contains('armeabi-v7a"')), reason: 'armeabi-v7a는 abiFilters에 넣지 않는다');
      expect(gradle, isNot(contains('x86_64"')), reason: 'x86_64는 abiFilters에 넣지 않는다');
      final start = gradle.indexOf('ndk {');
      final ndkBlock = gradle.substring(start, gradle.indexOf('}', start));
      expect(ndkBlock, contains('abiFilters.clear()'));
      expect(ndkBlock, contains('abiFilters.add("arm64-v8a")'));
    });

    test('고정 서명 키·R8 proguard 규칙 유지', () {
      final gradle = File('android/app/build.gradle.kts').readAsStringSync();
      expect(gradle, contains('pillscan-debug.keystore'));
      expect(gradle, contains('signingConfigs.getByName("fixedDebug")'));
      expect(
        gradle,
        contains('proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")'),
      );
      expect(File('android/app/proguard-rules.pro').existsSync(), isTrue);
      expect(File('android/app/pillscan-debug.keystore').existsSync(), isTrue);
    });
  });
}
