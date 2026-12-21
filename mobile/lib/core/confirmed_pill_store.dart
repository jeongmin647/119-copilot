// 119 약물스캔 — v2.24 약 확인(확인 완료) 로컬 기록 저장소
// · 상세 시트의 [이 약이 맞아요]를 누르면 해당 약을 '확인 완료'로 로컬 JSON(pillscan_confirmed_pills.json)에 저장한다.
// · 저장 항목: 약품(약품명·각인·외형...) + 확인 시각 + 경로(source) 만 저장한다 (사진 없음).
// · 결과 화면 상단 상태 라벨(후보 선택 전 N건 / 확인 완료 / 인식 실패 · 다시 촬영)이 이 저장소를 구독한다.

import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';

import 'app_storage.dart';
import 'bookmark_store.dart' show pillBookmarkKey;
import 'pill_engine.dart';

const String confirmedPillsFileName = 'pillscan_confirmed_pills.json';
const int confirmedPillsMax = 30;

Map<String, dynamic> _pillToJson(PillItem item) => <String, dynamic>{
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

class ConfirmedPillRecord {
  final PillItem item;
  final String confirmedAt;
  final String source;

  const ConfirmedPillRecord({
    required this.item,
    required this.confirmedAt,
    this.source = '',
  });
}

class ConfirmedPillStore extends ChangeNotifier {
  final File? _fixedFile;
  final bool _memory;
  File? _file;
  Future<File?>? _resolving;
  final LinkedHashMap<String, ConfirmedPillRecord> _byKey = LinkedHashMap();
  bool _loaded = false;
  bool _disposed = false;

  ConfirmedPillStore({File? file})
      : _fixedFile = file,
        _memory = false;

  ConfirmedPillStore.memory()
      : _fixedFile = null,
        _memory = true;

  File? get file => _file ?? _fixedFile;

  List<ConfirmedPillRecord> get items => UnmodifiableListView(_byKey.values);
  int get count => _byKey.length;
  bool get isEmpty => _byKey.isEmpty;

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
      final f = await resolveAppStorageFile(confirmedPillsFileName);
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
      _file = File('${dir.path}${Platform.pathSeparator}$confirmedPillsFileName');
      return _file;
    }
    return null;
  }

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    File? f = _memory ? null : (_fixedFile ?? _file);
    if (f == null && !_memory) f = await _ensureFile();
    if (f != null) {
      try {
        if (f.existsSync()) {
          final raw = jsonDecode(f.readAsStringSync());
          final list = raw is Map ? raw['records'] : raw;
          if (list is List) {
            for (final e in list) {
              if (e is! Map) continue;
              final itemRaw = e['item'];
              if (itemRaw is! Map) continue;
              final item = PillItem.fromJson(Map<String, dynamic>.from(itemRaw));
              if (item.itemName.trim().isEmpty) continue;
              final key = pillBookmarkKey(item);
              _byKey[key] = ConfirmedPillRecord(
                item: item,
                confirmedAt: (e['confirmedAt'] ?? '').toString(),
                source: (e['source'] ?? '').toString(),
              );
            }
          }
        }
      } catch (_) {
        // 파일이 깨져 있어도 빈 기록으로 정상 동작한다.
      }
    }
    _notify();
  }

  bool isConfirmed(PillItem item) => _byKey.containsKey(pillBookmarkKey(item));

  bool anyConfirmed(Iterable<PillItem> items) => items.any(isConfirmed);

  ConfirmedPillRecord? recordFor(PillItem item) => _byKey[pillBookmarkKey(item)];

  /// 약을 '확인 완료'로 기록한다 (이미 있으면 맨 앞으로 이동 · 최신 순 최대 confirmedPillsMax건).
  void confirm(PillItem item, {String source = ''}) {
    if (item.itemName.trim().isEmpty) return;
    final key = pillBookmarkKey(item);
    final prev = _byKey.remove(key);
    final now = DateTime.now().toIso8601String();
    final existing = _byKey.values.toList();
    _byKey.clear();
    _byKey[key] = ConfirmedPillRecord(
      item: item,
      confirmedAt: now,
      source: source.isEmpty ? (prev?.source ?? '') : source,
    );
    for (final rec in existing.take(confirmedPillsMax - 1)) {
      _byKey[pillBookmarkKey(rec.item)] = rec;
    }
    _persist();
    _notify();
  }

  void unconfirm(PillItem item) {
    if (_byKey.remove(pillBookmarkKey(item)) == null) return;
    _persist();
    _notify();
  }

  void clear() {
    if (_byKey.isEmpty) return;
    _byKey.clear();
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
        'photo_saved': false,
        'records': [
          for (final rec in _byKey.values)
            {
              'item': _pillToJson(rec.item),
              'confirmedAt': rec.confirmedAt,
              'source': rec.source,
            }
        ],
      };
      f.writeAsStringSync(jsonEncode(payload), flush: true);
    } catch (_) {
      // 파일 접근이 막힌 환경에서도 메모리 기록은 그대로 동작한다.
    }
  }
}

class ConfirmedPillsScope extends InheritedNotifier<ConfirmedPillStore> {
  const ConfirmedPillsScope({
    super.key,
    required ConfirmedPillStore store,
    required super.child,
  }) : super(notifier: store);

  static ConfirmedPillStore? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ConfirmedPillsScope>()?.notifier;

  static ConfirmedPillStore of(BuildContext context) {
    final store = maybeOf(context);
    assert(store != null, '위젯 트리 위쪽에 ConfirmedPillsScope가 없습니다.');
    return store!;
  }
}
