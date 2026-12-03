import 'dart:convert';
import 'dart:io';

import 'package:galley_core/galley_core.dart' show ReleaseSaid;

/// What holds loopback [port], said for a refusal, or null when nothing does and a server can
/// listen there.
///
/// Observed on the first adopter: a `galley host` stopped by killing its launcher left its
/// server running, still serving an older release on the port. The next `galley host` built
/// and started zonai, and failed on zonai's own words about another `zonai serve` running, with
/// nothing about the port. When zonai does start, it is worse: the door's readiness is asked at
/// the port, and with this check left out a test's holder answered it, so `galley host`
/// announced itself there before its door died of the taken port.
///
/// A Galley server says its release ([ReleaseSaid]), the front door and `galley serve` alike,
/// so one is named with it: the person can tell their own stale server from something else on
/// the port. Rejected: saying "in use" alone, which is what the operating system already says,
/// and does not say which of the person's servers to stop.
///
/// Asked before anything starts. What it cannot see: a server that takes the port in the
/// instant after it is asked. That one still fails to listen, and is reported as it was.
Future<String?> portHolder(int port) async {
  try {
    final probe = await ServerSocket.bind(InternetAddress.loopbackIPv4, port);
    await probe.close();
    return null;
  } on SocketException {
    // Taken: asked what it is below.
  }
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 2);
  try {
    final request = await client.getUrl(Uri.parse('http://127.0.0.1:$port${ReleaseSaid.path}'));
    final response = await request.close().timeout(const Duration(seconds: 2));
    final body = await utf8.decodeStream(response).timeout(const Duration(seconds: 2));
    if (response.statusCode == 200) {
      if (ReleaseSaid.of(_json(body)) case final version?) {
        return 'Galley $version answers there: a `galley host` or Galley server still running';
      }
    }
    return 'something that is not a Galley server answers there';
  } on Object {
    // A connection refused or a timeout: not a Galley server, and the port is still taken.
    // Never "free" (an unknown is not an answer).
    return 'something that is not a Galley server holds it';
  } finally {
    client.close(force: true);
  }
}

/// [body] decoded, or null when it is not JSON: a page that answers is still an answer.
Object? _json(String body) {
  try {
    return jsonDecode(body);
  } on FormatException {
    return null;
  }
}
