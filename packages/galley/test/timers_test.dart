import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'support/ticker_screen.dart';

/// Runs a round of one screen whose controller ends a 16 ms timer as [ending] says, in a child
/// `flutter test`, because a pending timer fails the test that leaves it.
Future<ProcessResult> _round(TimerEnding ending) {
  final out = Directory.systemTemp.createTempSync('galley_timer_');
  addTearDown(() => out.deleteSync(recursive: true));
  final flutter = '${Platform.environment['FLUTTER_ROOT']}/bin/flutter';
  return Process.run(flutter, [
    'test',
    'test/e2e/timer_round.dart',
    '--dart-define=GALLEY_OUT=${out.path}',
    '--dart-define=GALLEY_TIMER=${ending.name}',
  ]);
}

void main() {
  const pending = 'A Timer is still pending even after the widget tree was disposed';

  for (final ending in [TimerEnding.inDispose, TimerEnding.nextTick, TimerEnding.asyncTeardown]) {
    test('a screen whose timer ends ${ending.name} passes', () async {
      final run = await _round(ending);
      expect('${run.stdout}${run.stderr}', isNot(contains(pending)));
      expect(run.exitCode, 0, reason: '${run.stdout}${run.stderr}');
    });
  }

  test('a screen whose timer never ends still fails, naming the pending timer', () async {
    final run = await _round(TimerEnding.never);
    expect(run.exitCode, isNot(0));
    expect('${run.stdout}${run.stderr}', contains(pending));
  });
}
