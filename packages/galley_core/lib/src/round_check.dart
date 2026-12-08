import 'frame_key.dart';
import 'frame_tree.dart';
import 'json.dart';
import 'provenance.dart';
import 'record.dart';
import 'round.dart';
import 'stored_round.dart';

/// What `galley pack --check` found in a round a producer wrote, before it is adopted (open
/// round format § 2, § 3.3).
///
/// A [problems] entry refuses the round. A [notes] entry is reported and does not: a planned
/// frame the producer did not write is counted as missing (DESIGN D28), never refused, so one
/// screen that will not render does not cost the review every other screen.
///
/// What is checked is what can be read from the round alone: that it reads as a stored round
/// does ([StoredRound.read]), that it says which format it is in and what it supplied, and that
/// what it contains agrees with that. A round that claims no `hotspots` and has a frame with
/// hotspots is refused, because the canvas would show taps the producer says it cannot record.
/// A round that claims `hotspots` and has a rendered frame without them is refused too, because
/// that frame would read as "nothing to tap", which is a claim, where the truth is "not looked".
///
/// A field no reader read is refused when the round's format is one this Galley writes or older:
/// a producer writing format 1.0 that writes `semantics_label` meant `semantics`, and a frame
/// read without it would say it has no labels. In a round of a newer minor of the format, such
/// a field is what that minor added, and is a note (§ 2: a reader keeps unknown fields and
/// ignores them).
///
/// Not checked here: that a frame renders the same twice (§ 3.3), which only the producer can
/// see; and the PNG's size against the surface, which needs the image decoded.
final class RoundCheck {
  RoundCheck._(this.round, this.problems, this.notes);

  /// Checks the round in [files]. [exists] says whether a file of the round, such as a frame's
  /// PNG, is there: [RoundFiles] reads JSON only.
  static Future<RoundCheck> of(
    RoundFiles files, {
    required Future<bool> Function(String path) exists,
  }) async {
    final kept = _Kept(files);
    final reads = JsonReads();
    final StoredRound round;
    try {
      round = await reads.record(() => StoredRound.read(kept));
    } on FormatException catch (e) {
      return RoundCheck._(null, [e.message], const []);
    } on RoundFileMissing catch (e) {
      return RoundCheck._(null, ['${e.path} is listed and not there'], const []);
    } on ArgumentError catch (e) {
      return RoundCheck._(null, ['${e.message}'], const []);
    }
    final problems = <String>[];
    final notes = <String>[];

    final Object? raw;
    try {
      raw = await kept.json(_roundJson);
    } on RoundFileMissing {
      return RoundCheck._(round, [
        'there is no $_roundJson: a producer says what wrote the round and what it supplied',
      ], const []);
    }
    if (raw is! JsonMap || !raw.containsKey('format')) {
      problems.add(
        '$_roundJson has no format: a producer writes format ${RoundFormat.current}, and only '
        'a round Galley packed before format 1 is read without one',
      );
    }
    final provenance = (round.provenance as Known<RoundProvenance>).value;
    final producer = provenance.producer;
    if (provenance.has(Capability.fakeTime) != true && producer.settle == null) {
      problems.add(
        '$_roundJson: the producer claims no ${Capability.fakeTime} and states no settle rule '
        '(producer.settle): say how a frame was judged settled',
      );
    }
    switch (provenance.capabilities) {
      case Unrecorded(:final reason):
        problems.add(
          '$_roundJson: capabilities are unrecorded ($reason): a producer says what it supplied',
        );
      case Known(value: final claimed):
        _agree(round, claimed, problems.add);
    }

    for (final f in round.frames) {
      final r = f.record;
      if (r.tree != null && f.tree == null) {
        problems.add('frame ${r.key}: its tree ${r.tree} is not there');
      }
      if (r.image case final image? when !await exists(image)) {
        problems.add('frame ${r.key}: its image $image is not there');
      }
      if (r.status != FrameStatus.error && r.image == null) {
        problems.add(
          'frame ${r.key}: ${r.status.name} with no image; a frame that could not be '
          'captured is an error frame that says why',
        );
      }
    }

    final unread = [
      for (final MapEntry(key: path, value: json) in kept.read.entries) ...reads.unread(json, path),
    ];
    if (unread.isNotEmpty) {
      final format = provenance.format;
      final newer =
          format.major == RoundFormat.current.major && format.minor > RoundFormat.current.minor;
      final what = newer
          ? 'not read by format ${RoundFormat.current}, and kept: the round is format $format'
          : 'not in format $format, which the round says it is in';
      (newer ? notes : problems).add(
        '${unread.length} field${unread.length == 1 ? '' : 's'} $what: ${unread.take(5).join(', ')}'
        '${unread.length > 5 ? ', and ${unread.length - 5} more' : ''}',
      );
    }

    final written = round.frames.length;
    final planned = round.manifest.planned;
    final errors = round.frames.where((f) => f.record.status == FrameStatus.error).length;
    notes.add(
      '$written of $planned planned frames written, $errors of them errors'
      '${written < planned ? '; ${planned - written} missing' : ''}',
    );
    return RoundCheck._(round, List.unmodifiable(problems), List.unmodifiable(notes));
  }

  /// That what [round] holds agrees with the capabilities it [claimed]: for each capability, the
  /// first frame that disagrees and how many do.
  static void _agree(StoredRound round, Set<String> claimed, void Function(String) problem) {
    void each(String capability, String what, bool Function(RoundFrame) wrong) {
      final bad = [
        for (final f in round.frames)
          if (wrong(f)) f.record.key,
      ];
      if (bad.isEmpty) return;
      final more = bad.length > 1 ? ' (and ${bad.length - 1} more)' : '';
      problem(
        claimed.contains(capability)
            ? 'frame ${bad.first}$more: $what, and the round claims $capability'
            : 'frame ${bad.first}$more: $what, and the round does not claim $capability',
      );
    }

    final has = claimed.contains;
    each(Capability.tree, 'names a tree', (f) => !has(Capability.tree) && f.record.tree != null);
    each(
      Capability.sourceLocation,
      'has a node with a source location',
      (f) => !has(Capability.sourceLocation) && _nodes(f).any((n) => n.location != null),
    );
    each(
      Capability.keys,
      'has a node with a key',
      (f) => !has(Capability.keys) && _nodes(f).any((n) => n.key != null),
    );
    each(
      Capability.a11y,
      'has a semantics digest or label',
      (f) =>
          !has(Capability.a11y) &&
          (f.record.semantics != null || _nodes(f).any((n) => n.semanticsLabel != null)),
    );
    each(
      Capability.hotspots,
      has(Capability.hotspots) ? 'was rendered with its hotspots not recorded' : 'has hotspots',
      (f) => has(Capability.hotspots)
          ? f.record.status != FrameStatus.error && f.record.hotspots == null
          : f.record.hotspots != null,
    );
    each(
      Capability.afterTap,
      'shows the screen after a tap',
      (f) => !has(Capability.afterTap) && f.record.key[FrameKey.afterAxis] != null,
    );
    each(
      Capability.scrollPages,
      'is a page scrolled to',
      (f) => !has(Capability.scrollPages) && f.record.key[FrameKey.scrollAxis] != null,
    );
  }

  static List<WidgetNode> _nodes(RoundFrame f) => f.tree?.nodes ?? const [];

  static const _roundJson = 'round.json';

  /// The round as read, or null when it did not read: [problems] then says why.
  final StoredRound? round;

  /// What refuses it. Empty when it may be adopted.
  final List<String> problems;

  /// What is reported about it and refuses nothing, such as how many planned frames are missing.
  final List<String> notes;

  /// Whether it may be adopted.
  bool get passes => problems.isEmpty;
}

/// [files], keeping each file as first decoded, so that what the readers read is judged on the
/// very objects they read.
final class _Kept implements RoundFiles {
  _Kept(this._files);

  final RoundFiles _files;

  /// Each file read, by path, in the order read.
  final read = <String, Object?>{};

  @override
  Future<Object?> json(String path) async =>
      read.containsKey(path) ? read[path] : read[path] = await _files.json(path);
}
