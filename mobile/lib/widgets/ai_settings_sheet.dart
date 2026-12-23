// 119 약물스캔 — AI 설정 시트 (v2.11 · 2단계 하이브리드 AI)
// · 모드 1(기본): 외부망 · Gemini API 직접 호출 — API 키 · 모델명(기본 gemini-3.5-flash-lite, 수정 가능)
// · 모드 2: 내부망 · OpenAI 호환 로컬 AI 서버 — 서버 URL · 모델명 자유 입력 · 선택적 Bearer API 키
// · [저장]을 누르면 시스템 임시 폴더의 pillscan_ai_settings.json 파일에 저장되어 재실행 후에도 유지된다.
// · APP 상단 바 우측(다크모드 버튼 옆) 톱니바퀴 버튼과 각 탭 AI 스캔 카드의 [AI 설정] 링크에서 연다.
// · v2.13: 저장 완료 시에도 서버 워밍업(warmUpServer)을 1회 호출한다(localOpenAi · 주소 있을 때만 실제 요청 · 실패는 무시).

import 'dart:async';

import 'package:flutter/material.dart';

import '../core/ai_settings_store.dart';
import '../core/ai_vision_client.dart';
import '../core/app_theme.dart';
import '../core/security_utils.dart';

/// AI 설정 바텀시트 열기
Future<void> showAiSettingsSheet(BuildContext context) {
  final services = aiServicesOf(context);
  final p = AppPalette.of(context);
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    backgroundColor: p.sheet,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
    ),
    builder: (_) => AiSettingsSheet(store: services.store, client: services.client),
  );
}

class AiSettingsSheet extends StatefulWidget {
  final AiSettingsStore store;

  /// v2.13 — 저장 완료 후 서버 워밍업을 1회 요청할 클라이언트 (없으면 워밍업 생략)
  final AiVisionClient? client;

  const AiSettingsSheet({super.key, required this.store, this.client});

  @override
  State<AiSettingsSheet> createState() => _AiSettingsSheetState();
}

class _AiSettingsSheetState extends State<AiSettingsSheet> {
  late AiProvider _provider;
  late final TextEditingController _geminiKeyCtrl;
  late final TextEditingController _geminiModelCtrl;
  late final TextEditingController _localUrlCtrl;
  late final TextEditingController _localModelCtrl;
  late final TextEditingController _localKeyCtrl;
  bool _obscureGeminiKey = true;
  bool _obscureLocalKey = true;
  bool _saving = false;
  String? _saveError;

  @override
  void initState() {
    super.initState();
    final s = widget.store.settings;
    _provider = s.provider;
    _geminiKeyCtrl = TextEditingController(text: s.geminiApiKey);
    _geminiModelCtrl = TextEditingController(text: s.effectiveGeminiModel);
    _localUrlCtrl = TextEditingController(text: s.localUrl);
    _localModelCtrl = TextEditingController(text: s.localModel);
    _localKeyCtrl = TextEditingController(text: s.localApiKey);
  }

  @override
  void dispose() {
    _geminiKeyCtrl.dispose();
    _geminiModelCtrl.dispose();
    _localUrlCtrl.dispose();
    _localModelCtrl.dispose();
    _localKeyCtrl.dispose();
    super.dispose();
  }

  AiSettings _collect() {
    final geminiModel = _geminiModelCtrl.text.trim();
    return AiSettings(
      provider: _provider,
      geminiApiKey: _geminiKeyCtrl.text.trim(),
      geminiModel: geminiModel.isEmpty ? AiSettings.geminiDefaultModel : geminiModel,
      localUrl: _localUrlCtrl.text.trim(),
      localModel: _localModelCtrl.text.trim(),
      localApiKey: _localKeyCtrl.text.trim(),
    );
  }

  /// v2.29.1 — 저장 전에 현재 모드의 주소·모델명을 검증한다. 문제가 있으면 오류 문구를 돌려준다.
  String? _validateForSave(AiSettings next) {
    if (next.provider == AiProvider.gemini) {
      if (validGeminiModelName(next.effectiveGeminiModel) == null) {
        return '모델명에 사용할 수 없는 문자가 있습니다. 영문·숫자·. _ - 만 입력해 주세요.';
      }
      return null;
    }
    final raw = next.localUrl.trim();
    final lowerRaw = raw.toLowerCase();
    final hasExplicitScheme = raw.contains('://');
    if (hasExplicitScheme && !lowerRaw.startsWith('http://') && !lowerRaw.startsWith('https://')) {
      return '로컬 AI 서버 주소가 올바르지 않습니다. https:// 주소 또는 내부망(사설 IP · localhost) http:// 주소를 입력해 주세요.';
    }
    final normalized = normalizeLocalChatUrl(raw);
    final uri = normalized.isEmpty ? null : Uri.tryParse(normalized);
    if (uri == null || !isAllowedHttpEndpoint(uri)) {
      return '로컬 AI 서버 주소가 올바르지 않습니다. https:// 주소 또는 내부망(사설 IP · localhost) http:// 주소를 입력해 주세요.';
    }
    return null;
  }

  Future<void> _save() async {
    if (_saving) return;
    final next = _collect();
    final error = _validateForSave(next);
    if (error != null) {
      setState(() => _saveError = error);
      return;
    }
    setState(() {
      _saving = true;
      _saveError = null;
    });
    final messenger = ScaffoldMessenger.maybeOf(context);
    final navigator = Navigator.of(context);
    await widget.store.save(next);
    // v2.13 — AI 설정 저장 완료 시에도 서버 워밍업 1회 (조용히 · 예외 무시)
    final client = widget.client;
    if (client != null) unawaited(client.warmUpServer(next));
    if (!mounted) return;
    navigator.pop();
    messenger
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            next.isConfigured ? 'AI 설정을 저장했습니다 · ${next.summaryLine}' : 'AI 설정을 저장했습니다 · ${next.missingHint}',
          ),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    return Container(
      key: const Key('ai-settings-sheet'),
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.92),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(20, 0, 20, 16 + bottomInset),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(Icons.settings_outlined, size: 20, color: p.navy),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      'AI 설정',
                      style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: p.ink, letterSpacing: -0.3),
                    ),
                  ),
                  IconButton(
                    key: const Key('ai-settings-close-icon'),
                    tooltip: '닫기',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: Icon(Icons.close_rounded, color: p.ink2),
                  ),
                ],
              ),
              Text(
                '사진 판독에 사용할 AI를 선택하세요. 설정은 이 기기에만 저장되며 앱을 다시 열어도 유지됩니다.',
                style: TextStyle(fontSize: 12.3, fontWeight: FontWeight.w500, color: p.ink2, height: 1.5),
              ),
              const SizedBox(height: 14),
              // ── 모드 선택 (2칸 세그먼트) ──
              Container(
                key: const Key('ai-mode-toggle'),
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: p.track,
                  borderRadius: BorderRadius.circular(14),
                  // v2.28 — 낱알 1정 세그먼트 바와 같은 슬레이트 테두리(#64748B · 1.3px)
                  border: Border.all(color: p.inputBorder, width: appInputBorderWidth),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: _ProviderButton(
                        key: const Key('ai-mode-gemini'),
                        icon: Icons.public_rounded,
                        title: '외부망 · Gemini',
                        subtitle: '기본 · API 키',
                        selected: _provider == AiProvider.gemini,
                        onTap: () => setState(() => _provider = AiProvider.gemini),
                      ),
                    ),
                    const SizedBox(width: 4),
                    Expanded(
                      child: _ProviderButton(
                        key: const Key('ai-mode-local'),
                        icon: Icons.hub_outlined,
                        title: '내부망 · 로컬 AI',
                        subtitle: 'OpenAI 호환 서버',
                        selected: _provider == AiProvider.localOpenAi,
                        onTap: () => setState(() => _provider = AiProvider.localOpenAi),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              if (_provider == AiProvider.gemini) ..._buildGeminiFields(p) else ..._buildLocalFields(p),
              const SizedBox(height: 12),
              // ── 현재 저장된 설정 요약 ──
              AnimatedBuilder(
                animation: widget.store,
                builder: (context, _) {
                  final saved = widget.store.settings;
                  return Container(
                    key: const Key('ai-settings-summary'),
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    decoration: BoxDecoration(
                      color: p.track,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(top: 1),
                          child: Icon(Icons.info_outline_rounded, size: 15, color: p.ink3),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            '저장된 설정: ${saved.summaryLine}',
                            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: p.ink2, height: 1.45),
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
              const SizedBox(height: 10),
              // ── 개인정보 · 보안 안내 ──
              Container(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                decoration: BoxDecoration(
                  color: p.amberSoft,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 1),
                      child: Icon(Icons.shield_outlined, size: 16, color: p.amberFg),
                    ),
                    const SizedBox(width: 7),
                    Expanded(
                      child: Text(
                        '사진은 선택한 AI 서버로만 전송됩니다. 처방전은 위쪽 가림 비율만큼 가린 뒤 전송하고, 환자 이름·주민번호 등 개인정보는 저장하지 않습니다. 내부망 모드는 외부 인터넷 없이 사내 서버에서 동작합니다.',
                        style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: p.amberFg, height: 1.5),
                      ),
                    ),
                  ],
                ),
              ),
              if (_saveError != null) ...[
                const SizedBox(height: 10),
                Container(
                  key: const Key('ai-settings-error'),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                  decoration: BoxDecoration(
                    color: p.amberSoft,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(top: 1),
                        child: Icon(Icons.error_outline_rounded, size: 15, color: p.amberFg),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          _saveError!,
                          style: TextStyle(fontSize: 11.8, fontWeight: FontWeight.w700, color: p.amberFg, height: 1.45),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      key: const Key('ai-settings-close'),
                      onPressed: _saving ? null : () => Navigator.of(context).pop(),
                      child: const Text('닫기'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton.icon(
                      key: const Key('ai-settings-save'),
                      onPressed: _saving ? null : _save,
                      icon: const Icon(Icons.check_rounded, size: 18),
                      label: const Text('저장'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _buildGeminiFields(AppPalette p) {
    return [
      _fieldLabel(p, 'Gemini API 키'),
      TextField(
        key: const Key('ai-gemini-key'),
        controller: _geminiKeyCtrl,
        obscureText: _obscureGeminiKey,
        autocorrect: false,
        enableSuggestions: false,
        style: TextStyle(color: p.ink, fontSize: 14, fontWeight: FontWeight.w600),
        decoration: appInputDecoration(
          p,
          hintText: 'Gemini API 키 (AIza...)',
          prefixIcon: Icon(Icons.key_outlined, color: p.ink3, size: 19),
          suffixIcon: IconButton(
            tooltip: _obscureGeminiKey ? '키 보기' : '키 숨기기',
            onPressed: () => setState(() => _obscureGeminiKey = !_obscureGeminiKey),
            icon: Icon(_obscureGeminiKey ? Icons.visibility_outlined : Icons.visibility_off_outlined, color: p.ink3, size: 19),
          ),
        ),
      ),
      const SizedBox(height: 12),
      _fieldLabel(p, '모델명 (수정 가능)'),
      TextField(
        key: const Key('ai-gemini-model'),
        controller: _geminiModelCtrl,
        autocorrect: false,
        style: TextStyle(color: p.ink, fontSize: 14, fontWeight: FontWeight.w600),
        decoration: appInputDecoration(
          p,
          hintText: AiSettings.geminiDefaultModel,
          prefixIcon: Icon(Icons.memory_rounded, color: p.ink3, size: 19),
        ),
      ),
      const SizedBox(height: 8),
      _helperText(p, '기본값 gemini-3.5-flash-lite · 외부망에서 generativelanguage.googleapis.com 으로 사진과 프롬프트를 직접 보냅니다.'),
    ];
  }

  List<Widget> _buildLocalFields(AppPalette p) {
    // v2.29.1 — 스킴 없이 사설 IP만 입력해도 normalizeLocalChatUrl()이 http://를 붙이므로 보정된 주소로 경고한다.
    final urlText = normalizeLocalChatUrl(_localUrlCtrl.text).toLowerCase();
    final showPlainHttpKeyWarning = _localKeyCtrl.text.trim().isNotEmpty && urlText.startsWith('http://');
    return [
      _fieldLabel(p, '로컬 AI 서버 주소 (OpenAI 호환)'),
      TextField(
        key: const Key('ai-local-url'),
        controller: _localUrlCtrl,
        autocorrect: false,
        keyboardType: TextInputType.url,
        onChanged: (_) => setState(() {}),
        style: TextStyle(color: p.ink, fontSize: 14, fontWeight: FontWeight.w600),
        decoration: appInputDecoration(
          p,
          hintText: 'http://192.168.0.10:11434/v1/chat/completions',
          prefixIcon: Icon(Icons.link_rounded, color: p.ink3, size: 19),
        ),
      ),
      const SizedBox(height: 12),
      _fieldLabel(p, '모델명'),
      TextField(
        key: const Key('ai-local-model'),
        controller: _localModelCtrl,
        autocorrect: false,
        style: TextStyle(color: p.ink, fontSize: 14, fontWeight: FontWeight.w600),
        decoration: appInputDecoration(
          p,
          hintText: '예: qwen2.5-vl, llama3.2-vision',
          prefixIcon: Icon(Icons.memory_rounded, color: p.ink3, size: 19),
        ),
      ),
      const SizedBox(height: 12),
      _fieldLabel(p, 'Bearer API 키 (선택 · 비워도 됨)'),
      TextField(
        key: const Key('ai-local-key'),
        controller: _localKeyCtrl,
        obscureText: _obscureLocalKey,
        autocorrect: false,
        enableSuggestions: false,
        onChanged: (_) => setState(() {}),
        style: TextStyle(color: p.ink, fontSize: 14, fontWeight: FontWeight.w600),
        decoration: appInputDecoration(
          p,
          hintText: '비워 두어도 됩니다',
          prefixIcon: Icon(Icons.key_outlined, color: p.ink3, size: 19),
          suffixIcon: IconButton(
            tooltip: _obscureLocalKey ? '키 보기' : '키 숨기기',
            onPressed: () => setState(() => _obscureLocalKey = !_obscureLocalKey),
            icon: Icon(_obscureLocalKey ? Icons.visibility_outlined : Icons.visibility_off_outlined, color: p.ink3, size: 19),
          ),
        ),
      ),
      if (showPlainHttpKeyWarning) ...[
        const SizedBox(height: 6),
        Row(
          key: const Key('ai-local-key-http-warning'),
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 1),
              child: Icon(Icons.warning_amber_rounded, size: 15, color: p.amberFg),
            ),
            const SizedBox(width: 5),
            Expanded(
              child: Text(
                '주의: API 키가 http:// 평문으로 전송됩니다. 가능하면 https:// 또는 키 없는 내부망을 사용하세요.',
                style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: p.amberFg, height: 1.4),
              ),
            ),
          ],
        ),
      ],
      const SizedBox(height: 8),
      _helperText(p, '사내 vLLM · FastAPI · Ollama 등 OpenAI 호환 /v1/chat/completions 서버 주소를 입력하세요. 내부망에서는 외부 인터넷 없이 사진이 사내 서버로만 전송됩니다.'),
    ];
  }

  Widget _fieldLabel(AppPalette p, String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Text(
        text,
        style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: p.ink2),
      ),
    );
  }

  Widget _helperText(AppPalette p, String text) {
    return Text(
      text,
      style: TextStyle(fontSize: 11.3, fontWeight: FontWeight.w500, color: p.ink3, height: 1.45),
    );
  }
}

class _ProviderButton extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final bool selected;
  final VoidCallback onTap;

  const _ProviderButton({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    return AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      decoration: BoxDecoration(
        color: selected ? p.primary : Colors.transparent,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: selected ? p.primary : Colors.transparent, width: appInputBorderWidth),
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(10),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(icon, size: 15, color: selected ? Colors.white : p.ink2),
                    const SizedBox(width: 4),
                    Flexible(
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: selected ? FontWeight.w800 : FontWeight.w700,
                          color: selected ? Colors.white : p.ink2,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w600,
                    color: selected ? Colors.white.withValues(alpha: 0.85) : p.ink3,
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
