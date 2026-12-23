// 119 약물스캔 — Flutter 네이티브 앱 (v2.23 · AI 판독 프롬프트 안전 규칙 · 사진 화질 보강 · 저신뢰 3회 다수결 · 혼동 이웃 칩 · 오인식 신고)
// · v2.23: 프롬프트 안전 규칙·분할선/보조색상 필드·사진 화질(1600px·품질 85·대비·선명도·EXIF 회전)·저신뢰 자동 재판독(최대 3회 다수결)·혼동 이웃 1탭 칩 상시 표시·오인식 신고 버튼/로컬 기록
// · v2.22: 처방전 탭 사진 바로 아래 실시간 상단 가림 비율 슬라이더·주황 점선 가림막 · 가림 미리보기 확인 후 [가린 사진으로 AI 스캔] 전송
// · v2.21: AI 오인식 자동 보정(DB 0건 시 혼동 문자 1글자 치환 재검색 + 배지) · 유사 각인 1탭 칩 혼동 그룹 확장 ·
//   '분할선' 문자를 뗀 각인 정규화 매칭 + 분할선 유무에 따른 정렬 순위(분할선 있음 → H분할선3 상위 / 없음·미선택 → H3 상위).
// · v2.18: 설정·API 키·테마·북마크·최근 본 약 저장소를 Android 영구 폴더(path_provider)로 이전해
//   APK 덮어쓰기 업데이트 후에도 데이터가 유지된다. 예전 systemTemp 파일은 최초 로드 시 자동 이관.
//   main()에서 테마·AI 설정·최근 본 약을 첫 프레임 전에 읽고 북마크 백업 경로도 미리 확정한다.
// · v2.17: 부록 업데이트 이력을 초기 프로토타입(v1.0)부터 v1.4-T, 네이티브 전 버전까지 세분화
// · v2.16: C안 스플래시 — 로고 + '119 약물스캔' 통합 무테두리 카드(radius 28) + 화면 맨 아래
//   '오프라인 DB 25,551건 · v2.18'(appVersion 자동 반영) 분리 표기 · 2초(2000ms) 고정 · 350ms 페이드 전환(AnimatedSwitcher)
// · v2.16: Gmarket Sans(Medium 500 · Bold 700) 번들 폰트를 앱 전체 테마(fontFamily)에 적용
// · v2.15: ThemeStore — 마지막 다크/라이트 모드(pillscan_theme_settings.json)를 저장하고 앱 시작 시
//   스플래시부터 그 테마로 바로 시작 · 테마를 바꿀 때마다 즉시 저장
// · v2.15: 공식 일러스트레이터(ㄱㄱㄷ 경기도소방재난본부) 풀 로고(gg_fire_logo_full.png) 적용
// · v2.14: A안 토스 스타일 무테두리 UI · 하단 4탭 · 단계별 진행 표시 · 사진 확대 · 최근 본 약
// · v2.14: RecentPillsStore(로컬 JSON · 최대 6건) + RecentPillsScope — 상세 시트를 열 때마다 기록 · 낱알 1정 '최근 본 약' 칩
// · v2.14: InteractiveViewer 사진 확대 뷰어 · AI 분석 중 단계별 진행 표시(사진 전송 → AI 분석 → DB 대조)
// · v2.13: 최초 구동 기존 출동/신규 출동 선택(직전 북마크 있을 때만) · 최종 화면 뒤로가기 종료 확인 · 서버 자동 워밍업
// · v2.10~2.13: 2단계 하이브리드 AI(외부망 Gemini / 내부망 OpenAI 호환) · 사진 미리보기 · 중계 서버 502/503 재시도
//
// 구성
//  · core/app_storage.dart    : 영구 저장 폴더(path_provider getApplicationSupportDirectory) 경로 헬퍼 · systemTemp 이관 · 테스트 fallback
//  · core/guidelines_data.dart : 5대 고위험 약물군 · 증상별 현장처치 · 정적 상수 (appVersion v2.18)
//  · core/pill_engine.dart     : 식약처 낱알 DB 검색 · 유사문자 보정 · v2.0 확신도 판정
//  · core/pill_repository.dart : assets/pills_db.json.gz → Isolate에서 gzip/JSON 로드
//  · core/bookmark_store.dart  : 출동 세션 약물 북마크(메모리 전용 · 재구동 시 초기화) + 영구 폴더 백업 + BookmarkScope
//  · core/recent_pills_store.dart : 최근 본 약(영구 폴더 JSON · 최대 6건) + RecentPillsScope
//  · core/theme_store.dart     : 다크/라이트 모드 설정(영구 폴더 JSON pillscan_theme_settings.json)
//  · core/ai_settings_store.dart : AI 설정(모드 · Gemini 키/모델 · 로컬 서버 주소/모델/키) + 영구 폴더 JSON 저장
//  · core/ai_vision_client.dart : dart:io HttpClient 하이브리드 AI 클라이언트 · JSON 파싱 · 사진 선택기(image_picker) · AiScope
//  · core/ai_db_match.dart     : AI가 읽은 각인·외형·약품명을 오프라인 DB와 대조
//  · core/app_theme.dart       : A안 무테두리 라이트/다크 팔레트(AppPalette) · Gmarket Sans 적용 Material 3 테마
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
import 'core/confirmed_pill_store.dart';
import 'core/guidelines_data.dart';
import 'core/imprint_ocr.dart';
import 'core/misread_report_store.dart';
import 'core/pill_engine.dart';
import 'core/pill_repository.dart';
import 'core/recent_pills_store.dart';
import 'core/theme_store.dart';
import 'screens/app_shell.dart';
import 'screens/home_screen.dart';
import 'widgets/bookmark_sheet.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // v2.29 — 시스템 임시 폴더에 남아 있을 수 있는 OCR 임시 사진(pillscan_ocr_*.jpg)을 앱 시작 시 정리한다.
  cleanupStaleOcrTempFiles();
  // v2.15 — 첫 프레임 전에 마지막 테마를 읽어 스플래시부터 저장된 테마로 시작한다.
  // v2.18 — Android 영구 저장 폴더(path_provider)에서 테마·AI 설정·최근 본 약을 읽고,
  //   북마크 백업 파일 경로도 미리 확정(예전 systemTemp 파일 자동 이관)한다.
  final themeStore = ThemeStore();
  final aiSettingsStore = AiSettingsStore();
  final recentStore = RecentPillsStore();
  final bookmarkStore = BookmarkStore();
  final misreadStore = MisreadReportStore();
  final confirmedStore = ConfirmedPillStore();
  await Future.wait<void>([
    themeStore.load(),
    aiSettingsStore.load(),
    recentStore.load(),
    misreadStore.load(),
    confirmedStore.load(),
    bookmarkStore.ensureStorageResolved(),
  ]);
  runApp(PillScanApp(
    themeStore: themeStore,
    aiSettingsStore: aiSettingsStore,
    recentStore: recentStore,
    bookmarkStore: bookmarkStore,
    misreadStore: misreadStore,
    confirmedStore: confirmedStore,
  ));
}

class PillScanApp extends StatefulWidget {
  /// v2.16 — 스플래시 표시 시간 (기본 2000ms = 2초 · 테스트에서는 Duration.zero로 스킵)
  final Duration splashDuration;

  /// v2.14 — 최근 본 약 저장소 (지정하지 않으면 기본 로컬 JSON 파일 사용)
  final RecentPillsStore? recentStore;

  /// v2.15 — 다크/라이트 모드 설정 저장소 (지정하지 않으면 기본 로컬 JSON 파일 사용)
  final ThemeStore? themeStore;

  /// v2.18 — AI 설정 저장소 (main()에서 영구 폴더 파일을 미리 로드해 전달 · 생략 시 기본 저장소 사용)
  final AiSettingsStore? aiSettingsStore;

  /// v2.18 — 출동 세션 북마크 저장소 (main()에서 백업 파일 경로를 미리 확정해 전달)
  final BookmarkStore? bookmarkStore;

  /// v2.23 — 오인식 신고 로컬 기록 저장소 (생략 시 기본 저장소 사용)
  final MisreadReportStore? misreadStore;

  /// v2.24 — 약 확인(확인 완료) 로컬 기록 저장소 (생략 시 기본 저장소 사용)
  final ConfirmedPillStore? confirmedStore;

  const PillScanApp({
    super.key,
    this.splashDuration = const Duration(milliseconds: 2000),
    this.recentStore,
    this.themeStore,
    this.aiSettingsStore,
    this.bookmarkStore,
    this.misreadStore,
    this.confirmedStore,
  });

  @override
  State<PillScanApp> createState() => _PillScanAppState();
}

class _PillScanAppState extends State<PillScanApp> {
  bool _dark = false;

  /// 출동 세션 약물 북마크 — 활성 목록은 앱 상태(메모리)에만 존재하므로 새로 구동하면 자동 초기화된다.
  /// v2.18 — 직전 세션 백업은 Android 영구 저장 폴더(pillscan_last_bookmarks.json)에 저장된다.
  late final BookmarkStore _bookmarks;
  late final bool _ownsBookmarks;

  /// v2.14 — 최근 본 약 (로컬 JSON 파일 · 최대 6건)
  late final RecentPillsStore _recent;
  late final bool _ownsRecent;

  /// v2.15 — 다크/라이트 모드 설정 (로컬 JSON 파일 · 기본 라이트)
  late final ThemeStore _theme;
  late final bool _ownsTheme;

  /// 하이브리드 AI 판독 설정 · 클라이언트 · 사진 선택기 (v2.10 · 2단계)
  /// v2.18 — 설정은 영구 폴더의 pillscan_ai_settings.json에서 읽어 업데이트 후에도 유지된다.
  late final AiSettingsStore _aiSettings;
  late final bool _ownsAi;

  /// v2.23 — 오인식 신고 로컬 기록
  late final MisreadReportStore _misread;
  late final bool _ownsMisread;

  /// v2.24 — 약 확인 로컬 기록
  late final ConfirmedPillStore _confirmed;
  late final bool _ownsConfirmed;
  final AiVisionClient _aiClient = HttpAiVisionClient();
  final ScanImagePicker _aiPicker = ImagePickerAdapter();

  @override
  void initState() {
    super.initState();
    _ownsBookmarks = widget.bookmarkStore == null;
    _bookmarks = widget.bookmarkStore ?? BookmarkStore();
    _ownsRecent = widget.recentStore == null;
    _recent = widget.recentStore ?? RecentPillsStore();
    // v2.18 — 첫 비동기 로드(이미 main()에서 로드됐으면 그대로 유지)
    unawaited(_recent.load());
    _ownsTheme = widget.themeStore == null;
    _theme = widget.themeStore ?? ThemeStore();
    // v2.15 — 첫 프레임(스플래시) 전에 저장된 다크/라이트 모드를 동기로 복원한다.
    // v2.18 — 기본 영구 저장소는 경로 확정이 비동기라 main()에서 미리 await 한 store를 받는다.
    if (!_theme.isLoaded) {
      _theme.loadSync();
      if (!_theme.isLoaded) unawaited(_theme.load());
    }
    _theme.addListener(_syncThemeFromStore);
    _dark = _theme.darkMode;
    _ownsAi = widget.aiSettingsStore == null;
    _aiSettings = widget.aiSettingsStore ?? AiSettingsStore();
    if (!_aiSettings.isLoaded) unawaited(_aiSettings.load());
    _ownsMisread = widget.misreadStore == null;
    _misread = widget.misreadStore ?? MisreadReportStore();
    unawaited(_misread.load());
    _ownsConfirmed = widget.confirmedStore == null;
    _confirmed = widget.confirmedStore ?? ConfirmedPillStore();
    unawaited(_confirmed.load());
  }

  void _syncThemeFromStore() {
    if (!mounted) return;
    if (_theme.darkMode != _dark) {
      setState(() => _dark = _theme.darkMode);
    }
  }

  @override
  void dispose() {
    _theme.removeListener(_syncThemeFromStore);
    if (_ownsBookmarks) _bookmarks.dispose();
    if (_ownsRecent) _recent.dispose();
    if (_ownsTheme) _theme.dispose();
    if (_ownsAi) _aiSettings.dispose();
    if (_ownsMisread) _misread.dispose();
    if (_ownsConfirmed) _confirmed.dispose();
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
      ocrReader: defaultImprintOcrReader,
      child: BookmarkScope(
        store: _bookmarks,
        child: RecentPillsScope(
          store: _recent,
          child: MisreadReportScope(
            store: _misread,
            child: ConfirmedPillsScope(
              store: _confirmed,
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
        ),
      ),
    );
  }
}

/// 앱 시작 시 내장 식약처 DB(25,551건)를 백그라운드 Isolate에서 로드하고,
/// v2.16 C안 스플래시(2초 · 로고+제목 통합 카드 + 하단 DB·버전 표기)를 보여 준 뒤 HOME으로 들어간다.
class DbBootstrap extends StatefulWidget {
  final bool isDark;
  final ValueChanged<bool> onToggleDark;
  final Duration splashDuration;

  const DbBootstrap({
    super.key,
    required this.isDark,
    required this.onToggleDark,
    this.splashDuration = const Duration(milliseconds: 2000),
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
        final Widget child;
        if (snapshot.hasError && _splashDone) {
          child = _LoadErrorScreen(
            key: const ValueKey('load-error'),
            error: '${snapshot.error}',
            onRetry: _retry,
          );
        } else if (!_splashDone || !snapshot.hasData) {
          // 스플래시 표시 중이거나, 스플래시 시간이 지나도 DB가 아직 로드 중이면 스피너와 함께 대기
          child = _SplashScreen(key: const ValueKey('splash'), showSpinner: _splashDone);
        } else {
          child = AppRoot(
            key: const ValueKey('app-root'),
            db: snapshot.data!,
            isDark: widget.isDark,
            onToggleDark: widget.onToggleDark,
          );
        }
        // v2.16 — 스플래시 ↔ 홈 화면 전환을 350ms 페이드(AnimatedSwitcher)로 부드럽게 연결한다.
        return AnimatedSwitcher(
          duration: const Duration(milliseconds: 350),
          child: child,
        );
      },
    );
  }
}

/// v2.16 C안 — 앱 시작 스플래시: 로고 + '119 약물스캔' 통합 카드(중앙) · 하단 DB·버전 표기 분리
///  · 2초(2000ms) 고정 · 진입 페이드 500ms
///  · 카드: 무테두리 둥근 카드(radius 28 · 다크 #1E293B / 라이트 #FFFFFF + 은은한 그림자)
///  · 카드 내부 상단: 흰색 둥근 패드(radius 18) 안에 공식 풀 로고(gg_fire_logo_full.png)
///  · 카드 내부 하단: '119 약물스캔' (Bold 29px) — 카드 안에는 다른 문구 없이 로고와 제목만
///  · 화면 맨 아래(카드 밖 · SafeArea bottom 24px): '오프라인 DB 25,551건 · v2.18' (12.5px · p.ink2)
class _SplashScreen extends StatelessWidget {
  final bool showSpinner;

  const _SplashScreen({super.key, this.showSpinner = false});

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    return Scaffold(
      key: const Key('splash-screen'),
      backgroundColor: p.canvas,
      body: SafeArea(
        child: TweenAnimationBuilder<double>(
          tween: Tween<double>(begin: 0, end: 1),
          duration: const Duration(milliseconds: 500),
          curve: Curves.easeOutCubic,
          builder: (context, t, child) => Opacity(
            opacity: t,
            child: Transform.translate(
              offset: Offset(0, (1 - t) * 10),
              child: child,
            ),
          ),
          child: Stack(
            children: [
              Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 304),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // v2.16 C안 — 로고 + 제목 통합 카드 (무테두리 · radius 28)
                        Container(
                          key: const Key('splash-card'),
                          width: double.infinity,
                          padding: const EdgeInsets.fromLTRB(20, 20, 20, 28),
                          decoration: BoxDecoration(
                            color: p.surface,
                            borderRadius: BorderRadius.circular(28),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: p.isDark ? 0.35 : 0.08),
                                blurRadius: 24,
                                offset: const Offset(0, 10),
                              ),
                            ],
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              // 흰색 둥근 패드(radius 18) — 다크 모드에서도 남색 풀 로고가 선명하다
                              Container(
                                key: const Key('splash-logo'),
                                width: double.infinity,
                                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  borderRadius: BorderRadius.circular(18),
                                ),
                                child: Image.asset(
                                  'assets/gg_fire_logo_full.png',
                                  key: const Key('splash-logo-full'),
                                  fit: BoxFit.contain,
                                ),
                              ),
                              const SizedBox(height: 20),
                              Text(
                                appTitle,
                                key: const Key('splash-title'),
                                style: TextStyle(
                                  fontSize: 29,
                                  fontWeight: FontWeight.w700,
                                  color: p.ink,
                                  letterSpacing: -0.6,
                                  height: 1.15,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 22),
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
              // v2.16 C안 — 카드 밖 화면 맨 아래 · SafeArea bottom 24px · 은은한 회색 12.5px
              Positioned(
                left: 16,
                right: 16,
                bottom: 24,
                child: Text(
                  '오프라인 DB 25,551건 · $appVersion',
                  key: const Key('splash-footer'),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w500,
                    color: p.ink2,
                    letterSpacing: -0.1,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LoadErrorScreen extends StatelessWidget {
  final String error;
  final VoidCallback onRetry;

  const _LoadErrorScreen({super.key, required this.error, required this.onRetry});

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
      // v2.18 — 영구 저장 폴더 파일을 첫 비동기 로드로 읽은 뒤 복구 선택창을 띄운다.
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!mounted) return;
        await store.loadRecovery(widget.db);
        if (!mounted) return;
        await _maybeShowLaunchChoice(store);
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
