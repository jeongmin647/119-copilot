// 119 약물스캔 — 하이브리드 AI 비전 클라이언트 (v2.13 · 2단계 · 기본 Gemini 모델 gemini-3.5-flash-lite)
// · 추가 HTTP 패키지 없이 dart:io HttpClient + dart:convert 만으로 가볍게 동작한다.
// · v2.13: 앱 실행 시 백그라운드 서버 워밍업(warmUpServer — localOpenAi 모드에서 {root}/health 로 GET · 35초 타임아웃 ·
//     모든 실패를 조용히 삼킴) + 촬영/선택 사진 전송 최적화(maxWidth/maxHeight 1024 · imageQuality 78).
// · v2.12: Render 중계 서버가 502/503/504 또는 <!DOCTYPE html> 안내 페이지를 돌려주면
//     - 로컬/중계 서버 모드에서는 첫 502/503 응답 시 약 3초 대기 후 자동 1회 재시도
//     - 그래도 실패하면 원시 HTML을 그대로 보여 주지 않고 친절한 한국어 안내 메시지를 반환한다.
// · 두 가지 모드
//     모드 1(기본) 외부망 · Gemini API 직접 호출 (모델명 미입력 시 기본값 gemini-3.5-flash-lite)
//       POST https://generativelanguage.googleapis.com/v1beta/models/{model}:generateContent?key={apiKey}
//     모드 2 내부망 · OpenAI 호환 로컬 AI 서버
//       POST {사용자 입력 URL}  (예: http://192.168.0.10:11434/v1/chat/completions)
// · AI 프롬프트는 반드시 JSON 응답을 지시하고, 마크다운 코드블록(```json)이 섞여 와도 안전하게 파싱한다.
// · 카메라 촬영 · 사진첩 선택은 image_picker 패키지를 ScanImagePicker 뒤로 감싸 화면과 분리했다.
//   (테스트에서는 가짜 클라이언트 · 가짜 사진 선택기를 주입한다)

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:image_picker/image_picker.dart';

import 'ai_settings_store.dart';
import 'guidelines_data.dart';

/// AI 판독 실패(설정 미비 · 네트워크 · 응답 해석 실패)를 화면에 그대로 보여 줄 수 있는 예외
class AiVisionException implements Exception {
  final String message;

  /// 설정을 손봐야 하는 오류인지 (키·주소 미입력, 400/401/403 등)
  final bool needsSettings;

  const AiVisionException(this.message, {this.needsSettings = false});

  @override
  String toString() => message;
}

// ────────────────────────────── 결과 모델 ──────────────────────────────

/// 낱알 1정 판독 결과 (single_pill)
class AiSinglePillResult {
  final String frontImprint;
  final String backImprint;
  final String shape;
  final String color;
  final String form;
  final double? confidence;
  final String note;

  const AiSinglePillResult({
    this.frontImprint = '',
    this.backImprint = '',
    this.shape = '',
    this.color = '',
    this.form = '',
    this.confidence,
    this.note = '',
  });

  bool get hasImprint => frontImprint.trim().isNotEmpty || backImprint.trim().isNotEmpty;
}

/// 여러 알 판독에서 알약 1개분 (multi_pill.pills[] 원소)
class AiPillGuess {
  final String name;
  final String frontImprint;
  final String backImprint;
  final String shape;
  final String color;
  final String form;
  final double? confidence;
  final String note;

  const AiPillGuess({
    this.name = '',
    this.frontImprint = '',
    this.backImprint = '',
    this.shape = '',
    this.color = '',
    this.form = '',
    this.confidence,
    this.note = '',
  });

  bool get hasImprint => frontImprint.trim().isNotEmpty || backImprint.trim().isNotEmpty;
}

/// 다중 스캔 판독 결과 (multi_pill)
class AiMultiPillResult {
  final List<AiPillGuess> pills;
  final String note;

  const AiMultiPillResult({required this.pills, this.note = ''});
}

/// 처방전 · 약봉투 판독 결과 (rx · 약품명 배열)
class AiRxResult {
  final List<String> drugNames;
  final String note;

  const AiRxResult({required this.drugNames, this.note = ''});
}

// ────────────────────────────── 프롬프트 ──────────────────────────────

const String _jsonOnlyRule = '설명 문장, 마크다운, 코드 블록 없이 JSON만 출력하세요.';

/// 낱알 1정 판독 프롬프트 — 반드시 JSON 객체 하나로 응답하도록 지시
String buildAiSinglePillPrompt() {
  return '''
당신은 119 구급대원의 약물 식별을 돕는 알약 판독 보조입니다.
첨부한 사진에서 알약 1정의 앞면·뒷면 각인과 외형을 읽어 JSON 객체 하나만 출력하세요.
$_jsonOnlyRule

출력 형식:
{
  "front_imprint": "앞면 각인 (없으면 빈 문자열)",
  "back_imprint": "뒷면 각인 (없으면 빈 문자열)",
  "shape": "${shapeOptions.join('|')} 중 하나 (모르면 빈 문자열)",
  "color": "${colorOptions.join('|')} 중 주색상 하나 (모르면 빈 문자열)",
  "form": "${formOptions.join('|')} 중 하나 (모르면 빈 문자열)",
  "confidence": 0.0 ~ 1.0 사이 숫자 (판독 확신도),
  "note": "판독에 참고할 짧은 메모 (한국어, 없으면 빈 문자열)"
}

규칙:
- 각인은 사진에 보이는 글자·숫자만 그대로 적습니다. 보이지 않는 면의 각인을 추측하지 않습니다.
- 한 면만 보이면 보이는 면만 적고 나머지는 빈 문자열로 둡니다.
- 사진이 흐리거나 알약이 없으면 front_imprint·back_imprint를 빈 문자열로 두고 note에 이유를 적습니다.
- 약을 확정하지 말고, 사진에서 읽은 값만 반환합니다.
''';
}

/// 다중 스캔(약포지 · 여러 알) 판독 프롬프트 — pills 배열 JSON
String buildAiMultiPillPrompt() {
  return '''
당신은 119 구급대원의 약물 식별을 돕는 알약 판독 보조입니다.
첨부한 사진에 있는 약포지·여러 알을 알약별로 판독해 JSON 객체 하나만 출력하세요.
$_jsonOnlyRule

출력 형식:
{
  "pills": [
    {
      "name": "약품명이 사진에 보이면 그대로, 없으면 빈 문자열",
      "front_imprint": "앞면 각인 (없으면 빈 문자열)",
      "back_imprint": "뒷면 각인 (없으면 빈 문자열)",
      "shape": "${shapeOptions.join('|')} 중 하나 (모르면 빈 문자열)",
      "color": "${colorOptions.join('|')} 중 주색상 하나 (모르면 빈 문자열)",
      "form": "${formOptions.join('|')} 중 하나 (모르면 빈 문자열)",
      "confidence": 0.0 ~ 1.0 사이 숫자 (판독 확신도),
      "note": "짧은 메모 (한국어, 없으면 빈 문자열)"
    }
  ],
  "note": "전체에 대한 짧은 메모 (없으면 빈 문자열)"
}

규칙:
- 사진에서 구분되는 알약을 하나씩 빠짐없이 나열합니다. 최대 20개까지 적습니다.
- 각인은 사진에 보이는 글자·숫자만 그대로 적습니다. 보이지 않는 각인을 지어내지 않습니다.
- 겹쳐서 각인이 안 보이는 알약은 각인을 빈 문자열로 두고 note에 적습니다.
- 사진에 없는 알약을 만들지 않습니다.
''';
}

/// 처방전 · 약봉투 판독 프롬프트 — drug_names 배열 JSON, 개인정보는 출력 금지
String buildAiRxPrompt() {
  return '''
당신은 119 구급대원의 처방전·약봉투 판독 보조입니다.
첨부한 처방전·약봉투 사진에서 약품명 목록만 읽어 JSON 객체 하나만 출력하세요.
$_jsonOnlyRule

출력 형식:
{
  "drug_names": ["약품명1", "약품명2"],
  "note": "짧은 메모 (없으면 빈 문자열)"
}

규칙:
- 환자 이름, 주민등록번호, 주소, 전화번호, 보험번호 등 개인정보는 절대 출력하지 않습니다.
- 처방전에 적힌 약품명(제품명)을 적힌 순서대로 그대로 적습니다.
- 과자를 줄인 짧은 이름이 아니라 처방전에 적힌 제품명 그대로 적습니다.
- 읽을 수 없는 약품명은 지어내지 말고 생략한 뒤 note에 개수를 적습니다.
- 사진이 처방전·약봉투가 아니면 drug_names를 빈 배열로 두고 note에 이유를 적습니다.
''';
}

// ────────────────────────────── JSON 파싱 ──────────────────────────────

final RegExp _codeFence = RegExp(r'```(?:json|JSON)?\s*([\s\S]*?)\s*```');

/// AI가 마크다운 코드블록(```json ... ```)이나 앞뒤 설명 문장을 섞어 보내도
/// JSON 본문만 안전하게 잘라낸다.
String extractAiJsonPayload(String raw) {
  var s = raw.trim();
  final m = _codeFence.firstMatch(s);
  if (m != null) {
    final inner = (m.group(1) ?? '').trim();
    if (inner.isNotEmpty) s = inner;
  }
  // 코드블록 표시가 닫히지 않고 남아 있으면 제거
  if (s.startsWith('```')) {
    final firstLineEnd = s.indexOf('\n');
    s = firstLineEnd >= 0 ? s.substring(firstLineEnd + 1) : s.replaceFirst('```', '');
  }
  if (s.endsWith('```')) {
    s = s.substring(0, s.length - 3);
  }
  s = s.trim();
  final firstObj = s.indexOf('{');
  final lastObj = s.lastIndexOf('}');
  if (firstObj >= 0 && lastObj > firstObj) {
    return s.substring(firstObj, lastObj + 1);
  }
  final firstArr = s.indexOf('[');
  final lastArr = s.lastIndexOf(']');
  if (firstArr >= 0 && lastArr > firstArr) {
    return s.substring(firstArr, lastArr + 1);
  }
  return s;
}

/// JSON 본문을 디코딩한다 (객체 또는 배열). 실패하면 AiVisionException.
dynamic decodeAiJsonPayload(String raw) {
  final payload = extractAiJsonPayload(raw);
  if (payload.isEmpty) {
    throw const AiVisionException('AI가 빈 응답을 보냈습니다. 다시 시도해 주세요.');
  }
  try {
    return jsonDecode(payload);
  } catch (_) {
    throw const AiVisionException('AI 응답을 해석하지 못했습니다. 다시 시도해 주세요.');
  }
}

String _aiStr(dynamic v) {
  if (v == null) return '';
  if (v is String) return v.trim();
  if (v is num || v is bool) return '$v';
  return '';
}

double? _aiConfidence(dynamic v) {
  double? d;
  if (v is num) {
    d = v.toDouble();
  } else if (v is String) {
    d = double.tryParse(v.trim().replaceAll('%', ''));
    if (d != null && d > 1 && v.contains('%')) d = d / 100;
  }
  if (d == null || d.isNaN || d.isInfinite) return null;
  if (d > 1 && d <= 100) d = d / 100;
  if (d < 0) return null;
  if (d > 1) return null;
  return d;
}

String _firstStr(Map<String, dynamic> m, List<String> keys) {
  for (final k in keys) {
    final s = _aiStr(m[k]);
    if (s.isNotEmpty) return s;
  }
  return '';
}

Map<String, dynamic> _asMap(dynamic v) {
  if (v is Map<String, dynamic>) return v;
  if (v is Map) return Map<String, dynamic>.from(v);
  return <String, dynamic>{};
}

/// single_pill JSON 응답 파싱
AiSinglePillResult parseSinglePillAiResponse(String raw) {
  final decoded = decodeAiJsonPayload(raw);
  Map<String, dynamic> m;
  if (decoded is Map) {
    m = _asMap(decoded);
    final nested = m['single_pill'] ?? m['pill'] ?? m['result'];
    if (nested is Map && !m.containsKey('front_imprint')) {
      m = _asMap(nested);
    }
  } else if (decoded is List && decoded.isNotEmpty && decoded.first is Map) {
    m = _asMap(decoded.first);
  } else {
    throw const AiVisionException('AI 응답 형식이 올바르지 않습니다 (단일 알약 JSON 객체가 필요합니다).');
  }
  return AiSinglePillResult(
    frontImprint: _firstStr(m, ['front_imprint', 'front', 'imprint_front', 'frontImprint']),
    backImprint: _firstStr(m, ['back_imprint', 'back', 'imprint_back', 'backImprint']),
    shape: _firstStr(m, ['shape', 'drug_shape']),
    color: _firstStr(m, ['color', 'colour', 'color_class1']),
    form: _firstStr(m, ['form', 'form_code_name', 'dosage_form']),
    confidence: _aiConfidence(m['confidence']),
    note: _firstStr(m, ['note', 'memo', 'message']),
  );
}

AiPillGuess _parsePillGuess(dynamic raw) {
  final m = _asMap(raw);
  return AiPillGuess(
    name: _firstStr(m, ['name', 'drug_name', 'item_name', 'product_name']),
    frontImprint: _firstStr(m, ['front_imprint', 'front', 'imprint_front', 'frontImprint']),
    backImprint: _firstStr(m, ['back_imprint', 'back', 'imprint_back', 'backImprint']),
    shape: _firstStr(m, ['shape', 'drug_shape']),
    color: _firstStr(m, ['color', 'colour', 'color_class1']),
    form: _firstStr(m, ['form', 'form_code_name', 'dosage_form']),
    confidence: _aiConfidence(m['confidence']),
    note: _firstStr(m, ['note', 'memo']),
  );
}

/// multi_pill JSON 응답 파싱 (pills 배열)
AiMultiPillResult parseMultiPillAiResponse(String raw) {
  final decoded = decodeAiJsonPayload(raw);
  List<dynamic>? list;
  String note = '';
  if (decoded is List) {
    list = decoded;
  } else if (decoded is Map) {
    final m = _asMap(decoded);
    note = _firstStr(m, ['note', 'memo', 'message']);
    final p = m['pills'] ?? m['items'] ?? m['results'] ?? m['medications'];
    if (p is List) {
      list = p;
    } else if (m.containsKey('front_imprint') || m.containsKey('back_imprint') || m.containsKey('front')) {
      // 모델이 알약 1개를 객체 하나로 보낸 경우도 받아 준다.
      list = [m];
    }
  }
  if (list == null) {
    throw const AiVisionException('AI 응답 형식이 올바르지 않습니다 (pills 배열이 필요합니다).');
  }
  final pills = <AiPillGuess>[];
  for (final e in list) {
    if (e is Map) {
      final g = _parsePillGuess(e);
      if (g.hasImprint || g.name.isNotEmpty || g.shape.isNotEmpty || g.color.isNotEmpty || g.note.isNotEmpty) {
        pills.add(g);
      }
    } else if (e is String && e.trim().isNotEmpty) {
      pills.add(AiPillGuess(name: e.trim()));
    }
  }
  return AiMultiPillResult(pills: pills, note: note);
}

/// rx JSON 응답 파싱 (drug_names 배열, 중복 제거 · 순서 유지)
AiRxResult parseRxAiResponse(String raw) {
  final decoded = decodeAiJsonPayload(raw);
  List<dynamic>? list;
  String note = '';
  if (decoded is List) {
    list = decoded;
  } else if (decoded is Map) {
    final m = _asMap(decoded);
    note = _firstStr(m, ['note', 'memo', 'message']);
    final d = m['drug_names'] ?? m['drugNames'] ?? m['drugs'] ?? m['medications'] ?? m['medicines'];
    if (d is List) {
      list = d;
    } else if (d is String) {
      list = d.split(RegExp(r'[,\n;/]'));
    }
  }
  if (list == null) {
    throw const AiVisionException('AI 응답 형식이 올바르지 않습니다 (drug_names 배열이 필요합니다).');
  }
  final names = <String>[];
  final seen = <String>{};
  for (final e in list) {
    final s = _aiStr(e);
    if (s.isEmpty) continue;
    final key = s.replaceAll(RegExp(r'\s+'), '').toLowerCase();
    if (seen.add(key)) names.add(s);
    if (names.length >= 40) break;
  }
  return AiRxResult(drugNames: names, note: note);
}

// ────────────────────────────── 요청 조립 · 응답 추출 (순수 함수) ──────────────────────────────

/// 모드 1 Gemini 엔드포인트 URL
Uri buildGeminiEndpoint(AiSettings settings) {
  var model = settings.effectiveGeminiModel.trim();
  if (model.startsWith('models/')) model = model.substring('models/'.length);
  final key = Uri.encodeQueryComponent(settings.geminiApiKey.trim());
  return Uri.parse('https://generativelanguage.googleapis.com/v1beta/models/$model:generateContent?key=$key');
}

/// 모드 1 Gemini 요청 본문 (inline_data base64 이미지 + JSON 응답 강제)
Map<String, dynamic> buildGeminiRequestBody(String prompt, Uint8List imageBytes, String mimeType) {
  return {
    'contents': [
      {
        'role': 'user',
        'parts': [
          {'text': prompt},
          {
            'inline_data': {'mime_type': mimeType, 'data': base64Encode(imageBytes)},
          },
        ],
      },
    ],
    'generationConfig': {
      'temperature': 0.1,
      'responseMimeType': 'application/json',
    },
  };
}

/// 모드 2 로컬 AI 서버 주소 보정
/// · 스킴이 없으면 http:// 를 붙인다.
/// · 끝이 /v1 이거나 경로가 비어 있으면 OpenAI 호환 경로(/v1/chat/completions, /chat/completions)를 붙인다.
/// · 그 밖의 사내 vLLM/FastAPI 사용자 지정 경로는 그대로 쓴다.
String normalizeLocalChatUrl(String raw) {
  var u = raw.trim();
  if (u.isEmpty) return '';
  if (!u.toLowerCase().startsWith('http://') && !u.toLowerCase().startsWith('https://')) {
    u = 'http://$u';
  }
  while (u.endsWith('/')) {
    u = u.substring(0, u.length - 1);
  }
  final lower = u.toLowerCase();
  if (lower.endsWith('/chat/completions')) return u;
  final uri = Uri.tryParse(u);
  final path = uri == null ? '' : uri.path;
  if (path.isEmpty || path == '/') return '$u/v1/chat/completions';
  if (lower.endsWith('/v1')) return '$u/chat/completions';
  return u;
}

/// v2.13 — 로컬/중계 서버 주소에서 워밍업용 상태 확인 주소({root}/health)를 만든다.
/// · 스킴이 없으면 http:// 를 붙이고, 끝의 /chat/completions · /v1 · / 를 차례로 정리한 뒤 /health 를 붙인다.
///   https://xxxx.onrender.com/v1/chat/completions → https://xxxx.onrender.com/health
///   http://192.168.0.10:11434/v1 → http://192.168.0.10:11434/health
///   http://192.168.0.10:11434/ → http://192.168.0.10:11434/health
String buildLocalHealthUrl(String raw) {
  var u = raw.trim();
  if (u.isEmpty) return '';
  if (!u.toLowerCase().startsWith('http://') && !u.toLowerCase().startsWith('https://')) {
    u = 'http://$u';
  }
  var stripped = true;
  while (stripped) {
    stripped = false;
    while (u.endsWith('/')) {
      u = u.substring(0, u.length - 1);
      stripped = true;
    }
    final lower = u.toLowerCase();
    if (lower.endsWith('/chat/completions')) {
      u = u.substring(0, u.length - '/chat/completions'.length);
      stripped = true;
    } else if (lower.endsWith('/v1')) {
      u = u.substring(0, u.length - '/v1'.length);
      stripped = true;
    }
  }
  if (u.isEmpty) return '';
  return '$u/health';
}

/// 모드 2 OpenAI 호환 요청 본문 (image_url data URL + JSON 응답 지시)
Map<String, dynamic> buildLocalChatRequestBody(
  String model,
  String prompt,
  Uint8List imageBytes,
  String mimeType,
) {
  return {
    'model': model,
    'messages': [
      {
        'role': 'system',
        'content': '당신은 119 구급대원의 약물 식별 보조입니다. 반드시 JSON 객체 하나만 출력하세요.',
      },
      {
        'role': 'user',
        'content': [
          {'type': 'text', 'text': prompt},
          {
            'type': 'image_url',
            'image_url': {'url': 'data:$mimeType;base64,${base64Encode(imageBytes)}'},
          },
        ],
      },
    ],
    'temperature': 0.1,
    'max_tokens': 1200,
    'stream': false,
  };
}

/// 모드 1 Gemini 응답에서 텍스트 조각을 꺼낸다.
String extractGeminiText(String responseBody) {
  dynamic decoded;
  try {
    decoded = jsonDecode(responseBody);
  } catch (_) {
    throw const AiVisionException('AI 서버 응답을 해석하지 못했습니다.');
  }
  final root = _asMap(decoded);
  final feedback = _asMap(root['promptFeedback']);
  if (feedback['blockReason'] != null) {
    throw AiVisionException('AI가 이 사진을 차단했습니다 (${feedback['blockReason']}). 다른 사진으로 시도해 주세요.');
  }
  final candidates = root['candidates'];
  if (candidates is List && candidates.isNotEmpty) {
    final first = _asMap(candidates.first);
    final content = _asMap(first['content']);
    final parts = content['parts'];
    if (parts is List) {
      final buf = StringBuffer();
      for (final p in parts) {
        if (p is Map && p['text'] != null) buf.write('${p['text']}');
      }
      if (buf.isNotEmpty) return buf.toString();
    }
    final finish = first['finishReason'];
    if (finish != null && finish != 'STOP' && finish != 'MAX_TOKENS') {
      throw AiVisionException('AI가 판독을 마치지 못했습니다 ($finish). 다시 시도해 주세요.');
    }
  }
  throw const AiVisionException('AI 응답이 비어 있습니다. 다시 시도해 주세요.');
}

/// 모드 2 OpenAI 호환 응답에서 텍스트를 꺼낸다 (choices[0].message.content).
String extractLocalChatText(String responseBody) {
  dynamic decoded;
  try {
    decoded = jsonDecode(responseBody);
  } catch (_) {
    throw const AiVisionException('AI 서버 응답을 해석하지 못했습니다.');
  }
  final root = _asMap(decoded);
  final choices = root['choices'];
  if (choices is List && choices.isNotEmpty) {
    final first = _asMap(choices.first);
    final message = _asMap(first['message']);
    final content = message['content'];
    if (content is String && content.trim().isNotEmpty) return content;
    if (content is List) {
      final buf = StringBuffer();
      for (final p in content) {
        if (p is Map && p['text'] != null) buf.write('${p['text']}');
      }
      if (buf.isNotEmpty) return buf.toString();
    }
    final legacy = first['text'];
    if (legacy is String && legacy.trim().isNotEmpty) return legacy;
  }
  final err = root['error'];
  if (err is Map && err['message'] != null) {
    throw AiVisionException('AI 서버 오류: ${_shorten('${err['message']}')}');
  }
  throw const AiVisionException('AI 응답이 비어 있습니다. 다시 시도해 주세요.');
}

String _shorten(String s, {int max = 180}) {
  final oneLine = s.replaceAll(RegExp(r'\s+'), ' ').trim();
  return oneLine.length <= max ? oneLine : '${oneLine.substring(0, max)}…';
}

// ────────────────────────────── 502/503 · HTML 응답 처리 (v2.12) ──────────────────────────────

/// 서버 일시 장애(게이트웨이) 상태 코드인지
bool isGatewayErrorStatus(int statusCode) =>
    statusCode == 502 || statusCode == 503 || statusCode == 504;

/// 응답 본문이 Render/프록시의 HTML 안내 페이지인지
bool looksLikeHtmlResponse(String body) {
  final s = body.trimLeft().toLowerCase();
  return s.startsWith('<!doctype html') || s.startsWith('<html');
}

/// 중계 서버(Render)가 502/503/504 또는 HTML을 돌려줬을 때의 친절한 안내 문구
String relayUnavailableMessage(int statusCode) {
  final code = statusCode == 504 ? '504' : '502/503';
  return '중계 서버가 깨어나는 중이거나 일시 응답 지연입니다(HTTP $code). 10초 뒤 다시 시도해 주세요.';
}

/// Gemini 등 외부 AI 서버가 502/503/504 를 돌려줬을 때의 안내 문구
String aiGatewayErrorMessage(int statusCode) {
  final code = isGatewayErrorStatus(statusCode) ? statusCode : 502;
  return 'AI 서버가 일시적으로 응답하지 않습니다(HTTP $code). 잠시 후 다시 시도해 주세요.';
}

// ────────────────────────────── 클라이언트 ──────────────────────────────

/// 화면이 기대하는 AI 판독 클라이언트 인터페이스 (테스트에서는 가짜 클라이언트를 주입)
abstract class AiVisionClient {
  Future<AiSinglePillResult> analyzeSinglePill(
    AiSettings settings,
    Uint8List imageBytes, {
    String mimeType = 'image/jpeg',
  });

  Future<AiMultiPillResult> analyzeMultiplePills(
    AiSettings settings,
    Uint8List imageBytes, {
    String mimeType = 'image/jpeg',
  });

  Future<AiRxResult> analyzePrescription(
    AiSettings settings,
    Uint8List imageBytes, {
    String mimeType = 'image/jpeg',
  });

  /// v2.13 — 앱 실행 시 내부망/중계 서버를 미리 깨워 두는 백그라운드 워밍업.
  /// · localOpenAi 모드이고 서버 주소가 있을 때만 {root}/health 로 GET (타임아웃 35초).
  /// · 어떤 실패(타임아웃 · 네트워크 없음 · 오프라인 · 502/503 등)도 throw하지 않고 조용히 삼킨다.
  Future<void> warmUpServer(AiSettings settings);
}

/// v2.12 — HTTP 응답 한 건 (상태 코드 + 본문). 테스트에서 502/503 응답을 주입할 때도 쓴다.
class AiHttpReply {
  final int statusCode;
  final String body;

  const AiHttpReply(this.statusCode, this.body);
}

/// v2.12 — HTTP 전송 계층 (기본은 dart:io HttpClient · 테스트에서는 가짜 전송 함수를 주입)
typedef AiHttpSender = Future<AiHttpReply> Function(Uri uri, String body, Map<String, String> headers);

/// v2.13 — 워밍업 GET 전용 전송 계층 (테스트 주입용 · 없으면 httpSender를 빈 본문으로 재사용하거나 dart:io HttpClient로 전송)
typedef AiHttpGetSender = Future<AiHttpReply> Function(Uri uri, Map<String, String> headers);

/// dart:io HttpClient 로 Gemini(모드 1) · OpenAI 호환 로컬 서버(모드 2)를 호출하는 실제 클라이언트
class HttpAiVisionClient implements AiVisionClient {
  final HttpClient Function() _clientFactory;
  final Duration timeout;

  /// v2.12 — 중계 서버 502/503 첫 응답 후 자동 재시도 전 대기 시간 (기본 3초)
  final Duration gatewayRetryDelay;

  /// v2.13 — 앱 실행 시 서버 워밍업 GET(/health) 타임아웃 (기본 35초)
  final Duration warmUpTimeout;

  /// v2.12 — 테스트용 전송 함수 주입 (없으면 dart:io HttpClient로 실제 전송)
  final AiHttpSender? _httpSender;

  /// v2.13 — 워밍업 GET 전용 테스트 전송 함수 (없으면 httpSender가 주입돼 있을 때 빈 본문으로 그것을 재사용)
  final AiHttpGetSender? _httpGetSender;

  HttpAiVisionClient({
    HttpClient Function()? clientFactory,
    this.timeout = const Duration(seconds: 60),
    this.gatewayRetryDelay = const Duration(seconds: 3),
    this.warmUpTimeout = const Duration(seconds: 35),
    AiHttpSender? httpSender,
    AiHttpGetSender? httpGetSender,
  })  : _clientFactory = clientFactory ?? HttpClient.new,
        _httpSender = httpSender,
        _httpGetSender = httpGetSender;

  @override
  Future<AiSinglePillResult> analyzeSinglePill(
    AiSettings settings,
    Uint8List imageBytes, {
    String mimeType = 'image/jpeg',
  }) async {
    final text = await _complete(settings, buildAiSinglePillPrompt(), imageBytes, mimeType);
    return parseSinglePillAiResponse(text);
  }

  @override
  Future<AiMultiPillResult> analyzeMultiplePills(
    AiSettings settings,
    Uint8List imageBytes, {
    String mimeType = 'image/jpeg',
  }) async {
    final text = await _complete(settings, buildAiMultiPillPrompt(), imageBytes, mimeType);
    return parseMultiPillAiResponse(text);
  }

  @override
  Future<AiRxResult> analyzePrescription(
    AiSettings settings,
    Uint8List imageBytes, {
    String mimeType = 'image/jpeg',
  }) async {
    final text = await _complete(settings, buildAiRxPrompt(), imageBytes, mimeType);
    return parseRxAiResponse(text);
  }

  @override
  Future<void> warmUpServer(AiSettings settings) async {
    try {
      // 조건: 내부망/중계(localOpenAi) 모드이고 서버 주소가 입력돼 있을 때만
      if (settings.provider != AiProvider.localOpenAi) return;
      final raw = settings.localUrl.trim();
      if (raw.isEmpty) return;
      final uri = Uri.tryParse(buildLocalHealthUrl(raw));
      if (uri == null || !(uri.isScheme('http') || uri.isScheme('https')) || uri.host.isEmpty) return;
      final headers = <String, String>{HttpHeaders.acceptHeader: 'application/json'};
      final getSender = _httpGetSender;
      if (getSender != null) {
        await getSender(uri, headers).timeout(warmUpTimeout);
        return;
      }
      final postSender = _httpSender;
      if (postSender != null) {
        // 기존 httpSender 주입 구조 호환 — 빈 본문으로 같은 전송 계층에 GET 워밍업을 보낸다.
        await postSender(uri, '', headers).timeout(warmUpTimeout);
        return;
      }
      final client = _clientFactory();
      try {
        await _sendGet(client, uri, headers).timeout(warmUpTimeout);
      } finally {
        client.close(force: true);
      }
    } catch (_) {
      // 워밍업은 체감 속도용 — 타임아웃 · 네트워크 없음 · 오프라인 · 502/503 등 어떤 실패도 조용히 삼킨다.
    }
  }

  Future<AiHttpReply> _sendGet(HttpClient client, Uri uri, Map<String, String> headers) async {
    final request = await client.getUrl(uri);
    for (final e in headers.entries) {
      request.headers.set(e.key, e.value);
    }
    final response = await request.close();
    final text = await utf8.decoder.bind(response).join();
    return AiHttpReply(response.statusCode, text);
  }

  Future<String> _complete(
    AiSettings settings,
    String prompt,
    Uint8List imageBytes,
    String mimeType,
  ) async {
    if (!settings.isConfigured) {
      throw AiVisionException('AI 설정이 필요합니다 — ${settings.missingHint}', needsSettings: true);
    }
    if (imageBytes.isEmpty) {
      throw const AiVisionException('사진이 비어 있습니다. 다시 촬영해 주세요.');
    }
    final client = _clientFactory();
    try {
      if (settings.isGemini) {
        return await _postGemini(client, settings, prompt, imageBytes, mimeType);
      }
      return await _postLocal(client, settings, prompt, imageBytes, mimeType);
    } on AiVisionException {
      rethrow;
    } on TimeoutException {
      throw const AiVisionException('AI 서버 응답이 없습니다(시간 초과). 네트워크와 서버 상태를 확인해 주세요.');
    } on HandshakeException {
      throw const AiVisionException('AI 서버와 보안 연결(HTTPS)에 실패했습니다. 주소를 확인해 주세요.', needsSettings: true);
    } on SocketException catch (e) {
      final mode = settings.isGemini ? '인터넷 연결' : '내부망 연결과 서버 주소';
      throw AiVisionException('AI 서버에 연결하지 못했습니다. $mode를 확인해 주세요. (${e.osError?.message ?? e.message})');
    } on HttpException catch (e) {
      throw AiVisionException('AI 서버 통신 오류: ${_shorten(e.message)}');
    } catch (e) {
      throw AiVisionException('AI 판독 중 오류가 발생했습니다: ${_shorten('$e')}');
    } finally {
      client.close(force: true);
    }
  }

  Future<String> _postGemini(
    HttpClient client,
    AiSettings settings,
    String prompt,
    Uint8List imageBytes,
    String mimeType,
  ) async {
    final uri = buildGeminiEndpoint(settings);
    final body = jsonEncode(buildGeminiRequestBody(prompt, imageBytes, mimeType));
    final respText = await _postJson(
      client,
      uri,
      body,
      headers: const {},
      relayMode: false,
    );
    return extractGeminiText(respText);
  }

  Future<String> _postLocal(
    HttpClient client,
    AiSettings settings,
    String prompt,
    Uint8List imageBytes,
    String mimeType,
  ) async {
    final url = normalizeLocalChatUrl(settings.effectiveLocalUrl);
    final uri = Uri.tryParse(url);
    if (uri == null || !(uri.isScheme('http') || uri.isScheme('https')) || uri.host.isEmpty) {
      throw const AiVisionException('로컬 AI 서버 주소가 올바르지 않습니다. 예: http://192.168.0.10:11434/v1/chat/completions', needsSettings: true);
    }
    final body = jsonEncode(buildLocalChatRequestBody(settings.effectiveLocalModel, prompt, imageBytes, mimeType));
    final headers = <String, String>{};
    final key = settings.localApiKey.trim();
    if (key.isNotEmpty) headers['Authorization'] = 'Bearer $key';
    final respText = await _postJson(client, uri, body, headers: headers, relayMode: true);
    return extractLocalChatText(respText);
  }

  Future<String> _postJson(
    HttpClient client,
    Uri uri,
    String body, {
    required Map<String, String> headers,
    required bool relayMode,
  }) async {
    var reply = await _send(client, uri, body, headers);
    // v2.12 — 로컬/중계 서버 모드에서 첫 502/503(또는 HTML 안내 페이지)이면 약 3초 뒤 자동 1회 재시도
    if (relayMode && _isRetryableGatewayReply(reply)) {
      await Future<void>.delayed(gatewayRetryDelay);
      reply = await _send(client, uri, body, headers);
    }
    final status = reply.statusCode;
    // v2.12 — 502/503/504 또는 <!DOCTYPE html> 본문이면 원시 HTML을 노출하지 않고 친절한 안내를 돌려준다
    if (isGatewayErrorStatus(status) || looksLikeHtmlResponse(reply.body)) {
      if (relayMode) {
        throw AiVisionException(relayUnavailableMessage(status));
      }
      throw AiVisionException(aiGatewayErrorMessage(status));
    }
    if (status < 200 || status >= 300) {
      final detail = _extractServerError(reply.body);
      final authIssue = status == 400 || status == 401 || status == 403;
      final prefix = authIssue ? 'AI 설정을 확인해 주세요' : 'AI 서버 오류';
      throw AiVisionException(
        '$prefix (HTTP $status)${detail.isEmpty ? '' : ': $detail'}',
        needsSettings: authIssue,
      );
    }
    return reply.body;
  }

  bool _isRetryableGatewayReply(AiHttpReply reply) {
    // 자동 재시도는 첫 502/503 일 때만 (504 · HTML 단독 응답은 재시도 없이 안내)
    return reply.statusCode == 502 || reply.statusCode == 503;
  }

  Future<AiHttpReply> _send(HttpClient client, Uri uri, String body, Map<String, String> headers) {
    final sender = _httpSender;
    if (sender != null) return sender(uri, body, headers);
    return _sendJson(client, uri, body, headers: headers);
  }

  Future<AiHttpReply> _sendJson(
    HttpClient client,
    Uri uri,
    String body, {
    required Map<String, String> headers,
  }) async {
    final request = await client.postUrl(uri).timeout(timeout);
    request.headers.contentType = ContentType.json;
    request.headers.set(HttpHeaders.acceptHeader, 'application/json');
    for (final e in headers.entries) {
      request.headers.set(e.key, e.value);
    }
    request.add(utf8.encode(body));
    final response = await request.close().timeout(timeout);
    final text = await utf8.decoder.bind(response).join().timeout(timeout);
    return AiHttpReply(response.statusCode, text);
  }

  String _extractServerError(String body) {
    if (looksLikeHtmlResponse(body)) return '';
    try {
      final decoded = jsonDecode(body);
      final root = _asMap(decoded);
      final err = root['error'];
      if (err is Map && err['message'] != null) return _shorten('${err['message']}');
      if (err is String) return _shorten(err);
      if (root['detail'] != null) return _shorten('${root['detail']}');
      if (root['message'] != null) return _shorten('${root['message']}');
    } catch (_) {}
    return _shorten(body);
  }
}

// ────────────────────────────── 사진 선택 (image_picker) ──────────────────────────────

/// 선택한 사진 1장의 바이트와 형식
class ScanImage {
  final Uint8List bytes;
  final String mimeType;
  final String name;

  const ScanImage({required this.bytes, this.mimeType = 'image/jpeg', this.name = ''});
}

/// 카메라 촬영 · 사진첩 선택 인터페이스 (테스트에서는 가짜 선택기를 주입)
abstract class ScanImagePicker {
  Future<ScanImage?> captureFromCamera();

  Future<ScanImage?> pickFromGallery();
}

/// 파일 이름 확장자로 MIME 형식 추측
String guessImageMimeType(String name) {
  final lower = name.toLowerCase();
  if (lower.endsWith('.png')) return 'image/png';
  if (lower.endsWith('.webp')) return 'image/webp';
  if (lower.endsWith('.gif')) return 'image/gif';
  if (lower.endsWith('.heic') || lower.endsWith('.heif')) return 'image/heic';
  return 'image/jpeg';
}

/// v2.13 — 촬영/선택 사진 전송 최적화: 긴 변 1024px · JPEG 품질 78
/// (각인 · 처방전 가독성은 유지하면서 모바일 업로드 용량과 전송 시간을 줄인다)
const double scanImageMaxEdge = 1024;
const int scanImageQuality = 78;

/// image_picker 패키지를 사용하는 실제 사진 선택기
class ImagePickerAdapter implements ScanImagePicker {
  final ImagePicker _picker;

  ImagePickerAdapter({ImagePicker? picker}) : _picker = picker ?? ImagePicker();

  @override
  Future<ScanImage?> captureFromCamera() => _pick(ImageSource.camera, '카메라');

  @override
  Future<ScanImage?> pickFromGallery() => _pick(ImageSource.gallery, '사진첩');

  Future<ScanImage?> _pick(ImageSource source, String label) async {
    try {
      final file = await _picker.pickImage(
        source: source,
        maxWidth: scanImageMaxEdge,
        maxHeight: scanImageMaxEdge,
        imageQuality: scanImageQuality,
      );
      if (file == null) return null; // 사용자가 취소
      final bytes = await file.readAsBytes();
      if (bytes.isEmpty) {
        throw AiVisionException('$label에서 빈 사진을 가져왔습니다. 다시 시도해 주세요.');
      }
      return ScanImage(bytes: bytes, mimeType: guessImageMimeType(file.name), name: file.name);
    } on AiVisionException {
      rethrow;
    } catch (_) {
      throw AiVisionException('$label에서 사진을 가져오지 못했습니다. 카메라·사진 권한을 확인해 주세요.');
    }
  }
}

// ────────────────────────────── 앱 전역 공급 (AiScope) ──────────────────────────────

/// 화면이 쓰는 AI 서비스 묶음 (설정 저장소 · 판독 클라이언트 · 사진 선택기)
class AiServices {
  final AiSettingsStore store;
  final AiVisionClient client;
  final ScanImagePicker picker;

  const AiServices({required this.store, required this.client, required this.picker});
}

/// 앱을 감싸 모든 탭·상단 바가 같은 AI 설정 저장소와 클라이언트를 공유하게 한다.
/// 테스트에서는 가짜 클라이언트 · 가짜 사진 선택기를 담은 AiScope로 감싸면 된다.
class AiScope extends InheritedNotifier<AiSettingsStore> {
  final AiVisionClient client;
  final ScanImagePicker picker;

  const AiScope({
    super.key,
    required AiSettingsStore store,
    required this.client,
    required this.picker,
    required super.child,
  }) : super(notifier: store);

  AiSettingsStore get store => notifier!;

  /// build 안에서 호출하면 설정 변경 알림을 구독한다 (설정 변경 시 화면 갱신).
  static AiScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AiScope>();

  /// 버튼 콜백 · async 함수 안에서도 안전한 조회 (구독하지 않는다).
  static AiServices? servicesOf(BuildContext context) {
    final scope = context.getInheritedWidgetOfExactType<AiScope>();
    if (scope == null) return null;
    return AiServices(store: scope.store, client: scope.client, picker: scope.picker);
  }
}

AiServices? _fallbackAiServices;

/// AiScope 없이 단독으로 띄운 화면(기존 테스트 · 단독 프리뷰)용 기본 서비스
AiServices get defaultAiServices => _fallbackAiServices ??= AiServices(
      store: AiSettingsStore()..load(),
      client: HttpAiVisionClient(),
      picker: ImagePickerAdapter(),
    );

/// 현재 위젯 트리의 AI 서비스 (AiScope가 있으면 그것을, 없으면 기본 서비스를 쓴다)
AiServices aiServicesOf(BuildContext context) => AiScope.servicesOf(context) ?? defaultAiServices;
