import 'package:galley_server/judge.dart';
import 'package:galley_zonai/src/galley/server_reads.dart';
import 'package:zonai_schema/zonai_schema.dart';

/// What a galley's rows say, read as the server ([ServerReads]) in the neutral form
/// ([ZonaiRows]): what the hooks gather for the judge.
///
/// Each fact is read when asked for and kept for the one write, so a hook that needs the
/// members twice reads them once. Built per write and dropped after it: a hook runs on
/// zonai's one writing chain, so the rows do not change while it is asked.
final class GalleyFacts {
  /// The facts of galley [galley].
  GalleyFacts(this.galley);

  /// The galley's id.
  final String galley;

  /// Rows of [table] matching [where], in the neutral form.
  static Future<List<JsonMap>> rows(String table, Where where) async => [
    for (final raw in await ServerReads.all(table, where)) ZonaiRows.neutral(table, raw),
  ];

  /// Row [id] of [table] in the neutral form. A row a rule has already said is there (the
  /// round a mark is raised on, the mark an event is of) and is not is the server's fault.
  static Future<JsonMap> row(String table, String id) async =>
      switch (await rows(table, Eq('id', id))) {
        [final one] => one,
        _ => throw StateError('$table $id is not there'),
      };

  /// Every membership of the galley, revoked ones too: a revoked member's marks still sign.
  late final Future<List<JsonMap>> members = rows('members', Eq('galley', galley));

  /// Each member's alias, by user id.
  late final Future<Map<String, String>> aliases = members.then(
    (ms) => {for (final m in ms) m['user']! as String: m['alias']! as String},
  );

  /// The membership of user [user], or null when they have none.
  Future<Member?> memberOf(String user) async {
    final row = (await members).where((m) => m['user'] == user).singleOrNull;
    return row == null ? null : Member.fromRow(row);
  }

  /// Every round of the galley, finished or not.
  late final Future<List<JsonMap>> rounds = rows('rounds', Eq('galley', galley));

  /// The ids of its finished rounds.
  late final Future<Set<String>> finished = rows(
    'finishes',
    Eq('galley', galley),
  ).then((fs) => {for (final f in fs) f['round']! as String});

  /// The numbers of its finished rounds.
  late final Future<List<int>> finishedNumbers = Future.wait([rounds, finished]).then((both) {
    final [rounds as List<JsonMap>, finished as Set<String>] = both;
    return [
      for (final r in rounds)
        if (finished.contains(r['id'])) r['number']! as int,
    ];
  });

  /// The newest finished round's number, or null before the first is finished.
  late final Future<int?> newestFinished = finishedNumbers.then(_max);

  /// The newest finished round, or null before the first is finished.
  late final Future<ServerRound?> newestFinishedRound = Future.wait([rounds, newestFinished])
      .then((both) {
        final [rounds as List<JsonMap>, newest as int?] = both;
        if (newest == null) return null;
        final row = rounds.singleWhere((r) => r['number'] == newest);
        return ServerRound.ofRow(row, finished: true);
      });

  /// The paths round [round] has files for.
  Future<List<String>> paths(String round) async => [
    for (final f in await rows('files', Eq('round', round))) f['path']! as String,
  ];

  /// The highest round number, finished or not, or null before the first round.
  late final Future<int?> newest = rounds.then(
    (rs) => _max([for (final r in rs) r['number']! as int]),
  );

  /// [table]'s rows of the galley matching [where], signed as [markOfRow] reads them.
  Future<List<JsonMap>> signed(String table, Where where) async =>
      signedRows(await rows(table, And([Eq('galley', galley), where])), await aliases);

  static int? _max(List<int> numbers) =>
      numbers.isEmpty ? null : numbers.reduce((a, b) => a > b ? a : b);
}

/// Asks galley_server's judge about [write], and refuses it with the judge's reason: as a 409
/// when it is [Stale], judged against what has since changed, which reading again and
/// writing again may land, and as a 400 when it is [Rejected].
///
/// Every judgment of what may be written is the judge's (DESIGN D15), over galley_core: the
/// hooks only gather. Rejected: the rules restated here, a second copy of each that no test
/// could keep equal to the first.
void judged(Write write) => switch (judge(write)) {
  Allowed() => null,
  Stale(:final why) => throw HttpError.conflict(code: 'stale', message: why),
  Rejected(:final why) => throw HttpError.badRequest(code: 'refused', message: why),
};
