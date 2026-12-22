// 119 약물스캔 — 약 사진 확대 보기 (v2.14)
// · 낱알 사진 · AI로 보낸 썸네일을 탭하면 InteractiveViewer(핀치 줌 · 드래그 이동 · 더블탭 확대/초기화)로 크게 본다.
// · 다크 배경 위에 사진만 조용히 띄우는 클린 뷰어.

import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../core/app_theme.dart';
import '../core/security_utils.dart';

/// 약 사진 확대 다이얼로그를 연다.
/// [bytes]가 있으면 메모리 이미지, 없으면 [imageUrl] 네트워크 이미지를 보여 준다.
Future<void> showPillImageZoomDialog(
  BuildContext context, {
  required String title,
  Uint8List? bytes,
  String? imageUrl,
  String? subtitle,
}) {
  return showDialog<void>(
    context: context,
    useSafeArea: false,
    barrierColor: Colors.black.withValues(alpha: 0.92),
    builder: (_) => PillImageZoomDialog(
      title: title,
      bytes: bytes,
      imageUrl: imageUrl,
      subtitle: subtitle,
    ),
  );
}

class PillImageZoomDialog extends StatefulWidget {
  final String title;
  final Uint8List? bytes;
  final String? imageUrl;
  final String? subtitle;

  const PillImageZoomDialog({
    super.key,
    required this.title,
    this.bytes,
    this.imageUrl,
    this.subtitle,
  });

  @override
  State<PillImageZoomDialog> createState() => _PillImageZoomDialogState();
}

class _PillImageZoomDialogState extends State<PillImageZoomDialog> {
  final TransformationController _controller = TransformationController();
  bool _zoomed = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _toggleDoubleTapZoom() {
    if (_zoomed) {
      _controller.value = Matrix4.identity();
      setState(() => _zoomed = false);
    } else {
      _controller.value = Matrix4.identity()..scale(2.4);
      setState(() => _zoomed = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    final sub = (widget.subtitle ?? '').trim();
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 8, 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            widget.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 16.5,
                              fontWeight: FontWeight.w800,
                              height: 1.35,
                              letterSpacing: -0.2,
                            ),
                          ),
                          if (sub.isNotEmpty) ...[
                            const SizedBox(height: 3),
                            Text(
                              sub,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.66),
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                height: 1.4,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  IconButton(
                    key: const Key('zoom-close-button'),
                    tooltip: '닫기',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded, color: Colors.white, size: 26),
                  ),
                ],
              ),
            ),
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onDoubleTap: _toggleDoubleTapZoom,
                child: InteractiveViewer(
                  key: const Key('pill-image-zoom-viewer'),
                  transformationController: _controller,
                  minScale: 1.0,
                  maxScale: 5.0,
                  panEnabled: true,
                  scaleEnabled: true,
                  boundaryMargin: const EdgeInsets.all(80),
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: _buildImage(p),
                    ),
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 14),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.pinch_outlined, size: 14, color: Colors.white.withValues(alpha: 0.55)),
                  const SizedBox(width: 6),
                  Text(
                    '두 손가락으로 확대 · 드래그 이동 · 더블탭 초기화',
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.55),
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildImage(AppPalette p) {
    final bytes = widget.bytes;
    if (bytes != null) {
      return Image.memory(
        bytes,
        key: const Key('zoom-image'),
        fit: BoxFit.contain,
        gaplessPlayback: true,
        errorBuilder: (context, error, stackTrace) => _fallback('사진을 표시하지 못했습니다'),
      );
    }
    final url = (widget.imageUrl ?? '').trim();
    if (url.isEmpty) {
      return KeyedSubtree(key: const Key('zoom-image'), child: _fallback('사진 정보가 없습니다'));
    }
    if (!isAllowedPillImageUrl(url)) {
      return KeyedSubtree(
        key: const Key('zoom-image'),
        child: _fallback('식약처 공식 낱알 사진만 표시할 수 있습니다'),
      );
    }
    return Image.network(
      url,
      key: const Key('zoom-image'),
      fit: BoxFit.contain,
      loadingBuilder: (context, child, progress) {
        if (progress == null) return child;
        return const SizedBox(
          width: 120,
          height: 120,
          child: Center(
            child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white),
          ),
        );
      },
      errorBuilder: (context, error, stackTrace) => _fallback('식약처 낱알 사진은 인터넷 연결 시 표시됩니다'),
    );
  }

  Widget _fallback(String message) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.image_not_supported_outlined, size: 40, color: Colors.white.withValues(alpha: 0.55)),
        const SizedBox(height: 10),
        Text(
          message,
          textAlign: TextAlign.center,
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.72),
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }
}
