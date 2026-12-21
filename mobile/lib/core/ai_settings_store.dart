// 119 약물스캔 — AI 판독 설정 저장소 (v2.11 · 2단계 하이브리드 AI · 기본 모델 gemini-3.5-flash-lite)
// · 모드 1(기본): 외부망 · Gemini API 직접 호출 (generativelanguage.googleapis.com)
// · 모드 2: 내부망 · OpenAI 호환 로컬 AI 서버 (사내 vLLM / FastAPI / Ollama 주소)
// · 설정은 시스템 임시 폴더의 pillscan_ai_settings.json 파일에 try/catch로 안전하게 저장해
//   앱을 다시 실행해도 유지되도록 한다. (파일이 없거나 깨져 있어도 기본 설정으로 시작)

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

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
/// 시스템 임시 폴더의 pillscan_ai_settings.json 파일에 저장한다.
class AiSettingsStore extends ChangeNotifier {
  static const String settingsFileName = 'pillscan_ai_settings.json';

  /// 기본 저장 파일 경로: ${Directory.systemTemp.path}/pillscan_ai_settings.json
  static File defaultFile() =>
      File('${Directory.systemTemp.path}${Platform.pathSeparator}$settingsFileName');

  final File _file;
  AiSettings _settings = const AiSettings();
  bool _loaded = false;

  AiSettingsStore({File? file}) : _file = file ?? defaultFile();

  File get file => _file;

  AiSettings get settings => _settings;

  bool get isLoaded => _loaded;

  /// 저장된 설정을 읽는다. 파일이 없거나 깨져 있어도 기본 설정으로 안전하게 시작한다.
  /// · 작은 JSON 파일 하나라 BookmarkStore와 같이 동기 IO를 try/catch로 감싸 쓴다
  ///   (위젯 테스트·앱 시작 직후에도 예측 가능하게 바로 끝난다).
  Future<void> load() async {
    try {
      if (_file.existsSync()) {
        final raw = _file.readAsStringSync();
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
    notifyListeners();
  }

  /// 설정을 메모리에 반영하고 파일에 저장한다. 저장에 실패해도 이번 실행 동안은 반영된 값을 쓴다.
  Future<void> save(AiSettings next) async {
    _settings = next;
    _loaded = true;
    try {
      _file.writeAsStringSync(jsonEncode(next.toJson()), flush: true);
    } catch (_) {
      // 저장 실패 — 이번 실행 동안은 메모리 설정으로 동작
    }
    notifyListeners();
  }
}
