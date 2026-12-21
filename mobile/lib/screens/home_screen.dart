// 119 약물스캔 — 첫 화면(HOME)
// v1.4-T처럼 현장에 있는 약물 형태를 먼저 선택해 바로 그 기능으로 들어간다.
// 상단: 경기도소방재난본부 풀 로고(흰 카드) · 119 약물스캔 · 다크모드 스위치
// v2.13: 제일 마지막 화면(HOME)에서 시스템 뒤로가기(PopScope canPop: false)를 누르면
//   '앱을 종료할까요?' 확인 다이얼로그(취소 / 종료) — 종료는 SystemNavigator.pop(). 중복 다이얼로그 방지 플래그 포함.
// v2.19: 상단 ㄱㄱㄷ 로고(Key('home-logo-secret-tap'))를 10번 연속 터치(2초 간격 이내)하면 AI 설정 시트가 열린다.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/app_nav.dart';
import '../core/app_theme.dart';
import '../core/guidelines_data.dart';
import '../core/pill_engine.dart';
import '../widgets/ai_settings_sheet.dart';
import '../widgets/common.dart';
import '../widgets/dark_mode_switch.dart';
import '../widgets/secret_logo_tap.dart';

class HomeScreen extends StatefulWidget {
  final List<PillItem> db;
  final bool isDark;
  final ValueChanged<bool> onToggleDark;
  final ValueChanged<AppTab> onSelectTab;

  const HomeScreen({
    super.key,
    required this.db,
    required this.isDark,
    required this.onToggleDark,
    required this.onSelectTab,
  });

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  /// v2.13 — 앱 종료 확인 다이얼로그가 이미 떠 있는지 (뒤로가기 연타 시 중복 방지)
  bool _exitDialogShowing = false;

  /// v2.13 — 제일 마지막 화면(HOME)에서 시스템 뒤로가기 → '앱을 종료할까요?' 확인 (취소 / 종료)
  Future<void> _confirmExit() async {
    if (_exitDialogShowing) return;
    _exitDialogShowing = true;
    bool? exit;
    try {
      exit = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => AlertDialog(
          key: const Key('exit-confirm-dialog'),
          surfaceTintColor: Colors.transparent,
          title: const Text('앱을 종료할까요?', key: Key('exit-confirm-title')),
          actions: [
            TextButton(
              key: const Key('exit-confirm-cancel'),
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('취소'),
            ),
            FilledButton(
              key: const Key('exit-confirm-exit'),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('종료'),
            ),
          ],
        ),
      );
    } finally {
      _exitDialogShowing = false;
    }
    // 종료 선택 시에만 앱 종료. 취소면 창만 닫고 홈 화면을 그대로 유지한다.
    if (exit == true) {
      await SystemNavigator.pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    final db = widget.db;
    final dbCount = db.isEmpty ? '25,551' : _formatCount(db.length);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        unawaited(_confirmExit());
      },
      child: Scaffold(
      backgroundColor: p.canvas,
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.only(bottom: 28),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // ── 기관 로고 (흰 카드 → 다크모드에서도 남색 글자가 또렷) ──
                  // v2.19 — 로고 10회 연속 터치(2초 간격 이내)로 숨겨진 AI 설정 시트 열기
                  Center(
                    child: SecretLogoTap(
                      key: const Key('home-logo-secret-tap'),
                      onSecretOpen: () => showAiSettingsSheet(context),
                      child: Container(
                        key: const Key('home-logo-card'),
                        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(18),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: p.isDark ? 0.35 : 0.06),
                              blurRadius: 14,
                              offset: const Offset(0, 5),
                            ),
                          ],
                        ),
                        child: Image.asset(
                          'assets/gg_fire_logo_full.png',
                          key: const Key('home-logo-full'),
                          height: 88,
                          fit: BoxFit.contain,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 18),
                  // ── 타이틀 + 다크모드 스위치 ──
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    appTitle,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 23,
                                      fontWeight: FontWeight.w800,
                                      color: p.ink,
                                      letterSpacing: -0.6,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text(
                              '식약처 DB $dbCount건 · 2023 표준지침',
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: p.ink2,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 6),
                      DarkModeSwitch(isDark: widget.isDark, onChanged: widget.onToggleDark),
                    ],
                  ),
                  const SizedBox(height: 22),
                  Row(
                    children: [
                      Icon(Icons.search, size: 18, color: p.navy),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          '현장에 있는 약물 형태를 선택해 주세요',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                            color: p.ink,
                            letterSpacing: -0.2,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  _ModeCard(
                    tab: AppTab.singlePill,
                    icon: Icons.medication_outlined,
                    title: '낱알 1정',
                    tag: '권장',
                    tagTone: _TagTone.primary,
                    description: '각인·색상·모양 오프라인 DB 즉시 검색 + AI 사진 스캔 준비',
                    highlight: true,
                    onTap: () => widget.onSelectTab(AppTab.singlePill),
                  ),
                  const SizedBox(height: 12),
                  _ModeCard(
                    tab: AppTab.multiScan,
                    icon: Icons.view_module_outlined,
                    title: '다중 스캔',
                    tag: '보조',
                    tagTone: _TagTone.amber,
                    description: '약포지·여러 알 동시 스캔 안내 및 빠른 DB 검색',
                    onTap: () => widget.onSelectTab(AppTab.multiScan),
                  ),
                  const SizedBox(height: 12),
                  _ModeCard(
                    tab: AppTab.prescription,
                    icon: Icons.description_outlined,
                    title: '처방전 · 약봉투',
                    description: '개인정보 마스킹 슬라이더 + 처방전 분석 준비',
                    onTap: () => widget.onSelectTab(AppTab.prescription),
                  ),
                  const SizedBox(height: 12),
                  _ModeCard(
                    tab: AppTab.appendix,
                    icon: Icons.menu_book_outlined,
                    title: '부록 · 표준지침',
                    description: '5대 고위험 경보 · 증상별 현장처치 지침',
                    onTap: () => widget.onSelectTab(AppTab.appendix),
                  ),
                  const SizedBox(height: 22),
                  const DisclaimerBox(),
                ],
              ),
            ),
          ],
        ),
      ),
      ),
    );
  }
}

String _formatCount(int n) {
  final s = n.toString();
  final buf = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) buf.write(',');
    buf.write(s[i]);
  }
  return buf.toString();
}

enum _TagTone { primary, amber }

class _ModeCard extends StatelessWidget {
  final AppTab tab;
  final IconData icon;
  final String title;
  final String description;
  final String? tag;
  final _TagTone tagTone;
  final bool highlight;
  final VoidCallback onTap;

  const _ModeCard({
    required this.tab,
    required this.icon,
    required this.title,
    required this.description,
    this.tag,
    this.tagTone = _TagTone.primary,
    this.highlight = false,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    final tagBg = tagTone == _TagTone.amber ? p.amberSoft : p.navySoft;
    final tagFg = tagTone == _TagTone.amber ? p.amberFg : p.navy;
    return Container(
      decoration: appCardDecoration(p, radius: 20),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(20),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: Key('home-card-${appTabKey(tab)}'),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(15, 16, 12, 16),
            child: Row(
            children: [
              Container(
                width: 54,
                height: 54,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: p.navySoft,
                  borderRadius: BorderRadius.circular(15),
                ),
                child: Icon(icon, size: 27, color: p.navy),
              ),
              const SizedBox(width: 13),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            title,
                            style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w800,
                              color: p.ink,
                              letterSpacing: -0.3,
                            ),
                          ),
                        ),
                        if (tag != null) ...[
                          const SizedBox(width: 7),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                            decoration: BoxDecoration(
                              color: tagBg,
                              borderRadius: BorderRadius.circular(7),
                            ),
                            child: Text(
                              tag!,
                              style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: tagFg),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      description,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w500,
                        color: p.ink2,
                        height: 1.45,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 4),
              Icon(Icons.chevron_right_rounded, size: 24, color: p.ink3),
            ],
          ),
        ),
      ),
      ),
    );
  }
}
