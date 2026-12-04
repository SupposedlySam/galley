import 'changes.dart';
import 'feature.dart';
import 'frame_key.dart';
import 'json.dart';
import 'round.dart';
import 'stored_round.dart';
import 'verdict.dart';

/// The round a feature's round is compared with, to show the frames the feature touched
/// (DESIGN D37).
sealed class FeatureBase {
  const FeatureBase();
}

/// Round [n], the newest before the round shown that is of another feature or none: approved
/// ([approved]), or, when no such round is approved, the newest such round, which is not.
final class BaseRound extends FeatureBase {
  /// Round [n], [approved] or not.
  const BaseRound(this.n, {required this.approved});

  /// Its number.
  final int n;

  /// Whether its reviewers approved it (D34).
  final bool approved;

  @override
  bool operator ==(Object other) =>
      other is BaseRound && other.n == n && other.approved == approved;

  @override
  int get hashCode => Object.hash(n, approved);

  @override
  String toString() => 'BaseRound($n, approved: $approved)';
}

/// Round [n], chosen by a reviewer to compare with in place of the [BaseRound] the rule finds
/// (DESIGN D37), [approved] or not.
///
/// Its own class, not a flag on [BaseRound], so every place that says what a round was
/// compared with must say that a person chose it: a hand-off that reads as the rule's base
/// when it was not would misstate what was agreed. It may be a round of the feature itself:
/// "what changed since its last round" is the question the rule declines to answer by default
/// and a reviewer may still ask.
final class ChosenRound extends FeatureBase {
  /// Round [n], [approved] or not.
  const ChosenRound(this.n, {required this.approved});

  /// Its number.
  final int n;

  /// Whether its reviewers approved it (D34).
  final bool approved;

  @override
  bool operator ==(Object other) =>
      other is ChosenRound && other.n == n && other.approved == approved;

  @override
  int get hashCode => Object.hash(ChosenRound, n, approved);

  @override
  String toString() => 'ChosenRound($n, approved: $approved)';
}

/// No round to compare with, and [why]: every round before it is of the same feature, or there
/// is none. Every frame is then the feature's.
final class NoBase extends FeatureBase {
  /// None, because of [why].
  const NoBase(this.why);

  /// Why not.
  final String why;

  @override
  bool operator ==(Object other) => other is NoBase && other.why == why;

  @override
  int get hashCode => why.hashCode;

  @override
  String toString() => 'NoBase($why)';
}

/// The round [shown], pushed for the feature named [feature], is compared with, of [rounds]
/// (the galley's finished rounds, in order), as [approvals] say which are approved.
///
/// - **The newest approved round before it, of another feature or none.** A hand-off is what
///   the feature changed against what was last agreed. Rounds of the feature itself are left
///   out, so its second round still shows everything it touched, not what changed since its
///   first. Rejected: the round before it, which on a feature's third round shows only the
///   last fix, and when another feature's round came between, shows that feature's work too.
/// - **When none is approved, the newest round before it of another feature or none**, said as
///   not approved: the closest there is to where the feature started. Rejected: no comparison
///   at all, which in a galley nobody has given a verdict in yet would leave the view empty.
/// - **When there is none, [NoBase].**
///
/// Only the approved rounds' features are read while one is found, and then those back from
/// [shown], each once, by [featureOf] (`Galley.feature`): no round is read whole to find
/// the base. A feature that does not read stops the search, in [featureOf]'s words: passing
/// over it might compare with a round older than the one the feature started from.
Future<FeatureBase> featureBase(
  List<int> rounds,
  Approvals approvals, {
  required int shown,
  required String feature,
  required Future<RoundFeature?> Function(int n) featureOf,
}) async {
  final before = [
    for (final n in rounds)
      if (n < shown) n,
  ].reversed.toList();
  final asked = <int, Future<RoundFeature?>>{};
  Future<bool> other(int n) async => (await (asked[n] ??= featureOf(n)))?.name != feature;
  for (final n in before.where(approvals.approved)) {
    if (await other(n)) return BaseRound(n, approved: true);
  }
  for (final n in before) {
    if (await other(n)) return BaseRound(n, approved: false);
  }
  return NoBase(
    before.isEmpty
        ? 'round $shown is the first'
        : 'every round before round $shown was pushed for $feature',
  );
}

/// What a feature's round touched (DESIGN D37): every frame of it compared with the [base]
/// round, in [changes], and of those the frames the feature touched ([touched]).
///
/// One class for the canvas and `galley status`, so a frame the canvas shows as the feature's
/// is the frame an agent is told it touched. Rejected: the rule in the canvas alone, where it
/// was first, which an agent could not read.
final class FeatureTouched {
  /// [changes] against [base].
  FeatureTouched(this.base, List<FrameChange> changes) : changes = List.unmodifiable(changes);

  /// The round compared with, or why there is none: then every frame is the feature's.
  final FeatureBase base;

  /// One per frame of either round, in the order [changesSince] gives them.
  final List<FrameChange> changes;

  /// Whether [change] is the feature's: a frame added or changed, or one not compared.
  ///
  /// One not compared is the feature's: it may have changed, and a hand-off that left it out
  /// would read as the feature not touching it (an unknown is never nothing). A frame gone is
  /// not in the feature's round to show, and is counted instead ([FrameGone]).
  static bool touches(FrameChange change) => switch (change) {
    FrameAdded() || FrameChanged() || FrameUncompared() => true,
    FrameSame() || FrameGone() => false,
  };

  /// The frames the feature touched, in the round's order.
  List<FrameKey> get touched => [
    for (final c in changes)
      if (touches(c)) c.key,
  ];

  /// What it touched, against what: the base, and how many frames are of each kind
  /// ([sinceCounts]), every kind said.
  String get said {
    // One colon, before the counts: the first adopting team found the not-approved sentence,
    // which had two, hard to parse ("…which is not approved: no round … is: 0 changed").
    final against = switch (base) {
      BaseRound(:final n, approved: true) =>
        'Compared with round $n, the newest approved round before it of another feature or of '
            'none',
      BaseRound(:final n, approved: false) =>
        'Compared with round $n, not approved (no earlier round of another feature, or of none, '
            'is approved)',
      ChosenRound(:final n, :final approved) =>
        'Compared with round $n, as chosen, ${approved ? 'approved' : 'not approved'}',
      NoBase(:final why) => 'Compared with no round ($why), so every frame is new to it',
    };
    return '$against: ${sinceCounts(changes)}.';
  }

  /// `{"base": {"round", "approved", "chosen"?} | {"none": why}, "counts": {...},
  /// "touched": [...]}`, with `"chosen": true` when a reviewer chose the round ([ChosenRound]).
  ///
  /// Each touched frame is `{"frame", "change": "changed" | "new" | "uncompared", "unseen"?,
  /// "how"?, "why"?}`: `"unseen": true` on a change no pixel shows, with `"how"` it changed
  /// ([FrameChanged.how]), and the why of one not compared. Every count is given, the zeros too, so a zero reads as looked at;
  /// `unseen` counts those of `changed` no pixel shows, and `pixels_alone` those of `same`
  /// compared by their pixels alone ([FrameSame.pixelsAlone]).
  JsonMap toJson() {
    int count<T extends FrameChange>() => changes.whereType<T>().length;
    return {
      'base': switch (base) {
        BaseRound(:final n, :final approved) => {'round': n, 'approved': approved},
        ChosenRound(:final n, :final approved) => {
          'round': n,
          'approved': approved,
          'chosen': true,
        },
        NoBase(:final why) => {'none': why},
      },
      'counts': {
        'changed': count<FrameChanged>(),
        'new': count<FrameAdded>(),
        'gone': count<FrameGone>(),
        'uncompared': count<FrameUncompared>(),
        'same': count<FrameSame>(),
        'unseen': changes.where((c) => c is FrameChanged && c.unseen).length,
        'pixels_alone': changes.where((c) => c is FrameSame && c.pixelsAlone != null).length,
      },
      'touched': [
        for (final c in changes)
          if (touches(c))
            {
              'frame': '${c.key}',
              'change': switch (c) {
                FrameChanged() => 'changed',
                FrameAdded() => 'new',
                FrameUncompared() => 'uncompared',
                FrameSame() || FrameGone() => throw StateError('not touched: $c'),
              },
              if (c case FrameChanged(:final how?)) ...{'unseen': true, 'how': how},
              if (c case FrameUncompared(:final why)) 'why': why,
            },
      ],
    };
  }
}

/// What round [shownN], [shown], touched, of the galley's finished [rounds] as [approvals]
/// say which are approved: compared with its [featureBase], found by [featureOf] and read
/// whole by [read]. Null when [shown] names no feature, so has nothing to compare.
///
/// With [against], it is compared with that round instead, a [ChosenRound], and no feature is
/// read to find a base. [against] must be one of [rounds] before [shownN]: a round after it,
/// or one not finished, is a caller's mistake and throws [ArgumentError] rather than being
/// quietly replaced by the rule's base, which would show a comparison nobody asked for.
///
/// A round or feature that does not read is refused in its reader's words, never taken as one
/// that touched nothing.
Future<FeatureTouched?> featureTouched(
  List<int> rounds,
  Approvals approvals, {
  required int shownN,
  required StoredRound shown,
  required Future<RoundFeature?> Function(int n) featureOf,
  required Future<StoredRound> Function(int n) read,
  int? against,
}) async {
  final name = shown.feature?.name;
  if (name == null) return null;
  if (against != null && (against >= shownN || !rounds.contains(against))) {
    throw ArgumentError.value(against, 'against', 'not a finished round before round $shownN');
  }
  final base = against != null
      ? ChosenRound(against, approved: approvals.approved(against))
      : await featureBase(rounds, approvals, shown: shownN, feature: name, featureOf: featureOf);
  final (since, sinceN) = switch (base) {
    BaseRound(:final n) || ChosenRound(:final n) => ((await read(n)).frames, n),
    NoBase() => (const <RoundFrame>[], 0),
  };
  return FeatureTouched(base, changesSince(since, shown.frames, sinceN: sinceN, shownN: shownN));
}
