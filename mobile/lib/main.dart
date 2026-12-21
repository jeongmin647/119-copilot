// 119 약물스캔 — Flutter 네이티브 앱 (v2.13 · 2단계 하이브리드 AI · 최초 구동 기존 출동/신규 출동 선택(직전 북마크 있을 때만 · 신규 출동 시 복구 배너 유지) · 최종 화면 뒤로가기 앱 종료 확인('앱을 종료할까요?' 취소/종료) · 앱 실행 시 백그라운드 서버 자동 워밍업(warmUpServer — localOpenAi {root}/health GET · 35초 타임아웃 · 조용히 무시) · 촬영/선택 사진 전송 최적화(maxWidth/maxHeight 1024 · imageQuality 78) · 처방전 탭 상단 히어로 박스 제거 유지 · 부록 약학정보원 바로가기(url_launcher) 유지 · 중계 서버 502/503/HTML 자동 1회 재시도+친절 안내 유지 · AI 스캔 카드 사진 미리보기 썸네일 유지 · 기본 Gemini 모델 gemini-3.5-flash-lite · 낱알 1정 카메라/사진첩 AI 판독 자동입력 · AI 여러 알 스캔(분석 중 스피너) · 처방전 AI 약품명 대조 · 주의(warning) 1회 진동 · 상단 AI 설정(외부망 Gemini / 내부망 OpenAI 호환) · 1단계 오프라인 코어·벡터 UI·북마크·고위험 진동·단일 1줄 스테퍼 유지)
//
// 구성
//  · core/guidelines_data.dart : 5대 고위험 약물군 · 증상별 현장처치 · 정적 상수 (appVersion v2.13)
//  · core/pill_engine.dart     : 식약처 낱알 DB 검색 · 유사문자 보정 · v2.0 확신도 판정
//  · core/pill_repository.dart : assets/pills_db.json.gz → Isolate에서 gzip/JSON 로드
//  · core/bookmark_store.dart  : 출동 세션 약물 북마크(메모리 전용 · 재구동 시 초기화) + BookmarkScope
//  · core/ai_settings_store.dart : AI 설정(모드 · Gemini 키/모델 · 로컬 서버 주소/모델/키) + 로컬 파일 저장
//  · core/ai_vision_client.dart : dart:io HttpClient 하이브리드 AI 클라이언트 · JSON 파싱 · 사진 선택기(image_picker) · AiScope
//  · core/ai_db_match.dart     : AI가 읽은 각인·외형·약품명을 오프라인 DB와 대조
//  · core/app_theme.dart       : 라이트/다크 팔레트(AppPalette) · Material 3 테마
//  · screens/home_screen.dart  : 첫 화면(HOME) — 약물 형태 우선 선택(v1.4-T 흐름)
//  · screens/app_shell.dart    : 선택 후 APP 화면(상단 바: 심볼 · 다크 토글 · AI 설정 톱니바퀴 · 처음으로 · 4탭 · 북마크 FAB)
//  · screens/*                 : 낱알 1정 · 다중 스캔(낱알 총 개수 스테퍼 + AI 여러 알 스캔) · 처방전(AI 약품명 판독) · 부록(표준지침)
//  · widgets/bookmark_*.dart   : 카드·상세 시트 공용 별 버튼 · 북마크 모아 보기 시트
//  · widgets/ai_*.dart         : AI 설정 시트 · AI 사진 스캔 카드 공용 위젯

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
import 'screens/app_shell.dart';
import 'screens/home_screen.dart';
import 'widgets/bookmark_sheet.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const PillScanApp());
}

class PillScanApp extends StatefulWidget {
  const PillScanApp({super.key});

  @override
  State<PillScanApp> createState() => _PillScanAppState();
}

class _PillScanAppState extends State<PillScanApp> {
  bool _dark = false;

  /// 출동 세션 약물 북마크 — 앱 상태(메모리)에만 존재하므로 새로 구동하면 자동 초기화된다.
  final BookmarkStore _bookmarks = BookmarkStore();

  /// 하이브리드 AI 판독 설정 · 클라이언트 · 사진 선택기 (v2.10 · 2단계)
  /// 설정은 pillscan_ai_settings.json에서 다시 읽어 재실행 후에도 유지된다.
  final AiSettingsStore _aiSettings = AiSettingsStore();
  final AiVisionClient _aiClient = HttpAiVisionClient();
  final ScanImagePicker _aiPicker = ImagePickerAdapter();

  @override
  void initState() {
    super.initState();
    _aiSettings.load();
  }

  @override
  void dispose() {
    _bookmarks.dispose();
    _aiSettings.dispose();
    super.dispose();
  }

  void _setDark(bool value) {
    if (value == _dark) return;
    setState(() => _dark = value);
  }

  @override
  Widget build(BuildContext context) {
    return AiScope(
      store: _aiSettings,
      client: _aiClient,
      picker: _aiPicker,
      child: BookmarkScope(
        store: _bookmarks,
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
                systemNavigationBarColor: dark ? AppColors.darkCanvas : Colors.white,
                systemNavigationBarIconBrightness: dark ? Brightness.light : Brightness.dark,
              ),
              child: child ?? const SizedBox.shrink(),
            );
          },
          home: DbBootstrap(isDark: _dark, onToggleDark: _setDark),
        ),
      ),
    );
  }
}

/// 앱 시작 시 내장 식약처 DB(25,551건)를 백그라운드 Isolate에서 로드한다.
class DbBootstrap extends StatefulWidget {
  final bool isDark;
  final ValueChanged<bool> onToggleDark;

  const DbBootstrap({super.key, required this.isDark, required this.onToggleDark});

  @override
  State<DbBootstrap> createState() => _DbBootstrapState();
}

class _DbBootstrapState extends State<DbBootstrap> {
  late Future<List<PillItem>> _future;

  @override
  void initState() {
    super.initState();
    _future = loadPillDatabase();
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
        if (snapshot.hasError) {
          return _LoadErrorScreen(error: '${snapshot.error}', onRetry: _retry);
        }
        if (!snapshot.hasData) {
          return const _SplashScreen();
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

class _SplashScreen extends StatelessWidget {
  const _SplashScreen();

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    return Scaffold(
      backgroundColor: p.canvas,
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 32),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: p.isDark ? Colors.white : p.line, width: 1),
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
                    height: 80,
                    fit: BoxFit.contain,
                  ),
                ),
                const SizedBox(height: 22),
                Text(
                  appTitle,
                  style: TextStyle(
                    fontSize: 26,
                    fontWeight: FontWeight.w800,
                    color: p.ink,
                    letterSpacing: -0.5,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  '현장용 약물 식별 · $appVersion',
                  style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: p.ink2),
                ),
                const SizedBox(height: 30),
                SizedBox(
                  width: 28,
                  height: 28,
                  child: CircularProgressIndicator(strokeWidth: 3, color: p.navy),
                ),
                const SizedBox(height: 18),
                Text(
                  '식약처 낱알 DB 불러오는 중…',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: p.ink2),
                ),
                const SizedBox(height: 4),
                Text(
                  '25,551건 · 오프라인 내장',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: p.ink3),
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
