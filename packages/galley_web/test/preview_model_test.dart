import 'package:flutter_test/flutter_test.dart';
import 'package:galley_core/galley_core.dart';
import 'package:galley_web/src/preview_model.dart';

import 'support.dart';

// The preview's navigator, driven with no widgets: which frame a tap, a variation or back
// shows, and what stays chosen through them (DESIGN D21).

Hotspot to(String uri) => Hotspot(
  id: 'lib/x.dart:1:1#0',
  rect: const LogicalRect(0, 0, 10, 10),
  leads: LeadsTo(Uri.parse(uri)),
);

Hotspot doing(Lead lead) =>
    Hotspot(id: 'lib/x.dart:1:1#1', rect: const LogicalRect(0, 0, 10, 10), leads: lead);

void main() {
  // home and settings on two devices at two text scales, on two platforms, in the base
  // scenario; home also in an empty scenario. settings has no empty one. Text 2.0 is rendered
  // only on the Pixel 7, as the planner pairs rather than crosses (DESIGN D9).
  List<RoundFrame> round() => [
    for (final screen in ['home', 'settings'])
      for (final scenario in ['base', if (screen == 'home') 'empty'])
        for (final on in [pixel7, small])
          for (final scale in ['1.0', if (on == pixel7) '2.0'])
            for (final platform in ['android', 'ios'])
              frameOf(
                screen,
                on,
                scenario: scenario,
                more: {'text-scale': scale, 'platform': platform},
              ),
  ];

  FrameKey key(
    String screen, {
    String scenario = 'base',
    DeviceProfile? on,
    String scale = '1.0',
    String platform = 'android',
  }) => keyOf(
    screen,
    on ?? pixel7,
    scenario: scenario,
    more: {'text-scale': scale, 'platform': platform},
  );

  test('opens on the frame it is given, with every value of it asked for', () {
    final p = PreviewSession(1, round(), key('home', on: small, platform: 'ios'));

    expect(p.current.record.key, key('home', on: small, platform: 'ios'));
    expect(p.wanted, {
      'scenario': 'base',
      'device': 'small-phone',
      'text-scale': '1.0',
      'platform': 'ios',
    });
    expect(p.differs, isEmpty);
    expect(p.canGoBack, isFalse);
  });

  // Said beside the frame, in the band kept for notes, not in a snackbar: one laid over the
  // phone, and gone in four seconds (observed on the first adopting app).
  test('a tap that stayed is held until the preview shows a frame again, and no longer', () {
    final p = PreviewSession(1, round(), key('home'));
    var told = 0;
    p.addListener(() => told++);
    expect(p.stayed, isNull);

    final still = doing(const StaysHere());
    p.follow(still);
    expect(p.stayed?.hotspot, same(still));
    expect(p.stayed?.result, isA<StayedPut>());
    expect(told, 1, reason: 'the page is told, so it says it');

    final nowhere = to('/nowhere');
    p.follow(nowhere);
    expect(p.stayed?.hotspot, same(nowhere), reason: 'the last tap, not the first');
    expect(p.stayed?.result, isA<NotRendered>());

    for (final (what, move) in <(String, void Function())>[
      ('a tap that moved', () => p.follow(to('/settings'))),
      ('back', p.back),
      ('a variation', () => p.choose('device', 'small-phone')),
      ('a link', () => p.show(key('settings'))),
    ]) {
      p.follow(still);
      expect(p.stayed, isNotNull, reason: 'before $what');
      move();
      expect(p.stayed, isNull, reason: what);
    }
  });

  test('refuses to open on a frame the round does not have', () {
    expect(() => PreviewSession(1, round(), key('nowhere')), throwsArgumentError);
  });

  test('a variation chosen everywhere stays chosen through taps and back', () {
    final p = PreviewSession(1, round(), key('home'));
    p.choose('platform', 'ios');
    p.choose('device', 'small-phone');
    expect(p.current.record.key, key('home', on: small, platform: 'ios'));

    expect(p.follow(to('/settings')), isA<Moved>());
    expect(p.current.record.key, key('settings', on: small, platform: 'ios'));

    p.back();
    expect(p.current.record.key, key('home', on: small, platform: 'ios'));
    // Positive control: the globals are not merely the start's. They were changed, and held.
    expect(p.wanted['platform'], 'ios');
  });

  test("a screen's own state follows the screen, and comes back with back", () {
    final p = PreviewSession(1, round(), key('home', scenario: 'empty'));

    p.follow(to('/settings'));
    // settings has no empty state: it shows its own, not a frame that differs, and says the
    // state it left.
    expect(p.current.record.key, key('settings'));
    expect(p.wanted['scenario'], 'base');
    expect(p.differs, isEmpty);
    expect(p.notKept, {'scenario': 'empty'});

    p.back();
    expect(p.current.record.key, key('home', scenario: 'empty'));
    expect(p.notKept, isEmpty);
  });

  test('a state the next screen has too is kept', () {
    final frames = [
      ...round(),
      frameOf(
        'settings',
        pixel7,
        scenario: 'empty',
        more: {'text-scale': '1.0', 'platform': 'android'},
      ),
    ];
    final p = PreviewSession(1, frames, key('home', scenario: 'empty'));

    p.follow(to('/settings'));
    expect(p.current.record.key, key('settings', scenario: 'empty'));
    expect(p.notKept, isEmpty);
  });

  test("a screen without the state asked for shows its own state that has the reviewer's "
      'device, and says so until the reviewer moves on or chooses a state', () {
    // settings in two states: `first`, the round's first, only on the small phone; `second`
    // on the Pixel 7 as well. The reviewer is on the Pixel 7, in a state settings lacks.
    final frames = [
      frameOf('home', pixel7, scenario: 'empty'),
      frameOf('settings', small, scenario: 'first'),
      frameOf('settings', small, scenario: 'second'),
      frameOf('settings', pixel7, scenario: 'second'),
      frameOf('about', pixel7, scenario: 'second'),
      frameOf('about', small, scenario: 'second'),
    ];
    final p = PreviewSession(1, frames, keyOf('home', pixel7, scenario: 'empty'));

    expect(p.follow(to('/settings')), isA<Moved>());
    expect(p.current.record.key, keyOf('settings', pixel7, scenario: 'second'));
    expect(p.differs, isEmpty);
    expect(p.notKept, {'scenario': 'empty'});

    // A variation everywhere: the same screen in the same state, so still said.
    p.choose('device', 'small-phone');
    expect(p.current.record.key, keyOf('settings', small, scenario: 'second'));
    expect(p.notKept, {'scenario': 'empty'});

    // A state chosen here is the reviewer's own: nothing left to say.
    p.choose('scenario', 'first');
    expect(p.current.record.key, keyOf('settings', small, scenario: 'first'));
    expect(p.notKept, isEmpty);

    // Moving on in a state the next screen has: nothing to say either.
    p.choose('scenario', 'second');
    p.follow(to('/about'));
    expect(p.current.record.key, keyOf('about', small, scenario: 'second'));
    expect(p.notKept, isEmpty);
  });

  test('a link shown from the board says nothing was left behind', () {
    final frames = [frameOf('home', pixel7, scenario: 'empty'), frameOf('settings', pixel7)];
    final p = PreviewSession(1, frames, keyOf('home', pixel7, scenario: 'empty'));
    p.follow(to('/settings'));
    expect(p.notKept, {'scenario': 'empty'});

    expect(p.show(keyOf('home', pixel7, scenario: 'empty')), isTrue);
    expect(p.notKept, isEmpty);
  });

  test('a value not rendered here shows the nearest frame and says what differs', () {
    final p = PreviewSession(1, round(), key('home', scale: '2.0'));
    p.choose('device', 'small-phone');

    // No small phone at 2.0: the device is kept, being nearer than the text scale.
    expect(p.current.record.key, key('home', on: small));
    expect(p.differs, {'text-scale': '2.0'});
    expect(p.rendered('device', 'small-phone'), isFalse);
    expect(p.rendered('device', 'pixel-7'), isTrue);

    // Asked again, it is shown exactly, and nothing differs.
    p.choose('device', 'pixel-7');
    expect(p.current.record.key, key('home', scale: '2.0'));
    expect(p.differs, isEmpty);
  });

  test('a tap that leads elsewhere unrendered, or nowhere, leaves the preview where it is', () {
    final p = PreviewSession(1, round(), key('home'));
    var told = 0;
    p.addListener(() => told++);

    expect(p.follow(to('/checkout')), isA<NotRendered>());
    expect(p.follow(doing(const ChangesHere())), isA<StayedPut>());
    expect(p.follow(doing(const StaysHere())), isA<StayedPut>());
    expect(p.follow(doing(const LeadUnknown('x'))), isA<StayedPut>());

    expect(p.current.record.key, key('home'));
    expect(p.canGoBack, isFalse);
    // Each is told, as the reason it stayed ([PreviewSession.stayed]) changed; the frame did
    // not.
    expect(told, 4);
    p.follow(to('/settings'));
    expect(told, 5);
  });

  test('a tap is matched on the uri the router reported, query included', () {
    final frames = [
      frameOf('home', pixel7),
      frameOf('item', pixel7, uri: Uri.parse('/items?id=2')),
      frameOf('item-one', pixel7, uri: Uri.parse('/items?id=1')),
    ];
    final p = PreviewSession(1, frames, keyOf('home', pixel7));

    p.follow(to('/items?id=1'));
    expect(p.current.record.key, keyOf('item-one', pixel7));
  });

  test('a tap prefers the screen in the current scenario when two show the uri', () {
    final frames = [
      frameOf('home', pixel7, scenario: 'empty'),
      frameOf('list', pixel7, uri: Uri.parse('/list')),
      frameOf('list-empty', pixel7, scenario: 'empty', uri: Uri.parse('/list')),
    ];
    final p = PreviewSession(1, frames, keyOf('home', pixel7, scenario: 'empty'));

    p.follow(to('/list'));
    expect(p.current.record.key, keyOf('list-empty', pixel7, scenario: 'empty'));
  });

  test('the axes a reviewer can change, local first, and the values of each', () {
    final p = PreviewSession(1, round(), key('settings'));

    expect(p.axes, ['scenario', 'device', 'platform', 'text-scale']);
    expect(PreviewSession.isLocal('scenario'), isTrue);
    expect(PreviewSession.isLocal('device'), isFalse);
    // This screen has one state; the round has two. A global axis lists the round's values.
    expect(p.valuesOf('scenario'), ['base']);
    expect(p.valuesOf('device'), ['pixel-7', 'small-phone']);
    expect(p.valuesOf('text-scale'), ['1.0', '2.0']);
  });

  test('an axis with one value is not offered, and a global one lists other screens\' values', () {
    final frames = [
      frameOf('home', pixel7, more: {'locale': 'en'}),
      frameOf('home', small, more: {'locale': 'en'}),
      frameOf('about', pixel7, more: {'locale': 'en'}),
    ];
    final p = PreviewSession(1, frames, keyOf('about', pixel7, more: {'locale': 'en'}));

    // Population: device is offered. Absence: locale and scenario, one value each, are not.
    expect(p.axes, ['device']);
    // about was rendered on one device; the small phone is still there to choose, for the
    // screens the reviewer goes on to.
    expect(p.valuesOf('device'), ['pixel-7', 'small-phone']);
    expect(p.rendered('device', 'small-phone'), isFalse);
  });

  test('back walks the taps in reverse, and stops at the start', () {
    final frames = [frameOf('a', pixel7), frameOf('b', pixel7), frameOf('c', pixel7)];
    final p = PreviewSession(1, frames, keyOf('a', pixel7));
    p.follow(to('/b'));
    p.follow(to('/c'));
    // A variation is not a step: back does not undo it.
    p.choose('device', 'pixel-7');

    p.back();
    expect(p.current.record.key, keyOf('b', pixel7));
    p.back();
    expect(p.current.record.key, keyOf('a', pixel7));
    expect(p.canGoBack, isFalse);
    p.back();
    expect(p.current.record.key, keyOf('a', pixel7));
  });

  test('show jumps to a frame from elsewhere, and is a step back can undo', () {
    final p = PreviewSession(1, round(), key('home'));

    expect(p.show(key('settings', on: small, platform: 'ios')), isTrue);
    expect(p.current.record.key, key('settings', on: small, platform: 'ios'));
    expect(p.wanted['platform'], 'ios');
    expect(p.show(key('nowhere')), isFalse);
    expect(p.current.record.key, key('settings', on: small, platform: 'ios'));

    p.back();
    expect(p.current.record.key.values['screen'], 'home');
  });

  group('the screen after a tap that changes it in place (DESIGN D23)', () {
    // Menu was captured after its tap on home's base state on both devices; Sheet on the
    // Pixel 7 only. home's empty state has neither. Every after-frame is listed before the
    // frame it was captured from, so no test passes by the round's order alone.
    final menu = Hotspot(
      id: 'lib/x.dart:2:2#0',
      rect: const LogicalRect(0, 0, 10, 10),
      label: 'Menu',
      leads: ChangesHere.captured('aaaa000011112222'),
    );
    final sheet = Hotspot(
      id: 'lib/x.dart:3:3#0',
      rect: const LogicalRect(0, 0, 10, 10),
      leads: ChangesHere.captured('bbbb000011112222'),
    );
    RoundFrame after(Hotspot tap, DeviceProfile on) => frameOf(
      'home',
      on,
      more: {FrameKey.afterAxis: (tap.leads as ChangesHere).after!},
      after: tap,
    );
    List<RoundFrame> round() => [
      after(menu, pixel7),
      after(menu, small),
      after(sheet, pixel7),
      for (final on in [pixel7, small])
        for (final scenario in ['base', 'empty']) frameOf('home', on, scenario: scenario),
      frameOf('settings', pixel7),
      frameOf('settings', small),
    ];
    FrameKey home({DeviceProfile? on, String scenario = 'base', Hotspot? tapped}) => keyOf(
      'home',
      on ?? pixel7,
      scenario: scenario,
      more: {if (tapped != null) FrameKey.afterAxis: (tapped.leads as ChangesHere).after!},
    );

    test('a tap moves to the frame captured after it, and back returns from it', () {
      final p = PreviewSession(1, round(), home());

      expect(p.follow(menu), isA<Moved>());
      expect(p.current.record.key, home(tapped: menu));
      expect(p.current.record.after, menu);
      expect(p.differs, isEmpty);
      expect(p.notKept, isEmpty);
      expect(p.canGoBack, isTrue);

      p.back();
      expect(p.current.record.key, home());
      expect(p.current.record.after, isNull);
      expect(p.canGoBack, isFalse);
    });

    test('the same tap on another device shows that device\'s capture of it', () {
      final p = PreviewSession(1, round(), home(on: small));
      p.follow(menu);
      expect(p.current.record.key, home(on: small, tapped: menu));
    });

    test('a variation chosen on it keeps the tap where the round has it, and says where not', () {
      final p = PreviewSession(1, round(), home());
      p.follow(menu);
      p.choose('device', small.id);
      expect(p.current.record.key, home(on: small, tapped: menu));
      expect(p.differs, isEmpty);

      // Sheet was captured on the Pixel 7 only: what was tapped outranks the device, and the
      // device not as asked is said.
      p.back();
      p.back();
      expect(p.current.record.key, home(on: small));
      p.choose('device', pixel7.id);
      p.follow(sheet);
      p.choose('device', small.id);
      expect(p.current.record.key, home(tapped: sheet));
      expect(p.differs, {'device': small.id});

      // The screen's own state outranks the tap: the empty state was never tapped, and shows
      // as itself, with nothing said to differ.
      p.choose('scenario', 'empty');
      expect(p.current.record.key, home(on: small, scenario: 'empty'));
      expect(p.differs, isEmpty);
    });

    test('moving to another screen leaves the tap behind, and back brings it again', () {
      final p = PreviewSession(1, round(), home());
      p.follow(menu);
      expect(p.follow(to('/settings')), isA<Moved>());
      expect(p.current.record.key, keyOf('settings', pixel7));
      expect(p.differs, isEmpty);

      p.back();
      expect(p.current.record.key, home(tapped: menu));
      // And a tap back to home lands on home as the app opens it, not on a capture after a
      // tap on it, though those come first in the round.
      p.follow(to('/settings'));
      expect(p.follow(to('/home')), isA<Moved>());
      expect(p.current.record.key, home());
    });

    test('a tap on it that goes back moves to the frame it was captured from, on its device', () {
      final p = PreviewSession(1, round(), home(on: small));
      p.follow(menu);
      expect(p.follow(doing(const GoesBack())), isA<Moved>());
      expect(p.current.record.key, home(on: small));
      expect(p.stayed, isNull);
      // Remembered, as every tap that moves: back shows the screen after the tap again.
      p.back();
      expect(p.current.record.key, home(on: small, tapped: menu));
    });

    test('a chain of taps moves a tap at a time, and a tap that goes back goes one tap back', () {
      final oat = Hotspot(
        id: 'lib/x.dart:5:5#0',
        rect: const LogicalRect(0, 0, 10, 10),
        label: 'Oat',
        leads: ChangesHere.captured('aaaa000011112222.eeee000011112222'),
      );
      final chosen = home().afterTap('aaaa000011112222').afterTap('eeee000011112222');
      final p = PreviewSession(1, [
        ...round(),
        frameOf(
          'home',
          pixel7,
          more: {FrameKey.afterAxis: chosen[FrameKey.afterAxis]!},
          after: oat,
        ),
      ], home());
      p.follow(menu);
      expect(p.follow(oat), isA<Moved>());
      expect(p.current.record.key, chosen);
      expect(p.follow(doing(const GoesBack())), isA<Moved>());
      expect(p.current.record.key, home(tapped: menu), reason: 'one tap back, not to home');
      p.back();
      p.back();
      p.back();
      expect(p.current.record.key, home());
    });

    // DESIGN D26: the review a draft opens is in no scenario, so only its capture shows it.
    test('a tap to a screen only a tap opens moves to the frame captured after it, and a tap '
        'there that goes back moves to the frame it was tapped on', () {
      final review = Hotspot(
        id: 'lib/x.dart:6:6#0',
        rect: const LogicalRect(0, 0, 10, 10),
        label: 'Review',
        leads: LeadsTo.captured(Uri.parse('/review'), 'cccc000011112222'),
      );
      final reviewed = frameOf(
        'home',
        pixel7,
        uri: Uri.parse('/review'),
        more: {FrameKey.afterAxis: 'cccc000011112222'},
        after: review,
      );
      final p = PreviewSession(1, [reviewed, ...round()], home());
      expect(p.follow(review), isA<Moved>());
      expect(p.current.record.key, home().afterTap('cccc000011112222'));
      expect(p.follow(doing(const GoesBack())), isA<Moved>());
      expect(p.current.record.key, home());

      // Not captured from this state, it is a tap to a screen the round did not render.
      p.choose('scenario', 'empty');
      final result = p.follow(review);
      expect((result as NotRendered).uri, Uri.parse('/review'));
      expect(p.current.record.key, home(scenario: 'empty'));
      // Nor is its capture where a tap to its uri lands: it shows the review after a tap.
      expect(p.follow(to('/review')), isA<NotRendered>());
    });

    test('a tap that goes back, where no tap came before, stays put and says so', () {
      final p = PreviewSession(1, round(), home());
      final result = p.follow(doing(const GoesBack()));
      expect((result as StayedPut).lead, isA<GoesBack>());
      expect(p.current.record.key, home());
      expect(p.canGoBack, isFalse);
    });

    test('a tap whose capture the round lacks, or that was not captured, stays put', () {
      final p = PreviewSession(1, round(), home(scenario: 'empty'));
      // Captured, but not from this state.
      expect(p.follow(menu), isA<StayedPut>());
      expect(p.follow(doing(const ChangesHere())), isA<StayedPut>());
      expect(p.current.record.key, home(scenario: 'empty'));
      expect(p.canGoBack, isFalse);
    });

    test('is never where a tap to a uri lands, though it shows that uri alone', () {
      // A capture after a tap that put a query on the uri: no frame of the screen as the app
      // opens it shows that uri, and a tap to it is not taken there.
      final frames = [
        frameOf(
          'home',
          pixel7,
          uri: Uri.parse('/home?menu=open'),
          more: {FrameKey.afterAxis: 'aaaa000011112222'},
          after: menu,
        ),
        frameOf('home', pixel7),
        frameOf('settings', pixel7),
      ];
      final p = PreviewSession(1, frames, keyOf('settings', pixel7));
      expect(p.follow(to('/home?menu=open')), isA<NotRendered>());
      expect(p.current.record.key, keyOf('settings', pixel7));
      // Positive control: the uri of the screen as the app opens it is followed.
      expect(p.follow(to('/home')), isA<Moved>());
    });

    test('is not a variation to choose', () {
      final p = PreviewSession(1, round(), home());
      expect(p.axes, ['scenario', 'device']);
      expect(p.axes, isNot(contains(FrameKey.afterAxis)));
    });

    test('a link from elsewhere opens on it, and a step back leaves it', () {
      final p = PreviewSession(1, round(), keyOf('settings', pixel7));
      expect(p.show(home(tapped: menu)), isTrue);
      expect(p.current.record.key, home(tapped: menu));
      p.choose('device', small.id);
      expect(p.current.record.key, home(on: small, tapped: menu));
    });
  });

  group('a page below the fold (DESIGN D25)', () {
    // A long home: three pages on the Pixel 7 and two on the small phone, each captured as far
    // as the host asked; on the Pixel 7's second page, a tap that opens a panel, captured. The
    // pages are listed before the first, so no test passes by the round's order alone.
    final open = Hotspot(
      id: 'lib/x.dart:7:7#0',
      rect: const LogicalRect(0, 0, 10, 10),
      label: 'Open',
      leads: ChangesHere.captured('aaaa000011112222'),
    );
    FrameKey home({int page = 0, DeviceProfile? on, Hotspot? tapped}) => keyOf(
      'home',
      on ?? pixel7,
      more: {
        if (page > 0) FrameKey.scrollAxis: '$page',
        if (tapped != null) FrameKey.afterAxis: (tapped.leads as ChangesHere).after!,
      },
    );
    RoundFrame page(int n, DeviceProfile on, {Hotspot? tapped}) {
      final key = home(page: n, on: on, tapped: tapped);
      return RoundFrame(recordOf(key, on, after: tapped), null);
    }

    List<RoundFrame> round() => [
      page(2, pixel7),
      page(1, pixel7, tapped: open),
      page(1, pixel7),
      page(1, small),
      page(0, pixel7),
      page(0, small),
      frameOf('settings', pixel7),
      frameOf('settings', small),
    ];

    test('moves a page down and up, and stops at either end of what was captured', () {
      final p = PreviewSession(1, round(), home());
      expect(p.previousPageFrame, isNull);
      expect(p.previousPage(), isFalse);
      expect(p.current.record.key, home());

      expect(p.nextPage(), isTrue);
      expect(p.current.record.key, home(page: 1));
      expect(p.nextPage(), isTrue);
      expect(p.current.record.key, home(page: 2));
      expect(p.nextPageFrame, isNull);
      expect(p.nextPage(), isFalse, reason: 'the last page captured');
      expect(p.current.record.key, home(page: 2));

      expect(p.previousPage(), isTrue);
      expect(p.current.record.key, home(page: 1));
      expect(p.differs, isEmpty);
      expect(p.notKept, isEmpty);
    });

    test('a page moved is not a step back: back goes to the screen before', () {
      final p = PreviewSession(1, round(), keyOf('settings', pixel7));
      p.follow(to('/home'));
      p.nextPage();
      p.nextPage();
      expect(p.canGoBack, isTrue);
      p.back();
      expect(p.current.record.key, keyOf('settings', pixel7));
      expect(p.canGoBack, isFalse);
    });

    test('a tap on a page moves to the screen after it on that page, and back returns there', () {
      final p = PreviewSession(1, round(), home());
      p.nextPage();
      expect(p.follow(open), isA<Moved>());
      expect(p.current.record.key, home(page: 1, tapped: open));
      // Its own page below and above were never captured: the frame tapped is not a page.
      expect(p.nextPageFrame, isNull);
      expect(p.previousPageFrame, isNull);
      p.back();
      expect(p.current.record.key, home(page: 1));
    });

    test('a device chosen keeps the page where the round has it, and says where not', () {
      final p = PreviewSession(1, round(), home());
      p.nextPage();
      p.choose('device', small.id);
      expect(p.current.record.key, home(page: 1, on: small));
      expect(p.differs, isEmpty);

      // The small phone has no third page: the page outranks the device, as a tap does.
      p.choose('device', pixel7.id);
      p.nextPage();
      p.choose('device', small.id);
      expect(p.current.record.key, home(page: 2));
      expect(p.differs, {'device': small.id});
    });

    test('a screen opens at its top, though its pages come first in the round', () {
      final p = PreviewSession(1, round(), keyOf('settings', small));
      expect(p.follow(to('/home')), isA<Moved>());
      expect(p.current.record.key, home(on: small));
      // And from a page of another screen, the one moved to opens at its top too.
      final q = PreviewSession(1, [...round(), frameOf('settings', pixel7)], home(page: 2));
      q.follow(to('/settings'));
      expect(q.current.record.key, keyOf('settings', pixel7));
      expect(q.wanted, isNot(contains(FrameKey.scrollAxis)));
    });

    test('is not a variation to choose', () {
      final p = PreviewSession(1, round(), home());
      expect(p.axes, ['device']);
      expect(p.axes, isNot(contains(FrameKey.scrollAxis)));
    });

    test('a link opens on a page, and asks for it', () {
      final p = PreviewSession(1, round(), keyOf('settings', pixel7));
      expect(p.show(home(page: 2)), isTrue);
      expect(p.wanted[FrameKey.scrollAxis], '2');
      expect(p.previousPage(), isTrue);
      expect(p.current.record.key, home(page: 1));
    });
  });
}
