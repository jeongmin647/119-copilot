// 119 약물스캔 — APP 화면 셸 (모드 선택 후 진입)
// 상단 바: 경기도소방재난본부 심볼(흰 둥근 배지) + 119 약물스캔 + 다크모드 토글 + AI 설정 톱니바퀴 + 처음으로
// v3: 이모지 제거 → Material 벡터 아이콘. 4탭을 좌우 슬라이드(PageView)로도 넘길 수 있다.
// v4: 우측 아래 북마크 FAB(별 + 건수 배지) → 북마크한 약물 모아 보기 시트.
// v2.10(2단계): 다크모드 버튼 옆에 AI 설정 톱니바퀴(Icons.settings_outlined · Key('ai-settings-button')) 추가.
//   · 처방전 탭에 내장 DB를 넘겨 AI가 읽은 약품명을 오프라인 DB와 대조하게 한다.
//   · 320px처럼 좀은 폭에서는 '처음으로' 버튼을 아이콘만으로 줄여 제목이 잘리지 않게 한다.
// v2.13(2단계): 앱 실행(initState) 시 저장된 AI 설정을 읽어 내부망/중계 서버를 백그라운드에서 미리 깨운다(warmUpServer · unawaited).
// v2.13(2단계): 시스템 뒤로가기는 AppRoot(main.dart)의 PopScope가 먼저 HOME으로 돌려보낸다(종료 확인창은 HOME에서만).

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
  /// 조건(내부망/중계 모드 · 주소 입력)과 오류 무시는 warmUpServer 안에서 처리한다.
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
      floatingActionButton: BookmarkFab(onPressed: () => showBookmarkSheet(context)),
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            _buildTopBar(context, p),
            _buildTabBar(context, p),
            // 직전 세션 북마크가 있고 지금은 비어 있을 때만 조용한 복구 배너를 띄운다.
            if (bookmarks.count == 0 && bookmarks.hasRecovery)
              const Padding(
                padding: EdgeInsets.fromLTRB(14, 0, 14, 6),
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

  Widget _buildTopBar(BuildContext context, AppPalette p) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final compactWidth = constraints.maxWidth < 360;
        return Container(
      padding: const EdgeInsets.fromLTRB(14, 8, 10, 8),
      decoration: BoxDecoration(
        color: p.surface,
        border: Border(bottom: BorderSide(color: p.line, width: 1)),
      ),
      child: Row(
        children: [
          // 좌측 상단: 경기도소방재난본부 심볼 (흰 둥근 배지 → 다크모드에서도 선명)
          Container(
            key: const Key('app-logo-symbol'),
            width: 38,
            height: 38,
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(11),
              border: Border.all(color: p.isDark ? Colors.white : p.line, width: 1),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.08),
                  blurRadius: 6,
                  offset: const Offset(0, 2),
                ),
              ],
            ),
            child: Image.asset('assets/gg_fire_symbol.png', fit: BoxFit.contain),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  appTitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    color: p.ink,
                    letterSpacing: -0.3,
                  ),
                ),
                Text(
                  '오프라인 DB 25,551건 · $appVersion',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: p.ink3),
                ),
              ],
            ),
          ),
          // 다크모드 토글 (벡터 아이콘)
          Tooltip(
            message: widget.isDark ? '라이트 모드로 전환' : '다크 모드로 전환',
            child: Semantics(
              label: '다크모드',
              toggled: widget.isDark,
              button: true,
              child: Material(
                color: p.track,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                  side: BorderSide(color: p.line, width: 1),
                ),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  key: const Key('app-dark-toggle'),
                  onTap: () => widget.onToggleDark(!widget.isDark),
                  child: SizedBox(
                    width: 38,
                    height: 38,
                    child: Center(
                      child: Icon(
                        widget.isDark ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
                        size: 19,
                        color: p.ink2,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 6),
          // AI 설정 (v2.10) — 다크모드 버튼 바로 옆 톱니바퀴
          Tooltip(
            message: 'AI 설정',
            child: Semantics(
              label: 'AI 설정',
              button: true,
              child: Material(
                color: p.surface,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                  side: BorderSide(color: p.lineStrong, width: 1),
                ),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  key: const Key('ai-settings-button'),
                  onTap: () => showAiSettingsSheet(context),
                  child: SizedBox(
                    width: 38,
                    height: 38,
                    child: Center(
                      child: Icon(Icons.settings_outlined, size: 19, color: p.ink2),
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 6),
          // 처음으로 — 좁은 폭(320px 등)에서는 아이콘만 표시
          Material(
            color: p.surface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
              side: BorderSide(color: p.lineStrong, width: 1),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              key: const Key('app-home-button'),
              onTap: widget.onGoHome,
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: compactWidth ? 9 : 9, vertical: 9),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.home_outlined, size: 16, color: p.ink2),
                    if (!compactWidth) ...[
                      const SizedBox(width: 3),
                      Text(
                        '처음으로',
                        style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: p.ink),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
      },
    );
  }

  Widget _buildTabBar(BuildContext context, AppPalette p) {
    final current = appTabs[_index];
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 8),
      child: Container(
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          color: p.track,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: p.line, width: 1),
        ),
        child: Row(
          children: [
            for (var i = 0; i < appTabs.length; i++)
              Expanded(
                child: Padding(
                  padding: EdgeInsets.only(right: i == appTabs.length - 1 ? 0 : 4),
                  child: Semantics(
                    button: true,
                    selected: appTabs[i] == current,
                    label: appTabFullLabel(appTabs[i]),
                    child: Material(
                      color: appTabs[i] == current ? p.primary : Colors.transparent,
                      borderRadius: BorderRadius.circular(10),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        key: Key('tab-${appTabKey(appTabs[i])}'),
                        onTap: () => _selectIndex(i),
                        child: SizedBox(
                          height: 38,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 3),
                            child: Center(
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      appTabIcon(appTabs[i]),
                                      size: 14,
                                      color: appTabs[i] == current ? Colors.white : p.ink3,
                                    ),
                                    const SizedBox(width: 3),
                                    Text(
                                      appTabFullLabel(appTabs[i]),
                                      maxLines: 1,
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        fontWeight: appTabs[i] == current ? FontWeight.w800 : FontWeight.w600,
                                        color: appTabs[i] == current ? Colors.white : p.ink2,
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
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
