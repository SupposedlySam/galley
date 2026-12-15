import 'dart:convert';
import 'dart:typed_data';

import 'package:galley_core/galley_core.dart';
import 'package:galley_server/galley_server.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

// ZonaiConnection on the wire: what it asks of a zonai server, and what it makes of what it is
// answered. The server is a MockClient answering as zonai does (its `{data}` envelope, its
// `{error: {code, message}}` refusals, rows as SQLite holds them).
//
// What zonai itself answers, and whether these forms are its forms, is learned served:
// galley_zonai's store_served_test runs this same client against the real server. These ask
// what no server can be made to answer on cue: a page boundary, a proxy's HTML, a cut-off
// connection, a chain of visits with two heads.

const _session = Session(userId: 'u1', email: 'rae@x.test', token: 'tok');
final _sha = 'c' * 64;

/// A member row as SQLite holds it: `revoked` a 0, `created` milliseconds.
Map<String, Object?> _memberRow(int i) => {
  'id': 'me$i',
  'galley': 'ga1',
  'user': 'u$i',
  'role': 'reviewer',
  'alias': 'R$i',
  'revoked': 0,
  'created': 1795977999564 + i,
};

http.Response _data(Object? data) =>
    http.Response(jsonEncode({'data': data}), 200, headers: {'content-type': 'application/json'});

http.Response _error(int status, String message, {String code = 'refused'}) => http.Response(
  jsonEncode({
    'error': {'code': code, 'message': message},
  }),
  status,
  headers: {'content-type': 'application/json'},
);

Matcher _refused(RefusalKind kind, [Object? message = anything]) =>
    isA<Refused>().having((r) => r.kind, 'kind', kind).having((r) => r.message, 'message', message);

void main() {
  late List<http.Request> sent;
  late http.Response Function(http.Request) answer;
  late ZonaiConnection zonai;
  late GalleyStore store;

  /// The JSON body of a GET [request], which zonai_client sends as `?body=`.
  Map<String, Object?> query(http.Request request) =>
      (jsonDecode(request.url.queryParameters['body']!) as Map).cast();

  setUp(() {
    sent = [];
    answer = (_) => throw StateError('nothing is expected to be asked');
    zonai = ZonaiConnection(
      Uri.parse('https://galley.test'),
      client: MockClient((request) async {
        sent.add(request);
        return answer(request);
      }),
    );
    store = zonai.as(_session);
  });

  tearDown(() => zonai.close());

  group('a list', () {
    test('is read page by page, in a stable order, until a short page', () async {
      answer = (request) {
        final offset = query(request)['offset']! as int;
        final count = offset == 0 ? 500 : 1;
        return _data({
          'items': [for (var i = 0; i < count; i++) _memberRow(offset + i)],
          'total': 501,
        });
      };
      final members = await store.members('ga1');
      expect(members, hasLength(501));
      expect({for (final m in members) m.id}, hasLength(501), reason: 'none repeated');
      expect([for (final r in sent) query(r)['offset']], [0, 500]);
      for (final r in sent) {
        expect(
          (r.method, r.url.path, r.headers['authorization']),
          ('GET', '/db/list', 'Bearer tok'),
        );
        final body = query(r);
        expect((body['table'], body['limit']), ('members', 500));
        expect(
          body['where'],
          isA<Map<String, Object?>>().having((w) => '$w', 'where', contains('ga1')),
        );
        expect(
          [for (final t in body['order_by']! as List) (t as Map)['column']],
          ['created', 'id'],
        );
      }
    });

    test('stops at the total, though the last page is full', () async {
      answer = (request) => _data({
        'items': [for (var i = 0; i < 500; i++) _memberRow(i)],
        'total': 500,
      });
      expect(await store.members('ga1'), hasLength(500));
      expect(sent, hasLength(1));
    });

    test('is ordered by the column asked first, then created and id', () async {
      answer = (_) => _data({'items': <Object?>[], 'total': 0});
      await store.events('ga1');
      expect(
        [for (final t in query(sent.single)['order_by']! as List) (t as Map)['column']],
        ['mark', 'seq', 'created', 'id'],
      );
    });

    test('a row that does not read is damage, naming its table', () async {
      answer = (_) => _data({
        'items': [
          {..._memberRow(1), 'revoked': 'no'},
        ],
        'total': 1,
      });
      await expectLater(
        store.members('ga1'),
        throwsA(_refused(RefusalKind.damaged, allOf(contains('members'), contains('0 or 1')))),
      );
    });

    test('an answer that is not a list is damage', () async {
      answer = (_) => _data({'rows': <Object?>[]});
      await expectLater(store.members('ga1'), throwsA(_refused(RefusalKind.damaged)));
    });
  });

  group('a refusal', () {
    test('is read by its status, with the server\'s words', () async {
      final kinds = {
        400: RefusalKind.invalid,
        401: RefusalKind.environment,
        403: RefusalKind.missing,
        404: RefusalKind.missing,
        409: RefusalKind.conflict,
        422: RefusalKind.invalid,
        500: RefusalKind.environment,
        502: RefusalKind.environment,
      };
      for (final MapEntry(key: status, value: kind) in kinds.entries) {
        answer = (_) => _error(status, 'said $status');
        final expected = status == 401 ? contains(SignIn.ranOut) : contains('said $status');
        await expectLater(
          store.invite('ga1', 'dee@x.test'),
          throwsA(_refused(kind, allOf(contains('inviting dee@x.test'), expected))),
          reason: '$status',
        );
      }
    });

    test('only a 401 is read back as signing in again', () async {
      final statuses = [400, 401, 403, 404, 409, 422, 500, 502];
      final read = <int, bool>{};
      for (final status in statuses) {
        answer = (_) => _error(status, 'said $status');
        final refused = await store
            .invite('ga1', 'dee@x.test')
            .then<Refused>(
              (_) => fail('$status was not refused'),
              onError: (Object e) => e as Refused,
            );
        read[status] = SignIn.isRanOut(refused);
      }
      expect(read, {for (final s in statuses) s: s == 401});
      const words = SignIn.ranOut;
      expect(SignIn.isRanOut(const Refused.invalid('x: $words')), isFalse);
      expect(SignIn.isRanOut(const Refused.environment('x: $words, later')), isFalse);
    });

    test(
      'a 429 the server kept giving is the server limiting the caller, a kind of busy',
      () async {
        answer = (_) => _error(429, 'slow down');
        final refused = await store
            .invite('ga1', 'dee@x.test')
            .then<Refused?>((_) => null, onError: (Object e) => e as Refused);
        expect(refused?.kind, RefusalKind.environment);
        expect(refused?.message, endsWith(ZonaiRefusals.limited));
        expect(ZonaiRefusals.isLimited(refused!), isTrue);
        expect(ZonaiRefusals.isBusy(refused), isTrue, reason: 'a door answers both as busy');
        expect(sent, hasLength(3), reason: 'RetryingClient sent it again first');
      },
    );

    // A front door answers a limit with a minute to wait and a full queue with a second
    // (galley_front's FrontFiles), so the two must not read alike.
    test('a 503 the server kept giving is busy, and not limited', () async {
      answer = (_) => _error(503, 'queue is full');
      final refused = await store
          .invite('ga1', 'dee@x.test')
          .then<Refused?>((_) => null, onError: (Object e) => e as Refused);
      expect(refused?.message, endsWith(ZonaiRefusals.busy));
      expect(ZonaiRefusals.isBusy(refused!), isTrue);
      expect(ZonaiRefusals.isLimited(refused), isFalse);
      // Only the words at the end are: a refusal that mentions a limit is not one.
      expect(
        ZonaiRefusals.isLimited(const Refused.environment('x: ${ZonaiRefusals.limited}, later')),
        isFalse,
      );
      expect(
        ZonaiRefusals.isLimited(const Refused.invalid('x: ${ZonaiRefusals.limited}')),
        isFalse,
      );
    });

    test('a 503 naming a worker that failed is that failure, in its words, not busy', () async {
      final body = jsonEncode({
        'error': 'Exception: EXTENSIONS worker failed: IPC payload too large\n  at the stack',
      });
      answer = (_) => http.Response(body, 503, headers: {'content-type': 'application/json'});
      final refused = await store
          .invite('ga1', 'dee@x.test')
          .then<Refused?>((_) => null, onError: (Object e) => e as Refused);
      expect(refused?.kind, RefusalKind.environment);
      expect(refused?.message, endsWith('EXTENSIONS worker failed: IPC payload too large'));
      expect(refused?.message, contains('not busy'));
      expect(ZonaiRefusals.isBusy(refused!), isFalse);
      expect(ZonaiRefusals.isLimited(refused), isFalse);
      expect(sent, hasLength(3), reason: 'RetryingClient sent it again first');
      // The population: a 503 that names no worker is still busy, as is one with no words.
      answer = (_) => _error(503, 'queue is full');
      await expectLater(
        store.invite('ga1', 'dee@x.test'),
        throwsA(predicate<Refused>(ZonaiRefusals.isBusy)),
      );
      answer = (_) => http.Response('', 503);
      await expectLater(
        store.invite('ga1', 'dee@x.test'),
        throwsA(predicate<Refused>(ZonaiRefusals.isBusy)),
      );
    });

    test('a page that is not the server\'s envelope is the environment\'s', () async {
      answer = (_) =>
          http.Response('<html>proxy</html>', 200, headers: {'content-type': 'text/html'});
      await expectLater(
        store.members('ga1'),
        throwsA(_refused(RefusalKind.environment, contains('did not answer as a Galley server'))),
      );
    });

    test('a connection cut off on a write is passed on, sent once', () async {
      answer = (_) => throw http.ClientException('reset');
      await expectLater(
        store.invite('ga1', 'dee@x.test'),
        throwsA(_refused(RefusalKind.environment, contains('could not be reached'))),
      );
      expect(sent, hasLength(1));
    });
  });

  group('a write', () {
    test('carries the galley of its round, read once, and its writer as author', () async {
      answer = (request) => switch ((request.method, request.url.path)) {
        ('GET', '/db') => _data({
          'id': 'rd1',
          'galley': 'ga1',
          'number': 1,
          'frames': '[]',
          'manifest': '[]',
          'created': 1,
        }),
        ('POST', '/db') => _data({
          ...((jsonDecode(request.body) as Map)['object'] as Map).cast<String, Object?>(),
          'id': 'mk${sent.length}',
          'anchor': '{}',
          'pin': '{}',
          'created': 2,
        }),
        _ => throw StateError('$request'),
      };
      for (var i = 0; i < 2; i++) {
        await store.createMark({'round': 'rd1', 'frame': 'f', 'note': 'n'});
      }
      expect([for (final r in sent) r.method], ['GET', 'POST', 'POST'], reason: 'galley read once');
      for (final r in sent.where((r) => r.method == 'POST')) {
        final body = (jsonDecode(r.body) as Map).cast<String, Object?>();
        expect(body['table'], 'marks');
        expect((body['object']! as Map)['galley'], 'ga1');
        expect((body['object']! as Map)['author'], 'u1');
      }
    });

    test('a galley and its owner\'s seat are one batch, the seat naming the galley', () async {
      answer = (_) => _data(<Object?>[]);
      final id = await store.createGalley('Notes', alias: 'Owner');
      final request = sent.single;
      expect((request.method, request.url.path), ('POST', '/db/batch'));
      final operations = (jsonDecode(request.body) as Map)['operations']! as List;
      expect(
        [
          for (final o in operations)
            ((o as Map)['table'], (o['object'] as Map)['id'] ?? (o['object'] as Map)['galley']),
        ],
        [('galleys', id), ('members', id)],
      );
    });
  });

  group('a visit', () {
    Map<String, Object?> visit(String id, String over, int latest, int? before) => {
      'id': id,
      'member': 'me1',
      'over': over,
      'latest': latest,
      'before': before,
      'created': 1,
    };

    test('is the head of the chain, whatever order it is listed in', () async {
      answer = (_) => _data({
        'items': [visit('v3', 'v2', 3, 2), visit('v1', '', 1, null), visit('v2', 'v1', 2, 1)],
        'total': 3,
      });
      final head = (await store.visit('me1'))!;
      expect((head.id, head.visit.latest, head.visit.before), ('v3', 3, 2));
    });

    test('a chain with two heads is damage', () async {
      answer = (_) => _data({
        'items': [visit('v1', '', 1, null), visit('v2', 'v1', 2, 1), visit('v2b', 'v1', 2, 1)],
        'total': 3,
      });
      await expectLater(store.visit('me1'), throwsA(_refused(RefusalKind.damaged, contains('2'))));
    });

    test('none is null, and the first is written over nothing', () async {
      answer = (request) => request.method == 'GET'
          ? _data({'items': <Object?>[], 'total': 0})
          : _data(visit('v1', '', 1, null));
      expect(await store.visit('me1'), isNull);
      await store.saveVisit('me1', Visit.first(1));
      final object = (jsonDecode(sent.last.body) as Map)['object']! as Map;
      expect(object, {'member': 'me1', 'over': '', 'latest': 1, 'before': null});
    });
  });

  group('signing in', () {
    test('an email nobody invited is told a code was sent', () async {
      answer = (_) => http.Response(jsonEncode({'error': SignIn.declined}), 403);
      await zonai.auth.sendCode('stranger@x.test');
      expect((sent.single.method, sent.single.url.path), ('POST', '/auth'));
    });

    test('any other 403 is refused as itself', () async {
      answer = (_) => http.Response(jsonEncode({'error': 'something else'}), 403);
      await expectLater(
        zonai.auth.sendCode('stranger@x.test'),
        throwsA(_refused(RefusalKind.missing, contains('something else'))),
      );
    });

    test('a wrong code is the code\'s fault, not the session\'s', () async {
      answer = (_) => _error(401, 'invalid code', code: 'unauthorized');
      await expectLater(
        zonai.auth.signIn('rae@x.test', '000000'),
        throwsA(_refused(RefusalKind.invalid, contains('ask for another'))),
      );
    });

    test('a session is the token and user it is answered', () async {
      answer = (_) => _data({
        'accessToken': 'new',
        'user': {'id': 'u9', 'email': 'rae@x.test'},
      });
      final session = await zonai.auth.signIn('rae@x.test', '123456');
      expect((session.userId, session.email, session.token), ('u9', 'rae@x.test', 'new'));
    });
  });

  group('a sign-in through Cloudflare Access', () {
    test(
      'is a POST to the front door\'s /access, carrying no session, and is its session',
      () async {
        answer = (_) => _data({
          'accessToken': 'acc',
          'user': {'id': 'u9', 'email': 'rae@x.test'},
        });
        final session = await zonai.auth.throughAccess();
        expect((session?.userId, session?.email, session?.token), ('u9', 'rae@x.test', 'acc'));
        final r = sent.single;
        expect(
          (r.method, '${r.url}', r.headers['authorization']),
          ('POST', 'https://galley.test/access', null),
        );
      },
    );

    test('is null where the door answers 404, as one does with Access off', () async {
      answer = (_) => _error(404, 'nothing is here', code: 'not_found');
      expect(await zonai.auth.throughAccess(), isNull);
    });

    test('refused by the door is refused, with the door\'s words', () async {
      for (final (status, kind) in [
        (403, RefusalKind.missing),
        (502, RefusalKind.environment),
        (503, RefusalKind.environment),
      ]) {
        answer = (_) => _error(status, 'rae@x.test is not invited', code: 'not_invited');
        await expectLater(
          zonai.auth.throughAccess(),
          throwsA(_refused(kind, contains('signing in through Cloudflare Access'))),
          reason: '$status',
        );
      }
      answer = (_) => _error(403, 'rae@x.test is not invited', code: 'not_invited');
      await expectLater(
        zonai.auth.throughAccess(),
        throwsA(_refused(RefusalKind.missing, contains('rae@x.test is not invited'))),
      );
    });

    test('answered without a whole session is refused, never a session', () async {
      for (final body in [
        jsonEncode({'data': null}),
        jsonEncode({
          'data': {
            'accessToken': 'acc',
            'user': {'id': 'u9'},
          },
        }),
        '<html>a proxy</html>',
      ]) {
        answer = (_) => http.Response(body, 200);
        await expectLater(
          zonai.auth.throughAccess(),
          throwsA(_refused(RefusalKind.environment)),
          reason: body,
        );
      }
    });
  });

  group('the headers it is given', () {
    test('are on every request, sent again with each retry, over any the request set', () async {
      var calls = 0;
      final seen = <String?>[];
      final at = ZonaiConnection(
        Uri.parse('https://galley.test'),
        headers: {'cf-access-token': 'cf'},
        longestWait: Duration.zero,
        client: MockClient((request) async {
          seen.add(request.headers['cf-access-token']);
          // A busy answer first, to be tried again at once, so the second is a retry.
          return ++calls == 1
              ? http.Response('', 503, headers: {'retry-after': '0'})
              : _data({'items': <Object?>[], 'total': 0});
        }),
      );
      addTearDown(at.close);
      await at.as(_session).members('ga1');
      await at.auth.throughAccess().then((_) {}, onError: (_) {});
      await at.as(_session).hasBytes(_sha).then((_) {}, onError: (_) {});
      expect(calls, 4, reason: 'the members twice, the sign-in and the bytes once each');
      expect(seen, ['cf', 'cf', 'cf', 'cf']);
    });

    test('are none when none are given', () async {
      answer = (_) => _data({'items': <Object?>[], 'total': 0});
      await store.members('ga1');
      expect(sent.single.headers.keys, isNot(contains('cf-access-token')));
    });
  });

  group('its URL', () {
    // The CLI gives every server's URL ending in `/` (galley_cli's `serverUrl`), and
    // revali_client 3.1.0 joins a base and a path as text (`'$base$path'`): a base kept as
    // given asked zonai for `//auth`, which the door answered 404, so nobody could sign in.
    test('ending in a slash or not, or under a path, reaches zonai and the files under it, '
        'with one slash between', () async {
      answer = (_) => http.Response(jsonEncode({'data': null}), 200);
      for (final (given, root) in [
        ('https://galley.test', 'https://galley.test'),
        ('https://galley.test/', 'https://galley.test'),
        ('https://galley.test/review/', 'https://galley.test/review'),
        ('https://galley.test/review', 'https://galley.test/review'),
      ]) {
        sent.clear();
        final at = ZonaiConnection(
          Uri.parse(given),
          client: MockClient((request) async {
            sent.add(request);
            return answer(request);
          }),
        );
        addTearDown(at.close);
        await at.auth.sendCode('rae@x.test');
        expect('${sent.single.url}', '$root/auth', reason: given);
        expect('${at.as(_session).fileAt(_sha).url}', '$root/files/$_sha', reason: given);
      }
    });
  });

  group('the bytes', () {
    test('are asked of the front door with the session, never in the URL', () async {
      final at = store.fileAt(_sha);
      expect('${at.url}', 'https://galley.test/files/$_sha');
      expect(at.headers, {'authorization': 'Bearer tok'});
    });

    test('stored or not, by HEAD', () async {
      for (final (status, stored) in [(200, true), (404, false)]) {
        answer = (_) => http.Response('', status);
        expect(await store.hasBytes(_sha), stored);
      }
      expect(
        {for (final r in sent) (r.method, r.url.path, r.headers['authorization'])},
        {('HEAD', '/files/$_sha', 'Bearer tok')},
      );
    });

    test('are put as octets and read back', () async {
      final bytes = Uint8List.fromList([1, 2, 3]);
      answer = (request) =>
          request.method == 'PUT' ? http.Response('', 201) : http.Response.bytes(bytes, 200);
      await store.putBytes(_sha, bytes);
      expect(await store.bytes(_sha), bytes);
      final put = sent.first;
      expect((put.method, put.headers['content-type']), ('PUT', 'application/octet-stream'));
      expect(put.bodyBytes, bytes);
    });

    test('a refusal of the front door is read as the server\'s', () async {
      answer = (_) => _error(422, 'the bytes do not hash to $_sha');
      await expectLater(
        store.putBytes(_sha, Uint8List(1)),
        throwsA(_refused(RefusalKind.invalid, contains('do not hash'))),
      );
      answer = (_) => http.Response('', 404);
      await expectLater(store.bytes(_sha), throwsA(_refused(RefusalKind.missing)));
    });

    test('a name that is not a SHA-256 is refused before anything is sent', () async {
      for (final name in ['C' * 64, 'c' * 63, '../index.json']) {
        await expectLater(store.hasBytes(name), throwsA(_refused(RefusalKind.invalid)));
      }
      expect(sent, isEmpty);
    });
  });
}
