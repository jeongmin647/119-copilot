// 119 약물스캔 — 낱알 1정 탭 (v2.21: AI 오인식 자동 보정 배지 · v2.20: 뒷면 사진 선택 첨부로 앞·뒤 2장 AI 판독 · v2.14: A안 무테두리 + '최근 본 약' 가로 칩 · AI 카드 단계별 진행 표시 · 사진 확대)
//  · v2.21: AI 판독으로 채운 각인으로 DB 0건이면 혼동 그룹(H↔N↔M 등)으로 1글자 치환 후보를 자동 재검색하고,
//    결과 상단에 '오인식 자동 보정: NVR → HVR' 배지 표시 · 유사 각인 1탭 보정 칩에도 새 혼동 그룹 반영.
//  · v2.20: 기본은 기존처럼 1장(앞면)만 — 카드 아래 '+ 뒷면 사진 추가 (선택)' 버튼으로 원할 때만 뒷면 사진 1장을 더 첨부해
//    앞면+뒷면 2장을 한 번의 멀티모달 요청으로 판독한다. 2장이 모두 있으면 '앞면 + 뒷면 2장으로 정확도 높여서 판독합니다' 안내.
//    뒷면 사진은 썸네일(탭 확대) · 재촬영 · 삭제 가능, 1장만 보낼 때는 기존 동작 그대로(하위 호환).
//  · v2.14: 상세 시트를 열 때마다 RecentPillsStore(최대 6건)에 기록 · AI 스캔 카드 아래 '최근 본 약' 가로 스크롤 칩 → 탭하면 바로 상세 시트
//  · v2.11: AI 사진 스캔 카드에 선택·촬영 사진 미리보기 썸네일 추가 — 분석 중 + 완료 후 표시, [초기화]·새 사진 선택 시 깔끔히 갱신/초기화
//  · v2.10 2단계: AI 사진 스캔 카드가 실제 동작 — [카메라 찍기] · [사진첩] · [AI 설정] → AI가 읽은 앞·뒤 각인 · 모양 · 주색상 · 제형을 아래 칸에 자동 입력하고 오프라인 25,551건 DB 검색을 즉시 실행
//  · v7: 약품명 검색 예시 약물은 누를 수 없는 읽기 전용 표시 · v6: 2칸 세그먼트 순서 좌우 반전 — 각인 · 외형 검색(왼쪽 · 기본 선택) | 약품명 검색(오른쪽)
//  · 약품명 즉시 검색 (입력하는 대로 내장 식약처 DB 25,551건 부분 일치)
//  · 각인 · 외형 조건 검색 (앞·뒤 각인 + 모양·주색상·보조색상·제형·분할선)
//    - 상단(각인 입력창 바로 위): AI 사진 스캔 카드 — 오류/키 미설정 시 친절한 안내 배너 + [설정 열기]
//    - 기존 수동 검색은 그대로 유지 (AI 없이도 100% 동작)
//  · v4: 유사 각인 1탭 보정 칩 추가 · v3 벡터 아이콘/모양·색상 벡터 칩
//  · v2.0 안전 확신도 배지 + 대조 조건 1줄 캡션
//  · 목록 카드에는 해당 약만의 작은 고위험 배지 + 약 이미지 썸네일 표시
//    (전체 고위험 경고 배너는 카드를 눌러 상세 시트에서만 표시)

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
import '../core/recent_pills_store.dart';
import '../core/security_utils.dart';
import '../widgets/ai_scan_card.dart';
import '../widgets/common.dart';
import '../widgets/misread_report_sheet.dart';
import '../widgets/safety_guards.dart';
import 'pill_detail_sheet.dart';

class PillSearchTab extends StatefulWidget {
  final List<PillItem> db;

  /// 0 = 약품명 검색, 1 = 각인·외형 검색 (기본값: 현장에서 각인부터 찾기 쉽도록 1)
  final int initialMode;

  const PillSearchTab({super.key, required this.db, this.initialMode = 1});

  @override
  State<PillSearchTab> createState() => _PillSearchTabState();
}

class _PillSearchTabState extends State<PillSearchTab> with AutomaticKeepAliveClientMixin<PillSearchTab> {
  @override
  bool get wantKeepAlive => true;

  late int _mode;
  final TextEditingController _nameCtrl = TextEditingController();
  final TextEditingController _frontCtrl = TextEditingController();
  final TextEditingController _backCtrl = TextEditingController();
  final ScrollController _scrollCtrl = ScrollController();
  final GlobalKey _resultKey = GlobalKey();

  /// v2.29 — 약품명 검색 디바운스(180ms): 입력할 때마다 풀스캔하지 않는다.
  Timer? _nameDebounce;
  static const Duration nameSearchDebounce = Duration(milliseconds: 180);

  String _nameQuery = '';
  NameSearchResult? _nameResult;

  String? _color;
  String? _color2;
  String? _shape;
  String? _form;
  String? _line;

  bool _hasSearched = false;
  PillSearchResult? _result;
  PillConfidence? _confidence;
  String _summary = '';
  ImprintInputs? _inputs;

  /// 1탭 유사 각인 보정 제안 (정확 일치가 없거나 유사문자 보정에만 의존한 결과일 때)
  List<ImprintSuggestion> _suggestions = const [];

  /// v2.21 — AI 각인 오인식 자동 보정 결과 (자동 보정으로 찾은 경우에만 non-null → 결과 상단 배지)
  ImprintAutoCorrection? _autoCorrection;

  /// v2.30.2 — 소량 매칭 시 혼동 글자 보조 후보 (예: AC → AG · 디스텍정 등 2건)
  List<ImprintAutoCorrection> _similarImprintAlternatives = const [];

  /// v2.30.2 — 제형 정반대(정제 ↔ 캡슐) · 약한 내부 부분 각인 매칭 가드
  bool _formConflict = false;
  bool _weakImprintMismatch = false;

  /// v2.30.2 — 기기 OCR(ML Kit)이 읽은 2글자 이상 각인 (보조 후보 검색용)
  String? _aiDeviceOcrHint;

  /// v2.30.2 — 검색 회차 (접힘 상태를 검색마다 초기화하기 위한 키)
  int _searchSerial = 0;

  /// v2.10 2단계 — AI 사진 스캔 상태
  bool _aiBusy = false;
  String? _aiError;
  bool _aiNeedsSettings = false;
  AiSinglePillResult? _aiLastResult;

  /// v2.23 — 저신뢰 자동 재판독(최대 3회 다수결) 결과 · 마지막 판독 모델명 (오인식 신고용)
  bool _aiLowConfidenceReread = false;
  int _aiReadCount = 1;
  String _aiModelLabel = '';

  /// v2.24 — AI가 각인을 못 읽음(인식 실패) · v2.25 — 온디바이스 OCR 교차검증 불일치 경고 1줄
  bool _aiReadFailed = false;
  String? _aiOcrWarning;

  /// v2.20 — 낱알 1정 앞면 사진 (기존 v2.11 미리보기 바이트 그대로 · AI로 전송하는 바이트)
  Uint8List? _aiFrontBytes;
  String _aiFrontMime = 'image/jpeg';

  /// v2.20 — 선택으로 추가한 뒷면 사진 · 뒷면 소스 선택 펼침 상태
  Uint8List? _aiBackBytes;
  String _aiBackMime = 'image/jpeg';
  bool _aiBackOptionsExpanded = false;

  static const List<String> _searchExamples = ['타이레놀', '플라빅스', '노바스크', '비아그라', '아스피린'];

  @override
  void initState() {
    super.initState();
    _mode = widget.initialMode == 0 ? 0 : 1;
  }

  @override
  void dispose() {
    _nameDebounce?.cancel();
    _nameCtrl.dispose();
    _frontCtrl.dispose();
    _backCtrl.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  void _onNameChanged(String v) {
    final q = v.trim();
    // 입력 즉시 지우기 버튼·빈 상태 안내는 바로 반응하게 한다.
    setState(() {
      _nameQuery = q;
      if (q.isEmpty) _nameResult = null;
    });
    _nameDebounce?.cancel();
    if (q.isEmpty) return;
    _nameDebounce = Timer(nameSearchDebounce, () {
      if (!mounted) return;
      // v2.27 — 처방전과 같은 매칭 규칙(영문 약자↔한글·용량 우선 정렬·유사 이름 보정)의 통합 검색
      final res = searchDrugNameMatch(widget.db, q, limit: 40);
      if (!mounted) return;
      setState(() => _nameResult = res);
    });
  }

  void _clearName() {
    _nameDebounce?.cancel();
    _nameCtrl.clear();
    _onNameChanged('');
  }

  Future<void> _pickOption(
    String title,
    List<String> options,
    String? current,
    ValueChanged<String?> onPicked,
  ) async {
    final picked = await showOptionPickerSheet(
      context,
      title: title,
      options: options,
      selected: current,
    );
    if (!mounted || picked == null) return;
    setState(() {
      onPicked(picked.isEmpty ? null : picked);
    });
    if (_hasSearched) {
      _runImprintSearch(warnIfEmpty: false);
    }
  }

  void _runImprintSearch({bool warnIfEmpty = true, bool fromAi = false}) {
    FocusManager.instance.primaryFocus?.unfocus();
    final inputs = normalizeImprintInputs(_frontCtrl.text, _backCtrl.text, _line);
    final lineNorm = normalizeLineValue(inputs.effectiveLine);
    final lineForCond = (lineNorm != null && lineNorm != lineUnknown) ? inputs.effectiveLine : null;
    final hasAny = inputs.front.isNotEmpty ||
        inputs.back.isNotEmpty ||
        _color != null ||
        _color2 != null ||
        _shape != null ||
        _form != null ||
        lineForCond != null;

    if (!hasAny) {
      if (warnIfEmpty) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            const SnackBar(
              content: Text('앞·뒤 각인이나 모양·색상·제형·분할선 중 하나 이상을 입력·선택해 주세요.'),
            ),
          );
      }
      return;
    }

    final prevCorr = _autoCorrection;
    final tryAutoCorrect = fromAi ||
        (prevCorr != null &&
            prevCorr.fromFront == inputs.front &&
            prevCorr.fromBack == inputs.back);

    PillSearchResult rawResult;
    ImprintAutoCorrection? autoCorr;
    if (tryAutoCorrect) {
      // v2.21 — AI 판정: 먼저 원래 AI가 읽은 각인으로 정확/부분 매칭만 시도한다 (유사문자 자동 fallback 제외).
      rawResult = searchLocalPillDb(
        widget.db,
        frontTxt: inputs.front,
        backTxt: inputs.back,
        color: _color,
        shape: _shape,
        form: _form,
        line: inputs.effectiveLine,
        color2: _color2,
        allowSimilar: false,
        aiConfidence: _aiLastResult?.confidence,
      );
      if (rawResult.totalCount == 0) {
        // v2.21 — 0건 + 각인 2글자 이상이면 혼동 그룹 1글자 치환 후보로 자동 재검색
        autoCorr = findAutoCorrectedImprintMatch(
          widget.db,
          frontTxt: inputs.front,
          backTxt: inputs.back,
          color: _color,
          shape: _shape,
          form: _form,
          line: inputs.effectiveLine,
          color2: _color2,
          aiConfidence: _aiLastResult?.confidence,
        );
      }
    } else {
      rawResult = searchLocalPillDb(
        widget.db,
        frontTxt: inputs.front,
        backTxt: inputs.back,
        color: _color,
        shape: _shape,
        form: _form,
        line: inputs.effectiveLine,
        color2: _color2,
        aiConfidence: _aiLastResult?.confidence,
      );
    }

    // 정확 일치가 1건 이상 있어도 혼동 문자(H↔N·6↔9·M↔W 등)를 1글자 바꾸면 다른 DB 각인이 되는
    // '혼동 이웃'이 있으면 항상 '혹시 이 각인인가요?' 1탭 칩을 보여 준다. (자동 보정은 기존처럼 0건일 때만)
    // 정확 일치가 1건 이상 있어도 혼동 이웃이 있으면 '혹시 이 각인인가요?' 1탭 칩을 보여 준다 (v2.23 H7).
    var suggestions = const <ImprintSuggestion>[];
    final result = autoCorr?.result ?? rawResult;
    final hasImprintInput = inputs.front.isNotEmpty || inputs.back.isNotEmpty;

    // v2.30.2 — AI가 읽은 제형과 정반대(정제 ↔ 캡슐)인 후보를 처리하고,
    // 외형 제외 fallback에서 다른 단어 중간에 걸린 약한 부분 각인 매칭인지 판정한다.
    var displayResult = result;
    var formConflict = false;
    var weakImprintMismatch = false;
    final aiReading = _aiLastResult;
    if (autoCorr == null && aiReading != null && hasImprintInput && result.totalCount > 0) {
      final adj = adjustOppositeDosageFormCandidates(result, aiReading.form);
      if (adj.reordered) displayResult = adj.result;
      formConflict = adj.formConflict;
      if (displayResult.items.isNotEmpty && (!displayResult.isStrictMatch || adj.reordered)) {
        weakImprintMismatch = isWeakSubstringImprintMatch(
          item: displayResult.items.first,
          frontTxt: inputs.front,
          backTxt: inputs.back,
        );
      }
    }

    if (autoCorr == null && hasImprintInput) {
      suggestions = suggestConfusableImprints(
        widget.db,
        frontTxt: inputs.front,
        backTxt: inputs.back,
        color: _color,
        shape: _shape,
        form: _form,
        line: inputs.effectiveLine,
        color2: _color2,
        limit: 3,
      );
      // v2.29.1 — matchedNote가 결과별 복사본으로 격리되어(v2.29) 제안 칩 탐색이 실제 결과 메모를 건드리지 않는다.
      // 같은 검색을 한 번 더 돌리던 헛스캔 제거 — rawResult(또는 autoCorr.result)를 그대로 쓴다.
    }

    // v2.30.2 — 소량 매칭(1~5건) + AI 판독이 한쪽 면만/신뢰도 ≤ 75%/불확실 메모면 혼동 글자 보조 후보를 함께 찾는다.
    // · 기기 OCR(ML Kit)이 2글자 이상 각인을 읽었거나 메모에 괄호 후보(예: A/C 가능)가 있고
    //   AI가 1글자 이하로 흘렸거나 저신뢰(≤ 75%)면 그 후보도 함께 검색한다.
    var similarAlternatives = const <ImprintAutoCorrection>[];
    if (autoCorr == null &&
        hasImprintInput &&
        result.totalCount > 0 &&
        aiReading != null &&
        inputs.front == aiReading.frontImprint.trim() &&
        inputs.back == aiReading.backImprint.trim()) {
      similarAlternatives = findSimilarImprintAlternatives(
        widget.db,
        frontTxt: inputs.front,
        backTxt: inputs.back,
        shape: _shape,
        color: _color,
        form: _form,
        line: inputs.effectiveLine,
        color2: _color2,
        aiConfidence: aiReading.confidence,
        note: aiReading.note,
        deviceOcrHint: _aiDeviceOcrHint,
        primaryTotalCount: result.totalCount,
      );
      // 보조 후보 섹션이 대신 보여 주므로 기존 1탭 칩 박스는 중복해서 띄우지 않는다.
      if (similarAlternatives.isNotEmpty) suggestions = const [];
    }

    final backNone = isBackMarkedNone(_backCtrl.text);
    // v2.21 — 자동 보정으로 찾은 경우 확신도·대조 조건 요약은 보정된 각인 기준으로 계산한다.
    final effFront = autoCorr?.toFront ?? inputs.front;
    final effBack = autoCorr?.toBack ?? inputs.back;
    final confidence = calcPillConfidence(
      displayResult.items,
      displayResult.totalCount,
      frontClean: effFront,
      backClean: effBack,
      color: _color,
      shape: _shape,
      form: _form,
      line: inputs.effectiveLine,
      color2: _color2,
      isStrictMatch: displayResult.isStrictMatch,
      backMarkedNone: backNone,
      autoCorrected: autoCorr != null,
    );
    final summary = buildPillConditionSummary(
      frontClean: effFront,
      backClean: effBack,
      color: _color,
      shape: _shape,
      form: _form,
      line: inputs.effectiveLine,
      color2: _color2,
      items: displayResult.items,
      backMarkedNone: backNone,
    );
    setState(() {
      _hasSearched = true;
      _result = displayResult;
      _confidence = confidence;
      _summary = summary;
      _inputs = inputs;
      _suggestions = suggestions;
      _similarImprintAlternatives = similarAlternatives;
      _formConflict = formConflict;
      _weakImprintMismatch = weakImprintMismatch;
      _autoCorrection = autoCorr;
      _searchSerial += 1;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = _resultKey.currentContext;
      if (!mounted || ctx == null) return;
      Scrollable.ensureVisible(
        ctx,
        duration: const Duration(milliseconds: 320),
        curve: Curves.easeOutCubic,
        alignment: 0.04,
      );
    });
  }

  /// v2.30.2 — 혼동 글자 보조 후보를 탭하면 그 각인으로 입력칸을 바꾸고 바로 다시 검색한다.
  void _applySimilarAlternative(ImprintAutoCorrection alt) {
    final inputs = _inputs;
    if (inputs != null) {
      if (inputs.front.isNotEmpty) {
        _frontCtrl.text = alt.toFront;
        _frontCtrl.selection = TextSelection.collapsed(offset: alt.toFront.length);
      }
      if (inputs.back.isNotEmpty) {
        _backCtrl.text = alt.toBack;
        _backCtrl.selection = TextSelection.collapsed(offset: alt.toBack.length);
      }
    }
    _runImprintSearch(warnIfEmpty: false);
  }

  /// 제안 칩을 누르면 입력한 각인을 제안 각인으로 바꾸고 바로 다시 검색한다.
  void _applySuggestion(ImprintSuggestion s) {
    final inputs = _inputs;
    if (inputs != null) {
      if (inputs.front.isNotEmpty) {
        _frontCtrl.text = s.front;
        _frontCtrl.selection = TextSelection.collapsed(offset: s.front.length);
      }
      if (inputs.back.isNotEmpty) {
        _backCtrl.text = s.back;
        _backCtrl.selection = TextSelection.collapsed(offset: s.back.length);
      }
    }
    _runImprintSearch(warnIfEmpty: false);
  }

  void _resetImprint() {
    _frontCtrl.clear();
    _backCtrl.clear();
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _color = null;
      _color2 = null;
      _shape = null;
      _form = null;
      _line = null;
      _hasSearched = false;
      _result = null;
      _confidence = null;
      _summary = '';
      _inputs = null;
      _suggestions = const [];
      _similarImprintAlternatives = const [];
      _formConflict = false;
      _weakImprintMismatch = false;
      _autoCorrection = null;
      _searchSerial += 1;
      // v2.11: 사진 미리보기·AI 판독 상태도 함께 초기화 (v2.20: 앞면·뒷면 2장 모두)
      _aiFrontBytes = null;
      _aiFrontMime = 'image/jpeg';
      _aiBackBytes = null;
      _aiBackMime = 'image/jpeg';
      _aiBackOptionsExpanded = false;
      _aiLastResult = null;
      _aiError = null;
      _aiNeedsSettings = false;
      _aiLowConfidenceReread = false;
      _aiReadCount = 1;
      _aiModelLabel = '';
      _aiReadFailed = false;
      _aiOcrWarning = null;
      _aiDeviceOcrHint = null;
      _formConflict = false;
      _weakImprintMismatch = false;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollCtrl.hasClients) _scrollCtrl.jumpTo(0);
    });
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final recent = _buildRecentSection(context);
    return ListView(
      controller: _scrollCtrl,
      padding: EdgeInsets.zero,
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      children: [
        const ScreenHeader(
          icon: Icons.medication_outlined,
          title: '낱알 1정',
          subtitle: '오프라인 DB 25,551건',
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 10, 20, 28),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildModeToggle(),
              const SizedBox(height: 14),
              if (_mode == 0) ...[
                if (recent != null) ...[
                  recent,
                  const SizedBox(height: 14),
                ],
                ..._buildNameMode(context),
              ] else ..._buildImprintMode(context),
              const SizedBox(height: 16),
              const DisclaimerBox(),
            ],
          ),
        ),
      ],
    );
  }

  /// v2.14 — 최근 본 약 가로 스크롤 칩 (없으면 null → 섹션 숨김)
  Widget? _buildRecentSection(BuildContext context) {
    final store = RecentPillsScope.maybeOf(context);
    if (store == null || store.items.isEmpty) return null;
    final p = AppPalette.of(context);
    final items = store.items;
    return Container(
      key: const Key('recent-pills-section'),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
      decoration: appCardDecoration(p, radius: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.history_rounded, size: 16, color: p.navy),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '최근 본 약',
                  style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800, color: p.ink, letterSpacing: -0.2),
                ),
              ),
              Text(
                '${items.length}건',
                style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: p.ink3),
              ),
            ],
          ),
          const SizedBox(height: 10),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (var i = 0; i < items.length; i++) ...[
                  if (i > 0) const SizedBox(width: 8),
                  _RecentPillChip(
                    key: Key('recent-pill-$i'),
                    item: items[i],
                    onTap: () {
                      final rules = matchRedflagsForItems([items[i]], limit: 1);
                      showPillDetailSheet(context, items[i], rules: rules);
                    },
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// v2.20 — AI 사진 스캔 카드 (앞면 1장 기본 · '+ 뒷면 사진 추가 (선택)'으로 뒷면 1장 더 첨부해 2장 판독 가능)
  Widget _buildAiScanCard(BuildContext context) {
    final scope = AiScope.maybeOf(context);
    final settings = scope?.store.settings ?? defaultAiServices.store.settings;
    final res = _aiLastResult;
    final hasBack = _aiBackBytes != null;
    // v2.30.2 — 마크/로고만 읽혔고 반대면 각인이 비어 있으면 '뒤집어서 반대면 촬영' 안내
    final markDetected = res != null &&
        isMarkDetectedGuess(frontImprint: res.frontImprint, backImprint: res.backImprint, note: res.note);
    Widget? footer;
    if (res != null && _aiError == null && !_aiBusy) {
      footer = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          KeyedSubtree(
            key: const Key('search-ai-result'),
            child: AiResultLine(
              text: _describeAiSingleResult(res),
              detail: _aiDetailLine(res),
            ),
          ),
          if (_aiLowConfidenceReread) ...[
            const SizedBox(height: 6),
            AiRereadBanner(
              key: const Key('search-ai-reread'),
              readCount: _aiReadCount,
            ),
          ],
          if (_aiOcrWarning != null) ...[
            const SizedBox(height: 6),
            AiOcrWarningBanner(
              key: const Key('search-ai-ocr-warning'),
              warning: _aiOcrWarning!,
            ),
          ],
        ],
      );
    } else if (_aiReadFailed && !_aiBusy) {
      footer = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ResultStatusLabel(
            key: const Key('search-ai-status-label'),
            status: PillResultStatus.readFailed,
          ),
          if (markDetected) ...[
            const SizedBox(height: 6),
            MarkDetectedFlipBanner(
              key: const Key('search-mark-flip-banner'),
              onAction: () => setState(() => _aiBackOptionsExpanded = true),
              actionLabel: hasBack ? '뒷면 다시 찍기' : '뒷면 사진 추가',
            ),
          ],
        ],
      );
    }
    return AiScanCard(
      prefix: 'search',
      title: 'AI 사진 스캔',
      description: '사진으로 각인·외형 판독 → 오프라인 DB 대조',
      icon: Icons.photo_camera_outlined,
      busy: _aiBusy,
      busyText: 'AI가 각인을 읽는 중…',
      error: _aiError,
      errorNeedsSettings: _aiNeedsSettings,
      statusLine: 'AI: ${settings.cardStatusLine}',
      previewBytes: _aiFrontBytes,
      previewLabel: _aiFrontBytes == null ? null : (hasBack ? '앞면 사진' : 'AI로 전송한 사진'),
      backBytes: _aiBackBytes,
      onAddBackToggle: () => setState(() => _aiBackOptionsExpanded = !_aiBackOptionsExpanded),
      backOptionsExpanded: _aiBackOptionsExpanded,
      onBackCamera: () => _pickAiPhoto(isBack: true, fromCamera: true),
      onBackGallery: () => _pickAiPhoto(isBack: true, fromCamera: false),
      onBackRemove: _removeAiBackPhoto,
      onCamera: () => _pickAiPhoto(isBack: false, fromCamera: true),
      onGallery: () => _pickAiPhoto(isBack: false, fromCamera: false),
      footer: footer,
    );
  }

  /// v2.20 — 사진 1장 선택(앞면 또는 선택 첨부한 뒷면) → 앞면이 있으면 바로 AI 판독
  Future<void> _pickAiPhoto({required bool isBack, required bool fromCamera}) async {
    if (_aiBusy) return;
    final services = aiServicesOf(context);
    final settings = services.store.settings;
    if (!settings.isConfigured) {
      setState(() {
        _aiError = 'AI 설정을 먼저 완료해 주세요 — ${settings.missingHint}';
        _aiNeedsSettings = true;
        _aiLastResult = null;
        _aiFrontBytes = null;
        _aiBackBytes = null;
        _aiBackOptionsExpanded = false;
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
        _aiLastResult = null;
        if (isBack) {
          _aiBackBytes = null;
        } else {
          _aiFrontBytes = null;
        }
      });
      return;
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _aiError = '사진을 가져오지 못했습니다. 다시 시도해 주세요.';
        _aiNeedsSettings = false;
        _aiLastResult = null;
        if (isBack) {
          _aiBackBytes = null;
        } else {
          _aiFrontBytes = null;
        }
      });
      return;
    }
    if (image == null) return; // 사용자가 촬영 · 선택을 취소
    if (isBack) {
      setState(() {
        _aiBackBytes = image!.bytes;
        _aiBackMime = image.mimeType;
        _aiBackOptionsExpanded = false;
        _aiError = null;
        _aiNeedsSettings = false;
      });
      // 앞면 사진이 이미 있으면 앞면+뒷면 2장으로 바로 다시 판독한다.
      if (_aiFrontBytes != null) await _analyzeSinglePill();
      return;
    }
    setState(() {
      _aiFrontBytes = image!.bytes;
      _aiFrontMime = image.mimeType;
      _aiError = null;
      _aiNeedsSettings = false;
    });
    await _analyzeSinglePill();
  }

  /// v2.20 — 선택 첨부한 뒷면 사진 삭제
  void _removeAiBackPhoto() {
    if (_aiBusy) return;
    setState(() {
      _aiBackBytes = null;
      _aiBackMime = 'image/jpeg';
      _aiBackOptionsExpanded = false;
      _aiError = null;
      _aiNeedsSettings = false;
    });
  }

  /// v2.20 — 앞면만 있으면 기존 1장 판독, 앞면+뒷면 2장이면 한 번의 멀티모달 요청으로 2장 판독(하위 호환)
  Future<void> _analyzeSinglePill() async {
    if (_aiBusy) return;
    final front = _aiFrontBytes;
    final back = _aiBackBytes;
    if (front == null && back == null) return;
    final services = aiServicesOf(context);
    final settings = services.store.settings;
    if (!settings.isConfigured) {
      setState(() {
        _aiError = 'AI 설정을 먼저 완료해 주세요 — ${settings.missingHint}';
        _aiNeedsSettings = true;
        _aiLastResult = null;
        _aiFrontBytes = null;
        _aiBackBytes = null;
        _aiBackOptionsExpanded = false;
      });
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _aiBusy = true;
      _aiError = null;
      _aiNeedsSettings = false;
      _aiLastResult = null;
      _aiBackOptionsExpanded = false;
      _aiReadFailed = false;
      _aiOcrWarning = null;
      _aiDeviceOcrHint = null;
    });
    try {
      Future<AiSinglePillResult> callAi() async {
        if (front != null && back != null) {
          return services.client.analyzeSinglePill(
            settings,
            front,
            mimeType: _aiFrontMime,
            backImageBytes: back,
            backMimeType: _aiBackMime,
          );
        } else if (front != null) {
          return services.client.analyzeSinglePill(settings, front, mimeType: _aiFrontMime);
        } else {
          return services.client.analyzeSinglePill(settings, back!, mimeType: _aiBackMime);
        }
      }

      // v2.23 — 1차 판독 뒤 저신뢰(각인 없음 · 분할선 모름 · 외형 모두 모름 · DB 0건 · 후보 6건 이상 + 이름 불일치)면
      // 같은 사진을 2회 더 판독해 필드별 다수결로 합친다. 고신뢰면 1회로 끝내 평소 속도를 유지한다.
      final first = await callAi();
      if (!mounted) return;
      final probe = probeAiSingleReading(widget.db, first);
      final lowConfidence = probe.isLowConfidence;
      final readings = <AiSinglePillResult>[first];
      if (lowConfidence) {
        for (var i = 0; i < aiRereadExtraCount; i++) {
          try {
            final extra = await callAi();
            if (!mounted) return;
            readings.add(extra);
          } catch (_) {
            // 추가 재판독 실패는 무시하고 지금까지 모은 판독값으로 진행한다.
            break;
          }
        }
      }
      final res = readings.length >= 2 ? mergeSingleReadings(readings) : first;
      // v2.25 — 온디바이스 OCR 교차검증 (경고 표시) · v2.30.2 — 기기 OCR이 읽은 2글자 이상 각인을 보조 후보 검색에도 넘긴다.
      // · AI가 1글자 이하로 흘렸거나 저신뢰(≤ 75%)일 때만 보조 후보로 쓰인다 (기기 밖으로 사진을 보내지 않음).
      String? ocrWarning;
      String? deviceOcrHint;
      try {
        final ocrBytes = front ?? back;
        final ocrReader = services.ocrReader;
        if (ocrReader != null && ocrBytes != null && res.hasImprint) {
          final ocrRes = await ocrReader
              .readImprint(ocrBytes)
              .timeout(const Duration(seconds: 4), onTimeout: () => null);
          final ocrTokens = ocrImprintTokens(ocrRes?.text ?? '');
          if (ocrTokens.isNotEmpty) deviceOcrHint = ocrTokens.join(' ');
          final check = crossCheckImprintOcr(
            ocrText: ocrRes?.text ?? '',
            aiFrontImprint: res.frontImprint,
            aiBackImprint: res.backImprint,
          );
          if (check != null && check.mismatch) ocrWarning = check.warning;
        }
      } catch (_) {
        // OCR 실패는 조용히 무시 (경고만 못 띄운다)
      }
      if (!mounted) return;
      _applyAiSingleResult(
        res,
        readCount: readings.length,
        lowConfidenceReread: lowConfidence,
        ocrWarning: ocrWarning,
        deviceOcrHint: deviceOcrHint,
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

  void _applyAiSingleResult(
    AiSinglePillResult res, {
    int readCount = 1,
    bool lowConfidenceReread = false,
    String? ocrWarning,
    String? deviceOcrHint,
  }) {
    final front = res.frontImprint.trim();
    final back = res.backImprint.trim();
    final shape = matchAiOptionValue(res.shape, shapeOptions);
    final color = matchAiOptionValue(res.color, colorOptions);
    final color2 = matchAiOptionValue(res.color2, colorOptions);
    final form = matchAiOptionValue(res.form, formOptions);
    final lineNorm = normalizeLineValue(res.line);
    final line = (lineNorm != null && lineNorm != lineUnknown) ? lineNorm : null;
    final settings = AiScope.maybeOf(context)?.store.settings ?? defaultAiServices.store.settings;
    _frontCtrl.text = front;
    _frontCtrl.selection = TextSelection.collapsed(offset: front.length);
    _backCtrl.text = back;
    _backCtrl.selection = TextSelection.collapsed(offset: back.length);
    final hasImprint = front.isNotEmpty || back.isNotEmpty;
    setState(() {
      _shape = shape;
      _color = color;
      _color2 = color2;
      _form = form;
      _line = line;
      _aiBusy = false;
      _aiLastResult = res;
      _aiNeedsSettings = false;
      _aiLowConfidenceReread = lowConfidenceReread;
      _aiReadCount = readCount;
      _aiModelLabel = settings.modelLabel;
      _aiReadFailed = !hasImprint;
      _aiOcrWarning = ocrWarning;
      _aiDeviceOcrHint = deviceOcrHint;
      _aiError = hasImprint
          ? null
          : '사진에서 각인을 읽지 못했습니다.${res.note.isNotEmpty ? ' (${res.note})' : ''} 밝은 곳에서 알약에 가깝게 다시 촬영해 주세요.';
    });
    if (hasImprint) {
      // AI가 읽은 각인 · 외형을 입력칸에 채운 뒤 오프라인 DB 검색을 즉시 실행한다.
      // v2.21 — AI 판독 검색이므로 DB 0건 시 혼동 그룹 1글자 치환 자동 보정을 시도한다.
      _runImprintSearch(warnIfEmpty: false, fromAi: true);
    }
  }

  /// v2.23 H9 — 이 결과가 틀려요 → 오인식 신고 시트 (사진 저장 없음 · 판독값·정답만 로컬 기록)
  void _openMisreadReport(PillItem item) {
    final reading = _aiLastResult != null
        ? formatAiSingleReading(_aiLastResult!)
        : 'AI 판독 없음 (수동 검색)';
    showMisreadReportSheet(
      context,
      source: 'single',
      aiReading: reading,
      selectedDrug: item.itemName,
      model: _aiModelLabel.isEmpty ? '수동 검색 (모델 없음)' : _aiModelLabel,
    );
  }

  String _describeAiSingleResult(AiSinglePillResult r) {
    final parts = <String>[
      '앞 ${r.frontImprint.trim().isEmpty ? '-' : r.frontImprint.trim()}',
      '뒤 ${r.backImprint.trim().isEmpty ? '-' : r.backImprint.trim()}',
      if (_shape != null) _shape!,
      if (_color != null) _color!,
      if (_color2 != null) _color2!,
      if (_form != null) _form!,
    ];
    return 'AI 판독: ${parts.join(' · ')}';
  }

  String? _aiDetailLine(AiSinglePillResult r) {
    final bits = <String>[];
    if (_autoCorrection != null) bits.add('오인식 자동 보정: ${_autoCorrection!.label}');
    if (_line != null && _line != lineUnknown) bits.add('분할선 $_line');
    if (r.confidence != null) bits.add('판독 확신도 ${(r.confidence! * 100).round()}%');
    if (r.note.isNotEmpty) bits.add('메모: ${r.note}');
    return bits.isEmpty ? null : bits.join(' · ');
  }

  Widget _buildModeToggle() {
    final p = AppPalette.of(context);
    return Container(
      key: const Key('search-toggle-bar'),
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: p.track,
        borderRadius: BorderRadius.circular(14),
        // v2.28 — 입력창과 같은 슬레이트 테두리(#64748B · 1.3px)로 세그먼트 바 외곽 경계를 선명하게
        border: Border.all(color: p.inputBorder, width: appInputBorderWidth),
      ),
      child: Row(
        children: [
          Expanded(
            child: _SegmentButton(
              key: const Key('search-mode-imprint'),
              label: '각인 · 외형 검색',
              icon: Icons.tune_rounded,
              active: _mode == 1,
              onTap: () {
                FocusManager.instance.primaryFocus?.unfocus();
                setState(() => _mode = 1);
              },
            ),
          ),
          Expanded(
            child: _SegmentButton(
              key: const Key('search-mode-name'),
              label: '약품명 검색',
              icon: Icons.search_rounded,
              active: _mode == 0,
              onTap: () {
                FocusManager.instance.primaryFocus?.unfocus();
                setState(() => _mode = 0);
              },
            ),
          ),
        ],
      ),
    );
  }

  // ────────────────────────────── 약품명 즉시 검색 ──────────────────────────────

  List<Widget> _buildNameMode(BuildContext context) {
    final p = AppPalette.of(context);
    final widgets = <Widget>[
      TextField(
        key: const Key('search-name-field'),
        controller: _nameCtrl,
        onChanged: _onNameChanged,
        textInputAction: TextInputAction.search,
        style: TextStyle(color: p.ink, fontSize: 14.5, fontWeight: FontWeight.w600),
        decoration: appInputDecoration(
          p,
          hintText: '약품명 · 성분명 (예: 타이레놀)',
          prefixIcon: Icon(Icons.search_rounded, color: p.ink3),
          suffixIcon: _nameQuery.isEmpty
              ? null
              : IconButton(
                  tooltip: '지우기',
                  onPressed: _clearName,
                  icon: Icon(Icons.close_rounded, color: p.ink3),
                ),
        ),
      ),
      const SizedBox(height: 12),
    ];

    if (_nameQuery.isEmpty) {
      widgets.add(
        HairlineCard(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 15),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '약품명 일부만 입력해도 바로 찾습니다',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: p.ink),
              ),
            ],
          ),
        ),
      );
      widgets.add(const SizedBox(height: 12));
      widgets.add(const SectionLabel('검색 예시'));
      widgets.add(const SizedBox(height: 8));
      widgets.add(
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: _searchExamples
              .map((word) => ExampleChip(key: Key('search-example-$word'), label: word))
              .toList(),
        ),
      );
      return widgets;
    }

    final res = _nameResult;
    if (res == null || res.items.isEmpty) {
      widgets.add(
        EmptyStateCard(
          icon: Icons.search_off_rounded,
          title: '‘$_nameQuery’와 일치하는 약품이 없습니다',
          message: '제형·용량을 빼고 이름 또는 성분명으로 다시 검색해 보세요',
        ),
      );
      return widgets;
    }

    final countText = res.similarName
        ? (res.totalCount > res.items.length
            ? '‘$_nameQuery’ 유사 이름 후보 ${res.totalCount}건 · 확인 필요 · 상위 ${res.items.length}건 표시'
            : '‘$_nameQuery’ 유사 이름 후보 ${res.totalCount}건 · 확인 필요')
        : (res.totalCount > res.items.length
            ? '‘$_nameQuery’ 이름 일치 ${res.totalCount}건 · 상위 ${res.items.length}건 표시'
            : '‘$_nameQuery’ 이름 일치 ${res.totalCount}건');
    if (res.similarName) {
      // v2.27 — 유사 이름 1글자 오독 보정 결과는 절대 '이름 일치'로 표시하지 않고 주황 경고로 알린다 (처방전과 같은 안전 원칙)
      widgets.add(
        Row(
          key: const Key('name-similar-warning'),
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
      );
      widgets.add(const SizedBox(height: 8));
      widgets.add(
        Row(
          key: const Key('name-similar-count'),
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
      );
    } else {
      widgets.add(ResultCountLine(text: countText));
    }
    widgets.add(const SizedBox(height: 8));
    widgets.add(PillResultGrid(
      keyPrefix: 'name-result',
      items: res.items,
      pathLabels: res.similarName ? const [rxPathSimilarName] : const [],
    ));
    return widgets;
  }

  // ────────────────────────────── 각인 · 외형 검색 ──────────────────────────────

  List<Widget> _buildImprintMode(BuildContext context) {
    final p = AppPalette.of(context);
    final recent = _buildRecentSection(context);
    final hasResult = _hasSearched && _result != null && _confidence != null;
    final widgets = <Widget>[
      // v2.10: AI 사진 스캔 카드 — 각인 입력창 바로 위에서 카메라 · 사진첩
      _buildAiScanCard(context),
      if (recent != null) ...[
        const SizedBox(height: 12),
        recent,
      ],
      const SizedBox(height: 12),
    ];
    // v2.24 — 결과가 있으면 상태 라벨·후보 그리드를 입력칸보다 위에 두어 첫 화면에 사진·버튼·결과가 보이게 한다.
    if (hasResult) {
      widgets.addAll(_buildImprintResultSection(context, p));
      widgets.add(const SizedBox(height: 16));
      widgets.add(_buildImprintInputCard(context, p));
      widgets.add(const SizedBox(height: 12));
      widgets.add(_buildImprintActionRow());
    } else {
      widgets.add(_buildImprintInputCard(context, p));
      widgets.add(const SizedBox(height: 12));
      widgets.add(_buildImprintActionRow());
      widgets.add(const SizedBox(height: 12));
      widgets.add(_buildCompactSearchHelp(p));
    }
    return widgets;
  }

  /// v2.24 — 각인·외형 입력 카드 (문구 다이어트)
  Widget _buildImprintInputCard(BuildContext context, AppPalette p) {
    return HairlineCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SectionLabel('각인 입력'),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: TextField(
                  key: const Key('search-front-field'),
                  controller: _frontCtrl,
                  textCapitalization: TextCapitalization.characters,
                  textInputAction: TextInputAction.next,
                  style: TextStyle(color: p.ink, fontSize: 14.5, fontWeight: FontWeight.w600),
                  decoration: appInputDecoration(p, hintText: '앞면 각인'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: TextField(
                  key: const Key('search-back-field'),
                  controller: _backCtrl,
                  textCapitalization: TextCapitalization.characters,
                  textInputAction: TextInputAction.search,
                  onSubmitted: (_) => _runImprintSearch(),
                  style: TextStyle(color: p.ink, fontSize: 14.5, fontWeight: FontWeight.w600),
                  decoration: appInputDecoration(p, hintText: '뒷면 각인'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            '한쪽 각인만 보여도 검색 · 뒷면 없음은 ‘없음’ 입력',
            style: TextStyle(fontSize: 12, color: p.ink3, height: 1.35, fontWeight: FontWeight.w500),
          ),
          const SizedBox(height: 12),
          const Divider(height: 1),
          const SizedBox(height: 12),
          const SectionLabel('외형 조건 (선택)'),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _FilterChipButton(
                key: const Key('filter-shape'),
                label: '모양',
                value: _shape,
                visual: PillVisualKind.shape,
                onTap: () => _pickOption('모양 선택', shapeOptions, _shape, (v) => _shape = v),
              ),
              _FilterChipButton(
                key: const Key('filter-color'),
                label: '주색상',
                value: _color,
                visual: PillVisualKind.color,
                onTap: () => _pickOption('주색상 선택', colorOptions, _color, (v) => _color = v),
              ),
              _FilterChipButton(
                key: const Key('filter-color2'),
                label: '보조색상',
                value: _color2,
                visual: PillVisualKind.color,
                onTap: () => _pickOption('보조색상 선택 (2색 캡슐)', colorOptions, _color2, (v) => _color2 = v),
              ),
              _FilterChipButton(
                key: const Key('filter-form'),
                label: '제형',
                value: _form,
                onTap: () => _pickOption('제형 선택', formOptions, _form, (v) => _form = v),
              ),
              _FilterChipButton(
                key: const Key('filter-line'),
                label: '분할선',
                value: _line,
                onTap: () => _pickOption('분할선 선택', lineOptions, _line, (v) => _line = v),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildImprintActionRow() {
    return Row(
      children: [
        Expanded(
          child: FilledButton.icon(
            key: const Key('search-submit'),
            onPressed: _runImprintSearch,
            icon: const Icon(Icons.search_rounded, size: 20),
            label: const Text('검색'),
          ),
        ),
        const SizedBox(width: 10),
        SizedBox(
          width: 96,
          child: OutlinedButton(
            key: const Key('search-reset'),
            onPressed: _resetImprint,
            child: const Text('초기화'),
          ),
        ),
      ],
    );
  }

  /// v2.24 — 긴 검색 안내는 1줄 + (?) 툴팁으로 옮겼다.
  Widget _buildCompactSearchHelp(AppPalette p) {
    const detail = '· 앞면 각인만 입력해도 후보를 찾습니다.\n'
        '· 색상·모양·제형을 함께 고르면 더 정확해집니다.\n'
        '· 유사문자는 자동 보정됩니다.';
    return Row(
      key: const Key('search-help-row'),
      children: [
        Icon(Icons.lightbulb_outline_rounded, size: 14, color: p.ink3),
        const SizedBox(width: 4),
        Expanded(
          child: Text(
            '각인 한 줄로도 검색 · 유사문자 자동 보정',
            style: TextStyle(fontSize: 12, color: p.ink3, fontWeight: FontWeight.w500),
          ),
        ),
        Tooltip(
          key: const Key('search-help-tooltip'),
          message: detail,
          triggerMode: TooltipTriggerMode.tap,
          child: Padding(
            padding: const EdgeInsets.all(4),
            child: Icon(Icons.help_outline_rounded, size: 17, color: p.ink3),
          ),
        ),
      ],
    );
  }

  /// v2.24 — 상태 라벨 1줄 + 후보 2열 그리드 중심의 결과 영역 (v2.30.2: 오독 안전장치 반영)
  List<Widget> _buildImprintResultSection(BuildContext context, AppPalette p) {
    final result = _result!;
    final conf = _confidence!;
    final store = ConfirmedPillsScope.maybeOf(context);
    final confirmed = store != null && store.anyConfirmed(result.items);
    final totalN = result.totalCount > result.items.length ? result.totalCount : result.items.length;
    final inputs = _inputs;
    final aiRes = _aiLastResult;
    // v2.30.2 — 각인이 불확실하고 일치 후보가 너무 많으면(100건 이상 + 저신뢰·불확실 키워드·1글자 한쪽 각인)
    // 1순위 확정 카드를 기본으로 크게 띄우지 않는다.
    final ambiguousOverbroad = isAmbiguousOverbroadGuess(
      totalCount: result.totalCount,
      confidence: aiRes?.confidence,
      note: aiRes?.note ?? '',
      frontImprint: inputs?.front ?? _frontCtrl.text.trim(),
      backImprint: inputs?.back ?? _backCtrl.text.trim(),
    );
    // v2.30.2 — 마크/로고만 읽혔고 반대면 각인이 비어 있으면 '뒤집어서 반대면 촬영' 안내
    final markDetected = aiRes != null &&
        isMarkDetectedGuess(frontImprint: aiRes.frontImprint, backImprint: aiRes.backImprint, note: aiRes.note);
    // v2.30.2 — 제형 정반대(정제 ↔ 캡슐) · 약한 내부 부분 각인 매칭 가드
    final mismatchGuard = _formConflict || _weakImprintMismatch;
    final guarded = ambiguousOverbroad || mismatchGuard;
    final markActionLabel = _aiBackBytes != null ? '뒷면 다시 찍기' : '뒷면 사진 추가';
    final status = result.totalCount == 0
        ? PillResultStatus.readFailed
        : (confirmed ? PillResultStatus.confirmed : PillResultStatus.beforeSelect);
    final out = <Widget>[
      Row(
        children: [
          ResultStatusLabel(
            key: const Key('result-status-label'),
            status: status,
            candidateCount: totalN,
          ),
          const Spacer(),
          Tooltip(
            key: const Key('result-condition-info'),
            message: _summary,
            triggerMode: TooltipTriggerMode.tap,
            child: Container(
              width: 28,
              height: 28,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: p.track, shape: BoxShape.circle),
              child: Icon(Icons.info_outline_rounded, size: 16, color: p.ink3),
            ),
          ),
        ],
      ),
      const SizedBox(height: 8),
      if (_autoCorrection != null) ...[
        AiAutoCorrectionBanner(
          key: const Key('search-ai-auto-correct'),
          label: _autoCorrection!.label,
        ),
        const SizedBox(height: 8),
      ],
      if (markDetected) ...[
        MarkDetectedFlipBanner(
          key: const Key('search-mark-flip-banner'),
          onAction: () => setState(() => _aiBackOptionsExpanded = true),
          actionLabel: markActionLabel,
        ),
        const SizedBox(height: 8),
      ],
      if (ambiguousOverbroad) ...[
        AmbiguousOverbroadWarning(
          key: const Key('search-ambiguous-overbroad'),
          totalCount: totalN,
        ),
        const SizedBox(height: 8),
      ],
      if (mismatchGuard) ...[
        ImprintMismatchWarning(
          key: const Key('search-mismatch-warning'),
          formConflict: _formConflict,
          weakImprintMismatch: _weakImprintMismatch,
        ),
        const SizedBox(height: 8),
      ],
      ConfidenceBadge(key: const Key('confidence-badge'), confidence: conf),
    ];

    if (guarded) {
      // v2.30.2 — 대량 일치 + 저신뢰/불확실 · 제형 불일치 · 약한 부분 각인: 1순위 카드를 기본 숨기고
      // 혼동 보조 후보(기기 OCR 후보 포함)는 바로 보이게, 기존 후보 목록은 접힘 뒤로 둔다.
      if (_similarImprintAlternatives.isNotEmpty) {
        out.add(const SizedBox(height: 10));
        out.add(
          SimilarImprintAlternativesSection(
            keyPrefix: 'search-similar-alt',
            alternatives: _similarImprintAlternatives,
            onApply: _applySimilarAlternative,
          ),
        );
      }
      out.add(const SizedBox(height: 10));
      out.add(
        LowConfidenceCandidatesReveal(
          key: ValueKey('search-lowconf-$_searchSerial'),
          keyPrefix: 'search-lowconf',
          summary: 'DB 일치 $totalN건',
          builder: (context) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_suggestions.isNotEmpty) ...[
                _ConfusableSuggestionBox(
                  suggestions: _suggestions,
                  onSelect: _applySuggestion,
                ),
                const SizedBox(height: 8),
              ],
              if (result.items.isEmpty)
                const EmptyStateCard(
                  icon: Icons.search_off_rounded,
                  title: '일치하는 후보가 없습니다',
                  message: '다시 촬영하거나 각인·외형 조건을 줄여 보세요',
                )
              else ...[
                PillResultGrid(keyPrefix: 'imprint-result', items: result.items),
                if (totalN > result.items.length)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      '상위 ${result.items.length}건 표시 · 조건을 추가하면 더 좁혀요',
                      style: TextStyle(fontSize: 12, color: p.ink3, height: 1.35, fontWeight: FontWeight.w500),
                    ),
                  ),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton.icon(
                    key: const Key('misread-report-0'),
                    onPressed: () => _openMisreadReport(result.items.first),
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
            ],
          ),
        ),
      );
      return [
        KeyedSubtree(
          key: _resultKey,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: out),
        ),
      ];
    }

    if (_suggestions.isNotEmpty) {
      out.add(const SizedBox(height: 10));
      out.add(
        _ConfusableSuggestionBox(
          suggestions: _suggestions,
          onSelect: _applySuggestion,
        ),
      );
    }

    if (result.items.isEmpty) {
      out.add(const SizedBox(height: 12));
      out.add(
        const EmptyStateCard(
          icon: Icons.search_off_rounded,
          title: '일치하는 후보가 없습니다',
          message: '다시 촬영하거나 각인·외형 조건을 줄여 보세요',
        ),
      );
      return [
        KeyedSubtree(
          key: _resultKey,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: out),
        ),
      ];
    }

    if (inputs != null && inputs.front.isNotEmpty && inputs.back.isEmpty && totalN >= 2) {
      out.add(const SizedBox(height: 8));
      out.add(const _HintNote(text: '뒷면 각인을 추가하면 후보가 줄어요'));
    }

    final shownN = result.items.length;
    out.add(const SizedBox(height: 10));
    out.add(PillResultGrid(keyPrefix: 'imprint-result', items: result.items));
    if (_similarImprintAlternatives.isNotEmpty) {
      // v2.30.2 — 소량 매칭 시 혼동 글자 보조 후보 섹션 (1순위 결과는 그대로 둠)
      out.add(const SizedBox(height: 12));
      out.add(
        SimilarImprintAlternativesSection(
          keyPrefix: 'search-similar-alt',
          alternatives: _similarImprintAlternatives,
          onApply: _applySimilarAlternative,
        ),
      );
    }
    if (totalN > shownN) {
      out.add(
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(
            '상위 $shownN건 표시 · 조건을 추가하면 더 좁혀요',
            style: TextStyle(fontSize: 12, color: p.ink3, height: 1.35, fontWeight: FontWeight.w500),
          ),
        ),
      );
    }
    out.add(
      Align(
        alignment: Alignment.centerRight,
        child: TextButton.icon(
          key: const Key('misread-report-0'),
          onPressed: () => _openMisreadReport(result.items.first),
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
    );
    return [
      KeyedSubtree(
        key: _resultKey,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: out),
      ),
    ];
  }
}

/// v2.14 — '최근 본 약' 가로 스크롤 칩 1개 (탭하면 바로 상세 시트가 열린다)
class _RecentPillChip extends StatelessWidget {
  final PillItem item;
  final VoidCallback onTap;

  const _RecentPillChip({super.key, required this.item, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    final hasImg = isAllowedPillImageUrl(item.itemImage);
    return Material(
      color: p.track,
      borderRadius: BorderRadius.circular(20),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(6, 6, 12, 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 26,
                height: 26,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: p.isDark ? Colors.white : p.surface,
                  shape: BoxShape.circle,
                ),
                clipBehavior: Clip.antiAlias,
                child: hasImg
                    ? Image.network(
                        item.itemImage.trim(),
                        width: 26,
                        height: 26,
                        fit: BoxFit.contain,
                        errorBuilder: (context, error, stackTrace) =>
                            Icon(Icons.medication_rounded, size: 15, color: p.ink3),
                      )
                    : Icon(Icons.medication_rounded, size: 15, color: p.ink3),
              ),
              const SizedBox(width: 7),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 132),
                child: Text(
                  item.itemName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: p.ink),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SegmentButton extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool active;
  final VoidCallback onTap;

  const _SegmentButton({
    super.key,
    required this.label,
    required this.icon,
    required this.active,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    // v2.28 — 선택 탭은 메인 블루로 채운 강조 알약(흰 글씨·1.3px 테두리), 비선택은 투명 + 차분한 잉크2
    final fg = active ? Colors.white : p.ink2;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      height: 42,
      decoration: BoxDecoration(
        color: active ? p.primary : Colors.transparent,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: active ? p.primary : Colors.transparent, width: appInputBorderWidth),
        boxShadow: active
            ? [BoxShadow(color: p.primary.withValues(alpha: p.isDark ? 0.45 : 0.28), blurRadius: 8, offset: const Offset(0, 2))]
            : null,
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: onTap,
          child: Center(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 17, color: fg),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: active ? FontWeight.w800 : FontWeight.w600,
                      color: fg,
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

class _FilterChipButton extends StatelessWidget {
  final String label;
  final String? value;
  final VoidCallback onTap;
  final PillVisualKind visual;

  const _FilterChipButton({
    super.key,
    required this.label,
    required this.value,
    required this.onTap,
    this.visual = PillVisualKind.none,
  });

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    final active = value != null;
    final Widget? leading;
    if (visual == PillVisualKind.shape) {
      leading = active
          ? PillShapeIcon(shape: value!, size: 14, color: p.navy)
          : Icon(Icons.category_outlined, size: 14, color: p.ink3);
    } else if (visual == PillVisualKind.color) {
      leading = active
          ? ColorSwatchDot(colorName: value!, size: 13, isDark: p.isDark)
          : Icon(Icons.circle_outlined, size: 13, color: p.ink3);
    } else {
      leading = null;
    }
    return Material(
      color: active ? p.navySoft : p.track,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (leading != null) ...[
                leading,
                const SizedBox(width: 5),
              ],
              Text(
                '$label ',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: active ? p.navy : p.ink3,
                ),
              ),
              Text(
                active ? value! : '선택',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: active ? p.navy : p.ink2,
                ),
              ),
              const SizedBox(width: 2),
              Icon(Icons.expand_more_rounded, size: 16, color: active ? p.navy : p.ink3),
            ],
          ),
        ),
      ),
    );
  }
}

/// 1탭 유사 각인 보정 제안 상자 — 결과 영역 바로 위에 표시한다.
class _ConfusableSuggestionBox extends StatelessWidget {
  final List<ImprintSuggestion> suggestions;
  final ValueChanged<ImprintSuggestion> onSelect;

  const _ConfusableSuggestionBox({required this.suggestions, required this.onSelect});

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    return Container(
      key: const Key('imprint-suggestion-box'),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
      decoration: BoxDecoration(
        color: p.navySoft,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.auto_fix_high_outlined, size: 16, color: p.navy),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '혹시 이 각인인가요?',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: p.navy,
                    height: 1.3,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (var i = 0; i < suggestions.length; i++)
                Material(
                  color: p.surface,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    key: Key('imprint-suggestion-$i'),
                    onTap: () => onSelect(suggestions[i]),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.search_rounded, size: 15, color: p.navy),
                          const SizedBox(width: 5),
                          Flexible(
                            child: Text(
                              '유사 각인 보정: ${suggestions[i].label} (${suggestions[i].totalCount}건)',
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w800,
                                color: p.navy,
                              ),
                            ),
                          ),
                        ],
                      ),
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

class _HintNote extends StatelessWidget {
  final String text;

  const _HintNote({required this.text});

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: p.amberSoft,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(Icons.info_outline_rounded, size: 15, color: p.amberFg),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              text,
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: p.amberFg, height: 1.45),
            ),
          ),
        ],
      ),
    );
  }
}

/// 옵션 선택 바텀시트 (모양 · 색상 · 제형 · 분할선)
/// 반환값: 선택한 옵션 문자열, '선택 안 함'은 '', 취소는 null
Future<String?> showOptionPickerSheet(
  BuildContext context, {
  required String title,
  required List<String> options,
  String? selected,
}) {
  final p = AppPalette.of(context);
  final visual = title.contains('모양')
      ? PillVisualKind.shape
      : (title.contains('색상') ? PillVisualKind.color : PillVisualKind.none);
  return showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    backgroundColor: p.sheet,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
    ),
    builder: (ctx) {
      final maxH = MediaQuery.of(ctx).size.height * 0.62;
      return ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxH),
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  title,
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: p.ink),
                ),
                const SizedBox(height: 14),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: options.map((o) {
                    return _OptionChip(
                      label: o,
                      selected: selected == o,
                      visual: visual,
                      onTap: () => Navigator.of(ctx).pop(o),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 16),
                OutlinedButton(
                  onPressed: () => Navigator.of(ctx).pop(''),
                  child: const Text('선택 안 함'),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

class _OptionChip extends StatelessWidget {
  final String label;
  final bool selected;
  final PillVisualKind visual;
  final VoidCallback onTap;

  const _OptionChip({
    required this.label,
    required this.selected,
    required this.visual,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    final fg = selected ? Colors.white : p.ink;
    return Material(
      color: selected ? p.primary : p.track,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (visual == PillVisualKind.shape) ...[
                PillShapeIcon(shape: label, size: 14, color: selected ? Colors.white : p.ink2),
                const SizedBox(width: 6),
              ] else if (visual == PillVisualKind.color) ...[
                ColorSwatchDot(colorName: label, size: 13, isDark: p.isDark),
                const SizedBox(width: 6),
              ],
              Text(
                label,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                  color: fg,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
