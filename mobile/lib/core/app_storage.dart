// 119 약물스캔 — 앱 영구 저장소 경로 헬퍼 (v2.18)
// · v2.17까지는 4개 저장소(AiSettingsStore · BookmarkStore · ThemeStore · RecentPillsStore)가
//   Directory.systemTemp(Android 캐시 폴더)에 JSON을 저장해, APK 덮어쓰기 업데이트나 캐시 정리 때
//   API 키 · 테마 · 북마크 · 최근 본 약이 전부 초기화됐다.
// · v2.18: path_provider의 getApplicationSupportDirectory()(Android files/ · iOS Application Support)를
//   비동기로 1회 조회해 캐시하고, 모든 저장소가 이 영구 폴더 안의 JSON 파일을 쓴다.
// · 단위/위젯 테스트처럼 플랫폼 채널이 등록되지 않은 환경(MissingPluginException)에서는
//   Directory.systemTemp로 안전하게 fallback한다.
// · 예전 systemTemp에 남아 있는 파일은 영구 폴더에 아직 없을 때 최초 1회 복사 이관한다
//   (이관 성공 후에만 원본 삭제 · 실패 시 원본 유지).

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

Directory? _resolvedDir;
Future<Directory>? _pendingDirFuture;
Directory? _debugDirOverride;

/// 이미 조회된 저장 폴더 (조회 전이면 null) — 동기 저장 경로 보조용
Directory? get appStorageDirSync => _debugDirOverride ?? _resolvedDir;

/// 테스트 전용 — 플랫폼 채널 없이 영구 저장 폴더를 지정한다. null이면 지정과 캐시를 해제한다.
void debugSetAppStorageDir(Directory? dir) {
  _debugDirOverride = dir;
  _pendingDirFuture = null;
  _resolvedDir = null;
}

/// 앱 영구 저장 폴더를 돌려준다 (최초 1회 조회 후 Directory 값을 캐시).
/// · Android: getApplicationSupportDirectory() → 앱 전용 files/ 폴더 (업데이트 후에도 유지)
/// · 플랫폼 채널 미등록(MissingPluginException) · 플랫폼 오류: Directory.systemTemp로 fallback
/// · 캐시는 완료된 Directory 값만 남기고, 진행 중 Future는 완료 즉시 비운다
///   (위젯 테스트처럼 테스트마다 FakeAsync 영역이 바뀌는 환경에서도 안전).
Future<Directory> resolveAppStorageDir() async {
  final override = _debugDirOverride;
  if (override != null) {
    await _ensureDirectoryExists(override);
    _resolvedDir = override;
    return override;
  }
  final resolved = _resolvedDir;
  if (resolved != null) return resolved;
  final pending = _pendingDirFuture ??= _resolveAppStorageDirImpl();
  try {
    return await pending;
  } finally {
    if (identical(_pendingDirFuture, pending)) _pendingDirFuture = null;
  }
}

Future<Directory> _resolveAppStorageDirImpl() async {
  Directory dir;
  try {
    dir = await getApplicationSupportDirectory();
  } on MissingPluginException {
    // 단위 테스트 · 플랫폼 채널 미등록 — 임시 폴더로 안전하게 대체
    _resolvedDir = Directory.systemTemp;
    return _resolvedDir!;
  } catch (_) {
    // PlatformException 등 플랫폼 오류에도 앱이 멈추지 않도록 안전하게 대체
    _resolvedDir = Directory.systemTemp;
    return _resolvedDir!;
  }
  await _ensureDirectoryExists(dir);
  _resolvedDir = dir;
  return dir;
}

Future<void> _ensureDirectoryExists(Directory dir) async {
  try {
    if (!dir.existsSync()) await dir.create(recursive: true);
  } catch (_) {
    // 폴더 생성 실패 — 이후 파일 쓰기는 try/catch로 안전하게 무시된다.
  }
}

/// 앱 영구 저장 폴더 안의 [fileName] 파일 경로를 돌려주고,
/// 예전 `systemTemp/<fileName>` 파일이 남아 있으면 최초 1회 이관한다.
Future<File> resolveAppStorageFile(String fileName) async {
  final dir = await resolveAppStorageDir();
  final file = File('${dir.path}${Platform.pathSeparator}$fileName');
  await migrateLegacySystemTempFile(file, fileName);
  return file;
}

/// 예전 `systemTemp/<legacyFileName>` 파일을 [target]으로 최초 1회 이관한다.
/// · [target]이 이미 있으면 영구 폴더 파일을 우선한다 (덮어쓰지 않는다).
/// · [target]과 원본 경로가 같으면(fallback 환경) 아무것도 하지 않는다.
/// · 복사에 성공했을 때만 원본을 지운다. 실패해도 예외를 던지지 않는다.
Future<bool> migrateLegacySystemTempFile(File target, String legacyFileName) async {
  try {
    final legacy = File('${Directory.systemTemp.path}${Platform.pathSeparator}$legacyFileName');
    if (_samePath(legacy, target)) return false;
    if (target.existsSync() || !legacy.existsSync()) return false;
    try {
      final parent = target.parent;
      if (!parent.existsSync()) await parent.create(recursive: true);
    } catch (_) {
      // 부모 폴더 생성 실패 시 아래 복사에서 예외를 잡는다.
    }
    await legacy.copy(target.path);
    try {
      await legacy.delete();
    } catch (_) {
      // 이관은 됐고 원본만 남았을 뿐 — 다음 로드에도 target이 우선이라 문제없다.
    }
    return true;
  } catch (_) {
    return false;
  }
}

bool _samePath(File a, File b) {
  try {
    return a.absolute.path == b.absolute.path;
  } catch (_) {
    return a.path == b.path;
  }
}
