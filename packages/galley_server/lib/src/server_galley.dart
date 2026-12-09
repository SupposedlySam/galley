import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:galley_core/galley_core.dart';

import 'file_cache.dart';
import 'membership.dart';
import 'rows.dart';
import 'sign_in.dart';
import 'store.dart';

/// A [Galley] kept on a Galley server (docs/DESIGN.md D19), read and written through [store]
/// as its user, who must be one of the galley's members.
///
/// The server judges every write (its hooks call the judge), so this checks only what gives a
/// better answer before a request is sent: the widget a mark is pinned to, which the server
/// cannot see without reading the round's trees. Everything else is the server's word, passed
/// on as a [Refused].
final class ServerGalley implements Galley {
  /// The galley [galleyId] in [store]. [now] is the clock an event is built with before it is
  /// sent; the server stores its own time instead (D13). [cache], when given, keeps the files
  /// read for the readers after this one, and is asked before the server.
  ServerGalley(this.store, {required this.galleyId, DateTime Function()? now, this.cache})
    : _now = now ?? DateTime.now;

  /// What the server keeps, as the user signed in.
  final GalleyStore store;

  /// The galley's record id.
  final String galleyId;

  /// Where files read are kept beyond this galley's life, or null when nowhere is.
  final FileCache? cache;

  /// Who is signed in.
  Session get session => store.session;

  final DateTime Function() _now;

  /// How many of a round's files are fetched at once while it is read. Enough to hide the
  /// latency of one request behind the others; few enough not to meet the rate limiter.
  static const fetchesAtOnce = 8;

  final _rounds = <int, RoundRow>{};

  /// Every file read so far, by its SHA-256, once it has been checked against it: for the whole
  /// galley, not one round. A file is named by its hash, so two rounds listing the same hash
  /// list the same bytes, and one fetch serves both.
  ///
  /// Observed: on the first adopting app, `galley status` took 92 s on a galley of 17 rounds of
  /// about 900 frames. It reads the newest round whole and the round it compares it with, and
  /// each round's reader fetched every record and tree again, though all but a dozen frames
  /// were the same files. Rejected: a cache per round, as it was, which fetches them again for
  /// every round read; and keeping a failed fetch, which would answer every later read with a
  /// failure that may have been the network's for a moment.
  ///
  /// It grows with the distinct files read, which a reader holding the rounds it read holds
  /// parsed anyway.
  final _verified = <String, Future<Uint8List>>{};

  /// The bytes named [sha256], fetched once and checked against it. [mismatch] says, given the
  /// SHA-256 the bytes have instead, which file of which round they were read for.
  Future<Uint8List> _bytes(String sha256, String Function(String actual) mismatch) {
    if (_verified[sha256] case final known?) return known;
    final fetched = () async {
      if (await _cached(sha256) case final kept?) return kept;
      final bytes = await store.bytes(sha256);
      final actual = '${crypto.sha256.convert(bytes)}';
      if (actual != sha256) throw Refused.damaged(mismatch(actual));
      await _keep(sha256, bytes);
      return bytes;
    }();
    unawaited(
      fetched.then<void>(
        (_) {},
        onError: (Object _) {
          if (identical(_verified[sha256], fetched)) _verified.remove(sha256);
        },
      ),
    );
    return _verified[sha256] = fetched;
  }

  /// The bytes [cache] keeps for [sha256], when they hash to it; else null, and the file is
  /// fetched. Bytes that do not are not the file, whatever damaged them, and the server's are
  /// read instead: a cache is never the reason a read is refused, nor a cache that throws.
  Future<Uint8List?> _cached(String sha256) async {
    final Uint8List? kept;
    try {
      kept = await cache?.read(sha256);
    } on Exception {
      return null;
    }
    if (kept == null || '${crypto.sha256.convert(kept)}' != sha256) return null;
    return kept;
  }

  /// Keeps [bytes], checked against [sha256], in [cache]. A cache that throws costs the next
  /// reader a fetch, and not this one its read.
  Future<void> _keep(String sha256, Uint8List bytes) async {
    try {
      await cache?.write(sha256, bytes);
    } on Exception {
      // Not kept: the next reader fetches it from the server, as before there was a cache.
    }
  }

  @override
  Future<List<int>> rounds() async => [for (final r in await _finishedRounds()) r.number];

  @override
  Future<StoredRound> round(int n) async {
    final reader = _ServerRoundFiles(_bytes, await _round(n));
    await reader.prefetch();
    return StoredRound.read(reader);
  }

  /// One file fetched, not the round's every file as [round] prefetches them.
  @override
  Future<RoundFeature?> feature(int n) async =>
      StoredRound.readFeature(_ServerRoundFiles(_bytes, await _round(n)));

  /// Where the file at [path] in round [n] is fetched from, by its SHA-256, with the user's
  /// token in a header (D19). The round must have been read by [round] first: its manifest is
  /// what names the file's SHA-256.
  @override
  FileAt file(int n, String path) {
    final round = _rounds[n];
    if (round == null) {
      throw Refused.conflict('round $n has not been read yet: read it before naming its files');
    }
    final listed = round.manifest.where((f) => f.path == path).firstOrNull;
    if (listed == null) throw Refused.conflict('round $n has no file $path');
    return store.fileAt(listed.sha256);
  }

  /// The file at [path] in round [n]: its SHA-256, as the round's manifest lists it, and its
  /// bytes, checked against it and kept in [cache] as every file read is.
  ///
  /// For a command that hands an agent a file to open: [file]'s URL needs the user's token,
  /// which an agent reading an image does not send. Unlike [file], it reads the round's row
  /// itself, so the round need not have been read whole first.
  Future<({String sha256, Uint8List bytes})> fileBytes(int n, String path) async {
    final round = await _round(n);
    final listed = round.manifest.where((f) => f.path == path).firstOrNull;
    if (listed == null) throw Refused.missing('round $n has no file $path');
    final bytes = await _bytes(
      listed.sha256,
      (actual) =>
          'round $n\'s $path is not the file its manifest lists: its SHA-256 is $actual, and the '
          'manifest says ${listed.sha256}',
    );
    return (sha256: listed.sha256, bytes: bytes);
  }

  @override
  Future<GalleyMarks> marks() async {
    final (:marks, :damaged, rounds: finished) = await _everything();
    final known = {for (final m in marks.values) m.mark.id: m.mark};
    final unread = {for (final d in damaged) d.id};
    final placements = <int, Placements>{
      for (final r in finished.reversed)
        if (r.placements != null) r.number: _placements(r, known, unread),
    };
    final placed = <PlacedMark>[];
    final alsoDamaged = <DamagedMark>[];
    for (final m in marks.values) {
      try {
        placed.add(_lastPlaced(m, finished, placements));
      } on Refused catch (e) {
        if (e.kind != RefusalKind.damaged) rethrow;
        alsoDamaged.add(DamagedMark(m.mark.id, e.message));
      }
    }
    return GalleyMarks(placed, damaged: [...damaged, ...alsoDamaged]);
  }

  @override
  Future<({Mark mark, WidgetNode node, int round})> raise({
    required FrameKey frame,
    required PinTarget target,
    required String note,
    required String by,
  }) async {
    final members = await _members();
    final aliases = _aliasesOf(members);
    final mine = _mine(members).alias;
    if (by != mine) {
      throw Refused.invalid('${session.email} raises marks in this galley as $mine, not $by');
    }
    final finished = await _finishedRounds();
    if (finished.isEmpty) throw const Refused.conflict('the galley has no finished round yet');
    final newest = finished.last;
    final stored = await round(newest.number);
    final (:node, :pin) = raiseTarget(
      stored.round,
      newest.number,
      frame: frame,
      target: target,
      note: note,
      by: by,
    );
    final row = await store.createMark({
      'round': newest.id,
      'frame': '$frame',
      'anchor': Anchor.of(node).toJson(),
      'pin': pin.toJson(),
      'note': note,
    });
    final mark = _markOf(row, const [], aliases);
    return (mark: mark, node: node, round: newest.number);
  }

  /// The event is sent as the mark's next, by the `seq` its history was read at, and the server
  /// takes its author and time; [event] is built with this machine's clock only to be sent.
  ///
  /// Not retried: of two events sent to one mark at once, the server takes the first and
  /// refuses the second, whose `seq` is no longer next (its writes are one at a time, D19). The
  /// second was meant for a history that has changed, so the refusal is the answer the user
  /// should see, and they act again on what they now read.
  @override
  Future<Mark> record(String id, MarkEvent Function(DateTime at) event) async {
    final e = event(_now().toUtc());
    if (eventRefusal(e) case final why?) throw Refused.invalid(why);
    if (e is Repinned) {
      // Judged here for the reviewer's sake, in the words the CLI uses; the server's judge
      // judges it again, since a client can be any program (DESIGN D24).
      final newest = (await _finishedRounds()).lastOrNull;
      final frames = newest == null ? const <FrameKey>[] : _frameKeys(newest);
      if (repinRefusal(e, newest: newest?.number, frames: frames) case final why?) {
        throw Refused.invalid(why);
      }
    }
    final before = await store.eventsOf(id);
    await store.createEvent(id, seq: before.length + 1, columns: eventRow(e));
    final (row, events, members) = (store.mark(id), store.eventsOf(id), _members());
    await Future.wait([row, events, members]);
    return _markOf(await row, await events, _aliasesOf(await members));
  }

  /// [by] must be the member's alias, as for [raise]. The visit is kept in the member's own
  /// `visits` row, which only they read, and the server judges it with [visitTo] (D17).
  ///
  /// A write refused because the row changed since it was read (the same member, in another
  /// tab) is read and sent again, once.
  @override
  Future<int?> opened(int n, {required String by}) async {
    final mine = _mine(await _members());
    if (by != mine.alias) {
      throw Refused.invalid(
        '${session.email} opens rounds in this galley as ${mine.alias}, not $by',
      );
    }
    await _round(n);
    return _visit(n, mine, again: true);
  }

  Future<int?> _visit(int n, Member mine, {required bool again}) async {
    final kept = await store.visit(mine.id);
    final next = visitTo(n, kept?.visit);
    if (next == kept?.visit) return next.before;
    try {
      await store.saveVisit(mine.id, next, over: kept);
    } on Refused catch (e) {
      if (!again || e.kind != RefusalKind.conflict) rethrow;
      return _visit(n, mine, again: false);
    }
    return next.before;
  }

  /// [Tried.by] must be the member's alias, as for [raise]. The round must be a finished one
  /// with the frame, and the place no longer than [maxTriedLength]: checked here for the
  /// answer, and judged again by the server, whose unique index keeps the place once
  /// (DESIGN D22).
  ///
  /// A second try of a place the member has is refused by that index as a conflict, and is
  /// what this galley promises: kept once, not an error. The conflict is taken for that only
  /// when the place is then read back as kept; any other conflict is passed on.
  @override
  Future<void> tried(Tried tried) async {
    final mine = _mine(await _members()).alias;
    if (tried.by != mine) {
      throw Refused.invalid(
        '${session.email} tries places in this galley as $mine, not ${tried.by}',
      );
    }
    final round = await _round(tried.round);
    if (triedRefusal(tried, _frameKeys(round)) case final why?) throw Refused.invalid(why);
    try {
      await store.createTried(triedRow(tried, round: round.id));
    } on Refused catch (e) {
      if (e.kind != RefusalKind.conflict || !(await tries()).any(tried.samePlace)) rethrow;
    }
  }

  /// Read whole or refused: a row that does not read is damage on the server, and is named
  /// rather than left out, since a place left out would read as one nobody tried.
  @override
  Future<List<Tried>> tries() async {
    final membersOf = _members();
    final finishedOf = _finishedRounds();
    final rowsOf = store.tries(galleyId);
    // Future.wait, not the record's `.wait`, for the reason in [_everything].
    await Future.wait([membersOf, finishedOf, rowsOf]);
    final (members, finished, rows) = (await membersOf, await finishedOf, await rowsOf);
    // No rows is nothing only for a member.
    _mine(members);
    final aliases = _aliasesOf(members);
    final numberOf = {for (final r in finished) r.id: r.number};
    return [for (final row in rows) _triedOf(row, numberOf, aliases)];
  }

  /// [by] must be the member's alias, as for [raise], and the member a reviewer: the owner
  /// pushes the rounds, and an approval is somebody else's word on them. Refused as
  /// [verdictRefusal] says, with the rounds' features read here ([featureOfRound]), checked here
  /// for the answer and judged again by the server, which does not know them: as a
  /// conflict when a newer round was pushed since the reviewer read theirs, which reading again
  /// mends. The verdict returned has the server's time.
  ///
  /// [via] is refused: a server has no column for it, and a verdict that dropped it would say
  /// the reviewer typed it themselves (DESIGN D50, Not done).
  @override
  Future<RoundVerdict> giveVerdict({
    required int round,
    required VerdictKind kind,
    required String by,
    String? note,
    String? via,
  }) async {
    if (via != null && via.trim().isNotEmpty) {
      throw const Refused.invalid(
        'a galley on a server does not record which agent gave a verdict yet; give it without '
        '--via',
      );
    }
    final members = await _members();
    final mine = _mine(members);
    if (by != mine.alias) {
      throw Refused.invalid(
        '${session.email} gives verdicts in this galley as ${mine.alias}, not $by',
      );
    }
    if (mine.role != MemberRole.reviewer) {
      throw const Refused.invalid('only a reviewer of the galley gives a verdict on a round');
    }
    final RoundVerdict verdict;
    try {
      verdict = RoundVerdict(round: round, kind: kind, by: by, at: _now().toUtc(), note: note);
    } on ArgumentError catch (e) {
      throw Refused.invalid('a verdict ${e.message}');
    }
    final finished = await _finishedRounds();
    final newest = finished.lastOrNull;
    final of = await featureOfRound(round, [for (final r in finished) r.number], feature);
    if (verdictRefusal(verdict, newest: newest?.number, feature: of) case final why?) {
      throw round < (newest?.number ?? 0) ? Refused.conflict(why) : Refused.invalid(why);
    }
    // The round the verdict is on, which since D40 need not be the newest.
    final on = finished.singleWhere((r) => r.number == round);
    final row = await store.createVerdict(verdictRow(verdict, round: on.id));
    return _verdictOf(row, {on.id: on.number}, _aliasesOf(members));
  }

  /// Read whole or refused, as [tries] is: a verdict left out would change which rounds read
  /// as approved.
  @override
  Future<List<RoundVerdict>> verdicts() async {
    final membersOf = _members();
    final finishedOf = _finishedRounds();
    final rowsOf = store.verdicts(galleyId);
    // Future.wait, not the record's `.wait`, for the reason in [_everything].
    await Future.wait([membersOf, finishedOf, rowsOf]);
    final (members, finished, rows) = (await membersOf, await finishedOf, await rowsOf);
    // No rows is nothing only for a member.
    _mine(members);
    final aliases = _aliasesOf(members);
    final numberOf = {for (final r in finished) r.id: r.number};
    return [for (final row in rows) _verdictOf(row, numberOf, aliases)];
  }

  /// The members who may give a verdict now (DESIGN D36): reviewers, not revoked. The owner
  /// is not one, as only a reviewer gives a verdict; nor is a revoked reviewer, whose verdicts
  /// stay but who is waited on by nobody. Someone invited who has not joined is not a member
  /// yet, and is not listed.
  @override
  Future<Recorded<List<String>>> reviewers() async {
    final members = await _members();
    // As for the rounds: the list is the galley's only for a member.
    _mine(members);
    return Known(
      [
        for (final m in members)
          if (m.role == MemberRole.reviewer && !m.revoked) m.alias,
      ]..sort(),
    );
  }

  /// A `verdicts` row as the core's [RoundVerdict], its round read as its number, its author
  /// as their alias, and its time as the server's `created`.
  static RoundVerdict _verdictOf(
    JsonMap row,
    Map<String, int> numberOf,
    Map<String, String> aliases,
  ) {
    final context = 'the server\'s verdict ${row['id']}';
    try {
      final r = JsonReader(row, context);
      return verdictOfRow(
        row,
        round:
            numberOf[row['round']] ??
            (throw FormatException('$context: round ${row['round']} is not finished')),
        by:
            aliases[row['author']] ??
            (throw FormatException('$context: ${row['author']} is not a member')),
        at: r.string('created'),
        context: context,
      );
    } on FormatException catch (e) {
      throw Refused.damaged(e.message);
    }
  }

  /// A `tries` row as the core's [Tried], its round read as its number and its author as
  /// their alias.
  static Tried _triedOf(JsonMap row, Map<String, int> numberOf, Map<String, String> aliases) {
    final context = 'the server\'s place tried ${row['id']}';
    try {
      return triedOfRow(
        row,
        round:
            numberOf[row['round']] ??
            (throw FormatException('$context: round ${row['round']} is not finished')),
        by:
            aliases[row['author']] ??
            (throw FormatException('$context: ${row['author']} is not a member')),
        context: context,
      );
    } on FormatException catch (e) {
      throw Refused.damaged(e.message);
    }
  }

  /// [round]'s frame keys, read as the core reads them. The server judged each as it landed,
  /// so one that does not read is damage.
  static List<FrameKey> _frameKeys(RoundRow round) {
    try {
      return [for (final f in round.frames) FrameKey.parse(f)];
    } on FormatException catch (e) {
      throw Refused.damaged(
        'the server\'s round ${round.number} lists a frame that does not '
        'read: ${e.message}',
      );
    }
  }

  // --- Reading -------------------------------------------------------------------------------

  Future<List<RoundRow>> _finishedRounds() async {
    final rounds = await store.rounds(galleyId);
    // No rounds is also what the server lists for someone who may not read them (a view
    // filters; it does not refuse). It is said to be nothing only for a member.
    if (rounds.isEmpty) _mine(await _members());
    for (final r in rounds) {
      _rounds[r.number] = r;
    }
    return rounds;
  }

  Future<RoundRow> _round(int n) async {
    if (_rounds[n] case final known?) return known;
    await _finishedRounds();
    if (_rounds[n] case final read?) return read;
    throw Refused.missing('the galley has no finished round $n');
  }

  /// Every mark of the galley with its events, the marks that do not read, and the finished
  /// rounds.
  Future<({Map<String, _MarkRows> marks, List<DamagedMark> damaged, List<RoundRow> rounds})>
  _everything() async {
    final membersOf = _members();
    final finishedOf = _finishedRounds();
    final marksOf = store.marks(galleyId);
    final eventsOf = store.events(galleyId);
    // The four at once, through Future.wait: the record's `.wait` would hand a refusal on as a
    // ParallelWaitError, which nothing upstream reads (measured: a 401 on any one list did).
    // Future.wait throws the first error as it is and handles the rest.
    await Future.wait([membersOf, finishedOf, marksOf, eventsOf]);
    final (members, finished, marks, events) = (
      await membersOf,
      await finishedOf,
      await marksOf,
      await eventsOf,
    );
    // As for the rounds: no marks is nothing only for a member.
    _mine(members);
    final aliases = _aliasesOf(members);
    final eventsByMark = <String, List<JsonMap>>{};
    for (final e in events) {
      (eventsByMark[JsonReader(e, 'an event').string('mark')] ??= []).add(e);
    }
    final numberOf = {for (final r in finished) r.id: r.number};
    final read = <String, _MarkRows>{};
    final damaged = <DamagedMark>[];
    for (final row in marks) {
      // A row with no id cannot be named, so it is not a damaged mark but a damaged list, and
      // refused as one.
      final id = JsonReader(row, 'a mark').string('id');
      try {
        read[id] = _MarkRows(
          _markOf(row, eventsByMark[id] ?? const [], aliases),
          numberOf[row['round']],
        );
      } on Refused catch (e) {
        if (e.kind != RefusalKind.damaged) rethrow;
        damaged.add(DamagedMark(id, e.message));
      }
    }
    return (marks: read, damaged: damaged, rounds: finished);
  }

  /// The galley's members, as the signed-in user may list them: every one, revoked ones too,
  /// for a member; only their own membership for one who was revoked.
  Future<List<Member>> _members() => store.members(galleyId);

  /// Each member's alias by user id: the `by` of everything they wrote. A revoked member is
  /// listed too, so what they wrote still says who wrote it.
  static Map<String, String> _aliasesOf(List<Member> members) => {
    for (final m in members) m.user: m.alias,
  };

  /// The signed-in user's membership, refused when they have none or it was revoked: what the
  /// server lists them then is empty, and must not be read as an empty galley.
  Member _mine(List<Member> members) {
    final mine = members.where((m) => m.user == session.userId).firstOrNull;
    if (mine == null) throw Refused.missing('${session.email} is not a member of this galley');
    if (mine.revoked) {
      throw Refused.missing(
        '${session.email}\'s access to this galley was revoked by its owner; what they wrote '
        'is kept',
      );
    }
    return mine;
  }

  /// A mark row and its event rows as the core's [Mark], through the reader the server's
  /// judge uses (`markOfRow`), with each author read as their alias and `at` as the server's time.
  Mark _markOf(JsonMap row, List<JsonMap> events, Map<String, String> aliases) {
    final id = '${row['id']}';
    final List<JsonMap> signed;
    try {
      signed = signedRows([row, ...events], aliases);
    } on FormatException catch (e) {
      // Its own message, unwrapped: it is what the reviewer is told about the mark.
      throw Refused.damaged(e.message);
    }
    try {
      return markOfRow(signed.first, signed.sublist(1), 'mark $id');
    } on FormatException catch (e) {
      throw Refused.damaged('the server\'s mark $id does not read: ${e.message}');
    }
  }

  /// [round]'s placements of [marks]. Those of a mark in [unread] are left out: a placement is
  /// read with its mark, and that mark is listed as damaged already, so its placement would
  /// only refuse every other one of the round. A placement of a mark that is in neither is
  /// still refused: the round names a mark the galley does not have.
  Placements _placements(RoundRow round, Map<String, Mark> marks, Set<String> unread) {
    final json = switch (round.placements) {
      final Map<String, Object?> map && {'placements': final List<Object?> all}
          when unread.isNotEmpty =>
        {
          ...map,
          'placements': [
            for (final c in all)
              if (!(c is Map && unread.contains(c['mark']))) c,
          ],
        },
      final other => other,
    };
    try {
      return Placements.fromJson(json, 'round ${round.number}.placements', (id) => marks[id]);
    } on FormatException catch (e) {
      throw Refused.damaged('round ${round.number}\'s placements do not read: ${e.message}');
    }
  }

  /// Where [m] was last placed: the newest finished round whose placements carry it, else the
  /// round it was raised on, as Raised; or where it was pinned again since ([placedNow]). A mark
  /// with neither was raised on a round that is not finished, which the server refuses; it is
  /// read as damage, not hidden.
  PlacedMark _lastPlaced(_MarkRows m, List<RoundRow> finished, Map<int, Placements> placements) {
    for (final r in finished.reversed) {
      if (placements[r.number]?.of(m.mark.id) case final carried?) {
        return placedNow(PlacedMark(r.number, carried, raisedIn: m.round));
      }
    }
    final raisedOn = m.round;
    if (raisedOn == null) {
      throw Refused.damaged('mark ${m.mark.id} was raised on a round that is not finished');
    }
    return placedNow(PlacedMark(raisedOn, Carried.raised(m.mark), raisedIn: raisedOn));
  }
}

final class _MarkRows {
  _MarkRows(this.mark, this.round);
  final Mark mark;

  /// The finished round it was raised on, or null when that round is not finished.
  final int? round;
}

/// One round's files on the server, each fetched by the SHA-256 its manifest lists, and checked
/// against it as it is read: the server names a file by its hash, and a reader does not take
/// that on trust.
final class _ServerRoundFiles implements RoundFiles {
  _ServerRoundFiles(this._fetch, this._round)
    : _listed = {for (final f in _round.manifest) f.path: f};

  /// [ServerGalley._bytes]: fetched once for the galley, and checked.
  final Future<Uint8List> Function(String sha256, String Function(String actual) mismatch) _fetch;
  final RoundRow _round;
  final Map<String, RoundFile> _listed;

  /// Fetches every JSON file of the round, [ServerGalley.fetchesAtOnce] at a time.
  /// [StoredRound.read] asks for them one after another, which over HTTP is one round trip per
  /// frame, twice: about 600 for the first adopting app's round.
  Future<void> prefetch() async {
    final paths = [
      for (final p in _listed.keys)
        if (p.endsWith('.json')) p,
    ];
    var next = 0;
    Future<void> worker() async {
      while (next < paths.length) {
        await _bytes(paths[next++]);
      }
    }

    // Future.wait, not `.wait`: the record extension wraps a failure in a ParallelWaitError,
    // and the caller is owed the Refused that says which file is wrong.
    await Future.wait([for (var i = 0; i < ServerGalley.fetchesAtOnce; i++) worker()]);
  }

  @override
  Future<Object?> json(String path) async {
    if (!_listed.containsKey(path)) throw RoundFileMissing(path);
    final bytes = await _bytes(path);
    return jsonDecode(utf8.decode(bytes));
  }

  Future<Uint8List> _bytes(String path) {
    final listed = _listed[path]!;
    return _fetch(
      listed.sha256,
      (actual) =>
          'round ${_round.number}\'s $path is not the file its manifest lists: its SHA-256 is '
          '$actual, and the manifest says ${listed.sha256}',
    );
  }
}
