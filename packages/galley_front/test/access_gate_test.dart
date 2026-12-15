import 'dart:convert';

import 'package:galley_front/galley_front.dart';
import 'package:galley_server/testing.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

final served = TestKey.served;
final unserved = TestKey.unserved;
final small = TestKey.small;

void main() {
  final now = DateTime.utc(2026, 12, 15, 12);
  final access = testAccess();
  late List<TestKey> published;
  late int fetches;
  late DateTime clock;
  late AccessGate gate;

  setUp(() {
    published = [served, small];
    fetches = 0;
    clock = now;
    gate = AccessGate(
      access,
      MockClient((r) async {
        expect('${r.url}', '${access.certs}');
        fetches++;
        return http.Response(certsOf(published), 200);
      }),
      now: () => clock,
    );
  });

  Future<AccessIdentity> check(String? token) => gate.check({AccessGate.header: ?token});

  /// Why [token] is refused, or 'taken'.
  Future<String> verdict(String? token) async {
    try {
      await check(token);
      return 'taken';
    } on AccessRefused catch (e) {
      expect(e.answer.status, 403);
      return e.reason;
    }
  }

  test('a token Access signed is taken, and names the person it proved', () async {
    final who = await check(served.sign(claimsFor(access, email: ' Rae@Example.com', now: now)));
    expect(who.email, 'rae@example.com');
    expect(fetches, 1);
    // Positive control for each refusal below: one claim changed from this is refused.
    expect(await verdict(served.sign(claimsFor(access, now: now))), 'taken');
  });

  test('a service token is taken, and names nobody', () async {
    final who = await check(served.sign(claimsFor(access, email: null, now: now)));
    expect(who.email, isNull);
    // Nor does a blank email name anybody: it is not read as the person "".
    final blank = await check(served.sign(claimsFor(access, email: '  ', now: now)));
    expect(blank.email, isNull);
  });

  test('every token that is not Access\'s, for this application, now, is refused', () async {
    Map<String, Object?> claims([Map<String, Object?> change = const {}]) => {
      ...claimsFor(access, now: now),
      ...change,
    };
    final good = served.sign(claims());
    final [head, body, _] = good.split('.');
    final [_, _, otherSignature] = served.sign(claims({'email': 'mallory@example.com'})).split('.');
    final forgedBody = base64Url
        .encode(utf8.encode(jsonEncode(claims({'email': 'mallory@example.com'}))))
        .replaceAll('=', '');
    final at = now.millisecondsSinceEpoch ~/ 1000;
    const prefix = 'This server is behind Cloudflare Access, and ';
    final refused = {
      'no header': null,
      'empty': '  ',
      'not a JWT': 'abc.def',
      'not base64': '$head.$body.!!!',
      'none alg': served.sign(claims(), header: {'alg': 'none', 'kid': served.kid}),
      'HS256': served.sign(claims(), header: {'alg': 'HS256', 'kid': served.kid}),
      'no kid': served.sign(claims(), header: {'alg': 'RS256'}),
      'unserved key': unserved.sign(claims()),
      'unserved key, served kid': unserved.sign(
        claims(),
        header: {'alg': 'RS256', 'kid': served.kid},
      ),
      'another token\'s signature': '$head.$body.$otherSignature',
      'body changed': '$head.$forgedBody.${good.split('.')[2]}',
      'wrong audience': served.sign(
        claims({
          'aud': ['aud-2'],
        }),
      ),
      'audience as a string, wrong': served.sign(claims({'aud': 'aud-2'})),
      'no audience': served.sign(claims({'aud': null})),
      'wrong issuer': served.sign(claims({'iss': 'https://other.cloudflareaccess.com'})),
      'expired': served.sign(claims({'exp': at - 31})),
      'no expiry': served.sign(claims({'exp': null})),
      'not yet': served.sign(claims({'nbf': at + 31})),
      // Published, and signed by, but under 2048 bits: not a key to trust.
      'small key': small.sign(claims()),
      // The same number, a byte longer: a signature is exactly the key's length (RFC 8017 8.2.2).
      'signature padded': served.sign(claims(), signature: (s) => [0, ...s]),
      // A block whose digest is right but whose padding is not, as a forger would leave it:
      // the whole block is compared, not the digest found at its end.
      'padding not 0xff': served.sign(claims(), block: (b) => [...b]..[5] = 0x00),
      'padding not 0x01': served.sign(claims(), block: (b) => [...b]..[1] = 0x02),
    };
    expect(
      {for (final MapEntry(:key, :value) in refused.entries) key: await verdict(value)},
      {
        'no header': '${prefix}it carries no Cloudflare Access token: reach it through Access.',
        'empty': '${prefix}it carries no Cloudflare Access token: reach it through Access.',
        'not a JWT': '${prefix}its Cloudflare Access token is not a JWT.',
        'not base64': '${prefix}its Cloudflare Access token is not a JWT.',
        'none alg': '${prefix}its Cloudflare Access token is not signed RS256.',
        'HS256': '${prefix}its Cloudflare Access token is not signed RS256.',
        'no kid': '${prefix}its Cloudflare Access token names no key.',
        'unserved key':
            '${prefix}its Cloudflare Access token is signed by a key the team does not publish.',
        'unserved key, served kid':
            '${prefix}its Cloudflare Access token\'s signature does not verify.',
        'another token\'s signature':
            '${prefix}its Cloudflare Access token\'s signature does not verify.',
        'body changed': '${prefix}its Cloudflare Access token\'s signature does not verify.',
        'wrong audience': '${prefix}its Cloudflare Access token is for another application.',
        'audience as a string, wrong':
            '${prefix}its Cloudflare Access token is for another application.',
        'no audience': '${prefix}its Cloudflare Access token is for another application.',
        'wrong issuer': '${prefix}its Cloudflare Access token is from another team.',
        'expired': '${prefix}its Cloudflare Access token has run out: sign in to Access again.',
        'no expiry': '${prefix}its Cloudflare Access token says no time it runs out.',
        'not yet': '${prefix}its Cloudflare Access token is not good yet.',
        'small key':
            '${prefix}its Cloudflare Access token is signed by a key the team does not publish.',
        'signature padded': '${prefix}its Cloudflare Access token\'s signature does not verify.',
        'padding not 0xff': '${prefix}its Cloudflare Access token\'s signature does not verify.',
        'padding not 0x01': '${prefix}its Cloudflare Access token\'s signature does not verify.',
      },
    );
  });

  test('the clocks may differ by the leeway, and an audience may be one string', () async {
    final at = now.millisecondsSinceEpoch ~/ 1000;
    Map<String, Object?> claims(Map<String, Object?> change) => {
      ...claimsFor(access, now: now),
      ...change,
    };
    expect(
      [
        await verdict(served.sign(claims({'exp': at - 30}))),
        await verdict(served.sign(claims({'nbf': at + 30}))),
        await verdict(served.sign(claims({'aud': 'aud-1'}))),
        await verdict(served.sign(claims({'nbf': null}))),
      ],
      ['taken', 'taken', 'taken', 'taken'],
    );
  });

  test('a key not seen is fetched again, but not more than once in the wait', () async {
    expect(await verdict(served.sign(claimsFor(access, now: now))), 'taken');
    expect(fetches, 1);
    // Rotated: the team now publishes a key it did not, and a token signed by it arrives.
    published = [served, unserved];
    expect(await verdict(unserved.sign(claimsFor(access, now: now))), contains('not publish'));
    expect(fetches, 1, reason: 'fetched under 30 seconds ago, so not again');
    clock = now.add(const Duration(seconds: 30));
    expect(await verdict(unserved.sign(claimsFor(access, now: now))), 'taken');
    expect(fetches, 2);
    // A known key is never a fetch.
    expect(await verdict(served.sign(claimsFor(access, now: now))), 'taken');
    expect(fetches, 2);
  });

  test('a key the team stopped publishing is no longer taken', () async {
    published = [served, unserved];
    expect(await verdict(unserved.sign(claimsFor(access, now: now))), 'taken');
    published = [served];
    clock = now.add(const Duration(minutes: 1));
    // A token naming a key not seen fetches again; the fetch drops the one withdrawn.
    final other = served.sign(claimsFor(access, now: now), header: {'alg': 'RS256', 'kid': 'new'});
    expect(await verdict(other), contains('not publish'));
    expect(await verdict(unserved.sign(claimsFor(access, now: now))), contains('not publish'));
  });

  test('keys that cannot be fetched refuse with 503, and the status says so', () async {
    final down = AccessGate(access, MockClient((_) async => http.Response('nope', 500)));
    try {
      await down.check({AccessGate.header: served.sign(claimsFor(access, now: DateTime.now()))});
      fail('taken with no keys');
    } on AccessRefused catch (e) {
      expect(e.answer.status, 503);
      expect(e.reason, 'the Cloudflare Access keys at ${access.certs} answered 500');
    }
    expect(await down.problem(), 'the Cloudflare Access keys at ${access.certs} answered 500');
    expect(await gate.problem(), isNull);
  });
}
