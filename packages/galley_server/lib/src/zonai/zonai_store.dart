import 'dart:typed_data';

import 'package:galley_core/galley_core.dart';
import 'package:zonai_client/gen/interfaces.dart' show DbDataSource;
import 'package:zonai_client/zonai_client.dart';
import 'package:zonai_schema/zonai_schema.dart' as z show Id;

import '../grants.dart';
import '../membership.dart';
import '../sign_in.dart';
import '../store.dart';
import 'front_door_files.dart';
import 'zonai_refusals.dart';
import 'zonai_tables.dart';

/// A Galley server built on zonai (galley_zonai), as [session]'s user reads and writes it.
///
/// Each method is one or two requests of zonai's `/db`, and each request carries the
/// session's token, so the server's rules decide what it is shown and what it may write: the
/// store asks for a galley's rows and is answered those the user may see. What a request
/// does not say, the store does not decide either. It never filters a list the server
/// answered, except to the rows the method asks for.
///
/// Rows are read through [ZonaiTables]: in the neutral form [GalleyStore] documents, a row
/// that does not read refused as damage, and every refusal of the server read by
/// [ZonaiRefusals].
///
/// The rules ask of a write what the server cannot take from the session: the row's galley
/// (so who may write it is one comparison) and its author (who must be the writer). The
/// store fills both. A round's and a mark's galley are read once and kept, since neither ever
/// changes.
final class ZonaiStore implements GalleyStore {
  /// The server's rows through [db], and its bytes through [files], as [session].
  ZonaiStore(DbDataSource db, this._files, this.session)
    : _tables = ZonaiTables(db, token: session.token);

  final ZonaiTables _tables;
  final FrontDoorFiles _files;

  @override
  final Session session;

  final _galleyOfRound = <String, String>{};
  final _galleyOfMark = <String, String>{};

  // --- Members ------------------------------------------------------------------------------

  @override
  Future<List<Member>> members(String galley) async => [
    for (final row in await _tables.list('members', Eq('galley', galley))) Member.fromRow(row),
  ];

  @override
  Future<List<Member>> memberships() async => [
    for (final row in await _tables.list('members', Eq('user', session.userId)))
      Member.fromRow(row),
  ];

  /// The invites to the user's email, less those to a galley they hold a seat in: an invite
  /// is a row of its own, kept once it is taken, and a seat is what taking it made.
  @override
  Future<List<String>> invites() async {
    final (invited, seats) = await (
      _tables.list('invites', Eq('email', session.email)),
      memberships(),
    ).wait;
    final seated = {for (final m in seats) m.galley};
    return [
      for (final row in invited)
        if (ZonaiTables.string(row, 'invites', 'galley') case final g when !seated.contains(g)) g,
    ];
  }

  /// One list of `galleys`, asked by id. The server's scope answers only the galleys the user
  /// holds a seat in whose access stands (galley_zonai's `GalleysRowRules`), so a galley asked
  /// for and not answered is one they may not read. None asked for is no request.
  @override
  Future<Map<String, String>> galleyNames(List<String> galleys) async {
    if (galleys.isEmpty) return const {};
    return {
      for (final row in await _tables.list('galleys', In('id', galleys)))
        ZonaiTables.string(row, 'galleys', 'id'): ZonaiTables.string(row, 'galleys', 'name'),
    };
  }

  @override
  Future<void> invite(String galley, String email) async {
    await _tables.create('invites', {'galley': galley, 'email': email}, 'inviting $email');
  }

  @override
  Future<Member> setRevoked(String member, {required bool revoked}) async {
    final row = await _tables.update('members', Eq('id', member), [
      Update.column('revoked', UpdateValue.literal(revoked)),
    ], '${revoked ? 'revoking' : 'restoring'} member $member');
    return Member.fromRow(row);
  }

  /// The galley and its owner's seat are one batch, which lands whole or not at all. The
  /// galley's id is chosen here, as zonai keeps an id it is sent, so the seat can name it.
  @override
  Future<String> createGalley(String name, {required String alias}) async {
    final id = z.Id.generate('ga');
    await _tables.batch([
      BatchOperation.create(
        CreateBody(table: 'galleys', object: {'id': id, 'name': name, 'owner': session.userId}),
      ),
      BatchOperation.create(
        CreateBody(table: 'members', object: _seat(id, MemberRole.owner, alias)),
      ),
    ], 'making galley $name');
    return id;
  }

  @override
  Future<Member> join(String galley, {required String alias}) async => Member.fromRow(
    await _tables.create('members', _seat(galley, MemberRole.reviewer, alias), 'joining $galley'),
  );

  Map<String, Object?> _seat(String galley, MemberRole role, String alias) => {
    'galley': galley,
    'user': session.userId,
    'role': role.name,
    'alias': alias,
    'revoked': false,
  };

  // --- Grants -------------------------------------------------------------------------------

  /// Every row is asked for as those whose `who` is not empty, which is every row (the server's
  /// hook refuses a grant to nothing): zonai_client has no filter for all.
  @override
  Future<List<Grant>> grants() async => [
    for (final row in await _tables.list('grants', const NotIn('who', ['']))) Grant.fromRow(row),
  ];

  /// `by` is the user's email, which the server's rule checks against their row: an admin
  /// reads the list, and cannot read another user's row to name who gave a grant.
  @override
  Future<Grant> grant(String who, GrantRole role) async => Grant.fromRow(
    await _tables.create('grants', {
      'who': who,
      'role': role.name,
      'by': session.email,
      'revoked': false,
    }, 'granting $who'),
  );

  @override
  Future<Grant> revokeGrant(String id) async => Grant.fromRow(
    await _tables.update('grants', Eq('id', id), [
      Update.column('revoked', UpdateValue.literal(true)),
    ], 'revoking grant $id'),
  );

  // --- Rounds -------------------------------------------------------------------------------

  /// A round is finished when it has a `finishes` row, which holds its placements: the two are
  /// read together and joined here.
  @override
  Future<List<RoundRow>> rounds(String galley, {bool unfinished = false}) async {
    final (rounds, finishes) = await (
      _tables.list('rounds', Eq('galley', galley), orderBy: 'number'),
      _tables.list('finishes', Eq('galley', galley)),
    ).wait;
    final finishOf = {for (final f in finishes) ZonaiTables.string(f, 'finishes', 'round'): f};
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
    final row = await _tables.create('rounds', {
      'galley': galley,
      'number': number,
      'frames': frames,
      'manifest': [for (final f in manifest) f.toJson()],
    }, 'pushing round $number');
    final id = ZonaiTables.string(row, 'rounds', 'id');
    _galleyOfRound[id] = galley;
    return id;
  }

  @override
  Future<List<RoundFile>> files(String round) async => [
    for (final row in await _tables.list('files', Eq('round', round), orderBy: 'path'))
      ZonaiTables.read('files', row, RoundFile.fromJson),
  ];

  /// A refusal partway leaves the rows before it, which a resumed push sees and does not
  /// write again (RoundPush).
  @override
  Future<void> addFiles(String round, List<RoundFile> files) async {
    final galley = await _galleyOf(round);
    await _tables.createMany(
      'files',
      [
        for (final file in files) {'round': round, 'galley': galley, ...file.toJson()},
      ],
      'adding files',
      naming: (row) => row['path']! as String,
    );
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
    await _tables.create('finishes', {
      'round': round,
      'galley': await _galleyOf(round),
      'placements': placements.toJson(),
    }, 'finishing round $round');
  }

  // --- Marks --------------------------------------------------------------------------------

  @override
  Future<List<JsonMap>> marks(String galley) => _tables.list('marks', Eq('galley', galley));

  @override
  Future<List<JsonMap>> events(String galley) =>
      _tables.list('events', Eq('galley', galley), orderBy: 'mark', then: 'seq');

  @override
  Future<JsonMap> mark(String id) => _tables.get('marks', id);

  @override
  Future<List<JsonMap>> eventsOf(String mark) =>
      _tables.list('events', Eq('mark', mark), orderBy: 'seq');

  @override
  Future<JsonMap> createMark(JsonMap columns) async {
    final round = '${columns['round']}';
    final galley = await _galleyOf(round);
    final row = await _tables.create('marks', {
      ...columns,
      'galley': galley,
      'author': session.userId,
    }, 'raising a mark');
    _galleyOfMark[ZonaiTables.string(row, 'marks', 'id')] = galley;
    return row;
  }

  @override
  Future<void> createEvent(String mark, {required int seq, required JsonMap columns}) async {
    final galley = _galleyOfMark[mark] ??= ZonaiTables.string(
      await _tables.get('marks', mark),
      'marks',
      'galley',
    );
    await _tables.create('events', {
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
    final rows = await _tables.list('visits', Eq('member', member));
    if (rows.isEmpty) return null;
    final followed = {for (final r in rows) ZonaiTables.string(r, 'visits', 'over')};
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
    return (
      id: ZonaiTables.string(head, 'visits', 'id'),
      visit: ZonaiTables.read('visits', head, Visit.fromJson),
    );
  }

  /// Written over [over]'s id, so a tab that read an older visit is refused by the unique
  /// index with a 409, read as a conflict.
  @override
  Future<void> saveVisit(String member, Visit next, {VisitRow? over}) async {
    await _tables.create('visits', {
      'member': member,
      'over': over?.id ?? '',
      'latest': next.latest,
      'before': next.before,
    }, 'keeping the visit');
  }

  // --- Places tried -------------------------------------------------------------------------

  @override
  Future<List<JsonMap>> tries(String galley) => _tables.list('tries', Eq('galley', galley));

  /// The galley is written beside the round, as for a mark, so the table's rules scope it to
  /// the galley's members. A second try of a place is refused by the unique index on (round,
  /// screen, place, author) with a 409, read as a conflict.
  @override
  Future<void> createTried(JsonMap columns) async {
    await _tables.create('tries', {
      ...columns,
      'galley': await _galleyOf('${columns['round']}'),
      'author': session.userId,
    }, 'keeping a place tried');
  }

  @override
  Future<List<JsonMap>> verdicts(String galley) => _tables.list('verdicts', Eq('galley', galley));

  /// The galley is written beside the round, as for a mark, so the table's rules scope it to
  /// the galley's members. The row comes back with the server's `created`, the verdict's time.
  @override
  Future<JsonMap> createVerdict(JsonMap columns) async => _tables.create('verdicts', {
    ...columns,
    'galley': await _galleyOf('${columns['round']}'),
    'author': session.userId,
  }, 'giving a verdict');

  // --- Requests -----------------------------------------------------------------------------

  Future<String> _galleyOf(String round) async => _galleyOfRound[round] ??= ZonaiTables.string(
    await _tables.get('rounds', round),
    'rounds',
    'galley',
  );
}
