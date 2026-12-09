import 'package:galley_core/galley_core.dart';
import 'package:test/test.dart';

import 'rounds.dart';
import 'trees.dart';

/// A galley held in memory: two rounds, where round 2's frame `a` has an image and round 1's
/// frame `b` has none, and the marks given, each placed in the round given (null: none).
final class MemoryGalley implements Galley {
  MemoryGalley(
    this.placed, {
    this.base = 'file:///g/rounds',
    this.damaged = const [],
    this.features = const {},
    this.given = const [],
    Recorded<List<String>>? known,
    this.numbers = const [1, 2],
    this.unreadable = const {},
    this.unreadableWhole = const {},
  }) : known = known ?? Unrecorded('not known in memory');

  /// What [reviewers] answers.
  final Recorded<List<String>> known;

  /// The finished rounds, in order.
  final List<int> numbers;

  /// What reading each round named here throws.
  final Map<int, Object> unreadable;

  /// What reading each round named here whole throws, though its feature reads.
  final Map<int, Object> unreadableWhole;

  final List<PlacedMark> placed;

  /// The feature each round was pushed for; a round not named here names none.
  final Map<int, RoundFeature> features;
  final List<DamagedMark> damaged;
  final String base;

  /// The verdicts [verdicts] answers.
  final List<RoundVerdict> given;

  /// How many times each round was read whole.
  final reads = <int, int>{};

  /// How many times each round's feature was read alone.
  final featureReads = <int, int>{};

  static final a = FrameKey({'screen': 'a'}), b = FrameKey({'screen': 'b'});

  @override
  Future<List<int>> rounds() async => numbers;

  @override
  Future<StoredRound> round(int n) async {
    reads.update(n, (r) => r + 1, ifAbsent: () => 1);
    if (unreadable[n] ?? unreadableWhole[n] case final e?) return Future.error(e);
    final record = n == 2 ? frameRecord(a, tree: null) : frameRecord(b, tree: null);
    final files = {
      'index.json': RoundManifest(frames: ['records/0.json'], planned: 1).toJson(),
      'records/0.json': n == 2 ? (record.toJson()..['image'] = 'frames/a.png') : record.toJson(),
      if (features[n] case final f?) 'feature.json': f.toJson(),
    };
    return await StoredRound.read(MemoryRoundFiles(files));
  }

  @override
  Future<RoundFeature?> feature(int n) async {
    featureReads.update(n, (r) => r + 1, ifAbsent: () => 1);
    if (unreadable[n] case final e?) return Future.error(e);
    return features[n];
  }

  @override
  FileAt file(int n, String path) => FileAt(Uri.parse('$base/$n/$path'));

  @override
  Future<GalleyMarks> marks() async => GalleyMarks(placed, damaged: damaged);

  @override
  Future<({Mark mark, WidgetNode node, int round})> raise({
    required FrameKey frame,
    required PinTarget target,
    required String note,
    required String by,
  }) => throw UnimplementedError();

  @override
  Future<Mark> record(String id, MarkEvent Function(DateTime at) event) =>
      throw UnimplementedError();

  @override
  Future<int?> opened(int n, {required String by}) => throw UnimplementedError();

  @override
  Future<void> tried(Tried tried) => throw UnimplementedError();

  @override
  Future<List<Tried>> tries() => throw UnimplementedError();

  @override
  Future<RoundVerdict> giveVerdict({
    required int round,
    required VerdictKind kind,
    required String by,
    String? note,
    String? via,
  }) => throw UnimplementedError();

  @override
  Future<List<RoundVerdict>> verdicts() async => given;

  @override
  Future<Recorded<List<String>>> reviewers() async => known;
}

void main() {
  final at = DateTime.utc(2026, 11, 27);
  final answered = [
    Answered(
      Answer.wontFix(note: 'by design'),
      by: 'owner',
      at: at,
    ),
  ];
  PlacedMark placed(int? round, Mark m, {required int? raisedIn}) =>
      PlacedMark(round, Carried.raised(m), raisedIn: raisedIn);

  // m1 and m2 in round 2, on the frame with an image; m3 placed in no round; m4 in round 1, on
  // the frame without one. m2 is answered, so it waits on a reviewer, not on an answer. m1 was
  // raised on round 1, so where it was raised is not where it was last placed.
  List<PlacedMark> population() => [
    placed(2, markOn('m1', MemoryGalley.a), raisedIn: 1),
    placed(2, markOn('m2', MemoryGalley.a, history: answered), raisedIn: 2),
    placed(null, markOn('m3', MemoryGalley.a), raisedIn: null),
    placed(1, markOn('m4', MemoryGalley.b), raisedIn: 1),
  ];

  group('workItems', () {
    test('lists the marks waiting on an answer, or with all, every mark', () async {
      final g = MemoryGalley(population());
      expect([for (final i in (await workItems(g)).items) i['id']], ['m1', 'm3', 'm4']);
      expect(
        [for (final i in (await workItems(g, all: true)).items) i['id']],
        ['m1', 'm2', 'm3', 'm4'],
      );
    });

    test('with a feature, lists only the marks raised on its rounds, and names those raised on '
        'a round no galley recorded (DESIGN D33)', () async {
      final g = MemoryGalley(population(), features: {1: RoundFeature('checkout-v2')});
      List<Object?> ids(WorkItems w) => [for (final i in w.items) i['id']];
      List<(String, String)> unknown(WorkItems w) => [
        for (final u in w.featureUnknown) (u.id, u.why),
      ];
      const why = 'the round it was raised on is not recorded';

      final waiting = await workItems(g, feature: 'checkout-v2');
      expect(ids(waiting), ['m1', 'm4'], reason: 'both raised on round 1; m3 on none known');
      expect(unknown(waiting), [('m3', why)]);
      expect(waiting.ofOtherFeatures, 0, reason: 'm2 is answered, so not looked at');
      // m2, raised on round 2, which names no feature, is answered: with all it is looked at,
      // and is left out as not of this feature, not as unknown.
      final every = await workItems(g, all: true, feature: 'checkout-v2');
      expect(ids(every), ['m1', 'm4']);
      expect(unknown(every), [('m3', why)]);
      expect(every.ofOtherFeatures, 1, reason: 'm2, raised on round 2');
      expect(every.toJson()['feature'], 'checkout-v2');
      expect(every.toJson()['of_other_features'], 1);
      expect(every.toJson()['feature_unknown'], [
        {'id': 'm3', 'why': why},
      ]);

      expect(every.featureAbsent, isNull);
      expect(every.toJson().keys, contains('feature_unknown'));
      expect(every.toJson().keys, isNot(contains('feature_absent')));

      final other = await workItems(g, all: true, feature: 'search');
      expect(ids(other), isEmpty);
      expect(unknown(other), [('m3', why)], reason: 'it may be of any feature');
      expect(other.ofOtherFeatures, 3, reason: 'm1, m2 and m4: all four counted, none twice');
      expect(other.featureAbsent?.toJson(), {
        'rounds': 2,
        'pushed_for': ['checkout-v2'],
        'unread': <Object?>[],
      });

      final unfiltered = await workItems(g, all: true);
      expect(ids(unfiltered), ['m1', 'm2', 'm3', 'm4']);
      expect(unfiltered.featureUnknown, isEmpty);
      expect(unfiltered.toJson().keys, ['latest_round', 'items', 'damaged']);
    });

    test('with a feature no round read was pushed for, says what each round was pushed for, '
        'and which did not read', () async {
      final g = MemoryGalley(
        [placed(7, markOn('m1', MemoryGalley.a), raisedIn: 1)],
        numbers: [1, 2, 3, 4, 5, 6, 7],
        features: {
          1: RoundFeature('checkout-v2'),
          3: RoundFeature('search'),
          5: RoundFeature('checkout-v2'),
          7: RoundFeature('onboarding'),
        },
        unreadable: {
          2: const Refused.damaged('round 2: records/0.json is not JSON'),
          4: const FormatException('feature.json: name is blank'),
          6: const RoundFileMissing('index.json'),
        },
      );
      final w = await workItems(g, feature: 'checkout v2');
      expect(w.items, isEmpty);
      final absent = w.featureAbsent!;
      expect(absent.rounds, 7);
      // Each named once, in order, whichever rounds named it; round 2 names none.
      expect(absent.pushedFor, ['checkout-v2', 'onboarding', 'search']);
      expect(
        [for (final u in absent.unread) (u.round, u.why)],
        [
          (6, 'it has no index.json'),
          (4, 'feature.json: name is blank'),
          (2, 'round 2: records/0.json is not JSON'),
        ],
      );
      expect(w.toJson()['feature_absent'], {
        'rounds': 7,
        'pushed_for': ['checkout-v2', 'onboarding', 'search'],
        'unread': [
          {'round': 6, 'why': 'it has no index.json'},
          {'round': 4, 'why': 'feature.json: name is blank'},
          {'round': 2, 'why': 'round 2: records/0.json is not JSON'},
        ],
      });
      expect(g.featureReads, {
        for (final n in [1, 2, 3, 4, 5, 6, 7]) n: 1,
      }, reason: 'each feature read once');
      expect(g.reads, isEmpty, reason: 'no round read whole to say which features there are');

      // A feature some round carries is found, newest first, and the reading stops there.
      final seen = MemoryGalley(
        [placed(7, markOn('m1', MemoryGalley.a), raisedIn: 1)],
        numbers: [1, 2, 3, 4, 5, 6, 7],
        features: {1: RoundFeature('checkout-v2'), 5: RoundFeature('search')},
        unreadable: {6: const RoundFileMissing('index.json')},
      );
      final found = await workItems(seen, feature: 'search');
      expect(found.items, isEmpty, reason: 'm1 was raised on round 1, of checkout-v2');
      expect(found.featureAbsent, isNull);
      expect(seen.featureReads, {1: 1, 7: 1, 6: 1, 5: 1});
      expect(seen.reads, isEmpty);
    });

    test('with a feature, a round that cannot be reached for a reason not its own is not '
        'listed as unread: the pull is refused', () async {
      const away = Refused.environment('the server no longer takes this session: sign in again');
      final g = MemoryGalley(const [], unreadable: {2: away});
      await expectLater(
        workItems(g, feature: 'search'),
        throwsA(isA<Refused>().having((r) => r.message, 'message', away.message)),
      );
      for (final other in [
        const Refused.missing('round 2 is gone'),
        const Refused.conflict('round 2 is not finished'),
        StateError('a bug'),
      ]) {
        await expectLater(
          workItems(MemoryGalley(const [], unreadable: {2: other}), feature: 'search'),
          throwsA(same(other)),
        );
      }
    });

    test('an absent feature is said with the rounds it was not found among', () async {
      String said(int rounds, List<String> pushedFor, List<(int, String)> unread) => FeatureAbsent(
        rounds,
        pushedFor,
        [for (final (n, why) in unread) UnreadRound(n, why)],
      ).said('x');
      expect(said(0, [], []), 'no round was pushed for feature "x": there are no rounds yet');
      expect(said(2, [], []), 'no round was pushed for feature "x"; no round names a feature');
      expect(
        said(3, ['a', 'b'], []),
        'no round was pushed for feature "x"; the rounds were pushed for a, b',
      );
      expect(
        said(3, [], [(3, 'it has no index.json'), (1, 'bad')]),
        'no round read was pushed for feature "x"; none read names a feature. 2 of the 3 rounds '
        'did not read, and may have been: round 3, it has no index.json; round 1, bad',
      );
      expect(
        said(3, ['a'], [(2, 'bad')]),
        'no round read was pushed for feature "x"; those read were pushed for a. 1 of the 3 '
        'rounds did not read, and may have been: round 2, bad',
      );
    });

    test('with a feature, reads the feature of each round a mark was raised on once, and reads '
        'whole only the rounds a listed mark was placed in', () async {
      final g = MemoryGalley(population(), features: {1: RoundFeature('checkout-v2')});
      await workItems(g, all: true, feature: 'checkout-v2');
      expect(g.featureReads, {1: 1, 2: 1}, reason: 'm1 and m4 were raised on 1, m2 on 2');
      expect(g.reads, {2: 1, 1: 1}, reason: 'm1, listed, is placed in 2, and m4 in 1');

      // The feature's newest round is looked for newest first: round 3, asked by no mark, is
      // read for its feature, and the walk stops at round 1, which carries it. The features the
      // marks asked for are not read again, and round 1 is read whole once, for m4 and for what
      // it touched.
      final newer = MemoryGalley(
        population(),
        numbers: [1, 2, 3],
        features: {1: RoundFeature('checkout-v2')},
      );
      final w = await workItems(newer, feature: 'checkout-v2');
      expect(w.featureAbsent, isNull);
      expect(w.featureNewest?.round, 1);
      expect(newer.featureReads, {1: 1, 2: 1, 3: 1});
      expect(newer.reads, {2: 1, 1: 1});
    });

    test('with a feature, says what its newest round touched, which need not be the galley\'s '
        'newest, or why that is not known (DESIGN D37)', () async {
      Future<Object?> of(MemoryGalley g) async =>
          (await workItems(g, feature: 'cart')).toJson()['feature_newest'];
      // Round 1 has frame b and round 2 frame a ([MemoryGalley.round]); round 3, the galley's
      // newest, names no feature, so round 2 is cart's newest, compared with round 1.
      final cart = {2: RoundFeature('cart')};
      final touched = {
        'round': 2,
        'touched': {
          'value': {
            'base': {'round': 1, 'approved': false},
            'counts': {
              'changed': 0,
              'new': 1,
              'gone': 1,
              'uncompared': 0,
              'same': 0,
              'unseen': 0,
              'pixels_alone': 0,
            },
            'touched': [
              {'frame': '${MemoryGalley.a}', 'change': 'new'},
            ],
          },
        },
      };
      expect(await of(MemoryGalley(const [], features: cart, numbers: const [1, 2, 3])), touched);
      // As `galley status` says it of the newest round, in the same words.
      final newest = MemoryGalley(const [], features: cart);
      expect(await of(newest), touched);
      expect((await galleyStatus(newest)).toJson()['newest_feature'], touched['touched']);

      // A round it is compared with does not read: not known, in its reader's words.
      expect(
        await of(
          MemoryGalley(
            const [],
            features: cart,
            unreadable: {1: const Refused.damaged('round 1 is cut short')},
          ),
        ),
        {
          'round': 2,
          'touched': {'unknown': 'round 1 is cut short'},
        },
      );
      // A newer round does not read, and may be cart's newest: round 2 is found, but what it
      // touched is not said as if it were the newest.
      expect(
        await of(
          MemoryGalley(
            const [],
            features: cart,
            numbers: const [1, 2, 3],
            unreadable: {3: const FormatException('feature.json: name is blank')},
          ),
        ),
        {
          'round': 2,
          'touched': {
            'unknown':
                'a newer round does not read, and may be its newest: round 3, '
                'feature.json: name is blank',
          },
        },
      );

      // Its own round does not read whole, though its feature does: not known, and said.
      expect(
        await of(
          MemoryGalley(
            const [],
            features: cart,
            unreadableWhole: {2: const Refused.damaged('records/0.json is cut short')},
          ),
        ),
        {
          'round': 2,
          'touched': {'unknown': 'round 2 does not read: records/0.json is cut short'},
        },
      );

      // None without a feature, and none when no round carries it, which is said instead.
      expect((await workItems(newest)).toJson().keys, isNot(contains('feature_newest')));
      final absent = await workItems(newest, feature: 'search');
      expect(absent.featureNewest, isNull);
      expect(absent.featureAbsent, isNotNull);
      expect(absent.toJson().keys, isNot(contains('feature_newest')));
    });

    test('names the image by the galley: a path for a file, the URL otherwise', () async {
      Future<List<Object?>> images(MemoryGalley g) async => [
        for (final i in (await workItems(g, all: true)).items) i['image'],
      ];
      // m3 has no round to look in, and m4's frame has no image: null, not a guess.
      expect(await images(MemoryGalley(population())), [
        '/g/rounds/2/frames/a.png',
        '/g/rounds/2/frames/a.png',
        null,
        null,
      ]);
      expect(await images(MemoryGalley(population(), base: 'https://galley.test/r')), [
        'https://galley.test/r/2/frames/a.png',
        'https://galley.test/r/2/frames/a.png',
        null,
        null,
      ]);
    });

    test('names it by imageAt when given', () async {
      final items = (await workItems(
        MemoryGalley(population()),
        imageAt: (n, image) => 'round $n: $image',
      )).items;
      expect(items.map((i) => i['image']), ['round 2: frames/a.png', null, null]);
    });

    test('reads each round once, however many of its marks are listed', () async {
      final g = MemoryGalley(population());
      await workItems(g, all: true);
      expect(g.reads, {2: 1, 1: 1});
    });

    test('is what PlacedMark.fromJson reads back', () async {
      final items = (await workItems(MemoryGalley(population()), all: true)).items;
      final back = [for (final (i, item) in items.indexed) PlacedMark.fromJson(item, 'item $i')];
      expect(
        [
          for (final p in back)
            (p.round, p.raisedIn, p.mark.id, p.mark.status, p.carried.placement.name),
        ],
        [
          (2, 1, 'm1', MarkStatus.open, 'raised'),
          (2, 2, 'm2', MarkStatus.answered, 'raised'),
          (null, null, 'm3', MarkStatus.open, 'raised'),
          (1, 1, 'm4', MarkStatus.open, 'raised'),
        ],
      );
      expect(items.first.keys, [
        'id',
        'status',
        'round',
        'raised_in',
        'frame',
        'placement',
        'where',
        'anchor',
        'image',
        'mark',
      ]);
    });
  });

  group('a mark on the screen after a tap (DESIGN D23)', () {
    final before = FrameKey({'screen': 'home', 'device': 'pixel-7'});
    FrameKey afterKey(String v) => before.withValue(FrameKey.afterAxis, v);
    Hotspot tap(String id, String after) => Hotspot(
      id: id,
      rect: const LogicalRect(0, 0, 40, 40),
      label: 'Size guide',
      leads: ChangesHere.captured(after),
    );
    final guide = tap('lib/home.dart:40:12#0', 'aaaa');
    Future<StoredRound> roundWith(List<FrameRecord> records, {String? image}) => StoredRound.read(
      MemoryRoundFiles({
        'index.json': RoundManifest(
          frames: [for (var i = 0; i < records.length; i++) 'records/$i.json'],
          planned: records.length,
        ).toJson(),
        for (final (i, r) in records.indexed)
          'records/$i.json': image == null ? r.toJson() : (r.toJson()..['image'] = image),
      }),
    );

    test('tapsOf reads a raised mark\'s tap from its round, and only those rounds', () async {
      final onAfter = PlacedMark(3, Carried.raised(markOn('m', afterKey('aaaa'))), raisedIn: 3);
      final onScreen = PlacedMark(4, Carried.raised(markOn('h', before)), raisedIn: 4);
      final known = PlacedMark(
        5,
        Carried.raised(markOn('k', afterKey('aaaa')), tap: guide),
        raisedIn: 5,
      );
      final unplaced = PlacedMark(
        null,
        Carried.raised(markOn('u', afterKey('aaaa'))),
        raisedIn: null,
      );
      final read = <int>[];
      final tapOf = await tapsOf([onAfter, onScreen, known, unplaced, onAfter], (n) async {
        read.add(n);
        return roundWith([frameRecord(before), frameRecord(afterKey('aaaa'), after: guide)]);
      });
      expect(read, [3], reason: 'once, and not for a mark whose tap is known or not on an after');
      expect(tapOf(onAfter.carried)?.id, guide.id);
      expect(tapOf(onScreen.carried), isNull);
      expect(tapOf(unplaced.carried), isNull);
    });

    test(
      'a work item says the frame the mark is in now, its tap, and that frame\'s image',
      () async {
        final moved = tap('lib/home.dart:44:12#0', 'bbbb');
        // The raised frame is not in the round, so its image cannot stand in for the moved one.
        final round = await roundWith([
          frameRecord(afterKey('bbbb'), after: moved),
        ], image: 'frames/x.png');
        final carried = Carried(
          markOn('m', afterKey('aaaa')),
          const Retired(),
          markOn('m', afterKey('aaaa')).anchor,
          frame: afterKey('bbbb'),
          tap: moved,
        );
        final g = _OneRound(PlacedMark(2, carried, raisedIn: 1), round);
        final item = (await workItems(g)).items.single;
        expect(item['frame'], '${afterKey('bbbb')}');
        expect(item['image'], '/g/rounds/2/frames/x.png');
        final back = PlacedMark.fromJson(item, 'item');
        expect(back.carried.frame, afterKey('bbbb'));
        expect(back.carried.tap?.id, moved.id);

        final old = {...item}
          ..remove('frame')
          ..remove('tap');
        final read = PlacedMark.fromJson(old, 'item');
        expect(read.carried.frame, afterKey('aaaa'), reason: 'before 0.5.12: the raised frame');
        expect(read.carried.tap, isNull);
      },
    );
  });

  group('placedNow: a mark pinned again (DESIGN D24)', () {
    final home = FrameKey({'screen': 'home'}), menu = FrameKey({'screen': 'menu'});
    final menuButton = Anchor.of(
      node([0, 1], 'FilledButton', rect: const LogicalRect(200, 500, 100, 40), key: 'cart'),
    );
    Repinned repin(int round) => Repinned(
      round: round,
      frame: menu,
      anchor: menuButton,
      pin: const PinOffset(0.25, 1),
      by: 'claude',
      at: DateTime.utc(2026, 11, 28),
    );
    Carried retired(Mark m) => Carried(m, const Retired(), m.anchor);

    test('is where it was last placed when it was never pinned again', () {
      final last = PlacedMark(2, retired(markOn('m', home)), raisedIn: 1);
      expect(placedNow(last), same(last));
    });

    test('is where it was pinned, in that round, when no newer round has placed it', () {
      final m = markOn('m', home, history: [repin(2)]);
      // Round 2 placed it Retired before it was pinned again in round 2; and a mark no round
      // has placed yet (a file written by hand) is pinned too.
      for (final last in [
        PlacedMark(2, retired(m), raisedIn: 1),
        PlacedMark(1, retired(m), raisedIn: 1),
        PlacedMark(null, Carried.raised(m), raisedIn: null),
      ]) {
        final now = placedNow(last);
        expect(
          (now.round, now.raisedIn, now.carried.frame, now.carried.placement.name),
          (2, last.raisedIn, menu, 'repinned'),
        );
        expect(now.carried.anchor.toJson(), menuButton.toJson());
        expect(now.carried.box, menuButton.rect);
        expect(now.mark, same(m));
      }
    });

    test('is where a newer round carried it from there', () {
      final m = markOn('m', home, history: [repin(2)]);
      final carried = PlacedMark(
        3,
        Carried(m, const Retired(), menuButton, frame: menu),
        raisedIn: 1,
      );
      expect(placedNow(carried), same(carried));
    });

    test('the newest pin wins', () {
      final m = markOn('m', home, history: [repin(1), repin(2)]);
      expect(placedNow(PlacedMark(1, retired(m), raisedIn: 1)).round, 2);
    });

    test('repinTarget names the widget and builds the event; refused as a raise is', () {
      final round = Round([
        RoundFrame(frameRecord(menu, tree: 'trees/0.json'), withBuy(menuButton.rect)),
        RoundFrame(frameRecord(home, tree: null), null),
      ]);
      final at = DateTime.utc(2026, 11, 29);
      final (:node, :event) = repinTarget(
        round,
        3,
        frame: menu,
        target: const AtPoint(225, 530),
        by: 'claude',
      );
      expect(node.indexPath, [0]);
      expect(
        event(at).toJson(),
        Repinned(
          round: 3,
          frame: menu,
          anchor: Anchor.of(node),
          pin: const PinOffset(0.25, 0.75),
          by: 'claude',
          at: at,
        ).toJson(),
      );
      Object? refusal(FrameKey frame, {String by = 'claude'}) {
        try {
          repinTarget(round, 3, frame: frame, target: const AtPoint(225, 530), by: by);
        } on Refused catch (e) {
          return (e.kind, e.message);
        }
        return null;
      }

      expect(
        [
          refusal(FrameKey({'screen': 'gone'})),
          refusal(home),
          refusal(menu, by: ' '),
        ],
        [
          (RefusalKind.invalid, 'round 3 has no frame screen=gone'),
          (RefusalKind.conflict, 'frame screen=home in round 3 has no tree to pin a widget of'),
          (RefusalKind.invalid, 'a pin says who moved it'),
        ],
      );
    });

    test(
      'a retired open mark pinned again is a work item at its new frame, with its image',
      () async {
        final m = markOn('m', home, history: [repin(2)]);
        final g = MemoryGalley([placedNow(PlacedMark(1, retired(m), raisedIn: 1))]);
        final item = (await workItems(g)).items.single;
        expect(
          (item['id'], item['status'], item['round'], item['frame'], item['placement']),
          ('m', 'open', 2, '$menu', 'repinned'),
        );
      },
    );
  });

  test('PlacedMark.fromJson reads work items printed before raised_in as raised on no known '
      'round', () async {
    final item = (await workItems(MemoryGalley(population()))).items.first..remove('raised_in');
    final back = PlacedMark.fromJson(item, 'item');
    expect((back.round, back.raisedIn, back.mark.id), (2, null, 'm1'));
  });

  group('galleyStatus (DESIGN D34)', () {
    final verified = markOn(
      'm5',
      MemoryGalley.b,
      history: [
        ...answered,
        Verified(by: 'reviewer', at: DateTime.utc(2026, 11, 29)),
      ],
    );
    RoundVerdict said(String by, int round, VerdictKind kind, int day) =>
        RoundVerdict(round: round, kind: kind, by: by, at: DateTime.utc(2026, 11, day));

    test('names the newest round, whether it is approved, and every reviewer\'s word', () async {
      final g = MemoryGalley(
        [...population(), placed(2, verified, raisedIn: 1)],
        features: {2: RoundFeature('checkout-v2', pr: '#12')},
        given: [
          said('ana', 1, VerdictKind.approved, 28),
          said('ben', 2, VerdictKind.changesAsked, 30),
        ],
      );
      final status = (await galleyStatus(g)).toJson();
      expect(status['newest'], {
        'round': 2,
        'commit': {'unknown': 'the round has no round.json: it was packed before 0.3.2'},
        'feature': {'name': 'checkout-v2', 'pr': '#12'},
      });
      expect(status['approved'], false);
      expect([for (final v in status['on_newest'] as List) (v as Map)['by']], ['ben']);
      expect((status['newest_approved'] as Map)['round'], 1);
      expect((status['newest_approved'] as Map).containsKey('feature'), false);
      // ana's verdict came before m5 was verified, so it counts m5; ben's came after.
      expect(
        [for (final v in status['reviewers'] as List) ((v as Map)['by'], v['unresolved_then'])],
        [('ana', 5), ('ben', 4)],
      );
      expect(status['unresolved'], 4);
      expect(status['damaged'], isEmpty);
      // Round 1 is both the round round 2's feature is compared with and the newest approved:
      // read whole once, as the newest is.
      expect(g.reads, {2: 1, 1: 1});
    });

    test(
      'with no verdict, nothing is approved, and a damaged mark is named, not counted',
      () async {
        final g = MemoryGalley(
          population(),
          damaged: [const DamagedMark('m9', 'it does not read')],
        );
        final status = (await galleyStatus(g)).toJson();
        expect(status['approved'], false);
        expect(status['newest_approved'], isNull);
        expect(status['on_newest'], isEmpty);
        expect(status['reviewers'], isEmpty);
        expect(status['unresolved'], 4);
        expect(status['damaged'], [
          {'id': 'm9', 'why': 'it does not read'},
        ]);
      },
    );

    test('names every reviewer the galley knows, with their word on the newest round or none '
        '(DESIGN D36)', () async {
      final g = MemoryGalley(
        population(),
        given: [
          said('ana', 1, VerdictKind.approved, 28),
          said('ben', 2, VerdictKind.approved, 29),
          // dee was revoked after this: their word stays, and nobody waits on them.
          said('dee', 2, VerdictKind.approved, 29),
        ],
        known: const Known(['ana', 'ben', 'cy']),
      );
      final status = await galleyStatus(g);
      expect(status.approved, true, reason: 'D34: one approval and no request for changes');
      expect([for (final v in status.onNewest) v.verdict.by], ['ben', 'dee']);
      expect(status.toJson()['every_reviewer'], {
        'value': [
          // ana's verdict was on round 1, so on round 2 she is waited on.
          {'by': 'ana', 'on_newest': null},
          {'by': 'ben', 'on_newest': status.onNewest.first.toJson()},
          {'by': 'cy', 'on_newest': null},
        ],
      });
    });

    test('of a feature, is its newest round\'s, with its marks counted by status, and refused '
        'for a feature no round names (DESIGN D40)', () async {
      final g = MemoryGalley(
        [...population(), placed(2, verified, raisedIn: 1)],
        features: {1: RoundFeature('cart'), 2: RoundFeature('menu')},
        given: [
          said('ana', 1, VerdictKind.approved, 28),
          said('ben', 2, VerdictKind.changesAsked, 30),
        ],
      );
      Map<String, int> counts(int open, int answered, int verified) => {
        'open': open,
        'answered': answered,
        'verified': verified,
        'reopened': 0,
        'withdrawn': 0,
      };
      const why = 'the round it was raised on is not recorded';

      // Round 2, of menu, is newer, and does not make cart's approval stale.
      final cart = (await galleyStatus(g, feature: 'cart')).toJson();
      expect(cart['feature'], 'cart');
      expect((cart['newest']! as Map)['round'], 1);
      expect(cart['approved'], true);
      expect([for (final v in cart['on_newest']! as List) (v as Map)['by']], ['ana']);
      expect((cart['newest_approved']! as Map)['round'], 1);
      // m1, m4 and m5 were raised on round 1; m3 on a round not recorded, listed apart.
      expect(cart['marks'], counts(2, 0, 1));
      expect(cart['unresolved'], 2);
      expect(cart['feature_unknown'], [
        {'id': 'm3', 'why': why},
      ]);

      final menu = (await galleyStatus(g, feature: 'menu')).toJson();
      expect((menu['newest']! as Map)['round'], 2);
      expect(menu['approved'], false);
      expect(menu['newest_approved'], isNull, reason: 'round 1 is approved, but is cart\'s');
      expect(menu['marks'], counts(0, 1, 0));
      expect(menu['unresolved'], 1, reason: 'answered, and not yet verified');

      // The galley's own: every mark that reads, and no feature's keys.
      final whole = (await galleyStatus(g)).toJson();
      expect(whole['marks'], counts(3, 1, 1));
      expect(whole['unresolved'], 4);
      expect(whole.containsKey('feature'), false);
      expect(whole.containsKey('feature_unknown'), false);

      await expectLater(
        galleyStatus(g, feature: 'checkout'),
        throwsA(
          isA<Refused>()
              .having((r) => r.kind, 'kind', RefusalKind.missing)
              .having(
                (r) => r.message,
                'message',
                'no round names the feature "checkout"; rounds name cart, menu',
              ),
        ),
      );
    });

    test('of a feature, names its newest approved round, not an older one of it nor a newer one '
        'of another (DESIGN D40)', () async {
      final g = MemoryGalley(
        population(),
        numbers: const [1, 2, 3, 4, 5],
        features: {
          1: RoundFeature('cart'),
          2: RoundFeature('menu'),
          3: RoundFeature('cart'),
          4: RoundFeature('menu'),
          5: RoundFeature('cart'),
        },
        given: [
          for (final n in [1, 2, 3, 4]) said('ana', n, VerdictKind.approved, 20 + n),
          said('ana', 5, VerdictKind.changesAsked, 26),
        ],
      );
      final cart = (await galleyStatus(g, feature: 'cart')).toJson();
      expect((cart['newest']! as Map)['round'], 5);
      expect(cart['approved'], false);
      expect((cart['newest_approved']! as Map)['round'], 3);
      final menu = (await galleyStatus(g, feature: 'menu')).toJson();
      expect((menu['newest_approved']! as Map)['round'], 4);
      expect((menu['newest']! as Map)['round'], 4);
      expect(menu['approved'], true);
      // The control: the galley's own newest approved is menu's, round 4.
      expect(((await galleyStatus(g)).toJson()['newest_approved']! as Map)['round'], 4);
    });

    test('says why it does not know the reviewers, and lists none as known', () async {
      final g = MemoryGalley(
        population(),
        given: [said('ana', 2, VerdictKind.approved, 28)],
        known: Unrecorded('no members here'),
      );
      expect((await galleyStatus(g)).toJson()['every_reviewer'], {'unknown': 'no members here'});
      // And with no round at all, a known reviewer is listed, waited on.
      final none = MemoryGalley(const [], numbers: const [], known: const Known(['ana']));
      expect((await galleyStatus(none)).toJson()['every_reviewer'], {
        'value': [
          {'by': 'ana', 'on_newest': null},
        ],
      });
    });

    test('says what the newest round\'s feature touched, or why that is not known, and '
        'nothing for a round of none (DESIGN D37)', () async {
      Future<Object?> of(MemoryGalley g) async =>
          (await galleyStatus(g)).toJson()['newest_feature'];
      final cart = {2: RoundFeature('cart')};
      // Round 1 has frame b and round 2 frame a ([MemoryGalley.round]).
      expect(await of(MemoryGalley(const [], features: cart)), {
        'value': {
          'base': {'round': 1, 'approved': false},
          'counts': {
            'changed': 0,
            'new': 1,
            'gone': 1,
            'uncompared': 0,
            'same': 0,
            'unseen': 0,
            'pixels_alone': 0,
          },
          'touched': [
            {'frame': '${MemoryGalley.a}', 'change': 'new'},
          ],
        },
      });
      final broken = MemoryGalley(
        const [],
        features: cart,
        unreadable: {1: const Refused.damaged('round 1 is cut short')},
      );
      expect(await of(broken), {'unknown': 'round 1 is cut short'});
      final status = await galleyStatus(broken);
      expect(status.newest?.round, 2, reason: 'the rest of the status still reads');
      expect(await of(MemoryGalley(const [])), isNull);
      expect(await of(MemoryGalley(const [], numbers: const [])), isNull);
    });

    test('an approved newest round is the newest approved', () async {
      final g = MemoryGalley(population(), given: [said('ana', 2, VerdictKind.approved, 28)]);
      final status = await galleyStatus(g);
      expect(status.approved, true);
      expect(status.newestApproved?.round, 2);
      expect(status.newest?.round, 2);
      expect(g.reads, {2: 1}, reason: 'the newest is named from the one read');
    });
  });

  group('a mark that does not read', () {
    final damaged = [
      const DamagedMark('m8', 'u9, who wrote to mark m8, is not a member'),
      const DamagedMark('m9', 'it does not read'),
    ];

    test('is listed apart, with all or without, beside the marks that read', () async {
      final g = MemoryGalley(population(), damaged: damaged);
      for (final all in [false, true]) {
        final work = await workItems(g, all: all);
        expect(work.toJson().keys, ['latest_round', 'items', 'damaged']);
        expect(work.toJson()['damaged'], [
          {'id': 'm8', 'why': 'u9, who wrote to mark m8, is not a member'},
          {'id': 'm9', 'why': 'it does not read'},
        ]);
        expect(work.items, hasLength(all ? 4 : 3), reason: 'the rest are read');
      }
      expect((await workItems(MemoryGalley(population()))).toJson()['damaged'], isEmpty);
    });

    test('is read back by GalleyMarks.fromJson, with every mark that reads', () async {
      final work = await workItems(MemoryGalley(population(), damaged: damaged), all: true);
      final back = GalleyMarks.fromJson(work.toJson(), 'marks');
      expect([for (final p in back.placed) p.mark.id], ['m1', 'm2', 'm3', 'm4']);
      expect(
        [for (final d in back.damaged) (d.id, d.why)],
        [('m8', 'u9, who wrote to mark m8, is not a member'), ('m9', 'it does not read')],
      );
      final old = work.toJson()..remove('damaged');
      expect(() => GalleyMarks.fromJson(old, 'marks'), throwsFormatException);
    });

    test('refuses the whole of them to a writer that carries every mark, naming it', () {
      final placed = population();
      expect(GalleyMarks(placed).whole, hasLength(4));
      Object? refusal(List<DamagedMark> d) {
        try {
          GalleyMarks(placed, damaged: d).whole;
        } on Refused catch (e) {
          return (e.kind, e.message);
        }
        return null;
      }

      expect(refusal(damaged), (
        RefusalKind.damaged,
        'mark m8 does not read (u9, who wrote to mark m8, is not a member), nor 1 more; every '
            'mark must be carried, so this is refused until it is mended',
      ));
      expect(refusal(damaged.sublist(1)), (
        RefusalKind.damaged,
        'mark m9 does not read (it does not read); every mark must be carried, so this is '
            'refused until it is mended',
      ));
    });
  });
}

/// One placed mark, in a galley of one round.
final class _OneRound extends MemoryGalley {
  _OneRound(PlacedMark mark, this._round) : super([mark]);
  final StoredRound _round;

  @override
  Future<List<int>> rounds() async => [2];

  @override
  Future<StoredRound> round(int n) async => _round;
}
