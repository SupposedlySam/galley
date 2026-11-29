import 'dart:async';
import 'dart:io';

import 'package:galley_cli/galley_cli.dart';

// What the CLI's server tests share: the cache a Galley server is built into, and a wait for
// a sign-in code written to a directory.

/// The cache `galley host` uses on this machine, so the suite builds nothing a user already
/// has. Rejected: a fresh cache per run. Every run would download zonai and compile the
/// server again, minutes each, and test the download more than the server.
final cache = ArchiveCache(
  cacheDirectory(Platform.environment) ?? (throw StateError('set GALLEY_CACHE, or HOME')),
  fetch: httpFetch,
);

/// The code written to [dir]`/<email>` after [send] asks for one: null when none is written
/// in 30 seconds. A code already there before [send] is not the one it asked for, so it is
/// removed first.
Future<String?> codeAfter(String dir, String email, Future<void> Function() send) async {
  final file = File('$dir/$email');
  if (file.existsSync()) file.deleteSync();
  await send();
  final deadline = DateTime.now().add(const Duration(seconds: 30));
  while (DateTime.now().isBefore(deadline)) {
    if (file.existsSync()) return file.readAsStringSync();
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  return null;
}

/// A free loopback port.
Future<int> freePort() async {
  final s = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final p = s.port;
  await s.close();
  return p;
}
