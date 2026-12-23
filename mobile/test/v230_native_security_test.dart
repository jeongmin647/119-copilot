// 119 약물스캔 — v2.30 안드로이드 네이티브 보안 완성 테스트
// · network_security_config: base-config 평문 HTTP 기본 차단 · 중복 하위 도메인 정리
// · AndroidManifest: https VIEW queries · 기존 백업 차단·최소 권한 유지
// · build.gradle.kts: R8 코드 축소·리소스 축소 · 릴리스 서명 키(key.properties/환경변수) 연동·폴백 경고
// · proguard-rules.pro: ML Kit·vibration·image_picker·url_launcher·Flutter embedding keep 규칙
// · build-apk.yml: Secrets base64 디코딩·정리 · Dart 난독화(--obfuscate --split-debug-info) · debug-info 아티팩트
// · 버전 2.30.0+231 · appVersion v2.30 · changelog 42개 · .gitignore 비밀값 차단

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import '../lib/core/ai_vision_client.dart';
import '../lib/core/guidelines_data.dart';

void main() {
  group('v2.30 network_security_config — OS 차원 평문 HTTP 기본 차단', () {
    final xml = File(
      'android/app/src/main/res/xml/network_security_config.xml',
    ).readAsStringSync();

    test('base-config cleartextTrafficPermitted="false" (평문 HTTP 기본 차단)', () {
      expect(xml, contains('<base-config cleartextTrafficPermitted="false">'));
      expect(xml, isNot(contains('<base-config cleartextTrafficPermitted="true">')));
      expect(xml, contains('<certificates src="system" />'));
    });

    test('상위 도메인(includeSubdomains) 아래 중복 하위 도메인 제거', () {
      // googleapis.com · mfds.go.kr 상위 도메인이 이미 모든 하위 도메인을 포함한다.
      expect(
        xml,
        isNot(contains('<domain includeSubdomains="true">generativelanguage.googleapis.com</domain>')),
      );
      expect(
        xml,
        isNot(contains('<domain includeSubdomains="true">nedrug.mfds.go.kr</domain>')),
      );
      expect(xml, contains('<domain includeSubdomains="true">googleapis.com</domain>'));
      expect(xml, contains('<domain includeSubdomains="true">mfds.go.kr</domain>'));
    });

    test('외부 도메인 목록 유지 · 중복 없는 6개 도메인', () {
      final domains = RegExp(r'<domain includeSubdomains="true">([^<]+)</domain>')
          .allMatches(xml)
          .map((m) => m.group(1)!)
          .toList();
      expect(domains, [
        'googleapis.com',
        'onrender.com',
        'streamlit.app',
        'mfds.go.kr',
        'health.kr',
        'jsdelivr.net',
      ]);
      expect(domains.toSet().length, domains.length);
    });
  });

  group('v2.30 AndroidManifest — https VIEW queries · 기존 보안 설정 유지', () {
    final manifest =
        File('android/app/src/main/AndroidManifest.xml').readAsStringSync();

    test('<queries>에 https VIEW 인텐트 추가 (외부 브라우저 링크 호환)', () {
      final queriesStart = manifest.indexOf('<queries>');
      expect(queriesStart, greaterThanOrEqualTo(0));
      final queriesBlock = manifest.substring(queriesStart, manifest.indexOf('</queries>'));
      expect(queriesBlock, contains('android.intent.action.VIEW'));
      expect(queriesBlock, contains('android:scheme="https"'));
      // 기존 PROCESS_TEXT 조회는 그대로 유지
      expect(queriesBlock, contains('android.intent.action.PROCESS_TEXT'));
    });

    test('allowBackup=false · fullBackupContent=false · dataExtractionRules · 최소권한 유지', () {
      expect(manifest, contains('android:allowBackup="false"'));
      expect(manifest, contains('android:fullBackupContent="false"'));
      expect(manifest, contains('android:dataExtractionRules="@xml/data_extraction_rules"'));
      expect(manifest, contains('android:usesCleartextTraffic="false"'));
      expect(manifest, contains('android:networkSecurityConfig="@xml/network_security_config"'));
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
  });

  group('v2.30 build.gradle.kts — R8 활성화 · 릴리스 서명 키 연동/폴백', () {
    final gradle = File('android/app/build.gradle.kts').readAsStringSync();

    test('buildTypes.release — isMinifyEnabled = true · isShrinkResources = true', () {
      final releaseStart = gradle.indexOf('release {');
      expect(releaseStart, greaterThanOrEqualTo(0));
      final releaseBlock = gradle.substring(releaseStart, gradle.indexOf('proguardFiles', releaseStart));
      expect(releaseBlock, contains('isMinifyEnabled = true'));
      expect(releaseBlock, contains('isShrinkResources = true'));
    });

    test('key.properties 또는 환경변수 4종으로 release 서명 설정 구성', () {
      for (final env in [
        'RELEASE_KEYSTORE_PATH',
        'RELEASE_KEYSTORE_PASSWORD',
        'RELEASE_KEY_ALIAS',
        'RELEASE_KEY_PASSWORD',
      ]) {
        expect(gradle, contains(env), reason: '$env 환경변수 지원');
      }
      expect(gradle, contains('rootProject.file("key.properties")'));
      expect(gradle, contains('create("release")'));
      expect(gradle, contains('signingConfigs.getByName("release")'));
      expect(gradle, contains('storeFile = resolvedReleaseStoreFile'));
    });

    test('Secrets 미등록 시 fixedDebug 폴백 + 명확한 경고 로그', () {
      expect(
        gradle,
        contains('WARNING: RELEASE_KEYSTORE not configured; falling back to debug keystore'),
      );
      expect(gradle, contains('signingConfigs.getByName("fixedDebug")'));
      expect(gradle, contains('pillscan-debug.keystore'));
    });

    test('proguard-rules.pro — ML Kit · vibration · image_picker · url_launcher · Flutter keep', () {
      final rules = File('android/app/proguard-rules.pro').readAsStringSync();
      expect(rules, contains('-dontwarn com.google.mlkit.vision.text.chinese.**'));
      expect(rules, contains('-dontwarn com.google.mlkit.vision.text.korean.**'));
      expect(rules, contains('-keep class com.google.mlkit.vision.text.** { *; }'));
      expect(rules, contains('-keep class com.google_mlkit_text_recognition.** { *; }'));
      expect(rules, contains('-keep class com.benjaminabel.vibration.** { *; }'));
      expect(rules, contains('-keep class io.flutter.plugins.imagepicker.** { *; }'));
      expect(rules, contains('-keep class io.flutter.plugins.urllauncher.** { *; }'));
      expect(rules, contains('-keep class io.flutter.** { *; }'));
      expect(rules, contains('-keep class io.flutter.plugins.** { *; }'));
    });
  });

  group('v2.30 build-apk.yml — Secrets 주입 · Dart 난독화 · debug-info 아티팩트', () {
    final workflow = File('../.github/workflows/build-apk.yml').readAsStringSync();

    test('릴리즈 서명 Secrets 4종과 base64 디코딩 · 빌드 후 정리', () {
      for (final secret in [
        'secrets.RELEASE_KEYSTORE_BASE64',
        'secrets.RELEASE_KEYSTORE_PASSWORD',
        'secrets.RELEASE_KEY_ALIAS',
        'secrets.RELEASE_KEY_PASSWORD',
      ]) {
        expect(workflow, contains(secret), reason: '$secret 주입');
      }
      expect(workflow, contains('base64 --decode'));
      expect(workflow, contains('RELEASE_KEYSTORE_PATH'));
      expect(workflow, contains(r'rm -f "$RUNNER_TEMP/release-keystore.jks"'));
      // Secrets 미등록 시에도 통과해야 한다(조건부 실행)
      expect(workflow, contains("if: env.RELEASE_KEYSTORE_BASE64 != ''"));
    });

    test('flutter build apk --release --obfuscate --split-debug-info=build/debug-info', () {
      expect(
        workflow,
        contains('flutter build apk --release --obfuscate --split-debug-info=build/debug-info'),
      );
    });

    test('debug-info 심볼을 아티팩트로 보관 (git 제외 경로)', () {
      expect(workflow, contains('name: 119-drugscan-debug-info'));
      expect(workflow, contains('path: mobile/build/debug-info'));
      expect(workflow, contains('name: 119-drugscan-apk'));
    });
  });

  group('v2.30 .gitignore — 릴리즈 서명 키 비밀값 차단', () {
    final rootIgnore = File('../.gitignore').readAsStringSync();
    final androidIgnore = File('android/.gitignore').readAsStringSync();

    test('루트 .gitignore — key.properties · *.jks · *.keystore 차단 + 디버그 키 예외만 허용', () {
      expect(rootIgnore, contains('**/key.properties'));
      expect(rootIgnore, contains('*.jks'));
      expect(rootIgnore, contains('**/*.keystore'));
      expect(rootIgnore, contains('!mobile/android/app/pillscan-debug.keystore'));
    });

    test('android/.gitignore — key.properties · *.jks · *.keystore 차단 + 디버그 키 예외', () {
      expect(androidIgnore, contains('key.properties'));
      expect(androidIgnore, contains('**/*.jks'));
      expect(androidIgnore, contains('**/*.keystore'));
      expect(androidIgnore, contains('!app/pillscan-debug.keystore'));
    });
  });

  group('v2.30 로컬 AI 추론 끄기 (chat_template_kwargs)', () {
    test('buildLocalChatRequestBody — chat_template_kwargs.enable_thinking false 기본 포함', () {
      final body = buildLocalChatRequestBody(
        'qwen4',
        'prompt',
        Uint8List.fromList([1, 2, 3]),
        'image/jpeg',
      );
      expect(body['chat_template_kwargs'], isA<Map>());
      final kwargs = body['chat_template_kwargs'] as Map;
      expect(kwargs['enable_thinking'], isFalse);
      // Ollama 전용 최상위 think 키는 넣지 않는다(엄격 파서 400 방지)
      expect(body.containsKey('think'), isFalse);
      // 기존 요청 필드 유지
      expect(body['model'], 'qwen4');
      expect(body['max_tokens'], 4096);
      expect(body['stream'], isFalse);
      // JSON 직렬화 가능 + 값 반영
      final encoded = jsonEncode(body);
      expect(encoded, contains('"chat_template_kwargs":{"enable_thinking":false}'));
    });

    test('2장(앞면·뒷면) 요청에도 chat_template_kwargs 유지', () {
      final body = buildLocalChatRequestBody(
        'gemma4:31b',
        'prompt',
        Uint8List.fromList([1]),
        'image/jpeg',
        secondImageBytes: Uint8List.fromList([2]),
        secondMimeType: 'image/png',
      );
      expect((body['chat_template_kwargs'] as Map)['enable_thinking'], isFalse);
    });
  });

  group('v2.30 버전 · 릴리스 노트', () {
    test('pubspec.yaml — version 2.30.0+231 · description (v2.30)', () {
      final pubspec = File('pubspec.yaml').readAsStringSync();
      expect(pubspec, contains('version: 2.30.0+231'));
      expect(pubspec, contains('(v2.30)'));
      expect(pubspec, contains('version: 2.30.0+231'));
    });

    test('appVersion v2.30 · appChangelog 42개 · 최상단 v2.30 요약', () {
      expect(appVersion, 'v2.30');
      expect(appChangelog.length, 42);
      expect(appChangelog.first.version, 'v2.30');
      expect(appChangelog.first.summary, contains('안드로이드 네이티브 보안 강화'));
      expect(appChangelog.first.summary, contains('평문 HTTP 기본 차단'));
      expect(appChangelog.first.summary, contains('R8 코드 축소'));
      expect(appChangelog.first.summary, contains('릴리스 전용 서명 키'));
      expect(appChangelog.first.summary, contains('--obfuscate'));
      expect(appChangelog.first.summary, contains('chat_template_kwargs'));
      expect(appChangelog.first.summary, contains('enable_thinking false'));
      expect(appChangelog[1].version, 'v2.29.1');
      expect(appChangelog.last.version, 'v1.0');
      for (final e in appChangelog) {
        expect(e.summary.contains('`'), isFalse, reason: '${e.version} 요약에 백틱 금지');
      }
    });
  });
}
