import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:galley_server/galley_server.dart' show Relay;

/// Whether the mail relay answers, as the door's status says.
///
/// zonai answers a request for a code 200 whether or not the relay took the mail: it sends
/// mail after it answers (measured on zonai 0.16.1, the relay stopped). A dead relay is then a
/// sign-in that silently never arrives, and only a look at the relay itself shows it. The
/// look is the relay's greeting: connect (TLS from the start when [Relay.tls], as port 465
/// is), read a `220`, say `QUIT`. Not done: logging in or sending, so a relay that greets and
/// then refuses the login still reads as up.
///
/// A look is kept for [keep], so a status polled every few seconds does not open a connection
/// to the relay each time.
final class RelayCheck {
  /// Looks at [relay], or reports that there is none.
  RelayCheck(
    this.relay, {
    this.timeout = const Duration(seconds: 5),
    this.keep = const Duration(seconds: 60),
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  /// The relay, or null when none is stated.
  final Relay? relay;

  /// How long a look waits for the greeting.
  final Duration timeout;

  /// How long a look is kept.
  final Duration keep;

  final DateTime Function() _now;
  ({DateTime at, String? problem})? _last;

  /// What is wrong with the relay, or null when it answers. No relay at all is a problem: a
  /// server without one mails no code.
  Future<String?> problem() async {
    final relay = this.relay;
    if (relay == null) return 'no mail relay is set, so no sign-in code is mailed';
    final last = _last;
    if (last != null && _now().difference(last.at) < keep) return last.problem;
    final problem = await _look(relay);
    _last = (at: _now(), problem: problem);
    return problem;
  }

  Future<String?> _look(Relay relay) async {
    final where = '${relay.host}:${relay.port}';
    Socket? socket;
    try {
      socket = relay.tls
          ? await SecureSocket.connect(relay.host, relay.port, timeout: timeout)
          : await Socket.connect(relay.host, relay.port, timeout: timeout);
      final greeting = await socket
          .cast<List<int>>()
          // Leniently: a greeting that is not UTF-8 is a relay to report, not a status to fail.
          .transform(const Utf8Decoder(allowMalformed: true))
          .transform(const LineSplitter())
          .firstWhere((line) => !line.startsWith('220-'))
          .timeout(timeout);
      if (!greeting.startsWith('220')) return 'the mail relay at $where greeted "$greeting"';
      socket.write('QUIT\r\n');
      await socket.flush();
      return null;
    } on TimeoutException {
      return 'the mail relay at $where did not greet in time';
    } on SocketException catch (e) {
      return 'the mail relay at $where could not be reached (${e.message})';
    } on TlsException catch (e) {
      return 'the mail relay at $where did not speak TLS (${e.message})';
    } on StateError {
      return 'the mail relay at $where closed without a greeting';
    } finally {
      socket?.destroy();
    }
  }
}
