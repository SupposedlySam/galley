import 'dart:convert';
import 'dart:io';

import 'package:galley_cli/src/port_holder.dart';
import 'package:galley_core/galley_core.dart';
import 'package:test/test.dart';

void main() {
  /// A server on a free loopback port answering [path] with [status] and [body], and anything
  /// else 404: a Galley is named only by what it says at [ReleaseSaid.path].
  Future<int> answering(String path, int status, String body) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) {
      final ours = request.uri.path == path;
      request.response
        ..statusCode = ours ? status : 404
        ..write(ours ? body : 'not here');
      request.response.close();
    });
    return server.port;
  }

  test('a free port is held by nothing', () async {
    final probe = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = probe.port;
    await probe.close();
    expect(await portHolder(port), isNull);
  });

  test('every kind of holder is said, and none is taken for a free port', () async {
    final galley = await answering(ReleaseSaid.path, 200, jsonEncode({'galley': '0.5.25'}));
    final elsewhere = await answering('/about', 200, jsonEncode({'galley': '0.5.25'}));
    final page = await answering(ReleaseSaid.path, 200, '<html>a page</html>');
    final refusing = await answering(ReleaseSaid.path, 500, jsonEncode({'galley': '0.5.25'}));
    // Takes connections and says nothing: no HTTP at all.
    final mute = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(mute.close);
    mute.listen((socket) => socket.destroy());

    expect(
      {
        for (final (name, port) in [
          ('galley', galley),
          ('elsewhere', elsewhere),
          ('page', page),
          ('refusing', refusing),
          ('mute', mute.port),
        ])
          name: await portHolder(port),
      },
      {
        'galley': 'Galley 0.5.25 answers there: a `galley host` or Galley server still running',
        'elsewhere': 'something that is not a Galley server answers there',
        'page': 'something that is not a Galley server answers there',
        'refusing': 'something that is not a Galley server answers there',
        'mute': 'something that is not a Galley server holds it',
      },
    );
  });
}
