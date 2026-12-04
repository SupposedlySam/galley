import 'dart:convert';

import 'package:galley_core/galley_core.dart' show Refused, RefusalKind;
import 'package:galley_front/galley_front.dart';
import 'package:galley_server/galley_server.dart' show ZonaiRefusals;
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

const _sha = 'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855';

/// The access rule against a zonai that answers as a test sets it. That zonai scopes the rows
/// it shows by its rules is galley_zonai's, tested there against the real server; this is the
/// door's reading of what it is shown.
void main() {
  late List<http.Request> sent;
  late Map<String, List<Map<String, Object?>>> rows;
  late http.Response Function(http.Request)? answer;
  late ZonaiFileAccess access;

  setUp(() {
    sent = [];
    rows = {'files': [], 'finishes': []};
    answer = null;
    access = ZonaiFileAccess(
      Uri.parse('http://127.0.0.1:8090'),
      MockClient((request) async {
        sent.add(request);
        if (answer case final answer?) return answer(request);
        final table = _bodyOf(request)['table'] as String;
        final page = rows[table]!;
        return http.Response(
          jsonEncode({
            'data': {'items': page, 'total': page.length},
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
  });

  Map<String, Object?> file(String round) => {
    'id': 'f-$round',
    'created': 1,
    'round': round,
    'sha256': _sha,
  };

  // zonai keeps a finish's placements as JSON text.
  Map<String, Object?> finish(String round) => {
    'id': 'x-$round',
    'created': 1,
    'round': round,
    'placements': '[]',
  };

  List<String> tablesAsked() => [for (final r in sent) _bodyOf(r)['table'] as String];

  group('reading', () {
    test('any row of the bytes shown to the caller lets them read', () async {
      rows['files'] = [file('r1')];
      expect(await access.mayRead('t1', _sha, client: '203.0.113.7'), Access.granted);
      expect(tablesAsked(), ['files']);
    });

    test('none shown is denied', () async {
      expect(await access.mayRead('t1', _sha, client: '203.0.113.7'), Access.denied);
    });

    test('the rows asked for are those naming the bytes', () async {
      await access.mayRead('t1', _sha, client: '203.0.113.7');
      expect(jsonEncode(_bodyOf(sent.single)), contains(_sha));
    });
  });

  group('storing', () {
    test('a row of a round not yet finished lets the caller store', () async {
      rows['files'] = [file('r1')];
      expect(await access.mayWrite('t1', _sha, client: '203.0.113.7'), Access.granted);
      expect(tablesAsked(), ['files', 'finishes']);
      expect(jsonEncode(_bodyOf(sent.last)), contains('r1'));
    });

    test('rows only of finished rounds are denied', () async {
      rows['files'] = [file('r1'), file('r2')];
      rows['finishes'] = [finish('r1'), finish('r2')];
      expect(await access.mayWrite('t1', _sha, client: '203.0.113.7'), Access.denied);
    });

    test('bytes shared by a finished round and an unfinished one may be stored', () async {
      // A frame unchanged between rounds is the same bytes for both, so the later round's
      // owner stores them though the earlier round is finished.
      rows['files'] = [file('r1'), file('r2')];
      rows['finishes'] = [finish('r1')];
      expect(await access.mayWrite('t1', _sha, client: '203.0.113.7'), Access.granted);
    });

    test('no row shown is denied, without asking what is finished', () async {
      expect(await access.mayWrite('t1', _sha, client: '203.0.113.7'), Access.denied);
      expect(tablesAsked(), ['files']);
    });
  });

  test('every question is the caller\'s, by their session and from their address', () async {
    rows['files'] = [file('r1')];
    await access.mayRead('t1', _sha, client: '203.0.113.7');
    await access.mayWrite('t2', _sha, client: '198.51.100.9');
    expect(
      [for (final r in sent) (r.headers['authorization'], r.headers['x-forwarded-for'])],
      [('Bearer t1', '203.0.113.7'), ('Bearer t2', '198.51.100.9'), ('Bearer t2', '198.51.100.9')],
    );
  });

  test('a session zonai no longer takes is signing in again', () async {
    answer = (_) => _error(401, 'invalid token');
    expect(await access.mayRead('t1', _sha, client: '203.0.113.7'), Access.signInAgain);
    expect(await access.mayWrite('t1', _sha, client: '203.0.113.7'), Access.signInAgain);
  });

  test('any other refusal is thrown, as the server\'s', () async {
    for (final status in [400, 403, 500]) {
      answer = (_) => _error(status, 'said $status');
      await expectLater(
        access.mayRead('t1', _sha, client: '203.0.113.7'),
        throwsA(isA<Refused>()),
        reason: '$status',
      );
    }
    answer = (_) => throw http.ClientException('refused');
    await expectLater(
      access.mayRead('t1', _sha, client: '203.0.113.7'),
      throwsA(isA<Refused>().having((r) => r.kind, 'kind', RefusalKind.environment)),
    );
  });

  // The door asks on a caller's behalf: it answers them busy and they wait, so it waits for
  // nothing itself. Waiting here too would hold one request for two windows.
  test('a limit is busy at once, with no wait and no second try', () async {
    for (final status in [429, 503]) {
      sent.clear();
      answer = (_) => http.Response(
        jsonEncode({
          'error': {'code': 'rate_limited', 'message': 'slow down'},
        }),
        status,
        headers: {'content-type': 'application/json', 'retry-after': '1'},
      );
      final clock = Stopwatch()..start();
      final refused = await access
          .mayRead('t1', _sha, client: '203.0.113.7')
          .then<Refused?>((_) => null, onError: (Object e) => e as Refused);
      expect(refused != null && ZonaiRefusals.isBusy(refused), isTrue, reason: '$status');
      // The door answers a limit with a minute to wait, and a full queue with a second.
      expect(ZonaiRefusals.isLimited(refused!), status == 429, reason: '$status');
      expect(sent, hasLength(1), reason: '$status');
      expect(clock.elapsed, lessThan(const Duration(milliseconds: 900)), reason: '$status');
    }
  });
}

Map<String, Object?> _bodyOf(http.Request request) =>
    jsonDecode(request.url.queryParameters['body']!) as Map<String, Object?>;

http.Response _error(int status, String message) => http.Response(
  jsonEncode({
    'error': {'code': 'refused', 'message': message},
  }),
  status,
  headers: {'content-type': 'application/json'},
);
