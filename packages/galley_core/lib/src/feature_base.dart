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
/// Only the approved rounds are read while one is found, and then the rounds back from [shown],
/// each once: a round's feature is read from the round. A round that does not read stops the search, in
/// [read]'s words: passing over it might compare with a round older than the one the feature
/// started from.
Future<FeatureBase> featureBase(
  List<int> rounds,
  Approvals approvals, {
  required int shown,
  required String feature,
  required Future<StoredRound> Function(int n) read,
}) async {
  final before = [
    for (final n in rounds)
      if (n < shown) n,
  ].reversed.toList();
  final asked = <int, Future<StoredRound>>{};
  Future<bool> other(int n) async => (await (asked[n] ??= read(n))).feature?.name != feature;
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
