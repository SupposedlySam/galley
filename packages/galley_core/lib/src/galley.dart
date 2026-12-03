import 'anchor.dart';
import 'frame_key.dart';
import 'frame_tree.dart';
import 'hotspot.dart';
import 'json.dart';
import 'mark.dart';
import 'pin.dart';
import 'refused.dart';
import 'write_rules.dart';
import 'round.dart';
import 'stored_round.dart';
import 'tried.dart';
import 'verdict.dart';
import 'visit.dart';

/// A galley, wherever it is kept: its finished rounds, every mark where it was last placed, and
/// the two writes a person makes, raising a mark and recording an event on one.
///
/// The commands, `galley serve` and the canvas each speak to a galley only through this: on
/// this machine (D12), through `galley serve` (D13), or on a server (D15). Rejected: a shape
/// per backend, which 0.3.8 had in three (the CLI's `LocalGalley`, the JSON `galley serve`
/// answers, the canvas's `GalleyApi`), and which a server would have made four. Each command
/// would then have had a path per galley, and the paths would have drifted.
///
/// Every refusal is a [Refused].
abstract interface class Galley {
  /// The finished rounds, oldest first.
  Future<List<int>> rounds();

  /// Finished round [n]: its index, every record and every tree.
  Future<StoredRound> round(int n);

  /// Where the file at [path] of round [n], such as a frame's PNG, is read from: a file on
  /// this machine, or a URL and the headers its fetch carries.
  FileAt file(int n, String path);

  /// Every mark, where it was last placed, whatever its status; and every mark that does not
  /// read, with why.
  Future<GalleyMarks> marks();

  /// Raises a mark on the widget [target] names in [frame] of the latest round, saying [note],
  /// by [by], and places it there as Raised. Returns the mark, the widget it was pinned to, and
  /// the round.
  Future<({Mark mark, WidgetNode node, int round})> raise({
    required FrameKey frame,
    required PinTarget target,
    required String note,
    required String by,
  });

  /// Records the event [event] builds on the mark [id], and returns the mark as it is now.
  ///
  /// The galley gives the time: a history ordered by clocks the reviewers set is not an order
  /// (D13). A galley behind a server builds the event with its own clock to send it, and the
  /// mark it returns has the server's time.
  ///
  /// A [Repinned] is judged against this galley's own rounds ([repinRefusal]): only in the
  /// newest finished round, on a frame it has (D24). [repinTarget] builds one.
  Future<Mark> record(String id, MarkEvent Function(DateTime at) event);

  /// Records that [by] opened round [n], and returns the round they had opened before it, to
  /// be shown what changed since (D17): null on their first visit. See [Visit] and [visitTo].
  ///
  /// Opening the same round again returns the same round as the first time, so a reload shows
  /// the same changes. On a server, [by] is the member signed in, and the visit is theirs
  /// whatever [by] says: the server keeps it by their account, as it keeps their marks.
  Future<int?> opened(int n, {required String by});

  /// Keeps [tried], a place a reviewer tapped in the preview that Galley had nowhere to go
  /// from (D22), unless the galley has it already ([withTried]): tapped fifty times, a place
  /// is kept once.
  ///
  /// Refused for a round that has not finished, or a frame it does not have. On a server,
  /// [Tried.by] is the member signed in, as for [opened].
  Future<void> tried(Tried tried);

  /// Every place tried in the preview, by every reviewer, in the order first tried.
  Future<List<Tried>> tries();

  /// Records that [by] gave [kind] on round [round], saying [note], and returns the verdict as
  /// kept, with the galley's time (D34). A reviewer may give another later; nothing is replaced.
  ///
  /// Refused as [verdictRefusal] says: only on the newest finished round, with a note within
  /// [maxNoteLength]. On a server, [by] must be the member's alias, as for [raise].
  Future<RoundVerdict> giveVerdict({
    required int round,
    required VerdictKind kind,
    required String by,
    String? note,
  });

  /// Every verdict given, by every reviewer, oldest first. [Approvals.of] reads what they add
  /// up to.
  Future<List<RoundVerdict>> verdicts();
}

/// Where a file is read from ([url]), and the [headers] a fetch of it carries.
///
/// A galley on a server reads the user's token from `Authorization`, so a token is never put
/// in a URL, where it would be kept in a browser's history and a server's logs (DESIGN D19).
final class FileAt {
  /// [url], fetched with [headers].
  const FileAt(this.url, [this.headers = const {}]);

  /// Where: a `file:` URI on this machine, or an `http(s):` URL.
  final Uri url;

  /// What a fetch of [url] sends with it.
  final Map<String, String> headers;

  @override
  String toString() => '$url';
}

/// Every mark of a galley as read: those that read, where each was last placed, and those that
/// do not, with why.
///
/// On a server, one mark that does not read must not hide every other member's marks (D15):
/// it is listed as [DamagedMark], and the rest are read. On this machine a galley that does not
/// hold together is refused whole (D12), so [damaged] is empty there. Rejected: dropping a mark
/// that does not read, which shows a galley with one mark fewer as if it were whole; and
/// refusing the whole read, as 0.3.9 did, which leaves three reviewers with nothing to review
/// because of one row.
final class GalleyMarks {
  /// [placed], and [damaged].
  GalleyMarks(List<PlacedMark> placed, {List<DamagedMark> damaged = const []})
    : placed = List.unmodifiable(placed),
      damaged = List.unmodifiable(damaged);

  /// Reads the JSON [WorkItems.toJson] writes, of every mark: what `galley serve` sends.
  factory GalleyMarks.fromJson(Object? json, String context) {
    final r = JsonReader(json, context);
    return GalleyMarks(
      r.readList('items', PlacedMark.fromJson),
      damaged: r.readList('damaged', DamagedMark.fromJson),
    );
  }

  /// The marks that read.
  final List<PlacedMark> placed;

  /// The marks that do not.
  final List<DamagedMark> damaged;

  /// [placed], refused while any mark is [damaged]: for a writer that must carry every mark,
  /// such as a push, which a server refuses to finish unless every earlier mark is placed.
  List<PlacedMark> get whole => switch (damaged) {
    [] => placed,
    [final d, ...] => throw Refused.damaged(
      'mark ${d.id} does not read (${d.why})'
      '${damaged.length > 1 ? ', nor ${damaged.length - 1} more' : ''}; every mark must be '
      'carried, so this is refused until it is mended',
    ),
  };
}

/// A mark that does not read, by its [id], and [why].
final class DamagedMark {
  /// Mark [id], which does not read because of [why].
  const DamagedMark(this.id, this.why);

  /// Reads the JSON [toJson] writes.
  factory DamagedMark.fromJson(Object? json, String context) {
    final r = JsonReader(json, context);
    return DamagedMark(r.string('id'), r.string('why'));
  }

  /// The mark's id.
  final String id;

  /// Why it does not read.
  final String why;

  /// `{"id", "why"}`.
  JsonMap toJson() => {'id': id, 'why': why};
}

/// A mark where it was last placed: in [round], or in none when no round has placed it yet;
/// and the round it was raised on, [raisedIn].
final class PlacedMark {
  /// [carried] in [round], raised on round [raisedIn].
  const PlacedMark(this.round, this.carried, {required this.raisedIn});

  /// Reads one of [workItems]: the form `galley pull --json` prints and `galley serve` sends.
  factory PlacedMark.fromJson(Object? json, String context) {
    final r = JsonReader(json, context);
    // Absent from work items printed before 0.5.12, when a mark was on the frame it was raised
    // on.
    final FrameKey? frame;
    try {
      frame = switch (r.optionalString('frame')) {
        final f? => FrameKey.parse(f),
        null => null,
      };
    } on FormatException catch (e) {
      throw FormatException('$context.frame: ${e.message}');
    }
    return PlacedMark(
      r.optionalInteger('round'),
      Carried(
        r.read('mark', Mark.fromJson),
        r.read('where', Placement.fromJson),
        r.read('anchor', Anchor.fromJson),
        frame: frame,
        tap: r.readOptional('tap', Hotspot.fromJson),
      ),
      raisedIn: r.optionalInteger('raised_in'),
    );
  }

  /// The round it was last placed in, or null.
  final int? round;

  /// The round it was raised on, or null when no galley records which: a mark file written by
  /// hand, or work items printed before 0.3.10.
  ///
  /// A reviewer checks an answer against the frame they marked, so the canvas shows the mark's
  /// widget in this round beside the latest. Required, with null as "not known", so that no
  /// backend can leave it out by forgetting it. Rejected: reading it from the mark's time
  /// against each round's, since the packer's clock and the server's need not agree; and a
  /// field on [Mark], whose JSON every existing galley already wrote without it.
  final int? raisedIn;

  /// The mark, its placement there, and its anchor.
  final Carried carried;

  /// The mark.
  Mark get mark => carried.mark;
}

/// [last], a mark where a round last placed it, or where it was pinned again since: in the
/// round of its newest [Repinned], unless a newer round has placed it (DESIGN D24).
///
/// A mark is pinned again only in the newest finished round ([repinRefusal]), so a round as
/// new as the pin placed it before the pin, and a newer one carried it from the pin. Rejected:
/// comparing times, the packer's clock against the server's, which need not agree (as for
/// [PlacedMark.raisedIn]). Every galley's list of marks is made through this, so the canvas,
/// `pull --json` and the next round's carry all start from the same place.
PlacedMark placedNow(PlacedMark last) {
  final repin = last.mark.lastRepin;
  if (repin == null) return last;
  if (last.round case final n? when n > repin.round) return last;
  return PlacedMark(
    repin.round,
    Carried(last.mark, const PinnedAgain(), repin.anchor, frame: repin.frame),
    raisedIn: last.raisedIn,
  );
}

/// What `pull --json` prints and `galley serve` sends: the latest round, the marks as work
/// items, and the marks that do not read.
final class WorkItems {
  /// The work of a galley whose newest finished round is [latestRound]; of [feature] alone
  /// when one is named, with the marks [featureUnknown] that could not be told to be of it.
  const WorkItems(
    this.latestRound,
    this.items,
    this.damaged, {
    this.feature,
    this.featureUnknown = const [],
  });

  /// The newest finished round, or null before the first.
  final int? latestRound;

  /// The marks as work items; [PlacedMark.fromJson] reads one back.
  final List<JsonMap> items;

  /// The marks that do not read. Listed apart, and always, so an agent working through
  /// [items] is told a mark is missing from them rather than shown fewer.
  final List<DamagedMark> damaged;

  /// The feature [items] were asked for (DESIGN D33), or null when they were not filtered.
  final String? feature;

  /// The marks a [feature] would have filtered that are left out because the round they were
  /// raised on is not known: listed, as [damaged] is, so that none is dropped unseen. Empty
  /// when [feature] is null.
  final List<LeftOut> featureUnknown;

  /// `{"latest_round", "items", "damaged"}`, and `feature` and `feature_unknown` when filtered
  /// by one; with every mark, what [GalleyMarks.fromJson] reads.
  JsonMap toJson() => {
    'latest_round': latestRound,
    'items': items,
    'damaged': [for (final d in damaged) d.toJson()],
    if (feature case final f?) ...{
      'feature': f,
      'feature_unknown': [for (final u in featureUnknown) u.toJson()],
    },
  };
}

/// A mark left out of a list it may belong in, by its [id], and [why].
final class LeftOut {
  /// Mark [id], left out because of [why].
  const LeftOut(this.id, this.why);

  /// The mark's id.
  final String id;

  /// Why it is left out.
  final String why;

  /// `{"id", "why"}`.
  JsonMap toJson() => {'id': id, 'why': why};
}

/// Every mark of [galley] waiting on an answer (every mark, with [all]), where it was last
/// placed, as work items; and every mark that does not read, whatever its status, since its
/// status is not known.
///
/// `image` names the frame's PNG in the round the mark was last placed in, or is null when no
/// round placed it or the frame has no image. [imageAt] names it from the round and the
/// image's path in it. By default it is [Galley.file]'s URL: a path for a file on this
/// machine, which an agent can open, and the URL otherwise. A server's URL is fetched only
/// with the headers [FileAt] carries, so a caller reading a server names the image its own
/// way, as one it can open.
///
/// With a [feature], only the marks raised on a round pushed for it (DESIGN D33): a mark
/// belongs to the feature whose round a reviewer was looking at when they raised it, wherever
/// it has been carried since. A mark whose round of raising is not recorded is listed in
/// [WorkItems.featureUnknown]. Rejected: the feature of the round it was last placed in, which
/// moves every open mark to whichever feature was pushed last.
Future<WorkItems> workItems(
  Galley galley, {
  bool all = false,
  String? feature,
  String Function(int round, String image)? imageAt,
}) async {
  final name = imageAt ?? (n, image) => _named(galley.file(n, image));
  final rounds = <int, Future<StoredRound>>{};
  // One after the other: a record's `.wait` throws a ParallelWaitError, which would hide the
  // Refused that says what was refused.
  final latest = (await galley.rounds()).lastOrNull;
  final marks = await galley.marks();
  final items = <JsonMap>[], unknown = <LeftOut>[];
  for (final p in marks.placed) {
    if (!all && !p.mark.status.awaitsAnswer) continue;
    if (feature != null) {
      final raised = p.raisedIn;
      if (raised == null) {
        unknown.add(LeftOut(p.mark.id, 'the round it was raised on is not recorded'));
        continue;
      }
      final stored = await (rounds[raised] ??= galley.round(raised));
      if (stored.feature?.name != feature) continue;
    }
    items.add(await _item(galley, p, rounds, name));
  }
  return WorkItems(latest, items, marks.damaged, feature: feature, featureUnknown: unknown);
}

String _named(FileAt file) => file.url.isScheme('file') ? file.url.toFilePath() : '${file.url}';

Future<JsonMap> _item(
  Galley galley,
  PlacedMark p,
  Map<int, Future<StoredRound>> rounds,
  String Function(int, String) name,
) async {
  final n = p.round;
  final stored = n == null ? null : await (rounds[n] ??= galley.round(n));
  final image = stored?.round.frame(p.carried.frame)?.record.image;
  return {
    'id': p.mark.id,
    'status': p.mark.status.name,
    'round': n,
    'raised_in': p.raisedIn,
    'frame': '${p.carried.frame}',
    'placement': p.carried.placement.name,
    'where': p.carried.placement.toJson(),
    'anchor': p.carried.anchor.toJson(),
    'tap': ?p.carried.tap?.toJson(),
    'image': image == null ? null : name(n!, image),
    'mark': p.mark.toJson(),
  };
}

/// The tap each of [marks] shows the screen after, read from the round it was last placed in,
/// for [Round.carryAll]'s `tapOf` (DESIGN D23).
///
/// For a placement that does not record its tap: a mark raised on a server is placed from the
/// mark alone, and the mark does not name the tap, so its first carry asks the round it was
/// raised on. Only the rounds of such marks on a screen after a tap are read, each once.
/// Rejected: a tap on the mark, which a server keeps in columns, and which would have needed
/// a column added to every galley's table for a value its round already holds.
Future<Hotspot? Function(Carried c)> tapsOf(
  List<PlacedMark> marks,
  Future<StoredRound> Function(int n) roundOf,
) async {
  final rounds = <int, Future<StoredRound>>{};
  final taps = <String, Hotspot>{};
  for (final p in marks) {
    final n = p.round;
    if (n == null || p.carried.tap != null) continue;
    if (p.carried.frame[FrameKey.afterAxis] == null) continue;
    final stored = await (rounds[n] ??= roundOf(n));
    if (stored.round.frame(p.carried.frame)?.record.after case final tap?) taps[p.mark.id] = tap;
  }
  return (Carried c) => taps[c.mark.id];
}

/// The widget [target] names in [frame] of [round] (round number [n]), and where on it a new
/// mark saying [note] by [by] is pinned; refused, with the reason, when the mark cannot be.
///
/// Every [Galley.raise] asks this before it writes anything, so a mark raised on this machine
/// and one raised on a server are refused for the same reasons in the same words. Rejected:
/// leaving the server to judge the pin alone, which it can only do by reading the round's
/// trees in a hook, on every mark.
({WidgetNode node, PinOffset pin}) raiseTarget(
  Round round,
  int n, {
  required FrameKey frame,
  required PinTarget target,
  required String note,
  required String by,
}) {
  final resolved = _pinIn(round, n, frame: frame, target: target);
  if (markNoteRefusal(note) case final why?) throw Refused.invalid(why);
  if (by.trim().isEmpty) throw const Refused.invalid('a mark says who raised it');
  return resolved;
}

/// The widget [target] names in [frame] of [round] (round number [n], the newest finished),
/// and the event that pins mark [id]'s pin there, by [by] (DESIGN D24); refused, with the
/// reason, as [raiseTarget] refuses a new mark's pin, in the same words.
///
/// What a canvas records with [Galley.record]: it holds the round it shows, so the galley is
/// not asked to read it again. Rejected: a `repin` of its own on [Galley], a route on `galley
/// serve` and a client per backend for what is one more event. Each galley's `record` judges
/// the event with [repinRefusal], as a server's judge does.
({WidgetNode node, Repinned Function(DateTime at) event}) repinTarget(
  Round round,
  int n, {
  required FrameKey frame,
  required PinTarget target,
  required String by,
}) {
  final (:node, :pin) = _pinIn(round, n, frame: frame, target: target);
  if (by.trim().isEmpty) throw const Refused.invalid('a pin says who moved it');
  return (
    node: node,
    event: (at) =>
        Repinned(round: n, frame: frame, anchor: Anchor.of(node), pin: pin, by: by, at: at),
  );
}

({WidgetNode node, PinOffset pin}) _pinIn(
  Round round,
  int n, {
  required FrameKey frame,
  required PinTarget target,
}) {
  final found = round.frame(frame);
  if (found == null) throw Refused.invalid('round $n has no frame $frame');
  final tree = found.tree;
  if (tree == null) {
    throw Refused.conflict('frame $frame in round $n has no tree to pin a widget of');
  }
  try {
    return target.resolve(tree);
  } on PinMissed catch (e) {
    throw Refused.invalid('${e.message} in frame $frame');
  }
}
