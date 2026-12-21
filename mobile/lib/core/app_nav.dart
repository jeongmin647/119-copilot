// 119 약물스캔 — 화면 이동에 쓰는 탭 정의 (v1.4-T 4탭과 동일한 체계)
// v3: 이모지 대신 Material 벡터 아이콘 + 깔끔한 한글 라벨만 사용한다.

import 'package:flutter/material.dart';

enum AppTab { singlePill, multiScan, prescription, appendix }

const List<AppTab> appTabs = [
  AppTab.singlePill,
  AppTab.multiScan,
  AppTab.prescription,
  AppTab.appendix,
];

/// 탭별 Material 벡터 아이콘 (v3 — 이모지 제거)
IconData appTabIcon(AppTab tab) {
  switch (tab) {
    case AppTab.singlePill:
      return Icons.medication_outlined;
    case AppTab.multiScan:
      return Icons.view_module_outlined;
    case AppTab.prescription:
      return Icons.description_outlined;
    case AppTab.appendix:
      return Icons.menu_book_outlined;
  }
}

String appTabLabel(AppTab tab) {
  switch (tab) {
    case AppTab.singlePill:
      return '낱알 1정';
    case AppTab.multiScan:
      return '다중 스캔';
    case AppTab.prescription:
      return '처방전';
    case AppTab.appendix:
      return '부록';
  }
}

/// 접근성 라벨 · 탭 표시용 전체 이름 (이모지 없음)
String appTabFullLabel(AppTab tab) => appTabLabel(tab);

String appTabKey(AppTab tab) {
  switch (tab) {
    case AppTab.singlePill:
      return 'single';
    case AppTab.multiScan:
      return 'multi';
    case AppTab.prescription:
      return 'rx';
    case AppTab.appendix:
      return 'appendix';
  }
}
