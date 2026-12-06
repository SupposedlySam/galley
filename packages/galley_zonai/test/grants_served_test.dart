/// Grants served by zonai (DESIGN D38): who may sign up uninvited and make galleys, given and
/// revoked by an admin while the server runs, with no restart. The operator's own owner, in
/// `GALLEY_OWNERS`, is the root admin no grant gives or takes away.
///
/// The tests run in order and share the server, as `served_test.dart`'s do.
@Timeout(Duration(minutes: 5))
library;

import 'package:test/test.dart';
import 'package:zonai_schema/zonai_schema.dart' as z;

import 'support/galley_api.dart';
import 'support/zonai_server.dart';

const rootEmail = 'root@root.example';
const devEmail = 'dev@example.com';
const leeEmail = 'lee@example.com';
const annEmail = 'ann@corp.example';
const benEmail = 'ben@corp.example';
const subEmail = 'sub@mail.corp.example';

/// zonai caches a reader's table access and scope for 5 seconds (`_tableAccessCacheTtl`,
/// 0.16.1), and a write does not clear it. Waited out where a step reads what a grant changed.
Future<void> accessCacheExpires() => Future<void>.delayed(const Duration(milliseconds: 5500));

void main() {
  late ZonaiServer server;
  late GalleyApi api;
  late Session root, dev, lee, ann;
  late String devGrant, leeGrant, corpGrant;

  setUpAll(() async {
    server = await ZonaiServer.start(owners: [rootEmail]);
    api = GalleyApi(server);
  });

  tearDownAll(() async {
    api.close();
    await server.stop();
  });

  tearDown(() => printOnFailure(server.log));

  Map<String, Object?> grant(String who, {String role = 'maker', String by = rootEmail}) => {
    'who': who,
    'role': role,
    'by': by,
    'revoked': false,
  };

  Future<int> make(Session who) async =>
      (await who.create('galleys', {'name': 'Mine', 'owner': who.id})).status;

  /// A galley made with its owner's seat, as the CLI makes one, so its owner can read it.
  Future<int> makeSeated(Session who) async {
    final id = z.Id.generate('ga');
    return (await who.batch([
      {
        'op': 'create',
        'table': 'galleys',
        'object': {'id': id, 'name': 'Seated', 'owner': who.id},
      },
      {
        'op': 'create',
        'table': 'members',
        'object': {'galley': id, 'user': who.id, 'role': 'owner', 'alias': 'Me', 'revoked': false},
      },
    ])).status;
  }

  Future<List<(Object?, Object?, Object?)>> listed(Session who) async => [
    for (final g in (await who.list('grants')).items) (g['who'], g['role'], g['revoked']),
  ];

  group('an email granted', () {
    test('is declined before it is granted', () async {
      root = await api.signIn(rootEmail);
      expect((await api.sendCode(devEmail)).status, 403);
    });

    test('signs up uninvited and makes a galley, with no restart', () async {
      final given = await root.create('grants', grant(devEmail));
      expect(given.status, 200, reason: '$given');
      devGrant = given.row['id']! as String;
      expect(given.row['by'], rootEmail);
      dev = await api.signIn(devEmail);
      expect(await makeSeated(dev), 200);
    });

    test('as a maker, neither reads the grants nor gives or revokes one', () async {
      expect((await dev.list('grants')).status, 403);
      expect((await dev.get('grants', devGrant)).status, 403);
      expect((await dev.create('grants', grant(leeEmail, by: devEmail))).status, 403);
      expect((await dev.set('grants', devGrant, 'revoked', true)).status, 403);
      // The population the refusals are of: the root reads the grant the maker could not.
      expect(await listed(root), [(devEmail, 'maker', 0)]);
    });
  });

  group('a domain granted', () {
    test('lets every address at it sign up and make a galley, and no subdomain\'s', () async {
      final given = await root.create('grants', grant('@corp.example'));
      expect(given.status, 200, reason: '$given');
      corpGrant = given.row['id']! as String;
      ann = await api.signIn(annEmail);
      expect(await make(ann), 200);
      expect((await api.sendCode(subEmail)).status, 403);
    });
  });

  group('a grant', () {
    test('is refused to a public mail domain, and as an admin to any domain', () async {
      final gmail = await root.create('grants', grant('@gmail.com'));
      expect(gmail.status, 400);
      expect(gmail.error, contains('anyone can have an address at gmail.com'));
      final admin = await root.create('grants', grant('@corp.example', role: 'admin'));
      expect(admin.status, 400);
      expect(admin.error, contains('an admin is one person'));
    });

    test('is to one form of an email, as maker or admin, and given as its giver', () async {
      final cased = await root.create('grants', grant('Lee@Example.com'));
      expect(cased.status, 400);
      expect(cased.error, contains('trimmed and in lower case'));
      expect((await root.create('grants', grant('lee'))).status, 400);
      expect((await root.create('grants', grant(leeEmail, role: 'boss'))).status, 400);
      expect((await root.create('grants', grant(leeEmail, by: devEmail))).status, 403);
      expect((await root.create('grants', {...grant(leeEmail), 'revoked': true})).status, 403);
    });

    test('is one standing per holder, and none to an owner the operator named', () async {
      final twice = await root.create('grants', grant(devEmail, role: 'admin'));
      expect(twice.status, 409);
      expect(twice.error, contains('holds a grant already'));
      final owner = await root.create('grants', grant(rootEmail));
      expect(owner.status, 409);
      expect(owner.error, contains('an owner the operator named'));
    });
  });

  group('an admin granted', () {
    test('reads every grant, and gives one as themselves', () async {
      final given = await root.create('grants', grant(leeEmail, role: 'admin'));
      expect(given.status, 200, reason: '$given');
      leeGrant = given.row['id']! as String;
      lee = await api.signIn(leeEmail);
      expect(
        await listed(lee),
        unorderedEquals([
          (devEmail, 'maker', 0),
          ('@corp.example', 'maker', 0),
          (leeEmail, 'admin', 0),
        ]),
      );
      expect((await lee.create('grants', grant('kim@example.com', by: rootEmail))).status, 403);
      expect((await lee.create('grants', grant('kim@example.com', by: leeEmail))).status, 200);
    });
  });

  group('a grant revoked', () {
    test('changes nothing else, and is never given back', () async {
      expect((await lee.set('grants', devGrant, 'role', 'admin')).status, 403);
      // A write that revokes nothing is no revoke.
      expect((await lee.set('grants', devGrant, 'revoked', false)).status, 403);
      expect((await lee.set('grants', devGrant, 'revoked', true)).status, 200);
      expect((await lee.set('grants', devGrant, 'revoked', false)).status, 403);
      expect((await lee.delete('grants', devGrant)).status, 403);
      expect((await root.delete('grants', devGrant)).status, 403);
    });

    test('stops the next galley at once, and leaves the ones made', () async {
      expect(await make(dev), 403);
      expect((await dev.list('galleys')).items, hasLength(1));
    });

    test('of a domain stops its makers and its sign-ups', () async {
      expect((await lee.set('grants', corpGrant, 'revoked', true)).status, 200);
      expect(await make(ann), 403);
      expect((await api.sendCode(benEmail)).status, 403);
    });

    test('is given again as a new grant, beside the one revoked', () async {
      expect((await lee.create('grants', grant(devEmail, by: leeEmail))).status, 200);
      expect(await make(dev), 200);
      expect([
        for (final g in await listed(lee))
          if (g.$1 == devEmail) g,
      ], unorderedEquals([(devEmail, 'maker', 1), (devEmail, 'maker', 0)]));
    });
  });

  group('an owner the operator named', () {
    test('is not revoked by any grant, nor locked out by the last admin\'s revoke', () async {
      final domain = await lee.create('grants', grant('@root.example', by: leeEmail));
      expect(domain.status, 200, reason: '$domain');
      expect((await lee.set('grants', domain.row['id']! as String, 'revoked', true)).status, 200);
      expect((await root.set('grants', leeGrant, 'revoked', true)).status, 200);
      await accessCacheExpires();
      expect((await lee.list('grants')).status, 403);
      expect(await make(lee), 403);
      // The root, every admin grant revoked, still makes galleys and still grants.
      expect(await make(root), 200);
      expect((await root.list('grants')).status, 200);
      expect((await root.create('grants', grant('ivy@example.com'))).status, 200);
    });
  });
}
