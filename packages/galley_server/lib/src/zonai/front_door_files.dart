import 'dart:typed_data';

import 'package:galley_core/galley_core.dart';
import 'package:http/http.dart' as http;
import 'package:zonai_client/zonai_client.dart' show ServerException;

import 'zonai_refusals.dart';

/// A round's bytes, kept by the front door at `/files/<sha256>` and named by their hash.
///
/// The bytes are not zonai's to keep: a row of zonai is a row of SQLite, and a frame's PNG is
/// megabytes. The front door stores them as files, content-addressed, so a frame that did not
/// change between rounds is stored once (docs/DESIGN.md D19). Its contract:
/// - Every request carries the session's `Authorization: Bearer <token>`.
/// - Who reaches the bytes is who zonai shows a `files` row naming them: the owner of the
///   round's galley, and its reviewers once the round is finished. The front door asks zonai
///   with the caller's own token, and knows no rule of its own.
/// - `GET` and `HEAD` answer 200 to such a reader when the bytes are stored, and 404 to anyone
///   else, so nobody learns which hashes exist.
/// - `PUT` stores the body for the owner of an unfinished round that lists it, so a push adds
///   a file's row before its bytes (`RoundPush`). It is refused 422 when the body does not hash
///   to the name, 411 without a length, 413 over 20 MB, and 403 to anyone else.
///
/// Its refusals are read as every other answer of the server is ([ZonaiRefusals]), from the
/// same envelope, through revali_client's reader of it.
final class FrontDoorFiles {
  /// The files of the server at [server], fetched through [client] with [token]'s session.
  /// [server] is its root, under which `files/` is: a server served under a path keeps its
  /// files under it, as it keeps zonai's API ([ZonaiConnection]).
  FrontDoorFiles(this._client, {required Uri server, required this._token})
    : _files = server.replace(path: '${server.path.replaceFirst(RegExp(r'/+$'), '')}/files/');

  final http.Client _client;
  final Uri _files;
  final String _token;

  /// Where the bytes named [sha256] are, and the header that reads them.
  FileAt at(String sha256) => FileAt(_url(sha256), {'authorization': 'Bearer $_token'});

  /// Whether the bytes named [sha256] are stored.
  Future<bool> has(String sha256) => _send('HEAD', sha256, (response) async {
    return switch (response.statusCode) {
      200 => true,
      404 => false,
      _ => throw await _refusal(response, 'whether file $sha256 is stored'),
    };
  });

  /// Stores [bytes] as [sha256].
  Future<void> put(String sha256, Uint8List bytes) =>
      _send('PUT', sha256, body: bytes, (response) async {
        if (!_ok(response)) throw await _refusal(response, 'storing file $sha256');
        await response.stream.drain<void>();
      });

  /// The bytes named [sha256].
  Future<Uint8List> get(String sha256) => _send('GET', sha256, (response) async {
    if (!_ok(response)) throw await _refusal(response, 'file $sha256');
    return response.stream.toBytes();
  });

  Future<T> _send<T>(
    String method,
    String sha256,
    Future<T> Function(http.StreamedResponse) read, {
    Uint8List? body,
  }) => ZonaiRefusals.call('${method.toLowerCase()} file $sha256', () async {
    final request = http.Request(method, _url(sha256))..headers.addAll(at(sha256).headers);
    if (body != null) {
      request
        ..headers['content-type'] = 'application/octet-stream'
        ..bodyBytes = body;
    }
    return read(await _client.send(request));
  });

  Uri _url(String sha256) {
    if (!Sha256.isName(sha256)) {
      throw Refused.invalid('$sha256 is not a SHA-256 in lower-case hex');
    }
    return _files.resolve(sha256);
  }

  static bool _ok(http.StreamedResponse response) =>
      response.statusCode >= 200 && response.statusCode < 300;

  static Future<Refused> _refusal(http.StreamedResponse response, String what) async {
    final body = await response.stream.bytesToString();
    return ZonaiRefusals.of(
      ServerException.fromBody(
        message: response.reasonPhrase ?? '${response.statusCode}',
        statusCode: response.statusCode,
        body: body,
      ),
      what,
    );
  }
}
