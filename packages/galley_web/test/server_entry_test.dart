import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley_core/galley_core.dart';
import 'package:galley_server/galley_server.dart';
import 'package:galley_web/src/entry_page.dart';
import 'package:galley_web/src/page_address.dart';
import 'package:galley_web/src/server_entry.dart';
import 'package:galley_web/src/session_store.dart';
import 'package:material_ui/material_ui.dart';

import 'support.dart';

const _rae = Session(userId: 'u-rae', email: 'rae@example.com', token: 't1');
const _renewed = Session(userId: 'u-rae', email: 'rae@example.com', token: 't2');

Member _member({
  bool revoked = false,
  String galley = 'g1',
  MemberRole role = MemberRole.reviewer,
}) => Member(
  id: 'm-$galley',
  galley: galley,
  user: 'u-rae',
  alias: 'Rae',
  role: role,
  revoked: revoked,
);

/// A server as the entry sees it: one code (`246810`), and where Rae stands in the galley.
final class _FakeDoor implements Door {
  Standing standing_ = Joined(_member());
  Refused? refreshRefused;

  /// Awaited by a renewal before it answers, when set: one still out.
  Completer<void>? refreshHeld;
  Refused? standingRefused;
  Refused? placesRefused;
  List<GalleyPlace> places_ = [];
  final requested = <String>[];

  /// Whom Cloudflare Access signs in, where the server is behind it; null where it is not.
  Session? access;
  Refused? accessRefused;

  /// How many times a sign-in through Access was asked for.
  var accessAsked = 0;
  final joined = <(String, String)>[];
  final galleys = <(Session, String)>[];

  /// The session each galley opened makes its requests as, by the order they were opened.
  final following = <Session Function()>[];

  /// The token of each session renewed, in order.
  final renewedFrom = <String>[];
  final asked = <String>[];

  @override
  Future<void> requestCode(String email) async => requested.add(email);

  // The code is the one mailed to the address asked last: the entry signs in as that address,
  // not as whatever the email field says now.
  @override
  Future<Session> withCode(String email, String code) async {
    expect(email, requested.last);
    if (code.trim() != '246810') throw const Refused.invalid('Invalid or expired OTP.');
    return _rae;
  }

  @override
  Future<Session> refresh(Session session) async {
    await refreshHeld?.future;
    if (refreshRefused case final e?) throw e;
    renewedFrom.add(session.token);
    // t1, then t2, and so on: [_rae], then [_renewed].
    return Session(
      userId: session.userId,
      email: session.email,
      token: 't${int.parse(session.token.substring(1)) + 1}',
    );
  }

  @override
  Future<Session?> throughAccess() async {
    accessAsked++;
    if (accessRefused case final e?) throw e;
    return access;
  }

  @override
  Future<List<GalleyPlace>> places(Session session) async {
    asked.add('places');
    if (placesRefused case final e?) throw e;
    return places_;
  }

  @override
  Future<Standing> standing(Session session, String galley) async {
    asked.add('standing $galley');
    if (standingRefused case final e?) throw e;
    return standing_;
  }

  @override
  Future<Member> join(Session session, String galley, {required String alias}) async {
    joined.add((galley, alias));
    standing_ = Joined(_member(galley: galley));
    return _member(galley: galley);
  }

  @override
  Galley galley(Session Function() session, String galley) {
    galleys.add((session(), galley));
    following.add(session);
    return FakeGalley(files: roundFiles([keyOf('home', pixel7)]));
  }
}

void main() {
  late _FakeDoor door;
  late MemoryPageAddress address;
  setUp(() {
    door = _FakeDoor();
    address = MemoryPageAddress(Uri.parse('http://galley.test/?galley=g1'));
  });

  ServerEntry entryOf(SessionStore store) => ServerEntry(door, store, address);

  group('a new visit', () {
    test('signs the galley\'s owner in as its owner, and a reviewer as not, so only a reviewer '
        'is offered a verdict (DESIGN D34)', () async {
      for (final role in MemberRole.values) {
        door.standing_ = Joined(_member(role: role));
        final entry = entryOf(MemorySessionStore());
        await entry.start();
        await entry.sendCode('rae@example.com');
        await entry.signIn('246810');
        expect(
          (entry.step as Entered).canvas.signedIn?.owns,
          role == MemberRole.owner,
          reason: '$role',
        );
      }
    });

    test('asks for an email, refuses one that is not, mails a code, and takes only the right '
        'one', () async {
      final store = MemorySessionStore();
      final entry = entryOf(store);
      await entry.start();
      expect(entry.step, isA<AskingEmail>().having((s) => s.why, 'why', isNull));
      expect(door.accessAsked, 1, reason: 'a server not behind Access is asked, and says so');

      await entry.sendCode('rae');
      expect(entry.step, isA<AskingEmail>().having((s) => s.why, 'why', contains('not an email')));
      expect(door.requested, isEmpty);

      await entry.sendCode('  rae@example.com ');
      expect(door.requested, ['rae@example.com']);
      expect(entry.step, isA<AskingCode>().having((s) => s.email, 'email', 'rae@example.com'));

      await entry.signIn('111111');
      expect(entry.step, isA<AskingCode>().having((s) => s.why, 'why', contains('Invalid')));
      expect(store.read(), isNull);
      expect(door.galleys, isEmpty);

      await entry.signIn('246810');
      expect(store.read()?.token, _rae.token);
      final canvas = (entry.step as Entered).canvas;
      expect((canvas.signedIn?.alias, canvas.signedIn?.email), ('Rae', 'rae@example.com'));
      expect(canvas.reviewer, 'Rae');
      expect(door.galleys, [(_rae, 'g1')]);
      // The server signs with the alias; a typed name could only be refused.
      expect(() => canvas.reviewer = 'Someone', throwsStateError);
      expect(canvas.reviewer, 'Rae');
    });

    test('a second press while a request is out sends nothing', () async {
      final entry = entryOf(MemorySessionStore());
      await entry.start();
      final first = entry.sendCode('rae@example.com');
      expect(entry.busy, isTrue);
      await entry.sendCode('rae@example.com');
      await first;
      expect(door.requested, ['rae@example.com']);
      expect(entry.busy, isFalse);
    });

    test('an invited user joins by the alias they give, and not by a blank one', () async {
      door.standing_ = const InvitedTo();
      final entry = entryOf(MemorySessionStore(_rae));
      await entry.start();
      expect(entry.step, isA<AskingAlias>().having((s) => s.email, 'email', 'rae@example.com'));

      await entry.join('  ');
      expect(entry.step, isA<AskingAlias>().having((s) => s.why, 'why', isNotNull));
      expect(door.joined, isEmpty);

      await entry.join(' Rae ');
      expect(door.joined, [('g1', 'Rae')]);
      expect(entry.step, isA<Entered>());
    });
  });

  group('a kept sign-in', () {
    test('is renewed and kept again, and leads straight in', () async {
      final store = MemorySessionStore(_rae);
      final entry = entryOf(store);
      await entry.start();
      expect(store.read()?.token, _renewed.token);
      expect(entry.step, isA<Entered>());
      expect(door.galleys, [(_renewed, 'g1')]);
      expect(door.requested, isEmpty);
      expect(door.accessAsked, 0, reason: 'a kept sign-in renewed needs no new one');
    });

    test('that is not renewed says so, names whose it was, and is not forgotten', () async {
      door.refreshRefused = const Refused.environment(
        'The request requires valid record '
        'authorization token.',
      );
      final store = MemorySessionStore(_rae);
      final entry = entryOf(store);
      await entry.start();
      expect(
        entry.step,
        isA<AskingEmail>().having(
          (s) => s.why,
          'why',
          allOf(contains('rae@example.com'), contains('requires valid'), contains('Sign in')),
        ),
      );
      expect(store.read()?.token, _rae.token);
      expect(door.galleys, isEmpty);
    });

    test('is renewed every hour while the canvas is open, and the galley follows the renewal, '
        'and one another tab made', () async {
      final store = MemorySessionStore(_rae);
      final timers = <(Duration, void Function(), _Timer)>[];
      final entry = ServerEntry(
        door,
        store,
        address,
        every: (d, renew) {
          final t = _Timer();
          timers.add((d, renew, t));
          return t;
        },
      );
      addTearDown(entry.dispose);
      await entry.start();
      expect(entry.step, isA<Entered>());
      final (every, tick, timer) = timers.single;
      expect(every, SignIn.renewAfter);
      Session asks() => door.following.single();
      expect(asks(), _renewed);

      // The population, in order: what each renewal is made from, and what is asked as after.
      tick();
      await pumpEventQueue();
      expect(door.renewedFrom, ['t1', 't2']);
      expect((store.read()?.token, asks().token), ('t3', 't3'));

      // Another tab renewed it: taken up at once, and renewed from in turn.
      const theirs = Session(userId: 'u-rae', email: 'rae@example.com', token: 't7');
      store.write(theirs);
      expect(asks(), theirs);
      tick();
      await pumpEventQueue();
      expect(door.renewedFrom.last, 't7');
      expect((store.read()?.token, asks().token), ('t8', 't8'));

      // Someone else signed in in another tab: not taken up.
      const ben = Session(userId: 'u-ben', email: 'ben@example.com', token: 't50');
      store.write(ben);
      expect(asks().token, 't8');

      // A renewal refused is let be: nothing kept changes, and the canvas stays open.
      store.write(_renewed.copyWithToken('t8'));
      door.refreshRefused = const Refused.environment('refresh: the server is busy');
      tick();
      await pumpEventQueue();
      expect((store.read()?.token, asks().token), ('t8', 't8'));
      expect(entry.step, isA<Entered>());
      door.refreshRefused = null;

      // Opening the galley again starts no second renewal.
      await entry.retry();
      expect(timers, hasLength(1));

      // Signing out stops it. A renewal still out as the member signs out keeps nothing, and
      // one already due renews nothing.
      door.refreshHeld = Completer();
      tick();
      (entry.step as Entered).canvas.signedIn!.signOut();
      expect(timer.cancelled, isTrue);
      door.refreshHeld!.complete();
      await pumpEventQueue();
      expect(store.read(), isNull);
      door.refreshHeld = null;
      final renewals = door.renewedFrom.length;
      tick();
      await pumpEventQueue();
      expect(door.renewedFrom, hasLength(renewals));
      expect(store.read(), isNull);
    });

    test('stops renewing when the entry is done with', () async {
      final timers = <_Timer>[];
      final entry = ServerEntry(
        door,
        MemorySessionStore(_rae),
        address,
        every: (_, _) => _Timer()..also(timers.add),
      );
      await entry.start();
      entry.dispose();
      expect([for (final t in timers) t.cancelled], [true]);
    });

    test('is forgotten on signing out', () async {
      final store = MemorySessionStore(_rae);
      final entry = entryOf(store);
      await entry.start();
      (entry.step as Entered).canvas.signedIn!.signOut();
      expect(store.read(), isNull);
      expect(entry.step, isA<AskingEmail>().having((s) => s.why, 'why', isNull));
    });
  });

  group('behind Cloudflare Access', () {
    setUp(() => door.access = _rae);

    test('a new visit signs in with nothing typed, keeps the sign-in, and goes in', () async {
      final store = MemorySessionStore();
      final entry = entryOf(store);
      await entry.start();
      expect(entry.step, isA<Entered>());
      expect(store.read(), _rae);
      expect(door.galleys, [(_rae, 'g1')]);
      expect(door.accessAsked, 1);
      expect(door.requested, isEmpty);
    });

    test(
      'a refusal is the end of the way in, with the server\'s reason, and no email form',
      () async {
        door.accessRefused = const Refused.missing(
          'signing in through Cloudflare Access: rae@example.com is not invited to a galley',
        );
        final store = MemorySessionStore();
        final entry = entryOf(store);
        await entry.start();
        expect(
          entry.step,
          isA<Barred>().having((s) => s.message, 'message', contains('not invited')),
        );
        expect(store.read(), isNull);
        expect(door.galleys, isEmpty);
      },
    );

    test('a kept sign-in not renewed is replaced by a new one, with nothing typed', () async {
      door.refreshRefused = const Refused.environment('renewing: ${SignIn.ranOut}');
      const kept = Session(userId: 'u-rae', email: 'rae@example.com', token: 't0');
      final store = MemorySessionStore(kept);
      final entry = entryOf(store);
      await entry.start();
      expect(entry.step, isA<Entered>());
      expect(store.read(), _rae);
      expect(door.accessAsked, 1);
    });

    test('signing out says Access still knows them, and signs in again only when asked', () async {
      final store = MemorySessionStore();
      final entry = entryOf(store);
      await entry.start();
      (entry.step as Entered).canvas.signedIn!.signOut();
      expect(store.read(), isNull);
      expect(entry.step, isA<SignedOut>().having((s) => s.email, 'email', 'rae@example.com'));
      expect(door.accessAsked, 1, reason: 'not signed straight back in');
      await entry.retry();
      expect(entry.step, isA<Entered>());
      expect((door.accessAsked, store.read()), (2, _rae));
    });
  });

  group('a member not let in', () {
    test('is told why: revoked, or neither a member nor invited', () async {
      final cases = {
        RevokedFrom(_member(revoked: true)): ['revoked by its owner', 'What they wrote is kept'],
        const Outside(): ['not a member', '`galley invite rae@example.com`'],
      };
      for (final MapEntry(key: standing, value: says) in cases.entries) {
        door.standing_ = standing;
        final entry = entryOf(MemorySessionStore(_rae));
        await entry.start();
        expect(
          entry.step,
          isA<Barred>().having(
            (s) => s.message,
            'message',
            allOf([for (final s in says) contains(s)]),
          ),
          reason: '$standing',
        );
      }
      expect(door.galleys, isEmpty);
    });

    test('when the server does not say, is told that, and gets in on a retry', () async {
      door.standingRefused = const Refused.environment('connection refused');
      final entry = entryOf(MemorySessionStore(_rae));
      await entry.start();
      expect(
        entry.step,
        isA<Barred>().having((s) => s.message, 'message', contains('connection refused')),
      );
      door.standingRefused = null;
      await entry.retry();
      expect(entry.step, isA<Entered>());
    });
  });

  group('the bare address', () {
    GalleyPlace joined(String galley, String name) =>
        GalleyPlace(galley, name, Joined(_member(galley: galley)));
    setUp(() => address = MemoryPageAddress(Uri.parse('http://galley.test/')));

    test('signs in, and the one galley the user is in opens as its link would', () async {
      door.places_ = [joined('g7', 'Notes')];
      final entry = entryOf(MemorySessionStore());
      await entry.start();
      expect(entry.step, isA<AskingEmail>());
      await entry.sendCode('rae@example.com');
      await entry.signIn('246810');
      expect(entry.step, isA<Entered>());
      expect(address.uri, Uri.parse('http://galley.test/?galley=g7'));
      expect(address.replaced, hasLength(1));
      // Its standing is the one the server listed: not asked again.
      expect(door.asked, ['places']);
      expect(door.galleys, [(_rae, 'g7')]);
    });

    test('the one galley a user is only invited to asks their alias, and joins that one', () async {
      door
        ..places_ = [const GalleyPlace('g7', null, InvitedTo())]
        ..standing_ = const InvitedTo();
      final entry = entryOf(MemorySessionStore(_rae));
      await entry.start();
      expect(entry.step, isA<AskingAlias>());
      expect(address.uri.queryParameters, {'galley': 'g7'});
      await entry.join('Rae');
      expect(door.joined, [('g7', 'Rae')]);
      expect(entry.step, isA<Entered>());
      expect(door.galleys.single.$2, 'g7');
    });

    test('the one galley a user was revoked from says so, as its link would', () async {
      door.places_ = [GalleyPlace('g7', null, RevokedFrom(_member(revoked: true, galley: 'g7')))];
      final entry = entryOf(MemorySessionStore(_rae));
      await entry.start();
      expect(entry.step, isA<Barred>().having((s) => s.message, 'message', contains('revoked')));
      expect(address.uri.queryParameters, {'galley': 'g7'});
      expect(door.galleys, isEmpty);
    });

    test('several are listed as the server listed them, and the one chosen opens, its id in '
        'the address', () async {
      final places = [
        joined('g7', 'Notes'),
        const GalleyPlace('g8', null, InvitedTo()),
        joined('g9', 'Garden'),
      ];
      door.places_ = places;
      final entry = entryOf(MemorySessionStore(_rae));
      await entry.start();
      expect(entry.step, isA<Choosing>().having((s) => s.places, 'places', places));
      expect(address.replaced, isEmpty, reason: 'nothing is chosen until the user chooses');
      expect(door.galleys, isEmpty);

      await entry.choose(places[2]);
      expect(entry.step, isA<Entered>());
      expect(address.uri, Uri.parse('http://galley.test/?galley=g9'));
      expect(door.galleys, [(_renewed, 'g9')]);
      // Only one listed may be chosen, and only while choosing.
      expect(() => entry.choose(places[0]), throwsStateError);
    });

    test('a galley chosen keeps what else the address says', () async {
      address = MemoryPageAddress(Uri.parse('http://galley.test/?preview=a&round=2'));
      door.places_ = [joined('g7', 'Notes')];
      await entryOf(MemorySessionStore(_rae)).start();
      expect(address.uri.queryParameters, {'preview': 'a', 'round': '2', 'galley': 'g7'});
    });

    test('a user in none is told to ask a galley\'s owner, and asks no galley', () async {
      final entry = entryOf(MemorySessionStore(_rae));
      await entry.start();
      expect(
        entry.step,
        isA<Barred>().having(
          (s) => s.message,
          'message',
          allOf(contains('rae@example.com'), contains('not in a galley'), contains('owner')),
        ),
      );
      expect(address.replaced, isEmpty);
      expect(door.asked, ['places']);
      expect(door.galleys, isEmpty);
    });

    test('when the server does not list them, says so, and lists them on a retry', () async {
      door
        ..placesRefused = const Refused.environment('connection refused')
        ..places_ = [joined('g7', 'Notes'), joined('g9', 'Garden')];
      final entry = entryOf(MemorySessionStore(_rae));
      await entry.start();
      expect(
        entry.step,
        isA<Barred>().having((s) => s.message, 'message', contains('connection refused')),
      );
      door.placesRefused = null;
      await entry.retry();
      expect(entry.step, isA<Choosing>());
    });
  });

  group('the page', () {
    testWidgets('behind Cloudflare Access opens with nothing typed, and signed out, offers to '
        'sign in again', (tester) async {
      tester.view
        ..physicalSize = const Size(1600, 1000)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      door.access = _rae;
      final store = MemorySessionStore();
      final entry = entryOf(store);
      await tester.pumpWidget(ServerCanvasApp(entry: entry));
      await tester.pump();
      await tester.pump();
      expect(find.text('Mail me a code'), findsNothing);
      expect(find.text('Round 1 · 1 frame · 0 comments'), findsOneWidget);

      await tester.tap(find.text('Rae'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sign out'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Cloudflare Access'), findsOneWidget);
      expect(find.text('Mail me a code'), findsNothing);
      await tester.tap(find.text('Sign in again as rae@example.com'));
      await tester.pump();
      await tester.pump();
      expect(find.text('Round 1 · 1 frame · 0 comments'), findsOneWidget);
      entry.dispose();
    });

    testWidgets('asks for the email, then the code, and the canvas names the member with a way '
        'out', (tester) async {
      tester.view
        ..physicalSize = const Size(1600, 1000)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final store = MemorySessionStore();
      await tester.pumpWidget(ServerCanvasApp(entry: entryOf(store)));
      await tester.pump();
      expect(find.text('Mail me a code'), findsOneWidget);

      await tester.enterText(find.byType(TextField), 'rae@example.com');
      await tester.tap(find.text('Mail me a code'));
      await tester.pump();
      expect(find.text('A code was mailed to rae@example.com.'), findsOneWidget);

      await tester.enterText(find.byType(TextField), '246810');
      await tester.tap(find.text('Sign in'));
      await tester.pump();
      await tester.pump();
      expect(find.text('Rae'), findsOneWidget, reason: 'the toolbar names the member');
      expect(find.byTooltip('Signed in as rae@example.com'), findsOneWidget);
      // No name field: the server signs with the alias.
      expect(find.widgetWithText(TextField, 'Your name'), findsNothing);
      expect(find.text('Round 1 · 1 frame · 0 comments'), findsOneWidget);

      await tester.tap(find.text('Rae'));
      await tester.pumpAndSettle();
      expect(find.text('rae@example.com'), findsOneWidget, reason: 'the menu says who');
      await tester.tap(find.text('Sign out'));
      await tester.pumpAndSettle();
      expect(store.read(), isNull);
      expect(find.text('Mail me a code'), findsOneWidget);
    });

    testWidgets('at the bare address lists each galley, saying where the user stands, and opens '
        'the one tapped', (tester) async {
      tester.view
        ..physicalSize = const Size(1600, 1000)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      address = MemoryPageAddress(Uri.parse('http://galley.test/'));
      door.places_ = [
        GalleyPlace('g7', 'Notes', Joined(_member(galley: 'g7'))),
        const GalleyPlace('g8', null, InvitedTo()),
        GalleyPlace('g9', null, RevokedFrom(_member(galley: 'g9', revoked: true))),
        GalleyPlace('g6', null, Joined(_member(galley: 'g6'))),
      ];
      final entry = entryOf(MemorySessionStore(_rae));
      await tester.pumpWidget(ServerCanvasApp(entry: entry));
      await tester.pump();
      await tester.pump();
      expect(find.byType(ListTile), findsNWidgets(4));
      for (final (title, subtitle) in [
        ('Notes', 'You sign as Rae'),
        ('A galley you are invited to', 'Its name shows once you join'),
        ('A galley you signed in as Rae', 'Its owner revoked your access; what you wrote is kept'),
        ('A galley the server did not name (g6)', 'You sign as Rae'),
      ]) {
        expect(find.widgetWithText(ListTile, title), findsOneWidget, reason: title);
        expect(
          find.descendant(of: find.widgetWithText(ListTile, title), matching: find.text(subtitle)),
          findsOneWidget,
          reason: subtitle,
        );
      }

      await tester.tap(find.text('Notes'));
      await tester.pump();
      await tester.pump();
      expect(address.uri.queryParameters, {'galley': 'g7'});
      expect(find.text('Round 1 · 1 frame · 0 comments'), findsOneWidget);
      // Signed in, it renews every hour, as main.dart's entry does for the page's life.
      entry.dispose();
    });
  });
}

/// A timer that only says whether it was cancelled: the test runs what it would.
final class _Timer implements Timer {
  var cancelled = false;

  /// Hands itself to [f], and returns itself.
  _Timer also(void Function(_Timer) f) {
    f(this);
    return this;
  }

  @override
  void cancel() => cancelled = true;

  @override
  bool get isActive => !cancelled;

  @override
  int get tick => 0;
}

extension on Session {
  Session copyWithToken(String token) => Session(userId: userId, email: email, token: token);
}
