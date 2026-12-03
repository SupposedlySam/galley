import 'package:galley_core/galley_core.dart';
import 'package:test/test.dart';

import 'galley_test.dart' show MemoryGalley;
import 'rounds.dart';

void main() {
  _touchedTests();
  final at = DateTime.utc(2026, 12, 3);
  RoundVerdict said(int round, VerdictKind kind, {String by = 'Rae'}) =>
      RoundVerdict(round: round, kind: kind, by: by, at: at);
  RoundVerdict approve(int round) => said(round, VerdictKind.approved);

  /// The base of round [shown], of feature `cart`, in a galley of [numbers] whose rounds named
  /// in [cart] and [other] were pushed for `cart` and `menu`, the rest for none.
  Future<(FeatureBase, MemoryGalley)> baseOf(
    int shown, {
    List<int> numbers = const [1, 2, 3, 4, 5],
    Set<int> cart = const {},
    Set<int> other = const {},
    List<RoundVerdict> verdicts = const [],
    Map<int, Object> unreadable = const {},
  }) async {
    final galley = MemoryGalley(
      const [],
      numbers: numbers,
      unreadable: unreadable,
      features: {
        for (final n in cart) n: RoundFeature('cart'),
        for (final n in other) n: RoundFeature('menu'),
      },
    );
    final base = await featureBase(
      numbers,
      Approvals.of(verdicts),
      shown: shown,
      feature: 'cart',
      read: galley.round,
    );
    return (base, galley);
  }

  group('featureBase (DESIGN D37)', () {
    test('is the newest approved round before it of another feature or none, reading only the '
        'approved rounds', () async {
      // 4 is approved and newer, but is the feature's own; 1 is approved and older.
      final (base, galley) = await baseOf(
        5,
        cart: {2, 4, 5},
        verdicts: [approve(1), approve(3), approve(4)],
      );
      expect(base, const BaseRound(3, approved: true));
      expect(galley.reads, {4: 1, 3: 1}, reason: 'rounds 1 and 2 are not needed to find it');
    });

    test("is another feature's approved round as readily as one of none", () async {
      final (base, _) = await baseOf(4, cart: {4}, other: {2}, verdicts: [approve(2)]);
      expect(base, const BaseRound(2, approved: true));
    });

    test('takes no round where someone asked for changes as approved', () async {
      final (base, _) = await baseOf(
        4,
        cart: {4},
        verdicts: [
          approve(1),
          approve(3),
          said(3, VerdictKind.changesAsked, by: 'Cy'),
        ],
      );
      expect(base, const BaseRound(1, approved: true));
    });

    test('looks at no round after it', () async {
      final (base, galley) = await baseOf(3, cart: {3}, verdicts: [approve(4), approve(5)]);
      expect(base, const BaseRound(2, approved: false));
      expect(galley.reads.keys, everyElement(lessThan(3)));
    });

    test('is the newest round before it of another feature or none, said as not approved, '
        'when none is approved', () async {
      final (base, galley) = await baseOf(5, cart: {4, 5}, other: {3}, verdicts: [approve(4)]);
      expect(base, const BaseRound(3, approved: false));
      expect(galley.reads, {4: 1, 3: 1}, reason: 'each round read once, though 4 is asked twice');
    });

    test(
      'is none, saying why, when every round before it is of the feature, or there is none',
      () async {
        expect(
          (await baseOf(3, cart: {1, 2, 3}, verdicts: [approve(1)])).$1,
          const NoBase('every round before round 3 was pushed for cart'),
        );
        expect(
          (await baseOf(2, cart: {1, 2})).$1,
          const NoBase('every round before round 2 was pushed for cart'),
          reason: 'one round before it is not none',
        );
        expect((await baseOf(1, cart: {1})).$1, const NoBase('round 1 is the first'));
        expect(
          (await baseOf(4, numbers: [4, 7], cart: {4})).$1,
          const NoBase('round 4 is the first'),
          reason: 'the first there is, whatever its number',
        );
      },
    );

    test('stops at a round that does not read, in its words, rather than pass over it', () async {
      await expectLater(
        baseOf(5, cart: {5}, unreadable: {4: const Refused.damaged('round 4 is cut short')}),
        throwsA(isA<Refused>().having((e) => e.message, 'message', 'round 4 is cut short')),
      );
    });
  });
}

FrameKey _key(String screen) => FrameKey({'screen': screen});

/// A round of [frames], each a screen and its pixels' digest (null for none), pushed for
/// [feature].
Future<StoredRound> _round(Map<String, String?> frames, {String? feature}) => StoredRound.read(
  MemoryRoundFiles({
    'index.json': RoundManifest(
      frames: [for (final s in frames.keys) 'records/$s.json'],
      planned: frames.length,
    ).toJson(),
    for (final MapEntry(key: s, value: pixels) in frames.entries)
      'records/$s.json': {
        ...frameRecord(_key(s), tree: null).toJson(),
        'image': 'frames/$s.png',
        'pixels': ?pixels,
      },
    if (feature != null) 'feature.json': RoundFeature(feature).toJson(),
  }),
);

String _d(String c) => c * 64;

void _touchedTests() {
  group('FeatureTouched (DESIGN D37)', () {
    test('touches a frame added, changed or not compared, and no frame the same or gone', () {
      final changes = [
        FrameAdded(_key('a')),
        FrameChanged(_key('b')),
        FrameUncompared(_key('c'), 'no digest'),
        FrameSame(_key('d')),
        FrameGone(_key('e')),
      ];
      expect(
        [for (final c in changes) FeatureTouched.touches(c)],
        [true, true, true, false, false],
      );
      expect(FeatureTouched(const NoBase('x'), changes).touched, [_key('a'), _key('b'), _key('c')]);
    });

    test('says its base and every count in words', () {
      String said(FeatureBase base) => FeatureTouched(base, const []).said;
      expect(
        said(const BaseRound(3, approved: true)),
        'Against round 3, the newest approved round before it of another feature or none: '
        '0 changed · 0 new · 0 gone · 0 not compared · 0 the same.',
      );
      expect(
        said(const BaseRound(4, approved: false)),
        'Against round 4, which is not approved: no round before it of another feature or none '
        'is: 0 changed · 0 new · 0 gone · 0 not compared · 0 the same.',
      );
      expect(
        said(const NoBase('round 1 is the first')),
        'Against no round, as round 1 is the first, so every frame is new to it: '
        '0 changed · 0 new · 0 gone · 0 not compared · 0 the same.',
      );
    });

    test('gives an agent its base, every count, and each frame it touched with how', () {
      final changes = [
        FrameChanged(_key('a')),
        FrameSame(_key('b')),
        FrameAdded(_key('c')),
        FrameUncompared(_key('d'), 'no digest'),
        FrameGone(_key('e')),
        FrameGone(_key('f')),
      ];
      expect(FeatureTouched(const BaseRound(2, approved: false), changes).toJson(), {
        'base': {'round': 2, 'approved': false},
        'counts': {'changed': 1, 'new': 1, 'gone': 2, 'uncompared': 1, 'same': 1},
        'touched': [
          {'frame': '${_key('a')}', 'change': 'changed'},
          {'frame': '${_key('c')}', 'change': 'new'},
          {'frame': '${_key('d')}', 'change': 'uncompared', 'why': 'no digest'},
        ],
      });
      expect(FeatureTouched(const NoBase('round 1 is the first'), const []).toJson(), {
        'base': {'none': 'round 1 is the first'},
        'counts': {'changed': 0, 'new': 0, 'gone': 0, 'uncompared': 0, 'same': 0},
        'touched': <Object>[],
      });
    });
  });

  group('featureTouched (DESIGN D37)', () {
    test('compares the round with its base, read once', () async {
      final rounds = {
        1: await _round({'a': _d('1'), 'b': _d('2')}),
        2: await _round({'a': _d('9'), 'c': _d('3')}, feature: 'cart'),
      };
      final reads = <int>[];
      final touched = await featureTouched(
        [1, 2],
        Approvals.of([RoundVerdict(round: 1, kind: VerdictKind.approved, by: 'Rae', at: _at)]),
        shownN: 2,
        shown: rounds[2]!,
        read: (n) async => rounds[(reads..add(n)).last]!,
      );
      expect(touched!.base, const BaseRound(1, approved: true));
      expect(touched.changes.map((c) => '$c'), [
        for (final c in [FrameChanged(_key('a')), FrameAdded(_key('c')), FrameGone(_key('b'))])
          '$c',
      ]);
      expect(reads, [1, 1], reason: 'once to find the base, once to compare');
    });

    test('is every frame new when there is no base', () async {
      final shown = await _round({'a': _d('1'), 'b': null}, feature: 'cart');
      final touched = await featureTouched(
        [1],
        Approvals.of(const []),
        shownN: 1,
        shown: shown,
        read: (n) => fail('nothing to read: round $n'),
      );
      expect(touched!.base, const NoBase('round 1 is the first'));
      expect(touched.touched, [_key('a'), _key('b')]);
    });

    test('is null, and reads nothing, for a round pushed for no feature', () async {
      final shown = await _round({'a': _d('1')});
      expect(
        await featureTouched(
          [1, 2],
          Approvals.of(const []),
          shownN: 2,
          shown: shown,
          read: (n) => fail('nothing to read: round $n'),
        ),
        isNull,
      );
    });

    test('refuses in the words of a base round that does not read', () async {
      final shown = await _round({'a': _d('1')}, feature: 'cart');
      await expectLater(
        featureTouched(
          [1, 2],
          Approvals.of(const []),
          shownN: 2,
          shown: shown,
          read: (n) async => throw const Refused.damaged('round 1 is cut short'),
        ),
        throwsA(isA<Refused>().having((e) => e.message, 'message', 'round 1 is cut short')),
      );
    });
  });
}

final _at = DateTime.utc(2026, 12, 3);
