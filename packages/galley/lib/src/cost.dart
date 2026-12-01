import 'package:galley_core/galley_core.dart';

import 'host.dart';
import 'render.dart';

/// What making frames cost in wall time, by where it went (DESIGN D27): the app's mounts,
/// the settles that ended, the settles that ran out [FrameRenderer.settleBudget] and froze, and
/// the screens captured to keep or compare.
///
/// Measured, because the costs of capturing deeper (D23) and further down (D25) were read off
/// test timestamps by hand on the first adopting app, and a cold open there that took four
/// minutes could not be told apart: mounts, a frozen screen waited out again on every render
/// through it, or the renders themselves. Rejected: a figure per frame in its record. Wall time
/// differs on every run, and a record is what a round is compared on, so a record holding it
/// would read as changed on every visit.
final class Cost {
  /// A cost; nothing by default.
  const Cost({
    this.renders = 0,
    this.follows = 0,
    this.mounting = Duration.zero,
    this.settles = 0,
    this.settling = Duration.zero,
    this.freezes = 0,
    this.freezing = Duration.zero,
    this.looking = Duration.zero,
  });

  /// Frames rendered: two for each frame kept (DESIGN D4).
  final int renders;

  /// Taps followed to find where they lead (DESIGN D21).
  final int follows;

  /// Real time in [GalleyHost.mount], over every render and follow.
  final Duration mounting;

  /// Settles that ended, before the budget or with tickers already stopped.
  final int settles;

  /// Wall time in [settles].
  final Duration settling;

  /// Settles that ran out the budget, and froze the screen.
  final int freezes;

  /// Wall time in [freezes]: every frame pumped until the budget ran out.
  final Duration freezing;

  /// Wall time capturing pixels and widgets: each frame kept, and each screen a follow compares.
  final Duration looking;

  /// What this cost beyond [earlier], a cost this one includes.
  Cost operator -(Cost earlier) => Cost(
    renders: renders - earlier.renders,
    follows: follows - earlier.follows,
    mounting: mounting - earlier.mounting,
    settles: settles - earlier.settles,
    settling: settling - earlier.settling,
    freezes: freezes - earlier.freezes,
    freezing: freezing - earlier.freezing,
    looking: looking - earlier.looking,
  );

  /// This cost, in whole milliseconds, beside [wall], the time it was measured over: what is
  /// left of it went to taps, scrolls, layout and Galley's own reading.
  JsonMap toJson(Duration wall) => {
    'wallMs': wall.inMilliseconds,
    'renders': renders,
    'follows': follows,
    'mountMs': mounting.inMilliseconds,
    'settles': settles,
    'settleMs': settling.inMilliseconds,
    'freezes': freezes,
    'freezeMs': freezing.inMilliseconds,
    'lookMs': looking.inMilliseconds,
  };
}

/// Adds up a [Cost] as a renderer works. [now] is the total so far; a span's cost is the total
/// after it less the total before.
final class CostMeter {
  var _now = const Cost();

  /// Everything metered so far.
  Cost get now => _now;

  /// A render began.
  void rendered() => _now = _with(renders: 1);

  /// A follow began.
  void followed() => _now = _with(follows: 1);

  /// A mount took [took].
  void mounted(Duration took) => _now = _with(mounting: took);

  /// A settle took [took], and froze the screen when [froze].
  void settled(Duration took, {required bool froze}) =>
      _now = froze ? _with(freezes: 1, freezing: took) : _with(settles: 1, settling: took);

  /// A capture of the screen took [took].
  void looked(Duration took) => _now = _with(looking: took);

  Cost _with({
    int renders = 0,
    int follows = 0,
    Duration mounting = Duration.zero,
    int settles = 0,
    Duration settling = Duration.zero,
    int freezes = 0,
    Duration freezing = Duration.zero,
    Duration looking = Duration.zero,
  }) => Cost(
    renders: _now.renders + renders,
    follows: _now.follows + follows,
    mounting: _now.mounting + mounting,
    settles: _now.settles + settles,
    settling: _now.settling + settling,
    freezes: _now.freezes + freezes,
    freezing: _now.freezing + freezing,
    looking: _now.looking + looking,
  );
}

/// What one kept frame cost: rendering it twice, and following its taps (DESIGN D27).
final class FrameCost {
  /// A frame's cost.
  const FrameCost({
    required this.key,
    required this.capture,
    required this.captureWall,
    required this.explore,
    required this.exploreWall,
  });

  /// The frame.
  final FrameKey key;

  /// Rendering it twice and comparing, without its taps.
  final Cost capture;

  /// Wall time over [capture].
  final Duration captureWall;

  /// Following each of its taps.
  final Cost explore;

  /// Wall time over [explore].
  final Duration exploreWall;

  /// Wall time over both.
  Duration get wall => captureWall + exploreWall;

  /// The frame's line in `costs.json`.
  JsonMap toJson() => {
    'key': '$key',
    'capture': capture.toJson(captureWall),
    'explore': explore.toJson(exploreWall),
  };
}

/// What a round's frames cost, as `costs.json` holds it and the summary says it.
final class RoundCosts {
  /// The costs of [frames], in the order they were made.
  RoundCosts(Iterable<FrameCost> frames) : frames = List.unmodifiable(frames);

  /// One per frame kept.
  final List<FrameCost> frames;

  /// `costs.json`: each frame's costs, in the order they were made.
  JsonMap toJson() => {
    'frames': [for (final f in frames) f.toJson()],
  };

  /// What the summary says: the wall time over all frames, the share spent waiting out
  /// screens that never settled, and the [top] costliest frames with where their time went.
  /// Empty when no frame was kept.
  List<String> lines({int top = 5}) {
    if (frames.isEmpty) return const [];
    var wall = Duration.zero, freezing = Duration.zero, freezes = 0;
    for (final f in frames) {
      wall += f.wall;
      freezing += f.capture.freezing + f.explore.freezing;
      freezes += f.capture.freezes + f.explore.freezes;
    }
    final costliest = [...frames]..sort((a, b) => b.wall.compareTo(a.wall));
    return [
      'Galley: the frames took ${_s(wall)}; ${_s(freezing)} of it (${_percent(freezing, wall)}) '
          'waiting out $freezes screen(s) that never settled. Each frame\'s costs are in '
          'costs.json.',
      for (final f in costliest.take(top))
        '  ${_s(f.wall)}  ${f.key}: ${f.explore.follows} tap(s) followed in '
            '${_s(f.exploreWall)}, ${f.capture.freezes + f.explore.freezes} freeze(s) in '
            '${_s(f.capture.freezing + f.explore.freezing)}, mounts '
            '${_s(f.capture.mounting + f.explore.mounting)}',
    ];
  }

  static String _s(Duration d) => '${(d.inMilliseconds / 1000).toStringAsFixed(1)} s';

  static String _percent(Duration part, Duration whole) => whole == Duration.zero
      ? '0%'
      : '${(100 * part.inMicroseconds / whole.inMicroseconds).round()}%';
}
