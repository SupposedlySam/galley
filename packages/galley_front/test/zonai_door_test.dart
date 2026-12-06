import 'dart:async';
import 'dart:convert';

import 'package:galley_front/galley_front.dart';
import 'package:galley_server/galley_server.dart' show SignIn, ZonaiTables;
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

final _zonai = Uri.parse('http://127.0.0.1:8090');

void main() {
  late List<http.Request> sent;
  late Future<http.Response> Function(http.Request) zonai;
  late ZonaiDoor door;

  setUp(() {
    sent = [];
    zonai = (_) async => http.Response('{"data":null}', 200, headers: _json);
    door = ZonaiDoor(
      MockClient((request) {
        sent.add(request);
        return zonai(request);
      }),
      _zonai,
      timeout: const Duration(milliseconds: 200),
    );
  });

  Future<(int, String, Map<String, String>)> ask(
    String method,
    String path, {
    String query = '',
    Object? body,
    Map<String, String> headers = const {},
    String client = '203.0.113.7',
  }) async {
    final bytes = body == null ? <int>[] : utf8.encode(body is String ? body : jsonEncode(body));
    final answer = await door.pass(
      FrontRequest(
        method: method,
        path: path,
        query: query,
        headers: {'content-length': '${bytes.length}', ...headers},
        body: Stream.value(bytes),
        client: client,
      ),
    );
    final text = await utf8.decodeStream(answer.body ?? const Stream.empty());
    return (answer.status, text, answer.headers);
  }

  group('what passes', () {
    test('every request Galley makes reaches zonai, as sent', () async {
      final galleys = [
        ('POST', '/auth', _sendOtp),
        ('POST', '/auth/confirm', {'type': 'verifyOtp', 'email': 'a@x.test', 'code': '123456'}),
        ('POST', '/auth/refresh', null),
        ('GET', '/db', null),
        ('GET', '/db/list', null),
        ('POST', '/db', {'table': 'marks'}),
        ('POST', '/db/batch', {'operations': <Object?>[]}),
        ('POST', '/db/many', _fileRows(ZonaiTables.manyAtOnce)),
        ('PATCH', '/db', {'table': 'marks'}),
        // A server's grants (DESIGN D38) are given and revoked through the door, with no
        // change to it: the door passes these routes for every table, and zonai's rules decide.
        ('POST', '/db', {'table': 'grants'}),
        ('PATCH', '/db', {'table': 'grants'}),
      ];
      for (final (method, path, body) in galleys) {
        final (status, _, _) = await ask(method, path, body: body);
        expect(status, 200, reason: '$method $path');
      }
      expect(
        [for (final r in sent) '${r.method} ${r.url.path}'],
        [for (final (method, path, _) in galleys) '$method $path'],
      );
    });

    test('nothing else of zonai is reached', () async {
      final others = [
        ('GET', '/_'),
        ('GET', '/_/'),
        ('GET', '/admin/members'),
        ('POST', '/admin/invites'),
        ('GET', '/auth'),
        ('POST', '/auth/anonymous'),
        ('POST', '/auth/sign-in'),
        ('POST', '/auth/admin'),
        ('PATCH', '/db/many'),
        ('DELETE', '/db'),
        ('GET', '/db/stream'),
        ('GET', '/db/count'),
        ('PATCH', '/db/custom/x'),
        ('GET', '/crons/list'),
        ('GET', '/swagger.json'),
        ('GET', '/db/list/'),
      ];
      for (final (method, path) in others) {
        final (status, _, _) = await ask(method, path);
        expect(status, 404, reason: '$method $path');
      }
      expect(sent, isEmpty);
    });

    // zonai counts a createMany as one create however many rows it carries: open to every
    // table, a reviewer could write a thousand marks in one of a minute's creates.
    test('a many-row write passes only as a push\'s file rows, a hundred at most', () async {
      final refused = [
        {'table': 'marks', 'objects': <Object?>[]},
        {'table': 'galleys', 'objects': <Object?>[]},
        {'objects': <Object?>[]},
        {'table': 'files'},
        {'table': 'files', 'objects': 'many'},
        _fileRows(ZonaiTables.manyAtOnce + 1),
        'not json',
        '["files"]',
      ];
      for (final body in refused) {
        final (status, text, _) = await ask('POST', '/db/many', body: body);
        expect(
          (status, ((jsonDecode(text) as Map)['error'] as Map)['code']),
          (400, 'not_offered'),
          reason: '$body',
        );
      }
      expect(sent, isEmpty);
      // The control: the same route, with the rows a push sends.
      final (status, _, _) = await ask('POST', '/db/many', body: _fileRows(1));
      expect((status, sent.single.url.path), (200, '/db/many'));
    });

    test('only the codes Galley signs in with pass, never a superuser\'s', () async {
      final refused = [
        ('/auth', {'type': 'adminSendOtp', 'email': 'a@x.test'}),
        ('/auth', {'type': 'adminSignIn', 'email': 'a@x.test', 'password': 'p'}),
        ('/auth', {'type': 'signIn', 'table': 'users', 'email': 'a@x.test', 'password': 'p'}),
        ('/auth', {'type': 'signUp', 'table': 'users', 'email': 'a@x.test', 'password': 'p'}),
        ('/auth', {'type': 'sendMagicLink', 'table': 'users', 'email': 'a@x.test'}),
        ('/auth', {'type': 'sendOtp', 'table': 'admins', 'email': 'a@x.test'}),
        ('/auth', {'type': 'sendOtp', 'email': 'a@x.test'}),
        ('/auth', {'email': 'a@x.test', 'password': 'p'}),
        ('/auth', 'not json'),
        ('/auth', '["sendOtp"]'),
        ('/auth/confirm', {'type': 'adminVerifyOtp', 'email': 'a@x.test', 'code': '1'}),
        ('/auth/confirm', {'type': 'confirmResetPassword', 'email': 'a@x.test'}),
      ];
      for (final (path, body) in refused) {
        final (status, text, _) = await ask('POST', path, body: body);
        expect(status, 400, reason: '$body');
        expect(jsonDecode(text), {
          'error': {'code': 'not_offered', 'message': isA<String>()},
        });
      }
      expect(sent, isEmpty);
      final (status, _, _) = await ask('POST', '/auth', body: _sendOtp);
      expect(status, 200);
      expect(sent, hasLength(1));
    });

    test('a query goes as it was sent', () async {
      const query = 'body=%7B%22table%22%3A%22marks%22%7D';
      await ask('GET', '/db/list', query: query);
      expect(sent.single.url.query, query);
      expect(sent.single.url.origin, _zonai.origin);
    });
  });

  group('headers', () {
    test('only the session, the type and what is accepted go, from the trusted client', () async {
      await ask(
        'POST',
        '/db',
        body: {'table': 'marks'},
        headers: {
          'Authorization': 'Bearer t1',
          'Content-Type': 'application/json',
          'Accept': 'application/json',
          'Cookie': 'session=stolen',
          'X-Forwarded-For': '10.0.0.1',
          'X-Real-IP': '10.0.0.2',
          'Origin': 'https://elsewhere.test',
        },
      );
      final headers = {...sent.single.headers}..remove('content-length');
      expect(headers, {
        'authorization': 'Bearer t1',
        'content-type': 'application/json',
        'accept': 'application/json',
        'x-forwarded-for': '203.0.113.7',
      });
    });

    test('only the type and when to retry come back', () async {
      zonai = (_) async => http.Response(
        '{"data":null}',
        429,
        headers: {
          ..._json,
          'retry-after': '30',
          'set-cookie': 'zonai=1',
          'access-control-allow-origin': '*',
          'x-powered-by': 'zonai',
        },
      );
      final (status, _, headers) = await ask('GET', '/db/list');
      expect(status, 429);
      expect(headers, {'content-type': 'application/json', 'retry-after': '30'});
    });
  });

  group('a declined sign-up', () {
    test('is answered as a code sent', () async {
      zonai = (_) async => http.Response(jsonEncode({'error': SignIn.declined}), 403);
      final (status, text, headers) = await ask('POST', '/auth', body: _sendOtp);
      expect(status, 200);
      expect(jsonDecode(text), {'data': null});
      expect(headers['content-type'], 'application/json');
    });

    test('any other refusal of a code is passed on as itself', () async {
      for (final (code, body) in [
        (403, '{"error":"something else"}'),
        (403, '{"error":{"code":"forbidden","message":"${SignIn.declined}"}}'),
        (403, 'not json'),
        (429, jsonEncode({'error': SignIn.declined})),
        (400, '{"error":{"code":"invalid_body","message":"x"}}'),
      ]) {
        zonai = (_) async => http.Response(body, code);
        final (status, text, _) = await ask('POST', '/auth', body: _sendOtp);
        expect((status, text), (code, body));
      }
    });

    test('only a request for a code is masked', () async {
      zonai = (_) async => http.Response(jsonEncode({'error': SignIn.declined}), 403);
      final (status, _, _) = await ask('POST', '/auth/confirm', body: _verifyOtp);
      expect(status, 403);
    });
  });

  group('a body', () {
    test('over the cap is refused before zonai is asked, by its length or its bytes', () async {
      final over = '"${'x' * ZonaiDoor.maxBody}"';
      final (byLength, _, _) = await ask(
        'POST',
        '/db',
        headers: {'content-length': '${ZonaiDoor.maxBody + 1}'},
      );
      expect(byLength, 413);
      final unsized = await door.pass(
        FrontRequest(
          method: 'POST',
          path: '/db',
          body: Stream.value(utf8.encode(over)),
          client: '203.0.113.7',
        ),
      );
      expect(unsized.status, 413);
      expect(sent, isEmpty);
    });

    test('at the cap is carried whole', () async {
      final bytes = List.filled(ZonaiDoor.maxBody, 0x20);
      final answer = await door.pass(
        FrontRequest(
          method: 'POST',
          path: '/db',
          body: Stream.fromIterable([bytes.sublist(0, 10), bytes.sublist(10)]),
          client: '203.0.113.7',
        ),
      );
      expect(answer.status, 200);
      expect(sent.single.bodyBytes, hasLength(ZonaiDoor.maxBody));
    });
  });

  group('zonai failing', () {
    test('unreachable is 502, and too slow is 504', () async {
      zonai = (_) async => throw http.ClientException('refused');
      expect((await ask('GET', '/db/list')).$1, 502);
      zonai = (_) => Completer<http.Response>().future;
      expect((await ask('GET', '/db/list')).$1, 504);
    });

    test('its readiness is its /readyz', () async {
      zonai = (_) async => http.Response('{"status":"ok"}', 200);
      expect(await door.problem(), isNull);
      expect(sent.single.url.path, '/readyz');
      zonai = (_) async => http.Response('', 503);
      expect(await door.problem(), contains('503'));
      zonai = (_) async => throw http.ClientException('refused');
      expect(await door.problem(), contains('could not be reached'));
    });
  });
}

const _json = {'content-type': 'application/json'};
const _sendOtp = {'type': 'sendOtp', 'table': 'users', 'email': 'a@x.test'};
const _verifyOtp = {'type': 'verifyOtp', 'email': 'a@x.test', 'code': '123456'};

/// A push's file rows, [count] of them, as ZonaiTables sends them.
Map<String, Object?> _fileRows(int count) => {
  'table': 'files',
  'objects': [
    for (var i = 0; i < count; i++) {'round': 'r1', 'galley': 'g1', 'path': 'f$i.png'},
  ],
};
