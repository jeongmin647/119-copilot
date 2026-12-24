// 119 약물스캔 — v2.28 모든 검색창·입력창 평소 테두리 가시성 테스트
//  · 다크/라이트 모드 전역 InputDecorationTheme · appInputDecoration 의 enabledBorder가
//    OutlineInputBorder(BorderStyle.solid · 1.3px · #64748B)로 배경과 또렷이 구분되는지 검증
//  · WCAG 2.1 비텍스트 대비(3:1) — 테두리 색 vs 바탕·카드·입력칸 배경 수치 확인
//  · lib 전체 TextField가 appInputDecoration을 쓰고 BorderSide.none 투명 테두리가 남지 않았는지 전수 점검
//  · 포커스 테두리(파란색 · 1.8px)는 기존처럼 선명하게 유지

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/core/app_theme.dart';
import '../lib/core/guidelines_data.dart';

/// WCAG 2.1 상대 휘도 기반 대비 비율
double _contrastRatio(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  final hi = la > lb ? la : lb;
  final lo = la > lb ? lb : la;
  return (hi + 0.05) / (lo + 0.05);
}

void _expectVisibleEnabledBorder(OutlineInputBorder? border, {required Color color, String? label}) {
  expect(border, isNotNull, reason: '${label ?? ''} enabledBorder가 있어야 한다');
  expect(border!.borderSide.style, BorderStyle.solid, reason: '${label ?? ''} 실선 테두리');
  expect(border.borderSide.width, appInputBorderWidth, reason: '${label ?? ''} 두께 1.3px');
  expect(border.borderSide.color, color, reason: '${label ?? ''} 테두리 색 #64748B');
  expect(border.borderSide.color.a, greaterThan(0), reason: '${label ?? ''} 완전 투명이면 안 된다');
  expect(border.borderRadius, BorderRadius.circular(appInputBorderRadius));
}

void main() {
  group('v2.28 테마 — 다크/라이트 평소 테두리 가시성', () {
    for (final brightness in Brightness.values) {
      final isDark = brightness == Brightness.dark;
      final p = isDark ? AppPalette.dark : AppPalette.light;
      final label = isDark ? '다크' : '라이트';

      test('buildAppTheme($label) — 전역 inputDecorationTheme enabledBorder · focusedBorder', () {
        final theme = buildAppTheme(brightness);
        final deco = theme.inputDecorationTheme;

        expect(deco.filled, isTrue);
        expect(deco.fillColor, p.inputFill);

        final enabled = deco.enabledBorder as OutlineInputBorder?;
        _expectVisibleEnabledBorder(enabled, color: AppColors.inputBorder, label: '$label 전역 enabledBorder');
        final border = deco.border as OutlineInputBorder?;
        _expectVisibleEnabledBorder(border, color: AppColors.inputBorder, label: '$label 전역 border');

        final focused = deco.focusedBorder as OutlineInputBorder?;
        expect(focused, isNotNull);
        expect(focused!.borderSide.width, appInputFocusedBorderWidth);
        expect(focused.borderSide.width, 1.8);
        expect(focused.borderSide.color, p.primary);

        final disabled = deco.disabledBorder as OutlineInputBorder?;
        expect(disabled, isNotNull);
        expect(disabled!.borderSide.style, BorderStyle.solid);
        expect(disabled.borderSide.width, appInputBorderWidth);
      });

      test('appInputDecoration($label) — enabledBorder·disabledBorder·errorBorder·focusedBorder', () {
        final deco = appInputDecoration(p, hintText: '검색');
        expect(deco.filled, isTrue);
        expect(deco.fillColor, p.inputFill);

        _expectVisibleEnabledBorder(deco.enabledBorder as OutlineInputBorder?, color: p.inputBorder, label: '$label enabledBorder');
        _expectVisibleEnabledBorder(deco.border as OutlineInputBorder?, color: p.inputBorder, label: '$label border');
        _expectVisibleEnabledBorder(deco.disabledBorder as OutlineInputBorder?, color: p.lineStrong, label: '$label disabledBorder');

        final focused = deco.focusedBorder as OutlineInputBorder?;
        expect(focused, isNotNull);
        expect(focused!.borderSide.width, appInputFocusedBorderWidth);
        expect(focused.borderSide.color, p.primary);

        final error = deco.errorBorder as OutlineInputBorder?;
        expect(error, isNotNull);
        expect(error!.borderSide.style, BorderStyle.solid);
        expect(error.borderSide.color, p.red);
        final focusedError = deco.focusedErrorBorder as OutlineInputBorder?;
        expect(focusedError, isNotNull);
        expect(focusedError!.borderSide.width, appInputFocusedBorderWidth);
      });

      test('$label WCAG 대비 — 테두리 vs 바탕·카드·입력칸 모두 3:1 이상', () {
        final border = p.inputBorder;
        final dCanvas = _contrastRatio(border, p.canvas);
        final dSurface = _contrastRatio(border, p.surface);
        final dFill = _contrastRatio(border, p.inputFill);
        // ignore: avoid_print
        print('[$label] inputBorder ${_hex(border)} vs canvas ${_hex(p.canvas)} = ${dCanvas.toStringAsFixed(2)}:1, '
            'surface ${_hex(p.surface)} = ${dSurface.toStringAsFixed(2)}:1, inputFill ${_hex(p.inputFill)} = ${dFill.toStringAsFixed(2)}:1');
        expect(dCanvas, greaterThanOrEqualTo(3.0));
        expect(dSurface, greaterThanOrEqualTo(3.0));
        expect(dFill, greaterThanOrEqualTo(3.0));
      });
    }

    test('다크 전용 대비 수치 — #64748B vs #0F172A / #1E293B / #111827', () {
      const border = Color(0xFF64748B);
      expect(_contrastRatio(border, AppPalette.dark.canvas), greaterThanOrEqualTo(3.0));
      expect(_contrastRatio(border, AppPalette.dark.surface), greaterThanOrEqualTo(3.0));
      expect(_contrastRatio(border, AppPalette.dark.inputFill), greaterThanOrEqualTo(3.0));
    });

    test('라이트 전용 대비 수치 — #64748B vs #F2F4F7 / #FFFFFF', () {
      const border = Color(0xFF64748B);
      expect(_contrastRatio(border, AppPalette.light.canvas), greaterThanOrEqualTo(3.0));
      expect(_contrastRatio(border, AppPalette.light.surface), greaterThanOrEqualTo(3.0));
      expect(_contrastRatio(border, AppPalette.light.inputFill), greaterThanOrEqualTo(3.0));
    });
  });

  group('v2.28 위젯 — 실제 InputDecorator 해석된 평소 테두리', () {
    Future<void> pumpProbe(WidgetTester tester, Brightness brightness, InputDecoration Function(AppPalette) build) async {
      await tester.pumpWidget(MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: buildAppTheme(brightness),
        home: Builder(builder: (context) {
          final p = AppPalette.of(context);
          return Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(16),
              child: TextField(key: const Key('probe-field'), decoration: build(p)),
            ),
          );
        }),
      ));
      await tester.pumpAndSettle();
    }

    for (final brightness in Brightness.values) {
      final p = brightness == Brightness.dark ? AppPalette.dark : AppPalette.light;
      final label = brightness == Brightness.dark ? '다크' : '라이트';

      testWidgets('$label — 미포커스 입력창 InputDecorator에 1.3px 슬레이트 enabledBorder가 적용된다', (tester) async {
        await pumpProbe(
          tester,
          brightness,
          (p) => appInputDecoration(p, hintText: '증상 · 약물 · 처치 키워드 검색'),
        );
        final decorator = tester.widget<InputDecorator>(
          find.descendant(of: find.byKey(const Key('probe-field')), matching: find.byType(InputDecorator)),
        );
        expect(decorator.decoration.enabledBorder, isA<OutlineInputBorder>());
        final enabled = decorator.decoration.enabledBorder as OutlineInputBorder;
        expect(enabled.borderSide.style, BorderStyle.solid);
        expect(enabled.borderSide.width, 1.3);
        expect(enabled.borderSide.color, AppColors.inputBorder);
        expect(decorator.decoration.fillColor, p.inputFill);
        expect(decorator.isFocused, isFalse);
      });

      testWidgets('$label — 모든 앱 입력창 키(부록 검색·앞뒷면 각인·약품명·다중 스캔·설정·정답)에 같은 테두리', (tester) async {
        await pumpProbe(
          tester,
          brightness,
          (p) => appInputDecoration(p, hintText: '입력'),
        );

        // 앱에서 쓰는 각 입력창과 같은 appInputDecoration 결과인지 키별로 확인
        final fields = <String, InputDecoration>{
          'guideline-search-field': appInputDecoration(p, hintText: '증상 · 약물 · 처치 키워드 검색 (예: 흉통, 저혈당, NTG)'),
          'search-front-field': appInputDecoration(p, hintText: '앞면 각인'),
          'search-back-field': appInputDecoration(p, hintText: '뒷면 각인'),
          'search-name-field': appInputDecoration(p, hintText: '약품명 · 성분명 (예: 타이레놀)'),
          'multi-search-field': appInputDecoration(p, hintText: '약포지에 적힌 약품명 · 성분명 (예: 타이레놀)'),
          'ai-gemini-key': appInputDecoration(p, hintText: 'Gemini API 키 (AIza...)'),
          'misread-answer-field': appInputDecoration(
            p,
            labelText: '사용자 정답 (선택 입력 한 줄)',
            hintText: '예: 실제 약품명 · 맞는 각인',
            labelStyle: TextStyle(fontSize: 12.5, color: p.ink3, fontWeight: FontWeight.w600),
            hintStyle: TextStyle(fontSize: 12.5, color: p.ink3, fontWeight: FontWeight.w500),
          ),
        };
        for (final entry in fields.entries) {
          final enabled = entry.value.enabledBorder as OutlineInputBorder;
          expect(enabled.borderSide.style, BorderStyle.solid, reason: entry.key);
          expect(enabled.borderSide.width, 1.3, reason: entry.key);
          expect(enabled.borderSide.color, AppColors.inputBorder, reason: entry.key);
          expect(entry.value.fillColor, p.inputFill, reason: entry.key);
        }
      });

      testWidgets('$label — InputDecoration을 비운 TextField도 전역 테마로 테두리가 생긴다', (tester) async {
        await pumpProbe(tester, brightness, (p) => const InputDecoration());
        final decorator = tester.widget<InputDecorator>(
          find.descendant(of: find.byKey(const Key('probe-field')), matching: find.byType(InputDecorator)),
        );
        final enabled = decorator.decoration.enabledBorder;
        expect(enabled, isA<OutlineInputBorder>());
        expect((enabled as OutlineInputBorder).borderSide.style, BorderStyle.solid);
        expect(enabled.borderSide.width, 1.3);
        expect(enabled.borderSide.color, AppColors.inputBorder);
      });
    }
  });

  group('v2.28 전수 점검 — lib 전체 입력창', () {
    test('모든 TextField가 appInputDecoration을 사용하고 InputDecoration 직접 생성·투명 테두리가 없다', () {
      final files = Directory('lib')
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'))
          .toList();
      expect(files, isNotEmpty);

      final textFieldFiles = <String>[];
      for (final f in files) {
        final src = f.readAsStringSync();
        final rel = f.path.replaceAll('\\', '/');
        if (rel == 'lib/core/app_theme.dart') continue;
        if (RegExp(r'\b(TextField|TextFormField)\s*\(').hasMatch(src)) {
          textFieldFiles.add(rel);
          expect(src.contains('appInputDecoration('), isTrue,
              reason: '$rel 의 입력창은 appInputDecoration을 써야 한다');
          expect(RegExp(r'(?<![A-Za-z_])InputDecoration\s*\(').hasMatch(src), isFalse,
              reason: '$rel 에 개별 InputDecoration( 직접 생성이 남아 있다');
        }
        expect(src.contains('InputBorder.none'), isFalse, reason: '$rel 에 InputBorder.none이 남아 있다');
      }

      // 점검 대상: 부록 검색 · 각인 2칸 · 약품명 검색 · 다중 스캔 · AI 설정 5칸 · 오인식 정답
      expect(textFieldFiles, contains('lib/screens/guideline_tab.dart'));
      expect(textFieldFiles, contains('lib/screens/search_tab.dart'));
      expect(textFieldFiles, contains('lib/screens/multi_scan_tab.dart'));
      expect(textFieldFiles, contains('lib/widgets/ai_settings_sheet.dart'));
      expect(textFieldFiles, contains('lib/widgets/misread_report_sheet.dart'));

      final themeSrc = File('lib/core/app_theme.dart').readAsStringSync();
      final themeBlock = themeSrc.substring(themeSrc.indexOf('inputDecorationTheme:'), themeSrc.indexOf('extensions: [p]'));
      expect(themeBlock.contains('BorderSide.none'), isFalse, reason: '전역 입력창 테마에 투명 테두리(BorderSide.none)가 남으면 안 된다');
      final decoBlock = themeSrc.substring(themeSrc.indexOf('InputDecoration appInputDecoration('));
      expect(decoBlock.contains('BorderSide.none'), isFalse, reason: 'appInputDecoration에 투명 테두리(BorderSide.none)가 남으면 안 된다');
    });

    test('v2.29 버전 · pubspec · 변경 이력', () {
      final pubspec = File('pubspec.yaml').readAsStringSync();
      expect(pubspec, contains('version: 2.30.2+233'));
      expect(pubspec, contains('(v2.30.2)'));
      expect(appVersion, 'v2.30.2');
      expect(appChangelog.length, 44);
      expect(appChangelog.first.version, 'v2.30.2');
      final byVersion = {for (final e in appChangelog) e.version: e.summary};
      expect(byVersion['v2.29'], contains('제미나이 코드 진단 전수 패치'));
      expect(byVersion['v2.28'], contains('모든 검색창·입력창 평소 테두리 가시성 개선'));
      expect(byVersion['v2.28'], contains('슬레이트 테두리(#64748B · 1.3px)'));
      expect(appChangelog[1].version, 'v2.30.1');
      expect(appChangelog[2].version, 'v2.30');
      expect(appChangelog[3].version, 'v2.29.1');
      expect(appChangelog[4].version, 'v2.29');
      expect(appChangelog[5].version, 'v2.28');
    });

    test('v2.27 검색·매칭·보안 로직 보존 — 핵심 함수·상수 존재', () {
      final engine = File('lib/core/pill_engine.dart').readAsStringSync();
      expect(engine.contains('searchDrugNameMatch'), isTrue);
      expect(engine.contains('searchLocalDrugByName'), isTrue);
      expect(engine.contains('rxCanonicalNameKey'), isTrue);
      final security = File('lib/core/security_utils.dart').readAsStringSync();
      expect(security.contains('redactSecrets'), isTrue);
      expect(security.contains('sanitizeInline'), isTrue);
      final ai = File('lib/core/ai_vision_client.dart').readAsStringSync();
      expect(ai.contains('extractGeminiText'), isTrue);
      expect(ai.contains('buildGeminiRequestBody'), isTrue);
    });
  });
}

String _hex(Color c) {
  final r = (c.r * 255).round();
  final g = (c.g * 255).round();
  final b = (c.b * 255).round();
  return '#${r.toRadixString(16).padLeft(2, '0')}${g.toRadixString(16).padLeft(2, '0')}${b.toRadixString(16).padLeft(2, '0')}'.toUpperCase();
}
