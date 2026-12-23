// 119 약물스캔 — 색 팔레트 · Material 3 테마(라이트/다크) · 공통 인풋 데코레이션.
// v2.16: Gmarket Sans(Medium 500 · Bold 700)를 번들 폰트로 등록해 앱 전체에 적용한다.
// v2.14 A안(토스 스타일 무테두리): 중첩 테두리를 걷어내고 면 색감 · 여백 · 은은한 그림자로 구분한다.
//  · 라이트: 바탕 #F2F4F7 · 무테두리 카드 #FFFFFF(+은은한 그림자) · 입력칸 #F2F4F7
//  · 다크  : 바탕 #0F172A · 무테두리 카드 #1E293B · 입력칸 #111827
//  · 메인 블루 #3182F6(라이트) / #3B82F6(다크)
// v2.28: 모든 검색창·입력창에 평소에도 보이는 슬레이트 테두리(#64748B · 1.3px)를 적용한다.
//  · 다크 #64748B: 입력칸 #111827 대비 3.69:1 · 카드 #1E293B 대비 3.06:1 · 바탕 #0F172A 대비 3.72:1
//  · 라이트 #64748B: 카드 #FFFFFF 대비 4.77:1 · 입력칸 #F2F4F7 대비 4.34:1 (WCAG 비텍스트 3:1 충족)

import 'package:flutter/material.dart';

/// 라이트 모드 기본 색 상수 (정적 값 · 그라데이션 등 컨텍스트 밖에서도 쓰는 값)
class AppColors {
  static const Color canvas = Color(0xFFF2F4F7);
  static const Color surface = Color(0xFFFFFFFF);
  static const Color line = Color(0xFFE5E8EC);
  static const Color lineStrong = Color(0xFFCBD5E1);
  static const Color ink = Color(0xFF0F172A);
  static const Color ink2 = Color(0xFF4E5968);
  static const Color ink3 = Color(0xFF8B95A1);
  static const Color navy = Color(0xFF1B64DA);
  static const Color navyDark = Color(0xFF1947A8);
  static const Color navySoft = Color(0xFFE8F3FF);
  static const Color navyBorder = Color(0xFFD6E7FF);
  static const Color primary = Color(0xFF3182F6);
  static const Color red = Color(0xFFDC2626);
  static const Color redDark = Color(0xFFB91C1C);
  static const Color redSoft = Color(0xFFFEF2F2);
  static const Color redBorder = Color(0xFFFCA5A5);
  static const Color amber = Color(0xFFB45309);
  static const Color amberFg = Color(0xFF92400E);
  static const Color amberSoft = Color(0xFFFFFBEB);
  static const Color amberBorder = Color(0xFFFCD34D);
  static const Color green = Color(0xFF15803D);
  static const Color greenFg = Color(0xFF15803D);
  static const Color greenSoft = Color(0xFFF0FDF4);
  static const Color greenBorder = Color(0xFF86EFAC);
  static const Color track = Color(0xFFE8ECF1);

  /// v2.28 — 입력창 평소 테두리 (라이트 #FFFFFF/#F2F4F7 · 다크 #0F172A/#1E293B/#111827 모두 3:1 이상)
  static const Color inputBorder = Color(0xFF64748B);

  // 다크 모드 기준 토큰 (스플래시 · 시스템 UI 등 참고용)
  static const Color darkCanvas = Color(0xFF0F172A);
  static const Color darkSurface = Color(0xFF1E293B);
  static const Color darkInput = Color(0xFF111827);
}

/// 화면 밝기에 따라 달라지는 의미 색 토큰 모음.
/// `AppPalette.of(context)`로 읽어 라이트/다크 모드를 모두 지원한다.
@immutable
class AppPalette extends ThemeExtension<AppPalette> {
  final bool isDark;
  final Color canvas;
  final Color surface;
  final Color sheet;
  final Color inputFill;

  /// v2.28 — 입력창 평소(enabled) 테두리 색. 배경과 충분히 구분돼 포커스 전에도 네모 경계가 보인다.
  final Color inputBorder;
  final Color line;
  final Color lineStrong;
  final Color ink;
  final Color ink2;
  final Color ink3;

  /// 버튼 · 선택 칩 배경 (흰 글씨와 함께 쓰는 진한 강조색)
  final Color primary;

  /// 밝은 배경 위 텍스트 · 아이콘 · 테두리 강조색
  final Color navy;
  final Color navySoft;
  final Color navyBorder;

  final Color red;

  /// 붉은 소프트 배경 위 글자색
  final Color redDark;
  final Color redSoft;
  final Color redBorder;

  /// 경고 배너 배경 (흰 글씨와 함께 쓰는 값)
  final Color amber;

  /// 주황 소프트 배경 위 글자 · 아이콘
  final Color amberFg;
  final Color amberSoft;
  final Color amberBorder;

  /// 성공 버튼 배경 (흰 글씨와 함께 쓰는 값)
  final Color green;

  /// 초록 소프트 배경 위 글자
  final Color greenFg;
  final Color greenSoft;
  final Color greenBorder;

  final Color track;

  const AppPalette({
    required this.isDark,
    required this.canvas,
    required this.surface,
    required this.sheet,
    required this.inputFill,
    required this.inputBorder,
    required this.line,
    required this.lineStrong,
    required this.ink,
    required this.ink2,
    required this.ink3,
    required this.primary,
    required this.navy,
    required this.navySoft,
    required this.navyBorder,
    required this.red,
    required this.redDark,
    required this.redSoft,
    required this.redBorder,
    required this.amber,
    required this.amberFg,
    required this.amberSoft,
    required this.amberBorder,
    required this.green,
    required this.greenFg,
    required this.greenSoft,
    required this.greenBorder,
    required this.track,
  });

  static const AppPalette light = AppPalette(
    isDark: false,
    canvas: AppColors.canvas, // #F2F4F7
    surface: AppColors.surface, // #FFFFFF
    sheet: AppColors.canvas,
    inputFill: AppColors.canvas,
    inputBorder: AppColors.inputBorder, // #64748B
    line: AppColors.line,
    lineStrong: AppColors.lineStrong,
    ink: AppColors.ink,
    ink2: AppColors.ink2,
    ink3: AppColors.ink3,
    primary: AppColors.primary, // #3182F6
    navy: AppColors.navy, // #1B64DA
    navySoft: AppColors.navySoft,
    navyBorder: AppColors.navyBorder,
    red: AppColors.red,
    redDark: AppColors.redDark,
    redSoft: AppColors.redSoft,
    redBorder: AppColors.redBorder,
    amber: AppColors.amber,
    amberFg: AppColors.amberFg,
    amberSoft: AppColors.amberSoft,
    amberBorder: AppColors.amberBorder,
    green: AppColors.green,
    greenFg: AppColors.greenFg,
    greenSoft: AppColors.greenSoft,
    greenBorder: AppColors.greenBorder,
    track: AppColors.track,
  );

  /// 다크 모드 토큰 — A안: #0F172A 바탕 / #1E293B 무테두리 카드 / #111827 입력칸
  static const AppPalette dark = AppPalette(
    isDark: true,
    canvas: AppColors.darkCanvas, // #0F172A
    surface: AppColors.darkSurface, // #1E293B
    sheet: AppColors.darkCanvas, // #0F172A
    inputFill: AppColors.darkInput, // #111827
    inputBorder: AppColors.inputBorder, // #64748B
    line: Color(0xFF293548),
    lineStrong: Color(0xFF3B4B63),
    ink: Color(0xFFF8FAFC),
    ink2: Color(0xFFCBD5E1),
    ink3: Color(0xFF94A3B8),
    primary: Color(0xFF3B82F6),
    navy: Color(0xFF7FB2FF),
    navySoft: Color(0xFF172B4D),
    navyBorder: Color(0xFF24446F),
    red: Color(0xFFDC2626),
    redDark: Color(0xFFFCA5A5),
    redSoft: Color(0xFF3B1518),
    redBorder: Color(0xFF7F1D1D),
    amber: Color(0xFFB45309),
    amberFg: Color(0xFFFBBF24),
    amberSoft: Color(0xFF3A2A12),
    amberBorder: Color(0xFF92400E),
    green: Color(0xFF15803D),
    greenFg: Color(0xFF86EFAC),
    greenSoft: Color(0xFF10301F),
    greenBorder: Color(0xFF166534),
    track: Color(0xFF243247),
  );

  static AppPalette of(BuildContext context) =>
      Theme.of(context).extension<AppPalette>() ?? light;

  @override
  AppPalette copyWith({
    bool? isDark,
    Color? canvas,
    Color? surface,
    Color? sheet,
    Color? inputFill,
    Color? inputBorder,
    Color? line,
    Color? lineStrong,
    Color? ink,
    Color? ink2,
    Color? ink3,
    Color? primary,
    Color? navy,
    Color? navySoft,
    Color? navyBorder,
    Color? red,
    Color? redDark,
    Color? redSoft,
    Color? redBorder,
    Color? amber,
    Color? amberFg,
    Color? amberSoft,
    Color? amberBorder,
    Color? green,
    Color? greenFg,
    Color? greenSoft,
    Color? greenBorder,
    Color? track,
  }) {
    return AppPalette(
      isDark: isDark ?? this.isDark,
      canvas: canvas ?? this.canvas,
      surface: surface ?? this.surface,
      sheet: sheet ?? this.sheet,
      inputFill: inputFill ?? this.inputFill,
      inputBorder: inputBorder ?? this.inputBorder,
      line: line ?? this.line,
      lineStrong: lineStrong ?? this.lineStrong,
      ink: ink ?? this.ink,
      ink2: ink2 ?? this.ink2,
      ink3: ink3 ?? this.ink3,
      primary: primary ?? this.primary,
      navy: navy ?? this.navy,
      navySoft: navySoft ?? this.navySoft,
      navyBorder: navyBorder ?? this.navyBorder,
      red: red ?? this.red,
      redDark: redDark ?? this.redDark,
      redSoft: redSoft ?? this.redSoft,
      redBorder: redBorder ?? this.redBorder,
      amber: amber ?? this.amber,
      amberFg: amberFg ?? this.amberFg,
      amberSoft: amberSoft ?? this.amberSoft,
      amberBorder: amberBorder ?? this.amberBorder,
      green: green ?? this.green,
      greenFg: greenFg ?? this.greenFg,
      greenSoft: greenSoft ?? this.greenSoft,
      greenBorder: greenBorder ?? this.greenBorder,
      track: track ?? this.track,
    );
  }

  @override
  AppPalette lerp(covariant ThemeExtension<AppPalette>? other, double t) {
    if (other is! AppPalette) return this;
    // v2.29 — 단계 전환(t<0.5 ? this : other) 대신 Color.lerp로 정상 색 보간한다.
    Color c(Color a, Color b) => Color.lerp(a, b, t) ?? (t < 0.5 ? a : b);
    return AppPalette(
      isDark: t < 0.5 ? isDark : other.isDark,
      canvas: c(canvas, other.canvas),
      surface: c(surface, other.surface),
      sheet: c(sheet, other.sheet),
      inputFill: c(inputFill, other.inputFill),
      inputBorder: c(inputBorder, other.inputBorder),
      line: c(line, other.line),
      lineStrong: c(lineStrong, other.lineStrong),
      ink: c(ink, other.ink),
      ink2: c(ink2, other.ink2),
      ink3: c(ink3, other.ink3),
      primary: c(primary, other.primary),
      navy: c(navy, other.navy),
      navySoft: c(navySoft, other.navySoft),
      navyBorder: c(navyBorder, other.navyBorder),
      red: c(red, other.red),
      redDark: c(redDark, other.redDark),
      redSoft: c(redSoft, other.redSoft),
      redBorder: c(redBorder, other.redBorder),
      amber: c(amber, other.amber),
      amberFg: c(amberFg, other.amberFg),
      amberSoft: c(amberSoft, other.amberSoft),
      amberBorder: c(amberBorder, other.amberBorder),
      green: c(green, other.green),
      greenFg: c(greenFg, other.greenFg),
      greenSoft: c(greenSoft, other.greenSoft),
      greenBorder: c(greenBorder, other.greenBorder),
      track: c(track, other.track),
    );
  }
}

/// 무테두리 카드용 은은한 그림자 (라이트 모드만 · 다크는 면 색으로 구분)
List<BoxShadow> appCardShadow(AppPalette p) => p.isDark
    ? const <BoxShadow>[]
    : <BoxShadow>[
        BoxShadow(
          color: const Color(0xFF0F172A).withValues(alpha: 0.05),
          blurRadius: 14,
          offset: const Offset(0, 4),
        ),
      ];

/// 공통 무테두리 카드 장식 (면 색 + 둥근 모서리 + 라이트 그림자)
BoxDecoration appCardDecoration(AppPalette p, {double radius = 18, Color? color}) {
  return BoxDecoration(
    color: color ?? p.surface,
    borderRadius: BorderRadius.circular(radius),
    boxShadow: appCardShadow(p),
  );
}

ThemeData buildAppTheme(Brightness brightness) {
  final p = brightness == Brightness.dark ? AppPalette.dark : AppPalette.light;
  final scheme = ColorScheme.fromSeed(
    seedColor: p.primary,
    brightness: brightness,
  ).copyWith(
    primary: p.primary,
    onPrimary: Colors.white,
    secondary: p.red,
    onSecondary: Colors.white,
    surface: p.surface,
    onSurface: p.ink,
    error: p.red,
    onError: Colors.white,
    outlineVariant: p.line,
  );

  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    fontFamily: 'GmarketSans',
    colorScheme: scheme,
    scaffoldBackgroundColor: p.canvas,
    splashFactory: InkRipple.splashFactory,
    dividerTheme: DividerThemeData(color: p.line, thickness: 1, space: 1),
    textTheme: TextTheme(
      headlineSmall: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: p.ink, height: 1.25),
      titleLarge: TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: p.ink, height: 1.3),
      titleMedium: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: p.ink, height: 1.35),
      titleSmall: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: p.ink, height: 1.35),
      bodyLarge: TextStyle(fontSize: 15, color: p.ink, height: 1.5),
      bodyMedium: TextStyle(fontSize: 14, color: p.ink2, height: 1.5),
      bodySmall: TextStyle(fontSize: 12.5, color: p.ink2, height: 1.45),
      labelLarge: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: p.ink),
      labelMedium: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: p.ink),
      labelSmall: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: p.ink),
    ),
    iconTheme: IconThemeData(color: p.ink2),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: p.primary,
        foregroundColor: Colors.white,
        disabledBackgroundColor: p.lineStrong,
        disabledForegroundColor: Colors.white,
        minimumSize: const Size.fromHeight(52),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        textStyle: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: p.ink,
        backgroundColor: p.track,
        minimumSize: const Size.fromHeight(52),
        side: BorderSide.none,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: p.track,
      selectedColor: p.primary,
      disabledColor: p.track,
      side: BorderSide.none,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      labelStyle: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: p.ink),
      secondaryLabelStyle: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: Colors.white),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: const WidgetStatePropertyAll(Colors.white),
      trackColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected) ? p.primary : p.lineStrong,
      ),
      trackOutlineColor: const WidgetStatePropertyAll(Color(0xFF94A3B8)),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: p.isDark ? const Color(0xFF334155) : p.ink,
      contentTextStyle: const TextStyle(color: Colors.white, fontSize: 13.5, fontWeight: FontWeight.w600),
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: p.sheet,
      surfaceTintColor: Colors.transparent,
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: p.surface,
      surfaceTintColor: Colors.transparent,
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: p.surface,
      surfaceTintColor: Colors.transparent,
      indicatorColor: p.navySoft,
      elevation: 0,
      height: 68,
      labelTextStyle: WidgetStateProperty.resolveWith((states) {
        final selected = states.contains(WidgetState.selected);
        return TextStyle(
          fontSize: 11.5,
          fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
          color: selected ? p.primary : p.ink3,
        );
      }),
      iconTheme: WidgetStateProperty.resolveWith((states) {
        final selected = states.contains(WidgetState.selected);
        return IconThemeData(size: 24, color: selected ? p.primary : p.ink3);
      }),
    ),
    // v2.28 — 전역 입력창 테마: 개별 InputDecoration이 border를 지정하지 않아도
    // 평소 테두리가 보이도록 앱 전체 기본값을 맞춘다.
    inputDecorationTheme: InputDecorationThemeData(
      filled: true,
      fillColor: p.inputFill,
      isDense: true,
      hintStyle: TextStyle(color: p.ink3, fontSize: 14.5, fontWeight: FontWeight.w500),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 15),
      border: appInputOutlineBorder(p.inputBorder),
      enabledBorder: appInputOutlineBorder(p.inputBorder),
      focusedBorder: appInputOutlineBorder(p.primary, width: appInputFocusedBorderWidth),
      disabledBorder: appInputOutlineBorder(p.lineStrong),
      errorBorder: appInputOutlineBorder(p.red),
      focusedErrorBorder: appInputOutlineBorder(p.red, width: appInputFocusedBorderWidth),
    ),
    extensions: [p],
  );
}

/// v2.28 — 입력창 평소 테두리 두께 · 포커스 테두리 두께 · 모서리 반경
const double appInputBorderWidth = 1.3;
const double appInputFocusedBorderWidth = 1.8;
const double appInputBorderRadius = 14;

/// v2.28 — 입력창 공통 OutlineInputBorder 생성
OutlineInputBorder appInputOutlineBorder(
  Color color, {
  double width = appInputBorderWidth,
  double radius = appInputBorderRadius,
}) =>
    OutlineInputBorder(
      borderRadius: BorderRadius.circular(radius),
      borderSide: BorderSide(color: color, width: width),
    );

InputDecoration appInputDecoration(
  AppPalette p, {
  required String hintText,
  Widget? prefixIcon,
  Widget? suffixIcon,
  String? helperText,
  String? counterText,
  String? labelText,
  TextStyle? labelStyle,
  TextStyle? hintStyle,
}) {
  return InputDecoration(
    labelText: labelText,
    labelStyle: labelStyle,
    hintText: hintText,
    hintStyle: hintStyle ?? TextStyle(color: p.ink3, fontSize: 14.5, fontWeight: FontWeight.w500),
    prefixIcon: prefixIcon,
    suffixIcon: suffixIcon,
    helperText: helperText,
    helperMaxLines: 3,
    counterText: counterText,
    filled: true,
    fillColor: p.inputFill,
    isDense: true,
    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 15),
    // v2.28 — 평소에도 보이는 슬레이트 테두리 (이전 v2.14 A안의 투명 테두리를 교체)
    border: appInputOutlineBorder(p.inputBorder),
    enabledBorder: appInputOutlineBorder(p.inputBorder),
    focusedBorder: appInputOutlineBorder(p.primary, width: appInputFocusedBorderWidth),
    disabledBorder: appInputOutlineBorder(p.lineStrong),
    errorBorder: appInputOutlineBorder(p.red),
    focusedErrorBorder: appInputOutlineBorder(p.red, width: appInputFocusedBorderWidth),
  );
}
