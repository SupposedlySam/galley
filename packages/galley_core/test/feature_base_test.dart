import 'package:galley_core/galley_core.dart';
import 'package:test/test.dart';

import 'galley_test.dart' show MemoryGalley;

void main() {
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
