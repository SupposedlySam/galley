/// galley_server's client of zonai ([ZonaiConnection]: its [GalleyAuth] and [GalleyStore]),
/// asked of Galley's zonai project served as it ships.
///
/// served_test asks the server's rules through raw requests. This asks the client the CLI and
/// the canvas use: whether what it sends is what the rules ask for (a row's galley and author,
/// a visit over the one before), and whether what zonai answers reads (a row as SQLite holds
/// it, `revoked` as 0 or 1 and JSON as text, in a create's answer as well as a list's). Both
/// can only be learned from the server: a mock answers what its author believed.
///
/// The tests run in order and share the server, as served_test's do. Bytes are not asked:
/// they are the front door's (`/files/`), which zonai does not serve.
@Timeout(Duration(minutes: 5))
library;

import 'package:galley_core/galley_core.dart';
import 'package:galley_server/galley_server.dart';
import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import 'support/zonai_server.dart';

const ownerEmail = 'owner@example.com';
const raeEmail = 'rae@example.com';
const strangerEmail = 'stranger@example.com';

final frame = '${FrameKey({'screen': 'home', 'device': 'pixel7'})}';
final sha = 'b' * 64;
final manifest = [RoundFile(path: 'index.json', sha256: sha, size: 10)];

/// zonai caches a reader's scope for 5 seconds (served_test's `scopeCacheExpires`).
Future<void> scopeCacheExpires() => Future<void>.delayed(const Duration(milliseconds: 5500));

Matcher refused(RefusalKind kind, [Object? message = anything]) =>
    isA<Refused>().having((r) => r.kind, 'kind', kind).having((r) => r.message, 'message', message);

void main() {
  late ZonaiServer server;
  late ZonaiConnection zonai;
  late Session owner, rae;
  late GalleyStore asOwner, asRae;
  late String galley, round1, round2, mark;
  late Member raeSeat;

  /// Signs [email] in as a person does: a code asked for, read from the mail, and given back.
  Future<Session> signIn(String email) async {
    final seen = server.sink.messages.length;
    await zonai.auth.sendCode(email);
    final mail = await server.sink.next(email, seen: seen);
    return zonai.auth.signIn(email, mail.code);
  }

  /// Every status the server answered, under the connection's retries.
  final statuses = _Statuses(http.Client());

  setUpAll(() async {
    server = await ZonaiServer.start(owners: [ownerEmail]);
    zonai = ZonaiConnection(server.url, client: statuses);
  });

  tearDownAll(() async {
    zonai.close();
    await server.stop();
  });

  tearDown(() => printOnFailure(server.log));

  group('signing in', () {
    test('an owner is mailed a code, and a wrong one is the code\'s fault', () async {
      final seen = server.sink.messages.length;
      await zonai.auth.sendCode(ownerEmail);
      final mail = await server.sink.next(ownerEmail, seen: seen);
      final wrong = mail.code == '000000' ? '111111' : '000000';
      await expectLater(
        zonai.auth.signIn(ownerEmail, wrong),
        throwsA(refused(RefusalKind.invalid, contains('ask for another'))),
      );
      owner = await zonai.auth.signIn(ownerEmail, mail.code);
      expect(owner.email, ownerEmail);
      expect([owner.userId, owner.token], everyElement(isNotEmpty));
      asOwner = zonai.as(owner);
    });

    test('a stranger is told a code was sent, as an invited one is, and is mailed none', () async {
      // Completes, as the owner's did: the decline is Galley's own, and is not passed on.
      await zonai.auth.sendCode(strangerEmail);
      await Future<void>.delayed(const Duration(seconds: 1));
      expect(server.sink.countTo(strangerEmail), 0);
      // The population the absence is of.
      expect(server.sink.countTo(ownerEmail), 1);
    });
  });

  group('a galley', () {
    test('is made with its owner\'s seat, which reads back', () async {
      galley = await asOwner.createGalley('Notes', alias: 'Owner');
      await scopeCacheExpires();
      final seats = await asOwner.members(galley);
      expect(
        [for (final m in seats) (m.galley, m.user, m.alias, m.role, m.revoked)],
        [(galley, owner.userId, 'Owner', MemberRole.owner, false)],
      );
      expect([for (final m in await asOwner.memberships()) m.galley], [galley]);
    });

    test('invites by email, once, and the invite is the invited one\'s to see', () async {
      await asOwner.invite(galley, raeEmail);
      await expectLater(
        asOwner.invite(galley, raeEmail),
        throwsA(refused(RefusalKind.conflict)),
        reason: 'the unique index on (galley, email): a 409',
      );
      await expectLater(
        asOwner.invite(galley, 'Rae@Example.com'),
        throwsA(refused(RefusalKind.invalid, contains('lower case'))),
        reason: 'a hook\'s refusal: a 400',
      );
      rae = await signIn(raeEmail);
      asRae = zonai.as(rae);
      expect(await asRae.invites(), [galley]);
      expect(await asRae.memberships(), isEmpty);
    });

    test('is joined by the invited, whose invite is then taken', () async {
      raeSeat = await asRae.join(galley, alias: 'Rae');
      // Read from the create's answer: the row as SQLite holds it, `revoked` a 0.
      expect(
        (raeSeat.galley, raeSeat.user, raeSeat.role, raeSeat.revoked),
        (galley, rae.userId, MemberRole.reviewer, false),
      );
      expect(await asRae.invites(), isEmpty);
      await scopeCacheExpires();
      expect({for (final m in await asRae.members(galley)) m.alias}, {'Owner', 'Rae'});
    });

    test('is not shown to one who is not in it', () async {
      // The control first: rae reads the galley's seats, so the store does ask for them.
      expect(await asRae.members(galley), hasLength(2));
      const stranger = Session(userId: 'nobody', email: strangerEmail, token: 'not-a-token');
      await expectLater(
        zonai.as(stranger).members(galley),
        throwsA(refused(RefusalKind.environment, contains(SignIn.ranOut))),
      );
    });
  });

  group('a round', () {
    test('is pushed, filed and hidden from reviewers until finished', () async {
      round1 = await asOwner.createRound(galley, number: 1, frames: [frame], manifest: manifest);
      expect(await asOwner.files(round1), isEmpty);
      await asOwner.addFiles(round1, [manifest.single]);
      expect(await asOwner.files(round1), manifest);

      // Records hold lists, which are not equal by value: each field is its own expectation.
      final pushed = (await asOwner.rounds(galley, unfinished: true)).single;
      expect(
        (pushed.id, pushed.galley, pushed.number, pushed.finished),
        (round1, galley, 1, false),
      );
      expect(pushed.frames, [frame]);
      expect(pushed.manifest, manifest);
      expect(await asOwner.rounds(galley), isEmpty, reason: 'finished rounds only');
      expect(await asRae.rounds(galley, unfinished: true), isEmpty);
    });

    test('is finished with its placements, and then read by every member', () async {
      await asOwner.finishRound(round1, Placements(const []));
      await expectLater(
        asOwner.finishRound(round1, Placements(const [])),
        throwsA(isA<Refused>()),
        reason: 'once',
      );
      // Rae read the galley's rounds while none was finished, and zonai keeps a reader's scope
      // for 5 seconds.
      await scopeCacheExpires();
      for (final store in [asOwner, asRae]) {
        final finished = (await store.rounds(galley)).single;
        expect((finished.id, finished.finished), (round1, true));
        expect(finished.placements, Placements(const []).toJson());
        expect(await store.files(round1), manifest);
      }
    });

    test('a second is pushed and finished: the one marks are raised on', () async {
      round2 = await asOwner.createRound(galley, number: 2, frames: [frame], manifest: manifest);
      await asOwner.addFiles(round2, [manifest.single]);
      await asOwner.finishRound(round2, Placements(const []));
      await scopeCacheExpires();
      expect([for (final r in await asRae.rounds(galley)) r.number], [1, 2]);
    });

    // More rows than GalleyRateLimits' 120 creates a minute: a round of 467 files met that
    // limit on 2026-11-29, written a row at a time. That zonai counts one createMany once is
    // what this asks, with its rules and hooks for `files` taking a createMany as a create.
    test('of more files than a minute\'s creates writes every row, with no wait', () async {
      final many = [
        for (var i = 0; i < 250; i++)
          RoundFile(path: 'frames/${'$i'.padLeft(3, '0')}.png', sha256: sha, size: i + 1),
      ];
      final round3 = await asOwner.createRound(galley, number: 3, frames: [frame], manifest: many);
      final sent = statuses.seen.length;
      await asOwner.addFiles(round3, many);
      // Under the RetryingClient, which would wait a 429 out and succeed: none came. Rejected:
      // timing the call against the second a wait takes, which failed on a loaded machine
      // (2.4 s at a load of 38, with no 429) and could pass a wait shorter than its bound.
      final answers = statuses.seen.sublist(sent);
      expect(answers, isNotEmpty, reason: 'the rows were sent through the client watched');
      expect(answers.where((s) => s == 429), isEmpty);
      final listed = await asOwner.files(round3);
      expect(listed, hasLength(250));
      expect(listed, many);
      await expectLater(
        asOwner.addFiles(round3, [many.first]),
        throwsA(isA<Refused>()),
        reason: 'a row once',
      );
      expect(await asOwner.files(round3), hasLength(250));
      expect([for (final r in await asRae.rounds(galley)) r.number], [1, 2], reason: 'unfinished');
    });
  });

  group('a mark', () {
    test('is raised signed by its writer, in its round\'s galley', () async {
      final row = await asRae.createMark({
        'round': round2,
        'frame': frame,
        'anchor': Anchor(
          type: 'FilledButton',
          indexPath: const [0, 1],
          rect: const LogicalRect(10, 20, 100, 40),
        ).toJson(),
        'pin': {'dx': 0.5, 'dy': 0.25},
        'note': 'make it primary',
      });
      mark = row['id']! as String;
      expect(
        (row['galley'], row['author'], row['round'], row['note']),
        (galley, rae.userId, round2, 'make it primary'),
      );
      // JSON columns come back as JSON, not as SQLite's text, and the time as ISO-8601.
      expect(row['pin'], {'dx': 0.5, 'dy': 0.25});
      expect(DateTime.parse(row['created']! as String).isUtc, isTrue);
      expect(await asOwner.mark(mark), row);
      expect([for (final m in await asOwner.marks(galley)) m['id']], [mark]);
    });

    test('is answered by its owner, each event the next, and a stale one refused', () async {
      await asOwner.createEvent(mark, seq: 1, columns: eventRow(_wontFix));
      await expectLater(
        asOwner.createEvent(mark, seq: 1, columns: eventRow(_wontFix)),
        throwsA(refused(RefusalKind.conflict)),
        reason: 'judged against an event since written: a 409',
      );
      await asRae.createEvent(
        mark,
        seq: 2,
        columns: eventRow(Verified(by: 'rae', at: DateTime.utc(2026))),
      );
      for (final events in [await asRae.eventsOf(mark), await asOwner.events(galley)]) {
        expect(
          [for (final e in events) (e['mark'], e['seq'], e['kind'], e['author'])],
          [(mark, 1, 'answered', owner.userId), (mark, 2, 'verified', rae.userId)],
        );
      }
    });
  });

  group('a visit', () {
    test('is none until written, then the newest of a chain', () async {
      expect(await asRae.visit(raeSeat.id), isNull);
      await asRae.saveVisit(raeSeat.id, Visit.first(1));
      final first = (await asRae.visit(raeSeat.id))!;
      expect((first.visit.latest, first.visit.before), (1, null));

      await asRae.saveVisit(raeSeat.id, first.visit.opened(2), over: first);
      final second = (await asRae.visit(raeSeat.id))!;
      expect((second.id == first.id, second.visit.latest, second.visit.before), (false, 2, 1));

      // A second tab that read the first visit writes over it too, and is refused.
      await expectLater(
        asRae.saveVisit(raeSeat.id, first.visit.opened(2), over: first),
        throwsA(refused(RefusalKind.conflict)),
      );
      expect((await asRae.visit(raeSeat.id))!.id, second.id);
    });
  });

  group('a place tried', () {
    test('is kept signed by its writer, in its round\'s galley, and once', () async {
      final tried = Tried(
        round: 2,
        frame: FrameKey.parse(frame),
        place: const TriedWidget('lib/home.dart:4:9', type: 'Text'),
        by: 'rae',
      );
      await asRae.createTried(triedRow(tried, round: round2));
      await expectLater(
        asRae.createTried(triedRow(tried, round: round2)),
        throwsA(refused(RefusalKind.conflict)),
        reason: 'the unique index: a 409',
      );
      final rows = await asOwner.tries(galley);
      expect(rows, hasLength(1));
      final row = rows.single;
      expect(
        (row['galley'], row['author'], row['round'], row['screen'], row['place']),
        (galley, rae.userId, round2, 'home', 'widget lib/home.dart:4:9'),
      );
      // JSON comes back as JSON, and reads back as what was tried.
      expect(row['tapped'], {'widget': 'lib/home.dart:4:9', 'type': 'Text'});
      final back = triedOfRow(row, round: 2, by: 'rae', context: 'tried');
      expect(back.toJson(), tried.toJson());
    });
  });

  group('a verdict (DESIGN D34)', () {
    test('is given signed by its writer with the server\'s time, listed in the order given, and '
        'one on a replaced round is stale', () async {
      RoundVerdict said(VerdictKind kind, int round, {String? note}) =>
          RoundVerdict(round: round, kind: kind, by: 'rae', at: DateTime.utc(2000), note: note);
      // Round 1 is replaced by round 2: a 409, the conflict a client reads again on.
      await expectLater(
        asRae.createVerdict(verdictRow(said(VerdictKind.approved, 1), round: round1)),
        throwsA(
          refused(
            RefusalKind.conflict,
            // The server does not read a round's feature (DESIGN D40, not done): says so.
            endsWith(
              'round 1 is not the newest finished round, 2, and whether it is the newest of its '
              'feature is not known (the server does not read rounds\' features when it judges a '
              'verdict); give the verdict on round 2',
            ),
          ),
        ),
      );
      final asked = await asRae.createVerdict(
        verdictRow(said(VerdictKind.changesAsked, 2, note: 'too tight'), round: round2),
      );
      final approved = await asRae.createVerdict(
        verdictRow(said(VerdictKind.approved, 2), round: round2),
      );
      expect(
        (asked['galley'], asked['author'], asked['round'], asked['verdict'], asked['note']),
        (galley, rae.userId, round2, 'changes_asked', 'too tight'),
      );
      expect(DateTime.parse(asked['created']! as String).isUtc, isTrue);
      final rows = await asOwner.verdicts(galley);
      expect([for (final r in rows) r['id']], [asked['id'], approved['id']]);
      final back = [
        for (final r in rows)
          verdictOfRow(r, round: 2, by: 'rae', at: r['created']! as String, context: 'verdict'),
      ];
      expect(
        [for (final v in back) (v.kind, v.note)],
        [(VerdictKind.changesAsked, 'too tight'), (VerdictKind.approved, null)],
      );
      expect(back.first.at.isBefore(back.last.at) || back.first.at == back.last.at, isTrue);
    });
  });

  group('a seat', () {
    test('is revoked and restored by the owner, read back from the update', () async {
      final revoked = await asOwner.setRevoked(raeSeat.id, revoked: true);
      expect((revoked.id, revoked.revoked), (raeSeat.id, true));
      final restored = await asOwner.setRevoked(raeSeat.id, revoked: false);
      expect((restored.id, restored.revoked), (raeSeat.id, false));
      await expectLater(
        asRae.setRevoked(raeSeat.id, revoked: true),
        throwsA(isA<Refused>()),
        reason: 'not by its holder',
      );
    });

    test('names its galley to its holder while their access stands, and no other', () async {
      final other = await asOwner.createGalley('Other', alias: 'Owner');
      await scopeCacheExpires();
      // The population: the owner is named both, so the store does ask, and is answered.
      expect(await asOwner.galleyNames([galley, other]), {galley: 'Notes', other: 'Other'});
      expect(await asRae.galleyNames([galley, other]), {galley: 'Notes'});
      expect(await asRae.galleyNames([]), isEmpty);
      await asOwner.setRevoked(raeSeat.id, revoked: true);
      await scopeCacheExpires();
      expect(await asRae.galleyNames([galley, other]), isEmpty);
      await asOwner.setRevoked(raeSeat.id, revoked: false);
      await scopeCacheExpires();
      expect(await asRae.galleyNames([galley]), {galley: 'Notes'});
    });
  });

  // Observed on the first adopting app: its sixteenth round, of 2710 files, could not be
  // finished. A hook read every round of the galley in one page, each row with its manifest
  // and frames, and zonai refused to hand the worker 18 MB over its 16 MiB IPC cap
  // (`IpcCodec.maxPayloadBytes`). Each round here is a quarter of the cap, so five outgrow one
  // message; every hook that reads a galley's rounds is asked: the round's, the finish's, the
  // mark's, the event's and the visit's.
  group('a galley whose rounds outgrow one message to its hooks', () {
    test('is pushed, finished, marked, answered and visited', () async {
      final big = await asOwner.createGalley('Grown', alias: 'Owner');
      await scopeCacheExpires();
      final seat = (await asOwner.memberships()).singleWhere((m) => m.galley == big);
      // 3800 keys of 1100 characters each: about 4.2 MB a round, as zonai stores it.
      final keys = [
        for (var i = 0; i < 3800; i++)
          '${FrameKey({'screen': 's${'$i'.padLeft(4, '0')}${'x' * 1080}', 'device': 'pixel7'})}',
      ];
      final ids = <String>[];
      for (var n = 1; n <= 5; n++) {
        final id = await asOwner.createRound(big, number: n, frames: keys, manifest: manifest);
        await asOwner.addFiles(id, [manifest.single]);
        await asOwner.finishRound(id, Placements(const []));
        ids.add(id);
      }
      await scopeCacheExpires();
      expect([for (final r in await asOwner.rounds(big)) r.number], [1, 2, 3, 4, 5]);
      final raised = await asOwner.createMark({
        'round': ids.last,
        'frame': keys.last,
        'anchor': Anchor(
          type: 'FilledButton',
          indexPath: const [0],
          rect: const LogicalRect(0, 0, 10, 10),
        ).toJson(),
        'pin': {'dx': 0.5, 'dy': 0.5},
        'note': 'on the fifth round',
      });
      final id = raised['id']! as String;
      await asOwner.createEvent(id, seq: 1, columns: eventRow(_wontFix));
      expect([for (final e in await asOwner.eventsOf(id)) e['seq']], [1]);
      await asOwner.saveVisit(seat.id, Visit.first(5));
      expect((await asOwner.visit(seat.id))!.visit.latest, 5);
    });
  });

  group('the grants (DESIGN D38)', () {
    test('are given, listed and revoked by an admin, read back as the client reads them', () async {
      final grants = ServerGrants(asOwner);
      final given = await grants.grant('  Dev@Example.com ');
      expect(
        (given.who, given.role, given.by, given.revoked),
        ('dev@example.com', GrantRole.maker, ownerEmail, false),
      );
      expect(given.created.isUtc, isTrue);
      await grants.grant('@corp.example');
      await expectLater(
        grants.grant('dev@example.com', role: GrantRole.admin),
        throwsA(refused(RefusalKind.conflict, contains('holds a grant already'))),
      );
      final dev = await signIn('dev@example.com');
      expect(await zonai.as(dev).createGalley('Dev\'s', alias: 'Dev'), isNotEmpty);

      final revoked = await grants.ungrant('dev@example.com');
      expect([for (final g in revoked) (g.who, g.revoked)], [('dev@example.com', true)]);
      await expectLater(
        zonai.as(dev).createGalley('Another', alias: 'Dev'),
        throwsA(refused(RefusalKind.missing)),
      );
      await expectLater(
        grants.ungrant('dev@example.com'),
        throwsA(refused(RefusalKind.missing, contains('holds no grant'))),
      );
      expect(
        {for (final g in await grants.list()) (g.who, g.revoked)},
        {('dev@example.com', true), ('@corp.example', false)},
      );
    });

    test('are refused, never answered as none, to one who is not an admin', () async {
      await expectLater(ServerGrants(asRae).list(), throwsA(refused(RefusalKind.missing)));
      await expectLater(
        ServerGrants(asRae).grant('cy@example.com'),
        throwsA(refused(RefusalKind.missing)),
      );
    });
  });

  group('a session', () {
    test('is renewed for a new token, and the old one is no longer taken', () async {
      // What the old token read, so the new one is held to the same seats, whichever galleys
      // the tests before made.
      final seats = [for (final m in await asOwner.memberships()) m.galley];
      expect(seats, contains(galley));
      final fresh = await zonai.auth.refresh(owner);
      expect(
        (fresh.userId, fresh.email, fresh.token == owner.token),
        (owner.userId, owner.email, false),
      );
      expect([for (final m in await zonai.as(fresh).memberships()) m.galley], seats);
      await expectLater(
        asOwner.memberships(),
        throwsA(refused(RefusalKind.environment, contains(SignIn.ranOut))),
      );
    });
  });
}

/// Who wrote an event is the session's (the store signs it), not what the event says.
final _wontFix = Answered(
  Answer.wontFix(note: 'by design'),
  by: 'owner',
  at: DateTime.utc(2026),
);

/// An HTTP client that keeps the status of every answer.
final class _Statuses extends http.BaseClient {
  _Statuses(this._inner);

  final http.Client _inner;

  /// The status of each answer, in order.
  final seen = <int>[];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final response = await _inner.send(request);
    seen.add(response.statusCode);
    return response;
  }

  @override
  void close() => _inner.close();
}
