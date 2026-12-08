import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:galley_cli/galley_cli.dart';
import 'package:galley_core/galley_core.dart';
import 'package:test/test.dart';

/// The web fixture core's tests check, adopted as the rounds the writers mark.
const _fixture = '../galley_core/test/fixtures/rounds/web';

const _home = 'brightness=light;device=desktop-1440;scenario=visitor;screen=root';

/// Several processes writing one galley at once, as an orchestrator's agents do, each running
/// `galley` from its own worktree against the one galley.
///
/// Observed with the write lock taken away: a worker died renaming `placements.json.tmp`,
/// which another had just renamed into place; and with a temporary file per process instead,
/// 10 of the 100 raises were refused, each reading placements another writer was halfway
/// through changing, as "the galley does not hold together". With the pack lock taken away,
/// two adoptions took the same round number, and one deleted `.adopting-2` while the other was
/// copying into it.
void main() {
  late Directory dir;
  late String app;
  late String staged;

  void copy(Directory from, Directory to) {
    for (final e in from.listSync()) {
      final name = e.uri.pathSegments.where((s) => s.isNotEmpty).last;
      if (e is Directory) copy(e, Directory('${to.path}/$name')..createSync());
      if (e is File) e.copySync('${to.path}/$name');
    }
  }

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('galley_concurrent_');
    app = '${dir.path}/app';
    staged = '${dir.path}/staged';
    copy(Directory(_fixture), Directory(staged)..createSync());
    final err = StringBuffer();
    final adopted = await runGalley([
      '--app',
      app,
      'pack',
      '--check',
      staged,
    ], GalleyContext(out: StringBuffer(), err: err, environment: const {}));
    expect(adopted, 0, reason: '$err');
  });
  tearDown(() => dir.deleteSync(recursive: true));

  /// Starts a worker per entry of [workers], waits until each is ready, lets them all go at
  /// once, and expects every one of them to exit 0.
  Future<void> race(List<List<String>> workers) async {
    final go = '${dir.path}/go';
    final started = [
      for (final w in workers)
        await Process.start(Platform.resolvedExecutable, [
          'test/support/galley_worker.dart',
          app,
          go,
          ...w,
        ]),
    ];
    final errs = [for (final p in started) p.stderr.transform(utf8.decoder).join()];
    for (final p in started) {
      expect(await p.stdout.transform(utf8.decoder).transform(const LineSplitter()).first, 'ready');
    }
    File(go).writeAsStringSync('');
    for (final (i, p) in started.indexed) {
      expect(await p.exitCode, 0, reason: 'worker $i: ${await errs[i]}');
    }
  }

  GalleyDirectory galley() => GalleyDirectory('$app/.galley');

  test('a pack in another process is seen as packing, and then as done', () async {
    final go = '${dir.path}/go';
    final release = '${dir.path}/release';
    final worker = await Process.start(Platform.resolvedExecutable, [
      'test/support/galley_worker.dart',
      app,
      go,
      'hold-pack',
      release,
    ]);
    final err = worker.stderr.transform(utf8.decoder).join();
    final lines = worker.stdout.transform(utf8.decoder).transform(const LineSplitter());
    final said = StreamIterator(lines);
    expect(await said.moveNext(), isTrue);
    expect(said.current, 'ready');
    expect(galley().isPacking, isFalse);
    File(go).writeAsStringSync('');
    expect(await said.moveNext(), isTrue);
    expect(said.current, 'held');
    expect(galley().isPacking, isTrue);
    File(release).writeAsStringSync('');
    await galley().packDone();
    expect(galley().isPacking, isFalse);
    expect(await worker.exitCode, 0, reason: await err);
  });

  test('marks raised by four processes at once are every one placed', () async {
    await race([
      for (final tag in ['a', 'b', 'c', 'd']) ['raise', '25', tag, _home],
    ]);
    final g = galley();
    expect(g.marks(), hasLength(100));
    final placed = g.placements(1)!;
    // The population, by id: a lost update would leave a mark file whose placement no round
    // holds, which [GalleyDirectory.lastPlaced] would still answer for, from the mark alone.
    expect(
      {for (final m in g.marks()) m.id: placed.of(m.id)?.placement.runtimeType},
      {for (final m in g.marks()) m.id: Raised},
    );
  }, timeout: const Timeout(Duration(minutes: 2)));

  test(
    'rounds adopted at once take one number each, and carry every mark raised meanwhile',
    () async {
      await race([
        for (var i = 0; i < 3; i++) ['adopt', staged],
        for (final tag in ['a', 'b']) ['raise', '20', tag, _home],
      ]);
      final g = galley();
      expect(g.rounds(), [1, 2, 3, 4]);
      expect(g.marks(), hasLength(40));
      // Every round's carry ran: none is left without placements.
      for (final n in g.rounds()) {
        expect(g.placements(n), isNotNull, reason: 'round $n');
      }
      // The newest round holds every mark, raised there or carried from the round before.
      final newest = g.placements(4)!;
      expect(
        {for (final m in g.marks()) m.id: newest.of(m.id) != null},
        {for (final m in g.marks()) m.id: true},
      );
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
