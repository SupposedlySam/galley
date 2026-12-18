import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:galley_core/galley_core.dart';
import 'package:galley_server/mail_sink.dart';

import 'modes.dart';
import 'pinned.dart';
import 'port_holder.dart';
import 'server_source.dart';

// A Galley server on this machine (docs/DESIGN.md D19): galley_zonai served by the pinned
// zonai, behind the front door, both built from the source this CLI was resolved with
// (server_source.dart). It is for checking a galley against a server and for working on the
// server, and it is what the CLI's server tests start. It is not hosting: it listens on
// loopback only, and its sign-in codes are written to a directory, not mailed, unless the
// operator's relay is given.

/// Where a galley keeps what it must not lose, from [environment]: `galley` under the
/// platform's user data directory. Null when it cannot be told.
///
/// `~/Library/Application Support` on macOS, `%APPDATA%` on Windows, and `$XDG_DATA_HOME`,
/// else `~/.local/share`, elsewhere (the XDG base directory specification). Rejected: the
/// cache directory ([cacheDirectory]), which a user, or the system, may empty. A server's data
/// is its galleys, and nothing is erased (DESIGN principles).
String? dataDirectory(Map<String, String> environment, {String? os}) {
  String? set(String name) => switch (environment[name]) {
    final v? when v.isNotEmpty => v,
    _ => null,
  };
  final home = set('HOME');
  final platform = switch (os ?? Platform.operatingSystem) {
    'macos' => home == null ? null : '$home/Library/Application Support',
    'windows' => set('APPDATA'),
    _ => set('XDG_DATA_HOME') ?? (home == null ? null : '$home/.local/share'),
  };
  return platform == null ? null : '$platform/galley';
}

/// A running Galley server, started by [LocalServer.start]: zonai, and the front door in
/// front of it.
final class LocalServer {
  LocalServer._(this.url, this.data, this._zonai, this._front, this._sink, this.exitCode);

  /// Where it answers: the front door, on loopback, at the port it was started on. zonai
  /// listens on a port of its own, which nothing is told.
  final Uri url;

  /// Its data directory: zonai's in `zonai/`, the rounds' bytes in `files/`, the sign-in
  /// codes in `otp/`, and the secrets zonai signs with in `secrets.json`.
  final String data;

  /// Where a sign-in code is written, as `<otpDirectory>/<email>`, when no relay is given.
  String get otpDirectory => '$data/otp';

  /// Whether a sign-in code is written to [otpDirectory]: not when the operator's relay mails
  /// it, nor behind Cloudflare Access, where none is sent.
  bool get writesCodes => _sink != null;

  final _Running _zonai, _front;
  final MailSink? _sink;

  /// Completes with an exit code when zonai or the front door stops, for any reason: the
  /// server is the two of them, and is not one without the other.
  final Future<int> exitCode;

  /// Starts the server, with its front door on [port] (a free one when 0) and its data in
  /// [data], building it into [cache] when it is not there yet ([GalleySource.build], which
  /// [say] is told of). [log] gets each line zonai or the door writes, saying which. [canvas],
  /// a built canvas, is served at `/`, from the same origin as the API (DESIGN D15); without
  /// one, `/` serves the empty `public` in [data].
  ///
  /// Both run with [inherited] (this process's environment unless given) and [environment]
  /// over it: an operator's settings (DESIGN D18), as GALLEY_OWNERS or GALLEY_SMTP_HOST, which
  /// a hosted server reads by the same names, so a test of one here tests the other. With no
  /// GALLEY_SMTP_HOST, mail goes to a relay of this process's own, which writes each code to
  /// [otpDirectory]. Behind Cloudflare Access (GALLEY_ACCESS_TEAM, DESIGN D51) nobody is mailed
  /// a code: the front door catches zonai's mail itself, on a free port given as
  /// GALLEY_ACCESS_MAIL_PORT unless one was, and neither relay is set, as the door refuses one
  /// there. GALLEY_URL is the door's loopback address unless one is given: behind a tunnel, it
  /// is the address reviewers open.
  ///
  /// Each of those is decided from the very map the two run with, and they inherit nothing
  /// else. Observed in 0.8.1 (issue #11): the decision read [environment] alone while the
  /// programs also inherited this process's, so GALLEY_ACCESS_TEAM exported in the shell
  /// reached the door beside the relay that was set for want of it, and the door refused to
  /// start. Rejected: reading only [environment], and inheriting nothing, since zonai needs a
  /// PATH and a HOME, and an operator who exported a setting meant it.
  ///
  /// Throws [Refused] saying why it could not.
  static Future<LocalServer> start({
    required String data,
    required ArchiveCache cache,
    int port = 8090,
    String? canvas,
    Map<String, String> environment = const {},
    Map<String, String>? inherited,
    void Function(String line)? log,
    void Function(String line)? say,
  }) async {
    // First: the build takes minutes, and a port another server holds answers the door's
    // readiness in its place ([portHolder] says what was observed).
    if (port != 0) {
      if (await portHolder(port) case final holder?) {
        throw Refused.environment(
          'port $port is taken: $holder. Stop it, or give another --port (0 picks a free one)',
        );
      }
    }
    final build = await GalleySource.resolve().build(cache, say: say);

    Directory(data).createSync(recursive: true);
    setMode(data, 0x1c0); // 0o700: its galleys' marks, and its users' emails.
    for (final dir in ['otp', 'public', 'zonai']) {
      Directory('$data/$dir').createSync(recursive: true);
    }
    setMode('$data/otp', 0x1c0);
    final secrets = _secretsOf(data);

    final settings = {...inherited ?? Platform.environment, ...environment};
    bool given(String name) => (settings[name] ?? '').trim().isNotEmpty;
    final behindAccess = given('GALLEY_ACCESS_TEAM');
    final sink = given('GALLEY_SMTP_HOST') || behindAccess ? null : await MailSink.start();
    sink?.arrived.listen((mail) => _writeCode('$data/otp', mail, log));
    final front = Uri.parse('http://127.0.0.1:${port == 0 ? await _freePort() : port}');
    final operator = {
      ...settings,
      // Its own address unless the operator's is given, so a link it mails and the origin it
      // grants are where it answers.
      if (!given('GALLEY_URL')) 'GALLEY_URL': '$front',
      if (sink != null) ...{
        'GALLEY_SMTP_HOST': '127.0.0.1',
        'GALLEY_SMTP_PORT': '${sink.port}',
        // `.invalid` is reserved (RFC 2606): nothing is ever mailed from it, or to it.
        'GALLEY_MAIL_FROM': 'galley@galley.invalid',
      },
      if (behindAccess && !given('GALLEY_ACCESS_MAIL_PORT'))
        'GALLEY_ACCESS_MAIL_PORT': '${await _freePort()}',
    };

    final zonaiAt = await _freePort();
    _home('$data/zonai', build, zonaiAt);
    final zonai = await _Running.start(
      'zonai',
      build.program,
      ['serve', '--release'],
      workingDirectory: '$data/zonai',
      environment: {...operator, 'JWT_SECRET': secrets.jwt, 'PASSWORD_SECRET': secrets.password},
      log: log,
    );
    final zonaiUrl = Uri.parse('http://127.0.0.1:$zonaiAt');
    _Running? door;
    Future<void> stopAll() async {
      await door?.stop();
      await zonai.stop();
      await sink?.close();
    }

    try {
      await zonai.answers(zonaiUrl.resolve('/health'));
      door = await _Running.start(
        'front door',
        build.front,
        const [],
        environment: {
          ...operator,
          'GALLEY_HTTP': '127.0.0.1:${front.port}',
          'GALLEY_ZONAI': '$zonaiUrl',
          'GALLEY_DATA': data,
          'GALLEY_CANVAS': canvas ?? '$data/public',
        },
        log: log,
      );
      // Ready, not only live: the door says so once zonai answers it (`/readyz`).
      await door.answers(front.resolve('/readyz'));
    } on Object {
      await stopAll();
      rethrow;
    }
    return LocalServer._(
      front,
      data,
      zonai,
      door,
      sink,
      Future.any([zonai.exitCode, door.exitCode]),
    );
  }

  /// Stops the front door, then zonai, and the relay of its own.
  Future<void> close() async {
    await _front.stop();
    await _zonai.stop();
    await _sink?.close();
  }
}

/// Sets up [home] as the directory zonai starts in, serving [build] on loopback at [port].
///
/// zonai reads `zonai.yml` from the directory it starts in before `zonai.yaml`, and its data
/// directory is set only there (zonai 0.16.1, `Settings.load`), and finds its compiled rules
/// and hooks there too (`.zonai/executables`). So [home] holds a `zonai.yml`, which is the
/// build's `zonai.yaml` with a host, a port and its data, and links to the build's rules,
/// hooks, migrations and mail template. Made again on every start: a new build is another
/// directory, and the links must name it. Its data, `data/`, is never touched.
void _home(String home, ServerBuild build, int port) {
  for (final part in ['.zonai/executables', '.zonai/migrations', 'lib']) {
    final link = Link('$home/$part');
    if (link.existsSync()) link.deleteSync();
    link.createSync('${build.zonai}/$part', recursive: true);
  }
  File('$home/zonai.yml').writeAsStringSync(
    '${File('${build.zonai}/zonai.yaml').readAsStringSync()}\n'
    'host: 127.0.0.1\nport: $port\ndataPath: data\n',
  );
}

/// The secrets zonai signs its tokens and hashes with, which [data] keeps: made on the first
/// start, readable by its owner only, and the same on every start, so a session signed in
/// before a restart is still one after it.
({String jwt, String password}) _secretsOf(String data) {
  final file = File('$data/secrets.json');
  if (file.existsSync()) {
    final j = jsonDecode(file.readAsStringSync()) as Map;
    return (jwt: j['JWT_SECRET'] as String, password: j['PASSWORD_SECRET'] as String);
  }
  final made = (jwt: _secret(), password: _secret());
  file.writeAsStringSync(jsonEncode({'JWT_SECRET': made.jwt, 'PASSWORD_SECRET': made.password}));
  setMode(file.path, 0x180); // 0o600
  return made;
}

/// Writes [mail]'s code to [dir]`/<address>`, readable by its owner only. A mail with no code
/// in Galley's template, or to an address that is not one file's name, is logged and not
/// written: a code of nothing is not a code.
void _writeCode(String dir, Mail mail, void Function(String)? log) {
  final to = mail.to.trim().toLowerCase();
  if (to.isEmpty || to.contains('/') || to.contains(r'\') || to.startsWith('.')) {
    log?.call('galley host: a mail to "${mail.to}" was not written: not an address');
    return;
  }
  final String code;
  try {
    code = mail.code;
  } on StateError catch (e) {
    log?.call('galley host: ${e.message}');
    return;
  }
  // Written beside it, then renamed: a reader never finds half a code.
  final partial = File('$dir/.$to.partial')..writeAsStringSync(code);
  setMode(partial.path, 0x180);
  partial.renameSync('$dir/$to');
}

/// One program of the server, running.
final class _Running {
  _Running._(this.name, this._process, this._tail);

  final String name;
  final Process _process;
  final List<String> _tail;

  Future<int> get exitCode => _process.exitCode;

  static Future<_Running> start(
    String name,
    String program,
    List<String> args, {
    String? workingDirectory,
    required Map<String, String> environment,
    void Function(String)? log,
  }) async {
    final process = await Process.start(
      program,
      args,
      workingDirectory: workingDirectory,
      environment: environment,
      includeParentEnvironment: false,
    );
    final tail = <String>[];
    for (final stream in [process.stdout, process.stderr]) {
      stream.transform(utf8.decoder).transform(const LineSplitter()).listen((line) {
        tail.add(line);
        if (tail.length > 20) tail.removeAt(0);
        log?.call('$name: $line');
      });
    }
    return _Running._(name, process, tail);
  }

  /// Waits until [url] answers 200, for 60 seconds; throws [Refused] with what it said when it
  /// stops first or never does.
  Future<void> answers(Uri url) async {
    var gone = false;
    unawaited(exitCode.then((_) => gone = true));
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 1);
    try {
      final deadline = DateTime.now().add(const Duration(seconds: 60));
      while (!gone && DateTime.now().isBefore(deadline)) {
        try {
          final response = await (await client.getUrl(url)).close();
          await response.drain<void>();
          if (response.statusCode == 200) return;
        } on IOException {
          // Not listening yet.
        }
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
    } finally {
      client.close(force: true);
    }
    throw Refused.environment(
      '$name ${gone ? 'stopped before it answered' : 'did not answer $url in 60 seconds'}. '
      'It said:\n  ${_tail.join('\n  ')}',
    );
  }

  Future<void> stop() async {
    _process.kill();
    await exitCode.timeout(
      const Duration(seconds: 10),
      onTimeout: () {
        _process.kill(ProcessSignal.sigkill);
        return exitCode;
      },
    );
  }
}

String _secret() {
  final r = Random.secure();
  return base64Url.encode([for (var i = 0; i < 36; i++) r.nextInt(256)]);
}

Future<int> _freePort() async {
  final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final port = socket.port;
  await socket.close();
  return port;
}
