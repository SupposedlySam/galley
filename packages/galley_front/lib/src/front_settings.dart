import 'package:galley_server/galley_server.dart';

/// The front door's settings, read from its environment on every start, beside the
/// operator's ([OperatorSettings], which zonai reads too):
///
/// - `GALLEY_HTTP`: the address it listens on, `host:port` (`0.0.0.0:8080`, as D18's server).
/// - `GALLEY_ZONAI`: zonai's address, on loopback (`http://127.0.0.1:8090`). Required.
/// - `GALLEY_DATA`: the volume. The bytes are kept under its `files/`. Required: bytes written
///   to the working directory of a container are lost when it is replaced.
/// - `GALLEY_CANVAS`: the built canvas (galley_web's `build/web`). Required.
/// - `GALLEY_URL`, of the operator's: the one origin the canvas is served from, and so the one
///   a browser may call the API from. Required here.
///
/// A setting that cannot be read is refused, naming it, and the door does not open: one that
/// opened with a setting half read would fail later, on a reviewer's request.
final class FrontSettings {
  const FrontSettings._({
    required this.host,
    required this.port,
    required this.zonai,
    required this.data,
    required this.canvas,
    required this.origin,
    required this.operator,
  });

  /// The settings [environment] states, or a [FormatException] naming the first it cannot
  /// read.
  factory FrontSettings.from(Map<String, String> environment) {
    String env(String name) => (environment[name] ?? '').trim();
    String required(String name) => switch (env(name)) {
      '' => throw FormatException('galley: $name is required by the front door'),
      final value => value,
    };
    final operator = OperatorSettings.from(environment);
    final (host, port) = _listen(env('GALLEY_HTTP'));
    return FrontSettings._(
      host: host,
      port: port,
      zonai: _http('GALLEY_ZONAI', required('GALLEY_ZONAI')),
      data: required('GALLEY_DATA'),
      canvas: required('GALLEY_CANVAS'),
      origin: switch (operator.url) {
        null => throw const FormatException('galley: GALLEY_URL is required by the front door'),
        final url => Uri.parse(url).origin,
      },
      operator: operator,
    );
  }

  /// The host it listens on.
  final String host;

  /// The port it listens on.
  final int port;

  /// zonai's address.
  final Uri zonai;

  /// The volume.
  final String data;

  /// The built canvas.
  final String canvas;

  /// The origin of `GALLEY_URL`: scheme, host and port.
  final String origin;

  /// The operator's settings.
  final OperatorSettings operator;

  static (String, int) _listen(String address) {
    if (address.isEmpty) return ('0.0.0.0', 8080);
    final m = RegExp(r'^(.+):([0-9]+)$').firstMatch(address);
    final port = m == null ? 0 : int.parse(m[2]!);
    if (m == null || port < 1 || port > 65535) {
      throw FormatException('galley: GALLEY_HTTP is not host:port: $address');
    }
    final host = m[1]!;
    return (
      host.startsWith('[') && host.endsWith(']') ? host.substring(1, host.length - 1) : host,
      port,
    );
  }

  static Uri _http(String name, String value) => switch (Uri.tryParse(value)) {
    final uri? when (uri.scheme == 'http' || uri.scheme == 'https') && uri.host.isNotEmpty => uri,
    _ => throw FormatException('galley: $name is not an http(s) address: $value'),
  };
}
