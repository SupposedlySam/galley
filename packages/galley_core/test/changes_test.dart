import 'package:galley_core/galley_core.dart';
import 'package:test/test.dart';

import 'rounds.dart';

FrameKey _key(String screen) => FrameKey({'screen': screen, 'device': 'pixel-7'});

/// A frame of [screen] whose pixels digest to [pixels], with an image unless [image] is false.
/// What a screen reader and a tap find on it digest to [semantics].
RoundFrame _frame(
  String screen,
  String? pixels, {
  bool image = true,
  String? semantics,
  List<Lead>? taps,
  int line = 10,
}) {
  final r = frameRecord(_key(screen), tree: null);
  return RoundFrame(
    FrameRecord.fromJson({
      ...r.toJson(),
      if (image) 'image': 'frames/$screen.png',
      'pixels': ?pixels,
      'semantics': ?semantics,
      if (taps != null)
        'hotspots': [
          for (final (i, lead) in taps.indexed)
            Hotspot(
              id: 'lib/$screen.dart:$line:3#$i',
              rect: LogicalRect(0, 40.0 * i, 100, 40),
              leads: lead,
            ).toJson(),
        ],
    }, screen),
    null,
  );
}

String _d(String c) => c * 64;

String _unread(int n) =>
    'round $n has no digest of what a screen reader and a tap find on it: it was packed before '
    '0.5.34, with semantics off, or its two renders read them differently';

void main() {
  group('changesSince', () {
    test('says of every frame whether it is new, changed, the same or gone, in order', () {
      final since = [
        _frame('home', _d('a')),
        _frame('cart', _d('b')),
        _frame('old', _d('c')),
        _frame('menu', _d('d')),
      ];
      final shown = [
        _frame('menu', _d('d')),
        _frame('home', _d('e')),
        _frame('new', _d('f')),
        _frame('cart', _d('b')),
      ];
      expect(changesSince(since, shown, sinceN: 3, shownN: 5).map((c) => '$c'), [
        'FrameSame(${_key('menu')})',
        'FrameChanged(${_key('home')})',
        'FrameAdded(${_key('new')})',
        'FrameSame(${_key('cart')})',
        'FrameGone(${_key('old')})',
      ]);
    });

    test('a frame with no digest on either side is not compared, and says which and why', () {
      final since = [
        _frame('older', null),
        _frame('blank', null, image: false),
        _frame('both', _d('a')),
        _frame('now', _d('a')),
      ];
      final shown = [
        _frame('older', _d('a')),
        _frame('blank', _d('a')),
        _frame('both', _d('a')),
        _frame('now', null, image: false),
      ];
      final changes = changesSince(since, shown, sinceN: 3, shownN: 5);
      expect(
        [
          for (final c in changes)
            if (c case FrameUncompared(:final key, :final why)) (key.values['screen'], why),
        ],
        [
          ('older', 'round 3 did not record a digest of its pixels: it was packed before 0.3.10'),
          ('blank', 'nothing was captured of it in round 3'),
          ('now', 'nothing was captured of it in round 5'),
        ],
      );
      expect(changes[2], isA<FrameSame>(), reason: 'the one with both digests is compared');
      expect(changes, hasLength(4));
    });

    test('the same pixels are told apart by what a screen reader and a tap find (DESIGN D37)', () {
      final since = [
        _frame('label', _d('a'), semantics: _d('1')),
        _frame('same', _d('b'), semantics: _d('2')),
        _frame('drawn', _d('c'), semantics: _d('3')),
        _frame('older', _d('d')),
        _frame('off', _d('e'), semantics: _d('5')),
      ];
      final shown = [
        _frame('label', _d('a'), semantics: _d('9')),
        _frame('same', _d('b'), semantics: _d('2')),
        _frame('drawn', _d('f'), semantics: _d('3')),
        _frame('older', _d('d'), semantics: _d('4')),
        _frame('off', _d('e')),
      ];
      final changes = changesSince(since, shown, sinceN: 3, shownN: 5);
      expect(changes.map((c) => '$c'), [
        'FrameChanged(${_key('label')}, unseen)',
        'FrameSame(${_key('same')})',
        'FrameChanged(${_key('drawn')})',
        'FrameSame(${_key('older')})',
        'FrameSame(${_key('off')})',
      ]);
      expect(
        [
          for (final c in changes)
            if (c case FrameSame(:final key, :final pixelsAlone))
              (key.values['screen'], pixelsAlone),
        ],
        [('same', null), ('older', _unread(3)), ('off', _unread(5))],
      );
      expect(
        sinceCounts(changes),
        '2 changed (1 where no pixel shows) · 0 new · 0 gone · 0 not compared · '
        '3 the same (2 by their pixels alone)',
      );
    });

    test('the same pixels and semantics are told apart by where a tap both rounds followed leads '
        '(DESIGN D37)', () {
      final cart = LeadsTo(Uri.parse('/cart'));
      // Pixels and semantics the same on each frame but the last two, which have no semantics
      // digest: only where the taps lead tells them apart. Each tap's widget is two lines lower
      // in the round shown, as after an edit above it: a tap is paired by its place in the list.
      final cases = {
        'elsewhere': ([cart], [LeadsTo(Uri.parse('/menu'))], 'unseen'),
        'another-kind': ([const StaysHere()], [const ChangesHere()], 'unseen'),
        'back': ([const GoesBack()], [const StaysHere()], 'unseen'),
        'a-tap-more': ([cart], [cart, const StaysHere()], 'unseen'),
        'captured-apart': (
          [cart, ChangesHere.captured('a1')],
          [cart, ChangesHere.captured('b2')],
          'same',
        ),
        'known-once': (
          [const LeadUnknown('not explored'), cart],
          [LeadsTo(Uri.parse('/menu')), cart],
          'same',
        ),
        'not-recorded': (null, [cart], 'same'),
      };
      final since = [
        for (final MapEntry(key: s, value: (then, _, _)) in cases.entries)
          _frame(s, _d('a'), semantics: _d('1'), taps: then),
        _frame('unread', _d('a'), taps: [cart]),
        _frame('unread-alike', _d('a'), taps: [cart]),
      ];
      final shown = [
        for (final MapEntry(key: s, value: (_, now, _)) in cases.entries)
          _frame(s, _d('a'), semantics: _d('1'), taps: now, line: 12),
        _frame('unread', _d('a'), taps: [const StaysHere()], line: 12),
        _frame('unread-alike', _d('a'), taps: [cart], line: 12),
      ];
      final changes = changesSince(since, shown, sinceN: 3, shownN: 4);
      expect(changes.map((c) => '$c'), [
        for (final MapEntry(key: s, value: (_, _, kind)) in cases.entries)
          kind == 'unseen' ? 'FrameChanged(${_key(s)}, unseen)' : 'FrameSame(${_key(s)})',
        'FrameChanged(${_key('unread')}, unseen)',
        'FrameSame(${_key('unread-alike')})',
      ]);
      expect(
        [
          for (final c in changes)
            if (c case FrameSame(:final key, :final pixelsAlone?))
              (key.values['screen'], pixelsAlone),
        ],
        [('unread-alike', _unread(3))],
        reason: 'a lead not known says nothing of the semantics, which were compared',
      );
    });

    test('the counts say nothing of unseen changes or pixels alone when there are none', () {
      final round = [_frame('home', _d('a'), semantics: _d('1'))];
      expect(
        sinceCounts(changesSince(round, round, sinceN: 5, shownN: 5)),
        '0 changed · 0 new · 0 gone · 0 not compared · 1 the same',
      );
    });

    test('against the same round, every frame is the same', () {
      final round = [_frame('home', _d('a')), _frame('cart', _d('b'))];
      final changes = changesSince(round, round, sinceN: 5, shownN: 5);
      expect(changes, hasLength(2));
      expect(changes, everyElement(isA<FrameSame>()));
    });
  });
}
