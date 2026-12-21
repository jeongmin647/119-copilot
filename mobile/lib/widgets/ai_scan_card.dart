// 119 약물스캔 — AI 사진 스캔 카드 공용 위젯 (v2.14 A안 무테두리 · 단계별 진행 표시 · 사진 확대)
// · 낱알 1정 · 다중 스캔 · 처방전 탭이 함께 쓰는 [카메라 찍기] · [사진첩] · [AI 설정] 카드.
// · v2.14 A안: 중첩 테두리를 걷어내고 면 색감(p.surface + 은은한 그림자)으로 구분.
//   [카메라 찍기] 1개만 선명한 메인 블루 버튼, [사진첩]은 가벼운 고스트 버튼.
// · v2.14: 분석 중에는 단순 스피너 대신 시간 경과(0s / 1.5s / 3.5s)에 따라
//   '사진 전송 중' → 'AI 각인·외형 분석 중' → '25,551건 DB 대조 중' 단계 인디케이터를 보여 준다.
// · v2.14: 미리보기 썸네일을 탭하면 InteractiveViewer 핀치 줌 뷰어로 크게 본다.
// · 사진 선택/촬영 직후(분석 중 + 완료 후) 카드 안에 둥근 썸네일 미리보기(Key('ai-scan-preview-image'))를 보여 준다.
// · 키 규칙: '<prefix>-ai-scan-card' · '<prefix>-ai-camera' · '<prefix>-ai-gallery' · '<prefix>-ai-settings'
//             '<prefix>-ai-loading' · '<prefix>-ai-stage' · '<prefix>-ai-error' · '<prefix>-ai-error-settings'
//             '<prefix>-ai-preview' · '<prefix>-ai-preview-zoom' · 'ai-scan-preview-image' · '<prefix>-ai-preview-label'

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../core/app_theme.dart';
import 'ai_settings_sheet.dart';
import 'image_zoom_viewer.dart';

/// 분석 중 단계 진행 표시 — 0s / 1.5s / 3.5s 경과에 따라 단계가 바뀐다.
const List<String> aiScanStages = [
  '사진 전송 중',
  'AI 각인·외형 분석 중',
  '25,551건 DB 대조 중',
];

/// 각 단계가 시작되는 경과 시간(ms)
const List<int> aiScanStageStartMs = [0, 1500, 3500];

class AiScanCard extends StatelessWidget {
  /// 'search' | 'multi' | 'rx' — 위젯 키 접두어
  final String prefix;
  final String title;
  final String description;
  final IconData icon;

  /// true면 조금 더 큰 히어로 스타일 카드 (다중 스캔 탭 · 같은 무테두리 면 위에 강조)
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
    return Container(
      key: Key('$prefix-ai-scan-card'),
      padding: EdgeInsets.fromLTRB(16, hero ? 15 : 14, 16, 15),
      decoration: appCardDecoration(p, radius: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: hero ? 38 : 32,
                height: hero ? 38 : 32,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: p.navySoft,
                  borderRadius: BorderRadius.circular(hero ? 12 : 10),
                ),
                child: Icon(icon, size: hero ? 21 : 18, color: p.navy),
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
                            style: TextStyle(
                              fontSize: hero ? 15.5 : 14.5,
                              fontWeight: FontWeight.w800,
                              color: p.ink,
                              letterSpacing: -0.2,
                            ),
                          ),
                        ),
                        _settingsLink(context, p),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      description,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: p.ink2,
                        height: 1.45,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 13),
          Row(
            children: [
              Expanded(
                flex: 3,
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
                flex: 2,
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
          if (previewBytes != null) _previewBlock(context, p),
          if (statusLine != null) _statusText(p),
          if (busy) _busyBlock(p),
          if (error != null) _errorBox(context, p),
          if (footer != null) Padding(padding: const EdgeInsets.only(top: 10), child: footer!),
        ],
      ),
    );
  }

  Widget _settingsLink(BuildContext context, AppPalette p) {
    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(8),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: Key('$prefix-ai-settings'),
        onTap: () => showAiSettingsSheet(context),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.settings_outlined, size: 13, color: p.ink3),
              const SizedBox(width: 3),
              Text(
                'AI 설정',
                style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: p.ink3),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _statusText(AppPalette p) {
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
          color: p.ink3,
          height: 1.35,
        ),
      ),
    );
  }

  /// 둥근 가로 카드형 썸네일 미리보기 (높이 76 · 320px 폭에서도 넘치지 않음 · 탭하면 확대)
  Widget _previewBlock(BuildContext context, AppPalette p) {
    final bytes = previewBytes!;
    final custom = (previewLabel ?? '').trim();
    final label = custom.isEmpty ? '선택한 사진 미리보기' : custom;
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Container(
        key: Key('$prefix-ai-preview'),
        padding: const EdgeInsets.all(7),
        decoration: BoxDecoration(
          color: p.track,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(
          children: [
            GestureDetector(
              key: Key('$prefix-ai-preview-zoom'),
              behavior: HitTestBehavior.opaque,
              onTap: () => showPillImageZoomDialog(
                context,
                title: title,
                bytes: bytes,
                subtitle: 'AI로 전송한 사진 · 두 손가락으로 확대',
              ),
              child: Stack(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(10),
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
                        color: p.isDark ? const Color(0xFF111827) : p.surface,
                        alignment: Alignment.center,
                        child: Icon(Icons.image_outlined, size: 22, color: p.ink3),
                      ),
                    ),
                  ),
                  Positioned(
                    right: 5,
                    bottom: 5,
                    child: Container(
                      width: 22,
                      height: 22,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.55),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(Icons.zoom_in_rounded, size: 15, color: Colors.white),
                    ),
                  ),
                ],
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
                      Icon(Icons.photo_outlined, size: 13, color: p.ink3),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(
                          label,
                          key: Key('$prefix-ai-preview-label'),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: p.ink, height: 1.35),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    '탭해서 크게 보기 · 이 사진이 AI로 전송됩니다',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 10.8, fontWeight: FontWeight.w600, color: p.ink3, height: 1.3),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _busyBlock(AppPalette p) {
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: _AiStageIndicator(prefix: prefix, busyText: busyText),
    );
  }

  Widget _errorBox(BuildContext context, AppPalette p) {
    final fg = errorNeedsSettings ? p.amberFg : p.redDark;
    final bg = errorNeedsSettings ? p.amberSoft : p.redSoft;
    return Container(
      key: Key('$prefix-ai-error'),
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.fromLTRB(10, 8, 8, 8),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(12),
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
              color: p.surface.withValues(alpha: p.isDark ? 0.16 : 0.75),
              borderRadius: BorderRadius.circular(8),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                key: Key('$prefix-ai-error-settings'),
                onTap: () => showAiSettingsSheet(context),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
                  child: Text(
                    '설정 열기',
                    style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: fg),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// v2.14 — 분석 중 단계별 진행 표시 (사진 전송 중 → AI 각인·외형 분석 중 → 25,551건 DB 대조 중)
class _AiStageIndicator extends StatefulWidget {
  final String prefix;
  final String busyText;

  const _AiStageIndicator({required this.prefix, required this.busyText});

  @override
  State<_AiStageIndicator> createState() => _AiStageIndicatorState();
}

class _AiStageIndicatorState extends State<_AiStageIndicator> {
  Timer? _timer;
  int _elapsedMs = 0;
  int _stage = 0;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(milliseconds: 100), (_) {
      if (!mounted) return;
      _elapsedMs += 100;
      var next = 0;
      for (var i = 0; i < aiScanStageStartMs.length; i++) {
        if (_elapsedMs >= aiScanStageStartMs[i]) next = i;
      }
      if (next >= aiScanStages.length) next = aiScanStages.length - 1;
      if (next != _stage) {
        setState(() => _stage = next);
      }
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    return Container(
      key: Key('${widget.prefix}-ai-loading'),
      padding: const EdgeInsets.fromLTRB(11, 10, 11, 11),
      decoration: BoxDecoration(
        color: p.track,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(strokeWidth: 2.1, color: p.primary),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  widget.busyText,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: p.ink2),
                ),
              ),
              const SizedBox(width: 6),
              Text(
                '${_stage + 1} / ${aiScanStages.length}',
                style: TextStyle(fontSize: 10.8, fontWeight: FontWeight.w800, color: p.ink3),
              ),
            ],
          ),
          const SizedBox(height: 9),
          Row(
            children: [
              for (var i = 0; i < aiScanStages.length; i++)
                Expanded(
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 200),
                    height: 4,
                    margin: EdgeInsets.only(right: i == aiScanStages.length - 1 ? 0 : 4),
                    decoration: BoxDecoration(
                      color: i <= _stage ? p.primary : p.lineStrong.withValues(alpha: p.isDark ? 0.45 : 0.6),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            aiScanStages[_stage],
            key: Key('${widget.prefix}-ai-stage'),
            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: p.ink, height: 1.3),
          ),
        ],
      ),
    );
  }
}

/// AI 스캔 카드의 [카메라 찍기] · [사진첩] 버튼 (높이 46 · 320px 폭에서도 넘치지 않음)
/// v2.14 A안: primary만 선명한 메인 블루 · 그 외는 투명 고스트 버튼.
class AiActionButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool primary;
  final VoidCallback? onTap;

  const AiActionButton({
    super.key,
    required this.icon,
    required this.label,
    this.primary = false,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    final disabled = onTap == null;
    final Color bg;
    final Color fg;
    if (primary) {
      bg = disabled ? p.lineStrong : p.primary;
      fg = Colors.white;
    } else {
      bg = Colors.transparent;
      fg = disabled ? p.ink3 : p.ink2;
    }
    return Semantics(
      button: true,
      label: label,
      child: Material(
        color: bg,
        borderRadius: BorderRadius.circular(12),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: SizedBox(
            height: 46,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: Center(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(icon, size: 17, color: fg),
                    const SizedBox(width: 5),
                    Flexible(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: primary ? 13.5 : 13,
                          fontWeight: primary ? FontWeight.w800 : FontWeight.w700,
                          color: fg,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// AI 결과 요약 1줄 배너 (낱알 1정 카드 footer 등) — 무테두리 소프트 박스
class AiResultLine extends StatelessWidget {
  final String text;
  final String? detail;
  final bool warning;

  const AiResultLine({super.key, required this.text, this.detail, this.warning = false});

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    final bg = warning ? p.amberSoft : p.greenSoft;
    final fg = warning ? p.amberFg : p.greenFg;
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(12),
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
