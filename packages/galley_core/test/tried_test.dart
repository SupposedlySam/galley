import 'dart:convert';

import 'package:galley_core/galley_core.dart';
import 'package:test/test.dart';

import 'trees.dart';

void main() {
  FrameKey frame(String screen, {String device = 'phone', String scenario = 'open'}) =>
      FrameKey({'device': device, 'scenario': scenario, 'screen': screen});

  Hotspot hotspot(String id, Lead leads) =>
      Hotspot(id: id, rect: const LogicalRect(0, 0, 40, 40), leads: leads);

  final cart = TriedHotspot(hotspot('lib/cart.dart:12:7#0', const ChangesHere()));
  final menu = TriedHotspot(hotspot('lib/cart.dart:30:9#1', LeadsTo(Uri.parse('/menu'))));

  group('a place tried', () {
    test('is one place on every frame of its screen, and another on any other screen, round '
        'or reviewer', () {
      final first = Tried(round: 3, frame: frame('cart'), place: cart, by: 'ana');
      // The population: every way a second try can differ, each with what it should be.
      final cases = {
        'another device of the screen': (frame(device: 'tablet', 'cart'), 3, 'ana', true),
        'another state of the screen': (frame(scenario: 'closed', 'cart'), 3, 'ana', true),
        'another screen': (frame('home'), 3, 'ana', false),
        'another round': (frame('cart'), 4, 'ana', false),
        'another reviewer': (frame('cart'), 3, 'ben', false),
      };
      for (final MapEntry(key: why, value: (f, n, by, same)) in cases.entries) {
        final again = Tried(round: n, frame: f, place: cart, by: by);
        expect(again.samePlace(first), same, reason: why);
        expect(withTried([first], again).length, same ? 1 : 2, reason: why);
      }
      // Another hotspot on the same frame is another place.
      expect(Tried(round: 3, frame: frame('cart'), place: menu, by: 'ana').samePlace(first), false);
    });

    test('kept once, however often it is tapped, and in the order first tried', () {
      final a = Tried(round: 3, frame: frame('cart'), place: cart, by: 'ana');
      final b = Tried(round: 3, frame: frame('cart'), place: menu, by: 'ana');
      var kept = <Tried>[];
      for (var i = 0; i < 50; i++) {
        kept = withTried(kept, a);
        kept = withTried(kept, b);
      }
      expect(kept, [a, b]);
      // Unchanged, not a copy: the local galley writes nothing for a try it has.
      final same = withTried(kept, a);
      expect(identical(same, kept), true);
    });

    test('a click on no hotspot is the app widget under it, named as a hotspot is', () {
      final t = tree([
        root,
        node([0], 'Scaffold', rect: const LogicalRect(0, 0, 400, 800), at: loc(10)),
        node(
          [0, 0],
          'Card',
          rect: const LogicalRect(0, 100, 400, 200),
          at: loc(20),
          key: "[<'c'>]",
        ),
        // A widget the recorder kept with no location: a click on it names its card.
        node([0, 0, 0], 'RichText', rect: const LogicalRect(10, 110, 100, 20)),
      ]);
      final cases = {
        (20.0, 115.0): "package:app/screen.dart:20:5[<'c'>]",
        (200.0, 250.0): 'package:app/screen.dart:20:5[<\'c\'>]',
        (200.0, 500.0): 'package:app/screen.dart:10:5',
      };
      for (final MapEntry(key: (x, y), value: widget) in cases.entries) {
        final at = TriedWidget.at(t, x, y);
        expect(at.widget, widget, reason: '($x, $y)');
      }
      // Under nothing the app built: said, as for a hotspot, and still one place.
      final bare = tree([root]);
      expect(TriedWidget.at(bare, 5, 5).widget, 'outside the app');
      // A frame whose widgets were not read: not known, never "outside the app".
      expect(TriedWidget.at(null, 5, 5).widget, TriedWidget.notRead);
      expect(TriedWidget.notRead, isNot('outside the app'));
    });

    test('a hotspot and a widget never name one place', () {
      // A hotspot's id is its widget's, then its index: the widget alone is another place.
      final widget = TriedWidget.at(
        tree([
          root,
          node(
            [0],
            'Button',
            rect: const LogicalRect(0, 0, 40, 40),
            at: loc(12, 7, 'lib/cart.dart'),
          ),
        ]),
        5,
        5,
      );
      expect(widget.widget, 'lib/cart.dart:12:7');
      expect(widget.id, isNot(cart.id));
      expect(cart.hotspot.id, startsWith(widget.widget));
      // Nor when a hotspot's id is only its widget's: Hotspot takes any id, and a place is
      // still kept apart by what was tapped.
      final bare = TriedHotspot(hotspot(widget.widget, const StaysHere()));
      expect(bare.id, isNot(widget.id));
    });

    test('reads back what it writes, and refuses what cannot be', () {
      final kept = [
        Tried(round: 3, frame: frame('cart'), place: cart, by: 'ana'),
        Tried(round: 1, frame: frame('home'), place: menu, by: 'ben'),
        Tried(
          round: 2,
          frame: frame('home'),
          place: const TriedWidget('lib/home.dart:3:4', type: 'Text'),
          by: 'ana',
        ),
        Tried(
          round: 2,
          frame: frame('home'),
          place: const TriedWidget(TriedWidget.notRead),
          by: 'a',
        ),
      ];
      for (final t in kept) {
        final back = Tried.fromJson(t.toJson(), 'tried');
        expect(back.toJson(), t.toJson());
        expect(back.samePlace(t), true);
      }
      expect(kept[2].toJson(), {
        'round': 2,
        'frame': 'device=phone;scenario=open;screen=home',
        'by': 'ana',
        'widget': 'lib/home.dart:3:4',
        'type': 'Text',
      });
      final good = kept[0].toJson();
      for (final (bad, says) in [
        ({...good, 'round': 0}, 'round'),
        ({...good, 'by': '  '}, 'by'),
        ({...good, 'frame': 'nope'}, 'frame'),
        ({...good}..remove('hotspot'), 'hotspot'),
        ({...good, 'widget': 'lib/a.dart:1:1'}, 'hotspot'),
        // A frame with no screen is no place on a screen.
        ({...good, 'frame': 'device=phone'}, 'screen'),
      ]) {
        expect(
          () => Tried.fromJson(bad, 'tried'),
          throwsA(isA<FormatException>().having((e) => e.message, 'message', contains(says))),
          reason: '$bad',
        );
      }
    });
    test('is refused on a frame its round does not have, or past its length', () {
      final ok = Tried(round: 3, frame: frame('cart'), place: cart, by: 'ana');
      final frames = [frame('cart'), frame('home')];
      expect(triedRefusal(ok, frames), isNull);
      expect(triedRefusal(ok, [frame('home')]), contains('round 3 has no frame'));
      // A widget's name long enough to pass the limit, and one just within it.
      String sized(int n) =>
          'x' *
          (n -
              jsonEncode(
                Tried(
                  round: 3,
                  frame: frame('cart'),
                  place: const TriedWidget(''),
                  by: 'ana',
                ).toJson(),
              ).length);
      Tried widget(String w) =>
          Tried(round: 3, frame: frame('cart'), place: TriedWidget(w), by: 'ana');
      expect(triedRefusal(widget(sized(maxTriedLength)), frames), isNull);
      expect(
        triedRefusal(widget(sized(maxTriedLength + 1)), frames),
        'a place tried is ${maxTriedLength + 1} characters, more than $maxTriedLength',
      );
    });
  });
}
