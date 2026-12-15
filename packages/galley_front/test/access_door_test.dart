import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:galley_front/galley_front.dart';
import 'package:galley_server/testing.dart';
import 'package:galley_server/galley_server.dart' show SignIn;
import 'package:galley_server/mail_sink.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

const _sha = 'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855';

/// Files that records who asked and denies everyone.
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

/// Mails [code] to [to] at [sink], as zonai's mailer would: by SMTP, after it has answered.
Future<void> _mail(MailSink sink, String to, String code) async {
  final socket = await Socket.connect(InternetAddress.loopbackIPv4, sink.port);
  socket.write(
    [
      'EHLO zonai',
      'MAIL FROM:<galley@galley.invalid>',
      'RCPT TO:<$to>',
      'DATA',
      'To: $to',
      'Subject: Your code',
      '',
      '<p>Your code is <strong>$code</strong></p>',
      '.',
      'QUIT',
      '',
    ].join('\r\n'),
  );
  await socket.flush();
  await socket.drain<void>();
  socket.destroy();
}

final served = TestKey.served;
final unserved = TestKey.unserved;

void main() {
  final access = testAccess();
  late Directory volume;
  late MailSink sink;
  late List<({String path, Map<String, Object?> body, String? from})> zonai;
  late Set<String> invited;
  late bool mails;
  late String? strayTo;
  late int codes;
  late Object? Function(String token, String id) signedIn;
  late _Files files;
  late FrontDoor door;

  setUp(() async {
    volume = await Directory.systemTemp.createTemp('galley_access_door_');
    File(p.join(volume.path, 'web', 'index.html'))
      ..createSync(recursive: true)
      ..writeAsStringSync('canvas');
    sink = await MailSink.start(keep: false);
    zonai = [];
    invited = {'rae@example.com'};
    mails = true;
    strayTo = null;
    codes = 0;
    // zonai's user record carries more than the session needs, and not the email the door adds.
    signedIn = (token, id) => {
      'accessToken': token,
      'user': {'id': id, 'collectionName': 'users'},
    };
    files = _Files();
    final issued = <String, String>{};
    final client = MockClient((r) async {
      if (r.url.path == '/cdn-cgi/access/certs') return http.Response(certsOf([served]), 200);
      final body = r.body.isEmpty
          ? const <String, Object?>{}
          : jsonDecode(r.body) as Map<String, Object?>;
      zonai.add((path: r.url.path, body: body, from: r.headers['x-forwarded-for']));
      http.Response json(int status, Object? j) =>
          http.Response(jsonEncode(j), status, headers: {'content-type': 'application/json'});
      switch ((r.url.path, body)) {
        case ('/auth', {'type': 'sendOtp', 'email': final String email}):
          if (!invited.contains(email)) return json(403, {'error': SignIn.declined});
          // A new code each time, as zonai makes one, and the last one is the one taken.
          final code = '${100000 + ++codes}';
          issued[email] = code;
          if (mails) {
            unawaited(
              Future(() async {
                // Another person's code, mailed first: the catcher holds every code zonai mails.
                if (strayTo case final other?) await _mail(sink, other, '999999');
                await _mail(sink, email, code);
              }),
            );
          }
          return json(200, {'data': null});
        case ('/auth/confirm', {'type': 'verifyOtp', 'email': final String e, 'code': final c}):
          if (issued[e] != c) return json(401, {'error': 'wrong code'});
          issued.remove(e);
          return json(200, {'data': signedIn('token-$c', 'u-$e')});
        default:
          return json(200, {'data': null});
      }
    });
    final gate = AccessGate(access, client);
    door = FrontDoor(
      zonai: ZonaiDoor(client, Uri.parse('http://127.0.0.1:8090')),
      files: FrontFiles(BlobStore(p.join(volume.path, 'files')), files),
      status: FrontStatus({'zonai': () async => null, 'access': gate.problem}),
      canvas: Canvas(p.join(volume.path, 'web')),
      access: (
        gate: gate,
        signIn: AccessSignIn(
          client,
          Uri.parse('http://127.0.0.1:8090'),
          sink,
          within: const Duration(seconds: 2),
        ),
      ),
    );
  });
  tearDown(() async {
    await sink.close();
    await volume.delete(recursive: true);
  });

  String token({String? email = 'rae@example.com'}) =>
      served.sign(claimsFor(access, email: email, now: DateTime.now()));

  Future<(int, Object?)> ask(
    String method,
    String path, {
    String? as,
    Map<String, String> headers = const {},
    Object? body,
  }) async {
    final answer = await door.answer(
      FrontRequest(
        method: method,
        path: path,
        headers: {
          'authorization': 'Bearer t1',
          'content-length': '0',
          AccessGate.header: ?as,
          ...headers,
        },
        body: body == null ? null : Stream.value(utf8.encode(jsonEncode(body))),
        client: '203.0.113.7',
      ),
    );
    final text = await utf8.decodeStream(answer.body ?? const Stream.empty());
    Object? decoded;
    try {
      decoded = jsonDecode(text);
    } on FormatException {
      decoded = text;
    }
    return (answer.status, decoded);
  }

  Object? code((int, Object?) answer) => switch (answer.$2) {
    {'error': {'code': final c}} => c,
    _ => null,
  };

  group('a sign-in through Access', () {
    test('signs in as the person Access proved, by zonai\'s own code', () async {
      final (status, body) = await ask('POST', '/access', as: token());
      expect(status, 200);
      expect(body, {
        'data': {
          'accessToken': 'token-100001',
          'user': {'id': 'u-rae@example.com', 'email': 'rae@example.com'},
        },
      });
      expect(
        [for (final z in zonai) (z.path, z.body['email'], z.from)],
        [
          ('/auth', 'rae@example.com', '203.0.113.7'),
          ('/auth/confirm', 'rae@example.com', '203.0.113.7'),
        ],
      );
      expect(zonai.first.body['table'], 'users');
      expect(zonai.last.body['code'], '100001');
    });

    test('that zonai answers without a session is a failure, never a session', () async {
      signedIn = (token, id) => {'accessToken': token};
      final answer = await ask('POST', '/access', as: token());
      expect((answer.$1, code(answer)), (502, 'access_no_session'));
      expect(zonai.map((z) => z.path), ['/auth', '/auth/confirm']);
    });

    test('is the verified email\'s, whatever the forgeable header says', () async {
      final (status, _) = await ask(
        'POST',
        '/access',
        as: token(),
        headers: {'cf-access-authenticated-user-email': 'mallory@example.com'},
      );
      expect(status, 200);
      expect({for (final z in zonai) z.body['email']}, {'rae@example.com'});
    });

    test('of two at once, each takes the code its own request made', () async {
      final both = await Future.wait([
        ask('POST', '/access', as: token()),
        ask('POST', '/access', as: token()),
      ]);
      expect([for (final (s, _) in both) s], [200, 200]);
      expect(
        {
          for (final (_, b) in both)
            switch (b) {
              {'data': {'accessToken': final Object? t}} => t,
              _ => b,
            },
        },
        {'token-100001', 'token-100002'},
      );
      expect([for (final z in zonai) z.path], ['/auth', '/auth/confirm', '/auth', '/auth/confirm']);
    });

    test('takes only the code mailed to the person it is for', () async {
      strayTo = 'sam@example.com';
      final (status, body) = await ask('POST', '/access', as: token());
      expect(status, 200, reason: '$body');
      expect(zonai.last.body['code'], '100001');
    });

    test('of an email nobody invited is refused, saying so, and confirms nothing', () async {
      invited = {};
      final answer = await ask('POST', '/access', as: token());
      expect((answer.$1, code(answer)), (403, 'not_invited'));
      expect([for (final z in zonai) z.path], ['/auth']);
    });

    test('by a service token is refused, and asks zonai nothing', () async {
      final answer = await ask('POST', '/access', as: token(email: null));
      expect((answer.$1, code(answer)), (403, 'access_no_person'));
      expect(zonai, isEmpty);
    });

    test('whose code never arrives is a failure, never a session', () async {
      mails = false;
      final answer = await ask('POST', '/access', as: token());
      expect((answer.$1, code(answer)), (502, 'access_no_code'));
      expect([for (final z in zonai) z.path], ['/auth']);
    });

    test('is POST only', () async {
      expect((await ask('GET', '/access', as: token())).$1, 404);
      expect(zonai, isEmpty);
    });
  });

  test('every token that is not Access\'s is refused before zonai is asked for a code', () async {
    final at = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    Map<String, Object?> claims(Map<String, Object?> change) => {
      ...claimsFor(access, now: DateTime.now()),
      ...change,
    };
    final refused = {
      'none': null,
      'wrong audience': served.sign(claims({'aud': 'aud-2'})),
      'wrong issuer': served.sign(claims({'iss': 'https://other.example'})),
      'expired': served.sign(claims({'exp': at - 3600})),
      'unserved key': unserved.sign(claims(const {})),
      'bad signature': '${token().substring(0, token().lastIndexOf('.'))}.AAAA',
    };
    final seen = {
      for (final MapEntry(:key, :value) in refused.entries)
        key: code(await ask('POST', '/access', as: value)),
    };
    expect(seen, {for (final k in refused.keys) k: 'access_required'});
    expect(zonai, isEmpty, reason: 'no refused token reached zonai');
    expect(sink.messages, isEmpty);
    // The positive control: the same request with Access's token does reach it.
    expect((await ask('POST', '/access', as: token())).$1, 200);
    expect(zonai, isNotEmpty);
  });

  test('every part of the door is behind Access, and reached with its token', () async {
    final routes = {
      ('GET', '/'),
      ('GET', '/galleys/ga1'),
      ('GET', '/status'),
      ('GET', '/version'),
      ('GET', '/db/list'),
      ('POST', '/auth/refresh'),
      ('GET', '/files/$_sha'),
      ('PUT', '/files/$_sha'),
      ('POST', '/access'),
    };
    final without = {for (final (m, path) in routes) (m, path): code(await ask(m, path))};
    expect(without, {for (final r in routes) r: 'access_required'});
    expect(zonai, isEmpty);
    expect(files.asked, isEmpty);

    // With its token, each is answered by its own part: nothing is Access's refusal, and zonai
    // and the files are both reached.
    final withToken = {
      for (final (m, path) in routes) (m, path): code(await ask(m, path, as: token())),
    };
    expect(withToken.values, everyElement(isNot('access_required')));
    expect([for (final z in zonai) z.path], containsAll(['/db/list', '/auth/refresh']));
    expect(files.asked, isNotEmpty);
  });

  test('a code is neither asked for nor given from outside', () async {
    final asked = await ask(
      'POST',
      '/auth',
      as: token(),
      body: {'type': 'sendOtp', 'table': 'users', 'email': 'rae@example.com'},
    );
    final given = await ask(
      'POST',
      '/auth/confirm',
      as: token(),
      body: {'type': 'verifyOtp', 'email': 'rae@example.com', 'code': '100001'},
    );
    expect([code(asked), code(given)], ['access_sign_in', 'access_sign_in']);
    expect([asked.$1, given.$1], [403, 403]);
    expect(zonai, isEmpty);
  });
}
