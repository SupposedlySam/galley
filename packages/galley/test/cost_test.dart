import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/cost.dart';
import 'package:galley_core/galley_core.dart';

/// What a round's costs say (DESIGN D27). The meter itself is tested where it is fed, in
/// render_test and packer_test.
void main() {
  FrameKey key(String screen) => FrameKey({'scenario': 'base', 'screen': screen});
  const ms = Duration(milliseconds: 1);

  FrameCost frame(String screen, {int captureMs = 0, int exploreMs = 0, int freezes = 0}) =>
      FrameCost(
        key: key(screen),
        capture: const Cost(renders: 2),
        captureWall: ms * captureMs,
        explore: Cost(follows: 3, freezes: freezes, freezing: ms * (exploreMs ~/ 2)),
        exploreWall: ms * exploreMs,
      );

  test('the meter adds each kind where it belongs, and a span is a difference of totals', () {
    final meter = CostMeter()
      ..rendered()
      ..mounted(ms * 5)
      ..settled(ms * 2, froze: false)
      ..settled(ms * 7, froze: true)
      ..looked(ms * 3);
    final before = meter.now;
    meter
      ..followed()
      ..settled(ms * 11, froze: true);
    final span = meter.now - before;
    expect((before.renders, before.follows, before.settles, before.freezes), (1, 0, 1, 1));
    expect(
      (before.mounting, before.settling, before.freezing, before.looking),
      (ms * 5, ms * 2, ms * 7, ms * 3),
    );
    expect((span.renders, span.follows, span.settles, span.freezes), (0, 1, 0, 1));
    expect(span.freezing, ms * 11);
    expect(span.mounting, Duration.zero);
  });

  test('the summary sums the round, says the share waiting out frozen screens, and names '
      'the costliest frames first', () {
    final lines = RoundCosts([
      frame('cheap', captureMs: 100),
      frame('frozen', captureMs: 1000, exploreMs: 8000, freezes: 3),
      frame('middling', captureMs: 500, exploreMs: 400),
    ]).lines(top: 2);
    expect(lines, hasLength(3));
    // 10.0 s in all; 4.0 s of it in the frozen frame's freezes and 0.2 s in the middling one's.
    expect(
      lines.first,
      startsWith('Galley: the frames took 10.0 s; 4.2 s of it (42%) waiting out 3'),
    );
    expect(lines[1], contains('9.0 s  ${key('frozen')}: 3 tap(s) followed in 8.0 s, 3 freeze(s)'));
    expect(lines[2], contains('0.9 s  ${key('middling')}'));
    expect(lines.join(), isNot(contains('cheap')));
  });

  test('a round with no frame kept says nothing about costs', () {
    expect(RoundCosts(const []).lines(), isEmpty);
  });

  test('costs.json holds each frame, capture and explore apart, in the order they were made', () {
    final json = RoundCosts([frame('a', captureMs: 1), frame('b', exploreMs: 4)]).toJson();
    final frames = json['frames'] as List;
    expect([for (final f in frames) (f as Map)['key']], ['${key('a')}', '${key('b')}']);
    expect((frames[1] as Map)['explore'], {
      'wallMs': 4,
      'renders': 0,
      'follows': 3,
      'mountMs': 0,
      'settles': 0,
      'settleMs': 0,
      'freezes': 0,
      'freezeMs': 2,
      'lookMs': 0,
    });
  });
}
