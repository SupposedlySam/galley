import 'package:galley_core/galley_core.dart';
import 'package:galley_server/galley_server.dart';
import 'package:galley_server/testing.dart';
import 'package:test/test.dart';

import 'round_fixture.dart';

// GalleyMembers and ServerAccount against a server held in memory: what they ask, and what
// they make of the answers. Who the server lets do each is galley_zonai's rules, tested
// against zonai serving them.

void main() {
  late MemoryServer server;
  setUp(() => server = MemoryServer());

  ServerAccount account(Session session) => ServerAccount(server.as(session));

  test('where a user stands: outside, invited, joined, revoked, and joined again', () async {
    final owner = server.user('owner@x.test');
    final id = await account(owner).create('Stand', alias: 'O');
    final other = await account(owner).create('Other', alias: 'O');
    final members = GalleyMembers(server.as(owner), galleyId: id);
    final user = server.user('stander@x.test');
    Future<String> of(String galley) async => switch (await account(user).standingIn(galley)) {
      Joined(:final member) => 'joined ${member.alias}',
      RevokedFrom(:final member) => 'revoked ${member.alias}',
      InvitedTo() => 'invited',
      Outside() => 'outside',
    };
    expect(await of(id), 'outside');
    await members.invite('stander@x.test');
    expect(await of(id), 'invited');
    // An invite is to one galley: the owner's other one is still outside.
    expect(await of(other), 'outside');
    await account(user).join(id, alias: 'S');
    expect(await of(id), 'joined S');
    await members.setRevoked('S');
    expect(await of(id), 'revoked S');
    await members.setRevoked('S', revoked: false);
    expect(await of(id), 'joined S');
    expect(await of(other), 'outside');
  });

  test('the galleys a user stands in: each seat with its standing, a name only where they may '
      'read it, then each invite; and none for a stranger', () async {
    final owner = server.user('owner@x.test');
    final kept = await account(owner).create('Kept', alias: 'O');
    final lost = await account(owner).create('Lost', alias: 'O');
    final asked = await account(owner).create('Asked', alias: 'O');
    final unasked = await account(owner).create('Unasked', alias: 'O');
    final user = server.user('placed@x.test');
    for (final g in [kept, lost, asked]) {
      await GalleyMembers(server.as(owner), galleyId: g).invite('placed@x.test');
    }
    await account(user).join(kept, alias: 'K');
    await account(user).join(lost, alias: 'L');
    await GalleyMembers(server.as(owner), galleyId: lost).setRevoked('L');

    String of(GalleyPlace p) => switch (p.standing) {
      Joined(:final member) => '${p.galley} ${p.name} joined ${member.alias}',
      RevokedFrom(:final member) => '${p.galley} ${p.name} revoked ${member.alias}',
      InvitedTo() => '${p.galley} ${p.name} invited',
      Outside() => '${p.galley} ${p.name} outside',
    };
    // A revoked member, and one only invited, may not read the galley, so its name is not
    // theirs to be shown; the galley the owner never invited them to is not among them.
    expect((await account(user).places()).map(of), [
      '$kept Kept joined K',
      '$lost null revoked L',
      '$asked null invited',
    ]);
    // The owner's own: every galley, each by name.
    expect((await account(owner).places()).map(of), [
      '$kept Kept joined O',
      '$lost Lost joined O',
      '$asked Asked joined O',
      '$unasked Unasked joined O',
    ]);
    expect(await account(server.user('stranger@x.test')).places(), isEmpty);
  });

  test('a galley is made with its owner, who invites a reviewer, who joins it by the invite, '
      'once', () async {
    final owner = server.user('maker@x.test');
    final id = await account(owner).create('Made', alias: 'Maker');
    expect(server.galleys, {id: 'Made'});
    expect((await account(owner).memberships()).map((m) => (m.galley, m.alias, m.role)), [
      (id, 'Maker', MemberRole.owner),
    ]);

    final members = GalleyMembers(server.as(owner), galleyId: id);
    // The email is invited in the one form a sign-in makes of it.
    await members.invite('  Joiner@X.TEST ');
    expect(server.invites.map((i) => (i.galley, i.email)), [(id, 'joiner@x.test')]);
    final joiner = server.user('joiner@x.test');
    expect(await account(joiner).invites(), [id]);
    expect(await account(joiner).memberships(), isEmpty);
    final joined = await account(joiner).join(id, alias: 'Jo');
    expect((joined.alias, joined.role, joined.revoked), ('Jo', MemberRole.reviewer, false));
    // The invite is taken: a second join has none to use.
    expect(await account(joiner).invites(), isEmpty);
    await expectLater(account(joiner).join(id, alias: 'Jo2'), throwsA(isA<Refused>()));
    expect((await members.members()).map((m) => (m.alias, m.role.name, m.revoked)), [
      ('Maker', 'owner', false),
      ('Jo', 'reviewer', false),
    ]);
  });

  test('a revoked reviewer is told so, not shown an empty galley, and a restored one reads '
      'it again', () async {
    final owner = server.user('owner@x.test');
    final g = server.galley('G', owner: owner, alias: 'Owner');
    final rae = server.reviewer(g, 'rae@x.test', alias: 'Rae');
    server.round(g, 1, roundFiles(), placements: {'placements': <Object?>[]});
    final members = GalleyMembers(server.as(owner), galleyId: g);
    // A fresh reader each time: what one read before is not what the server says now.
    ServerGalley read(Session session) => ServerGalley(server.as(session), galleyId: g);
    expect(await read(rae).rounds(), [1]);

    final revoked = await members.setRevoked('Rae');
    expect(revoked.revoked, isTrue);
    final isRevoked = throwsA(
      isA<Refused>()
          .having((r) => r.kind, 'kind', RefusalKind.missing)
          .having((r) => r.message, 'message', contains('revoked')),
    );
    await expectLater(read(rae).rounds(), isRevoked);
    await expectLater(read(rae).marks(), isRevoked);
    await expectLater(read(rae).round(1), isRevoked);
    expect(await read(owner).rounds(), [1], reason: 'the owner still reads the galley whole');

    await members.setRevoked('Rae', revoked: false);
    expect(await read(rae).rounds(), [1]);
  });

  test('revoking an alias the galley has none of is refused, naming every member', () async {
    final owner = server.user('owner@x.test');
    final g = server.galley('G', owner: owner, alias: 'Owner');
    server.reviewer(g, 'rae@x.test', alias: 'Rae');
    await expectLater(
      GalleyMembers(server.as(owner), galleyId: g).setRevoked('Nobody'),
      throwsA(
        isA<Refused>()
            .having((r) => r.kind, 'kind', RefusalKind.missing)
            .having((r) => r.message, 'message', contains('its members are Owner, Rae')),
      ),
    );
    expect(server.members.map((m) => m.revoked), [false, false]);
  });

  test('an empty galley is empty for a member', () async {
    final owner = server.user('owner@x.test');
    final g = server.galley('G', owner: owner, alias: 'Owner');
    final rae = ServerGalley(
      server.as(server.reviewer(g, 'rae@x.test', alias: 'Rae')),
      galleyId: g,
    );
    expect(await rae.rounds(), isEmpty);
    expect((await rae.marks()).whole, isEmpty);
  });
}
