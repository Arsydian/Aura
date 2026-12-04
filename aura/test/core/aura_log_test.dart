// File-backed diagnostic log: gating, persistence, and clearing.
import 'dart:io';

import 'package:aura/core/utils/aura_log.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory dir;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('aura_log_test');
    await AuraLog.init(dir);
    AuraLog.debugEnabled = false;
  });

  tearDown(() async {
    await AuraLog.clear();
    await dir.delete(recursive: true);
  });

  Future<String> logContents() async {
    final files = await AuraLog.filesForSharing();
    final buf = StringBuffer();
    for (final f in files) {
      buf.write(await File(f).readAsString());
    }
    return buf.toString();
  }

  test('warn() is always recorded, debug() only when enabled', () async {
    AuraLog.warn('t', 'always-there');
    AuraLog.debug('t', 'should-be-dropped');
    AuraLog.debugEnabled = true;
    AuraLog.debug('t', 'now-recorded');

    final contents = await logContents();
    expect(contents, contains('always-there'));
    expect(contents, isNot(contains('should-be-dropped')));
    expect(contents, contains('now-recorded'));
  });

  test('lines carry timestamp, level, and tag', () async {
    AuraLog.warn('aura-audio', 'player error');
    final contents = await logContents();
    expect(contents, matches(RegExp(r'\d{4}-\d{2}-\d{2}T.* W aura-audio: player error')));
  });

  test('clear() removes everything', () async {
    AuraLog.warn('t', 'something');
    await AuraLog.clear();
    expect(await AuraLog.filesForSharing(), isEmpty);
  });

  test('settings toggle round-trip gates future lines', () async {
    AuraLog.debugEnabled = true;
    AuraLog.debug('t', 'while-on');
    AuraLog.debugEnabled = false;
    AuraLog.debug('t', 'while-off');

    final contents = await logContents();
    expect(contents, contains('while-on'));
    expect(contents, isNot(contains('while-off')));
  });
}
