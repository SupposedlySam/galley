import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' as crypto;
import 'package:galley_core/galley_core.dart' show Refused;
import 'package:galley_front/galley_front.dart';
import 'package:galley_server/galley_server.dart' show ZonaiRefusals;
import 'package:galley_server/judge.dart' show maxFileBytes;
import 'package:test/test.dart';

/// Access as a test sets it, recording every question. A refusal is returned as an error,
/// not thrown: [Refused] is a value, not an [Exception].
final class _Access implements FileAccess {
  Access read = Access.granted;
  Access write = Access.granted;
  Object? fails;
  final asked = <String>[];

  @override
  Future<Access> mayRead(String token, String sha256, {required String client}) async {
    asked.add('read $token $sha256 $client');
    if (fails case final e?) return Future.error(e);
    return read;
  }

  @override
  Future<Access> mayWrite(String token, String sha256, {required String client}) async {
    asked.add('write $token $sha256 $client');
    if (fails case final e?) return Future.error(e);
    return write;
  }
}

void main() {
  late Directory volume;
  late BlobStore store;
  late _Access access;
  late FrontFiles files;
  final bytes = utf8.encode('a frame');
  final name = crypto.sha256.convert(bytes).toString();

  setUp(() async {
    volume = await Directory.systemTemp.createTemp('galley_files_');
    store = BlobStore(volume.path);
    access = _Access();
    files = FrontFiles(store, access);
  });
  tearDown(() => volume.delete(recursive: true));

  Future<(int, List<int>, Answer)> send(
    String method, {
    String? sha,
    List<int>? body,
    String? token = 't1',
    String? length,
  }) async {
    final answer = await files.answer(
      FrontRequest(
        method: method,
        path: '/files/${sha ?? name}',
        headers: {
          if (token != null) 'authorization': 'Bearer $token',
          if (length != null)
            'content-length': length
          else if (body != null)
            'content-length': '${body.length}',
        },
        body: Stream.value(body ?? const []),
        client: '203.0.113.7',
      ),
      sha ?? name,
    );
    final read = await (answer.body ?? const Stream<List<int>>.empty()).expand((c) => c).toList();
    return (answer.status, read, answer);
  }

  String code(List<int> body) =>
      ((jsonDecode(utf8.decode(body)) as Map)['error'] as Map)['code'] as String;

  group('reading', () {
    test('a reader is given stored bytes, kept privately for good', () async {
      await store.put(name, Stream.value(bytes), bytes.length);
      final (status, body, answer) = await send('GET');
      expect(status, 200);
      expect(body, bytes);
      expect(answer.length, bytes.length);
      expect(answer.headers, {
        'content-type': 'application/octet-stream',
        'cache-control': 'private, max-age=31536000, immutable',
      });
      expect(access.asked, ['read t1 $name 203.0.113.7']);
    });

    test('HEAD is the length and no body', () async {
      await store.put(name, Stream.value(bytes), bytes.length);
      final (status, body, answer) = await send('HEAD');
      expect((status, answer.length), (200, bytes.length));
      expect(body, isEmpty);
      expect(answer.body, isNull);
    });

    test('bytes not stored and bytes not the caller\'s are both 404', () async {
      expect((await send('GET')).$1, 404, reason: 'granted, not stored');
      await store.put(name, Stream.value(bytes), bytes.length);
      access.read = Access.denied;
      final (status, body, _) = await send('GET');
      expect((status, code(body)), (404, 'not_found'));
      expect((await send('HEAD')).$1, 404);
    });

    test('a name that is not a SHA-256 is 404, and nobody is asked', () async {
      expect((await send('GET', sha: name.toUpperCase())).$1, 404);
      expect((await send('GET', sha: '..')).$1, 404);
      expect(access.asked, isEmpty);
    });
  });

  group('storing', () {
    test('the owner of an unfinished round stores the bytes it lists', () async {
      final (status, body, _) = await send('PUT', body: bytes);
      expect(status, 204);
      expect(body, isEmpty);
      expect(await store.size(name), bytes.length);
      expect(access.asked, ['write t1 $name 203.0.113.7']);
    });

    test('anyone else is 403, and nothing is stored', () async {
      access.write = Access.denied;
      final (status, body, _) = await send('PUT', body: bytes);
      expect((status, code(body)), (403, 'not_yours'));
      expect(await store.size(name), isNull);
    });

    test('bytes that are not their name are 422, and not stored', () async {
      final (status, body, _) = await send('PUT', body: utf8.encode('another frame'));
      expect((status, code(body)), (422, 'wrong_bytes'));
      expect(await store.size(name), isNull);
    });

    test('a body not its length is 400', () async {
      final (status, body, _) = await send('PUT', body: bytes, length: '${bytes.length + 1}');
      expect((status, code(body)), (400, 'wrong_length'));
    });

    test('no length is 411 and too large is 413, before anyone is asked', () async {
      final unsized = await files.answer(
        FrontRequest(
          method: 'PUT',
          path: '/files/$name',
          headers: {'authorization': 'Bearer t1'},
          body: Stream.value(bytes),
          client: '203.0.113.7',
        ),
        name,
      );
      expect(unsized.status, 411);
      expect((await send('PUT', body: bytes, length: '${maxFileBytes + 1}')).$1, 413);
      expect((await send('PUT', body: bytes, length: 'lots')).$1, 411);
      expect(access.asked, isEmpty);
      // At the cap is asked: the cap is not off by one.
      await send('PUT', body: bytes, length: '$maxFileBytes');
      expect(access.asked, hasLength(1));
    });

    test('a name that is not a SHA-256 is 422', () async {
      final (status, body, _) = await send('PUT', sha: 'abc', body: bytes);
      expect((status, code(body)), (422, 'not_a_name'));
      expect(access.asked, isEmpty);
    });
  });

  group('a session', () {
    test('none is 401, and nobody is asked', () async {
      for (final method in ['GET', 'HEAD', 'PUT']) {
        expect((await send(method, token: null, body: bytes)).$1, 401, reason: method);
      }
      expect(access.asked, isEmpty);
    });

    test('one zonai no longer takes is 401', () async {
      access
        ..read = Access.signInAgain
        ..write = Access.signInAgain;
      expect((await send('GET')).$1, 401);
      expect((await send('PUT', body: bytes)).$1, 401);
    });
  });

  test('zonai failing to answer is 502', () async {
    access.fails = const Refused.environment('listing files: the server could not be reached');
    final (status, body, _) = await send('GET');
    expect((status, code(body)), (502, 'zonai_refused'));
  });

  // A push's client waits out a 429's Retry-After and goes on; a 502 stops it. Seen on
  // 2026-11-29, when a limited file check stopped a push of 467 files.
  test(
    'zonai limiting is 429, with the whole window to wait, for a read and for a write',
    () async {
      access.fails = const Refused.environment('listing files: ${ZonaiRefusals.limited}');
      for (final method in ['GET', 'HEAD', 'PUT']) {
        final (status, body, answer) = await send(method, body: method == 'PUT' ? bytes : null);
        expect((status, answer.headers['retry-after']), (429, '60'), reason: method);
        if (method != 'HEAD') expect(code(body), 'limited', reason: method);
      }
    },
  );

  // zonai's full queue drains in milliseconds and asks for a second; told a minute, `galley
  // status` waited one out (2026-12-04).
  test('zonai busy is 503, with the second zonai asks for, for a read and for a write', () async {
    access.fails = const Refused.environment('listing files: ${ZonaiRefusals.busy}');
    for (final method in ['GET', 'HEAD', 'PUT']) {
      final (status, body, answer) = await send(method, body: method == 'PUT' ? bytes : null);
      expect((status, answer.headers['retry-after']), (503, '1'), reason: method);
      if (method != 'HEAD') expect(code(body), 'busy', reason: method);
    }
  });

  test(
    'only a refusal that ends busy or limited is: one that merely mentions it is zonai\'s',
    () async {
      for (final words in [ZonaiRefusals.busy, ZonaiRefusals.limited]) {
        access.fails = Refused.environment('$words, it said: then it hung up');
        final (status, _, answer) = await send('GET');
        expect((status, answer.headers['retry-after']), (502, null), reason: words);
      }
    },
  );

  test('any other method is 405', () async {
    for (final method in ['POST', 'DELETE', 'PATCH']) {
      expect((await send(method, body: bytes)).$1, 405, reason: method);
    }
    expect(access.asked, isEmpty);
  });
}
