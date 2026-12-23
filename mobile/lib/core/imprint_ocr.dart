// 119 약물스캔 — v2.25 온디바이스 각인 OCR 교차검증 (google_mlkit_text_recognition)
// · AI가 읽은 각인과 기기 OCR로 다시 읽은 각인이 다르면 amber 경고
//   '기기 판독: NVR / AI 판독: HVR' 을 보여 주기만 한다.
// · 오프라인 모드에서도 OCR만으로 후보를 좁히지 않는다 (경고 표시 전용).
// · 플러그인을 쓸 수 없는 환경(테스트 · 미지원 기기)에서는 null을 돌려주고 조용히 넘어간다.

import 'dart:io';
import 'dart:typed_data';

import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart' as mlkit;

import 'pill_engine.dart';

class ImprintOcrResult {
  final String text;
  final String imprint;

  const ImprintOcrResult({required this.text, required this.imprint});
}

/// 온디바이스 OCR 리더 (테스트에서는 가짜 리더를 주입)
abstract class ImprintOcrReader {
  Future<ImprintOcrResult?> readImprint(Uint8List imageBytes);
}

/// ML Kit 문자 인식(라틴 문자·숫자)으로 기기에서 각인을 한 번 더 읽는다.
class MlKitImprintOcrReader implements ImprintOcrReader {
  @override
  Future<ImprintOcrResult?> readImprint(Uint8List imageBytes) async {
    if (imageBytes.isEmpty) return null;
    File? tmp;
    mlkit.TextRecognizer? recognizer;
    try {
      tmp = File(
        '${Directory.systemTemp.path}${Platform.pathSeparator}pillscan_ocr_${DateTime.now().microsecondsSinceEpoch}.jpg',
      );
      await tmp.writeAsBytes(imageBytes, flush: true);
      final input = mlkit.InputImage.fromFilePath(tmp.path);
      recognizer = mlkit.TextRecognizer(script: mlkit.TextRecognitionScript.latin);
      final recognized = await recognizer.processImage(input);
      final text = recognized.text;
      final tokens = ocrImprintTokens(text);
      return ImprintOcrResult(text: text, imprint: tokens.isEmpty ? '' : tokens.first);
    } catch (_) {
      return null;
    } finally {
      try {
        await recognizer?.close();
      } catch (_) {}
      try {
        if (tmp != null && await tmp.exists()) await tmp.delete();
      } catch (_) {}
    }
  }
}

final ImprintOcrReader defaultImprintOcrReader = MlKitImprintOcrReader();

/// v2.29 — 앱 시작 시 시스템 임시 폴더에 남아 있을 수 있는 OCR 임시 사진(pillscan_ocr_*.jpg)을 자동 정리한다.
/// · 판독 도중 앱이 종료되는 등으로 지워지지 못한 사진(개인정보 포함 위험)을 회수한다.
/// · 실패해도 앱 시작을 막지 않는다. 삭제한 파일 개수를 돌려준다.
int cleanupStaleOcrTempFiles({Directory? directory}) {
  final dir = directory ?? Directory.systemTemp;
  var removed = 0;
  try {
    if (!dir.existsSync()) return 0;
    for (final entity in dir.listSync(followLinks: false)) {
      if (entity is! File) continue;
      final name = entity.uri.pathSegments.isEmpty ? '' : entity.uri.pathSegments.last;
      if (!name.startsWith('pillscan_ocr_') || !name.toLowerCase().endsWith('.jpg')) continue;
      try {
        entity.deleteSync();
        removed += 1;
      } catch (_) {
        // 잠금 등으로 지우지 못한 파일은 다음 시작 때 다시 시도한다.
      }
    }
  } catch (_) {
    // 임시 폴더 접근 실패 — 무시
  }
  return removed;
}

/// OCR 원문에서 각인으로 보이는 영문·숫자 토큰을 고른다 (한국어 문장·기호 제외).
/// · 글자와 숫자가 섞인 토큰을 우선하고, 그 다음 긴 토큰 순서로 정렬한다.
List<String> ocrImprintTokens(String rawText) {
  final out = <String>[];
  for (final line in rawText.split(RegExp(r'[\r\n]+'))) {
    for (final piece in line.split(RegExp(r'\s+'))) {
      final cleaned = piece.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');
      if (cleaned.length < 2 || cleaned.length > 10) continue;
      if (out.contains(cleaned)) continue;
      out.add(cleaned);
    }
  }
  out.sort((a, b) {
    final aMix = RegExp(r'[A-Z]').hasMatch(a) && RegExp(r'[0-9]').hasMatch(a) ? 1 : 0;
    final bMix = RegExp(r'[A-Z]').hasMatch(b) && RegExp(r'[0-9]').hasMatch(b) ? 1 : 0;
    if (aMix != bMix) return bMix.compareTo(aMix);
    final aHasLetter = RegExp(r'[A-Z]').hasMatch(a) ? 1 : 0;
    final bHasLetter = RegExp(r'[A-Z]').hasMatch(b) ? 1 : 0;
    if (aHasLetter != bHasLetter) return bHasLetter.compareTo(aHasLetter);
    return b.length.compareTo(a.length);
  });
  return out;
}

/// 기기 OCR 판독과 AI 판독 비교 결과
class OcrCrossCheckResult {
  final String deviceImprint;
  final String aiImprint;
  final bool mismatch;

  const OcrCrossCheckResult({
    required this.deviceImprint,
    required this.aiImprint,
    required this.mismatch,
  });

  /// 화면 경고 1줄 — 예: '기기 판독: NVR / AI 판독: HVR'
  String get warning => '기기 판독: $deviceImprint / AI 판독: $aiImprint';
}

/// AI가 읽은 각인(앞·뒤)과 기기 OCR 토큰을 비교한다. 둘 중 하나가 비면 null.
/// · 기기 토큰 중 하나라도 AI 각인과 정확히 같으면 일치(mismatch=false)
/// · 다르면 mismatch=true → 화면에 amber 경고 표시
OcrCrossCheckResult? crossCheckImprintOcr({
  required String ocrText,
  required String aiFrontImprint,
  String aiBackImprint = '',
}) {
  final aiList = <String>[
    cleanImprintKey(aiFrontImprint),
    cleanImprintKey(aiBackImprint),
  ].where((s) => s.isNotEmpty).toList();
  if (aiList.isEmpty) return null;
  final tokens = ocrImprintTokens(ocrText);
  if (tokens.isEmpty) return null;
  final device = tokens.first;
  final matched = tokens.any((t) => aiList.contains(t));
  return OcrCrossCheckResult(
    deviceImprint: device,
    aiImprint: aiList.first,
    mismatch: !matched,
  );
}
