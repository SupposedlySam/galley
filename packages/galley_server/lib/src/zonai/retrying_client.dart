import 'dart:async';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

/// An HTTP client that sends a request again when it is certain the server did not act on it,
/// or that acting on it twice is the same as once.
///
/// What it sends again:
/// - A 429 or a 503, whatever the method: both say the server did not process the request
///   (RFC 9110 15.6.4, RFC 6585 4). zonai's rate limiter answers 429 with `Retry-After`; a
///   proxy in front of a machine that is starting answers 503.
/// - A request that failed to connect or was cut off ([http.ClientException]), or was answered
///   500, 502 or 504, but only a GET, HEAD or PUT. Those are idempotent (RFC 9110 9.2.2), and
///   Galley's one PUT stores bytes under their own hash. A POST or PATCH cut off or failed may
///   have landed, and sending it again could land it twice; its failure is passed on, and the
///   user acts again on what they read.
///
///   Observed (2026-12-04): on a server busy with a canvas loading 900 frames, zonai's rules
///   worker gave up after a second, and a read of the galley's members was answered 500. The
///   canvas said who reviews was not known, though a moment later the same read answered.
///   Rejected: sending a 500 again whatever the method, which could write a POST twice.
///
/// A `Retry-After` in seconds is waited for, unless it is longer than [longest], when the
/// answer is passed on as it is: a wait of minutes is the user's to choose. By default
/// [longest] is [window], so any one limit of Galley's is waited out. Observed (2026-11-29):
/// at 30 seconds, a push that met the create limit early in its minute was told to wait
/// longer than that, and stopped "busy" when one more wait would have finished it. The HTTP-date form
/// is not read (no parser in package:http that also runs on the web), and is waited for as if
/// absent.
///
/// Rejected: revali_client's `RetryPolicy`, which zonai_client's `Server` does not let a caller
/// pass to the client it makes (zonai_client 0.3.8, `Server`), and package:http's
/// `RetryClient`, whose `whenError` is not told the request, so it cannot spare a POST.
final class RetryingClient extends http.BaseClient {
  /// Sends through [inner], [attempts] times at most, waiting [backoff] (by the attempt that
  /// failed, from 1) between them unless the server says how long. [wait] is how a wait is
  /// waited, which a test replaces.
  RetryingClient(
    this._inner, {
    this.attempts = 3,
    this.longest = window,
    Duration Function(int attempt)? backoff,
    Future<void> Function(Duration)? wait,
  }) : _backoff = backoff ?? ((n) => Duration(milliseconds: 250 * (1 << (n - 1)))),
       _wait = wait ?? Future<void>.delayed {
    if (attempts < 1) throw ArgumentError.value(attempts, 'attempts', 'is not at least 1');
  }

  final http.Client _inner;

  /// The window of every rate limit of Galley's (galley_zonai's `GalleyRateLimits`). zonai's
  /// `Retry-After` is the seconds until the window resets, rounded up, so it is never longer.
  static const window = Duration(minutes: 1);

  /// How many times a request is sent at most.
  final int attempts;

  /// The longest `Retry-After` waited for.
  final Duration longest;

  final Duration Function(int attempt) _backoff;
  final Future<void> Function(Duration) _wait;

  static const _idempotent = {'GET', 'HEAD', 'PUT'};

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    // Read once, so each attempt can send the same bytes: a request's body is a stream that
    // is read when it is sent.
    final body = await request.finalize().toBytes();
    final idempotent = _idempotent.contains(request.method.toUpperCase());
    for (var attempt = 1; ; attempt++) {
      final last = attempt == attempts;
      final http.StreamedResponse response;
      try {
        response = await _inner.send(_copy(request, body));
      } on http.ClientException {
        if (last || !idempotent) rethrow;
        await _wait(_backoff(attempt));
        continue;
      }
      final again = switch (response.statusCode) {
        429 || 503 => true,
        500 || 502 || 504 => idempotent,
        _ => false,
      };
      if (last || !again) return response;
      final delay = _retryAfter(response) ?? _backoff(attempt);
      if (delay > longest) return response;
      await response.stream.drain<void>();
      await _wait(delay);
    }
  }

  static http.Request _copy(http.BaseRequest original, Uint8List body) =>
      http.Request(original.method, original.url)
        ..headers.addAll(original.headers)
        ..followRedirects = original.followRedirects
        ..maxRedirects = original.maxRedirects
        ..persistentConnection = original.persistentConnection
        ..bodyBytes = body;

  static Duration? _retryAfter(http.StreamedResponse response) =>
      switch (int.tryParse(response.headers['retry-after']?.trim() ?? '')) {
        final seconds? when seconds >= 0 => Duration(seconds: seconds),
        _ => null,
      };

  @override
  void close() => _inner.close();
}
