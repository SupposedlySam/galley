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
    expect(told, 0);
    // Positive control: a tap that moves does tell.
    p.follow(to('/settings'));
    expect(told, 1);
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
}
