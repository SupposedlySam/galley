import 'dart:convert';
import 'dart:io';

import 'package:galley_cli/galley_cli.dart';
import 'package:galley_core/galley_core.dart';
import 'package:test/test.dart';

void main() {
  late Directory dir;
  late StringBuffer out;
  late StringBuffer err;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('galley_plan_');
    out = StringBuffer();
    err = StringBuffer();
  });
  tearDown(() => dir.deleteSync(recursive: true));

  Future<int> plan(Object? axes) {
    final file = File('${dir.path}/axes.json')
      ..writeAsStringSync(axes is String ? axes : jsonEncode(axes));
    return runGalley([
      '--app',
      dir.path,
      'plan',
      '--axes',
      file.path,
    ], GalleyContext(out: out, err: err, environment: const {}));
  }

  final request = {
    'format': '1.0',
    'scenarios': [
      {
        'name': 'base',
        'screens': ['/', '/pricing'],
      },
    ],
    'axes': [
      {
        'id': 'device',
        'values': ['desktop-1440', 'phone-390'],
      },
      {
        'id': 'brightness',
        'values': ['light', 'dark'],
      },
    ],
  };

  test('prints the frames to render as JSON, and nothing else', () async {
    expect(await plan(request), 0, reason: '$err');
    expect('$err', isEmpty);
    final answer = jsonDecode('$out') as JsonMap;
    final frames = (answer['frames']! as List).cast<JsonMap>();
    final expected = PlanRequest.fromJson(request, 'axes.json').plan();
    expect(frames.map((f) => f['key']), expected.map((f) => '${f.key}'));
    expect({for (final f in frames) f['uri']}, {'/', '/pricing'});
    expect(frames.where((f) => f['essential'] == true), hasLength(2));
  });

  test('a file that is wrong is refused with exit 1, naming the file and the field', () async {
    expect(await plan({...request, 'axis': <String>[]}), 1);
    expect('$err', allOf(contains('axes.json'), contains('axis')));
    expect('$out', isEmpty);

    expect(await plan('{"format": '), 1);
    expect('$err', contains('not JSON'));

    expect(
      await plan({
        ...request,
        'axes': [
          {
            'id': 'after',
            'values': ['x'],
          },
        ],
      }),
      1,
    );
    expect('$err', contains('reserved'));
  });

  test('a missing file, or no --axes, is refused', () async {
    final code = await runGalley([
      '--app',
      dir.path,
      'plan',
      '--axes',
      '${dir.path}/none.json',
    ], GalleyContext(out: out, err: err, environment: const {}));
    expect(code, 1);
    expect('$err', contains('none.json'));
    expect(await runGalley(['plan'], GalleyContext(out: out, err: err, environment: const {})), 64);
  });

  group('--version, the check a producer runs first', () {
    Future<int> galley(List<String> args) {
      out.clear();
      err.clear();
      return runGalley(args, GalleyContext(out: out, err: err, environment: const {}));
    }

    test('--json says this release and the formats it reads and writes', () async {
      expect(await galley(['--version', '--json']), 0, reason: '$err');
      expect(jsonDecode('$out'), {
        'galley': galleyVersion,
        'format': {
          'read': [1],
          'write': '1.0',
        },
      });
      expect('$err', isEmpty);
    });

    test('without --json, one line', () async {
      expect(await galley(['--version']), 0, reason: '$err');
      expect('$out', 'galley $galleyVersion: writes round format 1.0, and reads 1.x\n');
    });

    test('with a command, or --json alone, is a usage error', () async {
      expect(await galley(['--version', 'plan']), 64);
      expect('$err', contains('--version takes no command'));
      expect(await galley(['--json', 'pull']), 64);
      expect('$err', contains("a command's own --json goes after it"));
      expect(await galley(['--json']), 64);
    });
  });
}
