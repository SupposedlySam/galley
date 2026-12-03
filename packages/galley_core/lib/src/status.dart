import 'feature.dart';
import 'galley.dart';
import 'json.dart';
import 'provenance.dart';
import 'stored_round.dart';
import 'verdict.dart';

/// A round as a status names it: its number, the commit it was rendered from (D11), and the
/// feature it was pushed for (D33).
final class NamedRound {
  /// Round [round], rendered from [commit], pushed for [feature].
  const NamedRound(this.round, this.commit, this.feature);

  /// [stored], round [n], named.
  factory NamedRound.of(int n, StoredRound stored) => NamedRound(n, switch (stored.provenance) {
    Known(:final value) => value.commit,
    Unrecorded(:final reason) => Unrecorded(reason),
  }, stored.feature);

  /// Its number.
  final int round;

  /// Its app's commit, or why that is not known.
  final Recorded<String> commit;

  /// The feature it was pushed for, or null when it named none.
  final RoundFeature? feature;

  /// `{"round", "commit": {"value"} | {"unknown"}, "feature"?}`.
  JsonMap toJson() => {'round': round, 'commit': commit.toJson(), 'feature': ?feature?.toJson()};

  @override
  String toString() =>
      'round $round (commit ${commit is Known ? commit : 'not known'}'
      '${feature == null ? '' : ', $feature'})';
}

/// A verdict, and how many marks were waiting on someone when it was given ([unresolvedWhen]).
final class GivenVerdict {
  /// [verdict], given when [unresolvedThen] marks were unresolved.
  const GivenVerdict(this.verdict, this.unresolvedThen);

  /// The verdict.
  final RoundVerdict verdict;

  /// How many marks were raised and not yet verified or withdrawn when it was given.
  final int unresolvedThen;

  /// The verdict's JSON, with `"unresolved_then"`.
  JsonMap toJson() => {...verdict.toJson(), 'unresolved_then': unresolvedThen};
}

/// Where a galley's review stands (D34): its newest round and whether it is approved, each
/// reviewer's newest verdict, the newest approved round, and how many marks are unresolved.
///
/// What `galley status` prints, so an agent can tell "approved" from "nobody has looked" without
/// reading every mark. Each count leaves out the marks that do not read, and lists them in
/// [damaged]: a count that silently left them out would read as fewer open questions than there
/// are (an unknown is never nothing).
final class GalleyStatus {
  /// The parts, as [galleyStatus] reads them.
  GalleyStatus({
    required this.newest,
    required this.approved,
    required List<GivenVerdict> onNewest,
    required this.newestApproved,
    required List<GivenVerdict> reviewers,
    required this.unresolved,
    required List<DamagedMark> damaged,
  }) : onNewest = List.unmodifiable(onNewest),
       reviewers = List.unmodifiable(reviewers),
       damaged = List.unmodifiable(damaged);

  /// The newest finished round, or null when there is none.
  final NamedRound? newest;

  /// Whether [newest] is approved ([Approvals.approved]).
  final bool approved;

  /// Each reviewer's newest verdict on [newest], by name.
  final List<GivenVerdict> onNewest;

  /// The newest approved round, or null when no round is: [newest] itself when it is approved.
  final NamedRound? newestApproved;

  /// Each reviewer's newest verdict, on whichever round, by name.
  final List<GivenVerdict> reviewers;

  /// How many marks are unresolved now: neither verified nor withdrawn.
  final int unresolved;

  /// The marks that do not read, which no count includes.
  final List<DamagedMark> damaged;

  /// The JSON `galley status --json` prints.
  JsonMap toJson() => {
    'newest': newest?.toJson(),
    'approved': approved,
    'on_newest': [for (final v in onNewest) v.toJson()],
    'newest_approved': newestApproved?.toJson(),
    'reviewers': [for (final v in reviewers) v.toJson()],
    'unresolved': unresolved,
    'damaged': [for (final d in damaged) d.toJson()],
  };
}

/// Where [galley]'s review stands.
Future<GalleyStatus> galleyStatus(Galley galley) async {
  // One after the other, for the reason in [workItems].
  final rounds = await galley.rounds();
  final marks = await galley.marks();
  final approvals = Approvals.of(await galley.verdicts());
  final all = [for (final p in marks.placed) p.mark];
  GivenVerdict given(RoundVerdict v) => GivenVerdict(v, unresolvedWhen(v, all));
  Future<NamedRound?> named(int? n) async =>
      n == null ? null : NamedRound.of(n, await galley.round(n));
  final newest = rounds.lastOrNull;
  return GalleyStatus(
    newest: await named(newest),
    approved: newest != null && approvals.approved(newest),
    onNewest: [if (newest != null) ...approvals.on(newest).map(given)],
    newestApproved: await named(approvals.newestApproved),
    reviewers: [...approvals.latest.map(given)],
    unresolved: all.where((m) => !m.status.isFinal).length,
    damaged: marks.damaged,
  );
}
