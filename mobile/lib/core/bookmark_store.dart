// 119 약물스캔 — 출동 세션용 약물 북마크 저장소 (v2.18 · v2.13 최초 구동 기존/신규 출동 선택 대응)
// · 활성 북마크는 순수 메모리(ChangeNotifier) — 앱을 새로 구동하면 항상 빈 상태로 시작한다.
//   (새 출동에 이전 환자의 약이 섞이지 않도록)
// · 직전 세션의 비어 있지 않던 북마크는 v2.18부터 Android 영구 저장 폴더(app_storage)의
//   pillscan_last_bookmarks.json에 백업해 두었다가, 시작 시 [recoverableItems]로 제안한다.
//   → 사용자가 '불러오기'를 눌러야만 활성 북마크가 된다. '삭제'를 누르면 백업 파일을 버린다.
//   → v2.13: 앱 최초 구동 선택에서 '기존 출동'이면 restoreRecovery(), '신규 출동'이면 startNewDispatch().
//   → v2.18: 예전 systemTemp의 백업 파일은 첫 비동기 로드 시 영구 폴더로 자동 이관된다.
// · 파일 IO는 전부 try/catch — 권한·플랫폼 차이로 실패해도 메모리 북마크는 그대로 동작한다.
// · 중복 방지 키: itemSeq가 있으면 itemSeq, 없으면 약품명 + 앞면 각인 + 뒷면 각인.
// · BookmarkScope(InheritedNotifier)로 모든 화면에 공급되어
//   카드 · 상세 시트 · 셸(FAB · 복구 배너) · 북마크 시트가 실시간으로 함께 갱신된다.

import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';

import 'app_storage.dart';
import 'pill_engine.dart';

/// 직전 세션 북마크 백업 파일 이름
const String bookmarkBackupFileName = 'pillscan_last_bookmarks.json';

/// v2.17까지의 기본 백업 파일 경로(systemTemp) — v2.18 이관 원본 위치 확인용
File legacyBookmarkBackupFile() => File(
  '${Directory.systemTemp.path}${Platform.pathSeparator}$bookmarkBackupFileName',
);

/// 북마크 중복 판정에 쓰는 안정적인 식별 키.
/// 내장 DB에는 ITEM_SEQ가 없으므로 보통 '약품명|앞면 각인|뒷면 각인'이 쓰인다.
String pillBookmarkKey(PillItem item) {
  final seq = item.itemSeq.trim();
  if (seq.isNotEmpty) return 'seq:$seq';
  return 'sig:${item.itemName.trim()}|${item.printFront.trim()}|${item.printBack.trim()}';
}

/// 출동 세션 동안만 유지되는 약물 북마크 목록 + 직전 세션 복구 제안.
class BookmarkStore extends ChangeNotifier {
  final File? _fixedBackupFile;
  File? _backupFile;
  Future<File?>? _resolving;
  final LinkedHashMap<String, PillItem> _byKey = LinkedHashMap<String, PillItem>();
  final List<PillItem> _recoverable = <PillItem>[];
  bool _recoveryLoaded = false;
  bool _disposed = false;

  /// [backupFile]을 지정하지 않으면 v2.18부터는 Android 영구 저장 폴더(app_storage)의
  /// pillscan_last_bookmarks.json을 쓴다. (예전 systemTemp 파일은 최초 로드 시 자동 이관)
  BookmarkStore({File? backupFile}) : _fixedBackupFile = backupFile;

  /// 백업 파일 위치 (명시 파일 · 영구 폴더로 확정된 파일 · 확정 전에는 null · 테스트 · 진단용)
  File? get backupFile => _backupFile ?? _fixedBackupFile;

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  Future<File?> _ensureBackupFile() async {
    final fixed = _fixedBackupFile;
    if (fixed != null) {
      _backupFile = fixed;
      return fixed;
    }
    final resolved = _backupFile;
    if (resolved != null) return resolved;
    final pending = _resolving ??= _resolveDefaultBackupFile();
    return pending;
  }

  Future<File?> _resolveDefaultBackupFile() async {
    try {
      final f = await resolveAppStorageFile(bookmarkBackupFileName);
      _backupFile = f;
      return f;
    } catch (_) {
      return null;
    }
  }

  /// v2.18 — 영구 저장 폴더의 백업 파일 경로를 미리 확정하고 예전 systemTemp 파일을 이관한다.
  Future<void> ensureStorageResolved() async {
    await _ensureBackupFile();
  }

  /// 동기 저장 경로 — 영구 폴더가 이미 조회된 경우(앱 시작 직후 · 테스트 fallback)에는
  /// 비동기 확정 전에도 같은 폴더로 바로 저장할 수 있게 보조한다.
  File? _currentBackupFile() {
    final f = _fixedBackupFile ?? _backupFile;
    if (f != null) return f;
    final dir = appStorageDirSync;
    if (dir != null) {
      _backupFile = File('${dir.path}${Platform.pathSeparator}$bookmarkBackupFileName');
      return _backupFile;
    }
    return null;
  }

  /// 현재 세션에서 북마크한 약물 목록 (추가한 순서 유지 · 수정 불가 뷰)
  List<PillItem> get items => UnmodifiableListView<PillItem>(_byKey.values);

  int get count => _byKey.length;

  bool get isEmpty => _byKey.isEmpty;

  /// 직전 세션 백업 파일에서 복구할 수 있는 약물 (아직 활성 북마크에는 들어가지 않음)
  List<PillItem> get recoverableItems => UnmodifiableListView<PillItem>(_recoverable);

  int get recoverableCount => _recoverable.length;

  bool get hasRecovery => _recoverable.isNotEmpty;

  bool isBookmarked(PillItem item) => _byKey.containsKey(pillBookmarkKey(item));

  /// DB 로드가 끝난 뒤 한 번 호출한다.
  /// 백업 파일의 이전 세션 북마크 키를 DB에서 찾아 [recoverableItems]에 올린다.
  /// 활성 북마크([items])는 비운 상태 그대로 둔다 — 복구는 사용자가 '불러오기'를 눌러야 한다.
  /// · v2.18: 첫 비동기 로드 때 영구 저장 폴더 파일을 읽고 notifyListeners()로 갱신한다.
  ///   (명시 파일이면 동기 구간에서 바로 처리된다.)
  Future<void> loadRecovery(List<PillItem> db) async {
    if (_recoveryLoaded) return;
    _recoveryLoaded = true;
    File? file = _fixedBackupFile ?? _backupFile;
    file ??= await _ensureBackupFile();
    final entries = _readBackupEntries(file);
    if (entries.isNotEmpty && db.isNotEmpty) {
      final byKey = <String, PillItem>{};
      final byName = <String, PillItem>{};
      for (final item in db) {
        byKey.putIfAbsent(pillBookmarkKey(item), () => item);
        final n = item.itemName.trim();
        if (n.isNotEmpty) byName.putIfAbsent(n, () => item);
      }

      final resolved = <PillItem>[];
      final seen = <String>{};
      for (final e in entries) {
        final seq = (e['itemSeq'] ?? '').toString().trim();
        final name = (e['itemName'] ?? '').toString().trim();
        final front = (e['printFront'] ?? '').toString().trim();
        final back = (e['printBack'] ?? '').toString().trim();
        final key = seq.isNotEmpty ? 'seq:$seq' : 'sig:$name|$front|$back';
        PillItem? found = byKey[key];
        found ??= byName[name];
        if (found == null) continue;
        if (!seen.add(pillBookmarkKey(found))) continue;
        resolved.add(found);
      }
      if (resolved.isNotEmpty) {
        _recoverable
          ..clear()
          ..addAll(resolved);
      }
    }
    _notify();
  }

  /// 북마크 추가/해제. 새로 추가되면 true, 해제되면 false를 돌려준다.
  bool toggle(PillItem item) {
    final key = pillBookmarkKey(item);
    final removed = _byKey.remove(key) != null;
    if (!removed) {
      _byKey[key] = item;
    }
    _supersedeRecovery();
    _persistActive();
    _notify();
    return !removed;
  }

  /// 북마크 해제 (없는 약이면 변화 없음).
  void remove(PillItem item) {
    if (_byKey.remove(pillBookmarkKey(item)) == null) return;
    _supersedeRecovery();
    _persistActive();
    _notify();
  }

  /// 직전 세션 북마크를 활성 북마크로 불러온다 (복구 배너는 사라진다).
  void restoreRecovery() {
    if (_recoverable.isEmpty) return;
    for (final item in _recoverable) {
      _byKey.putIfAbsent(pillBookmarkKey(item), () => item);
    }
    _recoverable.clear();
    _persistActive();
    _notify();
  }

  /// 직전 세션 백업을 버린다 (활성 북마크는 그대로 · 배너만 사라진다).
  void dismissRecovery() {
    if (_recoverable.isEmpty) return;
    _recoverable.clear();
    _deleteBackup();
    _notify();
  }

  /// v2.13 — 최초 구동 선택에서 '신규 출동'을 고른 경우.
  /// 활성 북마크는 빈 상태로 시작하고, 직전 출동 백업·복구 제안([hasRecovery])은 지우지 않는다.
  /// → 실수로 신규 출동을 눌러도 복구 배너([불러오기]/[삭제])로 언제든 [restoreRecovery]할 수 있다.
  void startNewDispatch() {
    // 활성 북마크(_byKey)는 비어 있고 직전 세션 백업(_backupFile · _recoverable)은 그대로 둔다.
    _notify();
  }

  /// 활성 북마크 + 백업 파일 + 복구 제안을 모두 비운다.
  void clear() {
    final had = _byKey.isNotEmpty || _recoverable.isNotEmpty;
    _byKey.clear();
    _recoverable.clear();
    _deleteBackup();
    if (had) _notify();
  }

  // ───────────────────────── 백업 파일 (직전 세션) ─────────────────────────

  /// 현재 세션 활성 북마크가 바뀌면 직전 세션 복구 제안은 더 이상 유효하지 않다
  /// (새 북마크로 백업 파일을 덮어쓴다).
  void _supersedeRecovery() {
    _recoverable.clear();
  }

  List<Map<String, dynamic>> _readBackupEntries(File? file) {
    try {
      if (file == null || !file.existsSync()) return const <Map<String, dynamic>>[];
      final raw = jsonDecode(file.readAsStringSync());
      final list = raw is Map ? raw['items'] : raw;
      if (list is! List) return const <Map<String, dynamic>>[];
      final out = <Map<String, dynamic>>[];
      for (final e in list) {
        if (e is Map) out.add(Map<String, dynamic>.from(e));
      }
      return out;
    } catch (_) {
      return const <Map<String, dynamic>>[];
    }
  }

  /// 활성 북마크를 백업 파일에 기록한다.
  /// 비어 있으면 파일을 지운다 — 빈 북마크로 다시 구동했을 때 복구 배너가 뜨지 않게.
  void _persistActive() {
    try {
      final f = _currentBackupFile();
      if (f == null) return;
      if (_byKey.isEmpty) {
        _deleteBackup();
        return;
      }
      final payload = <String, dynamic>{
        'version': 1,
        'savedAt': DateTime.now().toIso8601String(),
        'items': [
          for (final item in _byKey.values)
            <String, dynamic>{
              'itemSeq': item.itemSeq.trim(),
              'itemName': item.itemName.trim(),
              'printFront': item.printFront.trim(),
              'printBack': item.printBack.trim(),
            },
        ],
      };
      f.writeAsStringSync(jsonEncode(payload), flush: true);
    } catch (_) {
      // 파일 접근이 막힌 환경에서도 메모리 북마크는 그대로 동작한다.
    }
  }

  void _deleteBackup() {
    try {
      final f = _currentBackupFile();
      if (f != null && f.existsSync()) f.deleteSync();
    } catch (_) {
      // 무시
    }
  }
}

/// 앱 전체에 같은 [BookmarkStore]를 공급하는 InheritedNotifier.
/// MaterialApp 위에 두어 홈 · APP 셸 · 모달 바텀시트(상세 · 북마크) 모두에서 읽을 수 있다.
class BookmarkScope extends InheritedNotifier<BookmarkStore> {
  const BookmarkScope({
    super.key,
    required BookmarkStore store,
    required super.child,
  }) : super(notifier: store);

  static BookmarkStore? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<BookmarkScope>()?.notifier;

  static BookmarkStore of(BuildContext context) {
    final store = maybeOf(context);
    assert(store != null, '위젯 트리 위쪽에 BookmarkScope가 없습니다.');
    return store!;
  }
}
