import 'dart:async';
import 'dart:convert';

import 'package:galley_core/galley_core.dart';
import 'package:http/http.dart' as http;
import 'package:zonai_client/zonai_client.dart' show ServerException;

import '../sign_in.dart';

/// What a Galley server built on zonai answered, read as a [Refused] of the kind it is.
///
/// One reading for every request a client makes of the server, zonai's own routes and the
/// front door's `/files` alike, so the CLI and the canvas cannot read one answer two ways.
///
/// The kinds, by status, as zonai 0.16.1 answers them:
/// - 400, 411, 413 and 422 are what was sent: a body the server could not read, a write a hook
///   refused (the judge, `galley_facts.dart`), bytes that are not the hash they were sent as.
/// - 401 is a session the server no longer takes, which only signing in again fixes.
/// - 403 and 404 are both a row the user may not reach. zonai answers a read of a row outside
///   the reader's scope with 404 and a write to it with 403, so to the user both are a galley
///   they are not, or no longer, a member of: missing, as the store in memory says. Rejected:
///   403 as invalid, which tells a revoked reviewer to fix a request that was fine.
/// - 409 is the galley having changed since it was read: an event whose `seq` is no longer
///   next, a visit another tab wrote, a row that is already there (a unique index).
/// - Anything else, a 5xx above all, is the server or the way to it failing. Rejected: 500 as
///   damaged, which [Refused.ofStatus] reads it as for `galley serve`, whose 500 is a galley
///   file that does not read. zonai's 500 is zonai's, and nothing in the galley is to fix.
///
/// An answer that is not zonai's envelope at all (an HTML page from a proxy, a body with no
/// `data`) is the environment too: whatever answered was not a Galley server. A row inside a
/// good envelope that does not read is damage, and is the reader's to refuse ([ZonaiRows]).
abstract final class ZonaiRefusals {
  /// What a refused session is told: [SignIn.ranOut], which every store now says alike.
  @Deprecated('Use SignIn.ranOut; kept so 0.5.26 is a patch (DESIGN D8)')
  static const signInAgain = SignIn.ranOut;

  /// Whether [refused] is a session the server no longer takes: [SignIn.isRanOut].
  @Deprecated('Use SignIn.isRanOut; kept so 0.5.26 is a patch (DESIGN D8)')
  static bool isSignInAgain(Refused refused) => SignIn.isRanOut(refused);

  /// What a client is told when the server was too busy to answer: zonai's 503, its read or
  /// write queue full, which it says to try again in a second (`Retry-After: 1`, zonai 0.16.1's
  /// `kBackpressureRetryAfterSeconds`).
  static const busy = 'the server is busy; try again in a moment';

  /// What a client is told when the server limited how often it asks: a 429, whose wait is up
  /// to the rest of a limit's minute (galley_zonai's `GalleyRateLimits`).
  ///
  /// Apart from [busy] so that a front door answering for zonai can say which it was: until
  /// 0.6.7 it told a caller to wait the whole minute a limit may need for a queue that drains
  /// in milliseconds (galley_front's `FrontFiles`).
  static const limited = 'the server is limiting how often this is asked; try again in a minute';

  /// What zonai 0.16.1 says when a hook's worker failed, which it answers 503 as it does a full
  /// queue: `"<NAME> worker failed: <why>"` (its server's `exception_catcher.dart`). Observed: a
  /// hook whose read outgrew the 16 MiB a worker message may carry was told it was busy, and
  /// waited, and was told so again. A failure is said as one, in zonai's words, so whoever reads
  /// it looks at the server's log rather than the clock. The retry is kept: a worker that failed
  /// once may answer the next time. Rejected: reading every 503 as a failure, which a server
  /// that is only busy is not.
  static const _workerFailed = ' worker failed';

  /// Whether [refused] is the server limiting the caller or too busy, as [ofStatus] reads a
  /// 429 or a 503: what a front door answers its own caller as busy again, so the caller waits
  /// and asks again rather than failing ([isLimited] says how long). Read here, beside where it
  /// is made, as [SignIn.isRanOut] is.
  static bool isBusy(Refused refused) =>
      refused.kind == RefusalKind.environment &&
      (refused.message.endsWith(': $busy') || refused.message.endsWith(': $limited'));

  /// Whether [refused] is the server limiting the caller, a 429, as [ofStatus] reads it: the one
  /// kind of [isBusy] whose wait may be a minute.
  static bool isLimited(Refused refused) =>
      refused.kind == RefusalKind.environment && refused.message.endsWith(': $limited');

  /// The refusal [e] is, [what] naming what was asked.
  static Refused of(ServerException e, String what) =>
      ofStatus(e.statusCode, what, reason: _reason(e));

  /// The refusal a [status] answer to [what] is, the server's [reason] said where it gave one.
  static Refused ofStatus(int status, String what, {String? reason}) {
    final said = '$what: ${reason ?? 'the server answered $status'}';
    return switch (status) {
      400 || 411 || 413 || 422 => Refused.invalid(said),
      401 => Refused.environment('$what: ${SignIn.ranOut}'),
      403 || 404 => Refused.missing(said),
      409 => Refused.conflict(said),
      503 when reason != null && reason.contains(_workerFailed) => Refused.environment(
        '$what: the server failed while it worked on this, and was not busy: '
        '${reason.split('\n').first}',
      ),
      429 => Refused.environment('$what: $limited'),
      503 => Refused.environment('$what: $busy'),
      _ => Refused.environment(said),
    };
  }

  /// Runs [request], [what] naming it, and refuses as above when the server does.
  ///
  /// zonai_client throws a bare `Exception('Invalid response')` for a 2xx body that is not its
  /// envelope, and the JSON decoder a [FormatException] for one that is not JSON; both are
  /// caught here as `Exception`, after every typed failure, and named for what they are.
  static Future<T> call<T>(String what, Future<T> Function() request) async {
    try {
      return await request();
    } on Refused {
      rethrow;
    } on ServerException catch (e) {
      throw of(e, what);
    } on http.ClientException catch (e) {
      throw Refused.environment('$what: the server could not be reached (${e.message})');
    } on TimeoutException {
      throw Refused.environment('$what: the server did not answer in time');
    } on Exception catch (e) {
      throw Refused.environment('$what: the server did not answer as a Galley server ($e)');
    }
  }

  /// The server's words: the envelope's message, or a string error (zonai answers a declined
  /// sign-up `{"error": "<reason>"}`, which revali_client leaves in the body), or none.
  static String? _reason(ServerException e) => switch (e.reason) {
    final r? when r.isNotEmpty => r,
    _ => stringError(e),
  };

  /// The string [e]'s body gives as its `error`, or null.
  static String? stringError(ServerException e) {
    final body = e.body;
    if (body == null || body.isEmpty) return null;
    try {
      return switch (jsonDecode(body)) {
        {'error': final String error} => error,
        _ => null,
      };
    } on FormatException {
      return null;
    }
  }
}
