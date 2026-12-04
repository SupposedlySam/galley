import 'dart:convert';

import 'package:galley_server/galley_server.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

// What RetryingClient sends again, and what it passes on. The server is a MockClient answering
// from a script, one answer per request it is sent; what was sent is kept to assert on.

void main() {
  late List<http.Request> sent;
  late List<Duration> waited;

  /// A client whose server answers [script] in order, one per request: an int a status, an
  /// (int, headers) pair a status with headers, and an [Exception] thrown as the transport's.
  RetryingClient over(List<Object> script, {int attempts = 3}) {
    var i = 0;
    return RetryingClient(
      MockClient((request) async {
        sent.add(request);
        final next = script[i++];
        return switch (next) {
          final Exception e => throw e,
          final int status => http.Response('answer $i', status),
          (final int status, final Map<String, String> headers) => http.Response(
            'answer $i',
            status,
            headers: headers,
          ),
          _ => throw ArgumentError(next),
        };
      }),
      attempts: attempts,
      backoff: (n) => Duration(milliseconds: n),
      wait: (d) async => waited.add(d),
    );
  }

  setUp(() {
    sent = [];
    waited = [];
  });

  group('a 429 or a 503', () {
    for (final status in [429, 503]) {
      test('is sent again for a POST, with the same body and headers, as $status', () async {
        final client = over([status, 200]);
        final response = await client.post(
          Uri.parse('https://galley.test/db'),
          headers: {'authorization': 'Bearer t'},
          body: '{"table":"marks"}',
        );
        expect((response.statusCode, response.body), (200, 'answer 2'));
        expect(sent, hasLength(2));
        for (final r in sent) {
          expect(
            (r.method, r.body, r.headers['authorization']),
            ('POST', '{"table":"marks"}', 'Bearer t'),
          );
        }
        expect(waited, [const Duration(milliseconds: 1)], reason: 'the backoff of attempt 1');
      });
    }

    test('waits the Retry-After it is given, in seconds', () async {
      final client = over([
        (429, {'retry-after': '2'}),
        200,
      ]);
      expect((await client.get(Uri.parse('https://galley.test/db'))).statusCode, 200);
      expect(waited, [const Duration(seconds: 2)]);
    });

    test(
      'waits out a whole window, the longest Retry-After zonai gives a minute\'s limit',
      () async {
        final client = over([
          (429, {'retry-after': '60'}),
          200,
        ]);
        expect((await client.get(Uri.parse('https://galley.test/db'))).statusCode, 200);
        expect(waited, [const Duration(seconds: 60)]);
      },
    );

    test('is passed on when the Retry-After is longer than the longest waited', () async {
      final client = over([
        (429, {'retry-after': '61'}),
        200,
      ]);
      final response = await client.get(Uri.parse('https://galley.test/db'));
      expect((response.statusCode, sent.length, waited.length), (429, 1, 0));
    });

    test('a longest wait of zero passes on every limit at once', () async {
      final client = RetryingClient(
        MockClient((request) async {
          sent.add(request);
          return http.Response('busy', 429, headers: {'retry-after': '1'});
        }),
        longest: Duration.zero,
        wait: (d) async => waited.add(d),
      );
      final response = await client.get(Uri.parse('https://galley.test/db'));
      expect((response.statusCode, sent.length, waited.length), (429, 1, 0));
    });

    test('is passed on once the attempts are spent', () async {
      final client = over([503, 503, 503, 200]);
      final response = await client.get(Uri.parse('https://galley.test/db'));
      expect((response.statusCode, response.body, sent.length), (503, 'answer 3', 3));
      expect(waited, [const Duration(milliseconds: 1), const Duration(milliseconds: 2)]);
    });

    test('an HTTP-date Retry-After is waited as the backoff', () async {
      final client = over([
        (503, {'retry-after': 'Wed, 21 Oct 2026 07:28:00 GMT'}),
        200,
      ]);
      expect((await client.get(Uri.parse('https://galley.test/db'))).statusCode, 200);
      expect(waited, [const Duration(milliseconds: 1)]);
    });
  });

  group('any other answer', () {
    for (final status in [200, 400, 401, 404, 409, 501]) {
      test('is passed on at once: $status', () async {
        final client = over([status, 200]);
        final response = await client.get(Uri.parse('https://galley.test/db'));
        expect((response.statusCode, sent.length, waited.length), (status, 1, 0));
      });
    }
  });

  group('a 500, 502 or 504', () {
    for (final status in [500, 502, 504]) {
      for (final method in ['GET', 'HEAD', 'PUT']) {
        test('is sent again for a $method, after the backoff: $status', () async {
          final client = over([status, 200]);
          final request = http.Request(method, Uri.parse('https://galley.test/db/list'));
          final response = await client.send(request);
          expect((response.statusCode, sent.length), (200, 2));
          expect(waited, [const Duration(milliseconds: 1)]);
        });
      }
      for (final method in ['POST', 'PATCH', 'DELETE']) {
        test('is passed on at once for a $method, which may have landed: $status', () async {
          final client = over([status, 200]);
          final request = http.Request(method, Uri.parse('https://galley.test/db'))..body = '{}';
          final response = await client.send(request);
          expect((response.statusCode, sent.length, waited.length), (status, 1, 0));
        });
      }
    }

    test('is passed on once the attempts are spent', () async {
      final client = over([500, 502, 504, 200]);
      final response = await client.get(Uri.parse('https://galley.test/db/list'));
      expect((response.statusCode, response.body, sent.length), (504, 'answer 3', 3));
    });
  });

  group('a request cut off', () {
    for (final method in ['GET', 'HEAD', 'PUT']) {
      test('is sent again when it is a $method', () async {
        final client = over([http.ClientException('reset'), 200]);
        final request = http.Request(method, Uri.parse('https://galley.test/files/x'))
          ..bodyBytes = utf8.encode(method == 'PUT' ? 'bytes' : '');
        final response = await client.send(request);
        expect((response.statusCode, sent.length), (200, 2));
        expect({for (final r in sent) r.body}, {method == 'PUT' ? 'bytes' : ''});
      });
    }

    for (final method in ['POST', 'PATCH', 'DELETE']) {
      test('is passed on when it is a $method, which may have landed', () async {
        final client = over([http.ClientException('reset'), 200]);
        final request = http.Request(method, Uri.parse('https://galley.test/db'))..body = '{}';
        await expectLater(client.send(request), throwsA(isA<http.ClientException>()));
        expect((sent.length, waited.length), (1, 0));
      });
    }

    test('is passed on once the attempts are spent', () async {
      final client = over([
        http.ClientException('one'),
        http.ClientException('two'),
        http.ClientException('three'),
        200,
      ]);
      await expectLater(
        client.get(Uri.parse('https://galley.test/db')),
        throwsA(isA<http.ClientException>().having((e) => e.message, 'message', 'three')),
      );
      expect(sent, hasLength(3));
    });
  });

  test('a single attempt sends once, whatever it is answered', () async {
    final client = over([503, 200], attempts: 1);
    expect((await client.get(Uri.parse('https://galley.test/db'))).statusCode, 503);
    expect(sent, hasLength(1));
  });

  test('fewer than one attempt is refused as it is made', () {
    expect(
      () => RetryingClient(MockClient((_) async => http.Response('', 200)), attempts: 0),
      throwsArgumentError,
    );
  });
}
