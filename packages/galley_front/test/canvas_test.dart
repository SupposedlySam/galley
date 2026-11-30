import 'dart:convert';
import 'dart:io';

import 'package:galley_front/galley_front.dart';
import 'package:galley_server/galley_server.dart' show serverPageName;
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

/// The canvas's page as it is built, and as a Galley server answers it: marked as its own.
const asBuilt = '<html><head><title>Galley</title></head><body>canvas</body></html>';
const page =
    '<html><head><title>Galley</title>'
    '<meta name="$serverPageName" content="sign-in"></head><body>canvas</body></html>';

void main() {
  late Directory volume;
  late String built;
  late Canvas canvas;

  setUp(() async {
    // The canvas is built at <volume>/web, and a secret sits beside it, outside the root.
    volume = await Directory.systemTemp.createTemp('galley_canvas_');
    built = p.join(volume.path, 'web');
    void write(String path, String text) => File(p.join(built, path))
      ..createSync(recursive: true)
      ..writeAsStringSync(text);
    write('index.html', asBuilt);
    write('main.dart.js', 'main();');
    write('assets/fonts/MaterialIcons.otf', 'font');
    write('docs/index.html', '<html>docs</html>');
    File(p.join(volume.path, 'secret.txt')).writeAsStringSync('the operator\'s');
    canvas = Canvas(built);
  });
  tearDown(() => volume.delete(recursive: true));

  Future<(int, String, Answer)> get(String path, {String method = 'GET'}) async {
    final answer = await canvas.answer(FrontRequest(method: method, path: path, client: 'x'));
    final text = await utf8.decodeStream(answer.body ?? const Stream.empty());
    return (answer.status, text, answer);
  }

  group('a file of the canvas', () {
    test('is served as its type, revalidated on every load', () async {
      final (status, text, answer) = await get('/main.dart.js');
      expect((status, text), (200, 'main();'));
      expect(answer.length, 'main();'.length);
      expect(answer.headers, {
        'content-type': 'text/javascript; charset=utf-8',
        'cache-control': 'no-cache',
        'x-content-type-options': 'nosniff',
      });
    });

    test('a type that is not text has no charset', () async {
      final (status, _, answer) = await get('/assets/fonts/MaterialIcons.otf');
      expect(status, 200);
      expect(answer.headers['content-type'], 'font/otf');
    });

    test('the root, and a directory, are their index.html', () async {
      expect((await get('/')).$2, page);
      expect((await get('/docs')).$2, '<html>docs</html>');
      expect((await get('/docs/')).$2, '<html>docs</html>');
      expect((await get('/')).$3.headers['content-type'], 'text/html; charset=utf-8');
    });

    test('a name escaped in the path is the file it names', () async {
      expect((await get('/main%2Edart.js')).$2, 'main();');
    });

    test('HEAD is the length and no body', () async {
      final (status, _, answer) = await get('/main.dart.js', method: 'HEAD');
      expect((status, answer.length), (200, 'main();'.length));
      expect(answer.body, isNull);
    });
  });

  group('the canvas\'s page', () {
    test('says a Galley server served it, so the canvas signs in at the bare address', () async {
      final (status, text, answer) = await get('/');
      expect((status, text), (200, page));
      // Its length is the marked page's, not the file's.
      expect(answer.length, utf8.encode(page).length);
      expect(answer.headers, {
        'content-type': 'text/html; charset=utf-8',
        'cache-control': 'no-cache',
        'x-content-type-options': 'nosniff',
      });
      final (_, _, head) = await get('/', method: 'HEAD');
      expect(head.length, utf8.encode(page).length);
      expect(head.body, isNull);
    });

    test('is marked even when built with no head, and only the canvas\'s own page is', () async {
      File(p.join(built, 'index.html')).writeAsStringSync('<html>canvas</html>');
      expect(
        (await get('/')).$2,
        '<meta name="$serverPageName" content="sign-in"><html>canvas</html>',
      );
      // Another page in the build is a file like any other, served as it is.
      expect((await get('/docs/')).$2, '<html>docs</html>');
      expect((await get('/main.dart.js')).$2, 'main();');
    });
  });

  group('a path that names no file', () {
    test('with no extension is a route of the canvas, answered its page', () async {
      for (final route in ['/galleys/ga1', '/galleys/ga1/rounds/r2', '/sign-in']) {
        final (status, text, _) = await get(route);
        expect((status, text), (200, page), reason: route);
      }
    });

    test('with an extension is 404, never the page', () async {
      for (final missing in ['/missing.js', '/assets/missing.png', '/flutter.js.map']) {
        expect((await get(missing)).$1, 404, reason: missing);
      }
    });
  });

  group('nothing outside the canvas is served', () {
    test('by climbing, however it is spelled', () async {
      for (final climb in [
        '/../secret.txt',
        '/assets/../../secret.txt',
        '/%2e%2e/secret.txt',
        '/%2E%2E/secret.txt',
        '/assets/%2e%2e/%2e%2e/secret.txt',
        '/..%2fsecret.txt',
        '/..%5csecret.txt',
        '/..',
        '/%2e%2e',
      ]) {
        final (status, text, _) = await get(climb);
        expect(status, 404, reason: climb);
        expect(text, isNot(contains('operator')), reason: climb);
      }
    });

    test('nor by a link inside the canvas pointing out of it', () async {
      Link(p.join(built, 'out.txt')).createSync(p.join(volume.path, 'secret.txt'));
      Link(p.join(built, 'outside')).createSync(volume.path);
      expect((await get('/out.txt')).$1, 404);
      expect((await get('/outside/secret.txt')).$1, 404);
    });

    test('while a link that stays inside is followed', () async {
      Link(p.join(built, 'app.js')).createSync(p.join(built, 'main.dart.js'));
      expect((await get('/app.js')).$2, 'main();');
    });

    test('a path that does not decode is 404', () async {
      expect((await get('/%E0%A4%A')).$1, 404);
      expect((await get('/%zz')).$1, 404);
    });
  });

  test('a canvas with no page is 404 for its routes, not an error', () async {
    File(p.join(built, 'index.html')).deleteSync();
    expect((await get('/galleys/ga1')).$1, 404);
    expect((await get('/')).$1, 404);
  });
}
