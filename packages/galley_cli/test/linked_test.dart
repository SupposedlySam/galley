import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' as crypto;
import 'package:galley_cli/galley_cli.dart';
import 'package:galley_cli/src/linked.dart' show SessionStore;
import 'package:galley_core/galley_core.dart';
import 'package:galley_server/galley_server.dart' show Grant, GrantRole, SignIn;
import 'package:galley_server/testing.dart';
import 'package:test/test.dart';

import 'support/round.dart';

// The CLI's commands once `.galley/` is linked (docs/DESIGN.md D15, "The commands follow the
// galley"), on a server held in memory: what each command asks of galley_server, and what it
// says of the answer. What galley_server's RoundPush, GalleyMembers and ServerAccount do is
// tested there; what the server refuses is galley_zonai's rules, tested against zonai serving
// them. Rejected: running these against a real server, which tested the server's rules a
// second time, through the commands, at a minute or more a run.

const url = 'https://galley.example.test';

/// [url] as a command connects to it.
final connectedTo = Uri.parse('$url/');

void main() {
  late Directory tmp;
  late MemoryServer server;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('galley_linked_');
    server = MemoryServer();
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  /// One person at their own machine: their own app, `.galley/` and sign-ins. [connected] is
  /// each server URL the last command connected to.
  ({
    Future<int> Function(List<String>) run,
    StringBuffer out,
    StringBuffer err,
    String app,
    List<Uri> connected,
  })
  machine(String name, {RoundRenderer? renderer, DateTime Function()? now, bool typed = true}) {
    final app = Directory('${tmp.path}/$name')..createSync();
    final out = StringBuffer(), err = StringBuffer();
    final connected = <Uri>[];
    String? email;
    return (
      run: (args) async {
        out.clear();
        err.clear();
        connected.clear();
        if (args.first == 'login' && args.contains('--email')) {
          email = args[args.indexOf('--email') + 1].toLowerCase();
        }
        final closed = server.closes;
        final code = await runGalley(
          ['--app', app.path, ...args],
          GalleyContext(
            out: out,
            err: err,
            connect: (url) {
              connected.add(url);
              return server;
            },
            now: now,
            environment: {'GALLEY_CACHE': '${app.path}/cache', 'GALLEY_BY': 'Ambient'},
            renderer: ({required app, required test, required flutter, required testArgs}) =>
                renderer ?? (throw StateError('$name renders nothing')),
            // The code the server mailed, as the person types it.
            readLine: () => server.mailed[email],
            typed: () => typed,
          ),
        );
        // Every connection a command made is closed when it is done, however it ended.
        expect(server.closes - closed, connected.length, reason: '${args.first} closes');
        return code;
      },
      out: out,
      err: err,
      app: app.path,
      connected: connected,
    );
  }

  /// [markId]'s row, as damage on the server would leave it: written by [author], whether or
  /// not they are a member. No rule lets a member do this.
  void authorOf(String markId, String author) =>
      server.marks.singleWhere((m) => m['id'] == markId)['author'] = author;

  test('login asks for the code the server mailed, and keeps the session in the user\'s cache '
      'alone', () async {
    server.user('cli-owner@example.com');
    final owner = machine('owner');
    expect(await owner.run(['login', url, '--email', 'CLI-Owner@example.com']), 0);
    expect(owner.connected, [connectedTo]);
    expect('${owner.out}', 'Signed in to $connectedTo as cli-owner@example.com.\n');
    expect('${owner.err}', contains('Type the code'));
    expect(server.mailed, isEmpty, reason: 'the code mailed was the one used');
    // The token is the user's, in their cache, readable by them alone; never in `.galley/`.
    final sessions = Directory('${owner.app}/cache/sessions').listSync();
    expect(sessions, hasLength(1));
    expect(File(sessions.single.path).readAsStringSync(), contains('token-'));
    if (!Platform.isWindows) {
      expect(sessions.single.statSync().modeString(), 'rw-------');
      expect(Directory('${owner.app}/cache/sessions').statSync().modeString(), 'rwx------');
    }
    expect(Directory('${owner.app}/.galley').existsSync(), isFalse);
  });

  test('login without a code is refused, and keeps no session', () async {
    // An email the server has no user for is mailed nothing, and told the same as one it has.
    final stranger = machine('stranger');
    expect(await stranger.run(['login', url, '--email', 'nobody@example.com']), 1);
    expect('${stranger.err}', contains('If nobody@example.com is invited'));
    expect('${stranger.err}', contains('no code was given'));
    expect(Directory('${stranger.app}/cache/sessions').existsSync(), isFalse);
  });

  group('login with no --email, through Cloudflare Access (DESIGN D51)', () {
    test('signs in as the person Access proved, mails nothing, and keeps the session', () async {
      server.user('rae@example.com');
      server.access = 'rae@example.com';
      final rae = machine('rae');
      expect(await rae.run(['login', url]), 0);
      expect(
        '${rae.out}',
        'Signed in to $connectedTo as rae@example.com, through Cloudflare Access.\n',
      );
      expect(server.mailed, isEmpty);
      expect(Directory('${rae.app}/cache/sessions').listSync(), hasLength(1));
      // The session kept is one the server takes: a command made with it gets an answer.
      expect(await rae.run(['link', url, '--create', 'Notes', '--alias', 'Rae']), 0);
    });

    test('of a server not behind Access says --email is needed, and keeps nothing', () async {
      final m = machine('off');
      expect(await m.run(['login', url]), 64);
      expect('${m.err}', contains('--email is required: $connectedTo does not sign in through'));
      expect(Directory('${m.app}/cache/sessions').existsSync(), isFalse);
    });

    test('of a person nobody invited says so, and keeps nothing', () async {
      server.access = 'nobody@example.com';
      final m = machine('nobody');
      expect(await m.run(['login', url]), 1);
      expect('${m.err}', contains('nobody@example.com is not invited'));
      expect(Directory('${m.app}/cache/sessions').existsSync(), isFalse);
    });

    test('with --send or --code is refused: those are for a mailed code', () async {
      server.access = 'rae@example.com';
      server.user('rae@example.com');
      final m = machine('both');
      for (final extra in [
        ['--send'],
        ['--code', '1'],
      ]) {
        expect(await m.run(['login', url, ...extra]), 64, reason: '$extra');
        expect('${m.err}', contains('need --email'));
      }
      expect(Directory('${m.app}/cache/sessions').existsSync(), isFalse);
    });
  });

  group('login in two steps', () {
    test('--send mails the code and stops; --code signs in with it, asking for no other', () async {
      server.user('two@example.com');
      final owner = machine('two');
      expect(await owner.run(['login', url, '--email', 'Two@example.com', '--send']), 0);
      expect('${owner.err}', contains('a code was sent'));
      expect('${owner.err}', isNot(contains('Type the code')));
      expect(
        '${owner.out}',
        'Finish signing in with `galley login $connectedTo --email Two@example.com --code '
            '<code>`.\n',
      );
      expect(Directory('${owner.app}/cache/sessions').existsSync(), isFalse);
      final code = server.mailed['two@example.com'];
      expect(code, isNotNull);

      // Had --code asked for a code, the server would have replaced this one, and refused it.
      expect(
        await owner.run(['login', url, '--email', 'two@example.com', '--code', ' $code ']),
        0,
        reason: '${owner.err}',
      );
      expect('${owner.out}', 'Signed in to $connectedTo as two@example.com.\n');
      expect('${owner.err}', isEmpty);
      expect(server.mailed, isEmpty, reason: 'the code mailed was the one used');
      expect(Directory('${owner.app}/cache/sessions').listSync(), hasLength(1));
    });

    test('where nobody can type, a login mails the code and says how to finish, never '
        'waiting at a prompt', () async {
      server.user('pane@example.com');
      final pane = machine('pane', typed: false);
      expect(await pane.run(['login', url, '--email', 'pane@example.com']), 0);
      expect('${pane.out}', contains('--code <code>'));
      expect('${pane.err}', isNot(contains('Type the code')));
      expect(server.mailed['pane@example.com'], isNotNull, reason: 'not read from input');
      expect(Directory('${pane.app}/cache/sessions').existsSync(), isFalse);
    });

    test('a wrong --code is refused and keeps no session; --send with --code is refused', () async {
      server.user('wrong@example.com');
      final m = machine('wrong');
      expect(await m.run(['login', url, '--email', 'wrong@example.com', '--send']), 0);
      expect(await m.run(['login', url, '--email', 'wrong@example.com', '--code', '1']), 1);
      expect('${m.err}', contains('the code is not right'));
      expect(Directory('${m.app}/cache/sessions').existsSync(), isFalse);
      expect(
        await m.run(['login', url, '--email', 'wrong@example.com', '--send', '--code', '1']),
        64,
      );
      expect('${m.err}', contains('not both'));
    });
  });

  test('an owner links, pushes and answers; a reviewer joins, marks and verifies; each as '
      'their alias', () async {
    server.user('cli-owner@example.com');
    final owner = machine('owner', renderer: _Rendering());
    expect(await owner.run(['login', url, '--email', 'CLI-Owner@example.com']), 0);

    expect(await owner.run(['push']), 1);
    expect('${owner.err}', contains('not linked to a server'));
    expect(owner.connected, isEmpty, reason: 'nothing to connect to');
    expect(await owner.run(['link', url, '--create', 'CLI', '--alias', 'Ann']), 0);
    final link = jsonDecode(File('${owner.app}/.galley/server.json').readAsStringSync());
    expect((link as Map).keys, ['url', 'galley']);
    expect(File('${owner.app}/.galley/server.json').readAsStringSync(), isNot(contains('token')));
    final id = link['galley'] as String;
    expect(server.galleys, {id: 'CLI'});
    // The canvas is at the server's root, and the link names the galley (galley host).
    final canvas = Uri.parse(url).replace(path: '/', queryParameters: {'galley': id});
    expect('${owner.out}', contains('Its canvas: $canvas\n'));

    expect(await owner.run(['pack']), 1);
    expect('${owner.err}', contains('`galley push`'));
    expect(await owner.run(['serve']), 1);
    expect('${owner.err}', allOf(contains('linked to'), contains('on the server: $canvas.')));

    expect(await owner.run(['push']), 0, reason: '${owner.err}');
    expect(owner.connected, [connectedTo], reason: 'one connection for the whole push');
    expect('${owner.out}', contains('Round 1: 2 of 2 planned frames'));
    expect(Directory('${owner.app}/.galley/push').existsSync(), isFalse);
    expect(server.rounds.map((r) => (r.number, r.finished)), [(1, true)]);

    expect(await owner.run(['invite', 'cli-rae@example.com']), 0, reason: '${owner.err}');
    expect('${owner.out}', contains('They open $canvas and sign in with that email'));
    expect(server.invites.map((i) => (i.galley, i.email)), [(id, 'cli-rae@example.com')]);
    final rae = machine('rae');
    expect(await rae.run(['login', url, '--email', 'cli-rae@example.com']), 0);
    // The link holds no token, so it may come from a teammate's checkout before Rae joins:
    // the commands say how to join, not "not a member".
    File('${rae.app}/.galley/server.json')
      ..createSync(recursive: true)
      ..writeAsStringSync(File('${owner.app}/.galley/server.json').readAsStringSync());
    expect(await rae.run(['pull']), 1);
    expect(
      '${rae.err}',
      allOf(contains('is invited to galley $id'), contains('--galley $id --alias <your name>')),
    );
    File('${rae.app}/.galley/server.json').deleteSync();
    expect(await rae.run(['link', url, '--galley', id]), 64);
    expect('${rae.err}', contains('--alias'));
    expect(await rae.run(['link', url, '--galley', id, '--alias', 'Rae']), 0, reason: '${rae.err}');
    expect(await rae.run(['invite', 'x@example.com']), 1);
    expect('${rae.err}', contains('only the galley\'s owner invites'));
    expect(await owner.run(['members']), 0);
    expect('${owner.out}', 'Ann  owner\nRae  reviewer\n');
    // Status names the reviewer who has said nothing on the newest round, and not the owner,
    // who gives no verdict (DESIGN D36).
    expect(await owner.run(['status']), 0, reason: '${owner.err}');
    expect('${owner.out}', contains('Newest: Round 1'));
    expect('${owner.out}', contains('\n  Rae has given no verdict on it\n'));
    expect('${owner.out}', isNot(contains('Ann has')));
    expect(await owner.run(['status', '--json']), 0, reason: '${owner.err}');
    expect((jsonDecode('${owner.out}') as Map)['every_reviewer'], {
      'value': [
        {'by': 'Rae', 'on_newest': null},
      ],
    });
    // A linked galley's reviewers are its members: listed, and changed by invite and revoke
    // (DESIGN D50).
    expect(await owner.run(['reviewers']), 0, reason: '${owner.err}');
    expect('${owner.out}', 'Reviewers: Rae.\n');
    expect(await owner.run(['reviewers', '--add', 'Bo']), 1);
    expect('${owner.err}', contains('are its members: `galley invite` one'));
    expect(File('${owner.app}/.galley/reviewers.json').existsSync(), isFalse);

    final mark = ['mark', '--frame', '$drawn', '--at', '20,20', '--note', 'Cramped'];
    expect(await rae.run([...mark, '--by', 'Someone']), 64);
    expect('${rae.err}', contains('--by is not given'));
    expect(await rae.run(mark), 0, reason: '${rae.err}');
    final markId = '${rae.out}'.split(':').first;
    expect('${rae.out}', contains('in round 1'));

    expect(await owner.run(['pull', '--json']), 0);
    final pulled = jsonDecode('${owner.out}') as Map;
    expect(pulled['latest_round'], 1);
    expect(
      [
        for (final i in (pulled['items'] as List).cast<Map<String, Object?>>())
          (i['id'], (i['mark'] as Map)['by']),
      ],
      [(markId, 'Rae')],
    );

    expect(await owner.run(['answer', markId, 'wont-fix', '--note', 'By design']), 0);
    expect('${owner.out}', '$markId: answered\n');
    expect(await owner.run(['push']), 0, reason: '${owner.err}');
    expect('${owner.out}', contains('$markId  exact'));
    expect(await rae.run(['verify', markId]), 0, reason: '${rae.err}');
    expect('${rae.out}', '$markId: verified\n');

    expect(await rae.run(['pull', '--json', '--all']), 0);
    final item = ((jsonDecode('${rae.out}') as Map)['items'] as List).single as Map;
    expect((item['round'], item['raised_in']), (2, 1));
    expect(
      [
        for (final e in ((item['mark'] as Map)['history'] as List).cast<Map<String, Object?>>())
          (e['event'], e['by']),
      ],
      [('answered', 'Ann'), ('verified', 'Rae')],
    );

    // The ambient GALLEY_BY signs nothing on the server; the alias does.
    expect('${rae.out}', isNot(contains('Ambient')));

    expect(await owner.run(['revoke', 'Rae']), 0);
    expect(await rae.run(['pull']), 1);
    // Told by the command, before it reads the galley, naming the galley and the server.
    expect(
      '${rae.err}',
      allOf(contains('access to galley $id on $url'), contains('was revoked by its owner')),
    );
    expect(await rae.run(['mark', '--frame', '$drawn', '--at', '20,20', '--note', 'x']), 1);
    expect(
      '${rae.err}',
      allOf(contains('access to galley $id on $url'), contains('was revoked by its owner')),
    );
    expect(server.marks, hasLength(1), reason: 'the refused mark was not written');
    expect(await owner.run(['revoke', 'Rae', '--restore']), 0);
    expect(await rae.run(['pull']), 0, reason: '${rae.err}');

    expect(await rae.run(['unlink']), 0);
    expect(File('${rae.app}/.galley/server.json').existsSync(), isFalse);
    expect(await rae.run(['pull', '--all']), 0);
    expect('${rae.out}', 'No marks.\n');
  });

  test('a second status reads the round\'s files from the user\'s cache, not the server, and '
      'the cache is theirs alone', () async {
    server.user('cli-owner@example.com');
    final owner = machine('owner', renderer: _Rendering());
    expect(await owner.run(['login', url, '--email', 'cli-owner@example.com']), 0);
    expect(await owner.run(['link', url, '--create', 'CLI', '--alias', 'Ann']), 0);
    expect(await owner.run(['push']), 0, reason: '${owner.err}');
    server.reads.clear();

    expect(await owner.run(['status']), 0, reason: '${owner.err}');
    final said = '${owner.out}';
    expect(said, contains('Newest: Round 1'));
    final fetched = {...server.reads.keys};
    expect(fetched, isNotEmpty, reason: 'the first status fetches its files');
    final files = Directory('${owner.app}/cache/files');
    final kept = {
      for (final f in files.listSync(recursive: true))
        if (f is File) f.path.split('/').last,
    };
    expect(kept, fetched, reason: 'each file fetched is kept, under its SHA-256, and no other');
    if (!Platform.isWindows) expect(files.statSync().modeString(), 'rwx------');

    server.reads.clear();
    expect(await owner.run(['status']), 0, reason: '${owner.err}');
    expect('${owner.out}', said);
    expect(server.reads, isEmpty, reason: 'every file came from the cache');
  });

  test('an image is fetched into the user\'s cache and named by its path there, for pull, '
      'tree and image; frames says why it names none', () async {
    server.user('cli-owner@example.com');
    final owner = machine('owner', renderer: _Rendering());
    expect(await owner.run(['login', url, '--email', 'cli-owner@example.com']), 0);
    expect(await owner.run(['link', url, '--create', 'CLI', '--alias', 'Ann']), 0);
    expect(await owner.run(['push']), 0, reason: '${owner.err}');
    expect(await owner.run(['mark', '--frame', '$drawn', '--node', '0.0', '--note', 'x']), 0);

    // Listing names no image: on a server that would be a fetch for every frame.
    expect(await owner.run(['frames', '--json']), 0, reason: '${owner.err}');
    final frames = jsonDecode('${owner.out}') as Map;
    expect(frames['images'], contains('galley image --round 1 --frame <key>'));
    expect(
      [
        for (final f in (frames['frames'] as List).cast<Map<String, Object?>>())
          f.containsKey('image'),
      ],
      [false, false],
    );
    expect(Directory('${owner.app}/cache/images').existsSync(), isFalse, reason: 'none fetched');

    // The bytes the round sent, named by the hash the server keeps them under.
    final sha = '${crypto.sha256.convert(png)}';
    final kept = '${owner.app}/cache/images/$sha.png';
    expect(await owner.run(['image', '--frame', '$drawn']), 0, reason: '${owner.err}');
    expect('${owner.out}', '$kept\n');
    expect(File(kept).readAsBytesSync(), png);
    if (!Platform.isWindows) {
      expect(Directory('${owner.app}/cache/images').statSync().modeString(), 'rwx------');
    }

    expect(await owner.run(['tree', '--frame', '$drawn', '--json']), 0, reason: '${owner.err}');
    expect((jsonDecode('${owner.out}') as Map)['image'], kept);
    expect(await owner.run(['pull', '--json']), 0, reason: '${owner.err}');
    final item = ((jsonDecode('${owner.out}') as Map)['items'] as List).single as Map;
    expect(item['image'], kept);
    // Every image named is a file in the cache, and nothing else is there.
    expect([for (final f in Directory('${owner.app}/cache/images').listSync()) f.path], [kept]);
  });

  test('pull lists a mark that does not read, with why, and push refuses until it is '
      'mended', () async {
    final ownerId = server.user('mender@example.com').userId;
    final rendering = _Rendering();
    final owner = machine('mender', renderer: rendering);
    expect(await owner.run(['login', url, '--email', 'mender@example.com']), 0);
    expect(await owner.run(['link', url, '--create', 'Mended', '--alias', 'M']), 0);
    expect(await owner.run(['push']), 0, reason: '${owner.err}');
    final ids = <String>[];
    for (final note in ['Cramped', 'Grey']) {
      expect(await owner.run(['mark', '--frame', '$drawn', '--at', '20,20', '--note', note]), 0);
      ids.add('${owner.out}'.split(':').first);
    }
    final [kept, damaged] = ids;
    final outsider = server.user('mender-outsider@example.com').userId;
    authorOf(damaged, outsider);
    final why = '$outsider, who wrote to mark $damaged, is not a member';

    expect(await owner.run(['pull']), 0, reason: '${owner.err}');
    final lines = '${owner.out}'.split('\n');
    expect(
      [
        for (final l in lines)
          if (l.startsWith(kept) || l.startsWith(damaged)) l.split('  ').take(2).join('  '),
      ],
      ['$kept  open', '$damaged  does not read: $why'],
      reason: 'the mark that reads, then the one that does not, with why',
    );

    expect(await owner.run(['pull', '--json']), 0);
    final json = jsonDecode('${owner.out}') as Map;
    expect(json.keys, ['latest_round', 'items', 'damaged']);
    expect([for (final i in json['items'] as List) (i as Map)['id']], [kept]);
    expect(json['damaged'], [
      {'id': damaged, 'why': why},
    ]);

    expect(await owner.run(['push']), 1);
    expect('${owner.err}', contains('mark $damaged does not read ($why)'));
    expect('${owner.err}', contains('until it is mended'));
    expect(rendering.renders, 1, reason: 'refused before rendering, not after');
    expect(Directory('${owner.app}/.galley/push').existsSync(), isFalse);
    expect(server.rounds, hasLength(1), reason: 'no round was begun for it');

    authorOf(damaged, ownerId);
    expect(await owner.run(['push']), 0, reason: '${owner.err}');
    expect('${owner.out}', allOf(contains('$kept  exact'), contains('$damaged  exact')));
  });

  test('a push whose test failed with no error frame says a test failed that the round does '
      'not record', () async {
    server.user('failer@example.com');
    final rendering = _Rendering()..exit = 1;
    final owner = machine('failer', renderer: rendering);
    expect(await owner.run(['login', url, '--email', 'failer@example.com']), 0);
    expect(await owner.run(['link', url, '--create', 'Failed', '--alias', 'F']), 0);
    expect(await owner.run(['push']), 0, reason: '${owner.err}');
    final out = '${owner.out}';
    expect(out, contains('2 of 2 planned frames, 0 errors.'));
    expect(out, contains('The galley test exited 1, and no frame is an error'));
    expect(out, contains('The round is pushed as it was recorded.'));
    expect(out, isNot(contains('each error frame failed its test')));
  });

  // Asked by the first adopting app, after a push printed only the test runner's "No tests
  // ran" (its process was killed while the test loaded, so nothing was decided). Pack had this
  // case tested and push did not: a render with no round is refused with exit 1, and nothing
  // is begun on the server.
  test('a push whose test ran nothing is refused, begins no round, and the next push renders '
      'again', () async {
    server.user('empty@example.com');
    final rendering = _Rendering()
      ..exit = 79
      ..writes = false;
    final owner = machine('empty', renderer: rendering);
    expect(await owner.run(['login', url, '--email', 'empty@example.com']), 0);
    expect(await owner.run(['link', url, '--create', 'Empty', '--alias', 'E']), 0);
    expect(await owner.run(['push']), 1);
    expect(
      '${owner.err}',
      contains('the render did not finish: the galley test exited 79 and wrote no index.json'),
    );
    // The reason pack gives too (issue #4): 79 is what flutter test exits when no test ran.
    expect('${owner.err}', contains('No test ran: arguments after -- (such as --name) matched'));
    expect('${owner.out}', isNot(contains('Pushing')));
    expect(server.rounds, isEmpty, reason: 'no round was begun for it');

    rendering
      ..exit = 0
      ..writes = true;
    expect(await owner.run(['push']), 0, reason: '${owner.err}');
    expect(rendering.renders, 2);
    expect(server.rounds.map((r) => (r.number, r.finished)), [(1, true)]);
  });

  test('a push that stopped keeps its render, and --resume sends it without rendering '
      'again', () async {
    server.user('resumer@example.com');
    final rendering = _Rendering();
    final owner = machine('resumer', renderer: rendering);
    expect(await owner.run(['login', url, '--email', 'resumer@example.com']), 0);
    expect(await owner.run(['link', url, '--create', 'Resumed', '--alias', 'R']), 0);

    var puts = 0;
    server.before = (member, _) async {
      if (member == 'putBytes' && ++puts == 2) {
        throw const Refused.environment('the connection dropped');
      }
    };
    expect(await owner.run(['push', '--feature', 'checkout-v2', '--pr', '#12']), 1);
    expect('${owner.err}', contains('dropped'));
    expect('${owner.err}', contains('kept in ${owner.app}/.galley/push'));
    expect('${owner.err}', contains('--resume'));
    server.before = null;
    expect(rendering.renders, 1);
    expect(server.rounds.map((r) => (r.number, r.finished)), [(1, false)]);

    expect(await owner.run(['push']), 1);
    expect('${owner.err}', contains('a push stopped'));
    expect(rendering.renders, 1, reason: 'refused before rendering again');
    expect(await owner.run(['push', '--resume', '--feature', 'search']), 64);
    expect('${owner.err}', contains('a resumed push sends the feature its render was named for'));
    expect(await owner.run(['push', '--resume']), 0, reason: '${owner.err}');
    expect(rendering.renders, 1);
    expect('${owner.out}', contains('Round 1, which an earlier push began,'));
    expect('${owner.out}', contains('Feature: checkout-v2 (PR #12).'), reason: 'as kept');
    expect(server.rounds.map((r) => (r.number, r.finished)), [(1, true)]);
    expect(
      server.writes.values.fold(0, (a, b) => a + b),
      server.rounds.single.manifest.length,
      reason: 'each file was sent once, by the push or by its resume',
    );
    expect(Directory('${owner.app}/.galley/push').existsSync(), isFalse);
    expect(await owner.run(['push', '--resume']), 1);
    expect('${owner.err}', contains('no render kept'));

    // The server reads the feature from the round as pushed.
    expect(await owner.run(['mark', '--frame', '$drawn', '--at', '20,20', '--note', 'x']), 0);
    expect(await owner.run(['pull', '--json', '--feature', 'checkout-v2']), 0);
    final of = jsonDecode('${owner.out}') as Map;
    expect((of['items'] as List).length, 1, reason: '${owner.out}');
    expect((of['of_other_features']), 0);
    // A feature no round on the server was pushed for is refused, naming what they were.
    expect(await owner.run(['pull', '--json', '--feature', 'search']), 1);
    expect(
      '${owner.err}',
      endsWith(
        'no round was pushed for feature "search"; the rounds were pushed for '
        'checkout-v2\n',
      ),
    );
  });

  test('a command on a server that no longer takes the session says to sign in again, and '
      'still closes its connection', () async {
    server.user('lapsed@example.com');
    final owner = machine('lapsed', renderer: _Rendering());
    expect(await owner.run(['login', url, '--email', 'lapsed@example.com']), 0);
    expect(await owner.run(['link', url, '--create', 'Lapsed', '--alias', 'L']), 0);
    server.signedOut.add('memberships');
    expect(await owner.run(['pull']), 1);
    expect(
      '${owner.err}',
      'galley: memberships: ${SignIn.ranOut}: '
          '`galley login $connectedTo --email lapsed@example.com`\n',
    );
    expect(owner.connected, [connectedTo]);
  });

  group('a session', () {
    final t0 = DateTime.utc(2026, 12, 3, 9);
    late DateTime clock;
    late ({
      Future<int> Function(List<String>) run,
      StringBuffer out,
      StringBuffer err,
      String app,
      List<Uri> connected,
    })
    owner;
    late SessionStore sessions;

    setUp(() async {
      clock = t0;
      server.user('kept@example.com');
      owner = machine('kept', renderer: _Rendering(), now: () => clock);
      sessions = SessionStore('${owner.app}/cache/sessions');
      expect(await owner.run(['login', url, '--email', 'kept@example.com']), 0);
      expect(await owner.run(['link', url, '--create', 'Kept', '--alias', 'K']), 0);
      expect(server.renewals, 0);
    });

    test('is renewed by the command that uses it an hour or more after it was kept, and by '
        'none before', () async {
      final file = File(sessions.fileFor(connectedTo));
      // The population, in order: each time a command runs, and whether it renews.
      final runs = <(String, Duration, bool)>[
        ('a second short of an hour', const Duration(minutes: 59, seconds: 59), false),
        ('an hour', const Duration(hours: 1), true),
        ('a minute after the renewal', const Duration(hours: 1, minutes: 1), false),
        ('the clock set back', const Duration(minutes: 30), true),
        ('a minute after that', const Duration(minutes: 31), false),
      ];
      for (final (why, after, renews) in runs) {
        clock = t0.add(after);
        final before = sessions.kept(connectedTo)!;
        final renewals = server.renewals;
        expect(await owner.run(['pull']), 0, reason: '$why: ${owner.err}');
        final now = sessions.kept(connectedTo)!;
        expect(server.renewals - renewals, renews ? 1 : 0, reason: why);
        expect(now.session.token != before.session.token, renews, reason: why);
        expect(now.at, renews ? clock : before.at, reason: why);
        if (renews) {
          expect(server.ranOut, contains(before.session.token), reason: '$why: replaced');
        }
      }
      // A session kept before the time was: renewed when next used, and kept with it then.
      final json = jsonDecode(file.readAsStringSync()) as Map;
      expect(json.remove('kept'), isNotNull);
      file.writeAsStringSync(jsonEncode(json));
      expect(sessions.kept(connectedTo)!.at, isNull);
      final renewals = server.renewals;
      expect(await owner.run(['pull']), 0, reason: '${owner.err}');
      expect(server.renewals - renewals, 1);
      expect(sessions.kept(connectedTo)!.at, clock);
    });

    test('that ran out says to sign in again, naming the email, and renews nothing', () async {
      server.ranOut.add(sessions.read(connectedTo)!.token);
      clock = t0.add(const Duration(days: 2));
      final file = File(sessions.fileFor(connectedTo)).readAsStringSync();
      expect(await owner.run(['pull']), 1);
      expect(
        '${owner.err}',
        'galley: your sign-in to $connectedTo has run out: '
            '`galley login $connectedTo --email kept@example.com`\n',
      );
      expect(File(sessions.fileFor(connectedTo)).readAsStringSync(), file);
      // Signing in again is all it takes.
      expect(await owner.run(['login', url, '--email', 'kept@example.com']), 0);
      expect(await owner.run(['pull']), 0, reason: '${owner.err}');
    });

    test(
      'whose renewal fails otherwise is used as it is, and renewed by the next command',
      () async {
        clock = t0.add(const Duration(hours: 2));
        final kept = sessions.kept(connectedTo)!;
        server.before = (member, _) async {
          if (member == 'refresh') {
            throw const Refused.environment('refresh: the server could not be reached');
          }
        };
        expect(await owner.run(['pull']), 0, reason: '${owner.err}');
        expect('${owner.err}', isEmpty);
        expect(server.renewals, 0);
        expect(sessions.kept(connectedTo)!.session.token, kept.session.token);
        expect(sessions.kept(connectedTo)!.at, kept.at);
        server.before = null;
        expect(await owner.run(['pull']), 0, reason: '${owner.err}');
        expect(server.renewals, 1);
      },
    );

    test('renewed by another command while this one ran says to run this one again', () async {
      clock = t0.add(const Duration(minutes: 10));
      // Another command renews the session after this one has read it, as this one asks the
      // server for its memberships.
      var renewed = false;
      server.before = (member, asking) async {
        if (member != 'memberships' || renewed) return;
        renewed = true;
        sessions.write(connectedTo, await server.auth.refresh(asking), at: clock);
      };
      expect(await owner.run(['pull']), 1);
      expect(
        '${owner.err}',
        'galley: memberships: ${SignIn.ranOut}. Another galley command renewed your sign-in '
            'to $connectedTo while this one ran: run this one again\n',
      );
      expect(await owner.run(['pull']), 0, reason: '${owner.err}');
      expect(server.renewals, 1, reason: 'the other command\'s, and no more');
    });

    test('renewed by another command at the same time is taken up from it', () async {
      clock = t0.add(const Duration(hours: 2));
      // Both find it due. The other renews first, so this one's renewal finds it gone.
      var theirs = false;
      server.before = (member, asking) async {
        if (member != 'refresh' || theirs) return;
        theirs = true;
        sessions.write(connectedTo, await server.auth.refresh(asking), at: clock);
      };
      expect(await owner.run(['pull']), 0, reason: '${owner.err}');
      expect(server.renewals, 1, reason: 'the other command\'s alone');
      expect(server.ranOut, isNot(contains(sessions.read(connectedTo)!.token)));
    });
  });
  group('the server\'s grants (DESIGN D38)', () {
    const other = 'https://other.example.test';

    test('are given, listed and revoked by an admin, on --server or the linked galley\'s '
        'server', () async {
      server
        ..owners.add('cli-root@example.com')
        ..user('cli-root@example.com');
      final root = machine('root');
      expect(await root.run(['login', url, '--email', 'cli-root@example.com']), 0);

      // Neither --server nor a link: told how, before connecting to anything.
      expect(await root.run(['grants']), 64);
      expect('${root.err}', contains('give --server <url>: this galley is not linked'));
      expect(root.connected, isEmpty);

      expect(
        await root.run(['grant', 'Dev@Example.com', '--server', url]),
        0,
        reason: '${root.err}',
      );
      expect('${root.out}', 'Granted dev@example.com maker on $connectedTo.\n');
      expect(root.connected, [connectedTo]);
      expect(await root.run(['grant', 'lee@example.com', '--admin', '--server', url]), 0);
      expect('${root.out}', 'Granted lee@example.com admin on $connectedTo.\n');

      // Refused before the server is asked, in the words the server would use.
      expect(await root.run(['grant', '@gmail.com', '--server', url]), 1);
      expect('${root.err}', contains('anyone can have an address at gmail.com'));
      expect(root.connected, isEmpty);
      expect(await root.run(['grant', '@corp.example', '--admin', '--server', url]), 1);
      expect('${root.err}', contains('an admin is one person'));
      expect(await root.run(['grant', 'dev', '--server', url]), 1);
      expect('${root.err}', contains('is not an email'));
      expect(server.grants.map((g) => (g.who, g.role.name, g.by, g.revoked)), [
        ('dev@example.com', 'maker', 'cli-root@example.com', false),
        ('lee@example.com', 'admin', 'cli-root@example.com', false),
      ]);

      // Linked, the commands act on the galley's server with no --server.
      expect(await root.run(['link', url, '--create', 'Root', '--alias', 'Root']), 0);
      expect(await root.run(['ungrant', 'dev@example.com']), 0, reason: '${root.err}');
      expect('${root.out}', 'Revoked dev@example.com\'s grant on $connectedTo.\n');
      expect(await root.run(['ungrant', 'dev@example.com']), 1);
      expect('${root.err}', contains('dev@example.com holds no grant to revoke'));
      expect(await root.run(['grants']), 0, reason: '${root.err}');
      expect(
        '${root.out}',
        'dev@example.com  maker  by cli-root@example.com  2026-11-27T14:34:47.123Z  revoked\n'
            'lee@example.com  admin  by cli-root@example.com  2026-11-27T14:34:47.123Z\n',
      );
      // --server is the server named, over the link's.
      expect(await root.run(['grants', '--server', other]), 1);
      expect(root.connected, isEmpty, reason: 'not signed in there, so nothing connected');
      expect('${root.err}', contains('you are not signed in to $other/'));
    });

    test('are neither read nor given by a maker', () async {
      server
        ..grants.add(
          Grant(
            id: 'gr1',
            who: 'cli-dev@example.com',
            role: GrantRole.maker,
            by: 'cli-root@example.com',
            revoked: false,
            created: DateTime.utc(2026, 12),
          ),
        )
        ..user('cli-dev@example.com');
      final dev = machine('dev');
      expect(await dev.run(['login', url, '--email', 'cli-dev@example.com']), 0);
      expect(await dev.run(['grants', '--server', url]), 1);
      expect('${dev.err}', contains('cli-dev@example.com is not an admin of this server'));
      expect(await dev.run(['grant', 'kim@example.com', '--server', url]), 1);
      expect(server.grants.map((g) => g.who), ['cli-dev@example.com']);
    });
  });
}

/// Renders support/round.dart's round, and counts how often.
final class _Rendering implements RoundRenderer {
  var renders = 0;

  /// What the galley test exits with.
  var exit = 0;

  /// Whether it writes a round; false for a test that ran nothing.
  var writes = true;

  @override
  Future<int> render(String outDir) async {
    renders++;
    if (writes) {
      writeRoundAt(outDir);
    } else {
      Directory(outDir).createSync(recursive: true);
    }
    return exit;
  }
}
