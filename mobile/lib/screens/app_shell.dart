// 119 약물스캔 — APP 화면 셸 (모드 선택 후 진입)
// v2.14 A안(토스 스타일):
//  · 상단 헤더 슬림화 — ㄱㄱㄷ 심볼 배지 + 119 약물스캔 + 우측 라이트/다크 · 홈 버튼만 남긴다.
//  · v2.19: 상단 AI 설정 톱니바퀴 숨김 — ㄱㄱㄷ 로고(Key('header-logo-secret-tap'))를
//    10번 연속 터치(간격 2초 이내)하면 AI 설정 시트가 열린다.
//  · 기존 상단 4탭 바를 제거하고 하단 4탭 네비게이션 바(낱알 1정 · 다중 스캔 · 처방전 · 부록)로 이동.
//  · PageView 좌우 스와이프와 양방향 동기화 · 우하단 북마크 FAB는 하단 바 위에 자동 배치된다.
// v3: 이모지 제거 → Material 벡터 아이콘.
// v4: 우측 아래 북마크 FAB(별 + 건수 배지) → 북마크한 약물 모아 보기 시트.
// v2.10(2단계): AI 설정 톱니바퀴(Key('ai-settings-button')) 추가.
// v2.13(2단계): 앱 실행 시 서버 자동 워밍업(warmUpServer · unawaited) · 시스템 뒤로가기는 AppRoot가 HOME으로.

import 'dart:async';

import 'package:flutter/material.dart';

import '../core/ai_vision_client.dart';
import '../core/app_nav.dart';
import '../core/app_theme.dart';
import '../core/bookmark_store.dart';
import '../core/guidelines_data.dart';
import '../core/pill_engine.dart';
import '../widgets/ai_settings_sheet.dart';
import '../widgets/bookmark_sheet.dart';
import '../widgets/secret_logo_tap.dart';
import 'guideline_tab.dart';
import 'multi_scan_tab.dart';
import 'scan_tab.dart';
import 'search_tab.dart';

class AppShell extends StatefulWidget {
  final List<PillItem> db;
  final AppTab initialTab;
  final bool isDark;
  final ValueChanged<bool> onToggleDark;
  final VoidCallback onGoHome;

  const AppShell({
    super.key,
    required this.db,
    required this.initialTab,
    required this.isDark,
    required this.onToggleDark,
    required this.onGoHome,
  });

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  late int _index;
  late final PageController _pageController;

  /// 탭을 눌러 animateToPage로 넘어가는 동안에는 onPageChanged가 중간 페이지로
  /// 인디케이터를 흔들지 않도록 막는다. (좌우 스와이프는 즉시 반영)
  bool _programmaticScroll = false;

  @override
  void initState() {
    super.initState();
    _index = appTabs.indexOf(widget.initialTab);
    if (_index < 0) _index = 0;
    _pageController = PageController(initialPage: _index);
    // v2.13 — 앱 실행 시 저장된 AI 설정으로 서버 워밍업을 조용히 1회 실행한다.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(_warmUpOnLaunch());
    });
  }

  /// v2.13 — AiSettingsStore.load() 결과로 warmUpServer를 unawaited로 1회 실행.
  Future<void> _warmUpOnLaunch() async {
    final services = AiScope.servicesOf(context);
    if (services == null) return;
    await services.store.load();
    if (!mounted) return;
    unawaited(services.client.warmUpServer(services.store.settings));
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  void _selectIndex(int i) {
    FocusManager.instance.primaryFocus?.unfocus();
    if (i < 0 || i >= appTabs.length) return;
    if (i != _index) {
      setState(() => _index = i);
    }
    if (!_pageController.hasClients) return;
    _programmaticScroll = true;
    _pageController
        .animateToPage(
          i,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
        )
        .whenComplete(() {
          _programmaticScroll = false;
        });
  }

  void _selectTab(AppTab tab) => _selectIndex(appTabs.indexOf(tab));

  void _onPageChanged(int i) {
    FocusManager.instance.primaryFocus?.unfocus();
    if (_programmaticScroll) return;
    if (i == _index) return;
    setState(() => _index = i);
  }

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    final bookmarks = BookmarkScope.of(context);
    return Scaffold(
      backgroundColor: p.canvas,
      // 하단 네비게이션 바가 있으면 Scaffold가 FAB를 그 위로 띄워 겹치지 않는다.
      floatingActionButton: BookmarkFab(onPressed: () => showBookmarkSheet(context)),
      floatingActionButtonLocation: FloatingActionButtonLocation.endFloat,
      bottomNavigationBar: _buildBottomNav(context, p),
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            _buildTopBar(context, p),
            // 직전 세션 북마크가 있고 지금은 비어 있을 때만 조용한 복구 배너를 띄운다.
            if (bookmarks.count == 0 && bookmarks.hasRecovery)
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: BookmarkRecoveryBanner(idSuffix: 'shell'),
              ),
            Expanded(
              child: PageView(
                key: const Key('app-page-view'),
                controller: _pageController,
                onPageChanged: _onPageChanged,
                children: [
                  PillSearchTab(db: widget.db, initialMode: 1),
                  MultiScanTab(db: widget.db, onOpenSinglePill: () => _selectTab(AppTab.singlePill)),
                  PrescriptionTab(db: widget.db),
                  const GuidelineTab(),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// v2.14 A안 — 슬림 상단 바 (테두리 없음 · 바탕색 그대로 위에 심볼 + 제목 + 우측 아이콘 3개)
  Widget _buildTopBar(BuildContext context, AppPalette p) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
      child: Row(
        children: [
          // 좌측 상단: 경기도소방재난본부 ㄱㄱㄷ 심볼 (흰 둥근 배지 → 다크모드에서도 선명)
          // v2.19 — 로고 10회 연속 터치(2초 간격 이내)로 숨겨진 AI 설정 시트 열기
          SecretLogoTap(
            key: const Key('header-logo-secret-tap'),
            onSecretOpen: () => showAiSettingsSheet(context),
            child: Container(
              key: const Key('app-logo-symbol'),
              width: 34,
              height: 34,
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(10),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: p.isDark ? 0.28 : 0.08),
                    blurRadius: 8,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
              child: Image.asset('assets/gg_fire_symbol.png', fit: BoxFit.contain),
            ),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Text(
              appTitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 19,
                fontWeight: FontWeight.w800,
                color: p.ink,
                letterSpacing: -0.4,
              ),
            ),
          ),
          _TopIconButton(
            key: const Key('app-dark-toggle'),
            icon: widget.isDark ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
            tooltip: widget.isDark ? '라이트 모드로 전환' : '다크 모드로 전환',
            semanticsLabel: '다크모드',
            semanticsToggled: widget.isDark,
            onTap: () => widget.onToggleDark(!widget.isDark),
          ),
          _TopIconButton(
            key: const Key('app-home-button'),
            icon: Icons.home_outlined,
            tooltip: '처음으로',
            semanticsLabel: '처음으로',
            onTap: widget.onGoHome,
          ),
        ],
      ),
    );
  }

  /// v2.14 A안 — 하단 4탭 네비게이션 바 (선택 탭: 상단 짧은 인디케이터 + 메인 블루 아이콘·라벨)
  Widget _buildBottomNav(BuildContext context, AppPalette p) {
    final current = appTabs[_index];
    return Container(
      key: const Key('bottom-nav-bar'),
      decoration: BoxDecoration(
        color: p.surface,
        boxShadow: p.isDark
            ? const <BoxShadow>[]
            : [
                BoxShadow(
                  color: const Color(0xFF0F172A).withValues(alpha: 0.06),
                  blurRadius: 18,
                  offset: const Offset(0, -3),
                ),
              ],
      ),
      child: SafeArea(
        top: false,
        child: Row(
          children: [
            for (var i = 0; i < appTabs.length; i++)
              Expanded(
                child: KeyedSubtree(
                  key: Key('nav-${appTabKey(appTabs[i])}'),
                  child: Semantics(
                    button: true,
                    selected: appTabs[i] == current,
                    label: appTabFullLabel(appTabs[i]),
                    child: Material(
                      color: Colors.transparent,
                      child: InkWell(
                        key: Key('tab-${appTabKey(appTabs[i])}'),
                        onTap: () => _selectIndex(i),
                        child: SizedBox(
                          height: 62,
                          child: Stack(
                            alignment: Alignment.topCenter,
                            children: [
                              if (appTabs[i] == current)
                                Container(
                                  width: 26,
                                  height: 3,
                                  decoration: BoxDecoration(
                                    color: p.primary,
                                    borderRadius: const BorderRadius.vertical(
                                      bottom: Radius.circular(3),
                                    ),
                                  ),
                                ),
                              Center(
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      appTabIcon(appTabs[i]),
                                      size: 23,
                                      color: appTabs[i] == current ? p.primary : p.ink3,
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      appTabLabel(appTabs[i]),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight:
                                            appTabs[i] == current ? FontWeight.w800 : FontWeight.w600,
                                        color: appTabs[i] == current ? p.primary : p.ink3,
                                        letterSpacing: -0.2,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// 상단 바 우측 아이콘 버튼 (테두리 · 배경 없이 아이콘만 · 터치 영역 40x40)
class _TopIconButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final String semanticsLabel;
  final bool? semanticsToggled;
  final VoidCallback onTap;

  const _TopIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.semanticsLabel,
    this.semanticsToggled,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    return Tooltip(
      message: tooltip,
      child: Semantics(
        label: semanticsLabel,
        button: true,
        toggled: semanticsToggled,
        child: Material(
          color: Colors.transparent,
          shape: const CircleBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: SizedBox(
              width: 40,
              height: 40,
              child: Center(
                child: Icon(icon, size: 21, color: p.ink2),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
