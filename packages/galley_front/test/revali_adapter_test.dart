import 'dart:convert';

import 'package:galley_front/galley_front.dart';
import 'package:galley_front/revali.dart';
import 'package:revali_router/revali_router.dart';
import 'package:test/test.dart';

/// A request of revali's, with only what the adapter reads.
final class _Request implements Request {
  _Request(this.method, String url, {this.ip = '203.0.113.7', Map<String, List<String>>? headers})
    : uri = Uri.parse(url),
      headers = RequestHeadersImpl(headers ?? {});

  @override
  final String method;

  @override
  final Uri uri;

  @override
  final String? ip;

  @override
  final Headers headers;

  @override
  Payload get originalPayload => _Payload();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _Payload implements Payload {
  @override
  Stream<List<int>> read() => Stream.value(utf8.encode('the body'));

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// What [answer] becomes, as revali sends it: its status, every header it sends, and its body.
Future<(int, Map<String, String>, String)> written(Answer answer) async {
  final response = ResponseImpl(requestHeaders: RequestHeadersImpl());
  RevaliExchange.write(answer, response);
  final headers = <String, String>{};
  response.joinedHeaders.forEach((name, values) => headers[name] = values.join(','));
  final body = response.body.isNull ? '' : await utf8.decodeStream(response.body.read()!);
  return (response.statusCode, headers, body);
}

void main() {
  group('a request', () {
    test('is read whole: method, path and query as sent, headers, body and sender', () async {
      final request = RevaliExchange.read(
        _Request(
          'put',
          'http://door.test/files/a%2Fb?x=1&y=%20',
          headers: {
            'Authorization': ['Bearer t1'],
            'accept': ['a', 'b'],
          },
        ),
      )!;
      expect(
        (request.method, request.path, request.query, request.client),
        ('PUT', '/files/a%2Fb', 'x=1&y=%20', '203.0.113.7'),
      );
      expect(request.headers, {'authorization': 'Bearer t1', 'accept': 'a, b'});
      expect(request.bearer, 't1');
      expect(await utf8.decodeStream(request.body), 'the body');
    });

    test('from a sender revali could not name is not read', () {
      expect(RevaliExchange.read(_Request('GET', 'http://door.test/', ip: null)), isNull);
    });
  });

  group('a request handed to the door', () {
    Future<(List<String>, int, String)> handed(_Request request) async {
      final asked = <String>[];
      final response = ResponseImpl(requestHeaders: RequestHeadersImpl());
      await RevaliExchange.hand(request, response, (read) async {
        asked.add('${read.method} ${read.path}');
        return Answer.json(200, {'door': true});
      });
      return (asked, response.statusCode, await utf8.decodeStream(response.body.read()!));
    }

    test('is answered what the door answers', () async {
      final (asked, status, body) = await handed(_Request('GET', 'http://door.test/status'));
      expect(asked, ['GET /status']);
      expect((status, body), (200, '{"door":true}'));
    });

    test('from a sender revali could not name is refused, and the door is not asked', () async {
      final (asked, status, body) = await handed(_Request('GET', 'http://door.test/', ip: null));
      expect(asked, isEmpty);
      expect(status, 400);
      expect(jsonDecode(body), {
        'error': {'code': 'unknown_client', 'message': 'who sent this could not be read'},
      });
    });
  });

  group('an answer', () {
    test('is written with its status, headers, length and body, and is inline', () async {
      final (status, headers, body) = await written(
        Answer(
          200,
          headers: {'content-type': 'text/javascript; charset=utf-8', 'cache-control': 'no-cache'},
          body: Stream.value(utf8.encode('main();')),
          length: 7,
        ),
      );
      expect((status, body), (200, 'main();'));
      expect(headers, {
        'content-type': 'text/javascript; charset=utf-8',
        'cache-control': 'no-cache',
        'content-length': '7',
        'content-disposition': 'inline',
      });
    });

    test('a disposition it states is kept', () async {
      final (_, headers, _) = await written(
        Answer(
          200,
          headers: {'content-type': 'text/plain', 'content-disposition': 'attachment'},
          body: Stream.value([1]),
          length: 1,
        ),
      );
      expect(headers['content-disposition'], 'attachment');
    });

    test('with no body keeps its length, as a HEAD is answered', () async {
      final (status, headers, body) = await written(
        const Answer(200, headers: {'content-type': 'application/octet-stream'}, length: 1500),
      );
      expect((status, body), (200, ''));
      expect(headers, {'content-type': 'application/octet-stream', 'content-length': '1500'});
    });

    test('of a length not known states none', () async {
      final (_, headers, body) = await written(
        Answer(502, headers: {'content-type': 'application/json'}, body: Stream.value([0x7b])),
      );
      expect(body, '{');
      expect(headers.containsKey('content-length'), isFalse);
      expect(headers['content-disposition'], 'inline');
    });

    test('with nothing at all is its status', () async {
      final (status, headers, body) = await written(const Answer(204));
      expect((status, body), (204, ''));
      expect(headers, isEmpty);
    });
  });

  test('another origin is granted only the door\'s own, without credentials', () {
    const policy = OriginOnly('https://galley.example.test');
    for (final origin in ['https://evil.test', 'https://galley.example.test', null]) {
      expect(policy.grant(origin), (
        allowOrigin: 'https://galley.example.test',
        allowCredentials: false,
      ), reason: '$origin');
    }
  });

  test('a readiness check is healthy only when nothing is wrong, and says what is', () async {
    final well = await const ProblemCheck('zonai', _nothing).check();
    final ill = await ProblemCheck('zonai', () async => 'zonai is not ready (503)').check();
    expect((well.isHealthy, well.detail), (true, null));
    expect((ill.isHealthy, ill.detail), (false, 'zonai is not ready (503)'));
    expect(const ProblemCheck('zonai', _nothing).name, 'zonai');
  });
}

Future<String?> _nothing() async => null;
