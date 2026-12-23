// 119 약물스캔 — 부록(표준지침) 탭 (v2.28: '사용법 · 안내' 맨 아래 업데이트 이력(v1.0 ~ v2.28) 카드)
//  · 5대 고위험 약물군 주의·경고 + 증상별 현장처치
//  · 키워드 검색 + 접이식 카드 열람 (2023년 개정 현장표준지침)
//  · '사용법 · 안내': 현장 빠른 사용법 · 식별 불가 약물/약학정보원 안내 · 개인정보/오프라인 DB/면책 고지 · 업데이트 이력

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/app_theme.dart';
import '../core/guidelines_data.dart';
import '../widgets/common.dart';

class GuidelineTab extends StatefulWidget {
  const GuidelineTab({super.key});

  @override
  State<GuidelineTab> createState() => _GuidelineTabState();
}

class _GuidelineTabState extends State<GuidelineTab> with AutomaticKeepAliveClientMixin<GuidelineTab> {
  @override
  bool get wantKeepAlive => true;

  final TextEditingController _searchCtrl = TextEditingController();
  String _query = '';
  int _segment = 0; // 0 전체 · 1 5대 고위험 · 2 증상별 처치 · 3 사용법 · 안내
  final Set<String> _expanded = <String>{};

  static const String healthKrUrl = 'https://www.health.kr/searchIdentity/search.asp';

  Widget _buildGuideSection(AppPalette p) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionLabel('현장 빠른 사용법', icon: Icons.bolt_rounded),
        const SizedBox(height: 8),
        HairlineCard(
          key: const Key('guide-quick-start'),
          padding: const EdgeInsets.fromLTRB(14, 6, 14, 6),
          child: Column(
            children: const [
              _GuideItem(
                icon: Icons.center_focus_strong_outlined,
                title: '각인·모양 검색 & 2단계 AI 사진 스캔',
                desc: '각인을 아는 약은 각인·외형 검색, 사진은 AI 사진 스캔을 쓰세요. 빛 반사와 흐림을 피하고, 뒷면에 각인이 없으면 ‘없음’이라고 입력하세요.',
              ),
              Divider(height: 1),
              _GuideItem(
                icon: Icons.auto_fix_high_outlined,
                title: '유사문자 1탭 보정',
                desc: '0↔O · 1↔I↔L · 8↔B · 5↔S · 2↔Z · H↔N↔M · E↔F · C↔G · U↔V · P↔R — 비슷하게 읽힌 각인은 결과 아래 1탭 제안 칩으로 바로 다시 검색합니다. AI 판독이 DB 0건이면 혼동 문자를 1글자씩 자동 보정해 재검색합니다.',
              ),
              Divider(height: 1),
              _GuideItem(
                icon: Icons.vibration_rounded,
                title: '진동 경고 구분',
                desc: '고위험(danger) 2회 강진동 / 주의(warning) 1회 짧은 진동 / 참고(info) 무음.',
              ),
              Divider(height: 1),
              _GuideItem(
                icon: Icons.star_rounded,
                title: '출동 메모 북마크 & 직전 출동 복구',
                desc: '카드의 별 아이콘을 누르면 출동 세션에 저장되고, 앱을 다시 시작하면 직전 출동을 복구하는 배너가 뜹니다.',
              ),
              Divider(height: 1),
              _GuideItem(
                icon: Icons.shield_outlined,
                title: '처방전 상단 개인정보 실시간 가림',
                desc: '처방전 사진을 고르면 상단 가림막과 슬라이더(0~60%)가 바로 나타납니다. 가린 미리보기를 확인한 뒤 [가린 사진으로 AI 스캔]을 눌러야 그 비율만큼 가린 사진만 전송됩니다.',
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        const SectionLabel('식별 불가 약물 & 약학정보원 안내', icon: Icons.medication_liquid_outlined),
        const SizedBox(height: 8),
        HairlineCard(
          key: const Key('guide-unidentifiable'),
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '시럽 · 연고 · 점안액 · 흡입제 · 파스 등 각인이 없는 외용·액상약은 낱알 스캔으로 식별할 수 없습니다.',
                style: TextStyle(fontSize: 12.8, fontWeight: FontWeight.w700, color: p.ink, height: 1.5),
              ),
              const SizedBox(height: 6),
              Text(
                '이런 약은 처방전·약봉투 스캔(AI 약품명 대조)을 쓰거나, 포장에 적힌 제품명·성분명을 약학정보원에서 검색해 확인하세요.',
                style: TextStyle(fontSize: 12.3, fontWeight: FontWeight.w500, color: p.ink2, height: 1.5),
              ),
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(color: p.track, borderRadius: BorderRadius.circular(10)),
                child: SelectableText(
                  healthKrUrl,
                  key: const Key('guide-healthkr-url'),
                  style: TextStyle(fontSize: 11.8, fontWeight: FontWeight.w600, color: p.navy, height: 1.4),
                ),
              ),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  key: const Key('guide-healthkr-open'),
                  onPressed: _openHealthKr,
                  icon: const Icon(Icons.open_in_new_rounded, size: 17),
                  label: const Text('약학정보원 바로가기'),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        const SectionLabel('개인정보 · 오프라인 DB · 면책 고지', icon: Icons.privacy_tip_outlined),
        const SizedBox(height: 8),
        HairlineCard(
          key: const Key('guide-privacy-notice'),
          padding: const EdgeInsets.fromLTRB(14, 6, 14, 6),
          child: const Column(
            children: [
              _GuideItem(
                icon: Icons.lock_outline_rounded,
                title: '개인정보·사진 미저장',
                desc: '환자 이름·주민번호 등 개인정보와 촬영한 사진은 서버나 기기에 저장되지 않습니다. 온디바이스 OCR용 임시 사진은 판독 직후 삭제하고, 앱 시작 시 남은 임시 파일도 자동 정리합니다.',
              ),
              Divider(height: 1),
              _GuideItem(
                icon: Icons.storage_rounded,
                title: '오프라인 내장 DB',
                desc: '식약처 의약품 낱알식별정보 25,551건을 내장해 인터넷 없이 대조합니다.',
              ),
              Divider(height: 1),
              _GuideItem(
                icon: Icons.gavel_rounded,
                title: '현장 참고 보조도구',
                desc: '119 구급 현장의 참고 보조도구입니다. 최종 확인은 의약품 포장·처방전·성분 표기와 현장 판단으로 하세요.',
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        SectionLabel('업데이트 이력 (v1.0 ~ $appVersion)', icon: Icons.history_rounded),
        const SizedBox(height: 8),
        const _ChangelogCard(),
      ],
    );
  }

  /// v2.12 — 약학정보원을 외부 브라우저로 연다 (url_launcher · LaunchMode.externalApplication).
  /// 브라우저를 열지 못하면 주소를 안내하는 스냅바를 띄운다.
  Future<void> _openHealthKr() async {
    var launched = false;
    try {
      launched = await launchUrl(Uri.parse(healthKrUrl), mode: LaunchMode.externalApplication);
    } catch (_) {
      launched = false;
    }
    if (!mounted || launched) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      const SnackBar(
        content: Text('브라우저를 열지 못했습니다. 위 주소를 복사해 브라우저에 붙여넣어 주세요.'),
      ),
    );
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  bool _matchesRule(RedflagRule r) {
    if (_query.isEmpty) return true;
    final hay = '${r.title} ${r.warning} ${r.guideline} ${r.sampleImprint} ${r.keywords.join(' ')}'
        .toLowerCase();
    return _query.split(RegExp(r'\s+')).every(hay.contains);
  }

  bool _matchesTreatment(SymptomTreatment t) {
    if (_query.isEmpty) return true;
    final hay = '${t.title} ${t.criteria} ${t.actions.join(' ')} ${t.guideline} ${t.tags.join(' ')}'
        .toLowerCase();
    return _query.split(RegExp(r'\s+')).every(hay.contains);
  }

  void _toggle(String id) {
    setState(() {
      if (_expanded.contains(id)) {
        _expanded.remove(id);
      } else {
        _expanded.add(id);
      }
    });
  }

  void _clearSearch() {
    _searchCtrl.clear();
    setState(() => _query = '');
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final p = AppPalette.of(context);
    final showRules = _segment == 0 || _segment == 1;
    final showTreatments = _segment == 0 || _segment == 2;
    final showGuide = _segment == 3;
    final rules = showRules ? redflagRules.where(_matchesRule).toList() : const <RedflagRule>[];
    final treatments =
        showTreatments ? symptomTreatments.where(_matchesTreatment).toList() : const <SymptomTreatment>[];
    final noResult = showRules && showTreatments && rules.isEmpty && treatments.isEmpty;

    return ListView(
      padding: EdgeInsets.zero,
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      children: [
        const ScreenHeader(
          icon: Icons.menu_book_outlined,
          title: '부록 · 표준지침',
          subtitle: '2023 개정 현장응급처치 표준지침',
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 10, 20, 28),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!showGuide) ...[
                TextField(
                  key: const Key('guideline-search-field'),
                  controller: _searchCtrl,
                  onChanged: (v) => setState(() => _query = v.trim().toLowerCase()),
                  textInputAction: TextInputAction.search,
                  style: TextStyle(color: p.ink, fontSize: 14.5, fontWeight: FontWeight.w600),
                  decoration: appInputDecoration(
                    p,
                    hintText: '증상 · 약물 · 처치 키워드 검색 (예: 흉통, 저혈당, NTG)',
                    prefixIcon: Icon(Icons.search_rounded, color: p.ink3),
                    suffixIcon: _query.isEmpty
                        ? null
                        : IconButton(
                            tooltip: '지우기',
                            onPressed: _clearSearch,
                            icon: Icon(Icons.close_rounded, color: p.ink3),
                          ),
                  ),
                ),
                const SizedBox(height: 12),
              ],
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    _SegmentChip(
                      key: const Key('guideline-seg-all'),
                      label: '전체',
                      selected: _segment == 0,
                      onTap: () => setState(() => _segment = 0),
                    ),
                    const SizedBox(width: 8),
                    _SegmentChip(
                      key: const Key('guideline-seg-redflag'),
                      label: '5대 고위험',
                      selected: _segment == 1,
                      onTap: () => setState(() => _segment = 1),
                    ),
                    const SizedBox(width: 8),
                    _SegmentChip(
                      key: const Key('guideline-seg-symptom'),
                      label: '증상별 처치',
                      selected: _segment == 2,
                      onTap: () => setState(() => _segment = 2),
                    ),
                    const SizedBox(width: 8),
                    _SegmentChip(
                      key: const Key('guideline-seg-guide'),
                      label: '사용법 · 안내',
                      selected: _segment == 3,
                      onTap: () => setState(() => _segment = 3),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              if (showGuide) _buildGuideSection(p),
              if (noResult) ...[
                EmptyStateCard(
                  icon: Icons.search_off_rounded,
                  title: '‘$_query’에 해당하는 지침 항목이 없습니다',
                  message: '다른 키워드로 검색해 보세요. 예: 흉통, 저혈압, 저혈당, 경련, 중독, NTG',
                ),
              ],
              if (showRules && rules.isNotEmpty) ...[
                SectionLabel('5대 고위험 약물군 · ${rules.length}개', icon: Icons.gpp_bad_outlined),
                const SizedBox(height: 8),
                for (final r in rules) ...[
                  _RuleExpandCard(
                    rule: r,
                    expanded: _expanded.contains(r.id),
                    onToggle: () => _toggle(r.id),
                  ),
                  const SizedBox(height: 10),
                ],
              ],
              if (showRules && showTreatments && rules.isNotEmpty && treatments.isNotEmpty)
                const SizedBox(height: 8),
              if (showTreatments && treatments.isNotEmpty) ...[
                SectionLabel('증상별 현장처치 · ${treatments.length}개', icon: Icons.local_hospital_outlined),
                const SizedBox(height: 8),
                for (var i = 0; i < treatments.length; i++) ...[
                  _TreatmentExpandCard(
                    treatment: treatments[i],
                    expanded: _expanded.contains('tx_$i'),
                    onToggle: () => _toggle('tx_$i'),
                  ),
                  const SizedBox(height: 10),
                ],
              ],
              if (showRules && rules.isEmpty && !noResult) ...[
                const _MiniEmpty(text: '검색어와 일치하는 5대 고위험 항목이 없습니다.'),
                const SizedBox(height: 10),
              ],
              if (showTreatments && treatments.isEmpty && !noResult) ...[
                const _MiniEmpty(text: '검색어와 일치하는 증상별 처치 항목이 없습니다.'),
                const SizedBox(height: 10),
              ],
              const SizedBox(height: 10),
              const DisclaimerBox(),
              const SizedBox(height: 10),
              Text(
                '출처 · 2023년 개정 119구급대원 현장응급처치 표준지침 · 식약처 낱알 DB(25,551건)',
                style: TextStyle(fontSize: 11.5, color: p.ink3, height: 1.45, fontWeight: FontWeight.w500),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _SegmentChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _SegmentChip({super.key, required this.label, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    return ChoiceChip(
      label: Text(label),
      selected: selected,
      showCheckmark: false,
      selectedColor: p.primary,
      backgroundColor: p.track,
      labelStyle: TextStyle(
        fontSize: 13,
        fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
        color: selected ? Colors.white : p.ink2,
      ),
      side: BorderSide.none,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      onSelected: (_) => onTap(),
    );
  }
}

/// v2.11 — '사용법 · 안내' 카드 안 한 줄 항목 (아이콘 + 제목 + 설명)
class _GuideItem extends StatelessWidget {
  final IconData icon;
  final String title;
  final String desc;

  const _GuideItem({required this.icon, required this.title, required this.desc});

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 11),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(icon, size: 18, color: p.navy),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: p.ink, height: 1.35),
                ),
                const SizedBox(height: 3),
                Text(
                  desc,
                  style: TextStyle(fontSize: 12.2, fontWeight: FontWeight.w500, color: p.ink2, height: 1.5),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// v2.29 — 부록 '사용법 · 안내' 맨 아래 업데이트 이력(v1.0 ~ appVersion) 카드 (기본 접힘 · 탭하면 펼침)
class _ChangelogCard extends StatefulWidget {
  const _ChangelogCard();

  @override
  State<_ChangelogCard> createState() => _ChangelogCardState();
}

class _ChangelogCardState extends State<_ChangelogCard> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    return Container(
      key: const Key('guide-changelog'),
      decoration: appCardDecoration(p, radius: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Material(
            color: Colors.transparent,
            borderRadius: BorderRadius.circular(16),
            child: InkWell(
              key: const Key('guide-changelog-toggle'),
              borderRadius: BorderRadius.circular(16),
              onTap: () => setState(() => _expanded = !_expanded),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 13, 12, 13),
                child: Row(
                  children: [
                    Container(
                      width: 34,
                      height: 34,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: p.navySoft,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(Icons.history_rounded, color: p.navy, size: 19),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'v1.0 ~ $appVersion 주요 변경사항',
                            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: p.ink, height: 1.35),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${appChangelog.length}개 버전 · 눌러서 펼치기',
                            style: TextStyle(fontSize: 11.8, fontWeight: FontWeight.w600, color: p.ink3),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 4),
                    Icon(_expanded ? Icons.expand_less_rounded : Icons.expand_more_rounded, color: p.ink3),
                  ],
                ),
              ),
            ),
          ),
          if (_expanded)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
              child: Column(
                key: const Key('guide-changelog-list'),
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Divider(height: 1),
                  const SizedBox(height: 10),
                  for (var i = 0; i < appChangelog.length; i++) ...[
                    if (i > 0) const SizedBox(height: 12),
                    _ChangelogRow(entry: appChangelog[i]),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _ChangelogRow extends StatelessWidget {
  final AppChangelogEntry entry;

  const _ChangelogRow({required this.entry});

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 82,
          child: Container(
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
            decoration: BoxDecoration(
              color: p.navySoft,
              borderRadius: BorderRadius.circular(7),
            ),
            child: Text(
              entry.version,
              key: Key('changelog-version-${entry.version.replaceAll(' ', '')}'),
              style: TextStyle(fontSize: 11.2, fontWeight: FontWeight.w800, color: p.navy, height: 1.25),
            ),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            entry.summary,
            style: TextStyle(fontSize: 12.2, fontWeight: FontWeight.w500, color: p.ink2, height: 1.5),
          ),
        ),
      ],
    );
  }
}

class _MiniEmpty extends StatelessWidget {
  final String text;

  const _MiniEmpty({required this.text});

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: appCardDecoration(p, radius: 16),
      child: Text(text, style: TextStyle(fontSize: 12.5, color: p.ink2)),
    );
  }
}

IconData _severityIcon(String severity) {
  switch (severity) {
    case 'danger':
      return Icons.warning_amber_rounded;
    case 'warning':
      return Icons.error_outline_rounded;
    default:
      return Icons.info_outline_rounded;
  }
}

class _KeywordChips extends StatelessWidget {
  final List<String> keywords;

  const _KeywordChips({required this.keywords});

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: keywords
          .map(
            (k) => Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: p.track,
                borderRadius: BorderRadius.circular(7),
              ),
              child: Text(
                k,
                style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: p.ink2),
              ),
            ),
          )
          .toList(),
    );
  }
}

class _RuleExpandCard extends StatelessWidget {
  final RedflagRule rule;
  final bool expanded;
  final VoidCallback onToggle;

  const _RuleExpandCard({required this.rule, required this.expanded, required this.onToggle});

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    final accent = severityFgColor(rule.severity, p);
    final soft = severitySoftColor(rule.severity, p);
    return Container(
      decoration: appCardDecoration(p, radius: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Material(
            color: Colors.transparent,
            borderRadius: BorderRadius.circular(16),
            child: InkWell(
              borderRadius: BorderRadius.circular(16),
              onTap: onToggle,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 13, 12, 13),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Container(
                      width: 34,
                      height: 34,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: soft,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(_severityIcon(rule.severity), color: accent, size: 19),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        rule.title,
                        style: TextStyle(
                          fontSize: 14.2,
                          fontWeight: FontWeight.w800,
                          color: p.ink,
                          height: 1.35,
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    Icon(
                      expanded ? Icons.expand_less_rounded : Icons.expand_more_rounded,
                      color: p.ink3,
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (expanded)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Divider(height: 1),
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: soft,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      rule.warning,
                      style: TextStyle(
                        fontSize: 13.2,
                        fontWeight: FontWeight.w600,
                        color: p.ink,
                        height: 1.5,
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
                    decoration: BoxDecoration(
                      color: p.track,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(top: 1),
                          child: Icon(Icons.medication_outlined, size: 16, color: p.ink2),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            '예시 · ${rule.sampleImprint}',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: p.ink2,
                              height: 1.45,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    '지침 · ${rule.guideline}',
                    style: TextStyle(
                      fontSize: 11.8,
                      fontWeight: FontWeight.w600,
                      color: p.ink3,
                      height: 1.45,
                    ),
                  ),
                  const SizedBox(height: 10),
                  _KeywordChips(keywords: rule.keywords),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _TreatmentExpandCard extends StatelessWidget {
  final SymptomTreatment treatment;
  final bool expanded;
  final VoidCallback onToggle;

  const _TreatmentExpandCard({
    required this.treatment,
    required this.expanded,
    required this.onToggle,
  });

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    final accent = severityFgColor(treatment.severity, p);
    final soft = severitySoftColor(treatment.severity, p);
    final solid = severityColor(treatment.severity, p);
    return Container(
      decoration: appCardDecoration(p, radius: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Material(
            color: Colors.transparent,
            borderRadius: BorderRadius.circular(16),
            child: InkWell(
              borderRadius: BorderRadius.circular(16),
              onTap: onToggle,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 13, 12, 13),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Container(
                      width: 34,
                      height: 34,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: soft,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(Icons.local_hospital_outlined, color: accent, size: 18),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        treatment.title,
                        style: TextStyle(
                          fontSize: 14.2,
                          fontWeight: FontWeight.w800,
                          color: p.ink,
                          height: 1.35,
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    Icon(
                      expanded ? Icons.expand_less_rounded : Icons.expand_more_rounded,
                      color: p.ink3,
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (expanded)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Divider(height: 1),
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: soft,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '적응 기준',
                          style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: accent),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          treatment.criteria,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: p.ink,
                            height: 1.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  for (var i = 0; i < treatment.actions.length; i++)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 9),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            width: 21,
                            height: 21,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: solid,
                              shape: BoxShape.circle,
                            ),
                            child: Text(
                              '${i + 1}',
                              style: const TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w800,
                                color: Colors.white,
                              ),
                            ),
                          ),
                          const SizedBox(width: 9),
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.only(top: 1),
                              child: Text(
                                treatment.actions[i],
                                style: TextStyle(
                                  fontSize: 13.2,
                                  fontWeight: FontWeight.w600,
                                  color: p.ink,
                                  height: 1.5,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  const SizedBox(height: 2),
                  Text(
                    '지침 · ${treatment.guideline}',
                    style: TextStyle(
                      fontSize: 11.8,
                      fontWeight: FontWeight.w600,
                      color: p.ink3,
                      height: 1.45,
                    ),
                  ),
                  const SizedBox(height: 10),
                  _KeywordChips(keywords: treatment.tags),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
