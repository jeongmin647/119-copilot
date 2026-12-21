// 119 약물스캔 — 다크/라이트 모드 설정 저장소 (v2.18)
// · v2.18: Android 영구 저장 폴더(path_provider)의 pillscan_theme_settings.json 파일에 저장한다.
//   앱 업데이트(APK 덮어쓰기) 후에도 마지막 테마가 유지되고, 예전 systemTemp 파일은 최초 로드 시 자동 이관된다.
// · 파일 IO는 전부 try/catch — 파일이 없거나 깨져 있어도 기본(라이트)으로 정상 동작한다.
// · main()이 첫 프레임 전에 await themeStore.load()로 영구 폴더의 테마를 복원한다.
// · 명시 파일(file:) · memory() 저장소는 기존처럼 동기 loadSync()도 지원한다.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'app_storage.dart';

/// 테마 설정 로컬 JSON 파일 이름
const String themeSettingsFileName = 'pillscan_theme_settings.json';

/// v2.17까지의 기본 테마 설정 파일 경로(systemTemp) — v2.18 이관 원본 위치 확인용
File legacyThemeSettingsFile() => File(
  '${Directory.systemTemp.path}${Platform.pathSeparator}$themeSettingsFileName',
);

/// 다크/라이트 모드 설정 저장소 — 앱 전역에서 하나를 공유(ChangeNotifier)한다.
class ThemeStore extends ChangeNotifier {
  final File? _fixedFile;
  final bool _memory;
  File? _file;
  Future<File?>? _resolving;
  bool _darkMode = false;
  bool _loaded = false;
  bool _disposed = false;

  /// [file]을 지정하지 않으면 v2.18부터는 영구 저장 폴더(app_storage)의 파일을 쓴다.
  ThemeStore({File? file})
      : _fixedFile = file,
        _memory = false;

  /// 테스트용 — 파일 IO 없이 메모리에서만 동작한다.
  ThemeStore.memory()
      : _fixedFile = null,
        _memory = true;

  /// 저장 파일 위치 (메모리 전용이면 null · 확정 전 기본 저장소는 null · 테스트 · 진단용)
  File? get file => _file ?? _fixedFile;

  /// 마지막으로 저장된 다크 모드 여부 (기본 false = 라이트)
  bool get darkMode => _darkMode;

  /// 파일에서 한 번이라도 읽었는지
  bool get isLoaded => _loaded;

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  void _readFrom(File? f) {
    if (f == null) return;
    try {
      if (!f.existsSync()) return;
      final decoded = jsonDecode(f.readAsStringSync());
      if (decoded is! Map) return;
      final raw = decoded['dark_mode'] ?? decoded['darkMode'];
      if (raw is bool) {
        _darkMode = raw;
      }
    } catch (_) {
      // 깨진 파일 · 읽기 오류 — 기본값(라이트) 유지
    }
  }

  /// 첫 프레임 전에 동기로 저장된 테마를 복원한다 (명시 파일 · 메모리 전용 저장소).
  /// · 기본 영구 저장소는 경로를 비동기로 확정하므로 main()의 await load()를 쓴다.
  void loadSync() {
    if (_loaded) return;
    if (_memory) {
      _loaded = true;
      return;
    }
    final f = _fixedFile;
    if (f == null) return;
    _loaded = true;
    _file = f;
    _readFrom(f);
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
      final f = await resolveAppStorageFile(themeSettingsFileName);
      _file = f;
      return f;
    } catch (_) {
      return null;
    }
  }

  /// 영구 저장 폴더 파일에서 테마를 읽는다 (main()에서 첫 프레임 전 await).
  Future<void> load() async {
    if (_loaded) return;
    final f = await _ensureFile();
    _loaded = true;
    _readFrom(f);
    _notify();
  }

  /// 테마를 메모리에 반영하고 파일에 즉시 저장한다. 저장에 실패해도 이번 실행 동안은 반영된 값을 쓴다.
  Future<void> save(bool darkMode) async {
    _darkMode = darkMode;
    _loaded = true;
    File? f;
    if (!_memory) {
      f = _file ?? _fixedFile;
      f ??= await _ensureFile();
    }
    if (f != null) {
      try {
        f.writeAsStringSync(
          jsonEncode(<String, dynamic>{
            'version': 1,
            'dark_mode': darkMode,
          }),
          flush: true,
        );
      } catch (_) {
        // 저장 실패 — 이번 실행 동안은 메모리 값으로 동작
      }
    }
    _notify();
  }
}
