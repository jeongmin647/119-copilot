// 119 약물스캔 — Flutter 네이티브 앱 (v2.15 · 1초 풀 로고 스플래시 · 다크/라이트 모드 저장·복원)
// · v2.15: 앱 시작 시 1초(1000ms) 스플래시 — 경기도소방재난본부 풀 로고(gg_fire_logo_full.png)를
//   흰색 둥근 패드 위에 크게 표시 + 119 약물스캔 → HomeScreen 진입
//   (테스트에서는 splashDuration: Duration.zero로 스킵 가능 · 기존 신규/기존 출동 선택 다이얼로그는 홈 진입 직후 정상 동작)
// · v2.15: ThemeStore — 마지막 다크/라이트 모드(pillscan_theme_settings.json)를 저장하고 앱 시작 시
//   스플래시부터 그 테마로 바로 시작 · 테마를 바꿀 때마다 즉시 저장
// · v2.14: A안 토스 스타일 무테두리 UI · 하단 4탭 · 단계별 진행 표시 · 사진 확대 · 최근 본 약
// · v2.14: RecentPillsStore(로컬 JSON · 최대 6건) + RecentPillsScope — 상세 시트를 열 때마다 기록 · 낱알 1정 '최근 본 약' 칩
// · v2.14: InteractiveViewer 사진 확대 뷰어 · AI 분석 중 단계별 진행 표시(사진 전송 → AI 분석 → DB 대조)
// · v2.13: 최초 구동 기존 출동/신규 출동 선택(직전 북마크 있을 때만) · 최종 화면 뒤로가기 종료 확인 · 서버 자동 워밍업
// · v2.10~2.13: 2단계 하이브리드 AI(외부망 Gemini / 내부망 OpenAI 호환) · 사진 미리보기 · 중계 서버 502/503 재시도
//
// 구성
//  · core/guidelines_data.dart : 5대 고위험 약물군 · 증상별 현장처치 · 정적 상수 (appVersion v2.15)
//  · core/pill_engine.dart     : 식약처 낱알 DB 검색 · 유사문자 보정 · v2.0 확신도 판정
//  · core/pill_repository.dart : assets/pills_db.json.gz → Isolate에서 gzip/JSON 로드
//  · core/bookmark_store.dart  : 출동 세션 약물 북마크(메모리 전용 · 재구동 시 초기화) + BookmarkScope
//  · core/recent_pills_store.dart : 최근 본 약(로컬 JSON · 최대 6건) + RecentPillsScope
//  · core/theme_store.dart     : 다크/라이트 모드 설정(로컬 JSON pillscan_theme_settings.json)
//  · core/ai_settings_store.dart : AI 설정(모드 · Gemini 키/모델 · 로컬 서버 주소/모델/키) + 로컬 파일 저장
//  · core/ai_vision_client.dart : dart:io HttpClient 하이브리드 AI 클라이언트 · JSON 파싱 · 사진 선택기(image_picker) · AiScope
//  · core/ai_db_match.dart     : AI가 읽은 각인·외형·약품명을 오프라인 DB와 대조
//  · core/app_theme.dart       : A안 무테두리 라이트/다크 팔레트(AppPalette) · Material 3 테마
//  · screens/home_screen.dart  : 첫 화면(HOME) — 약물 형태 우선 선택(v1.4-T 흐름)
//  · screens/app_shell.dart    : APP 화면(슬림 상단 바 + 하단 4탭 네비게이션 바 + 북마크 FAB)
//  · screens/*                 : 낱알 1정 · 다중 스캔 · 처방전 · 부록(표준지침)
//  · widgets/bookmark_*.dart   : 카드·상세 시트 공용 별 버튼 · 북마크 모아 보기 시트
//  · widgets/ai_*.dart         : AI 설정 시트 · AI 사진 스캔 카드 공용 위젯(단계별 진행 표시)
//  · widgets/image_zoom_viewer.dart : InteractiveViewer(핀치 줌) 약 사진 확대 뷰어

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'core/ai_settings_store.dart';
import 'core/ai_vision_client.dart';
import 'core/app_nav.dart';
import 'core/app_theme.dart';
import 'core/bookmark_store.dart';
import 'core/guidelines_data.dart';
import 'core/pill_engine.dart';
import 'core/pill_repository.dart';
import 'core/recent_pills_store.dart';
import 'core/theme_store.dart';
import 'screens/app_shell.dart';
import 'screens/home_screen.dart';
import 'widgets/bookmark_sheet.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // v2.15 — 첫 프레임 전에 마지막 테마를 읽어 스플래시부터 저장된 테마로 시작한다.
  final themeStore = ThemeStore();
  await themeStore.load();
  runApp(PillScanApp(themeStore: themeStore));
}

class PillScanApp extends StatefulWidget {
  /// v2.15 — 스플래시 표시 시간 (기본 1000ms = 1초 · 테스트에서는 Duration.zero로 스킵)
  final Duration splashDuration;

  /// v2.14 — 최근 본 약 저장소 (지정하지 않으면 기본 로컬 JSON 파일 사용)
  final RecentPillsStore? recentStore;

  /// v2.15 — 다크/라이트 모드 설정 저장소 (지정하지 않으면 기본 로컬 JSON 파일 사용)
  final ThemeStore? themeStore;

  const PillScanApp({
    super.key,
    this.splashDuration = const Duration(milliseconds: 1000),
    this.recentStore,
    this.themeStore,
  });

  @override
  State<PillScanApp> createState() => _PillScanAppState();
}

class _PillScanAppState extends State<PillScanApp> {
  bool _dark = false;

  /// 출동 세션 약물 북마크 — 앱 상태(메모리)에만 존재하므로 새로 구동하면 자동 초기화된다.
  final BookmarkStore _bookmarks = BookmarkStore();

  /// v2.14 — 최근 본 약 (로컬 JSON 파일 · 최대 6건)
  late final RecentPillsStore _recent;
  late final bool _ownsRecent;

  /// v2.15 — 다크/라이트 모드 설정 (로컬 JSON 파일 · 기본 라이트)
  late final ThemeStore _theme;
  late final bool _ownsTheme;

  /// 하이브리드 AI 판독 설정 · 클라이언트 · 사진 선택기 (v2.10 · 2단계)
  /// 설정은 pillscan_ai_settings.json에서 다시 읽어 재실행 후에도 유지된다.
  final AiSettingsStore _aiSettings = AiSettingsStore();
  final AiVisionClient _aiClient = HttpAiVisionClient();
  final ScanImagePicker _aiPicker = ImagePickerAdapter();

  @override
  void initState() {
    super.initState();
    _ownsRecent = widget.recentStore == null;
    _recent = widget.recentStore ?? RecentPillsStore();
    _recent.load();
    _ownsTheme = widget.themeStore == null;
    _theme = widget.themeStore ?? ThemeStore();
    // v2.15 — 첫 프레임(스플래시) 전에 저장된 다크/라이트 모드를 동기로 복원한다.
    if (!_theme.isLoaded) _theme.loadSync();
    _dark = _theme.darkMode;
    _aiSettings.load();
  }

  @override
  void dispose() {
    _bookmarks.dispose();
    if (_ownsRecent) _recent.dispose();
    if (_ownsTheme) _theme.dispose();
    _aiSettings.dispose();
    super.dispose();
  }

  void _setDark(bool value) {
    if (value == _dark) return;
    setState(() => _dark = value);
    // v2.15 — 테마를 바꿀 때마다 즉시 로컬 JSON에 저장한다.
    _theme.save(value);
  }

  @override
  Widget build(BuildContext context) {
    return AiScope(
      store: _aiSettings,
      client: _aiClient,
      picker: _aiPicker,
      child: BookmarkScope(
        store: _bookmarks,
        child: RecentPillsScope(
          store: _recent,
          child: MaterialApp(
            title: appTitle,
            debugShowCheckedModeBanner: false,
            theme: buildAppTheme(Brightness.light),
            darkTheme: buildAppTheme(Brightness.dark),
            themeMode: _dark ? ThemeMode.dark : ThemeMode.light,
            builder: (context, child) {
              final dark = Theme.of(context).brightness == Brightness.dark;
              return AnnotatedRegion<SystemUiOverlayStyle>(
                value: SystemUiOverlayStyle(
                  statusBarColor: Colors.transparent,
                  statusBarIconBrightness: dark ? Brightness.light : Brightness.dark,
                  statusBarBrightness: dark ? Brightness.dark : Brightness.light,
                  systemNavigationBarColor: dark ? AppColors.darkSurface : Colors.white,
                  systemNavigationBarIconBrightness: dark ? Brightness.light : Brightness.dark,
                ),
                child: child ?? const SizedBox.shrink(),
              );
            },
            home: DbBootstrap(
              isDark: _dark,
              onToggleDark: _setDark,
              splashDuration: widget.splashDuration,
            ),
          ),
        ),
      ),
    );
  }
}

/// 앱 시작 시 내장 식약처 DB(25,551건)를 백그라운드 Isolate에서 로드하고,
/// v2.15 스플래시(1초 · 경기도소방재난본부 풀 로고 + 119 약물스캔)를 보여 준 뒤 HOME으로 들어간다.
class DbBootstrap extends StatefulWidget {
  final bool isDark;
  final ValueChanged<bool> onToggleDark;
  final Duration splashDuration;

  const DbBootstrap({
    super.key,
    required this.isDark,
    required this.onToggleDark,
    this.splashDuration = const Duration(milliseconds: 1000),
  });

  @override
  State<DbBootstrap> createState() => _DbBootstrapState();
}

class _DbBootstrapState extends State<DbBootstrap> {
  late Future<List<PillItem>> _future;
  bool _splashDone = false;
  Timer? _splashTimer;

  @override
  void initState() {
    super.initState();
    _future = loadPillDatabase();
    if (widget.splashDuration <= Duration.zero) {
      _splashDone = true;
    } else {
      _splashTimer = Timer(widget.splashDuration, () {
        if (mounted) setState(() => _splashDone = true);
      });
    }
  }

  @override
  void dispose() {
    _splashTimer?.cancel();
    super.dispose();
  }

  void _retry() {
    setState(() {
      _future = loadPillDatabase();
    });
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<PillItem>>(
      future: _future,
      builder: (context, snapshot) {
        if (snapshot.hasError && _splashDone) {
          return _LoadErrorScreen(error: '${snapshot.error}', onRetry: _retry);
        }
        if (!_splashDone || !snapshot.hasData) {
          // 스플래시 표시 중이거나, 스플래시 시간이 지나도 DB가 아직 로드 중이면 스피너와 함께 대기
          return _SplashScreen(showSpinner: _splashDone);
        }
        return AppRoot(
          db: snapshot.data!,
          isDark: widget.isDark,
          onToggleDark: widget.onToggleDark,
        );
      },
    );
  }
}

/// v2.15 — 앱 시작 스플래시: 경기도소방재난본부 풀 로고(흰 둥근 패드) + 119 약물스캔 (1초)
class _SplashScreen extends StatelessWidget {
  final bool showSpinner;

  const _SplashScreen({this.showSpinner = false});

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    return Scaffold(
      key: const Key('splash-screen'),
      backgroundColor: p.canvas,
      body: SafeArea(
        child: Center(
          child: TweenAnimationBuilder<double>(
            tween: Tween<double>(begin: 0, end: 1),
            duration: const Duration(milliseconds: 420),
            curve: Curves.easeOutCubic,
            builder: (context, t, child) => Opacity(
              opacity: t,
              child: Transform.translate(
                offset: Offset(0, (1 - t) * 10),
                child: child,
              ),
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                // v2.15 — 공식 일러스트레이터 원본 풀 로고(남색 글씨)가 다크 모드에서도 묻히지 않도록
                // 흰색 둥근 패드 위에 가로폭 최대 280px로 크게 배치한다.
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 280),
                  child: Container(
                    key: const Key('splash-logo'),
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(26),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: p.isDark ? 0.35 : 0.08),
                          blurRadius: 20,
                          offset: const Offset(0, 8),
                        ),
                      ],
                    ),
                    child: Image.asset(
                      'assets/gg_fire_logo_full.png',
                      key: const Key('splash-logo-full'),
                      fit: BoxFit.contain,
                    ),
                  ),
                ),
                const SizedBox(height: 24),
                Text(
                  appTitle,
                  key: const Key('splash-title'),
                  style: TextStyle(
                    fontSize: 28,
                    fontWeight: FontWeight.w800,
                    color: p.ink,
                    letterSpacing: -0.6,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  '현장용 약물 식별 · $appVersion',
                  style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: p.ink2),
                ),
                const SizedBox(height: 40),
                SizedBox(
                  width: 22,
                  height: 22,
                  child: showSpinner
                      ? CircularProgressIndicator(strokeWidth: 2.4, color: p.primary)
                      : const SizedBox.shrink(),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _LoadErrorScreen extends StatelessWidget {
  final String error;
  final VoidCallback onRetry;

  const _LoadErrorScreen({required this.error, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    return Scaffold(
      backgroundColor: p.canvas,
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 28),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Container(
                  width: 64,
                  height: 64,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(color: p.redSoft, shape: BoxShape.circle),
                  child: Icon(Icons.error_outline_rounded, color: p.red, size: 32),
                ),
                const SizedBox(height: 18),
                Text(
                  '약물 DB를 불러오지 못했습니다',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: p.ink),
                ),
                const SizedBox(height: 10),
                Text(
                  'pubspec.yaml의 flutter: 아래에 아래 3줄이 들어갔는지 확인한 뒤,\n앱을 완전히 껐다가 다시 실행해 주세요.\n\n  assets:\n    - assets/pills_db.json.gz\n    - assets/gg_fire_logo_full.png\n    - assets/gg_fire_symbol.png',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 13, color: p.ink2, height: 1.55, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 12),
                Text(
                  error,
                  textAlign: TextAlign.center,
                  maxLines: 4,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11, color: p.ink3),
                ),
                const SizedBox(height: 22),
                FilledButton.icon(
                  onPressed: onRetry,
                  icon: const Icon(Icons.refresh_rounded),
                  label: const Text('다시 시도'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// HOME ↔ APP 두 단계 화면 전환을 관리한다.
class AppRoot extends StatefulWidget {
  final List<PillItem> db;
  final bool isDark;
  final ValueChanged<bool> onToggleDark;

  const AppRoot({
    super.key,
    required this.db,
    required this.isDark,
    required this.onToggleDark,
  });

  @override
  State<AppRoot> createState() => _AppRootState();
}

class _AppRootState extends State<AppRoot> {
  bool _inApp = false;
  AppTab _tab = AppTab.singlePill;
  bool _recoveryLoaded = false;

  /// v2.13 — 최초 구동 '기존 출동 / 신규 출동' 선택 다이얼로그를 이번 실행에서 이미 띄웠는지
  bool _launchChoiceShown = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_recoveryLoaded) return;
    _recoveryLoaded = true;
    final store = BookmarkScope.maybeOf(context);
    if (store != null) {
      // DB 로드가 끝난 뒤 첫 프레임에서 직전 세션 백업 파일을 해석한다 (활성 북마크는 빈 상태 유지).
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        store.loadRecovery(widget.db);
        _maybeShowLaunchChoice(store);
      });
    }
  }

  /// v2.13 — 앱 최초 구동 시 직전 출동 북마크가 1건 이상일 때만 한 번 선택창을 띄운다.
  /// · 기존 출동 → 직전 북마크를 그대로 현재 북마크로 복원·유지 (복구 배너 불필요)
  /// · 신규 출동 → 빈 북마크로 시작하되 직전 북마크 복구 배너(불러오기/삭제)를 그대로 남긴다.
  /// · 직전 북마크가 0건이면 선택창 없이 바로 시작한다.
  Future<void> _maybeShowLaunchChoice(BookmarkStore store) async {
    if (_launchChoiceShown) return;
    if (!store.hasRecovery) return;
    _launchChoiceShown = true;
    final choice = await showLaunchBookmarkChoiceDialog(context, count: store.recoverableCount);
    if (!mounted) return;
    if (choice == LaunchBookmarkChoice.existing) {
      store.restoreRecovery();
    } else {
      // 신규 출동(또는 뒤로가기로 닫힘) — 활성 북마크는 빈 상태 유지 · 복구 배너는 그대로 남는다.
      store.startNewDispatch();
    }
  }

  void _openTab(AppTab tab) {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _tab = tab;
      _inApp = true;
    });
  }

  void _goHome() {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _inApp = false);
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      // v2.13 — APP(탭 화면)에서 시스템 뒤로가기 → 먼저 HOME으로. HOME에서는 HomeScreen의 PopScope가
      //   '앱을 종료할까요?' 확인창을 띄운다(canPop: false).
      canPop: !_inApp,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop && _inApp) {
          _goHome();
        }
      },
      child: _inApp
          ? AppShell(
              db: widget.db,
              initialTab: _tab,
              isDark: widget.isDark,
              onToggleDark: widget.onToggleDark,
              onGoHome: _goHome,
            )
          : HomeScreen(
              db: widget.db,
              isDark: widget.isDark,
              onToggleDark: widget.onToggleDark,
              onSelectTab: _openTab,
            ),
    );
  }
}
