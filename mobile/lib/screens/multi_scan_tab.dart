// 119 약물스캔 — 다중 스캔 탭 (약포지 · 여러 알) — v2.21: AI 오인식 자동 보정 배지 · v2.20: 앞면 사진 · 뒷면 사진 2슬롯 동시 AI 판독
//  · v2.21: AI가 읽은 각인으로 DB 0건이면 혼동 그룹(H↔N↔M 등) 1글자 치환 자동 보정으로 재검색하고,
//     결과 카드에 '오인식 자동 보정: NVR → HVR' 배지[multi-ai-auto-correct-<i>] 표시.
//  · v2.20: '앞면 사진' / '뒷면 사진' 2개 슬롯(카메라·사진첩 · 썸네일 · 개별 삭제/재촬영) — 1장만 올려도 [AI 스캔] 활성화,
//     2장 모두 올리면 '앞면 + 뒷면 2장으로 정확도 높여서 판독합니다' 안내와 함께 한 번의 멀티모달 요청으로 전송
//     (약포지 좌우 반전 대칭 위치·모양·색상 기준으로 앞·뒤 각인을 짝지어 오프라인 DB 대조 · 1장만 보내면 기존 동작 그대로)
//  · v2.11: AI 여러 알 스캔 카드에 선택·촬영 사진 미리보기 썸네일 추가 (분석 중 + 완료 후, 새 사진 선택 시 갱신)
//  · v2.10(2단계): PHASE 2 준비 카드를 실제 동작 'AI 여러 알 스캔' 카드로 교체
//  · v9: 화면 상단 「약포지의 낱알 총 개수」 단일 1줄 스테퍼 — 왼쪽 라벨 · 오른쪽 [-] {count}정 [+] (기본 4정 · 1~20정)
//        - 1정에서 [-] 비활성 · 20정에서 [+] 비활성 · BookmarkStore(별 북마크)와 완전 분리된 독립 상태(_pillTotal)
//  · v2.10: 'AI 여러 알 스캔' 카드([카메라 찍기] · [사진첩] · [AI 설정])
//        - AI 사진 분석 중에는 상단 「약포지의 낱알 총 개수」 오른쪽 isAnalyzing 회색 스피너가 실제로 회전
//        - 완료되면 AI가 읽은 약품명/각인 목록을 오프라인 DB 25,551건에서 대조해 결과 카드로 표시하고,
//          AI 인식 개수를 낱알 총 개수 스테퍼에 반영
//        - 오류/키 미설정 시 친절한 안내 배너 + [설정 열기]
//  · v8: 검색 예시 약물(타이레놀 · 플라빅스 · 노바스크)은 누를 수 없는 읽기 전용 ExampleChip
//  · 지금 바로 쓸 수 있는 약품명 즉시 검색(오프라인 DB) 제공 · 고위험 배지 · 약 이미지 썸네일

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../core/ai_db_match.dart';
import '../core/ai_vision_client.dart';
import '../core/app_theme.dart';
import '../core/confirmed_pill_store.dart';
import '../core/guidelines_data.dart';
import '../core/imprint_ocr.dart';
import '../core/pill_engine.dart';
import '../widgets/ai_scan_card.dart';
import '../widgets/common.dart';
import '../widgets/misread_report_sheet.dart';
import '../widgets/safety_guards.dart';
import 'pill_detail_sheet.dart';

/// 약포지의 낱알 총 개수 스테퍼 범위 (1 ~ 20정)
const int pillTotalMin = 1;
const int pillTotalMax = 20;

/// 약포지의 낱알 총 개수 기본값 (4정)
const int pillTotalDefault = 4;

/// 다중 스캔 약품명 검색 예시 (읽기 전용 · search_tab의 검색 예시와 같은 표시칩)
const List<String> multiSearchExamples = ['타이레놀', '플라빅스', '노바스크'];

class MultiScanTab extends StatefulWidget {
  final List<PillItem> db;
  final VoidCallback? onOpenSinglePill;

  /// 2단계 AI 사진 판독 중일 때만 true (기본값 false).
  /// 1단계에서는 AI 판독이 없으므로 항상 false — 수동 체크 중에는 스피너가 돌지 않는다.
  /// 2단계에서 사진 판독을 시작하면 true, 끝나면 false로 다시 빌드한다.
  final bool isAnalyzing;

  const MultiScanTab({
    super.key,
    required this.db,
    this.onOpenSinglePill,
    this.isAnalyzing = false,
  });

  @override
  State<MultiScanTab> createState() => _MultiScanTabState();
}

class _MultiScanTabState extends State<MultiScanTab> with AutomaticKeepAliveClientMixin<MultiScanTab> {
  @override
  bool get wantKeepAlive => true;

  final TextEditingController _nameCtrl = TextEditingController();
  String _query = '';
  NameSearchResult? _result;

  /// v2.29 — 약품명 검색 디바운스(180ms)
  Timer? _searchDebounce;
  static const Duration searchDebounce = Duration(milliseconds: 180);

  /// 약포지의 낱알 총 개수 (BookmarkStore와 무관 · 다중 스캔 탭 독립 상태 · 기본값 4정 · 1 ~ 20정).
  /// 낱알 탭 등에서 별(북마크) 버튼을 눌러도 이 값은 변하지 않는다.
  /// 2단계에서는 AI 사진 판독 결과 확인 개수(aiDetectedCount)가 이 상태에 주입된다.
  int _pillTotal = pillTotalDefault;

  /// v2.10 2단계 — AI 여러 알 스캔 상태
  bool _aiBusy = false;
  String? _aiError;
  bool _aiNeedsSettings = false;
  AiMultiPillResult? _aiResult;
  List<AiDbMatch> _aiMatches = const [];
  List<RedflagRule> _aiRiskRules = const [];

  /// v2.23 — 저신뢰 자동 재판독(최대 3회 다수결) 결과 · 마지막 판독 모델명 (오인식 신고용)
  bool _aiLowConfidenceReread = false;
  int _aiReadCount = 1;
  String _aiModelLabel = '';

  /// v2.25 — 온디바이스 OCR 교차검증 불일치 경고 1줄 (경고 표시 전용)
  String? _aiOcrWarning;

  /// v2.20 — 다중 스캔 앞면·뒷면 2슬롯 사진 (AI로 전송하는 바이트 그대로)
  Uint8List? _aiFrontBytes;
  String _aiFrontMime = 'image/jpeg';
  Uint8List? _aiBackBytes;
  String _aiBackMime = 'image/jpeg';

  void _setPillTotal(int value) {
    final clamped = value < pillTotalMin
        ? pillTotalMin
        : (value > pillTotalMax ? pillTotalMax : value);
    if (clamped == _pillTotal) return;
    setState(() => _pillTotal = clamped);
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _nameCtrl.dispose();
    super.dispose();
  }

  void _onChanged(String v) {
    final q = v.trim();
    setState(() {
      _query = q;
      if (q.isEmpty) _result = null;
    });
    _searchDebounce?.cancel();
    if (q.isEmpty) return;
    _searchDebounce = Timer(searchDebounce, () {
      if (!mounted) return;
      // v2.27 — 처방전·낱알 1정 약품명 검색과 같은 규칙(영문 약자↔한글·용량 우선 정렬·유사 이름 보정)
      final res = searchDrugNameMatch(widget.db, q, limit: 20);
      if (!mounted) return;
      setState(() => _result = res);
    });
  }

  void _clear() {
    _searchDebounce?.cancel();
    _nameCtrl.clear();
    _onChanged('');
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final p = AppPalette.of(context);
    return ListView(
      padding: EdgeInsets.zero,
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      children: [
        const ScreenHeader(
          icon: Icons.view_module_outlined,
          title: '다중 스캔',
          subtitle: '보조 · 오프라인 DB 25,551건',
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 10, 20, 28),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // v9: 약포지의 낱알 총 개수 — 단일 1줄 스테퍼 카드 (화면 상단 · 빠른 약품명 검색 위)
              // BookmarkStore와 분리된 독립 상태(_pillTotal, 기본 4정 · 1~20정) · [-] 4정 [+]
              PillCountCheckCard(
                count: _pillTotal,
                isAnalyzing: widget.isAnalyzing || _aiBusy,
                onCountChanged: _setPillTotal,
              ),
              const SizedBox(height: 14),
              // 비권장 안내
              Container(
                padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                decoration: BoxDecoration(
                  color: p.amberSoft,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 1),
                      child: Icon(Icons.warning_amber_rounded, size: 19, color: p.amberFg),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '비권장 기능 (보조용)',
                            style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: p.amberFg),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '반사·겹침 있으면 낱알 1정으로',
                            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: p.amberFg, height: 1.35),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              // v2.10: PHASE 2 준비 카드 → 실제 동작 'AI 여러 알 스캔' 카드
              _buildAiMultiCard(context),
              if (_aiResult != null && _aiMatches.isNotEmpty) ...[
                const SizedBox(height: 12),
                _buildAiResultCard(context, p),
              ],
              const SizedBox(height: 16),
              const SectionLabel('약품명 즉시 검색 (지금 바로 사용)'),
              const SizedBox(height: 8),
              TextField(
                key: const Key('multi-search-field'),
                controller: _nameCtrl,
                onChanged: _onChanged,
                textInputAction: TextInputAction.search,
                style: TextStyle(color: p.ink, fontSize: 14.5, fontWeight: FontWeight.w600),
                decoration: appInputDecoration(
                  p,
                  hintText: '약포지에 적힌 약품명 · 성분명 (예: 타이레놀)',
                  prefixIcon: Icon(Icons.search_rounded, color: p.ink3),
                  suffixIcon: _query.isEmpty
                      ? null
                      : IconButton(
                          tooltip: '지우기',
                          onPressed: _clear,
                          icon: Icon(Icons.close_rounded, color: p.ink3),
                        ),
                ),
              ),
              const SizedBox(height: 12),
              if (_query.isEmpty) ...[
                HairlineCard(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 15),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '약봉투·약포지의 약품명으로 바로 찾으세요',
                        style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: p.ink),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                // v8: 검색 예시는 누를 수 없는 읽기 전용 표시 (search_tab의 검색 예시와 동일)
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      '검색 예시',
                      key: const Key('multi-example-label'),
                      style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: p.ink3),
                    ),
                    for (final w in multiSearchExamples)
                      ExampleChip(key: Key('multi-example-$w'), label: w),
                  ],
                ),
              ] else ..._buildResults(context, p),
              const SizedBox(height: 16),
              OutlinedButton.icon(
                key: const Key('multi-go-single'),
                onPressed: widget.onOpenSinglePill,
                icon: const Icon(Icons.medication_outlined, size: 19),
                label: const Text('낱알 1정에서 각인 · 외형으로 검색'),
              ),
              const SizedBox(height: 22),
              const DisclaimerBox(),
            ],
          ),
        ),
      ],
    );
  }

  List<Widget> _buildResults(BuildContext context, AppPalette p) {
    final res = _result;
    if (res == null || res.items.isEmpty) {
      return [
        EmptyStateCard(
          icon: Icons.search_off_rounded,
          title: '‘$_query’와 일치하는 약품이 없습니다',
          message: '제형·용량을 빼고 이름 또는 성분명으로 다시 검색해 보세요.\n예: 아세트아미노펜, 클로피도그렐',
        ),
      ];
    }
    final countText = res.similarName
        ? (res.totalCount > res.items.length
            ? '‘$_query’ 유사 이름 후보 ${res.totalCount}건 · 확인 필요 · 상위 ${res.items.length}건 표시'
            : '‘$_query’ 유사 이름 후보 ${res.totalCount}건 · 확인 필요')
        : (res.totalCount > res.items.length
            ? '‘$_query’ 이름 일치 ${res.totalCount}건 · 상위 ${res.items.length}건 표시'
            : '‘$_query’ 이름 일치 ${res.totalCount}건');
    return [
      if (res.similarName) ...[
        Row(
          key: const Key('multi-similar-warning'),
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(color: p.amberSoft, borderRadius: BorderRadius.circular(6)),
              child: Text(
                rxPathSimilarName,
                style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: p.amberFg),
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                '1글자 오독 보정 후보 · 실물 각인·포장으로 직접 확인',
                style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: p.amberFg, height: 1.35),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 1),
              child: Icon(Icons.search_rounded, size: 15, color: p.amberFg),
            ),
            const SizedBox(width: 5),
            Expanded(
              child: Text(
                countText,
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: p.amberFg),
              ),
            ),
          ],
        ),
      ] else
        ResultCountLine(text: countText),
      const SizedBox(height: 8),
      PillResultGrid(
        keyPrefix: 'multi-result',
        items: res.items,
        pathLabels: res.similarName ? const [rxPathSimilarName] : const [],
      ),
    ];
  }

  // ─────────────────── v2.10 2단계: AI 여러 알 스캔 ───────────────────

  Widget _buildAiMultiCard(BuildContext context) {
    final scope = AiScope.maybeOf(context);
    final settings = scope?.store.settings ?? defaultAiServices.store.settings;
    return AiMultiSlotScanCard(
      prefix: 'multi',
      title: 'AI 여러 알 스캔',
      description: '약포지 사진으로 각인·외형 판독 → 오프라인 DB 대조',
      icon: Icons.grid_view_rounded,
      hero: true,
      busy: _aiBusy,
      busyText: 'AI가 여러 알을 읽는 중…',
      error: _aiError,
      errorNeedsSettings: _aiNeedsSettings,
      statusLine: 'AI: ${settings.cardStatusLine}',
      frontBytes: _aiFrontBytes,
      backBytes: _aiBackBytes,
      onFrontCamera: () => _pickMultiImage(isFront: true, fromCamera: true),
      onFrontGallery: () => _pickMultiImage(isFront: true, fromCamera: false),
      onBackCamera: () => _pickMultiImage(isFront: false, fromCamera: true),
      onBackGallery: () => _pickMultiImage(isFront: false, fromCamera: false),
      onRemoveFront: () => _removeMultiImage(isFront: true),
      onRemoveBack: () => _removeMultiImage(isFront: false),
      onRunScan: _runAiMultiScan,
    );
  }

  /// v2.20 — 앞면/뒷면 슬롯에 사진 1장을 촬영 · 선택해 담는다 (AI 호출은 [AI 스캔] 버튼에서)
  Future<void> _pickMultiImage({required bool isFront, required bool fromCamera}) async {
    if (_aiBusy) return;
    final services = aiServicesOf(context);
    final settings = services.store.settings;
    if (!settings.isConfigured) {
      setState(() {
        _aiError = 'AI 설정을 먼저 완료해 주세요 — ${settings.missingHint}';
        _aiNeedsSettings = true;
        _aiResult = null;
        _aiMatches = const [];
        _aiRiskRules = const [];
      });
      return;
    }
    ScanImage? image;
    try {
      image = fromCamera ? await services.picker.captureFromCamera() : await services.picker.pickFromGallery();
    } on AiVisionException catch (e) {
      if (!mounted) return;
      setState(() {
        _aiError = e.message;
        _aiNeedsSettings = e.needsSettings;
      });
      return;
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _aiError = '사진을 가져오지 못했습니다. 다시 시도해 주세요.';
        _aiNeedsSettings = false;
      });
      return;
    }
    if (image == null) return; // 사용자가 촬영 · 선택을 취소
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _aiError = null;
      _aiNeedsSettings = false;
      if (isFront) {
        _aiFrontBytes = image!.bytes;
        _aiFrontMime = image.mimeType;
      } else {
        _aiBackBytes = image!.bytes;
        _aiBackMime = image.mimeType;
      }
    });
  }

  /// v2.20 — 슬롯의 사진 1장 삭제 (개별 삭제)
  void _removeMultiImage({required bool isFront}) {
    if (_aiBusy) return;
    setState(() {
      if (isFront) {
        _aiFrontBytes = null;
        _aiFrontMime = 'image/jpeg';
      } else {
        _aiBackBytes = null;
        _aiBackMime = 'image/jpeg';
      }
      _aiError = null;
      _aiNeedsSettings = false;
    });
  }

  Future<void> _runAiMultiScan() async {
    if (_aiBusy) return;
    final front = _aiFrontBytes;
    final back = _aiBackBytes;
    if (front == null && back == null) {
      setState(() {
        _aiError = '앞면 또는 뒷면 사진을 먼저 촬영하거나 선택해 주세요.';
        _aiNeedsSettings = false;
      });
      return;
    }
    final services = aiServicesOf(context);
    final settings = services.store.settings;
    if (!settings.isConfigured) {
      setState(() {
        _aiError = 'AI 설정을 먼저 완료해 주세요 — ${settings.missingHint}';
        _aiNeedsSettings = true;
        _aiResult = null;
        _aiMatches = const [];
        _aiRiskRules = const [];
      });
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _aiBusy = true;
      _aiError = null;
      _aiNeedsSettings = false;
      _aiResult = null;
      _aiMatches = const [];
      _aiRiskRules = const [];
      _aiLowConfidenceReread = false;
      _aiReadCount = 1;
      _aiModelLabel = '';
      _aiOcrWarning = null;
    });
    try {
      Future<AiMultiPillResult> callAi() async {
        if (front != null && back != null) {
          // v2.20 — 앞면(첫 번째) + 뒷면(두 번째)을 한 번의 멀티모달 요청으로 전송
          return services.client.analyzeMultiplePills(
            settings,
            front,
            mimeType: _aiFrontMime,
            backImageBytes: back,
            backMimeType: _aiBackMime,
          );
        } else {
          // 1장만 올렸을 때는 기존 1장 판독과 동일 (하위 호환)
          final only = front ?? back!;
          final mime = front != null ? _aiFrontMime : _aiBackMime;
          return services.client.analyzeMultiplePills(settings, only, mimeType: mime);
        }
      }

      // v2.23 — 1차 판독 뒤 저신뢰(알약 없음 · 각인 없음 · 분할선 모름 · 외형 모두 모름 · DB 0건 · 후보 6건 이상 + 이름 불일치)면
      // 같은 사진을 2회 더 판독해 알약 순서별 필드 다수결로 합친다. 고신뢰면 1회로 끝낸다.
      final first = await callAi();
      if (!mounted) return;
      final firstMatches = [for (final g in first.pills) matchAiPillGuess(widget.db, g)];
      final lowConfidence = isLowConfidenceMultiResult(first, firstMatches);
      final readings = <AiMultiPillResult>[first];
      if (lowConfidence) {
        for (var i = 0; i < aiRereadExtraCount; i++) {
          try {
            final extra = await callAi();
            if (!mounted) return;
            readings.add(extra);
          } catch (_) {
            break;
          }
        }
      }
      final res = readings.length >= 2 ? mergeMultiReadings(readings) : first;
      // v2.25 — 온디바이스 OCR 교차검증 (경고 표시 전용 · 후보 좁히기에는 쓰지 않음 · 사진은 기기 밖으로 보내지 않음)
      String? ocrWarning;
      try {
        final ocrBytes = front ?? back;
        final ocrReader = services.ocrReader;
        if (ocrReader != null && ocrBytes != null && res.pills.isNotEmpty) {
          final ocrRes = await ocrReader
              .readImprint(ocrBytes)
              .timeout(const Duration(seconds: 4), onTimeout: () => null);
          final ocrText = ocrRes?.text ?? '';
          for (final g in res.pills) {
            final check = crossCheckImprintOcr(
              ocrText: ocrText,
              aiFrontImprint: g.frontImprint,
              aiBackImprint: g.backImprint,
            );
            if (check != null && check.mismatch) {
              ocrWarning = check.warning;
              break;
            }
          }
        }
      } catch (_) {}
      if (!mounted) return;
      _applyAiMultiResult(
        res,
        readCount: readings.length,
        lowConfidenceReread: lowConfidence,
        ocrWarning: ocrWarning,
        // v2.29.1 — 1차 판독만 했을 때는 이미 대조한 firstMatches를 그대로 써서 같은 DB 대조를 두 번 하지 않는다.
        precomputedMatches: readings.length < 2 ? firstMatches : null,
      );
    } on AiVisionException catch (e) {
      if (!mounted) return;
      setState(() {
        _aiBusy = false;
        _aiError = e.message;
        _aiNeedsSettings = e.needsSettings;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _aiBusy = false;
        _aiError = 'AI 판독 중 알 수 없는 오류가 발생했습니다. 다시 시도해 주세요.';
        _aiNeedsSettings = false;
      });
    }
  }

  void _applyAiMultiResult(
    AiMultiPillResult res, {
    int readCount = 1,
    bool lowConfidenceReread = false,
    String? ocrWarning,
    List<AiDbMatch>? precomputedMatches,
  }) {
    final matches = precomputedMatches ?? [for (final g in res.pills) matchAiPillGuess(widget.db, g)];
    final matchedItems = <PillItem>[];
    for (final m in matches) {
      final best = m.best;
      if (best != null) matchedItems.add(best);
    }
    final rules = matchedItems.isEmpty ? const <RedflagRule>[] : collectRiskRules(matchedItems);
    final settings = AiScope.maybeOf(context)?.store.settings ?? defaultAiServices.store.settings;
    setState(() {
      _aiBusy = false;
      _aiNeedsSettings = false;
      _aiResult = res;
      _aiMatches = matches;
      _aiRiskRules = rules;
      _aiLowConfidenceReread = lowConfidenceReread;
      _aiReadCount = readCount;
      _aiModelLabel = settings.modelLabel;
      _aiOcrWarning = ocrWarning;
      if (res.pills.isNotEmpty) {
        // AI 인식 개수를 약포지의 낱알 총 개수에 반영 (1 ~ 20정 범위)
        _pillTotal = res.pills.length.clamp(pillTotalMin, pillTotalMax).toInt();
        _aiError = null;
      } else {
        _aiError = '사진에서 알약을 찾지 못했습니다.${res.note.isNotEmpty ? ' (${res.note})' : ''} 약포지가 선명하게 보이도록 다시 촬영해 주세요.';
      }
    });
  }

  Widget _buildAiResultCard(BuildContext context, AppPalette p) {
    final res = _aiResult!;
    final matches = _aiMatches;
    final dangerWarning = _aiRiskRules.where((r) => r.severity != 'info').toList();
    final infoRules = _aiRiskRules.where((r) => r.severity == 'info').toList();
    final store = ConfirmedPillsScope.maybeOf(context);
    final matchedPills = [for (final m in matches) if (m.best != null) m];
    final confirmedAll =
        matchedPills.isNotEmpty && store != null && matchedPills.every((m) => store.isConfirmed(m.best!));
    final status = matchedPills.isEmpty
        ? PillResultStatus.readFailed
        : (confirmedAll ? PillResultStatus.confirmed : PillResultStatus.beforeSelect);
    return Container(
      key: const Key('multi-ai-result-card'),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
      decoration: appCardDecoration(p, radius: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ResultStatusLabel(
            key: const Key('multi-result-status-label'),
            status: status,
            candidateCount: matchedPills.length,
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Icon(Icons.fact_check_outlined, size: 17, color: p.navy),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  'AI 판독 결과 · ${res.pills.length}정',
                  key: const Key('multi-ai-result-title'),
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: p.ink),
                ),
              ),
            ],
          ),
          if (res.note.isNotEmpty) ...[
            const SizedBox(height: 3),
            Text(
              'AI 메모: ${res.note}',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: p.ink3, height: 1.35),
            ),
          ],
          if (_aiLowConfidenceReread) ...[
            const SizedBox(height: 8),
            AiRereadBanner(
              key: const Key('multi-ai-reread'),
              readCount: _aiReadCount,
            ),
          ],
          if (_aiOcrWarning != null) ...[
            const SizedBox(height: 8),
            AiOcrWarningBanner(
              key: const Key('multi-ai-ocr-warning'),
              warning: _aiOcrWarning!,
            ),
          ],
          if (dangerWarning.isNotEmpty) ...[
            const SizedBox(height: 10),
            for (final r in dangerWarning) ...[
              RiskBanner(key: Key('multi-ai-risk-${r.id}'), rule: r, dense: true),
              const SizedBox(height: 8),
            ],
          ],
          if (infoRules.isNotEmpty) ...[
            const SizedBox(height: 2),
            Text(
              '참고: ${infoRules.map((r) => r.title).join(' / ')}',
              key: const Key('multi-ai-risk-info'),
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: p.navy, height: 1.35),
            ),
            const SizedBox(height: 8),
          ],
          for (var i = 0; i < matches.length; i++) ...[
            if (i > 0) const SizedBox(height: 12),
            _buildAiMatchBlock(context, i, matches[i], p),
          ],
        ],
      ),
    );
  }

  Widget _buildAiMatchBlock(BuildContext context, int i, AiDbMatch m, AppPalette p) {
    final g = m.guess;
    final best = m.best;
    // v2.30.2 — 저신뢰·불확실·대량 일치 과신 차단 + 제형 정반대·약한 부분 각인 가드 + 마크/로고 감지 안내
    final ambiguousOverbroad = isAmbiguousOverbroadMatch(m);
    final mismatchGuard = m.guardedMismatch;
    final guarded = ambiguousOverbroad || mismatchGuard;
    final markDetected = isMarkDetectedGuess(
      frontImprint: g.frontImprint,
      backImprint: g.backImprint,
      note: g.note,
    );
    final guessLine = <String>[
      '앞 ${g.frontImprint.trim().isEmpty ? '-' : g.frontImprint.trim()}',
      '뒤 ${g.backImprint.trim().isEmpty ? '-' : g.backImprint.trim()}',
      if (m.shape != null) m.shape!,
      if (m.color != null) m.color!,
      if (m.color2 != null) '보조 ${m.color2!}',
      if (m.form != null) m.form!,
      if (m.line != null && m.line != lineUnknown) '분할선 ${m.line!}',
      if (g.name.trim().isNotEmpty) '약품명 ${g.name.trim()}',
    ].join(' · ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          key: Key('multi-ai-guess-$i'),
          padding: const EdgeInsets.fromLTRB(10, 7, 10, 7),
          decoration: BoxDecoration(
            color: p.track,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: p.navy,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      '#${i + 1}',
                      style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: Colors.white),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      guessLine,
                      style: TextStyle(fontSize: 12.3, fontWeight: FontWeight.w700, color: p.ink, height: 1.35),
                    ),
                  ),
                  if (g.confidence != null) ...[
                    const SizedBox(width: 4),
                    Text(
                      '${(g.confidence! * 100).round()}%',
                      style: TextStyle(fontSize: 10.8, fontWeight: FontWeight.w700, color: p.ink3),
                    ),
                  ],
                ],
              ),
              if (g.note.trim().isNotEmpty) ...[
                const SizedBox(height: 2),
                Text(
                  '메모: ${g.note.trim()}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11, fontWeight: FontWeight.w500, color: p.ink3, height: 1.3),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 8),
        if (markDetected) ...[
          MarkDetectedFlipBanner(key: Key('multi-mark-flip-banner-$i')),
          const SizedBox(height: 8),
        ],
        if (best != null && guarded) ...[
          // v2.30.2 — 대량 일치 + 저신뢰/불확실 · 제형 불일치 · 약한 부분 각인: 1순위 확정 카드를 기본으로
          // 크게 띄우지 않고 경고 박스 + '참고 후보 보기 (신뢰 낮음)' 접힘 뒤로 숨긴다.
          if (ambiguousOverbroad) ...[
            AmbiguousOverbroadWarning(
              key: Key('multi-ai-ambiguous-$i'),
              totalCount: m.result.totalCount,
            ),
            const SizedBox(height: 6),
          ],
          if (mismatchGuard) ...[
            ImprintMismatchWarning(
              key: Key('multi-ai-mismatch-$i'),
              formConflict: m.formConflict,
              weakImprintMismatch: m.weakImprintMismatch,
            ),
            const SizedBox(height: 6),
          ],
          if (m.similarImprintAlternatives.isNotEmpty) ...[
            SimilarImprintAlternativesSection(
              keyPrefix: 'multi-ai-similar-alt-$i',
              alternatives: m.similarImprintAlternatives,
            ),
            const SizedBox(height: 6),
          ],
          LowConfidenceCandidatesReveal(
            key: ValueKey('multi-ai-lowconf-$i-${g.frontImprint}-${g.backImprint}-${m.result.totalCount}'),
            keyPrefix: 'multi-ai-lowconf-$i',
            summary: 'DB 일치 ${m.result.totalCount}건',
            builder: (context) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // v2.29 — 루프마다 같은 'multi-ai-result-grid' 키가 중복되던 문제를 피하기 위해 접두어를 분리
                PillResultGrid(keyPrefix: 'multi-ai-result-$i', items: [best]),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton.icon(
                    key: Key('multi-misread-report-$i'),
                    onPressed: () => showMisreadReportSheet(
                      context,
                      source: 'multi',
                      aiReading: formatAiPillGuessReading(g),
                      selectedDrug: best.itemName,
                      model: _aiModelLabel.isEmpty ? '모델 정보 없음' : _aiModelLabel,
                    ),
                    icon: const Icon(Icons.flag_outlined, size: 15),
                    label: const Text('이 결과가 틀려요'),
                    style: TextButton.styleFrom(
                      foregroundColor: p.ink3,
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      minimumSize: const Size(0, 30),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ] else if (best != null) ...[
          Text(
            m.autoCorrected
                ? 'DB 일치 ${m.result.totalCount}건 · 자동 보정 ${m.autoCorrectionLabel}'
                : (m.matchedByName
                    ? 'DB 약품명 일치 ${m.result.totalCount}건'
                    : 'DB 일치 ${m.result.totalCount}건 · 1순위${m.relaxed ? ' (외형 제외)' : ''}'),
            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: p.greenFg, height: 1.3),
          ),
          if (m.autoCorrection != null) ...[
            const SizedBox(height: 6),
            AiAutoCorrectionBanner(
              key: Key('multi-ai-auto-correct-$i'),
              label: m.autoCorrection!.label,
            ),
          ],
          const SizedBox(height: 6),
          // v2.29 — 루프마다 같은 'multi-ai-result-grid' 키가 중복되던 문제를 피하기 위해 접두어를 분리
          PillResultGrid(keyPrefix: 'multi-ai-result-$i', items: [best]),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              key: Key('multi-misread-report-$i'),
              onPressed: () => showMisreadReportSheet(
                context,
                source: 'multi',
                aiReading: formatAiPillGuessReading(g),
                selectedDrug: best.itemName,
                model: _aiModelLabel.isEmpty ? '모델 정보 없음' : _aiModelLabel,
              ),
              icon: const Icon(Icons.flag_outlined, size: 15),
              label: const Text('이 결과가 틀려요'),
              style: TextButton.styleFrom(
                foregroundColor: p.ink3,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                minimumSize: const Size(0, 30),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
              ),
            ),
          ),
          if (m.similarImprintAlternatives.isNotEmpty) ...[
            const SizedBox(height: 8),
            SimilarImprintAlternativesSection(
              keyPrefix: 'multi-ai-similar-alt-$i',
              alternatives: m.similarImprintAlternatives,
            ),
          ],
        ] else ...[
          Container(
            key: Key('multi-ai-nomatch-$i'),
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
            decoration: BoxDecoration(
              color: p.amberSoft,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              'DB 일치 없음 · 약품명 검색으로 확인',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: p.amberFg, height: 1.35),
            ),
          ),
        ],
      ],
    );
  }
}

// ─────────────────── v9: 약포지의 낱알 총 개수 — 단일 1줄 스테퍼 카드 ───────────────────

/// 「약포지의 낱알 총 개수」 단일 1줄 스테퍼 카드
/// · 왼쪽: 라벨 '약포지의 낱알 총 개수'
/// · 오른쪽: [-] {count}정 [+] 수동 스테퍼 (기본 4정 · 1 ~ 20정)
///   - BookmarkStore와 분리 — 이 카드에 전달된 count만 표시한다
///   - 1정에서 [-] 비활성, 20정에서 [+] 비활성 (범위를 넘지 않음)
///   - isAnalyzing == true(2단계 AI 사진 판독 중)일 때만 개수 오른쪽([+] 버튼 왼쪽)에
///     작은 회색 원형 로딩 스피너 (15px · strokeWidth 2.2) — 평소(false)에는 표시하지 않는다
class PillCountCheckCard extends StatelessWidget {
  final int count;

  /// 2단계 AI 사진 판독 중일 때만 true (기본값 false) — true일 때만 스피너가 돈다.
  final bool isAnalyzing;

  /// [-] / [+] 버튼을 눌렀을 때 다음 개수 (1 ~ 20 범위로 계산된 값)를 전달한다.
  final ValueChanged<int>? onCountChanged;

  const PillCountCheckCard({
    super.key,
    required this.count,
    this.isAnalyzing = false,
    this.onCountChanged,
  });

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    final canMinus = count > pillTotalMin && onCountChanged != null;
    final canPlus = count < pillTotalMax && onCountChanged != null;

    return HairlineCard(
      key: const Key('multi-pill-counter-card'),
      padding: const EdgeInsets.fromLTRB(10, 10, 10, 10),
      child: Row(
        children: [
          Expanded(
            child: Text(
              '약포지의 낱알 총 개수',
              key: const Key('multi-pill-counter-label'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12.2,
                fontWeight: FontWeight.w800,
                color: p.ink,
                letterSpacing: -0.3,
              ),
            ),
          ),
          const SizedBox(width: 6),
          _CountStepButton(
            key: const Key('multi-pill-minus'),
            icon: Icons.remove_rounded,
            semanticsLabel: '개수 줄이기',
            enabled: canMinus,
            onTap: canMinus ? () => onCountChanged!(count - 1) : null,
          ),
          SizedBox(
            width: 42,
            child: Center(
              child: Text(
                '$count정',
                key: const Key('multi-pill-counter-text'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w800,
                  color: p.ink,
                  letterSpacing: -0.2,
                ),
              ),
            ),
          ),
          if (isAnalyzing) ...[
            const SizedBox(width: 5),
            SizedBox(
              key: const Key('multi-pill-spinner'),
              width: 15,
              height: 15,
              child: CircularProgressIndicator(
                strokeWidth: 2.2,
                color: p.ink3,
                backgroundColor: Colors.transparent,
              ),
            ),
            const SizedBox(width: 5),
          ],
          _CountStepButton(
            key: const Key('multi-pill-plus'),
            icon: Icons.add_rounded,
            semanticsLabel: '개수 늘리기',
            enabled: canPlus,
            onTap: canPlus ? () => onCountChanged!(count + 1) : null,
          ),
        ],
      ),
    );
  }
}

/// [-] / [+] 수동 카운터 스테퍼 버튼 (비활성 시 흐린 색 · 탭 불가)
class _CountStepButton extends StatelessWidget {
  final IconData icon;
  final String semanticsLabel;
  final bool enabled;
  final VoidCallback? onTap;

  const _CountStepButton({
    super.key,
    required this.icon,
    required this.semanticsLabel,
    required this.enabled,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    return Semantics(
      button: true,
      enabled: enabled,
      label: semanticsLabel,
      child: Material(
        color: p.track,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: enabled ? onTap : null,
          child: SizedBox(
            width: 32,
            height: 32,
            child: Icon(icon, size: 18, color: enabled ? p.navy : p.ink3),
          ),
        ),
      ),
    );
  }
}
