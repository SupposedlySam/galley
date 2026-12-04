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
      featureOf: galley.feature,
    );
    expect(galley.reads, isEmpty, reason: 'a base is found by features alone, no round read whole');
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
      expect(galley.featureReads, {4: 1, 3: 1}, reason: 'rounds 1 and 2 are not needed to find it');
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
      expect(galley.featureReads.keys, everyElement(lessThan(3)));
      expect(galley.featureReads, isNotEmpty);
    });

    test('is the newest round before it of another feature or none, said as not approved, '
        'when none is approved', () async {
      final (base, galley) = await baseOf(5, cart: {4, 5}, other: {3}, verdicts: [approve(4)]);
      expect(base, const BaseRound(3, approved: false));
      expect(galley.featureReads, {
        4: 1,
        3: 1,
      }, reason: 'each feature read once, though 4 is asked twice');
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
        'Compared with round 3, the newest approved round before it of another feature or of '
        'none: 0 changed · 0 new · 0 gone · 0 not compared · 0 the same.',
      );
      expect(
        said(const BaseRound(4, approved: false)),
        'Compared with round 4, not approved (no earlier round of another feature, or of none, is '
        'approved): 0 changed · 0 new · 0 gone · 0 not compared · 0 the same.',
      );
      expect(
        said(const NoBase('round 1 is the first')),
        'Compared with no round (round 1 is the first), so every frame is new to it: '
        '0 changed · 0 new · 0 gone · 0 not compared · 0 the same.',
      );
      expect(
        said(const ChosenRound(2, approved: true)),
        'Compared with round 2, as chosen, approved: '
        '0 changed · 0 new · 0 gone · 0 not compared · 0 the same.',
      );
      expect(
        said(const ChosenRound(5, approved: false)),
        'Compared with round 5, as chosen, not approved: '
        '0 changed · 0 new · 0 gone · 0 not compared · 0 the same.',
      );
    });

    test('is a chosen round never equal to the rule\'s base of the same round', () {
      expect(const ChosenRound(2, approved: true), isNot(const BaseRound(2, approved: true)));
      expect(const BaseRound(2, approved: true), isNot(const ChosenRound(2, approved: true)));
      expect(const ChosenRound(2, approved: true), const ChosenRound(2, approved: true));
      expect(const ChosenRound(2, approved: true), isNot(const ChosenRound(2, approved: false)));
      expect(const ChosenRound(2, approved: true), isNot(const ChosenRound(3, approved: true)));
    });

    test('gives an agent its base, every count, and each frame it touched with how', () {
      final changes = [
        FrameChanged(_key('a')),
        FrameSame(_key('b')),
        FrameAdded(_key('c')),
        FrameUncompared(_key('d'), 'no digest'),
        FrameGone(_key('e')),
        FrameGone(_key('f')),
        FrameChanged(_key('g'), how: 'a tap on "Save" goes to /home'),
        FrameSame(_key('h'), pixelsAlone: 'no semantics'),
        FrameSame(_key('i'), pixelsAlone: 'no semantics'),
      ];
      expect(FeatureTouched(const BaseRound(2, approved: false), changes).toJson(), {
        'base': {'round': 2, 'approved': false},
        'counts': {
          'changed': 2,
          'new': 1,
          'gone': 2,
          'uncompared': 1,
          'same': 3,
          'unseen': 1,
          'pixels_alone': 2,
        },
        'touched': [
          {'frame': '${_key('a')}', 'change': 'changed'},
          {'frame': '${_key('c')}', 'change': 'new'},
          {'frame': '${_key('d')}', 'change': 'uncompared', 'why': 'no digest'},
          {
            'frame': '${_key('g')}',
            'change': 'changed',
            'unseen': true,
            'how': 'a tap on "Save" goes to /home',
          },
        ],
      });
      expect(FeatureTouched(const ChosenRound(3, approved: true), const []).toJson()['base'], {
        'round': 3,
        'approved': true,
        'chosen': true,
      });
      expect(FeatureTouched(const NoBase('round 1 is the first'), const []).toJson(), {
        'base': {'none': 'round 1 is the first'},
        'counts': {
          'changed': 0,
          'new': 0,
          'gone': 0,
          'uncompared': 0,
          'same': 0,
          'unseen': 0,
          'pixels_alone': 0,
        },
        'touched': <Object>[],
      });
    });
  });

  group('featureTouched (DESIGN D37)', () {
    test('compares the round with its base, found by features and read whole once', () async {
      final rounds = {
        1: await _round({'a': _d('1'), 'b': _d('2')}),
        2: await _round({'a': _d('9'), 'c': _d('3')}, feature: 'cart'),
      };
      final reads = <int>[], asked = <int>[];
      final touched = await featureTouched(
        [1, 2],
        Approvals.of([RoundVerdict(round: 1, kind: VerdictKind.approved, by: 'Rae', at: _at)]),
        shownN: 2,
        shown: rounds[2]!,
        featureOf: (n) async => rounds[(asked..add(n)).last]!.feature,
        read: (n) async => rounds[(reads..add(n)).last]!,
      );
      expect(touched!.base, const BaseRound(1, approved: true));
      expect(touched.changes.map((c) => '$c'), [
        for (final c in [FrameChanged(_key('a')), FrameAdded(_key('c')), FrameGone(_key('b'))])
          '$c',
      ]);
      expect(asked, [1], reason: 'its feature, to find the base');
      expect(reads, [1], reason: 'read whole only to compare');
    });

    group('against a chosen round', () {
      late Map<int, StoredRound> rounds;
      late List<int> reads;
      setUp(() async {
        // 1 approved, of no feature; 2 and 3 of cart. The rule compares 3 with 1.
        rounds = {
          1: await _round({'a': _d('1'), 'b': _d('2')}),
          2: await _round({'a': _d('9'), 'b': _d('2'), 'c': _d('3')}, feature: 'cart'),
          3: await _round({'a': _d('9'), 'b': _d('7'), 'c': _d('3')}, feature: 'cart'),
        };
        reads = [];
      });
      Future<FeatureTouched?> against(int? n) => featureTouched(
        [1, 2, 3],
        Approvals.of([RoundVerdict(round: 1, kind: VerdictKind.approved, by: 'Rae', at: _at)]),
        shownN: 3,
        shown: rounds[3]!,
        featureOf: (n) async => rounds[n]!.feature,
        read: (n) async => rounds[(reads..add(n)).last]!,
        against: n,
      );

      test('compares with it, even one of the feature itself, and reads no feature', () async {
        final touched = await featureTouched(
          [1, 2, 3],
          Approvals.of(const []),
          shownN: 3,
          shown: rounds[3]!,
          featureOf: (n) => fail('no base to find: round $n'),
          read: (n) async => rounds[(reads..add(n)).last]!,
          against: 2,
        );
        expect(touched!.base, const ChosenRound(2, approved: false));
        expect(touched.changes.map((c) => '$c'), [
          for (final c in [FrameSame(_key('a')), FrameChanged(_key('b')), FrameSame(_key('c'))])
            '$c',
        ]);
        expect(touched.touched, [_key('b')], reason: 'only what changed since round 2');
        expect(reads, [2]);
      });

      test('says whether the chosen round is approved', () async {
        final touched = await against(1);
        expect(touched!.base, const ChosenRound(1, approved: true));
        expect(touched.touched, [_key('a'), _key('b'), _key('c')]);
      });

      test('is the rule\'s base without one', () async {
        expect((await against(null))!.base, const BaseRound(1, approved: true));
      });

      test('refuses a round that is not a finished one before it, reading nothing', () async {
        for (final n in [3, 4, 0]) {
          await expectLater(
            against(n),
            throwsA(isA<ArgumentError>().having((e) => e.invalidValue, 'value', n)),
            reason: 'round $n',
          );
        }
        expect(reads, isEmpty);
      });
    });

    test('is every frame new when there is no base', () async {
      final shown = await _round({'a': _d('1'), 'b': null}, feature: 'cart');
      final touched = await featureTouched(
        [1],
        Approvals.of(const []),
        shownN: 1,
        shown: shown,
        featureOf: (n) => fail('no feature to read: round $n'),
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
          featureOf: (n) => fail('no feature to read: round $n'),
          read: (n) => fail('nothing to read: round $n'),
        ),
        isNull,
      );
    });

    test('refuses in the words of a base round, or a feature, that does not read', () async {
      final shown = await _round({'a': _d('1')}, feature: 'cart');
      Future<FeatureTouched?> touched({
        required Future<RoundFeature?> Function(int) featureOf,
        required Future<StoredRound> Function(int) read,
      }) => featureTouched(
        [1, 2],
        Approvals.of(const []),
        shownN: 2,
        shown: shown,
        featureOf: featureOf,
        read: read,
      );
      Matcher refused(String why) =>
          throwsA(isA<Refused>().having((e) => e.message, 'message', why));
      await expectLater(
        touched(
          featureOf: (n) async => null,
          read: (n) async => throw const Refused.damaged('round 1 is cut short'),
        ),
        refused('round 1 is cut short'),
      );
      await expectLater(
        touched(
          featureOf: (n) async => throw const Refused.damaged('round 1: feature.json is not JSON'),
          read: (n) => fail('no base to read: round $n'),
        ),
        refused('round 1: feature.json is not JSON'),
      );
    });
  });
}

final _at = DateTime.utc(2026, 12, 3);
