// 119 약물스캔 — 로고 10회 연속 터치(간격 2초 이내)로 숨겨진 AI 설정 시트를 여는 위젯 (v2.19)
// · v2.19: 상단 AI 설정 톱니바퀴·스캔 카드의 [AI 설정] 링크를 숨기고,
//   상단/홈 화면의 ㄱㄱㄷ 로고를 10번 연속 터치하면 설정 시트가 열린다.
//   (10번째 도달 시 카운터 초기화 후 onSecretOpen 호출 · 간격이 2초를 넘으면 처음부터 다시 센다)
// · 이스터에그: 1~3회는 크기 그대로(1.0배), 4~9회는 누를 때마다 0.08씩 커진다(최대 1.48배 · 140ms).
//   10번째 탭 또는 2초 무입력 리셋 시 카운터와 함께 크기도 1.0배로 돌아온다.

import 'dart:async';

import 'package:flutter/material.dart';

class SecretLogoTap extends StatefulWidget {
  final Widget child;
  final VoidCallback onSecretOpen;
  final int requiredTaps;
  final Duration maxGap;

  const SecretLogoTap({
    super.key,
    required this.child,
    required this.onSecretOpen,
    this.requiredTaps = 10,
    this.maxGap = const Duration(seconds: 2),
  });

  @override
  State<SecretLogoTap> createState() => _SecretLogoTapState();
}

class _SecretLogoTapState extends State<SecretLogoTap> {
  int _count = 0;
  Timer? _resetTimer;

  /// 1~3회 1.0배 · 4~9회 0.08씩 증가(4회 1.08 → 9회 1.48) · 0회/10회 1.0배
  double get _scale => _count <= 3 ? 1.0 : 1.0 + (_count - 3) * 0.08;

  void _onTap() {
    _resetTimer?.cancel();
    final next = _count + 1;
    if (next >= widget.requiredTaps) {
      setState(() {
        _count = 0;
      });
      _resetTimer = null;
      widget.onSecretOpen();
      return;
    }
    setState(() {
      _count = next;
    });
    _resetTimer = Timer(widget.maxGap, () {
      if (!mounted) return;
      setState(() {
        _count = 0;
      });
      _resetTimer = null;
    });
  }

  @override
  void dispose() {
    _resetTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _onTap,
      child: AnimatedScale(
        scale: _scale,
        duration: const Duration(milliseconds: 140),
        curve: Curves.easeOut,
        child: widget.child,
      ),
    );
  }
}
