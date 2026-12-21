// 119 약물스캔 — 처방전 · 약봉투 탭 (v2.12: 상단 큰 파란 히어로 박스 제거 — ScreenHeader 바로 아래 AI 처방전 판독 카드부터 시작)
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

  double _maskPct = 20;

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

  /// v2.11 — 하단 도움말('동작 방식 · 개인정보 가림 미리보기') 접이식 토글 · 기본 접힘
  bool _showHelp = false;

  Future<void> _runAiRxScan({required bool fromCamera}) async {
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
        _aiRxPreviewBytes = null;
        _aiRxPreviewLabel = null;
      });
      return;
    }
    ScanImage? image;
    try {
      image = fromCamera ? await services.picker.captureFromCamera() : await services.picker.pickFromGallery();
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
      description: '처방전·약봉투를 촬영하거나 사진첩에서 고르면 AI가 약품명을 읽어 오프라인 DB와 일괄 대조합니다.',
      icon: Icons.receipt_long_outlined,
      busy: _aiBusy,
      busyText: 'AI가 처방전 약품명을 읽는 중…',
      error: _aiError,
      errorNeedsSettings: _aiNeedsSettings,
      statusLine: 'AI: ${settings.summaryLine}',
      previewBytes: _aiRxPreviewBytes,
      previewLabel: _aiRxPreviewLabel,
      onCamera: () => _runAiRxScan(fromCamera: true),
      onGallery: () => _runAiRxScan(fromCamera: false),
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
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: p.navyBorder, width: 1),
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
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: p.line, width: 1),
      ),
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
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: p.amberBorder, width: 1),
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


  /// v2.11 — 개인정보 상단 가림 비율 슬라이더 (항상 보이는 기본 영역)
  Widget _buildMaskRatioCard(AppPalette p) {
    return HairlineCard(
      key: const Key('rx-mask-card'),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.shield_outlined, size: 17, color: p.navy),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '개인정보 상단 가림 비율',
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
            value: _maskPct,
            min: 0,
            max: 40,
            divisions: 8,
            activeColor: p.primary,
            inactiveColor: p.line,
            // v3: 좌우 슬라이드(PageView) 안에서 값 말풍선 오버레이가 프레임
            // 이탈 시 NaN을 그리던 Flutter 이슈를 피하려고 말풍선을 뺐습니다.
            onChanged: (v) => setState(() => _maskPct = v),
          ),
          Text(
            '※ [카메라 찍기] · [사진첩]으로 고른 처방전 사진의 위쪽을 이 비율만큼 검게 가린 뒤 AI로 보냅니다. 가림 처리에 실패하면 사진을 보내지 않습니다.',
            style: TextStyle(fontSize: 11.5, color: p.ink3, height: 1.45, fontWeight: FontWeight.w500),
          ),
        ],
      ),
    );
  }

  /// v2.11 — (?) 원형 물음표 토글 · 기본 접힘(_showHelp = false) · 탭하면 부드럽게 펼침/접힘
  Widget _buildHelpToggle(AppPalette p) {
    return Material(
      color: p.surface,
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: const Key('rx-help-toggle'),
        onTap: () => setState(() => _showHelp = !_showHelp),
        child: Container(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: p.line, width: 1),
          ),
          child: Row(
            children: [
              Container(
                width: 24,
                height: 24,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: p.navySoft,
                  shape: BoxShape.circle,
                  border: Border.all(color: p.navyBorder, width: 1),
                ),
                child: Icon(Icons.help_outline_rounded, size: 16, color: p.navy),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '동작 방식 · 개인정보 가림 미리보기',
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
    );
  }

  /// v2.11 — 접었다 펴는 도움말: '이렇게 동작해요' 단계 안내 + '개인정보 가림 미리보기' 모형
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
                  title: '개인정보 가림 확인',
                  desc: '위쪽 가림 비율(기본 20%)만큼 검게 가린 사진만 AI로 전송',
                ),
                Divider(height: 1),
                _StepRow(
                  number: '3',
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
                        '개인정보 가림 미리보기',
                        style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: p.ink),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  '처방전 · 약봉투 사진은 환자 정보가 있는 위쪽을 위 슬라이더 비율만큼 가린 뒤에만 AI로 보냅니다.',
                  style: TextStyle(fontSize: 12.5, color: p.ink2, height: 1.5),
                ),
                const SizedBox(height: 12),
                SizedBox(
                  height: 150,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        return Stack(
                          children: [
                            Positioned.fill(child: _buildMockPrescription(p)),
                            Positioned(
                              top: 0,
                              left: 0,
                              right: 0,
                              child: SizedBox(
                                height: constraints.maxHeight * (_maskPct / 100),
                                child: const ColoredBox(color: Color(0xFF0F172A)),
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  '위쪽 ${_maskPct.round()}%를 검게 가린 모습입니다. 실제 사진도 이 비율만큼 가린 뒤에만 AI로 전송합니다.',
                  style: TextStyle(fontSize: 11.5, color: p.ink3, height: 1.45, fontWeight: FontWeight.w500),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }


  Widget _buildMockPrescription(AppPalette p) {
    return Container(
      color: const Color(0xFFF8FAFC),
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 34,
                height: 34,
                alignment: Alignment.center,
                decoration: const BoxDecoration(color: Color(0xFFF1F5F9), shape: BoxShape.circle),
                child: const Icon(Icons.person_outline_rounded, size: 20, color: Color(0xFF94A3B8)),
              ),
              const SizedBox(width: 9),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '환자 성명  홍○○',
                      style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: Color(0xFF0F172A)),
                    ),
                    SizedBox(height: 2),
                    Text(
                      '생년월일  1990-○○-○○',
                      style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Color(0xFF475569)),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                decoration: BoxDecoration(
                  color: const Color(0xFFEFF6FF),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: const Text(
                  '처방전',
                  style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: Color(0xFF1E3A8A)),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          const Divider(height: 1),
          const SizedBox(height: 10),
          const _MockLine(factor: 0.82),
          const SizedBox(height: 7),
          const _MockLine(factor: 0.64),
          const SizedBox(height: 7),
          const _MockLine(factor: 0.74),
        ],
      ),
    );
  }
}

class _MockLine extends StatelessWidget {
  final double factor;

  const _MockLine({required this.factor});

  @override
  Widget build(BuildContext context) {
    return FractionallySizedBox(
      widthFactor: factor,
      child: Container(
        height: 8,
        decoration: BoxDecoration(
          color: const Color(0xFFE2E8F0),
          borderRadius: BorderRadius.circular(4),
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
