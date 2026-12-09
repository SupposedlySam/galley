import 'dart:async';

import 'anchor.dart';
import 'feature.dart';
import 'feature_base.dart';
import 'frame_key.dart';
import 'frame_tree.dart';
import 'hotspot.dart';
import 'json.dart';
import 'mark.dart';
import 'pin.dart';
import 'provenance.dart';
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

  /// The feature finished round [n] was pushed for (DESIGN D33), or null when it named none,
  /// read from its `feature.json` alone ([StoredRound.readFeature]).
  ///
  /// What a question about rounds' features asks of each round, which [round] answers only by
  /// reading every record and tree: measured on the first adopting app, a mistyped
  /// `pull --feature` read every round whole and took over two minutes to refuse. Rejected:
  /// keeping each round's feature in its row or listing, which every backend would have to
  /// write and migrate, for a file each already serves.
  Future<RoundFeature?> feature(int n);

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
  /// [maxNoteLength]. Refused, too, when [by] is not one of the galley's [reviewers]
  /// ([verdictByRefusal], D50). On a server, [by] must be the member's alias, as for [raise].
  ///
  /// [via] names the agent that gave it for [by], when one did ([RoundVerdict.via]).
  Future<RoundVerdict> giveVerdict({
    required int round,
    required VerdictKind kind,
    required String by,
    String? note,
    String? via,
  });

  /// Every verdict given, by every reviewer, oldest first. [Approvals.of] reads what they add
  /// up to.
  Future<List<RoundVerdict>> verdicts();

  /// Who may give a verdict now, by alias, sorted, when the galley knows (DESIGN D36): on a
  /// server, its reviewers who were not revoked; on this machine, the names its owner gave
  /// (D50). A galley on this machine whose owner has named none says so, as unknown: an empty
  /// list would read as "nobody is waited on".
  Future<Recorded<List<String>>> reviewers();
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
    this.featureAbsent,
    this.featureNewest,
    this.ofOtherFeatures = 0,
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

  /// What the rounds say when no round read was pushed for [feature]: null when one was, and
  /// when [feature] is null. A name no round carries is most often mistyped, and filtering by
  /// it finds nothing, which would read as a feature with nothing waiting.
  final FeatureAbsent? featureAbsent;

  /// The newest round pushed for [feature], and what it touched (DESIGN D37): null when no
  /// round read was ([featureAbsent]), and when [feature] is null.
  final FeatureNewest? featureNewest;

  /// How many marks the [feature] filter left out as raised on a round of another feature, or
  /// of none: counted, so the items can be checked against the whole. Zero when [feature] is
  /// null.
  final int ofOtherFeatures;

  /// `{"latest_round", "items", "damaged"}`, and `feature` and `feature_unknown` when filtered
  /// by one, with `feature_newest` when a round read carries it and `feature_absent` when none
  /// does; with every mark, what
  /// [GalleyMarks.fromJson] reads.
  JsonMap toJson() => {
    'latest_round': latestRound,
    'items': items,
    'damaged': [for (final d in damaged) d.toJson()],
    if (feature case final f?) ...{
      'feature': f,
      'feature_unknown': [for (final u in featureUnknown) u.toJson()],
      'of_other_features': ofOtherFeatures,
      if (featureNewest case final n?) 'feature_newest': n.toJson(),
      if (featureAbsent case final a?) 'feature_absent': a.toJson(),
    },
  };
}

/// The newest [round] pushed for a feature, and what it [touched] (DESIGN D37).
///
/// Given with `pull --feature`, so an agent answering a feature's marks is told which frames
/// its newest round changed, as `galley status` tells it of the galley's newest round alone,
/// which need not be the feature's.
final class FeatureNewest {
  /// Round [round], which touched [touched].
  const FeatureNewest(this.round, this.touched);

  /// The round's number.
  final int round;

  /// What it touched, or why that is not known: a round it is compared with does not read, or
  /// a newer round does not, which may be the feature's newest instead.
  final Recorded<FeatureTouched> touched;

  /// `{"round", "touched": {"value": ...} | {"unknown": why}}`.
  JsonMap toJson() => {
    'round': round,
    'touched': switch (touched) {
      Known(:final value) => {'value': value.toJson()},
      final Unrecorded<FeatureTouched> unknown => unknown.toJson(),
    },
  };
}

/// No round read was pushed for the feature asked for: how many finished [rounds] there are,
/// the features they were [pushedFor], and the rounds that did not read, which may be.
final class FeatureAbsent {
  /// Of [rounds] finished rounds, those read were pushed for [pushedFor]; [unread] did not
  /// read.
  FeatureAbsent(this.rounds, Iterable<String> pushedFor, Iterable<UnreadRound> unread)
    : pushedFor = List.unmodifiable(pushedFor.toSet().toList()..sort()),
      unread = List.unmodifiable(unread);

  /// How many finished rounds there are, read or not.
  final int rounds;

  /// Every feature a round read was pushed for, once each, in order.
  final List<String> pushedFor;

  /// The rounds that did not read, newest first. Any of them may have been pushed for it, so
  /// with one here the feature is not known to be absent, only not found.
  final List<UnreadRound> unread;

  /// Why a filter by [feature] is refused: the features the rounds were pushed for, which is
  /// where a mistyped name is corrected, and the rounds that did not read.
  String said(String feature) {
    if (rounds == 0) return 'no round was pushed for feature "$feature": there are no rounds yet';
    final read = unread.isEmpty ? 'round' : 'round read';
    final were = switch ((pushedFor, unread)) {
      ([], []) => 'no round names a feature',
      ([], _) => 'none read names a feature',
      (_, []) => 'the rounds were pushed for ${pushedFor.join(', ')}',
      _ => 'those read were pushed for ${pushedFor.join(', ')}',
    };
    final may = unread.isEmpty
        ? ''
        : '. ${unread.length} of the $rounds rounds did not read, and may have been: '
              '${[for (final u in unread) 'round ${u.round}, ${u.why}'].join('; ')}';
    return 'no $read was pushed for feature "$feature"; $were$may';
  }

  /// `{"rounds", "pushed_for", "unread"}`.
  JsonMap toJson() => {
    'rounds': rounds,
    'pushed_for': pushedFor,
    'unread': [for (final u in unread) u.toJson()],
  };
}

/// Finished [round], which did not read because of [why].
final class UnreadRound {
  /// Round [round], unread because of [why].
  const UnreadRound(this.round, this.why);

  /// The round's number.
  final int round;

  /// Why it did not read.
  final String why;

  /// `{"round", "why"}`.
  JsonMap toJson() => {'round': round, 'why': why};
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

/// Names round [round]'s file at [path] for whoever reads the listing: for an agent, a path on
/// this machine, which for a galley on a server means fetching the file first; for the canvas,
/// a URL it can fetch.
typedef ImageNamer = FutureOr<String> Function(int round, String path);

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
///
/// A round's feature is read with [Galley.feature], its `feature.json` alone. The rounds are
/// asked for it newest first, and only until one carries [feature]: that one is
/// [WorkItems.featureNewest], read whole with the round it is compared with, to say what it
/// touched. When none read carries it, [WorkItems.featureAbsent] says which features they
/// were pushed for. A round is otherwise read whole only for a mark listed from it. Rejected:
/// the feature's newest round among the rounds its marks were raised on, which reads no more
/// but misses a round pushed since, the one an agent answering the marks has just pushed; and
/// asking every round up front, which costs every pull a read per round.
Future<WorkItems> workItems(
  Galley galley, {
  bool all = false,
  String? feature,
  ImageNamer? imageAt,
}) async {
  final ImageNamer name = imageAt ?? (n, image) => _named(galley.file(n, image));
  final rounds = <int, Future<StoredRound>>{};
  final features = <int, Future<RoundFeature?>>{};
  // One after the other: a record's `.wait` throws a ParallelWaitError, which would hide the
  // Refused that says what was refused.
  final numbers = await galley.rounds();
  final marks = await galley.marks();
  final items = <JsonMap>[], unknown = <LeftOut>[];
  var other = 0;
  for (final p in marks.placed) {
    if (!all && !p.mark.status.awaitsAnswer) continue;
    if (feature != null) {
      final raised = p.raisedIn;
      if (raised == null) {
        unknown.add(LeftOut(p.mark.id, 'the round it was raised on is not recorded'));
        continue;
      }
      final of = await (features[raised] ??= galley.feature(raised));
      if (of?.name != feature) {
        other++;
        continue;
      }
    }
    items.add(await _item(galley, p, rounds, name));
  }
  final found = feature == null ? null : await _newestOf(galley, numbers, features, feature);
  return WorkItems(
    numbers.lastOrNull,
    items,
    marks.damaged,
    feature: feature,
    featureUnknown: unknown,
    ofOtherFeatures: other,
    featureNewest: switch (found) {
      (newest: final n?, :final unread, pushedFor: _) => FeatureNewest(
        n,
        await _touchedNewest(galley, numbers, n, unread, rounds),
      ),
      _ => null,
    },
    featureAbsent: switch (found) {
      (newest: null, :final pushedFor, :final unread) => FeatureAbsent(
        numbers.length,
        pushedFor,
        unread,
      ),
      _ => null,
    },
  );
}

/// The newest of [numbers] pushed for [feature], with the newer rounds that did not read; or,
/// when none read was, null, with the features those read were [pushedFor]. A feature already
/// [read] is not read again.
Future<({int? newest, List<String> pushedFor, List<UnreadRound> unread})> _newestOf(
  Galley galley,
  List<int> numbers,
  Map<int, Future<RoundFeature?>> read,
  String feature,
) async {
  final pushedFor = <String>[], unread = <UnreadRound>[];
  for (final n in numbers.reversed) {
    final RoundFeature? of;
    try {
      of = await (read[n] ??= galley.feature(n));
    } on Object catch (e) {
      final why = _unread(e);
      if (why == null) rethrow;
      unread.add(UnreadRound(n, why));
      continue;
    }
    final name = of?.name;
    if (name == feature) return (newest: n, pushedFor: pushedFor, unread: unread);
    if (name != null) pushedFor.add(name);
  }
  return (newest: null, pushedFor: pushedFor, unread: unread);
}

/// What round [n], the newest of [numbers] read that was pushed for its feature, touched; not
/// known when a round [newer] than it did not read, which may be the feature's newest instead
/// (an unknown is never nothing). [rounds] holds the rounds already read whole.
Future<Recorded<FeatureTouched>> _touchedNewest(
  Galley galley,
  List<int> numbers,
  int n,
  List<UnreadRound> newer,
  Map<int, Future<StoredRound>> rounds,
) async {
  if (newer.isNotEmpty) {
    final which = [for (final u in newer) 'round ${u.round}, ${u.why}'].join('; ');
    final are = newer.length == 1 ? 'a newer round does' : '${newer.length} newer rounds do';
    return Unrecorded('$are not read, and may be its newest: $which');
  }
  final StoredRound stored;
  try {
    stored = await (rounds[n] ??= galley.round(n));
  } on Object catch (e) {
    final why = _unread(e);
    if (why == null) rethrow;
    return Unrecorded('round $n does not read: $why');
  }
  final approvals = Approvals.of(await galley.verdicts());
  // Null only when the round read whole names no feature, though its feature.json named one.
  return await touchedIn(
        galley,
        numbers,
        approvals,
        n,
        stored,
        read: (k) => rounds[k] ??= galley.round(k),
      ) ??
      Unrecorded('round $n names no feature when read whole');
}

/// What round [n], [stored], of [galley]'s finished [rounds] touched (DESIGN D37), as
/// [approvals] say which are approved; or why that is not known: a round compared with it does
/// not read ([Refused], or [FormatException] from one a galley sent malformed). Null when
/// [stored] names no feature.
///
/// One for `galley status` and `pull --feature`, so both say it in the same words. [read]
/// reads a round whole, [Galley.round] when not given: a caller that has read rounds already
/// passes its own, so a round is not read again.
Future<Recorded<FeatureTouched>?> touchedIn(
  Galley galley,
  List<int> rounds,
  Approvals approvals,
  int n,
  StoredRound stored, {
  Future<StoredRound> Function(int n)? read,
}) async {
  try {
    final touched = await featureTouched(
      rounds,
      approvals,
      shownN: n,
      shown: stored,
      featureOf: galley.feature,
      read: read ?? galley.round,
    );
    return touched == null ? null : Known(touched);
  } on Refused catch (e) {
    return Unrecorded(e.message);
  } on FormatException catch (e) {
    return Unrecorded('a round it is compared with does not read: ${e.message}');
  }
}

/// Why a round did not read, when [e] says it is damaged: null for anything else, such as a
/// server that cannot be reached or a session that ran out, which says nothing of the round
/// and is not to be listed as if it did.
String? _unread(Object e) => switch (e) {
  Refused(kind: RefusalKind.damaged, :final message) => message,
  FormatException(:final message) => message,
  RoundFileMissing(:final path) => 'it has no $path',
  _ => null,
};

String _named(FileAt file) => file.url.isScheme('file') ? file.url.toFilePath() : '${file.url}';

Future<JsonMap> _item(
  Galley galley,
  PlacedMark p,
  Map<int, Future<StoredRound>> rounds,
  ImageNamer name,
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
    'image': image == null ? null : await name(n!, image),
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
