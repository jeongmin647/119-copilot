// 119 약물스캔 — 공통 UI 조각 (카드 · 고위험 경고 배너 · 확신도 배지 · 약 이미지 썸네일 등)
// 모든 색은 AppPalette.of(context)를 통해 라이트/다크 모드를 함께 지원한다.

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/app_theme.dart';
import '../core/guidelines_data.dart';
import '../core/pill_engine.dart';
import '../core/security_utils.dart';

/// 고위험 경고의 대표색 (배너 배경 · 흰 글씨와 함께 쓰는 진한 색)
Color severityColor(String severity, AppPalette p) {
  switch (severity) {
    case 'danger':
      return p.red;
    case 'warning':
      return p.amber;
    default:
      return p.primary;
  }
}

/// 소프트 배경 위 아이콘 · 글자에 쓰는 강조색
Color severityFgColor(String severity, AppPalette p) {
  switch (severity) {
    case 'danger':
      return p.redDark;
    case 'warning':
      return p.amberFg;
    default:
      return p.navy;
  }
}

Color severitySoftColor(String severity, AppPalette p) {
  switch (severity) {
    case 'danger':
      return p.redSoft;
    case 'warning':
      return p.amberSoft;
    default:
      return p.navySoft;
  }
}

String severityShortLabel(String severity) {
  switch (severity) {
    case 'danger':
      return '고위험';
    case 'warning':
      return '주의';
    default:
      return '참고';
  }
}

/// 고위험 · 주의 · 참고를 나타내는 Material 벡터 아이콘 (v3 — 이모지 대체)
IconData severityIcon(String severity) {
  switch (severity) {
    case 'danger':
      return Icons.gpp_bad_outlined;
    case 'warning':
      return Icons.warning_amber_rounded;
    default:
      return Icons.info_outline;
  }
}

/// v2.14 A안 — 무테두리(Borderless) 카드: 면 색감 + 둥근 모서리 + 라이트 모드 은은한 그림자
class HairlineCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final VoidCallback? onTap;
  final Color? color;
  final double radius;

  const HairlineCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.onTap,
    this.color,
    this.radius = 18,
  });

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    final bg = color ?? p.surface;
    final deco = appCardDecoration(p, radius: radius, color: bg);
    if (onTap == null) {
      return Container(
        decoration: deco,
        padding: padding,
        child: child,
      );
    }
    return Container(
      decoration: deco,
      child: Material(
        color: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radius)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(padding: padding, child: child),
        ),
      ),
    );
  }
}

/// 5대 고위험 약물군 고대비 경고 배너 (약물 상세 시트·부록 공용)
class RiskBanner extends StatelessWidget {
  final RedflagRule rule;
  final bool dense;

  const RiskBanner({super.key, required this.rule, this.dense = false});

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    final bg = severityColor(rule.severity, p);
    return Container(
      width: double.infinity,
      padding: EdgeInsets.all(dense ? 12 : 14),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(14),
        boxShadow: [
          BoxShadow(
            color: bg.withValues(alpha: 0.22),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Padding(
                padding: EdgeInsets.only(top: 1),
                child: Icon(Icons.warning_amber_rounded, color: Colors.white, size: 21),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  rule.title,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 14.5,
                    fontWeight: FontWeight.w800,
                    height: 1.35,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.22),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: const Text(
                  '필독',
                  style: TextStyle(color: Colors.white, fontSize: 10.5, fontWeight: FontWeight.w800),
                ),
              ),
            ],
          ),
          const SizedBox(height: 7),
          Text(
            rule.warning,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 13,
              fontWeight: FontWeight.w500,
              height: 1.45,
            ),
          ),
          if (!dense) ...[
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                '지침 · ${rule.guideline}',
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.92),
                  fontSize: 11.5,
                  fontWeight: FontWeight.w500,
                  height: 1.4,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// 검색 결과 카드에 붙는 작은 고위험 · 주의 · 참고 배지 (전체 경고 배너 대신 사용)
class RiskBadge extends StatelessWidget {
  final RedflagRule rule;

  const RiskBadge({super.key, required this.rule});

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    final fg = severityFgColor(rule.severity, p);
    final bg = severitySoftColor(rule.severity, p);
    return Tooltip(
      message: rule.title,
      child: Container(
        margin: const EdgeInsets.only(left: 6),
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(7),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(severityIcon(rule.severity), size: 12, color: fg),
            const SizedBox(width: 3),
            Text(
              severityShortLabel(rule.severity),
              style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: fg),
            ),
          ],
        ),
      ),
    );
  }
}

/// 약 이미지 미리보기 썸네일 (오프라인·실패 시 알약 자리표시 아이콘)
/// v2.14 — 무테두리 + [onTap]이 있으면 탭해서 고화질 확대 뷰어를 연다.
class PillThumb extends StatelessWidget {
  final String imageUrl;
  final double size;
  final VoidCallback? onTap;

  const PillThumb({super.key, required this.imageUrl, this.size = 58, this.onTap});

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    final url = imageUrl.trim();
    // 보안성검토: 식약처 공식 도메인(HTTPS) 이미지만 불러온다 (임의 외부 서버 요청 차단).
    final allowedUrl = isAllowedPillImageUrl(url);
    final tileBg = p.isDark ? Colors.white : const Color(0xFFF2F4F7);
    final placeholderColor = p.ink3;

    Widget placeholder({bool loading = false}) {
      return Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: tileBg,
          borderRadius: BorderRadius.circular(12),
        ),
        child: loading
            ? SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2, color: placeholderColor),
              )
            : Icon(Icons.medication_rounded, size: size * 0.48, color: placeholderColor),
      );
    }

    final Widget content = url.isEmpty || !allowedUrl
        ? placeholder()
        : Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              color: tileBg,
              borderRadius: BorderRadius.circular(12),
            ),
            clipBehavior: Clip.antiAlias,
            child: Image.network(
              url,
              width: size,
              height: size,
              fit: BoxFit.contain,
              errorBuilder: (context, error, stackTrace) => placeholder(),
              loadingBuilder: (context, child, progress) {
                if (progress == null) return child;
                return placeholder(loading: true);
              },
            ),
          );

    if (onTap == null) return content;
    return Semantics(
      button: true,
      label: '약 사진 크게 보기',
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(12),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: content,
        ),
      ),
    );
  }
}

/// v2.0 3단계 안전 확신도 배지
class ConfidenceBadge extends StatelessWidget {
  final PillConfidence confidence;

  const ConfidenceBadge({super.key, required this.confidence});

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    late final Color fg;
    late final Color bg;
    late final IconData icon;
    switch (confidence.level) {
      case 'green':
        fg = p.greenFg;
        bg = p.greenSoft;
        icon = Icons.check_circle_rounded;
        break;
      case 'amber':
        fg = p.amberFg;
        bg = p.amberSoft;
        icon = Icons.search_rounded;
        break;
      default:
        fg = p.redDark;
        bg = p.redSoft;
        icon = Icons.error_rounded;
    }
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 12),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(icon, color: fg, size: 19),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              confidence.text,
              style: TextStyle(
                color: fg,
                fontSize: 14,
                fontWeight: FontWeight.w800,
                height: 1.35,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 결과 화면 1줄 캡션: 대조 조건 · 비어 있는 조건 · 유사문자 보정 여부
class ConditionSummaryBox extends StatelessWidget {
  final String summary;

  const ConditionSummaryBox({super.key, required this.summary});

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: p.track,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        summary,
        style: TextStyle(
          color: p.ink2,
          fontSize: 12,
          fontWeight: FontWeight.w600,
          height: 1.5,
        ),
      ),
    );
  }
}

/// 작은 회색 메타 칩 (각인 · 외형 등)
class MetaChip extends StatelessWidget {
  final String label;
  final String value;
  final IconData? icon;

  const MetaChip({super.key, required this.label, required this.value, this.icon});

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: p.track,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 12.5, color: p.ink3),
            const SizedBox(width: 3),
          ],
          Text(
            '$label ',
            style: TextStyle(fontSize: 11.5, color: p.ink3, fontWeight: FontWeight.w600),
          ),
          Flexible(
            child: Text(
              value,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, color: p.ink, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }
}

/// v2.24 — 결과 화면 상태 라벨 1줄 (후보 선택 전 N건 / 확인 완료 / 인식 실패 · 다시 촬영)
class ResultStatusLabel extends StatelessWidget {
  final PillResultStatus status;
  final int candidateCount;

  const ResultStatusLabel({
    super.key,
    required this.status,
    this.candidateCount = 0,
  });

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    late final Color fg;
    late final Color bg;
    late final IconData icon;
    switch (status) {
      case PillResultStatus.confirmed:
        fg = p.greenFg;
        bg = p.greenSoft;
        icon = Icons.verified_rounded;
        break;
      case PillResultStatus.readFailed:
        fg = p.redDark;
        bg = p.redSoft;
        icon = Icons.refresh_rounded;
        break;
      case PillResultStatus.beforeSelect:
        fg = p.navy;
        bg = p.navySoft;
        icon = Icons.fact_check_outlined;
        break;
    }
    final label = pillResultStatusLabel(status, candidateCount: candidateCount);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 15, color: fg),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              label,
              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: fg, height: 1.25),
            ),
          ),
        ],
      ),
    );
  }
}

/// 하단 고정 고지문 — v2.24 문구 다이어트: 작은 회색 글씨 1줄
class DisclaimerBox extends StatelessWidget {
  const DisclaimerBox({super.key});

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1.5),
            child: Icon(Icons.info_outline_rounded, size: 13, color: p.ink3),
          ),
          const SizedBox(width: 5),
          Expanded(
            child: Text(
              resultDisclaimer,
              style: TextStyle(fontSize: 12, color: p.ink3, height: 1.35, fontWeight: FontWeight.w500),
            ),
          ),
        ],
      ),
    );
  }
}

/// 결과 건수 안내 1줄 (이모지 대신 돋보기 벡터 아이콘 + 텍스트)
class ResultCountLine extends StatelessWidget {
  final String text;

  const ResultCountLine({super.key, required this.text});

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 1),
          child: Icon(Icons.search_rounded, size: 15, color: p.ink2),
        ),
        const SizedBox(width: 5),
        Expanded(
          child: Text(
            text,
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: p.ink2),
          ),
        ),
      ],
    );
  }
}

/// 모양 · 색상 시각 표시 종류
enum PillVisualKind { none, shape, color }

/// 작은 섹션 제목 (선택: 앞에 붙는 Material 벡터 아이콘)
class SectionLabel extends StatelessWidget {
  final String text;
  final Widget? trailing;
  final IconData? icon;
  final Color? iconColor;

  const SectionLabel(this.text, {super.key, this.trailing, this.icon, this.iconColor});

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    return Row(
      children: [
        if (icon != null) ...[
          Icon(icon, size: 16, color: iconColor ?? p.ink2),
          const SizedBox(width: 5),
        ],
        Expanded(
          child: Text(
            text,
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w800,
              color: p.ink2,
              letterSpacing: -0.1,
            ),
          ),
        ),
        if (trailing != null) trailing!,
      ],
    );
  }
}

/// 각 탭 화면 상단 헤더 — Material 벡터 아이콘 + 제목 + 짧은 설명 (v3)
class ScreenHeader extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;

  const ScreenHeader({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
  });

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Icon(icon, size: 19, color: p.navy),
          const SizedBox(width: 7),
          Text(
            title,
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: p.ink, letterSpacing: -0.3),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              subtitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: p.ink3),
            ),
          ),
        ],
      ),
    );
  }
}

/// 약 모양 필터용 초소형 벡터 아이콘 (v3 — 모양 이모지 대체)
/// 원형 · 타원형 · 반원형 · 삼각형 · 사각형 · 마름모 · 장방형 · 오각형 · 육각형 · 팔각형 · 기타
class PillShapeIcon extends StatelessWidget {
  final String shape;
  final double size;
  final Color color;

  const PillShapeIcon({
    super.key,
    required this.shape,
    this.size = 14,
    this.color = const Color(0xFF334155),
  });

  @override
  Widget build(BuildContext context) {
    if (shape == '기타') {
      return SizedBox(
        width: size,
        height: size,
        child: Icon(Icons.more_horiz_rounded, size: size, color: color),
      );
    }
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(painter: _PillShapePainter(shape: shape, color: color)),
    );
  }
}

class _PillShapePainter extends CustomPainter {
  final String shape;
  final Color color;

  const _PillShapePainter({required this.shape, required this.color});

  void _polygon(Path path, Offset c, double r, int sides, double startAngle) {
    for (var i = 0; i < sides; i++) {
      final a = startAngle + i * (2 * math.pi / sides);
      final pt = Offset(c.dx + r * math.cos(a), c.dy + r * math.sin(a));
      if (i == 0) {
        path.moveTo(pt.dx, pt.dy);
      } else {
        path.lineTo(pt.dx, pt.dy);
      }
    }
    path.close();
  }

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final c = Offset(w / 2, h / 2);
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..strokeJoin = StrokeJoin.round
      ..isAntiAlias = true;
    final fill = Paint()
      ..color = color.withValues(alpha: 0.14)
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;

    final path = Path();
    switch (shape) {
      case '원형':
        path.addOval(Rect.fromCircle(center: c, radius: w * 0.42));
        break;
      case '타원형':
        path.addOval(Rect.fromCenter(center: c, width: w * 0.94, height: h * 0.62));
        break;
      case '반원형':
        final r = w * 0.42;
        path.moveTo(c.dx - r, c.dy + r * 0.62);
        path.lineTo(c.dx + r, c.dy + r * 0.62);
        path.arcToPoint(
          Offset(c.dx - r, c.dy + r * 0.62),
          radius: Radius.circular(r),
          clockwise: false,
        );
        path.close();
        break;
      case '삼각형':
        path.moveTo(c.dx, h * 0.10);
        path.lineTo(w * 0.90, h * 0.88);
        path.lineTo(w * 0.10, h * 0.88);
        path.close();
        break;
      case '사각형':
        path.addRRect(
          RRect.fromRectAndRadius(
            Rect.fromCenter(center: c, width: w * 0.78, height: h * 0.78),
            Radius.circular(w * 0.10),
          ),
        );
        break;
      case '마름모':
        path.moveTo(c.dx, h * 0.05);
        path.lineTo(w * 0.94, c.dy);
        path.lineTo(c.dx, h * 0.95);
        path.lineTo(w * 0.06, c.dy);
        path.close();
        break;
      case '장방형':
        path.addRRect(
          RRect.fromRectAndRadius(
            Rect.fromCenter(center: c, width: w * 0.94, height: h * 0.62),
            Radius.circular(h * 0.31),
          ),
        );
        break;
      case '오각형':
        _polygon(path, c, w * 0.46, 5, -math.pi / 2);
        break;
      case '육각형':
        _polygon(path, c, w * 0.46, 6, -math.pi / 2);
        break;
      case '팔각형':
        _polygon(path, c, w * 0.46, 8, math.pi / 8);
        break;
      default:
        path.addOval(Rect.fromCircle(center: c, radius: w * 0.42));
    }
    canvas.drawPath(path, fill);
    canvas.drawPath(path, stroke);
  }

  @override
  bool shouldRepaint(covariant _PillShapePainter oldDelegate) =>
      oldDelegate.shape != shape || oldDelegate.color != color;
}

/// 약 색상 이름 → 실제 스와치 색 (식약처 색상 분류 16종)
Color pillColorValue(String name) {
  switch (name) {
    case '하양':
      return const Color(0xFFFFFFFF);
    case '노랑':
      return const Color(0xFFFACC15);
    case '주황':
      return const Color(0xFFF97316);
    case '분홍':
      return const Color(0xFFF472B6);
    case '빨강':
      return const Color(0xFFDC2626);
    case '갈색':
      return const Color(0xFF92400E);
    case '연두':
      return const Color(0xFFA3E635);
    case '초록':
      return const Color(0xFF16A34A);
    case '청록':
      return const Color(0xFF14B8A6);
    case '파랑':
      return const Color(0xFF2563EB);
    case '남색':
      return const Color(0xFF1E3A8A);
    case '자주':
      return const Color(0xFFA21CAF);
    case '보라':
      return const Color(0xFF7C3AED);
    case '회색':
      return const Color(0xFF94A3B8);
    case '검정':
      return const Color(0xFF111827);
    case '투명':
      return const Color(0x00FFFFFF);
    default:
      return const Color(0xFF94A3B8);
  }
}

/// 약 색상 스와치 점 — 실제 색 + 대비되는 1px 테두리 (v3 — 색상 이모지 대체)
class ColorSwatchDot extends StatelessWidget {
  final String colorName;
  final double size;
  final bool isDark;

  const ColorSwatchDot({
    super.key,
    required this.colorName,
    this.size = 12,
    this.isDark = false,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _SwatchDotPainter(
          colorName: colorName,
          fill: pillColorValue(colorName),
          isDark: isDark,
        ),
      ),
    );
  }
}

class _SwatchDotPainter extends CustomPainter {
  final String colorName;
  final Color fill;
  final bool isDark;

  const _SwatchDotPainter({required this.colorName, required this.fill, required this.isDark});

  Color get _borderColor {
    if (colorName == '하양') return const Color(0xFFCBD5E1);
    if (colorName == '검정') return isDark ? const Color(0xFF475569) : const Color(0xFF334155);
    if (colorName == '투명') return isDark ? const Color(0xFF64748B) : const Color(0xFF94A3B8);
    return (isDark ? Colors.white : Colors.black).withValues(alpha: 0.35);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, size.height / 2);
    final r = size.width / 2 - 0.7;
    final isTransparent = colorName == '투명' || fill.a == 0;
    final border = Paint()
      ..color = _borderColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.1
      ..isAntiAlias = true;
    if (!isTransparent) {
      canvas.drawCircle(c, r, Paint()..color = fill..isAntiAlias = true);
    } else {
      canvas.drawCircle(c, r, Paint()..color = Colors.white.withValues(alpha: isDark ? 0.10 : 0.65)..isAntiAlias = true);
      // 투명 표시: 왼쪽 아래 → 오른쪽 위 대각선
      canvas.drawLine(
        Offset(c.dx - r * 0.62, c.dy + r * 0.62),
        Offset(c.dx + r * 0.62, c.dy - r * 0.62),
        border,
      );
    }
    canvas.drawCircle(c, r, border);
  }

  @override
  bool shouldRepaint(covariant _SwatchDotPainter oldDelegate) =>
      oldDelegate.colorName != colorName || oldDelegate.fill != fill || oldDelegate.isDark != isDark;
}

/// 결과 없음 / 빈 화면 안내 카드
class EmptyStateCard extends StatelessWidget {
  final IconData icon;
  final String title;
  final String message;

  const EmptyStateCard({
    super.key,
    required this.icon,
    required this.title,
    required this.message,
  });

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 26),
      decoration: appCardDecoration(p, radius: 20),
      child: Column(
        children: [
          Container(
            width: 46,
            height: 46,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: p.track, shape: BoxShape.circle),
            child: Icon(icon, color: p.ink3, size: 24),
          ),
          const SizedBox(height: 12),
          Text(
            title,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800, color: p.ink),
          ),
          const SizedBox(height: 5),
          Text(
            message,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12.5, color: p.ink2, height: 1.5),
          ),
        ],
      ),
    );
  }
}

/// 검색 예시 칩 — v8: 눌러도 아무 동작도 하지 않는 순수 읽기 전용 예시 표시.
/// InkWell · GestureDetector · onTap 없이 약품명만 보여 준다. 검색은 위 입력창에 직접 입력해 실행한다.
/// search_tab(낱알 1정)과 multi_scan_tab(다중 스캔)이 같은 위젯을 공유한다.
class ExampleChip extends StatelessWidget {
  final String label;

  const ExampleChip({super.key, required this.label});

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: p.track,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.medication_outlined, size: 14, color: p.ink3),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: p.ink3),
          ),
        ],
      ),
    );
  }
}
