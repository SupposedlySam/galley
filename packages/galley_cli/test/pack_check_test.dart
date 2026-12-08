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

  test('a staged round is read where it was written, before it is adopted, and no galley is '
      'read or made', () async {
    expect(await galley(['frames', '--dir', staged, '--json']), 0, reason: '$err');
    final frames = jsonDecode('$out') as JsonMap;
    expect(frames['staged'], Directory(staged).absolute.path);
    expect(frames.containsKey('round'), isFalse, reason: 'a staged round has no number yet');
    final listed = (frames['frames']! as List).cast<JsonMap>();
    expect(listed, hasLength(5));
    final images = [for (final f in listed) f['image']].whereType<String>().toList();
    expect(images, hasLength(4), reason: 'every frame but the error frame has an image');
    for (final i in images) {
      expect(i, startsWith('${Directory(staged).absolute.path}/'));
      expect(File(i).existsSync(), isTrue, reason: i);
    }

    // Given relative to where the command runs, it is said absolute, with no `..` in it.
    final up = '../' * Directory.current.uri.pathSegments.where((s) => s.isNotEmpty).length;
    expect(await galley(['frames', '--dir', '$up${staged.substring(1)}']), 0, reason: '$err');
    expect('$out', startsWith('Staged at ${Directory(staged).absolute.path}: 5 frames.'));

    expect(
      await galley(['tree', '--dir', staged, '--frame', '$_home', '--at', '1,1', '--json']),
      0,
    );
    final tree = jsonDecode('$out') as JsonMap;
    expect((tree['staged'], tree['frame']), (Directory(staged).absolute.path, '$_home'));
    expect(tree['at'], isNotEmpty);
    expect(File(tree['image']! as String).existsSync(), isTrue);

    expect(await galley(['image', '--dir', staged, '--frame', '$_home']), 0, reason: '$err');
    expect('$out', '${tree['image']}\n');

    expect(Directory('${dir.path}/app').existsSync(), isFalse, reason: 'nothing was adopted');
  });

  test(
    'a staged round is refused with --round, without an index, or when it does not read',
    () async {
      expect(await galley(['frames', '--dir', staged, '--round', '1']), 64);
      expect('$err', contains('--dir reads a staged round: not with --round or --feature'));
      expect(await galley(['tree', '--dir', dir.path, '--frame', '$_home']), 1);
      expect('$err', contains('has no index.json'));
      expect(await galley(['tree', '--dir', staged, '--frame', 'screen=none']), 1);
      expect(
        '$err',
        contains('the round staged at ${Directory(staged).absolute.path} has no frame'),
      );
      write('index.json', 'not a round');
      expect(await galley(['frames', '--dir', staged]), 1);
      expect('$err', contains('the round staged at $staged'));
    },
  );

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
