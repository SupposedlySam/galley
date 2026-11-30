/// The front door, built and served as it ships, in front of Galley's zonai project served as
/// it ships, and asked as a browser and the CLI ask it: through its one address.
///
/// What revali does with the door's answers (their lengths, gzip, what another origin is
/// granted, the routes it answers itself) can only be learned served, and so can whether
/// galley_server's own client signs in and reads and writes through the door as it does
/// straight to zonai. A unit test of the door asserts what the door decides; this asserts
/// what a client receives.
///
/// The tests run in order and share the servers.
@Timeout(Duration(minutes: 5))
library;

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:galley_core/galley_core.dart';
import 'package:galley_front/galley_front.dart';
import 'package:galley_server/galley_server.dart';
import 'package:test/test.dart';

import '../../galley_zonai/test/support/zonai_server.dart';
import 'support/front_server.dart';

const ownerEmail = 'owner@example.com';
const raeEmail = 'rae@example.com';
const strangerEmail = 'stranger@example.com';

/// A page long enough to be worth compressing (revali's `CompressionSettings.minBytes`), as
/// built, and as the door serves it: marked as a server's, so the canvas signs in there.
final built = '<html>${'canvas ' * 400}</html>';
final page = Canvas.marked(built);

final bytes = utf8.encode('the bytes of a frame');
final sha = '${sha256.convert(bytes)}';

/// zonai caches a reader's scope for 5 seconds (galley_zonai's served_test).
Future<void> scopeCacheExpires() => Future<void>.delayed(const Duration(milliseconds: 5500));

void main() {
  late ZonaiServer zonai;
  late FrontServer front;
  late ZonaiConnection client;
  late HttpClient http;
  late Session owner, rae;
  late GalleyStore asOwner, asRae;
  late String galley, round;

  setUpAll(() async {
    zonai = await ZonaiServer.start(owners: [ownerEmail], project: '../galley_zonai');
    front = await FrontServer.start(zonai, page: built);
    // galley_server's client, as the CLI and the canvas reach Galley: at the door, never zonai.
    client = ZonaiConnection(front.url);
    // dart:io's, so what is sent and received is the wire's: it neither asks for gzip nor
    // undoes it unless a test says so.
    http = HttpClient()..autoUncompress = false;
  });

  var zonaiStopped = false;

  tearDownAll(() async {
    http.close();
    client.close();
    await front.stop();
    if (!zonaiStopped) await zonai.stop();
  });

  tearDown(() {
    printOnFailure(front.log);
    printOnFailure(zonai.log);
  });

  /// [method] [path] at the door, with [headers] and [body]: its status, headers and body.
  Future<(int, HttpHeaders, List<int>)> ask(
    String method,
    String path, {
    Map<String, String> headers = const {},
    List<int>? body,
  }) async {
    final request = await http.openUrl(method, front.url.resolve(path));
    request.headers.removeAll(HttpHeaders.acceptEncodingHeader);
    headers.forEach(request.headers.set);
    if (body != null) {
      request.contentLength = body.length;
      request.add(body);
    }
    final response = await request.close();
    final read = await response.fold(<int>[], (all, chunk) => all..addAll(chunk));
    return (response.statusCode, response.headers, read);
  }

  Future<Session> signIn(String email) async {
    final seen = zonai.sink.messages.length;
    await client.auth.sendCode(email);
    final mail = await zonai.sink.next(email, seen: seen);
    return client.auth.signIn(email, mail.code);
  }

  group('the door', () {
    test('is live, ready, and says each part a sign-in needs is well', () async {
      expect((await ask('GET', '/healthz')).$1, 200);
      expect((await ask('GET', '/readyz')).$1, 200);
      final (status, headers, body) = await ask('GET', '/status');
      expect(status, 200);
      expect(headers.value('cache-control'), 'no-store');
      expect(jsonDecode(utf8.decode(body)), {'zonai': null, 'mail': null});
    });

    test('serves its canvas with its length, and gzipped only to who asks', () async {
      final (status, headers, body) = await ask('GET', '/');
      expect((status, utf8.decode(body)), (200, page));
      expect(headers.contentLength, utf8.encode(page).length);
      expect(headers.value('content-encoding'), isNull);
      expect(headers.value('content-disposition'), 'inline');

      final (_, zipped, compressed) = await ask('GET', '/', headers: {'accept-encoding': 'gzip'});
      expect(zipped.value('content-encoding'), 'gzip');
      expect(zipped.contentLength, -1, reason: 'a gzipped length is not the page\'s');
      expect(utf8.decode(gzip.decode(compressed)), page);
    });

    test('answers a HEAD with the length a GET has, and no body', () async {
      final (status, headers, body) = await ask('HEAD', '/');
      expect((status, headers.contentLength), (200, utf8.encode(page).length));
      expect(body, isEmpty);
    });

    test('grants another origin nothing it can use', () async {
      for (final method in ['GET', 'OPTIONS']) {
        final (_, headers, _) = await ask(
          method,
          '/db/list',
          headers: {'origin': 'https://elsewhere.test', 'access-control-request-method': 'GET'},
        );
        expect(headers.value('access-control-allow-origin'), '${front.url}', reason: method);
        expect(headers.value('access-control-allow-credentials'), isNot('true'), reason: method);
      }
    });

    test('answers what it does not serve 404, in zonai\'s envelope, whatever the method', () async {
      for (final (method, path) in [
        ('GET', '/db/stream'),
        ('GET', '/files'),
        ('POST', '/'),
        ('DELETE', '/'),
        ('PATCH', '/galleys/ga1'),
      ]) {
        final (status, _, body) = await ask(method, path);
        expect(status, 404, reason: '$method $path');
        expect(jsonDecode(utf8.decode(body)), {
          'error': {'code': 'not_found', 'message': 'nothing is here'},
        }, reason: '$method $path');
      }
      // zonai's dashboard is a route of the canvas here.
      expect(utf8.decode((await ask('GET', '/_')).$3), page);
    });
  });

  group('signing in through the door', () {
    test('an owner is mailed a code and signs in', () async {
      owner = await signIn(ownerEmail);
      expect(owner.email, ownerEmail);
      asOwner = client.as(owner);
    });

    test('a stranger is told a code was sent, as an owner is, and is mailed none', () async {
      await client.auth.sendCode(strangerEmail);
      await Future<void>.delayed(const Duration(seconds: 1));
      expect(zonai.sink.countTo(strangerEmail), 0);
      expect(zonai.sink.countTo(ownerEmail), 1, reason: 'the population the absence is of');
    });
  });

  group('a round\'s bytes', () {
    Map<String, String> as(Session session) => {'authorization': 'Bearer ${session.token}'};

    test('are stored by the owner of the unfinished round that files them', () async {
      galley = await asOwner.createGalley('Demo', alias: 'Owner');
      final file = RoundFile(path: 'index.json', sha256: sha, size: bytes.length);
      round = await asOwner.createRound(galley, number: 1, frames: const [], manifest: [file]);
      await asOwner.addFiles(round, [file]);
      await asOwner.invite(galley, raeEmail);
      rae = await signIn(raeEmail);
      asRae = client.as(rae);
      await asRae.join(galley, alias: 'Rae');
      await scopeCacheExpires();

      expect((await ask('PUT', '/files/$sha', headers: as(rae), body: bytes)).$1, 403);
      expect((await ask('PUT', '/files/$sha', body: bytes)).$1, 401);
      final wrong = utf8.encode('other bytes');
      expect((await ask('PUT', '/files/$sha', headers: as(owner), body: wrong)).$1, 422);
      expect((await ask('PUT', '/files/$sha', headers: as(owner), body: bytes)).$1, 204);
    });

    test('are read by the owner, with their length, and by HEAD', () async {
      final (status, headers, body) = await ask('GET', '/files/$sha', headers: as(owner));
      expect(status, 200);
      expect(body, bytes);
      expect(headers.contentLength, bytes.length);
      expect(headers.value('content-type'), 'application/octet-stream');
      expect(headers.value('content-disposition'), 'inline');
      final (headed, headHeaders, none) = await ask('HEAD', '/files/$sha', headers: as(owner));
      expect((headed, headHeaders.contentLength), (200, bytes.length));
      expect(none, isEmpty);
    });

    test('are a reviewer\'s only once the round is finished, and stored no more', () async {
      expect((await ask('GET', '/files/$sha', headers: as(rae))).$1, 404, reason: 'unfinished');
      await asOwner.finishRound(round, Placements(const []));
      await scopeCacheExpires();
      final (status, _, body) = await ask('GET', '/files/$sha', headers: as(rae));
      expect(status, 200);
      expect(body, bytes);
      expect((await ask('PUT', '/files/$sha', headers: as(owner), body: bytes)).$1, 403);
    });

    test('of a name nobody files are not there, for anyone', () async {
      final unfiled = 'c' * 64;
      expect((await ask('GET', '/files/$unfiled', headers: as(owner))).$1, 404);
      expect((await ask('PUT', '/files/$unfiled', headers: as(owner), body: bytes)).$1, 403);
    });
  });

  test('with zonai gone, the door is alive and not ready, and says why', () async {
    await zonai.stop();
    zonaiStopped = true;
    expect((await ask('GET', '/healthz')).$1, 200);
    expect((await ask('GET', '/readyz')).$1, 503);
    final (status, _, body) = await ask('GET', '/status');
    expect(status, 503);
    // Only zonai is asserted: its sink, the door's relay, stopped with it, and the door's look
    // at the relay is kept for a minute (`RelayCheck.keep`).
    expect((jsonDecode(utf8.decode(body)) as Map)['zonai'], contains('could not be reached'));
  });
}
