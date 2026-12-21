// 119 약물스캔 — 최근 본 약 저장소 (v2.18)
// · 약물 상세 시트를 열 때마다 해당 약품을 로컬 JSON 파일(pillscan_recent_pills.json)에 저장한다.
// · v2.18: Android 영구 저장 폴더(path_provider)에 저장해 앱 업데이트 후에도 최근 본 약이 유지된다.
//   예전 systemTemp의 파일은 첫 비동기 로드 시 영구 폴더로 자동 이관된다.
// · 최신 순 · 최대 6건 · 이미 있는 약은 맨 앞으로 이동한다.
// · 파일 IO는 전부 try/catch — 권한 · 플랫폼 차이로 실패해도 메모리 목록은 그대로 동작한다.
// · RecentPillsScope(InheritedNotifier)로 모든 화면에 공급되어
//   '낱알 1정' 탭의 '최근 본 약' 가로 칩이 실시간으로 갱신된다.

import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';

import 'app_storage.dart';
import 'bookmark_store.dart' show pillBookmarkKey;
import 'pill_engine.dart';

/// 최근 본 약 로컬 JSON 파일 이름
const String recentPillsFileName = 'pillscan_recent_pills.json';

/// 최근 본 약 최대 보관 건수
const int recentPillsMax = 6;

/// v2.17까지의 기본 최근 본 약 파일 경로(systemTemp) — v2.18 이관 원본 위치 확인용
File legacyRecentPillsFile() => File(
  '${Directory.systemTemp.path}${Platform.pathSeparator}$recentPillsFileName',
);

/// PillItem → 식약처 낱알 DB와 같은 키 구조의 JSON (다시 PillItem.fromJson으로 복원)
Map<String, dynamic> recentPillToJson(PillItem item) => <String, dynamic>{
  'ITEM_SEQ': item.itemSeq.trim(),
  'ITEM_NAME': item.itemName.trim(),
  'PRINT_FRONT': item.printFront.trim(),
  'PRINT_BACK': item.printBack.trim(),
  'COLOR_CLASS1': item.colorClass1.trim(),
  'COLOR_CLASS2': item.colorClass2.trim(),
  'CLASS_NAME': item.className.trim(),
  'DRUG_SHAPE': item.drugShape.trim(),
  'CHART': item.chart.trim(),
  'FORM_CODE_NAME': item.formCodeName.trim(),
  'ITEM_IMAGE': item.itemImage.trim(),
  'LINE_FRONT': item.lineFront.trim(),
  'LINE_BACK': item.lineBack.trim(),
};

/// 최근 본 약 목록 (최신 순 · 최대 [recentPillsMax]건)
class RecentPillsStore extends ChangeNotifier {
  final File? _fixedFile;
  final bool _memory;
  File? _file;
  Future<File?>? _resolving;
  final List<PillItem> _items = <PillItem>[];
  bool _loaded = false;
  bool _disposed = false;

  /// [file]을 지정하지 않으면 v2.18부터는 영구 저장 폴더(app_storage)의 파일을 쓴다.
  RecentPillsStore({File? file})
      : _fixedFile = file,
        _memory = false;

  /// 테스트용 — 파일 IO 없이 메모리에서만 동작한다.
  RecentPillsStore.memory()
      : _fixedFile = null,
        _memory = true;

  /// 저장 파일 위치 (메모리 전용이면 null · 확정 전 기본 저장소는 null · 테스트 · 진단용)
  File? get file => _file ?? _fixedFile;

  /// 최근 본 약 목록 (최신 순 · 수정 불가 뷰)
  List<PillItem> get items => UnmodifiableListView<PillItem>(_items);

  int get count => _items.length;

  bool get isEmpty => _items.isEmpty;

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  Future<File?> _ensureFile() async {
    if (_memory) return null;
    final fixed = _fixedFile;
    if (fixed != null) {
      _file = fixed;
      return fixed;
    }
    final resolved = _file;
    if (resolved != null) return resolved;
    final pending = _resolving ??= _resolveDefaultFile();
    return pending;
  }

  Future<File?> _resolveDefaultFile() async {
    try {
      final f = await resolveAppStorageFile(recentPillsFileName);
      _file = f;
      return f;
    } catch (_) {
      return null;
    }
  }

  File? _currentFile() {
    if (_memory) return null;
    final f = _fixedFile ?? _file;
    if (f != null) return f;
    final dir = appStorageDirSync;
    if (dir != null) {
      _file = File('${dir.path}${Platform.pathSeparator}$recentPillsFileName');
      return _file;
    }
    return null;
  }

  /// 영구 저장 폴더 파일에서 최근 본 약을 읽어 온다 (first async load · notifyListeners 포함).
  /// · 명시 파일이면 동기 구간에서 바로 읽는다.
  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    File? f = _memory ? null : (_fixedFile ?? _file);
    if (f == null && !_memory) {
      f = await _ensureFile();
    }
    if (f != null) {
      try {
        if (f.existsSync()) {
          final raw = jsonDecode(f.readAsStringSync());
          final list = raw is Map ? raw['items'] : raw;
          if (list is List) {
            final out = <PillItem>[];
            final seen = <String>{};
            for (final e in list) {
              if (e is! Map) continue;
              final item = PillItem.fromJson(Map<String, dynamic>.from(e));
              if (item.itemName.trim().isEmpty) continue;
              if (!seen.add(pillBookmarkKey(item))) continue;
              out.add(item);
              if (out.length >= recentPillsMax) break;
            }
            if (out.isNotEmpty) {
              _items
                ..clear()
                ..addAll(out);
            }
          }
        }
      } catch (_) {
        // 파일이 깨져 있어도 앱은 빈 목록으로 정상 동작한다.
      }
    }
    _notify();
  }

  /// 약물을 최근 본 목록 맨 앞에 기록한다 (중복은 맨 앞으로 이동 · 최대 6건 유지).
  void add(PillItem item) {
    if (item.itemName.trim().isEmpty) return;
    final key = pillBookmarkKey(item);
    _items.removeWhere((e) => pillBookmarkKey(e) == key);
    _items.insert(0, item);
    if (_items.length > recentPillsMax) {
      _items.removeRange(recentPillsMax, _items.length);
    }
    _persist();
    _notify();
  }

  /// 최근 본 약에서 한 건을 지운다.
  void remove(PillItem item) {
    final key = pillBookmarkKey(item);
    final removed = _items.length;
    _items.removeWhere((e) => pillBookmarkKey(e) == key);
    if (_items.length == removed) return;
    _persist();
    _notify();
  }

  /// 최근 본 약을 모두 비운다.
  void clear() {
    if (_items.isEmpty) return;
    _items.clear();
    _persist();
    _notify();
  }

  void _persist() {
    try {
      final f = _currentFile();
      if (f == null) return;
      final payload = <String, dynamic>{
        'version': 1,
        'savedAt': DateTime.now().toIso8601String(),
        'items': [for (final item in _items) recentPillToJson(item)],
      };
      f.writeAsStringSync(jsonEncode(payload), flush: true);
    } catch (_) {
      // 파일 접근이 막힌 환경에서도 메모리 목록은 그대로 동작한다.
    }
  }
}

/// 앱 전체에 같은 [RecentPillsStore]를 공급하는 InheritedNotifier.
class RecentPillsScope extends InheritedNotifier<RecentPillsStore> {
  const RecentPillsScope({
    super.key,
    required RecentPillsStore store,
    required super.child,
  }) : super(notifier: store);

  static RecentPillsStore? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<RecentPillsScope>()?.notifier;

  static RecentPillsStore of(BuildContext context) {
    final store = maybeOf(context);
    assert(store != null, '위젯 트리 위쪽에 RecentPillsScope가 없습니다.');
    return store!;
  }
}
