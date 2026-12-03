import 'feature.dart';
import 'feature_base.dart';
import 'galley.dart';
import 'json.dart';
import 'provenance.dart';
import 'refused.dart';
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

/// A reviewer the galley knows, and their newest verdict on the newest round: null when they
/// have given none on it (D36).
final class ReviewerOnNewest {
  /// [by], who said [verdict] on the newest round, or nothing yet.
  const ReviewerOnNewest(this.by, this.verdict);

  /// Their alias.
  final String by;

  /// Their newest verdict on the newest round, or null when they have given none on it.
  final GivenVerdict? verdict;

  /// `{"by", "on_newest": {...} | null}`.
  JsonMap toJson() => {'by': by, 'on_newest': verdict?.toJson()};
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
    required this.newestFeature,
    required this.approved,
    required List<GivenVerdict> onNewest,
    required this.newestApproved,
    required List<GivenVerdict> reviewers,
    required this.everyReviewer,
    required this.unresolved,
    required List<DamagedMark> damaged,
  }) : onNewest = List.unmodifiable(onNewest),
       reviewers = List.unmodifiable(reviewers),
       damaged = List.unmodifiable(damaged);

  /// The newest finished round, or null when there is none.
  final NamedRound? newest;

  /// What [newest]'s feature touched (D37): null when it names no feature, or there is no
  /// newest round; [Unrecorded] when a round it is compared with does not read. Then the rest
  /// of the status still reads: a hand-off can be judged without it, and is told it is missing.
  final Recorded<FeatureTouched>? newestFeature;

  /// Whether [newest] is approved ([Approvals.approved]).
  final bool approved;

  /// Each reviewer's newest verdict on [newest], by name.
  final List<GivenVerdict> onNewest;

  /// The newest approved round, or null when no round is: [newest] itself when it is approved.
  final NamedRound? newestApproved;

  /// Each reviewer's newest verdict, on whichever round, by name.
  final List<GivenVerdict> reviewers;

  /// Every reviewer the galley knows, sorted, with their word on [newest] or none yet (D36); or
  /// why the galley does not know them ([Galley.reviewers]). Unlike [onNewest], it names the
  /// reviewers who have said nothing, so "approved" can be told from "approved by one of three".
  /// A revoked reviewer is not in it, though their verdicts stay in [onNewest] and [reviewers].
  final Recorded<List<ReviewerOnNewest>> everyReviewer;

  /// How many marks are unresolved now: neither verified nor withdrawn.
  final int unresolved;

  /// The marks that do not read, which no count includes.
  final List<DamagedMark> damaged;

  /// The JSON `galley status --json` prints.
  JsonMap toJson() => {
    'newest': newest?.toJson(),
    'newest_feature': switch (newestFeature) {
      null => null,
      Known(:final value) => {'value': value.toJson()},
      final Unrecorded<FeatureTouched> unknown => unknown.toJson(),
    },
    'approved': approved,
    'on_newest': [for (final v in onNewest) v.toJson()],
    'newest_approved': newestApproved?.toJson(),
    'reviewers': [for (final v in reviewers) v.toJson()],
    'every_reviewer': switch (everyReviewer) {
      Known(value: final every) => {
        'value': [for (final r in every) r.toJson()],
      },
      final Unrecorded<List<ReviewerOnNewest>> unknown => unknown.toJson(),
    },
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
  final known = await galley.reviewers();
  final newest = rounds.lastOrNull;
  final stored = newest == null ? null : await galley.round(newest);
  final onNewest = [if (newest != null) ...approvals.on(newest).map(given)];
  return GalleyStatus(
    newest: newest == null ? null : NamedRound.of(newest, stored!),
    newestFeature: newest == null
        ? null
        : await _touched(galley, rounds, approvals, newest, stored!),
    approved: newest != null && approvals.approved(newest),
    onNewest: onNewest,
    newestApproved: await named(approvals.newestApproved),
    reviewers: [...approvals.latest.map(given)],
    everyReviewer: switch (known) {
      Known(value: final names) => Known([
        for (final name in names)
          ReviewerOnNewest(name, onNewest.where((v) => v.verdict.by == name).firstOrNull),
      ]),
      Unrecorded(:final reason) => Unrecorded(reason),
    },
    unresolved: all.where((m) => !m.status.isFinal).length,
    damaged: marks.damaged,
  );
}

/// What round [n], [stored], touched, or why that is not known: a round compared with that
/// does not read ([Refused], or [FormatException] from one a galley sent malformed).
Future<Recorded<FeatureTouched>?> _touched(
  Galley galley,
  List<int> rounds,
  Approvals approvals,
  int n,
  StoredRound stored,
) async {
  try {
    final touched = await featureTouched(
      rounds,
      approvals,
      shownN: n,
      shown: stored,
      featureOf: galley.feature,
      read: galley.round,
    );
    return touched == null ? null : Known(touched);
  } on Refused catch (e) {
    return Unrecorded(e.message);
  } on FormatException catch (e) {
    return Unrecorded('a round it is compared with does not read: ${e.message}');
  }
}
