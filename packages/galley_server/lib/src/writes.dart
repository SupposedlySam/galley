import 'package:galley_core/galley_core.dart';

import 'membership.dart';

/// What the judge answers of a [Write]: [Allowed], [Rejected] or [Stale] (DESIGN D19).
sealed class Verdict {
  const Verdict();
}

/// The write may land.
final class Allowed extends Verdict {
  /// The one answer that lets a write land.
  const Allowed();

  @override
  String toString() => 'Allowed()';
}

/// The write may not land, and reading again would not change that. A hook answers it as a
/// 400.
final class Rejected extends Verdict {
  /// A rejection, saying [why] in words the writer is shown.
  const Rejected(this.why);

  /// Why, for the writer.
  final String why;

  @override
  String toString() => 'Rejected($why)';
}

/// The write was judged against what the writer read, and that has since changed: an event
/// numbered after a history another event has grown, a mark on a round a newer one has
/// replaced. Reading again and writing again may land it, which no [Rejected] write can; so a
/// hook answers it as a 409, the conflict a client reads again on. Rejected: one refusal whose
/// words the writer reads to tell the two apart; the words are the judge's to change.
final class Stale extends Verdict {
  /// A stale write, saying [why] in words the writer is shown.
  const Stale(this.why);

  /// Why, for the writer.
  final String why;

  @override
  String toString() => 'Stale($why)';
}

/// A write to a Galley server, with what the server knows that the judge needs (DESIGN D19).
///
/// Two kinds of field, typed differently on purpose. What the server gathered (a round's
/// number, whether it is finished, the newest round, the writer's membership, the paths
/// uploaded) is typed: the hook that gathered it holds it typed, and a wrong one is the
/// server's fault, which no answer to the writer could mend. What a client wrote (a frame
/// key, an anchor, a pin, a manifest entry, placements, a stored mark) is passed as the
/// column holds it, for the judge to read: a malformed one is the writer's, and is rejected
/// with its field named.
sealed class Write {
  const Write();
}

/// A round as the server stores it, for the writes judged against one: a mark raised on it, a
/// file uploaded to it, its finish.
final class ServerRound {
  /// Round [number] with its [frames] (frame keys, as written) and [manifest] (entries of
  /// path, sha256 and size, as written), [finished] or not.
  const ServerRound({
    required this.number,
    required this.finished,
    this.frames = const [],
    this.manifest = const [],
  });

  /// A `rounds` row in the neutral form `ZonaiRows` reads it to, [finished] or not.
  ///
  /// Throws a [FormatException] when the row is not one: the server's fault, raised in the
  /// hook rather than judged, since the writer cannot mend it.
  factory ServerRound.ofRow(JsonMap row, {required bool finished}) {
    final r = JsonReader(row, 'rounds ${row['id']}');
    return ServerRound(
      number: r.integer('number'),
      finished: finished,
      frames: r.list('frames'),
      manifest: r.list('manifest'),
    );
  }

  /// The round's number in its galley.
  final int number;

  /// Whether its finish has landed.
  final bool finished;

  /// Its frame keys, each a string a client wrote.
  final List<Object?> frames;

  /// Its manifest, each entry an object a client wrote.
  final List<Object?> manifest;
}

/// A new mark: its columns, the round it is raised on, and the galley's [newestFinished]
/// round's number, or null before one is finished.
final class MarkWrite extends Write {
  /// The mark on [frame] at [anchor] and [pin], saying [note], raised on [round].
  const MarkWrite({
    required this.frame,
    required this.anchor,
    required this.pin,
    required this.note,
    required this.round,
    required this.newestFinished,
  });

  /// The frame key, as written.
  final String frame;

  /// The anchor, as written: what `Anchor.toJson` writes.
  final Object? anchor;

  /// The pin, as written: what `PinOffset.toJson` writes.
  final Object? pin;

  /// What is wrong.
  final String note;

  /// The round it is raised on.
  final ServerRound round;

  /// The newest finished round's number, or null.
  final int? newestFinished;
}

/// A new event of a mark: the mark, its stored history, the event's columns, and who writes
/// it.
final class EventWrite extends Write {
  /// Event [seq] of [mark], a [kind] with its [answer], [commit], [note] and [place] columns
  /// ("" where the kind has none, as `eventRow` writes them), by [writer], with the galley's
  /// [newestFinished] round, which a repin must be in.
  const EventWrite({
    required this.mark,
    required this.history,
    required this.seq,
    required this.kind,
    required this.answer,
    required this.commit,
    required this.note,
    required this.place,
    required this.writer,
    required this.newestFinished,
  });

  /// The mark's row, signed (`signedRows`), as `markOfRow` reads it.
  final Object? mark;

  /// The mark's events, signed, in `seq` order.
  final List<Object?> history;

  /// The event's place in the history: the next one, or the write is [Stale].
  final int seq;

  /// The event's name: `answered`, `verified`, `reopened`, `withdrawn` or `repinned`.
  final String kind;

  /// An answer's kind, or "".
  final String answer;

  /// An answer's commit, or "".
  final String commit;

  /// The event's note, or "".
  final String note;

  /// A repin's place, the JSON `eventRow` writes, or "".
  final String place;

  /// The galley's newest finished round, or null before the first. Gathered for every event,
  /// though only a repin is judged against it: which kind needs it is the judge's to say, not
  /// the hook's (DESIGN D24).
  final ServerRound? newestFinished;

  /// The writer's membership of the mark's galley, or null when they have none. The rules let
  /// only a member write; null is judged, not assumed away.
  final Member? writer;
}

/// A new round: its number, frames and manifest, and the galley's [newest] round's number,
/// finished or not, or null before the first.
final class RoundWrite extends Write {
  /// Round [number] with [frames] and [manifest], as written.
  const RoundWrite({
    required this.number,
    required this.frames,
    required this.manifest,
    required this.newest,
  });

  /// The number the writer gave it.
  final int number;

  /// Its frame keys, as written.
  final List<Object?> frames;

  /// Its manifest entries, as written.
  final List<Object?> manifest;

  /// The highest round number the galley has, or null.
  final int? newest;
}

/// A new file of a round: its path, hash and size, and whether the round already has it.
final class FileWrite extends Write {
  /// The file at [path], [size] bytes hashing to [sha256], uploaded to [round], which has a
  /// row for [path] already when [filed].
  const FileWrite({
    required this.round,
    required this.path,
    required this.sha256,
    required this.size,
    required this.filed,
  });

  /// The round it is uploaded to.
  final ServerRound round;

  /// Its path in the round.
  final String path;

  /// The SHA-256 it is stored by.
  final String sha256;

  /// Its size in bytes.
  final int size;

  /// Whether the round has a row for [path] already.
  ///
  /// One fact, not the round's every path: the server gathers it for each row it writes, and a
  /// list of every path made a round's rows cost the square of its size. Observed on the
  /// adopting app's server (2026-12-02): a round of 2730 files wrote 100 rows a request, and
  /// each request read every row before it once per row it wrote, so the later requests
  /// outlasted the front door's 30 seconds. Measured served on a laptop: 1.4 s for the first
  /// hundred, 4.6 s at 2500, rising with every hundred.
  final bool filed;
}

/// A round's finish: the files uploaded, its placements, and every mark raised on an earlier
/// round.
final class FinishWrite extends Write {
  /// The finish of [round], with [files] uploaded, placing [marks] as [placements] says.
  const FinishWrite({
    required this.round,
    required this.files,
    required this.placements,
    required this.marks,
  });

  /// The round being finished.
  final ServerRound round;

  /// The paths it has files for.
  final List<String> files;

  /// Its placements, as written: what `Placements.toJson` writes.
  final Object? placements;

  /// The rows of every mark raised on an earlier round, signed, as `markOfRow` reads them.
  final List<Object?> marks;
}

/// A new membership: the alias the invitee chose, and the galley's others.
final class MemberWrite extends Write {
  /// [alias], beside the galley's [aliases].
  const MemberWrite({required this.alias, required this.aliases});

  /// The alias chosen.
  final String alias;

  /// Every other member's, revoked members' included.
  final List<String> aliases;
}

/// A member's new visit: the rounds written, the visit kept before it, and the numbers of the
/// galley's finished rounds.
final class VisitWrite extends Write {
  /// A visit to round [latest] after [before], over [kept], in a galley with [finished].
  const VisitWrite({
    required this.latest,
    required this.before,
    required this.kept,
    required this.finished,
  });

  /// The round opened.
  final int latest;

  /// The round opened before it, or null.
  final int? before;

  /// The member's visit before this one, or null for their first. It was judged when it was
  /// written, so it is typed.
  final Visit? kept;

  /// The numbers of the galley's finished rounds.
  final List<int> finished;
}

/// A new place tried (DESIGN D22): its row as written, the round it names, and who writes it.
final class TriedWrite extends Write {
  /// The row [row] ([triedRow]'s columns, as written), in [round], by [writer].
  const TriedWrite({required this.row, required this.round, required this.writer});

  /// The columns as the client wrote them: `frame`, `screen`, `place` and `tapped`.
  final JsonMap row;

  /// The round it was tried in.
  final ServerRound round;

  /// The writer's membership of the round's galley, or null when they have none.
  final Member? writer;
}

/// A new verdict on a round (DESIGN D34): its row as written, the round it names, the galley's
/// newest finished round, and who writes it.
final class RoundVerdictWrite extends Write {
  /// The row [row] ([verdictRow]'s columns, as written), on [round], by [writer], in a galley
  /// whose newest finished round is [newestFinished].
  const RoundVerdictWrite({
    required this.row,
    required this.round,
    required this.newestFinished,
    required this.writer,
  });

  /// The columns as the client wrote them: `verdict` and `note`.
  final JsonMap row;

  /// The round it is on.
  final ServerRound round;

  /// The newest finished round's number, or null.
  final int? newestFinished;

  /// The writer's membership of the round's galley, or null when they have none.
  final Member? writer;
}
