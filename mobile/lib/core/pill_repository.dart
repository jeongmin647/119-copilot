// 119 약물스캔 — 앱 내장 식약처 낱알 DB(assets/pills_db.json.gz) 로더.
// UI 프레임을 막지 않도록 gzip 해제·JSON 파싱·인덱스 계산을 백그라운드 Isolate에서 실행한다.

import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;

import 'pill_engine.dart';

const String pillDbAssetPath = 'assets/pills_db.json.gz';

/// 앱 시작 시 1회 호출. 실패하면 예외를 그대로 던진다(호출부에서 안내 화면 표시).
Future<List<PillItem>> loadPillDatabase() async {
  final data = await rootBundle.load(pillDbAssetPath);
  final bytes = data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  return Isolate.run(() => decodePillDbGz(bytes));
}

/// 테스트·검증용 (이미 메모리에 올라온 gz 바이트를 직접 디코드)
List<PillItem> decodePillDbBytesForTest(Uint8List gzBytes) => decodePillDbGz(gzBytes);
