// 119 약물스캔 — v2.18 영구 저장소(path_provider) 이전 · systemTemp 자동 이관 · 테스트 fallback 테스트
//  · pubspec 2.18.0+218 · path_provider: ^2.1.5 · appVersion v2.18 · appChangelog 29개 버전
//  · resolveAppStorageDir(): 플랫폼 채널 미등록(MissingPluginException) 시 Directory.systemTemp fallback
//  · resolveAppStorageFile(): 영구 폴더 안 파일 경로 + 예전 systemTemp 파일 최초 1회 자동 이관
//  · 4개 저장소(AiSettingsStore · BookmarkStore · ThemeStore · RecentPillsStore):
//      영구 폴더 저장 · 첫 비동기 로드 시 파일 읽고 notifyListeners() · 레거시 파일 자동 이관

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../lib/core/ai_settings_store.dart';
import '../lib/core/app_storage.dart';
import '../lib/core/bookmark_store.dart';
import '../lib/core/guidelines_data.dart';
import '../lib/core/pill_engine.dart';
import '../lib/core/recent_pills_store.dart';
import '../lib/core/theme_store.dart';

PillItem _item({
  String name = '테스트정',
  String front = 'T',
  String back = '',
  String seq = '',
}) {
  return PillItem.fromJson({
    'ITEM_SEQ': seq,
    'ITEM_NAME': name,
    'PRINT_FRONT': front,
    'PRINT_BACK': back,
    'COLOR_CLASS1': '하양',
    'COLOR_CLASS2': '',
    'CLASS_NAME': '해열진통제',
    'DRUG_SHAPE': '원형',
    'CHART': '흰색 원형 정제',
    'FORM_CODE_NAME': '정제',
    'ITEM_IMAGE': '',
    'LINE_FRONT': '',
    'LINE_BACK': '',
  });
}

void _deleteQuiet(File? f) {
  try {
    if (f != null && f.existsSync()) f.deleteSync();
  } catch (_) {}
}

List<File> _legacyFiles() => [
      legacyThemeSettingsFile(),
      AiSettingsStore.legacyFile(),
      legacyRecentPillsFile(),
      legacyBookmarkBackupFile(),
    ];

void main() {
  tearDown(() {
    debugSetAppStorageDir(null);
  });

  test('pubspec.yaml — version 2.30.2+233 · path_provider: ^2.1.5 · image: ^4.3.0 · google_mlkit_text_recognition 의존성', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    expect(pubspec, contains('version: 2.30.2+233'));
    expect(pubspec, contains('path_provider: ^2.1.5'));
    expect(pubspec, contains('image: ^4.3.0'));
    expect(pubspec, contains('google_mlkit_text_recognition: ^1.0.3'));
  });

  test('appVersion v2.30.2 · appChangelog 44개 버전 최상단 v2.30.2 · v2.29·v2.28·v2.27·v2.26·v2.25·v2.24·v2.23·v2.22·v2.21·v2.20·v2.19·v2.18 항목 유지', () {
    expect(appVersion, 'v2.30.2');
    expect(appChangelog.length, 44);
    expect(appChangelog.first.version, 'v2.30.2');
    expect(
      appChangelog.first.summary,
      contains('실전 오독 안전장치 보강'),
    );
    expect(
      appChangelog[1].summary,
      contains('v2.30 실행 크래시 긴급 복구'),
    );
    expect(
      appChangelog[2].summary,
      contains('안드로이드 네이티브 보안 강화'),
    );
    expect(
      appChangelog[3].summary,
      contains('제미나이 재검사 마이크로 버그 마무리'),
    );
    expect(
      appChangelog[4].summary,
      contains('제미나이 코드 진단 전수 패치'),
    );
    expect(
      appChangelog[5].summary,
      contains('모든 검색창·입력창 평소 테두리 가시성 개선'),
    );
    expect(
      appChangelog[6].summary,
      contains('약품명 검색 탭에도 영문 약자(A~Z)·한글 표기 자동 변환 적용 — pms 검색 시 피엠에스 조회'),
    );
    expect(
      appChangelog[7].summary,
      contains('보안성검토 조치'),
    );
    expect(
      appChangelog[8].summary,
      contains('온디바이스 OCR 교차검증'),
    );
    expect(
      appChangelog[9].summary,
      contains('후보 2열 그리드·상태 라벨 3종'),
    );
    expect(
      appChangelog[10].summary,
      contains('AI 판독 프롬프트 안전 규칙(분할선·두 줄·곡선·회전 자동 판독)'),
    );
    final byVer0 = {for (final e in appChangelog) e.version: e.summary};
    expect(
      byVer0['v2.22'],
      contains('처방전 탭 사진 바로 아래 실시간 상단 가림 비율 슬라이더·주황 점선 가림막 적용'),
    );
    final byVersion = {for (final e in appChangelog) e.version: e.summary};
    expect(
      byVersion['v2.21'],
      contains('AI 각인 오인식(H↔N·O↔0 등) DB 0건 시 자동 보정 매칭 및 유사 각인 1탭 칩 확장'),
    );
    expect(
      byVersion['v2.20'],
      contains('다중 스캔 앞면·뒷면 2장 동시 AI 판독(약포지 좌우 대칭 앞·뒤 각인 매칭)'),
    );
    expect(
      byVersion['v2.19'],
      '상단 AI 설정 버튼 숨김(로고 10회 터치 시 열림) 및 영구 저장소 덮어쓰기 업데이트 검증',
    );
    expect(
      byVersion['v2.18'],
      '설정·API 키·테마·북마크 저장소를 Android 영구 폴더(path_provider)로 이전해 업데이트 시 데이터 유지',
    );
  });

  // ───────────────────────────── app_storage 경로 헬퍼 ─────────────────────────────

  group('v2.18 app_storage 경로 헬퍼', () {
    test('플랫폼 채널 미등록(테스트)에서는 Directory.systemTemp로 안전하게 fallback', () async {
      debugSetAppStorageDir(null);
      final dir = await resolveAppStorageDir();
      expect(dir.path, Directory.systemTemp.path);
      expect(appStorageDirSync?.path, Directory.systemTemp.path);
    });

    test('debugSetAppStorageDir — 영구 저장 폴더 안 파일 경로 반환', () async {
      final storage = Directory.systemTemp.createTempSync('pillscan_v218_dir_');
      addTearDown(() => storage.deleteSync(recursive: true));
      debugSetAppStorageDir(storage);

      final dir = await resolveAppStorageDir();
      expect(dir.path, storage.path);

      final file = await resolveAppStorageFile('pillscan_v218_probe.json');
      expect(file.path, '${storage.path}${Platform.pathSeparator}pillscan_v218_probe.json');
      expect(file.existsSync(), isFalse);
    });

    test('예전 systemTemp 파일은 최초 1회 영구 폴더로 복사 이관 후 원본 삭제', () async {
      final storage = Directory.systemTemp.createTempSync('pillscan_v218_migrate_');
      addTearDown(() => storage.deleteSync(recursive: true));
      debugSetAppStorageDir(storage);

      const name = 'pillscan_v218_migrate_probe.json';
      final legacy = File('${Directory.systemTemp.path}${Platform.pathSeparator}$name');
      _deleteQuiet(legacy);
      addTearDown(() => _deleteQuiet(legacy));
      legacy.writeAsStringSync(jsonEncode({'migrated': true}));

      final resolved = await resolveAppStorageFile(name);
      expect(resolved.path, '${storage.path}${Platform.pathSeparator}$name');
      expect(resolved.existsSync(), isTrue, reason: '영구 폴더에 파일이 이관된다');
      expect(jsonDecode(resolved.readAsStringSync()), {'migrated': true});
      expect(legacy.existsSync(), isFalse, reason: '이관 후 원본 systemTemp 파일은 삭제된다');
    });

    test('영구 폴더에 이미 파일이 있으면 레거시 파일로 덮어쓰지 않는다', () async {
      final storage = Directory.systemTemp.createTempSync('pillscan_v218_keep_');
      addTearDown(() => storage.deleteSync(recursive: true));
      debugSetAppStorageDir(storage);

      const name = 'pillscan_v218_keep_probe.json';
      final legacy = File('${Directory.systemTemp.path}${Platform.pathSeparator}$name');
      _deleteQuiet(legacy);
      addTearDown(() => _deleteQuiet(legacy));
      legacy.writeAsStringSync(jsonEncode({'from': 'legacy'}));

      final target = File('${storage.path}${Platform.pathSeparator}$name')
        ..writeAsStringSync(jsonEncode({'from': 'persistent'}));

      final resolved = await resolveAppStorageFile(name);
      expect(resolved.path, target.path);
      expect(jsonDecode(resolved.readAsStringSync()), {'from': 'persistent'},
          reason: '영구 폴더의 최신 파일을 우선한다');
    });
  });

  // ───────────────────────────── 4개 저장소 영구 폴더 저장 · 이관 ─────────────────────────────

  group('v2.18 4개 저장소 — 영구 폴더 저장 · 첫 비동기 로드 notifyListeners · 레거시 자동 이관', () {
    late Directory storage;

    setUp(() {
      storage = Directory.systemTemp.createTempSync('pillscan_v218_persist_');
      debugSetAppStorageDir(storage);
      for (final f in _legacyFiles()) {
        _deleteQuiet(f);
      }
    });

    tearDown(() {
      debugSetAppStorageDir(null);
      try {
        storage.deleteSync(recursive: true);
      } catch (_) {}
      for (final f in _legacyFiles()) {
        _deleteQuiet(f);
      }
    });

    test('ThemeStore — 영구 폴더 저장 · 새 저장소 load() 복원 · 첫 로드 notify', () async {
      final store = ThemeStore();
      var notified = 0;
      store.addListener(() => notified++);

      await store.load();
      expect(notified, 1, reason: '첫 비동기 로드 후 notifyListeners');
      final target = File('${storage.path}${Platform.pathSeparator}pillscan_theme_settings.json');
      expect(store.file?.path, target.path);

      await store.save(true);
      expect(target.existsSync(), isTrue);
      expect((jsonDecode(target.readAsStringSync()) as Map)['dark_mode'], isTrue);

      final reopened = ThemeStore();
      await reopened.load();
      expect(reopened.darkMode, isTrue);
      expect(reopened.file?.path, target.path);
    });

    test('ThemeStore — 예전 systemTemp 파일을 최초 로드 시 영구 폴더로 이관', () async {
      final legacy = legacyThemeSettingsFile();
      legacy.writeAsStringSync(jsonEncode({'version': 1, 'dark_mode': true}));

      final store = ThemeStore();
      await store.load();
      expect(store.darkMode, isTrue, reason: '이관된 레거시 테마 값을 복원한다');
      final target = File('${storage.path}${Platform.pathSeparator}pillscan_theme_settings.json');
      expect(target.existsSync(), isTrue);
      expect(legacy.existsSync(), isFalse);
    });

    test('AiSettingsStore — Gemini 키·모델 영구 폴더 저장 · 첫 로드 notify · 레거시 이관', () async {
      final legacy = AiSettingsStore.legacyFile();
      legacy.writeAsStringSync(jsonEncode({
        'version': 1,
        'provider': 'gemini',
        'gemini_api_key': 'AIza-LEGACY-KEY',
        'gemini_model': 'gemini-2.5-pro',
      }));

      final store = AiSettingsStore();
      var notified = 0;
      store.addListener(() => notified++);
      await store.load();
      expect(notified, 1, reason: '첫 비동기 로드 후 notifyListeners');
      expect(store.settings.geminiApiKey, 'AIza-LEGACY-KEY');
      expect(store.settings.geminiModel, 'gemini-2.5-pro');

      final target = File('${storage.path}${Platform.pathSeparator}pillscan_ai_settings.json');
      expect(target.existsSync(), isTrue);
      expect(legacy.existsSync(), isFalse);
      expect(store.file?.path, target.path);

      await store.save(const AiSettings(
        geminiApiKey: 'AIza-NEW-KEY',
        geminiModel: 'gemini-3.5-flash-lite',
      ));
      expect((jsonDecode(target.readAsStringSync()) as Map)['gemini_api_key'], 'AIza-NEW-KEY');

      final reopened = AiSettingsStore();
      await reopened.load();
      expect(reopened.settings.geminiApiKey, 'AIza-NEW-KEY');
      expect(reopened.file?.path, target.path);
    });

    test('RecentPillsStore — 영구 폴더 저장 · 새 저장소 load() 복원 · 첫 로드 notify', () async {
      final store = RecentPillsStore();
      var notified = 0;
      store.addListener(() => notified++);
      await store.load();
      expect(notified, 1, reason: '첫 비동기 로드 후 notifyListeners');

      store.add(_item(name: '나프록센정250밀리그램', front: 'NPX', back: '250'));
      final target = File('${storage.path}${Platform.pathSeparator}pillscan_recent_pills.json');
      expect(target.existsSync(), isTrue);
      expect(store.file?.path, target.path);

      final reopened = RecentPillsStore();
      var notified2 = 0;
      reopened.addListener(() => notified2++);
      await reopened.load();
      expect(notified2, 1);
      expect(reopened.count, 1);
      expect(reopened.items.first.itemName, '나프록센정250밀리그램');
    });

    test('BookmarkStore — 백업 파일 영구 폴더 저장 · 새 저장소 첫 로드 복구 제안 · 레거시 이관', () async {
      final legacy = legacyBookmarkBackupFile();
      legacy.writeAsStringSync(jsonEncode({
        'version': 1,
        'items': [
          {
            'itemSeq': '',
            'itemName': '타이레놀정500밀리그램',
            'printFront': 'TYL',
            'printBack': '500',
          },
        ],
      }));

      final target = File('${storage.path}${Platform.pathSeparator}pillscan_last_bookmarks.json');
      final db = [
        _item(name: '타이레놀정500밀리그램', front: 'TYL', back: '500'),
        _item(name: '플라빅스정75밀리그램', front: '75', back: '1171'),
      ];

      final store = BookmarkStore();
      var notified = 0;
      store.addListener(() => notified++);
      await store.loadRecovery(db);
      expect(notified, 1, reason: '첫 비동기 로드 후 notifyListeners');
      expect(store.recoverableCount, 1);
      expect(store.backupFile?.path, target.path);
      expect(target.existsSync(), isTrue);
      expect(legacy.existsSync(), isFalse);

      // 복원 후 새 북마크 추가 → 영구 폴더 백업 파일에 기록
      store.restoreRecovery();
      store.toggle(db[1]);
      expect((jsonDecode(target.readAsStringSync())['items'] as List).length, 2);

      // 앱 재구동 시뮬레이션 — 새 저장소가 같은 영구 폴더 파일에서 복구 제안
      final next = BookmarkStore();
      await next.loadRecovery(db);
      expect(next.recoverableCount, 2);
      expect(next.count, 0, reason: '새 출동 활성 북마크는 빈 상태로 시작');
      expect(next.backupFile?.path, target.path);
    });
  });
}
