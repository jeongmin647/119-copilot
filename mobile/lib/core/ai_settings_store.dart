// 119 약물스캔 — AI 판독 설정 저장소 (v2.18 · 2단계 하이브리드 AI · 기본 모델 gemini-3.5-flash-lite)
// · 모드 1(기본): 외부망 · Gemini API 직접 호출 (generativelanguage.googleapis.com)
// · 모드 2: 내부망 · OpenAI 호환 로컬 AI 서버 (사내 vLLM / FastAPI / Ollama 주소)
// · v2.18: Android 영구 저장 폴더(path_provider)의 pillscan_ai_settings.json 파일에 try/catch로 안전하게 저장해
//   앱 업데이트(APK 덮어쓰기) 후에도 API 키·모델 설정이 유지되도록 한다. (파일이 없거나 깨져 있어도 기본 설정으로 시작)
//   예전 systemTemp의 파일은 최초 비동기 로드 시 영구 폴더로 자동 이관된다.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'ai_vision_client.dart' show normalizeLocalChatUrl;
import 'app_storage.dart';

/// AI 판독 제공자 모드
enum AiProvider {
  /// 모드 1(기본) — 외부망 · Gemini API 직접 호출
  gemini,

  /// 모드 2 — 내부망 · OpenAI 호환 로컬 AI 서버
  localOpenAi,
}

/// AI 판독 설정 값 묶음 (모드 · Gemini 키/모델 · 로컬 서버 주소/모델/선택 키)
class AiSettings {
  /// 모드 1(기본) Gemini 모델명 (v2.11: gemini-3.5-flash-lite)
  static const String geminiDefaultModel = 'gemini-3.5-flash-lite';

  final AiProvider provider;
  final String geminiApiKey;
  final String geminiModel;
  final String localUrl;
  final String localModel;
  final String localApiKey;

  const AiSettings({
    this.provider = AiProvider.gemini,
    this.geminiApiKey = '',
    this.geminiModel = geminiDefaultModel,
    this.localUrl = '',
    this.localModel = '',
    this.localApiKey = '',
  });

  bool get isGemini => provider == AiProvider.gemini;

  /// 실제 호출에 쓰는 Gemini 모델명 (비어 있으면 기본값 gemini-3.5-flash-lite)
  String get effectiveGeminiModel {
    final m = geminiModel.trim();
    return m.isEmpty ? geminiDefaultModel : m;
  }

  String get effectiveLocalUrl => localUrl.trim();

  String get effectiveLocalModel => localModel.trim();

  /// 키 미설정 · 서버 주소/모델 미입력 등 판독에 설정이 모자란 상태인지
  bool get isConfigured => isGemini
      ? geminiApiKey.trim().isNotEmpty
      : (effectiveLocalUrl.isNotEmpty && effectiveLocalModel.isNotEmpty);

  String get missingHint => isGemini
      ? 'Gemini API 키를 입력해 주세요'
      : '로컬 AI 서버 주소와 모델명을 입력해 주세요';

  String get providerLabel => isGemini ? '외부망 · Gemini API' : '내부망 · 로컬 AI 서버';

  String get modelLabel => isGemini
      ? effectiveGeminiModel
      : (effectiveLocalModel.isEmpty ? '모델 미입력' : effectiveLocalModel);

  /// 현재 설정 요약 1줄 (설정 시트 · 카드 배지용)
  String get summaryLine {
    if (!isConfigured) return '$providerLabel · 미설정 ($missingHint)';
    if (isGemini) return '$providerLabel · $effectiveGeminiModel · 키 설정됨';
    return '$providerLabel · $effectiveLocalModel';
  }

  /// v2.29 — 내부망 모드에서 API 키를 설정했는데 `http://` 평문으로 보내는 상태인지
  /// v2.29.1 — 스킴 없이 `192.168.0.10:11434`만 입력해도 normalizeLocalChatUrl()이 http://를 붙여
  ///           평문 전송하므로, 원본 문자열이 아니라 보정된 주소 기준으로 판정한다.
  bool get localApiKeyOverPlainHttp {
    if (isGemini) return false;
    if (localApiKey.trim().isEmpty) return false;
    final normalized = normalizeLocalChatUrl(effectiveLocalUrl).toLowerCase();
    return normalized.startsWith('http://');
  }

  /// v2.29 — AI 판독 카드 상태줄용 — 평문 키 전송 시 1줄 경고를 덧붙인다.
  String get cardStatusLine {
    if (!localApiKeyOverPlainHttp) return summaryLine;
    return '$summaryLine · 경고: http 평문으로 API 키 전송';
  }

  Map<String, dynamic> toJson() => {
        'version': 1,
        'provider': isGemini ? 'gemini' : 'local',
        'gemini_api_key': geminiApiKey,
        'gemini_model': geminiModel,
        'local_url': localUrl,
        'local_model': localModel,
        'local_api_key': localApiKey,
      };

  factory AiSettings.fromJson(Map<String, dynamic> json) {
    String str(String key) {
      final v = json[key];
      return v == null ? '' : '$v'.trim();
    }

    final providerRaw = str('provider').toLowerCase();
    final isLocal = providerRaw == 'local' || providerRaw == 'local_openai' || providerRaw == 'localopenai';
    final geminiModelRaw = str('gemini_model');
    return AiSettings(
      provider: isLocal ? AiProvider.localOpenAi : AiProvider.gemini,
      geminiApiKey: str('gemini_api_key'),
      geminiModel: geminiModelRaw.isEmpty ? geminiDefaultModel : geminiModelRaw,
      localUrl: str('local_url'),
      localModel: str('local_model'),
      localApiKey: str('local_api_key'),
    );
  }

  AiSettings copyWith({
    AiProvider? provider,
    String? geminiApiKey,
    String? geminiModel,
    String? localUrl,
    String? localModel,
    String? localApiKey,
  }) {
    return AiSettings(
      provider: provider ?? this.provider,
      geminiApiKey: geminiApiKey ?? this.geminiApiKey,
      geminiModel: geminiModel ?? this.geminiModel,
      localUrl: localUrl ?? this.localUrl,
      localModel: localModel ?? this.localModel,
      localApiKey: localApiKey ?? this.localApiKey,
    );
  }
}

/// AI 설정 저장소 — 앱 전역에서 하나를 공유(ChangeNotifier)하고,
/// v2.18부터는 Android 영구 저장 폴더(app_storage)의 pillscan_ai_settings.json 파일에 저장한다.
/// · 예전 systemTemp의 파일은 최초 비동기 로드 시 영구 폴더로 자동 이관된다.
class AiSettingsStore extends ChangeNotifier {
  static const String settingsFileName = 'pillscan_ai_settings.json';

  /// v2.17까지의 기본 저장 파일 경로(systemTemp) — 이관 원본 위치 확인용
  static File legacyFile() =>
      File('${Directory.systemTemp.path}${Platform.pathSeparator}$settingsFileName');

  final File? _fixedFile;
  File? _file;
  Future<File?>? _resolving;
  AiSettings _settings = const AiSettings();
  bool _loaded = false;
  bool _disposed = false;
  Future<void>? _loadFuture;

  AiSettingsStore({File? file}) : _fixedFile = file;

  /// 저장 파일 (명시 파일 · 또는 영구 폴더로 확정된 파일 · 로드 전 기본 저장소는 null)
  File? get file => _file ?? _fixedFile;

  AiSettings get settings => _settings;

  bool get isLoaded => _loaded;

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  Future<File?> _ensureFile() async {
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
      final f = await resolveAppStorageFile(settingsFileName);
      _file = f;
      return f;
    } catch (_) {
      return null;
    }
  }

  /// 저장된 설정을 첫 1회 비동기 로드한다. 파일이 없거나 깨져 있어도 기본 설정으로 안전하게 시작한다.
  /// · 영구 폴더 파일을 읽은 뒤 notifyListeners()로 화면·판독 카드를 갱신한다.
  Future<void> load() => _loadFuture ??= _loadImpl();

  Future<void> _loadImpl() async {
    final f = await _ensureFile();
    try {
      if (f != null && f.existsSync()) {
        final raw = f.readAsStringSync();
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) {
          _settings = AiSettings.fromJson(decoded);
        } else if (decoded is Map) {
          _settings = AiSettings.fromJson(Map<String, dynamic>.from(decoded));
        }
      }
    } catch (_) {
      // 깨진 파일 · 읽기 오류 — 기본 설정 유지
    }
    _loaded = true;
    _notify();
  }

  /// 설정을 메모리에 반영하고 파일에 저장한다. 저장에 실패해도 이번 실행 동안은 반영된 값을 쓴다.
  Future<void> save(AiSettings next) async {
    _settings = next;
    _loaded = true;
    final f = await _ensureFile();
    if (f != null) {
      try {
        f.writeAsStringSync(jsonEncode(next.toJson()), flush: true);
      } catch (_) {
        // 저장 실패 — 이번 실행 동안은 메모리 설정으로 동작
      }
    }
    _notify();
  }
}
