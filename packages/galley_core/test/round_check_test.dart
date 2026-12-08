import 'dart:convert';
import 'dart:io';

import 'package:galley_core/galley_core.dart';
import 'package:test/test.dart';

/// The web fixture: a round written by a producer that is not Dart (a script that builds the JSON
/// by hand from `galley plan`'s answer), with an error frame and a tap target named by its key.
const _fixture = 'test/fixtures/rounds/web';

/// The fixture's files: JSON decoded, by path, and the PNGs' paths.
({Map<String, Object?> json, Set<String> other}) _read() {
  final root = Directory(_fixture);
  final json = <String, Object?>{};
  final other = <String>{};
  for (final f in root.listSync(recursive: true).whereType<File>()) {
    final path = f.path.substring(root.path.length + 1);
    if (path.endsWith('.json')) {
      json[path] = jsonDecode(f.readAsStringSync());
    } else {
      other.add(path);
    }
  }
  return (json: json, other: other);
}

Future<RoundCheck> _check(void Function(Map<String, Object?> json, Set<String> other) change) {
  final (:json, :other) = _read();
  change(json, other);
  return RoundCheck.of(MemoryRoundFiles(json), exists: (p) async => other.contains(p));
}

/// The fixture's records, decoded, so a test can change one in place.
List<JsonMap> _records(Map<String, Object?> json) => [
  for (final p in ((json['index.json']! as JsonMap)['frames']! as List).cast<String>())
    json[p]! as JsonMap,
];

JsonMap _rendered(Map<String, Object?> json) =>
    _records(json).firstWhere((r) => r['status'] == 'rendered');

JsonMap _round(Map<String, Object?> json) => json['round.json']! as JsonMap;

void _claim(Map<String, Object?> json, List<String> capabilities, [String? hotspotId]) {
  _round(json)
    ..['capabilities'] = {'value': capabilities}
    ..remove('hotspotId');
  if (hotspotId != null) _round(json)['hotspotId'] = hotspotId;
}

Matcher _problem(Object? matcher) => isA<RoundCheck>()
    .having((c) => c.passes, 'passes', isFalse)
    .having((c) => c.problems, 'problems', contains(matcher));

void main() {
  test('the web fixture passes, and says how many planned frames it wrote', () async {
    final check = await _check((_, _) {});
    expect(check.problems, isEmpty);
    expect(check.passes, isTrue);
    expect(check.notes, ['5 of 5 planned frames written, 1 of them errors']);
    final round = check.round!;
    expect(round.frames, hasLength(5));
    expect(round.frames.where((f) => f.tree != null), hasLength(4));
    final p = (round.provenance as Known<RoundProvenance>).value;
    expect(p.producer.name, 'web');
    expect(p.hotspotId, HotspotIdRung.key);
    // The fixture shows what it says it shows: keys on nodes, hotspots on every rendered frame,
    // a namespaced finding on the error frame.
    expect(
      round.frames.expand((f) => f.tree?.nodes ?? const <WidgetNode>[]).map((n) => n.key),
      contains('nav-pricing'),
    );
    expect(round.frames.expand((f) => f.record.findings).map((f) => f.kind), ['web.console-error']);
  });

  test('a planned frame not written is counted as missing, and refuses nothing', () async {
    final check = await _check((json, _) => (json['index.json']! as JsonMap)['planned'] = 7);
    expect(check.passes, isTrue);
    expect(check.notes.single, contains('5 of 7 planned frames written'));
    expect(check.notes.single, contains('2 missing'));
  });

  test('a field no reader reads, in a round of a newer minor, is a note and kept', () async {
    final check = await _check((json, _) {
      _round(json)['format'] = '1.1';
      _rendered(json)['contrast'] = {'ratio': 4.5};
    });
    expect(check.problems, isEmpty);
    expect(check.notes, [
      contains('1 field not read by format 1.0, and kept: the round is format 1.1: records/'),
      contains('5 of 5 planned frames written'),
    ]);
    expect(check.notes.first, endsWith('.json: contrast'));
  });

  group('refused', () {
    test('a field no reader reads, in a round of a format this Galley writes', () async {
      final check = await _check((json, _) {
        final tree = json[_rendered(json)['tree']]! as JsonMap;
        final node = (tree['nodes']! as List).last as JsonMap;
        node['semantics_label'] = node.remove('semantics');
        _round(json)['producer.settle'] = 'typo';
        (_rendered(json)['hotspots']! as List).add({
          ...((_rendered(json)['hotspots']! as List).single as JsonMap),
          'sight': 'x',
        });
      });
      // The label misspelt reads as a node with no label, so a11y is claimed by a round with
      // none on that frame: only the unread fields are the problem, and each is named.
      expect(check.problems, hasLength(1), reason: check.problems.join('\n'));
      expect(
        check.problems.single,
        allOf(
          startsWith('3 fields not in format 1.0, which the round says it is in: '),
          contains('round.json: producer.settle'),
          contains('.json: nodes[2].semantics_label'),
          contains('.json: hotspots[1].sight'),
        ),
      );
    });

    test('more than five unread fields are counted, not all listed', () async {
      final check = await _check((json, _) {
        for (final r in _records(json)) {
          r['extra'] = 1;
          r['more'] = 2;
        }
      });
      expect(check.problems.single, startsWith('10 fields not in format 1.0'));
      expect(check.problems.single, endsWith(', and 5 more'));
    });

    test('a round that does not read, saying why', () async {
      expect(await _check((json, _) => _rendered(json).remove('key')), _problem(contains('key')));
      expect(
        await _check(
          (json, _) => json.remove(((json['index.json']! as JsonMap)['frames']! as List).first),
        ),
        _problem(contains('is listed and not there')),
      );
      final unread = await _check((json, _) => _round(json)['format'] = '2.0');
      expect(unread, _problem(contains('2.0')));
      expect(unread.round, isNull);
    });

    test('no round.json, or one with no format', () async {
      expect(
        await _check((json, _) => json.remove('round.json')),
        _problem(contains('no round.json')),
      );
      // A round.json as 0.6 wrote it is read, through the mapping, and still refused here.
      expect(
        await _check(
          (json, _) => json['round.json'] = {
            'commit': {'unknown': 'x'},
            'dirty': {'unknown': 'x'},
            'flutter': {'value': '3.50.0'},
            'at': '2026-12-07T12:00:00.000Z',
          },
        ),
        _problem(contains('no format')),
      );
    });

    test('capabilities unrecorded', () async {
      expect(
        await _check((json, _) {
          _round(json)
            ..['capabilities'] = {'unknown': 'not said'}
            ..remove('hotspotId');
          for (final r in _records(json)) {
            r.remove('hotspots');
          }
        }),
        _problem(contains('capabilities are unrecorded')),
      );
    });

    test('no fake time and no settle rule', () async {
      expect(
        await _check((json, _) => (_round(json)['producer']! as JsonMap).remove('settle')),
        _problem(contains('settle')),
      );
      // The positive control: with fake time claimed, no settle rule is needed.
      expect(
        await _check((json, _) {
          (_round(json)['producer']! as JsonMap).remove('settle');
          _claim(json, ['a11y', 'fake-time', 'hotspots', 'keys', 'tree'], 'key');
        }),
        isA<RoundCheck>().having((c) => c.problems, 'problems', isEmpty),
      );
    });

    test('content a capability not claimed would supply, one problem per capability', () async {
      final none = await _check((json, _) => _claim(json, []));
      expect(none.problems, hasLength(4), reason: none.problems.join('\n'));
      expect(none.problems, [
        contains('names a tree, and the round does not claim tree'),
        contains('has a node with a key, and the round does not claim keys'),
        contains('has a semantics digest or label, and the round does not claim a11y'),
        contains('has hotspots, and the round does not claim hotspots'),
      ]);
      // The first frame is named, and how many more there are.
      expect(none.problems.first, contains('(and 3 more)'));
    });

    test('hotspots claimed and a rendered frame without them; an error frame needs none', () async {
      expect(
        await _check((json, _) => _rendered(json).remove('hotspots')),
        _problem(contains('was rendered with its hotspots not recorded, and the round claims')),
      );
      final check = await _check((_, _) {});
      final error = check.round!.frames.singleWhere((f) => f.record.status == FrameStatus.error);
      expect(error.record.hotspots, isNull);
      expect(check.passes, isTrue);
    });

    test('a source location, a tap followed or a page scrolled to, not claimed', () async {
      expect(
        await _check((json, _) {
          final tree = json[_rendered(json)['tree']]! as JsonMap;
          ((tree['nodes']! as List).last as JsonMap)['location'] = {
            'file': 'src/pricing.tsx',
            'line': 41,
            'column': 23,
          };
        }),
        _problem(contains('has a node with a source location, and the round does not claim')),
      );
      expect(
        await _check((json, _) {
          final r = _rendered(json);
          final key = FrameKey.parse(r['key']! as String);
          r['key'] = '${FrameKey({...key.values, FrameKey.scrollAxis: '2'})}';
        }),
        _problem(contains('is a page scrolled to, and the round does not claim scroll-pages')),
      );
      expect(
        await _check((json, _) {
          final r = _rendered(json);
          final key = FrameKey.parse(r['key']! as String);
          r['key'] = '${FrameKey({...key.values, FrameKey.afterAxis: 'nav-pricing'})}';
          r['after'] = {
            'id': 'nav-pricing',
            'rect': {'left': 0.0, 'top': 0.0, 'width': 1.0, 'height': 1.0},
            'leads': {'to': '/pricing', 'after': 'nav-pricing'},
          };
        }),
        _problem(contains('shows the screen after a tap, and the round does not claim after-tap')),
      );
    });

    test('a tree or an image named and not there; a rendered frame with no image', () async {
      expect(
        await _check((json, _) => json.remove(_rendered(json)['tree'])),
        _problem(contains('its tree trees/')),
      );
      expect(
        await _check((json, other) => other.remove(_rendered(json)['image'])),
        _problem(contains('its image frames/')),
      );
      expect(
        await _check(
          (json, _) => _rendered(json)
            ..remove('image')
            ..remove('pixels'),
        ),
        _problem(contains('rendered with no image')),
      );
    });
  });
}
