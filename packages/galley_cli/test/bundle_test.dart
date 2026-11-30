@Timeout(Duration(minutes: 15))
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:galley_cli/galley_cli.dart';
import 'package:galley_core/galley_core.dart';
import 'package:galley_server/galley_server.dart';
import 'package:galley_server/mail_sink.dart';
import 'package:test/test.dart';

import 'support/server.dart';

// `galley bundle` (DESIGN D18, D19): a Galley server written out for a machine elsewhere. The
// bundle for this machine is run here, through its own `run`, as a host would run it; the
// bundle for Linux is checked to be Linux's, since nothing here can run it.

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('galley_bundle_'));
  tearDown(() => tmp.deleteSync(recursive: true));

  String canvas() {
    final web = Directory('${tmp.path}/web')..createSync();
    File('${web.path}/index.html').writeAsStringSync('<html>canvas</html>');
    return web.path;
  }

  Future<(int, String, String)> bundle(
    List<String> args, {
    Future<Uint8List> Function(Uri url)? fetch,
    String? cacheRoot,
  }) async {
    final (out, err) = (StringBuffer(), StringBuffer());
    final code = await runGalley(
      ['bundle', ...args],
      GalleyContext(
        out: out,
        err: err,
        environment: {'GALLEY_CACHE': cacheRoot ?? cache.root},
        fetch: fetch ?? httpFetch,
        now: () => DateTime.utc(2026, 11, 27, 12),
      ),
    );
    return (code, '$out', '$err');
  }

  final here = '${Target.current}';

  test('for this machine, runs by its own `run`: the canvas, a sign-in mailed by the '
      'operator\'s relay, and writes judged by Galley\'s rules', () async {
    final to = '${tmp.path}/server';
    final (code, out, err) = await bundle([to, '--platform', here, '--web', canvas()]);
    expect((code, err), (0, ''));
    expect(out, contains('Writing a Galley server for $here to $to'));

    final port = await freePort();
    final url = Uri.parse('http://127.0.0.1:$port');
    final relay = await MailSink.start();
    addTearDown(relay.close);
    final data = '${tmp.path}/data';
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 1);
    addTearDown(client.close);
    Future<(int, String)> page(String path) async {
      final r = await (await client.getUrl(url.resolve(path))).close();
      return (r.statusCode, await utf8.decodeStream(r));
    }

    // Started from another directory: `run` finds its files beside itself.
    Future<(Process, StringBuffer)> start() async {
      final server = await Process.start(
        '$to/run',
        [],
        workingDirectory: tmp.path,
        environment: {
          'GALLEY_DATA': data,
          'GALLEY_HTTP': '127.0.0.1:$port',
          'GALLEY_ZONAI_PORT': '${await freePort()}',
          'GALLEY_URL': '$url',
          'GALLEY_OWNERS': 'op@example.com',
          'GALLEY_SMTP_HOST': '127.0.0.1',
          'GALLEY_SMTP_PORT': '${relay.port}',
          'GALLEY_MAIL_FROM': 'galley@galley.invalid',
        },
      );
      final said = StringBuffer();
      server.stdout.transform(utf8.decoder).listen(said.write);
      server.stderr.transform(utf8.decoder).listen(said.write);
      addTearDown(() async {
        server.kill();
        // A `run` that does not stop when told is a failure the test reports, not a wait: what
        // is left of this bundle is stopped by force.
        await server.exitCode.timeout(
          const Duration(seconds: 10),
          onTimeout: () async {
            await Process.run('pkill', ['-9', '-f', to]);
            return server.exitCode;
          },
        );
      });
      int? ready;
      for (var i = 0; i < 600 && ready != 200; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        try {
          ready = (await page('/readyz')).$1;
        } on IOException {
          // Not listening yet.
        }
      }
      expect(ready, 200, reason: '$said');
      return (server, said);
    }

    var (server, said) = await start();
    // The hosted front door marks the canvas's page as a server's, so it signs in there.
    expect(await page('/'), (
      200,
      '<meta name="$serverPageName" content="sign-in"><html>canvas</html>',
    ));

    final zonai = ZonaiConnection(url);
    addTearDown(zonai.close);
    final seen = relay.messages.length;
    await zonai.auth.sendCode('op@example.com');
    final mail = await relay.next('op@example.com', seen: seen);
    final session = await zonai.auth.signIn('op@example.com', mail.code);
    final account = ServerAccount(zonai.as(session));
    expect(await account.create('Bundled', alias: 'Op'), isNotEmpty);
    // A refusal only Galley's rules make: an alias galley_core will not read.
    await expectLater(account.create('Blank', alias: ' '), throwsA(isA<Refused>()));

    // Its secrets were made on the first start, kept readable by their owner alone.
    final secrets = File('$data/secrets.env');
    expect(secrets.statSync().modeString(), 'rw-------');
    final made = secrets.readAsLinesSync();
    expect(made.map((l) => l.split('=').first), ['JWT_SECRET', 'PASSWORD_SECRET']);
    expect(made.map((l) => l.split('=').last).toSet(), hasLength(2));

    // The server is the two of them: when zonai stops, `run` stops the door, and fails, so the
    // machine's supervisor starts the pair again.
    final killed = await Process.run('pkill', ['-f', '$to/zonai/zonai serve']);
    expect(killed.exitCode, 0, reason: 'no zonai of this bundle was running');
    expect(await server.exitCode.timeout(const Duration(seconds: 15)), 1);
    expect('$said', contains('galley: zonai stopped'));
    await expectLater(page('/readyz'), throwsA(isA<IOException>()));

    // Started again on the same data, with the same secrets: the session signed in before is
    // still one.
    (server, said) = await start();
    expect(secrets.readAsLinesSync(), made);
    expect(await account.memberships(), hasLength(1), reason: '$said');
  }, skip: Platform.isWindows ? 'a POSIX run script' : null);

  test('for Linux: Linux programs, zonai\'s pinned native libraries, the canvas, and how it was '
      'made', () async {
    final to = '${tmp.path}/linux';
    final (code, out, err) = await bundle([to, '--web', canvas()]);
    expect((code, err), (0, ''));
    expect(out, contains('cd $to && fly deploy --ha=false --remote-only'));

    List<String> entries(String dir) => [
      for (final e in Directory(dir).listSync(recursive: true))
        if (e is File) e.path.substring(dir.length + 1),
    ]..sort();
    final all = entries(to);
    expect(all.where((e) => !e.startsWith('zonai/.zonai/')), [
      'Dockerfile',
      'bundle.json',
      'front',
      'public/index.html',
      'run',
      'zonai/lib/src/email_templates/otp_code.html',
      'zonai/zonai',
      'zonai/zonai.contract',
      'zonai/zonai.yaml',
    ]);
    // The rules and hooks, compiled: each program beside the contract zonai reads it by.
    final hooks = [
      for (final e in all)
        if (e.startsWith('zonai/.zonai/executables/') && e.endsWith('.exe')) e,
    ];
    expect(hooks, contains('zonai/.zonai/executables/db_rules.exe'));
    for (final hook in hooks) {
      expect(all, contains('$hook.contract'));
    }
    expect(all.where((e) => e.startsWith('zonai/.zonai/migrations/')), isNotEmpty);

    // zonai's own native libraries for Linux, as Galley pinned them, not as zonai fetched them.
    final pinned = switch (await cache.unpacked(
      PinnedNativeLibs.forTarget(const Target('linux', 'x64'))!,
    )) {
      UnpackedAt(:final directory) => directory,
      NotUnpacked(:final why) => fail(why),
    };
    final libs = [
      for (final e in all)
        if (e.startsWith('zonai/.zonai/lib/') && !e.endsWith('.stamp'))
          e.substring('zonai/.zonai/lib/'.length),
    ];
    expect(libs, unorderedEquals(['libargon2sodium.so', 'libresqlite.so']));
    for (final lib in libs) {
      expect(
        File('$to/zonai/.zonai/lib/$lib').readAsBytesSync(),
        File('$pinned/$lib').readAsBytesSync(),
        reason: lib,
      );
    }

    // An ELF file (0x7f "ELF"), 64-bit (class 2), little-endian, for x86-64 (machine 0x3e).
    for (final exe in ['zonai/zonai', 'front', ...hooks]) {
      final head = File('$to/$exe').openSync();
      final bytes = head.readSync(20);
      head.closeSync();
      expect(
        [...bytes.sublist(0, 6), bytes[18], bytes[19]],
        [0x7f, 0x45, 0x4c, 0x46, 2, 1, 0x3e, 0],
        reason: '$exe is not an x86-64 ELF executable',
      );
    }
    for (final exe in ['zonai/zonai', 'front', 'run', ...hooks]) {
      expect(File('$to/$exe').statSync().mode & 0x49, 0x49, reason: '$exe is not executable');
    }
    expect(jsonDecode(File('$to/bundle.json').readAsStringSync()), {
      'galley': galleyVersion,
      'platform': 'linux-x64',
      'zonai': zonaiVersion,
      'canvas': 'a build',
      'made': '2026-11-27T12:00:00.000Z',
    });
    final docker = File('$to/Dockerfile').readAsStringSync();
    expect(docker, contains('CMD ["/galley/run"]'));
    // Its base is pinned by digest: one FROM, naming the image by its sha256.
    expect(
      [
        for (final l in docker.split('\n'))
          if (l.startsWith('FROM ')) l,
      ],
      [matches(RegExp(r'^FROM debian:bookworm-slim@sha256:[0-9a-f]{64}$'))],
    );
  });

  group('refuses', () {
    test('a directory that is not empty, and writes nothing into it', () async {
      final to = Directory('${tmp.path}/full')..createSync();
      File('${to.path}/kept').writeAsStringSync('mine');
      final (code, _, err) = await bundle([to.path, '--platform', here, '--web', canvas()]);
      expect(code, isNot(0));
      expect(err, contains('${to.path} is not empty'));
      expect([for (final e in to.listSync()) e.path], ['${to.path}/kept']);
    });

    test('a machine it cannot build for, naming those it can', () async {
      for (final platform in ['windows-x64', 'linux_amd64', 'linux']) {
        final (code, _, err) = await bundle(['${tmp.path}/w', '--platform', platform]);
        expect(code, 64, reason: platform);
        expect(err, contains('not $platform'));
        expect(err, contains('linux-x64, linux-arm64'));
      }
      expect(Directory('${tmp.path}/w').existsSync(), isFalse);
    });

    test('with no canvas, since its reviewers would open nothing', () async {
      // A cache of its own, empty. The suite's is this user's, and once `galley serve` or
      // `galley bundle` has fetched the released canvas into it, an offline fetch is never
      // asked: this passed only on a machine that had never fetched a canvas. Empty costs
      // nothing here, as the canvas is looked for before anything is built.
      final (code, _, err) = await bundle(
        ['${tmp.path}/nc', '--platform', here],
        fetch: (url) async => throw const SocketException('offline'),
        cacheRoot: Directory('${tmp.path}/cache').path,
      );
      expect(code, isNot(0));
      expect(err, contains('no canvas to serve'));
      expect(Directory('${tmp.path}/nc').existsSync(), isFalse);
    });
  });
}
