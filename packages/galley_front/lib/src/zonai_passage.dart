import 'dart:convert';

/// What of zonai's API the front door lets through: the requests Galley's clients make
/// (galley_server's `ZonaiAuth` and `ZonaiTables`), and nothing else.
///
/// zonai serves far more than Galley uses: its dashboard at `/_`, which answers its HTML to
/// anyone (measured on zonai 0.16.1), `/admin`, `/crons`, the many-row writes, the streams. A
/// route Galley does not call is a route nobody tested Galley's rules against, so it is not
/// reached at all. Rejected: passing everything and listing what to refuse, which lets
/// through whatever the next zonai adds.
///
/// The sign-in routes are narrowed by body too. zonai's `POST /auth` also takes a superuser's
/// sign-in and a sign-up by password, and `POST /auth/confirm` a superuser's code (zonai_schema
/// 0.10.0, `AuthBody` and `VerifyAuthBody`). A superuser's token passes every rule, so the
/// door that faces the internet never carries one: only the codes Galley signs in with pass.
abstract final class ZonaiPassage {
  /// The requests Galley makes of zonai, by method and path. A `GET` carries its body in the
  /// query (zonai_client 0.3.8), so none of these has a body the door must read to pass but
  /// the sign-in ones.
  static const _routes = {
    ('POST', '/auth'),
    ('POST', '/auth/confirm'),
    ('POST', '/auth/refresh'),
    ('GET', '/db'),
    ('GET', '/db/list'),
    ('POST', '/db'),
    ('POST', '/db/batch'),
    ('PATCH', '/db'),
  };

  /// The sign-in bodies that pass, by path: a code asked for, and a code given, as a user of
  /// the `users` table.
  static const _signIns = {
    '/auth': (type: 'sendOtp', table: 'users'),
    '/auth/confirm': (type: 'verifyOtp', table: null),
  };

  /// Whether [path] is zonai's to answer: under `/auth` or `/db`. What is not is the door's own
  /// (the bytes, the canvas).
  static bool isZonais(String path) =>
      path == '/auth' || path.startsWith('/auth/') || path == '/db' || path.startsWith('/db/');

  /// Whether a [method] request for [path] passes.
  static bool admits(String method, String path) => _routes.contains((method, path));

  /// Whether [body], sent to [path], passes: any body to a path that is not a sign-in's, and
  /// to one that is, a sign-in Galley offers. A body that is not JSON, or names another kind
  /// or table, is not one; zonai is never asked.
  static bool admitsSignIn(String path, List<int> body) {
    final offered = _signIns[path];
    if (offered == null) return true;
    final Object? json;
    try {
      json = jsonDecode(utf8.decode(body));
    } on FormatException {
      return false;
    }
    return json is Map &&
        json['type'] == offered.type &&
        (offered.table == null || json['table'] == offered.table);
  }
}
