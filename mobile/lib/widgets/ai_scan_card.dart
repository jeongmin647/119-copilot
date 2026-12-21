// 119 약물스캔 — AI 사진 스캔 카드 공용 위젯 (v2.11 · 2단계)
// · 낱알 1정 · 다중 스캔 · 처방전 탭이 함께 쓰는 [카메라 찍기] · [사진첩] · [AI 설정] 카드.
// · hero == true: 다중 스캔용 다크 그라데이션 카드 / false: 컴팩트한 밝은 안내 카드.
// · 사진 선택/촬영 직후(분석 중 + 완료 후) 카드 안에 둥근 썸네일 미리보기(Key('ai-scan-preview-image'))를 보여 준다.
// · 판독 중 로딩(스피너 + 문구), 설정 미비·오류 배너([설정 열기] 버튼), 결과 요약(footer)을 표시한다.
// · 키 규칙: '<prefix>-ai-scan-card' · '<prefix>-ai-camera' · '<prefix>-ai-gallery' · '<prefix>-ai-settings'
//             '<prefix>-ai-loading' · '<prefix>-ai-error' · '<prefix>-ai-error-settings'
//             '<prefix>-ai-preview' · 'ai-scan-preview-image' · '<prefix>-ai-preview-label'

import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../core/app_theme.dart';
import 'ai_settings_sheet.dart';

class AiScanCard extends StatelessWidget {
  /// 'search' | 'multi' | 'rx' — 위젯 키 접두어
  final String prefix;
  final String title;
  final String description;
  final IconData icon;

  /// true면 다크 그라데이션 히어로 카드 (다중 스캔 탭)
  final bool hero;

  final bool busy;
  final String busyText;

  /// 오류 · 설정 미비 안내 문구 (없으면 null)
  final String? error;
  final bool errorNeedsSettings;
  final VoidCallback onCamera;
  final VoidCallback onGallery;

  /// 현재 AI 설정 요약 1줄 (예: 'AI: 외부망 · Gemini API · gemini-3.5-flash-lite · 키 설정됨')
  final String? statusLine;

  /// 사진 선택/촬영 직후 카드 안에 보여 주는 미리보기 이미지 (없으면 미리보기 숨김)
  final Uint8List? previewBytes;

  /// 미리보기 옆 짧은 설명 (없으면 '선택한 사진 미리보기')
  final String? previewLabel;

  /// 카드 안 아래쪽에 붙는 결과 요약 등 (없으면 null)
  final Widget? footer;

  const AiScanCard({
    super.key,
    required this.prefix,
    required this.title,
    required this.description,
    required this.icon,
    this.hero = false,
    this.busy = false,
    this.busyText = 'AI가 사진을 읽는 중…',
    this.error,
    this.errorNeedsSettings = false,
    required this.onCamera,
    required this.onGallery,
    this.statusLine,
    this.previewBytes,
    this.previewLabel,
    this.footer,
  });

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    if (hero) return _buildHero(context, p);
    return _buildLight(context, p);
  }

  Widget _settingsLink(BuildContext context, AppPalette p, {required bool onDark}) {
    final color = onDark ? Colors.white.withValues(alpha: 0.92) : p.navy;
    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(8),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: Key('$prefix-ai-settings'),
        onTap: () => showAiSettingsSheet(context),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.settings_outlined, size: 13, color: color),
              const SizedBox(width: 3),
              Text(
                'AI 설정',
                style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: color),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _statusText(AppPalette p, {required bool onDark}) {
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Text(
        statusLine ?? '',
        key: Key('$prefix-ai-status'),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 10.8,
          fontWeight: FontWeight.w600,
          color: onDark ? Colors.white.withValues(alpha: 0.68) : p.ink3,
          height: 1.35,
        ),
      ),
    );
  }

  /// 둥근 가로 카드형 썸네일 미리보기 (높이 76 · 320px 폭에서도 넘치지 않음)
  Widget _previewBlock(AppPalette p, {required bool onDark}) {
    final bytes = previewBytes!;
    final custom = (previewLabel ?? '').trim();
    final label = custom.isEmpty ? '선택한 사진 미리보기' : custom;
    final fg = onDark ? Colors.white : p.ink;
    final sub = onDark ? Colors.white.withValues(alpha: 0.72) : p.ink3;
    final bg = onDark ? Colors.black.withValues(alpha: 0.26) : p.surface;
    final border = onDark ? Colors.white.withValues(alpha: 0.22) : p.line;
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Container(
        key: Key('$prefix-ai-preview'),
        padding: const EdgeInsets.all(6),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: border, width: 1),
        ),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(9),
              child: Image.memory(
                bytes,
                key: const Key('ai-scan-preview-image'),
                width: 96,
                height: 76,
                fit: BoxFit.cover,
                gaplessPlayback: true,
                errorBuilder: (context, error, stackTrace) => Container(
                  width: 96,
                  height: 76,
                  color: onDark ? Colors.black.withValues(alpha: 0.32) : p.track,
                  alignment: Alignment.center,
                  child: Icon(Icons.image_outlined, size: 22, color: sub),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Icon(Icons.photo_outlined, size: 13, color: sub),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(
                          label,
                          key: Key('$prefix-ai-preview-label'),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: fg, height: 1.35),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    '이 사진이 AI로 전송됩니다',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 10.8, fontWeight: FontWeight.w600, color: sub, height: 1.3),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _busyRow(AppPalette p, {required bool onDark}) {
    final color = onDark ? Colors.white : p.navy;
    return Padding(
      padding: const EdgeInsets.only(top: 9),
      child: Row(
        children: [
          SizedBox(
            key: Key('$prefix-ai-loading'),
            width: 15,
            height: 15,
            child: CircularProgressIndicator(strokeWidth: 2.2, color: color),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              busyText,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w800,
                color: color,
                height: 1.35,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _errorBox(BuildContext context, AppPalette p, {required bool onDark}) {
    final fg = onDark ? Colors.white : (errorNeedsSettings ? p.amberFg : p.redDark);
    final bg = onDark ? Colors.black.withValues(alpha: 0.28) : (errorNeedsSettings ? p.amberSoft : p.redSoft);
    final border = onDark ? Colors.white.withValues(alpha: 0.28) : (errorNeedsSettings ? p.amberBorder : p.redBorder);
    return Container(
      key: Key('$prefix-ai-error'),
      margin: const EdgeInsets.only(top: 9),
      padding: const EdgeInsets.fromLTRB(10, 8, 8, 8),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: border, width: 1),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Icon(errorNeedsSettings ? Icons.tune_rounded : Icons.error_outline_rounded, size: 16, color: fg),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              error ?? '',
              style: TextStyle(fontSize: 11.8, fontWeight: FontWeight.w700, color: fg, height: 1.4),
            ),
          ),
          if (errorNeedsSettings) ...[
            const SizedBox(width: 4),
            Material(
              color: onDark ? Colors.white.withValues(alpha: 0.18) : p.surface,
              borderRadius: BorderRadius.circular(8),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                key: Key('$prefix-ai-error-settings'),
                onTap: () => showAiSettingsSheet(context),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
                  child: Text(
                    '설정 열기',
                    style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: onDark ? Colors.white : p.amberFg),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildLight(BuildContext context, AppPalette p) {
    return Container(
      key: Key('$prefix-ai-scan-card'),
      padding: const EdgeInsets.fromLTRB(12, 9, 12, 11),
      decoration: BoxDecoration(
        color: p.navySoft,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: p.navyBorder, width: 1),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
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
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 12.8, fontWeight: FontWeight.w800, color: p.ink),
                          ),
                        ),
                        _settingsLink(context, p, onDark: false),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      description,
                      style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w500, color: p.ink2, height: 1.45),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: AiActionButton(
                  key: Key('$prefix-ai-camera'),
                  icon: Icons.photo_camera_outlined,
                  label: '카메라 찍기',
                  primary: true,
                  onTap: busy ? null : onCamera,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: AiActionButton(
                  key: Key('$prefix-ai-gallery'),
                  icon: Icons.photo_library_outlined,
                  label: '사진첩',
                  primary: false,
                  onTap: busy ? null : onGallery,
                ),
              ),
            ],
          ),
          if (previewBytes != null) _previewBlock(p, onDark: false),
          if (statusLine != null) _statusText(p, onDark: false),
          if (busy) _busyRow(p, onDark: false),
          if (error != null) _errorBox(context, p, onDark: false),
          if (footer != null) Padding(padding: const EdgeInsets.only(top: 9), child: footer!),
        ],
      ),
    );
  }

  Widget _buildHero(BuildContext context, AppPalette p) {
    return Container(
      key: Key('$prefix-ai-scan-card'),
      padding: const EdgeInsets.fromLTRB(15, 13, 15, 15),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        gradient: const LinearGradient(
          colors: [Color(0xFF0F172A), AppColors.navy],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        boxShadow: [
          BoxShadow(
            color: AppColors.navy.withValues(alpha: 0.22),
            blurRadius: 16,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 40,
                height: 40,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(icon, color: Colors.white, size: 22),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800, color: Colors.white),
                          ),
                        ),
                        _settingsLink(context, p, onDark: true),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      description,
                      style: TextStyle(
                        fontSize: 11.8,
                        fontWeight: FontWeight.w500,
                        color: Colors.white.withValues(alpha: 0.8),
                        height: 1.45,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: AiActionButton(
                  key: Key('$prefix-ai-camera'),
                  icon: Icons.photo_camera_outlined,
                  label: '카메라 찍기',
                  primary: true,
                  onDark: true,
                  onTap: busy ? null : onCamera,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: AiActionButton(
                  key: Key('$prefix-ai-gallery'),
                  icon: Icons.photo_library_outlined,
                  label: '사진첩',
                  primary: false,
                  onDark: true,
                  onTap: busy ? null : onGallery,
                ),
              ),
            ],
          ),
          if (previewBytes != null) _previewBlock(p, onDark: true),
          if (statusLine != null) _statusText(p, onDark: true),
          if (busy) _busyRow(p, onDark: true),
          if (error != null) _errorBox(context, p, onDark: true),
          if (footer != null) Padding(padding: const EdgeInsets.only(top: 9), child: footer!),
        ],
      ),
    );
  }
}

/// AI 스캔 카드의 [카메라 찍기] · [사진첩] 컴팩트 버튼 (높이 40 · 320px 폭에서도 넘치지 않음)
class AiActionButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool primary;
  final bool onDark;
  final VoidCallback? onTap;

  const AiActionButton({
    super.key,
    required this.icon,
    required this.label,
    this.primary = false,
    this.onDark = false,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    final disabled = onTap == null;
    late final Color bg;
    late final Color fg;
    late final Color border;
    if (onDark) {
      bg = primary ? (disabled ? Colors.white.withValues(alpha: 0.35) : Colors.white) : Colors.transparent;
      fg = primary ? AppColors.navy : Colors.white.withValues(alpha: disabled ? 0.5 : 1);
      border = primary ? Colors.transparent : Colors.white.withValues(alpha: disabled ? 0.2 : 0.55);
    } else {
      bg = primary ? (disabled ? p.lineStrong : p.primary) : p.surface;
      fg = primary ? Colors.white : (disabled ? p.ink3 : p.ink);
      border = primary ? Colors.transparent : (disabled ? p.line : p.lineStrong);
    }
    return Material(
      color: bg,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(11),
        side: BorderSide(color: border, width: 1.1),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: SizedBox(
          height: 40,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Center(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, size: 16, color: fg),
                  const SizedBox(width: 5),
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: fg),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// AI 결과 요약 1줄 배너 (낱알 1정 카드 footer 등) — 초록 소프트 박스
class AiResultLine extends StatelessWidget {
  final String text;
  final String? detail;
  final bool warning;

  const AiResultLine({super.key, required this.text, this.detail, this.warning = false});

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    final bg = warning ? p.amberSoft : p.greenSoft;
    final border = warning ? p.amberBorder : p.greenBorder;
    final fg = warning ? p.amberFg : p.greenFg;
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: border, width: 1),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(warning ? Icons.info_outline_rounded : Icons.fact_check_outlined, size: 15, color: fg),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  text,
                  style: TextStyle(fontSize: 11.8, fontWeight: FontWeight.w800, color: fg, height: 1.4),
                ),
                if (detail != null && detail!.trim().isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    detail!.trim(),
                    style: TextStyle(fontSize: 11.2, fontWeight: FontWeight.w600, color: fg, height: 1.4),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
