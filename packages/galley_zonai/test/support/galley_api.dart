import 'dart:convert';

import 'package:http/http.dart' as http;

import 'zonai_server.dart';

/// What the server answered: its status and its JSON, or its text when it is not JSON.
final class Reply {
  Reply(this.status, this.body);

  final int status;
  final Object? body;

  /// The `data` a success carries.
  Object? get data => (body as Map)['data'];

  /// The rows a list answered.
  List<Map<String, Object?>> get items => [
    for (final row in (data! as Map)['items'] as List) (row as Map).cast<String, Object?>(),
  ];

  /// The row a create or a get answered.
  Map<String, Object?> get row => (data! as Map).cast<String, Object?>();

  /// The reason a refusal gave, as zonai carries it: `{"error": ...}`, the message of an
  /// `HttpError` or a declined sign-up. Anything else is the text as it came.
  String get error => switch (body) {
    {'error': final String why} => why,
    {'error': {'message': final String why}} => why,
    {'message': final String why} => why,
    final other => '$other',
  };

  @override
  String toString() => '$status $body';
}

/// The server's HTTP API (zonai 0.16.1: `/auth`, `/db`), as one client calls it.
///
/// [forwardedFor] is sent as `X-Forwarded-For`, which the server trusts (`AppConfig`,
/// `trustedProxy`) because the front door is the one client that reaches it. A test sets it
/// to be another client.
final class GalleyApi {
  GalleyApi(this.server, {this.forwardedFor});

  final ZonaiServer server;
  final String? forwardedFor;
  final _client = http.Client();

  /// Sends [body] to [path] by [method], as [token]'s session, or as nobody. A GET carries
  /// it as the `body` query parameter, as zonai's reads take it.
  Future<Reply> send(String method, String path, Object? body, {String? token}) async {
    final get = method == 'GET';
    final url = server.url.replace(
      path: path,
      queryParameters: get && body != null ? {'body': jsonEncode(body)} : null,
    );
    final request = http.Request(method, url)
      ..headers.addAll({
        'content-type': 'application/json',
        'authorization': ?token == null ? null : 'Bearer $token',
        'x-forwarded-for': ?forwardedFor,
      });
    if (!get && body != null) request.body = jsonEncode(body);
    final response = await http.Response.fromStream(await _client.send(request));
    Object? decoded;
    try {
      decoded = response.body.isEmpty ? null : jsonDecode(response.body);
    } on FormatException {
      decoded = response.body;
    }
    return Reply(response.statusCode, decoded);
  }

  /// Asks for a sign-in code for [email].
  Future<Reply> sendCode(String email) =>
      send('POST', '/auth', {'type': 'sendOtp', 'table': 'users', 'email': email});

  /// Signs in with [code], mailed to [email].
  Future<Reply> verify(String email, String code) =>
      send('POST', '/auth/confirm', {'type': 'verifyOtp', 'email': email, 'code': code});

  /// Signs [email] in as a reviewer does: a code asked for, read from the mail, and given
  /// back. The sign-in is checked at every step, so a session is never one that failed.
  Future<Session> signIn(String email) async {
    final seen = server.sink.messages.length;
    final sent = await sendCode(email);
    if (sent.status != 200) throw StateError('no code was sent to $email: $sent');
    final mail = await server.sink.next(email, seen: seen);
    final verified = await verify(email, mail.code);
    if (verified.status != 200) throw StateError('$email did not sign in: $verified');
    return Session.signedIn(this, verified.row);
  }

  void close() => _client.close();
}

/// A signed-in user, and the writes and reads they make.
final class Session {
  /// The session a sign-in answered ([signedIn], its `data`).
  Session.signedIn(this.api, Map<String, Object?> signedIn)
    : token = signedIn['accessToken']! as String,
      user = (signedIn['user']! as Map).cast<String, Object?>();

  Session._refreshed(this.api, this.token, this.user);

  final GalleyApi api;

  /// The session's access token.
  final String token;

  /// The user's row, as the sign-in answered it.
  final Map<String, Object?> user;

  /// The user's id.
  String get id => user['id']! as String;

  /// The claims the token carries, decoded and not checked: what the server reads from it.
  Map<String, Object?> get claims {
    final payload = token.split('.')[1];
    return (jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(payload)))) as Map)
        .cast<String, Object?>();
  }

  Future<Reply> create(String table, Map<String, Object?> object) =>
      api.send('POST', '/db', {'table': table, 'object': object}, token: token);

  Future<Reply> batch(List<Map<String, Object?>> operations) =>
      api.send('POST', '/db/batch', {'operations': operations}, token: token);

  Future<Reply> list(String table, {Map<String, Object?>? where, List<String>? expand}) => api.send(
    'GET',
    '/db/list',
    {'table': table, 'where': ?where, 'expand': ?expand},
    token: token,
  );

  Future<Reply> get(String table, String id) => api.send('GET', '/db', {
    'table': table,
    'where': {
      'id': {'eq': id},
    },
  }, token: token);

  /// Sets [column] of row [id] of [table] to [value].
  Future<Reply> set(String table, String id, String column, Object? value) =>
      api.send('PATCH', '/db', {
        'table': table,
        'where': {
          'id': {'eq': id},
        },
        'updates': [
          {
            'type': 'column',
            'column': column,
            'value': {'type': 'literal', 'value': value},
          },
        ],
      }, token: token);

  Future<Reply> delete(String table, String id) => api.send('DELETE', '/db', {
    'table': table,
    'where': {
      'id': {'eq': id},
    },
  }, token: token);

  /// A new session for this user, in exchange for this one (`POST /auth/refresh`).
  Future<(Reply, Session?)> refresh() async {
    final reply = await api.send('POST', '/auth/refresh', null, token: token);
    if (reply.status != 200) return (reply, null);
    return (reply, Session._refreshed(api, reply.row['accessToken']! as String, user));
  }
}
