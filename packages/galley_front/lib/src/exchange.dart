import 'dart:convert';

/// A request as the front door reads it, apart from the framework that received it: what the
/// door decides is decided on this, so it is tested without a server, and revali is only the
/// adapter in `routes/` that makes one.
final class FrontRequest {
  /// A request by [method] for [path] (with [query], undecoded, as sent), from [client].
  FrontRequest({
    required this.method,
    required this.path,
    this.query = '',
    Map<String, String> headers = const {},
    Stream<List<int>>? body,
    required this.client,
  }) : headers = {for (final MapEntry(:key, :value) in headers.entries) key.toLowerCase(): value},
       body = body ?? const Stream.empty();

  /// The method, upper-case.
  final String method;

  /// The path, from its leading `/`.
  final String path;

  /// The query as it was sent, without its `?`, or ''.
  final String query;

  /// The headers, by lower-case name.
  final Map<String, String> headers;

  /// The body.
  final Stream<List<int>> body;

  /// The client's address, as the front door trusts it: the proxy's header behind a proxy,
  /// the connection's address otherwise (revali's `TrustedProxy`, set by the app).
  final String client;

  /// The length the client gave, or null when it gave none or one that is not a length.
  int? get contentLength => switch (int.tryParse(headers['content-length'] ?? '')) {
    final n? when n >= 0 => n,
    _ => null,
  };

  /// The token of `Authorization: Bearer <token>`, or null.
  String? get bearer =>
      switch (RegExp(r'^Bearer (\S+)$').firstMatch(headers['authorization'] ?? '')) {
        final m? => m[1],
        _ => null,
      };
}

/// What the front door answers: a status, headers by lower-case name, and a body of [length]
/// bytes, or of a length not known.
final class Answer {
  /// An answer of [status], with [headers] and [body], which is read once.
  const Answer(this.status, {this.headers = const {}, Stream<List<int>>? body, this.length})
    : _stream = body,
      _bytes = null;

  /// An answer of [status] whose body is [bytes]: one that may be answered any number of
  /// times, so a refusal is made once and kept. Rejected: a stream of them, which a second
  /// listener is refused.
  Answer.bytes(this.status, List<int> bytes, {this.headers = const {}})
    : _bytes = bytes,
      _stream = null,
      length = bytes.length;

  /// [json], encoded, answered with [status].
  Answer.json(int status, Object? json, {Map<String, String> headers = const {}})
    : this.bytes(
        status,
        utf8.encode(jsonEncode(json)),
        headers: {'content-type': 'application/json', ...headers},
      );

  /// A refusal of [status], in zonai's error envelope (`{"error": {"code", "message"}}`), so
  /// a client reads the front door's refusals as it reads zonai's (`ZonaiRefusals`).
  Answer.refusal(int status, String code, String message)
    : this.json(status, {
        'error': {'code': code, 'message': message},
      });

  /// What a path nobody serves is answered, and bytes a caller may not reach: one answer, so
  /// nobody learns from it which exist.
  static final notFound = Answer.refusal(404, 'not_found', 'nothing is here');

  /// The status.
  final int status;

  /// The headers, by lower-case name.
  final Map<String, String> headers;

  final Stream<List<int>>? _stream;
  final List<int>? _bytes;

  /// The body, or null for none.
  Stream<List<int>>? get body => switch (_bytes) {
    final bytes? => Stream.value(bytes),
    null => _stream,
  };

  /// The body's length in bytes, or null when it is not known.
  final int? length;
}
