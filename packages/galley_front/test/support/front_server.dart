import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

// galley_zonai's, by its path: one way to serve Galley's zonai, not two (its doc says why).
import '../../../galley_zonai/test/support/build_lock.dart';
import '../../../galley_zonai/test/support/zonai_server.dart';

/// The front door, built and served as it ships (`revali build`, then the server it
/// generates), in front of a [ZonaiServer], on a free port of this machine: its volume and
/// its canvas in a directory of its own, and its mail relay zonai's sink.
///
/// Built here, so `dart test` alone serves what the sources say.
final class FrontServer {
  FrontServer._(this._process, this._volume, this.url, this._log);

  final Process _process;
  final Directory _volume;
  final StringBuffer _log;

  /// The door's address, with no trailing slash: the origin it grants.
  final Uri url;

  /// Where its canvas is built.
  String get canvas => p.join(_volume.path, 'web');

  /// Everything the door has printed, for a failure to show.
  String get log => _log.toString();

  /// Builds the door and serves it in front of [zonai], with [page] as its canvas's
  /// `index.html`.
  static Future<FrontServer> start(ZonaiServer zonai, {required String page}) =>
      whileBuilding(Directory.current.path, () => _start(zonai, page: page));

  static Future<FrontServer> _start(ZonaiServer zonai, {required String page}) async {
    final built = await Process.run(Platform.resolvedExecutable, ['run', 'revali', 'build']);
    if (built.exitCode != 0) {
      throw StateError('revali build failed:\n${built.stdout}\n${built.stderr}');
    }
    final volume = await Directory.systemTemp.createTemp('galley_front_');
    File(p.join(volume.path, 'web', 'index.html'))
      ..createSync(recursive: true)
      ..writeAsStringSync(page);
    final port = await _freePort();
    final url = Uri.parse('http://127.0.0.1:$port');
    final process = await Process.start(
      Platform.resolvedExecutable,
      ['run', '.revali/server/server.dart'],
      environment: {
        ...Platform.environment,
        'GALLEY_HTTP': '127.0.0.1:$port',
        'GALLEY_ZONAI': '${zonai.url}',
        'GALLEY_DATA': volume.path,
        'GALLEY_CANVAS': p.join(volume.path, 'web'),
        'GALLEY_URL': '$url',
        'GALLEY_SMTP_HOST': '127.0.0.1',
        'GALLEY_SMTP_PORT': '${zonai.sink.port}',
        'GALLEY_MAIL_FROM': 'galley@example.com',
      },
    );
    final log = StringBuffer();
    for (final out in [process.stdout, process.stderr]) {
      out.transform(utf8.decoder).listen(log.write);
    }
    final server = FrontServer._(process, volume, url, log);
    await server._live(process.exitCode);
    return server;
  }

  /// Stops the door and removes its volume.
  Future<void> stop() async {
    _process.kill();
    await _process.exitCode.timeout(
      const Duration(seconds: 10),
      onTimeout: () {
        _process.kill(ProcessSignal.sigkill);
        return _process.exitCode;
      },
    );
    await _volume.delete(recursive: true);
  }

  Future<void> _live(Future<int> exited) async {
    final client = HttpClient();
    var gone = false;
    unawaited(exited.then((_) => gone = true));
    try {
      final deadline = DateTime.now().add(const Duration(seconds: 60));
      while (DateTime.now().isBefore(deadline)) {
        if (gone) throw StateError('the front door exited before it answered:\n$log');
        try {
          final response = await (await client.getUrl(url.resolve('/healthz'))).close();
          await response.drain<void>();
          if (response.statusCode == 200) return;
        } on SocketException {
          // Not listening yet.
        }
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
      throw StateError('the front door did not answer /healthz in 60 seconds:\n$log');
    } finally {
      client.close();
    }
  }

  static Future<int> _freePort() async {
    final probe = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = probe.port;
    await probe.close();
    return port;
  }
}
