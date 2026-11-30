/// A round reviewed whole through the front door, by galley_server's own clients (RoundPush,
/// ServerGalley, ServerAccount) as the CLI and the canvas use them, in front of Galley's zonai
/// project served as it ships.
///
/// galley_server's tests prove what each client makes of an answer, on a server held in
/// memory; galley_zonai's prove what zonai answers a raw request. These prove the two meet:
/// that what the clients send is what the rules take, and what the rules answer is what the
/// clients read, bytes included, which only the door serves. served_test asserts the door
/// itself.
///
/// The tests run in order and share the servers.
@Timeout(Duration(minutes: 6))
library;

import 'package:galley_core/galley_core.dart';
import 'package:galley_server/galley_server.dart';
import 'package:test/test.dart';

import '../../galley_server/test/round_fixture.dart';
import '../../galley_zonai/test/support/zonai_server.dart';
import 'support/front_server.dart';

const ownerEmail = 'owner@example.com';

/// zonai caches a reader's scope for 5 seconds (galley_zonai's served_test).
Future<void> scopeCacheExpires() => Future<void>.delayed(const Duration(milliseconds: 5500));

void main() {
  late ZonaiServer zonai;
  late FrontServer front;
  late ZonaiConnection client;
  late Session owner;

  Future<Session> signIn(String email) async {
    final seen = zonai.sink.messages.length;
    await client.auth.sendCode(email);
    final mail = await zonai.sink.next(email, seen: seen);
    return client.auth.signIn(email, mail.code);
  }

  /// A galley named [name] of the owner's, which [reviewer] has joined as [alias].
  Future<({ServerGalley owner, ServerGalley reviewer, Session session})> galleyWith(
    String name,
    String reviewer, {
    required String alias,
  }) async {
    final id = await ServerAccount(client.as(owner)).create(name, alias: 'Owner');
    await GalleyMembers(client.as(owner), galleyId: id).invite(reviewer);
    final session = await signIn(reviewer);
    await ServerAccount(client.as(session)).join(id, alias: alias);
    await scopeCacheExpires();
    return (
      owner: ServerGalley(client.as(owner), galleyId: id),
      reviewer: ServerGalley(client.as(session), galleyId: id),
      session: session,
    );
  }

  /// [content] pushed whole by the owner to [galley]: made, filed, its bytes put through the
  /// door, and finished carrying every mark.
  Future<Pushed> push(ServerGalley galley, [Map<String, List<int>>? content]) async {
    final (:frames, :files, :round) = await pushable(content ?? roundFiles());
    return RoundPush(galley).push(frames: frames, files: files, round: round);
  }

  setUpAll(() async {
    zonai = await ZonaiServer.start(owners: [ownerEmail], project: '../galley_zonai');
    front = await FrontServer.start(zonai, page: '<html></html>');
    // At the door, as the CLI and the canvas reach Galley; never zonai.
    client = ZonaiConnection(front.url);
    owner = await signIn(ownerEmail);
  });

  tearDownAll(() async {
    client.close();
    await front.stop();
    await zonai.stop();
  });

  tearDown(() {
    printOnFailure(front.log);
    printOnFailure(zonai.log);
  });

  test('a round is pushed, then a reviewer reads it whole, bytes and all; a mark is raised, '
      'answered, carried into the next round, and verified there', () async {
    final g = await galleyWith('Reviewed', 'rae@example.com', alias: 'Rae');
    final first = await push(g.owner);
    expect((first.number, first.resumed), (1, false));
    expect(first.carried, isEmpty);
    await scopeCacheExpires();

    expect(await g.reviewer.rounds(), [1]);
    final stored = await g.reviewer.round(1);
    expect(stored.frames.single.tree!.nodes.map((n) => n.type), ['App', 'FilledButton']);
    // The image, which the round's JSON does not hold: read through the door by its name.
    final asRae = client.as(g.session);
    final row = (await asRae.rounds(g.owner.galleyId)).single;
    final image = (await asRae.files(row.id)).singleWhere((f) => f.path == 'frames/0.png');
    expect(await asRae.bytes(image.sha256), roundFiles()['frames/0.png']);

    final raised = await g.reviewer.raise(
      frame: home,
      target: const AtPoint(20, 20),
      note: 'The button is too tight',
      by: 'Rae',
    );
    expect((raised.round, raised.node.type, raised.mark.by), (1, 'FilledButton', 'Rae'));
    expect(raised.mark.at.isUtc, isTrue);
    await expectLater(
      g.reviewer.record(raised.mark.id, (at) => Verified(by: 'Rae', at: at)),
      throwsA(isA<Refused>()),
      reason: 'nothing is answered yet',
    );
    final answered = await g.owner.record(
      raised.mark.id,
      (at) => Answered(
        Answer.wontFix(note: 'It is the system size'),
        by: 'Owner',
        at: at,
      ),
    );
    expect(answered.status, MarkStatus.answered);

    final second = await push(g.owner, roundFiles(note: 'second'));
    expect(second.number, 2);
    expect(second.carried.map((c) => (c.mark.id, c.placement.name)), [(raised.mark.id, 'exact')]);
    await scopeCacheExpires();

    final verified = await g.reviewer.record(raised.mark.id, (at) => Verified(by: 'Rae', at: at));
    expect(verified.status, MarkStatus.verified);
    final now = (await g.reviewer.marks()).whole;
    expect(now.map((p) => (p.mark.id, p.round, p.raisedIn)), [(raised.mark.id, 2, 1)]);
    expect(now.single.mark.history.map((e) => (e.runtimeType, e.by)), [
      (Answered, 'Owner'),
      (Verified, 'Rae'),
    ]);
    expect(await g.reviewer.rounds(), [1, 2]);
  });

  test('a finish that leaves a mark out is refused by the server; the push of the same files '
      'finishes the round, carrying it', () async {
    final g = await galleyWith('Carried', 'cy@example.com', alias: 'Cy');
    await push(g.owner);
    await scopeCacheExpires();
    final raised = await g.reviewer.raise(
      frame: home,
      target: const AtPoint(20, 20),
      note: 'Grey',
      by: 'Cy',
    );

    // Round 2 begun and filed by hand, its bytes already stored by round 1, and finished
    // placing nothing.
    final store = client.as(owner);
    final (:frames, :files, :round) = await pushable(roundFiles());
    final manifest = [
      for (final f in files) RoundFile(path: f.path, sha256: f.sha256, size: f.size),
    ];
    final id = await store.createRound(
      g.owner.galleyId,
      number: 2,
      frames: [for (final f in frames) '$f'],
      manifest: manifest,
    );
    for (final f in manifest) {
      await store.addFiles(id, [f]);
    }
    await expectLater(store.finishRound(id, Placements(const [])), throwsA(isA<Refused>()));
    expect(await g.owner.rounds(), [1], reason: 'round 2 was not finished');

    final pushed = await push(g.owner);
    expect((pushed.number, pushed.resumed), (2, true));
    expect(pushed.carried.map((c) => c.mark.id), [raised.mark.id]);
    expect(await g.owner.rounds(), [1, 2]);
  });

  test('a reviewer is told the round they opened before this one, and two tabs at once keep '
      'one visit', () async {
    final g = await galleyWith('Visited', 'kit@example.com', alias: 'Kit');
    ServerGalley tab() => ServerGalley(client.as(g.session), galleyId: g.owner.galleyId);
    await push(g.owner);
    await scopeCacheExpires();

    await expectLater(
      tab().opened(1, by: 'Rae'),
      throwsA(isA<Refused>().having((e) => e.message, 'message', contains('as Kit, not Rae'))),
    );
    await expectLater(
      tab().opened(2, by: 'Kit'),
      throwsA(isA<Refused>().having((e) => e.kind, 'kind', RefusalKind.missing)),
    );
    final seat = (await client.as(g.session).memberships()).single;
    expect(await client.as(g.session).visit(seat.id), isNull, reason: 'neither refusal wrote one');

    // Two tabs at once on a first visit make one row: a chain of two heads would not read.
    expect(await Future.wait([tab().opened(1, by: 'Kit'), tab().opened(1, by: 'Kit')]), [
      null,
      null,
    ]);
    final first = (await client.as(g.session).visit(seat.id))!.visit;
    expect((first.latest, first.before), (1, null));
    expect(await tab().opened(1, by: 'Kit'), isNull, reason: 'a reload');

    await push(g.owner);
    await push(g.owner);
    await scopeCacheExpires();
    expect(await tab().opened(3, by: 'Kit'), 1);
    expect(await tab().opened(3, by: 'Kit'), 1, reason: 'a reload shows the same changes');
    expect(await tab().opened(2, by: 'Kit'), 1, reason: 'an older round moves nothing');

    // Both tabs read the visit to round 3 and send round 4's: one is refused, reads again,
    // and finds its visit kept by the other.
    await push(g.owner);
    await scopeCacheExpires();
    expect(await Future.wait([tab().opened(4, by: 'Kit'), tab().opened(4, by: 'Kit')]), [3, 3]);
    final last = (await client.as(g.session).visit(seat.id))!.visit;
    expect((last.latest, last.before), (4, 3));
  });
}
