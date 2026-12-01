import 'dart:collection';

/// The identity of one frame across rounds: the value it takes on every axis.
///
/// For example `device=android-gesture;scenario=offSeason;screen=find-us;text-scale=2.0`.
/// The key holds no hash of the pixels. The same frame in round 5 is the same frame as in
/// round 4 even when its pixels changed, and that is what lets a mark carry forward
/// (docs/DESIGN.md D5).
///
/// The canonical form sorts axes by id, so two keys built in different orders are equal and
/// print the same.
final class FrameKey {
  /// A key from axis id → value id. Ids are checked by [isValidId]; it must not be empty.
  factory FrameKey(Map<String, String> values) {
    if (values.isEmpty) {
      throw ArgumentError.value(values, 'values', 'a frame key needs at least one axis');
    }
    for (final MapEntry(:key, :value) in values.entries) {
      if (!isValidId(key)) throw ArgumentError.value(key, 'axis id', _idRule);
      if (!isValidId(value)) {
        throw ArgumentError.value(value, 'value of axis "$key"', _idRule);
      }
    }
    if (values[afterAxis]?.split(tapSeparator).contains('') ?? false) {
      throw ArgumentError.value(values[afterAxis], 'value of axis "$afterAxis"', _tapsRule);
    }
    if (values[scrollAxis] case final page? when !_page.hasMatch(page)) {
      throw ArgumentError.value(page, 'value of axis "$scrollAxis"', _pageRule);
    }
    final sorted = SplayTreeMap<String, String>.of(values);
    return FrameKey._(UnmodifiableMapView(sorted), _canonical(sorted));
  }

  /// Reads the canonical form [toString] writes.
  factory FrameKey.parse(String source) {
    if (source.isEmpty) throw const FormatException('empty frame key');
    final values = <String, String>{};
    for (final part in source.split(_pairSeparator)) {
      final eq = part.indexOf(_valueSeparator);
      if (eq <= 0 || eq == part.length - 1) {
        throw FormatException('frame key part "$part" is not axis=value', source);
      }
      final axis = part.substring(0, eq);
      if (values.containsKey(axis)) {
        throw FormatException('frame key repeats axis "$axis"', source);
      }
      values[axis] = part.substring(eq + 1);
    }
    try {
      final key = FrameKey(values);
      // A key that parses but is not canonical (axes out of order) would compare equal to the
      // canonical one but hash differently as a string wherever it was stored as one. Refuse it,
      // so every stored key is the canonical spelling.
      if (key._canonicalForm != source) {
        throw FormatException(
          'frame key is not canonical; expected "${key._canonicalForm}"',
          source,
        );
      }
      return key;
    } on ArgumentError catch (e) {
      throw FormatException('${e.message}: ${e.invalidValue}', source);
    }
  }

  const FrameKey._(this.values, this._canonicalForm);

  /// Axis id → value id, sorted by axis id.
  final Map<String, String> values;

  /// The axis that says which screen of the app a frame shows. Every frame a host renders has
  /// it, beside its scenario (the galley package's `frames.dart`).
  static const screenAxis = 'screen';

  final String _canonicalForm;

  /// The axis that says which taps a frame shows its screen after (DESIGN D23): absent on a
  /// frame as the app opens it, and on a frame of the screen after a tap Galley captured (one
  /// that changed it in place, or went to a screen only a tap opens, D26), the [Lead.after] of
  /// that tap. Set by Galley, never by a host.
  ///
  /// Its value is the chain of taps, first to last, each one's own value joined by
  /// [tapSeparator]: `a1.b2` is the screen after `b2` was tapped on the screen after `a1`.
  /// So a round before chains, whose values are one tap each, reads unchanged.
  static const afterAxis = 'after';

  /// What joins the taps of a chain in an [afterAxis] value: `.`, which an id may hold and a
  /// tap's own value (16 hex digits) never does. Rejected: a second axis per tap
  /// (`after-2=b2`), which a canvas grouping its columns by axis would have to know runs on
  /// without end, and which spells one chain over several axes a reader must put in order.
  static const tapSeparator = '.';

  /// The taps this key's screen is after, first to last: empty for a screen as the app opens
  /// it.
  List<String> get taps => values[afterAxis]?.split(tapSeparator) ?? const [];

  /// The key of the screen after [tap] on this key's screen: every other axis the same, and
  /// [tap] last in the chain. Throws an [ArgumentError] when [tap] is not an id, or holds
  /// [tapSeparator], which would read as two taps.
  FrameKey afterTap(String tap) {
    if (!isValidId(tap) || tap.contains(tapSeparator)) {
      throw ArgumentError.value(tap, 'tap', '$_idRule, and not "$tapSeparator"');
    }
    return withValue(afterAxis, [...taps, tap].join(tapSeparator));
  }

  /// The key of the screen the last of [taps] was tapped on, or null for a screen no tap made.
  ///
  /// What a tap that goes back returns to, and the frame a mark on this one followed its tap
  /// from. One tap back, not to the screen as the app opens it: a dialog's "Cancel" on a
  /// screen a tab already changed brings back that tab.
  FrameKey? get beforeTap => switch (taps) {
    [] => null,
    [_] => without(afterAxis),
    final chain => withValue(afterAxis, chain.take(chain.length - 1).join(tapSeparator)),
  };

  /// The axis that says how many pages below the fold a frame shows its screen scrolled
  /// (DESIGN D25): absent on page 0, the screen as it opens, and a whole number above 0
  /// otherwise. Set by Galley, never by a host.
  ///
  /// A page is scrolled before any tap: `after=a1;scroll=1` is the screen scrolled down a page,
  /// then tapped. Rejected: a pixel offset as the value, which differs on every device and text
  /// scale, so one page would be a different key on each and the preview could not keep it as a
  /// reviewer changes device.
  static const scrollAxis = 'scroll';

  /// How many pages below the fold this key's screen is scrolled: 0 for none.
  int get page => switch (values[scrollAxis]) {
    final n? => int.parse(n),
    null => 0,
  };

  /// The key of this key's screen scrolled [page] pages down: every other axis the same, and no
  /// [scrollAxis] for page 0. Throws an [ArgumentError] for a negative [page].
  FrameKey onPage(int page) {
    if (page < 0) throw ArgumentError.value(page, 'page', 'must not be negative');
    return page == 0 ? without(scrollAxis) : withValue(scrollAxis, '$page');
  }

  /// Whether [id] may be an axis id or a value id: letters, digits, `_`, `-` and `.`.
  ///
  /// `=` and `;` are the canonical form's separators, so they are excluded. So is
  /// whitespace, which reads ambiguously in a URL or a log line.
  static bool isValidId(String id) => _id.hasMatch(id);

  /// The value on [axis], or null when this key does not have that axis.
  String? operator [](String axis) => values[axis];

  /// A copy with [axis] set to [value].
  FrameKey withValue(String axis, String value) => FrameKey({...values, axis: value});

  /// A copy without [axis]: this key itself when it has none. Throws an [ArgumentError] when
  /// [axis] is its only one, since a key needs an axis.
  FrameKey without(String axis) =>
      values.containsKey(axis) ? FrameKey({...values}..remove(axis)) : this;

  @override
  bool operator ==(Object other) => other is FrameKey && other._canonicalForm == _canonicalForm;

  @override
  int get hashCode => _canonicalForm.hashCode;

  /// The canonical form [FrameKey.parse] reads.
  @override
  String toString() => _canonicalForm;

  static final _id = RegExp(r'^[A-Za-z0-9_.\-]+$');
  static const _idRule = 'must be letters, digits, "_", "-" or "."';
  static const _tapsRule = 'is taps joined by "$tapSeparator", and none of them may be empty';
  static final _page = RegExp(r'^[1-9][0-9]*$');
  static const _pageRule = 'is a whole number above 0, with no leading 0';
  static const _pairSeparator = ';';
  static const _valueSeparator = '=';

  static String _canonical(SplayTreeMap<String, String> sorted) =>
      [for (final MapEntry(:key, :value) in sorted.entries) '$key$_valueSeparator$value']
          .join(_pairSeparator);
}
