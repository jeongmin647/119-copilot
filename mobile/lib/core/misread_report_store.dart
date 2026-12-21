// 119 약물스캔 — 오인식 신고 로컬 기록 저장소 (v2.23 · H9)
// · 결과 카드의 [이 결과가 틀려요] 버튼으로 신고한 기록을 기기에만 누적 저장한다.
// · 저장 항목: AI 판독값 / 최종 선택 약 / 모델명 / 시각 / 사용자 정답(선택 입력 한 줄).
// · 사진은 절대 저장하지 않는다 (개인정보 유출 없음).
// · v2.18 앱 영구 저장소(app_storage · path_provider)의 pillscan_misread_reports.json 에 쓴다.
// · MisreadReportScope(InheritedNotifier)로 화면에 공급 · 없으면 기본 저장소를 쓴다.

import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';

import 'app_storage.dart';

/// 오인식 신고 로컬 JSON 파일 이름
const String misreadReportsFileName = 'pillscan_misread_reports.json';

/// 최대 보관 건수 (넘으면 오래된 것부터 버린다)
const int misreadReportsMax = 200;

/// 오인식 신고 1건 — 사진은 저장하지 않고 판독값·정답만 남긴다.
class MisreadReport {
  final String id;
  final String createdAt; // ISO 8601
  final String source; // 'single' | 'multi'
  final String aiReading;
  final String selectedDrug;
  final String model;
  final String userAnswer;

  const MisreadReport({
    required this.id,
    required this.createdAt,
    this.source = 'single',
    this.aiReading = '',
    this.selectedDrug = '',
    this.model = '',
    this.userAnswer = '',
  });

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'created_at': createdAt,
        'source': source,
        'ai_reading': aiReading,
        'selected_drug': selectedDrug,
        'model': model,
        'user_answer': userAnswer,
      };

  factory MisreadReport.fromJson(Map<String, dynamic> m) => MisreadReport(
        id: '${m['id'] ?? ''}',
        createdAt: '${m['created_at'] ?? ''}',
        source: '${m['source'] ?? 'single'}',
        aiReading: '${m['ai_reading'] ?? ''}',
        selectedDrug: '${m['selected_drug'] ?? ''}',
        model: '${m['model'] ?? ''}',
        userAnswer: '${m['user_answer'] ?? ''}',
      );

  /// 화면·복사용 한 줄
  String toTextLine() {
    final t = createdAt.replaceFirst('T', ' ').split('.').first;
    final src = source == 'multi' ? '다중 스캔' : '낱알 1정';
    return '[$t] ($src) AI: ${aiReading.isEmpty ? '-' : aiReading} · 최종: ${selectedDrug.isEmpty ? '-' : selectedDrug}'
        ' · 모델: ${model.isEmpty ? '-' : model} · 정답: ${userAnswer.isEmpty ? '(미입력)' : userAnswer}';
  }
}

/// 신고 기록 전체를 텍스트로 내보내기 (복사·공유용)
String formatMisreadReportsText(List<MisreadReport> reports) {
  if (reports.isEmpty) return '저장된 오인식 신고 기록이 없습니다.';
  final buf = StringBuffer('119 약물스캔 오인식 신고 기록 ${reports.length}건\n');
  for (final r in reports) {
    buf.writeln(r.toTextLine());
  }
  return buf.toString().trimRight();
}

/// 오인식 신고 기록 (최신 순 · 최대 [misreadReportsMax]건)
class MisreadReportStore extends ChangeNotifier {
  final File? _fixedFile;
  final bool _memory;
  File? _file;
  Future<File?>? _resolving;
  final List<MisreadReport> _items = <MisreadReport>[];
  bool _loaded = false;
  bool _disposed = false;

  MisreadReportStore({File? file})
      : _fixedFile = file,
        _memory = false;

  /// 테스트용 — 파일 IO 없이 메모리에서만 동작한다.
  MisreadReportStore.memory()
      : _fixedFile = null,
        _memory = true;

  File? get file => _file ?? _fixedFile;

  List<MisreadReport> get items => UnmodifiableListView<MisreadReport>(_items);

  int get count => _items.length;

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  Future<File?> _ensureFile() async {
    if (_memory) return null;
    final fixed = _fixedFile;
    if (fixed != null) {
      _file = fixed;
      return fixed;
    }
    final resolved = _file;
    if (resolved != null) return resolved;
    final pending = _resolving ??= _resolveDefaultFile();
    return pending;
  }

  Future<File?> _resolveDefaultFile() async {
    try {
      final f = await resolveAppStorageFile(misreadReportsFileName);
      _file = f;
      return f;
    } catch (_) {
      return null;
    }
  }

  File? _currentFile() {
    if (_memory) return null;
    final f = _fixedFile ?? _file;
    if (f != null) return f;
    final dir = appStorageDirSync;
    if (dir != null) {
      _file = File('${dir.path}${Platform.pathSeparator}$misreadReportsFileName');
      return _file;
    }
    return null;
  }

  /// 영구 저장 폴더 파일에서 신고 기록을 읽어 온다.
  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    File? f = _memory ? null : (_fixedFile ?? _file);
    if (f == null && !_memory) {
      f = await _ensureFile();
    }
    if (f != null) {
      try {
        if (f.existsSync()) {
          final raw = jsonDecode(f.readAsStringSync());
          final list = raw is Map ? raw['reports'] : raw;
          if (list is List) {
            final out = <MisreadReport>[];
            for (final e in list) {
              if (e is! Map) continue;
              final r = MisreadReport.fromJson(Map<String, dynamic>.from(e));
              if (r.createdAt.isEmpty && r.aiReading.isEmpty && r.selectedDrug.isEmpty) continue;
              out.add(r);
              if (out.length >= misreadReportsMax) break;
            }
            if (out.isNotEmpty) {
              _items
                ..clear()
                ..addAll(out);
            }
          }
        }
      } catch (_) {
        // 파일이 깨져 있어도 앱은 빈 목록으로 정상 동작한다.
      }
    }
    _notify();
  }

  /// 신고 1건을 맨 앞에 추가하고 저장한다.
  MisreadReport add({
    required String aiReading,
    required String selectedDrug,
    required String model,
    String userAnswer = '',
    String source = 'single',
    DateTime? now,
  }) {
    final t = now ?? DateTime.now();
    final report = MisreadReport(
      id: 'r${t.microsecondsSinceEpoch}',
      createdAt: t.toIso8601String(),
      source: source,
      aiReading: aiReading.trim(),
      selectedDrug: selectedDrug.trim(),
      model: model.trim(),
      userAnswer: userAnswer.trim(),
    );
    _items.insert(0, report);
    if (_items.length > misreadReportsMax) {
      _items.removeRange(misreadReportsMax, _items.length);
    }
    _persist();
    _notify();
    return report;
  }

  void clear() {
    if (_items.isEmpty) return;
    _items.clear();
    _persist();
    _notify();
  }

  void _persist() {
    try {
      final f = _currentFile();
      if (f == null) return;
      final payload = <String, dynamic>{
        'version': 1,
        'savedAt': DateTime.now().toIso8601String(),
        'photo_saved': false,
        'reports': [for (final r in _items) r.toJson()],
      };
      f.writeAsStringSync(jsonEncode(payload), flush: true);
    } catch (_) {
      // 파일 접근이 막힌 환경에서도 메모리 목록은 그대로 동작한다.
    }
  }
}

/// 앱 전체에 같은 [MisreadReportStore]를 공급하는 InheritedNotifier.
class MisreadReportScope extends InheritedNotifier<MisreadReportStore> {
  const MisreadReportScope({
    super.key,
    required MisreadReportStore store,
    required super.child,
  }) : super(notifier: store);

  static MisreadReportStore? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<MisreadReportScope>()?.notifier;
}

MisreadReportStore? _defaultMisreadReportStore;

/// MisreadReportScope 없이 단독으로 띄운 화면(기존 테스트 등)용 기본 저장소
MisreadReportStore get defaultMisreadReportStore =>
    _defaultMisreadReportStore ??= MisreadReportStore();

/// 현재 위젯 트리의 신고 저장소 (Scope가 있으면 그것을, 없으면 기본 저장소)
MisreadReportStore misreadReportStoreOf(BuildContext context) =>
    MisreadReportScope.maybeOf(context) ?? defaultMisreadReportStore;
