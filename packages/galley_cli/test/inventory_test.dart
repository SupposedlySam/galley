import 'dart:convert';
import 'dart:io';

import 'package:galley_cli/galley_cli.dart';
import 'package:galley_core/galley_core.dart';
import 'package:test/test.dart';

import 'support/round.dart';

// `galley rounds`, `frames`, `tree` and `image` on a galley kept here: what an agent reviewing
// without the canvas lists, and opens. The documents are galley_core's (inventory_test.dart
// there); these check what the commands hand them, and what they print. On a server, in
// linked_test.dart.

void main() {
  late Directory tmp;
  late String app;
  final out = StringBuffer(), err = StringBuffer();

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('galley_inventory_');
    app = '${tmp.path}/app';
    writeRound(GalleyDirectory('$app/.galley'));
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  Future<int> run(List<String> args) {
    out.clear();
    err.clear();
    return runGalley([
      '--app',
      app,
      ...args,
    ], GalleyContext(out: out, err: err, environment: const {}));
  }

  Future<JsonMap> json(List<String> args) async {
    expect(await run([...args, '--json']), 0, reason: '$err');
    return jsonDecode('$out') as JsonMap;
  }

  final image = '/.galley/rounds/1/frames/drawn.png';

  test('rounds lists each finished round', () async {
    expect(await json(['rounds']), {
      'newest': 1,
      'rounds': [
        {'round': 1, 'feature': null, 'approved': false},
      ],
    });
    expect(await run(['rounds']), 0);
    expect('$out', 'round 1  no feature\n');
  });

  test('frames names each frame\'s image as a file that is there, and which have trees', () async {
    final listed = await json(['frames']);
    expect(listed.containsKey('images'), isFalse, reason: 'every image is named here');
    final frames = (listed['frames']! as List).cast<JsonMap>();
    expect(
      [for (final f in frames) (f['key'], f['status'], f['image'], f['tree'])],
      [('$drawn', 'rendered', '$app$image', true), ('$blank', 'rendered', null, true)],
    );
    expect(File(frames.first['image']! as String).readAsBytesSync(), png);
    expect(await run(['frames']), 0);
    expect('$out', 'Round 1: 2 frames.\n$drawn  rendered\n    $app$image\n$blank  rendered\n');
  });

  test('tree lists the frame\'s widgets by the path mark --node takes, and those under a '
      'point', () async {
    final listed = await json(['tree', '--frame', '$drawn']);
    expect(listed['image'], '$app$image');
    expect(listed['pixel_ratio'], DeviceProfile.pixel7.pixelRatio);
    expect(
      [for (final n in (listed['nodes']! as List).cast<JsonMap>()) (n['node'], n['type'])],
      [('', 'App'), ('0', 'Card'), ('0.0', 'drawn')],
    );
    final under = await json(['tree', '--frame', '$drawn', '--at', '150,20']);
    expect([for (final n in (under['at']! as List).cast<JsonMap>()) n['node']], ['0', '']);

    expect(await run(['tree', '--frame', '$drawn', '--at', '50, 20']), 0, reason: '$err');
    expect(
      '$out',
      endsWith(
        'Under 50.0,20.0, deepest first:\n'
        '  0.0  drawn  0.0,0.0 100.0×50.0\n'
        '  0  Card  0.0,0.0 200.0×100.0\n'
        '  (root)  App  0.0,0.0 400.0×800.0\n',
      ),
    );
  });

  test('image prints the frame\'s image as a path, and refuses a frame with none', () async {
    expect(await run(['image', '--frame', '$drawn']), 0, reason: '$err');
    expect('$out', '$app$image\n');
    expect(await run(['image', '--frame', '$blank']), 1);
    expect('$err', contains('frame $blank of round 1 has no image'));
  });

  test('a frame, round or feature that is not there is refused, not listed as empty', () async {
    expect(await run(['tree', '--frame', 'screen=gone']), 1);
    expect('$err', contains('round 1 has no frame screen=gone'));
    expect(await run(['frames', '--round', '2']), 1);
    expect('$err', contains('round 2 is not a finished round; the newest is 1'));
    expect(await run(['frames', '--feature', 'checkout']), 1);
    expect('$err', contains('no round names the feature "checkout"'));
    expect(await run(['tree']), 64);
    expect('$err', contains('--frame is required'));
    expect(await run(['tree', '--frame', '$drawn', '--at', '5']), 64);
    expect(await run(['frames', '--round', 'one']), 64);
  });

  test('a galley with no round lists none, and refuses a listing of one', () async {
    tmp.deleteSync(recursive: true);
    Directory('$app/.galley').createSync(recursive: true);
    expect(await json(['rounds']), {'newest': null, 'rounds': <Object?>[]});
    expect(await run(['frames']), 1);
    expect('$err', contains('no finished round yet'));
  });
}
