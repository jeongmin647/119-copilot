// 119 약물스캔 — 다크/라이트 모드 설정 저장소 (v2.15)
// · 마지막으로 선택한 테마(darkMode · 기본 false = 라이트)를 시스템 임시 폴더의
//   pillscan_theme_settings.json 파일에 저장하고, 앱 시작 시 스플래시부터 그 테마로
//   바로 시작되도록 복원한다.
// · 파일 IO는 전부 try/catch — 파일이 없거나 깨져 있어도 기본(라이트)으로 정상 동작한다.
// · RecentPillsStore와 같은 패턴: 동기 읽기(loadSync / load) · 즉시 동기 쓰기(save) · memory() 테스트용.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

/// 테마 설정 로컬 JSON 파일 이름 (플러그인 없이 dart:io만 사용)
const String themeSettingsFileName = 'pillscan_theme_settings.json';

/// 앱 기본 테마 설정 파일 — Directory.systemTemp 아래 한 개의 JSON 파일
File defaultThemeSettingsFile() => File(
  '${Directory.systemTemp.path}${Platform.pathSeparator}$themeSettingsFileName',
);

/// 다크/라이트 모드 설정 저장소 — 앱 전역에서 하나를 공유(ChangeNotifier)한다.
class ThemeStore extends ChangeNotifier {
  final File? _file;
  bool _darkMode = false;
  bool _loaded = false;

  /// [file]을 지정하지 않으면 기본 파일(systemTemp/pillscan_theme_settings.json)을 쓴다.
  ThemeStore({File? file}) : _file = file ?? defaultThemeSettingsFile();

  /// 테스트용 — 파일 IO 없이 메모리에서만 동작한다.
  ThemeStore.memory() : _file = null;

  /// 저장 파일 위치 (메모리 전용이면 null · 테스트 · 진단용)
  File? get file => _file;

  /// 마지막으로 저장된 다크 모드 여부 (기본 false = 라이트)
  bool get darkMode => _darkMode;

  /// 파일에서 한 번이라도 읽었는지
  bool get isLoaded => _loaded;

  void _read() {
    final f = _file;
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

  /// 첫 프레임 전에 동기로 저장된 테마를 복원한다 (한 번만 읽는다).
  void loadSync() {
    if (_loaded) return;
    _loaded = true;
    _read();
  }

  /// 비동기 로드 진입점 — 내부적으로는 동기 읽기라 호출 직후 바로 복원되어 있다.
  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    _read();
    notifyListeners();
  }

  /// 테마를 메모리에 반영하고 파일에 즉시 저장한다. 저장에 실패해도 이번 실행 동안은 반영된 값을 쓴다.
  Future<void> save(bool darkMode) async {
    _darkMode = darkMode;
    _loaded = true;
    final f = _file;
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
    notifyListeners();
  }
}
