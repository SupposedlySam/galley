import 'package:galley_core/galley_core.dart';
import 'package:galley_server/galley_server.dart';
import 'package:galley_server/testing.dart';
import 'package:test/test.dart';

// Who a grant is to and what it lets an email do (DESIGN D38), and ServerGrants against a
// server held in memory. Who the server lets read and give grants is galley_zonai's rules,
// tested against zonai serving them.

void main() {
  group('Grants.whoOf', () {
    test('is an email or @ and a domain, trimmed and in lower case', () {
      expect(
        [
          ' Dev@Example.COM ',
          '@Corp.Example',
          'a.b+c@mail.corp.example',
          '@my-org.co.uk',
        ].map(Grants.whoOf),
        ['dev@example.com', '@corp.example', 'a.b+c@mail.corp.example', '@my-org.co.uk'],
      );
    });

    test('refuses what is neither, naming it', () {
      for (final (text, said) in [
        ('dev', '"dev" is not an email'),
        ('dev@example', '"dev@example" is not an email'),
        ('', '"" is not an email'),
        ('@', '"@" is not @ and a domain'),
        ('@corp', '"@corp" is not @ and a domain'),
        ('@corp..example', 'is not @ and a domain'),
        ('@a@corp.example', 'is not @ and a domain'),
      ]) {
        expect(
          () => Grants.whoOf(text),
          throwsA(
            isA<Refused>()
                .having((r) => r.kind, 'kind', RefusalKind.invalid)
                .having((r) => r.message, 'message', contains(said)),
          ),
          reason: text,
        );
      }
    });

    test('refuses every public mail domain, and only as a domain', () {
      expect(Grants.publicDomains, hasLength(20));
      for (final domain in Grants.publicDomains) {
        expect(
          () => Grants.whoOf('@${domain.toUpperCase()}'),
          throwsA(isA<Refused>().having((r) => r.message, 'message', contains(domain))),
        );
        // A person at one is granted by their email.
        expect(Grants.whoOf('someone@$domain'), 'someone@$domain');
      }
      // The population the refusal is of: an organisation's domain is granted.
      expect(Grants.whoOf('@gmail.example'), '@gmail.example');
    });
  });

  test('Grants.covering is the email and its own domain, not a parent\'s', () {
    expect(Grants.covering(' Ann@Corp.Example'), ['ann@corp.example', '@corp.example']);
    expect(Grants.covering('sub@mail.corp.example'), [
      'sub@mail.corp.example',
      '@mail.corp.example',
    ]);
  });

  group('Grants.roleOf', () {
    GrantRole? roleOf(String email, List<GrantRole> granted) =>
        Grants.roleOf(email, owners: {'root@example.com'}, granted: granted);

    test('is admin for an owner the operator named, whatever is granted', () {
      expect(roleOf('Root@Example.com', []), GrantRole.admin);
      expect(roleOf('root@example.com', [GrantRole.maker]), GrantRole.admin);
    });

    test('is the most granted, or nothing', () {
      expect(roleOf('dev@example.com', []), isNull);
      expect(roleOf('dev@example.com', [GrantRole.maker]), GrantRole.maker);
      expect(roleOf('dev@example.com', [GrantRole.maker, GrantRole.admin]), GrantRole.admin);
      expect(roleOf('dev@example.com', [GrantRole.admin, GrantRole.maker]), GrantRole.admin);
    });
  });

  group('ServerGrants', () {
    late MemoryServer server;
    late ServerGrants root;

    setUp(() {
      server = MemoryServer()..owners.add('root@example.com');
      root = ServerGrants(server.as(server.user('root@example.com')));
    });

    test('grants the form whoOf makes, as its giver, and refuses an admin by domain before '
        'asking', () async {
      final g = await root.grant(' Lee@Example.com', role: GrantRole.admin);
      expect(
        (g.who, g.role, g.by, g.revoked),
        ('lee@example.com', GrantRole.admin, 'root@example.com', false),
      );
      await expectLater(
        root.grant('@corp.example', role: GrantRole.admin),
        throwsA(isA<Refused>().having((r) => r.message, 'message', contains('one person'))),
      );
      await expectLater(root.grant('@gmail.com'), throwsA(isA<Refused>()));
      expect(server.grants.map((g) => g.who), ['lee@example.com']);
      // An admin granted grants in turn.
      final lee = ServerGrants(server.as(server.user('lee@example.com')));
      expect((await lee.grant('@corp.example')).by, 'lee@example.com');
    });

    test('ungrant revokes every standing grant to one holder, and leaves them listed', () async {
      await root.grant('dev@example.com');
      await root.grant('@corp.example');
      final revoked = await root.ungrant('DEV@example.com');
      expect(revoked.map((g) => (g.who, g.revoked)), [('dev@example.com', true)]);
      await expectLater(
        root.ungrant('dev@example.com'),
        throwsA(
          isA<Refused>()
              .having((r) => r.kind, 'kind', RefusalKind.missing)
              .having((r) => r.message, 'message', contains('holds no grant')),
        ),
      );
      await root.grant('dev@example.com');
      expect((await root.list()).map((g) => (g.who, g.revoked)), [
        ('dev@example.com', true),
        ('@corp.example', false),
        ('dev@example.com', false),
      ]);
    });

    test('are refused to a maker, and to an admin once revoked', () async {
      await root.grant('dev@example.com');
      await root.grant('lee@example.com', role: GrantRole.admin);
      final dev = ServerGrants(server.as(server.user('dev@example.com')));
      final lee = ServerGrants(server.as(server.user('lee@example.com')));
      await expectLater(dev.list(), throwsA(isA<Refused>()));
      await expectLater(dev.grant('kim@example.com'), throwsA(isA<Refused>()));
      expect(await lee.list(), hasLength(2));
      await root.ungrant('lee@example.com');
      await expectLater(lee.list(), throwsA(isA<Refused>()));
      // An owner the operator named holds no grant, and stays an admin.
      await expectLater(root.ungrant('root@example.com'), throwsA(isA<Refused>()));
      expect(await root.list(), hasLength(2));
    });
  });
}
