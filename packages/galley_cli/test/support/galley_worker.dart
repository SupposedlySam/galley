// A separate process that writes to a galley, for concurrency_test.dart: file locks are held
// per process, so writers in one process (or isolates of it) would not show what two agents'
// commands do.
//
//   dart test/support/galley_worker.dart <app> <go-file> raise <count> <tag> <frame>
//   dart test/support/galley_worker.dart <app> <go-file> adopt <staged>
//   dart test/support/galley_worker.dart <app> <go-file> hold-pack <release-file>
//
// Prints "ready", then waits for <go-file> to exist, so every worker starts writing at once
// rather than whenever its compile finished.
import 'dart:io';

import 'package:galley_cli/galley_cli.dart';

Future<void> main(List<String> args) async {
  final [app, go, mode, ...rest] = args;
  stdout.writeln('ready');
  while (!File(go).existsSync()) {
    await Future<void>.delayed(const Duration(milliseconds: 2));
  }
  final err = StringBuffer();
  var failed = 0;
  Future<void> galley(List<String> command, {String Function()? newId}) async {
    final code = await runGalley([
      '--app',
      app,
      ...command,
    ], GalleyContext(out: StringBuffer(), err: err, newId: newId, environment: const {}));
    if (code != 0) failed++;
  }

  switch (mode) {
    case 'raise':
      final [count, tag, frame] = rest;
      for (var i = 0; i < int.parse(count); i++) {
        await galley([
          'mark', '--frame', frame, '--node', '0.0', '--note', '$tag $i', '--by', tag, //
        ], newId: () => '$tag-$i');
      }
    case 'adopt':
      await galley(['pack', '--check', rest.single]);
    case 'hold-pack':
      // As a pack does while it renders: holds the pack lock, says so, and lets go when told.
      await GalleyDirectory('$app/.galley').packing(() async {
        stdout.writeln('held');
        while (!File(rest.single).existsSync()) {
          await Future<void>.delayed(const Duration(milliseconds: 2));
        }
      });
  }
  stderr.write(err);
  exit(failed);
}
