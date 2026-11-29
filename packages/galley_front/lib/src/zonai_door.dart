import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:galley_server/galley_server.dart' show SignIn;
import 'package:http/http.dart' as http;

import 'exchange.dart';
import 'zonai_passage.dart';

/// The door to zonai: a request [ZonaiPassage] admits is sent on to zonai, on loopback, and
/// zonai's answer is sent back. Nothing else of the request goes, and nothing else of the
/// answer comes back.
///
/// - **Headers**: only `authorization`, `content-type` and `accept` go. The client's cookies
///   and forwarding headers never do: `X-Forwarded-For` is set to the one client the door
///   trusts ([FrontRequest.client]), alone, because zonai counts its rate limits by the
///   rightmost address of it (galley_zonai's `trustedProxy`). Rejected: appending to what the
///   client sent, which would let a client pick the address it is counted as. Only
///   `content-type` and `retry-after` come back; the door sets CORS itself, as zonai answers
///   `access-control-allow-origin: *` to every origin (measured on zonai 0.16.1).
/// - **Bodies** are read whole, up to [maxBody], before zonai is asked: Galley's are JSON, a
///   round's push the largest, and a body over the cap is refused 413 by the door, not half
///   carried to zonai, which frames each request to its workers in at most 16 MiB
///   (zonai_schema 0.10.0, `IpcCodec.maxPayloadBytes`).
/// - **A declined sign-up** is answered as a code sent. zonai answers a request for a code to
///   an email nobody invited 403 with Galley's reason ([SignIn.declined]), and the code it
///   mails an invited email 200 `{"data":null}` (both measured on zonai 0.16.1). Told apart,
///   anyone could learn who is invited by asking. Galley's clients read both alike already
///   (galley_server's `ZonaiAuth`); this is the same answer for whatever else asks.
final class ZonaiDoor {
  /// The door to zonai at [zonai], reached through [client].
  ZonaiDoor(this._client, this._zonai, {this.timeout = const Duration(seconds: 30)});

  final http.Client _client;
  final Uri _zonai;

  /// How long zonai is waited for before the door answers 504.
  final Duration timeout;

  /// The largest body the door carries to zonai: half of zonai's frame, so the envelope it
  /// is framed in always fits.
  static const maxBody = 8 * 1024 * 1024;

  static const _sent = ['authorization', 'content-type', 'accept'];
  static const _returned = ['content-type', 'retry-after'];

  /// What zonai answers to [request], if it passes.
  Future<Answer> pass(FrontRequest request) async {
    if (!ZonaiPassage.admits(request.method, request.path)) return Answer.notFound;
    if ((request.contentLength ?? 0) > maxBody) return _tooLarge;
    final body = await readUpTo(request.body, maxBody);
    if (body == null) return _tooLarge;
    if (!ZonaiPassage.admitsSignIn(request.path, body)) {
      return Answer.refusal(400, 'not_offered', 'Galley signs in only by a code it mails');
    }
    final upstream =
        http.Request(request.method, _zonai.replace(path: request.path, query: _query(request)))
          ..headers.addAll({..._only(request.headers, _sent), 'x-forwarded-for': request.client})
          ..bodyBytes = body;
    final http.StreamedResponse response;
    try {
      response = await _client.send(upstream).timeout(timeout);
    } on TimeoutException {
      return Answer.refusal(504, 'zonai_timeout', 'the server did not answer in time');
    } on http.ClientException {
      return Answer.refusal(502, 'zonai_unreachable', 'the server could not be reached');
    }
    final headers = _only(response.headers, _returned);
    if (request.path == '/auth') return _masked(response, headers);
    return Answer(
      response.statusCode,
      headers: headers,
      body: response.stream,
      length: response.contentLength,
    );
  }

  static final _tooLarge = Answer.refusal(413, 'too_large', 'the body is over 8 MiB');

  /// What is wrong with zonai, or null when it is ready: its own `/readyz`, which answers 200
  /// once its workers serve (measured on zonai 0.16.1).
  Future<String?> problem() async {
    try {
      final response = await _client
          .get(_zonai.replace(path: '/readyz'))
          .timeout(const Duration(seconds: 5));
      return response.statusCode == 200 ? null : 'zonai is not ready (${response.statusCode})';
    } on TimeoutException {
      return 'zonai did not answer in time';
    } on http.ClientException catch (e) {
      return 'zonai could not be reached (${e.message})';
    }
  }

  /// The bytes of [body], or null once they pass [max].
  static Future<Uint8List?> readUpTo(Stream<List<int>> body, int max) async {
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in body) {
      if (bytes.length + chunk.length > max) return null;
      bytes.add(chunk);
    }
    return bytes.takeBytes();
  }

  static Map<String, String> _only(Map<String, String> headers, List<String> names) => {
    for (final name in names) name: ?headers[name],
  };

  static String? _query(FrontRequest request) => request.query.isEmpty ? null : request.query;

  static Future<Answer> _masked(http.StreamedResponse response, Map<String, String> headers) async {
    final bytes = await response.stream.toBytes();
    if (response.statusCode == 403 && _declined(bytes)) return Answer.json(200, {'data': null});
    return Answer.bytes(response.statusCode, bytes, headers: headers);
  }

  static bool _declined(List<int> bytes) {
    try {
      return switch (jsonDecode(utf8.decode(bytes))) {
        {'error': SignIn.declined} => true,
        _ => false,
      };
    } on FormatException {
      return false;
    }
  }
}
