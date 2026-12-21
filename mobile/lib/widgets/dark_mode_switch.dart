// 119 약물스캔 — 홈 화면용 다크모드 스위치 (v3: 달 이모지 대신 Material 벡터 아이콘)

import 'package:flutter/material.dart';

import '../core/app_theme.dart';

class DarkModeSwitch extends StatelessWidget {
  final bool isDark;
  final ValueChanged<bool> onChanged;

  const DarkModeSwitch({super.key, required this.isDark, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          isDark ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
          size: 16,
          color: p.ink2,
        ),
        const SizedBox(width: 3),
        Text(
          isDark ? '라이트' : '다크모드',
          style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: p.ink2),
        ),
        const SizedBox(width: 2),
        Transform.scale(
          scale: 0.86,
          child: Switch(
            key: const Key('home-dark-switch'),
            value: isDark,
            onChanged: onChanged,
          ),
        ),
      ],
    );
  }
}
