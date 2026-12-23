// 119 약물스캔 — 검색 결과 카드 & 약물 상세 바텀시트 (복사 버튼 포함)
// · 결과 카드: 약 이미지 썸네일 + 각인·외형 칩 + (해당 약만의) 고위험 배지
// · 상세 시트: 선택한 약 1정의 전체 고위험 경고 배너 + 식별 정보 + 정보 복사
// · v2.14: 결과 카드 썸네일 · 상세 시트 낱알 사진을 탭하면 InteractiveViewer(핀치 줌) 확대 뷰어로 크게 본다.
// · v2.14: 상세 시트를 열 때마다 RecentPillsStore(최근 본 약 · 최대 6건)에 기록한다.
// · v8: 고위험(danger) 약 상세 시트 진동은 vibration 패키지로 —
//   Vibration.hasVibrator() 확인 후 Vibration.vibrate(pattern: [0, 180, 90, 220]) 호출.
// · v2.10(2단계): danger가 없고 warning(주의)만 있는 약은 Vibration.vibrate(duration: 140)로
//   짧게 1회 진동한다. info(참고)만 있거나 경고 규칙이 없으면 진동을 호출하지 않는다.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:vibration/vibration.dart';

import '../core/ai_db_match.dart';
import '../core/app_theme.dart';
import '../core/confirmed_pill_store.dart';
import '../core/guidelines_data.dart';
import '../core/pill_engine.dart';
import '../core/recent_pills_store.dart';
import '../core/security_utils.dart';
import '../widgets/bookmark_button.dart';
import '../widgets/common.dart';
import '../widgets/image_zoom_viewer.dart';

/// 검색 결과 목록 카드 (v2.24: grid=true면 2열 그리드용 컴팩트 카드 — 사진 + 이름 + 짧은 칩 2~3개)
class PillResultCard extends StatelessWidget {
  final PillItem item;
  final bool showMatchedNote;

  /// 이 약 1정이 실제로 해당하는 고위험 규칙 (없으면 null → 배지 미표시)
  final RedflagRule? riskRule;
  final VoidCallback? onTap;

  /// 별(북마크) 버튼 접근성 라벨 접두어
  final String? semanticsPrefix;

  /// v2.24 — 2열 그리드용 컴팩트 카드
  final bool grid;

  /// v2.24 — 처방전 4중 대조 경로 칩 (예: '이름 일치' · '성분 일치' · v2.26 '유사 이름 · 확인 필요')
  final List<String> pathLabels;

  /// v2.26 — 용량 비교 배지 ('용량 일치' · '용량 불일치' · 비교 안 함이면 null)
  final String? doseLabel;

  const PillResultCard({
    super.key,
    required this.item,
    this.showMatchedNote = false,
    this.riskRule,
    this.onTap,
    this.semanticsPrefix,
    this.grid = false,
    this.pathLabels = const [],
    this.doseLabel,
  });

  @override
  Widget build(BuildContext context) {
    if (grid) return _buildGrid(context);
    final p = AppPalette.of(context);
    final colorText = item.colorClass2.isEmpty
        ? item.colorClass1
        : '${item.colorClass1}+${item.colorClass2}';
    return HairlineCard(
      onTap: onTap,
      padding: const EdgeInsets.fromLTRB(12, 12, 14, 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          PillThumb(
            imageUrl: item.itemImage,
            size: 62,
            onTap: item.itemImage.trim().isEmpty
                ? null
                : () => showPillImageZoomDialog(
                      context,
                      title: item.itemName,
                      imageUrl: item.itemImage,
                      subtitle: '식약처 낱알 사진',
                    ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Text(
                        item.itemName,
                        style: TextStyle(
                          fontSize: 15.5,
                          fontWeight: FontWeight.w800,
                          color: p.ink,
                          height: 1.35,
                        ),
                      ),
                    ),
                    if (riskRule != null) RiskBadge(rule: riskRule!),
                    const SizedBox(width: 6),
                    BookmarkButton(
                      item: item,
                      semanticsPrefix: semanticsPrefix ?? '카드 북마크',
                    ),
                  ],
                ),
                if (item.className.isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Text(
                    item.className,
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: p.ink3),
                  ),
                ],
                const SizedBox(height: 10),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    MetaChip(label: '앞', value: item.printFront.isEmpty ? '—' : item.printFront),
                    MetaChip(label: '뒤', value: item.printBack.isEmpty ? '—' : item.printBack),
                    if (item.drugShape.isNotEmpty) MetaChip(label: '모양', value: item.drugShape),
                    if (item.colorClass1.isNotEmpty) MetaChip(label: '색', value: colorText),
                    if (item.formCodeName.isNotEmpty) MetaChip(label: '제형', value: item.formCodeName),
                  ],
                ),
                if (showMatchedNote && item.matchedNote.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(top: 1),
                        child: Icon(Icons.check_circle_rounded, size: 14, color: p.navy),
                      ),
                      const SizedBox(width: 5),
                      Expanded(
                        child: Text(
                          item.matchedNote,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: p.navy,
                            height: 1.4,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 8),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    Text(
                      '자세히 보기',
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: p.ink3),
                    ),
                    const SizedBox(width: 1),
                    Icon(Icons.chevron_right_rounded, size: 17, color: p.ink3),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// v2.24 — 2열 그리드 카드: (사진/아이콘 + 이름 + 짧은 칩 2~3개). 반복 라벨·부연설명은 상세 화면으로.
  Widget _buildGrid(BuildContext context) {
    final p = AppPalette.of(context);
    final imprint = [item.printFront.trim(), item.printBack.trim()]
        .where((s) => s.isNotEmpty)
        .join(' / ');
    final colorText = item.colorClass2.isEmpty
        ? item.colorClass1.trim()
        : '${item.colorClass1.trim()}+${item.colorClass2.trim()}';
    final formText = item.formCodeName.trim().replaceAll('캡슐', '');
    final chips = <String>[
      if (imprint.isNotEmpty) imprint,
      if (colorText.isNotEmpty) colorText,
      if (formText.isNotEmpty) formText,
    ].take(3).toList();
    return HairlineCard(
      onTap: onTap,
      padding: const EdgeInsets.fromLTRB(9, 9, 9, 7),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              PillThumb(
                imageUrl: item.itemImage,
                size: 54,
                onTap: item.itemImage.trim().isEmpty
                    ? null
                    : () => showPillImageZoomDialog(
                          context,
                          title: item.itemName,
                          imageUrl: item.itemImage,
                          subtitle: '식약처 낱알 사진',
                        ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.itemName,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w800,
                        color: p.ink,
                        height: 1.25,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          if (pathLabels.isNotEmpty || doseLabel != null) ...[
            Wrap(
              spacing: 4,
              runSpacing: 4,
              children: [
                for (final path in pathLabels)
                  _RxLabelChip(
                    label: path,
                    // v2.26 — 유사 이름 보정 결과는 주황/경고 배지로 확실히 구분한다
                    warning: path == rxPathSimilarName || path.contains('확인 필요'),
                  ),
                if (doseLabel != null)
                  _RxLabelChip(
                    label: doseLabel!,
                    warning: doseLabel == rxDoseMismatch,
                    positive: doseLabel == rxDoseMatch,
                  ),
              ],
            ),
            const SizedBox(height: 4),
          ],
          Wrap(
            spacing: 4,
            runSpacing: 4,
            children: [
              for (final c in chips)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                  decoration: BoxDecoration(
                    color: p.track,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    c,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: p.ink2),
                  ),
                ),
            ],
          ),
          const Spacer(),
          Row(
            children: [
              if (riskRule != null)
                Flexible(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: RiskBadge(rule: riskRule!),
                  ),
                ),
              const Spacer(),
              BookmarkButton(
                item: item,
                size: 26,
                semanticsPrefix: semanticsPrefix ?? '카드 북마크',
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// v2.26 — 처방전 대조 결과 배지 칩 (경로 · 용량). 경고(유사 이름·용량 불일치)는 주황, 용량 일치는 초록.
class _RxLabelChip extends StatelessWidget {
  final String label;
  final bool warning;
  final bool positive;

  const _RxLabelChip({required this.label, this.warning = false, this.positive = false});

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    final bg = warning ? p.amberSoft : (positive ? p.greenSoft : p.navySoft);
    final fg = warning ? p.amberFg : (positive ? p.greenFg : p.navy);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(6)),
      child: Text(
        label,
        maxLines: 1,
        style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: fg),
      ),
    );
  }
}

/// v2.24 — 후보 2열 그리드 (검색 결과 · AI 후보 공용)
class PillResultGrid extends StatelessWidget {
  final List<PillItem> items;

  /// 카드 키 접두어 (예: 'imprint-result' → 'imprint-result-0', 'imprint-result-1' …)
  final String keyPrefix;
  final int startIndex;
  final String? semanticsPrefix;

  /// v2.27 — 카드별 대조 경로 칩 (예: 유사 이름 검색 결과에 '유사 이름 · 확인 필요' 주황 배지)
  final List<String> pathLabels;

  const PillResultGrid({
    super.key,
    required this.items,
    required this.keyPrefix,
    this.startIndex = 0,
    this.semanticsPrefix,
    this.pathLabels = const [],
  });

  @override
  Widget build(BuildContext context) {
    return GridView.builder(
      key: Key('$keyPrefix-grid'),
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      padding: EdgeInsets.zero,
      itemCount: items.length,
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        crossAxisSpacing: 10,
        mainAxisSpacing: 10,
        mainAxisExtent: 172,
      ),
      itemBuilder: (context, i) {
        final item = items[i];
        final rules = matchRedflagsForItems([item], limit: 1);
        return PillResultCard(
          key: Key('$keyPrefix-${startIndex + i}'),
          item: item,
          grid: true,
          riskRule: rules.isEmpty ? null : rules.first,
          semanticsPrefix: semanticsPrefix,
          pathLabels: pathLabels,
          onTap: () => showPillDetailSheet(context, item, rules: rules),
        );
      },
    );
  }
}

Future<void> showPillDetailSheet(
  BuildContext context,
  PillItem item, {
  List<RedflagRule>? rules,
}) {
  // v2.14 — 상세 시트를 열 때마다 최근 본 약에 기록한다 (최대 6건 · 로컬 JSON 파일).
  RecentPillsScope.maybeOf(context)?.add(item);
  final matched = rules ?? matchRedflagsForItems([item], limit: 1);
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (_) => PillDetailSheet(item: item, rules: matched),
  );
}

class PillDetailSheet extends StatefulWidget {
  final PillItem item;
  final List<RedflagRule> rules;

  const PillDetailSheet({super.key, required this.item, required this.rules});

  @override
  State<PillDetailSheet> createState() => _PillDetailSheetState();
}

class _PillDetailSheetState extends State<PillDetailSheet> {
  bool _copied = false;

  @override
  void initState() {
    super.initState();
    // 고위험(danger) 또는 주의(warning) 경고가 있는 약은 상세 시트를 여는 순간 진동으로 알린다.
    // info(참고)만 있거나 경고 규칙이 없으면 진동을 호출하지 않는다.
    if (widget.rules.any((r) => r.severity == 'danger' || r.severity == 'warning')) {
      _runRiskHaptic();
    }
  }

  /// 위험도별 실제 모터 진동 (v8 danger → v2.10 warning 추가) — vibration 패키지.
  /// HapticFeedback은 실기기에서 무음/터치진동 OFF 등이면 아예 울리지 않으므로
  /// 기기의 진동 모터를 직접 제어하는 Vibration 채널을 사용한다.
  /// · danger 규칙이 있으면: hasVibrator() 확인 후
  ///   Vibration.vibrate(pattern: [0, 180, 90, 220]) — 180ms 진동 → 90ms 쉼 → 220ms 진동 (2회)
  /// · danger는 없고 warning 규칙만 있으면: Vibration.vibrate(duration: 140) — 140ms 짧은 진동 (1회)
  /// · info만 있거나 규칙이 없으면 호출하지 않는다.
  /// · 테스트·에뮬레이터 등 플랫폼 채널이 없는 환경에서도 예외로 실패하지 않게 감싼다.
  Future<void> _runRiskHaptic() async {
    try {
      final hasDanger = widget.rules.any((r) => r.severity == 'danger');
      final hasWarning = widget.rules.any((r) => r.severity == 'warning');
      if (!hasDanger && !hasWarning) return;
      final hasVibrator = await Vibration.hasVibrator();
      if (!hasVibrator) return;
      if (hasDanger) {
        await Vibration.vibrate(pattern: [0, 180, 90, 220]);
      } else {
        await Vibration.vibrate(duration: 140);
      }
    } catch (_) {
      // 진동 채널을 쓸 수 없는 환경 — 조용히 무시
    }
  }

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: buildPillCopyText(widget.item, widget.rules)));
    if (!mounted) return;
    setState(() => _copied = true);
    Future<void>.delayed(const Duration(milliseconds: 1600), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    final item = widget.item;
    final maxH = MediaQuery.of(context).size.height * 0.9;
    final colorText = item.colorClass2.isEmpty
        ? (item.colorClass1.isEmpty ? '-' : item.colorClass1)
        : '${item.colorClass1} + 보조 ${item.colorClass2}';
    final confirmedStore = ConfirmedPillsScope.maybeOf(context);
    final confirmed = confirmedStore?.isConfirmed(item) ?? false;
    return Align(
      alignment: Alignment.bottomCenter,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxH),
        child: Container(
          decoration: BoxDecoration(
            color: p.sheet,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          ),
          child: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox(height: 10),
                Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: p.lineStrong,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 12, 8, 4),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text(
                            item.itemName,
                            style: TextStyle(
                              fontSize: 17.5,
                              fontWeight: FontWeight.w800,
                              color: p.ink,
                              height: 1.35,
                            ),
                          ),
                        ),
                      ),
                      BookmarkButton(
                        key: const Key('detail-bookmark-button'),
                        item: item,
                        size: 34,
                        semanticsPrefix: '상세 북마크',
                      ),
                      IconButton(
                        onPressed: () => Navigator.of(context).pop(),
                        icon: Icon(Icons.close_rounded, color: p.ink2),
                        tooltip: '닫기',
                      ),
                    ],
                  ),
                ),
                Flexible(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (widget.rules.isNotEmpty) ...[
                          const SectionLabel('현장 필독 경고', icon: Icons.warning_amber_rounded),
                          const SizedBox(height: 8),
                          for (final r in widget.rules) ...[
                            RiskBanner(rule: r),
                            const SizedBox(height: 10),
                          ],
                        ],
                        if (item.itemImage.isNotEmpty) ...[
                          HairlineCard(
                            padding: const EdgeInsets.all(10),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                GestureDetector(
                                  key: const Key('detail-image-zoom'),
                                  behavior: HitTestBehavior.opaque,
                                  onTap: () => showPillImageZoomDialog(
                                    context,
                                    title: item.itemName,
                                    imageUrl: item.itemImage,
                                    subtitle: '식약처 낱알 사진 · 탭해서 확대',
                                  ),
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(12),
                                    // 보안성검토: 식약처 공식 도메인(HTTPS) 이미지만 불러온다.
                                    child: !isAllowedPillImageUrl(item.itemImage)
                                        ? SizedBox(
                                            height: 54,
                                            child: Center(
                                              child: Text(
                                                '식약처 낱알 사진은 인터넷 연결 시 표시됩니다',
                                                style: TextStyle(fontSize: 12, color: p.ink3),
                                              ),
                                            ),
                                          )
                                        : Image.network(
                                            item.itemImage,
                                            height: 150,
                                      fit: BoxFit.contain,
                                      errorBuilder: (context, error, stackTrace) => SizedBox(
                                        height: 54,
                                        child: Center(
                                          child: Text(
                                            '식약처 낱알 사진은 인터넷 연결 시 표시됩니다',
                                            style: TextStyle(fontSize: 12, color: p.ink3),
                                          ),
                                        ),
                                      ),
                                            loadingBuilder: (context, child, progress) {
                                              if (progress == null) return child;
                                              return SizedBox(
                                                height: 150,
                                                child: Center(
                                                  child: CircularProgressIndicator(strokeWidth: 2.5, color: p.primary),
                                                ),
                                              );
                                            },
                                          ),
                                  ),
                                ),
                                const SizedBox(height: 6),
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Icon(Icons.zoom_in_rounded, size: 14, color: p.ink3),
                                    const SizedBox(width: 4),
                                    Text(
                                      '사진을 탭하면 크게 볼 수 있습니다',
                                      style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: p.ink3),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 12),
                        ],
                        const SectionLabel('식별 정보'),
                        const SizedBox(height: 8),
                        HairlineCard(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
                          child: Column(
                            children: [
                              _InfoRow(label: '앞면 각인', value: item.printFront.isEmpty ? '없음/확인 불가' : item.printFront, emphasize: true),
                              const Divider(height: 1),
                              _InfoRow(label: '뒷면 각인', value: item.printBack.isEmpty ? '없음/확인 불가' : item.printBack, emphasize: true),
                              const Divider(height: 1),
                              _InfoRow(label: '모양', value: item.drugShape.isEmpty ? '-' : item.drugShape),
                              const Divider(height: 1),
                              _InfoRow(label: '색상', value: colorText),
                              const Divider(height: 1),
                              _InfoRow(label: '제형', value: item.formCodeName.isEmpty ? '-' : item.formCodeName),
                              const Divider(height: 1),
                              _InfoRow(
                                label: '분할선',
                                value: '앞 ${item.lineFront.isEmpty ? '없음' : item.lineFront} · 뒤 ${item.lineBack.isEmpty ? '없음' : item.lineBack}',
                              ),
                              const Divider(height: 1),
                              _InfoRow(label: '분류', value: item.className.isEmpty ? '-' : item.className),
                              const Divider(height: 1),
                              _InfoRow(label: '외형 설명', value: item.chart.isEmpty ? '-' : item.chart),
                            ],
                          ),
                        ),
                        const SizedBox(height: 12),
                        const DisclaimerBox(),
                      ],
                    ),
                  ),
                ),
                Container(
                  padding: const EdgeInsets.fromLTRB(20, 10, 20, 12),
                  decoration: BoxDecoration(
                    color: p.sheet,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (confirmedStore != null) ...[
                        FilledButton.icon(
                          key: const Key('detail-confirm-button'),
                          // v2.29 — 토글: 미확인 → 확인 완료 / 확인 완료 → 다시 누르면 확인 해제
                          onPressed: () {
                            if (confirmed) {
                              confirmedStore.unconfirm(item);
                            } else {
                              confirmedStore.confirm(item, source: 'detail');
                            }
                          },
                          style: FilledButton.styleFrom(
                            minimumSize: const Size.fromHeight(46),
                            backgroundColor: confirmed ? p.greenSoft : p.primary,
                            foregroundColor: confirmed ? p.greenFg : Colors.white,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                          ),
                          icon: Icon(confirmed ? Icons.verified_rounded : Icons.check_rounded, size: 18),
                          label: Text(confirmed ? '확인 완료' : '이 약이 맞아요'),
                        ),
                        if (confirmed)
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Text(
                              '다시 누르면 확인을 해제합니다',
                              key: const Key('detail-confirm-toggle-hint'),
                              textAlign: TextAlign.center,
                              style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: p.greenFg),
                            ),
                          ),
                        const SizedBox(height: 8),
                      ],
                      Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed: () => Navigator.of(context).pop(),
                          child: const Text('닫기'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: _copy,
                          style: _copied
                              ? FilledButton.styleFrom(
                                  backgroundColor: p.green,
                                  foregroundColor: Colors.white,
                                  minimumSize: const Size.fromHeight(52),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                                )
                              : null,
                          icon: Icon(_copied ? Icons.check_rounded : Icons.copy_rounded, size: 18),
                          label: Text(_copied ? '복사됨' : '약품 정보 복사'),
                        ),
                      ),
                    ],
                  ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  final String label;
  final String value;
  final bool emphasize;

  const _InfoRow({required this.label, required this.value, this.emphasize = false});

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 11),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 74,
            child: Text(
              label,
              style: TextStyle(fontSize: 12.5, color: p.ink3, fontWeight: FontWeight.w600),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: TextStyle(
                fontSize: emphasize ? 15 : 13.5,
                color: p.ink,
                fontWeight: emphasize ? FontWeight.w800 : FontWeight.w600,
                height: 1.4,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
