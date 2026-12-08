import 'package:galley_core/galley_core.dart';
import 'package:test/test.dart';

final _scenarios = [
  ScreenScenario('base', screens: [Uri.parse('/'), Uri.parse('/orders/new')]),
  ScreenScenario('empty', screens: [Uri.parse('/orders/new')]),
];

final _axes = [
  FrameAxis('device', ['desktop-1440', 'phone-390']),
  FrameAxis('brightness', ['light', 'dark']),
];

JsonMap _request() => {
  'format': '1.0',
  'scenarios': [
    {
      'name': 'base',
      'screens': ['/', '/orders/new'],
    },
    {
      'name': 'empty',
      'screens': ['/orders/new'],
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

void main() {
  group('screenId', () {
    test('joins the path with "." and appends the query, sorted', () {
      expect(screenId(Uri.parse('/')), 'root');
      expect(screenId(Uri.parse('/orders/new')), 'orders.new');
      expect(screenId(Uri.parse('/feed?tab=saved&a=1')), 'feed.a-1.tab-saved');
      expect(screenId(Uri.parse('/a b/ü')), 'a_b._');
    });
  });

  group('planScreens', () {
    test('every subject is planned, essential once, on every value of every axis', () {
      final frames = planScreens(scenarios: _scenarios, axes: _axes);
      final subjects = {for (final f in frames) '${f.scenario.name} ${f.uri}'};
      expect(subjects, {'base /', 'base /orders/new', 'empty /orders/new'});
      // The essential set: each subject once, on every axis's reference value.
      final essential = frames.where((f) => f.essential).toList();
      expect(essential, hasLength(3));
      for (final f in essential) {
        expect(f.key['device'], 'desktop-1440');
        expect(f.key['brightness'], 'light');
      }
      for (final axis in _axes) {
        expect({for (final f in frames) f.key[axis.id]}, axis.values.toSet(), reason: axis.id);
      }
      // A frame's scenario and uri are the ones its key names.
      for (final f in frames) {
        expect(f.key['scenario'], f.scenario.name);
        expect(f.key[FrameKey.screenAxis], screenId(f.uri));
      }
      expect(frames.every((f) => f.key['variant'] == null), isTrue);
    });

    test('variants are an axis only when there are some', () {
      final frames = planScreens(scenarios: _scenarios, axes: _axes, variants: ['a', 'b']);
      expect({for (final f in frames) f.key['variant']}, {'a', 'b'});
    });

    test('an axis a producer may not declare is refused', () {
      for (final id in reservedAxisIds) {
        expect(
          () => planScreens(
            scenarios: _scenarios,
            axes: [
              FrameAxis(id, ['x']),
            ],
          ),
          throwsArgumentError,
          reason: id,
        );
      }
      expect(reservedAxisIds, containsAll(['after', 'scroll', 'screen', 'scenario', 'variant']));
    });

    test('two scenarios of one name are planned on their own screens, each kept', () {
      final first = ScreenScenario('base', screens: [Uri.parse('/')]);
      final second = ScreenScenario('base', screens: [Uri.parse('/b')]);
      final frames = planScreens(scenarios: [first, second], axes: _axes);
      for (final f in frames) {
        expect(f.scenario, same(f.uri.path == '/' ? first : second), reason: '${f.key}');
      }
      expect({for (final f in frames) f.uri.path}, {'/', '/b'});
      // On one screen they would be one subject twice: refused by the planner.
      expect(() => planScreens(scenarios: [first, first], axes: _axes), throwsArgumentError);
    });

    test('two uris that spell one id are refused, naming both', () {
      expect(
        () => planScreens(
          scenarios: [
            ScreenScenario('base', screens: [Uri.parse('/a/b'), Uri.parse('/a.b')]),
          ],
          axes: _axes,
        ),
        throwsA(
          isA<ArgumentError>().having(
            (e) => '${e.message}',
            'message',
            allOf(contains('/a/b'), contains('/a.b')),
          ),
        ),
      );
    });
  });

  group('PlanRequest', () {
    test('plans the same frames from its JSON as from the same input in Dart', () {
      final fromJson = PlanRequest.fromJson(_request(), 'axes.json').plan();
      final direct = planScreens(scenarios: _scenarios, axes: _axes);
      expect(fromJson.map((f) => '${f.key}'), direct.map((f) => '${f.key}'));
      expect(fromJson, hasLength(greaterThan(3)));
    });

    test('its answer gives each frame its key, values, scenario, uri and essential', () {
      final frames = PlanRequest.fromJson(_request()..['variants'] = ['a'], 'axes.json').plan();
      final answer = PlanRequest.answer(frames);
      expect(answer['format'], '1.0');
      final listed = (answer['frames']! as List).cast<JsonMap>();
      expect(listed, hasLength(frames.length));
      for (final (i, f) in listed.indexed) {
        expect(FrameKey.parse(f['key']! as String), frames[i].key);
        expect(f['values'], frames[i].key.values);
        expect(f['scenario'], frames[i].scenario.name);
        expect(f['uri'], '${frames[i].uri}');
        expect(f['essential'], frames[i].essential);
      }
      expect(listed.where((f) => f['essential'] == true), hasLength(3));
    });

    test('a field it does not read is refused, naming it', () {
      expect(
        () => PlanRequest.fromJson(_request()..['variant'] = ['a'], 'axes.json'),
        throwsA(isFormatException.having((e) => e.message, 'message', contains('variant'))),
      );
    });

    test('a missing format, or a major it does not read, is refused', () {
      expect(
        () => PlanRequest.fromJson(_request()..remove('format'), 'axes.json'),
        throwsFormatException,
      );
      expect(
        () => PlanRequest.fromJson(_request()..['format'] = '2.0', 'axes.json'),
        throwsA(isFormatException.having((e) => e.message, 'message', contains('2.0'))),
      );
      expect(PlanRequest.fromJson(_request()..['format'] = '1.3', 'axes.json').axes, hasLength(2));
    });

    test('a screen that is not a path, or an axis that is not valid, is refused, naming where', () {
      final notPath = _request();
      ((notPath['scenarios']! as List)[0] as JsonMap)['screens'] = ['orders'];
      expect(
        () => PlanRequest.fromJson(notPath, 'axes.json'),
        throwsA(
          isFormatException.having(
            (e) => e.message,
            'message',
            contains('scenarios[0].screens[0]'),
          ),
        ),
      );
      final emptyAxis = _request();
      ((emptyAxis['axes']! as List)[1] as JsonMap)['values'] = <String>[];
      expect(
        () => PlanRequest.fromJson(emptyAxis, 'axes.json'),
        throwsA(isFormatException.having((e) => e.message, 'message', contains('axes[1]'))),
      );
      final badName = _request();
      ((badName['scenarios']! as List)[1] as JsonMap)['name'] = 'signed in';
      expect(
        () => PlanRequest.fromJson(badName, 'axes.json'),
        throwsA(isFormatException.having((e) => e.message, 'message', contains('scenarios[1]'))),
      );
      final noScreens = _request();
      ((noScreens['scenarios']! as List)[1] as JsonMap)['screens'] = <String>[];
      expect(() => PlanRequest.fromJson(noScreens, 'axes.json'), throwsFormatException);
    });
  });
}
