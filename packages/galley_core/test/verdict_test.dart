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

    test('is refused on any round but the newest, and with a note too long', () {
      final long = 'x' * (maxNoteLength + 1);
      // The population: each way a verdict is refused, and one that is not.
      expect(verdictRefusal(said('ana', 1, approved, 0), newest: null), contains('no finished'));
      expect(
        verdictRefusal(said('ana', 2, approved, 0), newest: 3),
        'round 2 is not the newest finished round, 3; give the verdict on that',
      );
      expect(verdictRefusal(said('ana', 3, changes, 0, note: long), newest: 3), contains('4001'));
      expect(
        verdictRefusal(said('ana', 3, changes, 0, note: 'x' * maxNoteLength), newest: 3),
        null,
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
}

DateTime _later(DateTime a, DateTime b) => a.isAfter(b) ? a : b;
