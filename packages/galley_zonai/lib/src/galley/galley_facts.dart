import 'package:galley_server/judge.dart';
import 'package:galley_zonai/src/galley/server_reads.dart';
import 'package:zonai_schema/zonai_schema.dart';

/// What a galley's rows say, read as the server ([ServerReads]) in the neutral form
/// ([ZonaiRows]): what the hooks gather for the judge.
///
/// Each fact is read when asked for and kept for the one write, so a hook that needs the
/// members twice reads them once. Built per write and dropped after it: a hook runs on
/// zonai's one writing chain, so the rows do not change while it is asked.
/// A round of a galley by its id and number, without what it renders.
typedef RoundNumber = ({String id, int number});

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

  /// Round [id]'s row, read once and kept for the files of its push: [keptRound], for a hook
  /// whose rule has already said the round is there, so one that is not is the server's fault.
  static Future<JsonMap> round(String id) async =>
      await keptRound(id) ?? (throw StateError('rounds $id is not there'));

  /// Round [id]'s row, read once and kept for the files of its push, or null when there is
  /// none. Null is not kept: a round made after is read when it is asked for.
  ///
  /// A round's row is never changed: no rule lets a round be updated (`GalleyRowRules`), and
  /// its finish is a row of its own (`finishes`), read for each write. So a row kept is the row
  /// stored, and the judge, handed the same manifest list each time, reads it once
  /// (`judge.dart`, `_manifest`). The files' rule asks it too, twice a row, as zonai 0.16.1
  /// asks a create's row rule before the write and again as it builds it (`parts/create.dart`,
  /// `_createMany` and `_createManyOperation`). Measured served on a laptop, a round of 2730
  /// files: 1.4 s a hundred rows with the round read afresh for each, 0.7 s with the hook's
  /// read kept, 0.42 s with the manifest read once a request, and 72 ms with the rule's reads
  /// kept as well (DESIGN D32). Only the [_kept] newest rounds are kept, as a push writes into
  /// one round at a time. A round the server's superuser removed is refused all the same: its
  /// files would reference a round that is not there.
  static Future<JsonMap?> keptRound(String id) async {
    final kept =
        _rounds.remove(id) ??
        switch (await rows('rounds', Eq('id', id))) {
          [final one] => one,
          _ => null,
        };
    if (kept == null) return null;
    _rounds[id] = kept;
    while (_rounds.length > _kept) {
      _rounds.remove(_rounds.keys.first);
    }
    return kept;
  }

  static const _kept = 4;

  /// Rounds kept by [round], least recently asked first.
  static final _rounds = <String, JsonMap>{};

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

  /// Every round of the galley, finished or not, by its id and number: read from the round
  /// heads (`round_heads_operations.dart`), without the frames and manifest each round's row
  /// carries, which every mark, answer, visit and finish would otherwise read whole for its
  /// numbers alone (DESIGN D32).
  late final Future<List<RoundNumber>> rounds = ServerReads.all(
    'round_heads',
    Eq('galley', galley),
  ).then((rows) => [for (final r in rows) (id: r['id']! as String, number: r['number']! as int)]);

  /// The ids of its finished rounds.
  late final Future<Set<String>> finished = rows(
    'finishes',
    Eq('galley', galley),
  ).then((fs) => {for (final f in fs) f['round']! as String});

  /// The numbers of its finished rounds.
  late final Future<List<int>> finishedNumbers = Future.wait([rounds, finished]).then((both) {
    final [rounds as List<RoundNumber>, finished as Set<String>] = both;
    return [
      for (final r in rounds)
        if (finished.contains(r.id)) r.number,
    ];
  });

  /// The newest finished round's number, or null before the first is finished.
  late final Future<int?> newestFinished = finishedNumbers.then(_max);

  /// The newest finished round, or null before the first is finished: the one round read
  /// whole.
  late final Future<ServerRound?> newestFinishedRound = Future.wait([rounds, newestFinished])
      .then((both) async {
        final [rounds as List<RoundNumber>, newest as int?] = both;
        if (newest == null) return null;
        final head = rounds.singleWhere((r) => r.number == newest);
        return ServerRound.ofRow(await row('rounds', head.id), finished: true);
      });

  /// Whether round [round] has a row for [path]: one row read through the `files_round_path`
  /// index, as each of a round's thousands of rows asks it. Rejected: [paths] and a search of
  /// it, which read every row before it for each row written (FileWrite.filed says what that
  /// cost).
  static Future<bool> filed(String round, String path) async =>
      (await ServerReads.all('files', And([Eq('round', round), Eq('path', path)]))).isNotEmpty;

  /// The paths round [round] has files for.
  Future<List<String>> paths(String round) async => [
    for (final f in await rows('files', Eq('round', round))) f['path']! as String,
  ];

  /// The highest round number, finished or not, or null before the first round.
  late final Future<int?> newest = rounds.then((rs) => _max([for (final r in rs) r.number]));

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
