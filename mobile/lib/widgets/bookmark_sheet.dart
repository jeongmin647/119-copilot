// 119 약물스캔 — 출동 세션 약물 북마크 FAB + 모아 보기 시트 (v4.1)
// · BookmarkFab: APP 화면 우측 아래 떠 있는 원형 별 버튼 + 건수 배지 (0이면 배지 숨김)
// · BookmarkSheet: 북마크한 약물 (N건) · '앱을 새로 시작하면 자동으로 초기화됩니다' · 전체 비우기
//   본문 카드는 PillResultCard 재사용 — 별 버튼으로 즉시 해제, 카드를 누르면 상세 시트가 열린다.
// · BookmarkRecoveryBanner: 직전 세션 백업이 있을 때(활성 0건) '이전 출동 북마크 N건이 있습니다'
//   + 불러오기 / 삭제 — 복구는 사용자가 불러오기를 눌러야만 활성 북마크가 된다.
// · v2.13: 앱 최초 구동 시 직전 출동 북마크가 1건 이상이면 한 번 [showLaunchBookmarkChoiceDialog]
//   (기존 출동 / 신규 출동)를 띄운다. '신규 출동'을 골라도 복구 배너는 그대로 남는다.

import 'package:flutter/material.dart';

import '../core/app_theme.dart';
import '../core/bookmark_store.dart';
import '../core/pill_engine.dart';
import '../screens/pill_detail_sheet.dart';
import 'common.dart';

/// 우측 아래 떠 있는 북마크 모아 보기 버튼 (별 아이콘 + 건수 배지)
class BookmarkFab extends StatelessWidget {
  final VoidCallback onPressed;

  const BookmarkFab({super.key, required this.onPressed});

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    final count = BookmarkScope.of(context).count;
    final badgeText = count > 99 ? '99+' : '$count';
    return SizedBox(
      width: 68,
      height: 68,
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.center,
        children: [
          FloatingActionButton(
            key: const Key('bookmark-fab'),
            heroTag: null,
            tooltip: count > 0 ? '북마크한 약물 $count건 보기' : '북마크한 약물 보기',
            elevation: 3,
            highlightElevation: 6,
            backgroundColor: p.primary,
            foregroundColor: Colors.white,
            shape: const CircleBorder(),
            onPressed: onPressed,
            child: const Icon(Icons.star_outline_rounded, size: 28),
          ),
          if (count > 0)
            Positioned(
              top: 1,
              right: 1,
              child: Container(
                key: const Key('bookmark-fab-badge'),
                constraints: const BoxConstraints(minWidth: 22, minHeight: 22),
                padding: const EdgeInsets.symmetric(horizontal: 5),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: p.red,
                  borderRadius: BorderRadius.circular(11),
                  border: Border.all(color: Colors.white, width: 2),
                ),
                child: Text(
                  badgeText,
                  key: const Key('bookmark-fab-count'),
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    height: 1.1,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 직전 세션 북마크 백업이 있을 때 보여 주는 복구 배너.
/// 활성 북마크가 0건일 때만 표시된다 — 새 출동에 이전 환자 약이 섞이지 않도록 한 번 더 확인한다.
class BookmarkRecoveryBanner extends StatelessWidget {
  /// 같은 화면에 여러 개가 떠도(셸 + 시트) 키가 겹치지 않도록 구분자
  final String idSuffix;

  const BookmarkRecoveryBanner({super.key, required this.idSuffix});

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    final store = BookmarkScope.of(context);
    final n = store.recoverableCount;
    final actionStyle = TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: p.amberFg);
    return Container(
      key: Key('bookmark-recovery-banner-$idSuffix'),
      padding: const EdgeInsets.fromLTRB(11, 6, 6, 6),
      decoration: BoxDecoration(
        color: p.amberSoft,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: p.amberBorder, width: 1),
      ),
      child: Row(
        children: [
          Icon(Icons.restore_rounded, size: 17, color: p.amberFg),
          const SizedBox(width: 7),
          Expanded(
            child: Text(
              '이전 출동 북마크 $n건이 있습니다',
              key: Key('bookmark-recovery-text-$idSuffix'),
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: p.amberFg,
                height: 1.3,
              ),
            ),
          ),
          Material(
            color: Colors.transparent,
            borderRadius: BorderRadius.circular(8),
            child: InkWell(
              key: Key('bookmark-recovery-dismiss-$idSuffix'),
              borderRadius: BorderRadius.circular(8),
              onTap: store.dismissRecovery,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
                child: Text('삭제', style: actionStyle),
              ),
            ),
          ),
          const SizedBox(width: 4),
          Material(
            color: p.amber,
            borderRadius: BorderRadius.circular(8),
            child: InkWell(
              key: Key('bookmark-recovery-restore-$idSuffix'),
              borderRadius: BorderRadius.circular(8),
              onTap: store.restoreRecovery,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                child: const Text(
                  '불러오기',
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: Colors.white),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// v2.13 — 앱 최초 구동 시 직전 출동 북마크가 있을 때의 선택
enum LaunchBookmarkChoice {
  /// 기존 출동 — 직전 북마크를 그대로 현재 북마크로 복원·유지
  existing,

  /// 신규 출동 — 현재 북마크는 빈 상태로 시작하되 복구 배너는 그대로 유지
  newDispatch,
}

/// v2.13 — 앱 최초 구동 시 한 번만 띄우는 '기존 출동 / 신규 출동' 선택 다이얼로그
/// (barrierDismissible: false — 빈 곳을 눌러도 닫히지 않는다. 시스템 뒤로가기는 신규 출동과 동일하게 복구 배너 유지)
Future<LaunchBookmarkChoice?> showLaunchBookmarkChoiceDialog(
  BuildContext context, {
  required int count,
}) {
  final p = AppPalette.of(context);
  final n = count < 1 ? 1 : count;
  return showDialog<LaunchBookmarkChoice>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => AlertDialog(
      key: const Key('launch-bookmark-dialog'),
      backgroundColor: p.sheet,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      title: Text(
        '이전 출동 메모가 있습니다',
        key: const Key('launch-bookmark-title'),
        style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: p.ink, letterSpacing: -0.3),
      ),
      content: Text(
        '직전 출동 약물 $n건이 남아 있습니다.\n기존 출동을 이어서 쓰거나, 신규 출동으로 새로 시작하세요.',
        key: const Key('launch-bookmark-message'),
        style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: p.ink2, height: 1.5),
      ),
      actions: [
        FilledButton(
          key: const Key('launch-existing-dispatch'),
          onPressed: () => Navigator.of(ctx).pop(LaunchBookmarkChoice.existing),
          child: const Text('기존 출동'),
        ),
        const SizedBox(width: 6),
        OutlinedButton(
          key: const Key('launch-new-dispatch'),
          onPressed: () => Navigator.of(ctx).pop(LaunchBookmarkChoice.newDispatch),
          child: const Text('신규 출동'),
        ),
      ],
    ),
  );
}

/// 북마크한 약물 모아 보기 바텀시트를 연다.
Future<void> showBookmarkSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (_) => const BookmarkSheet(),
  );
}

/// 북마크한 약물 목록 시트 (BookmarkScope를 구독해 추가·해제 즉시 갱신)
class BookmarkSheet extends StatelessWidget {
  const BookmarkSheet({super.key});

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    final store = BookmarkScope.of(context);
    final items = store.items;
    final maxH = MediaQuery.of(context).size.height * 0.85;
    return Align(
      alignment: Alignment.bottomCenter,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxH),
        child: Container(
          decoration: BoxDecoration(
            color: p.sheet,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          ),
          child: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SizedBox(height: 10),
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: p.lineStrong,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 14, 12, 6),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '북마크한 약물 (${items.length}건)',
                              key: const Key('bookmark-sheet-title'),
                              style: TextStyle(
                                fontSize: 19,
                                fontWeight: FontWeight.w800,
                                color: p.ink,
                                letterSpacing: -0.3,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              '앱을 새로 시작하면 자동으로 초기화됩니다',
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: p.ink3,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (items.isNotEmpty)
                        TextButton(
                          key: const Key('bookmark-clear-all'),
                          onPressed: store.clear,
                          style: TextButton.styleFrom(
                            foregroundColor: p.ink2,
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                            minimumSize: Size.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          child: Text(
                            '전체 비우기',
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                              color: p.ink2,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                if (store.count == 0 && store.hasRecovery)
                  const Padding(
                    padding: EdgeInsets.fromLTRB(20, 6, 20, 2),
                    child: BookmarkRecoveryBanner(idSuffix: 'sheet'),
                  ),
                Flexible(
                  child: items.isEmpty
                      ? SingleChildScrollView(
                          padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
                          child: const EmptyStateCard(
                            key: Key('bookmark-empty-state'),
                            icon: Icons.star_outline_rounded,
                            title: '북마크한 약물이 없습니다',
                            message: '약물 카드나 상세 화면 오른쪽 위의 별 버튼을 누르면\n여기에 모아 볼 수 있습니다.\n앱을 새로 시작하면 자동으로 비워집니다.',
                          ),
                        )
                      : SingleChildScrollView(
                          padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
                          child: Column(
                            children: [
                              for (var i = 0; i < items.length; i++)
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 10),
                                  child: Builder(
                                    builder: (ctx) {
                                      final item = items[i];
                                      final rules = matchRedflagsForItems([item], limit: 1);
                                      return PillResultCard(
                                        key: Key('bookmark-result-$i'),
                                        item: item,
                                        riskRule: rules.isEmpty ? null : rules.first,
                                        semanticsPrefix: '북마크 목록',
                                        onTap: () => showPillDetailSheet(ctx, item, rules: rules),
                                      );
                                    },
                                  ),
                                ),
                            ],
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
