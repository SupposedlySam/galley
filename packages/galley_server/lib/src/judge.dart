import 'package:galley_core/galley_core.dart';

import 'membership.dart';
import 'rows.dart';
import 'writes.dart';

/// The most files one round's manifest may list (DESIGN D15). The first adopting app's round
/// is about 310; this leaves room for an app many times its size, and stops a manifest that
/// would take the server's disk a file at a time.
const maxManifestFiles = 5000;

/// The largest file a round may hold, in bytes (DESIGN D15). A frame's PNG at three times a
/// tablet's pixels is a few megabytes; a file past this is not a frame.
const maxFileBytes = 20 * 1024 * 1024;

/// Whether [write] may land: [Allowed], [Rejected], which the server's `before*` hook answers
/// as a 400, or [Stale], which it answers as a 409 (DESIGN D19).
///
/// The hooks gather what the server knows (the row being written, the rows it depends on, and
/// the writer's membership) into a [Write], and ask here, in process. Every judgment of what
/// may be written is made here, over galley_core, inside the step in which the server makes
/// the write, one at a time. Rejected: the same rules written again in the hooks. The copy
/// would be every rule below, and a test comparing the two could only cover the cases someone
/// listed.
///
/// Who may write at all (a member who is not revoked, the owner for a round) is the tables'
/// row rules, which the server applies before a hook runs. What they may write, which depends
/// on the content and the mark's history, is decided here.
///
/// Typed writes in, a typed verdict out. The judge took a map and answered one while it was a
/// program PocketBase's hooks ran (D15); its callers are now Dart, in the same process, and a
/// map let a hook send a field misspelled, or none, and learn it only from a refusal at run
/// time. What a client wrote is still read here, field by field, and a field that does not
/// read is [Rejected] by name ([Write] says which fields are which).
Verdict judge(Write write) {
  try {
    return switch (write) {
      MarkWrite() => _mark(write),
      EventWrite() => _event(write),
      RoundWrite() => _round(write),
      FileWrite() => _file(write),
      FinishWrite() => _finish(write),
      MemberWrite() => _member(write),
      VisitWrite() => _visit(write),
      TriedWrite() => _tried(write),
      RoundVerdictWrite() => _roundVerdict(write),
    };
  } on FormatException catch (e) {
    return Rejected(e.message);
  }
}

/// [why] the write is rejected, or [Allowed] when there is none.
Verdict _unless(String? why) => why == null ? const Allowed() : Rejected(why);

Verdict _mark(MarkWrite w) {
  final n = w.round.number, newest = w.newestFinished;
  final frame = _frameKey(w.frame, 'mark.frame');
  // Read for what they say, so a malformed anchor or pin is rejected with its field named.
  Anchor.fromJson(w.anchor, 'mark.anchor');
  PinOffset.fromJson(w.pin, 'mark.pin');
  if (!w.round.finished) return Rejected('round $n is still being pushed');
  if (n != newest) return Stale('round $n is out: round $newest is the newest; reload');
  if (!_frames(w.round.frames, 'round.frames').contains(frame)) {
    return Rejected('round $n has no frame $frame');
  }
  return _unless(markNoteRefusal(w.note));
}

Verdict _event(EventWrite w) {
  final writer = w.writer;
  if (writer == null) return const Rejected('only a member of the galley writes to its marks');
  final mark = markOfRow(w.mark, w.history, 'event.mark');
  final history = w.history.length;
  if (w.seq != history + 1) {
    return Stale('event ${w.seq} is not next: the mark has $history; reload');
  }
  final event = eventOfRow({
    'kind': w.kind,
    'answer': w.answer,
    'commit': w.commit,
    'note': w.note,
    'place': w.place,
    // Signed as the writer, whatever the client sent.
    'by': writer.alias,
    // The server's `created` is the event's time; any time judges the same.
    'at': DateTime.now().toUtc().toIso8601String(),
  }, 'event');
  if (event is Answered && writer.role != MemberRole.owner) {
    return const Rejected("only the galley's owner answers a mark");
  }
  if (eventRefusal(event) case final why?) return Rejected(why);
  if (event is Repinned) {
    final newest = w.newestFinished;
    final refusal = repinRefusal(
      event,
      newest: newest?.number,
      frames: newest == null ? const [] : _frames(newest.frames, 'round.frames'),
    );
    // A pin in a round that is no longer the newest was read before a push landed: reload.
    if (refusal != null && newest != null && event.round < newest.number) return Stale(refusal);
    if (refusal case final why?) return Rejected(why);
  }
  try {
    mark.record(event);
    return const Allowed();
  } on StateError catch (e) {
    return Rejected(e.message);
  }
}

Verdict _round(RoundWrite w) {
  final next = (w.newest ?? 0) + 1;
  _frames(w.frames, 'round.frames');
  _manifest(w.manifest);
  return _unless(
    w.number == next ? null : 'round ${w.number} is not next: the next round is $next',
  );
}

Verdict _file(FileWrite w) {
  final path = w.path;
  if (w.round.finished) {
    return const Rejected('the round is finished, and a finished round is not changed');
  }
  final listed = _manifest(w.round.manifest)[path];
  if (listed == null) return Rejected("the round's manifest does not list $path");
  // Stale, not Rejected: the writer's list of the round's rows is out of date, which reading
  // it again mends. A request that outlasted the front door's wait still lands, and a resumed
  // push that listed the rows while it was being written sent it again (2026-12-02).
  if (w.filed) return Stale('the round already has $path');
  if (w.size != listed.size) {
    return Rejected('$path is ${w.size} bytes, and the manifest says ${listed.size}');
  }
  // The bytes are stored by the row's hash, and a reader checks them against the manifest's:
  // a file that lands under another hash is one no reader can ever read.
  if (w.sha256 != listed.sha256) {
    return Rejected('$path hashes to ${w.sha256}, and the manifest says ${listed.sha256}');
  }
  return const Allowed();
}

Verdict _finish(FinishWrite w) {
  final n = w.round.number;
  if (w.round.finished) return Rejected('round $n is already finished');
  final files = w.files.toSet();
  final missing = [
    for (final p in _manifest(w.round.manifest).keys)
      if (!files.contains(p)) p,
  ];
  if (missing.isNotEmpty) {
    return Rejected(
      'round $n is missing ${missing.length} of its files: ${missing.take(3).join(', ')}'
      '${missing.length > 3 ? ', ...' : ''}',
    );
  }
  final marks = <String, Mark>{};
  for (final (i, row) in w.marks.indexed) {
    final mark = markOfRow(row, const [], 'finish.marks[$i]');
    marks[mark.id] = mark;
  }
  final placements = Placements.fromJson(w.placements, 'finish.placements', (id) => marks[id]);
  final unplaced = [
    for (final id in marks.keys)
      if (placements.of(id) == null) id,
  ];
  if (unplaced.isNotEmpty) {
    // A mark raised while the push ran: the push carries again and finishes then.
    return Rejected('round $n does not place ${unplaced.join(', ')}; carry every mark again');
  }
  for (final c in placements.carried) {
    if (c.placement is Raised) {
      return Rejected('mark ${c.mark.id} was raised on an earlier round, not $n');
    }
  }
  return const Allowed();
}

/// 1 to 40 letters, digits, spaces, `.`, `-` or `'`: a name a person reads in a thread and
/// types in `--by`-free commands, with nothing in it a terminal or a page would act on.
final _alias = RegExp(r"^[\p{L}\p{N} .'\-]{1,40}$", unicode: true);

Verdict _member(MemberWrite w) {
  final alias = w.alias;
  if (!_alias.hasMatch(alias)) {
    return Rejected(
      'an alias is 1 to 40 letters, digits, spaces, ".", "-" or "\'": "$alias" is not',
    );
  }
  if (alias.trim() != alias) return const Rejected('an alias does not start or end with a space');
  final same = {for (final a in w.aliases) _aliasKey(a)};
  if (same.contains(_aliasKey(alias))) {
    return Rejected('a member of this galley is already "$alias"');
  }
  return const Allowed();
}

/// A visit is what [visitTo] makes of the one kept and the round opened, and that round is a
/// finished one: so the round a member is shown the changes since is one they opened, and the
/// two rounds of a visit are never written out of order.
Verdict _visit(VisitWrite w) {
  final Visit visit;
  try {
    visit = Visit(w.latest, before: w.before);
  } on ArgumentError catch (e) {
    return Rejected('visit: ${e.message}');
  }
  final kept = w.kept, n = visit.latest;
  if (!w.finished.contains(n)) return Rejected('the galley has no finished round $n');
  final next = visitTo(n, kept);
  if (next == kept) {
    return Rejected('round $n is no newer than round ${kept!.latest}, opened already');
  }
  if (next != visit) {
    return Rejected(
      'a visit to round $n after ${kept == null ? 'none' : 'round ${kept.latest}'} is '
      'before ${next.before ?? 'none'}, not ${visit.before ?? 'none'}',
    );
  }
  return const Allowed();
}

/// A place tried is one the core reads ([triedOfRow]: its `screen` and `place`, which the
/// unique index keeps it once by, are what its frame and tap say), on a frame of a finished
/// round, and within [maxTriedLength].
///
/// What was tapped is not checked against the frame's hotspots: the server has the round's
/// frame keys, not its trees, and reading a frame's tree from its files on every tap would
/// cost more than a wrong place does. A place is the reviewer's own word, as a mark's note is,
/// and bounded the same way.
Verdict _tried(TriedWrite w) {
  final writer = w.writer;
  if (writer == null) return const Rejected('only a member of the galley tries its places');
  final n = w.round.number;
  if (!w.round.finished) return Rejected('round $n is still being pushed');
  final tried = triedOfRow(w.row, round: n, by: writer.alias, context: 'tried');
  return _unless(triedRefusal(tried, _frames(w.round.frames, 'round.frames')));
}

/// A verdict is a reviewer's, on the newest finished round, with a note within
/// [maxNoteLength] ([verdictRefusal]).
///
/// A reviewer's, not the owner's: the owner pushes the rounds and answers the marks, and an
/// approval is somebody else saying the answers are good. Rejected: any member, which would let
/// the one who pushed a round approve it. On a round a newer one has replaced it is [Stale], as
/// a mark there is: the reviewer read before the push landed, and reading again mends it.
Verdict _roundVerdict(RoundVerdictWrite w) {
  final writer = w.writer;
  if (writer == null || writer.role != MemberRole.reviewer) {
    return const Rejected('only a reviewer of the galley gives a verdict on a round');
  }
  final n = w.round.number, newest = w.newestFinished;
  if (!w.round.finished) return Rejected('round $n is still being pushed');
  final verdict = verdictOfRow(
    w.row,
    round: n,
    by: writer.alias,
    // The server's `created` is the verdict's time; any time judges the same.
    at: DateTime.now().toUtc().toIso8601String(),
    context: 'verdict',
  );
  final refusal = verdictRefusal(verdict, newest: newest, feature: _featureUnknown);
  if (refusal != null && newest != null && n < newest) return Stale(refusal);
  return _unless(refusal);
}

/// What the judge knows of a verdict's round's feature: nothing. A feature is the round's
/// `feature.json`, a file the front door keeps by its hash, which the judge never reads (D33
/// rejected a feature kept in the round's row). So a verdict on the newest round of a feature
/// that is not the galley's newest is refused here, and says why (DESIGN D40). Rejected: taking
/// the client's word for the feature, which a reviewer's own client would be giving.
final _featureUnknown = Unrecorded<FeatureOfRound>(
  'the server does not read rounds\' features when it judges a verdict',
);

/// What two aliases share when a reader would take them for one: case and runs of spaces
/// are ignored, so "Sam  Lee" and "sam lee" are one person, and `Withdrawn` compares `by`.
String _aliasKey(String alias) => alias.toLowerCase().replaceAll(RegExp(' +'), ' ');

/// A round's frame keys, each read as the core reads it.
Set<FrameKey> _frames(List<Object?> frames, String context) => {
  for (final (i, k) in frames.indexed) _frameKey(_string(k, '$context[$i]'), '$context[$i]'),
};

/// A round's manifest by path, refused unless every entry is a safe relative path, a SHA-256
/// and a size within [maxFileBytes], with no path twice and at most [maxManifestFiles].
///
/// Read once for each list, and kept with it ([_manifests]): each of a round's files is
/// judged against its manifest, and the server hands the judge the same list for each
/// (galley_zonai's `GalleyFacts.round`). Read afresh, a round of 2730 files spent about 7 ms
/// a row reading its manifest again, so a push cost the square of its size. A manifest that
/// does not read is not kept, and is refused again the next time. Rejected: a manifest read
/// ahead by the server and handed in, which would be a second reading for the judge to trust.
Map<String, ({String sha256, int size})> _manifest(List<Object?> entries) =>
    _manifests[entries] ??= _readManifest(entries);

/// Each manifest list read by [_manifest], by the list itself: let go with it.
final _manifests = Expando<Map<String, ({String sha256, int size})>>('manifests');

Map<String, ({String sha256, int size})> _readManifest(List<Object?> entries) {
  if (entries.length > maxManifestFiles) {
    throw FormatException('round.manifest: ${entries.length} files, more than $maxManifestFiles');
  }
  final byPath = <String, ({String sha256, int size})>{};
  for (final (i, e) in entries.indexed) {
    final context = 'round.manifest[$i]';
    final f = JsonReader(e, context);
    final path = f.string('path'), sha256 = f.string('sha256'), size = f.integer('size');
    if (!_safePath(path)) {
      throw FormatException('$context.path: "$path" is not a relative path inside the round');
    }
    if (!Sha256.isName(sha256)) {
      throw FormatException('$context.sha256: expected 64 lower-case hex digits');
    }
    if (size < 0 || size > maxFileBytes) {
      throw FormatException('$context.size: $size bytes, outside 0 to $maxFileBytes');
    }
    if (byPath.containsKey(path)) throw FormatException('$context.path: $path is listed twice');
    byPath[path] = (sha256: sha256, size: size);
  }
  // Kept and shared by every judgment of the list's files: none may change it.
  return Map.unmodifiable(byPath);
}

/// Relative, with no empty, `.` or `..` segment and no backslash: a reader joins it to the
/// round's own location, and must never be led out of it.
bool _safePath(String path) =>
    path.isNotEmpty &&
    !path.contains(r'\') &&
    !path.split('/').any((s) => s.isEmpty || s == '.' || s == '..');

FrameKey _frameKey(String source, String context) {
  try {
    return FrameKey.parse(source);
  } on FormatException catch (e) {
    throw FormatException('$context: ${e.message}');
  }
}

String _string(Object? value, String context) =>
    value is String ? value : throw FormatException('$context: expected a string');
