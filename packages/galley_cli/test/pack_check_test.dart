import 'dart:convert';
import 'dart:io';

import 'package:galley_cli/galley_cli.dart';
import 'package:galley_core/galley_core.dart';
import 'package:test/test.dart';

/// The web fixture core's tests check: a round written by a producer that is not Dart.
const _fixture = '../galley_core/test/fixtures/rounds/web';

final _home = FrameKey.parse('brightness=light;device=desktop-1440;scenario=visitor;screen=root');

void main() {
  late Directory dir;
  late String staged;
  late StringBuffer out;
  late StringBuffer err;

  void copy(Directory from, Directory to) {
    for (final e in from.listSync()) {
      final name = e.uri.pathSegments.where((s) => s.isNotEmpty).last;
      if (e is Directory) copy(e, Directory('${to.path}/$name')..createSync());
      if (e is File) e.copySync('${to.path}/$name');
    }
  }

  setUp(() {
    dir = Directory.systemTemp.createTempSync('galley_check_');
    staged = '${dir.path}/staged';
    copy(Directory(_fixture), Directory(staged)..createSync());
    out = StringBuffer();
    err = StringBuffer();
  });
  tearDown(() => dir.deleteSync(recursive: true));

  Future<int> galley(List<String> args) {
    out.clear();
    err.clear();
    return runGalley(
      ['--app', '${dir.path}/app', ...args],
      GalleyContext(
        out: out,
        err: err,
        newId: () => 'm1',
        now: () => DateTime.utc(2026, 12, 7),
        environment: const {},
      ),
    );
  }

  String rounds() => '${dir.path}/app/.galley/rounds';

  List<String> roundDirs() => Directory(rounds()).existsSync()
      ? [for (final d in Directory(rounds()).listSync()) d.uri.pathSegments.reversed.skip(1).first]
      : const [];

  JsonMap round(String path) => jsonDecode(File('$staged/$path').readAsStringSync()) as JsonMap;

  void write(String path, Object? json) =>
      File('$staged/$path').writeAsStringSync(jsonEncode(json));

  test('adopts the round as the next round, and carries marks into the one after', () async {
    expect(await galley(['pack', '--check', staged]), 0, reason: '$err');
    expect('$out', contains('5 of 5 planned frames written, 1 of them errors'));
    expect('$out', contains('Round 1: 5 of 5 planned frames, 1 errors.'));
    expect('$out', contains('by web unknown (a fixture)'));
    expect(roundDirs(), ['1']);
    // Copied, not moved: the staging directory is the producer's.
    expect(File('$staged/index.json').existsSync(), isTrue);

    expect(
      await galley(['mark', '--frame', '$_home', '--node', '0.0', '--note', 'tight', '--by', 'r']),
      0,
      reason: '$err',
    );
    expect(await galley(['pack', '--check', staged]), 0, reason: '$err');
    expect('$out', contains('Round 2:'));
    expect('$out', contains('m1  exact  $_home'));
    expect(roundDirs()..sort(), ['1', '2']);
  });

  test('--dry-run says what it finds and adopts nothing', () async {
    expect(await galley(['pack', '--check', staged, '--dry-run']), 0, reason: '$err');
    expect('$out', contains('passes the check. Nothing was adopted (--dry-run).'));
    expect(roundDirs(), isEmpty);
  });

  test('a round that does not pass is refused, every problem printed, nothing adopted', () async {
    write(
      'round.json',
      round('round.json')
        ..['capabilities'] = {'value': <String>[]}
        ..remove('hotspotId'),
    );
    write('index.json', round('index.json')..['planned'] = 6);
    expect(await galley(['pack', '--check', staged]), 1);
    // The notes are printed on a refusal too.
    expect('$out', contains('5 of 6 planned frames written, 1 of them errors; 1 missing'));
    final problems = '$err'.split('\n').where((l) => l.startsWith('$staged: frame ')).toList();
    expect(problems, hasLength(4), reason: '$err');
    expect('$err', contains('does not pass the check: 4 problems, above'));
    expect(roundDirs(), isEmpty);
  });

  test('a placements.json from a producer is refused, and nothing adopted', () async {
    write('placements.json', <String, Object?>{});
    expect(await galley(['pack', '--check', staged]), 1);
    expect('$err', contains('placements.json'));
    expect(roundDirs(), isEmpty);
  });

  test('an adoption that died halfway is cleared, and leaves no round behind', () async {
    final partial = Directory('${rounds()}/.adopting-1')..createSync(recursive: true);
    File('${partial.path}/index.json').writeAsStringSync('{"frames": [], "planned": 1}');
    expect(await galley(['pack', '--check', staged]), 0, reason: '$err');
    expect(roundDirs(), ['1']);
    expect(partial.existsSync(), isFalse);
    expect(File('${rounds()}/1/round.json').existsSync(), isTrue);
  });

  test('a directory with no index.json, or Flutter\'s options with --check, are refused', () async {
    expect(await galley(['pack', '--check', dir.path]), 1);
    expect('$err', contains('has no index.json'));
    expect(await galley(['pack', '--check', staged, '--test', 'x.dart']), 64);
    expect(await galley(['pack', '--check', staged, '--', '--run-skipped']), 64);
    expect(await galley(['pack', '--dry-run']), 64);
    expect(roundDirs(), isEmpty);
  });
}
