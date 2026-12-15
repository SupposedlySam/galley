import 'dart:convert';

import 'package:galley_cli/galley_cli.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

// GALLEY_ACCESS_TOKEN (docs/DESIGN.md D51): the CLI's way through Cloudflare Access, sent as
// the header Access reads from a client that is not a browser, and only where Access could be.

void main() {
  /// The `cf-access-token` header a sign-in through Access carries, to [url], with [environment].
  Future<String?> sent(String url, Map<String, String> environment) async {
    final seen = <http.Request>[];
    final connect = GalleyContext.zonaiConnecting(
      environment,
      client: MockClient((request) async {
        seen.add(request);
        return http.Response(
          jsonEncode({
            'data': {
              'accessToken': 't',
              'user': {'id': 'u', 'email': 'rae@example.com'},
            },
          }),
          200,
        );
      }),
    );
    final connection = connect(Uri.parse(url));
    addTearDown(connection.close);
    expect(await connection.auth.throughAccess(), isNotNull);
    expect(seen, hasLength(1), reason: 'one request was sent, so its headers were read');
    return seen.single.headers['cf-access-token'];
  }

  test('is sent, trimmed, to a server over https', () async {
    expect(await sent('https://galley.test/', {'GALLEY_ACCESS_TOKEN': ' eyJ.a.b \n'}), 'eyJ.a.b');
  });

  test('is never sent in the clear, nor when it is unset or blank', () async {
    for (final (url, environment) in [
      ('http://galley.test/', {'GALLEY_ACCESS_TOKEN': 'eyJ.a.b'}),
      ('http://127.0.0.1:8080/', {'GALLEY_ACCESS_TOKEN': 'eyJ.a.b'}),
      ('https://galley.test/', <String, String>{}),
      ('https://galley.test/', {'GALLEY_ACCESS_TOKEN': '  '}),
    ]) {
      expect(await sent(url, environment), isNull, reason: '$url $environment');
    }
  });
}
