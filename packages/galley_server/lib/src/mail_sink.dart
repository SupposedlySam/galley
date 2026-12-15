import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// A mail relay on this machine that takes every message and keeps it: where a server that is
/// not hosted mails its sign-in codes.
///
/// Plain SMTP, as a local catcher speaks it, which zonai sends to only because the relay is
/// on this machine (`EmailConfig.allowInsecure`, which galley_zonai's `AppConfig` sets for a
/// local relay alone). It offers no extension, so the sender never tries STARTTLS or a login.
///
/// Only loopback: a relay that took mail from the network would be anyone's to fill.
final class MailSink {
  MailSink._(this._server, this._keep) {
    _server.listen(_serve);
  }

  /// A sink on [port] of this machine's loopback, a free one when 0.
  ///
  /// Unless [keep], no message is kept once it is told to [arrived]: a front door that takes
  /// every sign-in's code for as long as it runs (docs/DESIGN.md D51) would otherwise hold
  /// them all. [messages], [next] and [countTo] then see none.
  static Future<MailSink> start({int port = 0, bool keep = true}) async =>
      MailSink._(await ServerSocket.bind(InternetAddress.loopbackIPv4, port), keep);

  final bool _keep;

  final ServerSocket _server;
  final _messages = <Mail>[];
  final _arrived = StreamController<Mail>.broadcast();

  /// The port it takes mail on.
  int get port => _server.port;

  /// Every message taken so far, oldest first.
  List<Mail> get messages => List.unmodifiable(_messages);

  /// Each message as it is taken, from when it is listened to.
  Stream<Mail> get arrived => _arrived.stream;

  /// The next message to [address] after the [seen] already taken, waited for up to
  /// [within]. A message that never comes is a failure naming the address, never a code of
  /// nothing.
  ///
  /// [seen] counts every message, to any address, as [messages] does. Checking those taken
  /// and then listening leaves no gap for one to arrive in: both run before this returns.
  Future<Mail> next(
    String address, {
    required int seen,
    Duration within = const Duration(seconds: 20),
  }) {
    final earlier = _messages.skip(seen).where((m) => m.to == address);
    if (earlier.isNotEmpty) return Future.value(earlier.first);
    return _arrived.stream
        .firstWhere((m) => m.to == address)
        .timeout(within, onTimeout: () => throw TimeoutException('no mail to $address in $within'));
  }

  /// How many messages to [address] have been taken.
  int countTo(String address) => _messages.where((m) => m.to == address).length;

  /// Stops taking mail.
  Future<void> close() async {
    await _server.close();
    await _arrived.close();
  }

  void _serve(Socket socket) {
    socket.write('220 sink\r\n');
    var inData = false;
    final lines = <String>[];
    socket.cast<List<int>>().transform(utf8.decoder).transform(const LineSplitter()).listen((line) {
      if (inData) {
        if (line != '.') {
          // A leading dot is doubled on the wire (RFC 5321 4.5.2).
          lines.add(line.startsWith('..') ? line.substring(1) : line);
          return;
        }
        inData = false;
        final mail = Mail._parse(lines);
        lines.clear();
        if (_keep) _messages.add(mail);
        _arrived.add(mail);
        socket.write('250 ok\r\n');
        return;
      }
      switch (line.split(' ').first.toUpperCase()) {
        case 'EHLO' || 'HELO':
          socket.write('250 sink\r\n');
        case 'DATA':
          inData = true;
          socket.write('354 go\r\n');
        case 'QUIT':
          socket.write('221 bye\r\n');
          socket.close();
        default:
          socket.write('250 ok\r\n');
      }
    }, onError: (_) => socket.destroy());
  }
}

/// A message as the sink took it.
final class Mail {
  Mail._(this.headers, this.body);

  factory Mail._parse(List<String> lines) {
    final blank = lines.indexOf('');
    final head = blank < 0 ? lines : lines.sublist(0, blank);
    final rest = blank < 0 ? const <String>[] : lines.sublist(blank + 1);
    final headers = <String, String>{
      for (final h in head)
        if (h.indexOf(':') case final i when i > 0)
          h.substring(0, i).trim().toLowerCase(): h.substring(i + 1).trim(),
    };
    final body = headers['content-transfer-encoding']?.toLowerCase() == 'base64'
        ? utf8.decode(base64.decode(rest.join()))
        : rest.join('\n');
    return Mail._(headers, body);
  }

  /// Its headers, by lower-case name.
  final Map<String, String> headers;

  /// Its body, decoded.
  final String body;

  /// The address it was sent to.
  String get to => headers['to'] ?? '';

  /// The sign-in code in it, as Galley's own `otp_code` template (galley_zonai's) sets it, or
  /// a failure: a code found anywhere else would be another template's, and a test would pass
  /// on it. galley_zonai's served test reads every code through this, so a change to the
  /// template that this no longer reads fails there.
  String get code => switch (RegExp(r'<strong>(\d{6})</strong>').firstMatch(body)) {
    final m? => m[1]!,
    null => throw StateError('no code in Galley\'s template in the mail to $to:\n$body'),
  };
}
