// 119 약물스캔 — v2.30 안드로이드 네이티브 보안 완성 + v2.30.2 R8 실행 크래시 긴급 복구 테스트
// · network_security_config: base-config 평문 HTTP 기본 차단 · 중복 하위 도메인 정리
// · AndroidManifest: https VIEW queries · 기존 백업 차단·최소 권한 유지
// · build.gradle.kts: v2.30.2 R8 비활성화(isMinifyEnabled=false · isShrinkResources=false ·
//   R8 disabled due to startup crash on device in v2.30) · 릴리스 서명 키(key.properties/환경변수) 연동·폴백 경고
// · proguard-rules.pro: ML Kit·vibration·image_picker·url_launcher·Flutter embedding keep 규칙(향후 R8 재도전용 보관)
// · 로컬 AI 서버 추론(thinking) 끄기: chat_template_kwargs.enable_thinking = false
// · 버전 2.30.2+233 · appVersion v2.30.2 · changelog 44개 · .gitignore 비밀값 차단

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

  group('v2.30 build.gradle.kts — v2.30.2 R8 비활성화 · 릴리스 서명 키 연동/폴백', () {
    final gradle = File('android/app/build.gradle.kts').readAsStringSync();

    test('buildTypes.release — v2.30.2 크래시 복구: isMinifyEnabled = false · isShrinkResources = false', () {
      final releaseStart = gradle.indexOf('release {');
      expect(releaseStart, greaterThanOrEqualTo(0));
      final releaseBlock = gradle.substring(releaseStart, gradle.indexOf('proguardFiles', releaseStart));
      expect(releaseBlock, contains('isMinifyEnabled = false'));
      expect(releaseBlock, contains('isShrinkResources = false'));
      expect(releaseBlock, isNot(contains('isMinifyEnabled = true')));
      expect(releaseBlock, isNot(contains('isShrinkResources = true')));
      expect(releaseBlock, contains('R8 disabled due to startup crash on device in v2.30'));
      // 향후 R8 재도전용 proguard 규칙 파일 참조는 그대로 보관
      expect(releaseBlock, contains('proguard-rules.pro'));
      expect(File('android/app/proguard-rules.pro').existsSync(), isTrue);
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
      // 미사용 Play Core 지연 컴포넌트 선택 클래스 누락 경고 억제 (R8 빌드 실패 방지)
      expect(rules, contains('-dontwarn com.google.android.play.core.**'));
    });
  });

  group('v2.30 build-apk.yml — 현재 CI 빌드 경로 유지', () {
    final workflow = File('../.github/workflows/build-apk.yml').readAsStringSync();

    test('analyze lib · flutter test · release APK 빌드 · APK 아티팩트 업로드 유지', () {
      expect(workflow, contains('flutter analyze lib'));
      expect(workflow, contains('flutter test --concurrency=1'));
      expect(workflow, contains('flutter build apk --release'));
      expect(workflow, contains('name: 119-drugscan-apk'));
      expect(workflow, contains('path: mobile/build/app/outputs/flutter-apk/app-release.apk'));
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

  group('v2.30 버전 · 릴리스 노트 · v2.30.2 핫픽스', () {
    test('pubspec.yaml — version 2.30.2+233 · description (v2.30.2)', () {
      final pubspec = File('pubspec.yaml').readAsStringSync();
      expect(pubspec, contains('version: 2.30.2+233'));
      expect(pubspec, contains('(v2.30.2)'));
      expect(pubspec, contains('version: 2.30.2+233'));
    });

    test('appVersion v2.30.2 · appChangelog 44개 · 최상단 v2.30.2 요약 · [1] v2.30.1 핫픽스 · [2] v2.30 요약', () {
      expect(appVersion, 'v2.30.2');
      expect(appChangelog.length, 44);
      expect(appChangelog.first.version, 'v2.30.2');
      expect(appChangelog.first.summary, contains('실전 오독 안전장치 보강'));
      expect(appChangelog.first.summary, contains('뒤집어서 반대면(뒷면) 촬영 안내 배지'));
      expect(appChangelog[1].version, 'v2.30.1');
      expect(appChangelog[1].summary, contains('v2.30 실행 크래시 긴급 복구'));
      expect(appChangelog[1].summary, contains('isMinifyEnabled·isShrinkResources'));
      expect(appChangelog[1].summary, contains('안드로이드 네이티브 보안 강화'));
      expect(appChangelog[1].summary, contains('enable_thinking false'));
      expect(appChangelog[2].version, 'v2.30');
      expect(appChangelog[2].summary, contains('안드로이드 네이티브 보안 강화'));
      expect(appChangelog[2].summary, contains('평문 HTTP 기본 차단'));
      expect(appChangelog[2].summary, contains('R8 코드 축소'));
      expect(appChangelog[2].summary, contains('chat_template_kwargs'));
      expect(appChangelog[2].summary, contains('enable_thinking false'));
      expect(appChangelog[2].summary, contains('릴리스 전용 서명 키'));
      expect(appChangelog[3].version, 'v2.29.1');
      expect(appChangelog.last.version, 'v1.0');
      for (final e in appChangelog) {
        expect(e.summary.contains('`'), isFalse, reason: '${e.version} 요약에 백틱 금지');
      }
    });
  });
}
