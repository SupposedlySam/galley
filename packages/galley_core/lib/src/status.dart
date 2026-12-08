import 'feature.dart';
import 'feature_base.dart';
import 'galley.dart';
import 'inventory.dart';
import 'json.dart';
import 'mark.dart';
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
/// reviewer's newest verdict, the newest approved round, and how many marks are unresolved; or
/// where one [feature]'s stands (D40), its newest round standing for the galley's.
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
    required Map<MarkStatus, int> marks,
    required List<DamagedMark> damaged,
    this.feature,
    List<LeftOut> featureUnknown = const [],
  }) : onNewest = List.unmodifiable(onNewest),
       reviewers = List.unmodifiable(reviewers),
       marks = Map.unmodifiable({for (final s in MarkStatus.values) s: marks[s] ?? 0}),
       damaged = List.unmodifiable(damaged),
       featureUnknown = List.unmodifiable(featureUnknown);

  /// The feature the status is of (DESIGN D40), or null when it is the galley's. Then [newest]
  /// is the feature's newest round, [newestApproved] its newest approved round, and [marks] and
  /// [unresolved] count the marks raised on its rounds.
  final String? feature;

  /// The newest finished round, or null when there is none; of [feature], when there is one.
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

  /// Each reviewer's newest verdict, on whichever round, by name: the galley's, with a
  /// [feature] too.
  final List<GivenVerdict> reviewers;

  /// Every reviewer the galley knows, sorted, with their word on [newest] or none yet (D36); or
  /// why the galley does not know them ([Galley.reviewers]). Unlike [onNewest], it names the
  /// reviewers who have said nothing, so "approved" can be told from "approved by one of three".
  /// A revoked reviewer is not in it, though their verdicts stay in [onNewest] and [reviewers].
  final Recorded<List<ReviewerOnNewest>> everyReviewer;

  /// How many marks are unresolved now: neither verified nor withdrawn.
  final int unresolved;

  /// How many marks are in each status now, every status named, zero included. Of [feature]'s
  /// marks when there is one; never the [damaged] or the [featureUnknown].
  final Map<MarkStatus, int> marks;

  /// With a [feature], the marks whose round of raising is not recorded, which may be of it:
  /// listed, as `pull --feature` lists them, and counted in neither [marks] nor [unresolved].
  final List<LeftOut> featureUnknown;

  /// The marks that do not read, which no count includes.
  final List<DamagedMark> damaged;

  /// The JSON `galley status --json` prints.
  JsonMap toJson() => {
    'feature': ?feature,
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
    'marks': {for (final MapEntry(:key, :value) in marks.entries) key.name: value},
    'damaged': [for (final d in damaged) d.toJson()],
    if (feature != null) 'feature_unknown': [for (final u in featureUnknown) u.toJson()],
  };
}

/// Where [galley]'s review stands; or [feature]'s, refused as [roundFor] refuses it when no
/// round names it (DESIGN D40).
///
/// A feature's status is its newest round's, as a verdict may be given on it ([verdictRefusal]):
/// a gate that asks "is feature A approved?" while feature B was pushed since is answered for A.
/// Its marks are those raised on its rounds, by the rule `pull --feature` keeps (D33). Rejected:
/// a feature no round names read as one with nothing open and nothing approved, which a gate
/// would take for a feature not yet reviewed, or worse, for one with nothing to do.
Future<GalleyStatus> galleyStatus(Galley galley, {String? feature}) async {
  // One after the other, for the reason in [workItems].
  final rounds = await galley.rounds();
  final newest = feature == null ? rounds.lastOrNull : await roundFor(galley, feature: feature);
  final marks = await galley.marks();
  final approvals = Approvals.of(await galley.verdicts());
  final all = [for (final p in marks.placed) p.mark];
  GivenVerdict given(RoundVerdict v) => GivenVerdict(v, unresolvedWhen(v, all));
  // Each round read whole once. Observed: the round a feature is compared with is often the
  // newest approved one too, and was read twice; on a server, a whole round is a fetch for each
  // of its records and trees.
  final read = <int, Future<StoredRound>>{};
  Future<StoredRound> whole(int n) => read[n] ??= galley.round(n);
  Future<NamedRound?> named(int? n) async => n == null ? null : NamedRound.of(n, await whole(n));
  final features = <int, Future<RoundFeature?>>{};
  Future<bool> ofFeature(int n) async =>
      (await (features[n] ??= galley.feature(n)))?.name == feature;
  final counted = <Mark>[], unknown = <LeftOut>[];
  for (final p in marks.placed) {
    if (feature != null) {
      final raised = p.raisedIn;
      if (raised == null) {
        unknown.add(LeftOut(p.mark.id, 'the round it was raised on is not recorded'));
        continue;
      }
      if (!await ofFeature(raised)) continue;
    }
    counted.add(p.mark);
  }
  int? newestApproved = approvals.newestApproved;
  if (feature != null) {
    newestApproved = null;
    for (final n in rounds.reversed) {
      if (approvals.approved(n) && await ofFeature(n)) {
        newestApproved = n;
        break;
      }
    }
  }
  final known = await galley.reviewers();
  final stored = newest == null ? null : await whole(newest);
  final onNewest = [if (newest != null) ...approvals.on(newest).map(given)];
  return GalleyStatus(
    feature: feature,
    newest: newest == null ? null : NamedRound.of(newest, stored!),
    newestFeature: newest == null
        ? null
        : await touchedIn(galley, rounds, approvals, newest, stored!, read: whole),
    approved: newest != null && approvals.approved(newest),
    onNewest: onNewest,
    newestApproved: await named(newestApproved),
    reviewers: [...approvals.latest.map(given)],
    everyReviewer: switch (known) {
      Known(value: final names) => Known([
        for (final name in names)
          ReviewerOnNewest(name, onNewest.where((v) => v.verdict.by == name).firstOrNull),
      ]),
      Unrecorded(:final reason) => Unrecorded(reason),
    },
    unresolved: counted.where((m) => !m.status.isFinal).length,
    marks: {
      for (final status in MarkStatus.values)
        status: counted.where((m) => m.status == status).length,
    },
    damaged: marks.damaged,
    featureUnknown: unknown,
  );
}
