// 119 약물스캔 — 하이브리드 AI 비전 클라이언트 (v2.29 · 2단계 · 기본 Gemini 모델 gemini-3.5-flash-lite)
// · v2.29: Gemini API 키를 URL 쿼리(?key=) 대신 x-goog-api-key 헤더로 전송 · temperature 제거·maxOutputTokens 2048 ·
//   전처리 실패 시 원본(EXIF/GPS 포함 가능) 전송 차단 · HttpClient 리다이렉트 금지 · 중계 재시도 45s/30s 완화 및 HTML 안내 페이지 재시도 ·
//   처방전 프롬프트에서 미대조 barcode/QR 원문 추출 제거 · buildLocalHealthUrl 쿼리·해시 제거.
// · v2.23: AI 판독 프롬프트 안전 규칙(음각 분할선 문자 오판독 금지 · 두 줄 각인 위→아래 합치기 · 원형 곡선 각인 12시부터 ·
//     무지 면 빈값 · 90°/180°/270° 회전 사진도 글자 방향대로 · 보이지 않는 면 추측 금지 · 색·모양 선택지 짧은 설명) 이식,
//     응답에 분할선(line)·보조색상(color2) 필드 추가, 사진 화질 보강(낱알 1정·다중 스캔 1600px · JPEG 품질 85 ·
//     EXIF 회전 자동 반영(bakeOrientation) · 대비 1.35 · 선명도 1.6 전처리, 처방전 탭은 1024px · 품질 78 + EXIF 회전).
// · v2.20: 다중 스캔 앞면·뒷면 2장 동시 AI 판독 — analyzeMultiplePills에 backImageBytes(옵션)를 추가해
//     한 번의 멀티모달 요청(messages content 배열 image_url 2장 / Gemini inline_data 2장)으로
//     앞면·뒷면을 좌우 대칭 위치·모양·색상 기준으로 짝지어 각 알약의 print_front·print_back을 묶어 판독한다.
//     1장만 보내면 기존 1장 프롬프트·동작 그대로(하위 호환).
// · 추가 HTTP 패키지 없이 dart:io HttpClient + dart:convert 만으로 가볍게 동작한다.
// · v2.13: 앱 실행 시 백그라운드 서버 워밍업(warmUpServer — localOpenAi 모드에서 {root}/health 로 GET · 35초 타임아웃 ·
//     모든 실패를 조용히 삼킴) + 촬영/선택 사진 전송 최적화(maxWidth/maxHeight 1024 · imageQuality 78).
// · v2.12: Render 중계 서버가 502/503/504 또는 <!DOCTYPE html> 안내 페이지를 돌려주면
//     - 로컬/중계 서버 모드에서는 첫 502/503 응답 시 약 3초 대기 후 자동 1회 재시도
//     - 그래도 실패하면 원시 HTML을 그대로 보여 주지 않고 친절한 한국어 안내 메시지를 반환한다.
// · 두 가지 모드
//     모드 1(기본) 외부망 · Gemini API 직접 호출 (모델명 미입력 시 기본값 gemini-3.5-flash-lite)
//       POST https://generativelanguage.googleapis.com/v1beta/models/{model}:generateContent  (헤더 x-goog-api-key: {apiKey})
//     모드 2 내부망 · OpenAI 호환 로컬 AI 서버
//       POST {사용자 입력 URL}  (예: http://192.168.0.10:11434/v1/chat/completions)
// · AI 프롬프트는 반드시 JSON 응답을 지시하고, 마크다운 코드블록(```json)이 섞여 와도 안전하게 파싱한다.
// · 카메라 촬영 · 사진첩 선택은 image_picker 패키지를 ScanImagePicker 뒤로 감싸 화면과 분리했다.
//   (테스트에서는 가짜 클라이언트 · 가짜 사진 선택기를 주입한다)

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';

import 'ai_settings_store.dart';
import 'guidelines_data.dart';
import 'imprint_ocr.dart';
import 'security_utils.dart';

/// 외부 AI 서버 응답 최대 크기 (보안성검토: 비정상 · 과대 응답 차단)
const int maxAiResponseBytes = 2 * 1024 * 1024;

/// AI 응답에서 꺼낸 텍스트 조각의 최대 길이
const int maxAiTextChars = 256 * 1024;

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

  /// v2.23 — 2색 캡슐 보조색상 (단색이면 빈 문자열)
  final String color2;
  final String form;

  /// v2.23 — 분할선 (없음 / +형 / -형 / 기타 / 모름)
  final String line;
  final double? confidence;
  final String note;

  const AiSinglePillResult({
    this.frontImprint = '',
    this.backImprint = '',
    this.shape = '',
    this.color = '',
    this.color2 = '',
    this.form = '',
    this.line = '',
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

  /// v2.23 — 2색 캡슐 보조색상 (단색이면 빈 문자열)
  final String color2;
  final String form;

  /// v2.23 — 분할선 (없음 / +형 / -형 / 기타 / 모름)
  final String line;
  final double? confidence;
  final String note;

  const AiPillGuess({
    this.name = '',
    this.frontImprint = '',
    this.backImprint = '',
    this.shape = '',
    this.color = '',
    this.color2 = '',
    this.form = '',
    this.line = '',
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

/// v2.24 — 약봉투·조제내역서 한 줄 (약품명 · EDI 코드 · 성분명 · 함량)
class RxRow {
  final String name;
  final String ingredient;
  final String strength;
  final String ediCode;
  final bool isUnknown;

  const RxRow({
    this.name = '',
    this.ingredient = '',
    this.strength = '',
    this.ediCode = '',
    this.isUnknown = false,
  });
}

const Set<String> _rxUnknownLabels = {
  '', '모름', '알 수 없음', '알수없음', '확인 불가', '확인불가', '?', '-', 'unknown', 'null', 'none', '읽지 못함', '판독 불가',
};

bool isRxUnknownName(String name) => _rxUnknownLabels.contains(name.trim().toLowerCase());

/// 약품명 문자열 1개를 RxRow로 (v2.23 이하 응답 호환)
RxRow rxRowFromName(String name) {
  final n = name.trim();
  if (isRxUnknownName(n)) return const RxRow(name: '모름', isUnknown: true);
  return RxRow(name: n);
}

/// 처방전 · 약봉투 판독 결과 (rx · 약품명 배열 + v2.24 구조화 rows)
class AiRxResult {
  final List<String> drugNames;
  final String note;

  /// v2.24 — 줄 단위 구조화 결과 (약품명·EDI 코드·성분명·함량 · 못 읽은 줄은 모름 행으로 유지)
  final List<RxRow> rows;

  /// v2.24 — 약봉투에 보이면 읽은 바코드/QR 값 (대조표 없음 · 표시용)
  final String barcode;

  const AiRxResult({
    required this.drugNames,
    this.note = '',
    this.rows = const [],
    this.barcode = '',
  });

  /// rows가 있으면 그대로, 없으면(이전 형식) drugNames로 만든다.
  List<RxRow> get effectiveRows =>
      rows.isNotEmpty ? rows : [for (final n in drugNames) rxRowFromName(n)];
}

// ────────────────────────────── 프롬프트 ──────────────────────────────


const String _jsonOnlyRule = '설명 문장, 마크다운, 코드 블록 없이 JSON만 출력하세요.';

/// v2.23 — 색·모양·제형 선택지에 붙이는 짧은 설명 (프롬프트용 · 예: 장방형 = 캡슐처럼 긴 네모)
const Map<String, String> shapeOptionHints = {
  '원형': '동그란 원',
  '타원형': '계란형·길쭉한 둥근 모양',
  '반원형': '반으로 자른 원',
  '삼각형': '세모',
  '사각형': '정사각형·네모',
  '마름모': '다이아몬드 모양',
  '장방형': '캡슐처럼 긴 네모',
  '오각형': '다섯 각',
  '육각형': '여섯 각',
  '팔각형': '여덟 각(정팔각형)',
  '기타': '위 모양에 없는 것',
};

const Map<String, String> colorOptionHints = {
  '하양': '흰색',
  '노랑': '노란색',
  '주황': '주황색',
  '분홍': '분홍·연분홍',
  '빨강': '빨간색',
  '갈색': '갈색',
  '연두': '연두색',
  '초록': '초록색',
  '청록': '청록색',
  '파랑': '파란색',
  '남색': '짙은 파랑',
  '자주': '자주·보라빛 빨강',
  '보라': '보라색',
  '회색': '회색',
  '검정': '검은색',
  '투명': '투명',
};

String _optionsWithHints(List<String> options, Map<String, String> hints) =>
    options.map((o) => hints[o] == null ? o : '$o(${hints[o]})').join('|');

/// v2.30.2 — 로고/마크 · 반쪽/180° 회전 · 조명 색상 주의 규칙 (단일 · 다중 스캔 공통)
const String _imprintMaterialRules = '''
[마크·회전·조명 주의]
8. 제약회사 로고·소용돌이·도형·심볼 같은 마크는 숫자(5·0·6)나 영문(S·G)으로 억지로 추측하지 마세요. 각인으로 읽지 말고 front_imprint/back_imprint는 빈 문자열로 두고 note에 "마크/로고 보임"을 적으세요.
9. 분할선으로 반으로 쪼개진 정제나 비닐(약포지) 안 알약은 글자가 90°/180° 거꾸로 찍혀 있을 수 있습니다(예: SD가 거꾸로 50처럼 보임). 뒤집어 읽는 관점도 확인하고, 확실치 않으면 confidence를 낮추고 note에 "반쪽/회전 가능"을 적으세요.
10. 형광등·노란 조명 아래에서는 연노랑(예: 펠루비정)이 하양으로, 연두가 초록으로 보일 수 있습니다. 색상은 조명 영향을 고려해 판독하세요.
''';

/// v2.23 — 낱알 1정 프롬프트 공통 각인 안전 규칙 (웹앱 gemini_client.py build_pill_prompt 이식)
const String _imprintSafetyRules = '''
[각인 판독 절대 규칙]
1. 알약을 반으로 쪼개기 위해 파여 있는 음각 분할선(일자 '-' 또는 십자 '+')은 절대 문자가 아닙니다. 이를 '1', 'I', 'L', 'T', '-', '+', '/' 같은 각인 글자로 읽지 마세요.
2. 분할선 위아래로 두 줄 각인이 있으면 분할선을 제외하고 위→아래 순서대로 붙여서 적으세요. (예: 위 D·W / 아래 LXN → DWLXN)
3. 원형 테두리를 따라 둥글게 새겨진 곡선 각인은 12시 방향부터 시계방향으로 읽어 이어서 적으세요. (예: 테두리를 따라 A·M·L·5 → AML5)
4. 각인이 없는 무지 면(분할선·십자홈·원형 테두리만 있는 면)은 각인을 빈 문자열로 적고, 색·모양·제형만 정확하게 적으세요. 없는 각인을 지어내지 마세요.
5. 사진이 90°·180°·270° 회전되어 있어도 글자 방향을 스스로 찾아 바로 읽으세요. 회전된 사진이라고 판독을 건너뛰지 마세요.
6. 보이지 않는 면의 각인은 절대 추측하지 마세요. 한 면만 보이면 보이는 면만 적고 나머지는 빈 문자열로 둡니다.
7. 사진에 보이는 면이 실제 앞면인지 뒷면인지 단정하지 말고, 보이는 글자·숫자를 그대로 옮겨 적으세요. 어느 면인지는 데이터베이스가 판정합니다.
$_imprintMaterialRules''';

/// v2.23 — 다중 스캔 프롬프트 공통 각인 안전 규칙
const String _multiImprintSafetyRules = '''
[각인 판독 절대 규칙]
1. 알약을 반으로 쪼개기 위해 파여 있는 음각 분할선(일자 '-' 또는 십자 '+')은 절대 문자가 아닙니다. 이를 '1', 'I', 'L', 'T', '-', '+', '/' 같은 각인 글자로 읽지 마세요.
2. 분할선 위아래로 두 줄 각인이 있으면 분할선을 제외하고 위→아래 순서대로 붙여서 적으세요. (예: 위 D·W / 아래 LXN → DWLXN)
3. 원형 테두리를 따라 둥글게 새겨진 곡선 각인은 12시 방향부터 시계방향으로 읽어 이어서 적으세요. (예: 테두리를 따라 A·M·L·5 → AML5)
4. 각인이 없는 무지 면(분할선·십자홈·원형 테두리만 있는 면)은 각인을 빈 문자열로 적고, 색·모양·제형만 정확하게 적으세요. 없는 각인을 지어내지 마세요.
5. 사진 전체 또는 알약이 90°·180°·270° 회전되어 있어도 글자 방향을 스스로 찾아 바로 읽으세요. 회전된 사진이라고 판독을 건너뛰지 마세요.
6. 보이지 않는 면의 각인은 절대 추측하지 마세요. 보이는 글자·숫자만 그대로 옮겨 적으세요.
$_imprintMaterialRules''';

/// 낱알 1정 판독 프롬프트 — 반드시 JSON 객체 하나로 응답하도록 지시
/// · v2.20: withBack == true면 알약 앞면(첫 번째 사진) + 뒤집은 뒷면(두 번째 사진) 2장으로
///   앞면 각인(front_imprint)과 뒷면 각인(back_imprint)을 한 약으로 짝지어 반환하도록 지시한다.
/// · v2.23: 웹앱 프롬프트의 각인 안전 규칙(분할선·두 줄·곡선·무지·회전·보이지 않는 면 금지)과
///   분할선(line)·보조색상(color2) 필드, 선택지 짧은 설명을 추가했다.
String buildAiSinglePillPrompt({bool withBack = false}) {
  final shapeChoices = _optionsWithHints(shapeOptions, shapeOptionHints);
  final colorChoices = _optionsWithHints(colorOptions, colorOptionHints);
  final formChoices = formOptions.join('|');
  if (!withBack) {
    return '''
당신은 119 구급대원의 약물 식별을 돕는 알약 판독 보조입니다.
첨부한 사진에서 알약 1정의 앞면·뒷면 각인과 외형을 읽어 JSON 객체 하나만 출력하세요.
$_jsonOnlyRule

$_imprintSafetyRules
출력 형식:
{
  "front_imprint": "앞면 각인 (분할선·가운뎃점(·)·하이픈(-)·슬래시(/), 공백 제거 · 대문자 · 없으면 빈 문자열)",
  "back_imprint": "뒷면 각인 (같은 사진에 반대편 면이 보이면 적기 · 없으면 빈 문자열)",
  "shape": "$shapeChoices 중 하나 (괄호 설명은 참고용, 이름만 적기 · 모르면 빈 문자열)",
  "color": "$colorChoices 중 주색상 하나 (모르면 빈 문자열)",
  "color2": "2색 캡슐처럼 색이 2개인 경우 두 번째 색상을 위 16색 중 하나로 (단색이면 빈 문자열)",
  "form": "$formChoices 중 하나 (모르면 빈 문자열)",
  "line": "분할선: 없음|+형|-형|기타|모름 중 하나 (홈이 없다는 것을 확인했을 때만 '없음', 불확실하면 '모름')",
  "confidence": 0.0 ~ 1.0 사이 숫자 (판독 확신도),
  "note": "판독에 참고할 짧은 메모 (한국어, 없으면 빈 문자열)"
}

규칙:
- 사진이 흐리거나 알약이 없으면 front_imprint·back_imprint를 빈 문자열로 두고 note에 이유를 적습니다.
- 약을 확정하지 말고, 사진에서 읽은 값만 반환합니다.
''';
  }
  return '''
당신은 119 구급대원의 약물 식별을 돕는 알약 판독 보조입니다.
첨부한 사진 2장은 같은 알약 1정의 앞면과 뒷면입니다. 두 사진을 함께 보고 앞면·뒷면 각인과 외형을 읽어 JSON 객체 하나만 출력하세요.
$_jsonOnlyRule

첨부 사진 순서:
- 첫 번째 사진은 알약 앞면입니다.
- 두 번째 사진은 같은 알약을 뒤집은 뒷면입니다.

$_imprintSafetyRules
짝짓기 규칙 (반드시 지키세요):
- 첫 번째 사진(앞면)에서 앞면 각인을, 두 번째 사진(뒷면)에서 뒷면 각인을 읽어 한 알약의 front_imprint와 back_imprint로 묶어 반환합니다.
- 뒤집은 뒤에는 좌우가 반전되어 보일 수 있으므로, 글자의 좌우 반전과 대칭 위치를 고려해 두 사진이 같은 알약인지 확인합니다.
- 한쪽 사진에서만 각인이 보이면 보이는 쪽만 적고 다른 쪽은 빈 문자열로 둡니다.

출력 형식:
{
  "front_imprint": "앞면(첫 번째 사진)에서 읽은 각인 (분할선·가운뎃점(·)·하이픈(-)·슬래시(/), 공백 제거 · 대문자 · 없으면 빈 문자열)",
  "back_imprint": "뒷면(두 번째 사진)에서 읽은 각인 (없으면 빈 문자열)",
  "shape": "$shapeChoices 중 하나 (괄호 설명은 참고용, 이름만 적기 · 모르면 빈 문자열)",
  "color": "$colorChoices 중 주색상 하나 (모르면 빈 문자열)",
  "color2": "2색 캡슐처럼 색이 2개인 경우 두 번째 색상을 위 16색 중 하나로 (단색이면 빈 문자열)",
  "form": "$formChoices 중 하나 (모르면 빈 문자열)",
  "line": "분할선: 없음|+형|-형|기타|모름 중 하나 (홈이 없다는 것을 확인했을 때만 '없음', 불확실하면 '모름')",
  "confidence": 0.0 ~ 1.0 사이 숫자 (판독 확신도),
  "note": "판독에 참고할 짧은 메모 (한국어, 없으면 빈 문자열)"
}

규칙:
- 사진이 흐리거나 알약이 없으면 front_imprint·back_imprint를 빈 문자열로 두고 note에 이유를 적습니다.
- 약을 확정하지 말고, 사진에서 읽은 값만 반환합니다.
''';
}

/// 다중 스캔(약포지 · 여러 알) 판독 프롬프트 — pills 배열 JSON
/// · v2.20: withBack == true면 약포지 앞면(첫 번째 사진) + 약포지를 좌우로 뒤집은 뒷면(두 번째 사진)
///   2장을 대칭 위치·모양·색상 기준으로 짝지어 각 알약의 print_front·print_back을 하나로 묶어 반환하도록 지시한다.
/// · v2.23: 웹앱 프롬프트의 각인 안전 규칙과 분할선(line)·보조색상(color2) 필드, 선택지 짧은 설명을 추가했다.
String buildAiMultiPillPrompt({bool withBack = false}) {
  final shapeChoices = _optionsWithHints(shapeOptions, shapeOptionHints);
  final colorChoices = _optionsWithHints(colorOptions, colorOptionHints);
  final formChoices = formOptions.join('|');
  if (!withBack) {
    return '''
당신은 119 구급대원의 약물 식별을 돕는 알약 판독 보조입니다.
첨부한 사진에 있는 약포지·여러 알을 알약별로 판독해 JSON 객체 하나만 출력하세요.
$_jsonOnlyRule

$_multiImprintSafetyRules
출력 형식:
{
  "pills": [
    {
      "name": "약품명이 사진에 보이면 그대로, 없으면 빈 문자열",
      "front_imprint": "앞면 각인 (분할선·가운뎃점(·)·하이픈(-)·슬래시(/), 공백 제거 · 대문자 · 없으면 빈 문자열)",
      "back_imprint": "뒷면 각인 (없으면 빈 문자열)",
      "shape": "$shapeChoices 중 하나 (괄호 설명은 참고용, 이름만 적기 · 모르면 빈 문자열)",
      "color": "$colorChoices 중 주색상 하나 (모르면 빈 문자열)",
      "color2": "2색 캡슐처럼 색이 2개인 경우 두 번째 색상을 위 16색 중 하나로 (단색이면 빈 문자열)",
      "form": "$formChoices 중 하나 (모르면 빈 문자열)",
      "line": "분할선: 없음|+형|-형|기타|모름 중 하나 (홈이 없다는 것을 확인했을 때만 '없음', 불확실하면 '모름')",
      "confidence": 0.0 ~ 1.0 사이 숫자 (판독 확신도),
      "note": "짧은 메모 (한국어, 없으면 빈 문자열)"
    }
  ],
  "note": "전체에 대한 짧은 메모 (없으면 빈 문자열)"
}

규칙:
- 사진에서 구분되는 알약을 하나씩 빠짐없이 나열합니다. 최대 20개까지 적습니다.
- 사진에 없는 알약을 만들지 않습니다.
- 겹쳐서 각인이 안 보이는 알약은 각인을 빈 문자열로 두고 note에 적습니다.
''';
  }
  return '''
당신은 119 구급대원의 약물 식별을 돕는 알약 판독 보조입니다.
첨부한 사진 2장은 같은 약포지의 앞면과 뒷면입니다. 사진에 있는 약포지·여러 알을 알약별로 짝지어 판독해 JSON 객체 하나만 출력하세요.
$_jsonOnlyRule

첨부 사진 순서:
- 첫 번째 사진은 약포지 앞면입니다.
- 두 번째 사진은 약포지를 좌우로 뒤집은 뒷면입니다. (뒤집었으므로 좌우가 반전되어 보입니다.)

$_multiImprintSafetyRules
짝짓기 규칙 (반드시 지키세요):
- 약포지를 좌우로 뒤집었을 때의 대칭 위치와 모양·색상을 기준으로, 첫 번째 사진(앞면)의 알약과 두 번째 사진(뒷면)의 알약을 1:1로 짝지으세요.
- 좌우로 뒤집으면 위치가 반대가 됩니다. 예: 앞면 사진 왼쪽 위 알약은 뒷면 사진 오른쪽 위 알약과 같은 알약입니다.
- 각 알약의 print_front(앞면 각인)와 print_back(뒷면 각인)을 하나의 항목으로 묶어 반환하라.
  출력 형식에서 front_imprint가 print_front이고, back_imprint가 print_back입니다.
- 같은 알약을 앞면 사진과 뒷면 사진에서 따로 두 항목으로 중복 나열하지 않습니다.
- 앞면 또는 뒷면에서만 보이는 알약은 보이는 쪽 각인만 적고 note에 적습니다.

출력 형식:
{
  "pills": [
    {
      "name": "약품명이 사진에 보이면 그대로, 없으면 빈 문자열",
      "front_imprint": "앞면(첫 번째 사진)에서 읽은 각인 = print_front (분할선·가운뎃점(·)·하이픈(-)·슬래시(/), 공백 제거 · 대문자 · 없으면 빈 문자열)",
      "back_imprint": "뒷면(두 번째 사진)에서 읽은 각인 = print_back (없으면 빈 문자열)",
      "shape": "$shapeChoices 중 하나 (괄호 설명은 참고용, 이름만 적기 · 모르면 빈 문자열)",
      "color": "$colorChoices 중 주색상 하나 (모르면 빈 문자열)",
      "color2": "2색 캡슐처럼 색이 2개인 경우 두 번째 색상을 위 16색 중 하나로 (단색이면 빈 문자열)",
      "form": "$formChoices 중 하나 (모르면 빈 문자열)",
      "line": "분할선: 없음|+형|-형|기타|모름 중 하나 (홈이 없다는 것을 확인했을 때만 '없음', 불확실하면 '모름')",
      "confidence": 0.0 ~ 1.0 사이 숫자 (판독 확신도),
      "note": "짧은 메모 (한국어, 없으면 빈 문자열)"
    }
  ],
  "note": "전체에 대한 짧은 메모 (없으면 빈 문자열)"
}

규칙:
- 사진에서 구분되는 알약을 하나씩 빠짐없이 나열합니다. 최대 20개까지 적습니다.
- 앞면과 뒷면 사진에서 같은 알약은 반드시 한 항목으로 합칩니다.
- 앞면 또는 뒷면에서만 보이는 알약은 보이는 쪽 각인만 적고 note에 적습니다.
- 사진에 없는 알약을 만들지 않습니다.
- 겹쳐서 각인이 안 보이는 알약은 각인을 빈 문자열로 두고 note에 적습니다.
''';
}

/// 처방전 · 약봉투 판독 프롬프트 — v2.24: 줄 단위 rows(약품명·EDI 코드·성분명·함량) · 개인정보는 출력 금지
/// · v2.29: 대조표 없는 바코드·QR 원문 전체 추출 항목 제거 (환자 개인정보 포함 위험 차단)
String buildAiRxPrompt() {
  return '''
당신은 119 구급대원의 처방전·약봉투·조제내역서 판독 보조입니다.
첨부한 사진에서 약품 목록을 줄 단위로 읽어 JSON 객체 하나만 출력하세요.
$_jsonOnlyRule

출력 형식:
{
  "drug_names": ["약품명1", "약품명2"],
  "rows": [
    {
      "name": "약품명(제품명) 그대로 · 못 읽으면 '모름'",
      "edi_code": "9자리 EDI 코드(보이면 숫자만) · 없으면 빈 문자열",
      "ingredient": "성분명이 적혀 있으면 그대로 · 없으면 빈 문자열",
      "strength": "함량이 적혀 있으면 그대로 (예: 500mg) · 없으면 빈 문자열"
    }
  ],
  "note": "짧은 메모 (없으면 빈 문자열)"
}

규칙:
- 환자 이름, 주민등록번호, 주소, 전화번호, 보험번호, 바코드·QR 원문 등 개인정보는 절대 출력하지 않습니다.
- 사진에 바코드·QR·환자 정보 블록이 있어도 읽어서 옮겨 적지 않습니다.
- 처방전·조제내역서에 적힌 약품명(제품명)을 적힌 순서대로 그대로 적습니다. drug_names와 rows는 같은 순서·같은 줄입니다.
- 과자를 줄인 짧은 이름이 아니라 적힌 제품명 그대로 적습니다.
- 약품명의 영문 약자(예: PMS, JW, SK 등)는 한국 처방전 표기 그대로 한글/영문 혼용을 유지하되 오타 없이 정확히 판독합니다.
- 성분명·함량은 사진에 실제로 적혀 있을 때만 적습니다. 추측해서 채우지 마세요.
- 읽을 수 없는 줄은 지어내거나 비슷한 이름으로 채우지 말고 name을 '모름'으로 두어 줄 수를 유지합니다.
- 사진이 90°·180°·270° 회전되어 있어도 글자 방향을 스스로 찾아 적힌 모든 약품을 빠짐없이 읽습니다.
- 사진이 처방전·약봉투가 아니면 drug_names·rows를 빈 배열로 두고 note에 이유를 적습니다.
''';
}

// ────────────────────────────── JSON 파싱 ──────────────────────────────

final RegExp _codeFence = RegExp(r'```(?:json|JSON)?\s*([\s\S]*?)\s*```');

/// AI가 마크다운 코드블록(```json ... ```)이나 앞뒤 설명 문장을 섞어 보내도
/// JSON 본문만 안전하게 잘라낸다.
String extractAiJsonPayload(String raw) {
  var s = raw.trim();
  // v2.29.1 — <think>...</think> 추론 태그를 뱉는 오픈소스 VLM(로컬 OpenAI 호환 서버)을 위해 사고 과정을 먼저 벗겨 낸다.
  s = s.replaceAll(RegExp(r'<think[^>]*>[\s\S]*?</think>', caseSensitive: false), '').trim();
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
  if (raw.length > maxAiResponseBytes) {
    throw const AiVisionException('AI 응답이 너무 커서 처리할 수 없습니다. 다시 시도해 주세요.');
  }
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

String _aiStr(dynamic v, {int max = 200}) {
  if (v == null) return '';
  String s;
  if (v is String) {
    s = v;
  } else if (v is num || v is bool) {
    s = '$v';
  } else {
    return '';
  }
  // 제어문자(줄바꿈 · 널문자 등) 제거 후 최대 길이 제한 — 비정상 응답 방어
  s = s.replaceAll(RegExp(r'[\x00-\x1F\x7F]'), ' ').trim();
  if (s.length > max) s = s.substring(0, max);
  return s;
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

String _firstStr(Map<String, dynamic> m, List<String> keys, {int max = 200}) {
  for (final k in keys) {
    final s = _aiStr(m[k], max: max);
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
    frontImprint: _firstStr(m, ['front_imprint', 'front', 'imprint_front', 'frontImprint', 'print_front']),
    backImprint: _firstStr(m, ['back_imprint', 'back', 'imprint_back', 'backImprint', 'print_back']),
    shape: _firstStr(m, ['shape', 'drug_shape']),
    color: _firstStr(m, ['color', 'colour', 'color_class1']),
    color2: _firstStr(m, ['color2', 'color_2', 'secondary_color', 'sub_color', 'color_class2', 'colorClass2']),
    form: _firstStr(m, ['form', 'form_code_name', 'dosage_form']),
    line: _firstStr(m, ['line', 'split_line', 'score_line', 'line_type', '분할선']),
    confidence: _aiConfidence(m['confidence']),
    note: _firstStr(m, ['note', 'memo', 'message']),
  );
}

AiPillGuess _parsePillGuess(dynamic raw) {
  final m = _asMap(raw);
  return AiPillGuess(
    name: _firstStr(m, ['name', 'drug_name', 'item_name', 'product_name']),
    frontImprint: _firstStr(m, ['front_imprint', 'front', 'imprint_front', 'frontImprint', 'print_front']),
    backImprint: _firstStr(m, ['back_imprint', 'back', 'imprint_back', 'backImprint', 'print_back']),
    shape: _firstStr(m, ['shape', 'drug_shape']),
    color: _firstStr(m, ['color', 'colour', 'color_class1']),
    color2: _firstStr(m, ['color2', 'color_2', 'secondary_color', 'sub_color', 'color_class2', 'colorClass2']),
    form: _firstStr(m, ['form', 'form_code_name', 'dosage_form']),
    line: _firstStr(m, ['line', 'split_line', 'score_line', 'line_type', '분할선']),
    confidence: _aiConfidence(m['confidence']),
    note: _firstStr(m, ['note', 'memo']),
  );
}

/// v2.23 — 오인식 신고 기록용 AI 판독값 1줄 요약 (낱알 1정)
String formatAiSingleReading(AiSinglePillResult r) {
  final parts = <String>[
    '앞 ${r.frontImprint.trim().isEmpty ? '-' : r.frontImprint.trim()}',
    '뒤 ${r.backImprint.trim().isEmpty ? '-' : r.backImprint.trim()}',
    if (r.shape.trim().isNotEmpty) '모양 ${r.shape.trim()}',
    if (r.color.trim().isNotEmpty) '색 ${r.color.trim()}',
    if (r.color2.trim().isNotEmpty) '보조색 ${r.color2.trim()}',
    if (r.form.trim().isNotEmpty) '제형 ${r.form.trim()}',
    if (r.line.trim().isNotEmpty) '분할선 ${r.line.trim()}',
  ];
  return parts.join(' · ');
}

/// v2.23 — 오인식 신고 기록용 AI 판독값 1줄 요약 (다중 스캔 알약 1개)
String formatAiPillGuessReading(AiPillGuess g) {
  final parts = <String>[
    if (g.name.trim().isNotEmpty) '약품명 ${g.name.trim()}',
    '앞 ${g.frontImprint.trim().isEmpty ? '-' : g.frontImprint.trim()}',
    '뒤 ${g.backImprint.trim().isEmpty ? '-' : g.backImprint.trim()}',
    if (g.shape.trim().isNotEmpty) '모양 ${g.shape.trim()}',
    if (g.color.trim().isNotEmpty) '색 ${g.color.trim()}',
    if (g.color2.trim().isNotEmpty) '보조색 ${g.color2.trim()}',
    if (g.form.trim().isNotEmpty) '제형 ${g.form.trim()}',
    if (g.line.trim().isNotEmpty) '분할선 ${g.line.trim()}',
  ];
  return parts.join(' · ');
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

/// 9자리 EDI 코드만 인정 (공백·하이픈 제거 후 숫자 9자리)
String normalizeEdiCode(String raw) {
  final digits = raw.replaceAll(RegExp(r'[^0-9]'), '');
  return digits.length == 9 ? digits : '';
}

/// rx JSON 응답 파싱 — v2.24: rows(구조화) 우선 · 이전 drug_names 배열 호환 · 중복 제거 · 순서 유지
AiRxResult parseRxAiResponse(String raw) {
  final decoded = decodeAiJsonPayload(raw);
  List<dynamic>? legacyList;
  List<dynamic>? rowsRaw;
  String note = '';
  String barcode = '';
  if (decoded is List) {
    legacyList = decoded;
  } else if (decoded is Map) {
    final m = _asMap(decoded);
    note = _firstStr(m, ['note', 'memo', 'message']);
    barcode = _firstStr(m, ['barcode', 'barcode_value', 'qr', 'qr_value', 'code'], max: 512);
    final r = m['rows'] ?? m['lines'] ?? m['drug_rows'] ?? m['items'];
    if (r is List) rowsRaw = r;
    final d = m['drug_names'] ?? m['drugNames'] ?? m['drugs'] ?? m['medications'] ?? m['medicines'];
    if (d is List) {
      legacyList = d;
    } else if (d is String) {
      legacyList = d.split(RegExp(r'[,\n;/]'));
    }
  }
  if (rowsRaw == null && legacyList == null) {
    throw const AiVisionException('AI 응답 형식이 올바르지 않습니다 (rows 또는 drug_names 배열이 필요합니다).');
  }
  final rows = <RxRow>[];
  if (rowsRaw != null) {
    for (final e in rowsRaw) {
      if (rows.length >= 40) break;
      if (e is Map) {
        final rm = _asMap(e);
        final rawName = _firstStr(rm, ['name', 'drug_name', 'drugName', '약품명', '품목명', 'item_name']);
        final ingredient = _firstStr(rm, ['ingredient', 'ingredient_name', 'ingredientName', '성분명', '성분']);
        final strength = _firstStr(rm, ['strength', 'dose', '함량', '용량']);
        final edi = normalizeEdiCode(_firstStr(rm, ['edi_code', 'ediCode', 'edi', 'EDI', '코드']));
        if (isRxUnknownName(rawName)) {
          rows.add(RxRow(
            name: '모름',
            ingredient: ingredient,
            strength: strength,
            ediCode: edi,
            isUnknown: true,
          ));
        } else {
          rows.add(RxRow(name: rawName, ingredient: ingredient, strength: strength, ediCode: edi));
        }
      } else {
        rows.add(rxRowFromName(_aiStr(e)));
      }
    }
  } else {
    final seen = <String>{};
    for (final e in legacyList!) {
      if (rows.length >= 40) break;
      final s = _aiStr(e);
      if (s.isEmpty) continue;
      final row = rxRowFromName(s);
      if (!row.isUnknown) {
        final key = row.name.replaceAll(RegExp(r'\s+'), '').toLowerCase();
        if (!seen.add(key)) continue;
      }
      rows.add(row);
    }
  }
  final names = <String>[];
  final seenNames = <String>{};
  for (final row in rows) {
    if (row.isUnknown) continue;
    final key = row.name.replaceAll(RegExp(r'\s+'), '').toLowerCase();
    if (seenNames.add(key)) names.add(row.name);
  }
  return AiRxResult(drugNames: names, note: note, rows: rows, barcode: barcode.trim());
}

// ────────────────────────────── 요청 조립 · 응답 추출 (순수 함수) ──────────────────────────────

/// 모드 1 Gemini 엔드포인트 URL
/// · 모델명은 안전한 형식(영문·숫자·._-)만 허용하고, 아니면 기본 모델로 대체한다 (URL 경로 조작 방지).
/// · v2.29: API 키를 URL 쿼리(`?key=`)에서 제거하고 [geminiApiKeyHeader] HTTP 헤더로만 보낸다
///   (URL이 로그·프록시·오류 메시지에 남아 키가 새는 것을 막는다).
Uri buildGeminiEndpoint(AiSettings settings) {
  final model = validGeminiModelName(settings.effectiveGeminiModel) ?? AiSettings.geminiDefaultModel;
  return Uri.parse('https://generativelanguage.googleapis.com/v1beta/models/$model:generateContent');
}

/// v2.29 — Gemini API 키를 URL 대신 실어 보내는 HTTP 헤더 이름
const String geminiApiKeyHeader = 'x-goog-api-key';

/// v2.29 — 응답 토큰 상한 (긴 응답으로 인한 지연·비용·메모리 소모 방지)
const int geminiMaxOutputTokens = 2048;

/// 모드 1 Gemini 요청 본문 (inline_data base64 이미지 + JSON 응답 강제)
/// · v2.20: secondImageBytes가 있으면 같은 요청 안에 두 번째 inline_data 파트를 붙여
///   한 번의 멀티모달 요청으로 앞면·뒷면 2장을 함께 보낸다.
/// · v2.29: 죽은 옵션 `temperature` 제거 — gemini-3.5-flash-lite 등 최신 모델이 무시해 효과가 없었고,
///   응답 형식은 responseMimeType=application/json으로 고정한다. 대신 maxOutputTokens 상한을 둔다.
Map<String, dynamic> buildGeminiRequestBody(
  String prompt,
  Uint8List imageBytes,
  String mimeType, {
  Uint8List? secondImageBytes,
  String? secondMimeType,
}) {
  return {
    'contents': [
      {
        'role': 'user',
        'parts': [
          {'text': prompt},
          {
            'inline_data': {'mime_type': mimeType, 'data': base64Encode(imageBytes)},
          },
          if (secondImageBytes != null)
            {
              'inline_data': {
                'mime_type': secondMimeType ?? mimeType,
                'data': base64Encode(secondImageBytes),
              },
            },
        ],
      },
    ],
    'generationConfig': {
      'responseMimeType': 'application/json',
      'maxOutputTokens': geminiMaxOutputTokens,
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
    // 스킴을 생략한 외부 도메인은 HTTPS로, 사설/로컬 IP만 HTTP로 보정한다.
    u = '${inferSchemeForLocalHost(u)}://$u';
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
  // v2.29 — 쿼리(?…) · 해시(#…)를 먼저 떼어낸 뒤 /health 를 붙인다.
  final hashIdx = u.indexOf('#');
  if (hashIdx >= 0) u = u.substring(0, hashIdx);
  final queryIdx = u.indexOf('?');
  if (queryIdx >= 0) u = u.substring(0, queryIdx);
  u = u.trim();
  if (u.isEmpty) return '';
  if (!u.toLowerCase().startsWith('http://') && !u.toLowerCase().startsWith('https://')) {
    u = '${inferSchemeForLocalHost(u)}://$u';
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
/// · v2.20: secondImageBytes가 있으면 같은 user 메시지의 content 배열에 image_url을 한 장 더 붙여
///   한 번의 멀티모달 요청(messages content 배열 · image_url 2장)으로 앞면·뒷면 2장을 함께 보낸다.
Map<String, dynamic> buildLocalChatRequestBody(
  String model,
  String prompt,
  Uint8List imageBytes,
  String mimeType, {
  Uint8List? secondImageBytes,
  String? secondMimeType,
}) {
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
          if (secondImageBytes != null)
            {
              'type': 'image_url',
              'image_url': {
                'url': 'data:${secondMimeType ?? mimeType};base64,${base64Encode(secondImageBytes)}',
              },
            },
        ],
      },
    ],
    'temperature': 0.1,
    // v2.29.1 — 추론형 VLM이 JSON 앞에 사고 과정을 길게 써도 잘리지 않도록 1200 → 4096.
    'max_tokens': 4096,
    // v2.30 — vLLM/SGLang/Qwen 호환 추론(thinking) 끄기 기본 적용: 응답 지연 절감(예: DGX Spark qwen4·gemma4).
    // Ollama 호환용 최상위 think:false는 OpenAI /v1/chat/completions 엄격 파서에서 400이 될 수 있어 넣지 않는다.
    'chat_template_kwargs': {'enable_thinking': false},
    'stream': false,
  };
}

/// 서버가 돌려준 상태 코드 · 사유 문자열을 오류 메시지에 넣기 전에 안전하게 정제한다.
String _safeServerCode(dynamic v) {
  final s = '${v ?? ''}'.replaceAll(RegExp(r'[^A-Za-z0-9_\-]'), '');
  if (s.length <= 40) return s;
  return s.substring(0, 40);
}

/// 모드 1 Gemini 응답에서 텍스트 조각을 꺼낸다.
String extractGeminiText(String responseBody) {
  if (responseBody.length > maxAiResponseBytes) {
    throw const AiVisionException('AI 응답이 너무 커서 처리할 수 없습니다. 다시 시도해 주세요.');
  }
  dynamic decoded;
  try {
    decoded = jsonDecode(responseBody);
  } catch (_) {
    throw const AiVisionException('AI 서버 응답을 해석하지 못했습니다.');
  }
  final root = _asMap(decoded);
  final feedback = _asMap(root['promptFeedback']);
  if (feedback['blockReason'] != null) {
    throw AiVisionException('AI가 이 사진을 차단했습니다 (${_safeServerCode(feedback['blockReason'])}). 다른 사진으로 시도해 주세요.');
  }
  final candidates = root['candidates'];
  if (candidates is List && candidates.isNotEmpty) {
    final first = _asMap(candidates.first);
    final content = _asMap(first['content']);
    final parts = content['parts'];
    if (parts is List) {
      final buf = StringBuffer();
      for (final p in parts) {
        if (p is Map && p['text'] != null) {
          final t = '${p['text']}';
          if (buf.length + t.length > maxAiTextChars) {
            throw const AiVisionException('AI 응답이 너무 커서 처리할 수 없습니다. 다시 시도해 주세요.');
          }
          buf.write(t);
        }
      }
      if (buf.isNotEmpty) return buf.toString();
    }
    final finish = first['finishReason'];
    if (finish != null && finish != 'STOP' && finish != 'MAX_TOKENS') {
      throw AiVisionException('AI가 판독을 마치지 못했습니다 (${_safeServerCode(finish)}). 다시 시도해 주세요.');
    }
  }
  throw const AiVisionException('AI 응답이 비어 있습니다. 다시 시도해 주세요.');
}

/// 모드 2 OpenAI 호환 응답에서 텍스트를 꺼낸다 (choices[0].message.content).
String extractLocalChatText(String responseBody) {
  if (responseBody.length > maxAiResponseBytes) {
    throw const AiVisionException('AI 응답이 너무 커서 처리할 수 없습니다. 다시 시도해 주세요.');
  }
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
    if (content is String && content.trim().isNotEmpty) {
      if (content.length > maxAiTextChars) {
        throw const AiVisionException('AI 응답이 너무 커서 처리할 수 없습니다. 다시 시도해 주세요.');
      }
      return content;
    }
    if (content is List) {
      final buf = StringBuffer();
      for (final p in content) {
        if (p is Map && p['text'] != null) {
          final t = '${p['text']}';
          if (buf.length + t.length > maxAiTextChars) {
            throw const AiVisionException('AI 응답이 너무 커서 처리할 수 없습니다. 다시 시도해 주세요.');
          }
          buf.write(t);
        }
      }
      if (buf.isNotEmpty) return buf.toString();
    }
    final legacy = first['text'];
    if (legacy is String && legacy.trim().isNotEmpty) return legacy;
  }
  final err = root['error'];
  if (err is Map && err['message'] != null) {
    throw AiVisionException('AI 서버 오류: ${redactSecrets('${err['message']}', max: 180)}');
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
  /// v2.20 — backImageBytes를 주면 앞면(첫 번째)·뒷면(두 번째) 2장을 한 번의 멀티모달 요청으로 보낸다.
  /// 생략하면 기존 1장 판독과 동일(하위 호환).
  Future<AiSinglePillResult> analyzeSinglePill(
    AiSettings settings,
    Uint8List imageBytes, {
    String mimeType = 'image/jpeg',
    Uint8List? backImageBytes,
    String? backMimeType,
  });

  /// v2.20 — backImageBytes를 주면 앞면(첫 번째)·뒷면(두 번째) 2장을 한 번의 멀티모달 요청으로 보내
  /// 약포지 좌우 대칭 위치·모양·색상 기준으로 짝지어 판독한다. 생략하면 기존 1장 판독과 동일(하위 호환).
  Future<AiMultiPillResult> analyzeMultiplePills(
    AiSettings settings,
    Uint8List imageBytes, {
    String mimeType = 'image/jpeg',
    Uint8List? backImageBytes,
    String? backMimeType,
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
  /// v2.29 — 첫 요청 타임아웃을 60s → 45s로 줄여 오래 기다리지 않게 한다.
  final Duration timeout;

  /// v2.29 — 중계 서버 자동 1회 재시도 타임아웃 (기본 30초 · 기존 60+3+60=123초 대기 완화)
  final Duration retryTimeout;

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
    this.timeout = const Duration(seconds: 45),
    this.retryTimeout = const Duration(seconds: 30),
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
    Uint8List? backImageBytes,
    String? backMimeType,
  }) async {
    final hasBack = backImageBytes != null && backImageBytes.isNotEmpty;
    final text = await _complete(
      settings,
      buildAiSinglePillPrompt(withBack: hasBack),
      imageBytes,
      mimeType,
      secondImageBytes: hasBack ? backImageBytes : null,
      secondMimeType: hasBack ? (backMimeType ?? mimeType) : null,
    );
    return parseSinglePillAiResponse(text);
  }

  @override
  Future<AiMultiPillResult> analyzeMultiplePills(
    AiSettings settings,
    Uint8List imageBytes, {
    String mimeType = 'image/jpeg',
    Uint8List? backImageBytes,
    String? backMimeType,
  }) async {
    final hasBack = backImageBytes != null && backImageBytes.isNotEmpty;
    final text = await _complete(
      settings,
      buildAiMultiPillPrompt(withBack: hasBack),
      imageBytes,
      mimeType,
      secondImageBytes: hasBack ? backImageBytes : null,
      secondMimeType: hasBack ? (backMimeType ?? mimeType) : null,
    );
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
      if (uri == null || !isAllowedHttpEndpoint(uri)) return;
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
    // v2.29 — 리다이렉트 추적으로 다른 호스트로 요청(·키)이 옮겨가지 않게 막는다.
    request.followRedirects = false;
    for (final e in headers.entries) {
      request.headers.set(e.key, e.value);
    }
    final response = await request.close();
    final text = await _readBodyLimited(response);
    return AiHttpReply(response.statusCode, text);
  }

  /// 응답 본문을 최대 [maxAiResponseBytes]까지만 읽는다 (과대 응답으로 인한 메모리 소진 방지).
  Future<String> _readBodyLimited(Stream<List<int>> stream) async {
    final builder = BytesBuilder(copy: false);
    var total = 0;
    await for (final chunk in stream) {
      total += chunk.length;
      if (total > maxAiResponseBytes) {
        throw const AiVisionException('AI 응답이 너무 커서 처리할 수 없습니다. 다시 시도해 주세요.');
      }
      builder.add(chunk);
    }
    return utf8.decode(builder.takeBytes(), allowMalformed: true);
  }

  List<String> _secretValues(AiSettings settings) => <String>[
        if (settings.geminiApiKey.trim().isNotEmpty) settings.geminiApiKey.trim(),
        if (settings.localApiKey.trim().isNotEmpty) settings.localApiKey.trim(),
      ];

  Future<String> _complete(
    AiSettings settings,
    String prompt,
    Uint8List imageBytes,
    String mimeType, {
    Uint8List? secondImageBytes,
    String? secondMimeType,
  }) async {
    if (!settings.isConfigured) {
      throw AiVisionException('AI 설정이 필요합니다 — ${settings.missingHint}', needsSettings: true);
    }
    if (imageBytes.isEmpty) {
      throw const AiVisionException('사진이 비어 있습니다. 다시 촬영해 주세요.');
    }
    final client = _clientFactory();
    try {
      if (settings.isGemini) {
        return await _postGemini(
          client,
          settings,
          prompt,
          imageBytes,
          mimeType,
          secondImageBytes: secondImageBytes,
          secondMimeType: secondMimeType,
        );
      }
      return await _postLocal(
        client,
        settings,
        prompt,
        imageBytes,
        mimeType,
        secondImageBytes: secondImageBytes,
        secondMimeType: secondMimeType,
      );
    } on AiVisionException catch (e) {
      // 오류 메시지에 API 키 · 토큰이 섞여 나가지 않도록 한 번 더 가린다.
      throw AiVisionException(
        redactSecrets(e.message, explicitSecrets: _secretValues(settings)),
        needsSettings: e.needsSettings,
      );
    } on TimeoutException {
      throw const AiVisionException('AI 서버 응답이 없습니다(시간 초과). 네트워크와 서버 상태를 확인해 주세요.');
    } on HandshakeException {
      throw const AiVisionException('AI 서버와 보안 연결(HTTPS)에 실패했습니다. 주소를 확인해 주세요.', needsSettings: true);
    } on SocketException catch (e) {
      final mode = settings.isGemini ? '인터넷 연결' : '내부망 연결과 서버 주소';
      throw AiVisionException(
        redactSecrets(
          'AI 서버에 연결하지 못했습니다. $mode를 확인해 주세요. (${e.osError?.message ?? e.message})',
          explicitSecrets: _secretValues(settings),
        ),
      );
    } on HttpException catch (e) {
      throw AiVisionException(
        redactSecrets('AI 서버 통신 오류: ${_shorten(e.message)}', explicitSecrets: _secretValues(settings)),
      );
    } catch (e) {
      throw AiVisionException(
        redactSecrets('AI 판독 중 오류가 발생했습니다: ${_shorten('$e')}', explicitSecrets: _secretValues(settings)),
      );
    } finally {
      client.close(force: true);
    }
  }

  Future<String> _postGemini(
    HttpClient client,
    AiSettings settings,
    String prompt,
    Uint8List imageBytes,
    String mimeType, {
    Uint8List? secondImageBytes,
    String? secondMimeType,
  }) async {
    final uri = buildGeminiEndpoint(settings);
    final body = jsonEncode(buildGeminiRequestBody(
      prompt,
      imageBytes,
      mimeType,
      secondImageBytes: secondImageBytes,
      secondMimeType: secondMimeType,
    ));
    // v2.29 — API 키를 URL 쿼리에서 빼고 x-goog-api-key 헤더로 보낸다.
    final headers = <String, String>{geminiApiKeyHeader: settings.geminiApiKey.trim()};
    final respText = await _postJson(
      client,
      uri,
      body,
      headers: headers,
      relayMode: false,
    );
    return extractGeminiText(respText);
  }

  Future<String> _postLocal(
    HttpClient client,
    AiSettings settings,
    String prompt,
    Uint8List imageBytes,
    String mimeType, {
    Uint8List? secondImageBytes,
    String? secondMimeType,
  }) async {
    final url = normalizeLocalChatUrl(settings.effectiveLocalUrl);
    final uri = Uri.tryParse(url);
    if (uri == null || !isAllowedHttpEndpoint(uri)) {
      if (uri != null && uri.isScheme('http') && uri.host.isNotEmpty) {
        throw const AiVisionException(
          '외부 AI 서버는 HTTPS(https://) 주소만 허용합니다. 내부망 · 로컬 AI 서버(사설 IP)만 http://를 쓸 수 있습니다.',
          needsSettings: true,
        );
      }
      throw const AiVisionException('로컬 AI 서버 주소가 올바르지 않습니다. 예: http://192.168.0.10:11434/v1/chat/completions', needsSettings: true);
    }
    final body = jsonEncode(buildLocalChatRequestBody(
      settings.effectiveLocalModel,
      prompt,
      imageBytes,
      mimeType,
      secondImageBytes: secondImageBytes,
      secondMimeType: secondMimeType,
    ));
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
    // v2.29 — 1차 45s · 재시도 30s 로 대기 시간을 줄인다 (기존 60s+3s+60s=123s).
    var reply = await _send(client, uri, body, headers, requestTimeout: timeout);
    // v2.12 — 로컬/중계 서버 모드에서 첫 502/503(또는 HTML 안내 페이지)이면 약 3초 뒤 자동 1회 재시도
    if (relayMode && _isRetryableGatewayReply(reply)) {
      await Future<void>.delayed(gatewayRetryDelay);
      reply = await _send(client, uri, body, headers, requestTimeout: retryTimeout);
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
    if (reply.body.length > maxAiResponseBytes) {
      throw const AiVisionException('AI 응답이 너무 커서 처리할 수 없습니다. 다시 시도해 주세요.');
    }
    return reply.body;
  }

  bool _isRetryableGatewayReply(AiHttpReply reply) {
    // v2.29 — 502/503 외에 Render가 돌려주는 HTML 안내 페이지(예: 200/500/503)도 한 번 더 시도한다.
    //   단, 504(게이트웨이 타임아웃)는 재시도해도 같은 결과라 바로 안내한다.
    if (reply.statusCode == 502 || reply.statusCode == 503) return true;
    return looksLikeHtmlResponse(reply.body) && reply.statusCode != 504;
  }

  Future<AiHttpReply> _send(
    HttpClient client,
    Uri uri,
    String body,
    Map<String, String> headers, {
    Duration? requestTimeout,
  }) {
    final sender = _httpSender;
    if (sender != null) return sender(uri, body, headers);
    return _sendJson(
      client,
      uri,
      body,
      headers: headers,
      requestTimeout: requestTimeout ?? timeout,
    );
  }

  Future<AiHttpReply> _sendJson(
    HttpClient client,
    Uri uri,
    String body, {
    required Map<String, String> headers,
    required Duration requestTimeout,
  }) async {
    final request = await client.postUrl(uri).timeout(requestTimeout);
    // v2.29 — 리다이렉트로 API 키 헤더가 다른 호스트에 전달되지 않게 막는다.
    request.followRedirects = false;
    request.headers.contentType = ContentType.json;
    request.headers.set(HttpHeaders.acceptHeader, 'application/json');
    for (final e in headers.entries) {
      request.headers.set(e.key, e.value);
    }
    request.add(utf8.encode(body));
    final response = await request.close().timeout(requestTimeout);
    final text = await _readBodyLimited(response).timeout(requestTimeout);
    return AiHttpReply(response.statusCode, text);
  }

  String _extractServerError(String body) {
    if (looksLikeHtmlResponse(body)) return '';
    try {
      final decoded = jsonDecode(body);
      final root = _asMap(decoded);
      final err = root['error'];
      if (err is Map && err['message'] != null) return redactSecrets('${err['message']}', max: 180);
      if (err is String) return redactSecrets(err, max: 180);
      if (root['detail'] != null) return redactSecrets('${root['detail']}', max: 180);
      if (root['message'] != null) return redactSecrets('${root['message']}', max: 180);
    } catch (_) {}
    return redactSecrets(body, max: 180);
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

/// v2.23 — 촬영/선택 사진 전송 최적화 (낱알 1정 · 다중 스캔): 긴 변 1600px · JPEG 품질 85
/// (v2.13의 1024px · 품질 78에서 상향 — 작은 각인 글자 픽셀을 늘려 H↔N·8↔B 혼동을 줄인다)
const double scanImageMaxEdge = 1600;
const int scanImageQuality = 85;

/// v2.23 — 사진 전처리 보정값 (웹앱 gemini_client.py prepare_image 상당: 대비 1.35 · 선명도 1.6)
const double scanImageContrast = 1.35;
const double scanImageSharpness = 1.6;

/// v2.23 — 처방전 탭은 기존 압축(1024px · 품질 78) 유지 + EXIF 회전만 반영
const double rxScanImageMaxEdge = 1024;
const int rxScanImageQuality = 78;

/// RGBA · 팔레트(투명 PNG) 이미지를 흰 배경 위에 합성한 RGB 이미지로 돌려준다 (JPEG 인코딩용).
img.Image _flattenImageOnWhite(img.Image image) {
  if (!image.hasAlpha && !image.hasPalette) {
    return image.numChannels == 3 ? image : image.convert(numChannels: 3);
  }
  final base = img.Image(width: image.width, height: image.height, numChannels: 3);
  img.fill(base, color: img.ColorRgb8(255, 255, 255));
  img.compositeImage(base, image);
  return base;
}

/// v2.23 — 선명도 보정 (PIL ImageEnhance.Sharpness(factor)와 같은 방식)
///   out = factor × 원본 + (1 − factor) × SMOOTH(3×3 [1,2,1;2,4,2;1,2,1]/16)
img.Image _sharpenLikePil(img.Image image, double factor) {
  if (factor == 1.0) return image;
  final k = 1.0 - factor;
  final corner = k / 16.0;
  final edge = k * 2.0 / 16.0;
  final center = factor + k * 4.0 / 16.0;
  return img.convolution(
    image,
    filter: <num>[
      corner, edge, corner,
      edge, center, edge,
      corner, edge, corner,
    ],
  );
}

/// v2.23 — 사진 전처리 (순수 함수 · 테스트용)
/// 1) EXIF 회전 자동 반영(bakeOrientation) 2) 투명 PNG → 흰 배경 RGB
/// 3) 긴 변이 [maxEdge]를 넘으면 비율 유지 축소 4) 대비 [contrast] 5) 선명도 [sharpness]
/// 6) JPEG 품질 [quality]로 다시 인코딩.
/// · 디코드할 수 없는 바이트(손상 · 지원하지 않는 형식)면 null을 돌려준다 (호출부가 원본 유지).
Uint8List? preprocessScanImage(
  Uint8List raw, {
  double maxEdge = scanImageMaxEdge,
  int quality = scanImageQuality,
  double contrast = scanImageContrast,
  double sharpness = scanImageSharpness,
}) {
  img.Image? decoded;
  try {
    decoded = img.decodeImage(raw);
  } catch (_) {
    decoded = null;
  }
  if (decoded == null) return null;

  // 1) EXIF 회전 자동 반영 — 사진이 90°/180°/270° 돌아가 있어도 바른 방향으로 물리 회전한다.
  var image = img.bakeOrientation(decoded);
  // 2) 투명 PNG · 팔레트 → 흰 배경 RGB
  image = _flattenImageOnWhite(image);
  // 3) 긴 변 축소 (비율 유지)
  final longEdge = image.width > image.height ? image.width : image.height;
  if (longEdge > maxEdge) {
    final scale = maxEdge / longEdge;
    final w = (image.width * scale).round().clamp(1, maxEdge.toInt()).toInt();
    final h = (image.height * scale).round().clamp(1, maxEdge.toInt()).toInt();
    image = img.copyResize(image, width: w, height: h, interpolation: img.Interpolation.average);
  }
  // 4) 대비 보정
  if (contrast != 1.0) {
    image = img.adjustColor(image, contrast: contrast);
  }
  // 5) 선명도 보정
  if (sharpness != 1.0) {
    image = _sharpenLikePil(image, sharpness);
  }
  // 6) JPEG 재인코딩
  return img.encodeJpg(image, quality: quality);
}

/// v2.23 — 사진 전처리를 별도 Isolate에서 실행한다 (UI 멈춤 방지 · 테스트에서는 useIsolate=false).
/// · 전처리 실패(디코드 불가 등)면 null.
Future<Uint8List?> preprocessScanImageAsync(
  Uint8List raw, {
  bool prescription = false,
  bool useIsolate = true,
}) async {
  final maxEdge = prescription ? rxScanImageMaxEdge : scanImageMaxEdge;
  final quality = prescription ? rxScanImageQuality : scanImageQuality;
  final contrast = prescription ? 1.0 : scanImageContrast;
  final sharpness = prescription ? 1.0 : scanImageSharpness;
  if (!useIsolate) {
    return preprocessScanImage(
      raw,
      maxEdge: maxEdge,
      quality: quality,
      contrast: contrast,
      sharpness: sharpness,
    );
  }
  try {
    return await Isolate.run(() => preprocessScanImage(
          raw,
          maxEdge: maxEdge,
          quality: quality,
          contrast: contrast,
          sharpness: sharpness,
        ));
  } catch (_) {
    return null;
  }
}

/// v2.29 — 사진 전처리 결과 검증: 실패(null) 시 EXIF·GPS가 포함될 수 있는 원본 바이트를
/// 외부 AI로 그대로 보내지 않도록 명시적 오류로 차단한다.
Uint8List requirePreprocessedScanImage(Uint8List? processed) {
  if (processed == null || processed.isEmpty) {
    throw const AiVisionException(
      '사진을 처리하지 못했습니다(손상되었거나 지원하지 않는 형식). 위치·EXIF 정보가 있는 원본은 전송하지 않습니다. 다른 사진으로 다시 시도해 주세요.',
    );
  }
  return processed;
}

/// image_picker 패키지를 사용하는 실제 사진 선택기
/// · v2.23: 낱알 1정 · 다중 스캔은 긴 변 1600px · 품질 85 · EXIF 회전 반영 · 대비 1.35 · 선명도 1.6 전처리 후 전송.
/// · 처방전 전용(capturePrescriptionFromCamera · pickPrescriptionFromGallery)은 기존처럼 1024px · 품질 78 + EXIF 회전 반영.
class ImagePickerAdapter implements ScanImagePicker {
  final ImagePicker _picker;

  /// 테스트용 — false면 Isolate 없이 같은 Isolate에서 전처리한다.
  final bool useIsolate;

  ImagePickerAdapter({ImagePicker? picker, this.useIsolate = true}) : _picker = picker ?? ImagePicker();

  @override
  Future<ScanImage?> captureFromCamera() => _pick(ImageSource.camera, '카메라');

  @override
  Future<ScanImage?> pickFromGallery() => _pick(ImageSource.gallery, '사진첩');

  /// v2.23 — 처방전 탭 전용 (1024px · 품질 78 + EXIF 회전 반영)
  Future<ScanImage?> capturePrescriptionFromCamera() =>
      _pick(ImageSource.camera, '카메라', prescription: true);

  /// v2.23 — 처방전 탭 전용 (1024px · 품질 78 + EXIF 회전 반영)
  Future<ScanImage?> pickPrescriptionFromGallery() =>
      _pick(ImageSource.gallery, '사진첩', prescription: true);

  Future<ScanImage?> _pick(ImageSource source, String label, {bool prescription = false}) async {
    try {
      final maxEdge = prescription ? rxScanImageMaxEdge : scanImageMaxEdge;
      final quality = prescription ? rxScanImageQuality : scanImageQuality;
      final file = await _picker.pickImage(
        source: source,
        maxWidth: maxEdge,
        maxHeight: maxEdge,
        imageQuality: quality,
      );
      if (file == null) return null; // 사용자가 취소
      final bytes = await file.readAsBytes();
      if (bytes.isEmpty) {
        throw AiVisionException('$label에서 빈 사진을 가져왔습니다. 다시 시도해 주세요.');
      }
      // v2.23 — EXIF 회전 자동 반영 + (낱알 1정·다중 스캔만) 대비·선명도 보정 + JPEG 재인코딩.
      // v2.29 — 전처리에 실패하면(손상 · 지원하지 않는 형식) EXIF/GPS가 포함될 수 있는 원본을 보내지 않고 차단한다.
      final processed = await preprocessScanImageAsync(
        bytes,
        prescription: prescription,
        useIsolate: useIsolate,
      );
      final outBytes = requirePreprocessedScanImage(processed);
      return ScanImage(bytes: outBytes, mimeType: 'image/jpeg', name: file.name);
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

  /// v2.25 — 온디바이스 각인 OCR 교차검증 리더 (null이면 OCR 교차검증 생략 — 테스트 기본값)
  final ImprintOcrReader? ocrReader;

  const AiServices({
    required this.store,
    required this.client,
    required this.picker,
    this.ocrReader,
  });
}

/// 앱을 감싸 모든 탭·상단 바가 같은 AI 설정 저장소와 클라이언트를 공유하게 한다.
/// 테스트에서는 가짜 클라이언트 · 가짜 사진 선택기를 담은 AiScope로 감싸면 된다.
class AiScope extends InheritedNotifier<AiSettingsStore> {
  final AiVisionClient client;
  final ScanImagePicker picker;

  /// v2.25 — 온디바이스 각인 OCR 교차검증 리더 (테스트에서는 가짜 리더 주입)
  final ImprintOcrReader? ocrReader;

  const AiScope({
    super.key,
    required AiSettingsStore store,
    required this.client,
    required this.picker,
    this.ocrReader,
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
    return AiServices(
      store: scope.store,
      client: scope.client,
      picker: scope.picker,
      ocrReader: scope.ocrReader,
    );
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
