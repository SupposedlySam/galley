import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:galley_front/galley_front.dart';
import 'package:galley_server/galley_server.dart' show OperatorSettings, Relay;
import 'package:test/test.dart';

/// A relay on loopback that greets each connection as a test says, recording what it is told.
final class _Relay {
  _Relay._(this._server);

  static Future<_Relay> start() async =>
      _Relay._(await ServerSocket.bind(InternetAddress.loopbackIPv4, 0)).._listen();

  final ServerSocket _server;
  String greeting = '220 relay.test ESMTP\r\n';
  List<int>? bytes;
  var connections = 0;
  final told = StringBuffer();

  int get port => _server.port;

  void _listen() => _server.listen((socket) {
    connections++;
    socket.listen((b) => told.write(latin1.decode(b)), onError: (_) {}, onDone: socket.destroy);
    if (bytes case final bytes?) {
      socket.add(bytes);
    } else if (greeting.isEmpty) {
      socket.destroy();
    } else if (greeting != 'silent') {
      socket.write(greeting);
    }
  });

  Future<void> close() => _server.close();
}

Relay _at(int port, {bool tls = false}) => OperatorSettings.from({
  'GALLEY_SMTP_HOST': '127.0.0.1',
  'GALLEY_SMTP_PORT': '$port',
  'GALLEY_SMTP_TLS': '$tls',
  'GALLEY_MAIL_FROM': 'galley@example.test',
}).relay!;

void main() {
  late _Relay relay;

  setUp(() async => relay = await _Relay.start());
  tearDown(() => relay.close());

  RelayCheck check({DateTime Function()? now}) =>
      RelayCheck(_at(relay.port), timeout: const Duration(milliseconds: 300), now: now);

  test('a relay that greets is well, and is told goodbye', () async {
    expect(await check().problem(), isNull);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(relay.told.toString(), 'QUIT\r\n');
  });

  test('a greeting over several lines is read to its last', () async {
    relay.greeting = '220-relay.test\r\n220-no spam\r\n220 ready\r\n';
    expect(await check().problem(), isNull);
    relay.greeting = '220-relay.test\r\n554 go away\r\n';
    expect(await check().problem(), contains('greeted "554 go away"'));
  });

  test('a relay that refuses, is silent, hangs up or is not there is a problem', () async {
    relay.greeting = '421 too busy\r\n';
    expect(await check().problem(), contains('greeted "421 too busy"'));
    relay.greeting = 'silent';
    expect(await check().problem(), contains('did not greet in time'));
    relay.greeting = '';
    expect(await check().problem(), contains('closed without a greeting'));
    final port = relay.port;
    await relay.close();
    expect(
      await RelayCheck(_at(port)).problem(),
      allOf(contains('127.0.0.1:$port'), contains('could not be reached')),
    );
  });

  test('a greeting that is not UTF-8 is reported, not thrown', () async {
    relay.bytes = [0x35, 0x35, 0x34, 0x20, 0xff, 0xfe, 0x0d, 0x0a];
    expect(await check().problem(), contains('greeted "554 '));
  });

  test('a relay that should speak TLS and does not is a problem', () async {
    final problem = await RelayCheck(
      _at(relay.port, tls: true),
      timeout: const Duration(milliseconds: 300),
    ).problem();
    expect(problem, isNotNull);
    expect(problem, allOf(contains('127.0.0.1:${relay.port}'), contains('did not speak TLS')));
  });

  test('no relay is a problem, as no code is mailed', () async {
    expect(await RelayCheck(null).problem(), contains('no mail relay'));
  });

  test('a look is kept for a while, then taken again', () async {
    var now = DateTime(2026);
    final kept = check(now: () => now);
    expect(await kept.problem(), isNull);
    relay.greeting = '421 too busy\r\n';
    now = now.add(const Duration(seconds: 59));
    expect(await kept.problem(), isNull, reason: 'kept');
    expect(relay.connections, 1);
    now = now.add(const Duration(seconds: 1));
    expect(await kept.problem(), contains('421'), reason: 'taken again');
    expect(relay.connections, 2);
  });
}
