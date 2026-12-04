import 'package:galley_core/galley_core.dart' show Refused, Sha256;
import 'package:galley_server/judge.dart' show maxFileBytes;
import 'package:galley_server/galley_server.dart' show RetryingClient, ZonaiRefusals;

import 'blob_store.dart';
import 'exchange.dart';
import 'file_access.dart';

/// `/files/<sha256>`: a round's bytes, kept by the door ([BlobStore]) and reached by whom
/// [FileAccess] says (docs/DESIGN.md D19).
///
/// - `GET` and `HEAD` answer 200 when the caller may read the bytes and they are stored, and
///   404 otherwise, alike for bytes that are not stored and bytes the caller may not reach.
/// - `PUT` stores the body for a caller who may store it, and answers 204. It is refused 411
///   without a length and 413 over [maxFileBytes], before anyone is asked, so no question to
///   zonai is spent on a body that could never be stored; then 403 to anyone else; then 422
///   when the bytes are not their name.
/// - A request with no session is 401, and so is one whose session zonai no longer takes.
///
/// Bytes never change under their name, so a reader may keep them for good; but only that
/// reader, as their access to them is not everyone's (`private`).
final class FrontFiles {
  /// The files in [store], reached as [access] says.
  FrontFiles(this._store, this._access);

  final BlobStore _store;
  final FileAccess _access;

  /// What [request], for the bytes named [sha256], is answered.
  Future<Answer> answer(FrontRequest request, String sha256) async {
    final reads = request.method == 'GET' || request.method == 'HEAD';
    if (!reads && request.method != 'PUT') {
      return Answer.refusal(405, 'not_allowed', 'a file is read or stored, nothing else');
    }
    if (!Sha256.isName(sha256)) {
      return reads
          ? Answer.notFound
          : Answer.refusal(422, 'not_a_name', '$sha256 is not a SHA-256 in lower-case hex');
    }
    final token = request.bearer;
    if (token == null) return _signIn;
    return reads ? _read(request, token, sha256) : _write(request, token, sha256);
  }

  Future<Answer> _read(FrontRequest request, String token, String sha256) =>
      _asked(() => _access.mayRead(token, sha256, client: request.client), () async {
        final size = await _store.size(sha256);
        if (size == null) return Answer.notFound;
        return Answer(
          200,
          headers: {
            'content-type': 'application/octet-stream',
            'cache-control': 'private, max-age=31536000, immutable',
          },
          body: request.method == 'HEAD' ? null : _store.read(sha256),
          length: size,
        );
      }, denied: Answer.notFound);

  Future<Answer> _write(FrontRequest request, String token, String sha256) async {
    final length = request.contentLength;
    if (length == null) return Answer.refusal(411, 'length_required', 'send the length');
    if (length > maxFileBytes) {
      return Answer.refusal(413, 'too_large', 'a file is at most $maxFileBytes bytes');
    }
    return _asked(
      () => _access.mayWrite(token, sha256, client: request.client),
      () async => switch (await _store.put(sha256, request.body, length)) {
        Stored.stored => const Answer(204),
        Stored.wrongLength => Answer.refusal(400, 'wrong_length', 'the body is not its length'),
        Stored.wrongBytes => Answer.refusal(422, 'wrong_bytes', 'the body is not $sha256'),
      },
      denied: Answer.refusal(403, 'not_yours', 'only the owner of an unfinished round stores'),
    );
  }

  static Future<Answer> _asked(
    Future<Access> Function() ask,
    Future<Answer> Function() granted, {
    required Answer denied,
  }) async {
    final Access access;
    try {
      access = await ask();
    } on Refused catch (e) {
      if (ZonaiRefusals.isLimited(e)) return _limited;
      if (ZonaiRefusals.isBusy(e)) return _busy;
      return Answer.refusal(502, 'zonai_refused', e.message);
    }
    return switch (access) {
      Access.granted => granted(),
      Access.denied => denied,
      Access.signInAgain => _signIn,
    };
  }

  static final _signIn = Answer.refusal(401, 'sign_in', 'sign in again');

  /// What a caller is told when zonai limited the question asked for it: 429, so the caller's
  /// client waits and asks again (galley_server's `RetryingClient`).
  ///
  /// Observed: the door answered a limited question 502, which no client sends again, so a
  /// push whose uploads met the read limit stopped. `Retry-After` is the limit's whole window:
  /// zonai's own number does not reach the door through zonai_client's exception, and a minute
  /// is always enough. Rejected: no `Retry-After`, which a client reads as "back off a
  /// quarter of a second", and spends its tries inside the window.
  static final _limited = Answer.json(
    429,
    {
      'error': {'code': 'limited', 'message': ZonaiRefusals.limited},
    },
    headers: {'retry-after': '${RetryingClient.window.inSeconds}'},
  );

  /// What a caller is told when zonai was too busy to answer the question asked for it: 503,
  /// with the second zonai itself asks for (`kBackpressureRetryAfterSeconds`, zonai 0.16.1), as
  /// zonai answers the caller's own reads.
  ///
  /// Observed (2026-12-04), when it was answered as a limit, 429 and a minute: `galley status`
  /// on the first adopting app's server took either about 20 s or about 80 s, on a server whose
  /// rules worker was timing out, and this answer was the one wait of a minute on its path. A
  /// full read queue drains in milliseconds. Rejected: the door waiting and asking again
  /// itself, which holds the caller's request while it does and leaves the caller no say in
  /// how long.
  static final _busy = Answer.json(
    503,
    {
      'error': {'code': 'busy', 'message': ZonaiRefusals.busy},
    },
    headers: {'retry-after': '1'},
  );
}
