import 'package:galley_core/galley_core.dart' show JsonMap, Refused;
import 'package:galley_server/galley_server.dart';
import 'package:http/http.dart' as http;
import 'package:zonai_client/zonai_client.dart' show Eq, In;

/// Whether a caller may reach a file's bytes, as the holder of a session token.
///
/// An interface, so [FrontFiles] is tested on its own refusals without a zonai, and the
/// rule that decides is one place ([ZonaiFileAccess]).
abstract interface class FileAccess {
  /// Whether the holder of [token], at [client], may read the bytes named [sha256].
  Future<Access> mayRead(String token, String sha256, {required String client});

  /// Whether the holder of [token], at [client], may store the bytes named [sha256].
  Future<Access> mayWrite(String token, String sha256, {required String client});
}

/// What a caller was found to be allowed.
enum Access {
  /// They may.
  granted,

  /// They may not, or what they ask for is not there: one answer, so nobody learns from it
  /// which bytes exist.
  denied,

  /// zonai no longer takes their session.
  signInAgain,
}

/// [FileAccess] as zonai shows it to the caller (docs/DESIGN.md D19): the door knows no rule of
/// its own, and asks zonai, with the caller's own token, for the `files` rows naming the bytes.
///
/// - **To read**: any such row. zonai shows a round's files to the owner of its galley always,
///   and to its reviewers once it is finished (galley_zonai's `FilesRowRules`).
/// - **To store**: such a row of a round not yet finished. Only the galley's owner is shown
///   one (the same rule), so a reviewer who may read the bytes of a finished round never
///   stores bytes under its name, and nothing is stored once the round it is for is finished.
///
/// Every question is asked from the caller's address, as [FrontRequest.client] is, so zonai
/// counts it against the caller's rate limits and not the door's. Any refusal but a session's
/// is thrown, as a [Refused], for the door to answer as the server failing.
final class ZonaiFileAccess implements FileAccess {
  /// Access as zonai at [zonai] shows it, asked through [client].
  ZonaiFileAccess(this._zonai, this._client);

  final Uri _zonai;
  final http.Client _client;

  @override
  Future<Access> mayRead(String token, String sha256, {required String client}) =>
      _ask(token, client, (tables) async => (await _rows(tables, sha256)).isNotEmpty);

  @override
  Future<Access> mayWrite(String token, String sha256, {required String client}) =>
      _ask(token, client, (tables) async {
        final rounds = {
          for (final row in await _rows(tables, sha256)) ZonaiTables.string(row, 'files', 'round'),
        };
        if (rounds.isEmpty) return false;
        final finished = {
          for (final row in await tables.list('finishes', In('round', rounds.toList())))
            ZonaiTables.string(row, 'finishes', 'round'),
        };
        return rounds.any((round) => !finished.contains(round));
      });

  static Future<List<JsonMap>> _rows(ZonaiTables tables, String sha256) =>
      tables.list('files', Eq('sha256', sha256));

  Future<Access> _ask(
    String token,
    String client,
    Future<bool> Function(ZonaiTables tables) question,
  ) async {
    // No wait for a limit here: the caller is answered busy, and waits (FrontFiles).
    final connection = ZonaiConnection(
      _zonai,
      client: _From(_client, client),
      longestWait: Duration.zero,
    );
    try {
      return await question(connection.tables(token)) ? Access.granted : Access.denied;
    } on Refused catch (e) {
      if (ZonaiRefusals.isSignInAgain(e)) return Access.signInAgain;
      rethrow;
    }
  }
}

/// [inner], every request sent from [client]: zonai reads the rightmost `X-Forwarded-For`.
/// Closing it leaves [inner] open, as the door's one client outlives every question.
final class _From extends http.BaseClient {
  _From(this._inner, this._client);

  final http.Client _inner;
  final String _client;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    request.headers['x-forwarded-for'] = _client;
    return _inner.send(request);
  }

  @override
  void close() {}
}
