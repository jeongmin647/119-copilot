// 119 약물스캔 — 처방전 · 약봉투 탭 (v2.22: A안 실시간 상단 가림막 + 슬라이더 — 사진 선택 → 미리보기 위 가림막/주황 점선 확인 → [가린 사진으로 AI 스캔] 전송)
//  · v2.22: [카메라 찍기] · [사진첩]으로 사진을 고르면 바로 AI 호출하지 않고, 먼저 사진 미리보기 + 실시간 가림막 카드
//    (rx-mask-card)를 표시한다. 사진 상단 _maskPct% 영역에 반투명 검정 가림막(rx-live-mask-overlay)과
//    하단 주황색(#F59E0B) 점선 경계선(rx-live-mask-boundary), '개인정보 가림 영역 (AI 미전송)' 배지(rx-live-mask-badge ·
//    Icons.lock_outline_rounded)를 그리고, 사진 바로 아래 같은 카드 안의 '상단 가림 비율' 슬라이더(0~60% · 5% 단위)를
//    드래그하면 가림막 높이가 즉시 움직인다. [가린 사진으로 AI 스캔](rx-ai-run)을 누르면 현재 비율만큼 실제로
//    상단을 검게 마스킹한 바이트를 AI로 전송한다(0%면 가림 없이 원본 그대로 전송).
//  · v2.22: (?) 도움말에 있던 가림 미리보기 모형은 실시간 가림막과 중복되어 정리 — 도움말은 텍스트 설명만 남긴다.
//  · v2.12: '처방전 · 약봉투 AI 판독' 파란 그라데이션 히어로 박스(_RxPreviewCard · AI 스캔 배지)를 완전히 제거해
//    낱알 1정 · 다중 스캔처럼 ScreenHeader 바로 아래 AI 스캔 카드가 시작되도록 통일
//  · v2.11: AI 처방전 판독 카드에 전송한 가림 이미지 미리보기 썸네일 추가 — 분석 중 + 완료 후, 새 사진 선택 시 갱신
//  · v2.11 UI 정리: '웹앱에서도 사용할 수 있어요' 카드 삭제 · '이렇게 동작해요' + '개인정보 가림 미리보기'는 기본 접힘(rx-help-toggle) 도움말로 이동 · 상단 가림 비율 슬라이더와 rx-privacy-notice는 항상 표시
//  · v2.10 2단계: AI 처방전 판독 연동
//  · [카메라 찍기] · [사진첩] → 위쪽 가림 비율(_maskPct)만큼 검게 가린 이미지를 만들어 AI로 전송
//    (dart:ui 만 사용 · 추가 패키지 없음 · 가림 처리 실패 시 전송하지 않음)
//  · AI가 읽은 약품명 목록(drug_names)을 오프라인 식약처 DB 25,551건과 일괄 대조해
//    고위험/주의 경고(RiskBanner)와 약품별 결과 카드(PillResultCard)를 표시
//  · 환자 이름 · 주민번호 등 개인정보는 저장하지 않고 판독에만 사용함을 안내
//  · v3: 이모지 제거 · 벡터 아이콘

import 'dart:isolate';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;

import '../core/ai_db_match.dart';
import '../core/ai_vision_client.dart';
import '../core/app_theme.dart';
import '../core/confirmed_pill_store.dart';
import '../core/guidelines_data.dart';
import '../core/pill_engine.dart';
import '../widgets/ai_scan_card.dart';
import '../widgets/common.dart';
import 'pill_detail_sheet.dart';

/// 처방전 사진의 위쪽 [fraction](0.0 ~ 1.0)을 검게 가린 JPEG 바이트로 돌려준다.
/// · 환자 이름 · 주민번호 등이 있는 위쪽을 가린 뒤에만 AI로 보내기 위한 처리.
/// · 추가 패키지 없이 dart:ui의 이미지 코덱 · Canvas만 사용한다.
/// · v2.29: 무압축 PNG(2~3MB) 대신 JPEG(품질 [jpegQuality])로 인코딩해 전송 용량을 줄인다.
///   큰 사진(20만 화소 이상)은 Isolate에서 인코딩해 UI 멈춤을 막는다.
const int rxMaskJpegQuality = 82;

Uint8List _encodeRgbaToJpeg(Uint8List rgba, int width, int height, int quality) {
  final image = img.Image.fromBytes(
    width: width,
    height: height,
    bytes: rgba.buffer,
    // v2.29.1 — ByteData.buffer.asUint8List(offset, len)의 시작 오프셋을 명시한다.
    bytesOffset: rgba.offsetInBytes,
    order: img.ChannelOrder.rgba,
  );
  return img.encodeJpg(image, quality: quality);
}

Future<Uint8List> maskTopPortion(Uint8List imageBytes, double fraction) async {
  final codec = await ui.instantiateImageCodec(imageBytes);
  final frame = await codec.getNextFrame();
  final src = frame.image;
  try {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    final w = src.width.toDouble();
    final h = src.height.toDouble();
    // JPEG는 투명을 지원하지 않으므로 흰 배경 위에 그린 뒤 가림막을 올린다.
    canvas.drawRect(
      Rect.fromLTWH(0, 0, w, h),
      Paint()..color = const Color(0xFFFFFFFF),
    );
    canvas.drawImage(src, Offset.zero, Paint());
    final f = fraction.clamp(0.0, 0.95).toDouble();
    if (f > 0) {
      canvas.drawRect(
        Rect.fromLTWH(0, 0, w, h * f),
        Paint()..color = const Color(0xFF000000),
      );
    }
    final picture = recorder.endRecording();
    final out = await picture.toImage(src.width, src.height);
    try {
      final data = await out.toByteData(format: ui.ImageByteFormat.rawRgba);
      if (data == null) throw StateError('이미지를 변환하지 못했습니다.');
      final rgba = data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
      final width = src.width;
      final height = src.height;
      final pixels = width * height;
      if (pixels > 200000) {
        final copy = Uint8List.fromList(rgba);
        return await Isolate.run(
          () => _encodeRgbaToJpeg(copy, width, height, rxMaskJpegQuality),
        );
      }
      return _encodeRgbaToJpeg(rgba, width, height, rxMaskJpegQuality);
    } finally {
      out.dispose();
    }
  } finally {
    src.dispose();
    codec.dispose();
  }
}

/// v2.22 — 처방전 실시간 상단 가림 슬라이더 범위 (0% ~ 60% · 5% 단위 · 기본 20%)
const double rxMaskMinPct = 0;
const double rxMaskMaxPct = 60;
const int rxMaskDivisions = 12;
const double rxMaskDefaultPct = 20;

/// v2.22 — 가림막 하단 경계선 · 배지 강조색 (주황 #F59E0B)
const Color rxMaskBoundaryColor = Color(0xFFF59E0B);

/// v2.22 — 사진의 가로/세로 비율을 읽어 미리보기 상자의 비율을 사진과 똑같이 맞춘다.
/// · 가림막 높이(미리보기 높이 × _maskPct%)가 사진 위쪽 비율과 정확히 일치하도록 한다.
/// · 읽지 못한 사진(손상 등)은 null을 돌려주어 기본 비율(3:4)로 표시한다.
Future<double?> readImageAspectRatio(Uint8List imageBytes) async {
  ui.Codec? codec;
  try {
    codec = await ui.instantiateImageCodec(imageBytes);
    final frame = await codec.getNextFrame();
    final img = frame.image;
    try {
      if (img.width <= 0 || img.height <= 0) return null;
      return img.width / img.height;
    } finally {
      img.dispose();
    }
  } catch (_) {
    return null;
  } finally {
    codec?.dispose();
  }
}

/// v2.22 — 가림막 하단 주황 점선 경계선 페인터 (추가 패키지 없음)
class _DashedLinePainter extends CustomPainter {
  final Color color;

  const _DashedLinePainter({required this.color});

  static const double strokeWidth = 2;
  static const double dashWidth = 6;
  static const double dashGap = 4;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = strokeWidth
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    final y = size.height / 2;
    var x = 0.0;
    while (x < size.width) {
      final end = (x + dashWidth).clamp(0.0, size.width).toDouble();
      canvas.drawLine(Offset(x, y), Offset(end, y), paint);
      x += dashWidth + dashGap;
    }
  }

  @override
  bool shouldRepaint(covariant _DashedLinePainter oldDelegate) {
    return oldDelegate.color != color;
  }
}

class PrescriptionTab extends StatefulWidget {
  /// 오프라인 식약처 낱알 DB 25,551건 — AI가 읽은 약품명을 대조한다.
  final List<PillItem> db;

  const PrescriptionTab({super.key, required this.db});

  @override
  State<PrescriptionTab> createState() => _PrescriptionTabState();
}

class _PrescriptionTabState extends State<PrescriptionTab> with AutomaticKeepAliveClientMixin<PrescriptionTab> {
  @override
  bool get wantKeepAlive => true;

  double _maskPct = rxMaskDefaultPct;

  /// v2.22 — 사진을 고르면 바로 AI로 보내지 않고 먼저 미리보기 + 실시간 가림막 카드에 표시한다.
  ScanImage? _pickedImage;
  double? _pickedAspect;

  /// v2.10 2단계 — AI 처방전 판독 상태
  bool _aiBusy = false;
  String? _aiError;
  bool _aiNeedsSettings = false;
  AiRxResult? _aiResult;
  List<RxDrugMatch> _rxMatches = const [];
  List<RedflagRule> _rxRules = const [];
  double _aiMaskedPct = 0;

  /// v2.11 — AI로 실제 전송한 이미지(위쪽 가림 적용 후) 미리보기 · 새 사진 선택 시 갱신
  Uint8List? _aiRxPreviewBytes;
  String? _aiRxPreviewLabel;

  /// v2.22 — 하단 도움말('동작 방식 · 개인정보 가림 안내') 접이식 토글 · 기본 접힘
  bool _showHelp = false;

  /// v2.22 — [카메라 찍기] · [사진첩] : 사진만 골라 미리보기 + 실시간 가림막 카드에 띄운다 (AI 호출 안 함)
  Future<void> _pickRxImage({required bool fromCamera}) async {
    if (_aiBusy) return;
    final services = aiServicesOf(context);
    final settings = services.store.settings;
    if (!settings.isConfigured) {
      setState(() {
        _aiError = 'AI 설정을 먼저 완료해 주세요 — ${settings.missingHint}';
        _aiNeedsSettings = true;
        _aiResult = null;
        _rxMatches = const [];
        _rxRules = const [];
        _aiMaskedPct = 0;
        _aiRxPreviewBytes = null;
        _aiRxPreviewLabel = null;
      });
      return;
    }
    ScanImage? image;
    try {
      // v2.23 — 처방전은 1024px · 품질 78 유지 + EXIF 회전만 반영 (ImagePickerAdapter 전용 메서드)
      final picker = services.picker;
      if (picker is ImagePickerAdapter) {
        image = fromCamera
            ? await picker.capturePrescriptionFromCamera()
            : await picker.pickPrescriptionFromGallery();
      } else {
        image = fromCamera ? await picker.captureFromCamera() : await picker.pickFromGallery();
      }
    } on AiVisionException catch (e) {
      if (!mounted) return;
      setState(() {
        _aiError = e.message;
        _aiNeedsSettings = e.needsSettings;
        _aiRxPreviewBytes = null;
        _aiRxPreviewLabel = null;
      });
      return;
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _aiError = '사진을 가져오지 못했습니다. 다시 시도해 주세요.';
        _aiNeedsSettings = false;
        _aiRxPreviewBytes = null;
        _aiRxPreviewLabel = null;
      });
      return;
    }
    if (image == null) return; // 사용자가 촬영 · 선택을 취소

    FocusManager.instance.primaryFocus?.unfocus();
    final aspect = await readImageAspectRatio(image.bytes);
    if (!mounted) return;
    setState(() {
      _pickedImage = image;
      _pickedAspect = aspect;
      _aiError = null;
      _aiNeedsSettings = false;
      _aiResult = null;
      _rxMatches = const [];
      _rxRules = const [];
      _aiMaskedPct = 0;
      _aiRxPreviewBytes = null;
      _aiRxPreviewLabel = null;
    });
  }

  /// v2.22 — [가린 사진으로 AI 스캔] : 현재 슬라이더 비율(_maskPct)만큼 실제로 상단을 검게 가린 이미지 바이트를
  /// AI 서버로 전송해 판독한다. 0%면 가림 없이 원본 형식 그대로 전송한다.
  Future<void> _runAiRxScan() async {
    if (_aiBusy) return;
    final image = _pickedImage;
    if (image == null) return;
    final services = aiServicesOf(context);
    final settings = services.store.settings;
    if (!settings.isConfigured) {
      setState(() {
        _aiError = 'AI 설정을 먼저 완료해 주세요 — ${settings.missingHint}';
        _aiNeedsSettings = true;
        _aiResult = null;
        _rxMatches = const [];
        _rxRules = const [];
        _aiRxPreviewBytes = null;
        _aiRxPreviewLabel = null;
      });
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    final maskPct = _maskPct;
    // v2.29 — 가림 0% 상태로 전송하면 개인정보가 그대로 나가므로 1회 확인 다이얼로그를 띄운다.
    if (maskPct <= 0) {
      final ok = await _confirmZeroMaskSend();
      if (!mounted || ok != true) return;
    }
    setState(() {
      _aiBusy = true;
      _aiError = null;
      _aiNeedsSettings = false;
      _aiResult = null;
      _rxMatches = const [];
      _rxRules = const [];
      _aiMaskedPct = 0;
      _aiRxPreviewBytes = null;
      _aiRxPreviewLabel = null;
    });

    try {
      var bytes = image.bytes;
      var mime = image.mimeType;
      var sentMask = 0.0;
      if (maskPct > 0) {
        try {
          bytes = await maskTopPortion(image.bytes, maskPct / 100);
          mime = 'image/jpeg';
          sentMask = maskPct;
        } catch (_) {
          // 가림 처리에 실패하면 개인정보 보호를 위해 사진을 전송하지 않는다.
          if (!mounted) return;
          setState(() {
            _aiBusy = false;
            _aiError = '처방전 위쪽 가림 처리에 실패해 사진을 전송하지 않았습니다. 다른 사진으로 다시 시도해 주세요.';
            _aiNeedsSettings = false;
          });
          return;
        }
      }
      // v2.11: 실제 전송하는 이미지(가림 적용 후)를 카드 미리보기로 먼저 보여 준다.
      if (!mounted) return;
      setState(() {
        _aiRxPreviewBytes = bytes;
        _aiRxPreviewLabel = sentMask > 0
            ? '전송 사진 · 위쪽 ${sentMask.round()}% 가림'
            : '전송 사진 · 가림 없음';
      });
      final res = await services.client.analyzePrescription(settings, bytes, mimeType: mime);
      if (!mounted) return;
      _applyAiRxResult(res, sentMask);
    } on AiVisionException catch (e) {
      if (!mounted) return;
      setState(() {
        _aiBusy = false;
        _aiError = e.message;
        _aiNeedsSettings = e.needsSettings;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _aiBusy = false;
        _aiError = 'AI 판독 중 알 수 없는 오류가 발생했습니다. 다시 시도해 주세요.';
        _aiNeedsSettings = false;
      });
    }
  }

  /// v2.29 — 가림 0%로 전송할 때 한 번 확인하는 다이얼로그. '전송'을 골라야 true.
  Future<bool?> _confirmZeroMaskSend() {
    return showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        key: const Key('rx-mask-zero-confirm-dialog'),
        title: const Text('가림 0% · 원본 전체 전송'),
        content: const Text(
          '상단 가림 없이 사진 전체가 AI 서버로 전송됩니다.\n환자 이름·주민번호 등 개인정보가 보이는 사진이면 취소하고 먼저 가림 비율을 올려 주세요.',
        ),
        actions: [
          TextButton(
            key: const Key('rx-mask-zero-cancel'),
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('취소'),
          ),
          FilledButton(
            key: const Key('rx-mask-zero-confirm'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('원본 그대로 전송'),
          ),
        ],
      ),
    );
  }

  void _applyAiRxResult(AiRxResult res, double sentMask) {
    // v2.24 — 약봉투·조제내역서 줄 단위 4중 대조 (모름 행 유지 · 이름/성분 경로 합침)
    final matches = matchRxRows(widget.db, res);
    final matchedItems = <PillItem>[];
    for (final m in matches) {
      final b = m.best;
      if (b != null) matchedItems.add(b);
    }
    final rules = collectRiskRules(matchedItems);
    final rows = res.effectiveRows;
    setState(() {
      _aiBusy = false;
      _aiNeedsSettings = false;
      _aiResult = res;
      _rxMatches = matches;
      _rxRules = rules;
      _aiMaskedPct = sentMask;
      _aiError = rows.isEmpty
          ? '처방전에서 약품명을 읽지 못했습니다.${res.note.isNotEmpty ? ' (${res.note})' : ''} 약품 목록이 선명하게 보이도록 다시 촬영해 주세요.'
          : null;
    });
  }

  Widget _buildAiRxCard(BuildContext context) {
    final scope = AiScope.maybeOf(context);
    final settings = scope?.store.settings ?? defaultAiServices.store.settings;
    return AiScanCard(
      prefix: 'rx',
      title: 'AI 처방전 판독',
      description: '약봉투·조제내역서 사진 → 가림 후 AI 판독',
      icon: Icons.receipt_long_outlined,
      busy: _aiBusy,
      busyText: 'AI가 처방전 약품명을 읽는 중…',
      error: _aiError,
      errorNeedsSettings: _aiNeedsSettings,
      statusLine: 'AI: ${settings.cardStatusLine}',
      previewBytes: _aiRxPreviewBytes,
      previewLabel: _aiRxPreviewLabel,
      onCamera: () => _pickRxImage(fromCamera: true),
      onGallery: () => _pickRxImage(fromCamera: false),
    );
  }

  Widget _buildPrivacyNotice(AppPalette p) {
    final maskText = _aiMaskedPct > 0
        ? '위쪽 ${_aiMaskedPct.round()}% 가림 전송'
        : (_maskPct > 0
            ? '전송 시 위쪽 ${_maskPct.round()}% 가림'
            : '가림 0% · 원본 전송');
    return Container(
      key: const Key('rx-privacy-notice'),
      padding: const EdgeInsets.fromLTRB(12, 9, 12, 9),
      decoration: BoxDecoration(
        color: p.navySoft,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(Icons.shield_outlined, size: 16, color: p.navy),
          ),
          const SizedBox(width: 7),
          Expanded(
            child: Text(
              '개인정보·사진은 저장하지 않아요 · $maskText',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: p.navy, height: 1.35),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAiRxResultCard(BuildContext context, AppPalette p) {
    final res = _aiResult!;
    final matches = _rxMatches;
    final rows = res.effectiveRows;
    final matchedCount = matches.where((m) => m.best != null).length;
    final store = ConfirmedPillsScope.maybeOf(context);
    // v2.29 — 한 줄에 후보가 2건 이상일 때 2번째 후보를 확인해도 '확인 완료'가 되도록
    //   각 줄의 후보들 중 하나라도 확인됐는지로 판정한다.
    final matchedRows = matches.where((m) => m.best != null).toList();
    final confirmedAll = matchedRows.isNotEmpty &&
        store != null &&
        matchedRows.every((m) => m.candidates.any((c) => store.isConfirmed(c.item)));
    final status = matchedCount == 0
        ? PillResultStatus.readFailed
        : (confirmedAll ? PillResultStatus.confirmed : PillResultStatus.beforeSelect);
    final unknownCount = matches.where((m) => m.isUnknownRow).length;
    final dangerWarning = _rxRules.where((r) => r.severity != 'info').toList();
    final infoRules = _rxRules.where((r) => r.severity == 'info').toList();
    // v2.26 — 유사 이름(1글자 오독 보정)으로 맞은 행은 '일치'가 아니라 '유사'로 따로 센다.
    final similarCount = matches.where((m) => m.similarNameUsed).length;
    final exactMatchedCount = matchedCount - similarCount;
    final titleParts = <String>[
      '약봉투 판독',
      '${rows.length}줄',
      '일치 $exactMatchedCount',
      if (similarCount > 0) '유사 $similarCount',
      if (unknownCount > 0) '모름 $unknownCount',
      if (_aiMaskedPct > 0) '위쪽 ${_aiMaskedPct.round()}% 가림',
    ];
    return Container(
      key: const Key('rx-ai-result-card'),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
      decoration: appCardDecoration(p, radius: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              ResultStatusLabel(
                key: const Key('rx-result-status-label'),
                status: status,
                candidateCount: matchedCount,
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            titleParts.join(' · '),
            key: const Key('rx-ai-result-title'),
            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: p.ink),
          ),
          if (res.drugNames.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              'AI 판독: ${res.drugNames.join(', ')}',
              key: const Key('rx-ai-drug-names'),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: p.ink2, height: 1.35),
            ),
          ],
          if (res.barcode.trim().isNotEmpty) ...[
            const SizedBox(height: 6),
            Container(
              key: const Key('rx-barcode-chip'),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
              decoration: BoxDecoration(color: p.track, borderRadius: BorderRadius.circular(8)),
              child: Text(
                '읽힌 코드: ${res.barcode.trim()} (미대조)',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: p.ink2),
              ),
            ),
          ],
          if (res.note.isNotEmpty) ...[
            const SizedBox(height: 3),
            Text(
              'AI 메모: ${res.note}',
              style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: p.ink3, height: 1.35),
            ),
          ],
          if (dangerWarning.isNotEmpty) ...[
            const SizedBox(height: 10),
            for (final r in dangerWarning) ...[
              RiskBanner(key: Key('rx-risk-${r.id}'), rule: r, dense: true),
              const SizedBox(height: 8),
            ],
          ],
          if (infoRules.isNotEmpty) ...[
            const SizedBox(height: 2),
            Text(
              '참고: ${infoRules.map((r) => r.title).join(' / ')}',
              key: const Key('rx-risk-info'),
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: p.navy, height: 1.35),
            ),
            const SizedBox(height: 8),
          ],
          for (var i = 0; i < matches.length; i++) ...[
            if (i > 0) const SizedBox(height: 12),
            _buildRxDrugBlock(context, i, matches[i], p),
          ],
        ],
      ),
    );
  }

  Widget _buildRxUnknownBlock(int i, RxDrugMatch m, AppPalette p) {
    return Container(
      key: Key('rx-drug-$i'),
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
      decoration: BoxDecoration(color: p.amberSoft, borderRadius: BorderRadius.circular(12)),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(color: p.navy, borderRadius: BorderRadius.circular(6)),
            child: Text(
              '#${i + 1}',
              style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: Colors.white),
            ),
          ),
          const SizedBox(width: 6),
          Text(
            '모름',
            key: Key('rx-unknown-row-$i'),
            style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: p.amberFg),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              '못 읽은 줄 · 직접 확인',
              textAlign: TextAlign.right,
              style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: p.amberFg),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRxDrugBlock(BuildContext context, int i, RxDrugMatch m, AppPalette p) {
    if (m.isUnknownRow) return _buildRxUnknownBlock(i, m, p);
    final cands = m.candidates;
    final row = m.row;
    final meta = <String>[
      if (row.ediCode.isNotEmpty) '코드 ${row.ediCode} (미대조)',
      if (row.ingredient.trim().isNotEmpty)
        '성분 ${row.ingredient.trim()}${row.strength.trim().isEmpty ? '' : ' ${row.strength.trim()}'}',
    ];
    return Column(
      key: Key('rx-drug-$i'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(color: p.navy, borderRadius: BorderRadius.circular(6)),
              child: Text(
                '#${i + 1}',
                style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: Colors.white),
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                '처방전 약품명: ${m.aiName}',
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: p.ink, height: 1.3),
              ),
            ),
          ],
        ),
        if (meta.isNotEmpty) ...[
          const SizedBox(height: 3),
          Text(
            meta.join(' · '),
            key: Key('rx-row-meta-$i'),
            style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: p.ink3, height: 1.3),
          ),
        ],
        if (m.needsConfirmation) ...[
          const SizedBox(height: 6),
          Row(
            key: Key('rx-needs-confirm-$i'),
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(color: p.amberSoft, borderRadius: BorderRadius.circular(6)),
                child: Text(
                  '확인 필요',
                  style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: p.amberFg),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '경로별 후보가 달라요 · 직접 선택',
                  style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: p.amberFg),
                ),
              ),
            ],
          ),
        ],
        // v2.26 — 유사 이름 보정 결과는 주황/경고 배지로 명확히 알린다 (절대 '이름 일치'로 표시하지 않음)
        if (m.similarNameUsed) ...[
          const SizedBox(height: 6),
          Row(
            key: Key('rx-similar-warning-$i'),
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(color: p.amberSoft, borderRadius: BorderRadius.circular(6)),
                child: Text(
                  rxPathSimilarName,
                  style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: p.amberFg),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '1글자 오독 보정 후보 · 실물 각인·포장으로 직접 확인',
                  style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: p.amberFg),
                ),
              ),
            ],
          ),
        ],
        const SizedBox(height: 6),
        if (cands.isEmpty) ...[
          Container(
            key: Key('rx-nomatch-$i'),
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
            decoration: BoxDecoration(
              color: p.amberSoft,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              'DB 일치 없음 · 낱알 1정 탭에서 각인으로 검색',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: p.amberFg, height: 1.35),
            ),
          ),
        ] else ...[
          Text(
            m.similarNameUsed
                ? '유사 이름 후보 ${m.result.totalCount}건 · 확인 필요'
                    '${cands.first.doseLabel == null ? '' : ' · ${cands.first.doseLabel}'}'
                : 'DB 일치 ${m.result.totalCount}건 · ${cands.first.paths.join(' + ')}'
                    '${cands.first.doseLabel == null ? '' : ' · ${cands.first.doseLabel}'}',
            key: Key('rx-match-status-$i'),
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w800,
              color: m.similarNameUsed ? p.amberFg : p.greenFg,
              height: 1.3,
            ),
          ),
          const SizedBox(height: 6),
          GridView.builder(
            key: Key('rx-grid-$i'),
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            padding: EdgeInsets.zero,
            itemCount: cands.length,
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2,
              crossAxisSpacing: 10,
              mainAxisSpacing: 10,
              mainAxisExtent: 196,
            ),
            itemBuilder: (context, j) {
              final c = cands[j];
              final rules = matchRedflagsForItems([c.item], limit: 1);
              return PillResultCard(
                key: Key(j == 0 ? 'rx-result-$i' : 'rx-cand-$i-$j'),
                item: c.item,
                grid: true,
                pathLabels: c.paths,
                doseLabel: c.doseLabel,
                riskRule: rules.isEmpty ? null : rules.first,
                onTap: () => showPillDetailSheet(context, c.item, rules: rules),
              );
            },
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final p = AppPalette.of(context);
    final showResult = _aiResult != null && _rxMatches.isNotEmpty;
    return ListView(
      padding: EdgeInsets.zero,
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      children: [
        const ScreenHeader(
          icon: Icons.description_outlined,
          title: '처방전 · 약봉투',
          subtitle: '가림 후 AI 판독 · 오프라인 DB 대조',
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 10, 20, 28),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // v2.12: 큰 파란 히어로 박스 삭제 — ScreenHeader 바로 아래 AI 처방전 판독 카드부터 시작
              // v2.10: AI 처방전 판독 카드 — [카메라 찍기] · [사진첩] · [AI 설정]
              _buildAiRxCard(context),
              if (showResult) ...[
                const SizedBox(height: 12),
                _buildAiRxResultCard(context, p),
              ],
              const SizedBox(height: 14),
              _buildMaskRatioCard(p),
              const SizedBox(height: 12),
              _buildPrivacyNotice(p),
              const SizedBox(height: 12),
              _buildHelpToggle(p),
              AnimatedSize(
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeInOutCubic,
                alignment: Alignment.topCenter,
                child: _showHelp ? _buildHelpContent(p) : const SizedBox(width: double.infinity, height: 0),
              ),
              const SizedBox(height: 22),
              const DisclaimerBox(),
            ],
          ),
        ),
      ],
    );
  }


  /// v2.22 — 실시간 상단 가림막 카드 (사진 선택 전: 가림 비율 슬라이더만 / 선택 후: 사진 미리보기 + 실시간 가림막 + 슬라이더 + [가린 사진으로 AI 스캔])
  Widget _buildMaskRatioCard(AppPalette p) {
    final picked = _pickedImage;
    return HairlineCard(
      key: const Key('rx-mask-card'),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (picked != null) ...[
            _buildLivePreview(picked, p),
            const SizedBox(height: 12),
          ],
          Row(
            children: [
              Icon(Icons.shield_outlined, size: 17, color: p.navy),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '상단 가림 비율',
                  key: const Key('rx-mask-label'),
                  style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: p.ink),
                ),
              ),
              Text(
                '${_maskPct.round()}%',
                key: const Key('rx-mask-percent'),
                style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: p.navy),
              ),
            ],
          ),
          Slider(
            key: const Key('rx-mask-slider'),
            value: _maskPct,
            min: rxMaskMinPct,
            max: rxMaskMaxPct,
            divisions: rxMaskDivisions,
            activeColor: p.primary,
            inactiveColor: p.line,
            // v3: 좌우 슬라이드(PageView) 안에서 값 말풍선 오버레이가 프레임
            // 이탈 시 NaN을 그리던 Flutter 이슈를 피하려고 말풍선을 뺐습니다.
            onChanged: _aiBusy ? null : (v) => setState(() => _maskPct = v),
          ),
          Text(
            picked == null
                ? '사진을 고르면 가림 미리보기가 열립니다'
                : (_maskPct > 0
                    ? '${_maskPct.round()}% 가림 후 전송'
                    : '가림 없음 — 원본 전송'),
            key: const Key('rx-mask-hint'),
            style: TextStyle(fontSize: 12, color: p.ink3, height: 1.3, fontWeight: FontWeight.w500),
          ),
          if (picked != null) ...[
            const SizedBox(height: 10),
            _RxRunButton(
              key: const Key('rx-ai-run'),
              label: _aiBusy ? 'AI 판독 중…' : 'AI로 스캔',
              enabled: !_aiBusy,
              busy: _aiBusy,
              onTap: _aiBusy ? null : _runAiRxScan,
            ),
          ],
        ],
      ),
    );
  }

  /// v2.22 — A안 실시간 가림 미리보기: 사진 상단 _maskPct% 영역에 반투명 검정 가림막 + 하단 주황 점선 +
  /// '개인정보 가림 영역 (AI 미전송)' 배지(Icons.lock_outline_rounded). 슬라이더를 움직이면 높이가 즉시 바뀐다.
  Widget _buildLivePreview(ScanImage image, AppPalette p) {
    // v2.29 — 비율을 0.45~2.4로 잘라쓰지 않고 원본 비율 그대로 + BoxFit.contain으로 표시해
    //   미리보기 가림 경계와 실제 maskTopPortion() 경계가 정확히 일치하게 한다.
    final aspect = _pickedAspect ?? 0.75;
    final showMask = _maskPct > 0;
    return Container(
      key: const Key('rx-live-preview'),
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(
        color: p.track,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 260),
          child: AspectRatio(
            aspectRatio: aspect,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final maskH = constraints.maxHeight * (_maskPct / 100);
                  final boundaryTop = maskH.clamp(0.0, (constraints.maxHeight - 3.0).clamp(0.0, double.infinity)).toDouble();
                  return Stack(
                    fit: StackFit.expand,
                    children: [
                      Image.memory(
                        image.bytes,
                        key: const Key('rx-live-preview-image'),
                        fit: BoxFit.contain,
                        gaplessPlayback: true,
                        errorBuilder: (context, error, stackTrace) => Container(
                          color: p.isDark ? const Color(0xFF111827) : p.surface,
                          alignment: Alignment.center,
                          child: Icon(Icons.image_outlined, size: 28, color: p.ink3),
                        ),
                      ),
                      if (showMask) ...[
                        Positioned(
                          top: 0,
                          left: 0,
                          right: 0,
                          height: maskH,
                          child: const ColoredBox(
                            key: Key('rx-live-mask-overlay'),
                            color: Color(0x8C000000),
                          ),
                        ),
                        Positioned(
                          top: boundaryTop,
                          left: 0,
                          right: 0,
                          height: 3,
                          child: CustomPaint(
                            key: const Key('rx-live-mask-boundary'),
                            painter: const _DashedLinePainter(color: rxMaskBoundaryColor),
                          ),
                        ),
                      ],
                      Positioned(
                        top: 8,
                        left: 8,
                        right: 8,
                        child: Align(
                          alignment: Alignment.topLeft,
                          child: showMask
                              ? Container(
                                  key: const Key('rx-live-mask-badge'),
                                  padding: const EdgeInsets.fromLTRB(7, 4, 8, 4),
                                  decoration: BoxDecoration(
                                    color: const Color(0xCC0F172A),
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(color: rxMaskBoundaryColor.withValues(alpha: 0.9)),
                                  ),
                                  child: const Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(Icons.lock_outline_rounded, size: 13, color: rxMaskBoundaryColor),
                                      SizedBox(width: 4),
                                      Flexible(
                                        child: Text(
                                          '개인정보 가림 영역 (AI 미전송)',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 10.3,
                                            fontWeight: FontWeight.w800,
                                            color: Colors.white,
                                            height: 1.25,
                                            letterSpacing: -0.2,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                )
                              : Container(
                                  key: const Key('rx-live-mask-none'),
                                  padding: const EdgeInsets.fromLTRB(7, 4, 8, 4),
                                  decoration: BoxDecoration(
                                    color: const Color(0xCC0F172A),
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(color: Colors.white54),
                                  ),
                                  child: const Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(Icons.lock_open_rounded, size: 13, color: Colors.white70),
                                      SizedBox(width: 4),
                                      Flexible(
                                        child: Text(
                                          '가림 없음 · 사진 전체 전송',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 10.3,
                                            fontWeight: FontWeight.w800,
                                            color: Colors.white,
                                            height: 1.25,
                                            letterSpacing: -0.2,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// v2.11 — (?) 원형 물음표 토글 · 기본 접힘(_showHelp = false) · 탭하면 부드럽게 펼침/접힘
  Widget _buildHelpToggle(AppPalette p) {
    return Container(
      decoration: appCardDecoration(p, radius: 16),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: const Key('rx-help-toggle'),
          onTap: () => setState(() => _showHelp = !_showHelp),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
            child: Row(
              children: [
                Container(
                  width: 24,
                  height: 24,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: p.navySoft,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(Icons.help_outline_rounded, size: 16, color: p.navy),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '동작 방식 · 개인정보 가림 안내',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: p.ink),
                  ),
                ),
                AnimatedRotation(
                  turns: _showHelp ? 0.5 : 0,
                  duration: const Duration(milliseconds: 200),
                  child: Icon(Icons.expand_more_rounded, size: 20, color: p.ink3),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// v2.22 — 접었다 펴는 도움말: '이렇게 동작해요' 단계 안내 (가림 미리보기 모형은 실시간 가림막 카드와 중복되어 텍스트 설명만 남긴다)
  Widget _buildHelpContent(AppPalette p) {
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SectionLabel('이렇게 동작해요', icon: Icons.checklist_rounded),
          const SizedBox(height: 8),
          const HairlineCard(
            padding: EdgeInsets.fromLTRB(14, 6, 14, 6),
            child: Column(
              children: [
                _StepRow(
                  number: '1',
                  title: '처방전 · 약봉투 촬영',
                  desc: '환자 정보와 약품 목록이 함께 보이도록 촬영하거나 사진첩에서 선택',
                ),
                Divider(height: 1),
                _StepRow(
                  number: '2',
                  title: '상단 가림 비율 조절',
                  desc: '사진을 고르면 위쪽 가림막과 주황 점선이 실시간으로 보입니다. 슬라이더(0~60% · 5% 단위)로 비율을 맞춥니다',
                ),
                Divider(height: 1),
                _StepRow(
                  number: '3',
                  title: 'AI로 스캔',
                  desc: '[AI로 스캔]을 누르면 받은 가림 비율만큼 실제로 검게 가린 사진만 AI로 전송합니다. 0%는 가림 없이 전송',
                ),
                Divider(height: 1),
                _StepRow(
                  number: '4',
                  title: '4중 대조',
                  desc: 'EDI 코드 인식 · 약품명 대조 · 성분명+함량 대조 — 25,551건 DB와 즉시 대조하고 고위험 경고 확인 (바코드·QR 원문은 판독·전송하지 않습니다)',
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          HairlineCard(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.shield_outlined, size: 18, color: p.navy),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        '개인정보 가림 안내',
                        style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: p.ink),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  '처방전 · 약봉투 사진은 환자 정보가 있는 위쪽을 슬라이더 비율만큼 검게 가린 뒤에만 AI로 보냅니다. 사진을 고른 직후에는 AI로 전송되지 않으며, 가림 처리에 실패하면 사진을 보내지 않습니다.',
                  style: TextStyle(fontSize: 12.5, color: p.ink2, height: 1.5),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// v2.22 — 처방전 [가린 사진으로 AI 스캔] 메인 버튼 (사진을 고른 뒤 활성화 · 판독 중 스피너)
class _RxRunButton extends StatelessWidget {
  final String label;
  final bool enabled;
  final bool busy;
  final VoidCallback? onTap;

  const _RxRunButton({
    super.key,
    required this.label,
    required this.enabled,
    required this.busy,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    final Color bg;
    final Color fg;
    if (busy) {
      bg = p.lineStrong;
      fg = Colors.white;
    } else if (enabled) {
      bg = p.primary;
      fg = Colors.white;
    } else {
      bg = p.lineStrong;
      fg = p.ink3;
    }
    return Semantics(
      button: true,
      enabled: enabled,
      label: label,
      child: Material(
        color: bg,
        borderRadius: BorderRadius.circular(13),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: SizedBox(
            height: 48,
            child: Center(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (busy) ...[
                    SizedBox(
                      width: 15,
                      height: 15,
                      child: CircularProgressIndicator(strokeWidth: 2.1, color: fg),
                    ),
                    const SizedBox(width: 7),
                  ] else ...[
                    Icon(Icons.document_scanner_outlined, size: 18, color: fg),
                    const SizedBox(width: 6),
                  ],
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: fg),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _StepRow extends StatelessWidget {
  final String number;
  final String title;
  final String desc;

  const _StepRow({required this.number, required this.title, required this.desc});

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 11),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 24,
            height: 24,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: p.primary, shape: BoxShape.circle),
            child: Text(
              number,
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: Colors.white),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: p.ink),
                ),
                const SizedBox(height: 2),
                Text(
                  desc,
                  style: TextStyle(fontSize: 12.3, fontWeight: FontWeight.w500, color: p.ink2, height: 1.45),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
