// 119 약물스캔 — AI 사진 스캔 카드 공용 위젯 (v2.21: AI 오인식 자동 보정 배지 · v2.20: 낱알 1정 뒷면 사진 선택 첨부 · 다중 스캔 앞면/뒷면 2슬롯 카드)
// · v2.26 촬영 가이드: prefix별 문구·아이콘 분리(낱알 1정=약 아이콘·약 문구 / 다중 스캔=약포지 문구 / 처방전=영수증 아이콘·처방전 문구) 및
//   헤더 Row 바깥(카드 전체 너비)으로 꺼내 가운데 정렬(좌측 헤더 아이콘만큼 오른쪽으로 밀리던 문제 수정).
// · v2.25 촬영 가이드: 4모서리 뷰파인더 괄호 + 가운데 약 아이콘 + 아래 1줄 안내를 가로 전체 너비에서 가운데 정렬(v2.24 점선 프레임의 좌측 찌그러짐 수정).
// · v2.21: AiAutoCorrectionBanner — AI가 읽은 각인으로 DB 0건 → 혼동 문자 1글자 치환 자동 재검색으로 찾은 경우,
//   결과 카드 상단에 '오인식 자동 보정: NVR → HVR' 배지 표시(이모지 대신 벡터 아이콘).
// · 낱알 1정 · 다중 스캔 · 처방전 탭이 함께 쓰는 [카메라 찍기] · [사진첩] 카드.
// · v2.20: 낱알 1정 카드는 기본 1장 그대로 + '+ 뒷면 사진 추가 (선택)' 버튼으로 원할 때만 뒷면 사진을 1장 더 첨부해
//   2장(앞면+뒷면)으로 AI 판독할 수 있다. 두 장이 모두 있으면 '앞면 + 뒷면 2장으로 정확도 높여서 판독합니다' 안내 표시.
// · v2.20: 다중 스캔 전용 AiMultiSlotScanCard — '앞면 사진' / '뒷면 사진' 2개 슬롯(카메라·사진첩 · 썸네일 · 개별 삭제/재촬영),
//   1장만 있어도 [AI 스캔] 활성화, 2장 모두 있으면 2장 동시 판독 안내 표시.
// · v2.19: 카드 우상단 [AI 설정] 링크를 숨겼다(로고 10회 터치로 열림). 미설정 안내 배너의 [설정 열기]는 유지.
// · v2.14 A안: 중첩 테두리를 걷어내고 면 색감(p.surface + 은은한 그림자)으로 구분.
//   [카메라 찍기] 1개만 선명한 메인 블루 버튼, [사진첩]은 가벼운 고스트 버튼.
// · v2.14: 분석 중에는 단순 스피너 대신 시간 경과(0s / 1.5s / 3.5s)에 따라
//   '사진 전송 중' → 'AI 각인·외형 분석 중' → '25,551건 DB 대조 중' 단계 인디케이터를 보여 준다.
// · v2.14: 미리보기 썸네일을 탭하면 InteractiveViewer 핀치 줌 뷰어로 크게 본다.
// · 사진 선택/촬영 직후(분석 중 + 완료 후) 카드 안에 둥근 썸네일 미리보기(Key('ai-scan-preview-image'))를 보여 준다.
// · 키 규칙: '<prefix>-ai-scan-card' · '<prefix>-ai-camera' · '<prefix>-ai-gallery'
//             '<prefix>-ai-loading' · '<prefix>-ai-stage' · '<prefix>-ai-error' · '<prefix>-ai-error-settings'
//             '<prefix>-ai-preview' · '<prefix>-ai-preview-zoom' · 'ai-scan-preview-image' · '<prefix>-ai-preview-label'
//             v2.20 낱알 1정 뒷면: '<prefix>-ai-add-back' · '<prefix>-ai-back-options' · '<prefix>-ai-back-camera' ·
//             '<prefix>-ai-back-gallery' · '<prefix>-ai-back-preview' · '<prefix>-ai-back-image' · '<prefix>-ai-back-remove' ·
//             '<prefix>-ai-two-hint'
//             v2.20 다중 스캔 2슬롯: '<prefix>-ai-slot-front' · '<prefix>-ai-slot-back' · '<prefix>-ai-front-camera' ·
//             '<prefix>-ai-front-gallery' · '<prefix>-ai-front-image' · '<prefix>-ai-front-remove' ·
//             '<prefix>-ai-back-camera' · '<prefix>-ai-back-gallery' · '<prefix>-ai-back-image' · '<prefix>-ai-back-remove' ·
//             '<prefix>-ai-run' · '<prefix>-ai-two-hint'

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../core/ai_db_match.dart';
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

/// v2.24 — 촬영 안내 1줄 (문구 다이어트: 알약을 화면 가로 절반 이상 + 각인에 초점)
/// v2.26 — prefix별 문구·아이콘 분리: 낱알 1정(search) · 다중 스캔(multi) · 처방전(rx)
const String aiPhotoTipLine = '알약을 가로 절반 이상 차게 · 각인에 초점';
const String aiMultiPhotoTipLine = '약포지·알약이 잘 보이게 정면 촬영 · 겹치지 않게';
const String aiRxPhotoTipLine = '처방전·약봉투 글씨가 또렷하게 · 상단 자동 가림';

/// v2.26 — prefix별 촬영 안내 1줄 문구
String aiCaptureTipLine(String prefix) {
  switch (prefix) {
    case 'rx':
      return aiRxPhotoTipLine;
    case 'multi':
      return aiMultiPhotoTipLine;
    default:
      return aiPhotoTipLine;
  }
}

/// v2.26 — prefix별 촬영 가이드 가운데 아이콘 (처방전은 영수증 아이콘)
IconData aiCaptureGuideIcon(String prefix) =>
    prefix == 'rx' ? Icons.receipt_long_rounded : Icons.medication_rounded;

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

  /// v2.20 — 낱알 1정: 선택으로 추가한 뒷면 사진 바이트 (없으면 null)
  final Uint8List? backBytes;

  /// v2.20 — '+ 뒷면 사진 추가 (선택)' 버튼 콜백 (null이면 버튼 숨김 — 처방전 탭 등)
  final VoidCallback? onAddBackToggle;

  /// v2.20 — 뒷면 사진 소스(카메라·사진첩) 선택 펼침 여부
  final bool backOptionsExpanded;

  /// v2.20 — 뒷면 사진 촬영 · 선택 · 삭제 · 재선택 콜백
  final VoidCallback? onBackCamera;
  final VoidCallback? onBackGallery;
  final VoidCallback? onBackRemove;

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
    this.backBytes,
    this.onAddBackToggle,
    this.backOptionsExpanded = false,
    this.onBackCamera,
    this.onBackGallery,
    this.onBackRemove,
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
          const SizedBox(height: 10),
          _CaptureGuideOverlay(prefix: prefix, compact: previewBytes != null),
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
          if (onAddBackToggle != null || backBytes != null) _backSection(context, p),
          if (previewBytes != null && backBytes != null) _TwoPhotoHint(prefix: prefix),
          if (statusLine != null) _statusText(p),
          if (busy) _busyBlock(p),
          if (error != null)
            _AiErrorBox(prefix: prefix, error: error, errorNeedsSettings: errorNeedsSettings),
          if (footer != null) Padding(padding: const EdgeInsets.only(top: 10), child: footer!),
        ],
      ),
    );
  }

  /// v2.20 — 낱알 1정 선택 첨부 뒷면 사진 영역
  /// · 뒷면이 없으면 '+ 뒷면 사진 추가 (선택)' 버튼 → 탭하면 [뒷면 카메라] · [뒷면 사진첩] 펼침
  /// · 뒷면이 있으면 썸네일(탭 확대) + [재촬영] · [사진첩] · [삭제]
  Widget _backSection(BuildContext context, AppPalette p) {
    final back = backBytes;
    if (back == null) {
      if (backOptionsExpanded) {
        return Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Container(
            key: Key('$prefix-ai-back-options'),
            padding: const EdgeInsets.fromLTRB(10, 9, 10, 10),
            decoration: BoxDecoration(
              color: p.track,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  '뒷면 사진 추가 (선택) · 앞·뒤 2장으로 정확도를 높입니다',
                  style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: p.navy, height: 1.35),
                ),
                const SizedBox(height: 7),
                Row(
                  children: [
                    Expanded(
                      child: _CompactActionButton(
                        key: Key('$prefix-ai-back-camera'),
                        icon: Icons.photo_camera_outlined,
                        label: '뒷면 카메라',
                        primary: true,
                        onTap: busy ? null : onBackCamera,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: _CompactActionButton(
                        key: Key('$prefix-ai-back-gallery'),
                        icon: Icons.photo_library_outlined,
                        label: '뒷면 사진첩',
                        primary: false,
                        onTap: busy ? null : onBackGallery,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      }
      return Padding(
        padding: const EdgeInsets.only(top: 10),
        child: _AddBackButton(
          key: Key('$prefix-ai-add-back'),
          onTap: busy ? null : onAddBackToggle,
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Container(
        key: Key('$prefix-ai-back-preview'),
        padding: const EdgeInsets.all(7),
        decoration: BoxDecoration(
          color: p.track,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(
          children: [
            _Thumb(
              context: context,
              bytes: back,
              imageKey: Key('$prefix-ai-back-image'),
              zoomKey: Key('$prefix-ai-back-preview-zoom'),
              dialogTitle: '$title · 뒷면 사진',
              dialogSubtitle: '뒷면 사진 (선택) · 두 손가락으로 확대',
              width: 64,
              height: 56,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '뒷면 사진 · 선택',
                    style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: p.ink, height: 1.35),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(
                        child: _CompactActionButton(
                          key: Key('$prefix-ai-back-camera'),
                          icon: Icons.photo_camera_outlined,
                          label: '재촬영',
                          primary: false,
                          onTap: busy ? null : onBackCamera,
                        ),
                      ),
                      const SizedBox(width: 5),
                      Expanded(
                        child: _CompactActionButton(
                          key: Key('$prefix-ai-back-gallery'),
                          icon: Icons.photo_library_outlined,
                          label: '사진첩',
                          primary: false,
                          onTap: busy ? null : onBackGallery,
                        ),
                      ),
                      const SizedBox(width: 5),
                      _CompactActionButton(
                        key: Key('$prefix-ai-back-remove'),
                        icon: Icons.close_rounded,
                        label: '삭제',
                        primary: false,
                        danger: true,
                        onTap: busy ? null : onBackRemove,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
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
}

/// v2.25 — 촬영 가이드 (사진 선택/촬영 전): 가운데 정렬 4모서리 뷰파인더 괄호 + 가운데 아이콘 + 아래 1줄 안내
/// · v2.26: prefix별 문구·아이콘(처방전은 영수증 아이콘·처방전 문구) · 카드 전체 너비 가운데 정렬.
/// · v2.11 처방전 탭의 뷰파인더 스타일을 낱알 1정 · 다중 스캔 공용 카드에 맞게 가운데 정렬로 적용.
/// · 기기 기본 카메라를 쓰므로 앱 안 미리보기 대신 안내 영역에 뷰파인더 픽토그램을 그린다 (camera 패키지 미도입).
class _CaptureGuideOverlay extends StatelessWidget {
  final String prefix;
  final bool compact;

  const _CaptureGuideOverlay({required this.prefix, required this.compact});

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    final tip = aiCaptureTipLine(prefix);
    final guideIcon = aiCaptureGuideIcon(prefix);
    if (compact) {
      return SizedBox(
        key: Key('$prefix-ai-photo-tip'),
        width: double.infinity,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(guideIcon, size: 13, color: p.navy),
            const SizedBox(width: 4),
            Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.center,
                child: Text(
                  tip,
                  maxLines: 1,
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 11.2, fontWeight: FontWeight.w700, color: p.navy, height: 1.35),
                ),
              ),
            ),
          ],
        ),
      );
    }
    final bracketColor = p.navy.withValues(alpha: p.isDark ? 0.88 : 0.68);
    return Container(
      key: Key('$prefix-ai-guide'),
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 10),
      decoration: BoxDecoration(
        color: p.navySoft,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Center(
            child: SizedBox(
              key: Key('$prefix-ai-guide-circle'),
              width: 64,
              height: 64,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  Positioned.fill(
                    child: CustomPaint(
                      key: Key('$prefix-ai-guide-frame'),
                      painter: _ViewfinderGuidePainter(color: bracketColor),
                    ),
                  ),
                  Container(
                    width: 34,
                    height: 34,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: p.navy.withValues(alpha: p.isDark ? 0.16 : 0.12),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(guideIcon, size: 20, color: p.navy),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 6),
          Row(
            key: Key('$prefix-ai-photo-tip'),
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.center_focus_strong_outlined, size: 12, color: p.navy),
              const SizedBox(width: 4),
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.center,
                  child: Text(
                    tip,
                    maxLines: 1,
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 11.2, fontWeight: FontWeight.w700, color: p.navy, height: 1.2),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// v2.25 — 가운데 정렬 뷰파인더 4모서리 괄호 (둥근 모서리 · 가로/세로 정사각형 프레임)
class _ViewfinderGuidePainter extends CustomPainter {
  final Color color;

  const _ViewfinderGuidePainter({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final side = size.shortestSide;
    final inset = side * 0.045;
    final arm = side * 0.27;
    final radius = arm * 0.42;
    final l = inset;
    final t = inset;
    final r = size.width - inset;
    final b = size.height - inset;

    // 좌상단
    canvas.drawPath(
      Path()
        ..moveTo(l, t + arm)
        ..lineTo(l, t + radius)
        ..arcToPoint(Offset(l + radius, t), radius: Radius.circular(radius))
        ..lineTo(l + arm, t),
      paint,
    );
    // 우상단
    canvas.drawPath(
      Path()
        ..moveTo(r - arm, t)
        ..lineTo(r - radius, t)
        ..arcToPoint(Offset(r, t + radius), radius: Radius.circular(radius))
        ..lineTo(r, t + arm),
      paint,
    );
    // 좌하단
    canvas.drawPath(
      Path()
        ..moveTo(l, b - arm)
        ..lineTo(l, b - radius)
        ..arcToPoint(Offset(l + radius, b), radius: Radius.circular(radius), clockwise: false)
        ..lineTo(l + arm, b),
      paint,
    );
    // 우하단
    canvas.drawPath(
      Path()
        ..moveTo(r - arm, b)
        ..lineTo(r - radius, b)
        ..arcToPoint(Offset(r, b - radius), radius: Radius.circular(radius), clockwise: false)
        ..lineTo(r, b - arm),
      paint,
    );
  }

  @override
  bool shouldRepaint(covariant _ViewfinderGuidePainter oldDelegate) => oldDelegate.color != color;
}

/// v2.25 — 온디바이스 OCR 교차검증 불일치 주황(amber) 경고
/// · 예: '기기 판독: NVR / AI 판독: HVR' (경고 표시 전용 · 검색 조건에는 쓰지 않음)
class AiOcrWarningBanner extends StatelessWidget {
  final String warning;

  const AiOcrWarningBanner({super.key, required this.warning});

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 7, 10, 7),
      decoration: BoxDecoration(
        color: p.amberSoft,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Icon(Icons.compare_arrows_rounded, size: 15, color: p.amberFg),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              warning,
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: p.amberFg, height: 1.3),
            ),
          ),
        ],
      ),
    );
  }
}

/// v2.20 — 두 장(앞면 + 뒷면)이 모두 첨부되었을 때 표시하는 안내 문구
class _TwoPhotoHint extends StatelessWidget {
  final String prefix;

  const _TwoPhotoHint({required this.prefix});

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    return Container(
      key: Key('$prefix-ai-two-hint'),
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
      decoration: BoxDecoration(
        color: p.greenSoft,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Icon(Icons.check_circle_outline_rounded, size: 15, color: p.greenFg),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              '앞면 + 뒷면 2장으로 정확도 높여서 판독합니다',
              style: TextStyle(fontSize: 11.8, fontWeight: FontWeight.w800, color: p.greenFg, height: 1.35),
            ),
          ),
        ],
      ),
    );
  }
}

/// v2.20 — 미리보기 썸네일 (탭하면 핀치 줌 뷰어로 확대)
class _Thumb extends StatelessWidget {
  final BuildContext context;
  final Uint8List bytes;
  final Key imageKey;
  final Key zoomKey;
  final String dialogTitle;
  final String dialogSubtitle;
  final double width;
  final double height;

  const _Thumb({
    required this.context,
    required this.bytes,
    required this.imageKey,
    required this.zoomKey,
    required this.dialogTitle,
    required this.dialogSubtitle,
    required this.width,
    required this.height,
  });

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    return GestureDetector(
      key: zoomKey,
      behavior: HitTestBehavior.opaque,
      onTap: () => showPillImageZoomDialog(
        context,
        title: dialogTitle,
        bytes: bytes,
        subtitle: dialogSubtitle,
      ),
      child: Stack(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: Image.memory(
              bytes,
              key: imageKey,
              width: width,
              height: height,
              fit: BoxFit.cover,
              gaplessPlayback: true,
              errorBuilder: (context, error, stackTrace) => Container(
                width: width,
                height: height,
                color: p.isDark ? const Color(0xFF111827) : p.surface,
                alignment: Alignment.center,
                child: Icon(Icons.image_outlined, size: 20, color: p.ink3),
              ),
            ),
          ),
          Positioned(
            right: 4,
            bottom: 4,
            child: Container(
              width: 19,
              height: 19,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.55),
                shape: BoxShape.circle,
              ),
              child: const Icon(Icons.zoom_in_rounded, size: 13, color: Colors.white),
            ),
          ),
        ],
      ),
    );
  }
}

/// v2.20 — '+ 뒷면 사진 추가 (선택)' 버튼
class _AddBackButton extends StatelessWidget {
  final VoidCallback? onTap;

  const _AddBackButton({super.key, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    final enabled = onTap != null;
    return Material(
      color: p.track,
      borderRadius: BorderRadius.circular(11),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: SizedBox(
          height: 38,
          child: Center(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.add_photo_alternate_outlined, size: 16, color: enabled ? p.navy : p.ink3),
                const SizedBox(width: 5),
                Flexible(
                  child: Text(
                    '+ 뒷면 사진 추가 (선택)',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.2,
                      fontWeight: FontWeight.w800,
                      color: enabled ? p.navy : p.ink3,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// v2.20 — 슬롯 안 작은 버튼 (재촬영 · 사진첩 · 삭제)
class _CompactActionButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool primary;
  final bool danger;
  final VoidCallback? onTap;

  const _CompactActionButton({
    super.key,
    required this.icon,
    required this.label,
    this.primary = false,
    this.danger = false,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    final disabled = onTap == null;
    final Color bg;
    final Color fg;
    if (primary) {
      bg = disabled ? p.lineStrong : p.navySoft;
      fg = disabled ? p.ink3 : p.navy;
    } else if (danger) {
      bg = disabled ? p.lineStrong : p.redSoft;
      fg = disabled ? p.ink3 : p.redDark;
    } else {
      bg = p.surface.withValues(alpha: p.isDark ? 0.6 : 0.9);
      fg = disabled ? p.ink3 : p.ink2;
    }
    return Semantics(
      button: true,
      label: label,
      child: Material(
        color: bg,
        borderRadius: BorderRadius.circular(9),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: SizedBox(
            height: 32,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Center(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(icon, size: 14, color: fg),
                    const SizedBox(width: 3),
                    Flexible(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 11.2, fontWeight: FontWeight.w800, color: fg),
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

/// v2.20 — AI 스캔 오류 · 설정 미비 안내 배너 (공용)
class _AiErrorBox extends StatelessWidget {
  final String prefix;
  final String? error;
  final bool errorNeedsSettings;

  const _AiErrorBox({required this.prefix, required this.error, required this.errorNeedsSettings});

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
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

/// v2.20 — 다중 스캔 전용 AI 스캔 카드 (앞면 사진 · 뒷면 사진 2슬롯)
/// · 1장만 올려도 [AI 스캔] 활성화 · 2장 모두 올리면 '앞면 + 뒷면 2장으로 정확도 높여서 판독합니다' 안내
/// · 각 슬롯: 카메라 · 사진첩 선택, 썸네일 미리보기(탭 확대), 개별 삭제 · 재촬영
class AiMultiSlotScanCard extends StatelessWidget {
  final String prefix;
  final String title;
  final String description;
  final IconData icon;
  final bool hero;
  final bool busy;
  final String busyText;
  final String? error;
  final bool errorNeedsSettings;
  final String? statusLine;
  final Uint8List? frontBytes;
  final Uint8List? backBytes;
  final VoidCallback onFrontCamera;
  final VoidCallback onFrontGallery;
  final VoidCallback onBackCamera;
  final VoidCallback onBackGallery;
  final VoidCallback? onRemoveFront;
  final VoidCallback? onRemoveBack;
  final VoidCallback? onRunScan;

  const AiMultiSlotScanCard({
    super.key,
    required this.prefix,
    required this.title,
    required this.description,
    required this.icon,
    this.hero = false,
    this.busy = false,
    this.busyText = 'AI가 여러 알을 읽는 중…',
    this.error,
    this.errorNeedsSettings = false,
    this.statusLine,
    this.frontBytes,
    this.backBytes,
    required this.onFrontCamera,
    required this.onFrontGallery,
    required this.onBackCamera,
    required this.onBackGallery,
    this.onRemoveFront,
    this.onRemoveBack,
    this.onRunScan,
  });

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    final hasFront = frontBytes != null;
    final hasBack = backBytes != null;
    final both = hasFront && hasBack;
    final canRun = !busy && (hasFront || hasBack) && onRunScan != null;
    final String runHint;
    if (both) {
      runHint = '앞+뒤 2장 판독';
    } else if (hasFront) {
      runHint = '앞면 1장 · 뒷면 추가 권장';
    } else if (hasBack) {
      runHint = '뒷면 1장 · 앞면 추가 권장';
    } else {
      runHint = '사진을 올리면 AI 스캔 활성화';
    }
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
                    Text(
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
          const SizedBox(height: 10),
          _CaptureGuideOverlay(prefix: prefix, compact: hasFront || hasBack),
          const SizedBox(height: 12),
          _MultiPhotoSlot(
            prefix: prefix,
            slot: 'front',
            label: '앞면 사진',
            helper: '약포지를 뒤집지 않은 앞면',
            bytes: frontBytes,
            enabled: !busy,
            title: '$title · 앞면 사진',
            onCamera: onFrontCamera,
            onGallery: onFrontGallery,
            onRemove: onRemoveFront,
          ),
          const SizedBox(height: 8),
          _MultiPhotoSlot(
            prefix: prefix,
            slot: 'back',
            label: '뒷면 사진',
            helper: '약포지를 좌우로 뒤집은 뒷면 (선택)',
            bytes: backBytes,
            enabled: !busy,
            title: '$title · 뒷면 사진',
            onCamera: onBackCamera,
            onGallery: onBackGallery,
            onRemove: onRemoveBack,
          ),
          if (both) _TwoPhotoHint(prefix: prefix),
          const SizedBox(height: 10),
          _RunScanButton(
            key: Key('$prefix-ai-run'),
            label: busy ? 'AI 판독 중…' : 'AI 스캔',
            enabled: canRun,
            busy: busy,
            onTap: canRun ? onRunScan : null,
          ),
          const SizedBox(height: 6),
          Text(
            runHint,
            key: Key('$prefix-ai-run-hint'),
            style: TextStyle(fontSize: 10.8, fontWeight: FontWeight.w600, color: p.ink3, height: 1.35),
          ),
          if (statusLine != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                statusLine ?? '',
                key: Key('$prefix-ai-status'),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 10.8, fontWeight: FontWeight.w600, color: p.ink3, height: 1.35),
              ),
            ),
          if (busy)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: _AiStageIndicator(prefix: prefix, busyText: busyText),
            ),
          if (error != null)
            _AiErrorBox(prefix: prefix, error: error, errorNeedsSettings: errorNeedsSettings),
        ],
      ),
    );
  }
}

/// v2.20 — 다중 스캔 앞면/뒷면 사진 슬롯 (카메라 · 사진첩 · 썸네일 · 삭제 · 재촬영)
class _MultiPhotoSlot extends StatelessWidget {
  final String prefix;
  final String slot;
  final String label;
  final String helper;
  final Uint8List? bytes;
  final bool enabled;
  final String title;
  final VoidCallback? onCamera;
  final VoidCallback? onGallery;
  final VoidCallback? onRemove;

  const _MultiPhotoSlot({
    required this.prefix,
    required this.slot,
    required this.label,
    required this.helper,
    required this.bytes,
    required this.enabled,
    required this.title,
    required this.onCamera,
    required this.onGallery,
    required this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    final b = bytes;
    final has = b != null;
    return Container(
      key: Key('$prefix-ai-slot-$slot'),
      padding: const EdgeInsets.fromLTRB(8, 7, 8, 8),
      decoration: BoxDecoration(
        color: p.track,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text(
                label,
                key: Key('$prefix-ai-$slot-label'),
                style: TextStyle(fontSize: 12.2, fontWeight: FontWeight.w800, color: p.ink, letterSpacing: -0.2),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  helper,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 10.2, fontWeight: FontWeight.w600, color: p.ink3),
                ),
              ),
              if (has) ...[
                const SizedBox(width: 4),
                _SlotRemoveButton(
                  key: Key('$prefix-ai-$slot-remove'),
                  label: '$label 삭제',
                  enabled: enabled,
                  onTap: enabled ? onRemove : null,
                ),
              ],
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              if (b != null)
                _Thumb(
                  context: context,
                  bytes: b,
                  imageKey: Key('$prefix-ai-$slot-image'),
                  zoomKey: Key('$prefix-ai-$slot-preview-zoom'),
                  dialogTitle: title,
                  dialogSubtitle: '$helper · 두 손가락으로 확대',
                  width: 64,
                  height: 54,
                )
              else
                Container(
                  width: 64,
                  height: 54,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: p.surface.withValues(alpha: p.isDark ? 0.55 : 0.85),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(
                    slot == 'front' ? Icons.photo_camera_outlined : Icons.flip_to_back_outlined,
                    size: 20,
                    color: p.ink3,
                  ),
                ),
              const SizedBox(width: 8),
              Expanded(
                child: Row(
                  children: [
                    Expanded(
                      child: _CompactActionButton(
                        key: Key('$prefix-ai-$slot-camera'),
                        icon: Icons.photo_camera_outlined,
                        label: has ? '재촬영' : '카메라',
                        primary: true,
                        onTap: enabled ? onCamera : null,
                      ),
                    ),
                    const SizedBox(width: 5),
                    Expanded(
                      child: _CompactActionButton(
                        key: Key('$prefix-ai-$slot-gallery'),
                        icon: Icons.photo_library_outlined,
                        label: '사진첩',
                        primary: false,
                        onTap: enabled ? onGallery : null,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// v2.20 — 슬롯 우상단 개별 삭제 버튼 (X)
class _SlotRemoveButton extends StatelessWidget {
  final String label;
  final bool enabled;
  final VoidCallback? onTap;

  const _SlotRemoveButton({super.key, required this.label, required this.enabled, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    return Semantics(
      button: true,
      label: label,
      enabled: enabled,
      child: Material(
        color: p.surface.withValues(alpha: p.isDark ? 0.55 : 0.85),
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: SizedBox(
            width: 24,
            height: 24,
            child: Icon(Icons.close_rounded, size: 15, color: enabled ? p.ink2 : p.ink3),
          ),
        ),
      ),
    );
  }
}

/// v2.20 — 다중 스캔 [AI 스캔] 메인 버튼 (1장 이상 올리면 활성화)
class _RunScanButton extends StatelessWidget {
  final String label;
  final bool enabled;
  final bool busy;
  final VoidCallback? onTap;

  const _RunScanButton({
    super.key,
    required this.label,
    required this.enabled,
    required this.busy,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    final Color bg;
    final Color fg;
    if (busy) {
      bg = p.lineStrong;
      fg = Colors.white;
    } else if (enabled) {
      bg = p.primary;
      fg = Colors.white;
    } else {
      bg = p.lineStrong;
      fg = p.ink3;
    }
    return Semantics(
      button: true,
      enabled: enabled,
      label: label,
      child: Material(
        color: bg,
        borderRadius: BorderRadius.circular(13),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: SizedBox(
            height: 48,
            child: Center(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (busy) ...[
                    SizedBox(
                      width: 15,
                      height: 15,
                      child: CircularProgressIndicator(strokeWidth: 2.1, color: fg),
                    ),
                    const SizedBox(width: 7),
                  ] else ...[
                    Icon(Icons.document_scanner_outlined, size: 18, color: fg),
                    const SizedBox(width: 6),
                  ],
                  Text(
                    label,
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: fg),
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

/// v2.21 — AI 각인 오인식 자동 보정 안내 배지 (결과 카드 상단)
/// · 예: '오인식 자동 보정: NVR → HVR'
/// · 앱 공통 규칙(v3: 이모지 제거 · 벡터 아이콘)에 맞춰 이모지 대신 벡터 아이콘으로 표시한다.
class AiAutoCorrectionBanner extends StatelessWidget {
  /// 보정 표기 (예: 'NVR → HVR')
  final String label;

  const AiAutoCorrectionBanner({super.key, required this.label});

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
      decoration: BoxDecoration(
        color: p.amberSoft,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(Icons.manage_search_rounded, size: 16, color: p.amberFg),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '오인식 자동 보정: $label',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: p.amberFg, height: 1.35),
                ),
                const SizedBox(height: 2),
                Text(
                  'AI가 읽은 각인으로 DB 일치 0건 → 혼동 문자 1글자를 바꿔 자동 재검색해 찾았습니다. 실제 각인을 확인하세요.',
                  style: TextStyle(fontSize: 10.8, fontWeight: FontWeight.w600, color: p.amberFg, height: 1.35),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}


/// v2.23 — 저신뢰 자동 재판독(최대 3회 다수결) 안내 배지
/// · 예: '확신도가 낮아 다시 읽었어요' — 같은 사진을 여러 번 읽어 항목별 다수결로 합쳤음을 알린다.
class AiRereadBanner extends StatelessWidget {
  /// 실제 판독 횟수 (2~3)
  final int readCount;

  const AiRereadBanner({super.key, this.readCount = aiRereadMaxReadings});

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
      decoration: BoxDecoration(
        color: p.navySoft,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(Icons.refresh_rounded, size: 16, color: p.navy),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '확신도가 낮아 다시 읽었어요',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: p.navy, height: 1.35),
                ),
                const SizedBox(height: 2),
                Text(
                  '같은 사진을 $readCount회 판독해 항목별 다수결로 합쳤습니다.',
                  style: TextStyle(fontSize: 10.8, fontWeight: FontWeight.w600, color: p.navy, height: 1.35),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
