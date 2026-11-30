import 'package:galley_core/galley_core.dart';
import 'package:material_ui/material_ui.dart';

/// Where the preview is: one frame of a round, the variations the reviewer asked for, and how
/// they got there (DESIGN D21).
///
/// A reviewer moves through the app as a user would, by tapping its hotspots, and changes what
/// they look at as they would in a widget catalogue, by choosing a variation. The two kinds of
/// variation behave differently, and that is the point of this class:
///
/// - **This screen's** ([local]): its state (the scenario) and its variant. They belong to the
///   screen: another screen may have no such state. Moving to a screen keeps them when that
///   screen has them, and takes the screen's own otherwise.
/// - **Everywhere** (every other axis): device, text scale, theme, platform, language, and any other
///   axis the app adds. They belong to the person looking, not the screen, so they stay as
///   chosen through every tap. Where a screen was not rendered that way (the planner pairs
///   values, it does not cross them all: DESIGN D9), the nearest frame is shown and [differs]
///   names each axis that is not as chosen. Rejected: quietly showing the nearest, which would
///   let a reviewer believe they checked 2.0× text on a screen they saw at 1.0×.
///
/// Pure, with no widgets: the page draws it and a test drives it.
final class PreviewSession extends ChangeNotifier {
  /// A preview of [frames], round [n], opened on [start].
  ///
  /// Throws an [ArgumentError] when [start] is not one of [frames].
  PreviewSession(this.n, List<RoundFrame> frames, FrameKey start)
    : frames = List.unmodifiable(frames),
      _byKey = {for (final f in frames) f.record.key: f} {
    final first = _byKey[start];
    if (first == null) throw ArgumentError.value(start, 'start', 'is not a frame of round $n');
    _current = first;
    _wanted = Map.of(start.values)..remove(screenAxis);
  }

  /// The round.
  final int n;

  /// Every frame of it, in its order.
  final List<RoundFrame> frames;

  final Map<FrameKey, RoundFrame> _byKey;

  /// The axis that says which screen a frame is.
  static const screenAxis = 'screen';

  /// The axes that belong to a screen ([PreviewSession]): its state, and its variant.
  static const local = ['scenario', 'variant'];

  /// The order the nearest frame is looked for in, after [local]: what changes a screen most
  /// first. A frame on the asked-for device at the wrong text scale is nearer than one at the
  /// asked-for scale on another device. Axes the app adds come after these, by name.
  static const _globalOrder = ['device', 'platform', 'text-scale', 'brightness', 'locale'];

  /// The frame shown.
  RoundFrame get current => _current;
  late RoundFrame _current;

  /// The value asked for on every axis but the screen.
  Map<String, String> get wanted => Map.unmodifiable(_wanted);
  late Map<String, String> _wanted;

  /// The axes whose value in [current] is not the one asked for, each with the value asked
  /// for: empty when the frame is exactly what was asked.
  Map<String, String> get differs => {
    for (final MapEntry(:key, :value) in _wanted.entries)
      if (_current.record.key.values[key] != value) key: value,
  };

  /// The frames of [current]'s screen.
  List<RoundFrame> get screenFrames => _onScreen(_screenOf(_current));

  /// The axes other than the screen that the round's frames take more than one value on, in
  /// the order [local] then the nearest-frame order: what a reviewer can change.
  List<String> get axes {
    final values = <String, Set<String>>{};
    for (final f in frames) {
      for (final MapEntry(:key, :value) in f.record.key.values.entries) {
        if (key != screenAxis) (values[key] ??= {}).add(value);
      }
    }
    return _ordered([
      for (final MapEntry(:key, :value) in values.entries)
        if (value.length > 1) key,
    ]);
  }

  /// Whether [axis] belongs to a screen, or to the reviewer ([PreviewSession]).
  static bool isLocal(String axis) => local.contains(axis);

  /// The values [axis] takes: for a [local] axis, on [current]'s screen; for a global one,
  /// anywhere in the round, since it stays chosen as the reviewer moves to other screens.
  List<String> valuesOf(String axis) => [
    ...{for (final f in isLocal(axis) ? screenFrames : frames) ?f.record.key.values[axis]},
  ];

  /// Whether this screen has a frame with [axis] at [value] and every other axis as asked: what
  /// choosing it would show exactly, with nothing [differs].
  bool rendered(String axis, String value) {
    final want = {..._wanted, axis: value};
    return screenFrames.any(
      (f) => want.entries.every((e) => f.record.key.values[e.key] == e.value),
    );
  }

  /// Asks for [value] on [axis], and shows this screen's nearest frame to what is asked.
  void choose(String axis, String value) {
    if (_wanted[axis] == value) return;
    _wanted[axis] = value;
    _show(_nearest(_screenOf(_current))!, remember: false);
  }

  /// What a tap on [hotspot] does to the preview. A [LeadsTo] a screen the round rendered moves
  /// there, and is remembered for [back]; anything else leaves the preview where it is and
  /// says why ([Moved], [NotRendered], [StayedPut]).
  TapResult follow(Hotspot hotspot) => switch (hotspot.leads) {
    LeadsTo(:final uri) => switch (_screenAt(uri)) {
      final screen? => _moveTo(screen),
      null => NotRendered(uri),
    },
    final lead => StayedPut(lead),
  };

  /// Whether there is a step to go [back] to.
  bool get canGoBack => _history.isNotEmpty;

  /// Goes back to the frame shown before the last tap, with the variations it had then. Global
  /// variations stay as they are now: the reviewer chose them, and they hold everywhere.
  void back() {
    if (_history.isEmpty) return;
    final previous = _history.removeLast();
    for (final axis in local) {
      if (previous.record.key.values[axis] case final v?) _wanted[axis] = v;
    }
    _show(_nearest(_screenOf(previous))!, remember: false);
  }

  /// Shows [key], as a link from elsewhere on the canvas does: its every value asked for.
  /// Returns false, changing nothing, when the round has no such frame.
  bool show(FrameKey key) {
    final f = _byKey[key];
    if (f == null) return false;
    _wanted = Map.of(key.values)..remove(screenAxis);
    _show(f, remember: true);
    return true;
  }

  final _history = <RoundFrame>[];

  Moved _moveTo(String screen) {
    // The screen's own state and variant, when it has none like the one asked for.
    final on = _onScreen(screen);
    for (final axis in local) {
      final asked = _wanted[axis];
      if (asked != null && !on.any((f) => f.record.key.values[axis] == asked)) {
        if (on.first.record.key.values[axis] case final own?) {
          _wanted[axis] = own;
        } else {
          _wanted.remove(axis);
        }
      }
    }
    _show(_nearest(screen)!, remember: true);
    return Moved(_current);
  }

  void _show(RoundFrame f, {required bool remember}) {
    if (remember && f != _current) _history.add(_current);
    _current = f;
    notifyListeners();
  }

  /// The frame of [screen] nearest to [_wanted]: the one matching the most important axes, in
  /// [local] then nearest-frame order, and among equals the first in the round.
  RoundFrame? _nearest(String screen) {
    final order = _ordered(_wanted.keys.toList());
    RoundFrame? best;
    List<bool>? bestScore;
    for (final f in _onScreen(screen)) {
      final score = [for (final a in order) f.record.key.values[a] == _wanted[a]];
      if (bestScore == null || _better(score, bestScore)) {
        best = f;
        bestScore = score;
      }
    }
    return best;
  }

  static bool _better(List<bool> a, List<bool> b) {
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return a[i];
    }
    return false;
  }

  /// The screen a tap to [uri] lands on: one whose frames show that uri, as the router reported
  /// it ([LandedAt.isAt], path and query). The current scenario's when it has one.
  String? _screenAt(Uri uri) {
    String? found;
    for (final f in frames) {
      if (!LandedAt(f.record.uri).isAt(uri)) continue;
      final screen = _screenOf(f);
      if (f.record.key.values['scenario'] == _wanted['scenario']) return screen;
      found ??= screen;
    }
    return found;
  }

  List<RoundFrame> _onScreen(String screen) => [
    for (final f in frames)
      if (_screenOf(f) == screen) f,
  ];

  static String _screenOf(RoundFrame f) => f.record.key.values[screenAxis] ?? '';

  static List<String> _ordered(List<String> axes) {
    int rank(String a) {
      final l = local.indexOf(a);
      if (l >= 0) return l;
      final g = _globalOrder.indexOf(a);
      return g >= 0 ? local.length + g : local.length + _globalOrder.length;
    }

    return axes..sort((a, b) {
      final byRank = rank(a).compareTo(rank(b));
      return byRank != 0 ? byRank : a.compareTo(b);
    });
  }
}

/// What a tap did to the preview.
sealed class TapResult {
  const TapResult();
}

/// The preview moved to [to].
final class Moved extends TapResult {
  /// Moved to [to].
  const Moved(this.to);

  /// The frame shown now.
  final RoundFrame to;
}

/// The tap leads to [uri], which no frame of the round shows: the preview stays.
final class NotRendered extends TapResult {
  /// Leads to [uri], not rendered.
  const NotRendered(this.uri);

  /// Where the app went.
  final Uri uri;
}

/// The tap leads nowhere the preview can go, and [lead] says what it did instead.
final class StayedPut extends TapResult {
  /// Stayed, because of [lead].
  const StayedPut(this.lead);

  /// What the tap did, as captured.
  final Lead lead;
}
