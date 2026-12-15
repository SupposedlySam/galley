import 'dart:convert';
import 'dart:io';

import 'package:galley_core/galley_core.dart' show galleyVersion;
import 'package:galley_front/galley_front.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

const _sha = 'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855';

/// Access that records who asked and denies everyone: enough to see a request reached files.
final class _Files implements FileAccess {
  final asked = <String>[];

  @override
  Future<Access> mayRead(String token, String sha256, {required String client}) async {
    asked.add(sha256);
    return Access.denied;
  }

  @override
  Future<Access> mayWrite(String token, String sha256, {required String client}) async {
    asked.add(sha256);
    return Access.denied;
  }
}

void main() {
  late Directory volume;
  late List<String> zonai;
  late _Files access;
  late FrontDoor door;

  setUp(() async {
    volume = await Directory.systemTemp.createTemp('galley_door_');
    File(p.join(volume.path, 'web', 'index.html'))
      ..createSync(recursive: true)
      ..writeAsStringSync('canvas');
    zonai = [];
    access = _Files();
    door = FrontDoor(
      zonai: ZonaiDoor(
        MockClient((r) async {
          zonai.add('${r.method} ${r.url.path}');
          return http.Response('{"data":null}', 200, headers: {'content-type': 'application/json'});
        }),
        Uri.parse('http://127.0.0.1:8090'),
      ),
      files: FrontFiles(BlobStore(p.join(volume.path, 'files')), access),
      status: FrontStatus({'zonai': () async => null}),
      canvas: Canvas(p.join(volume.path, 'web')),
    );
  });
  tearDown(() => volume.delete(recursive: true));

  /// Which part answered [method] [path]: zonai, files, status, version, canvas, or 404 from
  /// nobody.
  Future<String> reached(String method, String path) async {
    final (z, f) = (zonai.length, access.asked.length);
    final answer = await door.answer(
      FrontRequest(
        method: method,
        path: path,
        headers: {'authorization': 'Bearer t1', 'content-length': '0'},
        client: '203.0.113.7',
      ),
    );
    final body = await utf8.decodeStream(answer.body ?? const Stream.empty());
    if (zonai.length > z) return 'zonai';
    if (access.asked.length > f) return 'files';
    if (body.contains('"zonai":null')) return 'status';
    if (body == '{"galley":"$galleyVersion"}') return 'version';
    if (body == Canvas.marked('canvas')) return 'canvas';
    return '${answer.status}';
  }

  test('every request reaches the one part it is for, and nothing else answers', () async {
    final routes = {
      ('GET', '/db/list'): 'zonai',
      ('PATCH', '/db'): 'zonai',
      ('POST', '/auth/refresh'): 'zonai',
      ('GET', '/files/$_sha'): 'files',
      ('HEAD', '/files/$_sha'): 'files',
      ('PUT', '/files/$_sha'): 'files',
      ('GET', '/status'): 'status',
      ('GET', '/version'): 'version',
      ('GET', '/'): 'canvas',
      ('HEAD', '/'): '200',
      ('GET', '/galleys/ga1'): 'canvas',
      ('GET', '/dbx'): 'canvas',
      ('GET', '/statuses'): 'canvas',
      // zonai's dashboard is not zonai's to answer here: it is a route of the canvas.
      ('GET', '/_'): 'canvas',
      // Under a part's prefix but not one of its paths: 404, never the canvas's page.
      ('GET', '/db/stream'): '404',
      ('GET', '/files'): '404',
      ('GET', '/files/'): '404',
      ('GET', '/files/$_sha/x'): '404',
      ('POST', '/status'): '404',
      ('HEAD', '/status'): '404',
      ('POST', '/version'): '404',
      ('HEAD', '/version'): '404',
      ('GET', '/versions'): 'canvas',
      // galley serve's API is not this server's: 404 in JSON, never the canvas's page, which a
      // canvas with no ?galley= read as "answered 200, not JSON".
      ('GET', '/api/galley'): '404',
      ('GET', '/api'): '404',
      ('POST', '/api/marks'): '404',
      ('GET', '/apis'): 'canvas',
      // Signing in through Cloudflare Access is a server behind it's alone (D51).
      ('POST', '/access'): '404',
      ('GET', '/access'): '404',
      ('POST', '/'): '404',
      ('PUT', '/galleys/ga1'): '404',
      ('DELETE', '/'): '404',
    };
    final seen = {for (final (m, path) in routes.keys) (m, path): await reached(m, path)};
    expect(seen, routes);
  });

  test('off Cloudflare Access, the headers Access sets change nothing', () async {
    // Access's email header is a header, which anyone can write; its token, a token nobody
    // here verifies. Neither signs anyone in, and neither reaches zonai.
    final forged = {
      'cf-access-authenticated-user-email': 'mallory@example.com',
      'cf-access-jwt-assertion': 'a.b.c',
    };
    final upstream = <Map<String, String>>[];
    final watched = FrontDoor(
      zonai: ZonaiDoor(
        MockClient((r) async {
          upstream.add(r.headers);
          return http.Response('{"data":null}', 200);
        }),
        Uri.parse('http://127.0.0.1:8090'),
      ),
      files: door.files,
      status: door.status,
      canvas: door.canvas,
    );
    Future<int> status(String method, String path) async => (await watched.answer(
      FrontRequest(method: method, path: path, headers: forged, client: '203.0.113.7'),
    )).status;
    expect(await status('POST', '/access'), 404);
    expect(upstream, isEmpty);
    expect(await status('GET', '/db/list'), 200);
    expect(upstream.single.keys, isNot(contains(startsWith('cf-access'))));
    expect(upstream.single['x-forwarded-for'], '203.0.113.7');
  });

  test('galley serve\'s API is refused in JSON, saying how a galley here opens', () async {
    for (final path in ['/api/galley', '/api/rounds/1/files/index.json']) {
      final answer = await door.answer(
        FrontRequest(method: 'GET', path: path, headers: const {}, client: '203.0.113.7'),
      );
      expect(answer.status, 404, reason: path);
      expect(answer.headers['content-type'], 'application/json', reason: path);
      // Read twice: the door keeps one answer, and a body read once would be empty the second.
      for (final _ in [1, 2]) {
        final body = jsonDecode(await utf8.decodeStream(answer.body!)) as Map<String, Object?>;
        final error = body['error'] as Map<String, Object?>;
        expect(error['code'], 'not_found');
        expect(error['message'], contains('?galley=<id>'));
      }
    }
  });

  test('the version is answered every time it is asked, not once', () async {
    // The door keeps one answer for it: a body that could be read only once would answer the
    // second operator who asks with nothing.
    for (final _ in [1, 2, 3]) {
      expect(await reached('GET', '/version'), 'version');
    }
  });

  test('a status with a part wrong is 503, each part named with what is wrong', () async {
    final status = FrontStatus({
      'zonai': () async => null,
      'mail': () async => 'no mail relay is set',
    });
    final answer = await status.answer();
    expect(answer.status, 503);
    expect(answer.headers['cache-control'], 'no-store');
    expect(jsonDecode(await utf8.decodeStream(answer.body!)), {
      'zonai': null,
      'mail': 'no mail relay is set',
    });
    final well = await FrontStatus({'zonai': () async => null}).answer();
    expect(well.status, 200);
  });
}
