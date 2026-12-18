/// `galley host` (docs/DESIGN.md D19): Galley's zonai project behind its front door, built
/// from this source, run on this machine, and used through the CLI's own commands as a person
/// at their machine uses it.
///
/// linked_test proves what each command asks and says, on a server held in memory; galley_zonai
/// and galley_front prove the rules and the door, served. These prove the CLI and the server it
/// starts meet: a URL as the CLI writes it reaches the door (an in-memory server reads no URL,
/// and so missed `//auth`), a code it writes signs in, and a round is reviewed whole.
///
/// The first run builds the server into the user cache, which takes minutes; later runs find it
/// there (support/server.dart says why).
@Timeout(Duration(minutes: 10))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:galley_cli/galley_cli.dart';
import 'package:galley_cli/src/linked.dart' show SessionStore;
import 'package:galley_server/galley_server.dart';
import 'package:galley_server/mail_sink.dart';
import 'package:galley_server/testing.dart' show TestKey, certsOf, claimsFor;
import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import 'support/round.dart';
import 'support/server.dart';

const ownerEmail = 'host-owner@example.com';

/// zonai caches a reader's scope for 5 seconds (galley_zonai's served_test).
Future<void> scopeCacheExpires() => Future<void>.delayed(const Duration(milliseconds: 5500));

void main() {
  late Directory tmp;
  setUpAll(() => tmp = Directory.systemTemp.createTempSync('galley_host_'));
  tearDownAll(() => tmp.deleteSync(recursive: true));

  /// A built canvas, so a start fetches nothing.
  String canvas() {
    final web = Directory('${tmp.path}/web');
    if (!web.existsSync()) {
      web.createSync();
      File('${web.path}/index.html').writeAsStringSync('<html>canvas</html>');
      File('${web.path}/main.dart.js').writeAsStringSync('// the canvas');
    }
    return web.path;
  }

  group('a server it starts', () {
    late LocalServer server;
    final logged = <String>[];

    setUpAll(() async {
      server = await LocalServer.start(
        data: '${tmp.path}/data',
        cache: cache,
        port: 0,
        canvas: canvas(),
        environment: const {'GALLEY_OWNERS': ownerEmail},
        log: logged.add,
      );
    });
    tearDownAll(() => server.close());
    tearDown(() => printOnFailure(logged.join('\n')));

    /// One person at their own machine, using [server] through the CLI's commands. The code a
    /// login asks for is the one the server writes to its otp directory, as the person reads
    /// it there and types it.
    ({Future<int> Function(List<String>) run, StringBuffer out, StringBuffer err}) machine(
      String name,
    ) {
      final app = Directory('${tmp.path}/$name')..createSync();
      final out = StringBuffer(), err = StringBuffer();
      String? code;
      return (
        run: (args) async {
          out.clear();
          err.clear();
          code = null;
          return runGalley(
            ['--app', app.path, ...args],
            GalleyContext(
              out: out,
              err: err,
              connect: (url) =>
                  _Written(ZonaiConnection(url), server.otpDirectory, (c) => code = c),
              environment: {'GALLEY_CACHE': '${app.path}/cache'},
              renderer: ({required app, required test, required flutter, required testArgs}) =>
                  _Rendering(),
              readLine: () => code,
              typed: () => true,
            ),
          );
        },
        out: out,
        err: err,
      );
    }

    test('reviews a round whole through the CLI: an owner pushes and answers, a reviewer they '
        'invite marks and verifies, and the mark is carried into the next round', () async {
      final url = '${server.url}';
      final owner = machine('owner');
      expect(await owner.run(['login', url, '--email', ownerEmail]), 0, reason: '${owner.err}');
      expect('${owner.out}', 'Signed in to $url/ as $ownerEmail.\n');
      expect(
        await owner.run(['link', url, '--create', 'Hosted', '--alias', 'Ann']),
        0,
        reason: '${owner.err}',
      );
      final id = (jsonDecode(
        File('${tmp.path}/owner/.galley/server.json').readAsStringSync(),
      ) as Map)['galley'];
      expect(await owner.run(['push']), 0, reason: '${owner.err}');
      expect('${owner.out}', contains('Round 1: 2 of 2 planned frames'));
      expect(await owner.run(['invite', 'host-rae@example.com']), 0, reason: '${owner.err}');

      final rae = machine('rae');
      expect(await rae.run(['login', url, '--email', 'host-rae@example.com']), 0);
      expect(
        await rae.run(['link', url, '--galley', '$id', '--alias', 'Rae']),
        0,
        reason: '${rae.err}',
      );
      await scopeCacheExpires();
      expect(await owner.run(['members']), 0, reason: '${owner.err}');
      expect('${owner.out}', 'Ann  owner\nRae  reviewer\n');

      expect(
        await rae.run(['mark', '--frame', '$drawn', '--at', '20,20', '--note', 'Cramped']),
        0,
        reason: '${rae.err}',
      );
      final markId = '${rae.out}'.split(':').first;
      expect(await owner.run(['answer', markId, 'wont-fix', '--note', 'By design']), 0);
      expect(await owner.run(['push']), 0, reason: '${owner.err}');
      expect('${owner.out}', contains('$markId  exact'));
      await scopeCacheExpires();
      expect(await rae.run(['verify', markId]), 0, reason: '${rae.err}');
      expect('${rae.out}', '$markId: verified\n');

      expect(await rae.run(['pull', '--json', '--all']), 0, reason: '${rae.err}');
      final item = ((jsonDecode('${rae.out}') as Map)['items'] as List).single as Map;
      expect((item['id'], item['round'], item['raised_in']), (markId, 2, 1));
      expect(
        [
          for (final e in ((item['mark'] as Map)['history'] as List).cast<Map<String, Object?>>())
            (e['event'], e['by']),
        ],
        [('answered', 'Ann'), ('verified', 'Rae')],
      );
    });

    test('mails nobody it has not invited, and tells them the same', () async {
      final stranger = machine('stranger');
      expect(await stranger.run(['login', '${server.url}', '--email', 'nobody@example.com']), 1);
      expect('${stranger.err}', contains('If nobody@example.com is invited'));
      expect('${stranger.err}', contains('no code was given'));
      expect(File('${server.otpDirectory}/nobody@example.com').existsSync(), isFalse);
      // The population: the codes it did write are there, and are its own users'.
      expect({
        for (final f in Directory(server.otpDirectory).listSync()) f.uri.pathSegments.last,
      }, containsAll([ownerEmail, 'host-rae@example.com']));
    });

    test('keeps its data, its codes and its secrets readable by its owner only', () {
      String mode(String path) => FileStat.statSync(path).modeString();
      expect(mode(server.data), 'rwx------');
      expect(mode(server.otpDirectory), 'rwx------');
      expect(mode('${server.data}/secrets.json'), 'rw-------');
      expect(mode('${server.otpDirectory}/$ownerEmail'), 'rw-------');
      final secrets = jsonDecode(File('${server.data}/secrets.json').readAsStringSync()) as Map;
      expect(secrets.keys, {'JWT_SECRET', 'PASSWORD_SECRET'});
      expect(secrets.values.toSet(), hasLength(2), reason: 'two secrets, not one twice');
    }, skip: Platform.isWindows ? 'no modes' : null);

    test(
      'serves the canvas at its root, from the same origin as the API, where it was built',
      () async {
        final client = HttpClient();
        addTearDown(client.close);
        Future<(int, String)> page(String path) async {
          final r = await (await client.getUrl(server.url.resolve(path))).close();
          return (r.statusCode, await utf8.decodeStream(r));
        }

        // The front door marks the canvas's page as a server's, so it signs in there.
        const marked = '<meta name="$serverPageName" content="sign-in"><html>canvas</html>';
        expect(await page('/'), (200, marked));
        expect(await page('/?galley=g1'), (200, marked));
        expect(await page('/main.dart.js'), (200, '// the canvas'));
        expect((await page('/readyz')).$1, 200);
        expect(Directory('${server.data}/public').listSync(), isEmpty, reason: 'not copied');
      },
    );

    test('started again on the same data keeps its sessions, and mails by the operator\'s '
        'relay when given one, writing no code', () async {
      final owner = machine('owner');
      await server.close();
      final relay = await MailSink.start();
      addTearDown(relay.close);
      server = await LocalServer.start(
        data: '${tmp.path}/data',
        cache: cache,
        port: 0,
        canvas: canvas(),
        environment: {
          'GALLEY_OWNERS': ownerEmail,
          'GALLEY_SMTP_HOST': '127.0.0.1',
          'GALLEY_SMTP_PORT': '${relay.port}',
          'GALLEY_MAIL_FROM': 'galley@galley.invalid',
        },
        log: logged.add,
      );
      // The owner signed in before the restart: on another port now, so the session is found
      // by asking zonai with it, as `galley members` does, once relinked to the new URL.
      final link = File('${tmp.path}/owner/.galley/server.json').readAsStringSync();
      final before = Uri.parse((jsonDecode(link) as Map)['url'] as String);
      final kept = SessionStore('${tmp.path}/owner/cache/sessions').read(before)!;
      final store = ZonaiConnection(server.url);
      addTearDown(store.close);
      expect(await store.as(kept).memberships(), hasLength(1), reason: 'the same secrets');

      final otp = File('${server.otpDirectory}/$ownerEmail')..deleteSync();
      final seen = relay.messages.length;
      await store.auth.sendCode(ownerEmail);
      final mail = await relay.next(ownerEmail, seen: seen);
      expect(mail.code, matches(RegExp(r'^\w{4,}$')));
      expect(otp.existsSync(), isFalse, reason: 'the relay was given: nothing is written');
      expect(await owner.run(['members']), isNot(0), reason: 'linked to the old port');
    });
  });

  // Behind Cloudflare Access (DESIGN D51), with real zonai: the door catches zonai's mail
  // itself, so a person signs in with nothing mailed and nothing typed. Access is stood in for
  // by a team on loopback publishing a test key, and its edge by a client that adds the
  // header the edge adds.
  group('a server it starts behind Cloudflare Access', () {
    late LocalServer server;
    late HttpServer team;
    late String issuer;
    final logged = <String>[];
    const audience = 'galley-aud';

    setUpAll(() async {
      team = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      team.listen((request) {
        request.response
          ..headers.contentType = ContentType.json
          ..write(certsOf([TestKey.served]));
        request.response.close();
      });
      issuer = 'http://127.0.0.1:${team.port}';
      server = await LocalServer.start(
        data: '${tmp.path}/behind_access',
        cache: cache,
        port: 0,
        canvas: canvas(),
        environment: {
          'GALLEY_OWNERS': ownerEmail,
          'GALLEY_ACCESS_TEAM': issuer,
          'GALLEY_ACCESS_AUD': audience,
        },
        log: logged.add,
      );
    });
    tearDownAll(() async {
      await server.close();
      await team.close(force: true);
    });
    tearDown(() => printOnFailure(logged.join('\n')));

    /// What Access's edge adds to a request from [email].
    Map<String, String> edge(String email) {
      final claims = claimsFor(
        OperatorSettings.from({'GALLEY_ACCESS_TEAM': issuer, 'GALLEY_ACCESS_AUD': audience})
            .access!,
        email: email,
        now: DateTime.now(),
      );
      return {'cf-access-jwt-assertion': TestKey.served.sign(claims)};
    }

    test('signs in the person Access proved through the CLI, mailing and writing nothing, and '
        'their session works', () async {
      final app = Directory('${tmp.path}/access_owner')..createSync();
      final out = StringBuffer(), err = StringBuffer();
      Future<int> run(List<String> args) {
        out.clear();
        err.clear();
        return runGalley(
          ['--app', app.path, ...args],
          GalleyContext(
            out: out,
            err: err,
            connect: (url) => ZonaiConnection(url, headers: edge(ownerEmail)),
            environment: {'GALLEY_CACHE': '${app.path}/cache'},
            readLine: () => fail('nothing is typed'),
            typed: () => true,
          ),
        );
      }

      final url = '${server.url}';
      expect(await run(['login', url]), 0, reason: '$err');
      expect('$out', contains('as $ownerEmail, through Cloudflare Access'));
      expect(await run(['link', url, '--create', 'Notes', '--alias', 'Owner']), 0, reason: '$err');
      expect(await run(['members']), 0, reason: '$err');
      expect('$out', contains('Owner'));
      expect(Directory(server.otpDirectory).listSync(), isEmpty, reason: 'no code was written');
    });

    test('refuses a request without Access\'s token, and a code asked for with it', () async {
      Future<(int, String)> post(String path, Map<String, String> headers) async {
        final r = await http.post(
          server.url.resolve(path),
          headers: {'content-type': 'application/json', ...headers},
          body: jsonEncode({'type': 'sendOtp', 'table': 'users', 'email': ownerEmail}),
        );
        return (r.statusCode, r.body);
      }

      final bare = await post('/access', const {});
      expect(bare.$1, 403, reason: bare.$2);
      expect(bare.$2, contains('access_required'));
      final asked = await post('/auth', edge(ownerEmail));
      expect(asked.$1, 403, reason: asked.$2);
      expect(asked.$2, contains('access_sign_in'));
      // A positive control: the same token signs in.
      expect((await post('/access', edge(ownerEmail))).$1, 200);
      final stranger = await post('/access', edge('nobody@example.com'));
      expect(stranger.$1, 403, reason: stranger.$2);
      expect(stranger.$2, contains('not_invited'));
    });

    // Issue #11: `galley host` judged Access from its `--owner` alone while its programs
    // inherited the shell's GALLEY_ACCESS_TEAM, so a relay was set beside it and the door
    // refused to start; and GALLEY_URL was always replaced by loopback.
    test('the host command, run with Access\'s settings and GALLEY_URL in its environment, '
        'serves behind Access at that address, writing no code', () async {
      final data = '${tmp.path}/host_access';
      final out = StringBuffer(), err = StringBuffer();
      final stop = Completer<void>();
      final hosted = runGalley(
        ['host', '--port', '0', '--data', data, '--web', canvas()],
        GalleyContext(
          out: out,
          err: err,
          untilStopped: () => stop.future,
          environment: {
            ...Platform.environment,
            'GALLEY_CACHE': cache.root,
            'GALLEY_OWNERS': ownerEmail,
            'GALLEY_ACCESS_TEAM': issuer,
            'GALLEY_ACCESS_AUD': audience,
            'GALLEY_URL': 'https://galley.example.com',
          },
        ),
      );
      addTearDown(() async {
        if (!stop.isCompleted) stop.complete();
        await hosted;
      });
      final at = RegExp(r'Hosting .* at (\S+)  ');
      final deadline = DateTime.now().add(const Duration(minutes: 2));
      while (at.firstMatch('$out') == null) {
        expect(DateTime.now().isBefore(deadline), isTrue, reason: 'not started: $out $err');
        final code = await Future.any([
          hosted.then<int?>((c) => c),
          Future<int?>.delayed(const Duration(milliseconds: 100)),
        ]);
        expect(code, isNull, reason: 'it stopped: $err');
      }
      final url = Uri.parse(at.firstMatch('$out')![1]!);
      expect('$out', contains('Reviewers sign in through Cloudflare Access ($issuer)'));

      final bare = await http.get(url.resolve('/version'));
      expect(bare.statusCode, 403, reason: bare.body);
      expect(bare.body, contains('access_required'));
      final through = await http.get(url.resolve('/version'), headers: edge(ownerEmail));
      expect(through.statusCode, 200, reason: through.body);
      expect(through.headers['access-control-allow-origin'], 'https://galley.example.com');
      final signedIn = await http.post(
        url.resolve('/access'),
        headers: {'content-type': 'application/json', ...edge(ownerEmail)},
      );
      expect(signedIn.statusCode, 200, reason: signedIn.body);
      expect(Directory('$data/otp').listSync(), isEmpty, reason: 'no code was written');

      stop.complete();
      expect(await hosted, 0, reason: '$err');
    });
  });

  group('the host command', () {
    test('refuses a --web with no build in it, before starting anything', () async {
      final err = StringBuffer();
      final code = await runGalley([
        'host',
        '--port',
        '0',
        '--data',
        '${tmp.path}/noweb',
        '--web',
        tmp.path,
      ], GalleyContext(out: StringBuffer(), err: err, environment: {'GALLEY_CACHE': cache.root}));
      expect(code, isNot(0));
      expect('$err', contains('has no index.html'));
      expect(Directory('${tmp.path}/noweb').existsSync(), isFalse);
    });

    test('refuses a port another Galley holds, naming its release, before starting anything '
        '(the build, zonai, or its data)', () async {
      final held = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => held.close(force: true));
      held.listen((request) {
        request.response.write(jsonEncode({'galley': '0.5.25'}));
        request.response.close();
      });
      final out = StringBuffer(), err = StringBuffer();
      final code = await runGalley([
        'host',
        '--port',
        '${held.port}',
        '--data',
        '${tmp.path}/held',
        '--web',
        canvas(),
      ], GalleyContext(out: out, err: err, environment: {'GALLEY_CACHE': '${tmp.path}/nocache'}));
      expect(code, 1);
      expect(
        '$err',
        'galley: port ${held.port} is taken: Galley 0.5.25 answers there: a `galley host` or '
            'Galley server still running. Stop it, or give another --port (0 picks a free one)\n',
      );
      expect(Directory('${tmp.path}/held').existsSync(), isFalse);
      expect(Directory('${tmp.path}/nocache').existsSync(), isFalse, reason: 'nothing built');
    });

    test('refuses a port that is not one, before starting anything', () async {
      final err = StringBuffer();
      final code = await runGalley([
        'host',
        '--port',
        '70000',
        '--data',
        '${tmp.path}/no',
      ], GalleyContext(out: StringBuffer(), err: err));
      expect(code, 64);
      expect('$err', contains('--port is 0 to 65535'));
      expect(Directory('${tmp.path}/no').existsSync(), isFalse);
    });
  });

  group('dataDirectory', () {
    test('is galley under the platform user data directory', () {
      expect(
        [
          for (final (env, os) in [
            ({'HOME': '/h'}, 'macos'),
            ({'HOME': '/h'}, 'linux'),
            ({'XDG_DATA_HOME': '/x', 'HOME': '/h'}, 'linux'),
            ({'XDG_DATA_HOME': '', 'HOME': '/h'}, 'linux'),
            ({'APPDATA': r'C:\A', 'HOME': '/h'}, 'windows'),
            ({'HOME': '/h'}, 'windows'),
            (<String, String>{}, 'linux'),
          ])
            dataDirectory(env, os: os),
        ],
        [
          '/h/Library/Application Support/galley',
          '/h/.local/share/galley',
          '/x/galley',
          '/h/.local/share/galley',
          r'C:\A/galley',
          null,
          null,
        ],
      );
    });
  });
}

/// [connection], whose sign-in code, once asked for, is read from where the server writes it
/// ([dir]`/<email>`) and handed to [read]: what a person does between the CLI asking for a
/// code and typing it. An email the server mails nothing is handed null, after 5 seconds.
final class _Written implements GalleyConnection {
  _Written(this._connection, this._dir, this._read);

  final GalleyConnection _connection;
  final String _dir;
  final void Function(String? code) _read;

  @override
  late final GalleyAuth auth = _WrittenAuth(_connection.auth, _dir, _read);

  @override
  GalleyStore as(Session session) => _connection.as(session);

  @override
  void close() => _connection.close();
}

final class _WrittenAuth implements GalleyAuth {
  _WrittenAuth(this._auth, this._dir, this._read);

  final GalleyAuth _auth;
  final String _dir;
  final void Function(String? code) _read;

  @override
  Future<void> sendCode(String email) async {
    final file = File('$_dir/$email');
    if (file.existsSync()) file.deleteSync();
    await _auth.sendCode(email);
    final deadline = DateTime.now().add(const Duration(seconds: 5));
    while (!file.existsSync() && DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    _read(file.existsSync() ? file.readAsStringSync() : null);
  }

  @override
  Future<Session> signIn(String email, String code) => _auth.signIn(email, code);

  @override
  Future<Session> refresh(Session session) => _auth.refresh(session);

  @override
  Future<Session?> throughAccess() => _auth.throughAccess();
}

final class _Rendering implements RoundRenderer {
  @override
  Future<int> render(String outDir) async {
    writeRoundAt(outDir);
    return 0;
  }
}
