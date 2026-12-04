/// Galley served by zonai, as it ships, and walked through a round by its people: an owner,
/// an invited reviewer, a member of another galley and a stranger. Every rule, scope and
/// refusal is asked of the running server, through its HTTP API, because that is the one
/// place the rules, the hooks, the judge and zonai's handling of their answers meet.
///
/// The tests run in order and share the server: each step writes what the next one reads,
/// as a review does. A step's name says what it shows.
@Timeout(Duration(minutes: 5))
library;

import 'dart:convert';

import 'package:galley_core/galley_core.dart';
import 'package:galley_server/judge.dart' show eventRow, triedRow, verdictRow;
import 'package:test/test.dart';
import 'package:zonai_schema/zonai_schema.dart' as z;

import 'support/galley_api.dart';
import 'support/zonai_server.dart';

const ownerEmail = 'owner@example.com';
const raeEmail = 'rae@example.com';
const cyEmail = 'cy@example.com';
const strangerEmail = 'stranger@example.com';

final frame = '${FrameKey({'screen': 'home', 'device': 'pixel7'})}';
final otherFrame = '${FrameKey({'screen': 'settings', 'device': 'pixel7'})}';
final anchor = Anchor(
  type: 'FilledButton',
  indexPath: const [0, 1],
  rect: const LogicalRect(10, 20, 100, 40),
).toJson();
final sha = 'a' * 64;

/// zonai caches a reader's scope for 5 seconds (`_tableAccessCacheTtl`, 0.16.1), and a write
/// does not clear it. Waited out where a step reads what a seat changed.
Future<void> scopeCacheExpires() => Future<void>.delayed(const Duration(milliseconds: 5500));

void main() {
  late ZonaiServer server;
  late GalleyApi api;
  late Session owner, rae, cy;
  late String galley, otherGalley, ownerSeat, raeSeat, round1, raeMark, ownerMark;

  setUpAll(() async {
    server = await ZonaiServer.start(owners: [ownerEmail]);
    api = GalleyApi(server);
  });

  tearDownAll(() async {
    api.close();
    await server.stop();
  });

  // Every failure shows what the server said, which a status alone does not.
  tearDown(() => printOnFailure(server.log));

  group('signing in', () {
    test('an owner signs up by a code mailed in Galley\'s template, and no other way', () async {
      final seen = server.sink.messages.length;
      expect((await api.sendCode(ownerEmail)).status, 200);
      final mail = await server.sink.next(ownerEmail, seen: seen);
      expect(mail.headers['from'], contains('galley@example.com'));
      expect(mail.body, contains('Your code to sign in to Galley is <strong>'));

      final wrong = mail.code == '000000' ? '111111' : '000000';
      expect((await api.verify(ownerEmail, wrong)).status, 401);

      // The users table lets nobody create a row (`UsersTableRules.canCreate`), and an OTP
      // sign-up creates one all the same: sign-up is the auth flow's, not a create.
      final verified = await api.verify(ownerEmail, mail.code);
      expect(verified.status, 200, reason: '$verified');
      owner = Session.signedIn(api, verified.row);
      expect(owner.user['email'], ownerEmail);
    });

    test('a stranger is declined when the code is asked for, and mailed nothing', () async {
      final declined = await api.sendCode(strangerEmail);
      // The reason reaches the caller verbatim (zonai docs, auth hooks): anyone can ask
      // whether an address is invited. The front door answers every request alike (D19).
      expect((declined.status, declined.error), (403, 'this email is not invited to a galley'));
      expect((await api.sendCode(cyEmail)).status, 403);
      // Mail is sent after the request is answered, so a moment is given for one to come.
      await Future<void>.delayed(const Duration(seconds: 1));
      expect((server.sink.countTo(strangerEmail), server.sink.countTo(cyEmail)), (0, 0));
      // The population the absence is of: the owner's code, which did come.
      expect(server.sink.countTo(ownerEmail), 1);
    });

    test('nobody lists users, and a user reads only their own row', () async {
      expect((await owner.list('users')).status, 403);
      final own = await owner.get('users', owner.id);
      expect((own.status, own.row['email']), (200, ownerEmail));
    });
  });

  group('a galley', () {
    test('is made with its owner\'s seat in one batch', () async {
      // The galley's id is the client's, so the seat can name it in the same batch: zonai keeps
      // an id it is sent. The two land together or not at all, so no galley has no owner.
      final id = z.Id.generate('ga');
      final made = await owner.batch([
        {
          'op': 'create',
          'table': 'galleys',
          'object': {'id': id, 'name': 'Notes', 'owner': owner.id},
        },
        {
          'op': 'create',
          'table': 'members',
          'object': {
            'galley': id,
            'user': owner.id,
            'role': 'owner',
            'alias': 'Owner',
            'revoked': false,
          },
        },
      ]);
      expect(made.status, 200, reason: '$made');
      galley = id;
      ownerSeat = switch (made.data) {
        [{'rows': [{'id': final String g}]}, {'rows': [{'id': final String m}]}] when g == id => m,
        final other => fail('a batch of the galley and its seat answered $other'),
      };
      await scopeCacheExpires();
      expect([for (final g in (await owner.list('galleys')).items) g['id']], [galley]);
    });

    test('is not made for someone else, nor a seat in it taken as its owner by them', () async {
      expect((await owner.create('galleys', {'name': 'Theirs', 'owner': 'nobody_us'})).status, 403);
      final other = await owner.create('galleys', {'name': 'Other', 'owner': owner.id});
      otherGalley = other.row['id']! as String;
      expect(
        (await owner.create('members', {
          'galley': otherGalley,
          'user': owner.id,
          'role': 'owner',
          'alias': 'Owner',
          'revoked': false,
        })).status,
        200,
      );
    });

    test('refuses a seat in a galley that is not there, as the database does (422)', () async {
      final missing = await owner.create('members', {
        'galley': 'nowhere_ga',
        'user': owner.id,
        'role': 'owner',
        'alias': 'Owner',
        'revoked': false,
      });
      expect(missing.status, 422, reason: '$missing');
    });
  });

  group('an invite', () {
    test('is an email in the one form, once per galley', () async {
      final invite = await owner.create('invites', {'galley': galley, 'email': raeEmail});
      expect(invite.status, 200, reason: '$invite');
      final again = await owner.create('invites', {'galley': galley, 'email': raeEmail});
      expect(again.status, 409, reason: '$again');
      final notAnEmail = await owner.create('invites', {'galley': galley, 'email': 'rae'});
      expect((notAnEmail.status, notAnEmail.error), (400, '"rae" is not an email'));
      expect(
        (await owner.create('invites', {'galley': otherGalley, 'email': cyEmail})).status,
        200,
      );
    });

    test('lets its email sign up, and the seat is taken only as invited', () async {
      rae = await api.signIn(raeEmail);
      cy = await api.signIn(cyEmail);

      Map<String, Object?> seat(Session who, String role, {String? galleyId, String? user}) => {
        'galley': galleyId ?? galley,
        'user': user ?? who.id,
        'role': role,
        'alias': who == rae ? 'Rae' : 'Cy',
        'revoked': false,
      };
      expect(
        [
          (await rae.create('members', seat(rae, 'owner'))).status,
          (await rae.create('members', seat(rae, 'reviewer', user: cy.id))).status,
          (await cy.create('members', seat(cy, 'reviewer'))).status,
          (await rae.create('members', {...seat(rae, 'reviewer'), 'revoked': true})).status,
        ],
        [403, 403, 403, 403],
        reason: 'a seat as owner, for another, uninvited, or revoked',
      );
      final duplicate = await rae.create('members', {...seat(rae, 'reviewer'), 'alias': 'owner'});
      expect(
        (duplicate.status, duplicate.error),
        (400, 'a member of this galley is already "owner"'),
      );

      final taken = await rae.create('members', seat(rae, 'reviewer'));
      expect(taken.status, 200, reason: '$taken');
      raeSeat = taken.row['id']! as String;
      final twice = await rae.create('members', {...seat(rae, 'reviewer'), 'alias': 'Rae 2'});
      expect(twice.status, 409, reason: 'one seat per user per galley: $twice');
      expect((await cy.create('members', seat(cy, 'reviewer', galleyId: otherGalley))).status, 200);
    });

    test('lets its email review, and never make a galley of its own', () async {
      // An invite signs its email up as a user, and a user who made a galley could push
      // rounds to the operator's disk (`GalleysRowRules`). The owner's make is the control.
      Future<int> make(Session who) async =>
          (await who.create('galleys', {'name': 'Mine', 'owner': who.id})).status;
      expect([await make(rae), await make(cy)], [403, 403]);
      expect(await make(owner), 200);
    });

    test('is read by its galley\'s owner and by the one invited, and nobody else', () async {
      final ownerSees = [for (final i in (await owner.list('invites')).items) i['email']];
      final raeSees = [for (final i in (await rae.list('invites')).items) i['email']];
      final cySees = [for (final i in (await cy.list('invites')).items) i['email']];
      expect(ownerSees, unorderedEquals([raeEmail, cyEmail]));
      expect(raeSees, [raeEmail]);
      expect(cySees, [cyEmail]);
    });
    test('are written in a batch whole or not at all', () async {
      // The witness is an invite, which its owner reads at once (no seat changes, so no
      // cached scope): a galley made alone would be invisible whether it was written or not.
      Map<String, Object?> invite(String email) => {
        'op': 'create',
        'table': 'invites',
        'object': {'galley': galley, 'email': email},
      };
      Future<List<Object?>> invited() async => [
        for (final i in (await owner.list('invites')).items) i['email'],
      ];

      // Refused by a hook: every step is checked before any is written.
      final refused = await owner.batch([invite('dee@example.com'), invite('Dee@Example.com')]);
      expect(refused.status, 400, reason: '$refused');
      expect(refused.error, contains('trimmed and in lower case'));
      // Refused by the database, past every check: the transaction is rolled back.
      final rolledBack = await owner.batch([invite('dee@example.com'), invite(raeEmail)]);
      expect(rolledBack.status, 409, reason: '$rolledBack');
      expect(await invited(), unorderedEquals([raeEmail, cyEmail]));

      // The control: the same first step, alone, is written.
      expect((await owner.batch([invite('dee@example.com')])).status, 200);
      expect(await invited(), unorderedEquals([raeEmail, cyEmail, 'dee@example.com']));
    });
  });

  group('members', () {
    test('are read by every member of the galley, and not by others', () async {
      await scopeCacheExpires();
      final raeSees = (await rae.list('members')).items;
      expect({for (final m in raeSees) m['alias']}, {'Owner', 'Rae'});
      expect({for (final m in raeSees) m['galley']}, {galley});
      final cySees = (await cy.list('members')).items;
      expect({for (final m in cySees) m['galley']}, {otherGalley});
      expect((await cy.get('members', raeSeat)).status, 404);
    });

    test('come back as zonai stores them: 0 or 1, and milliseconds', () async {
      final mine = (await rae.get('members', raeSeat)).row;
      expect(mine['revoked'], 0);
      expect(mine['created'], isA<int>());
    });

    test('name nobody\'s email when their users are expanded', () async {
      final expanded = await rae.list('members', expand: ['user']);
      final emails = RegExp(r'[\w.]+@example\.com').allMatches('${expanded.body}');
      expect(
        {for (final m in emails) m[0]},
        anyOf(isEmpty, {raeEmail}),
        reason: 'a reviewer is shown their own email at most: $expanded',
      );
    });
  });

  group('a round', () {
    test('is pushed by the owner only, numbered next, and hidden until finished', () async {
      Map<String, Object?> round(int number) => {
        'galley': galley,
        'number': number,
        'frames': [frame],
        'manifest': [
          {'path': 'index.json', 'sha256': sha, 'size': 10},
        ],
      };
      expect((await rae.create('rounds', round(1))).status, 403);
      final skipped = await owner.create('rounds', round(2));
      expect((skipped.status, skipped.error), (400, 'round 2 is not next: the next round is 1'));
      final pushed = await owner.create('rounds', round(1));
      expect(pushed.status, 200, reason: '$pushed');
      round1 = pushed.row['id']! as String;
      final again = await owner.create('rounds', round(1));
      expect((again.status, again.error), (400, 'round 1 is not next: the next round is 2'));

      expect((await rae.list('rounds')).items, isEmpty);
      expect([for (final r in (await owner.list('rounds')).items) r['id']], [round1]);
    });

    test('keeps its JSON columns as text', () async {
      final stored = (await owner.get('rounds', round1)).row;
      expect(stored['frames'], '["$frame"]');
      expect(stored['manifest'], isA<String>());
    });

    test('takes the files its manifest lists, once each, at their size', () async {
      Map<String, Object?> file(String path, int size) => {
        'round': round1,
        'galley': galley,
        'path': path,
        'sha256': sha,
        'size': size,
      };
      expect((await rae.create('files', file('index.json', 10))).status, 403);
      // The round is read for the rule, and kept: neither a round of another galley of the
      // owner's nor one that is not there is taken, though both are asked about.
      expect(
        (await owner.create('files', {...file('index.json', 10), 'galley': otherGalley})).status,
        403,
      );
      expect(
        (await owner.create('files', {...file('index.json', 10), 'round': 'no_round'})).status,
        403,
      );
      final unlisted = await owner.create('files', file('other.json', 10));
      expect(
        (unlisted.status, unlisted.error),
        (400, 'the round\'s manifest does not list other.json'),
      );
      final wrongSize = await owner.create('files', file('index.json', 11));
      expect(
        (wrongSize.status, wrongSize.error),
        (400, 'index.json is 11 bytes, and the manifest says 10'),
      );
      expect((await owner.create('files', file('index.json', 10))).status, 200);
      final again = await owner.create('files', file('index.json', 10));
      // A conflict, which a push mends by listing the round's rows again (RoundPush).
      expect((again.status, again.error), (409, 'the round already has index.json'));
    });

    test('is not marked before it is finished', () async {
      final early = await rae.create('marks', _mark(galley, round1, rae.id, frame));
      expect((early.status, early.error), (400, 'round 1 is still being pushed'));
    });

    test('is finished by its owner, once, and then shown to its reviewers', () async {
      Map<String, Object?> finish() => {
        'round': round1,
        'galley': galley,
        'placements': {'placements': <Object?>[]},
      };
      expect((await rae.create('finishes', finish())).status, 403);
      final finished = await owner.create('finishes', finish());
      expect(finished.status, 200, reason: '$finished');
      final again = await owner.create('finishes', finish());
      expect((again.status, again.error), (400, 'round 1 is already finished'));

      await scopeCacheExpires();
      expect([for (final r in (await rae.list('rounds')).items) r['id']], [round1]);
      expect([for (final f in (await rae.list('files')).items) f['path']], ['index.json']);
      expect((await cy.list('rounds')).items, isEmpty);
      expect((await cy.list('files')).items, isEmpty);
      // The round heads are the hooks' own read (DESIGN D32): every member, the owner too, is
      // refused them, while the hooks above read them to number and finish this round.
      expect(
        [
          for (final who in [owner, rae, cy]) (await who.list('round_heads')).status,
        ],
        [403, 403, 403],
      );
    });

    test('takes no file once finished', () async {
      final late = await owner.create('files', {
        'round': round1,
        'galley': galley,
        'path': 'index.json',
        'sha256': sha,
        'size': 10,
      });
      expect(
        (late.status, late.error),
        (400, 'the round is finished, and a finished round is not changed'),
      );
    });
  });

  group('a mark', () {
    test('is raised by a member, as themselves, on a frame of the newest round', () async {
      expect((await rae.create('marks', _mark(galley, round1, owner.id, frame))).status, 403);
      expect((await cy.create('marks', _mark(galley, round1, cy.id, frame))).status, 403);
      final offFrame = await rae.create('marks', _mark(galley, round1, rae.id, otherFrame));
      expect((offFrame.status, offFrame.error), (400, 'round 1 has no frame $otherFrame'));

      final raised = await rae.create('marks', _mark(galley, round1, rae.id, frame));
      expect(raised.status, 200, reason: '$raised');
      raeMark = raised.row['id']! as String;
      expect(raised.row['anchor'], isA<String>(), reason: 'a JSON column, as text');
      ownerMark =
          (await owner.create('marks', _mark(galley, round1, owner.id, frame))).row['id']!
              as String;

      expect({for (final m in (await rae.list('marks')).items) m['id']}, {raeMark, ownerMark});
      expect((await cy.list('marks')).items, isEmpty);
    });

    test('is answered by the owner alone, verified, each event next in turn', () async {
      Map<String, Object?> event(
        Session by,
        int seq,
        String kind, {
        String answer = '',
        String note = '',
      }) => {
        'mark': raeMark,
        'galley': galley,
        'seq': seq,
        'kind': kind,
        'answer': answer,
        'commit': '',
        'note': note,
        // zonai requires every column on a create, a defaulted one too, so a client sends ''.
        'place': '',
        'author': by.id,
      };
      final byRae = await rae.create(
        'events',
        event(rae, 1, 'answered', answer: 'wont_fix', note: 'by design'),
      );
      expect((byRae.status, byRae.error), (400, "only the galley's owner answers a mark"));
      final skipped = await owner.create(
        'events',
        event(owner, 2, 'answered', answer: 'wont_fix', note: 'x'),
      );
      expect((skipped.status, skipped.error), (409, 'event 2 is not next: the mark has 0; reload'));
      expect((await cy.create('events', event(cy, 1, 'verified'))).status, 403);
      // Signed as the owner by a reviewer: the judge reads the role from the author's seat,
      // so an author that is not the writer would let a reviewer answer.
      final forged = await rae.create(
        'events',
        event(owner, 1, 'answered', answer: 'wont_fix', note: 'by design'),
      );
      expect(forged.status, 403, reason: '$forged');

      final answered = await owner.create(
        'events',
        event(owner, 1, 'answered', answer: 'wont_fix', note: 'by design'),
      );
      expect(answered.status, 200, reason: '$answered');
      final stale = await owner.create(
        'events',
        event(owner, 1, 'answered', answer: 'wont_fix', note: 'again'),
      );
      expect((stale.status, stale.error), (409, 'event 1 is not next: the mark has 1; reload'));
      final verified = await rae.create('events', event(rae, 2, 'verified'));
      expect(verified.status, 200, reason: '$verified');
      expect([for (final e in (await rae.list('events')).items) e['seq']], unorderedEquals([1, 2]));
    });

    test('is pinned again by any member, onto a frame of the newest finished round, in the '
        'place column (DESIGN D24)', () async {
      Map<String, Object?> repin(Session by, String frameKey) => {
        ...eventRow(
          Repinned(
            round: 1,
            frame: FrameKey.parse(frameKey),
            anchor: Anchor.fromJson(anchor, 'anchor'),
            pin: const PinOffset(0.25, 1),
            by: 'ignored',
            at: DateTime.utc(2026),
          ),
        ),
        'mark': ownerMark,
        'galley': galley,
        'seq': 1,
        'author': by.id,
      };
      final offFrame = await rae.create('events', repin(rae, otherFrame));
      expect((offFrame.status, offFrame.error), (400, 'round 1 has no frame $otherFrame'));
      final noPlace = await rae.create('events', {...repin(rae, frame), 'place': ''});
      expect(noPlace.status, 400, reason: '$noPlace');
      expect(noPlace.error, startsWith('event.round: missing'));

      // Rae pins the owner's mark: any member may.
      final pinned = await rae.create('events', repin(rae, frame));
      expect(pinned.status, 200, reason: '$pinned');
      expect(pinned.row['kind'], 'repinned');
      expect(jsonDecode(pinned.row['place']! as String), {
        'round': 1,
        'frame': frame,
        'anchor': anchor,
        'pin': {'dx': 0.25, 'dy': 1.0},
      });
      // The control: the other events of the galley have no place.
      final others = [
        for (final e in (await rae.list('events')).items)
          if (e['mark'] == raeMark) e['place'],
      ];
      expect(others, ['', ''], reason: 'the answer and the verify');
    });

    test('is never changed or removed, by anyone', () async {
      expect([
        (await rae.set('marks', raeMark, 'note', 'edited')).status,
        (await owner.set('marks', raeMark, 'note', 'edited')).status,
        (await rae.delete('marks', raeMark)).status,
        (await owner.delete('marks', ownerMark)).status,
        (await owner.delete('galleys', galley)).status,
        (await owner.delete('members', raeSeat)).status,
      ], everyElement(403));
      expect((await rae.get('marks', raeMark)).row['note'], 'make it primary');
    });
  });

  group('a visit', () {
    test('is its member\'s own, each following the last', () async {
      Map<String, Object?> visit({String member = '', String over = '', int latest = 1}) => {
        'member': member.isEmpty ? raeSeat : member,
        'over': over,
        'latest': latest,
        'before': null,
      };
      expect((await owner.create('visits', visit())).status, 403);
      final noRound = await rae.create('visits', visit(latest: 2));
      expect((noRound.status, noRound.error), (400, 'the galley has no finished round 2'));
      final first = await rae.create('visits', visit());
      expect(first.status, 200, reason: '$first');
      final again = await rae.create('visits', visit());
      // Over none again, as a tab that read before the first was written: the chain cannot
      // fork, and the tab is told to read again.
      expect(again.status, 409, reason: '$again');
      expect((await rae.list('visits')).items.length, 1);
      expect((await owner.list('visits')).items, isEmpty);
    });
  });

  group('a place tried', () {
    Map<String, Object?> tried(
      Session by, {
      String? on,
      JsonMap change = const {},
      String place = 'lib/home.dart:4:9',
    }) => {
      ...triedRow(
        Tried(
          round: 1,
          frame: FrameKey.parse(on ?? frame),
          place: TriedWidget(place, type: 'Text'),
          by: 'unused: the server signs it',
        ),
        round: round1,
      ),
      'galley': galley,
      'author': by.id,
      ...change,
    };

    test('is kept by a member, as themselves, on a frame of a finished round, once each', () async {
      expect((await cy.create('tries', tried(cy))).status, 403, reason: 'not a member');
      expect((await rae.create('tries', tried(owner))).status, 403, reason: 'not as themselves');
      final offFrame = await rae.create('tries', tried(rae, on: otherFrame));
      expect((offFrame.status, offFrame.error), (400, 'round 1 has no frame $otherFrame'));
      final offScreen = await rae.create('tries', tried(rae, change: {'screen': 'settings'}));
      expect(offScreen.status, 400, reason: '$offScreen');
      expect(offScreen.error, contains('tried.screen: is not'));

      final first = await rae.create('tries', tried(rae));
      expect(first.status, 200, reason: '$first');
      expect(first.row['tapped'], isA<String>(), reason: 'a JSON column, as text');
      // The same place again: the unique index refuses it with a 409, which the client reads
      // as kept already. (One place across a screen's frames is galley_core's to test.)
      final again = await rae.create('tries', tried(rae));
      expect(again.status, 409, reason: '$again');
      // The owner's try of it is theirs, and another place is another.
      expect((await owner.create('tries', tried(owner))).status, 200);
      expect((await rae.create('tries', tried(rae, place: 'lib/home.dart:9:1'))).status, 200);

      for (final member in [rae, owner]) {
        expect(
          [for (final t in (await member.list('tries')).items) (t['author'], t['place'])],
          unorderedEquals([
            (rae.id, 'widget lib/home.dart:4:9'),
            (owner.id, 'widget lib/home.dart:4:9'),
            (rae.id, 'widget lib/home.dart:9:1'),
          ]),
        );
      }
      expect((await cy.list('tries')).items, isEmpty);
    });

    test('is never changed or removed, by anyone', () async {
      final id = (await rae.list('tries')).items.first['id']! as String;
      expect([
        (await rae.set('tries', id, 'place', 'widget elsewhere')).status,
        (await owner.set('tries', id, 'place', 'widget elsewhere')).status,
        (await rae.delete('tries', id)).status,
        (await owner.delete('tries', id)).status,
      ], everyElement(403));
    });
  });

  group('a verdict (DESIGN D34)', () {
    Map<String, Object?> verdict(
      Session by, {
      VerdictKind kind = VerdictKind.changesAsked,
      String? note,
      JsonMap change = const {},
    }) => {
      ...verdictRow(
        RoundVerdict(
          round: 1,
          kind: kind,
          by: 'unused: the server signs it',
          at: DateTime.utc(2000),
          note: note,
        ),
        round: round1,
      ),
      'galley': galley,
      'author': by.id,
      ...change,
    };

    test('is given by a reviewer, as themselves, on the newest finished round, and read by '
        'every member in the order given', () async {
      expect((await cy.create('verdicts', verdict(cy))).status, 403, reason: 'not a member');
      expect((await rae.create('verdicts', verdict(owner))).status, 403, reason: 'as another');
      final byOwner = await owner.create('verdicts', verdict(owner));
      expect(
        (byOwner.status, byOwner.error),
        (400, 'only a reviewer of the galley gives a verdict on a round'),
      );
      final unknown = await rae.create('verdicts', verdict(rae, change: {'verdict': 'ok'}));
      expect((unknown.status, unknown.error), (400, 'verdict.verdict: unknown verdict "ok"'));

      final asked = await rae.create('verdicts', verdict(rae, note: 'the buy button is clipped'));
      expect(asked.status, 200, reason: '$asked');
      final approved = await rae.create('verdicts', verdict(rae, kind: VerdictKind.approved));
      expect(approved.status, 200, reason: '$approved');
      // By `created`, the server's time, which is what a verdict's order is read by: a list
      // through the front door is in no order of its own (the store orders it, D34).
      for (final member in [rae, owner]) {
        final rows = (await member.list('verdicts')).items
          ..sort((a, b) => (a['created']! as int).compareTo(b['created']! as int));
        expect(
          [for (final v in rows) (v['author'], v['verdict'], v['note'])],
          [(rae.id, 'changes_asked', 'the buy button is clipped'), (rae.id, 'approved', '')],
        );
      }
      expect((await cy.list('verdicts')).items, isEmpty);
    });

    test('is never changed or removed, by anyone', () async {
      final id = (await rae.list('verdicts')).items.first['id']! as String;
      expect([
        (await rae.set('verdicts', id, 'verdict', 'approved')).status,
        (await owner.set('verdicts', id, 'verdict', 'approved')).status,
        (await rae.delete('verdicts', id)).status,
        (await owner.delete('verdicts', id)).status,
      ], everyElement(403));
    });
  });

  group('a revoked reviewer', () {
    test('is revoked by the owner alone, and only that is changed', () async {
      expect((await rae.set('members', raeSeat, 'revoked', true)).status, 403);
      expect((await owner.set('members', raeSeat, 'alias', 'Renamed')).status, 403);
      expect((await owner.set('members', ownerSeat, 'revoked', true)).status, 403);
      final revoked = await owner.set('members', raeSeat, 'revoked', true);
      expect(revoked.status, 200, reason: '$revoked');
    });

    test('writes nothing at once, and reads nothing once the scope cache expires', () async {
      expect((await rae.create('marks', _mark(galley, round1, rae.id, frame))).status, 403);
      await scopeCacheExpires();
      expect((await rae.list('marks')).items, isEmpty);
      expect((await rae.list('rounds')).items, isEmpty);
      final own = (await rae.list('members')).items;
      expect([for (final m in own) (m['id'], m['revoked'])], [(raeSeat, 1)]);
      // What they wrote stays, signed, for the members who remain.
      expect({for (final m in (await owner.list('marks')).items) m['id']}, {raeMark, ownerMark});
    });
  });

  group('a session', () {
    test('is refreshed for a new one, and the old one is revoked', () async {
      final (reply, fresh) = await owner.refresh();
      expect(reply.status, 200, reason: '$reply');
      expect(fresh!.claims['jwtId'], isNot(owner.claims['jwtId']));
      expect((await fresh.list('galleys')).status, 200);
      expect((await owner.list('galleys')).status, 401);
      owner = fresh;
    });
  });

  group('the rate limits', () {
    test('count each client the front door names, apart', () async {
      final one = GalleyApi(server, forwardedFor: '203.0.113.1');
      final two = GalleyApi(server, forwardedFor: '203.0.113.2');
      try {
        // UsersRateLimits.authenticatePolicy: 10 per 15 minutes, which every code asked for
        // counts against, declined or not.
        final asked = [for (var i = 0; i < 11; i++) (await one.sendCode('s$i@example.com')).status];
        expect(asked, [...List.filled(10, 403), 429]);
        expect((await two.sendCode('s0@example.com')).status, 403);
      } finally {
        one.close();
        two.close();
      }
    });
  });
}

Map<String, Object?> _mark(String galley, String round, String author, String frame) => {
  'round': round,
  'galley': galley,
  'frame': frame,
  'anchor': anchor,
  'pin': {'dx': 0.5, 'dy': 0.25},
  'note': 'make it primary',
  'author': author,
};
