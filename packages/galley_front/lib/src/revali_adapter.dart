import 'dart:async';

import 'package:revali_router/revali_router.dart';

import 'exchange.dart';

/// The front door's requests and answers, read from and written to revali's: the one place
/// the door meets the framework, so everything the door decides is decided on a
/// [FrontRequest], and is tested without a server.
abstract final class RevaliExchange {
  /// [request] as the door reads it, or null when revali could not say who sent it (it had
  /// neither a proxy's header nor the connection's address): the client's address is who the
  /// door asks zonai on behalf of, and an unknown is not an address.
  static FrontRequest? read(Request request) {
    final client = request.ip;
    if (client == null) return null;
    final headers = <String, String>{};
    request.headers.forEach((name, values) => headers[name] = values.join(', '));
    return FrontRequest(
      method: request.method.toUpperCase(),
      path: request.uri.path,
      query: request.uri.query,
      headers: headers,
      body: request.originalPayload.read(),
      client: client,
    );
  }

  /// [request] answered by [door], written to [response]; or refused, without [door] being
  /// asked, when it cannot be read ([read]).
  static Future<void> hand(
    Request request,
    Response response,
    Future<Answer> Function(FrontRequest request) door,
  ) async {
    final read = RevaliExchange.read(request);
    write(read == null ? unknownClient : await door(read), response);
  }

  /// What a request whose sender could not be read is answered.
  static final unknownClient = Answer.refusal(
    400,
    'unknown_client',
    'who sent this could not be read',
  );

  /// [answer], written to [response].
  ///
  /// - **Its length is stated** whenever it is known, a `HEAD`'s included: revali takes a
  ///   body's length from the body, and a `HEAD` has none, so it would answer 0.
  /// - **It is `inline`** unless it says otherwise: revali names every streamed body an
  ///   attachment (`ByteStreamBodyData`'s `filename` defaults to `file.txt`, and is never
  ///   null), and fills in only what the answer leaves out (`ResponseImpl.joinedHeaders`).
  ///   Rejected: each part of the door stating `inline` itself, which is a concern of
  ///   revali's spread over the parts that do not know revali.
  static void write(Answer answer, Response response) {
    response.statusCode = answer.status;
    for (final MapEntry(:key, :value) in answer.headers.entries) {
      response.headers.set(key, value);
    }
    if (answer.length case final length?) response.headers.contentLength = length;
    if (answer.body case final body?) {
      if (response.headers['content-disposition'] == null) {
        response.headers.set('content-disposition', 'inline');
      }
      // A stream, which revali sends as it is read. Its length is the header's, above: a
      // length given the body as well was shown by a mutation to change nothing.
      response.body = body;
    }
  }
}

/// What a browser at another origin is granted: nothing it can use. The canvas is served from
/// the one origin its API is on ([origin], `GALLEY_URL`'s), so no request of Galley's own is
/// cross-origin, and every answer names that origin alone, without credentials.
///
/// revali's default reflects whatever origin asks, with credentials (`CorsPolicy.grant`),
/// and it is consulted on every request, `@AllowOrigins` or not (`RunOriginCheck`), so a page
/// anywhere could read what a signed-in reviewer's browser is answered. Rejected: refusing
/// another origin's request outright, which a browser does already on reading this grant, and
/// which a client that is not a browser ignores whatever it is told.
final class OriginOnly extends CorsPolicy {
  /// The grant of [origin] alone.
  const OriginOnly(this.origin);

  /// The origin granted.
  final String origin;

  @override
  CorsGrant grant(String? origin) => (allowOrigin: this.origin, allowCredentials: false);
}

/// A readiness check ([HealthCheck]) of what [problem] answers: healthy when it answers null,
/// unhealthy with what it answers otherwise.
final class ProblemCheck implements HealthCheck {
  /// The check named [name] of [problem].
  const ProblemCheck(this.name, this.problem);

  @override
  final String name;

  /// What is wrong, or null when nothing is.
  final Future<String?> Function() problem;

  @override
  Future<HealthCheckResult> check() async => switch (await problem()) {
    null => const HealthCheckResult.healthy(),
    final wrong => HealthCheckResult.unhealthy(wrong),
  };
}
