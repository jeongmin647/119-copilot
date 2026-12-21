// 119 약물스캔 — 오인식 신고 바텀시트 · 저장된 신고 기록 보기/복사 (v2.23 · H9)
// · 결과 카드의 [이 결과가 틀려요] 버튼 → 이 시트가 열린다.
// · 사진은 저장하지 않고 AI 판독값 / 최종 선택 약 / 모델명 / 시각 / 사용자 정답(선택 입력 한 줄)만
//   기기 저장소(MisreadReportStore · pillscan_misread_reports.json)에 누적한다.
// · 저장된 기록은 이 시트의 [저장된 기록 N건 보기 · 복사] · [텍스트 복사]로 확인·복사(내보내기)한다.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/app_theme.dart';
import '../core/misread_report_store.dart';

/// 오인식 신고 시트 열기
Future<void> showMisreadReportSheet(
  BuildContext context, {
  required String source,
  required String aiReading,
  required String selectedDrug,
  required String model,
}) async {
  final store = misreadReportStoreOf(context);
  await showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    backgroundColor: AppPalette.of(context).sheet,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
    ),
    builder: (ctx) => _MisreadReportSheet(
      outerContext: context,
      store: store,
      source: source,
      aiReading: aiReading,
      selectedDrug: selectedDrug,
      model: model,
    ),
  );
}

class _MisreadReportSheet extends StatefulWidget {
  final BuildContext outerContext;
  final MisreadReportStore store;
  final String source;
  final String aiReading;
  final String selectedDrug;
  final String model;

  const _MisreadReportSheet({
    required this.outerContext,
    required this.store,
    required this.source,
    required this.aiReading,
    required this.selectedDrug,
    required this.model,
  });

  @override
  State<_MisreadReportSheet> createState() => _MisreadReportSheetState();
}

class _MisreadReportSheetState extends State<_MisreadReportSheet> {
  final TextEditingController _answerCtrl = TextEditingController();

  @override
  void dispose() {
    _answerCtrl.dispose();
    super.dispose();
  }

  void _save() {
    final saved = widget.store.add(
      source: widget.source,
      aiReading: widget.aiReading,
      selectedDrug: widget.selectedDrug,
      model: widget.model,
      userAnswer: _answerCtrl.text,
    );
    Navigator.of(context).pop();
    final outer = widget.outerContext;
    if (outer.mounted) {
      ScaffoldMessenger.of(outer)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text('신고 기록을 저장했어요 · 사진은 저장하지 않았어요 (총 ${widget.store.count}건)'),
          ),
        );
    }
    // saved는 저장 결과 — 테스트에서 content 확인용으로도 쓰인다.
    assert(saved.createdAt.isNotEmpty);
  }

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    final count = widget.store.count;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.82),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 18),
            child: Column(
              key: const Key('misread-report-sheet'),
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(Icons.report_problem_outlined, size: 19, color: p.navy),
                    const SizedBox(width: 7),
                    Expanded(
                      child: Text(
                        '오인식 신고',
                        style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: p.ink),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  '이 결과가 실제 약과 다른가요? 판독값과 정답을 기기에만 기록해 다음 개선에 사용합니다.',
                  style: TextStyle(fontSize: 12.2, fontWeight: FontWeight.w600, color: p.ink2, height: 1.45),
                ),
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                  decoration: BoxDecoration(
                    color: p.track,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _InfoRow(label: 'AI 판독값', value: widget.aiReading.isEmpty ? '-' : widget.aiReading),
                      const SizedBox(height: 5),
                      _InfoRow(label: '최종 선택 약', value: widget.selectedDrug.isEmpty ? '-' : widget.selectedDrug),
                      const SizedBox(height: 5),
                      _InfoRow(label: '모델명', value: widget.model.isEmpty ? '-' : widget.model),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  key: const Key('misread-answer-field'),
                  controller: _answerCtrl,
                  maxLines: 1,
                  textInputAction: TextInputAction.done,
                  style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: p.ink),
                  decoration: InputDecoration(
                    labelText: '사용자 정답 (선택 입력 한 줄)',
                    hintText: '예: 실제 약품명 · 맞는 각인',
                    labelStyle: TextStyle(fontSize: 12.5, color: p.ink3, fontWeight: FontWeight.w600),
                    hintStyle: TextStyle(fontSize: 12.5, color: p.ink3, fontWeight: FontWeight.w500),
                    filled: true,
                    fillColor: p.track,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 1),
                      child: Icon(Icons.lock_outline_rounded, size: 14, color: p.greenFg),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        '사진은 저장하지 않아요 · 판독값과 정답만 이 기기에 기록합니다',
                        key: const Key('misread-no-photo-note'),
                        style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: p.greenFg, height: 1.4),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        key: const Key('misread-view-records'),
                        onPressed: () => showMisreadRecordsSheet(context, widget.store),
                        icon: const Icon(Icons.list_alt_rounded, size: 17),
                        label: Text('저장된 기록 $count건 보기 · 복사'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        key: const Key('misread-cancel'),
                        onPressed: () => Navigator.of(context).pop(),
                        child: const Text('취소'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      flex: 2,
                      child: FilledButton.icon(
                        key: const Key('misread-save'),
                        onPressed: _save,
                        icon: const Icon(Icons.save_outlined, size: 17),
                        label: const Text('신고 저장'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  final String label;
  final String value;

  const _InfoRow({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 74,
          child: Text(
            label,
            style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: p.ink3),
          ),
        ),
        Expanded(
          child: Text(
            value,
            style: TextStyle(fontSize: 12.2, fontWeight: FontWeight.w700, color: p.ink, height: 1.4),
          ),
        ),
      ],
    );
  }
}

/// 저장된 오인식 신고 기록 시트 (목록 · 텍스트 복사)
Future<void> showMisreadRecordsSheet(BuildContext context, MisreadReportStore store) async {
  await showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    backgroundColor: AppPalette.of(context).sheet,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
    ),
    builder: (ctx) => _MisreadRecordsSheet(store: store),
  );
}

class _MisreadRecordsSheet extends StatelessWidget {
  final MisreadReportStore store;

  const _MisreadRecordsSheet({required this.store});

  Future<void> _copyAll(BuildContext context) async {
    await Clipboard.setData(ClipboardData(text: formatMisreadReportsText(store.items)));
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(content: Text('신고 기록 텍스트를 복사했어요')),
      );
  }

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    return SafeArea(
      top: false,
      child: ListenableBuilder(
        listenable: store,
        builder: (context, _) {
          final items = store.items;
          return ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.78),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 18),
              child: Column(
                key: const Key('misread-records-sheet'),
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Icon(Icons.list_alt_rounded, size: 19, color: p.navy),
                      const SizedBox(width: 7),
                      Expanded(
                        child: Text(
                          '오인식 신고 기록 ${items.length}건',
                          style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800, color: p.ink),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '사진은 저장되지 않습니다 · 판독값·정답만 기기에 기록됩니다',
                    style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: p.ink3, height: 1.4),
                  ),
                  const SizedBox(height: 10),
                  if (items.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 18),
                      child: Text(
                        '저장된 신고 기록이 아직 없습니다.',
                        style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: p.ink3),
                      ),
                    )
                  else
                    Flexible(
                      child: ListView.separated(
                        shrinkWrap: true,
                        itemCount: items.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 8),
                        itemBuilder: (context, i) => Container(
                          key: Key('misread-record-$i'),
                          padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
                          decoration: BoxDecoration(
                            color: p.track,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            items[i].toTextLine(),
                            style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: p.ink2, height: 1.45),
                          ),
                        ),
                      ),
                    ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          key: const Key('misread-copy-all'),
                          onPressed: items.isEmpty ? null : () => _copyAll(context),
                          icon: const Icon(Icons.copy_rounded, size: 16),
                          label: const Text('텍스트 복사'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: FilledButton(
                          key: const Key('misread-records-close'),
                          onPressed: () => Navigator.of(context).pop(),
                          child: const Text('닫기'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
