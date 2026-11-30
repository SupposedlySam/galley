import 'dart:convert';

import 'package:galley_server/galley_server.dart' show ZonaiTables;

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
///
/// So is the one many-row write Galley makes, a push's file rows (`POST /db/many`, from 0.5.2).
/// zonai checks every row of a `createMany` by the table's rules and `before` hooks, as it does
/// a create (zonai 0.16.1, `ZonaiDb._createMany`), but counts the request as one create with no
/// cap on its rows. Open to every table, it would let a reviewer write a thousand marks in one
/// of the 120 creates a minute. Only the `files` table passes, at most [ZonaiTables.manyAtOnce]
/// rows at once; a `files` row is written only by the owner of an unfinished round (the rules).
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
    ('POST', '/db/many'),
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

  /// Why [body], sent to [path], does not pass, or null when it does: any body to a path that
  /// is not narrowed, and to one that is, a sign-in Galley offers or a push's file rows. A body
  /// that is not JSON, or names another kind or table, does not pass; zonai is never asked.
  static String? refusing(String path, List<int> body) {
    if (path == '/db/many') {
      return _isFileRows(_json(body)) ? null : _manyRefused;
    }
    final offered = _signIns[path];
    if (offered == null) return null;
    final json = _json(body);
    final passes =
        json is Map &&
        json['type'] == offered.type &&
        (offered.table == null || json['table'] == offered.table);
    return passes ? null : _signInRefused;
  }

  static const _signInRefused = 'Galley signs in only by a code it mails';
  static final _manyRefused =
      'Galley writes many rows only of a round\'s files, at most ${ZonaiTables.manyAtOnce} at once';

  static bool _isFileRows(Object? json) =>
      json is Map &&
      json['table'] == 'files' &&
      json['objects'] is List &&
      (json['objects'] as List).length <= ZonaiTables.manyAtOnce;

  /// [body] decoded, or null when it is not JSON.
  static Object? _json(List<int> body) {
    try {
      return jsonDecode(utf8.decode(body));
    } on FormatException {
      return null;
    }
  }
}
