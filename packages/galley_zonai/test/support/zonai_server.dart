import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:galley_server/mail_sink.dart';

import 'build_lock.dart';

/// Galley's zonai project, compiled and served as it ships, on a free port of this machine,
/// with its data in a directory of its own and its mail sent to a [MailSink].
///
/// The server's tables, rules and hooks can only be tested served: the rules run in zonai's
/// workers, and what zonai does with a rule's answer (a scope applied to a single read, a
/// batch checked before it writes) is zonai's. Rejected: calling the rule classes in a
/// test, which would test the classes and not what a reader is shown.
///
/// zonai reads `zonai.yml` or `zonai.yaml` from the directory it starts in before it reads
/// `--config` (zonai 0.16.1, `Settings.load`), and its compiled workers are found from there
/// too (`.zonai/executables`). So the server starts in a directory of its own, holding links
/// to the package's sources and workers and a `zonai.yml` that is the package's plus a data
/// directory, host and port. The package's own `.zonai/data` is never touched.
///
/// zonai is the `ZONAI` environment variable or `zonai` on the PATH. Its absence fails the
/// test loudly: a server test that skips when it has no server passes on every machine
/// that cannot run it.
final class ZonaiServer {
  ZonaiServer._(this._process, this._home, this.url, this.sink, this._log);

  final Process _process;
  final Directory _home;
  final StringBuffer _log;

  /// The server's address, with no trailing slash.
  final Uri url;

  /// Where its mail goes.
  final MailSink sink;

  /// Everything the server has printed, for a failure to show.
  String get log => _log.toString();

  /// Compiles the package and serves it, with [owners] as `GALLEY_OWNERS`.
  ///
  /// The package is the directory the tests run in, or [project] when they are another
  /// package's: galley_front's served test serves this project behind its door, importing
  /// this file by its path. Rejected: a copy of it there, which would drift from this one;
  /// and moving it to `lib/`, which is the zonai project's, compiled into its workers.
  static Future<ZonaiServer> start({required List<String> owners, String? project}) {
    final package = Directory(project ?? Directory.current.path).absolute;
    return whileBuilding(package.path, () => _start(package, owners));
  }

  static Future<ZonaiServer> _start(Directory package, List<String> owners) async {
    if (!File('${package.path}/zonai.yaml').existsSync()) {
      throw StateError('${package.path} is not galley_zonai: it has no zonai.yaml');
    }
    final zonai = _zonai();
    final sdk = _dartSdk();
    final tools = {...Platform.environment, 'DART_SDK': sdk};

    // Compiled here, so `dart test` alone serves what the sources say; `--release` below then
    // refuses a worker older than its sources instead of serving it.
    final compiled = await Process.run(
      zonai,
      ['compile'],
      workingDirectory: package.path,
      environment: tools,
    );
    if (compiled.exitCode != 0) {
      throw StateError('zonai compile failed:\n${compiled.stdout}\n${compiled.stderr}');
    }

    final home = await Directory.systemTemp.createTemp('galley_zonai_');
    for (final name in ['lib', 'pubspec.yaml', 'pubspec.lock', '.dart_tool']) {
      await Link('${home.path}/$name').create('${package.path}/$name');
    }
    for (final name in ['executables', 'migrations']) {
      await Link('${home.path}/.zonai/$name')
          .create('${package.path}/.zonai/$name', recursive: true);
    }
    final port = await _freePort();
    await File('${home.path}/zonai.yml').writeAsString(
      '${File('${package.path}/zonai.yaml').readAsStringSync()}\n'
      'host: 127.0.0.1\nport: $port\ndataPath: data\n',
    );

    final sink = await MailSink.start();
    final process = await Process.start(
      zonai,
      ['serve', '--release'],
      workingDirectory: home.path,
      environment: {
        ...tools,
        // Random, as a deployment's are: zonai refuses an empty or a weak secret.
        'JWT_SECRET': _secret(),
        'PASSWORD_SECRET': _secret(),
        'GALLEY_URL': 'http://127.0.0.1:$port',
        'GALLEY_SMTP_HOST': '127.0.0.1',
        'GALLEY_SMTP_PORT': '${sink.port}',
        'GALLEY_MAIL_FROM': 'galley@example.com',
        'GALLEY_OWNERS': owners.join(','),
      },
    );
    final log = StringBuffer();
    for (final out in [process.stdout, process.stderr]) {
      out.transform(utf8.decoder).listen(log.write);
    }
    final url = Uri.parse('http://127.0.0.1:$port');
    final server = ZonaiServer._(process, home, url, sink, log);
    await server._healthy(process.exitCode);
    return server;
  }

  /// Stops the server and the sink, and removes the server's directory: its data, and the
  /// links, never what they point to.
  Future<void> stop() async {
    _process.kill();
    await _process.exitCode.timeout(
      const Duration(seconds: 10),
      onTimeout: () {
        _process.kill(ProcessSignal.sigkill);
        return _process.exitCode;
      },
    );
    await sink.close();
    // Recursive deletion follows no link (`Directory.delete`): the package stays as it is.
    await _home.delete(recursive: true);
  }

  Future<void> _healthy(Future<int> exited) async {
    final client = HttpClient();
    var gone = false;
    unawaited(exited.then((_) => gone = true));
    try {
      final deadline = DateTime.now().add(const Duration(seconds: 60));
      while (DateTime.now().isBefore(deadline)) {
        if (gone) throw StateError('zonai serve exited before it answered:\n$log');
        try {
          final response = await (await client.getUrl(url.resolve('/health'))).close();
          await response.drain<void>();
          if (response.statusCode == 200) return;
        } on SocketException {
          // Not listening yet.
        }
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
      throw StateError('zonai serve did not answer /health in 60 seconds:\n$log');
    } finally {
      client.close();
    }
  }

  static String _zonai() {
    if (Platform.environment['ZONAI'] case final path? when path.isNotEmpty) {
      if (!File(path).existsSync()) throw StateError('ZONAI is $path, which is not there');
      return path;
    }
    final found = Process.runSync('which', ['zonai']);
    if (found.exitCode == 0) return (found.stdout as String).trim();
    throw StateError(
      'zonai is not on the PATH and ZONAI is not set: these tests serve Galley with zonai '
      '(the release zonai.yaml names), and cannot be run without it',
    );
  }

  /// The SDK running this test, unless `DART_SDK` names one: zonai compiles the workers with
  /// it, and a worker built by another SDK is refused.
  static String _dartSdk() => switch (Platform.environment['DART_SDK']) {
    final sdk? when sdk.isNotEmpty => sdk,
    _ => File(Platform.resolvedExecutable).parent.parent.path,
  };

  static Future<int> _freePort() async {
    final probe = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = probe.port;
    await probe.close();
    return port;
  }

  static String _secret() {
    final random = Random.secure();
    return base64Url.encode([for (var i = 0; i < 36; i++) random.nextInt(256)]);
  }
}
