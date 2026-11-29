import 'dart:typed_data';

import 'package:galley_core/galley_core.dart';
import 'package:zonai_client/gen/interfaces.dart' show DbDataSource;
import 'package:zonai_client/zonai_client.dart';
import 'package:zonai_schema/zonai_schema.dart' as z show Id;

import '../membership.dart';
import '../sign_in.dart';
import '../store.dart';
import '../zonai_rows.dart';
import 'front_door_files.dart';
import 'zonai_refusals.dart';

/// A Galley server built on zonai (galley_zonai), as [session]'s user reads and writes it.
///
/// Each method is one or two requests of zonai's `/db`, and each request carries the
/// session's token, so the server's rules decide what it is shown and what it may write: the
/// store asks for a galley's rows and is answered those the user may see. What a request
/// does not say, the store does not decide either. It never filters a list the server
/// answered, except to the rows the method asks for.
///
/// Rows are answered as SQLite holds them and read in the neutral form [GalleyStore]
/// documents ([ZonaiRows.neutral]); a row that does not read is refused as damage, the table
/// named. Every refusal of the server is read by [ZonaiRefusals].
///
/// The rules ask of a write what the server cannot take from the session: the row's galley
/// (so who may write it is one comparison) and its author (who must be the writer). The
/// store fills both. A round's and a mark's galley are read once and kept, since neither ever
/// changes.
final class ZonaiStore implements GalleyStore {
  /// The server's rows through [db], and its bytes through [files], as [session].
  ZonaiStore(this._db, this._files, this.session);

  final DbDataSource _db;
  final FrontDoorFiles _files;

  @override
  final Session session;

  /// How many rows a list asks for at once. zonai answers at most the limit asked, and a
  /// galley's marks may number in the thousands, so a list is read page by page until a
  /// short page, or the total, says it is whole.
  static const page = 500;

  String get _authorization => 'Bearer ${session.token}';

  final _galleyOfRound = <String, String>{};
  final _galleyOfMark = <String, String>{};

  // --- Members ------------------------------------------------------------------------------

  @override
  Future<List<Member>> members(String galley) async => [
    for (final row in await _list('members', Eq('galley', galley))) Member.fromRow(row),
  ];

  @override
  Future<List<Member>> memberships() async => [
    for (final row in await _list('members', Eq('user', session.userId))) Member.fromRow(row),
  ];

  /// The invites to the user's email, less those to a galley they hold a seat in: an invite
  /// is a row of its own, kept once it is taken, and a seat is what taking it made.
  @override
  Future<List<String>> invites() async {
    final (invited, seats) = await (
      _list('invites', Eq('email', session.email)),
      memberships(),
    ).wait;
    final seated = {for (final m in seats) m.galley};
    return [
      for (final row in invited)
        if (_string(row, 'invites', 'galley') case final g when !seated.contains(g)) g,
    ];
  }

  @override
  Future<void> invite(String galley, String email) async {
    await _create('invites', {'galley': galley, 'email': email}, 'inviting $email');
  }

  @override
  Future<Member> setRevoked(String member, {required bool revoked}) async {
    final row = await ZonaiRefusals.call(
      '${revoked ? 'revoking' : 'restoring'} member $member',
      () => _db.update(
        authorization: _authorization,
        body: UpdateOneBody(
          table: 'members',
          where: Eq('id', member),
          updates: [Update.column('revoked', UpdateValue.literal(revoked))],
        ),
      ),
    );
    return Member.fromRow(_neutral('members', row));
  }

  /// The galley and its owner's seat are one batch, which lands whole or not at all. The
  /// galley's id is chosen here, as zonai keeps an id it is sent, so the seat can name it.
  @override
  Future<String> createGalley(String name, {required String alias}) async {
    final id = z.Id.generate('ga');
    await ZonaiRefusals.call(
      'making galley $name',
      () => _db.batch(
        authorization: _authorization,
        body: BatchBody(
          operations: [
            BatchOperation.create(
              CreateBody(
                table: 'galleys',
                object: {'id': id, 'name': name, 'owner': session.userId},
              ),
            ),
            BatchOperation.create(
              CreateBody(table: 'members', object: _seat(id, MemberRole.owner, alias)),
            ),
          ],
        ),
      ),
    );
    return id;
  }

  @override
  Future<Member> join(String galley, {required String alias}) async => Member.fromRow(
    await _create('members', _seat(galley, MemberRole.reviewer, alias), 'joining $galley'),
  );

  Map<String, Object?> _seat(String galley, MemberRole role, String alias) => {
    'galley': galley,
    'user': session.userId,
    'role': role.name,
    'alias': alias,
    'revoked': false,
  };

  // --- Rounds -------------------------------------------------------------------------------

  /// A round is finished when it has a `finishes` row, which holds its placements: the two are
  /// read together and joined here.
  @override
  Future<List<RoundRow>> rounds(String galley, {bool unfinished = false}) async {
    final (rounds, finishes) = await (
      _list('rounds', Eq('galley', galley), orderBy: 'number'),
      _list('finishes', Eq('galley', galley)),
    ).wait;
    final finishOf = {for (final f in finishes) _string(f, 'finishes', 'round'): f};
    return [
      for (final row in rounds)
        if (finishOf[row['id']] case final finish when unfinished || finish != null)
          RoundRow.fromRow({
            ...row,
            'finished': finish != null,
            'placements': finish?['placements'],
          }),
    ];
  }

  @override
  Future<String> createRound(
    String galley, {
    required int number,
    required List<String> frames,
    required List<RoundFile> manifest,
  }) async {
    final row = await _create('rounds', {
      'galley': galley,
      'number': number,
      'frames': frames,
      'manifest': [for (final f in manifest) f.toJson()],
    }, 'pushing round $number');
    final id = _string(row, 'rounds', 'id');
    _galleyOfRound[id] = galley;
    return id;
  }

  @override
  Future<List<RoundFile>> files(String round) async => [
    for (final row in await _list('files', Eq('round', round), orderBy: 'path'))
      _read('files', row, RoundFile.fromJson),
  ];

  @override
  Future<void> addFile(String round, RoundFile file) async {
    await _create('files', {
      'round': round,
      'galley': await _galleyOf(round),
      ...file.toJson(),
    }, 'adding ${file.path}');
  }

  @override
  Future<bool> hasBytes(String sha256) => _files.has(sha256);

  @override
  Future<void> putBytes(String sha256, Uint8List bytes) => _files.put(sha256, bytes);

  @override
  Future<Uint8List> bytes(String sha256) => _files.get(sha256);

  @override
  FileAt fileAt(String sha256) => _files.at(sha256);

  @override
  Future<void> finishRound(String round, Placements placements) async {
    await _create('finishes', {
      'round': round,
      'galley': await _galleyOf(round),
      'placements': placements.toJson(),
    }, 'finishing round $round');
  }

  // --- Marks --------------------------------------------------------------------------------

  @override
  Future<List<JsonMap>> marks(String galley) => _list('marks', Eq('galley', galley));

  @override
  Future<List<JsonMap>> events(String galley) =>
      _list('events', Eq('galley', galley), orderBy: 'mark', then: 'seq');

  @override
  Future<JsonMap> mark(String id) => _get('marks', id);

  @override
  Future<List<JsonMap>> eventsOf(String mark) => _list('events', Eq('mark', mark), orderBy: 'seq');

  @override
  Future<JsonMap> createMark(JsonMap columns) async {
    final round = '${columns['round']}';
    final galley = await _galleyOf(round);
    final row = await _create('marks', {
      ...columns,
      'galley': galley,
      'author': session.userId,
    }, 'raising a mark');
    _galleyOfMark[_string(row, 'marks', 'id')] = galley;
    return row;
  }

  @override
  Future<void> createEvent(String mark, {required int seq, required JsonMap columns}) async {
    final galley = _galleyOfMark[mark] ??= _string(await _get('marks', mark), 'marks', 'galley');
    await _create('events', {
      ...columns,
      'mark': mark,
      'galley': galley,
      'seq': seq,
      'author': session.userId,
    }, 'adding event $seq to mark $mark');
  }

  // --- Visits -------------------------------------------------------------------------------

  /// A member's visits are a chain, each written over the one before it ('' for the first),
  /// and never changed (galley_zonai's `visits` table). The visit is the chain's head: the one
  /// no other is over. A chain with no head, or with two, is damage: the unique index on
  /// (member, over) lets no two visits follow one.
  @override
  Future<VisitRow?> visit(String member) async {
    final rows = await _list('visits', Eq('member', member));
    if (rows.isEmpty) return null;
    final followed = {for (final r in rows) _string(r, 'visits', 'over')};
    final heads = [
      for (final r in rows)
        if (!followed.contains(r['id'])) r,
    ];
    if (heads.length != 1) {
      throw Refused.damaged(
        'member $member\'s visits are not one chain: ${heads.length} are followed by none',
      );
    }
    final head = heads.single;
    return (id: _string(head, 'visits', 'id'), visit: _read('visits', head, Visit.fromJson));
  }

  /// Written over [over]'s id, so a tab that read an older visit is refused by the unique
  /// index with a 409, read as a conflict.
  @override
  Future<void> saveVisit(String member, Visit next, {VisitRow? over}) async {
    await _create('visits', {
      'member': member,
      'over': over?.id ?? '',
      'latest': next.latest,
      'before': next.before,
    }, 'keeping the visit');
  }

  // --- Requests -----------------------------------------------------------------------------

  Future<String> _galleyOf(String round) async =>
      _galleyOfRound[round] ??= _string(await _get('rounds', round), 'rounds', 'galley');

  /// Every row of [table] matching [where], in the neutral form, read page by page and in a
  /// stable order: by [orderBy] then [then], and then by `created` and `id`, so a page boundary
  /// can neither repeat a row nor skip one. Rows are only ever added, after every row before.
  Future<List<JsonMap>> _list(String table, Where where, {String? orderBy, String? then}) =>
      ZonaiRefusals.call('listing $table', () async {
        final order = [
          for (final c in {?orderBy, ?then, 'created', 'id'}) OrderByTerm(column: c),
        ];
        final rows = <JsonMap>[];
        while (true) {
          final answer = await _db.list(
            authorization: _authorization,
            body: ListBody(
              table: table,
              where: where,
              orderBy: order,
              limit: page,
              offset: rows.length,
            ),
          );
          final (items, total) = switch (answer) {
            {'items': final List<Object?> items, 'total': final int total} => (items, total),
            _ => throw Refused.damaged('the server listed $table as $answer'),
          };
          for (final item in items) {
            rows.add(_neutral(table, _map(item, table)));
          }
          if (items.length < page || rows.length >= total) return rows;
        }
      });

  Future<JsonMap> _get(String table, String id) => ZonaiRefusals.call(
    'reading $table $id',
    () async => _neutral(
      table,
      await _db.get(
        authorization: _authorization,
        body: GetBody(table: table, where: Eq('id', id)),
      ),
    ),
  );

  Future<JsonMap> _create(String table, Map<String, Object?> object, String what) =>
      ZonaiRefusals.call(
        what,
        () async => _neutral(
          table,
          await _db.create(
            authorization: _authorization,
            body: CreateBody(table: table, object: object),
          ),
        ),
      );

  static Map<String, Object?> _map(Object? item, String table) => switch (item) {
    final Map<String, Object?> m => m,
    final Map<Object?, Object?> m => m.cast(),
    _ => throw Refused.damaged('the server answered a $table row as $item'),
  };

  static JsonMap _neutral(String table, Map<String, Object?> raw) =>
      _read(table, raw, (row, _) => ZonaiRows.neutral(table, row as Map<String, Object?>));

  static T _read<T>(String table, Object? row, T Function(Object? json, String context) read) {
    try {
      return read(row, 'a $table row');
    } on FormatException catch (e) {
      throw Refused.damaged('the server\'s $table row does not read: ${e.message}');
    }
  }

  static String _string(Object? row, String table, String column) =>
      _read(table, row, (json, context) => JsonReader(json, context).string(column));
}
