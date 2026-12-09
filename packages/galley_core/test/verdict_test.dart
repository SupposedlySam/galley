import 'package:galley_core/galley_core.dart';
import 'package:test/test.dart';

import 'rounds.dart';

void main() {
  DateTime t(int minute) => DateTime.utc(2026, 12, 3, 10, minute);

  RoundVerdict said(String by, int round, VerdictKind kind, int minute, {String? note}) =>
      RoundVerdict(round: round, kind: kind, by: by, at: t(minute), note: note);

  const approved = VerdictKind.approved, changes = VerdictKind.changesAsked;

  group('a verdict', () {
    test('reads back what it wrote, with and without a note', () {
      for (final v in [
        said('ana', 3, approved, 1),
        said('ben', 3, changes, 2, note: 'the cart button is still clipped'),
      ]) {
        expect(RoundVerdict.fromJson(v.toJson(), 'v'), v);
      }
      expect(said('ben', 3, changes, 2, note: 'x').toJson(), {
        'round': 3,
        'verdict': 'changes_asked',
        'by': 'ben',
        'at': '2026-12-03T10:02:00.000Z',
        'note': 'x',
      });
      expect(said('ana', 3, approved, 1).toJson().containsKey('note'), false);
    });

    test('says the agent that gave it for its reviewer, when one did (DESIGN D50)', () {
      final v = RoundVerdict(round: 3, kind: approved, by: 'ana', at: t(1), via: ' claude ');
      expect(v.via, 'claude');
      expect(v.toJson()['via'], 'claude');
      expect(RoundVerdict.fromJson(v.toJson(), 'v'), v);
      expect(v, isNot(said('ana', 3, approved, 1)), reason: 'via is part of what was said');
      expect('$v', 'ana (via claude) approved round 3');
      // A blank via is none, and none is not written.
      final own = RoundVerdict(round: 3, kind: approved, by: 'ana', at: t(1), via: ' ');
      expect(own.via, isNull);
      expect(own.toJson().containsKey('via'), isFalse);
      expect('$own', 'ana approved round 3');
    });

    test('trims what it is given, and a blank note is none', () {
      final v = RoundVerdict(round: 1, kind: approved, by: '  ana ', at: t(0), note: '  \n ');
      expect(v.by, 'ana');
      expect(v.note, isNull);
      expect(RoundVerdict(round: 1, kind: approved, by: 'a', at: t(0), note: ' ok ').note, 'ok');
    });

    test('is refused without a round, a reviewer or a UTC time', () {
      // The population: each way a verdict cannot be, and the field each names.
      final cases = <String, RoundVerdict Function()>{
        'round': () => RoundVerdict(round: 0, kind: approved, by: 'ana', at: t(0)),
        'by': () => RoundVerdict(round: 1, kind: approved, by: '  ', at: t(0)),
        'at': () => RoundVerdict(round: 1, kind: approved, by: 'ana', at: DateTime(2026)),
      };
      for (final MapEntry(key: field, value: make) in cases.entries) {
        expect(make, throwsA(isA<ArgumentError>().having((e) => e.name, 'name', field)));
      }
    });

    test('does not read with an unknown verdict or a local time', () {
      final good = said('ana', 1, approved, 0).toJson();
      expect(
        () => RoundVerdict.fromJson({...good, 'verdict': 'ok'}, 'v'),
        throwsA(isA<FormatException>().having((e) => e.message, 'message', contains('v.verdict'))),
      );
      expect(
        () => RoundVerdict.fromJson({...good, 'at': '2026-12-03T10:00:00'}, 'v'),
        throwsA(isA<FormatException>().having((e) => e.message, 'message', contains('v.at'))),
      );
    });

    test('is refused on any round but the newest or its feature\'s newest, and with a note '
        'too long', () {
      final long = 'x' * (maxNoteLength + 1);
      const none = Known(FeatureOfRound.none());
      Known<FeatureOfRound> of(String name, int newest) => Known(FeatureOfRound(name, newest));
      final unknown = Unrecorded<FeatureOfRound>('feature.json does not read');
      // The population: each way a verdict is refused, and each way it is taken.
      final cases = <String, (RoundVerdict, int?, Recorded<FeatureOfRound>, Object?)>{
        'no round': (said('ana', 1, approved, 0), null, none, contains('no finished')),
        'the newest': (said('ana', 3, approved, 0), 3, none, null),
        'the newest, of a feature with a newer round': (
          // The galley's newest is always given on, whatever its feature says.
          said('ana', 3, approved, 0), 3, of('cart', 4), null,
        ),
        'an older round of no feature': (
          said('ana', 2, approved, 0),
          3,
          none,
          'round 2 is not the newest finished round, 3, and names no feature; give the '
              'verdict on that',
        ),
        'the newest of its feature': (said('ana', 2, approved, 0), 3, of('cart', 2), null),
        'an older round of its feature': (
          said('ana', 1, approved, 0),
          3,
          of('cart', 2),
          'round 1 is not the newest finished round, 3, nor the newest of its feature "cart", '
              '2; give the verdict on one of those',
        ),
        'a round whose feature is not known': (
          said('ana', 2, approved, 0),
          3,
          unknown,
          'round 2 is not the newest finished round, 3, and whether it is the newest of its '
              'feature is not known (feature.json does not read); give the verdict on round 3',
        ),
        'the newest, with a note too long': (
          said('ana', 3, changes, 0, note: long),
          3,
          none,
          contains('4001'),
        ),
        'its feature\'s newest, with a note too long': (
          said('ana', 2, changes, 0, note: long),
          3,
          of('cart', 2),
          contains('4001'),
        ),
        'a note as long as may be': (
          said('ana', 3, changes, 0, note: 'x' * maxNoteLength),
          3,
          none,
          null,
        ),
      };
      for (final MapEntry(key: name, value: (verdict, newest, feature, expected))
          in cases.entries) {
        expect(
          verdictRefusal(verdict, newest: newest, feature: feature),
          expected,
          reason: name,
        );
      }
    });

    test('its round\'s feature is read from the rounds after it, and one that does not read is '
        'not known', () async {
      // Rounds 1, 3 and 6 are of cart, 2 and 5 of menu, 4 of none; 7 is not finished.
      final named = {1: 'cart', 2: 'menu', 3: 'cart', 5: 'menu', 6: 'cart', 7: 'cart'};
      final read = <int>[];
      Future<RoundFeature?> featureOf(int n) async {
        read.add(n);
        return switch (named[n]) {
          null => null,
          final name => RoundFeature(name),
        };
      }

      const finished = [1, 2, 3, 4, 5, 6];
      Future<(String?, int?)> of(int n, [List<int> rounds = finished]) async =>
          switch (await featureOfRound(n, rounds, featureOf)) {
            Known(:final value) => (value.name, value.newest),
            Unrecorded(:final reason) => throw StateError(reason),
          };
      // The population: each finished round, and one that is not.
      expect(
        [
          for (final n in [1, 2, 3, 4, 5, 6, 7]) await of(n),
        ],
        [
          ('cart', 6),
          ('menu', 5),
          ('cart', 6),
          (null, null),
          ('menu', 5),
          ('cart', 6),
          (null, null),
        ],
      );
      read.clear();
      await of(7);
      expect(read, isEmpty, reason: 'a round not finished is not read');
      expect(await of(1, [1, 2, 3, 4]), ('cart', 3), reason: 'nor taken for the newest');

      Future<RoundFeature?> unread(int n) async =>
          n == 5 ? throw const FormatException('feature.json: not an object') : featureOf(n);
      expect(
        await featureOfRound(3, [1, 2, 3, 4, 5], unread),
        isA<Unrecorded<FeatureOfRound>>().having(
          (u) => u.reason,
          'reason',
          'round 5\'s feature does not read: feature.json: not an object',
        ),
        reason: 'a round after it that might be of cart is not taken for another feature',
      );
      Future<RoundFeature?> damaged(int n) async =>
          n == 5 ? throw const Refused.damaged('round 5: feature.json: not JSON') : featureOf(n);
      expect(
        await featureOfRound(3, [1, 2, 3, 4, 5], damaged),
        isA<Unrecorded<FeatureOfRound>>().having(
          (u) => u.reason,
          'reason',
          'round 5\'s feature does not read: round 5: feature.json: not JSON',
        ),
        reason: 'as a galley says a file that does not read',
      );
      Future<RoundFeature?> away(int n) async =>
          n == 5 ? throw const Refused.environment('the server did not answer') : featureOf(n);
      await expectLater(
        featureOfRound(3, [1, 2, 3, 4, 5], away),
        throwsA(isA<Refused>().having((r) => r.kind, 'kind', RefusalKind.environment)),
        reason: 'a refusal not about the rounds is passed on',
      );
      expect(
        await featureOfRound(3, finished, unread),
        isA<Known<FeatureOfRound>>().having((k) => k.value.newest, 'newest', 6),
        reason: 'one below a newer round of cart need not be read',
      );
      expect(
        await featureOfRound(6, finished, unread),
        isA<Known<FeatureOfRound>>().having((k) => k.value.newest, 'newest', 6),
        reason: 'a round before it is not read',
      );
    });
  });

  group('approvals', () {
    test('a round is approved when someone approves it and nobody asks for changes', () {
      // The population: every mix of what two reviewers' newest verdicts say.
      final cases = {
        'one approves': ([said('ana', 1, approved, 0)], true),
        'both approve': ([said('ana', 1, approved, 0), said('ben', 1, approved, 1)], true),
        'one asks for changes': ([said('ana', 1, changes, 0)], false),
        'one approves, one asks': (
          [said('ana', 1, approved, 0), said('ben', 1, changes, 1)],
          false,
        ),
        'asked, then approved': ([said('ana', 1, changes, 0), said('ana', 1, approved, 1)], true),
        'approved, then asked': ([said('ana', 1, approved, 0), said('ana', 1, changes, 1)], false),
        'nobody said': (<RoundVerdict>[], false),
      };
      for (final MapEntry(key: why, value: (verdicts, isApproved)) in cases.entries) {
        expect(Approvals.of(verdicts).approved(1), isApproved, reason: why);
      }
    });

    test('the newest word is by time, and two at once in the order recorded', () {
      // Listed out of order: ana's approval at minute 5 is her newest, though listed first.
      final byTime = Approvals.of([said('ana', 1, approved, 5), said('ana', 1, changes, 2)]);
      expect(byTime.on(1).single.kind, approved);
      // At the same minute, the one recorded later is newer.
      final same = Approvals.of([said('ana', 1, approved, 2), said('ana', 1, changes, 2)]);
      expect(same.on(1).single.kind, changes);
      // Past 32, Dart's sort is not stable (insertion sort below that is), so many verdicts at
      // a few times, listed out of time order, are what shows two at one time keep the order
      // recorded. Each reviewer's newest is the last listed at their latest time.
      final many = [
        for (var i = 0; i < 90; i++)
          said('r${i % 3}', 1, i % 4 < 2 ? approved : changes, (i * 7) % 5),
      ];
      final newest = {
        for (final by in ['r0', 'r1', 'r2'])
          by: many.lastWhere(
            (v) =>
                v.by == by && v.at == many.where((w) => w.by == by).map((w) => w.at).reduce(_later),
          ),
      };
      expect(Approvals.of(many).on(1), [...newest.values]);
    });

    test('is not carried forward: a newer round has none until it is given one', () {
      final a = Approvals.of([
        said('ana', 1, approved, 0),
        said('ben', 2, approved, 1),
        said('ana', 3, changes, 2),
      ]);
      expect(
        [
          for (final n in [1, 2, 3, 4]) a.approved(n),
        ],
        [true, true, false, false],
      );
      expect(a.on(4), isEmpty);
      expect(a.newestApproved, 2);
      // Each reviewer's newest, whatever round, by name.
      expect(
        [for (final v in a.latest) (v.by, v.round, v.kind)],
        [('ana', 3, changes), ('ben', 2, approved)],
      );
      expect(Approvals.of(const []).newestApproved, isNull);
    });

    test('names the reviewers still to speak on a round, in their order (DESIGN D36)', () {
      final a = Approvals.of([
        said('ana', 1, approved, 0),
        said('cy', 2, changes, 1),
        // Revoked, so not among the reviewers: their word stays, and waits on nobody.
        said('old', 2, approved, 2),
      ]);
      const reviewers = ['cy', 'ana', 'ben'];
      // The population: each reviewer who said something on round 2 is left out, the others
      // kept in the order given; a word on another round is no word on this one.
      expect(a.stillToSpeak(2, reviewers), ['ana', 'ben']);
      expect(a.stillToSpeak(1, reviewers), ['cy', 'ben']);
      expect(a.stillToSpeak(3, reviewers), reviewers);
      expect(a.stillToSpeak(2, const []), isEmpty);
    });
  });

  group('marks unresolved when a verdict was given', () {
    final template = markOn('m', FrameKey({'screen': 'home'}));
    Mark mark(String id, int raised, [List<MarkEvent> history = const []]) => Mark(
      id: id,
      frame: template.frame,
      anchor: template.anchor,
      pin: template.pin,
      note: 'too tight',
      by: 'ana',
      at: t(raised),
      history: history,
    );
    Answered answered(int minute) => Answered(
      Answer.wontFix(note: 'by design'),
      by: 'owner',
      at: t(minute),
    );

    test('counts what was raised by then and was neither verified nor withdrawn by then', () {
      final verdict = said('ana', 2, approved, 10);
      // The population: a mark on each side of the verdict's time, for every way it ends.
      final marks = {
        'open': (mark('open', 1), true),
        'answered before, not verified': (mark('ans', 1, [answered(5)]), true),
        'verified before': (mark('ver', 1, [answered(2), Verified(by: 'ana', at: t(3))]), false),
        'verified at the same time': (
          mark('same', 1, [answered(2), Verified(by: 'ana', at: t(10))]),
          false,
        ),
        'verified after': (mark('late', 1, [answered(2), Verified(by: 'ana', at: t(11))]), true),
        'withdrawn before': (mark('wd', 1, [Withdrawn('dupe', by: 'ana', at: t(4))]), false),
        'raised after': (mark('new', 12), false),
      };
      for (final MapEntry(key: why, value: (m, counted)) in marks.entries) {
        expect(unresolvedWhen(verdict, [m]), counted ? 1 : 0, reason: why);
      }
      expect(unresolvedWhen(verdict, [for (final (m, _) in marks.values) m]), 3);
    });

    test('a mark\'s status at a time replays only what was recorded by then', () {
      final m = mark('m', 1, [answered(5), Reopened('still clipped', by: 'ana', at: t(8))]);
      expect(
        [
          for (final at in [0, 1, 4, 5, 7, 8, 9]) m.statusAt(t(at)),
        ],
        [
          null,
          MarkStatus.open,
          MarkStatus.open,
          MarkStatus.answered,
          MarkStatus.answered,
          MarkStatus.reopened,
          MarkStatus.reopened,
        ],
      );
    });
  });
  group('who reviews a galley on this machine (DESIGN D50)', () {
    ReviewerChange change(String name, bool added, int minute) =>
        ReviewerChange(name: name, added: added, by: 'owner', at: t(minute));

    test('a change reads back what it wrote, trimmed', () {
      final c = ReviewerChange(name: ' ana ', added: true, by: ' owner ', at: t(1));
      expect((c.name, c.by), ('ana', 'owner'));
      expect(c.toJson(), {
        'name': 'ana',
        'change': 'added',
        'by': 'owner',
        'at': '2026-12-03T10:01:00.000Z',
      });
      for (final c in [change('ana', true, 1), change('ana', false, 2)]) {
        expect(ReviewerChange.fromJson(c.toJson(), 'c'), c);
      }
      expect(
        () => ReviewerChange.fromJson({...c.toJson(), 'change': 'promoted'}, 'c'),
        throwsA(isA<FormatException>().having((e) => e.message, 'message', contains('c.change'))),
      );
      // The population: each way a change cannot be, and the field each names.
      final cases = <String, ReviewerChange Function()>{
        'name': () => ReviewerChange(name: ' ', added: true, by: 'o', at: t(0)),
        'by': () => ReviewerChange(name: 'ana', added: true, by: ' ', at: t(0)),
        'at': () => ReviewerChange(name: 'ana', added: true, by: 'o', at: DateTime(2026)),
      };
      for (final MapEntry(key: field, value: make) in cases.entries) {
        expect(make, throwsA(isA<ArgumentError>().having((e) => e.name, 'name', field)));
      }
    });

    test('the reviewers are each name whose last change added it, sorted', () {
      expect(reviewersAfter([]), isEmpty);
      expect(
        reviewersAfter([
          change('cy', true, 1),
          change('ben', true, 2),
          change('ana', true, 3),
          change('ben', false, 4),
          change('cy', false, 5),
          change('cy', true, 6),
        ]),
        ['ana', 'cy'],
      );
    });

    test('a verdict is taken only from a reviewer, and never while who reviews is unknown', () {
      final named = Known(['ana', 'ben']);
      // The population: a reviewer, one padded, a name not among them, the same in another
      // case, a galley with none, and one whose reviewers are not known.
      final cases = <String, (String, Recorded<List<String>>, String?)>{
        'a reviewer': ('ana', named, null),
        'a reviewer, padded': (' ben ', named, null),
        'an agent under its own name': (
          'crawler-3',
          named,
          'only a reviewer gives a verdict, and crawler-3 is not one of this galley\'s: ana, ben',
        ),
        'another case': ('Ana', named, 'Ana is not one of'),
        'none named': ('ana', const Known(<String>[]), 'and this galley has none'),
        'not known': (
          'ana',
          Unrecorded('nobody named them'),
          'who reviews this galley is not known (nobody named them)',
        ),
      };
      for (final MapEntry(key: why, value: (by, reviewers, refusal)) in cases.entries) {
        expect(
          verdictByRefusal(by, reviewers),
          refusal == null ? isNull : contains(refusal),
          reason: why,
        );
      }
    });
  });
}

DateTime _later(DateTime a, DateTime b) => a.isAfter(b) ? a : b;
