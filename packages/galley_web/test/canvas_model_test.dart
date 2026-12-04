import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley_core/galley_core.dart';
import 'package:galley_web/src/board.dart';
import 'package:galley_web/src/canvas_model.dart';

import 'support.dart';

void main() {
  final home = keyOf('home', pixel7);
  final t = DateTime.utc(2026, 11, 26, 10);
  final answered = Answered(
    Answer.fixed(commit: 'abc1234'),
    by: 'Claude',
    at: t,
  );

  /// A mark raised by Tester in each status, by the events that lead there.
  final byStatus = {
    MarkStatus.open: buttonMark('open', home),
    MarkStatus.answered: buttonMark('answered', home, history: [answered]),
    MarkStatus.verified: buttonMark(
      'verified',
      home,
      history: [
        answered,
        Verified(by: 'Owner', at: t),
      ],
    ),
    MarkStatus.reopened: buttonMark(
      'reopened',
      home,
      history: [
        answered,
        Reopened('still small', by: 'Owner', at: t),
      ],
    ),
    MarkStatus.withdrawn: buttonMark(
      'withdrawn',
      home,
      history: [Withdrawn('duplicate', by: 'Tester', at: t)],
    ),
  };

  test('the marks cover every status', () {
    expect(
      {for (final MapEntry(:key, :value) in byStatus.entries) key: value.status},
      {for (final s in MarkStatus.values) s: s},
    );
  });

  Future<(CanvasModel, FakeGalley)> loaded({String reviewer = 'Owner'}) async {
    final api = FakeGalley(roundsList: [1, 2]);
    final model = CanvasModel(api, reviewer: reviewer, now: () => t);
    await model.load();
    return (model, api);
  }

  group('load', () {
    test('shows the latest round, with its board and every mark', () async {
      final api = FakeGalley(roundsList: [1, 2])..seed(byStatus[MarkStatus.open]!, round: 2);
      final model = CanvasModel(api);
      final states = <CanvasState>[];
      model.addListener(() => states.add(model.state));

      await model.load();

      // Shown once read, and again as the verdicts are read and said (DESIGN D34).
      expect(states.map((s) => s.runtimeType), [Loading, Shown, Shown, Shown]);
      final shown = model.state as Shown;
      expect(shown.n, 2);
      expect(shown.board.tiles.map((t) => t.frame.record.key), [home]);
      expect(shown.marks.map((m) => m.mark.id), ['open']);
    });

    test('a galley with no rounds says how to make one', () async {
      final model = CanvasModel(FakeGalley(roundsList: const []));
      await model.load();
      expect((model.state as Unavailable).message, contains('galley pack'));
    });

    test("a refusal is shown in the backend's words", () async {
      final model = CanvasModel(FakeGalley(refuse: const Refused.damaged('damaged')));
      await model.load();
      expect((model.state as Unavailable).message, 'damaged');
    });

    test('a round it cannot read is said so, not shown empty', () async {
      final model = CanvasModel(FakeGalley(files: {'index.json': 'not a manifest'}));
      await model.load();
      expect((model.state as Unavailable).message, startsWith('The galley sent something'));
    });
  });

  group('offers', () {
    /// What [reviewer] is offered on each status, as `status: [reviews]`.
    Map<MarkStatus, List<Review>> offered(String reviewer) {
      final model = CanvasModel(FakeGalley(), reviewer: reviewer, now: () => t);
      return {
        for (final MapEntry(key: status, value: mark) in byStatus.entries)
          status: [
            for (final r in Review.values)
              if (model.offers(mark, r)) r,
          ],
      };
    }

    test('anyone verifies or reopens an answer, and nothing else', () {
      expect(offered('Owner'), {
        MarkStatus.open: <Review>[],
        MarkStatus.answered: [Review.verify, Review.reopen],
        MarkStatus.verified: <Review>[],
        MarkStatus.reopened: <Review>[],
        MarkStatus.withdrawn: <Review>[],
      });
    });

    test('whoever raised it may also withdraw it, until it is final', () {
      expect(offered('Tester'), {
        MarkStatus.open: [Review.withdraw],
        MarkStatus.answered: [Review.verify, Review.reopen, Review.withdraw],
        MarkStatus.verified: <Review>[],
        MarkStatus.reopened: [Review.withdraw],
        MarkStatus.withdrawn: <Review>[],
      });
    });

    test('nobody is offered anything before they say who they are', () {
      expect(offered('  '), {for (final s in MarkStatus.values) s: <Review>[]});
    });
  });

  group('a place tried', () {
    final changes = TriedHotspot(
      Hotspot(
        id: 'lib/home.dart:9:4#0',
        rect: const LogicalRect(0, 0, 40, 40),
        leads: const ChangesHere(),
      ),
    );
    const card = TriedWidget('lib/home.dart:20:6', type: 'Card');

    Future<(FakeGalley, CanvasModel)> shown({String reviewer = 'Rae'}) async {
      final api = FakeGalley(roundsList: [1, 2]);
      final model = CanvasModel(api, reviewer: reviewer);
      await model.load();
      return (api, model);
    }

    test('is sent once a place, however often it is tapped, as the reviewer, on the round '
        'shown', () async {
      final (api, model) = await shown();
      for (var i = 0; i < 50; i++) {
        expect(await model.tried(home, changes), isNull);
        expect(await model.tried(home, card), isNull);
        // The same place on another device of the screen: still one place.
        expect(await model.tried(keyOf('home', small), card), isNull);
      }
      expect(
        [for (final t in api.triedSent) t.toJson()],
        [
          Tried(round: 2, frame: home, place: changes, by: 'Rae').toJson(),
          Tried(round: 2, frame: home, place: card, by: 'Rae').toJson(),
        ],
      );
      // Another screen, or another reviewer, is another place.
      await model.tried(keyOf('menu', pixel7), card);
      model.reviewer = 'Cy';
      await model.tried(home, card);
      expect(api.triedSent.map((t) => (t.screen, t.by)).skip(2), [('menu', 'Rae'), ('home', 'Cy')]);
    });

    test('is not sent again while the first is on its way', () async {
      final (api, model) = await shown();
      api.holdTried = Completer();
      final first = model.tried(home, card);
      for (var i = 0; i < 5; i++) {
        expect(await model.tried(home, card), isNull);
      }
      api.holdTried!.complete();
      expect(await first, isNull);
      expect(api.triedSent, hasLength(1));
    });

    test('refused, says why, and is sent again on the next tap', () async {
      final (api, model) = await shown();
      api.refuseTried = const Refused.environment('connection refused');
      expect(await model.tried(home, card), 'connection refused');
      api.refuseTried = null;
      expect(await model.tried(home, card), isNull);
      expect(await model.tried(home, card), isNull);
      expect(api.triedSent, hasLength(2), reason: 'the refused one, then the one kept');
    });

    test('is not sent until the reviewer says who they are, nor with no round shown', () async {
      final (api, model) = await shown(reviewer: '');
      expect(await model.tried(home, card), contains('Say who you are'));
      final loading = CanvasModel(FakeGalley(), reviewer: 'Rae');
      expect(await loading.tried(home, card), contains('no round'));
      expect(api.triedSent, isEmpty);
      // The control: named, it is sent.
      model.reviewer = 'Rae';
      expect(await model.tried(home, card), isNull);
      expect(api.triedSent, hasLength(1));
    });
  });

  test('counts each comment asked open, the one open included, and not one closed', () async {
    final (model, _) = await loaded();
    expect(model.opened, 0);
    model.select('a');
    model.select('a');
    expect(model.opened, 2, reason: 'asked again, as a tap on its pin after "Show on board"');
    model.select(null);
    expect(model.opened, 2);
    expect(model.selected, isNull);
  });

  group('raise', () {
    test('raises as the reviewer, trimmed, opens its thread and shows it', () async {
      final (model, api) = await loaded(reviewer: '  Owner ');

      final why = await model.raise(
        frame: home,
        node: treeWithButton(pixel7).nodes[1],
        at: (x: 205, y: 326),
        note: 'make it primary',
      );

      expect(why, isNull);
      expect(model.selected, 'm1');
      expect(model.opened, 1, reason: 'opened, so a phone shows its thread');
      expect(model.selectedMark?.mark.by, 'Owner');
      expect((model.state as Shown).marks.map((m) => m.mark.id), ['m1']);
    });

    test('asks who is reviewing before raising anything', () async {
      final (model, api) = await loaded(reviewer: '');

      final why = await model.raise(
        frame: home,
        node: treeWithButton(pixel7).nodes[1],
        at: (x: 0, y: 0),
        note: 'x',
      );

      expect(why, startsWith('Say who you are first'));
      expect(api.raised, 0);
      expect(model.selected, isNull);
    });
  });

  group('record', () {
    test(
      'sends the event without a time, which the backend stamps, and shows the result',
      () async {
        final (model, api) = await loaded();
        api.seed(byStatus[MarkStatus.answered]!, round: 2);
        final mark = api.marksById['answered']!.$1;

        expect(await model.record(mark, model.reopened('still small')), isNull);

        // Apart, not as one record: a record compares a map by identity.
        expect(api.recorded.map((r) => r.$1), ['answered']);
        expect(api.recorded.single.$2, {'event': 'reopened', 'by': 'Owner', 'note': 'still small'});
        expect((model.state as Shown).marks.single.mark.status, MarkStatus.reopened);
      },
    );

    test("a refusal comes back in the backend's words, and the marks stay as they were", () async {
      final (model, api) = await loaded();
      api.seed(byStatus[MarkStatus.open]!, round: 2);
      await model.load();
      final before = (model.state as Shown).marks;

      final why = await model.record(before.single.mark, model.verified());

      expect(why, contains('verif'));
      expect((model.state as Shown).marks.single.mark.status, MarkStatus.open);
    });
  });

  group('pin again (DESIGN D24)', () {
    final button = treeWithButton(pixel7).nodes[1];

    test('is offered on a comment not drawn in the round shown, and not yet closed', () async {
      final (model, api) = await loaded();
      final older = buttonMark('older', home);
      final drawn = buttonMark('drawn', home);
      final verified = byStatus[MarkStatus.verified]!;
      api
        ..seed(older)
        ..seed(drawn, round: 2)
        ..seed(verified);
      await model.load();
      final shown = model.state as Shown;

      expect(
        {for (final m in shown.marks) m.mark.id: model.offersPin(m)},
        {'older': true, 'drawn': false, 'verified': false},
      );
      model.reviewer = '';
      expect([for (final m in shown.marks) model.offersPin(m)], everyElement(isFalse));
    });

    test('pins the comment on the widget clicked in the round shown, as the reviewer, and '
        'draws it there with its status unchanged', () async {
      final (model, api) = await loaded();
      api.seed(buttonMark('older', home));
      await model.load();
      final before = (model.state as Shown).marks.single;
      expect((model.state as Shown).notDrawn(before), 'last placed in round 1, not this one');

      final why = await model.repin('older', frame: home, node: button, at: (x: 205, y: 326));

      expect(why, isNull);
      expect(api.recorded.map((r) => r.$1), ['older']);
      expect(api.recorded.single.$2, {
        'event': 'repinned',
        'by': 'Owner',
        'round': 2,
        'frame': '$home',
        'anchor': Anchor.of(button).toJson(),
        'pin': AtNode(
          button.indexPath,
          at: (x: 205, y: 326),
        ).resolve(treeWithButton(pixel7)).pin.toJson(),
      });
      final shown = model.state as Shown;
      expect(shown.pinnedOn(home).map((m) => m.mark.id), ['older']);
      expect(shown.marks.single.mark.status, MarkStatus.open, reason: 'a pin answers nothing');
      expect(model.selected, 'older', reason: 'its thread stays open');
    });

    test("a pin refused comes back in the core's words, and nothing is sent", () async {
      final (model, api) = await loaded();
      api.seed(buttonMark('older', home));
      await model.load();
      final gone = keyOf('gone', pixel7);

      final why = await model.repin('older', frame: gone, node: button, at: (x: 205, y: 326));

      expect(why, 'round 2 has no frame $gone');
      expect(api.recorded, isEmpty);
    });
  });

  group('Shown', () {
    test(
      'draws a mark placed on a widget of this round, and says why it does not draw the rest',
      () async {
        final round = await StoredRound.read(MemoryRoundFiles(roundFiles([home])));
        final m = buttonMark('m', home);
        final anchor = m.anchor;
        final marks = [
          PlacedMark(2, Carried.raised(m), raisedIn: 2),
          PlacedMark(
            null,
            Carried(buttonMark('none', home), const Unplaced('no round'), anchor),
            raisedIn: 1,
          ),
          PlacedMark(1, Carried(buttonMark('older', home), const Raised(), anchor), raisedIn: 1),
          PlacedMark(
            2,
            Carried(buttonMark('unplaced', home), const Unplaced('no tree'), anchor),
            raisedIn: 1,
          ),
          PlacedMark(
            2,
            Carried(buttonMark('lost', home), Reanchored(Lost(const [])), anchor),
            raisedIn: 1,
          ),
          PlacedMark(2, Carried(buttonMark('retired', home), const Retired(), anchor), raisedIn: 1),
        ];
        final shown = Shown(2, round, Board.of(round.frames), GalleyMarks(marks));

        expect(shown.pinnedOn(home).map((p) => p.mark.id), ['m']);
        expect(shown.pinnedOn(keyOf('other', pixel7)), isEmpty);
        expect(
          {for (final p in marks) p.mark.id: shown.notDrawn(p)},
          {
            'm': null,
            'none': 'not placed in any round yet',
            'older': 'last placed in round 1, not this one',
            'unplaced': 'unplaced: no tree',
            'lost': 'lost: its widget was not found in this round',
            'retired': 'retired: this round has no such frame',
          },
        );
      },
    );

    test('draws a mark in the frame it is in now, not the frame it was raised on (DESIGN '
        'D23)', () async {
      final round = await StoredRound.read(MemoryRoundFiles(roundFiles([home])));
      // Raised on the screen after a tap whose line moved since: in this round it is on home.
      final raisedOn = keyOf('home', pixel7, more: {FrameKey.afterAxis: 'line40'});
      final m = buttonMark('moved', raisedOn);
      final marks = [PlacedMark(2, Carried(m, const Raised(), m.anchor, frame: home), raisedIn: 1)];
      final shown = Shown(2, round, Board.of(round.frames), GalleyMarks(marks));
      expect(shown.pinnedOn(home).map((p) => p.mark.id), ['moved']);
      expect(shown.pinnedOn(raisedOn), isEmpty);
    });
  });

  group('the queue', () {
    Answered answeredAt(int hour) => Answered(
      Answer.wontFix(note: 'by design'),
      by: 'Claude',
      at: DateTime.utc(2026, 11, 26, hour),
    );

    // Rae's marks in each status, two of them answered at different times, and an answered
    // mark of someone else's.
    Future<(CanvasModel, FakeGalley)> population({String reviewer = 'Rae'}) async {
      final (model, api) = await loaded(reviewer: reviewer);
      for (final m in [
        buttonMark('later', home, by: 'Rae', history: [answeredAt(11)]),
        buttonMark('earlier', home, by: 'Rae', history: [answeredAt(10)]),
        buttonMark('theirs', home, by: 'Sam', history: [answeredAt(9)]),
        buttonMark('open', home, by: 'Rae'),
        buttonMark(
          'done',
          home,
          by: 'Rae',
          history: [
            answeredAt(8),
            Verified(by: 'Rae', at: t),
          ],
        ),
        // Hand-written, naming nobody: the core refuses to raise one, not to read one.
        buttonMark('nobody', home, by: '', history: [answeredAt(7)]),
      ]) {
        api.seed(m, round: 2);
      }
      await model.load();
      return (model, api);
    }

    List<String> ids(CanvasModel model) => [for (final m in model.queue) m.mark.id];

    test("is the reviewer's own answered marks, the longest waiting first", () async {
      final (model, _) = await population();
      expect(ids(model), ['earlier', 'later']);
      expect((model.state as Shown).marks, hasLength(6), reason: 'of six marks');
    });

    test(
      'is empty for someone who has said nothing yet, or whose marks are not answered',
      () async {
        expect(ids((await population(reviewer: '')).$1), isEmpty);
        expect(ids((await population(reviewer: 'Sam')).$1), ['theirs'], reason: 'the control');
        expect(ids((await population(reviewer: 'Owner')).$1), isEmpty);
      },
    );

    test('a mark taken from it opens the next, and the last opens the list', () async {
      final (model, _) = await population();
      final queue = model.queue;
      model.select('earlier');
      expect(await model.record(queue.first.mark, model.verified()), isNull);
      expect(
        [model.selected, ...ids(model)],
        ['later', 'later'],
        reason: 'selected, then the queue',
      );
      expect(model.opened, 2, reason: 'the next one opened, so a phone shows its thread');

      expect(await model.record(queue.last.mark, model.reopened('still tight')), isNull);
      expect([model.selected, ...ids(model)], [null], reason: 'nothing selected, and no queue');
      expect(model.opened, 2, reason: 'none opened');
    });

    test('a mark not in it leaves the thread open', () async {
      final (model, _) = await population(reviewer: 'Sam');
      final rae = (model.state as Shown).marks.firstWhere((m) => m.mark.id == 'later');
      model.select('later');
      expect(await model.record(rae.mark, model.verified()), isNull);
      expect(
        [model.selected, ...ids(model)],
        ['later', 'theirs'],
        reason: 'selected, then the queue',
      );
    });
  });

  group('since your last visit', () {
    final items = keyOf('items', pixel7);
    final cart = keyOf('cart', pixel7);
    final me = keyOf('me', pixel7);
    final away = keyOf('away', pixel7);
    String digest(String c) => c * 64;

    /// Round 1: home, items, cart and away. Round 2: home the same, items changed, cart
    /// with no digest, me new, and away gone.
    FakeGalley twoRounds() => FakeGalley(
      roundsList: [1],
      byRound: {
        1: roundFiles(
          [home, items, cart, away],
          pixels: {home: digest('a'), items: digest('b'), cart: digest('c'), away: digest('d')},
        ),
        2: roundFiles(
          [home, items, cart, me],
          pixels: {home: digest('a'), items: digest('e'), me: digest('f')},
        ),
      },
    );

    List<String> changes(Since since) => [
      for (final c in (since as ChangesSince).changes) '${c.runtimeType} ${c.key.values['screen']}',
    ];

    test('is a first visit, then every frame against the round opened before, which a reload '
        'shows again', () async {
      final api = twoRounds();
      final model = CanvasModel(api, reviewer: ' Rae ', now: () => t);
      await model.load();
      expect(model.since, isA<FirstVisit>());
      expect(model.changeOf(home), isNull);

      api.roundsList.add(2);
      await model.load();
      expect((model.since as ChangesSince).n, 1);
      expect(changes(model.since), [
        'FrameSame home',
        'FrameChanged items',
        'FrameUncompared cart',
        'FrameAdded me',
        'FrameGone away',
      ]);
      expect(model.changeOf(items), isA<FrameChanged>());
      expect(model.changeOf(me), isA<FrameAdded>());

      await model.load();
      expect(changes(model.since), hasLength(5), reason: 'a reload shows the same changes');
      expect((model.since as ChangesSince).n, 1);
      expect(api.opens, [(1, 'Rae'), (2, 'Rae'), (2, 'Rae')]);
      expect(api.roundReads, [1, 2, 1, 2], reason: 'round 1 read once for the visit');
    });

    test('is not asked, nor recorded, until the reviewer is given, and is theirs alone', () async {
      final api = twoRounds();
      final model = CanvasModel(api, now: () => t);
      await model.load();
      expect(model.since, isA<SinceUnasked>());
      model.reviewer = 'Ra';
      model.reviewer = 'Rae';
      expect(model.since, isA<SinceUnasked>());
      expect(api.opens, isEmpty, reason: 'a keystroke records nothing');

      await model.visit();
      expect(model.since, isA<FirstVisit>());
      expect(api.opens, [(1, 'Rae')]);
      model.reviewer = 'Kit';
      expect(model.since, isA<SinceUnasked>(), reason: "Rae's visit is not Kit's");
      model.reviewer = '';
      await model.visit();
      expect(model.since, isA<SinceUnasked>());
      expect(api.opens, [(1, 'Rae')]);
    });

    test('that is refused is said, with why, and never as nothing changed', () async {
      final api = twoRounds()..roundsList.add(2);
      final model = CanvasModel(api, reviewer: 'Rae', now: () => t);
      api.refuseOpened = const Refused.environment('connection refused');
      await model.load();
      expect(model.state, isA<Shown>(), reason: 'the round is shown all the same');
      expect(model.since, isA<SinceUnknown>().having((s) => s.why, 'why', 'connection refused'));
      expect(model.changeOf(home), isNull);

      api.refuseOpened = null;
      api.visits['Rae'] = Visit(1);
      api.refuseRound[1] = const Refused.environment('timed out');
      await model.visit();
      expect(
        model.since,
        isA<SinceUnknown>().having((s) => s.why, 'why', 'round 1 was not read: timed out'),
      );
      api.refuseRound.clear();
      await model.visit();
      expect(changes(model.since), hasLength(5), reason: 'the refused round is read again');
    });

    test("that answers after the name changed is not said as the new reviewer's", () async {
      final api = twoRounds();
      final model = CanvasModel(api, reviewer: 'Rae', now: () => t);
      api.holdOpened = Completer();
      final loading = model.load();
      await pumpEventQueue();
      expect(model.since, isA<SinceAsking>());
      model.reviewer = 'Kit';
      api.holdOpened!.complete();
      await loading;
      expect(model.since, isA<SinceUnasked>());
    });
  });

  group('the review of the round shown (DESIGN D34)', () {
    RoundVerdict said(String by, int round, VerdictKind kind, {int minute = 0}) => RoundVerdict(
      round: round,
      kind: kind,
      by: by,
      at: t.add(Duration(minutes: minute)),
    );

    test('is read once the round is shown, and adds up every verdict', () async {
      final api = FakeGalley(roundsList: [1, 2])
        ..verdictsGiven.addAll([
          said('Rae', 1, VerdictKind.approved),
          said('Rae', 2, VerdictKind.changesAsked, minute: 1),
        ]);
      final model = CanvasModel(api);
      final reviews = <Type>[];
      model.addListener(() => reviews.add(model.review.runtimeType));
      expect(model.review, isA<ReviewUnread>());
      await model.load();
      expect(reviews, [ReviewUnread, ReviewUnread, ReviewReading, ReviewRead]);
      final approvals = (model.review as ReviewRead).approvals;
      expect((approvals.approved(2), approvals.newestApproved), (false, 1));
      expect(api.verdictReads, 1);
    });

    test('that cannot be read says why, and the round is still shown', () async {
      final api = FakeGalley()..refuseVerdicts = const Refused.environment('no route');
      final model = CanvasModel(api);
      await model.load();
      expect(model.state, isA<Shown>());
      expect((model.review as ReviewUnknown).why, 'no route');
    });

    test('reads who may give a verdict, and when that is refused, says why and keeps the '
        'verdicts (DESIGN D36)', () async {
      final api = FakeGalley()
        ..verdictsGiven.add(said('Rae', 1, VerdictKind.approved))
        ..knownReviewers = const Known(['Cy', 'Rae']);
      final known = CanvasModel(api);
      await known.load();
      expect(((known.review as ReviewRead).reviewers as Known<List<String>>).value, ['Cy', 'Rae']);
      api.refuseReviewers = const Refused.missing('no such route');
      final refused = CanvasModel(api);
      await refused.load();
      final review = refused.review as ReviewRead;
      expect((review.reviewers as Unrecorded).reason, 'no such route');
      expect(review.approvals.approved(1), isTrue, reason: 'the verdicts still read');
    });

    test('is not read with no round shown', () async {
      final api = FakeGalley(roundsList: const []);
      await CanvasModel(api).load();
      expect(api.verdictReads, 0);
    });

    test('a verdict is given on the round shown, as the reviewer, and read back with every '
        'other', () async {
      final (model, api) = await loaded(reviewer: 'Rae');
      // Another reviewer's, given after the canvas read them: shown once it reads again.
      api.verdictsGiven.add(said('Cy', 2, VerdictKind.approved));
      expect(await model.giveVerdict(VerdictKind.changesAsked, note: ' clipped '), isNull);
      expect(
        api.verdictsGiven.last,
        RoundVerdict(
          round: 2,
          kind: VerdictKind.changesAsked,
          by: 'Rae',
          at: api.now,
          note: 'clipped',
        ),
      );
      final review = model.review as ReviewRead;
      expect(
        [for (final v in review.approvals.on(2)) '${v.by} ${v.kind.json}'],
        ['Cy approved', 'Rae changes_asked'],
      );
      expect(review.approvals.approved(2), isFalse);
    });

    test('a verdict refused, or with no reviewer, says why and reads nothing again', () async {
      // The population: each way the canvas or the galley says no.
      final (unnamed, unnamedApi) = await loaded(reviewer: '');
      expect(await unnamed.giveVerdict(VerdictKind.approved), startsWith('Say who you are'));
      expect((unnamedApi.verdictsGiven.length, unnamedApi.verdictReads), (0, 1));
      final (model, api) = await loaded(reviewer: 'Rae');
      api.refuseVerdict = const Refused.conflict('round 3 was pushed since');
      expect(await model.giveVerdict(VerdictKind.approved), 'round 3 was pushed since');
      api.refuseVerdict = null;
      expect(
        await model.giveVerdict(VerdictKind.approved, note: 'x' * (maxNoteLength + 1)),
        contains('4001'),
      );
      expect((api.verdictsGiven.length, api.verdictReads), (0, 1));
      final empty = CanvasModel(FakeGalley(roundsList: const []), reviewer: 'Rae');
      await empty.load();
      expect(await empty.giveVerdict(VerdictKind.approved), startsWith('There is no round'));
    });

    test('read for a round a reload has replaced is not said', () async {
      final rounds = [1, 2];
      final api = FakeGalley(roundsList: rounds);
      final model = CanvasModel(api);
      final hold = api.holdVerdicts = Completer<void>();
      final first = model.load();
      await pumpEventQueue();
      expect(api.verdictReads, 1, reason: 'the first read is waiting');
      rounds.add(3);
      await model.load();
      final read = model.review;
      expect((model.state as Shown).n, 3);
      expect(read, isA<ReviewRead>());
      hold.complete();
      await first;
      expect(model.review, same(read));
    });
  });

  group('what the feature of the round shown touched (DESIGN D37)', () {
    final menu = keyOf('menu', pixel7), cart = keyOf('cart', pixel7);

    /// Round [n]'s files: [keys], with the pixels [pixels] gives each, pushed for [feature].
    Map<String, Object?> files(
      List<FrameKey> keys,
      Map<FrameKey, String> pixels, {
      String? feature,
    }) => {
      // A digest is 64 hex digits: each letter given is one repeated.
      ...roundFiles(
        keys,
        pixels: {for (final MapEntry(:key, :value) in pixels.entries) key: value * 64},
      ),
      if (feature != null) 'feature.json': RoundFeature(feature).toJson(),
    };

    /// Round 1 of no feature, approved: home and menu. Round 2 for `cart`, not approved: home
    /// as it was. Round 3 for `cart`: home repainted, menu as it was, and cart new.
    FakeGalley galley({List<RoundVerdict>? verdicts}) =>
        FakeGalley(
            roundsList: [1, 2, 3],
            byRound: {
              1: files([home, menu], {home: 'a', menu: 'd'}),
              2: files([home], {home: 'a'}, feature: 'cart'),
              3: files([home, menu, cart], {home: 'b', menu: 'd', cart: 'c'}, feature: 'cart'),
            },
          )
          ..verdictsGiven.addAll(
            verdicts ?? [RoundVerdict(round: 1, kind: VerdictKind.approved, by: 'Rae', at: t)],
          );

    test('is its frames compared with the newest approved round of another feature or none, '
        'and each frame it touched is drawn only when asked', () async {
      final api = galley();
      final model = CanvasModel(api);
      final seen = <Type>[];
      model.addListener(() => seen.add(model.feature.runtimeType));
      await model.load();
      expect(seen, containsAllInOrder([FeatureReading, FeatureCompared]));
      final compared = model.feature as FeatureCompared;
      expect(compared.touched.base, const BaseRound(1, approved: true));
      expect(compared.touched.changes.map((c) => '$c'), [
        for (final c in [FrameChanged(home), FrameSame(menu), FrameAdded(cart)]) '$c',
      ]);
      expect(api.roundReads.where((n) => n == 1), hasLength(1), reason: 'read once');
      // The population: what is drawn, before and after the switch.
      final shown = model.state as Shown;
      expect(_keysOf(model.board!), {home, menu, cart}, reason: 'the whole round until asked');
      model.onlyFeature = true;
      expect(_keysOf(model.board!), {home, cart});
      expect(_keysOf(shown.board), {home, menu, cart}, reason: 'only the drawing is filtered');
      model.onlyFeature = false;
      expect(_keysOf(model.board!), {home, menu, cart});
    });

    test('is against a round not approved, said so, when none of another feature is', () async {
      final model = CanvasModel(galley(verdicts: const []));
      await model.load();
      expect((model.feature as FeatureCompared).touched.base, const BaseRound(1, approved: false));
    });

    test('is every frame new when every round before it was pushed for the feature', () async {
      final api = galley()..byRound[1]!['feature.json'] = RoundFeature('cart').toJson();
      final model = CanvasModel(api);
      await model.load();
      final compared = model.feature as FeatureCompared;
      expect(compared.touched.base, const NoBase('every round before round 3 was pushed for cart'));
      expect(compared.touched.changes.map((c) => '$c'), [
        for (final c in [FrameAdded(home), FrameAdded(menu), FrameAdded(cart)]) '$c',
      ]);
      expect(api.roundReads, [
        3,
      ], reason: 'no round before it read whole: their features alone say there is no base');
      expect(api.featureReads, [1, 2], reason: 'the approved round, then those back from it');
    });

    test('is nothing, and reads no other round, for a round pushed for none', () async {
      final api = FakeGalley(roundsList: [1, 2]);
      final model = CanvasModel(api);
      await model.load();
      expect(model.feature, isA<FeatureNone>());
      expect(api.roundReads, [2]);
      expect(() => model.onlyFeature = true, throwsStateError);
      expect(model.onlyFeature, isFalse);
    });

    test('is not known, saying why, when the verdicts or a round do not read', () async {
      final unread = galley()..refuseVerdicts = const Refused.environment('no route');
      final noVerdicts = CanvasModel(unread);
      await noVerdicts.load();
      expect(
        (noVerdicts.feature as FeatureUnknown).why,
        'the verdicts were not read, so the approved round is not known: no route',
      );
      expect(() => noVerdicts.onlyFeature = true, throwsStateError);

      final api = galley()..refuseRound[1] = const Refused.damaged('round 1 is cut short');
      final model = CanvasModel(api);
      await model.load();
      expect((model.feature as FeatureUnknown).why, 'round 1 is cut short');
      // A refusal may pass: the round is asked again on the next load, not kept refused.
      api.refuseRound.clear();
      await model.load();
      expect(model.feature, isA<FeatureCompared>());
    });

    test('read for a round a reload has replaced is not said', () async {
      final api = galley();
      final hold = api.holdRound[1] = Completer<void>();
      final first = CanvasModel(api);
      final loading = first.load();
      await pumpEventQueue();
      expect(first.feature, isA<FeatureReading>(), reason: 'waiting on round 1');
      // Round 4, of no feature, is pushed and loaded while round 1 is read for round 3.
      api.roundsList.add(4);
      api.byRound[4] = files([home], {home: 'a'});
      await first.load();
      expect((first.state as Shown).n, 4);
      expect(first.feature, isA<FeatureNone>());
      hold.complete();
      await loading;
      expect(first.feature, isA<FeatureNone>());
    });

    test('is shown whole again, and read again, for each round loaded', () async {
      final api = galley();
      final model = CanvasModel(api);
      await model.load();
      model.onlyFeature = true;
      await model.load();
      expect(model.onlyFeature, isFalse);
      expect(_keysOf(model.board!), {home, menu, cart});
      expect(api.roundReads.where((n) => n == 1), hasLength(1), reason: 'kept, as rounds are');
    });

    group('against a round a reviewer chooses', () {
      test('offers every finished round before it, newest first, its feature\'s too', () async {
        final api = galley()
          ..roundsList.add(4)
          ..byRound[4] = files([home], {home: 'a'});
        final model = CanvasModel(api);
        expect(model.earlier, isEmpty, reason: 'no round shown yet');
        await model.load();
        expect(model.earlier, [3, 2, 1]);
        expect(model.comparedWith, isNull);
      });

      test(
        'compares with it, showing every frame again, and with its base when unchosen',
        () async {
          final api = galley();
          final model = CanvasModel(api);
          await model.load();
          model.onlyFeature = true;
          final seen = <Type>[];
          model.addListener(() => seen.add(model.feature.runtimeType));
          await model.compareWith(2);
          expect(seen, containsAllInOrder([FeatureReading, FeatureCompared]));
          expect(model.comparedWith, 2);
          expect(model.onlyFeature, isFalse, reason: 'other frames, so every frame again');
          final compared = model.feature as FeatureCompared;
          expect(compared.touched.base, const ChosenRound(2, approved: false));
          // Round 2 had home as 'a'; round 3 repainted it and added menu and cart.
          expect(compared.touched.changes.map((c) => '$c'), [
            for (final c in [FrameChanged(home), FrameAdded(menu), FrameAdded(cart)]) '$c',
          ]);
          await model.compareWith(1);
          expect(
            (model.feature as FeatureCompared).touched.base,
            const ChosenRound(1, approved: true),
          );
          await model.compareWith(null);
          expect(model.comparedWith, isNull);
          expect(
            (model.feature as FeatureCompared).touched.base,
            const BaseRound(1, approved: true),
          );
        },
      );

      test('refuses a round not before it, changing nothing', () async {
        final model = CanvasModel(galley());
        await model.load();
        final before = model.feature;
        for (final n in [3, 4, 0]) {
          await expectLater(model.compareWith(n), throwsArgumentError, reason: 'round $n');
        }
        expect(model.comparedWith, isNull);
        expect(model.feature, same(before));
      });

      test('is forgotten when the round is loaded again', () async {
        final model = CanvasModel(galley());
        await model.load();
        await model.compareWith(2);
        await model.load();
        expect(model.comparedWith, isNull);
        expect((model.feature as FeatureCompared).touched.base, const BaseRound(1, approved: true));
      });

      test('read for a round chosen before another is not said', () async {
        final api = galley();
        final model = CanvasModel(api);
        await model.load();
        final hold = api.holdRound[2] = Completer<void>();
        final first = model.compareWith(2);
        await pumpEventQueue();
        expect(model.feature, isA<FeatureReading>(), reason: 'waiting on round 2');
        await model.compareWith(1);
        expect(
          (model.feature as FeatureCompared).touched.base,
          const ChosenRound(1, approved: true),
        );
        hold.complete();
        await first;
        expect(
          (model.feature as FeatureCompared).touched.base,
          const ChosenRound(1, approved: true),
        );
      });
    });
  });

  group('before', () {
    final other = keyOf('other', pixel7);

    Future<(CanvasModel, FakeGalley)> galley() async {
      final api = FakeGalley(
        roundsList: [1, 2],
        files: roundFiles([home]),
        byRound: {
          1: roundFiles([home, other], images: true),
        },
      );
      final model = CanvasModel(api, reviewer: 'Rae', now: () => t);
      await model.load();
      return (model, api);
    }

    PlacedMark placed(String id, {required int? raisedIn, FrameKey? on}) =>
        PlacedMark(2, Carried.raised(buttonMark(id, on ?? home)), raisedIn: raisedIn);

    test('is the frame in the round it was raised on, each round read once', () async {
      final (model, api) = await galley();
      expect(api.roundReads, [2], reason: 'the load');

      final a = await model.before(placed('a', raisedIn: 1));
      final b = await model.before(placed('b', raisedIn: 1, on: other));
      expect([a, b].map((x) => ((x as BeforeIn).n, x.record.key, x.record.image)), [
        (1, home, 'frames/0.png'),
        (1, other, 'frames/1.png'),
      ]);
      expect(api.roundReads, [2, 1]);

      final shown = await model.before(placed('c', raisedIn: 2));
      expect(((shown as BeforeIn).n, shown.record.image), (2, null));
      expect(api.roundReads, [2, 1], reason: 'the round shown is not read again');
    });

    test('says why when it cannot be shown, and reads a refused round again', () async {
      final (model, api) = await galley();
      String? why(Before b) => switch (b) {
        BeforeUnknown(:final why) => why,
        BeforeIn() => null,
      };

      expect(why(await model.before(placed('a', raisedIn: null))), contains('not recorded'));
      expect(why(await model.before(placed('a', raisedIn: 2, on: other))), contains('no frame'));

      api.refuseRound[1] = const Refused.environment('connection refused');
      expect(why(await model.before(placed('a', raisedIn: 1))), contains('connection refused'));
      api.refuseRound.clear();
      expect(await model.before(placed('a', raisedIn: 1)), isA<BeforeIn>());
      expect(api.roundReads, [2, 1, 1]);
    });
  });
}

Set<FrameKey> _keysOf(Board board) => {for (final t in board.tiles) t.frame.record.key};
