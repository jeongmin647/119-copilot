// 119 약물스캔 — v2.30.2 실전 오독 안전장치 공용 위젯
// · AmbiguousOverbroadWarning: 각인이 불확실하고 일치 후보가 너무 많을 때(대량 일치 과신 차단)
//   1순위 확정 카드를 기본으로 크게 띄우지 않고 황색 경고 박스를 보여 준다.
// · LowConfidenceCandidatesReveal: 기존 후보 목록을 기본 접힘('참고 후보 보기 (신뢰 낮음)')으로 숨긴다.
// · MarkDetectedFlipBanner: 마크/로고만 읽혔고 반대면 각인이 비어 있을 때
//   '마크 감지됨 · 뒤집어서 반대면(뒷면)을 찍어 주세요' 안내 배지(+ 선택 액션 버튼).
// · SimilarImprintAlternativesSection: 소량 매칭 시 혼동 글자 보조 후보(예: AC → AG · 디스텍정 등 2건)를
//   '혹시 이 각인인가요? (유사 글자 보정)' 접이식 카드로 보여 주고, 탭하면 후보 목록·상세 시트로 연결한다.
// · 앱 공통 규칙: 이모지 없이 벡터 아이콘만 사용.

import 'package:flutter/material.dart';

import '../core/ai_db_match.dart';
import '../core/app_theme.dart';
import '../core/pill_engine.dart';
import '../screens/pill_detail_sheet.dart';
import 'common.dart';

/// v2.30.2 — 대량 일치 과신 차단 경고 박스 (황색/주황)
/// 문구: "각인이 불확실하고 일치 후보가 너무 많아요 (N건) · 오인식 위험이 커서 1순위를 자동으로 확정하지 않습니다. ..."
class AmbiguousOverbroadWarning extends StatelessWidget {
  final int totalCount;

  const AmbiguousOverbroadWarning({super.key, required this.totalCount});

  /// 화면 표시용 경고 문구 (테스트·검수 문서에서도 같은 문구를 쓴다)
  static String messageFor(int totalCount) =>
      '각인이 불확실하고 일치 후보가 너무 많아요 ($totalCount건) · 오인식 위험이 커서 1순위를 자동으로 확정하지 않습니다. '
      '알약 뒷면 각인 확인 또는 직접 검색해 주세요.';

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(11, 10, 11, 10),
      decoration: BoxDecoration(
        color: p.amberSoft,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: p.amberFg.withValues(alpha: 0.45), width: 1.2),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(Icons.warning_amber_rounded, size: 18, color: p.amberFg),
          ),
          const SizedBox(width: 7),
          Expanded(
            child: Text(
              messageFor(totalCount),
              style: TextStyle(fontSize: 12.2, fontWeight: FontWeight.w800, color: p.amberFg, height: 1.42),
            ),
          ),
        ],
      ),
    );
  }
}

/// v2.30.2 — 제형 불일치(정제 ↔ 캡슐) · 약한 내부 부분 각인 매칭 경고 박스
/// · 예: AI=정제(AC A625) vs DB=경질캡슐(가이콜캡슐 KAI COL)
class ImprintMismatchWarning extends StatelessWidget {
  final bool formConflict;
  final bool weakImprintMismatch;

  const ImprintMismatchWarning({super.key, this.formConflict = false, this.weakImprintMismatch = false});

  /// 화면 표시용 경고 문구 (테스트·검수 문서에서도 같은 문구를 쓴다)
  static String messageFor({bool formConflict = false, bool weakImprintMismatch = false}) {
    final bits = <String>[];
    if (formConflict) bits.add('제형 불일치 · 외형 제외됨 (AI 제형과 후보 제형이 정반대)');
    if (weakImprintMismatch) bits.add('각인이 다른 단어 중간에 걸친 약한 부분 일치');
    final detail = bits.isEmpty ? '외형 조건과 다른 후보' : bits.join(' · ');
    return '각인·제형 불일치 가능 — $detail · 오인식 위험이 있어 1순위를 자동으로 확정하지 않습니다. '
        '실물 각인·제형을 직접 확인해 주세요.';
  }

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(11, 10, 11, 10),
      decoration: BoxDecoration(
        color: p.amberSoft,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: p.amberFg.withValues(alpha: 0.45), width: 1.2),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(Icons.report_problem_outlined, size: 18, color: p.amberFg),
          ),
          const SizedBox(width: 7),
          Expanded(
            child: Text(
              messageFor(formConflict: formConflict, weakImprintMismatch: weakImprintMismatch),
              style: TextStyle(fontSize: 12.2, fontWeight: FontWeight.w800, color: p.amberFg, height: 1.42),
            ),
          ),
        ],
      ),
    );
  }
}

/// v2.30.2 — 마크 감지 시 '뒤집어서 반대면 촬영' 안내 배지
/// · [onAction]이 있으면 배지 아래에 가벼운 액션 버튼(예: '뒷면 사진 추가')을 붙인다.
class MarkDetectedFlipBanner extends StatelessWidget {
  final VoidCallback? onAction;
  final String? actionLabel;

  const MarkDetectedFlipBanner({super.key, this.onAction, this.actionLabel});

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    final label = (actionLabel ?? '').trim();
    return Container(
      padding: const EdgeInsets.fromLTRB(11, 10, 11, 10),
      decoration: BoxDecoration(
        color: p.amberSoft,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: p.amberFg.withValues(alpha: 0.45), width: 1.2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 1),
                child: Icon(Icons.flip_camera_android_rounded, size: 18, color: p.amberFg),
              ),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  markFlipGuideText,
                  style: TextStyle(fontSize: 12.2, fontWeight: FontWeight.w800, color: p.amberFg, height: 1.42),
                ),
              ),
            ],
          ),
          if (onAction != null && label.isNotEmpty) ...[
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: onAction,
                icon: const Icon(Icons.add_a_photo_outlined, size: 15),
                label: Text(label),
                style: TextButton.styleFrom(
                  foregroundColor: p.amberFg,
                  backgroundColor: p.surface,
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  minimumSize: const Size(0, 32),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// v2.30.2 — 신뢰 낮은 참고 후보 접기/펼치기
/// · 기본은 접힘. 버튼 키: `<keyPrefix>-toggle`
class LowConfidenceCandidatesReveal extends StatefulWidget {
  /// 버튼 키 접두어 (예: 'search-lowconf' → 'search-lowconf-toggle')
  final String keyPrefix;

  /// 버튼 옆 보조 설명 (예: 'DB 일치 822건')
  final String? summary;

  /// 버튼 문구
  final String label;

  /// 펼쳤을 때 보여 줄 내용
  final WidgetBuilder builder;

  const LowConfidenceCandidatesReveal({
    super.key,
    required this.keyPrefix,
    this.summary,
    this.label = '참고 후보 보기 (신뢰 낮음)',
    required this.builder,
  });

  @override
  State<LowConfidenceCandidatesReveal> createState() => _LowConfidenceCandidatesRevealState();
}

class _LowConfidenceCandidatesRevealState extends State<LowConfidenceCandidatesReveal> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    final summary = (widget.summary ?? '').trim();
    final text = summary.isEmpty ? widget.label : '${widget.label} · $summary';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Material(
          color: p.track,
          borderRadius: BorderRadius.circular(12),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: Key('${widget.keyPrefix}-toggle'),
            onTap: () => setState(() => _expanded = !_expanded),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Row(
                children: [
                  Icon(
                    _expanded ? Icons.expand_less_rounded : Icons.expand_more_rounded,
                    size: 18,
                    color: p.ink2,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      text,
                      style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: p.ink2, height: 1.35),
                    ),
                  ),
                  Icon(Icons.lock_open_rounded, size: 14, color: p.ink3),
                ],
              ),
            ),
          ),
        ),
        if (_expanded) Padding(padding: const EdgeInsets.only(top: 8), child: widget.builder(context)),
      ],
    );
  }
}

/// v2.30.2 — 혼동 글자 보조 후보 접이식 카드 섹션
/// · 제목: '혹시 이 각인인가요? (유사 글자 보정)'
/// · 각 그룹은 칩 형태(예: 'AC → AG · 디스텍정 등 2건')로 보여 주고, 탭하면 상위 3개 품목과 상세 시트 연결을 펼친다.
class SimilarImprintAlternativesSection extends StatefulWidget {
  /// 보조 후보 목록 (최대 3그룹 · 그룹당 최대 3품목)
  final List<ImprintAutoCorrection> alternatives;

  /// 키 접두어 (예: 'search-similar-alt' → 컨테이너 `<prefix>-box`, 칩 `<prefix>-chip-<i>`)
  final String keyPrefix;

  /// 탭 시 해당 각인을 입력칸에 적용해 다시 검색 (낱알 1정 탭 전용 · 다중 스캔에서는 null)
  final ValueChanged<ImprintAutoCorrection>? onApply;

  const SimilarImprintAlternativesSection({
    super.key,
    required this.alternatives,
    required this.keyPrefix,
    this.onApply,
  });

  @override
  State<SimilarImprintAlternativesSection> createState() => _SimilarImprintAlternativesSectionState();
}

class _SimilarImprintAlternativesSectionState extends State<SimilarImprintAlternativesSection> {
  int? _openIndex;

  /// 칩 표시용 요약 (예: 'AC → AG · 디스텍정 등 2건')
  static String summaryOf(ImprintAutoCorrection alt) {
    final first = alt.result.items.isEmpty ? null : alt.result.items.first;
    if (first == null) return alt.label;
    final count = alt.result.totalCount;
    final shortName = shortAltItemName(first.itemName);
    return count > 1 ? '${alt.label} · $shortName 등 $count건' : '${alt.label} · $shortName $count건';
  }

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    final alts = widget.alternatives;
    if (alts.isEmpty) return const SizedBox.shrink();
    return Container(
      key: Key('${widget.keyPrefix}-box'),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
      decoration: BoxDecoration(
        color: p.navySoft,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.auto_fix_high_outlined, size: 16, color: p.navy),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '혹시 이 각인인가요? (유사 글자 보정)',
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: p.navy, height: 1.3),
                ),
              ),
            ],
          ),
          const SizedBox(height: 3),
          Text(
            'AI가 읽은 각인과 1글자만 다른 각인의 후보입니다. 1순위 결과가 아닌 참고용이니 실제 각인을 확인하세요.',
            style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: p.navy, height: 1.35),
          ),
          const SizedBox(height: 8),
          for (var i = 0; i < alts.length; i++) ...[
            if (i > 0) const SizedBox(height: 6),
            _buildGroup(context, p, i, alts[i]),
          ],
        ],
      ),
    );
  }

  Widget _buildGroup(BuildContext context, AppPalette p, int i, ImprintAutoCorrection alt) {
    final open = _openIndex == i;
    final items = alt.result.items;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Material(
          color: p.surface,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: Key('${widget.keyPrefix}-chip-$i'),
            onTap: () => setState(() => _openIndex = open ? null : i),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              child: Row(
                children: [
                  Icon(Icons.search_rounded, size: 15, color: p.navy),
                  const SizedBox(width: 5),
                  Expanded(
                    child: Text(
                      summaryOf(alt),
                      style: TextStyle(fontSize: 12.3, fontWeight: FontWeight.w800, color: p.navy, height: 1.35),
                    ),
                  ),
                  Icon(open ? Icons.expand_less_rounded : Icons.expand_more_rounded, size: 18, color: p.navy),
                ],
              ),
            ),
          ),
        ),
        if (open) ...[
          const SizedBox(height: 6),
          for (var j = 0; j < items.length; j++) ...[
            if (j > 0) const SizedBox(height: 6),
            _SimilarAltItemTile(
              key: Key('${widget.keyPrefix}-$i-item-$j'),
              item: items[j],
            ),
          ],
          if (widget.onApply != null) ...[
            const SizedBox(height: 4),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                key: Key('${widget.keyPrefix}-apply-$i'),
                onPressed: () => widget.onApply!(alt),
                icon: const Icon(Icons.search_rounded, size: 15),
                label: Text(
                  '이 각인(${alt.toFront.isNotEmpty ? alt.toFront : alt.toBack})으로 검색',
                ),
                style: TextButton.styleFrom(
                  foregroundColor: p.navy,
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  minimumSize: const Size(0, 30),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800),
                ),
              ),
            ),
          ],
        ],
      ],
    );
  }
}

/// v2.30.2 — 보조 후보 칩용 짧은 약품명 (괄호·대괄호 성분명은 잘라 낸다 · 예: '디스텍정[...]' → '디스텍정')
String shortAltItemName(String name) {
  final s = name.trim();
  var cut = s.length;
  for (final ch in const ['[', '(', '（']) {
    final i = s.indexOf(ch);
    if (i > 0 && i < cut) cut = i;
  }
  return s.substring(0, cut).trim();
}

class _SimilarAltItemTile extends StatelessWidget {
  final PillItem item;

  const _SimilarAltItemTile({super.key, required this.item});

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    final rules = matchRedflagsForItems([item], limit: 1);
    final colorText = item.colorClass2.isEmpty ? item.colorClass1 : '${item.colorClass1}+${item.colorClass2}';
    final meta = <String>[
      '앞 ${item.printFront.isEmpty ? '—' : item.printFront}',
      '뒤 ${item.printBack.isEmpty ? '—' : item.printBack}',
      if (item.drugShape.isNotEmpty) item.drugShape,
      if (colorText.isNotEmpty) colorText,
      if (item.formCodeName.isNotEmpty) item.formCodeName,
    ].join(' · ');
    return Material(
      color: p.surface,
      borderRadius: BorderRadius.circular(10),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => showPillDetailSheet(context, item, rules: rules),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 8, 8, 8),
          child: Row(
            children: [
              Icon(Icons.medication_outlined, size: 16, color: p.navy),
              const SizedBox(width: 6),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            item.itemName,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: p.ink, height: 1.3),
                          ),
                        ),
                        if (rules.isNotEmpty) RiskBadge(rule: rules.first),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      meta,
                      style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: p.ink3, height: 1.35),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 4),
              Icon(Icons.chevron_right_rounded, size: 18, color: p.ink3),
            ],
          ),
        ),
      ),
    );
  }
}
