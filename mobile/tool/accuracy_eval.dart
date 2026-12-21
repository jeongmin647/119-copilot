// v2.24 오프라인 DB 매칭 정확도 측정 스크립트 (v2.23 vs v2.24 같은 표본 비교)
// 실행: dart run tool/accuracy_eval.dart <db.gz 경로> [표본 수(0=전체)]
//  · 입력: 식약처 낱알 DB의 각 항목 라벨(앞·뒤 각인, 주·보조색, 모양, 제형)을 그대로 검색 조건으로 넣는다.
//  · 표본 단위: 정규화 (앞,뒤,색1,색2,모양,제형) 시그니처 1개 (같은 조건이면 앱이 보는 입력이 같다).
//  · 정답: 결과 카드의 시그니처가 입력 시그니처와 같으면 적중 (같은 시그니처의 다른 제품도 구별 불가하므로 적중으로 봄).
//  · 그 외에 1순위 '약품명까지 같은지'(엄격 일치)도 함께 센다.
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import '../lib/core/guidelines_data.dart';
import '../lib/core/pill_engine.dart';

class _Sig {
  final String front;
  final String back;
  final String color;
  final String color2;
  final String shape;
  final String form;
  final String sigKey;
  final String name;
  final bool bothSides;
  const _Sig(this.front, this.back, this.color, this.color2, this.shape, this.form,
      this.sigKey, this.name, this.bothSides);
}

String _sigOf(PillItem it) =>
    '${it.pfNorm}|${it.pbNorm}|${it.colorClass1}|${it.colorClass2}|${it.drugShape}|${it.formCodeName}';

class _ChunkResult {
  final int n;
  final int top1;
  final int top3;
  final int top1Name;
  final int nBoth;
  final int top1Both;
  final int top3Both;
  const _ChunkResult(this.n, this.top1, this.top3, this.top1Name, this.nBoth, this.top1Both, this.top3Both);
}

_ChunkResult _work(String dbPath, List<(String, String, String, String, String, String, String, String, String)> sigs, bool perturbColor) {
  final db = decodePillDbGz(File(dbPath).readAsBytesSync());
  var top1 = 0, top3 = 0, top1Name = 0;
  var nBoth = 0, top1Both = 0, top3Both = 0;
  for (final s in sigs) {
    var qColor = s.$3;
    if (perturbColor) {
      final ci = colorOptions.indexOf(qColor);
      qColor = ci < 0 ? '분홍' : colorOptions[(ci + 5) % colorOptions.length];
    }
    final res = searchLocalPillDb(
      db,
      frontTxt: s.$1,
      backTxt: s.$2,
      color: qColor,
      color2: s.$4,
      shape: s.$5,
      form: s.$6,
    );
    bool hit(PillItem it) => _sigOf(it) == s.$7;
    final h1 = res.items.isNotEmpty && hit(res.items.first);
    final h3 = res.items.take(3).any(hit);
    if (h1) top1++;
    if (h3) top3++;
    if (h1 && res.items.first.itemName == s.$8) top1Name++;
    if (s.$9 == '1') {
      nBoth++;
      if (h1) top1Both++;
      if (h3) top3Both++;
    }
  }
  return _ChunkResult(sigs.length, top1, top3, top1Name, nBoth, top1Both, top3Both);
}

Future<void> main(List<String> args) async {
  final dbPath = args.isNotEmpty ? args[0] : 'assets/pills_db.json.gz';
  final sampleN = args.length > 1 ? int.tryParse(args[1]) ?? 0 : 0;
  final perturbColor = args.length > 2 && args[2] == 'color';
  final db = decodePillDbGz(File(dbPath).readAsBytesSync());
  final byKey = <String, _Sig>{};
  for (final it in db) {
    if (it.pfNorm.isEmpty && it.pbNorm.isEmpty) continue;
    final k = _sigOf(it);
    byKey.putIfAbsent(
      k,
      () => _Sig(
        it.printFront,
        it.printBack,
        it.colorClass1,
        it.colorClass2,
        it.drugShape,
        it.formCodeName,
        k,
        it.itemName,
        it.pfNorm.isNotEmpty && it.pbNorm.isNotEmpty,
      ),
    );
  }
  var all = byKey.values.toList();
  var picked = all;
  if (sampleN > 0 && sampleN < all.length) {
    final rnd = Random(42);
    final idx = List<int>.generate(all.length, (i) => i)..shuffle(rnd);
    final chosen = idx.take(sampleN).toList()..sort();
    picked = [for (final i in chosen) all[i]];
  }
  final workers = min(4, Platform.numberOfProcessors);
  final per = (picked.length / workers).ceil();
  final futures = <Future<_ChunkResult>>[];
  for (var w = 0; w < workers; w++) {
    final start = w * per;
    if (start >= picked.length) break;
    final end = min(picked.length, start + per);
    final chunk = [
      for (final s in picked.sublist(start, end))
        (s.front, s.back, s.color, s.color2, s.shape, s.form, s.sigKey, s.name, s.bothSides ? '1' : '0')
    ];
    futures.add(Isolate.run(() => _work(dbPath, chunk, perturbColor)));
  }
  final results = await Future.wait(futures);
  var n = 0, top1 = 0, top3 = 0, top1Name = 0, nBoth = 0, top1Both = 0, top3Both = 0;
  for (final r in results) {
    n += r.n;
    top1 += r.top1;
    top3 += r.top3;
    top1Name += r.top1Name;
    nBoth += r.nBoth;
    top1Both += r.top1Both;
    top3Both += r.top3Both;
  }
  final pct = (int a, int b) => b == 0 ? '0.0%' : '${(a * 100 / b).toStringAsFixed(1)}%';
  print('표본 N=$n (전체 고유 시그니처 ${all.length} · 앞/뒤 각인이 있는 ${db.where((e) => e.pfNorm.isNotEmpty || e.pbNorm.isNotEmpty).length}건)${perturbColor ? ' · [색상 오독 시뮬레이션: 주색상을 다른 색으로 바꿔 입력]' : ''}');
  print('top-1 (시그니처 일치): $top1/$n = ${pct(top1, n)}');
  print('top-3 (시그니처 일치): $top3/$n = ${pct(top3, n)}');
  print('top-1 (약품명까지 동일): $top1Name/$n = ${pct(top1Name, n)}');
  print('양면 각인 있음: top-1 $top1Both/$nBoth = ${pct(top1Both, nBoth)} · top-3 $top3Both/$nBoth = ${pct(top3Both, nBoth)}');
  print('한쪽만 각인 있음: top-1 ${top1 - top1Both}/${n - nBoth} = ${pct(top1 - top1Both, n - nBoth)}');
}
