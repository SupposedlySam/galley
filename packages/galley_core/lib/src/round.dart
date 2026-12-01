import 'anchor.dart';
import 'frame_key.dart';
import 'frame_tree.dart';
import 'geometry.dart';
import 'hotspot.dart';
import 'json.dart';
import 'mark.dart';
import 'reanchor.dart';
import 'record.dart';

/// What a round's `index.json` says: the records it holds and how many frames were planned.
///
/// The packer writes it and everything downstream reads it (the CLI, the server), through this
/// one type (DESIGN D1: logic two layers need lives in the core, once).
final class RoundManifest {
  /// A manifest. Throws an [ArgumentError] if a record path repeats or there are more records
  /// than planned frames.
  RoundManifest({required List<String> frames, required this.planned})
    : frames = List.unmodifiable(frames) {
    if (planned < frames.length) {
      throw ArgumentError.value(planned, 'planned', 'is less than the ${frames.length} records');
    }
    final seen = <String>{};
    for (final f in frames) {
      if (!seen.add(f)) throw ArgumentError.value(f, 'frames', 'repeats');
    }
  }

  /// Reads the form [toJson] writes. This is the form the packer has written since 0.1.0.
  factory RoundManifest.fromJson(Object? json, String context) {
    final r = JsonReader(json, context);
    final frames = [
      for (final (i, f) in r.list('frames').indexed)
        f is String ? f : throw FormatException('$context.frames[$i]: expected a string'),
    ];
    try {
      return RoundManifest(frames: frames, planned: r.integer('planned'));
    } on ArgumentError catch (e) {
      throw FormatException('$context.${e.name}: ${e.message}');
    }
  }

  /// Each frame's record, relative to the round directory, in render order.
  final List<String> frames;

  /// How many frames the plan asked for.
  final int planned;

  /// How many planned frames have no record: a filtered run (`--plain-name`) or one cut short.
  /// A round with some missing is not a whole round, and a reviewer is told so.
  int get missing => planned - frames.length;

  /// The JSON form [RoundManifest.fromJson] reads.
  JsonMap toJson() => {'frames': frames, 'planned': planned};
}

/// One frame of a round as carry-forward sees it: its record, and its tree if one was read.
final class RoundFrame {
  /// A frame. [tree] is null when the record names no tree, or when it does and the caller
  /// could not read it. Throws an [ArgumentError] for a tree the record says was never
  /// recorded: one of the two is wrong, and carry-forward cannot tell which.
  RoundFrame(this.record, this.tree) {
    if (tree != null && record.tree == null) {
      throw ArgumentError.value(record.key, 'tree', 'given for a record that names no tree');
    }
  }

  /// What the packer kept about the frame.
  final FrameRecord record;

  /// Its widget tree, or null.
  final FrameTree? tree;
}

/// Where a mark is in one round.
sealed class Placement {
  const Placement();

  /// Reads the form [toJson] writes.
  factory Placement.fromJson(Object? json, String context) {
    final r = JsonReader(json, context);
    return switch (r.string('kind')) {
      'raised' => const Raised(),
      'located' => Reanchored(
        Located(
          node: r.read('node', WidgetNode.fromJson),
          decidedBy: _evidence(r, 'decided_by'),
          considered: r.integer('considered'),
          overlap: r.number('overlap'),
        ),
      ),
      'lost' => Reanchored(Lost(r.readList('candidates', WidgetNode.fromJson))),
      'unplaced' => Unplaced(r.string('reason')),
      'retired' => const Retired(),
      'repinned' => const PinnedAgain(),
      final other => throw FormatException('$context.kind: unknown placement "$other"'),
    };
  }

  /// The JSON form [Placement.fromJson] reads.
  JsonMap toJson();

  /// The word a person reads for it: raised, exact, moved, lost, unplaced, retired or
  /// repinned. The
  /// commands print it and the canvas shows it, so both say the same word (DESIGN D1).
  String get name;

  static Evidence _evidence(JsonReader r, String key) {
    final name = r.string(key);
    return Evidence.values.firstWhere(
      (e) => e.name == name,
      orElse: () => throw FormatException('${r.context}.$key: unknown evidence "$name"'),
    );
  }
}

/// The mark was raised in this round, on the widget it names. Nothing was looked up.
final class Raised extends Placement {
  /// Raised.
  const Raised();

  @override
  JsonMap toJson() => {'kind': 'raised'};

  @override
  String get name => 'raised';
}

/// The mark's frame is in the round with a tree, and its widget was looked up: [result] says
/// whether it was found ([Located], Exact or Moved) or not ([Lost]).
final class Reanchored extends Placement {
  /// Looked up, with [result].
  const Reanchored(this.result);

  /// What the lookup found.
  final Reanchoring result;

  @override
  String get name => switch (result) {
    final Located l => l.isExact ? 'exact' : 'moved',
    Lost() => 'lost',
  };

  @override
  JsonMap toJson() => switch (result) {
    Located(:final node, :final decidedBy, :final considered, :final overlap) => {
      'kind': 'located',
      'node': node.toJson(),
      'decided_by': decidedBy.name,
      'considered': considered,
      'overlap': overlap,
    },
    Lost(:final candidates) => {
      'kind': 'lost',
      'candidates': [for (final n in candidates) n.toJson()],
    },
  };
}

/// The mark's frame is in the round, but whether its widget is there cannot be judged, for
/// [reason]: the frame errored, or has no tree.
///
/// Kept apart from [Lost] on purpose. Lost says "the widget is not there", which is a claim
/// about the app; an error frame says nothing about the app's widgets, and a frame that landed
/// on the wrong screen would make every mark Lost for a reason that is not theirs (DESIGN.md,
/// "An unknown is never nothing").
final class Unplaced extends Placement {
  /// Not judged, for [reason].
  const Unplaced(this.reason);

  /// Why it could not be judged.
  final String reason;

  @override
  JsonMap toJson() => {'kind': 'unplaced', 'reason': reason};

  @override
  String get name => 'unplaced';
}

/// The mark's frame is not in the round: the screen, state or axis value was removed, or, for
/// the screen after a tap, no tap on the screen it was tapped on could be the one it followed
/// ([Round.carry], DESIGN D23). The mark and its history are kept, and it is placed again in
/// any later round that has the frame (DESIGN D6).
final class Retired extends Placement {
  /// Retired.
  const Retired();

  @override
  JsonMap toJson() => {'kind': 'retired'};

  @override
  String get name => 'retired';
}

/// A member pinned the mark again in this round, on the widget its [Repinned] event names.
/// Nothing was looked up (DESIGN D24).
///
/// Never in a round's stored placements: a finished round's are never rewritten. [placedNow]
/// makes it from the mark's newest [Repinned], and the next round is carried from there.
final class PinnedAgain extends Placement {
  /// Pinned again.
  const PinnedAgain();

  @override
  JsonMap toJson() => {'kind': 'repinned'};

  @override
  String get name => 'repinned';
}

/// A mark, where it is in one round, and the anchor the next round looks for.
final class Carried {
  /// [mark] at [placement] in [frame] ([Mark.frame] by default), to be looked for next round
  /// at [anchor], after [tap] when the frame shows the screen after one.
  Carried(this.mark, this.placement, this.anchor, {FrameKey? frame, this.tap})
    : frame = frame ?? mark.frame;

  /// A mark in the round it was raised in, on the screen after [tap] when its frame is one.
  Carried.raised(this.mark, {this.tap})
    : placement = const Raised(),
      anchor = mark.anchor,
      frame = mark.frame;

  /// Reads the form [toJson] writes, finding the mark by its id with [markOf].
  ///
  /// A placement names its mark by id and does not copy it: the mark's history grows after the
  /// round, and a copy kept per round would go stale. A placement whose mark [markOf] does not
  /// have is refused.
  factory Carried.fromJson(Object? json, String context, Mark? Function(String id) markOf) {
    final r = JsonReader(json, context);
    final id = r.string('mark');
    final mark = markOf(id);
    if (mark == null) throw FormatException('$context.mark: no mark "$id"');
    // Absent from a placement written before 0.5.12, when a mark was only ever on the frame it
    // was raised on.
    final FrameKey? frame;
    try {
      frame = switch (r.optionalString('frame')) {
        final f? => FrameKey.parse(f),
        null => null,
      };
    } on FormatException catch (e) {
      throw FormatException('$context.frame: ${e.message}');
    }
    return Carried(
      mark,
      r.read('placement', Placement.fromJson),
      r.read('anchor', Anchor.fromJson),
      frame: frame,
      tap: r.readOptional('tap', Hotspot.fromJson),
    );
  }

  /// The mark, unchanged. Its own [Mark.anchor] stays the anchor as raised.
  final Mark mark;

  /// The frame it is in this round. [Mark.frame], the frame it was raised on, unless it shows
  /// the screen after a tap whose id has since moved, and the mark moved with it (DESIGN D23).
  /// The frame the next round looks for.
  final FrameKey frame;

  /// The tap whose screen [frame] shows, as last seen, or null when [frame] is no tap's or the
  /// tap is not known (a mark carried before 0.5.12). Kept when the mark is not found, as
  /// [anchor] is, so a later round can still match it (DESIGN D23).
  final Hotspot? tap;

  /// Where it is in this round.
  final Placement placement;

  /// What the next round looks for: the widget as it was last found.
  ///
  /// The next round compares with where the widget was last seen, not where it was raised, so
  /// Moved means "moved since the last round". A widget that moved once is Moved once and then
  /// Exact. Rejected: always looking from the raised anchor. A widget that moved once would be
  /// Moved in every later round, and a flag that never clears is one reviewers learn to ignore.
  /// Its evidence also goes stale: a call site shifts with each edit above it, and the last
  /// found node has the current one.
  ///
  /// When the widget is not found ([Lost], [Unplaced], [Retired]) this is the last anchor that
  /// was, so a later round that has it again can still find it.
  final Anchor anchor;

  /// The widget's box in this placement's round, or null when the mark is on no widget there.
  ///
  /// Raised: the widget it was pinned to. Pinned again: the widget it was pinned to then.
  /// Located: the widget found, whose box [anchor] took.
  /// Lost, Unplaced and Retired: none. [anchor] then holds where the widget was last seen,
  /// and a pin drawn there would claim a place the round does not have.
  LogicalRect? get box => switch (placement) {
    Raised() || PinnedAgain() || Reanchored(result: Located()) => anchor.rect,
    Reanchored(result: Lost()) || Unplaced() || Retired() => null,
  };

  /// Where the pin is in this placement's round, in the frame's logical pixels: the mark's
  /// offset inside [box]. Null when [box] is.
  ///
  /// The offset is the one it was raised with on the widget it was raised on, and the newest
  /// it was pinned again with ([Mark.pinNow]) everywhere else. Rejected: an offset kept per
  /// placement, a field in every round's placements for what one event already says; a round
  /// placed before the mark was pinned again draws its pin at the newer offset, on its own
  /// widget, which is off by at most the widget's size.
  (double x, double y)? get pin => switch (box) {
    final box? => (placement is Raised ? mark.pin : mark.pinNow).pointIn(box),
    null => null,
  };

  /// The JSON form [Carried.fromJson] reads.
  JsonMap toJson() => {
    'mark': mark.id,
    'frame': '$frame',
    'placement': placement.toJson(),
    'anchor': anchor.toJson(),
    'tap': ?tap?.toJson(),
  };
}

/// A round's frames, for carrying marks into it.
///
/// Pure: the caller reads the records and trees, so the CLI, the server and a test can all
/// carry marks the same way.
final class Round {
  /// A round of [frames]. Throws an [ArgumentError] if two share a key.
  Round(List<RoundFrame> frames, {this.reanchorer = const Reanchorer()})
    : _byKey = {for (final f in frames) f.record.key: f} {
    if (_byKey.length != frames.length) {
      final seen = <FrameKey>{};
      final repeat = frames.firstWhere((f) => !seen.add(f.record.key));
      throw ArgumentError.value(repeat.record.key, 'frames', 'has two frames with this key');
    }
  }

  /// How marks are looked up in a frame's tree.
  final Reanchorer reanchorer;

  final Map<FrameKey, RoundFrame> _byKey;

  /// The frame with [key], or null when the round does not have it.
  RoundFrame? frame(FrameKey key) => _byKey[key];

  /// [previous] carried into this round.
  ///
  /// [tap] is the tap [previous]'s frame shows the screen after, for a placement that does not
  /// record it: a mark as raised on a server, whose placement is made from the mark alone. The
  /// placement's own [Carried.tap] is used when it has one.
  Carried carry(Carried previous, {Hotspot? tap}) {
    final lastTap = previous.tap ?? tap;
    final frame = _byKey[previous.frame];
    if (frame != null) return _placeIn(frame, previous);
    final kept = Carried(
      previous.mark,
      const Retired(),
      previous.anchor,
      frame: previous.frame,
      tap: lastTap,
    );
    if (lastTap == null) return kept;
    return _followTap(previous, lastTap) ?? kept;
  }

  Carried _placeIn(RoundFrame frame, Carried previous) {
    final record = frame.record;
    Carried keep(Placement p) =>
        Carried(previous.mark, p, previous.anchor, frame: record.key, tap: record.after);
    if (record.status == FrameStatus.error) {
      return keep(Unplaced('the frame is an error: ${record.errors.join('; ')}'));
    }
    final tree = frame.tree;
    if (tree == null) {
      return keep(
        Unplaced(
          record.tree == null
              ? 'no tree was recorded for the frame'
              : 'the frame\'s tree ${record.tree} was not read',
        ),
      );
    }
    final result = reanchorer.locate(previous.anchor, tree);
    return Carried(
      previous.mark,
      Reanchored(result),
      result is Located ? Anchor.of(result.node) : previous.anchor,
      frame: record.key,
      tap: record.after,
    );
  }

  /// [previous], a mark on the screen after [tap] whose frame is not in this round, followed
  /// to that tap's screen here; or null when no tap here could be it (DESIGN D23).
  ///
  /// A tap's id is where its widget is built, so an edit above the widget gives the tap a new
  /// id and its screen a new key. Observed on the first adopting app: its screens are edited
  /// most days, so without this a mark on a sheet or a dialog would retire in most rounds. The
  /// screen it was tapped on is looked through for taps at the same [Hotspot.site]:
  ///
  /// - exactly one with the same label: the mark moves to that tap's screen, and is placed
  ///   there as any mark is;
  /// - otherwise exactly one at the site (the label changed too, or there is none): Unplaced,
  ///   naming it, for a reviewer to confirm;
  /// - two or more: Unplaced, saying how many;
  /// - none, or the screen it was tapped on is gone: null.
  ///
  /// Rejected: placing the mark in every candidate's screen and taking the best match. Two
  /// taps that open one sheet would make that a coin toss, reported as Exact. Rejected: a
  /// match on the label alone, which two "Edit" buttons on one screen share. Rejected: keying
  /// the screen by its image, which every visual change moves.
  Carried? _followTap(Carried previous, Hotspot tap) {
    final key = previous.frame;
    // One tap back: in a chain, the screen after the taps before this one, and the mark follows
    // only its own tap's move. A frame no tap made has none to follow.
    final before = key.beforeTap;
    if (before == null || !_byKey.containsKey(before)) return null;
    final atSite = [
      for (final f in _byKey.values)
        if (f.record.before == before && f.record.after!.site == tap.site) f,
    ];
    final named = [
      for (final f in atSite)
        if (tap.label != null && f.record.after!.label == tap.label) f,
    ];
    if (named case [final one]) return _placeIn(one, previous);
    Carried unplaced(String why) =>
        Carried(previous.mark, Unplaced(why), previous.anchor, frame: key, tap: tap);
    return switch (named.isEmpty ? atSite : named) {
      [] => null,
      [final one] => unplaced('one tap could be it: ${_tapName(one.record.after!)}'),
      final many => unplaced('${many.length} taps could be the one this mark followed'),
    };
  }

  static String _tapName(Hotspot tap) => switch (tap.label) {
    final label? => '“$label”',
    null => tap.id,
  };

  /// Every mark in [previous] carried into this round, in the same order: one result per mark,
  /// whatever its status. A verified mark is carried too, since nothing is erased, and a
  /// reviewer may want to see that a fix still holds.
  ///
  /// [tapOf] gives the tap a placement's frame shows the screen after, when the placement does
  /// not record it ([carry]'s `tap`).
  List<Carried> carryAll(List<Carried> previous, {Hotspot? Function(Carried c)? tapOf}) => [
    for (final c in previous) carry(c, tap: tapOf?.call(c)),
  ];
}

/// Where every mark is in one round: one [Carried] per mark, stored as the round's
/// `placements.json`.
///
/// Kept per round, not on the mark, because a mark has a placement in every round it was
/// carried into, and the next round is carried from the last one.
final class Placements {
  /// [carried], at most one per mark. Throws an [ArgumentError] if a mark repeats: a mark is in
  /// one place in a round, and two entries would leave the next round to guess which.
  Placements(List<Carried> carried) : carried = List.unmodifiable(carried) {
    for (final c in carried) {
      if (!identical(_byId.putIfAbsent(c.mark.id, () => c), c)) {
        throw ArgumentError.value(c.mark.id, 'carried', 'places this mark twice');
      }
    }
  }

  /// Reads the form [toJson] writes, finding each mark with [markOf] (see [Carried.fromJson]).
  factory Placements.fromJson(Object? json, String context, Mark? Function(String id) markOf) {
    final r = JsonReader(json, context);
    final carried = r.readList('placements', (j, c) => Carried.fromJson(j, c, markOf));
    try {
      return Placements(carried);
    } on ArgumentError catch (e) {
      throw FormatException('$context.placements: mark "${e.invalidValue}" ${e.message}');
    }
  }

  /// Every placement, in the order they were made.
  final List<Carried> carried;

  final _byId = <String, Carried>{};

  /// Where the mark with [id] is, or null when this round does not place it.
  Carried? of(String id) => _byId[id];

  /// These placements with [more] added. Throws an [ArgumentError] if one places a mark
  /// already placed.
  Placements plus(List<Carried> more) => Placements([...carried, ...more]);

  /// The JSON form [Placements.fromJson] reads.
  JsonMap toJson() => {
    'placements': [for (final c in carried) c.toJson()],
  };
}
