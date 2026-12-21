// 119 약물스캔 — 약물 카드 · 상세 시트 공용 원형 별(북마크) 버튼 (v4.0)
// · 누르면 BookmarkScope 저장소의 북마크를 추가/해제한다.
//   (카드 안에 있어도 자기 InkWell이 탭을 가져가 상세 시트로 넘어가지 않는다.)
// · 북마크 전: 회색 별 테두리 / 북마크 후: 따뜻한 골드(#F59E0B) 채운 별.

import 'package:flutter/material.dart';

import '../core/app_theme.dart';
import '../core/bookmark_store.dart';
import '../core/pill_engine.dart';

/// 북마크된 별 · 배지 강조색 (라이트/다크 공통)
const Color bookmarkGold = Color(0xFFF59E0B);

class BookmarkButton extends StatelessWidget {
  final PillItem item;

  /// 원형 버튼 지름 (기본 32)
  final double size;

  /// 접근성 라벨 접두어 (예: '카드 북마크' → '카드 북마크 추가/해제')
  final String? semanticsPrefix;

  const BookmarkButton({
    super.key,
    required this.item,
    this.size = 32,
    this.semanticsPrefix,
  });

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    final store = BookmarkScope.of(context);
    final bookmarked = store.isBookmarked(item);
    final bg = bookmarked
        ? bookmarkGold.withValues(alpha: p.isDark ? 0.22 : 0.14)
        : (p.isDark ? p.track : p.surface);
    final border = bookmarked
        ? bookmarkGold.withValues(alpha: 0.65)
        : (p.isDark ? p.lineStrong : p.lineStrong);
    final iconColor = bookmarked ? bookmarkGold : p.ink3;
    final label = '${semanticsPrefix ?? '북마크'} ${bookmarked ? '해제' : '추가'}';
    return Tooltip(
      message: bookmarked ? '북마크 해제' : '북마크 추가',
      child: Semantics(
        button: true,
        toggled: bookmarked,
        label: label,
        child: SizedBox(
          width: size,
          height: size,
          child: Material(
            color: bg,
            shape: CircleBorder(side: BorderSide(color: border, width: 1)),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () => store.toggle(item),
              child: Center(
                child: Icon(
                  bookmarked ? Icons.star_rounded : Icons.star_outline_rounded,
                  size: size * 0.6,
                  color: iconColor,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
