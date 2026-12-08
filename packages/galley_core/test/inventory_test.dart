import 'package:galley_core/galley_core.dart';
import 'package:test/test.dart';

import 'rounds.dart';
import 'trees.dart';

/// A galley of rounds held in memory: each round has frame [home], rendered with an image and
/// [homeTree], and frame [broken], an error frame with neither.
final class _Inventory implements Galley {
  _Inventory({this.numbers = const [1, 2, 3], this.features = const {}, this.given = const []});

  final List<int> numbers;
  final Map<int, RoundFeature> features;
  final List<RoundVerdict> given;

  static final home = FrameKey({'screen': 'home'}), broken = FrameKey({'screen': 'broken'});

  // A card holding a button that runs past the card's right edge, and a label beside it.
  static final homeTree = tree([
    root,
    node([0], 'Card', rect: const LogicalRect(0, 0, 200, 100)),
    node([0, 0], 'FilledButton', rect: const LogicalRect(150, 10, 100, 40), key: 'buy'),
    node([0, 1], 'Text', rect: const LogicalRect(10, 10, 100, 20), label: 'Price'),
  ]);

  @override
  Future<List<int>> rounds() async => numbers;

  @override
  Future<StoredRound> round(int n) async {
    if (!numbers.contains(n)) throw RoundFileMissing('rounds/$n/index.json');
    final rendered = frameRecord(home, tree: 'trees/home.json');
    final error = frameRecord(broken, status: FrameStatus.error, errors: ['threw'], tree: null);
    return StoredRound.read(
      MemoryRoundFiles({
        'index.json': RoundManifest(
          frames: ['records/0.json', 'records/1.json'],
          planned: 2,
        ).toJson(),
        'records/0.json': rendered.toJson()..['image'] = 'frames/home.png',
        'records/1.json': error.toJson(),
        'trees/home.json': homeTree.toJson(),
        if (features[n] case final f?) 'feature.json': f.toJson(),
      }),
    );
  }

  @override
  Future<RoundFeature?> feature(int n) async => features[n];

  @override
  FileAt file(int n, String path) => FileAt(Uri.parse('file:///g/rounds/$n/$path'));

  @override
  Future<List<RoundVerdict>> verdicts() async => given;

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError('$invocation');
}

String _named(int n, String path) => '/cache/$n/$path';

Matcher _refused(RefusalKind kind, String saying) => throwsA(
  isA<Refused>()
      .having((r) => r.kind, 'kind', kind)
      .having((r) => r.message, 'message', contains(saying)),
);

void main() {
  final checkout = RoundFeature('checkout', branch: 'feat/checkout');
  final at = DateTime.utc(2026, 12, 7);

  group('roundsListed', () {
    test('lists every round with its feature and whether it is approved', () async {
      final g = _Inventory(
        features: {2: checkout, 3: RoundFeature('search')},
        given: [
          RoundVerdict(round: 2, kind: VerdictKind.approved, by: 'ana', at: at),
          RoundVerdict(round: 3, kind: VerdictKind.changesAsked, by: 'ana', at: at),
        ],
      );
      expect(await roundsListed(g), {
        'newest': 3,
        'rounds': [
          {'round': 1, 'feature': null, 'approved': false},
          {'round': 2, 'feature': checkout.toJson(), 'approved': true},
          {
            'round': 3,
            'feature': {'name': 'search'},
            'approved': false,
          },
        ],
      });
    });

    test('a galley with no round says so, as no newest and no rounds', () async {
      expect(await roundsListed(_Inventory(numbers: [])), {'newest': null, 'rounds': <Object>[]});
    });
  });

  group('roundFor', () {
    // Checkout was pushed twice, search between; round 4 names no feature.
    final g = _Inventory(
      numbers: [1, 2, 3, 4],
      features: {1: checkout, 2: RoundFeature('search'), 3: checkout},
    );

    test('is the newest round, the round given, or the newest naming the feature', () async {
      expect(await roundFor(g), 4);
      expect(await roundFor(g, round: 2), 2);
      expect(await roundFor(g, feature: 'search'), 2);
      expect(await roundFor(g, feature: 'checkout'), 3);
    });

    test('refuses a galley with no round, a round not finished, and both', () async {
      expect(roundFor(_Inventory(numbers: [])), _refused(RefusalKind.missing, 'no finished'));
      expect(roundFor(g, round: 5), _refused(RefusalKind.missing, 'the newest is 4'));
      expect(roundFor(g, round: 1, feature: 'checkout'), _refused(RefusalKind.invalid, 'not both'));
    });

    test('refuses a feature no round names, and says which they name', () async {
      expect(
        roundFor(g, feature: 'cart'),
        _refused(RefusalKind.missing, '"cart"; rounds name checkout, search'),
      );
    });
  });

  group('framesListed', () {
    test('lists every frame, with its image as named and whether it has a tree', () async {
      final g = _Inventory(features: {2: checkout});
      final listed = await framesListed(g, 2, image: _named);
      expect(listed['round'], 2);
      expect(listed['feature'], checkout.toJson());
      final frames = listed['frames']! as List;
      expect(
        [for (final f in frames) (f as Map)..remove('record')],
        [
          {
            'key': '${_Inventory.home}',
            'status': 'rendered',
            'image': '/cache/2/frames/home.png',
            'tree': true,
          },
          {'key': '${_Inventory.broken}', 'status': 'error', 'image': null, 'tree': false},
        ],
      );
    });

    test('without a namer, names no image, and says why', () async {
      final listed = await framesListed(_Inventory(), 1, image: null, imagesUnnamed: 'on a server');
      expect(listed['images'], 'on a server');
      expect(
        [for (final f in listed['frames']! as List) (f as Map).containsKey('image')],
        [false, false],
      );
      expect((await framesListed(_Inventory(), 1, image: _named)).containsKey('images'), isFalse);
    });

    test('carries each record as the round keeps it', () async {
      final g = _Inventory();
      final stored = await g.round(1);
      final listed = await framesListed(g, 1, image: _named);
      expect(
        [for (final f in listed['frames']! as List) (f as Map)['record']],
        [for (final f in stored.frames) f.record.toJson()],
      );
    });
  });

  group('treeListed', () {
    final g = _Inventory();

    test('lists every node by the path mark --node takes, with the image scale', () async {
      final listed = await treeListed(g, 1, _Inventory.home, image: _named);
      expect(listed['round'], 1);
      expect(listed['frame'], '${_Inventory.home}');
      expect(listed['image'], '/cache/1/frames/home.png');
      expect(listed['pixel_ratio'], DeviceProfile.pixel7.pixelRatio);
      expect(listed['bounds'], _Inventory.homeTree.bounds.toJson());
      expect(listed.containsKey('at'), isFalse);
      expect(
        [for (final n in listed['nodes']! as List) (n as Map)['node']],
        ['', '0', '0.0', '0.1'],
      );
      expect(
        [for (final n in listed['nodes']! as List) (n as Map)..remove('node')],
        [for (final n in _Inventory.homeTree.nodes) n.toJson()],
      );
    });

    test('with a point, lists the nodes under it, deepest first', () async {
      List<Object?> paths(JsonMap listed) => [
        for (final n in listed['at']! as List) (n as Map)['node'],
      ];
      // On the button and the card.
      expect(paths(await treeListed(g, 1, _Inventory.home, image: _named, at: (x: 160, y: 20))), [
        '0.0',
        '0',
        '',
      ]);
      // On the button where it runs past the card: the card is not under the point.
      expect(paths(await treeListed(g, 1, _Inventory.home, image: _named, at: (x: 240, y: 20))), [
        '0.0',
        '',
      ]);
      // On the label.
      expect(paths(await treeListed(g, 1, _Inventory.home, image: _named, at: (x: 20, y: 15))), [
        '0.1',
        '0',
        '',
      ]);
      // Outside the screen: nothing, said as an empty list, not left out.
      expect(
        (await treeListed(g, 1, _Inventory.home, image: _named, at: (x: 900, y: 15)))['at'],
        isEmpty,
      );
    });

    test('refuses a frame the round does not have, and a frame with no tree', () async {
      expect(
        treeListed(g, 1, FrameKey({'screen': 'gone'}), image: _named),
        _refused(RefusalKind.missing, 'round 1 has no frame'),
      );
      expect(
        treeListed(g, 1, _Inventory.broken, image: _named),
        _refused(RefusalKind.missing, 'no widget tree: it is an error frame'),
      );
    });
  });
}
