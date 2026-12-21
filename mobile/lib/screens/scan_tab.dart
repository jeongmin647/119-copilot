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

import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../core/ai_db_match.dart';
import '../core/ai_vision_client.dart';
import '../core/app_theme.dart';
import '../core/guidelines_data.dart';
import '../core/pill_engine.dart';
import '../widgets/ai_scan_card.dart';
import '../widgets/common.dart';
import 'pill_detail_sheet.dart';

/// 처방전 사진의 위쪽 [fraction](0.0 ~ 1.0)을 검게 가린 PNG 바이트로 돌려준다.
/// · 환자 이름 · 주민번호 등이 있는 위쪽을 가린 뒤에만 AI로 보내기 위한 처리.
/// · 추가 패키지 없이 dart:ui의 이미지 코덱 · Canvas만 사용한다.
Future<Uint8List> maskTopPortion(Uint8List imageBytes, double fraction) async {
  final codec = await ui.instantiateImageCodec(imageBytes);
  final frame = await codec.getNextFrame();
  final src = frame.image;
  try {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    final w = src.width.toDouble();
    final h = src.height.toDouble();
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
      final data = await out.toByteData(format: ui.ImageByteFormat.png);
      if (data == null) throw StateError('이미지를 변환하지 못했습니다.');
      return data.buffer.asUint8List();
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
          mime = 'image/png';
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
            ? 'AI로 전송한 사진 · 위쪽 ${sentMask.round()}% 가림'
            : 'AI로 전송한 사진 · 가림 없음';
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

  void _applyAiRxResult(AiRxResult res, double sentMask) {
    final matches = matchRxDrugNames(widget.db, res.drugNames);
    final matchedItems = <PillItem>[];
    for (final m in matches) {
      final b = m.best;
      if (b != null) matchedItems.add(b);
    }
    final rules = collectRiskRules(matchedItems);
    setState(() {
      _aiBusy = false;
      _aiNeedsSettings = false;
      _aiResult = res;
      _rxMatches = matches;
      _rxRules = rules;
      _aiMaskedPct = sentMask;
      _aiError = res.drugNames.isEmpty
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
      description: '처방전·약봉투 사진을 고르면 상단 가림 미리보기가 열립니다. 가림 비율을 확인한 뒤 [가린 사진으로 AI 스캔]을 누르면 약품명을 읽어 오프라인 DB와 일괄 대조합니다.',
      icon: Icons.receipt_long_outlined,
      busy: _aiBusy,
      busyText: 'AI가 처방전 약품명을 읽는 중…',
      error: _aiError,
      errorNeedsSettings: _aiNeedsSettings,
      statusLine: 'AI: ${settings.summaryLine}',
      previewBytes: _aiRxPreviewBytes,
      previewLabel: _aiRxPreviewLabel,
      onCamera: () => _pickRxImage(fromCamera: true),
      onGallery: () => _pickRxImage(fromCamera: false),
    );
  }

  Widget _buildPrivacyNotice(AppPalette p) {
    final maskText = _aiMaskedPct > 0
        ? '이번 판독은 처방전 위쪽 ${_aiMaskedPct.round()}%를 가린 사진을 전송했습니다.'
        : (_maskPct > 0
            ? '판독을 시작하면 처방전 위쪽 ${_maskPct.round()}%를 가린 사진만 전송합니다.'
            : '가림 비율이 0%입니다 — 지금은 가리지 않고 전송합니다.');
    return Container(
      key: const Key('rx-privacy-notice'),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: p.navySoft,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(Icons.shield_outlined, size: 17, color: p.navy),
          ),
          const SizedBox(width: 7),
          Expanded(
            child: Text(
              '환자 이름·주민번호·주소 등 개인정보는 저장하지 않으며 약품 목록 판독에만 사용합니다. 촬영한 사진도 앱에 저장하지 않습니다. $maskText',
              style: TextStyle(fontSize: 11.8, fontWeight: FontWeight.w600, color: p.navy, height: 1.5),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAiRxResultCard(BuildContext context, AppPalette p) {
    final res = _aiResult!;
    final matches = _rxMatches;
    final matchedCount = matches.where((m) => m.best != null).length;
    final dangerWarning = _rxRules.where((r) => r.severity != 'info').toList();
    final infoRules = _rxRules.where((r) => r.severity == 'info').toList();
    return Container(
      key: const Key('rx-ai-result-card'),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
      decoration: appCardDecoration(p, radius: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.fact_check_outlined, size: 17, color: p.navy),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '처방전 판독 결과 · 약품 ${matches.length}개 · DB 일치 $matchedCount개',
                  key: const Key('rx-ai-result-title'),
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: p.ink),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            'AI가 읽은 약품명 ${res.drugNames.length}개를 식약처 오프라인 DB 25,551건과 일괄 대조했습니다.'
            '${_aiMaskedPct > 0 ? ' (처방전 위쪽 ${_aiMaskedPct.round()}% 가림 후 전송)' : ''}',
            style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w500, color: p.ink2, height: 1.45),
          ),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
            decoration: BoxDecoration(color: p.track, borderRadius: BorderRadius.circular(10)),
            child: Text(
              'AI 판독 약품명: ${res.drugNames.join(', ')}',
              key: const Key('rx-ai-drug-names'),
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: p.ink, height: 1.45),
            ),
          ),
          if (res.note.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              'AI 메모: ${res.note}',
              style: TextStyle(fontSize: 11.2, fontWeight: FontWeight.w600, color: p.ink3, height: 1.4),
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
            Text(
              '참고: ${infoRules.map((r) => r.title).join(' / ')}',
              key: const Key('rx-risk-info'),
              style: TextStyle(fontSize: 11.2, fontWeight: FontWeight.w600, color: p.navy, height: 1.4),
            ),
            const SizedBox(height: 8),
          ],
          for (var i = 0; i < matches.length; i++) ...[
            if (i > 0) const SizedBox(height: 12),
            _buildRxDrugBlock(context, i, matches[i], p),
          ],
          const SizedBox(height: 6),
          Text(
            '※ AI 판독은 참고용입니다. 최종 확인은 의약품 포장·처방전·성분 표기로 하세요.',
            style: TextStyle(fontSize: 11, fontWeight: FontWeight.w500, color: p.ink3, height: 1.4),
          ),
        ],
      ),
    );
  }

  Widget _buildRxDrugBlock(BuildContext context, int i, RxDrugMatch m, AppPalette p) {
    final best = m.best;
    final bestRules = best == null ? const <RedflagRule>[] : matchRedflagsForItems([best], limit: 1);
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
                style: TextStyle(fontSize: 12.3, fontWeight: FontWeight.w800, color: p.ink, height: 1.35),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        if (best != null) ...[
          Text(
            '오프라인 DB 일치 ${m.result.totalCount}건 · 1순위${m.aiName.trim() != best.itemName ? ' (${best.itemName})' : ''}',
            key: Key('rx-match-status-$i'),
            style: TextStyle(fontSize: 11.3, fontWeight: FontWeight.w800, color: p.greenFg, height: 1.4),
          ),
          const SizedBox(height: 6),
          PillResultCard(
            key: Key('rx-result-$i'),
            item: best,
            showMatchedNote: true,
            riskRule: bestRules.isEmpty ? null : bestRules.first,
            onTap: () => showPillDetailSheet(context, best, rules: bestRules),
          ),
          if (m.result.totalCount > 1) ...[
            const SizedBox(height: 4),
            Text(
              '※ 후보 ${m.result.totalCount}건 중 1순위만 표시합니다. 낱알 1정 탭의 약품명 검색에서 더 많은 후보를 볼 수 있습니다.',
              style: TextStyle(fontSize: 10.8, fontWeight: FontWeight.w500, color: p.ink3, height: 1.4),
            ),
          ],
        ] else ...[
          Container(
            key: Key('rx-nomatch-$i'),
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
            decoration: BoxDecoration(
              color: p.amberSoft,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              '오프라인 DB에서 이 약품명을 찾지 못했습니다. 약품명 철자를 확인하거나 낱알 1정 탭에서 각인으로 검색해 보세요.',
              style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: p.amberFg, height: 1.4),
            ),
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
          subtitle: '개인정보 가림 전송 · AI 약품명 판독 · 오프라인 DB 대조',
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
                ? '※ 처방전 · 약봉투 사진을 고르면 위쪽을 가릴 실시간 미리보기와 [가린 사진으로 AI 스캔] 버튼이 나타납니다. 가림 비율은 0%~60%에서 조절합니다.'
                : (_maskPct > 0
                    ? '※ 위 사진의 위쪽 ${_maskPct.round()}%를 검게 가린 뒤 [가린 사진으로 AI 스캔]을 누르면 그 이미지만 AI로 전송합니다. 가림 처리에 실패하면 전송하지 않습니다.'
                    : '※ 0% — 가리지 않은 사진 그대로 [가린 사진으로 AI 스캔] 시 전송됩니다.'),
            key: const Key('rx-mask-hint'),
            style: TextStyle(fontSize: 11.5, color: p.ink3, height: 1.45, fontWeight: FontWeight.w500),
          ),
          if (picked != null) ...[
            const SizedBox(height: 10),
            _RxRunButton(
              key: const Key('rx-ai-run'),
              label: _aiBusy ? 'AI 판독 중…' : '가린 사진으로 AI 스캔',
              enabled: !_aiBusy,
              busy: _aiBusy,
              onTap: _aiBusy ? null : _runAiRxScan,
            ),
            const SizedBox(height: 6),
            Text(
              _maskPct > 0
                  ? 'AI로 보낼 사진: 위쪽 ${_maskPct.round()}% 가림 · [카메라 찍기] · [사진첩]으로 다시 고를 수 있습니다'
                  : 'AI로 보낼 사진: 가림 없음 · [카메라 찍기] · [사진첩]으로 다시 고를 수 있습니다',
              key: const Key('rx-send-summary'),
              style: TextStyle(fontSize: 10.8, fontWeight: FontWeight.w600, color: p.ink3, height: 1.35),
            ),
          ],
        ],
      ),
    );
  }

  /// v2.22 — A안 실시간 가림 미리보기: 사진 상단 _maskPct% 영역에 반투명 검정 가림막 + 하단 주황 점선 +
  /// '개인정보 가림 영역 (AI 미전송)' 배지(Icons.lock_outline_rounded). 슬라이더를 움직이면 높이가 즉시 바뀐다.
  Widget _buildLivePreview(ScanImage image, AppPalette p) {
    final aspect = (_pickedAspect ?? 0.75).clamp(0.45, 2.4).toDouble();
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
                        fit: BoxFit.cover,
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
                  title: '가린 사진으로 AI 스캔',
                  desc: '[가린 사진으로 AI 스캔]을 눌러야 현재 비율만큼 실제로 검게 가린 사진만 AI로 전송합니다. 0%는 가림 없이 전송',
                ),
                Divider(height: 1),
                _StepRow(
                  number: '4',
                  title: 'AI 약품명 판독 + 내장 DB 대조',
                  desc: '처방전의 약품명을 읽어 식약처 25,551건 DB와 즉시 일괄 대조 · 고위험·주의 경고 확인',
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
