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
/// A third kind is not a variation at all: the screen after a tap that changed it in place
/// ([FrameKey.afterAxis], DESIGN D23). A reviewer reaches it by tapping, as on the device, and
/// leaves it by [back] or by moving on; it is never offered in [axes]. While it is shown, a
/// variation chosen keeps it where the round has it: it outranks every axis but the screen's
/// own state and variant, so a reviewer looking at an open menu who picks another device sees
/// the menu open there, or on the nearest device that has it, said in [differs]. The screen's
/// own state outranks it: a state the tap was never captured in shows as itself.
///
/// A page below the fold ([FrameKey.scrollAxis], DESIGN D25) is the same kind: reached by
/// [nextPage] and [previousPage], as a user scrolls, never offered in [axes], and kept where the
/// round has it when a variation is chosen. It outranks the tap, since a tap's frame is on the
/// page it was tapped on. Moving a page is not remembered for [back]: a reviewer who scrolls
/// and steps back goes to the screen before, as a user's back button does, not up the page.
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
    _wanted = Map.of(start.values)..remove(FrameKey.screenAxis);
  }

  /// The round.
  final int n;

  /// Every frame of it, in its order.
  final List<RoundFrame> frames;

  final Map<FrameKey, RoundFrame> _byKey;

  /// The axes that belong to a screen ([PreviewSession]): its state, and its variant.
  static const local = ['scenario', 'variant'];

  /// The screen's own axes in the order they outrank one another: its state and variant, then
  /// its page, then the tap, made on that page.
  static const _stateOrder = [...local, FrameKey.scrollAxis, FrameKey.afterAxis];

  /// The order the nearest frame is looked for in, after [_stateOrder]: what changes a screen most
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
  ///
  /// Never the tap a frame was captured after ([FrameKey.afterAxis]), nor its page: the one
  /// asked for is always the one shown ([_show]).
  Map<String, String> get differs => {
    for (final MapEntry(:key, :value) in _wanted.entries)
      if (_current.record.key.values[key] != value) key: value,
  };

  /// The screen's own variations ([local]) the reviewer had before the tap that brought them
  /// here, each with its value, that this screen has no frame in: empty when the tap kept them
  /// all, or the reviewer has since chosen one, stepped back, or moved on.
  ///
  /// Said, as [differs] is, and not left to be noticed (since 0.5.10). A tap from a screen in
  /// one state to a screen that was rendered only in others shows one of the others, and
  /// nothing else on the screen says it is not the state the reviewer was in (asked for by the
  /// first adopting app, whose tab bar's every tab led to a screen rendered in another state). Not in [differs]: the reviewer did not ask for that state on this screen, which
  /// does not have it, and choosing it there is not offered.
  Map<String, String> get notKept => Map.unmodifiable(_notKept);
  Map<String, String> _notKept = const {};

  /// The frames of [current]'s screen.
  List<RoundFrame> get screenFrames => _onScreen(_screenOf(_current));

  /// The axes other than the screen that the round's frames take more than one value on, in
  /// the order [local] then the nearest-frame order: what a reviewer can change. Not the tap
  /// a frame was captured after, which is reached by tapping ([follow]), nor its page, reached
  /// by scrolling ([nextPage]).
  List<String> get axes {
    final values = <String, Set<String>>{};
    for (final f in frames) {
      for (final MapEntry(:key, :value) in f.record.key.values.entries) {
        if (!_reached.contains(key)) {
          (values[key] ??= {}).add(value);
        }
      }
    }
    return _ordered([
      for (final MapEntry(:key, :value) in values.entries)
        if (value.length > 1) key,
    ]);
  }

  /// The axes a reviewer reaches by using the screen, not by choosing: its id, its page and the
  /// taps it was captured after.
  static const _reached = {FrameKey.screenAxis, FrameKey.scrollAxis, FrameKey.afterAxis};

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
    if (isLocal(axis)) _notKept = const {};
    _show(_nearest(_screenOf(_current))!, remember: false);
  }

  /// What a tap on [hotspot] does to the preview. A lead whose screen after it the round
  /// captured ([Lead.after]) moves to the frame of this one after it: a [ChangesHere] (DESIGN
  /// D23), or a [LeadsTo] a screen only a tap opens (D26). A [LeadsTo] a screen the round
  /// rendered moves there, and a [GoesBack] on a frame after a tap moves to the frame it was
  /// captured from; each is remembered for [back]. Anything else leaves the preview where it is
  /// and says why ([Moved], [NotRendered], [StayedPut]).
  ///
  /// One that leaves it is held as [stayed], for the page to say why.
  TapResult follow(Hotspot hotspot) {
    final result = switch (hotspot.leads) {
      // Asked of the lead, not of its kind: a capture is a capture whatever the tap did.
      Lead(:final after?) when _afterOf(after) != null => _changeTo(_afterOf(after)!),
      LeadsTo(:final uri) => switch (_screenAt(uri)) {
        final screen? => _moveTo(screen),
        null => NotRendered(uri),
      },
      GoesBack() when _before() != null => _changeTo(_before()!),
      final lead => StayedPut(lead),
    };
    if (result is! Moved) {
      _stayed = (hotspot: hotspot, result: result);
      notifyListeners();
    }
    return result;
  }

  /// The last tap that left the preview where it was, and what it did instead, until the
  /// preview shows a frame again ([_show]): null when there is none.
  ///
  /// Held here, not in a snackbar: the page says it beside the frame, in the band kept for
  /// notes, for as long as it is true. A snackbar was laid over the phone and gone in four
  /// seconds (observed on the first adopting app).
  ({Hotspot hotspot, TapResult result})? get stayed => _stayed;
  ({Hotspot hotspot, TapResult result})? _stayed;

  RoundFrame? _afterOf(String after) =>
      _byKey[_current.record.key.withValue(FrameKey.afterAxis, after)];

  /// The frame the one shown was captured from, before its last tap ([FrameKey.beforeTap]):
  /// null when it shows no tap.
  ///
  /// The frame, not [back]'s last step: a reviewer who came to the screen after a tap by a link
  /// has no step, and the tap still closes what the tap before opened. One tap back, not to the
  /// screen as the app opens it: after a choice in a sheet a menu opened, a tap that goes back
  /// closes the sheet and leaves the menu open, as on the device.
  RoundFrame? _before() => switch (_current.record.key.beforeTap) {
    final before? => _byKey[before],
    null => null,
  };

  /// The record of the round's frame at [key], or null when the round has none: what names
  /// the taps a frame was captured after (the board's `tapsName`).
  FrameRecord? recordOf(FrameKey key) => _byKey[key]?.record;

  Moved _changeTo(RoundFrame after) {
    _show(after, remember: true);
    return Moved(_current);
  }

  /// The frame of the page below [current], when the round captured it: null on the last page
  /// captured, and on a frame after a tap, whose page below is never captured (DESIGN D25).
  RoundFrame? get nextPageFrame => _byKey[_current.record.key.onPage(_current.record.key.page + 1)];

  /// The frame of the page above [current]: null on the first page, and on a frame after a tap,
  /// whose page above is the frame it was tapped on with the tap not made.
  RoundFrame? get previousPageFrame => switch (_current.record.key.page) {
    0 => null,
    final page => _byKey[_current.record.key.onPage(page - 1)],
  };

  /// Moves to the page below, as a user scrolls down. Returns false, changing nothing, when the
  /// round has none ([nextPageFrame]).
  bool nextPage() => _scrollTo(nextPageFrame);

  /// Moves to the page above, as a user scrolls up. Returns false, changing nothing, when the
  /// round has none ([previousPageFrame]).
  bool previousPage() => _scrollTo(previousPageFrame);

  bool _scrollTo(RoundFrame? page) {
    if (page == null) return false;
    _show(page, remember: false);
    return true;
  }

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
    // The page and the tap it showed, or none: the screen as the app opened it is neither
    // scrolled nor tapped.
    _askStateOf(previous);
    _notKept = const {};
    _show(_nearest(_screenOf(previous))!, remember: false);
  }

  /// Shows [key], as a link from elsewhere on the canvas does: its every value asked for.
  /// Returns false, changing nothing, when the round has no such frame.
  bool show(FrameKey key) {
    final f = _byKey[key];
    if (f == null) return false;
    _wanted = Map.of(key.values)..remove(FrameKey.screenAxis);
    _notKept = const {};
    _show(f, remember: true);
    return true;
  }

  final _history = <RoundFrame>[];

  Moved _moveTo(String screen) {
    // A state or variant the screen has none of is no longer asked for, and the frame nearest
    // to the rest is shown: its own state that has the reviewer's device, text size and the
    // rest, before one that does not. Its values are then asked for, so what is shown is what
    // is asked, and the one left is said ([notKept]).
    //
    // Rejected: the screen's first state in the round, which this took before 0.5.10. A
    // screen whose first state was rendered on one device only showed that device to a
    // reviewer on another, though another state of it had theirs.
    final on = _onScreen(screen);
    final left = <String, String>{};
    for (final axis in local) {
      final asked = _wanted[axis];
      if (asked != null && !on.any((f) => f.record.key.values[axis] == asked)) {
        left[axis] = asked;
        _wanted.remove(axis);
      }
    }
    final shown = _nearest(screen)!;
    for (final axis in left.keys) {
      if (shown.record.key.values[axis] case final own?) _wanted[axis] = own;
    }
    _notKept = left;
    _show(shown, remember: true);
    return Moved(_current);
  }

  void _show(RoundFrame f, {required bool remember}) {
    if (remember && f != _current) _history.add(_current);
    _current = f;
    _stayed = null;
    // The page and the tap shown are the ones asked for from here on, and none when none is
    // shown: neither is asked for where it is not ([differs]).
    _askStateOf(f);
    notifyListeners();
  }

  /// Asks for the page [f] is on and the tap it was captured after, or for none of either when
  /// it has none.
  void _askStateOf(RoundFrame f) {
    for (final axis in const [FrameKey.scrollAxis, FrameKey.afterAxis]) {
      if (f.record.key.values[axis] case final value?) {
        _wanted[axis] = value;
      } else {
        _wanted.remove(axis);
      }
    }
  }

  /// The frame of [screen] nearest to [_wanted]: the one matching the most important axes, in
  /// [local], then the page, then the tap, then nearest-frame order, and among equals the first
  /// in the round.
  ///
  /// The page and the tap are scored when none is asked for too, so the screen as the app opens
  /// it is nearer than one scrolled or a tap changed, whatever the round's order.
  RoundFrame? _nearest(String screen) {
    final order = _ordered({..._wanted.keys, FrameKey.scrollAxis, FrameKey.afterAxis}.toList());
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
      // A frame captured after a tap is not where a tap to its screen lands (DESIGN D23), nor
      // one scrolled down: a screen opens at its top (DESIGN D25).
      if (f.record.after != null || f.record.key.page != 0 || !LandedAt(f.record.uri).isAt(uri)) {
        continue;
      }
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

  static String _screenOf(RoundFrame f) => f.record.key.values[FrameKey.screenAxis] ?? '';

  static List<String> _ordered(List<String> axes) {
    int rank(String a) {
      final l = _stateOrder.indexOf(a);
      if (l >= 0) return l;
      final g = _globalOrder.indexOf(a);
      return _stateOrder.length + (g >= 0 ? g : _globalOrder.length);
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
